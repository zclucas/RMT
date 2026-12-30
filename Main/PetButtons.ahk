#Requires AutoHotkey v2.0
; 右键点击桌宠切换侧边按钮条。
;
; 为什么自绘：宿主整窗用 UpdateLayeredWindow 画，AHK 控件画不进分层窗口；
; 这里同样用一层独立分层窗口 + GDI+ 自绘，按钮之间全透明，
; 空白处交给 WM_NCHITTEST 返回 HTTRANSPARENT，点击照旧落到桌宠身上。
;
; 生命周期跟着桌宠走：宿主就绪才开始画，宿主没了、桌宠开关关了自动收摊。
class PetButtons {
    static Instance {
        get {
            static bar := PetButtons()
            return bar
        }
    }

    __New() {
        this.Host := PetHost
        this.HostClass := "ahk_class RMT_PetHost"
        this.Timer := ObjBindMethod(this, "_Tick")
    }

    ApplyPalette(accent, colors := 0) {
        slot(id, fallback) => colors ? AppThemeUtil.ResolveColor(colors, "Theme_Color" id) : fallback
        argb(hex) => Integer("0xFF" SubStr(hex, -6))
        text := slot("10", "#FF191525")
        bg := slot("06", "#FFF0F0F0")
        dark := AppThemeUtil.RgbLuma(bg) < 140
        this.BackColor := argb(bg)
        this.BorderColor := argb(slot("08", "#FFDAD6E2"))
        this.Accent := argb(accent)
        this.BackHover := argb(AppThemeUtil.ButtonStateBg(bg, accent, text, dark ? 0.30 : 0.22, 28))
        this.BackPressed := argb(AppThemeUtil.ButtonStateBg(bg, accent, text, dark ? 0.44 : 0.34, 45))
        this.IconColor := argb(text)
        this.TipDirty := true
        this.IconDimColor := (this.IconColor & 0xFFFFFF) | 0xA0000000
        this.Dirty := true
    }

    IconColor := 0xFFFFFFFF
    IconDimColor := 0xFFA0A0A0

    TipGui := 0
    TipDirty := false
    IconPaths := Map()
    Hwnd := 0
    GuiObj := 0
    Items := []
    Dpi := 1.0
    BtnSize := 24
    Gap := 4
    Edge := 4
    X := 0
    Y := 0
    W := 0
    H := 0
    Visible := false
    Hover := 0
    Pressed := 0
    Dirty := true
    LastSpeaking := false
    LastChat := ""
    Token := 0
    Hooked := false
    ; ===== 生命周期 =====

    Start() {
        global MainSoftData
        if (!MainSoftData.PetShowButtons)
            return false
        if (this.Hwnd && DllCall("IsWindow", "Ptr", this.Hwnd))
            return true
        this.Dpi := A_ScreenDPI / 96
        this.BtnSize := Round(34 * this.Dpi)
        this.Gap := Round(4 * this.Dpi)
        this.Edge := Round(4 * this.Dpi)
        this._InitItems()
        if (this.Items.Length < 1)
            return false
        this.W := this.BtnSize + this.Edge * 2
        this.H := this.W + (this.Items.Length - 1) * (this.BtnSize + this.Gap)
        this.Token := Gdip_Startup()
        if (!this.Token)
            return false
        if !this.HasOwnProp("BorderColor")
            this.ApplyPalette("#FF9873CE")
        this._LoadIcons()
        this._CreateWindow()
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
        this.LastSpeaking := TtsVoiceShared().IsSpeaking()
        this.Dirty := true
        return true
    }

    Close() {
        SetTimer(this.Timer, 0)
        this._HideTip()
        for name, path in this.IconPaths
            Gdip_DeletePath(path)
        this.IconPaths.Clear()
        if (this.Hwnd) {
            try this.GuiObj.Destroy()
        }
        if (this.Token) {
            Gdip_Shutdown(this.Token)
            this.Token := 0
        }
        this.GuiObj := 0
        this.Hwnd := 0
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
    }

    ; 设置页「显示按钮条」开关：关掉立刻收摊，打开时桌宠在就补起来。
    ApplyShowButtons(on) {
        if (!on) {
            this.Close()
            return
        }
        if (this.Host.IsAlive())
            this.Start()
    }

    ; ===== 按钮定义 =====
    ; Microsoft Fluent System Icons 20 Regular，轮廓按 200 单位保存。
    ; MIT 许可见 Docs/Licenses/Fluent-System-Icons.txt。
    _LoadIcons() {
        static outlines := Map(
            "chat", [
                "100,20|112,21|124,24|135,28|145,34|155,42|163,50|169,60|175,71|178,83|180,95|180,107|178,119|174,130|169,141|162,151|154,159|144,167|134,173|123,177|111,179|98,180|87,179|75,176|64,171|63,171|26,180|24,180|22,179|20,176|20,175|29,137|29,136|23,122|20,107|20,100|21,89|23,79|26,69|31,60|37,51|44,44|51,37|60,31|69,26|79,23|89,21|100,20",
                "100,30|91,31|82,32|73,35|65,39|51,50|40,65|35,73|32,81|31,90|30,99|31,109|32,117|35,126|39,134|40,137|32,168|62,160|64,160|66,161|75,166|86,169|96,170|107,170|117,168|127,165|137,160|145,153|153,146|159,137|164,128|168,118|170,107|170,97|169,86|166,76|161,66|155,57|148,49|140,43|131,37|121,33|111,31|100,30",
                "105,110|108,111|110,115|109,118|106,120|75,120|72,119|70,115|71,112|74,110|75,110|105,110",
                "125,80|128,81|130,85|129,88|126,90|75,90|72,89|70,85|71,82|74,80|75,80|125,80"],
            "stop", [
                "155,40|159,41|160,45|160,155|159,159|155,160|45,160|41,159|40,155|40,45|41,41|45,40|155,40",
                "45,30|39,31|34,34|31,39|30,45|30,155|31,161|34,166|39,169|45,170|155,170|161,169|166,166|169,161|170,155|170,45|169,39|166,34|161,31|155,30|45,30"])
        for name, contours in outlines {
            path := Gdip_CreatePath(1)
            for points in contours
                Gdip_AddPathPolygon(path, points)
            this.IconPaths[name] := path
        }
    }

    _InitItems() {
        this.Items := []
        this.Items.Push({glyph: "chat", tip: GetLang("对话"), act: (*) => this._OpenChat()})
        this.Items.Push({
            glyph: "stop",
            tip: GetLang("停止"),
            enabled: () => PetChatPopup.Tab || PetChatPopup.Dictating() || PetChat.IsBusy() || TtsVoiceShared().IsSpeaking(),
            act: (*) => PetChatPopup.Stop()
        })
    }

    _OpenChat() {
        this._Hide()
        SetTimer(ObjBindMethod(PetChatPopup, "Show"), -1)
    }

    ; ===== 窗口 =====

    _CreateWindow() {
        ; 变量不能叫 gui：AHK 标识符不分大小写，同名的局部变量会把 Gui() 一起吃进去。
        win := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x00080000 +E0x08000000 -DPIScale")
        win.MarginX := 0
        win.MarginY := 0
        this.GuiObj := win
        this.Hwnd := win.Hwnd
        ; 只挂一次：卸载重装时类状态会重置，钩子留着也要能用。
        if (!this.Hooked) {
            OnMessage(0x84, ObjBindMethod(this, "_HitTest"))
            OnMessage(0x201, ObjBindMethod(this, "_OnDown"))
            OnMessage(0x202, ObjBindMethod(this, "_OnUp"))
            OnMessage(0x82B2, ObjBindMethod(this, "_ToggleBar")) ; PetHost WM_APP + 0x2B2
            this.Hooked := true
        }
    }

    _Show() {
        this.Visible := true
        this.Dirty := true
        this._Paint()
        try this.GuiObj.Show("NA x" this.X " y" this.Y " w" this.W " h" this.H)
        ; 显示期间跑快一点：拖动桌宠时按钮条才跟得上，隐藏后降回低频看家。
        SetTimer(this.Timer, 20)
    }

    _Hide() {
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
        this._HideTip()
        try this.GuiObj.Hide()
        SetTimer(this.Timer, 0)
    }

    ; ===== 跟随与交互 =====

    _ToggleBar(host, unused, msg, hwnd) {
        if !this.Hwnd || hwnd != A_ScriptHwnd || !this.Host.Enabled || host != WinExist(this.HostClass)
            return
        if this.Visible {
            this._Hide()
            return
        }
        WinGetPos(&hx, &hy, &hw, &hh, "ahk_id " host)
        this._Place(hx, hy, hw, hh)
        this._Show()
    }

    _Tick(*) {
        global MainSoftData
        if (!this.Host.Enabled) {
            this.Close()
            return
        }
        host := WinExist(this.HostClass)
        if (!host || !DllCall("IsWindowVisible", "Ptr", host)) {
            ; 全屏检测会临时隐藏宿主，重建实例也会短暂没窗口。这里只跟着藏，
            ; 定时器留着，宿主回来下一拍自己会重新显示；以前在这里 Close 掉，
            ; 一旦误判就再也不会回来，表现成「按钮条有时消失」。
            if (this.Visible)
                this._Hide()
            return
        }

        ; 松开消息可能落在别的窗口上，别让按下态卡住。
        if (this.Pressed && !GetKeyState("LButton", "P")) {
            this.Pressed := 0
            this.Dirty := true
        }
        speaking := PetChatPopup.Tab || PetChatPopup.Dictating() || TtsVoiceShared().IsSpeaking()
        if (speaking != this.LastSpeaking) {
            this.LastSpeaking := speaking
            this.Dirty := true
        }
        if (PetChat.State != this.LastChat) {
            this.LastChat := PetChat.State
            this.Dirty := true
        }

        WinGetPos(&hx, &hy, &hw, &hh, "ahk_id " host)
        ; 位置变了就得重画：_Place 只算坐标，窗口真正跟过去是 _Paint 里
        ; UpdateLayeredWindow 带新 x/y 完成的。不置脏，拖动桌宠时按钮条就停在原地。
        oldX := this.X, oldY := this.Y
        this._Place(hx, hy, hw, hh)
        if (this.X != oldX || this.Y != oldY) {
            this.Dirty := true
            this.TipDirty := true
        }
        ; 宿主是 TOPMOST：把按钮条插到 host「之后」等于压在宿主下面，会被盖住。
        ; 用 HWND_TOPMOST(-1) 让按钮条回到最顶层，每拍压一次抵消宿主的置顶。
        if (this.Visible)
            try DllCall("SetWindowPos", "Ptr", this.Hwnd, "Ptr", -1
                , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)

        CoordMode("Mouse", "Screen")
        CoordMode("ToolTip", "Screen")
        MouseGetPos(&mx, &my)
        margin := Round(6 * this.Dpi)
        overHost := mx >= hx - margin && mx < hx + hw + margin
            && my >= hy - margin && my < hy + hh + margin
        overBar := this.Visible
            && mx >= this.X && mx < this.X + this.W
            && my >= this.Y && my < this.Y + this.H

        ; 允许从角色跨过空白区移到按钮条，移出时不自动收起。
        if !this.Pressed && (GetKeyState("Escape", "P") || (!overBar && (GetKeyState("LButton", "P")
            || (!overHost && GetKeyState("RButton", "P"))))) {
            this._Hide()
            return
        }

        index := overBar ? this._Hit(mx - this.X, my - this.Y) : 0
        if (index != this.Hover) {
            this.Hover := index
            this.Dirty := true
            this.TipDirty := true
        }
        if this.TipDirty {
            this.TipDirty := false
            this._HideTip()
            if index {
                this._ShowTip(index)
            }
        }

        if (this.Dirty && this.Visible)
            this._Paint()
    }

    _HideTip() {
        if this.TipGui {
            this.TipGui.Destroy()
            this.TipGui := 0
        }
    }

    _ShowTip(index) {
        global MainSoftData
        tip := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale")
        label := this.Items[index].tip
        font := MainSoftData.FontType
        size := Round(XAMLHost.FontSize() * this.Dpi)
        dc := CreateCompatibleDC()
        g := Gdip_GraphicsFromHDC(dc)
        try {
            bounds := Gdip_TextToGraphics(g, label, "s" size " NoWrap", font, 2048, 512, 1)
            if !InStr(bounds, "|") {
                font := "Segoe UI"
                bounds := Gdip_TextToGraphics(g, label, "s" size " NoWrap", font, 2048, 512, 1)
            }
        } finally {
            Gdip_DeleteGraphics(g)
            DeleteDC(dc)
        }
        dims := StrSplit(bounds, "|")
        w := Ceil(dims[3]) + 2 * Round(10 * this.Dpi)
        h := Ceil(dims[4]) + 2 * Round(6 * this.Dpi)
        area := this._WorkArea(this.X + this.W // 2, this.Y + this.H // 2)
        gap := Round(6 * this.Dpi)
        left := this.X - gap - w
        right := this.X + this.W + gap
        x := (this.OnLeft && left >= area[1]) || right + w > area[3] ? left : right
        y := this.Y + this.Edge + (index - 1) * (this.BtnSize + this.Gap) + (this.BtnSize - h) // 2
        x := Max(area[1], Min(x, area[3] - w))
        y := Max(area[2], Min(y, area[4] - h))
        this._PaintLayer(tip.Hwnd, x, y, w, h, (g) => this._DrawTip(g, w, h, label, font, size))
        tip.Show("NA x" x " y" y " w" w " h" h)
        this.TipGui := tip
    }

    _DrawTip(g, w, h, label, font, size) {
        Gdip_SetSmoothingMode(g, 4)
        Gdip_GraphicsClear(g, 0)
        this._Box(g, 0, 0, w, h, 6, this.BackColor, this.BorderColor)
        Gdip_TextToGraphics(g, label, "x0 y" Round(6 * this.Dpi) " w" w " h" h
            " Center NoWrap c" Format("{:08X}", this.IconColor) " s" size, font)
    }

    ; 待机帧耳尖约在第 34 行，脚底在第 284 行，宿主按 1.05 倍绘制。
    _Place(hx, hy, hw, hh) {
        area := this._WorkArea(hx + hw // 2, hy + hh - hw // 2)
        left := hx + Round(hw * 0.17) - Round(4 * this.Dpi) - this.W
        right := hx + Round(hw * 0.83) + Round(10 * this.Dpi)
        this.OnLeft := left >= area[1] || right + this.W > area[3]
        x := this.OnLeft ? left : right
        y := hy + hh - Round(hw * (284 - 34) * 1.05 / 320)
        x := Max(area[1], Min(x, area[3] - this.W))
        y := Max(area[2], Min(y, area[4] - this.H))
        this.X := x
        this.Y := y
    }

    _WorkArea(cx, cy) {
        loop MonitorGetCount() {
            MonitorGet(A_Index, &l, &t, &r, &b)
            if (cx >= l && cx < r && cy >= t && cy < b) {
                MonitorGetWorkArea(A_Index, &wl, &wt, &wr, &wb)
                return [wl, wt, wr, wb]
            }
        }
        return [0, 0, A_ScreenWidth, A_ScreenHeight]
    }

    _Hit(x, y) {
        if (x < this.Edge || x >= this.Edge + this.BtnSize)
            return 0
        if (y < this.Edge)
            return 0
        step := this.BtnSize + this.Gap
        index := (y - this.Edge) // step + 1
        if (index < 1 || index > this.Items.Length)
            return 0
        off := (y - this.Edge) - (index - 1) * step
        return (off < this.BtnSize) ? index : 0
    }

    _OnDown(wParam, lParam, msg, hwnd) {
        if (!this.Visible || !hwnd || hwnd != this.Hwnd)
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        index := this._Hit(mx - this.X, my - this.Y)
        if (index < 1)
            return
        this.Pressed := index
        this.Dirty := true
        this._Paint()
        return 0
    }

    _OnUp(wParam, lParam, msg, hwnd) {
        index := this.Pressed
        if (index < 1)
            return
        this.Pressed := 0
        this.Dirty := true
        ; 松手时鼠标已经离开本来按下的按钮，就当没点。
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        if (this._Hit(mx - this.X, my - this.Y) != index || hwnd != this.Hwnd) {
            this._Paint()
            return
        }
        item := this.Items[index]
        this._Paint()
        if (!item.HasProp("enabled") || item.enabled.Call())
            try item.act.Call(item)
        return 0
    }

    ; ===== 绘制 =====

    _Paint() {
        if (!this.Hwnd || !this.Token)
            return
        this.Dirty := false
        this._PaintLayer(this.Hwnd, this.X, this.Y, this.W, this.H, ObjBindMethod(this, "_Draw"))
    }

    _PaintLayer(hwnd, x, y, w, h, draw) {
        hdc := CreateCompatibleDC()
        if (!hdc)
            return
        hbm := 0, old := 0, bmp := 0, g := 0
        try {
            bits := 0
            hbm := CreateDIBSection(w, h, hdc, 32, &bits)
            if (!hbm || !bits)
                return
            old := SelectObject(hdc, hbm)
            bmp := Gdip_CreateBitmap(w, h, 0x0026200A)
            if (!bmp)
                return
            g := Gdip_GraphicsFromImage(bmp)
            if (!g)
                return
            draw.Call(g)
            Gdip_DeleteGraphics(g)
            g := 0
            ; 分层窗口要预乘 alpha：按 PARGB 取回像素再铺到 DIB 上，
            ; 直接拿 ARGB 会让图标边缘在浅色壁纸上发白。
            ; DIB 是自底向上存的，GDI+ 给的是自上而下，必须逐行倒着铺，否则整块图上下翻转。
            stride := 0, scan0 := 0, data := 0
            if (Gdip_LockBits(bmp, 0, 0, w, h, &stride, &scan0, &data, 1, 0x000E200B) == 0 && scan0) {
                rowBytes := w * 4
                loop h {
                    DllCall("RtlMoveMemory"
                        , "Ptr", bits + (h - A_Index) * rowBytes
                        , "Ptr", scan0 + (A_Index - 1) * stride
                        , "UPtr", rowBytes)
                }
                Gdip_UnlockBits(bmp, &data)
            }
            UpdateLayeredWindow(hwnd, hdc, x, y, w, h, 255)
        } finally {
            if (g)
                Gdip_DeleteGraphics(g)
            if (bmp)
                Gdip_DisposeImage(bmp)
            if (old)
                SelectObject(hdc, old)
            if (hbm)
                DeleteObject(hbm)
            DeleteDC(hdc)
        }
    }

    _Draw(g) {
        Gdip_SetSmoothingMode(g, 4)
        Gdip_SetTextRenderingHint(g, 4)
        Gdip_GraphicsClear(g, 0)

        step := this.BtnSize + this.Gap
        fontSize := Round(21 * this.Dpi)
        this._Box(g, 0, 0, this.W, this.H, 9, this.BackColor, this.BorderColor)
        for index, item in this.Items {
            pos := this.Edge + (index - 1) * step
            on := !item.HasProp("enabled") || item.enabled.Call()
            glyph := item.glyph
            active := on && (index == this.Pressed || index == this.Hover)
            bg := active ? (index == this.Pressed ? this.BackPressed : this.BackHover) : this.BackColor
            this._Box(g, this.Edge, pos, this.BtnSize, this.BtnSize, 5, bg, active ? this.Accent : this.BorderColor)
            color := on ? this.IconColor : this.IconDimColor
            this._FluentGlyph(g, glyph, pos, fontSize, color)
        }
    }

    _Box(g, x, y, w, h, radius, bg, border) {
        ; 描边在路径两侧各占一半。向内缩进，四段圆弧与直线共用同一条闭合路径。
        stroke := Max(1, Round(1.35 * this.Dpi))
        inset := (stroke - 1) / 2
        x += inset
        y += inset
        w -= stroke
        h -= stroke
        d := Min(w, h, 2 * Round(radius * this.Dpi))
        path := Gdip_CreatePath()
        brush := Gdip_BrushCreateSolid(bg)
        pen := Gdip_CreatePen(border, stroke)
        try {
            for arc in [[x, y, 180], [x+w-d, y, 270], [x+w-d, y+h-d, 0], [x, y+h-d, 90]]
                DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", arc[1], "Float", arc[2]
                    , "Float", d, "Float", d, "Float", arc[3], "Float", 90)
            DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
            Gdip_FillPath(g, brush, path)
            DllCall("gdiplus\GdipDrawPath", "Ptr", g, "Ptr", pen, "Ptr", path)
        } finally {
            Gdip_DeletePath(path)
            Gdip_DeletePen(pen)
            Gdip_DeleteBrush(brush)
        }
    }

    _FluentGlyph(g, glyph, y, size, color) {
        path := this.IconPaths[glyph]
        brush := Gdip_BrushCreateSolid(color)
        pen := Gdip_CreatePen(color, 0.45 * this.Dpi)
        try {
            inset := (this.BtnSize - size - 1) / 2
            Gdip_TranslateWorldTransform(g, this.Edge + inset, y + inset)
            Gdip_ScaleWorldTransform(g, size / 200, size / 200)
            Gdip_FillPath(g, brush, path)
            ; 轮廓加粗约 0.45 DIP，圆角连接避免尖角突出。
            DllCall("gdiplus\GdipSetPenLineJoin", "Ptr", pen, "Int", 2)
            DllCall("gdiplus\GdipDrawPath", "Ptr", g, "Ptr", pen, "Ptr", path)
        } finally {
            Gdip_ResetWorldTransform(g)
            Gdip_DeleteBrush(brush)
            Gdip_DeletePen(pen)
        }
    }

    ; 图标之间的空白必须穿透，否则这块透明窗口会挡住桌宠的摸头、拖动。
    _HitTest(wParam, lParam, msg, hwnd) {
        if (!this.Visible || hwnd != this.Hwnd)
            return
        sx := lParam & 0xFFFF
        sy := (lParam >> 16) & 0xFFFF
        if (sx > 0x7FFF)
            sx -= 0x10000
        if (sy > 0x7FFF)
            sy -= 0x10000
        idx := this._Hit(sx - this.X, sy - this.Y)
        return idx ? 1 : -1
    }
}

; 复用主窗的工具和权限。临时消息只在当前请求的工具轮次之间传递。
class PetChatPopup {
    static ui := 0
    static Tab := 0
    static Messages := []
    static FromWake := false
    static Draft := 0
    static MicHeld := false
    static Voice := 0

    static Show(*) {
        if !PetHost.Enabled || PetHost.Hidden
            return
        if this.ui {
            this.Focus()
            return
        }
        main := XAML_Generator("Grid")
        main.Rows("*", "Auto")
        editor := main.Add("Grid").Margin("12,10,12,0")
        editor.Add("TextBox").Name("PetInput").Style("{StaticResource RmtMultiLineTextBox}").Padding("5,4")
        editor.Add("Grid", '<TextBlock Text="' EscapeXamlXml(GetLang("输入指令或问题…")) '" Margin="12,9" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}">'
            . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
            . '<Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=PetInput}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
            . '</Style></TextBlock.Style></TextBlock>').IsHitTestVisible("False")
        row := main.Add("Grid").Grid_Row(1).Margin("12,8,12,12")
        row.Cols("*", "Auto", "Auto")
        row.Add("TextBlock").Name("PetVoiceStatus").Text(GetLang("临时对话，不保存记录"))
            .VerticalAlignment("Center").TextTrimming("CharacterEllipsis").Foreground("{DynamicResource TextSub}")
        mic := row.Add("Button").Name("PetMic").Grid_Column(1).Margin("8,0,0,0").MinHeight(32).Padding("8,2")
            .ToolTip(GetLang("语音输入")).Add("StackPanel").Orientation("Horizontal")
        mic.Add("TextBlock").Name("PetMicIcon").FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Text(Chr(0xE720)).VerticalAlignment("Center")
        mic.Add("TextBlock").Name("PetMicLabel").Text(GetLang("语音输入")).Margin("5,0,0,0").VerticalAlignment("Center")
        row.Add("Button").Name("PetSend").Grid_Column(2).Margin("8,0,0,0").MinWidth(64).MinHeight(32)
            .Content(GetLang("发送")).ToolTip("Enter：" GetLang("发送"))
        this.ui := XamlWin.Create(GetLang("若小兔"), main, 460, 200)
        this.ui.xaml := StrReplace(this.ui.xaml, 'ShowInTaskbar="False"', 'ShowInTaskbar="False" Topmost="True" MinWidth="360" MinHeight="160"')
        this.Voice := VoiceInput()
        this.Voice.OnText := XamlWin.BindCurrent(this, "OnVoiceText")
        this.Voice.OnState := XamlWin.BindCurrent(this, "OnVoiceState")
        this.Voice.OnNotify := XamlWin.BindCurrent(this, "OnVoiceNotify")
        for entry in [["PetMic","Click","ToggleVoice"], ["Window","Closing","Closed"], ["Window","LoadedHwnd","Loaded"],
            ["Window","PreviewKeyDown:Escape","Close"],
            ["PetInput","PreviewKeyDown:Return","Submit"], ["PetSend","Click","Submit"]]
            this.ui.OnEvent(entry[1], entry[2], XamlWin.BindCurrent(this, entry[3]))
        if !XamlWin.Open(this.ui)
            this.Closed()
    }

    static Loaded(*) {
        XamlWin.OnLoadTheme(this.ui)
        this.VoiceStatus("")
        try this.Voice.Warmup()
        this.Refresh()
        this.Focus()
    }

    static Focus() {
        hwnd := this.ui.wpfHwnd
        host := WinExist("ahk_class RMT_PetHost")
        if !hwnd || !host
            return
        WinGetPos(&x, &y, &w, &h, "ahk_id " host)
        WinGetPos(, , &pw, &ph, "ahk_id " hwnd)
        area := PetButtons.Instance._WorkArea(x+w//2, y+h//2)
        left := x - pw + Round(w*.12)
        right := x + Round(w*.88)
        px := left >= area[1] || right+pw > area[3] ? left : right
        py := y + (h-ph)//2
        WinMove(Max(area[1], Min(px, area[3]-pw)), Max(area[2], Min(py, area[4]-ph)), , , "ahk_id " hwnd)
        try WinActivate("ahk_id " hwnd)
        this.ui.Update("PetInput", "Focus", "True")
    }

    static Close(*) {
        if this.ui
            try this.ui.Update("Window", "Close", "")
    }

    static Closed(*) {
        if this.Draft
            PetHost.Signal("VoiceCancel")
        this.Draft := 0
        this.ui := 0
        try {
            if this.Voice
                this.Voice.Close()
        } finally {
            this.Voice := 0
            this.ReleaseMic()
        }
    }

    static ReleaseMic() {
        if this.MicHeld {
            this.MicHeld := false
            PetChat._ReleaseMic()
        }
    }

    static VoiceStatus(text) {
        label := text == "" ? GetLang("临时对话，不保存记录") : text
        this.ui.Update("PetVoiceStatus", "Text", label)
        this.ui.Update("PetVoiceStatus", "ToolTip", label)
        this.ui.Update("PetVoiceStatus", "Foreground", text == "" ? "{DynamicResource TextSub}" : "{DynamicResource TextMain}")
    }

    static Dictating() => this.Voice && (this.Voice.IsRecording() || this.Voice.IsWaiting())

    static Stop() {
        if this.FromWake
            PetChat.Abort()
        else if this.Tab
            MyMainWin._AiCancelFromUser(this.Tab)
        else if this.Dictating()
            this.ToggleVoice()
        else
            PetChat.Abort()
    }

    static ToggleVoice(*) {
        if this.Tab
            return
        if this.Dictating() {
            this.VoiceStatus("")
            this.Voice.Toggle()
            return
        }
        if PetChat.IsBusy()
            PetChat.Abort()
        this.Draft := 0
        this.VoiceStatus(GetLang("正在加载识别模型…"))
        this.Voice.deviceId := PetMicrophones.Current()
        ; 和唤醒对话一样，听写期间暂停关键词监听，结束或关窗后归还麦克风。
        PetChat._TakeMic()
        this.MicHeld := true
        try {
            if !this.Voice.Start() && this.MicHeld {
                this.ReleaseMic()
                this.VoiceStatus(GetLang("语音引擎未就绪"))
            }
        } catch as e {
            this.Voice.CancelWait()
            this.OnVoiceNotify("startFailed", e.Message)
        }
    }

    static OnVoiceState(state) {
        recording := state == "recording"
        if recording {
            this.Draft := VoiceDraft(this.ui, "PetInput")
            PetHost.Signal("Hear")
            this.VoiceStatus(GetLang("正在聆听…"))
        } else {
            this.ReleaseMic()
            if this.Draft {
                heard := this.Draft.last != ""
                PetHost.Signal(heard ? "Heard" : "VoiceCancel")
                this.VoiceStatus(heard ? "" : GetLang("未识别到文字"))
            }
            this.Draft := 0
        }
        this.ui.Update("PetMicIcon", "Text", Chr(recording ? 0xE71A : 0xE720))
        this.ui.Update("PetMicLabel", "Text", recording ? GetLang("停止录音") : GetLang("语音输入"))
        this.ui.Update("PetMic", "ToolTip", recording ? GetLang("停止录音") : GetLang("语音输入"))
        this.ui.Update("PetInput", "Focus", "True")
    }

    static OnVoiceText(text) {
        if this.Draft
            this.Draft.Render(text)
    }

    static OnVoiceNotify(key, detail := "") {
        if key == "loading" {
            this.ui.Update("PetMic", "ToolTip", GetLang("正在加载识别模型…"))
        } else if key == "loadFailed" || key == "startFailed" {
            this.OnVoiceState("idle")
            this.VoiceStatus(key == "loadFailed" ? GetLang("语音模型加载失败，请重试")
                : GetLang("开始录音失败：") InitSttEngine()._ErrText(detail, false))
        }
    }

    static Refresh() {
        if !this.ui
            return
        this.ui.Update("PetSend", "Content", this.Tab ? GetLang("停止") : GetLang("发送"))
        this.ui.Update("PetSend", "ToolTip", this.Tab ? GetLang("停止") : "Enter：" GetLang("发送"))
        this.ui.Update("PetInput", "IsReadOnly", this.Tab ? "True" : "False")
        this.ui.Update("PetMic", "IsEnabled", this.Tab ? "False" : "True")
    }

    static Submit(state, ctrl, *) {
        if this.Tab {
            if ctrl == "PetSend"
                this.Stop()
            return
        }
        if this.Voice.IsWaiting()
            this.ToggleVoice()
        if this.Voice.IsRecording()
            this.Voice.Commit()
        text := Trim(this.ui.Query("PetInput"), " `t`r`n")
        if text == ""
            return
        if !MainWinHwndReady() {
            RefreshGui()
            WaitMainWinReady(XamlWin.BindCurrent(this, "Submit", state, ctrl))
            return
        }
        if PetChat.State == "speaking"
            PetChat.Abort()
        MyMainWin.SendPetChat(text)
    }

    static Begin(t, fromWake := false) {
        this.Tab := t
        this.FromWake := fromWake
        this.Messages := fromWake ? PetChat.History.Clone() : []
        if fromWake {
            try this.Refresh()
        } else {
            this.Close()
            PetChat._Bubble(GetLang("正在思考…"), 60000, "", false, "Chat")
        }
    }

    static Finish(t, text, success := true, showResult := true) {
        if this.Tab != t
            return
        this.Messages := []
        this.Tab := 0
        wake := this.FromWake
        this.FromWake := false
        try this.Refresh()
        PetChat.TaskFinished(text, success, wake, showResult)
    }
}
