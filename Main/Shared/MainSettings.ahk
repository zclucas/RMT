; 工具页文本、图片、通用的快捷键目录；软件维护入口不参与。
; 设置展示、恢复默认、配置读写和注册共用，所有工具默认不绑定。
ToolShortcutDefs() {
    static defs := [
        {f: "ToolVoiceInputHotkey", l: "语音输入", t: false},
        {f: "ToolTextFilterHotKey", l: "截图取字", t: false},
        {f: "ToolImageTextHotkey", l: "图片取字", t: false},
        {f: "ToolTranslateShotHotkey", l: "截图翻译", t: false},
        {f: "ToolTranslateImageHotkey", l: "图片翻译", t: false},
        {f: "ToolTextTranslateHotkey", l: "文本翻译", t: false},
        {f: "ToolTextDiffHotkey", l: "文本对比", t: false},
        {f: "ScreenShotHotKey", l: "截图", t: false},
        {f: "ToolImageCompressHotkey", l: "压缩", t: false},
        {f: "ToolImageEditorHotkey", l: "图片编辑", t: false},
        {f: "FreePasteHotKey", l: "自由贴", t: false},
        {f: "ToolFileManageHotkey", l: "文件管理", t: false},
        {f: "ToolDiskCleanHotkey", l: "磁盘清理", t: false},
        {f: "ToolQrDecodeHotkey", l: "二维码识别", t: false},
        {f: "ToolQrGenerateHotkey", l: "二维码生成", t: false}
    ]
    return defs
}

ReadMacroTotalCount(file, fallback := 0) {
    count := CfgRead(file, "UserSettings", "MacroTotalCount")
    if (IsInteger(count) && count >= 0)
        return Integer(count)
    return fallback
}

NormalizeStopTipAudio(path, rootDir) {
    rootDir := RTrim(rootDir, "\/")
    normalized := StrReplace(path, "/", "\")
    ; 旧版内置终止音复用 End.wav，升级为独立提示音；保留自定义文件。
    return path == "" || StrCompare(normalized, rootDir "\Audio\End.wav", false) == 0
        || StrCompare(normalized, "Audio\End.wav", false) == 0
        ? rootDir "\Audio\Stop.wav" : path
}

LoadMainSetting() {
    global MainSoftData, MySoftData
    global SettingSection := "UserSettings"
    MySoftData.CurSettingName := CfgRead(SettingFile, SettingSection, "CurSettingName", "RMT默认配置")
    MainSoftData.SettingArrStr := CfgRead(SettingFile, SettingSection, "SettingArrStr", "RMT默认配置")
    MainSoftData.HasSaved := CfgRead(SettingFile, SettingSection, "HasSaved", false)
    MainSoftData.IsReload := CfgRead(SettingFile, SettingSection, "IsReload", false)
    MySoftData.NormalPeriod := CfgRead(SettingFile, SettingSection, "NormalPeriod", 50)
    MainSoftData.HoldFloat := CfgRead(SettingFile, SettingSection, "HoldFloat", 0)
    MainSoftData.PreIntervalFloat := CfgRead(SettingFile, SettingSection, "PreIntervalFloat", 0)
    MainSoftData.IntervalFloat := CfgRead(SettingFile, SettingSection, "IntervalFloat", 0)
    MainSoftData.CoordXFloat := CfgRead(SettingFile, SettingSection, "CoordXFloat", 0)
    MainSoftData.CoordYFloat := CfgRead(SettingFile, SettingSection, "CoordYFloat", 0)
    MainSoftData.SuspendHotkey := CfgRead(SettingFile, SettingSection, "SuspendHotkey", "!p")
    MainSoftData.GlobalSearchHotkey := CfgRead(SettingFile, SettingSection, "GlobalSearchHotkey", "^f")
    MainSoftData.PauseHotkey := CfgRead(SettingFile, SettingSection, "PauseHotkey", "!i")
    MainSoftData.KillMacroHotkey := CfgRead(SettingFile, SettingSection, "KillMacroHotkey", "!k")
    ; 输入弹窗「按住说话」（设置→快捷键→工具→语音输入）。默认不绑定。
    MainSoftData.VoiceInputHotkey := CfgRead(SettingFile, SettingSection, "VoiceInputHotkey", "")
    ; §14.5 / IDE 式调试：逻辑树调试热键（默认 继续=F5 / 步入=F11，可在设置→快捷键修改）
    MainSoftData.DebugRunHotkey := CfgRead(SettingFile, SettingSection, "DebugRunHotkey", "f5")
    MainSoftData.DebugStepHotkey := CfgRead(SettingFile, SettingSection, "DebugStepHotkey", "f11")
    MainSoftData.DebugStepOverHotkey := CfgRead(SettingFile, SettingSection, "DebugStepOverHotkey", "f10")
    MainSoftData.DebugStepOutHotkey := CfgRead(SettingFile, SettingSection, "DebugStepOutHotkey", "+f11")
    MainSoftData.DebugRunToCursorHotkey := CfgRead(SettingFile, SettingSection, "DebugRunToCursorHotkey", "^f10")
    MainSoftData.DebugToggleSkipHotkey := CfgRead(SettingFile, SettingSection, "DebugToggleSkipHotkey", "^/")
    MainSoftData.DebugRunAllHotkey := CfgRead(SettingFile, SettingSection, "DebugRunAllHotkey", "^f5")
    MainSoftData.IsToolCheck := CfgRead(SettingFile, SettingSection, "IsToolCheck", false)
    MainSoftData.ToolCheckHotKey := CfgRead(SettingFile, SettingSection, "ToolCheckHotKey", "!o")
    MainSoftData.ToolRecordMacroHotKey := CfgRead(SettingFile, SettingSection, "RecordMacroHotKey", "!r")
    for def in ToolShortcutDefs()
        MainSoftData.%def.f% := CfgRead(SettingFile, SettingSection, def.f, "")
    MainSoftData.RecordKeyboard := CfgRead(SettingFile, SettingSection, "RecordKeyboard", true)
    MainSoftData.RecordMouse := CfgRead(SettingFile, SettingSection, "RecordMouse", true)
    MainSoftData.RecordJoy := CfgRead(SettingFile, SettingSection, "RecordJoy", false)
    MainSoftData.RecordMouseTrail := CfgRead(SettingFile, SettingSection, "RecordMouseTrail", 1)
    MainSoftData.RecordMouseTrailSpeed := CfgRead(SettingFile, SettingSection, "RecordMouseTrailSpeed", 95)
    MainSoftData.RecordHoldMuti := CfgRead(SettingFile, SettingSection, "RecordHoldMuti", false)
    MainSoftData.RecordAutoLoosen := CfgRead(SettingFile, SettingSection, "RecordAutoLoosen", true)
    MainSoftData.RecordJoyInterval := CfgRead(SettingFile, SettingSection, "RecordJoyInterval", 50)
    MainSoftData.RecordShowBorder := CfgRead(SettingFile, SettingSection, "RecordShowBorder", true)
    MainSoftData.RecordBackground := CfgRead(SettingFile, SettingSection, "RecordBackground", false)
    MainSoftData.RecordBackgroundWin := CfgRead(SettingFile, SettingSection, "RecordBackgroundWin", "{宏设置窗口绑定}")
    MainSoftData.OCRTypeValue := RuntimeChoice.Code("OCRTypeValue", CfgRead(SettingFile, SettingSection, "OCRType", 1))
    rapidModel := CfgRead(SettingFile, SettingSection, "RapidOcrModel", "tiny")
    MainSoftData.RapidOcrModel := rapidModel == "small" || rapidModel == "medium" ? rapidModel : "tiny"
    MainSoftData.TesseractOcrLanguage := CfgRead(SettingFile, SettingSection, "TesseractOcrLanguage", "")
    MainSoftData.WindowsOcrLanguage := CfgRead(SettingFile, SettingSection, "WindowsOcrLanguage", "")
    MainSoftData.ExcelBackend := CfgRead(SettingFile, SettingSection, "ExcelBackend", 1) == 2 ? 2 : 1
    MainSoftData.IsBootStart := CfgRead(SettingFile, SettingSection, "IsBootStart", false)
    if (MainSoftData.IsBootStart == 1 || MainSoftData.IsBootStart == 2)
        MainSoftData.IsBootStart := true
    else if (MainSoftData.IsBootStart == "false" || MainSoftData.IsBootStart == 0)
        MainSoftData.IsBootStart := false
    else
        MainSoftData.IsBootStart := !!MainSoftData.IsBootStart
    MainSoftData.IsAdminStart := CfgRead(SettingFile, SettingSection, "IsAdminStart", false)
    if (MainSoftData.IsAdminStart == 1 || MainSoftData.IsAdminStart == "true")
        MainSoftData.IsAdminStart := true
    else if (MainSoftData.IsAdminStart == "false" || MainSoftData.IsAdminStart == 0)
        MainSoftData.IsAdminStart := false
    else
        MainSoftData.IsAdminStart := !!MainSoftData.IsAdminStart
    reportRaw := String(CfgRead(SettingFile, SettingSection, "IsDataReport", true))
    MainSoftData.IsDataReport := !(reportRaw = "0" || reportRaw = "false")
    MainSoftData.ShowSplitLine := CfgRead(SettingFile, SettingSection, "ShowSplitLine", false)
    MainSoftData.ShowMacroGroups := CfgRead(SettingFile, SettingSection, "ShowMacroGroups", false)
    MainSoftData.FixedMenuWheel := CfgRead(SettingFile, SettingSection, "FixedMenuWheel", false)
    MainSoftData.MenuWheelSelectMode := CfgRead(SettingFile, SettingSection, "MenuWheelSelectMode", 2)
    MainSoftData.MenuWheelShowTooltip := CfgRead(SettingFile, SettingSection, "MenuWheelShowTooltip", false)
    MainSoftData.MenuWheelScale := CfgRead(SettingFile, SettingSection, "MenuWheelScale", 100)
    MainSoftData.Theme := CfgRead(SettingFile, SettingSection, "Theme", "RMT_Light")
    MainSoftData.TrayTipShown := (CfgRead(SettingFile, SettingSection, "TrayTipShown", "0") == "1")
    ; 已有缩放/旧版显式字号沿用；没有用户设置时默认 110%。
    global XAML_FontSizeDelta, XAML_FontSizeBase, XAML_FontSizeDefault, XAML_FontWeight, XAML_TextClarity
    uiScale := CfgRead(SettingFile, SettingSection, "UiScale", "")
    if (uiScale == "") {
        fs := CfgRead(SettingFile, SettingSection, "FontSize", "")
        if (IsNumber(fs)) {
            uiScale := UiScaleFromLegacyFontSize(fs)
        } else {
            themeFs := CfgRead(GetThemesPath(), MainSoftData.Theme, "FontSize", "")
            ; 主题的基准字号 15 不视为用户选择的旧缩放。
            uiScale := IsNumber(themeFs) && Number(themeFs) != 15 ? UiScaleFromLegacyFontSize(themeFs) : 110
        }
    }
    ApplyUserUiScale(uiScale, false)
    try {
        themeFile := GetThemesPath()
        MainSoftData.FontWeight := FontWeightToNum(CfgRead(themeFile, MainSoftData.Theme, "FontWeight", "400"))
        XAML_FontWeight := MainSoftData.FontWeight
        MainSoftData.FontClarity := "1"   ; 文字清晰度固定 1（标准平滑）
        XAML_TextClarity := 1
    }
    ; 界面浮窗配置（非颜色）
    for key, value in MacroStatusSettings.Defaults()
        MainSoftData.%key% := MacroStatusSettings.Normalize(key, CfgRead(SettingFile, SettingSection, key, value))
    MainSoftData.UIPanelShowOnActive := CfgRead(SettingFile, SettingSection, "UIPanelShowOnActive", true)
    MainSoftData.UIPanelBtnHeight := CfgRead(SettingFile, SettingSection, "UIPanelBtnHeight", 34)
    MainSoftData.UIPanelFontSize := CfgRead(SettingFile, SettingSection, "UIPanelFontSize", 12)
    MainSoftData.UIPanelBtnWidth := CfgRead(SettingFile, SettingSection, "UIPanelBtnWidth", 80)
    MainSoftData.UIPanelCols := CfgRead(SettingFile, SettingSection, "UIPanelCols", 3)
    MainSoftData.UIPanelBall := CfgRead(SettingFile, SettingSection, "UIPanelBall", "")
    MainSoftData.UIPanelBallPos := CfgRead(SettingFile, SettingSection, "UIPanelBallPos", "")
    MainSoftData.UIPanelPos := CfgRead(SettingFile, SettingSection, "UIPanelPos", "")
    MainSoftData.CountDownFontSize := CfgRead(SettingFile, SettingSection, "CountDownFontSize", 15)
    backgroundAlpha := CfgRead(SettingFile, SettingSection, "CountDownBackgroundAlpha", 50)
    MainSoftData.CountDownBackgroundAlpha := IsNumber(backgroundAlpha) ? Max(0, Min(100, Round(backgroundAlpha))) : 50
    MainSoftData.CountDownStyle := Integer(CfgRead(SettingFile, SettingSection, "CountDownStyle", 2))
    if (MainSoftData.CountDownStyle < 1 || MainSoftData.CountDownStyle > 3)
        MainSoftData.CountDownStyle := 2
    MainSoftData.CountDownPadZero := CfgRead(SettingFile, SettingSection, "CountDownPadZero", true)
    MainSoftData.CountDownShowName := CfgRead(SettingFile, SettingSection, "CountDownShowName", true)
    MainSoftData.CountDownShowBackground := CfgRead(SettingFile, SettingSection, "CountDownShowBackground", true)
    ; 主题文件由主进程在 LoadMainSetting 之前补齐（见 GlobalUtil）；这里只读不建。
    ; 统一主题颜色（轮盘/浮窗/指令显示），不兼容旧分散颜色配置
    AppThemeUtil.LoadFromToml()
    MainSoftData.IsModalSubGui := CfgRead(SettingFile, SettingSection, "IsModalSubGui", true)
    rawTimingTz := Trim(String(CfgRead(SettingFile, SettingSection, "TimingTimezone", "local")))
    MainSoftData.TimingTimezone := (rawTimingTz != "local" && IsInteger(rawTimingTz) && Integer(rawTimingTz) >= -12 && Integer(rawTimingTz) <= 14) ? String(Integer(rawTimingTz)) : "local"
    MainSoftData.MutiThreadNum := CfgRead(SettingFile, SettingSection, "MutiThreadNum", -1)
    rawTranslateTimeout := CfgRead(SettingFile, SettingSection, "TranslateTimeoutMs", 30000)
    MainSoftData.TranslateEngine := CurrentCommandChoice(CfgRead(SettingFile, SettingSection, "TranslateEngine", "Index-Translate 2B"), TranslateCommand.Engines)
    MainSoftData.TranslateDevice := CurrentCommandChoice(CfgRead(SettingFile, SettingSection, "TranslateDevice", "自动"), TranslateCommand.Devices)
    MainSoftData.TranslateTarget := CurrentCommandChoice(CfgRead(SettingFile, SettingSection, "TranslateTarget", "简体中文"), TranslateCommand.Targets)
    MainSoftData.TranslateTargetCustom := CfgRead(SettingFile, SettingSection, "TranslateTargetCustom", "")
    MainSoftData.TranslateGlossary := JSON.stringify(TranslateCommand.ParseGlossary(CfgRead(SettingFile, SettingSection, "TranslateGlossary", "[]")), 0)
    MainSoftData.TranslateTimeoutMs := IsInteger(rawTranslateTimeout) ? Integer(rawTranslateTimeout) : 30000
    if (MainSoftData.TranslateTimeoutMs < 1000 || MainSoftData.TranslateTimeoutMs > 3600000)
        MainSoftData.TranslateTimeoutMs := 30000
    MainSoftData.DynamicCorePoolSize := CfgRead(SettingFile, SettingSection, "DynamicCorePoolSize", 2)
    MainSoftData.ElasticTimeout := CfgRead(SettingFile, SettingSection, "ElasticTimeout", 30)
    MainSoftData.MacroStopType := Integer(CfgRead(SettingFile, SettingSection, "MacroStopType", 1))
    if (MainSoftData.MacroStopType != 1 && MainSoftData.MacroStopType != 2)
        MainSoftData.MacroStopType := 1
    MainSoftData.SearchImageAdaptive := CfgRead(SettingFile, SettingSection, "SearchImageAdaptive", false)
    MainSoftData.SearchImageType := Integer(CfgRead(SettingFile, SettingSection, "SearchImageType", 1))
    if (MainSoftData.SearchImageType != 1 && MainSoftData.SearchImageType != 2)
        MainSoftData.SearchImageType := 1
    MainSoftData.SoftBGColor := CfgRead(SettingFile, SettingSection, "SoftBGColor", "f0f0f0")
    ; §11 主界面背景图（全局配置，空=不启用）
    MainSoftData.BackImagePath := CfgRead(SettingFile, SettingSection, "BackImagePath", "")
    MainSoftData.NoVariableTip := CfgRead(SettingFile, SettingSection, "NoVariableTip", true)
    ; 日志通道级别
    global RMTLogBusinessEnabled, RMTLogSysMinLevel
    MainSoftData.LogChannelLevels := CfgRead(SettingFile, SettingSection, "LogChannelLevels",
        "system=" CfgRead(SettingFile, SettingSection, "SysLogLevels", "warn,error")
        . ";macro=" (CfgRead(SettingFile, SettingSection, "BusinessLog", true) ? "info,warn,error" : ""))
    RMTLogApplyChannelConfig(MainSoftData.LogChannelLevels)
    MainSoftData.SysLogMinLevel := RMTLogChannelSelected("system")
    MainSoftData.BusinessLog := RMTLogBusinessEnabled
    ; 侧栏布局由主进程与 Worker 共用；AI 助手配置仅在主进程加载。
    rawPanelW := CfgRead(SettingFile, SettingSection, "AiPanelWidth", 500)
    MainSoftData.AiPanelWidth := IsNumber(rawPanelW) ? Integer(rawPanelW) : 500
    MainSoftData.SidePanelOpen := !!CfgRead(SettingFile, SettingSection, "SidePanelOpen", true)
    rawSideMode := CfgRead(SettingFile, SettingSection, "SidePanelMode", "AI助手")
    MainSoftData.SidePanelMode := rawSideMode == "逻辑树" ? "逻辑树" : "AI助手"
    MainSoftData.LogicTreeBranchSplit := !!CfgRead(SettingFile, SettingSection, "LogicTreeBranchSplit", false)
    ; 提示方式 0=不提示 1=气泡 2=弹窗；旧布尔配置按原语义迁移（true→气泡/弹窗，false→不提示）。
    MainSoftData.LogWarnMode := RmtNotifyModeFromCfg(CfgRead(SettingFile, SettingSection, "LogWarnMode", ""), CfgRead(SettingFile, SettingSection, "LogWarnBubble", true), RMT_NOTIFY_TIP)
    MainSoftData.LogErrorMode := RmtNotifyModeFromCfg(CfgRead(SettingFile, SettingSection, "LogErrorMode", ""), CfgRead(SettingFile, SettingSection, "LogErrorBadge", true), RMT_NOTIFY_POPUP)
    ; §23 网络触发：监听端口（默认 16888，NetworkNormalizePort 钳制 1-65535）
    MainSoftData.NetworkPort := NetworkNormalizePort(CfgRead(SettingFile, SettingSection, "NetworkPort", 16888))
    MySoftData.CMDTip := CfgRead(SettingFile, SettingSection, "CMDTip", false)
    MainSoftData.ShowL2dMascot := !!CfgRead(SettingFile, SettingSection, "ShowL2dMascot", false)
    MainSoftData.L2dMascotHotkey := CfgRead(SettingFile, SettingSection, "L2dMascotHotkey", "")
    ; 桌宠：按钮条、宏起止说话、唤醒、断句与语速。范围在这里钳一次，旧配置手改坏了也能起来。
    MainSoftData.L2dShowButtons := !!CfgRead(SettingFile, SettingSection, "L2dShowButtons", true)
    MainSoftData.L2dSayKind := !!CfgRead(SettingFile, SettingSection, "L2dSayKind", true)
    MainSoftData.L2dWake := !!CfgRead(SettingFile, SettingSection, "L2dWake", true)
    MainSoftData.L2dWakeWords := Trim(CfgRead(SettingFile, SettingSection, "L2dWakeWords", "小兔小兔,若小兔"))
    MainSoftData.L2dSilentMs := Max(300, Min(3000, Integer(CfgRead(SettingFile, SettingSection, "L2dSilentMs", 900))))
    MainSoftData.L2dListenMs := Max(3000, Min(60000, Integer(CfgRead(SettingFile, SettingSection, "L2dListenMs", 15000))))
    MainSoftData.L2dMicId := CfgRead(SettingFile, SettingSection, "L2dMicId", "")
    MainSoftData.L2dBarge := !!CfgRead(SettingFile, SettingSection, "L2dBarge", false)
    MainSoftData.L2dTtsEnabled := !!CfgRead(SettingFile, SettingSection, "L2dTtsEnabled", true)
    MainSoftData.L2dTtsSpeed := Max(50, Min(200, Integer(CfgRead(SettingFile, SettingSection, "L2dTtsSpeed", 100))))
    MainSoftData.L2dScale := Max(40, Min(150, Integer(CfgRead(SettingFile, SettingSection, "L2dScale", 80))))
    MainSoftData.CheckForeground := CfgRead(SettingFile, SettingSection, "CheckForeground", false)
    MainSoftData.BGMouseCursor := !!CfgRead(SettingFile, SettingSection, "BGMouseCursor", false)
    MainSoftData.ScreenShotType := CfgRead(SettingFile, SettingSection, "ScreenShotType", 3)
    MainSoftData.KeyDownDownType := CfgRead(SettingFile, SettingSection, "KeyDownDown", 1)
    MainSoftData.AutoLoosenModifier := !!CfgRead(SettingFile, SettingSection, "AutoLoosenModifier", true)
    MainSoftData.ContinuousTrigger := !!CfgRead(SettingFile, SettingSection, "ContinuousTrigger", true)
    MainSoftData.AgreeAgreement := CfgRead(SettingFile, SettingSection, "AgreeAgreement", false)
    MySoftData.WinPosX := CfgRead(SettingFile, SettingSection, "WinPosX", 0)
    MySoftData.WinPosY := CfgRead(SettingFile, SettingSection, "WinPosY", 0)
    ; 全部宏已合并为唯一入口，旧版隐藏页签设置不再应用。
    MainSoftData.TabVisibleMap := Map("Normal", true)
    MainSoftData.Lang := CfgRead(SettingFile, SettingSection, "Lang", "简中")
    MainSoftData.FontType := CfgRead(SettingFile, SettingSection, "FontType", "微软雅黑")
    MainSoftData.JoyType := RmtJoyOutputLabel(CfgRead(SettingFile, SettingSection, "JoyType", ""))
    MainSoftData.TriggerJoyType := CfgRead(SettingFile, SettingSection, "TriggerJoyType", "Xbox")
    rawLtRt := CfgRead(SettingFile, SettingSection, "JoyLtRtAsButton", true)
    MainSoftData.JoyLtRtAsButton := !(rawLtRt == 0 || rawLtRt == "0" || rawLtRt == "false" || rawLtRt == "False")
    MainSoftData.PreferredMacroEditor := Integer(CfgRead(SettingFile, SettingSection, "PreferredMacroEditor", 1))
    MainSoftData.SharedCopy := !!CfgRead(SettingFile, SettingSection, "SharedCopy", false)
    MainSoftData.GeneralContextMenu := CfgRead(SettingFile, SettingSection, "GeneralContextMenu", "")
    MainSoftData.BranchContextMenu  := CfgRead(SettingFile, SettingSection, "BranchContextMenu",  "")
    if (MainSoftData.PreferredMacroEditor != 1 && MainSoftData.PreferredMacroEditor != 2)
        MainSoftData.PreferredMacroEditor := 1
    MainSoftData.RemarkAutoType := Integer(CfgRead(SettingFile, SettingSection, "RemarkAutoType", 2))
    if (MainSoftData.RemarkAutoType != 1 && MainSoftData.RemarkAutoType != 2 && MainSoftData.RemarkAutoType != 3)
        MainSoftData.RemarkAutoType := 2
    ; CMD 默认：宽按 DPI 缩放，高 300，X = 屏幕宽 - 显示宽（物理像素 / -DPIScale）
    defCMDWidth := GetDefaultCMDTipWidth()
    MainSoftData.CMDWidth := Max(320, Integer(CfgRead(SettingFile, SettingSection, "CMDWidth", defCMDWidth)))
    MainSoftData.CMDHeight := Max(320, Integer(CfgRead(SettingFile, SettingSection, "CMDHeight", 420)))
    MainSoftData.CMDPosX := CfgRead(SettingFile, SettingSection, "CMDPosX", GetDefaultCMDTipX(MainSoftData.CMDWidth))
    MainSoftData.CMDPosY := CfgRead(SettingFile, SettingSection, "CMDPosY", GetDefaultCMDTipY())
    MainSoftData.CMDShowKeys := !!CfgRead(SettingFile, SettingSection, "CMDShowKeys", true)
    MainSoftData.MonitorHideFromRemote := !!CfgRead(SettingFile, SettingSection, "MonitorHideFromRemote", false)
    MainSoftData.CMDTransparency := CfgRead(SettingFile, SettingSection, "CMDTransparency", 50)
    MainSoftData.CMDFontSize := CfgRead(SettingFile, SettingSection, "CMDFontSize", 12)
    ; 日志目录：旧配置键 CMDLogFilePath 直接沿用，避免升级后丢设置。
    ; 旧的绝对路径（上次安装目录\Log）在内存里已收成相对路径，回写由主进程统一做
    ; （EnsureMainSettingPersisted）；本函数只读，Worker 也走这一份。
    rawLogDir := CfgRead(SettingFile, SettingSection, "LogDir", CfgRead(SettingFile, SettingSection, "CMDLogFilePath", ""))
    MainSoftData.LogDir := CMDLogCalibrateStored(rawLogDir)
    MainSoftData.StartTipAudio := CfgRead(SettingFile, SettingSection, "StartTipAudio", A_WorkingDir "\Audio\Start.wav")
    MainSoftData.EndTipAudio := CfgRead(SettingFile, SettingSection, "EndTipAudio", A_WorkingDir "\Audio\End.wav")
    MainSoftData.StopTipAudio := NormalizeStopTipAudio(CfgRead(SettingFile, SettingSection, "StopTipAudio", ""), A_WorkingDir)
    MainSoftData.VarListenTop := true
    rawVarInteraction := CfgRead(SettingFile, SettingSection, "VarListenInteractive", false)
    MainSoftData.VarListenInteractive := rawVarInteraction == 1 || StrLower(String(rawVarInteraction)) == "true"
    MainSoftData.IsOpenListenVar := CfgRead(SettingFile, SettingSection, "IsOpenListenVar", false)
    MainSoftData.VarMonitorCollapsed := !!CfgRead(SettingFile, SettingSection, "VarMonitorCollapsed", false)
    MainSoftData.VarFloatPos := CfgRead(SettingFile, SettingSection, "VarFloatPos", "")
    MainSoftData.ListenVarPos := CfgRead(SettingFile, SettingSection, "ListenVarPos", "")
    MainSoftData.VarListenWidth := Max(320, Integer(CfgRead(SettingFile, SettingSection, "VarListenWidth", 400)))
    MainSoftData.VarListenHeight := Max(320, Integer(CfgRead(SettingFile, SettingSection, "VarListenHeight", 420)))
    MainSoftData.VarListenTransparency := Max(0, Min(100, Integer(CfgRead(SettingFile, SettingSection, "VarListenTransparency", 50))))
    MySoftData.MacroTotalCount := ReadMacroTotalCount(SettingFile)

    MySoftData.TableInfo := CreateTableItemArr()
    SetFontList()
    LangInitSetting()
    LangKeysInit()
}

; ============================================================
; 主进程专用：把 LoadMainSetting 里算出的「校正结果 / 兜底默认值」落定。
; 单独成一步，是为了让 LoadMainSetting 保持纯读——Worker 也调用它，
; 而 Worker 只该拿着配置去执行宏，不该回写任何文件。
; ============================================================
EnsureMainSettingPersisted() {
    global MainSoftData
    ; 旧安装目录留下的绝对日志路径 → 相对路径，换文件夹后不用再手选
    rawLog := CfgRead(SettingFile, SettingSection, "LogDir", "")
    if (MainSoftData.LogDir != CMDLogNorm(rawLog) && !(MainSoftData.LogDir == "" && Trim(rawLog) == ""))
        try CfgWrite(MainSoftData.LogDir, SettingFile, SettingSection, "LogDir")
    ; 仅主进程落定迁移档位，Worker 加载设置始终只读。
    if (CfgRead(SettingFile, SettingSection, "UiScale", "") != MainSoftData.UiScale)
        try CfgWrite(MainSoftData.UiScale, SettingFile, SettingSection, "UiScale")
    ; 安装检测只在主进程执行；Worker 不加载驱动安装模块，只读取已保存的类型。
    MainSoftData.JoyType := RmtJoyOutputSelection(MainSoftData.JoyType)
    if (MainSoftData.JoyType != "" && CfgRead(SettingFile, SettingSection, "JoyType", "") != MainSoftData.JoyType) {
        try {
            CfgWrite(MainSoftData.JoyType, SettingFile, SettingSection, "JoyType")
            Cfg_FlushFile(SettingFile) ; 在启动 Worker 前落盘，避免读取到旧的默认类型。
        }
    }
    ; 日志体积由 LogUtil 按大小滚动控制，启动时不再做按天清理。
}


; 把路径里的 \..\ 消掉（GetFullPathName 只做字符串规整，不要求路径存在）。
ResolvePathNoDotDot(p) {
    p := RTrim(String(p), "\")
    if (!InStr(p, ".."))
        return p
    buf := Buffer(65536 * 2, 0)
    n := DllCall("GetFullPathNameW", "Str", p, "UInt", 65536, "Ptr", buf, "Ptr", 0)
    return (n > 0) ? StrGet(buf, n) : p
}

; ============================================================
; 数据文件路径表：主进程与 Worker 共用这一份定义。
; rootDir = 软件根目录（主进程传 A_WorkingDir，Worker 传 A_WorkingDir "\.."）。
; 以前主进程和 Worker 各抄一份 37 项的表，新增配置文件漏改一边不会报错，
; 只会让 Worker 静默读到空路径。
; 这里只算路径：建目录、旧格式迁移、展开扁平宏都是主进程启动时的事（见 InitFilePath）。
; ============================================================
InitDataFilePaths(rootDir) {
    global ProjectRootDir := ResolvePathNoDotDot(rootDir)
    global StartTipAudio := (MainSoftData.StartTipAudio != "" && FileExist(MainSoftData.StartTipAudio)) ? MainSoftData.StartTipAudio : ProjectRootDir "\Audio\Start.wav"
    global EndTipAudio := (MainSoftData.EndTipAudio != "" && FileExist(MainSoftData.EndTipAudio)) ? MainSoftData.EndTipAudio : ProjectRootDir "\Audio\End.wav"
    stopPath := NormalizeStopTipAudio(MainSoftData.StopTipAudio, ProjectRootDir)
    global StopTipAudio := FileExist(stopPath) ? stopPath : ProjectRootDir "\Audio\Stop.wav"
    global ViGEmDllPath := ProjectRootDir "\Plugins\ViGEm\ViGEmWrapper.dll"
    global AHIDllDir := ProjectRootDir "\Plugins\AhiDriver"
    global AHIPluginDir := ProjectRootDir "\Plugins\AhiDriver\installer"

    cfgDir := ProjectRootDir "\Setting\" MySoftData.CurSettingName
    global ArrayFile := cfgDir "\ArrayFile.toml"
    global MacroFile := cfgDir "\MacroFile.toml"
    global SearchFile := cfgDir "\SearchFile.toml"
    global SearchAllFile := cfgDir "\SearchAllFile.toml"
    global SearchProFile := cfgDir "\SearchProFile.toml"
    global SearchComboFile := cfgDir "\SearchComboFile.toml"
    global CompareFile := cfgDir "\CompareFile.toml"
    global CompareProFile := cfgDir "\CompareProFile.toml"
    global MMProFile := cfgDir "\MMProFile.toml"
    global BGKeyFile := cfgDir "\BGKeyFile.toml"
    global TimingFile := cfgDir "\TimingFile.toml"
    global RunFile := cfgDir "\RunFile.toml"
    global OutputFile := cfgDir "\OutputFile.toml"
    global PromptFile := cfgDir "\PromptFile.toml"
    global VariableFile := cfgDir "\VariableFile.toml"
    global ExVariableFile := cfgDir "\ExVariableFile.toml"
    global TextOpsFile := cfgDir "\TextOpsFile.toml"
    global SubMacroFile := cfgDir "\SubMacroFile.toml"
    global LoopFile := cfgDir "\LoopFile.toml"
    global OperationFile := cfgDir "\OperationFile.toml"
    global BGMouseFile := cfgDir "\BGMouseFile.toml"
    global InputFile := cfgDir "\InputFile.toml"
    global HttpRequestFile := cfgDir "\HttpRequestFile.toml"
    global BrowserFile := cfgDir "\BrowserFile.toml"
    global WindowControlFile := cfgDir "\WindowControlFile.toml"
    global AiDecisionFile := cfgDir "\AiDecisionFile.toml"
    global YoloFile := cfgDir "\YoloFile.toml"
    global TranslateFile := cfgDir "\TranslateFile.toml"
    global ProcessManageFile := cfgDir "\ProcessManageFile.toml"
    global FileIOFile := cfgDir "\FileIOFile.toml"
    global WindowManageFile := cfgDir "\WindowManageFile.toml"
    global KeyCheckFile := cfgDir "\KeyCheckFile.toml"
    global JoyCheckFile := cfgDir "\JoyCheckFile.toml"
    global CommentFile := cfgDir "\CommentFile.toml"
    global ScreenShotFile := cfgDir "\ScreenShotFile.toml"
    global GraphNodeFile := cfgDir "\GraphNodeFile.toml"
    global GraphStartNodeFile := cfgDir "\GraphStartNodeFile.toml"
    ; 间隔/按键/RMT 可走配置文件；普通移动为内联，MoveDataFile 仅兼容旧编号指令
    global IntervalFile := cfgDir "\IntervalFile.toml"
    global KeyDataFile := cfgDir "\KeyDataFile.toml"
    global MoveDataFile := cfgDir "\MoveDataFile.toml"
    global RMTCMDFile := cfgDir "\RMTCMDFile.toml"
    global WaitFile := cfgDir "\WaitFile.toml"
    global WaitConfirmFile := cfgDir "\WaitConfirmFile.toml"
    global DeltaMoveFile := cfgDir "\DeltaMoveFile.toml"
    global TimeDataFile := cfgDir "\TimeDataFile.toml"
    global CountDownFile := cfgDir "\CountDownFile.toml"
}

; ---------- §23 网络触发：端口工具（P2-1：保存校验与启动钳制共用）----------
; 放在本文件（主进程与 Worker 共同 include）；不能放 NetworkHttpUtil.ahk（仅主进程 include），
; 否则 Worker 加载 LoadMainSetting 时函数名无法解析（AHK #Warn）。

; 端口合法性：必须是 1-65535 的整数（99999 这类值经 htons 截断会静默监听错端口）。
; 用 IsInteger 值检查而非 `is Integer` 类型检查：CfgRead 返回字符串，"16890" 也须视为合法。
NetworkIsValidPort(v) {
    if (!IsInteger(v))
        return false
    return (v >= 1 && v <= 65535)
}

; 归一化端口：非法/越界一律回退默认 16888（启动/调和路径防御，避免 Integer() 抛异常）
NetworkNormalizePort(v) {
    return NetworkIsValidPort(v) ? Integer(v) : 16888
}
