#Requires AutoHotkey v2.0
#Include RecordBackgroundUtil.ahk

class RecordingPolicy {
    static CountdownMs := 3000
    static CountdownFrameMs := 33
    static StopClickMaxAgeMs := 500
    static StopClickRadiusPx := 4
    static WheelDelta := 120 ; Win32 WHEEL_DELTA，高精度滚轮按此累计成一格。
    static RawInputMessage := 0x00FF ; WM_INPUT
    static RawInputCommand := 0x10000003 ; RID_INPUT
    static RawMouseType := 0
    static RawKeyboardType := 1
    static VerticalWheelFlag := 0x0400 ; RI_MOUSE_WHEEL，横向标记为其左移一位。
}

global RI_hwnd := 0
global RI_isActive := false
global RI_accumX := 0
global RI_accumY := 0
global RI_scaleFactor := 1.0
global RI_headerSize := A_PtrSize == 8 ? 24 : 16
global RI_eventQueue := []
global RI_startX := 0
global RI_startY := 0
global RI_lastEmitX := 0
global RI_lastEmitY := 0
global RI_lastSnapX := -999999
global RI_lastSnapY := -999999
global RI_wheelRemainder := [0, 0]
global RecordCountdownGui := ""
global CD_pToken := 0
global CD_hbm := 0
global CD_hdc := 0
global CD_obm := 0
global CD_G := 0
global CD_pBrushBg := 0
global CD_pPenTrack := 0
global CD_pPenFill := 0
global CD_pBrushTxt := 0
global CD_hFont := 0
global CD_hFormat := 0
global CD_hFamily := 0
global CD_canceled := false
global CD_startTime := 0
global CD_duration := 0
global CD_hwnd := 0
global CD_cx := 0
global CD_cy := 0
global CD_x := 0
global CD_y := 0
global CD_boxSize := 0
global CD_ringRadius := 0
global CD_bgRadius := 0
global CD_fontSize := 0
global CD_cb := []

global RecordBorder := ""
global RecordBorder_frame := 0

class RecordHighlightOutline {
    gui := []
    dotGui := []

    __New(x1, y1, x2, y2, b := 3, color := "red", Transparent := 255) {
        this.gui.Length := 8
        this.dotGui.Length := 4
        Loop 8 {
            this.gui[A_Index] := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x00080000")
            this.gui[A_Index].BackColor := color
            DllCall("SetLayeredWindowAttributes", "Ptr", this.gui[A_Index].hwnd, "Uint", 0, "Uchar", Transparent, "int", 2)
        }

        cornerLen := Min(Min(x2 - x1, y2 - y1) // 10, 80)

        Loop 4 {
            this.dotGui[A_Index] := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x20 +E0x00080000")
            this.dotGui[A_Index].BackColor := "ff3333"
            DllCall("SetLayeredWindowAttributes", "Ptr", this.dotGui[A_Index].hwnd, "Uint", 0, "Uchar", 255, "int", 2)
        }

        this.cornerLen := cornerLen
        this.b := b
        this.x1 := x1
        this.y1 := y1
        this.x2 := x2
        this.y2 := y2
    }

    Show(x1?, y1?, x2?, y2?, b?) {
        x1 := IsSet(x1) ? x1 : this.x1
        y1 := IsSet(y1) ? y1 : this.y1
        x2 := IsSet(x2) ? x2 : this.x2
        y2 := IsSet(y2) ? y2 : this.y2
        b := IsSet(b) ? b : this.b
        cl := this.cornerLen
        m := 5

        this.gui[1].Show("NA x" (x1 + m) " y" (y1 + m) " w" cl " h" b)
        this.gui[2].Show("NA x" (x1 + m) " y" (y1 + m) " w" b " h" cl)
        this.gui[3].Show("NA x" (x2 - m - cl) " y" (y1 + m) " w" cl " h" b)
        this.gui[4].Show("NA x" (x2 - m - b) " y" (y1 + m) " w" b " h" cl)
        this.gui[5].Show("NA x" (x2 - m - cl) " y" (y2 - m - b) " w" cl " h" b)
        this.gui[6].Show("NA x" (x2 - m - b) " y" (y2 - m - cl) " w" b " h" cl)
        this.gui[7].Show("NA x" (x1 + m) " y" (y2 - m - b) " w" cl " h" b)
        this.gui[8].Show("NA x" (x1 + m) " y" (y2 - m - cl) " w" b " h" cl)

        dotR := 6
        this.dotGui[1].Show("NA x" (x1 + m - dotR) " y" (y1 + m - dotR) " w" (dotR * 2) " h" (dotR * 2))
        this.dotGui[2].Show("NA x" (x2 - m - dotR) " y" (y1 + m - dotR) " w" (dotR * 2) " h" (dotR * 2))
        this.dotGui[3].Show("NA x" (x2 - m - dotR) " y" (y2 - m - dotR) " w" (dotR * 2) " h" (dotR * 2))
        this.dotGui[4].Show("NA x" (x1 + m - dotR) " y" (y2 - m - dotR) " w" (dotR * 2) " h" (dotR * 2))
    }

    Hide() {
        Loop 8 {
            try {
                this.gui[A_Index].Hide()
            }
        }
        Loop 4 {
            try {
                this.dotGui[A_Index].Hide()
            }
        }
    }

    Destroy() {
        Loop 8 {
            try {
                this.gui[A_Index].Destroy()
            }
        }
        Loop 4 {
            try {
                this.dotGui[A_Index].Destroy()
            }
        }
    }

    SetAlpha(alpha) {
        Loop 8 {
            try {
                DllCall("SetLayeredWindowAttributes", "Ptr", this.gui[A_Index].hwnd, "Uint", 0, "Uchar", alpha, "int", 2)
            }
        }
        pulse := (alpha / 255) > 0.6 ? 255 : Round(alpha * 0.9)
        Loop 4 {
            try {
                DllCall("SetLayeredWindowAttributes", "Ptr", this.dotGui[A_Index].hwnd, "Uint", 0, "Uchar", pulse, "int", 2)
            }
        }
    }
}

RI_Init() {
    global RI_hwnd, RI_scaleFactor
    if (RI_hwnd)
        return true

    hInstance := DllCall("GetModuleHandle", "Ptr", 0, "Ptr")
    RI_hwnd := DllCall("CreateWindowEx", "UInt", 0, "Str", "Message", "Ptr", 0, "UInt", 0
        , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr", -3, "Ptr", 0, "Ptr", hInstance, "Ptr", 0, "Ptr")

    OnMessage(RecordingPolicy.RawInputMessage, OnWMInput_Raw)

    RID := Buffer(A_PtrSize == 8 ? 16 : 12, 0)
    NumPut("UShort", 0x01, RID, 0)
    NumPut("UShort", 0x02, RID, 2)
    NumPut("UInt", 0x00000100, RID, 4)
    NumPut("UPtr", RI_hwnd, RID, 8)

    if (!DllCall("RegisterRawInputDevices", "Ptr", RID.Ptr, "UInt", 1, "UInt", A_PtrSize == 8 ? 16 : 12))
        return false

    RID2 := Buffer(A_PtrSize == 8 ? 16 : 12, 0)
    NumPut("UShort", 0x01, RID2, 0)
    NumPut("UShort", 0x06, RID2, 2)
    NumPut("UInt", 0x00000100, RID2, 4)
    NumPut("UPtr", RI_hwnd, RID2, 8)

    DllCall("RegisterRawInputDevices", "Ptr", RID2.Ptr, "UInt", 1, "UInt", A_PtrSize == 8 ? 16 : 12)

    ; 注：此处曾注册 HID Joystick(0x04)/Gamepad(0x05)，但 OnWMInput_Raw 只处理
    ;     dwType==0(鼠标) / dwType==1(键盘)，RIM_TYPEHID(2) 无分支，手柄数据从不消费，已移除。

    mouseSpeed := 0
    DllCall("SystemParametersInfo", "UInt", 0x0070, "UInt", 0, "IntP", &mouseSpeed, "UInt", 0)
    dpiX := 96
    try {
        hDC := DllCall("GetDC", "Ptr", 0, "Ptr")
        dpiX := DllCall("GetDeviceCaps", "Ptr", hDC, "Int", 88, "Int")
        DllCall("ReleaseDC", "Ptr", 0, "Ptr", hDC)
    }
    RI_scaleFactor := (mouseSpeed / 10.0) * (dpiX / 96.0)

    return true
}

RI_StartRecord(startX?, startY?) {
    global RI_isActive, RI_accumX, RI_accumY, RI_eventQueue, RI_startX, RI_startY, RI_lastEmitX, RI_lastEmitY, RI_lastSnapX, RI_lastSnapY
    global RI_wheelRemainder
    RI_Init()
    RI_isActive := true
    RI_accumX := 0
    RI_accumY := 0
    RI_eventQueue := []
    RI_wheelRemainder := [0, 0]
    RI_startX := IsSet(startX) ? startX : 0
    RI_startY := IsSet(startY) ? startY : 0
    RI_lastEmitX := RI_startX
    RI_lastEmitY := RI_startY
    RI_lastSnapX := -999999
    RI_lastSnapY := -999999
}

RI_GetAbsPos() {
    global RI_startX, RI_startY, RI_accumX, RI_accumY, RI_scaleFactor
    absX := RI_startX + Round(RI_accumX / RI_scaleFactor)
    absY := RI_startY + Round(RI_accumY / RI_scaleFactor)
    return [absX, absY]
}

ShowRecordCountdown(callback) {
    global RecordCountdownGui, CD_pToken, CD_hbm, CD_hdc, CD_obm, CD_G
    global CD_pBrushBg, CD_pPenTrack, CD_pPenFill, CD_pBrushTxt
    global CD_hFont, CD_hFormat, CD_hFamily
    global CD_canceled, CD_startTime, CD_duration, CD_hwnd
    global CD_cx, CD_cy, CD_x, CD_y, CD_boxSize
    global CD_ringRadius, CD_bgRadius, CD_fontSize, CD_cb

    if (IsSet(RecordCountdownGui) && RecordCountdownGui != "" && !(IsSet(CD_canceled) && CD_canceled))
        return

    MonitorGet(, &monLeft, &monTop, &monRight, &monBottom)
    monW := monRight - monLeft
    monH := monBottom - monTop
    boxSize := Min(monW, monH) // 3
    cx := boxSize / 2
    cy := boxSize / 2
    x := (monW - boxSize) / 2 + monLeft
    y := (monH - boxSize) / 2 + monTop

    cdGui := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x80000 +LastFound")
    cdGui.Show("NA x" x " y" y " w" boxSize " h" boxSize)
    hwnd := WinExist()

    CD_pToken := Gdip_Startup()
    CD_hbm := CreateDIBSection(boxSize, boxSize)
    CD_hdc := CreateCompatibleDC()
    CD_obm := SelectObject(CD_hdc, CD_hbm)
    CD_G := Gdip_GraphicsFromHDC(CD_hdc)
    Gdip_SetSmoothingMode(CD_G, 4)

    ringRadius := Round(boxSize * 0.38)
    ringWidth := Round(boxSize * 0.065)
    bgRadius := boxSize * 0.42
    fontSize := Max(Round(boxSize * 0.22), 36)

    CD_pBrushBg := Gdip_BrushCreateSolid(0xCC000000)
    CD_pPenTrack := Gdip_CreatePen(0x28FFFFFF, ringWidth)
    CD_pPenFill := Gdip_CreatePen(0xFFFFFFFF, ringWidth)
    CD_pBrushTxt := Gdip_BrushCreateSolid(0xFFFFFFFF)
    CD_hFamily := Gdip_FontFamilyCreate("Segoe UI")
    CD_hFont := Gdip_FontCreate(CD_hFamily, fontSize, 1)
    CD_hFormat := Gdip_StringFormatCreate(0x4000)
    Gdip_SetStringFormatAlign(CD_hFormat, 1)
    DllCall("gdiplus\GdipSetStringFormatLineAlign", "UPtr", CD_hFormat, "Int", 1)
    Gdip_SetTextRenderingHint(CD_G, 4)

    CD_canceled := false
    CD_startTime := A_TickCount
    CD_duration := RecordingPolicy.CountdownMs
    CD_hwnd := hwnd
    CD_cx := cx
    CD_cy := cy
    CD_x := x
    CD_y := y
    CD_boxSize := boxSize
    CD_ringRadius := ringRadius
    CD_bgRadius := bgRadius
    CD_fontSize := fontSize
    CD_cb := []
    CD_cb.Push(callback)
    RecordCountdownGui := cdGui

    SetTimer(DrawCDFrame, RecordingPolicy.CountdownFrameMs)
}

DrawCDFrame() {
    global CD_canceled, CD_startTime, CD_duration, CD_cb
    global CD_hwnd, CD_hdc, CD_cx, CD_cy, CD_x, CD_y, CD_boxSize
    global CD_ringRadius, CD_bgRadius, CD_fontSize
    global CD_G, CD_pBrushBg, CD_pPenTrack, CD_pPenFill, CD_pBrushTxt
    global CD_hFont, CD_hFormat, RecordCountdownGui

    if (CD_canceled) {
        SetTimer(DrawCDFrame, 0)
        CDDestroy()
        return
    }

    elapsed := A_TickCount - CD_startTime
    if (elapsed >= CD_duration) {
        SetTimer(DrawCDFrame, 0)
        CDDestroy()
        cb := CD_cb.Pop()
        cb.Call()
        return
    }

    progress := elapsed / CD_duration
    displayNum := Ceil(CD_duration / 1000) - Floor(elapsed / 1000)
    if (displayNum < 1)
        displayNum := 1
    sweepAngle := 360 * progress

    cx := CD_cx
    cy := CD_cy
    ringRadius := CD_ringRadius
    ringD := ringRadius * 2
    bgRadius := CD_bgRadius
    ringX := cx - ringRadius
    ringY := cy - ringRadius
    bgX := cx - bgRadius
    bgY := cy - bgRadius
    bgD := bgRadius * 2

    Gdip_GraphicsClear(CD_G, 0x00000000)
    Gdip_FillEllipse(CD_G, CD_pBrushBg, bgX, bgY, bgD, bgD)
    Gdip_DrawArc(CD_G, CD_pPenTrack, ringX, ringY, ringD, ringD, -90, 360)
    if (sweepAngle > 0.5)
        Gdip_DrawArc(CD_G, CD_pPenFill, ringX, ringY, ringD, ringD, -90, sweepAngle)

    txtR := CD_fontSize * 1.8
    mRC := Buffer(16)
    CreateRectF(&mRC, cx - txtR, cy - txtR, txtR * 2, txtR * 2)
    Gdip_DrawString(CD_G, String(displayNum), CD_hFont, CD_hFormat, CD_pBrushTxt, &mRC)

    UpdateLayeredWindow(CD_hwnd, CD_hdc, Round(CD_x), Round(CD_y), CD_boxSize, CD_boxSize)
}

CDDestroy() {
    global CD_hdc, CD_obm, CD_hbm, CD_G
    global CD_pBrushBg, CD_pPenTrack, CD_pPenFill, CD_pBrushTxt
    global CD_hFont, CD_hFormat, CD_hFamily, CD_pToken
    global RecordCountdownGui

    if (IsSet(CD_hdc) && CD_hdc) {
        try SelectObject(CD_hdc, CD_obm)
        try DeleteObject(CD_hbm)
        try DeleteDC(CD_hdc)
    }
    if (IsSet(CD_G) && CD_G)
        try Gdip_DeleteGraphics(CD_G)
    if (IsSet(CD_pBrushBg) && CD_pBrushBg)
        try Gdip_DeleteBrush(CD_pBrushBg)
    if (IsSet(CD_pPenTrack) && CD_pPenTrack)
        try Gdip_DeletePen(CD_pPenTrack)
    if (IsSet(CD_pPenFill) && CD_pPenFill)
        try Gdip_DeletePen(CD_pPenFill)
    if (IsSet(CD_pBrushTxt) && CD_pBrushTxt)
        try Gdip_DeleteBrush(CD_pBrushTxt)
    if (IsSet(CD_hFont) && CD_hFont)
        try Gdip_DeleteFont(CD_hFont)
    if (IsSet(CD_hFormat) && CD_hFormat)
        try Gdip_DeleteStringFormat(CD_hFormat)
    if (IsSet(CD_hFamily) && CD_hFamily)
        try Gdip_DeleteFontFamily(CD_hFamily)
    if (IsSet(CD_pToken) && CD_pToken)
        try Gdip_Shutdown(CD_pToken)
    if (IsSet(RecordCountdownGui) && RecordCountdownGui != "") {
        try RecordCountdownGui.Destroy()
        RecordCountdownGui := ""
    }
}

HideRecordCountdown() {
    global CD_canceled, RecordCountdownGui
    if (!IsSet(RecordCountdownGui) || RecordCountdownGui == "")
        return
    CD_canceled := true
}

DoStartRecord(isHotkey) {
    OnStartRecordInner(isHotkey)
}

OnStartRecordInner(*) {
    global MainSoftData, RecordAxisLastVal

    try BackgroundRecorder.Prepare()
    catch as err {
        UIControls.ToolCheckRecord.Value := false
        SyncRecordButtons(false)
        if (IsObject(MainSoftData.MacroEditGui))
            UIControls.RecordToggle.Value := false
        TimelineCancelCapture()
        RMTErrorShow(err.Message, RMT_LV_WARN, "后台指令")
        return
    }

    CoordMode("Mouse", "Screen")
    MouseGetPos &mouseX, &mouseY
    MainSoftData.RecordMacroStr := ""
    MainSoftData.RecordLastTime := RecordNow()
    MainSoftData.RecordHoldKeyMap := Map()
    MainSoftData.RecordInitialHoldMap := Map()
    MainSoftData.RecordKeyDebounce := Map()
    r := TimelineCapture()
    if IsObject(r) {
        r.started := MainSoftData.RecordLastTime
        loop 254 {
            name := GetKeyName(Format("vk{:02X}",A_Index))
            if name!="" && GetKeyState(name,"P")
                MainSoftData.RecordInitialHoldMap[name] := true
        }
    }
    RecordAxisLastVal := Map()

    MainSoftData.IsTogStartRecord := true
    RI_StartRecord(mouseX, mouseY)
    if (MainSoftData.RecordJoy)
        RecordJoy()
    ShowRecordBorder()
}

RecordNow() => DllCall("GetTickCount64", "UInt64")

OnWMInput_Raw(wParam, lParam, msg, hwnd) {
    global RI_isActive, RI_accumX, RI_accumY, RI_hwnd, RI_headerSize, RI_lastEmitX, RI_lastEmitY, RI_lastSnapX, RI_lastSnapY
    if (!RI_isActive || hwnd != RI_hwnd)
        return

    rawInput := Buffer(64, 0)
    size := 64
    ret := DllCall("GetRawInputData", "Ptr", lParam, "UInt", RecordingPolicy.RawInputCommand, "Ptr", rawInput.Ptr, "UIntP", &size, "UInt", RI_headerSize)
    if (ret <= 0)
        return

    dwType := NumGet(rawInput, 0, "UInt")
    eventTime := RecordNow()

    if (dwType == RecordingPolicy.RawMouseType) {
        if (A_PtrSize == 8) {
            x := NumGet(rawInput, 36, "Int")
            y := NumGet(rawInput, 40, "Int")
            btnFlags := NumGet(rawInput, 28, "UShort")
            buttonData := NumGet(rawInput, 30, "Short")
        } else {
            x := NumGet(rawInput, 32, "Int")
            y := NumGet(rawInput, 36, "Int")
            btnFlags := NumGet(rawInput, 24, "UShort")
            buttonData := NumGet(rawInput, 26, "Short")
        }

        if (x != 0 || y != 0) {
            RI_accumX += x
            RI_accumY += y
            if (MainSoftData.RecordMouse && RuntimeChoice.Key("RecordMouseTrail", MainSoftData.RecordMouseTrail) == "全量") {
                RI_eventQueue.Push(Map("type", "move", "ax", x, "ay", y, "t", eventTime))
            }
        }

        if ((btnFlags & 0x0FFF) && MainSoftData.RecordMouse) {
            CoordMode("Mouse", "Screen")
            MouseGetPos &snapX, &snapY
            if (snapX != RI_lastSnapX || snapY != RI_lastSnapY) {
                RI_lastSnapX := snapX
                RI_lastSnapY := snapY
                RI_eventQueue.Push(Map("type", "snap", "ax", snapX, "ay", snapY, "t", eventTime))
            }
            RI_QueueMouseButtons(btnFlags, buttonData, eventTime, snapX, snapY)
        }
    }
    else if (dwType == RecordingPolicy.RawKeyboardType && MainSoftData.RecordKeyboard) {
        CoordMode("Mouse", "Screen")
        MouseGetPos &snapX, &snapY
        if (snapX != RI_lastSnapX || snapY != RI_lastSnapY) {
            RI_lastSnapX := snapX
            RI_lastSnapY := snapY
            RI_eventQueue.Push(Map("type", "snap", "ax", snapX, "ay", snapY, "t", eventTime))
        }
        vKey := 0
        flags := 0
        if (A_PtrSize == 8) {
            makeCode := NumGet(rawInput, 24, "UShort")
            flags := NumGet(rawInput, 26, "UShort")
            vKey := NumGet(rawInput, 30, "UShort")
        } else {
            makeCode := NumGet(rawInput, 16, "UShort")
            flags := NumGet(rawInput, 18, "UShort")
            vKey := NumGet(rawInput, 22, "UShort")
        }

        vkName := GetKeyName("vk" Format("{:02X}", vKey))
        if (!vkName)
            vkName := "vk" Format("{:02X}", vKey)

        state := (flags & 1) ? GetLang("松开") : GetLang("按下")
        RI_eventQueue.Push(Map("type", "key", "name", vkName, "state", state, "t", eventTime, "x", snapX, "y", snapY))
    }
}

RI_QueueMouseButtons(flags, wheelDelta, eventTime, x := "", y := "") {
    static buttonNames := ["LButton", "RButton", "MButton", "XButton1", "XButton2"]
    for i, name in buttonNames {
        downBit := 1 << (2 * (i - 1))
        if (flags & downBit)
            RI_eventQueue.Push(Map("type", "mouse", "name", name, "state", GetLang("按下"), "t", eventTime, "x", x, "y", y))
        if (flags & (downBit << 1))
            RI_eventQueue.Push(Map("type", "mouse", "name", name, "state", GetLang("松开"), "t", eventTime, "x", x, "y", y))
    }
    ; 高精度滚轮可能小于一格，也可能一次上报多格。两轴独立累积。
    Loop 2 {
        axis := A_Index
        if (!(flags & (RecordingPolicy.VerticalWheelFlag << (axis - 1))) || !wheelDelta)
            continue
        sum := RI_wheelRemainder[axis] + wheelDelta
        turns := Abs(sum) // RecordingPolicy.WheelDelta
        RI_wheelRemainder[axis] := sum - (sum < 0 ? -1 : 1) * turns * RecordingPolicy.WheelDelta
        name := axis = 1 ? (sum > 0 ? "WheelUp" : "WheelDown") : (sum > 0 ? "WheelRight" : "WheelLeft")
        Loop turns
            RI_eventQueue.Push(Map("type", "mouse", "name", name, "state", GetLang("按下"), "t", eventTime, "x", x, "y", y))
    }
}

RI_DiscardStopClick(x, y, tick) {
    events := RI_eventQueue
    targeted := IsObject(TimelineCapture())
    up := 0
    i := events.Length
    while (i >= 1) {
        e := events[i]
        if (e["type"] = "move" || e["type"] = "snap" || targeted && e["type"]=="axis") {
            i--
            continue
        }
        if (e["type"] != "mouse" || e["name"] != "LButton" || !e.Has("x")
            || e["x"] = "" || Abs(e["x"] - x) > RecordingPolicy.StopClickRadiusPx || Abs(e["y"] - y) > RecordingPolicy.StopClickRadiusPx)
            return false
        if (!up) {
            if (e["state"] != GetLang("松开") || Abs(tick - e["t"]) > RecordingPolicy.StopClickMaxAgeMs)
                return false
            up := i
        } else {
            if (e["state"] != GetLang("按下"))
                return false
            ; Stop 按钮所产生的尾部点击和紧挨其前的坐标采样不是回放内容。
            if (i > 1 && events[i - 1]["type"] = "snap" && events[i - 1]["t"] = e["t"])
                i--
            if targeted {
                ; 点击过程中仍可能收到摇杆采样。
                k := events.Length
                while k>=i {
                    if events[k]["type"]!="axis"
                        events.RemoveAt(k)
                    k--
                }
            } else
                events.RemoveAt(i, events.Length - i + 1)
            return true
        }
        i--
    }
    return false
}

; 仅显式时间轴入口绑定一次录制；普通热键不读取时间轴游标。
TimelineCapture() {
    return MainSoftData.HasOwnProp("TimelineCapture") ? MainSoftData.TimelineCapture : ""
}

TimelineCancelCapture() {
    r := TimelineCapture()
    if IsObject(r) {
        MainSoftData.TimelineCapture := ""
        r.editor._TLRecordRelease(r)
    }
}

TimelineStopEvents(events,r,hotkey) {
    ; 在补松开前丢弃停止组合，防止补出的其他松开遮住触发键。
    if hotkey {
        triggers := GetRecordTriggerKeyMap()
        i := events.Length
        while i>0 {
            item := events[i]
            if item["type"]=="move" || item["type"]=="snap" || item["type"]=="axis" {
                i--
                continue
            }
            if !CheckIfDiscardCMD(triggers,GetLang("按键") "_" item["name"] "_" item["state"])
                break
            events.RemoveAt(i--)
            if i && events[i]["type"]=="snap" && events[i]["t"]==item["t"]
                events.RemoveAt(i--)
        }
    }
    kept := [], held := Map()
    r.initial := MainSoftData.RecordInitialHoldMap.Count
    for item in events {
        type := item["type"]
        if type=="key" || type=="mouse" {
            key := item["name"]
            if MainSoftData.RecordInitialHoldMap.Has(key) {
                if item["state"]==GetLang("松开")
                    MainSoftData.RecordInitialHoldMap.Delete(key)
                if kept.Length && kept[-1]["type"]=="snap" && kept[-1]["t"]==item["t"]
                    kept.Pop()
                continue
            }
            if item["state"]==GetLang("按下")
                held[key] := true
            else if held.Has(key)
                held.Delete(key)
            else {
                if kept.Length && kept[-1]["type"]=="snap" && kept[-1]["t"]==item["t"]
                    kept.Pop()
                continue
            }
        } else if type=="axis" && !BackgroundRecorder.Active
            r.axes[item["name"]] := item["value"]
        kept.Push(item)
    }
    return kept
}

TimelineFinishCapture(r) {
    global MainSoftData
    ; 只有活跃状态的尾段属于动作。其余空白由预览中的独立选项处理。
    bg := BackgroundRecorder.Active
    held := bg ? BackgroundRecorder.Holds : MainSoftData.RecordHoldKeyMap
    active := held.Count
    for axis,v in r.axes
        active := active || v!=0
    raw := MainSoftData.RecordMacroStr
    stop := Max(MainSoftData.RecordLastTime,r.stop)
    if active && raw!="" {
        raw .= GetLang("间隔") "_" (stop-MainSoftData.RecordLastTime) ","
        MainSoftData.RecordLastTime := stop
        if r.loosen {
            if bg
                BackgroundRecorder.ReleaseAll(&raw)
            else {
                for key in held {
                    if MainSoftData.RecordInitialHoldMap.Has(key)
                        continue
                    joy := RegExMatch(key,"i)Joy|Btn|Axis|Dpad")
                    raw .= GetLang(joy ? "手柄" : "按键") "_" (joy ? JoyInternalToShort(key) : key=="," ? GetLang("逗号") : key) "_" GetLang("松开") ","
                }
                for axis,v in r.axes
                    if v!=0
                        RecordJoyAxisSet(axis,0,stop,&raw)
            }
        }
    }
    r.elapsed := Max(0,stop-r.started)
    r.activeTail := active && !r.loosen
    return FilterMoveCmd(Trim(raw,","))
}

RecordConsumeStopped() {
    global RI_eventQueue
    try RecordConsumeRI()
    catch as err {
        if !IsObject(TimelineCapture())
            throw err
        RI_eventQueue := []
        UIControls.ToolCheckRecord.Value := false
        UIControls.RecordToggle.Value := false
        SyncRecordButtons(false)
        HideRecordCountdown()
        HideRecordBorder()
        TimelineCancelCapture()
        RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
        RmtDialog.Info(GetLang("无法安全转换"),GetLang("录制完成"))
        return false
    }
    return true
}

RecordConsumeRI() {
    global RI_eventQueue, MainSoftData

    events := RI_eventQueue
    RI_eventQueue := []
    if (events.Length > 1) {
        loop events.Length - 1 {
            i := A_Index
            j := i + 1
            while (j > 1 && events[j]["t"] < events[j - 1]["t"]) {
                temp := events[j]
                events[j] := events[j - 1]
                events[j - 1] := temp
                j--
            }
        }
    }

    isBG := BackgroundRecorder.Active
    r := TimelineCapture()
    if IsObject(r)
        events := TimelineStopEvents(events,r,!MainSoftData.IsTogEndRecord)

    ; 顺序消费队列，避免每条都从数组头删除并移动剩余记录。
    macroStr := MainSoftData.RecordMacroStr
    VarSetStrCapacity(&macroStr, StrLen(macroStr) + events.Length * 40)
    for item in events {
        if (item["type"] == "move" || item["type"] == "snap") {
            if (isBG) {
                ; 背景录制不生成前台鼠标移动指令，忽略坐标位移
                continue
            }
            span := item["t"] - MainSoftData.RecordLastTime
            MainSoftData.RecordLastTime := item["t"]
            suffix := (item["type"] == "move") ? "_2" : ""
            macroStr .= GetLang("间隔") "_" span ","
            macroStr .= GetLang("移动") "_" item["ax"] "_" item["ay"] suffix ","
        }
        else if (item["type"] == "axis") {
            if (!isBG)
                RecordJoyAxisSet(item["name"], item["value"], item["t"], &macroStr)
        } else {
            isDown := item["state"] == GetLang("按下")
            if (isBG) {
                BackgroundRecorder.Add(item, isDown, item["t"], &macroStr)
            } else {
                OnRecordAddMacroStr(item["name"], isDown, item["t"], &macroStr)
            }
        }
    }
    MainSoftData.RecordMacroStr := macroStr
}

OnRecordAddMacroStr(keyName, isDown, curTime, &macroStr) {
    IsJoy := InStr(keyName, "Joy") || InStr(keyName, "Btn") || InStr(keyName, "Axis") || InStr(keyName, "Dpad")

    if (keyName == "WheelUp" || keyName == "WheelDown" || keyName == "WheelLeft" || keyName == "WheelRight") {
        if (MainSoftData.RecordMouse && isDown) {
            span := curTime - MainSoftData.RecordLastTime
            MainSoftData.RecordLastTime := curTime
            macroStr .= GetLang("间隔") "_" span ","
            macroStr .= GetLang("按键") "_" keyName "_" GetLang("按下") ","
        }
        return
    }
    else if (isDown) {
        if (MainSoftData.RecordHoldKeyMap.Has(keyName))
            return
        ; 防弹跳：仅手柄键需要消抖（键鼠硬件已消抖）；松开后 100ms 内再次按下视为抖动，跳过
        if (IsJoy && ObjHasOwnProp(MainSoftData, "RecordKeyDebounce") && MainSoftData.RecordKeyDebounce.Has(keyName) && curTime - MainSoftData.RecordKeyDebounce[keyName] < 100)
            return
        MainSoftData.RecordHoldKeyMap[keyName] := true
    }
    else if (MainSoftData.RecordHoldKeyMap.Has(keyName)) {
        MainSoftData.RecordHoldKeyMap.Delete(keyName)
        ; 防弹跳：记录松开时间，100ms 内不允许再次按下
        if (!ObjHasOwnProp(MainSoftData, "RecordKeyDebounce"))
            MainSoftData.RecordKeyDebounce := Map()
        MainSoftData.RecordKeyDebounce[keyName] := curTime
    }

    span := curTime - MainSoftData.RecordLastTime
    keySymbol := isDown ? GetLang("按下") : GetLang("松开")
    MainSoftData.RecordLastTime := curTime
    IsMouse := keyName == "LButton" || keyName == "RButton" || keyName == "MButton" || keyName == "XButton1" || keyName == "XButton2"
    IsKeyboard := !IsMouse && !IsJoy

    if (IsJoy || (IsKeyboard && MainSoftData.RecordKeyboard)) {
        keyName := keyName == "," ? GetLang("逗号") : keyName
        cmdKey := GetLang("按键")
        outName := keyName
        if (IsJoy) {
            cmdKey := GetLang("手柄")
            outName := JoyInternalToShort(keyName)
        }
        macroStr .= Format("{}_{},", GetLang("间隔"), span)
        macroStr .= Format("{}_{}_{},", cmdKey, outName, keySymbol)
    }

    if (IsMouse && MainSoftData.RecordMouse) {
        macroStr .= GetLang("间隔") "_" span ","
        macroStr .= GetLang("按键") "_" keyName "_" keySymbol ","
    }
}

OnFinishRecordMacro() {
    global RI_isActive, MainSoftData
    RI_isActive := false
    SyncRecordButtons(false)
    r := TimelineCapture()
    if IsObject(r) {
        try {
            raw := TimelineFinishCapture(r)
            MainSoftData.TimelineCapture := ""
            r.editor._TLRecordFinish(r,raw)
        } catch as err {
            MainSoftData.TimelineCapture := ""
            r.editor._TLRecordRelease(r)
            RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
            RmtDialog.Info(GetLang("无法安全转换"),GetLang("录制完成"))
        }
        return
    }
    isBG := BackgroundRecorder.Active
    if (MainSoftData.RecordAutoLoosen && isBG) {
        macroStr := MainSoftData.RecordMacroStr
        BackgroundRecorder.ReleaseAll(&macroStr)
        MainSoftData.RecordMacroStr := macroStr
    }
    if (MainSoftData.RecordAutoLoosen && !isBG) {
        for Key, Value in MainSoftData.RecordHoldKeyMap {
            ; 跳过录制开始时就已经持有的按键（如摇杆偏移导致初始即按下）
            if (MainSoftData.RecordInitialHoldMap.Has(Key) && MainSoftData.RecordInitialHoldMap[Key])
                continue
            keyName := Key == "," ? GetLang("逗号") : Key
            isJoyHold := InStr(Key, "Joy") || InStr(Key, "Btn") || InStr(Key, "Axis") || InStr(Key, "Dpad")
            if (isJoyHold)
                MainSoftData.RecordMacroStr .= GetLang("手柄") "_" JoyInternalToShort(keyName) "_" GetLang("松开") ","
            else
                MainSoftData.RecordMacroStr .= GetLang("按键") "_" keyName "_" GetLang("松开") ","
        }
        ; 真轴兜底回中：仍有非零偏转的摇杆/扳机补一条 :0，保证回放结束归零
        RecordJoyAxisRecentre()
    }
    macroStr := Trim(MainSoftData.RecordMacroStr, ",")
    macroStr := SimpleRecordMacroStr(macroStr)
    macroStr := DiscardRecordTriggerKey(macroStr, true)
    macroStr := DiscardRecordTriggerKey(macroStr, false)
    macroStr := FilterMoveCmd(macroStr)

    editor := MainSoftData.MacroEditGui
    if (macroStr = "") {
        RmtDialog.Info(GetLang("未录制到指令"), GetLang("录制完成"), IsObject(editor) ? editor.Hwnd() : 0)
        return
    }
    if (IsObject(editor)) {
        choice := RmtDialog.Choose(
            GetLang("录制完成！请选择如何处理录制的指令："),
            GetLang("录制完成"),
            [GetLang("覆盖"), GetLang("追加到末尾"), GetLang("仅复制"), GetLang("取消")],
            editor.Hwnd()
        )
        if (!choice || choice == 4 || MainSoftData.MacroEditGui != editor)
            return

        if (choice == 3) {
            RecordCopyResult(macroStr, editor.Hwnd())
            return
        }

        if (choice == 2) {
            ; 追加到末尾：保留现有内容，在末尾追加录制的指令
            existingMacro := editor.GetMacroStr()
            if (existingMacro != "")
                macroStr := existingMacro "," macroStr
        }

        ; choice == 1 覆盖：直接按原逻辑走；覆盖/追加均先入栈，便于录制后撤销回退
        editor._PushUndo()
        editor.InitTreeView(macroStr)
        editor.InitMacroText(macroStr)
        Toast.Success(GetLang("已写入当前宏，可撤销或保存"))
        return
    }
    RecordCopyResult(macroStr)
}

RecordCopyResult(macroStr, owner := 0) {
    macroLineStr := StrReplace(macroStr, ",", "`n")
    UIControls.ToolText.Value := macroLineStr
    SetClipboard(macroLineStr)
    RmtDialog.Info(GetLang("录制指令已复制到剪切板。`n`n请在「宏」页签的「触发宏」模块中粘贴宏，设置触发键后即可回放。"), GetLang("录制完成提示"), owner)
}

FilterMoveCmd(macroStr) {
    if (macroStr == "")
        return ""

    trailMode := RuntimeChoice.Key("RecordMouseTrail", MainSoftData.RecordMouseTrail)
    ; §20 改名兼容：旧名「移动」/新名「鼠标移动」都识别（录制出的新宏用新名）
    moveKey := GetLang("移动")
    spanKey := GetLang("间隔")
    CmdArr := SplitMacro(macroStr)

    filteredArr := []
    loop CmdArr.Length {
        cmd := CmdArr[A_Index]
        paramArr := SplitCommand(cmd)
        isZeroSpan := (paramArr[1] == spanKey && paramArr[2] == "0")

        if (trailMode == "不录制") {
            if (isZeroSpan || IsMoveCmd(paramArr[1]))
                continue
            filteredArr.Push(cmd)
        }
        else if (trailMode == "全量") {
            isSnapMove := (IsMoveCmd(paramArr[1]) && !(paramArr.Length >= 4 && paramArr[paramArr.Length] == "2"))
            if (!isZeroSpan && !isSnapMove)
                filteredArr.Push(cmd)
        }
        else {
            if (!isZeroSpan)
                filteredArr.Push(cmd)
        }
    }

    if (trailMode == "不录制")
        return CleanOrphanSpan(filteredArr)

    if (trailMode == "关键点位")
        return FillMoveSpeed(filteredArr, MainSoftData.RecordMouseTrailSpeed)

    if (trailMode == "全量")
        return CompressFullMoves(filteredArr)

    if (trailMode == "关键点相对位移")
        return CleanOrphanSpan(ConvertToRelative(filteredArr, MainSoftData.RecordMouseTrailSpeed))

    return macroStr
}

CompressFullMoves(CmdArr) {
    moveKey := GetLang("移动")
    resultArr := []
    accX := 0
    accY := 0
    hasAcc := false

    loop CmdArr.Length {
        cmd := CmdArr[A_Index]
        paramArr := SplitCommand(cmd)
        if (IsMoveCmd(paramArr[1]) && paramArr.Length >= 4 && paramArr[paramArr.Length] == "2") {
            accX += Integer(paramArr[2])
            accY += Integer(paramArr[3])
            hasAcc := true
        }
        else {
            if (hasAcc) {
                resultArr.Push(moveKey "_" accX "_" accY "_100_2")
                accX := 0
                accY := 0
                hasAcc := false
            }
            resultArr.Push(cmd)
        }
    }

    if (hasAcc)
        resultArr.Push(moveKey "_" accX "_" accY "_100_2")

    return CleanOrphanSpan(resultArr)
}

FillMoveSpeed(CmdArr, spd) {
    moveKey := GetLang("移动")
    resultArr := []
    loop CmdArr.Length {
        cmd := CmdArr[A_Index]
        paramArr := SplitCommand(cmd)
        if (IsMoveCmd(paramArr[1])) {
            if (paramArr.Length >= 4 && paramArr[paramArr.Length] == "2") {
                resultArr.Push(moveKey "_" paramArr[2] "_" paramArr[3] "_" spd "_2")
            }
            else if (paramArr.Length >= 3) {
                resultArr.Push(moveKey "_" paramArr[2] "_" paramArr[3] "_" spd)
            }
            else {
                resultArr.Push(cmd)
            }
        }
        else {
            resultArr.Push(cmd)
        }
    }
    return GetMacroStrByCmdArr(resultArr)
}

ConvertToRelative(CmdArr, spd?) {
    moveKey := GetLang("移动")
    lastX := 0
    lastY := 0
    isFirst := true
    resultArr := []
    loop CmdArr.Length {
        cmd := CmdArr[A_Index]
        paramArr := SplitCommand(cmd)
        if (IsMoveCmd(paramArr[1])) {
            if (isFirst) {
                isFirst := false
                lastX := Integer(paramArr[2])
                lastY := Integer(paramArr[3])
                continue
            }
            ax := Integer(paramArr[2])
            ay := Integer(paramArr[3])
            dx := ax - lastX
            dy := ay - lastY
            useSpd := IsSet(spd) ? spd : 95
            resultArr.Push(moveKey "_" dx "_" dy "_" useSpd "_1")
            lastX := ax
            lastY := ay
        }
        else {
            resultArr.Push(cmd)
        }
    }
    return resultArr
}

CleanOrphanSpan(CmdArr) {
    spanKey := GetLang("间隔")
    cleanArr := []
    pendingSpan := 0
    loop CmdArr.Length {
        cmd := CmdArr[A_Index]
        paramArr := SplitCommand(cmd)
        if (paramArr[1] == spanKey) {
            pendingSpan += Integer(paramArr[2])
        }
        else {
            if (pendingSpan > 0) {
                cleanArr.Push(spanKey "_" pendingSpan)
                pendingSpan := 0
            }
            cleanArr.Push(cmd)
        }
    }
    if (pendingSpan > 0)
        cleanArr.Push(spanKey "_" pendingSpan)

    return GetMacroStrByCmdArr(cleanArr)
}

OnHotToolRecordMacro(isHotkey, *) {
    action := OnToolRecordMacro.Bind(isHotkey)
    SetTimer(action, -1)
}

OnClickToolRecordMacro(toggleState, *) {
    CoordMode("Mouse", "Screen")
    MouseGetPos &x, &y
    action := OnToolRecordMacro.Bind(toggleState, {x: x, y: y, tick: RecordNow()})
    SetTimer(action, -1)
}

; 点击、快捷键、倒计时取消和启动失败共用录制按钮状态。
SyncRecordButtons(on) {
    if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui)) {
        for t in MyMainWin._useVirtual
            try MyMainWin.SyncSideToolToggle(t, "Record", on)
    }
    if (IsObject(MainSoftData.MacroEditGui))
        try MainSoftData.MacroEditGui._SyncFoldToggle("BtnRecord", on)
}

OnToolRecordMacro(isHotkey, stopClick := "") {
    global MainSoftData, MySoftData

    editor := MainSoftData.MacroEditGui
    if IsObject(editor) && editor.HasOwnProp("_tlRecording") && IsObject(editor._tlRecording) && !IsObject(TimelineCapture()) {
        UIControls.ToolCheckRecord.Value := false
        return
    }
    if (isHotkey) {
        LastState := UIControls.ToolCheckRecord.Value
        UIControls.ToolCheckRecord.Value := !LastState
    }
    state := UIControls.ToolCheckRecord.Value

    if (MainSoftData.MacroEditGui != "") {
        UIControls.RecordToggle.Value := state
    }
    SyncRecordButtons(state)

    if (state) {
        ShowRecordCountdown(DoStartRecord.Bind(isHotkey))
    }
    else {
        MainSoftData.IsTogEndRecord := IsObject(stopClick)
        global RI_isActive, RI_eventQueue, CD_canceled
        wasCountingDown := IsSet(CD_canceled) && !CD_canceled && (IsSet(RecordCountdownGui) && RecordCountdownGui != "")
        RI_isActive := false
        r := TimelineCapture()
        if IsObject(r)
            r.stop := IsObject(stopClick) ? stopClick.tick : RecordNow()
        if (IsObject(stopClick))
            RI_DiscardStopClick(stopClick.x, stopClick.y, stopClick.tick)
        if (!wasCountingDown || !IsObject(r)) && !RecordConsumeStopped()
            return
        RI_eventQueue := []
        UIControls.ToolCheckRecord.Value := false
        HideRecordCountdown()
        HideRecordBorder()
        if (!wasCountingDown) {
            OnFinishRecordMacro()
        } else {
            if IsObject(r)
                return TimelineCancelCapture()
            MainSoftData.RecordMacroStr := ""
            MainSoftData.RecordHoldKeyMap := Map()
            MainSoftData.RecordInitialHoldMap := Map()
            UIControls.ToolText.Value := ""
        }
    }
}

OnForceEndRecord() {
    global RI_isActive, RI_eventQueue, CD_canceled
    wasCountingDown := IsSet(CD_canceled) && !CD_canceled && (IsSet(RecordCountdownGui) && RecordCountdownGui != "")
    isRecording := RI_isActive

    if (wasCountingDown) {
        HideRecordCountdown()
        SyncRecordButtons(false)
        if IsObject(TimelineCapture()) {
            UIControls.RecordToggle.Value := false
            return TimelineCancelCapture()
        }
        MainSoftData.RecordMacroStr := ""
        MainSoftData.RecordHoldKeyMap := Map()
        MainSoftData.RecordInitialHoldMap := Map()
        UIControls.ToolText.Value := ""
        if (MainSoftData.MacroEditGui != "")
            UIControls.RecordToggle.Value := false
        return
    }

    if (!isRecording)
        return

    RI_isActive := false
    MainSoftData.IsTogEndRecord := true
    r := TimelineCapture()
    if IsObject(r)
        r.stop := RecordNow()
    if !RecordConsumeStopped()
        return
    RI_eventQueue := []
    HideRecordCountdown()
    HideRecordBorder()
    OnFinishRecordMacro()
}

ShowRecordBorder() {
    global RecordBorder, RecordBorder_frame, MainSoftData

    if (!MainSoftData.RecordShowBorder)
        return
    if (IsSet(RecordBorder) && RecordBorder != "")
        return

    isBG := BackgroundRecorder.Active
    borderLeft := 0, borderTop := 0, borderRight := 0, borderBottom := 0

    if (isBG && BackgroundRecorder.HwndList.Length > 0) {
        targetHwnd := BackgroundRecorder.HwndList[1]
        try {
            WinGetClientPos(&cx, &cy, &cw, &ch, targetHwnd)
            borderLeft := cx
            borderTop := cy
            borderRight := cx + cw
            borderBottom := cy + ch
        } catch as e {
            try RMTLogDiag("录制", "读取窗口边界失败: " e.Message)
            borderLeft := 0
        }
    }

    if (borderRight <= borderLeft) {
        MonitorGetWorkArea(, &waLeft, &waTop, &waRight, &waBottom)
        borderLeft := waLeft, borderTop := waTop, borderRight := waRight, borderBottom := waBottom
    }

    color := isBG ? "00b4d8" : "ff3333"
    RecordBorder := RecordHighlightOutline(borderLeft, borderTop, borderRight, borderBottom, 3, color, 200)
    RecordBorder.Show(borderLeft, borderTop, borderRight, borderBottom)

    RecordBorder_frame := 0
    SetTimer(DrawRecordBorderFrame, 30)
}

DrawRecordBorderFrame() {
    global RecordBorder, RecordBorder_frame

    if (!IsSet(RecordBorder) || RecordBorder == "") {
        SetTimer(DrawRecordBorderFrame, 0)
        return
    }

    f := Mod(RecordBorder_frame, 150)
    RecordBorder_frame++
    pulse := (Sin(f * 0.12) + 1) / 2
    alpha := Round(160 + 95 * pulse)
    RecordBorder.SetAlpha(alpha)
}

HideRecordBorder() {
    global RecordBorder

    SetTimer(DrawRecordBorderFrame, 0)
    if (IsSet(RecordBorder) && RecordBorder != "") {
        try RecordBorder.Destroy()
    }
    RecordBorder := ""
    RecordBorder_frame := 0
}
