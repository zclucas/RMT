#Requires AutoHotkey v2.0
#Include UIMacroPanelTransfer.ahk

class MergeTreeNode {
    __New() {
        this.Type := ""
        this.TabName := ""
        this.TabIndex := 0
        this.DisplayName := ""
        this.IsChecked := true
        this.Serial := ""
        this.TriggerKey := ""
        this.Remark := ""
        this.MacroStr := ""
        this.PreMacro := ""
        this.PostMacro := ""
        this.StopMacro := ""
        this.ResourceSerials := []
        this.ModuleName := ""
        this.ItemIndex := 0
        this.Children := []
        this.Level := 0
        this.ListViewRow := 0
        this.IsTabNode := false
    }
    ; 分享按钮和合并树使用相同的宏属性及资源依赖。
    static FromMacro(source, tabIndex, moduleName := "", fold := "") {
        node := MergeTreeNode()
        node.Type := "Item"
        node.TabIndex := tabIndex
        node.Serial := source.ID
        node.TriggerKey := source.TK
        node.Remark := node.DisplayName := source.Remark
        node.MacroStr := source.Macro
        node.PreMacro := source.PreMacro
        node.PostMacro := source.PostMacro
        node.StopMacro := source.StopMacro
        node.ModuleName := moduleName
        node.SourceFold := fold
        node.Options := {}
        for field in ["Mode", "Forbid", "LoopCount", "TriggerType", "HoldTime", "UnorderedTrigger",
            "StartTipSound", "EndTipSound", "StopTipSound", "TipSoundRules", "BindWindow", "IcoPath", "VoiceKeywords", "Breakpoints", "TriggerSource", "TriggerBindings"]
            node.Options.%field% := field == "TriggerBindings" ? source.TriggerBindings.Clone() : source.%field%
        node.TimingSerial := GetMacroTriggerSource(MySoftData.TableInfo[tabIndex], source) == "Timing" ? source.TimingSerial : ""
        node.ResourceSerials := MergeUtil.ExtractResourceSerials(source.Macro "," source.PreMacro "," source.PostMacro "," source.StopMacro)
        return node
    }

    static FoldKey(node) {
        return node.HasOwnProp("SourceFold") && IsObject(node.SourceFold) ? node.SourceFold : node.ModuleName
    }

    static MakeFold(node) {
        key := this.FoldKey(node)
        fold := IsObject(key) ? key.Clone() : MacroFold()
        fold.Remark := node.ModuleName != "" ? node.ModuleName : GetLang("默认模块")
        return fold
    }

    static MakeMacro(node) {
        item := MacroItem()
        if (node.HasOwnProp("Options")) {
            for name, value in node.Options.OwnProps()
                item.%name% := name == "TriggerBindings" ? value.Clone() : value
        }
        item.TK := node.TriggerKey
        item.Remark := node.Remark
        item.Macro := node.MacroStr
        item.PreMacro := node.HasOwnProp("PreMacro") ? node.PreMacro : ""
        item.PostMacro := node.HasOwnProp("PostMacro") ? node.PostMacro : ""
        item.StopMacro := node.HasOwnProp("StopMacro") ? node.StopMacro : ""
        item.TimingSerial := node.HasOwnProp("TimingSerial") ? node.TimingSerial : ""
        return item
    }

}

class MergeResult {
    __New() {
        this.SourceName := ""
        this.GroupName := ""
        this.ModuleCount := 0
        this.ImportTime := ""
        this.MergedItems := Map()
        this.RenamedResources := []
        this.RenamedVariables := []
        this.CopiedImages := []
    }
}

class MergeUtil {

    ; 可合并页签：按 Symbol 读写源 MacroFile.toml，Index 映射到「当前程序」页签。
    ; 源目录在解析前已升级为当前格式。
    static GetMergeTabConfig() {
        tabs := []
        for def in MacroCategoryDefs() {
            symbol := def[1]
            tableItem := GetTableBySymbol(symbol)
            if (tableItem)
                tabs.Push({ Index: tableItem.Index, Symbol: symbol, Name: tableItem.Name })
        }
        return tabs
    }

    static ParseSourceConfig(settingDir) {
        root := MergeTreeNode()
        root.Type := "Root"
        root.DisplayName := GetLang("全部宏")
        root.Level := 0

        tabConfig := MergeUtil.GetMergeTabConfig()
        for _, tabInfo in tabConfig {
            tabNode := MergeTreeNode()
            tabNode.Type := "Tab"
            tabNode.TabIndex := tabInfo.Index
            tabNode.TabName := tabInfo.Name
            tabNode.DisplayName := tabInfo.Name " (0" GetLang("项") ")"
            tabNode.Level := 1

            moduleNodes := MergeUtil.ParseMacroItemsByModule(settingDir, tabInfo.Symbol, tabInfo.Index)
            itemCount := 0
            for moduleNode in moduleNodes {
                moduleNode.Level := 2
                moduleNode.TabName := tabInfo.Name
                moduleNode.TabIndex := tabInfo.Index
                for item in moduleNode.Children {
                    item.Level := 3
                    item.TabName := tabInfo.Name
                    item.TabIndex := tabInfo.Index
                    item.ModuleName := moduleNode.ModuleName
                    if (item.TriggerKey != "" || item.Remark != "")
                        itemCount++
                }
                tabNode.Children.Push(moduleNode)
            }
            tabNode.DisplayName := "📁" tabInfo.Name " (" moduleNodes.Length GetLang("个模块") ")"
            if (moduleNodes.Length > 0)
                root.Children.Push(tabNode)
        }

        return root
    }

    static ParseMacroItemsByModule(settingDir, symbol, tabIndex) {
        return this._ParseMacroItemsToml(RmtPaths.Join(settingDir, "MacroFile.toml"), symbol, tabIndex)
    }

    ; TOML 格式解析：宏归属由模块段 MacroOrder 显式承载，无需 FoldInfo 索引换算
    static _ParseMacroItemsToml(tomlFile, symbol, tabIndex) {
        t := TomlUtil_Read(tomlFile)
        if (!TomlUtil_Valid(t))
            return []

        modules := []
        for tbl in TomlUtil_Tables(t, "table") {
            if (TomlUtil_Str(tbl, "symbol", "") == symbol || (symbol == "Normal" && IsLegacyTriggerSymbol(TomlUtil_Str(tbl, "symbol", "")))) {
                tableID := TomlUtil_Str(tbl, "id", symbol)
                for node in this._ParseMacroTableToml(t, tableID, tabIndex, TomlUtil_Str(tbl, "symbol", symbol))
                    modules.Push(node)
            }
        }
        return modules
    }

    static _ParseMacroTableToml(t, tableID, tabIndex, sourceSymbol := "Normal") {
        tableSeg := TomlUtil_Table(t, tableID)
        if (!TomlUtil_Valid(tableSeg))
            return []

        moduleNodes := []
        loadedMacros := Map()
        for tail in TomlUtil_List(tableSeg, "ModuleOrder") {
            foldSeg := InStr(tail, ".") ? tail : tableID "." tail
            fseg := TomlUtil_Table(t, foldSeg)
            if (!TomlUtil_Valid(fseg))
                continue

            fold := ReadStoredMacroFold(fseg, foldSeg)
            moduleName := fold.Remark
            if (moduleName == "")
                moduleName := tail

            items := []
            for mtail in TomlUtil_List(fseg, "MacroOrder") {
                macroSeg := ResolveMacroOrderPath(tableID, foldSeg, mtail)
                if (macroSeg == "" || loadedMacros.Has(macroSeg))
                    continue
                mseg := TomlUtil_Table(t, macroSeg)
                if (!TomlUtil_Valid(mseg))
                    continue
                loadedMacros[macroSeg] := true
                source := ReadStoredMacroItem(mseg)
                if (source.TriggerSource == "")
                    source.TriggerSource := GetMacroTriggerSource({Symbol: sourceSymbol}, source)
                source.ID := macroSeg
                item := MergeTreeNode.FromMacro(source, tabIndex, moduleName, fold)
                item.ItemIndex := items.Length + 1
                items.Push(item)
            }

            moduleNode := MergeTreeNode()
            moduleNode.Type := "Module"
            moduleNode.ModuleName := moduleName
            moduleNode.DisplayName := "📦" moduleName " (" items.Length GetLang("项") ")"
            moduleNode.Children := items
            moduleNodes.Push(moduleNode)
        }

        return moduleNodes
    }

    static ExtractResourceSerials(macroStr) {
        serials := []
        seen := Map()
        if (macroStr == "")
            return serials

        cmdArr := SplitMacro(macroStr)
        if (!IsObject(cmdArr) || cmdArr.Length == 0)
            return serials

        for cmdStr in cmdArr {
            if (!IsObject(cmdStr))
                cmdStr := String(cmdStr)
            cleanCmd := GetCmdStr(String(cmdStr))
            if (cleanCmd == "")
                continue

            serialStr := MergeUtil.ExtractSerialFromCmdDirect(cleanCmd)
            if (serialStr != "" && !seen.Has(serialStr)) {
                serials.Push(serialStr)
                seen[serialStr] := true
            }
        }

        return serials
    }

    static ExtractSerialFromCmdDirect(cmdStr) {
        if (cmdStr == "")
            return ""
        cmdStr := GetLangCmd(cmdStr, 2)
        if (RegExMatch(cmdStr, "i)^(宏操作\d+|Ctrl\d+)(?=$|[_| \t])", &m))
            return MacroOperationSerial(m[1])

        for cmdType, _ in MySoftData.DataFileMap {
            if (SubStr(cmdStr, 1, StrLen(cmdType)) != cmdType)
                continue

            ; 间隔指令：间隔_3000 的纯数字是内联毫秒参数（RecordUtil 录制格式），不是序列号；
            ; 序列化间隔（图形节点）格式为 间隔1_备注，由后缀 CJK+数字正则路径提取
            isInterval := (cmdType == "间隔")

            afterType := SubStr(cmdStr, StrLen(cmdType) + 1)
            if (afterType == "")
                continue

            if (SubStr(afterType, 1, 1) == "_") {
                remaining := SubStr(afterType, 2)
                if (remaining == "")
                    continue

                nextUnderscore := InStr(remaining, "_")
                if (nextUnderscore > 0) {
                    potentialSerial := SubStr(remaining, 1, nextUnderscore - 1)
                    if (potentialSerial != "") {
                        for subType, _ in MySoftData.DataFileMap {
                            if (SubStr(potentialSerial, 1, StrLen(subType)) == subType) {
                                subAfter := SubStr(potentialSerial, StrLen(subType) + 1)
                                if (subAfter != "" && IsNumber(subAfter))
                                    return potentialSerial
                            }
                        }
                        if (IsNumber(potentialSerial) && !isInterval)
                            return cmdType . potentialSerial
                    }
                }
                else {
                    if (IsNumber(remaining) && !isInterval)
                        return cmdType . remaining
                }
            }
            else {
                underscorePos := InStr(afterType, "_")
                if (underscorePos > 0) {
                    pureSerial := SubStr(afterType, 1, underscorePos - 1)
                    if (pureSerial != "" && IsNumber(pureSerial))
                        return cmdType . pureSerial
                }
                else {
                    if (IsNumber(afterType))
                        return cmdType . afterType
                }
            }
        }

        for cmdType, _ in MySoftData.DataFileMap {
            typeLen := StrLen(cmdType)
            if (SubStr(cmdStr, 1, typeLen) == cmdType) {
                isInterval := (cmdType == "间隔")
                rest := SubStr(cmdStr, typeLen + 1)
                if (rest != "") {
                    if RegExMatch(rest, "i)^_?([A-Za-z\x{4e00}-\x{9fff}]+\d+)", &m)
                        return m[1]
                    if (!isInterval && RegExMatch(rest, "^_?(\d+)", &m) && m[1] != "")
                        return cmdType . m[1]
                }
            }
        }

        return ""
    }

    static HasAnyCheckedItem(node) {
        for child in node.Children {
            if (child.Type == "Item" && child.IsChecked)
                return true
            if (child.Type != "Item" && MergeUtil.HasAnyCheckedItem(child))
                return true
        }
        return false
    }

    static SetChildrenChecked(node, isChecked) {
        if (node.Type == "Item") {
            node.IsChecked := isChecked
        }
        for child in node.Children {
            MergeUtil.SetChildrenChecked(child, isChecked)
        }
    }

    static CollectAllResourceSerials(checkedItems) {
        allSerials := Map()
        for item in checkedItems {
            if (item.HasOwnProp("TimingSerial") && item.TimingSerial != "")
                allSerials[item.TimingSerial] := item.DisplayName
            for serial in item.ResourceSerials {
                if (serial != "" && !allSerials.Has(serial))
                    allSerials.Set(serial, item.DisplayName)
            }
        }
        return allSerials
    }

    static CheckConflicts(checkedItems) {
        conflicts := []

        sourceSerials := MergeUtil.CollectAllResourceSerials(checkedItems)

        for serial, displayName in sourceSerials {
            cmdType := MergeUtil.InferSerialType(serial)
            if (cmdType == "")
                continue

            DataFile := MySoftData.DataFileMap[cmdType]
            if (DataFile == "")
                continue

            existingData := CfgRead(DataFile, SettingSection, serial, "")
            if (existingData != "") {
                conflicts.Push({
                    Serial: serial,
                    Type: cmdType,
                    SourceItemDisplayName: displayName,
                    ConflictType: "resource_exists"
                })
            }
        }

        return conflicts
    }

    ; 预览指令序列号重命名映射（old → new）；无冲突时返回空 Map
    static PreviewSerialReplaceMap(checkedItems, sourceSettingDir := "") {
        replaceMap := Map()
        if (sourceSettingDir == "")
            return replaceMap

        allSourceSerials := MergeUtil.CollectAllResourceSerials(checkedItems)
        if (GetObjectCount(allSourceSerials) == 0)
            return replaceMap

        collectedConfigs := MergeUtil.CollectSourceConfigs(sourceSettingDir, allSourceSerials)
        if (GetObjectCount(collectedConfigs) == 0)
            return replaceMap

        replaceInfo := MergeUtil.BuildSerialReplaceMap(collectedConfigs)
        if (!IsObject(replaceInfo) || !IsObject(replaceInfo.ReplaceMap))
            return replaceMap
        return replaceInfo.ReplaceMap
    }

    static InferSerialType(serialStr) {
        ; 与 MacroClipboardUtil.InferSerialTypeByPrefix 一致：最长前缀匹配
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

    static GetModuleCountFromItems(checkedItems) {
        moduleSet := Map()
        for item in checkedItems {
            moduleName := item.ModuleName != "" ? item.ModuleName : GetLang("默认模块")
            if (!moduleSet.Has(moduleName))
                moduleSet.Set(moduleName, true)
        }
        return GetObjectCount(moduleSet)
    }

    static GroupItemsByModule(checkedItems) {
        byKey := Map()
        groups := []
        for item in checkedItems {
            key := MergeTreeNode.FoldKey(item)
            if (!byKey.Has(key)) {
                items := []
                byKey[key] := items
                groups.Push(items)
            }
            byKey[key].Push(item)
        }
        return groups
    }

    ; 源配置依赖序列码收集：与 MacroClipboardUtil.FindDependentSerials 字段集一致，
    ; 但改用字符串解析提取（ExtractSerialFromCmdDirect）。合并源配置时依赖序列码尚未写入
    ; 当前目标配置，用 ExtractSerialFromCmd 会因「目标文件里查不到」而漏掉，或带出备注后缀
    ; （如 搜索Pro66_检索怪物 → 整串），导致后续 FindSerialTypeFromSource 读不到配置。
    static FindDependentSerialsFromSource(dataObj) {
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
                            PushDep(MergeUtil.ExtractSerialFromCmdDirect(GetCmdStr(cmd)))
                    }
                } else if (fieldName == "CurCMD") {
                    PushDep(MergeUtil.ExtractSerialFromCmdDirect(GetCmdStr(String(fieldValue))))
                } else {
                    cmdList := SplitMacro(fieldValue)
                    for cmdStr in cmdList
                        PushDep(MergeUtil.ExtractSerialFromCmdDirect(GetCmdStr(String(cmdStr))))
                }
            } catch as e {
                continue
            }
        }

        return depSerials
    }

    static CollectSourceConfigs(sourceSettingDir, sourceSerials, requireMacroOperations := false) {
        collectedConfigs := Map()

        sourceDataFileMap := MergeUtil.BuildSourceDataFileMap(sourceSettingDir)

        ; 队列式递归收集依赖链：
        ;   图形开始节点 → NodeArr(图形节点) → CurCMD(搜索Pro) → TrueMacro(嵌套图形开始节点) → …
        ; 必须把整条链全部收集并重映射序列码，否则合并后分支内指令（搜索Pro 真/假分支下的内容）全部丢失。
        queue := []
        for serial, _ in sourceSerials {
            if (serial != "" && !collectedConfigs.Has(serial))
                queue.Push(serial)
        }

        qi := 1
        while (qi <= queue.Length) {
            serial := queue[qi++]
            if (serial == "" || collectedConfigs.Has(serial))
                continue

            cmdType := MergeUtil.FindSerialTypeFromSource(serial, sourceDataFileMap)
            if (MacroOperationSerial(serial) != "")
                cmdType := "宏操作"
            Data := cmdType == "" ? "" : MergeUtil.ReadSourceConfigData(sourceSettingDir, serial, cmdType, sourceDataFileMap)
            if (!IsObject(Data)) {
                if (requireMacroOperations && cmdType == "宏操作")
                    throw Error(GetLang("缺少宏操作配置") " " serial)
                continue
            }
            Data.SerialStr := serial

            configJson := SerializeCommandData(Data, cmdType)
            collectedConfigs.Set(serial, Map("类型", cmdType, "配置", configJson))

            depSerials := MergeUtil.FindDependentSerialsFromSource(Data)
            for depSerial in depSerials {
                if (depSerial != "" && !collectedConfigs.Has(depSerial))
                    queue.Push(depSerial)
            }
        }

        return collectedConfigs
    }

    static BuildSourceDataFileMap(sourceSettingDir) {
        fileMap := Map()
        for cmdType, targetDataFile in MySoftData.DataFileMap {
            fileName := RegExReplace(targetDataFile, ".*\\", "")
            sourceFilePath := RmtPaths.Join(sourceSettingDir, fileName)
            if (FileExist(sourceFilePath))
                fileMap.Set(cmdType, sourceFilePath)
        }
        return fileMap
    }

    static ReadSourceConfigData(sourceSettingDir, serial, cmdType, sourceDataFileMap) {
        DataFile := sourceDataFileMap.Get(cmdType, "")
        if (DataFile == "")
            return ""

        saveStr := ReadCommandConfig(DataFile, serial, cmdType)
        if (saveStr == "" && cmdType == "宏操作" && RegExMatch(serial, "^宏操作(\d+)$", &m))
            saveStr := CfgRead(DataFile, SettingSection, "Ctrl" m[1], "")
        if (saveStr == "")
            return ""

        try {
            data := JSON.parse(saveStr, , false)
            NormalizeCommandData(cmdType, data)
            return data
        } catch as e {
            return ""
        }
    }

    static FindSerialTypeFromSource(serialStr, sourceDataFileMap) {
        ; 优先按前缀推断，避免源配置文件里误写入异种序列码时读错类型
        inferredType := MergeUtil.InferSerialType(serialStr)
        if (inferredType != "" && sourceDataFileMap.Has(inferredType)) {
            try {
                if (ReadCommandConfig(sourceDataFileMap[inferredType], serialStr, inferredType) != "")
                    return inferredType
            } catch as e {
            }
        }

        for cmdType, DataFile in sourceDataFileMap {
            try {
                existingData := CfgRead(DataFile, SettingSection, serialStr, "")
                if (existingData != "")
                    return cmdType
            } catch as e {
            }
        }

        if (inferredType != "" && sourceDataFileMap.Has(inferredType))
            return inferredType

        return ""
    }

    static BuildSerialReplaceMap(collectedConfigs) {
        usedSerials := Map()
        serialReplaceMap := Map()
        parsedConfigs := []

        for serialStr, configInfo in collectedConfigs {
            try {
                if (serialStr == "" || !IsObject(configInfo))
                    continue

                configJsonStr := ObjAccess(configInfo, ["配置"])

                if (configJsonStr == "")
                    continue

                Data := JSON.parse(configJsonStr, , false)
                if (!IsObject(Data))
                    continue

                oldSerialStr := Data.SerialStr
                if (oldSerialStr == "") {
                    continue
                }

                parsedConfigs.Push(Map("oldSerial", oldSerialStr, "Data", Data))

                newSerialStr := GenerateUniqueSerialBatch(oldSerialStr, usedSerials)
                if (newSerialStr == "") {
                    continue
                }
                usedSerials.Set(newSerialStr, true)

                Data.SerialStr := newSerialStr

                if (newSerialStr != oldSerialStr || MacroOperationSerial(oldSerialStr) != "") {
                    serialReplaceMap.Set(oldSerialStr, newSerialStr)
                }
            } catch as e {
            }
        }

        for configInfo in parsedConfigs {
            try {
                UpdateConfigInternalRefs(configInfo["Data"], serialReplaceMap)
            } catch as e {
            }
        }

        return { ReplaceMap: serialReplaceMap, ParsedConfigs: parsedConfigs }
    }

    static RemapMacroTargets(parsedConfigs, macroTargets) {
        for _, configInfo in parsedConfigs {
            Data := configInfo["Data"]
            if (!Data.HasOwnProp("MacroType") || Data.MacroType == "当前宏")
                continue
            symbol := MacroTypeSymbol(Data.MacroType)
            if (IsLegacyTriggerSymbol(symbol))
                symbol := "Normal"
            targets := macroTargets.Get(symbol, Map())
            serial := Data.HasOwnProp("MacroSerial") ? Data.MacroSerial : ""
            target := targets.Get(serial, "")
            if (target) {
                Data.MacroSerial := target.ID
                Data.Index := target.Index
            } else {
                ; 未选中的源目标不可回退到当前配置的同名路径或序号。
                Data.MacroSerial := ""
                Data.Index := 0
            }
        }
    }

    static ProcessAndSaveRenamedConfigs(replaceInfo, imagePaths, result) {
        serialReplaceMap := replaceInfo.ReplaceMap
        parsedConfigs := replaceInfo.ParsedConfigs

        for i, configInfo in parsedConfigs {
            Data := configInfo["Data"]
            oldSerialStr := configInfo["oldSerial"]
            newSerialStr := Data.SerialStr

            MergeUtil.RemapSearchImages(Data, imagePaths)
            try {
                SaveMacroCMDData(Data)
                result.RenamedResources.Push({ OldSerial: oldSerialStr, NewSerial: newSerialStr })
            } catch as e {
            }
        }

        return serialReplaceMap
    }

    static RemapSearchImages(data, imagePaths) {
        targets := [data]
        if (data.HasOwnProp("SearchTargetArr") && data.SearchTargetArr is Array)
            targets.Push(data.SearchTargetArr*)
        for target in targets {
            if (IsObject(target) && target.HasOwnProp("SearchImagePath"))
                target.SearchImagePath := imagePaths.Get(RmtPaths.Clean(target.SearchImagePath), target.SearchImagePath)
        }
    }

    static ApplySerialReplaceToMacros(checkedItems, serialReplaceMap) {
        updatedItems := []

        for item in checkedItems {
            for field in ["MacroStr", "PreMacro", "PostMacro", "StopMacro"]
                item.%field% := RemapCommandSerials(GetLangMacro(item.%field%, 2), serialReplaceMap)
            updatedItems.Push(item)
        }

        return updatedItems
    }

    ; -----------------------------------------------------------------
    ; 变量冲突检测 / 仅导入侧重命名
    ; -----------------------------------------------------------------

    static IsSystemVarName(name) {
        if (name == "")
            return true
        name := GetBuiltinVarName(name)
        for v in GetSpecialVarArr() {
            if (name == v || name == GetLangKey(v))
                return true
        }
        builtins := ["宏循环次数", "循环次数", "循环-跳过本轮", "循环-跳出", "分支-跳出"]
        for b in builtins {
            if (name == b || name == GetLang(b) || name == GetLangKey(b))
                return true
        }
        return false
    }

    static AddVarNameCandidate(varMap, name) {
        try
            name := Trim(String(name))
        catch
            return
        if (name == "" || IsNumber(name))
            return
        if (InStr(name, "\") || InStr(name, "/") || InStr(name, "{") || InStr(name, "}"))
            return
        if (MergeUtil.IsSystemVarName(name))
            return
        varMap[name] := true
    }

    static CollectBraceVars(text, varMap) {
        if (text == "" || !IsObject(varMap))
            return
        pos := 1
        while (RegExMatch(text, "\{([^\{\}]+)\}", &m, pos)) {
            MergeUtil.AddVarNameCandidate(varMap, m[1])
            pos := m.Pos + m.Len
            if (pos <= 0)
                break
        }
    }

    static CollectVarsFromIntervalCmd(cmdStr, varMap) {
        if (cmdStr == "")
            return
        paramArr := StrSplit(cmdStr, "_")
        if (paramArr.Length < 2)
            return
        cmdKey := GetLangKey(GetCmdStr(paramArr[1]))
        if (cmdKey != "间隔")
            return
        rest := paramArr[2]
        loop (paramArr.Length - 2)
            rest .= "_" paramArr[A_Index + 2]
        if (InStr(rest, "~")) {
            parts := StrSplit(rest, "~")
            MergeUtil.AddVarNameCandidate(varMap, parts[1])
            if (parts.Length >= 2)
                MergeUtil.AddVarNameCandidate(varMap, parts[2])
        }
        else
            MergeUtil.AddVarNameCandidate(varMap, rest)
    }

    static CollectIntervalVarsInMacroStr(macroStr, varMap) {
        if (macroStr == "")
            return
        for cmdStr in SplitMacro(macroStr)
            MergeUtil.CollectVarsFromIntervalCmd(cmdStr, varMap)
    }

    static CollectVarsFromDataObj(Data, varMap) {
        if (!IsObject(Data) || !IsObject(varMap))
            return

        for f in ["ResultSaveName", "TimeoutStatusVar", "CoordXName", "CoordYName", "SaveName", "VariableName", "VarName", "Name", "ArgsName"] {
            if (ObjHasOwnProp(Data, f))
                MergeUtil.AddVarNameCandidate(varMap, Data.%f%)
        }

        for f in ["VariableArr", "CopyVariableArr", "MinVariableArr", "MaxVariableArr", "NameArr", "UpdateNameArr", "SaveNameArr"] {
            if (!ObjHasOwnProp(Data, f) || !IsObject(Data.%f%))
                continue
            for v in Data.%f% {
                if (IsObject(v)) {
                    for vv in v
                        MergeUtil.AddVarNameCandidate(varMap, vv)
                }
                else
                    MergeUtil.AddVarNameCandidate(varMap, v)
            }
        }

        if (ObjHasOwnProp(Data, "VariNameArr") && IsObject(Data.VariNameArr)) {
            for row in Data.VariNameArr {
                if (IsObject(row)) {
                    for vv in row
                        MergeUtil.AddVarNameCandidate(varMap, vv)
                }
                else
                    MergeUtil.AddVarNameCandidate(varMap, row)
            }
        }

        for f in ["PosVarX", "PosVarY", "StartPosX", "StartPosY", "EndPosX", "EndPosY",
            "RowVar", "ColVar", "RowEndVar", "ColEndVar", "TextRowVar", "InsertCount", "LoopCount",
            "MainIndex", "ArgsIndex", "PosX", "PosY", "Width", "Height", "Transparency"] {
            if (ObjHasOwnProp(Data, f))
                MergeUtil.AddVarNameCandidate(varMap, Data.%f%)
        }

        for f in ["Text", "Target", "StdIn", "FilePath", "Content", "ExtractStr", "SearchText",
            "SearchImagePath", "WinInfo", "SearchValue", "NewTitle", "Search", "Replace"] {
            if (ObjHasOwnProp(Data, f))
                MergeUtil.CollectBraceVars(Data.%f%, varMap)
        }
        if (ObjHasOwnProp(Data, "ExpressionArr") && IsObject(Data.ExpressionArr)) {
            for expr in Data.ExpressionArr
                MergeUtil.CollectBraceVars(expr, varMap)
        }

        for f in ["LoopBody", "BodyMacro", "TrueMacro", "FalseMacro", "DefaultMacro", "SubMacro"] {
            if (ObjHasOwnProp(Data, f) && Data.%f% != "")
                MergeUtil.CollectIntervalVarsInMacroStr(Data.%f%, varMap)
        }
        for f in ["MacroArr", "TrueMacroArr", "FalseMacroArr", "StartMacroArr", "EndMacroArr"] {
            if (!ObjHasOwnProp(Data, f) || !IsObject(Data.%f%))
                continue
            for m in Data.%f%
                MergeUtil.CollectIntervalVarsInMacroStr(m, varMap)
        }
    }

    ; 从勾选宏 + 已解析的导入配置中收集变量名
    static CollectImportVariableNames(checkedItems, sourceSettingDir, replaceInfo := "") {
        varMap := Map()
        sourceDataFileMap := MergeUtil.BuildSourceDataFileMap(sourceSettingDir)
        visitSerials := Map()

        for item in checkedItems {
            for field in ["MacroStr", "PreMacro", "PostMacro", "StopMacro"]
                MergeUtil.CollectVarsWalkingMacro(item.%field%, sourceSettingDir, sourceDataFileMap, visitSerials, varMap)
        }

        if (IsObject(replaceInfo) && IsObject(replaceInfo.ParsedConfigs)) {
            for _, configInfo in replaceInfo.ParsedConfigs
                MergeUtil.CollectVarsFromDataObj(configInfo["Data"], varMap)
        }
        return varMap
    }

    static CollectVarsWalkingMacro(macroStr, sourceSettingDir, sourceDataFileMap, visitSerials, varMap) {
        if (macroStr == "")
            return
        for cmdStr in SplitMacro(macroStr) {
            MergeUtil.CollectVarsFromIntervalCmd(cmdStr, varMap)
            cleanCmd := GetCmdStr(String(cmdStr))
            serial := MergeUtil.ExtractSerialFromCmdDirect(cleanCmd)
            if (serial == "" || visitSerials.Has(serial))
                continue
            visitSerials[serial] := true
            cmdType := MergeUtil.FindSerialTypeFromSource(serial, sourceDataFileMap)
            if (cmdType == "")
                continue
            Data := MergeUtil.ReadSourceConfigData(sourceSettingDir, serial, cmdType, sourceDataFileMap)
            if (!IsObject(Data))
                continue
            MergeUtil.CollectVarsFromDataObj(Data, varMap)
            for f in ["LoopBody", "BodyMacro", "TrueMacro", "FalseMacro", "DefaultMacro", "SubMacro"] {
                if (ObjHasOwnProp(Data, f) && Data.%f% != "")
                    MergeUtil.CollectVarsWalkingMacro(Data.%f%, sourceSettingDir, sourceDataFileMap, visitSerials, varMap)
            }
            for f in ["MacroArr", "TrueMacroArr", "FalseMacroArr", "StartMacroArr", "EndMacroArr"] {
                if (!ObjHasOwnProp(Data, f) || !IsObject(Data.%f%))
                    continue
                for m in Data.%f%
                    MergeUtil.CollectVarsWalkingMacro(m, sourceSettingDir, sourceDataFileMap, visitSerials, varMap)
            }
        }
    }

    ; 检测与当前配置冲突的变量，生成导入侧重命名映射（不影响当前配置）
    ; Var1→Var2→Var3…；State→State1→State2…
    static BuildVarReplaceMap(sourceVarMap) {
        replaceMap := Map()
        if (!IsObject(sourceVarMap) || GetObjectCount(sourceVarMap) == 0)
            return replaceMap

        usedMap := Map()
        for k, _ in MySoftData.GlobalVariMap
            usedMap[k] := true
        for k, _ in sourceVarMap
            usedMap[k] := true

        for varName, _ in sourceVarMap {
            if (MergeUtil.IsSystemVarName(varName))
                continue
            if (!MySoftData.GlobalVariMap.Has(varName))
                continue
            newName := MergeUtil.GenerateUniqueVarName(varName, usedMap)
            if (newName == "" || newName == varName)
                continue
            replaceMap[varName] := newName
            usedMap[newName] := true
        }
        return replaceMap
    }

    static GenerateUniqueVarName(baseName, usedMap) {
        if (RegExMatch(baseName, "^(.*?)(\d+)$", &m)) {
            prefix := m[1]
            num := Integer(m[2]) + 1
        }
        else {
            prefix := baseName
            num := 1
        }
        loop 10000 {
            candidate := prefix num
            if (!usedMap.Has(candidate) && !MergeUtil.IsSystemVarName(candidate))
                return candidate
            num++
        }
        return prefix A_Now
    }

    ; 预览导入侧变量重命名映射（old → new）；无冲突时返回空 Map
    static PreviewVarReplaceMap(checkedItems, sourceSettingDir := "") {
        if (sourceSettingDir == "")
            return Map()
        sourceVarMap := MergeUtil.CollectImportVariableNames(checkedItems, sourceSettingDir, "")
        return MergeUtil.BuildVarReplaceMap(sourceVarMap)
    }

    static ApplyVarRenameToMacros(checkedItems, varReplaceMap) {
        if (!IsObject(varReplaceMap) || GetObjectCount(varReplaceMap) == 0)
            return checkedItems
        for item in checkedItems {
            for field in ["MacroStr", "PreMacro", "PostMacro", "StopMacro"]
                item.%field% := MergeUtil.ApplyVarRenameToMacroStr(item.%field%, varReplaceMap)
        }
        return checkedItems
    }

    static ApplyVarRenameToMacroStr(macroStr, varReplaceMap) {
        if (macroStr == "" || !IsObject(varReplaceMap) || GetObjectCount(varReplaceMap) == 0)
            return macroStr
        cmdArr := SplitMacro(macroStr)
        result := ""
        for index, cmdStr in cmdArr {
            if (index > 1)
                result .= ","
            result .= MergeUtil.ApplyVarRenameToIntervalCmd(cmdStr, varReplaceMap)
        }
        return result
    }

    static ApplyVarRenameToIntervalCmd(cmdStr, varReplaceMap) {
        paramArr := StrSplit(cmdStr, "_")
        if (paramArr.Length < 2)
            return cmdStr
        cmdKey := GetLangKey(GetCmdStr(paramArr[1]))
        if (cmdKey != "间隔")
            return cmdStr
        rest := paramArr[2]
        loop (paramArr.Length - 2)
            rest .= "_" paramArr[A_Index + 2]
        if (InStr(rest, "~")) {
            parts := StrSplit(rest, "~")
            left := MergeUtil.ReplaceVarExact(parts[1], varReplaceMap)
            right := parts.Length >= 2 ? MergeUtil.ReplaceVarExact(parts[2], varReplaceMap) : ""
            rest := left "~" right
        }
        else
            rest := MergeUtil.ReplaceVarExact(rest, varReplaceMap)
        return paramArr[1] "_" rest
    }

    static ReplaceVarExact(val, varReplaceMap) {
        if (val == "" || !IsObject(varReplaceMap))
            return val
        val := String(val)
        return varReplaceMap.Has(val) ? varReplaceMap[val] : val
    }

    static ReplaceVarInText(text, varReplaceMap) {
        if (text == "" || !IsObject(varReplaceMap) || GetObjectCount(varReplaceMap) == 0)
            return text
        text := String(text)
        for oldName, newName in varReplaceMap
            text := StrReplace(text, "{" oldName "}", "{" newName "}")
        return text
    }

    static ApplyVarRenameToData(Data, varReplaceMap) {
        if (!IsObject(Data) || !IsObject(varReplaceMap) || GetObjectCount(varReplaceMap) == 0)
            return

        for f in ["ResultSaveName", "TimeoutStatusVar", "CoordXName", "CoordYName", "SaveName", "VariableName", "VarName", "Name", "ArgsName"] {
            if (ObjHasOwnProp(Data, f))
                Data.%f% := MergeUtil.ReplaceVarExact(Data.%f%, varReplaceMap)
        }

        for f in ["VariableArr", "CopyVariableArr", "MinVariableArr", "MaxVariableArr", "NameArr", "UpdateNameArr", "SaveNameArr"] {
            if (!ObjHasOwnProp(Data, f) || !IsObject(Data.%f%))
                continue
            arr := Data.%f%
            for i, v in arr {
                if (IsObject(v)) {
                    for j, vv in v
                        v[j] := MergeUtil.ReplaceVarExact(vv, varReplaceMap)
                }
                else
                    arr[i] := MergeUtil.ReplaceVarExact(v, varReplaceMap)
            }
        }

        if (ObjHasOwnProp(Data, "VariNameArr") && IsObject(Data.VariNameArr)) {
            for i, row in Data.VariNameArr {
                if (IsObject(row)) {
                    for j, vv in row
                        row[j] := MergeUtil.ReplaceVarExact(vv, varReplaceMap)
                }
                else
                    Data.VariNameArr[i] := MergeUtil.ReplaceVarExact(row, varReplaceMap)
            }
        }

        for f in ["PosVarX", "PosVarY", "StartPosX", "StartPosY", "EndPosX", "EndPosY",
            "RowVar", "ColVar", "RowEndVar", "ColEndVar", "TextRowVar", "InsertCount", "LoopCount",
            "MainIndex", "ArgsIndex", "PosX", "PosY", "Width", "Height", "Transparency"] {
            if (ObjHasOwnProp(Data, f))
                Data.%f% := MergeUtil.ReplaceVarExact(Data.%f%, varReplaceMap)
        }

        for f in ["Text", "Target", "StdIn", "FilePath", "Content", "ExtractStr", "SearchText",
            "SearchImagePath", "WinInfo", "SearchValue", "NewTitle", "Search", "Replace"] {
            if (ObjHasOwnProp(Data, f))
                Data.%f% := MergeUtil.ReplaceVarInText(Data.%f%, varReplaceMap)
        }
        if (ObjHasOwnProp(Data, "ExpressionArr") && IsObject(Data.ExpressionArr)) {
            for i, expr in Data.ExpressionArr
                Data.ExpressionArr[i] := MergeUtil.ReplaceVarInText(expr, varReplaceMap)
        }

        for f in ["LoopBody", "BodyMacro", "TrueMacro", "FalseMacro", "DefaultMacro", "SubMacro"] {
            if (ObjHasOwnProp(Data, f) && Data.%f% != "")
                Data.%f% := MergeUtil.ApplyVarRenameToMacroStr(Data.%f%, varReplaceMap)
        }
        for f in ["MacroArr", "TrueMacroArr", "FalseMacroArr", "StartMacroArr", "EndMacroArr"] {
            if (!ObjHasOwnProp(Data, f) || !IsObject(Data.%f%))
                continue
            for i, m in Data.%f%
                Data.%f%[i] := MergeUtil.ApplyVarRenameToMacroStr(m, varReplaceMap)
        }
    }

    static ExecuteMerge(checkedItems, sourceName, sourceDir := "") {
        result := MergeResult()
        result.SourceName := sourceName
        result.GroupName := ""
        result.ImportTime := FormatTime(, "yyyy-MM-dd HH:mm:ss")

        if (sourceDir == "")
            sourceDir := RmtPaths.Profile(sourceName)

        Compat_FlushProfile(sourceDir)

        ; 保留树中的源指令，重试或再次导入时仍从源序列号计算映射。
        sourceItems := checkedItems
        checkedItems := []
        for item in sourceItems
            checkedItems.Push(item.Clone())

        allSourceSerials := MergeUtil.CollectAllResourceSerials(checkedItems)
        replaceInfo := ""
        serialReplaceMap := Map()

        if (GetObjectCount(allSourceSerials) > 0) {
            collectedConfigs := MergeUtil.CollectSourceConfigs(sourceDir, allSourceSerials, true)

            if (GetObjectCount(collectedConfigs) > 0) {
                replaceInfo := MergeUtil.BuildSerialReplaceMap(collectedConfigs)
                serialReplaceMap := replaceInfo.ReplaceMap
            }
        }

        ; 变量冲突：仅重命名导入侧，不影响当前配置已有变量
        sourceVarMap := MergeUtil.CollectImportVariableNames(checkedItems, sourceDir, replaceInfo)
        varReplaceMap := MergeUtil.BuildVarReplaceMap(sourceVarMap)
        if (GetObjectCount(varReplaceMap) > 0) {
            if (IsObject(replaceInfo) && IsObject(replaceInfo.ParsedConfigs)) {
                for _, configInfo in replaceInfo.ParsedConfigs
                    MergeUtil.ApplyVarRenameToData(configInfo["Data"], varReplaceMap)
            }
            checkedItems := MergeUtil.ApplyVarRenameToMacros(checkedItems, varReplaceMap)
            for oldName, newName in varReplaceMap
                result.RenamedVariables.Push({ OldName: oldName, NewName: newName })
        }

        if (IsObject(replaceInfo) && IsObject(replaceInfo.ParsedConfigs)) {
            checkedItems := MergeUtil.ApplySerialReplaceToMacros(checkedItems, serialReplaceMap)
        }

        ; 导入侧新变量名登记到当前下拉列表（不覆盖旧名）
        for _, pair in result.RenamedVariables
            MySoftData.GlobalVariMap[pair.NewName] := true
        for varName, _ in sourceVarMap {
            if (!varReplaceMap.Has(varName))
                MySoftData.GlobalVariMap[varName] := true
        }

        imagePaths := MergeUtil.CopyNonConflictingImages(sourceDir, result)

        tabGrouped := Map()
        for _, tabInfo in MergeUtil.GetMergeTabConfig() {
            tabGrouped.Set(tabInfo.Index, [])
        }

        for item in checkedItems {
            if (tabGrouped.Has(item.TabIndex))
                tabGrouped[item.TabIndex].Push(item)
        }

        totalModuleCount := 0
        macroTargets := Map()

        for tabIndex, items in tabGrouped {
            if (items.Length == 0)
                continue

            tableItem := MySoftData.TableInfo[tabIndex]
            targets := macroTargets[tableItem.Symbol] := Map()

            moduleGroups := MergeUtil.GroupItemsByModule(items)

            for moduleItems in moduleGroups {
                fold := MergeTreeNode.MakeFold(moduleItems[1])
                fold.ID := NewModulePath(tableItem)   ; 路径身份，按目标表重建
                fold.GroupID := "g1" ; 外部配置的组 ID 不属于当前配置，默认归入组1
                fold.Remark .= " (" sourceName ")"
                tableItem.Folds.Push(fold)
                panelIDs := Map()

                for i, item in moduleItems {
                    newSerial := NewMacroPath(tableItem, fold.ID)   ; 路径身份 foldSeg.Macro{max+1}
                    newItem := MergeTreeNode.MakeMacro(item)
                    newItem.ID := newSerial
                    newItem.IcoPath := imagePaths.Get(RmtPaths.Clean(newItem.IcoPath), newItem.IcoPath)
                    if (newItem.TimingSerial != "" && IsObject(replaceInfo) && collectedConfigs.Has(newItem.TimingSerial))
                        newItem.TimingSerial := serialReplaceMap.Get(newItem.TimingSerial, newItem.TimingSerial)
                    else {
                        newItem.TimingSerial := AllocateCommandSerial("Timing")
                        if (newItem.TimingSerial == "")
                            newItem.TimingSerial := newSerial
                    }
                    newItem.FoldID := fold.ID
                    tableItem.Items.Push(newItem)
                    if (item.Serial != "")
                        targets[item.Serial] := targets.Has(item.Serial) ? "" : { ID: newSerial, Index: tableItem.Items.Length }
                    panelIDs[item.Serial] := newSerial
                }

                if (tableItem.Symbol == "UI") {
                    destDir := RmtPaths.Profile(MySoftData.CurSettingName)
                    CopySelectedUIMacroPanel(sourceDir, MergeTreeNode.FoldKey(moduleItems[1]),
                        destDir, fold, panelIDs, serialReplaceMap)
                }
                totalModuleCount++
            }
            tableItem.RebuildIndex()
            RebuildTableLocator()

            result.MergedItems.Set(tabIndex, [])
        }

        ; 目标路径全部分配后才保存资源，支持跨模块/跨页签与前向引用。
        if (IsObject(replaceInfo) && IsObject(replaceInfo.ParsedConfigs)) {
            MergeUtil.RemapMacroTargets(replaceInfo.ParsedConfigs, macroTargets)
            MergeUtil.ProcessAndSaveRenamedConfigs(replaceInfo, imagePaths, result)
        }

        result.ModuleCount := totalModuleCount

        ; 仅保存可导入的宏页签，避免工具/设置等非宏页签越界
        for _, tabInfo in MergeUtil.GetMergeTabConfig() {
            if (tabGrouped.Has(tabInfo.Index) && tabGrouped[tabInfo.Index].Length > 0)
                SaveTableItemInfo(MySoftData.TableInfo[tabInfo.Index])
        }

        return result
    }

    static CopyNonConflictingImages(sourceSettingDir, result) {
        sourceImagesDir := RmtPaths.Join(sourceSettingDir, "Images")
        targetImagesDir := RmtPaths.Profile(MySoftData.CurSettingName, "Images")

        imagePaths := RmtPaths.PathMap()
        loop files, RmtPaths.Join(sourceImagesDir, "*"), "FR" {
            source := A_LoopFileFullPath
            relative := RmtPaths.RelativeTo(A_LoopFilePath, sourceImagesDir)
            dest := RmtPaths.Join(targetImagesDir, relative)
            if (source = dest) {
                imagePaths[source] := dest
                continue
            }
            SplitPath dest, , &parent, &extension, &stem
            DirCreate(parent)
            suffix := extension == "" ? "" : "." extension
            loop {
                if (!FileExist(dest)) {
                    FileCopy(source, dest)
                    result.CopiedImages.Push({SourcePath: source, TargetPath: dest})
                    break
                }
                same := false
                try same := this.SameImageFile(source, dest)
                if (same)
                    break
                dest := RmtPaths.Join(parent, stem " (" A_Index ")" suffix)
            }
            imagePaths[source] := dest
        }
        return imagePaths
    }

    static SameImageFile(source, dest) {
        if (InStr(FileExist(dest), "D") || FileGetSize(source) != FileGetSize(dest))
            return false
        a := FileOpen(source, "r", "CP0")
        b := FileOpen(dest, "r", "CP0")
        a.Pos := b.Pos := 0
        left := Buffer(65536), right := Buffer(65536)
        loop {
            count := a.RawRead(left)
            if (b.RawRead(right) != count)
                return false
            if (!count)
                return true
            if (DllCall("ntdll\RtlCompareMemory", "ptr", left, "ptr", right, "uptr", count, "uptr") != count)
                return false
        }
    }

    static PrepareTempFromRmt(rmtFilePath, report := "") {
        static sequence := 0
        sequence += 1
        tempDir := RmtPaths.Cache("RMT_Merge_" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" sequence)
        if (FileExist(tempDir))
            throw Error(GetLang("配置导入临时目录已存在，请重试"))
        DirCreate(tempDir)
        try {
            FolderPackager.UnpackFile(rmtFilePath, tempDir, report, &names)
            if (report)
                report(GetLang("正在检查配置文件"))
            Compat_UpgradeUnpackedProfile(tempDir, names)
        } catch as err {
            this.CleanupTemp(tempDir)
            throw err
        }
        return tempDir
    }

    static CleanupTemp(tempDir) {
        prefix := RmtPaths.Cache("RMT_Merge_" DllCall("GetCurrentProcessId", "UInt") "-")
        if (SubStr(tempDir, 1, StrLen(prefix)) == prefix
            && RegExMatch(SubStr(tempDir, StrLen(prefix) + 1), "^\d+-\d+$") && DirExist(tempDir)) {
            try {
                FolderPackager._RejectReparsePoint(tempDir)
                Compat_CheckPlainTree(tempDir)
                DirDelete(tempDir, true)
            }
        }
    }

    static GenerateDefaultGroupName(sourceName) {
        timeStr := FormatTime(, "MM-dd_HH-mm")
        return GetLang("导入") "_" sourceName "_" timeStr
    }
}
