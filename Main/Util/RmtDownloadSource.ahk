#Requires AutoHotkey v2.0
#Include DownloadSourceImages.ahk

; 在开始下载前选择来源。返回一个 URL；取消返回空，不启动下载。
class RmtDownloadSource {
    static Choose(message, title, urls, owner := 0, native := false, clickPoint := 0) {
        urls := RmtDownloadUrls(urls)
        if (!urls.Length)
            return ""
        labels := [], used := Map()
        for url in urls {
            name := RmtDownloadSourceName(url)
            used[name] := used.Get(name, 0) + 1
            label := name " " (native ? "下载" : GetLang("下载"))
            labels.Push(label (used[name] > 1 ? " (" used[name] ")" : ""))
        }
        labels.Push(native ? "取消" : GetLang("取消"))
        if (native) {
            try index := StandaloneXaml.Choose(message, title, labels)
            catch as err {
                RuntimeXamlFailure(err)
                index := this.NativeChoose(message, title, labels, urls)
            }
        } else
            index := RmtDialog.Choose(message, title, labels, owner, urls, 0, clickPoint)
        return index > 0 && index <= urls.Length ? urls[index] : ""
    }

    static ContentXaml(url, primary := true) {
        return '<StackPanel Orientation="Horizontal" VerticalAlignment="Center">' RmtExtensionCatalog.SourceLogoXaml(url)
            . '<Grid Margin="5,0,0,0">' RmtMonitorIcons.Xaml("download", 16) '</Grid>'
            . '</StackPanel>'
    }

    static ButtonStyle(key := "") {
        return '<Style' (key != "" ? ' x:Key="' key '"' : '') ' TargetType="Button">'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    ; 运行环境尚未就绪时不能加载 XAML，保留同样的来源按钮与取消操作。
    static NativeChoose(message, title, labels, sourceUrls := 0) {
        window := Gui("+AlwaysOnTop -MinimizeBox -MaximizeBox", title)
        RuntimeSetIcon(window)
        RuntimePromptLog(RMT_LV_WARN, "WPF 不可用，显示 AHK 提示窗 " title)
        window.SetFont("s10", "Microsoft YaHei")
        window.MarginX := 18, window.MarginY := 16
        window.AddText("w460", message)
        result := {index: 0, done: false}
        bitmaps := []
        for index, label in labels {
            source := IsObject(sourceUrls) && index <= sourceUrls.Length
            width := source ? 58 : 64
            button := window.AddButton("w" width " h32 " (index == 1 ? "xm y+16" : Mod(index - 1, 3) == 0 ? "xm y+8" : "x+8 yp"), label)
            if (source) {
                bitmap := this.NativeImage(sourceUrls[index])
                if (bitmap) {
                    button.Opt("+0x80") ; BS_BITMAP；保留窗口文字，供辅助功能识别渠道。
                    SendMessage(0xF7, 0, bitmap, button) ; BM_SETIMAGE / IMAGE_BITMAP
                    bitmaps.Push(bitmap)
                } else
                    button.Move(, , 145)
            }
            button.OnEvent("Click", this.NativeFinish.Bind(this, result, index))
        }
        window.OnEvent("Close", (*) => result.done := true)
        window.OnEvent("Escape", (*) => result.done := true)
        window.Show("AutoSize Center")
        try {
            while (!result.done)
                Sleep(30)
            RuntimePromptLog(RMT_LV_INFO, title " 用户选择 " (result.index ? labels[result.index] : "关闭"))
            return result.index
        } finally {
            window.Destroy()
            for bitmap in bitmaps
                DllCall("DeleteObject", "Ptr", bitmap)
        }
    }

    static NativeImage(url) {
        data := RmtDownloadSourceImageData(RmtDownloadSourceName(url))
        if (data == "")
            return 0
        try {
            dir := RmtPaths.Cache("DownloadSourceIcons")
            DirCreate(dir)
            path := RmtPaths.Join(dir, StrReplace(RmtDownloadSourceName(url), " ", "") "-20261203.png")
            if (!FileExist(path)) {
                size := 0
                if (!DllCall("Crypt32\CryptStringToBinaryW", "Str", data, "UInt", StrLen(data), "UInt", 1,
                    "Ptr", 0, "UInt*", &size, "Ptr", 0, "Ptr", 0))
                    return 0
                bytes := Buffer(size)
                if (!DllCall("Crypt32\CryptStringToBinaryW", "Str", data, "UInt", StrLen(data), "UInt", 1,
                    "Ptr", bytes, "UInt*", &size, "Ptr", 0, "Ptr", 0))
                    return 0
                file := FileOpen(path, "w")
                file.RawWrite(bytes, size)
                file.Close()
            }
            return LoadPicture(path, "w42 h22")
        }
        return 0
    }

    static NativeFinish(result, index, *) {
        result.index := index, result.done := true
    }
}
