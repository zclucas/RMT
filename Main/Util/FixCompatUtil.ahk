#Requires AutoHotkey v2.0
#Include "CompatDataUtil.ahk"
#Include "Compatv1-3.ahk"
#Include "Compatv1-3-1.ahk"
#Include "Compatv1-3-2.ahk"
#Include "Compatv1-3-5.ahk"
#Include "Compatv1-3-10.ahk"
#Include "Compatv1-3-11.ahk"
#Include "Compatv1-3-12.ahk"
#Include "UIMacroSchema.ahk"

; 从 1.3F8 起配置版本直接跟随软件。旧预览版的数字格式号与未来补丁号可能重名。
Compat_CurrentVersion() => RMT_VERSION
Compat_UsesAppVersion(dir) => CfgRead(Compat_VersionFile(dir), "RMT", "VersionKind", "") == "AppVersion"
Compat_VersionFile(dir) => RmtPaths.Join(dir, "RmtVersion.toml")

Compat_ReadVersion(dir) {
    path := Compat_VersionFile(dir)
    if (FileExist(path)) {
        CfgInvalidate(path)
        version := CfgRead(path, "RMT", "ConfigVersion", "")
        if (version != "")
            return version
        ; 仅有 AppVersion 的旧清单仍由启动检查处理，不能据此推断旧配置结构。
    }
    ; 1.2.2 没有版本清单，使用 INI。无版本 TOML 不进入旧版语义转换。
    return FileExist(RmtPaths.Join(dir, "MacroFile.ini")) || FileExist(RmtPaths.Join(dir, "MainSettings.ini")) ? "1.2.2" : ""
}

Compat_WriteVersion(dir, version) {
    path := Compat_VersionFile(dir)
    root := Cfg_Load(path, true).Clone()
    manifest := Cfg_Seg(root, "RMT").Clone()
    manifest["ConfigVersion"] := version
    if (version == Compat_CurrentVersion()) {
        manifest["AppVersion"] := version
        manifest["VersionKind"] := "AppVersion"
    } else if manifest.Has("VersionKind")
        manifest.Delete("VersionKind")
    root["RMT"] := manifest
    Cfg_WriteRoot(root, path)
}

Compat_FlushProfile(dir) {
    CfgFlushDir(dir)
    UIMacroPanelStore.FlushDir(dir)
}

Compat_FlushSettingsTree(root) {
    Compat_FlushProfile(root)
    loop files, RmtPaths.Join(root, "*"), "D"
        Compat_FlushProfile(A_LoopFileFullPath)
}

; 只缓存已安装方案启动时的两项幂等迁移。导入、校准、跨版本升级始终全量检查。
; 规则在同一预览版内变更时递增修订号，语言包会影响旧变量名的识别。
Compat_StartupSnapshot(dir) {
    signature := dir "|" RMT_VERSION "|2|" MainSoftData.Lang
    loop files, RmtPaths.Join(LangDir, "*.txt")
        signature .= "|" A_LoopFileName ":" RmtDownloadManager.FileSha256(A_LoopFileFullPath)
    files := Map()
    loop files, RmtPaths.Join(dir, "*.toml")
        files[A_LoopFileName] := RmtDownloadManager.FileSha256(A_LoopFileFullPath)
    return Map("Context", Map("Signature", signature), "Files", files)
}

Compat_StartupChecks(dir, cache, &snapshot) {
    snapshot := Compat_StartupSnapshot(dir)
    saved := Cfg_Load(cache)
    skip := Map()
    if (Cfg_Seg(saved, "Context").Get("Signature", "") == snapshot["Context"]["Signature"]) {
        previous := Cfg_Seg(saved, "Files")
        for name, digest in snapshot["Files"] {
            if (previous.Get(name, "") == digest)
                skip[name] := true
        }
    }
    return skip
}

Compat_RejectVersion(dir, version) {
    ; 系统警告默认会显示气泡，旧格式号仅供日志排查。
    global RMTLogSuppressNotify
    previous := IsSet(RMTLogSuppressNotify) && RMTLogSuppressNotify
    RMTLogSuppressNotify := true
    try RMTLogConfig("配置升级", "不支持的配置版本 " version "，目录 " dir)
    catch {
        ; 启动检查时日志中心可能尚未初始化。
    }
    finally
        RMTLogSuppressNotify := previous
    throw Error(GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。"))
}

Compat_UpgradeDir(dir, installed := false, imagePaths := unset, startup := false) {
    dir := RmtPaths.Clean(dir)
    Compat_FlushProfile(dir)
    version := Compat_ReadVersion(dir)
    appVersion := Compat_UsesAppVersion(dir)
    legacy := appVersion ? "" : version
    if (appVersion) {
        source := RmtRelease.Version(version)
        if (!IsObject(source) || source.label != version || RmtRelease.Compare(source, RmtRelease.Version(RMT_VERSION)) > 0)
            Compat_RejectVersion(dir, version)
    } else if (legacy != "" && legacy != "1.2.2" && legacy != "1.3"
        && !RegExMatch(legacy, "^1\.3\.(?:[4-9]|1[0-2])$"))
        Compat_RejectVersion(dir, version)
    ; 旧预览版只补做其发布后引入的转换，不重新套用 INI 迁移。
    upgradeCommands := legacy == "1.3.4"
    upgradeBranches := upgradeCommands || legacy == "1.3.5" || legacy == "1.3.6"
    upgradeMove := upgradeBranches || legacy == "1.3.7"
    upgradeOperands := upgradeMove || legacy == "1.3.8" || legacy == "1.3.9"
    rewriteVersion := version != "" && (!appVersion || version != Compat_CurrentVersion())
    loop files, RmtPaths.Join(dir, "*.toml") {
        CfgInvalidate(A_LoopFileFullPath)
        TomlUtil_Invalidate(A_LoopFileFullPath)
    }
    changed := false
    if (legacy == "1.2.2") {
        ; 转换会逐个清理 INI。先记下来源版本，部分写入失败时仍可继续。
        Compat_WriteVersion(dir, "1.2.2")
        conv := IniImport_ConvertDir(dir)
        if (conv["Failed"].Count) {
            msg := ""
            for name, err in conv["Failed"]
                msg .= name ": " err "`n"
            throw Error("配置转换失败：" msg)
        }
        if (FileExist(RmtPaths.Join(dir, "MainSettings.toml")))
            Compat13_UpgradeSettings(dir)
        ; 1.2 已使用自增宏序号；遗留时间戳在 1.2.2 来源阶段消歧并重绑。
        ; 先建立唯一宏身份，再进行 1.3 指令语义迁移。
        IniImport_ExpandFlatMacroFile(dir)
        Compat13_UpgradeProfile(dir)
    } else {
        if (upgradeCommands)
            Compat13_UpgradeCommands(dir)  ; 已包含移动指令展开
        if (upgradeBranches)
            Compat13_UpgradeCompareBranches(dir)
        if (upgradeMove && !upgradeCommands)
            Compat13_ExpandMoveSerials(dir)
    }
    changed := Compat13_UpgradeWindowCommands(dir) || changed
    ; 同版本预览配置也可能保留旧内置名称；替换幂等，不改变普通文字。
    skip := ""
    if (startup && installed && appVersion && !rewriteVersion && !changed) {
        cache := RmtPaths.App("Cache\Compat\Startup.toml")
        try skip := Compat_StartupChecks(dir, cache, &snapshot)
        catch
            skip := ""
    }
    changed := Compat13_UpgradeBuiltinVariables(dir, skip) || changed
    changed := Compat13_UpgradeWindowBindings(dir, skip) || changed
    if (legacy == "1.2.2" || upgradeOperands)
        changed := Compat13_UpgradeConditionOperands(dir) || changed
    changed := Compat13_UpgradeVariableAssignments(dir) || changed
    if (!appVersion && legacy != "1.3.12")
        changed := Compat13_UpgradeTargetWindowKeys(dir) || changed
    if (!IsSet(imagePaths)) {
        imagePaths := Map()
        imagePaths.CaseSense := false
    }
    ; 路径搬迁不是版本升级：同版本包导入也需要定位包内图片。
    loop files, RmtPaths.Join(dir, "*.toml") {
        path := A_LoopFileFullPath
        ; 宏表通常只有引用。避免用标量配置层重复解析整份表，转义键保留原检查。
        if (startup && A_LoopFileName == "MacroFile.toml") {
            raw := FileRead(path, "UTF-8")
            if (!InStr(raw, "SearchImagePath") && !InStr(raw, "\u"))
                continue
        }
        for key, value in CfgSection(path, IniImport_Section()) {
            ; 图片可能在两次启动之间被移动。即使文件命中缓存也检查路径，转义键回退完整解析。
            if (Type(value) != "String" || (!InStr(value, "\u")
                && !RegExMatch(value, 'i)"SearchImagePath"\s*:\s*"[^"]')))
                continue
            data := TryParseCommandData(value)
            if (IsObject(data) && CompatPath(path, data, imagePaths)) {
                CfgWrite(JSON.stringify(data, 0), path, IniImport_Section(), key)
                changed := true
            }
        }
    }
    CfgFlushDir(dir)
    ; 只记本轮检查前的内容。若迁移改写了文件，下次重新确认，再纳入缓存。
    if (IsObject(skip) && !changed && skip.Count != snapshot["Files"].Count) {
        try Cfg_WriteRoot(snapshot, cache)
    }
    ; 转换与写盘完成后才更新版本，失败时可重新执行。
    if (rewriteVersion) {
        Compat_WriteVersion(dir, Compat_CurrentVersion())
        changed := true
    }
    return changed
}

; 启动前只读检查：优先判断配置格式和宏结构；缺少格式号时才参考软件版本。
Compat_StartupNeedsUpgrade(root) {
    setting := RmtPaths.Join(root, "Setting")
    if (!DirExist(setting))
        return false
    dirs := [setting]
    loop files, RmtPaths.Join(setting, "*"), "D"
        dirs.Push(A_LoopFileFullPath)
    current := RmtRelease.Version(RMT_VERSION)
    for dir in dirs {
        version := Compat_ReadVersion(dir)
        if (version != "" && (!Compat_UsesAppVersion(dir) || version != Compat_CurrentVersion()))
            return true
        if (version == "") {
            app := RmtRelease.Version(CfgRead(Compat_VersionFile(dir), "RMT", "AppVersion", ""))
            if (IsObject(app) && RmtRelease.Compare(app, current) < 0)
                return true
        }
        path := RmtPaths.Join(dir, "MacroFile.toml")
        if (!FileExist(path))
            continue
        t := TomlUtil_Read(path)
        tables := TomlUtil_Tables(t, "table")
        for table in tables {
            if (IsItemSymbol(TomlUtil_Str(table, "symbol")) && TomlUtil_Str(table, "symbol") != "Normal")
                return true
        }
        ; 合并后仍保留旧路径身份；有清单时以清单为准，不能误判这些路径。
        if (tables.Length)
            continue
        ; 无版本或无 table 清单的旧宏文件也必须在写入前确认。
        for section in CfgSections(path) {
            if (section == "UserSettings")
                return true
            for symbol in ConsolidatedTableSymbols() {
                if (section == symbol || InStr(section, symbol ".") == 1)
                    return true
            }
        }
    }
    return false
}

; 在独立副本升级全部方案；失败时当前 Setting 原样保留。
Compat_UpgradeInstalledSettings(root) {
    global MacroFile, TimingFile
    current := RmtPaths.Join(root, "Setting")
    Compat_RejectReparseAncestors(current)
    Compat_CheckPlainTree(current)
    paths := Compat_StagePaths(RmtPaths.Join(root, "SettingOld"), "Upgrade-")
    oldMacro := IsSet(MacroFile) ? MacroFile : ""
    oldTiming := IsSet(TimingFile) ? TimingFile : ""
    profiles := []
    try {
        Compat_FlushSettingsTree(current)
        DirCopy(current, paths.Stage)
        Compat_UpgradeInstalledDir(paths.Stage)
        loop files, RmtPaths.Join(paths.Stage, "*"), "D" {
            dir := A_LoopFileFullPath
            if (!FileExist(RmtPaths.Join(dir, "MacroFile.ini")) && !FileExist(RmtPaths.Join(dir, "MacroFile.toml"))
                && !FileExist(RmtPaths.Join(dir, "MainSettings.ini")) && !FileExist(Compat_VersionFile(dir)))
                continue
            profiles.Push(A_LoopFileName)
            Compat_UpgradeInstalledDir(dir)
        }
        Compat_InstallStagedTree(paths.Stage, current, paths.Backup,
            Compat_RepairInstalledSettings.Bind(current, profiles))
        return paths.Backup
    } finally {
        MacroFile := oldMacro
        TimingFile := oldTiming
        if (DirExist(paths.Stage))
            try DirDelete(paths.Stage, true)
    }
}

Compat_UpgradeInstalledDir(dir) {
    global MacroFile, TimingFile
    Compat_UpgradeDir(dir, true)
    MacroFile := RmtPaths.Join(dir, "MacroFile.toml")
    TimingFile := RmtPaths.Join(dir, "TimingFile.toml")
    if (FileExist(MacroFile))
        LoadCurMacroSetting()
    Compat_FlushProfile(dir)
    Compat_WriteVersion(dir, Compat_CurrentVersion())
    CfgFlushDir(dir)
}

Compat_ConfirmStartupUpgrade(root) {
    if (!Compat_StartupNeedsUpgrade(root))
        return
    ; 此时 XAML 与主窗尚未加载，用原生窗口，语言从旧配置只读取得。
    main := RmtPaths.Join(root, "Setting\MainSettings.toml")
    MainSoftData.Lang := CfgRead(main, "UserSettings", "Lang", "简中")
    if (!FileExist(main) && FileExist(RmtPaths.Join(root, "Setting\MainSettings.ini")))
        MainSoftData.Lang := IniRead(RmtPaths.Join(root, "Setting\MainSettings.ini"), "UserSettings", "Lang", "简中")
    LangInitSetting()
    LangKeysInit()
    message := GetLang("发现旧版配置，是否升级？升级前将自动备份，完成后重启软件。选择否将退出，不修改配置。")
    if (MsgBox(message, GetLang("配置升级"), "YesNo Icon? Default2") != "Yes")
        ExitApp()
    try {
        Compat_UpgradeInstalledSettings(root)
        Run(RmtCmdHostCommand("/restart"), root)
    } catch as err {
        try RMTLogConfig("配置升级", err.Message, RMT_LV_ERROR)
        MsgBox(GetLang("配置升级失败，原配置已保留，请检查后重试。") "`n" err.Message, GetLang("配置升级"), "Iconx")
    }
    ExitApp()
}

CompatPath(FilePath, Data, imagePaths := unset) {
    if (!IsObject(Data))
        return false
    settingDir := RmtPaths.Parent(FilePath)

    changed := CompatPathTarget(settingDir, Data, imagePaths?)
    if (ObjHasOwnProp(Data, "SearchTargetArr") && IsObject(Data.SearchTargetArr)) {
        for target in Data.SearchTargetArr {
            if (IsObject(target))
                changed := CompatPathTarget(settingDir, target, imagePaths?) || changed
        }
    }
    return changed
}

CompatPathTarget(settingDir, Data, imagePaths := unset) {
    if (!IsObject(Data) || !ObjHasOwnProp(Data, "SearchImagePath") || Data.SearchImagePath == "")
        return false
    ; 当前配置内仍有效的图片可以位于任意子目录。
    settingDir := RmtPaths.Clean(settingDir)
    absolute := RmtPaths.IsAbsolute(RmtPaths.Native(Data.SearchImagePath))
    path := RmtPaths.Clean(RmtPaths.Resolve(RmtPaths.Root, Data.SearchImagePath))
    if (RmtPaths.Contains(settingDir, path, false) && FileExist(path) && !DirExist(path)
        && !RegExMatch(path, "i)\\Images\\ScreenShot\\[^.\\]+$"))
        return false
    ; 优先识别配置的资源根，避免把同名配置或安装路径中的 Images 当成资源目录。
    ; 包内相对路径和导入临时目录仍可直接按 Images 定位。
    if (RegExMatch(Data.SearchImagePath, "i)(?:^|[\\/])Setting[\\/][^\\/]+[\\/]Images[\\/](.+)$", &m)
        || RegExMatch(Data.SearchImagePath, "i)(?:^|[\\/])Images[\\/](.+)$", &m)) {
        newPath := RmtPaths.Join(settingDir, "Images\" m[1])
        if (RegExMatch(m[1], "i)^ScreenShot[\\/][^.\\/]+$")) {
            ; 只重绑本次确实补过后缀的图片，避免误用覆盖导入前残留的同名文件。
            if (IsSet(imagePaths) && imagePaths.Has(newPath))
                newPath := imagePaths[newPath]
            else if (FileExist(newPath) && !DirExist(newPath)) {
                source := newPath
                newPath := StoreSearchImage(source, settingDir, true)
                if (IsSet(imagePaths))
                    imagePaths[source] := newPath
            }
        }
        if (FileExist(newPath) && !DirExist(newPath)) {
            if (newPath = Data.SearchImagePath)
                return false
            Data.SearchImagePath := newPath
            return true
        }
    }
    ; 旧版“选择图片”只记录外部绝对路径。原图尚在时收进配置，导出才会携带。
    ; 变量名/表达式不按文件处理，缺失的原图也不伪造替代路径。
    if (absolute && FileExist(path) && !DirExist(path)) {
        newPath := StoreSearchImage(path, settingDir, true)
        if (newPath != Data.SearchImagePath) {
            Data.SearchImagePath := newPath
            return true
        }
    }
    return false
}

Compat_IsSettingName(name) {
    return (StrLen(name) >= 1 && StrLen(name) <= 255
        && !RegExMatch(name, '[\x00-\x1F<>:"/\\|?*π]|^[ ]|[ .]$')
        && !RegExMatch(name, "i)^(CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]) *(\.|$)"))
}

Compat_RejectReparseAncestors(path) {
    while (path != "") {
        FolderPackager._RejectReparsePoint(path)
        if (RmtPaths.IsRoot(path))
            break
        parent := RmtPaths.Parent(path)
        if (parent = path)
            break
        path := parent
    }
}

; 不跟随目录联接或符号链接；检查每个条目后才继续向下。
Compat_CheckPlainTree(source) {
    dirs := [source]
    while dirs.Length {
        dir := dirs.Pop()
        loop files, RmtPaths.Join(dir, "*"), "FD" {
            FolderPackager._RejectReparsePoint(A_LoopFileFullPath)
            if (InStr(A_LoopFileAttrib, "D"))
                dirs.Push(A_LoopFileFullPath)
        }
    }
}

Compat_StagePaths(backupRoot, prefix := "Setting") {
    DirCreate(backupRoot)
    nonce := DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount
    staged := RmtPaths.Join(backupRoot, ".import-" nonce)
    backup := RmtPaths.Join(backupRoot, prefix FormatTime(, "MM月dd日HH-mm-ss") "-" nonce)
    if (FileExist(staged) || FileExist(backup))
        throw Error(GetLang("配置导入临时目录已存在，请重试"))
    return {Stage: staged, Backup: backup}
}

Compat_InstallStagedTree(staged, currentDir, backup, verify, sourceDir := unset) {
    global TomlUtil_Cache
    if (!IsSet(sourceDir))
        sourceDir := currentDir
    backedUp := false
    installed := false
    try {
        if (DirExist(sourceDir)) {
            Compat_FlushSettingsTree(sourceDir)
            DirMove(sourceDir, backup)
            backedUp := true
        }
        DirMove(staged, currentDir)
        installed := true
        CfgInvalidate()
        TomlUtil_Cache.Clear()
        verify.Call()
    } catch as e {
        try {
            if (installed)
                DirMove(currentDir, staged)
            if (backedUp)
                DirMove(backup, sourceDir)
        } catch as restoreError {
            throw Error(e.Message "`n" GetLang("恢复原配置失败，备份位于：") backup "`n" restoreError.Message)
        } finally {
            CfgInvalidate()
            TomlUtil_Cache.Clear()
        }
        throw e
    }
}

Compat_RepairInstalledSettings(root, profiles) {
    ; 升级时收录的图片路径应指向最终目录。
    for name in profiles
        Compat_UpgradeDir(RmtPaths.Join(root, name))
}

; 在独立目录转换所有配置，通过后才替换当前目录，原配置作为可恢复备份保留。
Compat_ImportSettingsTree(source, currentDir, backupRoot, currentName, report := "", fallbackCount := 0) {
    source := RmtPaths.Clean(source)
    currentDir := RmtPaths.Clean(currentDir)
    backupRoot := RmtPaths.Clean(backupRoot)
    if (!DirExist(source) || RmtPaths.Contains(currentDir, source) || RmtPaths.Contains(source, currentDir)
        || RmtPaths.Contains(source, backupRoot))
        throw Error(GetLang("请选择与当前配置不同的旧版配置目录"))
    if (FileExist(RmtPaths.Join(source, "MacroFile.ini")) || FileExist(RmtPaths.Join(source, "MacroFile.toml")))
        throw Error(GetLang("需要选择若梦兔软件下的Setting文件"))
    for path in [source, currentDir, backupRoot]
        Compat_RejectReparseAncestors(path)
    Compat_CheckPlainTree(source)
    paths := Compat_StagePaths(backupRoot)
    staged := paths.Stage
    try {
        if (report)
            report(GetLang("正在复制配置文件"))
        DirCopy(source, staged)
        profiles := []
        loop files, RmtPaths.Join(staged, "*"), "D" {
            if (!Compat_IsSettingName(A_LoopFileName))
                throw Error(GetLang("配置名不符合文件目录命名规则，请修改") ": " A_LoopFileName)
            profiles.Push(A_LoopFileName)
        }
        if (!profiles.Length)
            throw Error(GetLang("所选目录中没有可导入的配置"))
        Compat_UpgradeDir(staged)
        list := ""
        selected := ""
        for i, name in profiles {
            if (report)
                report(GetLang("正在转换配置") " " name, Round(100 * (i - 1) / profiles.Length))
            Compat_UpgradeDir(RmtPaths.Join(staged, name))
            list .= (list = "" ? "" : "π") name
            if (name = currentName)
                selected := name
        }
        if (selected = "")
            selected := profiles[1]
        setting := RmtPaths.Join(staged, "MainSettings.toml")
        ; 次数属于整套设置。源值缺失时保留当前运行计数，合法的 0 照常迁移。
        macroTotalCount := ReadMacroTotalCount(setting, fallbackCount)
        CfgWrite(macroTotalCount, setting, "UserSettings", "MacroTotalCount")
        CfgWrite(list, setting, "UserSettings", "SettingArrStr")
        CfgWrite(selected, setting, "UserSettings", "CurSettingName")
        CfgWrite(true, setting, "UserSettings", "IsReload")
        CfgFlushDir(staged)

        if (report)
            report(GetLang("正在应用配置"))
        Compat_InstallStagedTree(staged, currentDir, paths.Backup, Compat_RepairInstalledSettings.Bind(currentDir, profiles))
        return {Names: list, Selected: selected, Backup: paths.Backup, MacroTotalCount: macroTotalCount}
    } finally {
        ; staged 是在固定备份根下新建的独立目录，与源目录及当前配置不重合。
        if (DirExist(staged))
            try DirDelete(staged, true)
    }
}

; 旧版目录可能混入预览版首次启动生成的默认宏表。只在解包副本中识别，
; 不修改已安装配置的版本判断，也不将有自定义宏的预览配置当作 INI。
Compat_UpgradeUnpackedProfile(dir, names) {
    if (names.Has("MacroFile.ini") && names.Has("MacroFile.toml") && names.Has("RmtVersion.toml")
        && Compat_ReadVersion(dir) == "1.3.4" && !Compat_UsesAppVersion(dir) && Compat_HasDefaultMacroTable(dir, names))
        Compat_WriteVersion(dir, "1.2.2")
    dir := RmtPaths.Clean(dir)
    imagePaths := Map()
    imagePaths.CaseSense := false
    for path, original in names {
        if (path != original)
            imagePaths[RmtPaths.Join(dir, original)] := RmtPaths.Join(dir, path)
    }
    return Compat_UpgradeDir(dir, false, imagePaths)
}

Compat_HasDefaultMacroTable(dir, names) {
    ; 只看包内清单，覆盖导入时不能把目标目录残留的文件算作旧包内容。
    for name in names {
        if (RegExMatch(name, "i)^[^\\]+\.toml$") && name != "MacroFile.toml" && name != "RmtVersion.toml")
            return false
    }
    root := Cfg_Load(RmtPaths.Join(dir, "MacroFile.toml"), true)
    defaultKeys := Map("Normal", "k", "Replace", "k", "String", ":?*:AA")
    if (!root.Has("Normal.Module1.Macro1") || !root.Has("String.Module1.Macro1")
        || !root.Has("Replace.Module1.Macro1"))
        return false
    for section, fields in root {
        if (!(fields is Map))
            continue
        if (fields.Get("PreMacro", "") != "" || fields.Get("PostMacro", "") != "" || fields.Get("StopMacro", "") != "")
            return false
        if (!fields.Has("Macro"))
            continue
        symbol := StrSplit(section, ".")[1]
        first := section == symbol ".Module1.Macro1"
        key := first ? defaultKeys.Get(symbol, "") : ""
        if (!(fields.Get("TK", "") == key) || !(fields["Macro"] == (first ? GetDefaultMacroForTable(symbol) : "")))
            return false
    }
    return root["Normal.Module1.Macro1"].Get("Macro", "") == GetDefaultMacroForTable("Normal")
}

Compat_ImportProfilePackage(file, root, backupRoot, name, commit := unset, report := "") {
    if (!Compat_IsSettingName(name))
        throw Error(GetLang("配置名不符合文件目录命名规则，请修改"))
    dest := RmtPaths.Clean(RmtPaths.Join(root, name))
    backupRoot := RmtPaths.Clean(backupRoot)
    Compat_RejectReparseAncestors(dest)
    Compat_RejectReparseAncestors(backupRoot)
    paths := Compat_StagePaths(backupRoot, "Profile-")
    try {
        ; 覆盖导入保留原配置中包内没有的资源，校验通过前只改临时副本。
        if (DirExist(dest)) {
            Compat_CheckPlainTree(dest)
            Compat_FlushProfile(dest)
            DirCopy(dest, paths.Stage)
        }
        FolderPackager.UnpackFile(file, paths.Stage, report, &names)
        if (report)
            report(GetLang("正在应用配置"))
        Compat_UpgradeUnpackedProfile(paths.Stage, names)
        verify := IsSet(commit) ? () => (Compat_UpgradeDir(dest), commit.Call()) : Compat_UpgradeDir.Bind(dest)
        Compat_InstallStagedTree(paths.Stage, dest, paths.Backup, verify)
    } finally {
        if (DirExist(paths.Stage))
            try DirDelete(paths.Stage, true)
    }
}

Compat_RenameProfile(projectDir, oldName, newName, commit) {
    Compat_TransferProfile(projectDir, oldName, newName, commit, true)
}

Compat_TransferProfile(projectDir, oldName, newName, commit, rename := false) {
    if (!Compat_IsSettingName(oldName) || !Compat_IsSettingName(newName))
        throw Error(GetLang("配置名不符合文件目录命名规则，请修改"))
    oldDir := RmtPaths.Join(projectDir, "Setting\" oldName)
    newDir := RmtPaths.Join(projectDir, "Setting\" newName)
    backupRoot := RmtPaths.Join(projectDir, "SettingOld")
    if (FileExist(newDir))
        throw Error(GetLang("配置名已存在"))
    for path in [oldDir, newDir, backupRoot]
        Compat_RejectReparseAncestors(path)
    Compat_CheckPlainTree(oldDir)
    paths := Compat_StagePaths(backupRoot, "Rename-")
    try {
        ; 先改副本，写盘或切换失败时可完整恢复原目录。
        Compat_FlushProfile(oldDir)
        DirCopy(oldDir, paths.Stage)
        rebase := Compat_RebaseProfilePath.Bind(oldDir, newDir, projectDir)
        loop files, RmtPaths.Join(paths.Stage, "*.toml") {
            file := A_LoopFileFullPath
            data := TomlUtil_Read(file)
            if (!TomlUtil_Valid(data))
                continue
            root := data.tomap()
            if (Compat_RebaseProfileValues(root, rebase))
                TomlUtil_Write(Compat_UnquoteTomlKeys(root), file)
        }
        verify := rename ? () => commit.Call(rebase) : () => (Compat_UpgradeDir(newDir), commit.Call(rebase))
        Compat_InstallStagedTree(paths.Stage, newDir, paths.Backup, verify, rename ? oldDir : newDir)
    } finally {
        if (DirExist(paths.Stage))
            try DirDelete(paths.Stage, true)
    }
}

; TOML 解析器保留各级键的引号，写入器会按需重新加引号。
Compat_UnquoteTomlKeys(value) {
    if (value is Map) {
        result := Map()
        for key, child in value
            result[TomlUtil_StripKey(key)] := Compat_UnquoteTomlKeys(child)
        return result
    }
    if (value is ArrayList) {
        result := ArrayList()
        for child in value
            result.add(Compat_UnquoteTomlKeys(child))
        return result
    }
    return value
}

; 路径可能是 TOML 字段，也可能在 JSON 指令、数组或组合搜索目标中。
Compat_RebaseProfileValues(values, rebase) {
    changed := false
    for key, value in values {
        if (value is Map || value is Array || value is ArrayList) {
            changed := Compat_RebaseProfileValues(value, rebase) || changed
            continue
        }
        if (Type(value) != "String")
            continue
        newValue := rebase.Call(value)
        if (newValue == value && RegExMatch(value, "^\s*(?:\{|\[)")) {
            data := ""
            try data := JSON.parse(value, true)
            if ((data is Map || data is Array) && Compat_RebaseProfileValues(data, rebase))
                newValue := JSON.stringify(data, 0)
        }
        if (newValue !== value) {
            values[key] := newValue
            changed := true
        }
    }
    return changed
}

Compat_RebaseProfilePath(oldDir, newDir, projectDir, value) {
    ; 运行指令的文件选择器会为程序路径加引号，参数保留原样。
    if (RegExMatch(value, '^"([^"]+)"(\s.*)?$', &quoted)) {
        path := Compat_RebaseProfilePath(oldDir, newDir, projectDir, quoted[1])
        return (path == quoted[1]) ? value : '"' path '"' quoted[2]
    }
    path := RmtPaths.Separators(value)
    if (!InStr(path, "\") || RegExMatch(path, '[\x00-\x1F"<>|]'))
        return value
    absolute := RmtPaths.IsAbsolute(path)
    if (!absolute && (SubStr(path, 1, 1) == "\" || InStr(path, ":")))
        return value
    relativePrefix := ""
    if (!absolute && SubStr(path, 1, 2) == ".\") {
        relativePrefix := ".\"
        path := SubStr(path, 3)
    }
    ; Worker 的工作目录是 Thread，允许宏用 ..\Setting 引用配置文件。
    if (!absolute && InStr(path, "..\Setting\") == 1) {
        relativePrefix .= "..\"
        path := SubStr(path, 4)
    }
    trailingSlash := SubStr(path, -1) == "\" ? "\" : ""
    projectDir := RmtPaths.Clean(projectDir)
    oldDir := RmtPaths.Clean(oldDir)
    path := RmtPaths.Clean(absolute ? path : RmtPaths.Join(projectDir, path))
    if (!RmtPaths.Contains(oldDir, path))
        return value
    target := RmtPaths.Clean(newDir)
    if (RmtPaths.Plain(path) != RmtPaths.Plain(oldDir))
        target := RmtPaths.Join(target, RmtPaths.RelativeTo(path, oldDir))
    return (absolute ? target : relativePrefix RmtPaths.RelativeTo(target, projectDir)) trailingSlash
}
