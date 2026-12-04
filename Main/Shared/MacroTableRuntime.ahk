InitTableItemState() {
    loop MySoftData.TableInfo.Length {
        tableItem := MySoftData.TableInfo[A_Index]
        InitSingleTableState(tableItem)
    }

    tableItem := MySoftData.SpecialTableItem
    if (tableItem.Items.Length == 0) {
        item := MacroItem()
        item.ID := AllocateCommandSerial("Item")
        tableItem.Items.Push(item)
        tableItem.RebuildIndex()
    }
    InitSingleTableState(tableItem)
}

; 运行时状态随条目对象初始化（每条目一个状态，增删条目不破坏其它条目）
InitSingleTableState(tableItem) {
    ; 内置控制键统一默认值（缺失才补，兼容已有运行态映射）
    static CtlKeys := Map(
        "宏循环次数", 0,
        "循环-跳过本轮", false,
        "循环-跳出", false,
        "分支-跳出", false
    )
    for item in tableItem.Items {
        if (!item.HoldKey)
            item.HoldKey := Map()
        ; 注意：空 Map() 也是真值，不能只用 !item.VariableMap 判断缺失键
        if (!ObjHasOwnProp(item, "VariableMap"))   ;属性未创建
            item.VariableMap := Map()
        for key, def in CtlKeys {
            if (!item.VariableMap.Has(key))
                item.VariableMap[key] := def
        }
    }
}

KillSingleTableMacro(tableItem) {
    for index, item in tableItem.Items {
        KillTableItemMacro(tableItem, index)
    }
}

; 松开宏项仍按住的按键（不修改 Killed）
ReleaseTableItemHoldKeys(tableItem, index) {
    item := GetItemByIndex(tableItem, index)
    if (!item || !item.HoldKey || item.HoldKey.Count == 0)
        return
    HoldKeyMap := item.HoldKey.Clone()
    GraphPoolLog("ReleaseHoldKeys", Format("tab={1} item={2} count={3} keys=[{4}]"
        , tableItem.ID, item.ID, HoldKeyMap.Count, HoldKeyMap.Count ? "..." : ""))
    for key, value in HoldKeyMap {
        if (value == "Game") {
            SendGameModeKey(key, 0, tableItem, index)
        }
        else if (value == "Normal") {
            SendNormalKey(key, 0, tableItem, index)
        }
        else if (value == "BGKey") {
            target := StrSplit(key, ":", , 3)
            SendBGKeyState(target[2], target[3], 0, tableItem, index)
        }
        else if (SubStr(value, 1, 8) == "BGMouse:") {
            target := StrSplit(key, ":", , 3)
            try SendBGMouseButton(target[2], Integer(target[3]), false, Integer(SubStr(value, 9)), tableItem, index)
        }
        else if (value == "Logic") {
            SendLogicKey(key, 0, tableItem, index)
        }
        else if (SubStr(value, 1, 7) == "VIIPER:") {
            ReleaseViiperKey(key, value, tableItem, index)
        }
        else if (value == "AHI") {
            SendAHIKey(key, 0, tableItem, index)
        }
        else if (value == "Joy") {
            SendJoyBtnKey(key, 0, tableItem, index)
        }
        else if (value == "JoyAxis") {
            SendJoyAxisKey(key, 0, tableItem, index)
        }
        else if (value == "JoyAxisValue") {
            ; 连续轴指令（JoyAxisLX/LY/RX/RY/LT/RT + 轴值）被中断/停止：回中/归零到 0
            SendJoyAxisValueKey(key, 0, 0, tableItem, index)
        }
        else if (value == "JoyDpad") {
            SendJoyDpadKey(key, 0, tableItem, index)
        }
        else if (value == "GameMouse") {
            SendGameMouseKey(key, 0, tableItem, index)
        }
    }
    item.HoldKey := Map()
}

; Worker 同步过来的按键按住状态（供主进程强杀后松开）
; Worker 同步按键按住状态（供主进程强杀后松开）：tableID/itemID 字符串
SyncWorkerHoldKey(tableID, itemID, key, state, source := "") {
    tableItem := GetTableByID(String(tableID))
    if (!tableItem)
        return
    itemIndex := GetItemIndexInTable(tableItem, String(itemID))
    item := GetItemByIndex(tableItem, itemIndex)
    if (!item || !item.HoldKey)
        return
    bucket := item.HoldKey
    if (Integer(state)) {
        if (source != "")
            bucket[key] := source
    } else if (bucket.Has(key)) {
        bucket.Delete(key)
    }
}

KillTableItemMacro(tableItem, index) {
    item := GetItemByIndex(tableItem, index)
    if (!item)
        return
    GraphPoolLog("KillTableItemMacro", Format("tab={1} item={2} trig={3}", tableItem.ID, item.ID
        , item.TriggerType))
    item.Killed := true
    ReleaseTableItemHoldKeys(tableItem, index)

    ; 如果是开关型按键宏，重置其开关状态
    if (RuntimeChoice.Key("TriggerType", item.TriggerType) == "开关") {
        item.ToggleState := false
    }
}

GetTabHeight() {
    maxY := 0
    loop MySoftData.TableInfo.Length {
        posY := MySoftData.TableInfo[A_Index].UnderPosY
        if (posY > maxY)
            maxY := posY
    }

    height := maxY - MainSoftData.TabPosY
    return height
    ; return Max(height, 500)
}

UpdateUnderPosY(tableIndex, value) {
    table := MySoftData.TableInfo[tableIndex]
    table.UnderPosY += value
}

GetTableSymbol(index) {
    global MySoftData
    t := MySoftData.TableInfo[index]
    return t ? t.Symbol : ""
}

; 按表 Symbol 返回第一个匹配表的显示顺序下标（1 基；找不到返回 0）
GetTimingTableIndex() {
    global MySoftData
    for i, t in MySoftData.TableInfo {
        if (t.Symbol == "Normal")
            return i
    }
    return ""
}

; 按 Symbol 或表名返回显示顺序下标（1 基；找不到返回 0）
GetTableIndex(SymbolOrName) {
    global MySoftData
    for i, t in MySoftData.TableInfo {
        if (SymbolOrName == t.Name || SymbolOrName == t.Symbol)
            return i
    }
    return IsLegacyTriggerSymbol(SymbolOrName) ? GetTableIndexByID("Normal") : 0
}

; 判断某个 Symbol 是否为参与宏的条目类型（与 CheckIsItemTable(index) 同集合，但直接按 Symbol 判定，
; 不依赖 tableItem.Index 走 GetTableIndexByID 的定位，避免在表集合尚未完全构建／表索引错位时误判）。
IsItemSymbol(symbol) {
    if (IsLegacyTriggerSymbol(symbol))
        return true
    for def in MacroCategoryDefs() {
        if (def[1] == symbol)
            return true
    }
    return false
}

; 是否静态/非配置表（Tool/Setting/Help/Reward/Thank 等 非 CheckIsItemSymbol）：不参与宏配置。
; 用于 ReadTableItemInfo / SaveTableItemInfo / EnsureTableHasFold 在读写入口统一短路。
IsStaticTable(tableItem) {
    if (!IsObject(tableItem) || !tableItem.HasProp("Symbol"))
        return true
    return !IsItemSymbol(tableItem.Symbol)
}

CheckIsNormalTable(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "Normal")
        return true
    return false
}

CheckIsItemTable(index) => IsItemSymbol(GetTableSymbol(index))

CheckIsMacroTable(index) {
    symbol := GetTableSymbol(index)
    return symbol != "Replace" && IsItemSymbol(symbol)
}

CheckIsStringMacroTable(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "String")
        return true
    return false
}

CheckIsTimingMacroTable(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "Timing")
        return true
    return false
}

CheckIsMenuMacroTable(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "Menu")
        return true
    return false
}

InitArray(tableItem, arrName) {
    if (!tableItem.HasProp(arrName)) {
        tableItem.%arrName% := []
    }
}

CheckIsNoTriggerKey(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "SubMacro")
        return true
    if (symbol == "Timing")
        return true
    if (symbol == "Menu")
        return true
    if (symbol == "UI")
        return true
    if (symbol == "Voice")
        return true
    return false
}

CheckIsSubMacroTable(index) {
    symbol := GetTableSymbol(index)
    if (symbol == "SubMacro")
        return true
    return false
}

; 触发来源用稳定英文值存盘，不随界面语言变化。
MacroTriggerSources() => ["Keyboard", "Joy", "String", "Mouse", "Touch", "Voice", "Timing", "Network"]
MacroTriggerLabels() => ["键鼠", "手柄", "字串", "鼠标手势", "触控板手势", "语音", "定时", "网络"]
FoldTriggerSources() => ["Keyboard", "Joy", "String", "Mouse", "Touch", "Voice"]

GetFoldTriggerSource(fold) {
    if (fold.TriggerSource != "")
        return fold.TriggerSource
    if (fold.TK != "")
        return RegExMatch(fold.TK, "i)Joy") ? "Joy" : "Keyboard"
    if (fold.StringTK != "")
        return "String"
    if (fold.GestureTK != "")
        return GestureBinding(fold.GestureTK, "Mouse") != "" ? "Mouse" : "Touch"
    return fold.VoiceKeywords != "" ? "Voice" : "Keyboard"
}

FoldTriggerSourceIndex(fold) {
    for index, source in FoldTriggerSources() {
        if (source == GetFoldTriggerSource(fold))
            return index - 1
    }
    return 0
}

FoldUsesKeyTrigger(fold) => fold.TriggerSource == "" || fold.TriggerSource == "Keyboard" || fold.TriggerSource == "Joy"

SetFoldTriggerSource(fold, source) {
    if (source != "Keyboard" && source != "Joy" && source != "String" && source != "Mouse" && source != "Touch" && source != "Voice")
        return false
    previous := GetFoldTriggerSource(fold)
    if (fold.TriggerSource == source)
        return false
    if (previous == "Keyboard" || previous == "Joy")
        fold.TriggerBindings[previous] := fold.TK
    fold.TriggerSource := source
    if (source == "Keyboard" || source == "Joy")
        fold.TK := fold.TriggerBindings.Get(source, "")
    return true
}

FoldTriggerDisplay(fold) {
    switch GetFoldTriggerSource(fold) {
        case "String": return fold.StringTK
        case "Voice": return fold.VoiceKeywords
        case "Mouse": return GestureDisplay(GestureBinding(fold.GestureTK, "Mouse"))
        case "Touch": return GestureDisplay(GestureBinding(fold.GestureTK, "Touch"))
    }
    return FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(fold.TK))
}
IsLegacyTriggerSymbol(symbol) => symbol == "Normal" || symbol == "String" || symbol == "Gesture" || symbol == "Voice" || symbol == "Timing" || symbol == "Network"

GetMacroTriggerSource(tableItem, item) {
    if (item.TriggerSource != "")
        return item.TriggerSource
    switch tableItem.Symbol {
        case "Normal": return RegExMatch(item.TK, "i)Joy") ? "Joy" : "Keyboard"
        case "Gesture": return InStr(item.TK, "Mouse|") || item.TK == "" ? "Mouse" : "Touch"
        case "String", "Voice", "Timing", "Network": return tableItem.Symbol
    }
    return ""
}

GetMacroTriggerSymbol(tableItem, item) {
    source := GetMacroTriggerSource(tableItem, item)
    switch source {
        case "Keyboard", "Joy": return "Normal"
        case "Mouse", "Touch": return "Gesture"
    }
    return source == "" ? tableItem.Symbol : source
}

MacroTriggerSourceIndex(tableItem, item) {
    for index, source in MacroTriggerSources() {
        if (source == GetMacroTriggerSource(tableItem, item))
            return index - 1
    }
    return -1
}

SetMacroTriggerSource(tableItem, item, source) {
    valid := false
    for candidate in MacroTriggerSources() {
        if (source == candidate)
            valid := true
    }
    if (!valid || !IsLegacyTriggerSymbol(tableItem.Symbol))
        return false
    previous := GetMacroTriggerSource(tableItem, item)
    if (previous == source)
        return false
    if (item.TriggerBindings.Has("LegacyVoice"))
        item.TriggerBindings.Delete("LegacyVoice")
    if (item.TriggerBindings.Has("LegacyGesture"))
        item.TriggerBindings.Delete("LegacyGesture")
    item.TriggerBindings[previous] := item.TK
    item.TriggerSource := source
    item.TK := item.TriggerBindings.Get(source, "")
    ; 旧双手势仍保留两个入口的数据，选来源后取该来源的绑定。
    if (source == "Mouse" || source == "Touch")
        item.TK := GestureBinding(item.TK != "" ? item.TK : item.TriggerBindings.Get(previous, ""), source)
    return true
}

InitializeMacroTriggerSource(tableItem, item) {
    if (item.TriggerSource != "")
        return
    if (tableItem.Symbol == "Gesture" && InStr(item.TK, "Mouse|") && (InStr(item.TK, "Touch|") || InStr(item.TK, "Touchpad|")))
        item.TriggerBindings["LegacyGesture"] := item.TK
    if (tableItem.Symbol != "Voice" && item.VoiceKeywords != "")
        item.TriggerBindings["LegacyVoice"] := item.VoiceKeywords
    item.TriggerSource := GetMacroTriggerSource(tableItem, item)
}
