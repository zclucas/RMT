"""Export the fitted Blender scene as the self-contained desktop VRM."""
import json
import struct
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

import bpy
from mathutils import Matrix, Quaternion, Vector

PROJECT = Path(__file__).resolve().parents[3]
SOURCE = PROJECT / "Experiments/RuoMengTuMMD"
LOD = {
    "RuoMengTu_FittedCanvasSneakers": 0.16,
    "RuoMengTu_RefinedClothingHairDetails": 0.23,
    "RuoMengTu_HeadShell": 0.42,
}
# Match the texel budget to each visible part at desktop scale. Keep the
# facial atlas and frontal line art sharp while downsampling broad cloth panels.
TEXTURE_LIMITS = {
    "polished-body-atlas-c": 1024, "torso-wrap": 768, "leftSleeve-wrap": 512,
    "rightSleeve-wrap": 512, "bob-silk-wrap": 512, "canvas-quarter": 512,
    "hood-back-weave": 384, "wool-wrap": 768, "throat-wrap": 256, "navy": 384,
}
PRESETS = {
    "blink": "EYE_Close", "blinkLeft": "EYE_Close_L", "blinkRight": "EYE_Close_R",
    "happy": "ALL_Joy", "sad": "ALL_Sorrow", "angry": "ALL_Angry",
    "surprised": "ALL_Surprised", "relaxed": "ALL_Fun",
    "aa": "MTH_A", "ih": "MTH_I", "ou": "MTH_U", "ee": "MTH_E", "oh": "MTH_O",
}


def compact_scene():
    for name, ratio in LOD.items():
        mesh = bpy.data.objects[name]
        bpy.context.view_layer.objects.active = mesh
        reduction = mesh.modifiers.new("Desktop detail level", "DECIMATE")
        reduction.ratio = ratio
        reduction.use_collapse_triangulate = True
        bpy.ops.object.modifier_move_to_index(modifier=reduction.name, index=0)
        bpy.ops.object.modifier_apply(modifier=reduction.name)
        bones = mesh.find_armature().data.bones
        for vertex in mesh.data.vertices:
            weights = sorted(
                ((g.weight, g.group) for g in vertex.groups
                 if g.weight > 0 and mesh.vertex_groups[g.group].name in bones),
                reverse=True,
            )
            if not weights:
                raise ValueError(f"Unweighted vertex {vertex.index} in {name}")
            for _, index in weights[4:]:
                mesh.vertex_groups[index].remove([vertex.index])
            total = sum(w for w, _ in weights[:4])
            for weight, index in weights[:4]:
                if abs(total - 1) > 1e-6:
                    mesh.vertex_groups[index].add([vertex.index], weight / total, "REPLACE")

    for image in bpy.data.images:
        width, height = image.size
        longest = max(width, height)
        limit = TEXTURE_LIMITS.get(Path(image.name).stem, 1024)
        if longest > limit:
            image.scale(round(width * limit / longest), round(height * limit / longest))
            image.pack()


def humanoid(nodes):
    mapping = {}
    for name, index in nodes.items():
        if not name.startswith("J_Bip_"):
            continue
        _, _, side, part = name.split("_")
        if side == "C":
            key = part[0].lower() + part[1:]
        else:
            if part == "ToeBase":
                part = "Toes"
            elif part[-1].isdigit():
                digit, joint = part[:-1], int(part[-1]) - 1
                segments = ("Metacarpal", "Proximal", "Distal") if digit == "Thumb" else (
                    "Proximal", "Intermediate", "Distal")
                part = digit + segments[joint]
            key = ("left" if side == "L" else "right") + part
        mapping[key] = {"node": index}
    return mapping


def world_transforms(doc):
    world = {}

    def visit(i, parent):
        node = doc["nodes"][i]
        if "matrix" in node:
            values = node["matrix"]
            local = Matrix([values[j:j + 4] for j in range(0, 16, 4)]).transposed()
        else:
            x, y, z, w = node.get("rotation", [0, 0, 0, 1])
            local = Matrix.LocRotScale(Vector(node.get("translation", [0, 0, 0])),
                                       Quaternion((w, x, y, z)), Vector(node.get("scale", [1, 1, 1])))
        world[i] = parent @ local
        for child in node.get("children", []):
            visit(child, world[i])

    for root in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        visit(root, Matrix.Identity(4))
    return world


def secondary_motion(doc, nodes):
    world = world_transforms(doc)
    # Centres are measured on the fitted avatar in glTF world coordinates.
    spheres = [
        ("J_Bip_C_Head", (-.007, 1.676, -.015), .100),
        ("J_Bip_C_Head", (-.007, 1.605, -.006), .062),
        ("J_Bip_C_UpperChest", (-.008, 1.408, -.023), .088),
        ("J_Bip_R_Shoulder", (-.140, 1.441, -.013), .051),
        ("J_Bip_L_Shoulder", (.125, 1.441, -.013), .051),
        ("J_Bip_C_Hips", (-.006, .950, -.014), .093),
    ]
    colliders = []
    for bone, center, radius in spheres:
        index = nodes[bone]
        offset = world[index].inverted() @ Vector(center)
        colliders.append({"node": index, "shape": {"sphere": {"offset": list(offset), "radius": radius}}})
    groups = [{"name": "Skull and nape", "colliders": [0, 1]},
              {"name": "Chest and shoulders", "colliders": [2, 3, 4]},
              {"name": "Back waist", "colliders": [5]}]
    springs = []
    for name in nodes:
        if not name.startswith(("Ruo_Hair_", "Ruo_Ear_", "Ruo_Tail_")) or not name.endswith("_1"):
            continue
        prefix = name[:-1]
        ear, tail, fringe = "Ear_" in name, "Tail_" in name, "Fringe_" in name
        stiffness = 2.7 if ear else 2.1 if fringe else 1.4
        gravity = .08 if ear or fringe else .13
        ids = []
        i = 1
        while prefix + str(i) in nodes:
            ids.append(nodes[prefix + str(i)])
            i += 1
        ids.append(nodes[prefix + "tip"])
        joints = [{"node": index, "hitRadius": .006, "stiffness": stiffness,
                   "gravityPower": gravity, "gravityDir": [0, -1, 0], "dragForce": .55} for index in ids]
        springs.append({"name": prefix[:-1], "joints": joints,
                        "colliderGroups": [2] if tail else [0] if ear else [0, 1]})
    return {"specVersion": "1.0", "colliders": colliders, "colliderGroups": groups, "springs": springs}


def embed_vrm(glb, output):
    data = glb.read_bytes()
    length = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + length])
    binary_chunk = data[20 + length:]
    nodes = {node["name"]: idx for idx, node in enumerate(doc["nodes"])}
    face = nodes["RuoMengTu_Face"]
    names = doc["meshes"][doc["nodes"][face]["mesh"]]["extras"]["targetNames"]
    expressions = {preset: {"morphTargetBinds": [
        {"node": face, "index": names.index("Fcl_" + target), "weight": 1.0}]}
        for preset, target in PRESETS.items()}
    manifest = json.loads((SOURCE / "source-manifest.json").read_text(encoding="utf-8-sig"))
    meta = dict(manifest["baseMeta"])
    meta.pop("thumbnailImage", None)
    meta.update(name="若梦兔", version="Blender 2", authors=["RMT", "VRoid Project (AvatarSample_B base)"])
    extensions = doc.setdefault("extensions", {})
    extensions["VRMC_vrm"] = {"specVersion": "1.0", "meta": meta,
                              "humanoid": {"humanBones": humanoid(nodes)}, "expressions": {"preset": expressions}}
    extensions["VRMC_springBone"] = secondary_motion(doc, nodes)
    used = doc.setdefault("extensionsUsed", [])
    for material in doc["materials"]:
        source = bpy.data.materials.get(material["name"])
        if source and source.get("desktop_unlit", False):
            material.setdefault("extensions", {})["KHR_materials_unlit"] = {}
    for extension in ("VRMC_vrm", "VRMC_springBone", "KHR_materials_unlit"):
        if extension not in used:
            used.append(extension)
    chunk = json.dumps(doc, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    chunk += b" " * (-len(chunk) % 4)
    result = struct.pack("<4sII", b"glTF", 2, 20 + len(chunk) + len(binary_chunk))
    output.write_bytes(result + struct.pack("<I4s", len(chunk), b"JSON") + chunk + binary_chunk)


def main():
    args = sys.argv[sys.argv.index("--") + 1:]
    if len(args) != 1:
        raise ValueError("Pass one output VRM path after --")
    output = Path(args[0]).resolve()
    if output.suffix.lower() != ".vrm":
        raise ValueError("Expected a .vrm output")
    temp_root = PROJECT / "Test"
    temp_root.mkdir(exist_ok=True)
    with TemporaryDirectory(dir=temp_root) as temp:
        glb = Path(temp) / "desktop.glb"
        compact_scene()
        bpy.ops.object.select_all(action="SELECT")
        bpy.ops.export_scene.gltf(filepath=str(glb), use_selection=True, export_animations=False)
        embed_vrm(glb, output)


if __name__ == "__main__":
    main()
