; 配置级分组：各页签仅按 GroupID 展示，触发调度始终遍历全部宏。
LoadMacroGroups(t, data := MySoftData) {
    data.MacroGroups := Map("g1", GetLang("组1"))
    data.MacroGroupOrder := ["g1"]
    data.MacroGroupSerial := 1
    data.MacroGroupsLoaded := false
    segment := TomlUtil_Table(t, "MacroGroups")
    raw := TomlUtil_Str(segment, "Names", "")
    if (raw == "")
        return
    try {
        names := JSON.parse(raw, true)
        if (!(names is Map))
            return
        for id, name in names {
            if (RegExMatch(id, "^g\d+$") && Type(name) == "String" && Trim(name) != "") {
                data.MacroGroups[id] := name
                data.MacroGroupSerial := Max(data.MacroGroupSerial, Integer(SubStr(id, 2)))
            }
        }
        order := [], seen := Map()
        for id in TomlUtil_List(segment, "Order") {
            if (data.MacroGroups.Has(id) && !seen.Has(id)) {
                order.Push(id)
                seen[id] := true
            }
        }
        for id in data.MacroGroups {
            if (!seen.Has(id))
                order.Push(id)
        }
        data.MacroGroupOrder := order
        data.MacroGroupSerial := Max(data.MacroGroupSerial, TomlUtil_Int(segment, "Serial", 1))
        data.MacroGroupsLoaded := true
    } catch as e {
        RMTLogConfig("分组管理", "读取分组失败: " e.Message, RMT_LV_WARN)
    }
}

; 本机加载和外部导入共用相同的旧版分组转换，旧 ID 的作用域仅限所属表。
ResolveLegacyMacroGroups(groups, data) {
    ids := Map()
    if data.MacroGroupsLoaded
        return ids
    for oldID, name in groups {
        for id, existing in data.MacroGroups {
            if existing == name {
                ids[oldID] := id
                break
            }
        }
        if !ids.Has(oldID)
            ids[oldID] := AddMacroGroup(name, data)
    }
    return ids
}

NormalizeMacroGroups() {
    changed := !MySoftData.MacroGroupsLoaded
    for table in MySoftData.TableInfo {
        if (IsStaticTable(table))
            continue
        legacyIDs := ResolveLegacyMacroGroups(table.LegacyGroups, MySoftData)
        for fold in table.Folds {
            id := MySoftData.MacroGroupsLoaded ? fold.GroupID : legacyIDs.Get(fold.GroupID, "g1")
            if (!MySoftData.MacroGroups.Has(id))
                id := "g1"
            if (fold.GroupID != id) {
                fold.GroupID := id
                changed := true
            }
        }
        table.LegacyGroups := Map()
    }
    MySoftData.MacroGroupsLoaded := true
    return changed
}

AddMacroGroup(name := "", data := MySoftData) {
    loop {
        data.MacroGroupSerial += 1
        id := "g" data.MacroGroupSerial
        if (!data.MacroGroups.Has(id))
            break
    }
    if (name == "") {
        number := data.MacroGroupSerial
        loop {
            name := Format(GetLang("组{1}"), number)
            exists := false
            for _, groupName in data.MacroGroups {
                if (groupName == name)
                    exists := true
            }
            if (!exists)
                break
            number += 1
        }
    }
    data.MacroGroups[id] := name
    data.MacroGroupOrder.Push(id)
    return id
}

SaveMacroGroupsToRoot(root, data := MySoftData) {
    root["MacroGroups"] := Map("Names", JSON.stringify(data.MacroGroups, 0),
        "Order", data.MacroGroupOrder.Clone(), "Serial", data.MacroGroupSerial)
}

; 显示序号按分组独立累计；筛选、折叠不改变编号，事件仍使用原始行索引。
BuildMacroGroupSequenceNumbers(tableItem) {
    foldGroups := Map(), counts := Map(), numbers := Map()
    for fold in tableItem.Folds
        foldGroups[fold.ID] := fold.GroupID
    for i, item in tableItem.Items {
        groupID := MainSoftData.ShowMacroGroups ? foldGroups.Get(item.FoldID, "g1") : "*"
        counts[groupID] := counts.Get(groupID, 0) + 1
        numbers[i] := counts[groupID]
    }
    return numbers
}

; 移动整个模块到另一组末尾，条目仍引用同一 FoldID。
MoveMacroFoldToGroup(tableItem, fold, groupID) {
    if (!MySoftData.MacroGroups.Has(groupID) || fold.GroupID == groupID)
        return false
    index := GetFoldIndexInTable(tableItem, fold.ID)
    if (!index || tableItem.Folds[index] != fold)
        return false
    tableItem.Folds.RemoveAt(index)
    last := 0
    for i, candidate in tableItem.Folds {
        if (candidate.GroupID == groupID)
            last := i
    }
    fold.GroupID := groupID
    tableItem.Folds.InsertAt(last ? last + 1 : tableItem.Folds.Length + 1, fold)
    NormalizeFoldItemOrder(tableItem)
    return true
}
