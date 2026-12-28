#Requires AutoHotkey v2.0
; 桌宠悬浮按钮条。桌宠1悬停显示竖排按钮，桌宠2右键切换侧边按钮。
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
        bg := slot("06", "#FFF0F0F0")
        dark := AppThemeUtil.RgbLuma(bg) < 140
        this.BackColor := argb(bg)
        this.BorderColor := argb(slot("08", "#FFDAD6E2"))
        this.Accent := argb(accent)
        this.BackHover := argb(AppThemeUtil.ButtonStateBg(bg, accent, text, dark ? 0.30 : 0.22, 28))
        this.BackPressed := argb(AppThemeUtil.ButtonStateBg(bg, accent, text, dark ? 0.44 : 0.34, 45))
        this.ChatColors := Map()
        for state, id in Map("listening", "16", "followup", "20", "speaking", "15", "thinking", "17") {
            bg := argb(slot(id, accent))
            this.ChatColors[state] := {bg: bg, fg: foreground(bg)}
        }
        this.IconColor := argb(text)
        this.TipDirty := true
        this.IconDimColor := (this.IconColor & 0xFFFFFF) | 0xA0000000
        this.Dirty := true
    }

    ChatColors := Map()
    IconColor := 0xFFFFFFFF
    IconDimColor := 0xFFA0A0A0
    HoverColor := 0xFF6FC3FF
    PressColor := 0xFFBFE6FF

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
        this.BtnSize := Round((this.Secondary ? 34 : 24) * this.Dpi)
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
        if this.Secondary && !this.HasOwnProp("BorderColor")
            this.ApplyPalette("#FF9873CE")
        if this.Secondary
            this._LoadIcons()
        this._CreateWindow()
        this.Visible := false
        this.Hover := 0
        this.Pressed := 0
        this.HideAt := 0
        this.LastSpeaking := TtsVoiceShared().IsSpeaking()
        this.Dirty := true
        ; 每个按钮条持有固定的绑定回调，避免相互取消定时器。
        if !this.Secondary
            SetTimer(this.Timer, 100)
        return true
    }

    Close() {
        this._CancelPress()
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
    ; Microsoft Fluent System Icons 20 Regular，轮廓按 200 单位保存。
    ; MIT 许可见 Docs/Licenses/Fluent-System-Icons.txt。
    _LoadIcons() {
        static outlines := Map(
            "chat", [
                "100,20|112,21|124,24|135,28|145,34|155,42|163,50|169,60|175,71|178,83|180,95|180,107|178,119|174,130|169,141|162,151|154,159|144,167|134,173|123,177|111,179|98,180|87,179|75,176|64,171|63,171|26,180|24,180|22,179|20,176|20,175|29,137|29,136|23,122|20,107|20,100|21,89|23,79|26,69|31,60|37,51|44,44|51,37|60,31|69,26|79,23|89,21|100,20",
                "100,30|91,31|82,32|73,35|65,39|51,50|40,65|35,73|32,81|31,90|30,99|31,109|32,117|35,126|39,134|40,137|32,168|62,160|64,160|66,161|75,166|86,169|96,170|107,170|117,168|127,165|137,160|145,153|153,146|159,137|164,128|168,118|170,107|170,97|169,86|166,76|161,66|155,57|148,49|140,43|131,37|121,33|111,31|100,30",
                "105,110|108,111|110,115|109,118|106,120|75,120|72,119|70,115|71,112|74,110|75,110|105,110",
                "125,80|128,81|130,85|129,88|126,90|75,90|72,89|70,85|71,82|74,80|75,80|125,80"],
            "mic", [
                "100,130|106,129|112,128|117,125|121,121|125,117|128,112|129,106|130,100|130,50|129,44|128,38|125,33|121,29|117,25|112,22|106,21|100,20|94,21|88,22|83,25|79,29|75,33|72,38|71,44|70,50|70,100|71,106|72,112|75,117|79,121|83,125|88,128|94,129|100,130",
                "100,120|92,119|86,114|81,108|80,100|80,50|81,42|86,36|92,31|100,30|108,31|114,36|119,42|120,50|120,100|119,108|114,114|108,119|100,120",
                "50,95|54,96|55,100|57,112|61,123|68,132|77,139|88,144|100,145|112,143|123,139|132,132|139,123|144,112|145,100|147,96|150,95|154,96|155,100|154,114|149,126|141,137|130,146|118,152|105,155|105,175|104,179|100,180|97,179|95,175|95,155|82,152|70,146|59,137|51,126|46,114|45,100|47,97|50,95"],
            "stop", [
                "155,40|159,41|160,45|160,155|159,159|155,160|45,160|41,159|40,155|40,45|41,41|45,40|155,40",
                "45,30|39,31|34,34|31,39|30,45|30,155|31,161|34,166|39,169|45,170|155,170|161,169|166,166|169,161|170,155|170,45|169,39|166,34|161,31|155,30|45,30"],
            "speaker_2", [
                "120,30|119,26|117,23|114,21|110,20|107,21|103,23|64,59|61,60|35,60|29,61|24,64|21,69|20,75|20,125|21,131|24,136|29,139|35,140|61,140|64,141|103,177|107,179|110,180|114,179|117,177|119,174|120,170|120,30",
                "71,66|110,30|110,170|71,134|66,131|61,130|35,130|31,129|30,125|30,75|31,71|35,70|61,70|66,69|71,66",
                "152,46|154,45|156,45|160,47|166,54|171,63|175,71|178,81|180,90|180,100|180,110|178,119|175,129|171,137|166,146|160,153|156,155|153,154|151,150|152,147|158,140|162,133|166,125|168,117|170,108|170,100|170,92|168,83|166,75|162,67|158,60|152,53|151,50|152,46",
                "141,129|139,126|139,122|143,112|145,100|143,88|139,78|138,75|139,72|141,70|143,70|146,71|148,72|153,86|154,93|155,100|154,107|153,114|148,128|144,130|142,130|141,129"],
            "speaker_mute", [
                "120,30|119,26|117,23|114,21|110,20|107,21|103,23|64,59|61,60|35,60|29,61|24,64|21,69|20,75|20,125|21,131|24,136|29,139|35,140|61,140|64,141|103,177|107,179|110,180|114,179|117,177|119,174|120,170|120,30",
                "71,66|110,30|110,170|71,134|66,131|61,130|35,130|31,129|30,125|30,75|31,71|35,70|61,70|66,69|71,66",
                "132,76|135,75|138,76|155,93|172,76|175,75|179,77|180,80|178,84|162,100|178,116|180,120|179,123|175,125|172,124|155,107|138,124|136,125|134,125|131,124|130,121|130,119|132,116|148,100|132,84|130,80|132,76"],
            "dismiss", [
                "41,42|42,42|45,40|48,41|100,93|152,42|155,40|158,41|158,42|160,45|159,48|107,100|158,152|160,155|159,158|158,158|155,160|152,159|100,107|48,158|45,160|42,159|42,158|40,155|41,152|93,100|42,48|40,45|41,42|42,42|41,42"])
        for name, contours in outlines {
            path := Gdip_CreatePath(1)
            for points in contours
                Gdip_AddPathPolygon(path, points)
            this.IconPaths[name] := path
        }
    }

    _InitItems() {
        this.Items := []
        if this.Secondary {
            this.Items.Push({glyph: "chat", tip: GetLang("对话"), act: (*) => this._OpenChat()})
        }
        this.MicIndex := this.Items.Length + 1
        ; 语音：点一下开麦，说完自动接模型；再说一句就打断。颜色跟着会话状态走。
        this.Items.Push({
            glyph: this.Secondary ? "mic" : Chr(0xE720),
            tip: this.Secondary ? GetLang("语音") : GetLang("对话"),
            color: () => (L2dChat.State == "listening") ? 0xFFFF6B6B
                : (L2dChat.State == "followup" ? 0xFF70E0A0
                : (L2dChat.State == "speaking" ? 0xFFFFC766
                : (L2dChat.State == "thinking" ? 0xFF6FC3FF : 0)))
        })
        this.Items.Push({
            glyph: this.Secondary ? "stop" : Chr(0xE71A),
            tip: GetLang("停止"),
            enabled: () => L2dChat.IsBusy() || TtsVoiceShared().IsSpeaking(),
            act: (*) => L2dChat.Abort()
        })
        ; 静音：图标跟着总开关走（喇叭 / 划掉的喇叭）。
        this.Items.Push({
            glyph: () => this.Secondary ? (TtsVoiceShared().enabled ? "speaker_2" : "speaker_mute")
                : Chr(TtsVoiceShared().enabled ? 0xE767 : 0xE74F),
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
            glyph: this.Secondary ? "dismiss" : Chr(0xE711),
            tip: GetLang("关闭"),
            act: (*) => this._HidePet()
        })
    }

    _OpenChat() {
        this._Hide()
        ; 退出鼠标消息回调后再恢复主窗，沿用若小兔的指令权限、历史和草稿。
        SetTimer((*) => (RefreshGui(), WaitMainWinReady((*) => MyMainWin.OpenPetChat())), -1)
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
            if this.Secondary
                OnMessage(0x82B2, ObjBindMethod(this, "_ToggleBar")) ; Pet2Host WM_APP + 0x2B2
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
        this._HideTip()
        try this.GuiObj.Hide()
        SetTimer(this.Timer, this.Secondary ? 0 : 100)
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

        if this.Secondary {
            ; 允许从角色跨过空白区移到按钮条，移出时不自动收起。
            if !this.Pressed && (GetKeyState("Escape", "P") || (!overBar && (GetKeyState("LButton", "P")
                || (!overHost && GetKeyState("RButton", "P"))))) {
                this._Hide()
                return
            }
        } else if (overHost || overBar || this.Pressed) {
            this.HideAt := 0
            if (!this.Visible)
                this._Show()
        } else if (this.Visible) {
            if (!this.HideAt)
                this.HideAt := A_TickCount + 700
            else if (A_TickCount >= this.HideAt) {
                this.HideAt := 0
                this._Hide()
            }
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
                if this.Secondary
                    this._ShowTip(index)
                else
                    ToolTip(this.Items[index].tip, mx + 16, my + 20)
            }
        }

        if (this.Dirty && this.Visible)
            this._Paint()
    }

    _HideTip() {
        if this.TipGui {
            this.TipGui.Destroy()
            this.TipGui := 0
        } else if !this.Secondary
            ToolTip()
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
        area := this._WorkArea(hx + hw // 2, hy + (this.Secondary ? hh - hw // 2 : hh // 2))
        if this.Secondary {
            left := hx + Round(hw * 0.17) - Round(4 * this.Dpi) - this.W
            right := hx + Round(hw * 0.83) + Round(10 * this.Dpi)
            this.OnLeft := left >= area[1] || right + this.W > area[3]
            x := this.OnLeft ? left : right
            y := hy + hh - Round(hw * (284 - 34) * 1.05 / 320)
        } else {
            x := hx + Round(hw * 0.32)
            y := hy + (56 * A_ScreenDPI + 48) // 96 + Round(4 * this.Dpi)
        }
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
        CoordMode("Mouse", "Screen")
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
        CoordMode("Mouse", "Screen")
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
        fontSize := Round((this.Secondary ? 21 : 14) * this.Dpi)
        if this.Secondary
            this._Box(g, 0, 0, this.W, this.H, 9, this.BackColor, this.BorderColor)
        for index, item in this.Items {
            pos := this.Edge + (index - 1) * step
            on := !item.HasProp("enabled") || item.enabled.Call()
            glyph := IsObject(item.glyph) ? item.glyph.Call() : item.glyph
            if this.Secondary {
                active := on && (index == this.Pressed || index == this.Hover)
                chat := index == this.MicIndex && !active ? this.ChatColors.Get(L2dChat.State, 0) : 0
                bg := chat ? chat.bg : active ? (index == this.Pressed ? this.BackPressed : this.BackHover) : this.BackColor
                this._Box(g, this.Edge, pos, this.BtnSize, this.BtnSize, 5, bg, active ? this.Accent : this.BorderColor)
                color := chat ? chat.fg : on ? this.IconColor : this.IconDimColor
                this._FluentGlyph(g, glyph, pos, fontSize, color)
                continue
            }
            by := pos
            color := (index == this.Pressed) ? this.PressColor
                : (index == this.Hover) ? this.HoverColor
                : (on ? this.IconColor : this.IconDimColor)
            if (index != this.Pressed && index != this.Hover && item.HasProp("color")) {
                custom := item.color.Call()
                if (custom)
                    color := custom
            }
            ; 不用 vCenter：Gdip_TextToGraphics 的垂直居中分支对浮点高度会抛 Integer 错，
            ; 这里按字号自己算基线，图标字形高度约为 1.2 倍字号。
            gy := by + Round((this.BtnSize - fontSize * 1.2) / 2)
            shadow := Max(1, Round(this.Dpi))
            for offset in [[-shadow, 0], [shadow, 0], [0, -shadow], [0, shadow]]
                this._Glyph(g, glyph, this.Edge + offset[1], gy + offset[2], fontSize, this.ShadowColor)
            this._Glyph(g, glyph, this.Edge, gy, fontSize, color)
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
