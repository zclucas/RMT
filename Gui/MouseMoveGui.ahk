#Requires AutoHotkey v2.0

; =====================================================================
; 移动编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class MouseMoveGui {
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._lastMousePos := ""
        this.PosAction := () => this.RefreshMousePos()
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)
        ShowMousePreviewButton(this.ui)
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("移动编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := chrome.Body.Add("Grid").Margin("16,8,16,13")
        body.Rows("26", "36", "Auto", "34", "Auto")
        body.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
        speedTip := GetLang("移动速度0~100，100为瞬移")

        ; 行0：鼠标位置
        body.Add("TextBlock").Grid_Row(0).Grid_ColumnSpan(4).Name("MousePosCon").Text(GetLang("当前鼠标位置:0,0")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())

        ; 行1：坐标标签与 X、Y 输入框共占左半行。
        CmdEditorForm.Label(body, "坐标位置").Grid_Row(1).Grid_Column(0).Name("PosLabel").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        posRow := body.Add("Grid").Grid_Row(1).Grid_Column(1)
        posRow.Cols("*", "2", "*")
        posRow.Add("TextBox").Grid_Column(0).Name("PosXCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).ToolTip(GetLang("坐标X"))
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Tag("Int|NoIME|MaxLen:6")
        posRow.Add("TextBox").Grid_Column(2).Name("PosYCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).Margin("0").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).ToolTip(GetLang("坐标Y"))
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Tag("Int|NoIME|MaxLen:6")

        ; 行1右侧：移动速度。
        spdHost := body.Add("Border").Grid_Row(1).Grid_Column(2).Margin("16,0,0,0").Background("Transparent").VerticalAlignment("Center").ToolTip(speedTip)
        CmdEditorForm.Label(spdHost, "移动速度").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(1).Grid_Column(3).Name("SpeedCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Padding("4,0").Text("90")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
        ; 行2：并排单选卡片，Tag 保持预览所读的移动方式值。
        modeSection := body.Add("StackPanel").Grid_Row(2).Grid_ColumnSpan(4).Margin("0,8,0,4")
        CmdEditorForm.Label(modeSection, "移动方式").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}")
        mm := modeSection.Add("ListBox").Name("MouseMoveModeCombo").Margin("0,6,0,0")
            .Background("Transparent").BorderThickness(0).Padding(0).SelectionMode("Single")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled").ScrollViewer_VerticalScrollBarVisibility("Disabled")
        mm.Add("ListBox.ItemsPanel").Add("ItemsPanelTemplate").Add("UniformGrid").Apply({Rows: 1, Columns: 2})
        mm.InjectResources(this._MoveModeCardStyle())
        for index, mode in ["绝对移动", "相对移动"] {
            card := mm.Add("ListBoxItem").Tag(mode).Style("{StaticResource MoveModeCard}")
                .Margin(index == 1 ? "0,0,4,0" : "4,0,0,0")
            content := card.Add("StackPanel")
            content.Add("TextBlock").Name("MoveModeTitle" index).Text(GetLang(mode)).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
            content.Add("TextBlock").Name("MoveModeDescription" index).Text(GetLang(index == 1 ? "按屏幕坐标移动到指定位置。" : "以当前鼠标位置为起点移动偏移量。"))
                .FontSize("{DynamicResource MoveModeDescriptionFontSize}").TextWrapping("Wrap").Margin("0,5,0,0").Foreground("{DynamicResource TextSub}")
            content.Add("TextBlock").Name("MoveModeCoordinateHelp" index).Text(GetLang(index == 1 ? "坐标位置填写目标点的屏幕 X、Y 坐标。" : "偏移值：X 正右负左，Y 正下负上。"))
                .FontSize("{DynamicResource MoveModeDescriptionFontSize}").TextWrapping("Wrap").Margin("0,3,0,0").Foreground("{DynamicResource TextSub}")
        }

        ; 行3：当前指令
        body.Add("TextBlock").Grid_Row(3).Grid_ColumnSpan(4).Name("CommandStrCon").Text(GetLang("当前指令：移动")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())

        ; 行4：确定
        btnRow := body.Add("StackPanel").Grid_Row(4).Grid_ColumnSpan(4).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10029, "#指令手册/移动", ObjBindMethod(this, "TriggerMacro"), "!l", ObjBindMethod(this, "OnClickTargeterBtn"), ObjBindMethod(this, "SureCoord"))
        this.ui.OnEvent("PosXCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("PosYCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("SpeedCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("MouseMoveModeCombo", "SelectionChanged", ObjBindMethod(this, "OnChangeEditValue"))
        BindMouseMovePreview(this.ui, "move")
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    _MoveModeCardStyle() {
        ; 数值 FontSize 会被主题下限抬高；资源表达式保留小字号，并在此仅应用一次界面缩放。
        descriptionSize := XAMLHost.FormatFontSize(XAMLHost.ScaleFontSizeRelative(Max(7, CmdEditorForm.FontSize() - 5)) * XAMLHost.GetUiScale())
        return '<sys:Double x:Key="MoveModeDescriptionFontSize">' descriptionSize '</sys:Double>'
            . '<Style x:Key="MoveModeCard" TargetType="ListBoxItem">'
            . '<Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">'
            . '<Border x:Name="Card" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="8" Background="{DynamicResource InputBg}" Padding="12,10">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<Border x:Name="Tint" Grid.ColumnSpan="2" Background="{DynamicResource Accent}" Opacity="0" Margin="-12,-10" CornerRadius="8"/>'
            . '<Grid Width="12" Height="12" VerticalAlignment="Top" Margin="0,4,0,0">'
            . '<Ellipse x:Name="Ring" Stroke="{DynamicResource TextSub}" StrokeThickness="1.5"/>'
            . '<Ellipse x:Name="Dot" Width="6" Height="6" Fill="{DynamicResource Accent}" Visibility="Collapsed"/></Grid>'
            . '<ContentPresenter Grid.Column="1" HorizontalAlignment="Stretch"/></Grid></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Card" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="Card" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsSelected" Value="True">'
            . '<Setter TargetName="Card" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="Dot" Property="Visibility" Value="Visible"/>'
            . '<Setter TargetName="Tint" Property="Opacity" Value="0.10"/>'
            . '</Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
    }

    OnWindowClosing(state, ctrl, event) {
        MouseMovePreview.Clear(this.ui)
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
        MouseMovePreview.Clear(this.ui)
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

    _MoveMode() {
        v := IsObject(this.ui) ? this.ui.Query("MouseMoveModeCombo>SelectedIndex") : ""
        return CmdEnumFromIndex(v, ["绝对移动", "相对移动"], "绝对移动")
    }

    Init(cmd) {
        ; 内联 移动_X_Y_速度_方式；编号 移动<serial> 仍可读旧配置
        cmd := RMTParseErrHandle(cmd).cmd
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        SplitSerialTextAndNumbers(cmdArr.Length >= 1 ? cmdArr[1] : "", &textOnly, &numbersOnly)
        if (numbersOnly != "") {
            this.Data := GetMacroCMDData(cmdArr[1])
            PosX := this.Data.PosX
            PosY := this.Data.PosY
            Speed := this.Data.Speed
            MoveMode := this.Data.MoveMode
        } else {
            this.Data := MoveDataConfig()
            PosX := cmdArr.Length >= 2 ? cmdArr[2] : 0
            PosY := cmdArr.Length >= 3 ? cmdArr[3] : 0
            Speed := cmdArr.Length >= 4 ? cmdArr[4] : 90
            MoveMode := cmdArr.Length >= 5 ? cmdArr[5] : "绝对移动"
        }

        this.ui.Update("PosXCon", "Text", PosX)
        this.ui.Update("PosYCon", "Text", PosY)
        this.ui.Update("SpeedCon", "Text", Speed)
        this.ui.Update("MouseMoveModeCombo", "SelectedIndex", String(CmdEnumIndex(MoveMode, ["绝对移动", "相对移动"], 0)))
        this.OnMoveModeChange()
        this.UpdateCommandStr()
    }

    CheckIfValid() {
        if (!IsNumber(this.ui.Query("PosXCon"))) {
            RmtDialog.Info(GetLang("坐标X请输入数字"))
            return false
        }
        if (!IsNumber(this.ui.Query("PosYCon"))) {
            RmtDialog.Info(GetLang("坐标Y请输入数字"))
            return false
        }
        if (!IsInteger(this.ui.Query("SpeedCon"))) {
            RmtDialog.Info(GetLang("移动速度请输入整数"))
            return false
        }
        return true
    }

    UpdateCommandStr() {
        ui := this.ui
        if (!IsObject(ui))
            return
        values := ui.Query("MouseMoveModeCombo>SelectedIndex", "PosXCon", "PosYCon", "SpeedCon")
        if (this.ui != ui)
            return
        MoveMode := CmdEnumFromIndex(values.Get("MouseMoveModeCombo>SelectedIndex", ""), ["绝对移动", "相对移动"], "绝对移动")
        ui.Update("PosLabel", "Text", GetLang(MoveMode == "相对移动" ? "偏移值" : "坐标位置"))
        ui.Update("CommandStrCon", "Text", FormatMoveInlineCmd(
            values.Get("PosXCon", ""), values.Get("PosYCon", ""),
            values.Get("SpeedCon", ""), MoveMode, GetLang("移动")))
    }

    ToggleFunc(state) {
        if (state) {
            this._lastMousePos := ""
            try SetTimer this.PosAction, 100
            try Hotkey("!l", (*) => this.TriggerMacro(), "On")
            try Hotkey("F1", (*) => this.SureCoord(), "On")
        }
        else {
            try SetTimer this.PosAction, 0
            try Hotkey("!l", (*) => this.TriggerMacro(), "Off")
            try Hotkey("F1", (*) => this.SureCoord(), "Off")
        }
    }

    RefreshMousePos() {
        ui := this.ui
        if (!IsObject(ui))
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY
        pos := GetLang("当前鼠标位置:") mouseX "," mouseY
        if (pos != this._lastMousePos && this.ui == ui) {
            ui.Update("MousePosCon", "Text", pos)
            if (this.ui == ui)
                this._lastMousePos := pos
        }
    }

    OnChangeEditValue(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        this.OnMoveModeChange()
        this.UpdateCommandStr()
    }

    OnMoveModeChange() {
        if (!IsObject(this.ui))
            return
        MoveMode := this._MoveMode()
        if (MoveMode == "游戏视角") {
            this.ui.Update("SpeedCon", "Text", "100")
            this.ui.Update("SpeedCon", "IsEnabled", "False")
        }
        else {
            this.ui.Update("SpeedCon", "IsEnabled", "True")
        }
    }

    OnSureTarget(PosX, PosY, Color) {
        if (IsObject(this.ui)) {
            this.ui.Update("PosXCon", "Text", PosX)
            this.ui.Update("PosYCon", "Text", PosY)
            this.UpdateCommandStr()
        }
    }

    OnClickTargeterBtn(state := "", ctrl := "", event := "") {
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnSureTarget"))
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.UpdateCommandStr()
        ; 命令串要在关窗前取：_CloseWindow 会把 this.ui 置空，GetCmdStr 里还要读控件
        cmdStr := this.GetCmdStr()
        action := this.SureBtnAction
        this._CloseWindow()
        if (action != "")
            action(cmdStr)
    }

    GetCmdStr() {
        return FormatMoveInlineCmd(
            this.ui.Query("PosXCon"), this.ui.Query("PosYCon"),
            this.ui.Query("SpeedCon"), this._MoveMode(), GetLang("移动"))
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!this.CheckIfValid())
            return
        this.UpdateCommandStr()
        RunEditorMacroPreview(this.ui.Query("CommandStrCon"))
    }

    SureCoord(*) {
        ui := this.ui
        if (!IsObject(ui) || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY
        values := ui.Query("MouseMoveModeCombo>SelectedIndex", "PosXCon", "PosYCon", "SpeedCon")
        if (this.ui != ui)
            return
        mode := CmdEnumFromIndex(values.Get("MouseMoveModeCombo>SelectedIndex", ""), ["绝对移动", "相对移动"], "绝对移动")
        if (mode == "相对移动") {
            curX := values.Get("PosXCon", "")
            curY := values.Get("PosYCon", "")
            mouseX -= IsNumber(curX) ? Number(curX) : 0
            mouseY -= IsNumber(curY) ? Number(curY) : 0
        }
        cmd := FormatMoveInlineCmd(mouseX, mouseY, values.Get("SpeedCon", ""), mode, GetLang("移动"))
        ui.BatchUpdate([
            {ControlName: "PosXCon", PropertyName: "Text", Value: String(mouseX)},
            {ControlName: "PosYCon", PropertyName: "Text", Value: String(mouseY)},
            {ControlName: "CommandStrCon", PropertyName: "Text", Value: cmd}])
    }
}
