
    ; ============ 设置中心：交互与辅助 ============

    OnSettingNavClick(pageId, state, ctrl, event) {
        ; 交互期间暂停定时器，避免正在切页时又插入另一个页面。
        this._PauseTabPreload()
        try this._EnsureSettingPage(pageId)
        finally this._QueueTabPreload()
        previous := this._settingPageId
        this._settingPageId := pageId
        ; 普通切页只改新旧两页。退出搜索时才需要恢复所有卡片和行。
        updates := []
        if (previous != pageId)
            updates.Push({ControlName: "SetNav_" previous, PropertyName: "IsChecked", Value: "False"})
        updates.Push({ControlName: "SetNav_" pageId, PropertyName: "IsChecked", Value: "True"})
        if (this._settingSearchActive) {
            updates.Push({ControlName: "SetSearch", PropertyName: "Text", Value: ""})
            this._ApplySettingSearch("", updates)
        } else {
            if (previous != pageId) {
                updates.Push({ControlName: "SetPage_" previous, PropertyName: "Visibility", Value: "Collapsed"})
                updates.Push({ControlName: "SetPage_" pageId, PropertyName: "Visibility", Value: "Visible"})
            }
            this.ui.BatchUpdate(updates)
        }

        this._QueueSettingOptions(pageId)
    }

    _QueueSettingOptions(pageId, yoloOnly := false) {
        if (yoloOnly && (pageId != "behavior" || this._settingSearchActive))
            return
        ; 先显示已有选项，连续切页时只刷新最后停留的页面。
        if (this.HasOwnProp("_settingRefresh"))
            SetTimer(this.DeleteProp("_settingRefresh"), 0)
        if (pageId == "behavior" || pageId == "extensions" || pageId == "pet") {
            this._settingRefresh := ObjBindMethod(this, "_RefreshSettingOptions", this.ui, pageId, yoloOnly)
            SetTimer(this._settingRefresh, -60)
        }
    }

    _RefreshSettingOptions(ui, pageId, yoloOnly) {
        this.DeleteProp("_settingRefresh")
        if (this.closed || this.ui != ui || this._settingPageId != pageId)
            return
        if (pageId == "behavior") {
            if (!yoloOnly)
                this._RefreshJoyOutputOptions()
            if (MainSoftData.TableIndex == GetTableIndexByID("Setting") && !this._settingSearchActive)
                this._RefreshYoloSettings()
        }
        else if (pageId == "extensions") {
            if (MainSoftData.AiProvider == "local")
                this._RefreshLocalModelList()
        }
        else if (pageId == "pet")
            this.RefreshPetMics(false)
    }

    OnSettingSearch(*) {
        try text := this.ui.Query("SetSearch")
        catch
            return
        if (text == "" && !this._settingSearchActive)
            return
        this._ApplySettingSearch(text, [])
    }

    _ApplySettingSearch(text, u) {
        if (!this.HasOwnProp("_setSearchRows") || !IsObject(this._setSearchRows))
            return
        this._PauseTabPreload()
        this._settingSearchActive := text != ""
        q := this._SettingSearchNorm(text)
        current := (this.HasOwnProp("_settingPageId") && this._settingPageId != "") ? this._settingPageId : "behavior"
        pages := this._SettingPageIds()
        pageHit := Map()
        cardHit := Map()
        cardSeen := Map()
        hits := 0
        u.Push({ControlName: "SetSearchHint", PropertyName: "Visibility", Value: q == "" ? "Visible" : "Collapsed"})
        ; 搜索时没有「当前页」的概念，底部的还原本页按钮一并隐藏。
        u.Push({ControlName: "BtnSetPageReset", PropertyName: "Visibility", Value: q == "" ? "Visible" : "Collapsed"})
        for item in this._setSearchRows {
            hay := item.label
            if (item.HasProp("extra"))
                hay .= " " item.extra
            if (item.HasProp("cardTitle"))
                hay .= " " item.cardTitle
            hit := (item.row != "SetRow_CmbOcrLayout" || ToolOcrLayout.Supported())
                && (item.row != "SetRow_CmbOCRModel" || OcrLanguages.IsRapid())
                && (q == "" || InStr(this._SettingSearchNorm(hay), q))
            if (hit)
                hits++
            u.Push({ControlName: item.row, PropertyName: "Visibility", Value: hit ? "Visible" : "Collapsed"})
            if (item.card != "") {
                cardSeen[item.card] := true
                if (hit)
                    cardHit[item.card] := true
            }
            if (hit)
                pageHit[item.page] := true
        }
        if (q != "")
            for pid in pageHit
                this._EnsureSettingPage(pid)
        showYolo := q == "" && current == "behavior"
        for card, _ in cardSeen {
            if (q != "" && cardHit.Has(card) && this._setCardMods.Get(card, "") == "yolo")
                showYolo := true
            u.Push({ControlName: card, PropertyName: "Visibility", Value: (q == "" || cardHit.Has(card)) ? "Visible" : "Collapsed"})
        }
        for pid in pages {
            show := q == "" ? (pid == current) : pageHit.Has(pid)
            u.Push({ControlName: "SetPage_" pid, PropertyName: "Visibility", Value: show ? "Visible" : "Collapsed"})
        }
        u.Push({ControlName: "SetSearchEmpty", PropertyName: "Visibility", Value: (q != "" && hits == 0) ? "Visible" : "Collapsed"})
        try this.ui.BatchUpdate(u)
        this._QueueTabPreload()
        ; 只在显示 YOLO 卡片时枚举设备，搜索其他设置不加载推理库。
        if (showYolo)
            this._RefreshYoloSettings()
    }

    _SettingSearchNorm(text) {
        text := StrLower(Trim(String(text)))
        text := StrReplace(text, " ", "")
        return StrReplace(text, "　", "")
    }

    MarkSettingDirty(ctrl := "") {
        pageId := ctrl == "宏指令编辑器" ? "macro" : ""
        if (RegExMatch(ctrl, "i)^(Translate|BtnTranslate|EditTranslate|CmbExcelBackend)"))
            pageId := "extensions"
        else if (RegExMatch(ctrl, "i)^(Edit(Hold|PreInterval|Interval|Coord)|CmbKeyDown|CmbMacroStop|CmbTimingTimezone|ChkNoVariable|ChkForeground|ChkContinuous|ChkAutoLoosen|StartTipAudio|EndTipAudio|StopTipAudio|KbdSlot|BtnAddKbdSlot)"))
            pageId := "macro"
        else if (RegExMatch(ctrl, "i)^(Wheel|UIPanel|CountDown|VarMonitor|CmdTip(Pos|Width|Height|Alpha))") )
            pageId := "trigger"
        else if (RegExMatch(ctrl, "i)^(ShowBorder|ShowToolbar|HoldMuti|AutoLoosenCon|BackgroundTog|BackgroundWin|KeyboardTog|MouseTog|MouseTrail|JoyTog|JoyInterval)") )
            pageId := "record"
        else if (RegExMatch(ctrl, "i)^(LogChannel_|LogDir|ChkLog|ChkCMD|CmdTip|Val_)") )
            pageId := (InStr(ctrl, "Val_") = 1) ? "hotkey" : "diagnostic"
        else if (RegExMatch(ctrl, "i)^Ai") || ctrl == "ThemePresetCon")
            pageId := ctrl == "ThemePresetCon" ? "appearance" : "extensions"
        else if (RegExMatch(ctrl, "i)^(CmbFont|ThemeUiScale|Palette|EditBackImage)") )
            pageId := "appearance"
        else if RegExMatch(ctrl, "i)^(Cmb)?Peripheral")
            pageId := "trigger"
        else if RegExMatch(ctrl, "i)^(Chk|Edit|Cmb)Pet2")
            pageId := "pet2"
        else if (RegExMatch(ctrl, "i)^(ChkL2d|EditL2d|CmbL2d)"))
            pageId := "pet"
        else if (RegExMatch(ctrl, "i)^(Yolo|CmbOCR|CmbScreen|CmbSearchImage|ChkSearchImageAdaptive|ChkMacroGroups|ChkSplitBranch|ChkBGMouseCursor|ChkBoot|ChkAdmin|ChkData|ChkModal|CmbLang|CmbPreferred|CmbRemark|CmbTriggerJoy|CmbJoy|ChkJoy|EditMuti|EditTranslateTimeout)") )
            pageId := "behavior"
        else if (ctrl == "EditNetPort")
            pageId := "behavior"
        if (pageId != "") {
            ; 按「项」记录：同一个控件重复改只算一项，文案才能给出真实数量。
            if (!IsObject(this._settingDirty))
                this._settingDirty := Map()
            this._settingDirty[ctrl] := pageId
            labels := this._SettingPageLabels()
            try this.ui.Update("SetNavText_" pageId, "Text", GetLang(labels[pageId]) " *")
        }
        this._RefreshSettingDirtyState()
        this._RefreshAllSettingModules()
    }

    ; 待应用清单：控件名 → 「设置名（所属页）」，供提示展开与无障碍说明复用。
    _SettingDirtyList() {
        out := []
        if (!this.HasOwnProp("_settingDirty") || !IsObject(this._settingDirty))
            return out
        labels := this._SettingPageLabels()
        for ctrl, pageId in this._settingDirty {
            name := ctrl
            try {
                if (IsSet(FeedbackDiagnostics) && FeedbackDiagnostics.SettingNames.Has(ctrl))
                    name := FeedbackDiagnostics.SettingNames[ctrl]
            }
            pageLabel := labels.Has(pageId) ? GetLang(labels[pageId]) : pageId
            out.Push(Format(GetLang("{1}（{2}）"), GetLang(name), pageLabel))
        }
        return out
    }

    ClearSettingDirty() {
        labels := this._SettingPageLabels()
        this._settingDirty := Map()
        for pageId, label in labels
            try this.ui.Update("SetNavText_" pageId, "Text", GetLang(label))
        this._RefreshSettingDirtyState()
    }

    ; 待应用清单的悬停文本：逐项一行，超过 12 项截断并给出剩余数量。
    _SettingDirtyToolTip(items) {
        if (items.Length == 0)
            return ""
        tip := GetLang("待应用的设置：")
        limit := Min(items.Length, 12)
        loop limit
            tip .= "`n• " items[A_Index]
        if (items.Length > limit)
            tip .= "`n" Format(GetLang("…… 另有 {1} 项"), items.Length - limit)
        return tip
    }

    _RefreshSettingDirtyState() {
        items := this._SettingDirtyList()
        count := items.Length
        updates := [
            {ControlName: "TxtSaveState", PropertyName: "Text", Value: count ? Format(GetLang("待应用：{1} 项"), count) : ""},
            {ControlName: "TxtSaveState", PropertyName: "Visibility", Value: count ? "Visible" : "Collapsed"},
            ; 悬停直接给出清单，不必点开。
            {ControlName: "TxtSaveState", PropertyName: "ToolTip", Value: count ? this._SettingDirtyToolTip(items) : ""},
            {ControlName: "SaveDirtyDot", PropertyName: "Visibility", Value: count ? "Visible" : "Collapsed"},
            {ControlName: "BtnSave", PropertyName: "ToolTip", Value: GetLang("所有修改应用并保存后才生效") " (Ctrl+S)"}
        ]
        this._RefreshRestartRequiredState(updates)
    }

    _EnsureRestartBaseline() {
        if (this.HasOwnProp("_restartBaseline") && IsObject(this._restartBaseline))
            return
        this._restartBaseline := Map(
            "FontType", IsSet(MainSoftData) ? String(MainSoftData.FontType) : "",
            "BackImagePath", IsSet(MainSoftData) && MainSoftData.HasProp("BackImagePath") ? String(MainSoftData.BackImagePath) : "")
        if (!this.HasOwnProp("_restartFields") || !IsObject(this._restartFields))
            this._restartFields := Map()
    }

    _SyncRestartField(field) {
        this._EnsureRestartBaseline()
        changed := false
        if (field == "CmbFont")
            changed := String(MainSoftData.FontType) != this._restartBaseline["FontType"]
        else if (field == "BackImage")
            changed := String(MainSoftData.BackImagePath) != this._restartBaseline["BackImagePath"]
        if (!this.HasOwnProp("_restartFields") || !IsObject(this._restartFields))
            this._restartFields := Map()
        if (changed)
            this._restartFields[field] := true
        else if (this._restartFields.Has(field))
            this._restartFields.Delete(field)
        this._restartRequired := this._restartFields.Count > 0
        this._RefreshRestartRequiredState()
    }

    ; 「重启」按钮：待应用设置未保存时不允许重启——重启后改动照样没生效，
    ; 用户会以为重启坏了。这里说明原因并引导先保存。
    _OnReloadClick(state := unset, ctrl := unset, event := unset) {
        required := this.HasOwnProp("_restartRequired") && this._restartRequired
        count := this.HasOwnProp("_settingDirty") && IsObject(this._settingDirty) ? this._settingDirty.Count : 0
        if (required && count > 0) {
            try RmtDialog.Info(GetLang("请先点「应用并保存」，重启才会生效。"), GetLang("提示"), this.ui.wpfHwnd)
            return
        }
        MenuReload()
    }

    _RefreshRestartRequiredState(updates := unset) {
        if (!IsSet(updates))
            updates := []
        required := this.HasOwnProp("_restartRequired") && this._restartRequired
        count := this.HasOwnProp("_settingDirty") && IsObject(this._settingDirty) ? this._settingDirty.Count : 0
        ; 两个独立状态，此前被混成一句「需重启」：
        ;   pending  = 改了但还没应用保存 → 重启也没用，必须先保存
        ;   ready    = 已保存，重启才生效
        pending := required && count > 0
        ready := required && count == 0
        stateText := ""
        ; 侧栏窄，提示必须短：完整说明放 ToolTip，文字只留结论。
        if (pending)
            stateText := GetLang("未保存,待重启")
        else if (ready)
            stateText := GetLang("重启后生效")
        updates.Push({ControlName: "TxtRestartState", PropertyName: "Text", Value: stateText})
        updates.Push({ControlName: "TxtRestartState", PropertyName: "Visibility", Value: required ? "Visible" : "Collapsed"})
        tipText := ""
        if (pending)
            tipText := GetLang("已修改，保存后重启生效。请先点「应用并保存」。")
        else if (ready)
            tipText := GetLang("已保存，重启后生效。")
        updates.Push({ControlName: "TxtRestartState", PropertyName: "ToolTip", Value: tipText})
        ; 同一位置两态：未保存时禁用，避免「点了重启却没变化」。
        ; IsEnabled 在该按钮的自定义模板下视觉与命中都不够可靠，
        ; 额外压 IsHitTestVisible 与 Cursor，确保真的点不动。
        updates.Push({ControlName: "BtnReload", PropertyName: "Visibility", Value: ready ? "Collapsed" : "Visible"})
        updates.Push({ControlName: "BtnReload", PropertyName: "IsEnabled", Value: ready ? "False" : "True"})
        updates.Push({ControlName: "BtnReload", PropertyName: "IsHitTestVisible", Value: ready ? "False" : "True"})
        updates.Push({ControlName: "BtnReload", PropertyName: "Opacity", Value: ready ? "0.45" : "1"})
        updates.Push({ControlName: "BtnReload", PropertyName: "Cursor", Value: ready ? "Arrow" : "Hand"})
        updates.Push({ControlName: "RestartReadyGrid", PropertyName: "Visibility", Value: ready ? "Visible" : "Collapsed"})
        fields := this.HasOwnProp("_restartFields") && IsObject(this._restartFields) ? this._restartFields : Map()
        updates.Push({ControlName: "RestartBadge_CmbFont", PropertyName: "Visibility", Value: fields.Has("CmbFont") ? "Visible" : "Collapsed"})
        try this.ui.BatchUpdate(updates)
    }

    _InitSettingModuleSpecs() {
        toolHotkeyFields := []
        for def in ToolShortcutDefs()
            toolHotkeyFields.Push({key: def.f, def: "", ctrl: "Val_" def.f, kind: "hk"})
        this._setMods := [
            {id: "modules", fields: [{key: "ExcelBackend", def: 1, ctrl: "CmbExcelBackend", kind: "cmb"}]},
            {id: "searchModules", fields: [{key: "SearchImageAdaptive", def: false, ctrl: "ChkSearchImageAdaptive", kind: "chk"}, {key: "SearchImageType", def: 1, ctrl: "CmbSearchImage", kind: "cmb"}, {key: "OCRTypeValue", def: 1, ctrl: "CmbOCRType", kind: "cmb"}, {key: "RapidOcrModel", def: "tiny", ctrl: "CmbOCRModel", kind: "ocrLang"}, {key: "OcrLayout", def: 1, ctrl: "CmbOcrLayout", kind: "cmb"}, {key: "WindowsOcrLanguage", def: "", ctrl: "CmbOCRLanguage", kind: "ocrLang"}, {key: "TesseractOcrLanguage", def: "", ctrl: "CmbOCRLanguage", kind: "ocrLang"}]},
            {id: "soft", fields: [{key: "IsBootStart", def: false, ctrl: "ChkBootStart", kind: "chk", hook: "boot"}, {key: "IsAdminStart", def: false, ctrl: "ChkAdminStart", kind: "chk", hook: "admin"}, {key: "IsDataReport", def: true, ctrl: "ChkDataReport", kind: "chk"}, {key: "EnableStatusReport", def: false, ctrl: "ChkEnableStatusReport", kind: "chk"}, {key: "RegisterCliCommand", def: false, ctrl: "ChkRegisterCliCommand", kind: "chk"}, {key: "Lang", def: "简中", ctrl: "CmbLang", kind: "cmbText"}, {key: "PreferredMacroEditor", def: 1, ctrl: "CmbPreferredEditor", kind: "cmb"}, {key: "IsModalSubGui", def: true, ctrl: "ChkModalSubGui", kind: "chk"}]},
            {id: "general", fields: [{key: "SharedCopy", def: false, ctrl: "ChkSharedCopy", kind: "chk"}, {key: "BGMouseCursor", def: false, ctrl: "ChkBGMouseCursor", kind: "chk"}, {key: "ShowMacroGroups", def: false, ctrl: "ChkMacroGroups", kind: "chk"}, {key: "SplitBranch", def: true, ctrl: "ChkSplitBranch", kind: "chk"}, {key: "ScreenShotType", def: 3, ctrl: "CmbScreenShot", kind: "cmb"}, {key: "MutiThreadNum", def: -1, ctrl: "EditMutiThreadNum", kind: "num"}, {key: "NetworkPort", def: 16888, ctrl: "EditNetPort", kind: "num"}, {key: "RemarkAutoType", def: 2, ctrl: "CmbRemarkAuto", kind: "cmb"}]},
            ; 桌宠四张卡：每张卡一个模块 id，重置按钮各管自己那张卡。
            {id: "pet", fields: [{key: "ShowL2dMascot", def: false, ctrl: "ChkL2dMascot", kind: "chk", hook: "l2d"}, {key: "L2dShowButtons", def: true, ctrl: "ChkL2dButtons", kind: "chk", hook: "l2dBtn"}, {key: "L2dSayKind", def: true, ctrl: "ChkL2dSayKind", kind: "chk"}, {key: "L2dScale", def: 80, ctrl: "EditL2dScale", kind: "num"}]},
            {id: "peripheral", fields: [{key: "PeripheralDisplayType", def: 1, ctrl: "CmbPeripheralMode", kind: "cmb"},
                {key: "PeripheralKeyType", def: 1, ctrl: "CmbPeripheralKeyType", kind: "cmb"},
                {key: "PeripheralShowPet", def: true, ctrl: "ChkPeripheralShowPet", kind: "chk"},
                {key: "PeripheralScale", def: 100, ctrl: "PeripheralScaleCon", val: "PeripheralScaleVal", kind: "sld"}]},
            {id: "pet2", fields: [{key: "ShowPet2", def: false, ctrl: "ChkPet2Show", kind: "chk"},
                {key: "Pet2Scale", def: 100, ctrl: "EditPet2Scale", kind: "num"},
                {key: "Pet2Theme", def: true, ctrl: "ChkPet2Theme", kind: "chk"},
                {key: "Pet2HideFullscreen", def: false, ctrl: "ChkPet2Fullscreen", kind: "chk"},
                {key: "Pet2ShowButtons", def: true, ctrl: "ChkPet2Buttons", kind: "chk"},
                {key: "Pet2SayKind", def: true, ctrl: "ChkPet2SayKind", kind: "chk"}]},
            {id: "petWake", fields: [{key: "L2dWake", def: true, ctrl: "ChkL2dWake", kind: "chk", hook: "l2dWake"}, {key: "L2dWakeWords", def: "小兔小兔,若小兔", ctrl: "EditL2dWakeWords", kind: "txt"}]},
            {id: "petChat", fields: [{key: "L2dSilentMs", def: 900, ctrl: "EditL2dSilentMs", kind: "num"}, {key: "L2dListenMs", def: 15000, ctrl: "EditL2dListenMs", kind: "num"}]},
            {id: "petVoice", fields: [{key: "L2dMicId", def: "", ctrl: "CmbL2dMic", kind: "petMic"}, {key: "L2dBarge", def: false, ctrl: "ChkL2dBarge", kind: "chk", hook: "l2dBarge"}, {key: "L2dTtsEnabled", def: true, ctrl: "ChkL2dTts", kind: "chk", hook: "l2dTts"}, {key: "L2dTtsSpeed", def: 100, ctrl: "EditL2dTtsSpeed", kind: "num"}]},
            {id: "trig", fields: [{key: "CheckForeground", def: false, ctrl: "ChkForeground", kind: "chk"}, {key: "AutoLoosenModifier", def: true, ctrl: "ChkAutoLoosen", kind: "chk"}, {key: "ContinuousTrigger", def: true, ctrl: "ChkContinuous", kind: "chk"}, {key: "MacroStopType", def: 1, ctrl: "CmbMacroStop", kind: "cmb"}, {key: "KeyDownDownType", def: 1, ctrl: "CmbKeyDownDown", kind: "cmb"}, {key: "TimingTimezone", def: "local", ctrl: "CmbTimingTimezone", kind: "timingTz"}, {key: "NoVariableTip", def: false, ctrl: "ChkNoVariable", kind: "chk"}]},
            {id: "audio", fields: [{key: "StartTipAudio", def: RmtPaths.App("Audio\Start.wav"), ctrl: "StartTipAudioCon", kind: "txt"}, {key: "EndTipAudio", def: RmtPaths.App("Audio\End.wav"), ctrl: "EndTipAudioCon", kind: "txt"}, {key: "StopTipAudio", def: RmtPaths.App("Audio\Stop.wav"), ctrl: "StopTipAudioCon", kind: "txt"}]},
            {id: "joy", fields: [{key: "TriggerJoyType", def: "Xbox", ctrl: "CmbTriggerJoyType", kind: "cmbText"}, {key: "JoyType", def: "ViGEm-Xbox", ctrl: "CmbJoyType", kind: "cmbText"}, {key: "JoyLtRtAsButton", def: true, ctrl: "ChkJoyLtRtAsButton", kind: "chk"}]},
            {id: "float", fields: [{key: "HoldFloat", def: 0, ctrl: "EditHoldFloat", kind: "num"}, {key: "PreIntervalFloat", def: 0, ctrl: "EditPreIntervalFloat", kind: "num"}, {key: "IntervalFloat", def: 0, ctrl: "EditIntervalFloat", kind: "num"}, {key: "CoordXFloat", def: 0, ctrl: "EditCoordXFloat", kind: "num"}, {key: "CoordYFloat", def: 0, ctrl: "EditCoordYFloat", kind: "num"}]},
            {id: "recCommon", fields: [{key: "RecordShowBorder", def: true, ctrl: "ShowBorderCon", kind: "chk"}, {key: "RecordShowToolbar", def: true, ctrl: "ShowToolbarCon", kind: "chk"}, {key: "RecordHoldMuti", def: true, ctrl: "HoldMutiCon", kind: "chk"}, {key: "RecordAutoLoosen", def: true, ctrl: "AutoLoosenCon", kind: "chk"}, {key: "RecordKeyboard", def: true, ctrl: "KeyboardTogCon", kind: "chk"}, {key: "RecordMouse", def: true, ctrl: "MouseTogCon", kind: "chk"}, {key: "RecordJoy", def: false, ctrl: "JoyTogCon", kind: "chk"}, {key: "RecordBackground", def: false, ctrl: "BackgroundTogCon", kind: "chk"}]},
            {id: "recOptions", fields: [{key: "RecordMouseTrail", def: 1, ctrl: "MouseTrailModeCon", kind: "cmb0"}, {key: "RecordMouseTrailSpeed", def: 95, ctrl: "MouseTrailSpeedCon", kind: "num"}, {key: "RecordJoyInterval", def: 100, ctrl: "JoyIntervalCon", kind: "num"}, {key: "RecordBackgroundWin", def: "{宏设置窗口绑定}", ctrl: "BackgroundWinCon", kind: "txt"}]},
            {id: "hk1", fields: [{key: "GlobalSearchHotkey", def: "^f", ctrl: "Val_GlobalSearchHotkey", kind: "hk"}, {key: "SuspendHotkey", def: "!p", ctrl: "Val_SuspendHotkey", kind: "hk"}, {key: "PauseHotkey", def: "!i", ctrl: "Val_PauseHotkey", kind: "hk"}, {key: "KillMacroHotkey", def: "!k", ctrl: "Val_KillMacroHotkey", kind: "hk"}, {key: "ToolRecordMacroHotKey", def: "!r", ctrl: "Val_ToolRecordMacroHotKey", kind: "hk"}, {key: "ToolCheckHotkey", def: "!o", ctrl: "Val_ToolCheckHotkey", kind: "hk"}, {key: "VoiceInputHotkey", def: "", ctrl: "Val_VoiceInputHotkey", kind: "hk"}, {key: "L2dMascotHotkey", def: "", ctrl: "Val_L2dMascotHotkey", kind: "hk"}, {key: "Pet2Hotkey", def: "", ctrl: "Val_Pet2Hotkey", kind: "hk"}]},
            {id: "hk2", fields: toolHotkeyFields},
            {id: "hk3", fields: [{key: "DebugRunHotkey", def: "f5", ctrl: "Val_DebugRunHotkey", kind: "hk"}, {key: "DebugStepOverHotkey", def: "f10", ctrl: "Val_DebugStepOverHotkey", kind: "hk"}, {key: "DebugStepHotkey", def: "f11", ctrl: "Val_DebugStepHotkey", kind: "hk"}, {key: "DebugStepOutHotkey", def: "+f11", ctrl: "Val_DebugStepOutHotkey", kind: "hk"}, {key: "DebugRunToCursorHotkey", def: "^f10", ctrl: "Val_DebugRunToCursorHotkey", kind: "hk"}, {key: "DebugToggleSkipHotkey", def: "^/", ctrl: "Val_DebugToggleSkipHotkey", kind: "hk"}, {key: "DebugRunAllHotkey", def: "^f5", ctrl: "Val_DebugRunAllHotkey", kind: "hk"}, {key: "DebugRestartHotkey", def: "^+f5", ctrl: "Val_DebugRestartHotkey", kind: "hk"}]},
            {id: "cmdTip", fields: [{key: "CMDShowKeys", def: true, ctrl: "CmdTipShowKeysCon", kind: "chk"}, {key: "MonitorHideFromRemote", def: false, ctrl: "MonitorHideRemoteCon", kind: "chk"}, {key: "CMDWidth", defFn: "cmdW", ctrl: "CmdTipWidthCon", kind: "sld", val: "CmdTipWidthVal"}, {key: "CMDHeight", def: 420, ctrl: "CmdTipHeightCon", kind: "sld", val: "CmdTipHeightVal"}, {key: "CMDPosX", defFn: "cmdX", ctrl: "CmdTipPosXCon", kind: "num"}, {key: "CMDPosY", def: GetDefaultCMDTipY(), ctrl: "CmdTipPosYCon", kind: "num"}, {key: "CMDTransparency", def: 50, ctrl: "CmdTipAlphaCon", kind: "sld", val: "CmdTipAlphaVal"}]},
            ; 日志页只有一张卡：通道级别、提示方式、目录都在这里，「还原本页」一起恢复。
            {id: "logChannels", fields: [{key: "LogChannelLevels", def: "system=warn,error;macro=info,warn,error", ctrl: "LogChannel_system", kind: "logChannels"}, {key: "LogWarnMode", def: 1, ctrl: "LogWarnMode_1", kind: "cmb0"}, {key: "LogErrorMode", def: 2, ctrl: "LogErrorMode_2", kind: "cmb0"}, {key: "LogDir", def: "", ctrl: "LogDirCon", kind: "txt"}]},
            {id: "wheel", fields: [{key: "FixedMenuWheel", def: false, ctrl: "WheelFixedPosCon", kind: "chk"}, {key: "MenuWheelShowTooltip", def: true, ctrl: "WheelShowTooltipCon", kind: "chk"}, {key: "MenuWheelSelectMode", def: 2, ctrl: "WheelSelectModeCon", kind: "cmb"}, {key: "MenuWheelScale", def: 100, ctrl: "WheelScaleCon", kind: "sld", val: "WheelScaleVal"}, {key: "MenuWheelAlpha", def: 100, ctrl: "WheelAlphaCon", kind: "sld", val: "WheelAlphaVal"}]},
            {id: "countdown", fields: [{key: "CountDownStyle", def: 2, ctrl: "CountDownStyleCon", kind: "cmb"}
                , {key: "CountDownShowName", def: true, ctrl: "CountDownShowNameCon", kind: "chk"}
                , {key: "CountDownShowBackground", def: true, ctrl: "CountDownShowBackgroundCon", kind: "chk"}, {key: "CountDownPadZero", def: true, ctrl: "CountDownPadCon", kind: "chk"}, {key: "CountDownBackgroundAlpha", def: 50, ctrl: "CountDownBackgroundAlphaCon", kind: "sld", val: "CountDownBackgroundAlphaVal"}, {key: "CountDownFontSize", def: 15, ctrl: "CountDownFontCon", kind: "sld", val: "CountDownFontVal"}]},
            {id: "varMonitor", fields: [{key: "VarListenInteractive", def: false, ctrl: "VarMonitorInteractCon", kind: "chk"}, {key: "VarListenWidth", def: 400, ctrl: "VarMonitorWidthCon", kind: "sld", val: "VarMonitorWidthVal"}, {key: "VarListenHeight", def: 420, ctrl: "VarMonitorHeightCon", kind: "sld", val: "VarMonitorHeightVal"}, {key: "VarListenTransparency", def: 50, ctrl: "VarMonitorAlphaCon", kind: "sld", val: "VarMonitorAlphaVal"}, {key: "ListenVarPos", def: "", ctrl: "VarMonitorXCon", kind: "varPos"}]},
            {id: "uipanel", fields: [{key: "UIPanelBtnWidth", def: 80, ctrl: "UIPanelBtnWidthCon", kind: "sld", val: "UIPanelBtnWidthVal"}, {key: "UIPanelBtnHeight", def: 34, ctrl: "UIPanelBtnHeightCon", kind: "sld", val: "UIPanelBtnHeightVal"}, {key: "UIPanelCols", def: 3, ctrl: "UIPanelColsCon", kind: "sld", val: "UIPanelColsVal"}, {key: "UIPanelShowOnActive", def: true, ctrl: "UIPanelShowOnActiveCon", kind: "chk"}]},
            {id: "theme", fields: [{key: "AppTheme", def: "Default", ctrl: "ThemePresetCon", kind: "theme"}]},
            {id: "font", fields: [{key: "FontType", def: ResolveUiFont(MainSoftData.FontList), ctrl: "CmbFont", kind: "cmbText"}, {key: "UiScale", def: 110, ctrl: "ThemeUiScaleCon", kind: "uiScale"}]},
            {id: "palette", fields: [{key: "AppTheme", def: "Default", ctrl: "ThemePresetCon", kind: "theme"}]},
            {id: "yolo", fields: [{key: "YoloDevice", def: "自动", ctrl: "YoloDeviceCon", kind: "cmbText"},
                {key: "YoloMaxDet", def: Yolo.DefaultMaxDet, ctrl: "YoloMaxDetCon", val: "YoloMaxDetVal", kind: "sld"}]},
            {id: "translate", fields: [{key: "TranslateEngine", def: "Index-Translate 2B", ctrl: "TranslateEngineCon", kind: "cmbText"}, {key: "TranslateDevice", def: "自动", ctrl: "TranslateDeviceCon", kind: "cmbText"}, {key: "TranslateTarget", def: "简体中文", ctrl: "TranslateTargetCon", kind: "cmbText"}, {key: "TranslateTargetCustom", def: "", ctrl: "TranslateTargetCustomCon", kind: "txt"}, {key: "TranslateGlossary", def: "[]", ctrl: "TranslateGlossarySummary", kind: "txt"}, {key: "TranslateTimeoutMs", def: 30000, ctrl: "EditTranslateTimeout", kind: "num"}]},
            {id: "aiAssist", fields: [{key: "AiProvider", def: "openai", ctrl: "AiProviderCon", kind: "aiProv"}, {key: "AiApiBaseUrl", def: "https://api.openai.com/v1", ctrl: "AiBaseUrlCon", kind: "txt"}, {key: "AiApiKey", def: "", ctrl: "AiApiKeyCon", kind: "pwd"}, {key: "AiModel", def: "", ctrl: "AiModelCon", kind: "txt"}, {key: "AiAccessMode", def: 2, ctrl: "AiAccessCon", kind: "cmb"}]}
        ]
    }

    _BindSettingModuleResets() {
        if (!IsObject(this._setMods))
            return
        for mod in this._setMods
            this._Bind("BtnSetReset_" mod.id, "Click", ObjBindMethod(this, "OnSettingModuleReset", mod.id))
    }

    _SettingFieldDef(f) {
        if (f.key == "JoyType")
            return RmtJoyOutputSelection("")
        if (f.HasOwnProp("defFn") && f.defFn == "cmdW")
            return GetDefaultCMDTipWidth()
        if (f.HasOwnProp("defFn") && f.defFn == "cmdX")
            return GetDefaultCMDTipX()
        return f.def
    }

    _SettingFieldCur(f) {
        if (f.kind == "chkMy")
            return !!MySoftData.CMDTip
        if (f.kind == "pwd")
            return Trim(String(MainSoftData.HasProp(f.key) ? MainSoftData.%f.key% : ""))
        if (f.kind == "hk")
            return Trim(String(MainSoftData.HasProp(f.key) ? MainSoftData.%f.key% : ""))
        return MainSoftData.HasProp(f.key) ? MainSoftData.%f.key% : this._SettingFieldDef(f)
    }

    _SettingFieldDirty(f) {
        cur := this._SettingFieldCur(f)
        def := this._SettingFieldDef(f)
        if (f.kind == "chk" || f.kind == "chkMy")
            return !!cur != !!def
        if (IsNumber(cur) && IsNumber(def))
            return Number(cur) != Number(def)
        return String(cur) != String(def)
    }

    _RefreshAllSettingModules(xaml := "") {
        if (this.HasProp("_setModLock") && this._setModLock)
            return
        if (!IsObject(this._setMods) || !IsObject(this.ui))
            return
        for mod in this._setMods {
            if (xaml != "" && !InStr(xaml, ' Name="BtnSetReset_' mod.id '"'))
                continue
            dirty := false
            for f in mod.fields {
                if (this._SettingFieldDirty(f)) {
                    dirty := true
                    break
                }
            }
            try this.ui.BatchUpdate([
                {ControlName:"BtnSetReset_" mod.id, PropertyName:"Visibility", Value:"Visible"},
                {ControlName:"BtnSetReset_" mod.id, PropertyName:"IsEnabled", Value:dirty ? "True" : "False"}])
        }
    }

    ; 左侧导航底部「还原本页」：把当前设置页内所有卡片恢复默认值。
    ; 通过 _setSearchRows 的 page/card 反查该页有哪些卡片，再到 _setMods 里按 modId 找到字段。
    OnSettingPageReset(state := "", ctrl := "", event := "") {
        if (!IsObject(this._setSearchRows) || !IsObject(this._setMods))
            return
        pageId := (this.HasOwnProp("_settingPageId") && this._settingPageId != "") ? this._settingPageId : "behavior"
        ; 该页涉及的卡片 id
        pageCards := Map()
        for item in this._setSearchRows {
            if (item.HasProp("page") && item.page == pageId && item.HasProp("card") && item.card != "")
                pageCards[item.card] := true
        }
        if (!pageCards.Count)
            return
        ; 卡片 → modId：_setCardMods 在卡片构建时登记
        if (!this.HasOwnProp("_setCardMods") || !IsObject(this._setCardMods))
            return
        done := Map()
        for cardId, _ in pageCards {
            if (!this._setCardMods.Has(cardId))
                continue
            modId := this._setCardMods[cardId]
            if (modId == "" || done.Has(modId))
                continue
            done[modId] := true
            try this.OnSettingModuleReset(modId)
        }
        try this._RefreshAllSettingModules()
        try this._RefreshSettingDirtyState()
    }

    OnSettingModuleReset(modId, state := "", ctrl := "", event := "") {
        global StartTipAudio, EndTipAudio, StopTipAudio
        if (!IsObject(this._setMods))
            return
        spec := ""
        for moduleDef in this._setMods {
            if (moduleDef.id == modId) {
                spec := moduleDef
                break
            }
        }
        if (!IsObject(spec))
            return
        this._setModLock := true
        try {
            for f in spec.fields
                this._ApplySettingFieldDefault(f)
        } finally {
            this._setModLock := false
        }
        if (modId == "hk3")
            MacroDebugHotkeys.Refresh()
        if (modId == "aiAssist")
            MainSoftData.AiModelList := ""
        if (modId == "peripheral") {
            PeripheralHost.Stop()
            CfgWrite(1, SettingFile, SettingSection, "PeripheralDisplayType")
            CfgWrite(1, SettingFile, SettingSection, "PeripheralKeyType")
        }
        if (modId == "pet2") {
            Pet2Host.ApplyEnabled(false)
            CfgWrite(0, SettingFile, SettingSection, "ShowPet2")
        }
        if (modId == "yolo")
            this._RefreshYoloSettings()
        if (modId == "translate")
            this._RefreshTranslateSettingsUi()
        if (modId == "audio") {
            StartTipAudio := MainSoftData.StartTipAudio
            EndTipAudio := MainSoftData.EndTipAudio
            StopTipAudio := MainSoftData.StopTipAudio
        } else if (modId == "general") {
            CfgWrite(MainSoftData.ShowL2dMascot ? 1 : 0, SettingFile, SettingSection, "ShowL2dMascot")
            CfgWrite(MainSoftData.L2dMascotHotkey, SettingFile, SettingSection, "L2dMascotHotkey")
        } else if (modId == "theme" || modId == "palette") {
            this._RefreshAllSettingModules()
            return
        }
        hint := (spec.fields.Length > 0) ? spec.fields[1].ctrl : ""
        this.MarkSettingDirty(hint)
        if (modId == "font")
            this._SyncRestartField("CmbFont")
        this._RefreshAllSettingModules()
    }

    _ApplySettingFieldDefault(f) {
        def := this._SettingFieldDef(f)
        switch f.kind {
            case "chk":
                MainSoftData.%f.key% := !!def
                try this.ui.Update(f.ctrl, "IsChecked", def ? "True" : "False")
                if (f.HasOwnProp("hook") && f.hook == "boot")
                    OnBootStartChanged("")
                else if (f.HasOwnProp("hook") && f.hook == "admin")
                    OnAdminStartChanged("")
                else if (f.HasOwnProp("hook") && f.hook == "l2d")
                    L2dHost.ApplyEnabled(!!def)
                else if (f.HasOwnProp("hook") && f.hook == "l2dBtn")
                    L2dButtons.First.ApplyShowButtons(!!def)
                else if (f.HasOwnProp("hook") && f.hook == "l2dWake")
                    L2dHost._SyncWakeWords()
                else if (f.HasOwnProp("hook") && f.hook == "l2dBarge" && !def)
                    L2dChat.StopBarge()
                else if (f.HasOwnProp("hook") && f.hook == "l2dTts") {
                    ; try 后面跟 else 会被当成语句块结束，这里必须用花括号
                    try TtsVoiceShared().SetEnabled(!!def)
                }
                else if (f.HasOwnProp("hook") && f.hook == "varMonitor") {
                    if (MainSoftData.IsOpenListenVar)
                        RefreshListenVarGui(true)
                    else
                        MyVarListenGui.OnCloseClick()
                }
                else if (f.key == "ShowMacroGroups")
                    this._ApplyMacroGroupsVisibility()
                else if (f.key == "SplitBranch")
                    this._ApplySplitBranch()
                else if (f.key == "VarListenInteractive" && IsSet(MyVarListenGui) && IsObject(MyVarListenGui))
                    MyVarListenGui.ApplySettings()
                else if (f.key == "IsDataReport") {
                    RmtUpdate.SyncHelp()
                    ReportRMTStatus("online-enabled")
                }
                else if (f.key == "EnableStatusReport") {
                    if (def)
                        ReportRMTStatus("online-enabled")
                }
                else if (f.key == "RegisterCliCommand") {
                    if (def)
                        RmtRegisterCliCommand()
                    else
                        RmtUnregisterCliCommand()
                }
            case "chkMy":
                try this.ui.Update(f.ctrl, "IsChecked", def ? "True" : "False")
                MySoftData.CMDTip := !!def
                SetCMDTipValue(!!def)
            case "cmb":
                MainSoftData.%f.key% := Integer(def)
                try this.ui.Update(f.ctrl, "SelectedIndex", Integer(def) - 1)
            case "cmb0":
                MainSoftData.%f.key% := Integer(def)
                if (f.key == "LogWarnMode" || f.key == "LogErrorMode") {
                    ; 单选组没有 SelectedIndex，按组重新勾选
                    prefix := f.key == "LogWarnMode" ? "LogWarnMode_" : "LogErrorMode_"
                    for i in RMTNotifyModeNames()
                        try this.ui.Update(prefix (i - 1), "IsChecked", (i - 1) == Integer(def) ? "True" : "False")
                } else
                    try this.ui.Update(f.ctrl, "SelectedIndex", Integer(def))
            case "petMic":
                PetMicrophones.Apply("")
                this.RefreshPetMics(false)
            case "ocrLang":
                MainSoftData.%f.key% := def
                this._RefreshOcrLanguage()
            case "cmbText":
                if (f.key == "Lang") {
                    SetTimer(ObjBindMethod(this, "RefreshLanguage", def), -1)
                } else {
                    MainSoftData.%f.key% := def
                    if (f.key == "JoyType")
                        RmtJoyOutputPrepare()
                    try this.ui.Update(f.ctrl, "Text", f.key == "JoyType" ? RmtJoyOutputLabel(def) : String(def))
                }
            case "timingTz":
                MainSoftData.%f.key% := def
                try this.ui.Update(f.ctrl, "SelectedIndex", 0)
                MyTimingScheduler.Rebuild()
            case "logChannels":
                RMTLogApplyChannelConfig(def)
                MainSoftData.%f.key% := RMTLogChannelConfigString()
                ; 先按新级别选中对应段，再重画明暗
                for channelDef in RMTLogChannelDefs() {
                    levelIdx := RMTLogLevelsChoice(RMTLogChannelSelected(channelDef.key))
                    for i in RMTLogLevelChoices()
                        try this.ui.Update("LogChannel_" channelDef.key "_" (i - 1), "IsChecked"
                            , (i - 1) == levelIdx ? "True" : "False")
                }
                this._PaintAllLevelSegments()
            case "uiScale":
                this._ApplySettingUiScale(def)
            case "sld":
                MainSoftData.%f.key% := def
                shown := this._ConvertSettingSliderValue(f.key, def)
                try this.ui.Update(f.ctrl, "Value", String(shown))
                if (f.HasOwnProp("val"))
                    try this.ui.Update(f.val, "Text", String(shown))
            case "varPos":
                MainSoftData.ListenVarPos := def
                pos := GetVariableMonitorPosition()
                this.ui.Update("VarMonitorXCon", "Text", String(pos.x))
                this.ui.Update("VarMonitorYCon", "Text", String(pos.y))
            case "num":
                MainSoftData.%f.key% := def
                try this.ui.Update(f.ctrl, "Text", String(def))
            case "txt":
                MainSoftData.%f.key% := def
                shown := (f.key == "LogDir") ? CMDLogPathDisplay(def) : String(def)
                try this.ui.Update(f.ctrl, "Text", shown)
                if (f.key == "L2dWakeWords")
                    L2dHost._SyncWakeWords()
            case "pwd":
                MainSoftData.%f.key% := def
                try this.ui.Update(f.ctrl, "Password", String(def))
            case "hk":
                MainSoftData.%f.key% := def
                try this.ui.Update(f.ctrl, "Text", (def == "" ? GetLang("无") : FormatHotkeyDisplay(def)))
                if (f.key == "L2dMascotHotkey" || f.key == "Pet2Hotkey")
                    BindL2dMascotHotkey()
                else if (f.key == "GlobalSearchHotkey")
                    this._ApplyGlobalSearchHotkey()
            case "theme":
                tidx := 0
                for ti, tp in AppThemeUtil.Presets {
                    if (tp.Key == "Default") {
                        tidx := ti - 1
                        break
                    }
                }
                try this.ui.Update("ThemePresetCon", "SelectedIndex", tidx)
                this.OnSettingThemeChanged("", "ThemePresetCon", "")
            case "aiProv":
                MainSoftData.AiProvider := "openai"
                try this.ui.Update("AiProviderCon", "SelectedIndex", AiAssist.ProviderIndex("openai") - 1)
                this.OnAiProviderChanged("", "AiProviderCon", "")
        }
        if (f.kind == "cmbText" && f.key == "TriggerJoyType") {
            this._RefreshJoyLtRtAsButtonText()
            PeripheralHost.Configure()
        }
    }

    ; 选择日志目录：写入配置后立即生效（LogUtil 每次写入都按当前配置取目录）。
    OnSettingLogDirBrowse(*) {
        start := RMTLogResolveDir(MainSoftData.LogDir)
        if (!DirExist(start))
            start := RmtPaths.App()
        selected := FileSelect("D", start, GetLang("日志目录"))
        if (selected == "")
            return
        MainSoftData.LogDir := CMDLogCalibrateStored(selected)
        this.ui.Update("LogDirCon", "Text", CMDLogPathDisplay(MainSoftData.LogDir))
        this.MarkSettingDirty("LogDirCon")
    }

    OnSettingAudioBrowse(field, *) {
        global MainSoftData, StartTipAudio, EndTipAudio, StopTipAudio
        current := MainSoftData.%field%
        selected := FileSelect(1, current, GetLang("选择提示音"), "音频文件 (*.wav;*.mp3;*.wma;*.aac;*.flac)|*.wav;*.mp3;*.wma;*.aac;*.flac")
        if (selected == "")
            return
        MainSoftData.%field% := selected
        if (field == "StartTipAudio")
            StartTipAudio := selected
        else if (field == "EndTipAudio")
            EndTipAudio := selected
        else
            StopTipAudio := selected
        this.ui.Update(field "Con", "Text", selected)
        this.MarkSettingDirty(field "Con")
    }

    ; 旧 0 基配置下拉：按当前选项文本保存固定编号，显示顺序可以独立调整。
    OnComboIndex0(fieldName, state, ctrl, event) {
        MainSoftData.%fieldName% := RuntimeChoice.Definitions.Has(fieldName)
            ? RuntimeChoice.Code(fieldName, this.ui.Query(ctrl)) : Integer(this.ui.Query(ctrl ">SelectedIndex"))
        this.MarkSettingDirty(ctrl)
    }

    OnTimingTimezoneChanged(state, ctrl, event) {
        idx := Integer(this.ui.Query(ctrl ">SelectedIndex"))
        if (idx >= 1 && idx <= 15)
            MainSoftData.TimingTimezone := String(idx - 1)
        else if (idx >= 16 && idx <= 27)
            MainSoftData.TimingTimezone := String(-(idx - 15))
        else
            MainSoftData.TimingTimezone := "local"
        this.MarkSettingDirty(ctrl)
        MyTimingScheduler.Rebuild()
    }

    ; 监视器旧配置保存透明度，设置页显示可见度；两个方向都用相同的换算。
    _ConvertSettingSliderValue(fieldName, value) {
        if (fieldName == "CMDTransparency" || fieldName == "VarListenTransparency")
            return 100 - Max(0, Min(100, value))
        return value
    }

    _SettingSliderInput(value, mn, mx) {
        value := Max(mn, Min(mx, Number(value)))
        return Integer(Round(value))
    }

    ; 滑块 → 写字段 + 同步数值框
    OnSettingSlider(fieldName, valName, mn, mx, state, ctrl, event) {
        v := state.Get(ctrl, "")
        if (!IsNumber(v))
            return
        v := this._SettingSliderInput(v, mn, mx)
        stored := this._ConvertSettingSliderValue(fieldName, v)
        if (MainSoftData.%fieldName% == stored)
            return
        MainSoftData.%fieldName% := stored
        if fieldName == "PeripheralScale"
            PeripheralHost.Configure()
        this.MarkSettingDirty(ctrl)
        try this.ui.Update(valName, "Text", String(v))
    }

    ; 数值框 → 写字段 + 同步滑块
    OnSettingNumText(fieldName, name, mn, mx, state, ctrl, event) {
        if (!state.Has(ctrl))
            return
        t := Trim(state[ctrl])
        if (t == "" || !IsNumber(t)) {
            try this.ui.Update(ctrl, "Text", String(this._ConvertSettingSliderValue(fieldName, MainSoftData.%fieldName%)))
            return
        }
        v := this._SettingSliderInput(t, mn, mx)
        MainSoftData.%fieldName% := this._ConvertSettingSliderValue(fieldName, v)
        if fieldName == "PeripheralScale"
            PeripheralHost.Configure()
        this.MarkSettingDirty(name)
        try this.ui.BatchUpdate([
            {ControlName: name, PropertyName: "Value", Value: String(v)},
            {ControlName: ctrl, PropertyName: "Text", Value: String(v)}])
    }

    OnSettingBoundedIntText(fieldName, mn, mx, state, ctrl, event) {
        if (!state.Has(ctrl))
            return
        t := Trim(state[ctrl])
        if (t == "" || !IsInteger(t)) {
            try this.ui.Update(ctrl, "Text", String(MainSoftData.%fieldName%))
            return
        }
        v := Max(mn, Min(mx, Integer(t)))
        ; 网络端口是即时生效项：写盘并立刻重绑监听，不进入「待应用」。
        ; 之前它会先落内存、再被标成待应用，用户看到待应用提示却又发现已经生效，前后矛盾。
        if (fieldName == "NetworkPort")
            return this._ApplyNetworkPortImmediate(v, ctrl)
        MainSoftData.%fieldName% := v
        this.MarkSettingDirty(ctrl)
        try this.ui.Update(ctrl, "Text", String(v))
    }

    ; 端口即时应用：写盘 → 同步调和监听 → 反馈结果（失败保持原端口）。
    _ApplyNetworkPortImmediate(v, ctrl) {
        old := MainSoftData.NetworkPort
        try this.ui.Update(ctrl, "Text", String(v))
        if (v == old)
            return
        MainSoftData.NetworkPort := v
        CfgWrite(v, SettingFile, SettingSection, "NetworkPort")
        try MyNetworkServer.OnConfigChanged(0, 0)
        err := ""
        try err := MyNetworkServer.GetBindError()
        if (err != "") {
            ; 绑定失败（如端口被占用）：回退到原端口并提示，避免界面值与实际监听不一致。
            MainSoftData.NetworkPort := old
            CfgWrite(old, SettingFile, SettingSection, "NetworkPort")
            try MyNetworkServer.OnConfigChanged(0, 0)
            try this.ui.Update(ctrl, "Text", String(old))
            Toast.Error(err)
            return
        }
        Toast.Success(GetLang("已保存，监听端口: ") v)
    }

    ; 缩放档位即时预览并直接落盘，不进入「待应用」状态。
    OnSettingUiScale(percent, state, ctrl, event) {
        this._ApplySettingUiScale(percent)
    }
    _ApplySettingUiScale(value) {
        oldScale := MainSoftData.UiScale
        percent := ApplyUserUiScale(value, false)
        if (percent == oldScale)
            return
        try SyncUiScaleSelector(this.ui, "ThemeUiScaleCon", percent)
        ThemeSettingGui.SyncUiScale(percent)
        XAMLHost.ApplyUiScaleToAllWindows()
        CfgWrite(percent, SettingFile, SettingSection, "UiScale")
        this._RefreshAllSettingModules()
    }

    ; 快捷键录入：复用 HotkeySettingGui 的录入链（MyEditHotkeyGui + 触发键/字串编辑器）
    OnSettingEditHotkey(fieldName, onlyTrigger, state, ctrl, event) {
        cur := MainSoftData.HasProp(fieldName) ? String(MainSoftData.%fieldName%) : ""
        showCon := HotkeyValueHolder(cur)
        keyCon := HotkeyValueHolder(cur)
        AfterSure(*) {
            newVal := keyCon.Value
            MainSoftData.%fieldName% := newVal
            if (InStr(fieldName, "Debug") == 1)
                MacroDebugHotkeys.Refresh()
            try this.ui.Update("Val_" fieldName, "Text", (newVal == "" ? GetLang("无") : FormatHotkeyDisplay(newVal)))
            if (fieldName == "L2dMascotHotkey" || fieldName == "Pet2Hotkey") {
                BindL2dMascotHotkey()
                CfgWrite(newVal, SettingFile, SettingSection, fieldName)
            } else if (fieldName == "GlobalSearchHotkey") {
                this._ApplyGlobalSearchHotkey()
            }
            this.MarkSettingDirty("Val_" fieldName)
            this._ignoreConfirmUntil := A_TickCount + 500
            try WinActivate("ahk_id " this.ui.wpfHwnd)
        }
        MyEditHotkeyGui.AfterSureAction := AfterSure
        OnOpenEditHotkeyGui(showCon, keyCon, onlyTrigger)
    }

    ; 一键套用 VS Code / JetBrains 风格调试快捷键预设
    OnApplyDebugHotkeyPreset(preset, state, ctrl, event) {
        if (preset == "jetbrains") {
            presetMap := Map(
                "DebugRunHotkey", "f9",
                "DebugStepOverHotkey", "f8",
                "DebugStepHotkey", "f7",
                "DebugStepOutHotkey", "+f8",
                "DebugRunToCursorHotkey", "!f9",
                "DebugToggleSkipHotkey", "!+f8",
                "DebugRunAllHotkey", "+f10",
                "DebugRestartHotkey", "^f5"
            )
        } else {
            presetMap := Map(
                "DebugRunHotkey", "f5",
                "DebugStepOverHotkey", "f10",
                "DebugStepHotkey", "f11",
                "DebugStepOutHotkey", "+f11",
                "DebugRunToCursorHotkey", "^f10",
                "DebugToggleSkipHotkey", "^/",
                "DebugRunAllHotkey", "^f5",
                "DebugRestartHotkey", "^+f5"
            )
        }
        for fieldName, newVal in presetMap {
            MainSoftData.%fieldName% := newVal
            try this.ui.Update("Val_" fieldName, "Text", (newVal == "" ? GetLang("无") : FormatHotkeyDisplay(newVal)))
            this.MarkSettingDirty("Val_" fieldName)
        }
        MacroDebugHotkeys.Refresh()
    }

    _ApplyAiLocalUi() {
        localModel := MainSoftData.AiProvider == "local"
        this.ui.Update("AiRemoteFields", "IsEnabled", localModel ? "False" : "True")
        this.ui.Update("AiRemoteFields", "Opacity", localModel ? "0.5" : "1")
        AiAssist.UpdateProviderHint(this.ui, MainSoftData.AiProvider)
        this.ui.Update("AiModelCon", "IsEditable", localModel ? "False" : "True")
    }

    _RefreshLocalModelList() {
        ids := AiLocalModels.AvailableModels()
        MainSoftData.AiModel := AiAssist.SelectModel(ids, MainSoftData.AiModel)
        AiAssist.FillModelList(this.ui, "AiModelCon", ids, MainSoftData.AiModel, true)
    }

    _QueueOllamaModels(*) {
        OllamaModels.Schedule(this, MainSoftData.AiProvider, "AiBaseUrlCon", "AiApiKeyCon")
    }

    ; AI：同步模型商预设，Ollama 和自定义可编辑。
    OnAiProviderChanged(state, ctrl, event, idx := unset) {
        if (this.HasOwnProp("_aiSettingsApplying") && this._aiSettingsApplying)
            return
        if (!IsSet(idx))
            idx := this.ui.Query("AiProviderCon>SelectedIndex")
        if (!IsNumber(idx))
            return
        prov := AiAssist.ProviderByIndex(Integer(idx) + 1)
        changed := MainSoftData.AiProvider != prov["id"]
        MainSoftData.AiProvider := prov["id"]
        this._ApplyAiLocalUi()
        editable := AiAssist.UrlEditable(prov["id"])
        try this.ui.Update("AiBaseUrlCon", "IsReadOnly", editable ? "False" : "True")
        try this.ui.Update("AiBaseUrlCon", "IsEnabled", editable ? "True" : "False")
        ; 初始化或重复事件保留凭据，并校正预设 URL。
        if (!changed) {
            AiAssist.EnsureDefaults()
            if (prov["id"] == "local")
                this._RefreshLocalModelList()
            this.ui.Update("AiBaseUrlCon", "Text", MainSoftData.AiApiBaseUrl)
            this._QueueOllamaModels()
            return
        }
        AiAssist.StopLocal()
        MainSoftData.AiApiBaseUrl := Trim(prov["url"])
        MainSoftData.AiApiKey := ""
        MainSoftData.AiModel := ""
        MainSoftData.AiModelList := ""
        ids := prov["id"] == "local" ? AiLocalModels.AvailableModels() : []
        if (ids.Length)
            MainSoftData.AiModel := ids[1]
        this.ui.Update("AiBaseUrlCon", "Text", MainSoftData.AiApiBaseUrl)
        this.ui.Update("AiApiKeyCon", "Password", "")
        AiAssist.FillModelList(this.ui, "AiModelCon", ids, MainSoftData.AiModel, MainSoftData.AiProvider == "local")
        this._QueueOllamaModels()
        for name in [ctrl, "AiBaseUrlCon", "AiApiKeyCon", "AiModelCon"]
            this.MarkSettingDirty(name)
    }

    ; 弹窗保存后同步扩展页，避免旧控件值在下次保存时覆盖新配置。
    _RefreshAiSettingsUi() {
        if (!this.HasOwnProp("_builtTabs") || !this._builtTabs.Has(GetTableIndexByID("Setting")))
            return
        ; 尚未加载扩展页时，首次创建会从最新配置同步表单。
        if (!this.HasOwnProp("_pendingSettings") || this._pendingSettings.Has("extensions"))
            return
        AiAssist.EnsureDefaults()
        this._aiSettingsApplying := true
        try {
            ; 扩展页预加载时复用写入的索引，避免同步回读等待整批界面更新。
            providerIndex := AiAssist.ProviderIndex() - 1
            this.ui.Update("AiProviderCon", "SelectedIndex", providerIndex)
            this.ui.Update("AiBaseUrlCon", "Text", MainSoftData.AiApiBaseUrl)
            this.ui.Update("AiApiKeyCon", "Password", MainSoftData.AiApiKey)
            if (MainSoftData.AiProvider != "local")
                AiAssist.FillModelList(this.ui, "AiModelCon", AiAssist.ModelListArr(), MainSoftData.AiModel, false)
            this.ui.Update("AiAccessCon", "SelectedIndex", MainSoftData.AiAccessMode - 1)
        } finally {
            this._aiSettingsApplying := false
        }
        this.OnAiProviderChanged("", "AiProviderCon", "", providerIndex)
        this._RefreshAllSettingModules()
    }

    _HasPendingAiKey() {
        return this.HasOwnProp("_builtTabs") && this._builtTabs.Has(GetTableIndexByID("Setting"))
            && this.HasOwnProp("_pendingSettings") && !this._pendingSettings.Has("extensions")
            && Trim(this.ui.Query("AiApiKeyCon")) != ""
    }

    ; 保存、请求前提交当前表单，覆盖键盘编辑后尚未失焦的情况。
    _CommitAiSettingsForm() {
        if (!this.HasOwnProp("_builtTabs") || !this._builtTabs.Has(GetTableIndexByID("Setting")))
            return
        ; 不读取尚未创建的输入框，防止提前保存时用空值覆盖配置。
        if (!this.HasOwnProp("_pendingSettings") || this._pendingSettings.Has("extensions"))
            return
        for pair in [["AiApiBaseUrl", "AiBaseUrlCon"], ["AiApiKey", "AiApiKeyCon"], ["AiModel", "AiModelCon"]] {
            value := Trim(this.ui.Query(pair[2]))
            if (pair[1] == "AiApiBaseUrl") {
                AiAssist.EnsureDefaults()
                value := AiAssist.UrlEditable(MainSoftData.AiProvider) ? AiAssist.NormalizeBaseUrl(value, MainSoftData.AiProvider) : MainSoftData.AiApiBaseUrl
                this.ui.Update(pair[2], "Text", value)
            }
            if (MainSoftData.%pair[1]% == value)
                continue
            MainSoftData.%pair[1]% := value
            this.MarkSettingDirty(pair[2])
        }
    }

    ; AI：模型列表（可编辑下拉）→ AiModel + 合并 AiModelList
    OnAiModelChanged(state, ctrl, event) {
        if (this.HasOwnProp("_aiSettingsApplying") && this._aiSettingsApplying)
            return
        m := Trim(this.ui.Query("AiModelCon"))
        if (MainSoftData.AiProvider == "local" && MainSoftData.AiModel != m)
            AiAssist.StopLocal()
        MainSoftData.AiModel := m
        this.MarkSettingDirty(ctrl)
        list := m
        for id in AiAssist.ModelListArr() {
            id := Trim(id)
            if (id != "" && id != m)
                list .= "," id
        }
        MainSoftData.AiModelList := list
    }

    _ApplyAiModels(ids) {
        selected := Trim(this.ui.Query("AiModelCon"))
        if (selected == "" && MainSoftData.AiProvider == "local")
            selected := MainSoftData.AiModel
        keep := AiAssist.SelectModel(ids, selected)
        list := keep
        for id in ids {
            if (id != keep)
                list .= "," id
        }
        AiAssist.FillModelList(this.ui, "AiModelCon", ids, keep, MainSoftData.AiProvider == "local")
        if (MainSoftData.AiProvider == "local" && MainSoftData.AiModel != keep)
            AiAssist.StopLocal()
        if (MainSoftData.AiModel != keep || MainSoftData.AiModelList != list) {
            MainSoftData.AiModel := keep
            MainSoftData.AiModelList := list
            this.MarkSettingDirty("AiModelCon")
        }
    }

    ; AI：拉取模型列表（仅写内存，落盘由「应用并保存」统一处理）
    OnAiRefreshModels(state, ctrl, event) {
        OllamaModels.Cancel(this)
        baseUrl := AiAssist.NormalizeBaseUrl(this.ui.Query("AiBaseUrlCon"), MainSoftData.AiProvider)
        apiKey := AiAssist.ResolveApiKey(baseUrl, this.ui.Query("AiApiKeyCon"), MainSoftData.AiProvider)
        if (apiKey == "" || baseUrl == "") {
            Toast.Warning(GetLang("请先填写 API Key 与 API URL"))
            return
        }
        try this.ui.Update("BtnAiRefreshModels", "IsEnabled", "False")
        try {
            this._ApplyAiModels(AiAssist.FetchModels(baseUrl, apiKey))
            Toast.Success(GetLang("已刷新模型列表"))
        } catch as e {
            Toast.Error(e.Message)
        } finally {
            try this.ui.Update("BtnAiRefreshModels", "IsEnabled", "True")
        }
    }

    ; ============ 设置中心：主题（预设 + 颜色 1~14）============

    ; 主题下拉：内置 + 用户主题
    OnSettingThemeChanged(state, ctrl, event) {
        if (this.HasOwnProp("_themeComboUpdating") && this._themeComboUpdating)
            return
        try {
            idx := this.ui.Query("ThemePresetCon>SelectedIndex")
            if (!IsNumber(idx))
                return
            idx := Integer(idx)
            list := AppThemeUtil.GetThemeList()
            if (idx < 0 || idx >= list.Length)
                return
            preset := list[idx + 1]
            MainSoftData.AppTheme := preset.Key
            colors := AppThemeUtil.NewColorMapFromPreset(preset)
            MainSoftData.ThemeColors := colors
            AppThemeUtil.ApplyToRuntime(colors)
            try AppThemeUtil.ApplyWinThemeToXaml(this.ui, colors)
            try Pet2Host.Configure()
            try PeripheralHost.Configure()
            this._RenderSettingPalette()
            this._UpdateSettingThemeManageButtons()
            try AppThemeUtil.SaveToToml()
            this._RefreshAllSettingModules()
        } catch as e {
            AppThemeUtil.FallBackToDefault("OnSettingThemeChanged: " e.Message)
            try AppThemeUtil.ApplyWinThemeToXaml(this.ui, MainSoftData.ThemeColors)
            try Pet2Host.Configure()
            try PeripheralHost.Configure()
            try this._RefreshSettingThemeCombo()
            try this._RenderSettingPalette()
            try this._UpdateSettingThemeManageButtons()
        }
    }

    _UpdateSettingThemeManageButtons() {
        isUser := AppThemeUtil.IsUserThemeKey(MainSoftData.AppTheme)
        try this.ui.Update("BtnSettingThemeRename", "IsEnabled", isUser ? "True" : "False")
        try this.ui.Update("BtnSettingThemeDelete", "IsEnabled", isUser ? "True" : "False")
    }

    _RefreshSettingThemeCombo() {
        this._themeComboUpdating := true
        try {
            list := AppThemeUtil.GetThemeList()
            selected := 0
            updates := [{ControlName: "ThemePresetCon", PropertyName: "ClearItems", Value: ""}]
            for index, theme in list {
                label := AppThemeUtil.ThemeDisplayName(theme)
                userThemeIndex := AppThemeUtil.IsUserThemeKey(theme.Key) ? index : 0
                colors := AppThemeUtil.NewColorMapFromPreset(theme)
                itemXaml := this._ThemeOptionXaml(label, colors, userThemeIndex)
                itemXaml := StrReplace(itemXaml, "<ComboBoxItem ", '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" ')
                updates.Push({ControlName: "ThemePresetCon", PropertyName: "AddXamlItem", Value: itemXaml})
                if (theme.Key == MainSoftData.AppTheme)
                    selected := index - 1
            }
            updates.Push({ControlName: "ThemePresetCon", PropertyName: "SelectedIndex", Value: selected})
            this.ui.BatchUpdate(updates)
            this._UpdateSettingThemeManageButtons()
        } finally this._themeComboUpdating := false
    }

    _ApplySettingThemeSelection(key, colors := "") {
        try {
            theme := AppThemeUtil.FindTheme(key)
            if (!IsObject(theme))
                theme := AppThemeUtil.GetDefaultPreset()
            if (!IsObject(colors))
                colors := AppThemeUtil.NewColorMapFromPreset(theme)
            else
                colors := AppThemeUtil.CloneColorMap(colors)
            MainSoftData.AppTheme := IsObject(theme) ? theme.Key : AppThemeUtil.DefaultThemeKey
            MainSoftData.ThemeColors := colors
            AppThemeUtil.ApplyToRuntime(colors)
            try AppThemeUtil.ApplyWinThemeToXaml(this.ui, colors)
            try Pet2Host.Configure()
            try PeripheralHost.Configure()
            this._RefreshSettingThemeCombo()
            this._RenderSettingPalette()
            try AppThemeUtil.SaveToToml()
            this._RefreshAllSettingModules()
        } catch as e {
            AppThemeUtil.FallBackToDefault("_ApplySettingThemeSelection: " e.Message)
            try AppThemeUtil.ApplyWinThemeToXaml(this.ui, MainSoftData.ThemeColors)
            try Pet2Host.Configure()
            try PeripheralHost.Configure()
            try this._RefreshSettingThemeCombo()
            try this._RenderSettingPalette()
        }
    }

    OnSettingThemeNew(state, ctrl, event) {
        result := RmtDialog.Input(GetLang("请输入主题名称"), GetLang("新建主题"), GetLang("自定义"))
        if (result.Result = "Cancel" || Trim(result.Value) = "")
            return
        try {
            colors := AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.GetDefaultPreset())
            key := AppThemeUtil.CreateUserTheme(Trim(result.Value), colors, AppThemeUtil.DefaultThemeKey)
            this._ApplySettingThemeSelection(key, colors)
        } catch as e {
            AppThemeUtil.FallBackToDefault("OnSettingThemeNew: " e.Message)
            try this._RefreshSettingThemeCombo()
        }
    }

    OnSettingThemeRename(state, ctrl, event) {
        if (!AppThemeUtil.IsUserThemeKey(MainSoftData.AppTheme))
            return
        theme := AppThemeUtil.FindTheme(MainSoftData.AppTheme)
        curName := IsObject(theme) && theme.HasProp("Name") ? theme.Name : AppThemeUtil.UserThemeStem(MainSoftData.AppTheme)
        result := RmtDialog.Input(GetLang("请输入主题名称"), GetLang("重命名"), curName)
        if (result.Result = "Cancel" || Trim(result.Value) = "")
            return
        AppThemeUtil.RenameUserTheme(MainSoftData.AppTheme, Trim(result.Value))
        this._RefreshSettingThemeCombo()
        try AppThemeUtil.SaveToToml()
    }

    OnSettingThemeDelete(state, ctrl, event) {
        if (!AppThemeUtil.IsUserThemeKey(MainSoftData.AppTheme))
            return
        theme := AppThemeUtil.FindTheme(MainSoftData.AppTheme)
        name := IsObject(theme) ? AppThemeUtil.ThemeDisplayName(theme) : AppThemeUtil.UserThemeStem(MainSoftData.AppTheme)
        if (!RmtDialog.Confirm(Format(GetLang("确定删除主题「{}」吗？"), name), GetLang("删除确认"), this.ui.wpfHwnd))
            return
        AppThemeUtil.DeleteUserTheme(MainSoftData.AppTheme)
        this._ApplySettingThemeSelection(AppThemeUtil.DefaultThemeKey)
    }

    ; 刷色值框/色块；仅用户主题可点。改内置时先另存。
    _RenderSettingPalette() {
        if (!(MainSoftData.HasProp("ThemeColors") && IsObject(MainSoftData.ThemeColors)))
            return
        if AppThemeUtil.IsUserThemeKey(MainSoftData.AppTheme) {
            for index, theme in AppThemeUtil.GetThemeList() {
                if (theme.Key != MainSoftData.AppTheme)
                    continue
                for i, key in this._ThemePreviewKeys()
                    try this.ui.Update(this._ThemePreviewName(index, i), "Background", AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, key))
                break
            }
        }
        for i, entry in AppThemeUtil.BuildPalette(MainSoftData.ThemeColors) {
            try this.ui.Update("PaletteText_" i, "Text", entry.Color)
            try this.ui.Update("PalettePreview_" i, "Background", entry.Color)
            ; 内置也可点：点击后先另存为用户主题再取色
            try this.ui.Update("PalettePreview_" i, "Cursor", "Hand")
            try this.ui.Update("PalettePreview_" i, "IsHitTestVisible", "True")
        }
    }

    _EnsureSettingEditableTheme() {
        if (AppThemeUtil.IsEditableTheme(MainSoftData.AppTheme))
            return true
        result := RmtDialog.Input(GetLang("请输入主题名称"), GetLang("另存为"), GetLang("自定义"))
        if (result.Result = "Cancel" || Trim(result.Value) = "")
            return false
        key := AppThemeUtil.CreateUserTheme(Trim(result.Value), MainSoftData.ThemeColors, MainSoftData.AppTheme)
        MainSoftData.AppTheme := key
        MainSoftData.ThemeColors := AppThemeUtil.CloneColorMap(MainSoftData.ThemeColors)
        this._RefreshSettingThemeCombo()
        try AppThemeUtil.SaveToToml()
        return true
    }

    ; 取色：用户主题直接改；内置先另存为用户主题
    OnSettingPickColor(slot, state, ctrl, event) {
        if (!(MainSoftData.HasProp("ThemeColors") && IsObject(MainSoftData.ThemeColors)))
            return
        if (!this._EnsureSettingEditableTheme())
            return
        key := "Theme_Color" Format("{:02}", slot)
        cur := MainSoftData.ThemeColors.Has(key) ? MainSoftData.ThemeColors[key] : "#FF000000"
        result := XColorPicker.Show({Title: GetLang("颜色") slot, DefaultColor: cur, Owner: this.ui.wpfHwnd, Modal: true})
        if (result.Status != "OK")
            return
        MainSoftData.ThemeColors[key] := AppThemeUtil.NormalizeArgb(result.Color)
        AppThemeUtil.ApplyToRuntime(MainSoftData.ThemeColors)
        try AppThemeUtil.ApplyWinThemeToXaml(this.ui, MainSoftData.ThemeColors)
        try Pet2Host.Configure()
        try PeripheralHost.Configure()
        this._RenderSettingPalette()
        this._UpdateSettingThemeManageButtons()
        try AppThemeUtil.SaveToToml()
        this._RefreshAllSettingModules()
    }

    ; ============ 设置中心：右键菜单有序列表 ============

    _CtxItemLabel(key) {
        static m := Map("Edit", "编辑", "Skip", "跳过指令", "Debug", "调试起点", "Insert", "插入指令", "Copy", "复制", "SharedCopy", "共享复制", "Paste", "粘贴", "Delete", "删除", "Add", "添加指令", "BranchCopy", "复制", "BranchSharedCopy", "共享复制")
        if (key == "Separator")
            return "───────"
        return m.Has(key) ? GetLang(m[key]) : key
    }

    _InitCtxLists() {
        this._ctxGenAll := ["Edit", "Skip", "Debug", "Insert", "Copy", "SharedCopy", "Paste", "Delete", "Separator"]
        this._ctxBranchAll := ["Add", "BranchCopy", "BranchSharedCopy", "Paste", "Delete", "Separator"]
        defGen := ["Edit", "Skip", "Debug", "Separator", "Insert", "Separator", "Copy", "SharedCopy", "Paste", "Separator", "Delete"]
        defBranch := ["Add", "Separator", "BranchCopy", "BranchSharedCopy", "Paste", "Separator", "Delete"]
        gRaw := MainSoftData.HasProp("GeneralContextMenu") ? MainSoftData.GeneralContextMenu : ""
        bRaw := MainSoftData.HasProp("BranchContextMenu") ? MainSoftData.BranchContextMenu : ""
        this._ctxGenActive := this._ParseCtxList(gRaw, defGen)
        this._ctxBranchActive := this._ParseCtxList(bRaw, defBranch)
        this._RebuildCtxAvail()
    }

    _ParseCtxList(raw, def) {
        out := []
        if (Trim(String(raw)) == "") {
            for k in def
                out.Push(k)
            return out
        }
        for k in StrSplit(String(raw), ",") {
            k := Trim(k)
            if (k != "")
                out.Push(k)
        }
        return out
    }

    _InArr(arr, v) {
        for x in arr {
            if (x == v)
                return true
        }
        return false
    }

    ; 可用项目 = 全集里未出现在显示项目的项；分隔线始终可用（可重复添加、不被消耗）
    _RebuildCtxAvail() {
        this._ctxGenAvail := []
        for k in this._ctxGenAll {
            if (k == "Separator" || !this._InArr(this._ctxGenActive, k))
                this._ctxGenAvail.Push(k)
        }
        this._ctxBranchAvail := []
        for k in this._ctxBranchAll {
            if (k == "Separator" || !this._InArr(this._ctxBranchActive, k))
                this._ctxBranchAvail.Push(k)
        }
    }

    _RenderOneCtxList(listId, arr) {
        try this.ui.Update(listId, "ClearItems", "")
        for k in arr
            try this.ui.Update(listId, "AddItem", this._CtxItemLabel(k))
    }

    _RenderCtxLists(reselId := "", reselIdx := -1, sync := true) {
        this._RebuildCtxAvail()
        this._RenderOneCtxList("GenActiveList", this._ctxGenActive)
        this._RenderOneCtxList("GenAvailList", this._ctxGenAvail)
        this._RenderOneCtxList("BranchActiveList", this._ctxBranchActive)
        this._RenderOneCtxList("BranchAvailList", this._ctxBranchAvail)
        if (sync)
            this._SyncCtxConfig()
        if (reselId != "" && reselIdx >= 0)
            try this.ui.Update(reselId, "SelectedIndex", String(reselIdx))
    }

    ; 显示项目 → 配置键（CSV）；SharedCopy 由两份列表派生
    _SyncCtxConfig() {
        MainSoftData.GeneralContextMenu := this._JoinCtxList(this._ctxGenActive)
        MainSoftData.BranchContextMenu := this._JoinCtxList(this._ctxBranchActive)
        MainSoftData.SharedCopy := (this._InArr(this._ctxGenActive, "SharedCopy") || this._InArr(this._ctxBranchActive, "BranchSharedCopy"))
    }

    _JoinCtxList(arr) {
        s := ""
        for i, k in arr
            s .= (i > 1 ? "," : "") k
        return s
    }

    _CtxSelIdx(listId) {
        raw := this.ui.Query(listId ">SelectedIndex")
        return IsNumber(raw) ? Integer(raw) : -1
    }

    OnCtxMove(dir, which, state, ctrl, event) {
        listId := (which == "gen") ? "GenActiveList" : "BranchActiveList"
        active := (which == "gen") ? this._ctxGenActive : this._ctxBranchActive
        sel := this._CtxSelIdx(listId)
        if (sel < 0 || sel >= active.Length)
            return
        ai := sel + 1
        if (dir == "up") {
            if (ai <= 1)
                return
            tmp := active[ai]
            active[ai] := active[ai - 1]
            active[ai - 1] := tmp
            this._RenderCtxLists(listId, ai - 2)
        } else {
            if (ai >= active.Length)
                return
            tmp := active[ai]
            active[ai] := active[ai + 1]
            active[ai + 1] := tmp
            this._RenderCtxLists(listId, ai)
        }
    }

    OnCtxAdd(which, state, ctrl, event) {
        isGen := (which == "gen")
        avail := isGen ? this._ctxGenAvail : this._ctxBranchAvail
        active := isGen ? this._ctxGenActive : this._ctxBranchActive
        availId := isGen ? "GenAvailList" : "BranchAvailList"
        activeId := isGen ? "GenActiveList" : "BranchActiveList"
        sel := this._CtxSelIdx(availId)
        if (sel < 0 || sel >= avail.Length)
            return
        item := avail[sel + 1]
        actSel := this._CtxSelIdx(activeId)
        insertAt := (actSel >= 0 && actSel < active.Length) ? actSel + 2 : active.Length + 1
        active.InsertAt(insertAt, item)
        if (item != "Separator")
            avail.RemoveAt(sel + 1)
        this._RenderCtxLists(activeId, insertAt - 1)
    }

    OnCtxRemove(which, state, ctrl, event) {
        isGen := (which == "gen")
        active := isGen ? this._ctxGenActive : this._ctxBranchActive
        activeId := isGen ? "GenActiveList" : "BranchActiveList"
        sel := this._CtxSelIdx(activeId)
        if (sel < 0 || sel >= active.Length)
            return
        active.RemoveAt(sel + 1)
        newSel := (sel > 0) ? sel - 1 : (active.Length > 0 ? 0 : -1)
        this._RenderCtxLists(activeId, newSel)
    }

    OnIntEdit(fieldName, state, ctrl, event) {
        v := Trim(this.ui.Query(ctrl))
        if (v != "" && IsInteger(v)) {
            MainSoftData.%fieldName% := Integer(v)
            this.MarkSettingDirty(ctrl)
        }
    }

    ; 桌宠数值项：范围外钳回边界并回写控件，避免「输了没反应」。
    OnPetIntEdit(fieldName, mn, mx, state, ctrl, event) {
        v := Trim(this.ui.Query(ctrl))
        if (!IsInteger(v))
            return
        MainSoftData.%fieldName% := Max(mn, Min(mx, Integer(v)))
        try this.ui.Update(ctrl, "Text", String(MainSoftData.%fieldName%))
        ; 宿主只在启动时算一次尺寸，大小改了要重开才看得见
        if (fieldName == "L2dScale")
            try L2dHost.ApplyScale()
        if (fieldName == "Pet2Scale" && Pet2Host.Enabled)
            Pet2Host.ApplyScale()
        this.MarkSettingDirty(ctrl)
    }

    OnVariableMonitorPosition(*) {
        x := Trim(this.ui.Query("VarMonitorXCon")), y := Trim(this.ui.Query("VarMonitorYCon"))
        if (!IsInteger(x) || !IsInteger(y))
            return
        MainSoftData.ListenVarPos := Integer(x) "π" Integer(y)
        this.MarkSettingDirty("VarMonitorXCon")
    }

    _PetMicItem(label) {
        text := this._XmlEsc(label)
        return '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' text '" ToolTip="' text '"/>'
    }

    _SamePetMics(choices) {
        old := this._petMics
        if (old.selected != choices.selected || old.ids.Length != choices.ids.Length)
            return false
        for i, id in choices.ids
            if (old.ids[i] !== id || old.names[i] !== choices.names[i])
                return false
        return true
    }

    RefreshPetMics(reopen := true, *) {
        this._petMicUpdating := true
        try {
            choices := PetMicrophones.Choices()
            ; 自动检查不重建未变化的下拉框。手动刷新仍重新打开设备。
            if (!reopen && this._SamePetMics(choices))
                return
            updates := [{ControlName: "CmbL2dMic", PropertyName: "ClearItems", Value: ""}]
            for label in choices.names
                updates.Push({ControlName: "CmbL2dMic", PropertyName: "AddXamlItem", Value: this._PetMicItem(label)})
            updates.Push({ControlName: "CmbL2dMic", PropertyName: "SelectedIndex", Value: choices.selected - 1})
            updates.Push({ControlName: "CmbL2dMic", PropertyName: "ToolTip", Value: choices.names[choices.selected]})
            this._petMics := choices
            this.ui.BatchUpdate(updates)
        } finally this._petMicUpdating := false
        if (reopen)
            PetMicrophones.Apply(PetMicrophones.Current())
    }

    OnPetMicSelected(state, ctrl, event) {
        if (this.HasOwnProp("_petMicUpdating") && this._petMicUpdating)
            return
        index := this.ui.Query(ctrl ">SelectedIndex")
        if (!IsInteger(index) || index < 0 || index >= this._petMics.ids.Length)
            return
        n := Integer(index) + 1
        this._petMics.selected := n
        id := this._petMics.ids[n]
        if (id = PetMicrophones.Current())
            return
        PetMicrophones.Apply(id)
        this.ui.Update(ctrl, "ToolTip", this._petMics.names[n])
        this.MarkSettingDirty(ctrl)
    }

    _ProbeOcrSettings(reprobe := true) {
        if (reprobe || !this.HasOwnProp("_ocrStates") || !this._ocrStates.Count) {
            this._ocrStates := Map()
            for engine in OcrLanguages.Engines
                this._ocrStates[engine] := OcrLanguages.Probe(engine)
        }
        engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        state := this._ocrStates[engine]
        this._ocrLanguageChoices := OcrLanguages.Choices(state)
        this._ocrLanguageIndex := 0
        for index, choice in this._ocrLanguageChoices
            if choice.key = OcrLanguages.Selected(engine)
                this._ocrLanguageIndex := index - 1
        return state
    }

    _OcrTip(state) {
        if state.reason != "" {
            if (state.engine != "RapidOCR" && this._ocrStates["RapidOCR"].reason == ""
                && state.engine == RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue))
                return state.reason " " Format(GetLang("{} 不可用，临时使用 {}。"), state.engine, "RapidOCR")
            return state.reason
        }
        return state.notice != "" ? state.notice : GetLang("刷新 OCR 引擎和识别语言")
    }

    _OcrEngineItem(engine) {
        state := this._ocrStates[engine]
        disabled := state.reason != ""
        attrs := disabled ? ' IsEnabled="False" ToolTipService.ShowOnDisabled="True"' : ""
        label := engine (disabled ? " (" GetLang("不可用") ")" : "")
        tip := disabled || state.notice != "" ? this._OcrTip(state) : GetLang(this._ocrDescriptions[engine])
        return '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' this._XmlEsc(label) '"' attrs ' ToolTip="' this._XmlEsc(tip) '"/>'
    }

    _OcrLanguageItem(choice) {
        attrs := choice.HasOwnProp("missing") ? ' IsEnabled="False"' : ""
        return '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' this._XmlEsc(choice.label) '"' attrs '/>'
    }

    _RefreshOcrLanguage(manual := false, refreshEngines := true, *) {
        ; 设置页按需创建；未打开时由 BuildSettingTab 读取最新引擎和语言。
        if (!this.HasOwnProp("_builtTabs") || !this._builtTabs.Has(GetTableIndexByID("Setting")))
            return
        this._ocrLanguageUpdating := true
        try {
            state := this._ProbeOcrSettings(refreshEngines)
            engine := state.engine
            updates := []
            if (refreshEngines) {
                updates.Push({ControlName: "CmbOCRType", PropertyName: "ClearItems", Value: ""})
                for index, name in OcrLanguages.Engines {
                    updates.Push({ControlName: "CmbOCRType", PropertyName: "AddXamlItem", Value: this._OcrEngineItem(name)})
                    if name == engine
                        selected := index - 1
                }
                updates.Push({ControlName: "CmbOCRType", PropertyName: "SelectedIndex", Value: selected})
            }
            langKey := ""
            for choice in this._ocrLanguageChoices
                langKey .= choice.key "|" choice.label "|" (choice.HasOwnProp("missing") ? "1" : "0") "`n"
            if (refreshEngines || !this.HasOwnProp("_ocrLangItemsKey") || this._ocrLangItemsKey !== langKey) {
                updates.Push({ControlName: "CmbOCRLanguage", PropertyName: "ClearItems", Value: ""})
                for choice in this._ocrLanguageChoices
                    updates.Push({ControlName: "CmbOCRLanguage", PropertyName: "AddXamlItem", Value: this._OcrLanguageItem(choice)})
                this._ocrLangItemsKey := langKey
            }
            updates.Push({ControlName: "CmbOCRLanguage", PropertyName: "IsEnabled", Value: state.reason == "" ? "True" : "False"})
            updates.Push({ControlName: "CmbOCRLanguage", PropertyName: "ToolTip", Value: this._OcrTip(state)})
            if (refreshEngines)
                updates.Push({ControlName: "CmbOCRModel", PropertyName: "SelectedIndex", Value: OcrLanguages.RapidIndex(MainSoftData.RapidOcrModel) - 1})
            updates.Push({ControlName: "CmbOCRLanguage", PropertyName: "SelectedIndex", Value: this._ocrLanguageIndex})
            if (this._settingSearchActive)
                this._ApplySettingSearch(this.ui.Query("SetSearch"), updates)
            else {
                updates.Push({ControlName: "SetRow_CmbOCRModel", PropertyName: "Visibility", Value: OcrLanguages.IsRapid(engine) ? "Visible" : "Collapsed"})
                updates.Push({ControlName: "SetRow_CmbOcrLayout", PropertyName: "Visibility", Value: ToolOcrLayout.Supported(engine) ? "Visible" : "Collapsed"})
                this.ui.BatchUpdate(updates)
            }
        } catch as e {
            RMTLog.Write("plugin", "ERROR", Format("OCR 引擎切换刷新失败: {} ({})", e.Message, e.What))
            Toast.Warning(GetLang("OCR 引擎切换失败") ": " e.Message)
            return
        } finally this._ocrLanguageUpdating := false
        if (state.reason != "")
            RMTLog.Write("plugin", "WARN", Format("OCR 引擎不可用 engine={} reason={}", engine, state.reason))
        if manual {
            if (state.reason != "" || state.notice != "")
                Toast.Warning(this._OcrTip(state))
            else
                Toast.Success(GetLang("已刷新 OCR 引擎和识别语言"))
        }
    }

    OnOcrModel(state, ctrl, event) {
        if ((this.HasOwnProp("_ocrLanguageUpdating") && this._ocrLanguageUpdating) || !OcrLanguages.IsRapid())
            return
        index := this.ui.Query(ctrl ">SelectedIndex")
        if (!IsInteger(index) || index < 0 || index >= OcrLanguages.RapidModels.Length)
            return
        model := OcrLanguages.RapidModels[Integer(index) + 1]
        if (model == MainSoftData.RapidOcrModel)
            return
        if !RmtExtensionCatalog.RapidModelReady(model) {
            this.ui.Update(ctrl, "SelectedIndex", OcrLanguages.RapidIndex(MainSoftData.RapidOcrModel) - 1)
            Toast.Warning(GetLang("请先在“扩展与下载”的 OCR 页下载该模型。"))
            return
        }
        MainSoftData.RapidOcrModel := model
        this._RefreshOcrLanguage()
        this.MarkSettingDirty(ctrl)
    }

    OnOcrLanguage(state, ctrl, event) {
        if (this.HasOwnProp("_ocrLanguageUpdating") && this._ocrLanguageUpdating)
            return
        index := this.ui.Query(ctrl ">SelectedIndex")
        choices := this._ocrLanguageChoices
        if (!IsInteger(index) || index < 0 || index >= choices.Length)
            return
        engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        field := engine == "Tesseract OCR" ? "TesseractOcrLanguage" : engine == "Windows OCR" ? "WindowsOcrLanguage" : ""
        if (field == "" || MainSoftData.%field% = choices[Integer(index) + 1].key)
            return
        if choices[Integer(index) + 1].HasOwnProp("missing")
            return
        MainSoftData.%field% := choices[Integer(index) + 1].key
        this._RefreshOcrLanguage()
        this.MarkSettingDirty("CmbOCRLanguage")
    }

    OnTextEdit(fieldName, state, ctrl, event) {
        global StartTipAudio, EndTipAudio, StopTipAudio
        if (fieldName == "LogDir") {
            MainSoftData.LogDir := CMDLogStoreFromUserText(this.ui.Query(ctrl))
            try this.ui.Update(ctrl, "Text", CMDLogPathDisplay(MainSoftData.LogDir))
            this.MarkSettingDirty(ctrl)
            return
        }
        MainSoftData.%fieldName% := this.ui.Query(ctrl)
        if ((fieldName == "AiApiBaseUrl" || fieldName == "AiApiKey") && MainSoftData.AiProvider == "ollama") {
            if (fieldName == "AiApiBaseUrl") {
                MainSoftData.AiApiBaseUrl := AiRequestPolicy.OllamaUrl(MainSoftData.AiApiBaseUrl)
                this.ui.Update(ctrl, "Text", MainSoftData.AiApiBaseUrl)
            }
            this._QueueOllamaModels()
        }
        if (fieldName == "StartTipAudio")
            StartTipAudio := MainSoftData.StartTipAudio
        else if (fieldName == "EndTipAudio") {
            EndTipAudio := MainSoftData.EndTipAudio
        } else if (fieldName == "StopTipAudio")
            StopTipAudio := MainSoftData.StopTipAudio
        else if (fieldName == "L2dWakeWords")
            L2dHost._SyncWakeWords()   ; 唤醒词一改就重建 KWS 关键词集
        this.MarkSettingDirty(ctrl)
    }

    _RefreshYoloSettings(rebuild := false) {
        choices := Yolo.Devices
        MainSoftData.YoloDevice := Yolo.Device(MainSoftData.YoloDevice)
        selected := CurrentCommandChoiceIndex(MainSoftData.YoloDevice, choices)
        if (!rebuild && this.HasOwnProp("_yoloChoices") && (this._yoloChoices == choices
            || (choices.Length == 2 && this._yoloChoices.Length == 2))) {
            this.ui.Update("YoloDeviceCon", "SelectedIndex", selected)
            return
        }
        this._yoloChoices := choices
        updates := [{ControlName: "YoloDeviceCon", PropertyName: "ClearItems", Value: ""}]
        for name in choices
            updates.Push({ControlName: "YoloDeviceCon", PropertyName: "AddXamlItem", Value: '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' this._XmlEsc(GetLang(name)) '"/>'})
        updates.Push({ControlName: "YoloDeviceCon", PropertyName: "SelectedIndex", Value: selected})
        this.ui.BatchUpdate(updates)
    }

    OnYoloSettingChoice(state, ctrl, event) {
        if (this.HasOwnProp("_setModLock") && this._setModLock)
            return
        index := this.ui.Query(ctrl ">SelectedIndex")
        choices := this._yoloChoices
        if (!IsInteger(index) || index < 0 || index >= choices.Length || choices[index+1] == MainSoftData.YoloDevice)
            return
        MainSoftData.YoloDevice := choices[index+1]
        this.MarkSettingDirty(ctrl)
    }

    OnTranslateSettingChoice(field, choices, state, ctrl, event) {
        if (this.HasOwnProp("_setModLock") && this._setModLock)
            return
        index := this.ui.Query(ctrl ">SelectedIndex")
        if (!IsInteger(index) || index < 0 || index >= choices.Length)
            return
        MainSoftData.%field% := choices[index+1]
        this.ui.Update("TranslateTargetCustomHost", "Visibility", MainSoftData.TranslateTarget == "自定义" ? "Visible" : "Collapsed")
        this.ui.Update("TranslateDeviceCon", "IsEnabled", TranslateCommand.IsLocal(MainSoftData.TranslateEngine) ? "True" : "False")
        this.MarkSettingDirty(ctrl)
    }

    _RefreshTranslateSettingsUi() {
        this.ui.BatchUpdate([
            {ControlName:"TranslateTargetCon", PropertyName:"SelectedIndex", Value:CurrentCommandChoiceIndex(MainSoftData.TranslateTarget, TranslateCommand.Targets)},
            {ControlName:"TranslateTargetCustomCon", PropertyName:"Text", Value:MainSoftData.TranslateTargetCustom},
            {ControlName:"TranslateTargetCustomHost", PropertyName:"Visibility", Value:MainSoftData.TranslateTarget == "自定义" ? "Visible" : "Collapsed"},
            {ControlName:"TranslateEngineCon", PropertyName:"SelectedIndex", Value:CurrentCommandChoiceIndex(MainSoftData.TranslateEngine, TranslateCommand.Engines)},
            {ControlName:"TranslateDeviceCon", PropertyName:"SelectedIndex", Value:CurrentCommandChoiceIndex(MainSoftData.TranslateDevice, TranslateCommand.Devices)},
            {ControlName:"TranslateDeviceCon", PropertyName:"IsEnabled", Value:TranslateCommand.IsLocal(MainSoftData.TranslateEngine) ? "True" : "False"},
            {ControlName:"TranslateGlossarySummary", PropertyName:"Text", Value:Format(GetLang("已配置 {} 条术语"), TranslateCommand.ParseGlossary(MainSoftData.TranslateGlossary).Length)}])
    }

    OnTranslateGlossary(*) {
        if (!this.HasOwnProp("_translateGlossaryGui"))
            this._translateGlossaryGui := TranslateGlossaryGui()
        this._translateGlossaryGui.ShowItems(TranslateCommand.ParseGlossary(MainSoftData.TranslateGlossary), this._SaveTranslateGlossary.Bind(this), this.ui.wpfHwnd)
    }

    _SaveTranslateGlossary(items) {
        MainSoftData.TranslateGlossary := JSON.stringify(items, 0)
        this._RefreshTranslateSettingsUi()
        this.MarkSettingDirty("TranslateGlossarySummary")
    }

    ; 论坛分享：退出登录 —— 清空本机凭据（论坛侧那条密钥不撤销，用户可自行去 个人设置 → 应用 撤销）
    OnShareLogoutClick(state, ctrl, event) {
        if (this._shareLoginTick != "") {              ; 正在等授权：一并取消
            SetTimer(this._shareLoginTick, 0)
            this._shareLoginTick := ""
            try GetDiscourse().CancelUserAuth()
        }
        SetShareAuth("", "")
        this._SetShareLoginState(this._ShareLoginStateText())
    }

    ; ---- 论坛分享：浏览器授权登录（Discourse /user-api-key/new） ----
    ; 点按钮 → C# 起本地固定端口监听 + 打开浏览器授权页 → 轮询 GetAuthState()，
    ; 2 = 已用 RSA 私钥解出 key → 写 TOML → 再用 key 打 /session/current.json 校验并显示用户名。
    ; 前置条件：站点后台 allowed_user_api_auth_redirects 必须逐字包含
    ;   http://127.0.0.1:38471/authcb（另 :38472 / :38473 是端口被占时的顺延位），
    ;   该设置不支持通配符，端口必须与 C# 的 AuthCallbackPorts 一致。
    OnShareLoginClick(state, ctrl, event) {
        if (this._shareLoginTick != "") {              ; 等待中再点 = 取消
            SetTimer(this._shareLoginTick, 0)
            this._shareLoginTick := ""
            try GetDiscourse().CancelUserAuth()
            this._SetShareLoginState(this._ShareLoginStateText())
            return
        }
        try GetDiscourse().BeginUserAuth(GetShareServerUrl())
        catch as e {
            this._SetShareLoginState(GetLang("无法开始授权：") . e.Message)
            return
        }
        this._SetShareLoginState(GetLang("已打开浏览器，请登录论坛并点「授权」…（再点本按钮可取消）"))
        this._shareLoginTick := ObjBindMethod(this, "PollShareLogin")
        SetTimer(this._shareLoginTick, 300)
    }

    PollShareLogin() {
        st := 0
        try st := Integer(GetDiscourse().GetAuthState())
        catch as e {
            SetTimer(this._shareLoginTick, 0)
            this._shareLoginTick := ""
            this._SetShareLoginState(GetLang("授权失败：") . e.Message)
            return
        }
        if (st = 1)                                   ; 1 = 仍在等回调（C# 侧 5 分钟超时）
            return
        SetTimer(this._shareLoginTick, 0)
        this._shareLoginTick := ""
        if (st != 2) {
            this._SetShareLoginState(this._ShareLoginStateText())
            return
        }
        raw := "", err := ""
        try raw := GetDiscourse().TakeAuthResult()
        try err := GetDiscourse().GetAuthError()
        key := ""
        if (raw != "" && RegExMatch(raw, '"key"\s*:\s*"([^"]+)"', &m))
            key := m[1]
        if (key == "") {
            if (err == "")
                err := GetLang("授权页未返回凭据")
            this._SetShareLoginState(GetLang("授权失败：") . err)
            return
        }
        ; 用户密钥模式：用户名必须留空（C# 的 ApplyAuth 据此发 User-Api-Key 而非 Api-Key）
        SetShareAuth("", key)
        this._SetShareLoginState(GetLang("已授权，正在校验…"))
        this.StartShareVerify(key)
    }

    ; 用刚拿到的 key 打一次 /session/current.json：既确认凭据可用，也顺带取回用户名显示
    StartShareVerify(key) {
        if (this._shareVerifyTick != "")
            return
        try GetDiscourse().SetAuth("", key)
        try GetDiscourse().BeginGetTextAuth(GetShareServerUrl() . "/session/current.json")
        this._shareVerifyTick := ObjBindMethod(this, "PollShareVerify")
        SetTimer(this._shareVerifyTick, 400)
    }

    PollShareVerify() {
        st := 0
        try st := Integer(GetDiscourse().GetTextAuthState())
        catch {
            SetTimer(this._shareVerifyTick, 0)
            this._shareVerifyTick := ""
            this._SetShareLoginState(GetLang("已保存凭据（未能校验）"))
            return
        }
        if (st = 1)
            return
        SetTimer(this._shareVerifyTick, 0)
        this._shareVerifyTick := ""
        body := ""
        if (st = 2)
            try body := GetDiscourse().TakeTextAuthResult()
        if (body != "" && RegExMatch(body, '"username"\s*:\s*"([^"]+)"', &m))
            this._SetShareLoginState(GetLang("已登录：") . m[1])
        else
            this._SetShareLoginState(GetLang("凭据已保存，但校验未通过（可能已在论坛被撤销）"))
    }

    ; 状态行初始文案：只读 TOML，不联网（启动时不发请求；校验只在点「登录论坛」后做）
    _ShareLoginStateText() {
        if (GetShareApiKey() == "")
            return GetLang("未登录")
        u := GetShareApiUser()
        return (u != "") ? GetLang("已登录（管理员 Key）：") . u : GetLang("已登录")
    }

    _SetShareLoginState(text) {
        try this.ui.Update("TxtShareLoginState", "Text", text)
    }

    ; §11 背景图：浏览选择图片文件（写入配置，保存后重启生效）
    OnBackImageBrowse(state, ctrl, event) {
        path := FileSelect(1, , GetLang("选择背景图片"), "图片 (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp)|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp")
        if (path == "")
            return
        MainSoftData.BackImagePath := path
        this.ui.Update("EditBackImage", "Text", path)
        this.MarkSettingDirty("EditBackImage")
        this._SyncRestartField("BackImage")
    }

    OnBackImageClear(state, ctrl, event) {
        MainSoftData.BackImagePath := ""
        this.ui.Update("EditBackImage", "Text", "")
        this.MarkSettingDirty("EditBackImage")
        this._SyncRestartField("BackImage")
    }

    OnCheckEdit(fieldName, state, ctrl, event) {
        MainSoftData.%fieldName% := this.ui.Query(ctrl) == "True"
        if (fieldName == "PeripheralShowPet") {
            PeripheralHost.Configure()
            this.MarkSettingDirty(ctrl)
            return
        }
        if (fieldName == "ShowPet2") {
            Pet2Host.ApplyEnabled(MainSoftData.ShowPet2)
            CfgWrite(MainSoftData.ShowPet2 ? 1 : 0, SettingFile, SettingSection, "ShowPet2")
            this._RefreshAllSettingModules()
            return
        }
        if (SubStr(fieldName, 1, 4) == "Pet2") {
            if (fieldName == "Pet2ShowButtons")
                L2dButtons.Second.ApplyShowButtons(MainSoftData.Pet2ShowButtons)
            else
                Pet2Host.Configure()
            this.MarkSettingDirty(ctrl)
            return
        }
        if (fieldName == "ShowL2dMascot") {
            L2dHost.ApplyEnabled(MainSoftData.ShowL2dMascot)
            CfgWrite(MainSoftData.ShowL2dMascot ? 1 : 0, SettingFile, SettingSection, "ShowL2dMascot")
            this._RefreshAllSettingModules()
            return
        }
        ; 桌宠的三个即时开关：按钮条、唤醒词、出声，改完当场生效，不用重启
        if (fieldName == "L2dShowButtons") {
            L2dButtons.First.ApplyShowButtons(MainSoftData.L2dShowButtons)
            this.MarkSettingDirty(ctrl)
            return
        }
        if (fieldName == "L2dWake") {
            L2dHost._SyncWakeWords()
            this.MarkSettingDirty(ctrl)
            return
        }
        if (fieldName == "L2dBarge" && !MainSoftData.L2dBarge)
            L2dChat.StopBarge()
        if (fieldName == "L2dTtsEnabled") {
            try TtsVoiceShared().SetEnabled(MainSoftData.L2dTtsEnabled)
            this.MarkSettingDirty(ctrl)
            return
        }
        this.MarkSettingDirty(ctrl)
        if (fieldName == "ShowMacroGroups")
            this._ApplyMacroGroupsVisibility()
        if (fieldName == "SplitBranch")
            this._ApplySplitBranch()
        if (fieldName == "CMDShowKeys" && IsSet(MyCMDTipGui) && IsObject(MyCMDTipGui))
            MyCMDTipGui.ApplySettings()
        if (fieldName == "MonitorHideFromRemote")
            ApplyMonitorCaptureMode()
        if (fieldName == "VarListenInteractive" && IsSet(MyVarListenGui) && IsObject(MyVarListenGui))
            MyVarListenGui.ApplySettings()
        if (fieldName == "IsDataReport") {
            RmtUpdate.SyncHelp()
            ReportRMTStatus("online-enabled")
        }
        if (fieldName == "EnableStatusReport" && MainSoftData.EnableStatusReport)
            ReportRMTStatus("online-enabled")
        if (fieldName == "RegisterCliCommand") {
            if (MainSoftData.RegisterCliCommand)
                RmtRegisterCliCommand()
            else
                RmtUnregisterCliCommand()
        }
    }

    _ApplySplitBranch() {
        if (this.HasProp("_sideTree") && IsObject(this._sideTree))
            try this._sideTree.RefreshBranchLayout()
        if (IsSet(MyMacroEditGui) && IsObject(MyMacroEditGui) && MyMacroEditGui.HasProp("MacroTreeViewCon") && IsObject(MyMacroEditGui.MacroTreeViewCon))
            try MyMacroEditGui.MacroTreeViewCon.Render()
    }

    ; 级别按钮组（调试/信息/警告/错误/关闭）：点中的按钮最实（强调色）；
    ; 它**右侧**的各档也点亮但更浅——那里是更严的级别，同样会被记录。
    ; 例：选「警告」= 记录 warn + error，所以「错误」也亮；「调试/信息」不记录，保持白底。
    ; 选「关闭」时右侧没有东西，整排全灭。
    OnLogLevelSegmentClick(key, idx, state := "", ctrl := "", event := "") {
        RMTLogSetChannelChoice(key, Integer(idx))
        MainSoftData.LogChannelLevels := RMTLogChannelConfigString()
        this._PaintLevelSegment(key, Integer(idx))
        this.MarkSettingDirty("LogChannel_" key "_0")
    }

    ; 按选中位置给整排按钮上色
    _PaintLevelSegment(key, levelIdx) {
        if (!IsObject(this.ui))
            return
        updates := []
        for i, _ in RMTLogLevelChoices() {
            i := Integer(i)
            pos := i - 1
            name := "LogChannel_" key "_" pos
            if (pos == levelIdx) {
                ; 选中：强调色底 + 反白字
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource ActionText}"})
            } else if (pos > levelIdx && pos < RMTLogLevelChoices().Length - 1) {
                ; 右侧（不含「关闭」）：更严的档，同样会记录，用浅色表示
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource EditHoverBg}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource TextMain}"})
            } else {
                ; 左侧（更宽的档，不记录）+ 「关闭」档：白底
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource InputBg}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource ControlBorder}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource TextSub}"})
            }
        }
        try this.ui.BatchUpdate(updates)
    }

    ; 重画所有通道的按钮组（初始化、还原默认值时用）
    _PaintAllLevelSegments() {
        for def in RMTLogChannelDefs()
            this._PaintLevelSegment(def.key, RMTLogLevelsChoice(RMTLogChannelSelected(def.key)))
    }

    ; 提示方式单选：直接写字段，随「应用并保存」持久化。
    OnLogNotifyModeClick(field, idx, state := "", ctrl := "", event := "") {
        MainSoftData.%field% := Integer(idx)
        this.MarkSettingDirty(field "_0")
    }

    ; 日志通道级别：立即写入 LogUtil 的通道表，随「应用并保存」持久化。
    OnLogChannelChanged(key, state, ctrl, event) {
        idx := this.ui.Query(ctrl ">SelectedIndex")
        if (!IsNumber(idx))
            return
        RMTLogSetChannelChoice(key, Integer(idx))
        MainSoftData.LogChannelLevels := RMTLogChannelConfigString()
        this.MarkSettingDirty(ctrl)
    }


    OnKeyboardSlotAliasLostFocus(slot, *) {
        mgr := KeyboardSlotManager.Instance()
        if (!mgr.IsSlotActive(slot))
            return
        newAlias := ""
        try newAlias := Trim(this.ui.Query("KbdSlotAlias_" slot))
        fp := mgr.GetSlot(slot)
        if (IsObject(fp) && fp.alias == newAlias)
            return
        mgr.SetSlotAlias(slot, newAlias)
        this.MarkSettingDirty("KbdSlotAlias_" slot)
    }

    OnBindKeyboardSlotClick(slot, *) {
        mgr := KeyboardSlotManager.Instance()
        try this.ui.Update("KbdSlotAlias_" slot, "Text", GetLang("请按下目标键盘任意键..."))
        mgr.StartBindSlot(slot, ObjBindMethod(this, "_OnKeyboardSlotBound"))
    }

    OnClearKeyboardSlotClick(slot, *) {
        mgr := KeyboardSlotManager.Instance()
        mgr.ClearSlot(slot)
        this._RefreshKeyboardSlotStatus(slot)
        this.MarkSettingDirty("KbdSlotAlias_" slot)
    }

    OnAddKeyboardSlotClick(*) {
        KeyboardSlotManager.Instance().AddSlot()
        this.MarkSettingDirty("BtnAddKbdSlot")
        SetTimer(ObjBindMethod(this, "_RebuildKeyboardSlotList"), -1)
    }

    OnRemoveKeyboardSlotClick(slot, *) {
        KeyboardSlotManager.Instance().RemoveSlot(slot)
        this.MarkSettingDirty("BtnAddKbdSlot")
        SetTimer(ObjBindMethod(this, "_RebuildKeyboardSlotList"), -1)
    }

    _kbdDragSlot := 0
    _kbdDragTargetIdx := 0

    _KeyboardSlotEventY(state, ctrlName := "KbdSlotList") {
        raw := ""
        if (IsObject(state)) {
            if (state.Has(ctrlName))
                raw := state[ctrlName]
            else if (state.Has("PreviewMouseMove"))
                raw := state["PreviewMouseMove"]
            else if (state.Has("PreviewMouseLeftButtonUp"))
                raw := state["PreviewMouseLeftButtonUp"]
            else if (state.Has("PreviewMouseLeftButtonDown"))
                raw := state["PreviewMouseLeftButtonDown"]
        }
        if (!InStr(raw, ","))
            return -1
        parts := StrSplit(raw, ",")
        return Number(parts[2])
    }

    OnKeyboardSlotDragStart(slot, state := "", *) {
        mgr := KeyboardSlotManager.Instance()
        slots := mgr.GetSlots()
        idx := 0
        for i, s in slots {
            if (s == slot) {
                idx := i
                break
            }
        }
        if (idx < 1)
            return
        this._kbdDragSlot := slot
        this._kbdDragTargetIdx := idx
        try this.ui.Update("KbdSlotRow_" slot, "Opacity", "0.55")
    }

    OnKeyboardSlotDragMove(state := "", *) {
        if (this._kbdDragSlot < 1)
            return
        y := this._KeyboardSlotEventY(state)
        if (y < 0)
            return
        slots := KeyboardSlotManager.Instance().GetSlots()
        if (slots.Length < 1)
            return
        targetIdx := Floor(y / 44) + 1
        if (targetIdx < 1)
            targetIdx := 1
        if (targetIdx > slots.Length)
            targetIdx := slots.Length
        if (targetIdx == this._kbdDragTargetIdx)
            return
        this._kbdDragTargetIdx := targetIdx
        for i, s in slots {
            if (s == this._kbdDragSlot)
                continue
            try this.ui.Update("KbdSlotRow_" s, "Opacity", (i == targetIdx) ? "0.7" : "1.0")
        }
    }

    OnKeyboardSlotDragEnd(state := "", *) {
        if (this._kbdDragSlot < 1)
            return
        srcSlot := this._kbdDragSlot
        targetIdx := this._kbdDragTargetIdx
        this._kbdDragSlot := 0
        this._kbdDragTargetIdx := 0

        slots := KeyboardSlotManager.Instance().GetSlots()
        y := this._KeyboardSlotEventY(state)
        if (y >= 0 && slots.Length > 0) {
            targetIdx := Floor(y / 44) + 1
            if (targetIdx < 1)
                targetIdx := 1
            if (targetIdx > slots.Length)
                targetIdx := slots.Length
        }

        for _, s in slots
            try this.ui.Update("KbdSlotRow_" s, "Opacity", "1.0")

        if (targetIdx >= 1 && targetIdx <= slots.Length && slots[targetIdx] != srcSlot) {
            KeyboardSlotManager.Instance().SwapSlots(srcSlot, slots[targetIdx])
            this.MarkSettingDirty("BtnAddKbdSlot")
            SetTimer(ObjBindMethod(this, "_RebuildKeyboardSlotList"), -1)
        }
    }

    _BuildKeyboardSlotItemsXaml(iconFont := "") {
        if (iconFont == "")
            iconFont := "Segoe Fluent Icons, Segoe MDL2 Assets"
        mgr := KeyboardSlotManager.Instance()
        slots := mgr.GetSlots()
        total := slots.Length
        xaml := ""
        for idx, slot in slots {
            isActive := mgr.IsSlotActive(slot)
            borderThickness := (idx < total) ? "0,0,0,1" : "0"
            lbl := this._XmlEsc(GetLang("键盘") " " slot)
            tipBind := this._XmlEsc(GetLang("绑定"))
            tipClear := this._XmlEsc(GetLang("清除"))
            tipRemove := this._XmlEsc(GetLang("移除"))
            xaml .= '<Border Name="KbdSlotRow_' slot '" Height="44" BorderBrush="{DynamicResource InputStroke}" BorderThickness="' borderThickness '" Padding="8,0">'
                . '<Grid VerticalAlignment="Center">'
                . '<Grid.ColumnDefinitions>'
                . '<ColumnDefinition Width="Auto"/>'
                . '<ColumnDefinition Width="60"/>'
                . '<ColumnDefinition Width="*"/>'
                . '<ColumnDefinition Width="Auto"/>'
                . '<ColumnDefinition Width="Auto"/>'
                . '<ColumnDefinition Width="Auto"/>'
                . '</Grid.ColumnDefinitions>'
                . '<Border Grid.Column="0" Name="KbdSlotDrag_' slot '" Background="Transparent" Cursor="SizeNS" Width="22" Height="30" Margin="0,0,4,0" ToolTip="' lbl '">'
                . '<TextBlock Text="&#xE76F;" FontFamily="' iconFont '" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/>'
                . '</Border>'
                . '<TextBlock Grid.Column="1" Text="' lbl '" VerticalAlignment="Center" FontSize="12" FontWeight="SemiBold" Foreground="{DynamicResource TextMain}" Margin="0,0,6,0"/>'
                . '<TextBox Grid.Column="2" Name="KbdSlotAlias_' slot '" Text="' this._XmlEsc(this._FormatKeyboardSlotText(slot)) '" ToolTip="' this._XmlEsc(this._GetKeyboardSlotTip(slot)) '" IsEnabled="' (isActive ? "True" : "False") '" Style="{StaticResource RmtSingleLineTextBox}" Height="30" MinHeight="30" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" Margin="0,0,6,0"/>'
                . '<Button Grid.Column="3" Name="BtnBindKbdSlot_' slot '" Content="&#xE71B;" FontFamily="' iconFont '" FontSize="13" Width="30" Height="30" MinWidth="30" MinHeight="30" Padding="0" Margin="0,0,4,0" ToolTip="' tipBind '" AutomationProperties.Name="' tipBind '"/>'
                . '<Button Grid.Column="4" Name="BtnClearKbdSlot_' slot '" Content="&#xE894;" FontFamily="' iconFont '" FontSize="13" Width="30" Height="30" MinWidth="30" MinHeight="30" Padding="0" Margin="0,0,4,0" ToolTip="' tipClear '" AutomationProperties.Name="' tipClear '"/>'
                . '<Button Grid.Column="5" Name="BtnRemoveKbdSlot_' slot '" Content="&#xE74D;" FontFamily="' iconFont '" FontSize="13" Width="30" Height="30" MinWidth="30" MinHeight="30" Padding="0" ToolTip="' tipRemove '" AutomationProperties.Name="' tipRemove '"/>'
                . '</Grid></Border>'
        }
        return xaml
    }

    _RebuildKeyboardSlotList() {
        try this.ui.Update("KbdSlotList", "ClearItems", "")
        xaml := '<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">'
            . this._BuildKeyboardSlotItemsXaml()
            . '</StackPanel>'
        try this.ui.Update("KbdSlotList", "AddXamlItem", xaml)
        for slot in KeyboardSlotManager.Instance().GetSlots() {
            this._Bind("KbdSlotAlias_" slot, "LostFocus", ObjBindMethod(this, "OnKeyboardSlotAliasLostFocus", slot))
            this._Bind("KbdSlotDrag_" slot, "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnKeyboardSlotDragStart", slot))
            this._Bind("BtnBindKbdSlot_" slot, "Click", ObjBindMethod(this, "OnBindKeyboardSlotClick", slot))
            this._Bind("BtnClearKbdSlot_" slot, "Click", ObjBindMethod(this, "OnClearKeyboardSlotClick", slot))
            this._Bind("BtnRemoveKbdSlot_" slot, "Click", ObjBindMethod(this, "OnRemoveKeyboardSlotClick", slot))
        }
    }

    _OnKeyboardSlotBound(slot, info) {
        SetTimer(() => this._RefreshKeyboardSlotStatus(slot), -1)
    }

    _RefreshKeyboardSlotStatus(slot) {
        isActive := KeyboardSlotManager.Instance().IsSlotActive(slot)
        try this.ui.Update("KbdSlotAlias_" slot, "Text", this._FormatKeyboardSlotText(slot))
        try this.ui.Update("KbdSlotAlias_" slot, "IsEnabled", isActive ? "True" : "False")
        try this.ui.Update("KbdSlotAlias_" slot, "ToolTip", this._GetKeyboardSlotTip(slot))
        this.MarkSettingDirty("KbdSlotAlias_" slot)
    }

    _FormatKeyboardSlotText(slot) {
        fp := KeyboardSlotManager.Instance().GetSlot(slot)
        if (!IsObject(fp) || !fp.active)
            return GetLang("未绑定")
        return fp.alias != "" ? fp.alias : fp.deviceName
    }

    _GetKeyboardSlotTip(slot) {
        fp := KeyboardSlotManager.Instance().GetSlot(slot)
        if (!IsObject(fp) || !fp.active)
            return GetLang("未绑定")
        return fp.deviceName
    }

    OnLangChanged(state, ctrl, event) {
        newLang := this.ui.Query(ctrl)
        if (newLang != "" && newLang != MainSoftData.Lang)
            SetTimer(ObjBindMethod(this, "RefreshLanguage", newLang), -1)
    }

    ; 切换语言：写盘 + 重启，与全项目其它「需要重建界面」的场景保持一致
    ; （表管理、配置管理、侧栏「重启」都走 OnSaveSetting / MenuReload → SafeReload）。
    ; 早前这里是「原地重建一个 MainWin」并手工搬运页签、工具条文字、置顶状态与窗口
    ; 几何，那套搬运正是切换后窗口铺满屏、内容按旧尺寸排版的来源；语言切换本就是
    ; 重量级操作，重启与会话内重建对用户的体感没有区别，没必要单独维护一条路径。
    RefreshLanguage(newLang) {
        if (newLang == MainSoftData.Lang)
            return
        ; 语言包缺失时先给下载引导；失败就把下拉框选回当前语言，不做任何切换。
        if (!EnsureLanguageResource(newLang, this.ui.wpfHwnd)) {
            for index, language in MainSoftData.LangArr {
                if (language == MainSoftData.Lang) {
                    this.ui.Update("CmbLang", "SelectedIndex", index - 1)
                    break
                }
            }
            return
        }
        ; SafeReload 只负责拉起新进程、不写配置，语言必须在这里落盘，
        ; 否则重启读到的还是旧值。
        MainSoftData.Lang := newLang
        CfgWrite(newLang, SettingFile, SettingSection, "Lang")
        ; 先保存再重启：与 TableMgrGui 等处的约定一致，避免重建后改动丢失。
        try OnSaveSetting()
        MenuReload()
    }

    OnComboText(fieldName, state, ctrl, event) {
        if (fieldName == "JoyType" && ((this.HasOwnProp("_joyOptionsUpdating") && this._joyOptionsUpdating) || this.ui.Query(ctrl) == ""))
            return
        MainSoftData.%fieldName% := this.ui.Query(ctrl)
        if (fieldName == "JoyType")
            RmtJoyOutputPrepare()
        this.MarkSettingDirty(ctrl)
        if (fieldName == "FontType")
            this._SyncRestartField("CmbFont")
    }


    _JoyOptionsKey(choice, options) {
        for option in options
            choice .= "|" option
        return choice
    }

    _RefreshJoyOutputOptions() {
        options := RmtJoyOutputOptions()
        choice := RmtJoyOutputSelection(MainSoftData.JoyType, options)
        if (choice != MainSoftData.JoyType) {
            MainSoftData.JoyType := choice
            RmtJoyOutputPrepare()
            CfgWrite(choice, SettingFile, SettingSection, "JoyType")
            Cfg_FlushFile(SettingFile)
        }
        signature := this._JoyOptionsKey(choice, options)
        if (this.HasOwnProp("_joyOptionsSignature") && this._joyOptionsSignature == signature)
            return
        this._joyOptionsSignature := signature
        this._joyOptionsUpdating := true
        try {
            selected := -1, updates := [{ControlName:"CmbJoyType", PropertyName:"ClearItems", Value:""}]
            for index, option in options {
                updates.Push({ControlName:"CmbJoyType", PropertyName:"AddXamlItem", Value:'<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' option '"/>'})
                if (option == choice)
                    selected := index - 1
            }
            updates.Push({ControlName:"CmbJoyType", PropertyName:"SelectedIndex", Value:selected})
            this.ui.BatchUpdate(updates)
        } finally this._joyOptionsUpdating := false
    }

    OnTriggerJoyTypeChanged(state, ctrl, event) {
        this.OnComboText("TriggerJoyType", state, ctrl, event)
        PeripheralHost.Configure()
        this._RefreshJoyLtRtAsButtonText()
    }

    _JoyLtRtAsButtonLabel() {
        isPs5 := (MainSoftData.TriggerJoyType == "PS5")
        return isPs5 ? GetLang("L2、R2按键化") : GetLang("LT、RT按键化")
    }

    _JoyLtRtAsButtonDesc() {
        isPs5 := (MainSoftData.TriggerJoyType == "PS5")
        return Format(GetLang("开启后 {} 当普通按键；关闭则当扳机轴，可设 0~100。"), isPs5 ? "L2/R2" : "LT/RT")
    }

    _RefreshJoyLtRtAsButtonText() {
        if (!IsObject(this.ui))
            return
        this.ui.Update("LblJoyLtRtAsButton", "Text", this._JoyLtRtAsButtonLabel())
        ; 原描述是小字，现在改挂在问号提示上；手柄类型切换时同步刷新。
        try this.ui.Update("BtnSetHelp_JoyLtRt", "ToolTip", this._JoyLtRtAsButtonDesc())
    }

    OnComboIndex(fieldName, state, ctrl, event) {
        if fieldName == "PeripheralKeyType" {
            idx := this.ui.Query(ctrl ">SelectedIndex")
            if !IsInteger(idx) || idx < 0 || idx > 2 || MainSoftData.PeripheralKeyType == idx + 1
                return
            MainSoftData.PeripheralKeyType := Integer(idx) + 1
            PeripheralHost.Configure()
            CfgWrite(MainSoftData.PeripheralKeyType, SettingFile, SettingSection, fieldName)
            this.MarkSettingDirty(ctrl)
            return
        }
        if fieldName == "PeripheralDisplayType" {
            idx := this.ui.Query(ctrl ">SelectedIndex")
            if !IsInteger(idx) || idx < 0 || idx >= PeripheralHost.DisplayOrder.Length
                return
            selected := PeripheralHost.DisplayOrder[Integer(idx) + 1]
            if MainSoftData.PeripheralDisplayType == selected
                return
            MainSoftData.PeripheralDisplayType := selected
            PeripheralHost.ApplyDisplayType()
            CfgWrite(MainSoftData.PeripheralDisplayType, SettingFile, SettingSection, "PeripheralDisplayType")
            this.MarkSettingDirty(ctrl)
            return
        }
        if (fieldName == "AiAccessMode" && this.HasOwnProp("_aiAccessSyncing") && this._aiAccessSyncing)
            return
        if (fieldName == "AiAccessMode") {
            index := this.ui.Query(ctrl ">SelectedIndex")
            if (!IsInteger(index) || index < 0 || index >= AiAssist.AccessLabels.Length)
                return
            mode := RuntimeChoice.Code(fieldName, AiAssist.AccessLabels[Integer(index) + 1])
            if (mode == MainSoftData.AiAccessMode)
                return
            MainSoftData.AiAccessMode := mode
            this._AiRefreshAccess()
        } else if (fieldName == "OCRTypeValue") {
            ; 显示顺序与 RuntimeChoice 历史编号不同，按界面选项转换回配置编号。
            if (this.HasOwnProp("_ocrLanguageUpdating") && this._ocrLanguageUpdating)
                return
            index := this.ui.Query(ctrl ">SelectedIndex")
            ocrChoices := OcrLanguages.Engines
            if (!IsInteger(index) || index < 0 || index >= ocrChoices.Length)
                return
            code := RuntimeChoice.Code(fieldName, ocrChoices[Integer(index) + 1])
            if code == MainSoftData.OCRTypeValue
                return
            MainSoftData.%fieldName% := code
        } else
            MainSoftData.%fieldName% := RuntimeChoice.Definitions.Has(fieldName)
                ? RuntimeChoice.Code(fieldName, this.ui.Query(ctrl)) : Integer(this.ui.Query(ctrl ">SelectedIndex")) + 1
        if (fieldName == "OCRTypeValue")
            this._RefreshOcrLanguage(false, false)
        this.MarkSettingDirty(ctrl)
    }

    _IntRow(label, name, val, tip := "") {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        tipAttr := tip == "" ? "" : ' ToolTip="' this._XmlEsc(tip) '"'
        return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,16,4"' tipAttr '>'
            . '<TextBlock Text="' this._XmlEsc(label) '" Width="120" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}" FontSize="12"/>'
            . '<TextBox Name="' name '" Text="' val '" Width="100" MinHeight="24" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="11" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '</StackPanel>'
    }

    _CheckRow(label, name, val, tip := "") {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        tipAttr := tip == "" ? "" : ' ToolTip="' this._XmlEsc(tip) '"'
        return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,16,4"' tipAttr '>'
            . '<CheckBox Name="' name '" Content="' this._XmlEsc(label) '" IsChecked="' (val ? "True" : "False") '" VerticalAlignment="Center"/>'
            . '</StackPanel>'
    }

    _ComboRow(label, name, items, sel, tip := "") {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        selIdx := ""
        itemsXaml := ""
        for k, it in items {
            ; TOML 读出的数值可能是字符串（如 "1"），需按整数匹配
            isSel := IsInteger(sel) ? (k == Integer(sel)) : (it == sel)
            if (isSel)
                selIdx := k - 1
            itemsXaml .= '<ComboBoxItem Content="' this._XmlEsc(it) '"/>'
        }
        selAttr := (selIdx == "") ? "" : ' SelectedIndex="' selIdx '"'
        tipAttr := tip == "" ? "" : ' ToolTip="' this._XmlEsc(tip) '"'
        return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,16,4"' tipAttr '>'
            . '<TextBlock Text="' this._XmlEsc(label) '" Width="80" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}" FontSize="12"/>'
            . '<ComboBox Name="' name '" Width="130" MinHeight="24" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"' selAttr '>' itemsXaml '</ComboBox>'
            . '</StackPanel>'
    }
