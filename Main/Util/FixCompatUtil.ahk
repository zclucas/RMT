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
        ; 仅有 AppVersion 时优先识别实际 INI 文件。
    }
    ; 历史正式版共用 INI，以 1.2.2 作为迁移阶段标记。无版本 TOML 不进入旧版语义转换。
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
    signature := dir "|" RMT_VERSION "|3|" MainSoftData.Lang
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

class CompatVersionError extends Error {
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
    throw CompatVersionError(GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。"), -1, dir)
}

Compat_SupportedVersion(marker) {
    source := RmtRelease.Version(marker)
    current := RmtRelease.Version(RMT_VERSION)
    if (!IsObject(source) || source.label != marker || RmtRelease.Compare(source, current) > 0
        || RmtRelease.Compare(source, RmtRelease.Version("1.0.8")) <= 0)
        return false
    ; 同系列测试版可跨版升级至后续测试版或正式版。序号从 F1 开始。
    if (source.preview) {
        series := RegExReplace(current.label, "F\d+$")
        if (RegExReplace(source.label, "F\d+$") != series || source.number < 1)
            return false
    }
    return source
}

; 选择目录时只读检查，复制后在迁移副本上再次核对。
Compat_CheckVersion(dir, quiet := false, fallback := "") {
    version := Compat_ReadVersion(dir)
    appVersion := Compat_UsesAppVersion(dir)
    app := CfgRead(Compat_VersionFile(dir), "RMT", "AppVersion", "")
    marker := version == "" ? app : version
    if (!appVersion && RegExMatch(version, "^1\.3(?:\.(?:[1-9]|1[0-2]))?$")) {
        marker := Compat13_PreviewMarker(version, app)
        if marker == "" {
            if quiet
                return false
            Compat_RejectVersion(dir, version)
        }
    }
    if marker == ""
        marker := fallback != "" ? fallback : Compat13_PreviewRoot(dir)
    fromIni := false
    if (marker != "" || appVersion) {
        source := Compat_SupportedVersion(marker)
        if !source {
            if (quiet)
                return false
            Compat_RejectVersion(dir, marker)
        }
        fromIni := !source.preview && RmtRelease.Compare(source, RmtRelease.Version("1.2.2")) <= 0
    }
    rewriteVersion := marker != "" && marker != Compat_CurrentVersion() || (version != "" && !appVersion)
    return {Marker: marker, FromIni: fromIni, AppVersion: appVersion, Rewrite: rewriteVersion}
}

Compat_UpgradeDir(dir, installed := false, imagePaths := unset, startup := false) {
    dir := RmtPaths.Clean(dir)
    Compat_FlushProfile(dir)
    if !startup {
        for core in ["MainSettings.toml", "MacroFile.toml", "RmtVersion.toml"]
            Compat_RequireReadableToml(RmtPaths.Join(dir, core))
    }
    check := Compat_CheckVersion(dir)
    ; F1～F3 保留旧指令字段和条件语义，F4～F6 仍使用独立后台按键库。
    early := RegExMatch(check.Marker, "^1\.3F[1-3]$")
    legacyKeys := RegExMatch(check.Marker, "^1\.3F[1-6]$")
    fromIni := check.FromIni
    appVersion := check.AppVersion
    rewriteVersion := check.Rewrite
    loop files, RmtPaths.Join(dir, "*.toml") {
        CfgInvalidate(A_LoopFileFullPath)
        TomlUtil_Invalidate(A_LoopFileFullPath)
    }
    changed := false
    if (fromIni) {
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
    }
    if (fromIni || early)
        Compat13_UpgradeProfile(dir, fromIni)
    if (rewriteVersion)
        changed := Compat13_UpgradeRuns(dir) || changed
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
    if (fromIni || early)
        changed := Compat13_UpgradeConditionOperands(dir) || changed
    changed := Compat13_UpgradeVariableAssignments(dir) || changed
    if (fromIni || legacyKeys)
        changed := Compat13_UpgradeTargetWindowKeys(dir) || changed
    changed := Compat13_UpgradeSearchCommands(dir, changed ? "" : skip) || changed
    changed := Compat_RepairImagePaths(dir, imagePaths?, startup) || changed
    ; 只记本轮检查前的内容。若迁移改写了文件，下次重新确认，再纳入缓存。
    if (IsObject(skip) && !changed && skip.Count != snapshot["Files"].Count) {
        try Cfg_WriteRoot(snapshot, cache)
    }
    if ((fromIni || RegExMatch(check.Marker, "^1\.3F[1-4]$")) && !installed)
        Compat13_UpgradeSplitTables(dir)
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
            if (IsObject(app) && RmtRelease.Compare(app, current) != 0)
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
        Compat_SourceStamp(current, &bytes)
        Cfg_RequireSpace(paths.Stage, bytes)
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
        try FileSetTime(A_Now, paths.Backup, "C", "D")
        ; 替换更新已保存旧配置。升级确认成功后才合并完全相同的副本，保留回退记录指定的目录。
        try return RmtSettingsHistory.ReuseBackup(paths.Backup, true)
        return paths.Backup
    } finally {
        MacroFile := oldMacro
        TimingFile := oldTiming
        Compat_ClearStage(paths.Stage)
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
    ; 升级确认早于常规启动预检，先准备 XAML 运行环境，旧配置只读。
    if (!RuntimePrecheck())
        ExitApp()
    IconFontStartupCheck()
    main := RmtPaths.Join(root, "Setting\MainSettings.toml")
    MainSoftData.Lang := CfgRead(main, "UserSettings", "Lang", "简中")
    if (!FileExist(main) && FileExist(RmtPaths.Join(root, "Setting\MainSettings.ini")))
        MainSoftData.Lang := IniRead(RmtPaths.Join(root, "Setting\MainSettings.ini"), "UserSettings", "Lang", "简中")
    LangInitSetting()
    LangKeysInit()
    message := GetLang("发现旧版配置，是否升级？升级前将自动备份，完成后重启软件。选择否将退出，不修改配置。")
    if (!RmtDialog.StartupConfirm(message, GetLang("配置升级"), 2))
        ExitApp()
    try {
        Compat_UpgradeInstalledSettings(root)
        Run(RmtCmdHostCommand("/restart") RmtCmdLaunchOptions(A_Args), root)
    } catch as err {
        try RMTLogConfig("配置升级", err.Message, RMT_LV_ERROR)
        RmtDialog.Info(GetLang("配置升级失败，原配置已保留，请检查后重试。") "`n" err.Message, GetLang("配置升级"))
    }
    ExitApp()
}

Compat_RepairImagePaths(dir, imagePaths := unset, startup := false) {
    changed := false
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
    return changed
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

; 切换备份时，磁盘上的 Setting 仍是切换前的内容。只从暂存副本取配置内的图片，
; 保存最终路径，避免缺图时误用当前方案的同名文件，或把临时目录写回指令。
Compat_MissingImage(paths, value) {
    if !paths.HasOwnProp("Missing")
        throw Error(GetLang("找不到图片文件") " " value)
    paths.Missing[value] := true
    return false
}

Compat_RestoreImage(stage, data, paths) {
    original := RmtPaths.Native(data.SearchImagePath)
    value := original
    if (InStr(value, "{") || !InStr(value, "\"))
        return false
    if paths.Has(value) {
        data.SearchImagePath := paths[value]
        return original !== paths[value]
    }
    dest := paths.Destination
    absolute := RmtPaths.IsAbsolute(value)
    relative := ""
    if (absolute && RmtPaths.Contains(dest, value, false))
        relative := RmtPaths.RelativeTo(value, dest)
    else if RegExMatch(value, "i)(?:^|\\)(?:Setting|SettingOld\\[^\\]+)\\([^\\]+)\\(Images\\.+)$", &m) {
        ; 引用其他方案时按原方案取图，不能用本方案的同名图片替代。
        SplitPath(dest, &profile)
        if (m[1] = profile)
            relative := m[2]
        else {
            tree := RmtPaths.Parent(stage)
            other := RmtPaths.Clean(RmtPaths.Join(tree, m[1] "\" m[2]))
            if (!Compat_IsSettingName(m[1]) || !RmtPaths.Contains(tree, other, false))
                throw Error(GetLang("找不到图片文件") " " value)
            if !RmtPaths.HasData(other)
                return Compat_MissingImage(paths, value)
            value := other
            absolute := true
        }
    }
    else if RegExMatch(value, "i)^(?:\.\\)?(Images\\.+)$", &m)
        relative := m[1]
    else if !absolute
        return false

    if (relative != "") {
        source := RmtPaths.Clean(RmtPaths.Join(stage, relative))
        if !RmtPaths.Contains(stage, source, false)
            throw Error(GetLang("找不到图片文件") " " value)
        if !RmtPaths.HasData(source)
            return Compat_MissingImage(paths, value)
        if RegExMatch(relative, "i)^Images\\ScreenShot\\[^.\\]+$")
            source := StoreSearchImage(source, stage, true)
    } else {
        ; 外部绝对路径不按 Images 后缀猜测，以实际文件为准，同名自动另存。
        if !RmtPaths.HasData(value)
            return Compat_MissingImage(paths, value)
        source := StoreSearchImage(value, stage, true)
        if !RmtPaths.Contains(stage, source, false)
            throw Error(GetLang("图片处理失败") " " original)
    }
    target := RmtPaths.Join(dest, RmtPaths.RelativeTo(source, stage))
    paths[original] := target
    if (target == data.SearchImagePath)
        return false
    data.SearchImagePath := target
    return true
}

CompatPathTarget(settingDir, Data, imagePaths := unset) {
    if (!IsObject(Data) || !ObjHasOwnProp(Data, "SearchImagePath") || Data.SearchImagePath == "")
        return false
    if IsSet(imagePaths) && imagePaths.HasOwnProp("Destination")
        return Compat_RestoreImage(settingDir, Data, imagePaths)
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
    ; 解包时只认包内资源，不能从覆盖目标借用同名图片。
    if IsSet(imagePaths) && imagePaths.HasOwnProp("FromPackage")
        return false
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

Compat_NextProfileName(root, names, name) {
    used := Map()
    used.CaseSense := "Off"
    for existing in names
        used[existing] := true
    loop {
        next := IncrementTextNumber(name)
        if (next = name)
            throw Error(GetLang("配置名已存在"))
        name := next
        if !Compat_IsSettingName(name)
            throw Error(GetLang("配置名不符合文件目录命名规则，请修改"))
        if !used.Has(name) && !FileExist(RmtPaths.Join(root, name))
            return name
    }
}

; 文件名、大小和原始写入时间覆盖指令、面板、图片及子目录。检查目录后再下钻。
Compat_SourceStamp(root, &bytes := unset) {
    bytes := 0
    Compat_RejectReparseAncestors(root)
    if !DirExist(root)
        throw Error(GetLang("源配置目录不存在"))
    pending := [root], entries := ""
    while pending.Length {
        dir := pending.Pop()
        loop files, RmtPaths.Join(dir, "*"), "FD" {
            file := A_LoopFileFullPath
            FolderPackager._RejectReparsePoint(file)
            folder := InStr(A_LoopFileAttrib, "D")
            entries .= RmtPaths.RelativeTo(file, root) "|" (folder ? "D" : FileStamp(file)) Chr(10)
            if !folder
                bytes += A_LoopFileSize
            if folder
                pending.Push(file)
        }
    }
    return Sort(entries, "C")
}

; 标量配置层对解析失败返回空表。备份和合并不能用空表覆盖原文件。
Compat_RequireReadableToml(path) {
    if !FileExist(path) || !FileGetSize(path)
        return
    TomlUtil_Invalidate(path)
    if !TomlUtil_Valid(TomlUtil_Read(path))
        throw Error(GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。") " " path)
}

Compat_RepairProfile(name) {
    dir := RmtSettingsHistory.RequireProfileDirectory(name)
    backup := RmtPaths.App("SettingOld")
    Compat_RejectReparseAncestors(backup)
    Compat_FlushProfile(dir)
    stamp := Compat_SourceStamp(dir, &bytes)
    stage := Compat_StagePaths(backup).Stage
    Cfg_RequireSpace(stage, bytes)
    try {
        DirCopy(dir, stage)
        if !(Compat_SourceStamp(stage) == stamp)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        Compat_ValidateProfile(stage)
        images := RmtPaths.PathMap()
        images.Destination := dir
        images.Missing := Map()
        changed := Compat_UpgradeDir(stage, false, images)
        if images.Missing.Count {
            for value in images.Missing
                throw Error(GetLang("找不到图片文件") " " value)
        }
        if !changed
            return false
        Compat_ValidateProfile(stage)
        Compat_FlushProfile(dir)
        if !(Compat_SourceStamp(dir) == stamp)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        Compat_InstallProfile(stage, dir, backup, name, Compat_ValidateProfile.Bind(dir), dir)
        return true
    } finally Compat_ClearStage(stage)
}

; 按宏表根引用做可达性遍历（兼容共享复制与嵌套分支），删除未被引用的指令配置项。
Compat_CleanProfileDir(dir, clearCache := false) {
    macroPath := RmtPaths.Join(dir, "MacroFile.toml")
    if !FileExist(macroPath)
        return 0
    Compat_RequireReadableToml(macroPath)
    root := TomlUtil_RootMap(macroPath)
    if !(root is Map) || !root.Count
        return 0

    roots := Map()
    for _, seg in root {
        if !(seg is Map)
            continue
        for _, field in ["Macro", "PreMacro", "PostMacro", "StopMacro"] {
            if (seg.Has(field) && seg[field] != "")
                CollectCmdSerialsFromText(GetLangMacro(String(seg[field]), 2), roots)
        }
        if (seg.Has("TimingSerial") && seg["TimingSerial"] != "") {
            ts := ExtractCmdSerial(String(seg["TimingSerial"]))
            if (ts != "")
                roots[ts] := true
        }
    }

    used := MergeUtil.CollectSourceConfigs(dir, roots, false)
    sourceDataFileMap := MergeUtil.BuildSourceDataFileMap(dir)
    deleted := 0
    seenFiles := Map()
    for _, filePath in sourceDataFileMap {
        if (seenFiles.Has(filePath) || !FileExist(filePath))
            continue
        seenFiles[filePath] := true
        fRoot := Cfg_Load(filePath)
        if !(fRoot is Map) || !fRoot.Has(SettingSection)
            continue
        sec := fRoot[SettingSection]
        if !(sec is Map)
            continue
        toDelete := []
        for serial, _ in sec {
            if !used.Has(serial)
                toDelete.Push(serial)
        }
        if !toDelete.Length
            continue
        for serial in toDelete {
            CfgDelete(filePath, SettingSection, serial)
            if (clearCache && MySoftData.DataCacheMap.Has(serial))
                MySoftData.DataCacheMap.Delete(serial)
            deleted += 1
        }
        Cfg_FlushFile(filePath)
    }
    return deleted
}

Compat_CleanProfile(name) {
    dir := RmtSettingsHistory.RequireProfileDirectory(name)
    Compat_FlushProfile(dir)
    return Compat_CleanProfileDir(dir, name == MySoftData.CurSettingName)
}

; 仅检查宏表实际列出的模块和宏。旧版扁平布局没有 table 清单，交由原兼容层转换。
Compat_CheckMacroOrder(path) {
    doc := TomlUtil_Read(path)
    for table in TomlUtil_Tables(doc, "table") {
        id := TomlUtil_Str(table, "id", TomlUtil_Str(table, "symbol", ""))
        if id == ""
            throw Error(GetLang("读取失败：") path)
        for tail in TomlUtil_List(TomlUtil_Table(doc, id), "ModuleOrder") {
            fold := InStr(tail, ".") ? tail : id "." tail
            section := TomlUtil_Table(doc, fold)
            if !TomlUtil_Valid(section)
                throw Error(GetLang("读取失败：") path " " fold)
            for ref in TomlUtil_List(section, "MacroOrder") {
                key := ResolveMacroOrderPath(id, fold, ref)
                if key == "" || !TomlUtil_Valid(TomlUtil_Table(doc, key))
                    throw Error(GetLang("读取失败：") path " " fold " " ref)
            }
        }
    }
}

; 实际安装前按磁盘内容检查，避免标量读取器把损坏的文件降级为空配置。
Compat_ValidateProfile(dir) {
    FolderPackager._RejectReparsePoint(Compat_VersionFile(dir))
    info := Compat_CheckVersion(dir)
    found := false
    for file in ["MainSettings.toml", "MacroFile.toml", "RmtVersion.toml"] {
        path := RmtPaths.Join(dir, file)
        FolderPackager._RejectReparsePoint(path)
        if !FileExist(path)
            continue
        Compat_RequireReadableToml(path)
        if file != "RmtVersion.toml" {
            if !FileGetSize(path)
                throw Error(GetLang("读取失败：") path)
            if file == "MacroFile.toml"
                Compat_CheckMacroOrder(path)
            else if !TomlUtil_Valid(TomlUtil_Table(TomlUtil_Read(path), IniImport_Section()))
                throw Error(GetLang("读取失败：") path)
            found := true
        }
    }
    if found && !info.FromIni
        return
    for file in ["MainSettings.ini", "MacroFile.ini"] {
        path := RmtPaths.Join(dir, file)
        FolderPackager._RejectReparsePoint(path)
        if FileExist(path) {
            if !IniImport_ParseIni(path).Has(IniImport_Section())
                throw Error(GetLang("读取失败：") path)
            found := true
        }
    }
    if !found
        throw Error(GetLang("所选目录中没有可导入的配置") " " dir)
}

; 预览、备份和安装共用同一顺序。保留可识别但未登记的旧配置。
Compat_TreeProfiles(root, validate := true, &selected := unset) {
    path := RmtPaths.Join(root, "MainSettings.toml")
    ini := RmtPaths.Join(root, "MainSettings.ini")
    FolderPackager._RejectReparsePoint(path)
    FolderPackager._RejectReparsePoint(ini)
    if FileExist(path) {
        Compat_RequireReadableToml(path)
        CfgInvalidate(path)
        data := Cfg_Load(path)
    } else if FileExist(ini)
        data := IniImport_ParseIni(ini)
    else
        throw Error(GetLang("请选择另一份 RMT 的 Setting 文件夹。"))
    if !data.Has("UserSettings")
        throw Error(GetLang("读取失败：") path)
    names := RmtPaths.PathMap()
    loop files, RmtPaths.Join(root, "*"), "D" {
        dir := A_LoopFileFullPath
        FolderPackager._RejectReparsePoint(dir)
        for file in ["MacroFile.toml", "MacroFile.ini", "MainSettings.toml", "MainSettings.ini"] {
            if FileExist(RmtPaths.Join(dir, file)) {
                if !Compat_IsSettingName(A_LoopFileName)
                    throw Error(GetLang("配置名不符合文件目录命名规则，请修改") " " A_LoopFileName)
                if validate
                    Compat_ValidateProfile(dir)
                else {
                    FolderPackager._RejectReparsePoint(Compat_VersionFile(dir))
                    Compat_CheckVersion(dir)
                }
                names[A_LoopFileName] := A_LoopFileName
                break
            }
        }
    }
    profiles := []
    for name in StrSplit(data["UserSettings"].Get("SettingArrStr", ""), "π") {
        if names.Has(name)
            profiles.Push(names.Delete(name))
    }
    for name in names
        profiles.Push(name)
    if !profiles.Length
        throw Error(GetLang("所选目录中没有可导入的配置"))
    selected := profiles[1]
    requested := data["UserSettings"].Get("CurSettingName", "")
    for name in profiles {
        if name = requested {
            selected := name
            break
        }
    }
    return profiles
}

Compat_SyncBackupCount(root) {
    path := RmtPaths.Join(root, "MainSettings.toml")
    if (!IsSet(SettingFile) || RmtPaths.Clean(path) != RmtPaths.Clean(SettingFile))
        return
    Compat_RequireReadableToml(path)
    if (CfgRead(path, "UserSettings", "MacroTotalCount", "") != MySoftData.MacroTotalCount)
        CfgWrite(MySoftData.MacroTotalCount, path, "UserSettings", "MacroTotalCount")
    Cfg_FlushFile(path)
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
    backup := RmtPaths.Join(backupRoot, prefix A_Now "-" nonce)
    if (FileExist(staged) || FileExist(backup))
        throw Error(GetLang("配置导入临时目录已存在，请重试"))
    return {Stage: staged, Backup: backup}
}

; 单配置备份以原名作为子目录，避免把玩家文件和备份元数据混在一起。
Compat_ProfileArchive(root, kind, name) {
    if !Compat_IsSettingName(name) || !RegExMatch(kind, "^(Deleted|Profile|Rename)$")
        throw ValueError(name)
    Compat_RejectReparseAncestors(root)
    DirCreate(root)
    container := RmtPaths.Join(root, "Single-" kind "-" A_Now "-" DllCall("GetCurrentProcessId", "UInt") "-" Random(100000, 999999))
    if !DllCall("CreateDirectoryW", "Str", container, "Ptr", 0)
        throw OSError()
    return RmtPaths.Join(container, name)
}

; 只尝试移除回滚后留下的空容器，绝不递归清理原配置。
Compat_InstallProfile(staged, dest, backupRoot, name, verify, previous := "", kind := "Profile") {
    archive := previous != "" ? Compat_ProfileArchive(backupRoot, kind, name) : ""
    try {
        if previous != "" {
            if !DirExist(previous)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
            Compat_RejectReparseAncestors(previous)
            Compat_CheckPlainTree(previous)
            Compat_CheckVersion(previous)
        }
        Compat_InstallStagedTree(staged, dest, archive, verify, previous)
    } finally {
        if archive != "" && !DirExist(archive)
            try DirDelete(RmtPaths.Parent(archive))
    }
}

; 失败副本的延迟写入绝不能在回滚后落入同路径的原配置。
Compat_DiscardPendingTree(dir) {
    global Cfg_Dirty, Cfg_BatchDirty
    for pending in [Cfg_Dirty, Cfg_BatchDirty] {
        for file in pending.Clone() {
            if RmtPaths.Contains(dir, file, false) {
                pending.Delete(file)
                CfgInvalidate(file)
            }
        }
    }
}

Compat_ClearStage(dir) {
    SplitPath(dir, &name)
    if !RegExMatch(name, "^\.import-\d+-\d+$")
        return
    Compat_DiscardPendingTree(dir)
    if DirExist(dir) {
        try {
            Compat_RejectReparseAncestors(dir)
            Compat_CheckPlainTree(dir)
            DirDelete(dir, true)
        } catch as err
            RMTLogConfig("配置导入", err.Message, RMT_LV_WARN)
    }
}

Compat_InstallStagedTree(staged, currentDir, backup, verify, sourceDir := unset) {
    global TomlUtil_Cache, Cfg_BatchDepth
    if Cfg_BatchDepth
        throw Error(GetLang("配置尚未保存，请稍后重试。"))
    previousMode := A_IsCritical
    Critical("On")
    if (!IsSet(sourceDir))
        sourceDir := currentDir
    backedUp := false
    installed := false
    try {
        if (sourceDir != "" && DirExist(sourceDir)) {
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
            if installed {
                Compat_DiscardPendingTree(currentDir)
                DirMove(currentDir, staged)
            }
            if (backedUp)
                DirMove(backup, sourceDir)
        } catch as restoreError {
            throw Error(e.Message "`n" GetLang("恢复原配置失败，备份位于：") backup "`n" restoreError.Message)
        } finally {
            CfgInvalidate()
            TomlUtil_Cache.Clear()
        }
        throw e
    } finally Critical(previousMode)
}

Compat_RepairInstalledSettings(root, profiles) {
    ; 升级时收录的图片路径应指向最终目录。
    for name in profiles
        Compat_UpgradeDir(RmtPaths.Join(root, name))
}

; 在独立目录转换所有配置，通过后才替换当前目录，原配置作为可恢复备份保留。
Compat_ImportSettingsTree(source, currentDir, backupRoot, currentName, report := "", fallbackCount := 0, restore := false, signature := "", confirmMissing := false) {
    source := RmtPaths.Clean(source)
    currentDir := RmtPaths.Clean(currentDir)
    backupRoot := RmtPaths.Clean(backupRoot)
    if (!DirExist(source) || RmtPaths.Contains(currentDir, source) || RmtPaths.Contains(source, currentDir)
        || RmtPaths.Contains(source, backupRoot))
        throw Error(GetLang("请选择与当前配置目录互不包含的其他目录。"))
    if (FileExist(RmtPaths.Join(source, "MacroFile.ini")) || FileExist(RmtPaths.Join(source, "MacroFile.toml")))
        throw Error(GetLang("请选择另一份 RMT 的 Setting 文件夹。"))
    for path in [source, currentDir, backupRoot]
        Compat_RejectReparseAncestors(path)
    initial := Compat_SourceStamp(source, &bytes)
    if signature != "" && !(initial == signature)
        throw Error(GetLang("来源配置已变化，请重新选择。"))
    Compat_CheckVersion(source)
    if !FileExist(RmtPaths.Join(source, "MainSettings.toml")) && !FileExist(RmtPaths.Join(source, "MainSettings.ini")) {
        loop files, RmtPaths.Join(source, "*"), "D"
            Compat_CheckVersion(A_LoopFileFullPath)
        throw Error(GetLang("请选择另一份 RMT 的 Setting 文件夹。"))
    }
    paths := Compat_StagePaths(backupRoot, restore ? "Switch-" : "Migration-")
    staged := paths.Stage
    try {
        if (report)
            report(GetLang("正在复制配置文件"))
        Cfg_RequireSpace(staged, bytes)
        DirCopy(source, staged)
        if !(Compat_SourceStamp(source) == initial) || !(Compat_SourceStamp(staged) == initial)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        missing := Map()
        profiles := Compat_TreeProfiles(staged, true, &sourceSelected)
        Compat_UpgradeDir(staged)
        setting := RmtPaths.Join(staged, "MainSettings.toml")
        ; 迁移使用来源原先启用的配置，来源未记录或已失效时回退到第一项。
        if currentName == ""
            currentName := sourceSelected
        list := ""
        selected := ""
        for i, name in profiles {
            if (report)
                report(GetLang("正在转换配置") " " name, Round(100 * (i - 1) / profiles.Length))
            images := Map()
            images.CaseSense := "Off"
            if restore {
                images.Destination := RmtPaths.Join(currentDir, name)
                images.Missing := missing
            }
            Compat_UpgradeDir(RmtPaths.Join(staged, name), false, images)
            Compat_RebindIcons(RmtPaths.Join(staged, name), RmtPaths.Join(currentDir, name))
            Compat_ValidateProfile(RmtPaths.Join(staged, name))
            list .= (list = "" ? "" : "π") name
            if (name = currentName)
                selected := name
        }
        if (selected = "")
            selected := profiles[1]
        ; 次数属于整套设置。源值缺失时保留当前运行计数，合法的 0 照常迁移。
        macroTotalCount := ReadMacroTotalCount(setting, fallbackCount)
        CfgWrite(macroTotalCount, setting, "UserSettings", "MacroTotalCount")
        CfgWrite(list, setting, "UserSettings", "SettingArrStr")
        CfgWrite(selected, setting, "UserSettings", "CurSettingName")
        CfgWrite(true, setting, "UserSettings", "IsReload")
        CfgFlushDir(staged)

        if (report)
            report(GetLang("正在应用配置"))
        if missing.Count && (!confirmMissing || !confirmMissing.Call(missing))
            return false
        Compat_SyncBackupCount(currentDir)
        ; 恢复已在副本校准到最终路径，不再按文件名猜测缺图的位置。
        verify := restore ? (*) => true : Compat_RepairInstalledSettings.Bind(currentDir, profiles)
        Compat_InstallStagedTree(staged, currentDir, paths.Backup, verify)
        ; DirMove 保留原目录创建时间，备份记录需要显示实际切换时间。
        try FileSetTime(A_Now, paths.Backup, "C", "D")
        backup := paths.Backup
        if restore
            try backup := RmtSettingsHistory.ReuseBackup(backup)
        return {Names: list, Selected: selected, Backup: backup, MacroTotalCount: macroTotalCount}
    } finally {
        ; staged 是在固定备份根下新建的独立目录，与源目录及当前配置不重合。
        Compat_ClearStage(staged)
    }
}

; 轮盘与浮窗图标存的是原机器绝对路径，只重绑副本内确实存在的资源。
Compat_RebindIcons(dir, destination) {
    path := RmtPaths.Join(dir, "MacroFile.toml")
    if !FileExist(path)
        return
    doc := TomlUtil_Read(path)
    if !TomlUtil_Valid(doc)
        throw Error(GetLang("读取失败：") path)
    root := doc.tomap()
    changed := false
    for key, section in root {
        if !(section is Map) || !section.Has("IcoPath")
            continue
        value := RmtPaths.Separators(section["IcoPath"])
        if !RegExMatch(value, "i)(?:^|\\)(Images\\.+)$", &match)
            continue
        source := RmtPaths.Clean(RmtPaths.Join(dir, match[1]))
        if !RmtPaths.Contains(RmtPaths.Join(dir, "Images"), source, false) || !RmtPaths.HasData(source)
            continue
        target := RmtPaths.Join(destination, RmtPaths.RelativeTo(source, dir))
        if target !== value {
            section["IcoPath"] := target
            changed := true
        }
    }
    if changed
        TomlUtil_Write(Compat_UnquoteTomlKeys(root), path)
}

Compat_UpgradeUnpackedProfile(dir, names) {
    dir := RmtPaths.Clean(dir)
    Compat_ValidateProfile(dir)
    imagePaths := Map()
    imagePaths.CaseSense := false
    imagePaths.FromPackage := true
    for path, original in names {
        if (path != original)
            imagePaths[RmtPaths.Join(dir, original)] := RmtPaths.Join(dir, path)
    }
    changed := Compat_UpgradeDir(dir, false, imagePaths)
    Compat_ValidateProfile(dir)
    return changed
}

Compat_UnpackForReview(file, prepared, report := "") {
    Compat_RejectReparseAncestors(prepared.Stage)
    FolderPackager.UnpackFile(file, prepared.Stage, report, &names, true)
    prepared.Names := names
    prepared.Stamp := Compat_SourceStamp(prepared.Stage)
}

Compat_ImportProfilePackage(file, root, backupRoot, name, commit := unset, report := "", overwrite := false, expected := unset, prepared := false) {
    if (!Compat_IsSettingName(name))
        throw Error(GetLang("配置名不符合文件目录命名规则，请修改"))
    dest := RmtPaths.Clean(RmtPaths.Join(root, name))
    backupRoot := RmtPaths.Clean(backupRoot)
    Compat_RejectReparseAncestors(dest)
    Compat_RejectReparseAncestors(backupRoot)
    if !overwrite && FileExist(dest)
        throw Error(GetLang("配置名已存在"))
    replace := overwrite && (DirExist(dest) != "")
    if overwrite && IsSet(expected) && (Type(expected) == "String") != replace
        throw Error(GetLang("来源配置已变化，请重新选择。"))
    paths := prepared ? prepared : Compat_StagePaths(backupRoot, "Profile-")
    try {
        ; 包必须独立成立，禁止借用被覆盖配置的指令和资源。
        if replace {
            Compat_CheckPlainTree(dest)
            Compat_FlushProfile(dest)
            signature := Compat_SourceStamp(dest)
            if IsSet(expected) && !(signature == expected)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
        }
        if prepared {
            if !(Compat_SourceStamp(paths.Stage) == prepared.Stamp)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
            names := prepared.Names
        } else
            FolderPackager.UnpackFile(file, paths.Stage, report, &names, true)
        if (report)
            report(GetLang("正在应用配置"))
        Compat_UpgradeUnpackedProfile(paths.Stage, names)
        Compat_RebindIcons(paths.Stage, dest)
        if replace {
            loop files, RmtPaths.Join(dest, "*") {
                target := RmtPaths.Join(paths.Stage, A_LoopFileName)
                if RegExMatch(A_LoopFileExt, "i)^(txt|md)$") && A_LoopFileName != "使用说明&署名.txt" && !FileExist(target)
                    FileCopy(A_LoopFileFullPath, target)
            }
        }
        images := RmtPaths.PathMap()
        images.FromPackage := true
        verify := IsSet(commit) ? () => (Compat_UpgradeDir(dest, false, images), commit.Call()) : Compat_UpgradeDir.Bind(dest, false, images)
        if replace {
            Compat_FlushProfile(dest)
            if !(Compat_SourceStamp(dest) == signature)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
        }
        Compat_InstallProfile(paths.Stage, dest, backupRoot, name, verify, replace ? dest : "")
    } finally {
        if !prepared
            Compat_ClearStage(paths.Stage)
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
    if FileExist(newDir) && !(rename && oldName = newName && oldName !== newName)
        throw Error(GetLang("配置名已存在"))
    for path in [oldDir, newDir, backupRoot]
        Compat_RejectReparseAncestors(path)
    Compat_CheckPlainTree(oldDir)
    paths := Compat_StagePaths(backupRoot, "Rename-")
    try {
        ; 先改副本，写盘或切换失败时可完整恢复原目录。
        Compat_FlushProfile(oldDir)
        signature := Compat_SourceStamp(oldDir, &bytes)
        Cfg_RequireSpace(paths.Stage, bytes)
        DirCopy(oldDir, paths.Stage)
        if !(Compat_SourceStamp(paths.Stage) == signature)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        Compat_ValidateProfile(paths.Stage)
        rebase := Compat_RebaseProfilePath.Bind(oldDir, newDir, projectDir)
        Compat_RebaseProfileFiles(paths.Stage, rebase)
        main := RmtPaths.Join(paths.Stage, "MainSettings.toml")
        if FileExist(main) && CfgRead(main, "UserSettings", "CurSettingName", "") = oldName {
            CfgWrite(newName, main, "UserSettings", "CurSettingName")
            CfgFlushDir(paths.Stage)
        }
        Compat_ValidateProfile(paths.Stage)
        verify := rename ? () => commit.Call(rebase) : () => (Compat_UpgradeDir(newDir), commit.Call(rebase))
        Compat_FlushProfile(oldDir)
        if !(Compat_SourceStamp(oldDir) == signature)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        Compat_InstallProfile(paths.Stage, newDir, backupRoot, oldName, verify, rename ? oldDir : "", "Rename")
    } finally {
        Compat_ClearStage(paths.Stage)
    }
}

Compat_RebaseProfileFiles(dir, rebase) {
    loop files, RmtPaths.Join(dir, "*.toml") {
        file := A_LoopFileFullPath
        data := TomlUtil_Read(file)
        if (!TomlUtil_Valid(data))
            continue
        root := data.tomap()
        if (Compat_RebaseProfileValues(root, rebase))
            TomlUtil_Write(Compat_UnquoteTomlKeys(root), file)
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
