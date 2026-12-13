#Requires AutoHotkey v2.0

; ============================================================================
; SubtitleOverlay.ahk - White-themed topmost floating subtitle overlay
; Features:
;   - Topmost borderless white card UI
;   - History subtitle scrollback via mouse wheel
;   - Real-time font size adjustment (Ctrl + Wheel or IncreaseFontSize/DecreaseFontSize)
;   - Click-through toggle (WS_EX_TRANSPARENT)
;   - Drag-to-move when not in click-through mode
; ============================================================================

class SubtitleOverlay {
    static MAX_HISTORY := 200
    static MIN_FONT_SIZE := 10
    static MAX_FONT_SIZE := 36
    static DEFAULT_FONT_SIZE := 16

    _gui := unset
    _txtHeader := unset
    _txtTranslated := unset
    _txtSource := unset

    _history := []
    _viewOffset := 0        ; 0 = latest, >0 = scrolled back N items
    _fontSize := 16
    _clickThrough := false
    _width := 680
    _height := 130

    _wheelHandler := unset
    _lbuttonHandler := unset

    __New(width := 680, height := 130, fontSize := 16) {
        this._width := width
        this._height := height
        this._fontSize := Clamp(fontSize, SubtitleOverlay.MIN_FONT_SIZE, SubtitleOverlay.MAX_FONT_SIZE)
        this._BuildGui()
    }

    __Delete() {
        this.Destroy()
    }

    Hwnd => (this.HasProp("_gui") && this._gui) ? this._gui.Hwnd : 0

    Show(x := unset, y := unset) {
        if (!this.HasProp("_gui") || !this._gui) {
            return
        }
        if IsSet(x) && IsSet(y) {
            this._gui.Show("NoActivate x" x " y" y " w" this._width " h" this._height)
        } else {
            ; Default: bottom-center of primary monitor
            MonitorGetWorkArea(1, &left, &top, &right, &bottom)
            posX := left + Integer((right - left - this._width) / 2)
            posY := bottom - this._height - 48
            this._gui.Show("NoActivate x" posX " y" posY " w" this._width " h" this._height)
        }
    }

    Hide() {
        if (this.HasProp("_gui") && this._gui) {
            this._gui.Hide()
        }
    }

    Destroy() {
        if (this.HasProp("_wheelHandler") && this._wheelHandler) {
            OnMessage(0x020A, this._wheelHandler, 0)
            this._wheelHandler := unset
        }
        if (this.HasProp("_lbuttonHandler") && this._lbuttonHandler) {
            OnMessage(0x0201, this._lbuttonHandler, 0)
            this._lbuttonHandler := unset
        }
        if (this.HasProp("_gui") && this._gui) {
            try this._gui.Destroy()
            this._gui := unset
        }
    }

    AddSubtitle(translatedText, sourceText := "", meta := "") {
        this._history.Push({
            translated: translatedText,
            source: sourceText,
            meta: meta
        })
        if (this._history.Length > SubtitleOverlay.MAX_HISTORY) {
            this._history.RemoveAt(1)
        }
        ; Auto-follow latest if user was at the bottom
        if (this._viewOffset = 0) {
            this._RenderCurrent()
        } else {
            this._viewOffset += 1
            this._UpdateHeader()
        }
    }

    Clear() {
        this._history := []
        this._viewOffset := 0
        this._RenderCurrent()
    }

    ScrollHistory(delta) {
        if (this._history.Length = 0) {
            return
        }
        ; delta > 0 (wheel up) -> older; delta < 0 (wheel down) -> newer
        newOffset := this._viewOffset + (delta > 0 ? 1 : -1)
        maxOffset := this._history.Length - 1
        this._viewOffset := Clamp(newOffset, 0, maxOffset)
        this._RenderCurrent()
    }

    IncreaseFontSize(step := 2) {
        this.SetFontSize(this._fontSize + step)
    }

    DecreaseFontSize(step := 2) {
        this.SetFontSize(this._fontSize - step)
    }

    SetFontSize(newSize) {
        clamped := Clamp(newSize, SubtitleOverlay.MIN_FONT_SIZE, SubtitleOverlay.MAX_FONT_SIZE)
        if (clamped = this._fontSize) {
            return
        }
        this._fontSize := clamped
        if (this.HasProp("_gui") && this._gui) {
            this._txtTranslated.SetFont("s" this._fontSize " Bold c111827", "Microsoft YaHei UI")
            srcSize := Max(9, this._fontSize - 5)
            this._txtSource.SetFont("s" srcSize " Norm c6B7280", "Microsoft YaHei UI")
            this._UpdateHeader()
        }
    }

    ToggleClickThrough() {
        this.SetClickThrough(!this._clickThrough)
        return this._clickThrough
    }

    SetClickThrough(enabled) {
        this._clickThrough := !!enabled
        if (!this.HasProp("_gui") || !this._gui) {
            return
        }
        if (this._clickThrough) {
            WinSetExStyle("+0x20", this._gui.Hwnd)  ; WS_EX_TRANSPARENT
            WinSetTransparent(215, this._gui.Hwnd)
        } else {
            WinSetExStyle("-0x20", this._gui.Hwnd)
            WinSetTransparent(245, this._gui.Hwnd)
        }
        this._UpdateHeader()
    }

    ; ------------------------------------------------------------------------
    ; Internal UI construction & message handlers
    ; ------------------------------------------------------------------------
    _BuildGui() {
        this._gui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x80000", "RMT Subtitle Overlay")
        this._gui.BackColor := "FFFFFF"
        this._gui.MarginX := 16
        this._gui.MarginY := 10

        this._txtHeader := this._gui.AddText("x16 y8 w" (this._width - 32) " h18 c6B7280 +0x200", "")
        this._txtHeader.SetFont("s9 Norm", "Microsoft YaHei UI")

        this._txtTranslated := this._gui.AddText("x16 y30 w" (this._width - 32) " h62 c111827", "等待字幕輸入...")
        this._txtTranslated.SetFont("s" this._fontSize " Bold", "Microsoft YaHei UI")

        srcSize := Max(9, this._fontSize - 5)
        this._txtSource := this._gui.AddText("x16 y96 w" (this._width - 32) " h24 c6B7280", "")
        this._txtSource.SetFont("s" srcSize " Norm", "Microsoft YaHei UI")

        WinSetTransparent(245, this._gui.Hwnd)

        this._wheelHandler := this._OnMouseWheel.Bind(this)
        this._lbuttonHandler := this._OnLButtonDown.Bind(this)
        OnMessage(0x020A, this._wheelHandler)
        OnMessage(0x0201, this._lbuttonHandler)

        this._UpdateHeader()
    }

    _RenderCurrent() {
        if (!this.HasProp("_gui") || !this._gui) {
            return
        }
        if (this._history.Length = 0) {
            this._txtTranslated.Value := "等待字幕輸入..."
            this._txtSource.Value := ""
            this._UpdateHeader()
            return
        }

        idx := this._history.Length - this._viewOffset
        idx := Clamp(idx, 1, this._history.Length)
        item := this._history[idx]

        this._txtTranslated.Value := item.translated
        this._txtSource.Value := item.source
        this._UpdateHeader()
    }

    _UpdateHeader() {
        if (!this.HasProp("_gui") || !this._gui) {
            return
        }
        parts := ["譯聲字幕", "字號 " this._fontSize]
        if (this._viewOffset > 0) {
            parts.Push("歷史 -" this._viewOffset "/" this._history.Length)
        } else if (this._history.Length > 0) {
            parts.Push("最新 " this._history.Length)
        }
        if (this._clickThrough) {
            parts.Push("穿透中")
        }
        this._txtHeader.Value := JoinArray(parts, "  ·  ")
    }

    _OnMouseWheel(wParam, lParam, msg, hwnd) {
        if (!this.HasProp("_gui") || !this._gui) {
            return
        }
        MouseGetPos(, , &hoverHwnd)
        if (hoverHwnd != this._gui.Hwnd) {
            return
        }
        delta := (wParam << 32 >> 48) ; signed high word
        if (wParam & 0x0008) || GetKeyState("Ctrl", "P") {
            if (delta > 0) {
                this.IncreaseFontSize(2)
            } else if (delta < 0) {
                this.DecreaseFontSize(2)
            }
        } else {
            this.ScrollHistory(delta)
        }
        return 0
    }

    _OnLButtonDown(wParam, lParam, msg, hwnd) {
        if (!this.HasProp("_gui") || !this._gui) || this._clickThrough {
            return
        }
        if (hwnd = this._gui.Hwnd || DllCall("IsChild", "Ptr", this._gui.Hwnd, "Ptr", hwnd, "Int")) {
            PostMessage(0xA1, 2, 0, this._gui.Hwnd) ; WM_NCLBUTTONDOWN, HTCAPTION
        }
    }
}

Clamp(val, minVal, maxVal) {
    return val < minVal ? minVal : (val > maxVal ? maxVal : val)
}

JoinArray(arr, sep := ", ") {
    out := ""
    for i, v in arr {
        out .= (i > 1 ? sep : "") v
    }
    return out
}
