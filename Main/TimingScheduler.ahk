#Requires AutoHotkey v2.0

class TimingScheduler {

    static _dllLoaded := false
    static _WM_SCHEDULER := 0x8101

    static _EnsureDll() {
        if (TimingScheduler._dllLoaded)
            return
        arch := (A_PtrSize == 8) ? "x64" : "x86"
        dllPath := RmtPaths.Script("Plugins\TimingScheduler\" arch "\TimingScheduler.dll")
        module := DllCall("LoadLibraryW", "Str", dllPath, "Ptr")
        if (!module)
            throw OSError("Failed to load TimingScheduler.dll: " dllPath)
        for name in ["Create", "Destroy", "SetNotifyWindow", "Start", "Stop", "Suspend", "Resume", "Clear",
            "PushEvent", "RemoveEvent", "PollDueEvents", "UnixNowSec", "Size"] {
            if !DllCall("GetProcAddress", "Ptr", module, "AStr", "TS_" name, "Ptr") {
                DllCall("FreeLibrary", "Ptr", module)
                throw Error(dllPath " TS_" name)
            }
        }
        TimingScheduler._dllLoaded := true
    }

    __New(tableID) {
        this.tableID := tableID
        this._durationDeadlines := Map()
        this.running := false

        this._ts := 0
        try {
            TimingScheduler._EnsureDll()
            this._ts := DllCall("TimingScheduler\TS_Create", "CDecl Ptr")
            if (!this._ts)
                throw Error("TS_Create")
            DllCall("TimingScheduler\TS_SetNotifyWindow", "Ptr", this._ts, "Ptr", A_ScriptHwnd, "UInt", TimingScheduler._WM_SCHEDULER, "CDecl Int")
            this._msgHandler := ObjBindMethod(this, "_OnSchedulerMessage")
            OnMessage(TimingScheduler._WM_SCHEDULER, this._msgHandler)
        } catch as e {
            if (this._ts)
                try DllCall("TimingScheduler\TS_Destroy", "Ptr", this._ts, "CDecl Int")
            this._ts := 0
            RMTLogPlugin("TimingScheduler", e.Message)
            return
        }

        ; 定時表配置變更 → 重建調度堆
        global MyHotReloadBus
        if (IsSet(MyHotReloadBus) && IsObject(MyHotReloadBus))
            MyHotReloadBus.Subscribe(ObjBindMethod(this, "OnConfigChanged"), (t) => this._IsTimingTable(t))
    }

    __Delete() {
        if (this.HasOwnProp("_msgHandler") && this._msgHandler) {
            OnMessage(TimingScheduler._WM_SCHEDULER, this._msgHandler, 0)
            this._msgHandler := ""
        }
        if (this.HasOwnProp("_ts") && this._ts) {
            DllCall("TimingScheduler\TS_Destroy", "Ptr", this._ts, "CDecl Int")
            this._ts := 0
        }
    }

    _DurationKey(id) {
        if (IsInteger(id))
            return Integer(id)
        h := -3750763034362895579
        for ch in StrSplit(String(id)) {
            h ^= Ord(ch)
            h *= 1099511628211
        }
        return h
    }

    _OnSchedulerMessage(wParam, lParam, msg, hwnd) {
        this.OnTimer()
    }

    _IsTimingTable(t) {
        global MySoftData
        if (!IsObject(MySoftData) || !MySoftData.HasProp("TableInfo"))
            return false
        if (t < 1 || t > MySoftData.TableInfo.Length)
            return false
        return MySoftData.TableInfo[t].Symbol == "Normal"
    }

    OnConfigChanged(tableIndex, itemIndex) {
        this.Rebuild()
    }

    _ResolveTableID() {
        if (this.tableID == "") {
            t := GetTableBySymbol("Normal")
            this.tableID := t ? t.ID : ""
        }
        return this.tableID
    }

    _GetTable() {
        if (this._ResolveTableID() == "")
            return ""
        return GetTableByID(this.tableID)
    }

    Start() {
        if (!this._ts)
            return
        if (this.running)
            return
        tableItem := this._GetTable()
        if (!tableItem)
            return
        HandleOnSoftStart(tableItem, this)
        this.running := true
        DllCall("TimingScheduler\TS_Start", "Ptr", this._ts, "CDecl Int")
        this.Rebuild()
    }

    Stop() {
        if (!this._ts)
            return
        this.running := false
        DllCall("TimingScheduler\TS_Stop", "Ptr", this._ts, "CDecl Int")
        this._durationDeadlines.Clear()
    }

    Suspend() {
        if (!this.running)
            return
        this.running := false
        DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts, "CDecl Int")
    }

    Resume() {
        if (!this._ts)
            return
        if (this.running)
            return
        this.running := true
        DllCall("TimingScheduler\TS_Resume", "Ptr", this._ts, "CDecl Int")
    }

    _NowMs() {
        if (MainSoftData.TimingTimezone != "local" && IsInteger(MainSoftData.TimingTimezone)) {
            offsetHours := Integer(MainSoftData.TimingTimezone)
            if (offsetHours >= -12 && offsetHours <= 14)
                return (DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64") + offsetHours * 3600) * 1000
        }
        return UnixNow()
    }

    ; DLL 使用整秒，先将目标向上取整再计算秒差，避免提前唤醒后重复排入同一次触发。
    _DueSecond(nowUtcSec, now, target) {
        return nowUtcSec + (target + 999) // 1000 - now // 1000
    }

    Rebuild() {
        if (!this._ts)
            return
        DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts, "CDecl Int")
        DllCall("TimingScheduler\TS_Clear", "Ptr", this._ts, "CDecl Int")

        tableItem := this._GetTable()
        if (!tableItem)
            return

        now := this._NowMs()
        nowUtcSec := DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64")
        for index, item in tableItem.Items {
            if (!TimingCheckItemIfValid(tableItem, index))
                continue
            Data := GetMacroCMDData(item.TimingSerial)
            nextTime := CalculateNextStamp(Data, now)
            if (nextTime)
                DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", this._DueSecond(nowUtcSec, now, nextTime), "Int", 1, "Int64", index, "Int64", 0, "Int64", 0, "CDecl Int")
        }

        ; Rebuild 不丟失仍有效的固定時長截止時間。
        for key, task in this._durationDeadlines
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", task.deadline, "Int", 2, "Int64", 0, "Int64", key, "Int64", 0, "CDecl Int")

        this.ScheduleEndCheck()
        this.ScheduleNext()
    }

    ScheduleNext() {
        if (!this._ts)
            return
        if (!this.running || DllCall("TimingScheduler\TS_Size", "Ptr", this._ts, "CDecl Int") == 0) {
            DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts, "CDecl Int")
            return
        }
        DllCall("TimingScheduler\TS_Resume", "Ptr", this._ts, "CDecl Int")
    }

    ; 將下一個 EndStamp 也作為一般事件放入同一個 MinHeap。
    ScheduleEndCheck() {
        if (!this._ts)
            return
        if (!this.running)
            return
        tableItem := this._GetTable()
        if (!tableItem)
            return

        now := this._NowMs()
        nextEnd := 0
        for index, item in tableItem.Items {
            if (!TimingCheckItemIfValid(tableItem, index) || item.ColorState == 3)
                continue
            Data := GetMacroCMDData(item.TimingSerial)
            if (!Data.HasOwnProp("EndStamp") || !Data.EndStamp || Data.EndStamp <= now)
                continue
            if (!nextEnd || Data.EndStamp < nextEnd)
                nextEnd := Data.EndStamp
        }

        if (nextEnd) {
            nowUtcSec := DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64")
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", this._DueSecond(nowUtcSec, now, nextEnd), "Int", 3, "Int64", 0, "Int64", 0, "Int64", 0, "CDecl Int")
        } else {
            DllCall("TimingScheduler\TS_RemoveEvent", "Ptr", this._ts, "Int", 3, "Int64", 0, "CDecl Int")
        }
    }

    OnTimer() {
        if (!this.running)
            return

        nowSec := DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64")
        now := this._NowMs()
        buf := Buffer(40 * 32, 0)
        while ((count := DllCall("TimingScheduler\TS_PollDueEvents", "Ptr", this._ts, "Int64", nowSec, "Ptr", buf.Ptr, "Int", 32, "CDecl Int")) > 0) {
            Loop count {
                off := (A_Index - 1) * 40
                evTime := NumGet(buf, off, "Int64")
                evIndex := NumGet(buf, off + 8, "Int64")
                evItemId := NumGet(buf, off + 16, "Int64")
                evGen := NumGet(buf, off + 24, "Int64")
                evKind := NumGet(buf, off + 32, "Int")

                switch evKind {
                    case 1:
                        this._ProcessTrigger({ time: evTime, index: evIndex }, now)
                    case 3:
                        this._ProcessEndCheck(now)
                    case 2:
                        this._ProcessDuration({ time: evTime, key: evItemId }, now)
                }
            }
        }
        this.ScheduleNext()
    }

    _ProcessTrigger(event, now) {
        tableItem := this._GetTable()
        if (!tableItem)
            return
        index := event.index
        itemObj := tableItem.Items[index]
        if (!itemObj || !TimingCheckItemIfValid(tableItem, index))
            return

        Data := GetMacroCMDData(itemObj.TimingSerial)
        if (Data.HasOwnProp("EndStamp") && Data.EndStamp && now >= Data.EndStamp)
            return

        shouldTrigger := true
        if ((frontInfo := GetItemModuleWindowBinding(tableItem, index)) != "") {
            if (!MyMouseInfo.CheckIfMatch(frontInfo, true))
                shouldTrigger := false
        }

        if (shouldTrigger) {
            ; 正在运行时触发入口会拒绝重复提交，不能因此延长原任务的截止时间。
            if (TriggerMacroHandler(tableItem, index, "定时"))
                this._ArmTaskDuration(tableItem, index, Data)
        }

        nextTime := CalculateNextStamp(Data, now)
        if (nextTime) {
            nowUtcSec := DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64")
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", this._DueSecond(nowUtcSec, now, nextTime), "Int", 1, "Int64", index, "Int64", 0, "Int64", 0, "CDecl Int")
        }
    }

    _ProcessEndCheck(now) {
        tableItem := this._GetTable()
        if (!tableItem)
            return
        for index, item in tableItem.Items {
            if (!TimingCheckItemIfValid(tableItem, index) || item.ColorState == 3)
                continue
            Data := GetMacroCMDData(item.TimingSerial)
            if (!Data.HasOwnProp("EndStamp") || !Data.EndStamp || now < Data.EndStamp)
                continue
            if (item.IsWorkIndex != 0)
                MyStopMacro(tableItem, index)
        }
        ; 只在真正需要時重新搜尋下一個 EndStamp。
        this.ScheduleEndCheck()
    }

    _ArmTaskDuration(tableItem, index, Data) {
        if (!this._ts)
            return
        item := tableItem.Items[index]
        if (!item)
            return
        id := String(item.ID)
        ; DLL 只回传整数键，停止宏时仍需用原始条目 ID 定位。
        key := this._DurationKey(id)
        mode := Data.HasOwnProp("DurationMode") ? CmdEnumTimingDuration(Data.DurationMode) : "无限制"
        if (mode != "固定时长") {
            if (this._durationDeadlines.Has(key))
                this._durationDeadlines.Delete(key)
            DllCall("TimingScheduler\TS_RemoveEvent", "Ptr", this._ts, "Int", 2, "Int64", key, "CDecl Int")
            return
        }

        secs := GetTimingDurationSeconds(Data)
        if (secs < 1)
            return
        deadline := DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64") + secs
        this._durationDeadlines[key] := {id: id, deadline: deadline}
        DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", deadline, "Int", 2, "Int64", 0, "Int64", key, "Int64", 0, "CDecl Int")
    }

    _ProcessDuration(event, now) {
        key := event.key
        if (!this._durationDeadlines.Has(key) || this._durationDeadlines[key].deadline != event.time)
            return
        if (event.time > DllCall("TimingScheduler\TS_UnixNowSec", "CDecl Int64"))
            return

        task := this._durationDeadlines.Delete(key)
        tableItem := this._GetTable()
        if (tableItem)
            this._StopTimedTask(tableItem, task.id)
    }

    _StopTimedTask(tableItem, itemID) {
        index := GetItemIndexInTable(tableItem, itemID)
        if (index < 1)
            return
        item := tableItem.Items[index]
        if (!item)
            return
        running := (item.ColorState == 1 || item.ColorState == 2)
        if (IsObject(MyWorkPool) && MyWorkPool.HasItemWork(tableItem.ID, item.ID))
            running := true
        if (running)
            MyStopMacro(tableItem, index)
    }
}

; 通用最小堆：排序完全由外部比較器決定，不綁定任何資料欄位。
CalculateNextStamp(Data, baseStamp) {
    if (!Data.HasOwnProp("StartStamp") || !IsNumber(Data.StartStamp))
        return 0
    start := Data.StartStamp

    switch CmdEnumTimingType(Data.Type) {
        case "单次":
            return baseStamp < start ? CheckEnd(Data, start) : 0
        case "周期触发":
            return NextRepeatTime(Data, start, baseStamp)
    }

    return 0
}

NextRepeatTime(Data, start, baseStamp) {
    static seconds := Map("秒", 1, "分钟", 60, "小时", 3600, "天", 86400, "周", 604800)
    if (!Data.HasOwnProp("CustomInterval") || !IsNumber(Data.CustomInterval)
        || Data.CustomInterval <= 0 || Mod(Data.CustomInterval, 1) != 0 || !Data.HasOwnProp("CustomUnit"))
        return 0
    unit := CmdEnumNum(Data.CustomUnit, CmdEnumTimingUnitNames())
    if (unit != "月" && !seconds.Has(unit))
        return 0
    if (baseStamp < start)
        return CheckEnd(Data, start)

    if (unit == "月") {
        next := NextMonthTime(start, baseStamp, Data.CustomInterval)
    } else {
        interval := Data.CustomInterval * seconds[unit] * 1000
        next := start + ((baseStamp - start) // interval + 1) * interval
    }

    return CheckEnd(Data, next)
}

NextMonthTime(start, baseStamp, interval) {
    startStr := StampToTimeStr(start)
    baseStr := StampToTimeStr(baseStamp)
    monthsDiff := (Integer(SubStr(baseStr, 1, 4)) - Integer(SubStr(startStr, 1, 4))) * 12
        + Integer(SubStr(baseStr, 5, 2)) - Integer(SubStr(startStr, 5, 2))
    offset := (monthsDiff // interval) * interval
    next := TimeStrToStamp(TimingAddMonths(startStr, offset)) + Mod(start, 1000)
    return next > baseStamp ? next : TimeStrToStamp(TimingAddMonths(startStr, offset + interval)) + Mod(start, 1000)
}

TimingAddMonths(stamp, offset) {
    monthIndex := Integer(SubStr(stamp, 1, 4)) * 12 + Integer(SubStr(stamp, 5, 2)) - 1 + offset
    monthStart := Format("{:04}{:02}01000000", monthIndex // 12, Mod(monthIndex, 12) + 1)
    ; 从月首向后 31 天必到次月，取次月首的前一天作为本月月末。
    nextMonth := SubStr(DateAdd(monthStart, 31, "Days"), 1, 6) "01000000"
    lastDay := Integer(SubStr(DateAdd(nextMonth, -1, "Days"), 7, 2))
    day := Min(Integer(SubStr(stamp, 7, 2)), lastDay)
    return SubStr(monthStart, 1, 6) Format("{:02}", day) SubStr(stamp, 9)
}

CheckEnd(Data, nextTime) {
    return (Data.HasOwnProp("EndStamp") && Data.EndStamp && nextTime >= Data.EndStamp) ? 0 : nextTime
}

GetTimingDurationSeconds(Data) {
    n := Data.HasOwnProp("Duration") ? Data.Duration : 0
    if (!IsNumber(n) || n <= 0)
        return 0
    n := Integer(n)
    unit := CmdEnumTimingUnit(Data.HasOwnProp("DurationUnit") ? Data.DurationUnit : "分钟")
    if (unit == "月") {
        try {
            now := UnixNow() // 1000 * 1000
            endStr := TimingAddMonths(StampToTimeStr(now), n)
            secs := (TimeStrToStamp(endStr) - now) // 1000
            return secs > 0 ? secs : 0
        } catch as e {
            try RMTLogDiag("定时", "解析结束时间失败: " e.Message)
            return 0
        }
    }
    secs := Map("秒", 1, "分钟", 60, "小时", 3600, "天", 86400, "周", 604800)
    span := secs.Has(unit) ? secs[unit] : 60
    return n * span
}

TimingCheckItemIfValid(tableItem, index) {
    item := tableItem.Items[index]
    return item
        && GetMacroTriggerSymbol(tableItem, item) == "Timing"
        && (item.Macro != "")
        && !item.Forbid
        && !GetItemFoldForbidState(tableItem, index)
        && HasTimingConfig(item)
}

HandleOnSoftStart(tableItem, scheduler := "") {
    if (MainSoftData.IsReload)
        return

    for index, item in tableItem.Items {
        if (!TimingCheckItemIfValid(tableItem, index))
            continue

        Data := GetMacroCMDData(item.TimingSerial)
        if (CmdEnumTimingType(Data.Type) == "软件启动时") {
            started := TriggerMacroHandler(tableItem, index, "定时")
            if (started && scheduler != "")
                scheduler._ArmTaskDuration(tableItem, index, Data)
        }
    }
}

HasTimingConfig(item) {
    if (!IsObject(item) || !item.HasProp("TimingSerial"))
        return false
    serial := item.TimingSerial
    if (!RegExMatch(serial, "^Timing\d+$"))
        return false
    global TimingFile, SettingSection
    return CfgRead(TimingFile, SettingSection, serial, "") != ""
}
