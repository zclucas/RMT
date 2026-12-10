#Requires AutoHotkey v2.0
#Include ImageProcessGui.ahk

; 图片工具只对工作副本处理；结果由用户另存，不覆盖导入文件。
class RmtImageTools {
    static WorkDir() {
        static serial := 0
        serial++
        dir := RmtCacheDir() "\ImageTools\" DllCall("GetCurrentProcessId") "-" A_TickCount "-" serial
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
            if (mode == "rotate" || mode == "flip") {
                choice := options.choice
                transform := mode == "rotate" ? [1, 2, 3][choice] : [4, 6][choice]
                if (Gdip_ImageRotateFlip(result, transform) != 0)
                    throw Error(GetLang("图片处理失败"))
                width := Gdip_GetImageWidth(result), height := Gdip_GetImageHeight(result)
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
            if (mode == "replace") {
                canvas := this.ReplaceColor(result, width, height, this.Color(options.from), this.Color(options.color))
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

    static ReplaceColor(bitmap, width, height, from, to) {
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
    static Operations := Map("crop", "裁剪", "cutout", "抠图", "resize", "缩放", "rotate", "旋转", "flip", "翻转", "replace", "颜色替换", "background", "背景替换", "watermark", "水印", "multi", "多点找图")
    static Order := ["crop", "cutout", "resize", "rotate", "flip", "replace", "background", "watermark"]
    static Formats := Map("PNG", "png", "JPEG", "jpg", "BMP", "bmp", "TIFF", "tif")
    ui := ""
    closed := true
    busy := false
    source := ""
    result := ""
    history := []
    editor := ""
    mode := "crop"
    _ownerDisabled := false
    ParameterHeight := 224
    OwnerHwnd := 0
    SearchAction := ""
    SearchPoints := []
    SearchSeeds := []
    SearchTolerance := 8
    SearchMode := ""
    SearchHistory := []
    AllowMultiPoint := true

    static ShowSearch(owner, path, points, seeds, tolerance, matchMode, action, allowMultiPoint := true) {
        inst := ToolImageGui()
        inst.kind := "search", inst.title := GetLang("图片编辑")
        inst.OwnerHwnd := owner, inst.SearchAction := action, inst.AllowMultiPoint := allowMultiPoint
        inst.Show()
        if (!IsObject(inst.ui))
            return inst
        if (path != "")
            inst.LoadSource(path)
        inst.SearchPoints := points.Clone(), inst.SearchSeeds := seeds.Clone()
        inst.SearchTolerance := tolerance
        inst.SearchMode := matchMode == "multi" && allowMultiPoint && points.Length ? "multi" : ""
        inst.SavePointState()
        return inst
    }

    IsEditor() => this.kind != "compress"
    OperationOrder() => this.kind == "search"
        ? (this.AllowMultiPoint ? ["crop", "cutout", "resize", "rotate", "flip", "replace", "multi"]
            : ["crop", "cutout", "resize", "rotate", "flip", "replace"])
        : ToolImageGui.Order

    SavePointState() {
        if (this.kind != "search" || !this.history.Length)
            return
        this.SearchHistory.Length := this.history.Length
        this.SearchHistory[this.history.Length] := {points:this.SearchPoints.Clone(), seeds:this.SearchSeeds.Clone()
                , tolerance:this.SearchTolerance, mode:this.SearchMode}
    }

    RestorePointState() {
        state := this.SearchHistory[this.history.Length]
        this.SearchPoints := state.points.Clone(), this.SearchSeeds := state.seeds.Clone()
        this.SearchTolerance := state.tolerance, this.SearchMode := state.mode
    }

    ClearPointState() {
        this.SearchPoints := [], this.SearchSeeds := [], this.SearchMode := ""
    }

    static ShowGui(kind := "editor") {
        old := this.instances.Get(kind, "")
        if (IsObject(old) && !old.closed && IsObject(old.ui)) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        inst := ToolImageGui()
        inst.kind := kind, inst.mode := kind == "compress" ? "compress" : "crop"
        inst.title := GetLang(kind == "compress" ? "压缩" : "图片编辑")
        this.instances[kind] := inst
        inst.Show()
    }

    static WindowSize(display) {
        maxWidth := Max(1, Floor(display.WorkWidth - 16))
        maxHeight := Max(1, Floor(display.WorkHeight - 16))
        return {Width:Min(960, maxWidth), Height:Min(760, maxHeight)
            , MaxWidth:maxWidth, MaxHeight:maxHeight}
    }

    Show() {
        this.closed := false
        refHwnd := this.OwnerHwnd ? this.OwnerHwnd : DllCall("GetForegroundWindow", "Ptr")
        size := ToolImageGui.WindowSize(XAMLHost.EditorDisplay(refHwnd))
        this.ParameterHeight := Max(64, Floor((size.Height - 200) * 0.4))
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
        for spec in [["BtnImageOpen", "SelectImage"], ["BtnImageApply", "Apply"], ["BtnImageSave", "Save"], ["ImageFormat", "OnFormatChanged"]]
            this.ui.OnEvent(spec[1], spec[1] == "ImageFormat" ? "SelectionChanged" : "Click", ObjBindMethod(this, spec[2]))
        if (this.IsEditor()) {
            this.ui.OnEvent("ImageOperation", "SelectionChanged", ObjBindMethod(this, "OnOperationChanged"))
            this.ui.OnEvent("BtnImageUndo", "Click", ObjBindMethod(this, "Undo"))
            this.ui.OnEvent("BtnImageReset", "Click", ObjBindMethod(this, "Reset"))
            if (this.kind != "search")
                this.ui.OnEvent("BtnImageCutout", "Click", (*) => this.EditSelection("cutout"))
            this.ui.OnEvent("ImageWidth", "LostFocus", ObjBindMethod(this, "OnResizeWidth"))
            this.ui.OnEvent("ImageHeight", "LostFocus", ObjBindMethod(this, "OnResizeHeight"))
        }
        if (this.OwnerHwnd && MainSoftData.IsModalSubGui) {
            try {
                SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
                this._ownerDisabled := true
            }
        }
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin("14,10,14,14").Rows("Auto", "Auto", "*", "Auto")
        open := body.Add("Grid").Grid_Row(0).Cols("Auto", "*").Margin("0,0,0,8")
        open.Add("Button").Name("BtnImageOpen").Content(GetLang("选择图片")).MinWidth(100).Height(32)
        open.Add("TextBlock").Grid_Column(1).Name("ImagePath").Margin("12,0,0,0").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        fieldsScroll := body.Add("ScrollViewer").Grid_Row(1).Name("ImageFieldsScroll")
            .MaxHeight(this.ParameterHeight).VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        fields := fieldsScroll.Add("StackPanel")
        if (this.IsEditor()) {
            choice := CmdEditorForm.Row(fields, "操作").Add("ComboBox").Grid_Column(1).Name("ImageOperation").SelectedIndex(0).MinHeight(28)
            for mode in this.OperationOrder()
                choice.Add("ComboBoxItem").Content(GetLang(ToolImageGui.Operations[mode]))
        }
        exportFields := fields.Add("StackPanel").Visibility(this.kind == "search" ? "Collapsed" : "Visible")
        format := CmdEditorForm.Row(exportFields, "导出格式").Add("ComboBox").Grid_Column(1).Name("ImageFormat").MinHeight(28)
        for name in ["PNG", "JPEG", "BMP", "TIFF"]
            format.Add("ComboBoxItem").Content(name).IsSelected((this.kind == "compress" ? name == "JPEG" : name == "PNG") ? "True" : "False")
        format.IsEnabled(this.kind == "compress" ? "False" : "True")
        quality := CmdEditorForm.Row(exportFields, "质量", "ImageQualityRow").Visibility(this.kind == "compress" ? "Visible" : "Collapsed")
        this.Input(quality, "ImageQuality", "80").ToolTip("1–100")
        if (this.IsEditor()) {
            for mode in this.OperationOrder() {
                panel := fields.Add("StackPanel").Name("ImagePanel_" mode).Visibility(mode == "crop" ? "Visible" : "Collapsed")
                switch mode {
                    case "multi":
                        panel.Add("TextBlock").Text(GetLang("选择目标上颜色稳定的特征点，按颜色及相对位置找图；避开动画和变化背景。"))
                            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").Margin("0,4")
                        panel.Add("TextBlock").Text(GetLang("容差控制色差，相似度控制命中点比例；改变图片后需重新选点。"))
                            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").Margin("0,4")
                    case "crop", "cutout":
                        panel.Add("TextBlock").Text(GetLang("在工作副本上编辑，应用后返回另存。"))
                            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").Margin("0,4")
                    case "resize":
                        this.Input(CmdEditorForm.Row(panel, "宽度"), "ImageWidth", "")
                        this.Input(CmdEditorForm.Row(panel, "高度"), "ImageHeight", "")
                        panel.Add("CheckBox").Name("ImageKeepRatio").Content(GetLang("保持比例")).IsChecked("True").Margin("0,4")
                    case "rotate": this.AddChoice(panel, "旋转", "ImageRotate", ["顺时针90°", "旋转180°", "逆时针90°"])
                    case "flip": this.AddChoice(panel, "翻转", "ImageFlip", ["水平翻转", "垂直翻转"])
                    case "replace":
                        this.Input(CmdEditorForm.Row(panel, "原色"), "ImageFromColor", "FFFFFF").ToolTip("RGB / #RRGGBB")
                        this.Input(CmdEditorForm.Row(panel, "新颜色"), "ImageToColor", "FF0000").ToolTip("RGB / #RRGGBB")
                        panel.Add("TextBlock").Text(GetLang("按精确 RGB 匹配替换颜色，保留透明度。"))
                            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").Margin("0,4")
                    case "background":
                        this.Input(CmdEditorForm.Row(panel, "背景色"), "ImageBackground", "FFFFFF").ToolTip("RGB / #RRGGBB")
                        panel.Add("TextBlock").Text(GetLang("先涂抹抠图，再替换透明区域的背景。"))
                            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").Margin("0,4")
                        panel.Add("Button").Name("BtnImageCutout").Content(GetLang("涂抹抠图")).HorizontalAlignment("Left").MinWidth(100).Height(30).Margin("0,2,0,6")
                    case "watermark":
                        for spec in [["内容", "ImageWatermark", ""], ["字体大小", "ImageFontSize", "24"], ["不透明度", "ImageOpacity", "65"], ["颜色", "ImageWatermarkColor", "FFFFFF"]]
                            this.Input(CmdEditorForm.Row(panel, spec[1]), spec[2], spec[3])
                        this.AddChoice(panel, "位置", "ImagePosition", ["右下角", "左上角", "右上角", "左下角", "居中"])
                }
            }
        }
        previews := body.Add("Grid").Grid_Row(2).Cols("*", 14, "*").Margin("0,8,0,10")
        for index, spec in [["原图", "ImageOriginal"], ["预览", "ImageResult"]] {
            pane := previews.Add("Grid").Grid_Column((index - 1) * 2).Rows("Auto", "*")
            CmdEditorForm.Label(pane, spec[1]).Margin("0,0,0,6")
            pane.Add("Border").Grid_Row(1).Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
                .Add("Image").Name(spec[2]).Stretch("Uniform").Margin(8)
        }
        footer := body.Add("Grid").Grid_Row(3).Rows("Auto", "Auto")
        footer.Add("TextBlock").Name("ImageStatus").VerticalAlignment("Center").TextWrapping("Wrap")
            .Margin("0,0,0,6").Foreground("{DynamicResource TextSub}")
        buttons := footer.Add("WrapPanel").Grid_Row(1).HorizontalAlignment("Right").Orientation("Horizontal")
        if (this.IsEditor()) {
            buttons.Add("Button").Name("BtnImageUndo").Content(GetLang("撤销")).MinWidth(70).Height(32).Margin("0,0,8,0").IsEnabled("False")
            buttons.Add("Button").Name("BtnImageReset").Content(GetLang("重置")).MinWidth(70).Height(32).Margin("0,0,8,0")
        }
        buttons.Add("Button").Name("BtnImageApply").Content(GetLang(this.kind == "compress" ? "预览" : "应用"))
            .MinWidth(90).Height(32).Margin("0,0,8,0")
        buttons.Add("Button").Name("BtnImageSave").Content(GetLang(this.kind == "search" ? "应用到搜索" : "另存为")).MinWidth(100).Height(32).IsEnabled("False")
        body.InjectResources(XamlFluentButtonStyle())
        return body
    }

    Input(row, name, value) {
        return CmdEditorForm.TextBox(row, name).Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text(value)
    }

    AddChoice(parent, label, name, values) {
        choice := CmdEditorForm.Row(parent, label).Add("ComboBox").Grid_Column(1).Name(name).SelectedIndex(0).MinHeight(28)
        for value in values
            choice.Add("ComboBoxItem").Content(GetLang(value))
    }

    OnFormatChanged(*) {
        if (!this.closed && IsObject(this.ui))
            this.ui.Update("ImageQualityRow", "Visibility", this.ui.Query("ImageFormat") == "JPEG" ? "Visible" : "Collapsed")
    }

    OnOperationChanged(*) {
        if (this.closed || !IsObject(this.ui))
            return
        selected := this.ui.Query("ImageOperation")
        for mode in this.OperationOrder() {
            active := selected == GetLang(ToolImageGui.Operations[mode])
            this.ui.Update("ImagePanel_" mode, "Visibility", active ? "Visible" : "Collapsed")
            if (active)
                this.mode := mode
        }
        this.UpdateSizeFields()
    }

    Current() => this.history.Length ? this.history[-1] : this.source
    EditorOpen() => IsObject(this.editor) && IsObject(this.editor.ui)

    SelectImage(*) {
        if (this.closed || this.busy || this.EditorOpen())
            return
        path := FileSelect(1, , GetLang("选择图片"), "Images (*.png; *.jpg; *.jpeg; *.bmp; *.tif; *.tiff)")
        if (path != "")
            this.LoadSource(path)
    }

    LoadSource(path) {
        this.source := path, this.result := "", this.history := [path]
        if (this.kind == "search") {
            this.ClearPointState()
            this.SearchHistory := []
            this.SavePointState()
        }
        this.ui.Update("ImageOriginal", "Source", path)
        this.ui.Update("ImageResult", "Source", path)
        this.ui.Update("ImagePath", "Text", path)
        this.ui.Update("ImagePath", "ToolTip", path)
        this.ui.Update("ImageStatus", "Text", "")
        this.ui.Update("BtnImageSave", "IsEnabled", "True")
        if (this.IsEditor())
            this.ui.Update("BtnImageUndo", "IsEnabled", "False")
        this.UpdateSizeFields()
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
            case "rotate": options.choice := RmtImageTools.Number(this.ui.Query("ImageRotate>SelectedIndex"), 0, 2) + 1
            case "flip": options.choice := RmtImageTools.Number(this.ui.Query("ImageFlip>SelectedIndex"), 0, 1) + 1
            case "replace": options.from := this.ui.Query("ImageFromColor"), options.color := this.ui.Query("ImageToColor")
            case "background": options.color := this.ui.Query("ImageBackground")
            case "watermark":
                options.text := this.ui.Query("ImageWatermark"), options.size := this.ui.Query("ImageFontSize")
                options.opacity := this.ui.Query("ImageOpacity"), options.color := this.ui.Query("ImageWatermarkColor")
                options.position := RmtImageTools.Number(this.ui.Query("ImagePosition>SelectedIndex"), 0, 4) + 1
        }
        return options
    }

    Apply(*) {
        if (this.closed || this.busy || this.EditorOpen())
            return
        if (this.source == "") {
            RmtDialog.Info(GetLang("请先选择图片"), this.title, this.ui.wpfHwnd)
            return
        }
        if (this.mode == "crop" || this.mode == "cutout" || this.mode == "multi") {
            this.EditSelection(this.mode)
            return
        }
        this.busy := true
        try {
            options := this.Options()
            output := RmtImageTools.WorkDir() "\result." options.format
            source := this.kind == "compress" ? this.source : this.Current()
            RmtImageTools.Apply(source, this.mode, options, output)
            if (!this.closed)
                this.ShowResult(output)
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        } finally this.busy := false
    }

    ShowResult(path, addHistory := true) {
        this.result := path
        if (addHistory) {
            this.history.Push(path)
            if (this.kind == "search") {
                this.ClearPointState()
                this.SavePointState()
            }
        }
        this.ui.Update("ImageResult", "Source", path)
        this.ui.Update("BtnImageSave", "IsEnabled", "True")
        this.ui.Update("ImageStatus", "Text", Format(GetLang("原图 {} KB，结果 {} KB"), Round(FileGetSize(this.source) / 1024, 1), Round(FileGetSize(path) / 1024, 1)))
        if (this.IsEditor())
            this.ui.Update("BtnImageUndo", "IsEnabled", this.history.Length > 1 ? "True" : "False")
        this.UpdateSizeFields()
    }

    Undo(*) {
        if (this.closed || this.busy || this.EditorOpen() || this.history.Length <= 1)
            return
        this.history.Pop()
        if (this.kind == "search") {
            this.SearchHistory.Pop()
            this.RestorePointState()
        }
        this.ShowResult(this.Current(), false)
    }

    Reset(*) {
        if (this.closed || this.busy || this.EditorOpen() || this.source == "")
            return
        initial := this.kind == "search" ? this.SearchHistory[1] : ""
        this.LoadSource(this.source)
        if (IsObject(initial)) {
            this.SearchHistory[1] := initial
            this.RestorePointState()
        }
    }

    EditSelection(mode) {
        if (this.closed || this.busy || this.EditorOpen())
            return
        if (this.source == "") {
            RmtDialog.Info(GetLang("请先选择图片"), this.title, this.ui.wpfHwnd)
            return
        }
        try {
            path := RmtImageTools.WorkDir() "\selection.png"
            RmtImageTools.Apply(this.Current(), "convert", {format:"png", quality:80}, path)
            this.editor := ImageProcessGui(mode == "multi")
            this.editor.ToolOnly := mode
            this.editor.ImageSelectAction := ""
            this.editor.OwnerHwnd := this.ui.wpfHwnd
            this.editor.CropAction := ObjBindMethod(this, "OnSelectionApplied")
            if (mode == "multi") {
                this.editor.SureAction := ObjBindMethod(this, "OnPointsApplied")
                this.editor.ShowGui(path, this.SearchPoints, this.SearchSeeds, this.SearchTolerance, this.SearchMode)
                if (this.editor.EditorMode != "multi")
                    this.editor.OnMatchMode("multi")
                this.editor.OnPointTool("seed")
            } else
                this.editor.ShowGui(path)
            if (mode == "crop")
                this.editor.OnCropSectionClick()
            else if (mode == "cutout")
                this.editor.OnEraseSectionClick()
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        }
    }

    OnPointsApplied(points, seeds, tolerance, mode, *) {
        if (this.closed)
            return
        ; 点位修改也进入撤销历史，与对应的图片快照绑定。
        this.history.Push(this.Current())
        this.SearchPoints := points.Clone(), this.SearchSeeds := seeds.Clone()
        this.SearchTolerance := tolerance
        this.SearchMode := points.Length ? "multi" : ""
        this.SavePointState()
        this.ui.Update("ImageStatus", "Text", Format(GetLang("多点找图：{} 个点，容差 {}"), points.Length, tolerance))
        this.ui.Update("BtnImageUndo", "IsEnabled", "True")
    }

    OnSelectionApplied(path, *) {
        if (this.closed)
            return false
        try {
            snapshot := RmtImageTools.WorkDir() "\result.png"
            RmtImageTools.Apply(path, "convert", {format:"png", quality:80}, snapshot)
            this.ShowResult(snapshot)
            return true
        } catch as error {
            RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
            return false
        }
    }

    Save(*) {
        if (this.closed || this.busy || this.EditorOpen() || this.source == "")
            return
        try {
            if (this.kind == "search") {
                path := StoreSearchImage(this.Current())
                action := this.SearchAction
                action(path, this.SearchPoints, this.SearchSeeds, this.SearchTolerance, this.SearchMode)
                this.ui.Update("Window", "Close", "")
                return
            }
            extension := this.kind == "compress" ? "jpg" : ToolImageGui.Formats.Get(this.ui.Query("ImageFormat"), "png")
            quality := extension == "jpg" ? this.ui.Query("ImageQuality") : 80
            exported := RmtImageTools.WorkDir() "\export." extension
            RmtImageTools.Apply(this.kind == "compress" ? this.source : this.Current(), "convert", {format:extension, quality:quality}, exported)
            SplitPath(this.source, , &directory, , &name)
            path := FileSelect("S16", directory "\" name "_edited." extension, GetLang("另存为"), StrUpper(extension) " (*." extension ")")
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
        this.closed := true
        if (this._ownerDisabled) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
            this._ownerDisabled := false
        }
        if (this.EditorOpen())
            try this.editor._Close()
        this.ui := ""
    }
}
