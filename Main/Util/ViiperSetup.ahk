#Requires AutoHotkey v2.0

; 官方 v0.9.0 独立服务端；版本、大小及 SHA-256 来自 GitHub Release 元数据。
class RmtViiperSetup {
    static Version := "v0.9.0"
    static promptQueued := false
    static downloadPromptQueued := false

    ; 只管理本次 RMT 创建的进程句柄，避免 PID 复用或误停外部实例。
    static SessionCaptured := false
    static RunningBeforeRmt := false
    static SessionProcess := 0
    static SessionPid := 0

    static IsRunning() {
        return ProcessExist("viiper.exe") || ProcessExist("viiper-windows-amd64.exe")
            || ProcessExist("viiper-windows-arm64.exe")
    }

    static CaptureSession() {
        if (this.SessionCaptured)
            return
        this.RunningBeforeRmt := !!this.IsRunning()
        this.SessionCaptured := true
    }

    static NeedsService(gamepadOnly := false) {
        gamepad := InStr(RmtJoyOutputLabel(MainSoftData.JoyType), "VIIPER-") == 1
        for table in MySoftData.TableInfo {
            if (IsStaticTable(table))
                continue
            for index, item in table.Items {
                if (ParseBoolInt(item.Forbid) || GetItemFoldForbidState(table, index))
                    continue
                if (!gamepadOnly && RuntimeChoice.Key("KeyMode", item.Mode) == "VIIPER")
                    return true
                if (!gamepad)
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
                && kind != "搜索" && kind != "搜索Pro" && kind != "搜索All" && kind != "搜索Combo")
                continue
            data := GetMacroCMDData(name)
            for field in ["LoopBody", "TrueMacro", "FalseMacro", "DefaultMacro"]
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

    static StartForSession() {
        this.CaptureSession()
        if (this.RunningBeforeRmt || this.SessionProcess || !this.NeedsService() || this.IsRunning())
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

    static Supported() => A_Is64bitOS

    static Spec() {
        arm := InStr(EnvGet("PROCESSOR_ARCHITEW6432") " " EnvGet("PROCESSOR_ARCHITECTURE"), "ARM64")
        name := "viiper-windows-" (arm ? "arm64" : "amd64") ".exe"
        return {name: name, bytes: arm ? 12372808 : 13536584,
            hash: arm ? "683bb22a7f2bebb48e1125482c7d9a8bf7c5c1642abe04c75cae09fe6eda02a6" : "142c144f6abee8b8a5f6a1abbc7018683444de71d2e45102cde6aaab9b2223e6",
            url: "https://github.com/Alia5/VIIPER/releases/download/" this.Version "/" name,
            urls: [RmtAssetsBaseUrl("Common") name,
                "https://github.com/Alia5/VIIPER/releases/download/" this.Version "/" name]}
    }

    static InstallerPath() => RmtCacheDir() "\Downloads\VIIPER\" this.Version "\" this.Spec().name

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
            value := RTrim(value, "\") "\viiper.exe"
        else if RegExMatch(value, 'i)^(.+?\.exe)(?:["\s,]|$)', &match)
            value := match[1]
        else
            return ""
        SplitPath(value, &name)
        if (!RegExMatch(name, "i)^viiper(?:-windows-(?:amd64|arm64))?\.exe$"))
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
        for directory in [EnvGet("LOCALAPPDATA"), EnvGet("ProgramW6432"), A_ProgramFiles, EnvGet("ProgramFiles(x86)")] {
            if (directory == "")
                continue
            path := this.ExecutablePath(directory "\VIIPER", true)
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

    static UsbipReady() {
        location := this.RegistryLocation("HKLM", "{199505b0-b93d-4521-a8c7-897818e0205a}_is1")
        if (location == "")
            location := (EnvGet("ProgramW6432") != "" ? EnvGet("ProgramW6432") : A_ProgramFiles) "\USBip"
        if (!FileExist(location "\usbip.exe"))
            return false
        ; 驱动可能从 DriverStore 加载，不能依赖 System32\drivers 下的固定文件路径。
        manager := DllCall("advapi32\OpenSCManagerW", "Ptr", 0, "Ptr", 0, "UInt", 0x1, "Ptr")
        if (!manager)
            return false
        service := 0
        try {
            service := DllCall("advapi32\OpenServiceW", "Ptr", manager, "Str", "usbip2_ude", "UInt", 0x4, "Ptr")
            if (!service)
                return false
            status := Buffer(36, 0), needed := 0
            return DllCall("advapi32\QueryServiceStatusEx", "Ptr", service, "Int", 0, "Ptr", status,
                "UInt", status.Size, "UInt*", &needed) && NumGet(status, 4, "UInt") == 4
        } finally {
            if (service)
                DllCall("advapi32\CloseServiceHandle", "Ptr", service)
            DllCall("advapi32\CloseServiceHandle", "Ptr", manager)
        }
    }

    static Sha256(path) {
        provider := 0, hash := 0
        if (!DllCall("advapi32\CryptAcquireContextW", "Ptr*", &provider, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000))
            throw OSError()
        try {
            if (!DllCall("advapi32\CryptCreateHash", "Ptr", provider, "UInt", 0x800C, "Ptr", 0, "UInt", 0, "Ptr*", &hash))
                throw OSError()
            data := FileRead(path, "RAW")
            if (!DllCall("advapi32\CryptHashData", "Ptr", hash, "Ptr", data, "UInt", data.Size, "UInt", 0))
                throw OSError()
            digest := Buffer(32), size := 32
            if (!DllCall("advapi32\CryptGetHashParam", "Ptr", hash, "UInt", 2, "Ptr", digest, "UInt*", &size, "UInt", 0))
                throw OSError()
            text := ""
            loop size
                text .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
            return text
        } finally {
            if (hash)
                DllCall("advapi32\CryptDestroyHash", "Ptr", hash)
            DllCall("advapi32\CryptReleaseContext", "Ptr", provider, "UInt", 0)
        }
    }

    static VerifyInstaller() {
        if (!this.HasInstaller() || this.Sha256(this.InstallerPath()) != this.Spec().hash) {
            try FileDelete(this.InstallerPath())
            throw Error(GetLang("VIIPER 安装包校验失败，请在扩展页重新下载。"))
        }
    }

    static Download(urls := 0) {
        if (!this.Supported())
            throw Error(GetLang("VIIPER 需要 64 位 Windows。"))
        spec := this.Spec()
        if (!IsObject(urls)) {
            url := RmtDownloadSource.Choose(GetLang("VIIPER 未下载，请选择下载源。"), GetLang("下载 VIIPER"), spec.urls)
            if (url == "")
                return ""
            urls := [url]
        }
        return RmtDownloadManager.Enqueue("VIIPER", urls, this.InstallerPath(), spec.bytes, 7200,
            ObjBindMethod(this, "OnDownloaded"), "Common")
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
            if (RmtDialog.Confirm(message "`n`n" GetLang("VIIPER 已下载，是否立即安装？`n安装器可同时安装 USBIP 驱动并启动服务。`n暂不安装可稍后在“驱动”页继续。"), GetLang("安装 VIIPER")))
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
        work := RMTLogBuildDir() "\ViiperUninstall-" A_Now "-" A_TickCount "-" Random(100000, 999999)
        DirCreate(work)
        FileInstall("Main\Util\ViiperUninstall.ps1", work "\ViiperUninstall.ps1", true)
        job := {exe:path, cache:RmtCacheDir(), localAppData:EnvGet("LOCALAPPDATA"), appData:EnvGet("APPDATA")
            , desktop:A_Desktop, programs:A_Programs, startup:A_Startup, userDomain:EnvGet("USERDOMAIN"), userName:A_UserName}
        FileAppend(JSON.stringify(job, 0), work "\job.json", "UTF-8")
        ps := A_WinDir (A_Is64bitOS && A_PtrSize == 4 ? "\Sysnative" : "\System32") "\WindowsPowerShell\v1.0\powershell.exe"
        return {command:'"' ps '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' work '\ViiperUninstall.ps1" -JobPath "' work '\job.json" -Mode Execute'
            , dir:work, hidden:true, elevate:true, resultPath:work "\success.json", errorPath:work "\error.txt"}
    }

    static Plan(action) {
        ; Windows 首参数必须为子命令；分别关闭安装升级与后台更新提醒。
        if (action == "repair") {
            path := this.InstalledPath()
            if (path == "")
                throw Error(GetLang("未找到已安装的 VIIPER。"))
            this.VerifyInstaller()
            path := this.InstallerPath()
            command := '"' path '" install --quiet --no-update --update-notify none'
        } else if (action == "install") {
            this.VerifyInstaller()
            path := this.InstallerPath()
            command := '"' path '" install --quiet --no-update --update-notify none'
        } else if (action == "uninstall") {
            return this.UninstallPlan()
        } else
            throw Error(GetLang("无效的驱动操作。"))
        RmtDialog.Info(GetLang("VIIPER 安装或卸载可能卡顿约 1 分钟，请耐心等待，勿重复操作。"), GetLang("安装 VIIPER"))
        SplitPath(path, , &dir)
        ; VIIPER 按当前用户安装；USBIP 安装器自行申请提升权限。
        return {command: command, dir: dir, hidden: false, elevate: false,
            registered: action == "uninstall" && this.RegistryLocation("HKCU", "VIIPER") != ""}
    }

    ; 官方静默安装默认开启自启动；仅在安装/修复完成后关闭，不干预日常设置。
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
                RmtDriverCatalog.MarkNeedsReboot("viiper")
                message := GetLang("VIIPER 与 USBIP 已卸载，部分清理将在重启电脑后完成。")
            } else
                message := GetLang("VIIPER、USBIP 及相关注册表、配置和缓存已清理。")
            RmtNotifications.Add(message, result.Get("restart", false) ? "warning" : "success")
            RmtDialog.Info(message, "VIIPER")
            return true
        }
        if ((action == "install" || action == "repair") && (code == 0 || code == 3010 || code == 1641))
            this.DisableInstalledAutostart()
        if (code == 3010 || code == 1641) {
              RmtNotifications.Add(GetLang("驱动已安装，重启电脑后生效"), "success")
            RmtDialog.Info(GetLang("驱动已安装，重启电脑后生效"), "VIIPER")
            return
        }
        if (!this.IsInstalled()) {
            Toast.Info(GetLang("VIIPER 尚未安装，可在“驱动”页继续安装。"))
            return
        }
        if (!this.UsbipReady()) {
              RmtNotifications.Add(GetLang("VIIPER 已安装，但 USBIP 未就绪。请重新运行安装器并选择 Install USBIP；如提示重启，请先重启电脑。"), "warning")
            RmtDialog.Info(GetLang("VIIPER 已安装，但 USBIP 未就绪。请重新运行安装器并选择 Install USBIP；如提示重启，请先重启电脑。"), "VIIPER")
            return
        }
        try {
            reply := ViiperInput.Request("ping")
            if (reply.Get("server", reply.Get("Server", "")) != "VIIPER")
                throw Error("Unexpected VIIPER ping response")
              RmtNotifications.Add(GetLang("驱动已安装，重启电脑后生效"), "success")
              RmtDialog.Info(GetLang("驱动已安装，重启电脑后生效"), "VIIPER")
        } catch as e {
              try RMTLogUi("VIIPER", "安装后校验失败: " e.Message, RMT_LV_WARN)
              RmtNotifications.Add(GetLang("VIIPER 已安装，需要重启电脑后才能生效，并确认 VIIPER 服务已启动。"), "warning")
              RmtDialog.Info(GetLang("VIIPER 已安装，需要重启电脑后才能生效，并确认 VIIPER 服务已启动。"), "VIIPER")
        }
    }
}
