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
    current := TestRoot "\app-only-current", setting := current "\Setting"
    DirCreate(setting)
    CfgWrite(RMT_VERSION,Compat_VersionFile(setting),"RMT","AppVersion")
    CfgFlushDir(setting)
    Assert(Compat_ReadVersion(setting) == "","application version is not a schema version")
    Assert(!Compat_StartupNeedsUpgrade(current),"current AppVersion-only settings must not prompt")
    Compat_UpgradeDir(setting,true)
    CfgWrite("1.3F4",Compat_VersionFile(setting),"RMT","AppVersion")
    CfgFlushDir(setting)
    Assert(Compat_StartupNeedsUpgrade(current),"old application version still prompts")
    Compat_UpgradeInstalledSettings(current)
    Assert(!Compat_StartupNeedsUpgrade(current),"old AppVersion-only settings upgrade successfully")
    Assert(Compat_ReadVersion(setting) == Compat_CurrentVersion(),"successful upgrade stamps schema version")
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
#Include ..\..\RMT.ahk
