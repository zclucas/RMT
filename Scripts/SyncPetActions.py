"""同步桌宠主题包的下载清单和预览索引，校验帧表，按需输出与发行版相同的 ZIP。

python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check [--output Test/output/PetActions]
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import zipfile

ROOT = Path(__file__).resolve().parents[1]
THEMES = ("活力运动", "日常问候", "桌边生活", "竞技赛场", "乐器演奏",
          "魔法练习", "四季物语", "甜点时光", "动物伙伴", "冒险剧场",
          "主角登场", "兵器对决", "极限挑战", "迷宫寻宝", "星际远征",
          "奇幻职业", "游乐街机", "童话舞台", "海岛奇遇", "机关工坊")
PACK = re.compile(r"PetActions[0-9]{2}\.zip")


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


def read_pack(manifest, seen):
    data = manifest.read_bytes()
    if len(data) > 65536 or b"\r" in data or data.startswith(b"\xef\xbb\xbf"):
        raise ValueError(f"{manifest} 需使用 UTF-8 无 BOM、LF 换行，最大 64 KiB")
    files, actions = {}, []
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
        files[name] = sheet
        actions.append([stem, fields[8].strip(), f"{manifest.parent.name}/{name}",
                        cols, fps, enter, loop, leave, repeat])
    if files:
        files[manifest.name] = data
    return files, actions


def pack_zip(files):
    # WebP 已压缩。固定时间和平台、原样存储，避免依赖不同打包机的压缩库版本。
    stream = io.BytesIO()
    with zipfile.ZipFile(stream, "w") as archive:
        for name, data in files.items():
            info = zipfile.ZipInfo(name)
            info.create_system = 0
            archive.writestr(info, data)
    return stream.getvalue()


def sync_layout(layout, purposes):
    for names in [layout["bundles"], layout["shared"], layout["universal"],
                  layout["required_by_arch"]["x64"], layout["required_by_arch"]["x86"]]:
        names[:] = [name for name in names if not PACK.fullmatch(name)]
        index = names.index("PetSleep.zip") + 1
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
    titles = json.dumps(THEMES, ensure_ascii=False)
    lines = ["#Requires AutoHotkey v2.0", "", "; 由 Scripts/SyncPetActions.py --update 生成。",
             "RmtPetActionPacks() {", f"    titles := GetLangArr({titles})", "    packs := []"]
    purposes, packs = {}, []
    preview, seen = [], set()
    for manifest in sorted(pet.glob("Actions[0-9][0-9]/actions.tsv")):
        files, actions = read_pack(manifest, seen)
        if not files:
            continue
        folder = manifest.parent.name
        index = int(folder[-2:])
        if not 1 <= index <= len(THEMES):
            raise ValueError(f"请在 THEMES 登记 {folder} 的名称，并同步语言包")
        name = f"Pet{folder}.zip"
        size = len(pack_zip(files))
        if size > layout["max_asset_bytes"]:
            raise ValueError(f"{name} 超出发行资源大小限制")
        theme = THEMES[index-1]
        purposes[name] = f"桌宠{theme}动画"
        preview.extend("  " + json.dumps([theme, *row], ensure_ascii=False) for row in actions)
        digests = {key: hashlib.sha256(data).hexdigest() for key, data in files.items()}
        packs.append((name, manifest, digests))
        lines.append(f'    packs.Push({{folder:"{folder}", title:titles[{index}], bytes:{size}, files:Map(')
        lines.append(",\n".join(f'        "{key}", "{sha}"' for key, sha in digests.items()))
        lines.append("    )})")
        print(f"{name}  {len(files)-1} 个动作  {size} 字节")
    lines.extend(["    return packs", "}", ""])
    sync_layout(layout, purposes)
    if layout != json.loads(policy.read_bytes()):
        sync_file(policy, json.dumps(layout, ensure_ascii=False, indent=2) + "\n", update)
    sync_file(catalog, "\n".join(lines), update)
    body = "\n" + ",\n".join(preview) + "\n" if preview else ""
    sync_file(pet / "actions.js", f"window.petActions = [{body}];\n", update)
    if output:
        output.mkdir(parents=True, exist_ok=True)
        for name, manifest, digests in packs:
            files = {key: (manifest.parent / key).read_bytes() for key in digests}
            if {k: hashlib.sha256(v).hexdigest() for k, v in files.items()} != digests:
                raise ValueError(f"打包期间素材发生变化，请重试 {name}")
            (output / name).write_bytes(pack_zip(files))
    print(f"已核对 {len(packs)} 个桌宠主题包")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="只核对清单（默认）")
    mode.add_argument("--update", action="store_true", help="同步预览索引、下载摘要、大小与发行资源清单")
    parser.add_argument("--output", type=Path, help="核对通过后将主题包写入指定目录")
    args = parser.parse_args()
    try:
        sync(args.update, args.output)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
