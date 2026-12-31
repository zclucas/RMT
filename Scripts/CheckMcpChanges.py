"""从实际适配的 RMT 提交检查增量，默认只读。Python 3.10+。"""
import argparse
from collections import defaultdict
from fnmatch import fnmatchcase
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
DOC = ROOT / "Docs/MCP更新清单.md"
STARTUP = "Main/Shared/RuntimeStartup.ahk"
CATALOG = "Gui/MacroEditor/CommandCatalog.ahk"
MACRO = "Main/Util/MacroUtil.ahk"
SHARED = {"Main/DataClass.Ahk", "Main/Shared/CommandDataDefaults.ahk",
          "Main/Util/CmdEnumUtil.ahk", "Main/Util/LangUtil.ahk", "Main/Shared/VariableResolution.ahk", MACRO}


# 只关注影响指令、工具选择、请求封装和流式回执的函数。
def protocol_methods(*names):
    return dict.fromkeys(names, ("共享协议",))


AI_METHODS = {
    "Main/Util/AiMcp.ahk": {
        **protocol_methods("Prepare", "Describe", "Call", "Ensure"),
        "ConfigToolSchema": ("generate_rmt_config",),
    },
    "Main/Util/AiAgentTools.ahk": protocol_methods(
        "Core", "Definitions", "RefreshAccess", "ToolName", "Aliases", "LocalCatalog", "IndexTools",
        "Load", "Matches", "Discover", "Resolve", "IndexSkills", "ReadSkill"),
    "Main/Util/AiKnowledge.ahk": protocol_methods("Query", "Context", "Search"),
    "Main/Util/AiRequestPolicy.ahk": {
        **protocol_methods("RequestProfile", "TaskProfile", "TaskDetailProfile", "IsFileOpenRequest",
                           "ChatPayload", "History", "McpReadTool", "McpFastName", "AllowsTool", "AllowsCall",
                           "Signature", "Invalid", "Check", "Record"),
        "DecisionPrompt": ("AI判断",),
        "SimplifiedGrammar": ("翻译",),
        "IsStandalone": ("翻译",), "Count": ("翻译",),
        "TranslationPayload": ("翻译",), "TranslationPrompt": ("翻译",),
        "Translation": ("翻译",), "TranslateMessages": ("翻译",), "Script": ("翻译",),
        "WireOptions": ("共享协议", "AI判断", "翻译"), "HttpRequest": ("AI判断", "翻译"),
        "FromSettings": ("AI判断", "翻译"),
        "Apply": ("AI判断", "翻译"), "ApplyOptions": ("AI判断", "翻译"),
        "Content": ("AI判断", "翻译"),
        "AdaptTool": ("共享协议", "generate_rmt_config"),
        "NormalizeArguments": ("共享协议", "generate_rmt_config"),
        "ConfigHint": ("generate_rmt_config",), "IsStandaloneConfig": ("generate_rmt_config",),
    },
    "Main/Util/AiAssistUtil.ahk": protocol_methods(
        "BuildToolsJson", "_EncodeTools", "_ConstrainMcpTool", "ExecTool", "_ToolDef", "_BuildMessagesJson",
        "CatalogTools", "DirectSchema", "ParseArguments", "BuildSystemPrompt", "ToolRequiredPermission",
        "DirectRequest", "KnownToolRequest", "RequiresTool", "BeginChat", "_ToolReadMacroStep",
        "_ToolReadMacro", "_ToolUpdateMacro", "_ToolAddMacro", "_MacroFromArgs"),
    "Main/MainWindow/AiRequests.ahk": protocol_methods("_AiSendTabInput", "_AiBeginRequest", "_AiRunToolsAndResumeChat"),
    "Main/MainWindow/AiSessions.ahk": protocol_methods("_AiBuildApiMessages", "_AiApiMessage"),
    "Plugins/RMT/AiAssist.cs": protocol_methods(
        "ChatRequest", "BeginChatRequest", "ChatCompletionStream", "ReadStreamLine", "ApplyStreamChunk", "AccToolNodes", "ToolArguments",
        "BuildStreamResult", "WrapChatPayload", "ParseChatResult"),
}
PENDING = {"待核对", "待更新", "待新增", "待移除"}
TOOLS = "工具"


def git(repo, *args):
    result = subprocess.run(["git", "-c", "core.quotePath=false", *args], cwd=repo,
                            stdout=subprocess.PIPE, check=True)
    return result.stdout.decode("utf-8-sig").replace("\r\n", "\n")


def source(repo, rev, path):
    if rev:
        return git(repo, "show", f"{rev}:{path}")
    return (repo / path).read_text(encoding="utf-8-sig")


def checklist(text):
    rows = {}
    for i, line in enumerate(text.splitlines()):
        if not line.startswith("| ") or line.startswith("| 名称 "):
            continue
        fields = [v.strip() for v in line.strip("|").split("|")]
        if len(fields) != 5 or fields[0] in rows or fields[1] not in PENDING | {"—", "仅界面", "已验证"}:
            raise ValueError(f"清单第 {i+1} 行格式、状态或名称重复，请检查")
        rows[fields[0]] = (i, fields)
    if not rows:
        raise ValueError("清单为空")
    return rows


def baseline(text, name):
    match = re.search(name + r" 源码基线 `([0-9a-f]{40})`", text)
    if not match:
        raise ValueError(f"缺少 {name} 源码基线")
    return match[1]


def registry(rev):
    startup = source(ROOT, rev, STARTUP)
    catalog = source(ROOT, rev, CATALOG)
    macro = source(ROOT, rev, MACRO)

    def pairs(text, start, end):
        block = text.split(start, 1)[1].split(end, 1)[0]
        return dict(re.findall(r'"([^"]+)",\s*(\w+)', block))

    classes = pairs(startup, "MySoftData.DataClassMap := Map(", ")")
    files = pairs(startup, "MySoftData.DataFileMap := Map(", ")")
    handlers = pairs(macro, "MacroCommandActions() {", "return Actions")
    editors = {name: gui for gui, name in re.findall(r'{class:\s*(\w+),\s*name:\s*(?:GetLang\()?"([^"]+)"', catalog)}
    menu = set(re.findall(r'"([^"]+)"', catalog.split("this.CMDStrArr := GetLangArr([", 1)[1].split("])", 1)[0]))
    if not all((classes, files, handlers, editors, menu)):
        raise ValueError("无法解析 RMT 注册表、编辑器或菜单")
    return classes, files, handlers, editors, menu


def ai_scopes(path, lines):
    """对照两侧源码，以宿主的成员缩进定位方法，避免整个聊天模块触发回归。"""
    scopes = []
    active = ()
    owner = ""
    methods = AI_METHODS[path]
    csharp = path.endswith(".cs")
    for line in lines:
        if csharp:
            # AiAssist.cs 的顶层方法在命名空间和类内，成员结束时清除作用域。
            if re.match(r"^(?: {8}|\t\t)\S", line) and line.strip() != "{":
                method = re.match(r"\s*(?:private|public|internal|protected)\s+[^=(;]+?\s+(\w+)\s*\(", line)
                active = methods.get(method[1], ()) if method else ()
            scopes.append(active)
            continue
        if line and not line[0].isspace():
            active = ()
            match = re.match(r"^class\s+(\w+)", line)
            owner = match[1] if match else ""
        method = re.match(r"^(?:    |\t)(?:static\s+)?(\w+)\s*\(", line)
        if method:
            active = methods.get(method[1], ())
            if method[1] == "__New" and path.endswith("AiRequestPolicy.ahk"):
                active = ("共享协议", "generate_rmt_config", "AI判断", "翻译") if owner == "AiModelAdapter" else ()
        scopes.append(active)
    return scopes


def changed_blocks(path, base, target, registries):
    """对照新旧两侧的改动行，精确定位数据类、执行函数与默认字段分支。"""
    diff = git(ROOT, "diff", "--no-ext-diff", "-U0", base, *([target] if target else []), "--", path)
    hunks = re.findall(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", diff, re.M)
    comment = "//" if path.endswith(".cs") else ";"
    for side, rev in enumerate((base, target)):
        if not any(hunk[side*2+1] != "0" for hunk in hunks):
            continue
        lines = source(ROOT, rev, path).splitlines()
        ai = ai_scopes(path, lines) if path in AI_METHODS else None
        classes, _, handlers, _, _ = registries[side]
        scopes = defaultdict(set)
        for name, cls in classes.items():
            scopes[cls].add(name)
        for name, fn in handlers.items():
            scopes[fn].add(name)
        for fn in ("_Run", "_BuildUnicodeEnvBlock", "RunProcessInput"):
            scopes[fn].add("运行")
        scopes["FlowControlActions"].add("流程控制")
        scopes["ResolveFlowControlLevels"].add("流程控制")
        scopes["HandleControlType"].add("流程控制")
        for hunk in hunks:
            line, count = hunk[side*2:side*2+2]
            if count == "0":
                continue
            for n in range(int(line)-1, int(line)-1+int(count or 1)):
                if not lines[n].strip() or lines[n].lstrip().startswith(comment):
                    continue
                if ai is not None:
                    yield from ai[n]
                    continue
                for current in reversed(lines[:n+1]):
                    case = re.match(r'^\s+case\s+(.+?):', current)
                    if case and path.endswith(("CommandDataDefaults.ahk", "CmdEnumUtil.ahk")):
                        names = set(re.findall(r'"([^"]+)"', case[1])) & (classes.keys() | handlers.keys())
                        if names:
                            yield from names
                            break
                    block = re.match(r'^(?:class\s+(\w+)|(\w+)\()', current)
                    if block:
                        name = block[1] or block[2]
                        if name.startswith("_Run"):
                            name = "_Run"
                        if name.startswith(("OnMMPro", "ResolveMouse")):
                            name = "OnMMPro"
                        if "BGMouse" in name:
                            name = "OnBGMouse"
                        if "BGKey" in name or name == "RunTargetWindowKey":
                            name = "OnBGKey"
                        enum = re.match(r"CmdEnum(\w+?)Names$", name)
                        groups = {
                            "MMAction": ["鼠标"], "Ref": ["鼠标"], "MoveMode": ["鼠标", "移动"],
                            "MouseAct": ["搜索", "YOLO"], "MouseBtn": ["鼠标"], "KeyAct": ["按键", "手柄"],
                            "RunMode": ["运行"], "RunOption": ["运行"], "Search": ["搜索"],
                            "Compare": ["如果", "如果Pro", "循环"], "Logic": ["如果", "如果Pro", "循环"],
                            "Interval": ["间隔"], "KeyCheck": ["按键检测"], "Shot": ["抓图"],
                        }
                        if name.startswith(("CmdEnumMouseAct", "CmdEnumSearchMouseAct")):
                            yield from ("搜索", "搜索Pro", "搜索All", "搜索Combo", "YOLO")
                        elif enum and enum[1] in groups:
                            yield from groups[enum[1]]
                        elif name.startswith("CmdEnumMM") or name == "MouseOperationTypes":
                            yield "鼠标"
                        elif scopes[name]:
                            yield from scopes[name]
                        else:
                            yield "共享协议"
                        break
                else:
                    yield "共享协议"


def changed_files(repo, base, target, *paths):
    git(repo, "merge-base", "--is-ancestor", base, target or "HEAD")
    changes = set(git(repo, "diff", "--name-only", "--no-renames", base, *([target] if target else []),
                      "--", *paths).splitlines())
    if not target:
        changes.update(git(repo, "ls-files", "--others", "--exclude-standard", "--", *paths).splitlines())
    return changes


def app_version(rev):
    text = source(ROOT, rev, "RMT.ahk")
    match = re.search(r'(?m)^\s*global\s+RMT_VERSION\s*:=\s*"([^"]+)"', text)
    if not match:
        raise ValueError("无法读取 RMT.ahk 的 RMT_VERSION")
    return match[1]


def inspect_rmt(rows, owners, target, base):
    found = defaultdict(set)
    registries = registry(base), registry(target)
    for before, after in zip(*registries):
        for name in set(before) | set(after):
            if name not in before or name not in after or (isinstance(before, dict) and before[name] != after[name]):
                action = "新增" if name not in before else "移除" if name not in after else "变更"
                found[owners.get(name, name)].add("注册或入口" + action + " " + name)
    for name in set().union(*registries[1]) - owners.keys():
        found[name].add("指令未登记")
    for path in sorted(changed_files(ROOT, base, target)):
        if path == "RMT.ahk":
            before, after = app_version(base), app_version(target)
            if before != after:
                found["版本与构建"].add(f"RMT_VERSION {before} → {after}")
        if path in SHARED or path in AI_METHODS:
            for name in set(changed_blocks(path, base, target, registries)):
                found[owners.get(name, name)].add(path)
        for name, (_, fields) in rows.items():
            if any(fnmatchcase(Path(path).name.lower(), pattern.lower()) for pattern in fields[3].split(",")):
                found[name].add(path)
    return found


def inspect_mcp(rows, owners, target, base, repo):
    found = defaultdict(set)
    changes = changed_files(repo, base, target, "src", "build.ps1", "scripts/Sync-RmtCatalog.ps1")
    # 也要查出手动维护清单时漏写的现有名称。
    changes.update(("src/RMTMcps.Core/tools.json", "src/RMTMcps.Core/instruction-guides.json"))
    for path in changes:
        filename = Path(path).name
        if filename in ("tools.json", "instruction-guides.json", "rmt-current.json"):
            old, new = (json.loads(source(repo, rev, path)) for rev in (base, target))
            if filename == "tools.json":
                old, new = ({t["name"]: t for t in data} for data in (old, new))
            if filename == "rmt-current.json":
                if old.get("rmt_version") != new.get("rmt_version"):
                    found["版本与构建"].add("目录版本变更 " + filename)
                if any(old.get(k) != new.get(k) for k in ("choices", "enums", "mouse_aliases", "config_version")):
                    found["rmt_instruction_schema"].add(filename)
                old, new = old["commands"], new["commands"]
            kind = "工具定义" if filename == "tools.json" else "指令定义"
            for key in old.keys() | new.keys():
                if old.get(key) != new.get(key) or key not in owners:
                    action = "新增" if key not in old else "移除" if key not in new else "变更"
                    found[owners.get(key, key)].add(kind + action + " " + filename)
        elif filename.endswith((".cs", ".json", ".props", ".csproj", ".ps1")) and filename != "AssemblyInfo.cs":
            matched = False
            for name, (_, fields) in rows.items():
                if any(fnmatchcase(filename.lower(), p.lower()) for p in fields[3].split(",")):
                    found[name].add(path)
                    matched = True
            if not matched:
                found["共享协议"].add(path)
    return found


def changes_to_review(rows, text, mcp, target):
    owners = {name: name for name in rows}
    for name, (_, fields) in rows.items():
        for group in fields[2].split(","):
            if group != TOOLS:
                owners.setdefault(group, name)
    scanners = {"RMT": lambda rev: inspect_rmt(rows, owners, target, rev)}
    if (mcp / "src/RMTMcps.Core").is_dir():
        scanners["MCP"] = lambda rev: inspect_mcp(rows, owners, target, rev, mcp)
    else:
        print("未找到配套 MCP 源码，仅检查 RMT。请用 --mcp-root 指定路径。", file=sys.stderr)
    found = defaultdict(set)
    missing = set()
    for repo, scan in scanners.items():
        reviewed = {}
        for name, reasons in scan(baseline(text, repo)).items():
            found[name].update(reasons)
            if name not in rows or rows[name][1][1] == "—":
                missing.add(name)
            elif rows[name][1][1] not in PENDING:
                # 分批验收时，同一行可能在任一仓库再次变动。
                stamps = re.findall(repo + r"@([0-9a-f]{7,40})\b", rows[name][1][4])
                if not stamps:
                    missing.add(name)
                    continue
                rev = stamps[-1]
                if rev not in reviewed:
                    reviewed[rev] = scan(rev)
                if name in reviewed[rev]:
                    missing.add(name)
    return found, missing


def main():
    if not sys.stdout.isatty():
        sys.stdout.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mcp-root", type=Path, default=ROOT.parent / "RMTMcps-Dev")
    parser.add_argument("--committed", action="store_true", help="只比较提交内容")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--mark", help="手动标记一个指令或工具")
    mode.add_argument("--record", action="store_true", help="写入未登记的差异")
    mode.add_argument("--check", action="store_true", help="有漏标时返回 1")
    mode.add_argument("--test", action="store_true", help="执行标记及差异对应的回归组")
    parser.add_argument("--note", help="手动标记所需的说明")
    args = parser.parse_args()
    mcp = args.mcp_root.resolve()
    raw = DOC.read_bytes()
    text = raw.decode("utf-8")
    rows = checklist(text)
    lines = text.splitlines()
    if args.mark:
        if args.mark not in rows or not args.note or not args.note.strip() or re.search(r"[\r\n|]", args.note):
            parser.error("--mark 需要表内名称和不含竖线、换行的 --note。新增行请先用 --record 或手动登记")
        i, fields = rows[args.mark]
        if fields[1] not in ("待新增", "待移除"):
            fields[1] = "待更新"
        if args.note not in fields[4].split("；"):
            fields[4] += "；" + args.note
        lines[i] = "| " + " | ".join(fields) + " |"
        print(lines[i])
    else:
        target = "HEAD" if args.committed else None
        found, missing = changes_to_review(rows, text, mcp, target)
        pending = {k for k, (_, f) in rows.items() if f[1] in PENDING}
        groups = set()
        for name in sorted(found.keys() | pending):
            reason = "、".join(sorted(found[name]))
            if name in rows:
                i, fields = rows[name]
                if name in missing and args.record:
                    fields[1] = "待核对"
                    fields[4] += "；" + reason
                    lines[i] = "| " + " | ".join(fields) + " |"
                if name in missing or name in pending:
                    groups.update(fields[2].split(","))
                print(f"{name} [{fields[1]}] {reason or fields[4]}")
            else:
                group = TOOLS if "工具定义" in reason else name
                groups.add(group)
                print(f"{name} [未登记] {reason}")
                if args.record:
                    lines.append(f"| {name} | 待核对 | {group} | — | {reason} |")
        tools = TOOLS in groups
        groups.discard(TOOLS)
        print("指令回归组", ",".join(sorted(groups)) or "无", "工具链", "需要" if tools else "无需")
        if missing and not args.record:
            print("尚未标记", "、".join(sorted(missing)))
        if args.check:
            return int(bool(missing))
        if args.test and (groups or tools):
            cmd = ["pwsh", "-NoProfile", "-File", str(mcp / "test.ps1")]
            if groups:
                cmd.extend(["-Kinds", ",".join(sorted(groups))])
            if tools:
                cmd.append("-Tools")
            return subprocess.run(cmd, cwd=mcp).returncode
    if args.mark or args.record:
        if DOC.read_bytes() != raw:
            raise ValueError("清单已被其他人修改，请重试")
        newline = "\r\n" if "\r\n" in text else "\n"
        result = newline.join(lines) + newline
        checklist(result)
        if result != text:
            DOC.write_bytes(result.encode("utf-8"))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, IndexError, OSError, subprocess.CalledProcessError) as err:
        sys.exit(f"检查未完成，请核对基线、源码和仓库路径。{err}")
