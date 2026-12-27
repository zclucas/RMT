#Requires AutoHotkey v2.0
; 桌宠悬浮按钮条。挂在桌宠窗口左上角，竖排，桌宠2有独立圆形底色。
;
; 为什么自绘：宿主整窗用 UpdateLayeredWindow 画，AHK 控件画不进分层窗口；
; 这里同样用一层独立分层窗口 + GDI+ 自绘，按钮之间全透明，
; 空白处交给 WM_NCHITTEST 返回 HTTRANSPARENT，点击照旧落到桌宠身上。
;
; 生命周期跟着桌宠走：宿主就绪才开始画，宿主没了、桌宠开关关了自动收摊。
class L2dButtons {
    static First {
        get {
            static bar := L2dButtons(false)
            return bar
        }
    }
    static Second {
        get {
            static bar := L2dButtons(true)
            return bar
        }
    }

    __New(second) {
        this.Secondary := second
        this.Host := second ? Pet2Host : L2dHost
        this.HostClass := second ? "ahk_class RMT_Pet2Host" : "ahk_class RMT_L2dHost"
        this.Timer := ObjBindMethod(this, "_Tick")
    }

    ShadowColor := 0xB0000000
    GlyphFont := "Segoe MDL2 Assets"

    BackColor := 0xFF9873CE
    BackHover := 0xFFB79DDE
    BackPressed := 0xFF74579F

    ApplyPalette(accent, colors := 0) {
        slot(id, fallback) => colors ? AppThemeUtil.ResolveColor(colors, "Theme_Color" id) : fallback
        argb(hex) => Integer("0xFF" SubStr(hex, -6))
        ink := argb(slot("14", "#FFFFFFFF"))
        text := slot("10", "#FF191525")
        foreground(bg) {
            for candidate in [ink, argb(text), argb(slot("06", "#FFFFFFFF"))]
                if AppThemeUtil._ContrastOn(bg, candidate) >= 3
                    return candidate
            return AppThemeUtil._ContrastOn(bg, 0xFFFFFF) >= 3 ? 0xFFFFFFFF : 0xFF191525
        }
        this.BackColor := argb(accent)
        hover := slot("02", AppThemeUtil.BlendRgb(accent, "#FFFFFFFF", 0.28))
        this.BackHover := argb(hover)
        this.BackPressed := argb(AppThemeUtil.BlendRgb(hover, text, 0.26))
        this.ChatColors := Map()
        for state, id in Map("listening", "16", "followup", "20", "speaking", "15", "thinking", "17") {
            bg := argb(slot(id, hover))
            this.ChatColors[state] := {bg: bg, fg: foreground(bg)}
        }
        this.IconColor := foreground(this.BackColor)
        this.HoverColor := foreground(this.BackHover)
        this.PressColor := foreground(this.BackPressed)
        this.IconDimColor := (this.IconColor & 0xFFFFFF) | 0xA0000000
        this.Dirty := true
    }

    ChatColors := Map()
    IconColor := 0xFFFFFFFF
    IconDimColor := 0xFFA0A0A0
    HoverColor := 0xFF6FC3FF
    PressColor := 0xFFBFE6FF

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
    HideAt := 0
    LastSpeaking := false
    LastChat := ""
    Token := 0
    Hooked := false
    ; 麦克风按钮的按住/点按判定：按住超过这么久，松手就收尾
    MicIndex := 1
    MicHoldMs := 350
    DownAt := 0
    WasListening := false

    ; ===== 生命周期 =====

    Start() {
        global MainSoftData
        if (this.Secondary ? !MainSoftData.Pet2ShowButtons : !MainSoftData.L2dShowButtons)
            return false
        if (this.Hwnd && DllCall("IsWindow", "Ptr", this.Hwnd))
            return true
        this.Dpi := A_ScreenDPI / 96
        this.BtnSize := Round(24 * this.Dpi)
        this.Gap := Round(4 * this.Dpi)
        this.Edge := Round(4 * this.Dpi)
        this._InitItems()
        if (this.Items.Length < 1)
            return false
        this.W := this.BtnSize + this.Edge * 2
        this.H := this.Items.Length * this.BtnSize + (this.Items.Length - 1) * this.Gap + this.Edge * 2
        this.Token := Gdip_Startup()
        if (!this.Token)
            return false
        this._SelectGlyphFont()
        this._CreateWindow()
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
        this.HideAt := 0
        this.LastSpeaking := TtsVoiceShared().IsSpeaking()
        this.Dirty := true
        ; 每个按钮条持有固定的绑定回调，避免相互取消定时器。
        SetTimer(this.Timer, this.Secondary ? 60 : 100)
        return true
    }

    Close() {
        this._CancelPress()
        SetTimer(this.Timer, 0)
        ToolTip()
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
        this.HideAt := 0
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
    _SelectGlyphFont() {
        if this.Secondary && (family := Gdip_FontFamilyCreate("Segoe Fluent Icons")) {
            this.GlyphFont := "Segoe Fluent Icons"
            Gdip_DeleteFontFamily(family)
        }
    }

    _InitItems() {
        this.Items := []
        ; 对话：点一下开麦，说完自动接模型；再说一句就打断。颜色跟着会话状态走。
        this.Items.Push({
            glyph: Chr(0xE720),
            tip: GetLang("对话"),
            color: () => (L2dChat.State == "listening") ? 0xFFFF6B6B
                : (L2dChat.State == "followup" ? 0xFF70E0A0
                : (L2dChat.State == "speaking" ? 0xFFFFC766
                : (L2dChat.State == "thinking" ? 0xFF6FC3FF : 0)))
        })
        this.Items.Push({
            glyph: Chr(0xE71A),
            tip: GetLang("停止"),
            enabled: () => L2dChat.IsBusy() || TtsVoiceShared().IsSpeaking(),
            act: (*) => L2dChat.Abort()
        })
        ; 静音：图标跟着总开关走（喇叭 / 划掉的喇叭）。
        this.Items.Push({
            glyph: () => Chr(TtsVoiceShared().enabled ? 0xE767 : 0xE74F),
            tip: GetLang("静音"),
            act: (*) => this._ToggleMute()
        })
        if !this.Secondary {
            ; 动作与表情直接发管道：L2dHost.Motion 有"同一状态不重复"的守卫，绕开它。
            this.Items.Push({
                glyph: Chr(0xE768),
                tip: GetLang("动作"),
                act: (*) => this.Host.Send(Map("cmd", "motion", "name", ["Nod", "Shake"][Random(1, 2)]))
            })
            this.Items.Push({
                glyph: Chr(0xE76E),
                tip: GetLang("表情"),
                act: (*) => this.Host.Send(Map("cmd", "expression"
                    , "name", ["smile", "shy", "surprised", "angry"][Random(1, 4)]))
            })
        }
        this.Items.Push({
            glyph: Chr(0xE711),
            tip: GetLang("关闭"),
            act: (*) => this._HidePet()
        })
    }

    _ToggleMute() {
        voice := TtsVoiceShared()
        voice.SetEnabled(!voice.enabled)
        this.Dirty := true
    }

    ; 与桌宠热键同义：关掉开关、写回配置、收摊。
    _HidePet() {
        if this.Host.Enabled
            (this.Secondary ? OnPet2Hotkey() : OnL2dMascotHotkey())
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
            this.Hooked := true
        }
    }

    _Show() {
        this.Visible := true
        this.Dirty := true
        this._Paint()
        try this.GuiObj.Show("NA x" this.X " y" this.Y " w" this.W " h" this.H)
        ; 显示期间跑快一点：拖动桌宠时按钮条才跟得上，隐藏后降回低频看家。
        SetTimer(this.Timer, this.Secondary ? 20 : 30)
    }

    _Hide() {
        this._CancelPress()
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
        ToolTip()
        try this.GuiObj.Hide()
        SetTimer(this.Timer, this.Secondary ? 60 : 100)
    }

    ; ===== 跟随与交互 =====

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
            if (this.Pressed == this.MicIndex)
                this._OnUp(0, 0, 0, this.Hwnd)
            else {
                this.Pressed := 0
                this.Dirty := true
            }
        }

        speaking := TtsVoiceShared().IsSpeaking()
        if (speaking != this.LastSpeaking) {
            this.LastSpeaking := speaking
            this.Dirty := true
        }
        ; 会话状态一变（正在听 / 正在想）就重画，麦克风按钮的颜色靠它更新。
        if (L2dChat.State != this.LastChat) {
            this.LastChat := L2dChat.State
            this.Dirty := true
        }

        WinGetPos(&hx, &hy, &hw, &hh, "ahk_id " host)
        ; 位置变了就得重画：_Place 只算坐标，窗口真正跟过去是 _Paint 里
        ; UpdateLayeredWindow 带新 x/y 完成的。不置脏，拖动桌宠时按钮条就停在原地。
        oldX := this.X, oldY := this.Y
        this._Place(hx, hy, hw, hh)
        if (this.X != oldX || this.Y != oldY)
            this.Dirty := true
        ; 宿主是 TOPMOST：把按钮条插到 host「之后」等于压在宿主下面，会被盖住。
        ; 用 HWND_TOPMOST(-1) 让按钮条回到最顶层，每拍压一次抵消宿主的置顶。
        if (this.Visible)
            try DllCall("SetWindowPos", "Ptr", this.Hwnd, "Ptr", -1
                , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0013)

        MouseGetPos(&mx, &my)
        margin := Round(6 * this.Dpi)
        overHost := mx >= hx - margin && mx < hx + hw + margin
            && my >= hy - margin && my < hy + hh + margin
        overBar := this.Visible
            && mx >= this.X && mx < this.X + this.W
            && my >= this.Y && my < this.Y + this.H

        if (overHost || overBar || this.Pressed) {
            this.HideAt := 0
            if (!this.Visible)
                this._Show()
        } else if (this.Visible) {
            if (!this.HideAt)
                this.HideAt := A_TickCount + (this.Secondary ? 500 : 700)
            else if (A_TickCount >= this.HideAt) {
                this.HideAt := 0
                this._Hide()
            }
        }

        index := overBar ? this._Hit(mx - this.X, my - this.Y) : 0
        if (index != this.Hover) {
            this.Hover := index
            this.Dirty := true
            if (index)
                ToolTip(this.Items[index].tip, mx + 16, my + 20)
            else
                ToolTip()
        }

        if (this.Dirty && this.Visible)
            this._Paint()
    }

    ; 桌宠2按可见内容左侧居中，避开顶部气泡区。
    _Place(hx, hy, hw, hh) {
        if this.Secondary {
            contentHeight := Round(hw * 0.82)
            x := hx - this.W + Round(hw * 0.07)
            y := hy + hh - Round((contentHeight + this.H) / 2)
        } else {
            x := hx + Round(hw * 0.32)
            y := hy + (56 * A_ScreenDPI + 48) // 96 + Round(4 * this.Dpi)
        }
        area := this._WorkArea(hx + hw // 2, hy + hh // 2)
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

    _CancelPress() {
        if (this.Pressed == this.MicIndex)
            L2dChat.ReleaseMic(false, true)
        this.Pressed := 0
    }

    _OnDown(wParam, lParam, msg, hwnd) {
        if (!this.Visible || !hwnd || hwnd != this.Hwnd)
            return
        MouseGetPos(&mx, &my)
        index := this._Hit(mx - this.X, my - this.Y)
        if (index < 1)
            return
        this.Pressed := index
        this.DownAt := A_TickCount
        ; 麦克风：按下就开麦。点一下和按住说的区别只在松手时怎么收
        if (index == this.MicIndex) {
            this.WasListening := L2dChat.State == "listening"
            L2dChat.PressMic()
        }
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
        MouseGetPos(&mx, &my)
        if (this._Hit(mx - this.X, my - this.Y) != index || hwnd != this.Hwnd) {
            if (index == this.MicIndex)
                L2dChat.ReleaseMic(false, true)
            this._Paint()
            return
        }
        item := this.Items[index]
        this._Paint()
        if (index == this.MicIndex) {
            dur := A_TickCount - this.DownAt
            L2dChat.ReleaseMic(dur >= this.MicHoldMs || this.WasListening)
            return 0
        }
        if (!item.HasProp("enabled") || item.enabled.Call())
            try item.act.Call(item)
        return 0
    }

    ; ===== 绘制 =====

    _Paint() {
        if (!this.Hwnd || !this.Token)
            return
        this.Dirty := false
        hdc := CreateCompatibleDC()
        if (!hdc)
            return
        hbm := 0, old := 0, bmp := 0, g := 0
        try {
            bits := 0
            hbm := CreateDIBSection(this.W, this.H, hdc, 32, &bits)
            if (!hbm || !bits)
                return
            old := SelectObject(hdc, hbm)
            bmp := Gdip_CreateBitmap(this.W, this.H, 0x0026200A)
            if (!bmp)
                return
            g := Gdip_GraphicsFromImage(bmp)
            if (!g)
                return
            this._Draw(g)
            Gdip_DeleteGraphics(g)
            g := 0
            ; 分层窗口要预乘 alpha：按 PARGB 取回像素再铺到 DIB 上，
            ; 直接拿 ARGB 会让图标边缘在浅色壁纸上发白。
            ; DIB 是自底向上存的，GDI+ 给的是自上而下，必须逐行倒着铺，否则整块图上下翻转。
            stride := 0, scan0 := 0, data := 0
            if (Gdip_LockBits(bmp, 0, 0, this.W, this.H, &stride, &scan0, &data, 1, 0x000E200B) == 0 && scan0) {
                rowBytes := this.W * 4
                loop this.H {
                    DllCall("RtlMoveMemory"
                        , "Ptr", bits + (this.H - A_Index) * rowBytes
                        , "Ptr", scan0 + (A_Index - 1) * stride
                        , "UPtr", rowBytes)
                }
                Gdip_UnlockBits(bmp, &data)
            }
            UpdateLayeredWindow(this.Hwnd, hdc, this.X, this.Y, this.W, this.H, 255)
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
        fontSize := Round(14 * this.Dpi)
        for index, item in this.Items {
            by := this.Edge + (index - 1) * step
            chat := this.Secondary && item.HasProp("color") && index != this.Pressed && index != this.Hover
                ? this.ChatColors.Get(L2dChat.State, 0) : 0
            if this.Secondary {
                bg := chat ? chat.bg : index == this.Pressed ? this.BackPressed : (index == this.Hover ? this.BackHover : this.BackColor)
                brush := Gdip_BrushCreateSolid(bg)
                try Gdip_FillEllipse(g, brush, this.Edge, by, this.BtnSize, this.BtnSize)
                finally Gdip_DeleteBrush(brush)
            }
            on := !item.HasProp("enabled") || item.enabled.Call()
            color := (index == this.Pressed) ? this.PressColor
                : (index == this.Hover) ? this.HoverColor
                : (on ? this.IconColor : this.IconDimColor)
            if chat
                color := chat.fg
            else if (!this.Secondary && index != this.Pressed && index != this.Hover && item.HasProp("color")) {
                custom := item.color.Call()
                if (custom)
                    color := custom
            }
            glyph := IsObject(item.glyph) ? item.glyph.Call() : item.glyph
            ; 不用 vCenter：Gdip_TextToGraphics 的垂直居中分支对浮点高度会抛 Integer 错，
            ; 这里按字号自己算基线，图标字形高度约为 1.2 倍字号。
            glyphHeight := this.GlyphFont == "Segoe Fluent Icons" ? fontSize : fontSize * 1.2
            gy := by + Round((this.BtnSize - glyphHeight) / 2)
            if !this.Secondary {
                shadow := Max(1, Round(this.Dpi))
                for offset in [[-shadow, 0], [shadow, 0], [0, -shadow], [0, shadow]]
                    this._Glyph(g, glyph, this.Edge + offset[1], gy + offset[2], fontSize, this.ShadowColor)
            }
            this._Glyph(g, glyph, this.Edge, gy, fontSize, color)
        }
    }

    _Glyph(g, glyph, x, y, fontSize, color) {
        Gdip_TextToGraphics(g, glyph
            , "x" x " y" y " w" this.BtnSize " h" fontSize * 2
                " Center c" Format("{:08X}", color) " s" fontSize
            , this.GlyphFont)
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
