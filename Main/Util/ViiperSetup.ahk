#Requires AutoHotkey v2.0

; 官方 v0.9.0 独立服务端；版本、大小及 SHA-256 来自 GitHub Release 元数据。
class RmtViiperSetup {
    static Version := "v0.9.0"
    static promptQueued := false
    static downloadPromptQueued := false

    ; 只管理本次 RMT 创建的进程句柄，避免 PID 复用或误停外部实例。
    static SessionProcess := 0
    static SessionPid := 0

    static IsRunning() {
        return ProcessExist("viiper.exe") || ProcessExist("viiper-windows-amd64.exe")
    }

    static NeedsService(gamepadOnly := false, inputOnly := false) {
        gamepad := InStr(RmtJoyOutputLabel(MainSoftData.JoyType), "VIIPER-") == 1
        for table in MySoftData.TableInfo {
            if (IsStaticTable(table))
                continue
            for index, item in table.Items {
                if (ParseBoolInt(item.Forbid) || GetItemFoldForbidState(table, index))
                    continue
                if (!gamepadOnly && RuntimeChoice.Key("KeyMode", item.Mode) == "VIIPER")
                    return true
                if (inputOnly || !gamepad)
                    continue
                if (table.Symbol == "Replace" || GetItemFoldData(table, index).kind == "Replace") {
                    if (ReplaceKeysUseJoy(item.Macro))
                        return true
                    continue
                }
                visited := Map()
                for field in ["Macro", "PreMacro", "PostMacro", "StopMacro"]
                    if (this.MacroUsesGamepad(item.%field%, visited))
                        return true
            }
        }
        return false
    }

    static MacroUsesGamepad(macro, visited) {
        for command in SplitMacro(macro) {
            if (InStr(command, "🚫") == 1)
                continue
            params := StrSplit(command, "_")
            name := GetCmdStr(params[1])
            if (visited.Has(command))
                continue
            visited[command] := true
            kind := GetCommandKey(RTrim(name, "0123456789"))
            if (kind == "手柄")
                return true
            if (kind == "按键") {
                SplitSerialTextAndNumbers(name, &text, &serial)
                key := serial != "" ? GetMacroCMDData(name).KeyName : params.Length >= 3 ? params[2] : ""
                if (InStr(key, "Joy"))
                    return true
                continue
            }
            if (kind != "循环" && kind != "如果" && kind != "如果Pro"
                && kind != "搜索" && kind != "搜索Pro" && kind != "搜索All" && kind != "搜索Combo" && kind != "YOLO")
                continue
            data := GetMacroCMDData(name)
            for field in ["LoopBody", "BodyMacro", "TrueMacro", "FalseMacro", "DefaultMacro"]
                if (data.HasOwnProp(field) && this.MacroUsesGamepad(data.%field%, visited))
                    return true
            if (data.HasOwnProp("MacroArr"))
                for branch in data.MacroArr
                    if (this.MacroUsesGamepad(branch, visited))
                        return true
        }
        return false
    }

    static ServiceReady() {
        try {
            reply := ViiperInput.Request("ping", false)
            return reply.Get("server", reply.Get("Server", "")) == "VIIPER"
        }
        return false
    }

    ; 键鼠按会话复用。禁用最后一个宏也不卸载，避免再次启用耗费驱动设备编号。
    static RefreshInput() {
        input := this.NeedsService(false, true)
        if (!input && !this.NeedsService(true))
            return
        this.StartForSession()
        ; Interception 反复挂载会耗尽设备编号。首次输出时由 Key / Mouse 分别创建并复用设备。
        if (!input || !this.IsRunning() || IsInterceptionInstalled())
            return
        for kind in ["mouse", "keyboard"] {
            if (ViiperInput.Streams.Has(kind) || (kind == "keyboard" && ViiperInput.KeyboardFailure != ""))
                continue
            try ViiperInput.Stream(kind)
            catch as err
                RMTLogSys(RMT_LV_WARN, "VIIPER", "预挂载 " kind " 失败: " err.Message)
        }
    }

    static StartForSession() {
        if (this.SessionProcess && DllCall("WaitForSingleObject", "Ptr", this.SessionProcess, "UInt", 0) == 0) {
            ; 服务已退出，旧总线号不能用于新服务。
            ViiperInput.Bus := 0
            ViiperInput.Close()
            this.StopForSession()
        }
        if (this.SessionProcess || this.IsRunning())
            return
        path := this.InstalledPath()
        if (path == "") {
            RMTLogSys(RMT_LV_WARN, "VIIPER", "启用的宏需要 VIIPER，但尚未安装。")
            return
        }
        try {
            ; 托管实例不显示独立托盘、不自更新、不输出独立日志文件。
            command := '"' path '" server --api.addr 127.0.0.1:3242 --usb.addr 127.0.0.1:3241 --no-tray --update-notify none --log.file "" --log.raw-file ""'
            commandBuffer := Buffer((StrLen(command) + 1) * 2, 0)
            StrPut(command, commandBuffer)
            startup := Buffer(A_PtrSize == 8 ? 104 : 68, 0)
            NumPut("UInt", startup.Size, startup)
            process := Buffer(A_PtrSize == 8 ? 24 : 16, 0)
            SplitPath(path, , &directory)
            if (!DllCall("CreateProcessW", "Str", path, "Ptr", commandBuffer, "Ptr", 0, "Ptr", 0,
                "Int", false, "UInt", 0x08000000, "Ptr", 0, "Str", directory, "Ptr", startup, "Ptr", process))
                throw OSError()
            this.SessionProcess := NumGet(process, 0, "Ptr")
            this.SessionPid := NumGet(process, 2 * A_PtrSize, "UInt")
            DllCall("CloseHandle", "Ptr", NumGet(process, A_PtrSize, "Ptr"))
            started := A_TickCount
            while (DllCall("WaitForSingleObject", "Ptr", this.SessionProcess, "UInt", 0) == 0x102) {
                if (this.ServiceReady()) {
                    RMTLogSys(RMT_LV_INFO, "VIIPER", "按启用宏需求启动服务，PID=" this.SessionPid)
                    return
                }
                if (A_TickCount - started >= 5000)
                    break
                Sleep(100)
            }
            throw Error("VIIPER 服务未能在启动等待期内就绪。")
        } catch as error {
            this.StopForSession()
            RMTLogSys(RMT_LV_WARN, "VIIPER", "自动启动失败: " error.Message)
        }
    }

    static StopForSession() {
        handle := this.SessionProcess
        if (!handle)
            return
        this.SessionProcess := 0
        this.SessionPid := 0
        try {
            ; 设备由退出链先释放；仅终止持有原始句柄的自建进程。
            if (DllCall("WaitForSingleObject", "Ptr", handle, "UInt", 0) == 0x102) {
                if (!DllCall("TerminateProcess", "Ptr", handle, "UInt", 0))
                    throw OSError()
                DllCall("WaitForSingleObject", "Ptr", handle, "UInt", 2000)
                RMTLogSys(RMT_LV_INFO, "VIIPER", "已关闭本次 RMT 启动的服务。")
            }
        } catch as error {
            RMTLogSys(RMT_LV_WARN, "VIIPER", "关闭托管服务失败: " error.Message)
        } finally DllCall("CloseHandle", "Ptr", handle)
    }

    static RequestDownload() {
        if (this.downloadPromptQueued || this.Available())
            return
        target := StrLower(this.InstallerPath())
        if (RmtDownloadManager.jobs.Has(target)
            && (RmtDownloadManager.jobs[target].status == "queued" || RmtDownloadManager.jobs[target].status == "downloading"))
            return
        this.downloadPromptQueued := true
        SetTimer(ObjBindMethod(this, "PromptDownload"), -1)
    }

    static PromptDownload(*) {
        try {
            if (!this.Available())
                this.Download()
        } catch as error {
            Toast.Error(error.Message)
        } finally this.downloadPromptQueued := false
    }

    ; x86 与 x64 版 RMT 均按 Windows 原生架构选择内核驱动。
    static Supported() {
        if (!A_Is64bitOS)
            return false
        process := 0, native := 0
        try return DllCall("kernel32\IsWow64Process2", "Ptr", -1, "UShort*", &process, "UShort*", &native) && native == 0x8664
        catch
            return false
    }

    static Spec() {
        name := "viiper-windows-amd64.exe"
        return {name: name, bytes: 13536584,
            hash: "142c144f6abee8b8a5f6a1abbc7018683444de71d2e45102cde6aaab9b2223e6",
            url: "https://github.com/Alia5/VIIPER/releases/download/" this.Version "/" name,
            urls: [RmtAssetsBaseUrl("Common") name,
                "https://github.com/Alia5/VIIPER/releases/download/" this.Version "/" name]}
    }

    static InstallerPath() => RmtPaths.Cache("Downloads\VIIPER\" this.Version "\" this.Spec().name)

    static HasInstaller() {
        try return FileGetSize(this.InstallerPath()) == this.Spec().bytes
        return false
    }

    static RegistryLocation(root, key) {
        previous := A_RegView
        try {
            for view in (A_Is64bitOS ? [64, 32] : [32]) {
                SetRegView(view)
                try {
                    location := RegRead(root "\Software\Microsoft\Windows\CurrentVersion\Uninstall\" key, "InstallLocation")
                    if (location != "")
                        return RTrim(location, "\")
                }
            }
        } finally SetRegView(previous)
        return ""
    }

    ; 注册信息不完整时也能从命令路径识别；只读取文件位置，不执行注册表命令。
    static ExecutablePath(value, directory := false) {
        if (value == "")
            return ""
        expanded := Buffer(65536, 0)
        length := DllCall("ExpandEnvironmentStringsW", "Str", value, "Ptr", expanded, "UInt", 32768, "UInt")
        if (!length || length > 32768)
            return ""
        value := Trim(StrGet(expanded), ' `t`r`n"')
        if (directory)
            value := RmtPaths.Join(value, "viiper.exe")
        else if RegExMatch(value, 'i)^(.+?\.exe)(?:["\s,]|$)', &match)
            value := match[1]
        else
            return ""
        SplitPath(value, &name)
        if (!RegExMatch(name, "i)^viiper(?:-windows-amd64)?\.exe$"))
            return ""
        attributes := FileExist(value)
        return attributes != "" && !InStr(attributes, "D") ? value : ""
    }

    static RegistryExecutable(root, key) {
        previous := A_RegView
        try {
            for view in (A_Is64bitOS ? [64, 32] : [32]) {
                SetRegView(view)
                for field in ["InstallLocation", "DisplayIcon", "UninstallString", "QuietUninstallString", "ModifyPath"] {
                    try {
                        value := RegRead(root "\Software\Microsoft\Windows\CurrentVersion\Uninstall\" key, field)
                        path := this.ExecutablePath(value, field == "InstallLocation")
                        if (path != "")
                            return path
                    }
                }
            }
        } finally SetRegView(previous)
        return ""
    }

    static RunningPath() {
        ; 官方默认使用用户级后台进程，不要求存在名为 VIIPER 的 Windows 服务。
        snapshot := DllCall("CreateToolhelp32Snapshot", "UInt", 2, "UInt", 0, "Ptr")
        if (snapshot == -1)
            return ""
        entry := Buffer(A_PtrSize == 8 ? 568 : 556, 0)
        NumPut("UInt", entry.Size, entry)
        try {
            more := DllCall("Process32FirstW", "Ptr", snapshot, "Ptr", entry)
            while (more) {
                name := StrGet(entry.Ptr + (A_PtrSize == 8 ? 44 : 36))
                if (StrLower(name) == "viiper.exe") {
                    process := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", NumGet(entry, 8, "UInt"), "Ptr")
                    if (process) {
                        try {
                            imageBuffer := Buffer(65536, 0), size := 32768
                            if DllCall("QueryFullProcessImageNameW", "Ptr", process, "UInt", 0, "Ptr", imageBuffer, "UInt*", &size) {
                                path := this.ExecutablePath(StrGet(imageBuffer, size))
                                if (path != "")
                                    return path
                            }
                        } finally DllCall("CloseHandle", "Ptr", process)
                    }
                }
                more := DllCall("Process32NextW", "Ptr", snapshot, "Ptr", entry)
            }
        } finally DllCall("CloseHandle", "Ptr", snapshot)
        return ""
    }

    static InstalledPath() {
        for hive in ["HKCU", "HKLM"] {
            for key in ["VIIPER", "VIIPER_is1"] {
                path := this.RegistryExecutable(hive, key)
                if (path != "")
                    return path
            }
        }
        for directory in [RmtPaths.LocalAppData, RmtPaths.ProgramFilesX64, RmtPaths.ProgramFiles, RmtPaths.ProgramFilesX86] {
            if (directory == "")
                continue
            path := this.ExecutablePath(RmtPaths.Join(directory, "VIIPER"), true)
            if (path != "")
                return path
        }
        ; 支持手动部署到 PATH 或从其他目录启动的用户级服务端。
        for directory in StrSplit(EnvGet("PATH"), ";") {
            if (Trim(directory, ' `t"') == "")
                continue
            path := this.ExecutablePath(Trim(directory, ' `t"'), true)
            if (path != "")
                return path
        }
        return this.RunningPath()
    }

    static IsInstalled() => this.InstalledPath() != ""
    static Available() => this.HasInstaller() || this.IsInstalled()

    static VerifyInstaller() {
        if (!this.HasInstaller() || RmtDownloadManager.FileSha256(this.InstallerPath()) != this.Spec().hash) {
            try FileDelete(this.InstallerPath())
            throw Error(GetLang("VIIPER 安装包校验失败，请在扩展页重新下载。"))
        }
    }

    static Download(urls := 0) {
        if (!this.Supported() || VerCompare(A_OSVersion, "10.0.18362") < 0)
            throw Error(GetLang("当前系统不支持 VIIPER 和 USBIP，需要兼容的 Windows 10 1903 或更高版本。"))
        spec := this.Spec()
        origin := {}
        if (!IsObject(urls)) {
            url := RmtDownloadSource.Choose(GetLang("VIIPER 未下载，请选择下载源。"), GetLang("下载 VIIPER"), spec.urls, 0, false, origin)
            if (url == "")
                return ""
            urls := [url]
        }
        return RmtDownloadManager.Enqueue("VIIPER", urls, this.InstallerPath(), spec.bytes, 7200,
            ObjBindMethod(this, "OnDownloaded"), "Common", origin)
    }

    static OnDownloaded(job) {
        if (job.status != "completed")
            return
        try this.VerifyInstaller()
        catch as error {
            job.status := "failed", job.error := error.Message
            Toast.Error(error.Message)
            return
        }
        RmtDriverCatalog.checkedAt := 0
        RmtNotifications.Add("VIIPER：" GetLang("已下载驱动安装资源，驱动需要安装后才能正式生效。"), "success")
        if (!this.promptQueued) {
            this.promptQueued := true
            SetTimer(ObjBindMethod(this, "PromptInstall"), -1)
        }
    }

    static PromptInstall(*) {
        try {
            message := GetLang("已下载驱动安装资源，驱动需要安装后才能正式生效。")
            if (this.IsInstalled()) {
                RmtDialog.Info(message, GetLang("下载 VIIPER"))
                return
            }
            if (RmtDialog.Confirm(message "`n`n" GetLang("VIIPER 已下载，是否立即安装？RMT 会先检查并按需安装 USBIP。"), GetLang("安装 VIIPER")))
                RmtDriverCatalog.Activate("viiper", "install")
        } catch as error {
            Toast.Error(error.Message)
        } finally {
            this.promptQueued := false
            RmtDriverCatalog.checkedAt := 0
        }
    }

    static UninstallPlan() {
        path := this.InstalledPath()
        if (path == "")
            throw Error(GetLang("未找到已安装的 VIIPER。"))
        if (!RmtDialog.Confirm(GetLang("将卸载 VIIPER 和 USBIP，并清理注册表、自启动、配置及缓存。是否继续？") "`n`n" GetLang("VIIPER 安装或卸载可能卡顿约 1 分钟，请耐心等待，勿重复操作。"), GetLang("卸载 VIIPER")))
            return 0
        ViiperGamepad.Close()
        ViiperInput.Close()
        work := RmtPaths.Join(RMTLogBuildDir(), "ViiperUninstall-" A_Now "-" A_TickCount "-" Random(100000, 999999))
        DirCreate(work)
        FileInstall("Main\Util\ViiperUninstall.ps1", RmtPaths.Join(work, "ViiperUninstall.ps1"), true)
        job := {exe:path, cache:RmtPaths.Cache(), localAppData:RmtPaths.LocalAppData, appData:RmtPaths.AppData()
            , desktop:RmtPaths.Desktop(), programs:RmtPaths.Programs, startup:RmtPaths.Startup, userDomain:EnvGet("USERDOMAIN"), userName:A_UserName}
        FileAppend(JSON.stringify(job, 0), RmtPaths.Join(work, "job.json"), "UTF-8")
        ps := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative" : "System32") "\WindowsPowerShell\v1.0\powershell.exe")
        return {command:'"' ps '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' RmtPaths.Join(work, "ViiperUninstall.ps1") '" -JobPath "' RmtPaths.Join(work, "job.json") '" -Mode Execute'
            , dir:work, hidden:true, elevate:true, resultPath:RmtPaths.Join(work, "success.json"), errorPath:RmtPaths.Join(work, "error.txt")}
    }

    static Plan(action) {
        if (action == "uninstall")
            return this.UninstallPlan()
        this.VerifyInstaller()
        if (!RmtUsbipSetup.Ensure(action))
            return 0
        ; 只有系统驱动需要提权，VIIPER 仍按当前用户安装。
        path := this.InstallerPath()
        SplitPath(path, , &dir)
        return {command: '"' path '" install --quiet --no-update --update-notify none', dir: dir, hidden: false, elevate: false}
    }

    ; 官方静默安装默认开启自启动；仅在安装完成后关闭，不干预日常设置。
    static DisableInstalledAutostart() {
        previous := A_RegView
        try {
            for view in (A_Is64bitOS ? [64, 32] : [32]) {
                SetRegView(view)
                key := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
                if (RegRead(key, "VIIPER", "") != "")
                    RegDelete(key, "VIIPER")
            }
        } finally SetRegView(previous)
    }

    static AfterOperation(action, code, plan := 0) {
        if (action == "uninstall") {
            if (!IsObject(plan) || !FileExist(plan.resultPath))
                throw Error(GetLang("VIIPER 完整卸载失败：") (IsObject(plan) && FileExist(plan.errorPath) ? FileRead(plan.errorPath, "UTF-8") : "Missing uninstall result"))
            result := JSON.parse(FileRead(plan.resultPath, "UTF-8"))
            if (!result.Get("complete", false))
                throw Error(GetLang("VIIPER 完整卸载失败：") "Incomplete cleanup")
            RmtExtensionCleanup.Driver("viiper")
            if (result.Get("restart", false)) {
                RmtDriverReboot.Mark("viiper")
                message := GetLang("VIIPER 与 USBIP 已卸载，部分清理将在重启电脑后完成。")
            } else
                message := GetLang("VIIPER、USBIP 及相关注册表、配置和缓存已清理。")
            RmtNotifications.Add(message, result.Get("restart", false) ? "warning" : "success")
            RmtDialog.Info(message, "VIIPER")
            return true
        }
        if (action == "install")
            this.DisableInstalledAutostart()
        ; 静默安装成功不代表需要重启，服务连接状态也不能代替安装器的退出码。
        level := "success"
        if (!this.IsInstalled())
            throw Error(GetLang("VIIPER 尚未安装，可在“驱动”页继续安装。"))
        reboot := code == 3010 || code == 1641 || RmtDriverReboot.Pending("usbip")
        problem := RmtUsbipSetup.Problem(reboot)
        if (problem != "") {
            level := "warning"
            message := GetLang("VIIPER 已安装，但 USBIP 未就绪。请在“驱动”页点击“安装依赖”。") "`n" problem
        } else if (reboot) {
            RmtDriverReboot.Mark("viiper")
            message := GetLang("驱动已安装，重启电脑后生效")
        } else if (!this.ServiceReady()) {
            level := "warning"
            message := GetLang("VIIPER 已安装，但无法连接服务。请检查 VIIPER 服务是否已启动。")
            try RMTLogUi("VIIPER", "安装后服务未就绪", RMT_LV_WARN)
        } else
            message := "VIIPER " GetLang("已安装")
        RmtNotifications.Add(message, level)
        RmtDialog.Info(message, "VIIPER")
    }
}

; VIIPER v0.9.0 将 USBIP 视为可选组件。先独立安装并核实版本，避免其再次联网。
class RmtUsbipSetup {
    static Version := "0.9.8.1"
    static Key := "{199505b0-b93d-4521-a8c7-897818e0205a}_is1"

    static Spec() {
        name := "USBip-" this.Version "-x64.exe"
        url := "https://github.com/vadimgrn/usbip-win2/releases/download/v." this.Version "/" name
        return {path: RmtPaths.Cache("Downloads\VIIPER\USBIP\" name), bytes: 26083632,
            hash: "38cad6d4432b52d5bb9409d9ad03b72fdffc4ada4cd3a48fbeca1a2752a8518a",
            urls: [RmtAssetsBaseUrl("Common") name, url]}
    }

    static Busy() {
        job := RmtDownloadManager.jobs.Get(StrLower(this.Spec().path), 0)
        return job && (job.status == "queued" || job.status == "downloading")
    }

    static InstalledVersion() {
        previous := A_RegView
        try {
            SetRegView(64)
            version := RegRead("HKLM\Software\Microsoft\Windows\CurrentVersion\Uninstall\" this.Key, "DisplayVersion", "")
            return RegExMatch(version, "\d+(?:\.\d+)*", &m) ? m[0] : "0"
        } finally SetRegView(previous)
    }

    ; 仅在安装器明确要求重启时允许已注册的驱动暂未启动。
    static Problem(allowStopped := false) {
        location := RmtViiperSetup.RegistryLocation("HKLM", this.Key)
        if (location == "")
            location := RmtPaths.Join(RmtPaths.ProgramFilesX64 != "" ? RmtPaths.ProgramFilesX64 : RmtPaths.ProgramFiles, "USBip")
        if (!FileExist(RmtPaths.Join(location, "usbip.exe")))
            return "usbip.exe " GetLang("文件不存在")
        manager := DllCall("advapi32\OpenSCManagerW", "Ptr", 0, "Ptr", 0, "UInt", 1, "Ptr")
        if (!manager)
            return OSError(A_LastError).Message
        try {
            for name in ["usbip2_ude", "usbip2_filter"] {
                service := DllCall("advapi32\OpenServiceW", "Ptr", manager, "Str", name, "UInt", 4, "Ptr")
                if (!service)
                    return name " " OSError(A_LastError).Message
                try {
                    if (name == "usbip2_filter")
                        continue
                    status := Buffer(36, 0), needed := 0
                    if (!DllCall("advapi32\QueryServiceStatusEx", "Ptr", service, "Int", 0, "Ptr", status,
                        "UInt", status.Size, "UInt*", &needed))
                        return name " " OSError(A_LastError).Message
                    state := NumGet(status, 4, "UInt"), err := NumGet(status, 12, "UInt")
                    ; 根集线器就绪后才会注册 USBIP 过滤驱动。
                    if (state != 4 && allowStopped && (!err || err == 1077))
                        return ""
                    if (state != 4)
                        return Format(GetLang("USBIP 驱动未运行（状态 {}）"), state) (err ? " " OSError(err).Message : "")
                } finally DllCall("advapi32\CloseServiceHandle", "Ptr", service)
            }
        } finally DllCall("advapi32\CloseServiceHandle", "Ptr", manager)
        return ""
    }

    static Verify(spec, guard := 0) {
        if (FileGetSize(spec.path) != spec.bytes || RmtDownloadManager.FileSha256(spec.path) != spec.hash) {
            if (guard)
                guard.Close()
            try FileDelete(spec.path)
            throw Error(GetLang("USBIP 安装包校验失败，请更换下载源重试。"))
        }
    }

    static Download(action, spec) {
        if (!RmtDownloadManager.ConfirmOnline())
            return
        RmtDownloadManager.Enqueue("USBIP", spec.urls, spec.path, spec.bytes, 7200,
            ObjBindMethod(this, "OnDownloaded", action), "Common")
    }

    static OnDownloaded(action, job) {
        if (job.status == "cancelled")
            return
        if (job.status == "completed") {
            try this.Verify(this.Spec())
            catch as err {
                job.status := "failed", job.error := err.Message
            }
        }
        if (job.status == "failed") {
            message := "USBIP (" RmtDownloadSourceName(job.urls[1]) ") " job.error
            RMTLogDiag("USBIP", message, RMT_LV_ERROR)
            SetTimer((*) => RmtDialog.Info(message, "USBIP"), -1)
            return
        }
        ; 离开下载队列的临界区后再弹窗和请求提权。
        SetTimer(ObjBindMethod(this, "ContinueInstall", action), -1)
    }

    static ContinueInstall(action, *) {
        try RmtDriverCatalog.Activate("viiper", action)
        catch as err
            RmtDialog.Info(err.Message, "VIIPER")
    }

    static Failure(code) {
        switch code {
            case 1: reason := GetLang("USBIP 安装程序初始化失败。")
            case 2, 5, 1223, 1602: reason := GetLang("USBIP 安装或管理员授权已取消。")
            case 3, 7: reason := GetLang("USBIP 安装准备失败，请检查旧版本能否卸载。")
            case 8: reason := GetLang("请重启电脑后重新安装 USBIP。")
            default: reason := GetLang("USBIP 安装失败，请查看安装程序的错误提示。")
        }
        return reason " (" code ")"
    }

    static Repair() {
        if (!RmtViiperSetup.IsInstalled())
            throw Error(GetLang("未找到已安装的 VIIPER。"))
        if (!this.Ensure("repair"))
            return false
        message := RmtDriverReboot.Pending("usbip") ? GetLang("驱动已安装，重启电脑后生效") : "USBIP " GetLang("已安装")
        RmtNotifications.Add(message, "success")
        RmtDialog.Info(message, "USBIP")
        return true
    }

    static Ensure(action) {
        if (!RmtViiperSetup.Supported() || VerCompare(A_OSVersion, "10.0.18362") < 0)
            throw Error(GetLang("当前系统不支持 VIIPER 和 USBIP，需要兼容的 Windows 10 1903 或更高版本。"))
        version := this.InstalledVersion()
        problem := this.Problem(RmtDriverReboot.Pending("usbip"))
        if (problem == "" && (action == "repair" || VerCompare(version, this.Version) >= 0))
            return true
        if (VerCompare(version, this.Version) > 0)
            throw Error(problem " - " GetLang("请修复已安装的新版 USBIP，避免降级。"))
        spec := this.Spec()
        if (!FileExist(spec.path)) {
            this.Download(action, spec)
            return false
        }
        return this.Install(spec)
    }

    static Install(spec) {
        if (!RmtDialog.Confirm(GetLang("将以管理员权限安装或修复 USBIP，可能替换旧版驱动。是否继续？"), "USBIP"))
            return false
        ; 校验期间及提权启动前禁止覆盖或删除安装包。
        guard := FileOpen(spec.path, "r-dw")
        try {
            this.Verify(spec, guard)
            SplitPath(spec.path, , &dir)
            plan := {command: '"' spec.path '" /SILENT /NORESTART /RESTARTEXITCODE=3010', dir: dir, elevate: true, hidden: false}
            try code := RmtDriverCatalog.Execute(plan)
            catch OSError as err {
                if (err.Number == 1223)
                    throw Error(this.Failure(1223))
                throw Error("USBIP " GetLang("管理员权限") " " err.Message)
            }
        } finally guard.Close()
        RMTLogDiag("USBIP", "安装退出码 " code)
        if (code != 0 && code != 3010 && code != 1641)
            throw Error(this.Failure(code))
        reboot := code == 3010 || code == 1641
        problem := this.Problem(reboot)
        if (problem != "")
            throw Error(GetLang("USBIP 未就绪") " - " problem)
        if (VerCompare(this.InstalledVersion(), this.Version) < 0)
            throw Error(Format(GetLang("未检测到 USBIP {} 或更高版本。"), this.Version))
        if (reboot)
            RmtDriverReboot.Mark("usbip")
        return true
    }
}
