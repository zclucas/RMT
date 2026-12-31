#Requires AutoHotkey v2.0
#Include Util\MouseProcessMonitor.ahk

; ============================================================
; 宏触发键热键登记表：注册成功的热键统一记录，重绑前先全部注销。
; 修复：改触发键后旧热键（如 Alt+滚轮）仍然生效、且新触发键注册失败的问题。
; ============================================================
class MacroHotkeyFilter {
    static Conditions := Map()
    static Scoped := Map()
    static MouseScope := {}

    static Match(scope) {
        return scope == this.MouseScope ? WindowBindingMouseActive() : WinActive(scope)
    }

    static Allows(scope, key) {
        ; HotIf 在 Windows 决定是否吞键前执行。自发键要继续送给前台应用。
        if !this.AllowsKey(key)
            return false
        if (scope != "")
            return this.Match(scope)
        ; 全局变体从无条件改为 HotIf 后，仍让窗口专用变体优先。
        if this.Scoped.Has(key) {
            for title in this.Scoped[key] {
                if this.Match(title)
                    return false
            }
        }
        return true
    }

    static AllowsKey(key) {
        static usages := Map()
        if !usages.Has(key) {
            ids := []
            for part in StrSplit(RegExReplace(key, "i) up$"), " & ") {
                name := RegExReplace(part, "^[~*$<>^!+#]+(?=.)")
                try {
                    usage := ViiperInputSource.MouseCode(name)
                    if !usage
                        usage := ViiperInput.Usage(name)
                    if usage
                        ids.Push(usage)
                    if (usage >= 0xE0 && usage <= 0xE2 && !RegExMatch(name, "i)^[LR]"))
                        ids.Push(usage + 4)
                }
            }
            usages[key] := ids
        }
        for usage in usages[key] {
            if ViiperInputSource.Active(usage)
                return false
        }
        return true
    }

    static Bind(key, action, front := "", title := "") {
        scope := IsMouseWindowBinding(front) ? this.MouseScope : title
        if !this.Conditions.Has(scope)
            this.Conditions[scope] := ObjBindMethod(this, "Allows", scope)
        condition := this.Conditions[scope]
        HotIf(condition)
        try {
            Hotkey(key, action, "On")
            RecordMacroHotkey(key, condition)
            if (scope != "") {
                if !this.Scoped.Has(key)
                    this.Scoped[key] := Map()
                this.Scoped[key][scope] := true
            }
        } finally HotIf()
    }
}

RecordMacroHotkey(hotkeyStr, condition) {
    global BoundMacroHotkeyList
    if (!IsSet(BoundMacroHotkeyList) || !IsObject(BoundMacroHotkeyList))
        BoundMacroHotkeyList := []
    BoundMacroHotkeyList.Push({Key: hotkeyStr, Condition: condition})
}

UnbindAllMacroHotkeys() {
    global BoundMacroHotkeyList
    global BoundFoldHotstrings
    if (IsSet(BoundFoldHotstrings)) {
        for binding in BoundFoldHotstrings {
            try {
                HotIf(binding.Condition)
                Hotstring(binding.Key, , "Off")
            } catch as e {
                RMTLogSys(RMT_LV_WARN, "Hotkey", "注销模块字串失败: " binding.Key "｜" e.Message)
            } finally {
                HotIf()
            }
        }
    }
    BoundFoldHotstrings := []
    ReleaseReplaceKeys()
    GestureTriggers.Reset()
    if (!IsSet(BoundMacroHotkeyList) || !IsObject(BoundMacroHotkeyList))
        return 0
    disabled := 0
    MacroHotkeyFilter.Scoped.Clear()
    for binding in BoundMacroHotkeyList {
        k := binding.Key
        HotIf(binding.Condition)
        ; 只有 "Off" 能失活：Hotkey(k,"") 不会移除已存在的变体（实测 2.0.19），重绑必须显式传 "On"。
        try {
            Hotkey(k, "Off")
            disabled++
        } catch as e {
            try RMTLogDiag("热键", "注销 " k " 失败: " e.Message)
        }
        HotIf()
    }
    BoundMacroHotkeyList := []
    return disabled
}

; 该「裸键名」是否已被宏触发键占用（只算无修饰键的形式，如 $*WheelDown）。
; AHK 同一 KeyName 只有一个热键变体：面板再注册 ~WheelDown 会把宏的 $*WheelDown 覆盖掉，
; 表现为「设了单滚轮触发后完全没反应」。这里用于让面板滚轮功能给宏让位。
IsBareMacroHotkeyBound(coreName) {
    global BoundMacroHotkeyList
    if (!IsSet(BoundMacroHotkeyList) || !IsObject(BoundMacroHotkeyList))
        return false
    pattern := "^[~*$]*" StrLower(coreName) "$"
    for item in BoundMacroHotkeyList {
        if (RegExMatch(StrLower(item.Key), pattern))
            return true
    }
    return false
}

; 只有主进程注册和执行工具动作；Worker 共用的目录只包含字段和标签。
OnToolShortcut(field, *) {
    switch field {
        case "ToolVoiceInputHotkey": return SttGui.ShowGui()
        case "ToolTextFilterHotKey": return OnToolTextFilterScreenShot()
        case "ToolImageTextHotkey": return OnToolTextFilterSelectImage()
        case "ToolTranslateShotHotkey": return StartToolTextCapture(true)
        case "ToolTranslateImageHotkey": return ReadToolImageText(true)
        case "ToolTextTranslateHotkey": return ToolTextTranslateGui.ShowGui()
        case "ToolTextDiffHotkey": return ToolTextDiffGui.ShowGui()
        case "ScreenShotHotKey": return OnToolScreenShot()
        case "ToolImageCompressHotkey": return ToolImageGui.ShowGui("compress")
        case "ToolImageEditorHotkey": return ToolImageGui.ShowGui("editor")
        case "FreePasteHotKey": return OnToolFreePaste()
        case "ToolFileManageHotkey": return ToolFileGui.ShowGui()
        case "ToolDiskCleanHotkey": return ToolDiskGui.ShowGui()
        case "ToolQrDecodeHotkey": return ToolQrGui.ShowGui("decode")
        case "ToolQrGenerateHotkey": return ToolQrGui.ShowGui("generate")
    }
}

BindToolShortcuts() {
    static bound := []
    ; 改键、清空或恢复默认后先注销旧绑定，防止旧键残留。
    for binding in bound {
        if (binding.isString) {
            try Hotstring(binding.key, , "Off")
        } else {
            try Hotkey(binding.key, "Off")
        }
    }
    bound := []
    for def in ToolShortcutDefs() {
        value := MainSoftData.%def.f%
        if (value == "")
            continue
        isString := SubStr(value, 1, 1) == ":"
        key := isString || IsComboKey(value) ? value : "$*~" value
        try {
            if (isString)
                Hotstring(key, OnToolShortcut.Bind(def.f), "On")
            else
                Hotkey(key, OnToolShortcut.Bind(def.f), "On")
            bound.Push({key: key, isString: isString})
        } catch as e {
            RMTLogSys(RMT_LV_WARN, "Hotkey", "工具快捷键注册失败: " def.f "｜" e.Message)
        }
    }
}

BindKey() {
    UnbindAllMacroHotkeys()
    ResetJoyMacroMaps()
    BindSuspendHotkey()
    BindShortcut(MainSoftData.PauseHotkey, OnPauseHotKey)
    BindShortcut(MainSoftData.KillMacroHotkey, OnKillAllMacro)
    BindShortcut(MainSoftData.ToolCheckHotKey, OnToolCheckHotkey)
    BindToolShortcuts()
    BindShortcut(MainSoftData.ToolRecordMacroHotKey, OnHotToolRecordMacro)
    BindPetHotkey()
    InitTriggerKeyMap()
    BindWheelModuleHotkeys()
    BindPanelModuleHotkeys()
    BindFoldStringHotkeys()
    BindMacroItemHotkeys()
    BindFoldSwitchHotkey()
    GestureTriggers.Bind()
    AuditTriggerKeyMap()
    ; §2：保存后热重载（§17 选「否」）订阅触发键重绑，使模块/条目禁用、触发键改动运行时立即生效
    if (IsSet(MyHotReloadBus) && IsObject(MyHotReloadBus))
        MyHotReloadBus.Subscribe(OnHotReloadRebindKeys)
}

; 重绑后自检：配了触发键但 TriggerKeyMap 里没有 → 按下毫无反应。缺失时记一条 warn。
AuditTriggerKeyMap() {
    global MySoftData
    static lastMissing := ""
    if (!IsObject(MySoftData) || !MySoftData.HasProp("TriggerKeyMap") || !IsObject(MySoftData.TriggerKeyMap))
        return
    missing := ""
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for i, item in tableItem.Items {
            if (GetMacroTriggerSymbol(tableItem, item) != "Normal")
                continue
            if (item.TK == "" || item.Forbid || item.Macro == "")
                continue
            if (GetItemFoldForbidState(tableItem, i))
                continue
            k := StrLower(LTrim(ParseTriggerKeySlot(item.TK, &kbSlot), "~"))
            if (kbSlot > 0) {
                if (!MySoftData.HasProp("KbTriggerKeyMap") || !IsObject(MySoftData.KbTriggerKeyMap) || !MySoftData.KbTriggerKeyMap.Has(kbSlot ":" k))
                    missing .= tableItem.Name "/" item.TK " "
            } else if (!MySoftData.TriggerKeyMap.Has(k))
                missing .= tableItem.Name "/" item.TK " "
        }
        for f, fold in tableItem.Folds {
            if (!FoldIsModuleKeyKind(fold, tableItem))
                continue
            if (fold.TK == "" || fold.ForbidState || !FoldUsesKeyTrigger(fold))
                continue
            k := StrLower(LTrim(ParseTriggerKeySlot(fold.TK, &kbSlot), "~"))
            if (kbSlot > 0) {
                if (!MySoftData.HasProp("KbTriggerKeyMap") || !IsObject(MySoftData.KbTriggerKeyMap) || !MySoftData.KbTriggerKeyMap.Has(kbSlot ":" k))
                    missing .= tableItem.Name "/" (fold.Remark == "" ? fold.ID : fold.Remark) "(" fold.TK ") "
            } else if (!MySoftData.TriggerKeyMap.Has(k))
                missing .= tableItem.Name "/" (fold.Remark == "" ? fold.ID : fold.Remark) "(" fold.TK ") "
        }
    }
    if (missing != "" && missing != lastMissing) {
        lastMissing := missing
        RMTLogSys(RMT_LV_WARN, "Hotkey", "触发键映射缺失（这些键按下不会有反应）: " missing)
    } else if (missing == "") {
        lastMissing := ""
    }
}

; §2 模块独立开关快捷键重绑总入口：fold 级禁用切换 / RMT指令「禁用模块」/ 保存热重载共用
RebindAllTriggerKeys() {
    RmtViiperSetup.RefreshInput()
    UnbindAllMacroHotkeys()
    ResetJoyMacroMaps()
    InitTriggerKeyMap()
    BindWheelModuleHotkeys()
    BindPanelModuleHotkeys()
    BindFoldStringHotkeys()
    BindMacroItemHotkeys()
    BindFoldSwitchHotkey()
    GestureTriggers.Bind()
    AuditTriggerKeyMap()
}

; 保存后重绑：一次保存会逐字段广播多次，合并成空闲后执行一次，避免重复全量重绑。
OnHotReloadRebindKeys(tableIndex, itemIndex) {
    global RebindPending
    RebindPending := true
    SetTimer(RebindAllTriggerKeysDeferred, -1)
}

RebindAllTriggerKeysDeferred() {
    global RebindPending
    if (!IsSet(RebindPending) || !RebindPending)
        return
    RebindPending := false
    RebindAllTriggerKeys()
}

; ============================================================
; §2 模块独立快捷键开关：遍历全部表的模块，注册「启用/禁用模块」切换热键
; 按下 → OnFoldSwitchHotkey 切换 fold.ForbidState → 重绑触发键 + HotReloadBus 广播
; ============================================================
BindFoldSwitchHotkey() {
    for tableItem in MySoftData.TableInfo {
        for index, fold in tableItem.Folds {
            if (fold.ForbidHotkey == "")
                continue
            oriKey := fold.ForbidHotkey
            isCombo := IsComboKey(oriKey)
            key := isCombo ? oriKey : ("$*" oriKey)
            isJoyKey := RegExMatch(oriKey, "Joy")
            if (isJoyKey) {
                ; 手柄键：走 JoyMacro 映射（action 为函数对象，切换模块启用状态）
                try MyJoyMacro.AddMacro(oriKey, OnFoldSwitchHotkey.Bind(tableItem.Index, index), "", "")
            } else {
                try {
                    MacroHotkeyFilter.Bind(key, OnFoldSwitchHotkey.Bind(tableItem.Index, index))
                } catch as e {
                    RMTLogSys(RMT_LV_WARN, "Hotkey", "注册模块开关热键失败: " oriKey "｜" (e.HasProp("Message") ? e.Message : ""))
                }
            }
        }
    }
}

; §2 模块开关动作：切换 fold 启用状态，实时重绑触发键 + 总线广播
OnFoldSwitchHotkey(tableIndex, foldIndex, *) {
    global MySoftData, MyMainWin, MyHotReloadBus
    tableItem := MySoftData.TableInfo[tableIndex]
    if (!tableItem)
        return
    fold := tableItem.Folds[foldIndex]
    if (!fold)
        return
    fold.ForbidState := !fold.ForbidState
    RebindAllTriggerKeys()
    ; §18 模块开关：即时落盘 + 广播（与 _ApplyChange FoldForbid 同链路）
    HotReloadPublish(tableIndex, 0)
    tip := (fold.ForbidState ? GetLang("模块已禁用：") : GetLang("模块已启用：")) (fold.Remark == "" ? fold.ID : fold.Remark)
    if (MySoftData.CMDTip)
        CommandReportHandler(tip)
    ; 同步主界面折叠行「禁用」按钮态
    try {
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui)) {
            if (MyMainWin._useVirtual.Has(tableIndex))
                MyMainWin._vl.UpdateFoldForbid(tableIndex, foldIndex, fold.ForbidState)
            else
                MyMainWin.SyncFoldForbidBtnUI(tableIndex, foldIndex, fold.ForbidState)
        }
    } catch as e {
    }
}

BindShortcut(triggerInfo, action) {
    if (triggerInfo == "")
        return

    isString := SubStr(triggerInfo, 1, 1) == ":"

    if (isString) {
        Hotstring(triggerInfo, action)
    }
    else {
        isCombo := IsComboKey(triggerInfo)
        mapKey := StrLower(Trim(triggerInfo, "~"))
        if (isCombo) {
            key := triggerInfo
        }
        else {
            key := "$*~" triggerInfo
        }
        try {
            Hotkey(key, action)
        }
        catch as e {
        }
    }
}

BindPetHotkey() {
    static lastKey := ""
    if (lastKey != "") {
        try Hotkey(lastKey, "Off")
        try Hotkey(lastKey, "")
        lastKey := ""
    }
    hk := Trim(MainSoftData.PetHotkey)
    if (hk == "")
        return
    key := IsComboKey(hk) ? hk : "$*~" hk
    try {
        Hotkey(key, OnPetHotkey)
        lastKey := key
    }
}

OnPetHotkey(*) {
    PetHost.ApplyDisplayType(PetHost.Enabled ? 0 : PetHost.LastStyle)
    try {
        if (IsSet(MyMainWin) && IsObject(MyMainWin)) {
            MyMainWin.ui.Update(PetHost.ShowCtrl, "SelectedIndex", PetHost.DisplayMode)
            MyMainWin._RefreshAllSettingModules()
        }
    }
}

BindSuspendHotkey() {
    global MySoftData
    if (MainSoftData.SuspendHotkey != "") {
        isCombo := IsComboKey(MainSoftData.SuspendHotkey)
        if (isCombo) {
            key := MainSoftData.SuspendHotkey
        }
        else {
            key := "$*~" MainSoftData.SuspendHotkey
        }
        try {
            Hotkey(key, OnSuspendHotkey, "S")
        }
        catch as e {
        }
    }
}

OnSuspendHotkey(*) {
    global MySoftData, MyWorkPool
    MainSoftData.IsSuspend := !MainSoftData.IsSuspend
    Suspend(MainSoftData.IsSuspend)
    if (MainSoftData.IsSuspend) {
        try OnKillAllMacro()
        finally MyTimingScheduler.Stop()
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Suspend()
        A_TrayMenu.Check(GetLang("休眠"))
        UpdateMacroTrayIcon()
    }
    else {
        if (IsObject(MyWorkPool))
            MyWorkPool.ScheduleCoreWorkers()
        MyTimingScheduler.Start()
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Resume()
        A_TrayMenu.Uncheck(GetLang("休眠"))
        UpdateMacroTrayIcon()
    }

    UIControls.SuspendToggle.Value := MainSoftData.IsSuspend
    tipStr := MainSoftData.IsSuspend ? GetLang("软件休眠") : GetLang("取消软件休眠")
    if (MySoftData.CMDTip)
        CommandReportHandler(tipStr)
}

OnPauseHotKey(args*) {
    if (MainSoftData.IsSuspend)
        return
    MainSoftData.IsPause := !MainSoftData.IsPause
    source := args.Length && IsObject(args[1]) ? "界面按钮" : FeedbackDiagnostics.Source()
    FeedbackDiagnostics.Record((MainSoftData.IsPause ? "暂停" : "继续") "所有宏（" source "）")
    UIControls.PauseToggle.Value := MainSoftData.IsPause
    UpdateMacroTrayIcon()

    for tableItem in MySoftData.TableInfo {
        for index, item in tableItem.Items {
            SetItemPauseState(tableItem, index, MainSoftData.IsPause)
        }
    }

    if (MainSoftData.IsPause) {
        MyTimingScheduler.Suspend()
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Suspend()
    }
    else {
        MyTimingScheduler.Resume()
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Resume()
    }

    tipStr := MainSoftData.IsPause ? GetLang("暂停所有宏") : GetLang("取消所有暂停")
    if (MySoftData.CMDTip)
        CommandReportHandler(tipStr)

    if (MySoftData.SpecialTableItem.Items.Length >= 1)
        MySoftData.SpecialTableItem.Items[1].Pause := MainSoftData.IsPause
}

SetPauseState(state, excludeTableID := "", excludeItemID := "") {
    if (MainSoftData.IsSuspend && state)
        return
    excludeCurrent := excludeTableID != "" && excludeItemID != ""
    if (MainSoftData.IsPause != state)
        FeedbackDiagnostics.Record((state ? "暂停" : "继续") (excludeCurrent ? "其他宏（" : "所有宏（") FeedbackDiagnostics.Source() "）")
    UIControls.PauseToggle.Value := state
    MainSoftData.IsPause := state
    UpdateMacroTrayIcon()

    for tableItem in MySoftData.TableInfo {
        for index, item in tableItem.Items {
            if (excludeCurrent
                && tableItem.ID == excludeTableID && item.ID == excludeItemID)
                continue
            SetItemPauseState(tableItem, index, state)
        }
    }

    if (MySoftData.SpecialTableItem.Items.Length >= 1
        && !(excludeCurrent
            && MySoftData.SpecialTableItem.ID == excludeTableID
            && MySoftData.SpecialTableItem.Items[1].ID == excludeItemID))
        MySoftData.SpecialTableItem.Items[1].Pause := state
}

OnKillAllMacro(args*) {
    global MySoftData, MyWorkPool
    source := args.Length && IsObject(args[1]) ? "界面按钮" : FeedbackDiagnostics.Source()
    FeedbackDiagnostics.Record("终止所有宏（" source "）")
    ; 只停正在跑的宏，不要取消 AI 对话；取消走输入框暂停按钮

    stoppedItems := []
    stopSounds := Map()
    if (IsObject(MyWorkPool))
        MyWorkPool.deferStopHooks := true
    try {
        ReleaseReplaceKeys()
        CloseMenuWheel()

        MySoftData.MacroRunningCount := 0
        UpdateMacroRunningCount(0, 0)

        for tableItem in MySoftData.TableInfo {
            for index, item in tableItem.Items {
                if (item.ColorState == 1 || item.ColorState == 2) {
                    stoppedItems.Push({table: tableItem, item: item})
                    cue := MacroCueRules.Get(item)
                    if (cue.Has("stop"))
                        stopSounds[cue["stop"]] := true
                    MyStopMacro(tableItem, index)
                }
            }
        }
        KillSingleTableMacro(MySoftData.SpecialTableItem)
    } finally {
        if (IsObject(MyWorkPool)) {
            try MyWorkPool.StopAllWorkers()
            finally MyWorkPool.deferStopHooks := false
        }
    }

    try ViiperInput.ReleaseOwner()
    ClearGlobalPauseAfterStop()

    ; 没有宏在跑时点「终止」不该静默：用户会以为按钮坏了。
    if (stoppedItems.Length == 0) {
        Toast.Info(GetLang("当前没有正在运行的宏。"), 0, false)
        return
    }

    for sound, _ in stopSounds
        MacroCueRules.Play(sound)
    if (WorkPoolEnabled()) {
        for target in stoppedItems
            MyWorkPool.DispatchPostHook(target.table, target.item, "stop")
    }

    tipStr := GetLang("终止所有宏")
    if (MySoftData.CMDTip)
        CommandReportHandler(tipStr)
}

OnKillOtherMacro(excludeTableID, excludeItemID) {
    global MySoftData
    for tableItem in MySoftData.TableInfo {
        for index, item in tableItem.Items {
            if (tableItem.ID == excludeTableID && item.ID == excludeItemID)
                continue
            if (item.ColorState == 1 || item.ColorState == 2)
                MyStopMacro(tableItem, index)
        }
    }
    if (!(MySoftData.SpecialTableItem.ID == excludeTableID
        && MySoftData.SpecialTableItem.Items.Length >= 1
        && MySoftData.SpecialTableItem.Items[1].ID == excludeItemID))
        KillSingleTableMacro(MySoftData.SpecialTableItem)
}

; 必须在宏与 Worker 终止后清除暂停，防止先恢复暂停的宏、再终止造成额外执行。
ClearGlobalPauseAfterStop() {
    wasPaused := MainSoftData.IsPause
    MainSoftData.IsPause := false
    UIControls.PauseToggle.Value := false
    for tableItem in MySoftData.TableInfo {
        for item in tableItem.Items
            item.Pause := false
    }
    for item in MySoftData.SpecialTableItem.Items
        item.Pause := false
    ; 休眠入口共用终止逻辑，保持触发监听停止，直到用户明确唤醒。
    if (wasPaused && !MainSoftData.IsSuspend) {
        MyTimingScheduler.Resume()
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Resume()
    }
    UpdateMacroTrayIcon()
}

OnToolCheckHotkey(*) {
    global MainSoftData
    MyMainWin._EnsureTabBuilt(GetTableIndexByID("Tool"))
    MainSoftData.IsToolCheck := !MainSoftData.IsToolCheck
    UIControls.ToolCheck.Value := MainSoftData.IsToolCheck

    if (MainSoftData.IsToolCheck) {
        SetTimer SetToolCheckInfo, 100
    }
    else {
        SetTimer SetToolCheckInfo, 0
        MouseProcessMonitor.Stop()
    }
}

SetToolCheckInfo() {
    global MainSoftData
    CoordMode("Mouse", "Screen")
    MouseGetPos &mouseX, &mouseY, &winId
    MainSoftData.PosStr := mouseX "," mouseY
    MainSoftData.ProcessName := "", MainSoftData.ProcessTile := "", MainSoftData.ProcessClass := ""
    MainSoftData.ProcessPid := 0, MainSoftData.ProcessId := 0
    MainSoftData.WinOriginStr := "", MainSoftData.WinSizeStr := "", MainSoftData.WinPosStr := ""
    ; 窗口关闭不影响鼠标坐标、颜色及面板的后续刷新。
    try MainSoftData.Color := StrReplace(PixelGetColor(mouseX, mouseY, "Slow"), "0x", "")
    if (winId) {
        target := "ahk_id " winId
        try {
            title := WinGetTitle(target), className := WinGetClass(target), pid := WinGetPID(target)
            process := ""
            try process := ProcessGetName(pid)
            if (DllCall("user32\IsWindow", "Ptr", winId)) {
                MainSoftData.ProcessTile := title, MainSoftData.ProcessClass := className
                MainSoftData.ProcessPid := pid, MainSoftData.ProcessId := winId, MainSoftData.ProcessName := process
                try {
                    WinGetPos(&winX, &winY, &winWidth, &winHeight, target)
                    MainSoftData.WinOriginStr := winX "," winY
                    MainSoftData.WinSizeStr := winWidth " × " winHeight
                }
                try {
                    pos := ScreenPointToWindowClient(mouseX, mouseY, winId)
                    MainSoftData.WinPosStr := pos[1] "," pos[2]
                }
            }
        }
    }
    if (MainSoftData.HasProp("ToolProcessMetricsCtrls"))
        MouseProcessMonitor.Update(MainSoftData.ProcessId, MainSoftData.ProcessPid)
    RefreshToolUI()
}

OnClickToolRecordSettingBtn(*) {
    XamlUiDiag("=== click 指令录制按钮 ===", "UIUtil")
    ToolRecordSettingGui.ShowGui()
}

OnClickThemeSettingBtn(*) {
    XamlUiDiag("=== click 主题按钮 ===", "UIUtil")
    ThemeSettingGui.ShowGui()
}

OnClickHotkeySettingBtn(*) {
    XamlUiDiag("=== click 快捷键按钮 ===", "UIUtil")
    HotkeySettingGui.ShowGui()
}

OnClickMenuWheelSettingBtn(*) {
    XamlUiDiag("=== click 轮盘按钮 ===", "UIUtil")
    MenuWheelGlobalSettingGui.ShowGui()
}

SyncToolStates() {
    global MyMainWin, _tcOverlay
    if (!IsSet(MyMainWin) || !IsObject(MyMainWin) || !MyMainWin.HasProp("ui")
        || !IsObject(MyMainWin.ui) || !MyMainWin.ui.events.Has("BtnTextShot"))
        return
    capture := ToolTextCapture.active
    translate := capture && ToolTextCapture.translate
    voice := SttGui.instances.Has("global") && SttGui.instances["global"].hasGui
    states := Map("BtnStt", voice, "BtnTextShot", capture && !translate,
        "BtnTranslateShot", translate, "BtnLiveSubtitle", IsSet(_tcOverlay) && IsObject(_tcOverlay))
    updates := []
    for name, active in states
        updates.Push({ControlName:name, PropertyName:"IsChecked", Value:active ? "True" : "False"})
    try MyMainWin.ui.BatchUpdate(updates)
}

OnToolTextFilterScreenShot(*) {
    StartToolTextCapture()
}

StartToolTextCapture(translate := false) {
    ToolTextCapture.Start(translate)
}

; 截图取字和翻译共用内置选区，确认前不改动剪贴板。
class ToolTextCapture {
    static sequence := 0
    static active := false
    static pending := ""
    static translate := false
    static keyboard := ""
    static preview := ""
    static selecting := false

    static Start(translate := false) {
        if (this.active && this.translate == translate)
            return this.Cancel()
        if (this.selecting)
            return SyncToolStates()
        this.Cancel()
        this.sequence++, id := this.sequence
        this.active := true, this.translate := translate
        SyncToolStates()
        try {
            this.keyboard := InputHook("V")
            this.keyboard.KeyOpt("{Esc}", "NS")
            this.keyboard.OnKeyDown := (*) => this.Cancel()
            this.keyboard.Start()
            this.pending := this.PickForPreview.Bind(this, id)
            SetTimer(this.pending, -1)
        } catch as error {
            this.Cancel()
            throw error
        }
    }

    static PickForPreview(id) {
        if (!this.active || id != this.sequence)
            return
        try {
            if (this.translate)
                ToolTranslationWorker.WarmUp()
            preview := this.preview := ToolOcrPreview(this.translate)
            preview.Prepare()
            if (!this.active || id != this.sequence)
                return
            area := []
            this.selecting := true
            try TogSelectArea(true, (coords*) => area := coords, true, false, preview.DrawSelection.Bind(preview))
            finally this.selecting := false
            if (!this.active || id != this.sequence)
                return
            if (!area.Length || area[3] <= area[1] || area[4] <= area[2])
                return this.Cancel()
            preview.Show(area*)
        } catch as err {
            if (id == this.sequence) {
                title := this.translate ? GetLang("截图翻译") : GetLang("截图取字")
                this.Cancel()
                RmtDialog.Info(GetLang("识别失败：") err.Message, title)
            }
        }
    }

    static Cancel(*) {
        wasActive := this.active
        this.active := false
        if (this.selecting)
            SelectAreaCancel()
        if (IsObject(this.preview)) {
            this.preview.Destroy()
            this.preview := ""
        }
        if (IsObject(this.pending))
            SetTimer(this.pending, 0)
        if (IsObject(this.keyboard))
            this.keyboard.Stop()
        this.pending := "", this.keyboard := "", this.translate := false
        if (wasActive)
            SyncToolStates()
    }
}

; 复用八个缩放手柄，截图底图还允许移动和重新框选。
class ToolOcrSelection extends ScreenAreaPreview {
    __New(surface, owner) {
        super.__New()
        this.surface := surface
        this.owner := owner
        this.left := SysGet(76), this.top := SysGet(77)
        this.right := this.left + SysGet(78), this.bottom := this.top + SysGet(79)
    }

    _SurfaceGrip(hwnd) {
        if (hwnd != this.surface)
            return
        CoordMode("Mouse", "Screen")
        MouseGetPos(&x, &y)
        a := this.Rect
        inside := x >= a[1] && x < a[3] && y >= a[2] && y < a[4]
        ; IDC_SIZEALL / IDC_CROSS 同时标识两种底图拖动方式。
        this.GripByHwnd[hwnd] := [0, 0, inside ? 32646 : 32515]
    }

    _OnSetCursor(wParam, lParam, msg, hwnd) {
        this._SurfaceGrip(hwnd)
        return super._OnSetCursor(wParam, lParam, msg, hwnd)
    }

    _OnMouseDown(wParam, lParam, msg, hwnd) {
        this._SurfaceGrip(hwnd)
        return super._OnMouseDown(wParam, lParam, msg, hwnd)
    }

    _DragRect(drag, x, y) {
        a := drag.StartRect
        x := Max(this.left, Min(this.right, x)), y := Max(this.top, Min(this.bottom, y))
        if (drag.Grip[3] == 32646) {
            dx := Max(this.left - a[1], Min(this.right - a[3], x - drag.X))
            dy := Max(this.top - a[2], Min(this.bottom - a[4], y - drag.Y))
            return [a[1] + dx, a[2] + dy, a[3] + dx, a[4] + dy]
        }
        if (drag.Grip[3] == 32515) {
            if (x == drag.X || y == drag.Y)
                return a
            return [Min(x, drag.X), Min(y, drag.Y), Max(x, drag.X), Max(y, drag.Y)]
        }
        rect := super._DragRect(drag, x, y)
        return [Max(this.left, rect[1]), Max(this.top, rect[2]), Min(this.right, rect[3]), Min(this.bottom, rect[4])]
    }

    _StopDrag() {
        drag := this.Drag
        super._StopDrag()
        ; 底图覆盖了工具页。只在原按钮位置单击时退出，拖动仍可正常框选。
        if (IsObject(drag) && !this.owner.closed && this._SameRect(this.Rect, drag.StartRect)
            && this.owner.OnCaptureButton(drag.X, drag.Y))
            this.owner.Cancel()
    }
}

class ToolOcrPreview {
    static imagePreview := ""
    closed := false
    ui := ""
    text := ""
    snapshot := 0
    revision := 0

    __New(translate := false, path := "") {
        this.translate := translate
        this.imagePath := path
        this.titleKey := path != "" ? (translate ? "图片翻译" : "图片取字") : (translate ? "截图翻译" : "截图取字")
    }

    static ShowImage(path, translate := false) {
        if (IsObject(this.imagePreview))
            this.imagePreview.Destroy()
        preview := this.imagePreview := ToolOcrPreview(translate, path)
        try {
            preview.BuildPanel()
        } catch as err {
            preview.Destroy()
            throw err
        }
    }

    Prepare() {
        previous := A_IsCritical
        Critical("On")
        try {
            ; 提示和边框出现前冻结桌面，初次拖动与后续调整使用同一张底图。
            try DllCall("dwmapi\DwmFlush")
            this.snapshot := Gdip_BitmapFromScreen()
            if (this.snapshot <= 0)
                throw Error(GetLang("未识别到文字"))
            ; 在隐藏窗口上一次提交整张底图，避免先铺满默认底色再绘制图片。
            surface := this.surface := Gui("-Caption +AlwaysOnTop +ToolWindow -DPIScale +E0x08080020")
            surface.OnEvent("Close", this.Cancel.Bind(this))
            area := this.area := ToolOcrSelection(surface.Hwnd, this)
            this.PaintSnapshot(this.snapshot)
            surface.Show("NA x" area.left " y" area.top " w" (area.right - area.left) " h" (area.bottom - area.top))
        } finally Critical(previous)
    }

    PaintSnapshot(snapshot) {
        area := this.area
        w := area.right - area.left, h := area.bottom - area.top
        dc := 0, bitmap := 0, old := 0
        try {
            dc := CreateCompatibleDC()
            bitmap := Gdip_CreateHBITMAPFromBitmap(snapshot)
            if (!dc || !bitmap)
                throw OSError()
            old := SelectObject(dc, bitmap)
            if (!old || !UpdateLayeredWindow(this.surface.Hwnd, dc, area.left, area.top, w, h))
                throw OSError()
        } finally {
            if (old)
                SelectObject(dc, old)
            if (bitmap)
                DeleteObject(bitmap)
            if (dc)
                DeleteDC(dc)
        }
    }

    Recapture(*) {
        if (this.imagePath != "")
            return this.Refresh()
        if (this.closed || this.area.IsDragging())
            return
        rect := this.area.Rect
        this.Refresh(rect[1], rect[2], rect[3], rect[4], true)
    }

    CaptureDesktop() {
        excluded := [], hidden := []
        try {
            ; 预览窗由 WPF 进程设置排除。同步查询后核对实际状态，兼容异步命令失败。
            preview := this.ui.wpfHwnd
            affinity := 0
            try {
                this.ui.Update("Window", "ExcludeFromCapture", "True")
                this.ui.Query("Recapture>ScreenOrigin")
                DllCall("GetWindowDisplayAffinity", "Ptr", preview, "UInt*", &affinity)
            }
            if (affinity != 0x11)
                this.HideForCapture(preview, hidden)
            windows := [this.surface.Hwnd]
            for grip in this.area.Windows
                windows.Push(grip.Hwnd)
            for hwnd in windows {
                ; 部分显示驱动无法排除分层底图，直接截图会再次读到旧画面。
                if DllCall("SetWindowDisplayAffinity", "Ptr", hwnd, "UInt", 0x11)
                    excluded.Push(hwnd)
                else
                    this.HideForCapture(hwnd, hidden)
            }
            DllCall("dwmapi\DwmFlush")
            snapshot := Gdip_BitmapFromScreen()
            if (snapshot <= 0)
                throw Error(GetLang("未识别到文字"))
            return snapshot
        } finally {
            try this.ui.Update("Window", "ExcludeFromCapture", "False")
            for hwnd in excluded
                try DllCall("SetWindowDisplayAffinity", "Ptr", hwnd, "UInt", 0)
            for hwnd in hidden
                try DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0,
                    "UInt", 0x57) ; 显示且保留位置、大小、层级和焦点
        }
    }

    HideForCapture(hwnd, hidden) {
        if DllCall("IsWindowVisible", "Ptr", hwnd) && DllCall("ShowWindow", "Ptr", hwnd, "Int", 0)
            hidden.Push(hwnd)
    }

    ReplaceSnapshot() {
        snapshot := this.CaptureDesktop()
        try this.PaintSnapshot(snapshot)
        catch as err {
            Gdip_DisposeImage(snapshot)
            throw err
        }
        Gdip_DisposeImage(this.snapshot)
        this.snapshot := snapshot
    }

    DrawSelection(x1, y1, x2, y2) {
        if (this.closed)
            return
        first := !this.area.Windows.Length
        this.area.Show(x1, y1, x2 - x1, y2 - y1, this.Refresh.Bind(this))
        ; 首次拖动时手柄不能成为自己的边缘吸附目标。
        if (first && ToolTextCapture.selecting) {
            for grip in this.area.Windows {
                grip.Opt("+E0x20")
                WinSetTransparent(255, grip.Hwnd)
            }
        }
    }

    Show(x1, y1, x2, y2) {
        previous := A_IsCritical
        Critical("On")
        try {
            if (!this.snapshot)
                this.Prepare()
            this.surface.Opt("-E0x20")
            this.DrawSelection(x1, y1, x2, y2)
            for grip in this.area.Windows
                grip.Opt("-E0x20")
            this.BuildPanel()
        } finally Critical(previous)
    }

    OnCaptureButton(x, y) {
        global MyMainWin
        try {
            ui := MyMainWin.ui
            button := this.translate ? "BtnTranslateShot" : "BtnTextShot"
            center := MonitorFloatScreenPoint(ui, button)
            origin := StrSplit(ui.Query(button ">ScreenOrigin"), ",")
            return IsObject(center) && origin.Length == 2 && Abs(x - center.x) < center.x - origin[1]
                && Abs(y - center.y) < center.y - origin[2]
        }
        return false
    }

    BuildPanel() {
        win := XAML_Generator("Window")
        win.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
        win.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
        win.Title(GetLang(this.titleKey)).WindowStyle("None").ResizeMode("NoResize")
            .AllowsTransparency("True").Background("Transparent").Topmost("True").ShowInTaskbar("False")
            .FontFamily(MainSoftData.FontType).FontSize(XAMLHost.FontSize()).Foreground("{DynamicResource TextMain}")
        if (this.imagePath != "") {
            win.Width(520).Height(360).WindowStartupLocation("CenterScreen")
            ; 文件选择器关闭后让主窗保持焦点，用户点击预览时再激活。
            if (this.translate)
                win.ShowActivated("False")
        } else {
            box := this.Placement(this.area.Rect*)
            scale := A_ScreenDPI / 96 * XAMLHost.GetUiScale()
            win.Width(Round(box.w / scale)).Height(Round(box.h / scale)).ShowActivated("False").WindowStartupLocation("Manual")
            win.Add("Window.Resources").Add("Point").SetProp("x:Key", "RmtPanelScreenPosition").X(box.x).Y(box.y)
        }
        ; 留出阴影绘制区，单独投影底板，避免文字随阴影一起栅格化。
        layer := win.Add("Grid").Margin(12)
        shadow := layer.Add("Border").Background("{DynamicResource BgColor}").CornerRadius(10).IsHitTestVisible("False")
        shadow.Add("Border.Effect").Add("DropShadowEffect").BlurRadius(12).ShadowDepth(2).Direction(270).Opacity(0.40).SetProp("Color", "Black")
        card := layer.Add("Border").Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}")
            .BorderThickness(1).CornerRadius(10)
        grid := card.Add("Grid").Rows("Auto", "*", "Auto")
        header := grid.Add("Border").Background("{DynamicResource FoldHeaderBg}").CornerRadius("9,9,0,0")
            .Padding("12,4,6,4").Add("Grid").Cols("*", "Auto")
        CmdEditorForm.IconButton(header, "Recapture", 0xE72C, "刷新").Grid_Column(1).FontSize(14)
        header.Add("Border").Name("DragArea").Background("Transparent").Opacity(0)
        head := header.Add("DockPanel").IsHitTestVisible("False").VerticalAlignment("Center")
        head.Add("TextBlock").Text(Chr(this.translate ? 0xF2B7 : this.imagePath != "" ? 0xE8B9 : 0xE7A8)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource TextLink}").FontSize(17).Width(25).VerticalAlignment("Center")
        head.Add("TextBlock").Text(GetLang(this.titleKey)).FontWeight("SemiBold").TextTrimming("CharacterEllipsis")
        previewBox := grid.Add("TextBox").Name("Preview").Grid_Row(1).Margin("12,8,12,0").Style("{StaticResource RmtMultiLineTextBox}")
            .IsReadOnly("True").AcceptsReturn("True").TextWrapping("Wrap").VerticalScrollBarVisibility("Auto")
            .VerticalContentAlignment("Top").HorizontalScrollBarVisibility("Disabled")
        previewBox.Text(GetLang("处理中…"))
        if (this.translate)
            previewBox.SetProp("AutomationProperties.Name", GetLang("翻译结果"))
        actions := grid.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,12,0,10")
        ok := actions.Add("Button").Name("Confirm").Content(GetLang("确定")).IsEnabled("False")
            .MinWidth(82).Height(32).Padding("12,0").Margin("0,0,16,0")
        ok.InjectResources(XamlFluentPrimaryButtonStyle())
        cancel := actions.Add("Button").Name("Cancel").Content(GetLang("关闭")).MinWidth(82).Height(32).Padding("12,0")
        cancel.InjectResources(XamlFluentButtonStyle())
        ; 面板自行置顶并由 Destroy 关闭，避免跨线程抬升整组底图窗口。
        ui := this.ui := XAMLHost(win.ToString())
        ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "PanelLoaded"))
        ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "Cancel"))
        ui.OnEvent("Cancel", "Click", XamlWin.BindCurrent(this, "Cancel"))
        ui.OnEvent("Recapture", "Click", XamlWin.BindCurrent(this, "Recapture"))
        ui.OnEvent("Confirm", "Click", XamlWin.BindCurrent(this, "Confirm"))
        XamlWin.QueueTheme(ui)
        ui.Show()
    }

    PanelLoaded(*) {
        ; 先让宿主完成首帧回执，再读取最新选区。
        SetTimer(this.FirstRefresh.Bind(this), -1)
        if (this.imagePath == "")
            this.Layout()
    }

    FirstRefresh() {
        if (this.closed || this.revision)
            return
        if (this.imagePath != "")
            this.Refresh()
        else if (this.area.IsDragging())
            SetTimer(this.FirstRefresh.Bind(this), -50)
        else
            this.Refresh(this.area.Rect*)
    }

    ocrChild := 0
    ocrTimer := 0
    ocrSignal := 0
    channel := 0

    Refresh(x1 := 0, y1 := 0, x2 := 0, y2 := 0, recapture := false) {
        previous := A_IsCritical
        Critical("On")
        try {
            if (this.closed || !this.ui.wpfHwnd)
                return
            version := ++this.revision
            this.StopTranslation()
            this.text := ""
            this.ui.BatchUpdate([{ControlName:"Preview", PropertyName:"Text", Value:GetLang("处理中…")},
                {ControlName:"Confirm", PropertyName:"IsEnabled", Value:"False"}])
            w := x2 - x1, h := y2 - y1
            if (this.imagePath == "") {
                if (recapture)
                    this.ReplaceSnapshot()
                else if (version > 1)
                    this.Layout()
            }
            ; 忙碌时取消旧请求，绝不覆盖正在识别的像素。空闲时复用模型。
            bytes := w * h * 4
            if (this.ocrTimer || (this.channel && this.channel.bytes < bytes))
                this.StopOcr()
            if (!this.ocrChild) {
                this.channel := PreviewOcrChannel(bytes)
                this.ocrSignal := DllCall("CreateEventW", "Ptr", 0, "Int", false, "Int", false, "Ptr", 0, "Ptr")
                if (!this.ocrSignal)
                    throw OSError()
                this.ocrChild := LaunchWorkerProcess("--preview-ocr " bytes, this.channel.hMap, this.ocrSignal)
            }
            if (this.imagePath == "")
                this.CopySelection(x1, y1, w, h)
            request := {path:this.imagePath, width:w, height:h}
            for key in PreviewOcrChannel.Settings
                request.%key% := MainSoftData.%key%
            this.channel.Send(PreviewOcrChannel.Request, JSON.stringify(request, 0))
            if (!DllCall("SetEvent", "Ptr", this.ocrSignal))
                throw OSError()
            this.ocrTimer := this.PollOcr.Bind(this, version, DllCall("GetTickCount64", "Int64") + 120000)
            SetTimer(this.ocrTimer, 30)
        } catch as err {
            this.StopOcr()
            this.DisplayResult(version, "", GetLang("识别失败：") err.Message)
        } finally Critical(previous)
    }

    CopySelection(x, y, w, h) {
        ; ImageLockModeRead | UserInputBuf 直接把选区写到共享内存。
        CreateRect(&rect, x - this.area.left, y - this.area.top, w, h)
        data := Buffer(16 + 2 * A_PtrSize, 0)
        NumPut("Int", w, "Int", h, "Int", w * 4, "Int", 0x26200A, "Ptr", this.channel.pixels, data)
        if DllCall("gdiplus\GdipBitmapLockBits", "Ptr", this.snapshot, "Ptr", rect, "UInt", 5,
            "Int", 0x26200A, "Ptr", data)
            throw Error(GetLang("未识别到文字"))
        Gdip_UnlockBits(this.snapshot, &data)
    }

    StopOcr() {
        if (this.ocrTimer)
            SetTimer(this.ocrTimer, 0)
        this.ocrTimer := 0
        if (this.ocrChild) {
            if (this.channel.State == PreviewOcrChannel.Request)
                DllCall("TerminateProcess", "Ptr", this.ocrChild.handle, "UInt", 1)
            else
                DllCall("SetEvent", "Ptr", this.ocrSignal)
            CloseHandle(this.ocrChild.handle)
            this.ocrChild := 0
        }
        if (this.ocrSignal)
            CloseHandle(this.ocrSignal)
        this.ocrSignal := 0
        this.channel := 0
    }

    PollOcr(version, deadline) {
        Critical("On")
        if (this.closed || version != this.revision || !this.ocrTimer)
            return
        state := this.channel.State
        if (state == PreviewOcrChannel.Request) {
            alive := DllCall("WaitForSingleObject", "Ptr", this.ocrChild.handle, "UInt", 0) == 258
            if (alive && DllCall("GetTickCount64", "Int64") < deadline)
                return
            this.StopOcr()
            this.DisplayResult(version, "", GetLang("识别失败：") (alive ? GetLang("请求超时") : GetLang("请求失败")))
            return
        }
        SetTimer(this.ocrTimer, 0)
        this.ocrTimer := 0
        result := this.channel.Read()
        if (state == PreviewOcrChannel.Failed) {
            this.DisplayResult(version, "", GetLang("识别失败：") result)
            return
        }
        if (Trim(result, " `t`r`n") == "")
            result := ""
        message := result != "" ? result : GetLang("未识别到文字")
        if (this.translate && result != "") {
            try {
                this.StartTranslation(version, result)
                return
            } catch as err {
                this.StopTranslation()
                result := ""
                message := ToolTranslationErrorMessage(err)
            }
        }
        this.DisplayResult(version, result, message)
    }

    translator := 0

    StartTranslation(version, text) {
        previous := A_IsCritical
        Critical("On")
        try {
            if (this.closed || version != this.revision)
                return
            defaults := TranslateCommand.WithDefaultTarget(TranslateData())
            this.translator := ToolTranslationWorker.Acquire()
            this.translator.Start(text, defaults.Target, defaults.TargetCustom, this.Translated.Bind(this, version))
        } finally Critical(previous)
    }

    Translated(version, result, partial, err) {
        if (this.closed || version != this.revision)
            return
        this.translator := 0
        if (IsObject(err)) {
            if (InStr(err.Message, TranslateCommand.MissingModelPrefix) == 1) {
                this.Cancel()
                Critical("Off")
                ToolShowTranslationError(err)
                return
            }
            this.DisplayResult(version, "", ToolTranslationErrorMessage(err))
            return
        }
        hint := partial ? GetLang("结果可能不完整") "`n`n" : ""
        this.DisplayResult(version, result, hint result)
    }

    StopTranslation() {
        if (this.translator)
            this.translator.Close()
        this.translator := 0
    }

    DisplayResult(version, result, message) {
        if (this.closed || version != this.revision)
            return
        this.text := result
        this.ui.BatchUpdate([{ControlName:"Preview", PropertyName:"Text", Value:message},
            {ControlName:"Confirm", PropertyName:"IsEnabled", Value:result != "" ? "True" : "False"}])
    }

    Layout(*) {
        if (this.closed || !this.ui.wpfHwnd || this.area.IsDragging())
            return
        box := this.Placement(this.area.Rect*)
        WinGetPos(&x, &y, &w, &h, this.ui.wpfHwnd)
        if (x != box.x || y != box.y || w != box.w || h != box.h)
            WinMove(box.x, box.y, box.w, box.h, this.ui.wpfHwnd)
    }

    Placement(x1, y1, x2, y2) {
        best := -1
        loop MonitorGetCount() {
            MonitorGet(A_Index, &l, &t, &r, &b)
            overlap := Max(0, Min(x2, r) - Max(x1, l)) * Max(0, Min(y2, b) - Max(y1, t))
            if (overlap > best)
                best := overlap, monitor := A_Index
        }
        MonitorGetWorkArea(monitor, &l, &t, &r, &b)
        scale := A_ScreenDPI / 96 * XAMLHost.GetUiScale()
        gap := Round(2 * scale)
        sw := x2 - x1, sh := y2 - y1
        ; 横向选区优先上下对齐宽度，纵向选区优先左右对齐高度。
        wide := sw >= sh * 1.6
        w := Min(r - l, Round(Max(264 * scale, Min(sw, (wide ? 680 : 420) * scale)) + 24 * scale))
        h := Min(b - t, Round(Max(158 * scale, Min(sh, (wide ? 300 : 480) * scale)) + 24 * scale))
        sides := wide ? ["bottom", "top", "right", "left"] : ["right", "left", "bottom", "top"]
        space := {right:r - x2 - gap, left:x1 - l - gap, bottom:b - y2 - gap, top:y1 - t - gap}
        best := 0
        for side in sides {
            horizontal := side == "bottom" || side == "top"
            width := horizontal ? w : Min(w, space.%side%)
            height := horizontal ? Min(h, space.%side%) : h
            if (width < 256 * scale || height < 166 * scale || width * height <= best)
                continue
            best := width * height
            x := side == "right" ? x2 + gap : side == "left" ? x1 - gap - width : (x1 + x2 - width) // 2
            y := side == "bottom" ? y2 + gap : side == "top" ? y1 - gap - height : (y1 + y2 - height) // 2
            box := {x:Max(l, Min(x, r - width)), y:Max(t, Min(y, b - height)), w:width, h:height}
        }
        ; 全屏时让出边角手柄，面板仍可从标题处拖开。
        return best ? box : {x:Max(l, r - w - gap), y:Max(t, b - h - gap), w:w, h:h}
    }

    Confirm(*) {
        if (this.closed || this.text == "" || (this.imagePath == "" && this.area.IsDragging()))
            return
        text := this.text
        if (!SetClipboard(text)) {
            RmtDialog.Info(GetLang("复制到剪贴板失败，请重试"), GetLang(this.titleKey))
            return
        }
        SetToolTextDisplay(text)
        this.Cancel()
    }

    Cancel(*) {
        if (this.closed)
            return
        if (this.imagePath != "")
            this.Destroy()
        else
            ToolTextCapture.Cancel()
    }

    Destroy() {
        this.closed := true
        this.StopOcr()
        this.StopTranslation()
        if (ToolOcrPreview.imagePreview == this)
            ToolOcrPreview.imagePreview := ""
        ui := this.ui
        this.ui := ""
        if (IsObject(ui))
            try ui.Update("Window", "Close", "")
        if (this.HasOwnProp("area")) {
            this.area.Hide()
            this.area.owner := ""
        }
        if (this.HasOwnProp("surface"))
            this.surface.Destroy()
        if (this.snapshot > 0) {
            Gdip_DisposeImage(this.snapshot)
            this.snapshot := 0
        }
    }
}

EffectiveScreenShotTool() {
    tool := RuntimeChoice.Key("ScreenShotType", MainSoftData.ScreenShotType)
    ; SC 是 64 位程序，直接导入新版 DPI 接口。仅当次回退，不改用户保存的选择。
    if (tool == "SC截图" && (!A_Is64bitOS || !DllCall("GetProcAddress",
        "Ptr", DllCall("GetModuleHandle", "Str", "user32.dll", "Ptr"), "AStr", "SetProcessDpiAwarenessContext", "Ptr")))
        return "RMT截图"
    if (tool == "微软截图" && VerCompare(A_OSVersion, "10.0.17134") < 0)
        return "RMT截图"
    return tool
}

OnToolScreenShot(*) {
    ToolTextCapture.Cancel()
    if !RunScreenCapture()
        TogSelectArea(true, OnToolScreenShotGetArea)
}

OnToolScreenShotGetArea(x1, y1, x2, y2) {
    width := Abs(x2 - x1), height := Abs(y2 - y1)
    if (width < 1 || height < 1)
        return
    pBitmap := Gdip_BitmapFromScreen(Min(x1, x2) "|" Min(y1, y2) "|" width "|" height)
    Gdip_SetBitmapToClipboard(pBitmap)
    Gdip_DisposeImage(pBitmap)
}

RunScreenCapture(callback := "") {
    tool := EffectiveScreenShotTool()
    if (tool == "RMT截图")
        return false
    command := "ms-screenclip:"
    if (tool == "SC截图") {
        scPath := RmtPaths.App("Plugins\ScreenCapture\ScreenCapture.exe")
        if !FileExist(scPath) {
            RMTLogUi("ScreenCapture", GetLang("截图组件缺失，请执行文件校验。"), RMT_LV_WARN)
            return false
        }
        tools := callback != "" ? "clipboard,close" : "rect,ellipse,arrow,number,line,text,mosaic,eraser,|,undo,redo,|,pin,clipboard,save,close"
        command := '"' scPath '" --tool:"' tools '"'
    }
    try {
        if (callback != "")
            SetClipboard("")
        Run(command)
    } catch as e {
        RMTLogUi("ScreenCapture", e.Message, RMT_LV_WARN)
        return false
    }
    ; 仅在外部工具启动成功后监听剪贴板，失败时由调用方使用内置框选。
    if (callback != "")
        SetTimer(callback, 500)
    return true
}

OnToolFreePaste(*) {
    MyFreePasteGui.ShowGui()
}

OnClickMutiThreadHelpBtn(*) {
    str1 := GetLang("设置宏执行线程数")
    str2 := GetLang("-1：动态多线程，默认常驻 2 个工作进程，按需扩容，空闲后回收")
    str3 := GetLang("0：单线程")
    str4 := GetLang("n：固定线程为指定n（推荐3~5）")
    str5 := GetLang("动态模式无固定数量上限，系统资源不足时暂停扩容。")

    str := Format("{}`n{}`n{}`n{}`n{}", str1, str2, str3, str4, str5)
    return str
}

OnClickModalSubGuiHelpBtn(*) {
    str1 := GetLang("开启后：打开指令编辑等子窗口时，会禁用主窗口，必须先关闭子窗口才能继续操作主窗口。")
    str2 := GetLang("关闭后：子窗口与主窗口可同时操作，方便对照主界面内容进行编辑。")
    str3 := GetLang("提示：默认开启，一般建议保持开启，避免误操作主窗口导致编辑内容丢失。")

    str := Format("{}`n{}`n{}", str1, str2, str3)
    return str
}

OnClickCheckForegroundHelpBtn(*) {
    str1 := GetLang("开启后：宏运行时会检查所属模块的目标窗口；若当前前台窗口不匹配，则终止该宏。")
    str2 := GetLang("关闭后：不校验前台窗口，宏按原逻辑继续执行。")
    str3 := GetLang("提示：模块目标窗口选择「所有窗口」时不限制窗口，也不会因前台窗口变化终止宏。")

    str := Format("{}`n{}`n{}", str1, str2, str3)
    return str
}

OnClickAdminStartHelpBtn(*) {
    str1 := GetLang("开启后：软件会以管理员身份启动。部分功能（如后台键鼠、部分游戏按键模拟等）需要管理员权限才能生效。")
    str2 := GetLang("若同时开启开机自启，自启时也会以管理员身份启动。")
    str3 := GetLang("重要：请不要自行通过「右键若梦兔 → 属性 → 兼容性 → 以管理员身份运行此程序」绑定管理员权限，这样会导致「开机自启」选项失效。如需管理员权限，请使用本选项。")

    str := Format("{}`n`n{}`n`n{}", str1, str2, str3)
    return str
}

OnClickKeyDownDownHelpBtn(*) {
    str1 := GetLang("当宏按键已经处于按下状态，再次触发按下指令时特别处理")
    str2 := GetLang("自动松开：再次按下前，先松开该按键（确保指令正常执行）")
    str3 := GetLang("忽略重复按下：保持按键之前的状态，忽略后续的按下指令")
    str4 := GetLang("允许重复按下：再次按下宏按键")
    str5 := GetLang("Tip1：按下时再次按下，真实键盘无法触发这个行为，这个行为通常是无效的")
    str6 := GetLang("Tip2：按下时再次按下，按键检测网站可能无法检测，但记事本中可以有效输出")

    str := Format("{}`n{}`n{}`n{}`n{}`n{}", str1, str2, str3, str4, str5, str6)
    return str
}

OnClickMacroStopHelpBtn(*) {
    str1 := GetLang("智能终止：优先以协作方式让宏自行退出，设 150ms 期限，逾期未退出则强制结束。")
    str2 := GetLang("强制终止：直接结束线程并创建新线程，不等待宏自行退出。")
    str3 := GetLang("提示：强制终止响应更快，但频繁结束、创建线程会消耗较多资源，建议保持智能终止。")

    str := Format("{}`n`n{}`n`n{}", str1, str2, str3)
    return str
}

OnClickAutoLoosenModifierHelpBtn(*) {
    str1 := GetLang("开启后：当触发键为「修饰键 + 普通键」（如 Ctrl + A）时，触发宏前会先松开修饰键，再执行宏逻辑。")
    str2 := GetLang("这样可避免修饰键仍被按住，导致宏里发送的按键变成组合键（例如本意发 A，实际变成 Ctrl+A）。")
    str3 := GetLang("关闭后：不自动松开修饰键，保持物理按键原样。")
    str4 := GetLang("提示：触发键以 ~ 开头（穿透）时，不会自动松开修饰键。")

    str := Format("{}`n{}`n{}`n{}", str1, str2, str3, str4)
    return str
}

OnClickContinuousTriggerHelpBtn(*) {
    str1 := GetLang("开启后：按下、开关、长按类型在按住触发键期间可以连续触发。")
    str2 := GetLang("关闭后：按下、开关、长按类型必须先松开触发键，才能再次触发。")
    str3 := GetLang("提示：松开、松止、双击类型不受此选项影响。")

    str := Format("{}`n{}`n{}", str1, str2, str3)
    return str
}

OnClickSharedCopyHelpBtn(*) {
    str1 := GetLang("开启后：逻辑树编辑器右键菜单会在「复制」下方新增「共享复制」条目。")
    str2 := GetLang("共享复制会原样复制指令文本（不重新分配内部序列号）")
    str3 := GetLang("指令修改，相同序列号的指令会同步修改内容")

    str := Format("{}`n{}`n{}", str1, str2, str3)
    RmtDialog.Info(str, GetLang("共享复制说明"))
}

OnClickFileCheckHelpBtn(*) {
    return GetLang("检查资源完整性，联网补齐缺失文件。")
}

OnClickMacroJoyTypeHelpBtn(*) {
    str1 := GetLang("选择驱动及虚拟手柄类型（Xbox 360 / DS4 / PS5），用于宏的手柄输出。")
    str2 := GetLang("仅影响实际模拟输出，不影响界面按键名称的显示（显示请使用「手柄映射」）。")

    str := Format("{}`n{}`n{}", str1, str2, RmtJoyDriverHelp())
    return str
}

OnClickTriggerJoyTypeHelpBtn(*) {
    return GetLang("手柄映射：触发键、按键指令、按键检测、手柄检测等所有手柄按键名称的显示统一使用此映射。")
}

HideMainWindowOnExit(*) {
    global RmtTrayReady, A_IconHidden
    RmtTrayReady := false
    try SetTimer(RevealStartupTray, 0)
    try A_IconHidden := true
    ; 退出清理（落盘 / 停语音 / 回收 Worker）会阻塞消息循环几百毫秒到一两秒。先把本进程
    ; 所有 XAML 窗口藏掉，否则清理期间窗口还挂在屏幕上，看着就是「点了退出不关」。
    ; 不只藏主窗口：设置、编辑器、日志中心这些也是顶层窗口，只藏主窗它们照样留在前台。
    ; 用 ShowWindowAsync 而不是 WinHide：同步 ShowWindow 在对端 UI 线程忙时会把本线程一起挂住。
    try {
        if (IsObject(XAMLHost._instances)) {
            for , host in XAMLHost._instances {
                if (!IsObject(host) || !host.HasProp("wpfHwnd") || !host.wpfHwnd)
                    continue
                if (!DllCall("user32\IsWindow", "Ptr", host.wpfHwnd, "Int"))
                    continue
                DllCall("user32\ShowWindowAsync", "Ptr", host.wpfHwnd, "Int", 0) ; SW_HIDE
            }
        }
    }
    ; 宿主未登记时的兜底：走主窗口适配器
    try {
        if (IsSet(MainSoftData) && IsObject(MainSoftData) && IsObject(MainSoftData.MyGui)) {
            hwnd := MainSoftData.MyGui.Hwnd
            if (hwnd)
                DllCall("user32\ShowWindowAsync", "Ptr", hwnd, "Int", 0) ; SW_HIDE
        }
    }
}

OnExitSoft(*) {
    global MyPToken, MyChineseOcr, MyEnglishOcr, MyUIMacroGui, MyWorkPool, MyVoiceEngine
    global MainSoftData, MySoftData, SettingFile, SettingSection, MyMainWin
    started := A_TickCount
    ; 先记录监视器布局与开关，后续窗口关闭回调不应覆盖退出前状态。
    MyVarListenGui._exiting := true
    MyCMDTipGui._exiting := true
    ; 整套设置已切换时，退出不能再把旧实例的偏好写入新设置。
    if !RmtSettingsHistory.TreeReplaced {
        try SaveCurWinPos()
        try MyVarListenGui.SaveGeometry()
        try MyCMDTipGui.SaveGeometry()
        try CfgWrite(MainSoftData.IsOpenListenVar, SettingFile, SettingSection, "IsOpenListenVar")
        try CfgWrite(MySoftData.CMDTip, SettingFile, SettingSection, "CMDTip")
    }

    ; 退出清理会阻塞消息循环。先卸载全局鼠标钩子，避免系统等待手势回调。
    try GestureTriggers.Shutdown()

    ; 零、配置落盘。写入是「改内存 + 延迟落盘」，进程退出前不刷就丢最后那段改动。
    ; 放在最前面：后面的清理可能提前结束进程（强杀 Worker / 卸载 DLL）。
    if !RmtSettingsHistory.TreeReplaced
        try CfgWrite(MySoftData.MacroTotalCount, SettingFile, SettingSection, "MacroTotalCount")
    try CfgFlushAll()
    try UIMacroSchema.FlushStore()

    try ReleaseReplaceKeys()
    if (IsSet(MyMainWin) && IsObject(MyMainWin)) {
        try MyMainWin.HideSideDebugTools()
        try MyMainWin._AiPersistAllTabs()
    }

    savedAt := A_TickCount
    try AiAssist.CancelChat()
    try AiLocalModels.Stop()
    aiAt := A_TickCount

    ; 先关闭流式识别与预热线程；仅停止关键词引擎不会回收它们。
    try ShutdownSttEngine()
    try ShutdownTranslationCore()

    ; ② 语音引擎先停：VoiceDll 的采集/识别线程若在进程退出时仍在运行，
    ;    DLL 卸载与线程执行竞态是 0xc0000409 崩溃的头号嫌疑，退出前必须 join 停线程。
    try {
        if (IsSet(MyVoiceEngine) && IsObject(MyVoiceEngine))
            MyVoiceEngine.Stop()
    } catch as e {
        RMTLogSys(RMT_LV_WARN, "Exit", "语音引擎停止失败: " (e.HasProp("Message") ? e.Message : ""))
    }

    voiceAt := A_TickCount
    try PetChat.Close()
    try PeripheralHost.Stop()
    try PetHost.Stop()
    catch as e {
        RMTLogSys(RMT_LV_WARN, "Exit", "PetHost 停止失败: " (e.HasProp("Message") ? e.Message : ""))
    }

    ; ③ 停止本进程的 MCP DLL 会话，丢弃排队请求及旧响应。
    try CloseRmtMcps()
    catch as e {
        RMTLogSys(RMT_LV_WARN, "Exit", "关闭 RMTMcps 失败: " (e.HasProp("Message") ? e.Message : ""))
    }

    poolStart := A_TickCount
    if (MyWorkPool != "") {
        try MyWorkPool.Clear()
        catch as e {
            RMTLogSys(RMT_LV_WARN, "Exit", "WorkPool.Clear 失败: " (e.HasProp("Message") ? e.Message : ""))
        }
        MyWorkPool := ""
    }
    poolEnd := A_TickCount
    ; ④ 各项清理各自 try：任一失败（如 gdiplus 已卸载抛错）都不中断后续清理
    try Gdip_Shutdown(MyPToken)
    catch as e {
        RMTLogSys(RMT_LV_WARN, "Exit", "Gdip_Shutdown 失败: " (e.HasProp("Message") ? e.Message : ""))
    }
    try {
        MyChineseOcr := ""
        MyEnglishOcr := ""
    } catch as e {
        try RMTLogDiag("退出", "释放 OCR 对象失败: " e.Message)
    }
    try CleanupAllMacroStates()
    catch as e {
        RMTLogSys(RMT_LV_WARN, "Exit", "CleanupAllMacroStates 失败: " (e.HasProp("Message") ? e.Message : ""))
    }

    if (IsSet(MyUIMacroGui) && MyUIMacroGui != "") {
        try MyUIMacroGui.StopMonitor()
        catch as e {
            RMTLogSys(RMT_LV_WARN, "Exit", "UIMacro.StopMonitor 失败: " (e.HasProp("Message") ? e.Message : ""))
        }
    }
    try ViiperGamepad.Close()
    try ViiperInput.Close()
    try RmtViiperSetup.StopForSession()
    try CfgFlushAll()
    finished := A_TickCount
    if (finished - started >= 300)
        try RMTLogDiag("退出", Format("主清理耗时 {1} ms，保存 {2}，AI {3}，语音与翻译 {4}，桌宠与 MCP {5}，Worker {6}，其他 {7}"
            , finished - started, savedAt - started, aiAt - savedAt, voiceAt - aiAt
            , poolStart - voiceAt, poolEnd - poolStart, finished - poolEnd), RMT_LV_INFO)
}

; 停止本进程中的 MCP DLL 会话，丢弃排队请求和响应。
CloseRmtMcps() {
    AiMcp.Stop()
}

; 字串和语音都是单次事件：轮盘切换显示，浮窗切换面板。
TriggerFoldPanel(tableID, foldID, source, *) {
    if (!CanTriggerFoldPanel(tableID, foldID, source))
        return false
    tableItem := GetTableByID(tableID)
    index := GetFoldIndexInTable(tableItem, foldID)
    switch GetFoldKind(tableItem.GetFold(foldID), tableItem) {
        case "Wheel":
            OpenMenuWheel(GetModuleIndexByKind(tableItem, foldID, "Wheel"), true, tableItem.ID)
        case "Panel":
            UIMacroGui.ForTable(tableItem, true).TogglePanel(index)
        default:
            return false
    }
    return true
}

CanTriggerFoldPanel(tableID, foldID, source, *) {
    if (A_IsSuspended || MainSoftData.IsPause)
        return false
    tableItem := GetTableByID(tableID)
    fold := tableItem ? tableItem.GetFold(foldID) : ""
    if (!fold || fold.ForbidState || GetFoldTriggerSource(fold) != source || !CheckFrontWindowActive(fold.FrontInfo))
        return false
    return !!GetFoldIndexInTable(tableItem, foldID)
}

BindFoldStringHotkeys() {
    global BoundFoldHotstrings
    static conditions := Map()
    if (!IsSet(BoundFoldHotstrings))
        BoundFoldHotstrings := []
    for tableItem in MySoftData.TableInfo {
        for fold in tableItem.Folds {
            if (!FoldIsModuleKeyKind(fold, tableItem))
                continue
            if (fold.ForbidState || GetFoldTriggerSource(fold) != "String" || fold.StringTK == "")
                continue
            identity := tableItem.ID "|" fold.ID
            if (!conditions.Has(identity))
                conditions[identity] := CanTriggerFoldPanel.Bind(tableItem.ID, fold.ID, "String")
            condition := conditions[identity]
            try {
                HotIf(condition)
                Hotstring(fold.StringTK, TriggerFoldPanel.Bind(tableItem.ID, fold.ID, "String"), "On")
                BoundFoldHotstrings.Push({Key: fold.StringTK, Condition: condition})
            } catch as e {
                RMTLogSys(RMT_LV_WARN, "Hotkey", "注册模块字串失败: " fold.ID "｜" e.Message)
            } finally {
                HotIf()
            }
        }
    }
}

BindWheelModuleHotkeys() {
    BindModuleHotkeysByKind("Wheel")
}

; 浮窗宏模块级触发键：走 TriggerKeyMap 统一分发（与轮盘宏一致）
; 不可单独 Hotkey→TogglePanel：与键鼠触发的宏共用同一键时会被 BindMacroItemHotkeys 覆盖，
; 且旧逻辑在 TriggerKeyInfo 里误把 targetKind=3 当成轮盘宏打开轮盘。
BindPanelModuleHotkeys() {
    BindModuleHotkeysByKind("Panel")
}

; 按模块种类注册模块级触发键。种类取代原先「按表 Symbol 找表」的入口，
; 同一张表里可以同时存在轮盘模块与浮窗模块。
BindModuleHotkeysByKind(kind) {
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for index, fold in tableItem.Folds {
            if (GetFoldKind(fold, tableItem) != kind)
                continue
            if (fold.ForbidState || fold.TK == "" || !FoldUsesKeyTrigger(fold))
                continue

            oriKey := ParseTriggerKeySlot(fold.TK)
            isCombo := IsComboKey(oriKey)
            key := isCombo ? oriKey : ("$*" oriKey)
            actionArr := GetBindMacroAction(oriKey)
            isJoyKey := RegExMatch(oriKey, "Joy")
            frontInfo := fold.FrontInfo
            realFrontStr := GetParamsWinInfoStr(frontInfo)

            if (isJoyKey) {
                MyJoyMacro.AddMacro(oriKey, actionArr[1], frontInfo, actionArr[2])
            }
            else {
                try {
                    ; 必须显式传 "On"：变体被先 "Off" 过、Hotkey(k,"") 又删不掉，不传就一直禁用。
                    if (actionArr[1] != "") {
                        MacroHotkeyFilter.Bind(key, actionArr[1], frontInfo, realFrontStr)
                    }

                    if (actionArr[2] != "" && !isCombo && !IsPulseTriggerKey(oriKey)) {
                        MacroHotkeyFilter.Bind(key " up", actionArr[2], frontInfo, realFrontStr)
                    }

                    ; 顺序触发（默认无序）：注册反向组合键；勾选顺序时不注册
                    if (isCombo && !fold.UnorderedTrigger) {
                        reversedKey := GetReversedComboKey(oriKey)
                        if (reversedKey != "") {
                            try {
                                MacroHotkeyFilter.Bind(reversedKey, actionArr[1], frontInfo, realFrontStr)
                            }
                            catch as e {
                            }
                        }
                    }
                }
                catch as e {
                    RMTLogSys(RMT_LV_WARN, "Hotkey", "注册触发键失败: " oriKey " → " key "｜" (e.HasProp("Message") ? e.Message : ""))
                }
            }
        }
    }
}

; 手柄宏映射重置：必须在「所有」Bind* 之前统一清一次。
; 原先写在 BindMacroItemHotkeys 内部，会把 BindWheelModuleHotkeys 刚注册的手柄轮盘宏一起清掉。
ResetJoyMacroMaps() {
    MyJoyMacro.MacroMap := Map()
    MyJoyMacro.ComboMacroMap := Map()
    ; 同步清空边缘触发状态，避免旧宏残留 prev=1 导致重绑后首个按键边沿丢失
    MyJoyMacro.prevXboxState := Map()
    if (MyJoyMacro.HasProp("diActive"))
        MyJoyMacro.diActive := Map()
}

BindMacroItemHotkeys() {
    global ViGJoy, CurViGJoyType
    tableIndex := 0
    registerMsg := "=== Registered Hotkeys ===`n"

    ; 预计算缓存Map（避免重复的字符串处理和正则匹配）
    keyCache := Map()

    loop MySoftData.TableInfo.Length {
        tableItem := MySoftData.TableInfo[A_Index]
        tableIndex := A_Index
        ; 条目级绑定只跳过「按键替换模块」：替换由 OnReplaceDownKey 负责，走独立通道。
        ; 轮盘/浮窗模块的条目没有触发键，下面的 item.TK == "" 判定自然会跳过。
        if (IsStaticTable(tableItem))
            continue

        for index, item in tableItem.Items {
            symbol := GetMacroTriggerSymbol(tableItem, item)
            if (symbol != "Normal" && symbol != "String" && symbol != "SubMacro" && symbol != "Replace")
                continue
            ; 优化：一次调用获取所有Fold信息（避免重复遍历Folds）
            foldData := GetItemFoldData(tableItem, index)
            if (foldData.forbidState)
                continue

            if (item.TK == "" || item.Forbid)
                continue

            if (item.Macro == "")
                continue

            ; 热重载新增手柄替换时提前创建设备，避免等首次按下才连接而丢失首个报告。
            if (foldData.kind == "Replace" && ReplaceKeysUseJoy(item.Macro)) {
                MySoftData.HasJoyMacro := true
                wantJoyType := RmtJoyOutputLabel(MainSoftData.JoyType)
                if (!IsSet(ViGJoy) || !IsObject(ViGJoy) || CurViGJoyType != wantJoyType)
                    InitViGEmPlugin()
            }

            rawKey := ParseTriggerKeySlot(item.TK, &kbSlot)
            if (kbSlot > 0)
                continue

            ; 使用缓存避免重复计算
            cacheKey := rawKey "|" tableIndex "|" index
            if (!keyCache.Has(cacheKey)) {
                cacheData := {
                    isCombo: IsComboKey(rawKey),
                    isJoy: !!RegExMatch(rawKey, "Joy"),
                    isHotstring: SubStr(rawKey, 1, 1) == ":",
                    firstChar: SubStr(rawKey, 1, 1),
                    keyPrefix: (SubStr(rawKey, 1, 1) == "~" || !IsComboKey(rawKey)) ? "$*" : "",
                    frontInfo: foldData.frontInfo,
                    realFrontStr: ""
                }

                if (cacheData.frontInfo != "")
                    cacheData.realFrontStr := GetParamsWinInfoStr(cacheData.frontInfo)

                keyCache.Set(cacheKey, cacheData)
            }
            cache := keyCache[cacheKey]

            key := cache.isCombo ? rawKey : cache.keyPrefix rawKey
            actionArr := GetMacroAction(tableIndex, index)

            registerMsg .= "rawKey: '" rawKey "' → key: '" key "' (isCombo=" cache.isCombo ")`n"

            if (cache.isJoy) {
                MyJoyMacro.AddMacro(rawKey, actionArr[1], cache.frontInfo, actionArr[2])
            }
            else if (cache.isHotstring) {
                if IsMouseWindowBinding(cache.frontInfo)
                    HotIf(WindowBindingMouseActive)
                else if (cache.realFrontStr != "")
                    HotIfWinActive(cache.realFrontStr)
                try Hotstring(rawKey, actionArr[1])
                finally HotIf()
            }
            else {
                try {
                    if (actionArr[1] != "") {
                        MacroHotkeyFilter.Bind(key, actionArr[1], cache.frontInfo, cache.realFrontStr)
                    }

                    ; 滚轮/亮度键没有「松开」事件，注册 up 会抛非法热键并中断后续注册
                    if (actionArr[2] != "" && !cache.isCombo && !IsPulseTriggerKey(rawKey)) {
                        MacroHotkeyFilter.Bind(key " up", actionArr[2], cache.frontInfo, cache.realFrontStr)
                    }

                    ; 顺序触发（默认无序）：注册反向组合键；勾选顺序时不注册
                    if (cache.isCombo && !item.UnorderedTrigger) {
                        reversedKey := GetReversedComboKey(rawKey)
                        if (reversedKey != "") {
                            try {
                                MacroHotkeyFilter.Bind(reversedKey, actionArr[1], cache.frontInfo, cache.realFrontStr)
                                registerMsg .= "  ↩ Reversed: '" reversedKey "'`n"
                            }
                            catch as e {
                                registerMsg .= "  ❌ Unordered Failed: " e.Message "`n"
                            }
                        }
                    }
                }
                catch as e {
                    registerMsg .= "❌ Failed: " e.Message "`n"
                    RMTLogSys(RMT_LV_WARN, "Hotkey", "注册宏触发键失败: " rawKey " → " key "｜" (e.HasProp("Message") ? e.Message : ""))
                }
            }
        }
    }
}

InitTriggerKeyMap() {
    ; 重建前先停掉旧对象的组合键松开轮询，避免孤儿定时器留在后台
    if (IsObject(MySoftData.TriggerKeyMap)) {
        for key, data in MySoftData.TriggerKeyMap {
            try data.StopReleaseWatch()
            try data.ReleaseLoosenStopPress()
        }
    }
    if (MySoftData.HasProp("KbTriggerKeyMap") && IsObject(MySoftData.KbTriggerKeyMap)) {
        for key, data in MySoftData.KbTriggerKeyMap {
            try data.StopReleaseWatch()
            try data.ReleaseLoosenStopPress()
        }
    }
    MySoftData.TriggerKeyMap := Map()
    MySoftData.KbTriggerKeyMap := Map()
    ; 条目触发来源可跨宏表切换，与 BindMacroItemHotkeys 使用相同的遍历范围。
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for index, item in tableItem.Items {
            if (GetMacroTriggerSymbol(tableItem, item) != "Normal")
                continue
            if (GetItemFoldForbidState(tableItem, index))
                continue

            if (item.TK == "" || item.Forbid)
                continue

            if (item.Macro == "")
                continue

            rawTK := ParseTriggerKeySlot(item.TK, &kbSlot)
            if (kbSlot > 0)
                KeyboardSlotManager.Instance()
            key := LTrim(rawTK, "~")
            key := StrLower(key)
            targetMap := (kbSlot > 0) ? MySoftData.KbTriggerKeyMap : MySoftData.TriggerKeyMap
            mapKey := (kbSlot > 0) ? (kbSlot ":" key) : key
            if (!targetMap.Has(mapKey)) {
                targetMap[mapKey] := TriggerKeyData(key)
            }
            info := TriggerKeyInfo()
            info.targetKind := "条目宏"
            info.tableID := tableItem.ID
            info.itemID := item.ID
            targetMap[mapKey].AddData(info)

            ; 顺序触发（默认无序）：将反向组合键也加入映射；勾选顺序时不加
            if (!item.UnorderedTrigger) {
                reversedRaw := GetReversedComboKey(rawTK)
                if (reversedRaw != "") {
                    reversedKey := LTrim(reversedRaw, "~")
                    reversedKey := StrLower(reversedKey)
                    reversedMapKey := (kbSlot > 0) ? (kbSlot ":" reversedKey) : reversedKey
                    if (!targetMap.Has(reversedMapKey)) {
                        targetMap[reversedMapKey] := targetMap[mapKey]
                    }
                }
            }
        }
    }

    ; 模块级触发键（轮盘呼出 / 浮窗切换）：按模块种类登记，不再按表 Symbol
    for tableItem in MySoftData.TableInfo {
        if (IsStaticTable(tableItem))
            continue
        for index, fold in tableItem.Folds {
            kind := GetFoldKind(fold, tableItem)
            targetKind := kind == "Wheel" ? "菜单模块" : (kind == "Panel" ? "界面模块" : "")
            if (targetKind == "")
                continue
            if (fold.ForbidState || fold.TK == "" || !FoldUsesKeyTrigger(fold))
                continue
            rawTK := ParseTriggerKeySlot(fold.TK, &kbSlot)
            if (kbSlot > 0)
                KeyboardSlotManager.Instance()
            key := LTrim(rawTK, "~")
            key := StrLower(key)
            targetMap := (kbSlot > 0) ? MySoftData.KbTriggerKeyMap : MySoftData.TriggerKeyMap
            mapKey := (kbSlot > 0) ? (kbSlot ":" key) : key
            if (!targetMap.Has(mapKey)) {
                targetMap[mapKey] := TriggerKeyData(key)
            }
            info := TriggerKeyInfo()
            info.tableID := tableItem.ID
            info.targetKind := targetKind
            info.foldID := fold.ID
            targetMap[mapKey].AddData(info)

            ; 顺序触发（默认无序）：将反向组合键也加入映射；勾选顺序时不加
            if (!fold.UnorderedTrigger) {
                reversedRaw := GetReversedComboKey(rawTK)
                if (reversedRaw != "") {
                    reversedKey := LTrim(reversedRaw, "~")
                    reversedKey := StrLower(reversedKey)
                    reversedMapKey := (kbSlot > 0) ? (kbSlot ":" reversedKey) : reversedKey
                    if (!targetMap.Has(reversedMapKey)) {
                        targetMap[reversedMapKey] := targetMap[mapKey]
                    }
                }
            }
        }
    }
}

GetMacroAction(tableIndex, index) {
    tableItem := MySoftData.TableInfo[tableIndex]
    item := GetItemByIndex(tableItem, index)
    if (!item || item.ID == "")
        return ["", ""]
    ; 替换按所属模块种类判定：同表内的替换模块仍需走替换通道
    if (GetFoldKind(tableItem.GetFold(item.FoldID), tableItem) == "Replace") {
        return [OnReplaceDownKey.Bind(tableItem.ID, item.ID), OnReplaceUpKey.Bind(tableItem.ID, item.ID)]
    }
    tableSymbol := GetMacroTriggerSymbol(tableItem, tableItem.Items[index])
    actionDown := ""
    actionUp := ""

    if (tableSymbol == "Normal") {
        ; 绑条目 ID，不绑行号。删除或上下移动后，旧热键在重绑完成前仍可能触发。
        actionDown := OnTriggerKeyDown.Bind(tableItem.ID, item.ID)
        actionUp := OnTriggerKeyUp.Bind(tableItem.ID, item.ID)
    }
    else if (tableSymbol == "String") {
        ; §17 表身份已 ID 化（670460e8 重构）：TriggerMacroHandler 首参须为表对象/ID，
        ; 绑定对象而非数字索引，否则 GetTableByID("3") 解析失败 → 字符串宏触发键/热串永不触发
        actionDown := TriggerMacroHandler.Bind(tableItem.ID, item.ID)
    }
    else if (tableSymbol == "Replace") {
        actionDown := OnReplaceDownKey.Bind(tableItem.ID, item.ID)
        actionUp := OnReplaceUpKey.Bind(tableItem.ID, item.ID)
    }
    return [actionDown, actionUp]
}

ParseTriggerKeySlot(tk, &slot := 0) {
    slot := 0
    if (RegExMatch(tk, "^\[KB(\d+)\](.*)$", &m)) {
        slot := Integer(m[1])
        return m[2]
    }
    return tk
}

OnTriggerKeyDown(tableID, itemID, *) {
    resolved := ResolveMacroItem(tableID, itemID)
    if (!resolved)
        return
    rawTK := ParseTriggerKeySlot(resolved.Item.TK, &kbSlot)
    if (kbSlot > 0 && !KeyboardSlotManager.Instance().MatchesTriggerSlot(kbSlot))
        return
    key := StrLower(LTrim(rawTK, "~"))
    if (!MySoftData.TriggerKeyMap.Has(key))
        return

    Data := MySoftData.TriggerKeyMap[key]
    Data.OnTriggerKeyDown()
}

OnTriggerKeyUp(tableID, itemID, *) {
    resolved := ResolveMacroItem(tableID, itemID)
    if (!resolved)
        return
    rawTK := ParseTriggerKeySlot(resolved.Item.TK, &kbSlot)
    if (kbSlot > 0 && !KeyboardSlotManager.Instance().MatchesTriggerSlot(kbSlot))
        return
    key := StrLower(LTrim(rawTK, "~"))
    if (!MySoftData.TriggerKeyMap.Has(key))
        return

    Data := MySoftData.TriggerKeyMap[key]
    Data.OnTriggerKeyUp()
}

GetBindMacroAction(key) {
    actionDown := OnBindKeyDown.Bind(key)
    actionUp := OnBindKeyUp.Bind(key)
    return [actionDown, actionUp]
}

; 热键注册成功但 TriggerKeyMap 里没这个键 → 回调直接 return，表现为「触发键没反应」。每键只记一次。
LogUnboundTriggerKey(key) {
    static warned := Map()
    if (warned.Has(key))
        return
    warned[key] := true
    RMTLogSys(RMT_LV_WARN, "Hotkey", "触发键回调找不到映射（重绑未覆盖该键）: " key)
}

OnBindKeyDown(key, *) {
    key := LTrim(key, "~")
    key := StrLower(key)
    if (!MySoftData.TriggerKeyMap.Has(key)) {
        LogUnboundTriggerKey(key)
        return
    }

    if (MainSoftData.SelectAreaAction != "")
        return

    Data := MySoftData.TriggerKeyMap[key]
    Data.OnTriggerKeyDown()
}

OnBindKeyUp(key, *) {
    key := LTrim(key, "~")
    key := StrLower(key)
    if (!MySoftData.TriggerKeyMap.Has(key))
        return

    Data := MySoftData.TriggerKeyMap[key]
    Data.OnTriggerKeyUp()
}

; 开关触发：表身份=TableItem 对象
OnToggleTriggerMacro(tableItem, itemIndex, source := "") {
    if (MainSoftData.IsSuspend)
        return
    if (!IsObject(tableItem))
        tableItem := GetTableByID(String(tableItem))
    if (!tableItem)
        return
    if (IsObject(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, itemIndex.ID)
    }
    item := GetItemByIndex(tableItem, itemIndex)
    if (!item || item.HasOwnProp("Stopping"))
        return
    macro := item.Macro
    tableID := tableItem.ID
    itemID := item.ID

    isStopping := WorkPoolEnabled() ? (item.ColorState == 1 || item.ColorState == 2) : item.ToggleState
    if (!isStopping)
        FeedbackDiagnostics.Macro(tableItem, itemIndex, "触发", source)
    else
        FeedbackDiagnostics.Macro(tableItem, itemIndex, "停止", source)
    if (WorkPoolEnabled()) {
        SetTableItemState(tableItem, itemIndex, 1)
        MyWorkPool.PrepareItemRun(tableID, itemID)
        GraphPoolLog("宏触发", Format("tab={1} item={2} 来源=开关", tableID, itemID))
        cmd := EncodeBatch(EncodeCommand("TR", tableID, itemID))
        item.IsWorkIndex := true
        if (!MyWorkPool.Submit(cmd, tableID, itemID)) {
            item.IsWorkIndex := 0
            item.ToggleState := false
            SetTableItemState(tableItem, itemIndex, 3)
        }
        return
    }

    isTrigger := item.ToggleState
    if (!isTrigger) {
        item.ToggleState := true
        SetTableItemState(tableItem, itemIndex, 1)
        action := RunMacroTrigger.Bind(tableItem, macro, itemIndex)
        item.ToggleAction := action
        SetTimer(action, -1)
    }
    else {
        action := item.ToggleAction
        if (action == "")
            return

        KillTableItemMacro(tableItem, itemIndex)
        SetTableItemState(tableItem, itemIndex, 3)
        SetTimer(action, 0)
    }
}

; 触发宏入口：表身份=TableItem 对象（位置不代表身份）
TriggerMacroHandler(tableItem, itemIndex, source := "", *) => StartTriggeredMacro(tableItem, itemIndex, 0, 0, source)

StartTriggeredMacro(tableItem, itemIndex, press := 0, trigger := 0, source := "") {
    if (MainSoftData.IsSuspend)
        return
    if (!IsObject(tableItem))
        tableItem := GetTableByID(String(tableItem))
    if (!tableItem)
        return
    if (IsObject(itemIndex)) {
        itemIndex := GetItemIndexInTable(tableItem, itemIndex.ID)
    } else if (!IsNumber(itemIndex)) {
        ; 字符串 ItemID（跨模块 ID 引用）
        itemIndex := GetItemIndexInTable(tableItem, String(itemIndex))
    }
    item := GetItemByIndex(tableItem, itemIndex)
    if (!item || item.HasOwnProp("Stopping"))
        return
    ; §17 统一禁用门控（条目禁用 Forbid / 所属模块禁用 fold.ForbidState → 任何触发来源均不执行）：
    ; 热重载（保存选「否」）后旧热键/定时器排程里的残留条目仍会到达此入口，
    ; 在这里统一拦截后禁用立即生效；覆盖 String 表直绑热键、定时宏、Worker 分支触发、子宏「触发」等路径
    ; Forbid 用 ParseBoolInt 归一（防旧配置遗留字符串 "0" 被当 truthy）
    if (ParseBoolInt(item.Forbid) || GetItemFoldForbidState(tableItem, itemIndex))
        return
    ; 轮盘/浮窗条目的「同一条目同一时刻只跑一份」按模块种类判定，不再看表 Symbol
    if (FoldKindUsesModuleKey(GetItemFoldData(tableItem, itemIndex).kind) && (item.ColorState == 1 || item.ColorState == 2))
        return
    macro := item.Macro
    tableID := tableItem.ID
    itemID := item.ID
    usesWorker := WorkPoolEnabled()
    previousCritical := A_IsCritical
    if (press)
        Critical("On")
    try {
        if ((press && press.released) || (usesWorker && MyWorkPool.HasItemWork(tableID, itemID)))
            return

        FeedbackDiagnostics.Macro(tableItem, itemIndex, "触发", source)
        ; 松开只认这次成功发起的运行。其他来源重新启动同一条宏时会替换这个身份。
        item.LoosenStopRun := press
        if (press)
            press.actions[trigger] := true
        SetTableItemState(tableItem, itemIndex, 1)
        if (usesWorker) {
            if (item.IsWorkIndex)
                GraphPoolLog("宏触发恢复", Format("tab={1} item={2} 清理上次残留", tableID, itemID))
            MyWorkPool.PrepareItemRun(tableID, itemID)
            GraphPoolLog("宏触发", Format("tab={1} item={2}", tableID, itemID))
            ; 自定义界面可直接编辑内存里的宏参数，Worker 要执行点击时的内容。
            cmd := EncodeBatch(GetItemFoldData(tableItem, itemIndex).kind == "Panel"
                ? EncodeCommand("TR", tableID, itemID, "", macro)
                : EncodeCommand("TR", tableID, itemID))
            item.IsWorkIndex := true
            if (!MyWorkPool.Submit(cmd, tableID, itemID)) {
                item.IsWorkIndex := 0
                item.LoosenStopRun := 0
                if (press && press.actions.Has(trigger))
                    press.actions.Delete(trigger)
                SetTableItemState(tableItem, itemIndex, 3)
                return false
            }
            return true
        }
        MySoftData.MacroTotalCount += 1
        if (press) {
            ; 在允许松开回调打断前初始化本地运行状态，避免进宏时覆盖终止标记。
            item.Killed := false
            item.Pause := false
        }
    } finally {
        if (press)
            Critical(previousCritical)
    }
    RunMacroTrigger(tableItem, macro, itemIndex, !!press)
    return true
}

GetReversedComboKey(comboKey) {
    if (!InStr(comboKey, " & "))
        return ""

    parts := StrSplit(comboKey, " & ")
    if (parts.Length != 2)
        return ""

    part1 := Trim(parts[1])
    part2 := Trim(parts[2])

    hasTilde1 := SubStr(part1, 1, 1) == "~"
    hasTilde2 := SubStr(part2, 1, 1) == "~"

    key1 := hasTilde1 ? SubStr(part1, 2) : part1
    key2 := hasTilde2 ? SubStr(part2, 2) : part2

    prefix1 := hasTilde2 ? "~" : ""
    prefix2 := hasTilde1 ? "~" : ""

    return prefix1 key2 " & " prefix2 key1
}
