#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn All, Off
if (A_Args.Length != 2 || !RegExMatch(A_Args[1], "^[a-z0-9-]+$"))
    ExitApp(2)
SetWorkingDir(A_ScriptDir "\..\..")
global TestRoot := A_WorkingDir "\Test\output\" A_Args[1] "\migration-" (A_PtrSize * 8)
if FileExist(TestRoot)
    ExitApp(2)
global RMT_VERSION := A_Args[2]
global TargetVersion := RmtRelease.Version(RMT_VERSION)
global Series := RegExReplace(RMT_VERSION, "F\d+$")
global PreviewSources := []
last := TargetVersion.preview ? TargetVersion.number - 1 : (Series == "1.3" ? 10 : 1)
loop last
    PreviewSources.Push(Series "F" A_Index)
global PreviousSource := PreviewSources.Length ? PreviewSources[-1] : "1.3"
global FutureVersion := TargetVersion.preview ? Series "F" (TargetVersion.number + 1) : Series ".1"
global LangKeyMap := Map(), LangValueMap := Map(), SettingSection := "UserSettings"
global SerialMap := Map()
global Cfg_Cache := Map()
global Cfg_BatchDepth := 0
global Cfg_BatchDirty := Map()
global Cfg_Dirty := Map()
global Cfg_LastWriteAt := 0
global Cfg_FirstDirtyAt := 0
global Cfg_PumpOn := false
global Cfg_PumpFn := 0
global CfgDebounceMs := 400
global CfgMaxDelayMs := 3000


global IniImportSkipNames := Map("docking_layout.ini",1,"config.ini",1)
global TomlUtil_Cache := Map()
global SettingFile := TestRoot "\settings.toml", ProjectRootDir := A_WorkingDir
global IPC_REC := Chr(2), IPC_ESC := Chr(3)
global IPC_SEP := Chr(1), MyWorkPool := ""

global RMTLogSysMinLevel := "", RMTLogChannelLevels := Map()
OnError((e,*) => (FileAppend(e.Message e.Stack,"*","UTF-8"),ExitApp(1)))
DirCreate(TestRoot)


global XAML_FontSizeBase := 15, XAML_FontSizeDefault := 15, XAML_FontSizeDelta := 0, XAML_FontWeight := 400, XAML_TextClarity := 1
global RMT_NOTIFY_NONE := 0, RMT_NOTIFY_TIP := 1, RMT_NOTIFY_POPUP := 2
global RMT_UiScalePresets := [80,90,100,110,120,130], LangDir := A_WorkingDir "\Lang"
global RMT_LV_INFO := "info", RMT_LV_WARN := "warn", RMT_LV_ERROR := "error", RMT_LV_DEBUG := "debug"


try {
    MySoftData := SoftData(), MainSoftData := MainConfig()
    CheckSearchMouseActions()
    CheckSameVersionSources()
    current := TestRoot "\app-only-current", setting := current "\Setting"
    DirCreate(setting)
    CfgWrite(RMT_VERSION,Compat_VersionFile(setting),"RMT","AppVersion")
    CfgFlushDir(setting)
    Assert(Compat_ReadVersion(setting) == "","application version is not a schema version")
    Assert(!Compat_StartupNeedsUpgrade(current),"current AppVersion-only settings must not prompt")
    Compat_UpgradeDir(setting,true)
    CfgWrite(PreviousSource,Compat_VersionFile(setting),"RMT","AppVersion")
    CfgFlushDir(setting)
    Assert(Compat_StartupNeedsUpgrade(current),"old application version still prompts")
    Compat_UpgradeInstalledSettings(current)
    Assert(!Compat_StartupNeedsUpgrade(current),"old AppVersion-only settings upgrade successfully")
    Assert(Compat_ReadVersion(setting) == Compat_CurrentVersion(),"successful upgrade stamps schema version")
    rejectedVersions := ["1.3.1", "1.3.2", "1.3.3", "1.3.5", "1.3.6", "1.3.7", "1.3.8", "1.3.9", "1.3.10", FutureVersion, "1.0.8"]
    acceptedVersions := ["1.0.9", "1.1", "1.1.1", "1.1.2", "1.2", "1.2.1", "1.2.2", PreviewSources*]
    if (Series == "1.3")
        acceptedVersions.Push("1.3", "1.3.4", "1.3.11", "1.3.12")
    else
        rejectedVersions.Push("1.3.4", "1.3.11", "1.3.12", "1.3F1", "1.3F7", "1.3F9")
    CheckVersionPolicy()
    for v in rejectedVersions {
        dir := TestRoot "\reject-" v
        DirCreate(dir)
        Compat_WriteVersion(dir, v)
        if (InStr(v, "F"))
            CfgWrite("AppVersion", Compat_VersionFile(dir), "RMT", "VersionKind")
        CfgFlushDir(dir)
        rejected := false
        try Compat_UpgradeDir(dir)
        catch as e {
            rejected := e.Message == GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。")
        }
        Assert(rejected && Compat_ReadVersion(dir) == v, "unsupported version " v)
    }
    for v in acceptedVersions {
        dir := TestRoot "\accept-" v
        DirCreate(dir)
        Compat_WriteVersion(dir, v)
        if RegExMatch(v, "^1\.[0-2](?:\.|$)")
            IniWrite("Archived", dir "\MainSettings.ini", "UserSettings", "CurSettingName")
        Compat_UpgradeDir(dir)
        Assert(Compat_ReadVersion(dir) == RMT_VERSION && Compat_UsesAppVersion(dir), "upgrade " v)
        Assert(!FileExist(dir "\MainSettings.ini"), "convert INI " v)
    }
    ; 1.0.9 使用数字类型，后续正式版使用中文类型，均以 MacroSerial 追踪目标。
    dir := TestRoot "\flat-ref"
    DirCreate(dir)
    for field, value in Map("ModeArr","1π1","SerialArr","42π17","ForbidArr","0π0","TriggerTypeArr","1π1",
        "MacroArr1","间隔_42","MacroArr2","间隔_17")
        IniWrite(value, dir "\MacroFile.ini", SettingSection, "SubMacro" field)
    for i, serial in ["17","42","-1","99",""] {
        key := i == 1 ? "SubMacro1" : "宏操作" i
        data := {SerialStr:key, MacroType:i == 1 ? 6 : "宏", CallType:1, Index:1, MacroSerial:serial, InsertCount:1}
        IniWrite(JSON.stringify(data,0), dir "\SubMacroFile.ini", SettingSection, key)
    }
    Compat_UpgradeDir(dir)
    for i, idx in [2,1,0,0,0] {
        data := TryParseCommandData(CfgRead(dir "\SubMacroFile.toml", SettingSection, "宏操作" i))
        expected := idx ? "SubMacro.Module1.Macro" idx : ""
        Assert(data.Serial == expected && data.Index == idx && data.CallType == "插入到当前宏", "legacy MacroSerial " i)
    }
    dir := TestRoot "\flat-ini"
    DirCreate(dir)
    FileAppend("[bad", dir "\junk.ini", "UTF-8-RAW")
    FileAppend("[bad", dir "\junkFile.ini", "UTF-8-RAW")
    IniWrite("1", dir "\MacroFile.ini", "UserSettings", "NormalModeArr")
    IniWrite("搜索_Search123,搜索Pro_Search123,文本处理_TextProcess456,RMT指令_显示菜单_3", dir "\MacroFile.ini", "UserSettings", "NormalMacroArr1")
    for stem in ["SearchFile", "SearchProFile"]
        IniWrite('{"SerialStr":"Search123"}', dir "\" stem ".ini", "UserSettings", "Search123")
    IniWrite('{"SerialStr":"TextProcess456","ProcessType":1}', dir "\TextProcessFile.ini", "UserSettings", "TextProcess456")
    Compat_UpgradeDir(dir)
    Assert(FileRead(dir "\junkFile.ini") == "[bad", "unknown file with File suffix is not a command library")
    Assert(FileRead(dir "\junk.ini") == "[bad" && !FileExist(dir "\junk.toml"), "foreign INI left alone")
    Assert(InStr(FileRead(dir "\MacroFile.toml","UTF-8"), "搜索123,搜索1,文本处理456"), "legacy command references")
    Assert(TryParseCommandData(CfgRead(dir "\SearchFile.toml", SettingSection, "搜索1")).SearchMode == 0, "INI legacy search mode")
    Assert(SearchModeValue({SerialStr:"搜索All8"}) == 1 && SearchModeValue({SerialStr:"搜索All8", SearchMode:0}) == 0, "legacy mode fallback")
    searchSources := [PreviousSource, RMT_VERSION]
    if (Series == "1.3")
        searchSources.Push("1.3.12")
    for source in searchSources {
        profile := TestRoot "\search-" source
        DirCreate(profile)
        Compat_WriteVersion(profile, source)
        if (source != "1.3.12")
            CfgWrite("AppVersion", Compat_VersionFile(profile), "RMT", "VersionKind")
        searchPath := profile "\SearchFile.toml"
        macroPath := profile "\MacroFile.toml"
        CfgWrite('{"SerialStr":"搜索1","SearchText":"original"}', searchPath, SettingSection, "搜索1")
        CfgWrite('{"SearchText":"搜索All1","TrueMacro":"搜索All1"}', profile "\SearchProFile.toml", SettingSection, "搜索Pro1")
        CfgWrite('{"SerialStr":"搜索All1","AllSaveName":"Hits","FalseMacro":"搜索Pro1"}', profile "\SearchAllFile.toml", SettingSection, "搜索All1")
        CfgWrite('{"SearchMode":1}', profile "\SearchProFile.toml", SettingSection, "搜索Pro2")
        CfgWrite("搜索1,🚫搜索Pro1,搜索All1,SearchAll1,搜索Pro2,搜索Combo1", macroPath, SettingSection, "Macro")
        CfgWrite("搜索All1", macroPath, SettingSection, "Breakpoints")
        CfgFlushDir(profile)
        Compat_UpgradeDir(profile)
        pro := CfgRead(searchPath, "SearchMigration", "搜索Pro1")
        allSerial := CfgRead(searchPath, "SearchMigration", "搜索All1")
        second := CfgRead(searchPath, "SearchMigration", "搜索Pro2")
        one := TryParseCommandData(CfgRead(searchPath, SettingSection, pro))
        many := TryParseCommandData(CfgRead(searchPath, SettingSection, allSerial))
        Assert(one.SerialStr == pro && one.SearchMode == 0 && one.SearchText == "搜索All1" && one.TrueMacro == allSerial, "single match and literal")
        Assert(many.SerialStr == allSerial && many.SearchMode == 1 && many.AllSaveName == "Hits" && many.FalseMacro == pro, "all matches array and branch")
        Assert(TryParseCommandData(CfgRead(searchPath, SettingSection, second)).SearchMode == 1, "explicit search mode")
        Assert(InStr(CfgRead(searchPath, SettingSection, "搜索1"), "original"), "preserve original search")
        Assert(CfgRead(macroPath, SettingSection, "Macro") == "搜索1,🚫" pro "," allSerial "," allSerial "," second ",搜索Combo1", "search references and alias")
        Assert(CfgRead(macroPath, SettingSection, "Breakpoints") == allSerial, "search breakpoint")
        before := FileRead(searchPath, "UTF-8")
        Compat_UpgradeDir(profile)
        Assert(FileRead(searchPath, "UTF-8") == before, "repeat search migration")
    }
    Assert(InStr(CfgRead(dir "\TextOpsFile.toml", "UserSettings", "文本处理456", ""), "LegacyTextProcess"), "legacy text resource")
    Assert(InStr(FileRead(dir "\RMTCMDFile.toml", "UTF-8"), "显示轮盘"), "legacy menu action")
    blocked := TestRoot "\blocked"
    DirCreate(blocked "\Setting\Old")
    CfgWrite(FutureVersion, Compat_VersionFile(blocked "\Setting\Old"), "RMT", "AppVersion")
    CfgFlushDir(blocked "\Setting\Old")
    rejected := false
    try Compat_UpgradeInstalledSettings(blocked)
    catch as e {
        rejected := e.Message == GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。")
    }
    Assert(rejected && !FileExist(Compat_VersionFile(blocked "\Setting")), "unsupported profile must abort staged upgrade")
    for target in ["Setting", "Setting\Old"] {
        base := TestRoot "\import-blocked-" A_Index
        sourceDir := base "\Setting"
        currentDir := base "\Current"
        backupDir := base "\SettingOld"
        DirCreate(sourceDir "\Old")
        DirCreate(currentDir)
        Compat_WriteVersion(base "\" target, "1.3.10")
        CfgFlushDir(base "\" target)
        rejected := false
        try Compat_ImportSettingsTree(sourceDir, currentDir, backupDir, "Old")
        catch CompatVersionError as e {
            rejected := e.Extra == base "\" target
        }
        Assert(rejected && !DirExist(backupDir) && DirExist(currentDir), "preflight " target)
    }
    ; 来回切换不累积重复记录，同大小的资源变化仍须备份。
    currentDir := TestRoot "\history\Setting"
    backupDir := TestRoot "\history\SettingOld"
    named := backupDir "\Manual-20261221000000-1-B"
    for dir in [currentDir, named] {
        DirCreate(dir "\Demo\Images")
        for part in [dir, dir "\Demo"] {
            Compat_WriteVersion(part, Compat_CurrentVersion())
            CfgWrite("Demo", part "\MainSettings.toml", "UserSettings", "CurSettingName")
            CfgFlushDir(part)
        }
        CfgWrite("Demo", dir "\MainSettings.toml", "UserSettings", "SettingArrStr")
        CfgWrite(0, dir "\MainSettings.toml", "UserSettings", "MacroTotalCount")
        CfgWrite(false, dir "\MainSettings.toml", "UserSettings", "IsReload")
        CfgFlushDir(dir)
        FileAppend(dir == named ? "B" : "A", dir "\Demo\Images\test.png", "UTF-8-RAW")
    }
    first := Compat_ImportSettingsTree(named, currentDir, backupDir, "Demo", , 0, true).Backup
    Assert(first != named && DirExist(first), "preserve A")
    for dest in [first, named, first, named] {
        ; 主窗在重启后清除重载标记，切换时需先刷盘再比较。
        CfgWrite(false, currentDir "\MainSettings.toml", "UserSettings", "IsReload")
        result := Compat_ImportSettingsTree(dest, currentDir, backupDir, "Demo", , 0, true)
        Assert(result.Backup == (dest == named ? first : named), "reuse A and B " result.Backup)
    }
    count := 0
    loop files, backupDir "\*", "D"
        count++
    Assert(count == 2, "no duplicate records")
    CfgWrite(false, currentDir "\MainSettings.toml", "UserSettings", "IsReload")
    FileDelete(currentDir "\Demo\Images\test.png")
    FileAppend("C", currentDir "\Demo\Images\test.png", "UTF-8-RAW")
    changed := Compat_ImportSettingsTree(first, currentDir, backupDir, "Demo", , 0, true).Backup
    Assert(FileRead(changed "\Demo\Images\test.png") == "C" && FileRead(named "\Demo\Images\test.png") == "B", "preserve edited resource and named backup")
    CfgWrite(false, currentDir "\MainSettings.toml", "UserSettings", "IsReload")
    migrated := Compat_ImportSettingsTree(named, currentDir, backupDir, "Demo").Backup
    Assert(migrated != first && DirExist(migrated) && DirExist(first), "migration keeps its own backup")
    synced := TestRoot "\synced-schema"
    DirCreate(synced "\Setting\备用方案")
    for dir in [synced "\Setting", synced "\Setting\备用方案"] {
        Compat_WriteVersion(dir, Compat_CurrentVersion())
        CfgWrite("1.3F4", Compat_VersionFile(dir), "RMT", "AppVersion")
        CfgFlushDir(dir)
    }
    Assert(!Compat_StartupNeedsUpgrade(synced), "an old build marker cannot re-trigger a current schema")
    legacyRoot := TestRoot "\legacy-root"
    DirCreate(legacyRoot "\Setting\静态配置")
    Compat_WriteVersion(legacyRoot "\Setting", Compat_CurrentVersion())
    IniWrite("Archived", legacyRoot "\Setting\静态配置\MainSettings.ini", "UserSettings", "CurSettingName")
    TomlUtil_Write(Map("table", [Map("id","Menu","symbol","Menu","name","轮盘","order",1)], "Menu", Map("ModuleOrder", ["Module1"]), "Menu.Module1", Map("MacroOrder", ["Macro1"]), "Menu.Module1.Macro1", Map("Macro", "间隔_123")), legacyRoot "\Setting\MacroFile.toml")
    Assert(Compat_StartupNeedsUpgrade(legacyRoot), "old root tables or INI must prompt")
    backup := Compat_UpgradeInstalledSettings(legacyRoot)
    Assert(FileExist(backup "\MacroFile.toml"), "old root data was backed up")
    Assert(Compat_ReadVersion(legacyRoot "\Setting\静态配置") == Compat_CurrentVersion(), "every recognized INI directory is upgraded")
    Assert(!Compat_StartupNeedsUpgrade(legacyRoot), "an accepted upgrade does not re-prompt for old root tables")
    Assert(!Compat_StartupNeedsUpgrade(legacyRoot), "a second startup check is also clean")
    legacy := TestRoot "\ini-with-app-marker"
    DirCreate(legacy)
    CfgWrite("1.3F4",Compat_VersionFile(legacy),"RMT","AppVersion")
    CfgFlushDir(legacy)
    IniWrite("Legacy",legacy "\MainSettings.ini","UserSettings","CurSettingName")
    Assert(Compat_ReadVersion(legacy) == "1.2.2","INI detection remains authoritative without ConfigVersion")
    CheckProfileOperations()
    CheckUpdateBackupReuse()
    CheckUpdateRollback()
    CheckMergeRollback()
    CheckLegacyMergeSource()
    CheckProfileSafety()
    CheckProfileValidation()
    CheckProfileConvenience()
    CheckBackupDisplayAndPackages()
    CheckCommandUpgrade()
    FileAppend("PASS","*")
} catch as err {
    FileAppend("FAIL " err.Message "`n" err.Stack,"*","UTF-8")
    ExitApp(1)
}
ExitApp(0)
Assert(ok,message) {
    if (!ok)
        throw Error(message)
}

CheckCommandUpgrade() {
    MySoftData.DataClassMap := Map("变量", VariableData, "抓图", ScreenShotData)
    Assert(GetBuiltinVarName("❖运行时句柄ID") == "运行时鼠标句柄", "F7 handle alias")
    data := VariableData()
    data.ToggleArr := [1, 1], data.OperaTypeArr := ["赋值", "赋值"]
    data.VariableArr := ["Code", "Count"], data.CopyVariableArr := ["007", "7"]
    data.DeleteProp("ValueTypeArr")
    RestoreCommandDefaults("变量", data)
    Assert(data.ValueTypeArr.Length == 2 && data.ValueTypeArr[2] == "", "F7 implicit assignment types")
    AiInstructionBuilder.Patch(data, Map("ValueTypeArr", ["str", "int"]))
    AiDirectNative.ValidateContext("变量", data)
    saved := JSON.stringify(CompactCommandData("变量", data), 0)
    restored := RestoreCommandDefaults("变量", JSON.parse(saved, , false))
    Assert(restored.ValueTypeArr[2] == "int" && TryGetAssignmentValue(&out, 0, 0,
        restored.CopyVariableArr[1], restored.ValueTypeArr[1]) && Type(out) == "String" && out == "007",
        "explicit assignment types survive roundtrip")
    data.ValueTypeArr := ["bad"]
    MustReject(() => AiDirectNative.ValidateContext("变量", data), "invalid assignment type")

    old := ScreenShotData(), old.ToClipboard := 1, old.ResultSaveName := "ShotPath"
    old := RestoreCommandDefaults("抓图", CompactCommandData("抓图", old))
    Assert(old.ToClipboard == 1 && old.ResultSaveName == "ShotPath", "F7 screenshot dual output")
    Assert(CustomVariableNameError("运行时剪切板") != "", "clipboard remains reserved for ordinary variables")
}

CheckProfileOperations() {
    global SettingFile
    RmtPaths.Root := TestRoot "\profiles"
    root := RmtPaths.App("Setting"), old := RmtPaths.App("SettingOld")
    SettingFile := root "\MainSettings.toml"
    DirCreate(root "\Demo\Images")
    DirCreate(root "\Demo2")
    manager := SettingMgrGui()
    manager.SettingList := ["Demo", "demo1"]
    Assert(manager._ProfileName("  Test  ") == "Test" && manager._SettingNameError("  Test  ") == ""
        && manager._SettingNameError("  demo  ") != "" && manager._SettingNameError(" Demo2 ") != ""
        && manager._SettingNameError("   ") != "", "normalize before validation and persistence")
    Assert(Compat_NextProfileName(root, ["Demo", "demo1"], "Demo") == "Demo3", "skip case aliases and unlisted directories")
    rejected := false
    try Compat_ImportProfilePackage("absent.rmt", root, old, "Demo2", , , false)
    catch as err
        rejected := err.Message == GetLang("配置名已存在")
    Assert(rejected && DirExist(root "\Demo2"), "no implicit overwrite")
    stage := RmtPaths.App("stage")
    DirCreate(stage)
    FileAppend("safe", root "\Demo2\existing.txt", "UTF-8-RAW")
    rejected := false
    try Compat_InstallStagedTree(stage, root "\Demo2", old "\unexpected", (*) => true, "")
    catch
        rejected := true
    Assert(rejected && FileRead(root "\Demo2\existing.txt") == "safe" && !DirExist(old "\unexpected"), "late directory conflict")
    FileDelete(root "\Demo2\existing.txt")
    DirDelete(root "\Demo2")
    for path in [root, root "\Demo"]
        Compat_WriteVersion(path, RMT_VERSION)
    CfgWrite("Demo", root "\Demo\MainSettings.toml", SettingSection, "CurSettingName")
    CfgWrite("Demo", SettingFile, SettingSection, "CurSettingName")
    CfgWrite("Demo", SettingFile, SettingSection, "SettingArrStr")
    CfgWrite(4, SettingFile, SettingSection, "MacroTotalCount")
    CfgFlushDir(root)
    MySoftData.MacroTotalCount := 27
    backup := RmtUpdate.BackupCurrentConfig((*) => true, "Before")
    Assert(ReadMacroTotalCount(backup "\MainSettings.toml") == 27, "named backup includes live count")
    missing := root "\Demo\Images\missing.png"
    cmd := backup "\Demo\Search.toml"
    CfgWrite(JSON.stringify({SearchImagePath: missing}, 0), cmd, SettingSection, "搜索1")
    CfgFlushDir(backup "\Demo")
    FileAppend("current", missing, "UTF-8-RAW")
    sig := Compat_SourceStamp(backup)
    for file in [cmd, backup "\Demo\UIPanelCustom_Normal.Module1.json", backup "\Demo\Images\new.png"] {
        FileAppend(" ", file, "UTF-8-RAW")
        Assert(!(Compat_SourceStamp(backup) == sig), "detect changed source " file)
        sig := Compat_SourceStamp(backup)
    }
    FileDelete(backup "\Demo\Images\new.png")
    rejected := false
    try Compat_ImportSettingsTree(backup, root, old, "Demo", , 0, false, sig)
    catch as err
        rejected := err.Message == GetLang("来源配置已变化，请重新选择。")
    Assert(rejected && FileExist(missing), "stale migration preview must not install")
    check := RmtPaths.App("Preview")
    DirCopy(backup, check)
    Assert(Compat_SourceStamp(check) == Compat_SourceStamp(backup), "unchanged copy matches preview")
    Assert(Compat_ImportSettingsTree(check, RmtPaths.App("Imported"), old, "Demo", , 0, false, Compat_SourceStamp(check)).Selected == "Demo",
        "unchanged migration may proceed")
    MySoftData.MacroTotalCount := 35
    before := Compat_SourceStamp(root)
    result := Compat_ImportSettingsTree(backup, root, old, "Demo", , 0, true, "", (*) => false)
    Assert(!result && Compat_SourceStamp(root) == before, "cancel missing image restore leaves current untouched")
    result := Compat_ImportSettingsTree(backup, root, old, "Demo", , 0, true, "", (paths) => paths.Has(missing))
    Assert(result && !FileExist(missing) && FileRead(result.Backup "\Demo\Images\missing.png") == "current", "never borrow current image")
    Assert(ReadMacroTotalCount(result.Backup "\MainSettings.toml") == 35 && result.MacroTotalCount == 27, "restore preserves separate counts")
    Assert(JSON.parse(CfgRead(root "\Demo\Search.toml", SettingSection, "搜索1"), , false).SearchImagePath == missing, "keep missing reference")
}

CheckSearchMouseActions() {
    for cmd in ["搜索", "搜索Pro", "搜索Combo", "搜索All"] {
        for pair in [[3, "移动至目标点击1次"], ["4", "移动至目标点击2次"], ["移动至目标点击", "移动至目标点击1次"],
            ["移动至目标右键点击1次", "移动并右击"], ["后台鼠标至目标双击", "移动至目标点击2次"],
            ["后台鼠标至目标点击", "移动并左击"], ["Move & Click", "移动至目标点击1次"],
            ["移动并左击", "移动并左击"], ["仅移动", "仅移动"], ["无动作", "无动作"]] {
            data := {MouseActionType:pair[1], ClickCount:3, SearchType:"屏幕图片", SearchTargetArr:[]}
            CmdEnumNorm(cmd, data)
            Assert(data.MouseActionType == pair[2] && data.ClickCount == 3, cmd " mouse action " pair[1])
        }
    }
    try CmdEnumMouseAct("unknown", true)
    catch ValueError
        return
    throw Error("unknown mouse action accepted")
}

CheckVersionPolicy() {
    global RMT_VERSION
    original := RMT_VERSION
    try {
        for row in [
            ["1.3F10", ["1.2.2", "1.3F1", "1.3F6", "1.3F7", "1.3F8", "1.3F9", "1.3F10"], ["1.3F0", "1.3F11", "1.3", "1.2F9"]],
            ["1.3", ["1.2", "1.2.2", "1.3F1", "1.3F6", "1.3F7", "1.3F10", "1.3"], ["1.3F0", "1.2F8", "1.4F1"]],
            ["1.4F1", ["1.3", "1.4F1"], ["1.3F10", "1.4F0", "1.4F2", "1.4"]],
            ["1.4F4", ["1.2", "1.3", "1.4F1", "1.4F2", "1.4F3"], ["1.2F1", "1.3F9", "1.4F5"]],
            ["1.4", ["1.3", "1.4F1", "1.4F10"], ["1.3F10", "1.5F1"]]
        ] {
            RMT_VERSION := row[1]
            for v in row[2]
                Assert(Compat_SupportedVersion(v), "accept " v " -> " RMT_VERSION)
            for v in row[3]
                Assert(!Compat_SupportedVersion(v), "reject " v " -> " RMT_VERSION)
        }
    } finally {
        RMT_VERSION := original
    }
}

CheckPreviewSources() {
    global TestRoot, SettingSection, RMT_VERSION
    formats := Map("1.3F1", "1.3", "1.3F2", "1.3", "1.3F3", "1.3.4",
        "1.3F4", "1.3.11", "1.3F5", "1.3.11", "1.3F6", "1.3.11", "1.3F7", "1.3.12")
    for version in PreviewSources {
        root := TestRoot "\preview-" version
        source := root "\RMTv" version, dst := root "\Current\Setting"
        src := source "\Setting"
        DirCreate(src "\Old")
        DirCreate(dst "\Current")
        FileAppend("stub", source "\RMT.exe", "UTF-8-RAW")
        for dir, name in Map(src, "Old", dst, "Current") {
            for path in [dir, dir "\" name] {
                if name == "Current"
                    Compat_WriteVersion(path, RMT_VERSION)
                else if path != src || !RegExMatch(version, "^1\.3F[1-4]$") {
                    Compat_WriteVersion(path, formats.Get(version, version))
                    CfgWrite(version, Compat_VersionFile(path), "RMT", "AppVersion")
                    if !formats.Has(version)
                        CfgWrite("AppVersion", Compat_VersionFile(path), "RMT", "VersionKind")
                }
                CfgWrite(name, path "\MainSettings.toml", SettingSection, "CurSettingName")
                CfgWrite(name, path "\MainSettings.toml", SettingSection, "SettingArrStr")
                CfgFlushDir(path)
            }
        }
        CfgWrite('{"SerialStr":"运行1","Target":"sample.exe","Mode":"等待+输入输出","Option":"默认","SaveNameArr":["","Result",""],"StdIn":"sample","Encoding":{"In":"UTF-8","Out":"UTF-8","Err":"UTF-8"}}', src "\Old\RunFile.toml", SettingSection, "运行1")
        ; F1～F4 初次安装没有根版本清单，宏按触发类型分表。普通运行和运行 Pro 可同号。
        early := RegExMatch(version, "^1\.3F[1-4]$")
        if early {
            CfgWrite('{"SerialStr":"运行Pro1","Target":"other.exe","Mode":"等待+返回值","SaveNameArr":["ExitCode"]}', src "\Old\RunFile.toml", SettingSection, "运行Pro1")
            TomlUtil_Write(Map("table", [Map("id","String","symbol","String","name","字符串","order",1)],
                "String", Map("ModuleOrder", ["Module1"]), "String.Module1", Map("MacroOrder", ["Macro1"]),
                "String.Module1.Macro1", Map("TK", ":?*:AA", "Macro", "运行1,运行Pro1")), src "\Old\MacroFile.toml")
            ; 首次安装尚未导出时，方案清单只有格式号。
            CfgDelete(Compat_VersionFile(src "\Old"), "RMT", "AppVersion")
            CfgFlushDir(src "\Old")
            Assert(RmtSettingsHistory.Inspect(src).Marker == (version == "1.3F2" ? "1.3F1" : version), "schema only " version)
            CfgWrite(version, Compat_VersionFile(src "\Old"), "RMT", "AppVersion")
        }
        CfgFlushDir(src "\Old")
        Assert(RmtSettingsHistory.Inspect(src).Marker == version, "manual preview identification " version)
        stamp := Compat_SourceStamp(src)
        rows := RmtSettingsHistory.Sources(root "\Current", root "\registry")
        Assert(rows.Length == 1 && rows[1].Version == version && rows[1].Path == src, "preview source list " version)
        Assert(!RmtSettingsHistory.Source(source, "1.3F0", &absent), "unsupported installation")
        result := Compat_ImportSettingsTree(src, dst, root "\Current\SettingOld", "Current", , 0, false, stamp)
        Assert(result.Selected == "Old" && Compat_SourceStamp(src) == stamp && DirExist(result.Backup "\Current"), "preview backup " version)
        Assert(Compat_ReadVersion(dst "\Old") == RMT_VERSION && Compat_UsesAppVersion(dst "\Old"), "preview version " version)
        runFile := dst "\Old\RunFile.toml"
        CfgInvalidate(runFile)
        data := TryParseCommandData(CfgRead(runFile, SettingSection, "运行1"))
        Assert(data.StdIn == "sample" && data.SaveNameArr[1] == "" && data.SaveNameArr[2] == "Result" && data.SaveNameArr[3] == "", "run outputs " version)
        if early {
            Assert(!Compat_StartupNeedsUpgrade(root "\Current"), "preview tables already merged " version)
            macro := TomlUtil_Read(dst "\Old\MacroFile.toml")
            item := TomlUtil_Table(macro, "String.Module1.Macro1")
            Assert(TomlUtil_Str(item, "TriggerSource") == "String" && TomlUtil_Str(item, "TK") == ":?*:AA", "trigger " version)
            Assert(TomlUtil_Str(item, "Macro") == "运行1,运行2", "run collision " version)
            pro := TryParseCommandData(CfgRead(runFile, SettingSection, "运行2"))
            Assert(pro.SerialStr == "运行2" && pro.Target == "other.exe" && pro.SaveNameArr[1] == "ExitCode", "run pro data " version)
            Assert(!Compat_UpgradeDir(dst "\Old"), "repeat preview conversion " version)
        }
        Compat_WriteVersion(src, "1.3.12")
        CfgWrite("AppVersion", Compat_VersionFile(src), "RMT", "VersionKind")
        CfgFlushDir(src)
        Assert(!!Compat_CheckVersion(src, true) == (Series != "1.3"), "marked stable version must not be interpreted as F7")
    }
}

CheckSameVersionSources() {
    global TestRoot, SettingSection, RMT_VERSION
    root := TestRoot "\same-version"
    registry := root "\registry"
    for name in ["A", "B", "Newer"] {
        app := root "\" name
        setting := app "\Setting"
        DirCreate(setting "\" name)
        FileAppend("stub", app "\RMT.exe", "UTF-8-RAW")
        for dir in [setting, setting "\" name] {
            Compat_WriteVersion(dir, name == "Newer" ? FutureVersion : RMT_VERSION)
            CfgWrite(name, dir "\MainSettings.toml", SettingSection, "CurSettingName")
            CfgWrite(name, dir "\MainSettings.toml", SettingSection, "SettingArrStr")
            CfgFlushDir(dir)
        }
    }
    for dest, source in Map("A", "B", "B", "A") {
        rows := RmtSettingsHistory.Sources(root "\" dest, registry)
        Assert(rows.Length == 1 && rows[1].Path == root "\" source "\Setting", "same-version sibling " source)
        RmtSettingsHistory.Register(root "\" source, registry)
        rows := RmtSettingsHistory.Sources(root "\" dest, registry)
        Assert(rows.Length == 1 && rows[1].Version == RMT_VERSION, "registered same-version source " source)
        Assert(RmtSettingsHistory.Source(root "\" source, rows[1].Version, &absent), "recheck migration source")
        Assert(!RmtSettingsHistory.Source(root "\" source, FutureVersion, &absent), "reject newer installation")
    }
    CheckPreviewSources()
    src := root "\B\Setting", dst := root "\A\Setting"
    stamp := Compat_SourceStamp(src)
    result := Compat_ImportSettingsTree(src, dst, root "\A\SettingOld", "A", , 0, false, stamp)
    Assert(result.Selected == "B" && FileExist(dst "\B\MainSettings.toml"), "migrate B into A")
    Assert(Compat_SourceStamp(src) == stamp && FileExist(result.Backup "\A\MainSettings.toml"), "keep B intact and back up A")
}

CheckUpdateBackupReuse() {
    global TestRoot, SettingSection
    for scenario in ["same", "changed", "manual"] {
        root := TestRoot "\upgrade-" scenario
        current := root "\Setting"
        DirCreate(current "\Demo")
        for dir in [current, current "\Demo"] {
            Compat_WriteVersion(dir, PreviousSource)
            CfgWrite("AppVersion", Compat_VersionFile(dir), "RMT", "VersionKind")
            CfgWrite("Demo", dir "\MainSettings.toml", SettingSection, "CurSettingName")
            CfgWrite("Demo", dir "\MainSettings.toml", SettingSection, "SettingArrStr")
            CfgFlushDir(dir)
        }
        FileAppend("A", current "\Demo\data.txt", "UTF-8-RAW")
        old := root "\SettingOld"
        DirCreate(old)
        saved := old (scenario == "manual" ? "\Manual-20261229121314-1-Test" : "\Update-" PreviousSource "-20261229121314-1234-123456")
        DirCopy(current, saved)
        if (scenario == "changed") {
            output := FileOpen(current "\Demo\data.txt", "w", "UTF-8-RAW")
            output.Write("B")
            output.Close()
        }
        backup := Compat_UpgradeInstalledSettings(root)
        count := 0
        loop files, old "\*", "D"
            count++
        Assert(FileRead(saved "\Demo\data.txt") == "A" && !Compat_StartupNeedsUpgrade(root), "retain update snapshot " scenario)
        if (scenario == "same")
            Assert(backup == saved && count == 1, "one backup after replacement and upgrade")
        else
            Assert(backup != saved && count == 2 && FileRead(backup "\Demo\data.txt") == (scenario == "changed" ? "B" : "A"), "independent upgrade " scenario)
    }
}

CheckUpdateRollback() {
    global TestRoot, RMT_VERSION
    root := TestRoot "\rollback"
    DirCreate(root "\Thread")
    program := root "\RMT.exe"
    FileAppend("installed", program, "UTF-8-RAW")
    Assert(!RmtUpdate.PreviousAt(root, program), "no rollback for clean install")
    name := "Update-" PreviousSource "-20261229121314-1234-123456"
    for folder in [name, "Update-1.2.2-20261228121314-1-2", "Update-" RMT_VERSION "-20261230121314-1-2", "Manual-20261230121314-1-Test"] {
        path := root "\SettingOld\" folder
        DirCreate(path)
        FileAppend("[UserSettings]", path "\MainSettings.toml", "UTF-8-RAW")
    }
    old := RmtUpdate.PreviousAt(root, program)
    Assert(old.Dir == "" && old.Config == name && old.Version == PreviousSource, "legacy update settings only")
    FileAppend("updater", root "\Thread\Update.exe", "UTF-8-RAW")
    stageName := ".rmt-update-0123456789abcdef0123456789abcdef"
    stage := root "\" stageName
    DirCreate(stage "\backup")
    FileAppend("old", stage "\backup\RMT.exe", "UTF-8-RAW")
    record := {From:PreviousSource, To:RMT_VERSION, Config:name, Original:"RMT.exe", Installed:RmtPaths.FileSha256(program)}
    FileAppend(JSON.stringify(record, 0), stage "\previous.json", "UTF-8")
    Assert(RmtUpdate.PreviousAt(root, program).Dir == stageName, "full rollback takes priority")
    FileAppend("changed", program)
    Assert(RmtUpdate.PreviousAt(root, program).Dir == "", "mismatched program never triggers automatic rollback")
}

CheckMergeRollback() {
    global MacroFile, SerialMap
    RmtPaths.Root := TestRoot "\merge"
    MySoftData.CurSettingName := "Target"
    dest := RmtPaths.Profile("Target"), source := RmtPaths.Profile("Source")
    DirCreate(dest)
    DirCreate(source "\Images")
    FileAppend("source", source "\Images\icon.png", "UTF-8-RAW")
    MacroFile := dest "\MacroFile.toml"
    table := TableItem()
    table.ID := table.Symbol := "Normal"
    table.Name := "Normal"
    fold := MacroFold()
    fold.ID := "Normal.Module1"
    table.Folds.Push(fold)
    MySoftData.TableInfo := [table]
    RebuildTableLocator()
    Assert(SaveAllTableItemInfo([table]), "create original table")
    before := FileRead(MacroFile, "UTF-8")
    item := MergeTreeNode()
    item.TabIndex := 1
    item.GroupData := {MacroGroupOrder:["g1"], MacroGroupSerial:1, MacroGroups:Map("g1", "Imported")}
    item.Serial := "Normal.Module1.Macro1"
    item.SourceFold := fold.Clone()
    item.SourceFold.Kind := "Panel"
    item.ModuleName := "Panel"
    plan := Map("g1", {ID:"", Name:"Imported"})
    panel := source "\UIPanelCustom_Normal.Module1.json"
    FileAppend("invalid", panel, "UTF-8-RAW")
    SerialMap := Map()
    failed := false
    try MergeUtil.ExecuteMerge([item], "Source", source, plan)
    catch as err
        failed := InStr(err.Message, GetLang("无效的打包文件格式"))
    Assert(failed && !FileExist(dest "\Images\icon.png") && !SerialMap.Count, "invalid panel rolls back files and counters")
    FileDelete(panel)
    item.SourceFold.Kind := "Trigger"
    dataFile := dest "\Input.toml"
    MySoftData.DataFileMap["输入"] := dataFile
    CfgWrite("original", dataFile, SettingSection, "输入1")
    CfgWrite(JSON.stringify({SerialStr:"输入7", SaveName:"GoodName"}, 0), source "\Input.toml", SettingSection, "输入7")
    CfgFlushDir(dest)
    CfgFlushDir(source)
    Assert(!MergeUtil.ExtractResourceSerials("间隔_3000").Length, "inline interval does not require a file")
    CfgWrite(JSON.stringify({SerialStr:"输入8", TrueMacro:"输入1"}, 0), source "\Input.toml", SettingSection, "输入8")
    CfgFlushDir(source)
    MustReject(() => MergeUtil.CollectSourceConfigs(source, Map("输入8", ""), true), "nested missing command")
    item.ResourceSerials := ["输入7"]
    item.MacroStr := "输入7"
    oldData := FileRead(dataFile, "UTF-8")
    missing := item.Clone()
    missing.ResourceSerials := ["输入1"]
    missing.MacroStr := "输入1"
    MustReject(() => MergeUtil.ExecuteMerge([missing], "Source", source, plan), "missing command must not bind to local serial")
    MustReject(() => ShareExportUtil.ExportChecked([missing], source, TestRoot "\Incomplete"), "cannot share incomplete command")
    Assert(!table.Items.Length && !SerialMap.Count && FileRead(dataFile, "UTF-8") == oldData, "missing command leaves local data intact")
    Assert(MergeUtil.PreviewSerialReplaceMap([item], source)["输入7"] == "输入2" && !SerialMap.Count, "preview does not allocate")
    failed := false
    try MergeUtil.ExecuteMerge([item], "Source", source, plan)
    catch as err
        failed := err is PropertyError
    CfgFlushAll()
    Assert(failed && FileRead(dataFile, "UTF-8") == oldData && !table.Items.Length && !SerialMap.Count, "command save error rolls back dirty cache")
    CfgWrite(JSON.stringify({SerialStr:"输入7", Type:"弹窗", SaveName:"GoodName"}, 0), source "\Input.toml", SettingSection, "输入7")
    CfgFlushDir(source)
    valid := CfgRead(source "\Input.toml", SettingSection, "输入7")
    CfgWrite("{", source "\Input.toml", SettingSection, "输入7")
    CfgFlushDir(source)
    failed := false
    try MergeUtil.ExecuteMerge([item], "Source", source, plan)
    catch as err
        failed := InStr(err.Message, "输入7")
    Assert(failed && !table.Items.Length && !SerialMap.Count, "malformed source command cannot silently use defaults")
    CfgWrite(valid, source "\Input.toml", SettingSection, "输入7")
    CfgFlushDir(source)
    dataLock := FileOpen(dataFile, "r-d")
    failed := false
    try MergeUtil.ExecuteMerge([item], "Source", source, plan)
    catch as err
        failed := err is OSError
    finally dataLock.Close()
    CfgFlushAll()
    Assert(failed && FileRead(dataFile, "UTF-8") == oldData && !table.Items.Length && !SerialMap.Count
        && !FileExist(dest "\Images\icon.png"), "command file locked during flush")
    loop files, dest "\*.tmp", "F"
        throw Error("temporary file left behind " A_LoopFileName)
    lock := FileOpen(MacroFile, "r-d")
    failed := false
    try MergeUtil.ExecuteMerge([item], "Source", source, plan)
    catch as err {
        failed := InStr(err.Message, "MoveFileExW") || InStr(err.What, "MoveFileExW")
        if !failed
            throw err
    }
    finally lock.Close()
    CfgFlushAll()
    Assert(failed && FileRead(MacroFile, "UTF-8") == before && FileRead(dataFile, "UTF-8") == oldData, "macro write failure rolls back commands")
    Assert(!SerialMap.Count && !table.Items.Length && table.Folds.Length == 1 && MySoftData.MacroGroups.Count == 1
        && !FileExist(dest "\Images\icon.png"), "failed commit publishes nothing")
    refs := RmtPaths.PathMap()
    MergeUtil.CollectImages(refs, source, {SearchTargetArr:[{SearchImagePath:"Images\icon.png"}]})
    Assert(refs.Has(source "\Images\icon.png"), "relative search image in nested target")
    FileAppend("unused", source "\Images\private.png", "UTF-8-RAW")
    item.Options := {IcoPath:source "\Images\icon.png"}
    exportDir := TestRoot "\Selected"
    ShareExportUtil.ExportChecked([item], source, exportDir)
    Assert(FileExist(exportDir "\Images\icon.png") && !FileExist(exportDir "\Images\private.png"), "only selected resources exported")
    built := ShareExportUtil._BuildPackage([item], source, "Selected", (*) => true)
    Assert(FileExist(built.Path), "partial package built")
    pack := TestRoot "\selected.rmt"
    FolderPackager.PackFolder(exportDir, pack)
    Compat_ImportProfilePackage(pack, RmtPaths.App("Setting"), RmtPaths.App("SettingOld"), "Shared")
    shared := RmtPaths.Profile("Shared")
    macro := TomlUtil_Table(TomlUtil_Read(shared "\MacroFile.toml"), item.Serial)
    Assert(TomlUtil_Str(macro, "IcoPath") == shared "\Images\icon.png", "import binds icon to installed copy")
    result := MergeUtil.ExecuteMerge([item], "Source", source, plan)
    Assert(FileExist(dest "\Images\icon.png") && !FileExist(dest "\Images\private.png"), "only selected resources merged")
    restored := {}
    LoadMacroGroups(TomlUtil_Read(MacroFile), restored)
    Assert(restored.MacroGroups.Get("g2", "") == "Imported" && table.Folds[2].GroupID == "g2", "persist new group with macro")
    Assert(result.ModuleCount == 1 && table.Items.Length == 1 && table.Folds.Length == 2 && MySoftData.MacroGroups.Count == 2, "retry once")
    Assert(CfgRead(dataFile, SettingSection, "输入1") == "original" && CfgRead(dataFile, SettingSection, "输入2") != ""
        && table.Items[1].Macro == "输入2", "old resource preserved and new reference committed")
}

CheckLegacyMergeSource() {
    ; 直接走配置管理的本地预览路径；无窗口时只建数据树。
    source := RmtPaths.Profile("Legacy122")
    DirCreate(source)
    ini := source "\MacroFile.ini"
    for symbol in ["Normal", "Menu", "UI", "SubMacro", "Replace"] {
        IniWrite("1", ini, "UserSettings", symbol "ModeArr")
        IniWrite(symbol, ini, "UserSettings", symbol "RemarkArr")
        IniWrite("间隔_122", ini, "UserSettings", symbol "MacroArr1")
    }
    stamp := Compat_SourceStamp(source)
    wizard := ConfigMergeGui()
    wizard.SourceType := "local"
    wizard.SourceName := "Legacy122"
    try {
        wizard.LoadLocalSourceConfig(source)
        stage := wizard.SourcePath
        Assert(stage != source && Compat_ReadVersion(stage) == RMT_VERSION, "upgrade legacy copy")
        root := wizard.TreeRoot
        Assert(root.GroupData.MacroGroups.Count == 1, "no target groups in legacy source")
        items := Map()
        for tab in root.Children {
            for node in tab.Children {
                for item in node.Children
                    items[item.Remark] := item
            }
        }
        Assert(items.Count == 5 && items["Menu"].SourceFold.Kind == "Wheel" && items["UI"].SourceFold.Kind == "Panel"
            && items["Replace"].SourceFold.Kind == "Replace" && items["SubMacro"].Options.TriggerSource == "SubMacro",
            "merge all legacy macro categories")
    } finally wizard.CleanupSource()
    Assert(!DirExist(stage) && FileExist(ini) && Compat_SourceStamp(source) == stamp, "cancel preserves legacy INI")
}


CheckProfileSafety() {
    global SettingFile
    RmtPaths.Root := TestRoot "\archive"
    root := RmtPaths.App("Setting"), old := RmtPaths.App("SettingOld")
    SettingFile := root "\MainSettings.toml"
    MySoftData.CurSettingName := "Active"
    MainSoftData.SettingArrStr := "ActiveπPlayer"
    MySoftData.MacroTotalCount := 1234
    active := root "\Active", player := root "\Player"
    for dir in [root, active, player] {
        DirCreate(dir)
        Compat_WriteVersion(dir, RMT_VERSION)
        CfgWrite("keep", dir "\MainSettings.toml", SettingSection, "Other")
        CfgFlushDir(dir)
    }
    CfgWrite("Active", SettingFile, SettingSection, "CurSettingName")
    CfgWrite(MainSoftData.SettingArrStr, SettingFile, SettingSection, "SettingArrStr")
    DirCreate(player "\Images")
    FileAppend("original", player "\Images\test.png", "UTF-8-RAW")
    FileAppend("notes", player "\notes.md", "UTF-8-RAW")
    CfgWrite(JSON.stringify({SearchImagePath:player "\Images\test.png"}, 0), player "\Search.toml", SettingSection, "搜索1")
    CfgFlushDir(player)
    activeStamp := Compat_SourceStamp(active)
    tree := RmtUpdate.BackupCurrentConfig((*) => true, "Snapshot")
    rows := RmtSettingsHistory.Backups()
    Assert(rows.Length == 1 && rows[1].Count == 2 && rows[1].Selected == "Active" && rows[1].Manual, "tree metadata")
    treeStamp := Compat_SourceStamp(tree)
    packageDir := RmtPaths.App("package"), package := RmtPaths.App("Player.rmt")
    DirCreate(packageDir)
    FileAppend("replacement", packageDir "\notes.md", "UTF-8-RAW")
    CfgWrite("incoming", packageDir "\MainSettings.toml", SettingSection, "Other")
    FolderPackager.PackFolder(packageDir, package)
    stale := RmtSettingsHistory.TargetStamp("Player")
    FileAppend("edits", player "\late.txt", "UTF-8-RAW")
    MustReject(() => RmtSettingsHistory.DeleteProfile("Player", stale), "deleted target changed during confirmation")
    MustReject(() => Compat_ImportProfilePackage(package, root, old, "Player", , , true, stale), "overwrite target changed during confirmation")
    MustReject(() => Compat_ImportProfilePackage(package, root, old, "Player", , , true, false), "target appeared during confirmation")
    Assert(FileRead(player "\late.txt") == "edits", "late edit preserved")
    playerStamp := Compat_SourceStamp(player)
    expected := FileRead(SettingFile, "UTF-8")
    MustReject(() => RmtSettingsHistory.DeleteProfile("active"), "cannot delete active")
    MustReject(() => RmtSettingsHistory.DeleteProfile("..\Active"), "cannot escape profile root")
    lock := FileOpen(SettingFile, "r-d")
    try MustReject(() => RmtSettingsHistory.DeleteProfile("Player"), "delete fails if list is locked")
    finally lock.Close()
    Assert(Compat_SourceStamp(player) == playerStamp && FileRead(SettingFile, "UTF-8") == expected
        && MainSoftData.SettingArrStr == "ActiveπPlayer", "failed deletion moves original back")
    manager := SettingMgrGui()
    MustReject(() => manager._SelectProfileForReload("Missing"), "cannot load missing profile")
    lock := FileOpen(SettingFile, "r-d")
    try {
        MustReject(() => Compat_ImportProfilePackage(package, root, old, "Player",
            ObjBindMethod(manager, "_SelectProfileForReload", "Player", MainSoftData.SettingArrStr), , true, playerStamp), "failed import commit")
        MustReject(() => Compat_TransferProfile(RmtPaths.App(), "Player", "Copy",
            ObjBindMethod(manager, "_RegisterCopy", "Copy")), "failed copy commit")
        MustReject(() => Compat_RenameProfile(RmtPaths.App(), "Player", "Renamed",
            ObjBindMethod(manager, "_SelectProfileForReload", "Renamed", "ActiveπRenamed")), "failed rename commit")
    } finally lock.Close()
    Assert(Compat_SourceStamp(player) == playerStamp && !DirExist(root "\Copy") && !DirExist(root "\Renamed")
        && MySoftData.CurSettingName == "Active" && FileRead(SettingFile, "UTF-8") == expected, "failed operations preserve originals")
    staged := Compat_StagePaths(old).Stage
    DirCopy(player, staged)
    MustReject(() => Compat_InstallProfile(staged, player, old, "Player", () => FailAfterProfileWrite(player), player), "verify fails with dirty files")
    CfgFlushAll()
    Assert(Compat_SourceStamp(player) == playerStamp && CfgRead(player "\MainSettings.toml", SettingSection, "Other") == "keep",
        "deferred writes from failed installation never touch restored originals")
    Compat_ClearStage(staged)
    Compat_ImportProfilePackage(package, root, old, "Player", , , true, playerStamp)
    Assert(FileRead(player "\notes.md") == "replacement" && FileRead(player "\late.txt") == "edits", "overwrite preserves unrelated files")
    Assert(!FileExist(player "\Search.toml") && !FileExist(player "\Images\test.png"), "overwrite cannot inherit old resources")
    found := false
    loop files, old "\Single-Profile-*", "D" {
        if Compat_SourceStamp(A_LoopFileFullPath "\Player") == playerStamp
            found := true
    }
    Assert(found, "overwrite preserves previous files")
    deleted := RmtSettingsHistory.DeleteProfile("Player")
    Assert(!DirExist(player) && FileRead(deleted "\Player\notes.md") == "replacement"
        && MainSoftData.SettingArrStr == "Active" && CfgRead(SettingFile, SettingSection, "SettingArrStr") == "Active", "delete commits list")
    Assert(Compat_SourceStamp(active) == activeStamp && Compat_SourceStamp(tree) == treeStamp
        && ReadMacroTotalCount(SettingFile) == 1234 && CfgRead(SettingFile, SettingSection, "Other") == "keep", "other data untouched")
    Compat_TransferProfile(RmtPaths.App(), "Active", "Copy", ObjBindMethod(manager, "_RegisterCopy", "Copy"))
    Assert(MainSoftData.SettingArrStr == "ActiveπCopy" && MySoftData.CurSettingName == "Active", "copy does not switch")
    manager._SelectProfileForReload("Copy")
    Assert(CfgRead(SettingFile, SettingSection, "CurSettingName") == "Copy", "switch commits current profile")
    Compat_RenameProfile(RmtPaths.App(), "Copy", "Renamed", ObjBindMethod(manager, "_SelectProfileForReload", "Renamed", "ActiveπRenamed"))
    Assert(DirExist(root "\Renamed") && !DirExist(root "\Copy") && MySoftData.CurSettingName == "Renamed"
        && CfgRead(SettingFile, SettingSection, "SettingArrStr") == "ActiveπRenamed", "rename commits name and list")
    manager._busy := true
    Assert(manager._RunAction("_ProfileName", "Player") == "", "nested profile operations blocked")
    manager._busy := false
    Assert(manager._RunAction("_ProfileName", " Player ") == "Player" && !manager._busy, "operation lock released")
    rows := RmtSettingsHistory.Backups()
    Assert(rows.Length == 1 && rows[1].Path == tree, "only whole backups shown")
    history := manager._PickerContent(rows, true, "History").ToString()
    Assert(InStr(history, "BtnAdd") && InStr(history, "BtnLoad") && !InStr(history, "BtnExtract")
        && InStr(history, "BtnDeleteBackup") && !InStr(history, "BtnRestore"), "minimal backup actions")
    for xml in [history, manager._PickerContent([], true, "History").ToString()] {
        doc := ComObject("Msxml2.DOMDocument.6.0")
        Assert(doc.loadXML('<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">'
            xml '</Grid>'), "invalid backup XAML " doc.parseError.reason)
    }
}

CheckProfileValidation() {
    global SettingFile
    RmtPaths.Root := TestRoot "\validation"
    root := RmtPaths.App("Setting"), old := RmtPaths.App("SettingOld")
    SettingFile := root "\MainSettings.toml"
    manager := SettingMgrGui()
    DirCreate(root "\Empty")
    MainSoftData.SettingArrStr := "ZπA"
    MySoftData.CurSettingName := "Z"
    CfgWrite("ZπA", SettingFile, SettingSection, "SettingArrStr")
    CfgWrite("Z", SettingFile, SettingSection, "CurSettingName")
    for name in ["A", "Z"] {
        DirCreate(root "\" name)
        CfgWrite(name, root "\" name "\MainSettings.toml", SettingSection, "CurSettingName")
    }
    Compat_FlushSettingsTree(root)
    MustReject(() => manager._SelectProfileForReload("Empty"), "empty directory cannot become current")
    source := RmtPaths.App("SettingSource")
    DirCopy(root, source)
    FileAppend("[invalid", source "\Z\junk.toml", "UTF-8-RAW")
    FileAppend("junk", source "\Z\extra.ini", "UTF-8-RAW")
    preview := manager._UpgradePreview(source)
    Assert(preview.Profiles.Length == 2 && preview.Profiles[1] == "Z", "preserve order and ignore unrelated directories")
    migrated := Compat_ImportSettingsTree(source, RmtPaths.App("New"), old, "", , 0, false, preview.Signature)
    Assert(migrated.Names == "ZπA" && migrated.Selected == "Z", "migration matches preview")
    pack := RmtPaths.App("test.rmt")
    stamp := Compat_SourceStamp(source "\Z")
    FolderPackager.PackFolder(source "\Z", pack)
    MustReject(() => FolderPackager.PackFolder(source "\Z", pack), "existing export protected")
    Assert(Compat_SourceStamp(source "\Z") == stamp && FolderPackager.AvailableOutput(pack) != pack, "read only export")
    ; 构造带不允许扩展名和无后缀缓存的旧包，不能将这些内容释放到磁盘。
    file := FileOpen(pack, "w", "CP0")
    try {
        file.RawWrite(FolderPackager._CreateHeader(4))
        for name in ["cache.tmp", "MainSettings.toml", "junk.toml", "Thumbs"]
            file.RawWrite(FolderPackager._AddFile(name, source "\Z\" (name == "MainSettings.toml" ? name : "junk.toml")))
    } finally file.Close()
    Compat_ImportProfilePackage(pack, root, old, "Imported")
    Assert(FileExist(root "\Imported\MainSettings.toml") && !FileExist(root "\Imported\cache.tmp")
        && !FileExist(root "\Imported\Thumbs"), "ignore unsupported attachments without extracting them")
    MustReject(() => FolderPackager._ValidateEntry("..\escape.tmp", true), "path traversal remains invalid")
    MustReject(() => FolderPackager._ValidateEntry("cache.tmp"), "non-profile packages stay strict")
    before := Compat_SourceStamp(root)
    badOrder := RmtPaths.App("MissingMacro")
    DirCreate(badOrder)
    TomlUtil_Write(Map("table", [Map("id", "Normal", "symbol", "Normal")], "Normal", Map("ModuleOrder", ["Module1"]),
        "Normal.Module1", Map("MacroOrder", ["Macro1"])), badOrder "\MacroFile.toml")
    MustReject(() => Compat_ValidateProfile(badOrder), "missing referenced macro")
    broken := RmtPaths.App("Broken")
    DirCreate(broken)
    FileAppend("notes", broken "\notes.md", "UTF-8-RAW")
    FolderPackager.PackFolder(broken, pack, "", false)
    MustReject(() => Compat_ImportProfilePackage(pack, root, old, "Z", , , true), "no settings in package")
    FileAppend("[invalid", broken "\MacroFile.toml", "UTF-8-RAW")
    FolderPackager.PackFolder(broken, pack, "", false)
    MustReject(() => Compat_ImportProfilePackage(pack, root, old, "Z", , , true), "invalid overwrite")
    FileAppend("[invalid", source "\Z\MacroFile.toml", "UTF-8-RAW")
    MustReject(() => Compat_ImportSettingsTree(source, root, old, ""), "invalid macro in migration")
    MustReject(() => Compat_UpgradeDir(source "\Z"), "invalid macro in repair")
    FileDelete(source "\MainSettings.toml")
    MustReject(() => Compat_ImportSettingsTree(source, root, old, ""), "missing main settings")
    FileAppend("[invalid", source "\MainSettings.toml", "UTF-8-RAW")
    MustReject(() => Compat_ImportSettingsTree(source, root, old, ""), "invalid main settings")
    Assert(Compat_SourceStamp(root) == before, "invalid operations preserve installed configuration")
    DirCopy(source "\Z", root "\Broken")
    stamp := Compat_SourceStamp(root "\Broken")
    MustReject(() => Compat_RepairProfile("Broken"), "bad repair rejected")
    MustReject(() => Compat_TransferProfile(RmtPaths.App(), "Broken", "Clone", (*) => true), "bad copy rejected")
    Assert(!DirExist(root "\Clone") && Compat_SourceStamp(root "\Broken") == stamp, "bad data unchanged")
    DirCreate(root "\Legacy")
    IniWrite("Legacy", root "\Legacy\MainSettings.ini", SettingSection, "CurSettingName")
    Assert(Compat_RepairProfile("Legacy") && !Compat_RepairProfile("Legacy"), "repair applied once")
    manager._CreateProfile("NewProfile")
    Assert(DirExist(root "\NewProfile") && MySoftData.CurSettingName == "NewProfile", "new profile ready before switch")
    Assert(manager._SettingNameError("newprofile", true) == "" && manager._SettingNameError("newprofile") != "", "case-only rename permitted only for active profile")
    Compat_RenameProfile(RmtPaths.App(), "NewProfile", "newprofile", ObjBindMethod(manager, "_SelectProfileForReload", "newprofile", "ZπAπnewprofile"))
    Assert(MySoftData.CurSettingName == "newprofile" && CfgRead(SettingFile, SettingSection, "SettingArrStr") == "ZπAπnewprofile", "case-only rename commits new spelling")
}

CheckProfileConvenience() {
    global SettingFile
    RmtPaths.Root := TestRoot "\convenience"
    root := RmtPaths.App("Setting"), old := RmtPaths.App("SettingOld")
    SettingFile := root "\MainSettings.toml"
    MainSoftData.SettingArrStr := "OriginπOtherπOther2"
    MySoftData.CurSettingName := "Other"
    manager := SettingMgrGui()
    origin := root "\Origin", other := root "\Other"
    DirCreate(origin "\Images")
    DirCreate(other "\Images\ScreenShot")
    DirCreate(root "\Other2")
    CfgWrite("Origin", origin "\MainSettings.toml", SettingSection, "CurSettingName")
    CfgFlushDir(origin)
    Compat_WriteVersion(origin, RMT_VERSION)
    Assert(manager._ProfileSummary(root "\Missing").Status == GetLang("文件缺失"), "missing profile label")
    Assert(manager._ProfileSummary(origin).Count == 0, "valid empty profile")
    CfgWrite("Other", other "\MainSettings.toml", SettingSection, "CurSettingName")
    CfgFlushDir(other)
    Compat_WriteVersion(other, "9.0")
    Assert(manager._ProfileSummary(other).Status == GetLang("版本不兼容"), "incompatible version label")
    Compat_WriteVersion(other, RMT_VERSION)
    FileAppend("[broken", other "\MacroFile.toml", "UTF-8-RAW")
    Assert(manager._ProfileSummary(other).Status == GetLang("配置异常"), "corrupt profile label")
    controls := Map()
    manager.ui := {Update:(_, id, prop, value) => controls[id "." prop] := value}
    manager._rows := [{Name:"Other", Id:1}]
    manager._CountMacros(manager._rows, 1)
    Assert(controls["MacroCount_1.Text"] == GetLang("配置异常") && controls["BtnLoad_1.IsEnabled"] == "False"
        && controls["BtnPack_1.IsEnabled"] == "False" && !controls.Has("BtnDel_1.IsEnabled"), "invalid row limits only loading and export")
    manager.ui := 0
    FileDelete(other "\MacroFile.toml")
    icon := origin "\Images\same.png"
    FileAppend("image", icon, "UTF-8-RAW")
    FileAppend("existing", other "\Images\ScreenShot\same.png", "UTF-8-RAW")
    TomlUtil_Write(Map("table", [Map("id","Normal","symbol","Normal")], "Normal", Map("ModuleOrder", ["Module1"]),
        "Normal.Module1", Map("MacroOrder", ["Macro1"]), "Normal.Module1.Macro1", Map("Macro","间隔_100","IcoPath", icon)), other "\MacroFile.toml")
    pack := RmtPaths.App("Origin.rmt")
    FolderPackager.PackFolder(other, pack)
    stamp := Compat_SourceStamp(root, &bytes)
    Assert(bytes > 10, "recursive space estimate")
    Cfg_RequireSpace(root "\NotCreated", 1)
    failed := false
    try Cfg_RequireSpace(root "\NotCreated", 0x3FFFFFFFFFFFFFFF)
    catch as err
        failed := InStr(err.Message, "MB")
    Assert(failed && !DirExist(root "\NotCreated"), "preflight rejects impossible request before directory creation")
    prepared := {Stage:Compat_StagePaths(old).Stage}
    try {
        Compat_UnpackForReview(pack, prepared)
        incoming := manager._ProfileSummary(prepared.Stage)
        comparison := manager._Comparison("Origin", incoming)
        Assert(incoming.Modules == 1 && incoming.Count == 1 && InStr(comparison, RMT_VERSION)
            && InStr(comparison, Format(GetLang("{} 个模块 · {} 个宏"), 0, 0)), "compare both profiles without installation")
        FileAppend("changed", prepared.Stage "\late.txt", "UTF-8-RAW")
        MustReject(() => Compat_ImportProfilePackage(pack, root, old, "Origin", , , true, Compat_SourceStamp(origin), prepared), "preview changed")
    } finally Compat_ClearStage(prepared.Stage)
    Assert(Compat_SourceStamp(root) == stamp, "preview cancellation or change leaves settings intact")
    prepared := {Stage:Compat_StagePaths(old).Stage}
    try {
        Compat_UnpackForReview(pack, prepared)
        FileDelete(pack)
        Compat_ImportProfilePackage(pack, root, old, "Imported", , , false, false, prepared)
        Assert(manager._ProfileSummary(root "\Imported").Count == 1, "use exact reviewed copy without reopening file")
    } finally Compat_ClearStage(prepared.Stage)
    FileAppend("junk", other "\misc.toml", "UTF-8-RAW")
    FileAppend("second", origin "\Images\second.png", "UTF-8-RAW")
    CfgWrite(JSON.stringify({SearchTargetArr:[{SearchImagePath:icon}, {SearchImagePath:"..\Setting\Origin\Images\second.png"}]}, 0), other "\SearchFile.toml", SettingSection, "搜索1")
    CfgWrite(JSON.stringify({Text:icon}, 0), root "\Other2\InputFile.toml", SettingSection, "输入1")
    Compat_FlushSettingsTree(root)
    stamp := Compat_SourceStamp(root)
    refs := RmtSettingsHistory.ProfileReferences("Origin")
    Assert(refs.Count == 1 && refs.Get("Other", 0) == 2, "deduplicate icons, detect nested relative paths, ignore plain text")
    CfgBatchBegin()
    try {
        CfgWrite(JSON.stringify({SearchImagePath:icon}, 0), root "\Other2\SearchFile.toml", SettingSection, "搜索2")
        Assert(RmtSettingsHistory.ProfileReferences("Origin").Get("Other2", 0) == 1, "unflushed references included")
        Assert(!FileExist(root "\Other2\SearchFile.toml"), "read-only reference check does not force a save")
    } finally CfgBatchEnd()
    Compat_FlushSettingsTree(root)
    stamp := Compat_SourceStamp(root)
    refs := RmtSettingsHistory.ProfileReferences("Origin")
    Assert(InStr(manager._DeleteMessage("Origin", refs), "Other") && !InStr(manager._DeleteMessage("Origin", Map()), "Other"), "single conditional delete prompt")
    Assert(Compat_SourceStamp(root) == stamp, "reference scan is read only")
    data := {SearchMode:2, SearchTargetArr:[{SearchImagePath:icon}, {SearchImagePath:"Setting\Origin\Images\same.png"},
        {SearchImagePath:"{path}"}, {SearchImagePath:icon, SearchType:"颜色"}, {SearchImagePath:"\\server\share\image.png"}]}
    CollectSavedSearchImages(data, other)
    targets := data.SearchTargetArr
    copy := targets[1].SearchImagePath
    Assert(copy == targets[2].SearchImagePath && RmtPaths.Contains(other, copy) && FileRead(copy) == "image"
        && FileRead(icon) == "image" && FileRead(other "\Images\ScreenShot\same.png") == "existing", "copy once without overwriting")
    Assert(targets[3].SearchImagePath == "{path}" && targets[4].SearchImagePath == icon
        && targets[5].SearchImagePath == "\\server\share\image.png", "dynamic, inactive and network paths unchanged")
    stamp := Compat_SourceStamp(other)
    CollectSavedSearchImages(data, other)
    Assert(Compat_SourceStamp(other) == stamp, "repeated save does not duplicate local files")
    MySoftData.DataFileMap["搜索"] := other "\SearchFile.toml"
    command := SearchData()
    command.SerialStr := "搜索2"
    command.SearchType := "图片"
    command.SearchImagePath := icon
    SaveMacroCMDData(command)
    CfgFlushDir(other)
    stored := TryParseCommandData(CfgRead(other "\SearchFile.toml", SettingSection, "搜索2", ""))
    Assert(stored.SearchImagePath == copy && FileRead(stored.SearchImagePath) == "image", "actual save reuses identical local copy")
    external := root "\Origin\Images\second.png"
    untouched := {SearchImagePath:external}
    lock := FileOpen(external, "r-r")
    try MustReject(() => CollectSavedSearchImages(untouched, other), "locked source should not change reference")
    finally lock.Close()
    Assert(untouched.SearchImagePath == external && FileRead(external) == "second"
        && !FileExist(other "\Images\ScreenShot\second.png"), "failed collection leaves source and reference unchanged")
}

CheckBackupDisplayAndPackages() {
    global SettingFile
    RmtPaths.Root := TestRoot "\display"
    old := RmtPaths.App("SettingOld"), root := RmtPaths.App("Setting")
    SettingFile := root "\MainSettings.toml"
    MySoftData.CurSettingName := "A"
    MainSoftData.SettingArrStr := "AπB"
    for name in ["A", "B"] {
        DirCreate(root "\" name)
        CfgWrite(name, root "\" name "\MainSettings.toml", SettingSection, "CurSettingName")
    }
    CfgWrite("AπB", SettingFile, SettingSection, "SettingArrStr")
    CfgWrite("A", SettingFile, SettingSection, "CurSettingName")
    Compat_FlushSettingsTree(root)
    DirCreate(old)
    legacy := "Upgrade-12月21日14-59-41-49032-182664937"
    for name in [legacy, "Upgrade-20261222120201-11-12", "Manual-20261221160000-42-My-Test",
        "Update-1.3F7-20261220103000-111-123456", "Switch-20261219123000-15-20", "Migration-20261218120000-11-42"] {
        path := old "\" name
        DirCopy(root, path)
        FileSetTime("20261214115613", path, "C", "D")
        FileSetTime("20261221145938", path, "M", "D")
    }
    Assert(RmtSettingsHistory._LegacyTime("0101000001", "20251231235958") == "20260101000001", "legacy backup across year boundary")
    ini := old "\Upgrade-20261217110000-10-20"
    for profile in ["A", "B"] {
        DirCreate(ini "\" profile)
        IniWrite(profile, ini "\" profile "\MainSettings.ini", SettingSection, "CurSettingName")
    }
    IniWrite("AπB", ini "\MainSettings.ini", SettingSection, "SettingArrStr")
    IniWrite("B", ini "\MainSettings.ini", SettingSection, "CurSettingName")
    before := Compat_SourceStamp(old)
    rows := RmtSettingsHistory.Backups()
    Assert(rows.Length == 7 && rows[1].Name == "配置升级3" && rows[2].Manual && rows[2].Name == "My-Test", "number per type and retain manual name")
    Assert(rows[3].Name == "配置升级2" && rows[3].Stamp == "20261221145941" && rows[3].Path == old "\" legacy
        && InStr(rows[3].Label, "2026-12-21 14:59:41"), "legacy backup uses timestamp from name in list and confirmation")
    Assert(rows[4].Name == "软件更新1" && rows[5].Name == "备份切换1" && rows[6].Name == "配置迁移1", "automatic backup categories")
    manager := SettingMgrGui()
    xml := manager._PickerContent(rows, true, "History").ToString()
    Assert(InStr(xml, "配置升级2") && InStr(xml, "2026-12-21 14:59:41") && !InStr(xml, legacy)
        && !InStr(xml, "2026-12-14 11:56:13") && Compat_SourceStamp(old) == before, "no raw folder labels or stale creation dates")
    readonlyList := XAML_Generator("ListBox")
    manager._SourceRow(readonlyList, rows[3], true, true)
    Assert(!InStr(readonlyList.ToString(), "RadioButton") && InStr(xml, "RadioButton"), "only interactive backup rows offer selection")
    invalidDate := RmtSettingsHistory._BackupIdentity(rows[3].Path, "Manual-20261332129999-42-Example")
    Assert(invalidDate.Name == "Example" && invalidDate.Stamp == FileGetTime(rows[3].Path, "M"), "invalid date falls back without breaking history")
    Assert(RmtSettingsHistory.ReviewBackup(rows[3]).Signature == Compat_SourceStamp(rows[3].Path), "confirmation uses listed folder")
    CfgWrite("B", rows[3].Path "\MainSettings.toml", SettingSection, "CurSettingName")
    CfgFlushDir(rows[3].Path)
    MustReject(() => RmtSettingsHistory.ReviewBackup(rows[3]), "selection changed while backup list open")
    Assert(!InStr(manager._PickerContent([], false, "Migration").ToString(), "BtnDeleteBackup"), "delete only in history")
    manual := rows[2]
    signature := RmtSettingsHistory.ReviewBackup(manual).Signature
    currentStamp := Compat_SourceStamp(root)
    MustReject(() => RmtSettingsHistory.DeleteBackup({Path:root}, currentStamp), "cannot delete current settings")
    FileAppend("changed", manual.Path "\changed.txt", "UTF-8-RAW")
    MustReject(() => RmtSettingsHistory.DeleteBackup(manual, signature), "cannot delete changed backup")
    RmtSettingsHistory.DeleteBackup(manual, RmtSettingsHistory.ReviewBackup(manual).Signature)
    Assert(!DirExist(manual.Path) && RmtSettingsHistory.Backups().Length == 6 && Compat_SourceStamp(root) == currentStamp, "delete only selected backup")
    Assert(rows[7].Selected == "B" && InStr(manager._SelectionText(rows[7]), "B"), "legacy selection shown from INI")
    migrated := Compat_ImportSettingsTree(ini, RmtPaths.App("Installed"), old, "", , 0, true)
    Assert(migrated.Selected == rows[7].Selected, "selection agrees with installed backup")
    Assert(RegExMatch(migrated.Backup, "Switch-\d{14}-\d+-\d+$"), "new backup path contains year and origin")

    package := RmtPaths.App("A.rmt")
    FolderPackager.PackFolder(root "\A", package)
    bytes := FileRead(package, "RAW")
    Assert(StrGet(bytes, 4, "cp0") == "RMPK", "export writes ordinary package")
    Compat_ImportProfilePackage(package, root, old, "Ordinary")
    Assert(FileExist(root "\Ordinary\MainSettings.toml"), "ordinary roundtrip")
    unsupported := RmtPaths.App("Old.rmt")
    FileAppend("RMTC01234567890123456789", unsupported, "UTF-8-RAW")
    stamp := Compat_SourceStamp(root)
    rejected := false
    try Compat_ImportProfilePackage(unsupported, root, old, "A", , , true)
    catch as err
        rejected := err.Message == GetLang("不支持加密配置包，请选择未加密的 .rmt 文件。")
    Assert(rejected && Compat_SourceStamp(root) == stamp, "encrypted package rejected before overwrite")
    MustReject(() => MergeUtil.PrepareTempFromRmt(unsupported), "merge rejects old encrypted package")
    Assert(Compat_SourceStamp(root) == stamp, "failed merge preview leaves profiles intact")
}

FailAfterProfileWrite(dir) {
    CfgWrite("wrong", dir "\MainSettings.toml", SettingSection, "Other")
    throw Error("simulated verification failure")
}

MustReject(action, reason) {
    try action.Call()
    catch
        return
    throw Error(reason)
}

#Include ..\..\RMT.ahk
