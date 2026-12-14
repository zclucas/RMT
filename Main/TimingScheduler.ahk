#Requires AutoHotkey v2.0

class TimingScheduler {

    static _dllLoaded := false
    static _WM_SCHEDULER := 0x8101

    static _EnsureDll() {
        if (TimingScheduler._dllLoaded)
            return
        dllPath := A_ScriptDir "\Plugins\TimingScheduler\TimingScheduler.dll"
        if (!DllCall("LoadLibraryW", "Str", dllPath, "Ptr"))
            throw OSError("Failed to load TimingScheduler.dll: " dllPath)
        TimingScheduler._dllLoaded := true
    }

    __New(tableID) {
        TimingScheduler._EnsureDll()
        this.tableID := tableID
        this._durationDeadlines := Map()
        this._durationGenerations := Map()
        this._endGeneration := 0
        this.running := false

        this._ts := DllCall("TimingScheduler\TS_Create", "Ptr")
        this._msgHandler := ObjBindMethod(this, "_OnSchedulerMessage")
        OnMessage(TimingScheduler._WM_SCHEDULER, this._msgHandler)
        DllCall("TimingScheduler\TS_SetNotifyWindow", "Ptr", this._ts, "Ptr", A_ScriptHwnd, "UInt", TimingScheduler._WM_SCHEDULER)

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
            DllCall("TimingScheduler\TS_Destroy", "Ptr", this._ts)
            this._ts := 0
        }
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
        if (this.running)
            return
        tableItem := this._GetTable()
        if (!tableItem)
            return
        HandleOnSoftStart(tableItem, this)
        this.running := true
        DllCall("TimingScheduler\TS_Start", "Ptr", this._ts)
        this.Rebuild()
    }

    Stop() {
        this.running := false
        DllCall("TimingScheduler\TS_Stop", "Ptr", this._ts)
        this._durationDeadlines.Clear()
        this._durationGenerations.Clear()
        this._endGeneration++
    }

    Suspend() {
        if (!this.running)
            return
        this.running := false
        DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts)
    }

    Resume() {
        if (this.running)
            return
        this.running := true
        DllCall("TimingScheduler\TS_Resume", "Ptr", this._ts)
    }

    Rebuild() {
        DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts)
        DllCall("TimingScheduler\TS_Clear", "Ptr", this._ts)
        this._endGeneration++

        tableItem := this._GetTable()
        if (!tableItem)
            return

        now := UnixNow()
        nowUtc := DllCall("TimingScheduler\TS_UnixNowMs", "Int64")
        for index, item in tableItem.Items {
            if (!TimingCheckItemIfValid(tableItem, index))
                continue
            Data := GetMacroCMDData(item.TimingSerial)
            nextTime := CalculateNextStamp(Data, now)
            if (nextTime)
                DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", nowUtc + (nextTime - now), "Int", 1, "Int64", index, "Int64", 0, "Int64", 0, "Int")
        }

        ; Rebuild 不丟失仍有效的固定時長截止時間。
        for id, deadline in this._durationDeadlines {
            generation := this._durationGenerations.Has(id) ? this._durationGenerations[id] : 0
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", deadline, "Int", 2, "Int64", 0, "Int64", Integer(id), "Int64", generation, "Int")
        }

        this.ScheduleEndCheck()
        this.ScheduleNext()
    }

    ScheduleNext() {
        if (!this.running || DllCall("TimingScheduler\TS_Size", "Ptr", this._ts, "Int") == 0) {
            DllCall("TimingScheduler\TS_Suspend", "Ptr", this._ts)
            return
        }
        DllCall("TimingScheduler\TS_Resume", "Ptr", this._ts)
    }

    ; 將下一個 EndStamp 也作為一般事件放入同一個 MinHeap。
    ScheduleEndCheck() {
        this._endGeneration++
        if (!this.running)
            return
        tableItem := this._GetTable()
        if (!tableItem)
            return

        now := UnixNow()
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
            nowUtc := DllCall("TimingScheduler\TS_UnixNowMs", "Int64")
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", nowUtc + (nextEnd - now), "Int", 3, "Int64", 0, "Int64", 0, "Int64", this._endGeneration, "Int")
        }
    }

    OnTimer() {
        if (!this.running)
            return

        nowMs := DllCall("TimingScheduler\TS_UnixNowMs", "Int64")
        now := UnixNow()
        buf := Buffer(40 * 32, 0)
        while ((count := DllCall("TimingScheduler\TS_PollDueEvents", "Ptr", this._ts, "Int64", nowMs, "Ptr", buf.Ptr, "Int", 32, "Int")) > 0) {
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
                        if (evGen == this._endGeneration)
                            this._ProcessEndCheck(now)
                    case 2:
                        this._ProcessDuration({ time: evTime, itemID: String(evItemId), generation: evGen }, now)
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
            nowUtc := DllCall("TimingScheduler\TS_UnixNowMs", "Int64")
            DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", nowUtc + (nextTime - now), "Int", 1, "Int64", index, "Int64", 0, "Int64", 0, "Int")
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
        item := tableItem.Items[index]
        if (!item)
            return
        id := String(item.ID)
        mode := Data.HasOwnProp("DurationMode") ? CmdEnumTimingDuration(Data.DurationMode) : "无限制"
        if (mode != "固定时长") {
            if (this._durationDeadlines.Has(id))
                this._durationDeadlines.Delete(id)
            this._durationGenerations[id] := (this._durationGenerations.Has(id) ? this._durationGenerations[id] : 0) + 1
            return
        }

        secs := GetTimingDurationSeconds(Data)
        if (secs < 1)
            return
        deadline := DllCall("TimingScheduler\TS_UnixNowMs", "Int64") + secs * 1000
        this._durationDeadlines[id] := deadline
        generation := (this._durationGenerations.Has(id) ? this._durationGenerations[id] : 0) + 1
        this._durationGenerations[id] := generation
        DllCall("TimingScheduler\TS_PushEvent", "Ptr", this._ts, "Int64", deadline, "Int", 2, "Int64", 0, "Int64", Integer(id), "Int64", generation, "Int")
    }

    _ProcessDuration(event, now) {
        id := event.itemID
        if (!this._durationDeadlines.Has(id) || this._durationDeadlines[id] != event.time)
            return
        if (!this._durationGenerations.Has(id) || this._durationGenerations[id] != event.generation)
            return
        if (event.time > DllCall("TimingScheduler\TS_UnixNowMs", "Int64"))
            return

        this._durationDeadlines.Delete(id)
        tableItem := this._GetTable()
        if (tableItem)
            this._StopTimedTask(tableItem, id)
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
; compare(a, b) 回傳 true，代表 a 的優先級高於 b（應排在 b 前面）。
class MinHeap {

    __New(compare) {
        if (!IsObject(compare))
            throw TypeError("MinHeap requires a comparison function.")
        this.heap := []
        this.compare := compare
    }

    Push(item) {
        this.heap.Push(item)
        this._Up(this.heap.Length)
    }

    Pop() {
        if (this.heap.Length = 0)
            return ""
        if (this.heap.Length = 1)
            return this.heap.Pop()
        top := this.heap[1]
        this.heap[1] := this.heap.Pop()
        this._Down(1)
        return top
    }

    Peek() {
        return this.heap.Length ? this.heap[1] : ""
    }

    IsEmpty() {
        return this.heap.Length = 0
    }

    Clear() {
        this.heap := []
    }

    Size() {
        return this.heap.Length
    }

    _Up(i) {
        while (i > 1) {
            p := i // 2
            if (!(this.compare)(this.heap[i], this.heap[p]))
                break
            this._Swap(i, p)
            i := p
        }
    }

    _Down(i) {
        len := this.heap.Length
        while (i * 2 <= len) {
            c := i * 2
            if (c + 1 <= len && (this.compare)(this.heap[c + 1], this.heap[c]))
                c++
            if (!(this.compare)(this.heap[c], this.heap[i]))
                break
            this._Swap(i, c)
            i := c
        }
    }

    _Swap(a, b) {
        tmp := this.heap[a]
        this.heap[a] := this.heap[b]
        this.heap[b] := tmp
    }
}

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
