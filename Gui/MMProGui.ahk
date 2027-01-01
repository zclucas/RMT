#Requires AutoHotkey v2.0
#Include WinRuleGui.ahk

; =====================================================================
; 鼠标编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class MMProGui {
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
        this._lastMousePos := ""
        this.PosAction := () => this.RefreshMousePos()
        this._posTarget := "PosVar"
        this._syncing := false   ; 程序初始化/刷新配置时抑制 SelectionChanged/Click 递归
        this._actionMode := -1   ; 动作下拉已构建的鼠标对象，避免每次 SelectionChanged 重建导致闪烁
    }

    ShowGui(cmd) {
        global MySoftData
        
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        this._actionMode := -1
        
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        
        this._batching := true
        
        try this.Init(cmd)
        
        finally {
        
            this._flushBatch()
        
        }
        ShowMousePreviewButton(this.ui)
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
        
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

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
        title := this.ParentTile GetLang("鼠标编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := chrome.Body.Add("Grid").Margin("16,8,16,18")
        ; 可选坐标与次数行按内容收缩，窗口高度随操作变化。
        body.Rows("32", "36", "36", "36", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "24", "Auto")
        body.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)

        ; 行0：当前鼠标位置 + 备注
        body.Add("TextBlock").Grid_Row(0).Grid_Column(0).Grid_ColumnSpan(2).Name("MousePosCon")
            .Text(GetLang("当前鼠标位置:0,0")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(2).VerticalAlignment("Center").Margin("16,0,0,0")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(0).Grid_Column(3).Name("RemarkCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行1：鼠标对象 + 执行操作。
        CmdEditorForm.Label(body, "鼠标对象").Grid_Row(2).Grid_Column(0).VerticalAlignment("Center")
        obj := body.Add("ComboBox").Grid_Row(2).Grid_Column(1).Name("MouseObjectCombo").Height(26).MinHeight(26)
        for name in GetLangArr(["左键", "右键", "中键", "滚轮", "光标"])
            obj.Add("ComboBoxItem").Content(name)
        cursorPath := "M4 2L4 20L8.5 15.5L12 23L15.5 21.3L12 14L19 14Z"
        this._OptionIcons(obj, "MouseObject", [["左键", 0xE962, "L"], ["右键", 0xE962, "R"], ["中键", 0xE962, "M"], ["滚轮", 0xE962, ""], ["光标", cursorPath, ""]])
        CmdEditorForm.Label(body, "执行操作").Grid_Row(2).Grid_Column(2).Margin("16,0,0,0").VerticalAlignment("Center")
        act := body.Add("ComboBox").Grid_Row(2).Grid_Column(3).Name("ActionTypeCombo").Height(26).MinHeight(26)
        for a in GetLangArr(["点击", "按下", "松开", "拖拽", "A到B拖拽"])
            act.Add("ComboBoxItem").Content(a)
        ; Fluent UI System Icons / Arrow Routing / 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Arrow%20Routing/SVG/ic_fluent_arrow_routing_24_regular.svg
        dragPath := "M17.5303 3.21967C17.2374 2.92678 16.7626 2.92678 16.4697 3.21967C16.1768 3.51256 16.1768 3.98744 16.4697 4.28033L19.4393 7.25H14.5C12.7051 7.25 11.25 8.70507 11.25 10.5V13.5C11.25 14.3218 10.6836 15.0113 9.91985 15.1993C9.54896 13.3739 7.93492 12 6 12C3.79086 12 2 13.7909 2 16C2 18.2091 3.79086 20 6 20C7.96294 20 9.59563 18.5861 9.93517 16.7211C11.5243 16.5085 12.75 15.1474 12.75 13.5V10.5C12.75 9.5335 13.5335 8.75 14.5 8.75H19.4393L16.4697 11.7197C16.1768 12.0126 16.1768 12.4874 16.4697 12.7803C16.7626 13.0732 17.2374 13.0732 17.5303 12.7803L21.7803 8.53033C22.0732 8.23744 22.0732 7.76256 21.7803 7.46967L17.5303 3.21967ZM3.5 16C3.5 14.6193 4.61929 13.5 6 13.5C7.38071 13.5 8.5 14.6193 8.5 16C8.5 17.3807 7.38071 18.5 6 18.5C4.61929 18.5 3.5 17.3807 3.5 16Z"
        this._OptionIcons(act, "MouseAction", [["移动", cursorPath, ""], ["点击", 0xE962, ""], ["按下", 0xE96E, ""], ["松开", 0xE96D, ""], ["向上滚动", 0xE74A, ""], ["向下滚动", 0xE74B, ""], ["向左滚动", 0xE962, "←"], ["向右滚动", 0xE962, "→"], ["拖拽", dragPath, ""], ["A到B拖拽", dragPath, ""]])
        CmdEditorForm.Label(body, "操作类型").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        ref := body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("RefCombo").Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for r in GetLangArr(["屏幕", "前台窗口", "后台窗口"])
            ref.Add("ComboBoxItem").Content(r)
        this._OptionIcons(ref, "MouseReference", [["屏幕", 0xE7F4, ""], ["前台窗口", 0xE737, ""], ["后台窗口", 0xE737, ""]])

        ; 行1右侧：目标窗口与下面的执行操作输入起点对齐。
        CmdEditorForm.Label(body, "目标窗口").Name("WinInfoLabel").Grid_Row(1).Grid_Column(2).Margin("16,0,0,0").VerticalAlignment("Center").Visibility("Hidden")
        winInput := body.Add("Grid").Name("WinInfoRow").Grid_Row(1).Grid_Column(3).Visibility("Hidden")
        winInput.Cols("*", "Auto")
        CmdEditorForm.WindowBindingCombo(winInput, "WinInfoCon").Grid_Column(0).FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.IconButton(winInput, "BtnWinInfoEdit", 0xE70F, "编辑").Background("Transparent").Grid_Column(1)
            .Margin("8,0,0,0").HorizontalAlignment("Left").VerticalAlignment("Center")

        ; 行3：移动方式 + 移动速度
        CmdEditorForm.Label(body, "移动方式").Grid_Row(3).Grid_Column(0).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        mm := body.Add("ComboBox").Grid_Row(3).Grid_Column(1).Name("MouseMoveModeCombo").Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for m in GetLangArr(["绝对移动", "相对移动"])
            mm.Add("ComboBoxItem").Content(m)
        mm.Add("ComboBoxItem").Name("NoMoveModeItem").Content(GetLang("不移动"))
        this._OptionIcons(mm, "MouseMoveMode", [["绝对移动", "M11 2H13V5H19V11H22V13H19V19H13V22H11V19H5V13H2V11H5V5H11Z M7 7V17H17V7Z M10 10H14V14H10Z", ""], ["相对移动", 0xE8AB, ""], ["不移动", "M5 5H19V19H5Z", ""]])
        spdHost := body.Add("Border").Name("SpeedLabelHost").Grid_Row(3).Grid_Column(2).Margin("16,0,0,0").Background("Transparent").VerticalAlignment("Center")
            .ToolTip(GetLang("移动速度0~100，100为瞬移"))
        CmdEditorForm.Label(spdHost, "移动速度").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("ComboBox").Grid_Row(3).Grid_Column(3).Name("SpeedCon").Height(26).MinHeight(26).IsEditable("True").VerticalContentAlignment("Center")
            .FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行5：目标点坐标；相对移动显示偏移值，A 到 B 拖拽显示起始点。
        posRow := body.Add("Grid").Grid_Row(5).Grid_ColumnSpan(4).Name("PosRow").Height(36)
        posRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
        CmdEditorForm.Label(posRow, "目标点").Grid_Column(0).Name("PosXLabel").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        posRow.Add("ComboBox").Grid_Column(1).Name("PosVarX").Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        posRow.Add("ComboBox").Grid_Column(3).Name("PosVarY").Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 绝对拖拽终止坐标；其他动作折叠此行。
        endRow := body.Add("Grid").Grid_Row(6).Grid_ColumnSpan(4).Name("EndPosRow").Visibility("Collapsed").Height(36)
        endRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
        CmdEditorForm.Label(endRow, "终止点").Grid_Column(0).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        endRow.Add("ComboBox").Grid_Column(1).Name("EndPosVarX").Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        endRow.Add("ComboBox").Grid_Column(3).Name("EndPosVarY").Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 滚动次数与点击次数按操作互斥显示，均位于目标点下方。
        for spec in [["ScrollCountRow", "滚动次数", "ScrollCountCon", 7], ["ClickCountRow", "点击次数", "ClickCountCon", 7]] {
            countRow := body.Add("Grid").Name(spec[1]).Grid_Row(spec[4]).Grid_ColumnSpan(4).Height(36).Visibility("Collapsed")
            countRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
            CmdEditorForm.Label(countRow, spec[2]).Grid_Column(0).VerticalAlignment("Center")
            countRow.Add("ComboBox").Grid_Column(1).Name(spec[3]).Height(26).MinHeight(26).IsEditable("True")
            if (spec[1] == "ClickCountRow")
                clickCountRow := countRow
            else
                scrollCountRow := countRow
        }
        CmdEditorForm.Label(scrollCountRow, "滚动间隔").Name("ScrollIntervalLabel").Grid_Column(2).Margin("16,0,0,0").VerticalAlignment("Center")
            .ToolTip(GetLang("两次操作之间等待的毫秒数。"))
        scrollCountRow.Add("ComboBox").Name("ScrollIntervalCon").Grid_Column(3).Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        ; 点击时间紧接点击次数，在同一行的右列选择数值或变量。
        CmdEditorForm.Label(clickCountRow, "点击时间").Grid_Column(2).Margin("16,0,0,0").VerticalAlignment("Center")
            .ToolTip(GetLang("从按下到松开的毫秒数。"))
        clickCountRow.Add("ComboBox").Name("ClickTimeCon").Grid_Column(3).Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        intervalRow := body.Add("Grid").Name("ClickIntervalRow").Grid_Row(8).Grid_ColumnSpan(4).Height(36).Visibility("Collapsed")
        intervalRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
        CmdEditorForm.Label(intervalRow, "点击间隔").Name("ClickIntervalLabel").Grid_Column(0).VerticalAlignment("Center")
            .ToolTip(GetLang("两次操作之间等待的毫秒数。"))
        intervalRow.Add("ComboBox").Name("ClickIntervalCon").Grid_Column(1).Height(26).MinHeight(26).IsEditable("True")
            .VerticalContentAlignment("Center").Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        ; 旧指令可同时滚动两轴，保留原值和编辑入口。
        wheelRow := body.Add("Grid").Name("LegacyWheelRow").Grid_Row(9).Grid_ColumnSpan(4).Height(36).Visibility("Collapsed")
        wheelRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.LabelWidth() + CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth)
        CmdEditorForm.Label(wheelRow, "垂直滚动").Grid_Column(0).VerticalAlignment("Center")
        wheelRow.Add("TextBox").Name("LegacyScrollV").Grid_Column(1).Height(26).Style("{StaticResource RmtSingleLineTextBox}")
        CmdEditorForm.Label(wheelRow, "水平滚动").Grid_Column(2).Margin("16,0,0,0").VerticalAlignment("Center")
        wheelRow.Add("TextBox").Name("LegacyScrollH").Grid_Column(3).Height(26).Style("{StaticResource RmtSingleLineTextBox}")
        ; 行8：提示
        body.Add("TextBlock").Name("CoordinateHelp").Grid_Row(10).Grid_ColumnSpan(4).Text("").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())

        ; 行9：确定（水平居中）
        btnRow := body.Add("StackPanel").Grid_Row(11).Grid_ColumnSpan(4).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", this.OnWindowClosing.Bind(this, this.ui.id))
        this.ui.OnEvent("Window", "LoadedHwnd", this.OnWindowLoad.Bind(this, this.ui.id))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10001, "#指令手册/鼠标", ObjBindMethod(this, "TriggerMacro"), "!l", ObjBindMethod(this, "OnClickTargeterBtn"), ObjBindMethod(this, "SureMMPro"))
        this.ui.OnEvent("RefCombo", "SelectionChanged", ObjBindMethod(this, "OnRefChange"))
        this.ui.OnEvent("BtnWinInfoEdit", "Click", ObjBindMethod(this, "OnWinInfoEdit"))
        this.ui.OnEvent("MouseMoveModeCombo", "SelectionChanged", ObjBindMethod(this, "OnTypeChange"))
        this.ui.OnEvent("ActionTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnTypeChange"))
        this.ui.OnEvent("MouseObjectCombo", "SelectionChanged", ObjBindMethod(this, "OnObjectChange"))
        for eventName in ["TextChanged", "SelectionChanged", "DropDownClosed"]
            for control in ["ClickCountCon", "ScrollCountCon"]
                this.ui.OnEvent(control, eventName, ObjBindMethod(this, "OnTypeChange"))
        for field in ["PosVarX", "PosVarY"]
            this.ui.OnEvent(field, "GotKeyboardFocus", (*) => this._posTarget := "PosVar")
        for field in ["EndPosVarX", "EndPosVarY"]
            this.ui.OnEvent(field, "GotKeyboardFocus", (*) => this._posTarget := "EndPosVar")
        BindMouseMovePreview(this.ui, "pro", this.WindowBindingContext)
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    ; 内容保留原始字符串，图标模板同时用于下拉列表与选中项。
    _OptionIcons(combo, key, options) {
        template := '<DataTemplate x:Key="' key 'Template"><StackPanel Orientation="Horizontal">'
            . '<TextBlock x:Name="OptionGlyph" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" Margin="0,0,4,0" VerticalAlignment="Center"/>'
            . '<Viewbox x:Name="OptionVector" Width="16" Height="16" Margin="0,0,4,0" VerticalAlignment="Center" Visibility="Collapsed"><Canvas Width="24" Height="24">'
            . '<Path x:Name="OptionPath" Fill="{Binding (TextElement.Foreground), RelativeSource={RelativeSource Self}}"/></Canvas></Viewbox>'
            . '<TextBlock x:Name="OptionBadge" FontSize="9" Margin="0,0,4,0" VerticalAlignment="Center"/>'
            . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/></StackPanel><DataTemplate.Triggers>'
        for option in options {
            template .= '<DataTrigger Binding="{Binding}" Value="' EscapeXamlXml(GetLang(option[1])) '">'
            if (IsNumber(option[2]))
                template .= '<Setter TargetName="OptionGlyph" Property="Text" Value="&#x' Format("{:X}", option[2]) ';"/>'
            else
                template .= '<Setter TargetName="OptionGlyph" Property="Visibility" Value="Collapsed"/>'
                    . '<Setter TargetName="OptionVector" Property="Visibility" Value="Visible"/>'
                    . '<Setter TargetName="OptionPath" Property="Data" Value="' EscapeXamlXml(option[2]) '"/>'
            template .= '<Setter TargetName="OptionBadge" Property="Text" Value="' EscapeXamlXml(option[3]) '"/></DataTrigger>'
        }
        template .= '</DataTemplate.Triggers></DataTemplate>'
        combo.InjectResources(template '<Style x:Key="' key 'Item" TargetType="ComboBoxItem" BasedOn="{StaticResource {x:Type ComboBoxItem}}">'
            . '<Setter Property="ContentTemplate" Value="{StaticResource ' key 'Template}"/></Style>')
        combo.SetProp("ItemContainerStyle", "{DynamicResource " key 'Item}')
        combo.SetProp("ItemTemplate", "{DynamicResource " key 'Template}')
        for child in combo._Children {
            if (child._Tag == "ComboBoxItem")
                child.SetProp("ContentTemplate", "{DynamicResource " key 'Template}')
        }
    }

    OnWindowLoad(id, *) {
        if (!IsObject(this.ui) || this.ui.id != id)
            return
        XamlWin.OnLoadTheme(this.ui)
        if (IsObject(this.ui) && this.ui.id == id)
            this.ToggleFunc(true)
    }

    OnWindowClosing(id, *) {
        if (!IsObject(this.ui) || this.ui.id != id)
            return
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
        ; 先关窗（PostMessage WM_CLOSE），再清理——任何清理异常都不阻断关闭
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

    _SelIndex(comboName) {
        v := IsObject(this.ui) ? this.ui.Query(comboName ">SelectedIndex") : ""
        return IsNumber(v) ? Integer(v) : 0
    }

    _ObjectValue() => CmdEnumFromIndex(this._SelIndex("MouseObjectCombo"), ["左键", "右键", "中键", "滚轮", "光标"], "光标")
    _ActionItems(obj := "") {
        if (obj == "")
            obj := this._ObjectValue()
        return obj == "光标" ? ["移动"] : obj == "滚轮" ? ["向上滚动", "向下滚动", "向左滚动", "向右滚动"]
            : ["点击", "按下", "松开", "拖拽", "A到B拖拽"]
    }
    _TypeValue() => CmdEnumFromIndex(this._SelIndex("ActionTypeCombo"), this._ActionItems())
    _MoveMode() => CmdEnumFromIndex(this._SelIndex("MouseMoveModeCombo"), ["绝对移动", "相对移动", "不移动"], "绝对移动")
    _OperationType() => CmdEnumFromIndex(this._SelIndex("RefCombo"), MouseOperationTypes(), "屏幕")
    _RefMode() => this._OperationType() == "屏幕" ? "屏幕" : "窗口"

    Init(cmd) {
        this._actionMode := -1
        this._syncing := true
        this._screenCoordinateItems := -1
        
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("鼠标")
        
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        
        this.Data := GetMacroCMDData(this.SerialStr)
        this._legacyBG := GetCommandKey(RegExReplace(this.SerialStr, "\d+$", "")) == "后台鼠标"
        if (this._legacyBG)
            this.Data := MouseFromLegacyBG(this.Data)
        if (!this.Data.HasOwnProp("OperationType"))
            this.Data.OperationType := MouseOperationType(this.Data)
        if (!this.Data.HasOwnProp("WindowOrigin"))
            this.Data.WindowOrigin := "外框"
        this.ui.MouseWindowOrigin := this.Data.WindowOrigin

        
        MoveMode := ObjHasOwnProp(this.Data, "MouseMoveMode") ? CmdEnumMoveMode(this.Data.MouseMoveMode) : "绝对移动"
        if (MoveMode == "游戏视角")
            MoveMode := "绝对移动"
        this.ui.Update("MouseMoveModeCombo", "SelectedIndex", String(CmdEnumIndex(MoveMode, ["绝对移动", "相对移动", "不移动"], 0)))
        this.ui.Update("MouseObjectCombo", "SelectedIndex", String(CmdEnumIndex(MMProMouseObject(this.Data), ["左键", "右键", "中键", "滚轮", "光标"])))
        this._RefreshActionItems(MMProExecuteAction(this.Data))

        this.ui.Update("RefCombo", "SelectedIndex", String(CmdEnumIndex(MouseOperationType(this.Data), MouseOperationTypes())))
        this.ui.Update("WinInfoCon", "Text", ObjHasOwnProp(this.Data, "WinInfo") ? this.Data.WinInfo : "")
        this._RefreshCoordinateItems(true)
        this.OnRefChange()

        this._SetCombo("SpeedCon", VariableInputItems("scalar"), GetLang(this.Data.Speed))

        this._SetCombo("ClickCountCon", VariableInputItems("count"), GetLang(MMProClickCount(this.Data)))
        this._SetCombo("ScrollCountCon", VariableInputItems("count"), GetLang(this.Data.HasOwnProp("ScrollCount") ? this.Data.ScrollCount : 1))
        this._SetCombo("ScrollIntervalCon", VariableInputItems("scalar"), GetLang(this.Data.HasOwnProp("ScrollInterval") ? this.Data.ScrollInterval : 0))
        this._SetCombo("ClickTimeCon", VariableInputItems("scalar"), GetLang(this.Data.HasOwnProp("ClickTime") ? this.Data.ClickTime : 50))
        this._SetCombo("ClickIntervalCon", VariableInputItems("scalar"), GetLang(this.Data.HasOwnProp("ClickInterval") ? this.Data.ClickInterval : 0))
        this.ui.Update("LegacyScrollV", "Text", this.Data.HasOwnProp("ScrollV") ? this.Data.ScrollV : 1)
        this.ui.Update("LegacyScrollH", "Text", this.Data.HasOwnProp("ScrollH") ? this.Data.ScrollH : 0)
        this.OnTypeChange()
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!this.CheckIfValid())
            return
        if (this._MoveMode() != "不移动" && !IsNumber(this.ui.Query("PosVarX"))) {
            RmtDialog.Info(GetLang("坐标X是变量时，编辑模式下无法执行"))
            return
        }
        if (this._MoveMode() != "不移动" && !IsNumber(this.ui.Query("PosVarY"))) {
            RmtDialog.Info(GetLang("坐标Y是变量时，编辑模式下无法执行"))
            return
        }
        if (this._TypeValue() == "A到B拖拽" && this._MoveMode() == "绝对移动"
            && (!IsNumber(this.ui.Query("EndPosVarX")) || !IsNumber(this.ui.Query("EndPosVarY")))) {
            RmtDialog.Info(GetLang("终止坐标是变量时，编辑模式下无法执行"))
            return
        }
        this.SaveMMProData()
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        CommandStr := CorrectRemark(CommandStr, this.ui.Query("RemarkCon"))
        return CommandStr
    }

    ; §20 坐标基准切换：选「窗口」时显示窗口信息编辑行
    OnRefChange(state := "", ctrl := "", event := "") {
        if (this._syncing || !IsObject(this.ui))
            return
        ui := this.ui
        operation := this._OperationType()
        if (this.ui != ui)
            return
        isWin := operation != "屏幕"
        this.ui.Update("WinInfoRow", "Visibility", isWin ? "Visible" : "Hidden")
        this.ui.Update("WinInfoLabel", "Visibility", isWin ? "Visible" : "Hidden")
        tip := operation == "后台窗口" ? GetLang("后台坐标按目标窗口客户区计算。")
            : isWin ? GetLang(MouseUsesClient(this.Data) ? "前台窗口坐标按客户区计算。" : "前台窗口坐标沿用旧窗口外框。") : ""
        this.ui.Update("CoordinateHelp", "Text", tip)
        this.OnTypeChange()
        if (this.ui == ui)
            MouseMovePreview.Clear(ui)
    }

    ; §20 窗口信息编辑：复用 FrontInfoGui 选窗（标题/类名）
    OnWinInfoEdit(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        frontCtrl := CtrlAdapter("WinInfoCon", this.ui, "Text")
        MyFrontInfoGui.SureAction := () => this.OnRefChange()
        MyFrontInfoGui.ShowGui(frontCtrl)
    }

    CheckIfValid() {
        if (this._OperationType() != "屏幕" && this.ui.Query("WinInfoCon") == "") {
            RmtDialog.Info(GetLang("目标窗口不能为空"))
            return false
        }
        speed := this.ui.Query("SpeedCon")
        if (this._MoveMode() != "不移动" && IsNumber(speed) && (speed < 0 || speed > 100)) {
            RmtDialog.Info(GetLang("移动速度请输入0~100的数字"))
            return false
        }
        if (this._TypeValue() == "点击") {
            count := this.ui.Query("ClickCountCon")
            for control in ["ClickTimeCon", "ClickIntervalCon"] {
                if (control == "ClickIntervalCon" && IsNumber(count) && count <= 1)
                    continue
                value := this.ui.Query(control)
                if (IsNumber(value) && value < 0) {
                    RmtDialog.Info(GetLang("点击时间和点击间隔必须为非负数。"))
                    return false
                }
            }
        }
        if (this._ObjectValue() == "滚轮") {
            count := this.ui.Query("ScrollCountCon")
            interval := this.ui.Query("ScrollIntervalCon")
            if ((!IsNumber(count) || count > 1) && IsNumber(interval) && interval < 0) {
                RmtDialog.Info(GetLang("每次间隔不能为负数"))
                return false
            }
        }
        return true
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

    ToggleFunc(state) {
        ; 全部 try/catch：任何热键/定时器异常都不能阻断开关流程（否则窗口无法关闭）
        if (state) {
            this._lastMousePos := ""
            try SetTimer this.PosAction, 100
            try Hotkey("!l", (*) => this.TriggerMacro(), "On")
            try Hotkey("F1", (*) => this.SureMMPro(), "On")
        }
        else {
            try SetTimer this.PosAction, 0
            try Hotkey("!l", (*) => this.TriggerMacro(), "Off")
            try Hotkey("F1", (*) => this.SureMMPro(), "Off")
        }
    }

    OnObjectChange(*) {
        if (this._syncing || !IsObject(this.ui))
            return
        this._RefreshActionItems()
        this.OnTypeChange()
    }

    OnTypeChange(state := "", ctrl := "", event := "") {
        if (this._syncing || !IsObject(this.ui))
            return
        ; 合并读取，避免连续跨进程查询期间窗口被关闭或重开。
        ui := this.ui
        try values := ui.Query("MouseObjectCombo>SelectedIndex", "ActionTypeCombo>SelectedIndex",
            "MouseMoveModeCombo>SelectedIndex", "RefCombo>SelectedIndex", "ScrollCountCon", "ClickCountCon",
            "PosVarX", "PosVarY", "EndPosVarX", "EndPosVarY")
        catch as err {
            if (this.ui != ui)
                return
            throw
        }
        if (this.ui != ui)
            return
        obj := CmdEnumFromIndex(values.Get("MouseObjectCombo>SelectedIndex", ""), ["左键", "右键", "中键", "滚轮", "光标"], "光标")
        action := CmdEnumFromIndex(values.Get("ActionTypeCombo>SelectedIndex", ""), this._ActionItems(obj))
        mode := CmdEnumFromIndex(values.Get("MouseMoveModeCombo>SelectedIndex", ""), ["绝对移动", "相对移动", "不移动"], "绝对移动")
        operation := CmdEnumFromIndex(values.Get("RefCombo>SelectedIndex", ""), MouseOperationTypes(), "屏幕")
        isABDrag := action == "A到B拖拽"
        needsMove := obj == "光标" || action == "拖拽" || isABDrag
        if ((needsMove && mode == "不移动") || (isABDrag && mode != "绝对移动")) {
            ui.Update("MouseMoveModeCombo", "SelectedIndex", "0")
            mode := "绝对移动"
        }
        ui.Update("NoMoveModeItem", "IsEnabled", needsMove ? "False" : "True")
        ui.Update("NoMoveModeItem", "Visibility", needsMove ? "Collapsed" : "Visible")
        isRel := mode == "相对移动"
        noMove := mode == "不移动"
        this._RefreshCoordinateItems(false, values, mode == "绝对移动" && operation == "屏幕")
        ui.Update("EndPosRow", "Visibility", isABDrag ? "Visible" : "Collapsed")
        for name in ["SpeedLabelHost", "SpeedCon", "PosRow"]
            ui.Update(name, "Visibility", noMove ? "Collapsed" : "Visible")
        legacyWheel := operation == "后台窗口" && obj == "滚轮" && this.Data.HasOwnProp("LegacyWheelAxes") && this.Data.LegacyWheelAxes
        ui.Update("ScrollCountRow", "Visibility", obj == "滚轮" && !legacyWheel ? "Visible" : "Collapsed")
        scrollCount := values.Get("ScrollCountCon", "")
        showScrollInterval := obj == "滚轮" && !legacyWheel && (!IsNumber(scrollCount) || scrollCount > 1)
        for control in ["ScrollIntervalLabel", "ScrollIntervalCon"]
            ui.Update(control, "Visibility", showScrollInterval ? "Visible" : "Collapsed")
        ui.Update("LegacyWheelRow", "Visibility", legacyWheel ? "Visible" : "Collapsed")
        ui.Update("ActionTypeCombo", "IsEnabled", legacyWheel ? "False" : "True")
        count := values.Get("ClickCountCon", "")
        showInterval := action == "点击" && (!IsNumber(count) || count > 1)
        for control in ["ClickIntervalRow", "ClickIntervalLabel", "ClickIntervalCon"]
            ui.Update(control, "Visibility", showInterval ? "Visible" : "Collapsed")
        ui.Update("ClickCountRow", "Visibility", action == "点击" ? "Visible" : "Collapsed")
        if (!isABDrag)
            this._posTarget := "PosVar"
        ui.Update("PosXLabel", "Text", GetLang(isRel ? "偏移值" : (isABDrag ? "起始点" : "目标点")))
        if (noMove)
            MouseMovePreview.Clear(ui)
    }

    _RefreshCoordinateItems(initial := false, values := "", useScreen := false) {
        if (!IsObject(values))
            useScreen := this._MoveMode() == "绝对移动" && this._RefMode() != "窗口"
        if (this._screenCoordinateItems == useScreen)
            return
        this._screenCoordinateItems := useScreen
        for name in ["PosVarX", "PosVarY", "EndPosVarX", "EndPosVarY"] {
            items := VariableInputItems(GuiCoordinateCategory(name, useScreen))
            value := initial ? GetLang(this.Data.HasOwnProp(name) ? this.Data.%name% : 200) : (IsObject(values) ? values[name] : this.ui.Query(name))
            this._SetCombo(name, items, value)
        }
    }

    _RefreshActionItems(action := "") {
        if (!IsObject(this.ui))
            return
        ui := this.ui
        modeKey := this._ObjectValue()
        if (this.ui != ui)
            return
        items := this._ActionItems(modeKey)
        if (action == "" && modeKey == "滚轮")
            action := "向下滚动"
        idx := CmdEnumIndex(action, items, 0)
        if (this._actionMode == modeKey) {
            if (action != "")
                this.ui.Update("ActionTypeCombo", "SelectedIndex", String(idx))
            return
        }
        this._actionMode := modeKey
        this._syncing := true
        try {
            this.ui.Update("ActionTypeCombo", "ClearItems", "")
            for it in GetLangArr(items) {
                item := XAML_Generator("ComboBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
                    .Content(it).SetProp("ContentTemplate", "{DynamicResource MouseActionTemplate}")
                this.ui.Update("ActionTypeCombo", "AddXamlItem", item.ToStringAndRelease())
            }
            this.ui.Update("ActionTypeCombo", "SelectedIndex", String(idx))
        } finally {
            this._syncing := false
        }
    }

    OnSureTarget(PosX, PosY, Color) {
        ui := this.ui
        if (!IsObject(ui))
            return
        target := this._posTarget
        values := ui.Query("MouseMoveModeCombo>SelectedIndex", "RefCombo>SelectedIndex", "WinInfoCon")
        if (this.ui != ui)
            return
        mode := CmdEnumFromIndex(values.Get("MouseMoveModeCombo>SelectedIndex", ""), ["绝对移动", "相对移动", "不移动"], "绝对移动")
        operation := CmdEnumFromIndex(values.Get("RefCombo>SelectedIndex", ""), MouseOperationTypes(), "屏幕")
        if (mode == "不移动")
            return
        if (mode == "绝对移动" && operation != "屏幕"
            && !this._ToCommandPoint(&PosX, &PosY, operation, values.Get("WinInfoCon", "")))
            return
        if (this.ui == ui)
            ui.BatchUpdate([
                {ControlName: target "X", PropertyName: "Text", Value: String(PosX)},
                {ControlName: target "Y", PropertyName: "Text", Value: String(PosY)}])
    }

    ; 新窗口模式按客户区取点；旧指令保留外框原点。
    _ToCommandPoint(&x, &y, operation, binding, pickedHwnd := 0) {
        hwnds := pickedHwnd ? [pickedHwnd] : GetHwndList(ResolveEditorBindWindow(this.WindowBindingContext, binding))
        try {
            if (!hwnds.Length)
                throw Error("Window not found")
            if (operation == "后台窗口" || MouseUsesClient(this.Data))
                WinGetClientPos(&wx, &wy, , , "ahk_id " hwnds[1])
            else
                WinGetPos(&wx, &wy, , , "ahk_id " hwnds[1])
        } catch as e {
            try RMTLogDiag("鼠标", "取目标窗口位置失败: " e.Message)
            RmtDialog.Info(GetLang("预览未找到目标窗口。"))
            return false
        }
        x -= wx, y -= wy
        return true
    }

    OnClickTargeterBtn(*) {
        ; 关闭路径预览/双点编辑，避免定位器打开期间旧 Timer 继续访问编辑器控件。
        MouseMovePreview.Clear(this.ui)
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnSureTarget"))
    }

    OnClickTargeterHelpBtn(state := "", ctrl := "", event := "") {
        str := Format("{}`n{}`n{}", GetLang("1.左键拖拽改变位置"), GetLang("2.上下左右方向键微调位置"), GetLang("3.左键双击或回车键关闭取色器，同时确定点位信息"))
        RmtDialog.Info(str, GetLang("定位取色器操作说明"))
    }

    OnClickSureBtn(state, ctrl, event) {
        
        if (!this.CheckIfValid())
            return
        this.SaveMMProData()
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        this._CloseWindow()           ; 先关窗，回调即使抛异常也不阻断关闭
        if (action != "")
            action(CommandStr)
    }

    SureMMPro(*) {
        ui := this.ui
        if (!IsObject(ui) || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY, &hwnd
        target := this._posTarget
        values := ui.Query("MouseMoveModeCombo>SelectedIndex", "RefCombo>SelectedIndex", "WinInfoCon", "PosVarX", "PosVarY")
        if (this.ui != ui)
            return
        mode := CmdEnumFromIndex(values.Get("MouseMoveModeCombo>SelectedIndex", ""), ["绝对移动", "相对移动", "不移动"], "绝对移动")
        operation := CmdEnumFromIndex(values.Get("RefCombo>SelectedIndex", ""), MouseOperationTypes(), "屏幕")
        binding := values.Get("WinInfoCon", "")
        updates := []
        picked := 0
        if (operation == "后台窗口" && IsDefaultEditorWindow(binding)) {
            info := EditorPickedWindowInfo(hwnd)
            if (info == "") {
                RmtDialog.Info(GetLang("未找到目标窗口。"))
                return
            }
            picked := hwnd
            updates.Push({ControlName: "WinInfoCon", PropertyName: "Text", Value: info})
        }
        if (mode == "相对移动") {
            curX := values.Get("PosVarX", "")
            curY := values.Get("PosVarY", "")
            mouseX -= IsNumber(curX) ? Number(curX) : 0
            mouseY -= IsNumber(curY) ? Number(curY) : 0
        } else if (mode == "绝对移动" && operation != "屏幕"
            && !this._ToCommandPoint(&mouseX, &mouseY, operation, binding, picked))
            return
        if (mode != "不移动") {
            updates.Push({ControlName: target "X", PropertyName: "Text", Value: String(mouseX)})
            updates.Push({ControlName: target "Y", PropertyName: "Text", Value: String(mouseY)})
        }
        if (this.ui == ui && updates.Length)
            ui.BatchUpdate(updates)
    }

    SaveMMProData() {
        this.Data.PosVarX := VariableInputText(this.ui.Query("PosVarX"))
        this.Data.PosVarY := VariableInputText(this.ui.Query("PosVarY"))
        this.Data.EndPosVarX := VariableInputText(this.ui.Query("EndPosVarX"))
        this.Data.EndPosVarY := VariableInputText(this.ui.Query("EndPosVarY"))
        this.Data.MouseObject := this._ObjectValue()
        this.Data.ClickCount := VariableInputText(this.ui.Query("ClickCountCon"))
        this.Data.ScrollCount := VariableInputText(this.ui.Query("ScrollCountCon"))
        this.Data.ScrollInterval := VariableInputText(this.ui.Query("ScrollIntervalCon"))
        this.Data.ActionType := this._TypeValue()
        this.Data.MouseMoveMode := this._MoveMode()
        ; §20 坐标基准 + 窗口信息
        this.Data.OperationType := this._OperationType()
        this.Data.RefMode := this._RefMode()
        this.Data.ClickTime := VariableInputText(this.ui.Query("ClickTimeCon"))
        this.Data.ClickInterval := VariableInputText(this.ui.Query("ClickIntervalCon"))
        this.Data.ScrollV := this.ui.Query("LegacyScrollV")
        this.Data.ScrollH := this.ui.Query("LegacyScrollH")
        this.Data.WinInfo := GetLangKey(this.ui.Query("WinInfoCon"))
        this.Data.Speed := VariableInputText(this.ui.Query("SpeedCon"))
        SaveMacroCMDData(this.Data)
    }
}
