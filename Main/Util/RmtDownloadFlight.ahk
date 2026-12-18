#Requires AutoHotkey v2.0

; 只接收确认弹窗传来的物理坐标。独立透明小窗可以跨越弹窗、主窗和桌面。
class RmtDownloadFlight {
    static Start(origin, url) {
        try {
            icon := InStr(url, "Voice.zip") ? 0xE720 : 0xE896
            RmtExtensionCatalog.Init()
            for entry in RmtExtensionCatalog.entries {
                if RmtExtensionCatalog.HasUrl(entry, url) {
                    icon := entry.icon
                    break
                }
            }
            flight := RmtDownloadFlight()
            flight.Play(origin, this.Target(), icon)
        } catch as err {
            try RMTLogUi("扩展下载", err.Message, RMT_LV_WARN)
        }
    }

    static Target() {
        global MyMainWin
        try {
            ui := MyMainWin.ui
            hwnd := ui.wpfHwnd
            if (hwnd && DllCall("IsWindowVisible", "Ptr", hwnd) && !DllCall("IsIconic", "Ptr", hwnd)
                && !XamlWin._IsCloaked(hwnd)) {
                point := MonitorFloatScreenPoint(ui, "StatusDownloads")
                if IsObject(point)
                    return point
            }
        }
        previous := UIMacroScreen._Enter()
        try return this.TrayTarget()
        finally UIMacroScreen._Leave(previous)
    }

    static TrayTarget() {
        ; NOTIFYICONIDENTIFIER 的 HWND 按指针宽度对齐，AHK 托盘图标 uID 为 0x404。
        id := Buffer(A_PtrSize == 8 ? 40 : 28, 0), rect := Buffer(16, 0)
        NumPut("UInt", id.Size, id)
        NumPut("Ptr", A_ScriptHwnd, "UInt", 0x404, id, A_PtrSize)
        if (DllCall("shell32\Shell_NotifyIconGetRect", "Ptr", id, "Ptr", rect, "Int") == 0) {
            x := NumGet(rect, 0, "Int"), y := NumGet(rect, 4, "Int")
            right := NumGet(rect, 8, "Int"), bottom := NumGet(rect, 12, "Int")
            if (right > x && bottom > y && DllCall("MonitorFromRect", "Ptr", rect, "UInt", 0, "Ptr"))
                return {x: (x + right) // 2, y: (y + bottom) // 2}
        }
        ; 托盘折叠或 Explorer 重启时依次使用通知区域、任务栏末端、主屏工作区。
        bar := DllCall("FindWindow", "Str", "Shell_TrayWnd", "Ptr", 0, "Ptr")
        if bar {
            tray := DllCall("FindWindowEx", "Ptr", bar, "Ptr", 0, "Str", "TrayNotifyWnd", "Ptr", 0, "Ptr")
            r := UIMacroScreen.Rect(tray ? tray : bar)
            w := r["right"] - r["left"], h := r["bottom"] - r["top"]
            if (w > 0 && h > 0)
                return {x: r["right"] - (tray ? w : Min(w,h)) // 2, y: r["bottom"] - (tray ? h : Min(w,h)) // 2}
        }
        MonitorGetWorkArea(MonitorGetPrimary(), , , &right, &bottom)
        return {x: right - 16, y: bottom - 16}
    }

    Play(origin, target, icon) {
        this.origin := origin, this.target := target
        scale := UIMacroScreen.DpiAt(origin.x, origin.y) / 96
        this.size := Round(48 * scale)
        dx := target.x - origin.x, dy := target.y - origin.y
        distance := Sqrt(dx * dx + dy * dy)
        this.duration := Min(760, 460 + distance / scale * 0.24)
        top := UIMacroScreen.MonitorRectAt(origin.x, origin.y)["top"]
        ; y = 线性位移 - 4h·t·(1-t)。按可用高度收敛，避免靠近屏幕顶边时飞出视野。
        room := Max(0, origin.y - top - this.size / 2)
        this.lift := Min(220 * scale + Max(0, dy) / 4, 60 * scale + distance * 0.32,
            (Sqrt(room) + Sqrt(Max(0, room + dy))) ** 2 / 4)
        try {
            this.token := Gdip_Startup()
            this.badge := Gdip_CreateBitmap(this.size, this.size)
            this.DrawBadge(icon)
            this.dc := CreateCompatibleDC()
            this.bitmap := CreateDIBSection(this.size, this.size)
            this.old := SelectObject(this.dc, this.bitmap)
            this.graphics := Gdip_GraphicsFromHDC(this.dc)
            Gdip_SetInterpolationMode(this.graphics, 7)
            this.overlay := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale")
            this.started := A_TickCount
            this.Frame(0)
            DllCall("ShowWindow", "Ptr", this.overlay.Hwnd, "Int", 4)
            this.timer := ObjBindMethod(this, "Tick")
            SetTimer(this.timer, 15)
        } catch as err {
            this.Stop()
            throw err
        }
    }

    DrawBadge(icon) {
        colors := MainSoftData.HasProp("ThemeColors") ? MainSoftData.ThemeColors : Map()
        accent := Integer("0x" SubStr(AppThemeUtil.ResolveColor(colors, "Win_ProgressBar"), 2))
        text := SubStr(AppThemeUtil.ResolveColor(colors, "Win_ActionText"), 2)
        s := this.size, g := Gdip_GraphicsFromImage(this.badge)
        try {
            Gdip_SetSmoothingMode(g, 4)
            for layer in [[0x37000000, 0.11, 0.82], [0xD0FFFFFF, 0.06, 0.84], [accent, 0.09, 0.78]] {
                brush := Gdip_BrushCreateSolid(layer[1])
                try Gdip_FillEllipse(g, brush, s * (1 - layer[3]) / 2, s * layer[2], s * layer[3], s * layer[3])
                finally Gdip_DeleteBrush(brush)
            }
            Gdip_TextToGraphics(g, Chr(icon), "x0 y" Round(s * 0.235) " w" s " h" s " Center c" text " s" Round(s * 0.42) " r4", "Segoe MDL2 Assets")
        } finally Gdip_DeleteGraphics(g)
    }

    Tick() {
        t := Min(1, ((A_TickCount - this.started) & 0xFFFFFFFF) / this.duration)
        try this.Frame(t)
        catch as err {
            this.Stop()
            try RMTLogUi("扩展下载", err.Message, RMT_LV_WARN)
            return
        }
        if (t >= 1)
            this.Stop()
    }

    Frame(t) {
        x := this.origin.x + (this.target.x - this.origin.x) * t
        y := this.origin.y + (this.target.y - this.origin.y) * t - 4 * this.lift * t * (1 - t)
        s := this.size, d := s * (1 - 0.62 * t ** 3)
        Gdip_GraphicsClear(this.graphics, 0)
        Gdip_DrawImage(this.graphics, this.badge, (s-d)/2, (s-d)/2, d, d)
        previous := UIMacroScreen._Enter()
        try {
            if !UpdateLayeredWindow(this.overlay.Hwnd, this.dc, Round(x-s/2), Round(y-s/2), s, s, Round(255 * Min(1, (1-t)*7)))
                throw OSError()
        } finally UIMacroScreen._Leave(previous)
    }

    Stop() {
        try SetTimer(this.timer, 0)
        this.timer := 0
        try this.overlay.Destroy()
        try Gdip_DeleteGraphics(this.graphics)
        try SelectObject(this.dc, this.old)
        try DeleteObject(this.bitmap)
        try DeleteDC(this.dc)
        try Gdip_DisposeImage(this.badge)
        try Gdip_Shutdown(this.token)
    }
}
