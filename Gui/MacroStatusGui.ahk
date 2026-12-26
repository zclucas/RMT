#Requires AutoHotkey v2.0

; 独立状态球：状态与托盘共用，位置与大小仅在应用设置时更新。
class MacroStatusGui {
    static ui := ""
    static config := ""
    static lastState := ""
    static collapsePoint := ""
    static Anchors := ["左上", "左中", "左下", "中上", "中心", "中下", "右上", "右中", "右下"]

    static ApplySettings() {
        config := Map()
        for key in MacroStatusSettings.Defaults()
            config[key] := MacroStatusSettings.Normalize(key, MainSoftData.%key%)
        this.config := config
        this.Close()
        this.Refresh()
    }

    ; 相对坐标将浮窗与主屏幕的同名锚点对齐，再叠加偏移。
    static Position(config, width, height, screenWidth, screenHeight) {
        x := config["StatusFloatX"], y := config["StatusFloatY"]
        if (config["StatusFloatMode"] == 1) {
            anchor := config["StatusFloatAnchor"] - 1
            x += Round((screenWidth - width) * (anchor // 3) / 2)
            y += Round((screenHeight - height) * Mod(anchor, 3) / 2)
        }
        return {x: x, y: y}
    }

    static Refresh(state := "") {
        if (!IsObject(this.config)) {
            this.ApplySettings()
            return
        }
        if (!MySoftData.CMDTip || !MainSoftData.MacroMonitorCollapsed) {
            this.Close()
            return
        }
        if (state == "")
            state := GetMacroUiState()
        if (!IsObject(this.ui)) {
            this._Open(state)
            return
        }
        if (state == this.lastState)
            return
        this.lastState := state
        this.ui.Update("MacroMonitorIcon", "Source", RmtPaths.ImageSource(MacroMonitorIconPath(state)))
        this.ui.Update("StatusBall", "ToolTip", this.StateLabel(state))
    }

    static StateLabel(state) {
        labels := Map("idle", "就绪", "running", "运行中", "pause", "暂停中", "sleep", "休眠中")
        return GetLang(labels[state])
    }

    static _Open(state) {
        size := this.config["StatusFloatSize"], extent := size + 16
        ; L4 浮层底：优先抬升面，回退标题铬色
        bg := AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Win_ElevatedBg")
        if (bg == "" || bg == "#00000000")
            bg := MainSoftData.UIPanelTitleBg
        UIMacroScreen.PrimarySize(&sw, &sh)
        dpi := UIMacroScreen.DpiAt(0, 0) / 96
        pos := this.Position(this.config, Round(extent * dpi), Round(extent * dpi), sw, sh)
        if (IsObject(this.collapsePoint)) {
            dpi := UIMacroScreen.DpiAt(this.collapsePoint.x, this.collapsePoint.y) / 96
            pos := {x: Round(this.collapsePoint.x - extent * dpi / 2), y: Round(this.collapsePoint.y - extent * dpi / 2)}
        }
        xaml := '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" '
            . 'xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="RMT Status" '
            . 'Width="' extent '" Height="' extent '" WindowStyle="None" ResizeMode="NoResize" '
            . 'AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" '
            . 'Topmost="True" ShowActivated="False" Focusable="False" Tag="BallNoActivate' (MainSoftData.MonitorHideFromRemote ? " RmtExcludeFromCapture" : "") '" UseLayoutRounding="True" SnapsToDevicePixels="True" '
            . 'WindowStartupLocation="Manual" Left="' pos.x / dpi '" Top="' pos.y / dpi '">'
            . '<Grid Background="Transparent"><Border Name="StatusBall" Margin="8" '
            . 'CornerRadius="' size / 2 '" Background="' EscapeXamlXml(bg) '" '
            . 'ToolTip="' EscapeXamlXml(this.StateLabel(state)) '">'
            . '<Border.Effect><DropShadowEffect Color="#000000" BlurRadius="12" ShadowDepth="1" Opacity="0.42"/></Border.Effect>'
            . '</Border><Grid IsHitTestVisible="False">' MacroStatusIconXaml(state, Round(size * 0.72))
            . '</Grid></Grid></Window>'
        ui := XAMLHost(xaml)
        this.ui := ui
        this.lastState := state
        ui.OnEvent("Window", "LoadedHwnd", (args*) => this._OnLoaded(ui))
        ui.OnEvent("Window", "Closing", (args*) => this._OnClosing(ui))
        ui.OnEvent("StatusBall", "BallDrag", (state, *) => this._OnGesture(ui, state))
        ui.asyncCreate := true
        try ui.Show()
        catch {
            this.Close()
            throw
        }
    }

    static _OnLoaded(ui) {
        if (this.ui != ui || !ui.wpfHwnd)
            return
        if (IsObject(this.collapsePoint)) {
            pos := MonitorFloatCenterAt(ui, this.collapsePoint)
            for key, value in Map("StatusFloatMode", 2, "StatusFloatX", pos.x, "StatusFloatY", pos.y) {
                this.config[key] := value
                MainSoftData.%key% := value
                CfgWrite(value, SettingFile, SettingSection, key)
            }
            this.collapsePoint := ""
            return
        }
        rect := UIMacroScreen.Rect(ui.wpfHwnd)
        UIMacroScreen.PrimarySize(&sw, &sh)
        pos := this.Position(this.config, rect["right"] - rect["left"], rect["bottom"] - rect["top"], sw, sh)
        UIMacroScreen.Move(ui.wpfHwnd, pos.x, pos.y)
    }

    static _OnClosing(ui) {
        if (this.ui == ui)
            this.ui := ""
    }

    ; 主题切换后同步球的底色。球在建窗时把颜色写成实色（窗口未注入主题资源时
    ; DynamicResource 会解析成空，Border 就不参与命中测试），所以切主题必须显式刷。
    static ApplyThemeColors() {
        if (!IsObject(this.ui) || !this.ui.HasProp("wpfHwnd") || !this.ui.wpfHwnd)
            return
        bg := ""
        try bg := AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Win_ElevatedBg")
        if (bg == "" || bg == "#00000000")
            bg := (IsObject(MainSoftData) && MainSoftData.HasProp("UIPanelTitleBg")) ? MainSoftData.UIPanelTitleBg : ""
        if (bg == "")
            return
        try this.ui.Update("StatusBall", "Background", bg)
    }

    static _OnGesture(ui, state) {
        if (this.ui != ui)
            return
        gesture := state.Get("BallDrag", "")
        if (gesture == "click") {
            SetMacroMonitorCollapsed(false)
        } else if (SubStr(gesture, 1, 5) == "move|") {
            coords := StrSplit(SubStr(gesture, 6), ",")
            if (coords.Length != 2 || !IsInteger(coords[1]) || !IsInteger(coords[2]))
                return
            rect := UIMacroScreen.Rect(ui.wpfHwnd)
            UIMacroScreen.PrimarySize(&sw, &sh)
            base := this.config.Clone()
            base["StatusFloatX"] := 0, base["StatusFloatY"] := 0
            origin := this.Position(base, rect["right"] - rect["left"], rect["bottom"] - rect["top"], sw, sh)
            for key, value in Map("StatusFloatX", Integer(coords[1]) - origin.x, "StatusFloatY", Integer(coords[2]) - origin.y) {
                this.config[key] := value
                MainSoftData.%key% := value
                CfgWrite(value, SettingFile, SettingSection, key)
            }
            SyncMonitorButtons()
        }
    }

    static Close() {
        if (IsObject(this.ui))
            this.ui.Update("Window", "Close", "")
        this.ui := ""
        this.lastState := ""
    }
}

; 开启「远程隐藏」时用系统级截屏排除；关闭时窗口对远程可见，但会被搜图截到。
MonitorCaptureTag() {
    return MainSoftData.MonitorHideFromRemote ? 'Tag="RmtExcludeFromCapture" ' : ""
}

; 设置切换后立即作用于已打开的监视器与状态球。
ApplyMonitorCaptureMode() {
    hide := !!MainSoftData.MonitorHideFromRemote
    for ui in [(IsSet(MyCMDTipGui) && IsObject(MyCMDTipGui)) ? MyCMDTipGui.ui : "", MacroStatusGui.ui] {
        if (!IsObject(ui) || !ui.HasProp("wpfHwnd") || !ui.wpfHwnd)
            continue
        try ui.Update("Window", "ExcludeFromCapture", hide ? "True" : "False")
    }
}

; 查询控件的物理屏幕中心，供两个监视器共用同一个切换锚点。
MonitorFloatScreenPoint(ui, name) {
    if (!IsObject(ui) || !ui.wpfHwnd)
        return ""
    coords := StrSplit(ui.Query(name ">ScreenCenter"), ",")
    if (coords.Length != 2 || !IsNumber(coords[1]) || !IsNumber(coords[2]))
        return ""
    return {x: Round(coords[1]), y: Round(coords[2])}
}

MonitorFloatCenterAt(ui, point) {
    rect := UIMacroScreen.Rect(ui.wpfHwnd)
    pos := {x: Round(point.x - (rect["right"] - rect["left"]) / 2),
        y: Round(point.y - (rect["bottom"] - rect["top"]) / 2)}
    UIMacroScreen.Move(ui.wpfHwnd, pos.x, pos.y)
    return pos
}

; 现有图标上叠加小窗标记，不改动托盘与状态图标素材。
FloatingWindowIconXaml(path, size := 32, name := "BallIcon") {
    badge := Max(10, Round(size * 0.44))
    return '<Grid Width="' size '" Height="' size '" HorizontalAlignment="Center" VerticalAlignment="Center">'
        . '<Image Name="' name '" Source="' EscapeXamlXml(RmtPaths.ImageSource(path)) '" Stretch="Uniform"/>'
        . '<Border Width="' badge '" Height="' badge '" HorizontalAlignment="Right" VerticalAlignment="Bottom" '
        . 'CornerRadius="3" Background="{DynamicResource Accent}" BorderBrush="{DynamicResource ActionText}" BorderThickness="1" IsHitTestVisible="False">'
        . '<TextBlock Text="&#xE737;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' Max(7, badge - 4) '" '
        . 'Foreground="{DynamicResource ActionText}" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></Grid>'
}

MonitorBallXaml(title, name, label, size, left, top, icon) {
    extent := size + 16
    return '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" '
        . 'Title="' title '" Width="' extent '" Height="' extent '" WindowStyle="None" ResizeMode="NoResize" '
        . 'AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" Topmost="True" ShowActivated="False" Focusable="False" Tag="BallNoActivate RmtExcludeFromCapture" '
        . 'WindowStartupLocation="Manual" Left="' left '" Top="' top '">'
        . '<Grid Background="Transparent"><Border Name="' name '" Margin="8" CornerRadius="' size / 2 '" '
        . 'Background="' EscapeXamlXml(MainSoftData.UIPanelTitleBg) '" ToolTip="' EscapeXamlXml(label) '">'
        . '<Border.Effect><DropShadowEffect Color="#000000" BlurRadius="12" ShadowDepth="1" Opacity="0.42"/></Border.Effect>'
        . '</Border><Grid IsHitTestVisible="False">' icon '</Grid></Grid></Window>'
}

; 监视器直接使用带圆形角标的兔子图标，与托盘状态图标保持一致。
VariableMonitorIconXaml(size := 40) {
    return MonitorFloatIconXaml(RmtPaths.Image("Soft\rabbitVariable.png"), size, "VariableMonitorIcon")
}

MacroStatusIconXaml(state, size) {
    return MonitorFloatIconXaml(MacroMonitorIconPath(state), size, "MacroMonitorIcon")
}

MacroMonitorIconPath(state) {
    ; WPF 默认读取 ICO 的 16px 帧，悬浮球直接使用对应的 256px PNG。
    static icons := Map("idle", "rabbitMacro.png", "running", "rabbitRunning.png", "pause", "rabbitPause.png", "sleep", "rabbitSleep.png")
    return RmtPaths.Image("Soft\" icons[state])
}

MonitorFloatIconXaml(path, size, name) {
    return '<Image Name="' name '" Source="' EscapeXamlXml(RmtPaths.ImageSource(path)) '" Width="' size '" Height="' size '" '
        . 'HorizontalAlignment="Center" VerticalAlignment="Center" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>'
}
