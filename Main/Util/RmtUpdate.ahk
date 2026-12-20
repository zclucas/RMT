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
        } catch as err {
            if (stage != "")
                try DirDelete(stage, true)
            this.ReportCheckError(err.Message, !automatic, owner)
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
            latest := RmtRelease.Select(response.assets, current, arch, A_Is64bitOS, !scan.Manual)
            asset := scan.Manual ? latest : RmtRelease.Select(response.assets, current, arch, A_Is64bitOS, true,
                CfgRead(SettingFile, SettingSection, "RmtSkippedStableVersion", ""),
                CfgRead(SettingFile, SettingSection, "RmtSkippedPreviewVersion", ""))
            this.CheckResult := IsObject(latest) ? latest : "current"
            this.Available := asset
            this.SyncHelp()
            if (IsObject(asset))
                this.ShowAvailable(scan.Owner)
        } catch as err
            this.ReportCheckError(err.Message, scan.Manual, scan.Owner)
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
        if (result == "current")
            return GetLang("已是最新版本")
        if (result == "failed")
            return GetLang("检查更新失败")
        return ""
    }

    static SyncHelp() {
        status := this.HelpStatus()
        try MyMainWin.ui.BatchUpdate([
            {ControlName: "HelpUpdateDot", PropertyName: "Visibility", Value: MainSoftData.IsDataReport && IsObject(this.Available) ? "Visible" : "Collapsed"},
            {ControlName: "HelpUpdateStatus", PropertyName: "Text", Value: status},
            {ControlName: "HelpUpdateStatus", PropertyName: "Visibility", Value: status != "" ? "Visible" : "Collapsed"}])
    }

    static ReportCheckError(detail, show, owner) {
        this.CheckResult := "failed"
        this.SyncHelp()
        this.ReportError(detail, show, owner)
    }

    static ShowAvailable(owner) {
        this.Offering := true
        try this.Offer(RmtRelease.Version(RMT_VERSION), this.Available, A_PtrSize == 8 ? "x64" : "x86", owner)
        catch as err
            this.ReportError(err.Message, true, owner)
        finally this.Offering := false
    }

    static ReportError(detail, show, owner) {
        RMTLogSys(RMT_LV_WARN, "Update", detail)
        if (show)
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
        if (result == replaceText && canReplace && !this.PrepareReplacement(owner))
            return
        if ((result == replaceText && canReplace) || result == downloadText) {
            url := RmtDownloadSource.Choose(GetLang("请选择软件更新的下载源。"), GetLang("软件更新"), asset.url, owner)
            if (url == "")
                return
            asset := asset.Clone()
            asset.url := url
        }
        if (result == replaceText && canReplace)
            this.Start(helper, asset, "", true)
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
        return true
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

    static BackupCurrentConfig(report) {
        global Cfg_Dirty
        ; 延迟写入失败会留在脏表中，不能把旧磁盘内容误报为已备份。
        source := RmtPaths.Script("Setting")
        ; 所有配置及面板先落盘，再按原目录结构复制整个 Setting。
        loop files, RmtPaths.Join(source, "*"), "D"
            Compat_FlushProfile(A_LoopFileFullPath)
        CfgFlushAll()
        if (Cfg_Dirty.Count)
            throw Error(GetLang("配置尚未保存，请稍后重试。"))
        backup := RmtPaths.Script("SettingOld\Update-" RMT_VERSION "-" A_Now "-" A_TickCount "-" Random(100000, 999999))
        DirCreate(RmtPaths.Script("SettingOld"))
        report(GetLang("正在复制配置文件"))
        DirCopy(source, backup)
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

    static Start(helper, asset, path, replace, overwrite := false) {
        stage := this.NewStage()
        pid := 0
        try {
            texts := Map("软件更新", GetLang("软件更新"), "等待 RMT 退出…", GetLang("等待 RMT 退出…"),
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
                mode: replace ? "replace" : "download", path: path, overwrite: overwrite, name: asset.name, url: asset.url,
                digest: asset.digest, bytes: asset.bytes, arch: asset.arch, texts: texts}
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
