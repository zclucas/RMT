#Requires AutoHotkey v2.0

class TriggerKeyData {
    __New(Key) {
        this.Key := Key
        this.OriDownArr := []  ;按下触发
        this.OriLoosenArr := []    ;松开触发
        this.OriLoosenStopArr := []    ;松止
        this.OriTogArr := []   ;开关
        this.OriHoldArr := []  ;按长按
        this.OriDblClickArr := []  ;双击触发
        this.HoldActionMap := Map()

        this.DownArr := []
        this.LoosenArr := []
        this.LoosenStopArr := []
        this.LoosenStopPress := 0   ; 本次按下实际启动的松止动作
        this.TogArr := []
        this.HoldArr := []
        this.DblClickArr := []

        this.LastKeyDownTime := 0  ;上次按下时间（用于双击检测）
        this.DblClickKeyDown := false  ; 同一次按住期间只计一次，避免重复按下通知被当成双击
        this.DblClickInterval := 300  ;双击间隔时间（毫秒）
        this.NeedReleaseBeforeRetrigger := false  ; 连续触发关闭时：需先松开才能再次触发
        this.ReleaseWatchFn := ""  ; 键鼠松开轮询，补偿窗口切换时丢失的 up

        ; 缓存相关字段（性能优化）
        this.cacheTime := 0          ;上次更新缓存的时间戳
        this.cacheValidDuration := 200  ; 同一前台及鼠标窗口内的缓存有效期（毫秒）
        this.cacheFrontHwnd := 0
        this.cacheMouseHwnd := 0

        this.InitState()
    }

    InitState() {
    }

    AddData(info) {
        static properties := Map("按下", "OriDownArr", "松开", "OriLoosenArr", "松止", "OriLoosenStopArr",
            "开关", "OriTogArr", "长按", "OriHoldArr", "双击", "OriDblClickArr")
        triggerKey := RuntimeChoice.Key("TriggerType", info.GetTriggerType())
        this.%properties[triggerKey]%.Push(info)
    }

    RefreshTriggerLists(forceUpdate := false) {
        now := A_TickCount

        frontHwnd := WinExist("A")
        MouseGetPos , , &mouseHwnd
        ; 前台变化立即重建；运行时鼠标句柄绑定也不能沿用鼠标移窗前的结果。
        if (!forceUpdate && frontHwnd == this.cacheFrontHwnd && mouseHwnd == this.cacheMouseHwnd
            && (now - this.cacheTime) < this.cacheValidDuration)
            return

        this.DownArr := []
        this.LoosenArr := []
        this.LoosenStopArr := []
        this.TogArr := []
        this.HoldArr := []
        this.DblClickArr := []

        this.UpdateArrByFront(this.OriDownArr, this.DownArr)
        this.UpdateArrByFront(this.OriLoosenArr, this.LoosenArr)
        this.UpdateArrByFront(this.OriLoosenStopArr, this.LoosenStopArr)
        this.UpdateArrByFront(this.OriTogArr, this.TogArr)
        this.UpdateArrByFront(this.OriHoldArr, this.HoldArr)
        this.UpdateArrByFront(this.OriDblClickArr, this.DblClickArr)

        ;更新双击间隔时间为所有双击宏中的最小值
        if (this.DblClickArr.Length > 0) {
            minInterval := 300
            for index, value in this.DblClickArr {
                interval := value.GetDblClickInterval()
                if (interval < minInterval)
                    minInterval := interval
            }
            this.DblClickInterval := minInterval
        }

        ; 更新缓存时间戳
        this.cacheTime := now
        this.cacheFrontHwnd := frontHwnd
        this.cacheMouseHwnd := mouseHwnd
    }

    UpdateArrByFront(OriArr, ResArr) {
        ; 与热键注册的前台条件一致；仅运行时鼠标句柄绑定使用鼠标所在窗口。
        for index, value in OriArr {
            infoStr := value.GetFrontStr()
            realInfoStr := GetParamsWinInfoStr(infoStr)
            if (realInfoStr == "" && !IsMouseWindowBinding(infoStr))
                continue

            if (CheckFrontWindowActive(infoStr))
                ResArr.Push(value)
        }

        ; 如果没有找到任何符合条件的窗口
        if (ResArr.Length == 0) {
            for index, value in OriArr {
                infoStr := value.GetFrontStr()
                realInfoStr := GetParamsWinInfoStr(infoStr)
                if (realInfoStr == "" && !IsMouseWindowBinding(infoStr))
                    ResArr.Push(value)
            }
        }
    }

    ; 滚轮/亮度键是一次性脉冲，只会产生按下事件，没有可供状态机等待的松开事件。
    ; 含这类键的组合键同样不能进入“先松开再触发”的锁定状态，否则首次触发后会永久失效。
    IsOnlyDownKey() {
        keyName := StrLower(this.Key)
        if (InStr(keyName, "wheel") || InStr(keyName, "bright_"))
            return true

        if (!IsObject(MySoftData) || !MySoftData.HasProp("OnlyDownKeyMap"))
            return false
        for key in MySoftData.OnlyDownKeyMap {
            if (StrLower(key) == "none")
                continue
            if (InStr(keyName, StrLower(key)))
                return true
        }
        return false
    }

    ; 组合键没有 up 热键，普通键也可能在切换窗口时丢失 up。
    ; 键鼠统一轮询物理键态恢复锁定；手柄继续使用 JoyMacro 的松开边沿。
    LockUntilRelease() {
        this.NeedReleaseBeforeRetrigger := true
        if (!InStr(this.Key, "joy"))
            this.StartReleaseWatch()
    }

    StartReleaseWatch() {
        if (this.ReleaseWatchFn == "")
            this.ReleaseWatchFn := this.WatchRelease.Bind(this)
        SetTimer(this.ReleaseWatchFn, 60)
    }

    StopReleaseWatch() {
        if (this.ReleaseWatchFn != "")
            SetTimer(this.ReleaseWatchFn, 0)
    }

    ; Action 在按键高频路径上，同类告警每进程只写一次
    static _warned := Map()

    _WarnOnce(tag, msg) {
        k := tag "|" msg
        if (TriggerKeyData._warned.Has(k))
            return
        TriggerKeyData._warned[k] := true
        RMTLogSys(RMT_LV_WARN, "TriggerKey", msg)
    }

    WatchRelease() {
        ; 读键态出任何异常都按「已松开」处理：宁可退化成可重复触发，也不能把触发键永久锁死
        released := true
        try released := !AreKeysPressed(this.Key)
        if (released) {
            this.DblClickKeyDown := false
            this.NeedReleaseBeforeRetrigger := false
            this.StopReleaseWatch()
            this.ReleaseLoosenStopPress()
        }
    }

    ReleaseLoosenStopPress() {
        press := this.LoosenStopPress
        if (!press)
            return
        this.LoosenStopPress := 0
        press.released := true
        for trigger in press.actions
            trigger.CancelAction(press)
    }

    OnTriggerKeyDown() {
        ; 普通键必须经历「按下→松开→按下」才能组成双击。
        ; 组合键未注册 up，脉冲键也没有 up，继续按独立按下事件计数。
        isOnlyDownKey := this.IsOnlyDownKey()
        isNewPress := !this.DblClickKeyDown || isOnlyDownKey || InStr(this.Key, " & ")
        this.DblClickKeyDown := true

        press := 0
        if (!isOnlyDownKey && !this.LoosenStopPress && this.OriLoosenStopArr.Length) {
            press := {released: false, actions: Map()}
            this.LoosenStopPress := press
            ; 组合键没有 up 热键，绑定窗口失焦也可能丢失 up。手柄有自己的松开检测。
            if (!InStr(this.Key, "joy"))
                this.StartReleaseWatch()
        }
        this.RefreshTriggerLists()

        ;双击检测逻辑
        currentTime := A_TickCount
        isDblClick := isNewPress && this.LastKeyDownTime != 0
            && (currentTime - this.LastKeyDownTime) <= this.DblClickInterval
        if (isNewPress)
            this.LastKeyDownTime := isDblClick ? 0 : currentTime

        ; 连续触发关闭时：按下/开关/长按需先松开触发键才能再次触发。
        ; 滚轮等脉冲键没有松开事件，必须始终允许下一次独立脉冲。
        blockRetrigger := !isOnlyDownKey && !MainSoftData.ContinuousTrigger && this.NeedReleaseBeforeRetrigger

        for index, value in this.DownArr {
            if (blockRetrigger)
                continue
            if (index == 1 && MainSoftData.AutoLoosenModifier && SubStr(value.GetTK(), 1, 1) != "~")
                LoosenModifyKey(value.GetTK())
            value.Action()
        }

        if (isOnlyDownKey) {
            for value in this.LoosenStopArr
                value.Action()
        } else if (press) {
            for value in this.LoosenStopArr
                value.Action(press)
        }

        for index, value in this.TogArr {
            if (blockRetrigger)
                continue
            if (index == 1 && MainSoftData.AutoLoosenModifier && SubStr(value.GetTK(), 1, 1) != "~")
                LoosenModifyKey(value.GetTK())
            value.Action()
        }

        ;如果检测到双击，则触发双击宏
        if (isDblClick) {
            for index, value in this.DblClickArr {
                value.Action()
            }
        }

        if (!blockRetrigger)
            this.SetHoldTimeChecker()

        ; 启动和停止都等待真实松开，避免按住开关键时停完又立即启动。
        ; 丢失 up 由松开轮询恢复，不依赖跨对象的停止标记。
        if (!isOnlyDownKey && !MainSoftData.ContinuousTrigger
            && (this.DownArr.Length > 0 || this.TogArr.Length > 0 || this.HoldArr.Length > 0))
            this.LockUntilRelease()
    }

    OnTriggerKeyUp() {
        this.DblClickKeyDown := false
        this.NeedReleaseBeforeRetrigger := false
        this.StopReleaseWatch()
        this.ReleaseLoosenStopPress()
        this.RefreshTriggerLists()

        for index, value in this.LoosenArr {
            value.Action()
        }

        this.DelHoldTimeChecker()
    }

    ; 强制刷新缓存（在配置重载、窗口切换等关键事件时调用）
    ForceRefreshCache() {
        this.cacheTime := 0  ; 使缓存失效
    }

    SetHoldTimeChecker() {
        for _, value in this.HoldArr {
            isWork := value.GetWorkState()
            if (isWork)
                continue
            if (this.HoldActionMap.Has(value))
                continue
            holdTime := value.GetHoldTime()
            action := this.HoldTimeAction.Bind(this, value)
            SetTimer(action, -holdTime)
            this.HoldActionMap.Set(value, action)
        }
    }

    DelHoldTimeChecker() {
        for key, value in this.HoldActionMap {
            SetTimer(value, 0)
        }
        this.HoldActionMap := Map()
    }

    HoldTimeAction(info) {
        keyCombo := LTrim(info.GetTK(), "~")
        if (this.HoldActionMap.Has(info))
            this.HoldActionMap.Delete(info)

        ; 手柄键长按检测：将友好名（如 JoyBack）转为 AHK 原始键名（如 Joy7）
        if (RegExMatch(keyCombo, "Joy") && MySoftData && IsObject(MySoftData)) {
            joyMap := MySoftData.GetJoyToAhkMap()
            if (joyMap.Has(keyCombo))
                keyCombo := joyMap[keyCombo]
        }

        if (AreKeysPressed(keyCombo)) {
            if (MainSoftData.AutoLoosenModifier && SubStr(info.GetTK(), 1, 1) != "~")
                LoosenModifyKey(info.GetTK())
            info.Action()
            if (!this.IsOnlyDownKey() && !MainSoftData.ContinuousTrigger)
                this.LockUntilRelease()
        }
    }
}

class TriggerKeyInfo {
    __New() {
        this.targetKind := "条目宏"     ; 条目宏、菜单模块、界面模块分别处理触发目标。
        this.tableID := ""      ;表唯一 ID
        this.itemID := ""       ;条目唯一 ID（targetKind==1）
        this.foldID := ""       ;折叠框唯一 ID（targetKind==2/3）

        this.forbidTrigger := false
    }

    ; 菜单宏 / 界面宏均为 Fold 级触发键
    IsFoldMacro() {
        return this.targetKind == "菜单模块" || this.targetKind == "界面模块"
    }

    ; 解析目标表对象（无则 ""）
    GetTable() {
        return GetTableByID(this.tableID)
    }

    ; 解析条目对象（条目宏；无则 ""）
    GetItem() {
        if (this.targetKind != "条目宏")
            return ""
        t := GetTableByID(this.tableID)
        return t ? t.GetItem(this.itemID) : ""
    }

    ; 解析折叠框对象（菜单模块/界面模块；无则 ""）
    GetFold() {
        if (!this.IsFoldMacro())
            return ""
        t := GetTableByID(this.tableID)
        return t ? t.GetFold(this.foldID) : ""
    }

    GetFrontStr() {
        if (this.targetKind == "条目宏") {
            t := GetTableByID(this.tableID)
            item := this.GetItem()
            if (!t || !item)
                return ""
            return GetItemModuleWindowBinding(t, GetItemIndexInTable(t, item.ID))
        }
        fold := this.GetFold()
        return fold ? fold.FrontInfo : ""
    }

    GetTK() {
        if (this.targetKind == "条目宏") {
            item := this.GetItem()
            return item ? item.TK : ""
        }
        fold := this.GetFold()
        return fold ? fold.TK : ""
    }

    GetTriggerType() {      ;触发类型   "按下", "松开", "松止", "开关", "长按"
        if (this.targetKind == "条目宏") {
            item := this.GetItem()
            return item ? item.TriggerType : 1
        }
        if (this.targetKind == "菜单模块") {
            fold := this.GetFold()
            return fold ? fold.TKType : 1
        }
        ; 界面宏固定按「按下」切换面板（与 BindUIPanelHotKey 约定一致）
        if (this.targetKind == "界面模块")
            return 1
        return 1
    }

    GetHoldTime() {
        if (this.targetKind == "条目宏") {
            item := this.GetItem()
            return item ? item.HoldTime : 500
        }
        if (this.targetKind == "菜单模块") {
            fold := this.GetFold()
            return fold ? fold.HoldTime : 500
        }
        return 500
    }

    GetDblClickInterval() {
        return this.GetHoldTime()
    }

    GetWorkState() {
        if (this.targetKind == "条目宏") {
            item := this.GetItem()
            return item ? item.IsWorkIndex : false
        }
        if (this.targetKind == "菜单模块") {
            t := GetTableByID(this.tableID)
            if (t) {
                ; 与 OpenMenuWheel 一致：比较的是同种类模块序号
                idx := GetKindFoldIndex(t, this.foldID, "Wheel")
                return idx && MyMenuWheel.TableID == t.ID && MainSoftData.CurMenuWheelIndex == idx
            }
            return false
        }
        if (this.targetKind == "界面模块") {
            ; 有任意该模块面板可见则视为工作中（长按等逻辑用）
            if (!IsSet(MyUIMacroGui) || !IsObject(MyUIMacroGui))
                return false
            tableItem := this.GetTable()
            panel := tableItem ? UIMacroGui.ForTable(tableItem) : ""
            if (!panel)
                return false
            for key, panelInfo in panel.PanelMap {
                if (panelInfo.foldID == this.foldID && panelInfo.visible)
                    return true
            }
            return false
        }
        return false
    }

    Action(press := 0) {
        if (this.forbidTrigger || (press && press.released))
            return
        triggerType := RuntimeChoice.Key("TriggerType", this.GetTriggerType())
        if (this.targetKind == "条目宏") {
            t := GetTableByID(this.tableID)
            item := this.GetItem()
            if (!t || !item)
                return
            itemIndex := GetItemIndexInTable(t, item.ID)
            if (triggerType == "开关") {
                ; 占用标记或 usePool 中仍有该宏的 Worker，都视为运行中 → 停止（避免脏标记导致误启动）
                isRunning := item.IsWorkIndex
                if (!isRunning && WorkPoolEnabled() && MyWorkPool.HasItemWork(t.ID, item.ID))
                    isRunning := true
                if (isRunning) {
                    MyStopMacro(t, itemIndex, false, RegExMatch(this.GetTK(), "i)Joy") ? "手柄" : "快捷键")
                    return
                }
                OnToggleTriggerMacro(t, itemIndex, RegExMatch(this.GetTK(), "i)Joy") ? "手柄" : "快捷键")
            }
            else
                StartTriggeredMacro(t, itemIndex, press, this, RegExMatch(this.GetTK(), "i)Joy") ? "手柄" : "快捷键")
        }
        else if (this.targetKind == "菜单模块") {
            t := GetTableByID(this.tableID)
            if (!t) {
                this._WarnOnce("menu-table", "菜单宏触发键找不到菜单表: " this.tableID)
                return
            }
            ; 轮盘序号基准是同种类模块序号（GetKindFoldIndex），不再是整表 Folds 下标
            foldIndex := GetFoldIndexInTable(t, this.foldID)
            ; fold 解析不到时 OpenMenuWheel 会静默返回，留一条一次性告警
            if (!foldIndex) {
                this._WarnOnce("menu-fold", "菜单宏触发键找不到模块: " this.foldID " (表 " t.ID ")")
                return
            }
            if (triggerType == "松止") {
                this.forbidTrigger := true
                if (press)
                    press.actions[this] := true
            }
            OpenMenuWheel(GetKindFoldIndex(t, this.foldID, "Wheel"), triggerType == "开关", t.ID)
        }
        else if (this.targetKind == "界面模块") {
            ; 界面宏：切换悬浮面板，绝不能误开菜单轮盘
            ; foldID 是折叠框唯一 ID，TogglePanel 要的是表内下标，必须先换算
            if (IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui)) {
                t := this.GetTable()
                if (t) {
                    foldIndex := GetFoldIndexInTable(t, this.foldID)
                    if (foldIndex)
                        UIMacroGui.ForTable(t, true).TogglePanel(foldIndex)
                }
            }
        }
    }

    CancelAction(press) {
        if (this.targetKind == "条目宏") {
            t := GetTableByID(this.tableID)
            item := this.GetItem()
            if (!t || !item || !item.HasOwnProp("LoosenStopRun") || item.LoosenStopRun != press)
                return
            item.DeleteProp("LoosenStopRun")
            MyStopMacro(t, item, false, RegExMatch(this.GetTK(), "i)Joy") ? "手柄" : "快捷键")
        }
        else if (this.targetKind == "菜单模块") {
            this.forbidTrigger := false
            CloseMenuWheel()
        }
        ; 界面模块：按下切换，松开无需额外处理
    }
}
