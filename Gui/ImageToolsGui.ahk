#Requires AutoHotkey v2.0
#Include ImageProcessGui.ahk

; 图片工具只对工作副本处理；结果由用户另存，不覆盖导入文件。
class RmtImageTools {
    static TransparencyGrid() {
        return '<DrawingBrush x:Key="ImageTransparencyGrid" TileMode="Tile" Viewport="0,0,16,16" ViewportUnits="Absolute" Viewbox="0,0,16,16" ViewboxUnits="Absolute" Stretch="None">'
            . '<DrawingBrush.Drawing><DrawingGroup><GeometryDrawing Brush="#353535" Geometry="M0,0 H16 V16 H0 Z" />'
            . '<GeometryDrawing Brush="#505050" Geometry="M0,0 H8 V8 H0 Z M8,8 H16 V16 H8 Z" /></DrawingGroup></DrawingBrush.Drawing></DrawingBrush>'
    }

    static WorkDir() {
        static serial := 0
        serial++
        dir := RmtPaths.Cache("ImageTools\" DllCall("GetCurrentProcessId") "-" A_TickCount "-" serial)
        DirCreate(dir)
        return dir
    }

    static Color(text) {
        text := Trim(text, " #")
        if (!RegExMatch(text, "i)^[0-9a-f]{6}$"))
            throw ValueError(GetLang("颜色请输入六位十六进制 RGB 值。"))
        return Integer("0xFF" text)
    }

    static Number(text, minimum, maximum) {
        if (!IsNumber(text) || Number(text) < minimum || Number(text) > maximum)
            throw ValueError(Format(GetLang("数值范围为 {}～{}。"), minimum, maximum))
        return Round(Number(text))
    }

    static Apply(source, mode, options, output) {
        static token := Gdip_Startup()
        bitmap := Gdip_CreateBitmapFromFile(source)
        if (!bitmap)
            throw Error(GetLang("无法读取图片"))
        result := 0, graphics := 0
        try {
            width := Gdip_GetImageWidth(bitmap), height := Gdip_GetImageHeight(bitmap)
            if (width < 1 || height < 1)
                throw Error(GetLang("无法读取图片"))
            result := Gdip_CloneBitmapArea(bitmap, 0, 0, width, height)
            if (!result)
                throw Error(GetLang("图片处理失败"))
            if (mode == "rotate") {
                angle := options.HasOwnProp("angle") ? options.angle : [90, 180, 270][options.choice]
                if (!IsNumber(angle) || angle < 0 || angle > 360)
                    throw ValueError(Format(GetLang("数值范围为 {}～{}。"), 0, 360))
                angle := Mod(Number(angle), 360)
                if (Mod(angle, 90) == 0) {
                    if (Gdip_ImageRotateFlip(result, Round(angle / 90)) != 0)
                        throw Error(GetLang("图片处理失败"))
                } else {
                    radians := angle * 3.141592653589793 / 180
                    targetWidth := Ceil(Abs(width * Cos(radians)) + Abs(height * Sin(radians)))
                    targetHeight := Ceil(Abs(width * Sin(radians)) + Abs(height * Cos(radians)))
                    if (targetWidth * targetHeight > 100000000)
                        throw ValueError(GetLang("输出图片最多一亿像素。"))
                    canvas := Gdip_CreateBitmap(targetWidth, targetHeight)
                    graphics := Gdip_GraphicsFromImage(canvas)
                    if (!canvas || !graphics) {
                        if (canvas)
                            Gdip_DisposeImage(canvas)
                        throw Error(GetLang("图片处理失败"))
                    }
                    Gdip_SetInterpolationMode(graphics, 7)
                    Gdip_TranslateWorldTransform(graphics, targetWidth / 2, targetHeight / 2)
                    Gdip_RotateWorldTransform(graphics, angle)
                    status := Gdip_DrawImage(graphics, result, -width / 2, -height / 2, width, height)
                    Gdip_DeleteGraphics(graphics), graphics := 0
                    if (status != 0) {
                        Gdip_DisposeImage(canvas)
                        throw Error(GetLang("图片处理失败"))
                    }
                    Gdip_DisposeImage(result), result := canvas
                }
                width := Gdip_GetImageWidth(result), height := Gdip_GetImageHeight(result)
            }
            if (mode == "flip") {
                if (Gdip_ImageRotateFlip(result, [0, 4, 6][options.choice]) != 0)
                    throw Error(GetLang("图片处理失败"))
            }
            if (mode == "resize") {
                width := this.Number(options.width, 1, 32767), height := this.Number(options.height, 1, 32767)
                if (width * height > 100000000)
                    throw ValueError(GetLang("输出图片最多一亿像素。"))
                canvas := Gdip_CreateBitmap(width, height)
                graphics := Gdip_GraphicsFromImage(canvas)
                if (!canvas || !graphics) {
                    if (canvas)
                        Gdip_DisposeImage(canvas)
                    throw Error(GetLang("图片处理失败"))
                }
                Gdip_SetInterpolationMode(graphics, 7)
                status := Gdip_DrawImage(graphics, result, 0, 0, width, height)
                Gdip_DeleteGraphics(graphics), graphics := 0
                if (status != 0) {
                    Gdip_DisposeImage(canvas)
                    throw Error(GetLang("图片处理失败"))
                }
                Gdip_DisposeImage(result), result := canvas
            }
            if (mode == "draw")
                this.Paint(result, options.strokes)
            if (mode == "replace") {
                canvas := this.ReplaceColor(result, width, height, this.Color(options.from), this.Color(options.color), options.HasOwnProp("tolerance") ? this.Number(options.tolerance, 0, 255) : 0)
                Gdip_DisposeImage(result), result := canvas
            }
            if (mode == "background" || options.format == "jpg") {
                color := mode == "background" ? this.Color(options.color) : 0xFFFFFFFF
                canvas := Gdip_CreateBitmap(width, height)
                if (!canvas)
                    throw Error(GetLang("图片处理失败"))
                graphics := Gdip_GraphicsFromImage(canvas)
                if (!graphics) {
                    Gdip_DisposeImage(canvas)
                    throw Error(GetLang("图片处理失败"))
                }
                Gdip_GraphicsClear(graphics, color)
                status := Gdip_DrawImage(graphics, result, 0, 0, width, height)
                Gdip_DeleteGraphics(graphics), graphics := 0
                if (status != 0) {
                    Gdip_DisposeImage(canvas)
                    throw Error(GetLang("图片处理失败"))
                }
                Gdip_DisposeImage(result), result := canvas
            }
            if (mode == "watermark") {
                if (Trim(options.text) == "")
                    throw ValueError(GetLang("水印内容不能为空"))
                size := this.Number(options.size, 1, 500)
                alpha := Round(this.Number(options.opacity, 0, 100) * 255 / 100)
                color := (this.Color(options.color) & 0xFFFFFF) | (alpha << 24)
                graphics := Gdip_GraphicsFromImage(result)
                margin := Min(16, Floor(Min(width, height) / 10))
                align := ["Right Bottom", "Left Top", "Right Top", "Left Bottom", "Center vCenter"][options.position]
                settings := "x" margin " y" margin " w" Max(1, width - margin * 2) " h" Max(1, height - margin * 2)
                    . " s" size " c" Format("{:08X}", color) " " align
                drawn := Gdip_TextToGraphics(graphics, options.text, settings, MainSoftData.FontType, width, height)
                Gdip_DeleteGraphics(graphics), graphics := 0
                if (IsNumber(drawn) && drawn < 0)
                    throw Error(GetLang("图片处理失败"))
            }
            quality := this.Number(options.quality, 1, 100)
            if (Gdip_SaveBitmapToFile(result, output, quality) != 0)
                throw Error(GetLang("图片保存失败"))
            return {path:output, width:width, height:height}
        } finally {
            if (graphics)
                Gdip_DeleteGraphics(graphics)
            if (result)
                Gdip_DisposeImage(result)
            Gdip_DisposeImage(bitmap)
        }
    }

    static Paint(bitmap, strokes) {
        g := Gdip_GraphicsFromImage(bitmap)
        if (!g)
            throw Error(GetLang("图片处理失败"))
        try {
            for stroke in strokes {
                Gdip_SetSmoothingMode(g, stroke.size == 1 ? 0 : 4)
                brush := Gdip_BrushCreateSolid(this.Color(stroke.color))
                if (!brush)
                    throw Error(GetLang("图片处理失败"))
                try {
                    offset := (stroke.size - 1) / 2
                    for point in stroke.points {
                        if (ImageProcessGui._StampBrush(g, brush, point.x - offset, point.y - offset, stroke.size, stroke.size))
                            throw Error(GetLang("图片处理失败"))
                    }
                } finally Gdip_DeleteBrush(brush)
            }
        } finally Gdip_DeleteGraphics(g)
    }

    static ReplaceColor(bitmap, width, height, from, to, tolerance := 0) {
        if (tolerance > 0) {
            output := Gdip_CloneBitmapArea(bitmap, 0, 0, width, height)
            if (!output)
                throw Error(GetLang("图片处理失败"))
            if (Gdip_LockBits(output, 0, 0, width, height, &stride, &scan, &bits) != 0) {
                Gdip_DisposeImage(output)
                throw Error(GetLang("图片处理失败"))
            }
            try {
                r := (from >> 16) & 255, g := (from >> 8) & 255, b := from & 255
                loop height {
                    row := scan + (A_Index - 1) * stride
                    loop width {
                        address := row + (A_Index - 1) * 4, pixel := NumGet(address, "UInt")
                        if (Abs(((pixel >> 16) & 255)-r) <= tolerance && Abs(((pixel >> 8) & 255)-g) <= tolerance && Abs((pixel & 255)-b) <= tolerance)
                            NumPut("UInt", (pixel & 0xFF000000) | (to & 0xFFFFFF), address)
                    }
                }
            } finally Gdip_UnlockBits(output, &bits)
            return output
        }
        attributes := 0, graphics := 0, canvas := 0
        try {
            table := Buffer(256 * 8)
            loop 256 {
                alpha := (A_Index - 1) << 24
                NumPut("UInt", alpha | (from & 0xFFFFFF), "UInt", alpha | (to & 0xFFFFFF), table, (A_Index - 1) * 8)
            }
            DllCall("gdiplus\GdipCreateImageAttributes", "Ptr*", &attributes)
            status := DllCall("gdiplus\GdipSetImageAttributesRemapTable", "Ptr", attributes, "Int", 1, "Int", 1, "UInt", 256, "Ptr", table)
            canvas := Gdip_CreateBitmap(width, height)
            graphics := Gdip_GraphicsFromImage(canvas)
            if (status != 0 || !canvas || !graphics)
                throw Error(GetLang("图片处理失败"))
            Gdip_SetCompositingMode(graphics, 1)
            status := DllCall("gdiplus\GdipDrawImageRectRect", "Ptr", graphics, "Ptr", bitmap
                , "Float", 0, "Float", 0, "Float", width, "Float", height
                , "Float", 0, "Float", 0, "Float", width, "Float", height, "Int", 2
                , "Ptr", attributes, "Ptr", 0, "Ptr", 0)
            if (status != 0)
                throw Error(GetLang("图片处理失败"))
            output := canvas, canvas := 0
            return output
        } finally {
            if (graphics)
                Gdip_DeleteGraphics(graphics)
            if (attributes)
                Gdip_DisposeImageAttributes(attributes)
            if (canvas)
                Gdip_DisposeImage(canvas)
        }
    }
}

class ToolImageGui {
    static instances := Map()
    static Operations := Map("draw", "编辑", "file", "原图", "sample", "对比抠图", "crop", "裁剪", "cutout", "抠图", "resize", "缩放", "rotate", "旋转", "flip", "翻转", "replace", "颜色替换", "background", "背景替换", "watermark", "水印", "multi", "多点找图", "super", "超多点")
    static Order := ["file", "draw", "crop", "cutout", "sample", "resize", "rotate", "flip", "replace", "background", "watermark"]
    static TemplateTools := ["file", "crop", "cutout", "sample", "resize", "replace"]
    static Formats := Map("PNG", "png", "JPEG", "jpg", "BMP", "bmp", "TIFF", "tif")
    ui := ""
    closed := true
    busy := false
    source := ""
    result := ""
    history := []
    ViewHistory := [{x:0,y:0}]
    ViewFuture := []
    future := []
    SearchFuture := []
    mode := "crop"
    _ownerDisabled := false
    _liveTimer := ""
    _liveGuard := false
    PreviewPath := ""
    colorPickers := Map()
    multiDrag := 0
    pickerDrag := ""
    selection := ""
    strokes := []
    activeCutout := ""
    cutoutSize := 8
    maskPaths := []
    maskIndex := 0
    canvasPoints := []
    canvasSeeds := []
    pendingUndo := []
    pendingRedo := []
    dragging := false
    dragStart := ""
    CanvasWidth := 480
    CanvasHeight := 480
    _canvasSizeQueued := false
    ViewZoom := 1
    cropDrag := ""
    appliedSignature := ""
    _canvasCursor := ""
    OwnerHwnd := 0
    SearchAction := ""
    SearchPoints := []
    SearchSeeds := []
    SearchTolerance := 8
    SearchMode := ""
    SearchSuperSeeds := []
    SearchSuperTolerance := 8
    SearchIgnoreData := ""
    SearchHistory := []
    AllowMultiPoint := true

    static ShowSearch(owner, path, points, seeds, tolerance, matchMode, action, allowMultiPoint := true, target := "") {
        inst := ToolImageGui()
        inst.kind := "search", inst.mode := "file", inst.title := GetLang("图片编辑")
        inst.OwnerHwnd := owner, inst.SearchAction := action, inst.AllowMultiPoint := allowMultiPoint
        inst.Show()
        if (!IsObject(inst.ui))
            return inst
        if (path != "")
            inst.LoadSource(path)
        inst.SearchPoints := points.Clone(), inst.SearchSeeds := seeds.Clone()
        inst.SearchTolerance := tolerance
        if (IsObject(target)) {
            inst.SearchSuperSeeds := SearchSuperMultiPointSeedData(target).Clone()
            inst.SearchSuperTolerance := target.HasOwnProp("SuperMultiPointTolerance") ? target.SuperMultiPointTolerance : 8
            inst.SearchIgnoreData := SearchSuperMultiPointIgnoreData(target)
        }
        inst.SearchMode := (matchMode == "multi" && allowMultiPoint && points.Length) ? "multi"
            : (matchMode == "super" && allowMultiPoint && inst.SearchSuperSeeds.Length) ? "super" : ""
        inst.SavePointState()
        inst.ClearCanvasEdits()
        inst.RenderCanvasEdits()
        return inst
    }

    IsEditor() => this.kind != "compress"
    HasMatching() => this.kind == "search" && this.AllowMultiPoint
    BrushMode() => this.mode == "cutout" || this.mode == "draw"
    ToolOrder() => this.kind == "search" ? ToolImageGui.TemplateTools : ToolImageGui.Order
    OperationOrder() {
        modes := this.ToolOrder().Clone()
        if (this.HasMatching())
            modes.InsertAt(4, "multi", "super")
        return modes
    }

    SavePointState() {
        if (this.kind != "search" || !this.history.Length)
            return
        this.SearchHistory.Length := this.history.Length
        this.SearchHistory[this.history.Length] := {points:this.SearchPoints.Clone(), seeds:this.SearchSeeds.Clone()
                , tolerance:this.SearchTolerance, mode:this.SearchMode, superSeeds:this.SearchSuperSeeds.Clone()
                , superTolerance:this.SearchSuperTolerance, ignoreData:this.SearchIgnoreData}
    }

    RestorePointState() {
        state := this.SearchHistory[this.history.Length]
        this.SearchPoints := state.points.Clone(), this.SearchSeeds := state.seeds.Clone()
        this.SearchTolerance := state.tolerance, this.SearchMode := state.mode
        this.SearchSuperSeeds := state.superSeeds.Clone(), this.SearchSuperTolerance := state.superTolerance
        this.SearchIgnoreData := state.ignoreData
        ; 撤销启用匹配时退出相应点位工具，防止确定时再次激活。
        if (this.IsPointMode() && this.mode != this.SearchMode) {
            this.ui.Update("ImagePanel_" this.mode, "Visibility", "Collapsed")
            this.mode := "file"
            this.ui.Update("ImagePanel_file", "Visibility", "Visible")
            this.RefreshOperationHelp()
        }
    }

    ClearPointState() {
        this.SearchPoints := [], this.SearchSeeds := [], this.SearchMode := ""
        this.SearchSuperSeeds := [], this.SearchSuperTolerance := 8, this.SearchIgnoreData := ""
    }

    static ShowGui(kind := "editor") {
        old := this.instances.Get(kind, "")
        if (IsObject(old) && !old.closed && IsObject(old.ui)) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        inst := ToolImageGui()
        inst.kind := kind, inst.mode := kind == "compress" ? "compress" : "file"
        inst.title := GetLang(kind == "compress" ? "压缩" : "图片编辑")
        this.instances[kind] := inst
        inst.Show()
    }

    static WindowSize(display) {
        maxWidth := Max(1, Floor(display.WorkWidth - 16))
        maxHeight := Max(1, Floor(display.WorkHeight - 16))
        return {Width:Min(960, maxWidth), Height:Min(800, maxHeight)
            , MaxWidth:maxWidth, MaxHeight:maxHeight}
    }

    Show() {
        this.closed := false
        refHwnd := this.OwnerHwnd ? this.OwnerHwnd : DllCall("GetForegroundWindow", "Ptr")
        size := ToolImageGui.WindowSize(XAMLHost.EditorDisplay(refHwnd))
        this.ui := XamlWin.Create(this.title, this.BuildContent(), size.Width, size.Height)
        ; 使用现有显示器/DPI回退路径，Win7 不依赖新版 DPI API。
        limits := ' MaxWidth="' size.MaxWidth '" MaxHeight="' size.MaxHeight
            . '" MinWidth="' Min(640, size.MaxWidth) '" MinHeight="' Min(420, size.MaxHeight) '"'
        this.ui.xaml := RegExReplace(this.ui.xaml, "i)<Window\b", "<Window" limits, , 1)
        if (position := XamlWin.PosAttr(size.Width, size.Height, refHwnd)) {
            this.ui.xaml := StrReplace(this.ui.xaml, 'WindowStartupLocation="CenterScreen"'
                , 'WindowStartupLocation="Manual"' position)
        }
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "Deactivated", ObjBindMethod(this, "OnCanvasDeactivated"))
        this.ui.OnEvent("ImageViewport", "SizeChanged", ObjBindMethod(this, "UpdateCanvasSize"))
        this.ui.OnEvent("ImageViewport", "ImageViewChanged", ObjBindMethod(this, "OnImageViewChanged"))
        this.ui.Update("ImageViewport", "EnableImageViewport", "ImageWorkCanvas,ImageResult,ImageViewScale")
        for spec in [["BtnImageOpen", "SelectImage"], ["BtnImageApply", "Apply"], ["BtnImageSave", "Confirm"], ["ImageFormat", "OnFormatChanged"]]
            if (spec[1] != "ImageFormat" || this.kind != "search")
                this.ui.OnEvent(spec[1], spec[1] == "ImageFormat" ? "SelectionChanged" : "Click", ObjBindMethod(this, spec[2]))
        if (this.IsEditor()) {
            this.BindWorkspace()
            this.ui.OnEvent("BtnImageUndo", "Click", ObjBindMethod(this, "Undo"))
            this.ui.OnEvent("BtnImageRedo", "Click", ObjBindMethod(this, "Redo"))
            for spec in [["PreviewMouseLeftButtonDown", "OnCanvasDown"], ["PreviewMouseMove", "OnCanvasMove"], ["PreviewMouseLeftButtonUp", "OnCanvasUp"]]
                this.ui.OnEvent("ImageWorkCanvas", spec[1], ObjBindMethod(this, spec[2]))
            this.ui.OnEvent("ImageWidth", "LostFocus", ObjBindMethod(this, "OnResizeWidth"))
            this.ui.OnEvent("ImageHeight", "LostFocus", ObjBindMethod(this, "OnResizeHeight"))
            if (this.kind == "editor") {
                this.ui.OnEvent("ImageFlip", "SelectionChanged", ObjBindMethod(this, "QueueLivePreview"))
                this.ui.OnEvent("ImageAngle", "ValueChanged", ObjBindMethod(this, "OnAngleChanged"))
                this.ui.OnEvent("ImageAngleValue", "TextChanged", ObjBindMethod(this, "OnAngleTextChanged"))
            }
            if (this.HasMatching()) {
                this.ui.OnEvent("ImageMatchCount", "ValueChanged", ObjBindMethod(this, "OnMatchCountChanged", "ImageMatchCount"))
                this.ui.OnEvent("BtnAutoMatchLean", "Click", ObjBindMethod(this, "OnAutoMatchPoints", 0))
                this.ui.OnEvent("BtnAutoMatchBalanced", "Click", ObjBindMethod(this, "OnAutoMatchPoints", 1))
                this.ui.OnEvent("BtnAutoMatchStrict", "Click", ObjBindMethod(this, "OnAutoMatchPoints", 2))
            }
            this.ui.OnEvent("ImageScale", "ValueChanged", ObjBindMethod(this, "OnScaleChanged"))
            for name in ["ImageWidth", "ImageHeight"]
                this.ui.OnEvent(name, "TextChanged", ObjBindMethod(this, "QueueLivePreview"))
            for name in ["ImageFromColor", "ImageToColor"]
                this.ui.OnEvent("BtnPick" name, "Click", ObjBindMethod(this, "ToggleColorPicker", name))
        }
        if (this.OwnerHwnd && MainSoftData.IsModalSubGui) {
            try {
                SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
                this._ownerDisabled := true
            }
        }
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.OnWindowClosing()
        else
            this.UpdateCanvasSize()
        if (!this.closed && this.IsEditor())
            this.SyncWorkspace()
    }

    #Include ImageEditor\ImageWorkspace.ahk

    BuildContent() {
        body := XAML_Generator("Grid").Margin("14,10,14,0").Rows("Auto", "Auto", "*", "Auto")
        body.InjectResources('<sys:Double x:Key="ImageToolButtonWidth">100</sys:Double><sys:Double x:Key="ImageToolFieldWidth">200</sys:Double><sys:Double x:Key="ImageToolParameterWidth">140</sys:Double><GridLength x:Key="ImageToolParameterColumn">140</GridLength>'
            . RmtImageTools.TransparencyGrid())
        if (this.IsEditor())
            this.BuildWorkspace(body)
        else
            this.BuildToolbar(body)
        options := body.Add("Border").Grid_Row(1).Margin("0,0,0,10")
        if (this.IsEditor())
            options.Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}")
                .BorderThickness(1).CornerRadius(6).Padding("10,7")
        fieldsScroll := options.Add("ScrollViewer").Name("ImageFieldsScroll").Padding("0")
            .VerticalContentAlignment("Center").HorizontalContentAlignment("Left")
            .VerticalScrollBarVisibility("Disabled").HorizontalScrollBarVisibility("Auto")
        if (!this.IsEditor())
            fieldsScroll.Height(64)
        if (this.kind == "search")
            fieldsScroll.HorizontalScrollBarVisibility("Disabled").HorizontalContentAlignment("Stretch")
        fields := fieldsScroll.Add("StackPanel").Orientation("Vertical").MinHeight(32).VerticalAlignment("Center")
        if (this.IsEditor())
            this.BuildWorkspaceOptions(fields)
        if (this.kind == "compress")
            this.BuildExport(fields)
        if (this.IsEditor()) {
            for mode in this.OperationOrder() {
                if (mode == "file" || mode == "sample")
                    continue
                panel := fields.Add(mode == "multi" ? "StackPanel" : "WrapPanel")
                    .VerticalAlignment("Center").Name("ImagePanel_" mode).Visibility(mode == this.mode ? "Visible" : "Collapsed")
                switch mode {
                    case "multi":
                        this.BuildPointOptions(panel.Add("WrapPanel"), mode)
                        profiles := panel.Add("WrapPanel").Orientation("Horizontal").Margin("0,6,0,0")
                        this.IconButton(profiles, "BtnAutoMatchLean", 0xE721, "精简匹配").Margin("0,2,4,0")
                        this.IconButton(profiles, "BtnAutoMatchBalanced", 0xE721, "均衡匹配").Margin("0,2,4,0")
                        this.IconButton(profiles, "BtnAutoMatchStrict", 0xE721, "严格匹配").Margin("0,2,4,0")
                        this.BuildPointActions(profiles, mode)
                        panel.ToolTip(GetLang("拖动点位选择颜色与相对位置；相似度沿用搜索指令。")
                            . "`n" GetLang("所有点位共同匹配，改变图片后需重新选点。"))
                    case "super":
                        this.BuildPointOptions(panel, mode)
                        panel.ToolTip(GetLang("拖动点位选择颜色与相对位置；相似度沿用搜索指令。")
                            . "`n" GetLang("所有点位共同匹配，改变图片后需重新选点。"))
                    case "crop":
                        panel.Add("TextBlock").Name("CropSize").Text(GetLang("拖动框选要保留的区域")).Margin("0,6")
                        panel.ToolTip(GetLang("框选要保留的区域；拖动边框调整大小，拖动框内移动选区。"))
                    case "draw":
                        this.BuildPalette(panel)
                    case "cutout":
                        this.ToolButton(panel, "BrushErase", 0xE75C, "擦")
                        this.ToolButton(panel, "BrushRestore", 0, "还原擦")
                        this.AddLiveSlider(panel, "笔刷大小", "ImageBrushSize", 1, ImageProcessGui.MaxBrushSize, 8, 1)
                        panel.ToolTip(GetLang("按住拖动预览轨迹，松开擦除或还原轨迹内的像素。"))
                    case "resize":
                        scaleGroup := panel.Add("StackPanel")
                        this.AddLiveSlider(scaleGroup, "缩放值", "ImageScale", 0.1, 4, 1, 0.01)
                        scaleGroup.Add("CheckBox").Name("ImageKeepRatio").Content(GetLang("保持比例")).IsChecked("True")
                            .Margin("0,4,0,0").HorizontalAlignment("Left")
                        dimensions := panel.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Top")
                        this.Input(this.ParameterRow(dimensions, "宽度").Margin("0,0,12,0"), "ImageWidth", "")
                        this.Input(this.ParameterRow(dimensions, "高度").Margin("0"), "ImageHeight", "")
                    case "rotate": this.AddLiveSlider(panel, "角度", "ImageAngle", 0, 360, 0, 1)
                    case "flip": this.AddChoice(panel, "翻转方向", "ImageFlip", ["不翻转", "水平翻转", "垂直翻转"])
                    case "replace":
                        this.AddLiveSlider(panel, "色差", "ImageColorTolerance", 1, 100, 1, 1)
                        for spec in [["原色", "ImageFromColor", "FFFFFF"], ["新颜色", "ImageToColor", "FF0000"]] {
                            row := this.ParameterRow(panel, spec[1]).Margin("0,0,12,0")
                            this.Input(row, spec[2], spec[3]).ToolTip("RGB / #RRGGBB")
                            row._Children[1].Add("ColumnDefinition").Width(36)
                            this.IconButton(row, "BtnPick" spec[2], 0xE70F, "").Grid_Column(2)
                                .Width(28).MinWidth(28).MaxWidth(28).Height(28).Margin("4,0,0,0").ToolTip(GetLang("取色"))
                        }
                        panel.ToolTip(GetLang("按色差范围替换颜色，保留透明度。"))
                    case "background":
                        this.Input(this.ParameterRow(panel, "背景色").Margin("0"), "ImageBackground", "FFFFFF").ToolTip("RGB / #RRGGBB")
                        panel.ToolTip(GetLang("先涂抹抠图，再替换透明区域的背景。"))

                    case "watermark":
                        for spec in [["内容", "ImageWatermark", ""], ["字体大小", "ImageFontSize", "24"], ["可见度", "ImageOpacity", "65"], ["颜色", "ImageWatermarkColor", "FFFFFF"]]
                            this.Input(this.ParameterRow(panel, spec[1]).Margin("0,0,12,0"), spec[2], spec[3])
                        this.AddChoice(panel, "位置", "ImagePosition", ["右下角", "左上角", "右上角", "左下角", "居中"])
                }
            }
        }
        ; 画布填满剩余宽高，图片仍按原始比例居中；鼠标直接使用视口 DIP。
        frame := body.Add("Border").Grid_Row(2).Name("ImageCanvasFrame").Margin("0,4,0,6")
            .Background("{StaticResource ImageTransparencyGrid}").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        if (this.IsEditor())
            frame.Margin("46,0,0,6")
        viewport := frame.Add("ScrollViewer").Name("ImageViewport").HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Auto")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center").CanContentScroll("False").Focusable("True").Background("Transparent")
        work := viewport.Add("Grid").Name("ImageWorkCanvas").Background("Transparent").ClipToBounds("True").Focusable("True")
            .UseLayoutRounding("False").SnapsToDevicePixels("False")
            .Width("{Binding Source.PixelWidth, ElementName=ImageResult, FallbackValue=1, TargetNullValue=1}")
            .Height("{Binding Source.PixelHeight, ElementName=ImageResult, FallbackValue=1, TargetNullValue=1}")
        work.Add("Grid.LayoutTransform").Add("ScaleTransform").SetProp("x:Name", "ImageViewScale").ScaleX(1).ScaleY(1)
        if (this.IsEditor())
            work.Add("Image").Name("CutoutMask").Visibility("Collapsed")
        picture := work.Add("Image").Name("ImageResult").Stretch("Fill").IsHitTestVisible("False")
        if (this.IsEditor()) {
            ; 空蒙版全不透明，擦除只影响显示透明度，不修改原图。
            work.InjectResources('<DrawingImage x:Key="OpaqueImage"><DrawingImage.Drawing>'
                . '<GeometryDrawing Brush="White" Geometry="M0,0 H1 V1 H0 Z"/></DrawingImage.Drawing></DrawingImage>')
            picture.Add("Image.OpacityMask").Add("ImageBrush").Stretch("Fill")
                .SetMarkup("ImageSource", "{Binding Source, ElementName=CutoutMask, TargetNullValue={StaticResource OpaqueImage}}")
        }
        work.Add("Canvas").Name("ImageEditOverlay").IsHitTestVisible("False")
        if (this.IsEditor())
            work.Add("Canvas").IsHitTestVisible("False").Add("Path").Name("CutoutTrail")
                .StrokeStartLineCap("Round").StrokeEndLineCap("Round").StrokeLineJoin("Round")
                .Stretch("None").Visibility("Collapsed")
        if (this.IsEditor())
            this.ToolButton(body, "BtnImageApply", 0xE73E, "应用").Grid_Row(2).HorizontalAlignment("Right")
                .VerticalAlignment("Top").Margin("0,10,10,0").Visibility("Collapsed")
                .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderBrush("{DynamicResource ActionStroke}")
        footer := body.Add("Grid").Grid_Row(3).Rows("Auto", "Auto", "Auto").Margin("0,2,0,12")
        if (this.IsEditor())
            this.BuildImageInfo(footer)
        else {
            info := footer.Add("Grid").Grid_Row(1).MinHeight(22).Cols("*", "Auto").Margin("0,0,0,6")
            info.Add("TextBlock").Name("ImageHelp").Text(this.OperationHelp())
                .VerticalAlignment("Center").TextTrimming("CharacterEllipsis").Margin("0,0,8,0").Foreground("{DynamicResource TextSub}")
            info.Add("TextBlock").Grid_Column(1).Name("ImageStatus").MaxWidth(360).FontSize(12).VerticalAlignment("Center")
                .TextTrimming("CharacterEllipsis").Foreground("{DynamicResource TextSub}")
        }
        buttons := footer.Add("Grid").Grid_Row(2).Cols("*", "Auto", "*")
        if (this.HasMatching())
            this.BuildMatchBar(buttons)
        if (this.kind == "editor")
            this.BuildExport(buttons.Add("ScrollViewer").Grid_ColumnSpan(3).Margin("0,0,112,0")
                .HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Disabled"))
        label := this.kind == "editor" ? "导出" : "确定"
        this.IconButton(buttons, "BtnImageSave", 0, label, label, true)
            .Grid_Column(this.IsEditor() ? 2 : 1).HorizontalAlignment(this.IsEditor() ? "Right" : "Center").IsEnabled("False")
        if (!this.IsEditor())
            footer.Add("TextBlock").Name("ImagePath").FontSize(11).Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        return body
    }

    BuildExport(parent) {
        exportFields := parent.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Top")
        format := this.ParameterRow(exportFields, "导出格式").Margin("0,0,12,0").Add("ComboBox").Grid_Column(1).Name("ImageFormat").MinHeight(28)
            .Width("{DynamicResource ImageToolParameterWidth}").HorizontalAlignment("Left").Margin("0")
        for name in ["PNG", "JPEG", "BMP", "TIFF"]
            format.Add("ComboBoxItem").Content(name).IsSelected((this.kind == "compress" ? name == "JPEG" : name == "PNG") ? "True" : "False")
        format.IsEnabled(this.kind == "compress" ? "False" : "True")
        quality := this.ParameterRow(exportFields, "质量", "ImageQualityRow").Margin("0,0,12,0").Visibility(this.kind == "compress" ? "Visible" : "Collapsed")
        this.Input(quality, "ImageQuality", "80").ToolTip("1–100")
    }

    BuildToolbar(body) {
        header := body.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Right").Margin("0,0,0,4")
        this.IconButton(header, "BtnImageApply", 0xE73E, "应用").Margin("0,0,8,0").IsEnabled("False")
        this.IconButton(header, "BtnImageOpen", 0xE8B9, "选择图片")
    }

    IconButton(parent, name, glyph, label, tip := "", primary := false) {
        button := parent.Add("Button").Name(name).Width("{DynamicResource ImageToolButtonWidth}").MinWidth("{DynamicResource ImageToolButtonWidth}").MaxWidth("{DynamicResource ImageToolButtonWidth}").Height(32).MinHeight(32)
            .Padding("4,0").Cursor("Hand").ToolTip(GetLang(tip == "" ? label : tip))
            .Background(primary ? "{DynamicResource ActionBg}" : "{DynamicResource BgColor}")
            .Foreground(primary ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}")
        button.InjectResources(primary ? FrontInfoGui._OkBtnHoverStyle() : XamlFluentButtonStyle())
        content := button.Add("Viewbox").Stretch("Uniform").StretchDirection("DownOnly").Add("StackPanel").Orientation("Horizontal")
        if (glyph && !this.HasImageIconFont()) {
            if (label == "")
                this.ImageVectorIcon(content, glyph)
        } else if (glyph)
            content.Add("TextBlock").Text(Chr(glyph)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(18).VerticalAlignment("Center").Margin("0,0,4,0")
        content.Add("TextBlock").Text(GetLang(label)).FontFamily(MainSoftData.FontType).FontSize(13).VerticalAlignment("Center")
        return button
    }

    ParameterRow(parent, label, name := "") {
        row := CmdEditorForm.Row(parent, label, name).VerticalAlignment("Center").MinHeight(32)
        row._Children[1]._Children[2].Width((label == "角度" || label == "图片名") ? 200 : "{StaticResource ImageToolParameterColumn}")
        return row
    }

    Input(row, name, value) {
        return CmdEditorForm.TextBox(row, name).Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .Width(name == "ImageFileName" ? 200 : "{DynamicResource ImageToolParameterWidth}").HorizontalAlignment("Left").Margin("0").Text(value)
    }

    AddChoice(parent, label, name, values) {
        choice := this.ParameterRow(parent, label).Margin("0").Add("ComboBox").Grid_Column(1).Name(name).SelectedIndex(0).MinHeight(28)
            .Width("{DynamicResource ImageToolParameterWidth}").HorizontalAlignment("Left").Margin("0")
        for value in values
            choice.Add("ComboBoxItem").Content(GetLang(value))
    }

    AddLiveSlider(parent, label, name, minimum, maximum, value, step, valueName := "") {
        row := this.ParameterRow(parent, label).Margin("0,0,12,0")
        field := row.Add("Grid").Grid_Column(1).MinHeight(28).Cols("*", name == "ImageAngle" ? 72 : 52).Width(name == "ImageAngle" ? 200 : "{DynamicResource ImageToolParameterWidth}")
        field.Add("Slider").Name(name).Minimum(minimum).Maximum(maximum).Value(value)
            .TickFrequency(step).IsSnapToTickEnabled("True").IsMoveToPointEnabled("True").VerticalAlignment("Center").Margin("0")
        if (name == "ImageAngle")
            field.Add("TextBox").Grid_Column(1).Name(name "Value").Text(value).VerticalAlignment("Center")
                .Style("{StaticResource RmtSingleLineTextBox}").ToolTip(GetLang("角度"))
        else
            field.Add("TextBlock").Grid_Column(1).Name(valueName != "" ? valueName : name "Value").Text(value).VerticalAlignment("Center").TextAlignment("Left").HorizontalAlignment("Left").Margin("2,0,0,0")
    }

    ResetLiveParameters() {
        if (!this.IsEditor())
            return
        this._liveGuard := true
        try {
            if (this.kind == "editor") {
                this.ui.Update("ImageAngle", "Value", 0)
                this.ui.Update("ImageAngleValue", "Text", "0")
                this.ui.Update("ImageFlip", "SelectedIndex", 0)
            }
            this.ui.Update("ImageScale", "Value", 1)
            this.ui.Update("ImageScaleValue", "Text", "1×")
        } finally this._liveGuard := false
    }

    OnAngleChanged(state, *) {
        if (this.closed || this.mode != "rotate" || this._liveGuard || !IsObject(this.ui))
            return
        if (!IsNumber(state.Get("ImageAngle", "")))
            return
        angle := Number(state["ImageAngle"]), text := state.Get("ImageAngleValue", "")
        if (!IsNumber(text) || Mod(Mod(Number(text), 360) + 360, 360) != angle)
            this.ui.Update("ImageAngleValue", "Text", Round(angle, 2))
        this.QueueLivePreview()
    }

    OnAngleTextChanged(state, *) {
        if (this.closed || this.mode != "rotate" || this._liveGuard || !IsObject(this.ui))
            return
        text := state.Get("ImageAngleValue", "")
        if (!IsNumber(text))
            return
        angle := Mod(Mod(Number(text), 360) + 360, 360)
        if (!IsNumber(state.Get("ImageAngle", "")) || Abs(Number(state["ImageAngle"]) - angle) > 0.000001) {
            this._liveGuard := true
            try this.ui.Update("ImageAngle", "Value", angle)
            finally this._liveGuard := false
        }
        this.QueueLivePreview()
    }

    IsPointMode() => this.mode == "multi" || this.mode == "super"
    ActivePoints() => this.mode == "super" ? this.SearchSuperSeeds : this.SearchPoints

    OnMatchCountChanged(name, state, *) {
        if (this.closed || this._liveGuard || this.mode != "multi" || name != "ImageMatchCount" || !this.HasProp("width"))
            return
        if (!IsNumber(state.Get(name, "")))
            return
        count := RmtImageTools.Number(state[name], 0, 10)
        if (count == Min(10, this.canvasPoints.Length))
            return
        ; 程序更新范围和数值时可能连续排队两个回调，过期读数不参与编辑。
        current := this.ui.Query(name ">Value")
        if (this.closed || this.mode != "multi" || !IsNumber(current) || Number(current) != count || count == Min(10, this.canvasPoints.Length))
            return
        if (this.source != "") {
            this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
            this.EnsureMatchPoints(count)
            this.SyncHistoryButtons(false)
        }
    }

    OnAutoMatchPoints(profile, *) {
        if (this.closed || this.busy || this.mode != "multi" || this.source == "" || !this.HasProp("width"))
            return
        if (!AutoMatchPointsApiReady()) {
            RmtDialog.Info(GetLang("当前 OpenCV 插件不支持自动选点"), this.title, this.ui.wpfHwnd)
            return
        }
        tolerance := this.pointTolerance
        output := Buffer(16384, 0)
        ret := 0
        try ret := DllCall("RMT_OpenCV.dll\AutoMatchImageMultiPoints", "Str", this.Current()
            , "Int", profile, "Int", tolerance, "Ptr", output.Ptr, "Int", output.Size // 2, "CDecl Int")
        catch {
            RmtDialog.Info(GetLang("自动选点失败"), this.title, this.ui.wpfHwnd)
            return
        }
        if (ret <= 0) {
            err := GetImageLastErrorText()
            RmtDialog.Info(err != "" ? err : GetLang("自动选点失败"), this.title, this.ui.wpfHwnd)
            return
        }
        points := []
        for token in StrSplit(StrGet(output, "UTF-16"), ";") {
            parts := StrSplit(token, ",")
            if (parts.Length == 3 && RegExMatch(parts[1], "^\d+$") && RegExMatch(parts[2], "^\d+$")
                && RegExMatch(parts[3], "i)^[0-9A-F]{6}$"))
                points.Push({X:Integer(parts[1]), Y:Integer(parts[2]), Color:StrUpper(parts[3])})
        }
        if (!points.Length) {
            RmtDialog.Info(GetLang("自动选点失败"), this.title, this.ui.wpfHwnd)
            return
        }
        this.EndCanvasDrag()
        this.pendingUndo.Push(this.CanvasEditState()), this.pendingRedo := []
        this.canvasPoints := points
        this.canvasSeeds := this.canvasPoints.Clone()
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    PointColor(x, y) {
        bitmap := Gdip_CreateBitmapFromFile(this.Current())
        if (!bitmap)
            throw Error(GetLang("无法读取图片"))
        try return Format("{:06X}", Gdip_GetPixel(bitmap, x, y) & 0xFFFFFF)
        finally Gdip_DisposeImage(bitmap)
    }

    EnsureMatchPoints(count) {
        if (this.source == "" || !this.HasProp("width"))
            return
        this.EndCanvasDrag()
        count := Min(count, this.width * this.height)
        while (this.canvasPoints.Length > count)
            this.ReplaceSeed(this.canvasPoints.Pop())
        if (this.canvasPoints.Length < count) {
            bitmap := Gdip_CreateBitmapFromFile(this.Current())
            if (!bitmap)
                throw Error(GetLang("无法读取图片"))
            try {
                used := Map()
                for point in this.canvasPoints
                    used[point.Y * this.width + point.X] := true
                while (this.canvasPoints.Length < count) {
                    pos := Floor(this.height / 2) * this.width + Floor(this.width * (this.canvasPoints.Length + 1) / (count + 1))
                    while (used.Has(pos))
                        pos := Mod(pos + 1, this.width * this.height)
                    used[pos] := true
                    x := Mod(pos, this.width), y := pos // this.width
                    picked := {X:x, Y:y, Color:Format("{:06X}", Gdip_GetPixel(bitmap, x, y) & 0xFFFFFF)}
                    this.canvasPoints.Push(picked), this.canvasSeeds.Push(picked)
                }
            } finally Gdip_DisposeImage(bitmap)
        }
        this.RenderCanvasEdits()
    }

    OnScaleChanged(state, *) {
        if (this.closed || this.mode != "resize" || this._liveGuard || !IsObject(this.ui) || !this.HasProp("width"))
            return
        if (!IsNumber(state.Get("ImageScale", "")))
            return
        value := Number(state["ImageScale"])
        this._liveGuard := true
        try {
            this.ui.Update("ImageScaleValue", "Text", Format("{:.2f}×", value))
            this.ui.Update("ImageWidth", "Text", Max(1, Round(this.width * value)))
            this.ui.Update("ImageHeight", "Text", Max(1, Round(this.height * value)))
        } finally this._liveGuard := false
        this.QueueLivePreview()
    }

    QueueLivePreview(*) {
        if (this.closed || this.busy || this._liveGuard || this.source == "" || !(this.mode == "rotate" || this.mode == "resize" || this.mode == "flip"))
            return
        if (this._liveTimer == "")
            this._liveTimer := ObjBindMethod(this, "RenderLivePreview")
        SetTimer(this._liveTimer, -100)
    }

    StopLivePreview(restore := false) {
        if (this._liveTimer != "")
            SetTimer(this._liveTimer, 0)
        this.PreviewPath := ""
        if (restore && IsObject(this.ui) && this.source != "")
            this.ui.Update("ImageResult", "Source", RmtPaths.ImageSource(this.Current()))
    }

    RenderLivePreview(*) {
        if (this.closed || this.busy || this.source == "" || !(this.mode == "rotate" || this.mode == "resize" || this.mode == "flip"))
            return
        this.busy := true
        try {
            options := this.Options()
            if (this.OperationSignature() == this.appliedSignature) {
                if (this.PreviewPath == "")
                    return
                this.PreviewPath := ""
                this.ui.Update("ImageResult", "Source", RmtPaths.ImageSource(this.Current()))
            } else {
                path := RmtPaths.Join(RmtImageTools.WorkDir(), "preview.png")
                RmtImageTools.Apply(this.Current(), this.mode, options, path)
                this.PreviewPath := path
                this.ui.Update("ImageResult", "Source", RmtPaths.ImageSource(path))
            }
            ; 变换后按完整结果尺寸适应视口，避免沿用旧平移把旋转后的图片裁掉。
            this.ui.Update("ImageViewport", "FitImage", "")
        } catch as error {
            if (!(error is ValueError))
                RMTLog(RMT_LV_DEBUG, "ui", "图片编辑预览", error.Message)
            ; 输入尚未完整时保留上一帧，提交时由正常校验提示具体原因。
        } finally this.busy := false
    }

    ToggleColorPicker(name, *) {
        if (this.closed || this.source == "" || this.mode != "replace")
            return
        if (!this.colorPickers.Has(name))
            this.colorPickers[name] := {x:Floor(this.width * (name == "ImageFromColor" ? 1/3 : 2/3)), y:Floor(this.height / 2), visible:false}
        picker := this.colorPickers[name]
        picker.visible := !picker.visible
        if (picker.visible)
            this.SamplePicker(name, picker)
        this.RenderCanvasEdits()
    }

    SamplePicker(name, point) {
        bitmap := Gdip_CreateBitmapFromFile(this.Current())
        if (!bitmap)
            return
        try color := Format("{:06X}", Gdip_GetPixel(bitmap, point.x, point.y) & 0xFFFFFF)
        finally Gdip_DisposeImage(bitmap)
        this.ui.Update(name, "Text", color)
    }

    BeginPickerDrag(state) {
        point := this.CanvasPoint(state)
        if (!IsObject(point))
            return
        for name,picker in this.colorPickers {
            if (!picker.visible || Abs(point.x-picker.x)*this.ViewZoom > 14 || Abs(point.y-picker.y)*this.ViewZoom > 14)
                continue
            this.pickerDrag := name, this.dragging := true
            return
        }
    }

    OnFormatChanged(*) {
        if (!this.closed && IsObject(this.ui))
            this.ui.Update("ImageQualityRow", "Visibility", this.ui.Query("ImageFormat") == "JPEG" ? "Visible" : "Collapsed")
    }

    SelectMode(next, *) {
        if (this.closed || this.busy || this.mode == next)
            return
        modes := this.OperationOrder()
        allowed := false
        for mode in modes
            if (mode == next)
                allowed := true
        if (!allowed)
            return
        if (this.mode == "crop" && IsObject(this.selection)) {
            if (this.selection.w >= 2 && this.selection.h >= 2) {
                this.busy := true
                try choice := RmtDialog.Choose(GetLang("切换工具前，是否应用当前裁剪？"), GetLang("裁剪")
                    , [GetLang("应用"), GetLang("放弃"), GetLang("取消")], this.ui.wpfHwnd)
                finally this.busy := false
                if (this.closed || (choice != 1 && choice != 2))
                    return
                if (choice == 2)
                    this.selection := ""
            } else
                this.selection := ""
        }
        if (!this.FinishTool())
            return
        this.ToggleSamples(next == "sample")
        this.StopLivePreview(true)
        this.colorPickers := Map(), this.pickerDrag := ""
        this.mode := next
        this.RefreshOperationHelp()
        this.appliedSignature := ""
        for mode in modes
            this.ui.Update("ImagePanel_" mode, "Visibility", this.mode == mode ? "Visible" : "Collapsed")
        this.ClearCanvasEdits()
        this.UpdateSizeFields()
        this.ResetLiveParameters()
        if (this.source != "" && !this.BrushMode() && !this.IsPointMode())
            this.appliedSignature := this.OperationSignature()
        this.RenderCanvasEdits()
    }

    OperationHelp() {
        if (this.mode == "sample")
            return GetLang("生成透明底 PNG，存为新文件（分辨率 = 第 1 张样本）")
        if (this.source == "")
            return GetLang("请先选择图片")
        if (this.IsPointMode())
            return GetLang("单击添加点位，拖动调整位置，Ctrl + 单击移除。")
        hints := Map("crop", "框选要保留的区域；拖动边框调整大小，拖动框内移动选区。"
            , "cutout", "按住拖动预览轨迹，松开擦除或还原轨迹内的像素。"
            , "multi", "拖动点位选择颜色与相对位置；相似度沿用搜索指令。"
            , "replace", "按色差范围替换颜色，保留透明度。"
            , "background", "先涂抹抠图，再替换透明区域的背景。")
        return GetLang(hints.Get(this.IsPointMode() ? "multi" : this.mode, "滚轮缩放，按住空格并拖动可移动画布。"))
    }

    RefreshOperationHelp() {
        help := this.OperationHelp()
        this.ui.Update("ImageHelp", "Text", help)
        this.ui.Update("ImageHelp", "ToolTip", help)
    }

    Current() => this.history.Length ? this.history[-1] : this.source

    SelectImage(*) {
        if (this.closed || this.busy)
            return
        path := FileSelect(1, , GetLang("选择图片"), "Images (*.png; *.jpg; *.jpeg; *.bmp; *.tif; *.tiff)")
        if (path != "") {
            if (this.mode == "sample")
                this.SelectMode("file")
            this.LoadSource(path)
        }
    }

    LoadSource(path) {
        this.StopLivePreview()
        this.colorPickers := Map(), this.pickerDrag := ""
        this.source := path, this.result := "", this.history := [path]
        this.ViewHistory := [{x:0,y:0}], this.ViewFuture := []
        this.RefreshOperationHelp()
        this.appliedSignature := ""
        this.future := [], this.SearchFuture := []
        if (this.kind == "search") {
            this.ClearPointState()
            this.SearchHistory := []
            this.SavePointState()
        }
        this.ClearCanvasEdits()
        this.ui.Update("ImageResult", "Source", RmtPaths.ImageSource(path))
        SplitPath(path, &displayName, , , &baseName)
        if (this.kind == "search") {
            this.originalName := baseName
            this.ui.Update("ImageFileName", "Text", baseName)
        }
        this.ui.Update("ImagePath", "Text", this.IsEditor() ? displayName : path)
        if (this.kind == "editor")
            this.ui.Update("FileTitle", "Text", displayName)
        this.ui.Update("ImagePath", "ToolTip", path)
        this.ui.Update("ImageStatus", "Text", "")
        this.ui.Update("BtnImageSave", "IsEnabled", this.mode == "sample" ? "False" : "True")
        if (!this.IsEditor())
            this.ui.Update("BtnImageApply", "IsEnabled", "True")
        this.ui.Update("ImageViewport", "FitImage", "")
        if (this.IsEditor())
            this.ui.Update("BtnImageUndo", "IsEnabled", "False")
        this.UpdateSizeFields()
        this.ResetLiveParameters()
        if (this.IsEditor())
            this.appliedSignature := this.OperationSignature()
        this.UpdateCanvasSize()
        this.RenderCanvasEdits()
    }

    UpdateSizeFields() {
        if (!this.IsEditor() || this.Current() == "")
            return
        static token := Gdip_Startup()
        bitmap := Gdip_CreateBitmapFromFile(this.Current())
        if (!bitmap)
            return
        try {
            this.width := Gdip_GetImageWidth(bitmap), this.height := Gdip_GetImageHeight(bitmap)
            this.ui.Update("ImageWidth", "Text", this.width)
            this.ui.Update("ImageHeight", "Text", this.height)
            this.ui.Update("TemplateSize", "Text", this.width " × " this.height " px")
            bytes := 0
            try bytes := FileGetSize(this.Current())
            this.ui.Update("ImageStatus", "Text", bytes >= 1048576 ? Round(bytes / 1048576, 2) " MB" : bytes >= 1024 ? Round(bytes / 1024, 1) " KB" : bytes " B")
            this.ui.Update("ViewPercent", "Text", GetLang("预览") " " Round(this.ViewZoom * 100, 1) "%")
        } finally Gdip_DisposeImage(bitmap)
    }

    OnResizeWidth(*) {
        if (this.closed || !this.HasProp("width") || this.ui.Query("ImageKeepRatio") != "True")
            return
        value := this.ui.Query("ImageWidth")
        if (IsNumber(value) && value > 0)
            this.ui.Update("ImageHeight", "Text", Max(1, Round(value * this.height / this.width)))
    }

    OnResizeHeight(*) {
        if (this.closed || !this.HasProp("height") || this.ui.Query("ImageKeepRatio") != "True")
            return
        value := this.ui.Query("ImageHeight")
        if (IsNumber(value) && value > 0)
            this.ui.Update("ImageWidth", "Text", Max(1, Round(value * this.width / this.height)))
    }

    Options() {
        options := {format:this.kind == "compress" ? "jpg" : "png", quality:80}
        switch this.mode {
            case "compress": options.quality := this.ui.Query("ImageQuality")
            case "resize": options.width := this.ui.Query("ImageWidth"), options.height := this.ui.Query("ImageHeight")
            case "rotate":
                angle := this.ui.Query("ImageAngleValue")
                if (!IsNumber(angle))
                    throw ValueError(GetLang("角度"))
                options.angle := Mod(Number(angle), 360)
                if (options.angle < 0)
                    options.angle += 360
            case "flip": options.choice := RmtImageTools.Number(this.ui.Query("ImageFlip>SelectedIndex"), 0, 2) + 1
            case "replace": options.from := this.ui.Query("ImageFromColor"), options.color := this.ui.Query("ImageToColor"), options.tolerance := this.ui.Query("ImageColorTolerance>Value")
            case "background": options.color := this.ui.Query("ImageBackground")
            case "watermark":
                options.text := this.ui.Query("ImageWatermark"), options.size := this.ui.Query("ImageFontSize")
                options.opacity := this.ui.Query("ImageOpacity"), options.color := this.ui.Query("ImageWatermarkColor")
                options.position := RmtImageTools.Number(this.ui.Query("ImagePosition>SelectedIndex"), 0, 4) + 1
        }
        return options
    }

    Apply(*) {
        if (this.closed || this.busy)
            return
        if (this.source == "") {
            RmtDialog.Info(GetLang("请先选择图片"), this.title, this.ui.wpfHwnd)
            return
        }
        if (this.mode == "file" || this.mode == "sample")
            return
        if (this.mode == "crop" || this.BrushMode() || this.IsPointMode()) {
            this.ApplyCanvasEdits()
            return
        }
        this.StopLivePreview()
        this.busy := true
        try {
            options := this.Options()
            output := RmtPaths.Join(RmtImageTools.WorkDir(), "result." options.format)
            source := this.kind == "compress" ? this.source : this.Current()
            RmtImageTools.Apply(source, this.mode, options, output)
            if (!this.closed)
                this.ShowResult(output)
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        } finally this.busy := false
    }

    ShowResult(path, addHistory := true, viewOrigin := "") {
        this.StopLivePreview()
        this.colorPickers := Map(), this.pickerDrag := ""
        this.result := path
        if (addHistory) {
            base := this.ViewHistory[-1]
            this.ViewHistory.Push({x:base.x + (IsObject(viewOrigin) ? viewOrigin.x : 0), y:base.y + (IsObject(viewOrigin) ? viewOrigin.y : 0)})
            this.ViewFuture := []
            this.future := [], this.SearchFuture := []
            this.history.Push(path)
            if (this.kind == "search") {
                if (this.mode == "crop" && IsObject(viewOrigin) && IsObject(this.selection))
                    this.CropMatchData(this.selection)
                else
                    this.ClearPointState()
                this.SavePointState()
            }
        }
        this.ClearCanvasEdits()
        this.ui.Update("ImageViewport", "PreserveImageView", IsObject(viewOrigin) ? viewOrigin.x "," viewOrigin.y : "")
        this.ui.Update("ImageResult", "Source", RmtPaths.ImageSource(path))
        this.ui.Update("BtnImageSave", "IsEnabled", this.mode == "sample" ? "False" : "True")
        if (!this.IsEditor())
            this.ui.Update("ImageStatus", "Text", Format(GetLang("原图 {} KB，结果 {} KB"), Round(FileGetSize(this.source) / 1024, 1), Round(FileGetSize(path) / 1024, 1)))
        if (this.IsEditor())
            this.ui.Update("BtnImageUndo", "IsEnabled", this.history.Length > 1 ? "True" : "False")
        this.UpdateSizeFields()
        this.ResetLiveParameters()
        this.appliedSignature := this.OperationSignature()
    }

    OperationSignature() => this.mode "|" JSON.stringify(this.Options())

    Undo(*) {
        if (IsObject(this.activeCutout)) {
            this.CancelCutoutStroke()
            return
        }
        if (this.closed || this.busy || this.mode == "sample")
            return
        if (this.pendingUndo.Length) {
            this.pendingRedo.Push(this.CanvasEditState())
            this.RestoreCanvasEditState(this.pendingUndo.Pop())
            return
        }
        if (this.history.Length <= 1)
            return
        this.future.Push(this.history.Pop())
        previous := this.ViewHistory.Pop(), target := this.ViewHistory[-1]
        this.ViewFuture.Push(previous)
        if (this.kind == "search") {
            this.SearchFuture.Push(this.SearchHistory.Pop())
            this.RestorePointState()
        }
        this.ShowResult(this.Current(), false, {x:target.x-previous.x,y:target.y-previous.y})
    }

    Redo(*) {
        if (IsObject(this.activeCutout) || this.closed || this.busy || this.mode == "sample")
            return
        if (this.pendingRedo.Length) {
            this.pendingUndo.Push(this.CanvasEditState())
            this.RestoreCanvasEditState(this.pendingRedo.Pop())
            return
        }
        if (!this.future.Length)
            return
        this.history.Push(this.future.Pop())
        previous := this.ViewHistory[-1], target := this.ViewFuture.Pop()
        this.ViewHistory.Push(target)
        if (this.kind == "search") {
            this.SearchHistory.Push(this.SearchFuture.Pop())
            this.RestorePointState()
        }
        this.ShowResult(this.Current(), false, {x:target.x-previous.x,y:target.y-previous.y})
    }

    Reset(*) {
        if (this.closed || this.busy || this.source == "")
            return
        initial := this.kind == "search" ? this.SearchHistory[1] : ""
        this.LoadSource(this.source)
        if (IsObject(initial)) {
            this.SearchHistory[1] := initial
            this.RestorePointState()
        }
        this.ClearCanvasEdits()
        this.RenderCanvasEdits()
    }

    ClearCanvasEdits() {
        this.EndCanvasDrag()
        this.selection := "", this.strokes := []
        this.ResetCutoutMask()
        this.pendingUndo := [], this.pendingRedo := []
        this.canvasPoints := this.ActivePoints().Clone()
        this.canvasSeeds := this.mode == "super" ? this.canvasPoints.Clone() : this.SearchSeeds.Clone()
        if (this.IsEditor() && IsObject(this.ui))
            this.SyncWorkspace()
        this.SyncHistoryButtons()
        if (IsObject(this.ui))
            this.ui.Update("ImageEditOverlay", "ClearItems", "")
    }

    CanvasEditState() => {selection:this.selection, strokes:this.strokes.Clone()
        , points:this.canvasPoints.Clone(), seeds:this.canvasSeeds.Clone()}

    RestoreCanvasEditState(state) {
        this.EndCanvasDrag()
        this.selection := state.selection, this.strokes := state.strokes.Clone()
        if (this.mode == "cutout")
            this.RefreshCutoutMask()
        this.canvasPoints := state.points.Clone(), this.canvasSeeds := state.seeds.Clone()
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    SyncHistoryButtons(syncSlider := true) {
        if (this.closed || !IsObject(this.ui) || !this.IsEditor())
            return
        if (this.HasMatching())
            this.SyncMatchBar(syncSlider)
        this.ui.Update("BtnImageUndo", "IsEnabled", this.mode != "sample" && (this.pendingUndo.Length || this.history.Length > 1) ? "True" : "False")
        this.ui.Update("BtnImageRedo", "IsEnabled", this.mode != "sample" && (this.pendingRedo.Length || this.future.Length) ? "True" : "False")
    }

    UpdateCanvasSize(*) {
        if (this.closed || !IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        ; SizeChanged 可能在同步查询等待期间到达，延后读取，避免嵌套查询。
        if (this.ui.HasOwnProp("_queryWaiting") && this.ui._queryWaiting) {
            if (!this._canvasSizeQueued) {
                this._canvasSizeQueued := true
                SetTimer(ObjBindMethod(this, "DeferredCanvasSize"), -30)
            }
            return
        }
        size := this.ui.Query("ImageViewport>ViewportWidth", "ImageViewport>ViewportHeight")
        w := size.Get("ImageViewport>ViewportWidth", 0), h := size.Get("ImageViewport>ViewportHeight", 0)
        if (!IsNumber(w) || !IsNumber(h) || w <= 0 || h <= 0)
            return
        this.CanvasWidth := Number(w), this.CanvasHeight := Number(h)
        this.RenderCanvasEdits()
    }

    DeferredCanvasSize(*) {
        this._canvasSizeQueued := false
        this.UpdateCanvasSize()
    }

    OnImageViewChanged(state, *) {
        if (this.closed || !IsObject(this.ui))
            return
        zoom := state.Get("ImageViewChanged", "")
        if (IsNumber(zoom) && Number(zoom) > 0)
            this.ViewZoom := Number(zoom)
        if (this.IsEditor() && this.source != "")
            this.ui.Update("ViewPercent", "Text", GetLang("预览") " " Round(this.ViewZoom * 100, 1) "%")
        if (this.IsEditor())
            this.RenderCanvasEdits()
    }

    ; WPF 逆 LayoutTransform 后返回原图像素坐标，缩放和平移不改变编辑数据。
    CanvasLayout() => {zoom:1, x:0, y:0}

    SetCanvasCursor(cursor) {
        if (this.closed || !IsObject(this.ui))
            return
        if (GetKeyState("Space", "P"))
            cursor := "Hand"
        if (this._canvasCursor != cursor) {
            this._canvasCursor := cursor
            this.ui.Update("ImageWorkCanvas", "Cursor", cursor)
        }
    }

    CropHit(point) {
        if (!IsObject(this.selection) || this.selection.w < 2 || this.selection.h < 2)
            return "new"
        rect := this.selection, right := rect.x + rect.w, bottom := rect.y + rect.h
        tolerance := 7 / Max(0.005, this.ViewZoom)
        leftHit := Abs(point.x - rect.x) <= tolerance, rightHit := Abs(point.x - right) <= tolerance
        topHit := Abs(point.y - rect.y) <= tolerance, bottomHit := Abs(point.y - bottom) <= tolerance
        if (leftHit && rightHit) {
            leftHit := Abs(point.x - rect.x) <= Abs(point.x - right)
            rightHit := !leftHit
        }
        if (topHit && bottomHit) {
            topHit := Abs(point.y - rect.y) <= Abs(point.y - bottom)
            bottomHit := !topHit
        }
        if ((leftHit || rightHit) && (topHit || bottomHit))
            return (topHit ? "n" : "s") (leftHit ? "w" : "e")
        if (point.y >= rect.y - tolerance && point.y <= bottom + tolerance) {
            if (leftHit)
                return "w"
            if (rightHit)
                return "e"
        }
        if (point.x >= rect.x - tolerance && point.x <= right + tolerance) {
            if (topHit)
                return "n"
            if (bottomHit)
                return "s"
        }
        return point.x >= rect.x && point.x <= right && point.y >= rect.y && point.y <= bottom ? "move" : "new"
    }

    CropCursor(hit) {
        switch hit {
            case "nw", "se": return "SizeNWSE"
            case "ne", "sw": return "SizeNESW"
            case "n", "s": return "SizeNS"
            case "w", "e": return "SizeWE"
            case "move": return "SizeAll"
            default: return "Cross"
        }
    }

    DragCropTo(point) {
        start := this.dragStart, mode := this.cropDrag.mode
        if (mode == "new") {
            this.selection := {x:Min(start.x, point.x), y:Min(start.y, point.y)
                , w:Abs(start.x - point.x) + 1, h:Abs(start.y - point.y) + 1}
            return
        }
        original := this.cropDrag.origin, dx := point.x - start.x, dy := point.y - start.y
        if (mode == "move") {
            this.selection := {x:Max(0, Min(this.width - original.w, original.x + dx))
                , y:Max(0, Min(this.height - original.h, original.y + dy)), w:original.w, h:original.h}
            return
        }
        left := original.x, top := original.y, right := left + original.w, bottom := top + original.h
        if (InStr(mode, "w"))
            left := Max(0, Min(right - 2, left + dx))
        if (InStr(mode, "e"))
            right := Min(this.width, Max(left + 2, right + dx))
        if (InStr(mode, "n"))
            top := Max(0, Min(bottom - 2, top + dy))
        if (InStr(mode, "s"))
            bottom := Min(this.height, Max(top + 2, bottom + dy))
        this.selection := {x:left, y:top, w:right-left, h:bottom-top}
    }
    CanvasPoint(state, clamp := false, edges := false, fractional := false) {
        if (!this.HasProp("width") || !IsObject(state) || !state.Has("ImageWorkCanvas"))
            return ""
        coords := StrSplit(state["ImageWorkCanvas"], ",")
        if (coords.Length != 2 || !IsNumber(coords[1]) || !IsNumber(coords[2]))
            return ""
        layout := this.CanvasLayout()
        x := (Number(coords[1]) - layout.x) / layout.zoom
        y := (Number(coords[2]) - layout.y) / layout.zoom
        if (!fractional)
            x := Floor(x), y := Floor(y)
        if (!clamp && (x < 0 || y < 0 || (edges ? x > this.width || y > this.height : x >= this.width || y >= this.height)))
            return ""
        return {x:Max(0, Min(this.width - (edges || fractional ? 0 : 1), x)), y:Max(0, Min(this.height - (edges || fractional ? 0 : 1), y))}
    }

    OnCanvasDown(state, *) {
        if (this.closed || this.busy || !this.IsEditor() || this.source == "")
            return
        this.EndCanvasDrag()
        ; 已有裁剪框允许命中原图最右/最下边界，才能从贴边手柄向内调整。
        cropEdges := this.mode == "crop" && IsObject(this.selection)
        if (this.mode == "replace") {
            this.BeginPickerDrag(state)
            return
        }
        point := this.CanvasPoint(state, false, cropEdges)
        if (!IsObject(point) || !(this.mode == "crop" || this.BrushMode() || this.IsPointMode()))
            return
        if (this.mode == "cutout") {
            this.BeginCutoutStroke(point)
            return
        }
        before := this.CanvasEditState()
        if (this.IsPointMode()) {
            points := this.canvasPoints
            hit := 0, closest := 145, picked := ""
            for index, seed in points {
                distance := ((seed.X-point.x)**2 + (seed.Y-point.y)**2) * this.ViewZoom**2
                if (distance < closest) {
                    hit := index, closest := distance
                }
            }
            if (!hit) {
                if (this.canvasPoints.Length >= 256)
                    return
                try picked := {X:point.x, Y:point.y, Color:this.PointColor(point.x, point.y)}
                catch as err {
                    if (!this.closed)
                        RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
                    return
                }
            }
            if (!this.BeginPointDrag(points, before.points, hit, point, picked))
                return
        } else if (this.mode == "crop") {
            hit := this.CropHit(this.CanvasPoint(state, false, cropEdges, true))
            this.dragStart := point, this.dragging := true
            this.cropDrag := {mode:hit, origin:this.selection}
            if (hit == "new")
                this.selection := {x:point.x, y:point.y, w:1, h:1}
        } else if (this.mode == "draw") {
            try {
                size := RmtImageTools.Number(this.ui.Query("DrawSize>Value"), 1, 100)
                color := Format("{:06X}", RmtImageTools.Color(this.ui.Query("DrawColor")) & 0xFFFFFF)
            }
            catch as error {
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
                return
            }
            this.strokes.Push({size:size, points:[point], color:color})
            this.dragging := true
            this.ui.Update("BtnImageUndo", "IsEnabled", "True")
        }
        this.pendingUndo.Push(before), this.pendingRedo := []
        this.SyncHistoryButtons()
        this.RenderCanvasEdits()
    }

    OnCanvasMove(state, *) {
        if (this.closed || this.busy)
            return
        if (this.mode == "cutout") {
            if (IsObject(this.activeCutout))
                this.ExtendCutoutStroke(this.CanvasPoint(state, true))
            return
        }
        if (this.dragging && this.pickerDrag != "") {
            point := this.CanvasPoint(state, true)
            if (!IsObject(point) || !this.colorPickers.Has(this.pickerDrag))
                return
            picker := this.colorPickers[this.pickerDrag]
            picker.x := point.x, picker.y := point.y
            this.SamplePicker(this.pickerDrag, picker)
            this.RenderCanvasEdits()
            return
        }
        if (!this.dragging) {
            point := this.CanvasPoint(state, false, this.mode == "crop" && IsObject(this.selection), true)
            if (IsObject(point))
                this.SetCanvasCursor(this.mode == "crop" ? this.CropCursor(this.CropHit(point)) : this.BrushMode() || this.IsPointMode() ? "Cross" : "Arrow")
            return
        }
        edges := this.mode == "crop" && IsObject(this.cropDrag) && this.cropDrag.mode != "new"
        point := this.CanvasPoint(state, true, edges)
        if (!IsObject(point))
            return
        if (this.IsPointMode()) {
            drag := this.multiDrag
            if (!this.ValidPointDrag(drag))
                return
            drag.preview := point
        } else if (this.mode == "crop") {
            this.DragCropTo(point)
        } else if (this.mode == "draw") {
            if (!this.strokes.Length)
                return
            stroke := this.strokes[-1], last := stroke.points[-1]
            ; 补齐事件采样之间的像素，快速拖动也不会留断开的背景。
            steps := Ceil(Max(Abs(point.x - last.x), Abs(point.y - last.y)) / Max(1, stroke.size / 3))
            loop steps
                stroke.points.Push({x:Round(last.x + (point.x - last.x) * A_Index / steps)
                    , y:Round(last.y + (point.y - last.y) * A_Index / steps)})
        }
        this.RenderCanvasEdits()
    }

    OnCanvasUp(state, *) {
        if (this.closed || this.busy || !this.dragging)
            return
        if (this.mode == "cutout") {
            this.FinishCutoutStroke(this.CanvasPoint(state, true))
            return
        }
        if (this.IsPointMode()) {
            drag := this.multiDrag
            if (!this.ValidPointDrag(drag))
                return
            point := this.CanvasPoint(state, true)
            try {
                if (IsObject(point) && (point.x != drag.target.X || point.y != drag.target.Y)) {
                    ; 画布已由 WPF 捕获。移动只预览，松手取色一次，避免轮询和抬键重复提交。
                    picked := {X:point.x, Y:point.y, Color:this.PointColor(point.x, point.y)}
                    this.CommitPointDrag(drag, picked)
                }
            } catch as err {
                if (this.ValidPointDrag(drag) && !this.closed)
                    RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
            } finally {
                if (this.multiDrag == drag) {
                    this.EndCanvasDrag()
                    this.RenderCanvasEdits()
                }
            }
            return
        }
        this.OnCanvasMove(state)
        this.EndCanvasDrag()
    }

    BeginPointDrag(points, original, hit, point, picked) {
        previous := Critical("On")
        try {
            if (this.closed || this.canvasPoints != points || points.Length != original.Length)
                return false
            if (!hit) {
                points.Push(picked), this.canvasSeeds.Push(picked)
                hit := points.Length
            } else if (!points.Has(hit) || points[hit] != original[hit])
                return false
            else if (GetKeyState("Ctrl", "P")) {
                this.ReplaceSeed(points.RemoveAt(hit))
                return true
            }
            this.multiDrag := {index:hit, points:points, target:points[hit], preview:point}
            this.dragging := true
            return true
        } finally Critical(previous)
    }

    ValidPointDrag(drag) {
        return IsObject(drag) && this.multiDrag == drag && this.canvasPoints == drag.points
            && drag.index > 0 && drag.points.Get(drag.index, "") == drag.target
    }

    CommitPointDrag(drag, picked) {
        ; 取色期间可能清空、补点或撤销，即使下标仍有效也不能写入其他点。
        previous := Critical("On")
        try {
            if (!this.ValidPointDrag(drag))
                return
            this.ReplaceSeed(drag.target, picked)
            drag.points[drag.index] := picked
        } finally Critical(previous)
    }

    OnCanvasDeactivated(*) {
        preview := IsObject(this.multiDrag)
        this.EndCanvasDrag()
        if (preview)
            this.RenderCanvasEdits()
    }

    EndCanvasDrag(*) {
        this.CancelCutoutStroke()
        this.pickerDrag := "", this.multiDrag := 0, this.cropDrag := ""
        this.dragging := false
    }

    RenderCanvasEdits() {
        if (this.closed || !IsObject(this.ui) || !this.HasProp("width"))
            return
        layout := this.CanvasLayout(), overlay := ""
        if (this.mode == "crop" && IsObject(this.selection)) {
            rect := this.selection
            this.ui.Update("CropSize", "Text", rect.w " × " rect.h " px")
            overlay := '<Rectangle Canvas.Left="' (layout.x + rect.x * layout.zoom) '" Canvas.Top="' (layout.y + rect.y * layout.zoom)
                . '" Width="{Binding Source=' rect.w * layout.zoom '}" Height="{Binding Source=' rect.h * layout.zoom '}'
                . '" Fill="#224080FF" Stroke="{DynamicResource Accent}" StrokeThickness="' (2 / Max(0.005, this.ViewZoom)) '"/>'
            handle := 6 / Max(0.005, this.ViewZoom)
            for position in [[rect.x,rect.y],[rect.x+rect.w/2,rect.y],[rect.x+rect.w,rect.y]
                ,[rect.x,rect.y+rect.h/2],[rect.x+rect.w,rect.y+rect.h/2]
                ,[rect.x,rect.y+rect.h],[rect.x+rect.w/2,rect.y+rect.h],[rect.x+rect.w,rect.y+rect.h]]
                overlay .= '<Rectangle Canvas.Left="' (position[1]-handle/2) '" Canvas.Top="' (position[2]-handle/2)
                    . '" Width="{Binding Source=' handle '}" Height="{Binding Source=' handle '}" Fill="{DynamicResource InputBg}"'
                    . ' Stroke="{DynamicResource Accent}" StrokeThickness="' (1 / Max(0.005, this.ViewZoom)) '"/>'
        }
        if (this.mode == "draw") {
            for stroke in this.strokes {
                points := ""
                ink := "#" stroke.color
                for point in stroke.points
                    points .= (layout.x + point.x * layout.zoom) ',' (layout.y + point.y * layout.zoom) ' '
                if (stroke.points.Length == 1) {
                    point := stroke.points[1], diameter := Max(1, stroke.size * layout.zoom)
                    overlay .= '<Ellipse Canvas.Left="' (layout.x + point.x * layout.zoom - diameter / 2) '" Canvas.Top="' (layout.y + point.y * layout.zoom - diameter / 2)
                        . '" Width="{Binding Source=' diameter '}" Height="{Binding Source=' diameter '}" Fill="' ink '"/>'
                    continue
                }
                overlay .= '<Polyline Points="' points '" Stroke="' ink '" StrokeThickness="' Max(1, stroke.size * layout.zoom)
                    . '" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            }
        }
        if (this.IsPointMode())
            overlay .= this.PointMarkers(this.canvasPoints, this.mode, true)
        else if (this.mode == "file" && this.HasMatching()) {
            overlay .= this.PointMarkers(this.SearchSuperSeeds, "super")
            overlay .= this.PointMarkers(this.SearchPoints, "multi")
        }
        if (this.mode == "replace") {
            diameter := 20 / Max(0.005, this.ViewZoom)
            for name,picker in this.colorPickers {
                if (!picker.visible)
                    continue
                label := GetLang(name == "ImageFromColor" ? "原色" : "新颜色")
                color := name == "ImageFromColor" ? "#FFFFC107" : "#FF00BCD4"
                overlay .= '<Ellipse Canvas.Left="' (picker.x-diameter/2) '" Canvas.Top="' (picker.y-diameter/2)
                    . '" Width="{Binding Source=' diameter '}" Height="{Binding Source=' diameter '}" Fill="#55000000" Stroke="' color '" StrokeThickness="' (2 / this.ViewZoom) '"/>'
                overlay .= '<Line X1="' (picker.x-diameter/2) '" X2="' (picker.x+diameter/2) '" Y1="' picker.y '" Y2="' picker.y '" Stroke="' color '" StrokeThickness="' (1 / this.ViewZoom) '"/>'
                overlay .= '<Line X1="' picker.x '" X2="' picker.x '" Y1="' (picker.y-diameter/2) '" Y2="' (picker.y+diameter/2) '" Stroke="' color '" StrokeThickness="' (1 / this.ViewZoom) '"/>'
                overlay .= '<TextBlock Canvas.Left="' (picker.x+diameter/2) '" Canvas.Top="' picker.y '" Text="' EscapeXamlXml(label) '" Foreground="' color '" FontSize="' (12 / this.ViewZoom) '"/>'
            }
        }
        this.SetCanvasCursor(this.mode == "crop" || this.BrushMode() || this.IsPointMode() ? "Cross" : "Arrow")
        this.ui.Update("ImageEditOverlay", "ClearItems", "")
        if (overlay != "")
            this.ui.Update("ImageEditOverlay", "AddXamlItem", '<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" IsHitTestVisible="False">' overlay '</Canvas>')
    }

    ApplyCanvasEdits() {
        this.busy := true, this.dragging := false
        try {
            if (this.IsPointMode()) {
                this.OnPointsApplied(this.canvasPoints, this.canvasSeeds, this.pointTolerance, this.mode)
                return
            }
            output := RmtPaths.Join(RmtImageTools.WorkDir(), "result.png")
            if (this.mode == "crop") {
                if (!IsObject(this.selection) || this.selection.w < 2 || this.selection.h < 2)
                    throw ValueError(GetLang("拖动框选要保留的区域"))
                rect := this.selection
                bitmap := Gdip_CreateBitmapFromFile(this.Current()), result := 0
                try {
                    if (bitmap)
                        result := Gdip_CloneBitmapArea(bitmap, rect.x, rect.y, rect.w, rect.h)
                    if (!result || Gdip_SaveBitmapToFile(result, output) != 0)
                        throw Error(GetLang("裁剪失败"))
                } finally {
                    if (result)
                        Gdip_DisposeImage(result)
                    if (bitmap)
                        Gdip_DisposeImage(bitmap)
                }
            } else {
                if (!this.strokes.Length)
                    throw ValueError(GetLang("请先涂抹或选取背景色"))
                if (this.mode == "draw")
                    RmtImageTools.Apply(this.Current(), "draw", {format:"png", quality:80, strokes:this.strokes}, output)
                else if (!ImageProcessGui.EraseToPng(this.Current(), output, this.strokes))
                    throw Error(GetLang("背景擦除失败"))
            }
            this.ShowResult(output, true, this.mode == "crop" ? {x:rect.x,y:rect.y} : "")
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        } finally this.busy := false
    }
    OnPointsApplied(points, seeds, tolerance, mode, *) {
        if (this.closed)
            return
        ; 点位修改也进入撤销历史，与对应的图片快照绑定。
        this.future := [], this.SearchFuture := [], this.ViewFuture := []
        this.history.Push(this.Current())
        base := this.ViewHistory[-1]
        this.ViewHistory.Push({x:base.x,y:base.y})
        if (mode == "super") {
            this.SearchSuperSeeds := points.Clone(), this.SearchSuperTolerance := tolerance
            if (!points.Length)
                this.SearchIgnoreData := ""
        } else {
            this.SearchPoints := points.Clone(), this.SearchSeeds := seeds.Clone()
            this.SearchTolerance := tolerance
        }
        if (points.Length || mode == "" || this.SearchMode == mode)
            this.SearchMode := points.Length ? mode : ""
        this.SavePointState()
        this.ClearCanvasEdits()
        this.RenderCanvasEdits()
        this.ui.Update("BtnImageUndo", "IsEnabled", "True")
    }

    Confirm(*) {
        if (this.closed || this.busy || this.source == "" || this.mode == "sample")
            return
        if (!this.FinishTool())
            return
        this.Save()
    }

    FinishTool() {
        if (IsObject(this.activeCutout))
            this.CancelCutoutStroke()
        if (this.source == "" || this.mode == "file" || this.mode == "sample")
            return true
        count := this.history.Length
        ; 裁剪、抠图尚无选区/笔迹时保留已有结果；其余方式应用当前参数。
        try pending := (this.mode != "crop" && !this.BrushMode() && !this.IsPointMode() && this.OperationSignature() != this.appliedSignature)
            || (this.mode == "crop" && IsObject(this.selection)) || (this.BrushMode() && this.strokes.Length)
            || (this.IsPointMode() && ((this.canvasPoints.Length && this.mode != this.SearchMode) || this.PointToleranceChanged() || JSON.stringify(this.canvasPoints) != JSON.stringify(this.ActivePoints())
                || (this.mode == "multi" && JSON.stringify(this.canvasSeeds) != JSON.stringify(this.SearchSeeds))))
        catch as err {
            RmtDialog.Info(err.Message, this.title, this.ui.wpfHwnd)
            return false
        }
        if (pending) {
            this.Apply()
            if (this.closed || this.history.Length == count)
                return false
        }
        return true
    }

    Save(*) {
        if (this.closed || this.busy || this.source == "")
            return
        try {
            if (this.kind == "search") {
                path := this.StoreTemplate()
                action := this.SearchAction
                action(path, this.SearchPoints, this.SearchSeeds, this.SearchTolerance, this.SearchMode
                    , this.SearchSuperSeeds, this.SearchSuperTolerance, this.SearchIgnoreData)
                ui := this.ui
                this.OnWindowClosing()
                ui.Update("Window", "Close", "")
                return
            }
            extension := this.kind == "compress" ? "jpg" : ToolImageGui.Formats.Get(this.ui.Query("ImageFormat"), "png")
            quality := extension == "jpg" ? this.ui.Query("ImageQuality") : 80
            exported := RmtPaths.Join(RmtImageTools.WorkDir(), "export." extension)
            RmtImageTools.Apply(this.kind == "compress" ? this.source : this.Current(), "convert", {format:extension, quality:quality}, exported)
            SplitPath(this.source, , &directory, , &name)
            path := FileSelect("S16", RmtPaths.Join(directory, name "_edited." extension), GetLang("另存为"), StrUpper(extension) " (*." extension ")")
            if (path == "")
                return
            SplitPath(path, , , &chosenExtension)
            sameExtension := StrLower(chosenExtension) == StrLower(extension) || (extension == "jpg" && StrLower(chosenExtension) == "jpeg") || (extension == "tif" && StrLower(chosenExtension) == "tiff")
            if (!sameExtension) {
                path .= "." extension
                if (FileExist(path) && !RmtDialog.Confirm(GetLang("文件已存在，是否覆盖？"), this.title, this.ui.wpfHwnd))
                    return
            }
            FileCopy(exported, path, 1)
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        }
    }

    OnWindowClosing(*) {
        ; 清理期间可能再次收到 XAML 关闭回调。
        if (this.closed)
            return
        this.closed := true
        samples := this.samples
        this.samples := ""
        try {
            this.EndCanvasDrag()
            this.ResetCutoutMask()
            this.StopLivePreview()
            if (IsObject(samples)) {
                samples.SampleMode := false
                samples._SampleCleanupTemp()
            }
        } finally {
            if (IsObject(samples))
                samples.ui := "", samples.CropAction := ""
            if (this._ownerDisabled) {
                try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
                this._ownerDisabled := false
            }
            this.ui := ""
        }
    }
}
