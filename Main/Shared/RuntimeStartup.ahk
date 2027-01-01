GetComboKeyArr(ComboKey) {
    KeyArr := []
    ModifyKeyMap := Map("LAlt", "<!", "RAlt", ">!", "Alt", "!", "LWin", "<#", "RWin", ">#", "Win", "#",
        "LCtrl", "<^", "RCtrl", ">^", "Ctrl", "^", "LShift", "<+", "RShift", ">+", "Shift", "+")

    loop {
        hasModifyKey := false
        for key, value in ModifyKeyMap {
            length := StrLen(value)
            subComboKey := SubStr(ComboKey, 1, length)
            if (subComboKey == value) {
                KeyArr.Push(key)
                ComboKey := SubStr(ComboKey, length + 1)
                hasModifyKey := true
                break
            }
        }

        if (!hasModifyKey)
            break
    }

    if (ComboKey != "")
        KeyArr.Push(ComboKey)
    return KeyArr
}

RegisterNativeComboWheelGuard() {
    OnMessage(0x020A, OnNativeComboMouseWheel)  ; WM_MOUSEWHEEL
}

; 只有已展开且持有焦点的原生下拉框可以用滚轮选项。
OnNativeComboMouseWheel(wParam, lParam, msg, hwnd) {
    try {
        ctrl := GuiCtrlFromHwnd(hwnd)
        if (ctrl.Type == "DDL" || ctrl.Type == "ComboBox") {
            ; 检查下拉列表是否展开（通过发送 CB_GETDROPPEDSTATE 消息）
            isDropped := SendNativeControlMessage(0x0157, 0, 0, hwnd)  ; 0x0157 是 CB_GETDROPPEDSTATE
            if (!isDropped || !ctrl.Focused) {
                return 0
            }
        }
    }
    ; 其他控件允许正常处理
    return
}

SendNativeControlMessage(Msg, wParam, lParam, hWnd) {
    static WM_USER := 0x400
    if (Msg >= WM_USER) {
        return DllCall("SendMessage", "Ptr", hWnd, "UInt", Msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
    }
    return DllCall("User32.dll\SendMessage", "Ptr", hWnd, "UInt", Msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
}

;初始化数据
InitData() {
    InitTableItemState()
    MySoftData.DataFileMap := Map("搜索", SearchFile, "搜索Pro", SearchProFile, "搜索All", SearchAllFile, "搜索Combo", SearchComboFile, "鼠标", MMProFile,
        "输出", OutputFile, "提示", PromptFile, "运行", RunFile, "循环", LoopFile, "宏操作", SubMacroFile, "变量", VariableFile,
        "变量提取", ExVariableFile, "如果", CompareFile, "如果Pro", CompareProFile, "运算", OperationFile,
        "后台鼠标", BGMouseFile, "后台按键", BGKeyFile, "文本处理", TextOpsFile, "Timing", TimingFile, "数组", ArrayFile,
        "输入", InputFile, "网络请求", HttpRequestFile, "浏览器", BrowserFile, "控件信息", WindowControlFile, "控件操作", WindowControlFile, "AI判断", AiDecisionFile, "YOLO", YoloFile, "翻译", TranslateFile, "进程管理", ProcessManageFile, "文件读写", FileIOFile, "Excel", FileIOFile, "窗口信息", WindowManageFile, "窗口操作", WindowManageFile, "窗口管理", WindowManageFile, "按键检测", KeyCheckFile, "手柄检测", JoyCheckFile,
        "注释", CommentFile, "区块注释", CommentFile, "抓图", ScreenShotFile, "图形节点", GraphNodeFile, "图形开始节点", GraphStartNodeFile,
        "间隔", IntervalFile, "按键", KeyDataFile, "移动", MoveDataFile, "RMT指令", RMTCMDFile,
        "等待", WaitFile, "等待确定", WaitConfirmFile, "时间", TimeDataFile, "倒计时", CountDownFile,
        ; 移动与鼠标指令沿用旧序列码别名，增量移动单独保存。
        "鼠标移动", MoveDataFile, "移动Pro", MMProFile, "鼠标移动Pro", MMProFile, "增量移动", DeltaMoveFile)
    MySoftData.DataClassMap := Map("搜索", SearchData, "搜索Pro", SearchData, "搜索All", SearchAllData, "搜索Combo", SearchComboData, "鼠标", MMProData,
        "输出", OutputData, "提示", PromptData, "运行", RunData, "循环", LoopData, "宏操作", SubMacroData, "变量", VariableData,
        "变量提取", ExVariableData, "如果", CompareData, "如果Pro", CompareProData, "运算", OperationData,
        "后台鼠标", BGMouseData, "后台按键", BGKeyData, "文本处理", TextOpsData, "Timing", TimingData, "数组", ArrayData,
        "输入", InputData, "网络请求", HttpRequestData, "浏览器", BrowserData, "控件信息", ControlInfoData, "控件操作", WindowControlData, "AI判断", AiDecisionData, "YOLO", YoloData, "翻译", TranslateData, "进程管理", ProcessManageData, "文件读写", FileIOData, "Excel", FileIOData, "窗口信息", WindowInfoData, "窗口操作", WindowManageData, "窗口管理", WindowManageData, "按键检测", KeyCheckData, "手柄检测", KeyCheckData,
        "注释", CommentData, "区块注释", BlockCommentData, "抓图", ScreenShotData, "图形节点", MacroGraphNode, "图形开始节点", MacroGraphStartNode,
        "间隔", IntervalData, "按键", KeyDataConfig, "移动", MoveDataConfig, "RMT指令", RMTCMDData,
        "等待", WaitData, "等待确定", WaitConfirmData, "时间", TimeData, "倒计时", CountDownData,
        "鼠标移动", MoveDataConfig, "移动Pro", MMProData, "鼠标移动Pro", MMProData, "增量移动", DeltaMoveData)
}

;资源读取
; 监视器尺寸统一使用物理像素，默认宽度 400。
GetDefaultCMDTipWidth() {
    return 400
}

GetDefaultCMDTipX(width := "") {
    UIMacroScreen.PrimarySize(&screenWidth, &screenHeight)
    return screenWidth - (width == "" ? GetDefaultCMDTipWidth() : Max(320, Integer(width)))
}

GetDefaultCMDTipY() => 100

GetDefaultVariableMonitorPosition() {
    return {x: Integer(MainSoftData.CMDPosX) + Max(320, Integer(MainSoftData.CMDWidth)) - Max(320, Integer(MainSoftData.VarListenWidth)),
        y: Integer(MainSoftData.CMDPosY) + Max(320, Integer(MainSoftData.CMDHeight))}
}

GetVariableMonitorPosition() {
    coords := StrSplit(MainSoftData.ListenVarPos, "π")
    bounds := UIMacroScreen.VirtualRect()
    if (coords.Length == 2 && IsInteger(coords[1]) && IsInteger(coords[2])
        && coords[1] >= bounds.x && coords[1] < bounds.x + bounds.w
        && coords[2] >= bounds.y && coords[2] < bounds.y + bounds.h)
        return {x: Integer(coords[1]), y: Integer(coords[2])}
    return GetDefaultVariableMonitorPosition()
}

; AHK / Win32 屏幕坐标、宽高为物理像素；WPF Window.Left/Top/Width/Height 为 DIP
PhysToDip(v) {
    return Integer(Round(Integer(v) * 96 / A_ScreenDPI))
}

DipToPhys(v) {
    return Integer(Round(Integer(v) * A_ScreenDPI / 96))
}

CheckOcrIdle() {
    global MyChineseOcr, MyEnglishOcr, LastChineseOcrUseTime, LastEnglishOcrUseTime, OCR_IDLE_TIMEOUT

    currentTime := A_TickCount

    if (MyChineseOcr && (currentTime - LastChineseOcrUseTime > OCR_IDLE_TIMEOUT)) {
        UnloadChineseOcr()
    }

    if (MyEnglishOcr && (currentTime - LastEnglishOcrUseTime > OCR_IDLE_TIMEOUT)) {
        UnloadEnglishOcr()
    }
    if (!MyChineseOcr && !MyEnglishOcr)
        SetTimer(CheckOcrIdle, 0)
}

class RmtDataReportSession {
    static Initialized := false
    static Sent := false
    static SkipStartup := false

    static Init() {
        if (this.Initialized)
            return
        this.Initialized := true
        inherited := EnvGet("RMT_REPORT_SESSION")
        EnvSet("RMT_REPORT_SESSION", "")
        this.SkipStartup := inherited == "reported" || inherited == "pending"
        this.Sent := inherited == "reported"
        ; 兼容旧版本遗留标记，消费后立即落盘，避免影响下一次手动打开。
        try {
            raw := String(CfgRead(SettingFile, SettingSection, "SkipDataReport", false))
            if (raw = "1" || raw = "true") {
                this.SkipStartup := true
                this.Sent := true
                CfgDelete(SettingFile, SettingSection, "SkipDataReport")
                Cfg_FlushFile(SettingFile)
            }
        }
    }

    static CanReport(trigger) {
        this.Init()
        return MainSoftData.HasProp("IsDataReport") && MainSoftData.IsDataReport
            && MainSoftData.HasProp("EnableStatusReport") && MainSoftData.EnableStatusReport
            && !this.Sent
            && (trigger == "online-enabled" || (trigger == "startup" && !this.SkipStartup))
    }
}

SafeReload(profileChanged := false) {
    ; 新进程马上读配置：主窗几何必须先落盘，否则会回到默认位置/大小。
    if !RmtSettingsHistory.TreeReplaced
        try SaveCurWinPos(true)
    ; 仅由新子进程继承会话状态；不写持久设置，也不影响之后的手动启动。
    RmtDataReportSession.Init()
    previousReportSession := EnvGet("RMT_REPORT_SESSION")
    EnvSet("RMT_REPORT_SESSION", RmtDataReportSession.Sent ? "reported" : "pending")
    ; 使用程序目录启动，并由 AHK 的重载协议在新实例执行前完成旧实例的退出清理。
    try {
        command := RmtCmdHostCommand("/restart") (A_IsAdmin ? " --elevated" : "")
        ; 自检重启前若用户已从另一目录请求显示，不能随旧进程丢弃请求。
        if (MainSoftData.IsMinStart && RmtCmdConsumeShow())
            MainSoftData.IsMinStart := false
        if (MainSoftData.IsMinStart)
            command .= " window min"
        Run(command, RmtPaths.Script())
    }
    catch as e {
        code := A_LastError
        try RMTLogSys(RMT_LV_ERROR, "SafeReload", e.Message " (Win32: " code ")")
        try RmtDialog.Info(GetLang("自动重启失败，请关闭后重新打开若梦兔。"), GetLang("提示"))
        finally {
            ; 索引已经提交，旧进程仍持有之前的宏表和路径，不能继续编辑。
            if profileChanged
                ExitApp()
        }
    } finally EnvSet("RMT_REPORT_SESSION", previousReportSession)
}

WorkPoolEnabled() {
    global MyWorkPool
    return MyWorkPool != "" && IsObject(MyWorkPool) && (MyWorkPool.isDynamic || MyWorkPool.maxSize >= 1)
}
