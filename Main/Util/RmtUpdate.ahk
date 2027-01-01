#Requires AutoHotkey v2.0
#Include RmtRelease.ahk

class RmtUpdate {
    static Scan := ""
    static Available := ""
    static CheckResult := ""
    static Offering := false

    static Check(automatic := false, owner := 0) {
        if (!MainSoftData.IsDataReport) {
            if (!automatic)
                RmtDialog.Info(GetLang("请先在设置中开启在线功能。"), GetLang("检查更新"), owner)
            return
        }
        if (this.Offering)
            return
        if (IsObject(this.Scan)) {
            if (!automatic) {
                this.Scan.Manual := true
                this.Scan.Owner := owner
            }
            return
        }
        stage := ""
        try {
            helper := RmtPaths.Script("Thread\Update.exe")
            ; 开发运行始终使用源码，避免残留的旧更新器沿用已停用的接口。
            if (!A_IsCompiled)
                command := '"' RmtPaths.Interpreter '" /ErrorStdOut "' RmtPaths.Script("Thread\Update.ahk") '"'
            else if (FileExist(helper))
                command := '"' helper '"'
            else
                throw Error(GetLang("无法启动更新程序。"))

            stage := this.NewStage()
            Run(command ' --check "' stage '" "' RMT_VERSION '"', RmtPaths.Script(), "Hide", &pid)
            handle := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", pid, "Ptr")
            timer := this.Poll.Bind(this)
            this.Scan := {Stage: stage, Pid: pid, Handle: handle, Timer: timer, Manual: !automatic, Owner: owner,
                Deadline: A_TickCount + 40000}
            static cleanup := ObjBindMethod(RmtUpdate, "DiscardScan")
            OnExit(cleanup)
            this.SyncHelp()
            SetTimer(timer, 140)
        } catch {
            if (stage != "")
                try DirDelete(stage, true)
            this.SetCheckResult()
        }
    }

    static Poll(*) {
        scan := this.Scan
        if (!IsObject(scan))
            return
        waiting := scan.Handle ? DllCall("WaitForSingleObject", "Ptr", scan.Handle, "UInt", 0, "UInt") == 258
            : ProcessExist(scan.Pid)
        if (waiting && A_TickCount < scan.Deadline)
            return
        this.EndScan(scan)
        try {
            if (!MainSoftData.IsDataReport)
                return
            if (waiting)
                throw Error("Release check timed out.")
            response := JSON.parse(FileRead(RmtPaths.Join(scan.Stage, "result.json"), "UTF-8"), , false)
            if (response.error != "")
                throw Error(response.error)
            current := RmtRelease.Version(RMT_VERSION)
            arch := A_PtrSize == 8 ? "x64" : "x86"
            ready := RmtRelease.Ready(response.assets)
            latest := RmtRelease.Select(ready, current, arch, A_Is64bitOS, !scan.Manual)
            asset := scan.Manual ? latest : RmtRelease.Select(ready, current, arch, A_Is64bitOS, true,
                CfgRead(SettingFile, SettingSection, "RmtSkippedStableVersion", ""),
                CfgRead(SettingFile, SettingSection, "RmtSkippedPreviewVersion", ""))
            pending := !IsObject(latest) && IsObject(RmtRelease.Select(response.assets, current, arch, A_Is64bitOS, !scan.Manual))
            if IsObject(asset) {
                asset.urls := [asset.url]
                for other in ready {
                    if (other.name == asset.name && other.url != asset.url)
                        asset.urls.Push(other.url)
                }
            }
            this.SetCheckResult(latest, asset, pending)
            if (IsObject(asset))
                this.ShowAvailable(scan.Owner)
        } catch
            this.SetCheckResult()
        finally
            try DirDelete(scan.Stage, true)
    }

    static EndScan(scan) {
        SetTimer(scan.Timer, 0)
        if (scan.Handle)
            DllCall("CloseHandle", "Ptr", scan.Handle)
        this.Scan := ""
    }

    static DiscardScan(*) {
        if (IsObject(this.Scan)) {
            scan := this.Scan
            this.EndScan(scan)
            try DirDelete(scan.Stage, true)
        }
    }

    static HelpStatus() {
        if (!MainSoftData.IsDataReport)
            return ""
        if (IsObject(this.Scan))
            return GetLang("正在检查发行版本…")
        result := this.CheckResult
        if (IsObject(result))
            return Format(GetLang("有新版本 {}"), "RMTv" result.version.label)
        if (result == "error")
            return GetLang("检查或启动更新失败。")
        if (result == "pending")
            return GetLang("更新源同步中，请稍后再试。")
        if (result == "current")
            return GetLang("已是最新版本")
        return ""
    }

    static SyncHelp() {
        status := this.HelpStatus()
        try MyMainWin.ui.BatchUpdate([
            {ControlName: "HelpUpdateDot", PropertyName: "Visibility", Value: MainSoftData.IsDataReport && IsObject(this.Available) ? "Visible" : "Collapsed"},
            {ControlName: "HelpUpdateStatus", PropertyName: "Text", Value: status},
            {ControlName: "HelpUpdateStatus", PropertyName: "Visibility", Value: status != "" ? "Visible" : "Collapsed"}])
    }

    ; 省略结果表示检查失败，成功检查后没有更高版本才显示已是最新。
    static SetCheckResult(latest := unset, asset := "", pending := false) {
        this.CheckResult := !IsSet(latest) ? "error" : IsObject(latest) ? latest : pending ? "pending" : "current"
        this.Available := asset
        this.SyncHelp()
    }

    static ShowAvailable(owner) {
        this.Offering := true
        try this.Offer(RmtRelease.Version(RMT_VERSION), this.Available, A_PtrSize == 8 ? "x64" : "x86", owner)
        catch as err
            this.ReportError(err.Message, owner)
        finally this.Offering := false
    }

    static ReportError(detail, owner) {
        RMTLogSys(RMT_LV_WARN, "Update", detail)
        RmtDialog.Info(GetLang("检查或启动更新失败。") "`n" detail, GetLang("检查更新"), owner)
    }

    static NewStage() {
        stage := RmtPaths.Script("Cache\RMT-Update-" ProcessExist() "-" A_TickCount "-" Random(100000, 999999))
        DirCreate(stage)
        return stage
    }

    static Offer(current, asset, arch, owner) {
        upgrade := asset.version.preview
            ? GetLang("发现新的测试版 {}。是否更新？")
            : (current.preview ? GetLang("正式版 {} 已发布。是否从测试版更新？") : GetLang("发现新的正式版 {}。是否更新？"))
        helper := RmtPaths.Script("Thread\Update.exe")
        ; Windows 7 自带 PowerShell 2，无法运行更新脚本。先判断再允许退出主程序。
        manual := VerCompare(A_OSVersion, "6.2") < 0
            && RegRead("HKLM\SOFTWARE\Microsoft\PowerShell\3\PowerShellEngine", "PowerShellVersion", "") == ""
        canReplace := !manual && asset.arch == arch && A_IsCompiled && FileExist(helper)
        hint := asset.arch != arch ? GetLang("该发行包的架构与当前程序不同。")
            : GetLang("当前程序无法执行替换更新。")
        options := {Checkbox: GetLang("跳过此版本的自动提醒"), Checked: false, Disabled: canReplace ? 0 : 1, DisabledHint: hint}
        replaceText := GetLang("替换更新")
        downloadText := manual ? GetLang("用浏览器下载") : GetLang("下载整包")
        message := Format(upgrade, "RMTv" asset.version.label " (" asset.arch ")")
            . "`n" Format(GetLang("当前版本 {}"), "RMTv" current.label)
        if (manual)
            message .= "`n" GetLang("系统自带的 PowerShell 版本过低，请用浏览器下载整包并手动安装。")
        result := RmtDialog._Show(message, GetLang("软件更新"), [replaceText, downloadText, GetLang("取消")],
            Chr(0xE9CE), "{DynamicResource Accent}", owner, options)
        if (options.Checked) {
            CfgWrite(asset.version.label, SettingFile, SettingSection,
                asset.version.preview ? "RmtSkippedPreviewVersion" : "RmtSkippedStableVersion")
            CfgFlushAll()
            this.Available := ""
            this.SyncHelp()
        }
        if (result == replaceText && canReplace && !(backup := this.PrepareReplacement(owner)))
            return
        if ((result == replaceText && canReplace) || result == downloadText) {
            url := RmtDownloadSource.Choose(GetLang("请选择软件更新的下载源。"), GetLang("软件更新"), asset.urls, owner)
            if (url == "")
                return
            asset := asset.Clone()
            asset.url := url
        }
        if (result == replaceText && canReplace)
            this.Start(helper, asset, "", true, false, backup)
        else if (result == downloadText) {
            if (manual) {
                Run(asset.url)
                return
            }
            if (!FileExist(helper))
                throw Error(GetLang("无法启动更新程序。"))
            SplitPath(RmtPaths.Script(), , &parent)
            destination := RmtPaths.Join(parent, "RMTv" asset.version.label)
            if (FileExist(destination)) {
                RmtDialog.Info(GetLang("新版目录已存在，请先移动或重命名该目录。") "`n" destination, GetLang("下载整包"), owner)
                return
            }
            path := RmtPaths.Script("Cache\Downloads\" asset.name)
            this.Start(helper, asset, path, false, true)
        }
    }

    static PrepareReplacement(owner) {
        if (!RmtDialog.Confirm(GetLang("确定替换更新吗？确认后将自动备份当前配置，并退出 RMT 进行更新。"), GetLang("替换更新"), owner))
            return false
        try {
            backup := RmtProgress.Run(GetLang("替换更新"), GetLang("正在备份配置…"),
                (pg) => this.BackupCurrentConfig(ObjBindMethod(pg, "Report")), owner)
        } catch as err {
            RMTLogSys(RMT_LV_WARN, "Update", "配置备份失败，已取消替换更新: " err.Message)
            RmtDialog.Info(GetLang("配置备份失败，已取消替换更新。") "`n" err.Message, GetLang("替换更新"), owner)
            return false
        }
        RmtDialog.Info(Format(GetLang("已自动备份当前配置到：{}"), backup)
            . "`n`n" GetLang("如果升级后出现任何报错，可以使用旧版本导入此备份配置。")
            . "`n`n" GetLang("欢迎反馈升级后遇到的各种问题，我们会尽力维护。"), GetLang("替换更新"), owner)
        return backup
    }

    static Previous() {
        if !A_IsCompiled
            return false
        return this.PreviousAt(RmtPaths.Script(), RmtPaths.ScriptFile)
    }

    static PreviousAt(root, program) {
        if FileExist(RmtPaths.Join(root, "Thread\Update.exe")) {
            snapshot := this.ProgramSnapshot(root, program)
            if snapshot
                return snapshot
        }
        ; 1.3F7 等旧更新器完成替换后只保留配置。仅提供人工恢复入口，不交给更新器。
        latest := false
        current := RmtRelease.Version(RMT_VERSION)
        loop files, RmtPaths.Join(root, "SettingOld\Update-*"), "D" {
            if InStr(A_LoopFileAttrib, "L") || !RegExMatch(A_LoopFileName, "^Update-([\d.F]+)-(\d{14})-\d+-\d+$", &m)
                continue
            version := RmtRelease.Version(m[1])
            if (!version || RmtRelease.Compare(version, current) >= 0 || (latest && latest.UpdatedAt >= m[2]))
                continue
            try {
                path := A_LoopFileFullPath
                Compat_RejectReparseAncestors(path)
                if (FormatTime(m[2], "yyyyMMddHHmmss") != m[2]
                    || !(FileExist(RmtPaths.Join(path, "MainSettings.toml")) || FileExist(RmtPaths.Join(path, "MainSettings.ini"))))
                    continue
                latest := {Dir:"", Version:version.label, Config:A_LoopFileName, UpdatedAt:m[2]}
            }
        }
        return latest
    }

    ; 自动回退只接受当前程序对应的已提交事务。
    static ProgramSnapshot(root, program) {
        loop files, RmtPaths.Join(root, ".rmt-update-*"), "D" {
            dir := A_LoopFileName
            if !RegExMatch(dir, "^\.rmt-update-[a-f0-9]{32}$") || InStr(A_LoopFileAttrib, "L")
                continue
            try {
                path := A_LoopFileFullPath
                if FileExist(RmtPaths.Join(path, "pending.json"))
                    continue
                recordPath := RmtPaths.Join(path, "previous.json")
                record := JSON.parse(FileRead(recordPath, "UTF-8"), , false)
                if (record.To != RMT_VERSION || !RmtRelease.Version(record.From)
                    || !RegExMatch(record.Config, "^Update-[\d.F-]+$") || !RegExMatch(record.Original, "i)^RMT(?:v[\d.F]+)?\.exe$")
                    || !FileExist(RmtPaths.Join(path, "backup\" record.Original))
                    || !FileExist(RmtPaths.Join(root, "SettingOld\" record.Config "\MainSettings.toml")))
                    continue
                if (record.Installed = RmtPaths.FileSha256(program))
                    return {Dir: dir, Version: record.From, Current: record.To, Original: record.Original,
                        Config: record.Config, UpdatedAt: this.UpgradeTime(record, recordPath)}
            }
        }
        return false
    }

    static UpgradeTime(record, path) {
        ; 旧版在替换完成时一次性写入 previous.json，备份目录时间则早于下载完成。
        if record.HasOwnProp("UpdatedAt") && RegExMatch(record.UpdatedAt, "^\d{14}$") {
            try {
                if (FormatTime(record.UpdatedAt, "yyyyMMddHHmmss") == record.UpdatedAt)
                    return record.UpdatedAt
            }
        }
        return FileGetTime(path, "M")
    }

    static Rollback(previous, owner) {
        try {
            if (previous.Dir == "") {
                latest := this.Previous()
                if (!latest || latest.Dir != "" || latest.Config != previous.Config)
                    throw Error(GetLang("回退记录已失效，请重新打开软件检查。"))
                config := RmtPaths.Script("SettingOld\" latest.Config)
                message := Format(GetLang("没有可用的旧版程序快照。请单独运行 RMT v{}，导入以下配置备份。"), latest.Version) "`n`n" config
                if (RmtDialog.Choose(message, GetLang("版本回退"), [GetLang("取消"), GetLang("打开目录")], owner, 0, 1) == 2) {
                    Compat_RejectReparseAncestors(config)
                    if DirExist(config)
                        Run('explorer.exe "' config '"')
                }
                return
            }
            if !SettingMgrGui.ConfirmRollback(previous, owner)
                return
            ; 界面打开期间备份可能已被移除或替换，不能回退到未经确认的记录。
            latest := this.Previous()
            if (!latest || latest.Dir != previous.Dir || latest.Version != previous.Version
                || latest.Config != previous.Config || latest.Original != previous.Original || latest.UpdatedAt != previous.UpdatedAt)
                throw Error(GetLang("回退记录已失效，请重新打开软件检查。"))
            config := RmtPaths.Script("SettingOld\" latest.Config)
            Compat_RejectReparseAncestors(config)
            Compat_CheckPlainTree(config)
            Compat_TreeProfiles(config)
            ; 退出后更新器将完整 Setting 移入 SettingOld，包含退出时写入的最后一次修改。
            this.FlushCurrentConfig()
            this.Start(RmtPaths.Script("Thread\Update.exe"), previous, "", true, false, "", true)
        } catch as err {
            RmtDialog.Info(err.Message, GetLang("版本回退"), owner)
        }
    }

    ; 旧更新器只允许既有资源目录，整包通过 Thread 暂存文档与内置主题。
    ; 首次启动复制成功后再清理暂存；失败保留源文件，下次可重试。
    static RestoreBundledDocs(root) {
        root := RmtPaths.Clean(root)
        restored := false
        ; 只归位随包文档和内置主题，不合并用户知识库。
        for paths in [["Thread\UpgradeDocs", "Docs"], ["Thread\UpgradeThemes", "Themes\builtin"]] {
            source := RmtPaths.Join(root, paths[1])
            if (!DirExist(source))
                continue
            try {
                target := RmtPaths.Join(root, paths[2])
                if (paths[2] == "Docs") {
                    DirCreate(target)
                    if (FileExist(RmtPaths.Join(source, "index.html")))
                        FileMove(RmtPaths.Join(source, "index.html"), RmtPaths.Join(target, "index.html"), true)
                    if (DirExist(RmtPaths.Join(source, "Knowledge"))) {
                        DirCopy(RmtPaths.Join(source, "Knowledge"), RmtPaths.Join(target, "Knowledge"), 1)
                        DirDelete(RmtPaths.Join(source, "Knowledge"), true)
                    }
                    ; 非空时保留其余文件，不递归清空整个中转目录。
                    try DirDelete(source)
                } else {
                    DirCopy(source, target, 1)
                    DirDelete(source, true)
                }
                restored := true
            } catch as err {
                RMTLogSys(RMT_LV_WARN, "Update", "升级资源归位失败: " paths[1] " " err.Message)
            }
        }
        return restored
    }

    static FlushCurrentConfig() {
        global Cfg_Dirty
        source := RmtPaths.App("Setting")
        parent := RmtPaths.App("SettingOld")
        Compat_RejectReparseAncestors(source)
        Compat_RejectReparseAncestors(parent)
        Compat_CheckPlainTree(source)
        Compat_SyncBackupCount(source)
        Compat_FlushSettingsTree(source)
        CfgFlushAll()
        if (Cfg_Dirty.Count)
            throw Error(GetLang("配置尚未保存，请稍后重试。"))
        return source
    }

    static BackupCurrentConfig(report, name := "") {
        source := this.FlushCurrentConfig()
        parent := RmtPaths.App("SettingOld")
        if (name != "" && (!Compat_IsSettingName(name) || StrLen(name) > 64))
            throw Error(GetLang("配置名不符合文件目录命名规则，请修改"))
        prefix := name == "" ? "Update-" RMT_VERSION "-" A_Now "-" A_TickCount "-" Random(100000, 999999)
            : "Manual-" A_Now "-" Random(100000, 999999) "-" name
        backup := RmtPaths.Join(parent, prefix)
        stage := Compat_StagePaths(parent).Stage
        report(GetLang("正在复制配置文件"))
        try {
            stamp := Compat_SourceStamp(source, &bytes)
            Cfg_RequireSpace(stage, bytes)
            DirCopy(source, stage)
            if !(Compat_SourceStamp(stage) == stamp) || !(Compat_SourceStamp(source) == stamp)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
            ; 命名备份只改副本，在外部文件仍可用时收录图片，恢复时无需依赖原文件。
            if (name != "") {
                for profile in Compat_TreeProfiles(stage) {
                    images := Map()
                    images.CaseSense := "Off"
                    images.Destination := RmtPaths.Join(source, profile)
                    Compat_RepairImagePaths(RmtPaths.Join(stage, profile), images)
                    Compat_ValidateProfile(RmtPaths.Join(stage, profile))
                }
            }
            DirMove(stage, backup)
        } finally {
            Compat_ClearStage(stage)
        }
        return backup
    }

    ; 更新器确认启动后通知主进程自行退出，正常执行宏停止、配置落盘和组件清理。
    static WatchPortableLaunch(watcher) {
        if (!ProcessExist(watcher.Pid)) {
            SetTimer(watcher.Timer, 0)
            return
        }
        if (FileExist(RmtPaths.Join(watcher.Stage, "launch-request"))) {
            SetTimer(watcher.Timer, 0)
            ExitApp()
        }
    }

    static Start(helper, asset, path, replace, overwrite := false, backup := "", rollback := false) {
        stage := this.NewStage()
        pid := 0
        try {
            texts := Map("是", GetLang("是"), "否", GetLang("否"), "确定", GetLang("确定"),
                "软件更新", GetLang("软件更新"), "等待 RMT 退出…", GetLang("等待 RMT 退出…"),
                "正在下载更新包…", GetLang("正在下载更新包…"),
                "正在验证更新包…", GetLang("正在验证更新包…"),
                "正在解压更新包…", GetLang("正在解压更新包…"), "正在替换程序文件…", GetLang("正在替换程序文件…"),
                "正在备份配置…", GetLang("正在备份配置…"), "正在恢复原程序…", GetLang("正在恢复原程序…"), "更新失败。", GetLang("更新失败。"),
                "正在复制配置文件", GetLang("正在复制配置文件"),
                "下载完成，是否启动新版本？选择是将关闭当前软件并打开新版本。", GetLang("下载完成，是否启动新版本？选择是将关闭当前软件并打开新版本。"),
                "更新包已保存。", GetLang("更新包已保存。"), "更新已完成，无法自动启动 RMT。", GetLang("更新已完成，无法自动启动 RMT。"))
            enginePid := 0
            if (XAMLHost.daemonHwnd)
                try enginePid := WinGetPID("ahk_id " XAMLHost.daemonHwnd)
            job := {parent: ProcessExist(), engine: enginePid, root: RmtPaths.Script(), original: RmtPaths.ScriptFile,
                mode: rollback ? "rollback" : replace ? "replace" : "download", texts: texts}
            if rollback {
                job.previous := asset.Dir
                job.launcher := asset.Original
                job.version := RMT_VERSION
            } else {
                job.path := path, job.overwrite := overwrite, job.name := asset.name, job.url := asset.url
                job.digest := asset.digest, job.bytes := asset.bytes, job.arch := asset.arch
                if replace {
                    SplitPath(backup, &config)
                    job.config := config, job.version := RMT_VERSION, job.target := asset.version.label
                }
            }
            if (!replace) {
                ; 下载前冻结已保存的配置，后台复制期间不会读到半次修改。
                global Cfg_Dirty
                loop files, RmtPaths.Script("Setting\*"), "D"
                    Compat_FlushProfile(A_LoopFileFullPath)
                CfgFlushAll()
                if (Cfg_Dirty.Count)
                    throw Error(GetLang("配置尚未保存，请稍后重试。"))
                source := RmtPaths.Script("Setting")
                if (DirExist(source)) {
                    Compat_CheckPlainTree(source)
                    Compat_SourceStamp(source, &bytes)
                    Cfg_RequireSpace(stage, bytes)
                    DirCopy(source, RmtPaths.Join(stage, "Setting"))
                    CfgWrite(RMT_VERSION, Compat_VersionFile(RmtPaths.Join(stage, "Setting")), "RMT", "AppVersion")
                    CfgFlushDir(RmtPaths.Join(stage, "Setting"))
                }
                job.portable := true
                job.settings := RmtPaths.Join(stage, "Setting")
            }
            FileAppend(JSON.stringify(job, 0), RmtPaths.Join(stage, "job.json"), "UTF-8")
            runner := RmtPaths.Join(stage, "Update.exe")
            FileCopy(helper, runner)
            Run('"' runner '"', stage, , &pid)
            start := A_TickCount
            while (!FileExist(RmtPaths.Join(stage, "ready"))) {
                if (!ProcessExist(pid) || A_TickCount - start >= 8000)
                    throw Error(GetLang("无法启动更新程序。"))
                Sleep(40)
            }
            if (replace)
                ExitApp()
            else {
                watcher := {Stage: stage, Pid: pid}
                watcher.Timer := this.WatchPortableLaunch.Bind(this, watcher)
                SetTimer(watcher.Timer, 100)
            }
        } catch as e {
            try RMTLogUi("更新", "启动更新失败: " e.Message, RMT_LV_WARN)
            if (pid && ProcessExist(pid)) {
                try FileAppend("", RmtPaths.Join(stage, "cancel"))
            } else
                try DirDelete(stage, true)
            throw
        }
    }
}
