
    ; ------------------------------------------------------------------
    ; 建界面（只建一次）
    ; ------------------------------------------------------------------
    _Build() {
        this._windowToken += 1
        windowToken := this._windowToken
        title := GetLang("图片处理")
        titleHeight := "30"
        contentInset := 17

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}")
            .TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "44", "*")
        main.InjectResources(RmtImageTools.TransparencyGrid())

        XAMLHost.AddTitleBar(main, title, titleHeight)

        ; ---- 工具栏 ----
        bar := main.Add("StackPanel").Grid_Row(1).Orientation("Horizontal")
            .VerticalAlignment("Center").Margin(contentInset ",0," contentInset ",0")

        this._AddBtn(bar, "BtnModeOriginal", GetLang("原图"), 64)
            .Visibility(this.ToolOnly != "" ? "Collapsed" : "Visible")
        this._AddBtn(bar, "BtnModeMultiPoint", GetLang("多点"), 64)
            .Visibility(this.AllowMultiPoint && this.ToolOnly == "" ? "Visible" : "Collapsed")
        helpBd := bar.Add("Border").Name("BtnHelp")
            .Width(24).Height(24).MinWidth(24).MinHeight(24).MaxWidth(24).MaxHeight(24)
            .Padding("0").Margin("10,0,0,0").Cursor("Help").Focusable("False")
            .VerticalAlignment("Center").HorizontalAlignment("Center")
            .ToolTip(this._HelpTipText())
            .Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SetProp("ToolTipService.InitialShowDelay", "0")
            .SetProp("ToolTipService.ShowDuration", "600000")
        helpBd.Add("TextBlock").Name("BtnHelpGlyph").Text("?").FontSize(11).FontWeight("Bold")
            .HorizontalAlignment("Center").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").IsHitTestVisible("False")

        ; 三栏按实际内容测量，给边框和高 DPI 下的像素取整留出空间。
        ; 小窗口滚动操作区，标题栏不跟着缩。画布仍用局部坐标。
        previewFit := main.Add("ScrollViewer").Name("PreviewFitScroll").Grid_Row(2)
            .HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Auto")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        prevW := this.CanvasSide + 526
        prevH := this.CanvasSide + 24
        prev := previewFit.Add("Grid").Margin("17,10,17,12")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        prev.Cols("Auto", "*", "12", "Auto")

        ; ---- 左栏卡片：区块标题 + 控件；匹配页=选点参数，原图页=文件与图片编辑 ----
        leftCard := prev.Add("Border").Grid_Column(0).Name("LeftPanelCon").Width(244)
            .Margin("0,0,12,0").VerticalAlignment("Stretch")
            .CornerRadius("10").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        leftGrid := leftCard.Add("Grid").Margin("12,10,12,12")
        leftGrid.Rows("*", "Auto")
        leftGrid.Cols("*")
        panelsHost := leftGrid.Add("StackPanel").Grid_Row(0).Orientation("Vertical")

        ; ===== 匹配页（多点 / 超多点）=====
        matchPanel := panelsHost.Add("StackPanel").Name("MatchControlsCon").Orientation("Vertical")

        this._AddSection(matchPanel, GetLang("基准色"))
        seedRow := matchPanel.Add("Grid").Height(30).Margin("0,0,0,2")
        seedRow.Cols(CmdEditorForm.LabelWidth(), "*", "32")
        CmdEditorForm.Label(seedRow, "基准点").Grid_Column(0)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        seedActions := seedRow.Add("StackPanel").Grid_Column(1).Grid_ColumnSpan(2)
            .Orientation("Horizontal").VerticalAlignment("Center")
        this._AddCrosshairBtn(seedActions, "BtnMultiSeedTool"
            , GetLang("点击图片选取基准颜色"))
        this._AddCrosshairBtn(seedActions, "BtnSuperSeedTool"
            , GetLang("点击图片选取基准颜色"))


        tolRow := matchPanel.Add("Grid").Height(30).Margin("0,0,0,2")
        tolRow.Cols(CmdEditorForm.LabelWidth(), "*", "32")
        CmdEditorForm.Label(tolRow, "容差").Grid_Column(0)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        tolRow.Add("Slider").Grid_Column(1).Name("TolSlider")
            .VerticalAlignment("Center").Margin("0,0,6,0").Minimum(0).Maximum(255).Value(this.Tol)
            .ToolTip(GetLang("容差越高，可接受色差越大，也更易误匹配"))
        tolRow.Add("TextBlock").Grid_Column(2).Name("TolCon").Text(String(this.Tol))
            .FontSize("11").TextAlignment("Center").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}")

        autoHost := matchPanel.Add("StackPanel").Name("AutoPointsCon").Orientation("Vertical")
        densityRow := autoHost.Add("Grid").Height(30).Margin("0,0,0,2")
        densityRow.Cols(CmdEditorForm.LabelWidth(), "*", "32")
        CmdEditorForm.Label(densityRow, "密集度").Grid_Column(0)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        densityRow.Add("Slider").Grid_Column(1).Name("DensitySlider")
            .VerticalAlignment("Center").Margin("0,0,6,0").Minimum(0).Maximum(100).Value(this.AutoPointDensity)
            .ToolTip(GetLang("调节自动选点的覆盖密度"))
        densityRow.Add("TextBlock").Grid_Column(2).Name("DensityValueCon")
            .Text(String(this.AutoPointDensity)).FontSize("11").TextAlignment("Center")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        autoBtnHost := autoHost.Add("Grid").Height(30).Margin("0,0,0,2")
        this._AddBtn(autoBtnHost, "BtnAutoPoints", GetLang("自动补点"), 96
            , GetLang("自动补点")).HorizontalAlignment("Right").Margin("0")

        this._AddSection(matchPanel, GetLang("工具栏"))
        toolRowL := matchPanel.Add("Grid").Name("MatchToolRowCon").Height(30).Margin("0,0,0,2")
        toolRowL.Cols(CmdEditorForm.LabelWidth(), "Auto", "*")
        CmdEditorForm.Label(toolRowL, "点位修改").Grid_Column(0).Name("ToolLabelCon")
            .FontSize("12").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        multiTools := toolRowL.Add("StackPanel").Grid_Column(1).Name("MultiPointEditToolsCon")
            .Orientation("Horizontal").VerticalAlignment("Center")
        this._AddIconBtn(multiTools, "BtnMultiPointTool", "✎"
            , GetLang("添加或移除匹配点")).Margin("0")
        ignoreTools := toolRowL.Add("StackPanel").Grid_Column(1).Name("RightPreviewToolsCon")
            .Orientation("Horizontal").VerticalAlignment("Center")
        this._AddIconBtn(ignoreTools, "BtnIgnoreBrush", Chr(0xEE56), GetLang("涂抹忽略区域"))
            .Margin("0,0,4,0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        this._AddIconBtn(ignoreTools, "BtnIgnoreEraser", Chr(0xE75C), GetLang("擦除忽略蒙版"))
            .Margin("0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        brushSizePop := matchPanel.Add("Border").Name("BrushSizePopCon").Margin("64,6,0,0")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        popGrid2 := brushSizePop.Add("Grid")
        popGrid2.Cols("40", "*", "26")
        popGrid2.Add("TextBlock").Grid_Column(0).Text(GetLang("大小")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        popGrid2.Add("Slider").Grid_Column(1).Name("IgnoreSizeSlider")
            .VerticalAlignment("Center").Margin("0,0,6,0").Minimum(1).Maximum(8).Value(this.IgnoreBrushSize)
        popGrid2.Add("TextBlock").Grid_Column(2).Name("IgnoreSizeVal")
            .Text(String(this.IgnoreBrushSize)).FontSize("11").TextAlignment("Center")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        ; ===== 点位撤销与清空 =====
        bottomRow := leftGrid.Add("Grid").Grid_Row(1).Name("LeftBottomCon").Height(28)
            .Margin("0,8,0,0")
        bottomRow.Cols("*", "Auto")
        bottomRow.Add("CheckBox").Grid_Column(0).Name("ChkSuperMode").Content(GetLang("超多点"))
            .IsChecked(this.EditorMode == "super" ? "True" : "False")
            .VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}")
        actionsRow := bottomRow.Add("Grid").Grid_Column(1).Name("LeftActionsCon")
            .HorizontalAlignment("Right").VerticalAlignment("Center")
        actionsRow.Cols("Auto", "Auto")
        this._AddIconBtn(actionsRow, "BtnPointUndo", Chr(0xE7A7), GetLang("撤回上一次点位改动"))
            .Grid_Column(0).Margin("0,0,4,0")     ; 图标按钮之间统一 4px
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        this._AddIconBtn(actionsRow, "BtnIgnoreUndo", Chr(0xE7A7), GetLang("撤回上一次忽略涂抹"))
            .Grid_Column(0).Margin("0,0,4,0")
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        this._AddIconBtn(actionsRow, "BtnCanvasClear", Chr(0xE74D), GetLang("清空点位"))
            .Grid_Column(1).Margin("0")
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")

        ; ===== 原图页 =====
        origPanel := panelsHost.Add("StackPanel").Name("OriginalPanelCon").Orientation("Vertical")
            .Visibility("Collapsed")

        editPanel := origPanel.Add("StackPanel").Name("ImageEditControlsCon").Orientation("Vertical")
        filePanel := editPanel.Add("StackPanel").Visibility(this.ToolOnly != "" ? "Collapsed" : "Visible")
        this._AddSection(filePanel, GetLang("文件属性"))
        renameRow := filePanel.Add("Grid").Name("RenameRowCon").Height(30).Margin("0,0,0,2")
        renameRow.Cols("*", "34", "34")
        renameRow.Add("TextBox").Grid_Column(0).Name("NameCon").Height(28).MinHeight(28)
            .Style("{StaticResource RmtSingleLineTextBox}")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize("11")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        this._AddIconBtn(renameRow, "BtnSelectImage", Chr(0xE8E5), GetLang("选择图片"))
            .Grid_Column(1).Margin("4,0,0,0")
            .SetProp("FontFamily", "Segoe Fluent Icons, Segoe MDL2 Assets")
        this._AddIconBtn(renameRow, "BtnRename", "✓", GetLang("按输入名称重命名模板图片"))
            .Grid_Column(2).Margin("4,0,0,0")
            .IsEnabled("False").Foreground("{DynamicResource TextSub}")
            .SetProp("ToolTipService.ShowOnDisabled", "True")   ; 禁用态也能看到提示

        this._AddSection(editPanel, GetLang("图片处理"))

        ; 裁剪：框选 + 应用（框选后出现）
        cropRow := editPanel.Add("Grid").Name("CropSectionCon").Height(30).Margin("0,0,0,2")
        cropRow.Cols("56", "28", "*", "28")
        cropRow.Add("TextBlock").Grid_Column(0).Text(GetLang("裁剪")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        ; 裁剪图标：PS 那种两个直角折线（Path 手绘，不依赖图标字体）
        cropBtn := cropRow.Add("Button").Name("BtnCrop")
            .Width(28).Height(28).MinWidth(28).MaxWidth(28).MinHeight(28).Padding("0")
            .Cursor("Hand").Margin("0").VerticalAlignment("Center").Grid_Column(1)
            .ToolTip(GetLang("拖动框选要保留的区域，再点一次退出"))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        cropBtn.InjectResources(XamlFluentButtonStyle())
        ; 几何从 (0,0) 起画（含描边外扩），否则内容会在按钮里偏右下
        cropBtn.Add("Path").SetProp("Data", "M0.7,6.7 L0.7,0.7 L6.7,0.7 M11.3,16.3 L16.3,16.3 L16.3,11.3")
            .SetProp("Stroke", "{DynamicResource TextMain}").SetProp("StrokeThickness", "1.4")
            .SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
            .SetProp("Fill", "Transparent")
        this._AddIconBtn(cropRow, "BtnApply", "✓", GetLang("应用选区并替换模板图片"))
            .Grid_Column(3).Visibility("Collapsed")

        ; 抠除：画笔 / 笔擦 + 撤销 + 应用（有笔迹后出现）
        eraseRow := editPanel.Add("Grid").Name("EraseSectionCon").Height(30).Margin("0,0,0,2")
        eraseRow.Cols("56", "Auto", "*", "Auto")
        eraseRow.Add("TextBlock").Grid_Column(0).Text(GetLang("抠除")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        eraseTools := eraseRow.Add("StackPanel").Grid_Column(1).Orientation("Horizontal")
            .VerticalAlignment("Center")
        this._AddIconBtn(eraseTools, "BtnEraseBrush", "✎"
            , GetLang("涂抹要抠掉的背景，再点一次退出")).Margin("0,0,4,0")
        this._AddIconBtn(eraseTools, "BtnEraseEraser", Chr(0xE75C)
            , GetLang("擦掉已涂抹的区域")).Margin("0")
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        eraseIcons := eraseRow.Add("StackPanel").Grid_Column(3).Orientation("Horizontal")
            .VerticalAlignment("Center")
        this._AddIconBtn(eraseIcons, "BtnEraseUndo", Chr(0xE7A7), GetLang("撤销上一笔"))
            .Margin("0,0,4,0").Visibility("Collapsed")
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        this._AddIconBtn(eraseIcons, "BtnEraseApply", "✓"
            , GetLang("按涂抹区域生成透明底 PNG 并替换模板图片"))
            .Margin("0").Visibility("Collapsed")

        ; ---- 对比抠图区块：开始/退出 按钮（文案随模式切换）----
        ; 注意：必须放在 ImageEditControlsCon 之外——样本模式下该容器整体禁用，子控件无法覆盖
        samplePanel := origPanel.Add("StackPanel").Visibility(this.ToolOnly == "crop" || this.ToolOnly == "multi" ? "Collapsed" : "Visible")
        this._AddSection(samplePanel, GetLang("对比抠图"))
        autoRow := samplePanel.Add("Grid").Name("AutoMaskRowCon").Height(30).Margin("0,0,0,2")
        autoRow.Cols("Auto", "*")
        this._AddBtn(autoRow, "BtnSampleTool", GetLang("开始"), 72)
            .HorizontalAlignment("Left").Margin("0")
            .ToolTip(GetLang("进入/退出样本抠图模式"))

        ; ---- 以下仅样本模式显示 ----
        importRow := origPanel.Add("Grid").Name("SampleImportCon").Height(30).Margin("0,0,0,2").Visibility("Collapsed")
        importRow.Cols("56", "28", "*")
        importRow.Add("TextBlock").Grid_Column(0).Text(GetLang("导入")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(importRow, "BtnSampleImport", Chr(0xE8E5), GetLang("选择样本图片"))
            .Grid_Column(1).HorizontalAlignment("Left").Margin("0")
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")

        ctl1 := origPanel.Add("Grid").Name("SampleCtl1Con").Height(30).Margin("0,0,0,2").Visibility("Collapsed")
        ctl1.Cols("56", "28", "*", "Auto")
        ctl1.Add("TextBlock").Grid_Column(0).Text(GetLang("截屏")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(ctl1, "BtnSampleShot", Chr(0xE722), GetLang("截屏并添加为样本")).Grid_Column(1)
            .SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("15")
        ctl1.Add("CheckBox").Grid_Column(3).Name("ChkSampleFixed").Content(GetLang("固定位置"))
            .FontSize("11").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")

        ctl2 := origPanel.Add("Grid").Name("SampleCtl2Con").Height(30).Margin("0,0,0,2").Visibility("Collapsed")
        ctl2.Cols("64", "*", "32")
        ctl2.Add("TextBlock").Grid_Column(0).Text(GetLang("色差")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        ctl2.Add("Slider").Grid_Column(1).Name("SampleThresholdSlider")
            .VerticalAlignment("Center").Margin("0,0,6,0").Minimum(0).Maximum(64).Value(this.SampleThreshold)
            .ToolTip(GetLang("阈值越小判定越严，越大越宽松"))
        ctl2.Add("TextBlock").Grid_Column(2).Name("SampleThresholdVal")
            .Text(String(this.SampleThreshold)).FontSize("11").TextAlignment("Center")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")

        ctl3 := origPanel.Add("Button").Name("BtnSampleExtract").Content(GetLang("✓ 提取并保存"))
            .Height(32).MinHeight(32).HorizontalAlignment("Stretch").Margin("0,0,0,2").Visibility("Collapsed")
            .IsEnabled("False")
            .FontSize("11").Cursor("Hand")
            .ToolTip(GetLang("生成透明底 PNG，存为新文件（分辨率 = 第 1 张样本）"))
            .SetProp("ToolTipService.ShowOnDisabled", "True")   ; 禁用态也要能看提示
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        ctl3.InjectResources(XamlFluentButtonStyle())

        ; 画笔大小浮窗：点画笔 / 笔擦后在下方出现
        brushPop := editPanel.Add("Border").Name("BrushPopCon").Margin("0,6,0,0")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        popGrid := brushPop.Add("Grid")
        popGrid.Cols("Auto", "*", "32")
        popGrid.Add("TextBlock").Grid_Column(0).Text(GetLang("大小")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        popGrid.Add("Slider").Grid_Column(1).Name("EraseBrushSlider")
            .VerticalAlignment("Center").Margin("8,0,6,0").Minimum(1).Maximum(ImageProcessGui.MaxBrushSize).Value(this.EraseBrushSize)
            .SetProp("TickFrequency", "1").SetProp("IsSnapToTickEnabled", "True")
        popGrid.Add("TextBlock").Grid_Column(2).Name("EraseBrushVal")
            .Text(String(this.EraseBrushSize)).FontSize("11").TextAlignment("Center")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")

        ; 缩放
        resizeRow := editPanel.Add("Grid").Name("ResizeSectionCon").Height(30).Margin("0,0,0,2")
        resizeRow.Cols("56", "Auto")
        resizeRow.Add("TextBlock").Grid_Column(0).Text(GetLang("缩放")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(resizeRow, "BtnResizePop", Chr(0xE740), GetLang("缩放设置"))
            .Grid_Column(1).Margin("0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        resizePop := editPanel.Add("Border").Name("ResizePopCon").Margin("0,4,0,4")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        rPopGrid := resizePop.Add("Grid")
        rPopGrid.Cols("44", "14", "44", "Auto")
        rPopGrid.Add("TextBox").Grid_Column(0).Name("ResizeWCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}").Text(String(this.OrigW > 0 ? this.OrigW : ""))
            .VerticalAlignment("Center").ToolTip(GetLang("目标宽度"))
        rPopGrid.Add("TextBlock").Grid_Column(1).Text("×").FontSize("11")
            .TextAlignment("Center").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        rPopGrid.Add("TextBox").Grid_Column(2).Name("ResizeHCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}").Text(String(this.OrigH > 0 ? this.OrigH : ""))
            .VerticalAlignment("Center").ToolTip(GetLang("目标高度"))
        this._AddIconBtn(rPopGrid, "BtnResizeApply", Chr(0xE73E), GetLang("应用缩放"))
            .Grid_Column(3).Margin("4,0,0,0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        ; 旋转
        rotateRow := editPanel.Add("Grid").Name("RotateSectionCon").Height(30).Margin("0,0,0,2")
        rotateRow.Cols("56", "Auto")
        rotateRow.Add("TextBlock").Grid_Column(0).Text(GetLang("旋转")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(rotateRow, "BtnRotatePop", Chr(0xE7AD), GetLang("旋转设置"))
            .Grid_Column(1).Margin("0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        rotatePop := editPanel.Add("Border").Name("RotatePopCon").Margin("0,4,0,4")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        rotateBtns := rotatePop.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        this._AddIconBtn(rotateBtns, "BtnRotateLeft", Chr(0xE7A7), GetLang("逆时针旋转 90°"))
            .Margin("0,0,4,0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")
        this._AddIconBtn(rotateBtns, "BtnRotateRight", Chr(0xE7A6), GetLang("顺时针旋转 90°"))
            .Margin("0,0,4,0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")
        this._AddBtn(rotateBtns, "BtnRotate180", "180°", 42, GetLang("旋转 180°")).Margin("0")

        ; 翻转
        flipRow := editPanel.Add("Grid").Name("FlipSectionCon").Height(30).Margin("0,0,0,2")
        flipRow.Cols("56", "Auto")
        flipRow.Add("TextBlock").Grid_Column(0).Text(GetLang("翻转")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(flipRow, "BtnFlipPop", Chr(0xE8AB), GetLang("翻转设置"))
            .Grid_Column(1).Margin("0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        flipPop := editPanel.Add("Border").Name("FlipPopCon").Margin("0,4,0,4")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        flipBtns := flipPop.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        this._AddBtn(flipBtns, "BtnFlipH", GetLang("水平"), 44, GetLang("水平翻转")).Margin("0,0,4,0")
        this._AddBtn(flipBtns, "BtnFlipV", GetLang("垂直"), 44, GetLang("垂直翻转")).Margin("0")

        ; 换色
        replaceRow := editPanel.Add("Grid").Name("ReplaceSectionCon").Height(30).Margin("0,0,0,2")
        replaceRow.Cols("56", "Auto")
        replaceRow.Add("TextBlock").Grid_Column(0).Text(GetLang("换色")).FontSize("12")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        this._AddIconBtn(replaceRow, "BtnReplacePop", Chr(0xE790), GetLang("颜色替换设置"))
            .Grid_Column(1).Margin("0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        replacePop := editPanel.Add("Border").Name("ReplacePopCon").Margin("0,4,0,4")
            .Padding("8,6").CornerRadius("6").HorizontalAlignment("Stretch")
            .Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        repPopGrid := replacePop.Add("Grid")
        repPopGrid.Rows("Auto", "Auto")
        repPopGrid.Cols("*", "16", "*")
        repPopGrid.Add("TextBox").Grid_Row(0).Grid_Column(0).Name("ReplaceSrcCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}").Text("FFFFFF")
            .VerticalAlignment("Center").ToolTip(GetLang("原色 HEX（如 FFFFFF）"))
        repPopGrid.Add("TextBlock").Grid_Row(0).Grid_Column(1).Text("→").FontSize("11")
            .TextAlignment("Center").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        repPopGrid.Add("TextBox").Grid_Row(0).Grid_Column(2).Name("ReplaceDstCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}").Text("")
            .VerticalAlignment("Center").ToolTip(GetLang("目标色 HEX，留空为透明"))
        repRow2 := repPopGrid.Add("Grid").Grid_Row(1).Grid_Column(0).Grid_ColumnSpan(3).Margin("0,4,0,0")
        repRow2.Cols("Auto", "*", "Auto")
        repRow2.Add("TextBlock").Grid_Column(0).Text(GetLang("容差")).FontSize("11").Margin("0,0,6,0")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        repRow2.Add("TextBox").Grid_Column(1).Name("ReplaceTolCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}").Text("15")
            .VerticalAlignment("Center").ToolTip(GetLang("颜色容差 0~255"))
        this._AddIconBtn(repRow2, "BtnReplaceApply", Chr(0xE73E), GetLang("应用颜色替换"))
            .Grid_Column(2).Margin("6,0,0,0").SetProp("FontFamily", "Segoe MDL2 Assets").FontSize("14")

        ; ---- 中栏卡片：只有画布（工具条已并入左栏）----
        midCard := prev.Add("Border").Grid_Column(1).Name("MidPane")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
            .CornerRadius("10").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        mid := midCard.Add("Grid").Margin("6,11,6,11")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")

        midBox := mid.Add("Viewbox").Stretch("Uniform")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
        right := midBox.Add("Border").Name("RightPane")
            .HorizontalAlignment("Center")
            .Background("{StaticResource ImageTransparencyGrid}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        ; 仅裁切缩放和平移的内容，外框不参与变换。
        viewport := right.Add("Grid").Width(this.CanvasSide).Height(this.CanvasSide).ClipToBounds("True")
        rightCanvas := viewport.Add("Canvas").Name("RightCanvas").Width(this.CanvasSide).Height(this.CanvasSide).Background("Transparent")
        rightTransform := rightCanvas.Add("Canvas.RenderTransform").Add("TransformGroup")
        rightTransform.Add("ScaleTransform").SetProp("x:Name", "RightPreviewScale")
        rightTransform.Add("TranslateTransform").SetProp("x:Name", "RightPreviewTranslate")
        rightCanvas.SetProp("RenderTransformOrigin", "0,0")
        rightCanvas.Add("Image").Name("RightImg").Width(this.CanvasSide).Height(this.CanvasSide).Stretch("Uniform")
        rightCanvas.Add("Image").Name("RightPointOverlayImg").Width(this.CanvasSide).Height(this.CanvasSide)
            .Stretch("Fill").IsHitTestVisible("False").SetProp("Panel.ZIndex", "2")
        rightCanvas.Add("Image").Name("IgnoreOverlayImg").Width(this.CanvasSide).Height(this.CanvasSide)
            .Stretch("Fill").IsHitTestVisible("False").SetProp("Panel.ZIndex", "3")
        ; 裁剪选区独立一层：只由 _RefreshSelectionOverlay 维护，_Render 不碰它
        rightCanvas.Add("Image").Name("CropOverlayImg").Width(this.CanvasSide).Height(this.CanvasSide)
            .Stretch("Fill").IsHitTestVisible("False").SetProp("Panel.ZIndex", "4")

        ; 样本抠图模式：可滚动的样本缩略图列表（3 列×20 行 = 60 张上限）
        samplePane := mid.Add("Border").Grid_Row(0).Name("SampleGridPane").Width(this.CanvasSide + 2).Height(this.CanvasSide + 2).Visibility("Collapsed")
            .Background("{StaticResource ImageTransparencyGrid}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("4").ClipToBounds("True")
        this.BuildSampleTiles(samplePane)
        ; 点击右栏预览 → 中栏放大显示提取结果
        enlarge := mid.Add("Border").Grid_Row(0).Name("SampleEnlargePane").Width(this.CanvasSide + 2).Height(this.CanvasSide + 2).Visibility("Collapsed")
            .Background("{StaticResource ImageTransparencyGrid}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("4").ClipToBounds("True")
        enlarge.Add("Image").Name("SampleEnlargeImg").Stretch("Uniform")

        ; ---- 右栏卡片：效果图（匹配页）/ 图片信息（原图页）+ 取消保存 ----
        sideCard := prev.Add("Border").Grid_Column(3).Name("SidePane").Width(260)
            .VerticalAlignment("Stretch")
            .CornerRadius("10").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        sideCol := sideCard.Add("Grid").Margin("12,12,12,12")
        sideCol.Rows("*", "Auto", "Auto", "Auto")

        topSide := sideCol.Add("StackPanel").Grid_Row(0).VerticalAlignment("Top")

        infoPanel := topSide.Add("StackPanel").Name("InfoPanelCon")
            .Margin("0,0,0,12").Visibility("Collapsed")
        infoPanel.Add("TextBlock").Name("InfoSizeCon").Text("").FontSize("20")
            .Foreground("{DynamicResource TextMain}")
        infoPanel.Add("TextBlock").Name("InfoNameCon").Text("").FontSize("11").Margin("0,4,0,0")
            .TextTrimming("CharacterEllipsis").Foreground("{DynamicResource TextMain}")

        effPanel := topSide.Add("StackPanel").Name("EffPanelCon").VerticalAlignment("Top")
            .HorizontalAlignment("Center")
        thumb := effPanel.Add("Border").Name("EffectiveThumbPane").Width(236).Height(236)
            .HorizontalAlignment("Center")
            .Background("{StaticResource ImageTransparencyGrid}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("4").ClipToBounds("True").Cursor("Hand")
            .ToolTip(GetLang("样本抠图"))
        thumbImages := thumb.Add("Grid")
        thumbImages.Add("Image").Name("EffectiveThumbImg").Stretch("Uniform").IsHitTestVisible("False")
        thumbImages.Add("Image").Name("SamplePreviewImg").Stretch("Uniform").IsHitTestVisible("False")
            .Visibility("Collapsed")
        effPanel.Add("TextBlock").Name("SampleStatusText").Margin("0,6,0,0")
            .FontSize("11").TextAlignment("Center").TextWrapping("Wrap")
            .Foreground("{DynamicResource TextSub}").Visibility("Collapsed")
        effPanel.Add("TextBlock").Name("SampleUnalignedText").Margin("0,2,0,0")
            .FontSize("11").TextAlignment("Center").TextWrapping("Wrap")
            .Foreground("#FFFF9999").Visibility("Collapsed")

        ; 当前保存所应用的匹配方式（横线上方）：标题 + 最多三行明细
        modeInfo := sideCol.Add("StackPanel").Grid_Row(1).Name("ModeInfoCon")
            .Margin("0,12,0,0").HorizontalAlignment("Stretch")
        modeInfo.Add("TextBlock").Name("ModeInfoTitle").Text("").FontSize("11")
            .TextAlignment("Left").FontWeight("Bold")
            .Foreground("{DynamicResource TextSub}")
        for i in [1, 2, 3]
            modeInfo.Add("TextBlock").Name("ModeInfo" i).Text("").FontSize("11")
                .TextAlignment("Left").Margin("0,2,0,0")
                .Foreground("{DynamicResource TextSub}").Visibility("Collapsed")

        sideCol.Add("Border").Grid_Row(2).Height("1").Margin("0,10,0,10")
            .Background("{DynamicResource ControlBorder}")

        sideBtns := sideCol.Add("StackPanel").Grid_Row(3).HorizontalAlignment("Center")
            .VerticalAlignment("Bottom")
        cancelBtn := sideBtns.Add("Button").Name("BtnCancel").Content(GetLang("取消")).Width(96).Height(32).MinHeight(32)
            .Cursor("Hand").ToolTip(GetLang("关闭并放弃本次点位修改"))
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource EditStroke}").BorderThickness("1")
        cancelBtn.InjectResources(XamlFluentButtonStyle())
        sureBtn := sideBtns.Add("Button").Name("BtnSure").Content(GetLang("保存")).Width(96).Height(32).MinHeight(32)
            .Margin("0,8,0,0").Cursor("Hand").ToolTip(GetLang("应用点位设置并返回搜索窗口"))
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource EditStroke}").BorderThickness("1")
        sureBtn.InjectResources(XamlFluentButtonStyle())

        ; ---- 宿主 ----
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", 0)
        refHwnd := this.OwnerHwnd ? this.OwnerHwnd : DllCall("GetForegroundWindow", "Ptr")
        display := XAMLHost.EditorDisplay(refHwnd)
        maxWidth := Max(1, Floor(display.WorkWidth - 16)), maxHeight := Max(1, Floor(display.WorkHeight - 16))
        width := Min(prevW + 50, maxWidth), height := Min(prevH + 112, maxHeight)
        this._previewWinW := width
        this._previewWinH := height
        this._previewMaxW := maxWidth
        this._previewMaxH := maxHeight
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"'
            , 'Title="' this._Esc(title) '" Width="' width '" Height="' height
                . '" MinWidth="' Min(600, width) '" MinHeight="' Min(360, height)
                . '" MaxWidth="' maxWidth '" MaxHeight="' maxHeight '"')
        if (position := XamlWin.PosAttr(width, height, refHwnd))
            this.ui.xaml := StrReplace(this.ui.xaml, 'WindowStartupLocation="CenterScreen"'
                , 'WindowStartupLocation="Manual"' position)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"'
            , 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; ---- 事件 ----
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing").Bind(windowToken))
        this.ui.OnEvent("EffectiveThumbPane", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnThumbClick"))
        this.ui.OnEvent("BtnCrop", "Click", ObjBindMethod(this, "OnCropSectionClick"))
        this.ui.OnEvent("BtnSelectImage", "Click", ObjBindMethod(this, "OnSelectImage"))
        this.ui.OnEvent("BtnApply", "Click", ObjBindMethod(this, "OnApplyCrop"))
        this.ui.OnEvent("BtnEraseBrush", "Click", ObjBindMethod(this, "OnEraseSectionClick"))
        this.ui.OnEvent("BtnEraseEraser", "Click", ObjBindMethod(this, "OnEraseEraserClick"))
        this.ui.OnEvent("BtnSampleTool", "Click", ObjBindMethod(this, "OnSampleToolClick"))
        this.ui.OnEvent("BtnSampleShot", "Click", ObjBindMethod(this, "_SampleShot"))
        this.ui.OnEvent("BtnSampleImport", "Click", ObjBindMethod(this, "_SampleImport"))
        this.ui.OnEvent("ChkSampleFixed", "Checked", ObjBindMethod(this, "_SampleFixedChanged", true))
        this.ui.OnEvent("ChkSampleFixed", "Unchecked", ObjBindMethod(this, "_SampleFixedChanged", false))
        this.ui.OnEvent("SampleThresholdSlider", "ValueChanged", ObjBindMethod(this, "_SampleThresholdChanged"))
        this.ui.OnEvent("BtnSampleExtract", "Click", ObjBindMethod(this, "_SampleExport"))
        loop 60
            this.ui.OnEvent("BtnSampleDel" A_Index, "Click", ObjBindMethod(this, "_SampleDelete", A_Index))
        this.ui.OnEvent("BtnEraseUndo", "Click", ObjBindMethod(this, "OnEraseUndo"))
        this.ui.OnEvent("BtnEraseApply", "Click", ObjBindMethod(this, "OnApplyErase"))
        this.ui.OnEvent("EraseBrushSlider", "ValueChanged", ObjBindMethod(this, "OnEraseBrushSlider"))
        this.ui.OnEvent("BtnResizePop", "Click", ObjBindMethod(this, "OnOriginalPanelToggle", "ResizePopCon"))
        this.ui.OnEvent("BtnRotatePop", "Click", ObjBindMethod(this, "OnOriginalPanelToggle", "RotatePopCon"))
        this.ui.OnEvent("BtnFlipPop", "Click", ObjBindMethod(this, "OnOriginalPanelToggle", "FlipPopCon"))
        this.ui.OnEvent("BtnReplacePop", "Click", ObjBindMethod(this, "OnOriginalPanelToggle", "ReplacePopCon"))
        this.ui.OnEvent("BtnResizeApply", "Click", ObjBindMethod(this, "OnApplyResize"))
        this.ui.OnEvent("BtnRotateLeft", "Click", ObjBindMethod(this, "OnRotateImage", 270))
        this.ui.OnEvent("BtnRotateRight", "Click", ObjBindMethod(this, "OnRotateImage", 90))
        this.ui.OnEvent("BtnRotate180", "Click", ObjBindMethod(this, "OnRotateImage", 180))
        this.ui.OnEvent("BtnFlipH", "Click", ObjBindMethod(this, "OnFlipImage", "H"))
        this.ui.OnEvent("BtnFlipV", "Click", ObjBindMethod(this, "OnFlipImage", "V"))
        this.ui.OnEvent("BtnReplaceApply", "Click", ObjBindMethod(this, "OnApplyColorReplace"))
        this.ui.OnEvent("BtnModeOriginal", "Click", ObjBindMethod(this, "OnMatchMode", "original"))
        this.ui.OnEvent("BtnModeMultiPoint", "Click", ObjBindMethod(this, "OnModeMultiClick"))
        this.ui.OnEvent("ChkSuperMode", "Checked", ObjBindMethod(this, "OnSuperPointCheck", true))
        this.ui.OnEvent("ChkSuperMode", "Unchecked", ObjBindMethod(this, "OnSuperPointCheck", false))

        this.ui.OnEvent("BtnMultiSeedTool", "Click", ObjBindMethod(this, "OnPointTool", "seed"))
        this.ui.OnEvent("BtnMultiPointTool", "Click", ObjBindMethod(this, "OnPointTool", "point"))
        this.ui.OnEvent("BtnSuperSeedTool", "Click", ObjBindMethod(this, "OnPointTool", "seed"))
        this.ui.OnEvent("BtnIgnoreBrush", "Click", ObjBindMethod(this, "OnIgnoreTool", "brush"))
        this.ui.OnEvent("BtnIgnoreEraser", "Click", ObjBindMethod(this, "OnIgnoreTool", "eraser"))
        this.ui.OnEvent("BtnIgnoreUndo", "Click", ObjBindMethod(this, "OnIgnoreUndo"))
        this.ui.OnEvent("IgnoreSizeSlider", "ValueChanged", ObjBindMethod(this, "OnIgnoreSizeSlider"))
        this.ui.OnEvent("BtnRename", "Click", ObjBindMethod(this, "OnRename"))
        this.ui.OnEvent("NameCon", "TextChanged", ObjBindMethod(this, "OnNameChanged"))
        this.ui.OnEvent("BtnCanvasClear", "Click", ObjBindMethod(this, "OnCanvasClear"))
        this.ui.OnEvent("BtnPointUndo", "Click", ObjBindMethod(this, "OnPointUndo"))
        this.ui.OnEvent("BtnAutoPoints", "Click", ObjBindMethod(this, "OnAutoSelectPoints"))
        this.ui.OnEvent("BtnSure", "Click", ObjBindMethod(this, "OnSure"))
        this.ui.OnEvent("BtnCancel", "Click", ObjBindMethod(this, "OnCancelButton"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancel"))
        try this.ui.Update("BtnMaximize", "Visibility", "Visible")
        this.ui.OnEvent("TolSlider", "ValueChanged", ObjBindMethod(this, "OnTolSlider"))
        this.ui.OnEvent("DensitySlider", "ValueChanged", ObjBindMethod(this, "OnDensitySlider"))
        this.ui.OnEvent("RightCanvas", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnIgnoreDown"))
        this.ui.OnEvent("RightCanvas", "PreviewMouseMove", ObjBindMethod(this, "OnRightMove"))
        this.ui.OnEvent("RightCanvas", "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnIgnoreUp"))

        this._ApplyModeStyle()
        this._SyncMatchModeUi()
    }

    ; 边框或舍入让操作区差一截时，滚动条会再占约 16。工作区还放得下就加上这一截。
    _FitPreviewChrome() {
        if (!IsObject(this.ui) || !this.HasOwnProp("_previewMaxW"))
            return
        loop 2 {
            sw := this._PreviewScrollable("ScrollableWidth")
            sh := this._PreviewScrollable("ScrollableHeight")
            grew := false
            if (sh > 1 && this._previewWinH + 16 <= this._previewMaxH) {
                this._previewWinH += 16
                try this.ui.Update("Window", "Height", String(this._previewWinH))
                grew := true
            }
            if (sw > 1 && this._previewWinW + 16 <= this._previewMaxW) {
                this._previewWinW += 16
                try this.ui.Update("Window", "Width", String(this._previewWinW))
                grew := true
            }
            if (!grew)
                break
        }
    }

    _PreviewScrollable(prop) {
        raw := ""
        try raw := this.ui.Query("PreviewFitScroll>" prop)
        return IsNumber(raw) ? Float(raw) : 0
    }

    BuildSampleTiles(samplePane) {
        sampleScroll := samplePane.Add("ScrollViewer").Name("SampleScroll")
        tilesWrap := sampleScroll.Add("WrapPanel").Margin("4")
        Loop 60 {
            i := A_Index
            tile := tilesWrap.Add("Grid").Name("SampleTile" i)
                .Width(120).Height(120).Margin("4").Visibility("Collapsed")
            tile.Add("Border").Name("SampleTileBorder" i).Background("{StaticResource ImageTransparencyGrid}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
                .CornerRadius("4").ClipToBounds("True")
            tile.Add("Image").Name("SampleThumbImg" i).Stretch("Uniform").Margin("4")
            ; 悬停命中层：提示只挂这一层；不需要提示时整层 Collapsed（折叠元素不触发提示，避免空提示框）
            tile.Add("Border").Name("SampleHitbox" i).Background("Transparent")
                .IsHitTestVisible("True")
            tile.Add("Button").Name("BtnSampleDel" i).Content("✕").Width(18).Height(18)
                .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,2,2,0")
                .FontSize("10").Padding("0").Cursor("Hand").FontWeight("Bold")
                .Foreground("#FFFFFFFF").Background("#99000000").BorderThickness(1)
                .ToolTip(GetLang("删除该样本"))
        }
    }
