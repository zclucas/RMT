#Requires AutoHotkey v2.0
#Include MacroEditGui.ahk
#Include ImageToolsGui.ahk

; =====================================================================
; 搜索Combo编辑器 —— XAML 迁移版（原搜索Pro多目标）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; §15.1 多目标重构：右侧目标列表（ListBox + AddXamlItem 动态注入目标卡片，不显示选中高亮），
;   所有目标共用搜索类型与窗口，各自配置类型/坐标/图片/颜色/文本/相似度；
;   左侧整体设置（搜索次数/间隔/满足个数/鼠标动作/结果保存/找到/未找到指令）。
; §19 合并决策：移除「屏幕规格」行（ConfigDLCon/ConfigArr 不再在 GUI 管理，单目标分辨率配置不用于组合搜索）。
; 屏幕级功能（预览框/取色器/截图/鼠标跟踪/F1-F3热键）沿用原生全局函数，作用于当前选中目标。
; =====================================================================

class SearchComboGui {
    CommandName => "搜索Combo"
    IsAll => false
    IsCombo => true
    __new() {
        this.WindowBindingContext := ""
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._windowToken := 0
        this.PosAction := () => this.RefreshMouseInfo()
        this.F1Action := (x1, y1, x2, y2) => this.OnF1SetAreaAction(x1, y1, x2, y2, SelectAreaState.startHwnd)
        this.CheckClipboardAction := () => this.CheckClipboard()
        this.Data := ""
        this.LastIsWin := ""
        this.SearchInWindow := false
        this.MacroGui := ""
        this.CurTarget := 1           ; 当前选中目标（工具行/预览/框选/取色作用于它）
        this.TargetList := []          ; 目标数组（Data.SearchTargetArr）
        this.ImageProcessGui := ""
        this._textBuilder := ""

        this.DLVariableArr := []
        this.ImageVariArr := []
        this.ColorArr := []
        this.TextArr := []
        this.SimilarArr := []
        this.WinInfoArr := []
        this.CountTogArr := ["SearchIntervalHost"]
        this.MouseSpeedArr := ["SpeedTipCon", "SpeedCon"]
        this.MouseClickArr := ["ClickCountCon"]

        this.AreaPreview := ScreenAreaPreview()
        this.PreviewFollowTimer := 0
        this.PreviewFollowing := false
        this.PreviewShowing := false
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)
        if (!XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
    }

    _BuildAndShow() {
        global MySoftData
        this._windowToken += 1
        this._closed := false
        title := this.ParentTile GetLang("搜索Combo编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()
        labelWidth := CmdEditorForm.LabelWidth()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "Auto", "*", "44")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; 顶部信息按组换行，不再让备注和坐标互相遮挡。
        top := main.Add("WrapPanel").Name("ComboHeader").Grid_Row(1).Margin("10,4,10,4").Orientation("Horizontal")
        remarkGroup := top.Add("StackPanel").Orientation("Horizontal").Margin("0,0,16,4").VerticalAlignment("Center")
        CmdEditorForm.Label(remarkGroup, "备注").VerticalAlignment("Center")
        remarkGroup.Add("TextBox").Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}")
            .Width(CmdEditorForm.FieldWidth).Height(28).MinHeight(28).VerticalAlignment("Center")
            .FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for item in [["屏幕坐标", "MousePosCon", "0,0"], ["窗口坐标", "MouseWinPosCon", "0,0"], ["鼠标颜色", "MouseColorCon", "FFFFFF"]] {
            group := top.Add("StackPanel").Orientation("Horizontal").Margin("0,0,16,4").VerticalAlignment("Center")
            CmdEditorForm.Label(group, item[1]).VerticalAlignment("Center")
            group.Add("TextBlock").Name(item[2]).Text(item[3]).MinWidth(84).VerticalAlignment("Center")
                .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            if (item[2] == "MouseColorCon")
                group.Add("Border").Name("MouseColorTipCon").Width(20).Height(20).Background("#FF0000")
                    .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").VerticalAlignment("Center").Margin("6,0,0,0")
        }

        ; === 主体两列 ===
        body := main.Add("Grid").Name("ComboBody").Grid_Row(2).Margin("10,2,10,0")
        body.Cols("Auto", "*")
        body.InjectResources(this._ThemedScrollXaml())

        ; ---- 右列：目标列表（ListBox + 动态注入目标卡片） ----
        targetHost := body.Add("Grid").Grid_Column(1).Margin("8,0,0,0")
        lbStyle := '<Style TargetType="ListBoxItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Background" Value="Transparent"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border Background="Transparent" BorderThickness="0" SnapsToDevicePixels="True"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/></Border></ControlTemplate></Setter.Value></Setter></Style>'
        targetHost.Add("ListBox").Name("TargetList")
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Padding("0,2,2,2")
            .VirtualizingPanel_IsVirtualizing("False")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled").ScrollViewer_VerticalScrollBarVisibility("Visible")
            .InjectResources(lbStyle)

        ; ---- 左列：整体设置（滚动） ----
        settingsScroll := body.Add("ScrollViewer").Grid_Column(0).Name("ComboSettingsScroll")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        settingsPanel := settingsScroll.Add("StackPanel").Width(labelWidth * XAMLHost.GetUiScale() + CmdEditorForm.FieldWidth).Margin("0,0,0,0")

        ; 搜索类型与目标窗口由所有目标共用。
        locationRow := settingsPanel.Add("Grid").Margin("0,2,0,0").Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(locationRow, "搜索类型").VerticalAlignment("Center")
        location := locationRow.Add("ComboBox").Name("SearchLocationCon").Grid_Column(1).Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
        for name in GetLangArr(["屏幕", "窗口"])
            location.Add("ComboBoxItem").Content(name)
        winRow := settingsPanel.Add("Grid").Name("WinInfoPanel").Margin("0,8,0,0").Visibility("Collapsed")
            .Cols(labelWidth, "*", 8, 28)
        CmdEditorForm.Label(winRow, "目标窗口").VerticalAlignment("Center")
        CmdEditorForm.WindowBindingCombo(winRow, "WinInfoCon").Grid_Column(1).Height(28).MinHeight(28)
            .FontSize(CmdEditorForm.FontSize())
        winRow.Add("Button").Name("BtnWinEdit").Grid_Column(3).Width(28).Height(28).MinHeight(28).Padding("0")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(CmdEditorForm.FontSize()).Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑目标窗口")).Background("{DynamicResource BgColor}").Cursor("Hand").InjectResources(XamlFluentButtonStyle())

        ; 满足个数
        scRow := settingsPanel.Add("Grid").Margin("0,8,0,0").Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(scRow, "满足个数").ToolTip(GetLang("找到至少这么多个目标，就算搜索成功。")).VerticalAlignment("Center")
        scRow.Add("ComboBox").Name("SatisfyCountCon").Grid_Column(1).Height(28).MinHeight(28).IsEditable("True")

        ; 搜索次数 + 每次间隔（单位由悬停提示说明）
        sr := settingsPanel.Add("Grid").Margin("0,8,0,0")
        sr.Cols(labelWidth, "*", 8, "*")
        CmdEditorForm.Label(sr, "搜索次数").Grid_Column(0).ToolTip(GetLang("左侧设置尝试次数，右侧设置重试前等待的毫秒数。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sr.Add("ComboBox").Grid_Column(1).Name("SearchCountCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .IsEditable("True").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        intervalHost := sr.Add("Grid").Grid_Column(3).Name("SearchIntervalHost").ToolTip(GetLang("每次间隔：两次搜索之间等待的毫秒数，仅在继续搜索时生效。"))
        intervalHost.Add("TextBox").Name("SearchIntervalCon").ToolTip(GetLang("每次间隔：两次搜索之间等待的毫秒数，仅在继续搜索时生效。")).Style("{StaticResource RmtSingleLineTextBox}").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 鼠标动作
        ma := settingsPanel.Add("Grid").Margin("0,8,0,0")
        ma.Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(ma, "鼠标动作").Grid_Column(0).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        mac := ma.Add("ComboBox").Grid_Column(1).Name("MouseActionTypeCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.SearchMouseActionItemStyle(mac, true)
        for t in GetLangArr(CmdEnumSearchMouseActItems(true))
            mac.Add("ComboBoxItem").Content(t)

        ms := settingsPanel.Add("Grid").Margin("0,8,0,0")
        ms.Cols(labelWidth, "*", 8, "*")
        CmdEditorForm.Label(ms, "移动速度").Grid_Column(0).Name("SpeedTipCon").ToolTip(GetLang("左侧填写移动速度，右侧填写点击次数。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        ms.Add("TextBox").Grid_Column(1).Name("SpeedCon").Style("{StaticResource RmtSingleLineTextBox}").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
        ms.Add("TextBox").Grid_Column(3).Name("ClickCountCon").ToolTip(GetLang("鼠标点击次数")).Style("{StaticResource RmtSingleLineTextBox}").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 找到 / 未找到（编辑按钮叠在输入框右上角）
        settingsPanel.Add("TextBlock").Text(GetLang("找到后执行（可选）")).Margin("0,10,0,0")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        foundHost := settingsPanel.Add("Grid").Margin("0,2,0,0")
        foundHost.Add("TextBox").Name("TrueMacroCon").Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").Height(86).MinHeight(86)
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        foundHost.Add("Button").Name("BtnEditFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        settingsPanel.Add("TextBlock").Name("FalseMacroTipCon").Text(GetLang("未找到后执行（可选）")).Margin("0,6,0,0")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        missArea := settingsPanel.Add("Grid").Name("FalseMacroHost").Margin("0,2,0,0")
        missHost := CmdEditorForm.SearchMissEditor(missArea, 86)
        missHost.Add("TextBox").Name("FalseMacroCon").Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").Height(86).MinHeight(86)
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        missHost.Add("Button").Name("BtnEditUnFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 与搜索Pro一致：填写变量即保存，留空则不保存。
        resCol := settingsPanel.Add("Grid").Margin("0,10,0,0").Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(resCol, "搜索结果").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}")
            .ToolTip(GetLang("找到时保存 1，未找到时保存 0；留空则不保存。"))
        this._AddSaveCombo(resCol, "ResultSaveNameCon", 1)
        ; === 底部按钮 ===
        btnRow := main.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnSure", "4,0")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, Max(1100, 600 + 400 * XAMLHost.GetUiScale()), this.OwnerHwnd, Map("MinWidth", Max(1000, 600 + 400 * XAMLHost.GetUiScale()), "Height", 680, "SizeToContent", ""))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10036, "#指令手册/搜索Combo", (*) => this.TriggerMacro(), "!l"
            , (*) => this.OnClickTargeterBtn(), (*) => this.OnF1()
            , (*) => this.OnScreenShotBtnClick(this._CurTarget()), (*) => this.SureColor())
        this.ui.BatchUpdate(CmdEditorF1Updates("area"))
        this.ui.OnEvent("SearchLocationCon", "SelectionChanged", ObjBindMethod(this, "OnSearchLocationChanged"))
        this.ui.OnEvent("WinInfoCon", "TextChanged", ObjBindMethod(this, "OnSharedWindowChanged"))
        this.ui.OnEvent("BtnWinEdit", "Click", ObjBindMethod(this, "OnClickWinEditBtn"))
        this.ui.OnEvent("TargetList", "SelectionChanged", ObjBindMethod(this, "OnTargetSelected"))
        this.ui.OnEvent("SatisfyCountCon", "TextChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("SearchCountCon", "TextChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("SearchIntervalCon", "TextChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("MouseActionTypeCon", "SelectionChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("SpeedCon", "TextChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("ClickCountCon", "TextChanged", ObjBindMethod(this, "OnOverallChange"))
        this.ui.OnEvent("BtnEditFoundMacro", "Click", ObjBindMethod(this, "OnEditFoundMacroBtnClick"))
        this.ui.OnEvent("BtnEditUnFoundMacro", "Click", ObjBindMethod(this, "OnEditUnFoundMacroBtnClick"))
        this.ui.OnEvent("BtnSure", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    _AddSaveCombo(parent, name, column) {
        combo := parent.Add("ComboBox").Name(name).Grid_Column(column).Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).IsEditable("True")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        recommended := "Res"
        CmdEditorForm.OutputVariablePlaceholder(parent, name, recommended, column)
        return combo
    }

    ; ---------------- 数据读写辅助 ----------------

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        ui := this.ui
        if (!IsObject(ui))
            return
        updates := [{ControlName: comboName, PropertyName: "ClearItems", Value: ""}]
        for it in items {
            if (it != "")
                updates.Push({ControlName: comboName, PropertyName: "AddItem", Value: it})
        }
        updates.Push({ControlName: comboName, PropertyName: "Text", Value: text})
        if (this.ui == ui)
            ui.BatchUpdate(updates)
    }

    ; 目标控件名前缀
    _TN(n, base) {
        return "Tgt_" n "_" base
    }

    _ThemedScrollXaml() {
        thumb := '<ControlTemplate x:Key="RmtSbThumb" TargetType="Thumb">'
            . '<Border x:Name="bd" Background="{DynamicResource ControlBorder}" CornerRadius="3" Opacity="0.85" Margin="1"/>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="bd" Property="Background" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="bd" Property="Opacity" Value="1"/>'
            . '</Trigger></ControlTemplate.Triggers></ControlTemplate>'
        sbV := '<Style x:Key="RmtSbVertical" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="true">'
            . '<Track.Thumb><Thumb Template="{StaticResource RmtSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
        sbH := '<Style x:Key="RmtSbHorizontal" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Height" Value="8"/><Setter Property="MinHeight" Value="0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="false">'
            . '<Track.Thumb><Thumb Template="{StaticResource RmtSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
        sv := '<Style TargetType="ScrollViewer"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer"><Grid>'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>'
            . '<ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Grid.Column="0" Grid.Row="0" Margin="{TemplateBinding Padding}" Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" CanContentScroll="{TemplateBinding CanContentScroll}"/>'
            . '<ScrollBar x:Name="PART_VerticalScrollBar" Width="8" MinWidth="0" Grid.Column="1" Grid.Row="0" Value="{TemplateBinding VerticalOffset}" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}" Style="{StaticResource RmtSbVertical}"/>'
            . '<ScrollBar x:Name="PART_HorizontalScrollBar" Height="8" MinHeight="0" Orientation="Horizontal" Grid.Column="0" Grid.Row="1" Value="{TemplateBinding HorizontalOffset}" Maximum="{TemplateBinding ScrollableWidth}" ViewportSize="{TemplateBinding ViewportWidth}" Visibility="{TemplateBinding ComputedHorizontalScrollBarVisibility}" Style="{StaticResource RmtSbHorizontal}"/>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
        return thumb sbV sbH sv
    }

    _ThemeHoverBtnStyle() {
        return '<Button.Style><Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="bd" Property="Background" Value="{DynamicResource EditHoverBg}"/>'
            . '<Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource EditHoverStroke}"/>'
            . '</Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></Button.Style>'
    }

    _AreaComboXml(name, row, col) {
        return '<ComboBox Name="' name '" Grid.Row="' row '" Grid.Column="' col '" MinWidth="64" Height="28" MinHeight="28"'
            . ' HorizontalAlignment="Stretch" VerticalAlignment="Center" VerticalContentAlignment="Center" FontSize="' XAMLHost.FontSize() '"'
            . ' IsEditable="True" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
    }

    _ToggleInt(v) {
        return (v == 1 || v == "1" || v == true || v == "True") ? 1 : 0
    }

    _SetImage(n, path) {
        if (!IsObject(this.ui))
            return
        this.ui.Update(this._TN(n, "Image"), "Source", path != "" ? RmtPaths.ImageSource(path) : "")
    }

    SetConArrState(ConArr, isEnabled, state) {
        prop := isEnabled ? "IsEnabled" : "Visibility"
        val := isEnabled ? (state ? "True" : "False") : (state ? "Visible" : "Collapsed")
        for name in ConArr
            this.ui.Update(name, prop, val)
    }

    ; 动态注入控件的事件绑定（AddXamlItem 之后调用；清旧回调再挂，幂等）
    _Bind(name, evt, cb) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(evt))
            this.ui.events[name][evt] := []
        this.ui.OnEvent(name, evt, cb)
        this.ui.BindEventBatched(name, evt)
    }

    ; ---------------- 目标列表（§15.1 多目标） ----------------

    ; 目标卡片 XAML（固定行高，各搜索类型卡片等高；删除按钮叠在右上角）
    _TargetCardXml(n, t) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        typeItems := ""
        for tt in GetLangArr(["图片", "颜色", "文本"])
            typeItems .= '<ComboBoxItem Content="' tt '"/>'
        delIcon := Chr(0xE74D)

        lastN := this.TargetList.Length
        fs := XAMLHost.FontSize()
        xaml := '<ListBoxItem ' ns ' Tag="' n '">'
            . '<ListBoxItem.Resources><Style x:Key="ColorMatchSwitch" TargetType="CheckBox"><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Border x:Name="Track" Width="42" Height="24" CornerRadius="12" Background="{DynamicResource ControlBorder}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><Grid><TextBlock x:Name="OffGlyph" Text="×" FontSize="15" FontWeight="Bold" Foreground="{DynamicResource TextSub}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,7,1"/><Ellipse x:Name="Thumb" Width="18" Height="18" Fill="{DynamicResource ControlBg}" HorizontalAlignment="Left" Margin="2"/></Grid></Border><ContentPresenter Grid.Column="1" VerticalAlignment="Center"/></Grid><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="OffGlyph" Property="Visibility" Value="Collapsed"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></ListBoxItem.Resources>'
            . '<Border Margin="0,1,0,1" Padding="8,6,8,6" BorderThickness="1" CornerRadius="4">'
            . '<Border.Style><Style TargetType="Border">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource InputStroke}"/>'
            . '<Style.Triggers><DataTrigger Binding="{Binding IsSelected, RelativeSource={RelativeSource AncestorType={x:Type ListBoxItem}}}" Value="True">'
            . '<Setter Property="Background" Value="{DynamicResource TabSelBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</DataTrigger></Style.Triggers></Style></Border.Style>'
            . '<Grid>'
            . '<Grid>'
            . '<Grid.RowDefinitions>'
            . '<RowDefinition Height="28"/>'
            . '<RowDefinition Height="32"/>'
            . '<RowDefinition Height="64"/>'
            . '<RowDefinition Height="32"/>'
            . '</Grid.RowDefinitions>'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="' CmdEditorForm.LabelWidth() '"/>'
            . '<ColumnDefinition Width="0"/>'
            . '<ColumnDefinition Width="*"/>'
            . '<ColumnDefinition Width="8"/>'
            . '<ColumnDefinition Width="80"/>'
            . '</Grid.ColumnDefinitions>'
            . '<Grid Grid.Row="0" Grid.ColumnSpan="5" Margin="0,0,78,0">'
            . '<TextBlock Text="' n '." FontWeight="SemiBold" VerticalAlignment="Center" HorizontalAlignment="Left" Foreground="{DynamicResource TextMain}" FontSize="' fs '"/>'
            . '</Grid>'
            . CmdEditorForm.LabelXaml("搜索目标", {Grid_Row: 1, Grid_Column: 0, FontSize: fs})
            . '<Grid Grid.Row="1" Grid.Column="2" HorizontalAlignment="Stretch">'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="140"/><ColumnDefinition Width="8"/><ColumnDefinition Width="' CmdEditorForm.LabelWidth() '"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<ComboBox Name="' this._TN(n, "Type") '" Grid.Column="0" Height="28" MinHeight="28" HorizontalAlignment="Stretch" VerticalAlignment="Center" VerticalContentAlignment="Center" FontSize="' fs '">' typeItems '</ComboBox>'
            . CmdEditorForm.LabelXaml("备注", {Grid_Column: 2, FontSize: fs})
            . '<TextBox Name="' this._TN(n, "Remark") '" Grid.Column="3" Style="{StaticResource RmtSingleLineTextBox}" Height="28" MinHeight="28" VerticalAlignment="Center" FontSize="' fs '"'
            . ' Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '</Grid>'
            . '<Button Name="' this._TN(n, "PreviewBtn") '" Grid.Row="2" Grid.Column="0"'
            . ' Width="Auto" Margin="-7,0,4,0" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" Cursor="Hand" Focusable="False"'
            . ' Tag="0" ToolTip="' GetLang("搜索范围") '"'
            . ' HorizontalContentAlignment="Left" VerticalContentAlignment="Stretch"'
            . ' Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<Button.Style>' ScreenAreaPreview.ButtonStyle(true) '</Button.Style>'
            . '<Grid HorizontalAlignment="Stretch" VerticalAlignment="Stretch">'
            . '<Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            . CmdEditorForm.LabelXaml("起始坐标", {Grid_Row: 0, FontSize: fs, IsHitTestVisible: "False"})
            . CmdEditorForm.LabelXaml("终止坐标", {Grid_Row: 1, FontSize: fs, IsHitTestVisible: "False"})
            . '</Grid></Button>'
            . '<Grid Grid.Row="2" Grid.Column="2" HorizontalAlignment="Stretch">'
            . '<Grid.RowDefinitions><RowDefinition Height="32"/><RowDefinition Height="32"/></Grid.RowDefinitions>'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/>'
            . '<ColumnDefinition Width="8"/><ColumnDefinition Width="' CmdEditorForm.LabelWidth() '"/><ColumnDefinition Width="0"/><ColumnDefinition Width="90"/>'
            . '</Grid.ColumnDefinitions>'
            . this._AreaComboXml(this._TN(n, "StartPosX"), 0, 0)
            . this._AreaComboXml(this._TN(n, "StartPosY"), 0, 2)
            . this._AreaComboXml(this._TN(n, "EndPosX"), 1, 0)
            . this._AreaComboXml(this._TN(n, "EndPosY"), 1, 2)
            . CmdEditorForm.LabelXaml("相似度(%)", {Name: this._TN(n, "SimilarRow"), Grid_Row: 0, Grid_Column: 4, FontSize: fs, HorizontalAlignment: "Right", ToolTip: GetLang("百分比（0～100），越高匹配要求越严格。")})
            . '<TextBox Name="' this._TN(n, "Similar") '" Grid.Row="0" Grid.Column="6" Style="{StaticResource RmtSingleLineTextBox}" Height="28" MinHeight="28" Width="90"'
            . ' HorizontalAlignment="Stretch" VerticalContentAlignment="Center" Padding="2,0" TextAlignment="Center" FontSize="' fs '"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<StackPanel Name="' this._TN(n, "ColorMatchHost") '" Grid.Row="1" Grid.Column="4" Grid.ColumnSpan="3" Orientation="Horizontal" VerticalAlignment="Center">'
            . CmdEditorForm.LabelXaml(GetLang("颜色匹配"), {Margin: "0,0,6,0"})
            . '<CheckBox Name="' this._TN(n, "ColorMatch") '" Style="{StaticResource ColorMatchSwitch}" IsChecked="False" VerticalAlignment="Center"/>'
            . '</StackPanel>'
            . '</Grid>'
            . '<Grid Grid.Row="2" Grid.Column="4"><Grid.RowDefinitions><RowDefinition Height="32"/><RowDefinition Height="32"/></Grid.RowDefinitions>'
            . '<Grid Grid.Row="1" Height="28" MinHeight="28" VerticalAlignment="Center"><Canvas ClipToBounds="False">'
            . '<Grid Name="' this._TN(n, "ImagePreviewHost") '" Width="80" Height="80" Canvas.Right="0" Canvas.Bottom="0">'
            . '<Border Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<Image Name="' this._TN(n, "Image") '" Stretch="Uniform" HorizontalAlignment="Stretch" VerticalAlignment="Stretch"/></Border>'
            . '<TextBlock Name="' this._TN(n, "MatchBadge") '" VerticalAlignment="Bottom" HorizontalAlignment="Left" Background="#CC171B22" Foreground="White" Padding="3,1" FontSize="10" Margin="2" Visibility="Collapsed" IsHitTestVisible="False"/>'
            . '<Button Name="' this._TN(n, "ProcessBtn") '" Width="24" Height="24" MinHeight="24" Padding="0" Margin="2"'
            . ' VerticalAlignment="Top" HorizontalAlignment="Right" Cursor="Hand" FontSize="15"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Content="' Chr(0xE70F) '" ToolTip="' GetLang("图片编辑") '"'
            . ' Foreground="{DynamicResource TextMain}" Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . this._ThemeHoverBtnStyle()
            . '</Button></Grid></Canvas></Grid></Grid>'
            . CmdEditorForm.LabelXaml("图片路径", {Name: this._TN(n, "ImagePathTip"), Grid_Row: 3, Grid_Column: 0, FontSize: fs})
            . '<Grid Name="' this._TN(n, "ImagePathRow") '" Grid.Row="3" Grid.Column="2" Grid.ColumnSpan="3" HorizontalAlignment="Stretch">'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="28"/><ColumnDefinition Width="8"/><ColumnDefinition Width="28"/>'
            . '</Grid.ColumnDefinitions>'
            . '<ComboBox Name="' this._TN(n, "ImagePath") '" Grid.Column="0" Height="28" MinHeight="28" VerticalAlignment="Center" HorizontalAlignment="Stretch" IsEditable="True" FontSize="' fs '"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<Button Name="' this._TN(n, "ImageSelectBtn") '" Grid.Column="2" Width="28" Height="28" MinHeight="28" Padding="0" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' fs '" Content="' Chr(0xE8E5) '"'
            . ' ToolTip="' GetLang("选择图片") '" Foreground="{DynamicResource TextMain}"'
            . ' Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<Button Name="' this._TN(n, "ImageClearBtn") '" Grid.Column="4" Width="28" Height="28" MinHeight="28" Padding="0" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' fs '" Content="' Chr(0xE74D) '"'
            . ' ToolTip="' GetLang("清除") '" Foreground="{DynamicResource ErrorColor}"'
            . ' Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '</Grid>'
            . CmdEditorForm.LabelXaml("搜索颜色", {Name: this._TN(n, "ColorTipLabel"), Grid_Row: 3, Grid_Column: 0, FontSize: fs})
            . '<Grid Name="' this._TN(n, "ColorRow") '" Grid.Row="3" Grid.Column="2" HorizontalAlignment="Left">'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="90"/><ColumnDefinition Width="8"/><ColumnDefinition Width="20"/>'
            . '</Grid.ColumnDefinitions>'
            . '<ComboBox Name="' this._TN(n, "Color") '" Grid.Column="0" Height="28" MinHeight="28" HorizontalAlignment="Stretch" VerticalAlignment="Center" VerticalContentAlignment="Center" FontSize="' fs '" IsEditable="True"/>'
            . '<Border Name="' this._TN(n, "ColorTip") '" Grid.Column="2" Width="20" Height="20" Background="#FF0000" VerticalAlignment="Center"/>'
            . '</Grid>'
            . CmdEditorForm.LabelXaml("搜索文本", {Name: this._TN(n, "TextTipLabel"), Grid_Row: 3, Grid_Column: 0, FontSize: fs, Foreground: "{DynamicResource TextSub}"})
            . '<Grid Name="' this._TN(n, "TextRow") '" Grid.Row="3" Grid.Column="2" Grid.ColumnSpan="3">'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="28"/></Grid.ColumnDefinitions>'
            . '<ComboBox Name="' this._TN(n, "Text") '" Grid.Column="0" Height="28" MinHeight="28" HorizontalAlignment="Stretch" VerticalAlignment="Center" VerticalContentAlignment="Center" FontSize="' fs '" IsEditable="True"/>'
            . '<Button Name="' this._TN(n, "TextEditBtn") '" Grid.Column="2" Width="28" Height="28" MinHeight="28" Padding="0" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Content="' Chr(0xE70F) '" ToolTip="' GetLang("文本构造") '"'
            . ' Foreground="{DynamicResource TextMain}" Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . this._ThemeHoverBtnStyle()
            . '</Button></Grid>'
            . '</Grid>'
            . '<StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,2,1,0">'
        if (n > 1)
            xaml .= this._OverlayIconBtnXml(this._TN(n, "UpBtn"), Chr(0xE74A), GetLang("上移"), "0,0,4,0")
        if (n < lastN)
            xaml .= this._OverlayIconBtnXml(this._TN(n, "DownBtn"), Chr(0xE74B), GetLang("下移"), "0,0,4,0")
        xaml .= this._OverlayIconBtnXml(this._TN(n, "DelBtn"), delIcon, GetLang("删除目标"), "0")
            . '</StackPanel>'
            . '</Grid></Border></ListBoxItem>'
        return xaml
    }

    _OverlayIconBtnXml(name, icon, tip, margin) {
        return '<Button Name="' name '" Width="22" Height="22" MinHeight="22" Padding="0" Margin="' margin '" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' XAMLHost.FontSize() '" Content="' icon '"'
            . ' ToolTip="' tip '" Foreground="{DynamicResource TextMain}" UseLayoutRounding="True" SnapsToDevicePixels="True"'
            . ' Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<Button.Style><Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"'
            . ' BorderThickness="1" CornerRadius="3" SnapsToDevicePixels="True" UseLayoutRounding="True">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="bd" Property="Background" Value="{DynamicResource EditHoverBg}"/>'
            . '<Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource EditHoverStroke}"/>'
            . '</Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></Button.Style>'
            . '</Button>'
    }

    _AddTargetItemXml() {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        addIcon := Chr(0xE710)
        return '<ListBoxItem ' ns ' Tag="add" Focusable="False">'
            . '<Button Name="BtnAddTarget" Width="28" Height="28" MinHeight="28" Margin="0,6,0,8"'
            . ' HorizontalAlignment="Center" VerticalAlignment="Center" Cursor="Hand" Padding="0"'
            . ' ToolTip="' GetLang("添加") '"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' XAMLHost.FontSize() '" Content="' addIcon '"'
            . ' Foreground="{DynamicResource TextMain}" Background="{DynamicResource BgColor}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . this._ThemeHoverBtnStyle()
            . '</Button>'
            . '</ListBoxItem>'
    }

    ; 重建目标列表：ClearItems + 注入全部卡片 + 绑定事件 + 填值
    _RebuildTargetList() {
        this._CloseTextBuilder()
        this._CloseImageEditor()
        if (!IsObject(this.ui))
            return
        batch := []
        batch.Push({ControlName: "TargetList", PropertyName: "ClearItems", Value: ""})
        loop this.TargetList.Length
            batch.Push({ControlName: "TargetList", PropertyName: "AddXamlItem", Value: this._TargetCardXml(A_Index, this.TargetList[A_Index])})
        batch.Push({ControlName: "TargetList", PropertyName: "AddXamlItem", Value: this._AddTargetItemXml()})
        this.ui.BatchUpdate(batch)
        ; 先填值再绑定，避免初始化触发类型和图片路径的变更回调。
        loop this.TargetList.Length
            this._FillTargetCard(A_Index)
        loop this.TargetList.Length
            this._BindTargetCard(A_Index)
        this._Bind("BtnAddTarget", "Click", ObjBindMethod(this, "OnAddTarget"))
        this.ui.Update("TargetList", "SelectedIndex", String(this.CurTarget - 1))
        this._ApplyAreaPreviewChrome()
    }

    _BindTargetCard(n) {
        this._Bind(this._TN(n, "TextEditBtn"), "Click", ObjBindMethod(this, "OnEditSearchText", n))
        this._Bind(this._TN(n, "Type"), "SelectionChanged", ObjBindMethod(this, "OnTargetTypeChanged", n))
        this._Bind(this._TN(n, "DelBtn"), "Click", ObjBindMethod(this, "OnDelTarget", n))
        if (n > 1)
            this._Bind(this._TN(n, "UpBtn"), "Click", ObjBindMethod(this, "OnMoveTarget", n, -1))
        if (n < this.TargetList.Length)
            this._Bind(this._TN(n, "DownBtn"), "Click", ObjBindMethod(this, "OnMoveTarget", n, 1))
        this._Bind(this._TN(n, "PreviewBtn"), "Click", ObjBindMethod(this, "OnClickPreviewArea", n))
        this._Bind(this._TN(n, "StartPosX"), "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this._Bind(this._TN(n, "StartPosY"), "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this._Bind(this._TN(n, "EndPosX"), "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this._Bind(this._TN(n, "EndPosY"), "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this._Bind(this._TN(n, "ImageSelectBtn"), "Click", ObjBindMethod(this, "OnClickSetPicBtn", n))
        this._Bind(this._TN(n, "ImageClearBtn"), "Click", ObjBindMethod(this, "OnClickClearPicBtn", n))
        this._Bind(this._TN(n, "ImagePath"), "TextChanged", ObjBindMethod(this, "OnImagePathChanged", n))
        this._Bind(this._TN(n, "ProcessBtn"), "Click", ObjBindMethod(this, "OnClickImageEditorBtn", n))
    }

    _SyncProcessBtn(n) {
        if (!IsObject(this.ui) || n > this.TargetList.Length)
            return
        t := this.TargetList[n]
        points := ObjHasOwnProp(t, "MultiPointData") && IsObject(t.MultiPointData) ? t.MultiPointData : []
        matchMode := SearchMatchMode(t)
        on := matchMode == "super"
            || (matchMode == "multi" && points.Length >= 1)
        btn := this._TN(n, "ProcessBtn")
        badge := ToolImageGui.MatchBadge(points.Length, SearchSuperMultiPointSeedData(t).Length, matchMode)
        try this.ui.Update(this._TN(n, "MatchBadge"), "Text", badge)
        try this.ui.Update(this._TN(n, "MatchBadge"), "Visibility", badge != "" && !this.IsAll ? "Visible" : "Collapsed")
        try this.ui.Update(btn, "Tag", on ? "1" : "0")
        try this.ui.Update(btn, "ToolTip", on
            ? GetLang("图片编辑") "`n" (matchMode == "super"
                ? Format(GetLang("超多点找图：{} 个基准色，容差 {}")
                    , SearchSuperMultiPointSeedData(t).Length
                    , ObjHasOwnProp(t, "SuperMultiPointTolerance") ? t.SuperMultiPointTolerance : 8)
                : Format(GetLang("多点找色：{} 个点"), points.Length))
            : GetLang("图片编辑"))
        if (on) {
            try this.ui.Update(btn, "Background", "{DynamicResource ActionBg}")
            try this.ui.Update(btn, "BorderBrush", "{DynamicResource ActionStroke}")
            try this.ui.Update(btn, "Foreground", "{DynamicResource ActionText}")
        } else {
            try this.ui.Update(btn, "Background", "{DynamicResource BgColor}")
            try this.ui.Update(btn, "BorderBrush", "{DynamicResource ControlBorder}")
            try this.ui.Update(btn, "Foreground", "{DynamicResource TextMain}")
        }
    }

    _CloseTextBuilder() {
        if (IsObject(this._textBuilder))
            this._textBuilder._CloseWindow()
        this._textBuilder := ""
    }

    OnEditSearchText(n, *) {
        if (!IsObject(this.ui) || n < 1 || n > this.TargetList.Length)
            return
        this._SelectTarget(n)
        this._CloseTextBuilder()
        owner := this.ui
        builder := this._textBuilder := CharVarEditGui()
        builder.OwnerHwnd := this.Hwnd()
        builder.ParentTile := this.ParentTile
        builder.SureBtnAction := (text) => this.ui == owner ? this.ui.Update(this._TN(n, "Text"), "Text", text) : ""
        builder.ShowGui(this.ui.Query(this._TN(n, "Text")))
    }

    _CloseImageEditor() {
        if (IsObject(this.ImageProcessGui) && IsObject(this.ImageProcessGui.ui)) {
            ui := this.ImageProcessGui.ui
            this.ImageProcessGui.OnWindowClosing()
            try ui.Update("Window", "Close", "")
        }
        this.ImageProcessGui := ""
    }

    OnClickImageEditorBtn(n, *) {
        if (!IsObject(this.ui) || n < 1 || n > this.TargetList.Length)
            return
        if (IsObject(this.ImageProcessGui) && IsObject(this.ImageProcessGui.ui)) {
            try WinActivate("ahk_id " this.ImageProcessGui.ui.wpfHwnd)
            return
        }
        this._SelectTarget(n)
        path := String(this.ui.Query(this._TN(n, "ImagePath")))
        if (!FileExist(path))
            path := ""
        t := this.TargetList[n]
        points := path != "" && t.HasOwnProp("MultiPointData") ? t.MultiPointData : []
        seeds := path != "" && t.HasOwnProp("MultiPointSeedData") ? t.MultiPointSeedData : []
        tol := path != "" && t.HasOwnProp("MultiPointTolerance") ? t.MultiPointTolerance : 8
        mode := path != "" ? SearchMatchMode(t) : ""
        this.ImageProcessGui := ToolImageGui.ShowSearch(this.Hwnd(), path, points, seeds, tol, mode
            , ObjBindMethod(this, "OnSearchImageEdited", this._windowToken, t, n), !this.IsAll, path != "" ? t : "")
    }

    OnSearchImageEdited(windowToken, target, n, path, points, seeds, tolerance, mode, superSeeds := "", superTol := 8, ignoreData := "") {
        if (this._closed || !IsObject(this.ui) || windowToken != this._windowToken
            || n > this.TargetList.Length || this.TargetList[n] != target)
            return
        StoreVariableInput(target, "SearchImagePath", path)
        target.MultiPointData := IsObject(points) ? points.Clone() : []
        target.MultiPointSeedData := IsObject(seeds) ? seeds.Clone() : []
        target.SuperMultiPointSeedData := IsObject(superSeeds) ? superSeeds.Clone() : []
        target.SuperMultiPointIgnoreData := String(ignoreData)
        target.MultiPointTolerance := tolerance
        target.SuperMultiPointTolerance := superTol
        target.MultiPointMode := mode
        this.ui.Update(this._TN(n, "ImagePath"), "Text", path)
        this._SetImage(n, path)
        this._SyncProcessBtn(n)
    }

    _ReleaseImage(n) {
        if (!IsObject(this.ui))
            return
        try this.ui.Update(this._TN(n, "Image"), "Source", "")
        Sleep 40
    }

    _FillTargetCard(n) {
        if (!IsObject(this.ui) || n > this.TargetList.Length)
            return
        t := this.TargetList[n]
        ; 重建时直接使用保存的值，避免逐卡同步查询刚写入的控件。
        kind := Mod(CmdEnumIndex(t.SearchType ? t.SearchType : "屏幕图片", CmdEnumSearchNames()), 3)
        this.ui.Update(this._TN(n, "Type"), "SelectedIndex", String(kind))
        this.ui.Update(this._TN(n, "Remark"), "Text", ObjHasOwnProp(t, "Remark") ? t.Remark : "")
        this._SetTargetCoordinates(n, t)
        this._SyncProcessBtn(n)
        this._SetImage(n, t.SearchImagePath)
        this._SetCombo(this._TN(n, "ImagePath"), GetGuiVarReferences("customText"), VariableInputText(t.SearchImagePath, true))
        this._SetCombo(this._TN(n, "Color"), GetGuiVarReferences("color"), VariableInputText(t.SearchColor, true))
        hex := SearchColorHex(t.SearchColor)
        isHex := RegExMatch(hex, "i)^[0-9a-f]{6}$")
        this.ui.Update(this._TN(n, "ColorTip"), "Visibility", isHex ? "Visible" : "Collapsed")
        if (isHex)
            this.ui.Update(this._TN(n, "ColorTip"), "Background", "#" hex)
        this._SetCombo(this._TN(n, "Text"), GetGuiVarReferences("text"), VariableInputText(t.SearchText, true))
        this.ui.Update(this._TN(n, "Similar"), "Text", t.Similar)
        this.ui.Update(this._TN(n, "ColorMatch"), "IsChecked", SearchColorMatchOn(t) ? "True" : "False")
        this._ApplyTargetKind(n, kind)
    }

    ; 当前选中目标
    _CurTarget() {
        if (this.CurTarget < 1 || this.CurTarget > this.TargetList.Length)
            this.CurTarget := 1
        return this.CurTarget
    }

    ; 卡片内的按钮会截获点击，主动同步列表高亮和标题栏操作目标。
    _SelectTarget(n) {
        if (this.CurTarget == n)
            return
        this.CurTarget := n
        this.ui.Update("TargetList", "SelectedIndex", String(n - 1))
    }

    OnTargetSelected(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        idx := this.ui.Query("TargetList>SelectedIndex")
        if (!IsNumber(idx) || Integer(idx) < 0)
            return
        idx := Integer(idx)
        if (idx >= this.TargetList.Length) {
            this.ui.Update("TargetList", "SelectedIndex", String(this._CurTarget() - 1))
            return
        }
        this.CurTarget := idx + 1
        this._ApplyAreaPreviewChrome()
        this.RefreshPreviewArea()
    }

    OnAddTarget(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        if (!this._ConfirmImageEditor())
            return
        if (!this.SaveSearchData())
            return
        ; SaveSearchData 重建了 Data.SearchTargetArr，重绑 TargetList 到新数组（元素值来自 UI 最新输入）
        this.TargetList := this.Data.SearchTargetArr
        last := this.TargetList[this.TargetList.Length]
        t := {
            SearchType: last.SearchType,
            WinInfo: last.WinInfo,
            SearchColor: last.SearchColor,
            SearchText: last.SearchText,
            SearchImagePath: last.SearchImagePath,
            Similar: last.Similar,
            OCRType: last.OCRType,
            OcrEngine: OcrEngineValue(last),
            SearchImageType: last.SearchImageType,
            ColorMatch: SearchColorMatchOn(last) ? 1 : 0,
            Adaptive: ObjHasOwnProp(last, "Adaptive") ? last.Adaptive : 0,
            MultiPointData: ObjHasOwnProp(last, "MultiPointData") && IsObject(last.MultiPointData) ? last.MultiPointData.Clone() : [],
            MultiPointSeedData: ObjHasOwnProp(last, "MultiPointSeedData") && IsObject(last.MultiPointSeedData) ? last.MultiPointSeedData.Clone() : [],
            SuperMultiPointSeedData: SearchSuperMultiPointSeedData(last).Clone(),
            SuperMultiPointIgnoreData: SearchSuperMultiPointIgnoreData(last),
            MultiPointTolerance: ObjHasOwnProp(last, "MultiPointTolerance") ? last.MultiPointTolerance : 8,
            SuperMultiPointTolerance: ObjHasOwnProp(last, "SuperMultiPointTolerance") ? last.SuperMultiPointTolerance : 8,
            MultiPointMode: SearchMatchMode(last),
            Remark: ObjHasOwnProp(last, "Remark") ? last.Remark : "",
            StartPosX: last.StartPosX, StartPosY: last.StartPosY,
            EndPosX: last.EndPosX, EndPosY: last.EndPosY
        }
        if (last.HasOwnProp("ExplicitVarRefs"))
            t.ExplicitVarRefs := last.ExplicitVarRefs
        this.TargetList.Push(t)
        this.CurTarget := this.TargetList.Length
        this._RebuildTargetList()
    }

    OnDelTarget(n, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        if (this.TargetList.Length <= 1) {
            RmtDialog.Info(GetLang("至少保留一个搜索目标"))
            return
        }
        if (!this._ConfirmImageEditor())
            return
        if (!this.SaveSearchData())
            return
        this.TargetList := this.Data.SearchTargetArr
        this.TargetList.RemoveAt(n)
        if (n < this.CurTarget)
            this.CurTarget -= 1
        else if (this.CurTarget > this.TargetList.Length)
            this.CurTarget := this.TargetList.Length
        this._RebuildTargetList()
    }

    OnMoveTarget(n, dir, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        newIdx := n + dir
        if (newIdx < 1 || newIdx > this.TargetList.Length)
            return
        if (!this._ConfirmImageEditor())
            return
        if (!this.SaveSearchData())
            return
        this.TargetList := this.Data.SearchTargetArr
        tmp := this.TargetList[n]
        this.TargetList[n] := this.TargetList[newIdx]
        this.TargetList[newIdx] := tmp
        this.CurTarget := newIdx
        this._RebuildTargetList()
    }

    ; 单目标类型切换：显隐该卡片区域
    OnTargetTypeChanged(n, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui) || n > this.TargetList.Length)
            return
        this._ApplyTargetKind(n, this._TargetKind(n))
        if (n == this.CurTarget)
            this.RefreshPreviewArea()
    }

    _SetTargetCoordinates(n, target := "") {
        tn := this._TN(n, "")
        fields := ["StartPosX", "StartPosY", "EndPosX", "EndPosY"]
        if !IsObject(target)
            values := this.ui.Query(tn "StartPosX", tn "StartPosY", tn "EndPosX", tn "EndPosY")
        for field in fields {
            items := GetGuiVarReferences(GuiCoordinateCategory(field, !this.SearchInWindow))
            value := IsObject(target) ? VariableNumberText(target.%field%) : values[tn field]
            this._SetCombo(tn field, items, value)
        }
    }

    _ApplyTargetKind(n, kind) {
        ui := this.ui
        tn := this._TN(n, "")
        isImage := kind == 0
        isColor := kind == 1
        isText := kind == 2
        ui.Update(tn "ImagePathTip", "Visibility", isImage ? "Visible" : "Hidden")
        ui.Update(tn "ImagePathRow", "Visibility", isImage ? "Visible" : "Hidden")
        ui.Update(tn "ImagePreviewHost", "Visibility", isImage ? "Visible" : "Hidden")
        ui.Update(tn "ProcessBtn", "Visibility", isImage ? "Visible" : "Hidden")
        ui.Update(tn "ColorTipLabel", "Visibility", isColor ? "Visible" : "Hidden")
        ui.Update(tn "ColorRow", "Visibility", isColor ? "Visible" : "Hidden")
        ui.Update(tn "TextTipLabel", "Visibility", isText ? "Visible" : "Hidden")
        ui.Update(tn "TextRow", "Visibility", isText ? "Visible" : "Hidden")
        ui.Update(tn "SimilarRow", "Visibility", isText ? "Hidden" : "Visible")
        ui.Update(tn "Similar", "Visibility", isText ? "Hidden" : "Visible")
        ui.Update(tn "ColorMatchHost", "Visibility", isImage && SearchImageDefaultType() == 1 ? "Visible" : "Collapsed")
    }

    _TargetType(n, values := "") {
        if (!IsObject(this.ui))
            return "屏幕图片"
        return CmdEnumFromIndex(this._TargetKind(n, values) + (this.SearchInWindow ? 3 : 0), CmdEnumSearchNames())
    }

    _TargetKind(n, values := "") {
        key := this._TN(n, "Type") ">SelectedIndex"
        v := IsObject(values) ? values[key] : this.ui.Query(key)
        if (!IsNumber(v) || v < 0 || v > 2)
            v := n <= this.TargetList.Length ? Mod(CmdEnumIndex(this.TargetList[n].SearchType, CmdEnumSearchNames()), 3) : 0
        return v
    }

    OnSearchLocationChanged(*) {
        if (!IsObject(this.ui))
            return
        selected := this.ui.Query("SearchLocationCon>SelectedIndex")
        if (!IsNumber(selected) || selected < 0)
            return
        this.SearchInWindow := selected == 1
        this.ui.Update("WinInfoPanel", "Visibility", this.SearchInWindow ? "Visible" : "Collapsed")
        this.StopPreviewFollow()
        this.HidePreviewRect()
        loop this.TargetList.Length
            this._SetTargetCoordinates(A_Index)
    }

    OnSharedWindowChanged(*) {
        if (this.SearchInWindow)
            this.RefreshPreviewArea()
    }

    ; 目标行控件名（当前目标）
    _CT(base) {
        return this._TN(this._CurTarget(), base)
    }

    ; ---------------- 整体设置（左侧） ----------------

    OnOverallChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        ; 满足个数下拉：程序化 _SetCombo 也会触发 TextChanged，用值守卫
        CountValue := this.ui.Query("SearchCountCon") == GetLang("无限") ? -1 : this.ui.Query("SearchCountCon")
        isCount := IsNumber(CountValue) && (CountValue == -1 || CountValue > 1)
        this.SetConArrState(this.CountTogArr, false, isCount)

        mouseAction := CmdEnumFromIndex(this.ui.Query("MouseActionTypeCon>SelectedIndex"), CmdEnumSearchMouseActValues(true))
        isMouseSpeed := mouseAction != "无动作"
        this.SetConArrState(this.MouseSpeedArr, false, isMouseSpeed)
        isMouseClick := mouseAction == "移动并左击" || mouseAction == "移动并右击"
        this.SetConArrState(this.MouseClickArr, false, isMouseClick)
    }

    ; ---------------- 数据 ----------------

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        CommandStr := CorrectRemark(CommandStr, this.ui.Query("RemarkCon"))
        return CommandStr
    }

    OnClickWinEditBtn(*) {
        MyFrontInfoGui.HideAction := () => this.ToggleFunc(true)
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "WinInfoCon"))
    }

    CheckIfDataValid() {
        if (this.TargetList.Length == 0) {
            RmtDialog.Info(GetLang("这条指令不完整，请删除"))
            return false
        }
        return true
    }

    CheckIfValid() {
        ; 校验每个目标
        loop this.TargetList.Length {
            n := A_Index
            curType := this._TargetType(n)
            isImage := curType == "屏幕图片" || curType == "窗口图片"
            isText := curType == "屏幕文本" || curType == "窗口文本"
            isWin := curType == "窗口图片" || curType == "窗口颜色" || curType == "窗口文本"
            tn := this._TN(n, "")

            if (IsNumber(this.ui.Query(tn "StartPosX")) && IsNumber(this.ui.Query(tn "StartPosY")) && IsNumber(this.ui.Query(tn "EndPosX"))
            && IsNumber(this.ui.Query(tn "EndPosY"))) {
                if (Number(this.ui.Query(tn "StartPosX")) > Number(this.ui.Query(tn "EndPosX")) || Number(this.ui.Query(tn "StartPosY")) >
                Number(this.ui.Query(tn "EndPosY"))) {
                    RmtDialog.Info(Format(GetLang("目标{}：起始坐标不能大于终止坐标"), n))
                    return false
                }
            }

            if (isImage && this.ui.Query(tn "ImagePath") == "") {
                RmtDialog.Info(Format(GetLang("目标{}：请设置搜索图片"), n))
                return false
            }
            if (isImage) {
                imgPath := this.ui.Query(tn "ImagePath")
                if (IsNumber(this.ui.Query(tn "StartPosX")) && IsNumber(this.ui.Query(tn "StartPosY"))
                && IsNumber(this.ui.Query(tn "EndPosX")) && IsNumber(this.ui.Query(tn "EndPosY"))
                && imgPath != "" && FileExist(imgPath)) {
                    searchWidth := this.ui.Query(tn "EndPosX") - this.ui.Query(tn "StartPosX")
                    searchHeight := this.ui.Query(tn "EndPosY") - this.ui.Query(tn "StartPosY")
                    size := GetImageSize(imgPath)
                    if (size[1] > searchWidth || size[2] > searchHeight) {
                        RmtDialog.Info(Format(GetLang("目标{}：搜索范围不能小于图片大小"), n))
                        return false
                    }
                }
            }

            if (isText) {
                if (IsNumber(this.ui.Query(tn "StartPosX")) && IsNumber(this.ui.Query(tn "StartPosY"))
                && IsNumber(this.ui.Query(tn "EndPosX")) && IsNumber(this.ui.Query(tn "EndPosY"))) {
                    if (this.ui.Query(tn "StartPosX") == this.ui.Query(tn "EndPosX") ||
                    this.ui.Query(tn "StartPosY") == this.ui.Query(tn "EndPosY")) {
                        RmtDialog.Info(Format(GetLang("目标{}：搜索文本时搜索范围中起始坐标不能和终止坐标相同"), n))
                        return false
                    }
                }
            }

            if (isWin && this.ui.Query("WinInfoCon") == "") {
                RmtDialog.Info(Format(GetLang("目标{}：目标窗口信息不能为空"), n))
                return false
            }
        }

        if (this.ui.Query("SearchCountCon") == GetLang("无限")) {

        }
        else if (!IsNumber(this.ui.Query("SearchCountCon")) || Number(this.ui.Query("SearchCountCon")) <= 0) {
            RmtDialog.Info(GetLang("搜索次数请输入大于0的数字"))
            return false
        }

        ; 满足个数校验
        if (this.ui.Query("SatisfyCountCon") != GetLang("所有")) {
            sv := this.ui.Query("SatisfyCountCon")
            if (!IsNumber(sv) || Number(sv) < 1) {
                RmtDialog.Info(GetLang("满足个数请输入大于0的数字，或选择「所有」"))
                return false
            }
        }

        if (Trim(this.ui.Query("ResultSaveNameCon")) != "") {
            if (!CheckVarNameIfValid(this.ui.Query("ResultSaveNameCon")))
                return false
        }

        if (CmdEnumFromIndex(this.ui.Query("MouseActionTypeCon>SelectedIndex"), CmdEnumSearchMouseActValues(true)) != "无动作") {
            if (!IsNumber(this.ui.Query("SpeedCon")) || this.ui.Query("SpeedCon") < 0 || this.ui.Query("SpeedCon") > 100) {
                RmtDialog.Info(GetLang("移动速度请输入0~100的数字"))
                return false
            }
        }

        return true
    }

    ToggleFunc(state) {
        MacroAction := (*) => this.TriggerMacro()
        F2Action := (*) => this.OnScreenShotBtnClick(this._CurTarget())
        if (state) {
            SetTimer this.PosAction, 100
            Hotkey("!l", MacroAction, "On")
            Hotkey("F1", (*) => this.OnF1(), "On")
            Hotkey("F2", F2Action, "On")
            Hotkey("F3", (*) => this.SureColor(), "On")
        }
        else {
            if (MainSoftData.SelectAreaAction == this.F1Action)
                SelectAreaCancel()
            SetTimer this.PosAction, 0
            Hotkey("!l", MacroAction, "Off")
            Hotkey("F1", (*) => this.OnF1(), "Off")
            Hotkey("F2", F2Action, "Off")
            Hotkey("F3", (*) => this.SureColor(), "Off")
        }
    }

    RefreshMouseInfo() {
        if (MainSoftData.SelectAreaAction == this.F1Action)
            return
        try {
            CoordMode("Mouse", "Screen")
            MouseGetPos &mouseX, &mouseY
            this.ui.Update("MousePosCon", "Text", Format("{},{}", mouseX, mouseY))
            PosArr := GetMouseWindowClientPosition()
            this.ui.Update("MouseWinPosCon", "Text", Format("{},{}", PosArr[1], PosArr[2]))
            CoordMode("Pixel", "Screen")
            Color := PixelGetColor(mouseX, mouseY, "Slow")
            ColorText := StrReplace(Color, "0x", "")
            this.ui.Update("MouseColorCon", "Text", ColorText)
            this.ui.Update("MouseColorTipCon", "Background", "#" ColorText)
        }
        catch {
            ; 鼠标越界 / 窗口已关 / 取色失败都属正常情况，定时刷新不该抛错刷日志
        }
    }

    OnSureTarget(n, PosX, PosY, Color) {
        if (!IsObject(this.ui) || n != this._CurTarget())
            return
        ColorText := SearchColorHex(Color)
        this.ui.Update(this._TN(n, "Color"), "Text", ColorText)
        this.ui.Update(this._TN(n, "ColorTip"), "Visibility", "Visible")
        this.ui.Update(this._TN(n, "ColorTip"), "Background", "#" ColorText)
        size := this._TargetType(n) == "窗口颜色" ? 1 : 0
        this.OnSetSearchArea(PosX, PosY, PosX + size, PosY + size)
    }

    OnClickTargeterBtn(*) {
        n := this._CurTarget()
        hwnd := 0
        if (this._TargetType(n) == "窗口颜色") {
            hwnd := this.FindSearchTargetWindow(n)
            if (!hwnd) {
                RmtDialog.Info(GetLang("取色未找到目标窗口。"))
                return
            }
        }
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnSureTarget", n), hwnd)
    }

    OnClickTargeterHelpBtn(*) {
        str := Format("{}`n{}`n{}",
            GetLang("1.左键拖拽改变位置"),
            GetLang("2.上下左右方向键微调位置"),
            GetLang("3.左键双击或回车键关闭取色器，同时确定点位信息"))
        RmtDialog.Info(str, GetLang("定位取色器操作说明"))
    }

    _ConfirmImageEditor() {
        ; 非模态时先接收子窗的最终路径和点位，子窗校验失败则保留两个窗口。
        editor := this.ImageProcessGui
        if (IsObject(editor) && IsObject(editor.ui)) {
            editor.Confirm()
            return !IsObject(editor.ui)
        }
        return true
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this._ConfirmImageEditor())
            return
        valid := this.CheckIfValid()
        if (!valid)
            return
        if (!this.SaveSearchData())
            return
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this.OnGuiClose()
    }

    OnClickSetPicBtn(n, *) {
        this._SelectTarget(n)
        tn := this._TN(n, "")
        curPath := this.ui.Query(tn "ImagePath")
        path := FileSelect(1, curPath, GetLang("选择图片"), "Image Files (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp)")
        if (path != "") {
            path := StoreSearchImage(path)
            this.OnProcessImageSelected(n, path)
        }
    }

    OnProcessImageSelected(n, path) {
        if (!IsObject(this.ui) || n < 1 || n > this.TargetList.Length)
            return
        this._SelectTarget(n)
        this._ResetTargetProcess(n)
        this._SetImage(n, path)
        StoreVariableInput(this.TargetList[n], "SearchImagePath", path)
        try this.ui.Update(this._TN(n, "ImagePath"), "Text", path)
    }

    OnClickClearPicBtn(n, *) {
        if (!IsObject(this.ui) || n < 1 || n > this.TargetList.Length)
            return
        this._SelectTarget(n)
        this._ResetTargetProcess(n)
        StoreVariableInput(this.TargetList[n], "SearchImagePath", "")
        this.ui.Update(this._TN(n, "ImagePath"), "Text", "")
        this._SetImage(n, "")
    }

    OnImagePathChanged(n, *) {
        if (!IsObject(this.ui) || n < 1 || n > this.TargetList.Length)
            return
        path := String(this.ui.Query(this._TN(n, "ImagePath")))
        t := this.TargetList[n]
        oldPath := ObjHasOwnProp(t, "SearchImagePath") ? String(t.SearchImagePath) : ""
        if (path == oldPath)
            return
        this._ResetTargetProcess(n)
        StoreVariableInput(t, "SearchImagePath", path)
        this._SetImage(n, path != "" && FileExist(path) ? path : "")
    }

    OnScreenShotBtnClick(n, *) {
        this._SelectTarget(n)
        if (MainSoftData.SelectAreaAction != "")
            return
        if (RunScreenCapture(this.CheckClipboardAction)) {
            TogGetSelectArea(true, this.OnGetArea.Bind(this))
        } else {
            TogSelectArea(true, this.OnScreenShotGetArea.Bind(this))
        }
    }

    CheckClipboard() {
        ; 窗口已关掉（this.ui 被置空）时先停监听再返回，否则定时器会一直报错
        if (!IsObject(this.ui)) {
            SetTimer(this.CheckClipboardAction, 0)
            return
        }
        if DllCall("IsClipboardFormatAvailable", "uint", 8) {
            SetTimer(this.CheckClipboardAction, 0)
            n := this._CurTarget()
            imageSerial := GetNextImageSerial()
            filePath := RmtPaths.Profile(MySoftData.CurSettingName, "Images\ScreenShot\" imageSerial ".png")
            if (!SaveClipToBitmap(filePath))
                return
            this._ResetTargetProcess(n)
            this._SetImage(n, filePath)
            StoreVariableInput(this.TargetList[n], "SearchImagePath", filePath)
            this.ui.Update(this._TN(n, "ImagePath"), "Text", filePath)
        }
    }

    OnGetArea(x1, y1, x2, y2) {
        if (this._TargetType(this._CurTarget()) == "窗口图片" || this._TargetType(this._CurTarget()) == "窗口颜色" || this._TargetType(this._CurTarget()) == "窗口文本") {
            this.OnF1SetAreaAction(x1, y1, x2, y2)
            return
        }
        AreaX1 := Max(0, x1 - 20)
        AreaX2 := Min(A_ScreenWidth, x2 + 20)
        AreaY1 := Max(0, y1 - 20)
        AreaY2 := Min(A_ScreenHeight, y2 + 20)
        this.OnSetSearchArea(AreaX1, AreaY1, AreaX2, AreaY2)
    }

    OnScreenShotGetArea(x1, y1, x2, y2) {
        if (x1 == x2)
            x2++
        if (y1 == y2)
            y2++

        n := this._CurTarget()
        imageSerial := GetNextImageSerial()
        filePath := RmtPaths.Profile(MySoftData.CurSettingName, "Images\ScreenShot\" imageSerial ".png")
        ScreenShot(x1, y1, x2, y2, filePath)
        this._ResetTargetProcess(n)
        this._SetImage(n, filePath)
        StoreVariableInput(this.TargetList[n], "SearchImagePath", filePath)
        this.ui.Update(this._TN(n, "ImagePath"), "Text", filePath)
        this.OnGetArea(x1, y1, x2, y2)
    }

    _ResetTargetProcess(n) {
        if (n < 1 || n > this.TargetList.Length)
            return
        t := this.TargetList[n]
        t.MultiPointData := []
        t.MultiPointSeedData := []
        t.SuperMultiPointSeedData := []
        t.SuperMultiPointIgnoreData := ""
        t.MultiPointTolerance := 8
        t.SuperMultiPointTolerance := 8
        t.MultiPointMode := ""
        this._SyncProcessBtn(n)
    }

    OnSureFoundMacroBtnClick(CommandStr) {
        CommandStr := GetLangMacro(CommandStr, 1)
        this.ui.Update("TrueMacroCon", "Text", CommandStr)
    }

    OnSureUnFoundMacroBtnClick(CommandStr) {
        CommandStr := GetLangMacro(CommandStr, 1)
        this.ui.Update("FalseMacroCon", "Text", CommandStr)
    }

    OnEditFoundMacroBtnClick(*) {
        if (this.MacroGui == "") {
            this.MacroGui := MacroEditGui()
            ParentTile := StrReplace(this._title, GetLang("编辑器"), "")
            this.MacroGui.ParentTile := ParentTile "-"
        }
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            this.MacroGui.OwnerHwnd := this.Hwnd()
        }
        else {
            this.MacroGui.OwnerHwnd := ""
        }
        this.MacroGui.SureBtnAction := (command) => this.OnSureFoundMacroBtnClick(command)
        this.MacroGui.ShowGui(this.ui.Query("TrueMacroCon"), false, this.WindowBindingContext)
    }

    OnEditUnFoundMacroBtnClick(*) {
        if (this.MacroGui == "") {
            this.MacroGui := MacroEditGui()
            ParentTile := StrReplace(this._title, GetLang("编辑器"), "")
            this.MacroGui.ParentTile := ParentTile "-"
        }
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            this.MacroGui.OwnerHwnd := this.Hwnd()
        }
        else {
            this.MacroGui.OwnerHwnd := ""
        }
        this.MacroGui.SureBtnAction := (command) => this.OnSureUnFoundMacroBtnClick(command)
        this.MacroGui.ShowGui(this.ui.Query("FalseMacroCon"), false, this.WindowBindingContext)
    }

    TriggerMacro() {
        valid := this.CheckIfValid()
        if (!valid)
            return
        if (!this.SaveSearchData())
            return
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    OnF1() {
        TogSelectArea(true, this.F1Action)
    }

    OnF1SetAreaAction(x1, y1, x2, y2, pickedHwnd := 0) {
        if (x1 == x2 || y1 == y2)
            return
        n := this._CurTarget()
        curType := this._TargetType(n)
        isWin := curType == "窗口图片" || curType == "窗口颜色" || curType == "窗口文本"
        if (isWin && pickedHwnd && IsDefaultEditorWindow(this.ui.Query("WinInfoCon"))) {
            info := EditorPickedWindowInfo(pickedHwnd)
            if (info == "") {
                RmtDialog.Info(GetLang("未找到目标窗口。"))
                return
            }
            hwnd := pickedHwnd
            this.ui.Update("WinInfoCon", "Text", info)
        } else
            hwnd := isWin ? this.FindSearchTargetWindow(n) : 0
        if (isWin && !hwnd)
            return
        Point1 := isWin ? ScreenPointToWindowClient(x1, y1, hwnd) : [x1, y1]
        Point2 := isWin ? ScreenPointToWindowClient(x2, y2, hwnd) : [x2, y2]
        this.OnSetSearchArea(Point1[1], Point1[2], Point2[1], Point2[2])
    }

    OnSetSearchArea(x1, y1, x2, y2) {
        n := this._CurTarget()
        this.ui.Update(this._TN(n, "StartPosX"), "Text", x1)
        this.ui.Update(this._TN(n, "StartPosY"), "Text", y1)
        this.ui.Update(this._TN(n, "EndPosX"), "Text", x2)
        this.ui.Update(this._TN(n, "EndPosY"), "Text", y2)
        this.RefreshPreviewArea()
    }

    SureColor() {
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY
        CoordMode("Pixel", "Screen")
        Color := PixelGetColor(mouseX, mouseY, "Slow")
        n := this._CurTarget()
        if (this._TargetType(n) == "窗口颜色") {
            hwnd := this.FindSearchTargetWindow(n)
            if (!hwnd) {
                RmtDialog.Info(GetLang("取色未找到目标窗口。"))
                return
            }
            point := ScreenPointToWindowClient(mouseX, mouseY, hwnd)
            mouseX := point[1], mouseY := point[2]
        }
        this.OnSureTarget(n, mouseX, mouseY, Color)
    }

    SaveSearchData() {
        ui := this.ui, targets := this.TargetList, count := targets.Length
        if (!IsObject(ui) || !count)
            return false
        data := this.Data
        ; 在增删、排序前一次读取整个表单，避免逐字段跨进程查询。
        names := ["WinInfoCon", "SatisfyCountCon", "SearchCountCon", "SearchIntervalCon",
            "MouseActionTypeCon>SelectedIndex", "ClickCountCon", "SpeedCon", "TrueMacroCon", "FalseMacroCon", "ResultSaveNameCon"]
        loop this.TargetList.Length {
            tn := this._TN(A_Index, "")
            for field in ["Type>SelectedIndex", "Similar", "ColorMatch", "Remark", "StartPosX", "StartPosY",
                "EndPosX", "EndPosY", "Color", "Text", "ImagePath"]
                names.Push(tn field)
        }
        values := ui.Query(names*)
        if (this.ui != ui || this.Data != data || this.TargetList != targets || targets.Length != count)
            return false
        ; 动态卡片可能还在重建，完整读取后才能替换旧目标。
        for name in names {
            if (!values.Has(name)) {
                RmtDialog.Info(GetLang("配置尚未保存，请稍后重试。"), "", this.Hwnd())
                return false
            }
        }
        data.SearchMode := 2
        data.WinInfo := values["WinInfoCon"]
        ; 收集目标数组
        data.SearchTargetArr := []
        loop this.TargetList.Length {
            n := A_Index
            tn := this._TN(n, "")
            t := {
                SearchType: this._TargetType(n, values),
                WinInfo: values["WinInfoCon"],
                Similar: values[tn "Similar"],
                OCRType: this.TargetList[n].HasOwnProp("OCRType") ? this.TargetList[n].OCRType : 1,
                OcrEngine: OcrEngineValue(this.TargetList[n]),
                SearchImageType: SearchImageDefaultType(),
                ColorMatch: this._ToggleInt(values[tn "ColorMatch"]),
                Adaptive: ObjHasOwnProp(this.TargetList[n], "Adaptive") ? this.TargetList[n].Adaptive : 0,
                MultiPointData: ObjHasOwnProp(this.TargetList[n], "MultiPointData") && IsObject(this.TargetList[n].MultiPointData)
                    ? this.TargetList[n].MultiPointData : [],
                MultiPointSeedData: ObjHasOwnProp(this.TargetList[n], "MultiPointSeedData") && IsObject(this.TargetList[n].MultiPointSeedData)
                    ? this.TargetList[n].MultiPointSeedData : [],
                SuperMultiPointSeedData: SearchSuperMultiPointSeedData(this.TargetList[n]),
                SuperMultiPointIgnoreData: SearchSuperMultiPointIgnoreData(this.TargetList[n]),
                MultiPointTolerance: ObjHasOwnProp(this.TargetList[n], "MultiPointTolerance") ? this.TargetList[n].MultiPointTolerance : 8,
                SuperMultiPointTolerance: ObjHasOwnProp(this.TargetList[n], "SuperMultiPointTolerance") ? this.TargetList[n].SuperMultiPointTolerance : 8,
                MultiPointMode: SearchMatchMode(this.TargetList[n]),
                Remark: values[tn "Remark"],
                StartPosX: VariableInputText(values[tn "StartPosX"]),
                StartPosY: VariableInputText(values[tn "StartPosY"]),
                EndPosX: VariableInputText(values[tn "EndPosX"]),
                EndPosY: VariableInputText(values[tn "EndPosY"])
            }
            previous := this.TargetList[n]
            if (previous.HasOwnProp("ExplicitVarRefs"))
                t.ExplicitVarRefs := previous.ExplicitVarRefs
            for field, control in Map("SearchColor", "Color", "SearchText", "Text", "SearchImagePath", "ImagePath") {
                if (previous.HasOwnProp(field))
                    t.%field% := previous.%field%
                StoreVariableInput(t, field, values[tn control])
            }
            data.SearchTargetArr.Push(t)
        }
        data.SearchType := data.SearchTargetArr[1].SearchType
        data.SatisfyCount := values["SatisfyCountCon"] == GetLang("所有") ? -1 : values["SatisfyCountCon"]
        data.SearchCount := values["SearchCountCon"] == GetLang("无限") ? -1 : values["SearchCountCon"]
        data.SearchInterval := values["SearchIntervalCon"]
        data.MouseActionType := CmdEnumFromIndex(values["MouseActionTypeCon>SelectedIndex"], CmdEnumSearchMouseActValues(true))
        data.ClickCount := values["ClickCountCon"]
        data.Speed := values["SpeedCon"]
        data.TrueMacro := GetLangMacro(values["TrueMacroCon"], 2)
        data.FalseMacro := GetLangMacro(values["FalseMacroCon"], 2)
        data.ResultToggle := Trim(values["ResultSaveNameCon"]) != "" ? 1 : 0
        data.ResultSaveName := GetVarName(values["ResultSaveNameCon"])
        data.TrueValue := 1
        data.FalseValue := 0
        ; 当前界面不编辑目标坐标，保留旧指令的坐标输出设置。

        if (data.ResultToggle)
            MySoftData.GlobalVariMap[data.ResultSaveName] := true

        SaveMacroCMDData(data)
        return true
    }

    OnClickPreviewArea(n, *) {
        if (this.CurTarget == n)
            this.PreviewShowing := !this.PreviewShowing
        else {
            this.PreviewShowing := true
            this._SelectTarget(n)
        }
        this._ApplyAreaPreviewChrome()
        this.RefreshPreviewArea()
    }

    _ApplyAreaPreviewChrome() {
        if (!IsObject(this.ui))
            return
        loop this.TargetList.Length {
            on := this.PreviewShowing && A_Index == this.CurTarget
            name := this._TN(A_Index, "PreviewBtn")
            try this.ui.Update(name, "Tag", on ? "1" : "0")
        }
    }

    RefreshPreviewArea(*) {
        if (!IsObject(this.ui) || !this.PreviewShowing) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }
        n := this._CurTarget()
        tn := this._TN(n, "")
        startX := this.ui.Query(tn "StartPosX")
        startY := this.ui.Query(tn "StartPosY")
        endX := this.ui.Query(tn "EndPosX")
        endY := this.ui.Query(tn "EndPosY")

        if (!IsNumber(startX) || !IsNumber(startY) || !IsNumber(endX) || !IsNumber(endY)) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }

        startX := Number(startX)
        startY := Number(startY)
        endX := Number(endX)
        endY := Number(endY)

        curType := this._TargetType(n)
        isWin := curType == "窗口图片" || curType == "窗口颜色" || curType == "窗口文本"
        targetHwnd := 0
        if (isWin) {
            targetHwnd := this.FindSearchTargetWindow(n)
            if (!targetHwnd) {
                this.StopPreviewFollow()
                this.HidePreviewRect()
                return
            }
            startPt := this.WinToScreen(targetHwnd, startX, startY)
            endPt := this.WinToScreen(targetHwnd, endX, endY)
            startX := startPt[1]
            startY := startPt[2]
            endX := endPt[1]
            endY := endPt[2]
        }

        x := Min(startX, endX)
        y := Min(startY, endY)
        w := Abs(endX - startX)
        h := Abs(endY - startY)

        if (w == 0 || h == 0) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }

        this.AreaPreview.Show(x, y, w, h, this._SetPreviewArea.Bind(this, n), targetHwnd, n ":" curType)

        if (isWin && !this.PreviewFollowing) {
            this.PreviewFollowing := true
            this.PreviewFollowTimer := this.PreviewFollowTick.Bind(this)
            SetTimer(this.PreviewFollowTimer, 100)
        }
        else if (!isWin && this.PreviewFollowing) {
            this.StopPreviewFollow()
        }
    }

    StopPreviewFollow() {
        if (this.PreviewFollowTimer != 0) {
            try {
                SetTimer(this.PreviewFollowTimer, 0)
            }
            this.PreviewFollowTimer := 0
        }
        this.PreviewFollowing := false
    }

    PreviewFollowTick() {
        if (!this.PreviewShowing) {
            this.StopPreviewFollow()
            return
        }
        if (!this.AreaPreview.IsDragging())
            this.RefreshPreviewArea()
    }

    FindSearchTargetWindow(n) {
        info := ResolveEditorBindWindow(this.WindowBindingContext, this.ui.Query("WinInfoCon"))
        return this.AreaPreview.FindTargetWindow(info)
    }

    WinToScreen(hwnd, winX, winY) {
        DllCall("SetProcessDPIAware")
        GA_ROOT := 2
        rootHwnd := DllCall("GetAncestor", "ptr", hwnd, "uint", GA_ROOT, "ptr")
        pt := Buffer(8, 0)
        NumPut("int", winX, pt, 0)
        NumPut("int", winY, pt, 4)
        DllCall("User32\ClientToScreen", "ptr", rootHwnd, "ptr", pt)
        screenX := NumGet(pt, 0, "int")
        screenY := NumGet(pt, 4, "int")
        return [screenX, screenY]
    }

    _SetPreviewArea(n, x1, y1, x2, y2) {
        if (IsObject(this.ui) && this.PreviewShowing && n == this._CurTarget())
            this.OnSetSearchArea(x1, y1, x2, y2)
    }

    HidePreviewRect() {
        this.AreaPreview.Hide()
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
    }

    OnWindowClosing(state, ctrl, event) {
        this._CloseImageEditor()
        this._CloseTextBuilder()
        this.StopPreviewFollow()
        this.HidePreviewRect()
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
        this._CloseImageEditor()
        this._CloseTextBuilder()
        this.StopPreviewFollow()
        this.HidePreviewRect()
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    OnGuiClose() {
        this._CloseWindow()
    }

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("搜索Combo")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this.DLVariableArr := GetGuiVarArr()

        this.TargetList := []
        for target in GetSearchTargetArr(this.Data) {
            copy := SearchTargetCopy(target)
            copy.Remark := target.HasOwnProp("Remark") ? target.Remark : ""
            this.TargetList.Push(copy)
        }
        this.CurTarget := 1
        this.PreviewShowing := false

        ; 旧数据没有统一设置时，以首个目标初始化，保存时同步到全部目标。
        first := this.TargetList[1]
        this.SearchInWindow := InStr(CmdEnumSearch(first.SearchType), "窗口") == 1
        this.ui.Update("SearchLocationCon", "SelectedIndex", this.SearchInWindow ? "1" : "0")
        this.ui.Update("WinInfoCon", "Text", first.WinInfo)
        this.ui.Update("WinInfoPanel", "Visibility", this.SearchInWindow ? "Visible" : "Collapsed")
        this._RebuildTargetList()

        ; 整体设置：-1表示所有目标。
        satVal := this.Data.SatisfyCount
        this._SetCombo("SatisfyCountCon", [GetLang("所有")], satVal == -1 ? GetLang("所有") : satVal)
        this._SetCombo("SearchCountCon", [GetLang("无限")], this.Data.SearchCount == -1 ? GetLang("无限") : this.Data.SearchCount)
        this.ui.Update("SearchIntervalCon", "Text", this.Data.SearchInterval)
        this.ui.Update("SpeedCon", "Text", this.Data.Speed)
        this.ui.Update("ClickCountCon", "Text", CmdEnumMouseAct(this.Data.MouseActionType) == "移动至目标点击2次" ? 2 : this.Data.ClickCount)
        this.ui.Update("TrueMacroCon", "Text", GetLangMacro(this.Data.TrueMacro, 1))
        this.ui.Update("FalseMacroCon", "Text", GetLangMacro(this.Data.FalseMacro, 1))
        this._SetCombo("ResultSaveNameCon", this.DLVariableArr, cmd != "" && this.Data.ResultToggle ? this.Data.ResultSaveName : "")

        MouseDLArr := GetLangArr(CmdEnumSearchMouseActItems(true))
        this.ui.Update("MouseActionTypeCon", "ClearItems", "")
        for it in MouseDLArr
            this.ui.Update("MouseActionTypeCon", "AddItem", it)
        act := CmdEnumMouseAct(this.Data.MouseActionType ? this.Data.MouseActionType : "移动至目标")
        maIdx := CmdEnumSearchMouseActIndex(act, true)
        this.ui.Update("MouseActionTypeCon", "SelectedIndex", String(maIdx))
        this.OnOverallChange()
    }
}
