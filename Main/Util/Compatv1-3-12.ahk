#Requires AutoHotkey v2.0

Compat13_UpgradeTargetWindowKeys(dir) {
    source := CfgSection(RmtPaths.Join(dir, "BGKeyFile.toml"), IniImport_Section())
    if (!source.Count)
        return false
    path := RmtPaths.Join(dir, "KeyDataFile.toml")
    root := Cfg_Load(path, true).Clone()
    section := IniImport_Section()
    keys := root[section] := Cfg_Seg(root, section).Clone()
    journal := root["TargetWindowKeyMigration"] := Cfg_Seg(root, "TargetWindowKeyMigration").Clone()
    renames := Map()
    next := 1
    dirty := false
    for serial, raw in source {
        if (!RegExMatch(serial, "^(.+?)(\d+)$", &match) || GetCommandKey(match[1]) != "后台按键")
            continue
        data := TryParseCommandData(raw)
        if (!IsObject(data))
            continue
        Compat13_FillDefaults(data, BGKeyData())
        data.Type := CmdEnumKeyAct(data.Type)
        data.OperationType := "目标窗口"
        target := journal.Get(serial, "")
        if (!keys.Has(target)) {
            while (keys.Has("按键" next))
                next += 1
            target := journal[serial] := "按键" next++
            data.SerialStr := target
            keys[target] := JSON.stringify(data, 0)
            dirty := true
        }
        renames[serial] := target
    }
    if (!renames.Count)
        return false
    for serial, target in renames.Clone() {
        number := RegExReplace(serial, "^.*?(?=\d+$)")
        canonical := "后台按键" number
        preferred := renames.Get(canonical, target)
        if (!renames.Has(canonical))
            renames[canonical] := preferred
        for alias in CommandLanguageIndex().Aliases.Get("后台按键", Map()) {
            if (!renames.Has(alias number))
                renames[alias number] := preferred
        }
    }
    ; 先写资源与迁移记录，失败重试时复用已分配的序号。
    if (dirty)
        Cfg_WriteRoot(root, path)
    rewrite := (macro) => Compat13_RewriteCommandRenames(macro, renames)
    rewritten := Compat_RewriteMacroFiles(dir, rewrite, Compat13_RewriteAllBranches, , , , rewrite)
    return dirty || rewritten
}

; 老库的序号各自独立。先持久化目标和对应关系，重试时保留已编辑的搜索。
Compat13_UpgradeSearchCommands(dir, checkedFiles := "") {
    if (!FileExist(RmtPaths.Join(dir, "SearchProFile.toml")) && !FileExist(RmtPaths.Join(dir, "SearchAllFile.toml")))
        return false
    section := IniImport_Section()
    path := RmtPaths.Join(dir, "SearchFile.toml")
    root := Cfg_Load(path, true).Clone()
    values := root[section] := Cfg_Seg(root, section).Clone()
    journal := root["SearchMigration"] := Cfg_Seg(root, "SearchMigration").Clone()
    renames := Map()
    next := 1
    dirty := false
    for stem, kind in Map("SearchProFile", "搜索Pro", "SearchAllFile", "搜索All") {
        for serial, raw in CfgSection(RmtPaths.Join(dir, stem ".toml"), section) {
            if (!RegExMatch(serial, "^(.+?)(\d+)$", &m) || GetCommandKey(m[1]) != kind)
                continue
            target := journal.Get(serial, "")
            if (target == "") {
                try data := JSON.parse(raw, , false)
                catch
                    continue
                if (Type(data) != "Object")
                    continue
                while (values.Has("搜索" next))
                    next += 1
                target := journal[serial] := "搜索" next++
                data.SearchMode := SearchModeValue(data, kind)
                data.SerialStr := target
                values[target] := JSON.stringify(data, 0)
                dirty := true
            }
            if (values.Has(target))
                renames[serial] := target
        }
    }
    if (!renames.Count)
        return false
    for serial, target in renames.Clone() {
        RegExMatch(serial, "^(.+?)(\d+)$", &m)
        kind := GetCommandKey(m[1])
        if (!renames.Has(kind m[2]))
            renames[kind m[2]] := target
        for alias in CommandLanguageIndex().Aliases.Get(kind, Map()) {
            if (!renames.Has(alias m[2]))
                renames[alias m[2]] := renames.Get(kind m[2], target)
        }
    }
    if (dirty)
        Cfg_WriteRoot(root, path)
    rewrite := (macro) => Compat13_RewriteCommandRenames(macro, renames)
    rewritten := Compat_RewriteMacroFiles(dir, rewrite, Compat13_RewriteAllBranches, , , , rewrite, dirty ? "" : checkedFiles)
    return dirty || rewritten
}
