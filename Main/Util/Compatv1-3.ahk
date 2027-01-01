#Requires AutoHotkey v2.0

; 早期测试版的 ConfigVersion 是配置格式号。正式版使用 VersionKind=AppVersion。
Compat13_PreviewMarker(version, app) {
    static formats := Map("1.3", [1, 2], "1.3.4", [3], "1.3.11", [4, 5, 6], "1.3.12", [7])
    if !formats.Has(version)
        return ""
    ; 安装方案可能只有格式号。同一格式共享转换步骤，缺少软件版本时按最早一版处理。
    for number in formats[version] {
        if app == "" || app == "1.3F" number
            return "1.3F" number
    }
    return ""
}

; 早期安装只在方案中写版本。仅从带宏表的实际方案推断全局设置来源。
Compat13_PreviewRoot(dir) {
    if !FileExist(RmtPaths.Join(dir, "MainSettings.toml")) || FileExist(RmtPaths.Join(dir, "MacroFile.toml"))
        return ""
    loop files, RmtPaths.Join(dir, "*"), "D" {
        profile := A_LoopFileFullPath
        if InStr(A_LoopFileAttrib, "L") || !FileExist(RmtPaths.Join(profile, "MacroFile.toml"))
            continue
        path := Compat_VersionFile(profile)
        if !FileExist(path) || InStr(FileGetAttrib(path), "L") || Compat_UsesAppVersion(profile)
            continue
        marker := Compat13_PreviewMarker(Compat_ReadVersion(profile), CfgRead(path, "RMT", "AppVersion", ""))
        if marker != ""
            return marker
    }
    return ""
}

Compat13_NormalizeMacroRef(data) {
    ; 旧 INI 的目标以页签编号和 MacroSerial 表示，必须在分配新 ID 前还原。
    data.MacroType := CmdEnumNum(data.MacroType, ["当前宏", "按键宏", "字串宏", "菜单宏", "定时宏", "宏"])
    if (!data.HasOwnProp("Serial") && data.HasOwnProp("MacroSerial"))
        data.Serial := data.MacroSerial
}

; 在迁移副本中合并旧页签，不能覆盖正在运行的方案和表索引。
Compat13_UpgradeSplitTables(dir) {
    global MySoftData, MacroFile, TimingFile
    path := RmtPaths.Join(dir, "MacroFile.toml")
    if !FileExist(path)
        return
    Compat_CheckMacroOrder(path)
    previous := A_IsCritical
    oldData := MySoftData
    oldMacro := IsSet(MacroFile) ? MacroFile : ""
    oldTiming := IsSet(TimingFile) ? TimingFile : ""
    Critical("On")
    try {
        MySoftData := SoftData()
        MacroFile := path
        TimingFile := RmtPaths.Join(dir, "TimingFile.toml")
        LoadCurMacroSetting()
        Compat_FlushProfile(dir)
        Compat_CheckMacroOrder(path)
    } finally {
        MySoftData := oldData, MacroFile := oldMacro, TimingFile := oldTiming
        Critical(previous)
    }
}

; 1.2.2 -> 1.3：按指令语义迁移，不按字符串全文替换。
; 迁移只读写给定目录；不借用当前配置的资源序号或软件偏好。
; 拆分游戏视角仍看 1.2.2 的数字，拆完再把指令枚举写成中文。
Compat13_Schemas() {
    return Map("SearchFile", SearchData, "SearchProFile", SearchData,
        "MMProFile", MMProData, "RunFile", RunData, "FileIOFile", FileIOData,
        "CompareFile", CompareData, "CompareProFile", CompareProData,
        "LoopFile", LoopData, "VariableFile", VariableData, "OperationFile", OperationData,
        "InputFile", InputData, "OutputFile", OutputData, "ExVariableFile", ExVariableData,
        "BGMouseFile", BGMouseData, "BGKeyFile", BGKeyData, "ArrayFile", ArrayData,
        "WindowManageFile", WindowManageData, "KeyCheckFile", KeyCheckData,
        "ScreenShotFile", ScreenShotData, "SubMacroFile", SubMacroData,
        "TextOpsFile", TextOpsData, "TimingFile", TimingData, "CommentFile", CommentData,
        "GraphNodeFile", MacroGraphNode, "GraphStartNodeFile", MacroGraphStartNode)
}

; 缺失字段从当前类补齐；数组保留旧条目数量（不能截成新版默认的一/两项）。
Compat13_FillDefaults(data, defaults) {
    for name, value in defaults.OwnProps() {
        if (!data.HasOwnProp(name))
            data.%name% := value
    }
}

Compat13_Drop(data, names) {
    for name in names {
        if (data.HasOwnProp(name))
            data.DeleteProp(name)
    }
}

; 旧运行和运行 Pro 共用文件，但序号独立。先保存新序号和映射，再重写宏及分支。
Compat13_UpgradeRuns(dir) {
    path := RmtPaths.Join(dir, "RunFile.toml")
    if !FileExist(path)
        return false
    static prefixes := Map("运行Pro", 1, "Run+", 1, "執行Pro", 1, "Lauf +", 1,
        "Corre+", 1, "Çalıştır Pro", 1, "Exécuter +", 1, "Correre+", 1)
    root := Cfg_Load(path, true).Clone()
    section := IniImport_Section()
    values := root[section] := Cfg_Seg(root, section).Clone()
    renames := Cfg_Seg(root, "RunMigration").Clone()
    for key, raw in values.Clone() {
        if !RegExMatch(key, "^(.+?)(\d+)$", &m) || !prefixes.Has(m[1])
            continue
        data := TryParseCommandData(raw)
        if !IsObject(data)
            throw Error(GetLang("读取失败：") path " " key)
        CompatEnsureRunData(data)
        CmdEnumNorm("运行", data)
        values[key] := JSON.stringify(data, 0)
        target := Compat13_Rename(values, key, "运行", renames)
        for prefix in prefixes {
            alias := prefix m[2]
            if !renames.Has(alias)
                renames[alias] := target
        }
    }
    if !renames.Count
        return false
    root["RunMigration"] := renames
    Cfg_WriteRoot(root, path)
    rewrite := (macro) => Compat13_RewriteCommandRenames(macro, renames)
    Compat_RewriteMacroFiles(dir, rewrite, Compat13_RewriteAllBranches, , , , rewrite)
    root := Cfg_Load(path, true).Clone()
    root.Delete("RunMigration")
    Cfg_WriteRoot(root, path)
    return true
}

Compat13_IsGameView(data) {
    mode := data.HasOwnProp("MouseMoveMode") ? data.MouseMoveMode : 0
    return mode == 2 || mode == "2" || mode == "游戏视角"
        || (data.HasOwnProp("IsGameView") && ParseBoolInt(data.IsGameView))
}

; 序列码前缀即指令键。须在游戏视角拆分之后调用，否则数字比较会失效。
Compat13_ApplyEnums(data, key) {
    if (!IsObject(data))
        return
    prefix := RegExReplace(String(key), "\d+$", "")
    if (prefix == "" && data.HasProp("SerialStr"))
        prefix := RegExReplace(String(data.SerialStr), "\d+$", "")
    command := CanonicalMoveCommandName(prefix)
    CmdEnumNorm(command, data)
    if (command == "后台鼠标" && !(data.HasOwnProp("UnifiedMouse") && data.UnifiedMouse)) {
        converted := MouseFromLegacyBG(data)
        for field, value in converted.OwnProps()
            data.%field% := value
    }
    if (command == "鼠标") {
        data.MouseObject := MMProMouseObject(data)
        data.ClickCount := MMProClickCount(data)
        data.ActionType := MMProExecuteAction(data)
    }
}

Compat13_Store(values, key, data) {
    Compat13_ApplyEnums(data, key)
    values[key] := JSON.stringify(data, 0)
}

Compat13_Normalize(data, stem) {
    schemas := Compat13_Schemas()
    if (!schemas.Has(stem))
        return
    ; 旧字段先归一化，避免默认字段挡住 RunPath/RunMode 等更早版本的映射。
    if (stem == "RunFile")
        CompatEnsureRunData(data)
    if (stem == "TimingFile")
        CompatNormalizeTimingData(data)
    if ((stem == "SearchFile" || stem == "SearchProFile") && !data.HasOwnProp("SearchImageType"))
        data.SearchImageType := 1 ; 新增软件级模型选项使用默认值，不借用当前正在运行的方案。
    ; 旧文本替换只保存 MatchType，补默认值前同步编辑器使用的 ArgsType。
    if (stem == "TextOpsFile" && data.HasOwnProp("Type") && data.Type == "文本替换"
        && data.HasOwnProp("MatchType"))
        data.ArgsType := data.MatchType
    ; 旧鼠标缺失动作时原默认是移动，不沿用新版的左键点击默认值。
    if (stem == "MMProFile" && !data.HasOwnProp("ActionType"))
        data.ActionType := "移动"
    if (stem == "MMProFile") {
        if (!data.HasOwnProp("OperationType"))
            data.OperationType := MouseOperationType(data)
        if (!data.HasOwnProp("WindowOrigin"))
            data.WindowOrigin := "外框"
    }
    defaults := schemas[stem]()
    ; 旧条件必须完成裸名称到引用的转换后才能标记新版语义。
    if ((stem == "CompareFile" || stem == "CompareProFile" || stem == "LoopFile") && defaults.HasOwnProp("ConditionOperandsVersion"))
        defaults.DeleteProp("ConditionOperandsVersion")
    if (stem == "VariableFile")
        defaults.OperaTypeArr := ["数值"] ; 缺失的旧来源仍按旧数值语义转换。
    if (stem == "WindowManageFile") {
        if (data.HasOwnProp("ActionType"))
            CmdEnumNorm("窗口管理", data)
        defaults.SearchValue := ""
    }
    if ((stem == "SearchFile" || stem == "SearchProFile") && !data.HasOwnProp("WinInfo"))
        defaults.WinInfo := ""
    if (stem == "InputFile" && data.HasOwnProp("Type") && (data.Type == "继续" || data.Type == "继续&取消"))
        defaults.Prompt := ""
    if (stem == "TimingFile") {
        ; 缺少周期参数时保留缺失状态，避免替旧宏猜测执行频率。
        defaults.DeleteProp("CustomInterval")
        defaults.DeleteProp("CustomUnit")
    }
    if (defaults.HasOwnProp("ConditionOperandsVersion"))
        defaults.DeleteProp("ConditionOperandsVersion")
    ; 老指令仍需按原规则读取未加花括号的变量。
    if (defaults.HasOwnProp("ExplicitVarRefs"))
        defaults.DeleteProp("ExplicitVarRefs")
    ; 1.2.2 的文件读写默认读取 Excel，不能用新版文本读取默认值判断序列号。
    if (stem == "FileIOFile")
        defaults.OperType := "读取Excel"
    Compat13_FillDefaults(data, defaults)
    if (stem == "FileIOFile")
        data.OperType := FileIONormType(data.OperType)
    if (stem == "SearchFile" || stem == "SearchProFile") {
        ; 废弃的窗口规则不自动挑选，不用其它分辨率条目覆盖当前选定参数。
        Compat13_Drop(data, ["ConfigName", "ConfigArr"])
        if (!data.HasOwnProp("Adaptive"))
            data.Adaptive := 0
    }
    if (stem == "MMProFile") {
        ; 先兼容更早版本布尔模式，再移除已废弃的窗口规则。
        if (data.HasOwnProp("IsGameView") && data.IsGameView)
            data.MouseMoveMode := 2
        else if (data.HasOwnProp("IsRelative") && data.IsRelative)
            data.MouseMoveMode := 1
        Compat13_Drop(data, ["ConfigName", "ConfigArr", "IsGameView", "IsRelative"])
    }
    if (stem == "CompareProFile" && data.VariNameArr is Array) {
        if (!(data.ControlTypeArr is Array))
            data.ControlTypeArr := []
        if (!(data.MacroArr is Array))
            data.MacroArr := []
        while (data.ControlTypeArr.Length < data.VariNameArr.Length)
            data.ControlTypeArr.Push("无")
        while (data.MacroArr.Length < data.VariNameArr.Length)
            data.MacroArr.Push("")
    }
    groups := Map(
        "CompareFile", ["ToggleArr", "NameArr", "CompareTypeArr", "VariableArr"],
        "LoopFile", ["ToggleArr", "NameArr", "CompareTypeArr", "VariableArr"],
        "VariableFile", ["ToggleArr", "OperaTypeArr", "VariableArr", "CopyVariableArr", "MinVariableArr", "MaxVariableArr"],
        "OperationFile", ["ToggleArr", "UpdateNameArr", "ExpressionArr"])
    if (groups.Has(stem)) {
        defaults := schemas[stem]()
        if (stem == "VariableFile")
            defaults.OperaTypeArr := ["数值"]
        fields := groups[stem]
        count := data.ToggleArr.Length
        for field in fields {
            arr := data.%field%
            while (arr.Length < count)
                arr.Push(defaults.%field%[1])
        }
    }
}

; 改名碰撞时分配新序号，所有引用随后按完整指令序列码改写。
Compat13_Rename(root, oldKey, prefix, renames) {
    suffix := RegExReplace(oldKey, "^.*?(\d+)$", "$1")
    newKey := prefix suffix
    n := 1
    while (root.Has(newKey) || renames.Has(newKey)) {
        newKey := prefix n
        n++
    }
    data := JSON.parse(root[oldKey], , false)
    data.SerialStr := newKey
    root[newKey] := JSON.stringify(data, 0)
    root.Delete(oldKey)
    renames[oldKey] := newKey
    return newKey
}

Compat13_MoveGameView(dir, key, data) {
    path := RmtPaths.Join(dir, "DeltaMoveFile.toml")
    root := Cfg_Load(path)
    target := Cfg_Seg(root, IniImport_Section())
    previous := Cfg_Seg(root, "GameViewMigration")
    if (previous.Has(key) && target.Has(previous[key]))
        return previous[key]
    delta := DeltaMoveData()
    delta.DeltaX := data.HasOwnProp("PosVarX") ? data.PosVarX : 0
    delta.DeltaY := data.HasOwnProp("PosVarY") ? data.PosVarY : 0
    delta.Count := data.HasOwnProp("Count") ? data.Count : 1
    delta.Interval := data.HasOwnProp("Interval") ? data.Interval : 1000
    for field in ["ErrMode", "ErrRetryCount", "ErrRetryInterval"] {
        if (data.HasOwnProp(field))
            delta.%field% := data.%field%
    }
    n := 1
    while (target.Has("增量移动" n))
        n++
    delta.SerialStr := "增量移动" n
    target[delta.SerialStr] := JSON.stringify(delta, 0)
    previous[key] := delta.SerialStr
    Cfg_WriteRoot(root, path)
    return delta.SerialStr
}

; 1.0.9 的指令名与英文序列码分开保存。搜索和搜索Pro都使用 Search 前缀，
; 按文件和指令名区分，同步改写资源键、SerialStr 和宏引用。
Compat13_UpgradeIniSerials(dir) {
    static formats := Map("SearchFile", ["搜索", "Search"], "SearchProFile", ["搜索Pro", "Search|Search\+"],
        "CompareFile", ["如果", "Compare"], "CompareProFile", ["如果Pro", "ComparePro|Compare\+"],
        "MMProFile", ["移动Pro", "MMPro"], "OutputFile", ["输出", "Output"], "RunFile", ["运行", "Run"],
        "LoopFile", ["循环", "Loop"], "SubMacroFile", ["宏操作", "SubMacro"], "VariableFile", ["变量", "Variable"],
        "ExVariableFile", ["变量提取", "ExVariable"], "OperationFile", ["运算", "Operation|Calc"],
        "BGMouseFile", ["后台鼠标", "BGMouse"], "BGKeyFile", ["后台按键", "BGKey"],
        "TextProcessFile", ["文本处理", "TextProcess"])
    sec := IniImport_Section()
    for stem, formatInfo in formats {
        path := RmtPaths.Join(dir, stem ".toml")
        if (!FileExist(path))
            continue
        textProcess := stem == "TextProcessFile"
        target := textProcess ? RmtPaths.Join(dir, "TextOpsFile.toml") : path
        root := Cfg_Load(target).Clone()
        values := root[sec] := Cfg_Seg(root, sec).Clone()
        journal := root["Compat13Renames"] := Cfg_Seg(root, "Compat13Renames").Clone()
        changed := false
        for key, raw in CfgSection(path, sec) {
            if (!RegExMatch(key, "^(?:" formatInfo[2] ")(\d+)$", &m))
                continue
            data := TryParseCommandData(raw)
            if (!IsObject(data))
                continue
            prefix := formatInfo[1]
            ref := prefix "_" key
            serial := prefix m[1]
            if (journal.Has(ref))
                continue
            n := 1
            while (values.Has(serial))
                serial := prefix n++
            if (textProcess)
                data := {LegacyTextProcess: data}
            else
                values.Delete(key)
            data.SerialStr := serial
            values[serial] := JSON.stringify(data, 0)
            journal[ref] := serial
            changed := true
        }
        if (changed)
            Cfg_WriteRoot(root, target)
    }
}

Compat13_UpgradeDir(dir, fromIni := true) {
    ; 测试版 TOML 的英文序列键直接用于宏，不能按 INI 的「指令_资源键」转换。
    if fromIni
        Compat13_UpgradeIniSerials(dir)
    journals := []
    sec := IniImport_Section()
    renames := Map()
    changed := false
    for stem, cls in Compat13_Schemas() {
        path := RmtPaths.Join(dir, stem ".toml")
        if (!FileExist(path))
            continue
        root := Cfg_Load(path)
        savedRenames := Cfg_Seg(root, "Compat13Renames")
        if (savedRenames.Count || stem == "FileIOFile" || stem == "RunFile" || stem == "MMProFile")
            journals.Push(stem)
        for key, target in savedRenames
            renames[key] := target
        if (!root.Has(sec))
            continue
        values := root[sec]
        before := JSON.stringify(values, 0)
        for key, val in values.Clone() {
            data := TryParseCommandData(val)
            if (!IsObject(data))
                continue
            Compat13_Normalize(data, stem)
            if (stem == "FileIOFile" && RegExMatch(key, "^文件读写\d+$") && FileIOIsExcelType(data.OperType)) {
                Compat13_Store(values, key, data)
                Compat13_Rename(values, key, "Excel", renames)
            }
            else if (stem == "MMProFile" && RegExMatch(key, "^(鼠标|移动Pro|鼠标移动Pro)\d+$")) {
                if (Compat13_IsGameView(data)) {
                    renames[key] := Compat13_MoveGameView(dir, key, data)
                    values.Delete(key)
                } else {
                    Compat13_Drop(data, ["Count", "Interval"])
                    Compat13_Store(values, key, data)
                }
            }
            else
                Compat13_Store(values, key, data)
            if (renames.Has(key))
                savedRenames[key] := renames[key]
        }
        if (before != JSON.stringify(values, 0)) {
            Cfg_WriteRoot(root, path)
            changed := true
        }
    }
    rewrite := (macro) => Compat13_Macro(macro, renames)
    changed := Compat_RewriteMacroFiles(dir, rewrite, Compat13_RewriteAllBranches) || changed
    Compat13_ClearRenameJournal(dir, journals)
    return changed
}

Compat13_ClearRenameJournal(dir, stems) {
    for stem in stems {
        path := RmtPaths.Join(dir, stem ".toml")
        root := Cfg_Load(path)
        if (root.Has("Compat13Renames") && root["Compat13Renames"].Count) {
            root.Delete("Compat13Renames")
            Cfg_WriteRoot(root, path)
        }
    }
    path := RmtPaths.Join(dir, "DeltaMoveFile.toml")
    root := Cfg_Load(path)
    if (root.Has("GameViewMigration") && root["GameViewMigration"].Count) {
        root.Delete("GameViewMigration")
        Cfg_WriteRoot(root, path)
    }
}

; 只遍历宏表和指令资源里的宏字段，避免改写备注、提示正文和路径。
Compat_RewriteMacroFiles(dir, rewriteMacro, rewriteBranches, beforeWrite := "", skipFile := "", rewriteBinding := "", rewriteBreakpoints := "", checkedFiles := "") {
    changed := false
    loop files, RmtPaths.Join(dir, "*.toml") {
        if (A_LoopFileName == skipFile || (IsObject(checkedFiles) && checkedFiles.Has(A_LoopFileName)))
            continue
        path := A_LoopFileFullPath
        if (A_LoopFileName == "MacroFile.toml") {
            ; 通过 TomlUtil 保留 [[table]] 数组，不能使用 Cfg 的标量存储层写宏表。
            ; 启动检查在扫描前统一失效，TomlUtil_Write 写回也会失效。
            if (!IsObject(checkedFiles))
                TomlUtil_Invalidate(path)
            root := TomlUtil_RootMap(path)
            dirty := false
            for section, fields in root {
                if (!(fields is Map))
                    continue
                for key, value in fields {
                    field := TomlUtil_StripKey(key)
                    if (Type(value) == "String" && RegExMatch(field, "^(?:Macro|PreMacro|PostMacro|StopMacro|[A-Za-z]+MacroArr\d+)$")) {
                        next := rewriteMacro.Call(value)
                        if (next != value) {
                            fields[key] := next
                            dirty := true
                        }
                    }
                    if (rewriteBreakpoints != "" && Type(value) == "String" && field == "Breakpoints") {
                        next := rewriteBreakpoints.Call(value)
                        if (next != value) {
                            fields[key] := next
                            dirty := true
                        }
                    }
                    if (rewriteBinding != "" && Type(value) == "String" && (field == "FrontInfo" || field == "BindWindow")) {
                        next := rewriteBinding.Call(value)
                        if (next != value) {
                            fields[key] := next
                            dirty := true
                        }
                    }
                }
            }
            if (dirty) {
                if (beforeWrite != "")
                    beforeWrite.Call()
                TomlUtil_Write(root, path)
                CfgInvalidate(path)
                changed := true
            }
            continue
        }
        root := Cfg_Load(path)
        dirty := false
        for section, fields in root {
            for key, value in fields {
                if (Type(value) != "String")
                    continue
                data := TryParseCommandData(value)
                if (!IsObject(data))
                    continue
                if (rewriteBranches.Call(data, rewriteMacro)) {
                    fields[key] := JSON.stringify(data, 0)
                    dirty := true
                }
            }
        }
        if (dirty) {
            if (beforeWrite != "")
                beforeWrite.Call()
            Cfg_WriteRoot(root, path)
            changed := true
        }
    }
    return changed
}

Compat13_RewriteBranches(data, rewrite) {
    return Compat_RewriteMacroFields(data, rewrite,
        ["TrueMacro", "FalseMacro", "DefaultMacro", "LoopBody", "CurCMD"], ["MacroArr"])
}

Compat_RewriteMacroFields(data, rewrite, fields, arrays) {
    changed := false
    for field in fields {
        if (!data.HasOwnProp(field) || Type(data.%field%) != "String")
            continue
        next := rewrite.Call(data.%field%)
        if (next != data.%field%) {
            data.%field% := next
            changed := true
        }
    }
    for field in arrays {
        if (!data.HasOwnProp(field) || !(data.%field% is Array))
            continue
        for index, value in data.%field% {
            if (Type(value) != "String")
                continue
            next := rewrite.Call(value)
            if (next != value) {
                data.%field%[index] := next
                changed := true
            }
        }
    }
    return changed
}

Compat13_Macro(macro, renames) {
    ; 保留分隔符、换行和空参数，只替换每条命令本身。
    result := ""
    start := 1
    while (pos := RegExMatch(macro, "[^,，`n⫶]+", &match, start)) {
        result .= SubStr(macro, start, pos - start) Compat13_Command(renames, match)
        start := pos + StrLen(match[0])
    }
    return result SubStr(macro, start)
}

Compat13_Command(renames, match) {
    original := match[0]
    cmd := Trim(original, " `t`r")
    suffix := ""
    if (suffixPos := InStr(cmd, "|EH:")) {
        suffix := SubStr(cmd, suffixPos)
        cmd := SubStr(cmd, 1, suffixPos - 1)
    }
    parts := SplitCommand(cmd)
    if (parts.Length == 0)
        return original
    marker := GetCmdSymbol(parts[1])
    parts[1] := GetCmdStr(parts[1])
    ; 早期 RMT 指令只保存动作，后续的内联转换需要类别。
    if (parts.Length >= 2 && GetCommandKey(parts[1]) == "RMT指令") {
        static categories := Map("自由贴", "图文",
            "启用键鼠", "输入控制", "禁用键鼠", "输入控制", "显示轮盘", "宏控制", "关闭轮盘", "宏控制",
            "暂停所有宏", "宏控制", "恢复所有宏", "宏控制", "终止所有宏", "宏控制",
            "开启变量监视", "调试", "关闭变量监视", "调试", "开启指令显示", "调试", "关闭指令显示", "调试",
            "关闭软件", "软件自身", "休眠", "软件自身", "重载", "软件自身")
        action := RmtCommandActionKey(parts[2])
        if (categories.Has(action)) {
            parts[1] := "RMT指令"
            parts[2] := action
            parts.InsertAt(2, categories[action])
        }
    }
    if (parts.Length >= 2 && RegExMatch(parts[2], "^[A-Za-z]+\+?\d+$")) {
        ref := GetCommandKey(parts[1]) "_" parts[2]
        if (renames.Has(ref)) {
            parts[1] := renames[ref]
            parts.RemoveAt(2)
        }
    }
    if (renames.Has(parts[1]))
        parts[1] := renames[parts[1]]
    ; 内联指令里的模式/动作编号写成中文。序列码指令（如按键1、移动2）没有这些段。
    if ((parts[1] == "移动" || parts[1] == "鼠标移动") && parts.Length >= 5 && IsNumber(parts[5]))
        parts[5] := CmdEnumMoveMode(parts[5])
    if (parts[1] == "按键" && parts.Length >= 3 && IsNumber(parts[3]))
        parts[3] := CmdEnumKeyAct(parts[3])
    ; 纯手柄按钮/模拟轴迁到新手柄语法；混合键鼠+手柄组合仍由旧执行器整体发送，避免拆开改变同时按下语义。
    if (parts[1] == "按键" && parts.Length >= 2) {
        joy := []
        allJoy := true
        for key in StrSplit(parts[2], "⎖") {
            mapped := Compat13_JoyShort(key)
            if (mapped == key) {
                allJoy := false
                break
            }
            joy.Push(mapped)
        }
        if (allJoy && joy.Length) {
            parts[1] := "手柄"
            parts[2] := ""
            for key in joy
                parts[2] .= (parts[2] == "" ? "" : "+") key
        }
    }
    result := marker
    for i, part in parts
        result .= (i == 1 ? "" : "_") part
    return StrReplace(original, cmd suffix, result suffix, true, , 1)
}

Compat13_JoyShort(key) {
    ; 与编辑器、录制及回放共用旧业务键名转换。
    return JoyInternalToShort(key)
}

; 只在旧 MainSettings.ini 转换时应用。没有对应项的键不带入，缺省值由 1.3 加载器提供。
; 不迁移运行态/旧界面选中索引，不把旧分散颜色或自定义色板强行映射成新主题槽位。
Compat13_Settings(sections) {
    supported := Map()
    for key in ["CurSettingName", "SettingArrStr", "MacroTotalCount", "NormalPeriod", "HoldFloat", "PreIntervalFloat", "IntervalFloat", "CoordXFloat", "CoordYFloat"]
        supported[key] := true
    for key in ["SuspendHotkey", "PauseHotkey", "KillMacroHotkey", "IsToolCheck", "ToolCheckHotKey", "RecordMacroHotKey", "ToolTextFilterHotKey", "ScreenShotHotKey"]
        supported[key] := true
    for key in ["FreePasteHotKey", "RecordKeyboard", "RecordMouse", "RecordJoy", "RecordMouseTrail", "RecordMouseTrailSpeed", "RecordHoldMuti", "RecordAutoLoosen"]
        supported[key] := true
    for key in ["RecordJoyInterval", "RecordShowBorder", "OCRType", "IsBootStart", "IsAdminStart", "ShowSplitLine", "FixedMenuWheel", "MenuWheelSelectMode"]
        supported[key] := true
    for key in ["MenuWheelShowTooltip", "MenuWheelScale", "Theme", "UIPanelShowOnActive", "UIPanelBtnHeight"]
        supported[key] := true
    for key in ["UIPanelFontSize", "UIPanelBtnWidth", "UIPanelCols", "IsModalSubGui", "MutiThreadNum", "DynamicCorePoolSize", "ElasticTimeout", "MacroStopType",
        "TriggerJoyType"]
        supported[key] := true
    for key in ["SoftBGColor", "NoVariableTip", "CMDTip", "CheckForeground", "ScreenShotType", "KeyDownDown", "AutoLoosenModifier", "ContinuousTrigger"]
        supported[key] := true
    for key in ["AgreeAgreement", "WinPosX", "WinPosY", "Lang", "FontType", "JoyType", "PreferredMacroEditor"]
        supported[key] := true
    for key in ["SharedCopy", "GeneralContextMenu", "BranchContextMenu", "RemarkAutoType", "CMDWidth", "CMDHeight", "CMDPosX", "CMDPosY"]
        supported[key] := true
    for key in ["CMDTransparency", "CMDFontSize", "CMDLogFilePath", "VarListenTop", "VarListenWidth", "VarListenHeight"]
        supported[key] := true
    sec := IniImport_Section()
    if (sections.Has(sec)) {
        values := sections[sec]
        for key in values.Clone() {
            if (!supported.Has(key))
                values.Delete(key)
        }
        ; 已有对应含义的枚举照用；非法/已移除的选项删除，让读取端使用当前默认值。
        if (values.Has("JoyType") && values["JoyType"] == "PS5")
            values["JoyType"] := "DS4" ; 与 1.3 加载器已有的 ViGEm 别名对应。
        enums := Map("MacroStopType", "1,2",
            "KeyDownDown", "1,2", "MenuWheelSelectMode", "1,2", "JoyType", "Xbox,DS4")
        for key, options in enums {
            if (values.Has(key) && !InStr("," options ",", "," values[key] ","))
                values.Delete(key)
        }
    }
    ; 预设名称交给现有主题加载器校验；不支持的预设自动回退默认主题。
    theme := Map()
    if (sections.Has("ThemeColors") && sections["ThemeColors"].Has("AppTheme")) {
        name := sections["ThemeColors"]["AppTheme"]
        if (name != "Custom")
            theme["AppTheme"] := name
    }
    for name in sections.Clone() {
        if (name != sec)
            sections.Delete(name)
    }
    if (theme.Count)
        sections["ThemeColors"] := theme
    return sections
}

Compat13_UpgradeProfile(dir, fromIni := true) {
    Compat13_UpgradeDir(dir, fromIni)
    Compat13_UpgradeBuiltinVariables(dir)
    Compat13_UpgradeWindowBindings(dir)
    Compat13_UpgradePrompts(dir)
    Compat13_UpgradeCommands(dir)
    Compat13_UpgradeCompareBranches(dir)
    Compat13_UpgradeVariableAssignments(dir)
}

Compat13_UpgradeBuiltinVariables(dir, checkedFiles := "") {
    return Compat_RewriteMacroFiles(dir, Compat13_RewriteBuiltinCommands, Compat13_RewriteBuiltinData, "", "CommentFile.toml", Compat13_RewriteBuiltinTemplate, "", checkedFiles)
}

Compat13_UpgradeWindowBindings(dir, checkedFiles := "") {
    return Compat_RewriteMacroFiles(dir, (text) => text, Compat13_RewriteWindowBindings, "", "", NormalizeWindowBinding, "", checkedFiles)
}

Compat13_RewriteWindowBindings(data, *) {
    changed := false
    for field in ["WinInfo", "WinInfoArr", "BindWindow", "FrontInfo", "Front", "FrontStr", "TargetTitle", "SearchValue",
        "winInfo", "targetTitle", "frontStr", "ssWinInfo", "wmSearchValue"]
        changed := Compat13_RewriteBuiltinField(data, field, NormalizeWindowBinding) || changed
    for _, value in data.OwnProps() {
        if (value is Array) {
            for item in value {
                if (IsObject(item) && !(item is Array))
                    changed := Compat13_RewriteWindowBindings(item) || changed
            }
        } else if (IsObject(value))
            changed := Compat13_RewriteWindowBindings(value) || changed
    }
    return changed
}

Compat13_BuiltinName(name) {
    original := name
    if (SubStr(name, 1, 1) == "❖")
        name := SubStr(name, 2)
    switch name, false {
        case "当前鼠标坐标X", "Mouse X": return "运行时坐标X"
        case "当前鼠标坐标Y", "Mouse Y": return "运行时坐标Y"
        case "当前星期几", "Weekday": return "运行时星期"
        case "当前日期", "Current Date": return "日期文本"
        case "当前时间", "Current Time": return "时分文本"
        case "当前时间(秒)", "当前时间秒", "Current Time (Seconds)": return "时分秒文本"
        case "Current Second": return "运行时秒"
    }
    return GetBuiltinVarName(original)
}

Compat13_RewriteBuiltinTemplate(text) {
    start := 1
    result := ""
    while (pos := RegExMatch(text, "(?<!/)\{([^{}]+)\}", &ref, start)) {
        result .= SubStr(text, start, pos - start) "{" Compat13_BuiltinName(ref[1]) "}"
        start := pos + StrLen(ref[0])
    }
    return result SubStr(text, start)
}

Compat13_RewriteBuiltinCommands(macro) {
    start := 1
    result := ""
    pattern := "i)(^|[,，\r\n⫶])([ \t]*(?:🚫|▶|⭐)*)(间隔|Interval|变量|Var)_([^_,，\r\n⫶]+)(?:_([^_,，\r\n⫶]+))?"
    while (pos := RegExMatch(macro, pattern, &cmd, start)) {
        if (cmd[3] = "间隔" || cmd[3] = "Interval") {
            duration := ""
            for index, part in StrSplit(cmd[4], "~")
                duration .= (index == 1 ? "" : "~") Compat13_BuiltinName(part)
            params := duration (cmd[5] == "" ? "" : "_" cmd[5])
        } else {
            params := cmd[4] (cmd[5] == "" ? "" : "_" Compat13_BuiltinName(cmd[5]))
        }
        result .= SubStr(macro, start, pos - start) cmd[1] cmd[2] cmd[3] "_" params
        start := pos + StrLen(cmd[0])
    }
    return result SubStr(macro, start)
}

Compat13_RewriteBuiltinData(data, rewriteMacro) {
    static names := ["PosVarX", "PosVarY", "EndPosVarX", "EndPosVarY", "DeltaX", "DeltaY",
        "StartPosX", "StartPosY", "EndPosX", "EndPosY", "PosX", "PosY", "Width", "Height",
        "Transparency", "RowVar", "ColVar", "RowEndVar", "ColEndVar", "TextRowVar",
        "InsertCount", "LoopCount", "MainIndex", "ArgsIndex", "ArgsName", "NameArr", "VariNameArr", "MinVariableArr",
        "MaxVariableArr"]
    static templates := ["Text", "Target", "StdIn", "FilePath", "Content", "ExtractStr",
        "SearchText", "SearchImagePath", "WinInfo", "SearchValue", "NewTitle", "Search", "Replace",
        "ExpressionArr", "Param1", "Param2", "ArgsName", "BindWindow", "FrontInfo", "Front", "FrontStr", "TargetTitle"]
    changed := Compat13_RewriteBranches(data, rewriteMacro)
    ; 文本处理的这些参数先按变量名查找，找不到才作为文字使用。
    if (data.HasOwnProp("ArgsType") && data.HasOwnProp("Type") && data.HasOwnProp("SaveType")
        && data.HasOwnProp("MatchType")) {
        changed := Compat13_RewriteBuiltinField(data, "Name", Compat13_BuiltinName) || changed
        if (data.Type == "文本替换") {
            for field in ["Search", "Replace"]
                changed := Compat13_RewriteBuiltinField(data, field, Compat13_BuiltinName) || changed
        }
    }
    if (data.HasOwnProp("CopyVariableArr") && data.HasOwnProp("OperaTypeArr")) {
        for index, value in data.CopyVariableArr {
            if (!data.OperaTypeArr.Has(index))
                continue
            op := CmdEnumOpera(data.OperaTypeArr[index])
            if (op == "赋值") {
                next := Compat13_RewriteBuiltinTemplate(value)
                if (next != value) {
                    data.CopyVariableArr[index] := next
                    changed := true
                }
                continue
            }
            if (op != "数值" && op != "系统" && op != "时间")
                continue
            next := Compat13_BuiltinName(value)
            if (next != value) {
                data.CopyVariableArr[index] := next
                changed := true
            }
            if (op == "系统" && IsTimeCategoryName(next)) {
                data.OperaTypeArr[index] := "时间"
                changed := true
            }
        }
    }
    if (data.HasOwnProp("CompareTypeArr") && data.HasOwnProp("VariableArr"))
        changed := Compat13_RewriteBuiltinField(data, "VariableArr", Compat13_BuiltinName) || changed
    for field in names
        changed := Compat13_RewriteBuiltinField(data, field, Compat13_BuiltinName) || changed
    for field in templates
        changed := Compat13_RewriteBuiltinField(data, field, Compat13_RewriteBuiltinTemplate) || changed
    ; 分辨率配置、组合搜索目标等嵌套对象同样按字段用途迁移。
    for _, value in data.OwnProps() {
        if (value is Array) {
            for item in value {
                if (IsObject(item) && !(item is Array))
                    changed := Compat13_RewriteBuiltinData(item, rewriteMacro) || changed
            }
        } else if (IsObject(value))
            changed := Compat13_RewriteBuiltinData(value, rewriteMacro) || changed
    }
    return changed
}

Compat13_RewriteBuiltinField(data, field, rewrite) {
    if (!IsObject(data) || !data.HasOwnProp(field))
        return false
    value := data.%field%
    if (value is Array)
        return Compat13_RewriteBuiltinArray(value, rewrite)
    if (Type(value) != "String")
        return false
    next := rewrite.Call(value)
    if (next == value)
        return false
    data.%field% := next
    return true
}

Compat13_RewriteBuiltinArray(values, rewrite) {
    changed := false
    for index, value in values {
        if (value is Array) {
            changed := Compat13_RewriteBuiltinArray(value, rewrite) || changed
        } else if (Type(value) == "String") {
            next := rewrite.Call(value)
            if (next != value) {
                values[index] := next
                changed := true
            }
        }
    }
    return changed
}

Compat13_UpgradeSettings(dir) {
    path := RmtPaths.Join(dir, "MainSettings.toml")
    if (!FileExist(path))
        return false
    root := Cfg_Load(path)
    before := JSON.stringify(root, 0)
    root := Compat13_Settings(root)
    if (JSON.stringify(root, 0) == before)
        return false
    Cfg_WriteRoot(root, path)
    return true
}
