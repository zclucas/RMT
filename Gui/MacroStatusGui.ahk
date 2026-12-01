#Requires AutoHotkey v2.0

; 独立状态球：状态与托盘共用，位置与大小仅在应用设置时更新。
class MacroStatusGui {
    static ui := ""
    static config := ""
    static lastState := ""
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
        this.ui.Update("StatusIcon", "Source", GetMacroUiIconPath(state))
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
        xaml := '<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" '
            . 'xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="RMT Status" '
            . 'Width="' extent '" Height="' extent '" WindowStyle="None" ResizeMode="NoResize" '
            . 'AllowsTransparency="True" Background="Transparent" ShowInTaskbar="False" '
            . 'Topmost="True" ShowActivated="False" Focusable="False" Tag="BallNoActivate" '
            . 'WindowStartupLocation="Manual" Left="' pos.x / dpi '" Top="' pos.y / dpi '">'
            . '<Grid Background="Transparent"><Border Name="StatusBall" Margin="8" '
            . 'CornerRadius="' size / 2 '" Background="' EscapeXamlXml(bg) '" '
            . 'ToolTip="' EscapeXamlXml(this.StateLabel(state)) '">'
            . '<Border.Effect><DropShadowEffect Color="#000000" BlurRadius="12" ShadowDepth="1" Opacity="0.42"/></Border.Effect>'
            . '<Image Name="StatusIcon" Source="' EscapeXamlXml(GetMacroUiIconPath(state)) '" '
            . 'Width="' Round(size * 0.6) '" Height="' Round(size * 0.6) '" '
            . 'HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border></Grid></Window>'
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

; 沿用 rabit 轮廓，变量标记使用不透明实线与深色描边，保证小尺寸可辨。
VariableMonitorIconXaml(size := 40) {
    mark := "M8,2 C4,2 5,6 4,8 L2,11 L4,14 C5,16 4,20 8,20 "
        . "M12,7 L19,15 M19,7 L12,15 "
        . "M23,2 C27,2 26,6 27,8 L29,11 L27,14 C26,16 27,20 23,20"
    return '<Viewbox Width="' size '" Height="' size '" HorizontalAlignment="Center" VerticalAlignment="Center">'
        . '<Grid Width="48" Height="48"><Image Name="VariableRabbit" Source="' EscapeXamlXml(A_WorkingDir "\Images\Soft\rabit.ico") '" Width="42" Height="42" HorizontalAlignment="Left" VerticalAlignment="Top"/>'
        . '<Grid Width="32" Height="22" HorizontalAlignment="Right" VerticalAlignment="Bottom" IsHitTestVisible="False">'
        . '<Path Data="' mark '" Stroke="#FF102000" StrokeThickness="5.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
        . '<Path Name="VariableBadge" Tag="{}{x}" Data="' mark '" Stroke="#FF00F020" StrokeThickness="3.2" Opacity="1" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
        . '</Grid></Grid></Viewbox>'
}
