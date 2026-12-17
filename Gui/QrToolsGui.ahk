#Requires AutoHotkey v2.0

; 复用发行包内的 ZXing，内容经 UTF-8 文件传递，不拼进 shell 命令。
class RmtQrTools {
    static Exe() {
        static exePath := ""
        if (exePath != "" && this._IsPeImage(exePath))
            return exePath
        dir := RmtPaths.ToolDir("RMT_SupportQr")
        DirCreate(dir)
        destExe := RmtPaths.Join(dir, "QrDecode.exe")
        destDll := RmtPaths.Join(dir, "zxing.dll")
        ; 行首必须是 FileInstall。写成 try FileInstall 时 Ahk2Exe 不收录，
        ; 编译版会先把目标截成 0 字节，再启动它就会弹出“此应用无法在你的电脑上运行”。
        try {
            FileInstall("Plugins\SupportQr\QrDecode.exe", destExe, 1)
        }
        try {
            FileInstall("Plugins\SupportQr\zxing.dll", destDll, 1)
        }
        exe := RmtPaths.Bundled(destExe, "Plugins\SupportQr\QrDecode.exe")
        if (exe == destExe)
            RmtPaths.Bundled(destDll, "Plugins\SupportQr\zxing.dll")
        if (this._IsPeImage(exe))
            exePath := exe
        else
            throw Error(GetLang("二维码工具缺失，请执行文件校验。"))
        return exePath
    }

    static _IsPeImage(path) {
        if (!RmtPaths.HasData(path))
            return false
        try {
            f := FileOpen(path, "r")
            if (!IsObject(f))
                return false
            sig := f.Read(2)
            f.Close()
            return sig == "MZ"
        }
        return false
    }

    static WorkDir() {
        static serial := 0
        serial += 1
        dir := RmtPaths.Cache("QrTools\" DllCall("GetCurrentProcessId") "-" A_TickCount "-" serial)
        DirCreate(dir)
        return dir
    }

    static Generate(text, dir) {
        if (Trim(text) == "")
            throw ValueError(GetLang("二维码内容不能为空"))
        input := RmtPaths.Join(dir, "content.txt"), output := RmtPaths.Join(dir, "code.png")
        FileOpen(input, "w", "UTF-8-RAW").Write(text)
        try code := RunWait('"' this.Exe() '" --encode "' input '" "' output '"', , "Hide")
        finally {
            try FileDelete(input)
        }
        if (code != 0 || !FileExist(output))
            throw Error(GetLang("二维码生成失败，内容可能过长。"))
        return output
    }

    static Decode(path, dir) {
        output := RmtPaths.Join(dir, "decoded.txt")
        code := RunWait('"' this.Exe() '" --decode "' path '" "' output '"', , "Hide")
        if (code == 2)
            throw Error(GetLang("未识别到二维码"))
        if (code != 0 || !FileExist(output))
            throw Error(GetLang("二维码识别失败，请检查图片。"))
        try return FileRead(output, "UTF-8")
        finally {
            try FileDelete(output)
        }
    }
}

class ToolQrGui {
    static instances := Map()
    ui := ""
    closed := true
    busy := false
    image := ""
    workDir := ""

    static ShowGui(mode) {
        old := this.instances.Get(mode, "")
        if (IsObject(old) && !old.closed && IsObject(old.ui)) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        inst := ToolQrGui()
        inst.mode := mode
        inst.title := GetLang(mode == "generate" ? "二维码生成" : "二维码识别")
        this.instances[mode] := inst
        inst.Show()
    }

    Show() {
        this.closed := false
        this.workDir := RmtQrTools.WorkDir()
        this.ui := XamlWin.Create(this.title, this.BuildContent(), 720, 600)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        if (this.mode == "generate") {
            this.ui.OnEvent("BtnQrGenerate", "Click", ObjBindMethod(this, "Generate"))
            this.ui.OnEvent("BtnQrSave", "Click", ObjBindMethod(this, "Save"))
        } else {
            this.ui.OnEvent("BtnQrImage", "Click", ObjBindMethod(this, "SelectImage"))
            this.ui.OnEvent("BtnQrClipboard", "Click", ObjBindMethod(this, "ClipboardImage"))
            this.ui.OnEvent("BtnQrCopy", "Click", ObjBindMethod(this, "Copy"))
        }
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        generate := this.mode == "generate"
        body := XAML_Generator("Grid").Margin("14,10,14,14").Rows("Auto", "Auto", "*", "Auto")
        CmdEditorForm.Label(body, generate ? "内容" : "识别结果").Margin("0,0,0,6")
        body.Add("TextBox").Grid_Row(1).Name("QrText").Height(110).AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}").VerticalContentAlignment("Top")
            .ScrollViewer_VerticalScrollBarVisibility("Auto").IsReadOnly(generate ? "False" : "True")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        body.Add("Border").Grid_Row(2).Margin("0,10").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .Background("{DynamicResource InputBg}").Add("Image").Name("QrPreview").Stretch("Uniform").Margin(10)
        footer := body.Add("WrapPanel").Grid_Row(3).HorizontalAlignment("Center")
        if (generate) {
            footer.Add("Button").Name("BtnQrGenerate").Content(GetLang("二维码生成")).MinWidth(110).Height(32).Margin("0,0,10,0")
            footer.Add("Button").Name("BtnQrSave").Content(GetLang("保存 PNG")).MinWidth(100).Height(32).IsEnabled("False")
        } else {
            footer.Add("Button").Name("BtnQrImage").Content(GetLang("选择图片")).MinWidth(100).Height(32).Margin("0,0,10,0")
            footer.Add("Button").Name("BtnQrClipboard").Content(GetLang("剪贴板图片")).MinWidth(120).Height(32).Margin("0,0,10,0")
            footer.Add("Button").Name("BtnQrCopy").Content(GetLang("复制")).MinWidth(80).Height(32).IsEnabled("False")
        }
        body.InjectResources(XamlFluentButtonStyle())
        return body
    }

    Generate(*) {
        if (this.closed || this.busy)
            return
        this.busy := true
        try {
            ; 每次使用新文件，避免 WPF 图片缓存和覆盖已打开文件。
            dir := RmtQrTools.WorkDir()
            path := RmtQrTools.Generate(this.ui.Query("QrText"), dir)
            if (!this.closed) {
                this.image := path
                this.ui.Update("QrPreview", "Source", RmtPaths.ImageSource(path))
                this.ui.Update("BtnQrSave", "IsEnabled", "True")
            }
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        } finally {
            this.busy := false
        }
    }

    SelectImage(*) {
        if (this.closed || this.busy)
            return
        path := FileSelect(1, , GetLang("选择图片"), "Images (*.png; *.jpg; *.jpeg; *.bmp; *.gif)")
        if (path != "")
            this.Decode(path)
    }

    ClipboardImage(*) {
        if (this.closed || this.busy)
            return
        if (!DllCall("IsClipboardFormatAvailable", "UInt", 8) && !DllCall("IsClipboardFormatAvailable", "UInt", 2)) {
            RmtDialog.Info(GetLang("剪贴板中没有图片"), this.title, this.ui.wpfHwnd)
            return
        }
        path := RmtPaths.Join(RmtQrTools.WorkDir(), "clipboard.png")
        try {
            SaveClipToBitmap(path)
            this.Decode(path)
        } catch as error {
            if (!this.closed)
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
        }
    }

    Decode(path) {
        this.busy := true
        try {
            text := RmtQrTools.Decode(path, this.workDir)
            if (!this.closed) {
                this.ui.Update("QrText", "Text", text)
                this.ui.Update("QrPreview", "Source", RmtPaths.ImageSource(path))
                this.ui.Update("BtnQrCopy", "IsEnabled", "True")
            }
        } catch as error {
            if (!this.closed) {
                this.ui.Update("QrText", "Text", "")
                this.ui.Update("BtnQrCopy", "IsEnabled", "False")
                RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
            }
        } finally {
            this.busy := false
        }
    }

    Save(*) {
        if (this.closed || this.image == "")
            return
        path := FileSelect("S16", "QRCode.png", GetLang("保存 PNG"), "PNG (*.png)")
        if (path == "")
            return
        if (!RegExMatch(path, "i)\.png$")) {
            path .= ".png"
            if (FileExist(path) && !RmtDialog.Confirm(GetLang("文件已存在，是否覆盖？"), this.title, this.ui.wpfHwnd))
                return
        }
        try FileCopy(this.image, path, 1)
        catch as error
            RmtDialog.Info(error.Message, this.title, this.ui.wpfHwnd)
    }

    Copy(*) {
        if (!this.closed && IsObject(this.ui))
            SetClipboard(this.ui.Query("QrText"))
    }

    OnWindowClosing(*) {
        this.closed := true
        this.ui := ""
    }
}
