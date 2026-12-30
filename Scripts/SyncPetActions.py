"""同步桌宠扩展包的下载清单和预览索引，校验帧表，按需输出与发行版相同的 ZIP。

python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check [--output Test/output/PetActions]
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]
# 主题编号决定预览顺序、分包和旧版升级。移动源码目录时保持编号不变。
THEMES = {
    1: "活力运动", 2: "日常问候", 3: "桌边生活", 4: "竞技赛场", 5: "乐器演奏",
    6: "魔法练习", 7: "四季物语", 8: "甜点时光", 9: "动物伙伴", 10: "冒险剧场",
    11: "主角登场", 12: "兵器对决", 13: "极限挑战", 14: "迷宫寻宝", 15: "星际远征",
    16: "奇幻职业", 17: "游乐街机", 18: "童话舞台", 19: "海岛奇遇", 20: "机关工坊",
    26: "近战对决", 27: "异能战技", 28: "疾速挑战", 29: "赛场绝技", 30: "街机闯关",
}
THEME_GROUPS = {
    "主题": range(1, 21),
    "Q版/主题": range(26, 31),
}
# 只有最初的 20 个主题发行过混合包。新增主题直接按风格分包。
LEGACY_THEME_COUNT = 20
FIRST_PACK_THEMES = {*range(1, 11), 26, 27}
ANIME_THEMES = {4, 11, 12, 13}
ANIME_ACTIONS = {"Arabesque", "FoilLunge",
                 "FrostWard", "ThunderSlam", "GaleKick", "FlameUppercut",
                 "SpeedSkate", "IndyGrab",
                 "BackTuck", "StarShield", "Boomerang", "FallingSlash"}

# 仅登记曾随混合包分发的旧文件，供原目录及分包升级清理。
RETIRED_LEGACY = {
    "Chibi1": {"Dribble": 1, "BicepsCurl": 1},
    "Anime1": {"SnapKick": 1, "Handstand": 4, "Hurdles": 4, "VolleyPass": 4,
               "LateralBound": 4, "StaffThrust": 10, "TwinArc": 10},
}

# 专用动作由宿主控制时序，不写入通用帧表。旧扩展目录供升级用户卸载。
# 每项依次是动作数、旧扩展目录、仓库内的图集相对路径。
EXTRAS = {
    "Chibi1": (2, "", ("Read/RMT_Read_Loop.webp", "Idle/RMT_Dizzy.webp")),
    "Chibi2": (2, "Sleep", ("Doze/RMT_Doze_Loop.webp", "Sleep/RMT_Sleep_Loop.webp")),
    "Anime1": (1, "Soccer", ("Soccer/RMT_Run_Loop.webp", "Soccer/RMT_Shoot.webp")),
    "Anime2": (1, "Iaido", ("Iaido/RMT_Iaido_Loop.webp",)),
}
PACK = re.compile(r"Pet(?:Actions[0-9]{2}|Sleep|Iaido|Soccer|(?:Chibi|Anime)[12](?:_\d+of\d+)?)\.zip")


def webp_size(data):
    # 只接收有透明通道的静态图集。构建机不需要额外安装图像库。
    if (not 30 <= len(data) <= 16 * 1024 * 1024 or data[:4] != b"RIFF"
            or int.from_bytes(data[4:8], "little") + 8 != len(data) or data[8:12] != b"WEBP"):
        return None
    if data[12:16] == b"VP8X" and (data[20] & 0x12) == 0x10:
        return tuple(int.from_bytes(data[i:i+3], "little") + 1 for i in (24, 27))
    if data[12:16] == b"VP8L" and data[20] == 0x2F and data[24] & 0x10:
        size = int.from_bytes(data[21:25], "little")
        return (size & 0x3FFF) + 1, ((size >> 14) & 0x3FFF) + 1
    return None


def theme_directories(pet):
    groups = {i: Path(group) for group, indices in THEME_GROUPS.items() for i in indices}
    if groups.keys() != THEMES.keys():
        raise ValueError(f"主题编号与分类不一致 {sorted(groups.keys() ^ THEMES.keys())}")
    directories = {i: groups[i] / theme for i, theme in THEMES.items()}
    expected = set(directories.values())
    if len(expected) != len(THEMES):
        raise ValueError("同一分类中存在重名主题")
    actual = {path.relative_to(pet) for group in THEME_GROUPS
              for path in (pet / group).iterdir() if path.is_dir()}
    actual.update(path.relative_to(pet) for path in pet.glob("Actions[0-9][0-9]") if path.is_dir())
    if actual != expected:
        raise ValueError(f"主题目录与 THEMES 不一致 {sorted(str(path) for path in actual ^ expected)}")
    return directories


def read_actions(pet, directory, seen):
    manifest = pet / directory / "actions.tsv"
    data = manifest.read_bytes()
    if len(data) > 65536 or b"\r" in data or data.startswith(b"\xef\xbb\xbf"):
        raise ValueError(f"{manifest} 需使用 UTF-8 无 BOM、LF 换行，最大 64 KiB")
    for line_no, row in enumerate(data.decode("utf-8").split("\n"), 1):
        if not row.strip() or row.startswith("#"):
            continue
        # 前八列与 PetHost 的 Sequence::load 一致。第九列是预览用的中文名。
        fields = row.split("\t")
        if (len(fields) != 9 or not fields[8].strip() or not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", fields[0])
                or not all(re.fullmatch("[0-9]+", value) for value in fields[1:8])):
            raise ValueError(f"{manifest} 第 {line_no} 行需要九列，末列为中文显示名")
        cols, fps, enter, loop, repeat, leave, mirror = map(int, fields[1:8])
        frames = enter + loop + leave
        if (not 1 <= cols <= 32 or fps not in (12, 24) or not loop or frames > 256
                or frames > cols * 54 or not 1 <= repeat <= 100 or mirror > 1):
            raise ValueError(f"{manifest} 第 {line_no} 行超出宿主支持的范围")
        stem = fields[0]
        if stem.lower() in seen:
            raise ValueError(f"{manifest} 第 {line_no} 行动作 ID 重复：{stem}")
        seen.add(stem.lower())
        name = f"RMT_{stem}.webp"
        sheet = (manifest.parent / name).read_bytes()
        size = (cols * 300, (frames + cols - 1) // cols * 300)
        if webp_size(sheet) != size:
            raise ValueError(f"{manifest.parent / name} 需要 {size} 的透明 WebP 图集，最大 16 MiB")
        yield row, [stem, fields[8].strip(), (directory / name).as_posix(),
                    cols, fps, enter, loop, leave, repeat]


def contents(source):
    return source.read_bytes() if isinstance(source, Path) else source


def split_archives(files, limit):
    # 静态 WebP 原样存储。每卷都是独立 ZIP，不拆开单张图集，遵守附件大小限制。
    groups, used, names = [], 22, []  # 无 ZIP64、无注释时的目录尾
    for name, source in files.items():
        length = source.stat().st_size if isinstance(source, Path) else len(source)
        entry_size = length + 76 + 2 * len(name.encode("ascii"))
        if entry_size + 22 > limit:
            raise ValueError(f"{name} 超出发行资源大小限制")
        if used + entry_size > limit:
            groups.append((names, used))
            names, used = [], 22
        names.append(name)
        used += entry_size
    groups.append((names, used))
    if len(groups) > 9:
        raise ValueError("单个桌宠扩展最多支持 9 个附件")
    return groups


def write_archive(path, names, files, digests):
    # 固定时间和平台，逐张写入，避免同时持有整包 WebP 和 ZIP。
    with zipfile.ZipFile(path, "w") as archive:
        for name in names:
            data = contents(files[name])
            if hashlib.sha256(data).hexdigest() != digests[name]:
                raise ValueError(f"打包期间素材发生变化，请重试 {name}")
            info = zipfile.ZipInfo(name)
            info.create_system = 0
            archive.writestr(info, data)


def sync_layout(layout, purposes):
    for names in [layout["bundles"], layout["shared"], layout["universal"],
                  layout["required_by_arch"]["x64"], layout["required_by_arch"]["x86"]]:
        names[:] = [name for name in names if not PACK.fullmatch(name)]
        index = names.index("Audio.zip") + 1
        names[index:index] = purposes
    layout["purposes"] = {name: text for name, text in layout["purposes"].items() if not PACK.fullmatch(name)}
    layout["purposes"].update(purposes)


def sync_file(path, text, update):
    current = path.read_bytes() if path.exists() else b""
    if path.suffix == ".ahk" or not current or b"\r\n" in current:
        text = text.replace("\n", "\r\n")
    data = text.encode("utf-8")
    if current != data:
        if not update:
            raise ValueError(f"{path.name} 已过期，请运行 python -B Scripts/SyncPetActions.py --update")
        path.write_bytes(data)


def sync(update=False, output=None):
    policy = ROOT / "Scripts/ResourceLayout.json"
    catalog = ROOT / "Main/Util/PetActionPacks.ahk"
    pet = ROOT / "Images/Soft/Pet"
    layout = json.loads(policy.read_bytes())
    lines = ["#Requires AutoHotkey v2.0", "", "; 由 Scripts/SyncPetActions.py --update 生成。",
             "RmtPetActionPacks() {", "    packs := []"]
    purposes, archives = {}, []
    preview, seen = [], set()
    action_ids = {"chibi": [], "anime": []}
    manifests = {key: [] for key in EXTRAS}
    sheets = {key: {} for key in EXTRAS}
    legacy = {}
    directories = theme_directories(pet)
    seen.update(key.lower() for group in RETIRED_LEGACY.values() for key in group)
    for index, theme in THEMES.items():
        directory = directories[index]
        unlisted = {path.name for path in (pet / directory).glob("*.webp")}
        for row, action in read_actions(pet, directory, seen):
            style = "chibi"
            if index in ANIME_THEMES or action[0] in ANIME_ACTIONS:
                style = "anime"
            action_ids[style].append(action[0])
            folder = style.title() + ("1" if index in FIRST_PACK_THEMES else "2")
            preview.append("  " + json.dumps([theme, *action, style, folder], ensure_ascii=False))
            manifests[folder].append(row)
            path = pet / action[2]
            sheets[folder][path.name] = path
            # 旧混合包装在 Extensions/ActionsXX，卸载清单必须保留历史目录名。
            legacy[path.name] = f"Actions{index:02d}" if index <= LEGACY_THEME_COUNT else ""
            unlisted.discard(path.name)
        if unlisted:
            raise ValueError(f"{directory}/actions.tsv 未登记全部图集 {sorted(unlisted)}")

    missing = ANIME_ACTIONS.difference(action_ids["anime"])
    if missing:
        raise ValueError(f"缺少已登记的动漫动作 {sorted(missing)}")
    header = ("#pragma once\n#include <string_view>\n\n"
              "// 由 Scripts/SyncPetActions.py --update 生成，按当前清单过滤旧帧表。\n")
    for style, ids in action_ids.items():
        header += f'constexpr std::string_view {style}ActionIds = "|{"|".join(ids)}|";\n'
    sync_file(ROOT / "Plugins/PetHost/LegacyActions.h", header, update)
    for folder, (extra_count, old_dir, extras) in EXTRAS.items():
        files = sheets[folder]
        for relative in extras:
            path = pet / relative
            if path.name in legacy or webp_size(path.read_bytes()) is None:
                raise ValueError(f"专用动作重名或图集格式错误 {path}")
            files[path.name] = path
            legacy[path.name] = old_dir
        rows = manifests[folder]
        frame_table = ("\n".join(rows) + "\n").encode("utf-8")
        if not rows or len(frame_table) > 65536:
            raise ValueError(f"{folder} 缺少动作或合并帧表超出 64 KiB")
        files["actions.tsv"] = frame_table
        digests = {key: hashlib.sha256(contents(source)).hexdigest() for key, source in files.items()}
        groups = split_archives(files, layout["max_asset_bytes"])
        label = ("Q版" if folder.startswith("Chibi") else "动漫") + "扩展 " + folder[-1]
        total = 0
        for part, (names, size) in enumerate(groups, 1):
            suffix = f"_{part}of{len(groups)}" if len(groups) > 1 else ""
            name = f"Pet{folder}{suffix}.zip"
            if part == 1:
                first = name
            purposes[name] = f"桌宠{label}" + (f"（{part}/{len(groups)}）" if suffix else "")
            archives.append((name, names, files, digests, size))
            total += size
        count = len(rows) + extra_count
        lines.append(f'    packs.Push({{folder:"{folder}", archive:"{first}", count:{count}, bytes:{total}, files:Map(')
        lines.append(",\n".join(f'        "{key}", ["{sha}", "{legacy.get(key, "")}"]' for key, sha in digests.items()))
        lines.append("    )})")
        retired = [f'"RMT_{key}.webp", "Actions{index:02d}"'
                   for key, index in RETIRED_LEGACY.get(folder, {}).items()]
        if retired:
            lines.append(f'    packs[-1].retired := Map({", ".join(retired)})')
        print(f"{folder}  {count} 个动作  {len(groups)} 个附件  {total} 字节")
    lines.extend(["    return packs", "}", ""])
    sync_layout(layout, purposes)
    if layout != json.loads(policy.read_bytes()):
        sync_file(policy, json.dumps(layout, ensure_ascii=False, indent=2) + "\n", update)
    sync_file(catalog, "\n".join(lines), update)
    body = "\n" + ",\n".join(preview) + "\n" if preview else ""
    sync_file(pet / "actions.js", f"window.petActions = [{body}];\n", update)
    if output:
        output.mkdir(parents=True, exist_ok=True)
        for name, names, files, digests, size in archives:
            write_archive(output / name, names, files, digests)
            if (output / name).stat().st_size != size:
                raise ValueError(f"{name} 实际打包字节数与清单不符")
    print(f"已核对 {len(EXTRAS)} 个桌宠扩展包")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="只核对清单（默认）")
    mode.add_argument("--update", action="store_true", help="同步预览索引、下载摘要、大小与发行资源清单")
    parser.add_argument("--output", type=Path, help="核对通过后将扩展包写入指定目录")
    args = parser.parse_args()
    try:
        sync(args.update, args.output)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
