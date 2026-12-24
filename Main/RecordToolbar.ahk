; 所有录制入口共享一个不抢焦点的控制条。
class RecordToolbar {
    static popup := ""
    static hwnd := 0
    static paused := false
    static resumed := false
    static started := 0
    static pauseAt := 0
    static mouseMask := 0
    static heldAtPause := Map()
    static tick := ObjBindMethod(RecordToolbar, "Refresh")

    static Build() {
        win := MacroFloatingBar.Frame(GetLang("指令录制"), &row)
        row.Add("Ellipse").Name("RecDot").Width(8).Height(8).Margin("6,0,5,0")
            .Fill("{DynamicResource ErrorColor}").VerticalAlignment("Center")
        row.Add("TextBlock").Name("RecClock").Text("00:00").FontFamily("Consolas").FontSize(14)
            .Foreground("{DynamicResource TextMain}").Margin("0,0,4,0").VerticalAlignment("Center")
        MacroFloatingBar.Button(row, "RecPause", GetLang("暂停录制")).Content(Chr(0xE769))
        tip := GetLang("停止录制")
        if MainSoftData.ToolRecordMacroHotKey != ""
            tip .= "  " FormatHotkeyDisplay(MainSoftData.ToolRecordMacroHotKey)
        MacroFloatingBar.Button(row, "RecStop", tip, true).Content(Chr(0xE71A))
        MacroFloatingBar.Button(row, "RecPin", GetLang("取消置顶")).Content(Chr(0xE718))
            .Tag("Pinned").Foreground("{DynamicResource ActionText}")
        return win.ToString()
    }

    static Start() {
        this.Close()
        this.started := MainSoftData.RecordLastTime
        this.pinned := true
        if !MainSoftData.RecordShowToolbar
            return
        try {
            ui := XAMLHost(this.Build(), "", 0)
            this.popup := ui
            ui.skipFontScale := true
            ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "Loaded", ui))
            ui.OnEvent("Window", "Closing", ObjBindMethod(this, "Closing", ui))
            for name in ["RecPause", "RecStop", "RecPin"]
                ui.OnEvent(name, "Click", ObjBindMethod(this, "Action", ui, name))
            XamlWin.QueueTheme(ui)
            ui.Show()
        } catch as err {
            this.Close()
            RMTLogDiag("录制", "打开录制浮窗失败 " err.Message)
        }
    }

    static Loaded(ui, *) {
        if this.popup != ui || !RI_isActive
            return
        hwnd := ui.wpfHwnd
        try WinSetExStyle("+0x08000000", hwnd)
        try {
            WinGetPos(,, &w, &h, hwnd)
            MonitorGetWorkArea(, &l, &t, &r, &b)
            x := (l+r-w)//2, y := t+16
            saved := CfgRead(SettingFile, SettingSection, "RecordToolbarPosition", "")
            if RegExMatch(saved, "^(-?\d+),(-?\d+)$", &m) {
                loop MonitorGetCount() {
                    MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
                    if m[1]>=l && m[1]<r && m[2]>=t && m[2]<b {
                        x := Min(m[1],r-w), y := Min(m[2],b-h)
                        break
                    }
                }
            }
            WinMove(x, y,,, hwnd)
        }
        if this.popup != ui
            return
        this.hwnd := hwnd
        ui.Update("Window", "Opacity", "1")
        SetTimer(this.tick, 100)
    }

    static Action(ui, name, *) {
        if this.popup != ui || !RI_isActive
            return
        if name == "RecStop" {
            ; 在窗口回调外结束录制，避免结果对话框阻塞事件派发。
            SetTimer(ObjBindMethod(this, "Stop", ui), -1)
        } else if name == "RecPause" {
            this.TogglePause()
            ui.BatchUpdate([
                {ControlName:"RecPause", PropertyName:"Content", Value:Chr(this.paused ? 0xE768 : 0xE769)},
                {ControlName:"RecPause", PropertyName:"ToolTip", Value:GetLang(this.paused ? "继续录制" : "暂停录制")},
                {ControlName:"RecDot", PropertyName:"Fill", Value:this.paused ? "{DynamicResource WarnColor}" : "{DynamicResource ErrorColor}"}
            ])
            this.Refresh()
            SetTimer(this.tick, this.paused ? 0 : 100)
        } else {
            WinSetAlwaysOnTop(!this.pinned, this.hwnd)
            this.pinned := !!(WinGetExStyle(this.hwnd) & 8)
            ui.BatchUpdate([
                {ControlName:"RecPin", PropertyName:"Tag", Value:this.pinned ? "Pinned" : ""},
                {ControlName:"RecPin", PropertyName:"ToolTip", Value:GetLang(this.pinned ? "取消置顶" : "窗口置顶")},
                {ControlName:"RecPin", PropertyName:"Foreground", Value:this.pinned ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}"}
            ])
        }
    }

    static Stop(ui) {
        if this.popup == ui && RI_isActive
            OnTrayEndRecord()
    }

    static TogglePause() {
        global RI_lastSnapX, RI_lastSnapY, RI_wheelRemainder
        now := RecordNow()
        if !this.paused {
            this.paused := true
            this.pauseAt := now
            SetTimer(RecordJoyTimer, 0)
            HideRecordBorder()
            ; 先结清已采集的事件。暂停是片段边界，即使关闭结束自动松开也不能跨段持键。
            RecordConsumeRI()
            macro := MainSoftData.RecordMacroStr
            this.heldAtPause := (BackgroundRecorder.Active ? BackgroundRecorder.Holds : MainSoftData.RecordHoldKeyMap).Clone()
            if BackgroundRecorder.Active
                BackgroundRecorder.ReleaseAll(&macro, now)
            else {
                for key in MainSoftData.RecordHoldKeyMap.Clone()
                    OnRecordAddMacroStr(key, false, now, &macro)
            }
            MainSoftData.RecordMacroStr := macro
            if !BackgroundRecorder.Active
                RecordJoyAxisRecentre(now)
            return
        }

        ; 只平移时钟基准，保留暂停前最后一次操作到按下暂停之间的有效等待。
        delta := now - this.pauseAt
        this.started += delta
        MainSoftData.RecordLastTime += delta
        MainSoftData.RecordKeyDebounce.Clear()
        RI_lastSnapX := RI_lastSnapY := -999999
        RI_wheelRemainder := [0, 0]
        ; 仍按住的键须先释放，系统自动重复的按下不能开启新的点击。
        for key in this.heldAtPause.Clone() {
            ; 手柄由轮询确认松开，不能用键盘虚拟键查询。
            if MySoftData.JoyXboxToAhkMap.Has(key)
                continue
            vk := GetKeyVK(key)
            if !vk || !(DllCall("GetAsyncKeyState", "Int", vk, "Short") & 0x8000)
                this.heldAtPause.Delete(key)
        }
        this.mouseMask := 0
        this.resumed := true
        this.paused := false
        if MainSoftData.RecordJoy
            RecordJoy()
        ShowRecordBorder()
    }

    static SuppressHeld(key, down) {
        if !this.heldAtPause.Has(key)
            return false
        if !down
            this.heldAtPause.Delete(key)
        return true
    }

    ; 在生成位置快照前移除暂停前已补松开的鼠标事件，保留同一包里的其他按键和滚轮。
    static FilterHeldMouse(&flags) {
        for i, key in RecordingPolicy.MouseButtons {
            down := 1 << (2 * (i-1)), up := down << 1
            if (flags & (down | up)) && this.SuppressHeld(key, !(flags & up))
                flags &= ~(down | up)
        }
    }

    ; 按下时确定归属。拖出浮窗后直到松开都不录制，外部开始的拖动仍保留松开。
    static FilterMouse(&flags) {
        static point := Buffer(8)
        if !this.hwnd
            return false
        DllCall("GetCursorPos", "Ptr", point)
        over := DllCall("WindowFromPoint", "Int64", NumGet(point,0,"Int64"), "Ptr") == this.hwnd
        return this.FilterButtons(&flags, over)
    }

    static FilterButtons(&flags, over) {
        if !over && !this.mouseMask
            return false
        if over
            this.mouseMask |= flags & 0x155
        held := this.mouseMask
        this.mouseMask &= ~(flags >> 1)
        flags &= ~((held | (held << 1)) | (over ? 0xC00 : 0))
        return over || held
    }

    static Refresh() {
        if !IsObject(this.popup) || !RI_isActive
            return
        elapsed := Max(0, (this.paused ? this.pauseAt : RecordNow()) - this.started)
        seconds := elapsed // 1000
        text := Format("{:02}:{:02}", seconds//60, Mod(seconds,60))
        alpha := this.paused ? 1 : Round(0.72+0.28*Cos(elapsed*0.004),2)
        try this.popup.BatchUpdate([
            {ControlName:"RecClock", PropertyName:"Text", Value:text},
            {ControlName:"RecDot", PropertyName:"Opacity", Value:String(alpha)}
        ])
    }

    static Closing(ui, *) {
        if this.popup != ui
            return
        ; 系统关闭浮窗时保持暂停，退出窗口回调后通过正常流程结束录制。
        SetTimer(this.tick, 0)
        if RI_isActive
            SetTimer(ObjBindMethod(this, "Stop", ui), -1)
        else
            this.Close(false)
    }

    static Close(dismiss := true) {
        SetTimer(this.tick, 0)
        ui := this.popup, hwnd := this.hwnd
        this.popup := "", this.hwnd := 0, this.mouseMask := 0
        this.paused := this.resumed := false
        this.heldAtPause.Clear()
        if hwnd {
            try {
                WinGetPos(&x, &y,,, hwnd)
                CfgWrite(x "," y, SettingFile, SettingSection, "RecordToolbarPosition")
            }
        }
        if dismiss && IsObject(ui)
            try ui.Update("Window", "Close", "")
    }
}
