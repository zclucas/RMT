"""用独立的预期值核对知识库表达式、MCP 快照与真实 AHK 构造结果，不执行文档中的代码。"""
import json
from pathlib import Path


def encode(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=False)


def rules(width, height, engine, words, search):
    def local(key):
        return words[key] if words is not None else key

    result = {}

    def add(classes, fields):
        for cls in classes.split():
            for field, pair in fields.items():
                result[cls, field] = pair

    searches = "SearchData SearchAllData SearchComboData"
    add(searches + " ExVariableData ScreenShotData WaitData", {
        "EndPosX": ("A_ScreenWidth", width), "EndPosY": ("A_ScreenHeight", height)})
    add(searches, {
        "ConfigName": ('Format("{}*{}_{}", A_ScreenWidth, A_ScreenHeight, GetLang("全屏"))',
                       f'{width}*{height}_{local("全屏")}'),
        "SearchImageType": ("SearchImageDefaultType()", engine)})
    add("SearchComboData", {"SearchTargetArr": ("[target]", [search])})
    for classes, field, key in [
        (searches, "SearchText", "检索文本"), (searches, "ResultSaveName", "搜索结果"),
        (searches, "CoordXName", "坐标X"), (searches, "CoordYName", "坐标Y"),
        ("BlockCommentData", "Title", "区块注释"), ("OutputData", "Text", "将要输出的文本"),
        ("CompareData", "SaveName", "结果")
    ]:
        add(classes, {field: (f'GetLang("{key}")', local(key))})

    common = "BrowserData WaitData WindowControlData HttpRequestData"
    add(common + " ControlInfoData", {"TimeoutMs": ("TimeoutPolicy.DefaultMs", 5000)})
    add(common + " AiDecisionData TranslateData", {
        "TimeoutAction": ("TimeoutPolicy.DefaultAction", "重试1次"),
        "TimeoutStatusVar": ("TimeoutPolicy.DefaultStatusVar", "OverState")})
    add("PromptData", {"Color": ("PromptData.RegionColor", "FF8A00"),
                       "Thickness": ("PromptData.RegionThickness", 4)})
    add("TimingData", {"StartStamp": ("UnixNow()", 0)})
    for i, name in enumerate(["WinX", "WinY", "WinWidth", "WinHeight", "Result5", "Result6", "Result7"], 1):
        add("WindowInfoData WindowManageData", {f"ResultVar{i}": ("WindowResultDefaultName(...)", name)})

    for field, obj in [
        ("KeyOptions", dict(KeyArr=[], CheckType="同时按下", StateType="物理状态")),
        ("TimeConfig", dict(SubMode="等待", Param1="", Param2="毫秒", Param4="等待",
                            Param5="时刻", CheckInterval=500, Timeout=0))
    ]:
        literal = "{" + ", ".join(f"{k}: {encode(v)}" for k, v in obj.items()) + "}"
        add("WaitData", {field: (literal, obj)})
    add("WaitData", {"ConfirmConfig": ("WaitConfirmData.DefaultOptions()",
        dict(Type="继续", PauseType="暂停当前宏", Prompt="", TimeoutAction="无",
             TerminateType="终止当前宏", PauseBtnType="暂停当前宏"))})
    return result


def profiles(run):
    words = {"简中": None}
    for file in Path("Lang").glob("*.txt"):
        words[file.stem] = dict(line.split("=", 1) for line in file.read_text(
            encoding="utf-8-sig").splitlines() if "=" in line)
    if len(words) != 8:
        raise ValueError("缺少语言包或需扩展动态初值校验")
    for bits in (32, 64):
        samples = json.loads((run / f"defaults-{bits}.json").read_text(encoding="utf-8"))
        for lang, translations in words.items():
            for engine in (1, 2):
                key = f"{lang}/{engine}"
                sample = samples[key]
                values = sample["values"]
                expected = rules(sample["width"], sample["height"], engine, translations, values["SearchData"])
                if lang == "简中":
                    expected["BlockCommentData", "Title"] = ('GetLang("区块注释")', "区块")
                yield f"{bits}/{key}", sample, expected


class DynamicDefaults:
    def __init__(self, run, source):
        snapshot = source["snapshot_defaults"]
        if snapshot != {"screen_width": 1920, "screen_height": 1080, "timestamp": 0}:
            raise ValueError(f"MCP 快照基准变化 {snapshot}")
        self.snapshot = rules(1920, 1080, 1, None, source["commands"]["搜索"]["defaults"])
        self.samples = list(profiles(run))
        self.rows = [["指令", "配置类", "字段", "知识库行号", "表达式", "环境", "预期", "实际", "判定"]]

    def verify(self, name, cls, field, line, initial, value):
        key = cls, field
        expression, fixed = self.snapshot[key]
        errors = []

        def compare(env, expected, actual, valid=None):
            if valid is None:
                valid = encode(expected) == encode(actual)
            self.rows.append([name, cls, field, line, initial, env, encode(expected), encode(actual),
                              "通过" if valid else "失败"])
            if not valid:
                errors.append(env)

        compare("知识库", expression, initial)
        compare("MCP", fixed, value)
        for env, sample, ruleset in self.samples:
            data = sample["values"][cls]
            actual = data.get(field)
            if key == ("TimingData", "StartStamp"):
                lo, hi = sample["start"], sample["finish"]
                compare(env, [lo, hi, "ms"], [actual, data.get("StampUnit")],
                        type(actual) is int and lo <= actual <= hi and data.get("StampUnit") == "ms")
            else:
                compare(env, ruleset[key][1], actual)
        return "动态初值一致" if not errors else "动态初值不同 " + errors[0]
