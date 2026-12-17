    ; 搜索窗口只负责接收模板路径和匹配数据。原图叠加点位，清空当前匹配组后恢复普通图片匹配。
    static ImageTools := Map("draw", 0xE70F, "background", 0xE771, "watermark", 0xE8D2, "file", 0xEB9F, "crop", 0xE7A8, "cutout", 0xE75C, "sample", 0
        , "resize", 0xE740, "rotate", 0xE7AD, "flip", 0xE8AB, "replace", 0xE790, "multi", 0, "super", 0)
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
            0xE7AD, "M4,9 A9,9 0 1 1 5,18 M4,2 V9 H11",
            0xE8AB, "M12,2 V22 M8,5 V19 H2 Z M16,5 V19 H22 Z",
            0xE790, "M2,8 H21 L16,3 M22,16 H3 L8,21",
            0xE70F, "M3,21 L4,16 L17,3 L21,7 L8,20 Z M14,6 L18,10",
            0xE771, "M3,12 L12,3 L21,12 L12,21 Z M4,12 H20 M8,2 L13,7",
            0xE8D2, "M2,4 L7,20 L12,9 L17,20 L22,4",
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

    static Palette := ["EB4034", "FF922B", "FFD43B", "31B86B", "00BCD4", "2979FF", "9747FF", "FF66A6", "161616", "FFFFFF"]

    BuildPalette(panel) {
        this.AddLiveSlider(panel, "笔刷大小", "DrawSize", 1, 100, 8, 1)
        this.Input(this.ParameterRow(panel, "颜色").Margin("0,0,12,0"), "DrawColor", ToolImageGui.Palette[1]).ToolTip("RGB / #RRGGBB")
        for color in ToolImageGui.Palette {
            btn := panel.Add("Button").Name("Swatch_" color).Width(26).MinWidth(26).Height(26).MinHeight(26)
                .Padding(0).Margin("0,2,4,0").ToolTip("#" color).Cursor("Hand")
            btn.Add("Ellipse").Width(18).Height(18).Fill("#" color).Stroke("#55000000").StrokeThickness(1)
        }
    }

    ChooseColor(color, *) {
        this.ui.Update("DrawColor", "Text", color)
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
        this.ui.OnEvent("ImageColorTolerance", "ValueChanged", ObjBindMethod(this, "SliderChanged", "ImageColorTolerance"))
        this.ui.OnEvent("ImageBrushSize", "ValueChanged", ObjBindMethod(this, "SliderChanged", "ImageBrushSize"))
        if (this.kind == "editor") {
            this.ui.OnEvent("DrawSize", "ValueChanged", ObjBindMethod(this, "SliderChanged", "DrawSize"))
            for color in ToolImageGui.Palette
                this.ui.OnEvent("Swatch_" color, "Click", ObjBindMethod(this, "ChooseColor", color))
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
        this.ui.Update(name "Value", "Text", value)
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
