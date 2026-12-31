"""版本校验的指令目录、字段、MCP 协议及配置回读检查。"""
from collections import Counter
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import tomllib

MANUAL = Path("Docs/Web/指令手册.md")
ALIASES = {"文件管理": "文件读写", "区块": "区块注释"}
CHOICES = {
    "AI判断": {"Source": "aiSources"},
    "YOLO": {"ActionType": "yoloActions", "Source": "yoloSources",
             "MatchMode": "yoloMatches", "TargetMode": "yoloTargets"},
    "翻译": {"Source": "translateSources", "Engine": "translateEngines"},
    "进程管理": {"Action": "process", "MatchBy": "processMatch"},
    "浏览器": {"ActionType": "browser", "BrowserType": "browserTypes"},
}


def read(file):
    return Path(file).read_text(encoding="utf-8-sig")


def load(file):
    return json.loads(read(file))


def save(path, rows):
    with path.open("w", newline="", encoding="utf-8-sig") as stream:
        csv.writer(stream).writerows(rows)


def check(ok, message):
    if not ok:
        raise ValueError(message)


def review_changes(run, version, mcp):
    """按发行标签重查本版指令，不随 MCP 的日常验收基线前移。"""
    import CheckMcpChanges as changes

    tag, base = read(run / "base.txt").split()
    rows = changes.checklist(read(changes.DOC))
    owners = {name: name for name in rows}
    for name, (_, fields) in rows.items():
        for group in fields[2].split(","):
            if group != changes.TOOLS:
                owners.setdefault(group, name)
    old = changes.source(changes.ROOT, base, "Docs/MCP更新清单.md")
    mcp_base = changes.baseline(old, "MCP")
    source = changes.inspect_rmt(rows, owners, None, base)
    plugin = changes.inspect_mcp(rows, owners, None, mcp_base, mcp)
    guides = load(mcp / "src/RMTMcps.Core/instruction-guides.json")
    labels = ("配置升级", "说明文档", "MCP", "知识库")
    report = [["版本", "基准", "指令", "变更摘要", *labels, "来源", "问题"]]
    articles = {p.relative_to("Docs").as_posix() for p in Path("Docs/Knowledge").rglob("*.md") if p.is_file()}
    records = {}
    for line in read("Docs/指令变更清单.md").splitlines():
        if not line.startswith("| "):
            continue
        fields = [v.strip() for v in line.strip("|").split("|")]
        if fields[0] != version:
            continue
        # 旧表缺少最后一列时仍生成报告，逐条指出未验收的知识库。
        if len(fields) == 3 + len(labels) - 1:
            fields.append("")
        check(len(fields) == 3 + len(labels) and fields[1] not in records, "指令验收行格式错误或重复 " + line)
        records[fields[1]] = fields[2:]

    for name in sorted(source.keys() | plugin.keys()):
        if name in rows and rows[name][1][2] == changes.TOOLS and name not in ("共享协议", "导入导出与迁移"):
            continue
        inputs = {}
        for root, reasons in [(changes.ROOT, source.get(name, set())), (mcp, plugin.get(name, set()))]:
            for reason in sorted(reasons):
                if reason.endswith(" instruction-guides.json"):
                    inputs[reason] = {key: value for key, value in guides.items() if owners.get(key, key) == name}
                elif (root / reason).is_file():
                    inputs[reason] = read(root / reason)
                else:
                    inputs[reason] = None
        payload = json.dumps([version, tag, name, inputs], ensure_ascii=False, sort_keys=True)
        stamp = hashlib.sha256(payload.encode()).hexdigest()[:16]
        saved, *evidence = records.get(name, [""] * (1 + len(labels)))
        issues = [] if stamp == saved else ["变更未登记或验收已过期"]
        for label, value in zip(labels, evidence):
            if label == "知识库" and not value.startswith("无需修改 "):
                links = re.findall(r"\[[^\]]+\]\(([^)]+)\)", value)
                if not links or any(link.split("#")[0] not in articles for link in links):
                    issues.append("知识库缺少有效文章链接")
                value = re.sub(r"\[[^\]]+\]\([^)]+\)", "", value).strip()
            if not re.fullmatch(r"(已更新|已验证|无需修改) .+", value) or re.search("待办|待更新|待验证|待处理", value):
                issues.append(label + "缺处理结论或依据")
        report.append([version, tag, name, stamp, *evidence, "、".join(inputs), "；".join(issues)])
    save(run / "command-review.csv", report)
    failed = [row[2] for row in report[1:] if row[-1]]
    check(not failed, "指令变更未验收：" + "、".join(failed) + "，见 command-review.csv")
    return f"{tag} 以来 {len(report)-1} 项均已核对配置升级、说明文档、MCP 和知识库"


def inventory(run):
    source = read("Gui/MacroEditor/CommandCatalog.ahk").split("this.CMDStrArr := GetLangArr([")[1].split("])")[0]
    menu = re.findall(r'"([^"]+)"', source)
    docs = [ALIASES.get(x, x) for x in re.findall(r"^## \d+ (.+)$", read(MANUAL), re.M)]
    actions = read("Main/Util/MacroUtil.ahk").split("MacroCommandActions() {")[1].split("return Actions")[0]
    handlers = dict(re.findall(r'"([^"]+)",\s*(\w+)', actions))
    runtime = read("Main/Shared/RuntimeStartup.ahk")
    classes = dict(re.findall(r'"([^"]+)",\s*(\w+)', runtime.split("MySoftData.DataClassMap := Map(")[1].split(")")[0]))
    check(menu and docs and handlers and classes, "未提取到指令表，检查源码结构")
    (run / "classes.json").write_text(json.dumps(classes, ensure_ascii=False), encoding="utf-8")
    rows = [["内部名", "菜单次数", "手册次数", "配置类", "处理器", "问题"]]
    menus, sections = Counter(menu), Counter(docs)
    for name in sorted(set(classes) | set(menu) | set(handlers) | set(docs)):
        issues = []
        if menus[name] != sections[name] or menus[name] > 1:
            issues.append("重名或缺失")
        cls = classes.get("按键" if name == "手柄" else name)
        # 流程控制只用内联动作和层数，无独立配置类。仍需检查菜单、手册和执行器。
        if name in menu and not cls and name != "流程控制":
            issues.append("无配置类")
        if name in menu and name not in handlers and name != "注释":
            issues.append("无执行器")
        rows.append([name, menus[name], sections[name], cls, handlers.get(name), "；".join(issues)])
    save(run / "commands.csv", rows)
    problems = [r for r in rows[1:] if r[-1]]
    save(run / "command-differences.csv", [rows[0], *problems])
    check(not problems, problems)
    # 旧序列号仍在注册表中，不能据此把它们重新列为独立指令。
    for path in [MANUAL, Path("Docs/Web/界面宏字段绑定支持表.md"), *Path("Docs/Knowledge").glob("*.md")]:
        stale = re.findall(r"搜索(?:All|Pro|Multi)", read(path), re.I)
        check(not stale, f"{path} 仍列出已整合的搜索名称 {sorted(set(stale))}")
    return f"{len(menu)} 个菜单入口，{len(classes)} 个注册名称"


def parameters(run, mcp):
    classes = load(run / "classes.json")
    from versioncheck.dynamic import DynamicDefaults

    source = load(mcp / "src/RMTMcps.Core/rmt-current.json")
    catalog = source["commands"]
    dynamic = DynamicDefaults(run, source)
    kb = read(next(Path("Docs/Knowledge").glob("13-*.md")))
    sections = {}
    cls = None
    for n, line in enumerate(kb.splitlines(), 1):
        if line.startswith("## "):
            header = re.match(r"## \d+\. .+?（(\w+)", line)
            cls = header[1] if header else None
            section_start = n
        columns = line.split("|")
        if cls and line.startswith("| ") and len(columns) >= 5:
            key = columns[1].strip(" " + chr(96))
            table = sections.setdefault(cls, {})
            if key == "字段":
                continue
            entry = (n, columns[2].strip(" " + chr(96)), columns[3].strip())
            # 同一个配置类可以按模式分章，共用字段的默认值和说明须相同。
            if key in table:
                previous = table[key]
                check(previous[0] < section_start and previous[1:] == entry[1:],
                      f"知识库第 {previous[0]}、{n} 行字段重复或冲突 {cls}.{key}")
            table[key] = entry
    errors = [f"注册目录差异 {x}" for x in classes.keys() ^ catalog.keys()]
    for owner in {cls for cls, _ in dynamic.snapshot} - set(classes.values()):
        errors.append(f"动态初值对应配置类未注册 {owner}")
    rows = [["指令","配置类","参数","MCP 默认值","知识库初值","知识库行号","说明","判定"]]
    for name, entry in catalog.items():
        cls = entry["class"]
        if classes.get(name) != cls:
            errors.append(f"{name} 类不一致 {cls}")
        table = sections.get("KeyDataConfig" if cls == "BGKeyData" else cls, {})
        # 旧匹配全部配置继承搜索，单独验证两个覆盖值，其他字段仍逐项核对。
        if cls == "SearchAllData":
            table = sections["SearchData"]
            check(entry["defaults"].keys() == catalog["搜索"]["defaults"].keys(), "旧搜索字段与搜索不一致")
        for owner, field in dynamic.snapshot:
            if owner == cls and field not in entry["defaults"]:
                errors.append(f"{name}.{field} 缺动态字段")
        for key, value in entry["defaults"].items():
            n, initial, help_text = table.get(key, ("", "", ""))
            if cls == "SearchAllData" and key in ("SearchMode", "MouseActionType"):
                expected = 1 if key == "SearchMode" else "无动作"
                status = "旧版默认" if value == expected else "默认值不同"
                initial = json.dumps(expected, ensure_ascii=False)
            elif not help_text or not initial:
                status = "缺初值或说明"
            elif (cls, key) in dynamic.snapshot:
                status = dynamic.verify(name, cls, key, n, initial, value)
            elif name == "Excel" and key in ("OperType", "OperMode"):
                status = "入口另列" if str(value) in help_text else "缺 Excel 说明"
            elif name == "后台按键" and key == "Type":
                status = "旧版默认" if f"Type 默认{value}" in kb else "缺旧版说明"
            else:
                try:
                    status = "一致" if json.loads(initial) == value else "默认值不同"
                except ValueError:
                    status = "未识别的初值表达式"
            if status not in {"一致", "动态初值一致", "入口另列", "旧版默认"}:
                errors.append(f"{name}.{key} {status}")
            rows.append([name, cls, key, json.dumps(value, ensure_ascii=False), initial, n, help_text, status])
    save(run / "parameters.csv", rows)
    save(run / "dynamic.csv", dynamic.rows)
    check(len(rows) > 1 and not errors, errors[:12])
    return str(dict(Counter(r[-1] for r in rows[1:])))


class Session:
    """每类检查独占工作区。上层进程设置总超时，关闭 stdin 后宿主自行退出。"""
    def __init__(self, run, mcp, mode):
        self.run = run
        self.core = mcp / "src/RMTMcps.Core"
        self.work = run / ("work-" + mode)
        env = dict(os.environ, RMT_MCP_WORK_ROOT=str(self.work),
                   RMT_MCP_OUTPUT_ROOT=str(run / ("output-" + mode)))
        self.server = subprocess.Popen([mcp / "Release/RMTMcps.exe"], env=env,
                                       stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                       text=True, encoding="utf-8")
        self.rows = [["指令", "来源", "输入", "结果", "回读或错误"]]

    def call(self, name, **args):
        request = dict(jsonrpc="2.0", id=1, method="tools/call", params=dict(name=name, arguments=args))
        for attempt in range(2):
            self.server.stdin.write(json.dumps(request, ensure_ascii=False) + "\n")
            self.server.stdin.flush()
            msg = json.loads(self.server.stdout.readline())["result"]
            result = json.loads(msg["content"][0]["text"])
            if not msg.get("isError"):
                return result
            # 只重试本批次生成或解析时短暂被占用的 MCP 临时目录。
            error = str(result.get("error", "")) if isinstance(result, dict) else ""
            locked = "正由另一进程使用" in error or "being used by another process" in error
            own_dir = re.search(re.escape(str(self.work) + os.sep) + r"[0-9a-f]{12}(?:[”'\"]|$)", error)
            if attempt or not (locked and own_dir and name in {
                    "generate_rmt_config", "generate_rmt_instruction", "parse_rmt"}):
                raise ValueError(result)
            print(name, "临时目录占用，重试一次", error, flush=True)
            time.sleep(0.5)

    def case(self, name, source, payload, test):
        try:
            result = test(payload)
            state = "通过"
        except Exception as exc:
            result, state = str(exc), "失败"
            print(name, source, result[:350])
        self.rows.append([name, source, json.dumps(payload, ensure_ascii=False), state,
                          json.dumps(result, ensure_ascii=False)])

    def parse(self, generated):
        ws = self.call("parse_rmt", source=generated["output_path"])["workspace_id"]
        result = self.call("validate_rmt", workspace_id=ws)
        check(result["valid"], result)
        return ws

    def explain(self, ws):
        return self.call("explain_rmt", workspace_id=ws)["tabs"][0]["macros"][0]["commands"]

    def choices(self):
        data = load(self.run / "native-64.json")
        check(data == load(self.run / "native-32.json"), "双架构选项或输出类型不同")
        for kind, fields in data["choices"].items():
            if not fields:
                continue
            schema = self.call("rmt_instruction_schema", kind=kind)["choices"]
            for field, values in fields.items():
                key = CHOICES.get(kind, {}).get(field, field)
                def compare(expected):
                    found = schema[key]
                    if isinstance(found, dict):
                        found = [item for group in found.values() for item in group]
                    # MCP 允许用搜索及兼容名生成多目标，原生表单将该模式单列为搜索Combo。
                    if kind in ("搜索", "搜索All", "搜索Pro") and field == "SearchMode":
                        combo = data["choices"]["搜索Combo"][field]
                        check(expected == [0, 1] and combo == [2], "原生搜索模式分组异常")
                        expected = expected + combo
                        config = dict(SearchMode=2, SearchTargetArr=[dict(SearchType="屏幕文本", SearchText="样本")])
                        out = self.explain(self.parse(self.call("generate_rmt_instruction", kind=kind, config=config)))
                        check(len(out) == 1 and out[0]["type"] == "搜索Combo", out)
                        verify_fields(dict(config=config), out[0])
                    diff = set(expected) ^ set(found)
                    check(not diff, f"枚举差异 {diff}")
                    return found
                self.case(kind, field + " → " + key, values, compare)

    def manual(self):
        doc = read(MANUAL)
        for match in re.finditer(r"^\x60{3}json[ \t]*\n(.*?)\n\x60{3}", doc, re.M | re.S):
            line = doc.count("\n", 0, match.start()) + 1
            def generate(text):
                obj = json.loads(text)
                if obj == {"text": "{识别结果}"}:
                    return "HTTP 请求体仅检查 JSON"
                if isinstance(obj, dict) and obj.get("shop") == "若梦兔赛博咖啡馆" and "kind" not in obj:
                    if "menu" in obj:
                        check(isinstance(obj["menu"], dict) and obj["menu"] and
                              all({"name", "price", "steps"} <= item.keys() for item in obj["menu"].values()), "菜单结构错误")
                        return "运行示例的菜单配置"
                    check(isinstance(obj.get("items"), list) and len(obj["items"]) == obj.get("item_count")
                          and {"subtotal", "total", "table"} <= obj.keys(), "小票结构错误")
                    return "运行示例的标准输出"
                check("kind" in obj, "单条生成缺少 kind")
                out = self.explain(self.parse(self.call("generate_rmt_instruction", **obj)))
                kind = obj["kind"]
                expected = "按键" if kind == "手柄" else ALIASES.get(kind, kind)
                check(len(out) == 1 and out[0]["type"] == expected, out)
                verify_fields(obj, out[0])
                return out
            self.case(doc[:match.start()].rsplit("\n## ", 1)[-1].splitlines()[0],
                      f"手册 L{line}", match[1], generate)

    def guides(self):
        examples = {k: v["example"] for k, v in load(self.core / "instruction-guides.json").items()}
        examples["自定义截图"] = dict(type="抓图", config=dict(ScreenShotType="自定义截图", NameType="固定名称", ResultSaveName="运行时剪切板"))
        examples["选择目录"] = dict(type="输入", config=dict(Type="选择目录"))
        for action in ("窗口居中","相对移动","切换置顶","切换鼠标穿透","位置和宽高"):
            examples[action] = dict(type="窗口操作", config=dict(ActionType=action, SearchValue="123",
                                                              PosX=-20, PosY=50, Width=600, Height=500))
        def generate(obj):
            spec = dict(setting_name="Check", macros=[dict(trigger_key="F6", commands=[obj],
                        trigger_source="Keyboard", trigger_bindings=dict(Keyboard="F6"))])
            out = self.explain(self.parse(self.call("generate_rmt_config", spec_json=json.dumps(spec))))
            check(len(out) == 1, out)
            if obj.get("type") == "后台鼠标":
                check(out[0]["type"] == "鼠标" and out[0]["config_file"] == "MMProFile.toml", out)
                config = dict(obj["config"], OperationType="后台窗口", WindowOrigin="客户区")
                config["WinInfo"] = config.pop("TargetTitle")
                config["MouseObject"] = config.pop("MouseType")
                config["ActionType"] = config.pop("OperateType")
                obj = dict(config=config)
            verify_fields(obj, out[0])
            return out
        for name, example in examples.items():
            self.case(name, "完整宏", example, generate)

    def files(self):
        def generate(config):
            ws = self.parse(self.call("generate_rmt_instruction", kind=kind, config=config))
            path, = (self.work / ws).rglob("FileIOFile.toml")
            stored, = tomllib.loads(read(path))["UserSettings"].values()
            actual = json.loads(stored)
            check((actual["OperType"], actual["OperMode"]) == (op, mode), actual)
            if result_type == "数组" or result_name == "Content":
                check((actual["SaveName"], actual["SaveType"]) == (result_name, result_type), actual)
            return actual
        for kind, op, mode, result_name, result_type in load(self.run / "native-64.json")["modes"]:
            config = dict(FilePath=r"C:\sample.txt", OperType=op, OperMode=mode)
            if op == "文件压缩" or mode in ["复制", "移动", "重命名"]:
                config["TargetPath"] = "new.txt" if mode == "重命名" else r"C:\target.txt"
            if mode.startswith("指定区域"):
                config.update(RowEndVar=3, ColEndVar=3)
            if op == "目标标记":
                config.update(MarkConditions=[dict(Op="大于", Value=10)], MarkValue="a+")
            self.case(kind, op + "/" + mode, config, generate)


def verify_fields(spec, out):
    if "config_file" in out:
        check(out["config_file"].endswith(".toml"), out["config_file"])

    def subset(value, actual):
        if isinstance(value, dict):
            return all(subset(v, actual[k]) for k, v in value.items())
        if isinstance(value, list):
            return len(value) == len(actual) and all(subset(v, a) for v, a in zip(value, actual))
        return value == actual or str(value) == str(actual)

    for field, value in spec.get("config", {}).items():
        if field in ("TrueMacro", "FalseMacro") and isinstance(value, list):
            branch = out[field[:-5].lower() + "_commands"]
            check(len(branch) == len(value), field)
            for child, result in zip(value, branch):
                verify_fields(child, result)
        else:
            actual = out["config"][field]
            check(subset(value, actual), f"{field} 预期 {value} 回读 {actual}")


if __name__ == "__main__":
    run, mcp, mode = sys.argv[1:]
    session = Session(Path(run), Path(mcp), mode)
    try:
        getattr(session, mode)()
    finally:
        session.server.stdin.close()
        session.server.wait(timeout=10)
        save(session.run / ("formats.csv" if mode == "manual" else mode + ".csv"), session.rows)
    check(len(session.rows) > 1 and all(row[3] == "通过" for row in session.rows[1:]), "无样本或有失败项")
    print(len(session.rows) - 1, "通过")
