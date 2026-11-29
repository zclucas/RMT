using System;
using System.Collections.Generic;
using System.Windows.Media.Media3D;

// Bind the avatar's VRM expressions and secondary joints to the existing WPF meshes.
sealed partial class Glb {
    sealed class Joint {
        public int node;
        public Point3D rest, tip, previous;
        public Vector3D axis;
        public double stiffness, drag, radius, gravity;
        public Matrix3D deformation = Matrix3D.Identity;
    }
    sealed class Chain {
        public bool onHead;
        public readonly List<Joint> joints = new List<Joint>();
        public readonly List<Sphere> spheres = new List<Sphere>();
    }
    struct Sphere { public Point3D rest; public double radius; public bool onHead; }
    sealed class MovingMesh {
        public MeshGeometry3D mesh;
        public Point3DCollection rest;
        public double[] blink, smile;
        public Joint[] joints;
        public double[] weights;
        public int[] active;
    }
    readonly Dictionary<int, Joint> springJoints = new Dictionary<int, Joint>();
    readonly List<Chain> chains = new List<Chain>();
    readonly List<MovingMesh> moving = new List<MovingMesh>();
    int blinkNode = -1, blinkIndex = -1, smileIndex = -1;
    double lastBlink, lastSmile;
    bool springsAwake = true;
    Point3D headPivot = new Point3D(0,1.48,0);

    Matrix3D NodeMatrix(Dictionary<string,object> node) {
        Matrix3D local = Matrix3D.Identity;
        if (node.ContainsKey("matrix")) {
            var v = Arr(node["matrix"]);
            return new Matrix3D(Real(v[0]),Real(v[1]),Real(v[2]),Real(v[3]),Real(v[4]),Real(v[5]),Real(v[6]),Real(v[7]),Real(v[8]),Real(v[9]),Real(v[10]),Real(v[11]),Real(v[12]),Real(v[13]),Real(v[14]),Real(v[15]));
        }
        if (node.ContainsKey("scale")) { var v=Arr(node["scale"]); local.Scale(new Vector3D(Real(v[0]),Real(v[1]),Real(v[2]))); }
        if (node.ContainsKey("rotation")) { var v=Arr(node["rotation"]); local.Rotate(new Quaternion(Real(v[0]),Real(v[1]),Real(v[2]),Real(v[3]))); }
        if (node.ContainsKey("translation")) { var v=Arr(node["translation"]); local.Translate(new Vector3D(Real(v[0]),Real(v[1]),Real(v[2]))); }
        return local;
    }
    void InitPose(bool walk) {
        if (!doc.ContainsKey("extensions")) return;
        var extensions=Obj(doc["extensions"]);
        if (!extensions.ContainsKey("VRMC_vrm")) return;
        var nodes=Arr(doc["nodes"]);
        var world=new Matrix3D[nodes.Length];
        var parents=new int[nodes.Length];
        for(int i=0;i<nodes.Length;i++) parents[i]=-1;
        for(int i=0;i<nodes.Length;i++) {
            var n=Obj(nodes[i]);
            if(n.ContainsKey("children")) foreach(var child in Arr(n["children"])) parents[Num(child)]=i;
        }
        for(int i=0;i<nodes.Length;i++) {
            var m=Matrix3D.Identity;
            for(int j=i;j>=0;j=parents[j]) m.Append(NodeMatrix(Obj(nodes[j])));
            world[i]=m;
        }
        var vrm=Obj(extensions["VRMC_vrm"]);
        var human=Obj(Obj(vrm["humanoid"])["humanBones"]);
        int head=Num(Obj(human["head"])["node"]);
        headPivot=world[Num(Obj(human["neck"])["node"])].Transform(new Point3D());
        var preset=Obj(Obj(vrm["expressions"])["preset"]);
        var blink=Obj(Arr(Obj(preset["blink"])["morphTargetBinds"])[0]);
        blinkNode=Num(blink["node"]); blinkIndex=Num(blink["index"]);
        smileIndex=Num(Obj(Arr(Obj(preset["happy"])["morphTargetBinds"])[0])["index"]);
        if (walk) {
            foreach (string side in new[] {"left", "right"}) {
                var limb = new WalkLimb();
                limb.thigh = BindWalkJoint(human, side+"UpperLeg", world, parents);
                limb.shin = BindWalkJoint(human, side+"LowerLeg", world, parents);
                limb.foot = BindWalkJoint(human, side+"Foot", world, parents);
                limb.arm = BindWalkJoint(human, side+"UpperArm", world, parents);
                limb.forearm = BindWalkJoint(human, side+"LowerArm", world, parents);
                legs.Add(limb);
            }
            return;
        }
        if (!extensions.ContainsKey("VRMC_springBone")) return;
        var spring=Obj(extensions["VRMC_springBone"]);
        foreach(var entry in Arr(spring["springs"])) {
            var def=Obj(entry); var chain=new Chain();
            foreach(var item in Arr(def["joints"])) {
                var j=Obj(item);int id=Num(j["node"]);
                var joint=new Joint { node=id,rest=world[id].Transform(new Point3D()),stiffness=Real(j["stiffness"]),drag=Real(j["dragForce"]),gravity=Real(j["gravityPower"]),radius=Real(j["hitRadius"]) };
                chain.joints.Add(joint);springJoints[id]=joint;
            }
            for(int id=chain.joints[0].node;id>=0;id=parents[id]) if(id==head) chain.onHead=true;
            for(int i=0;i<chain.joints.Count;i++) {
                var j=chain.joints[i];
                j.axis=i+1<chain.joints.Count?chain.joints[i+1].rest-j.rest:chain.joints[Math.Max(0,i-1)].axis*.5;
                j.tip=j.previous=j.rest+j.axis;
            }
            foreach(var group in Arr(def["colliderGroups"])) foreach(var ci in Arr(Obj(Arr(spring["colliderGroups"])[Num(group)])["colliders"])) {
                var c=Obj(Arr(spring["colliders"])[Num(ci)]); var sphere=Obj(Obj(c["shape"])["sphere"]); var off=Arr(sphere["offset"]);
                int id=Num(c["node"]);
                chain.spheres.Add(new Sphere{rest=world[id].Transform(new Point3D(Real(off[0]),Real(off[1]),Real(off[2]))),radius=Real(sphere["radius"]),onHead=id==head});
            }
            chains.Add(chain);
        }
    }
    sealed class WalkLimb { public Joint thigh, shin, foot, arm, forearm; }
    readonly List<WalkLimb> legs = new List<WalkLimb>();

    Joint BindWalkJoint(Dictionary<string,object> human, string name, Matrix3D[] world, int[] parents) {
        int id = Num(Obj(human[name])["node"]);
        var joint = new Joint { rest = world[id].Transform(new Point3D()) };
        // Hands, fingers and toes inherit the closest articulated segment.
        for (int i = 0; i < parents.Length; i++)
            for (int ancestor = i; ancestor >= 0; ancestor = parents[ancestor])
                if (ancestor == id) { springJoints[i] = joint; break; }
        return joint;
    }

    static Matrix3D Bend(Joint joint, double degrees, Matrix3D parent) {
        var frame = Matrix3D.Identity;
        frame.RotateAt(new Quaternion(new Vector3D(1,0,0), degrees), joint.rest);
        frame.Append(parent);
        return joint.deformation = frame;
    }

    public void Walk(double seconds) {
        double phase = seconds * (2 * Math.PI / 1.18);
        foreach (var limb in legs) {
            double stride = Math.Cos(phase);
            double lift = Math.Max(0, -Math.Sin(phase));
            double thigh = -23 * stride;
            double knee = 5 + 37 * lift * lift;
            var hip = Bend(limb.thigh, thigh, Matrix3D.Identity);
            var shin = Bend(limb.shin, knee, hip);
            Bend(limb.foot, -thigh - knee + 10 * stride, shin);
            var arm = Bend(limb.arm, 19 * stride, Matrix3D.Identity);
            Bend(limb.forearm, -10 + 6 * stride, arm);
            phase += Math.PI;
        }
        ApplyPose(true, false, 0, 0);
    }

    double[] Shape(Dictionary<string,object> primitive, int index) {
        var target = Obj(Arr(primitive["targets"])[index]);
        return Access(Num(target["POSITION"]), 3);
    }

    void BindPose(int node, Dictionary<string,object> def, Dictionary<string,object> primitive, MeshGeometry3D mesh) {
        if (blinkNode < 0) {
            mesh.Freeze();
            return;
        }
        var part = new MovingMesh { mesh = mesh, rest = mesh.Positions };
        if (node == blinkNode) {
            part.blink = Shape(primitive, blinkIndex);
            part.smile = Shape(primitive, smileIndex);
            if (!Array.Exists(part.blink, x => x != 0) && !Array.Exists(part.smile, x => x != 0))
                part.blink = part.smile = null;
        }
        var attr = Obj(primitive["attributes"]);
        var active = new List<int>();
        var joints = new List<Joint>();
        var weights = new List<double>();
        if (def.ContainsKey("skin") && attr.ContainsKey("JOINTS_0")) {
            var ids = Arr(Item("skins", Num(def["skin"]))["joints"]);
            var indices = Access(Num(attr["JOINTS_0"]), 4);
            var influence = Access(Num(attr["WEIGHTS_0"]), 4);
            for (int i = 0; i < mesh.Positions.Count; i++) {
                bool used = false;
                for (int k = 0; k < 4; k++) {
                    int slot = i * 4 + k;
                    Joint joint;
                    if (influence[slot] <= 0 || !springJoints.TryGetValue(Num(ids[(int)indices[slot]]), out joint))
                        continue;
                    if (!used) {
                        active.Add(i);
                        for (int j = 0; j < 4; j++) { joints.Add(null); weights.Add(0); }
                        used = true;
                    }
                    int target = (active.Count - 1) * 4 + k;
                    joints[target] = joint;
                    weights[target] = influence[slot];
                }
            }
        }
        part.active = active.ToArray();
        part.joints = joints.ToArray();
        part.weights = weights.ToArray();
        if (part.active.Length > 0 || part.blink != null) moving.Add(part);
        else mesh.Freeze();
    }

    static Vector3D Unit(Vector3D v,Vector3D fallback) {
        if(v.LengthSquared<1e-16)return fallback;
        v.Normalize();return v;
    }
    // Project onto the intersection of the bone-length sphere and collider sphere.
    // Pushing out of a collider and renormalizing to bone length can penetrate it again.
    static Vector3D OutsideSphere(Point3D root, Vector3D direction, double length, Point3D center, double radius) {
        Vector3D axis = center - root;
        double distance = axis.Length;
        if (length < 1e-8 || distance < 1e-8) return direction;
        axis /= distance;
        double limit = (length * length + distance * distance - radius * radius) / (2 * length * distance);
        double alignment = Vector3D.DotProduct(direction, axis);
        if (alignment <= limit) return direction;
        if (limit <= -1) return -axis;
        Vector3D tangent = direction - alignment * axis;
        if (tangent.LengthSquared < 1e-12) {
            var perpendicular = Math.Abs(axis.Y) < .9 ? new Vector3D(0, 1, 0) : new Vector3D(1, 0, 0);
            tangent = Vector3D.CrossProduct(axis, perpendicular);
        }
        tangent.Normalize();
        return limit * axis + Math.Sqrt(1 - limit * limit) * tangent;
    }

    bool StepSpring(Chain chain,Matrix3D frame,double dt) {
        var undo=frame;undo.Invert();bool changed=false;
        var root=frame.Transform(chain.joints[0].rest);
        foreach(var joint in chain.joints) {
            var axis=frame.Transform(joint.axis);double length=axis.Length;
            var target=root+axis;
            var tip=joint.tip+(joint.tip-joint.previous)*Math.Pow(1-joint.drag,dt*60)
                +(target-joint.tip)*Math.Min(1,joint.stiffness*14*dt)+new Vector3D(0,-joint.gravity*dt*dt,0);
            var dir=Unit(tip-root,Unit(axis,new Vector3D(0,1,0)));tip=root+dir*length;
            foreach(var s in chain.spheres) {
                var center=s.onHead?headFrame.Transform(s.rest):s.rest;
                var delta=tip-center;double r=s.radius+joint.radius;
                if (delta.LengthSquared < r * r) {
                    dir = OutsideSphere(root, dir, length, center, r);
                    tip = root + dir * length;
                }
            }
            joint.previous=joint.tip;joint.tip=tip;
            var localRoot=undo.Transform(root);var localTip=undo.Transform(tip);var dest=localTip-localRoot;
            var rotationAxis=Vector3D.CrossProduct(joint.axis,dest);var m=Matrix3D.Identity;
            if(rotationAxis.LengthSquared>1e-18) m.RotateAt(new Quaternion(rotationAxis,Vector3D.AngleBetween(joint.axis,dest)),joint.rest);
            m.Translate(localRoot-joint.rest);
            if((m.Transform(joint.rest+joint.axis)-joint.deformation.Transform(joint.rest+joint.axis)).LengthSquared>1e-12)changed=true;
            joint.deformation=m;root=tip;
        }
        return changed;
    }
    Matrix3D headFrame=Matrix3D.Identity;
    public bool Animate(double dt,double blink,double smile) {
        if(moving.Count==0)return false;
        headFrame=Matrix3D.Identity;
        headFrame.RotateAt(new Quaternion(headPitch.Axis,headPitch.Angle),headPivot);
        headFrame.RotateAt(new Quaternion(headYaw.Axis,headYaw.Angle),headPivot);
        bool physics=false;
        if (springsAwake) {
            int steps=Math.Max(1,Math.Min(8,(int)Math.Ceiling(dt*60)));
            for(int step=0;step<steps;step++)
                foreach(var chain in chains)
                    physics |= StepSpring(chain, chain.onHead ? headFrame : Matrix3D.Identity, Math.Min(dt,.14)/steps);
            springsAwake = physics;
        }
        bool expression=blink!=lastBlink || smile!=lastSmile;
        if(!physics && !expression)return false;
        ApplyPose(physics, expression, blink, smile);
        lastBlink=blink;lastSmile=smile;return true;
    }
    void ApplyPose(bool physics,bool expression,double blink,double smile) {
        foreach(var part in moving) {
            if(!(physics && part.active.Length>0) && !(expression && part.blink!=null))continue;
            if (part.active.Length == 0 && blink == 0 && smile == 0) {
                part.mesh.Positions = part.rest;
                continue;
            }
            var points = part.rest.Clone();
            if (part.blink != null && (blink != 0 || smile != 0)) for (int i = 0; i < points.Count; i++) {
                int offset = i * 3;
                points[i] += new Vector3D(
                    part.blink[offset] * blink + part.smile[offset] * smile,
                    part.blink[offset + 1] * blink + part.smile[offset + 1] * smile,
                    part.blink[offset + 2] * blink + part.smile[offset + 2] * smile);
            }
            for (int vertex = 0; vertex < part.active.Length; vertex++) {
                int index = part.active[vertex];
                var position = points[index];
                var delta = new Vector3D();
                for (int k = vertex * 4; k < vertex * 4 + 4; k++) {
                    var joint = part.joints[k];
                    if (joint != null) delta += (joint.deformation.Transform(position) - position) * part.weights[k];
                }
                points[index] = position + delta;
            }
            points.Freeze();part.mesh.Positions=points;
        }
    }
}
