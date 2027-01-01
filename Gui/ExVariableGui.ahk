#Requires AutoHotkey v2.0
#Include ExVariableEditGui.ahk

; =====================================================================
; 变量提取编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class ExVariableGui {
    _autoRemark := ""
    static AreaFields := ["StartPosX", "StartPosY", "EndPosX", "EndPosY"]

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
        this.Data := ""
        this.SerialStr := ""
        this.AreaPreview := ScreenAreaPreview()
        this.PreviewShowing := false
        this.PreviewFollowAction := this.RefreshPreviewArea.Bind(this)
        this.SetAreaAction := this.OnSetSearchArea.Bind(this)
        this._pickAction := ""
        this._f1Hotkeys := []
        this.MyEditGui := ExVariableEditGui()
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
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _AddLabel(parent, text, margin := "0,0,0,0") {
        return CmdEditorForm.Label(parent, text).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").Margin(margin)
    }

    _StyleBox(el, width := "") {
        el.Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).MaxHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Padding("4,0")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        if (width != "")
            el.Width(width)
        return el
    }

    _StyleCombo(el, width := "") {
        el.Height(26).MinHeight(26).VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        if (width != "")
            el.Width(width)
        return el
    }

    _AddOutputSlot(parent, i, row, col) {
        g := parent.Add("Grid").Name("OutputRow" i).Grid_Row(row).Grid_Column(col).Margin("0,4")
            .Visibility(i == 1 ? "Visible" : "Collapsed")
        g.Cols(CmdEditorForm.LabelWidth(), "*")
        this._AddLabel(g, GetLang("变量") i)
        this._StyleCombo(g.Add("ComboBox").Name("Var" i).Grid_Column(1).IsEditable("True"))
    }

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else if (IsObject(this.ui))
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
        title := this.ParentTile GetLang("变量提取编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏：结果区用 * 铺满；外层 BodyScroll 拉高只会留白 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("14,8,14,10")
        body.Rows("Auto", "*", "48")

        paramCard := body.Add("Border").Grid_Row(0).CornerRadius("8").Padding("12,10,12,8").Margin("0,0,0,8")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        param := paramCard.Add("Grid")
        labelWidth := CmdEditorForm.LabelWidth()
        param.Rows("36", "Auto", "Auto", "Auto")
        param.Cols(labelWidth, "*", "12", labelWidth, "*", "12", labelWidth, "*")

        header := param.Add("Grid").Grid_ColumnSpan(8)
        header.Cols(labelWidth, "*", "16", labelWidth, "*")
        this._AddLabel(header, GetLang("提取来源"))
        et := this._StyleCombo(header.Add("ComboBox").Name("ExtractTypeCombo").Grid_Column(1))
        et.Add("ComboBoxItem").Content(GetLang("屏幕")).Tag("1")
        et.Add("ComboBoxItem").Content(GetLang("剪切板")).Tag("2")
        et.Add("ComboBoxItem").Content(GetLang("窗口")).Tag("3")
        this._AddLabel(header, GetLang("备注")).Grid_Column(3)
        this._StyleBox(header.Add("TextBox").Name("RemarkCon").Grid_Column(4))

        winRow := param.Add("Grid").Name("WinInfoRow").Grid_Row(1).Grid_ColumnSpan(8).Height(36).MinHeight(36).Visibility("Collapsed")
        winRow.Cols(labelWidth, "*", "8", "28")
        this._AddLabel(winRow, GetLang("目标窗口")).Grid_Column(0)
        this._StyleCombo(CmdEditorForm.WindowBindingCombo(winRow, "WinInfoCon").Grid_Column(1))
        CmdEditorForm.IconButton(winRow, "BtnWinEdit", 0xE70F, "编辑").Grid_Column(3)

        ; 与下方坐标区使用相同列宽，编辑按钮贴齐 X 输入框右沿。
        areaCols := [labelWidth, "0", "*", "8", "*"]
        extRow := param.Add("Grid").Grid_Row(2).Grid_ColumnSpan(5).MinHeight(36)
        extRow.Cols(areaCols*)
        this._AddLabel(extRow, GetLang("提取文本")).ToolTip(GetLang("源文本留空则全部写入第一个变量；只需包含要提取的片段即可。")).Grid_Column(0)
        extRow.Add("TextBox").Name("ExtractStrCon").IsReadOnly("True").Grid_Column(2).Margin("0,5,36,5")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Style("{StaticResource RmtMultiLineTextBox}").MinHeight(26).MaxHeight(90).Padding("4,1")
            .VerticalContentAlignment("Center").TextWrapping("Wrap").ScrollViewer_VerticalScrollBarVisibility("Auto")
        CmdEditorForm.IconButton(extRow, "BtnExtractEdit", 0xE70F, "编辑").Grid_Column(2).HorizontalAlignment("Right")

        param.Add("CheckBox").Grid_Row(2).Name("AllowLineBreaks").Grid_Column(6).Grid_ColumnSpan(2).HorizontalAlignment("Left")
            .Content(GetLang("支持换行")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")

        area := param.Add("Grid").Name("AreaRow").Grid_Row(3).Grid_ColumnSpan(5)
        area.Rows("36", "36")
        area.Cols(areaCols*)
        areaBtn := area.Add("Button").Name("BtnPreviewArea").Grid_RowSpan(2).Cursor("Hand").Focusable("False")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
            .Tag("0").ToolTip(GetLang("搜索范围"))
            .HorizontalContentAlignment("Left").VerticalContentAlignment("Stretch")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        areaBtn.InjectResources(ScreenAreaPreview.ButtonStyle(true))
        areaBtn.Width("Auto").Margin("-7,0,4,0").SnapsToDevicePixels("True").UseLayoutRounding("True")
        areaLabels := areaBtn.Add("Grid").HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        areaLabels.Rows("*", "*")
        this._AddLabel(areaLabels, GetLang("起始坐标")).Grid_Row(0).IsHitTestVisible("False")
        this._AddLabel(areaLabels, GetLang("终止坐标")).Grid_Row(1).IsHitTestVisible("False")
        for i, name in ExVariableGui.AreaFields {
            this._StyleCombo(area.Add("ComboBox").Name(name).Grid_Row((i - 1) // 2)
                .Grid_Column(Mod(i - 1, 2) ? 4 : 2).IsEditable("True").SetProp("Panel.ZIndex", "2"))
        }

        settings := param.Add("Grid").Name("RetryRow").Grid_Row(3).Grid_Column(6).Grid_ColumnSpan(2)
        settings.Rows("36", "36")
        settings.Cols(labelWidth, "*")
        this._AddLabel(settings, GetLang("提取次数")).Grid_Row(0).Grid_Column(0)
        this._StyleCombo(settings.Add("ComboBox").Name("SearchCountCombo").Grid_Row(0).Grid_Column(1).IsEditable("True"))
        this._AddLabel(settings, GetLang("每次间隔")).ToolTip(GetLang("两次操作之间等待的毫秒数。")).Grid_Row(1).Grid_Column(0)
        this._StyleBox(settings.Add("TextBox").Name("SearchIntervalCon").Grid_Row(1).Grid_Column(1))
            .TextAlignment("Center")

        resCard := body.Add("Border").Grid_Row(1).Name("ResultGroup").CornerRadius("8").Padding("12,8")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        varGrid := resCard.Add("Grid").VerticalAlignment("Center")
        varGrid.Cols("*", "16", "*")
        varGrid.Rows("Auto", "Auto", "Auto")
        loop 6
            this._AddOutputSlot(varGrid, A_Index, (A_Index - 1) // 2, Mod(A_Index - 1, 2) * 2)

        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 680, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10012, "#指令手册/变量提取", XamlWin.BindCurrent(this, "TriggerMacro"), "!l", "", XamlWin.BindCurrent(this, "OnF1"))
        this.ui.OnEvent("ExtractTypeCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnExtractSourceChange"))
        this.ui.OnEvent("BtnWinEdit", "Click", XamlWin.BindCurrent(this, "OnClickWinEditBtn"))
        this.ui.OnEvent("BtnExtractEdit", "Click", XamlWin.BindCurrent(this, "OnClickExtractBtn"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("BtnPreviewArea", "Click", XamlWin.BindCurrent(this, "OnClickPreviewArea"))
        refresh := XamlWin.BindCurrent(this, "RefreshPreviewArea")
        this.ui.OnEvent("WinInfoCon", "TextChanged", refresh)
        this.ui.OnEvent("WinInfoCon", "SelectionChanged", refresh)
        for name in ExVariableGui.AreaFields
            this.ui.OnEvent(name, "LostFocus", refresh)
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        if (this.ui != ui)
            return
        this.ToggleFunc(true)
        ui.RunEditorRefresh(XamlWin.BindCurrent(this, "OnExtractSourceChange"))
    }

    OnWindowClosing(state, ctrl, event) {
        this.ToggleFunc(false)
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
        this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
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

    _SelectedExtractSource() {
        v := IsObject(this.ui) ? this.ui.Query("ExtractTypeCombo>SelectedIndex") : ""
        return CmdEnumFromIndex(v, CmdEnumExtractNames())
    }

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("变量提取")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)

        this._EnsureOutputSlots()
        this._FillOutputVariables()
        this.ui.Update("AllowLineBreaks", "IsChecked", this.Data.AllowLineBreaks ? "True" : "False")
        this._SetTemplate(this.Data.ExtractStr)
        this.ui.Update("ExtractTypeCombo", "SelectedIndex", String(CmdEnumIndex(this.Data.ExtractType, CmdEnumExtractNames())))
        this.ui.Update("WinInfoCon", "Text", this.Data.WinInfo)

        this._ComboPush("StartPosX", "Text", GetLang(this.Data.StartPosX))
        this._ComboPush("StartPosY", "Text", GetLang(this.Data.StartPosY))
        this._ComboPush("EndPosX", "Text", GetLang(this.Data.EndPosX))
        this._ComboPush("EndPosY", "Text", GetLang(this.Data.EndPosY))
        this._SetCombo("SearchCountCombo", [GetLang("无限")], this.Data.SearchCount == -1 ? GetLang("无限") : this.Data.SearchCount)
        this.ui.Update("SearchIntervalCon", "Text", this.Data.SearchInterval)
    }

    ; 配置保留六个输出位置，界面按模板显示启用项
    _EnsureOutputSlots() {
        if (!IsObject(this.Data)) {
            this.Data := ExVariableData()
            this.Data.SerialStr := this.SerialStr
        }
        if (this.Data.ToggleArr.Length == 0) {
            this.Data.ToggleArr := [1, 0, 0, 0, 0, 0]
        }
        while (this.Data.ToggleArr.Length < 6)
            this.Data.ToggleArr.Push(false)
        while (this.Data.VariableArr.Length < 6)
            this.Data.VariableArr.Push(ExVariableData.DefaultName(this.Data.VariableArr.Length + 1))
        while (this.Data.ToggleArr.Length > 6)
            this.Data.ToggleArr.RemoveAt(this.Data.ToggleArr.Length)
        while (this.Data.VariableArr.Length > 6)
            this.Data.VariableArr.RemoveAt(this.Data.VariableArr.Length)
    }

    _FillOutputVariables() {
        if (!IsObject(this.ui))
            return
        this._EnsureOutputSlots()
        vars := GetGuiVarArr()
        loop 6 {
            i := A_Index
            this._SetCombo("Var" i, vars, this.Data.VariableArr[i])
        }
    }

    _SetTemplate(pattern) {
        this._template := pattern
        this.ui.Update("ExtractStrCon", "Text", pattern)
        this._RefreshOutputVisibility(pattern)
    }

    _OutputFlags(pattern) {
        ; 旧模板可能只保存部分捕获组。未改动模板时保留其原有对应关系。
        if (pattern == this.Data.ExtractStr && GetLastEnabledExtractRow(this.Data.ToggleArr))
            return this.Data.ToggleArr.Clone()
        return ExVariableData.Outputs(pattern)
    }

    _RefreshOutputVisibility(pattern) {
        batch := []
        for i, enabled in this._OutputFlags(pattern)
            batch.Push({ControlName: "OutputRow" i, PropertyName: "Visibility", Value: enabled ? "Visible" : "Collapsed"})
        this.ui.BatchUpdate(batch)
    }

    ToggleFunc(state) {
        if (state) {
            Hotkey("!l", (*) => this.TriggerMacro(), "On")
        }
        else {
            try Hotkey("!l", "Off")
            WinHotkey.UnregisterAll(this._f1Hotkeys)
            this._f1Hotkeys := []
            this._CancelPick()
            this.PreviewShowing := false
            SetTimer(this.PreviewFollowAction, 0)
            this.AreaPreview.Hide()
        }
    }

    OnExtractSourceChange(state := "", ctrl := "", event := "") {
        ui := this.ui
        if (!IsObject(ui))
            return
        try values := ui.Query("ExtractTypeCombo>SelectedIndex", ExVariableGui.AreaFields*)
        catch as err {
            if (this.ui != ui)
                return
            throw
        }
        if (this.ui != ui)
            return
        type := CmdEnumFromIndex(values.Get("ExtractTypeCombo>SelectedIndex", ""), CmdEnumExtractNames())
        isWin := type == "窗口"
        for name in ExVariableGui.AreaFields {
            items := VariableInputItems(GuiCoordinateCategory(name, !isWin))
            if (this.ui != ui)
                return
            this._SetCombo(name, items, values.Get(name, ""))
        }
        ui.Update("WinInfoRow", "Visibility", isWin ? "Visible" : "Collapsed")
        hasArea := type != "剪切板"
        for row in ["AreaRow", "RetryRow"]
            ui.Update(row, "Visibility", hasArea ? "Visible" : "Collapsed")
        ui.BatchUpdate(CmdEditorF1Updates(hasArea ? "area" : ""))
        if (this.ui != ui)
            return
        if (hasArea && this.Hwnd() && !this._f1Hotkeys.Length)
            this._f1Hotkeys := WinHotkey.Register(["F1"], this.OnF1.Bind(this), this.Hwnd(), true)
        else if (!hasArea) {
            WinHotkey.UnregisterAll(this._f1Hotkeys)
            this._f1Hotkeys := []
            this._CancelPick()
            this.PreviewShowing := false
        }
        this._SyncPreviewArea(type)
    }

    OnClickWinEditBtn(state := "", ctrl := "", event := "") {
        MyFrontInfoGui.HideAction := XamlWin.BindCurrent(this, "RefreshPreviewArea")
        if (MainSoftData.IsModalSubGui && this.ui != "") {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        ; 传值桥接（原生 FrontInfoGui 读写 .Value），不传字符串
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "WinInfoCon"))
    }

    OnClickExtractBtn(state := "", ctrl := "", event := "") {
        this.MyEditGui.SureAction := XamlWin.BindCurrent(this, "OnSureExtractAction")
        if (MainSoftData.IsModalSubGui && this.ui != "") {
            this.MyEditGui.OwnerHwnd := this.Hwnd()
        }
        else {
            this.MyEditGui.OwnerHwnd := ""
        }
        this.MyEditGui.ShowGui(this._template)
    }

    OnSureExtractAction(ExtractStr, VariNum) {
        this._SetTemplate(ExtractStr)
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveExVariableData()
        this.ToggleFunc(false)
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        action(CommandStr)
        this._CloseWindow()
    }

    OnF1(*) {
        if (!IsObject(this.ui) || this._pickAction != "" || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        ui := this.ui
        type := this._SelectedExtractSource()
        if (type == "剪切板")
            return

        isWin := type == "窗口"
        binding := isWin ? ui.Query("WinInfoCon") : ""
        autoBind := isWin && IsDefaultEditorWindow(binding)
        info := isWin && !autoBind ? this._ResolveWindowBinding(binding) : ""
        followsMouse := isWin && IsMouseWindowBinding(info)
        resolveNow := isWin && !autoBind && !followsMouse
        hwnd := resolveNow ? this._FindTargetWindow(info) : 0
        if (resolveNow && !hwnd) {
            RmtDialog.Info(GetLang("未找到目标窗口。"), "", this.Hwnd())
            return
        }

        if (this.ui != ui || this._pickAction != "" || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        coords := []
        action := (x1, y1, x2, y2) => coords.Push(x1, y1, x2, y2)
        this._pickAction := action
        try {
            this.AreaPreview.Hide()
            TogSelectArea(true, action)
        } finally {
            if (this._pickAction == action)
                this._pickAction := ""
        }
        if (this.ui != ui)
            return
        if (this._SelectedExtractSource() != type || !coords.Length || coords[1] == coords[3] || coords[2] == coords[4]) {
            this.RefreshPreviewArea()
            return
        }
        if (isWin) {
            if (ui.Query("WinInfoCon") != binding)
                return
            if (autoBind) {
                hwnd := SelectAreaState.startHwnd
                info := EditorPickedWindowInfo(hwnd)
            } else if (followsMouse)
                hwnd := this._FindTargetWindow(info)
            if ((autoBind && info == "") || !this._TryGetClientOrigin(hwnd, &clientX, &clientY)) {
                this.RefreshPreviewArea()
                RmtDialog.Info(GetLang("未找到目标窗口。"), "", this.Hwnd())
                return
            }
            if (autoBind)
                ui.Update("WinInfoCon", "Text", info)
            coords := [coords[1] - clientX, coords[2] - clientY, coords[3] - clientX, coords[4] - clientY]
        }
        this.OnSetSearchArea(coords*)
    }

    _CancelPick() {
        if (this._pickAction != "" && MainSoftData.SelectAreaAction == this._pickAction)
            TogSelectArea(false)
    }

    OnSetSearchArea(x1, y1, x2, y2) {
        if (!IsObject(this.ui))
            return
        values := [x1, y1, x2, y2]
        updates := []
        for i, name in ExVariableGui.AreaFields
            updates.Push({ControlName: name, PropertyName: "Text", Value: String(values[i])})
        this.ui.BatchUpdate(updates)
        this.RefreshPreviewArea()
    }

    _ResolveWindowBinding(info) => ResolveEditorBindWindow(this.WindowBindingContext, Trim(info))

    _FindTargetWindow(info) {
        try return this.AreaPreview.FindTargetWindow(info, false)
        return 0
    }

    _TryGetClientOrigin(hwnd, &x, &y) {
        root := DllCall("GetAncestor", "ptr", hwnd, "uint", 2, "ptr")
        if (!root)
            return false
        try {
            if (WinGetMinMax(root) == -1)
                return false
            WinGetClientPos(&x, &y, , , root)
            return true
        }
        return false
    }

    OnClickPreviewArea(*) {
        type := this._SelectedExtractSource()
        if (type == "剪切板")
            return
        this.PreviewShowing := !this.PreviewShowing
        this._SyncPreviewArea(type)
    }

    _SyncPreviewArea(type) {
        if (!IsObject(this.ui))
            return
        this.ui.Update("BtnPreviewArea", "Tag", this.PreviewShowing ? "1" : "0")
        SetTimer(this.PreviewFollowAction, this.PreviewShowing && type == "窗口" ? 100 : 0)
        this.RefreshPreviewArea()
    }

    RefreshPreviewArea(*) {
        if (!IsObject(this.ui) || !this.PreviewShowing || this._pickAction != "") {
            this.AreaPreview.Hide()
            return
        }
        if (this.AreaPreview.IsDragging())
            return

        ui := this.ui
        state := ui.Query("ExtractTypeCombo>SelectedIndex", "WinInfoCon", ExVariableGui.AreaFields*)
        if (this.ui != ui || !this.PreviewShowing || this._pickAction != "" || this.AreaPreview.IsDragging())
            return
        type := CmdEnumFromIndex(state.Get("ExtractTypeCombo>SelectedIndex", ""), CmdEnumExtractNames())
        coords := []
        for name in ExVariableGui.AreaFields {
            value := state.Get(name, "")
            if (!IsNumber(value)) {
                this.AreaPreview.Hide()
                return
            }
            coords.Push(Number(value))
        }
        width := Abs(coords[3] - coords[1]), height := Abs(coords[4] - coords[2])
        if (type == "剪切板" || !width || !height) {
            this.AreaPreview.Hide()
            return
        }

        targetHwnd := 0
        x := Min(coords[1], coords[3]), y := Min(coords[2], coords[4])
        if (type == "窗口") {
            targetHwnd := this._FindTargetWindow(this._ResolveWindowBinding(state.Get("WinInfoCon", "")))
            if (!this._TryGetClientOrigin(targetHwnd, &clientX, &clientY)) {
                this.AreaPreview.Hide()
                return
            }
            x += clientX, y += clientY
        }
        this.AreaPreview.Show(x, y, width, height, this.SetAreaAction, targetHwnd, type)
    }

    CheckIfValid() {
        if (this._SelectedExtractSource() == "窗口" && this.ui.Query("WinInfoCon") == "") {
            RmtDialog.Info(GetLang("目标窗口不能为空"))
            return false
        }

        pattern := this._template
        if (pattern != "" && !RegExMatch(pattern, "&[xc]")) {
            RmtDialog.Info(GetLang("提取文本：不包含&x 或 &c 无法提取内容到变量中"))
            return false
        }
        if (ExVariableData.OutputCount(pattern) > 6) {
            RmtDialog.Info(GetLang("最多添加 6 项提取内容"))
            return false
        }
        for i, enabled in this._OutputFlags(pattern) {
            if (enabled && !CheckVarNameIfValid(this.ui.Query("Var" i)))
                return false
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!this.CheckIfValid())
            return
        this.SaveExVariableData()
        CommandStr := this.GetCommandStr()
        tableItem := MySoftData.SpecialTableItem
        if (tableItem.Items.Length == 0) {
            item := MacroItem()
            item.ID := AllocateCommandSerial("Item")
            tableItem.Items.Push(item)
            tableItem.RebuildIndex()
        }
        item := tableItem.Items[1]
        item.Killed := false
        item.Pause := false
        item.ActionCount := 0
        this.TestExVariable(this.Data)
    }

    TestExVariable(Data) {
        tableItem := MySoftData.SpecialTableItem
        extractType := CmdEnumZh(Data.ExtractType, CmdEnumExtractNames())
        TextObjs := []
        if (extractType == "剪切板") {
            if (!IsClipboardText())
                return
            TextObjs.Push({Text: A_Clipboard})
        } else {
            if (!TryGetTabVarValue(&X1, tableItem, 1, Data.StartPosX)
                || !TryGetTabVarValue(&Y1, tableItem, 1, Data.StartPosY)
                || !TryGetTabVarValue(&X2, tableItem, 1, Data.EndPosX)
                || !TryGetTabVarValue(&Y2, tableItem, 1, Data.EndPosY)
                || !IsNumber(X1) || !IsNumber(Y1) || !IsNumber(X2) || !IsNumber(Y2)
                || X2 <= X1 || Y2 <= Y1) {
                RmtDialog.Info(GetLang("请先设置有效的提取范围"))
                return
            }
            try {
                if (extractType == "屏幕") {
                    ToolOcrLayout.AppendExtract(TextObjs, GetScreenTextObjArr(X1, Y1, X2, Y2, 1))
                } else if (extractType == "窗口") {
                    for hwnd in GetHwndList(this._ResolveWindowBinding(Data.WinInfo)) {
                        ToolOcrLayout.AppendExtract(TextObjs, GetWinTextObjArr(hwnd, X1, Y1, X2, Y2, 1))
                    }
                }
            } catch as err {
                RmtDialog.Info(GetLang("变量提取失败") "`n" err.Message)
                return
            }
        }

        NameArr := [], ValueArr := []
        values := ExtractTextValues(TextObjs, this.GetReplaceVarText(Data.ExtractStr), Data)
        if (IsObject(values)) {
            for i, enabled in Data.ToggleArr {
                if (enabled) {
                    NameArr.Push(Data.VariableArr[i])
                    ValueArr.Push(values[i])
                }
            }
        }

        if (NameArr.Length == 0) {
            RmtDialog.Info(GetLang("变量提取失败"))
        }
        else {
            tipStr := GetLang("已提取以下变量") "`n"
            loop NameArr.Length {
                tipStr .= NameArr[A_Index] " = " ValueArr[A_Index] "`n"
            }
            RmtDialog.Info(tipStr)
        }
    }

    GetCommandStr() {
        return FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, false)
    }

    SaveExVariableData() {
        pattern := this._template
        this.Data.ToggleArr := this._OutputFlags(pattern)
        this.Data.ExtractStr := pattern
        this.Data.AllowLineBreaks := this.ui.Query("AllowLineBreaks") == "True"
        this.Data.ExtractType := this._SelectedExtractSource()
        this.Data.WinInfo := this.ui.Query("WinInfoCon")
        this.Data.StartPosX := VariableInputText(this.ui.Query("StartPosX"))
        this.Data.StartPosY := VariableInputText(this.ui.Query("StartPosY"))
        this.Data.EndPosX := VariableInputText(this.ui.Query("EndPosX"))
        this.Data.EndPosY := VariableInputText(this.ui.Query("EndPosY"))
        this.Data.SearchCount := this.ui.Query("SearchCountCombo") == GetLang("无限") ? -1 : this.ui.Query("SearchCountCombo")
        this.Data.SearchInterval := this.ui.Query("SearchIntervalCon")
        loop this.Data.ToggleArr.Length {
            i := A_Index
            this.Data.VariableArr[i] := GetVarName(this.ui.Query("Var" i))
        }

        loop this.Data.ToggleArr.Length {
            if (this.Data.ToggleArr[A_Index])
                MySoftData.GlobalVariMap[this.Data.VariableArr[A_Index]] := true
        }
        FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(this.Data)
    }

    GetReplaceVarText(text) {
        matches := []
        pos := 1
        while (pos := RegExMatch(text, "\{(.*?)\}", &match, pos)) {
            matches.Push(match[1])
            pos += match.Len
        }
        Content := text
        for index, value in matches {
            hasValue := this.TryGetVariableValue(&variValue, value, false)
            if (hasValue)
                Content := StrReplace(Content, "{" value "}", variValue)
        }
        return Content
    }

    TryGetVariableValue(&Value, variableName, variTip := true) {
        key := GetBuiltinVarName(variableName)
        if (key == "运行时窗口坐标X" || key == "运行时窗口坐标Y" || key == "运行时坐标X" || key == "运行时坐标Y")
            return TryGetVarValue(&Value, key, variTip)
        if (IsNumber(variableName)) {
            Value := variableName
            return true
        }
        GlobalVariableMap := MySoftData.VariableMap
        if (GlobalVariableMap.Has(variableName)) {
            Value := GlobalVariableMap[variableName]
            return true
        }
        if (variTip)
            ShowNoVariableTip(variableName)
        return false
    }
}
