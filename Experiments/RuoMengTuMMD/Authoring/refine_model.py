"""Refine candidate A into B, retaining the editable rig and facial shape keys.

Run with Blender 4.2, RMT_MODEL_WORKSPACE pointing into the repository Test/.
Painted shading is baked into an embedded atlas, including for the WPF viewer.
No billboard, camera-facing illustration, or replacement of the mesh is used.
"""
from pathlib import Path
import bpy, bmesh, math, os, json, sys, random, struct
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ROOT = Path(__file__).resolve().parents[3]
WORK = Path(os.environ['RMT_MODEL_WORKSPACE']).resolve()
assert WORK.is_relative_to(ROOT / 'Test')
OUT = WORK / 'output/route-a/rigged'
OUT.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=str(OUT / 'RuoMengTu-Rigged.blend'))
rig = next(o for o in bpy.context.scene.objects if o.type == 'ARMATURE')
assert 'candidate' not in rig, 'Refinement needs the freshly bound candidate A, not an already refined scene.'
face = bpy.data.objects['RuoMengTu_Face']
random.seed(1129)

def srgb(c):
    return c / 12.92 if c < .04045 else ((c + .055) / 1.055) ** 2.4

def mat(name, color):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes.get('Principled BSDF')
    p.inputs['Base Color'].default_value = tuple(srgb(c) for c in color) + (1,)
    p.inputs['Roughness'].default_value = .9
    return m

NAVY = mat('Ruo_RefinedNavy', (.145, .16, .225))
EDGE = mat('Ruo_RefinedFoldLight', (.23, .25, .32))
DEEP = mat('Ruo_RefinedFoldShadow', (.075, .085, .13))
LINING = mat('Ruo_HoodLining', (.075, .085, .115))
CREAM = mat('Ruo_RefinedFur', (.96, .94, .90))
HAIR = mat('Ruo_RefinedHair', (.93, .90, .85))
HAIR_DARK = mat('Ruo_HairStrandShadow', (.82, .77, .73))
SHOE = mat('Ruo_SneakerCanvas', (.91, .90, .89))
SOLE = mat('Ruo_SneakerRubber', (.79, .79, .79))
STITCH = mat('Ruo_SneakerStitch', (.62, .61, .60))
LACE = mat('Ruo_SneakerLace', (.985, .975, .95))
METAL = mat('Ruo_RefinedMetal', (.67, .68, .70))

def weights(ob, bone):
    group = ob.vertex_groups.new(name=bone)
    group.add(list(range(len(ob.data.vertices))), 1, 'REPLACE')
    mod = ob.modifiers.new('Skeletal binding', 'ARMATURE')
    mod.object = rig
    ob.parent = rig

def mesh(name, verts, faces, material, bone='J_Bip_C_Head'):
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    data.update()
    ob = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(ob)
    data.materials.append(material)
    for p in data.polygons: p.use_smooth = True
    if bone: weights(ob, bone)
    return ob

def grid(name, rows, cols, fn, material, bone='J_Bip_C_Head'):
    verts = [fn(j / rows, i / cols) for j in range(rows + 1) for i in range(cols + 1)]
    faces = []
    for j in range(rows):
        for i in range(cols):
            a = j * (cols + 1) + i
            faces.append((a, a + 1, a + cols + 2, a + cols + 1))
    return mesh(name, verts, faces, material, bone)

def line(name, points, radius, material, bone='J_Bip_C_UpperChest'):
    data = bpy.data.curves.new(name, 'CURVE')
    data.dimensions = '3D'
    data.bevel_depth = radius
    data.bevel_resolution = 2
    spline = data.splines.new('POLY')
    spline.points.add(len(points) - 1)
    for p, co in zip(spline.points, points): p.co = (*co, 1)
    ob = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(ob)
    data.materials.append(material)
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.convert(target='MESH')
    if bone: weights(ob, bone)
    return ob

def sphere(name, center, scale, material, bone):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, location=center)
    ob = bpy.context.object
    ob.name = name
    ob.scale = scale
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    ob.data.materials.append(material)
    for p in ob.data.polygons: p.use_smooth = True
    weights(ob, bone)
    return ob

def remove_contains(parts):
    for ob in list(bpy.context.scene.objects):
        if any(part in ob.name for part in parts): bpy.data.objects.remove(ob, do_unlink=True)

# Open the rounded ring collar into a V-shaped folded hood, with a dark cavity.
remove_contains(['HoodRim', 'FoldedHood', 'SneakerLaces', 'SneakerSole', 'Drawstring', 'PocketStitch', 'RuoMengTu_Pocket_', '_Contour'])
def collar(t, u):
    angle = u * math.tau
    front = max(0, -math.sin(angle))
    radius = .092 + t * .053
    x = radius * math.cos(angle)
    y = .024 + (.060 + .042 * t) * math.sin(angle)
    z = 1.474 - .047 * front ** 5 - .058 * t + .018 * math.sin(t * math.pi)
    return (x, y, z)
grid('RuoMengTu_OpenHoodLining', 12, 80, collar, LINING, 'J_Bip_C_UpperChest')
for sign in [-1, 1]:
    def lapel(t, u, s=sign):
        x = s * (.028 + .130 * t)
        z = 1.423 + .044 * math.sin(t * math.pi * .85)
        y = -.095 + .015 * t
        width = .016 * math.sin(t * math.pi) + .004
        return (x, y + (u - .5) * width * 1.1, z + (u - .5) * width)
    grid('RuoMengTu_FoldedHoodLapel_' + str(sign), 36, 6, lapel, NAVY, 'J_Bip_C_UpperChest')
    line('RuoMengTu_HoodFoldEdge_' + str(sign),
         [(sign * (.035 + .122*t), -.100 + .015*t, 1.426 + .044 * math.sin(t * math.pi * .85)) for t in [i/40 for i in range(41)]],
         .0012, EDGE)
    # Strings hang in front of the chest, with eyelets, knots and metal aglets.
    pts = [(sign*.048, -.085, 1.443), (sign*.047, -.115, 1.386), (sign*.049, -.126, 1.302), (sign*.047, -.128, 1.255)]
    line('RuoMengTu_DrawstringRefined_' + str(sign), pts, .0022, LACE)
    sphere('RuoMengTu_DrawstringKnot_' + str(sign), pts[-1], (.0031, .0031, .0046), LACE, 'J_Bip_C_UpperChest')
    line('RuoMengTu_DrawstringAglet_' + str(sign), [(sign*.047, -.128, 1.255), (sign*.047, -.128, 1.244)], .0016, METAL)

# More natural outward arm posture and larger articulated palms. The same
# mapping is applied to arm bones and mesh coordinates, keeping the bind pose.
def arm_adjust(p):
    q = p.copy()
    s = 1 if q.x >= 0 else -1
    d = max(0, abs(q.x) - .165)
    q.x += s * d * .19
    q.z += d * .12
    return q

for ob in list(bpy.context.scene.objects):
    if ob.type != 'MESH' or ob == face: continue
    if 'Sleeve_' in ob.name or 'FiveFinger' in ob.name or 'BodySkin' in ob.name:
        for v in ob.data.vertices:
            if 'Sleeve_' in ob.name or abs(v.co.x) > .30:
                v.co = arm_adjust(v.co)
                if 'BodySkin' in ob.name and abs(v.co.x) > .423:
                    s = 1 if v.co.x > 0 else -1
                    center = Vector((s*.408, .018, 1.01))
                    v.co = center + (v.co - center) * 1.10
        ob.data.update()
skin=bpy.data.objects['RuoMengTu_BodySkin']
for v in skin.data.vertices:
    if .16<v.co.z<.89 and abs(v.co.x)<.23:
        sign=1 if v.co.x>=0 else -1
        v.co.x-=sign*.010*math.exp(-((v.co.z-.49)/.105)**2)
        v.co.x+=sign*.0035*math.exp(-((v.co.z-.28)/.085)**2)
skin.data.update()
bpy.ops.object.select_all(action='DESELECT');skin.select_set(True);bpy.context.view_layer.objects.active=skin
sub=skin.modifiers.new('Smooth fingers, knees and sneaker shell','SUBSURF');sub.levels=1;sub.render_levels=1
bpy.ops.object.modifier_apply(modifier=sub.name)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.select_all(action='DESELECT')
rig.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
for bone in rig.data.edit_bones:
    if any(s in bone.name for s in ['UpperArm', 'LowerArm', 'Hand', 'Thumb', 'Index', 'Middle', 'Ring', 'Little']):
        bone.head = arm_adjust(bone.head)
        bone.tail = arm_adjust(bone.tail)
bpy.ops.object.mode_set(mode='OBJECT')

# Sculpt broad cloth folds as actual relief. Paint uses the same curves, so
# highlights lie on the raised side and the crease stays dark from every view.
folds = [(.035, .884, .150, .947, .007, .010), (.075, .897, .186, .878, .006, .008),
         (.160, .953, .177, 1.104, .008, .009), (.117, 1.072, .186, 1.286, .009, .008),
         (.089, 1.165, .134, 1.385, .007, .006), (.012, .927, .065, .979, .005, .007)]

def segment(p, a, b):
    ab = b - a
    t = max(0, min(1, (p-a).dot(ab) / ab.length_squared))
    return (p - a - ab*t).length, t

def cloth_fold(x, z):
    p = Vector((abs(x), z))
    relief = 0
    for x1,z1,x2,z2,width,depth in folds:
        d,t = segment(p, Vector((x1,z1)), Vector((x2,z2)))
        relief += depth * math.exp(-(d/width)**2) * math.sin(math.pi*t)**.6
    return relief

coat = bpy.data.objects['RuoMengTu_QuadHoodie']
bm=bmesh.new();bm.from_mesh(coat.data)
bmesh.ops.subdivide_edges(bm,edges=list(bm.edges),cuts=1,use_grid_fill=True)
bm.to_mesh(coat.data);bm.free()
for v in coat.data.vertices:
    x,y,z = v.co
    front = max(0, min(1, (.02-y)/.095))
    v.co.y -= cloth_fold(x,z) * front
    if z>1.39:
        v.co.z-=.065*min(1,(z-1.39)/.095)*front
    # A gathered lower waistband instead of a straight cylinder.
    gather = math.exp(-((z-.871)/.030)**2)
    v.co.x *= 1 - .055*gather
coat.data.update()
cloth_verts=[];cloth_polys=[]
for ob in [coat]+[o for o in bpy.context.scene.objects if 'RuoMengTu_Sleeve_' in o.name and 'Cuff' not in o.name and 'Rib' not in o.name]:
    start=len(cloth_verts)
    cloth_verts.extend([ob.matrix_world@v.co for v in ob.data.vertices])
    cloth_polys.extend([tuple(start+i for i in p.vertices) for p in ob.data.polygons])
cloth_bvh=BVHTree.FromPolygons(cloth_verts,cloth_polys)
for sign in [-1,1]:
    points=[]
    for j in range(38):
        t=j/37;x=sign*(.102+.141*t);z=1.426-.190*t
        hit=cloth_bvh.ray_cast(Vector((x,-1,z)),Vector((0,1,0)))[0]
        if hit is not None:points.append(hit+Vector((0,-.001,0)))
    if len(points)>3:line('RuoMengTu_RaglanSeam_'+str(sign),points,.0009,EDGE)
logo=bpy.data.objects.get('RuoMengTu_RMT_Print')
if logo:
    logo.scale*=1.18
    bpy.context.view_layer.update()
    inverse=logo.matrix_world.inverted()
    for v in logo.data.vertices:
        p=logo.matrix_world@v.co
        hit=cloth_bvh.ray_cast(Vector((p.x,-1,p.z)),Vector((0,1,0)))[0]
        if hit is not None:p.y=hit.y-.003;v.co=inverse@p

# Raised welt pockets and twin seam lines, fitted to the curved front.
def coat_y(x,z):
    ry = .128 if z > .93 else .122
    rx = .214
    return .018 - ry * math.sqrt(max(.05, 1-(x/rx)**2)) - cloth_fold(x,z) - .002
for sign in [-1,1]:
    pts = [(sign*(.086+.052*t), 1.000+.106*t) for t in [i/30 for i in range(31)]]
    line('RuoMengTu_PocketWelt_' + str(sign), [(x,coat_y(x,z)-.001,z) for x,z in pts], .004, DEEP)
    line('RuoMengTu_PocketRaisedSeam_' + str(sign), [(x+sign*.003,coat_y(x,z)-.004,z) for x,z in pts], .0010, EDGE)
    for rib in range(18):
        th = math.tau * rib / 18
        # These cuffs already have the correct arm weights; copy the nearest
        # original cuff vertex groups when adding ribbing further below.
        cuff = bpy.data.objects.get('RuoMengTu_Sleeve_Cuff_' + str(sign))
        if not cuff: continue
        verts = list(cuff.data.vertices)
        center = sum((v.co for v in verts), Vector()) / len(verts)
        axis = Vector((sign*.47,0,-.88)).normalized()
        side = Vector((.88,0,sign*.47))
        p = center + side*(.039*math.cos(th)) + Vector((0,.035*math.sin(th),0))
        line('RuoMengTu_CuffRib_' + str(sign) + '_' + str(rib), [p-axis*.018,p+axis*.018], .00065, EDGE,
             'J_Bip_' + ('L' if sign>0 else 'R') + '_LowerArm')

# Multi-scale fleece tufts: coherent fluffy silhouette, not a smooth torus.
for i in range(118):
    angle = i * math.tau / 118
    s = random.uniform(.009,.016)
    radius = .218 + random.uniform(-.005,.006)
    center = (radius*math.cos(angle), .018 + .140*math.sin(angle), .832+random.uniform(-.016,.016))
    sphere('RuoMengTu_FleeceTuft_%03d'%i, center, (s,s*.85,s*.85), CREAM, 'J_Bip_C_Hips')

# Hair: taper and subdivide the broad fringe into flowing smaller locks. Keep
# the original deform chains, and add fine strands that share their weights.
def hair_wisp(name, controls, width):
    def surface(t,u):
        a,b,c,d=[Vector(p) for p in controls]
        p=a*(1-t)**3+b*3*(1-t)**2*t+c*3*(1-t)*t*t+d*t**3
        w=width*math.sin(math.pi*t)**.6+.00015
        return p+Vector((w*math.cos(u*math.tau),.0025*math.sin(u*math.tau)*math.sin(math.pi*t),0))
    return grid(name,28,12,surface,HAIR,'J_Bip_C_Head')
for sign in [-1,1]:
    for j in range(4):
        hair_wisp('RuoMengTu_TempleFine_%s_%s'%(sign,j),
                  [(sign*(.054+j*.011),-.055,1.795),(sign*(.131+j*.008),-.114,1.731),
                   (sign*(.141+j*.006),-.116,1.548),(sign*(.105+j*.010),-.099,1.490+j*.009)],.007+j*.001)

hair_objects = [o for o in bpy.context.scene.objects if o.type=='MESH' and any(s in o.name for s in ['BobHair','BobLock','Fringe','Temple']) and 'Contour' not in o.name]
for ob in hair_objects:
    for v in ob.data.vertices:
        if 'Fringe' in ob.name:
            root = 1.818
            length = max(0,min(1,(root-v.co.z)/.20))
            v.co.z -= .018 * length
            v.co.y -= .002 * length
        if 'Temple' in ob.name or 'BobLock' in ob.name:
            v.co.x *= 1.01
# Face: keep expression deltas while widening irises and opening the eyelids.
# Material IDs are the retained template's face/eye/eyeline islands.
for idx in [1,2,4,6,7]:
    ids={i for p in face.data.polygons if p.material_index==idx for i in p.vertices}
    for key in face.data.shape_keys.key_blocks:
        for i in ids:
            p=key.data[i].co
            sign=1 if p.x>=0 else -1
            p.x=sign*.063+(p.x-sign*.063)*1.11
            p.z=1.607+(p.z-1.607)*1.10
for v,p in zip(face.data.vertices,face.data.shape_keys.key_blocks[0].data):v.co=p.co
sys.path.insert(0,str(Path(__file__).resolve().parent))
sys.dont_write_bytecode=True
from face_paint import paint_face
paint_face(face,OUT)

# Replace amorphous shoe shells with canvas panels, toe caps, eyelets and real
# criss-cross laces. Keep the original shell as the continuous closed volume.
for sign in [-1,1]:
    bone='J_Bip_'+('L' if sign>0 else 'R')+'_Foot'
    cx=sign*.082
    def shoe_surface(t,u,cx=cx):
        angle=u*math.tau
        # Clearly readable rubber toe and sidewall, lower at the heel.
        x=cx+.049*math.cos(angle)
        y=-.032+.098*math.sin(angle)
        z=.020+t*.022+.0015*math.sin(angle)
        return (x,y,z)
    grid('RuoMengTu_SneakerRubberWall_'+str(sign),4,80,shoe_surface,SHOE,bone)
    for z in [.020,.032,.042]:
        line('RuoMengTu_SneakerSoleGroove_'+str(sign)+'_'+str(z),[(cx+.0495*math.cos(j*math.tau/100),-.032+.099*math.sin(j*math.tau/100),z) for j in range(101)],.0007,SOLE,bone)
    # Tongue surface rising behind the laces.
    grid('RuoMengTu_SneakerTongue_'+str(sign),20,8,
         lambda t,u,cx=cx:(cx+(u-.5)*.048,-.101+t*.084,.071+t*.058+.004*(1-(u*2-1)**2)),SHOE,bone)
    for side in [-1,1]:
        edge=[(cx+side*(.027-.005*t),-.097+t*.078,.074+t*.055) for t in [j/30 for j in range(31)]]
        line('RuoMengTu_SneakerPanel_'+str(sign)+'_'+str(side),edge,.0010,STITCH,bone)
        for j in range(5):
            y=-.093+j*.017;z=.080+j*.010
            sphere('RuoMengTu_SneakerEyelet_%s_%s_%s'%(sign,side,j),(cx+side*.024,y,z),(.0028,.0022,.0015),METAL,bone)
    for j in range(4):
        y=-.093+j*.017;z=.083+j*.010
        for side in [-1,1]:
            a=Vector((cx+side*.024,y,z));b=Vector((cx-side*.024,y+.017,z+.010))
            line('RuoMengTu_SneakerCrossLace_%s_%s_%s'%(sign,side,j),[a,a.lerp(b,.5)+Vector((0,-.001,.004)),b],.0018,LACE,bone)
    for side in [-1,1]:
        pts=[(cx+side*(.003+.020*math.sin(j*math.tau/32)), -.021+.008*math.cos(j*math.tau/32), .128+.004*math.sin(j*math.tau/32)) for j in range(33)]
        line('RuoMengTu_SneakerBow_'+str(sign)+'_'+str(side),pts,.0015,LACE,bone)
    # Toe cap arc and fine stitching have darker contrast than the canvas.
    for radius,z in [(.045,.058),(.042,.061)]:
        pts=[(cx+radius*math.cos(math.pi+j*math.pi/48),-.080+.047*math.sin(math.pi+j*math.pi/48),z) for j in range(49)]
        line('RuoMengTu_SneakerToeStitch_'+str(sign)+'_'+str(radius),pts,.0008,STITCH,bone)

# Subtle forelock parting and ear-base folds are actual mesh details.
band=[(.153*math.cos(j*math.pi/64),-.006,1.707+.136*math.sin(j*math.pi/64)) for j in range(65)]
line('RuoMengTu_RabbitEarHeadband',band,.0040,LACE,'J_Bip_C_Head')
line('RuoMengTu_RabbitEarHeadbandSeam',[(x,y-.004,z) for x,y,z in band],.0006,HAIR_DARK,'J_Bip_C_Head')
for sign in [-1,1]:
    line('RuoMengTu_EarBaseFold_'+str(sign),[(sign*.065,-.014,1.808),(sign*.081,-.018,1.835),(sign*.095,-.012,1.854)],.0010,HAIR_DARK,'J_Bip_C_Head')

# Paint coherent cel-like shading into each mesh's vertex colors. Existing face
# maps and body skin are preserved; the new opaque garment/hair/shoe details
# receive an atlas so standard GLB and the WPF host see exactly the same paint.
opaque=[];details=[]
detail_names=['Contour','FineStrand','CrownStrand','Seam','Stitch','Lace','Eyelet','Aglet','Knot','Zipper','RMT_Print','CuffRib','Headband']
for ob in list(bpy.context.scene.objects):
    if ob.type!='MESH' or ob==face:continue
    if any(part in ob.name for part in detail_names):
        details.append(ob)
        for attr in list(ob.data.color_attributes):ob.data.color_attributes.remove(attr)
        continue
    opaque.append(ob)
    for attr in list(ob.data.color_attributes):ob.data.color_attributes.remove(attr)
    colors=ob.data.color_attributes.new(name='RuoRefinedPaint',type='FLOAT_COLOR',domain='CORNER')
    loop_material={li:p.material_index for p in ob.data.polygons for li in p.loop_indices}
    for loop in ob.data.loops:
        p=ob.matrix_world@ob.data.vertices[loop.vertex_index].co
        normal=ob.data.vertices[loop.vertex_index].normal
        poly_material=loop_material[loop.index]
        material=ob.data.materials[poly_material] if ob.data.materials else NAVY
        shader=material.node_tree.nodes.get('Principled BSDF') if material.use_nodes else None
        base=list(shader.inputs['Base Color'].default_value[:3]) if shader else [.7,.7,.7]
        # Multiply in sRGB space for predictable hand-painted contrast.
        rgb=[12.92*c if c<=.0031308 else 1.055*c**(1/2.4)-.055 for c in base]
        name=ob.name
        factor=.88+.16*max(0,-normal.y)+.08*max(0,normal.z)-.13*max(0,normal.y)
        if 'BodySkin' in name:
            if poly_material==0:
                rgb=[1,.84,.79]
                # Soft inner-thigh/side shading, rosy knees, ankle definition.
                factor=.96-.10*abs(normal.x)-.08*max(0,normal.y)
                knee=math.exp(-((p.z-.49)/.035)**2)*max(0,-normal.y)
                thigh=math.exp(-((p.z-.80)/.035)**2)
                rgb=[rgb[0],rgb[1]-.065*knee-.045*thigh,rgb[2]-.05*knee-.035*thigh]
                if abs(p.x)>.40:
                    factor=.91+.08*max(0,-normal.y)
            elif poly_material==1:
                rgb=[.92,.91,.89]
                factor=.80+.20*max(0,normal.z)-.10*max(0,normal.y)
            else:
                rgb=[.10,.11,.16];factor=.9
        elif any(s in name for s in ['BobHair','BobLock','Fringe','Temple']):
            factor=.91+.10*max(0,-normal.y)+.025*math.sin(p.x*240+p.z*35)
            factor-=.075*math.exp(-((p.z-1.53)/.055)**2)
            factor+=.06*math.exp(-((p.z-1.75)/.030)**2)
        elif 'QuadHoodie' in name:
            factor=1.00+.25*max(0,-normal.y)-.23*max(0,normal.y)
            r=cloth_fold(p.x,p.z)
            factor-=min(.53,r*38)
            factor+=min(.36,cloth_fold(abs(p.x)+.009,p.z)*30)
            factor-=.18*math.exp(-((p.z-.862)/.018)**2)
        elif 'Sleeve_' in name:
            factor=.86+.38*max(0,-normal.y)+.13*max(0,normal.z)
            phase=p.z*67+abs(p.x)*31
            mask=math.exp(-((abs(p.x)-.34)/.05)**2)+.45*math.exp(-((p.z-1.29)/.06)**2)
            factor+=.23*math.sin(phase)*mask
        elif 'Fleece' in name or 'Tail' in name:
            factor=.86+.16*max(0,normal.z)+.05*math.sin(p.x*520+p.z*333)
        elif 'Sneaker' in name:
            factor=.88+.14*max(0,normal.z)-.10*max(0,normal.y)
        rgb=[max(0,min(1,c*factor)) for c in rgb]
        colors.data[loop.index].color=tuple(srgb(c) for c in rgb)+(1,)
    ob.data.color_attributes.active_color=colors
    paint=mat('RuoPaint_'+ob.name,(1,1,1))
    nodes=paint.node_tree.nodes;nodes.clear()
    vc=nodes.new('ShaderNodeVertexColor');vc.layer_name='RuoRefinedPaint'
    shader=nodes.new('ShaderNodeEmission');out=nodes.new('ShaderNodeOutputMaterial')
    paint.node_tree.links.new(vc.outputs['Color'],shader.inputs['Color'])
    paint.node_tree.links.new(shader.outputs[0],out.inputs[0])
    ob.data.materials.clear();ob.data.materials.append(paint)
    for poly in ob.data.polygons:poly.material_index=0

print('Refined geometry:',sum(len(o.data.vertices) for o in opaque),'vertices',flush=True)

# A shared texture atlas carries painted color into renderers without support
# for glTF vertex colors. UV unwrap does not alter topology or bone weights.
bpy.ops.object.select_all(action='DESELECT')
pieces=bpy.data.collections.new('Editable clothing and hair pieces')
bpy.context.scene.collection.children.link(pieces)
copies=[]
for ob in opaque:
    duplicate=ob.copy();duplicate.data=ob.data.copy()
    bpy.context.collection.objects.link(duplicate);duplicate.select_set(True);copies.append(duplicate)
    for collection in list(ob.users_collection):collection.objects.unlink(ob)
    pieces.objects.link(ob)
    ob.hide_render=True
pieces.hide_render=True
pieces.hide_viewport=True
bpy.context.view_layer.objects.active=copies[opaque.index(coat)]
bpy.ops.object.join()
painted=bpy.context.object
painted.name='RuoMengTu_RefinedClothingHairDetails'
for uv_layer in list(painted.data.uv_layers):painted.data.uv_layers.remove(uv_layer)
bpy.ops.object.mode_set(mode='EDIT')
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.uv.smart_project(angle_limit=math.radians(66),island_margin=.002)
bpy.ops.object.mode_set(mode='OBJECT')
atlas=bpy.data.images.new('Ruo_RefinedPaintAtlas',width=4096,height=4096,alpha=False)
atlas.colorspace_settings.name='sRGB'
for material in painted.data.materials:
    node=material.node_tree.nodes.new('ShaderNodeTexImage');node.image=atlas
    material.node_tree.nodes.active=node
scene=bpy.context.scene;scene.render.engine='CYCLES';scene.cycles.samples=1;scene.render.bake.margin=8
bpy.ops.object.bake(type='EMIT')
atlas.filepath_raw=str(OUT/'refined-paint-atlas.png');atlas.file_format='PNG';atlas.save();atlas.pack()
final=mat('Ruo_RefinedPaintAtlas',(1,1,1));nodes=final.node_tree.nodes
tex=nodes.new('ShaderNodeTexImage');tex.image=atlas
shader=nodes.get('Principled BSDF');final.node_tree.links.new(tex.outputs['Color'],shader.inputs['Base Color'])
painted.data.materials.clear();painted.data.materials.append(final)
for poly in painted.data.polygons:poly.material_index=0
for ob in details:ob.select_set(True)
bpy.context.view_layer.objects.active=painted
bpy.ops.object.join()

for ob in [painted,face]:
    if ob.type=='MESH':
        for p in ob.data.polygons:p.use_smooth=True
        for attr in list(ob.data.color_attributes):ob.data.color_attributes.remove(attr)

rig['candidate']='2026-11-29 B; reference refinement, static preview only'
bpy.ops.wm.save_as_mainfile(filepath=str(OUT/'RuoMengTu-Rigged.blend'),compress=True)
bpy.ops.object.select_all(action='DESELECT')
for ob in [painted,face,rig]:ob.select_set(True)
bpy.context.view_layer.objects.active=rig
bpy.ops.export_scene.gltf(filepath=str(OUT/'RuoMengTu-Rigged.glb'),export_format='GLB',use_selection=True,export_animations=False,export_skins=True,export_yup=True)
path=OUT/'RuoMengTu-Rigged.glb';raw=path.read_bytes();length=struct.unpack_from('<I',raw,12)[0];doc=json.loads(raw[20:20+length])
for material in doc['materials']:
    if material['name'].startswith('Ruo_Eyeline_'):material['pbrMetallicRoughness']['baseColorFactor']=[.30,.22,.20,1]
    if material['name']=='Ruo_BrownIris':material['pbrMetallicRoughness']['baseColorFactor']=[1,1,1,1]
payload=json.dumps(doc,separators=(',',':')).encode();payload+=b' '*(-len(payload)%4);tail=raw[20+length:]
path.write_bytes(struct.pack('<4sII',b'glTF',2,20+len(payload)+len(tail))+struct.pack('<I4s',len(payload),b'JSON')+payload+tail)
(OUT/'refinement-report.json').write_text(json.dumps({'candidate':'B','bones':len(rig.data.bones),'faceShapes':len(face.data.shape_keys.key_blocks),'renderVertices':len(painted.data.vertices)+len(face.data.vertices),'editablePieces':len(opaque),'atlasSize':4096,'danceClips':0},indent=2))
print('REFINEMENT COMPLETE',flush=True)
sys.stdout.flush();os._exit(0)
