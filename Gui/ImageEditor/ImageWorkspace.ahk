    ; 搜索窗口只负责接收模板路径和匹配数据。原图叠加点位，清空当前匹配组后恢复普通图片匹配。
    static ImageTools := Map("draw", 0xE70F, "text", 0, "curve", 0, "gradient", 0, "file", 0xEB9F, "crop", 0xE7A8, "cutout", 0xE75C, "sample", 0
        , "resize", 0xE740, "rotate", 0, "flip", 0xE8AB, "replace", 0xE790, "multi", 0, "super", 0)
    samples := ""
    originalName := ""
    restoring := false
    pointTolerance := 8

    static MatchBadge(normal, extra, mode) {
        if (!normal && !extra)
            return ""
        useSuper := mode == "super" || (mode == "" && !normal)
        return (mode == "" ? "○ " : "") GetLang(useSuper ? "超多点" : "多点") " " (useSuper ? extra : normal)
            . (normal && extra ? " +" : "")
    }

    ; Win7 可能没有 Fluent / MDL2 字体，纯图标按钮仍需可辨认。
    HasImageIconFont() {
        static available := IconFontInstalled()
        return available
    }

    ImageVectorIcon(parent, glyph) {
        static shapes := Map(
            0xEB9F, "M2,3 H22 V21 H2 Z M2,17 L9,10 L15,16 L18,13 L22,17 M16,7 H18 V9 H16 Z",
            0xE7A8, "M6,2 V18 H22 M2,6 H18 V22",
            0xE75C, "M3,14 L14,3 L21,10 L10,21 H9 Z M8,9 L15,16 M10,21 H22",
            0xE740, "M3,14 V21 H10 M3,21 L21,3 M14,3 H21 V10",
            0xE8AB, "M12,2 V22 M8,5 V19 H2 Z M16,5 V19 H22 Z",
            0xE790, "M2,8 H21 L16,3 M22,16 H3 L8,21",
            0xEF3C, "M3,21 L4,16 L13,7 L17,11 L8,20 Z M10,5 L19,14 M14,8 L19,3 A2,2 0 0 1 22,6 L17,11",
            0xE70F, "M3,21 L4,16 L17,3 L21,7 L8,20 Z M14,6 L18,10",
            0xE8E5, "M2,19 V4 H10 L13,7 H20 V10 M2,19 H19 L22,10 H5 Z",
            0xE7A7, "M3,3 V10 H10 M3,10 Q19,-3 21,20",
            0xE7A6, "M21,3 V10 H14 M21,10 Q5,-3 3,20",
            0xE73E, "M2,12 L9,19 L22,5",
            0xE722, "M2,6 H8 L10,3 H14 L16,6 H22 V20 H2 Z M8,13 A4,4 0 1 1 16,13 A4,4 0 1 1 8,13",
            0xE74D, "M2,6 H22 M9,6 V3 H15 V6 M5,6 L6,21 H18 L19,6 M10,10 V17 M14,10 V17")
        parent.Add("Path").Data(shapes.Get(glyph, "M2,12 H22 M12,2 V22"))
            .Width(18).Height(18).Stretch("Uniform").StrokeThickness(1.6).StrokeLineJoin("Round")
            .StrokeStartLineCap("Round").StrokeEndLineCap("Round")
            .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
    }

    ToolButton(parent, name, glyph, tip) {
        btn := parent.Add("Button").Name(name).Width(32).Height(32).MinHeight(32).MinWidth(32)
            .Padding("0").Margin("0,0,6,0").VerticalAlignment("Center").FontSize(17).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .ToolTip(GetLang(tip)).SetProp("ToolTipService.ShowOnDisabled", "True").Cursor("Hand").Background("Transparent")
            .Foreground("{DynamicResource TextMain}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
        if (glyph && !this.HasImageIconFont())
            this.ImageVectorIcon(btn, glyph)
        else if (glyph)
            btn.Content(Chr(glyph))
        else if (name == "Tool_rotate")
            ; Microsoft Fluent System Icons · Arrow Rotate Clockwise 20 Regular (MIT)
            btn.Add("Path").Name("ImageRotateGlyph").Data("M10 3C13.866 3 17 6.13401 17 10C17 12.548 15.6378 14.776 13.6025 16H16C16.2761 16 16.5 16.2239 16.5 16.5C16.5 16.7761 16.2761 17 16 17H12.5C12.2239 17 12 16.7761 12 16.5V13C12 12.7239 12.2239 12.5 12.5 12.5C12.7761 12.5 13 12.7239 13 13V15.1914C14.7922 14.1538 16 12.2198 16 10C16 6.68629 13.3137 4 10 4C6.68629 4 4 6.68629 4 10C4 10.2761 3.77614 10.5 3.5 10.5C3.22386 10.5 3 10.2761 3 10C3 6.13401 6.13401 3 10 3ZM10 8C11.1046 8 12 8.89543 12 10C12 11.1046 11.1046 12 10 12C8.89543 12 8 11.1046 8 10C8 8.89543 8.89543 8 10 8ZM10 9C9.44772 9 9 9.44772 9 10C9 10.5523 9.44772 11 10 11C10.5523 11 11 10.5523 11 10C11 9.44772 10.5523 9 10 9Z")
                .Width(17).Height(17).Stretch("Uniform").SetMarkup("Fill", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        else if (name == "Tool_gradient") {
            rect := btn.Add("Rectangle").Width(18).Height(15).RadiusX(2).RadiusY(2).StrokeThickness(1.3)
                .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
            fill := rect.Add("Rectangle.Fill").Add("LinearGradientBrush").StartPoint("0,0").EndPoint("1,0")
            fill.Add("GradientStop").SetProp("Color","#202020").Offset(0)
            fill.Add("GradientStop").SetProp("Color","#FFFFFF").Offset(1)
        } else if (name == "Tool_curve")
            ; Microsoft Fluent System Icons · Dark Theme 20 Regular (MIT)
            btn.Add("Path").Data("M10 3C13.866 3 17 6.13401 17 10C17 13.866 13.866 17 10 17V3ZM10 2C5.58172 2 2 5.58172 2 10C2 14.4183 5.58172 18 10 18C14.4183 18 18 14.4183 18 10C18 5.58172 14.4183 2 10 2Z")
                .Width(17).Height(17).Stretch("Uniform").SetMarkup("Fill", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        else if (name == "Tool_text")
            btn.Add("Path").Data("M2,4 H14 M8,4 V20 M14,10 H21 M17,7 V17 Q17,20 20,20 H21")
                .Width(19).Height(18).Stretch("Uniform").StrokeThickness(1.6).StrokeLineJoin("Round")
                .StrokeStartLineCap("Round").StrokeEndLineCap("Round")
                .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        else if (name == "BrushRestore") {
            btn.Add("Path").Data("M4,15 L2,13 L12,3 L18,9 L9,18 H7 Z M7,8 L13,14 M14,18 H22 M18,14 V22")
                .Width(19).Height(19).Stretch("Uniform").StrokeThickness(1.6).StrokeLineJoin("Round")
                .StrokeStartLineCap("Round").StrokeEndLineCap("Round")
                .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        } else if (name == "Tool_sample") {
            btn.Add("Path").Data("M2,3 H17 V6 M2,3 V17 H5 M7,8 H22 V21 H7 Z M7,18 L12,13 L16,17 L19,14 L22,17")
                .Width(19).Height(18).Stretch("Uniform").StrokeThickness(1.5).StrokeLineJoin("Round")
                .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        } else {
            ; 以稀疏三点和九点矩阵区分匹配工具，颜色跟随按钮状态。
            dots := btn.Add("Canvas").Width(18).Height(18).IsHitTestVisible("False")
            positions := name == "Tool_multi" ? [[7,0],[0,14],[14,14]]
                : [[0,0],[7,0],[14,0],[0,7],[7,7],[14,7],[0,14],[7,14],[14,14]]
            for xy in positions
                dots.Add("Ellipse").Width(4).Height(4).SetProp("Canvas.Left", xy[1]).SetProp("Canvas.Top", xy[2])
                    .Fill("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        }
        btn.InjectResources(XamlFluentButtonStyle())
        return btn
    }

    BuildWorkspace(body) {
        header := body.Add("Grid").Cols("Auto", "*", "Auto").Margin("0,0,0,8")
        header.Add("TextBlock").MaxWidth(200).Name("ImageOperationLabel").Text(GetLang(ToolImageGui.Operations[this.mode]))
            .VerticalAlignment("Center").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").TextTrimming("CharacterEllipsis")
        header.Add("TextBlock").Grid_Column(1).Name("ImageHelp").Text(this.OperationHelp()).ToolTip(this.OperationHelp())
            .VerticalAlignment("Center").TextTrimming("CharacterEllipsis").Margin("16,0").FontSize(12).Foreground("{DynamicResource TextSub}")
        actions := header.Add("StackPanel").Grid_Column(2).Orientation("Horizontal")
        this.ToolButton(actions, "BtnImageOpen", 0xE8E5, "选择图片")
        this.ToolButton(actions, "BtnImageUndo", 0xE7A7, "撤销").IsEnabled("False")
        this.ToolButton(actions, "BtnImageRedo", 0xE7A6, "重做").IsEnabled("False")
        rail := body.Add("ScrollViewer").Grid_Row(2).HorizontalAlignment("Left").Width(44)
            .HorizontalScrollBarVisibility("Disabled").VerticalScrollBarVisibility("Auto").Padding("0")
            .Add("StackPanel")
        for tool in this.OperationOrder() {
            if (tool == "resize" || tool == "crop" || tool == "multi")
                rail.Add("Border").Height(1).Background("{DynamicResource ControlBorder}").Margin("0,2,12,8")
            this.ToolButton(rail, "Tool_" tool, ToolImageGui.ImageTools[tool], ToolImageGui.Operations[tool]).HorizontalAlignment("Left").Margin("0,0,0,6")
        }
        stage := body.Add("Grid").Name("SampleStage").Grid_Row(2).Margin("46,0,0,6")
            .Cols("2*", "3*").Rows("*", "Auto").Visibility("Collapsed")
        this.samples := ImageProcessGui(false)
        this.samples.BuildSampleTiles(stage.Add("Border").BorderThickness(1).BorderBrush("{DynamicResource ControlBorder}"))
        stage.Add("Border").Grid_Column(1).Background("{StaticResource ImageTransparencyGrid}")
            .Add("Image").Name("SamplePreviewImg").Stretch("Uniform")
        stage.Add("TextBlock").Name("SampleStatusText").Grid_Row(1).Grid_ColumnSpan(2).Margin("4,6").TextWrapping("Wrap")
        stage.Add("TextBlock").Name("SampleUnalignedText").Grid_Column(1).HorizontalAlignment("Right").VerticalAlignment("Top")
            .Background("#AA111111").Visibility("Collapsed")
    }

    BuildWorkspaceOptions(fields) {
        file := fields.Add("WrapPanel").Name("ImagePanel_file").Orientation("Horizontal").VerticalAlignment("Center")
            .Visibility(this.mode == "file" ? "Visible" : "Collapsed")
        if (this.kind == "search")
            this.Input(this.ParameterRow(file, "图片名").Margin("0"), "ImageFileName", "").ToolTip(GetLang("按输入名称重命名模板图片"))
        else
            file.Add("TextBlock").Name("FileTitle").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
                .MaxWidth(460).TextTrimming("CharacterEllipsis").Text(GetLang("请先选择图片"))
        panel := fields.Add("WrapPanel").Name("ImagePanel_sample").Orientation("Horizontal").Visibility("Collapsed")
        this.ToolButton(panel, "BtnSampleImport", 0xE8E5, "选择样本图片")
        this.ToolButton(panel, "BtnSampleShot", 0xE722, "截屏并添加为样本")
        panel.Add("CheckBox").Name("ChkSampleFixed").Content(GetLang("固定位置")).Margin("8,0,18,0").VerticalAlignment("Center")
        this.AddLiveSlider(panel, "色差", "SampleThresholdSlider", 0, 64, 12, 1, "SampleThresholdVal")
        this.IconButton(panel, "BtnSampleExtract", 0, "✓ 提取并保存").IsEnabled("False")
    }

    LoadDrawColors() {
        defaults := "EB4034,FF922B,FFD43B,31B86B,2979FF,9747FF,161616,FFFFFF"
        saved := CfgRead(SettingFile, SettingSection, "ImageDrawRecentColors", "")
        colors := [], seen := Map()
        for color in StrSplit(StrUpper(saved) "," defaults, ",") {
            if (!RegExMatch(color, "^[0-9A-F]{6}$") || seen.Has(color))
                continue
            colors.Push(color), seen[color] := true
            if (colors.Length == 8)
                break
        }
        return colors
    }

    BuildPalette(panel) {
        this.AddLiveSlider(panel, "笔刷大小", "DrawSize", 1, 100, 8, 1)
        this.drawColors := this.LoadDrawColors()
        this.drawColor := this.drawColors[1]
        row := this.BuildImageColorRow(panel, "Draw", this.drawColor)
        row._Children[1].Add("ColumnDefinition").Width("Auto")
        colors := row.Add("StackPanel").Grid_Column(4).Orientation("Horizontal").VerticalAlignment("Center").Margin("4,0,0,0")
        for index, color in this.drawColors {
            btn := colors.Add("Button").Name("Swatch_" index).Width(26).MinWidth(0).Height(28).MinHeight(0)
                .Padding(0).Margin("2,0,0,0").ToolTip("#" color).Cursor("Hand")
                .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
            btn.Add("Ellipse").Name("SwatchFill_" index).Width(18).Height(18).Fill("#" color).Stroke("#55000000").StrokeThickness(1)
        }
    }

    BuildImageColorRow(panel, prefix, color, label := "颜色") {
        row := this.ParameterRow(panel, label).Margin("0")
        row._Children[1]._Children[2].Width("Auto")
        row._Children[1].Add("ColumnDefinition").Width("Auto")
        row._Children[1].Add("ColumnDefinition").Width("Auto")
        box := this.Input(row, prefix "Color", color).ToolTip("RGB / #RRGGBB")
        if InStr(prefix,"Gradient")
            box.Width(86)
        row.Add("Button").Grid_Column(2).Name("Btn" prefix "Swatch").Width(28).Height(28).MinWidth(0).MinHeight(0)
            .Margin("2,0,0,0").Padding(0).VerticalAlignment("Center").Cursor("Hand").ToolTip(GetLang("颜色"))
            .HorizontalContentAlignment("Stretch").VerticalContentAlignment("Stretch")
            .SetProp("AutomationProperties.Name", GetLang("颜色"))
            .Add("Border").Name(prefix "Swatch").CornerRadius(3).Background("#" color)
        this.ToolButton(row, "Btn" prefix "Eyedropper", 0xEF3C, "取色").Grid_Column(3)
            .Width(28).Height(28).MinWidth(28).MinHeight(28).Margin("4,0,0,0")
        return row
    }

    ChooseRecentColor(index, *) {
        this.ChooseColor(this.drawColors[index])
    }

    RememberDrawColor(color, updates) {
        if (this.drawColors[1] == color)
            return
        for index, old in this.drawColors {
            if (old == color || index == this.drawColors.Length) {
                this.drawColors.RemoveAt(index)
                break
            }
        }
        this.drawColors.InsertAt(1, color)
        saved := ""
        for index, item in this.drawColors {
            saved .= (index > 1 ? "," : "") item
            updates.Push({ControlName:"SwatchFill_" index, PropertyName:"Fill", Value:"#" item},
                {ControlName:"Swatch_" index, PropertyName:"ToolTip", Value:"#" item})
        }
        CfgWrite(saved, SettingFile, SettingSection, "ImageDrawRecentColors")
    }

    ChooseColor(color, *) {
        ui := this.ui
        if (this.closed || !IsObject(ui) || !ui.wpfHwnd)
            return
        this.drawColor := color := StrUpper(color)
        updates := [{ControlName:"DrawColor", PropertyName:"Text", Value:color},
            {ControlName:"DrawSwatch", PropertyName:"Background", Value:"#" color}]
        this.RememberDrawColor(color, updates)
        if (!ui.BatchUpdateAsync(updates) && this.ui == ui && !this.closed && ui.wpfHwnd)
            ui.BatchUpdate(updates)
    }

    UpdateDrawSwatch(state, *) {
        if (this.closed || !IsObject(this.ui))
            return
        ; 输入未完成时保留上一个可用色块。
        try color := RmtImageTools.Color(state.Get("DrawColor", ""))
        catch ValueError
            return
        this.drawColor := Format("{:06X}", color & 0xFFFFFF)
        updates := [{ControlName:"DrawSwatch", PropertyName:"Background", Value:"#" this.drawColor}]
        this.RememberDrawColor(this.drawColor, updates)
        this.ui.BatchUpdate(updates)
    }

    OpenImageColor(prefix, *) {
        ui := this.ui
        try color := Format("{:06X}", RmtImageTools.Color(ui.Query(prefix "Color")) & 0xFFFFFF)
        catch ValueError
            color := "FFFFFF"
        result := XColorPicker.Show({Title:GetLang("颜色"), DefaultColor:"#" color, Owner:ui.wpfHwnd, Modal:true})
        if result.Status == "OK" && this.ui == ui
            this.OnImageColorPicked(prefix,0,0,SubStr(result.Color,-6))
    }

    PickImageColor(prefix, *) {
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnImageColorPicked",prefix))
    }

    OnImageColorPicked(prefix,x,y,color) {
        if this.CanvasClosing() || this.mode != (prefix == "ImageText" ? "text" : "gradient")
            return
        this.ui.Update(prefix "Color","Text",StrUpper(color))
        this.ImageColorChanged(prefix,Map(prefix "Color",color))
    }

    ImageColorChanged(prefix,state,*) {
        if this.CanvasClosing()
            return
        try color := Format("{:06X}",RmtImageTools.Color(state.Get(prefix "Color","")) & 0xFFFFFF)
        catch ValueError
            return
        this.ui.Update(prefix "Swatch","Background","#" color)
        if prefix == "ImageText"
            this.QueueCaption()
        else if this.mode == "gradient" {
            style := this.gradientStyle.Clone()
            if prefix == "GradientStart"
                style.first := color
            else
                style.last := color
            this.UpdateGradientStyle(style)
        }
    }

    OpenDrawColor(*) {
        ui := this.ui
        result := XColorPicker.Show({Title:GetLang("颜色"), DefaultColor:"#" this.drawColor, Owner:ui.wpfHwnd, Modal:true})
        if (result.Status == "OK" && this.ui == ui)
            this.ChooseColor(SubStr(result.Color, -6))
    }

    PickDrawColor(*) {
        MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "OnDrawColorPicked"))
    }

    OnDrawColorPicked(x, y, color) {
        this.ChooseColor(color)
    }

    BuildPointOptions(panel, mode) {
        if (mode == "multi")
            this.AddLiveSlider(panel, "匹配数量", "ImageMatchCount", 0, 10, 0, 1)
        this.AddLiveSlider(panel, "容差", "Tolerance_" mode, 0, 255, 8, 1)
        this.AddLiveSlider(panel, "密集度", "Density_" mode, 0, 100, 50, 1)
        if (mode == "super")
            this.BuildPointActions(panel, mode)
    }

    BuildPointActions(panel, mode) {
        this.IconButton(panel, "AutoFill_" mode, 0xE945, "自动补点").Margin("0,2,4,0")
        this.ToolButton(panel, "Clear_" mode, 0xE74D, "清空点位").Margin("0,2,0,0")
    }

    BuildImageInfo(parent) {
        info := parent.Add("Border").BorderThickness("0,0,0,1").BorderBrush("{DynamicResource ControlBorder}")
            .Padding("46,0,0,8").Margin("0,0,0,10").Add("Grid").Cols("*", "Auto", "Auto", "Auto")
        info.Add("TextBlock").Name("ImagePath").TextTrimming("CharacterEllipsis").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(12)
        for i, name in ["TemplateSize", "ImageStatus", "ViewPercent"]
            info.Add("TextBlock").Grid_Column(i).Name(name).Margin("18,0,0,0").FontSize(12)
                .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
    }

    BuildMatchBar(buttons) {
        row := buttons.Add("ScrollViewer").Grid_ColumnSpan(3).Margin("0,0,112,0").VerticalAlignment("Center")
            .HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Disabled").Add("StackPanel").Orientation("Horizontal")
            .ToolTip(GetLang("点位保存在搜索指令中，不写入图片。"))
        row.Add("TextBlock").Text(GetLang("匹配数据")).VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        for mode in ["multi", "super"] {
            row.Add("Border").Width(10).Height(10).Margin("16,0,6,0")
                .CornerRadius(mode == "multi" ? 5 : 1).Background(mode == "multi" ? "#1685DA" : "#C24CB2")
            row.Add("TextBlock").Name("Count_" mode).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        }
        row.Add("TextBlock").Name("MatchState").VerticalAlignment("Center").Margin("18,0,0,0")
            .Foreground("{DynamicResource TextSub}").FontWeight("SemiBold")
    }

    ; 点位始终使用原图像素坐标，按视口缩放反算标记大小。两组重合时仍能看到方框和圆心。
    PointMarkers(points, mode, editing := false) {
        scale := 1 / Max(0.005, this.ViewZoom)
        normal := mode == "multi"
        diameter := (editing ? 14 : normal ? 9 : 15) * scale
        color := normal ? "#1685DA" : "#C24CB2"
        shape := normal ? "Ellipse" : "Rectangle"
        markup := ""
        drag := this.multiDrag
        for index, point in points {
            if (editing && IsObject(drag) && drag.points == points && drag.target == point)
                point := drag.preview
            x := point.X + 0.5, y := point.Y + 0.5
            markup .= '<' shape ' Canvas.Left="' (x - diameter/2) '" Canvas.Top="' (y - diameter/2)
                . '" Width="{Binding Source=' diameter '}" Height="{Binding Source=' diameter '}" Fill="' color
                . '" Stroke="White" StrokeThickness="' (1.5 * scale) '"/>'
            if (editing && points.Length <= 64)
                markup .= '<TextBlock Canvas.Left="' (x + diameter/2) '" Canvas.Top="' (y - diameter/2)
                    . '" Text="' index '" Foreground="White" Background="#A0000000" FontSize="' (11 * scale) '"/>'
        }
        return markup
    }

    BindWorkspace() {
        for tool in this.OperationOrder()
            this.ui.OnEvent("Tool_" tool, "Click", ObjBindMethod(this, "SelectMode", tool))
        this.ui.OnEvent("BrushErase", "Click", ObjBindMethod(this, "SetBrush", false))
        this.ui.OnEvent("BrushRestore", "Click", ObjBindMethod(this, "SetBrush", true))
        this.samples.ui := this.ui
        this.samples.ToolOnly := "cutout"
        this.samples.CropAction := ObjBindMethod(this, "ReceiveSample")
        for name, method in Map("BtnSampleImport", "_SampleImport", "BtnSampleShot", "_SampleShot")
            this.ui.OnEvent(name, "Click", ObjBindMethod(this.samples, method))
        this.ui.OnEvent("BtnSampleExtract", "Click", ObjBindMethod(this, "ExtractSamples"))
        this.ui.OnEvent("ChkSampleFixed", "Checked", ObjBindMethod(this.samples, "_SampleFixedChanged", true))
        this.ui.OnEvent("ChkSampleFixed", "Unchecked", ObjBindMethod(this.samples, "_SampleFixedChanged", false))
        this.ui.OnEvent("SampleThresholdSlider", "ValueChanged", ObjBindMethod(this.samples, "_SampleThresholdChanged"))
        loop 60
            this.ui.OnEvent("BtnSampleDel" A_Index, "Click", ObjBindMethod(this.samples, "_SampleDelete", A_Index))
        this.ui.OnEvent("ImageBrushSize", "ValueChanged", ObjBindMethod(this, "SliderChanged", "ImageBrushSize"))
        if (this.kind == "editor") {
            this.ui.OnEvent("ImageColorTolerance", "ValueChanged", ObjBindMethod(this, "SliderChanged", "ImageColorTolerance"))
            for spec in [["PreviewMouseLeftButtonDown","down"],["PreviewMouseMove","move"],["PreviewMouseLeftButtonUp","up"],["PreviewMouseRightButtonDown","remove"]]
                this.ui.OnEvent("ImageCurve", spec[1], ObjBindMethod(this, "CurveMouse", spec[2]))
            for i, preset in ToolImageGui.CurvePresets
                this.ui.OnEvent("CurvePreset" i, "Click", XamlWin.BindCurrent(this, "CurvePreset", i))
            this.ui.OnEvent("CurveReset", "Click", XamlWin.BindCurrent(this, "CurvePreset", 0))
            this.ui.OnEvent("LevelReset", "Click", XamlWin.BindCurrent(this, "ResetLevels"))
            for name in ["InputLevels","OutputLevels"]
                for spec in [["PreviewMouseLeftButtonDown","down"],["PreviewMouseMove","move"],["PreviewMouseLeftButtonUp","up"]]
                    this.ui.OnEvent(name, spec[1], XamlWin.BindCurrent(this,"LevelMouse",name,spec[2]))
            for i, spec in ToolImageGui.LevelFields
                for event in ["LostFocus","PreviewKeyDown:Return"]
                    this.ui.OnEvent("CurveLevel" i, event, XamlWin.BindCurrent(this, "CommitLevel", i))
            for name in ["ImageFontSize", "ImageOpacity"]
                this.ui.OnEvent(name, "ValueChanged", XamlWin.BindCurrent(this, "SliderChanged", name))
            this.ui.OnEvent("ImageViewport", "ImageOutsideClick", XamlWin.BindCurrent(this, "HideCaptionFrame"))
            this.ui.OnEvent("ImageText", "TextChanged", XamlWin.BindCurrent(this, "QueueCaption"))
            this.ui.OnEvent("ImageText", "PreviewKeyDown:Return", XamlWin.BindCurrent(this, "EndCaptionInput"))
            this.ui.OnEvent("ImageText", "LostFocus", XamlWin.BindCurrent(this, "EndCaptionInput"))
            for prefix in ["ImageText","GradientStart","GradientEnd"] {
                this.ui.OnEvent(prefix "Color", "TextChanged", XamlWin.BindCurrent(this, "ImageColorChanged",prefix))
                this.ui.OnEvent("Btn" prefix "Swatch", "Click", XamlWin.BindCurrent(this, "OpenImageColor",prefix))
                this.ui.OnEvent("Btn" prefix "Eyedropper", "Click", XamlWin.BindCurrent(this, "PickImageColor",prefix))
            }
            this.ui.OnEvent("GradientReverse","Click",XamlWin.BindCurrent(this,"ReverseGradient"))
            this.ui.OnEvent("GradientOpacity","ValueChanged",XamlWin.BindCurrent(this,"SliderChanged","GradientOpacity"))
            this.ui.OnEvent("DrawSize", "ValueChanged", ObjBindMethod(this, "SliderChanged", "DrawSize"))
            this.ui.OnEvent("DrawColor", "TextChanged", XamlWin.BindCurrent(this, "UpdateDrawSwatch"))
            this.ui.OnEvent("BtnDrawSwatch", "Click", XamlWin.BindCurrent(this, "OpenDrawColor"))
            this.ui.OnEvent("BtnDrawEyedropper", "Click", XamlWin.BindCurrent(this, "PickDrawColor"))
            loop this.drawColors.Length
                this.ui.OnEvent("Swatch_" A_Index, "Click", XamlWin.BindCurrent(this, "ChooseRecentColor", A_Index))
        }
        if (this.HasMatching()) {
            for mode in ["multi", "super"] {
                this.ui.OnEvent("AutoFill_" mode, "Click", ObjBindMethod(this, "FillPoints"))
                this.ui.OnEvent("Density_" mode, "ValueChanged", ObjBindMethod(this, "SliderChanged", "Density_" mode))
                this.ui.OnEvent("Tolerance_" mode, "ValueChanged", ObjBindMethod(this, "SliderChanged", "Tolerance_" mode))
                this.ui.OnEvent("Clear_" mode, "Click", ObjBindMethod(this, "ClearPoints"))
            }
        }
    }

    ToggleSamples(on) {
        if (!IsObject(this.samples) || this.samples.SampleMode == on)
            return
        this.ui.Update("ImageCanvasFrame", "Visibility", on ? "Collapsed" : "Visible")
        this.ui.Update("SampleStage", "Visibility", on ? "Visible" : "Collapsed")
        if (on) {
            this.samples.SampleMode := true
            this.samples._sourcePath := this.source
            this.samples._SampleSyncControls()
        } else
            this.samples._SampleCleanupTemp()
    }

    ReceiveSample(path) {
        this.sampleResult := path
        return false
    }

    ExtractSamples(*) {
        this.sampleResult := ""
        this.samples._SampleExport()
        if (this.closed || this.sampleResult == "" || this.mode != "sample")
            return
        this.SelectMode("file")
        if (this.source == "")
            this.LoadSource(this.sampleResult)
        else
            this.ShowResult(this.sampleResult)
    }

    Highlight(name, active) {
        this.ui.Update(name, "Background", active ? "{DynamicResource ActionBg}" : "Transparent")
        this.ui.Update(name, "Foreground", active ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}")
        this.ui.Update(name, "BorderBrush", active ? "{DynamicResource ActionStroke}" : "{DynamicResource ControlBorder}")
    }

    ResetCutoutMask() {
        if (!this.maskPaths.Length)
            return
        if (IsObject(this.ui))
            this.ui.Update("CutoutMask", "Source", "")
        for path in this.maskPaths
            try FileDelete(path)
        this.maskPaths := [], this.maskIndex := 0
    }

    RefreshCutoutMask() {
        if (!this.strokes.Length) {
            this.ResetCutoutMask()
            return
        }
        mask := ImageProcessGui.CreateCutoutMask(this.width, this.height, this.strokes)
        if (!mask)
            return
        try {
            ; 交替写入两个缓存，避免 WPF 正在读取的蒙版被覆盖。
            if (!this.maskPaths.Length) {
                dir := RmtImageTools.WorkDir()
                this.maskPaths := [RmtPaths.Join(dir, "mask-a.png"), RmtPaths.Join(dir, "mask-b.png")]
            }
            index := this.maskIndex == 1 ? 2 : 1
            if (Gdip_SaveBitmapToFile(mask, this.maskPaths[index]) != 0)
                return
            this.ui.Update("CutoutMask", "Source", RmtPaths.ImageSource(this.maskPaths[index]))
            this.maskIndex := index
            return true
        } finally Gdip_DisposeImage(mask)
    }

    ; WPF 视口已捕获鼠标。抠图只使用同一条有序的按下、移动、松开事件流，
    ; 不再轮询实时鼠标位置，避免松开后把新坐标补进上一笔。
    BeginCutoutStroke(point) {
        this.CancelCutoutStroke()
        if (this.restoring && !this.strokes.Length)
            return
        size := this.cutoutSize
        offset := Mod(size, 2) ? 0.5 : 1
        x := point.x + offset, y := point.y + offset
        this.activeCutout := {size:size, erase:this.restoring, points:[point], offset:offset
            , path:"M" x "," y " L" (x + 0.001) "," y}
        this.dragging := true
        this.ui.Update("CutoutTrail", "Stroke", this.restoring ? "#AD18BF98" : "#ADFF5050")
        this.ui.Update("CutoutTrail", "StrokeThickness", size)
        this.ui.Update("CutoutTrail", "Data", this.activeCutout.path)
        this.ui.Update("CutoutTrail", "Visibility", "Visible")
    }

    ExtendCutoutStroke(point) {
        stroke := this.activeCutout
        if (!IsObject(stroke) || !IsObject(point))
            return
        last := stroke.points[-1]
        if (last.x == point.x && last.y == point.y)
            return
        stroke.points.Push(point)
        stroke.path .= " " (point.x + stroke.offset) "," (point.y + stroke.offset)
        this.ui.Update("CutoutTrail", "Data", stroke.path)
    }

    CancelCutoutStroke() {
        if (!IsObject(this.activeCutout))
            return
        this.activeCutout := "", this.dragging := false
        if (IsObject(this.ui))
            this.ui.Update("CutoutTrail", "Visibility", "Collapsed")
    }

    FinishCutoutStroke(endPoint) {
        stroke := this.activeCutout
        if (!IsObject(stroke))
            return
        ; 在插值和生成蒙版之前截断输入，重复松开和延迟移动均无效。
        this.CancelCutoutStroke()
        this.busy := true
        try {
            if (IsObject(endPoint))
                stroke.points.Push(endPoint)
            points := [stroke.points[1]]
            for point in stroke.points {
                last := points[-1]
                steps := Ceil(Max(Abs(point.x - last.x), Abs(point.y - last.y)) / Max(1, stroke.size / 3))
                loop steps
                    points.Push({x:Round(last.x + (point.x - last.x) * A_Index / steps)
                        , y:Round(last.y + (point.y - last.y) * A_Index / steps)})
            }
            before := this.CanvasEditState()
            this.strokes.Push({size:stroke.size, erase:stroke.erase, points:points})
            try {
                if (!this.RefreshCutoutMask())
                    throw Error(GetLang("预览生成失败"))
            } catch as err {
                this.strokes.Pop()
                if (!this.closed)
                    RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
                return
            }
            this.pendingUndo.Push(before), this.pendingRedo := []
            this.SyncHistoryButtons()
        } finally this.busy := false
    }

    gradient := ""
    gradientStart := ""
    gradientStyle := {first:"000000",last:"FFFFFF",opacity:65}

    BuildGradient(panel) {
        this.BuildImageColorRow(panel,"GradientStart","000000","起始色").Margin("0,0,8,0")
        this.ToolButton(panel,"GradientReverse",0xE790,"反转")
        this.BuildImageColorRow(panel,"GradientEnd","FFFFFF","结束色").Margin("0,0,8,0")
        this.AddLiveSlider(panel,"可见度","GradientOpacity",0,100,65,1)
    }

    UpdateGradientStyle(style) {
        prev := this.gradientStyle
        if prev.first == style.first && prev.last == style.last && prev.opacity == style.opacity
            return
        if IsObject(this.gradient) {
            if !this.HasOwnProp("gradientEditTime") || A_TickCount-this.gradientEditTime > 450 || this.pendingRedo.Length
                this.RecordGradient()
            this.gradientEditTime := A_TickCount
        }
        this.gradientStyle := style
        this.RenderCanvasEdits()
    }

    RecordGradient() {
        this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
        this.gradientEditTime := 0
        this.SyncHistoryButtons()
    }

    ShowGradientStyle() {
        style := this.gradientStyle
        for prefix, color in Map("GradientStart",style.first,"GradientEnd",style.last) {
            this.ui.Update(prefix "Color","Text",color)
            this.ui.Update(prefix "Swatch","Background","#" color)
        }
        this.ui.Update("GradientOpacity","Value",style.opacity)
        this.ui.Update("GradientOpacityValue","Text",style.opacity "%")
    }

    ReverseGradient(*) {
        style := this.gradientStyle
        this.gradientEditTime := 0
        this.UpdateGradientStyle({first:style.last,last:style.first,opacity:style.opacity})
        this.gradientEditTime := 0
        this.ShowGradientStyle()
    }

    DragGradient(point, finish := false) {
        if !IsObject(this.gradientStart) || !IsObject(point)
            return
        a := this.gradientStart
        if !this.gradientRecorded && (point.x-a.x)**2+(point.y-a.y)**2 >= 1 {
            this.RecordGradient()
            this.gradientRecorded := true
        }
        if this.gradientRecorded && (point.x != a.x || point.y != a.y)
            this.gradient := {start:a,end:point}
        if finish
            this.EndCanvasDrag()
        this.RenderCanvasEdits()
    }

    GradientOverlay() {
        g := this.gradient, style := this.gradientStyle
        if !IsObject(g)
            return ""
        a := g.start, b := g.end
        markup := '<Rectangle Width="{Binding Source=' this.width '}" Height="{Binding Source=' this.height '}" Opacity="' style.opacity/100 '">'
            . '<Rectangle.Fill><LinearGradientBrush MappingMode="Absolute" StartPoint="' a.x ',' a.y '" EndPoint="' b.x ',' b.y '" SpreadMethod="Pad">'
            . '<GradientStop Offset="0" Color="#' style.first '"/><GradientStop Offset="1" Color="#' style.last '"/>'
            . '</LinearGradientBrush></Rectangle.Fill></Rectangle>'
        if this.dragging && this.gradientRecorded {
            unit := 1/this.ViewZoom
            for color in ["Black","White"]
                markup .= '<Line X1="' a.x '" Y1="' a.y '" X2="' b.x '" Y2="' b.y '" Stroke="' color '" StrokeThickness="' (color == "Black" ? 3 : 1)*unit '"/>'
        }
        return markup
    }

    curvePoints := [{x:0,y:0}, {x:255,y:255}]
    curveDrag := 0
    curveQueued := false
    curvePreviewDir := ""

    ; 五个固定输入值 0、64、128、192、255 对应的输出亮度。
    static CurvePresets := [
        ["提亮暗部，压低高光", [8,91,128,165,247]],
        ["整体提亮", [0,90,161,217,255]],
        ["整体压暗", [0,39,95,166,255]],
        ["提亮暗部", [0,94,140,192,255]],
        ["压低高光", [0,64,116,162,255]],
        ["增强对比", [0,43,128,213,255]],
        ["胶片褪色", [27,79,132,187,236]]]
    static LevelFields := [["输入黑场",0,254,1], ["中间调",0.1,3,0.01], ["输入白场",1,255,1]
        , ["输出黑场",0,254,1], ["输出白场",1,255,1]]
    static DefaultLevels := [0,1,255,0,255]
    levels := ToolImageGui.DefaultLevels.Clone()
    levelDrag := 0

    BuildCurve(panel) {
        panel.Add("Viewbox").Width(156).Height(156).VerticalAlignment("Center").Margin("0,0,8,0")
            .Add("Canvas").Name("ImageCurve").Background("Transparent").Cursor("Cross")
            .SetMarkup("Width", "{Binding Source=273}").SetMarkup("Height", "{Binding Source=273}")
        side := panel.Add("Grid").VerticalAlignment("Center").Cols("*","*").Rows("Auto","Auto","Auto","Auto","Auto")
        curveHeader := side.Add("Grid").Grid_ColumnSpan(2).Cols("Auto","*","Auto").Margin("0,0,0,4")
        curveHeader.Add("TextBlock").Text(GetLang("曲线")).FontWeight("SemiBold").VerticalAlignment("Center")
        curveHeader.Add("TextBlock").Name("CurveReadout").Grid_Column(1).HorizontalAlignment("Center").VerticalAlignment("Center")
        CmdEditorForm.TextButton(curveHeader, "CurveReset", "重置曲线").Grid_Column(2)
        for i, preset in ToolImageGui.CurvePresets {
            button := CmdEditorForm.TextButton(side, "CurvePreset" i, preset[1]).Height(30)
            if i == 1
                button.Grid_Row(1).Grid_ColumnSpan(2)
            else
                button.Grid_Row(1+i//2).Grid_Column(Mod(i,2)).Margin(Mod(i,2) ? "3,6,0,0" : "0,6,3,0")
        }
        panel.Add("Border").Width(1).Height(164).Margin("8,0").Background("{DynamicResource ControlBorder}")
        section := panel.Add("StackPanel").VerticalAlignment("Center")
        header := section.Add("Grid").Cols("*","Auto").Margin("0,0,0,4")
        header.Add("TextBlock").Text(GetLang("色阶")).FontWeight("SemiBold").VerticalAlignment("Center")
        CmdEditorForm.TextButton(header, "LevelReset", "重置色阶").Grid_Column(1)
        for name in ["InputLevels","OutputLevels"] {
            input := name == "InputLevels"
            canvas := section.Add("Viewbox").Width(238).Add("Canvas").Name(name).Cursor("SizeWE")
                .Background("Transparent").SetMarkup("Width","{Binding Source=273}")
                .SetMarkup("Height",input ? "{Binding Source=83}" : "{Binding Source=30}")
            if input {
                graph := canvas.Add("Canvas").SetProp("Canvas.Left",9).IsHitTestVisible("False")
                    .SetMarkup("Width","{Binding Source=256}").SetMarkup("Height","{Binding Source=64}")
                    .Background("{DynamicResource BgColor}")
                graph.Add("Path").Name("LevelHistogram").Fill("{DynamicResource TextMain}").Opacity(0.75)
            }
            canvas.Add("Canvas").Name(name "Handles").IsHitTestVisible("False")
            row := this.ParameterRow(section, input ? "输入色阶" : "输出色阶").Margin("0").MinHeight(24)
            row._Children[1]._Children[2].Width("*")
            values := row.Add("Grid").Grid_Column(1).Cols("*","*","*")
            for j, i in (input ? [1,2,3] : [4,5]) {
                tip := GetLang(ToolImageGui.LevelFields[i][1])
                values.Add("TextBox").Name("CurveLevel" i).Grid_Column(input ? j-1 : (j-1)*2)
                    .Style("{StaticResource RmtSingleLineTextBox}").MinWidth(0).MinHeight(22).Height(22)
                    .TextAlignment("Center").Margin("1,0").ToolTip(tip).SetProp("AutomationProperties.Name",tip)
            }
        }
    }

    LevelText(i, value) => i == 2 ? Format("{:.2f}", value) : Round(value)

    LevelPosition(i) {
        l := this.levels
        return i == 2 ? l[1]+(l[3]-l[1])*0.5**l[2] : l[i]
    }

    DrawLevelRail(input) {
        name := input ? "InputLevels" : "OutputLevels"
        markup := '<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">'
        if input
            markup .= '<Line X1="9" X2="265" Y1="64" Y2="64" Stroke="{DynamicResource TextMain}"/>'
        else
            markup .= '<Rectangle Canvas.Left="9" Canvas.Top="2" Width="{Binding Source=256}" Height="{Binding Source=10}">'
                . '<Rectangle.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Offset="0" Color="Black"/>'
                . '<GradientStop Offset="1" Color="White"/></LinearGradientBrush></Rectangle.Fill></Rectangle>'
        for i in (input ? [1,2,3] : [4,5]) {
            x := 9+this.LevelPosition(i), y := input ? 65 : 13
            color := i == 2 ? "#888888" : (i == 1 || i == 4 ? "Black" : "White")
            markup .= '<Path Canvas.Left="' x '" Canvas.Top="' y '" Data="M0,0 L7,8 V14 H-7 V8 Z" Fill="' color
                . '" Stroke="' (this.levelDrag == i ? "{DynamicResource Accent}" : "#828282") '" StrokeThickness="1.5"/>'
        }
        this.ui.Update(name "Handles", "ClearItems", "")
        this.ui.Update(name "Handles", "AddXamlItem", markup '</Canvas>')
    }

    SyncLevels() {
        this.levelDrag := 0
        for i, value in this.levels
            this.ui.Update("CurveLevel" i, "Text", this.LevelText(i,value))
        this.DrawLevelRail(true)
        this.DrawLevelRail(false)
    }

    ResetLevels(*) {
        if this.CanvasClosing() || this.mode != "curve" || this.source == ""
            return
        if JSON.stringify(this.levels) == JSON.stringify(ToolImageGui.DefaultLevels)
            return
        this.SaveCurveEdit()
        this.levels := ToolImageGui.DefaultLevels.Clone()
        this.SyncLevels()
        this.QueueLivePreview()
    }

    CommitLevel(i, *) {
        if this.CanvasClosing() || this.mode != "curve"
            return
        name := "CurveLevel" i
        value := this.ui.Query(name)
        if IsNumber(value) && this.source != ""
            this.SetLevel(i, Number(value))
        this.ui.Update(name, "Text", this.LevelText(i,this.levels[i]))
    }

    SetLevel(i, value) {
        spec := ToolImageGui.LevelFields[i]
        value := Round(Max(spec[2],Min(spec[3],value)), i == 2 ? 2 : 0)
        if i == 1 || i == 4
            value := Min(value, this.levels[i == 1 ? 3 : 5]-1)
        if i == 3 || i == 5
            value := Max(value, this.levels[i == 3 ? 1 : 4]+1)
        if value == this.levels[i]
            return
        if !this.levelDrag || !this.levelRecorded {
            this.SaveCurveEdit()
            this.levelRecorded := true
        }
        this.levels[i] := value
        this.ui.Update("CurveLevel" i, "Text", this.LevelText(i,value))
        this.DrawLevelRail(i <= 3)
        this.QueueLivePreview()
    }

    LevelMouse(name, action, state, *) {
        if this.CanvasClosing() || this.mode != "curve" || this.source == "" || (!this.levelDrag && action != "down")
            return
        pos := StrSplit(state.Get(name,""), ",")
        if pos.Length != 2 || !IsNumber(pos[1])
            return
        x := pos[1]-9, input := name == "InputLevels"
        if action == "down" {
            if input && pos[2] < 59
                return
            best := 1000
            for i in (input ? [1,2,3] : [4,5]) {
                delta := this.LevelPosition(i)-x
                if Abs(delta) < best {
                    best := Abs(delta), this.levelDrag := i
                    this.levelOffset := best <= 8 ? delta : 0
                }
            }
            this.levelRecorded := false
            this.DrawLevelRail(input)
        }
        i := this.levelDrag, x += this.levelOffset
        if i == 2 {
            if action != "down" && Abs(x-this.LevelPosition(2)) > 0.001 {
                ratio := Max(0.125, Min(0.5**0.1, (x-this.levels[1])/(this.levels[3]-this.levels[1])))
                this.SetLevel(2,Log(ratio)/Log(0.5))
            }
        } else
            this.SetLevel(i,x)
        if action == "up" {
            this.levelDrag := 0
            this.DrawLevelRail(input)
        }
    }

    ; 先调整曲线，再映射输入黑白场、伽马和输出范围，共用一次像素查表。
    ToneTable() {
        table := this.CurveTable(), levels := this.levels
        for i, v in table {
            t := Max(0,Min(1,(v-levels[1])/(levels[3]-levels[1])))
            table[i] := Round(levels[4]+(levels[5]-levels[4])*t**(1/levels[2]))
        }
        return table
    }

    ; 形状保持的分段三次插值，平坦处和极值处切线为零，避免过冲。
    CurveTable() {
        points := this.curvePoints, slopes := [], tangent := [], values := []
        loop points.Length-1 {
            a := points[A_Index], b := points[A_Index+1]
            slopes.Push((b.y-a.y)/(b.x-a.x))
        }
        tangent.Push(slopes[1])
        loop slopes.Length-1 {
            left := slopes[A_Index], right := slopes[A_Index+1]
            tangent.Push(left*right<=0 ? 0 : 2*left*right/(left+right))
        }
        tangent.Push(slopes[-1])
        loop slopes.Length {
            i := A_Index
            a := points[i], b := points[i+1], span := b.x-a.x
            loop span {
                t := (A_Index-1)/span
                v := a.y+(b.y-a.y)*t*t*(3-2*t)
                    + span*t*(1-t)*((1-t)*tangent[i]-t*tangent[i+1])
                values.Push(Max(0, Min(255, Round(v))))
            }
        }
        values.Push(points[-1].y)
        return values
    }

    DrawCurve(newSource := false) {
        markup := '<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" IsHitTestVisible="False">'
        loop 5 {
            pos := 9+(A_Index-1)*63.75
            markup .= '<Path Stroke="{DynamicResource TextMain}" Opacity="0.22" StrokeThickness="1.5" Data="M9,' pos ' H264 M' pos ',9 V264"/>'
        }
        markup .= '<Line X1="9" Y1="264" X2="264" Y2="9" Stroke="{DynamicResource TextMain}" Opacity="0.4" StrokeDashArray="4 4" StrokeThickness="1.5"/>'
        path := "", mapping := newSource ? "new:" : ""
        for i, value in this.CurveTable() {
            path .= (i == 1 ? "M" : " L") (8+i) "," (264-value)
            mapping .= (i == 1 ? "" : ",") value
        }
        this.ui.Update("LevelHistogram", "LevelHistogram", mapping)
        markup .= '<Path Stroke="{DynamicResource Accent}" StrokeThickness="3" StrokeLineJoin="Round" Data="' path '"/>'
        for i, point in this.curvePoints
            markup .= '<Ellipse Canvas.Left="' point.x+2 '" Canvas.Top="' 257-point.y '" Width="{Binding Source=14}" Height="{Binding Source=14}"'
                . ' Fill="{DynamicResource ControlBg}" Stroke="{DynamicResource Accent}" StrokeThickness="3"/>'
        this.ui.Update("ImageCurve", "ClearItems", "")
        this.ui.Update("ImageCurve", "AddXamlItem", markup '</Canvas>')
        p := this.curveDrag ? this.curvePoints[this.curveDrag] : ""
        this.ui.Update("CurveReadout", "Text", IsObject(p) ? p.x "→" p.y : "")
    }

    SaveCurveEdit() {
        this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
        this.SyncHistoryButtons()
    }

    CurvePreset(index, *) {
        if this.CanvasClosing() || this.mode != "curve" || this.source == ""
            return
        points := []
        if index {
            for i, x in [0,64,128,192,255]
                points.Push({x:x,y:ToolImageGui.CurvePresets[index][2][i]})
        } else
            points := [{x:0,y:0},{x:255,y:255}]
        if JSON.stringify(points) == JSON.stringify(this.curvePoints)
            return
        this.SaveCurveEdit()
        this.curvePoints := points, this.curveDrag := 0
        this.DrawCurve()
        this.QueueLivePreview()
    }

    CurveMouse(action, state, *) {
        if this.CanvasClosing() || this.mode != "curve" || this.source == "" || (!this.curveDrag && (action == "move" || action == "up"))
            return
        pos := StrSplit(state.Get("ImageCurve",""), ",")
        if pos.Length != 2 || !IsNumber(pos[1]) || !IsNumber(pos[2])
            return
        x := Max(0,Min(255,Round(pos[1]-9))), y := Max(0,Min(255,Round(264-pos[2])))
        points := this.curvePoints
        if action == "down" || action == "remove" {
            hit := 0, best := 13**2, insert := 1
            for i, p in points {
                distance := (p.x-x)**2+(p.y-y)**2
                if distance <= best
                    hit := i, best := distance
                if p.x < x
                    insert := i+1
            }
            if action == "remove" {
                if hit <= 1 || hit == points.Length
                    return
                this.SaveCurveEdit()
                points.RemoveAt(hit)
                this.curveDrag := 0
            } else {
                if !hit && points[insert].x == x
                    hit := insert
                this.curveRecorded := !hit
                if !hit {
                    this.SaveCurveEdit()
                    points.InsertAt(insert,{x:x,y:y})
                }
                this.curveDrag := hit ? hit : insert
                this.curveOffset := {x:points[this.curveDrag].x-x, y:points[this.curveDrag].y-y}
            }
        } else {
            i := this.curveDrag
            x := (i == 1 || i == points.Length) ? points[i].x : Max(points[i-1].x+1,Min(points[i+1].x-1,x+this.curveOffset.x))
            y := Max(0,Min(255,y+this.curveOffset.y))
            if points[i].x != x || points[i].y != y {
                if !this.curveRecorded
                    this.SaveCurveEdit(), this.curveRecorded := true
                points[i] := {x:x,y:y}
            }
            if action == "up"
                this.curveDrag := 0
        }
        this.DrawCurve()
        this.QueueLivePreview()
    }

    captions := []
    captionIndex := 0
    captionDrag := ""
    captionPointer := ""
    captionTimer := ""
    captionQueued := false
    captionDir := ""

    ResetCaptions() {
        this.captionFrameHidden := false
        this.captionPointer := ""
        if this.HasOwnProp("lastCaptionEdit")
            this.DeleteProp("lastCaptionEdit")
        if IsObject(this.captionTimer)
            SetTimer(this.captionTimer, 0)
        if this.captionEditing && !this.CanvasClosing()
            this.ui.Update("ImageText", "Visibility", "Collapsed")
        this.captionEditing := false
        this.captionTimer := "", this.captionQueued := false, this.captionIndex := 0, this.captions := []
        if (this.captionDir != "") {
            try DirDelete(this.captionDir)
            this.captionDir := ""
        }
    }

    HasCaptionText() {
        for item in this.captions
            if IsObject(item.raster)
                return true
        return false
    }

    captionFrameHidden := false
    captionEditing := false

    CaptionFields() {
        fields := this.ui.Query("ImageText", "ImageFontSize>Value", "ImageOpacity>Value", "ImageTextColor")
        return {text:fields["ImageText"], size:Round(fields["ImageFontSize>Value"])
            , opacity:Round(fields["ImageOpacity>Value"]), color:fields["ImageTextColor"], angle:0}
    }

    ShowCaptionFields() {
        if !this.captionIndex {
            this.ui.Update("ImageText", "Text", "")
            return
        }
        label := this.captions[this.captionIndex]
        this.ui.Update("ImageText", "Text", label.text)
        this.ui.Update("ImageFontSize", "Value", label.size)
        this.ui.Update("ImageOpacity", "Value", label.opacity)
        this.ui.Update("ImageTextColor", "Text", label.color)
        this.ui.Update("ImageTextSwatch", "Background", "#" Trim(label.color, " #"))
    }

    CaptionPose(label) => label.x "," label.y "," label.w "," label.h "," label.angle

    StartCaptionInput(point) {
        if !this.captionIndex || this.CanvasClosing()
            return
        this.captionEditing := true
        this.RenderCanvasEdits()
        this.ui.Update("ImageText", "Focus", "True")
        label := this.captions[this.captionIndex]
        localPoint := this.CaptionPoint(label, point.x, point.y, true)
        this.ui.Update("ImageText", "CaptionCaret", (localPoint.x-label.x) "," (localPoint.y-label.y))
    }

    EndCaptionInput(*) {
        if !this.captionEditing
            return
        this.captionEditing := false
        if this.CanvasClosing()
            return
        this.ui.Update("ImageText", "Visibility", "Collapsed")
        if (this.mode == "text" && this.captionIndex) {
            try this.SyncCaption()
            this.RenderCanvasEdits()
        }
    }

    QueueCaption(*) {
        if (this.CanvasClosing() || this.mode != "text" || !this.captionIndex)
            return
        if !IsObject(this.captionTimer)
            this.captionTimer := ObjBindMethod(this, "PreviewCaption")
        ; 合并同一帧的多次变更，连续拖动滑块时也刷新预览。
        if !this.captionQueued {
            this.captionQueued := true
            SetTimer(this.captionTimer, -60)
        }
    }

    PreviewCaption() {
        this.captionQueued := false
        if (this.CanvasClosing() || this.mode != "text" || !this.captionIndex || this.busy)
            return
        ; 颜色值输入完成前保留上次预览，提交时再提示。
        try this.SyncCaption()
    }

    ; 所有变换均以原图坐标和文本中心计算，命中时做反向旋转。
    CaptionPoint(label, x, y, inverse := false) {
        cx := label.x+label.w/2, cy := label.y+label.h/2
        angle := label.angle * (inverse ? -1 : 1) * 3.141592653589793/180
        dx := x-cx, dy := y-cy
        return {x:cx+dx*Cos(angle)-dy*Sin(angle), y:cy+dx*Sin(angle)+dy*Cos(angle)}
    }

    CaptionHandle(label) {
        unit := 1/this.ViewZoom, cx := label.x+label.w/2
        for y in [label.y-20*unit, label.y+label.h+20*unit, label.y, label.y+label.h] {
            point := this.CaptionPoint(label, cx, y)
            if point.x>=0 && point.x<this.width && point.y>=0 && point.y<this.height
                return {x:point.x,y:point.y,localY:y-label.y}
        }
        return ""
    }

    CaptionAngle(point, cx, cy) {
        return DllCall("msvcrt\atan2", "Double", point.y-cy, "Double", point.x-cx, "Cdecl Double") * 180/3.141592653589793
    }

    PlaceCaption(label, x, y) {
        a := label.angle*3.141592653589793/180
        halfW := Min(this.width/2, (Abs(Cos(a))*label.w + Abs(Sin(a))*label.h)/2)
        halfH := Min(this.height/2, (Abs(Sin(a))*label.w + Abs(Cos(a))*label.h)/2)
        label.x := Round(Max(halfW, Min(this.width-halfW, x+label.w/2))-label.w/2)
        label.y := Round(Max(halfH, Min(this.height-halfH, y+label.h/2))-label.h/2)
        return label
    }

    MakeCaption(fields, x, y) {
        fields.raster := ""
        if (Trim(fields.text) != "") {
            if (this.captionDir == "")
                this.captionDir := RmtImageTools.WorkDir()
            fields.raster := RmtImageTools.CaptionRaster(this.captionDir, fields, this.width, this.height)
            fields.w := fields.raster.w, fields.h := fields.raster.h
        } else {
            fields.w := Min(this.width, Max(32, fields.size*2)), fields.h := Min(this.height, Max(24, Ceil(fields.size*1.4)))
        }
        return this.PlaceCaption(fields, x, y)
    }

    SyncCaption() {
        if !this.captionIndex
            return
        label := this.captions[this.captionIndex], fields := this.CaptionFields()
        if (label.text == fields.text && label.size == fields.size && label.opacity == fields.opacity && label.color == fields.color)
            return
        fields.angle := label.angle
        next := this.MakeCaption(fields, label.x, label.y)
        ; 连续调整同一段文字视为一次编辑，不为滑块经过的每个数值保留位图。
        if (!this.HasOwnProp("lastCaptionEdit") || !this.pendingUndo.Length || this.lastCaptionEdit.label != label
            || A_TickCount-this.lastCaptionEdit.time > 450 || this.pendingRedo.Length)
            this.pendingUndo.Push(this.CanvasEditState())
        this.lastCaptionEdit := {label:next, time:A_TickCount}
        this.pendingRedo := []
        this.captions[this.captionIndex] := next
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    HideCaptionFrame(*) {
        if this.CanvasClosing() || this.mode != "text" || !this.captionIndex || this.captionFrameHidden
            return
        ; 保留参数面板的编辑目标，预览只显示最终文字。
        this.captionFrameHidden := true
        this.captionPointer := ""
        if this.captionEditing
            this.EndCaptionInput()
        else
            this.RenderCanvasEdits()
    }

    DeleteCaption() {
        this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
        this.captions.RemoveAt(this.captionIndex)
        this.captionIndex := 0
        this.ShowCaptionFields()
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    CaptionDeleteHandle(label, handle) {
        unit := 1/this.ViewZoom, r := 9*unit
        ; 优先放在左上角外侧，贴边时避开缩放和旋转手柄。
        for offset in [[-15,-15], [0,-21], [-21,0], [17,-17], [-17,17], [17,17], [17,label.h/unit+21], [label.w/unit+21,17]] {
            dx := offset[1]*unit, dy := offset[2]*unit
            if Min(Abs(dx),Abs(dx-label.w)) < 15*unit && Min(Abs(dy),Abs(dy-label.h)) < 15*unit
                continue
            p := this.CaptionPoint(label, label.x+dx, label.y+dy)
            if p.x<r || p.x>this.width-r || p.y<r || p.y>this.height-r
                continue
            if IsObject(handle) && (p.x-handle.x)**2+(p.y-handle.y)**2 < (19*unit)**2
                continue
            return p
        }
        p := this.CaptionPoint(label, label.x, label.y)
        return {x:Max(r,Min(this.width-r,p.x)), y:Max(r,Min(this.height-r,p.y))}
    }

    CaptionCorner(label, point) {
        if !IsObject(label.raster)
            return false
        p := this.CaptionPoint(label, point.x, point.y, true)
        sx := p.x < label.x+label.w/2 ? -1 : 1
        sy := p.y < label.y+label.h/2 ? -1 : 1
        dx := p.x-label.x-(sx>0 ? label.w : 0)
        dy := p.y-label.y-(sy>0 ? label.h : 0)
        if Max(Abs(dx),Abs(dy)) > 5/this.ViewZoom
            return false
        direction := Mod(Round(label.angle/45) + (sx == sy ? 1 : 3), 4)
        return {sx:sx, sy:sy, start:p, cursor:["SizeWE","SizeNWSE","SizeNS","SizeNESW"][direction+1]}
    }

    CaptionHit(point) {
        if !IsObject(point)
            return {index:0, cursor:"IBeam"}
        if this.captionIndex && !this.captionFrameHidden {
            selected := this.captions[this.captionIndex]
            handle := this.CaptionHandle(selected)
            remove := this.CaptionDeleteHandle(selected, handle)
            if (point.x-remove.x)**2+(point.y-remove.y)**2 <= (9/this.ViewZoom)**2
                return {index:this.captionIndex, cursor:"Hand", delete:true}
            if IsObject(handle) && (point.x-handle.x)**2+(point.y-handle.y)**2 <= (9/this.ViewZoom)**2
                return {index:this.captionIndex, cursor:"Rotate"}
            corner := this.CaptionCorner(selected, point)
            if IsObject(corner)
                return {index:this.captionIndex, cursor:corner.cursor, corner:corner}
        }
        loop this.captions.Length {
            i := this.captions.Length-A_Index+1, item := this.captions[i]
            if !IsObject(item.raster) && (i != this.captionIndex || this.captionFrameHidden)
                continue
            p := this.CaptionPoint(item, point.x, point.y, true)
            if (p.x >= item.x && p.x < item.x+item.w && p.y >= item.y && p.y < item.y+item.h)
                return {index:i, cursor:IsObject(item.raster) ? "SizeAll" : "IBeam"}
        }
        return {index:0, cursor:"IBeam"}
    }

    AnchorCaption(label, drag) {
        corner := this.CaptionPoint(label, label.x+(drag.sx<0 ? label.w : 0), label.y+(drag.sy<0 ? label.h : 0))
        return this.PlaceCaption(label, label.x+drag.anchor.x-corner.x, label.y+drag.anchor.y-corner.y)
    }

    PreviewCaptionScale(drag, point) {
        label := drag.original
        p := this.CaptionPoint(label, point.x, point.y, true)
        ; 将指针位移投影到原始对角线，旋转后仍按相同比例缩放。
        delta := (p.x-drag.start.x)*drag.sx*label.w + (p.y-drag.start.y)*drag.sy*label.h
        size := Max(1, Min(500, Round(label.size*(1+delta/(label.w**2+label.h**2)))))
        if size == drag.size
            return
        drag.size := size
        scale := size/label.size
        preview := label.Clone()
        preview.w *= scale, preview.h *= scale
        this.AnchorCaption(preview, drag)
        this.ui.Update("ImageCaption" this.captionIndex, "CaptionPose", this.CaptionPose(preview) "," scale)
        this.ui.Update("ImageFontSizeValue", "Text", size)
    }

    CommitCaptionScale(drag) {
        if drag.size == drag.original.size
            return
        ; 松开后按最终字号重新栅格化，整次拖动只记一次撤销。
        fields := drag.original.Clone()
        fields.size := drag.size
        next := this.AnchorCaption(this.MakeCaption(fields, 0, 0), drag)
        this.pendingUndo.Push(drag.before), this.pendingRedo := []
        this.captions[this.captionIndex] := next
        this.ui.Update("ImageFontSize", "Value", next.size)
        this.SyncHistoryButtons()
    }

    BeginCaption(point) {
        try {
            this.SyncCaption()
            this.captionPointer := point
            target := this.CaptionHit(point)
            this.captionFrameHidden := false
            if target.HasOwnProp("delete")
                return this.DeleteCaption()
            this.SetCanvasCursor(target.cursor)
            hit := target.index
            before := this.CanvasEditState()
            if target.cursor == "Rotate" {
                selected := this.captions[hit]
                cx := selected.x+selected.w/2, cy := selected.y+selected.h/2
                this.captionDrag := {rotating:true, moved:false, recorded:false, before:before
                    , cx:cx, cy:cy, start:this.CaptionAngle(point,cx,cy), original:selected}
                this.dragging := true
                return
            }
            if target.HasOwnProp("corner") {
                label := this.captions[hit], corner := target.corner
                anchor := this.CaptionPoint(label, label.x+(corner.sx<0 ? label.w : 0), label.y+(corner.sy<0 ? label.h : 0))
                this.captionDrag := {scaling:true, rotating:false, start:corner.start, sx:corner.sx, sy:corner.sy
                    , anchor:anchor, original:label, size:label.size, before:before}
                this.dragging := true
                return
            }
            added := !hit
            if !hit {
                fields := this.CaptionFields()
                if this.captionIndex
                    fields.text := ""
                label := this.MakeCaption(fields, point.x, point.y)
                if this.captionIndex && !IsObject(this.captions[this.captionIndex].raster)
                    this.captions.RemoveAt(this.captionIndex)
                this.captions.Push(label)
                hit := this.captions.Length
                this.pendingUndo.Push(before), this.pendingRedo := []
            }
            this.captionIndex := hit
            label := this.captions[hit]
            this.captionDrag := {dx:point.x-label.x, dy:point.y-label.y, before:before, recorded:added, rotating:false, moved:false}
            this.dragging := true
            this.ShowCaptionFields()
            this.SyncHistoryButtons()
            this.RenderCanvasEdits()
        } catch as err {
            RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
        }
    }

    MoveCaption(point) {
        drag := this.captionDrag
        if !IsObject(drag) || !IsObject(point)
            return
        label := this.captions[this.captionIndex]
        if drag.HasOwnProp("scaling")
            return this.PreviewCaptionScale(drag, point)
        if drag.rotating {
            angle := drag.original.angle + this.CaptionAngle(point,drag.cx,drag.cy) - drag.start
            next := drag.original.Clone()
            next.angle := Mod(Round(angle,1)+720,360)
            this.PlaceCaption(next, drag.original.x, drag.original.y)
        } else
            next := this.PlaceCaption(label.Clone(), point.x-drag.dx, point.y-drag.dy)
        if (label.x == next.x && label.y == next.y && label.angle == next.angle)
            return
        drag.moved := true
        if !drag.recorded {
            this.pendingUndo.Push(drag.before), this.pendingRedo := []
            drag.recorded := true
            this.SyncHistoryButtons()
        }
        this.captions[this.captionIndex] := next
        this.ui.Update("ImageCaption" this.captionIndex, "CaptionPose", this.CaptionPose(next))
    }

    RenderCaptions() {
        for i, label in this.captions {
            active := i == this.captionIndex && !this.captionFrameHidden
            if !IsObject(label.raster) && !active
                continue
            markup := '<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="ImageCaption' i
                . '" IsHitTestVisible="False">'
            dims := ' Width="{Binding Source=' label.w '}" Height="{Binding Source=' label.h '}"'
            pixels := IsObject(label.raster) && !(active && this.captionEditing)
            if pixels
                markup .= '<Image Name="CaptionPixels' i '" Stretch="Fill"' dims '/>'
            if active {
                unit := 1/this.ViewZoom
                markup .= '<Rectangle Stroke="Black" StrokeThickness="' unit '"' dims '/>'
                    . '<Rectangle Stroke="White" StrokeDashArray="4 3" StrokeThickness="' unit '"' dims '/>'
                if IsObject(label.raster) {
                    r := 4*unit
                    for x in [0, label.w]
                        for y in [0, label.h]
                            markup .= '<Rectangle Canvas.Left="' x-r '" Canvas.Top="' y-r '" Width="{Binding Source=' 2*r '}" Height="{Binding Source=' 2*r '}"'
                                . ' Fill="White" Stroke="#1684EA" StrokeThickness="' unit '"/>'
                }
                handle := this.CaptionHandle(label)
                if IsObject(handle) {
                    x := label.w/2, y := handle.localY, r := 5*unit
                    markup .= '<Line X1="' x '" Y1="' (y<=0 ? 0 : label.h) '" X2="' x '" Y2="' y '" Stroke="#1684EA" StrokeThickness="' 2*unit '"/>'
                        . '<Ellipse Canvas.Left="' x-r '" Canvas.Top="' y-r '" Width="{Binding Source=' 2*r '}" Height="{Binding Source=' 2*r '}"'
                        . ' Fill="#1684EA" Stroke="White" StrokeThickness="' unit '"/>'
                }
                remove := this.CaptionDeleteHandle(label, handle)
                localPoint := this.CaptionPoint(label, remove.x, remove.y, true)
                x := localPoint.x-label.x, y := localPoint.y-label.y, r := 9*unit
                markup .= '<Canvas Canvas.Left="' x '" Canvas.Top="' y '">'
                    . '<Canvas.RenderTransform><RotateTransform Angle="' (-label.angle) '"/></Canvas.RenderTransform>'
                    . '<Ellipse Canvas.Left="' (-r) '" Canvas.Top="' (-r) '" Width="{Binding Source=' 2*r '}" Height="{Binding Source=' 2*r '}"'
                    . ' Fill="#CB3038" Stroke="White" StrokeThickness="' unit '"/>'
                for sign in [-1,1]
                    markup .= '<Line X1="' (-3*unit) '" Y1="' sign*3*unit '" X2="' 3*unit '" Y2="' (-sign*3*unit) '"'
                        . ' Stroke="White" StrokeThickness="' 1.8*unit '" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                markup .= '</Canvas>'
            }
            this.ui.Update("ImageEditOverlay", "AddXamlItem", markup '</Canvas>')
            this.ui.Update("ImageCaption" i, "CaptionPose", this.CaptionPose(label))
            if pixels
                this.ui.Update("CaptionPixels" i, "Source", RmtPaths.ImageSource(label.raster.path))
            if active && this.captionEditing {
                this.ui.Update("ImageText", "CaptionPose", this.CaptionPose(label) "," label.size "," label.color)
                this.ui.Update("ImageText", "Visibility", "Visible")
            }
        }
    }

    SetBrush(restore, *) {
        this.restoring := restore
        this.Highlight("BrushErase", !restore)
        this.Highlight("BrushRestore", restore)
    }

    SyncWorkspace() {
        for tool in this.OperationOrder()
            this.Highlight("Tool_" tool, tool == this.mode)
        this.ui.Update("ImageOperationLabel", "Text", GetLang(ToolImageGui.Operations[this.mode]))
        this.ui.Update("BtnImageApply", "Visibility", this.source != "" && this.mode == "crop" ? "Visible" : "Collapsed")
        this.ui.Update("BtnImageSave", "IsEnabled", this.source != "" && this.mode != "sample" ? "True" : "False")
        if (this.mode == "cutout")
            this.SetBrush(this.restoring)
        if (this.mode == "crop")
            this.ui.Update("CropSize", "Text", GetLang("拖动框选要保留的区域"))
        if (this.IsPointMode()) {
            this.pointTolerance := this.mode == "multi" ? this.SearchTolerance : this.SearchSuperTolerance
            this.ui.Update("Tolerance_" this.mode, "Value", this.pointTolerance)
            this.ui.Update("Tolerance_" this.mode "Value", "Text", this.pointTolerance)
        }
    }

    SyncMatchBar(syncSlider := true) {
        active := this.IsPointMode() && this.canvasPoints.Length ? this.mode : this.SearchMode
        if (this.IsPointMode() && !this.canvasPoints.Length && active == this.mode)
            active := ""
        this.ui.Update("MatchState", "Text", GetLang("匹配方式") "  " GetLang(active == "" ? "原图" : active == "multi" ? "多点" : "超多点"))
        for mode in ["multi", "super"] {
            count := (this.mode == mode ? this.canvasPoints : mode == "multi" ? this.SearchPoints : this.SearchSuperSeeds).Length
            this.ui.Update("Count_" mode, "Text", GetLang(mode == "multi" ? "多点" : "超多点") " · " count)
            this.ui.Update("Tool_" mode, "ToolTip", GetLang(ToolImageGui.Operations[mode]) " · " count)
        }
        if (this.mode == "multi") {
            ; 滑块只控制手动数量，自动补点的完整数量在底部显示。
            count := Min(10, this.canvasPoints.Length)
            if (syncSlider)
                this.ui.Update("ImageMatchCount", "Value", count)
            this.ui.Update("ImageMatchCountValue", "Text", count)
        }
    }

    SliderChanged(name, state, *) {
        if (this.closed || !IsNumber(state.Get(name, "")))
            return
        value := Round(state[name])
        this.ui.Update(name "Value", "Text", value (name == "ImageOpacity" || name == "GradientOpacity" ? "%" : ""))
        if name == "GradientOpacity" && this.mode == "gradient" {
            style := this.gradientStyle.Clone()
            style.opacity := value
            this.UpdateGradientStyle(style)
        }
        if (name == "ImageFontSize" || name == "ImageOpacity")
            this.QueueCaption()
        if (name == "ImageBrushSize")
            this.cutoutSize := Max(1, Min(100, value))
        if (name == "Tolerance_" this.mode)
            this.pointTolerance := value
    }

    PointToleranceChanged() => this.pointTolerance != (this.mode == "super" ? this.SearchSuperTolerance : this.SearchTolerance)

    ReplaceSeed(old, replacement := "") {
        for i, seed in this.canvasSeeds {
            if (old.X == seed.X && old.Y == seed.Y) {
                if (IsObject(replacement))
                    this.canvasSeeds[i] := replacement
                else
                    this.canvasSeeds.RemoveAt(i)
                return
            }
        }
    }

    ClearPoints(*) {
        if (!this.IsPointMode())
            return
        this.EndCanvasDrag()
        this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
        this.canvasPoints := [], this.canvasSeeds := []
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    FillPoints(*) {
        if (!this.IsPointMode() || !this.canvasSeeds.Length) {
            RmtDialog.Info(GetLang("自动选点前请先选择一个点"), this.title, this.ui.wpfHwnd)
            return
        }
        try {
            this.EndCanvasDrag()
            density := Integer(this.ui.Query("Density_" this.mode ">Value"))
            points := ImageProcessGui.AutoFillPoints(this.Current(), this.canvasSeeds, density, this.pointTolerance
                , this.mode == "super" ? this.SearchIgnoreData : "")
            this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
            this.canvasPoints := points
            this.SyncHistoryButtons()
            this.RenderCanvasEdits()
        } catch as err
            RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
    }

    CropMatchData(rect) {
        for key in ["SearchPoints", "SearchSeeds", "SearchSuperSeeds"] {
            kept := []
            for point in this.%key% {
                x := point.X - rect.x, y := point.Y - rect.y
                if (x >= 0 && y >= 0 && x < rect.w && y < rect.h)
                    kept.Push({X:x, Y:y, Color:point.Color})
            }
            this.%key% := kept
        }
        if (this.SearchIgnoreData != "") {
            mask := IsObject(this.samples) ? this.samples : ImageProcessGui(false)
            mask.IgnoreOps := mask._ParseIgnoreData(this.SearchIgnoreData)
            this.SearchIgnoreData := IsObject(mask.IgnoreOps)
                ? mask._SerializeIgnoreData(mask._OffsetIgnoreOps(rect.x, rect.y)) : ""
            mask.IgnoreOps := []
        }
        if ((this.SearchMode == "multi" && !this.SearchPoints.Length) || (this.SearchMode == "super" && !this.SearchSuperSeeds.Length))
            this.SearchMode := ""
    }

    StoreTemplate() {
        path := this.Current()
        name := Trim(this.ui.Query("ImageFileName"))
        if (name != "" && name != this.originalName) {
            if (RegExMatch(name, '[\\/:*?"<>|\x00-\x1f]|[. ]$'))
                throw ValueError(GetLang("重命名失败：文件可能被占用"))
            SplitPath(path, , , &ext)
            copy := RmtPaths.Join(RmtImageTools.WorkDir(), name "." (ext == "" ? "png" : ext))
            FileCopy(path, copy)
            path := copy
        }
        return StoreSearchImage(path)
    }
