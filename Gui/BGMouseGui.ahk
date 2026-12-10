#Requires AutoHotkey v2.0

; =====================================================================
; 后台鼠标编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class BGMouseGui {
    _autoRemark := ""
    _picking := false   ; 是否正在螢幕十字拾取模式
    __new() {
        this.ParentTile := ""
        this.WindowBindingContext := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.RefreshInfoAction := () => this.RefreshInfo()
        this.Data := ""
        this.SerialStr := ""
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._batching := true
        try this.Init(cmd)
        finally {
            this._flushBatch()
        }
        this.OnRefresh()
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
        this.ToggleFunc(true)
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        if (IsObject(this.ui) && this._batch.Length > 0) {
            this.ui.BatchUpdate(this._batch)
            this._batch := []
        }
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("后台鼠标编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏（F1 定位钮与移动指令同款）===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; 与鼠标编辑器保持相同的选择链、双列坐标和可选参数布局。
        body := main.Add("Grid").Grid_Row(1).Margin("10,8,10,18")
        body.Rows("32", "36", "36", "36", "36", "Auto", "Auto", "Auto", "24", "*")
        body.Cols(CmdEditorForm.LabelWidth(), "*", CmdEditorForm.LabelWidth() + 20, "*")
        body.Add("TextBlock").Grid_Row(0).Grid_ColumnSpan(2).Name("CurPosCon")
            .Text(GetLang("当前窗口坐标:0,0")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(2).Margin("20,0,0,0").VerticalAlignment("Center")
        body.Add("TextBox").Grid_Row(0).Grid_Column(3).Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26)

        CmdEditorForm.Label(body, "鼠标对象").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center")
        mt := body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("MouseTypeCombo").Height(26).MinHeight(26)
        for m in GetLangArr(CmdEnumBGMouseNames())
            mt.Add("ComboBoxItem").Content(m)
        CmdEditorForm.Label(body, "执行操作").Grid_Row(1).Grid_Column(2).Name("OperateTipCon").Margin("20,0,0,0").VerticalAlignment("Center")
        ot := body.Add("ComboBox").Grid_Row(1).Grid_Column(3).Name("OperateTypeCombo").Height(26).MinHeight(26)
        for o in GetLangArr(CmdEnumBgOperNames())
            ot.Add("ComboBoxItem").Content(o)

        CmdEditorForm.Label(body, "目标窗口").Grid_Row(2).Grid_Column(0).VerticalAlignment("Center").ToolTip(this._BGHelpText())
        winInput := body.Add("Grid").Grid_Row(2).Grid_Column(1).Grid_ColumnSpan(3)
        winInput.Cols("*", "Auto")
        CmdEditorForm.WindowBindingCombo(winInput, "TargetTitleCon").Grid_Column(0)
        CmdEditorForm.IconButton(winInput, "BtnEdit", 0xE70F, "编辑").Grid_Column(1).Margin("8,0,0,0").VerticalAlignment("Center")

        CmdEditorForm.Label(body, "移动方式").Grid_Row(3).Grid_Column(0).VerticalAlignment("Center")
        mode := body.Add("ComboBox").Grid_Row(3).Grid_Column(1).Name("MouseMoveModeCombo").Height(26).MinHeight(26)
        for m in GetLangArr(["绝对移动", "相对移动"])
            mode.Add("ComboBoxItem").Content(m)
        CmdEditorForm.Label(body, "移动速度").Grid_Row(3).Grid_Column(2).Name("SpeedLabel").Margin("20,0,0,0").VerticalAlignment("Center")
            .ToolTip(GetLang("移动速度0~100，100为瞬移"))
        body.Add("ComboBox").Grid_Row(3).Grid_Column(3).Name("SpeedCon").Height(26).MinHeight(26).IsEditable("True")

        ; 坐标成对排列；拖拽在第二行填写终止点。
        for spec in [["PosRow", "目标点", "PosVar", 4], ["EndPosRow", "终止点", "EndPosVar", 5]] {
            row := body.Add("Grid").Grid_Row(spec[4]).Grid_ColumnSpan(4).Name(spec[1]).Height(36)
            row.Cols(CmdEditorForm.LabelWidth(), "*", CmdEditorForm.LabelWidth() + 20, "*")
            label := CmdEditorForm.Label(row, spec[2]).Grid_Column(0).VerticalAlignment("Center")
            if (spec[1] == "PosRow")
                label.Name("PosXLabel")
            row.Add("ComboBox").Grid_Column(1).Name(spec[3] "X").Height(26).MinHeight(26).IsEditable("True").ToolTip(GetLang("坐标X"))
            row.Add("ComboBox").Grid_Column(2).Grid_ColumnSpan(2).Margin("20,0,0,0").Name(spec[3] "Y").Height(26).MinHeight(26).IsEditable("True").ToolTip(GetLang("坐标Y"))
        }
        clickRow := body.Add("Grid").Grid_Row(6).Grid_ColumnSpan(4).Name("ClickTimeRow").Height(36)
        clickRow.Cols(CmdEditorForm.LabelWidth(), "*", CmdEditorForm.LabelWidth() + 20, "*")
        CmdEditorForm.Label(clickRow, "点击时间").Grid_Column(0).VerticalAlignment("Center").ToolTip(GetLang("从按下到松开的毫秒数。"))
        clickRow.Add("TextBox").Grid_Column(1).Name("ClickTimeCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26)
        scrollRow := body.Add("Grid").Grid_Row(7).Grid_ColumnSpan(4).Name("ScrollRow").Height(36)
        scrollRow.Cols(CmdEditorForm.LabelWidth(), "*", CmdEditorForm.LabelWidth() + 20, "*")
        CmdEditorForm.Label(scrollRow, "垂直滚动").Grid_Column(0).VerticalAlignment("Center")
        scrollRow.Add("TextBox").Grid_Column(1).Name("ScrollV").Style("{StaticResource RmtSingleLineTextBox}").Height(26)
        CmdEditorForm.Label(scrollRow, "水平滚动").Grid_Column(2).Margin("20,0,0,0").VerticalAlignment("Center")
        scrollRow.Add("TextBox").Grid_Column(3).Name("ScrollH").Style("{StaticResource RmtSingleLineTextBox}").Height(26)
        body.Add("TextBlock").Grid_Row(8).Grid_ColumnSpan(4).Text(GetLang("后台坐标按目标窗口客户区计算。"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        btnRow := body.Add("StackPanel").Grid_Row(9).Grid_ColumnSpan(4).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' CmdEditorForm.Width '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/后台鼠标", ObjBindMethod(this, "TriggerMacro"), "!l", "", ObjBindMethod(this, "OnF1"), ObjBindMethod(this, "OnF2"))
        try this.ui.Update("BtnCmdF1", "ToolTip", GetLang("F1：从屏幕选取坐标"))
        try this.ui.Update("BtnCmdF2", "ToolTip", GetLang("F2：选取窗口"))
        this.ui.OnEvent("MouseTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefresh"))
        this.ui.OnEvent("OperateTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefresh"))
        this.ui.OnEvent("MouseMoveModeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefresh"))
        for field in ["PosVarX", "PosVarY"]
            this.ui.OnEvent(field, "GotKeyboardFocus", (*) => this._posTarget := "PosVar")
        for field in ["EndPosVarX", "EndPosVarY"]
            this.ui.OnEvent(field, "GotKeyboardFocus", (*) => this._posTarget := "EndPosVar")
        this.ui.OnEvent("BtnEdit", "Click", ObjBindMethod(this, "OnClickEditBtn"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
        try this._EndPick()
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        this._EndPick()
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        if (!IsObject(this.ui))
            return
        this._ComboPush(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this._ComboPush(comboName, "AddItem", it)
        }
        this._ComboPush(comboName, "Text", text)
    }

    _MouseValue() {
        v := IsObject(this.ui) ? this.ui.Query("MouseTypeCombo>SelectedIndex") : ""
        return CmdEnumFromIndex(v, CmdEnumBGMouseNames())
    }
    _OperValue() {
        v := IsObject(this.ui) ? this.ui.Query("OperateTypeCombo>SelectedIndex") : ""
        return CmdEnumFromIndex(v, CmdEnumBgOperNames())
    }

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("后台鼠标")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this._posTarget := "PosVar"
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)

        this.ui.Update("TargetTitleCon", "Text", this.Data.TargetTitle != "" ? this.Data.TargetTitle : "")
        this.ui.Update("OperateTypeCombo", "SelectedIndex", String(CmdEnumIndex(this.Data.OperateType, CmdEnumBgOperNames())))
        this.ui.Update("MouseTypeCombo", "SelectedIndex", String(CmdEnumIndex(this.Data.MouseType, CmdEnumBGMouseNames())))
        this.ui.Update("ClickTimeCon", "Text", this.Data.ClickTime)
        this._SetCombo("PosVarX", GetGuiVarArr(), GetLang(this.Data.PosVarX))
        this._SetCombo("PosVarY", GetGuiVarArr(), GetLang(this.Data.PosVarY))
        this._SetCombo("EndPosVarX", GetGuiVarArr(), GetLang(this.Data.EndPosVarX))
        this._SetCombo("EndPosVarY", GetGuiVarArr(), GetLang(this.Data.EndPosVarY))
        this._SetCombo("SpeedCon", GetGuiVarArr(), this.Data.Speed)
        this.ui.Update("MouseMoveModeCombo", "SelectedIndex", CmdEnumIndex(this.Data.MouseMoveMode, ["绝对移动", "相对移动"]))
        this.ui.Update("ScrollV", "Text", this.Data.ScrollV)
        this.ui.Update("ScrollH", "Text", this.Data.ScrollH)
    }

    OnRefresh(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        isScroll := this._MouseValue() == "滚轮"
        isCursor := this._MouseValue() == "光标"
        if (isCursor && this._OperValue() != "移动")
            this.ui.Update("OperateTypeCombo", "SelectedIndex", CmdEnumIndex("移动", CmdEnumBgOperNames()))
        this.ui.Update("OperateTypeCombo", "IsEnabled", isCursor ? "False" : "True")
        action := isCursor ? "移动" : this._OperValue()
        isAB := !isScroll && action == "A到B拖拽" && !isCursor
        if (isAB)
            this.ui.Update("MouseMoveModeCombo", "SelectedIndex", 0)
        this.ui.Update("MouseMoveModeCombo", "IsEnabled", isAB ? "False" : "True")
        isRel := !isAB && this.ui.Query("MouseMoveModeCombo>SelectedIndex") == "1"
        this.ui.Update("PosXLabel", "Text", GetLang(isRel ? "偏移值" : (isAB ? "起始点" : "目标点")))
        this._Vis("EndPosRow", isAB)
        if (!isAB)
            this._posTarget := "PosVar"
        this._Vis("SpeedLabel", !isScroll && (action == "移动" || action == "拖拽" || isAB))
        this._Vis("SpeedCon", !isScroll && (action == "移动" || action == "拖拽" || isAB))
        this._Vis("OperateTipCon", !isScroll)
        this._Vis("OperateTypeCombo", !isScroll)
        this._Vis("ScrollRow", isScroll)
        isClickOrDClick := action == "点击" || action == "双击"
        showClickTime := !isScroll && isClickOrDClick
        this._Vis("ClickTimeRow", showClickTime)
    }

    _Vis(name, show) {
        if (IsObject(this.ui))
            this.ui.Update(name, "Visibility", show ? "Visible" : "Collapsed")
    }

    ToggleFunc(state) {
        if (state) {
            try SetTimer this.RefreshInfoAction, 100
            try Hotkey("!l", (*) => this.TriggerMacro(), "On")
            try Hotkey("F1", (*) => this.OnF1(), "On")
            try Hotkey("F2", (*) => this.OnF2(), "On")
        }
        else {
            try this._EndPick()
            try SetTimer this.RefreshInfoAction, 0
            try Hotkey("!l", (*) => this.TriggerMacro(), "Off")
            try Hotkey("F1", (*) => this.OnF1(), "Off")
            try Hotkey("F2", (*) => this.OnF2(), "Off")
        }
    }

    ; F1：進入螢幕十字拾取模式（點擊選取目標窗口座標）
    OnF1(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui) || this._picking)
            return
        this._picking := true
        this._pickStart := ""
        try {
            SetSystemCursor("CROSS")
            Hotkey("*LButton", ObjBindMethod(this, "_OnPickClick"), "On")
            Hotkey("*RButton", ObjBindMethod(this, "_EndPick"), "On")
            Hotkey("Escape", ObjBindMethod(this, "_EndPick"), "On")
            ToolTip(GetLang(this.ui.Query("MouseMoveModeCombo>SelectedIndex") == "1" ? "相对移动时依次选取起点和终点。" : "请点击选取坐标，右键或 Esc 取消"), , , 20)
        } catch as e {
            try RMTLogDiag("后台鼠标", "注册取点热键失败: " e.Message)
            this._EndPick()
        }
    }

    ; 拾取模式：左鍵點擊選取
    _OnPickClick(*) {
        if (!this._picking)
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos(&x, &y, &winId)
        ; 若點擊到 BGMouseGui 本身則取消
        selfHwnd := this.Hwnd()
        if (selfHwnd && winId) {
            rootOfClick := DllCall("GetAncestor", "ptr", winId, "uint", 2, "ptr")
            if (rootOfClick == selfHwnd) {
                this._EndPick()
                return
            }
        }
        isRel := this.ui.Query("MouseMoveModeCombo>SelectedIndex") == "1"
        if (isRel && !IsObject(this._pickStart)) {
            this._pickStart := [x, y]
            return
        }
        this._EndPick()
        if (!IsObject(this.ui))
            return
        ; 若窗口綁定為空，自動填入目標窗口信息
        if (this.ui.Query("TargetTitleCon") == "") {
            try {
                title := WinGetTitle("ahk_id " winId)
                className := WinGetClass("ahk_id " winId)
                try {
                    WinPID := WinGetPID("ahk_id " winId)
                    process := ProcessGetName(WinPID)
                } catch as e {
                    try RMTLogDiag("后台鼠标", "读取进程名失败: " e.Message)
                    process := ""
                }
                this.ui.Update("TargetTitleCon", "Text", title "⎖" className "⎖" process)
            }
        }
        ; 換算頂層窗口客戶區座標
        PosArr := isRel ? [x - this._pickStart[1], y - this._pickStart[2]] : ScreenPointToWindowClient(x, y, winId)
        this.ui.BatchUpdate([
            {ControlName: this._posTarget "X", PropertyName: "Text", Value: String(PosArr[1])},
            {ControlName: this._posTarget "Y", PropertyName: "Text", Value: String(PosArr[2])}
        ])
    }

    ; 結束拾取模式（取消/完成後均調用）
    _EndPick(*) {
        if (!this._picking)
            return
        this._picking := false
        try Hotkey("*LButton", "Off")
        try Hotkey("*RButton", "Off")
        try Hotkey("Escape", "Off")
        try SetSystemCursor()
        ToolTip(, , , 20)
    }

    ; F2：單純選擇窗口（抓取當前游標所在窗口信息填入窗口綁定）
    OnF2(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY, &winId
        if (!winId)
            return
        try {
            title := WinGetTitle("ahk_id " winId)
            className := WinGetClass("ahk_id " winId)
            try {
                WinPID := WinGetPID("ahk_id " winId)
                process := ProcessGetName(WinPID)
            } catch as e {
                try RMTLogDiag("后台鼠标", "读取目标进程名失败: " e.Message)
                process := ""
            }
            this.ui.Update("TargetTitleCon", "Text", title "⎖" className "⎖" process)
        }
    }

    RefreshInfo() {
        if (!IsObject(this.ui))
            return
        PosArr := GetMouseWindowClientPosition()
        try this.ui.Update("CurPosCon", "Text", Format("{}{},{}", GetLang("当前窗口坐标:"), PosArr[1], PosArr[2]))
    }

    OnClickEditBtn(state := "", ctrl := "", event := "") {
        if (MainSoftData.IsModalSubGui && this.ui != "") {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "TargetTitleCon"))
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveBGMouseData()
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        this.ToggleFunc(false)
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    CheckIfValid() {
        if (this.ui.Query("TargetTitleCon") == "") {
            RmtDialog.Info(GetLang("目标窗口不能为空"))
            return false
        }
        speed := this.ui.Query("SpeedCon")
        if (this._MouseValue() != "滚轮" && (this._MouseValue() == "光标" || this._OperValue() == "移动" || this._OperValue() == "拖拽" || this._OperValue() == "A到B拖拽")
            && IsNumber(speed) && (speed < 0 || speed > 100)) {
            RmtDialog.Info(GetLang("移动速度请输入0~100的数字"))
            return false
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!IsNumber(this.ui.Query("PosVarX")) || !IsNumber(this.ui.Query("PosVarY"))) {
            RmtDialog.Info(GetLang("坐标中存在变量，无法在编辑器模式下执行指令"))
            return
        }
        if (!this.CheckIfValid())
            return
        if (this._OperValue() == "A到B拖拽" && this._MouseValue() != "滚轮"
            && (!IsNumber(this.ui.Query("EndPosVarX")) || !IsNumber(this.ui.Query("EndPosVarY")))) {
            RmtDialog.Info(GetLang("坐标中存在变量，无法在编辑器模式下执行指令"))
            return
        }
        this.SaveBGMouseData()
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    GetCommandStr() {
        return FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, false)
    }

    SaveBGMouseData() {
        this.Data.TargetTitle := this.ui.Query("TargetTitleCon")
        this.Data.OperateType := this._OperValue()
        this.Data.MouseType := this._MouseValue()
        this.Data.PosVarX := GetLangKey(this.ui.Query("PosVarX"))
        this.Data.PosVarY := GetLangKey(this.ui.Query("PosVarY"))
        this.Data.EndPosVarX := GetLangKey(this.ui.Query("EndPosVarX"))
        this.Data.EndPosVarY := GetLangKey(this.ui.Query("EndPosVarY"))
        this.Data.MouseMoveMode := CmdEnumFromIndex(this.ui.Query("MouseMoveModeCombo>SelectedIndex"), ["绝对移动", "相对移动"])
        this.Data.Speed := GetLangKey(this.ui.Query("SpeedCon"))
        this.Data.ClickTime := this.ui.Query("ClickTimeCon")
        this.Data.ScrollV := this.ui.Query("ScrollV")
        this.Data.ScrollH := this.ui.Query("ScrollH")
        FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(this.Data)
    }

    _BGHelpText() {
        str1 := GetLang("该指令需要管理员身份运行软件")
        str2 := GetLang("该指令部分窗口可能无效")
        str3 := GetLang("tip1:可通过对浏览器界面配置检测指令的正确性")
        str4 := GetLang("tip2:若浏览器界面正常，实际窗口无效，那就是该窗口不支持后台功能")
        return Format("{}`n{}`n{}`n{}", str1, str2, str3, str4)
    }
}
