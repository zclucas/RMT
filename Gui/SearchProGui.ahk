#Requires AutoHotkey v2.0
#Include MacroEditGui.ahk
#Include ImageProcessGui.ahk

; =====================================================================
; 搜索Pro编辑器 —— 1.2.2 单目标界面的 XAML 版
; 去掉窗口/屏幕规格；公开接口：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class SearchProGui {
    CommandName => "搜索"
    IsAll => this._isAll
    IsCombo => this._isCombo
    SortOrders => ["上下左右", "上下右左", "下上左右", "下上右左"]
    __new() {
        this._isAll := false
        this._isCombo := false
        this.TargetList := []
        this.CurTarget := 1
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._imageTestRunning := false
        this.PosAction := (*) => this.RefreshMouseInfo()
        this.F1Action := (x1, y1, x2, y2) => this.OnF1SetAreaAction(x1, y1, x2, y2)
        this.SetAreaAction := (x1, y1, x2, y2) => this.OnSetSearchArea(x1, y1, x2, y2)
        this.CheckClipboardAction := () => this.CheckClipboard()
        this.Data := ""
        this.LastIsWin := ""
        this._coordinateIsWin := -1
        this.MacroGui := ""
        this.WindowBindingContext := ""
        this.DLVariableArr := []
        this.AreaPreview := ScreenAreaPreview()
        this.PreviewFollowTimer := 0
        this.PreviewFollowing := false
        this.PreviewShowing := false
        this._comboGuard := 0
        this._ImagePathLast := ""
        this.MultiPointData := []
        this.MultiPointSeedData := []
        this.SuperMultiPointSeedData := []
        this.SuperMultiPointIgnoreData := ""
        this.MultiPointTolerance := 8
        this.SuperMultiPointTolerance := 8
        this.MultiPointMode := ""
        this._windowToken := 0
        this.ImageProcessGui := ""
        this._textBuilder := ""
        this.CountTogArr := ["SearchIntervalHost"]
        this.MouseSpeedArr := ["SpeedTipCon", "SpeedCon"]
        this.MouseClickArr := ["ClickCountCon"]
        this.WinInfoArr := ["WinInfoTipCon", "WinInfoCon", "BtnWinEdit"]
        this.ImageVariArr := ["ImagePanel"]
        this.ColorArr := ["ColorPanel"]
        this.TextArr := ["TextPanel"]
        this.SimilarArr := ["SimilarTipCon", "SimilarCon"]
        this.FalseConArr := ["FalseMacroTipCon", "FalseMacroHost"]
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._isAll := InStr(cmd, GetLang("搜索All")) == 1 || InStr(cmd, "搜索All") == 1
        this._isCombo := InStr(cmd, GetLang("搜索Combo")) == 1 || InStr(cmd, "搜索Combo") == 1
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
        this.ToggleFunc(true)
    }

    _BuildAndShow() {
        global MySoftData
        this._windowToken += 1
        windowToken := this._windowToken
        this._closed := false
        title := this.ParentTile GetLang(this.CommandName "编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "Auto")

        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)
        if (!this.IsAll && !this.IsCombo) {
            chrome.Title.Parent().Add("TextBlock").Margin("18,0,0,0").VerticalAlignment("Center")
                .Foreground("{DynamicResource TitleBarForeground}")
                .Add("Run").Name("ImageSearchTime").FontWeight("Normal")
                .FontSize("{Binding FontSize, ElementName=CmdEditorTitle}")
        }

        shell := main.Add("Grid").Grid_Row(1).Margin("16,8,16,10").ClipToBounds("False")
        shell.Cols("Auto", "*")
        leftPanel := shell.Add("Border").Grid_Column(0).Name("TargetListPanel").Width("140").Margin("0,0,12,0")
            .Visibility(this.IsCombo ? "Visible" : "Collapsed")
            .Background("{DynamicResource CardBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("6").Padding("6")
        leftGrid := leftPanel.Add("Grid")
        leftGrid.Rows("28", "*")
        leftGrid.Add("Button").Grid_Row(0).Name("BtnAddTarget").Content(GetLang("+ 添加目标")).Height(26).Margin("0,0,0,4")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand")
        leftGrid.Add("ListBox").Grid_Row(1).Name("TargetList").Background("Transparent").BorderThickness("0")
            .HorizontalContentAlignment("Stretch")
        body := shell.Add("Grid").Grid_Column(1).ClipToBounds("False")
        body.Rows("28", "32", "Auto", "Auto", "Auto", "40")
        body.Cols("*", "12", "*")

        ; 行0：屏幕或窗口坐标（按类型切换） | 鼠标颜色
        posLeft := body.Add("Grid").Grid_Row(0).Grid_Column(0)
        posLeft.Cols(CmdEditorForm.LabelWidth(), "8", "*")
        CmdEditorForm.Label(posLeft, "屏幕坐标").Grid_Column(0).Name("PosLabelCon").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        posLeft.Add("TextBlock").Grid_Column(2).Name("MousePosCon").Text("0,0").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        colorRight := body.Add("Grid").Grid_Row(0).Grid_Column(2)
        colorRight.Cols("Auto", "8", "56", "8", "20")
        CmdEditorForm.Label(colorRight, "鼠标颜色").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        colorRight.Add("TextBlock").Grid_Column(2).Name("MouseColorCon").Text("FFFFFF").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        colorRight.Add("Border").Grid_Column(4).Name("MouseColorTipCon").Width(20).Height(20).Background("#FF0000")
            .BorderBrush("#FF4B5563").BorderThickness("1").VerticalAlignment("Center")

        ; 行1：搜索类型 | 备注
        typeLeft := body.Add("Grid").Grid_Row(1).Grid_Column(0)
        typeLeft.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        CmdEditorForm.Label(typeLeft, "搜索类型").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        stc := typeLeft.Add("ComboBox").Grid_Column(2).Name("SearchTypeCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        for t in GetLangArr(["屏幕图片", "屏幕颜色", "屏幕文本", "窗口图片", "窗口颜色", "窗口文本"])
            stc.Add("ComboBoxItem").Content(t)
        smc := typeLeft.Add("ComboBox").Grid_Column(4).Name("SearchModeCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .ToolTip(GetLang("切换搜索模式：单目标匹配一个、单目标匹配全部（原搜索All）或多目标匹配（原搜索Combo）"))
        for m in GetLangArr(["单目标匹配一个", "单目标匹配全部", "多目标匹配"])
            smc.Add("ComboBoxItem").Content(m)
        remarkRight := body.Add("Grid").Grid_Row(1).Grid_Column(2)
        remarkRight.Cols("Auto", "8", "*")
        CmdEditorForm.Label(remarkRight, "备注").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        remarkRight.Add("TextBox").Grid_Column(2).Name("RemarkCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").Padding("2,0").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 行2：坐标/次数/动作 | 图片/颜色/文本/窗口
        midWrap := body.Add("StackPanel").Grid_Row(2).Grid_ColumnSpan(3).Orientation("Vertical")
        targetHeader := midWrap.Add("StackPanel").Name("TargetSectionHeader").Orientation("Vertical").Margin("0,4,0,4")
            .Visibility("Visible")
        targetHeader.Add("Border").Height("1").Background("{DynamicResource ControlBorder}").Margin("0,0,0,4")
        targetHeader.Add("TextBlock").Text(GetLang("目标条件")).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        mid := midWrap.Add("Grid")
        mid.Cols("*", "12", "*")
        coord := mid.Add("Grid").Grid_Column(0).VerticalAlignment("Top")
        coord.Rows("Auto")
        coord.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")

        areaWrap := coord.Add("Grid").Grid_Row(0).Grid_ColumnSpan(5).Margin("0,0,0,2")
        areaWrap.Rows("32", "32")
        areaWrap.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        areaBtn := areaWrap.Add("Button").Name("BtnPreviewArea").Grid_Row(0).Grid_RowSpan(2).Grid_Column(0)
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").Cursor("Hand").Focusable("False")
            .Tag("0").ToolTip(GetLang("搜索范围"))
            .HorizontalContentAlignment("Left").VerticalContentAlignment("Stretch")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        areaBtn.InjectResources(ScreenAreaPreview.ButtonStyle())
        areaLabels := areaBtn.Add("Grid").HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        areaLabels.Rows("*", "*")
        CmdEditorForm.Label(areaLabels, "起始坐标").Grid_Row(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize()).IsHitTestVisible("False")
        CmdEditorForm.Label(areaLabels, "终止坐标").Grid_Row(1).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize()).IsHitTestVisible("False")
        this._AddEditCombo(areaWrap, "StartPosXCon", 0, 2)
        this._AddEditCombo(areaWrap, "StartPosYCon", 0, 4)
        this._AddEditCombo(areaWrap, "EndPosXCon", 1, 2)
        this._AddEditCombo(areaWrap, "EndPosYCon", 1, 4)

        extra := mid.Add("StackPanel").Grid_Column(2).Orientation("Vertical").VerticalAlignment("Top")

        winPanel := extra.Add("Grid").Name("WinInfoPanel").Height(32).MinHeight(32).Margin("0,0,0,0")
        winPanel.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "50")
        CmdEditorForm.Label(winPanel, "目标窗口").Grid_Column(0).Name("WinInfoTipCon").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.WindowBindingCombo(winPanel, "WinInfoCon").Grid_Column(2).Height(28).MinHeight(28).FontSize(CmdEditorForm.FontSize())
        winPanel.Add("Button").Grid_Column(4).Name("BtnWinEdit").Width(50).Height(28).MinHeight(28).Padding("0").Cursor("Hand")
            .Content(GetLang("编辑")).FontSize(CmdEditorForm.FontSize()).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        typeHost := extra.Add("Grid").Name("SearchTypeHost").Height(168).MinHeight(168).MaxHeight(168).ClipToBounds("True")
        imgPanel := typeHost.Add("Grid").Name("ImagePanel").Height(168).VerticalAlignment("Top")
        imgPanel.Rows("32", "32", "104")
        imgRow0 := imgPanel.Add("Grid").Grid_Row(0)
        imgRow0.Cols("Auto", "6", "56", "10", "Auto", "*")
        CmdEditorForm.Label(imgRow0, "相似度(%)").Grid_Column(0).Name("SimilarTipCon").ToolTip(GetLang("百分比越高，匹配要求越严格。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        imgRow0.Add("TextBox").Grid_Column(2).Name("SimilarCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
        imgRow1 := imgPanel.Add("Grid").Grid_Row(1)
        colorMatch := imgRow0.Add("StackPanel").Grid_Column(4).Name("ColorMatchHost").Orientation("Horizontal").VerticalAlignment("Center")
        colorMatch.InjectResources('<Style x:Key="ColorMatchSwitch" TargetType="CheckBox"><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Border x:Name="Track" Width="42" Height="24" CornerRadius="12" Background="{DynamicResource ControlBorder}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><Grid><TextBlock x:Name="OffGlyph" Text="×" FontSize="15" FontWeight="Bold" Foreground="{DynamicResource TextSub}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,7,1"/><Ellipse x:Name="Thumb" Width="18" Height="18" Fill="{DynamicResource ControlBg}" HorizontalAlignment="Left" Margin="2"/></Grid></Border><ContentPresenter Grid.Column="1" VerticalAlignment="Center"/></Grid><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="OffGlyph" Property="Visibility" Value="Collapsed"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        CmdEditorForm.Label(colorMatch, "颜色匹配").Margin("0,0,6,0")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        colorMatch.Add("CheckBox").Name("ColorMatchCon").Style("{StaticResource ColorMatchSwitch}")
            .VerticalAlignment("Center").IsChecked("False")
        imgRow1.Cols("*", "8", "28", "8", "28", "8", "28")
        imgRow1.Add("ComboBox").Grid_Column(0).Name("ImagePathCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").IsEditable("True").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        imgRow1.Add("Button").Grid_Column(2).Name("ImageShotBtn").Width(28).Height(28).MinHeight(28).Padding("0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("13").Content(Chr(0xE7A8))
            .ToolTip(GetLang("截图")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        imgRow1.Add("Button").Grid_Column(4).Name("ImageSelectBtn").Width(28).Height(28).MinHeight(28).Padding("0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("13").Content(Chr(0xE8E5))
            .ToolTip(GetLang("选择图片")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        imgRow1.Add("Button").Grid_Column(6).Name("ImageClearBtn").Width(28).Height(28).MinHeight(28).Padding("0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("13").Content(Chr(0xE74D))
            .ToolTip(GetLang("清除")).Foreground("{DynamicResource ErrorColor}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        imgPrev := imgPanel.Add("Border").Grid_Row(2).Name("ImagePreviewHost")
            .Width(96).Height(80).MinWidth(96).MinHeight(80).MaxWidth(96).MaxHeight(80)
            .HorizontalAlignment("Left").VerticalAlignment("Top").Margin("0,4,0,0").ClipToBounds("True")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        imgPrev.Add("Image").Name("ImageCon").Stretch("Uniform")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        imgPanel.Add("Button").Grid_Row(2).Name("ImageProcessBtn")
            .Width(28).Height(28).MinHeight(28).Padding("0").Cursor("Hand")
            .HorizontalAlignment("Left").VerticalAlignment("Top").Margin("104,4,0,0")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Content(Chr(0xE70F)).FontSize("12").Tag("0")
            .ToolTip(GetLang("裁剪、抠除；多点找图"))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        clrPanel := typeHost.Add("Grid").Name("ColorPanel").VerticalAlignment("Top").Visibility("Collapsed")
        clrPanel.Rows("32", "32")
        clrPanel.Cols("Auto", "8", "90", "8", "20")
        CmdEditorForm.Label(clrPanel, "相似度(%)").Grid_Row(0).Grid_Column(0).Name("ColorSimilarTipCon").ToolTip(GetLang("百分比越高，匹配要求越严格。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        clrPanel.Add("TextBox").Grid_Row(0).Grid_Column(2).Name("ColorSimilarCon").Width(90).Height(28).MinHeight(28)
            .HorizontalAlignment("Left").VerticalAlignment("Center").VerticalContentAlignment("Center").Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
        CmdEditorForm.Label(clrPanel, "搜索颜色").Grid_Row(1).Grid_Column(0).ToolTip(GetLang("颜色使用六位十六进制 RGB")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        clrPanel.Add("ComboBox").Grid_Row(1).Grid_Column(2).Name("HexColorCon").Width(90).Height(28).MinHeight(28).IsEditable("True")
            .HorizontalAlignment("Left").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        clrPanel.Add("Border").Grid_Row(1).Grid_Column(4).Name("HexColorTipCon").Width(20).Height(20).Background("#FF0000")
            .BorderBrush("#FF4B5563").BorderThickness("1").VerticalAlignment("Center")

        txtPanel := typeHost.Add("Grid").Name("TextPanel").VerticalAlignment("Top").Visibility("Collapsed")
        txtPanel.Rows("22", "32")
        txtPanel.Cols("*", 8, 28)
        CmdEditorForm.Label(txtPanel, "搜索文本").Grid_Row(0).Grid_ColumnSpan(3).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        txtPanel.Add("ComboBox").Grid_Row(1).Grid_Column(0).Name("TextCon").Height(28).MinHeight(28).IsEditable("True")
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        txtPanel.Add("Button").Grid_Row(1).Grid_Column(2).Name("BtnEditSearchText").Width(28).Height(28).MinHeight(28)
            .Padding("0").Cursor("Hand").VerticalAlignment("Center")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Content(Chr(0xE70F)).FontSize("12")
            .ToolTip(GetLang("文本构造编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 行3：找到 / 未找到
        macroWrap := body.Add("StackPanel").Grid_Row(3).Grid_ColumnSpan(3).Orientation("Vertical").Margin("0,4,0,0")
        globalHeader := macroWrap.Add("StackPanel").Name("GlobalSectionHeader").Orientation("Vertical").Margin("0,4,0,4")
            .Visibility("Visible")
        globalHeader.Add("Border").Height("1").Background("{DynamicResource ControlBorder}").Margin("0,0,0,4")
        globalHeader.Add("TextBlock").Text(GetLang("执行与结果")).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        globalOpts := macroWrap.Add("Grid").Margin("0,0,0,6")
        globalOpts.Cols("*", "12", "*")
        globalLeft := globalOpts.Add("Grid").Grid_Column(0)
        globalLeft.Rows("32", "32", this.IsAll ? "0" : "32")
        globalLeft.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        CmdEditorForm.Label(globalLeft, "搜索次数").Grid_Row(0).Grid_Column(0).ToolTip(GetLang("左侧设置尝试次数，右侧设置重试前等待的毫秒数。")).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddEditCombo(globalLeft, "SearchCountCon", 0, 2)
        intervalHost := globalLeft.Add("Grid").Grid_Row(0).Grid_Column(4).Name("SearchIntervalHost")
        intervalHost.Add("TextBox").Name("SearchIntervalCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .Padding("2,0,18,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:6")
        intervalHost.Add("TextBlock").Text("ms").FontSize("8").IsHitTestVisible("False")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,1,4,0")
            .Foreground("{DynamicResource TextSub}")
        satisfyHost := globalLeft.Add("Grid").Grid_Row(2).Grid_ColumnSpan(5).Name("SatisfyCountHost")
            .Visibility(this.IsCombo ? "Visible" : "Collapsed")
        satisfyHost.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        CmdEditorForm.Label(satisfyHost, "至少个数").Grid_Column(0).ToolTip(GetLang("多目标组合时，至少命中几个目标才算成功。")).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        satisfyHost.Add("TextBox").Grid_Column(2).Name("SatisfyCountCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:4")

        allSortHost := globalLeft.Add("Grid").Grid_Row(1).Grid_ColumnSpan(5).Name("AllSortHost")
            .Visibility(this.IsAll ? "Visible" : "Collapsed")
        allSortHost.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        this.BuildAllSortField(allSortHost)

        mouseActHost := globalLeft.Add("Grid").Grid_Row(1).Grid_ColumnSpan(5).Name("MouseActHost")
            .Visibility(this.IsAll ? "Collapsed" : "Visible")
        mouseActHost.Cols(CmdEditorForm.LabelWidth(), "8", "*", "8", "*")
        CmdEditorForm.Label(mouseActHost, "鼠标动作").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        mac := mouseActHost.Add("ComboBox").Grid_Row(0).Grid_Column(2).Grid_ColumnSpan(3).Name("MouseActionTypeCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.SearchMouseActionItemStyle(mac, true)
        for t in GetLangArr(CmdEnumSearchMouseActItems(true))
            mac.Add("ComboBoxItem").Content(t)
        if (!this.IsAll || true) {
            CmdEditorForm.Label(globalLeft, "移动速度").Grid_Row(2).Grid_Column(0).Name("SpeedTipCon").ToolTip(GetLang("左侧填写移动速度，右侧填写点击次数。")).VerticalAlignment("Center").HorizontalAlignment("Left")
                .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            globalLeft.Add("TextBox").Grid_Row(2).Grid_Column(2).Name("SpeedCon").Height(28).MinHeight(28)
                .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
                .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
            globalLeft.Add("TextBox").Grid_Row(2).Grid_Column(4).Name("ClickCountCon").ToolTip(GetLang("这是鼠标点击次数。")).Height(28).MinHeight(28)
                .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
                .Padding("2,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
                .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:4")
        }
        macroRow := macroWrap.Add("Grid")
        macroRow.Cols("*", "12", "*")
        foundCol := macroRow.Add("Grid").Grid_Column(0)
        foundCol.Rows("22", "66")
        foundCol.Add("TextBlock").Grid_Row(0).Text(GetLang("找到后执行（可选）")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        foundHost := foundCol.Add("Grid").Grid_Row(1)
        foundHost.Rows("66")
        foundHost.Add("TextBox").Name("TrueMacroCon").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("66")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        foundHost.Add("Button").Name("BtnEditFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        missCol := macroRow.Add("Grid").Grid_Column(2)
        missCol.Rows("22", "66")
        missCol.Add("TextBlock").Grid_Row(0).Name("FalseMacroTipCon").Text(GetLang("未找到后执行（可选）")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        missHost := missCol.Add("Grid").Grid_Row(1).Name("FalseMacroHost")
        missHost.Rows("66")
        missHost.Add("TextBox").Name("FalseMacroCon").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("66")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        missHost.Add("Button").Name("BtnEditUnFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 行4：结果保存 | 目标点保存
        saveRow := body.Add("Grid").Grid_Row(4).Grid_ColumnSpan(3).Margin("0,6,0,0")
        saveRow.Cols("*", "12", "*")
        labelWidth := CmdEditorForm.LabelWidth()
        resCol := saveRow.Add("Grid").VerticalAlignment("Center").Cols(labelWidth, "*")
        CmdEditorForm.Label(resCol, "搜索数量").Name("ResultSaveLabel")
            .ToolTip(GetLang("找到时保存 1，未找到时保存 0；留空则不保存。"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        resCol.Add("ComboBox").Grid_Column(1).Name("ResultSaveNameCon").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Width(this.IsAll ? "{Binding ActualWidth, ElementName=SearchCountCon}" : "{Binding ActualWidth, ElementName=SpeedCon}").HorizontalAlignment("Left")
        CmdEditorForm.OutputVariablePlaceholder(resCol, "ResultSaveNameCon", "Res", 1)
        allSaveHost := saveRow.Add("Grid").Grid_Column(2).Name("AllSaveHost")
            .Visibility(this.IsAll ? "Visible" : "Collapsed")
        allSaveHost.Cols(labelWidth, "*")
        CmdEditorForm.Label(allSaveHost, "坐标数据").Name("AllSaveLabel").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddEditCombo(allSaveHost, "AllSaveNameCon", 0, 1, "{Binding ActualWidth, ElementName=SearchCountCon}")

        coordCol := saveRow.Add("Grid").Grid_Column(2).Name("CoordSaveHost").VerticalAlignment("Center")
            .Visibility(this.IsAll ? "Collapsed" : "Visible")
        coordCol.Cols(labelWidth, "*", "8", "*")
        CmdEditorForm.Label(coordCol, "目标坐标").Name("CoordSaveLabel")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        coordCol.Add("ComboBox").Grid_Column(1).Name("CoordXNameCon").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        coordCol.Add("ComboBox").Grid_Column(3).Name("CoordYNameCon").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.OutputVariablePlaceholder(coordCol, "CoordXNameCon", "Resx", 1)
        CmdEditorForm.OutputVariablePlaceholder(coordCol, "CoordYNameCon", "ResY", 3)
        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnSure", "4,0")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        winSize := 'Title="' this._EscapeXml(title) '" Width="' (this.IsCombo ? 1200 : 768) '" SizeToContent="Height"'
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', winSize)
        if (InStr(this.ui.xaml, 'Width="940"') || InStr(this.ui.xaml, 'Height="700"')) {
            cnt := 0
            this.ui.xaml := RegExReplace(this.ui.xaml, 'Width="[^"]+" Height="[^"]+"', winSize, &cnt, 1)
        }
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing").Bind(windowToken))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui
            , this.IsAll ? "#指令手册/搜索All" : "#指令手册/搜索Pro"
            , (*) => this.TriggerMacro(!this.IsAll), "!l"
            , (*) => this.OnClickTargeterBtn(), (*) => this.OnF1()
            , (*) => this.OnImageShotBtnClick(), (*) => this.SureColor())
        this.ui.BatchUpdate(CmdEditorF1Updates("area"))
        try this.ui.Update("BtnCmdTargeter", "ToolTip", GetLang("定位取色器"))
        this.ui.OnEvent("BtnEditSearchText", "Click", XamlWin.BindCurrent(this, "OnEditSearchText"))
        this.ui.OnEvent("SearchTypeCon", "SelectionChanged", ObjBindMethod(this, "OnChangeType"))
        this.ui.OnEvent("SearchModeCon", "SelectionChanged", ObjBindMethod(this, "OnSearchModeChanged"))
        this.ui.OnEvent("BtnAddTarget", "Click", ObjBindMethod(this, "OnAddTarget"))
        this.ui.OnEvent("TargetList", "SelectionChanged", ObjBindMethod(this, "OnTargetSelected"))
        this.ui.OnEvent("BtnPreviewArea", "Click", ObjBindMethod(this, "OnClickPreviewArea"))
        this.ui.OnEvent("SearchCountCon", "LostFocus", ObjBindMethod(this, "OnChangeType"))
        this.ui.OnEvent("SearchCountCon", "TextChanged", ObjBindMethod(this, "OnChangeType"))
        this.ui.OnEvent("SearchCountCon", "SelectionChanged", ObjBindMethod(this, "OnChangeType"))
        if (!this.IsAll)
            this.ui.OnEvent("MouseActionTypeCon", "SelectionChanged", ObjBindMethod(this, "OnChangeType"))
        this.ui.OnEvent("HexColorCon", "TextChanged", ObjBindMethod(this, "OnHexColorChange"))
        this.ui.OnEvent("ImageShotBtn", "Click", ObjBindMethod(this, "OnImageShotBtnClick"))
        this.ui.OnEvent("ImageSelectBtn", "Click", ObjBindMethod(this, "OnClickSetPicBtn"))
        this.ui.OnEvent("ImageClearBtn", "Click", ObjBindMethod(this, "OnClickClearPicBtn"))
        this.ui.OnEvent("ImagePathCon", "TextChanged", ObjBindMethod(this, "OnImagePathChanged"))
        this.ui.OnEvent("ImageProcessBtn", "Click", ObjBindMethod(this, "OnClickImageProcessBtn"))
        this.ui.OnEvent("BtnWinEdit", "Click", ObjBindMethod(this, "OnClickWinEditBtn"))
        this.ui.OnEvent("BtnEditFoundMacro", "Click", ObjBindMethod(this, "OnEditFoundMacroBtnClick"))
        this.ui.OnEvent("BtnEditUnFoundMacro", "Click", ObjBindMethod(this, "OnEditUnFoundMacroBtnClick"))
        this.ui.OnEvent("BtnSure", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("StartPosXCon", "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this.ui.OnEvent("StartPosYCon", "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this.ui.OnEvent("EndPosXCon", "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        this.ui.OnEvent("EndPosYCon", "LostFocus", ObjBindMethod(this, "RefreshPreviewArea"))
        if (!this.IsAll)
            this.ui.Update("MouseActionTypeCon", "SelectedIndex", "1")
    }

    _AddEditCombo(parent, name, row, col, width := "") {
        c := parent.Add("ComboBox").Grid_Row(row).Grid_Column(col).Name(name).Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center")
            .IsEditable("True").FontSize(CmdEditorForm.FontSize()).SetProp("Panel.ZIndex", "2")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        if (width != "")
            c.Width(width).HorizontalAlignment("Left")
        else
            c.HorizontalAlignment("Stretch")
    }

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        if (!IsObject(this.ui))
            return
        this.ui.Update(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this.ui.Update(comboName, "AddItem", it)
        }
        this.ui.Update(comboName, "Text", text)
    }

    _ToggleInt(v) {
        return (v == 1 || v == "1" || v == true || v == "True") ? 1 : 0
    }

    _IsChecked(name) {
        v := IsObject(this.ui) ? this.ui.Query(name) : ""
        return v == "True" || v == "1" || v == 1
    }

    _TypeIndex() {
        v := IsObject(this.ui) ? this.ui.Query("SearchTypeCon>SelectedIndex") : ""
        ; 建窗之前 Query 一律拿空串（XAMLHost 还没有句柄），此时按数据里的搜索类型兜底，
        ; 否则所有「窗口xxx」都会被误判成屏幕模式。
        if (v == "" || !IsNumber(v))
            return (IsObject(this.Data) && ObjHasOwnProp(this.Data, "SearchType"))
                ? CmdEnumSearch(this.Data.SearchType) : CmdEnumSearchNames()[1]
        return CmdEnumFromIndex(v, CmdEnumSearchNames())
    }

    ; 窗口类搜索（在窗口内后台取点）。判断只认搜索类型，不去问控件。
    _IsWinType(t) {
        return t == "窗口图片" || t == "窗口颜色" || t == "窗口文本"
    }

    _MouseActItems(isWin) => GetLangArr(CmdEnumSearchMouseActItems(true))

    _MouseActNames(isWin) => CmdEnumSearchMouseActValues(true)

    _MouseActIndex(isWin, sel) {
        key := GetLangKey(Trim(String(sel)))
        if (key == "后台鼠标至目标点击" || key == "后台鼠标至目标双击")
            return 2
        act := CmdEnumMouseAct(sel)
        ; 旧窗口搜索的「移动至目标」实际为后台左击，编辑时保留其动作。
        if (isWin && act == "移动至目标")
            return 2
        return CmdEnumSearchMouseActIndex(act, true)
    }

    _SetImage(path) {
        if (!IsObject(this.ui))
            return
        this.ui.Update("ImageCon", "Source", path != "" ? StrReplace(path, "\", "/") : "")
    }

    ; ---- 多点找图 / 图片处理 ----
    OnClickImageProcessBtn(*) {
        path := ""
        try path := String(XamlValueBridge(this.ui, "ImagePathCon").Value)
        if (!FileExist(path))
            path := ""
        points := path == "" ? [] : this.MultiPointData
        seeds := path == "" ? [] : this.MultiPointSeedData
        superSeeds := path == "" ? [] : this.SuperMultiPointSeedData
        matchMode := path == "" ? "" : this.MultiPointMode
        ignoreData := path == "" ? "" : this.SuperMultiPointIgnoreData
        tol := path == "" ? 8 : this.MultiPointTolerance
        superTol := path == "" ? 8 : this.SuperMultiPointTolerance
        if (!IsObject(this.ImageProcessGui))
            this.ImageProcessGui := ImageProcessGui(!this.IsAll)
        this.ImageProcessGui.SureAction := (points, seeds, tol, matchMode, superSeeds, superTol, ignoreData) =>
            this.ApplyMultiPoint(points, seeds, tol, matchMode, superSeeds, superTol, ignoreData)
        this.ImageProcessGui.CropAction := (newPath, points := "", seeds := "", superSeeds := "", ignoreData := "") =>
            this.ApplyCroppedImage(newPath, points, seeds, superSeeds, ignoreData)
        this.ImageProcessGui.ReleaseAction := () => this._ReleaseImageSource()
        this.ImageProcessGui.ImageSelectAction := (newPath) => this.OnProcessImageSelected(newPath)
        this.ImageProcessGui.OwnerHwnd := this.Hwnd()
        this.ImageProcessGui.ShowGui(path, points, seeds
            , tol, matchMode, superSeeds, superTol, ignoreData)
    }

    ApplyMultiPoint(points, seeds, tol, matchMode := "", superSeeds := "", superTol := 8, ignoreData := "") {
        this.MultiPointData := IsObject(points) ? points.Clone() : []
        this.MultiPointSeedData := IsObject(seeds) ? seeds.Clone() : []
        this.SuperMultiPointSeedData := IsObject(superSeeds) ? superSeeds.Clone() : []
        this.SuperMultiPointIgnoreData := String(ignoreData)
        this.MultiPointTolerance := tol
        this.SuperMultiPointTolerance := superTol
        this.MultiPointMode := matchMode
        this.Data.MultiPointData := this.MultiPointData
        this.Data.MultiPointSeedData := this.MultiPointSeedData
        this.Data.SuperMultiPointSeedData := this.SuperMultiPointSeedData
        this.Data.SuperMultiPointIgnoreData := this.SuperMultiPointIgnoreData
        this.Data.MultiPointTolerance := this.MultiPointTolerance
        this.Data.SuperMultiPointTolerance := this.SuperMultiPointTolerance
        this.Data.MultiPointMode := matchMode
        this._SyncImageProcessBtn()
        this._SetImage(String(XamlValueBridge(this.ui, "ImagePathCon").Value))
    }

    ApplyCroppedImage(newPath, points := "", seeds := "", superSeeds := "", ignoreData := "") {
        this.Data.SearchImagePath := newPath
        if (IsObject(points))
            this.MultiPointData := points.Clone()
        if (IsObject(seeds))
            this.MultiPointSeedData := seeds.Clone()
        if (IsObject(superSeeds))
            this.SuperMultiPointSeedData := superSeeds.Clone()
        this.SuperMultiPointIgnoreData := String(ignoreData)
        if ((this.MultiPointMode == "multi" && this.MultiPointData.Length < 1)
            || (this.MultiPointMode == "super" && this.SuperMultiPointSeedData.Length < 1))
            this.MultiPointMode := ""
        if (this.Data) {
            this.Data.MultiPointData := this.MultiPointData
            this.Data.MultiPointSeedData := this.MultiPointSeedData
            this.Data.SuperMultiPointSeedData := this.SuperMultiPointSeedData
            this.Data.SuperMultiPointIgnoreData := this.SuperMultiPointIgnoreData
            this.Data.MultiPointTolerance := this.MultiPointTolerance
            this.Data.SuperMultiPointTolerance := this.SuperMultiPointTolerance
            this.Data.MultiPointMode := this.MultiPointMode
        }
        this._SyncImageProcessBtn()
        try this.ui.Update("ImagePathCon", "Text", newPath)
        this._SetImage(newPath)
    }

    _SyncImageProcessBtn() {
        if (!IsObject(this.ui))
            return
        matchMode := this.MultiPointMode
        if ((matchMode == "multi" && this.MultiPointData.Length < 1)
            || (matchMode == "super" && this.SuperMultiPointSeedData.Length < 1))
            matchMode := ""
        on := matchMode == "multi" || matchMode == "super"
        try this.ui.Update("ImageProcessBtn", "Content", Chr(0xE70F))
        try this.ui.Update("ImageProcessBtn", "Tag", on ? "1" : "0")
        try this.ui.Update("ImageProcessBtn", "ToolTip", on
            ? (matchMode == "super"
                ? Format(GetLang("超多点找图：{} 个基准色，容差 {}")
                    , this.SuperMultiPointSeedData.Length, this.SuperMultiPointTolerance)
                : Format(GetLang("多点找图：{} 个点，容差 {}")
                    , this.MultiPointData.Length, this.MultiPointTolerance))
            : GetLang("裁剪、抠除；多点找图"))
        if (on) {
            try this.ui.Update("ImageProcessBtn", "Background", "{DynamicResource ActionBg}")
            try this.ui.Update("ImageProcessBtn", "BorderBrush", "{DynamicResource ActionStroke}")
            try this.ui.Update("ImageProcessBtn", "Foreground", "{DynamicResource ActionText}")
        } else {
            try this.ui.Update("ImageProcessBtn", "Background", "{DynamicResource ControlBg}")
            try this.ui.Update("ImageProcessBtn", "BorderBrush", "{DynamicResource ControlBorder}")
            try this.ui.Update("ImageProcessBtn", "Foreground", "{DynamicResource TextMain}")
        }
    }

    SetConArrState(ConArr, isEnabled, state) {
        prop := isEnabled ? "IsEnabled" : "Visibility"
        val := isEnabled ? (state ? "True" : "False") : (state ? "Visible" : "Collapsed")
        for name in ConArr
            this.ui.Update(name, prop, val)
    }

    BuildAllSortField(coord) {
        CmdEditorForm.Label(coord, "搜索顺序").Grid_Row(0).ToolTip(GetLang("决定匹配坐标在结果数组中的排列顺序。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sort := coord.Add("ComboBox").Grid_Row(0).Grid_Column(2).Grid_ColumnSpan(3).Name("AllSortCon").Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        for label in GetLangArr(this.SortOrders)
            sort.Add("ComboBoxItem").Content(label)
    }

    BuildAllArrayField(saveRow) {
        coord := saveRow.Add("Grid").Grid_Column(2)
        coord.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(coord, "坐标数据").Name("AllSaveLabel").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddEditCombo(coord, "AllSaveNameCon", 0, 1, "{Binding ActualWidth, ElementName=SearchCountCon}")
    }

    OnSearchModeChanged(*) {
        if (this._comboGuard > 0)
            return
        idx := this.ui.Query("SearchModeCon>SelectedIndex")
        if (!IsNumber(idx))
            return
        mode := Integer(idx)
        this._isAll := (mode == 1)
        this._isCombo := (mode == 2)
        useArray := this.IsAll || this.IsCombo
        this.ui.Update("Window", "Width", this.IsCombo ? "1200" : "768")
        this.ui.Update("TargetListPanel", "Visibility", this.IsCombo ? "Visible" : "Collapsed")
        this.ui.Update("SatisfyCountHost", "Visibility", this.IsCombo ? "Visible" : "Collapsed")
        this.ui.Update("AllSortHost", "Visibility", useArray ? "Visible" : "Collapsed")
        this.ui.Update("MouseActHost", "Visibility", useArray ? "Collapsed" : "Visible")
        this.ui.Update("AllSaveHost", "Visibility", useArray ? "Visible" : "Collapsed")
        this.ui.Update("CoordSaveHost", "Visibility", useArray ? "Collapsed" : "Visible")
        speedVis := useArray ? "Collapsed" : "Visible"
        this.ui.Update("SpeedTipCon", "Visibility", speedVis)
        this.ui.Update("SpeedCon", "Visibility", speedVis)
        this.ui.Update("ClickCountCon", "Visibility", speedVis)
        if (this.IsCombo) {
            if (!IsObject(this.TargetList) || this.TargetList.Length == 0)
                this.TargetList := [this._CreateDefaultTarget()]
            this.CurTarget := 1
            this._RebuildTargetList()
        }
    }

    _CreateDefaultTarget() {
        return {
            SearchType: "屏幕图片",
            SearchImagePath: "",
            SearchColor: "",
            SearchText: "",
            Similar: "0.8",
            StartPosX: "0",
            StartPosY: "0",
            EndPosX: String(A_ScreenWidth),
            EndPosY: String(A_ScreenHeight),
            WinInfo: ""
        }
    }

    _RebuildTargetList() {
        if (!IsObject(this.ui))
            return
        this.ui.Update("TargetList", "ClearItems", "")
        for idx, t in this.TargetList {
            label := GetLang("目标") " " idx " (" (ObjHasOwnProp(t, "SearchType") ? t.SearchType : "") ")"
            this.ui.Update("TargetList", "AddItem", label)
        }
        this._comboGuard++
        this.ui.Update("TargetList", "SelectedIndex", String(this.CurTarget - 1))
        this._comboGuard--
    }

    _SaveTargetFromUI(t) {
        if (!IsObject(t) || !IsObject(this.ui))
            return
        t.SearchImagePath := this.ui.Query("ImagePathCon")
        t.SearchColor := this.ui.Query("HexColorCon")
        t.SearchText := this.ui.Query("TextCon")
        t.Similar := this.ui.Query("SimilarCon")
        t.StartPosX := this.ui.Query("StartPosXCon")
        t.StartPosY := this.ui.Query("StartPosYCon")
        t.EndPosX := this.ui.Query("EndPosXCon")
        t.EndPosY := this.ui.Query("EndPosYCon")
        t.WinInfo := this.ui.Query("WinInfoCon")
    }

    _LoadTargetToUI(t) {
        if (!IsObject(t) || !IsObject(this.ui))
            return
        this._comboGuard++
        if (ObjHasOwnProp(t, "SearchType"))
            this.ui.Update("SearchTypeCon", "SelectedIndex", String(CmdEnumIndex(t.SearchType, CmdEnumSearchNames())))
        this.ui.Update("ImagePathCon", "Text", ObjHasOwnProp(t, "SearchImagePath") ? t.SearchImagePath : "")
        this.ui.Update("HexColorCon", "Text", ObjHasOwnProp(t, "SearchColor") ? t.SearchColor : "")
        this.ui.Update("TextCon", "Text", ObjHasOwnProp(t, "SearchText") ? t.SearchText : "")
        this.ui.Update("SimilarCon", "Text", ObjHasOwnProp(t, "Similar") ? t.Similar : "0.8")
        this.ui.Update("StartPosXCon", "Text", ObjHasOwnProp(t, "StartPosX") ? t.StartPosX : "0")
        this.ui.Update("StartPosYCon", "Text", ObjHasOwnProp(t, "StartPosY") ? t.StartPosY : "0")
        this.ui.Update("EndPosXCon", "Text", ObjHasOwnProp(t, "EndPosX") ? t.EndPosX : String(A_ScreenWidth))
        this.ui.Update("EndPosYCon", "Text", ObjHasOwnProp(t, "EndPosY") ? t.EndPosY : String(A_ScreenHeight))
        this.ui.Update("WinInfoCon", "Text", ObjHasOwnProp(t, "WinInfo") ? t.WinInfo : "")
        this._comboGuard--
        this._ImagePathLast := ""
        this._SetImage(ObjHasOwnProp(t, "SearchImagePath") ? t.SearchImagePath : "")
    }

    OnAddTarget(*) {
        if (!IsObject(this.TargetList))
            this.TargetList := []
        if (this.CurTarget >= 1 && this.CurTarget <= this.TargetList.Length)
            this._SaveTargetFromUI(this.TargetList[this.CurTarget])
        this.TargetList.Push(this._CreateDefaultTarget())
        this.CurTarget := this.TargetList.Length
        this._RebuildTargetList()
        this._LoadTargetToUI(this.TargetList[this.CurTarget])
    }

    OnTargetSelected(*) {
        if (this._comboGuard > 0)
            return
        idx := this.ui.Query("TargetList>SelectedIndex")
        if (!IsNumber(idx))
            return
        n := Integer(idx) + 1
        if (n >= 1 && n <= this.TargetList.Length && n != this.CurTarget) {
            if (this.CurTarget >= 1 && this.CurTarget <= this.TargetList.Length)
                this._SaveTargetFromUI(this.TargetList[this.CurTarget])
            this.CurTarget := n
            this._LoadTargetToUI(this.TargetList[this.CurTarget])
        }
    }

    Init(cmd) {
        this._currentCmd := cmd
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial(this.CommandName)
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this.DLVariableArr := GetGuiVarArr()
        this._coordinateIsWin := -1
        this._SyncFromFirstTarget()
        if (!this.CheckIfDataValid())
            return

        if (ObjHasOwnProp(this.Data, "SearchMode")) {
            this._isAll := (this.Data.SearchMode == 1)
            this._isCombo := (this.Data.SearchMode == 2)
        }
        this._comboGuard++
        this.ui.Update("SearchModeCon", "SelectedIndex", this.IsCombo ? "2" : (this.IsAll ? "1" : "0"))
        this._comboGuard--
        this.ui.Update("SearchTypeCon", "SelectedIndex", String(CmdEnumIndex(this.Data.SearchType, CmdEnumSearchNames())))
        this.ui.Update("SimilarCon", "Text", this.Data.Similar)
        this.ui.Update("ColorMatchCon", "IsChecked", SearchColorMatchOn(this.Data) ? "True" : "False")
        this.ui.Update("ColorSimilarCon", "Text", this.Data.Similar)
        this.ui.Update("WinInfoCon", "Text", this.Data.WinInfo)
        this.MultiPointData := ObjHasOwnProp(this.Data, "MultiPointData") && IsObject(this.Data.MultiPointData)
            ? this.Data.MultiPointData.Clone() : []
        this.MultiPointSeedData := ObjHasOwnProp(this.Data, "MultiPointSeedData") && IsObject(this.Data.MultiPointSeedData)
            ? this.Data.MultiPointSeedData.Clone() : []
        this.SuperMultiPointSeedData := SearchSuperMultiPointSeedData(this.Data).Clone()
        this.SuperMultiPointIgnoreData := SearchSuperMultiPointIgnoreData(this.Data)
        this.MultiPointTolerance := ObjHasOwnProp(this.Data, "MultiPointTolerance") ? this.Data.MultiPointTolerance : 8
        this.SuperMultiPointTolerance := ObjHasOwnProp(this.Data, "SuperMultiPointTolerance")
            ? this.Data.SuperMultiPointTolerance : 8
        this.MultiPointMode := SearchMatchMode(this.Data)
        this._SyncImageProcessBtn()
        this._SetCombo("ImagePathCon", this.DLVariableArr, this.Data.SearchImagePath)
        this._SetImage(this.Data.SearchImagePath)
        this._SetCombo("HexColorCon", GetGuiVarArr("color"), GetBuiltinVarName(this.Data.SearchColor, true))
        this._SetCombo("TextCon", GetGuiVarArr("text"), GetBuiltinVarName(this.Data.SearchText, true))
        this.ui.Update("StartPosXCon", "Text", GetLang(this.Data.StartPosX))
        this.ui.Update("StartPosYCon", "Text", GetLang(this.Data.StartPosY))
        this.ui.Update("EndPosXCon", "Text", GetLang(this.Data.EndPosX))
        this.ui.Update("EndPosYCon", "Text", GetLang(this.Data.EndPosY))
        this._SetCombo("SearchCountCon", [GetLang("无限")], this.Data.SearchCount == -1 ? GetLang("无限") : this.Data.SearchCount)
        this.ui.Update("SearchIntervalCon", "Text", this.Data.SearchInterval)
        if (!this.IsAll && !this.IsCombo) {
            this.ui.Update("SpeedCon", "Text", this.Data.Speed)
            this.ui.Update("ClickCountCon", "Text", CmdEnumMouseAct(this.Data.MouseActionType) == "移动至目标点击2次" || GetLangKey(String(this.Data.MouseActionType)) == "后台鼠标至目标双击" ? 2 : this.Data.ClickCount)
        }
        this.ui.Update("TrueMacroCon", "Text", GetLangMacro(this.Data.TrueMacro, 1))
        this.ui.Update("FalseMacroCon", "Text", GetLangMacro(this.Data.FalseMacro, 1))
        this._SetCombo("ResultSaveNameCon", this.DLVariableArr, cmd != "" && this.Data.ResultToggle ? this.Data.ResultSaveName : "")
        if (!this.IsAll && !this.IsCombo) {
            this._SetCombo("CoordXNameCon", this.DLVariableArr, cmd != "" && this.Data.CoordToogle ? this.Data.CoordXName : "")
            this._SetCombo("CoordYNameCon", this.DLVariableArr, cmd != "" && this.Data.CoordToogle ? this.Data.CoordYName : "")

            ; 建窗之前 Query 取不到 SearchTypeCon 的值，搜索模式按数据里的类型判断，
            ; 否则窗口类搜索会被当成屏幕模式，随后模式切换事件再把已保存的鼠标动作清成无动作。
            isWin := this._IsWinType(CmdEnumSearch(this.Data.SearchType))
            this.LastIsWin := isWin
            this._ApplyMouseActionItems(isWin, this.Data.MouseActionType)
        }
        this.PreviewShowing := false
        this._ApplyAreaPreviewChrome()
        this.OnChangeType()
    }

    _SyncFromFirstTarget() {
        data := this.Data
        data.SearchMode := this.IsCombo ? 2 : (this.IsAll ? 1 : 0)
        if (!ObjHasOwnProp(data, "SearchTargetArr") || !IsObject(data.SearchTargetArr) || data.SearchTargetArr.Length < 1)
            return
        t := data.SearchTargetArr[1]
        for key in ["SearchType", "WinInfo", "SearchColor", "SearchText", "SearchImagePath", "Similar", "ColorMatch", "OCRType", "OcrEngine", "SearchImageType", "Adaptive", "StartPosX", "StartPosY", "EndPosX", "EndPosY"] {
            if (ObjHasOwnProp(t, key))
                data.%key% := t.%key%
        }
        data.OcrEngine := OcrEngineValue(t)
        for key in ["MultiPointData", "MultiPointSeedData", "SuperMultiPointSeedData"
            , "SuperMultiPointIgnoreData", "MultiPointTolerance", "SuperMultiPointTolerance", "MultiPointMode"] {
            if (ObjHasOwnProp(t, key))
                data.%key% := t.%key%
        }
    }

    _ApplyMouseActionItems(isWin, sel) {
        items := this._MouseActItems(isWin)
        this.ui.Update("MouseActionTypeCon", "ClearItems", "")
        for t in items
            this.ui.Update("MouseActionTypeCon", "AddItem", t)
        idx := Max(0, Min(3, this._MouseActIndex(isWin, sel)))
        this.ui.Update("MouseActionTypeCon", "SelectedIndex", String(idx))
    }

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        CommandStr := CorrectRemark(CommandStr, this.ui.Query("RemarkCon"))
        return CommandStr
    }

    CheckIfDataValid() {
        if (!ObjHasOwnProp(this.Data, "SearchImagePath")) {
            RmtDialog.Info(GetLang("这条指令不完整，请删除"))
            return false
        }
        return true
    }

    CheckIfValid() {
        sx := this.ui.Query("StartPosXCon")
        sy := this.ui.Query("StartPosYCon")
        ex := this.ui.Query("EndPosXCon")
        ey := this.ui.Query("EndPosYCon")
        curType := this._TypeIndex()
        isImage := curType == "屏幕图片" || curType == "窗口图片"
        isText := curType == "屏幕文本" || curType == "窗口文本"
        isWin := this._IsWinType(curType)

        if (IsNumber(sx) && IsNumber(sy) && IsNumber(ex) && IsNumber(ey)) {
            if (Number(sx) > Number(ex) || Number(sy) > Number(ey)) {
                RmtDialog.Info(GetLang("起始坐标不能大于终止坐标"))
                return false
            }
        }

        countText := this.ui.Query("SearchCountCon")
        if (countText != GetLang("无限") && (!IsNumber(countText) || Number(countText) <= 0)) {
            RmtDialog.Info(GetLang("搜索次数请输入大于0的数字"))
            return false
        }

        imgPath := this.ui.Query("ImagePathCon")
        if (isImage && imgPath == "") {
            RmtDialog.Info(GetLang("请设置搜索图片"))
            return false
        }
        if (isImage && IsNumber(sx) && IsNumber(sy) && IsNumber(ex) && IsNumber(ey) && imgPath != "" && FileExist(imgPath)) {
            size := GetImageSize(imgPath)
            if (size[1] > Number(ex) - Number(sx) || size[2] > Number(ey) - Number(sy)) {
                RmtDialog.Info(GetLang("搜索范围不能小于图片大小"))
                return false
            }
        }
        if (isText && IsNumber(sx) && IsNumber(sy) && IsNumber(ex) && IsNumber(ey)) {
            if (Number(sx) == Number(ex) || Number(sy) == Number(ey)) {
                RmtDialog.Info(GetLang("搜索文本时：搜索范围中起始坐标不能和终止坐标相同"))
                return false
            }
        }
        if (isWin && this.ui.Query("WinInfoCon") == "") {
            RmtDialog.Info(GetLang("目标窗口不能为空"))
            return false
        }
        if ((Trim(this.ui.Query("ResultSaveNameCon")) != "") && !CheckVarNameIfValid(this.ui.Query("ResultSaveNameCon")))
            return false

        if (!this.IsAll && !this.IsCombo) {
            for field in ["CoordXNameCon", "CoordYNameCon"] {
                if (Trim(this.ui.Query(field)) != "" && !CheckVarNameIfValid(this.ui.Query(field)))
                    return false
            }
            hasX := Trim(this.ui.Query("CoordXNameCon")) != ""
            hasY := Trim(this.ui.Query("CoordYNameCon")) != ""
            if (hasX != hasY) {
                RmtDialog.Info(GetLang("请同时填写 X、Y 坐标变量，或同时留空。"))
                return false
            }
            mIdx := this.ui.Query("MouseActionTypeCon>SelectedIndex")
            ma := CmdEnumFromIndex(mIdx, this._MouseActNames(isWin))
            if (ma != "无动作" && !isWin) {
                spd := this.ui.Query("SpeedCon")
                if (!IsNumber(spd) || Number(spd) < 0 || Number(spd) > 100) {
                    RmtDialog.Info(GetLang("移动速度请输入0~100的数字"))
                    return false
                }
            }
        }
        return true
    }

    SaveSearchData() {
        data := this.Data
        data.SearchMode := this.IsCombo ? 2 : (this.IsAll ? 1 : 0)
        data.SearchImagePath := this.ui.Query("ImagePathCon")
        data.Similar := (this._TypeIndex() == "屏幕颜色" || this._TypeIndex() == "窗口颜色") ? this.ui.Query("ColorSimilarCon") : this.ui.Query("SimilarCon")
        data.OCRType := 1
        data.OcrEngine := ""
        data.SearchImageType := SearchImageDefaultType()
        data.ColorMatch := this._IsChecked("ColorMatchCon") ? 1 : 0
        data.MultiPointData := this.MultiPointData
        data.MultiPointSeedData := this.MultiPointSeedData
        data.SuperMultiPointSeedData := this.SuperMultiPointSeedData
        data.SuperMultiPointIgnoreData := this.SuperMultiPointIgnoreData
        data.MultiPointTolerance := this.MultiPointTolerance
        data.SuperMultiPointTolerance := this.SuperMultiPointTolerance
        data.MultiPointMode := this.MultiPointMode
        data.SearchType := this._TypeIndex()
        data.WinInfo := this.ui.Query("WinInfoCon")
        data.SearchColor := GetBuiltinVarName(this.ui.Query("HexColorCon"))
        data.SearchText := GetBuiltinVarName(this.ui.Query("TextCon"))
        data.StartPosX := GetBuiltinVarName(this.ui.Query("StartPosXCon"))
        data.StartPosY := GetBuiltinVarName(this.ui.Query("StartPosYCon"))
        data.EndPosX := GetBuiltinVarName(this.ui.Query("EndPosXCon"))
        data.EndPosY := GetBuiltinVarName(this.ui.Query("EndPosYCon"))
        data.SearchCount := this.ui.Query("SearchCountCon") == GetLang("无限") ? -1 : this.ui.Query("SearchCountCon")
        data.SearchInterval := this.ui.Query("SearchIntervalCon")
        if (!this.IsAll && !this.IsCombo) {
            ; 窗口模式的下拉项是「后台点击/后台双击」，存值与屏幕模式不同，按模式取表
            isWin := this._IsWinType(this._TypeIndex())
            mIdx := this.ui.Query("MouseActionTypeCon>SelectedIndex")
            data.MouseActionType := CmdEnumFromIndex(mIdx, this._MouseActNames(isWin))
            data.ClickCount := this.ui.Query("ClickCountCon")
            data.Speed := this.ui.Query("SpeedCon")
        }
        data.TrueMacro := GetLangMacro(this.ui.Query("TrueMacroCon"), 2)
        data.FalseMacro := GetLangMacro(this.ui.Query("FalseMacroCon"), 2)
        data.ResultToggle := (Trim(this.ui.Query("ResultSaveNameCon")) != "") ? 1 : 0
        data.ResultSaveName := GetVarName(this.ui.Query("ResultSaveNameCon"))
        data.TrueValue := 1
        data.FalseValue := 0
        if (!this.IsAll && !this.IsCombo) {
            data.CoordToogle := Trim(this.ui.Query("CoordXNameCon")) != "" && Trim(this.ui.Query("CoordYNameCon")) != "" ? 1 : 0
            data.CoordXName := GetVarName(this.ui.Query("CoordXNameCon"))
            data.CoordYName := GetVarName(this.ui.Query("CoordYNameCon"))
        }
        data.SearchTargetArr := []
        if (data.ResultToggle)
            MySoftData.GlobalVariMap[data.ResultSaveName] := true
        if (data.CoordToogle) {
            MySoftData.GlobalVariMap[data.CoordXName] := true
            MySoftData.GlobalVariMap[data.CoordYName] := true
        }
        SaveMacroCMDData(data)
    }

    ToggleFunc(state) {
        MacroAction := (*) => this.TriggerMacro(!this.IsAll)
        if (state) {
            SetTimer this.PosAction, 100
            Hotkey("!l", MacroAction, "On")
            Hotkey("F1", (*) => this.OnF1(), "On")
            Hotkey("F2", (*) => this.OnImageShotBtnClick(), "On")
            Hotkey("F3", (*) => this.SureColor(), "On")
        }
        else {
            SetTimer this.PosAction, 0
            try TogSelectArea(false)
            Hotkey("!l", MacroAction, "Off")
            Hotkey("F1", (*) => this.OnF1(), "Off")
            Hotkey("F2", (*) => this.OnImageShotBtnClick(), "Off")
            Hotkey("F3", (*) => this.SureColor(), "Off")
        }
    }

    RefreshMouseInfo(*) {
        try {
            CoordMode("Mouse", "Screen")
            MouseGetPos &mouseX, &mouseY
            if (this._TypeIndex() == "窗口图片" || this._TypeIndex() == "窗口颜色" || this._TypeIndex() == "窗口文本") {
                PosArr := GetMouseWindowClientPosition()
                this.ui.Update("MousePosCon", "Text", Format("{},{}", PosArr[1], PosArr[2]))
            }
            else
                this.ui.Update("MousePosCon", "Text", Format("{},{}", mouseX, mouseY))
            CoordMode("Pixel", "Screen")
            Color := PixelGetColor(mouseX, mouseY, "Slow")
            ColorText := StrReplace(Color, "0x", "")
            this.ui.Update("MouseColorCon", "Text", ColorText)
            this.ui.Update("MouseColorTipCon", "Background", "#" ColorText)
            this.ui.Update("MouseColorTipCon", "BorderBrush", this._SwatchContrastStroke(ColorText))
            this.ui.Update("MouseColorTipCon", "BorderThickness", "1")
        }
        catch {
            ; 鼠标越界 / 窗口已关 / 取色失败都属正常情况，定时刷新不该抛错刷日志
        }
    }

    OnChangeType(*) {
        curType := this._TypeIndex()
        isImage := curType == "屏幕图片" || curType == "窗口图片"
        isColor := curType == "屏幕颜色" || curType == "窗口颜色"
        isText := curType == "屏幕文本" || curType == "窗口文本"
        isWin := this._IsWinType(curType)
        if (this._coordinateIsWin != isWin) {
            this._coordinateIsWin := isWin
            for field in ["StartPosX", "StartPosY", "EndPosX", "EndPosY"] {
                items := isWin ? this.DLVariableArr : GetGuiVarArr(StrLower(SubStr(field, -1)))
                this._SetCombo(field "Con", items, this.ui.Query(field "Con"))
            }
        }
        isInfinite := this.ui.Query("SearchCountCon") == GetLang("无限")
        this.SetConArrState(this.ImageVariArr, false, isImage)
        this.ui.Update("SearchTypeHost", "Height", isImage ? "168" : "64")
        this.ui.Update("SearchTypeHost", "MinHeight", isImage ? "168" : "64")
        this.ui.Update("SearchTypeHost", "MaxHeight", isImage ? "168" : "64")
        this.ui.Update("ColorMatchHost", "Visibility", isImage && (this.IsAll || SearchImageDefaultType() == 1) ? "Visible" : "Collapsed")
        this.SetConArrState(this.ColorArr, false, isColor)
        this.SetConArrState(this.TextArr, false, isText)
        if (isColor)
            this.ui.Update("ColorSimilarCon", "Text", this.ui.Query("SimilarCon"))
        else if (isImage) {
            cs := this.ui.Query("ColorSimilarCon")
            if (cs != "")
                this.ui.Update("SimilarCon", "Text", cs)
        }
        this._SetWinInfoVisible(isWin)
        this.ui.Update("PosLabelCon", "Text", isWin ? GetLang("窗口坐标") : GetLang("屏幕坐标"))
        this.SetConArrState(this.FalseConArr, true, !isInfinite)
        if (isColor)
            this._ApplyColorSwatch()
        if (!this.IsAll && this.LastIsWin != "" && this.LastIsWin != isWin) {
            ; 屏幕/窗口切换时保留当前动作，避免重建列表后选择丢失：
            ; 打开窗口时这条晚于 Init 执行，清掉就等于把刚读出来的动作弄丢。
            prevIdx := this.ui.Query("MouseActionTypeCon>SelectedIndex")
            if (IsNumber(prevIdx))
                this._ApplyMouseActionItems(isWin, CmdEnumFromIndex(prevIdx, this._MouseActNames(this.LastIsWin)))
        }
        countText := this.ui.Query("SearchCountCon")
        countValue := countText == GetLang("无限") ? -1 : countText
        this.SetConArrState(this.CountTogArr, false, IsNumber(countValue) && (countValue == -1 || countValue > 1))
        if (!this.IsAll && !this.IsCombo) {
            mIdx := this.ui.Query("MouseActionTypeCon>SelectedIndex")
            ma := CmdEnumFromIndex(mIdx, this._MouseActNames(isWin))
            this.SetConArrState(this.MouseSpeedArr, false, ma != "无动作" && !isWin)
            this.SetConArrState(this.MouseClickArr, false, (ma == "移动并左击" || ma == "移动至目标右键点击1次"))
        }
        if (this.IsAll)
            this.ui.Update("AllSaveLabel", "ToolTip", GetLang(isWin
                ? "保存为坐标数组，每项为 [X, Y]，使用窗口坐标。"
                : "保存为坐标数组，每项为 [X, Y]，使用屏幕坐标。"))
        else
            this.ui.Update("CoordSaveLabel", "ToolTip", GetLang(isWin
                ? "保存目标的窗口 X、Y 坐标；两项留空则不保存。"
                : "保存目标的屏幕 X、Y 坐标；两项留空则不保存。"))
        this.LastIsWin := isWin
        this.RefreshPreviewArea()
    }

    _CloseTextBuilder() {
        if (IsObject(this._textBuilder))
            this._textBuilder._CloseWindow()
        this._textBuilder := ""
    }

    OnEditSearchText(*) {
        if (!IsObject(this.ui))
            return
        this._CloseTextBuilder()
        owner := this.ui
        builder := this._textBuilder := CharVarEditGui()
        builder.OwnerHwnd := this.Hwnd()
        builder.ParentTile := this.ParentTile
        builder.SureBtnAction := (text) => this.ui == owner ? this.ui.Update("TextCon", "Text", text) : ""
        builder.ShowGui(this.ui.Query("TextCon"))
    }

    OnHexColorChange(*) {
        this._ApplyColorSwatch()
    }

    _ApplyColorSwatch(hex := "") {
        if (!IsObject(this.ui))
            return
        if (hex == "")
            hex := this.ui.Query("HexColorCon")
        hex := SearchColorHex(hex)
        if (!RegExMatch(hex, "^([0-9A-Fa-f]{6})$")) {
            this.ui.Update("HexColorTipCon", "Visibility", "Collapsed")
            return
        }
        this.ui.Update("HexColorTipCon", "Visibility", "Visible")
        this.ui.Update("HexColorTipCon", "Background", "#" hex)
        this.ui.Update("HexColorTipCon", "BorderBrush", this._SwatchContrastStroke(hex))
        this.ui.Update("HexColorTipCon", "BorderThickness", "1")
    }

    _SwatchContrastStroke(hex) {
        r := Integer("0x" SubStr(hex, 1, 2))
        g := Integer("0x" SubStr(hex, 3, 2))
        b := Integer("0x" SubStr(hex, 5, 2))
        luma := 0.299 * r + 0.587 * g + 0.114 * b
        bgLuma := 245
        try {
            theme := ""
            if (IsSet(MainSoftData) && IsObject(MainSoftData) && MainSoftData.HasProp("Theme"))
                theme := MainSoftData.Theme
            if (InStr(theme, "Dark") || InStr(theme, "暗"))
                bgLuma := 40
        }
        if (Abs(luma - bgLuma) >= 80)
            return luma >= 128 ? "#FFD1D5DB" : "#FF6B7280"
        return luma >= 140 ? "#FF334155" : "#FFE2E8F0"
    }

    OnClickTypeHelpBtn(*) {
        str := Format("{}`n{}`n{}`n{}`n{}`n{}", GetLang("屏幕搜索：在屏幕搜索目标"), GetLang("窗口搜索：在符合目标的窗口搜索目标(支持后台，最小化)")
            , GetLang("tip1：图片搜索：推荐32*32px，截取目标特征即可，不要包含会变化的背景")
            , GetLang("tip2：文本搜索：支持正则表达式，推荐32*32px以上和多文本，单字符识别不准")
            , GetLang("tip3：SC截图后如果调整大小，搜索范围需要手动选取")
            , GetLang("tip4：窗口搜索时：搜索范围需要手动选取"))
        RmtDialog.Info(str, GetLang("搜索类型说明"))
    }

    OnClickWinEditBtn(*) {
        MyFrontInfoGui.HideAction := () => this.ToggleFunc(true)
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0)
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        else
            MyFrontInfoGui.OwnerHwnd := ""
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "WinInfoCon"))
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveSearchData()
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this.OnGuiClose()
    }

    OnClickSetPicBtn(*) {
        curPath := this.ui.Query("ImagePathCon")
        path := FileSelect(1, curPath, GetLang("选择图片"), "Image Files (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp)")
        if (path == "")
            return
        path := StoreSearchImage(path)
        this.OnProcessImageSelected(path)
    }

    OnProcessImageSelected(path) {
        if (!IsObject(this.ui) || !IsObject(this.Data))
            return
        this._ResetImageProcessForNewImage()
        this._SetImage(path)
        this.Data.SearchImagePath := path
        try this.ui.Update("ImagePathCon", "Text", path)
    }

    OnImageShotBtnClick(*) {
        if (MainSoftData.ScreenShotType == 1) {
            SetClipboard("")
            Run("ms-screenclip:")
            SetTimer(this.CheckClipboardAction, 500)
            TogGetSelectArea(true, this.OnGetArea.Bind(this))
        }
        else if (MainSoftData.ScreenShotType == 3) {
            RunScreenCapture(this.CheckClipboardAction)
            TogGetSelectArea(true, this.OnGetArea.Bind(this))
        }
        else {
            TogSelectArea(true, this.OnScreenShotGetArea.Bind(this))
        }
    }

    OnClickClearPicBtn(*) {
        if (!IsObject(this.ui))
            return
        this._ResetImageProcessForNewImage()
        this.Data.SearchImagePath := ""
        this.ui.Update("ImagePathCon", "Text", "")
        this._SetImage("")
    }

    OnImagePathChanged(*) {
        if (!IsObject(this.ui) || !IsObject(this.Data))
            return
        path := String(this.ui.Query("ImagePathCon"))
        if (path == this._ImagePathLast)
            return
        this._ImagePathLast := path
        if (path != this.Data.SearchImagePath) {
            this._ResetImageProcessForNewImage()
            this.Data.SearchImagePath := path
        }
        this._SetImage(path != "" && FileExist(path) ? path : "")
    }

    CheckClipboard(*) {
        ; 窗口已关掉（this.ui 被置空）时先停监听再返回，
        ; 否则每 500ms 抛一次「String has no method Update」，日志被刷满
        if (!IsObject(this.ui)) {
            SetTimer(this.CheckClipboardAction, 0)
            return
        }
        if DllCall("IsClipboardFormatAvailable", "uint", 8) {
            imageSerial := GetNextImageSerial()
            filePath := A_WorkingDir "\Setting\" MySoftData.CurSettingName "\Images\ScreenShot\" imageSerial ".png"
            SaveClipToBitmap(filePath)
            this._ResetImageProcessForNewImage()
            this._SetImage(filePath)
            this.Data.SearchImagePath := filePath
            this.ui.Update("ImagePathCon", "Text", filePath)
            SetTimer(this.CheckClipboardAction, 0)
        }
    }

    OnGetArea(x1, y1, x2, y2) {
        if (this._TypeIndex() == "窗口图片" || this._TypeIndex() == "窗口颜色" || this._TypeIndex() == "窗口文本") {
            this.OnF1SetAreaAction(x1, y1, x2, y2)
            return
        }
        this.OnSetSearchArea(Max(0, x1 - 20), Max(0, y1 - 20), Min(A_ScreenWidth, x2 + 20), Min(A_ScreenHeight, y2 + 20))
    }

    OnSureTarget(PosX, PosY, Color) {
        if (!IsObject(this.ui))
            return
        ColorText := SearchColorHex(Color)
        this.ui.Update("HexColorCon", "Text", ColorText)
        this._ApplyColorSwatch(ColorText)
        ; 窗口截图和搜索All使用右下边界，单点范围宽高各为 1。
        size := this._TypeIndex() == "窗口颜色" || this.IsAll ? 1 : 0
        this.OnSetSearchArea(PosX, PosY, PosX + size, PosY + size)
    }

    OnClickTargeterBtn(*) {
        hwnd := 0
        if (this._TypeIndex() == "窗口颜色") {
            hwnd := this.FindSearchTargetWindow()
            if (!hwnd) {
                RmtDialog.Info(GetLang("取色未找到目标窗口。"))
                return
            }
        }
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnSureTarget"), hwnd)
    }

    OnScreenShotGetArea(x1, y1, x2, y2) {
        if (x1 == x2)
            x2++
        if (y1 == y2)
            y2++
        imageSerial := GetNextImageSerial()
        filePath := A_WorkingDir "\Setting\" MySoftData.CurSettingName "\Images\ScreenShot\" imageSerial ".png"
        ScreenShot(x1, y1, x2, y2, filePath)
        this._ResetImageProcessForNewImage()
        this._SetImage(filePath)
        this.Data.SearchImagePath := filePath
        this.ui.Update("ImagePathCon", "Text", filePath)
        this.OnGetArea(x1, y1, x2, y2)
    }

    _ResetImageProcessForNewImage() {
        this.MultiPointData := []
        this.MultiPointSeedData := []
        this.SuperMultiPointSeedData := []
        this.SuperMultiPointIgnoreData := ""
        this.MultiPointTolerance := 8
        this.SuperMultiPointTolerance := 8
        this.MultiPointMode := ""
        this._SyncImageProcessBtn()
    }

    OnSureFoundMacroBtnClick(CommandStr) {
        this.ui.Update("TrueMacroCon", "Text", GetLangMacro(CommandStr, 1))
    }

    OnSureUnFoundMacroBtnClick(CommandStr) {
        this.ui.Update("FalseMacroCon", "Text", GetLangMacro(CommandStr, 1))
    }

    OnEditFoundMacroBtnClick(*) {
        this._OpenMacroEditor(true)
    }

    OnEditUnFoundMacroBtnClick(*) {
        this._OpenMacroEditor(false)
    }

    _OpenMacroEditor(isFound) {
        if (this.MacroGui == "") {
            this.MacroGui := MacroEditGui()
            this.MacroGui.SureFocusCon := {Focus: (*) => ""}
            this.MacroGui.ParentTile := StrReplace(this._title, GetLang("编辑器"), "") "-"
        }
        this.MacroGui.OwnerHwnd := (MainSoftData.IsModalSubGui && this.Hwnd() != 0) ? this.Hwnd() : ""
        this.MacroGui.SureBtnAction := isFound ? (command) => this.OnSureFoundMacroBtnClick(command) : (command) => this.OnSureUnFoundMacroBtnClick(command)
        this.MacroGui.ShowGui(this.ui.Query(isFound ? "TrueMacroCon" : "FalseMacroCon"), false, this.WindowBindingContext)
    }

    TriggerMacro(showImageTime := false) {
        if (this._imageTestRunning)
            return
        windowToken := this._windowToken
        if (showImageTime && IsObject(this.ui))
            try this.ui.Update("ImageSearchTime", "Text", "")
        if (!this.CheckIfValid())
            return
        this.SaveSearchData()
        command := this.GetCommandStr()
        if (!showImageTime) {
            RunEditorMacroPreview(command, false, this.WindowBindingContext)
            return
        }

        frequency := 0
        DllCall("QueryPerformanceFrequency", "Int64*", &frequency)
        timing := {SerialStr: this.Data.SerialStr, Ticks: 0, Count: 0, Succeeded: false}
        tableItem := MySoftData.SpecialTableItem
        hadTiming := ObjHasOwnProp(tableItem, "ImageSearchTestTiming")
        previousTiming := hadTiming ? tableItem.ImageSearchTestTiming : ""
        tableItem.ImageSearchTestTiming := timing
        this._imageTestRunning := true
        try {
            RunEditorMacroPreview(command, false, this.WindowBindingContext)
        } finally {
            this._imageTestRunning := false
            if (hadTiming)
                tableItem.ImageSearchTestTiming := previousTiming
            else
                tableItem.DeleteProp("ImageSearchTestTiming")
        }
        if (timing.Succeeded && IsObject(this.ui) && windowToken == this._windowToken)
            try this.ui.Update("ImageSearchTime", "Text"
                , Format(GetLang("耗时{1}ms"), Round(timing.Ticks * 1000 / frequency)))
    }

    OnF1(*) {
        TogSelectArea(true, this.F1Action)
    }

    OnF1SetAreaAction(x1, y1, x2, y2) {
        type := this._TypeIndex()
        isWin := type == "窗口图片" || type == "窗口颜色" || type == "窗口文本"
        targetHwnd := isWin ? this.FindSearchTargetWindow() : 0
        if (isWin && !targetHwnd)
            return
        Point1 := isWin ? ScreenPointToWindowClient(x1, y1, targetHwnd) : [x1, y1]
        Point2 := isWin ? ScreenPointToWindowClient(x2, y2, targetHwnd) : [x2, y2]
        this.OnSetSearchArea(Point1[1], Point1[2], Point2[1], Point2[2])
    }

    OnSetSearchArea(x1, y1, x2, y2) {
        this.ui.Update("StartPosXCon", "Text", x1)
        this.ui.Update("StartPosYCon", "Text", y1)
        this.ui.Update("EndPosXCon", "Text", x2)
        this.ui.Update("EndPosYCon", "Text", y2)
        this.RefreshPreviewArea()
    }

    SureColor(*) {
        CoordMode("Mouse", "Screen")
        MouseGetPos &mouseX, &mouseY
        CoordMode("Pixel", "Screen")
        Color := PixelGetColor(mouseX, mouseY, "Slow")
        if (this._TypeIndex() == "窗口颜色") {
            hwnd := this.FindSearchTargetWindow()
            if (!hwnd) {
                RmtDialog.Info(GetLang("取色未找到目标窗口。"))
                return
            }
            point := ScreenPointToWindowClient(mouseX, mouseY, hwnd)
            mouseX := point[1], mouseY := point[2]
        }
        this.OnSureTarget(mouseX, mouseY, Color)
    }

    _OnCoordInteract(*) {
        this._comboGuard := A_TickCount
    }

    _SetWinInfoVisible(isWin) {
        val := isWin ? "Visible" : "Hidden"
        for name in this.WinInfoArr
            this.ui.Update(name, "Visibility", val)
    }

    _ApplyAreaPreviewChrome() {
        if (!IsObject(this.ui))
            return
        on := this.PreviewShowing
        this.ui.Update("BtnPreviewArea", "Tag", on ? "1" : "0")
    }

    OnClickPreviewArea(*) {
        this.PreviewShowing := !this.PreviewShowing
        this._ApplyAreaPreviewChrome()
        this.RefreshPreviewArea()
    }

    FindSearchTargetWindow() {
        info := ResolveEditorBindWindow(this.WindowBindingContext, this.ui.Query("WinInfoCon"))
        return this.AreaPreview.FindTargetWindow(info)
    }

    RefreshPreviewArea(*) {
        if (!IsObject(this.ui) || !this.PreviewShowing) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }
        startX := this.ui.Query("StartPosXCon"), startY := this.ui.Query("StartPosYCon")
        endX := this.ui.Query("EndPosXCon"), endY := this.ui.Query("EndPosYCon")
        if (!IsNumber(startX) || !IsNumber(startY) || !IsNumber(endX) || !IsNumber(endY)) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }
        startX := Number(startX), startY := Number(startY), endX := Number(endX), endY := Number(endY)
        type := this._TypeIndex()
        isWin := type == "窗口图片" || type == "窗口颜色" || type == "窗口文本"
        targetHwnd := 0
        if (isWin) {
            targetHwnd := this.FindSearchTargetWindow()
            if (!targetHwnd) {
                this.StopPreviewFollow()
                this.HidePreviewRect()
                return
            }
            startPt := this.WinToScreen(targetHwnd, startX, startY)
            endPt := this.WinToScreen(targetHwnd, endX, endY)
            startX := startPt[1], startY := startPt[2], endX := endPt[1], endY := endPt[2]
        }
        x := Min(startX, endX), y := Min(startY, endY), w := Abs(endX - startX), h := Abs(endY - startY)
        if (w == 0 || h == 0) {
            this.StopPreviewFollow()
            this.HidePreviewRect()
            return
        }
        this.AreaPreview.Show(x, y, w, h, this.SetAreaAction, targetHwnd, type)
        if (isWin && !this.PreviewFollowing) {
            this.PreviewFollowing := true
            this.PreviewFollowTimer := this.PreviewFollowTick.Bind(this)
            SetTimer(this.PreviewFollowTimer, 100)
        }
        else if (!isWin && this.PreviewFollowing)
            this.StopPreviewFollow()
    }

    StopPreviewFollow() {
        if (this.PreviewFollowTimer != 0) {
            try SetTimer(this.PreviewFollowTimer, 0)
            this.PreviewFollowTimer := 0
        }
        this.PreviewFollowing := false
    }

    PreviewFollowTick(*) {
        if (!IsObject(this.ui) || !this.PreviewShowing) {
            this.StopPreviewFollow()
            return
        }
        if (!this.AreaPreview.IsDragging())
            this.RefreshPreviewArea()
    }

    WinToScreen(hwnd, winX, winY) {
        DllCall("SetProcessDPIAware")
        rootHwnd := DllCall("GetAncestor", "ptr", hwnd, "uint", 2, "ptr")
        pt := Buffer(8, 0)
        NumPut("int", winX, pt, 0)
        NumPut("int", winY, pt, 4)
        DllCall("User32\ClientToScreen", "ptr", rootHwnd, "ptr", pt)
        return [NumGet(pt, 0, "int"), NumGet(pt, 4, "int")]
    }

    HidePreviewRect() {
        this.AreaPreview.Hide()
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(windowToken, state, ctrl, event) {
        if (windowToken != this._windowToken)
            return
        this._CloseTextBuilder()
        this.StopPreviewFollow()
        this.HidePreviewRect()
        this._ReleaseImageSource()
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
        this._CloseTextBuilder()
        this.StopPreviewFollow()
        this.HidePreviewRect()
        this._ReleaseImageSource()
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

    ; 清空图片源，解除模板图与当前窗口的关联。
    _ReleaseImageSource() {
        if (!IsObject(this.ui))
            return
        try this.ui.Update("ImageCon", "Source", "")
        Sleep 40
    }

    OnGuiClose() {
        this._CloseWindow()
    }
}
