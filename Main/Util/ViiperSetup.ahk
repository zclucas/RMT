#Requires AutoHotkey v2.0

; 官方 v0.9.0 独立服务端；版本、大小及 SHA-256 来自 GitHub Release 元数据。
class RmtViiperSetup {
    static Version := "v0.9.0"
    static promptQueued := false
    static downloadPromptQueued := false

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

    static InstalledPath() {
        location := this.RegistryLocation("HKCU", "VIIPER")
        for path in [location != "" ? location "\viiper.exe" : "", EnvGet("LOCALAPPDATA") "\VIIPER\viiper.exe"]
            if (path != "" && FileExist(path))
                return path
        return ""
    }

    static IsInstalled() => this.InstalledPath() != ""
    static Available() => this.HasInstaller() || this.IsInstalled()

    static UsbipReady() {
        location := this.RegistryLocation("HKLM", "{199505b0-b93d-4521-a8c7-897818e0205a}_is1")
        if (location == "")
            location := (EnvGet("ProgramW6432") != "" ? EnvGet("ProgramW6432") : A_ProgramFiles) "\USBip"
        systemDir := A_WinDir (A_Is64bitOS && A_PtrSize == 4 ? "\Sysnative" : "\System32")
        return !!FileExist(location "\usbip.exe") && !!FileExist(systemDir "\drivers\usbip2_ude.sys")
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

    static Plan(action) {
        if (action == "repair") {
            path := this.InstalledPath()
            if (path == "")
                throw Error(GetLang("未找到已安装的 VIIPER。"))
            command := '"' path '" install --no-update'
        } else if (action == "install") {
            this.VerifyInstaller()
            path := this.InstallerPath()
            command := '"' path '" install --no-update'
        } else if (action == "uninstall") {
            path := this.InstalledPath()
            if (path == "")
                throw Error(GetLang("未找到已安装的 VIIPER。"))
            command := '"' path '" uninstall'
        } else
            throw Error(GetLang("无效的驱动操作。"))
        SplitPath(path, , &dir)
        ; VIIPER 按当前用户安装；USBIP 安装器自行申请提升权限。
        return {command: command, dir: dir, hidden: false, elevate: false,
            registered: action == "uninstall" && this.RegistryLocation("HKCU", "VIIPER") != ""}
    }

    static AfterOperation(action, code, plan := 0) {
        if (action == "uninstall") {
            ; 官方 TUI 取消也可能返回 0，且卸载器会另起进程延迟清理自身。
            loop 20 {
                registered := this.RegistryLocation("HKCU", "VIIPER") != ""
                if (registered || !this.IsInstalled())
                    break
                Sleep(100)
            }
            if (registered)
                Toast.Info(GetLang("VIIPER 仍处于已安装状态，卸载未完成或已取消。"))
            else if (!this.IsInstalled())
                Toast.Info(GetLang("VIIPER 卸载操作已完成，USBIP 驱动仍保留。"))
            else if (IsObject(plan) && plan.HasOwnProp("registered") && plan.registered)
                Toast.Info(GetLang("VIIPER 已移除安装登记，文件清理将在卸载进程退出后完成。"))
            else
                Toast.Info(GetLang("VIIPER 文件仍在安装目录中，卸载尚未完成或已取消。"))
            return
        }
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
