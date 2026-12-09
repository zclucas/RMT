#Requires AutoHotkey v2.0

; 安装状态由系统检测；VIIPER 下载后才提供安装入口。
class RmtDriverCatalog {
    static entries := [
        {id: "ahi", name: "AHI", description: "为指定键盘、鼠标发送驱动输入", icon: 0xE765, installed: false, busy: false},
        {id: "vigem", name: "ViGEm", description: "模拟 Xbox 360 与 DS4 虚拟手柄", icon: 0xE7FC, installed: false, busy: false},
        {id: "viiper", name: "VIIPER", description: "通过 USBIP 模拟键盘、鼠标输入", icon: 0xE765, installed: false, busy: false}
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
            if (refresh)
                entry.installed := this.IsInstalled(entry.id)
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

    static Plan(id, action) {
        if (action != "install" && action != "uninstall" && !(id == "viiper" && action == "repair"))
            throw Error(GetLang("无效的驱动操作。"))
        if (id == "viiper")
            return RmtViiperSetup.Plan(action)
        if (id == "ahi") {
            dir := GetAHIPluginDir()
            script := dir "\install.ps1"
            if (!FileExist(script) || !FileExist(dir "\install-interception.exe"))
                throw Error(GetLang("未找到 Interception 安装程序，请先执行文件校验。"))
            ps := A_WinDir (A_Is64bitOS && A_PtrSize == 4 ? "\Sysnative" : "\System32") "\WindowsPowerShell\v1.0\powershell.exe"
            return {command: '"' ps '" -NoProfile -ExecutionPolicy Bypass -File "' script '" -Action ' action ' -NoPause',
                dir: dir, hidden: true}
        }
        if (id == "vigem") {
            if (action == "uninstall") {
                productCode := this.ViGEmProductCode()
                if (productCode == "")
                    throw Error(GetLang("未找到 ViGEm 卸载信息，请先重新安装驱动。"))
                ; 按系统登记的版本卸载，不依赖随软件附带的安装包版本或文件。
                dir := A_WinDir (A_Is64bitOS && A_PtrSize == 4 ? "\Sysnative" : "\System32")
                return {command: '"' dir '\msiexec.exe" /x ' productCode ' /norestart', dir: dir, hidden: false}
            }
            dir := ProjectRootDir "\Plugins\ViGEm\installer"
            installer := dir "\ViGEmBus.exe"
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
                    key := root "\" A_LoopRegName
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
            return
        this.running[id] := true
        try {
            ; 安装状态可能已被外部安装器改变，旧按钮不能执行相反的操作。
            if (action != "repair" && action != (this.IsInstalled(id) ? "uninstall" : "install"))
                return
            plan := this.Plan(id, action)
            code := this.Execute(plan)
            if (code == 1602 || code == 1223)
                return
            if (code != 0 && code != 3010 && code != 1641)
                throw Error(GetLang("驱动操作失败，退出码：") code)
            if (id == "viiper") {
                RmtViiperSetup.AfterOperation(action, code, plan)
                return
            }
            if (action == "install" || id == "ahi" || code == 3010 || code == 1641) {
                message := GetLang(action == "install" ? "驱动已安装，重启电脑后生效" : "驱动操作已完成，需要重启电脑后才能生效。")
                RmtNotifications.Add(id "：" message, "success")
                RmtDialog.Info(message, GetLang("驱动"))
            } else
                Toast.Info(GetLang("驱动操作已完成。"))
        } finally {
            this.running.Delete(id)
            this.checkedAt := 0
        }
    }
}
