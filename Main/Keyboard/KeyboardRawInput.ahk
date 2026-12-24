; =====================================================================
; KeyboardRawInput - Raw Input 键盘输入监听
;
; 键鼠共用隐藏窗口接收 WM_INPUT / WM_INPUT_DEVICE_CHANGE，
; 录制器复用这份数据，避免重复注册导致热键监听失效。
; =====================================================================

class KeyboardRawInput {
    static RIDEV_REMOVE    := 0x00000001
    static RIDEV_INPUTSINK := 0x00000100
    static RIDEV_DEVNOTIFY := 0x00002000

    static WM_INPUT               := 0x00FF
    static WM_INPUT_DEVICE_CHANGE := 0x00FE

    static RIM_TYPEKEYBOARD := 1
    static RID_INPUT        := 0x10000003
    static RIDI_DEVICENAME  := 0x20000007
    static RIDI_DEVICEINFO  := 0x2000000B

    _gui := ""
    _hwnd := 0
    Hwnd => this._hwnd
    _listening := false
    _onKeyEventCb := ""
    OnMouseEvent := 0
    OnRecord := 0
    _mouseRegistered := false
    _onDeviceChangeCb := ""
    _inputCb := ""
    _deviceCb := ""

    __New(onKeyEvent := "", onDeviceChange := "") {
        this._onKeyEventCb := onKeyEvent
        this._onDeviceChangeCb := onDeviceChange
        this._inputCb := ObjBindMethod(this, "_OnInput")
        this._deviceCb := ObjBindMethod(this, "_OnDeviceChange")
    }

    __Delete() {
        this.Stop()
    }

    SetOnKeyEvent(callback) {
        this._onKeyEventCb := callback
    }

    SetOnDeviceChange(callback) {
        this._onDeviceChangeCb := callback
    }

    Start() {
        if (this._listening)
            return true

        if (!this._hwnd) {
            this._gui := Gui("-Caption +ToolWindow", "RMT_KeyboardRawInput")
            this._hwnd := this._gui.Hwnd
        }

        flags := KeyboardRawInput.RIDEV_INPUTSINK | KeyboardRawInput.RIDEV_DEVNOTIFY
        if (!this._RegisterDevice(flags, this._hwnd)) {
            this._Log(RMT_LV_ERROR, "RegisterRawInputDevices failed, A_LastError=" A_LastError)
            return false
        }

        OnMessage(KeyboardRawInput.WM_INPUT, this._inputCb)
        OnMessage(KeyboardRawInput.WM_INPUT_DEVICE_CHANGE, this._deviceCb)
        this._listening := true
        return true
    }

    Stop() {
        if (this._listening) {
            OnMessage(KeyboardRawInput.WM_INPUT, this._inputCb, 0)
            OnMessage(KeyboardRawInput.WM_INPUT_DEVICE_CHANGE, this._deviceCb, 0)
            this._RegisterDevice(KeyboardRawInput.RIDEV_REMOVE, 0)
            if this._mouseRegistered
                this._RegisterDevice(KeyboardRawInput.RIDEV_REMOVE, 0, 2)
            this._mouseRegistered := false
            this._listening := false
        }
        if (this._gui) {
            try this._gui.Destroy()
            this._gui := ""
            this._hwnd := 0
        }
    }

    ListenMouse() {
        if !this._mouseRegistered
            this._mouseRegistered := this._listening && this._RegisterDevice(KeyboardRawInput.RIDEV_INPUTSINK, this._hwnd, 2)
        return this._mouseRegistered
    }

    _RegisterDevice(flags, hwnd, usage := 6) {
        rid := Buffer(8 + A_PtrSize, 0)
        NumPut("UShort", 0x01, "UShort", usage, "UInt", flags, "Ptr", hwnd, rid)
        return DllCall("RegisterRawInputDevices", "Ptr", rid, "UInt", 1, "UInt", rid.Size, "Int")
    }

    _OnInput(wParam, lParam, msg, hwnd) {
        if (hwnd != this._hwnd)
            return

        static headerSize := 8 + 2 * A_PtrSize
        static raw := Buffer(64, 0)

        size := raw.Size
        bytes := DllCall("GetRawInputData", "Ptr", lParam, "UInt", KeyboardRawInput.RID_INPUT,
            "Ptr", raw, "UInt*", &size, "UInt", headerSize, "UInt")
        if (bytes == 0xFFFFFFFF && size > raw.Size) {
            raw := Buffer(size, 0)
            bytes := DllCall("GetRawInputData", "Ptr", lParam, "UInt", KeyboardRawInput.RID_INPUT,
                "Ptr", raw, "UInt*", &size, "UInt", headerSize, "UInt")
        }
        if (bytes == 0xFFFFFFFF || bytes < headerSize + 16)
            return

        kind := NumGet(raw, 0, "UInt")
        hDevice := NumGet(raw, 8, "Ptr")
        if (kind == 0 && bytes >= headerSize + 24) {
            buttons := NumGet(raw, headerSize + 4, "UShort")
            if (buttons && this.OnMouseEvent) {
                try this.OnMouseEvent.Call(hDevice, buttons, NumGet(raw, headerSize + 6, "Short"), NumGet(raw, headerSize + 20, "UInt"))
                catch as err
                    this._Log(RMT_LV_ERROR, "OnMouseEvent error: " err.Message)
            }
        } else if (kind != KeyboardRawInput.RIM_TYPEKEYBOARD)
            return
        if this.OnRecord {
            try this.OnRecord.Call(raw, headerSize, kind)
            catch as err
                this._Log(RMT_LV_ERROR, "OnRecord error: " err.Message)
        }
        if (kind == 0)
            return

        makeCode := NumGet(raw, headerSize + 0, "UShort")
        flags := NumGet(raw, headerSize + 2, "UShort")
        vKey := NumGet(raw, headerSize + 6, "UShort")
        isDown := !(flags & 1)

        if (this._onKeyEventCb) {
            try {
                (this._onKeyEventCb)({
                    hDevice: hDevice,
                    vKey: vKey,
                    extraInfo: NumGet(raw, headerSize + 12, "UInt"),
                    makeCode: makeCode,
                    flags: flags,
                    isDown: isDown
                })
            } catch as err {
                this._Log(RMT_LV_ERROR, "OnKeyEvent error: " err.Message)
            }
        }
    }

    _OnDeviceChange(wParam, lParam, msg, hwnd) {
        if (hwnd != this._hwnd)
            return
        if (this._onDeviceChangeCb) {
            try {
                (this._onDeviceChangeCb)(wParam, lParam)
            } catch as err {
                this._Log(RMT_LV_ERROR, "OnDeviceChange error: " err.Message)
            }
        }
    }

    GetDeviceInfo(hDevice) {
        deviceName := ""
        charCount := 0
        DllCall("GetRawInputDeviceInfoW", "Ptr", hDevice, "UInt", KeyboardRawInput.RIDI_DEVICENAME,
            "Ptr", 0, "UInt*", &charCount)
        if (charCount > 0) {
            nameBuf := Buffer(charCount * 2, 0)
            if (DllCall("GetRawInputDeviceInfoW", "Ptr", hDevice, "UInt", KeyboardRawInput.RIDI_DEVICENAME,
                "Ptr", nameBuf, "UInt*", &charCount, "Int") > 0) {
                deviceName := StrGet(nameBuf, "UTF-16")
            }
        }

        keyboardType := 0
        keyboardSubType := 0
        infoSize := 32
        infoBuf := Buffer(infoSize, 0)
        NumPut("UInt", infoSize, infoBuf, 0)
        if (DllCall("GetRawInputDeviceInfoW", "Ptr", hDevice, "UInt", KeyboardRawInput.RIDI_DEVICEINFO,
            "Ptr", infoBuf, "UInt*", &infoSize, "Int") > 0) {
            if (NumGet(infoBuf, 4, "UInt") == KeyboardRawInput.RIM_TYPEKEYBOARD) {
                keyboardType := NumGet(infoBuf, 8, "UInt")
                keyboardSubType := NumGet(infoBuf, 12, "UInt")
            }
        }

        vid := ""
        pid := ""
        if (RegExMatch(deviceName, "i)VID_([0-9A-F]{4})", &mVid))
            vid := StrUpper(mVid[1])
        if (RegExMatch(deviceName, "i)PID_([0-9A-F]{4})", &mPid))
            pid := StrUpper(mPid[1])

        transportType := KeyboardRawInput._InferTransportType(deviceName)

        return {
            hDevice: hDevice,
            deviceName: deviceName,
            vid: vid,
            pid: pid,
            transportType: transportType,
            keyboardType: keyboardType,
            keyboardSubType: keyboardSubType
        }
    }

    static _InferTransportType(deviceName) {
        upper := StrUpper(deviceName)
        if (InStr(upper, "BTHLE"))
            return "BLE"
        if (InStr(upper, "BTHENUM") || InStr(upper, "BTH"))
            return "BT"
        if (InStr(upper, "USB"))
            return "USB"
        return "HID"
    }

    _Log(level, msg) {
        try {
            RMTLog(level, "system", "KeyboardRawInput", msg)
        }
    }
}
