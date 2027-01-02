#Include Util\MonitorIcons.ahk
#Include Util\WindowTitleIcons.ahk

; 全局 UI 控件容器（存放需要外部程序化更新的 GUI 控件对象）
; 这些控件不在 MainSoftData/SoftData 中存储，仅在 UI 层访问
global UIControls := {
    SuspendToggle: "",
    PauseToggle: "",
    CMDTip: "",
    RecordToggle: "",
    ToolCheck: "",
    ToolCheckRecord: {Value: false},
    AlwaysOnTop: "",
    ToolText: {Value: ""},
    OCRType: ""
}

; 缓存提取或录制结果；工具页不再显示独立输出区。
SetToolTextDisplay(text) {
    if (UIControls.ToolText)
        UIControls.ToolText.Value := text
}

; 编译包显示架构后缀；.ahk 调试运行不带 x64/x86
global RMT_VERSION_DISPLAY := A_IsCompiled
    ? (RMT_VERSION "_" (A_PtrSize = 8 ? "x64" : "x86"))
    : RMT_VERSION

; 主窗首帧就绪等待：回调队列 + 截止时间 + 定时器开关（见 WaitMainWinReady）
global RmtTrayReady := false
global RmtWinReadyCbs := []
global RmtWinReadyDeadline := 0
global RmtWinNextLookup := 0
global RmtWinReadyTimerOn := false

; 仅记录主窗状态变化，避免轮询刷屏。与启动诊断一样，关闭软件日志时不写入。
RmtLogMainWindow(stage, level := "info", begin := false) {
    static started := 0
    try {
        if (begin)
            started := A_TickCount
        msg := "+" ((A_TickCount - started) & 0xFFFFFFFF) "ms " stage " 后台=" MainSoftData.IsMinStart
        if (begin)
            msg .= " RMT=" RMT_VERSION_DISPLAY " Windows=" A_OSVersion " DPI=" A_ScreenDPI " 屏幕数=" MonitorGetCount()
        ui := MyMainWin.ui
        hwnd := IsObject(ui) && ui.HasProp("wpfHwnd") ? ui.wpfHwnd : 0
        msg .= " hwnd=" hwnd
        if (IsObject(ui) && ui.HasProp("id"))
            msg .= " id=" ui.id
        if (hwnd && DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
            msg .= " visible=" DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int")
                . " minimized=" DllCall("user32\IsIconic", "Ptr", hwnd, "Int")
                . " maximized=" DllCall("user32\IsZoomed", "Ptr", hwnd, "Int")
                . " cloak=" XamlWin._CloakFlags(hwnd)
                . " foreground=" (DllCall("user32\GetForegroundWindow", "Ptr") == hwnd)
            rc := Buffer(16)
            if (DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int"))
                msg .= Format(" rect=({},{},{},{})", NumGet(rc, 0, "Int"), NumGet(rc, 4, "Int"), NumGet(rc, 8, "Int"), NumGet(rc, 12, "Int"))
        } else if (hwnd)
            msg .= " invalid=1"
        if (level != RMT_LV_INFO) {
            try msg .= " daemon=" XAMLHost.IsDaemonAlive()
            try msg .= " queued=" ui._asyncQ.Length
        }
        if (begin || level != RMT_LV_INFO)
            RMTLogNow(level, "system", "界面:主窗口", msg, true)
        else
            RMTLog(level, "system", "界面:主窗口", msg, true)
    }
}

; LoadedHwnd 只表示句柄已到。等 MainWindowReady（或旧引擎的 _AfterReveal 兜底）再执行同步 UI 操作。
; 多个回调按注册顺序在同一轮触发，先注册的 UI 收尾一定排在后面的启动命令之前。
; 超时仍未拿到句柄时照样回调，避免引擎异常导致启动链永久挂起（与旧行为一致）。
WaitMainWinReady(cb, timeoutMs := 30000) {
    global RmtWinReadyCbs, RmtWinReadyDeadline, RmtWinReadyTimerOn
    if (!RmtWinReadyTimerOn && MainWinHwndReady()) {
        cb()
        return
    }
    RmtWinReadyCbs.Push(cb)
    if (RmtWinReadyTimerOn)
        return
    RmtWinReadyTimerOn := true
    global RmtWinNextLookup
    RmtWinNextLookup := A_TickCount + 3000
    RmtWinReadyDeadline := A_TickCount + timeoutMs
    SetTimer(MainWinReadyTick, 25)
}

MainWinHwndReady() {
    global MyMainWin
    ; 与项目其它处一致用真值判断：句柄未回传时是 0，不是空串
    return IsObject(MyMainWin) && IsObject(MyMainWin.ui)
        && MyMainWin.ui.HasProp("wpfHwnd") && MyMainWin.ui.wpfHwnd
        && MyMainWin._revealDone && !MyMainWin.closed
        && DllCall("user32\IsWindow", "Ptr", MyMainWin.ui.wpfHwnd, "Int")
}

MainWinReadyTick() {
    global RmtWinReadyCbs, RmtWinReadyDeadline, RmtWinReadyTimerOn, MyMainWin
    global RmtWinNextLookup
    ready := MainWinHwndReady()
    if (!ready && A_TickCount >= RmtWinNextLookup && IsObject(MyMainWin.ui) && !MyMainWin.ui.wpfHwnd) {
        RmtWinNextLookup := A_TickCount + 500
        RecoverStartupWindow(MyMainWin.ui)
        ready := MainWinHwndReady()
    }
    if (!ready && A_TickCount <= RmtWinReadyDeadline)
        return
    SetTimer(MainWinReadyTick, 0)
    if (!ready)
        RmtLogMainWindow("首帧等待超时", RMT_LV_WARN)
    ; 回调执行期间新注册的任务继续排队，避免启动命令越过尚未完成的 UI 初始化。
    try {
        while (RmtWinReadyCbs.Length) {
            fn := RmtWinReadyCbs.RemoveAt(1)
            try fn()
            catch as e
                RMTLogUi("主窗口", "就绪回调失败: " e.Message " @ " e.File ":" e.Line, RMT_LV_ERROR)
        }
    } finally RmtWinReadyTimerOn := false
}

;窗口&UI刷新
InitUI() {
    RmtLogMainWindow("开始初始化界面", RMT_LV_INFO, true)
    CmdEditorForm.InitVariableComboIcons()
    ; 首次启动：先同意免责声明，再显示主界面
    if (!MainSoftData.AgreeAgreement) {
        if (!AgreementGui.ShowAndWait())
            ExitApp()
        MainSoftData.AgreeAgreement := true
        CfgWrite(true, SettingFile, SettingSection, "AgreeAgreement")
    }
    if (!MainSoftData.StatusReportPrompted) {
        allow := RmtDialog.StartupConfirm(GetLang("是否愿意帮助 RMT 改进，在启动时上报哈希后的设备标识、版本与语言？") "`n"
            . GetLang("拒绝不会影响任何功能，之后可在设置中随时更改。"), GetLang("匿名统计"), 1)
        if (allow != "") {
            MainSoftData.EnableStatusReport := allow
            MainSoftData.StatusReportPrompted := true
            CfgWrite(allow ? 1 : 0, SettingFile, SettingSection, "EnableStatusReport")
            CfgWrite(1, SettingFile, SettingSection, "StatusReportPrompted")
            Cfg_FlushFile(SettingFile)
        }
    }

    ; 建窗走引擎异步通道，Show() 立即返回、这里不再 Sleep 轮询句柄。
    ; 先准备托盘菜单和图标，等主窗 LoadedHwnd 时一起显示；建窗失败则超时恢复托盘入口。
    CustomTrayMenu()
    SetTimer(RevealStartupTray, -3000)
    ; 适配器和启动命令等首帧完成后再执行；
    ; 主线程先回落到启动链，把 PluginInit、热键绑定这类不依赖界面的活并进引擎建窗期间。
    ; 启动只构建当前页和正在采集鼠标信息的工具页。
    if (SupportReminder.TestMode)
        MainSoftData.IsMinStart := false
    RmtLogMainWindow("开始创建主窗")
    try MyMainWin.BuildAndShow()
    catch as e {
        RmtLogMainWindow("创建主窗失败 " e.Message " @ " e.File ":" e.Line, RMT_LV_ERROR)
        throw e
    }
    WaitMainWinReady(FinishMainWindowInitialization)
}

; 启动高峰期间 LoadedHwnd 未送达时，补回主窗句柄并完成初始化。
RecoverStartupWindow(ui) {
    if (!IsObject(ui) || MyMainWin.ui != ui || MyMainWin.closed || ui.wpfHwnd)
        return
    previous := A_DetectHiddenWindows
    try {
        if (!XAMLHost.IsDaemonAlive())
            return
        ; 仅认本次建窗的 Loaded 标记。后台启动的主窗已隐藏，前台主窗也不再加遮罩。
        DetectHiddenWindows(true)
        pid := WinGetPID("ahk_id " XAMLHost.daemonHwnd)
        for hwnd in WinGetList("ahk_pid " pid) {
            if (!DllCall("user32\GetPropW", "Ptr", hwnd, "Str", "RMT.Loaded." ui.id, "Ptr"))
                continue
            DetectHiddenWindows(previous)
            if (MyMainWin.ui == ui && !MyMainWin.closed && ui.RecoverLoadedHwnd(hwnd))
                RMTLogUi("主窗口", "已补发主窗句柄通知 hwnd=" hwnd, RMT_LV_WARN)
            return
        }
    } catch as e {
        RMTLogUi("主窗口", "检查启动窗口失败: " e.Message, RMT_LV_WARN)
    } finally DetectHiddenWindows(previous)
}

; 主窗句柄就绪后的 UI 收尾。必须跑在句柄回传之后，
; 否则适配器按名字取控件会全部落空，随后的保存/切页都会失效。
FinishMainWindowInitialization(startup := true) {
    ; 首次等待超时只触发一次恢复。重建仍失败时保留托盘入口，避免反复建窗。
    if (startup && !MainWinHwndReady()) {
        MyMainWin._startupPending := true
        MyMainWin.QueueWindowRecovery()
        return
    }
    MyMainWin._startupPending := false
    MainSoftData.MyGui := GuiAdapter(MyMainWin.ui)
    try MainSoftData.MyGui.Title := "RMTv" RMT_VERSION_DISPLAY
    catch as e
        RMTLogUi("主窗口", "更新标题失败: " e.Message, RMT_LV_WARN)
    MainSoftData.TabCtrl := TabAdapter(MyMainWin.ui, MyMainWin)
    MainSoftData.TabCtrl._value := MainSoftData.TableIndex
    MainSoftData.BtnSave := CtrlAdapter("BtnSave", MyMainWin.ui, "Text")

    MyTriggerKeyGui.SureFocusCon := MainSoftData.BtnSave
    MyTriggerStrGui.SureFocusCon := MainSoftData.BtnSave
    MyReplaceKeyGui.SureFocusCon := MainSoftData.BtnSave
    MyUIMacroSettingGui.SureFocusCon := MainSoftData.BtnSave

    if (startup) {
        background := MainSoftData.IsMinStart
        OnOpen()
        SetTimer(ObjBindMethod(SupportReminder, "OnStartup", background), -100)
    } else if (!MainSoftData.IsMinStart)
        RequestMainWindowShow(MyMainWin.ui)

    ; 辅助窗口或托盘刷新失败不能阻断主窗显示与重建。
    if (startup) {
        try SetCMDTipValue(MySoftData.CMDTip)
        catch as e
            RMTLogUi("主窗口", "刷新命令提示失败: " e.Message, RMT_LV_WARN)
    }
    try RefreshListenVarGui()
    catch as e
        RMTLogUi("主窗口", "刷新变量监视器失败: " e.Message, RMT_LV_WARN)
}

OnOpen() {
    if (MainSoftData.IsMinStart) {
        ; 保留后台状态直到用户主动显示，启动自检重启时仍需沿用。
        ; 新引擎在发首帧通知前已经隐藏窗口，旧引擎仍可在此补藏。
        if (DllCall("user32\IsWindowVisible", "Ptr", MainSoftData.MyGui.Hwnd, "Int"))
            MainSoftData.MyGui.Hide()
        RmtLogMainWindow("后台启动收起主窗")
        return
    }

    try CfgWrite(false, SettingFile, SettingSection, "IsReload")
    ; 确认主窗可见并激活。
    RequestMainWindowShow(MyMainWin.ui)
}

CancelMainWindowShow(ui) {
    if (IsObject(ui) && ui.HasOwnProp("_showMainTick")) {
        SetTimer(ui._showMainTick, 0)
        ui.DeleteProp("_showMainTick")
    }
}

RequestMainWindowShow(ui) {
    CancelMainWindowShow(ui)
    ui._showMainTick := ShowMainWindowAfterFirstFrame.Bind(ui, A_TickCount + 30000)
    SetTimer(ui._showMainTick, -1)
}

ShowMainWindowAfterFirstFrame(ui, deadline) {
    ; -min、关闭到托盘和替换窗口都能取消旧请求。
    if (!ui.HasOwnProp("_showMainTick"))
        return
    tick := ui._showMainTick
    if (MainSoftData.IsMinStart || MyMainWin.ui != ui || MyMainWin.closed) {
        CancelMainWindowShow(ui)
        return
    }
    hwnd := ui.wpfHwnd
    if (!hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
        CancelMainWindowShow(ui)
        RmtLogMainWindow("显示时句柄失效", RMT_LV_WARN)
        MyMainWin.QueueWindowRecovery()
        return
    }
    ; 登录高峰中界面进程可能暂时繁忙。只恢复有效主窗，不强制解除系统的虚拟桌面遮罩。
    shown := false
    flags := XamlWin._CloakFlags(hwnd)
    if (!flags) {
        if (!DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int") || DllCall("user32\IsIconic", "Ptr", hwnd, "Int")) {
            ; ShowWindowAsync 成功仅代表请求已投递，确认真正可见后停止重试。
            shown := MainSoftData.MyGui.Show() && DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int")
                && !DllCall("user32\IsIconic", "Ptr", hwnd, "Int")
        } else {
            shown := true
            if (!WinActive("ahk_id " hwnd))
                try WinActivate("ahk_id " hwnd)
        }
    }
    if (!ui.HasOwnProp("_showMainTick") || ui._showMainTick != tick)
        return
    if (!shown && A_TickCount < deadline) {
        SetTimer(tick, -250)
        return
    }
    CancelMainWindowShow(ui)
    if (!shown) {
        RmtLogMainWindow("等待主窗显示超时", RMT_LV_WARN)
        return
    }
    if (!DllCall("user32\IsZoomed", "Ptr", hwnd, "Int")) {
        ; 显示器布局可能在启动或收起到托盘后改变，按实际窗口位置复查。
        rc := Buffer(16)
        if (DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int")
            && !RmtMainTitleOnScreen(NumGet(rc, 0, "Int"), NumGet(rc, 4, "Int"), NumGet(rc, 8, "Int"))) {
            RmtLogMainWindow("标题栏超出工作区，重新定位")
            XamlWin.NudgeIfOff(ui, 0, 0, true)
        }
    }
    RmtLogMainWindow("主窗显示完成")
}

; 主窗口开始进入任务栏时才展示托盘，启动期间的状态刷新只换图标，不提前显示。
RevealStartupTray() {
    global RmtTrayReady
    SetTimer(RevealStartupTray, 0)
    if (RmtTrayReady)
        return
    RmtTrayReady := true
    A_IconHidden := false
}

; 主窗口实际属于引擎进程，需显式告诉任务栏固定后应启动 RMT，而不是引擎 DLL。
class RmtTaskbarIdentity {
    ; 子窗口和首次启动免责声明均在 Show 前使用同一应用身份及图标。
    static Prepare(ui) {
        if (!IsObject(ui) || !ui.HasProp("xaml") || ui.wpfHwnd)
            return
        xaml := ui.xaml
        headEnd := InStr(xaml, ">")
        if (!headEnd)
            return
        head := SubStr(xaml, 1, headEnd)
        if (!RegExMatch(head, "\sIcon\s*=")) {
            iconAttr := this.IconAttribute()
            if (iconAttr != "")
                xaml := SubStr(head, 1, -1) iconAttr ">" SubStr(xaml, headEnd + 1)
        }
        if (!InStr(xaml, 'x:Key="RmtTaskbarRelaunchCommand"'))
            xaml := StrReplace(xaml, "</Window.Resources>", this.Resources() "</Window.Resources>")
        ui.xaml := xaml
    }

    ; WPF 在解析 Window.Icon 时立即读取文件，缺失时省略该属性。
    static IconAttribute() {
        path := RmtPaths.Image("Soft\rabbit.ico")
        attrs := FileExist(path)
        if (!attrs || InStr(attrs, "D"))
            return ""
        return ' Icon="' EscapeXamlXml(RmtPaths.ImageSource(path)) '"'
    }

    static LaunchCommand() {
        return A_IsCompiled ? '"' RmtPaths.ScriptFile '"' : '"' RmtPaths.Interpreter '" "' RmtPaths.ScriptFile '"'
    }

    static Resources() {
        command := EscapeXamlXml(this.LaunchCommand())
        icon := EscapeXamlXml(RmtPaths.Image("Soft\rabbit.ico,0"))
        return '<sys:String x:Key="RmtTaskbarRelaunchCommand">' command '</sys:String>'
            . '<sys:String x:Key="RmtTaskbarRelaunchIcon">' icon '</sys:String>'
    }

}

; 主窗口关闭时清理所有鼠标热键订阅
OnGuiClose(*) {
    WinHotkey.UnsubscribeAllMouse()
    MyCMDTipGui._wheelCb := ""
    MyFreePasteGui._wheelCb := ""
    MyTargetGui._lbuttonCb := ""
}

; 统一主窗口默认尺寸（物理像素），与 1400×787 设计比例一致。
GetMainWindowDefaultSize() => GetScreenScaledWindowSize(1400, 787)

GetScreenScaledWindowSize(designWidth, designHeight, screenWidth := A_ScreenWidth, screenHeight := A_ScreenHeight) {
    scale := Min(screenWidth / 1920, screenHeight / 1080)
    return [Round(designWidth * scale), Round(designHeight * scale)]
}

; 读取主窗普通态物理像素 [x,y,w,h]；BuildAndShow 注入与旧调用共用。
GetLastWinPos() {
    place := ParseLastWinPlacement()
    if (IsObject(place))
        return [place.left, place.top, place.right - place.left, place.bottom - place.top]
    return []
}

; 旧 LastWinPos：xπyπwπh 或 xπyπSπ系数（仅给 ParseLastWinPlacement 回退）。
GetLastWinPosFromParts(WinPosArr) {
    if (WinPosArr.Length < 4 || !IsNumber(WinPosArr[1]) || !IsNumber(WinPosArr[2]))
        return []
    x := Number(WinPosArr[1]), y := Number(WinPosArr[2])
    VirtualWidth := SysGet(78)
    VirtualHeight := SysGet(79)
    virtualLeft := SysGet(76), virtualTop := SysGet(77)
    if (x < virtualLeft - 100 || x >= virtualLeft + VirtualWidth
        || y < virtualTop - 100 || y >= virtualTop + VirtualHeight)
        return []
    if (WinPosArr[3] == "S" && IsNumber(WinPosArr[4])) {
        dpi := A_ScreenDPI / 96.0
        dipSW := A_ScreenWidth / dpi
        dipSH := A_ScreenHeight / dpi
        fs := Min(dipSW / 1920, dipSH / 1080)
        scale := Float(WinPosArr[4])
        if (fs <= 0 || scale <= 0 || scale > 3)
            return []
        uiScale := (IsSet(MainSoftData) && MainSoftData.HasProp("UiScale") && IsNumber(MainSoftData.UiScale))
            ? Max(0.5, Number(MainSoftData.UiScale) / 100) : 1
        w := Round(1400 * fs * scale * dpi * uiScale)
        h := Round(787 * fs * scale * dpi * uiScale)
        if (w < 400 || h < 300)
            return []
        return [x, y, w, h]
    }
    if (!IsNumber(WinPosArr[3]) || !IsNumber(WinPosArr[4]) || WinPosArr[3] < 400 || WinPosArr[4] < 300)
        return []
    return [x, y, Min(Number(WinPosArr[3]), VirtualWidth), Min(Number(WinPosArr[4]), VirtualHeight)]
}

RefreshGui() {
    MainSoftData.IsMinStart := false
    RmtLogMainWindow("收到显示请求")
    try CfgWrite(false, SettingFile, SettingSection, "IsReload")

    if (MyMainWin.closed || !IsObject(MyMainWin.ui)
        || (MyMainWin.HasOwnProp("_windowRecoveryFailed") && MyMainWin._windowRecoveryFailed)
        || (MyMainWin.ui.wpfHwnd && !DllCall("user32\IsWindow", "Ptr", MyMainWin.ui.wpfHwnd, "Int"))) {
        MyMainWin.QueueWindowRecovery()
        return
    }

    ; 区分正在建窗和等待已超时。超时后即使有适配器，也可能从未收到 HWND。
    if (RmtWinReadyTimerOn) {
        WaitMainWinReady(RefreshGuiWhenReady)
        return
    }
    RefreshGuiWhenReady()
}

RefreshGuiWhenReady() {
    if (MainSoftData.IsMinStart)
        return
    if (!MainWinHwndReady() || !HasMethod(MainSoftData.MyGui, "Show") || MainSoftData.MyGui.ui != MyMainWin.ui) {
        MyMainWin.QueueWindowRecovery()
        return
    }
    RequestMainWindowShow(MyMainWin.ui)
    RefreshListenVarGui()
}

RefreshListenVarGui(isForce := false) {
    IsOenListVar := MainSoftData.IsOpenListenVar
    if (!isForce && !IsOenListVar)
        return

    LastPosStr := MainSoftData.ListenVarPos
    WinPosArr := StrSplit(LastPosStr, "π")
    if (WinPosArr.Length == 2 && IsNumber(WinPosArr[1]) && IsNumber(WinPosArr[2])) {
        bounds := UIMacroScreen.VirtualRect()
        VirtualX := bounds.x, VirtualY := bounds.y
        VirtualWidth := bounds.w, VirtualHeight := bounds.h
        isXValid := WinPosArr[1] >= VirtualX && WinPosArr[1] < VirtualX + VirtualWidth
        isYValid := WinPosArr[2] >= VirtualY && WinPosArr[2] < VirtualY + VirtualHeight
        if (isXValid && isYValid) {
            MyVarListenGui.ShowGui(WinPosArr[1], WinPosArr[2])
            return
        }
    }

    MyVarListenGui.ShowGui()
}

RefreshToolUI() {
    global MainSoftData
    ; XAML 版：Tool*Ctrl 由异步 BuildToolTab 赋值（_PopulateAsync），窗口显示瞬间鼠标移动
    ; 可能先触发本函数（BindUtil 鼠标钩子），控件未赋值时直接跳过，避免对不存在属性赋值抛错
    if (!MainSoftData.HasProp("ToolMousePosCtrl") || !IsObject(MainSoftData.ToolMousePosCtrl))
        return
    ; 100ms 一次整块刷新，合并下发，避免逐条同步跨进程往返。
    pairs := [
        [MainSoftData.ToolMousePosCtrl, MainSoftData.PosStr],
        [MainSoftData.ToolProcessNameCtrl, MainSoftData.ProcessName],
        [MainSoftData.ToolProcessTileCtrl, MainSoftData.ProcessTile],
        [MainSoftData.ToolProcessPidCtrl, MainSoftData.ProcessPid],
        [MainSoftData.ToolProcessClassCtrl, MainSoftData.ProcessClass],
        [MainSoftData.ToolProcessIdCtrl, MainSoftData.ProcessId],
        [MainSoftData.ToolWinOriginCtrl, MainSoftData.WinOriginStr],
        [MainSoftData.ToolWinSizeCtrl, MainSoftData.WinSizeStr],
        [MainSoftData.ToolColorCtrl, MainSoftData.Color],
        [MainSoftData.ToolMouseWinPosCtrl, MainSoftData.WinPosStr]
    ]
    if (MainSoftData.HasProp("ToolProcessMetricsCtrls")) {
        for field, ctrl in MainSoftData.ToolProcessMetricsCtrls
            pairs.Push([ctrl, MouseProcessMonitor.Text(field)])
    }
    CtrlAdapter.RefreshAll(pairs)
}

; 编辑快捷键：确认选择后再同步到 MainSoftData（以及显示控件）
OnEditHotkeyAndSync(showCon, keyCon, OnlyTriggerKey, fieldName, *) {
    SyncAfterSure(val) {
        MainSoftData.%fieldName% := val
        try showCon.Value := val
        try keyCon.Value := val
    }
    MyEditHotkeyGui.AfterSureAction := SyncAfterSure
    OnOpenEditHotkeyGui(showCon, keyCon, OnlyTriggerKey)
}

; 设置页数值编辑：输入过程中允许空/非法字符，仅在合法整数时写回
OnSettingIntEditChange(fieldName, ctrl, *) {
    v := Trim(ctrl.Value)
    if (v != "" && IsInteger(v))
        MainSoftData.%fieldName% := Integer(v)
}

; 托盘初始化不依赖异步 WPF 句柄；启动期间也要有可恢复窗口的入口。
CustomTrayMenu() {
    ; 先整表清空：AHK 默认会加「打开 / 帮助 / Window Spy / 重新加载脚本 / 编辑脚本 / 退出」，
    ; 这些对用户没意义（编译版里名字还是英文），下面只放软件自己的项。
    try A_TrayMenu.Delete()
    A_TrayMenu.Add(GetLang("显示窗口"), (*) => RefreshGui())
    A_TrayMenu.Add(GetLang("日志中心"), (*) => LogCenterGui.ShowGui())
    A_TrayMenu.Add()
    A_TrayMenu.Add(GetLang("休眠"), (*) => OnSuspendHotkey())
    A_TrayMenu.Add(GetLang("开始录制"), (*) => OnTrayStartRecord())
    A_TrayMenu.Add(GetLang("结束录制"), (*) => OnTrayEndRecord())
    A_TrayMenu.Add()
    ; 退出走 ExitApp，OnExitSoft 里的保存与清理照常执行
    A_TrayMenu.Add(GetLang("退出"), (*) => ExitApp())
    if (MainSoftData.IsSuspend)
        try A_TrayMenu.Check(GetLang("休眠"))
    A_TrayMenu.ClickCount := 1
    A_TrayMenu.Default := GetLang("显示窗口")
    OnMessage(0x404, ObjBindMethod(TrayMenuGui, "OnTrayNotify"))
    UpdateMacroTrayIcon()
}

class TrayMenuGui {
    static ui := ""
    static _watch := ""
    static _open := false

    static OnTrayNotify(wParam, lParam, msg, hwnd) {
        if (lParam == 0x205) { ; WM_RBUTTONUP
            SetTimer(() => TrayMenuGui.Show(), -1)
            return 0
        }
    }

    static Close(*) {
        if (!this._open && !IsObject(this.ui))
            return
        this._open := false
        if (IsObject(this._watch)) {
            SetTimer(this._watch, 0)
            this._watch := ""
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
            this.ui := ""
        }
    }

    static Show() {
        this.Close()
        this._open := true
        ff := MainSoftData.FontType
        fs := XAMLHost.FontSize()

        menuStyle := '<Style x:Key="TrayMenuItemBtn" TargetType="Button">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="FontFamily" Value="' ff '"/>'
            . '<Setter Property="FontSize" Value="' fs '"/>'
            . '<Setter Property="Padding" Value="12,6"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Left"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value>'
            . '<ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}" Margin="2,1">'
            . '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource Accent}"/>'
            . '<Setter Property="Foreground" Value="White"/>'
            . '</Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate>'
            . '</Setter.Value></Setter></Style>'

        root := XAML_Generator("Border").Background("{DynamicResource DropdownBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("8").Padding("4").Margin("6,6,6,0").MinWidth("140")
        stack := root.Add("StackPanel").Orientation("Vertical")

        items := [
            {name: "TrayShow", text: GetLang("显示窗口"), bold: true},
            {name: "TrayLog", text: GetLang("日志中心")},
            {sep: true},
            {name: "TraySuspend", text: GetLang("休眠") (MainSoftData.IsSuspend ? "  ✓" : "")},
            {name: "TrayRecStart", text: GetLang("开始录制")},
            {name: "TrayRecEnd", text: GetLang("结束录制")},
            {sep: true},
            {name: "TrayExit", text: GetLang("退出")}
        ]
        for it in items {
            if (it.HasOwnProp("sep")) {
                stack.Add("Border").Height("1").Margin("8,4").Background("{DynamicResource ControlBorder}").Opacity("0.6")
                continue
            }
            btn := stack.Add("Button").Name(it.name).Content(it.text).Style("{StaticResource TrayMenuItemBtn}")
            if (it.HasOwnProp("bold") && it.bold)
                btn.FontWeight("SemiBold")
        }

        UIMacroScreen.Cursor(&mx, &my)
        area := this._MenuArea(mx, my)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "0")
        ui := XAMLHost(StrReplace(tmp, "%app%", root.ToStringAndRelease()), "", "")
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"',
            Format('ShowInTaskbar="False" Topmost="True" Opacity="0" SizeToContent="WidthAndHeight" Left="{}" Top="{}"'
                , PhysToDip(mx), PhysToDip(my)))
        ui.xaml := StrReplace(ui.xaml, 'ResizeMode="CanResize"', 'ResizeMode="NoResize"')
        ui.xaml := StrReplace(ui.xaml, 'AllowsTransparency="False"', 'AllowsTransparency="True"')
        ui.xaml := StrReplace(ui.xaml, 'WindowStartupLocation="CenterScreen"', 'WindowStartupLocation="Manual"')
        ui.xaml := StrReplace(ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' ff '"')
        ui.xaml := StrReplace(ui.xaml, '%resources%', menuStyle
            . '<sys:Boolean x:Key="RmtRevealTimeout">True</sys:Boolean>'
            . '<sys:Boolean x:Key="RmtPanelPositionPending">True</sys:Boolean>')

        ui.OnEvent("Window", "LoadedHwnd", (*) => this._PositionMenu(ui, mx, area))
        ui.OnEvent("Window", "Deactivated", (*) => (this.ui == ui && this.Close()))
        ui.OnEvent("TrayShow", "Click", (*) => (this.Close(), RefreshGui()))
        ui.OnEvent("TrayLog", "Click", (*) => (this.Close(), LogCenterGui.ShowGui()))
        ui.OnEvent("TraySuspend", "Click", (*) => (this.Close(), OnSuspendHotkey()))
        ui.OnEvent("TrayRecStart", "Click", (*) => (this.Close(), OnTrayStartRecord()))
        ui.OnEvent("TrayRecEnd", "Click", (*) => (this.Close(), OnTrayEndRecord()))
        ui.OnEvent("TrayExit", "Click", (*) => (this.Close(), ExitApp()))

        this.ui := ui
        this._watch := ObjBindMethod(this, "_WatchMenu", ui)
        SetTimer(this._watch, 15)
        try {
            if (XamlWin.OpenNoWait(ui, "", 0)) {
                SetTimer(ObjBindMethod(this, "_CheckMenu", ui), -2500)
                return
            }
        }
        this._CheckMenu(ui)
    }

    ; 从托盘打开时窗口可能未获焦，点击桌面或任务栏也未必触发 Deactivated。
    static _WatchMenu(ui) {
        if (this.ui != ui)
            return
        if (GetKeyState("Escape", "P")) {
            this.Close()
            return
        }
        if !(GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || GetKeyState("MButton", "P"))
            return
        UIMacroScreen.Cursor(&x, &y)
        target := UIMacroScreen.WindowAt(x, y)
        if (ui.wpfHwnd && DllCall("user32\GetAncestor", "Ptr", target, "UInt", 2, "Ptr") == ui.wpfHwnd)
            return
        if (this.ui == ui)
            this.Close()
    }

    static _MenuArea(mx, my) {
        area := UIMacroScreen.MonitorRectAt(mx, my, true)
        ; 自动隐藏时工作区仍占满屏幕，右键时读取已展开的任务栏边界。
        screen := UIMacroScreen.MonitorRectAt(mx, my)
        if (area["bottom"] < screen["bottom"])
            return area
        for cls in ["Shell_TrayWnd", "Shell_SecondaryTrayWnd"] {
            for hwnd in WinGetList("ahk_class " cls) {
                try bar := UIMacroScreen.Rect(hwnd)
                catch
                    continue
                if (bar["left"] <= mx && mx < bar["right"] && bar["bottom"] >= screen["bottom"]
                    && bar["top"] > screen["top"] && bar["top"] < screen["bottom"]) {
                    area["bottom"] := bar["top"]
                    return area
                }
            }
        }
        return area
    }

    static _PositionMenu(ui, mx, area) {
        if (!this._open || this.ui != ui)
            return
        XamlWin.OnLoadTheme(ui)
        ; 首帧显示前按实际外框定位，底边无透明留白，紧贴任务栏上沿。
        try {
            rect := UIMacroScreen.Rect(ui.wpfHwnd)
            w := rect["right"] - rect["left"], h := rect["bottom"] - rect["top"]
            x := Max(area["left"], Min(mx - w // 2, area["right"] - w))
            y := Max(area["top"], area["bottom"] - h)
            if (!UIMacroScreen.Move(ui.wpfHwnd, x, y))
                throw OSError()
            ui.Update("Window", "Opacity", "1")
            ui.Update("Window", "CompletePanelPosition", "")
        } catch {
            if (this.ui == ui) {
                this.Close()
                A_TrayMenu.Show()
            }
        }
    }

    static _CheckMenu(ui) {
        if (!this._open || this.ui != ui)
            return
        hwnd := ui.wpfHwnd
        if (hwnd && DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int") && !(XamlWin._CloakFlags(hwnd) & 1))
            return
        this.Close()
        try RMTLogUi("托盘", "自定义菜单未显示，改用系统菜单", RMT_LV_WARN)
        A_TrayMenu.Show()
    }
}

; 所有全局状态共用同一优先级，窗口与托盘不会各自保留过期状态。
GetMacroUiState() {
    if (MainSoftData.IsSuspend)
        return "sleep"
    if (MainSoftData.IsPause)
        return "pause"
    return MySoftData.IsMacroWorking ? "running" : "idle"
}

; WPF 的 Image 默认读取 ICO 最小帧，界面用高清 PNG，托盘按系统尺寸选 ICO。
GetMacroUiIconPath(state := "", tray := false) {
    if (state == "")
        state := GetMacroUiState()
    static icons := Map("sleep", "rabbitSleep", "pause", "rabbitPause", "running", "rabbitRunning", "idle", "rabbit")
    return RmtPaths.Image("Soft\" icons[state] (tray ? ".ico" : ".png"))
}

UpdateMacroTrayIcon() {
    state := GetMacroUiState()
    MacroStatusGui.Refresh(state)
    ; Freeze 防止源码运行时 Suspend/Pause 在回调结束后覆盖为 AHK 内置图标。
    TraySetIcon(GetMacroUiIconPath(state, true), 1, true)
    if (RmtTrayReady)
        A_IconHidden := false
    labels := Map("sleep", "休眠中", "pause", "暂停中", "running", "运行中", "idle", "就绪")
    tip := "RMTv" RMT_VERSION_DISPLAY " · " GetLang(labels[state])
    if (IsProcessElevated())
        tip .= "`n" GetLang("管理员权限")
    A_IconTip := tip
    if (IsSet(MyMainWin) && IsObject(MyMainWin))
        MyMainWin.RefreshGlobalState()
}

OnTrayStartRecord(*) {
    if (RI_isActive || (IsSet(CD_canceled) && !CD_canceled && (IsSet(RecordCountdownGui) && RecordCountdownGui != "")))
        return
    UIControls.ToolCheckRecord.Value := true
    OnToolRecordMacro(false)
}

OnTrayEndRecord(*) {
    if (!RI_isActive && !(IsSet(CD_canceled) && !CD_canceled && (IsSet(RecordCountdownGui) && RecordCountdownGui != "")))
        return
    UIControls.ToolCheckRecord.Value := false
    OnForceEndRecord()
}

; 源码使用 Docs\Web，发行版使用 Docs；路径同时供文件校验使用。
GetHelpDocRelativePath() {
    if (!A_IsCompiled)
        return "Docs\Web\index.html"
    if (FileExist(RmtPaths.Script("Docs\index.html")) || !FileExist(RmtPaths.Script("Docs\Web\index.html")))
        return "Docs\index.html"
    return "Docs\Web\index.html"
}

GetHelpDocPath() {
    return RmtPaths.Script(GetHelpDocRelativePath())
}

; 标题栏执行钮提示：Alt + L：执行
CmdEditorPlayTip(hotkey := "!l") {
    disp := FormatHotkeyDisplay(hotkey)
    if (disp == "")
        disp := hotkey
    disp := StrReplace(disp, "+", " + ")
    act := GetLang("执行")
    if (act == "")
        act := "执行"
    return disp == "" ? act : disp "：" act
}

; 指令编辑器标题栏：手册跳转对应章节，视频按永久主题编号匹配
; playAction 非空时显示执行钮；targeterAction 显示定位取色器；f1Action 显示 F1 定位
; 标题栏动作不需要 XAML Click 传入的 state、控件名和事件名，统一无参调用。
BindCmdEditorChrome(ui, topic, helpRoute := "", playAction := "", playHotkey := "!l", targeterAction := "", f1Action := "", f2Action := "", f3Action := "") {
    if (!IsObject(ui))
        return
    ; 所有指令编辑器（含动态卡片）的类型切换共用事件级刷新合并。
    ui._batchEditorRefresh := true
    ; 指令编辑器每次新建宿主，关闭后释放事件表与宿主注册项。
    ui.disposeOnClose := true
    hash := "#指令手册"
    helpRoute := Trim(helpRoute)
    if (helpRoute != "")
        hash := (SubStr(helpRoute, 1, 1) == "#") ? helpRoute : "#" helpRoute
    ui.OnEvent("BtnCmdHelp", "Click", (*) => OnOpenRmtDoc(hash))
    Classroom.Bind(ui, topic)
    if (playAction != "") {
        try ui.Update("BtnCmdPlay", "Visibility", "Visible")
        disp := CmdEditorPlayTip(playHotkey)
        try ui.Update("BtnCmdPlay", "ToolTip", disp)
        ui.OnEvent("BtnCmdPlay", "Click", (*) => playAction())
    }
    if (targeterAction != "") {
        try ui.Update("BtnCmdTargeter", "Visibility", "Visible")
        try ui.Update("BtnCmdTargeter", "ToolTip", GetLang("定位取色器"))
        ui.OnEvent("BtnCmdTargeter", "Click", (*) => targeterAction())
    }
    if (f1Action != "") {
        try ui.Update("BtnCmdF1", "Visibility", "Visible")
        f1Tip := GetLang("F1:选取当前坐标")
        f1Tip := StrReplace(f1Tip, "F1:", "F1：")
        try ui.Update("BtnCmdF1", "ToolTip", f1Tip)
        ui.OnEvent("BtnCmdF1", "Click", (*) => f1Action())
    }
    if (f2Action != "") {
        try ui.Update("BtnCmdF2", "Visibility", "Visible")
        try ui.Update("BtnCmdF2", "ToolTip", GetLang("F2：截图"))
        ui.OnEvent("BtnCmdF2", "Click", (*) => f2Action())
    }
    if (f3Action != "") {
        try ui.Update("BtnCmdF3", "Visibility", "Visible")
        try ui.Update("BtnCmdF3", "ToolTip", GetLang("F3：选取当前颜色"))
        ui.OnEvent("BtnCmdF3", "Click", (*) => f3Action())
    }
}

; 只替换指令初始绑定，保留运行时窗口、模块、变量和用户指定的固定窗口。
IsDefaultEditorWindow(value) {
    value := GetLangKey(Trim(value))
    return value == "" || value == "{宏设置窗口绑定}" || value == "{绑定窗口}"
}

; 用拾取时的实际句柄换算坐标，避免同名窗口匹配到另一实例。
EditorPickedWindowInfo(hwnd) {
    if (!hwnd)
        return ""
    try {
        title := WinGetTitle(hwnd)
        className := WinGetClass(hwnd)
        process := ""
        try process := WinGetProcessName(hwnd)
        ; 分隔符无法作为匹配字段保存。
        if (InStr(title, "⎖"))
            title := ""
        if (className != "" && !InStr(className process, "⎖"))
            return title "⎖" className "⎖" process
    }
    return ""
}

CmdEditorF1Updates(mode) {
    isRange := mode == "area"
    tip := GetLang(isRange ? "F1：框选范围" : "F1:选取当前坐标")
    return [
        {ControlName: "BtnCmdF1Glyph", PropertyName: "Visibility", Value: isRange ? "Collapsed" : "Visible"},
        {ControlName: "BtnCmdF1RangeGlyph", PropertyName: "Visibility", Value: isRange ? "Visible" : "Collapsed"},
        {ControlName: "BtnCmdF1", PropertyName: "ToolTip", Value: tip},
        {ControlName: "BtnCmdF1", PropertyName: "Visibility", Value: mode == "" ? "Collapsed" : "Visible"}]
}

; 标题去掉「编辑器」后缀：宏指令-移动编辑器 → 宏指令-移动
CmdEditorDisplayTitle(title) {
    s := String(title)
    try s := StrReplace(s, GetLang("编辑器"), "")
    s := StrReplace(s, "编辑器", "")
    return Trim(s)
}

; 按窗口标题匹配指令图标（优先用指令配置，长名字先命中）
CmdEditorTitleIcon(title) {
    t := String(title)
    if (InStr(t, "宏指令编辑器"))
        return ""
    best := "", bestLen := 0
    try {
        if (IsSet(MyMacroGui) && IsObject(MyMacroGui) && MyMacroGui.HasProp("SubGuiConfig")) {
            for config in MyMacroGui.SubGuiConfig {
                cand := [config.name]
                try cand.Push(GetLang(config.name))
                try cand.Push(GetLang(config.name "编辑器"))
                for k in cand {
                    if (k != "" && InStr(t, k) && StrLen(k) > bestLen) {
                        best := config.icon
                        bestLen := StrLen(k)
                    }
                }
            }
        }
    }
    if (best != "")
        return best
    static pairs := ""
    if (!IsObject(pairs)) {
        pairs := [
            ["鼠标", "Images\Soft\MouseCommandBright32.png"],
            ["搜索Pro", "Images\Soft\SearchPro.png"],
            ["搜索All", "Images\Soft\SearchAll.png"],
            ["搜索Combo", "Images\Soft\SearchCombo.png"],
            ["如果Pro", "Images\Soft\IfPro.png"],
            ["变量提取", "Images\Soft\Extract.png"],
            ["提取文本", "Images\Soft\Extract.png"],
            ["文本处理", "Images\Soft\TextOps.png"],
            ["网络请求", "Images\Soft\HttpRequest.png"],
            ["文件读写", "Images\Soft\FileIO.png"],
            ["Excel", "Images\Soft\Excel.png"],
            ["窗口管理", "Images\Soft\WindowManage.png"],
            ["进程管理", "Images\Soft\ProcessManage.png"],
            ["窗口信息", "Images\Soft\WindowManage.png"],
            ["窗口操作", "Images\Soft\WindowAdjustGear32.png"],
            ["控件信息", "Images\Soft\ControlInfo.png"],
            ["控件操作", "Images\Soft\ControlOperation.png"],
            ["AI判断", "Images\Soft\AiDecision.png"],
            ["YOLO", "Images\Soft\Yolo.png"],
            ["翻译", "Images\Soft\TextOps.png"],
            ["按键检测", "Images\Soft\KeyListen.png"],
            ["手柄检测", "Images\Soft\JoyListen.png"],
            ["后台鼠标", "Images\Soft\Mouse.png"],
            ["后台按键", "Images\Soft\Key.png"],
            ["增量移动", "Images\Soft\DeltaMove.png"],
            ["移动", "Images\Soft\Move.png"],
            ["RMT指令", "Images\Soft\RmtCommand.png"],
            ["跳转", "Images\Soft\FlowJump.png"],
            ["宏操作", "Images\Soft\MacroAction.png"],
            ["间隔", "Images\Soft\Time.png"],
            ["按键", "Images\Soft\Key.png"],
            ["手柄", "Images\Soft\Joy.png"],
            ["搜索", "Images\Soft\Search.png"],
            ["输入", "Images\Soft\Input.png"],
            ["输出", "Images\Soft\Output.png"],
            ["循环", "Images\Soft\Loop.png"],
            ["变量", "Images\Soft\Var.png"],
            ["如果", "Images\Soft\If.png"],
            ["运算", "Images\Soft\Operation.png"],
            ["运行", "Images\Soft\Run.png"],
            ["数组", "Images\Soft\Arr.png"],
            ["等待确定", "Images\Soft\WaitConfirm.png"],
            ["等待", "Images\Soft\Wait.png"],
            ["时间", "Images\Soft\Time.png"],
            ["倒计时", "Images\Soft\Time.png"],
            ["提示", "Images\Soft\Prompt.png"],
            ["区块", "Images\Soft\Block.png"],
            ["注释", "Images\Soft\Comment.png"],
            ["抓图", "Images\Soft\ScreenShot.png"]
        ]
    }
    for p in pairs {
        if (InStr(t, p[1]))
            return p[2]
    }
    return ""
}

; 指令编辑器确定按钮：与间隔编辑器同款
class CmdEditorForm {
    ; 只切换显示层，保留假分支的未保存内容和保存时读取的原文。
    static SearchMissEditor(area, height) {
        area.Rows(String(height))
        editor := area.Add("Grid")
        trigger := editor.Add("Grid.Style").Add("Style").TargetType("Grid").Add("Style.Triggers")
            .Add("DataTrigger").SetMarkup("Binding", "{Binding Text, ElementName=SearchCountCon}").Value(GetLang("无限"))
        trigger.Add("Setter").Property("Visibility").Value("Collapsed")
        trigger.Add("Setter").Property("IsEnabled").Value("False")

        hint := area.Add("Border").Padding("6,0").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").CornerRadius("4")
        style := hint.Add("Border.Style").Add("Style").TargetType("Border")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Style.Triggers").Add("DataTrigger").SetMarkup("Binding", "{Binding Text, ElementName=SearchCountCon}").Value(GetLang("无限"))
            .Add("Setter").Property("Visibility").Value("Visible")
        hint.Add("TextBlock").Text(GetLang("无限搜索时不会执行假分支。将搜索次数改为数字即可编辑。")).TextWrapping("Wrap")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}").FontSize(this.FontSize())
        return editor
    }

    ; 设置页和指令表单共用的悬停问号。标题和可换行正文跟随主题文字色。
    static HelpXaml(name, title, text, column := 0) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        body := RegExReplace(EscapeXamlXml(text), "\R", "&#10;")
        head := title == "" ? "" : '<TextBlock Text="' EscapeXamlXml(title) '" FontWeight="Bold" FontSize="13" Foreground="{DynamicResource TextMain}" Margin="0,0,0,5"/>'
        tipXaml := '<ToolTip ' ns ' Placement="Mouse" HorizontalOffset="12" VerticalOffset="-8" Padding="11,9" Background="{DynamicResource DropdownBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1">'
            . '<StackPanel MaxWidth="380">' head
            . '<TextBlock Text="' body '" TextWrapping="Wrap" FontSize="12" LineHeight="19" Foreground="{DynamicResource TextMain}"/></StackPanel>'
            . '</ToolTip>'
        return '<Border Grid.Column="' column '" Name="' name '" Width="24" MinHeight="24" Margin="4,0,0,0" Padding="4,2" HorizontalAlignment="Left" VerticalAlignment="Center" Background="Transparent" Cursor="Help" Focusable="False" ToolTipService.InitialShowDelay="0" ToolTipService.ShowDuration="600000"><Border.ToolTip>' tipXaml '</Border.ToolTip><TextBlock Text="?" FontSize="11" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/></Border>'
    }

    ; 常规指令表单以控件信息编辑器为基准；专用布局不引用此宽度。
    static FieldWidth := 200
    static ColumnGap := 16
    static Width {
        get => 32 + this.ColumnGap + 2 * (this.LabelWidth() + this.FieldWidth)
    }
    static MinContentHeight := 280
    static FontSize() => XAMLHost.FontSize()
    static IconGap := 2
    static InputGap := 2
    static LabelTextWidth(fontSize := "") => 5 * XAMLHost.ScaleFontSizeRelative(fontSize == "" ? this.FontSize() : fontSize)
    static IconWidth(fontSize := "") => XAMLHost.ScaleFontSizeRelative(fontSize == "" ? this.FontSize() : fontSize) + 3 + this.IconGap
    static LabelWidth(fontSize := "") => this.IconWidth(fontSize) + this.LabelTextWidth(fontSize) + this.InputGap
    static SingleColumns() => [this.LabelWidth(), this.FieldWidth]
    static PairColumns() => [this.LabelWidth(), this.FieldWidth, this.ColumnGap, this.LabelWidth(), this.FieldWidth]

    ; 正文、路径和复合输入由调用处明确使用可伸展的内容列。
    static StretchRow(row) {
        for child in row._Children {
            if (child._Tag == "Grid.ColumnDefinitions" && child._Children.Length >= 2) {
                child._Children[2].Width("*")
                break
            }
        }
        return row
    }

    ; options：Map/对象，可选 Height、SizeToContent、MinWidth、MaxWidth、MinHeight、MaxHeight。
    ; 默认 SizeToContent=Height，并按编辑器显示器工作区补 Min/Max 高宽。
    static WindowAttrs(title, width := "", ownerHwnd := "", options := "") {
        if (width == "")
            width := this.Width
        width := Integer(width)
        display := XAMLHost.EditorDisplay(ownerHwnd)
        workH := Max(1, Floor(display.WorkHeight - 16))
        workW := Max(1, Floor(display.WorkWidth - 16))
        height := this._Opt(options, "Height", "")
        sizeToContent := this._Opt(options, "SizeToContent", "")
        minWidth := this._Opt(options, "MinWidth", "")
        maxWidth := this._Opt(options, "MaxWidth", "")
        minHeight := this._Opt(options, "MinHeight", "")
        maxHeight := this._Opt(options, "MaxHeight", "")
        if (height == "" && sizeToContent == "")
            sizeToContent := "Height"
        if (maxHeight == "")
            maxHeight := workH
        else
            maxHeight := Min(Integer(maxHeight), workH)
        if (minHeight == "")
            minHeight := Min(this.MinContentHeight, Integer(maxHeight))
        else
            minHeight := Min(Integer(minHeight), Integer(maxHeight))
        if (maxWidth == "")
            maxWidth := Max(width, workW)
        else
            maxWidth := Max(width, Integer(maxWidth))
        if (minWidth == "")
            minWidth := width == this.Width ? width : Min(width, Max(320, Floor(width * 0.85)))
        else
            minWidth := Min(Integer(minWidth), width)
        if (height != "") {
            height := Min(Integer(height), Integer(maxHeight))
            height := Max(Integer(height), Integer(minHeight))
        }
        attrs := 'Title="' EscapeXamlXml(String(title)) '" Width="' width '"'
            . ' MinWidth="' minWidth '" MaxWidth="' maxWidth '"'
            . ' MinHeight="' minHeight '" MaxHeight="' maxHeight '"'
        if (height != "")
            attrs .= ' Height="' height '"'
        if (sizeToContent != "")
            attrs .= ' SizeToContent="' sizeToContent '"'
        return attrs
    }

    static ApplyWindowSize(ui, title, width := "", ownerHwnd := "", options := "") {
        if (!IsObject(ui))
            return ui
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', this.WindowAttrs(title, width, ownerHwnd, options))
        return ui
    }

    static Open(ui, ownerHwnd := "") {
        if (!IsObject(ui))
            return false
        return XamlWin.Open(ui, "", ownerHwnd)
    }

    static _Opt(options, key, default := "") {
        if (!IsObject(options))
            return default
        if (options is Map)
            return options.Has(key) ? options[key] : default
        return options.HasOwnProp(key) ? options.%key% : default
    }

    static TimeValueTip(kind) {
        switch kind {
            case "时刻": return GetLang("按时、分、秒填写一天中的时刻。")
            case "时长": return GetLang("按时、分、秒填写持续时间。")
            case "时间戳": return GetLang("填写毫秒时间戳或选择时间变量。")
            case "毫秒": return GetLang("输入毫秒数或选择变量，例如 500。")
            case "毫秒-随机": return GetLang("从最短与最长毫秒数之间随机等待，支持变量。")
            default: return GetLang("时长：") " " GetLang(kind)
        }
    }

    static Row(parent, label, name := "", group := "CommandLabel", alignment := "Center", labelName := "", labelTip := "", fixedLabel := true) {
        row := parent.Add("Grid").Margin("0,4")
        if (name != "")
            row.Name(name)
        columns := row.Add("Grid.ColumnDefinitions")
        column := columns.Add("ColumnDefinition").Width(fixedLabel ? this.LabelWidth() : "Auto")
        if (!fixedLabel)
            column.SharedSizeGroup(group)
        columns.Add("ColumnDefinition").Width(this.FieldWidth)
        caption := this.Label(row, label).VerticalAlignment(alignment)
        if (fixedLabel)
            caption.Margin("0")
        if (labelTip != "" && RTrim(labelTip, " ：:") != RTrim(GetLang(label), " ：:"))
            caption.ToolTip(labelTip)
        if (labelName != "")
            caption.Name(labelName)
        return row
    }

    static Label(parent, text) {
        ; 保留 TextBlock 的名字和 Text 更新协议，图标由独立列显示。
        caption := parent.Add("TextBlock")
        ObjSetBase(caption, RmtFormLabel.Prototype)
        ; 不同字段可能译成同一个词（例如数组名和名称均为 Name），选图标时保留原键。
        caption._LabelKey := RTrim(text, " ：:")
        return caption.Text(RTrim(GetLang(caption._LabelKey), " ：:")).Width(this.LabelWidth()).FontSize(this.FontSize()).Margin("0")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
    }

    static SubArrayField(row, checkName, comboName, fontSize, checked := false) {
        tip := GetLang("不勾选时操作整个数组。勾选后填写子数组在原数组中的序号，从 1 开始，也可选择变量。")
        row.Cols(this.LabelWidth(fontSize), "*")
        row.Background("Transparent").ToolTip(tip)
        check := row.Add("CheckBox").Name(checkName).VerticalAlignment("Center")
            .IsChecked(checked ? "True" : "False").ToolTip(tip)
        ; 模板为勾选框内容预留 10 DIP，收窄到 2 DIP 以保持输入列对齐。
        this.Label(check, "子数组").FontSize(fontSize).Width("Auto").Margin("-8,0,0,0")
        field := row.Add("Grid").Grid_Column(1)
            .SetMarkup("IsEnabled", "{Binding IsChecked, ElementName=" checkName "}")
        ; 在容器上淡化，保留下拉框原有的主题样式。
        style := field.Add("Grid.Style").Add("Style").TargetType("Grid")
        style.Add("Style.Triggers").Add("Trigger").Property("IsEnabled").Value("False")
            .Add("Setter").Property("Opacity").Value("0.5")
        return field.Add("ComboBox").Name(comboName).IsEditable("True").FontSize(fontSize)
            .ToolTip(tip).SetProp("ToolTipService.ShowOnDisabled", "True")
    }

    ; 字符串拼装的动态表单也通过同一标签生成器取图标。
    static LabelXaml(text, props := 0) {
        parent := XAML_Generator("Grid")
        caption := this.Label(parent, text)
        if (IsObject(props))
            caption.Apply(props)
        try return caption.ToString()
        finally parent.ReleaseTree()
    }

    static TextBox(parent, name, height := 28) {
        box := parent.Add("TextBox").Name(name).Height(height).MinHeight(height)
            .VerticalContentAlignment("Center")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .Style("{StaticResource RmtSingleLineTextBox}")
        if (height > 28)
            box.Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
                .VerticalContentAlignment("Top").ScrollViewer_VerticalScrollBarVisibility("Auto")
        return box
    }

    static Combo(parent, name, editable := false) {
        return parent.Add("ComboBox").Name(name).Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center")
            .IsEditable(editable ? "True" : "False").IsTextSearchEnabled(editable ? "False" : "True")
    }

    ; 内容和回读仍为原始数值，说明只显示在下拉项右侧。
    static StateValueItem(value, description) {
        return '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' value '" TextSearch.Text="' value '" HorizontalContentAlignment="Stretch">'
            . '<ComboBoxItem.ContentTemplate><DataTemplate><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/>'
            . '<TextBlock Grid.Column="1" Text="' EscapeXamlXml(GetLang(description)) '" Margin="12,0,0,0" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/>'
            . '</Grid></DataTemplate></ComboBoxItem.ContentTemplate></ComboBoxItem>'
    }

    ; 普通字符串仍用于选择和回读；只在下拉项模板内显示灰色图标。
    static SearchMouseActionItemStyle(combo, variableCount := false) {
        template := '<DataTemplate><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/>'
            . '<StackPanel x:Name="ActionIcon" Grid.Column="1" Orientation="Horizontal" Visibility="Collapsed" Margin="12,0,0,0" VerticalAlignment="Center" Opacity="0.65">'
            . '<TextBlock x:Name="Glyph" Text="&#xE733;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" Foreground="{DynamicResource TextSub}" VerticalAlignment="Center"/>'
            . '<TextBlock x:Name="Badge" FontSize="8" Foreground="{DynamicResource TextSub}" Margin="3,0,0,0" VerticalAlignment="Center"/>'
            . '</StackPanel></Grid><DataTemplate.Triggers>'
            . '<DataTrigger Binding="{Binding IsEnabled, RelativeSource={RelativeSource AncestorType=ComboBoxItem}}" Value="True"><Setter TargetName="ActionIcon" Property="Visibility" Value="Visible"/></DataTrigger>'
        icons := variableCount ? [["E733", ""], ["E7C2", ""], ["E962", "L"], ["E962", "R"]]
            : [["E733", ""], ["E7C2", ""], ["E962", "L1"], ["E962", "L2"], ["E962", "R1"]]
        for index, label in CmdEnumSearchMouseActItems(variableCount) {
            template .= '<DataTrigger Binding="{Binding}" Value="' EscapeXamlXml(GetLang(label)) '">'
                . '<Setter TargetName="Glyph" Property="Text" Value="&#x' icons[index][1] ';"/>'
                . '<Setter TargetName="Badge" Property="Text" Value="' icons[index][2] '"/></DataTrigger>'
        }
        template .= '</DataTemplate.Triggers></DataTemplate>'
        combo.InjectResources('<Style x:Key="SearchMouseActionItem" TargetType="ComboBoxItem" BasedOn="{StaticResource {x:Type ComboBoxItem}}">'
            . '<Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="ContentTemplate"><Setter.Value>' template '</Setter.Value></Setter></Style>')
        combo.SetProp("ItemContainerStyle", "{DynamicResource SearchMouseActionItem}")
    }

    ; 推荐名称只用于占位提示，不写入 ComboBox.Text 或变量列表。
    static OutputVariablePlaceholder(parent, field, recommended, column) {
        hint := parent.Add("TextBlock").Grid_Column(column).Name(field "Placeholder")
            .Text(recommended).Margin("6,0,24,0")
            .VerticalAlignment("Center").FontSize(11).TextTrimming("CharacterEllipsis")
            .Foreground("{DynamicResource TextSub}").Opacity("0.65").IsHitTestVisible("False")
        style := hint.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" field "}").Value("")
            .Add("Setter").Property("Visibility").Value("Visible")
        return hint
    }

    static InitVariableComboIcons() {
        XAMLHost.ComboItemNormalizer := ObjBindMethod(this, "NormalizeComboItem")
        XAMLElement.ComboItemDecorator := ObjBindMethod(this, "DecorateComboItem")
    }

    ; 显示名与回读值分离，图标不会进入变量名或引用。
    static ComboItem(parent, value) {
        item := parent.Add("ComboBoxItem").Content(value)
        this.DecorateComboItem(item)
        return item
    }

    static DecorateComboItem(item) {
        if (!item._Props.Has("Content") || item._Props.Has("Tag") || item._Children.Length)
            return
        label := item._Props["Content"]
        value := item._Props.Has("TextSearch.Text") ? item._Props["TextSearch.Text"] : label
        if (SubStr(value, 1, 2) == "{}")
            value := SubStr(value, 3)
        reference := RegExMatch(value, "^\{[^{}\r\n]+\}$")
        comparisonIcon := GetCompareOperatorIcon(value)
        glyph := comparisonIcon != "" ? comparisonIcon : GetVariableDropdownIcon(value)
        if (!reference && glyph == "")
            return
        item.Tag("{}" value).TextSearch_Text("{}" value)
        if (comparisonIcon != "") {
            this.DecorateCompareItem(item, label, value, glyph)
            return
        }
        if (glyph == "") {
            item.Content(label)
            return
        }
        item._Props.Delete("Content")
        item.HorizontalContentAlignment("Stretch")
        content := item.Add("DockPanel").LastChildFill("True")
        icon := content.Add("Grid").DockPanel_Dock("Left").Margin("0,0,6,0").VerticalAlignment("Center").Opacity("0.65")
        icon.Add("TextBlock").Text(glyph).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource TextSub}")
        content.Add("TextBlock").Text(label).VerticalAlignment("Center")
    }

    ; 图标属于下拉项模板，收起后的比较框只显示文字，避免挤占比较符宽度。
    static DecorateCompareItem(item, label, value, glyph, negated := false) {
        semanticSymbol := InStr("|字符包含|包含|不包含|为空|不为空|", "|" GetLangKey(value) "|")
        item.Content(label).HorizontalContentAlignment("Stretch")
        template := item.Add("ComboBoxItem.Template").Add("ControlTemplate").TargetType("ComboBoxItem")
        grid := template.Add("Border").Name("CompareItemBg").Padding("6,4").CornerRadius(3)
            .Background("Transparent").Add("Grid").Cols("*", "Auto")
        grid.Add("ContentPresenter").VerticalAlignment("Center")
        icon := grid.Add("Grid").Grid_Column(1).Margin("12,0,0,0").VerticalAlignment("Center").Opacity("0.65")
        icon.Add("TextBlock").Text(glyph).FontFamily(semanticSymbol ? "Segoe UI Symbol" : "Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource TextSub}")
        if (GetLangKey(value) == "不等于" || negated)
            icon.Add("Line").X1(0).Y1(12).X2(12).Y2(0).Width(12).Height(12)
                .HorizontalAlignment("Center").VerticalAlignment("Center")
                .Stroke("{DynamicResource TextSub}").StrokeThickness(1)
        triggers := template.Add("ControlTemplate.Triggers")
        for property in ["IsHighlighted", "IsSelected"]
            triggers.Add("Trigger").Property(property).Value("True")
                .Add("Setter").TargetName("CompareItemBg").Property("Background").Value("{DynamicResource EditHoverBg}")
    }

    static ComboItemUpdate(name, value) {
        property := "AddItem"
        this.NormalizeComboItem(&property, &value)
        return {ControlName: name, PropertyName: property, Value: value}
    }

    static NormalizeComboItem(&property, &value) {
        if (property != "AddItem" || (!RegExMatch(value, "^\{([^{}\r\n]+)\}$") && GetVariableDropdownIcon(value) == "" && GetCompareOperatorIcon(value) == ""))
            return
        property := "AddXamlItem"
        value := this.ComboItemXml(value)
    }

    static ComboItemXml(value) {
        item := XAML_Generator("ComboBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation").Content(value)
        this.DecorateComboItem(item)
        return item.ToStringAndRelease()
    }

    ; 等待变量与控件值条件共用固定高度、居中添加按钮和稳定的滚动条列。
    static ConditionPanel(parent, panelName, scrollName, rowsName, addName) {
        vp := parent.Add("Border").Name(panelName).Visibility("Collapsed")
            .Margin("0,5,0,4").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1).CornerRadius(4)
        scroll := vp.Add("ScrollViewer").Name(scrollName)
            .Height(4 * 30).VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        template := scroll.Add("ScrollViewer.Template").Add("ControlTemplate").TargetType("ScrollViewer")
        viewport := template.Add("Grid")
        viewport.Cols("*", "Auto")
        viewport.Add("ScrollContentPresenter").Name("PART_ScrollContentPresenter")
        viewport.Add("ScrollBar").Name("PART_VerticalScrollBar").Grid_Column(1).Margin("0,2,2,2")
            .Style("{DynamicResource VerticalScrollBarStyle}").Visibility("Hidden")
            .Value("{TemplateBinding VerticalOffset}").Maximum("{TemplateBinding ScrollableHeight}")
            .ViewportSize("{TemplateBinding ViewportHeight}")
        ; 隐藏时仍保留滚动条列的宽度，避免条件行在溢出时改变宽度。
        template.Add("ControlTemplate.Triggers").Add("Trigger").Property("ComputedVerticalScrollBarVisibility").Value("Visible")
            .Add("Setter").TargetName("PART_VerticalScrollBar").Property("Visibility").Value("Visible")
        list := scroll.Add("StackPanel").Margin("6,0").VerticalAlignment("Top")
        list.Add("StackPanel").Name(rowsName)
        CmdEditorForm.IconButton(list, addName, 0xE710, "添加").HorizontalAlignment("Center").Margin("0,2")
        return vp
    }

    static OcrCombo(parent, name) {
        combo := this.Combo(parent, name)
        for label in [GetLang("跟随全局"), "RapidOCR", "RapidOCRLite", "Tesseract OCR", "Windows OCR"]
            combo.Add("ComboBoxItem").Content(label)
        return combo
    }

    static WindowBindingOptions {
        get {
            options := [
                ["运行时窗口", "{运行时鼠标句柄}"],
                ["宏目标窗口", "{宏设置窗口绑定}"],
                ["模块目标窗口", "{模块窗口绑定}"]]
            if (MySoftData.HasOwnProp("HandleVarMap")) {
                for name in MySoftData.HandleVarMap {
                    if (name != "")
                        options.Push([name, "{" name "}"])
                }
            }
            return options
        }
    }

    static WindowBindingCombo(parent, name) {
        ; 保留文本展示和候选选择，绑定值只由选窗编辑器或候选项写入。
        combo := this.Combo(parent, name, true).IsTextSearchEnabled("True")
        ; 经 Setter 解析依赖属性，避开部分引擎中直接属性的未知成员异常。
        style := combo.Add("ComboBox.Style").Add("Style").TargetType("ComboBox")
            .BasedOn("{StaticResource {x:Type ComboBox}}")
        style.Add("Setter").Property("IsReadOnly").Value("True")
        for option in this.WindowBindingOptions {
            item := combo.Add("ComboBoxItem").Content(GetLang(option[1])).TextSearch_Text("{}" option[2])
            this.DecorateComboItem(item)
        }
        return combo
    }

    static WindowBindingItemsXaml() {
        items := ""
        for option in this.WindowBindingOptions {
            item := XAML_Generator("ComboBoxItem").Content(GetLang(option[1])).TextSearch_Text("{}" option[2])
            this.DecorateComboItem(item)
            items .= item.ToStringAndRelease()
        }
        return items
    }

    static TextButton(parent, name, text, tip := "") {
        button := parent.Add("Button").Name(name).Content(GetLang(text)).Height(26).MinHeight(26)
            .Padding("8,0").Cursor("Hand").VerticalAlignment("Center")
        if (tip != "")
            button.ToolTip(GetLang(tip))
        button.InjectResources(XamlFluentButtonStyle())
        return button
    }

    static IconButton(parent, name, glyph, tip) {
        button := parent.Add("Button").Name(name).Content(Chr(glyph)).ToolTip(GetLang(tip))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(28).Height(26).MinHeight(26).Padding("0").Cursor("Hand").VerticalAlignment("Center")
        button.InjectResources(XamlFluentButtonStyle())
        return button
    }

    ; 删除/清空这类不可逆操作的图标按钮。
    ; 用错误色前景 + 带错误色相的悬停底色，和普通图标按钮区分开，
    ; 不必让用户先读 tooltip 才知道它会删东西。
    ; 这里不用 X.Use("DangerIconBtn")：模板注册在某个 XAML_Generator 根实例上，
    ; CmdEditorForm 拿到的是另一条生成链，取不到那个模板（Template not found）。
    ; 直接注入局部样式，只影响当前按钮，不依赖全局模板表。
    static DangerIconButton(parent, name, glyph, tip) {
        btn := parent.Add("Button").Name(name).Content(Chr(glyph)).ToolTip(GetLang(tip))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(28).Height(26).MinHeight(26).Padding("0").Cursor("Hand").VerticalAlignment("Center")
            .Foreground("{DynamicResource ErrorColor}")
        btn.InjectResources('<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="4" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource DangerHoverBg}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource DangerPressBg}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        return btn
    }

    ; 指令编辑器只共用页脚布局，不接管任何窗口生命周期或业务事件。
    ; 在序列化前执行，兼容建表后继续设置 Grid.Row、Margin 的编辑器。
    static LayoutCommandFooter(root) {
        footer := root._CommandFooter
        if (footer._Parent == root && footer._Props.Get("Tag", "") == "RmtCommandFooter")
            return
        owner := footer._Parent
        footerRow := Integer(footer._Props.Get("Grid.Row", 0))
        for index, child in owner._Children {
            if (child == footer) {
                owner._Children.RemoveAt(index)
                break
            }
        }
        ; 移出后清除原来的按钮占位行，内容区不保留空白固定高度。
        if (owner._Tag == "Grid" && owner != root) {
            rowIsEmpty := true
            for child in owner._Children {
                if (!InStr(child._Tag, ".") && Integer(child._Props.Get("Grid.Row", 0)) == footerRow)
                    rowIsEmpty := false
            }
            if (rowIsEmpty) {
                for child in owner._Children {
                    if (child._Tag == "Grid.RowDefinitions" && child._Children.Length > footerRow)
                        child._Children[footerRow + 1].Height(0).MinHeight(0)
                }
            }
        }
        rows := ""
        for child in root._Children {
            if (child._Tag == "Grid.RowDefinitions") {
                rows := child
                break
            }
        }
        if (!IsObject(rows))
            return
        if (owner != root) {
            footerRow := rows._Children.Length
            rows.Add("RowDefinition").Height("Auto")
        } else {
            rows._Children[footerRow + 1].Height("Auto")
        }
        ; 固定高度窗口由内容行吸收余量；自动高度窗口仍按内容测量。
        if (footerRow > 1)
            rows._Children[footerRow].Height("*")
        for key in ["Grid.Column", "Grid.ColumnSpan"] {
            if (footer._Props.Has(key))
                footer._Props.Delete(key)
        }
        footer.Grid_Row(footerRow).Tag("RmtCommandFooter").Margin("16,12,16,20")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom")
        footer._Parent := root
        root._Children.Push(footer)
    }

    static Footer(parent) {
        buttons := parent.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,8,0,0")
        AddCmdOkBtn(buttons)
        return buttons
    }
}

AddCmdOkBtn(parent, name := "BtnOk", extraMargin := "", content := "") {
    root := parent
    while (IsObject(root._Parent))
        root := root._Parent
    if (root.HasOwnProp("_IsCommandEditor") && root._IsCommandEditor) {
        root._CommandFooter := parent
        root._BeforeSerialize := ObjBindMethod(CmdEditorForm, "LayoutCommandFooter")
    }
    btn := parent.Add("Button").Name(name).Content(content != "" ? content : GetLang("确定")).Width(88).Height(32).MinHeight(32).Cursor("Hand")
        .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
        .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(13).FontWeight("Bold")
    if (extraMargin != "")
        btn.Margin(extraMargin)
    btn.InjectResources(FrontInfoGui._OkBtnHoverStyle())
    return btn
}

class ScreenAreaPreview {
    ; 两侧各 7 DIP 抵消边框和内边距，按钮内的标签与普通标签对齐。
    static ButtonWidth {
        get => CmdEditorForm.LabelWidth() + 14
    }

    static ButtonStyle(crispBorder := false) {
        ; 左移的距离抵消边框与内边距，让内容与同列普通标签对齐。
        return '<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Width" Value="' this.ButtonWidth '"/><Setter Property="HorizontalAlignment" Value="Left"/><Setter Property="Margin" Value="-7,0,-7,0"/><Setter Property="Padding" Value="6,0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Grid><Border x:Name="surface" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3"'
            . (crispBorder ? ' SnapsToDevicePixels="True" UseLayoutRounding="True" RenderOptions.EdgeMode="Aliased"' : ' SnapsToDevicePixels="True" UseLayoutRounding="True"') '/>'
            . '<Grid Margin="1"><Border x:Name="hoverTint" Background="{DynamicResource Accent}" Opacity="0.16" CornerRadius="2" Visibility="Collapsed" IsHitTestVisible="False"/>'
            . '<ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Grid>'
            . '</Grid>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="surface" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>'
            . '<Trigger Property="Tag" Value="1"><Setter TargetName="surface" Property="Background" Value="{DynamicResource EditHoverBg}"/><Setter TargetName="surface" Property="BorderBrush" Value="{DynamicResource EditHoverStroke}"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="1"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="hoverTint" Property="Visibility" Value="Visible"/></MultiTrigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    ; 顺序与 _Draw 中的上、下、左、右、左上、右上、左下、右下相同。
    static Grips := [[0, -1, 32645], [0, 1, 32645], [-1, 0, 32644], [1, 0, 32644],
        [-1, -1, 32642], [1, -1, 32643], [-1, 1, 32643], [1, 1, 32642]]

    __New(minSize := 1) {
        this.MinSize := minSize
        this.color := "Red"
        this.Windows := []
        this.GripByHwnd := Map()
        this.Rect := []
        this.Drag := ""
        this.Apply := ""
        this.TargetHwnd := 0
        this.MouseDown := ""
        this.SetCursor := ""
        this.TopmostTimer := ""
    }

    Show(x, y, w, h, apply, targetHwnd := 0, context := "") {
        wasCritical := A_IsCritical
        Critical("On")
        try {
            rect := [Round(x), Round(y), Max(Round(x) + 1, Round(x + w)), Max(Round(y) + 1, Round(y + h))]
            if (this.IsDragging()) {
                if (targetHwnd == this.TargetHwnd && context == this.Context && this._SameRect(rect, this.Drag.StartRect))
                    return
                this._StopDrag()
            }
            this.Apply := apply
            this.TargetHwnd := targetHwnd
            this.Context := context
            this._Draw(rect)
            if (!IsObject(this.TopmostTimer)) {
                this.TopmostTimer := this._RaiseWindows.Bind(this)
                SetTimer(this.TopmostTimer, 100)
            }
        } finally {
            Critical(wasCritical)
        }
    }

    Hide() {
        ; 创建边框时 Gui.Show 可以派发新事件，显隐过程不能相互打断。
        wasCritical := A_IsCritical
        Critical("On")
        try {
            this._StopDrag()
            if (IsObject(this.TopmostTimer))
                SetTimer(this.TopmostTimer, 0)
            this.TopmostTimer := ""
            if (IsObject(this.MouseDown))
                OnMessage(0x0201, this.MouseDown, 0) ; WM_LBUTTONDOWN
            if (IsObject(this.SetCursor))
                OnMessage(0x0020, this.SetCursor, 0) ; WM_SETCURSOR
            this.MouseDown := "", this.SetCursor := ""
            for g in this.Windows
                g.Destroy()
            this.Windows := []
            this.GripByHwnd.Clear()
            this.Rect := []
            this.Apply := ""
            this.TargetHwnd := 0
        } finally {
            Critical(wasCritical)
        }
    }

    IsDragging() {
        return IsObject(this.Drag)
    }

    FindTargetWindow(info, variTip := true) {
        matches := GetHwndList(info, variTip)
        if (!matches.Length)
            return 0
        hwnd := matches[1]
        ; 跟随鼠标所在窗口时，悬停在预览边框上仍使用原窗口。
        return this.GripByHwnd.Has(hwnd) ? this.TargetHwnd : hwnd
    }

    _SameRect(a, b) {
        return b.Length && a[1] == b[1] && a[2] == b[2] && a[3] == b[3] && a[4] == b[4]
    }

    _Draw(rect) {
        if (this._SameRect(rect, this.Rect)) {
            this._RaiseWindows()
            return
        }
        this.Rect := rect
        left := rect[1], top := rect[2], right := rect[3], bottom := rect[4]
        width := right - left, height := bottom - top
        gripW := Max(2, Min(10, (width - 1) // 2)), gripH := Max(2, Min(10, (height - 1) // 2))
        ; 极小范围的角向外延伸，仍给每条边留下可拖动的区域。
        cornerLeft := Min(left, right - 2 * gripW - 1), cornerTop := Min(top, bottom - 2 * gripH - 1)
        cornerRight := right - gripW, cornerBottom := bottom - gripH
        midLeft := cornerLeft + gripW, midTop := cornerTop + gripH
        midW := cornerRight - midLeft, midH := cornerBottom - midTop
        edgeW := Min(gripW, 5), edgeH := Min(gripH, 5)
        parts := [[midLeft, cornerTop, midW, edgeH], [midLeft, bottom - edgeH, midW, edgeH],
            [cornerLeft, midTop, edgeW, midH], [right - edgeW, midTop, edgeW, midH],
            [cornerLeft, cornerTop, gripW, gripH], [cornerRight, cornerTop, gripW, gripH],
            [cornerLeft, cornerBottom, gripW, gripH], [cornerRight, cornerBottom, gripW, gripH]]
        for i, part in parts {
            if (i <= this.Windows.Length) {
                this.Windows[i].Move(part*)
                continue
            }
            g := Gui("+ToolWindow -Caption +AlwaysOnTop +E0x08000000 -DPIScale")
            g.BackColor := this.color
            this.Windows.Push(g)
            this.GripByHwnd[g.Hwnd] := ScreenAreaPreview.Grips[i]
            g.Show("NA x" part[1] " y" part[2] " w" part[3] " h" part[4])
        }
        this._RaiseWindows()
        if (this.MouseDown == "") {
            this.MouseDown := this._OnMouseDown.Bind(this)
            this.SetCursor := this._OnSetCursor.Bind(this)
            OnMessage(0x0201, this.MouseDown)
            OnMessage(0x0020, this.SetCursor)
        }
    }

    ; 任务栏等置顶窗口可能后来盖住边框，显示期间维持层级但不激活窗口。
    _RaiseWindows() {
        wasCritical := A_IsCritical
        Critical("On")
        try {
            for g in this.Windows
                DllCall("SetWindowPos", "ptr", g.Hwnd, "ptr", -1, "int", 0, "int", 0,
                    "int", 0, "int", 0, "uint", 0x13) ; HWND_TOPMOST；不移动、不缩放、不激活
        } finally {
            Critical(wasCritical)
        }
    }

    _OnSetCursor(wParam, lParam, msg, hwnd) {
        if (!this.GripByHwnd.Has(hwnd))
            return
        cursor := DllCall("LoadCursor", "ptr", 0, "ptr", this.GripByHwnd[hwnd][3], "ptr")
        DllCall("SetCursor", "ptr", cursor)
        return 1
    }

    _OnMouseDown(wParam, lParam, msg, hwnd) {
        if (!this.GripByHwnd.Has(hwnd) || this.IsDragging())
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos(&x, &y)
        this.Drag := {StartRect: this.Rect, X: x, Y: y, Grip: this.GripByHwnd[hwnd], Timer: this._DragTick.Bind(this)}
        SetTimer(this.Drag.Timer, 15)
        return 0
    }

    _DragRect(drag, x, y) {
        dx := x - drag.X, dy := y - drag.Y
        rect := drag.StartRect.Clone()
        minWidth := Min(this.MinSize, rect[3] - rect[1]), minHeight := Min(this.MinSize, rect[4] - rect[2])
        if (drag.Grip[1] < 0)
            rect[1] := Min(rect[1] + dx, rect[3] - minWidth)
        else if (drag.Grip[1] > 0)
            rect[3] := Max(rect[3] + dx, rect[1] + minWidth)
        if (drag.Grip[2] < 0)
            rect[2] := Min(rect[2] + dy, rect[4] - minHeight)
        else if (drag.Grip[2] > 0)
            rect[4] := Max(rect[4] + dy, rect[2] + minHeight)
        return rect
    }

    _DragTick() {
        Critical()
        if (!this.IsDragging())
            return
        drag := this.Drag
        CoordMode("Mouse", "Screen")
        MouseGetPos(&x, &y)
        rect := this._DragRect(drag, x, y)
        this._Draw(rect)
        if (GetKeyState("LButton", "P"))
            return
        this._StopDrag()
        if (this._SameRect(rect, drag.StartRect))
            return

        apply := this.Apply
        hwnd := this.TargetHwnd
        if (hwnd) {
            if (!WinExist("ahk_id " hwnd)) {
                this.Hide()
                return
            }
            start := ScreenPointToWindowClient(rect[1], rect[2], hwnd), end := ScreenPointToWindowClient(rect[3], rect[4], hwnd)
            rect := [start[1], start[2], end[1], end[2]]
        }
        Critical("Off")
        apply.Call(rect*)
    }

    _StopDrag() {
        if (this.IsDragging()) {
            SetTimer(this.Drag.Timer, 0)
            this.Drag := ""
        }
    }
}

; 快捷键键帽（F1 等）
AddHotkeyBadge(parent, hotkey, tip := "") {
    cap := parent.Add("Border").CornerRadius("3").BorderThickness("1.25").Padding("8,0")
        .Height(28).MinHeight(28)
        .BorderBrush("{DynamicResource ControlBorder}").Background("{DynamicResource ControlBg}")
        .VerticalAlignment("Center").SnapsToDevicePixels("True").UseLayoutRounding("True")
    if (tip != "")
        cap.ToolTip(tip)
    disp := FormatHotkeyDisplay(hotkey)
    if (disp == "")
        disp := hotkey
    disp := StrReplace(disp, "+", " + ")
    cap.Add("TextBlock").Text(disp).FontSize(11).FontWeight("SemiBold")
        .VerticalAlignment("Center").HorizontalAlignment("Center").Foreground("{DynamicResource TextMain}")
    return cap
}

; 侧栏「RMT文档」/指令编辑器「手册」：按运行模式打开帮助页并定位章节
; pageHash 形如 "#指令手册/2-按键"，留空则打开文档首页
; 不能直接 Run(file:///...#hash)：Windows ShellExecute 会丢掉 fragment，浏览器只打开首页
OnOpenRmtDoc(pageHash := "") {
    p := GetHelpDocPath()
    if (!FileExist(p)) {
        RmtDialog.Info(GetLang("未找到帮助文档，请通过文件校验补齐。"), GetLang("提示"))
        return
    }
    hash := Trim(pageHash)
    if (hash != "" && SubStr(hash, 1, 1) != "#")
        hash := "#" hash
    route := Trim(hash, " `t#")
    uri := RmtPaths.FileUri(p)
    target := uri
    if (route != "") {
        enc := RmtPaths.Encode(route)
        target := uri "?r=" enc "#" enc
    }
    exe := FindChromiumBrowser()
    if (exe != "") {
        try {
            Run('"' exe '" "' target '"')
            return
        }
    }
    jump := RmtPaths.Cache("RmtDocJump.html")
    js := StrReplace(StrReplace(target, "\", "\\"), "'", "\'")
    html := "<!DOCTYPE html><html><head><meta charset='utf-8'></head><body><script>location.replace('" js "');</script></body></html>"
    try FileDelete(jump)
    FileAppend(html, jump, "UTF-8")
    Run(jump)
}

; 打开帮助文档；文件不存在时给出提示而不是抛 Run 错误
; pageHash 形如 "#/docs/commands/key"，留空则打开首页
; 三层降级：内嵌 WebView2 窗（Win10/11，自绘标题栏）→ Chromium --app 小窗 → 系统默认浏览器
OnOpenHelpDoc(pageHash := "") {
    p := GetHelpDocPath()
    if (!FileExist(p)) {
        RmtDialog.Info(GetLang("未找到帮助文档，请通过文件校验补齐。"), GetLang("提示"))
        return
    }
    if (HasWebView2Runtime() && HelpDocWin.Open(pageHash))
        return
    if (OpenHelpInAppWindow(pageHash))
        return
    Run(p)   ; 没有可用的 Chromium 浏览器 → 交系统默认浏览器
}

; 探测系统是否装有 WebView2 运行时（Win10 1803+ 一般自带；Win7 没有）
HasWebView2Runtime() {
    key := "SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
    previous := A_RegView
    try {
        for view in (A_Is64bitOS ? [32, 64] : [32]) {
            SetRegView(view)
            for root in ["HKLM", "HKCU"] {
                try {
                    pv := Trim(RegRead(root "\" key, "pv"))
                    if (pv != "" && pv != "0.0.0.0")
                        return true
                }
            }
        }
    } finally SetRegView(previous)
    return false
}

; 用 Chromium 浏览器的 --app 模式打开帮助文档（无地址栏的独立小窗）
; pageHash 形如 "#/docs/commands/key"，留空则打开首页
; winW / winH：窗口宽高。winW 默认 560（窄栏，触发站点移动端布局）；winH 传 0 表示与主窗口等高
; 返回 true = 已用 app 模式打开；false = 没找到浏览器或启动失败
OpenHelpInAppWindow(pageHash := "", winW := 560, winH := 0) {
    docPath := GetHelpDocPath()
    if (!FileExist(docPath))
        return false
    exe := FindChromiumBrowser()
    if (exe = "")
        return false

    ; 独立 user-data-dir：不与用户已开的浏览器共进程，
    ; 既不会被「恢复上次会话」/插件干扰，用户关浏览器时也不会连带关掉帮助窗
    profileDir := RmtPaths.Cache("RMT_HelpBrowser")
    if (!DirExist(profileDir))
        DirCreate(profileDir)

    ; 位置与尺寸：贴当前前台窗口（点「帮助」时就是 RMT 主窗口）右侧并等高，
    ; 右边放不下就贴左侧；完全取不到主窗口就贴主屏右侧
    mx := 0
    my := 0
    mw := 0
    mh := 0
    try WinGetPos(&mx, &my, &mw, &mh, "A")
    w := winW
    if (winW > A_ScreenWidth)
        w := A_ScreenWidth - 40
    if (mw < 200 || mh < 200) {
        x := A_ScreenWidth - w - 12
        y := 60
        h := (winH > 0) ? winH : Round(A_ScreenHeight * 0.85)
    } else {
        x := mx + mw
        y := my
        h := (winH > 0) ? winH : mh
        if (x + w > A_ScreenWidth)
            x := (mx - w >= 0) ? mx - w : A_ScreenWidth - w
    }

    cmd := '"' exe '"'
        . ' --app="' RmtPaths.FileUri(docPath) pageHash '"'
        . ' --user-data-dir="' profileDir '"'
        . ' --no-first-run --no-default-browser-check'
        . ' --window-size=' w ',' h
        . ' --window-position=' x ',' y
    try
        Run(cmd)
    catch
        return false
    return true
}

; 探测可用的 Chromium 浏览器 exe 路径，找不到返回 ""
FindChromiumBrowser() {
    for name in ["chrome.exe", "msedge.exe"]
        for path in BrowserUtil.AppPaths(name)
            if (path != "" && FileExist(path))
                return path
    ; 2) 常见安装路径兜底
    pf  := RmtPaths.ProgramFilesX64 != "" ? RmtPaths.ProgramFilesX64 : RmtPaths.ProgramFiles
    pfx := RmtPaths.ProgramFilesX86
    lad := RmtPaths.LocalAppData
    for p in [RmtPaths.Join(lad, "Google\Chrome\Application\chrome.exe")
            , RmtPaths.Join(pf, "Google\Chrome\Application\chrome.exe")
            , RmtPaths.Join(pfx, "Google\Chrome\Application\chrome.exe")
            , RmtPaths.Join(pfx, "Microsoft\Edge\Application\msedge.exe")
            , RmtPaths.Join(pf, "Microsoft\Edge\Application\msedge.exe")
            , RmtPaths.Join(lad, "Microsoft\Edge\Application\msedge.exe")]
        if (FileExist(p))
            return p
    return ""
}

; ---------------- 错误统一展示（宏内业务错误） ----------------
; 这是同名两套实现里的「主进程版」：写系统日志 + 按级别提示（warn 托盘气泡 / error 错误弹窗）。
; Worker 版在 Thread\WorkUtil.ahk，只做一条 IPC 上报。两边由包含链决定，函数里没有角色分支。
; 返回 true 表示已处理（调用方无需再弹窗）。
RMTErrorShow(msg, level := RMT_LV_ERROR, source := "", commandContext := "") {
    direct := DirectCommandScope()
    if (IsObject(direct)) {
        direct.messages.Push(Map("message", msg, "level", level, "source", source))
        return true
    }
    if (source == "")
        source := "Master"

    ; 落盘 + 告警分发都在日志入口里做（RMTLogNotifyUser），这里不再重复一份，
    ; 否则同一条错误会弹两次气泡、弹两次错误弹窗。
    RMTLogSys(level, source, msg)
    return true
}

; 日志里的进程标记（同名两套实现之一）。身份由入口文件决定，这里不需要判断。
ProcessTag() {
    return "Master"
}

; ---------------- 主界面按钮回调（仅主进程） ----------------
; 这些回调都要碰界面（读 MyMainWin、写工具文本），只在这个进程里存在。

OnToolTextFilterSelectImage(*) {
    ReadToolImageText()
}

ToolOcrImagePatterns() => "*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp;*.tif;*.tiff"

IsToolOcrImage(path) {
    SplitPath(path, , , &ext)
    for pattern in StrSplit(ToolOcrImagePatterns(), ";")
        if (pattern = "*." ext)
            return true
    return false
}

ReadToolImageText(translate := false) {
    if (translate)
        ToolTranslationWorker.WarmUp()
    filter := GetLang("图片") " (" ToolOcrImagePatterns() ")"
    path := FileSelect(3, , GetLang("选择图片"), filter)
    if (path == "")
        return
    ; 文件名输入框允许绕过对话框筛选，读取前再核对扩展名。
    if (!IsToolOcrImage(path)) {
        RmtDialog.Info(GetLang("请先选择图片") "`n" filter, GetLang("选择图片"))
        return
    }
    try ToolOcrPreview.ShowImage(path, translate)
    catch as err
        RmtDialog.Info(err.Message, translate ? GetLang("图片翻译") : GetLang("图片取字"))
}

ToolTranslationErrorMessage(error) {
    prefix := TranslateCommand.FriendlyErrorPrefix
    return InStr(error.Message, prefix) == 1 ? SubStr(error.Message, StrLen(prefix) + 1) : error.Message
}

ToolShowTranslationError(error, owner := 0) {
    message := error.Message
    if (SubStr(message, 1, StrLen(TranslateCommand.MissingModelPrefix)) == TranslateCommand.MissingModelPrefix) {
        TranslateGui._PromptModelDownload(SubStr(message, StrLen(TranslateCommand.MissingModelPrefix) + 1))
        return
    }
    RmtDialog.Info(ToolTranslationErrorMessage(error), GetLang("翻译"), owner)
}

OnBootStartChanged(ctrl, *) {
    global MyMainWin
    MainSoftData.IsBootStart := MyMainWin.ui.Query("ChkBootStart") == "True"
    ok := ApplyBootStartRegistry(MainSoftData.IsBootStart)
    CfgWrite(MainSoftData.IsBootStart ? 1 : 0, SettingFile, SettingSection, "IsBootStart")
    if (!ok) {
        ; 注册表未能与选项对齐时回滚勾选，避免界面已关、实际仍自启
        MainSoftData.IsBootStart := !MainSoftData.IsBootStart
        try MyMainWin.ui.Update("ChkBootStart", "IsChecked", MainSoftData.IsBootStart ? "True" : "False")
        CfgWrite(MainSoftData.IsBootStart ? 1 : 0, SettingFile, SettingSection, "IsBootStart")
        RmtDialog.Info(GetLang("开机自启设置失败，请检查是否被安全软件拦截，或勿通过兼容性强制管理员运行。"), GetLang("提示"), 48)
    }
    try MyMainWin._RefreshAllSettingModules()
}

OnAdminStartChanged(ctrl, *) {
    global MyMainWin
    MainSoftData.IsAdminStart := MyMainWin.ui.Query("ChkAdminStart") == "True"
    CfgWrite(MainSoftData.IsAdminStart ? 1 : 0, SettingFile, SettingSection, "IsAdminStart")
    if (MainSoftData.IsBootStart)
        ApplyBootStartRegistry(true)
    try MyMainWin._RefreshAllSettingModules()
}

; 下拉数据整批送到 WPF，检索、分组与折叠不改变 ComboBox 的原始索引。
class RmtSearchCombo {
    static Field(value) => RegExReplace(String(value), "[`r`n`t]+", " ")

    ; 选项提供 Label，可选 Number、GroupID、Group、Detail。相邻同组项共享标题。
    static Payload(items, selected := -1, hint := "") {
        text := selected "`t" this.Field(hint != "" ? hint : GetLang("搜索")) "`t" GetLang("清空") "`t" GetLang("没有匹配项")
        for item in items {
            text .= "`n" this.Field(item.Label)
            for field in ["Number", "GroupID", "Group", "Detail"]
                text .= "`t" (item.HasOwnProp(field) ? this.Field(item.%field%) : "")
        }
        return XAMLHost.Base64Encode(text)
    }
}

; 表单显示原语；不承接任何编辑器生命周期或业务字段。
class RmtFormLabel extends XAMLElement {
    static _PreviewIcons := Map()

    _CollectXaml(parts, indent) {
        shell := XAMLElement("Grid").Tag("RmtFormLabel")
        shell.Cols("Auto", "*")
        text := shell.Add("TextBlock")
        text._Props := this._Props.Clone()
        text._RawProps := this._RawProps.Clone()
        text._Children := this._Children
        text._TextContent := this._TextContent
        ; 标签的布局仍占原来单元格；内部名字仍指向文字，兼容运行时更新。
        for key in ["Margin", "Width", "MinWidth", "MaxWidth", "Height", "MinHeight", "MaxHeight", "HorizontalAlignment", "VerticalAlignment", "Grid.Row", "Grid.Column", "Grid.RowSpan", "Grid.ColumnSpan", "DockPanel.Dock"] {
            if (text._Props.Has(key)) {
                shell._Props[key] := text._Props[key]
                text._Props.Delete(key)
            }
        }
        text.Grid_Column(1).VerticalAlignment("Center").Margin("0,0," CmdEditorForm.InputGap ",0")
        fontSize := this._Props.Get("FontSize", CmdEditorForm.FontSize())
        iconSize := XAMLHost.ScaleFontSizeRelative(fontSize) + 3
        ; 独占一行的标题可显式使用 Auto，普通表单仍保留五字文字列。
        fit := this._Props.Get("Width", "") == "Auto"
        shell.Width(fit ? "Auto" : CmdEditorForm.LabelWidth(fontSize))
        text.Width(fit ? "Auto" : CmdEditorForm.LabelTextWidth(fontSize)).HorizontalAlignment("Left")
        icon := shell.Add("Grid").Width(iconSize).Height(iconSize)
            .Margin("0,0," CmdEditorForm.IconGap ",0").VerticalAlignment("Center")
            .HorizontalAlignment("Left").IsHitTestVisible("False")
        for key in ["Foreground", "Opacity", "Visibility"] {
            if (this._Props.Has(key))
                icon._Props[key == "Foreground" ? "TextElement.Foreground" : key] := this._Props[key]
        }
        name := this._Props.Get("Name", this._Props.Get("x:Name", ""))
        if (name != "") {
            for key in ["Foreground", "Opacity", "Visibility"]
                icon.SetMarkup(key == "Foreground" ? "TextElement.Foreground" : key, "{Binding " key ", ElementName=" name "}")
        }
        ; 每个候选图标共用同一图标格，标签文字变化时切换可见项。
        initial := this._Glyph(), glyphs := Map(initial, true), captions := Map()
        if (name != "") {
            for label in this._IconVariants(name) {
                glyph := RmtFormLabel.GlyphFor(label)
                values := [GetLang(label), GetLang(label "："), GetLang(label ":"), GetLang(label) "：", GetLang(label) ":"]
                if (SubStr(label, -2) == "变量") {
                    field := SubStr(label, 1, StrLen(label) - 2)
                    values.Push(GetLang(field) GetLang("变量"))
                }
                for value in values {
                    for caption in [value, RTrim(value, " ：:")] {
                        captions[caption] := glyph
                        glyphs[glyph] := true
                    }
                }
            }
        }
        for glyph in glyphs {
            element := RmtFormLabel._AddGlyph(icon, glyph, iconSize)
            if (!captions.Count)
                continue
            style := element.Add(element._Tag ".Style").Add("Style").TargetType(element._Tag)
            style.Add("Setter").Property("Visibility").Value(glyph == initial ? "Visible" : "Collapsed")
            triggers := style.Add("Style.Triggers")
            for caption, selected in captions {
                triggers.Add("DataTrigger").SetMarkup("Binding", "{Binding Text, ElementName=" name "}")
                    .Value(caption).Add("Setter").Property("Visibility").Value(selected == glyph ? "Visible" : "Collapsed")
            }
        }
        try shell._CollectXaml(parts, indent)
        finally {
            ; 文字节点借用原标签的子项，释放临时布局前先断开，保留原树可重复序列化。
            text._Children := []
            shell.ReleaseTree()
        }
    }

    _Glyph() {
        return RmtFormLabel.GlyphFor(this._LabelKey)
    }

    ; 选择链共用矢量图标，内部编号只作语义标记，不依赖字体私用区字形。
    static _ChainGlyph(label) {
        if (label == "鼠标对象" || label == "OCR类别")
            return 0 ; 鼠标与 OCR 使用业务图标，不套通用选择链图标。
        static levels := Map("类别", 0xE001, "类型", 0xE002, "对象", 0xE003,
            "操作", 0xE004, "方式", 0xE005, "模式", 0xE006, "参数", 0xE007)
        if (RegExMatch(label, "(类别|类型|对象|操作|方式|模式|参数)$", &match))
            return levels[match[1]]
        if (label == "动作" || label == "行为")
            return levels["操作"]
        return 0
    }

    static _VectorSpec(glyph) {
        ; 方式：Microsoft Fluent UI System Icons 的 Flow Dot / 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Flow%20Dot/SVG/ic_fluent_flow_dot_24_regular.svg
        ; 备注：Microsoft Fluent UI System Icons 的 Tag / 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Tag/SVG/ic_fluent_tag_24_regular.svg
        ; 坐标：Microsoft Fluent UI System Icons 的 Location / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Location/SVG/ic_fluent_location_24_regular.svg
        ; 窗口绑定：Microsoft Fluent UI System Icons 的 Window / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Window/SVG/ic_fluent_window_24_regular.svg
        ; 坐标基准：Microsoft Fluent UI System Icons 的 Cube / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Cube/SVG/ic_fluent_cube_24_regular.svg
        ; 原始 SVG 使用填充轮廓；其余图标保留 2 DIP 圆头线条。
        ; OCR：Microsoft Fluent UI System Icons / Scan Text / 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Scan%20Text/SVG/ic_fluent_scan_text_24_regular.svg
        ; Microsoft Fluent UI System Icons / Text T / 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Text%20T/SVG/ic_fluent_text_t_24_regular.svg
        ; RepeatAll 使用固定轮廓，避免字体行高与光学校正放大后裁切箭头。
        ; 笔刷大小：Microsoft Fluent UI System Icons / Ink Stroke / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Ink%20Stroke/SVG/ic_fluent_ink_stroke_24_regular.svg
        ; 输入变量：Microsoft Fluent UI System Icons / Braces Variable / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Braces%20Variable/SVG/ic_fluent_braces_variable_24_regular.svg
        ; 来源：Microsoft Fluent UI System Icons / Text Bullet List Square / 24 Regular（MIT）。
        ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Text%20Bullet%20List%20Square/SVG/ic_fluent_text_bullet_list_square_24_regular.svg
        ; 以下数组字段采用 Microsoft Fluent UI System Icons 24 Regular（MIT），图名见 _BuildGlyphMap。
        ; 文件表单使用 Microsoft Fluent UI System Icons 24 Regular，许可见 Docs/Licenses/Fluent-System-Icons.txt。
        static paths := Map(
            ; Microsoft Fluent UI System Icons 24 Regular（MIT），见 Docs/Licenses/Fluent-System-Icons.txt。
            0xE025, "F1M14.496,2.016C15.296,2.016 16.008,2.28 16.632,2.808 17.256,3.336 17.616,4 17.712,4.8 18.448,4.896 19.096,5.192 19.656,5.688 20.216,6.184 20.608,6.784 20.832,7.488 21.056,8.192 21.072,8.896 20.88,9.6 20.688,10.304 20.32,10.912 19.776,11.424 20.48,11.776 21.024,12.272 21.408,12.912 21.792,13.552 21.984,14.24 21.984,14.976L21.984,15.264C21.984,16.224 21.672,17.08 21.048,17.832 20.424,18.584 19.616,19.04 18.624,19.2 18.4,20 17.952,20.664 17.28,21.192 16.608,21.72 15.856,21.984 15.024,21.984 14.416,21.984 13.848,21.856 13.32,21.6 12.792,21.344 12.352,20.976 12,20.496 11.648,20.976 11.208,21.344 10.68,21.6 10.152,21.856 9.584,21.984 8.976,21.984 8.144,21.984 7.392,21.72 6.72,21.192 6.048,20.664 5.6,20 5.376,19.2 4.384,19.04 3.576,18.584 2.952,17.832 2.328,17.08 2.016,16.224 2.016,15.264L2.016,14.976C2.016,14.24 2.208,13.552 2.592,12.912 2.976,12.272 3.52,11.776 4.224,11.424 3.68,10.912 3.312,10.304 3.12,9.6 2.928,8.896 2.944,8.192 3.168,7.488 3.392,6.784 3.784,6.184 4.344,5.688 4.904,5.192 5.552,4.896 6.288,4.8 6.384,4.16 6.64,3.6 7.056,3.12 7.472,2.64 7.992,2.312 8.616,2.136 9.24,1.96 9.856,1.968 10.464,2.16 11.072,2.352 11.584,2.688 12,3.168 12.32,2.784 12.696,2.496 13.128,2.304 13.56,2.112 14.016,2.016 14.496,2.016z M9.504,3.504C9.024,3.504 8.608,3.672 8.256,4.008 7.904,4.344 7.728,4.752 7.728,5.232L7.728,5.52C7.728,5.712 7.656,5.88 7.512,6.024 7.368,6.168 7.2,6.24 7.008,6.24L6.864,6.24C6.448,6.24 6.056,6.344 5.688,6.552 5.32,6.76 5.032,7.048 4.824,7.416 4.616,7.784 4.512,8.184 4.512,8.616 4.512,9.048 4.616,9.448 4.824,9.816 5.032,10.184 5.32,10.472 5.688,10.68 6.056,10.888 6.448,10.992 6.864,10.992L7.008,10.992C7.584,10.992 8.088,11.184 8.52,11.568 8.952,11.952 9.184,12.432 9.216,13.008L9.264,13.632C9.712,13.824 10.048,14.128 10.272,14.544 10.496,14.96 10.56,15.408 10.464,15.888 10.368,16.368 10.136,16.76 9.768,17.064 9.4,17.368 8.976,17.52 8.496,17.52 8.016,17.52 7.592,17.368 7.224,17.064 6.856,16.76 6.624,16.368 6.528,15.888 6.432,15.408 6.504,14.96 6.744,14.544 6.984,14.128 7.312,13.824 7.728,13.632L7.728,13.152C7.728,12.96 7.656,12.8 7.512,12.672 7.368,12.544 7.2,12.48 7.008,12.48L6,12.48C5.296,12.48 4.704,12.728 4.224,13.224 3.744,13.72 3.504,14.304 3.504,14.976L3.504,15.264C3.504,15.936 3.744,16.52 4.224,17.016 4.704,17.512 5.296,17.76 6,17.76 6.16,17.76 6.312,17.808 6.456,17.904 6.6,18 6.688,18.128 6.72,18.288L6.768,18.432C6.8,19.008 7.032,19.496 7.464,19.896 7.896,20.296 8.416,20.496 9.024,20.496 9.632,20.496 10.152,20.28 10.584,19.848 11.016,19.416 11.232,18.88 11.232,18.24L11.232,9.264 10.368,9.264C10.176,9.712 9.872,10.048 9.456,10.272 9.04,10.496 8.592,10.56 8.112,10.464 7.632,10.368 7.24,10.136 6.936,9.768 6.632,9.4 6.48,8.976 6.48,8.496 6.48,8.016 6.632,7.592 6.936,7.224 7.24,6.856 7.632,6.624 8.112,6.528 8.592,6.432 9.04,6.504 9.456,6.744 9.872,6.984 10.176,7.312 10.368,7.728L11.232,7.728 11.232,5.232C11.232,4.752 11.064,4.344 10.728,4.008 10.392,3.672 9.984,3.504 9.504,3.504z M17.712,12.48C17.488,12.896,17.168,13.184,16.752,13.344L16.752,14.256C16.752,14.864 16.528,15.392 16.08,15.84 15.632,16.288 15.104,16.512 14.496,16.512L12.768,16.512 12.768,18.24C12.768,18.88 12.984,19.416 13.416,19.848 13.848,20.28 14.368,20.496 14.976,20.496 15.584,20.496 16.104,20.296 16.536,19.896 16.968,19.496 17.2,19.008 17.232,18.432L17.28,18.288C17.312,18.128 17.4,18 17.544,17.904 17.688,17.808 17.84,17.76 18,17.76 18.704,17.76 19.296,17.512 19.776,17.016 20.256,16.52 20.496,15.936 20.496,15.264L20.496,14.976C20.496,14.304 20.256,13.72 19.776,13.224 19.296,12.728 18.704,12.48 18,12.48z M8.496,14.976C8.304,14.976 8.16,15.064 8.064,15.24 7.968,15.416 7.968,15.584 8.064,15.744 8.16,15.904 8.288,15.984 8.448,15.984 8.608,15.984 8.736,15.936 8.832,15.84 8.928,15.744 8.976,15.632 8.976,15.504 8.976,15.376 8.928,15.264 8.832,15.168 8.736,15.072 8.624,15.024 8.496,15.024z M14.496,3.504C14.016,3.504 13.608,3.672 13.272,4.008 12.936,4.344 12.768,4.752 12.768,5.232L12.768,14.976 14.496,14.976C14.72,14.976 14.904,14.904 15.048,14.76 15.192,14.616 15.264,14.448 15.264,14.256L15.264,13.344C14.816,13.184 14.48,12.904 14.256,12.504 14.032,12.104 13.952,11.672 14.016,11.208 14.08,10.744 14.28,10.352 14.616,10.032 14.952,9.712 15.352,9.536 15.816,9.504 16.28,9.472 16.704,9.584 17.088,9.84 17.472,10.096 17.744,10.432 17.904,10.848 18.448,10.688 18.872,10.352 19.176,9.84 19.48,9.328 19.584,8.792 19.488,8.232 19.392,7.672 19.12,7.2 18.672,6.816 18.224,6.432 17.712,6.24 17.136,6.24L16.992,6.24C16.8,6.24 16.632,6.168 16.488,6.024 16.344,5.88 16.272,5.712 16.272,5.52L16.272,5.232C16.272,4.752 16.096,4.344 15.744,4.008 15.392,3.672 14.976,3.504 14.496,3.504z M15.984,10.992C15.856,10.992 15.744,11.04 15.648,11.136 15.552,11.232 15.504,11.352 15.504,11.496 15.504,11.64 15.552,11.76 15.648,11.856 15.744,11.952 15.864,12 16.008,12 16.152,12 16.272,11.952 16.368,11.856 16.464,11.76 16.512,11.64 16.512,11.496 16.512,11.352 16.464,11.232 16.368,11.136 16.272,11.04 16.144,10.992 15.984,10.992z M8.496,8.016C8.368,8.016 8.256,8.064 8.16,8.16 8.064,8.256 8.016,8.368 8.016,8.496 8.016,8.624 8.064,8.736 8.16,8.832 8.256,8.928 8.368,8.976 8.496,8.976 8.624,8.976 8.736,8.928 8.832,8.832 8.928,8.736 8.984,8.624 9,8.496 9.016,8.368 8.968,8.256 8.856,8.16 8.744,8.064 8.624,8.016 8.496,8.016z", ; brain_circuit
            0xE026, "F1M15.264,2.016C15.456,2.016 15.616,2.072 15.744,2.184 15.872,2.296 15.952,2.448 15.984,2.64L15.984,5.088C16.72,5.216 17.36,5.552 17.904,6.096 18.448,6.64 18.784,7.28 18.912,8.016L21.264,8.016C21.456,8.016 21.624,8.08 21.768,8.208 21.912,8.336 21.992,8.496 22.008,8.688 22.024,8.88 21.968,9.056 21.84,9.216 21.712,9.376 21.552,9.472 21.36,9.504L19.008,9.504 19.008,11.232 21.264,11.232C21.456,11.232 21.616,11.296 21.744,11.424 21.872,11.552 21.952,11.712 21.984,11.904L21.984,12C21.984,12.192 21.928,12.36 21.816,12.504 21.704,12.648 21.552,12.72 21.36,12.72L19.008,12.768 19.008,14.496 21.264,14.496C21.456,14.496 21.616,14.56 21.744,14.688 21.872,14.816 21.952,14.976 21.984,15.168L21.984,15.264C21.984,15.456 21.928,15.616 21.816,15.744 21.704,15.872 21.552,15.952 21.36,15.984L18.912,15.984C18.784,16.72 18.448,17.36 17.904,17.904 17.36,18.448 16.72,18.784 15.984,18.912L15.984,21.264C15.984,21.456 15.92,21.624 15.792,21.768 15.664,21.912 15.504,21.992 15.312,22.008 15.12,22.024 14.944,21.968 14.784,21.84 14.624,21.712 14.528,21.552 14.496,21.36L14.496,19.008 12.768,19.008 12.768,21.264C12.768,21.456 12.704,21.616 12.576,21.744 12.448,21.872 12.288,21.952 12.096,21.984L12,21.984C11.808,21.984 11.64,21.928 11.496,21.816 11.352,21.704 11.28,21.552 11.28,21.36L11.232,19.008 9.504,19.008 9.504,21.264C9.504,21.456 9.44,21.616 9.312,21.744 9.184,21.872 9.024,21.952 8.832,21.984L8.736,21.984C8.544,21.984 8.384,21.928 8.256,21.816 8.128,21.704 8.048,21.552 8.016,21.36L8.016,18.912C7.28,18.784 6.64,18.448 6.096,17.904 5.552,17.36 5.216,16.72 5.088,15.984L2.736,15.984C2.544,15.984 2.376,15.92 2.232,15.792 2.088,15.664 2.008,15.504 1.992,15.312 1.976,15.12 2.032,14.944 2.16,14.784 2.288,14.624 2.448,14.528 2.64,14.496L4.992,14.496 4.992,12.768 2.736,12.768C2.544,12.768 2.384,12.704 2.256,12.576 2.128,12.448 2.048,12.288 2.016,12.096L2.016,12C2.016,11.808 2.072,11.64 2.184,11.496 2.296,11.352 2.448,11.28 2.64,11.28L4.992,11.232 4.992,9.504 2.736,9.504C2.544,9.504 2.384,9.44 2.256,9.312 2.128,9.184 2.048,9.024 2.016,8.832L2.016,8.736C2.016,8.544 2.072,8.384 2.184,8.256 2.296,8.128 2.448,8.048 2.64,8.016L5.088,8.016C5.216,7.28 5.552,6.64 6.096,6.096 6.64,5.552 7.28,5.216 8.016,5.088L8.016,2.736C8.016,2.544 8.08,2.376 8.208,2.232 8.336,2.088 8.496,2.008 8.688,1.992 8.88,1.976 9.056,2.032 9.216,2.16 9.376,2.288 9.472,2.448 9.504,2.64L9.504,4.992 11.232,4.992 11.232,2.736C11.232,2.544 11.296,2.384 11.424,2.256 11.552,2.128 11.712,2.048 11.904,2.016L12,2.016C12.192,2.016 12.36,2.072 12.504,2.184 12.648,2.296 12.72,2.448 12.72,2.64L12.768,4.992 14.496,4.992 14.496,2.736C14.496,2.576 14.544,2.432 14.64,2.304 14.736,2.176 14.88,2.08 15.072,2.016L15.168,2.016z M15.264,6.48L8.736,6.48C8.128,6.48 7.6,6.704 7.152,7.152 6.704,7.6 6.48,8.128 6.48,8.736L6.48,15.264C6.48,15.872 6.704,16.4 7.152,16.848 7.6,17.296 8.128,17.52 8.736,17.52L15.264,17.52C15.872,17.52 16.4,17.296 16.848,16.848 17.296,16.4 17.52,15.872 17.52,15.264L17.52,8.736C17.52,8.128 17.296,7.6 16.848,7.152 16.4,6.704 15.872,6.48 15.264,6.48z M12,9.024C12.832,9.024 13.544,9.312 14.136,9.888 14.728,10.464 15.024,11.168 15.024,12 15.024,12.832 14.728,13.544 14.136,14.136 13.544,14.728 12.832,15.024 12,15.024 11.168,15.024 10.464,14.728 9.888,14.136 9.312,13.544 9.024,12.832 9.024,12 9.024,11.168 9.312,10.464 9.888,9.888 10.464,9.312 11.168,9.024 12,9.024z M12,10.512C11.584,10.512 11.232,10.656 10.944,10.944 10.656,11.232 10.512,11.584 10.512,12 10.512,12.416 10.656,12.768 10.944,13.056 11.232,13.344 11.584,13.488 12,13.488 12.416,13.488 12.768,13.344 13.056,13.056 13.344,12.768 13.488,12.416 13.488,12 13.488,11.584 13.344,11.232 13.056,10.944 12.768,10.656 12.416,10.512 12,10.512z", ; developer_board
            0xE027, "F1M6.768,4.8C6.928,4.64 7,4.456 6.984,4.248 6.968,4.04 6.888,3.864 6.744,3.72 6.6,3.576 6.432,3.504 6.24,3.504 6.048,3.504 5.872,3.568 5.712,3.696L3.744,5.712 3.264,5.232C3.136,5.072 2.968,5 2.76,5.016 2.552,5.032 2.376,5.112 2.232,5.256 2.088,5.4 2.016,5.568 2.016,5.76 2.016,5.952 2.08,6.128 2.208,6.288L3.216,7.296C3.376,7.424 3.56,7.488 3.768,7.488 3.976,7.488 4.144,7.424 4.272,7.296z M21.264,18L9.744,18 9.648,18C9.456,18.032 9.296,18.128 9.168,18.288 9.04,18.448 8.984,18.624 9,18.816 9.016,19.008 9.096,19.168 9.24,19.296 9.384,19.424 9.552,19.488 9.744,19.488L21.36,19.488C21.552,19.456 21.712,19.368 21.84,19.224 21.968,19.08 22.024,18.912 22.008,18.72 21.992,18.528 21.912,18.36 21.768,18.216 21.624,18.072 21.456,18 21.264,18z M21.264,11.52L9.744,11.52 9.648,11.52C9.456,11.552 9.296,11.64 9.168,11.784 9.04,11.928 8.984,12.096 9,12.288 9.016,12.48 9.096,12.648 9.24,12.792 9.384,12.936 9.552,13.008 9.744,13.008L21.36,13.008C21.552,12.976 21.712,12.88 21.84,12.72 21.968,12.56 22.024,12.384 22.008,12.192 21.992,12 21.912,11.84 21.768,11.712 21.624,11.584 21.456,11.52 21.264,11.52z M21.264,4.992L9.744,4.992 9.648,4.992C9.456,5.024 9.296,5.12 9.168,5.28 9.04,5.44 8.984,5.616 9,5.808 9.016,6 9.096,6.16 9.24,6.288 9.384,6.416 9.552,6.48 9.744,6.48L21.36,6.48C21.552,6.448 21.712,6.36 21.84,6.216 21.968,6.072 22.024,5.904 22.008,5.712 21.992,5.52 21.912,5.352 21.768,5.208 21.624,5.064 21.456,4.992 21.264,4.992z M6.768,17.76C6.992,17.568 7.064,17.328 6.984,17.04 6.904,16.752 6.72,16.576 6.432,16.512 6.144,16.448 5.904,16.512 5.712,16.704L3.744,18.672 3.264,18.24C3.136,18.08 2.968,18.008 2.76,18.024 2.552,18.04 2.376,18.112 2.232,18.24 2.088,18.368 2.016,18.536 2.016,18.744 2.016,18.952 2.08,19.136 2.208,19.296L3.216,20.256C3.376,20.416 3.56,20.496 3.768,20.496 3.976,20.496 4.144,20.432 4.272,20.304z M6.768,10.224C6.928,10.352 7.008,10.52 7.008,10.728 7.008,10.936 6.928,11.12 6.768,11.28L4.272,13.776C4.144,13.936 3.976,14.016 3.768,14.016 3.56,14.016 3.376,13.936 3.216,13.776L2.208,12.768C1.984,12.576 1.912,12.336 1.992,12.048 2.072,11.76 2.256,11.576 2.544,11.496 2.832,11.416 3.072,11.488 3.264,11.712L3.744,12.192 5.712,10.224C5.872,10.064 6.056,9.984 6.264,9.984 6.472,9.984 6.64,10.064 6.768,10.224z", ; task_list_ltr
            0xE028, "F1M5.232,3.504C4.752,3.504 4.344,3.672 4.008,4.008 3.672,4.344 3.504,4.752 3.504,5.232L3.504,8.256C3.504,8.448 3.432,8.624 3.288,8.784 3.144,8.944 2.968,9.016 2.76,9 2.552,8.984 2.376,8.904 2.232,8.76 2.088,8.616 2.016,8.448 2.016,8.256L2.016,5.232C2.016,4.336 2.328,3.576 2.952,2.952 3.576,2.328 4.336,2.016 5.232,2.016L8.256,2.016C8.448,2.016 8.616,2.088 8.76,2.232 8.904,2.376 8.976,2.552 8.976,2.76 8.976,2.968 8.904,3.144 8.76,3.288 8.616,3.432 8.448,3.504 8.256,3.504z M5.232,20.496C4.752,20.496 4.344,20.328 4.008,19.992 3.672,19.656 3.504,19.248 3.504,18.768L3.504,15.744C3.504,15.552 3.432,15.376 3.288,15.216 3.144,15.056 2.968,14.984 2.76,15 2.552,15.016 2.376,15.096 2.232,15.24 2.088,15.384 2.016,15.552 2.016,15.744L2.016,18.768C2.016,19.664 2.328,20.424 2.952,21.048 3.576,21.672 4.336,21.984 5.232,21.984L8.256,21.984C8.448,21.984 8.624,21.912 8.784,21.768 8.944,21.624 9.024,21.448 9.024,21.24 9.024,21.032 8.944,20.856 8.784,20.712 8.624,20.568 8.448,20.496 8.256,20.496z M20.496,5.232C20.496,4.752 20.328,4.344 19.992,4.008 19.656,3.672 19.248,3.504 18.768,3.504L15.744,3.504C15.552,3.504 15.384,3.432 15.24,3.288 15.096,3.144 15.024,2.968 15.024,2.76 15.024,2.552 15.096,2.376 15.24,2.232 15.384,2.088 15.552,2.016 15.744,2.016L18.768,2.016C19.664,2.016 20.424,2.328 21.048,2.952 21.672,3.576 21.984,4.336 21.984,5.232L21.984,8.256C21.984,8.448 21.912,8.624 21.768,8.784 21.624,8.944 21.448,9.016 21.24,9 21.032,8.984 20.856,8.904 20.712,8.76 20.568,8.616 20.496,8.448 20.496,8.256z M18.768,20.496C19.248,20.496 19.656,20.328 19.992,19.992 20.328,19.656 20.496,19.248 20.496,18.768L20.496,15.744C20.496,15.552 20.568,15.376 20.712,15.216 20.856,15.056 21.032,14.976 21.24,14.976 21.448,14.976 21.624,15.056 21.768,15.216 21.912,15.376 21.984,15.552 21.984,15.744L21.984,18.768C21.984,19.664 21.672,20.424 21.048,21.048 20.424,21.672 19.664,21.984 18.768,21.984L15.744,21.984C15.552,21.984 15.376,21.912 15.216,21.768 15.056,21.624 14.984,21.448 15,21.24 15.016,21.032 15.096,20.856 15.24,20.712 15.384,20.568 15.552,20.496 15.744,20.496z M13.008,12C13.008,12.288 12.912,12.528 12.72,12.72 12.528,12.912 12.288,13.008 12,13.008 11.712,13.008 11.472,12.912 11.28,12.72 11.088,12.528 10.992,12.288 10.992,12 10.992,11.712 11.088,11.472 11.28,11.28 11.472,11.088 11.712,10.992 12,10.992 12.288,10.992 12.528,11.088 12.72,11.28 12.912,11.472 13.008,11.712 13.008,12z M9.744,7.68C9.84,7.456 9.992,7.288 10.2,7.176 10.408,7.064 10.624,7.008 10.848,7.008L13.152,7.008C13.376,7.008 13.592,7.064 13.8,7.176 14.008,7.288 14.16,7.456 14.256,7.68L14.736,8.976 15.312,8.976C15.792,8.976 16.192,9.12 16.512,9.408 16.832,9.696 16.992,10.064 16.992,10.512L16.992,14.352C16.992,14.8 16.832,15.184 16.512,15.504 16.192,15.824 15.792,15.984 15.312,15.984L8.688,15.984C8.208,15.984 7.808,15.824 7.488,15.504 7.168,15.184 7.008,14.8 7.008,14.352L7.008,10.512C7.008,10.064 7.168,9.696 7.488,9.408 7.808,9.12 8.208,8.976 8.688,8.976L9.264,8.976z M9.984,12C9.984,12.544 10.184,13.016 10.584,13.416 10.984,13.816 11.456,14.016 12,14.016 12.544,14.016 13.016,13.816 13.416,13.416 13.816,13.016 14.016,12.544 14.016,12 14.016,11.456 13.816,10.984 13.416,10.584 13.016,10.184 12.544,9.984 12,9.984 11.456,9.984 10.984,10.184 10.584,10.584 10.184,10.984 9.984,11.456 9.984,12z", ; scan_camera
            0xE029, "F1M13.488,15.984C13.712,15.984 13.896,16.056 14.04,16.2 14.184,16.344 14.256,16.52 14.256,16.728 14.256,16.936 14.184,17.12 14.04,17.28 13.896,17.44 13.712,17.52 13.488,17.52L10.512,17.52C10.288,17.52 10.104,17.44 9.96,17.28 9.816,17.12 9.744,16.936 9.744,16.728 9.744,16.52 9.816,16.344 9.96,16.2 10.104,16.056 10.288,15.984 10.512,15.984z M16.512,10.992C16.704,10.992 16.872,11.064 17.016,11.208 17.16,11.352 17.232,11.528 17.232,11.736 17.232,11.944 17.16,12.12 17.016,12.264 16.872,12.408 16.704,12.48 16.512,12.48L7.488,12.48C7.296,12.48 7.128,12.408 6.984,12.264 6.84,12.12 6.768,11.944 6.768,11.736 6.768,11.528 6.84,11.352 6.984,11.208 7.128,11.064 7.296,10.992 7.488,10.992z M19.488,6C19.712,6 19.896,6.072 20.04,6.216 20.184,6.36 20.256,6.536 20.256,6.744 20.256,6.952 20.184,7.128 20.04,7.272 19.896,7.416 19.712,7.488 19.488,7.488L4.512,7.488C4.288,7.488 4.104,7.416 3.96,7.272 3.816,7.128 3.744,6.952 3.744,6.744 3.744,6.536 3.816,6.36 3.96,6.216 4.104,6.072 4.288,6 4.512,6z", ; filter
            0xE02A, "F1M7.536,4.992L6,4.992C6.064,4.16 6.408,3.456 7.032,2.88 7.656,2.304 8.4,2.016 9.264,2.016L17.232,2.016C17.872,2.016 18.48,2.136 19.056,2.376 19.632,2.616 20.144,2.96 20.592,3.408 21.04,3.856 21.384,4.368 21.624,4.944 21.864,5.52 21.984,6.128 21.984,6.768L21.984,14.736C21.984,15.6 21.696,16.344 21.12,16.968 20.544,17.592 19.84,17.936 19.008,18L19.008,16.464C19.424,16.4 19.776,16.208 20.064,15.888 20.352,15.568 20.496,15.184 20.496,14.736L20.496,6.768C20.496,5.872 20.176,5.104 19.536,4.464 18.896,3.824 18.128,3.504 17.232,3.504L9.264,3.504C8.816,3.504 8.432,3.648 8.112,3.936 7.792,4.224 7.6,4.576 7.536,4.992z M5.232,6C4.336,6 3.576,6.32 2.952,6.96 2.328,7.6 2.016,8.368 2.016,9.264L2.016,18.768C2.016,19.664 2.328,20.424 2.952,21.048 3.576,21.672 4.336,21.984 5.232,21.984L14.736,21.984C15.632,21.984 16.4,21.672 17.04,21.048 17.68,20.424 18,19.664 18,18.768L18,9.264C18,8.368 17.68,7.6 17.04,6.96 16.4,6.32 15.632,6 14.736,6z M3.504,9.264C3.504,8.784 3.672,8.368 4.008,8.016 4.344,7.664 4.752,7.488 5.232,7.488L14.736,7.488C15.216,7.488 15.632,7.664 15.984,8.016 16.336,8.368 16.512,8.784 16.512,9.264L16.512,18.768C16.512,19.248 16.336,19.656 15.984,19.992 15.632,20.328 15.216,20.496 14.736,20.496L5.232,20.496C4.752,20.496 4.344,20.328 4.008,19.992 3.672,19.656 3.504,19.248 3.504,18.768z", ; square_multiple
            0xE02B, "F1M7.92,16.08C8.144,16.272 8.216,16.512 8.136,16.8 8.056,17.088 7.88,17.272 7.608,17.352 7.336,17.432 7.088,17.36 6.864,17.136 5.712,15.984 5.024,14.608 4.8,13.008 4.576,11.408 4.864,9.896 5.664,8.472 6.464,7.048 7.608,6.008 9.096,5.352 10.584,4.696 12.112,4.56 13.68,4.944 13.968,5.008 14.152,5.176 14.232,5.448 14.312,5.72 14.248,5.968 14.04,6.192 13.832,6.416 13.6,6.48 13.344,6.384 12.096,6.096 10.88,6.216 9.696,6.744 8.512,7.272 7.608,8.096 6.984,9.216 6.36,10.336 6.136,11.528 6.312,12.792 6.488,14.056 7.024,15.152 7.92,16.08z M17.904,9.12C18.096,9.056 18.28,9.072 18.456,9.168 18.632,9.264 18.768,9.408 18.864,9.6 19.312,10.912 19.384,12.248 19.08,13.608 18.776,14.968 18.128,16.144 17.136,17.136 16.912,17.328 16.664,17.392 16.392,17.328 16.12,17.264 15.944,17.088 15.864,16.8 15.784,16.512 15.856,16.272 16.08,16.08 16.848,15.28 17.36,14.344 17.616,13.272 17.872,12.2 17.808,11.136 17.424,10.08 17.36,9.888 17.376,9.704 17.472,9.528 17.568,9.352 17.712,9.216 17.904,9.12z M15.888,6.672C15.984,6.576 16.112,6.528 16.272,6.528 16.432,6.528 16.568,6.568 16.68,6.648 16.792,6.728 16.864,6.848 16.896,7.008 16.928,7.168 16.912,7.312 16.848,7.44L15.312,10.368 13.68,13.344C13.584,13.536 13.488,13.712 13.392,13.872 13.04,14.256 12.616,14.472 12.12,14.52 11.624,14.568 11.176,14.44 10.776,14.136 10.376,13.832 10.144,13.424 10.08,12.912 10.016,12.4 10.128,11.936 10.416,11.52 10.48,11.424 10.624,11.28 10.848,11.088L11.52,10.464 15.648,6.864z M21.984,12C21.984,13.824 21.536,15.496 20.64,17.016 19.744,18.536 18.536,19.744 17.016,20.64 15.496,21.536 13.824,21.984 12,21.984 10.176,21.984 8.504,21.536 6.984,20.64 5.464,19.744 4.256,18.536 3.36,17.016 2.464,15.496 2.016,13.824 2.016,12 2.016,10.176 2.464,8.504 3.36,6.984 4.256,5.464 5.464,4.256 6.984,3.36 8.504,2.464 10.176,2.016 12,2.016 13.824,2.016 15.496,2.464 17.016,3.36 18.536,4.256 19.744,5.464 20.64,6.984 21.536,8.504 21.984,10.176 21.984,12z M3.504,12C3.504,13.536 3.888,14.952 4.656,16.248 5.424,17.544 6.456,18.576 7.752,19.344 9.048,20.112 10.464,20.496 12,20.496 13.536,20.496 14.952,20.112 16.248,19.344 17.544,18.576 18.576,17.544 19.344,16.248 20.112,14.952 20.496,13.536 20.496,12 20.496,10.464 20.112,9.048 19.344,7.752 18.576,6.456 17.544,5.424 16.248,4.656 14.952,3.888 13.536,3.504 12,3.504 10.464,3.504 9.048,3.888 7.752,4.656 6.456,5.424 5.424,6.456 4.656,7.752 3.888,9.048 3.504,10.464 3.504,12z", ; gauge
            0xE02C, "F1M7.008,4.992C7.008,5.344 6.92,5.68 6.744,6 6.568,6.32 6.32,6.568 6,6.744 5.68,6.92 5.344,7.008 4.992,7.008 4.64,7.008 4.312,6.92 4.008,6.744 3.704,6.568 3.456,6.32 3.264,6 3.072,5.68 2.976,5.344 2.976,4.992 3.008,4.448 3.216,3.984 3.6,3.6 3.984,3.216 4.448,3.024 4.992,3.024 5.536,3.024 6.008,3.216 6.408,3.6 6.808,3.984 7.008,4.448 7.008,4.992z M8.016,4.752C8.016,4.944 8.088,5.12 8.232,5.28 8.376,5.44 8.544,5.52 8.736,5.52L15.264,5.52C15.456,5.52 15.624,5.44 15.768,5.28 15.912,5.12 15.984,4.936 15.984,4.728 15.984,4.52 15.912,4.344 15.768,4.2 15.624,4.056 15.456,3.984 15.264,3.984L8.736,3.984C8.544,3.984 8.376,4.056 8.232,4.2 8.088,4.344 8.016,4.528 8.016,4.752z M4.752,8.016C4.528,8.016 4.344,8.088 4.2,8.232 4.056,8.376 3.984,8.544 3.984,8.736L3.984,15.264C3.984,15.456 4.056,15.624 4.2,15.768 4.344,15.912 4.52,15.984 4.728,15.984 4.936,15.984 5.12,15.912 5.28,15.768 5.44,15.624 5.52,15.456 5.52,15.264L5.52,8.736C5.52,8.544 5.44,8.376 5.28,8.232 5.12,8.088 4.944,8.016 4.752,8.016z M19.248,8.016C19.056,8.016 18.88,8.088 18.72,8.232 18.56,8.376 18.48,8.544 18.48,8.736L18.48,15.264C18.48,15.456 18.56,15.624 18.72,15.768 18.88,15.912 19.064,15.984 19.272,15.984 19.48,15.984 19.656,15.912 19.8,15.768 19.944,15.624 20.016,15.456 20.016,15.264L20.016,8.736C20.016,8.544 19.944,8.376 19.8,8.232 19.656,8.088 19.472,8.016 19.248,8.016z M8.736,20.016C8.544,20.016 8.376,19.944 8.232,19.8 8.088,19.656 8.016,19.48 8.016,19.272 8.016,19.064 8.088,18.88 8.232,18.72 8.376,18.56 8.544,18.48 8.736,18.48L15.264,18.48C15.456,18.48 15.624,18.56 15.768,18.72 15.912,18.88 15.984,19.064 15.984,19.272 15.984,19.48 15.912,19.656 15.768,19.8 15.624,19.944 15.456,20.016 15.264,20.016z M4.992,20.976C5.536,20.976 6.008,20.784 6.408,20.4 6.808,20.016 7.008,19.552 7.008,19.008 7.008,18.464 6.808,17.992 6.408,17.592 6.008,17.192 5.536,16.992 4.992,16.992 4.448,16.992 3.976,17.192 3.576,17.592 3.176,17.992 2.984,18.464 3,19.008 3.016,19.552 3.216,20.024 3.6,20.424 3.984,20.824 4.448,21.024 4.992,21.024z M21.024,4.992C21.024,5.344 20.928,5.68 20.736,6 20.544,6.32 20.296,6.568 19.992,6.744 19.688,6.92 19.36,7.008 19.008,7.008 18.656,7.008 18.32,6.92 18,6.744 17.68,6.568 17.432,6.32 17.256,6 17.08,5.68 16.992,5.344 16.992,4.992 16.992,4.448 17.192,3.984 17.592,3.6 17.992,3.216 18.464,3.024 19.008,3.024 19.552,3.024 20.016,3.216 20.4,3.6 20.784,3.984 20.992,4.448 21.024,4.992z M19.008,20.976C19.552,20.976 20.024,20.784 20.424,20.4 20.824,20.016 21.024,19.552 21.024,19.008 21.024,18.464 20.824,17.992 20.424,17.592 20.024,17.192 19.552,16.992 19.008,16.992 18.464,16.992 17.992,17.192 17.592,17.592 17.192,17.992 16.992,18.464 16.992,19.008 16.992,19.552 17.192,20.024 17.592,20.424 17.992,20.824 18.464,21.024 19.008,21.024z", ; select_object
            0xE02D, "F1M12,14.016C12.352,14.016 12.68,13.928 12.984,13.752 13.288,13.576 13.536,13.328 13.728,13.008 13.92,12.688 14.016,12.352 14.016,12 14.016,11.648 13.92,11.312 13.728,10.992 13.536,10.672 13.288,10.424 12.984,10.248 12.68,10.072 12.352,9.984 12,9.984 11.456,9.984 10.984,10.184 10.584,10.584 10.184,10.984 9.984,11.456 9.984,12 9.984,12.544 10.184,13.016 10.584,13.416 10.984,13.816 11.456,14.016 12,14.016z M6,12C6,10.912 6.272,9.912 6.816,9 7.36,8.088 8.088,7.36 9,6.816 9.912,6.272 10.912,6 12,6 13.088,6 14.088,6.272 15,6.816 15.912,7.36 16.64,8.088 17.184,9 17.728,9.912 18,10.912 18,12 18,13.088 17.728,14.088 17.184,15 16.64,15.912 15.912,16.64 15,17.184 14.088,17.728 13.088,18 12,18 10.912,18 9.912,17.728 9,17.184 8.088,16.64 7.36,15.912 6.816,15 6.272,14.088 6,13.088 6,12z M12,7.488C10.752,7.488 9.688,7.928 8.808,8.808 7.928,9.688 7.488,10.752 7.488,12 7.488,13.248 7.928,14.312 8.808,15.192 9.688,16.072 10.752,16.512 12,16.512 13.248,16.512 14.312,16.072 15.192,15.192 16.072,14.312 16.512,13.248 16.512,12 16.512,10.752 16.072,9.688 15.192,8.808 14.312,7.928 13.248,7.488 12,7.488z M2.016,12C2.016,10.176 2.464,8.504 3.36,6.984 4.256,5.464 5.464,4.256 6.984,3.36 8.504,2.464 10.176,2.016 12,2.016 13.824,2.016 15.496,2.464 17.016,3.36 18.536,4.256 19.744,5.464 20.64,6.984 21.536,8.504 21.984,10.176 21.984,12 21.984,13.824 21.536,15.496 20.64,17.016 19.744,18.536 18.536,19.744 17.016,20.64 15.496,21.536 13.824,21.984 12,21.984 10.176,21.984 8.504,21.536 6.984,20.64 5.464,19.744 4.256,18.536 3.36,17.016 2.464,15.496 2.016,13.824 2.016,12z M12,3.504C10.464,3.504 9.04,3.888 7.728,4.656 6.416,5.424 5.384,6.456 4.632,7.752 3.88,9.048 3.504,10.464 3.504,12 3.504,13.536 3.88,14.952 4.632,16.248 5.384,17.544 6.416,18.576 7.728,19.344 9.04,20.112 10.464,20.496 12,20.496 13.536,20.496 14.952,20.112 16.248,19.344 17.544,18.576 18.576,17.544 19.344,16.248 20.112,14.952 20.496,13.536 20.496,12 20.496,10.464 20.112,9.048 19.344,7.752 18.576,6.456 17.544,5.424 16.248,4.656 14.952,3.888 13.536,3.504 12,3.504z", ; target
            0xE02E, "F1M15.264,6.048C15.136,6.176 14.968,6.24 14.76,6.24 14.552,6.24 14.368,6.176 14.208,6.048L12.768,4.56 12.768,8.256C12.768,8.448 12.688,8.616 12.528,8.76 12.368,8.904 12.192,8.976 12,8.976 11.808,8.976 11.632,8.904 11.472,8.76 11.312,8.616 11.232,8.448 11.232,8.256L11.232,4.56 9.792,6.048C9.632,6.176 9.456,6.24 9.264,6.24 9.072,6.24 8.904,6.168 8.76,6.024 8.616,5.88 8.536,5.704 8.52,5.496 8.504,5.288 8.576,5.12 8.736,4.992L11.472,2.208C11.632,2.08 11.808,2.016 12,2.016 12.192,2.016 12.368,2.08 12.528,2.208L15.264,4.992C15.424,5.12 15.504,5.288 15.504,5.496 15.504,5.704 15.424,5.888 15.264,6.048z M6.048,14.208C6.24,14.432 6.304,14.688 6.24,14.976 6.176,15.264 6,15.44 5.712,15.504 5.424,15.568 5.184,15.488 4.992,15.264L2.208,12.528C2.08,12.368 2.016,12.192 2.016,12 2.016,11.808 2.08,11.632 2.208,11.472L4.992,8.736C5.12,8.576 5.288,8.504 5.496,8.52 5.704,8.536 5.88,8.616 6.024,8.76 6.168,8.904 6.24,9.072 6.24,9.264 6.24,9.456 6.176,9.632 6.048,9.792L4.56,11.232 8.256,11.232C8.448,11.232 8.624,11.312 8.784,11.472 8.944,11.632 9.024,11.808 9.024,12 9.024,12.192 8.944,12.368 8.784,12.528 8.624,12.688 8.448,12.768 8.256,12.768L4.56,12.768z M17.952,15.264C17.824,15.136 17.76,14.968 17.76,14.76 17.76,14.552 17.824,14.368 17.952,14.208L19.44,12.768 15.744,12.768C15.552,12.768 15.376,12.688 15.216,12.528 15.056,12.368 14.984,12.192 15,12 15.016,11.808 15.096,11.632 15.24,11.472 15.384,11.312 15.552,11.232 15.744,11.232L19.44,11.232 17.952,9.792C17.824,9.632 17.76,9.456 17.76,9.264 17.76,9.072 17.832,8.904 17.976,8.76 18.12,8.616 18.296,8.536 18.504,8.52 18.712,8.504 18.88,8.576 19.008,8.736L21.792,11.472C21.92,11.632 21.984,11.808 21.984,12 21.984,12.192 21.92,12.368 21.792,12.528L19.008,15.264C18.88,15.424 18.712,15.504 18.504,15.504 18.296,15.504 18.112,15.424 17.952,15.264z M15.264,17.952C15.136,17.824 14.968,17.76 14.76,17.76 14.552,17.76 14.368,17.824 14.208,17.952L12.768,19.44 12.768,15.744C12.768,15.552 12.688,15.376 12.528,15.216 12.368,15.056 12.192,14.976 12,14.976 11.808,14.976 11.632,15.056 11.472,15.216 11.312,15.376 11.232,15.552 11.232,15.744L11.232,19.44 9.792,17.952C9.632,17.824 9.456,17.76 9.264,17.76 9.072,17.76 8.904,17.832 8.76,17.976 8.616,18.12 8.536,18.296 8.52,18.504 8.504,18.712 8.576,18.88 8.736,19.008L11.472,21.792C11.632,21.92 11.808,21.984 12,21.984 12.192,21.984 12.368,21.92 12.528,21.792L15.264,19.008C15.424,18.88 15.504,18.712 15.504,18.504 15.504,18.296 15.424,18.112 15.264,17.952z", ; arrow_move
            0xE02F, "F1M20.016,12.192C19.888,12.448,19.696,12.64,19.44,12.768L13.392,16.896C12.976,17.152 12.512,17.28 12,17.28 11.488,17.28 11.024,17.152 10.608,16.896L4.56,12.768C4.176,12.544 3.912,12.216 3.768,11.784 3.624,11.352 3.632,10.928 3.792,10.512L10.608,15.072C10.992,15.328 11.424,15.464 11.904,15.48 12.384,15.496 12.832,15.392 13.248,15.168L20.208,10.512C20.432,11.088,20.368,11.648,20.016,12.192z M20.208,13.728C20.368,14.176 20.376,14.608 20.232,15.024 20.088,15.44 19.824,15.776 19.44,16.032L13.392,20.112C12.976,20.4 12.512,20.544 12,20.544 11.488,20.544 11.024,20.4 10.608,20.112L4.56,16.032C4.176,15.776 3.912,15.44 3.768,15.024 3.624,14.608 3.632,14.176 3.792,13.728L10.608,18.288C10.992,18.576 11.424,18.728 11.904,18.744 12.384,18.76 12.832,18.64 13.248,18.384L13.392,18.288z M13.392,3.408L19.728,7.68C20.048,7.872 20.208,8.144 20.208,8.496 20.208,8.848 20.048,9.12 19.728,9.312L13.392,13.584C12.976,13.872 12.512,14.016 12,14.016 11.488,14.016 11.024,13.872 10.608,13.584L4.272,9.312C3.952,9.12 3.792,8.848 3.792,8.496 3.792,8.144 3.952,7.872 4.272,7.68L10.608,3.408C11.024,3.152 11.488,3.024 12,3.024 12.512,3.024 12.976,3.152 13.392,3.408z M11.568,4.608L11.424,4.656 5.712,8.496 11.424,12.336C11.744,12.528,12.08,12.544,12.432,12.384L18.288,8.496 12.576,4.656C12.256,4.464,11.92,4.448,11.568,4.608z", ; layer
            0xE030, "F1M5.232,3.504C4.752,3.504 4.344,3.672 4.008,4.008 3.672,4.344 3.504,4.752 3.504,5.232L3.504,8.256C3.504,8.448 3.432,8.624 3.288,8.784 3.144,8.944 2.968,9.016 2.76,9 2.552,8.984 2.376,8.904 2.232,8.76 2.088,8.616 2.016,8.448 2.016,8.256L2.016,5.232C2.016,4.336 2.328,3.576 2.952,2.952 3.576,2.328 4.336,2.016 5.232,2.016L8.256,2.016C8.448,2.016 8.616,2.088 8.76,2.232 8.904,2.376 8.976,2.552 8.976,2.76 8.976,2.968 8.904,3.144 8.76,3.288 8.616,3.432 8.448,3.504 8.256,3.504z M5.232,20.496C4.752,20.496 4.344,20.328 4.008,19.992 3.672,19.656 3.504,19.248 3.504,18.768L3.504,15.744C3.504,15.552 3.432,15.376 3.288,15.216 3.144,15.056 2.968,14.984 2.76,15 2.552,15.016 2.376,15.096 2.232,15.24 2.088,15.384 2.016,15.552 2.016,15.744L2.016,18.768C2.016,19.664 2.328,20.424 2.952,21.048 3.576,21.672 4.336,21.984 5.232,21.984L8.256,21.984C8.448,21.984 8.624,21.912 8.784,21.768 8.944,21.624 9.024,21.448 9.024,21.24 9.024,21.032 8.944,20.856 8.784,20.712 8.624,20.568 8.448,20.496 8.256,20.496z M20.496,5.232C20.496,4.752 20.328,4.344 19.992,4.008 19.656,3.672 19.248,3.504 18.768,3.504L15.744,3.504C15.552,3.504 15.384,3.432 15.24,3.288 15.096,3.144 15.024,2.968 15.024,2.76 15.024,2.552 15.096,2.376 15.24,2.232 15.384,2.088 15.552,2.016 15.744,2.016L18.768,2.016C19.664,2.016 20.424,2.328 21.048,2.952 21.672,3.576 21.984,4.336 21.984,5.232L21.984,8.256C21.984,8.448 21.912,8.624 21.768,8.784 21.624,8.944 21.448,9.016 21.24,9 21.032,8.984 20.856,8.904 20.712,8.76 20.568,8.616 20.496,8.448 20.496,8.256z M18.768,20.496C19.248,20.496 19.656,20.328 19.992,19.992 20.328,19.656 20.496,19.248 20.496,18.768L20.496,15.744C20.496,15.552 20.568,15.376 20.712,15.216 20.856,15.056 21.032,14.976 21.24,14.976 21.448,14.976 21.624,15.056 21.768,15.216 21.912,15.376 21.984,15.552 21.984,15.744L21.984,18.768C21.984,19.664 21.672,20.424 21.048,21.048 20.424,21.672 19.664,21.984 18.768,21.984L15.744,21.984C15.552,21.984 15.376,21.912 15.216,21.768 15.056,21.624 14.984,21.448 15,21.24 15.016,21.032 15.096,20.856 15.24,20.712 15.384,20.568 15.552,20.496 15.744,20.496z M10.176,8.208C10.4,7.92 10.672,7.696 10.992,7.536 11.312,7.376 11.648,7.296 12,7.296 12.352,7.296 12.688,7.376 13.008,7.536 13.328,7.696 13.6,7.92 13.824,8.208L16.896,12.432C17.216,12.912 17.344,13.432 17.28,13.992 17.216,14.552 16.976,15.024 16.56,15.408 16.144,15.792 15.648,15.984 15.072,15.984L8.928,15.984C8.352,15.984 7.856,15.792 7.44,15.408 7.024,15.024 6.784,14.552 6.72,13.992 6.656,13.432 6.784,12.912 7.104,12.432z M12.624,9.12C12.464,8.896 12.256,8.784 12,8.784 11.744,8.784 11.536,8.896 11.376,9.12L8.352,13.296C8.16,13.552 8.136,13.816 8.28,14.088 8.424,14.36 8.64,14.496 8.928,14.496L15.072,14.496C15.36,14.496 15.576,14.36 15.72,14.088 15.864,13.816 15.84,13.552 15.648,13.296z", ; scan_object
            0xE018, "F1 M6 2C4.89543 2 4 2.89543 4 4V20C4 21.1046 4.89543 22 6 22H18C19.1046 22 20 21.1046 20 20V9.82777C20 9.29733 19.7893 8.78863 19.4142 8.41355L13.5864 2.58579C13.2114 2.21071 12.7027 2 12.1722 2H6ZM5.5 4C5.5 3.72386 5.72386 3.5 6 3.5H12V8C12 9.10457 12.8954 10 14 10H18.5V20C18.5 20.2761 18.2761 20.5 18 20.5H6C5.72386 20.5 5.5 20.2761 5.5 20V4ZM17.3793 8.5H14C13.7239 8.5 13.5 8.27614 13.5 8V4.62066L17.3793 8.5Z",
            0xE019, "F1 M3.5 6.25V8H8.12868C8.32759 8 8.51836 7.92098 8.65901 7.78033L10.1893 6.25L8.65901 4.71967C8.51836 4.57902 8.32759 4.5 8.12868 4.5H5.25C4.2835 4.5 3.5 5.2835 3.5 6.25ZM2 6.25C2 4.45507 3.45507 3 5.25 3H8.12868C8.72542 3 9.29771 3.23705 9.71967 3.65901L11.5607 5.5H18.75C20.5449 5.5 22 6.95507 22 8.75V17.75C22 19.5449 20.5449 21 18.75 21H5.25C3.45507 21 2 19.5449 2 17.75V6.25ZM3.5 9.5V17.75C3.5 18.7165 4.2835 19.5 5.25 19.5H18.75C19.7165 19.5 20.5 18.7165 20.5 17.75V8.75C20.5 7.7835 19.7165 7 18.75 7H11.5607L9.71967 8.84099C9.29771 9.26295 8.72542 9.5 8.12868 9.5H3.5Z",
            0xE01A, "F1 M18.5 20C18.5 20.275 18.276 20.5 18 20.5H12.2678C11.9806 21.051 11.6168 21.5557 11.1904 22H18C19.104 22 20 21.104 20 20V9.828C20 9.298 19.789 8.789 19.414 8.414L13.585 2.586C13.2194 2.22035 12.6865 2 12.172 2H6C4.896 2 4 2.896 4 4V11.4982C4.47417 11.3004 4.97679 11.1572 5.5 11.0764V4C5.5 3.725 5.724 3.5 6 3.5H12V8C12 9.104 12.896 10 14 10H18.5V20ZM13.5 4.621L17.378 8.5H14C13.724 8.5 13.5 8.275 13.5 8V4.621ZM12 17.5C12 20.5376 9.53757 23 6.5 23C3.46243 23 1 20.5376 1 17.5C1 14.4624 3.46243 12 6.5 12C9.53757 12 12 14.4624 12 17.5ZM3.5 17C3.22386 17 3 17.2239 3 17.5C3 17.7761 3.22386 18 3.5 18H8.29289L6.64645 19.6464C6.45118 19.8417 6.45118 20.1583 6.64645 20.3536C6.84171 20.5488 7.15829 20.5488 7.35355 20.3536L9.85355 17.8536C10.0488 17.6583 10.0488 17.3417 9.85355 17.1464L7.35355 14.6464C7.15829 14.4512 6.84171 14.4512 6.64645 14.6464C6.45118 14.8417 6.45119 15.1583 6.64645 15.3536L8.29289 17H3.5Z",
            0xE01B, "F1 M3.5 6.25V8H8.12868C8.32759 8 8.51836 7.92098 8.65901 7.78033L10.1893 6.25L8.65901 4.71967C8.51836 4.57902 8.32759 4.5 8.12868 4.5H5.25C4.2835 4.5 3.5 5.2835 3.5 6.25ZM2 6.25C2 4.45507 3.45507 3 5.25 3H8.12868C8.72542 3 9.29771 3.23705 9.71967 3.65901L11.5607 5.5H18.75C20.5449 5.5 22 6.95507 22 8.75V12.8096C21.5557 12.3832 21.051 12.0194 20.5 11.7322V8.75C20.5 7.7835 19.7165 7 18.75 7H11.5607L9.71967 8.84099C9.29771 9.26295 8.72542 9.5 8.12868 9.5H3.5V17.75C3.5 18.7165 4.2835 19.5 5.25 19.5H11.3135C11.4858 20.0335 11.7253 20.5368 12.0218 21H5.25C3.45507 21 2 19.5449 2 17.75V6.25ZM17.5 12C20.5376 12 23 14.4624 23 17.5C23 20.5376 20.5376 23 17.5 23C14.4624 23 12 20.5376 12 17.5C12 14.4624 14.4624 12 17.5 12ZM14.5 17C14.2239 17 14 17.2239 14 17.5C14 17.7761 14.2239 18 14.5 18H19.2929L17.6464 19.6464C17.4512 19.8417 17.4512 20.1583 17.6464 20.3536C17.8417 20.5488 18.1583 20.5488 18.3536 20.3536L20.8536 17.8536C21.0488 17.6583 21.0488 17.3417 20.8536 17.1464L18.3536 14.6464C18.1583 14.4512 17.8417 14.4512 17.6464 14.6464C17.4512 14.8417 17.4512 15.1583 17.6464 15.3536L19.2929 17H14.5Z",
            0xE01C, "F1 M8.12891 3C8.72556 3.00006 9.29782 3.23728 9.71973 3.65918L11.5605 5.5H18.75C20.5449 5.5 22 6.95507 22 8.75V17.75C22 19.4608 20.6781 20.8616 19 20.9893V22.3848L18.9873 22.5088C18.9381 22.749 18.749 22.9381 18.5088 22.9873L18.3848 23H13.6152C13.318 22.9999 13.0701 22.7891 13.0127 22.5088L13 22.3848V21H5.25C3.45507 21 2 19.5449 2 17.75V6.25C2 4.45507 3.45507 3 5.25 3H8.12891ZM16 16.5C15.1716 16.5 14.5 17.1716 14.5 18V21.5H17.5V18C17.5 17.1716 16.8284 16.5 16 16.5ZM9.71973 8.84082C9.29782 9.26272 8.72556 9.49994 8.12891 9.5H3.5V17.75C3.5 18.7165 4.2835 19.5 5.25 19.5H13V18C13 16.956 13.5338 16.0374 14.3428 15.5H13.75C13.3358 15.5 13 15.1642 13 14.75C13 14.3358 13.3358 14 13.75 14H16V15C17.6569 15 19 16.3431 19 18V19.4795C19.8479 19.358 20.5 18.6315 20.5 17.75V8.75C20.5 7.7835 19.7165 7 18.75 7H11.5605L9.71973 8.84082ZM18.25 12.5C18.6642 12.5 19 12.8358 19 13.25C19 13.6642 18.6642 14 18.25 14H16V12.5H18.25ZM16 12.5H13.75C13.3358 12.5 13 12.1642 13 11.75C13 11.3358 13.3358 11 13.75 11H16V12.5ZM18.25 9.5C18.6642 9.5 19 9.83579 19 10.25C19 10.6642 18.6642 11 18.25 11H16V9.5H18.25ZM16 9.5H13.75C13.3358 9.5 13 9.16421 13 8.75C13 8.33579 13.3358 8 13.75 8H16V9.5ZM5.25 4.5C4.2835 4.5 3.5 5.2835 3.5 6.25V8H8.12891C8.32774 7.99994 8.51858 7.92087 8.65918 7.78027L10.1895 6.25L8.65918 4.71973C8.51858 4.57913 8.32774 4.50006 8.12891 4.5H5.25Z",
            0xE01D, "F1 M14.2502 2C14.6645 2 15.0002 2.33579 15.0002 2.75C15.0002 3.16421 14.6645 3.5 14.2502 3.5H12.7502V20.5H14.2502C14.6645 20.5 15.0002 20.8358 15.0002 21.25C15.0002 21.6642 14.6645 22 14.2502 22H9.75024C9.33603 22 9.00024 21.6642 9.00024 21.25C9.00024 20.8358 9.33603 20.5 9.75024 20.5H11.2502V3.5H9.75024C9.33603 3.5 9.00024 3.16421 9.00024 2.75C9.00024 2.33579 9.33603 2 9.75024 2H14.2502ZM10.2502 6.5H5.25024C4.28375 6.5 3.50024 7.2835 3.50024 8.25V15.75C3.50024 16.7165 4.28375 17.5 5.25024 17.5H10.2502V19H5.25024C3.45532 19 2.00024 17.5449 2.00024 15.75V8.25C2.00024 6.45507 3.45532 5 5.25024 5H10.2502V6.5ZM18.7502 5C20.5452 5 22.0002 6.45507 22.0002 8.25V15.75C22.0002 17.5449 20.5452 19 18.7502 19H13.7502V17.5H18.7502C19.7167 17.5 20.5002 16.7165 20.5002 15.75V8.25C20.5002 7.2835 19.7167 6.5 18.7502 6.5H13.7502V5H18.7502Z",
            0xE01E, "F1 M7.5303 13.5381C7.64754 13.1413 8.06485 12.9135 8.46194 13.0303C8.85864 13.1474 9.0861 13.565 8.96975 13.9619L6.46976 22.462C6.35284 22.859 5.93527 23.0863 5.53812 22.9698C5.14087 22.8528 4.91345 22.4354 5.03031 22.0381L7.5303 13.5381ZM12.1719 2C12.7023 2.00005 13.2119 2.21091 13.5869 2.58594L19.4141 8.4131C19.7891 8.78817 20 9.29775 20 9.82814V20C20 21.1045 19.1045 21.9999 18 22H10.25V21.9981C10.732 21.9978 11.2123 21.8024 11.5576 21.4141L12.3701 20.5H18C18.2761 20.4999 18.5 20.2761 18.5 20V10H14C12.8954 10 12 9.10458 12 8.00001V3.5H6.00003C5.72389 3.5 5.50003 3.72386 5.50003 4V14.7823C5.19739 14.2362 4.64672 13.8484 4.00003 13.7676V4C4.00003 2.89543 4.89546 2 6.00003 2H12.1719ZM3.18949 15.252C3.46472 14.9431 3.93871 14.9146 4.24808 15.1895C4.55726 15.4645 4.58499 15.9385 4.31058 16.2481L2.75297 18L4.31058 19.752C4.58534 20.0614 4.55696 20.5354 4.24808 20.8106C3.93853 21.0856 3.46466 21.0575 3.18949 20.7481L1.18949 18.4981C0.937096 18.214 0.937063 17.7861 1.18949 17.502L3.18949 15.252ZM9.75198 15.1895C10.0616 14.9151 10.5356 14.9427 10.8106 15.252L12.8106 17.502C13.0627 17.7859 13.0624 18.214 12.8106 18.4981L10.8106 20.7481C10.5355 21.0576 10.0616 21.0855 9.75198 20.8106C9.44244 20.5354 9.41441 20.0616 9.68948 19.752L11.2471 18L9.68948 16.2481C9.41446 15.9385 9.44245 15.4646 9.75198 15.1895ZM13.5 8.00001C13.5 8.27616 13.7239 8.50001 14 8.50001H17.3789L13.5 4.6211V8.00001Z",
            0xE01F, "F1 M6.25 3.5C5.83579 3.5 5.5 3.83579 5.5 4.25V19.75C5.5 20.1642 5.83579 20.5 6.25 20.5H10.0293C9.92216 21.0483 10.0375 21.5732 10.3007 22H6.25C5.00736 22 4 20.9926 4 19.75V4.25C4 3.00736 5.00736 2 6.25 2H12.3358C12.7999 2 13.245 2.18437 13.5732 2.51256L19.4874 8.42678C19.8156 8.75497 20 9.20009 20 9.66421V10H14C12.8954 10 12 9.10457 12 8V3.5H6.25ZM13.5 4.56066V8C13.5 8.27614 13.7239 8.5 14 8.5H17.4393L13.5 4.56066ZM19.7133 11H19.7154C20.3 11.0003 20.8845 11.2234 21.3305 11.6695C22.2231 12.5621 22.2231 14.0093 21.3305 14.9019L15.4281 20.8043C15.084 21.1485 14.6528 21.3926 14.1806 21.5106L12.3499 21.9683C11.5538 22.1674 10.8326 21.4462 11.0317 20.6501L11.4894 18.8194C11.6074 18.3472 11.8515 17.916 12.1957 17.5719L18.0981 11.6695C18.5441 11.2234 19.1287 11.0003 19.7133 11Z",
            0xE020, "F1 M5.25 3C3.45507 3 2 4.45507 2 6.25V17.75C2 19.5449 3.45507 21 5.25 21H16.5H17V20.9776C16.8353 20.9924 16.6685 21 16.5 21C15.0385 21 13.7101 20.4299 12.7251 19.5H5.25C4.2835 19.5 3.5 18.7165 3.5 17.75V9.5H8.12868C8.72542 9.5 9.29771 9.26295 9.71967 8.84099L11.5607 7H18.75C19.7165 7 20.5 7.7835 20.5 8.75V11.7251C21.3227 12.5965 21.8637 13.7366 21.9776 15H22V8.75C22 6.95507 20.5449 5.5 18.75 5.5H11.5607L9.71967 3.65901C9.29771 3.23705 8.72542 3 8.12868 3H5.25ZM3.5 8V6.25C3.5 5.2835 4.2835 4.5 5.25 4.5H8.12868C8.32759 4.5 8.51836 4.57902 8.65901 4.71967L10.1893 6.25L8.65901 7.78033C8.51836 7.92098 8.32759 8 8.12868 8H3.5ZM16.5 20C17.4719 20 18.3718 19.6919 19.1074 19.1681L21.7197 21.7803C22.0126 22.0732 22.4874 22.0732 22.7803 21.7803C23.0732 21.4874 23.0732 21.0126 22.7803 20.7197L20.1681 18.1074C20.6919 17.3718 21 16.4719 21 15.5C21 13.0147 18.9853 11 16.5 11C14.0147 11 12 13.0147 12 15.5C12 17.9853 14.0147 20 16.5 20ZM16.5 18.5C14.8431 18.5 13.5 17.1569 13.5 15.5C13.5 13.8431 14.8431 12.5 16.5 12.5C18.1569 12.5 19.5 13.8431 19.5 15.5C19.5 17.1569 18.1569 18.5 16.5 18.5Z",
            0xE010, "F1 M3.24929 17.5C3.93925 17.5 4.49858 18.0593 4.49858 18.7493C4.49858 19.4393 3.93925 19.9986 3.24929 19.9986C2.55933 19.9986 2 19.4393 2 18.7493C2 18.0593 2.55933 17.5 3.24929 17.5ZM6.75 18H21.25C21.6642 18 22 18.3358 22 18.75C22 19.1297 21.7178 19.4435 21.3518 19.4932L21.25 19.5H6.75C6.33579 19.5 6 19.1642 6 18.75C6 18.3703 6.28215 18.0565 6.64823 18.0068L6.75 18H21.25H6.75ZM3.24929 11C3.93925 11 4.49858 11.5593 4.49858 12.2493C4.49858 12.9393 3.93925 13.4986 3.24929 13.4986C2.55933 13.4986 2 12.9393 2 12.2493C2 11.5593 2.55933 11 3.24929 11ZM6.75 11.5H21.25C21.6642 11.5 22 11.8358 22 12.25C22 12.6297 21.7178 12.9435 21.3518 12.9932L21.25 13H6.75C6.33579 13 6 12.6642 6 12.25C6 11.8703 6.28215 11.5565 6.64823 11.5068L6.75 11.5H21.25H6.75ZM3.24929 4.5C3.93925 4.5 4.49858 5.05933 4.49858 5.74929C4.49858 6.43925 3.93925 6.99858 3.24929 6.99858C2.55933 6.99858 2 6.43925 2 5.74929C2 5.05933 2.55933 4.5 3.24929 4.5ZM6.75 5H21.25C21.6642 5 22 5.33579 22 5.75C22 6.1297 21.7178 6.44349 21.3518 6.49315L21.25 6.5H6.75C6.33579 6.5 6 6.16421 6 5.75C6 5.3703 6.28215 5.05651 6.64823 5.00685L6.75 5H21.25H6.75Z",
            0xE011, "F1 M11 5.5C11 7.26324 9.69615 8.72194 8 8.96456V11.5H14.25C15.4926 11.5 16.5 10.4926 16.5 9.25V8.85506C15.0543 8.42479 14 7.08551 14 5.5C14 3.567 15.567 2 17.5 2C19.433 2 21 3.567 21 5.5C21 7.26324 19.6961 8.72194 18 8.96456V9.25C18 11.3211 16.3211 13 14.25 13H8V15.0354C9.69615 15.2781 11 16.7368 11 18.5C11 20.433 9.433 22 7.5 22C5.567 22 4 20.433 4 18.5C4 16.9145 5.05426 15.5752 6.5 15.1449V8.85506C5.05426 8.42479 4 7.08551 4 5.5C4 3.567 5.567 2 7.5 2C9.433 2 11 3.567 11 5.5ZM7.5 7.5C8.60457 7.5 9.5 6.60457 9.5 5.5C9.5 4.39543 8.60457 3.5 7.5 3.5C6.39543 3.5 5.5 4.39543 5.5 5.5C5.5 6.60457 6.39543 7.5 7.5 7.5ZM17.5 7.5C18.6046 7.5 19.5 6.60457 19.5 5.5C19.5 4.39543 18.6046 3.5 17.5 3.5C16.3954 3.5 15.5 4.39543 15.5 5.5C15.5 6.60457 16.3954 7.5 17.5 7.5ZM9.5 18.5C9.5 17.3954 8.60457 16.5 7.5 16.5C6.39543 16.5 5.5 17.3954 5.5 18.5C5.5 19.6046 6.39543 20.5 7.5 20.5C8.60457 20.5 9.5 19.6046 9.5 18.5Z",
            0xE012, "F1 M10.9869 2.88953C11.0639 2.48254 10.7964 2.09019 10.3894 2.0132C9.98238 1.93622 9.59003 2.20374 9.51305 2.61074L8.49396 7.99815L3.74965 8.00037C3.33544 8.00056 2.99981 8.3365 3 8.75072C3.00019 9.16493 3.33614 9.50056 3.75035 9.50037L8.2102 9.49828L7.26445 14.498L2.74965 14.5001C2.33544 14.5003 1.99981 14.8363 2 15.2505C2.00019 15.6647 2.33614 16.0003 2.75035 16.0001L6.98068 15.9981L6.01302 21.1137C5.93603 21.5207 6.20356 21.9131 6.61055 21.99C7.01755 22.067 7.4099 21.7995 7.48688 21.3925L8.50742 15.9974L13.9814 15.9949L13.0131 21.1137C12.9361 21.5207 13.2036 21.9131 13.6106 21.99C14.0176 22.067 14.41 21.7995 14.4869 21.3925L15.5081 15.9942L20.2503 15.9919C20.6646 15.9917 21.0002 15.6558 21 15.2416C20.9998 14.8274 20.6639 14.4918 20.2496 14.4919L15.7919 14.494L16.7376 9.4943L21.2503 9.49219C21.6646 9.49199 22.0002 9.15605 22 8.74184C21.9998 8.32762 21.6639 7.99199 21.2496 7.99219L17.0214 7.99416L17.987 2.88953C18.064 2.48254 17.7964 2.09019 17.3894 2.0132C16.9824 1.93622 16.5901 2.20374 16.5131 2.61074L15.4946 7.99488L10.0207 7.99744L10.9869 2.88953ZM9.73693 9.49757L15.2109 9.49501L14.2651 14.4947L8.79118 14.4973L9.73693 9.49757Z",
            0xE013, "F1 M7 12.25C7 11.8358 7.33579 11.5 7.75 11.5C8.16421 11.5 8.5 11.8358 8.5 12.25C8.5 12.6642 8.16421 13 7.75 13C7.33579 13 7 12.6642 7 12.25ZM7.75 14.5C7.33579 14.5 7 14.8358 7 15.25C7 15.6642 7.33579 16 7.75 16C8.16421 16 8.5 15.6642 8.5 15.25C8.5 14.8358 8.16421 14.5 7.75 14.5ZM7 18.25C7 17.8358 7.33579 17.5 7.75 17.5C8.16421 17.5 8.5 17.8358 8.5 18.25C8.5 18.6642 8.16421 19 7.75 19C7.33579 19 7 18.6642 7 18.25ZM10.75 11.5C10.3358 11.5 10 11.8358 10 12.25C10 12.6642 10.3358 13 10.75 13H16.25C16.6642 13 17 12.6642 17 12.25C17 11.8358 16.6642 11.5 16.25 11.5H10.75ZM10 15.25C10 14.8358 10.3358 14.5 10.75 14.5H16.25C16.6642 14.5 17 14.8358 17 15.25C17 15.6642 16.6642 16 16.25 16H10.75C10.3358 16 10 15.6642 10 15.25ZM10.75 17.5C10.3358 17.5 10 17.8358 10 18.25C10 18.6642 10.3358 19 10.75 19H16.25C16.6642 19 17 18.6642 17 18.25C17 17.8358 16.6642 17.5 16.25 17.5H10.75ZM19.414 8.414L13.585 2.586C13.2194 2.22035 12.6865 2 12.172 2H6C4.896 2 4 2.896 4 4V20C4 21.104 4.896 22 6 22H18C19.104 22 20 21.104 20 20V9.828C20 9.298 19.789 8.789 19.414 8.414ZM18.5 20C18.5 20.275 18.276 20.5 18 20.5H6C5.724 20.5 5.5 20.275 5.5 20V4C5.5 3.725 5.724 3.5 6 3.5H12V8C12 9.104 12.896 10 14 10H18.5V20ZM13.5 4.621L17.378 8.5H14C13.724 8.5 13.5 8.275 13.5 8V4.621Z",
            0xE014, "F1 M4 6C4 5.30945 4.3153 4.70664 4.77423 4.22025C5.2294 3.73784 5.85301 3.33745 6.56668 3.01752C7.99575 2.3769 9.91738 2 12 2C14.0826 2 16.0042 2.3769 17.4333 3.01752C18.147 3.33745 18.7706 3.73784 19.2258 4.22025C19.6847 4.70664 20 5.30945 20 6V18C20 18.6906 19.6847 19.2934 19.2258 19.7798C18.7706 20.2622 18.147 20.6626 17.4333 20.9825C16.0042 21.6231 14.0826 22 12 22C9.91738 22 7.99575 21.6231 6.56668 20.9825C5.85301 20.6626 5.2294 20.2622 4.77423 19.7798C4.3153 19.2934 4 18.6906 4 18V6ZM5.5 6C5.5 6.20691 5.59044 6.45909 5.86525 6.75034C6.14382 7.04559 6.58195 7.3455 7.18027 7.61372C8.37519 8.14937 10.0786 8.5 12 8.5C13.9214 8.5 15.6248 8.14937 16.8197 7.61372C17.418 7.3455 17.8562 7.04559 18.1348 6.75034C18.4096 6.45909 18.5 6.20691 18.5 6C18.5 5.79309 18.4096 5.54091 18.1348 5.24966C17.8562 4.95441 17.418 4.65449 16.8197 4.38628C15.6248 3.85063 13.9214 3.5 12 3.5C10.0786 3.5 8.37519 3.85063 7.18027 4.38628C6.58195 4.65449 6.14382 4.95441 5.86525 5.24966C5.59044 5.54091 5.5 5.79309 5.5 6ZM18.5 8.39242C18.1791 8.61282 17.8194 8.80942 17.4333 8.98248C16.0042 9.6231 14.0826 10 12 10C9.91738 10 7.99575 9.6231 6.56668 8.98248C6.18063 8.80942 5.82094 8.61282 5.5 8.39242V18C5.5 18.2069 5.59044 18.4591 5.86525 18.7503C6.14382 19.0456 6.58195 19.3455 7.18027 19.6137C8.37519 20.1494 10.0786 20.5 12 20.5C13.9214 20.5 15.6248 20.1494 16.8197 19.6137C17.418 19.3455 17.8562 19.0456 18.1348 18.7503C18.4096 18.4591 18.5 18.2069 18.5 18V8.39242Z",
            0xE015, "F1 M7.42505 2.83052C7.60245 2.33254 8.07392 2 8.60256 2H15.0562C15.9094 2 16.5118 2.83587 16.242 3.64528L14.7905 8H18.7492C19.8534 8 20.4153 9.32683 19.647 10.1198L8.586 21.536C7.53226 22.6236 5.71405 21.6422 6.04495 20.1645L7.31418 14.4964L5.74573 14.4904C4.53898 14.4858 3.69895 13.2899 4.10392 12.1532L7.42505 2.83052ZM8.77889 3.5L5.51693 12.6565C5.45908 12.8189 5.57909 12.9898 5.75148 12.9904L8.25277 13C8.47997 13.0009 8.69453 13.1047 8.83621 13.2823C8.97789 13.4599 9.03142 13.6922 8.98177 13.9139L7.50871 20.4923L18.1589 9.5H13.7499C13.5088 9.5 13.2824 9.38411 13.1415 9.18853C13.0005 8.99296 12.9622 8.74154 13.0384 8.51283L14.7093 3.5H8.77889Z",
            0xE016, "F1 M3 5.75C3 4.23122 4.23122 3 5.75 3H15.7145C16.5764 3 17.4031 3.34241 18.0126 3.9519L20.0481 5.98744C20.6576 6.59693 21 7.42358 21 8.28553V18.25C21 19.7688 19.7688 21 18.25 21H5.75C4.23122 21 3 19.7688 3 18.25V5.75ZM5.75 4.5C5.05964 4.5 4.5 5.05964 4.5 5.75V18.25C4.5 18.9404 5.05964 19.5 5.75 19.5H6V14.25C6 13.0074 7.00736 12 8.25 12H15.75C16.9926 12 18 13.0074 18 14.25V19.5H18.25C18.9404 19.5 19.5 18.9404 19.5 18.25V8.28553C19.5 7.8214 19.3156 7.37629 18.9874 7.0481L16.9519 5.01256C16.6918 4.75246 16.3582 4.58269 16 4.52344V7.25C16 8.49264 14.9926 9.5 13.75 9.5H9.25C8.00736 9.5 7 8.49264 7 7.25V4.5H5.75ZM16.5 19.5V14.25C16.5 13.8358 16.1642 13.5 15.75 13.5H8.25C7.83579 13.5 7.5 13.8358 7.5 14.25V19.5H16.5ZM8.5 4.5V7.25C8.5 7.66421 8.83579 8 9.25 8H13.75C14.1642 8 14.5 7.66421 14.5 7.25V4.5H8.5Z",
            0xE017, "F1 M8.75 14.5C10.2861 14.5 11.5738 15.5656 11.9131 16.998L21.25 17C21.6642 17 22 17.3358 22 17.75C22 18.1297 21.7176 18.4435 21.3516 18.4932L21.25 18.5L11.9131 18.501C11.5742 19.9339 10.2865 21 8.75 21C7.21354 21 5.92583 19.9339 5.58691 18.501L2.75 18.5C2.33579 18.5 2 18.1642 2 17.75C2 17.3703 2.28236 17.0565 2.64844 17.0068L2.75 17L5.58691 16.999C5.92583 15.5661 7.21354 14.5 8.75 14.5ZM8.75 16C7.7835 16 7 16.7835 7 17.75C7 18.7165 7.7835 19.5 8.75 19.5C9.7165 19.5 10.5 18.7165 10.5 17.75C10.5 16.7835 9.7165 16 8.75 16ZM15.25 3C16.7865 3 18.0742 4.06613 18.4131 5.49902L21.25 5.5C21.6642 5.5 22 5.83579 22 6.25C22 6.6297 21.7176 6.9435 21.3516 6.99316L21.25 7L18.4131 7.00098C18.0742 8.43387 16.7865 9.5 15.25 9.5C13.7135 9.5 12.4258 8.43387 12.0869 7.00098L2.75 7C2.33579 7 2 6.66421 2 6.25C2 5.8703 2.28236 5.5565 2.64844 5.50684L2.75 5.5L12.0869 5.49805C12.4262 4.06562 13.7139 3 15.25 3ZM15.25 4.5C14.2836 4.5 13.5002 5.2837 13.5 6.25C13.5 7.2165 14.2835 8 15.25 8C16.2165 8 17 7.2165 17 6.25C16.9998 5.2837 16.2164 4.5 15.25 4.5Z",
            0xE00F, "F1 M7.75 9.25C8.30228 9.25 8.75 8.80228 8.75 8.25C8.75 7.69772 8.30228 7.25 7.75 7.25C7.19772 7.25 6.75 7.69772 6.75 8.25C6.75 8.80228 7.19772 9.25 7.75 9.25ZM11.25 7.5C10.8358 7.5 10.5 7.83579 10.5 8.25C10.5 8.66421 10.8358 9 11.25 9H16.75C17.1642 9 17.5 8.66421 17.5 8.25C17.5 7.83579 17.1642 7.5 16.75 7.5H11.25ZM11.2501 11.25C10.8358 11.25 10.5001 11.5858 10.5001 12C10.5001 12.4142 10.8358 12.75 11.2501 12.75H16.7499C17.1642 12.75 17.4999 12.4142 17.4999 12C17.4999 11.5858 17.1642 11.25 16.7499 11.25H11.2501ZM10.5001 15.75C10.5001 15.3358 10.8358 15 11.2501 15H16.7499C17.1642 15 17.4999 15.3358 17.4999 15.75C17.4999 16.1642 17.1642 16.5 16.7499 16.5H11.2501C10.8358 16.5 10.5001 16.1642 10.5001 15.75ZM8.75 12C8.75 12.5523 8.30228 13 7.75 13C7.19772 13 6.75 12.5523 6.75 12C6.75 11.4477 7.19772 11 7.75 11C8.30228 11 8.75 11.4477 8.75 12ZM7.75 16.75C8.30228 16.75 8.75 16.3023 8.75 15.75C8.75 15.1977 8.30228 14.75 7.75 14.75C7.19772 14.75 6.75 15.1977 6.75 15.75C6.75 16.3023 7.19772 16.75 7.75 16.75ZM6.25 3C4.45507 3 3 4.45507 3 6.25V17.75C3 19.5449 4.45507 21 6.25 21H17.75C19.5449 21 21 19.5449 21 17.75V6.25C21 4.45507 19.5449 3 17.75 3H6.25ZM4.5 6.25C4.5 5.2835 5.2835 4.5 6.25 4.5H17.75C18.7165 4.5 19.5 5.2835 19.5 6.25V17.75C19.5 18.7165 18.7165 19.5 17.75 19.5H6.25C5.2835 19.5 4.5 18.7165 4.5 17.75V6.25Z",
            0xE00E, "F1 M11.9982 1.99805C13.2019 1.99805 14.3559 2.21067 15.4248 2.60042L14.231 3.79427C13.5195 3.60112 12.7709 3.49805 11.9982 3.49805C7.30261 3.49805 3.49609 7.30457 3.49609 12.0001C3.49609 16.6957 7.30261 20.5022 11.9982 20.5022C16.6938 20.5022 20.5003 16.6957 20.5003 12.0001C20.5003 11.2285 20.3975 10.4809 20.2049 9.77023L21.3989 8.57623C21.788 9.64434 22.0003 10.7975 22.0003 12.0001C22.0003 17.5242 17.5222 22.0022 11.9982 22.0022C6.47419 22.0022 1.99609 17.5242 1.99609 12.0001C1.99609 6.47614 6.47419 1.99805 11.9982 1.99805ZM11.9982 6.00015C12.5168 6.00015 13.02 6.06595 13.5 6.18966L13.5001 7.75689C13.0304 7.59063 12.5248 7.50015 11.9982 7.50015C9.51289 7.50015 7.49817 9.51487 7.49817 12.0002C7.49817 14.4854 9.51289 16.5002 11.9982 16.5002C14.4834 16.5002 16.4982 14.4854 16.4982 12.0002C16.4982 11.4742 16.4079 10.9693 16.2421 10.5002L17.8091 10.5002C17.9325 10.9796 17.9982 11.4822 17.9982 12.0002C17.9982 15.3139 15.3119 18.0002 11.9982 18.0002C8.68446 18.0002 5.99817 15.3139 5.99817 12.0002C5.99817 8.68644 8.68446 6.00015 11.9982 6.00015ZM13.9982 12.0002C13.9982 13.1047 13.1027 14.0002 11.9982 14.0002C10.8936 14.0002 9.99817 13.1047 9.99817 12.0002C9.99817 10.8956 10.8936 10.0002 11.9982 10.0002C12.2758 10.0002 12.5402 10.0567 12.7805 10.159L14.5001 8.43939L14.5 5.25019C14.5 5.05128 14.579 4.86051 14.7197 4.71985L17.2196 2.21978C17.4341 2.00528 17.7567 1.9411 18.0369 2.05719C18.3172 2.17327 18.4999 2.44675 18.4999 2.7501V5.50012L21.2501 5.50017C21.5535 5.50018 21.827 5.68291 21.943 5.96317C22.0591 6.24343 21.995 6.56601 21.7805 6.78051L19.2804 9.2805C19.1397 9.42115 18.949 9.50016 18.7501 9.50016L15.5607 9.50017L13.8405 11.2204C13.942 11.46 13.9982 11.7235 13.9982 12.0002ZM18.4394 8.00017L19.4395 7.00014L17.7499 7.00011C17.3357 7.0001 16.9999 6.66432 16.9999 6.25011V4.56082L16 5.5608L16.0001 7.94121C16.0104 7.95042 16.0205 7.95996 16.0303 7.96983C16.0402 7.97974 16.0498 7.98986 16.059 8.00017L18.4394 8.00017Z", ; Fluent Target Arrow 24 Regular（MIT）
            0xE024, "F1 " RmtMonitorIcons.Geometry("variable"),
            0xE00D, "F1 M3.2533 2.93027C3.29183 2.51786 3.65739 2.21477 4.0698 2.2533L7.81487 2.60321C10.4674 2.86629 13.0078 3.18295 15.0931 3.54211C17.1396 3.89458 18.8569 4.30442 19.7809 4.79205C20.0179 4.91711 20.26 5.07587 20.4425 5.28418C20.6346 5.50358 20.805 5.83602 20.7333 6.24139C20.6675 6.61326 20.4257 6.87325 20.2124 7.04108C19.9907 7.21554 19.7093 7.36263 19.3952 7.49274C18.1608 8.00422 15.8004 8.49799 12.0669 8.98635C9.68715 9.29762 8.17168 9.60069 7.30854 9.8752C7.3337 9.88296 7.35958 9.89079 7.38618 9.89868C7.79685 10.0204 8.31975 10.1393 8.93365 10.2521C10.1601 10.4773 11.7019 10.6697 13.3376 10.816C14.5778 10.927 15.9045 11.1028 17.0345 11.3262C17.599 11.4378 18.1254 11.5634 18.5725 11.7024C19.0036 11.8364 19.421 12.0006 19.7252 12.2114C19.8759 12.3158 20.0601 12.4729 20.179 12.7007C20.3167 12.9644 20.3422 13.2808 20.2082 13.5812C20.0928 13.8398 19.8909 14.0147 19.7192 14.1308C19.5387 14.2528 19.3222 14.3562 19.085 14.4476C18.1584 14.8047 16.4814 15.1389 13.8476 15.4533C11.2304 15.7658 9.63138 16.164 8.73798 16.5695C8.28977 16.773 8.08787 16.9481 8.00792 17.0529C7.95876 17.1173 7.96472 17.1357 7.96925 17.1497L7.97062 17.1543C7.98609 17.2138 8.05207 17.3475 8.25832 17.545C8.45682 17.7351 8.73792 17.9392 9.09014 18.1473C9.79199 18.5621 10.6915 18.9438 11.5555 19.2395L14.802 20.286C15.1962 20.4131 15.4128 20.8357 15.2857 21.2299C15.1586 21.6241 14.736 21.8407 14.3418 21.7136L11.0764 20.6611C10.1531 20.3454 9.1483 19.924 8.32702 19.4387C7.91685 19.1963 7.53111 18.9255 7.22083 18.6283C6.91832 18.3386 6.63359 17.9726 6.51895 17.5319C6.39274 17.0466 6.49659 16.5607 6.81558 16.1428C7.1092 15.7581 7.56398 15.4551 8.11806 15.2036C9.22925 14.6993 11.0173 14.2806 13.6698 13.9639C15.9565 13.6909 17.3938 13.4147 18.2129 13.162C18.1852 13.153 18.1566 13.1439 18.1272 13.1347C17.7479 13.0168 17.2771 12.9031 16.7436 12.7977C15.6776 12.5869 14.4051 12.4175 13.2039 12.31C11.5417 12.1613 9.95042 11.9639 8.66266 11.7274C8.01946 11.6092 7.44 11.4792 6.9598 11.3368C6.49893 11.2001 6.05952 11.0326 5.74828 10.8118C5.59401 10.7023 5.39759 10.5289 5.28763 10.2697C5.15791 9.96394 5.19075 9.63917 5.3477 9.36881C5.48199 9.13749 5.68612 8.97877 5.8637 8.8689C6.05114 8.75292 6.27542 8.6512 6.52433 8.55879C7.50067 8.19632 9.22868 7.84484 11.8723 7.49904C15.6205 7.00876 17.7938 6.53264 18.8211 6.107C18.8665 6.08817 18.9084 6.06996 18.9469 6.05244C18.2151 5.71225 16.7872 5.35594 14.8385 5.02032C12.8024 4.66963 10.3016 4.35723 7.66896 4.09609L3.93027 3.74678C3.51786 3.70825 3.21477 3.34268 3.2533 2.93027Z",
            0xE8EE, "F1M20.819,6.79C20.941,6.79 21.043,6.815 21.125,6.865 21.208,6.915 21.288,6.983 21.367,7.069 21.632,7.377 21.867,7.732 22.071,8.133 22.275,8.534 22.445,8.955 22.581,9.395 22.717,9.835 22.821,10.279 22.893,10.727 22.964,11.175 23,11.599 23,12 23,12.759 22.902,13.488 22.705,14.186 22.508,14.884 22.23,15.54 21.872,16.152 21.514,16.764 21.084,17.321 20.583,17.822 20.082,18.324 19.527,18.755 18.918,19.117 18.309,19.478 17.652,19.758 16.947,19.955 16.241,20.152 15.509,20.25 14.75,20.25L7.478,20.25 9.046,21.829C9.182,21.965 9.25,22.126 9.25,22.312 9.25,22.499 9.182,22.66 9.046,22.796 8.91,22.932 8.749,23 8.562,23 8.376,23 8.215,22.932 8.079,22.796L5.329,20.046C5.193,19.91 5.125,19.749 5.125,19.562 5.125,19.376 5.193,19.215 5.329,19.079L8.079,16.329C8.215,16.193 8.376,16.125 8.562,16.125 8.749,16.125 8.91,16.193 9.046,16.329 9.182,16.465 9.25,16.626 9.25,16.812 9.25,16.999 9.182,17.16 9.046,17.296L7.478,18.875 14.75,18.875C15.702,18.875 16.596,18.696 17.43,18.338 18.264,17.98 18.993,17.489 19.616,16.866 20.239,16.243 20.73,15.514 21.088,14.68 21.446,13.846 21.625,12.952 21.625,12 21.625,11.592 21.596,11.212 21.539,10.861 21.482,10.51 21.396,10.17 21.281,9.841 21.167,9.511 21.025,9.189 20.857,8.874 20.689,8.559 20.493,8.233 20.271,7.896 20.221,7.818 20.186,7.753 20.164,7.703 20.143,7.653 20.132,7.581 20.132,7.488 20.132,7.302 20.198,7.139 20.331,7 20.463,6.86 20.626,6.79 20.819,6.79z M15.438,1C15.624,1,15.785,1.068,15.921,1.204L18.671,3.954C18.807,4.09 18.875,4.251 18.875,4.438 18.875,4.624 18.807,4.785 18.671,4.921L15.921,7.671C15.785,7.807 15.624,7.875 15.438,7.875 15.251,7.875 15.09,7.807 14.954,7.671 14.818,7.535 14.75,7.374 14.75,7.188 14.75,7.001 14.818,6.84 14.954,6.704L16.533,5.125 9.25,5.125C8.298,5.125 7.404,5.304 6.57,5.662 5.736,6.02 5.007,6.511 4.384,7.134 3.761,7.757 3.27,8.486 2.912,9.32 2.554,10.154 2.375,11.048 2.375,12 2.375,12.58 2.45,13.162 2.601,13.746 2.751,14.329 2.973,14.875 3.267,15.384 3.31,15.463 3.365,15.549 3.433,15.642 3.501,15.735 3.567,15.831 3.632,15.932 3.696,16.032 3.752,16.132 3.798,16.232 3.845,16.333 3.868,16.426 3.868,16.512 3.868,16.698 3.8,16.859 3.664,16.995 3.528,17.131 3.367,17.199 3.181,17.199 3.059,17.199 2.957,17.174 2.875,17.124 2.792,17.074 2.712,17.006 2.633,16.92 2.368,16.612 2.133,16.257 1.929,15.856 1.725,15.455 1.555,15.036 1.419,14.6 1.283,14.163 1.179,13.721 1.107,13.273 1.036,12.825 1,12.401 1,12 1,11.248 1.098,10.521 1.295,9.819 1.492,9.118 1.77,8.46 2.128,7.848 2.486,7.236 2.916,6.679 3.417,6.178 3.918,5.676 4.473,5.245 5.082,4.883 5.691,4.522 6.348,4.242 7.053,4.045 7.759,3.848 8.491,3.75 9.25,3.75L16.533,3.75 14.954,2.171C14.818,2.035 14.75,1.874 14.75,1.688 14.75,1.501 14.818,1.34 14.954,1.204 15.09,1.068 15.251,1 15.438,1z",
            0xE00C, "F1 M5 4.75C5 4.33579 5.33579 4 5.75 4H18.25C18.6642 4 19 4.33579 19 4.75V6.75C19 7.16421 18.6642 7.5 18.25 7.5C17.8358 7.5 17.5 7.16421 17.5 6.75V5.5H12.75L12.75 18.5H14.25C14.6642 18.5 15 18.8358 15 19.25C15 19.6642 14.6642 20 14.25 20H9.75C9.33579 20 9 19.6642 9 19.25C9 18.8358 9.33579 18.5 9.75 18.5H11.25L11.25 5.5H6.5V6.75C6.5 7.16421 6.16421 7.5 5.75 7.5C5.33579 7.5 5 7.16421 5 6.75V4.75Z",
            0xE00B, "F1 M5.25 3.5C4.2835 3.5 3.5 4.2835 3.5 5.25V8.25C3.5 8.66421 3.16421 9 2.75 9C2.33579 9 2 8.66421 2 8.25V5.25C2 3.45507 3.45507 2 5.25 2H8.25C8.66421 2 9 2.33579 9 2.75C9 3.16421 8.66421 3.5 8.25 3.5H5.25ZM5.25 20.5C4.2835 20.5 3.5 19.7165 3.5 18.75V15.75C3.5 15.3358 3.16421 15 2.75 15C2.33579 15 2 15.3358 2 15.75V18.75C2 20.5449 3.45507 22 5.25 22H8.25C8.66421 22 9 21.6642 9 21.25C9 20.8358 8.66421 20.5 8.25 20.5H5.25ZM20.5 5.25C20.5 4.2835 19.7165 3.5 18.75 3.5H15.75C15.3358 3.5 15 3.16421 15 2.75C15 2.33579 15.3358 2 15.75 2H18.75C20.5449 2 22 3.45507 22 5.25V8.25C22 8.66421 21.6642 9 21.25 9C20.8358 9 20.5 8.66421 20.5 8.25V5.25ZM18.75 20.5C19.7165 20.5 20.5 19.7165 20.5 18.75V15.75C20.5 15.3358 20.8358 15 21.25 15C21.6642 15 22 15.3358 22 15.75V18.75C22 20.5449 20.5449 22 18.75 22H15.75C15.3358 22 15 21.6642 15 21.25C15 20.8358 15.3358 20.5 15.75 20.5H18.75ZM7.75 7C7.33579 7 7 7.33579 7 7.75C7 8.16421 7.33579 8.5 7.75 8.5H16.25C16.6642 8.5 17 8.16421 17 7.75C17 7.33579 16.6642 7 16.25 7H7.75ZM7 11.75C7 11.3358 7.33579 11 7.75 11H16.25C16.6642 11 17 11.3358 17 11.75C17 12.1642 16.6642 12.5 16.25 12.5H7.75C7.33579 12.5 7 12.1642 7 11.75ZM7.75 15C7.33579 15 7 15.3358 7 15.75C7 16.1642 7.33579 16.5 7.75 16.5H12.25C12.6642 16.5 13 16.1642 13 15.75C13 15.3358 12.6642 15 12.25 15H7.75Z",
            0xE021, "M2,5 V19 M22,5 V19 M5,12 H19 M9,8 L5,12 L9,16 M15,8 L19,12 L15,16",
            0xE022, "M5,2 H19 M5,22 H19 M12,5 V19 M8,9 L12,5 L16,9 M8,15 L12,19 L16,15",
            0xE023, "M15,12 A6.5,6.5 0 1 1 2,12 A6.5,6.5 0 1 1 15,12 M22,12 A6.5,6.5 0 1 1 9,12 A6.5,6.5 0 1 1 22,12",
            0xE001, "M5,3 H19 L23,9 H1 Z M3,13 H21 M3,17 H21 M3,21 H21",
            0xE002, "M8,8 L12,2 L16,8 Z M2,16 A4,4 0 1 0 10,16 A4,4 0 1 0 2,16 M16,12 H22 V20 H16 Z",
            0xE050, "M4 8V4h16v4M12 4v16M8 20h8", ; 标题
            0xE051, "M4 5h16M4 10h16M4 15h16M4 20h10", ; 问题描述|需求描述
            0xE052, "M20 11L11 20a6 6 0 0 1-8-9l9-9a4 4 0 0 1 6 6L9 17a2 2 0 0 1-3-3l8-8", ; 附件
            0xE053, "M3 6h5m4 0h9M8 6a2 2 0 1 0 4 0 2 2 0 1 0-4 0M3 17h10m4 0h4m-8 0a2 2 0 1 0 4 0 2 2 0 1 0-4 0", ; 附上当前配置
            0xE054, "M10 4a2.3 2.3 0 0 1 4 0l8 14q1 3-2 3H4q-3 0-2-3zM12 9v5m0 3v.2", ; 报错与诊断
            0xE055, "M6 11a6 6 0 0 1 12 0v4a6 6 0 0 1-12 0zM8 6L5 3m11 3 3-3M6 10h12M12 14v7M3 7l3 3M2 14h4M3 20l3-3M21 7l-3 3M22 14h-4M21 20l-3-3", ; Bug 反馈
            0xE056, "M9 17c0-4-4-4-4-9a7 7 0 0 1 14 0c0 5-4 5-4 9zM10 21h4", ; 需求建议
            ; Microsoft Fluent UI System Icons / 24 Regular，许可见 Docs/Licenses/Fluent-System-Icons.txt。
            0xE060, "F1 M7.75 5.25c0-.79.54-1.25 1-1.25s1 .46 1 1.25-.54 1.25-1 1.25-1-.46-1-1.25m1-2.75c-1.47 0-2.5 1.33-2.5 2.75S7.28 8 8.75 8s2.5-1.33 2.5-2.75-1.03-2.75-2.5-2.75m-5.25 5c-.46 0-1 .46-1 1.25S3.04 10 3.5 10s1-.46 1-1.25-.54-1.25-1-1.25M1 8.75C1 7.33 2.03 6 3.5 6S6 7.33 6 8.75 4.97 11.5 3.5 11.5 1 10.17 1 8.75m11 2.75A5.5 5.5 0 0 0 6.5 17c0 .76.38 1.36 1.04 1.8.67.45 1.6.7 2.54.7h3.84c.94 0 1.87-.25 2.54-.7A2.1 2.1 0 0 0 17.5 17a5.5 5.5 0 0 0-5.5-5.5M5 17a7 7 0 1 1 14 0 3.6 3.6 0 0 1-1.7 3.04c-.96.65-2.2.96-3.38.96h-3.84a6 6 0 0 1-3.38-.96A3.6 3.6 0 0 1 5 17M15.25 4c-.46 0-1 .46-1 1.25s.54 1.25 1 1.25 1-.46 1-1.25-.54-1.25-1-1.25m-2.5 1.25c0-1.42 1.03-2.75 2.5-2.75s2.5 1.33 2.5 2.75S16.72 8 15.25 8s-2.5-1.33-2.5-2.75m6.75 3.5c0-.79.54-1.25 1-1.25s1 .46 1 1.25-.54 1.25-1 1.25-1-.46-1-1.25m1-2.75C19.03 6 18 7.33 18 8.75s1.03 2.75 2.5 2.75S23 10.17 23 8.75 21.97 6 20.5 6", ; ic_fluent_animal_paw_print_24_regular
            0xE061, "F1 M6.25 4.5c-.97 0-1.75.78-1.75 1.75v1.5a.75.75 0 0 1-1.5 0v-1.5C3 4.45 4.46 3 6.25 3h1.5a.75.75 0 0 1 0 1.5zM19.5 6.25c0-.97-.78-1.75-1.75-1.75h-1.5a.75.75 0 0 1 0-1.5h1.5C19.55 3 21 4.46 21 6.25v1.5a.75.75 0 0 1-1.5 0zm0 11.5c0 .97-.78 1.75-1.75 1.75h-1.5a.75.75 0 0 0 0 1.5h1.5c1.8 0 3.25-1.46 3.25-3.25v-1.5a.75.75 0 0 0-1.5 0zm-15 0c0 .97.78 1.75 1.75 1.75h1.5a.75.75 0 0 1 0 1.5h-1.5A3.25 3.25 0 0 1 3 17.75v-1.5a.75.75 0 0 1 1.5 0zM8.25 6C7.01 6 6 7 6 8.25v7.5C6 16.99 7 18 8.25 18h7.5c1.24 0 2.25-1 2.25-2.25v-7.5C18 7.01 17 6 15.75 6zM7.5 8.25c0-.41.34-.75.75-.75h7.5c.41 0 .75.34.75.75v7.5c0 .41-.34.75-.75.75h-7.5a.75.75 0 0 1-.75-.75z", ; resize_large
            0xE062, "F1 M8.5 3.75a.75.75 0 0 0-1.5 0v2.5c0 .41-.34.75-.75.75h-2.5a.75.75 0 0 0 0 1.5h2.5c1.24 0 2.25-1 2.25-2.25zm0 16.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 0-.75-.75h-2.5a.75.75 0 0 1 0-1.5h2.5c1.24 0 2.25 1 2.25 2.25zM16.25 3a.75.75 0 0 0-.75.75v2.5c0 1.24 1 2.25 2.25 2.25h2.5a.75.75 0 0 0 0-1.5h-2.5a.75.75 0 0 1-.75-.75v-2.5a.75.75 0 0 0-.75-.75m-.75 17.25a.75.75 0 0 0 1.5 0v-2.5c0-.41.34-.75.75-.75h2.5a.75.75 0 0 0 0-1.5h-2.5c-1.24 0-2.25 1-2.25 2.25z", ; full_screen_minimize
            0xE063, "F1 M22 7.25C22 5.45 20.54 4 18.75 4H5.25A3.25 3.25 0 0 0 2 7.25v9.5C2 18.55 3.46 20 5.25 20h13.5c1.8 0 3.25-1.46 3.25-3.25zM14.5 5.5v13H5.25c-.97 0-1.75-.78-1.75-1.75v-9.5c0-.97.78-1.75 1.75-1.75zm1.5 0h2.75c.97 0 1.75.78 1.75 1.75v9.5c0 .97-.78 1.75-1.75 1.75H16z", ; panel_right
            0xE064, "F1 M12 2a10 10 0 1 1-4.59 18.89L3.6 21.96a1.25 1.25 0 0 1-1.54-1.54l1.06-3.83A10 10 0 0 1 12 2m0 1.5a8.5 8.5 0 0 0-7.43 12.64l.15.27-1.1 3.98 3.98-1.11.27.15A8.5 8.5 0 1 0 12 3.5M8.75 13h4.5a.75.75 0 0 1 .1 1.5h-4.6a.75.75 0 0 1-.1-1.5zh4.5zm0-3.5h6.5a.75.75 0 0 1 .1 1.5h-6.6a.75.75 0 0 1-.1-1.5zh6.5z", ; chat
            0xE065, "F1 M11 17.5q.02 1.66.75 3.03v.72a.75.75 0 0 1-1.5.1v-2.37A6.75 6.75 0 0 1 4 12.48v-.73a.75.75 0 0 1 1.5-.1v.6a5.25 5.25 0 0 0 5.03 5.25H11M15 6v5.5a7 7 0 0 0-1.53.9q.03-.2.03-.4V6a2.5 2.5 0 0 0-5 0v6a2.5 2.5 0 0 0 3.3 2.37q-.42.76-.63 1.63H11a4 4 0 0 1-4-4V6a4 4 0 1 1 8 0m8 11.5a5.5 5.5 0 1 0-11 0 5.5 5.5 0 0 0 11 0m-6.99-3c.21 0 .4.14.46.34L17.53 18l1-2.68a.5.5 0 0 1 .92-.04L20.3 17H21a.5.5 0 0 1 0 1h-1a.5.5 0 0 1-.45-.28l-.48-.97-1.1 2.93a.5.5 0 0 1-.94-.02l-1.07-3.2-.5 1.23A.5.5 0 0 1 15 18h-1a.5.5 0 0 1 0-1h.66l.88-2.19a.5.5 0 0 1 .47-.31", ; mic_pulse
            0xE066, "F1 M21.75 12.75c.41 0 .75.34.75.75a6 6 0 0 1-5.25 5.95v1.8a.75.75 0 0 1-1.5 0v-1.8a6 6 0 0 1-5.25-5.95.75.75 0 0 1 1.5 0 4.5 4.5 0 0 0 9 0c0-.41.34-.75.75-.75M10 2c2.1 0 4 .8 5.43 2.13q-.83.2-1.51.68a6.5 6.5 0 0 0-9.67 8.2q.12.26.06.54l-.72 2.86 2.86-.72.14-.02q.2 0 .4.09 1.36.72 3.01.74h.17a7 7 0 0 0 .9 1.43 8 8 0 0 1-4.52-.72l-3 .75c-.91.23-1.74-.6-1.51-1.51l.75-3A8 8 0 0 1 10 2m6.5 3A3.5 3.5 0 0 1 20 8.5v5a3.5 3.5 0 0 1-7 0v-5A3.5 3.5 0 0 1 16.5 5m0 1.5a2 2 0 0 0-2 2v5a2 2 0 0 0 4 0v-5a2 2 0 0 0-2-2", ; microphone_chat
            0xE067, "F1 M10.5 8.25a.75.75 0 0 0-1.5 0v7.5a.75.75 0 0 0 1.5 0zm4.5 0a.75.75 0 0 0-1.5 0v7.5a.75.75 0 0 0 1.5 0zM12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20M3.5 12a8.5 8.5 0 1 1 17 0 8.5 8.5 0 0 1-17 0", ; pause_circle
            0xE068, "F1 M12 5a8.5 8.5 0 1 1 0 17 8.5 8.5 0 0 1 0-17m0 1.5a7 7 0 1 0 0 14 7 7 0 0 0 0-14M12 8c.38 0 .7.28.74.65l.01.1v4.5a.75.75 0 0 1-1.5.1v-4.6c0-.41.34-.75.75-.75m7.15-2.89.08.06 1.16.97a.75.75 0 0 1-.88 1.21l-.08-.06-1.16-.96a.75.75 0 0 1 .88-1.22m-4.9-2.61a.75.75 0 0 1 .1 1.5h-4.6a.75.75 0 0 1-.1-1.5h4.6", ; timer
            0xE069, "F1 M15 4.25a1.25 1.25 0 0 0-2.08-.93L8.42 7.3a.8.8 0 0 1-.49.19H4.25C3.01 7.5 2 8.5 2 9.75v4.5c0 1.24 1 2.25 2.25 2.25h3.68q.28 0 .5.19l4.49 3.99c.8.72 2.08.14 2.08-.93zM9.42 8.43l4.08-3.62v14.38l-4.08-3.63A2.3 2.3 0 0 0 7.93 15H4.25a.75.75 0 0 1-.75-.75v-4.5c0-.42.34-.75.75-.75h3.68c.55 0 1.08-.2 1.5-.57M19 5.9a.75.75 0 0 1 1.05.15 10 10 0 0 1 0 11.9.75.75 0 1 1-1.2-.9 8.5 8.5 0 0 0 0-10.1.75.75 0 0 1 .15-1.05m-1.85 2.47a.75.75 0 0 1 1.02.3 7 7 0 0 1 0 6.66.75.75 0 0 1-1.32-.72 5.5 5.5 0 0 0 0-5.22.75.75 0 0 1 .3-1.02", ; speaker_2
            0xE06A, "F1 M17.5 12a5.5 5.5 0 1 1 0 11 5.5 5.5 0 0 1 0-11M4.75 11c.38 0 .7.28.74.65l.01.1v.5a5.25 5.25 0 0 0 5.03 5.25H11q.02 1.66.75 3.03v.72a.75.75 0 0 1-1.5.1v-2.37A6.75 6.75 0 0 1 4 12.48v-.73c0-.41.34-.75.75-.75m9.75 7a.5.5 0 0 0-.5.5v2a.5.5 0 0 0 1 0v-.55a3.5 3.5 0 0 0 5.17-.2.5.5 0 1 0-.76-.64A2.5 2.5 0 0 1 15.5 19h1a.5.5 0 0 0 0-1zm6-4a.5.5 0 0 0-.5.5v.55a3.5 3.5 0 0 0-5.34.4.5.5 0 0 0 .81.59A2.5 2.5 0 0 1 19.5 16h-1a.5.5 0 0 0 0 1h2a.5.5 0 0 0 .5-.5v-2a.5.5 0 0 0-.5-.5M11 2a4 4 0 0 1 4 4v5.5a7 7 0 0 0-1.54.9q.04-.2.04-.4V6a2.5 2.5 0 0 0-5 0v6a2.5 2.5 0 0 0 3.3 2.36q-.41.77-.62 1.64A4 4 0 0 1 7 12V6a4 4 0 0 1 4-4", ; mic_sync
            0xE06B, "F1 M6.54 5.48a8.5 8.5 0 0 1 4.71-1.95v1.72a.75.75 0 0 0 1.5 0V3.53a8.5 8.5 0 0 1 7.74 7.97h-1.74a.75.75 0 0 0 0 1.5h1.7a8.5 8.5 0 0 1-3.17 5.67.75.75 0 0 0 .94 1.16A10 10 0 0 0 22 12a10 10 0 1 0-16.23 7.83.75.75 0 0 0 .96-1.16A8.7 8.7 0 0 1 3.56 13h1.69a.75.75 0 0 0 0-1.5H3.51c.11-1.88.84-3.6 1.97-4.96l1.24 1.24a.75.75 0 0 0 1.06-1.06zm10.22 1.15a.65.65 0 0 0-.8.02l-.23.18-4.21 3.6-1.1 1.05c-.66.8-.52 1.98.3 2.62s2.03.5 2.68-.3q.14-.19.32-.5l.46-.8a153 153 0 0 0 2.62-4.85l.13-.24a.6.6 0 0 0-.17-.78", ; top_speed
            0xE057, "M4 3h16v18H4zM8 8h8M8 12h8M8 16h4", ; 插入模板
            0xE058, "M7 18H6a5 5 0 0 1-1-10 7 7 0 0 1 14 1 4.5 4.5 0 0 1-1 9h-1M12 21V10m-4 4 4-4 4 4", ; 选择附件
            0xE059, "M3 3l19 9-19 9 3-9zM6 12h9", ; 提交反馈
            0xE003, "M12,2 L22,7 V17 L12,22 L2,17 V7 Z M2,7 L12,12 L22,7 M12,12 V22",
            0xE004, "M13,2 L3,14 H11 L10,22 L21,10 H13 Z",
            0xE005, "F1 M5.5 2.25C6.61933 2.25 7.56613 2.98584 7.88477 4H16.75L16.9688 4.00586C19.2143 4.11972 21 5.97616 21 8.25C21 10.5972 19.0972 12.5 16.75 12.5H7.25C5.73122 12.5 4.5 13.7312 4.5 15.25C4.5 16.7688 5.73122 18 7.25 18H16.1152C16.4339 16.9858 17.3807 16.25 18.5 16.25C19.8807 16.25 21 17.3693 21 18.75C21 20.1307 19.8807 21.25 18.5 21.25C17.3807 21.25 16.4339 20.5142 16.1152 19.5H7.25C4.90279 19.5 3 17.5972 3 15.25C3 12.9028 4.90279 11 7.25 11H16.75C18.2688 11 19.5 9.76878 19.5 8.25C19.5 6.82618 18.4179 5.65553 17.0312 5.51465L16.75 5.5H7.88477C7.56613 6.51416 6.61933 7.25 5.5 7.25C4.11929 7.25 3 6.13071 3 4.75C3 3.36929 4.11929 2.25 5.5 2.25Z",
            0xE006, "M3,4 H9 M13,4 H21 M9,1 V7 M3,12 H15 M19,12 H21 M15,9 V15 M3,20 H6 M10,20 H21 M10,17 V23",
            0xE007, "M2,7 H7 M13,7 H22 M7,7 A3,3 0 1 0 13,7 A3,3 0 1 0 7,7 M2,17 H13 M19,17 H22 M13,17 A3,3 0 1 0 19,17 A3,3 0 1 0 13,17",
            0xE81D, "F1 M5.84325 4.56799C9.24367 1.16776 14.7573 1.16764 18.1577 4.56799C21.558 7.96834 21.5579 13.482 18.1577 16.8824L16.9702 18.0563C16.0953 18.915 14.9598 20.0192 13.5639 21.3688C12.6917 22.2117 11.308 22.2111 10.436 21.3678L6.94481 17.9723C6.50614 17.5416 6.13904 17.1782 5.84325 16.8824C2.44284 13.482 2.44284 7.9684 5.84325 4.56799ZM17.0962 5.62951C14.2816 2.81489 9.71842 2.81489 6.90379 5.62951C4.08948 8.44416 4.08927 13.0074 6.90379 15.8219L8.3911 17.2887C9.20996 18.0901 10.2394 19.0908 11.479 20.2897C11.7697 20.5708 12.2312 20.5708 12.522 20.2897L15.9165 16.9889C16.3853 16.5288 16.7786 16.1395 17.0962 15.8219C19.9108 13.0073 19.9108 8.44414 17.0962 5.62951ZM12.0005 7.49963C13.9331 7.49988 15.5003 9.06696 15.5005 10.9996C15.5005 12.9325 13.9333 14.4994 12.0005 14.4996C10.0675 14.4996 8.50047 12.9326 8.50047 10.9996C8.50067 9.0668 10.0676 7.49963 12.0005 7.49963ZM12.0005 8.99963C10.896 8.99963 10.0007 9.89523 10.0005 10.9996C10.0005 12.1042 10.8959 12.9996 12.0005 12.9996C13.1048 12.9994 14.0005 12.104 14.0005 10.9996C14.0003 9.89539 13.1047 8.99988 12.0005 8.99963Z",
            0xE00A, "F1 M6.04873 7.98306C6.19566 7.59578 6.62872 7.40094 7.016 7.54788L12 9.43876L16.9839 7.54788C17.3712 7.40094 17.8043 7.59578 17.9512 7.98306C18.0981 8.37034 17.9033 8.8034 17.516 8.95033L12.75 10.7585V16.2491C12.75 16.6634 12.4142 16.9991 12 16.9991C11.5858 16.9991 11.25 16.6634 11.25 16.2491V10.7586L6.48392 8.95033C6.09664 8.8034 5.9018 8.37034 6.04873 7.98306ZM10.5911 2.51106C11.4947 2.14475 12.5053 2.14475 13.4089 2.51106L20.9075 5.55102C21.5679 5.81876 22 6.4602 22 7.17282V16.8255C22 17.5381 21.5679 18.1796 20.9075 18.4473L13.4089 21.4873C12.5053 21.8536 11.4947 21.8536 10.5911 21.4873L3.09252 18.4473C2.43211 18.1796 2 17.5381 2 16.8255V7.17282C2 6.4602 2.43211 5.81876 3.09252 5.55102L10.5911 2.51106ZM12.8453 3.90116C12.3032 3.68138 11.6968 3.68138 11.1547 3.90116L3.65607 6.94113C3.56173 6.97938 3.5 7.07102 3.5 7.17282V16.8255C3.5 16.9273 3.56173 17.019 3.65607 17.0572L11.1547 20.0972C11.6968 20.317 12.3032 20.317 12.8453 20.0972L20.3439 17.0572C20.4383 17.019 20.5 16.9273 20.5 16.8255V7.17282C20.5 7.07102 20.4383 6.97938 20.3439 6.94113L12.8453 3.90116Z",
            0xE009, "F1 M6.25 3C4.45507 3 3 4.45507 3 6.25V17.75C3 19.5449 4.45507 21 6.25 21H17.75C19.5449 21 21 19.5449 21 17.75V6.25C21 4.45507 19.5449 3 17.75 3H6.25ZM19.5 7H4.5V6.25C4.5 5.2835 5.2835 4.5 6.25 4.5H17.75C18.7165 4.5 19.5 5.2835 19.5 6.25V7ZM4.5 8.5H19.5V17.75C19.5 18.7165 18.7165 19.5 17.75 19.5H6.25C5.2835 19.5 4.5 18.7165 4.5 17.75V8.5Z",
            0xE008, "F1 M19.7498 2C20.9925 2 21.9998 3.00736 21.9998 4.25V9.71196C21.9998 10.5738 21.6575 11.4003 21.0482 12.0098L12.5472 20.5129C11.2777 21.7798 9.22195 21.7807 7.95079 20.5143L3.48909 16.0592C2.21862 14.7913 2.21699 12.7334 3.48531 11.4632L11.985 2.95334C12.5946 2.34297 13.4218 2 14.2845 2H19.7498ZM19.7498 3.5H14.2845C13.82 3.5 13.3745 3.68467 13.0463 4.01333L4.53412 12.5358C3.86389 13.2207 3.86898 14.3191 4.54884 14.9977L9.01006 19.4522C9.69493 20.1345 10.8033 20.134 11.487 19.4518L19.9874 10.9492C20.3155 10.6211 20.4998 10.176 20.4998 9.71196V4.25C20.4998 3.83579 20.164 3.5 19.7498 3.5ZM16.9998 5.50218C17.8282 5.50218 18.4998 6.17374 18.4998 7.00216C18.4998 7.83057 17.8282 8.50213 16.9998 8.50213C16.1714 8.50213 15.4998 7.83057 15.4998 7.00216C15.4998 6.17374 16.1714 5.50218 16.9998 5.50218Z")
        data := paths.Get(glyph, "")
        ; Fluent 填充轮廓使用 WPF 的 F1 非零填充规则，其余路径按线条绘制。
        return {data: data, filled: SubStr(data, 1, 2) == "F1"}
    }

    ; 开发选择器的覆盖只保留在内存中；正式图标映射不变。
    static PreviewGlyph(glyph, data := "") {
        if (A_IsCompiled)
            return
        if ((glyph < 0xE001 || glyph > 0xE007) && glyph != 0xE00E && glyph != 0xE060)
            throw Error("不支持的选择链图标")
        if (data == "") {
            if (this._PreviewIcons.Has(glyph))
                this._PreviewIcons.Delete(glyph)
            spec := this._VectorSpec(glyph)
        } else {
            this._PreviewIcons[glyph] := data
            spec := {data: data, filled: true}
        }
        payload := glyph "|" (spec.filled ? "fill" : "stroke") "|" spec.data
        hosts := []
        for _, host in XAMLHost._instances
            hosts.Push(host)
        for host in hosts {
            if (host.wpfHwnd && DllCall("user32\IsWindow", "Ptr", host.wpfHwnd, "Int"))
                host.Update("Window", "PreviewFormGlyph", payload)
        }
    }

    static _AddGlyph(parent, glyph, size) {
        spec := this._VectorSpec(glyph)
        if (!A_IsCompiled && this._PreviewIcons.Has(glyph))
            spec := {data: this._PreviewIcons[glyph], filled: true}
        if (spec.data != "") {
            view := parent.Add("Viewbox").Tag("RmtChainGlyph:" glyph).Width(size).Height(size).Stretch("Uniform")
            ; 几何坐标系固定为 24；绑定避免宿主缩放画布后抵消 Viewbox 的缩放。
            canvas := view.Add("Canvas").Tag(24)
                .SetMarkup("Width", "{Binding Tag, RelativeSource={RelativeSource Self}}")
                .SetMarkup("Height", "{Binding Tag, RelativeSource={RelativeSource Self}}")
            path := canvas.Add("Path").Data(spec.data).Tag("RmtFormGlyph:" glyph)
            if (glyph = 0xE054)
                view.TextElement_Foreground("#BB741D")
            if (spec.filled)
                path.SetMarkup("Fill", "{Binding (TextElement.Foreground), RelativeSource={RelativeSource Self}}")
            else
                path.Fill("Transparent").StrokeThickness(glyph >= 0xE050 && glyph <= 0xE059 ? 1.7 : 2)
                    .StrokeStartLineCap("Round").StrokeEndLineCap("Round").StrokeLineJoin("Round")
                    .SetMarkup("Stroke", "{Binding (TextElement.Foreground), RelativeSource={RelativeSource Self}}")
            return view
        }
        return parent.Add("TextBlock").Text(Chr(glyph)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(size).LineHeight(size).LineStackingStrategy("BlockLineHeight").Padding("0")
            .VerticalAlignment("Center").HorizontalAlignment("Center")
    }

    ; 完整标签与近义词共用映射。禁止按宽泛子串抢占变量、路径等完整语义。
    static GlyphFor(label) {
        ; 先统一冒号和留白，再反查译文，避免转换冒号后误判为已命中译文。
        label := RTrim(Trim(label, " `t`r`n"), " ：:")
        static glyphs := RmtFormLabel._BuildGlyphMap()
        if (glyphs.Has(label))
            return glyphs[label]
        key := GetLangKey(label)
        if (key == label) {
            ; 旧译文可能自带冒号或前导空格；缓存规范化的反查表。
            static values := Map(), sourceMap := 0, language := ""
            if (IsSet(LangValueMap) && IsObject(LangValueMap)) {
                currentLanguage := MainSoftData.Lang
                if (sourceMap != LangValueMap || language != currentLanguage) {
                    values := Map()
                    for value, canonical in LangValueMap
                        values[RTrim(Trim(value, " `t`r`n"), " ：:")] := canonical
                    sourceMap := LangValueMap
                    language := currentLanguage
                }
                key := values.Get(label, label)
            }
        }
        label := RTrim(key, " ：:")
        if (glyphs.Has(label))
            return glyphs[label]
        if (chain := RmtFormLabel._ChainGlyph(label))
            return chain
        ; 编号标签的译文只翻译前缀，需先恢复前缀语义再选图标。
        if (RegExMatch(label, "^(.*?)(\d+)$", &numbered)) {
            prefix := GetLangKey(RTrim(numbered[1]))
            if (prefix == "颜色" || prefix == "调色板")
                return 0xE790 ; Color
            if (prefix == "变量" || prefix == "结果变量")
                return glyphs[prefix]
            if (prefix == "提取内容")
                return 0xEF60 ; TextEdit
        }
        ; 仅使用明确的字段后缀作为扩展规则；复合标签不得被前缀中的业务词抢占。
        if (RegExMatch(label, "结果(数组)?(变量)?$"))
            return glyphs["结果变量"]
        if (RegExMatch(label, "数组(变量)?$"))
            return 0xEA37 ; List
        if (RegExMatch(label, "变量$"))
            return glyphs["变量"]
        if (RegExMatch(label, "路径$"))
            return 0xE8E5 ; OpenFile
        if (RegExMatch(label, "编码$"))
            return 0xF2B7 ; LocaleLanguage
        return 0xE946 ; Info：未知字段不猜测业务含义
    }

    static _BuildGlyphMap() {
        static groups := [
            [0xE025, "模型"], ; Fluent brain_circuit
            [0xE026, "设备"], ; Fluent developer_board
            [0xE027, "任务"], ; Fluent task_list_ltr
            [0xE028, "检测来源"], ; Fluent scan_camera
            [0xE029, "类别过滤"], ; Fluent filter
            [0xE02A, "目标重叠"], ; Fluent square_multiple
            [0xE02B, "置信度"], ; Fluent gauge
            [0xE739, "YOLO目标标记|目标标记"], ; CheckBox 空框
            [0xE02C, "目标选择"], ; Fluent select_object
            [0xE02D, "采样点|点击锚点"], ; Fluent target
            [0xE02E, "点击偏移"], ; Fluent arrow_move
            [0xE02F, "掩膜下限"], ; Fluent layer
            [0xE030, "检测区域"], ; Fluent scan_object
            [0xE018, "文件路径|文件后缀|来源路径"], ; Fluent Document
            [0xE019, "目录|来源目录"], ; Fluent Folder
            [0xE01A, "目标路径"], ; Fluent Document Arrow Right
            [0xE01B, "目标目录"], ; Fluent Folder Arrow Right
            [0xE01C, "压缩包"], ; Fluent Folder Zip
            [0xE01D, "新名称"], ; Fluent Rename
            [0xE01E, "文件编码"], ; Fluent Document Code
            [0xE01F, "写入内容"], ; Fluent Document Edit
            [0xE020, "查找范围"], ; Fluent Folder Search
            [0xE010, "数组名|数组"], ; Fluent Text Bullet List Ltr
            [0xE011, "子数组"], ; Fluent Branch Fork
            [0xE012, "索引|序号|宏序号|行号|列号|起始行号|起始列号|指定行号|指定列号|表格行号|表格列号|终止行号|终止列号|终止列|终止行"], ; Fluent Number Symbol
            [0xE013, "初始数据"], ; Fluent Document Bullet List
            [0xE014, "数据|文件大小"], ; Fluent Database
            [0xE015, "数组操作|操作类型"], ; Fluent Flash
            [0xE016, "保存名"], ; Fluent Save
            [0xE017, "参数值"], ; Fluent Options
            [0xE8E4, "取字方式"], ; AlignLeft
            [0xE00B, "OCR类别|PP-OCRv6"], ; Fluent Scan Text：文字识别引擎
            [0xE008, "备注"], ; Fluent Tag：指令备注共用官方矢量图标
            [0xE70B, "注释|注释内容|自由贴"], ; QuickNote：补充记录使用便签
            [0xE946, "配置作用|说明|描述|控件说明|元素说明|功能说明|使用说明|使用演示|当前提示|操作说明"], ; Info
            [0xE7BA, "目标已存在"], ; Warning
            [0xE783, "错误|报错|报错信息|错误信息"], ; Error
            [0xE8FD, "通道|级别|按钮内容|监视日志"], ; BulletedList
            [0xE945, "替换"], ; LightningBolt
            [0xE8EF, "运算符|数值处理"], ; Calculator
            [0xE8AB, "选项|重名处理"], ; Switch：通用策略选择
            [0xE050, "标题"],
            [0xE051, "问题描述|需求描述"],
            [0xE052, "附件"],
            [0xE053, "附上当前配置"],
            [0xE054, "报错与诊断"],
            [0xE055, "Bug 反馈"],
            [0xE056, "需求建议"],
            [0xE060, "桌宠|显示桌宠"],
            [0xE061, "桌宠大小"],
            [0xE062, "全屏隐藏"],
            [0xE063, "显示按钮条"],
            [0xE064, "宏起止说话"],
            [0xE065, "语音唤醒"],
            [0xE066, "唤醒词"],
            [0xE067, "断句静音"],
            [0xE068, "最长听音"],
            [0xE069, "说话"],
            [0xE06A, "语音打断"],
            [0xE06B, "语速"],
            [0xE057, "插入模板"],
            [0xE058, "选择附件"],
            [0xE059, "提交反馈"],
            [0xE713, "输入方式设置"], ; Settings：只用于设置本身
            [0xE73A, "勾选"], ; CheckboxComposite
            [0xE71E, "界面缩放"], ; Zoom
            [0xE8CB, "检测顺序|搜索顺序"], ; Sort
            [0xEF90, "条件关系设置"], ; Flow
            [0xE9E9, "结果处理|属性|字段|值|数值|单元格值|写入值|选项值|初始值|默认值|匹配值"], ; Equalizer
            [0xE012, "最多目标数|Top-K"], ; Fluent Number Symbol
            [0xE81E, "层数"], ; MapsLayers：嵌套深度
            [0xE75F, "匹配数量|满足个数|每行个数"], ; Dialpad：数量上限与计数
            [0xE00E, "识别目标"], ; Fluent Target Arrow
            ; Fluent Target Arrow：保存执行结果的字段。
            [0xE00E, "搜索结果|搜索数量|结果|结果变量|结果数组|结果数组变量|检测结果|识别结果|返回值|输出|保存变量|存入|存至"],
            [0xE00E, "状态码变量|响应体变量|错误体变量|超时状态|错误变量"],
            [0xE00E, "存在变量|宽度变量|高度变量|元素变量|元素值变量|控件变量|控件值变量|句柄ID变量|HTML变量"],
            [0xE00E, "数量变量|置信度变量|相似度变量|类别变量|覆盖率变量|距离变量"],
            [0xE024, "变量|变量名|使用变量"], ; Fluent Braces Variable
            [0xEA37, "候选选项|列表|写入数组|变量数组|句柄数组|句柄数组变量|Header|请求头|源文本列表"], ; List
            [0xE8EC, "句柄|句柄 Id|进程 PID|窗口类|进程ID|PID|标签页ID|类名|状态码|句柄ID"], ; Tag
            [0xE81D, "位置|位置模式|坐标位置|偏移值|坐标X|坐标Y|坐标值|坐标数据|坐标位置X|坐标位置Y|坐标偏移X|坐标偏移Y|屏幕 X|屏幕 Y|中心 X|中心 Y|屏幕坐标|客户区坐标|窗口位置|屏幕坐标X|屏幕坐标Y|窗口坐标|窗口坐标X|窗口坐标Y|滚轮偏移X|滚轮偏移Y|目标坐标|目标点|起始点|终止点|目标点X|目标点Y|终点坐标X|终点坐标Y|终止坐标|起始坐标|显示位置|显示位置X|显示位置Y|偏移值X|偏移值Y|位置偏移X|位置偏移Y|展开位置|出现位置|锚点"], ; Location
            [0xE81D, "基准点|顶点"], ; Location：图像特征的基准采样位置
            [0xE023, "色差"], ; 对比色环
            [0xE9E9, "容差|密集度|相似度|相似度(%)"], ; Filter：匹配色差与选点密度
            [0xE00D, "笔刷大小"], ; Fluent Ink Stroke：涂抹笔刷
            [0xE70F, "点位修改"], ; Edit：编辑图像特征点
            [0xE00A, "坐标基准"], ; Fluent Cube
            [0xE7A8, "搜索区域|区域|范围|目标范围|换色范围"], ; Crop
            [0xE7F1, "存储区域|磁盘"], ; HardDrive：网页存储位置
            [0xE021, "宽度"], ; 水平尺寸
            [0xE022, "高度"], ; 垂直尺寸
            [0xE8AB, "翻转方向"], ; Switch
            [0xE7AD, "角度|旋转|角度单位"], ; Rotate
            [0xE71E, "缩放值"], ; Zoom
            [0xE799, "宽高|窗口宽高|轮盘大小|按钮宽度|按钮高度|屏幕宽度|屏幕高度|大小"], ; AspectRatio
            [0xE895, "结束宏"], ; Flow：倒计时结束后执行的宏
            [0xE916, "时长|任务时长|运行时长|显示时长|每次间隔|刷新间隔|点击间隔|滚动间隔|点击时长|长按时间|触发时间|时间量|间隔|超时|超时(ms)|采样间隔(ms)|采样间隔|检测间隔(ms)|延时|持续时间|单次闪光|触发时长"], ; Stopwatch
            [0xE917, "时刻|时间|修改时间|计时方式|时间戳|开始时间|启动时间|结束时间|目标时间|时间A|时间B|点击时间"], ; Clock
            [0xE787, "日期|周期"], ; Calendar
            [0xE8EE, "动画频率|次数|循环次数|搜索次数|点击次数|滚动次数|调用次数|闪光次数|偏移次数|提取次数"], ; RepeatAll
            [0xEA37, "起始序号|序号位数|序号|轮盘序号|选项序号|表名或序号|1.|2.|3.|4.|5.|6."], ; List
            [0xED5E, "半径|分割长度|文本长度|长度"], ; Ruler
            [0xE890, "可见度"], ; View
            [0xE94C, "写入比例|比例|关键点阈值|覆盖率下限"], ; CalculatorPercentage
            [0xEC4A, "速度|移动速度|轨迹速度|速度(0~100)"], ; SpeedHigh
            [0xE9D5, "状态|是否存在|存在|激活|最小化|最大化|置顶|元素状态|写入状态|加载状态|勾选状态|展开状态|开关状态|控件状态|等待状态|选中状态|检测状态"], ; CheckList
            [0xEF90, "条件|逻辑关系|条件关系|判断条件|判断依据"], ; Flow
            [0xE765, "按键|热键|键盘|触发键盘|快捷键|组合快捷键|按键检测"], ; KeyboardClassic
            [0xE962, "鼠标|鼠标动作|鼠标按键|鼠标对象|鼠标穿透|水平滚动|垂直滚动|鼠标信息"], ; Mouse
            [0xE009, "当前窗口|目标窗口|窗口绑定|绑定窗口"], ; Fluent Window
            [0xECAA, "控件|目标|目标控件|目标元素|网页元素|模块"], ; AppIconDefault
            [0xE923, "窗口|目标标签页|页签"], ; ChromeRestore
            [0xE774, "URL|网址|API URL|浏览器|调试连接|网络地址"], ; Globe
            [0xE8E5, "路径|选中路径|程序路径|音频路径|浏览器路径|截图路径|保存路径|图标文件|文件|本地文件"], ; OpenFile
            [0xE8B7, "组别|配置|加载路径|当前配置|文件夹|本地配置"], ; Folder
            [0xE8A5, "导出格式"], ; Page：导出的图片文件格式
            [0xE8B9, "图片路径|图片|图像|图标|原图|预览|图片编辑"], ; Picture
            [0xE712, "多点|多点找图|超多点|多点找色"], ; More (dots)
            [0xE722, "截图|抓图|屏幕截图"], ; Camera
            [0xE00C, "搜索文本|提示内容"], ; Fluent Text T：待检索的文字
            [0xEF60, "区块说明|判断问题|文本|原文|译文|原始文本|修改文本|内容|Body|正文内容|写入文本|分割文本|拼接内容|替换文本|输入内容|输出内容|输入|stdin|输出文本|源文本内容|提取文本|提取内容1|提取内容2|提取内容3|提取内容4|提取内容5|提取内容6|文本提取"], ; TextEdit
            [0xE756, "stdout"], ; CommandPrompt
            [0xEA39, "stderr"], ; ErrorBadge
            [0xE943, "JS 脚本|JS|脚本|正则表达式|表达式|运算表达式"], ; Code
            [0xF2B7, "编码|目标语言|自定义语言|识别语言|语言|stdin编码|stdout编码|stderr编码"], ; LocaleLanguage
            [0xE8AC, "名称|图片名|窗口标题|新标题|表名|配置名称|文本名称"], ; Rename
            [0xE767, "提示音|音量|声音|音频|音频类型|语音文本"], ; Volume
            [0xE768, "播放|播放方式|宏|指令|循环体|分支指令|开始|结束|运行|播放/继续"], ; Play
            [0xE721, "关键词|后缀筛选|文件筛选|文件名查找|匹配文字|查找文本|查找|搜索|搜索目标"], ; Search
            [0xE7F4, "显示屏|屏幕编号"], ; TVMonitor
            [0xE9D9, "CPU 占用|GPU 占用"], ; Diagnostic
            [0xE8F1, "自定义知识库"], ; Library
            [0xE8D7, "API Key|写入权限|访问权限"], ; Permissions
            [0xF7DB, "模型商|模型列表|识别库|OCR模型"], ; LearningTools
            [0xE00F, "来源|内容来源|文本来源|提取来源|数据源|窗口来源|绑定来源|声音来源"], ; Fluent Text Bullet List Square
            [0xE8D2, "字体|软件字体|字体大小|文字大小|字号"], ; Font
            [0xEF90, "开始时|结束时|终止时|交互时|播放时|显示后|暂停时|取消时|找到后|超时后|超时处理"], ; Flow
            [0xE7E7, "提示|通知"], ; ActionCenterNotification
            [0xEC34, "时间格式|格式|拼接符号|拼接分隔符"], ; FormatText
            [0xE77B, "作者"], ; Contact
            [0xE893, "步进|跳过指令"], ; Next
            [0xE74B, "步入"], ; Down
            [0xE74A, "步出"], ; Up
            [0xE8B0, "运行到光标"], ; Click
            [0xE769, "暂停|暂停宏"], ; Pause
            [0xE71A, "终止|终止宏"], ; Stop
            [0xE7C8, "录制|指令录制"], ; Record
            [0xE720, "麦克风|语音输入|转录|按住说话"], ; Microphone
            [0xE708, "软件休眠|休眠"], ; QuietHours
            [0xE945, "执行时机"], ; LightningBolt
            [0xE9F3, "进程|进程名"], ; Process
            [0xE7C2, "移动|鼠标轨迹"], ; Move
            [0xE793, "输入色阶|输出色阶"], ; Brightness
            [0xE790, "颜色|起始色|结束色|原色|区块颜色|新颜色|背景色|位置颜色|搜索颜色|颜色匹配|鼠标颜色|选择主题"], ; Color
            [0xE7A8, "截图取字"],
            [0xE8B9, "图片取字"],
            [0xF2B7, "截图翻译|图片翻译|文本翻译"],
            [0xE8F1, "文本对比"],
            [0xE8B3, "压缩"],
            [0xE8B7, "文件管理"],
            [0xE7F1, "磁盘清理"],
            [0xED14, "二维码识别|二维码生成"],
            [0xE7FC, "手柄|手柄按键"] ; Game
        ]
        glyphs := Map()
        glyphs.CaseSense := false
        for group in groups {
            for label in StrSplit(group[2], "|")
                glyphs[label] := group[1]
        }
        return glyphs
    }

    _IconVariants(name) {
        if (name == "FileSourceLabel")
            return ["文件路径", "目录", "压缩包", "路径"]
        if (name == "FileTargetLabel")
            return ["目标路径", "目标目录", "压缩包", "新名称"]
        ; 搜索结果在匹配一个/全部之间切换时同步显示结果或数量图标。
        if (name == "ResultSaveLabel")
            return ["搜索结果", "搜索数量"]
        if (name == "LabelText")
            return ["提示内容", "语音文本"]
        if (name == "NameTip")
            return ["文本来源", "时间戳", "数组名"]
        if (RegExMatch(name, "^TxtNameLabel_"))
            return ["文本变量", "数组名", "文本来源"]
        if (RegExMatch(name, "^TxtArgsTypeLabel_"))
            return ["文本来源", "处理方式"]
        ; 曾为切换文案预嵌多种矢量 Path + DataTrigger，浏览器/窗口信息等指令窗
        ; XAML 膨胀严重、开窗变慢。文案仍可 Update；图标固定为首帧语义。
        return []
    }
}

; 新增指令前只检查依赖，不启动服务、不下载资源；窗口生命周期仍由各编辑器管理。
class RmtCommandPrerequisites {
    static Notify(command, owner := 0) {
        command := GetLangKey(command)
        message := this.Message(command)
        if (message == "")
            return false
        RmtDialog.Info(message, GetLang(command), owner)
        return command == "YOLO"
    }

    static AiReady() {
        if (!AiAssist.IsConfigured())
            return false
        if (MainSoftData.AiProvider != "local")
            return true
        ; llama-server 是独立的 x64 进程，x86 主程序也可连接。
        return A_Is64bitOS && AiLocalModels.ModelComplete(MainSoftData.AiModel) && AiLocalModels.RuntimeReady()
    }

    static TranslateReady() {
        if (this.AiReady())
            return true
        if (A_PtrSize == 4 || TranslateGui.MissingRuntimeFiles().Length)
            return false
        for _, model in TranslateCommand.EngineModels
            if (TranslateEngine.HasModel(model))
                return true
        return false
    }

    static YoloReady() {
        if (Yolo.MissingFiles().Length)
            return false
        for name in YoloModelStore.List() {
            path := YoloModelStore.ResolvePath(name)
            if (path != "" && !RmtAssetMissing(path))
                return true
        }
        return false
    }

    static Message(command) {
        switch command {
            case "翻译":
                if (!this.TranslateReady())
                    return GetLang("使用翻译指令前，请在「扩展与下载」下载翻译模型并备齐组件，或在「设置-AI」配置本地模型或在线 AI。满足任一项即可。")
            case "AI判断":
                if (!this.AiReady())
                    return GetLang("使用 AI 判断前，请在「设置-AI」配置可用的本地模型或在线 AI；本地模型可在「扩展与下载」中下载。")
            case "YOLO":
                if (!this.YoloReady())
                    return GetLang("YOLO 组件或模型缺失，请使用「文件校验」修复。")
            case "抓图":
                for name in ["RMT_OpenCV.dll", "opencv_world481.dll"]
                    if (RmtAssetMissing(RmtPaths.Join(OpenCvDllDir(), name)))
                        return GetLang("抓图组件缺失，请先在「文件校验」中修复图像识别与抓图组件。")
            case "Excel":
                for name in ["RMT.dll", "RMT.ExcelHelper.exe"]
                    if (RmtAssetMissing(RmtPaths.App("Plugins\RMT\" name)))
                        return GetLang("Excel 组件缺失，请先在「文件校验」中修复。")
                if (RuntimeChoice.Key("ExcelBackend", MainSoftData.ExcelBackend) == "AHK（兼容）") {
                    try {
                        if (RegRead("HKCR\Excel.Application\CLSID") != "")
                            return ""
                    }
                    return GetLang("Excel 的 AHK 兼容方式需要安装 Microsoft Excel；也可在设置中改用 DLL 方式。")
                }
            case "浏览器":
                if (!BrowserUtil.InitDll())
                    return GetLang("浏览器自动化组件不可用，请先在「文件校验」中修复。")
                if (!BrowserUtil.GetInstalledBrowsers().Length)
                    return GetLang("未检测到 Chromium 浏览器，请先安装 Chrome、Edge 等浏览器，或在指令中指定自定义浏览器路径。")
        }
        ; 文件读写与网络请求使用系统能力，无需额外下载或账号配置。
        return ""
    }
}
