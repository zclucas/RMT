#Requires AutoHotkey v2.0

IsVariableAssignmentArray(data, row) {
    if (!IsObject(data) || !data.HasOwnProp("OperaTypeArr") || !data.OperaTypeArr.Has(row))
        return false
    if (CmdEnumOpera(data.OperaTypeArr[row]) != "赋值")
        return false
    vt := (data.HasOwnProp("ValueTypeArr") && data.ValueTypeArr.Has(row)) ? data.ValueTypeArr[row] : ""
    if (vt == "arr")
        return true
    if (vt != "" || !data.HasOwnProp("CopyVariableArr") || !data.CopyVariableArr.Has(row))
        return false
    src := Trim(String(data.CopyVariableArr[row]))
    return StrLen(src) >= 2 && SubStr(src, 1, 1) = "[" && SubStr(src, -1) = "]" && FindMatchingArrayBracket(src, 0) == StrLen(src)
}

SetGlobalData(macroStr, visitMap) {
    if (macroStr == "")
        return
        
    VariableMap := MySoftData.GlobalVariMap
    cmdArr := SplitMacro(macroStr)
    
    loop cmdArr.Length {
        paramArr := StrSplit(cmdArr[A_Index], "_")
        cmdName := GetCmdStr(paramArr[1])
        
        if (visitMap.Has(cmdName))
            continue
            
        visitMap[cmdName] := true
        RegisterCommandSerial(cmdArr[A_Index])

        baseCmd := GetCommandKey(RTrim(cmdName, "0123456789"))
        
        if (baseCmd == "按键" || baseCmd == "手柄") {
            if (!MySoftData.HasJoyMacro) {
                if (baseCmd == "手柄") {
                    MySoftData.HasJoyMacro := true
                } else {
                    SplitSerialTextAndNumbers(cmdName, &tOnly, &nOnly)
                    keyName := ""
                    if (nOnly != "") {
                        try keyName := GetMacroCMDData(cmdName).KeyName
                    } else if (paramArr.Length >= 3) {
                        keyName := paramArr[2]
                    }
                    MySoftData.HasJoyMacro := InStr(keyName, "Joy")
                }
            }
            continue
        }
            
        ; 過濾掉系統未登錄的指令類型（如 RMT指令 等），避免 DataFileMap 查詢崩潰
        if (!MySoftData.DataFileMap.Has(baseCmd))
            continue

        Data := GetMacroCMDData(cmdName)

        ; 每個指令的變量提取 + 子宏遞歸 合併在同一個 switch 裡
        switch baseCmd {
            case "变量", "变量提取":
                if (baseCmd == "变量")
                    RegisterHandleVariableRows(Data)
                loop Data.ToggleArr.Length {
                    if (!Data.ToggleArr[A_Index])
                        continue
                    if (baseCmd == "变量" && IsVariableAssignmentArray(Data, A_Index))
                        MySoftData.GlobalArrMap[Data.VariableArr[A_Index]] := true
                    else
                        VariableMap[Data.VariableArr[A_Index]] := true
                }
            case "文本处理":
                if (Data.HasOwnProp("LegacyTextProcess")) {
                    legacy := Data.LegacyTextProcess
                    for row, enabled in legacy.ToggleArr {
                        if (enabled && legacy.VariableArr.Has(row))
                            VariableMap[legacy.VariableArr[row]] := true
                    }
                    continue
                }
                if (Data.SaveType == "变量")
                    VariableMap[Data.SaveName] := true
                if (Data.SaveType == "数组")
                    MySoftData.GlobalArrMap[Data.SaveName] := true
            case "按键检测", "手柄检测":
                VariableMap[Data.VarName] := true
            case "运算":
                loop Data.ToggleArr.Length {
                    if (Data.ToggleArr[A_Index])
                        VariableMap[Data.UpdateNameArr[A_Index]] := true
                }
            case "数组":
                RegisterArrayOutputName(Data)
                RegisterArrayOutputVariable(Data)
            case "输入":
                if (InputHasResult(Data.Type))
                    VariableMap[Data.SaveName] := true
            case "控件信息", "控件操作", "AI判断":
                RegisterCommandResultVars(Data)
                if (baseCmd == "AI判断" || WindowControl.UsesTimeout(Data.ActionType))
                    TimeoutPolicy.RegisterStatus(Data)
            case "YOLO":
                RegisterYoloVars(Data)
                SetGlobalData(Data.TrueMacro, visitMap)
                SetGlobalData(Data.FalseMacro, visitMap)
            case "翻译":
                RegisterTranslateVars(Data)
            case "进程管理":
                ProcessManage.RegisterOutputs(Data)
            case "窗口信息", "窗口操作", "窗口管理":
                WindowEnsureResults(Data)
                WindowRegisterResults(Data)
            case "浏览器":
                if (BrowserActions.Action(Data.ActionType) == "标签页信息")
                    for field, name in BrowserPageInfo.OutputVariables(Data)
                        if (name != "")
                            VariableMap[name] := true
                if (BrowserElementInfo.IsRead(BrowserActions.Action(Data.ActionType)))
                    for label, field in BrowserElementInfo.Outputs(BrowserActions.Action(Data.ActionType))
                        if (InputField(Data, field, "") != "")
                            VariableMap[Data.%field%] := true
                if (BrowserActions.UsesTimeout(BrowserActions.Action(Data.ActionType)))
                    TimeoutPolicy.RegisterStatus(Data)
                if (Data.SaveVar != "")
                    for suffix in ["", "_Success", "_Error", "_ElapsedMs"]
                        VariableMap[Data.SaveVar suffix] := true
            case "网络请求":
                HttpRequestRegisterResults(Data)
            case "等待":
                TimeoutPolicy.RegisterStatus(Data)
            case "文件读写", "Excel":
                SetFileIOGlobalData(Data)
            case "运行":
                mode := CmdEnumZh(Data.Mode, CmdEnumRunModeNames())
                count := mode == "等待+输入输出" ? 3 : mode == "等待+返回值" ? 1 : 0
                loop count {
                    if (Data.SaveNameArr.Has(A_Index) && Data.SaveNameArr[A_Index] != "")
                        VariableMap[Data.SaveNameArr[A_Index]] := true
                }
            case "提示":
                if (Data.Type == "倒计时" && CountDownShows(Data.CountDownMode) && Data.HasOwnProp("SubMacro"))
                    SetGlobalData(Data.SubMacro, visitMap)
            case "区块注释":
                SetGlobalData(Data.BodyMacro, visitMap)
            case "循环":
                SetGlobalData(Data.LoopBody, visitMap)
            case "如果":
                if (Data.HasProp("SaveToggle") && Data.SaveToggle)
                    VariableMap[Data.SaveName] := true
                SetGlobalData(Data.TrueMacro, visitMap)
                SetGlobalData(Data.FalseMacro, visitMap)
            case "如果Pro":
                for index, value in Data.MacroArr {
                    SetGlobalData(value, visitMap)
                }
                SetGlobalData(Data.DefaultMacro, visitMap)
            case "搜索", "搜索Pro", "搜索All", "搜索Combo":
                if (SearchModeValue(Data) != 0 && Data.AllSaveName != "")
                    MySoftData.GlobalArrMap[Data.AllSaveName] := true
                if (Data.ResultToggle)
                    VariableMap[Data.ResultSaveName] := true
                if (Data.CoordToogle) {
                    VariableMap[Data.CoordXName] := true
                    VariableMap[Data.CoordYName] := true
                }
                SetGlobalData(Data.TrueMacro, visitMap)
                SetGlobalData(Data.FalseMacro, visitMap)
        }
    }
}

; 只有明确读取句柄的变量行才加入窗口绑定候选，不按变量名猜测类型。
RegisterHandleVariableRows(data) {
    for i, enabled in data.ToggleArr {
        type := CmdEnumOpera(data.OperaTypeArr[i])
        source := data.CopyVariableArr[i]
        isHandle := type == "赋值"
            ? RegExMatch(source, "^\{([^{}\r\n]+)\}$", &reference) && GetBuiltinVarName(reference[1]) == "运行时鼠标句柄"
            : (type == "系统" || type == "数值") && GetBuiltinVarName(source) == "运行时鼠标句柄"
        if (enabled && data.VariableArr[i] != ""
            && isHandle)
            MySoftData.HandleVarMap[data.VariableArr[i]] := true
    }
}

GuiCoordinateCategory(field, includeBuiltin) {
    axis := SubStr(field, -1)
    return includeBuiltin ? StrLower(axis) : "custom" StrUpper(axis)
}

; 同名多种来源或用途未知时保留候选。customX/customY 等只提供自定义变量。
GuiVariableMatches(kind, categories) {
    if (kind == "")
        return true
    for category in categories {
        if (category == "all" || category == "custom" || category == kind)
            return true
        switch category {
            case "customX", "customY", "x", "y":
                if (kind == "number" || kind == StrLower(SubStr(category, -1)))
                    return true
            case "number", "customNumber":
                switch kind {
                    case "number", "count", "x", "y", "calendar", "hour", "minute", "second", "timestamp":
                        return true
                }
            case "count", "scalar", "state", "pid", "hour", "minute", "second", "timestamp":
                if (kind == "number")
                    return true
            case "text":
                if (kind == "clipboard" || kind == "dateText" || kind == "clockText")
                    return true
            case "customText", "clipboard":
                if (kind == "text" || kind == "clipboard")
                    return true
        }
    }
    return false
}

; 无类别时只列自定义变量，供保存结果等字段使用。
GetGuiVarArr(categories*) {
    reserved := Map()
    for _, keys in GetBuiltinVarGroups() {
        for key in keys {
            reserved[key] := true
            reserved[GetLang(key)] := true
        }
    }
    for old in LegacyRuntimeVarNames() {
        reserved[old] := true
        reserved[GetLang(old)] := true
    }

    items := []
    seen := Map()
    sources := [MySoftData.GlobalVariMap]
    for category in categories {
        if (category == "timeVars") {
            if (MySoftData.HasOwnProp("TimeVarMap"))
                sources.Push(MySoftData.TimeVarMap)
            break
        }
    }
    for source in sources {
        for name in source {
            if (CustomVariableNameError(name) == "" && !reserved.Has(name) && !seen.Has(name) && !MySoftData.GlobalArrMap.Has(name)) {
                seen[name] := true
                if (!categories.Length || GuiVariableMatches(GetCustomVariableKind(name), categories))
                    items.Push(name)
            }
        }
    }

    for category in categories {
        switch category {
            case "all": names := GetSpecialVarArr()
            case "text": names := GetBuiltinVarNames("clipboard", "dateText", "clockText")
            case "number": names := GetBuiltinVarNames("count", "x", "y", "calendar", "hour", "minute", "second", "timestamp")
            case "timeVars", "custom", "customNumber", "scalar", "state", "pid", "tabId", "customX", "customY", "customText": continue
            default: names := GetBuiltinVarNames(category)
        }
        for name in names {
            if (!seen.Has(name)) {
                seen[name] := true
                items.Push(name)
            }
        }
    }
    return items
}

; 数值输入框回显旧变量名，不依赖当前下拉候选。
VariableNumberText(value) {
    if (value == "" || IsNumber(value))
        return value
    if (SubStr(value, 1, 1) == "{")
        return TranslateBuiltinVarReferences(value, true)
    return "{" GetBuiltinVarName(value, true) "}"
}

; 只翻译完整的内置变量引用，不根据候选列表猜测普通文字的含义。
VariableInputText(value, toDisplay := false) {
    if (!IsVariableReference(value, &name))
        return value
    return "{" (toDisplay ? GetBuiltinVarName(name, true) : name) "}"
}

StoreVariableInput(data, field, value) {
    value := VariableInputText(value)
    if (!UsesExplicitVarRefs(data, field) && (!data.HasOwnProp(field) || StrCompare(String(data.%field%), String(value)) != 0)) {
        fields := data.HasOwnProp("ExplicitVarRefs") ? data.ExplicitVarRefs : ""
        data.ExplicitVarRefs := fields == "" ? field : fields "|" field
    }
    data.%field% := value
}

; 数值字段支持旧配置的裸变量名，回显时使用带括号的下拉项。
VariableInputItems(categories*) {
    items := GetGuiVarReferences(categories*)
    items.AcceptBareName := true
    return items
}

BuiltinInputItems(names) {
    items := []
    items.AcceptBareName := true
    for name in names
        items.Push("{" name "}")
    return items
}

; 文本构造既支持插入名称，也支持插入引用，手填名称和下拉选择只包一层。
VariableSelectionName(value) {
    return RegExMatch(value, "^\{([^{}\r\n]+)\}$", &ref) ? ref[1] : value
}

GetGuiVarReferences(categories*) {
    items := []
    for name in GetGuiVarArr(categories*)
        items.Push("{" name "}")
    return items
}

; 控件和网页元素按当前值类型筛选，普通变量间按比较符筛选。
GuiWaitValueReferences(current, kind, operator := "") {
    if (!current) {
        if (operator == "" || operator == "等于" || operator == "不等于")
            return GetGuiVarReferences()
        return GetGuiVarReferences(WindowControl.WaitOperandKind(operator, "", "") == "number" ? "customNumber" : "customText")
    }
    switch kind {
        case "state": return GetGuiVarReferences("state")
        case "ratio", "index", "number": return GetGuiVarReferences("scalar")
        case "text": return GetGuiVarReferences("customText")
        default: return GetGuiVarReferences()
    }
}

GetCompareGuiVarArr(operator) {
    if (IsNumber(operator))
        operator := CmdEnumCompare(operator)
    switch GetLangKey(operator) {
        case "大于", "大于等于", "小于", "小于等于":
            return GetGuiVarReferences("number")
        case "字符包含", "包含", "不包含", "开头是", "结尾是", "正则匹配":
            return GetGuiVarReferences("text")
        default:
            return GetGuiVarReferences("all")
    }
}

CheckVarNameIfValid(Name) {
    Name := Trim(Name)
    if ((error := CustomVariableNameError(Name)) != "") {
        RmtDialog.Info(GetLang(error))
        return false
    }

    if (InStr(Name, "_")) {
        RmtDialog.Info(Format(GetLang("结果变量名不规范：变量名不能包含下划线")))
        return false
    }
    return true
}

GetVarName(Name) {
    ; 保存目标不能因系统变量显示名转换而绕过名称校验。
    return InStr(Name, "❖") ? Name : GetLangKey(Name)
}

; 只根据写入来源推断下拉候选，不限制手动输入或运行时取值。
GetBuiltinVariableKind(value) {
    name := GetBuiltinVarName(Trim(value, "{}"))
    for category, names in GetBuiltinVarGroups() {
        for key in names {
            if (key == name)
                return category
        }
    }
    return ""
}

VariableKindIcon(kind) {
    switch kind {
        case "count": return Chr(0xE8EE)
        case "handle": return Chr(0xE737)
        case "color": return Chr(0xE790)
        case "x", "y": return Chr(0xE962)
        case "clipboard": return Chr(0xE77F)
        case "calendar", "dateText": return Chr(0xE787)
        case "timestamp", "hour", "minute", "second", "clockText": return Chr(0xE823)
        case "number", "pid": return Chr(0xE8EF)
        case "text", "element", "tabId": return Chr(0xE8D2)
        case "state": return Chr(0xE73E)
    }
    return ""
}

GetBuiltinVariableIcon(value) => VariableKindIcon(GetBuiltinVariableKind(value))

VariableValueKind(value) {
    if (RegExMatch(value, "^\{([^{}\r\n]+)\}$", &reference))
        return GetBuiltinVariableKind(reference[1])
    if (InStr(value, "{") || InStr(value, "}"))
        return ""
    if (RegExMatch(value, "i)^(?:#|0x)?[0-9a-f]{6}$") && !RegExMatch(value, "^[0-9]+$"))
        return "color"
    if (RegExMatch(value, "^(?:[01]?[0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9])?$"))
        return "clockText"
    return IsNumber(value) ? "number" : "text"
}

VariableKindOutput(outputs, name, kind := "") {
    name := Trim(String(name))
    if (name != "" && CustomVariableNameError(name) == "")
        outputs[name] := outputs.Has(name) && outputs[name] != kind ? "" : kind
}

RegisterVariableIconTypes(cmd, data) {
    if (!data.HasOwnProp("SerialStr") || data.SerialStr == "")
        return
    BrowserElementInfo.RegisterReferenceSource(cmd, data)
    if (!MySoftData.HasOwnProp("VariableKindSources"))
        MySoftData.VariableKindSources := Map()
    outputs := Map()
    switch cmd {
        case "搜索", "搜索Pro", "搜索All", "搜索Combo":
            if (SearchModeValue(data) != 0 && data.AllSaveName != "")
                MySoftData.GlobalArrMap[data.AllSaveName] := true
            if (data.ResultToggle) {
                yes := VariableValueKind(data.TrueValue), no := VariableValueKind(data.FalseValue)
                VariableKindOutput(outputs, data.ResultSaveName, yes == no ? yes : "")
            }
            if (data.CoordToogle) {
                VariableKindOutput(outputs, data.CoordXName, "x")
                VariableKindOutput(outputs, data.CoordYName, "y")
            }
        case "变量", "变量提取", "运算":
            for i, enabled in data.ToggleArr {
                if (!enabled)
                    continue
                kind := ""
                name := cmd == "运算" ? data.UpdateNameArr[i] : data.VariableArr[i]
                if (cmd == "运算")
                    kind := "number"
                else if (cmd == "变量") {
                    type := CmdEnumOpera(data.OperaTypeArr[i])
                    if (type == "随机数值" || type == "数值")
                        kind := "number"
                    else if (type == "赋值") {
                        if (IsVariableAssignmentArray(data, i))
                            continue
                        kind := VariableValueKind(data.CopyVariableArr[i])
                    }
                    else if (type == "字符")
                        kind := "text"
                    else if (type == "系统" || type == "时间")
                        kind := GetBuiltinVariableKind(data.CopyVariableArr[i])
                }
                VariableKindOutput(outputs, name, kind)
            }
        case "文本处理":
            if (data.HasOwnProp("LegacyTextProcess")) {
                legacy := data.LegacyTextProcess
                for row, enabled in legacy.ToggleArr {
                    if (enabled && legacy.VariableArr.Has(row))
                        VariableKindOutput(outputs, legacy.VariableArr[row])
                }
            } else if (TextOpsResultType(data.Type, data.ArgsType) == "变量") {
                kind := data.Type == "文本统计" ? "number" : "text"
                if (data.Type == "时间戳处理") {
                    switch data.ArgsType {
                        case "提取时间量": kind := "number"
                        case "时刻": kind := "clockText"
                        case "日期": kind := "dateText"
                    }
                }
                VariableKindOutput(outputs, data.SaveName, kind)
            }
        case "运行":
            mode := CmdEnumZh(data.Mode, CmdEnumRunModeNames())
            count := mode == "等待+输入输出" ? 3 : mode == "等待+返回值" ? 1 : 0
            loop count {
                if (data.SaveNameArr.Has(A_Index))
                    VariableKindOutput(outputs, data.SaveNameArr[A_Index], A_Index == 1 ? "number" : "text")
            }
        case "YOLO":
            if (data.MatchMode == "匹配一个" && data.Source != "图片文件") {
                VariableKindOutput(outputs, data.CoordXName, "x")
                VariableKindOutput(outputs, data.CoordYName, "y")
            }
            if (data.MatchMode == "匹配所有" && data.AllSaveName != "" && data.Source != "图片文件")
                MySoftData.GlobalArrMap[data.AllSaveName] := true
            for field in Yolo.OutputFields(CommandYoloTask(data)) {
                switch field {
                    case "CountVar": kind := "count"
                    case "ClassVar", "ErrorVar", "ResultVar": kind := "text"
                    default: kind := "number"
                }
                VariableKindOutput(outputs, data.%field%, kind)
            }
        case "进程管理":
            for field in ProcessManage.OutputFields(data.Action) {
                switch field {
                    case "NameVar", "PathVar", "StatusVar", "StartTimeVar": kind := "text"
                    case "ExistVar", "ResultVar": kind := "state"
                    case "PidVar": kind := "pid"
                    case "CountVar": kind := "count"
                    default: kind := "number"
                }
                if (data.HasOwnProp(field))
                    VariableKindOutput(outputs, data.%field%, kind)
            }
        case "窗口信息", "窗口操作", "窗口管理":
            for i, label in WindowInfoFields(data.ActionType) {
                field := "ResultVar" i
                if (data.HasOwnProp(field) && data.ActionType != "匹配窗口列表") {
                    kind := label == "句柄" ? "handle" : label == "进程ID" ? "pid" : InStr(label, "坐标") ? StrLower(SubStr(label, -1))
                        : data.ActionType == "窗口状态" && label != "可见度" ? "state"
                        : (label == "标题" || label == "类名" || label == "进程名" || label == "程序路径") ? "text" : "number"
                    VariableKindOutput(outputs, data.%field%, kind)
                }
            }
        case "浏览器":
            if (BrowserActions.Action(data.ActionType) == "标签页信息") {
                for field, name in BrowserPageInfo.OutputVariables(data)
                    VariableKindOutput(outputs, name, field == "标签页ID" ? "tabId" : "text")
            } else if (BrowserElementInfo.IsRead(BrowserActions.Action(data.ActionType))) {
                for label, field in BrowserElementInfo.Outputs(BrowserActions.Action(data.ActionType)) {
                    if (InStr(label, "坐标"))
                        kind := StrLower(SubStr(label, -1))
                    else if (field == "ElementRefVar")
                        kind := "element"
                    else if (field == "ElementTabIdVar")
                        kind := "tabId"
                    else if (field == "ElementExistsVar")
                        kind := "state"
                    else if (field == "ElementStateVar" || field == "ElementHtmlVar")
                        kind := "text"
                    else
                        kind := field == "ElementValueVar" ? "" : "number"
                    VariableKindOutput(outputs, InputField(data, field, ""), kind)
                }
            } else if (data.HasOwnProp("SaveVar") && data.SaveVar != "") {
                VariableKindOutput(outputs, data.SaveVar)
                VariableKindOutput(outputs, data.SaveVar "_Success", "state")
                VariableKindOutput(outputs, data.SaveVar "_Error", "text")
                VariableKindOutput(outputs, data.SaveVar "_ElapsedMs", "number")
            }
        default:
            ; 其他写入入口先登记为未知，避免同名变量保留另一条指令的类型。
            rules := MySoftData.HasProp("DataClassMap") && MySoftData.DataClassMap.Has(cmd)
                ? CommandDefaultRules(cmd, data, CommandDefaultValues(cmd, data)) : Map()
            for field in ["SaveName", "SaveVar", "VarName", "ResultSaveName", "ResultVar", "ErrorVar", "ControlVar", "StatusVar", "ResponseVar",
                "ClassVar", "HwndVar", "StateVar", "ValueVar", "XVar", "YVar", "WindowXVar", "WindowYVar", "WidthVar", "HeightVar"] {
                if (!data.HasOwnProp(field) || !rules.Get(field, true))
                    continue
                kind := ""
                if (cmd == "控件信息") {
                    if (field == "HwndVar")
                        kind := "handle"
                    else if (field == "XVar" || field == "YVar" || field == "WindowXVar" || field == "WindowYVar")
                        kind := StrLower(SubStr(field, -4, 1))
                    else if (field == "WidthVar" || field == "HeightVar")
                        kind := "number"
                    else if (field == "StateVar" || field == "ClassVar" || field == "ErrorVar")
                        kind := "text"
                } else if (cmd == "网络请求")
                    kind := field == "StatusVar" ? "number" : "text"
                else if (cmd == "输入") {
                    if (data.Type == "状态")
                        kind := "state"
                    else if (data.Type == "选择文件" || data.Type == "选择目录")
                        kind := "text"
                } else if (cmd == "翻译" || cmd == "抓图" || field == "ErrorVar")
                    kind := "text"
                else if (cmd == "按键检测" || cmd == "手柄检测")
                    kind := "state"
                VariableKindOutput(outputs, data.%field%, kind)
            }
    }
    if (data.HasOwnProp("TimeoutStatusVar") && !(cmd == "等待" && data.WaitType == "等待时间"))
        VariableKindOutput(outputs, data.TimeoutStatusVar, "state")
    MySoftData.VariableKindSources[data.SerialStr] := outputs
    MySoftData.VariableKindsDirty := true
}

GetVariableDropdownIcon(value) {
    name := Trim(value, "{}")
    kind := GetBuiltinVariableKind(name)
    return VariableKindIcon(kind != "" ? kind : GetCustomVariableKind(name))
}

GetCustomVariableKind(name) {
    if (MySoftData.HasOwnProp("VariableKindSources")) {
        if (!MySoftData.HasOwnProp("VariableKindsDirty") || MySoftData.VariableKindsDirty) {
            kinds := Map()
            for _, outputs in MySoftData.VariableKindSources {
                for key, kind in outputs
                    kinds[key] := kinds.Has(key) && kinds[key] != kind ? "" : kind
            }
            MySoftData.VariableKinds := kinds
            MySoftData.VariableKindsDirty := false
        }
        if (MySoftData.VariableKinds.Has(name))
            return MySoftData.VariableKinds[name]
    }
    if (MySoftData.HasOwnProp("HandleVarMap") && MySoftData.HandleVarMap.Has(name))
        return "handle"
    if (MySoftData.HasOwnProp("TimeVarMap") && MySoftData.TimeVarMap.Has(name))
        return "timestamp"
    return ""
}
