
; 录制和调试浮窗共用外框、拖动柄和按钮样式。
class MacroFloatingBar {
    static Frame(title, &row) {
        win := XAML_Generator("Window")
            .SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
            .Title(title).WindowStyle("None").ResizeMode("NoResize").SizeToContent("WidthAndHeight")
            .ShowInTaskbar("False").ShowActivated("False").Topmost("True").AllowsTransparency("True")
            .WindowStartupLocation("Manual").Background("Transparent").Opacity(0)
        frame := win.Add("Border").CornerRadius(8).Padding("6,4")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource OutlineStroke}").BorderThickness(1)
        row := frame.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        dragWrap := row.Add("Grid").Width(16).Height(28)
        dragWrap.Add("Path").Data("M 1,1 A 1,1 0 1 1 1,1.01 M 5,1 A 1,1 0 1 1 5,1.01 M 1,5 A 1,1 0 1 1 1,5.01 M 5,5 A 1,1 0 1 1 5,5.01 M 1,9 A 1,1 0 1 1 1,9.01 M 5,9 A 1,1 0 1 1 5,9.01")
            .Width(6).Height(10).Stretch("Uniform").Stroke("{DynamicResource TextSub}").StrokeThickness(1.4).StrokeStartLineCap("Round").StrokeEndLineCap("Round")
            .Opacity("0.55").IsHitTestVisible("False").HorizontalAlignment("Center").VerticalAlignment("Center")
        dragWrap.Add("Border").Name("DragArea").Cursor("SizeAll").Background("Transparent").Opacity("0").ToolTip(GetLang("拖拽"))
        row.Add("Rectangle").Width(1).Height(16).Fill("{DynamicResource ControlBorder}")
            .VerticalAlignment("Center").Margin("2,0,4,0").IsHitTestVisible("False").SnapsToDevicePixels("True")
        row.InjectResources('<Style TargetType="Button"><Setter Property="BorderThickness" Value="0"/><Setter Property="Template"><Setter.Value>'
            . '<ControlTemplate TargetType="Button"><Border x:Name="Surface" Background="Transparent" CornerRadius="5">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Surface" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Surface" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '<Trigger Property="Tag" Value="Pinned"><Setter TargetName="Surface" Property="Background" Value="{DynamicResource ActionBg}"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="Pinned"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Surface" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="Pinned"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Surface" Property="Background" Value="{DynamicResource MainActionPressBg}"/></MultiTrigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        return win
    }

    static Button(row, name, tip, danger := false) {
        return row.Add("Button").Name(name).ToolTip(tip)
                .Width(28).Height(28).Margin("2,0,0,0").Cursor("Hand").Focusable("False")
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(14).FontWeight("Normal")
                .Foreground(danger ? "{DynamicResource ErrorColor}" : "{DynamicResource TextMain}")
    }
}

class MacroDebugToolbar {
    static Actions := [
        {name: "Continue", glyph: 0xE768, label: "_ContinueLabel"},
        {name: "StepOver", glyph: 0xE76C, label: "_StepOverLabel"},
        {name: "StepInto", glyph: 0xE70D, label: "_StepIntoLabel"},
        {name: "StepOut", glyph: 0xE70E, label: "_StepOutLabel"},
        {name: "RunToCursor", path: "M 1,4 L 7,8 L 1,12 Z M 9,2 L 15,9 L 12,9 L 10.5,12 Z", label: "_RunToCursorLabel"},
        {name: "Restart", glyph: 0xE777, label: "_RestartLabel"},
        {name: "Kill", glyph: 0xE71A, label: ""}
    ]

    static ActiveTrigger() {
        return '<Trigger Property="Tag" Value="DebugToolbarOpen">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource ActionBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ActionStroke}"/>'
            . '</Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="DebugToolbarOpen"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="DebugToolbarOpen"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></MultiTrigger>'
    }

    static Build(editor) {
        win := MacroFloatingBar.Frame(GetLang("调试"), &row)
        for action in this.Actions {
            isKill := (action.name == "Kill")
            button := MacroFloatingBar.Button(row, "MacroDebug" action.name, this.Label(editor, action.label), isKill)
            if (action.HasOwnProp("path")) {
                button.Add("Path").Data(action.path).Width(16).Height(14).Stretch("Uniform")
                    .Stroke("{DynamicResource TextMain}").StrokeThickness(1.5).StrokeLineJoin("Round")
            } else
                button.Content(Chr(action.glyph))
        }
        return win.ToString()
    }

    static Label(editor, method) => method == "" ? GetLang("终止") : editor.%method%()

    static Run(editor, method, *) {
        editor.MenuHandler(this.Label(editor, method))
    }

    __New(ui, launcher, dot, anchor, editor, dispatch, bindLive := false) {
        this.ui := ui
        this.launcher := launcher
        this.dot := dot
        this.anchor := anchor
        this.editor := editor
        this.dispatch := dispatch
        this.popup := ""
        this.position := ""
        this._hkIds := []
        this.open := false
        this.state := ""
        ui.OnEvent(launcher, "Click", ObjBindMethod(this, "Toggle"))
        if (bindLive)
            ui.BindEventBatched(launcher, "Click")
    }

    Toggle(*) {
        if (this.open) {
            this.Hide()
            return
        }
        this._SetOpen(true)
        SetTimer(ObjBindMethod(this, "_Show"), -1)
    }

    Hide(*) {
        if (!this.open)
            return
        popup := this.popup
        this.popup := ""
        this._SetOpen(false)
        if (IsObject(popup)) {
            this._RememberPosition(popup)
            popup.Update("Window", "Close", "")
        }
    }

    ; 调试态指示：空闲（灰）/ 运行中（红）/ 已暂停（橙）。
    ; 之前圆点只表示浮窗开合，用户看不出宏到底在不在跑。
    SetState(state) {
        if (!IsObject(this.ui))
            return
        color := "{DynamicResource TextSub}"
        tip := GetLang("调试：空闲")
        if (state == "running") {
            color := "{DynamicResource ErrorColor}"
            tip := GetLang("调试：运行中")
        } else if (state == "paused") {
            color := "{DynamicResource WarnColor}"
            tip := GetLang("调试：已暂停")
        }
        this.state := state
        try this.ui.Update(this.dot, "Fill", color)
        try this.ui.Update(this.launcher, "ToolTip", tip)
        ; 运行中把圆点强制显示，避免浮窗关着时看不到任何提示
        try this.ui.Update(this.dot, "Visibility", state == "" ? "Collapsed" : "Visible")
    }

    _Show() {
        if (!this.open || IsObject(this.popup))
            return
        owner := this.ui.wpfHwnd
        if (!owner || !DllCall("user32\IsWindowVisible", "Ptr", owner, "Int")) {
            this.Hide()
            return
        }
        ; 在 Show 前查询，避免在引擎的 LoadedHwnd 回调内同步查询。
        anchor := []
        try anchor := StrSplit(this.ui.Query(this.anchor ">ScreenOrigin"), ",")
        if (!this.open || IsObject(this.popup))
            return
        try {
            ; 原生属主最小化时会隐藏附属窗口。浮窗由编辑器关闭流程显式回收。
            popup := XAMLHost(MacroDebugToolbar.Build(this.editor), "", 0)
            this.popup := popup
            popup.skipFontScale := true
            popup.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "_OnLoaded", popup, anchor))
            popup.OnEvent("Window", "Closing", ObjBindMethod(this, "_OnClosing", popup))
            for action in MacroDebugToolbar.Actions
                popup.OnEvent("MacroDebug" action.name, "Click", ObjBindMethod(this, "_OnAction", popup, action.label))
            XamlWin.QueueTheme(popup)
            popup.Show()
        } catch as e {
            try RMTLogDiag("调试", "打开调试浮窗失败: " e.Message)
            this.Hide()
        }
    }

    _OnLoaded(popup, anchor, *) {
        if (this.popup != popup)
            return
        hwnd := popup.wpfHwnd
        try WinSetExStyle("+0x08000000", hwnd) ; 点击调试浮窗时保留编辑器焦点与快捷键
        try {
            if (IsObject(this.position)) {
                x := this.position.x, y := this.position.y
                grip := Buffer(16)
                NumPut("Int", x + 8, "Int", y + 8, "Int", x + 24, "Int", y + 24, grip)
                if (!DllCall("user32\MonitorFromRect", "Ptr", grip, "UInt", 0, "Ptr"))
                    this.position := ""
            }
            if (!IsObject(this.position)) {
                if (anchor.Length == 2 && IsInteger(anchor[1]) && IsInteger(anchor[2])) {
                    x := Integer(anchor[1]) + 8, y := Integer(anchor[2]) + 8
                } else {
                    WinGetPos(&ownerX, &ownerY,,, this.ui.wpfHwnd)
                    x := ownerX + 8, y := ownerY + 64
                }
            }
            WinMove(x, y,,, hwnd)
        }
        if (!this.open || this.popup != popup || !hwnd)
            return
        popup.Update("Window", "Opacity", "1")
        if (this.open && this.popup == popup && !this._hkIds.Length)
            MacroDebugHotkeys.Attach(this)
    }

    _BindDebugHotkeys(refresh := false) {
        popup := this.popup
        if (!this.open || !IsObject(popup) || !popup.wpfHwnd)
            return
        for key, method in this.editor._DebugBindings() {
            ids := WinHotkey.Register([key], ObjBindMethod(this, "_OnAction", popup, method), popup.wpfHwnd, true)
            this._hkIds.Push(ids*)
        }
        if (refresh) {
            for action in MacroDebugToolbar.Actions
                try popup.Update("MacroDebug" action.name, "ToolTip", MacroDebugToolbar.Label(this.editor, action.label))
        }
    }

    _OnAction(popup, method, *) {
        if (this.popup != popup)
            return
        try this.dispatch.Call(method)
        finally {
            if (method == "" && this.popup == popup)
                this.Hide()
        }
    }

    _RememberPosition(popup) {
        if (popup.wpfHwnd) {
            try {
                WinGetPos(&x, &y,,, popup.wpfHwnd)
                this.position := {x: x, y: y}
            }
        }
    }

    _OnClosing(popup, *) {
        if (this.popup != popup)
            return
        this._RememberPosition(popup)
        this.popup := ""
        this._SetOpen(false)
    }

    _SetOpen(open) {
        this.open := open
        if (!open)
            MacroDebugHotkeys.Detach(this)
        vis := open ? "Visible" : "Collapsed"
        ; 调试进行中圆点要常亮，不能被浮窗开合状态盖掉。
        if (!open && this.state != "")
            vis := "Visible"
        try this.ui.BatchUpdate([
            {ControlName: this.launcher, PropertyName: "Tag", Value: open ? "DebugToolbarOpen" : ""},
            {ControlName: this.launcher, PropertyName: "Foreground", Value: open ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}"},
            {ControlName: this.dot, PropertyName: "Visibility", Value: vis}
        ])
    }
}

; 按首次注册顺序重新绑定，设置更改后仍由最近打开的浮窗接收后台按键。
class MacroDebugHotkeys {
    static clients := []

    static Attach(client) {
        this.Detach(client)
        client._BindDebugHotkeys()
        if (client._hkIds.Length)
            this.clients.Push(client)
    }

    static Detach(client) {
        for index, current in this.clients {
            if (current == client) {
                this.clients.RemoveAt(index)
                break
            }
        }
        WinHotkey.UnregisterAll(client._hkIds)
        client._hkIds := []
    }

    static Refresh() {
        for client in this.clients.Clone() {
            if (!client._hkIds.Length)
                continue
            WinHotkey.UnregisterAll(client._hkIds)
            client._hkIds := []
            client._BindDebugHotkeys(true)
            if (!client._hkIds.Length)
                this.Detach(client)
        }
    }
}
