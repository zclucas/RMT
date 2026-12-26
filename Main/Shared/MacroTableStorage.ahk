; ============================================================
; TOML 宏配置读写（MacroFile 指向 MacroFile.toml，操作封装在 Util\TomlUtil.ahk）
; ============================================================
#Include MacroGroups.ahk

; 从 TOML [[table]] 数组构建 TableItem 列表（每项为 Toml 对象，字段 id/symbol/name/order）
BuildTableItemListFromToml(tables) {
    result := []
    for tbl in tables {
        t := TableItem()
        t.Symbol := TomlUtil_Str(tbl, "symbol", "")
        t.ID := TomlUtil_Str(tbl, "id", t.Symbol)
        t.Name := TomlUtil_Str(tbl, "name", t.Symbol)
        t.Order := TomlUtil_Int(tbl, "order", 1)
        result.Push(t)
    }
    return result
}

; ============================================================
; 加载当前配置方案的所有表（动态表集合）
; 使用 TOML 的 [[table]] 顺序。没有集合时按默认表结构恢复。
; ============================================================
LoadCurMacroSetting(saveChanges := true) {
    global MySoftData, MacroFile
    migrated := false

    ; 已有文件缺失表集合时，仍按旧顺序找回待合并的表。新配置只建空模块。
    legacyOrder := MacroFileNonEmpty(MacroFile)

    ; ---- 表集合 [[table]] 数组 ----
    t := TomlUtil_Read()
    LoadMacroGroups(t)
    if (TomlUtil_Valid(t)) {
        tables := TomlUtil_Tables(t, "table")
        if (tables.Length > 0) {
            ; 独立函数建表：LoadCurMacroSetting 内 `for tableItem` 使 tableItem 为局部变量，
            ; 直接调 TableItem() 会被解析为局部变量调用（AHK v2 大小写不敏感）→ 抽离避免遮蔽
            MySoftData.TableInfo := BuildTableItemListFromToml(tables)
            RebuildTableLocator()
        } else {
            CreateTableItemArr(legacyOrder)
            migrated := true
        }
    } else {
        CreateTableItemArr(legacyOrder)
        migrated := true
    }
    if (EnsureBuiltInMacroTable("Normal", "宏", ""))
        migrated := true
    for tableItem in MySoftData.TableInfo {
        ReadTableItemInfo(tableItem)
        EnsureTableHasFold(tableItem)
    }
    groupsMigrated := NormalizeMacroGroups()
    if (groupsMigrated)
        migrated := true
    ; 模块种类必须在合并前补，合并后表 Symbol 统一，就再也推不出原来的种类
    if (NormalizeFoldKinds())
        migrated := true
    ; 原「宏」页签条目：触发来源回到「宏」（合并前按表身份，合并后按路径身份，两处都覆盖）
    if (NormalizeSubMacroItems())
        migrated := true
    ; 合并后的页签显示为「宏」，「触发宏」用于模块种类。
    if (NormalizeMacroTableName())
        migrated := true
    ; 表结构调整（多表并成一表）：合并前留一份可回退的快照，第二轮合并也要留
    if (saveChanges && MacroFileNonEmpty(MacroFile) && NeedsTableConsolidation()) {
        bak := MacroFile ".before-fold-merge.bak"
        if (!FileExist(bak))
            FileCopy(MacroFile, bak)
    }
    if (ConsolidateTriggerTables())
        migrated := true
    RebuildTableLocator()
    if (saveChanges && migrated) {
        if (MacroFileNonEmpty(MacroFile) && !FileExist(MacroFile ".before-trigger-merge.bak"))
            FileCopy(MacroFile, MacroFile ".before-trigger-merge.bak")
        SaveAllTableItemInfo(MySoftData.TableInfo)
    }
}

; 是否仍有需要并入宏表的旧表（决定要不要在合并前留快照）
NeedsTableConsolidation() {
    global MySoftData
    if (!IsObject(MySoftData) || !MySoftData.HasProp("TableInfo"))
        return false
    for tableItem in MySoftData.TableInfo {
        if (tableItem.Symbol != "Normal" && IsItemSymbol(tableItem.Symbol))
            return true
    }
    return false
}

; ============================================================
; 没有宏数据时保留空表，统一由 EnsureTableHasFold 补齐模块。已有数据按原样加载。
; ============================================================
ReadTableItemInfo(tableItem) {
    if (!IsStaticTable(tableItem)) {
        if (HasThreeLevelData(tableItem.ID)) {
            ReadMacroTableFromToml(tableItem, tableItem.ID)
            return
        }
        ; 保留旧扁平数据和损坏文件的诊断，不用示例覆盖。
        MacroFileMustKeep(tableItem.Symbol)
    }
    tableItem.Items := []
    tableItem.ItemMap := Map()
    tableItem.Folds := []
    tableItem.FoldMap := Map()
}

MacroFileNonEmpty(path) {
    if (path == "" || !FileExist(path))
        return false
    try
        return FileGetSize(path) > 0
    catch
        return true
}

; TOML 解析失败时保留原文件；读取单表时也检查是否残留旧扁平数据。
MacroFileMustKeep(symbol) {
    global MacroFile
    if (!IsSet(MacroFile) || MacroFile == "" || !FileExist(MacroFile))
        return false
    try {
        if (FileGetSize(MacroFile) == 0)
            return false
    } catch as e {
        try RMTLogConfig("宏存储", "读取宏文件大小失败，按保留处理: " e.Message)
        return true
    }
    t := TomlUtil_Read(MacroFile)
    if (!TomlUtil_Valid(t)) {
        try RMTLogConfig("配置导入", "MacroFile 无法解析，已停止写入默认宏：" MacroFile, RMT_LV_ERROR)
        return true
    }
    if (symbol == "")
        return false
    sec := "UserSettings"
    try {
        kv := CfgSection(MacroFile, sec)
    } catch as e {
        try RMTLogConfig("宏存储", "读取旧扁平数据段失败，按保留处理: " e.Message)
        return true
    }
    if (kv.Has(symbol "ModeArr") || kv.Has(symbol "FoldInfo") || kv.Has(symbol "MacroArr1")) {
        try RMTLogConfig("配置导入", "MacroFile 仍是扁平布局，已停止用默认宏覆盖：" symbol, RMT_LV_ERROR)
        return true
    }
    return false
}

; 判断某表是否存在三级段结构数据（ModuleOrder 键或 [表ID.*] 子段）
HasThreeLevelData(tableID) {
    t := TomlUtil_Read()
    if (!TomlUtil_Valid(t))
        return false
    tableSeg := TomlUtil_Table(t, tableID)
    if (TomlUtil_Valid(tableSeg)) {
        if (TomlUtil_List(tableSeg, "ModuleOrder").Length > 0)
            return true
    }
    return EnumerateDottedSubSegments(tableID).Length > 0
}

; 确保表有 ≥1 个模块：缺失时创建默认模块并把全部条目归入
; 非宏/非条目表（Tool/Setting/Help/Reward/Thank 等静态页）不参与折叠渲染，一律不加默认模块
EnsureTableHasFold(tableItem) {
    if (IsStaticTable(tableItem))
        return
    if (tableItem.Folds.Length > 0)
        return
    fold := MacroFold()
    fold.ID := NewModulePath(tableItem)   ; 路径身份 Normal.Module{max+1}
    fold.Kind := FoldKindFromSymbol(tableItem.Symbol)
    fold.Remark := GetLang("RMT默认初始化配置")
    tableItem.Folds.Push(fold)
    for item in tableItem.Items
        item.FoldID := fold.ID
    tableItem.RebuildIndex()
}

; ============================================================
; 路径身份分配：模块 = tableID.Module{max+1}；宏 = foldSeg.Macro{max+1}。
; 已删除但仍被宏操作引用的路径也参与分配，防止新宏接管旧引用。
; ============================================================
NewModulePath(tableItem) {
    max := tableItem.PathCounters.Get(tableItem.ID, 0)
    for fold in tableItem.Folds {
        n := SegTailNum(fold.ID, "Module")
        if (n > max)
            max := n
    }
    ; 原模块删除后，移出的宏仍保留原 ID，不能复用其模块路径。
    for item in tableItem.Items {
        parent := SubStr(item.ID, 1, InStr(item.ID, ".", , , -1) - 1)
        n := SegTailNum(parent, "Module")
        if (n > max)
            max := n
    }
    for id in ReferencedMacroPaths(tableItem) {
        parent := SubStr(id, 1, InStr(id, ".", , , -1) - 1)
        n := SegTailNum(parent, "Module")
        if (n > max)
            max := n
    }
    id := tableItem.ID ".Module" (max + 1)
    tableItem.RememberPath(id)
    return id
}

NewMacroPath(tableItem, foldSeg, reserve := true) {
    max := tableItem.PathCounters.Get(foldSeg, 0)
    for item in tableItem.Items {
        if (SubStr(item.ID, 1, InStr(item.ID, ".", , , -1) - 1) != foldSeg)
            continue
        n := SegTailNum(item.ID, "Macro")
        if (n > max)
            max := n
    }
    for id in ReferencedMacroPaths(tableItem) {
        if (SubStr(id, 1, InStr(id, ".", , , -1) - 1) != foldSeg)
            continue
        n := SegTailNum(id, "Macro")
        if (n > max)
            max := n
    }
    id := foldSeg ".Macro" (max + 1)
    if reserve
        tableItem.RememberPath(id)
    return id
}

ReferencedMacroPaths(tableItem) {
    global SubMacroFile, SettingSection
    paths := []
    if (!IsSet(SubMacroFile))
        return paths
    prefix := tableItem.ID "."
    for _, raw in CfgSection(SubMacroFile, SettingSection) {
        data := TryParseCommandData(raw)
        if (IsObject(data) && data.HasOwnProp("Serial") && Type(data.Serial) == "String"
            && SubStr(data.Serial, 1, StrLen(prefix)) == prefix)
            paths.Push(data.Serial)
    }
    return paths
}

; 解析段名尾节的序号（Normal.Module3 → 3），前缀不匹配或非纯数字返回 0
SegTailNum(seg, prefix) {
    if (seg == "")
        return 0
    tail := GetSegTail(seg)
    if (SubStr(tail, 1, StrLen(prefix)) != prefix)
        return 0
    numStr := SubStr(tail, StrLen(prefix) + 1)
    return (RegExMatch(numStr, "^\d+$")) ? Integer(numStr) : 0
}

; ============================================================
; 新格式读取（三级段结构）：[TableID] / [TableID.ModuleN] / [TableID.ModuleN.MacroM]
;   [TableID]                表段：ModuleOrder=ModuleNπ...（模块显示顺序，重排不改段名）
;   [TableID.ModuleN]        模块段：MacroOrder=宏尾节或完整ID的数组 + 模块字段；段名即模块身份
;   [TableID.ModuleN.MacroM] 宏段：宏字段 + Macro 实义；段名即宏身份（表内唯一路径）
;   段名序号 = 稳定身份（移动不改 ID），归属和顺序由模块 MacroOrder 控制。
;   同模块可用 MacroN 尾节；跨模块存完整 ID，保留子宏及界面绑定引用。
; ============================================================
ReadMacroTableFromToml(tableItem, segID := "") {
    tableID := (segID == "") ? tableItem.ID : segID
    tableItem.Items := []
    tableItem.ItemMap := Map()
    tableItem.Folds := []
    tableItem.FoldMap := Map()

    ; ---- TOML 新链路（操作封装在 Util\TomlUtil.ahk，含点键自动补引号）----
    t := TomlUtil_Read()
    if (!TomlUtil_Valid(t))
        return
    tableSeg := TomlUtil_Table(t, tableID)
    tableItem.LegacyTableIDs := TomlUtil_List(tableSeg, "LegacyTableIDs")
    tableItem.LegacyGroups := ReadLegacyGroups(tableSeg)
    rawCounters := TomlUtil_Str(tableSeg, "PathCounters", "")
    if (rawCounters != "") {
        try {
            counters := JSON.parse(rawCounters, true)
            if (counters is Map) {
                for parent, count in counters {
                    if (IsInteger(count) && count > tableItem.PathCounters.Get(parent, 0))
                        tableItem.PathCounters[parent] := Integer(count)
                }
            }
        }
    }
    foldSegmentOrder := TomlUtil_List(tableSeg, "ModuleOrder")
    foldSegs := EnumerateDottedSubSegments(tableID)   ; root 键前缀枚举（存在性确认）
    for foldRef in foldSegmentOrder {
        foldRef := Trim(foldRef, "`r`n ")
        if (foldRef == "")
            continue
        foldSeg := InStr(foldRef, ".") ? foldRef : tableID "." foldRef
        if (!TomlUtil_Valid(TomlUtil_Table(t, foldSeg)))
            continue
        fseg := TomlUtil_Table(t, foldSeg)
        if (!TomlUtil_Valid(fseg))
            continue
        fold := ReadStoredMacroFold(fseg, foldSeg)
        tableItem.Folds.Push(fold)
        tableItem.FoldMap[foldSeg] := fold

        ; ---- 宏级：按 MacroOrder 加载，跨组条目保留完整路径身份 ----
        macroOrder := TomlUtil_List(fseg, "MacroOrder")
        for macroRef in macroOrder {
            macroSeg := ResolveMacroOrderPath(tableID, foldSeg, macroRef)
            if (macroSeg == "" || tableItem.ItemMap.Has(macroSeg))
                continue
            mseg := TomlUtil_Table(t, macroSeg)
            if (!TomlUtil_Valid(mseg))
                continue
            item := ReadStoredMacroItem(mseg)
            item.ID := macroSeg
            item.FoldID := foldSeg
            tableItem.Items.Push(item)
            tableItem.ItemMap[macroSeg] := item
        }
    }
}

ReadLegacyGroups(tableSeg) {
    legacy := Map()
    rawGroups := TomlUtil_Str(tableSeg, "Groups", "")
    if (rawGroups != "") {
        try {
            groups := JSON.parse(rawGroups, true)
            if (groups is Map) {
                for id, name in groups {
                    if (id != "" && id != "*" && Type(name) == "String" && Trim(name) != "")
                        legacy[id] := name
                }
            }
        }
    }
    return legacy
}

ReadStoredMacroFold(fseg, foldSeg) {
    fold := MacroFold()
    fold.ID := foldSeg
    fold.Kind := TomlUtil_Str(fseg, "Kind")
    if (!IsFoldKind(fold.Kind))
        fold.Kind := ""   ; 旧配置/非法值留空，由所属表推断
    fold.GroupID := TomlUtil_Str(fseg, "GroupID")
    fold.Remark := TomlUtil_Str(fseg, "Remark")
    fold.FrontInfo := TomlUtil_Str(fseg, "FrontInfo")
    fold.ForbidState := !!TomlUtil_Bool(fseg, "ForbidState")
    fold.FoldState := !!TomlUtil_Bool(fseg, "FoldState")
    fold.ForbidHotkey := TomlUtil_Str(fseg, "ForbidHotkey")
    fold.TKType := Integer(TomlUtil_Str(fseg, "TKType", "4"))
    fold.TK := TomlUtil_Str(fseg, "TK")
    fold.GestureTK := TomlUtil_Str(fseg, "GestureTK")
    fold.TriggerSource := TomlUtil_Str(fseg, "TriggerSource")
    if (fold.TriggerSource != "" && !RegExMatch(fold.TriggerSource, "^(Keyboard|Joy|String|Mouse|Touch|Voice)$"))
        fold.TriggerSource := ""
    fold.StringTK := TomlUtil_Str(fseg, "StringTK")
    fold.VoiceKeywords := TomlUtil_Str(fseg, "VoiceKeywords")
    if (bindings := TomlUtil_Str(fseg, "TriggerBindings")) {
        try {
            parsed := JSON.parse(bindings)
            if (parsed is Map)
                fold.TriggerBindings := parsed
        }
    }
    fold.PosMode := TomlUtil_Int(fseg, "PosMode", 0) == 1 ? 1 : 0
    fold.Anchor := TomlUtil_Int(fseg, "Anchor", 6)
    if (fold.Anchor < 0 || fold.Anchor > 8)
        fold.Anchor := 6
    fold.OffsetX := TomlUtil_Int(fseg, "OffsetX", -50)
    fold.OffsetY := TomlUtil_Int(fseg, "OffsetY", 50)
    fold.PosX := TomlUtil_Int(fseg, "PosX", 0)
    fold.PosY := TomlUtil_Int(fseg, "PosY", 0)
    fold.HoldTime := TomlUtil_Str(fseg, "HoldTime", "500")
    fold.UnorderedTrigger := !!TomlUtil_Bool(fseg, "UnorderedTrigger")
    return fold
}

ReadStoredMacroItem(mseg) {
    item := MacroItem()
    item.TriggerSource := TomlUtil_Str(mseg, "TriggerSource")
    bindings := TomlUtil_Str(mseg, "TriggerBindings")
    if (bindings != "") {
        try {
            parsed := JSON.parse(bindings, true)
            if (parsed is Map)
                item.TriggerBindings := parsed
        }
    }
    item.TK := TomlUtil_Str(mseg, "TK")
    item.HoldTime := TomlUtil_Str(mseg, "HoldTime", "500")
    item.UnorderedTrigger := !!TomlUtil_Bool(mseg, "UnorderedTrigger")
    item.Forbid := TomlUtil_Bool(mseg, "Forbid")
    item.LoopCount := TomlUtil_Str(mseg, "LoopCount", "1")
    item.Remark := TomlUtil_Str(mseg, "Remark")
    item.TriggerType := TomlUtil_Str(mseg, "TriggerType", "1")
    item.TimingSerial := TomlUtil_Str(mseg, "TimingSerial")
    ; 兼容旧版保存的整数 Mode；字符串读取器不会自动转换整数。
    item.Mode := RuntimeChoice.Code("KeyMode", TomlUtil_Str(mseg, "Mode", TomlUtil_Int(mseg, "Mode", 1)))
    item.StartTipSound := TomlUtil_Str(mseg, "StartTipSound", "1")
    item.EndTipSound := TomlUtil_Str(mseg, "EndTipSound", "1")
    item.StopTipSound := TomlUtil_Str(mseg, "StopTipSound", "1")
    item.BindWindow := TomlUtil_Str(mseg, "BindWindow", "{模块窗口绑定}")
    if (item.BindWindow == "")
        item.BindWindow := "{模块窗口绑定}"
    item.IcoPath := TomlUtil_Str(mseg, "IcoPath")
    item.VoiceKeywords := TomlUtil_Str(mseg, "VoiceKeywords")
    item.Macro := GetLangMacro(TomlUtil_Str(mseg, "Macro"), 2)
    item.PreMacro := GetLangMacro(TomlUtil_Str(mseg, "PreMacro"), 2)
    item.PostMacro := GetLangMacro(TomlUtil_Str(mseg, "PostMacro"), 2)
    item.StopMacro := GetLangMacro(TomlUtil_Str(mseg, "StopMacro"), 2)
    item.TipSoundRules := TomlUtil_Str(mseg, "TipSoundRules")
    item.Breakpoints := TomlUtil_Str(mseg, "Breakpoints")   ;断点集合（缺省 ""）
    return item
}

; 判断 seg 是否在 segList（已枚举的子段名数组）中
HasSegment(seg, segList) {
    for s in segList {
        if (s == seg)
            return true
    }
    return false
}

; 归一化 Forbid 布尔（兼容旧格式字符串 "0"/"1" / 布尔 / 数字）
ParseBoolInt(x) {
    return (x == true || x == "1" || x == 1) ? 1 : 0
}

; ============================================================
; 枚举某个段名前缀下的全部直接子段（不含更深的孙段），按段名最后一节的数字自然排序。
; 例：prefix="Normal" → ["Normal.Module1","Normal.Module2"]
;     prefix="Normal.Module1" → ["Normal.Module1.Macro1", ...]
; 仅返回比 prefix 多一节（不含更深层级）的段。
; ============================================================
EnumerateDottedSubSegments(prefix) {
    segs := []
    orderMap := Map()   ; 段名 -> 末节数字
    ; ---- TOML 新链路：root 键迭代（TomlUtil_RootMap 已剥离引号，不再枚举磁盘） ----
    src := TomlUtil_RootMap()
    prefixDot := prefix "."
    for seg, _ in src {
        if (seg == "" || seg == prefix)
            continue
        if (SubStr(seg, 1, StrLen(prefixDot)) != prefixDot)
            continue
        tail := SubStr(seg, StrLen(prefixDot) + 1)
        if (InStr(tail, "."))
            continue   ; 更深层级孙段
        num := 0
        if (RegExMatch(tail, "(\d+)$", &m))
            num := Integer(m[1])
        segs.Push(seg)
        orderMap[seg] := num
    }
    ; 按末节数字自然升序
    BuildSortIndex(segs, orderMap)
    return segs
}

; 按 orderMap 提供的末节数字对 segs 做稳定升序（冒泡，量小）
BuildSortIndex(segs, orderMap) {
    n := segs.Length
    loop n - 1 {
        swapped := false
        inn := n - (A_Index - 1)
        j := 1
        while j < inn {
            if (orderMap[segs[j + 1]] < orderMap[segs[j]]) {
                tmp := segs[j]
                segs[j] := segs[j + 1]
                segs[j + 1] := tmp
                swapped := true
            }
            j++
        }
        if (!swapped)
            break
    }
}

; ============================================================
; 保存单个表（三级段结构）：[TableID] / [TableID.ModuleN] / [TableID.ModuleN.MacroM]
;   [TableID]                表段：ModuleOrder=ModuleNπ...（冗余调试键，顺序以枚举子段为准）
;   [TableID.ModuleN]        模块段：ID=<真实全局 f_xxx> + 模块字段
;   [TableID.ModuleN.MacroM] 宏段：ID=<真实全局 ItemN> + 宏字段 + Macro 实义
;   段名序号 ModuleN/MacroN 为层级内易读序号，真实对象 ID 存段内 ID= 键恢复全局唯一引用。
; ============================================================
SaveTableItemInfo(tableItem) {
    return SaveTableItemInfoToml(tableItem)
}

; ============================================================
; TOML 保存（MacroFile.toml）：整文件读-改-写，原子覆盖
; 根表键即段名（扁平字面）：表段 [tableID]、模块段/宏段为含点路径身份（writer 自动引号）
; 只重建本表全部段（先剔除旧段再写入），其他表段与 [[table]] 数组原样保留
; ============================================================
SaveTableItemInfoToml(tableItem) {
    ; 多张表共用一个文件，读改写期间不能被下一次列表回调插入。
    previous := A_IsCritical
    Critical("On")
    try {
        if (MacroFileMustKeep(""))
            return false
        root := TomlUtil_RootMap()
        oldSerials := CollectTableCmdSerialsFromRoot(root, tableItem.ID)
        SaveTableItemInfoTomlCore(root, tableItem)
        TomlUtil_Write(root)
    } finally Critical(previous)
    if (oldSerials.Count > 0) {
        newSerials := CollectTableCmdSerialsFromTableItem(tableItem)
        removed := []
        for s, _ in oldSerials {
            if (!newSerials.Has(s))
                removed.Push(s)
        }
        if (removed.Length > 0)
            CleanupUnusedCmdConfigs(removed, root)
    }
    return true
}

CollectTableCmdSerialsFromRoot(root, tableID) {
    out := Map()
    if !(root is Map) || tableID == ""
        return out
    prefixDot := tableID "."
    for name, seg in root {
        if (name != tableID && SubStr(name, 1, StrLen(prefixDot)) != prefixDot)
            continue
        if !(seg is Map)
            continue
        for _, field in ["Macro", "PreMacro", "PostMacro", "StopMacro"] {
            if (seg.Has(field) && seg[field] != "")
                CollectCmdSerialsFromText(GetLangMacro(String(seg[field]), 2), out)
        }
        if (seg.Has("TimingSerial") && seg["TimingSerial"] != "") {
            ts := ExtractCmdSerial(String(seg["TimingSerial"]))
            if (ts != "")
                out[ts] := true
        }
    }
    return out
}

CollectTableCmdSerialsFromTableItem(tableItem) {
    out := Map()
    if (!IsObject(tableItem) || !tableItem.HasProp("Items"))
        return out
    for item in tableItem.Items {
        CollectCmdSerialsFromText(item.Macro, out)
        CollectCmdSerialsFromText(item.PreMacro, out)
        CollectCmdSerialsFromText(item.PostMacro, out)
        CollectCmdSerialsFromText(item.StopMacro, out)
        if (item.TimingSerial != "") {
            ts := ExtractCmdSerial(item.TimingSerial)
            if (ts != "")
                out[ts] := true
        }
    }
    return out
}

; 把单表三级段组装进 root（不写文件）：供单表保存与批量保存共用
; 只重建本表全部段（先剔除旧段再写入），其他表段与 [[table]] 数组原样保留
SaveTableItemInfoTomlCore(root, tableItem, includeEditorState := true) {
    SaveMacroGroupsToRoot(root)
    tableID := tableItem.ID

    ; 非配置表（Tool/Setting/Help/Reward/Thank 等静态页）：清空本表全部段，保证磁盘零配置、零残留。
    if (IsStaticTable(tableItem)) {
        TomlUtil_DeleteSegs(root, tableID)
        return
    }

    ; 宏表不允许落盘空 ModuleOrder：DeleteSegs 会先清掉磁盘模块段，空列表一写就丢光配置。
    ; 正常路径至少保留 1 个模块（删最后一个会被 UI 拦住）；空列表只可能是拖拽等逻辑故障。
    ; 这里直接中止、不动磁盘，避免用空内存覆盖尚存的模块段。
    if (tableItem.Folds.Length == 0) {
        RMTLogSys(RMT_LV_ERROR, "SaveTableItemInfo", Format("拒绝保存空模块列表: table={1}", tableID))
        return
    }

    ; 先剔除本表旧段（本次重建覆盖 + 孤儿自动清除），保留其他表段与 table 数组
    TomlUtil_DeleteSegs(root, tableID)
    for legacyID in tableItem.LegacyTableIDs
        TomlUtil_DeleteSegs(root, legacyID)

    ; 孤儿宏（FoldID 无匹配模块）先归入首模块，保证不丢失
    fallbackFold := tableItem.Folds.Length > 0 ? tableItem.Folds[1] : ""
    for item in tableItem.Items {
        if ((item.FoldID == "" || !FoldIDBelongs(item.FoldID, tableItem)) && fallbackFold != "")
            item.FoldID := fallbackFold.ID
    }

    ; ---- 表段 [tableID]：ModuleOrder = 模块尾节数组 ----
    moduleOrder := []
    for fold in tableItem.Folds {
        foldSeg := fold.ID
        if (foldSeg == "") {
            RMTLogSys(RMT_LV_ERROR, "SaveTableItemInfo", "模块缺少路径身份(ID)，无法确定段名，跳过")
            continue
        }
        moduleOrder.Push(InStr(foldSeg, tableID ".") == 1 ? GetSegTail(foldSeg) : foldSeg)
    }
    tableSeg := Map()
    tableSeg["ModuleOrder"] := moduleOrder
    tableSeg["LegacyTableIDs"] := tableItem.LegacyTableIDs
    tableSeg["PathCounters"] := JSON.stringify(tableItem.PathCounters, 0)
    root[tableID] := tableSeg

    ; ---- 模块段 + 宏段（含点路径身份键，TomlWriter 自动加引号） ----
    for fold in tableItem.Folds {
        foldSeg := fold.ID
        if (foldSeg == "")
            continue
        fseg := Map()
        ; 种类显式落盘：模块键含义不再由表 Symbol 决定
        fseg["Kind"] := GetFoldKind(fold, tableItem)
        fseg["GroupID"] := fold.GroupID
        fseg["Remark"] := fold.Remark
        fseg["FrontInfo"] := fold.FrontInfo
        fseg["ForbidState"] := fold.ForbidState ? 1 : 0
        if includeEditorState
            fseg["FoldState"] := fold.FoldState ? 1 : 0
        fseg["ForbidHotkey"] := fold.ForbidHotkey
        fseg["TKType"] := String(fold.TKType)
        fseg["TK"] := fold.TK
        if (fold.GestureTK != "")
            fseg["GestureTK"] := fold.GestureTK
        if (fold.TriggerSource != "")
            fseg["TriggerSource"] := fold.TriggerSource
        if (fold.TriggerBindings.Count)
            fseg["TriggerBindings"] := JSON.stringify(fold.TriggerBindings, 0)
        if (fold.StringTK != "")
            fseg["StringTK"] := fold.StringTK
        if (fold.VoiceKeywords != "")
            fseg["VoiceKeywords"] := fold.VoiceKeywords
        fseg["HoldTime"] := String(fold.HoldTime)
        fseg["UnorderedTrigger"] := fold.UnorderedTrigger ? 1 : 0
        if (GetFoldKind(fold, tableItem) == "Panel") {
            fseg["PosMode"] := fold.PosMode == 1 ? 1 : 0
            fseg["Anchor"] := fold.HasProp("Anchor") ? Integer(fold.Anchor) : 6
            fseg["OffsetX"] := fold.HasProp("OffsetX") ? Integer(fold.OffsetX) : -50
            fseg["OffsetY"] := fold.HasProp("OffsetY") ? Integer(fold.OffsetY) : 50
            fseg["PosX"] := fold.HasProp("PosX") ? Integer(fold.PosX) : 0
            fseg["PosY"] := fold.HasProp("PosY") ? Integer(fold.PosY) : 0
        }

        macroOrder := []
        for item in tableItem.Items {
            if (item.FoldID != foldSeg)
                continue   ; 宏归属按 FoldID，ID 保留最初分配的路径
            macroSeg := item.ID
            if (macroSeg == "") {
                RMTLogSys(RMT_LV_ERROR, "SaveTableItemInfo", Format("模块{1}内宏缺少路径身份(ID)，跳过", foldSeg))
                continue
            }
            ; 跨组不能只存尾节，否则重载会拼成目标组下不存在或同名的宏。
            macroOrder.Push(ResolveMacroOrderPath(tableID, foldSeg, GetSegTail(macroSeg)) == macroSeg
                ? GetSegTail(macroSeg) : macroSeg)
            mseg := Map()
            mseg["TriggerSource"] := GetMacroTriggerSource(tableItem, item)
            mseg["TriggerBindings"] := JSON.stringify(item.TriggerBindings, 0)
            mseg["TK"] := item.TK
            mseg["HoldTime"] := String(item.HoldTime)
            mseg["Mode"] := String(RuntimeChoice.Code("KeyMode", item.Mode))
            mseg["Forbid"] := item.Forbid ? 1 : 0
            mseg["Remark"] := item.Remark
            mseg["LoopCount"] := String(item.LoopCount)
            mseg["TriggerType"] := String(item.TriggerType)
            mseg["TimingSerial"] := item.TimingSerial
            mseg["StartTipSound"] := String(item.StartTipSound)
            mseg["EndTipSound"] := String(item.EndTipSound)
            mseg["StopTipSound"] := String(item.StopTipSound)
            mseg["BindWindow"] := item.BindWindow
            mseg["IcoPath"] := item.IcoPath
            mseg["UnorderedTrigger"] := item.UnorderedTrigger ? 1 : 0
            mseg["VoiceKeywords"] := item.VoiceKeywords
            mseg["Macro"] := GetLangMacro(item.Macro, 2)
            ; 执行前/后钩子：与 Macro 同段的条目级宏串（缺省 ""，不启用）
            mseg["PreMacro"] := item.HasProp("PreMacro") ? GetLangMacro(item.PreMacro, 2) : ""
            mseg["PostMacro"] := item.HasProp("PostMacro") ? GetLangMacro(item.PostMacro, 2) : ""
            mseg["StopMacro"] := GetLangMacro(item.StopMacro, 2)
            mseg["TipSoundRules"] := item.TipSoundRules
            ; 断点集合：与 Macro 同段的条目级字段，值形如 ",sig1,sig2,"（缺省 ""）
            if includeEditorState
                mseg["Breakpoints"] := item.Breakpoints
            root[macroSeg] := mseg
        }
        fseg["MacroOrder"] := macroOrder
        root[foldSeg] := fseg
    }
}

; ============================================================
; 批量保存全部表（TOML 模式）：一次解析 root + 一次原子写
; 含表集合 [[table]] 与各表三级段，替代 OnSaveSetting 的逐表读写（13 表 → 1 次解析 + 1 次写）
; ============================================================
SaveAllTableItemInfo(tableItems, groups := unset) {
    if (MacroFileMustKeep(""))
        return false
    root := TomlUtil_RootMap()
    ; 表集合 [[table]]（id/symbol/name/order）
    tableArr := []
    for tableItem in tableItems {
        tableArr.Push(Map("id", tableItem.ID, "symbol", tableItem.Symbol, "name", tableItem.Name, "order", tableItem.Order))
    }
    root["table"] := tableArr
    ; 各表三级段（共享同一 root，避免逐表读-改-写）
    for tableItem in tableItems
        SaveTableItemInfoTomlCore(root, tableItem)
    if IsSet(groups)
        SaveMacroGroupsToRoot(root, groups)
    TomlUtil_Write(root)
    return true
}

; 判断某 FoldID 是否属于本表现有模块集合
FoldIDBelongs(foldID, tableItem) {
    for fold in tableItem.Folds {
        if (fold.ID == foldID)
            return true
    }
    return false
}

; 取段名最后一节（Normal.Module1 → Module1）
GetSegTail(seg) {
    pos := InStr(seg, ".", , , -1)
    return (pos > 0) ? SubStr(seg, pos + 1) : seg
}

; 数组 π 拼接
JoinPi(arr) {
    out := ""
    for v in arr {
        if (out != "")
            out .= "π"
        out .= v
    }
    return out
}

; 保存整个表集合（动态表定义）：[[table]] 数组（id/symbol/name/order）
SaveTableCollection() {
    if (MacroFileMustKeep(""))
        return
    root := TomlUtil_RootMap()
    tableArr := []
    for tableItem in MySoftData.TableInfo {
        tableArr.Push(Map("id", tableItem.ID, "symbol", tableItem.Symbol, "name", tableItem.Name, "order", tableItem.Order))
    }
    root["table"] := tableArr
    TomlUtil_Write(root)
}

; ============================================================
; 旧格式 π 拼接序列化已废弃（新格式见 SaveTableItemInfo/ReadMacroTableFromToml）
; ============================================================

;Table信息相关
; 默认表定义（新体系：动态表集合的初始骨架）
; 每项 [Symbol, 显示名(语言键), 顺序]
LegacyMacroCategoryDefs() {
    static defs := [
        ["Normal", "按键宏", 1],
        ["String", "字串宏", 2],
        ["Gesture", "手势宏", 3],
        ["Menu", "轮盘宏", 4],
        ["UI", "浮窗宏", 5],
        ["Voice", "语音宏", 6],
        ["Timing", "定时宏", 7],
        ["Network", "网络宏", 8],
        ["SubMacro", "宏", 9],
        ["Replace", "按键替换", 10]
    ]
    return defs
}

MacroCategoryDefs() => [["Normal", "触发宏", 1]]

; 曾经独立成页签、现已并入宏表的旧分类。
; 合并后它们只作为表别名存在，用于解析旧配置里的表引用与段名。
ConsolidatedTableSymbols() => ["String", "Gesture", "Menu", "UI", "Voice", "Timing", "Network", "SubMacro", "Replace"]

CreateDefaultTableDefs(legacy := false) {
    defs := (legacy ? LegacyMacroCategoryDefs() : MacroCategoryDefs()).Clone()
    for entry in [["Tool", "工具"], ["Setting", "设置"], ["Help", "帮助"], ["Reward", "支持我们"], ["Thank", "特别感谢"]]
        defs.Push([entry[1], entry[2], defs.Length + 1])
    return defs
}

; 宏相关页签按 MainSoftData.TabVisibleMap 显隐（隐藏不影响触发）；
; 非配置表（Tool/Setting/Help/Reward/Thank）恒显示
IsTabVisible(tableItem) {
    symbol := tableItem.Symbol
    switch symbol {
        case "Tool", "Setting", "Help", "Reward", "Thank":
            return true
    }
    if (IsObject(MainSoftData.TabVisibleMap) && MainSoftData.TabVisibleMap.Has(symbol))
        return MainSoftData.TabVisibleMap[symbol]
    return true
}

; §20 指令改名兼容判断：旧名「移动/移动Pro」与新名「鼠标移动/鼠标移动Pro」都识别
; （旧配置宏内容/流程图节点类型零迁移兼容；增量移动为全新指令无旧名）
IsMoveCmd(t) {
    SplitSerialTextAndNumbers(String(t), &text, &num)
    return GetCommandKey(text) == "移动"
}
IsMoveProCmd(t) => GetCommandKey(t) == "鼠标"
IsDeltaMoveCmd(t) => GetCommandKey(t) == "增量移动"

CreateTableItemArr(legacyOrder := false) {
    global MySoftData
    Arr := []
    ; 无页签清单的旧三级配置仍需逐类读入，再统一合并。
    defs := CreateDefaultTableDefs(legacyOrder)
    for def in defs {
        if (legacyOrder && def[1] == "Gesture" && !HasThreeLevelData("Gesture"))
            continue
        t := TableItem()
        t.ID := def[1]      ; 表身份固定 = 表类型 Symbol（Normal/String/...），不用动态 t_xxx → 重启不漂移，段名固定
        t.Symbol := def[1]
        ; 合并后这一页装着全部宏（触发/轮盘/浮窗/按键替换/宏），页签名就叫「宏」；
        ; 具体是哪一类由模块的类型徽标区分，不再用页签名暗示单一类型。
        t.Name := def[1] == "Normal" ? "宏" : def[2]
        t.Order := Arr.Length + 1
        Arr.Push(t)
    }
    MySoftData.TableInfo := Arr
    RebuildTableLocator()
    return Arr
}

; 为旧配置补建新增的内置宏表，保留已有页签的相对顺序和身份。
EnsureBuiltInMacroTable(symbol, name, afterSymbol) {
    global MySoftData
    for tbl in MySoftData.TableInfo {
        if (tbl.Symbol == symbol)
            return false
    }
    insertIdx := 0
    loop MySoftData.TableInfo.Length {
        if (MySoftData.TableInfo[A_Index].Symbol == afterSymbol) {
            insertIdx := A_Index + 1
            break
        }
    }
    if (insertIdx == 0) {
        insertIdx := MySoftData.TableInfo.Length + 1
        for i, tbl in MySoftData.TableInfo {
            if (IsStaticTable(tbl)) {
                insertIdx := i
                break
            }
        }
    }
    t := TableItem()
    t.Symbol := symbol
    t.ID := symbol
    while (GetTableByID(t.ID))
        t.ID := symbol "_" (A_Index + 1)
    t.Name := name
    t.Order := insertIdx
    MySoftData.TableInfo.InsertAt(insertIdx, t)
    ; 整体归一化 Order 为 1..N。
    loop MySoftData.TableInfo.Length
        MySoftData.TableInfo[A_Index].Order := A_Index
    RebuildTableLocator()
    return true
}

; 模块种类补值：旧配置没有 Kind 字段，按所属表推断一次并写回；
; 返回 true 表示发生了补值（需要落盘）。必须在 ConsolidateTriggerTables 之前调用。
NormalizeFoldKinds() {
    global MySoftData
    changed := false
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for fold in tableItem.Folds {
            if (IsFoldKind(fold.Kind))
                continue
            fold.Kind := FoldKindFromSymbol(tableItem.Symbol)
            changed := true
        }
    }
    return changed
}

; 宏表页签名：合并后这一页装着全部宏，旧配置里存的还是「触发宏」，统一改成「宏」。
NormalizeMacroTableName() {
    global MySoftData
    t := GetTableBySymbol("Normal")
    if (!t || t.Name == "宏")
        return false
    t.Name := "宏"
    return true
}

; 旧「宏」页签的条目并进触发宏表后，触发来源应回到「宏」。
; 路径身份仍是 SubMacro.ModuleN.MacroM，按它认回来，用户不用重设。
NormalizeSubMacroItems() {
    global MySoftData
    changed := false
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for item in tableItem.Items {
            if (SubStr(item.ID, 1, 9) != "SubMacro.")
                continue
            if (GetMacroTriggerSource(tableItem, item) == "SubMacro")
                continue
            item.TriggerSource := "SubMacro"
            item.TK := ""
            changed := true
        }
    }
    return changed
}

; 合并全部宏分类到同一张宏表；模块与宏的原始路径身份不变，引用通过表别名继续解析。
; 模块种类（Kind）必须已在 NormalizeFoldKinds 中补好：合并后表 Symbol 统一，就再也推不出种类。
ConsolidateTriggerTables() {
    global MySoftData
    target := GetTableBySymbol("Normal")
    if (!target)
        return false
    changed := false
    remaining := []
    for tbl in MySoftData.TableInfo {
        if (!IsItemSymbol(tbl.Symbol) || tbl.Symbol == "Normal") {
            if (tbl != target)
                remaining.Push(tbl)
            continue
        }
        ; 触发来源只对条目级入口有意义；替换/轮盘/浮窗条目按模块种类另行判定
        for item in tbl.Items {
            if (item.TriggerSource == "")
                InitializeMacroTriggerSource(tbl, item)
            ; 原「宏」页签的条目并进来后触发来源就是「宏」：不绑触发，由宏操作调用
            if (tbl.Symbol == "SubMacro") {
                item.TriggerSource := "SubMacro"
                item.TK := ""
            }
        }
        ; 版本差异：旧表的模块种类先按表身份补一次，避免依赖调用顺序
        for fold in tbl.Folds {
            if (!IsFoldKind(fold.Kind))
                fold.Kind := FoldKindFromSymbol(tbl.Symbol)
        }
        target.LegacyTableIDs.Push(tbl.ID)
        for alias in tbl.LegacyTableIDs
            target.LegacyTableIDs.Push(alias)
        for fold in tbl.Folds
            target.Folds.Push(fold)
        for item in tbl.Items
            target.Items.Push(item)
        for parent, count in tbl.PathCounters
            target.PathCounters[parent] := Max(target.PathCounters.Get(parent, 0), count)
        changed := true
    }
    ; 内置分类的旧 TableID 也用于旧版转换后的子宏/宏操作引用。
    known := Map()
    for alias in target.LegacyTableIDs
        known[alias] := true
    for symbol in ConsolidatedTableSymbols() {
        if (symbol != "Normal" && !known.Has(symbol)) {
            target.LegacyTableIDs.Push(symbol)
            changed := true
        }
    }
    if (MySoftData.TableInfo.Length == 1 && MySoftData.TableInfo[1] == target && !changed)
        return false
    ; 合并后这一页装着全部宏，页签名用「宏」，不再暗示只有触发
    target.Name := "宏"
    ; 触发宏表恒排在静态页之前
    if (!remaining.Length || MySoftData.TableInfo[1] != target)
        changed := true
    remaining.InsertAt(1, target)
    MySoftData.TableInfo := remaining
    loop remaining.Length
        remaining[A_Index].Order := A_Index
    return changed
}
