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
        this.ui.Update("MacroMonitorScreen", "Background", MacroMonitorStateColor(state))
        for badgeState in ["idle", "running", "pause", "sleep"]
            this.ui.Update("MacroState_" badgeState, "Visibility", state == badgeState ? "Visible" : "Collapsed")
        this.ui.Update("StatusBall", "ToolTip", this.StateLabel(state))
    }

    static StateLabel(state) {
        labels := Map("idle", "就绪", "running", "运行中", "pause", "暂停中", "sleep", "休眠中")
        return GetLang(labels[state])
    }

    static _Open(state) {
        size := this.config["StatusFloatSize"], extent := size + 16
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
            . 'Topmost="True" ShowActivated="False" Focusable="False" Tag="BallNoActivate" UseLayoutRounding="True" SnapsToDevicePixels="True" '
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
        . '<Image Name="' name '" Source="' EscapeXamlXml(path) '" Stretch="Uniform"/>'
        . '<Border Width="' badge '" Height="' badge '" HorizontalAlignment="Right" VerticalAlignment="Bottom" '
        . 'CornerRadius="3" Background="#FF0078D7" BorderBrush="White" BorderThickness="1" IsHitTestVisible="False">'
        . '<TextBlock Text="&#xE737;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' Max(7, badge - 4) '" '
        . 'Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></Grid>'
}

; 两个监视器浮窗共用兔子、屏幕外框与描边；屏幕内的图形区分用途。
VariableMonitorIconXaml(size := 40) {
    return MonitorFloatIconXaml("variable", size)
}

MacroStatusIconXaml(state, size) {
    return MonitorFloatIconXaml("macro", size, state)
}

MacroMonitorStateColor(state) {
    static colors := Map("idle", "#FF2478B8", "running", "#FF248544", "pause", "#FF9B6515", "sleep", "#FF596477")
    return colors[state]
}

MonitorFloatIconXaml(kind, size, state := "idle") {
    isMacro := kind == "macro"
    prefix := isMacro ? "Macro" : "Variable"
    xaml := '<Viewbox Width="' size '" Height="' size '" HorizontalAlignment="Center" VerticalAlignment="Center">'
        . '<Grid Width="52" Height="52">'
        . '<Image Name="' prefix 'Rabbit" Source="' EscapeXamlXml(A_WorkingDir "\Images\Soft\rabit.ico") '" '
        . 'Width="44" Height="44" HorizontalAlignment="Left" VerticalAlignment="Top" Stretch="Uniform" RenderOptions.BitmapScalingMode="HighQuality"/>'
        . '<Grid Width="30" Height="26" HorizontalAlignment="Right" VerticalAlignment="Bottom" IsHitTestVisible="False">'
        . '<Path Data="M11,20 L19,20 L20,24 L10,24 Z" Fill="#FFFAFCFF" Stroke="#FF20242A" StrokeThickness="1.8" StrokeLineJoin="Round"/>'
        . '<Border Background="#FFFAFCFF" BorderBrush="#FF20242A" BorderThickness="1.8" CornerRadius="3" Margin="0,0,0,5" Padding="2">'
        . '<Border Name="' prefix 'MonitorScreen" Background="' (isMacro ? MacroMonitorStateColor(state) : "#FF248544") '" CornerRadius="1">'
        . '<Grid Width="22" Height="15">'
    if (isMacro) {
        ; 固定的运行轨迹表示宏监视器；右下状态标记独立于用途图形。
        xaml .= '<Path Data="M3,9 L6,9 L8,4 L11,12 L14,6 L17,6" Stroke="White" StrokeThickness="1.8" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
    } else {
        xaml .= '<Path Name="VariableBadge" Data="M6,3 L4,3 L4,6 L2,7.5 L4,9 L4,12 L6,12 M16,3 L18,3 L18,6 L20,7.5 L18,9 L18,12 L16,12 M9,5 L13,10 M13,5 L9,10" Stroke="White" StrokeThickness="1.6" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
    }
    xaml .= '</Grid></Border></Border>'
    if (isMacro) {
        glyphs := Map("idle", "M0,0", "running", "M2,1 L7,4 L2,7 Z", "pause", "M2,1 L3,1 L3,7 L2,7 Z M5,1 L6,1 L6,7 L5,7 Z", "sleep", "M6,1 A3,3 0 1 0 7,6 A3,3 0 0 1 6,1 Z")
        for badgeState, path in glyphs {
            xaml .= '<Border Name="MacroState_' badgeState '" Width="12" Height="12" CornerRadius="6" Background="' MacroMonitorStateColor(badgeState) '" BorderBrush="#FFFAFCFF" BorderThickness="1" '
                . 'HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="' (badgeState == state ? "Visible" : "Collapsed") '">'
                . '<Viewbox Width="8" Height="8"><Canvas Width="8" Height="8"><Path Data="' path '" Fill="White"/></Canvas></Viewbox></Border>'
        }
    }
    return xaml '</Grid></Grid></Viewbox>'
}
