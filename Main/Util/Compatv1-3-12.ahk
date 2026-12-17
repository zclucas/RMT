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
