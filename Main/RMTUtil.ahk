#Requires AutoHotkey v2.0

; ===== AHK-XAML 生产模式配置 =====
; 注意：true 时若 lib/dep/src 下的 .cs 源码（拆分后为多文件）比 lib/dep/ahk-xaml.dll 新会自动重新编译桥接 DLL。
; 直接运行 .ahk 调试必须开着，否则改了 C# 也不会重编译（旧 DLL 存在就一直用旧的）。
; 编译成 exe 发布(A_IsCompiled)时此开关被忽略、始终用打包好的 DLL，故开着对发布无影响。
global XAML_FORCE_DYNAMIC_COMPILE := true
global XAML_ENGINE_BUILD_LOCATION := "lib/dep"
global XAML_DIAGNOSTICS_ENABLED := false
global XAML_AXML_DEBUG_MODE := false
global XAML_ENABLE_LOGGING := false
global XAML_ENABLE_TRACING := false
global XAML_ENABLE_DEVTOOLS := false
; XAML_Config 默认 true（进程内 CLR）。多 XAML 窗时 EnsureDaemonMatches 会把映像路径
; （RMT/AHK.exe）与 ahk-xaml.dll 判为不匹配并 KillDaemon，进而 ProcessClose 自身导致闪退。
; 正式运行使用独立 daemon 进程。
global XAML_IN_PROCESS_PREVIEW := false


;资源保存（带脏检查优化：只写入实际发生变化的配置项）
OnSaveSetting(applyMacros := false, *) {
    global MySoftData, MyWorkPool, MyHotReloadBus, MyMainWin, RMTLogSysMinLevel, MyNetworkServer
    FeedbackDiagnostics.Record("配置操作-应用并保存")
    ; 主窗句柄回传前控件还不存在（启动链现在不阻塞等句柄），此时按保存会取到空控件，直接忽略
    if (!IsObject(MainSoftData.MyGui)) {
        XamlUiDiag("OnSaveSetting 忽略：主窗尚未就绪", "MainWin")
        return false
    }
    threadCount := MainSoftData.MutiThreadNum
    if (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin.HasOwnProp("_setMods"))
        threadCount := Trim(MyMainWin.ui.Query("EditMutiThreadNum>Text"))
    if (!CheckAllValueSettingValid(threadCount))
        return false
    MainSoftData.MutiThreadNum := Integer(threadCount)
    MyMainWin._CommitAiSettingsForm()
    AiSettingGui.SyncCurrent()

    ; Epic5：虚拟化列表保存前兜底提交实体化行全字段（覆盖纯键盘后未失焦路径）。
    ; VL_COMMIT_ALL 回传经 SetTimer(-1) 异步写模型，Sleep(-1) 处理 pending timer 后再读，防丢
    for t, _ in MyMainWin._useVirtual {
        if (MyMainWin._useVirtual.Has(t)) {
            MyMainWin._vl.CommitAll(t)
            Sleep(-1)
        }
    }

    ; 自动保存设置（例如切换语言）不能顺带发布未应用的宏草稿。
    if applyMacros && !ItemMacroEditors.ApplyPending()
        return false

    ; 静态变量：保存上次写入的值，用于脏检查
    static lastSavedSettings := Map()
    dirtySettings := Map()  ; 只收集发生变化的设置

    ; 辅助函数：检查值是否变化并记录
    CheckAndAddDirty(key, newValue) {
        if (!lastSavedSettings.Has(key) || lastSavedSettings[key] != newValue) {
            dirtySettings.Set(key, newValue)
            lastSavedSettings.Set(key, newValue)
        }
    }

    ; 基础设置
    _tvStr := ""
    for _sym, _vis in MainSoftData.TabVisibleMap
        _tvStr .= (_tvStr == "" ? "" : "π") _sym "=" (_vis ? 1 : 0)
    CheckAndAddDirty("TabVisible", _tvStr)
    for _k in ["HoldFloat", "PreIntervalFloat", "IntervalFloat", "CoordXFloat", "CoordYFloat",
        "SuspendHotkey", "PauseHotkey", "KillMacroHotkey", "IsBootStart", "ShowSplitLine",
        "ShowMacroGroups", "SplitBranch", "IsModalSubGui", "BackImagePath", "MutiThreadNum", "TranslateTimeoutMs",
        "YoloModel", "YoloDevice", "YoloMaxDet", "TranslateEngine", "TranslateDevice", "TranslateTarget", "TranslateTargetCustom",
        "TranslateGlossary", "SoftBGColor", "NoVariableTip", "LogWarnMode", "LogErrorMode", "SidePanelMode", "SidePanelOpen"]
        CheckAndAddDirty(_k, MainSoftData.%_k%)
    for _k, _def in Map("GlobalSearchHotkey", "^f", "VoiceInputHotkey", "", "DebugRunHotkey", "f5",
        "DebugStepHotkey", "f11", "DebugStepOverHotkey", "f10", "DebugStepOutHotkey", "+f11",
        "DebugRunToCursorHotkey", "^f10", "DebugToggleSkipHotkey", "^/", "DebugRunAllHotkey", "^f5", "DebugRestartHotkey", "^+f5",
        "IsDataReport", true, "EnableStatusReport", false, "RegisterCliCommand", false, "AiApiKey", "", "AiApiBaseUrl", "https://api.openai.com/v1",
        "AiProvider", "openai", "AiModel", "", "AiModelList", "", "AiAccessMode", 2)
        CheckAndAddDirty(_k, MainSoftData.HasProp(_k) ? MainSoftData.%_k% : _def)
    ; 两个历史字段以运行时通道表为准，先同步再比较，否则脏检查读到的是上一次的值
    MainSoftData.SysLogMinLevel := RMTLogChannelSelected("system")
    MainSoftData.BusinessLog := RMTLogBusinessEnabled
    CheckAndAddDirty("SysLogLevels", MainSoftData.SysLogMinLevel)
    CheckAndAddDirty("BusinessLog", MainSoftData.BusinessLog)
    CheckAndAddDirty("LogChannelLevels", RMTLogChannelConfigString())
    aiPanelW := (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin.HasProp("aiPanelW")) ? MyMainWin.aiPanelW : (MainSoftData.HasProp("AiPanelWidth") ? MainSoftData.AiPanelWidth : 500)
    CheckAndAddDirty("AiPanelWidth", aiPanelW)
    CheckAndAddDirty("LogicTreeBranchSplit", (MainSoftData.HasProp("LogicTreeBranchSplit") && MainSoftData.LogicTreeBranchSplit) ? 1 : 0)
    CheckAndAddDirty("CheckForeground", MainSoftData.CheckForeground)
    CheckAndAddDirty("BGMouseCursor", MainSoftData.BGMouseCursor)
    CheckAndAddDirty("IsAdminStart", MainSoftData.IsAdminStart)
    CheckAndAddDirty("CMDTip", MySoftData.CMDTip)
    CheckAndAddDirty("PetScaleBase", 100)
    for _k in ["ShowPet", "PetHotkey", "PetScale", "PetAnimationFrequency"
        , "PetHideFullscreen", "PetShowButtons", "PetSayKind"
        , "PeripheralDisplayType", "PeripheralKeyType", "PeripheralScale", "PeripheralShowPet"]
        CheckAndAddDirty(_k, MainSoftData.%_k%)
    ; 桌宠页：唤醒、断句、语速
    for _k, _def in Map("PetWake", true
        , "PetWakeWords", "小兔小兔,若小兔", "PetSilentMs", 900, "PetListenMs", 15000
        , "PetMicId", "", "PetBarge", false, "PetTtsEnabled", true, "PetTtsSpeed", 100)
        CheckAndAddDirty(_k, MainSoftData.HasProp(_k) ? MainSoftData.%_k% : _def)
    CheckAndAddDirty("ScreenShotType", MainSoftData.ScreenShotType)
    CheckAndAddDirty("SearchImageType", MainSoftData.SearchImageType)
    CheckAndAddDirty("SearchImageAdaptive", MainSoftData.SearchImageAdaptive)
    CheckAndAddDirty("KeyDownDown", MainSoftData.KeyDownDownType)
    CheckAndAddDirty("AutoLoosenModifier", MainSoftData.AutoLoosenModifier ? 1 : 0)
    CheckAndAddDirty("ContinuousTrigger", MainSoftData.ContinuousTrigger ? 1 : 0)
    CheckAndAddDirty("SharedCopy", MainSoftData.SharedCopy)
    CheckAndAddDirty("GeneralContextMenu", MainSoftData.HasProp("GeneralContextMenu") ? MainSoftData.GeneralContextMenu : "")
    CheckAndAddDirty("BranchContextMenu",  MainSoftData.HasProp("BranchContextMenu")  ? MainSoftData.BranchContextMenu  : "")
    CheckAndAddDirty("RemarkAutoType", MainSoftData.RemarkAutoType)
    CheckAndAddDirty("MacroStopType", MainSoftData.MacroStopType)
    CheckAndAddDirty("TimingTimezone", MainSoftData.TimingTimezone)
    CheckAndAddDirty("Theme", MainSoftData.Theme)
    ; §23 网络触发：端口（热生效走总线调和，NetworkServer.OnConfigChanged 自动重绑定）
    CheckAndAddDirty("NetworkPort", MainSoftData.NetworkPort)

    ; 工具设置
    CheckAndAddDirty("ToolCheckHotKey", MainSoftData.ToolCheckHotkey)
    CheckAndAddDirty("RecordMacroHotKey", MainSoftData.ToolRecordMacroHotKey)
    for def in ToolShortcutDefs()
        CheckAndAddDirty(def.f, MainSoftData.%def.f%)
    CheckAndAddDirty("RecordKeyboard", MainSoftData.RecordKeyboard)
    CheckAndAddDirty("RecordMouse", MainSoftData.RecordMouse)
    CheckAndAddDirty("RecordJoy", MainSoftData.RecordJoy)
    CheckAndAddDirty("RecordMouseTrail", MainSoftData.RecordMouseTrail)
    CheckAndAddDirty("RecordMouseTrailSpeed", MainSoftData.RecordMouseTrailSpeed)
    CheckAndAddDirty("RecordHoldMuti", MainSoftData.RecordHoldMuti)
    CheckAndAddDirty("RecordAutoLoosen", MainSoftData.RecordAutoLoosen)
    CheckAndAddDirty("RecordJoyInterval", MainSoftData.RecordJoyInterval)
    CheckAndAddDirty("RecordShowBorder", MainSoftData.RecordShowBorder)
    CheckAndAddDirty("RecordShowToolbar", MainSoftData.RecordShowToolbar)
    CheckAndAddDirty("RecordBackground", MainSoftData.RecordBackground)
    CheckAndAddDirty("RecordBackgroundWin", MainSoftData.RecordBackgroundWin)
    CheckAndAddDirty("OCRType", MainSoftData.OCRTypeValue)
    CheckAndAddDirty("OcrLayout", MainSoftData.OcrLayout)
    CheckAndAddDirty("RapidOcrModel", MainSoftData.RapidOcrModel)
    CheckAndAddDirty("TesseractOcrLanguage", MainSoftData.TesseractOcrLanguage)
    CheckAndAddDirty("WindowsOcrLanguage", MainSoftData.WindowsOcrLanguage)
    CheckAndAddDirty("ExcelBackend", MainSoftData.ExcelBackend)

    ; 状态设置（这些每次都变化，始终写入）
    CheckAndAddDirty("Lang", MainSoftData.Lang)
    CheckAndAddDirty("FontType", MainSoftData.FontType)
    CheckAndAddDirty("UiScale", MainSoftData.UiScale)
    CheckAndAddDirty("JoyType", MainSoftData.JoyType)
    CheckAndAddDirty("TriggerJoyType", MainSoftData.TriggerJoyType)
    CheckAndAddDirty("JoyLtRtAsButton", MainSoftData.HasProp("JoyLtRtAsButton") ? MainSoftData.JoyLtRtAsButton : true)
    CheckAndAddDirty("PreferredMacroEditor", MainSoftData.PreferredMacroEditor)
    CheckAndAddDirty("MacroTotalCount", MySoftData.MacroTotalCount)
    CheckAndAddDirty("HasSaved", true)

    ; CMD窗口设置
    CheckAndAddDirty("CMDPosX", MainSoftData.CMDPosX)
    CheckAndAddDirty("CMDPosY", MainSoftData.CMDPosY)
    CheckAndAddDirty("CMDWidth", MainSoftData.CMDWidth)
    CheckAndAddDirty("CMDHeight", MainSoftData.CMDHeight)
    CheckAndAddDirty("CMDBGColor", MainSoftData.CMDBGColor)
    CheckAndAddDirty("CMDRunBGColor", MainSoftData.CMDRunBGColor)
    CheckAndAddDirty("CMDShowKeys", MainSoftData.CMDShowKeys)
    CheckAndAddDirty("MonitorHideFromRemote", MainSoftData.MonitorHideFromRemote)
    CheckAndAddDirty("CMDTransparency", MainSoftData.CMDTransparency)
    CheckAndAddDirty("CMDFontColor", MainSoftData.CMDFontColor)
    CheckAndAddDirty("CMDFontSize", MainSoftData.CMDFontSize)
    ; 内联设置不再经过各独立设置窗口的 SaveData，统一保存这些字段。
    for key in ["LogDir", "StartTipAudio", "EndTipAudio", "StopTipAudio",
        "FixedMenuWheel", "MenuWheelShowTooltip", "MenuWheelSelectMode", "MenuWheelScale", "MenuWheelAlpha",
        "UIPanelShowOnActive",
        "UIPanelBtnWidth", "UIPanelBtnHeight", "UIPanelFontSize", "UIPanelCols", "UIPanelBall", "UIPanelBallPos", "UIPanelPos",
        "CountDownFontSize", "CountDownBackgroundAlpha", "CountDownStyle", "CountDownPadZero", "CountDownShowName", "CountDownShowBackground"]
        CheckAndAddDirty(key, MainSoftData.%key%)

    ; 只写入实际发生变化的配置项（性能提升80%+）
    for key in MacroStatusSettings.Defaults()
        CheckAndAddDirty(key, MainSoftData.%key%)
    for key in ["IsOpenListenVar", "ListenVarPos", "VarListenTop", "VarListenInteractive", "VarListenWidth", "VarListenHeight", "VarListenTransparency", "VarMonitorCollapsed", "VarFloatPos"]
        CheckAndAddDirty(key, MainSoftData.%key%)
    for key, value in dirtySettings {
        CfgWrite(value, SettingFile, SettingSection, key)
    }
    ; 运行时通道表已是最新，这里只把它序列化留给下次启动读
    MainSoftData.LogChannelLevels := RMTLogChannelConfigString()

    ; 设置中心：主题方案与颜色 1~14 走 AppThemeUtil 自有落盘格式（[ThemeColors] + [UserSettings] AppTheme），
    ; 与「主题选项」窗口一致；此处统一在「应用并保存」时落盘。
    try {
        if (IsSet(MainSoftData) && MainSoftData.HasProp("AppTheme"))
            AppThemeUtil.SaveToToml()
    }

    ; §17 保存后不再弹窗/重启：宏表已即时落盘，全局设置走热重载；需要整进程重启用侧栏「重启」
    BindToolShortcuts()
    try {
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin.HasMethod("_ApplyGlobalSearchHotkey"))
            MyMainWin._ApplyGlobalSearchHotkey()
    }
    HotReloadPublish(0, 0)
    ; 总线是 SetTimer(-1) 异步 flush，保存后端口要立刻生效就得同步调和一次。
    ; 幂等：后续总线 flush 再调不会重复绑定（running/port 已一致时直接返回）。
    try MyNetworkServer.OnConfigChanged(0, 0)
    MacroStatusGui.ApplySettings()
    MyVarListenGui.ApplySettings()
    MyCMDTipGui.ApplySettings()
    SetCMDTipValue(MySoftData.CMDTip)
    try MyMainWin.ClearSettingDirty()
    if ItemMacroEditors.drafts.Count
        try MyMainWin.MarkSettingDirty("宏指令编辑器")
    Toast.Success(GetLang("配置已保存"))
    return true
}

CheckValueSettingValid(Name, Value) {
    if (!IsInteger(Value)) {
        RmtDialog.Info(Format("{}{}", Name, GetLang("只能是整数")))
        return false
    }
    return true
}

CheckAllValueSettingValid(threadCount) {
    if (!CheckValueSettingValid(GetLang("点击时间(%)"), MainSoftData.HoldFloat))
        return false

    if (!CheckValueSettingValid(GetLang("每次间隔浮动"), MainSoftData.PreIntervalFloat))
        return false

    if (!CheckValueSettingValid(GetLang("间隔指令浮动"), MainSoftData.IntervalFloat))
        return false

    if (!CheckValueSettingValid(GetLang("坐标X(px)"), MainSoftData.CoordXFloat))
        return false

    if (!CheckValueSettingValid(GetLang("坐标Y浮动"), MainSoftData.CoordYFloat))
        return false

    if (!IsInteger(threadCount) || Integer(threadCount) < -1) {
        RmtDialog.Info(GetLang("多线程数请输入 -1、0 或正整数。"))
        return false
    }

    ; §23 P2-1：端口 1-65535 范围校验（非法值如 99999 会被 htons 截断为 34463，静默监听错端口）。
    ; 拒绝本次保存并还原为 TOML 中上次有效值（TOML 读取端仍有钳制兜底），同时回写 UI 输入框。
    if (!NetworkIsValidPort(MainSoftData.NetworkPort)) {
        RmtDialog.Info(GetLang("网络触发端口必须是 1-65535 之间的整数，本次保存已取消，端口已还原为上次有效值。"))
        MainSoftData.NetworkPort := NetworkNormalizePort(CfgRead(SettingFile, SettingSection, "NetworkPort", 16888))
        return false
    }

    return true
}

; WINDOWPLACEMENT（44 字节）：按系统常见做法存普通态矩形 + showCmd/flags。
RmtWinPlacementBuf() {
    buf := Buffer(44, 0)
    NumPut("UInt", 44, buf, 0)
    return buf
}

RmtGetWinPlacement(hwnd) {
    if (!hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
        return ""
    buf := RmtWinPlacementBuf()
    if (!DllCall("user32\GetWindowPlacement", "Ptr", hwnd, "Ptr", buf, "Int"))
        return ""
    return {
        flags: NumGet(buf, 4, "UInt"),
        showCmd: NumGet(buf, 8, "UInt"),
        minX: NumGet(buf, 12, "Int"), minY: NumGet(buf, 16, "Int"),
        maxX: NumGet(buf, 20, "Int"), maxY: NumGet(buf, 24, "Int"),
        left: NumGet(buf, 28, "Int"), top: NumGet(buf, 32, "Int"),
        right: NumGet(buf, 36, "Int"), bottom: NumGet(buf, 40, "Int")
    }
}

; 只写普通态矩形（始终 SW_SHOWNORMAL）。最大化必须走引擎 WindowState，
; 才能进 WM_GETMINMAXINFO / PrepareMaximizedLayoutConstraints；裸 SetWindowPlacement(Maximize)
; 在 WindowChrome 窗上容易出现底边白边、内容被拉长（旧问题，恢复最大化后更易复现）。
RmtSetWinPlacement(hwnd, place) {
    if (!IsObject(place) || !hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
        return false
    buf := RmtWinPlacementBuf()
    NumPut("UInt", Integer(place.flags) & ~0x0003, buf, 4)  ; 清 SETMINPOSITION / RESTORETOMAXIMIZED
    NumPut("UInt", 1, buf, 8)  ; SW_SHOWNORMAL
    NumPut("Int", place.minX, buf, 12), NumPut("Int", place.minY, buf, 16)
    NumPut("Int", place.maxX, buf, 20), NumPut("Int", place.maxY, buf, 24)
    NumPut("Int", place.left, buf, 28), NumPut("Int", place.top, buf, 32)
    NumPut("Int", place.right, buf, 36), NumPut("Int", place.bottom, buf, 40)
    return !!DllCall("user32\SetWindowPlacement", "Ptr", hwnd, "Ptr", buf, "Int")
}

; 把最小化记录归一成下次应显示的状态（1 普通 / 3 最大化）。
RmtNormalizeShowCmd(place) {
    showCmd := Integer(place.showCmd)
    if (showCmd = 2 || showCmd = 6)
        return (Integer(place.flags) & 0x2) ? 3 : 1
    if (showCmd = 3)
        return 3
    return 1
}

_RmtPlacementOnScreen(place) {
    w := place.right - place.left, h := place.bottom - place.top
    if (w < 400 || h < 300)
        return false
    if (w > SysGet(78) || h > SysGet(79))
        return false
    ; WINDOWPLACEMENT 的坐标以工作区为基准，不能再扣除顶部或左侧的任务栏。
    return RmtMainTitleOnScreen(place.left, place.top, place.right, true)
}

; 虚拟桌面外框包含屏幕之间的空白区。至少保留一段可拖动的标题栏。
RmtMainTitleOnScreen(left, top, right, workspaceCoords := false) {
    loop MonitorGetCount() {
        try {
            if (workspaceCoords)
                MonitorGet(A_Index, &l, &t, &r, &b)
            else
                MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
        }
        catch
            continue
        if (Min(right, r) - Max(left, l) >= 160 && top >= t - 12 && top <= b - 32)
            return true
    }
    return false
}

; LastWinPos：WPπshowCmdπLπTπRπBπflags；兼容旧四段。
ParseLastWinPlacement() {
    raw := Trim(CfgRead(SettingFile, SettingSection, "LastWinPos", ""))
    if (raw = "")
        return ""
    parts := StrSplit(raw, "π")
    if (parts.Length >= 7 && Trim(parts[1]) = "WP"
        && IsNumber(parts[2]) && IsNumber(parts[3]) && IsNumber(parts[4])
        && IsNumber(parts[5]) && IsNumber(parts[6]) && IsNumber(parts[7])) {
        place := {
            flags: Integer(parts[7]), showCmd: Integer(parts[2]),
            minX: -1, minY: -1, maxX: -1, maxY: -1,
            left: Integer(parts[3]), top: Integer(parts[4]),
            right: Integer(parts[5]), bottom: Integer(parts[6])
        }
        return _RmtPlacementOnScreen(place) ? place : ""
    }
    pos := GetLastWinPosFromParts(parts)
    if (pos.Length < 4)
        return ""
    place := {
        flags: 0, showCmd: 1,
        minX: -1, minY: -1, maxX: -1, maxY: -1,
        left: Integer(pos[1]), top: Integer(pos[2]),
        right: Integer(pos[1] + pos[3]), bottom: Integer(pos[2] + pos[4])
    }
    return _RmtPlacementOnScreen(place) ? place : ""
}

WasLastWinMaximized() {
    place := ParseLastWinPlacement()
    return IsObject(place) && RmtNormalizeShowCmd(place) = 3
}

SaveCurWinPos(flush := false) {
    ; GetWindowPlacement 在最大化时仍给出普通态矩形，这是桌面软件的常规做法。
    hwnd := 0
    if (IsSet(MainSoftData) && IsObject(MainSoftData.MyGui))
        hwnd := MainSoftData.MyGui.Hwnd
    if (!hwnd && IsSet(MyMainWin) && IsObject(MyMainWin.ui))
        hwnd := MyMainWin.ui.wpfHwnd
    place := RmtGetWinPlacement(hwnd)
    if (IsObject(place) && _RmtPlacementOnScreen(place)) {
        showCmd := RmtNormalizeShowCmd(place)
        flags := Integer(place.flags) & ~0x0001
        if (showCmd = 3)
            flags |= 0x2  ; 显式记「恢复为最大化」，避免只靠瞬时 showCmd=2
        else
            flags &= ~0x2
        saved := "WP" "π" showCmd "π" place.left "π" place.top "π" place.right "π" place.bottom "π" flags
        CfgWrite(saved, SettingFile, SettingSection, "LastWinPos")
    }

    if (IsSet(MyVarListenGui) && MyVarListenGui.Gui != "") {
        try {
            MyVarListenGui.Gui.GetPos(&vx, &vy, &vw, &vh)
            CfgWrite(Format("{}π{}", vx, vy), SettingFile, SettingSection, "ListenVarPos")
        }
    }
    if (flush)
        try CfgFlushAll()
    return true
}

; 句柄就绪后只校正普通态矩形。最大化由调用方走引擎 WindowState，避免 Chrome 底边白边。
ApplyLastWinPos(hwnd := 0) {
    place := ParseLastWinPlacement()
    if (!IsObject(place))
        return false
    if (!hwnd) {
        if (IsSet(MainSoftData) && IsObject(MainSoftData.MyGui))
            hwnd := MainSoftData.MyGui.Hwnd
        if (!hwnd && IsSet(MyMainWin) && IsObject(MyMainWin.ui))
            hwnd := MyMainWin.ui.wpfHwnd
    }
    return RmtSetWinPlacement(hwnd, place)
}

OnTabValueChanged(*) {
    ; 滑块已删除；当前页索引由 MainWin.OnTabChanged 同步到 MainSoftData.TableIndex
}

SwapTableContent(tableItem, indexA, indexB) {
    ; 对象化：条目所有字段（持久+运行时）都挂在 MacroItem 对象上，
    ; 交换数组元素即完成全部字段同步移动，无需逐数组交换
    temp := tableItem.Items[indexA]
    tableItem.Items[indexA] := tableItem.Items[indexB]
    tableItem.Items[indexB] := temp
    tableItem.RebuildIndex()
}

PluginInit() {
    global MyWorkPool := WorkPool()
    global MyChineseOcr := 0  ; 懒加载：首次使用时才初始化
    global MyEnglishOcr := 0   ; 懒加载：首次使用时才初始化
    global MyPToken := Gdip_Startup()

    InitViGEmPlugin()
    global OpenCvLoadFailureHandler := ShowOpenCvLoadFailure
}

; ---------- 图形宏分支调度：主进程版 ----------
; Worker 版在 Thread\WorkUtil.ahk（同名两个函数），由包含链决定用哪一份，
; 共享代码（Main\Util\GraphMacroUtil.ahk）里不再出现角色判断。

ShouldUseGraphWorkers() {
    return WorkPoolEnabled()
}

; 把「第一个之外」的分支丢进本进程的线程池（任务队列存 TableID/ItemID，cmd 用 R1 IPC 编码）
RunBranchDispatch(tableItem, index, branches, fromStart) {
    global MyWorkPool
    tableID := tableItem.ID
    itemID := tableItem.Items[index].ID
    previousCritical := A_IsCritical
    Critical("On")
    try {
        if (!MyWorkPool.taskQueue.TryBranches(tableID, itemID, branches, 2))
            return "serial"
        tableItem.Items[index].GraphBranchCount += branches.Length - 1
    } finally Critical(previousCritical)
    MyWorkPool.Dispatch()
}

; 只关闭本进程持有的实际设备，不按 XInput 编号移除手柄。
RmtJoyOutputClose(*) {
    global ViGJoy, CurViGJoyType, RmtJoyDpadDirection
    ViiperGamepad.Close()
    if (IsSet(ViGJoy) && IsObject(ViGJoy))
        ViGJoy.Close()
    ViGJoy := 0
    CurViGJoyType := ""
    RmtJoyDpadDirection := "None"
    try PeripheralHost.JoyEvent("Reset", "", 0)
}

; 切换驱动或类型时先松开并断开旧设备，避免残留设备占用 XInput 槽位。
RmtJoyOutputPrepare() {
    global ViGJoy, RmtJoyDpadDirection
    static active := ""
    selected := RmtJoyOutputLabel(MainSoftData.JoyType)
    if (active == selected)
        return
    RmtJoyDpadDirection := "None"
    ViiperGamepad.Close()
    if (IsSet(ViGJoy) && IsObject(ViGJoy)) {
        for name, button in ViGJoy.Buttons
            try button.SetState(0)
        for name, axis in ViGJoy.Axes
            try axis.SetState(name == "LT" || name == "RT" ? 0 : 50)
        try ViGJoy.Dpad.SetState("None")
    }
    RmtJoyOutputClose()
    active := selected
}

InitViGEmPlugin(force := false) {
    global ViGJoy, CurViGJoyType
    static initializing := false, exitBound := false
    ; Connect 等待枚举时会 Sleep；阻止定时器/热键重入后再创建一台设备。
    if (initializing)
        return false
    initializing := true
    try {
        if (!exitBound) {
            OnExit(RmtJoyOutputClose)
            exitBound := true
        }
        return InitTarget()
    } finally initializing := false

    InitTarget() {
        JoyDebugLog(Format("PluginInit HasJoyMacro={} MutiThreadNum={} WorkPoolEnabled={} IsAdmin={} Script={}"
            , MySoftData.HasJoyMacro, MainSoftData.MutiThreadNum, WorkPoolEnabled(), A_IsAdmin, RmtPaths.ScriptFile), "init")
        if (!force && !MySoftData.HasJoyMacro) {
            JoyDebugLog("PluginInit skip ViGEm (HasJoyMacro=false); will lazy-create on first Joy send", "init")
            return
        }

        ; 启动预热也遵守宏/模块禁用状态；实际运行仍允许按需创建设备。
        if (!force && InStr(RmtJoyOutputLabel(MainSoftData.JoyType), "VIIPER-") == 1
            && !RmtViiperSetup.NeedsService(true))
            return

        global ViGJoy, CurViGJoyType
        RmtJoyOutputPrepare()
        selected := RmtJoyOutputLabel(MainSoftData.JoyType)
        if (IsSet(ViGJoy) && IsObject(ViGJoy) && CurViGJoyType == selected)
            return true
        if (!RmtJoyOutputReady())
            return false
        isDS4 := RmtJoyOutputIsPS()
        try {
            if (InStr(MainSoftData.JoyType, "VIIPER-") == 1) {
                ViiperGamepad.Ensure(MainSoftData.JoyType)
                CurViGJoyType := MainSoftData.JoyType
                return true
            }
            ViiperGamepad.Close()
            target := isDS4 ? ViGEmDS4() : ViGEmXb360()
        } catch as error {
            JoyDebugLog("PluginInit 虚拟手柄初始化失败: " error.Message, "init")
            if (IsObject(DirectCommandScope()))
                throw error
            RmtDialog.Info(error.Message)
            return false
        }
        ; 仅在设备完整初始化后发布，失败时保留未初始化状态，安装驱动后可重试。
        ViGJoy := target
        CurViGJoyType := RmtJoyOutputLabel(MainSoftData.JoyType)
        JoyDebugLog(Format("PluginInit {} created InstanceOK=true DllPath={}"
            , isDS4 ? "ViGEmDS4" : "ViGEmXb360"
            , IsSet(ViGEmDllPath) ? ViGEmDllPath : "(unset)"), "init")
        if (target.HasOwnProp("XInputSlot"))
            JoyDebugLog("PluginInit Xbox XInputSlot=" target.XInputSlot, "init")
        ; 反回环无需在此武装：已在读取源头 GI_CollectStates 过滤 PID=0x028E(ViGEm) 处理。
        return true
    }
}

ShowOpenCvLoadFailure(ocvReason) {
    JoyDebugLog(Format("OpenCV 插件初始化失败：{}", ocvReason), "init")
    ; 错误窗口保留反馈入口和完整诊断；主提示使用多语言资源。
    try MyErrorMsgBoxGui.ShowGui(Format(GetLang("OpenCV 插件不可用，抓图/搜图等功能将无法使用：`n`n{}"), ocvReason)
        . (VcRuntimeCanRepairOpenCv(OpenCvEnsureLoadError) ? "`n`n" GetLang("可尝试安装或修复 Microsoft Visual C++ 运行库。") : "")
        . "`n`n请点击下方“反馈”，提交此错误及诊断信息，并补充是否首次运行、此前是否正常。"
        . "`n也可通过日志中心提供本次 OpenCV 错误附近的日志。`n`n加载诊断：`n" OpenCvEnsureDiagnostics)
}

global RMT_Http := ""
global RMT_Discourse := ""
global RMT_StatusPollFn := ""

; 仅由启动链及首次开启在线功能触发；本次使用的上报状态跨应用内重启保留。
ReportRMTStatus(trigger := "startup") {
    global RMT_Http, RMT_StatusPollFn
    ; 在线功能的切换、还原和下载确认都走这里。天气受在线开关控制，独立于使用状态上报。
    if (trigger == "online-enabled")
        try PetWeather.Sync()
    RmtEventFeed.Start()
    if (!RmtDataReportSession.CanReport(trigger))
        return
    if (!IsObject(RMT_Http)) {
        try RMT_Http := GetRmtAssembly().CreateInstance("RMT.Http")
        catch as e {
            JoyDebugLog("RMT Http 插件初始化失败：" e.Message, "init")
            return
        }
    }
    if (!IsObject(RMT_Http) || !RmtDataReportSession.CanReport(trigger))
        return
    ; 异步请求也只发起一次，网络失败不因反复勾选而重复提交。
    RmtDataReportSession.Sent := true
    try {
        RMT_Http.BeginGetStatus(RMT_VERSION_DISPLAY, GetClientLanguageCode(), RmtPaths.Script())
        RMT_StatusPollFn := PollRMTServerStatus
        SetTimer(RMT_StatusPollFn, 200)
    }
}

; 轮询异步 GetStatus 结果
PollRMTServerStatus(*) {
    global RMT_Http, RMT_StatusPollFn
    if (!IsObject(RMT_Http)) {
        if (RMT_StatusPollFn != "")
            SetTimer(RMT_StatusPollFn, 0)
        return
    }
    try {
        st := Integer(RMT_Http.GetStatusState())
    } catch {
        if (RMT_StatusPollFn != "")
            SetTimer(RMT_StatusPollFn, 0)
        return
    }
    if (st = 1)
        return
    if (RMT_StatusPollFn != "")
        SetTimer(RMT_StatusPollFn, 0)
    ; 离线或请求失败时返回空串，沿用本地赞助名单。
    if (st = 2)
        try ApplyRMTServerRsp(RMT_Http.TakeStatusResult())
}

; 惰性取得 AI CLR 实例（初始化失败时可再试编译加载）
GetRmtAi() {
    global RMT_Ai
    if (IsObject(RMT_Ai)) {
        RMT_Ai.SetArtifactDirectory(RmtPaths.Join(AiAssist.AiWorkspaceRoot(), "Artifacts"))
        return RMT_Ai
    }
    if (!HasDotNetFramework())
        throw Error(GetLang("需要安装 .NET Framework 4 才能使用若小兔"))
    RMT_Ai := GetRmtAssembly().CreateInstance("RMT.AiAssist")
    if (!IsObject(RMT_Ai))
        throw Error(GetLang("无法创建 RMT.AiAssist，请重新编译 Plugins\RMT\RMT.dll"))
    RMT_Ai.SetArtifactDirectory(RmtPaths.Join(AiAssist.AiWorkspaceRoot(), "Artifacts"))
    return RMT_Ai
}

; 惰性取得 Discourse 只读客户端实例（供共享中心使用）
GetDiscourse() {
    global RMT_Discourse
    if (IsObject(RMT_Discourse))
        return RMT_Discourse
    if (!HasDotNetFramework())
        throw Error(GetLang("需要安装 .NET Framework 4 才能使用共享功能"))
    RMT_Discourse := GetRmtAssembly().CreateInstance("RMT.Discourse")
    if (!IsObject(RMT_Discourse))
        throw Error(GetLang("无法创建 RMT.Discourse，请重新编译 Plugins\RMT\RMT.dll"))
    return RMT_Discourse
}

; 共享站点地址：TOML 优先（可迁移时只改配置），默认现站点
GetShareServerUrl() {
    global SettingFile, SettingSection
    url := ""
    try url := Trim(CfgRead(SettingFile, SettingSection, "ShareServerUrl", ""))
    if (url == "")
        url := "https://forum.ruomengtu.com"
    return RTrim(url, "/")
}

; 反馈分类 id：bug = bug反馈(42)，idea = 功能建议(44)，都可被 TOML 覆盖
GetFeedbackCategoryId(kind := "bug") {
    global SettingFile, SettingSection
    key := (kind = "idea") ? "FeedbackIdeaCategoryId" : "FeedbackBugCategoryId"
    def := (kind = "idea") ? "44" : "42"
    id := ""
    try id := Trim(CfgRead(SettingFile, SettingSection, key, ""))
    if (id == "" || !IsNumber(id))
        id := def
    return Integer(id)
}

; 共享分类 id：默认「共享」分类（id 41），可被 TOML 覆盖
GetShareCategoryId() {
    global SettingFile, SettingSection
    id := ""
    try id := Trim(CfgRead(SettingFile, SettingSection, "ShareCategoryId", ""))
    if (id == "" || !IsNumber(id))
        id := "41"
    return Integer(id)
}

; 上传鉴权：apiUser 非空 = Api-Key+Api-Username 模式；空 = User-Api-Key 模式
; 正常路径由设置页「登录论坛」授权后自动写入（用户密钥模式，apiUser 留空）。
; ShareApiUser 仅在需要「管理员 Key 模式」时手工修改 TOML 配置 —— UI 上已不提供该输入框，避免误填导致 403。
GetShareApiUser() {
    global SettingFile, SettingSection
    v := ""
    try v := Trim(CfgRead(SettingFile, SettingSection, "ShareApiUser", ""))
    return v
}

GetShareApiKey() {
    global SettingFile, SettingSection
    v := ""
    try v := Trim(CfgRead(SettingFile, SettingSection, "ShareApiKey", ""))
    return v
}

SetShareAuth(apiUser, apiKey) {
    global SettingFile, SettingSection
    CfgWrite(apiUser, SettingFile, SettingSection, "ShareApiUser")
    CfgWrite(apiKey, SettingFile, SettingSection, "ShareApiKey")
}

ApplyRMTServerRsp(rspStr) {
    global RMT_Sponsors, MyMainWin
    if (rspStr = "")
        return
    try {
        rsp := JSON.parse(rspStr)
        if (rsp.Has("sponsors") && rsp["sponsors"] is Array) {
            RMT_Sponsors := ParseSponsorList(rsp["sponsors"])
            SaveSponsorList(rsp["sponsors"])
        }
        if (IsObject(MyMainWin))
            MyMainWin.ApplyThankSponsors()
    }
}

; 名单与启动上报解耦：重载、离线时沿用缓存，首次使用显示服务端的默认占位项。
LoadSponsorList() {
    try {
        cached := JSON.parse(FileRead(RmtPaths.Cache("Sponsors.json"), "UTF-8"))
        if (cached is Array) {
            list := ParseSponsorList(cached)
            if (!cached.Length || list.Length)
                return list
        }
    }
    return ParseSponsorList([])
}

SaveSponsorList(list) {
    try {
        file := FileOpen(RmtPaths.Cache("Sponsors.json"), "w", "UTF-8")
        try file.Write(JSON.stringify(list, 0))
        finally file.Close()
    }
}

; 赞助 logo 统一放在 Common/Sponsor.zip 根目录。
GetSponsorLogoBundleUrl() {
    return RmtAssetsBaseUrl("Common") "Sponsor.zip"
}

; 回包 logo 只取文件名，例如 12324.png
SponsorLogoFileName(logo) {
    logo := Trim(logo)
    if (logo == "")
        return ""
    if (RegExMatch(logo, "i)^https?://")) {
        logo := RegExReplace(logo, "[?#].*$", "")
        pos := InStr(logo, "/", , -1)
        if (pos)
            logo := SubStr(logo, pos + 1)
    }
    logo := RegExReplace(logo, "^[\\/]+")
    if (InStr(logo, "/") || InStr(logo, "\") || InStr(logo, ".."))
        return ""
    if (!RegExMatch(logo, "i)\.(png|jpe?g|gif|webp|bmp)$"))
        return ""
    if (!RmtPaths.ValidName(logo))
        return ""
    return logo
}

; 感谢页仅向 XAML 传入可解码图片；空文件、错误页及损坏缓存均按缺图处理。
; GDI+ 已由 PluginInit 初始化，校验后立即释放，避免锁住后续缓存修复。
RmtThankImageValid(path, minWidth := 1, minHeight := 1) {
    bitmap := 0
    try {
        if (!FileExist(path) || FileGetSize(path) = 0)
            return false
        status := DllCall("gdiplus\GdipCreateBitmapFromFile", "wstr", path, "ptr*", &bitmap, "uint")
        if (status != 0 || !bitmap)
            return false
        width := 0, height := 0
        return DllCall("gdiplus\GdipGetImageWidth", "ptr", bitmap, "uint*", &width, "uint") = 0
            && DllCall("gdiplus\GdipGetImageHeight", "ptr", bitmap, "uint*", &height, "uint") = 0
            && width >= minWidth && height >= minHeight
    } catch {
        return false
    } finally {
        if (bitmap)
            DllCall("gdiplus\GdipDisposeImage", "ptr", bitmap)
    }
}

; 本地已有则直接用；缺图时下载一次 Sponsor.zip，再提取所需图片。
EnsureSponsorLogo(logo, allowDownload := true) {
    static bundleReady := false, busy := false, retryAfter := 0
    name := SponsorLogoFileName(logo)
    if (name == "")
        return ""
    path := RmtPaths.Sponsor(name)
    dir := RmtPaths.Parent(path)
    if (name = "rmt.png" && !RmtThankImageValid(path)) {
        try {
            if (!DirExist(dir))
                DirCreate(dir)
            FileInstall "Images\Soft\rmt.png", path, 1
        }
    }
    if (RmtThankImageValid(path))
        return path
    if (!allowDownload || busy || (!bundleReady && A_TickCount < retryAfter))
        return ""
    busy := true
    try {
        bundle := RmtPaths.Cache("Sponsor.zip")
        pg := RmtSilentDownloadProgress()
        if (!bundleReady) {
            retryAfter := A_TickCount + 60000
            if (FileExist(bundle))
                FileDelete(bundle)
            if (DownloadResourceWithRetry(GetSponsorLogoBundleUrl(), bundle, 60, pg) != "ok")
                return ""
            bundleReady := true
        }
        files := [{entry: name, fullPath: path}]
        if (RmtExtractAssetBundle(bundle, files, pg) != "ok")
            return ""
        return RmtThankImageValid(path) ? path : ""
    } catch as e {
        try RMTLogDiag("资源", "解析资源路径失败: " e.Message)
        return ""
    } finally {
        busy := false
    }
}

_RspText(v) {
    if (v == "" || IsObject(v))
        return ""
    return Trim(String(v))
}

_RspMapText(m, key) {
    if (!(m is Map) || !m.Has(key))
        return ""
    return _RspText(m[key])
}

; 归一化 getstatus.sponsors，真实赞助保留顺序，id=-1 的占位项仅保留一个并固定在末尾。
ParseSponsorList(arr) {
    list := []
    if (!(arr is Array))
        return list
    placeholder := Map("id", -1, "name", "这个位置，期待您的 Logo！", "logo", "rmt.png", "url", "", "desc", "", "ext", [])
    hasPlaceholder := false
    for item in arr {
        if (!(item is Map))
            continue
        name := _RspMapText(item, "name")
        desc := _RspMapText(item, "desc")
        logo := SponsorLogoFileName(_RspMapText(item, "logo"))
        url := _RspMapText(item, "url")
        if (!RegExMatch(url, "i)^https?://"))
            url := ""
        if (name == "" && desc == "" && logo == "")
            continue
        tags := []
        if (item.Has("ext") && item["ext"] is Array) {
            for e in item["ext"] {
                if (!(e is Map))
                    continue
                k := _RspMapText(e, "key")
                val := _RspMapText(e, "value")
                if (k == "" && val == "")
                    continue
                tags.Push(k != "" && val != "" ? (k . ": " . val) : (val != "" ? val : k))
            }
        }
        id := item.Has("id") ? item["id"] : ""
        if (_RspText(id) == "-1") {
            if (!hasPlaceholder) {
                placeholder := Map("id", -1, "name", name != "" ? name : placeholder["name"],
                    "logo", logo != "" ? logo : placeholder["logo"], "url", url, "desc", desc, "ext", tags)
                hasPlaceholder := true
            }
        } else
            list.Push(Map("id", id, "name", name, "logo", logo, "url", url, "desc", desc, "ext", tags))
    }
    list.Push(placeholder)
    return list
}

HasDotNetFramework() {
    try {
        fwDir := RmtPaths.Windows("Microsoft.NET\Framework" (A_PtrSize = 8 ? "64" : ""))
        loop files RmtPaths.Join(fwDir, "*"), "D" {
            if (FileExist(RmtPaths.Join(A_LoopFilePath, "mscorlib.dll")) && StrCompare(A_LoopFileName, "v4.0") >= 0)
                return true
        }
    }
    return false
}

OnToolAlwaysOnTop(*) {
    global MySoftData, MainSoftData
    state := UIControls.AlwaysOnTop.Value
    if (state) {
        MainSoftData.MyGui.Opt("+AlwaysOnTop")
    }
    else {
        MainSoftData.MyGui.Opt("-AlwaysOnTop")
    }
}

InitFilePath() {
    if (!DirExist(RmtPaths.App("Setting"))) {
        DirCreate(RmtPaths.App("Setting"))
    }
    profileDir := RmtPaths.Profile(MySoftData.CurSettingName)
    if (!DirExist(profileDir)) {
        DirCreate(profileDir)
        Compat_WriteVersion(profileDir, Compat_CurrentVersion())
    } else {
        ; 在任何默认宏表写入之前迁移直接覆盖安装的旧方案。
        Compat_UpgradeDir(profileDir, true, , true)
    }

    if (!DirExist(RmtPaths.Join(profileDir, "Images\UseExplain"))) {
        DirCreate(RmtPaths.Join(profileDir, "Images\UseExplain"))
    }

    if (!DirExist(RmtPaths.Join(profileDir, "Images\ScreenShot"))) {
        DirCreate(RmtPaths.Join(profileDir, "Images\ScreenShot"))
    }

    filePath := RmtPaths.Join(profileDir, "使用说明&署名.txt")
    if (!FileExist(filePath)) {
        explainSection := "Instructions for Use & Attribution"
        CfgWrite("", filePath, explainSection, "Author")
        CfgWrite("", filePath, explainSection, "Effect")
        CfgWrite("", filePath, explainSection, "Operation")
        notice := Format("{}`n{}`n{}", GetLang("协议：CC BY - NC - SA 4.0"), GetLang("原始来源：RMT(若梦兔) 软件导出"), GetLang("说明：仅限非商业用途，转载请注明来源并保持相同协议"))
        CfgWrite(notice, filePath, explainSection, "Notice")
        Cfg_FlushFile(filePath)
    }

    if (!DirExist(RmtPaths.Image())) {
        DirCreate(RmtPaths.Image())
    }
    if (!DirExist(RmtPaths.Image("Soft"))) {
        DirCreate(RmtPaths.Image("Soft"))
    }

    if (!DirExist(RmtPaths.Image("ScreenShot"))) {
        DirCreate(RmtPaths.Image("ScreenShot"))
    }

    if (!DirExist(RmtPaths.Image("FreePaste"))) {
        DirCreate(RmtPaths.Image("FreePaste"))
    }

    InitDataFilePaths()
}

StopMacro(tableItem, itemIndex, playStopTip := false, source := "") {
    if (!IsObject(tableItem))
        tableItem := GetTableByID(String(tableItem))
    if (!tableItem)
        return
    if (IsObject(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, itemIndex.ID)
    } else if (!IsNumber(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, String(itemIndex))
    }
    if (itemIndex < 1)
        return
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    if (playStopTip)
        MacroCueRules.PlayPhase(item, "stop")
    item.GraphBranchCount := 0
    FeedbackDiagnostics.Macro(tableItem, itemIndex, "停止", source)

    ; 多线程：搜图等 DllCall 会卡住 Worker，协作式 Killed/ST 不可靠，直接杀进程
    if (WorkPoolEnabled()) {
        hasWork := item.IsWorkIndex || MyWorkPool.HasItemWork(tableItem.ID, item.ID)
        if (hasWork) {
            MyWorkPool.ForceStopItem(tableItem.ID, item.ID)
            return
        }
    }

    ; 主进程内执行的宏：置 Killed 标记后，宏循环会自行退出并由 FinalizeMacroRun 设置终止状态
    KillTableItemMacro(tableItem, itemIndex)
    if (RuntimeChoice.Key("TriggerType", item.TriggerType) == "开关")
        SetTableItemState(tableItem, itemIndex, 3)
}

; Worker 多分支图形宏：接收 Worker 提交的分支节点列表，入队并分派，回复确认
HandleWorkerGraphBranches(wd, tableID, itemID, nodeArr) {
    previousCritical := A_IsCritical
    Critical("On")
    try {
        if (wd.stopRequested || !wd.taskID || wd.tableID != tableID || wd.itemID != itemID)
            return
        tableItem := GetTableByID(tableID)
        item := GetItemByIndex(tableItem, GetItemIndexInTable(tableItem, itemID))
        if (!item || item.Killed || item.HasOwnProp("Stopping"))
            return
        if (!MyWorkPool.taskQueue.TryBranches(tableID, itemID, nodeArr)) {
            SetTimer(ObjBindMethod(MyWorkPool, "StopRejectedBranches", wd, wd.taskID), -1)
            return
        }
        wd.isGraphBranch := true
        item.GraphBranchCount := Max(1, item.GraphBranchCount) + nodeArr.Length
        ; 确认已入队即可，后续分支可在源 Worker 完成后复用该槽位。
        MyWorkPool.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("GA", tableID, itemID)))
    } finally Critical(previousCritical)
    MyWorkPool.Dispatch()
}

SetGlobalArray(name, value, ignoreExisting := false) => CommitGlobalData("SA", [name, value, ignoreExisting])
CloneGlobalArray(source, name) => SetGlobalArray(name, CloneNestedArray(IsObject(source) ? source : MySoftData.ArrayMap[source]))
DeleteGlobalArray(name) => CommitGlobalData("DA", [name])
ModifyGlobalArray(name, row, index, isArrayValue, value) => CommitGlobalData("MA", [name, row, index, value])
InsertGlobalArray(name, row, index, isArrayValue, value) => CommitGlobalData("IA", [name, row, index, value])
RemoveAtGlobalArray(name, row, index, saveType, saveName) => CommitGlobalData("RA", [name, row, index, saveType, saveName])
SetGlobalVariable(names, values, ignoreExist, expected := 0, deletes := 0) {
    if (!VariableCommit.Apply(names, values, ignoreExist, expected, deletes))
        return false
    SetTimer(RefreshGlobalDataView, -1)
    return true
}
DelGlobalVariable(names) => CommitGlobalData("DV", [names])

; 数组在锁外解析和修改，提交时核对原始 JSON。移除结果与修改后的数组一起写入。
CommitGlobalData(opcode, args) {
    switch opcode {
        case "SV": VariableCommit.Apply(args[1], args[2], args[3])
        case "DV": VariableCommit.Apply([], [], false, 0, args[1])
        case "DA", "SA", "MA", "IA", "RA":
            arrays := MySoftData.ArrayMap
            if (arrays is ShmArrayMap) {
                loop {
                    if (CommitArray(true))
                        break
                    if (Mod(A_Index, 8) == 0)
                        Sleep(1)
                }
            } else {
                previous := A_IsCritical
                Critical("On")
                try CommitArray(false)
                finally Critical(previous)
            }
        default: throw Error("Unknown global data operation")
    }
    SetTimer(RefreshGlobalDataView, -1)

    CommitArray(shared) {
        name := args[1]
        if (shared)
            key := arrays._Key(name)
        if (opcode == "DA") {
            if (shared)
                return VariableCommit.Apply([], [], false, 0, [key])
            if (arrays.Has(name))
                arrays.Delete(name)
            return true
        }
        if (opcode == "SA") {
            ignore := args.Length >= 3 && args[3]
            if (shared)
                return VariableCommit.Apply([key], [JSON.stringify([args[2]])], ignore)
            if (!ignore || !arrays.Has(name))
                arrays[name] := args[2]
            return true
        }
        if (shared) {
            raw := MySoftData.VariableMap[key]
            root := JSON.parse(raw)[1]
        } else
            root := CloneNestedArray(arrays[name])
        target := args[2] == 0 ? root : root[Integer(args[2])]
        index := Integer(args[3])
        switch opcode {
            case "MA": target[index] := args[4]
            case "IA": target.InsertAt(index == 0 ? target.Length + 1 : index, args[4])
            case "RA":
                if (!ArrayIndexInRange(index, target.Length))
                    return true
                removed := target.RemoveAt(index)
        }
        save := opcode == "RA" && args.Length >= 5 && args[5] != ""
        if (shared) {
            names := [key], values := [JSON.stringify([root])]
            if (save && args[4] == "变量") {
                names.Push(args[5])
                values.Push(removed)
            } else if (save && args[4] == "数组") {
                names.Push(arrays._Key(args[5]))
                values.Push(JSON.stringify([removed]))
            }
            return VariableCommit.Apply(names, values, false, Map(key, [raw]))
        }
        arrays[name] := root
        if (save && args[4] == "变量")
            MySoftData.VariableMap[args[5]] := removed
        else if (save && args[4] == "数组")
            arrays[args[5]] := removed
        return true
    }
}

RefreshGlobalDataView() {
    try MyVarListenGui.Refresh()
}

SetCMDTipValue(value) {
    ; 所有关闭入口（指令、设置、编辑器）都先取消本地显示，再通知 Worker。
    if (!value) {
        MyCMDTipGui.Hide()
        MacroStatusGui.Close()
    } else if (MainSoftData.MacroMonitorCollapsed) {
        MyCMDTipGui._HideWindowOnly()
        MacroStatusGui.ApplySettings()
    } else {
        MacroStatusGui.Close()
        MyCMDTipGui.ShowGui("", false)
    }
    if (IsObject(MyWorkPool))
        MyWorkPool.Broadcast("CT", value)
    SyncMonitorButtons()
}

SetMacroMonitorEnabled(value) {
    MySoftData.CMDTip := !!value
    CfgWrite(value ? 1 : 0, SettingFile, SettingSection, "CMDTip")
    SetCMDTipValue(value)
}

SetMacroMonitorCollapsed(value) {
    if (value)
        MacroStatusGui.collapsePoint := MonitorFloatScreenPoint(MyCMDTipGui.ui, "BtnCollapseMonitor")
    MyCMDTipGui.SaveGeometry()
    MainSoftData.MacroMonitorCollapsed := !!value
    CfgWrite(value ? 1 : 0, SettingFile, SettingSection, "MacroMonitorCollapsed")
    SetCMDTipValue(MySoftData.CMDTip)
}

; Click 只响应用户操作，底栏同步 IsChecked 不会反向触发显隐。
OnOverlayClick(state, ctrl, event) {
    host := ctrl == "StatusPet" ? PetHost : PeripheralHost
    checked := state.Get(ctrl, "")
    if (checked = "True" || checked = "False")
        host.SetVisible(checked = "True")
    else
        try MyMainWin.ui.Update(ctrl, "IsChecked", host.Hidden ? "False" : "True")
}

OnMonitorCheckChanged(state, ctrl, event) {
    ; 回写勾选状态也会异步触发事件，忽略重复通知和快速切换时已过期的通知。
    enabled := event == "Checked"
    active := ctrl == "StatusVariableMonitor" ? !!MainSoftData.IsOpenListenVar
        : ctrl == "StatusMacroMonitor" ? !!MySoftData.CMDTip : IsObject(YoloMonitor.Badge)
    if (enabled == active || MyMainWin.ui.Query(ctrl ">IsChecked") != (enabled ? "True" : "False"))
        return
    switch ctrl {
        case "StatusVariableMonitor":
            if (enabled)
                RefreshListenVarGui(true)
            else
                MyVarListenGui.OnCloseClick()
        case "StatusMacroMonitor":
            SetMacroMonitorEnabled(enabled)
        case "StatusYoloMonitor":
            if (enabled)
                YoloMonitor.Edit()
            else
                YoloMonitor.Stop()
    }
}

ToggleVariableMonitor(*) {
    if (MainSoftData.IsOpenListenVar)
        MyVarListenGui.OnCloseClick()
    else
        RefreshListenVarGui(true)
}

SyncMonitorButtons() {
    if (!IsSet(MyMainWin) || !IsObject(MyMainWin) || !IsObject(MyMainWin.ui))
        return
    try MyMainWin.ui.Update("StatusPeripheralGlyph", "Text", PeripheralHost.StatusGlyph())
    for ctrl, host in Map("StatusPet", PetHost, "StatusPeripheral", PeripheralHost) {
        try MyMainWin.ui.Update(ctrl, "Visibility", host.Enabled ? "Visible" : "Collapsed")
        try MyMainWin.ui.Update(ctrl, "IsChecked", host.Hidden ? "False" : "True")
    }
    try MyMainWin.ui.Update("StatusVariableMonitor", "IsChecked", MainSoftData.IsOpenListenVar ? "True" : "False")
    try MyMainWin.ui.Update("StatusMacroMonitor", "IsChecked", MySoftData.CMDTip ? "True" : "False")
}

CMDReport(CMDStr) {
    ; 主进程以 CMDTip 为准：Worker 上报与关闭存在竞态，关闭后丢弃迟到的 RP
    MyCMDTipGui.ShowGui(CMDStr, false)
}

; 「输出→宏监视器」开启监视器并在顶部显示五秒，保持工具按钮与窗口状态一致。
; 由 MyCMDTipForceAction 调用（主进程直接展示，Worker 经 FR 指令转发到本函数）。
CmdTipForceShow(CMDStr) {
    if (!MySoftData.CMDTip)
        SetMacroMonitorEnabled(true)
    MyCMDTipGui.ShowOutput(CMDStr)
}

;0默认状态 1运行 2暂停 3终止
; 表身份 = TableItem 对象引用（位置不代表身份）
SetTableItemState(tableItem, itemIndex, State) {
    ; Worker 经 IPC 回发的 IS/PS 事件参数是字符串；统一转整数。
    State := Integer(State)

    if (!IsObject(tableItem))
        tableItem := GetTableByID(String(tableItem))
    if (!tableItem)
        return
    if (IsObject(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, itemIndex.ID)
    } else if (!IsNumber(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, String(itemIndex))
    }
    if (itemIndex < 1)
        return
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    LastState := item.ColorState

    if (LastState == 0 && (State == 2 || State == 3)) {
        ; 终止过程中宏已正常结束（状态已归 0），不再应用终止/暂停状态
        GraphPoolLog("状态忽略-已正常结束", Format("tab={1} item={2} 收到状态={3} 当前=0", tableItem.ID, item.ID, State))
        return
    }

    if (State == 2 && LastState != 1)
        return
    if (State == 3 && LastState == 3)
        return

    if (State == 3) {
        StopCancelTableItemTimer(tableItem, itemIndex)
        timerFunc := CancelTableItemStopState.Bind(tableItem, itemIndex)
        timerKey := tableItem.ID "|" item.ID
        CancelTableItemTimerMap[timerKey] := timerFunc
        SetTimer(timerFunc, -5000)
    }
    else if (LastState == 3)
        StopCancelTableItemTimer(tableItem, itemIndex)

    UpdateMacroRunningCount(LastState, State)
    item.ColorState := State
    RefreshItemColorUI(tableItem, itemIndex)

    ; 悬浮显示随宏生命周期：停止（0）、终止（3）时关闭
    if (State == 0 || State == 3)
        HudStopItem(tableItem, itemIndex)
}

RefreshItemColorUI(tableItem, itemIndex) {
    global MyMainWin, MyUIMacroGui
    try MyMainWin.UpdateItemColor(tableItem, itemIndex)
    catch as e
        try RMTLogUi("宏列表", "刷新运行状态失败: " e.Message, RMT_LV_WARN)

    ; 合并后浮窗与普通宏同表。只通知已打开的面板，异常恢复清零也走这里。
    if (IsSet(MyUIMacroGui) && (MyUIMacroGui.PanelMap.Count || UIMacroGui.AdditionalTables.Count)) {
        panel := UIMacroGui.ForTable(tableItem)
        if (panel)
            panel.UpdateButtonsState(itemIndex, tableItem.Items[itemIndex].ColorState)
    }
}

CancelTableItemStopState(tableItem, itemIndex) {
    if (!IsObject(tableItem))
        return
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    if (item.ColorState == 3) {
        if (item.IsWorkIndex != 0)
            return

        ; 同步清除 Killed，確保狀態完全恢復可再次觸發
        item.Killed := false
        ; 通过 SetTableItemState 恢复默认状态（自动触发浮动画板同步等逻辑）
        SetTableItemState(tableItem, itemIndex, 0)
    }
}

global CancelTableItemTimerMap := Map()

StopCancelTableItemTimer(tableItem, itemIndex) {
    if (IsObject(tableItem)) {
        item := tableItem.Items[itemIndex]
        timerKey := tableItem.ID "|" (item ? item.ID : "")
    } else {
        timerKey := String(tableItem) "|" itemIndex
    }
    if (CancelTableItemTimerMap.Has(timerKey)) {
        SetTimer(CancelTableItemTimerMap[timerKey], 0)
        CancelTableItemTimerMap.Delete(timerKey)
    }
}

SetItemPauseState(tableItem, itemIndex, state) {
    if (!IsObject(tableItem))
        tableItem := GetTableByID(String(tableItem))
    if (!tableItem)
        return
    if (IsObject(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, itemIndex.ID)
    } else if (!IsNumber(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, String(itemIndex))
    }
    if (itemIndex < 1)
        return
    item := tableItem.Items[itemIndex]
    if (!item)
        return
    if (item.Pause != state && (item.ColorState == 1 || item.ColorState == 2))
        FeedbackDiagnostics.Macro(tableItem, itemIndex, state ? "暂停" : "继续")
    previousCritical := A_IsCritical
    Critical("On")
    try {
        item.Pause := state
        if (WorkPoolEnabled())
            MyWorkPool.SendItemPause(tableItem.ID, item.ID, state)
    } finally Critical(previousCritical)

    LastColorState := item.ColorState
    if (LastColorState == 1 && state == 1)
        SetTableItemState(tableItem, itemIndex, 2)
    else if (LastColorState == 2 && state == 0)
        SetTableItemState(tableItem, itemIndex, 1)

}

;恢复意外退出残留的脏状态，后面要换成热重载就会要
RecoverAllDirtyStates() {
    ; 脏状态意味着宏已不在运行，同时清除悬浮窗，避免残留无主窗口
    HudStopAll()
    loop MySoftData.TableInfo.Length {
        tableItem := MySoftData.TableInfo[A_Index]
        for index, item in tableItem.Items {
            if (item.ColorState != 0) {
                item.ColorState := 0
                item.IsWorkIndex := 0
                RefreshItemColorUI(tableItem, index)
            }
        }
    }

    tableItem := MySoftData.SpecialTableItem
    if (tableItem.Items.Length >= 1 && tableItem.Items[1].ColorState != 0) {
        tableItem.Items[1].ColorState := 0
        RefreshItemColorUI(tableItem, 1)
    }

    if (MySoftData.MacroRunningCount != 0) {
        MySoftData.MacroRunningCount := 0
        MySoftData.IsMacroWorking := false
        if PetHost.IsRunning()
            PetHost.OnMacroWorking(false, true)
        UpdateMacroTrayIcon()
        MyCMDTipGui.OnToggleMacroWorkState()
    }
}

CleanupAllMacroStates() {
    RecoverAllDirtyStates()
}

MsgBoxContent(content, title := "") {
    ; 主窗句柄回传前适配器还没建（启动早期可能因插件初始化失败而弹框），此时跳过闪烁
    if (HasMethod(MainSoftData.MyGui, "Flash"))
        MainSoftData.MyGui.Flash()
    SoundPlay "*-1"
    MyMsgboxGui.ShowGui(content, title)
}

global CurViGJoyType := ""  ; 设备尚未创建，当前后端类型为空。
global RmtJoyDpadDirection := "None"

; Worker IPC 与本地输出共用校验。实际设备名只在这里解析。
ApplyJoyOutput(kind, key, value) {
    global ViGJoy, CurViGJoyType, RmtJoyDpadDirection
    static axes := Map("LX",100, "LY",100, "RX",100, "RY",100, "LT",255, "RT",255)
    static directions := Map("None",true, "Up",true, "Down",true, "Left",true, "Right",true,
        "UpRight",true, "UpLeft",true, "DownRight",true, "DownLeft",true)
    selected := RmtJoyOutputLabel(MainSoftData.JoyType)
    isViiper := InStr(selected, "VIIPER-") == 1
    outputKey := key
    if (!IsInteger(value) && !(Type(value) == "String" && RegExMatch(value, "^\d{1,3}$")))
        return false
    value := Integer(value)
    switch kind {
        case "Btn":
            key := JoyBackendButton(key, RmtJoyOutputIsPS(selected))
            valid := key != "" && (value == 0 || value == 1)
        case "Axis":
            valid := axes.Has(key) && value >= 0 && value <= axes.Get(key, 0)
        case "Dpad":
            valid := directions.Has(key) && (value == 0 || value == 1)
        default:
            valid := false
    }
    if (!valid) {
        RMTLogDiag("手柄输出", Format("无效状态 backend={} kind={} key={} value={}", selected, kind, key, value), RMT_LV_WARN)
        return false
    }

    RmtJoyOutputPrepare()
    if (kind == "Dpad") {
        ; 后来的方向已覆盖旧方向，旧键松开时不能把新方向回中。
        if (!value && (key == "None" || key != RmtJoyDpadDirection))
            return true
        key := value ? key : "None"
    }
    try {
        if (isViiper)
            ViiperGamepad.SetState(kind, key, value)
        else {
            if (!IsSet(ViGJoy) || !IsObject(ViGJoy) || CurViGJoyType != selected)
                if (!InitViGEmPlugin(true))
                    return false
            switch kind {
                case "Btn": ViGJoy.Buttons[key].SetState(value)
                case "Axis": ViGJoy.Axes[key].SetState(value)
                case "Dpad": ViGJoy.Dpad.SetState(key)
            }
        }
        if (kind == "Dpad")
            RmtJoyDpadDirection := key
        try PeripheralHost.JoyEvent(kind, kind == "Dpad" ? key : outputKey, value)
        JoyDebugLog(Format("output backend={} kind={} key={} value={}", selected, kind, key, value), "send")
        return true
    } catch as error {
        RMTLogDiag("手柄输出", Format("backend={} kind={} key={} value={}: {}", selected, kind, key, value, error.Message), RMT_LV_WARN)
        if (isViiper || IsObject(DirectCommandScope()))
            throw error
        return false
    }
}

OutputTipContent(content) {
    CursorOutputTip.Show(content)
}

; 「输出 → 悬浮显示」：Worker 送已渲染文本，主进程负责建窗与更新内容。
; 位置等配置取自主进程这份副本，拖动写回时不会与 Worker 的旧配置冲突。
;
; 统一入队，不在此处直接更新窗口，原因同 case "IP"：本函数运行在 OnMessage
; 上下文，同步调用 XAMLHost.Update（内部为 SendMessage）会与 daemon 的窗口
; 消息回传互锁，表现为「指令显示与悬浮显示只能有一个工作」。
; 由一次性 SetTimer(-1) 移出消息循环执行，同一控件的多帧更新自动合并。
HudOutputShow(serialStr, content, tID, iID) {
    HudQueueUpdate(serialStr, content, tID, iID)
}

ToolTipContent(content) {
    MySoftData.ToolTipText := content
    MySoftData.ToolTipEndTime := A_TickCount + 5000
    SetTimer(ToolTipTimer, 100)
    ToolTip(content)
}

ToolTipTimer() {
    if (A_TickCount >= MySoftData.ToolTipEndTime) {
        ; 超过显示时间，隐藏ToolTip并停止定时器
        ToolTip
        SetTimer(ToolTipTimer, 0)
    } else {
        ; 仍在显示时间内，更新ToolTip
        ToolTip(MySoftData.ToolTipText)
    }
}

ExecuteRmtCommand(Cmd, sourceTableID := "", sourceItemID := "") {
    ; 新格式: RMT指令⫶类别⫶指令 → paramArr[1]=RMT指令, paramArr[2]=类别, paramArr[3]=指令
    paramArr := StrSplit(Cmd, InStr(Cmd, "⫶") ? "⫶" : "_")
    if (paramArr.Length < 3 || ApplyRmtInputControl(paramArr[3]))
        return
    switch RmtCommandActionKey(paramArr[3]) {
        case "截图":
            OnToolScreenShot()
        case "截图提取文本":
            OnToolTextFilterScreenShot()
        case "自由贴":
            OnToolFreePaste()
        case "开启指令显示":
            MySoftData.CMDTip := true
            SetCMDTipValue(true)
            MyCMDTipGui.ShowGui(GetLang("开启宏监视器"))
        case "关闭指令显示":
            MySoftData.CMDTip := false
            SetCMDTipValue(false)
        case "开启变量监视":
            RefreshListenVarGui(true)
        case "关闭变量监视":
            MyVarListenGui.OnCloseClick()
        case "显示轮盘":
            OpenMenuWheel(paramArr.Length >= 4 ? paramArr[4] : 1, false)
        case "关闭轮盘":
            CloseMenuWheel()
        case "打开浮窗":
            ; §15.5：打开浮窗宏的全部面板；没有可用的界面窗口时该指令无效（无操作）
            if (IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui))
                MyUIMacroGui.ShowAllPanels()
        case "关闭浮窗":
            ; §15.5：关闭全部浮窗宏面板
            if (IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui))
                MyUIMacroGui.HideAllPanels()
        case "禁用模块":
            ; §2：禁用指定页签下的模块（paramArr[4]=表 ID, paramArr[5]=模块路径身份 FoldID）
            RmtCmdSetFoldForbidState(paramArr, true)
        case "取消禁用模块", "启用模块":
            RmtCmdSetFoldForbidState(paramArr, false)
        case "休眠":
            OnSuspendHotkey()
        case "暂停所有宏":
            SetPauseState(true)
        case "暂停其他宏":
            ; 必须携带调用者身份；缺少上下文时不能退化成暂停所有宏。
            if (sourceTableID != "" && sourceItemID != "")
                SetPauseState(true, sourceTableID, sourceItemID)
        case "恢复所有宏":
            SetPauseState(false)
        case "终止所有宏":
            OnKillAllMacro()
        case "重载":
            MenuReload()
        case "关闭软件":
            ExitApp()
    }
}

; §2 RMT指令「禁用模块/取消禁用模块」执行端：按表 ID 和模块路径身份切换 fold 启用状态，
; 实时重绑触发键 + HotReloadBus 广播（与折叠开关热键同一生效链路）
RmtCmdSetFoldForbidState(paramArr, forbid) {
    global MySoftData, MyHotReloadBus
    if (paramArr.Length < 5)
        return
    tableSymbol := paramArr[4]
    foldID := paramArr[5]
    if (tableSymbol == "" || foldID == "")
        return
    tableItem := GetTableByID(tableSymbol)
    if (!tableItem)
        tableItem := GetTableBySymbol(tableSymbol)
    if (!tableItem)
        return
    fold := tableItem.GetFold(foldID)
    if (!fold)
        return
    fold.ForbidState := forbid
    RebindAllTriggerKeys()
    ; §18 RMT指令禁用模块：即时落盘 + 广播（与折叠开关热键同链路）
    HotReloadPublish(tableItem.Index, 0)
    tip := (forbid ? GetLang("模块已禁用：") : GetLang("模块已启用：")) (fold.Remark == "" ? fold.ID : fold.Remark)
    if (MySoftData.CMDTip)
        CommandReportHandler(tip)
}

ScreenShot(X1, Y1, X2, Y2, FileName) {
    width := X2 - X1
    height := Y2 - Y1
    pBitmap := Gdip_BitmapFromScreen(X1 "|" Y1 "|" width "|" height)
    Gdip_SaveBitmapToFile(pBitmap, FileName)
    ; 释放位图资源
    Gdip_DisposeImage(pBitmap)
}

TogGetSelectArea(isEnable, action := "") {
    global SelectAreaState
    if (isEnable && action != "") {
        if (MainSoftData.SelectAreaAction != "")
            return
        SelectAreaState := {breakFlag: false, winPos: "", firstPos: false, sx: 0, sy: 0}
        MainSoftData.GetAreaAction := action
        ; 透传左键事件给外部截图工具，记录屏幕坐标并绘制辅助框。
        ToolTipContent(GetLang("请框选搜索范围"))
        SetSystemCursor("CROSS")
        Hotkey("~*LButton", OnGetSelectAreaDown, "On")
        Hotkey("~*LButton Up", OnGetSelectAreaUp, "On")
        Hotkey("~*RButton", OnGetSelectAreaCancel, "On")
    }
    else {
        MainSoftData.GetAreaAction := ""
        SetTimer(SelectAreaDraw, 0)
        SelectAreaHo.Hide()
        MySoftData.ToolTipEndTime := 0
        ToolTip()
        SetSystemCursor()
        Hotkey("~*LButton", "Off")
        Hotkey("~*LButton Up", "Off")
        Hotkey("~*RButton", "Off")
    }
}

OnGetSelectAreaDown(*) {
    ; 外部截图工具自行框选，不叠加 RMT 的边缘吸附。
    BeginSelectArea(false)
    SetTimer(SelectAreaDraw, 30)
}

OnGetSelectAreaUp(*) {
    global SelectAreaState
    SetTimer(SelectAreaDraw, 0)
    UpdateSelectAreaPosition()
    action := MainSoftData.GetAreaAction
    started := SelectAreaState.firstPos
    TogGetSelectArea(false)
    if (action == "" || !started)
        return
    if (SelectAreaState.winPos != "" && ObjHasOwnProp(SelectAreaState.winPos, "W") && SelectAreaState.winPos.W > 0 && SelectAreaState.winPos.H > 0) {
        x1 := SelectAreaState.winPos.X
        y1 := SelectAreaState.winPos.Y
        x2 := x1 + SelectAreaState.winPos.W
        y2 := y1 + SelectAreaState.winPos.H
    } else {
        ; 点击未拖动：起终点相同
        x1 := MainSoftData.StartAreaPosX
        y1 := MainSoftData.StartAreaPosY
        x2 := x1
        y2 := y1
    }
    action(x1, y1, x2, y2)
}

OnGetSelectAreaCancel(*) {
    TogGetSelectArea(false)
}

; 运行时截图共用主进程框选；输入请求取消时释放鼠标捕获。
class RuntimeScreenShotArea {
    __new() {
        this.cancelled := false
        this.active := false
        this.area := []
    }

    Select() {
        ; WorkPool 在已有框选时延后请求，避免覆盖全局回调。
        if (this.cancelled)
            return []
        this.active := true
        try TogSelectArea(true, (x1, y1, x2, y2) => this.area := [x1, y1, x2, y2])
        finally this.active := false
        return this.cancelled ? [] : this.area
    }

    _CloseWindow() {
        this.cancelled := true
        if (this.active)
            TogSelectArea(false)
    }
}

TogSelectArea(isEnable, action := "", showPrompt := true, pointOnly := false, drawSelection := "") {
    global SelectAreaState
    if (!isEnable || action == "") {
        SelectAreaCancel()
        return
    }
    ; 热键和标题栏按钮都能启动框选，不能覆盖仍在等待鼠标松开的回调。
    if (MainSoftData.SelectAreaAction != "")
        return
    if (MainSoftData.GetAreaAction != "")
        TogGetSelectArea(false)
    state := {breakFlag: false, winPos: "", firstPos: false, sx: 0, sy: 0, startHwnd: 0,
        pointOnly: pointOnly, drawSelection: drawSelection, result: []}
    SelectAreaState := state
    MainSoftData.SelectAreaAction := action
    try {
        if (showPrompt)
            ToolTipContent(GetLang(pointOnly ? "请点击选取坐标，右键或 Esc 取消" : "请框选截图范围"))
        SetSystemCursor("CROSS")
        Hotkey("*LButton", SelectAreaDown, "On")
        Hotkey("*LButton Up", SelectAreaUp, "On")
        Hotkey("*RButton", SelectAreaCancel, "On")
        releasedAt := 0
        while (!state.breakFlag) {
            if GetKeyState("Escape", "P") {
                SelectAreaCancel()
                break
            }
            ; 已观察到物理按下才补偿丢失的抬起事件，给正常热键回调留出时间。
            if (state.firstPos && state.physicalDown && !GetKeyState("LButton", "P")) {
                if (!releasedAt)
                    releasedAt := A_TickCount
                else if (A_TickCount - releasedAt >= 90)
                    SelectAreaUp()
            } else
                releasedAt := 0
            Sleep(15)
        }
    } finally {
        if (SelectAreaState == state) {
            state.breakFlag := true
            state.drawSelection := ""
            state.snapCache := 0
            SetTimer(SelectAreaDraw, 0)
            try Hotkey("*LButton", "Off")
            try Hotkey("*LButton Up", "Off")
            try Hotkey("*RButton", "Off")
            try SetSystemCursor()
            try SelectAreaHo.Hide()
            MySoftData.ToolTipEndTime := 0
            try ToolTip()
            MainSoftData.SelectAreaAction := ""
        }
    }
    ; 先释放鼠标，再查找目标窗口、回填坐标或显示提示框。
    if (SelectAreaState == state && state.result.Length)
        action(state.result*)
}

SelectAreaDown(*) {
    global SelectAreaState
    if (SelectAreaState.breakFlag)
        return
    SelectAreaState.physicalDown := GetKeyState("LButton", "P")
    BeginSelectArea(!SelectAreaState.pointOnly)
    if (!SelectAreaState.pointOnly)
        SetTimer(SelectAreaDraw, 30)
}

SelectAreaUp(*) {
    global SelectAreaState
    state := SelectAreaState
    if (state.breakFlag || !state.firstPos || state.HasOwnProp("finishing"))
        return
    state.finishing := true
    SetTimer(SelectAreaDraw, 0)
    try {
        if (!state.pointOnly)
            UpdateSelectAreaPosition()
        if (!state.breakFlag) {
            r := state.winPos
            state.result := [r.X, r.Y, r.X + r.W, r.Y + r.H]
        }
    } finally {
        state.breakFlag := true
    }
}

SelectAreaCancel(*) {
    global SelectAreaState
    if (!SelectAreaState.HasOwnProp("result") || MainSoftData.SelectAreaAction == "")
        return
    SelectAreaState.result := []
    SelectAreaState.breakFlag := true
    SetTimer(SelectAreaDraw, 0)
}

BeginSelectArea(snapToEdges) {
    global SelectAreaState
    CoordMode("Mouse", "Screen")
    ; 在绘制选框前记录起点窗口，反向框选也使用按下时的目标。
    MouseGetPos(&sx, &sy, &startHwnd)
    SelectAreaState.startHwnd := startHwnd
    SelectAreaState.sx := sx
    SelectAreaState.sy := sy
    SelectAreaState.firstPos := true
    SelectAreaState.snapToEdges := snapToEdges
    SelectAreaState.winPos := {X: sx, Y: sy, W: 0, H: 0}
    MainSoftData.StartAreaPosX := sx
    MainSoftData.StartAreaPosY := sy
}

UpdateSelectAreaPosition(preview := false) {
    global SelectAreaState
    state := SelectAreaState
    if (!state.firstPos)
        return
    CoordMode("Mouse", "Screen")
    MouseGetPos(&ex, &ey)
    if (state.snapToEdges) {
        _snap := SnapPointToCandidates(ex, ey, 6, preview ? state : 0)
        ex := _snap.X
        ey := _snap.Y
    }
    sx := state.sx, sy := state.sy
    state.winPos := {X: Min(sx, ex), Y: Min(sy, ey), W: Abs(ex - sx), H: Abs(ey - sy)}
}

SelectAreaDraw(*) {
    global SelectAreaState
    if (SelectAreaState.breakFlag)
        return
    UpdateSelectAreaPosition(true)
    if (SelectAreaState.breakFlag)
        return
    if (SelectAreaState.winPos != "" && ObjHasOwnProp(SelectAreaState.winPos, "W") && SelectAreaState.winPos.W > 0 && SelectAreaState.winPos.H > 0) {
        x1 := SelectAreaState.winPos.X
        y1 := SelectAreaState.winPos.Y
        x2 := x1 + SelectAreaState.winPos.W
        y2 := y1 + SelectAreaState.winPos.H
        if (SelectAreaState.HasOwnProp("drawSelection") && IsObject(SelectAreaState.drawSelection))
            SelectAreaState.drawSelection.Call(x1, y1, x2, y2)
        else
            SelectAreaHo.Show(x1, y1, x2, y2)
        MySoftData.ToolTipText := "开始X:" x1 " 开始Y:" y1 "`n结束X:" x2 " 结束Y:" y2
        MySoftData.ToolTipEndTime := A_TickCount + 5000
    } else {
        SelectAreaHo.Hide()
    }
}

; ============================================================
; §18 框选自动吸附：光标下 窗口+子控件 边缘吸附（参考 PixPin）
; 保留手动拖拽：仅当光标距边缘 ≤ 容差时吸附，其余位置自由移动
; ============================================================
EnumSnapChildProc(rects, hwnd, lParam) {
    r := Buffer(16)
    if (DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", r)) {
        rects.Push({L: NumGet(r, 0, "Int"), T: NumGet(r, 4, "Int"), R: NumGet(r, 8, "Int"), B: NumGet(r, 12, "Int")})
    }
    return true
}

; 取光标下顶层窗口 + 其全部子控件的屏幕矩形（吸附候选）
GetSnapCandidates(mx, my, previewState := 0) {
    rects := []
    pt := (my << 32) | (mx & 0xFFFFFFFF)   ; POINT 打包
    hwnd := DllCall("WindowFromPoint", "Int64", pt, "Ptr")
    if (!hwnd)
        return rects
    top := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")   ; GA_ROOT
    if (!top)
        top := hwnd
    ; 拖动预览时短暂复用同一窗口的控件边界，松开时始终重新获取。
    if (previewState && previewState.HasOwnProp("snapCache")) {
        cache := previewState.snapCache
        if (cache && cache.hwnd == top && A_TickCount - cache.tick < 150)
            return cache.rects
    }
    EnumSnapChildProc(rects, top, 0)
    cb := CallbackCreate(EnumSnapChildProc.Bind(rects), "F", 2)
    try DllCall("EnumChildWindows", "Ptr", top, "Ptr", cb, "Ptr", 0)
    finally CallbackFree(cb)
    if (previewState && !previewState.breakFlag)
        previewState.snapCache := {hwnd: top, tick: A_TickCount, rects: rects}
    return rects
}

; 把 (x,y) 吸附到候选矩形最近边缘（容差 tol 内；返回 {X,Y}）
SnapPointToCandidates(x, y, tol := 6, previewState := 0) {
    nx := x
    ny := y
    best := tol
    for r in GetSnapCandidates(x, y, previewState) {
        if (Abs(x - r.L) <= best && y >= r.T - tol && y <= r.B + tol) {
            nx := r.L
            best := Abs(x - r.L)
        }
        if (Abs(x - r.R) <= best && y >= r.T - tol && y <= r.B + tol) {
            nx := r.R
            best := Abs(x - r.R)
        }
        if (Abs(y - r.T) <= best && x >= r.L - tol && x <= r.R + tol) {
            ny := r.T
            best := Abs(y - r.T)
        }
        if (Abs(y - r.B) <= best && x >= r.L - tol && x <= r.R + tol) {
            ny := r.B
            best := Abs(y - r.B)
        }
    }
    return {X: nx, Y: ny}
}

SetSystemCursor(Cursor:="") {
    static SystemCursors := "32512IDC_ARROW|32513IDC_IBEAM|32514IDC_WAIT|32515IDC_CROSS|32516IDC_UPARROW|32642IDC_SIZENWSE|32643IDC_SIZENESW|32644IDC_SIZEWE|32645IDC_SIZENS|32646IDC_SIZEALL|32648IDC_NO|32649IDC_HAND|32650IDC_APPSTARTING|32651IDC_HELP"

    if (Cursor == "")
        return DllCall("SystemParametersInfo", "UInt", 0x57, "UInt", 0, "UInt", 0, "UInt", 0)

    if (StrLen(SystemCursors) == 221) {
        parts := StrSplit(SystemCursors, "|")
        newParts := []
        for _, part in parts {
            cursorPtr := DllCall("LoadCursor", "UInt", 0, "Int", SubStr(part, 1, 5), "Ptr")
            newParts.Push(Format("{} {}", cursorPtr, part))
        }
        SystemCursors := StrJoinSelectArea(newParts, "|")
    }

    p := (StrLen(SystemCursors) - 221) / 14
    searchStr := "IDC_" Cursor "|"
    pos := InStr(SystemCursors "|", searchStr)

    if (!pos) {
        RmtDialog.Info("无效的指针名字！", A_ScriptName " - SetSystemCursor(): Error", "Icon!")
        return
    }

    cursorValue := SubStr(SystemCursors, pos - 5 - p, 5)

    for part in StrSplit(SystemCursors, "|") {
        DllCall("SetSystemCursor", "UInt", DllCall("CopyIcon", "UInt", cursorValue), "Int", SubStr(part, 6, p))
    }
}

StrJoinSelectArea(arr, delimiter) {
    if (arr.Length == 0)
        return ""
    result := arr[1]
    loop arr.Length - 1 {
        result .= delimiter arr[A_Index + 1]
    }
    return result
}

class HighlightOutlineSelectArea {
    __New(Color:="Red", Transparent:=255) {
        this.Guis := []
        loop 4 {
            MyGui := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x00080000")
            MyGui.BackColor := Color
            GuiHwnd := MyGui.Hwnd
            DllCall("SetLayeredWindowAttributes", "Ptr", GuiHwnd, "Uint", 0, "Uchar", Transparent, "int", 2)
            this.Guis.Push(MyGui)
        }
    }

    Show(x1, y1, x2, y2, b:=3) {
        this.Guis[1].Show("NA x" (x1 - b) " y" (y1 - b) " w" (x2 - x1 + b * 2) " h" b)
        this.Guis[2].Show("NA x" x2 " y" y1 " w" b " h" (y2 - y1))
        this.Guis[3].Show("NA x" (x1 - b) " y" y2 " w" (x2 - x1 + 2 * b) " h" b)
        this.Guis[4].Show("NA x" (x1 - b) " y" y1 " w" b " h" (y2 - y1))
    }

    Hide() {
        for MyGui in this.Guis {
            MyGui.Hide()
        }
    }
}

SimpleRecordMacroStr(MacroStr) {
    CmdArr := SplitMacro(MacroStr)
    SimpleCmdArr := []
    ; SplitMacro 会去掉行首空白，旧语言包中的指令名前缀也要做相同处理。
    cmdKeyKw := LTrim(GetLang("按键"), " `t`r")
    joyKw := LTrim(GetLang("手柄"), " `t`r")
    spanKw := LTrim(GetLang("间隔"), " `t`r")
    downKw := GetLang("按下")
    upKw := GetLang("松开")
    clickKw := GetLang("点击")

    ; 用 skip 计数代替给 A_Index 赋值：循环计数器不受赋值影响，
    ; 否则合并后的「间隔」「松开」会被重复输出，录出多余的孤立按下/松开。
    skip := 0
    for idx, curCmd in CmdArr {
        if (skip > 0) {
            skip--
            continue
        }

        paramArr := SplitCommand(curCmd)
        ; 轴行无类型(如 按键_JoyAxisLX:75)仅2段，访问 paramArr[3] 会越界，须先判长度
        isPressKey := paramArr.Length >= 3 && (paramArr[1] == cmdKeyKw || paramArr[1] == joyKw) && paramArr[3] == downKw
        if (isPressKey && idx + 2 <= CmdArr.Length) {
            next1ParamArr := SplitCommand(CmdArr[idx + 1])
            next2ParamArr := SplitCommand(CmdArr[idx + 2])
            isMatchFormat := (next1ParamArr.Length >= 2 && next2ParamArr.Length >= 3
                && next1ParamArr[1] == spanKw && next2ParamArr[1] == paramArr[1])
            if (isMatchFormat && paramArr[2] == next2ParamArr[2] && next2ParamArr[3] == upKw) {
                ; 时长保底：PS5 蓝牙有时按下+松开在同 tick，间隔=0
                clickDuration := next1ParamArr[2]
                if (clickDuration < 50)
                    clickDuration := 50
                SimpleCmdArr.Push(Format("{}_{}_{}_{}", paramArr[1], paramArr[2], clickKw, clickDuration))
                skip := 2
                continue
            }
        }
        SimpleCmdArr.Push(curCmd)
    }

    ; 第二遍：孤儿「松开」补成「点击」。
    ; 录制组合键（如 Alt+Tab）时松开事件会被拆到没有配对按下的位置，
    ; 留下「按键_Tab_松开」这条指令——回放时它不产生任何效果（1.1.2 记作「点击」）。
    ; 只处理「此前从未出现过该键按下」的松开，避免破坏真正的长按录制。
    fixedArr := []
    seenDown := Map()
    for cmd in SimpleCmdArr {
        p := SplitCommand(cmd)
        isKeyLine := p.Length >= 3 && (p[1] == cmdKeyKw || p[1] == joyKw)
        if (isKeyLine) {
            sign := p[1] "|" p[2]
            if (p[3] == downKw) {
                seenDown[sign] := true
                fixedArr.Push(cmd)
                continue
            }
            if (p[3] == upKw && !seenDown.Has(sign)) {
                fixedArr.Push(Format("{}_{}_{}_{}", p[1], p[2], clickKw, 50))
                continue
            }
        }
        fixedArr.Push(cmd)
    }

    return GetMacroStrByCmdArr(fixedArr)
}

DiscardRecordTriggerKey(MacroStr, isFront) {
    if (isFront ? MainSoftData.IsTogStartRecord : MainSoftData.IsTogEndRecord)
        return MacroStr
    triggerMap := GetRecordTriggerKeyMap()
    CmdArr := SplitMacro(MacroStr)
    SimpleCmdArr := []
    hasDiscard := false
    loop CmdArr.Length {
        cmd := isFront ? CmdArr[A_Index] : CmdArr[CmdArr.Length - A_Index + 1]

        if (!hasDiscard) {
            if (InStr(cmd, GetLang("间隔")))
                continue

            if (!isFront) {
                moveArr := SplitCommand(cmd)
                if (moveArr.Length >= 4 && moveArr[moveArr.Length] == "2")
                    continue
            }

            if (CheckIfDiscardCMD(triggerMap, cmd))
                continue

            hasDiscard := true
        }

        if (isFront) {
            SimpleCmdArr.Push(cmd)
        } else {
            ; 逆向仅寻找尾部截断点。找到后一次线性复制，避免长录制逐条头插。
            endIndex := CmdArr.Length - A_Index + 1
            Loop endIndex
                SimpleCmdArr.Push(CmdArr[A_Index])
            break
        }
    }

    return GetMacroStrByCmdArr(SimpleCmdArr)
}

CheckIfDiscardCMD(triggerMap, cmd) {
    paramArr := SplitCommand(cmd)
    SplitSerialTextAndNumbers(paramArr[1], &name, &number)
    cmdKey := GetCommandKey(name)
    if (cmdKey == "后台按键" || (cmdKey == "按键" && number != "")) {
        data := GetMacroCMDData(paramArr[1])
        if (cmdKey == "后台按键" || KeyUsesTargetWindow(data)) {
            if (data.KeyArr.Length != 1)
                return false
            key := data.KeyArr[1]
        } else {
            key := data.KeyName
        }
    } else {
        if ((cmdKey != "按键" && cmdKey != "手柄") || paramArr.Length < 2)
            return false
        key := paramArr[2]
    }
    inn := JoyShortToInternal(key)
    short := JoyInternalToShort(key)
    if (triggerMap.Has(key) && triggerMap[key] < 2) {
        triggerMap[key] += 1
        return true
    }
    if (inn != "" && triggerMap.Has(inn) && triggerMap[inn] < 2) {
        triggerMap[inn] += 1
        return true
    }
    if (short != "" && triggerMap.Has(short) && triggerMap[short] < 2) {
        triggerMap[short] += 1
        return true
    }

    return false
}

FullCopyCmd(cmdStr, CopyedMap := Map()) {
    paramArr := SplitCommand(cmdStr)
    paramArr[1] := GetCmdStr(paramArr[1])
    if (paramArr[1] == GetLang("间隔"))
        return cmdStr
    if (paramArr[1] == GetLang("按键"))
        return cmdStr
    if (paramArr[1] == GetLang("手柄"))
        return cmdStr
    if (IsMoveCmd(paramArr[1]))
        return ExpandNumberedMoveCommand(cmdStr)
    if (paramArr[1] == GetLang("RMT指令"))
        return cmdStr

    if (CopyedMap.Has(paramArr[1])) {
        paramArr[1] := CopyedMap[paramArr[1]]
        return GetCmdByParams(paramArr)
    }

    ; 图形开始节点：深拷贝整张子图（含嵌套如果的 CurCMD）
    if (IsGraphStartSerial(paramArr[1]))
        return FullCopyGraphStart(paramArr[1], CopyedMap)

    textOnly := GetCmdOnlyText(paramArr[1])
    cmd := GetCommandKey(textOnly)
    if (!MySoftData.DataFileMap.Has(cmd))
        return cmdStr
    Data := GetMacroCMDData(paramArr[1]).Clone()
    Data.SerialStr := AllocateCommandSerial(cmd)

    ; 优化：使用单次遍历拆分（替代RegExReplace）
    dummyText := ""
    SplitSerialTextAndNumbers(Data.SerialStr, &dummyText, &numbersOnly)
    CommandStr := Format("{}{}", textOnly, numbersOnly)
    CopyedMap.Set(paramArr[1], CommandStr)
    paramArr[1] := CommandStr

    ;如果， 搜索， 搜索Pro， 搜索Combo
    if (ObjHasOwnProp(Data, "TrueMacro")) {
        Data.TrueMacro := FullCopyMacro(Data.TrueMacro, CopyedMap)
    }

    if (ObjHasOwnProp(Data, "FalseMacro")) {
        Data.FalseMacro := FullCopyMacro(Data.FalseMacro, CopyedMap)
    }

    ; 区块和循环的内部指令也要分配独立序列号。
    if (ObjHasOwnProp(Data, "BodyMacro"))
        Data.BodyMacro := FullCopyMacro(Data.BodyMacro, CopyedMap)
    if (ObjHasOwnProp(Data, "LoopBody")) {
        Data.LoopBody := FullCopyMacro(Data.LoopBody, CopyedMap)
    }

    ;如果Pro
    if (ObjHasOwnProp(Data, "MacroArr") && ObjHasOwnProp(Data, "DefaultMacro")) {
        Data.DefaultMacro := FullCopyMacro(Data.DefaultMacro, CopyedMap)
        loop Data.MacroArr.Length {
            Data.MacroArr[A_Index] := FullCopyMacro(Data.MacroArr[A_Index], CopyedMap)
        }
    }

    SaveMacroCMDData(Data)
    res := GetCmdByParams(paramArr)
    return res
}

; 深拷贝「图形开始节点」子图：重映射 NodeArr/EmptyNode/NextNodeArr，并对各节点 CurCMD 走 FullCopyCmd
FullCopyGraphStart(startSerial, CopyedMap := Map()) {
    if (startSerial == "" || !IsGraphStartSerial(startSerial))
        return startSerial
    if (CopyedMap.Has(startSerial))
        return CopyedMap[startSerial]

    startData := GetMacroCMDData(startSerial)
    if (!IsObject(startData))
        return startSerial

    nodeArr := (startData.HasOwnProp("NodeArr") && IsObject(startData.NodeArr)) ? startData.NodeArr : []
    emptyArr := (startData.HasOwnProp("EmptyNode") && IsObject(startData.EmptyNode)) ? startData.EmptyNode : []

    serialMap := Map()
    queue := []
    for s in nodeArr
        queue.Push(s)
    for s in emptyArr
        queue.Push(s)
    while (queue.Length > 0) {
        s := queue.RemoveAt(1)
        if (s == "" || serialMap.Has(s))
            continue
        SplitSerialTextAndNumbers(s, &st, &sn)
        serialMap[s] := AllocateCommandSerial(st != "" ? st : "图形节点")
        nd := GetMacroCMDData(s)
        if (IsObject(nd) && nd.HasOwnProp("NextNodeArr") && IsObject(nd.NextNodeArr)) {
            for ns in nd.NextNodeArr
                queue.Push(ns)
        }
    }

    for oldS, newS in serialMap {
        nd := GetMacroCMDData(oldS)
        cp := MacroGraphNode()
        cp.SerialStr := newS
        if (IsObject(nd)) {
            curCmd := nd.HasOwnProp("CurCMD") ? nd.CurCMD : ""
            cp.CurCMD := FullCopyCmd(curCmd, CopyedMap)
            cp.X := nd.HasOwnProp("X") ? nd.X : 0
            cp.Y := nd.HasOwnProp("Y") ? nd.Y : 0
            cp.Folded := nd.HasOwnProp("Folded") ? nd.Folded : 0
            for layoutProp in ["TrueBranchDX", "TrueBranchDY", "FalseBranchDX", "FalseBranchDY", "ExpandShift", "SuccDX", "SuccDY", "FoldSuccDX", "FoldSuccDY", "ProBranchOff", "LoopBodyDX", "LoopBodyDY"] {
                if (nd.HasOwnProp(layoutProp))
                    cp.%layoutProp% := nd.%layoutProp%
            }
            newNexts := []
            if (nd.HasOwnProp("NextNodeArr") && IsObject(nd.NextNodeArr)) {
                for ns in nd.NextNodeArr
                    newNexts.Push(serialMap.Has(ns) ? serialMap[ns] : ns)
            }
            cp.NextNodeArr := newNexts
        }
        SaveMacroCMDData(cp)
        CopyedMap.Set(oldS, newS)
    }

    newStart := AllocateCommandSerial("图形开始节点")
    CopyedMap.Set(startSerial, newStart)
    sn := MacroGraphStartNode()
    sn.SerialStr := newStart
    newNodeArr := []
    for s in nodeArr
        newNodeArr.Push(serialMap.Has(s) ? serialMap[s] : s)
    newEmptyArr := []
    for s in emptyArr
        newEmptyArr.Push(serialMap.Has(s) ? serialMap[s] : s)
    sn.NodeArr := newNodeArr
    sn.EmptyNode := newEmptyArr
    sn.X := startData.HasOwnProp("X") ? startData.X : 60
    sn.Y := startData.HasOwnProp("Y") ? startData.Y : 220
    SaveMacroCMDData(sn)
    return newStart
}

FullCopyMacro(MacroStr, CopyedMap) {
    if (MacroStr == "")
        return MacroStr
    ; 整个宏就是一个图形开始节点（分支存图形态时）
    if (IsGraphStartSerial(Trim(MacroStr)))
        return FullCopyGraphStart(Trim(MacroStr), CopyedMap)
    cmdArr := SplitMacro(MacroStr)
    loop cmdArr.Length {
        cmdArr[A_Index] := FullCopyCmd(cmdArr[A_Index], CopyedMap)
    }

    ; 使用循环拼接（兼容所有数组类型）
    result := ""
    for index, value in cmdArr {
        if (index > 1)
            result .= ","
        result .= value
    }
    return result
}

GetPixelColorMap(CentPosX, CentPosY, Row, Col) {
    width := Col
    height := Row
    PosX := Integer(CentPosX - (Col - 1) / 2)
    PosY := Integer(CentPosY - (Row - 1) / 2)
    pBitmap := Gdip_BitmapFromScreen(PosX "|" PosY "|" width "|" height)
    ResultMap := Map()

    ; 使用LockBits优化：直接访问位图内存，避免逐像素的API调用开销
    Stride := 0, Scan0 := 0, BitmapData := 0
    if (Gdip_LockBits(pBitmap, 0, 0, width, height, &Stride, &Scan0, &BitmapData) = 0) {
        loop Row {
            rowValue := A_Index
            loop Col {
                colValue := A_Index

                ; 直接通过指针读取像素数据（ARGB格式，每像素4字节）
                pixelAddr := Scan0 + (rowValue - 1) * Stride + (colValue - 1) * 4
                Value := NumGet(pixelAddr, "UInt")

                Key := Format("{}-{}", colValue, rowValue)
                RGB_Value := Value & 0xFFFFFF
                hexStr := Format("0x{:X}", RGB_Value)
                ResultMap.Set(Key, hexStr)
            }
        }
        Gdip_UnlockBits(pBitmap, &BitmapData)
    } else {
        ; LockBits失败时回退到传统方式
        loop Row {
            rowValue := A_Index
            loop Col {
                colValue := A_Index
                Value := Gdip_GetPixel(pBitmap, colValue - 1, rowValue - 1)
                Key := Format("{}-{}", colValue, rowValue)
                RGB_Value := Value & 0xFFFFFF
                hexStr := Format("0x{:X}", RGB_Value)
                ResultMap.Set(Key, hexStr)
            }
        }
    }

    Gdip_DisposeImage(pBitmap)
    return ResultMap
}

SavePixelImage(PosX, PosY, SavePath) {
    ; 创建位图
    RowNum := 9
    ColNum := 13
    width := 130, height := 90
    pBitmap := Gdip_CreateBitmap(width, height)
    G := Gdip_GraphicsFromImage(pBitmap)
    CoordMode("Pixel", "Screen")

    loop RowNum {
        RowValue := A_Index
        loop ColNum {
            ColValue := A_Index

            CurPosX := PosX - (ColNum - 1) / 2 + ColValue
            CurPosY := PosY - (RowNum - 1) / 2 + RowValue
            ColorValue := PixelGetColor(CurPosX, CurPosY)
            ColorValue := "0xFF" SubStr(ColorValue, 3)
            pBrush := Gdip_BrushCreateSolid(ColorValue)
            Gdip_FillRectangle(G, pBrush, (ColValue - 1) * 10, (RowValue - 1) * 10, 10, 10)
            Gdip_DeleteBrush(pBrush)
        }
    }

    ; 保存临时图片文件
    Gdip_SaveBitmapToFile(pBitmap, SavePath)

    ; 清理资源
    Gdip_DeleteGraphics(G)
    Gdip_DisposeImage(pBitmap)
}

FormatIntegerWithCommas(num) {
    return RegExReplace(num, "(\d)(?=(\d{3})+$)", "$1,")
}

OpenMenuWheel(MenuIndex, isTog, tableID := "") {
    ; 未指定表时取含轮盘模块的表（合并后只剩「触发宏」一张宏表）
    tableItem := tableID != "" ? GetTableByID(tableID) : ""
    if (!tableItem) {
        for tbl in MySoftData.TableInfo {
            if (GetKindFolds(tbl, "Wheel").Length) {
                tableItem := tbl
                break
            }
        }
    }
    if (!tableItem)
        tableItem := GetTableBySymbol("Normal")
    ; 序号按「同种类模块里的第几个」解析：合并前一张表只有轮盘一种，与旧配置完全等价
    fold := GetKindFoldAt(tableItem, "Wheel", MenuIndex)
    if (!fold)
        return
    ; 状态自愈：isOpen 为真但窗口已不存在（建窗失败/引擎重启）时，会一直命中 toggle 分支被吞掉
    if (IsObject(MyMenuWheel) && MyMenuWheel.isOpen) {
        hwnd := 0
        if (MyMenuWheel.HasProp("ui") && IsObject(MyMenuWheel.ui) && MyMenuWheel.ui.wpfHwnd)
            hwnd := Integer(MyMenuWheel.ui.wpfHwnd)
        alive := hwnd && DllCall("user32\IsWindow", "Ptr", hwnd, "Int")
        if (!alive) {
            RMTLogSys(RMT_LV_WARN, "MenuWheel", "轮盘状态残留（窗口已失效），已强制清理后重开")
            try MyMenuWheel._Cleanup()
        }
    }
    if (IsObject(MyMenuWheel) && MyMenuWheel.isOpen && MyMenuWheel.TableID == tableItem.ID
        && MainSoftData.CurMenuWheelIndex == MenuIndex) {
        if (isTog)
            CloseMenuWheel()
        return
    }

    MainSoftData.CurMenuWheelIndex := MenuIndex
    MyMenuWheel.ShowGui(MenuIndex, tableItem, fold.ID)
}

CloseMenuWheel() {
    MyMenuWheel.Close()
}

CleanCommandRemark(Remark) {
    charsToRemove := [",", "，", "`n", "⫶", "_"]
    for char in charsToRemove
        Remark := StrReplace(Remark, char)
    return Remark
}

CorrectRemark(CommandStr, Remark) {
    Remark := CleanCommandRemark(Remark)
    return Remark != "" ? CommandStr "_" Remark : CommandStr
}

ReadCommandAutoRemark(data, generate) {
    if (data.HasOwnProp("AutoRemark"))
        return data.AutoRemark
    ; 旧配置没有来源字段，用打开编辑器时的参数还原旧版自动备注。
    try return CleanCommandRemark(generate.Call(data))
    return ""
}

FormatCommandAutoRemark(data, remark, previousAutoRemark, generate, commitRemark) {
    SplitSerialTextAndNumbers(data.SerialStr, &name, &number)
    remark := CleanCommandRemark(remark)
    isAuto := previousAutoRemark != "" && remark == previousAutoRemark
    mode := RuntimeChoice.Key("RemarkAutoType", MainSoftData.RemarkAutoType)
    if (mode == "覆盖生成" || (mode == "自动生成" && (Trim(remark, " `t`r`n") == "" || isAuto))) {
        generated := CleanCommandRemark(generate.Call(data))
        if (generated != "") {
            remark := generated
            isAuto := true
        }
    }
    if (commitRemark)
        data.AutoRemark := isAuto ? remark : ""
    return CorrectRemark(GetLang(name) number, remark)
}

; 只读取指令配置生成摘要，不解析变量、不执行目标操作。
GenerateCommandAutoRemark(data) {
    SplitSerialTextAndNumbers(data.SerialStr, &name, &number)
    key := GetCommandKey(name)
    value := (field, fallback := "") => data.HasProp(field) ? data.%field% : fallback
    result := "", remark := ""
    switch key {
        case "输出":
            remark := GetLang(value("OutputType"))
            remark .= "：" CommandRemarkPreview(value("Text"))
            if (value("OutputType") == "字符变量")
                result := value("VariableName")
        case "提示":
            type := value("Type")
            remark := GetLang(type)
            switch type {
                case "音频":
                    remark .= "：" GetLang(value("AudioMode"))
                    text := value("AudioMode") == "系统提示音" ? PromptBeepCaption(value("Beep"))
                        : value("AudioPath") != "" ? value("AudioPath") : value("Beep")
                case "区域高亮":
                    remark .= "：" GetLang(value("RegionMode"))
                    text := value("RegionMode") == "关闭所有" ? "" : value("RegionName")
                case "屏幕边缘闪光":
                    text := GetLang(value("FlashMode"))
                case "自由贴":
                    remark .= "：" GetLang(value("PasteMode"))
                    text := value("PasteName") != "" ? value("PasteName") : value("Text")
                case "倒计时":
                    remark .= "：" GetLang(PromptCountDownMode(value("CountDownMode")))
                    text := value("CountDownMode") == "关闭所有" ? "" : value("CountDownName")
                    if (CountDownShows(value("CountDownMode"))) {
                        time := value("Param2") == "时长"
                            ? value("Hour", 0) ":" value("Min", 0) ":" value("Sec", 0) : value("Param1")
                        text .= (text == "" ? "" : " ") time
                    }
                default:
                    text := value("Text")
            }
            if (text != "")
                remark .= " " CommandRemarkPreview(text)
        case "变量提取":
            remark := GetLang(value("ExtractType")) "：" CommandRemarkPreview(value("ExtractStr"))
            toggles := value("ToggleArr", []), variables := value("VariableArr", [])
            for i, enabled in toggles
                if (enabled && i <= variables.Length && variables[i] != "")
                    result .= (result == "" ? "" : " / ") variables[i]
        case "文本处理":
            remark := GetLang(value("Type"))
            if (value("ArgsType") != "")
                remark .= "·" GetLang(value("ArgsType"))
            source := value("Name") != "" ? value("Name") : value("ArgsName")
            if (source != "")
                remark .= "：" CommandRemarkPreview(source)
            result := value("SaveName")
        case "后台鼠标":
            if (data.HasOwnProp("UnifiedMouse") && data.UnifiedMouse) {
                remark := GetLang(MouseOperationType(data)) "·" GetLang(MMProMouseObject(data)) "·" GetLang(MMProExecuteAction(data))
                remark .= "（" value("PosVarX") ", " value("PosVarY") "）"
            } else {
                bgMouse := CmdEnumZh(value("MouseType"), CmdEnumBGMouseNames())
                bgAction := bgMouse == "光标" ? "移动" : CmdEnumZh(value("OperateType"), CmdEnumBgOperNames())
                remark := GetLang(bgAction) " " GetLang(bgMouse)
                remark .= "（" value("PosVarX") ", " value("PosVarY") "）"
                if (bgMouse != "滚轮" && bgAction == "A到B拖拽")
                    remark .= " →（" value("EndPosVarX") ", " value("EndPosVarY") "）"
                if (value("TargetTitle") != "")
                    remark .= " " CommandRemarkPreview(value("TargetTitle"))
            }
        case "按键", "后台按键":
            if (key == "按键" && !KeyUsesTargetWindow(data))
                return ""
            remark := GetLang(CmdEnumKeyAct(value("Type"))) " " CommandRemarkKeys(value("KeyArr", []))
            if (value("FrontStr") != "")
                remark .= "：" CommandRemarkPreview(value("FrontStr"))
        case "窗口信息", "窗口操作", "窗口管理":
            action := value("ActionType")
            remark := GetLang(action == "修改透明度" ? WindowActionGroup(action) : action)
            target := value("SearchValue")
            remark .= "：" (target != "" ? CommandRemarkPreview(target) : GetLang("当前窗口"))
            switch action {
                case "移动窗口", "相对移动": remark .= "（" value("PosX") ", " value("PosY") "）"
                case "调整宽高": remark .= " " value("Width") " × " value("Height")
                case "修改标题": remark .= " → " CommandRemarkPreview(value("NewTitle"))
                case "修改透明度": remark .= " " value("Transparency") "%"
            }
            if (key == "窗口信息") {
                for i, label in WindowInfoFields(value("ActionType")) {
                    output := value("ResultVar" i)
                    if (output != "")
                        result .= (result == "" ? "" : " / ") output
                }
            }
        case "按键检测", "手柄检测":
            remark := GetLang(value("CheckType")) " " CommandRemarkKeys(value("KeyArr", []))
            if (value("StateType") != "")
                remark .= "（" GetLang(value("StateType")) "）"
            result := value("VarName")
        case "控件信息", "控件操作":
            action := WindowControl.NormalizeAction(value("ActionType"))
            remark := GetLang(action == "检测控件存在" ? "检测控件" : action == "写入控件值" ? "修改控件值" : action)
            if (action == "等待控件出现")
                remark := GetLang(value("WaitType", "等待出现"))
            if (WindowControl.IsControlReference(value("Selector")))
                remark .= "：" value("Selector")
            try {
                selector := WindowControl.ParseSelector(value("Selector"))
                part := selector["path"][-1]
                target := part["name"] != "" ? part["name"] : part["id"] != "" ? part["id"] : part["class"]
                remark .= "：" CommandRemarkPreview(target != "" ? target : selector["exe"])
            }
            if (WindowControl.UsesArgument(action))
                remark .= " = " CommandRemarkPreview(value("Argument"))
            if (key == "控件信息")
                result := value("ResultVar")
        case "进程管理":
            remark := GetLang(value("Action")) "（" GetLang(value("MatchBy")) "）：" CommandRemarkPreview(value("Target"))
        default:
            return ""
    }
    return result != "" ? remark " → " result : remark
}

CommandRemarkPreview(text, limit := 40) {
    text := Trim(StrReplace(StrReplace(String(text), "`r", " "), "`n", " "))
    return StrLen(text) > limit ? SubStr(text, 1, limit) "…" : text
}

CommandRemarkKeys(keys) {
    text := ""
    for key in keys
        text .= (text == "" ? "" : "+") key
    return CommandRemarkPreview(text, 60)
}

; 在独立测试条目中同步执行编辑器指令，临时窗口上下文在 finally 中还原。
RunEditorMacroPreview(macroText, preserveBranchExit := false, windowBindingContext := "", windowInfoPreview := "") {
    tableItem := MySoftData.SpecialTableItem
    if (tableItem.Items.Length == 0) {
        item := MacroItem()
        item.ID := AllocateCommandSerial("Item")
        tableItem.Items.Push(item)
        tableItem.RebuildIndex()
    }
    ; 兜底初始化统一内置控制键（宏循环/循环-跳出/分支-跳出 等），
    ; 否则新 scratch 条目的 VariableMap 为空 Map()，缺失键访问会抛 "No value was returned"
    InitSingleTableState(tableItem)
    item := tableItem.Items[1]
    if (item.ColorState != 0)
        return false
    item.Killed := false
    item.Pause := false
    item.ActionCount := 0
    item.ColorState := 1
    item.Remark := ""
    if (!preserveBranchExit) {
        item.VariableMap["循环-下一轮"] := false
        item.VariableMap["循环-跳出"] := false
        item.VariableMap["分支-跳出"] := false
        item.VariableMap["区块-跳出"] := false
    }

    if (IsObject(windowBindingContext))
        tableItem.EditorWindowBindingContext := windowBindingContext
    if (IsObject(windowInfoPreview))
        tableItem.WindowInfoPreview := windowInfoPreview
    completed := false
    try {
        UpdateMacroRunningCount(0, 1)
        RefreshItemColorUI(tableItem, 1)
        RunMacroBodyOnce(tableItem, macroText, 1, preserveBranchExit)
        completed := !item.Killed
        return completed
    } finally {
        if (IsObject(windowBindingContext))
            tableItem.DeleteProp("EditorWindowBindingContext")
        if (IsObject(windowInfoPreview))
            tableItem.DeleteProp("WindowInfoPreview")
        lastState := item.ColorState
        item.ColorState := 0
        UpdateMacroRunningCount(lastState, 0, !completed)
        RefreshItemColorUI(tableItem, 1)
    }
}

HandleOpenArg() {
    global MySoftData
    if (A_Args.Length <= 0) {
        if (MainSoftData.IsAdminStart && !A_IsAdmin)
            ElevateToAdmin()
        return
    }

    hasWinFlag := false
    loop A_Args.Length {
        argIndex := A_Index
        arg := A_Args[argIndex]
        flag := RmtCmdLaunchFlag(arg)
        if (flag == "--min") {
            MainSoftData.IsMinStart := true
            hasWinFlag := true
            continue
        }
        if (flag == "--show") {
            MainSoftData.IsMinStart := false
            hasWinFlag := true
            continue
        }
        if (flag == "--admin") {
            if (!A_IsAdmin) {
                ElevateToAdmin()
            }
            continue
        }
        if (flag == "--elevated") {
            continue
        }
        ; 窗口控制（--min / --show）独立于功能命令，不再接受混写
        if (hasWinFlag)
            return
        ; 首个非全局启动选项视为命令起始，收集该命令及其全部参数，
        ; 启动完成后由 RmtRunStartupCommands() 统一执行（依赖表/线程池/UI 就绪）
        MySoftData.StartupCmdArr := []
        MySoftData.StartupCmdArr.Push(arg)
        loop A_Args.Length - argIndex {
            MySoftData.StartupCmdArr.Push(A_Args[argIndex + A_Index])
        }
        break
    }
}

; 当前进程是否真正以提升权限运行（TokenIsElevated）
; 勿用 A_IsAdmin：管理员组成员在未提权时也可能为真，导致托盘误显「管理员权限」
IsProcessElevated() {
    hToken := 0
    if !DllCall("advapi32\OpenProcessToken", "ptr", DllCall("GetCurrentProcess", "ptr")
        , "uint", 0x0008, "ptr*", &hToken)  ; TOKEN_QUERY
        return false
    elev := 0
    retLen := 0
    ; TokenElevation = 20，TOKEN_ELEVATION.TokenIsElevated
    ok := DllCall("advapi32\GetTokenInformation", "ptr", hToken, "int", 20
        , "uint*", &elev, "uint", 4, "uint*", &retLen)
    DllCall("CloseHandle", "ptr", hToken)
    return ok && (elev != 0)
}

ElevateToAdmin() {
    args := ""
    loop A_Args.Length {
        arg := A_Args[A_Index]
        flag := RmtCmdLaunchFlag(arg)
        if (flag != "--admin" && flag != "--elevated")
            args .= " " RmtCmdQuote(arg)
    }
    try {
        Run("*RunAs " RmtCmdHostCommand() " --elevated" args, RmtPaths.Script())
        ExitApp()
    }
}

SetEditData() {
    visitMap := Map()
    loop MySoftData.TableInfo.Length {
        tableIndex := A_Index
        tableItem := MySoftData.TableInfo[tableIndex]
        if (!IsMacroTable(tableIndex))
            continue

        for item in tableItem.Items {
            if (item.Macro == "")
                continue

            ; 替换模块存的是键名列表，不经过宏指令解析。
            if (GetFoldKind(tableItem.GetFold(item.FoldID), tableItem) == "Replace") {
                if (ReplaceKeysUseJoy(item.Macro))
                    MySoftData.HasJoyMacro := true
                continue
            }
            SetGlobalData(item.Macro, visitMap)
        }
    }
}

;0默认状态 1运行 2暂停 3终止
UpdateMacroRunningCount(LastState, State, cancelled := false) {
    if (State == 1 && LastState != 1)
        SupportReminder.OnActivity()
    value := 0
    if ((LastState == 0 || LastState == 3) && State == 1) ;运行+1
        value := 1
    else if (LastState == 1 && State != 1)  ;结束 | 暂停 | 终止 -1
        value := -1
    else if (LastState == 2 && State == 1)  ;取消暂停+1
        value := 1

    MySoftData.MacroRunningCount += value
    if (MySoftData.MacroRunningCount < 0)
        MySoftData.MacroRunningCount := 0

    curState := MySoftData.MacroRunningCount > 0
    if (curState != MySoftData.IsMacroWorking) {
        MySoftData.IsMacroWorking := curState
        UpdateMacroTrayIcon()
        MyCMDTipGui.OnToggleMacroWorkState()
        ; 只有最后一个宏从运行回到默认状态才算正常完成。暂停、终止和强制清零直接结束动画。
        PetHost.OnMacroWorking(curState, !curState && (cancelled || LastState != 1 || State != 0))
    }
}

;批量移除文件的“来自互联网”标记（Zone.Identifier）。 防止文件被锁定
UnblockZoneIdentifier() {
    markerFile := RmtPaths.App("Setting\.unblocked")
    if (FileExist(markerFile)) {
        markerTime := FileGetTime(markerFile)
        exeTime := FileGetTime(RmtPaths.ScriptFile)
        if (exeTime <= markerTime)
            return
    }

    try {
        fullCmd := 'powershell.exe -NoProfile -WindowStyle Hidden -Command "Get-ChildItem -Path "' RmtPaths.Script() '" -Recurse -File | ForEach-Object { try { Unblock-File -Path $_.FullName -ErrorAction Stop } catch {} }; if ($?) { New-Item -Path "' markerFile '" -ItemType File -Force | Out-Null }"'
        Run(fullCmd, , "Hide")
    }
}

; ──────────────────────────────────────────────────────────────────────
; 儲存前智能跳脫（介面格式 → 存儲格式）
;
; 規則：
;   1. 已有變量 {var} -> 保持 {var}
;   2. 一般 {        -> /{
;   3. 一般 }        -> /}
; ──────────────────────────────────────────────────────────────────────
SmartEscapeVarText(text) {
    varMap := Map()
    for v in GetGuiVarArr("all") {
        varMap[v] := true
        varMap[GetBuiltinVarName(v)] := true
    }

    result := ""
    pos := 1
    len := StrLen(text)

    while (pos <= len) {
        ch := SubStr(text, pos, 1)

        if (ch = "{") {
            endPos := InStr(text, "}", false, pos + 1)
            if (endPos) {
                content := SubStr(text, pos + 1, endPos - pos - 1)

                ; 只保留 varMap 內的既有變量
                if (content != "" && varMap.Has(content)) {
                    result .= "{" . content . "}"
                    pos := endPos + 1
                    continue
                }
            }

            ; 非變量 / 無法成組：跳脫
            result .= "/{"
        }
        else if (ch = "}") {
            result .= "/}"
        }
        else {
            result .= ch
        }

        pos++
    }

    return result
}

; ──────────────────────────────────────────────────────────────────────
; 介面顯示前還原（存儲格式 → 介面格式）
; ──────────────────────────────────────────────────────────────────────
UnescapeVarText(text) {
    text := StrReplace(text, "/{", "{")
    text := StrReplace(text, "/}", "}")
    return text
}
