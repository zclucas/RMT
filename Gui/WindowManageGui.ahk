#Requires AutoHotkey v2.0
#Include WinRuleGui.ahk

; =====================================================================
; 窗口管理编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile / Hwnd()
; 数据流：GetMacroCMDData / SaveMacroCMDData / this.Data.* 与原生一致
; 联动：操作类型下拉切换 坐标/大小/标题/透明度 行显隐（原生 OnActionChange 等价迁移）
; =====================================================================

class WindowManageGui {
    _autoRemark := ""
    __new() {
        this.CmdKey := "窗口管理"
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this.WindowBindingContext := ""
        this.MyFrontInfoGui := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this._syncing := false
        this._comboReady := false  ; 首帧揭窗后再灌变量下拉，避免 _updateQueue 堵住揭示
        this._positionPick := ""
        this._positionHotkeys := []
        this.Data := ""
        this.SerialStr := ""

        this.ActionTypeArr := WindowCommandActions(this.CmdKey)
        ; 显隐联动行容器名（OnActionChange 用，对应原生 RelateArrCon 控件组）
        this.PosRelateArrCon := ["PosRelateRow"]
        this.SizeRelateArrCon := ["SizeRelateRow"]
        this.TitleRelateArrCon := ["TitleRelateRow"]
        this.TransparencyRelateArrCon := ["TransparencyRelateRow"]
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)   ; XAML 窗口不支持隐藏复用：关旧重建
            this._CloseWindow()
        this.ActionTypeArr := WindowCommandActions(this.CmdKey)
        t0 := A_TickCount
        this._BuildAndShow()
        tBuild := A_TickCount - t0
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        ; 先轻量回填（文本/选中/显隐），再 OpenNoWait 出壳；变量下拉延到 LoadedHwnd 后填，
        ; 否则引擎要等整批 AddItem 才揭示，点开半天才冒窗框。
        this._comboReady := false
        this._syncing := true
        this._batching := true
        t1 := A_TickCount
        try {
            this.Init(cmd)
            this.OnActionChange()
        } finally {
            this._flushBatch()
        }
        tInit := A_TickCount - t1
        xamlLen := IsObject(this.ui) && this.ui.HasProp("xaml") ? StrLen(this.ui.xaml) : 0
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
        try RMTLogDiag("窗口信息", Format("open build={}ms init={}ms xaml={}B total={}ms", tBuild, tInit, xamlLen, A_TickCount - t0))
        this.ToggleFunc(true)
    }

    _ComboPush(comboName, propertyName, value) {
        CmdEditorForm.NormalizeComboItem(&propertyName, &value)
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else if (IsObject(this.ui))
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        updates := this._batch
        this._batch := []
        if (IsObject(this.ui) && updates.Length > 0)
            this.ui.BatchUpdate(updates)
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang(this.CmdKey) GetLang("编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时弹性行量成 0，切换类型仍收/长高
        main.Rows(titleHeight, "*")

        ; === 标题栏：不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容 ===
        isAdjust := this.CmdKey == "窗口操作"
        isInfo := this.CmdKey == "窗口信息"
        compactLayout := isAdjust || isInfo
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        ; 模式/参数行 Auto（Collapsed 收 0）；* 吸余高，确定贴底
        body.Rows("36", "36", compactLayout ? "Auto" : "36", "Auto", "*", "44")
        labelWidth := CmdEditorForm.LabelWidth()
        fieldCols := CmdEditorForm.PairColumns()
        pairCols := [labelWidth, CmdEditorForm.FieldWidth, 8, CmdEditorForm.FieldWidth]
        body.Cols(fieldCols*)

        CmdEditorForm.Label(body, compactLayout ? "类型" : "操作类别").Grid_Row(compactLayout ? 0 : 2).Grid_Column(0).VerticalAlignment("Center")
        act := body.Add("ComboBox").Grid_Row(compactLayout ? 0 : 2).Grid_Column(1).Name("ActionTypeCon").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in this.ActionTypeArr
            act.Add("ComboBoxItem").Content(t)

        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(compactLayout ? 3 : 0).VerticalAlignment("Center")
        CmdEditorForm.TextBox(body, "RemarkCon", 26).Grid_Row(0).Grid_Column(compactLayout ? 4 : 1)
            .MaxHeight(26).VerticalAlignment("Center")

        CmdEditorForm.Label(body, "目标窗口").Grid_Row(1).Grid_Column(0).ToolTip(GetLang("指定这条指令要操作的窗口。")).VerticalAlignment("Center")
        wiRow := body.Add("Grid").Grid_Row(1).Grid_Column(1).Grid_ColumnSpan(compactLayout ? 1 : 4)
        wiRow.Cols("*", "6", "28")
        CmdEditorForm.WindowBindingCombo(wiRow, "SearchValueCon").MaxHeight(26)
        CmdEditorForm.IconButton(wiRow, "WinInfoEditBtn", 0xE70F, "编辑").Grid_Column(2)

        if (compactLayout) {
            CmdEditorForm.Label(body, "匹配方式").Grid_Row(1).Grid_Column(3).VerticalAlignment("Center")
            body.Add("ComboBox").Grid_Row(1).Grid_Column(4).Name("MatchModeCon").Height(26).MinHeight(26).VerticalAlignment("Center")
        }

        modeRow := body.Add("Grid").Grid_Row(2).Grid_Column(isAdjust ? 0 : 3).Grid_ColumnSpan(2).Name("WindowModeRow").Height(36).Visibility("Collapsed")
        modeRow.Cols(labelWidth, CmdEditorForm.FieldWidth)
        CmdEditorForm.Label(modeRow, "模式").Grid_Column(0).VerticalAlignment("Center")
        modeRow.Add("ComboBox").Grid_Column(1).Name("WindowModeCon").Height(26).MinHeight(26).VerticalAlignment("Center")

        ; 按操作类别显示参数
        extra := body.Add("StackPanel").Grid_Row(3).Grid_ColumnSpan(5)
        transRow := extra.Add("Grid").Name("TransparencyRelateRow").Height(36).Visibility("Collapsed")
        transRow.Cols(fieldCols*)
        CmdEditorForm.Label(transRow, "可见度").Grid_Column(0).ToolTip(GetLang("0 为完全透明，100 为完全不透明。")).VerticalAlignment("Center")
        transRow.Add("ComboBox").Grid_Column(1).Name("TransparencyCon").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        closeProcess := isAdjust
            ? body.Add("CheckBox").Grid_Row(2).Grid_Column(4)
            : extra.Add("CheckBox").Height(36).Margin(CmdEditorForm.LabelWidth() ",0,0,0")
        closeProcess.Name("CloseProcessCon").Content(GetLang("关闭进程")).Visibility("Collapsed")
            .ToolTip(GetLang("结束窗口所属进程及其所有窗口")).VerticalAlignment("Center")

        posRow := extra.Add("Grid").Name("PosRelateRow").Visibility("Collapsed")
        posRow.Rows("36")
        posRow.Cols(pairCols*)
        CmdEditorForm.Label(posRow, "坐标值").Name("PositionLabel").Grid_Column(0).VerticalAlignment("Center")
        for i, axis in ["X", "Y"] {
            posRow.Add("ComboBox").Grid_Column(i == 1 ? 1 : 3).Name("Pos" axis "Con").Height(26).MinHeight(26)
                .IsEditable("True").VerticalAlignment("Center")
        }

        sizeRow := extra.Add("Grid").Name("SizeRelateRow").Visibility("Collapsed")
        sizeRow.Rows("36")
        sizeRow.Cols(pairCols*)
        CmdEditorForm.Label(sizeRow, "宽高").Grid_Column(0).VerticalAlignment("Center")
            .ToolTip(GetLang(WindowEditorHint("调整宽高")))
        sizeRow.Add("ComboBox").Grid_Column(1).Name("WidthCon").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        sizeRow.Add("ComboBox").Grid_Column(3).Name("HeightCon").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        titleRow := extra.Add("Grid").Name("TitleRelateRow").Visibility("Collapsed")
        titleRow.Rows("36")
        titleRow.Cols(fieldCols*)
        CmdEditorForm.Label(titleRow, "新标题").Grid_Column(0).VerticalAlignment("Center")
        titleRow.Add("ComboBox").Grid_Column(1).Name("NewTitleCon").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        results := extra.Add("Grid").Name("InfoResultsGrid").Visibility("Collapsed")
        results.Rows("Auto", "Auto", "Auto", "Auto").Cols("*", "16", "*")
        Loop 7 {
            row := results.Add("Grid").Name("InfoResultRow" A_Index).Grid_Row((A_Index - 1) // 2).Grid_Column(Mod(A_Index - 1, 2) * 2).Visibility("Collapsed")
            row.Rows("36").Cols(labelWidth, CmdEditorForm.FieldWidth)
            CmdEditorForm.Label(row, A_Index == 6 ? "可见度" : "结果变量").Name("InfoResultLabel" A_Index).Grid_Column(0).VerticalAlignment("Center")
            row.Add("ComboBox").Name("InfoResultCon" A_Index).Grid_Column(1).Height(26).MinHeight(26).MaxDropDownHeight(220).IsEditable("True").IsTextSearchEnabled("False").VerticalAlignment("Center")
        }
        extra.Add("TextBlock").Name("ActionHint").TextWrapping("Wrap").Margin("0,6,0,8").Opacity(0.75)

        ; 行4=* 弹性区；行5确定贴底（最大化/拖高时余量不拉开行距）
        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(5).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        ; 变量下拉仍延后灌；高度按内容定，避免固定 400 底部留白
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 140))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        helpTopic := this.CmdKey
        BindCmdEditorChrome(this.ui, isAdjust ? 10039 : isInfo ? 10040 : 10038, "#指令手册/" helpTopic, ObjBindMethod(this, "TriggerMacro"))
        if (isAdjust)
            this.ui.OnEvent("BtnCmdF1", "Click", this.StartPositionPick.Bind(this))
        this.ui.OnEvent("WindowModeCon", "SelectionChanged", ObjBindMethod(this, "OnActionChange"))
        this.ui.OnEvent("ActionTypeCon", "SelectionChanged", ObjBindMethod(this, "OnActionChange"))
        this.ui.OnEvent("WinInfoEditBtn", "Click", ObjBindMethod(this, "OnClickWinEditBtn"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    ; ---------------- 数据填充辅助 ----------------

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        this._ComboPush(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this._ComboPush(comboName, "AddItem", it)
        }
        this._ComboPush(comboName, "Text", text)
    }

    SetConArrState(ConArr, isEnabled, state) {
        prop := isEnabled ? "IsEnabled" : "Visibility"
        val := isEnabled ? (state ? "True" : "False") : (state ? "Visible" : "Collapsed")
        for name in ConArr
            this._ComboPush(name, prop, val)
    }

    ; ---------------- 数据 ----------------

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial(this.CmdKey)
        this._ComboPush("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)

        WindowEnsureResults(this.Data)
        this._resultAction := this.Data.ActionType
        this._ComboPush("CloseProcessCon", "IsChecked", this.Data.CloseProcess ? "True" : "False")
        ; 只写文本，不下发变量列表；_PopulateCombos 揭窗后再 ClearItems/AddItem。
        vars := GetGuiVarArr()
        Loop 7 {
            prop := "ResultVar" A_Index
            this._ComboPush("InfoResultCon" A_Index, "Text", GetVariableComboText(vars, this.Data.%prop%))
        }
        ; 操作类型：按 GetLangKey 匹配选中项（兼容非中文语言）；无匹配保持未选中（与原生 DDL.Text 行为一致）
        actIdx := -1
        for i, it in this.ActionTypeArr {
            if (GetConfigKey(it, WindowCommandActionKeys(this.CmdKey)) == WindowActionGroup(this.Data.ActionType)) {
                actIdx := i - 1
                break
            }
        }
        this._ComboPush("ActionTypeCon", "SelectedIndex", String(actIdx))
        this._FillModes(WindowActionGroup(this.Data.ActionType), this.Data.ActionType)
        this._ComboPush("SearchValueCon", "Text", this.Data.SearchValue)
        if (this.CmdKey == "窗口操作" || this.CmdKey == "窗口信息") {
            matchMode := this.Data.HasProp("MatchMode") ? this.Data.MatchMode
                : this.CmdKey == "窗口操作" ? WindowDefaultMatchMode(this.Data.ActionType, IsHandleWindowBinding(this.Data.SearchValue)) : ""
            this._FillMatchModes(this.Data.ActionType, matchMode)
        }
        this._ComboPush("PosXCon", "Text", GetLang(this.Data.PosX))
        this._ComboPush("PosYCon", "Text", GetLang(this.Data.PosY))
        this._ComboPush("WidthCon", "Text", GetVariableComboText(vars, this.Data.Width))
        this._ComboPush("HeightCon", "Text", GetVariableComboText(vars, this.Data.Height))
        this._ComboPush("NewTitleCon", "Text", GetVariableComboText(GetGuiVarReferences("text"), TranslateBuiltinVarReferences(this.Data.NewTitle, true)))
        this._ComboPush("TransparencyCon", "Text", GetVariableComboText(vars, this.Data.Transparency))
    }

    _FillMatchModes(action, selected := "") {
        isAdjust := this.CmdKey == "窗口操作"
        modes := WindowMatchModes(isAdjust || action == "匹配窗口列表")
        matchIndex := isAdjust ? 1 : 0
        this._ComboPush("MatchModeCon", "ClearItems", "")
        for i, mode in modes {
            this._ComboPush("MatchModeCon", "AddItem", GetLang(mode))
            if (mode == selected)
                matchIndex := i - 1
        }
        this._ComboPush("MatchModeCon", "SelectedIndex", String(matchIndex))
    }

    _FillModes(group, action := "") {
        this._modeGroup := group
        modes := WindowGroupModes(group)
        hasModes := modes.Length > 0
        this._ComboPush("WindowModeCon", "ClearItems", "")
        for mode in modes
            this._ComboPush("WindowModeCon", "AddItem", mode)
        this._ComboPush("WindowModeCon", "SelectedIndex", String(hasModes ? WindowModeIndex(action) : -1))
        this._ComboPush("WindowModeRow", "Visibility", hasModes ? "Visible" : "Collapsed")
    }

    _SelectedAction() {
        return WindowActionFromMode(GetConfigKey(this.ui.Query("ActionTypeCon"), WindowCommandActionKeys(this.CmdKey)), this.ui.Query("WindowModeCon"))
    }

    OnActionChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui) || (this._syncing && state != ""))
            return
        groupChanged := false
        if (this._syncing) {
            actionKey := this.Data.ActionType
        } else {
            ui := this.ui
            values := ui.Query("ActionTypeCon", "WindowModeCon")
            if (this.ui != ui)
                return
            group := GetConfigKey(values.Get("ActionTypeCon", ""), WindowCommandActionKeys(this.CmdKey))
            groupChanged := this._modeGroup != group
            actionKey := groupChanged ? WindowGroupActions(group)[1] : WindowActionFromMode(group, values.Get("WindowModeCon", ""))
            ; 回填模式也会触发 SelectionChanged，当前动作已渲染时跳过。
            if (!groupChanged && actionKey == this._resultAction)
                return
        }
        wasBatching := this._batching
        this._batching := true
        try {
            if (groupChanged)
                this._FillModes(group)
            this._RefreshAction(actionKey)
        } finally {
            if (!wasBatching)
                this._flushBatch()
        }
        ; 显隐参数/结果行后按内容定高（同步回填阶段窗未出，跳过）
        if (!this._syncing)
            this._FitToContent()
    }

    _FitToContent() {
        if (IsObject(this.ui))
            try this.ui.Update("Window", "SizeToContent", "Height")
    }

    _RefreshAction(actionKey) {
        if (IsObject(this._positionPick) && this._positionPick.Action != actionKey)
            this._EndPositionPick()
        if (!this._syncing && this.CmdKey == "窗口信息" && ((this._resultAction == "匹配窗口列表") != (actionKey == "匹配窗口列表")))
            this._FillMatchModes(actionKey)
        if (!this._syncing && this._resultAction != actionKey) {
            ui := this.ui
            names := []
            loop 7
                names.Push("InfoResultCon" A_Index)
            values := ui.Query(names*)
            if (this.ui != ui)
                return
            for name in names {
                value := values.Get(name, "")
                nextValue := WindowNextResultName(value, this._resultAction, actionKey, A_Index)
                if (A_Index == 1)
                    resultText := nextValue
                if (nextValue != value)
                    this._ComboPush(name, "Text", nextValue)
            }
        }
        this._resultAction := actionKey
        this._ComboPush("CloseProcessCon", "Visibility", actionKey == "关闭窗口" ? "Visible" : "Collapsed")
        isShowPos := this.HasPositionAction(actionKey)
        isShowSize := actionKey == "调整宽高" || actionKey == "位置和宽高"
        isShowTitle := actionKey == "修改标题"
        isShowTransparency := actionKey == "修改透明度"

        this._ComboPush("PositionLabel", "Text", GetLang(actionKey == "相对移动" ? "偏移值" : "坐标值"))
        if (isShowPos)
            this._ComboPush("PositionLabel", "ToolTip", GetLang(WindowEditorHint(actionKey == "相对移动" ? actionKey : "移动窗口")))
        if (this.CmdKey == "窗口操作") {
            this._ComboPush("BtnCmdF1", "Visibility", isShowPos ? "Visible" : "Collapsed")
            this._ComboPush("BtnCmdF1", "ToolTip", actionKey == "相对移动" ? "F1: " GetLang("选取偏移值") : GetLang("F1：选取坐标"))
            this._BindPositionHotkey(isShowPos)
        }
        this._ComboPush("ActionHint", "Text", GetLang(WindowEditorHint(actionKey)))
        fields := WindowInfoFields(actionKey)
        this._ComboPush("InfoResultsGrid", "Visibility", fields.Length ? "Visible" : "Collapsed")
        Loop 7 {
            this._ComboPush("InfoResultRow" A_Index, "Visibility", A_Index <= fields.Length ? "Visible" : "Collapsed")
            if (A_Index <= fields.Length) {
                suffix := this.CmdKey == "窗口信息" || actionKey == "匹配窗口列表" ? "" : GetLang("变量")
                this._ComboPush("InfoResultLabel" A_Index, "Text", GetLang(fields[A_Index]) suffix)
                this._ComboPush("InfoResultLabel" A_Index, "ToolTip", GetLang(WindowInfoFieldTip(actionKey, A_Index)))
            }
        }
        this.SetConArrState(this.PosRelateArrCon, false, isShowPos)
        this.SetConArrState(this.SizeRelateArrCon, false, isShowSize)
        this.SetConArrState(this.TitleRelateArrCon, false, isShowTitle)
        this.SetConArrState(this.TransparencyRelateArrCon, false, isShowTransparency)
        if (this._comboReady)
            this._FillCombosForAction(actionKey)
    }

    ; 变量下拉项：开窗后或切换类型时再灌，避免堵首帧揭示。
    _FillCombosForAction(actionKey) {
        fields := WindowInfoFields(actionKey)
        isShowPos := this.HasPositionAction(actionKey)
        isShowSize := actionKey == "调整宽高" || actionKey == "位置和宽高"
        isShowTitle := actionKey == "修改标题"
        isShowTransparency := actionKey == "修改透明度"
        if (isShowPos) {
            for axis in ["X", "Y"] {
                field := "Pos" axis
                name := field "Con"
                items := actionKey == "相对移动" ? VariableInputItems("scalar") : VariableInputItems(StrLower(axis))
                this._SetCombo(name, items, this._syncing ? GetLang(this.Data.%field%) : this.ui.Query(name))
            }
        }
        if (isShowSize) {
            vars := VariableInputItems("scalar")
            this._SetCombo("WidthCon", vars, this._syncing ? this.Data.Width : this.ui.Query("WidthCon"))
            this._SetCombo("HeightCon", vars, this._syncing ? this.Data.Height : this.ui.Query("HeightCon"))
        }
        if (isShowTitle)
            this._SetCombo("NewTitleCon", GetGuiVarReferences("text"), this._syncing ? TranslateBuiltinVarReferences(this.Data.NewTitle, true) : this.ui.Query("NewTitleCon"))
        if (isShowTransparency) {
            this._SetCombo("TransparencyCon", VariableInputItems("scalar"), this._syncing ? this.Data.Transparency : this.ui.Query("TransparencyCon"))
            for p in ["0%", "10%", "20%", "30%", "40%", "50%", "60%", "70%", "80%", "90%", "100%"]
                this._ComboPush("TransparencyCon", "AddItem", p)
        }
        if (fields.Length) {
            items := actionKey == "匹配窗口列表" ? GetArrayVariableNames() : GetGuiVarArr()
            Loop fields.Length {
                name := "InfoResultCon" A_Index
                prop := "ResultVar" A_Index
                text := this._syncing ? this.Data.%prop% : this.ui.Query(name)
                this._SetCombo(name, items, text)
            }
        }
    }

    _PopulateCombos() {
        if (!IsObject(this.ui) || this._closed)
            return
        this._comboReady := true
        this._batching := true
        try this._FillCombosForAction(this._resultAction)
        finally this._flushBatch()
        this._FitToContent()
    }

    HasPositionAction(action) {
        return action == "移动窗口" || action == "相对移动" || action == "位置和宽高"
    }

    _BindPositionHotkey(enable) {
        if (enable && !this._positionHotkeys.Length && this.Hwnd())
            this._positionHotkeys := WinHotkey.Register(["F1"], this.StartPositionPick.Bind(this), this.Hwnd(), true)
        else if (!enable && this._positionHotkeys.Length) {
            WinHotkey.UnregisterAll(this._positionHotkeys)
            this._positionHotkeys := []
        }
    }

    StartPositionPick(*) {
        if (!IsObject(this.ui) || IsObject(this._positionPick) || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        ui := this.ui
        action := this._SelectedAction()
        if (this.ui != ui || !this.HasPositionAction(action) || IsObject(this._positionPick)
            || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        this._positionPick := {Action: action, Origin: "", Click: this._PickPosition.Bind(this)}
        MainSoftData.SelectAreaAction := this._positionPick.Click
        try {
            SetSystemCursor("CROSS")
            Hotkey("*LButton", this._positionPick.Click, "On")
            Hotkey("*RButton", ObjBindMethod(this, "_EndPositionPick"), "On")
            Hotkey("Escape", ObjBindMethod(this, "_EndPositionPick"), "On")
            prompt := action == "相对移动" ? "请点击偏移起点，右键或 Esc 取消" : "请点击选取坐标，右键或 Esc 取消"
            ToolTip(GetLang(prompt), , , 20)
        } catch as e {
            try RMTLogDiag("窗口操作", "启动坐标拾取失败: " e.Message)
            this._EndPositionPick()
        }
    }

    _PickPosition(*) {
        pick := this._positionPick
        if (!IsObject(pick))
            return
        ui := this.ui
        waitForEnd := false
        try {
            CoordMode("Mouse", "Screen")
            MouseGetPos(&x, &y, &hwnd)
            if (!IsObject(ui) || (hwnd && DllCall("GetAncestor", "ptr", hwnd, "uint", 2, "ptr") == this.Hwnd()))
                return
            if (pick.Action == "相对移动" && !IsObject(pick.Origin)) {
                pick.Origin := {X: x, Y: y}
                ToolTip(GetLang("请点击偏移终点，右键或 Esc 取消"), , , 20)
                waitForEnd := true
                return
            }
        } finally {
            if (!waitForEnd && this._positionPick == pick)
                this._EndPositionPick()
        }
        if (this.ui != ui)
            return
        if (IsObject(pick.Origin)) {
            x -= pick.Origin.X
            y -= pick.Origin.Y
        }
        this.ui.BatchUpdate([
            {ControlName: "PosXCon", PropertyName: "Text", Value: String(x)},
            {ControlName: "PosYCon", PropertyName: "Text", Value: String(y)}
        ])
    }

    _EndPositionPick(*) {
        if (!IsObject(this._positionPick))
            return
        click := this._positionPick.Click
        this._positionPick := ""
        if (MainSoftData.SelectAreaAction != click)
            return
        MainSoftData.SelectAreaAction := ""
        try Hotkey("*LButton", "Off")
        try Hotkey("*RButton", "Off")
        try Hotkey("Escape", "Off")
        try SetSystemCursor()
        ToolTip(, , , 20)
    }

    CheckIfValid(allowNoResults := false) {
        actionType := IsObject(this.ui) ? GetLang(this._SelectedAction()) : ""
        if (this.ui.Query("SearchValueCon") == "") {
            RmtDialog.Info(GetLang("目标窗口不能为空"), "", this.Hwnd())
            return false
        }

        fields := WindowInfoFields(GetLangKey(actionType))
        hasResult := false
        usedNames := Map()
        for i, label in fields {
            name := GetVarName(this.ui.Query("InfoResultCon" i))
            if (name != "") {
                hasResult := true
                if (usedNames.Has(name)) {
                    RmtDialog.Info(GetLang("不同结果请使用不同的变量名"), "", "Owner" this.Hwnd())
                    return false
                }
                usedNames[name] := true
            }
        }
        if (fields.Length && !hasResult && !allowNoResults) {
            RmtDialog.Info(GetLang("请至少填写一个结果变量"), "", "Owner" this.Hwnd())
            return false
        }
        numericFields := Map()
        if (actionType == GetLang("移动窗口") || actionType == GetLang("相对移动") || actionType == GetLang("位置和宽高")) {
            numericFields["PosXCon"] := "坐标X"
            numericFields["PosYCon"] := "坐标Y"
        }
        if (actionType == GetLang("调整宽高") || actionType == GetLang("位置和宽高")) {
            numericFields["WidthCon"] := "宽度"
            numericFields["HeightCon"] := "高度"
        }
        if (actionType == GetLang("修改透明度"))
            numericFields["TransparencyCon"] := "可见度"
        for control, label in numericFields {
            value := Trim(this.ui.Query(control))
            errorText := WindowNumericInputError(label, value)
            if (errorText != "") {
                RmtDialog.Info(GetLang(errorText), "", "Owner" this.Hwnd())
                return false
            }
        }
        if (actionType == GetLang("修改标题")) {
            if (this.ui.Query("NewTitleCon") == "") {
                RmtDialog.Info(GetLang("新标题不能为空！"), "", "Owner" this.Hwnd())
                return false
            }
        }

        return true
    }

    SaveData() {
        this.Data.ActionType := this._SelectedAction()
        if (this.CmdKey == "窗口操作" || this.CmdKey == "窗口信息")
            this.Data.MatchMode := GetLangKey(this.ui.Query("MatchModeCon"))
        this.Data.CloseProcess := this.ui.Query("CloseProcessCon") == "True"
        Loop 7 {
            prop := "ResultVar" A_Index
            this.Data.%prop% := GetVarName(this.ui.Query("InfoResultCon" A_Index))
        }
        WindowRegisterResults(this.Data)
        this.Data.SearchValue := this.ui.Query("SearchValueCon")
        this.Data.PosX := VariableInputText(this.ui.Query("PosXCon"))
        this.Data.PosY := VariableInputText(this.ui.Query("PosYCon"))
        this.Data.Width := VariableInputText(this.ui.Query("WidthCon"))
        this.Data.Height := VariableInputText(this.ui.Query("HeightCon"))
        this.Data.NewTitle := TranslateBuiltinVarReferences(this.ui.Query("NewTitleCon"))
        this.Data.Transparency := VariableInputText(StrReplace(this.ui.Query("TransparencyCon"), "%"))
        FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, false)
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        isInfo := this.CmdKey == "窗口信息"
        if (!this.CheckIfValid(isInfo))
            return
        this.SaveData()
        CommandStr := this.GetCommandStr()
        if (!isInfo) {
            RunEditorMacroPreview(CommandStr, false, this.WindowBindingContext)
            return
        }

        preview := {}
        owner := this.Hwnd()
        action := this.Data.ActionType
        RunEditorMacroPreview(CommandStr, false, this.WindowBindingContext, preview)
        this.ShowInfoPreview(action, preview, owner)
    }

    ShowInfoPreview(action, preview, owner) {
        if (!preview.HasOwnProp("Matched"))
            message := GetLang("读取失败：") " " GetLang("窗口信息")
        else if (!preview.Matched)
            message := GetLang("未找到目标窗口。")
        else if (preview.Error != "")
            message := GetLang("读取失败：") " " preview.Error
        else if (action == "匹配窗口列表") {
            message := GetLang("句柄数组")
            for hwnd in preview.Values
                message .= "`n" hwnd
        } else {
            message := ""
            for i, label in WindowInfoFields(action)
                message .= (i > 1 ? "`n" : "") GetLang(label) "：" preview.Values[i]
        }
        RmtDialog.Info(message, GetLang("窗口信息") " · " GetLang(action), owner)
    }

    ToggleFunc(state) {
        MacroAction := (*) => this.TriggerMacro()
        if (state) {
            Hotkey("!l", MacroAction, "On")
        }
        else {
            Hotkey("!l", MacroAction, "Off")
        }
    }

    OnClickSureBtn(state, ctrl, event) {
        valid := this.CheckIfValid()
        if (!valid)
            return
        this.SaveData()
        this.ToggleFunc(false)
        action := this.SureBtnAction
        if (action != "")
            action(this.GetCommandStr())
        this.OnGuiClose()
    }

    OnClickWinEditBtn(state := "", ctrl := "", event := "") {
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "SearchValueCon"))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this._syncing := false
        ; 揭窗后再灌变量下拉，避免堵在首帧揭示前。
        SetTimer(ObjBindMethod(this, "_PopulateCombos"), -1)
        if (this.CmdKey == "窗口操作")
            this._BindPositionHotkey(this.HasPositionAction(this._SelectedAction()))
    }

    OnWindowClosing(state, ctrl, event) {
        this._BindPositionHotkey(false)
        this._EndPositionPick()
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        this._BindPositionHotkey(false)
        this._EndPositionPick()
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    OnGuiClose() {
        this._CloseWindow()
    }
}

WindowCommandActions(key) => GetLangArr(WindowCommandActionKeys(key))

WindowCommandActionKeys(key) {
    info := ["位置与宽高", "标题类名句柄", "进程信息", "窗口状态", "匹配窗口列表"]
    actions := ["窗口操作", "移动窗口", "调整尺寸", "显示状态", "置顶", "修改标题", "修改可见度", "鼠标穿透"]
    if (key == "窗口信息")
        return info
    if (key == "窗口管理") {
        for action in info
            actions.Push(action)
    }
    return actions
}
