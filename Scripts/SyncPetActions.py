"""同步主桌宠和外设动画各自的下载清单和预览索引，校验帧表，按需输出独立 ZIP。

python -B Scripts/SyncPetActions.py --update
python -B Scripts/SyncPetActions.py --check [--output Test/output/PetActions]
python -B Scripts/SyncPetActions.py --check --output Test/output/PetMini --packs Mini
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
    31: "桌面互动", 32: "相伴时光", 33: "悠闲日常", 34: "怪猎",
    35: "手作生活", 36: "体能挑战", 37: "秘境探索", 38: "猎装互动",
}
SCENE_THEMES = {31, 32, 33, 35, 36, 37, 38}
THEME_GROUPS = {
    "主题": range(1, 21),
    "Q版/主题": range(26, 39),
}
# 旧版先按 20 个混合主题分发，后来按画风分为两包。保留两种目录供升级和卸载。
LEGACY_THEME_COUNT = 20
LEGACY_FIRST_THEMES = {*range(1, 11), 26, 27, 31}
# 相伴时光曾拆成两包。按当时的 ID 定位旧副本，避免插入或重排帧表后清错目录。
LEGACY_FIRST_COMPANIONS = {f"{scene}{part}" for scene in ("Study", "Listen", "Cinema", "Work", "Draw")
                           for part in range(1, 4)}
CHIBI_PACKS = {
    "ChibiTouch": ("桌面互动", {2, 3, 31, 32}),
    "ChibiLife": ("休闲生活", {5, 7, 8, 9, 33, 35}),
    "ChibiSport": ("运动竞技", {1, 17, 26, 27, 28, 29, 30, 36}),
    "ChibiQuest": ("奇幻冒险", {6, 10, 14, 15, 16, 18, 19, 20, 37}),
    "ChibiHunt": ("怪猎·动作", {34}),
    "ChibiHuntTouch": ("怪猎·交互", {38}),
}
# 设备只决定素材来源及允许的触发标签。所有外设共用 Mini 扩展和一张帧表。
MINI_TAGS = {
    "Keys": {"KeyHop", "KeyRush", "KeyTired", "KeyHold", "KeyChord", "KeySpace", "KeyEnter", "KeyErase"},
    "Mouse": {"MouseChase", "MouseTap", "MouseMenu", "MouseWheel", "MouseDrag", "MouseDouble"},
    "Pad": {"PadLeft", "PadRight", "PadDpad", "PadFace", "PadShoulder", "PadTrigger"},
}
ANIME_THEMES = {4, 11, 12, 13}
ANIME_ACTIONS = {"Arabesque", "FoilLunge",
                 "FrostWard", "ThunderSlam", "GaleKick", "FlameUppercut",
                 "SpeedSkate", "IndyGrab",
                 "BackTuck", "StarShield", "Boomerang", "FallingSlash"}

# 仅登记曾随混合包分发的旧文件，供原目录及分包升级清理。
RETIRED_LEGACY = {
    "ChibiSport": {"Dribble": 1, "BicepsCurl": 1},
    "Anime1": {"SnapKick": 1, "Handstand": 4, "Hurdles": 4, "VolleyPass": 4,
               "LateralBound": 4, "StaffThrust": 10, "TwinArc": 10},
}

# 专用动作由宿主控制时序，不写入通用帧表。旧扩展目录供升级用户卸载。
# 每项依次是动作数、旧独立扩展目录、旧 Q 版分包目录、仓库内的图集相对路径。
EXTRAS = {
    "ChibiTouch": (2, "", "Chibi1", ("Read/RMT_Read_Loop.webp", "Idle/RMT_Dizzy.webp")),
    "ChibiLife": (2, "Sleep", "Chibi2", ("Doze/RMT_Doze_Loop.webp", "Sleep/RMT_Sleep_Loop.webp")),
    "ChibiSport": (0, "", "", ()),
    "ChibiQuest": (0, "", "", ()),
    "ChibiHunt": (0, "", "", ()),
    "ChibiHuntTouch": (0, "", "", ()),
    "Anime1": (1, "Soccer", "", ("Soccer/RMT_Run_Loop.webp", "Soccer/RMT_Shoot.webp")),
    "Anime2": (1, "Iaido", "", ("Iaido/RMT_Iaido_Loop.webp",)),
    "Mini": (0, "", "", ()),
}
PACK = re.compile(r"Pet(?:Actions[0-9]{2}|Sleep|Iaido|Soccer|(?:Chibi[12]|"
                  + "|".join(EXTRAS) + r")(?:_\d+of\d+)?)\.zip")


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
    assigned = [i for _, indices in CHIBI_PACKS.values() for i in indices]
    if sorted(assigned) != sorted(THEMES.keys() - ANIME_THEMES):
        raise ValueError("每个含 Q 版动作的主题必须指定一个默认扩展包，不能重复或遗漏")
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


def table_rows(manifest):
    data = manifest.read_bytes()
    if len(data) > 65536 or b"\r" in data or data.startswith(b"\xef\xbb\xbf"):
        raise ValueError(f"{manifest} 需使用 UTF-8 无 BOM、LF 换行，最大 64 KiB")
    for line_no, row in enumerate(data.decode("utf-8").split("\n"), 1):
        if not row.strip() or row.startswith("#"):
            continue
        yield line_no, row


def lossless_webp(data):
    # 带元数据的图集先写 VP8X 画布，按 RIFF 区块寻找真正的无损图像。
    pos = 12
    while pos + 8 <= len(data):
        chunk = data[pos:pos + 4]
        size = int.from_bytes(data[pos + 4:pos + 8], "little")
        if pos + 8 + size > len(data) or chunk == b"VP8 ":
            return False
        if chunk == b"VP8L":
            return size >= 5 and data[pos + 8] == 0x2F
        pos += 8 + size + (size & 1)
    return False


def read_actions(pet, directory, seen, *, mini=False):
    cell = 80 if mini else 300
    unlisted = {path.name for path in (pet / directory).glob("*.webp")}
    manifest = pet / directory / "actions.tsv"
    for line_no, row in table_rows(manifest):
        # 前八列与 PetHost 的 Sequence::load 一致。第九列是预览用的中文名。
        fields = row.split("\t")
        if (len(fields) != 9 or not fields[8].strip() or not re.fullmatch(r"[a-zA-Z0-9_-]{1,64}", fields[0])
                or not all(re.fullmatch("[0-9]+", value) for value in fields[1:8])):
            raise ValueError(f"{manifest} 第 {line_no} 行需要九列，末列为中文显示名")
        cols, fps, enter, loop, repeat, leave, mirror = map(int, fields[1:8])
        if mini and fps != 24:
            raise ValueError(f"{manifest} 第 {line_no} 行外设图集需使用 24 FPS")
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
        size = (cols * cell, (frames + cols - 1) // cols * cell)
        if webp_size(sheet) != size:
            raise ValueError(f"{manifest.parent / name} 需要 {size} 的透明 WebP 图集，最大 16 MiB")
        if mini and not lossless_webp(sheet):
            raise ValueError(f"{manifest.parent / name} 外设图集需采用无损 WebP")
        unlisted.discard(name)
        yield row, [stem, fields[8].strip(), (directory / name).as_posix(),
                    cols, fps, enter, loop, leave, repeat]
    if unlisted:
        raise ValueError(f"{manifest} 未登记全部图集 {sorted(unlisted)}")


def read_scenes(manifest, action_themes):
    scenes, seen, assigned = [], set(), set()
    themes = {THEMES[i] for i in SCENE_THEMES}
    for line_no, row in table_rows(manifest):
        fields = row.split("\t")
        if (len(fields) != 4 or fields[0] not in themes or not fields[2].strip()
                or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", fields[1])):
            raise ValueError(f"{manifest} 第 {line_no} 行需要主题名、场景 ID、中文集名和动作列表")
        theme, scene_id, title, actions = fields
        if scene_id.lower() in seen:
            raise ValueError(f"{manifest} 第 {line_no} 行场景 ID 重复：{scene_id}")
        seen.add(scene_id.lower())
        stems = actions.split(",")
        if not 1 <= len(stems) <= 5 or not all(stem in action_themes for stem in stems):
            raise ValueError(f"{manifest} 第 {line_no} 行需列出 1～5 个已登记的 Q 版动作：{actions}")
        # 每个片段只归一个场景，旧主题动作只用作前作。
        for position, stem in enumerate(stems):
            if stem in assigned:
                raise ValueError(f"{manifest} 第 {line_no} 行重复编排动作 {stem}")
            if action_themes[stem] != theme and (position or action_themes[stem] in themes):
                raise ValueError(f"{manifest} 第 {line_no} 行动作 {stem} 不属于主题 {theme}")
            assigned.add(stem)
        scenes.append([theme, scene_id, title.strip(), stems])
    missing = {stem for stem, theme in action_themes.items() if theme in themes} - assigned
    if missing:
        raise ValueError(f"{manifest} 未登记全部场景动作 {sorted(missing)}")
    return scenes


# 允许多个同类标签指向一个入口。标签的结束方式由宿主事件决定。
DAILY_TAGS = {"General", "Meal", "Lunch", "Night"}
ONCE_TAGS = {"Touch1", "Touch2", "Touch3", "Touch4", "Double1", "Double2", "Double3", "Double4",
             "Alert1", "Alert2", "Alert3"}
CONTEXT_TAGS = {"Rain", "Snow", "Sunny", "Cold", "Hot", "Sick", "Hungry", "CpuBusy", "GpuBusy"}
DIALOGUE_TAGS = {"SaluteHi", "HomeAgain", "Farewell", "Grateful", "Compliment",
                 "RootFor", "BlueMood", "BirthdayWish", "Thirsty", "SleepWell"}
HOLD_TAGS = {"Wake", "Think", "Follow"}
FINISH_TAGS = {"Drag", "Cmd", "Task", "Chat", "Hear", "Speak"}


def read_programs(manifest, action_themes, scenes):
    # 不从画风、主题或默认轮数推导标签。先整理可引用的入口，未标注者只供点播。
    if {"Read", "Doze"}.intersection(action_themes):
        raise ValueError(f"{manifest} Read 与 Doze 保留给专用动作")
    grouped = {stem for _, _, _, stems in scenes for stem in stems}
    independent = set(action_themes) - grouped
    daily = {key: key for key in independent}
    interactive = {}
    for theme, key, _, stems in scenes:
        if theme in (THEMES[31], THEMES[38]):
            interactive.update((stem, stems) for stem in stems)
            continue
        if key in action_themes or key in ("Read", "Doze"):
            raise ValueError(f"{manifest} 日常场景与动作 ID 冲突 {key}")
        # 原主题动作可以单独播放，旧版扩展也可能只装了后续整组。
        prefix = "?" if len(stems) > 1 and action_themes[stems[0]] != theme else ""
        daily[key] = prefix + ",".join(stems)
    daily.update(Read="Read", Doze="Doze")

    programs, loops = [], []
    seen, paths = set(), set()
    for line_no, row in table_rows(manifest):
        location = f"{manifest} 第 {line_no} 行"
        fields = row.split("\t")
        if not 2 <= len(fields) <= 4:
            raise ValueError(f"{location} 需要入口 ID、标签，持续互动另填步骤和正常收尾")
        key, labels, *parts = fields
        if key == "@loop":
            if parts:
                raise ValueError(f"{location} @loop 仅需填写片段列表")
            for stem in labels.split(","):
                if stem not in action_themes or stem in interactive or stem in loops:
                    raise ValueError(f"{location} 手动循环片段未登记、属于互动或重复 {stem}")
                loops.append(stem)
            continue
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", key) or key.lower() in seen:
            raise ValueError(f"{location} 入口 ID 非法或重复 {key}")
        seen.add(key.lower())
        names = labels.split(",")
        tags = set(names)
        if len(tags) != len(names):
            raise ValueError(f"{location} 同一入口标签重复 {labels}")
        end = ""
        if tags & DIALOGUE_TAGS:
            if len(names) != 1 or key not in interactive or parts or not any(
                    scene == ("Ranger" if theme == THEMES[38] else "") + names[0] and key in ids
                    for theme, scene, _, ids in scenes):
                raise ValueError(f"{location} 对话回应必须属于同名场景 {key}")
            steps = key
        elif tags & CONTEXT_TAGS:
            # 情景可以有多个回应，但必须属于同一互动场景。
            if action_themes.get(key) == THEMES[38]:
                signals = {"RangerWeather": {"Rain", "Snow", "Sunny"},
                           "RangerComfort": {"Cold", "Hot", "Sick"},
                           "RangerEnergy": {"Hungry", "CpuBusy", "GpuBusy"}}
                valid = any(key in ids and tags <= signals.get(scene, set()) for _, scene, _, ids in scenes)
            else:
                valid = tags == {{"RainBoot": "Rain", "WarmHands": "Cold", "EmptyBowl": "Hungry"}.get(key, key)}
            if not valid or key not in interactive or parts:
                raise ValueError(f"{location} 情景提示未绑定对应的桌面互动动作 {key}")
            steps = key
        elif tags <= DAILY_TAGS:
            if parts or key not in daily:
                raise ValueError(f"{location} 日常入口只能引用独立动作或完整场景 {key}")
            steps = daily[key]
        elif tags <= ONCE_TAGS | DAILY_TAGS:
            # 独立动作既可以在空闲时播，也能作为一次点击或提醒的反馈。
            if parts or not (key in independent or (key in interactive and tags <= ONCE_TAGS)):
                raise ValueError(f"{location} 单次互动需要引用独立动作或桌面互动片段 {key}")
            steps = key
        elif tags <= HOLD_TAGS or tags <= FINISH_TAGS:
            if len(parts) != (2 if tags <= FINISH_TAGS else 1) or key in daily or key in action_themes:
                raise ValueError(f"{location} 持续互动的入口、步骤或收尾不匹配 {key}")
            steps = parts[0]
            end = parts[1] if len(parts) == 2 else ""
            # 可像 Speak 和 Follow 那样省略准备动作，但不能跨组拼接、倒序或引用不存在的收尾。
            sequence = steps.split(",") + parts[1:]
            scene = interactive.get(sequence[0], [])
            if [stem for stem in scene if stem in sequence] != sequence:
                raise ValueError(f"{location} 互动片段须按同一场景顺序登记，不能重复 {sequence}")
        else:
            raise ValueError(f"{location} 未知或混用不同播放方式的标签 {labels}")
        if (steps, end) in paths:
            raise ValueError(f"{location} 同一编排请合并为一个多标签入口 {key}")
        paths.add((steps, end))
        programs.append((key, "|" + labels.replace(",", "|") + "|", steps, end))
    if not programs:
        raise ValueError(f"{manifest} 未登记任何动画入口")
    return programs, loops


def mini_program_header(manifest, owners):
    header = ["struct MiniProgram { std::string_view id,tags; };",
              "inline constexpr MiniProgram miniPrograms[] = {"]
    seen = set()
    for line_no, row in table_rows(manifest):
        key, _, labels = row.partition("\t")
        folder = owners.get(key)
        if not folder or key in seen:
            raise ValueError(f"{manifest} 第 {line_no} 行外设动作未登记或重复 {key}")
        seen.add(key)
        tags = labels.split(",")
        if len(set(tags)) != len(tags) or not set(tags) <= MINI_TAGS[folder]:
            raise ValueError(f"{manifest} 第 {line_no} 行 {folder} 的标签错误或重复 {labels}")
        header.append(f'    {{"{key}", "|{"|".join(tags)}|"}},')
    missing = owners.keys() - seen
    if missing:
        raise ValueError(f"{manifest} 未登记外设动作标签 {sorted(missing)}")
    return "\n".join(header) + "\n};\n"


def preview_array(name, rows):
    body = ",\n".join("  " + json.dumps(row, ensure_ascii=False) for row in rows)
    return f"window.{name} = [\n{body}\n];\n" if rows else f"window.{name} = [];\n"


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
        raise ValueError("单个动画扩展最多支持 9 个附件")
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


def sync(update=False, output=None, packs=None):
    policy = ROOT / "Scripts/ResourceLayout.json"
    catalog = ROOT / "Main/Util/PetActionPacks.ahk"
    pet = ROOT / "Pet"
    layout = json.loads(policy.read_bytes())
    builtins = layout["pet_builtins"]
    if len(builtins) != 10 or len({path.lower() for path in builtins}) != 10:
        raise ValueError("主桌宠和外设动画共需 10 张互不重复的内置图集")
    for path in builtins:
        if (not re.fullmatch(r"Pet/(Idle|Mini/(Idle|Sit|WalkLeft))/RMT_[A-Za-z0-9_-]+\.webp", path)
                or webp_size((ROOT / path).read_bytes()) is None):
            raise ValueError(f"内置动画图集路径或格式错误 {path}")
    lines = ["#Requires AutoHotkey v2.0", "", "; 由 Scripts/SyncPetActions.py --update 生成。",
             "RmtPetActionPacks() {", "    packs := []"]
    purposes, archives = {}, []
    actions, preview, seen = [], [], set()
    manifests = {key: [] for key in EXTRAS}
    sheets = {key: {} for key in EXTRAS}
    legacy, old_chibi = {}, {}
    directories = theme_directories(pet)
    seen.update(key.lower() for group in RETIRED_LEGACY.values() for key in group)
    for index, directory in directories.items():
        for row, action in read_actions(pet, directory, seen):
            style = "chibi"
            if index in ANIME_THEMES or action[0] in ANIME_ACTIONS:
                style = "anime"
            first = index in LEGACY_FIRST_THEMES or (index == 32 and action[0] in LEGACY_FIRST_COMPANIONS)
            previous = style.title() + ("1" if first else "2")
            actions.append((THEMES[index], row, action, style, previous))
            path = pet / action[2]
            if style == "chibi" and index < 34:
                old_chibi[path.name] = previous
            # 旧混合包装在 Extensions/ActionsXX，卸载清单必须保留历史目录名。
            legacy[path.name] = f"Actions{index:02d}" if index <= LEGACY_THEME_COUNT else ""

    anime_ids = [a[0] for _, _, a, style, _ in actions if style == "anime"]
    missing = ANIME_ACTIONS.difference(anime_ids)
    if missing:
        raise ValueError(f"缺少已登记的动漫动作 {sorted(missing)}")
    chibi_themes = {a[0]: theme for theme, _, a, style, _ in actions if style == "chibi"}
    scenes = read_scenes(pet / "scenes.tsv", chibi_themes)
    programs, loops = read_programs(pet / "tags.tsv", chibi_themes, scenes)
    # 先确定整组场景的归属，再按原预览顺序写入一次。前作随续篇分发，单独安装也能完整播放。
    by_theme = {THEMES[i]: folder for folder, (_, indices) in CHIBI_PACKS.items() for i in indices}
    by_scene = {stem: by_theme[theme] for theme, _, _, stems in scenes for stem in stems}
    for theme, row, action, style, previous in actions:
        folder = previous if style == "anime" else by_scene.get(action[0], by_theme[theme])
        preview.append([theme, *action, style, folder])
        manifests[folder].append(row)
        path = pet / action[2]
        sheets[folder][path.name] = path
    # 外设与主桌宠只共用帧表格式和分发流程。80 像素图集不进入主桌宠预览、场景和宿主候选。
    mini_preview = []
    mini_sources = {}
    for device in MINI_TAGS:
        for row, action in read_actions(pet, Path("Mini") / device, seen, mini=True):
            mini_sources[action[0]] = device
            mini_preview.append(["外设动画", *action, "mini", "Mini"])
            manifests["Mini"].append(row)
            path = pet / action[2]
            sheets["Mini"][path.name] = path
    header = ("#pragma once\n#include <string_view>\n\n"
              "// 由 Scripts/SyncPetActions.py --update 生成，包含播放编排与旧帧表过滤清单。\n")
    header += f'constexpr std::string_view animeActionIds = "|{"|".join(anime_ids)}|";\n'
    header += "struct PetProgram { std::string_view id,tags,steps,end; };\n"
    header += "inline constexpr PetProgram petPrograms[] = {\n"
    for key, tags, steps, end in programs:
        header += f'    {{"{key}", "{tags}", "{steps}", "{end}"}},\n'
    header += "};\n"
    header += f'constexpr std::string_view petManualLoops = "|{"|".join(loops)}|";\n'
    header += "constexpr std::string_view chibiPackIds[] = {\n"
    for folder in CHIBI_PACKS:
        ids = [row.partition("\t")[0] for row in manifests[folder]]
        header += f'    "|{"|".join(ids)}|",\n'
    header += "};\n"
    # 同一武器或剧情的候选按叙事顺序排列。首选紧接下一段，缺包时允许同组内跳选。
    families = {}
    for theme, key, *rest in preview:
        if rest[-1] == "ChibiQuest":
            families.setdefault(theme, []).append(key)
    hunts = set(row.split("\t")[0] for row in manifests["ChibiHunt"])
    for line in (pet / "hunt-groups.tsv").read_text(encoding="utf-8").splitlines():
        name, stems = line.split("\t")
        group = stems.split(",")
        if name in families or len(group) < 2:
            raise ValueError(f"狩猎衔接组无效 {name}")
        for key in group:
            if key not in hunts:
                raise ValueError(f"狩猎衔接动作重复或不存在 {key}")
            hunts.remove(key)
        families[name] = group
    if hunts:
        raise ValueError(f"狩猎动作未登记衔接组 {sorted(hunts)}")
    header += "constexpr std::string_view petFamilies[] = {\n"
    for group in families.values():
        header += f'    "|{"|".join(group)}|",\n'
    header += "};\n"
    header += mini_program_header(pet / "Mini/tags.tsv", mini_sources)
    sync_file(ROOT / "Plugins/PetHost/LegacyActions.h", header, update)
    for folder, (extra_count, old_dir, old_pack, extras) in EXTRAS.items():
        files = sheets[folder]
        for relative in extras:
            path = pet / relative
            if path.name in legacy or webp_size(path.read_bytes()) is None:
                raise ValueError(f"专用动作重名或图集格式错误 {path}")
            files[path.name] = path
            legacy[path.name] = old_dir
            old_chibi[path.name] = old_pack
        rows = manifests[folder]
        frame_table = ("\n".join(rows) + "\n").encode("utf-8")
        if not rows or len(frame_table) > 65536:
            raise ValueError(f"{folder} 缺少动作或合并帧表超出 64 KiB")
        files["actions.tsv"] = frame_table
        digests = {key: hashlib.sha256(contents(source)).hexdigest() for key, source in files.items()}
        groups = split_archives(files, layout["max_asset_bytes"])
        if folder == "Mini":
            label = "外设动画"
        elif folder in CHIBI_PACKS:
            label = ("主桌宠 · " if folder.startswith("ChibiHunt") else "主桌宠 · Q版") + CHIBI_PACKS[folder][0]
        else:
            label = "主桌宠 · 动漫扩展 " + folder[-1]
        total = 0
        for part, (names, size) in enumerate(groups, 1):
            suffix = f"_{part}of{len(groups)}" if len(groups) > 1 else ""
            name = f"Pet{folder}{suffix}.zip"
            if part == 1:
                first = name
            purposes[name] = label + (f"（{part}/{len(groups)}）" if suffix else "")
            if not packs or folder in packs:
                archives.append((name, names, files, digests, size))
            total += size
        count = len(rows) + extra_count
        lines.append(f'    packs.Push({{folder:"{folder}", archive:"{first}", count:{count}, bytes:{total}, files:Map(')
        lines.append(",\n".join(f'        "{key}", ["{sha}", "{legacy.get(key, "")}", "{old_chibi.get(key, "")}"]'
                                for key, sha in digests.items()))
        lines.append("    )})")
        retired = [f'"RMT_{key}.webp", "Actions{index:02d}"'
                   for key, index in RETIRED_LEGACY.get(folder, {}).items()]
        if retired:
            lines.append(f'    packs[-1].retired := Map({", ".join(retired)})')
        print(f"{label}（{folder}）  {count} 个动作  {len(groups)} 个附件  {total} 字节")
    lines.extend(["    return packs", "}", ""])
    sync_layout(layout, purposes)
    if layout != json.loads(policy.read_bytes()):
        sync_file(policy, json.dumps(layout, ensure_ascii=False, indent=2) + "\n", update)
    sync_file(catalog, "\n".join(lines), update)
    script = preview_array("petActions", preview)
    if scenes:
        script += preview_array("petScenes", scenes)
    # 新作的三轮审片与宿主一次性事件的实际轮数分开。
    review = [stem for theme, scene, _, stems in scenes
              if scene in DIALOGUE_TAGS or theme in (THEMES[35], THEMES[36], THEMES[37], THEMES[38])
              for stem in stems]
    script += preview_array("petReviewCycles", ["Touch5", "Mood4", "Alert4", *review])
    script += preview_array("petMiniActions", mini_preview)
    sync_file(pet / "actions.js", script, update)
    if output:
        output.mkdir(parents=True, exist_ok=True)
        for name, names, files, digests, size in archives:
            write_archive(output / name, names, files, digests)
            if (output / name).stat().st_size != size:
                raise ValueError(f"{name} 实际打包字节数与清单不符")
    print(f"已核对主桌宠扩展 {len(EXTRAS) - 1} 个、外设动画扩展 1 个")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="校验主桌宠和外设动画的帧表、播放标签及清单（默认）")
    mode.add_argument("--update", action="store_true", help="同步主桌宠和外设动画的播放索引、下载摘要与发行资源清单")
    parser.add_argument("--output", type=Path, help="校验后将主桌宠和外设动画分别打包写入指定目录")
    parser.add_argument("--packs", nargs="+", choices=EXTRAS, metavar="包名",
                        help="只输出指定包，仍校验全部清单。\n可选 " + "、".join(EXTRAS))
    args = parser.parse_args()
    if args.packs and not args.output:
        parser.error("--packs 需与 --output 同时指定")
    try:
        sync(args.update, args.output, args.packs)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
