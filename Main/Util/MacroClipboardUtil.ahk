#Requires AutoHotkey v2.0

; ============================================================================
; MacroClipboardUtil.ahk - 宏复制/粘贴功能工具库
; 
; 功能：
;   1. 复制宏指令集（含完整外部配置）到剪贴板（JSON格式）
;   2. 从剪贴板粘贴宏指令集（自动处理序列码冲突和嵌套引用）
;   3. 支持递归依赖收集（最多10层深度）
;   4. 支持跨设备迁移（自动重命名冲突配置）
;
; 依赖：
;   - JsonUtil.ahk (JSON.parse / JSON.stringify)
;   - 全局变量: MySoftData, SettingSection
; ============================================================================


; ============================================================================
; 基础设施层 - 对象类型兼容性处理
; ============================================================================

; 通用对象属性访问器（兼容 Object 和 Map）
; 用法:
;   读取: ObjAccess(obj, ["key1", "key2"])     → 返回值或 ""
;   写入: ObjAccess(obj, ["key"], value)         → 返回 true/false
;   数组: ObjAccess(obj, ["arrKey"], val, index)  → 设置数组元素
ObjAccess(obj, keys, value?, index?) {
    for key in keys {
        try {
            if (Type(obj) == "Map") {
                if (IsSet(value)) {
                    if (IsSet(index)) {
                        arr := obj[key]
                        if (IsObject(arr)) {
                            arr[index] := value
                            return true
                        }
                    } else {
                        obj[key] := value
                        return true
                    }
                } else {
                    if (obj.Has(key))
                        return obj[key]
                }
            } else {
                if (IsSet(value)) {
                    if (IsSet(index)) {
                        arr := obj.%key%
                        if (IsObject(arr)) {
                            arr[index] := value
                            return true
                        }
                    } else {
                        obj.%key% := value
                        return true
                    }
                } else {
                    if (obj.HasOwnProp(key))
                        return obj.%key%
                }
            }
        } catch as e {
            try RMTLogDiag("剪贴板", "反射读取属性失败: " e.Message)
        }
    }
    return IsSet(value) ? false : ""
}

; 获取对象的属性数量（兼容 Object 和 Map）
GetObjectCount(obj) {
    if (!IsObject(obj))
        return 0
    try {
        return (Type(obj) == "Map") ? obj.Count : ObjCountOwnProps(obj)
    } catch as e {
        try RMTLogDiag("剪贴板", "统计对象属性数失败: " e.Message)
        return 0
    }
}

ObjCountOwnProps(obj) {
    count := 0
    for prop in obj.OwnProps()
        count++
    return count
}

; 创建对象枚举器（兼容 Object 和 Map 的 for 循环）
EnumerateObject(obj) {
    keysArr := []
    if (Type(obj) == "Map") {
        for key, value in obj
            keysArr.Push(Map("key", key, "value", value))
    } else {
        try {
            for propName in obj.OwnProps()
                keysArr.Push(Map("key", propName, "value", obj.%propName%))
        } catch as e {
            try RMTLogDiag("剪贴板", "枚举对象属性失败: " e.Message)
        }
    }
    return { Keys: keysArr, Index: 0 }
}


; ============================================================================
; 序列码解析层 - 从指令字符串中提取/验证序列码
; ============================================================================

; 查找序列码所属的指令类型（用于纯序列码格式，如"输出1"）
; 优先按序列码前缀推断类型（避免某配置文件被误写入异种序列码时误判，如 SearchProFile 里残留移动Pro）
FindSerialType(serialStr) {
    inferredType := InferSerialTypeByPrefix(serialStr)
    if (inferredType != "" && MySoftData.DataFileMap.Has(inferredType)) {
        try {
            if (ReadCommandConfig(MySoftData.DataFileMap[inferredType], serialStr, inferredType) != "")
                return inferredType
        } catch as e {
        }
    }
    for cmdType, DataFile in MySoftData.DataFileMap {
        try {
            existingData := CfgRead(DataFile, SettingSection, serialStr, "")
            if (existingData != "")
                return cmdType
        } catch as e {
        }
    }
    return inferredType != "" ? inferredType : ""
}

; 按序列码前缀推断指令类型；同前缀时取最长匹配（搜索Pro 优先于 搜索）
InferSerialTypeByPrefix(serialStr) {
    if (serialStr == "")
        return ""
    bestType := ""
    bestLen := 0
    for cmdType, _ in MySoftData.DataFileMap {
        typeLen := StrLen(cmdType)
        if (typeLen <= bestLen || typeLen >= StrLen(serialStr))
            continue
        if (SubStr(serialStr, 1, typeLen) != cmdType)
            continue
        afterType := SubStr(serialStr, typeLen + 1)
        numPart := RegExReplace(afterType, "\D.*$", "")
        if (numPart != "" && IsNumber(numPart)) {
            bestType := cmdType
            bestLen := typeLen
        }
    }
    return bestType
}

; 从指令字符串中提取序列码（支持多种格式）
; 格式规范: [类型][数字]_备注  例: 搜索Pro1353532_0 /
; 其中 [类型][数字] 组成完整的唯一序列码，_ 后面全是备注
ExtractSerialFromCmd(cmdStr) {
    if (cmdStr == "")
        return ""

    cleanCmd := NormalizeClipboardCommandName(GetCmdStr(cmdStr))
    if (RegExMatch(cleanCmd, "i)^(宏操作\d+|Ctrl\d+)(?=$|[_| \t])", &m))
        return MacroOperationSerial(m[1])

    ; 类型后直接接下划线的是内联参数，不能把同名的默认配置当成指令依赖。
    if RegExMatch(cleanCmd, "^[^_\d|]+_")
        return ""

    ; 策略1: 尝试匹配已知的类型前缀（格式: [类型][数字]_备注）
    for cmdType, DataFile in MySoftData.DataFileMap {
        if (SubStr(cleanCmd, 1, StrLen(cmdType)) == cmdType) {
            afterType := SubStr(cleanCmd, StrLen(cmdType) + 1)

            if (afterType == "")
                continue

            ; 从备注部分分离出纯序列码：找到第一个 _ 截断
            underscorePos := InStr(afterType, "_")
            if (underscorePos > 0) {
                pureSerial := SubStr(afterType, 1, underscorePos - 1)
                fullSerial := cmdType . pureSerial
                if (ReadCommandConfig(DataFile, fullSerial, cmdType) != "")
                    return fullSerial
            }

            ; 如果没有 _ ，整个 afterType 就是序列码
            fullSerial := cmdType . afterType
            if (ReadCommandConfig(DataFile, fullSerial, cmdType) != "")
                return fullSerial
        }
    }

    ; 策略2: 整体作为序列码在配置文件中查找
    if (FindSerialType(cleanCmd) != "")
        return cleanCmd

    ; 策略3: 尝试去掉尾部备注（兼容旧格式）
    trimmedSerial := RegExReplace(cleanCmd, "_(?=[^a-zA-Z0-9]).*$", "")
    if (trimmedSerial != "" && trimmedSerial != cleanCmd && FindSerialType(trimmedSerial) != "")
        return trimmedSerial

    return ""
}

NormalizeClipboardCommandName(cmd) {
    return GetLangCmd(cmd, 2)
}

; 在已知类型的配置文件中查找或验证序列码
FindOrValidateSerial(serialPart, cmdType) {
    if (serialPart == "")
        return ""

    DataFile := MySoftData.DataFileMap[cmdType]
    if (DataFile == "")
        return ""

    try {
        if (CfgRead(DataFile, SettingSection, serialPart, "") != "")
            return serialPart

        loop StrLen(serialPart) {
            testPart := SubStr(serialPart, 1, StrLen(serialPart) - A_Index)
            if (testPart == "")
                break
            if (CfgRead(DataFile, SettingSection, cmdType . testPart, "") != "")
                return cmdType . testPart
        }
    } catch as e {
        try RMTLogDiag("剪贴板", "解析指令序列码失败: " e.Message)
    }

    return ""
}


; ============================================================================
; 配置收集层 - 递归收集指令的所有依赖配置
; ============================================================================

; 收集单个指令字符串对应的配置（返回是否成功收集）
CollectConfigForCmd(cmdStr, cmdConfigMap) {
    cleanCmd := GetCmdStr(cmdStr)

    if (cleanCmd == "")
        return false

    serialStr := ExtractSerialFromCmd(cleanCmd)

    if (serialStr == "")
        return false

    if (cmdConfigMap.Has(serialStr))
        return true

    if (RegExMatch(serialStr, "^宏操作(\d+)$", &m)) {
        path := MySoftData.DataFileMap["宏操作"]
        raw := CfgRead(path, SettingSection, serialStr, "")
        if (raw == "")
            raw := CfgRead(path, SettingSection, "Ctrl" m[1], "")
        data := TryParseCommandData(raw)
        if (!IsObject(data))
            return false
        data.SerialStr := serialStr
        NormalizeCommandData("宏操作", data)
        cmdConfigMap[serialStr] := Map("类型", "宏操作", "配置", SerializeCommandData(data, "宏操作"))
        return true
    }

    cmdType := FindSerialType(serialStr)
    if (cmdType == "") {
        paramArr := StrSplit(cleanCmd, "_")
        if (paramArr.Length >= 2 && MySoftData.DataFileMap.Has(paramArr[1])) {
            cmdType := paramArr[1]
        } else {
            return false
        }
    }

    try {
        Data := GetMacroCMDData(serialStr)
        if (IsObject(Data)) {
            configJson := SerializeCommandData(Data, cmdType)
            cmdConfigMap.Set(serialStr, Map("类型", cmdType, "配置", configJson))
            return true
        }
    } catch as e {
    }

    return false
}

; 从配置对象中查找所有依赖的序列码引用
; 含：分支宏字段、图形开始节点 NodeArr/EmptyNode、图形节点 NextNodeArr/CurCMD（嵌套如果等）
FindDependentSerials(dataObj) {
    depSerials := []

    if (!IsObject(dataObj))
        return depSerials

    fieldsToCheck := ["MacroArr", "TrueMacroArr", "FalseMacroArr",
                       "StartMacroArr", "EndMacroArr",
                       "DefaultMacro", "SubMacro", "LoopBody", "BodyMacro",
                       "TrueMacro", "FalseMacro",
                       "NodeArr", "EmptyNode", "NextNodeArr", "CurCMD"]

    PushDep(serial) {
        if (serial != "")
            depSerials.Push(serial)
    }

    for fieldName in fieldsToCheck {
        try {
            if (!ObjAccess(dataObj, [fieldName]))
                continue
            fieldValue := ObjAccess(dataObj, [fieldName])
            if (fieldValue == "")
                continue

            if (IsObject(fieldValue)) {
                for item in fieldValue {
                    for cmd in SplitMacro(item)
                        PushDep(ExtractSerialFromCmd(cmd))
                }
            } else if (fieldName == "CurCMD") {
                PushDep(ExtractSerialFromCmd(fieldValue))
            } else {
                cmdList := SplitMacro(fieldValue)
                for cmdStr in cmdList
                    PushDep(ExtractSerialFromCmd(cmdStr))
            }
        } catch as e {
            continue
        }
    }

    return depSerials
}


; ============================================================================
; 序列码生成层 - 批量生成无冲突的唯一序列码
; ============================================================================

; 批量生成唯一的序列码（避免与现有配置及同批次内其他配置冲突）
; 优先走 AllocateCommandSerial 自增，与新建「移动Pro」等指令一致；禁止同秒时间戳撞号
GenerateUniqueSerialBatch(baseSerial, usedSerials) {
    if (!IsObject(usedSerials))
        usedSerials := Map()

    if (baseSerial == "")
        return MakeUniqueSerialCandidate("Item", usedSerials)

    textOnly := ""
    numbersOnly := ""
    loop parse baseSerial {
        ch := A_LoopField
        if (IsInteger(ch))
            numbersOnly .= ch
        else
            textOnly .= ch
    }
    if (textOnly == "")
        textOnly := "Item"
    textOnly := GetCommandKey(textOnly)

    ; 已知指令类型：直接用全局序号自增（移动Pro74/83/93 粘贴时各拿新号）
    if (MySoftData.DataFileMap.Has(textOnly)) {
        loop 1000 {
            candidate := AllocateCommandSerial(textOnly)
            if (!usedSerials.Has(candidate))
                return candidate
        }
    }

    if (numbersOnly == "" || !IsNumber(numbersOnly))
        numbersOnly := "1"

    ; 若 SerialMap 已有该类型，从当前 CurNum 起跳，减少无效探测
    if (IsSet(SerialMap) && SerialMap.Has(textOnly) && SerialMap[textOnly].CurNum > Integer(numbersOnly))
        numbersOnly := String(SerialMap[textOnly].CurNum)

    loop 10000 {
        candidate := textOnly numbersOnly
        if (!usedSerials.Has(candidate) && !SerialExistsInDataFile(textOnly, candidate)) {
            try RegisterCommandSerials([candidate])
            return candidate
        }
        numbersOnly := String(Integer(numbersOnly) + 1)
    }

    return MakeUniqueSerialCandidate(textOnly, usedSerials)
}

; 判断序列码是否已在对应配置文件中占用
SerialExistsInDataFile(cmdType, serialStr) {
    try {
        if (!MySoftData.DataFileMap.Has(cmdType))
            return false
        DataFile := MySoftData.DataFileMap[cmdType]
        if (DataFile == "" || !FileExist(DataFile))
            return false
        return CfgRead(DataFile, SettingSection, serialStr, "") != ""
    } catch as e {
        try RMTLogDiag("剪贴板", "检查序列码占用失败: " e.Message)
        return false
    }
}

; 兜底：时间戳+随机，并避开 usedSerials
MakeUniqueSerialCandidate(textOnly, usedSerials) {
    loop 1000 {
        candidate := textOnly FormatTime(, "yyyyMMddHHmmss") Random(100, 999)
        if (!usedSerials.Has(candidate) && !SerialExistsInDataFile(textOnly, candidate))
            return candidate
        Sleep(1)
    }
    return textOnly FormatTime(, "yyyyMMddHHmmss") Random(1000, 9999) A_TickCount
}


; ============================================================================
; 引用更新层 - 替换配置中的旧序列码引用
; ============================================================================

; 递归更新配置对象内部的所有序列码引用
UpdateConfigInternalRefs(dataObj, replaceMap) {
    if (!IsObject(dataObj) || !IsObject(replaceMap) || replaceMap.Count == 0)
        return

    fieldsToUpdate := ["MacroArr", "TrueMacroArr", "FalseMacroArr",
                       "StartMacroArr", "EndMacroArr",
                       "DefaultMacro", "SubMacro", "LoopBody", "BodyMacro",
                       "TrueMacro", "FalseMacro",
                       "NodeArr", "EmptyNode", "NextNodeArr", "CurCMD"]

    for fieldName in fieldsToUpdate {
        try {
            if (!ObjAccess(dataObj, [fieldName]))
                continue

            fieldValue := ObjAccess(dataObj, [fieldName])
            if (fieldValue == "")
                continue

            if (IsObject(fieldValue)) {
                for index, item in fieldValue
                    ObjAccess(dataObj, [fieldName], RemapCommandSerials(item, replaceMap), index)
            } else {
                ObjAccess(dataObj, [fieldName], RemapCommandSerials(fieldValue, replaceMap))
            }
        } catch as e {
            continue
        }
    }
}

MacroOperationSerial(serial) => RegExMatch(serial, "i)^(?:宏操作|Ctrl)(\d+)$", &m) ? "宏操作" m[1] : ""

; 每条指令只用原序列号查映射一次，避免 A→B、B→C 时把原 A 改成 C。
RemapCommandSerials(cmdList, replaceMap) {
    if (replaceMap.Count == 0 || Type(cmdList) != "String")
        return cmdList
    static pattern := "(^|[,，\r\n⫶])([ \t]*(?:🚫|▶|⭐)*)([^_,，\r\n⫶|]+)"
    result := ""
    start := 1
    while (pos := RegExMatch(cmdList, pattern, &m, start)) {
        serial := RTrim(m[3], " `t")
        replacement := replaceMap.Get(serial, "")
        if (replacement == "")
            replacement := replaceMap.Get(NormalizeClipboardCommandName(serial), "")
        if (replacement == "")
            replacement := replaceMap.Get(MacroOperationSerial(serial), serial)
        result .= SubStr(cmdList, start, pos - start) m[1] m[2] replacement SubStr(m[3], StrLen(serial) + 1)
        start := pos + StrLen(m[0])
    }
    return result SubStr(cmdList, start)
}


; ============================================================================
; 主功能层 - 复制/粘贴入口函数
; ============================================================================

MacroClipboardSource() {
    static session := DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount, profiles := Map()
    profile := MySoftData.CurSettingName
    if (!profiles.Has(profile))
        profiles[profile] := session "-" (profiles.Count + 1)
    return profiles[profile]
}

; 复制宏指令集（完整复制所有指令及外部配置，用于跨设备迁移）
OnItemCopyMacroBtnClick(tableItem, CopyIndex, *) {
    try RmtDialog._Trace("Copy click idx=" CopyIndex)
    try {
        OnItemCopyMacroBtnClick_Impl(tableItem, CopyIndex)
    } catch as e {
        RmtDialog._Log("Copy", e)
        RmtDialog.Info(GetLang("复制到剪贴板失败，请重试"), GetLang("提示"))
    }
}

BuildMacroExportConfigMap(macroText) {
    cmdConfigMap := Map()
    cmdArr := SplitMacro(macroText)

    ; 第1轮：收集直接引用的配置
    for cmdStr in cmdArr {
        CollectConfigForCmd(cmdStr, cmdConfigMap)
    }

    ; 第2-N轮：递归收集嵌套/依赖的配置（最多10层深度）
    maxDepth := 10
    loop maxDepth {
        newConfigsAdded := false

        for serialStr, configInfo in cmdConfigMap {
            try {
                innerJson := ""
                if (IsObject(configInfo)) {
                    innerJson := ObjAccess(configInfo, ["配置", "Config", "config"])
                }

                if (innerJson != "") {
                    innerData := JSON.parse(innerJson, , false)

                    if (IsObject(innerData)) {
                        depSerials := FindDependentSerials(innerData)

                        for depSerial in depSerials {
                            if (!cmdConfigMap.Has(depSerial)) {
                                if (CollectConfigForCmd(depSerial, cmdConfigMap))
                                    newConfigsAdded := true
                            }
                        }
                    }
                }
            } catch as e {
                continue
            }
        }

        if (!newConfigsAdded)
            break
    }

    return cmdConfigMap
}

OnItemCopyMacroBtnClick_Impl(tableItem, CopyIndex) {
    item := tableItem.Items[CopyIndex]
    macroText := item.Macro
    try RmtDialog._Trace("Copy impl idx=" CopyIndex " macroLen=" StrLen(macroText))
    if (macroText == "") {
        RmtDialog.Info(GetLang("当前宏没有指令内容，无法复制"), GetLang("提示"))
        return
    }

    exportTime := FormatTime(, "yyyy-MM-dd HH:mm:ss")
    remarkText := Trim(item.Remark)
    exportRemark := remarkText != "" ? remarkText " " exportTime : exportTime

    exportData := Map()
    exportData["版本"] := "RMTv" RMT_VERSION
    exportData["备注"] := exportRemark
    exportData["来源会话"] := MacroClipboardSource()
    exportData["指令列表"] := macroText
    exportData["执行前"] := item.PreMacro
    exportData["执行后"] := item.PostMacro
    exportData["终止时"] := item.StopMacro
    exportData["提示音规则"] := item.TipSoundRules
    exportData["指令配置"] := BuildMacroExportConfigMap(macroText "," item.PreMacro "," item.PostMacro "," item.StopMacro)
    
    try {
        jsonString := JSON.stringify(exportData, , "  ")
    } catch as e {
        jsonString := Format(
            "[RMT指令集]`n"
            "版本: RMTv" RMT_VERSION "`n"
            "备注: {}`n"
            "指令列表: {}",
            exportRemark,
            macroText
        )
    }

    ok := false
    try {
        A_Clipboard := jsonString
        ok := (A_Clipboard == jsonString)
    }
    if (ok) {
        Toast.Success(GetLang("已复制宏"))
    } else {
        RmtDialog.Info(GetLang("复制到剪贴板失败，请重试"), GetLang("提示"))
    }
}

; 粘贴宏指令集（从剪贴板读取完整指令集及配置）
OnItemPasteMacroBtnClick(tableItem, foldIndex, *) {
    if (!tableItem.Folds.Has(foldIndex)) {
        EnsureTableHasFold(tableItem)
        if (!tableItem.Folds.Has(foldIndex))
            foldIndex := tableItem.Folds.Length
        if (foldIndex < 1)
            return
    }
    fold := tableItem.Folds[foldIndex]
    if (GetFoldKind(fold, tableItem) == "Wheel") {
        Count := GetFoldItemCount(tableItem, fold)
        if (Count >= 8) {
            RmtDialog.Info(GetLang("轮盘最多只能添加8个"), GetLang("提示"))
            return
        }
    }

    clipboardText := A_Clipboard
    if (clipboardText == "") {
        RmtDialog.Info(GetLang("剪贴板为空"), GetLang("提示"))
        return
    }

    importData := ""
    isRMTFormat := false

    try {
        trimmedText := Trim(clipboardText, " `t`r`n")

        if (SubStr(trimmedText, 1, 1) == "{") {
            importData := JSON.parse(trimmedText, , false)

            if (!IsObject(importData)) {
                isRMTFormat := false
            } else {
                hasVersion := ObjAccess(importData, ["版本", "Version", "version"]) != ""
                hasCmdList := ObjAccess(importData, ["指令列表", "CommandList", "commandList", "MacroList"]) != ""

                if (hasVersion && hasCmdList) {
                    isRMTFormat := true
                }
            }
        }
    } catch as e {
        isRMTFormat := false
    }

    result := RmtDialog.Confirm(GetLang("是否粘贴宏？"), GetLang("确认粘贴"))
    if (!result)
        return

    AddIndex := GetFoldAddItemIndex(tableItem, foldIndex)
    if (fold.FoldState)
        fold.FoldState := false

    RecycleTabItem(tableItem)

    unresolvedTargets := false
    if (isRMTFormat && importData != "") {
        newCmdList := GetLangMacro(ObjAccess(importData, ["指令列表", "CommandList", "commandList", "MacroList"]), 2)
        newPreMacro := GetLangMacro(ObjAccess(importData, ["执行前"]), 2)
        newPostMacro := GetLangMacro(ObjAccess(importData, ["执行后"]), 2)
        newStopMacro := GetLangMacro(ObjAccess(importData, ["终止时"]), 2)
        configMap := ObjAccess(importData, ["指令配置", "ConfigMap", "configMap"])
        sameSource := ObjAccess(importData, ["来源会话"]) == MacroClipboardSource()

        parsedConfigs := []
        serialReplaceMap := Map()
        operationRefs := Map()
        for serial in MergeUtil.ExtractResourceSerials(newCmdList "," newPreMacro "," newPostMacro "," newStopMacro) {
            if (MacroOperationSerial(serial) != "")
                operationRefs[serial] := false
        }

        if (IsObject(configMap) && GetObjectCount(configMap) > 0) {

            enumObj := EnumerateObject(configMap)
            while (enumObj.Index < enumObj.Keys.Length) {
                try {
                    enumObj.Index++
                    serialStr := enumObj.Keys[enumObj.Index]["key"]
                    configInfo := enumObj.Keys[enumObj.Index]["value"]

                    configJsonStr := ""
                    if (IsObject(configInfo)) {
                        configJsonStr := ObjAccess(configInfo, ["配置", "Config", "config", "Data", "data"])
                    }

                    if (configJsonStr != "") {
                        Data := JSON.parse(configJsonStr, , false)
                    } else {
                        if (IsObject(configInfo)) {
                            Data := configInfo
                        } else {
                            Data := JSON.parse(configInfo, , false)
                        }
                    }

                    oldSerialStr := NormalizeClipboardCommandName(Data.SerialStr)
                    cmdType := InferSerialTypeByPrefix(oldSerialStr)
                    if (cmdType != "")
                        NormalizeCommandData(cmdType, Data)
                    operationSerial := MacroOperationSerial(oldSerialStr)
                    if (operationSerial != "") {
                        oldSerialStr := operationSerial
                        operationRefs[operationSerial] := true
                    }
                    if (!sameSource && operationSerial != ""
                        && Data.HasOwnProp("MacroType") && Data.MacroType != "当前宏") {
                        Data.MacroSerial := ""
                        Data.Index := 0
                        unresolvedTargets := true
                    }
                    parsedConfigs.Push(Map("oldSerial", oldSerialStr, "Data", Data))
                } catch as e {
                }
            }
        }

        for configInfo in parsedConfigs {
            for serial in MergeUtil.FindDependentSerialsFromSource(configInfo["Data"]) {
                if (MacroOperationSerial(serial) != "" && !operationRefs.Has(serial))
                    operationRefs[serial] := false
            }
        }
        for serial, found in operationRefs {
            if (!found) {
                RmtDialog.Info(GetLang("缺少宏操作配置") " " serial)
                return
            }
        }

        if (parsedConfigs.Length) {
            usedSerials := Map()

            for i, configInfo in parsedConfigs {
                oldSerialStr := configInfo["oldSerial"]
                Data := configInfo["Data"]

                newSerialStr := GenerateUniqueSerialBatch(oldSerialStr, usedSerials)
                usedSerials.Set(newSerialStr, true)

                Data.SerialStr := newSerialStr
                configInfo["newSerial"] := newSerialStr

                if (newSerialStr != oldSerialStr || MacroOperationSerial(oldSerialStr) != "") {
                    if (!IsObject(serialReplaceMap))
                        serialReplaceMap := Map()
                    serialReplaceMap.Set(oldSerialStr, newSerialStr)
                }
            }

            for configInfo in parsedConfigs {
                Data := configInfo["Data"]
                try {
                    UpdateConfigInternalRefs(Data, serialReplaceMap)
                    SaveMacroCMDData(Data)
                } catch as e {
                }
            }
            newCmdList := RemapCommandSerials(newCmdList, serialReplaceMap)
            newPreMacro := RemapCommandSerials(newPreMacro, serialReplaceMap)
            newPostMacro := RemapCommandSerials(newPostMacro, serialReplaceMap)
            newStopMacro := RemapCommandSerials(newStopMacro, serialReplaceMap)
        }

        if (newCmdList == "" || !IsObject(newCmdList) && StrLen(Trim(newCmdList)) == 0) {
            newCmdList := clipboardText
        }

        item := MacroItem()
        item.FoldID := fold.ID
        ; 路径身份：按目标模块路径重建（foldSeg.Macro{max+1}）
        item.ID := NewMacroPath(tableItem, fold.ID)
        item.TimingSerial := AllocateCommandSerial("Timing")
        item.Macro := newCmdList
        item.PreMacro := newPreMacro
        item.PostMacro := newPostMacro
        item.StopMacro := newStopMacro
        item.TipSoundRules := ObjAccess(importData, ["提示音规则"])
        importedRemark := ObjAccess(importData, ["备注", "Remark", "remark"])
        item.Remark := importedRemark != "" ? importedRemark : Format("{} {}", GetLang("从剪贴板导入"), FormatTime(, "HH:mm"))
        tableItem.Items.InsertAt(AddIndex, item)
    } else {
        item := MacroItem()
        item.FoldID := fold.ID
        ; 路径身份：按目标模块路径重建（foldSeg.Macro{max+1}）
        item.ID := NewMacroPath(tableItem, fold.ID)
        item.TimingSerial := AllocateCommandSerial("Timing")
        item.Macro := clipboardText
        item.Remark := Format("{} {}", GetLang("从剪贴板导入"), FormatTime(, "HH:mm"))
        tableItem.Items.InsertAt(AddIndex, item)
    }
    tableItem.RebuildIndex()
    RebuildTableLocator()

    MyMainWin.RenderTab(tableItem)
    ; §17 热重载：粘贴宏插入新条目 → 重绑触发键（防索引错位）+ 语音/定时订阅者重建
    HotReloadPublish(tableItem.Index, 0)

    RmtDialog.Info(GetLang("已粘贴宏") (unresolvedTargets ? "`n" GetLang("请重新选择宏操作的目标宏") : ""))
}
