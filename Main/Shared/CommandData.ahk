#Include %A_LineFile%\..\CommandDataDefaults.ahk

SplitMacro(macroStr) {
    cmdArr := StrSplit(macroStr, [",", "，", "`n", "⫶"])
    resultArr := []

    for value in cmdArr {
        curCmd := Trim(value, " `t`r")
        if (curCmd != "")
            resultArr.Push(curCmd)
    }
    return resultArr
}

SplitCommand(macro) {
    realKey := ""
    newMacro := macro

    ; 直接遍历全部20个特殊键做 InStr 包含检测。
    ; 原本的前4字符前缀优化是取 macro 开头的字符，但当特殊键不在指令开头时
    ; （例如 "按键_Launch_App2_点击_100"，前4字符为 "按键_L" 而非 "Laun"），
    ; 会导致所有长键名（Launch_App2 等）全部被漏检。
    ; SpecialKeyMap 只有 20 个键，直接遍历性能完全足够。
    for key in MySoftData.SpecialKeyMap {
        replaced := StrReplace(macro, key, "flagSymbol")
        if (replaced != macro) {
            realKey := key
            newMacro := replaced
            break
        }
    }

    result := StrSplit(realKey != "" ? newMacro : macro, "_")
    loop result.Length {
        if (InStr(result[A_Index], "flagSymbol")) {
            result[A_Index] := StrReplace(result[A_Index], "flagSymbol", realKey)
            break
        }
    }

    return result
}

GetCmdByParams(paramArr) {
    result := ""
    for index, value in paramArr {
        if (value != "") {
            result .= value "_"
        }
    }
    result := Trim(result, "_")
    return result
}

GetMacroStrByCmdArr(cmdArr) {
    ; 使用循环拼接（兼容所有数组类型，避免.Join()方法不存在的问题）
    result := ""
    for index, value in cmdArr {
        if (index > 1)
            result .= ","
        result .= value
    }
    return result
}

GetPressKeyArr(KeyArrStr) {
    if (InStr(KeyArrStr, "⎖")) {
        return StrSplit(KeyArrStr, "⎖")
    }
    return GetComboKeyArr(KeyArrStr)    ;兼容旧版本
}

; 高效的序列號拆分：將序列號拆為「指令名」與「尾部編號」
SplitSerialTextAndNumbers(serialStr, &textOnly, &numbersOnly) {
    len := StrLen(serialStr)
    i := 1
    while (i <= len) {
        c := Ord(SubStr(serialStr, i, 1))
        if (c >= 48 && c <= 57)   ; '0'..'9'
            break
        i++
    }
    textOnly    := SubStr(serialStr, 1, i - 1)
    numbersOnly := SubStr(serialStr, i)
}

; 配置值（JSON 字符串）→ Data 对象；非 JSON 返回 ""
TryParseCommandData(val) {
    if (Type(val) != "String")
        return ""
    SaveStr := Trim(val)
    if (SaveStr == "")
        return ""

    FirstChar := SubStr(SaveStr, 1, 1)
    LastChar := SubStr(SaveStr, -1, 1)
    if (FirstChar != "{" || LastChar != "}")
        return ""

    try {
        data := JSON.parse(SaveStr, , false)
        if (IsObject(data) && data.HasOwnProp("SerialStr")) {
            SplitSerialTextAndNumbers(data.SerialStr, &name, &number)
            RestoreCommandDefaults(GetCommandKey(name), data)
        }
        return data
    }
    catch
        return ""
}

GetMacroCMDData(serialStr) {
    direct := DirectCommandScope()
    if (IsObject(direct) && serialStr == direct.token)
        return direct.data
    SplitSerialTextAndNumbers(serialStr, &textOnly, &numbersOnly)
    cmd := GetCommandKey(textOnly)
    normalizedSerialStr := cmd numbersOnly
    if (MySoftData.DataCacheMap.Has(normalizedSerialStr))
        return MySoftData.DataCacheMap[normalizedSerialStr]

    DataFile := MySoftData.DataFileMap[cmd]
    DataClass := MySoftData.DataClassMap[cmd]
    ; 仅对旧版已有资源键或改过名的指令回退查找。
    saveStr := !CommandHasLegacyResource(cmd)
        ? CfgRead(DataFile, SettingSection, normalizedSerialStr, "")
        : ReadCommandConfig(DataFile, serialStr, cmd)
    Data := saveStr == "" ? DataClass() : JSON.parse(saveStr, , false)
    Data.SerialStr := normalizedSerialStr
    NormalizeCommandData(cmd, Data)
    if (saveStr != "")
        RegisterVariableIconTypes(cmd, Data)
    MySoftData.DataCacheMap[normalizedSerialStr] := Data
    return Data
}

; 一次直接调用的参数通道。仅精确令牌命中，不读写配置或指令缓存。
DirectCommandScope(value := unset) {
    static current := ""
    if (IsSet(value))
        current := value
    return current
}

CommandHasLegacyResource(cmd) {
    static commands := Map("YOLO",true,"搜索",true,"搜索Pro",true,"鼠标",true,"鼠标移动Pro",true,
        "输出",true,"运行",true,"循环",true,"宏操作",true,"变量",true,"变量提取",true,
        "如果",true,"如果Pro",true,"运算",true,"后台鼠标",true,"后台按键",true,
        "文本处理",true,"Timing",true,"数组",true,"输入",true,"文件读写",true,
        "窗口管理",true,"按键检测",true,"注释",true,"区块注释",true,"抓图",true,"图形节点",true,"图形开始节点",true)
    return commands.Has(cmd)
}

; 旧配置可能把当前译名写到了配置键。无论界面语言如何，先找中文键，再找旧键。
ReadCommandConfig(path, serial, cmd) {
    SplitSerialTextAndNumbers(serial, &name, &number)
    canonical := cmd number
    value := CfgRead(path, SettingSection, canonical, "")
    if (value != "" || !CommandHasLegacyResource(cmd))
        return value
    if (serial != canonical) {
        value := CfgRead(path, SettingSection, serial, "")
        if (value != "")
            return value
    }
    for alias in CommandLanguageIndex().Aliases.Get(cmd, Map()) {
        if (alias == name)
            continue
        value := CfgRead(path, SettingSection, alias number, "")
        if (value != "")
            return value
    }
    return ""
}

KeyUsesTargetWindow(data) => data.HasOwnProp("OperationType") && data.OperationType == "目标窗口"

KeyCanTargetWindow(key) {
    return !RegExMatch(key, "i)^(?:[LMRX]Button\d*|Wheel\w*|(?:Browser|Media|Volume|Bright|Launch)_.*|PrintScreen|ScrollLock|NumLock|CapsLock|[LR]?Win|AppsKey)$")
}

NormalizeCommandData(cmd, Data) {
    RestoreCommandDefaults(cmd, Data)
    CmdEnumNorm(cmd, Data)
    if (cmd == "浏览器")
        Data.ActionType := BrowserActions.Action(Data.ActionType)
    switch cmd {
        case "输入": EnsureInputData(Data)
        case "变量提取":
            if (!Data.HasOwnProp("AllowLineBreaks"))
                Data.AllowLineBreaks := 0
            ; 旧指令的局部 OCR 和跳过覆盖设置不再生效。
            for field in ["OCRType", "OcrEngine", "IsIgnoreExist"] {
                if (Data.HasOwnProp(field))
                    Data.DeleteProp(field)
            }
        case "提示":
            if (Data.Type == "倒计时")
                Data.CountDownMode := PromptCountDownMode(Data.CountDownMode)
        case "AI判断": Data.Source := AiDecision.SourceName(Data.Source)
        case "YOLO":
            if (Data.MatchMode != "")
                Data.MatchMode := CurrentCommandChoice(Data.MatchMode, Yolo.Matches)
            task := CommandYoloTask(Data)
            if (task == "detect" || task == "segment" || task == "pose" || task == "obb")
                Data.TargetMode := CurrentCommandChoice(Data.TargetMode, Yolo.Targets)
            if (task != "" && task != "classify" && task != "depth")
                Data.ActionType := CurrentCommandChoice(Data.ActionType, Yolo.Actions)
        case "翻译":
            Data.Source := CurrentCommandChoice(Data.Source, TranslateCommand.Sources)
            Data.Target := CurrentCommandChoice(Data.Target, TranslateCommand.Targets)
            Data.Engine := CurrentCommandChoice(Data.Engine, TranslateCommand.Engines)
            if (TranslateCommand.IsLocal(Data.Engine))
                Data.Device := CurrentCommandChoice(Data.Device, TranslateCommand.Devices)
        case "进程管理":
            Data.Action := ProcessManage.ActionKey(Data.Action)
            Data.MatchBy := CurrentCommandChoice(Data.MatchBy, ProcessManage.MatchModes)
            if (Data.Action == "进程信息")
                Data.PickMatch := CurrentCommandChoice(Data.PickMatch, ProcessManage.MatchPicks)
    }
    if (cmd == "变量")
        NormalizeVariableAssignmentRows(Data)
    for field in ["CurCMD", "LoopBody", "BodyMacro", "TrueMacro", "FalseMacro", "DefaultMacro", "SubMacro"] {
        if (Data.HasOwnProp(field) && Type(Data.%field%) == "String")
            Data.%field% := GetLangMacro(Data.%field%, 2)
    }
    for field in ["MacroArr", "TrueMacroArr", "FalseMacroArr", "StartMacroArr", "EndMacroArr", "NodeArr", "EmptyNode", "NextNodeArr"] {
        if (!Data.HasOwnProp(field) || !(Data.%field% is Array))
            continue
        for i, value in Data.%field% {
            if (Type(value) == "String")
                Data.%field%[i] := GetLangMacro(value, 2)
        }
    }
}

; 编号移动（移动1）读配置后还原为内联；已是 移动_X_Y_速度 则原样返回。
ExpandNumberedMoveCommand(cmd) {
    if (!RegExMatch(cmd, "^([ \t]*(?:🚫|▶|⭐)*)([^_|]+?)(?=[ \t]*(?:[_|]|$))", &m))
        return cmd
    key := m[2]
    SplitSerialTextAndNumbers(key, &text, &num)
    if (num == "" || GetCommandKey(text) != "移动")
        return cmd
    cmdKey := GetCommandKey(text)
    if (!MySoftData.DataFileMap.Has(cmdKey) || ReadCommandConfig(MySoftData.DataFileMap[cmdKey], key, cmdKey) == "")
        return cmd
    data := GetMacroCMDData(key)
    if (!IsObject(data))
        return cmd
    inline := FormatMoveInlineCmd(data.PosX, data.PosY, data.Speed, data.MoveMode)
    tail := SubStr(cmd, StrLen(m[0]) + 1)
    auto := data.PosX " " data.PosY
    if (RegExMatch(tail, "^_([^_|]+)(?=[_| \t]|$)", &rm) && rm[1] == auto)
        tail := SubStr(tail, StrLen(rm[0]) + 1)
    return m[1] inline tail
}

SaveMacroCMDData(Data, collectImages := true) {
    SplitSerialTextAndNumbers(Data.SerialStr, &cmd, &number)
    cmdKey := GetCommandKey(cmd)
    DataFile := MySoftData.DataFileMap[cmdKey]
    Data.SerialStr := cmdKey number
    NormalizeCommandData(cmdKey, Data)
    ValidateCommandVariableNames(cmdKey, Data)
    if collectImages && RegExMatch(cmdKey, "^搜索(?:Pro|All|Combo)?$")
        CollectSavedSearchImages(Data, RmtPaths.Parent(DataFile))
    saveStr := SerializeCommandData(Data, cmdKey)
    CfgWrite(saveStr, DataFile, SettingSection, Data.SerialStr)
    RegisterVariableIconTypes(cmdKey, Data)
    if (cmdKey == "变量")
        RegisterHandleVariableRows(Data)
    if (MySoftData.DataCacheMap.Has(Data.SerialStr))
        MySoftData.DataCacheMap.Delete(Data.SerialStr)
}

; 统一拦截普通编辑器、图形节点与其他直接保存入口，读取参数不按保存名称校验。
ValidateCommandVariableNames(cmd, data) {
    rules := MySoftData.HasProp("DataClassMap") && MySoftData.DataClassMap.Has(cmd)
        ? CommandDefaultRules(cmd, data, CommandDefaultValues(cmd, data)) : Map()
    fields := ["SaveName", "SaveVar", "VarName", "ResultSaveName", "CoordXName", "CoordYName", "AllSaveName",
        "TimeoutStatusVar", "ResultVar", "ErrorVar", "ControlVar", "ValueVar", "StateVar", "ClassVar", "HwndVar",
        "XVar", "YVar", "WindowXVar", "WindowYVar", "WidthVar", "HeightVar", "CountVar", "NameVar",
        "PidVar", "PathVar", "ExistVar", "StatusVar", "StartTimeVar", "UptimeVar", "CpuVar", "GpuVar",
        "ResultArray", "ResponseVar", "ConfVar", "RatioVar", "DepthVar",
        "PageIdVar", "PageUrlVar", "PageTitleVar", "PageStateVar",
        "ElementExistsVar", "ElementValueVar", "ElementRefVar", "ElementTabIdVar", "ElementStateVar", "ElementHtmlVar",
        "ElementXVar", "ElementYVar", "ElementPageXVar", "ElementPageYVar", "ElementWidthVar", "ElementHeightVar"]
    Loop 12
        fields.Push("ResultVar" A_Index)
    for field in fields {
        if (!rules.Get(field, true))
            continue
        if (data.HasOwnProp(field) && data.%field% != "") {
            error := CustomVariableNameError(data.%field%)
            if (error != "")
                throw ValueError(GetLang(error), , data.%field%)
        }
    }
    arrays := ["SaveNameArr", "UpdateNameArr"]
    if (cmd == "变量" || cmd == "变量提取")
        arrays.Push("VariableArr")
    for field in arrays {
        if (!data.HasOwnProp(field) || !(data.%field% is Array))
            continue
        for name in data.%field% {
            if (name == "")
                continue
            error := CustomVariableNameError(name)
            if (error != "")
                throw ValueError(GetLang(error), , name)
        }
    }
}

; 调试起点标记：▶（旧配置兼容 ⭐）；界面用向右键帽 Path，不直接画 ▶
CmdDebugMark() {
    return Chr(0x25B6)
}

CmdIsDebug(cmd) {
    return InStr(cmd, Chr(0x25B6)) || InStr(cmd, Chr(0x2B50))
}

CmdStripDebug(cmd) {
    cmd := StrReplace(cmd, Chr(0x25B6), "")
    return StrReplace(cmd, Chr(0x2B50), "")
}

; 仅剥离「行首」的调试当前位置标记 →（U+2192）。
; ⚠️ 关键：→ 同时是手柄 D-pad「右」的显示名（如 🎮→），绝不能全局 StrReplace，
; 否则会破坏 ParseCmdJoyDisplay 的手柄键名还原（DpadRight 失效）。
; 旧调试标记恒为单条指令文本的首字符前缀，故只剥行首即可，主/Worker 共享。
CmdStripCurPos(text) {
    if (text != "" && SubStr(text, 1, 1) == Chr(0x2192))
        return SubStr(text, 2)
    return text
}

; 向右键帽（删除末尾 E750 镜像，中间无 X）
CmdKeyRightPathData() {
    return "M 1.5,2 L 10.2,2 L 14.2,6 L 10.2,10 L 1.5,10 Z"
}

CmdKeyRightIconXaml(brush := "{DynamicResource Accent}", w := 13, h := 11, stroke := "1.8") {
    return '<Path Width="' w '" Height="' h '" Stretch="Uniform" Stroke="' brush '" StrokeThickness="' stroke '"'
        . ' Fill="Transparent" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"'
        . ' Data="' CmdKeyRightPathData() '" VerticalAlignment="Center" HorizontalAlignment="Center" IsHitTestVisible="False"/>'
}

GetCmdStr(param) {
    param := StrReplace(param, "🚫", "")
    param := CmdStripDebug(param)
    return param
}

GetCmdSymbol(cmd) {
    ; 优化：使用InStr替代RegExMatch（单字符匹配更快）
    IsSkip := InStr(cmd, "🚫")
    IsDebug := CmdIsDebug(cmd)
    SkipStr := IsSkip ? "🚫" : ""
    DebugStr := IsDebug ? CmdDebugMark() : ""
    Symbol := Format("{}{}", SkipStr, DebugStr)
    return Symbol
}

GetCmdOnlyText(param) {
    param := GetCmdStr(param)
    ; 优化：使用单次遍历拆分（替代RegExReplace）
    dummyNumbers := ""
    SplitSerialTextAndNumbers(param, &textOnly, &dummyNumbers)
    return textOnly
}

SetDLConValue(Con, Arr, Text) {
    Con.Delete()
    Con.Add(Arr)
    if (Con.Type == "ComboBox") {
        Con.Text := Text
        return
    }

    if (Con.Type == "DDL") {
        Con.Text := Arr.Length >= 1 ? Arr[1] : ""
        loop Arr.Length {
            if (Arr[A_Index] == Text) {
                Con.Text := Text
                break
            }
        }
    }

}

GetNameAndValueByParamArr(&NameArr, &ValueArr, ParamArr) {
    NameArr := []
    ValueArr := []
    i := 2
    while (i <= paramArr.Length) {
        NameArr.Push(paramArr[i])
        ValueArr.Push(paramArr[i + 1])
        i += 2
    }
}

; 界面显示常见编码名，实际读写仍使用 AutoHotkey 的代码页名称。
GetEncodingDisplayName(Encoding) {
    if (Encoding == "CP0")
        return "ANSI"
    if (Encoding == "CP936")
        return "GB2312"
    if (Encoding == "CP54936")
        return "GB18030"
    if (Encoding == "CP950")
        return "BIG5"
    return Encoding
}

GetAhkEncodingName(Encoding) {
    if (Encoding == "ANSI")
        return "CP0"
    if (Encoding == "GB2312")
        return "CP936"
    if (Encoding == "GB18030")
        return "CP54936"
    if (Encoding == "BIG5")
        return "CP950"
    return Encoding
}


; 迁移生成的末尾宏操作随分支保存。分支体提前返回后，仍在原来的边界执行它。
SplitCompareBranchTail(macro) {
    static pattern := "is)^([\s\S]*[,，\r\n⫶])?[ \t]*((?:🚫|▶|⭐)*(?:宏操作|Ctrl)(\d+)(?=[_| \t]|$)[^,，\r\n⫶]*)[ \t]*$"
    if (RegExMatch(RTrim(macro, " `t`r`n,，⫶"), pattern, &m)) {
        data := GetMacroCMDData("宏操作" m[3])
        if (IsObject(data) && data.HasOwnProp("BranchTail") && data.BranchTail) {
            action := ""
            if (SubStr(m[2], 1, 2) != "🚫" && data.MacroType == "当前宏"
                && (data.CallType == "循环-跳过本轮" || data.CallType == "循环-跳出" || data.CallType == "分支-跳出"))
                action := data.CallType
            return {Body: RTrim(m[1], " `t`r`n,，⫶"), Tail: m[2], Action: action}
        }
    }
    return {Body: macro, Tail: "", Action: ""}
}

ReplaceCompareBranchBody(macro, body) {
    return AppendCompareBranchTail(body, SplitCompareBranchTail(macro).Tail)
}

AppendCompareBranchTail(body, tail) {
    if (tail == "")
        return body
    if (Trim(body, " `t`r`n") == "" || RegExMatch(body, "[,，\r\n⫶][ \t]*$"))
        return body tail
    return body "," tail
}

; 从单条指令文本中提取规范化序列号（如 "搜索1"），非配置型指令返回 ""
ExtractCmdSerial(cmd) {
    if (cmd == "")
        return ""
    if (!RegExMatch(cmd, "^[ \t]*(?:🚫|▶|⭐)*([^_|]+?)(?=[ \t]*(?:[_|]|$))", &m))
        return ""
    SplitSerialTextAndNumbers(Trim(m[1]), &text, &num)
    if (num == "")
        return ""
    cmdKey := GetCommandKey(text)
    if (!MySoftData.DataFileMap.Has(cmdKey))
        return ""
    return cmdKey num
}

; 从以 "|" / "," / "⫶" / 换行分隔的宏指令串中收集所有配置型指令序列号
CollectCmdSerialsFromText(text, outMap) {
    if (text == "")
        return
    for _, part in StrSplit(text, ["|", ",", "⫶", "`r", "`n"]) {
        s := ExtractCmdSerial(part)
        if (s != "")
            outMap[s] := true
    }
}

; 清理不再被任何宏、流程图节点或嵌套指令引用的 XXXFile.toml 配置项
CleanupUnusedCmdConfigs(candidates, macroRoot := 0) {
    targets := Map()
    for _, s in candidates {
        SplitSerialTextAndNumbers(s, &text, &num)
        if (num == "")
            continue
        cmdKey := GetCommandKey(text)
        if (MySoftData.DataFileMap.Has(cmdKey))
            targets[cmdKey num] := MySoftData.DataFileMap[cmdKey]
    }
    if (targets.Count == 0)
        return 0

    used := Map()
    root := IsObject(macroRoot) ? macroRoot : TomlUtil_RootMap()
    if (IsObject(root)) {
        for _, seg in root {
            if !(seg is Map)
                continue
            for _, field in ["Macro", "PreMacro", "PostMacro", "StopMacro"] {
                if (seg.Has(field) && seg[field] != "")
                    CollectCmdSerialsFromText(GetLangMacro(String(seg[field]), 2), used)
            }
            if (seg.Has("TimingSerial") && seg["TimingSerial"] != "") {
                ts := ExtractCmdSerial(String(seg["TimingSerial"]))
                if (ts != "")
                    used[ts] := true
            }
        }
    }

    ; 检查流程图节点与嵌套指令容器中的引用
    global GraphNodeFile, GraphStartNodeFile, LoopFile, CompareFile, CompareProFile, SearchComboFile, OperationFile, SubMacroFile, PromptFile
    refFiles := [GraphNodeFile, GraphStartNodeFile, LoopFile, CompareFile, CompareProFile, SearchComboFile, OperationFile, SubMacroFile, PromptFile]
    for _, f in refFiles {
        if (f == "" || !FileExist(f))
            continue
        fRoot := Cfg_Load(f)
        if !(fRoot is Map) || !fRoot.Has(SettingSection)
            continue
        sec := fRoot[SettingSection]
        if !(sec is Map)
            continue
        for _, val in sec {
            vStr := String(val)
            for s, _ in targets {
                if (!used.Has(s) && InStr(vStr, s))
                    used[s] := true
            }
        }
    }

    deleted := 0
    for s, dataFile in targets {
        if (used.Has(s))
            continue
        try {
            CfgDelete(dataFile, SettingSection, s)
            Cfg_FlushFile(dataFile)
        }
        if (MySoftData.DataCacheMap.Has(s))
            MySoftData.DataCacheMap.Delete(s)
        deleted += 1
    }
    return deleted
}
