#Requires AutoHotkey v2.0
#Include TimeoutPolicy.ahk
#Include FileStamp.ahk

; =================================================================
; §16 等待指令执行端 —— 检测间隔与轮询
;
; 每种等待 = WaitCheckOnce 的一个分支。变化类在开始时记基准，
; 基准放 WaitStateMap（表ID|条目ID），不写回共享的 Data。
; 中断与其它指令一致：WaitIfPaused / item.Killed / InterruptibleSleep。
; =================================================================

global WaitStateMap := Map()
global WaitKeyCapOn := false
global WaitKeyCapCB := ""
global WaitKeyCapIH := ""
global WaitKeyWatchCount := 0
global WaitKeyWatchIH := ""
global WaitKeyPulses := Map()
global WaitKeyPulseSeq := 0

; ---------- 轮询骨架 ----------

OnWait(tableItem, cmd, index) {
    paramArr := StrSplit(cmd, "_")
    Data := GetMacroCMDData(paramArr[1])
    if (!IsObject(Data))
        return
    Data := Data.Clone()
    t := WaitTypeNum(Data)
    ; 纯时间等待由目标时间决定，不解析旧超时参数、不重试，也不覆盖上一次超时状态。
    if (t == "等待时间") {
        Data.TimeoutMs := 0
        WaitRunOnce(tableItem, index, Data, t)
        return
    }
    Data.TimeoutMs := TimeoutPolicy.ResolveMs(Data.TimeoutMs, (text) => GetReplaceVarText(tableItem, index, text), 4294967295, 0)
    if (t == "等待确定")
        return RunWaitConfirmation(tableItem, index, Data.ConfirmConfig, Data)
    item := GetItemByIndex(tableItem, index)
    if (!IsObject(item))
        return
    cancelled := () => item.Killed || GetItemByIndex(tableItem, index) != item
    action := TimeoutPolicy.Get(Data)
    loop {
        timedOut := WaitRunOnce(tableItem, index, Data, t)
        if (cancelled() || timedOut == "")
            return
        if (!timedOut || !TimeoutPolicy.CanRetry(action, A_Index, Data))
            break
        if (!TimeoutPolicy.WaitBeforeRetry(cancelled))
            return
    }
    WaitWriteStatus(Data, timedOut)
    if (timedOut && TimeoutPolicy.Stops(action))
        throw Error(GetLang("等待超时。"))
}

WaitRunOnce(tableItem, index, Data, t) {
    cfg := (t == "等待时间" || t == "等待时间区间") ? Data.TimeConfig : ""
    targetMs := ""
    if (t == "等待时间") {
        kind := TimeNormWaitType(cfg.Param2)
        if (kind == "毫秒" || kind == "毫秒-随机")
            return WaitMilliseconds(tableItem, index, Data, kind == "毫秒-随机")
        ; 相对时长保留开始时的毫秒部分，避免跨整秒时提前结束。
        targetMs := TimeWaitTargetMilliseconds(tableItem, index, cfg)
        if (targetMs == "") {
            targetTime := TimeCalcTargetDateTime(tableItem, index, cfg)
            if (targetTime == "")
                return
        }
    }
    waitOutside := t == "等待时间区间" && InputField(cfg, "WaitOutside", false)
    mismatchAction := t == "等待时间区间" && !waitOutside ? TimeNormMismatch(InputField(cfg, "Param4", "跳过")) : ""
    timeoutMs := Data.TimeoutMs
    deadline := timeoutMs > 0 ? DllCall("GetTickCount64", "UInt64") + timeoutMs : 0
    iv := Data.Interval
    if (!IsNumber(iv) || Number(iv) <= 0)
        iv := 500
    key := WaitStateKey(tableItem, index)
    keyWait := (t == "等待按键按下" || t == "等待按键松开")
    watchKey := keyWait && !(Data.HasProp("KeyDevice") && Data.KeyDevice == "手柄")
    timedOut := false
    try {
        if (watchKey)
            WaitInstallKeyWatch()
        WaitInitBaseline(tableItem, index, Data)
        Loop {
            WaitIfPaused(tableItem, index)
            item := tableItem.Items[index]
            if (!item || item.Killed)
                return
            if (deadline && DllCall("GetTickCount64", "UInt64") >= deadline) {
                timedOut := true
                break
            }
            switch t {
                case "等待时间":
                    matched := targetMs != "" ? UnixNow() >= targetMs : A_Now >= targetTime
                case "等待时间区间":
                    matched := TimeWindowInRange(tableItem, index, cfg, waitOutside)
                    if (!matched && mismatchAction == "终止") {
                        KillTableItemMacro(tableItem, index)
                        return
                    }
                    if (mismatchAction == "跳过")
                        matched := true
                default:
                    matched := WaitCheckOnce(tableItem, index, Data)
            }
            if (matched) {
                timedOut := deadline && DllCall("GetTickCount64", "UInt64") >= deadline
                break
            }
            FloatInterval := 500
            try FloatInterval := RandomizeDurationByPercent(iv, MainSoftData.PreIntervalFloat)
            if (!IsNumber(FloatInterval) || FloatInterval < 15)
                FloatInterval := 15
            ; 短按与组合键需要及时复查，避免较短超时内只检测初始状态。
            if (keyWait)
                FloatInterval := Min(FloatInterval, 16)
            if (targetMs != "")
                FloatInterval := Min(FloatInterval, targetMs - UnixNow())
            if (deadline)
                FloatInterval := Min(FloatInterval, deadline - DllCall("GetTickCount64", "UInt64"))
            if (FloatInterval > 0)
                InterruptibleSleep(tableItem, index, FloatInterval)
        }
    } finally {
        if (watchKey)
            WaitRemoveKeyWatch()
        if (WaitStateMap.Has(key))
            WaitStateMap.Delete(key)
    }
    return timedOut
}

; 非时间等待可以保留上次时间设置；无效的隐藏值不阻止其他类型开窗。
WaitTimeEditorState(data) {
    current := data.WaitType == "等待时间" || data.WaitType == "等待时间区间"
    cfg := data.TimeConfig
    range := current ? data.WaitType == "等待时间区间" : InputField(cfg, "SubMode", "等待") == "区间判断"
    try kind := range ? TimeNormWindowType(cfg.Param5) : TimeNormWaitType(cfg.Param2 == "" ? "时长" : cfg.Param2)
    catch as err {
        if (current)
            throw err
        cfg := WaitData().TimeConfig
        range := false, kind := "毫秒"
    }
    return {config: cfg, range: range, kind: kind}
}

WaitMilliseconds(tableItem, index, Data, useRandom := false) {
    cfg := Data.TimeConfig
    duration := WaitParseMilliseconds(TimeResolveValue(tableItem, index, cfg.Param1))
    if (duration < 0)
        return
    if (useRandom) {
        maximum := WaitParseMilliseconds(TimeResolveValue(tableItem, index, InputField(cfg, "RandomMaxMs", "")))
        if (maximum <= duration)
            return
        duration := Random(duration, maximum)
    }
    item := GetItemByIndex(tableItem, index)
    if (!IsObject(item))
        return
    WaitIfPaused(tableItem, index)
    if (item.Killed)
        return
    InterruptibleSleep(tableItem, index, duration)
    return false
}

WaitParseMilliseconds(value) {
    text := Trim(value)
    if (!RegExMatch(text, "^[0-9]{1,10}\z") || Integer(text) > 4294967295)
        return -1
    return Integer(text)
}

WaitWriteStatus(Data, timedOut) => TimeoutPolicy.WriteStatus(Data, timedOut)

WaitStateKey(tableItem, index) {
    return tableItem.ID "|" tableItem.Items[index].ID
}

WaitTypeNum(Data) => CurrentCommandChoice(Data.WaitType, CmdEnumWaitNames())

; ---------- 一次性基准（变化类） ----------

WaitInitBaseline(tableItem, index, Data) {
    key := WaitStateKey(tableItem, index)
    switch WaitTypeNum(Data) {
        case "等待屏幕变化":
            WaitStateMap[key] := WaitScreenFingerprint(tableItem, index, Data)
        case "等待鼠标移动":
            WaitStateMap[key] := WaitMousePos()
        case "等待鼠标停止移动":
            CoordMode("Mouse", "Screen")
            MouseGetPos(&mx, &my)
            WaitStateMap[key] := {x: mx, y: my, tick: A_TickCount}
        case "等待剪切板变化":
            WaitStateMap[key] := WaitClipboardSeq()
        case "等待窗口屏幕变化":
            WaitStateMap[key] := WaitWinClientFingerprint(WaitResolveWindow(tableItem, index, Data.Param1))
        case "等待窗口大小变化":
            WaitStateMap[key] := WaitWinSize(WaitResolveWindow(tableItem, index, Data.Param1))
        case "等待窗口移动":
            WaitWindowMoved(key, WaitResolveWindow(tableItem, index, Data.Param1))
        case "等待按键按下", "等待按键松开":
            WaitStateMap[key] := {keyPulseStart: WaitKeyPulseSeq, armedKeys: Map()}
            if (WaitTypeNum(Data) == "等待按键松开")
                WaitSelectedKeys(tableItem, index, Data, true)
        case "等待文件变化":
            WaitStateMap[key] := WaitFileStamp(WaitResolveText(tableItem, index, Data.Param1))
    }
}

; ---------- 单次检测 ----------

WaitCheckOnce(tableItem, index, Data) {
    key := WaitStateKey(tableItem, index)
    switch WaitTypeNum(Data) {
        case "等待变量值":
            return WaitVariableConditions(tableItem, index, Data)
        case "等待按键按下":
            return WaitSelectedKeys(tableItem, index, Data)
        case "等待按键松开":
            return WaitSelectedKeys(tableItem, index, Data, true)
        case "等待屏幕变化":
            return WaitChanged(key, WaitScreenFingerprint(tableItem, index, Data))
        case "等待鼠标移动":
            return WaitPlainChanged(key, WaitMousePos())
        case "等待鼠标停止移动":
            return WaitMouseStopped(key, Data)
        case "等待剪切板变化":
            return WaitPlainChanged(key, WaitClipboardSeq())
        case "等待进程存在", "等待进程关闭":
            return WaitProcessMatches(tableItem, index, Data, WaitTypeNum(Data) == "等待进程存在")
        case "等待窗口存在":
            return WaitHwndList(tableItem, index, Data.Param1).Length > 0
        case "等待窗口激活":
            hwndList := WaitHwndList(tableItem, index, Data.Param1)
            if (hwndList.Length == 0)
                return false
            try
                return WinActive("ahk_id " hwndList[1])
            return false
        case "等待窗口屏幕变化":
            return WaitChanged(key, WaitWinClientFingerprint(WaitResolveWindow(tableItem, index, Data.Param1)))
        case "等待窗口大小变化":
            return WaitChanged(key, WaitWinSize(WaitResolveWindow(tableItem, index, Data.Param1)))
        case "等待窗口移动":
            return WaitWindowMoved(key, WaitResolveWindow(tableItem, index, Data.Param1))
        case "等待窗口关闭":
            spec := WaitResolveWindow(tableItem, index, Data.Param1)
            if (spec == "")
                return false
            return WaitLiveWindows(spec).Length == 0
        case "等待窗口最小化":
            hwndList := WaitHwndList(tableItem, index, Data.Param1)
            if (hwndList.Length == 0)
                return false
            try
                return WinGetMinMax("ahk_id " hwndList[1]) == -1
            return false
        case "等待文件存在":
            return WaitFileExists(WaitResolveText(tableItem, index, Data.Param1))
        case "等待文件删除":
            path := WaitResolveText(tableItem, index, Data.Param1)
            return path != "" && !WaitFileExists(path)
        case "等待文件变化":
            return WaitChanged(key, WaitFileStamp(WaitResolveText(tableItem, index, Data.Param1)))
    }
    return false
}

; 空基准先记下，避免「目标刚出现」被当成一次变化
WaitChanged(key, cur) {
    base := WaitStateMap.Has(key) ? WaitStateMap[key] : ""
    if (cur == "" || base == "") {
        ; 目标消失后清掉旧基准，重现时只建立新基准。
        WaitStateMap[key] := cur
        return false
    }
    return cur != base
}

WaitPlainChanged(key, cur) {
    if (!WaitStateMap.Has(key)) {
        WaitStateMap[key] := cur
        return false
    }
    return cur != WaitStateMap[key]
}

; ---------- 参数解析 ----------

WaitResolveText(tableItem, index, raw) {
    raw := String(raw)
    if (raw == "")
        return ""
    if (InStr(raw, "{"))
        return GetReplaceVarText(tableItem, index, raw)
    if (IsNumber(raw))
        return raw
    if (TryGetTabVarValue(&v, tableItem, index, raw, false))
        return String(v)
    keyed := GetLangKey(raw)
    if (keyed != raw && TryGetTabVarValue(&v, tableItem, index, keyed, false))
        return String(v)
    return raw
}

WaitResolveNum(tableItem, index, raw, fallback := 0) {
    text := WaitResolveText(tableItem, index, raw)
    return IsNumber(text) ? Integer(text) : fallback
}

WaitResolveWindow(tableItem, index, winInfo) {
    winInfo := ResolveBindWindow(tableItem, index, winInfo)
    if (winInfo == "" || !InStr(winInfo, "{"))
        return winInfo
    return GetReplaceVarText(tableItem, index, winInfo)
}

WaitHwndList(tableItem, index, winInfo) {
    return WaitLiveWindows(WaitResolveWindow(tableItem, index, winInfo))
}

WaitLiveWindows(spec) {
    ; 句柄变量在窗口关闭后仍可能保存旧值。
    live := []
    for hwnd in GetHwndList(spec)
        if (hwnd && DllCall("user32\IsWindow", "Ptr", hwnd))
            live.Push(hwnd)
    return live
}

; ---------- 按键 ----------

WaitNormKeyName(key) {
    key := Trim(String(key))
    if (key == "")
        return ""
    static alias := Map(
        "左键", "LButton", "鼠标左键", "LButton",
        "右键", "RButton", "鼠标右键", "RButton",
        "中键", "MButton", "鼠标中键", "MButton",
        "侧键1", "XButton1", "侧键2", "XButton2",
        "滚轮上", "WheelUp", "滚轮下", "WheelDown",
        "滚轮左", "WheelLeft", "滚轮右", "WheelRight")
    if (alias.Has(key))
        key := alias[key]
    keyed := GetLangKey(key)
    if (keyed != key && alias.Has(keyed))
        key := alias[keyed]
    else if (keyed != key)
        key := keyed
    return NormalizeKeyPickerName(key)
}

; 松开：开始时已按下则等它松开；否则先看到按下，再等到松开
WaitInstallKeyWatch() {
    global WaitKeyWatchCount, WaitKeyWatchIH
    WaitKeyWatchCount++
    if (WaitKeyWatchCount > 1)
        return
    WaitKeyPulses.Clear()
    ih := InputHook("V")
    ih.KeyOpt("{All}", "N")
    ih.OnKeyDown := WaitKeyWatchDown
    try ih.Start()
    WaitKeyWatchIH := ih
    for hk in WaitWheelKeys()
        try Hotkey("~*" hk, WaitKeyWatchWheel, "On")
}

WaitRemoveKeyWatch() {
    global WaitKeyWatchCount, WaitKeyWatchIH
    if (WaitKeyWatchCount <= 0)
        return
    WaitKeyWatchCount--
    if (WaitKeyWatchCount > 0)
        return
    if (IsObject(WaitKeyWatchIH)) {
        try WaitKeyWatchIH.Stop()
        WaitKeyWatchIH := ""
    }
    for hk in WaitWheelKeys()
        try Hotkey("~*" hk, WaitKeyWatchWheel, "Off")
    WaitKeyPulses.Clear()
}

WaitKeyWatchDown(ih, vk, sc) {
    try WaitRecordKeyPulse(GetKeyName(Format("vk{:x}sc{:x}", vk, sc)))
}

WaitKeyWatchWheel(thisHotkey) {
    WaitRecordKeyPulse(RegExReplace(thisHotkey, "^[~\*]+"))
}

WaitRecordKeyPulse(name) {
    global WaitKeyPulseSeq
    key := StrLower(WaitNormKeyName(name))
    if (key == "")
        return
    WaitKeyPulseSeq++
    WaitKeyPulses[key] := WaitKeyPulseSeq
    if (RegExMatch(key, "^[lr](ctrl|alt|shift|win)$", &modifier))
        WaitKeyPulses[modifier[1]] := WaitKeyPulseSeq
}

WaitWheelKeys() {
    return ["WheelUp", "WheelDown", "WheelLeft", "WheelRight"]
}

; 编辑器录入一颗按键。Esc 或超时取消。
WaitBeginKeyCapture(callback) {
    global WaitKeyCapOn, WaitKeyCapCB, WaitKeyCapIH
    WaitEndKeyCapture()
    while (GetKeyState("LButton", "P") || GetKeyState("RButton", "P") || GetKeyState("MButton", "P"))
        Sleep(15)
    WaitKeyCapCB := callback
    WaitKeyCapOn := true
    ih := InputHook("V T15")
    ih.KeyOpt("{All}", "E")
    ih.OnEnd := WaitKeyCapOnEnd
    WaitKeyCapIH := ih
    try ih.Start()
    for hk in WaitCaptureMouseKeys()
        try Hotkey("~*" hk, WaitKeyCapOnMouse, "On")
    try MyToolTipContent(GetLang("请按下要等待的按键（Esc 取消）"))
}

WaitKeyCapOnEnd(ih, *) {
    global WaitKeyCapOn
    if (!WaitKeyCapOn)
        return
    key := ih.EndKey
    if (key == "" || key == "Escape") {
        WaitEndKeyCapture()
        return
    }
    WaitFinishKeyCapture(key)
}

WaitKeyCapOnMouse(thisHotkey) {
    global WaitKeyCapOn
    if (!WaitKeyCapOn)
        return
    WaitFinishKeyCapture(RegExReplace(thisHotkey, "^[~\*]+"))
}

WaitFinishKeyCapture(key) {
    global WaitKeyCapOn, WaitKeyCapCB
    if (!WaitKeyCapOn)
        return
    cb := WaitKeyCapCB
    WaitEndKeyCapture()
    key := WaitNormKeyName(key)
    if (cb != "" && key != "")
        cb(key)
}

WaitEndKeyCapture() {
    global WaitKeyCapOn, WaitKeyCapCB, WaitKeyCapIH
    WaitKeyCapOn := false
    WaitKeyCapCB := ""
    if (IsObject(WaitKeyCapIH)) {
        try WaitKeyCapIH.Stop()
        WaitKeyCapIH := ""
    }
    for hk in WaitCaptureMouseKeys()
        try Hotkey("~*" hk, WaitKeyCapOnMouse, "Off")
    try {
        MySoftData.ToolTipEndTime := 0
        ToolTip()
    }
}

WaitCaptureMouseKeys() {
    return ["LButton", "RButton", "MButton", "XButton1", "XButton2"
        , "WheelUp", "WheelDown", "WheelLeft", "WheelRight"]
}

; ---------- 屏幕 / 鼠标 / 剪切板 ----------

WaitMousePos() {
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    return mx "|" my
}

WaitMouseStopped(key, Data) {
    if (!WaitStateMap.Has(key) || !IsObject(WaitStateMap[key]))
        return false
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    st := WaitStateMap[key]
    if (st.x != mx || st.y != my) {
        st.x := mx
        st.y := my
        st.tick := A_TickCount
        return false
    }
    need := Data.HasProp("Interval") ? Data.Interval : 500
    if (!IsNumber(need) || Number(need) < 50)
        need := 50
    return (A_TickCount - st.tick) >= Integer(need)
}

WaitClipboardSeq() {
    try
        return DllCall("GetClipboardSequenceNumber", "uint")
    return 0
}

; 固定 16×16 采样，避免整屏逐点取色把轮询拖死
WaitRectFingerprint(x1, y1, x2, y2) {
    if (!IsNumber(x1) || !IsNumber(y1) || !IsNumber(x2) || !IsNumber(y2))
        return ""
    x1 := Integer(x1), y1 := Integer(y1), x2 := Integer(x2), y2 := Integer(y2)
    if (x2 < x1) {
        t := x1
        x1 := x2
        x2 := t
    }
    if (y2 < y1) {
        t := y1
        y1 := y2
        y2 := t
    }
    w := x2 - x1
    h := y2 - y1
    if (w < 4 || h < 4)
        return ""
    CoordMode("Pixel", "Screen")
    stepX := Max(1, w // 16)
    stepY := Max(1, h // 16)
    hash := 2166136261
    got := 0
    yy := y1
    while (yy <= y2) {
        xx := x1
        while (xx <= x2) {
            col := WaitPixelAt(xx, yy)
            if (col != "") {
                try {
                    hash ^= Integer(col)
                    hash := (hash * 16777619) & 0xFFFFFFFF
                    got++
                }
            }
            xx += stepX
        }
        yy += stepY
    }
    return got > 0 ? Format("{:08X}", hash) : ""
}

WaitPixelAt(x, y) {
    col := ""
    try col := PixelGetColor(x, y)
    if (col == "")
        try col := PixelGetColor(x, y, "Alt")
    return col
}

WaitScreenFingerprint(tableItem, index, Data) {
    x1 := WaitResolveNum(tableItem, index, Data.StartPosX, 0)
    y1 := WaitResolveNum(tableItem, index, Data.StartPosY, 0)
    x2 := WaitResolveNum(tableItem, index, Data.EndPosX, 0)
    y2 := WaitResolveNum(tableItem, index, Data.EndPosY, 0)
    return WaitRectFingerprint(x1, y1, x2, y2)
}

; WinGetClientPos 给出的已是屏幕坐标
WaitWinClientFingerprint(winInfo) {
    hwndList := GetHwndList(winInfo)
    if (hwndList.Length == 0)
        return ""
    try {
        WinGetClientPos(&x, &y, &w, &h, "ahk_id " hwndList[1])
        if (w <= 2 || h <= 2)
            return ""
        return WaitRectFingerprint(x, y, x + w - 1, y + h - 1)
    }
    return ""
}

WaitWinSize(winInfo) {
    hwndList := GetHwndList(winInfo)
    if (hwndList.Length == 0)
        return ""
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwndList[1])
        return w "|" h
    }
    return ""
}

WaitWindowMoved(key, winInfo) {
    base := WaitStateMap.Get(key, "")
    hwnds := WaitLiveWindows(winInfo)
    if (!hwnds.Length) {
        WaitStateMap[key] := ""
        return false
    }
    hwnd := hwnds[1]
    if (IsObject(base)) {
        for candidate in hwnds {
            if (candidate == base.Hwnd) {
                hwnd := candidate
                break
            }
        }
    }
    try {
        target := "ahk_id " hwnd
        if (WinGetMinMax(target) == -1)
            return false
        WinGetPos(&x, &y, , , target)
        WaitStateMap[key] := {Hwnd: hwnd, X: x, Y: y}
        return IsObject(base) && base.Hwnd == hwnd && (base.X != x || base.Y != y)
    }
    return false
}

; ---------- 进程 / 文件 ----------

WaitProcessMatches(tableItem, index, Data, expectedAlive) {
    target := Trim(WaitResolveText(tableItem, index, Data.Param1))
    if (target == "")
        return false
    if (Data.HasOwnProp("ProcessTargetType") && Data.ProcessTargetType == "PID") {
        pid := WaitParsePid(target)
        return pid != 0 && (!!ProcessExist(pid) == expectedAlive)
    }
    return WaitProcessAlive(target) == expectedAlive
}

WaitParsePid(text) {
    if (!RegExMatch(text, "^[0-9]{1,10}\z"))
        return 0
    pid := Integer(text)
    return pid <= 4294967295 ? pid : 0
}

WaitProcessAlive(name) {
    name := Trim(name, " `t`"")
    if (name == "")
        return false
    if (InStr(name, "\") || InStr(name, "/"))
        try SplitPath(name, &name)
    if (name == "")
        return false
    if (ProcessExist(name))
        return true
    if (!InStr(name, ".") && ProcessExist(name ".exe"))
        return true
    return false
}

WaitFileExists(path) {
    path := Trim(path, " `t`"")
    if (path == "")
        return false
    try
        return FileExist(path) != ""
    return false
}

WaitFileStamp(path) {
    path := Trim(path, " `t`"")
    stamp := FileStamp(path)
    return stamp == "0" ? "" : stamp
}

; ---------- 日期 ----------

; 解析为 YYYYMMDDHH24MISS。仅时刻（8:00）且已过，则取下一天。
WaitParseDateTime(s) {
    s := Trim(s)
    if (s == "")
        return ""
    if (RegExMatch(s, "^(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?$", &tm)) {
        target := Format("{}{:02}{:02}{:02}", A_YYYY A_MM A_DD, tm[1], tm[2], (tm.Count >= 3 && tm[3] != "") ? tm[3] : 0)
        if (!WaitValidTimestamp(target))
            return ""
        if (target <= A_Now)
            target := DateAdd(target, 1, "Days")
        return target
    }
    digits := RegExReplace(s, "\D")
    if (RegExMatch(s, "^\d{14}$"))
        return WaitValidTimestamp(s) ? s : ""
    if (RegExMatch(s, "^\d{8}$"))
        return WaitValidTimestamp(s "000000") ? s "000000" : ""
    if (RegExMatch(s, "(\d{4})[-/年. ](\d{1,2})[-/月. ](\d{1,2})", &m)) {
        y := m[1]
        mo := Format("{:02}", m[2])
        d := Format("{:02}", m[3])
        h := "00", mi := "00", se := "00"
        if (RegExMatch(s, "(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?", &mt)) {
            h := Format("{:02}", mt[1])
            mi := Format("{:02}", mt[2])
            se := (mt.Count >= 3 && mt[3] != "") ? Format("{:02}", mt[3]) : "00"
        }
        target := y mo d h mi se
        return WaitValidTimestamp(target) ? target : ""
    }
    return ""
}

WaitValidTimestamp(value) {
    try {
        DateAdd(value, 0, "Seconds")
        return true
    } catch as e {
        try RMTLogDiag("等待", "校验日期参数失败: " e.Message)
        return false
    }
}

WaitHintText(waitType) {
    switch CmdEnumWait(waitType) {
        case "等待鼠标移动":
            return "鼠标相对开始等待时的位置发生移动后继续"
        case "等待鼠标停止移动":
            return "鼠标保持不动达到一个检测间隔后继续"
        case "等待剪切板变化":
            return "剪切板内容发生变化后继续"
    }
    return ""
}


WaitIsVariableReference(text) => RegExMatch(text, "^\{[^{}\r\n]+\}$")

WaitVariableConditions(tableItem, index, Data) {
    if (!Data.Conditions.Length)
        return false
    any := CmdEnumLogic(Data.ConditionLogic) == "或"
    for condition in Data.Conditions {
        found := TryGetCompareOperand(&value, tableItem, index, condition.Variable, false)
        operator := GetLangKey(condition.Operator)
        switch operator {
            case "变量存在", "变量不存在":
                matched := WaitIsVariableReference(condition.Variable) && (operator == "变量存在" ? found : !found)
            default:
                matched := found && TryGetCompareOperand(&expected, tableItem, index, condition.Value, false) && WaitCompareValues(value, expected, operator)
        }
        if (matched == any)
            return any
    }
    return !any
}

WaitCompareValues(value, expected, operator) {
    value := Trim(String(value)), expected := Trim(String(expected))
    switch GetLangKey(operator) {
        case "等于":
            return value == expected
        case "不等于":
            return !(value == expected)
        case "包含":
            return InStr(value, expected) > 0
    }
    if (!IsNumber(value) || !IsNumber(expected))
        return false
    a := Number(value), b := Number(expected)
    switch GetLangKey(operator) {
        case "大于":
            return a > b
        case "大于等于":
            return a >= b
        case "小于":
            return a < b
        case "小于等于":
            return a <= b
    }
    return false
}

WaitJoyKey(key) {
    if (RegExMatch(key, "i)^(?:(?:Joy)?Axis)?(L[XY]|R[XY]|LT|RT):(-?[0-9]+)$", &m))
        return "JoyAxis" StrUpper(m[1]) ":" m[2]
    if (RegExMatch(key, "i)^(?:Joy)?Dpad(Up|Down|Left|Right|None)$", &m))
        return "JoyDpad" StrTitle(m[1])
    if (RegExMatch(key, "i)^(?:Joy)?Axis([LR][XY])(Min|Max)$", &m))
        return "JoyAxis" StrUpper(m[1]) StrTitle(m[2])
    inn := JoyShortToInternal(key)
    return inn != "" ? inn : key
}

WaitAxisDefault(keys) {
    result := ""
    for key in keys {
        if (!RegExMatch(key, ":(-?[0-9]+)$", &m) || Integer(m[1]) == 0)
            continue
        direction := Integer(m[1]) < 0 ? "小于等于" : "大于等于"
        if (result != "" && result != direction)
            return "按方向比较"
        result := direction
    }
    return result == "" ? "等于设定值" : result
}

WaitKeysHaveAxis(keys) {
    for key in keys
        if (RegExMatch(Trim(key), "i)^(?:(?:Joy)?Axis)?(?:L[XY]|R[XY]|LT|RT):-?[0-9]+$"))
            return true
    return false
}

WaitSelectedKeys(tableItem, index, Data, released := false) {
    options := Data.HasProp("KeyOptions") ? Data.KeyOptions : {KeyArr: [], CheckType: "", StateType: ""}
    keys := options.KeyArr
    if (!keys.Length)
        keys := GetPressKeyArr(WaitResolveText(tableItem, index, Data.Param1))
    if (!keys.Length)
        return false
    joy := Data.HasProp("KeyDevice") && Data.KeyDevice == "手柄"
    analog := WaitKeysHaveAxis(keys)
    any := !analog && CmdEnumZh(options.CheckType, CmdEnumKeyCheckNames()) == "有一个按下"
    byDirection := analog && options.CheckType == "按方向比较"
    cmp := analog && !byDirection ? CurrentJoyCheck(options.CheckType) : "大于等于"
    stateMode := CmdEnumZh(options.StateType, CmdEnumStateNames()) == "物理状态" ? "P" : ""
    stateKey := WaitStateKey(tableItem, index)
    if (!WaitStateMap.Has(stateKey))
        WaitStateMap[stateKey] := {keyPulseStart: WaitKeyPulseSeq, armedKeys: Map()}
    state := WaitStateMap[stateKey]
    result := !any
    for key in keys {
        if (joy || analog)
            key := WaitJoyKey(Trim(key))
        else {
            key := WaitNormKeyName(Trim(key))
            if (InStr(key, "{") || (!GetKeyVK(key) && key != "逗号" && InStr(key, "Wheel") != 1))
                key := WaitNormKeyName(Trim(WaitResolveText(tableItem, index, key)))
        }
        compare := byDirection ? WaitAxisDefault([key]) : cmp
        down := IsCheckKeyPressed(key == "逗号" ? "," : key, stateMode, compare, joy)
        if (analog) {
            result := result && down
            continue
        }
        ; 滚轮没有持续按下状态。多键同时按下仍要求普通键处于按下状态。
        wheel := !joy && InStr(key, "Wheel") == 1
        usePulse := !joy && (wheel || (stateMode == "P" && (released || any || keys.Length == 1)))
        pulse := usePulse && WaitKeyPulses.Get(StrLower(key), 0) > state.keyPulseStart
        matched := down
        if (released) {
            if (down || pulse)
                state.armedKeys[key] := true
            matched := state.armedKeys.Has(key) && !down
        } else if (pulse)
            matched := true
        if (any && matched)
            result := true
        else if (!any && !matched)
            result := false
    }
    ; 摇杆的两个分量共同定义一个区域，进入后离开即为松开。
    if (analog && released) {
        if (result)
            state.axisArmed := true
        return state.HasProp("axisArmed") && !result
    }
    return result
}

WaitGroupNames() => ["时间", "屏幕变化", "鼠标", "文件", "剪切板", "窗口", "进程", "按键", "变量", "确定"]
WaitGroupTypes(group) {
    switch group {
        case "窗口":
            return ["等待窗口存在", "等待窗口激活", "等待窗口屏幕变化", "等待窗口大小变化", "等待窗口移动", "等待窗口关闭", "等待窗口最小化"]
        case "屏幕变化":
            return ["等待屏幕变化"]
        case "鼠标":
            return ["等待鼠标移动", "等待鼠标停止移动"]
        case "按键":
            return ["等待按键按下", "等待按键松开"]
        case "变量":
            return ["等待变量值"]
        case "进程":
            return ["等待进程存在", "等待进程关闭"]
        case "文件":
            return ["等待文件存在", "等待文件删除", "等待文件变化"]
        case "剪切板":
            return ["等待剪切板变化"]
        case "时间":
            return ["等待时间", "等待时间区间"]
        case "确定":
            return ["等待确定"]
    }
    return []
}
