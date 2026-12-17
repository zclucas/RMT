#Requires AutoHotkey v2.0

; 安装状态由系统检测；VIIPER 下载后才提供安装入口。
class RmtDriverCatalog {
    static entries := [
        {id: "ahi", name: "AHI", description: "为指定键盘、鼠标发送驱动输入", icon: 0xE765, installed: false, busy: false},
        {id: "vigem", name: "ViGEm", description: "模拟 Xbox 360 与 DS4 虚拟手柄", icon: 0xE7FC, installed: false, busy: false},
        {id: "viiper", name: "VIIPER", description: "通过 USBIP 模拟键盘、鼠标与手柄输入", icon: 0xE765, installed: false, busy: false}
    ]
    static running := Map()
    static checkedAt := 0

    static IsInstalled(id) {
        switch id {
            case "ahi": return IsInterceptionInstalled()
            case "vigem": return IsViGEmInstalled()
            case "viiper": return RmtViiperSetup.IsInstalled()
            default: throw Error(GetLang("未知驱动。"))
        }
    }

    static Snapshot(force := false) {
        refresh := force || !this.checkedAt || A_TickCount - this.checkedAt >= 3000
        visible := []
        for entry in this.entries {
            if (entry.id == "viiper" && !RmtViiperSetup.Supported())
                continue
            if (refresh) {
                entry.installed := this.IsInstalled(entry.id)
                entry.needsReboot := entry.installed && this.NeedsReboot(entry.id)
            }
            entry.busy := this.running.Has(entry.id)
            if (entry.id == "viiper") {
                entry.available := RmtViiperSetup.Available()
                entry.needsSetup := entry.installed && !RmtViiperSetup.UsbipReady()
                for download in RmtExtensionCatalog.Snapshot()
                    if (download.id == "viiper") {
                        entry.download := download
                        entry.busy := entry.busy || download.busy
                    }
            }
            visible.Push(entry)
        }
        if (refresh)
            this.checkedAt := A_TickCount
        return visible
    }

    ; 同一启动会话内保留安装器的重启要求，重开软件后仍可提示。
    static BootSession() {
        static session := ""
        if (session != "")
            return session
        info := Buffer(32, 0)
        if (DllCall("ntdll\NtQuerySystemInformation", "Int", 90, "Ptr", info, "UInt", info.Size, "Ptr", 0, "Int") == 0)
            loop 16
                session .= Format("{:02X}", NumGet(info, A_Index - 1, "UChar"))
        return session
    }

    static MarkNeedsReboot(id) {
        session := this.BootSession()
        if (session == "")
            return
        try {
            DirCreate(RmtPaths.Cache())
            IniWrite(session, RmtPaths.Cache("DriverState.ini"), "PendingReboot", id)
        } catch as error
            RMTLogDiag("DriverCatalog", "保存驱动重启状态失败: " error.Message, RMT_LV_WARN)
    }

    static NeedsReboot(id) {
        session := this.BootSession()
        if (session != "" && IniRead(RmtPaths.Cache("DriverState.ini"), "PendingReboot", id, "") == session)
            return true
        ; 也识别软件外安装但尚未加载的驱动，不依赖本次安装记录。
        switch id {
            case "ahi": return !this.ServiceRunning("keyboard") || !this.ServiceRunning("mouse")
            case "vigem": return !this.ServiceRunning("ViGEmBus")
            case "viiper": return false
        }
        return false
    }

    static ServiceRunning(name) {
        manager := DllCall("advapi32\OpenSCManagerW", "Ptr", 0, "Ptr", 0, "UInt", 0x1, "Ptr")
        if (!manager)
            return false
        service := 0
        try {
            service := DllCall("advapi32\OpenServiceW", "Ptr", manager, "Str", name, "UInt", 0x4, "Ptr")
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

    static Plan(id, action) {
        if (action != "install" && action != "uninstall" && !(id == "viiper" && action == "repair"))
            throw Error(GetLang("无效的驱动操作。"))
        if (id == "viiper")
            return RmtViiperSetup.Plan(action)
        if (id == "ahi") {
            dir := GetAHIPluginDir()
            script := RmtPaths.Join(dir, "install.ps1")
            if (!FileExist(script) || !FileExist(RmtPaths.Join(dir, "install-interception.exe")))
                throw Error(GetLang("未找到 Interception 安装程序，请先执行文件校验。"))
            ps := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative" : "System32") "\WindowsPowerShell\v1.0\powershell.exe")
            return {command: '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' script '" -Action ' action ' -NoPause -LogDir "' RMTLogBuildDir() '"',
                dir: dir, hidden: true}
        }
        if (id == "vigem") {
            if (action == "uninstall") {
                productCode := this.ViGEmProductCode()
                if (productCode == "")
                    throw Error(GetLang("未找到 ViGEm 卸载信息，请先重新安装驱动。"))
                ; 按系统登记的版本卸载，不依赖随软件附带的安装包版本或文件。
                dir := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative" : "System32"))
                return {command: '"' RmtPaths.Join(dir, "msiexec.exe") '" /x ' productCode ' /norestart', dir: dir, hidden: false}
            }
            dir := RmtPaths.App("Plugins\ViGEm\installer")
            installer := RmtPaths.Join(dir, "ViGEmBus.exe")
            if (!FileExist(installer))
                throw Error(GetLang("未找到 ViGEm 安装程序，请先执行文件校验。"))
            ; Advanced Installer 引导程序默认安装；不能使用 Burn 的 /install 参数。
            return {command: '"' installer '" /norestart', dir: dir, hidden: false}
        }
        throw Error(GetLang("未知驱动。"))
    }

    static ViGEmProductCode() {
        previous := A_RegView
        try {
            for view in (A_Is64bitOS ? [64, 32] : [32]) {
                SetRegView(view)
                root := "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
                Loop Reg, root, "K" {
                    ; 只接受 ViGEm 的 MSI 产品项，不执行注册表中的任意命令。
                    if (!RegExMatch(A_LoopRegName, "i)^\{[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\}$"))
                        continue
                    key := RmtPaths.Join(root, A_LoopRegName)
                    if (RegRead(key, "DisplayName", "") == "ViGEm Bus Driver"
                        && RegRead(key, "WindowsInstaller", 0) == 1)
                        return A_LoopRegName
                }
            }
        } finally SetRegView(previous)
        return ""
    }

    static Execute(plan) {
        return RunWait((plan.HasOwnProp("elevate") && !plan.elevate ? "" : "*RunAs ") plan.command, plan.dir, plan.hidden ? "Hide" : "")
    }

    static Activate(id, action) {
        if (this.running.Has(id))
            return false
        this.running[id] := true
        try {
            ; 安装状态可能已被外部安装器改变，旧按钮不能执行相反的操作。
            if (action != "repair" && action != (this.IsInstalled(id) ? "uninstall" : "install"))
                return false
            plan := this.Plan(id, action)
            if (!IsObject(plan))
                return false
            code := this.Execute(plan)
            if (code == 1602 || code == 1223)
                return false
            if (id == "viiper" && action == "uninstall" && code != 0)
                throw Error(GetLang("VIIPER 完整卸载失败：") (FileExist(plan.errorPath) ? FileRead(plan.errorPath, "UTF-8") : code))
            if (code != 0 && code != 3010 && code != 1641)
                throw Error(GetLang("驱动操作失败，退出码：") code)
            if (action != "uninstall" && this.IsInstalled(id) && (action == "install" || code == 3010 || code == 1641))
                this.MarkNeedsReboot(id)
            if (id == "viiper") {
                result := RmtViiperSetup.AfterOperation(action, code, plan)
                return action != "uninstall" || result
            }
            if (action == "uninstall") {
                if (id == "vigem" && this.ViGEmProductCode() != "")
                    throw Error(GetLang("驱动操作失败，退出码：") "ViGEm registration remains")
                RmtExtensionCleanup.Driver(id)
                if (id == "ahi" || code == 3010 || code == 1641)
                    this.MarkNeedsReboot(id)
            }
            if (action == "install" || id == "ahi" || code == 3010 || code == 1641) {
                message := GetLang(action == "install" ? "驱动已安装，重启电脑后生效" : "驱动操作已完成，需要重启电脑后才能生效。")
                RmtNotifications.Add(id "：" message, "success")
                RmtDialog.Info(message, GetLang("驱动"))
            } else
                Toast.Info(GetLang("驱动操作已完成。"))
            return true
        } catch as error {
            RMTLogDiag("DriverCatalog", id "/" action ": " error.Message, RMT_LV_ERROR)
            throw error
        } finally {
            this.running.Delete(id)
            this.checkedAt := 0
        }
    }
}
