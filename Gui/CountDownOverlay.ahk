#Requires AutoHotkey v2.0

; 浮层和到时宏由主进程管理，Worker 只发送 CD 请求并接收 CC 完成通知。
global XamlCountDownWindows := Map()
global XamlCountDownCancelled := Map()

StartXamlCountDown(token, total, x, y, done, workerPid := 0, name := "", options := "") {
    global XamlCountDownWindows, XamlCountDownCancelled
    if (XamlCountDownCancelled.Has(token)) {
        XamlCountDownCancelled.Delete(token)
        done.Call()
        return
    }
    posKey := CountDownPosKey(x, y)
    previous := []
    for id, overlay in XamlCountDownWindows
        if (overlay.posKey == posKey || (name != "" && overlay.name == name))
            previous.Push(overlay)
    for overlay in previous
        overlay.Close()
    display := options == "" ? {Mode: "数字显示", Macro: ""} : JSON.parse(options, , false)
    overlay := XamlCountDownOverlay(token, posKey, total, x, y, done, name, display)
    overlay.workerPid := workerPid
    XamlCountDownWindows[token] := overlay
    try overlay.Show()
    catch {
        overlay.Close()
        throw
    }
    PetHost.Signal("Alert2")
}

CloseXamlCountDownForWorker(pid) {
    global XamlCountDownWindows
    if (!pid)
        return
    overlays := []
    for token, overlay in XamlCountDownWindows
        if (overlay.workerPid == pid)
            overlays.Push(overlay)
    for overlay in overlays
        overlay.Close()
}

CloseXamlCountDowns(posKey, name := "") {
    overlays := []
    for _, overlay in XamlCountDownWindows {
        if (name != "" ? overlay.name == name : (posKey == "" || overlay.posKey == posKey))
            overlays.Push(overlay)
    }
    for overlay in overlays
        overlay.Close()
}

CloseXamlCountDown(token) {
    global XamlCountDownWindows, XamlCountDownCancelled
    if (XamlCountDownWindows.Has(token))
        XamlCountDownWindows[token].Close()
    else {
        ; start 与 stop 可能在建窗期间相遇，取消后不得迟到重开。
        XamlCountDownCancelled[token] := true
        SetTimer(() => ForgetXamlCountDownCancellation(token), -30000)
    }
}

ForgetXamlCountDownCancellation(token) {
    global XamlCountDownCancelled
    if (XamlCountDownCancelled.Has(token))
        XamlCountDownCancelled.Delete(token)
}

CountDownStyleFontSize() {
    global MainSoftData
    v := 15
    try {
        if (IsSet(MainSoftData) && MainSoftData.HasProp("CountDownFontSize") && IsNumber(MainSoftData.CountDownFontSize))
            v := Integer(MainSoftData.CountDownFontSize)
    }
    if (v < 8)
        v := 8
    if (v > 72)
        v := 72
    return v
}

CountDownEnsureTheme() {
    static ready := false
    if (ready)
        return
    try {
        if (IsSet(MainSoftData) && IsObject(MainSoftData.ThemeColors) && MainSoftData.ThemeColors.Count > 0) {
            AppThemeUtil.ApplyToRuntime(MainSoftData.ThemeColors)
            ready := true
            return
        }
        AppThemeUtil.LoadFromToml()
        ready := true
    }
}

CountDownThemeRgb(kind) {
    CountDownEnsureTheme()
    def := (kind == "text") ? "1A1A1A" : "F0F0F0"
    try {
        v := (kind == "text") ? MainSoftData.CMDFontColor : MainSoftData.CMDBGColor
        v := StrUpper(StrReplace(Trim(String(v)), "#", ""))
        if (StrLen(v) == 8)
            v := SubStr(v, 3)
        if (RegExMatch(v, "^[0-9A-F]{6}$"))
            return v
    }
    return def
}

GetCountdownStyleKey() {
    value := "智能"
    try value := MainSoftData.CountDownStyle
    return RuntimeChoice.Key("CountDownStyle", value)
}

CountDownPadEnabled() {
    global MainSoftData
    try {
        if (IsSet(MainSoftData) && MainSoftData.HasProp("CountDownPadZero"))
            return !!MainSoftData.CountDownPadZero
    }
    return true
}

CountDownPart(n, pad) {
    n := Integer(n)
    return pad ? Format("{:02}", n) : String(n)
}

CountDownFormatMode(sec) {
    sec := Integer(sec)
    if (sec < 0)
        sec := 0
    switch GetCountdownStyleKey() {
        case "时分秒":
            return "hhmmss"
        case "秒":
            return "ss"
        default:
            if (sec >= 3600)
                return "hhmmss"
            if (sec >= 60)
                return "mmss"
            return "ss"
    }
}

CountDownFormatText(sec, mode := "") {
    sec := Integer(sec)
    if (sec < 0)
        sec := 0
    if (mode == "")
        mode := CountDownFormatMode(sec)
    if (mode == "ss")
        return String(sec)
    pad := CountDownPadEnabled()
    if (mode == "ddhhmmss") {
        d := Floor(sec / 86400)
        h := Floor(Mod(sec, 86400) / 3600)
        m := Floor(Mod(sec, 3600) / 60)
        s := Mod(sec, 60)
        return CountDownPart(d, pad) ":" CountDownPart(h, pad) ":" CountDownPart(m, pad) ":" CountDownPart(s, pad)
    }
    if (mode == "hhmmss")
        return CountDownPart(Floor(sec / 3600), pad) ":" CountDownPart(Floor(Mod(sec, 3600) / 60), pad) ":" CountDownPart(Mod(sec, 60), pad)
    if (mode == "mmss")
        return CountDownPart(Floor(sec / 60), pad) ":" CountDownPart(Mod(sec, 60), pad)
    return String(sec)
}

class XamlCountDownOverlay {
    __New(token, posKey, total, x, y, done, name, display) {
        this.token := token
        this.posKey := posKey
        this.total := total
        this.x := x, this.y := y
        this.done := done
        this.name := name
        this.display := display
        this.closed := false
        this.ui := ""
        this.timer := ObjBindMethod(this, "Tick")
        this.deadline := DllCall("GetTickCount64", "uint64") + total * 1000
    }

    Show() {
        title := CountDownWinTitle(this.posKey)
        textColor := CountDownThemeRgb("text"), bg := CountDownThemeRgb("bg")
        fontSize := CountDownStyleFontSize()
        backgroundAlpha := MainSoftData.CountDownShowBackground ? MainSoftData.CountDownBackgroundAlpha / 100 : 0
        background := Format("#{:02X}", Round(255 * backgroundAlpha)) bg
        borderBrush := Format("#{:02X}", Round(0x66 * backgroundAlpha)) textColor
        border := MainSoftData.CountDownShowBackground ? "1" : "0"
        caption := ""
        if (MainSoftData.CountDownShowName && this.name != "") {
            name := EscapeXamlXml("{}" RegExReplace(this.name, "[\x00-\x1F]", " "))
            caption := '<TextBlock Text="' name '" Foreground="#' textColor '" FontSize="' Max(8, Round(fontSize * 0.8)) '"'
                . ' MaxWidth="360" TextTrimming="CharacterEllipsis" HorizontalAlignment="Left" Margin="0,0,0,2"/>'
        }
        switch this.display.Mode {
            case "饼图显示":
                this.pieSize := Max(24, Round(fontSize * 2.4))
                content := '<Canvas Width="' this.pieSize '" Height="' this.pieSize '" HorizontalAlignment="Center">'
                    . '<Ellipse Width="' this.pieSize '" Height="' this.pieSize '" Fill="#33' textColor '"/>'
                    . '<Path x:Name="CountDownPie" Fill="#' textColor '" Data="' this.PieGeometry(1) '"/></Canvas>'
            case "剩余时间条":
                content := '<ProgressBar x:Name="CountDownProgress" Width="' Max(90, fontSize * 6) '" Height="' Max(8, Round(fontSize * 0.55)) '"'
                    . ' Minimum="0" Maximum="1000" Value="1000" Foreground="#' textColor '" Background="#33' textColor '"/>'
            default:
                content := '<TextBlock x:Name="CountDownText" Text="' CountDownFormatText(this.total) '" FontFamily="Consolas" FontSize="' fontSize '"'
                    . ' Foreground="#' textColor '" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
        }
        xaml := '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
            . ' Title="' title '" SizeToContent="WidthAndHeight" Left="' PhysToDip(this.x) '" Top="' PhysToDip(this.y) '"'
            . ' WindowStartupLocation="Manual" WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True" Background="Transparent"'
            . ' Topmost="True" ShowInTaskbar="False" ShowActivated="False" Focusable="False">'
            . '<Border Background="' background '" CornerRadius="4" Padding="6,2" BorderBrush="' borderBrush '" BorderThickness="' border '">'
            . '<StackPanel>' caption content '</StackPanel></Border></Window>'
        this.ui := XAMLHost(xaml)
        this.ui.skipFontScale := true
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnLoaded"))
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnClosing"))
        this.ui.Show()
        SetTimer(this.timer, 100)
    }

    OnLoaded(*) {
        if (this.closed) {
            try this.ui.Update("Window", "Close", "")
            return
        }
        hwnd := this.ui.wpfHwnd
        if (hwnd) {
            WinSetExStyle("+0x080000A0", "ahk_id " hwnd) ; 不激活、工具窗、鼠标穿透
            DllCall("SetWindowPos", "ptr", hwnd, "ptr", -1, "int", this.x, "int", this.y, "int", 0, "int", 0, "uint", 0x11)
        }
        this.Tick()
    }

    Tick(*) {
        if (this.closed)
            return
        remaining := this.deadline - DllCall("GetTickCount64", "uint64")
        if (remaining <= 0) {
            this.Close(true, true)
            return
        }
        fraction := Min(1, remaining / (this.total * 1000))
        switch this.display.Mode {
            case "饼图显示":
                this.ui.Update("CountDownPie", "Data", this.PieGeometry(fraction))
            case "剩余时间条":
                this.ui.Update("CountDownProgress", "Value", Round(fraction * 1000))
            default:
                seconds := Ceil(remaining / 1000)
                if (!this.HasProp("lastSecond") || this.lastSecond != seconds) {
                    this.lastSecond := seconds
                    this.ui.Update("CountDownText", "Text", CountDownFormatText(seconds))
                }
        }
    }

    PieGeometry(fraction) {
        radius := this.pieSize / 2
        if (fraction >= 1)
            return Format("M{},0 A{},{},0,0,1,{},{} A{},{},0,0,1,{},0 Z",
                radius, radius, radius, radius, this.pieSize, radius, radius, radius)
        ; 从十二点钟方向顺时针移除已用时间，把剩余扇区画到十二点钟方向。
        angle := (1 - fraction) * 6.283185307179586
        startX := radius * (1 + Sin(angle))
        startY := radius * (1 - Cos(angle))
        return Format("M{1},{1} L{3:.4f},{4:.4f} A{1},{1},0,{2},1,{1},0 Z",
            radius, fraction > 0.5 ? 1 : 0, startX, startY)
    }

    OnClosing(*) {
        this.Close(false)
    }

    Close(closeWindow := true, expired := false) {
        global XamlCountDownWindows
        wasCritical := A_IsCritical
        Critical("On")
        alreadyClosed := this.closed
        this.closed := true
        Critical(wasCritical)
        if (alreadyClosed)
            return
        SetTimer(this.timer, 0)
        if (closeWindow && IsObject(this.ui))
            try this.ui.Update("Window", "Close", "")
        if (XamlCountDownWindows.Has(this.token))
            XamlCountDownWindows.Delete(this.token)
        if (expired && this.display.Macro != "") {
            table := {ID: this.display.TableID}
            item := {ID: this.display.ItemID, PostMacro: this.display.Macro}
            SetTimer(RunMacroHook.Bind(table, item, "post", true), -1)
        }
        this.done.Call()
    }
}
