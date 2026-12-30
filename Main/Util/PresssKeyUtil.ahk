#Requires AutoHotkey v2.0
; ------------------------------------------------------------
; Helper
; ------------------------------------------------------------
GetHoldBucket(tableItem, index) {
    item := GetItemByIndex(tableItem, index)
    if (item && item.HoldKey)
        return item.HoldKey
    return Map()
}

; Worker 启动时挂上同步回调；主进程保持为空，避免引用 Worker 专有函数
global MyHoldKeyNotify := ""

; Worker 按下/抬起时同步到主进程，强杀 Worker 后主进程仍能松开残留按键
NotifyHoldKeyChange(tableItem, index, key, state, source := "") {
    global MyHoldKeyNotify
    if (MyHoldKeyNotify = "" || !IsObject(tableItem) || index < 1)
        return
    try {
        item := GetItemByIndex(tableItem, index)
        if (!item)
            return
        MyHoldKeyNotify.Call(tableItem.ID, item.ID, key, state, source)
    } catch as e {
        try RMTLogDiag("按键", "长按通知回调失败: " e.Message)
    }
}

; 主进程和 Worker 都可能发送按键。只向外设窗异步投递显示状态，不等待渲染。
PostPeripheralInput(code, flags, expectedHwnd := 0) {
    ; 普通和 AHI 位移分别节流，左键按下后的首步必须送达，避免短拖动被吞掉。
    static lastMove := Map(0, -16, 2, -16)
    try {
        if (code == 265 && flags < 4) {
            now := A_TickCount
            if (((now - lastMove[flags]) & 0xFFFFFFFF) < 16)
                return
            lastMove[flags] := now
        } else if (code == 1 && (flags & 1))
            lastMove[0] := lastMove[2] := -16
        hwnd := DllCall("FindWindowW", "Str", "RMT_PeripheralHost", "Ptr", 0, "Ptr")
        if (hwnd && (!expectedHwnd || hwnd == expectedHwnd)
            && DllCall("PostMessageW", "Ptr", hwnd, "UInt", 0x82B3, "UPtr", code, "Ptr", flags))
            return hwnd
    }
    return 0
}

; 位移和滚轮是一次性事件，不进入长按记录。标志 2 供宿主过滤 AHI 回送的原始输入。
PeripheralMoveEvent(ahi := false) => PostPeripheralInput(265, ahi ? 2 : 0)
PeripheralWheelEvent(ahi := false) => PostPeripheralInput(266, ahi ? 2 : 0)

; 与随后执行的 MouseMove / Click 使用相同的坐标模式，原地点击不触发移动。
; 原生慢移只在调用前后各通知一次。4 同时表示首步，8 只结束；两者不参与节流。
PeripheralMoveTo(x, y, relative := false, slow := false) {
    try {
        if relative
            startX := startY := 0
        else
            MouseGetPos(&startX, &startY)
        if (x != startX || y != startY) {
            if slow
                return PostPeripheralInput(265, 4)
            PeripheralMoveEvent()
        }
    }
    return 0
}

PeripheralMoveEnd(hwnd) {
    ; 未启用外设或宿主已重启时，不向新窗口发送孤立的结束事件。
    if hwnd
        PostPeripheralInput(265, 8, hwnd)
}

PeripheralKeyEvent(key, down, source := "") {
    try {
        if InStr(key, "Joy") == 1
            return
        if InStr(key, "BGKey:") == 1
            key := StrSplit(key, ":", , 3)[3]
        else if InStr(key, "BGMouse:") == 1
            key := ["LButton", "MButton", "RButton"][Integer(StrSplit(key, ":")[3])]
        if key == "NumpadEnter"
            return
        vk := GetKeyVK(key)
        if vk > 0 && vk < 256
            PostPeripheralInput(vk, !!down | (source == "AHI" ? 2 : 0))
    }
}

TrackDown(bucket, key, source, tableItem := "", index := 0) {
    if !MySoftData.OnlyDownKeyMap.Has(key) {
        ; 后台拖动每步都会更新释放坐标，不重复显示为按下。
        updatePoint := InStr(key, "BGMouse:") == 1 && bucket.Has(key)
        bucket[key] := source
        if (!updatePoint)
            PeripheralKeyEvent(key, true, source)
        if (tableItem != "")
            NotifyHoldKeyChange(tableItem, index, key, 1, source)
    } else if (source != "AHI" && InStr(key, "Wheel") == 1)
        PeripheralWheelEvent()
}

TrackUp(bucket, key, tableItem := "", index := 0) {
    if !MySoftData.OnlyDownKeyMap.Has(key) {
        PeripheralKeyEvent(key, false, bucket.Get(key, ""))
        if (bucket.Has(key))
            bucket.Delete(key)
        if (tableItem != "")
            NotifyHoldKeyChange(tableItem, index, key, 0, "")
    }
}

ClearDpadHoldState(bucket, tableItem := "", index := 0) {
    for dpadKey, _ in bucket.Clone() {
        if (InStr(dpadKey, "JoyDpad") != 1)
            continue
        bucket.Delete(dpadKey)
        if (tableItem != "")
            NotifyHoldKeyChange(tableItem, index, dpadKey, 0, "")
    }
}

KeyboardSender(mode) {
    static senders := Map("AHK Send", SendNormalKey, "keybd_event", SendGameModeKey,
        "AHI", SendAHIKey, "VIIPER", SendViiperKey)
    return senders.Get(mode, SendNormalKey)
}

SendKeysUp(keys, tableItem, index, Action) {
    Loop keys.Length {
        key := keys[keys.Length - A_Index + 1]
        SendSingleKey(key, 0, tableItem, index, Action)
    }
}
SendKeysDown(keys, tableItem, index, Action) {
    for key in keys
        SendSingleKey(key, 1, tableItem, index, Action)
}

; ------------------------------------------------------------
; Wrapper
; ------------------------------------------------------------
SendKeyWrapper(KeyArrStr, holdTime, tableItem, index, keyType, Action) {
    KeyArrStr := StrReplace(KeyArrStr, "逗号", ",")
    KeyArr := GetPressKeyArr(KeyArrStr)
    if (InStr(KeyArrStr, "Joy")) {
        arrText := ""
        if (IsObject(KeyArr)) {
            for k in KeyArr
                arrText .= (arrText = "" ? "" : ",") k
        }
        JoyDebugLog(Format("SendKeyWrapper in={} keyType={} hold={} arr=[{}] len={}"
            , KeyArrStr, keyType, holdTime, arrText, IsObject(KeyArr) ? KeyArr.Length : -1), "send")
    }
    if !IsObject(KeyArr) || (KeyArr.Length = 0) {
        if (InStr(KeyArrStr, "Joy"))
            JoyDebugLog(Format("SendKeyWrapper ABORT empty KeyArr for '{}'", KeyArrStr), "send")
        return
    }

    switch CmdEnumKeyAct(keyType) {
        case "按下":
            SendKeysDown(KeyArr, tableItem, index, Action)
        case "松开":
            SendKeysUp(KeyArr, tableItem, index, Action)
        case "点击":
            SendKeysDown(KeyArr, tableItem, index, Action)
            if (IsObject(tableItem)) {
                InterruptibleSleep(tableItem, index, holdTime, false)
                item := GetItemByIndex(tableItem, index)
                if (item && item.Killed)
                    return
            } else {
                Sleep(holdTime)
            }
            SendKeysUp(KeyArr, tableItem, index, Action)
    }
}

SendSingleKey(key, state, tableItem, index, Action) {
    static BrightKeyMap := Map("Bright_Up", 0, "Bright_Down", 0)
    if BrightKeyMap.Has(key) {
        if state
            SetBrightnessByKey(key)
        return
    }

    if !state && MySoftData.OnlyDownKeyMap.Has(key)
        return

    bucket := GetHoldBucket(tableItem, index)
    if (!state && bucket.Has(key) && !RegExMatch(key, "^Joy")) {
        ReleaseTrackedKey(key, bucket[key], tableItem, index)
        return
    }

    ; 手柄键使用独立的设备输出，跳过桌面按键状态检查。
    if (RegExMatch(key, "^Joy"))
        return SendJoyKey(key, state, tableItem, index)
    if state && HandleRepeatedKeyDown(key, tableItem, index, Action)
        return

    Action(key, state, tableItem, index)
}

; ------------------------------------------------------------
; Repeated key-down policy
; ------------------------------------------------------------
IsDesktopKeyPressed(key) {
    vk := GetKeyVK(key)
    if (!vk || MySoftData.OnlyDownKeyMap.Has(key))
        return false
    ; GetKeyState 的逻辑状态跟随调用线程的消息队列，可能仍是上一次输入。
    ; 获取当前桌面状态，并将逻辑左右键映射回系统的物理键位。
    if ((vk == 1 || vk == 2) && DllCall("GetSystemMetrics", "Int", 23, "Int"))
        vk := 3 - vk
    return DllCall("GetAsyncKeyState", "Int", vk, "Short") < 0
}

HandleRepeatedKeyDown(key, tableItem, index, Action) {
    if (RuntimeChoice.Key("KeyDownDownType", MainSoftData.KeyDownDownType) == "允许重复按下" || RegExMatch(key, "^Joy"))
        return false

    try {
        if !IsDesktopKeyPressed(key)
            return false
    } catch as e {
        try RMTLogDiag("按键", "检测物理按键失败: " e.Message)
        return false
    }

    switch RuntimeChoice.Key("KeyDownDownType", MainSoftData.KeyDownDownType) {
        case "自动松开":
            GraphPoolLog("RepeatedKeyDown", Format("tab={1} item={2} key={3} 已按下→先松开", (IsObject(tableItem) ? tableItem.Index : ""), index, key))
            bucket := GetHoldBucket(tableItem, index)
            if (bucket.Has(key))
                ReleaseTrackedKey(key, bucket[key], tableItem, index)
            else
                Action(key, 0, tableItem, index)
        case "忽略重复按下":
            return true
    }
    return false
}

; ------------------------------------------------------------
; Senders
; ------------------------------------------------------------
SendNormalKey(Key, state, tableItem, index) {
    bucket := GetHoldBucket(tableItem, index)

    GraphPoolLog("SendNormalKey", Format("tab={1} item={2} key={3} state={4}"
        , (IsObject(tableItem) ? tableItem.Index : ""), index, Key, state))
    Send("{Blind}{" Key " " (state ? "down" : "up") "}")
    if state
        TrackDown(bucket, Key, "Normal", tableItem, index)
    else
        TrackUp(bucket, Key, tableItem, index)
}

SendAHIKey(Key, state, tableItem, index) {
    if !InitAHI()
        return

    ; AHI 只认扫描码，多媒体/浏览器键（Volume_*/Media_*/Browser_*/Launch_*）一律发不出去。
    ; 发送失败时回退到普通 AHK Send，而不是静默丢弃。
    ; SendNormalKey 内部会自己 TrackDown/TrackUp（source 记为 Normal），所以这里直接 return。
    ; down/up 对称：失败与否只由键名决定，一次宏期间不变，不会出现按下与抬起走不同通道。
    if (state && InStr(Key, "Wheel") == 1)
        PeripheralWheelEvent(true)
    if !AhiSendKey(Key, state) {
        SendNormalKey(Key, state, tableItem, index)
        return
    }

    bucket := GetHoldBucket(tableItem, index)
    if state
        TrackDown(bucket, Key, "AHI", tableItem, index)
    else
        TrackUp(bucket, Key, tableItem, index)
}

SendGameModeKey(Key, state, tableItem, index) {
    if (!SendGameMouseKey(Key, state)) {
        vk := GetKeyVK(Key)
        if (!vk)
            return
        sc := GetKeySC(Key)
        flags := (state ? 0 : 2) | ((sc & 0x100) ? 1 : 0)
        DllCall("keybd_event", "UChar", vk, "UChar", sc, "UInt", flags, "UPtr", 0)
    }
    bucket := GetHoldBucket(tableItem, index)
    if state
        TrackDown(bucket, Key, "Game", tableItem, index)
    else
        TrackUp(bucket, Key, tableItem, index)
}

SendGameMouseKey(key, state) {
    static MouseMap := Map(
        "LButton",   {Down: 0x0002, Up: 0x0004, Data: 0},
        "RButton",   {Down: 0x0008, Up: 0x0010, Data: 0},
        "MButton",   {Down: 0x0020, Up: 0x0040, Data: 0},
        "WheelUp",   {Down: 0x0800, Up: 0,      Data: 120},
        "WheelDown", {Down: 0x0800, Up: 0,      Data: -120},
        "WheelLeft", {Down: 0x1000, Up: 0,      Data: -120},
        "WheelRight",{Down: 0x1000, Up: 0,      Data: 120},
        "XButton1",  {Down: 0x0080, Up: 0x0100, Data: 0x0001},
        "XButton2",  {Down: 0x0080, Up: 0x0100, Data: 0x0002}
    )

    if (!MouseMap.Has(key))
        return false
    info := MouseMap[key]
    flags := state ? info.Down : info.Up
    if (flags)
        DllCall("mouse_event", "UInt", flags, "UInt", 0, "UInt", 0, "Int", info.Data, "UPtr", 0)
    return true
}

; 宏与触发透传共用转换。Worker 只传内部键名，设备映射留给主进程。
SendJoyKey(key, state, tableItem := "", index := 0, axisValue := unset) {
    if (!RegExMatch(key, "^Joy"))
        return false
    if (RegExMatch(key, "^JoyAxis(L[XY]|R[XY]|LT|RT)(Min|Max)?$", &axis)) {
        trigger := axis[1] == "LT" || axis[1] == "RT"
        if (!IsSet(axisValue))
            axisValue := axis[2] == "Min" ? -100 : 100
        value := state && IsNumber(axisValue) ? axisValue : 0
        output := trigger ? Round(Max(0, Min(100, value)) * 255 / 100)
            : Round(Max(-100, Min(100, value)) / 2 + 50)
        if (!MyJoyOutput("Axis", axis[1], output))
            return false
    } else if (RegExMatch(key, "^JoyDpad(None|Up|Down|Left|Right|UpRight|UpLeft|DownRight|DownLeft)$", &direction)) {
        if (!MyJoyOutput("Dpad", direction[1], !!state))
            return false
    } else {
        button := JoyOutputButtonName(key)
        if (button == "JoyLT" || button == "JoyRT") {
            if (!MyJoyOutput("Axis", SubStr(button, 4), state ? 255 : 0))
                return false
        } else if (JoyBackendButton(button, false) == "" || !MyJoyOutput("Btn", button, !!state))
            return false
    }

    if (!IsObject(tableItem))
        return true
    bucket := GetHoldBucket(tableItem, index)
    if (key == "JoyDpadNone" && state)
        ClearDpadHoldState(bucket, tableItem, index)
    else if (state)
        TrackDown(bucket, key, "Joy", tableItem, index)
    else
        TrackUp(bucket, key, tableItem, index)
    return true
}

; ------------------------------------------------------------
; Brightness
; ------------------------------------------------------------
SetBrightnessByKey(key, *) {
    if (key = "Bright_Down")
        ChangeBrightness(false)
    else if (key = "Bright_Up")
        ChangeBrightness(true)
}

ChangeBrightness(isAdd) {
    CurrentBrightness := GetMonitorBrightness()
    Value := Max(0, Min(100, CurrentBrightness + (isAdd ? 10 : -10)))
    wmi := ComObjGet("winmgmts:\\.\root\WMI")
    for item in wmi.ExecQuery("SELECT * FROM WmiMonitorBrightnessMethods")
        item.WmiSetBrightness(1, Value)
}
