; =====================================================================
; KeyboardSlotManager - 复合指纹识别与槽位映射管理
;
; 通过 KeyboardCore.dll (C++23) 执行多层设备指纹匹配：
;   1. 精确 Device Interface Path (deviceName) 匹配
;   2. VID + PID + Transport 匹配（无同型冲突时）
;   3. 解耦的 hDevice 句柄缓存（设备热插拔 / 休眠唤醒时失效）
; =====================================================================

class KeyboardSlotManager {
    static CFG_SECTION := "KeyboardSlots"
    static _instance := ""
    static _listeners := []

    static Init(onSlotKeyEvent := "") {
        if (!IsObject(KeyboardSlotManager._instance)) {
            KeyboardSlotManager._instance := KeyboardSlotManager()
            KeyboardSlotManager._instance.Start(ObjBindMethod(KeyboardSlotManager, "_DefaultOnSlotKeyEvent"))
        }
        if (onSlotKeyEvent)
            KeyboardSlotManager.RegisterListener(onSlotKeyEvent)
        return KeyboardSlotManager._instance
    }

    static Instance() {
        return IsObject(KeyboardSlotManager._instance) ? KeyboardSlotManager._instance : KeyboardSlotManager.Init()
    }

    static RegisterListener(cb) {
        if (cb)
            KeyboardSlotManager._listeners.Push(cb)
    }

    static _DefaultOnSlotKeyEvent(slot, evt, info) {
        if (!evt.isDown || slot < 1)
            return

        mgr := KeyboardSlotManager.Instance()
        fp := mgr.GetSlot(slot)
        alias := (IsObject(fp) && fp.alias != "") ? fp.alias : info.transportType

        try RMTLog(RMT_LV_INFO, "macro", "KeyboardSlot",
            "slot=" slot " alias=" alias " vKey=" evt.vKey " makeCode=" evt.makeCode " transport=" info.transportType " device=" info.deviceName)

        payload := {
            slot: slot,
            alias: alias,
            vKey: evt.vKey,
            makeCode: evt.makeCode,
            transport: info.transportType,
            deviceName: info.deviceName
        }
        for cb in KeyboardSlotManager._listeners {
            try cb(payload)
        }
    }

    _dll := 0
    _ctx := 0
    _rawInput := ""
    _slots := Map()
    _bindingSlot := 0
    _onBindComplete := ""
    _onSlotKeyEvent := ""
    LastTriggeredSlot := 0

    __New(dllPath := "") {
        if (dllPath == "") {
            arch := (A_PtrSize == 4) ? "x86" : "x64"
            dllPath := RmtPaths.App("Plugins\KeyboardCore\" arch "\KeyboardCore.dll")
        }

        this.LoadConfig()

        if (!FileExist(dllPath)) {
            this._Log(RMT_LV_ERROR, "KeyboardCore.dll not found: " dllPath)
            return
        }

        this._dll := DllCall("LoadLibraryW", "Str", dllPath, "Ptr")
        if (!this._dll) {
            this._Log(RMT_LV_ERROR, "LoadLibraryW failed for KeyboardCore.dll, A_LastError=" A_LastError)
            return
        }

        ; KeyboardCore 的 C 接口使用 cdecl，x86 需由调用方清理参数栈。
        this._ctx := DllCall("KeyboardCore\KbdCore_Create", "Cdecl Ptr")
        if (!this._ctx) {
            this._Log(RMT_LV_ERROR, "KbdCore_Create failed")
            return
        }

        this._SyncAllSlotsToCore()
    }

    __Delete() {
        this.Stop()
        if (this._ctx) {
            try DllCall("KeyboardCore\KbdCore_Destroy", "Ptr", this._ctx, "Cdecl")
            this._ctx := 0
        }
        if (this._dll) {
            try DllCall("FreeLibrary", "Ptr", this._dll)
            this._dll := 0
        }
    }

    IsReady() {
        return this._ctx != 0
    }

    Start(onSlotKeyEvent := "") {
        this._onSlotKeyEvent := onSlotKeyEvent
        if (this._ctx)
            DllCall("KeyboardCore\KbdCore_StartCapture", "Ptr", this._ctx, "Cdecl Int")
        if (!this._rawInput) {
            this._rawInput := KeyboardRawInput(
                ObjBindMethod(this, "_OnRawKeyEvent"),
                ObjBindMethod(this, "_OnRawDeviceChange")
            )
            this._rawInput.OnMouseEvent := ObjBindMethod(this, "_OnRawMouseEvent")
        }
        return this._rawInput.Start()
    }

    ListenMouse() {
        return this._rawInput && this._rawInput.ListenMouse()
    }

    AttachRecorder(callback) {
        if !this.ListenMouse()
            return false
        this._rawInput.OnRecord := callback
        return true
    }

    Stop() {
        if (this._ctx)
            try DllCall("KeyboardCore\KbdCore_StopCapture", "Ptr", this._ctx, "Cdecl")
        if (this._rawInput) {
            this._rawInput.Stop()
            this._rawInput := ""
        }
    }

    StartBindSlot(slot, onBindComplete := "") {
        if (slot < 1)
            return false
        this._bindingSlot := slot
        this._onBindComplete := onBindComplete
        return true
    }

    CancelBindSlot() {
        this._bindingSlot := 0
        this._onBindComplete := ""
    }

    BindSlot(slot, info) {
        if (slot < 1)
            return false

        defaultAlias := (info.vid != "" || info.pid != "") ? (info.transportType " " info.vid ":" info.pid) : info.transportType
        alias := defaultAlias
        if (info.HasOwnProp("alias")) {
            alias := info.alias
        } else if (this._slots.Has(slot)) {
            oldFp := this._slots[slot]
            oldDefault := (oldFp.vid != "" || oldFp.pid != "") ? (oldFp.transport " " oldFp.vid ":" oldFp.pid) : oldFp.transport
            if (oldFp.alias != "" && oldFp.alias != oldDefault)
                alias := oldFp.alias
        }
        fp := {
            active: true,
            deviceName: info.deviceName,
            vid: info.vid,
            pid: info.pid,
            transport: info.transportType,
            alias: alias
        }
        this._slots[slot] := fp
        this._SaveSlotConfig(slot, fp)

        if (this._ctx) {
            DllCall("KeyboardCore\KbdCore_SetSlot",
                "Ptr", this._ctx, "Int", slot,
                "WStr", fp.deviceName, "WStr", fp.vid, "WStr", fp.pid,
                "WStr", fp.transport, "WStr", fp.alias, "Cdecl Int")
        }
        return true
    }

    ClearSlot(slot) {
        if (slot < 1)
            return false

        fp := { active: false, deviceName: "", vid: "", pid: "", transport: "", alias: "" }
        this._slots[slot] := fp
        this._SaveSlotConfig(slot, fp)

        if (this._ctx)
            DllCall("KeyboardCore\KbdCore_ClearSlot", "Ptr", this._ctx, "Int", slot, "Cdecl Int")
        return true
    }

    SetSlotAlias(slot, alias) {
        if (!this._slots.Has(slot))
            return false
        fp := this._slots[slot]
        if (fp.alias == alias)
            return true
        fp.alias := alias
        this._SaveSlotConfig(slot, fp)
        if (this._ctx && fp.active) {
            DllCall("KeyboardCore\KbdCore_SetSlot",
                "Ptr", this._ctx, "Int", slot,
                "WStr", fp.deviceName, "WStr", fp.vid, "WStr", fp.pid,
                "WStr", fp.transport, "WStr", fp.alias, "Cdecl Int")
        }
        return true
    }

    GetSlot(slot) {
        return this._slots.Has(slot) ? this._slots[slot] : ""
    }

    GetSlots() {
        slots := []
        for slot, _ in this._slots {
            slots.Push(slot)
        }
        return slots
    }

    GetBoundSlots() {
        bound := []
        for slot, fp in this._slots {
            if (fp.active) {
                bound.Push({
                    slot: slot,
                    alias: fp.alias,
                    transport: fp.transport,
                    vid: fp.vid,
                    pid: fp.pid
                })
            }
        }
        return bound
    }

    IsSlotActive(slot) {
        return this._slots.Has(slot) && this._slots[slot].active
    }

    MatchesTriggerSlot(requiredSlot) {
        if (requiredSlot <= 0)
            return true
        if (!this._ctx)
            return false
        return DllCall("KeyboardCore\KbdCore_GetLastTriggeredSlot", "Ptr", this._ctx, "Cdecl Int") == requiredSlot
    }

    AddSlot() {
        newSlot := 1
        while (this._slots.Has(newSlot))
            newSlot += 1
        fp := { active: false, deviceName: "", vid: "", pid: "", transport: "", alias: "" }
        this._slots[newSlot] := fp
        this._SaveSlotCount()
        this._SaveSlotConfig(newSlot, fp)
        return newSlot
    }

    SwapSlots(slotA, slotB) {
        if (slotA == slotB || !this._slots.Has(slotA) || !this._slots.Has(slotB))
            return false
        if (this._bindingSlot == slotA)
            this._bindingSlot := slotB
        else if (this._bindingSlot == slotB)
            this._bindingSlot := slotA

        tmp := this._slots[slotA]
        this._slots[slotA] := this._slots[slotB]
        this._slots[slotB] := tmp

        this._SaveSlotConfig(slotA, this._slots[slotA])
        this._SaveSlotConfig(slotB, this._slots[slotB])

        if (this._ctx) {
            for s in [slotA, slotB] {
                fp := this._slots[s]
                if (fp.active) {
                    DllCall("KeyboardCore\KbdCore_SetSlot",
                        "Ptr", this._ctx, "Int", s,
                        "WStr", fp.deviceName, "WStr", fp.vid, "WStr", fp.pid,
                        "WStr", fp.transport, "WStr", fp.alias, "Cdecl Int")
                } else {
                    DllCall("KeyboardCore\KbdCore_ClearSlot", "Ptr", this._ctx, "Int", s, "Cdecl Int")
                }
            }
            DllCall("KeyboardCore\KbdCore_ClearHandles", "Ptr", this._ctx, "Cdecl")
        }
        return true
    }

    RemoveSlot(slot) {
        if (!this._slots.Has(slot))
            return false
        if (this._bindingSlot == slot)
            this.CancelBindSlot()
        if (this._ctx)
            DllCall("KeyboardCore\KbdCore_ClearSlot", "Ptr", this._ctx, "Int", slot, "Cdecl Int")
        this._slots.Delete(slot)
        this._SaveSlotCount()
        this._DeleteSlotConfig(slot)
        return true
    }

    ClearHandles() {
        if (this._ctx)
            DllCall("KeyboardCore\KbdCore_ClearHandles", "Ptr", this._ctx, "Cdecl")
    }

    LoadConfig() {
        this._slots := Map()
        count := Integer(CfgRead(SettingFile, KeyboardSlotManager.CFG_SECTION, "Count", 0))
        if (count < 0)
            count := 0
        Loop count {
            slot := A_Index
            devName := CfgRead(SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_DeviceName", "")
            alias := CfgRead(SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_Alias", "")
            vid := ""
            pid := ""
            if (RegExMatch(devName, "i)VID_([0-9A-F]{4})", &mVid))
                vid := StrUpper(mVid[1])
            if (RegExMatch(devName, "i)PID_([0-9A-F]{4})", &mPid))
                pid := StrUpper(mPid[1])
            transport := devName != "" ? KeyboardRawInput._InferTransportType(devName) : ""
            active := (devName != "")
            this._slots[slot] := {
                active: active,
                deviceName: devName,
                vid: vid,
                pid: pid,
                transport: transport,
                alias: alias
            }
        }
    }

    _SaveSlotCount() {
        maxSlot := 0
        for slot, _ in this._slots {
            if (slot > maxSlot)
                maxSlot := slot
        }
        CfgWrite(maxSlot, SettingFile, KeyboardSlotManager.CFG_SECTION, "Count")
    }

    _SaveSlotConfig(slot, fp) {
        CfgWrite(fp.alias, SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_Alias")
        CfgWrite(fp.deviceName, SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_DeviceName")
    }

    _DeleteSlotConfig(slot) {
        try IniDelete(SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_Alias")
        try IniDelete(SettingFile, KeyboardSlotManager.CFG_SECTION, "Slot" slot "_DeviceName")
    }

    _SyncAllSlotsToCore() {
        if (!this._ctx)
            return
        for slot, fp in this._slots {
            if (fp.active) {
                DllCall("KeyboardCore\KbdCore_SetSlot",
                    "Ptr", this._ctx, "Int", slot,
                    "WStr", fp.deviceName, "WStr", fp.vid, "WStr", fp.pid,
                    "WStr", fp.transport, "WStr", fp.alias, "Cdecl Int")
            } else {
                DllCall("KeyboardCore\KbdCore_ClearSlot", "Ptr", this._ctx, "Int", slot, "Cdecl Int")
            }
        }
    }

    _OnRawKeyEvent(evt) {
        ; 槽位触发独立于 AHK 热键，绑定设备时也应跳过自身输出。
        if (evt.extraInfo == AutoHotInterception.SendTag || ViiperInputSource.Active("dev" evt.hDevice))
            return
        this._CheckViiperStop(evt)
        if (this._bindingSlot > 0 && evt.isDown) {
            slot := this._bindingSlot
            cb := this._onBindComplete
            this.CancelBindSlot()
            info := this._rawInput.GetDeviceInfo(evt.hDevice)
            this.BindSlot(slot, info)
            if (cb) {
                try cb(slot, info)
            }
            return
        }

        if (!this._ctx)
            return

        info := this._rawInput.GetDeviceInfo(evt.hDevice)
        slot := DllCall("KeyboardCore\KbdCore_ResolveDevice",
            "Ptr", this._ctx, "UInt64", evt.hDevice,
            "WStr", info.deviceName, "WStr", info.vid, "WStr", info.pid,
            "WStr", info.transportType, "Cdecl Int")

        if (evt.isDown)
            this.LastTriggeredSlot := (slot >= 1) ? slot : 0

        global MySoftData
        if (slot >= 1 && IsSet(MySoftData) && IsObject(MySoftData) && MySoftData.HasOwnProp("KbTriggerKeyMap") && IsObject(MySoftData.KbTriggerKeyMap)) {
            keyName := StrLower(GetKeyName(Format("vk{:02X}", evt.vKey)))
            kbKey := slot ":" keyName
            if (MySoftData.KbTriggerKeyMap.Has(kbKey)) {
                Data := MySoftData.KbTriggerKeyMap[kbKey]
                if (evt.isDown)
                    Data.OnTriggerKeyDown()
                else
                    Data.OnTriggerKeyUp()
            }
        }

        if (this._onSlotKeyEvent) {
            try (this._onSlotKeyEvent)(slot, evt, info)
        }
    }

    _OnRawMouseEvent(device, flags, delta, extra) {
        ; 部分鼠标驱动转发侧键时 hDevice 为 0。来源未知的报告只允许补偿停止，
        ; 仍按发送标记和本次挂载的鼠标句柄排除自身输入。
        if (!ViiperInput.MouseMarker || extra == AutoHotInterception.SendTag
            || ViiperInputSource.Active("dev" device))
            return
        static names := ["lbutton","rbutton","mbutton","xbutton1","xbutton2"]
        for i, name in names {
            if (flags & (1 << (2 * (i - 1))))
                this._StopFilteredToggle(name)
        }
        if (delta && flags & 0x400)
            this._StopFilteredToggle(delta > 0 ? "wheelup" : "wheeldown")
        if (delta && flags & 0x800)
            this._StopFilteredToggle(delta > 0 ? "wheelright" : "wheelleft")
    }

    _CheckViiperStop(evt) {
        if (evt.hDevice && evt.isDown && ViiperInput.DeviceMarker)
            this._StopFilteredToggle(StrLower(GetKeyName(Format("vk{:02X}sc{:03X}", evt.vKey, evt.makeCode | ((evt.flags & 2) << 7)))))
    }

    ; HotIf 放行自发输入时，其他设备的同键仍能停止开关宏，绝不补发启动操作。
    _StopFilteredToggle(key) {
        global MySoftData
        if (this._bindingSlot || A_IsSuspended || !IsSet(MySoftData) || !MySoftData.HasProp("TriggerKeyMap"))
            return
        if (!MySoftData.TriggerKeyMap.Has(key) || MacroHotkeyFilter.AllowsKey(key))
            return
        for mod in ["Ctrl", "Alt", "Shift", "LWin", "RWin"] {
            if (GetKeyState(mod, "P") && GetKeyVK(key) != GetKeyVK(mod))
                return
        }
        data := MySoftData.TriggerKeyMap[key]
        data.RefreshTriggerLists(true)
        for target in data.TogArr {
            if (target.targetKind == "条目宏" && !target.forbidTrigger) {
                t := target.GetTable()
                item := target.GetItem()
                if (t && item)
                    target.StopRunningToggle(t, item)
            }
        }
    }

    _OnRawDeviceChange(wParam, lParam) {
        if (!this._ctx)
            return
        DllCall("KeyboardCore\KbdCore_InvalidateHandle", "Ptr", this._ctx, "UInt64", lParam, "Cdecl")
    }

    _Log(level, msg) {
        try {
            RMTLog(level, "system", "KeyboardSlotManager", msg)
        }
    }
}
