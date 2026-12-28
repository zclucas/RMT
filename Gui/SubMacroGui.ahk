#Requires AutoHotkey v2.0

; =====================================================================
; 宏操作编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class SubMacroGui {
    __new() {
        this.ParentTile := ""
        this.WindowBindingContext := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.Data := ""
        this.SerialStr := ""
        this._syncing := false
        this._macroTypes := []
        this._targetIDs := []
        this._newCommand := false
        this._targetType := ""
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._syncing := true
        this._batching := true
        this._macroTypes := []
        this._groupID := ""
        this._activeCall := ""
        this._externalType := "触发宏"
        this._targetType := ""
        try {
            this.Init(cmd)
        } finally {
            this._flushBatch()
        }
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else if (IsObject(this.ui))
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        if (IsObject(this.ui) && this._batch.Length > 0) {
            this.ui.BatchUpdate(this._batch)
            this._batch := []
        }
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("宏操作编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := chrome.Body.Add("Grid").Margin("16,8,16,8")
        body.Rows("36", "36", "Auto", "Auto", "Auto", "56")
        body.Cols(CmdEditorForm.PairColumns()*)

        ; 行0：备注
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center")
        CmdEditorForm.TextBox(body, "RemarkCon", 26).Grid_Row(0).Grid_Column(1)
            .MaxHeight(26).VerticalAlignment("Center")

        ; 操作方式和组别决定可选范围，模块类型与宏序号定位目标。
        CmdEditorForm.Label(body, "操作方式").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center")
        body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("CallTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        groupRow := body.Add("Grid").Name("MacroGroupRow").Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2)
        groupRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(groupRow, "组别").VerticalAlignment("Center")
        groupRow.Add("ComboBox").Grid_Column(1).Name("GroupCombo").Height(26).MinHeight(26).VerticalAlignment("Center")

        typeRow := body.Add("Grid").Name("ModuleTypeRow").Grid_Row(2).Grid_Column(0).Grid_ColumnSpan(2).Height(36)
        typeRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(typeRow, "模块类型").VerticalAlignment("Center")
        typeRow.Add("ComboBox").Grid_Column(1).Name("TypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        indexRow := body.Add("Grid").Name("MacroIndexRow").Grid_Row(2).Grid_Column(3).Grid_ColumnSpan(2)
        indexRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(indexRow, "序号").VerticalAlignment("Center")
        indexRow.Add("ComboBox").Grid_Column(1).Name("DropDownIndexCombo").Height(26).MinHeight(26).VerticalAlignment("Center")

        insertRow := body.Add("Grid").Name("InsertRow").Grid_Row(3).Grid_Column(0).Grid_ColumnSpan(2).Height(36).Visibility("Collapsed")
        insertRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(insertRow, "调用次数").Grid_Column(0).VerticalAlignment("Center")
        insertRow.Add("ComboBox").Grid_Column(1).Name("InsertCountCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 只有调用和触发显示说明，其他操作不占用提示行。
        body.Add("TextBlock").Name("CallHint").Grid_Row(4).Grid_ColumnSpan(5).Visibility("Collapsed")
            .TextWrapping("Wrap").Margin("0,4,0,0").Foreground("{DynamicResource TextMain}")

        ; 行5：确定
        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(5).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd, Map("MinHeight", 1))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/宏操作", XamlWin.BindCurrent(this, "TriggerMacro"))
        for name in ["CallTypeCombo", "GroupCombo", "TypeCombo"] {
            this.ui.OnEvent(name, "SelectionChanged", XamlWin.BindCurrent(this, "RefreshSelection"))
            this.ui.OnEvent(name, "DropDownClosed", XamlWin.BindCurrent(this, "RefreshSelection"))
        }
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
        this._syncing := false
    }

    OnWindowClosing(*) {
        this.ui := ""
        this._closed := true
        this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        ui := this.ui
        this.OnWindowClosing()
        if (IsObject(ui))
            try ui.Update("Window", "Close", "")
    }

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        if (!IsObject(this.ui))
            return
        this._ComboPush(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this._ComboPush(comboName, "AddItem", it)
        }
        this._ComboPush(comboName, "Text", text)
    }

    static CallKey(selectedIndex, savedCall := "") {
        keys := this.CallKeys(savedCall)
        index := IsInteger(selectedIndex) ? Integer(selectedIndex) + 1 : 0
        return keys.Has(index) ? keys[index] : ""
    }

    static CanonicalMacroType(macroType, callKey := "") {
        ; 启用、禁用的「宏」指具体条目，不是旧子宏表。
        if (macroType == "宏" && (callKey == "启用" || callKey == "禁用"))
            return "宏"
        ; 合并后所有模块都在「宏」页签，同一个名字要按模块种类归一成该种类的标签。
        ; 「宏」（原子宏表）没有单独类型，已并入触发宏，所以旧的「宏」也归到「触发宏」。
        name := String(macroType)
        kind := ""
        for def in MacroKinds() {
            if (name == def[1] || name == def[2]) {
                kind := def[1]
                break
            }
        }
        if (kind == "")
            kind := MacroKindOfName(name)
        for def in MacroKinds() {
            if (def[1] == kind)
                return def[2]
        }
        return name
    }

    ; 操作方式固定，模块类型按操作筛选。流程跳转只作用于当前宏，当前宏不能触发或取消暂停自身。
    static IsJump(callKey) {
        return callKey == "循环-下一轮" || callKey == "循环-跳出" || callKey == "分支-跳出"
    }

    static IsGlobalType(macroType) {
        return macroType == "所有宏" || macroType == "其他宏"
    }

    static MacroTypes(callKey, savedType := "") {
        if (this.IsJump(callKey))
            return ["当前宏"]
        if (callKey == "启用" || callKey == "禁用")
            return ["模块", "宏"]
        switch callKey {
            ; 1.2.2 已保存的组合允许原样回显，新增操作仍然排除当前宏。
            case "触发": types := savedType == "当前宏" ? ["当前宏"] : []
            case "暂停": types := ["当前宏", "其他宏"]
            case "取消暂停": types := savedType == "当前宏" ? ["当前宏", "其他宏"] : ["其他宏"]
            case "终止": types := ["当前宏", "其他宏"]
            default: types := ["当前宏"]
        }
        ; 与主界面的模块类型保持同一顺序，按键替换没有可操作的指令流。
        for kind in FoldKinds() {
            if (kind != "Replace")
                types.Push(FoldKindLabel(kind))
        }
        return types
    }

    ; 组别仅用于筛选。重开指令时从目标 ID 反查分组，模块换组后仍能找到原宏。
    static GroupIDs() {
        ids := ["*"]
        ids.Push(MySoftData.MacroGroupOrder*)
        return ids
    }

    static TargetID(data) {
        field := data.MacroType == "模块" ? "FoldID" : "Serial"
        return data.HasOwnProp(field) ? data.%field% : ""
    }

    ; 下拉框打开后列表可能重排。按原表与目标 ID 回查，不能按新序号另选目标。
    static ToggleTarget(macroType, groupID, tableID, targetID) {
        for choice in this.Targets(macroType, groupID) {
            if (choice.ID == targetID && (tableID == "" || choice.TableSymbol == tableID))
                return choice
        }
        return ""
    }

    static SetToggleTarget(data, macroType, choice) {
        data.TableSymbol := choice.TableSymbol
        data.FoldID := macroType == "模块" ? choice.ID : ""
        data.Serial := macroType == "宏" ? choice.ID : ""
        data.Index := 0
    }

    static TargetGroup(macroType, targetID, tableID := "") {
        if (macroType == "当前宏" || targetID == "" || targetID == "-1")
            return "*"
        if (macroType == "模块" || macroType == "宏") {
            choice := this.ToggleTarget(macroType, "*", tableID, targetID)
            return choice && MySoftData.MacroGroups.Has(choice.GroupID) ? choice.GroupID : "*"
        }
        table := GetMacroTypeTargetTable(macroType, targetID)
        if (!table)
            return "*"
        fold := table.GetFold(table.GetItem(targetID).FoldID)
        return IsObject(fold) && MySoftData.MacroGroups.Has(fold.GroupID) ? fold.GroupID : "*"
    }

    static Targets(macroType, groupID) {
        targets := []
        if (macroType == "当前宏" || this.IsGlobalType(macroType))
            return targets
        if (macroType == "模块") {
            number := 0
            for tableItem in MySoftData.TableInfo {
                if (IsStaticTable(tableItem) || !IsObject(tableItem.Folds))
                    continue
                for fold in tableItem.Folds {
                    if (groupID != "*" && fold.GroupID != groupID)
                        continue
                    number++
                    group := MySoftData.MacroGroups.Get(fold.GroupID, "")
                    title := Trim(fold.Remark) != "" ? fold.Remark : fold.ID
                    targets.Push({ID: fold.ID, TableSymbol: tableItem.ID, Number: number, Label: title,
                        GroupID: fold.GroupID, Group: group, Detail: ""})
                }
            }
            return targets
        }
        if (macroType == "宏") {
            number := 0
            for tableItem in MySoftData.TableInfo {
                if (IsStaticTable(tableItem))
                    continue
                for idx, item in tableItem.Items {
                    fold := tableItem.GetFold(item.FoldID)
                    if (groupID != "*" && (!IsObject(fold) || fold.GroupID != groupID))
                        continue
                    number++
                    group := IsObject(fold) ? MySoftData.MacroGroups.Get(fold.GroupID, "") : ""
                    foldTitle := IsObject(fold) ? (Trim(fold.Remark) != "" ? fold.Remark : fold.ID) : ""
                    groupTitle := (group != "" && foldTitle != "") ? group " · " foldTitle : (group != "" ? group : foldTitle)
                    title := Trim(item.Remark) != "" ? item.Remark : item.ID
                    targets.Push({ID: item.ID, TableSymbol: tableItem.ID, Number: number, Label: title,
                        GroupID: IsObject(fold) ? fold.GroupID : "", Group: groupTitle, Detail: ""})
                }
            }
            return targets
        }
        kind := MacroKindOfName(macroType)
        for tableItem in MySoftData.TableInfo {
            if (IsStaticTable(tableItem))
                continue
            if (kind == "")
                continue
            ; 一次遍历保留表内真实序号，避免每个模块重新扫描整张表。
            groups := Map(), ordered := []
            for fold in GetKindFolds(tableItem, kind) {
                if (groupID != "*" && fold.GroupID != groupID)
                    continue
                group := MySoftData.MacroGroups.Get(fold.GroupID, "")
                title := Trim(fold.Remark) != "" ? fold.Remark : fold.ID
                groups[fold.ID] := {Title: (group != "" ? group " · " : "") title, Items: [],
                    Key: FoldKindUsesModuleKey(kind) ? FoldTriggerDisplay(fold) : ""}
                ordered.Push(groups[fold.ID])
            }
            for number, item in tableItem.Items {
                if (!groups.Has(item.FoldID))
                    continue
                name := Trim(item.Remark) != "" ? item.Remark : item.ID
                bucket := groups[item.FoldID]
                detail := bucket.Key
                if (kind == "Trigger") {
                    switch GetMacroTriggerSymbol(tableItem, item) {
                        case "Voice": detail := item.VoiceKeywords
                        case "Gesture": detail := GestureDisplay(item.TK)
                        case "String": detail := item.TK
                        case "Normal": detail := FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(item.TK))
                    }
                }
                bucket.Items.Push({ID: item.ID, Number: number, Label: name, GroupID: item.FoldID,
                    Group: bucket.Title, Detail: detail})
            }
            for bucket in ordered
                for entry in bucket.Items
                    targets.Push(entry)
        }
        return targets
    }

    static CallKeys(savedCall := "") {
        keys := ["插入到当前宏", "触发", "暂停", "取消暂停", "终止", "启用", "禁用"]
        ; 仅为已有跳转回填原选项。新跳转由流程控制指令创建。
        if (this.IsJump(savedCall))
            keys.Push(savedCall)
        return keys
    }

    static CallLabel(key) {
        switch key {
            case "插入到当前宏": return GetLang("调用")
            case "循环-下一轮": return GetLang("循环-跳出本轮")
            case "分支-跳出": return GetLang("分支跳出")
            default: return GetLang(key)
        }
    }

    ; 图标仅用于显示，选项内容和键盘检索使用译文，Tag 保存规范键。
    static ChoiceItem(key, combo := "", group := false) {
        static icons := Map(
            "插入到当前宏", 0xE751, "触发", 0xE724, "暂停", 0xE769, "取消暂停", 0xE768, "终止", 0xE71A,
            "启用", 0xE73E, "禁用", 0xE711,
            "循环-下一轮", 0xE893, "循环-跳出", 0xE8A7, "分支-跳出", 0xE011,
            "当前宏", 0xE81D, "所有宏", 0xE71D, "其他宏", 0xE71D, "模块", 0xE8A9)
        if (!group && !icons.Has(key)) {
            for kind in FoldKinds()
                icons[FoldKindLabel(kind)] := Ord(FoldKindGlyph(kind))
        }
        label := group ? (key == "*" ? GetLang("全部") : MySoftData.MacroGroups[key]) : this.CallLabel(key)
        item := IsObject(combo) ? combo.Add("ComboBoxItem")
            : XAML_Generator("ComboBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
        item.Content(label).TextSearch_Text(label).Tag(key)
        row := item.Add("ComboBoxItem.ContentTemplate").Add("DataTemplate").Add("DockPanel")
        icon := row.Add("Grid").DockPanel_Dock("Left").VerticalAlignment("Center").Margin("0,0,6,0")
        RmtFormLabel._AddGlyph(icon, group ? 0xE8B7 : icons.Get(key, 0xE003), 14)
        row.Add("TextBlock").SetMarkup("Text", "{Binding}").VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        return item
    }

    ; 跳转强制选中当前宏。离开跳转时恢复可选的外部类型，避免把终止等操作默认指向自身。
    static PreferredType(callKey, previousCall, selectedType, externalType := "触发宏") {
        types := this.MacroTypes(callKey)
        if (types.Length == 1)
            return types[1]
        if (selectedType == "当前宏" && this.IsJump(previousCall))
            selectedType := externalType
        return this.OptionIndex(types, selectedType) >= 0 ? selectedType : (this.OptionIndex(types, "触发宏") >= 0 ? "触发宏" : types[1])
    }

    static CountValue(text) {
        text := Trim(text)
        return IsNumber(text) ? text : VariableInputText(text)
    }

    static CallIndex(callKey) {
        return this.OptionIndex(this.CallKeys(callKey), callKey == "调用" ? "插入到当前宏" : callKey)
    }

    static OptionIndex(options, value) {
        for i, key in options {
            if (key == value)
                return i - 1
        }
        return -1
    }

    Init(cmd) {
        cmdArr := cmd != "" ? SplitCommand(cmd) : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("宏操作")
        this._ComboPush("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr).Clone()
        this._newCommand := cmdArr.Length == 0
        this.Data.MacroType := SubMacroGui.CanonicalMacroType(this.Data.MacroType, this.Data.CallType)
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        this.DLVariableArr := VariableInputItems("count")

        this._groupIDs := SubMacroGui.GroupIDs()
        this._groupID := SubMacroGui.TargetGroup(this.Data.MacroType, SubMacroGui.TargetID(this.Data), this.Data.HasOwnProp("TableSymbol") ? this.Data.TableSymbol : "")
        for id in this._groupIDs
            this._ComboPush("GroupCombo", "AddXamlItem", SubMacroGui.ChoiceItem(id, "", true).ToStringAndRelease())
        this._ComboPush("GroupCombo", "SelectedIndex", String(SubMacroGui.OptionIndex(this._groupIDs, this._groupID)))
        for key in SubMacroGui.CallKeys(this.Data.CallType)
            this._ComboPush("CallTypeCombo", "AddXamlItem", SubMacroGui.ChoiceItem(key).ToStringAndRelease())
        callIndex := SubMacroGui.CallIndex(GetLangKey(this.Data.CallType))
        this._ComboPush("CallTypeCombo", "SelectedIndex", String(callIndex))
        this._ApplyCallOptions(SubMacroGui.CallKey(callIndex, this.Data.CallType), this.Data.MacroType, true)
        this._SetCombo("InsertCountCombo", this.DLVariableArr, GetLang(this.Data.InsertCount))
    }

    ToggleFunc(state) {
        if (state) {
            try Hotkey("!l", XamlWin.BindCurrent(this, "TriggerMacro"), "On")
        } else {
            try Hotkey("!l", "Off")
        }
    }

    ; 事件会排队，始终以同一份实时快照更新三级选项，不按旧列表下标解释新选择。
    RefreshSelection(*) {
        ui := this.ui
        if (!IsObject(ui) || this._syncing)
            return
        values := ui.Query("CallTypeCombo", "GroupCombo", "TypeCombo", "DropDownIndexCombo>SelectedIndex")
        if (this.ui == ui && values.Count == 4)
            this._SyncSelection(values)
    }

    _SyncSelection(values) {
        callKey := values["CallTypeCombo"]
        macroType := values["TypeCombo"]
        groupID := values["GroupCombo"]
        if (SubMacroGui.CallIndex(callKey) < 0 || !this._groupIDs.Length || SubMacroGui.OptionIndex(this._groupIDs, groupID) < 0)
            return false
        changedGroup := this._groupID != groupID
        this._groupID := groupID
        oldType := this._targetType
        if (this._activeCall != callKey)
            this._ApplyCallOptions(callKey, macroType)
        else if (macroType != oldType && SubMacroGui.OptionIndex(this._macroTypes, macroType) >= 0)
            this._SetModuleType(macroType)
        if (changedGroup && oldType == this._targetType) {
            oldIndex := values["DropDownIndexCombo>SelectedIndex"]
            oldID := IsInteger(oldIndex) && this._targetIDs.Has(oldIndex + 1) ? this._targetIDs[oldIndex + 1] : ""
            this._FillTargets(oldID)
        }
        return !changedGroup && oldType == this._targetType && macroType == this._targetType
    }

    _SetModuleType(macroType) {
        if (this._targetType == macroType)
            return
        this._targetType := macroType
        noTarget := macroType == "当前宏" || SubMacroGui.IsGlobalType(macroType)
        if (!noTarget && macroType != "模块")
            this._externalType := macroType
        for row in ["MacroGroupRow", "MacroIndexRow"] {
            this._ComboPush(row, "IsEnabled", noTarget ? "False" : "True")
            this._ComboPush(row, "Opacity", noTarget ? "0.5" : "1")
        }
        targetID := ""
        if (this._syncing && this.Data.MacroType == macroType)
            targetID := SubMacroGui.TargetID(this.Data)
        this._FillTargets(targetID, this._syncing && this._newCommand)
    }

    _FillTargets(targetID, selectFirst := false) {
        this._targetIDs := []
        this._targetTables := []
        items := SubMacroGui.Targets(this._targetType, this._groupID)
        ; 仅新建时预选。已有目标失效或筛选后被排除时，保持空选。
        selectedIndex := selectFirst && items.Length ? 0 : -1
        for i, item in items {
            this._targetIDs.Push(item.ID)
            tableID := item.HasOwnProp("TableSymbol") ? item.TableSymbol : ""
            this._targetTables.Push(tableID)
            if (item.ID == targetID && (!this._syncing || tableID == "" || !this.Data.HasOwnProp("TableSymbol") || this.Data.TableSymbol == "" || this.Data.TableSymbol == tableID))
                selectedIndex := i - 1
        }
        this._ComboPush("DropDownIndexCombo", "SearchItems", SubMacroGui.TargetPayload(items, selectedIndex))
    }

    static TargetPayload(items, selected) {
        return RmtSearchCombo.Payload(items, selected, GetLang("搜索序号、宏名称或模块"))
    }

    _ApplyCallOptions(callKey, preferredType, loading := false) {
        types := SubMacroGui.MacroTypes(callKey, loading ? preferredType : "")
        selectedType := loading && SubMacroGui.OptionIndex(types, preferredType) >= 0
            ? preferredType : SubMacroGui.PreferredType(callKey, this._activeCall, preferredType, this._externalType)
        this._activeCall := callKey
        ; 同一组可选类型间切换（如暂停 → 终止）无需清空并重建下拉框。
        if (types.Length != this._macroTypes.Length || this._macroTypes[1] != types[1]) {
            this._macroTypes := types
            this._ComboPush("TypeCombo", "ClearItems", "")
            for macroType in types
                this._ComboPush("TypeCombo", "AddXamlItem", SubMacroGui.ChoiceItem(macroType).ToStringAndRelease())
            this._ComboPush("TypeCombo", "SelectedIndex", String(SubMacroGui.OptionIndex(types, selectedType)))
        }
        this._SetModuleType(selectedType)
        showTarget := !SubMacroGui.IsJump(callKey)
        for row in ["MacroGroupRow", "ModuleTypeRow", "MacroIndexRow"]
            this._ComboPush(row, "Visibility", showTarget ? "Visible" : "Collapsed")

        hint := ""
        if (callKey == "触发")
            hint := GetLang("触发：运行指定宏，指定宏和当前宏同时执行")
        this._ComboPush("InsertRow", "Visibility", callKey == "插入到当前宏" ? "Visible" : "Collapsed")
        this._ComboPush("CallHint", "Text", hint)
        this._ComboPush("CallHint", "Visibility", hint == "" ? "Collapsed" : "Visible")
    }

    OnClickSureBtn(state, ctrl, event) {
        ui := this.ui
        if (!this.Hwnd())
            return
        action := this.SureBtnAction
        CommandStr := this.SaveSubMacroData(true)
        if (CommandStr == "" || this.ui != ui)
            return
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    CheckIfValid(macroType, callKey, targetIndex, &target) {
        target := ""
        if (callKey == "" || this._targetType != macroType || SubMacroGui.OptionIndex(this._macroTypes, macroType) < 0) {
            RmtDialog.Info(GetLang("请选择操作方式"))
            return false
        }
        if (macroType == "模块" || macroType == "宏") {
            if (this._targetIDs.Has(targetIndex))
                target := SubMacroGui.ToggleTarget(macroType, this._groupID, this._targetTables[targetIndex], this._targetIDs[targetIndex])
            if (target)
                return true
            RmtDialog.Info(macroType == "模块" ? GetLang("请选择目标模块") : GetLang("请重新选择宏操作的目标宏"))
            return false
        }
        if (macroType != "当前宏" && !SubMacroGui.IsGlobalType(macroType)) {
            if (this._targetIDs.Has(targetIndex)) {
                targetID := this._targetIDs[targetIndex]
                tableItem := GetMacroTypeTargetTable(macroType, targetID)
                if (tableItem && (this._groupID == "*" || SubMacroGui.TargetGroup(macroType, targetID) == this._groupID))
                    target := ResolveMacroItem(tableItem.ID, targetID)
            }
            if (!target) {
                RmtDialog.Info(GetLang("宏不存在"))
                return false
            }
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        ui := this.ui
        if (!this.Hwnd())
            return
        CommandStr := this.SaveSubMacroData()
        if (CommandStr != "" && this.ui == ui)
            RunEditorMacroPreview(CommandStr, false, this.WindowBindingContext)
    }

    _GenerateRemark(data) {
        space := MainSoftData.Lang == "简中" ? "" : " "
        index := (data.MacroType == "当前宏" || SubMacroGui.IsGlobalType(data.MacroType) || data.MacroType == "模块") ? "" : data.Index
        return SubMacroGui.CallLabel(data.CallType) space GetLang(data.MacroType) index
    }

    SaveSubMacroData(commitRemark := false) {
        ui := this.ui
        if (!IsObject(ui))
            return ""
        hwnd := ui.wpfHwnd
        values := ui.Query("CallTypeCombo", "GroupCombo", "TypeCombo", "DropDownIndexCombo>SelectedIndex", "InsertCountCombo", "RemarkCon")
        if (this.ui != ui || ui.wpfHwnd != hwnd || values.Count != 6)
            return ""
        callKey := values["CallTypeCombo"]
        if (SubMacroGui.IsJump(callKey)) {
            ; 跳转没有可编辑目标，快速确认时也不读取旧的模块或宏序号。
            macroType := "当前宏"
            targetIndex := 0
            this._SetModuleType(macroType)
        } else {
            if (!this._SyncSelection(values) || !IsInteger(values["DropDownIndexCombo>SelectedIndex"])) {
                RmtDialog.Info(GetLang("请重新选择宏操作的目标宏"))
                return ""
            }
            macroType := values["TypeCombo"]
            targetIndex := Integer(values["DropDownIndexCombo>SelectedIndex"]) + 1
        }
        if (!this.CheckIfValid(macroType, callKey, targetIndex, &target))
            return ""
        if (callKey == "插入到当前宏") {
            count := SubMacroGui.CountValue(values["InsertCountCombo"])
            if (!SubMacroData.ValidCount(count, true)) {
                RmtDialog.Info(GetLang("调用次数应为非负整数或变量"))
                return ""
            }
            this.Data.InsertCount := count
        }
        this.Data.MacroType := macroType
        this.Data.CallType := callKey

        if (macroType == "模块" || macroType == "宏") {
            SubMacroGui.SetToggleTarget(this.Data, macroType, target)
        } else {
            this.Data.Index := target ? target.Index : 0
            this.Data.TableSymbol := ""
            this.Data.FoldID := ""
            this.Data.Serial := target ? target.Item.ID : ""
        }
        CommandStr := FormatCommandAutoRemark(this.Data, values["RemarkCon"], this._autoRemark
            , this._GenerateRemark.Bind(this), commitRemark)
        SaveMacroCMDData(this.Data)
        return CommandStr
    }
}
