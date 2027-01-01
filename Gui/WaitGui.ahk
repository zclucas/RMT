#Requires AutoHotkey v2.0

; =====================================================================
; 等待指令编辑器。先选等待对象，再选该对象的条件。
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; 各类等待共用条件编辑入口，时间等待与区间判断复用时间执行逻辑。
; =====================================================================

class WaitGui {
    static MinScreenAreaSize := 4
    static ProcessTargetTypes := ["进程名", "PID"]
    static ConfirmModes := ["继续", "继续&终止&暂停"]
    static ConfirmOptions := [
        ["PauseType", "交互时", ["暂停当前宏", "暂停所有宏"]],
        ["TerminateType", "终止时", ["终止当前宏", "终止所有宏"]],
        ["PauseBtnType", "暂停时", ["暂停当前宏", "暂停所有宏"]]
    ]

    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this.Data := ""
        this.SerialStr := ""
        this._conditionKeys := []
        this._waitObject := ""
        this._loading := false
        this._areaPreview := ScreenAreaPreview(WaitGui.MinScreenAreaSize)
        this._previewShowing := false
        this._areaAction := ""
        this._areaHotkeys := []
        this._confirmHotkeys := []
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._loading := true
        try this.Init(cmd)
        finally this._loading := false
        this.OnWaitConditionChange()
        this._ShowWindow()
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        if (this.HasProp("_timeRange"))
            this.DeleteProp("_timeRange")
        title := this.ParentTile GetLang("等待编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := chrome.Body.Add("StackPanel").Margin("16,8,16,12").Grid_IsSharedSizeScope("True")

        remark := CmdEditorForm.Row(body, "备注")
        CmdEditorForm.TextBox(remark, "RemarkCon").Grid_Column(1)

        types := body.Add("Grid")
        types.Cols("*", 16, "*")
        typeRow := CmdEditorForm.Row(types, "等待对象")
        this._Choice(typeRow, "WaitTypeCon", WaitObjectNames()).Grid_Column(1)
        conditionRow := CmdEditorForm.Row(types, "条件", "WaitConditionRow", "CommandRightLabel", "Center", "WaitConditionLabel").Grid_Column(2)
        CmdEditorForm.Combo(conditionRow, "WaitConditionCon").Grid_Column(1)
        logicRow := CmdEditorForm.Row(types, "条件关系", "VarLogicRow", "CommandRightLabel", , , GetLang("选择全部条件成立，或任一条件成立。"))
            .Grid_Column(2).Visibility("Collapsed")
        this._Choice(logicRow, "VarLogicCon", CmdEnumLogicNames()).Grid_Column(1)

        pStack := body.Add("Grid")

        CmdEditorForm.ConditionPanel(pStack, "VarPanel", "VarScroll", "VarRows", "BtnAddVar")
            .Find("VarScroll").Height(5 * (Ceil(28 * XAMLHost.GetUiScale()) + 4))

        ; 按键面板
        kp := pStack.Add("StackPanel").Name("KeyPanel").Visibility("Collapsed")
        keyRow := CmdEditorForm.StretchRow(CmdEditorForm.Row(kp, "按键")).Add("Grid").Grid_Column(1)
        keyRow.Cols(CmdEditorForm.FieldWidth, 6, "Auto", 6, "Auto")
        CmdEditorForm.TextBox(keyRow, "KeyCon")
        CmdEditorForm.IconButton(keyRow, "BtnPickKey", 0xE92E, "键盘按键选择").Grid_Column(2).FontSize(18)
        CmdEditorForm.IconButton(keyRow, "BtnPickJoy", 0xE7FC, "手柄按键选择").Grid_Column(4).FontSize(18)
        keyOptions := kp.Add("Grid")
        keyOptions.Cols("*", 16, "*")
        mode := CmdEditorForm.Row(keyOptions, "检测方式")
        this._Choice(mode, "KeyCheckTypeCon", []).Grid_Column(1)
        state := CmdEditorForm.Row(keyOptions, "状态模式", "KeyStateRow", "CommandRightLabel", , , GetLang("物理状态看实际按键，逻辑状态看系统收到的输入。")).Grid_Column(2)
        this._Choice(state, "KeyStateTypeCon", CmdEnumStateNames()).Grid_Column(1)

        ; 范围面板：起始X/Y、终止X/Y
        rp := pStack.Add("Grid").Name("RangePanel").Margin("0,4").Visibility("Collapsed")
        rp.Rows("32", "32")
        rp.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, 8, CmdEditorForm.FieldWidth)
        preview := rp.Add("Button").Name("BtnPreviewArea").Grid_RowSpan(2)
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").Cursor("Hand").Focusable("False")
            .ToolTip(GetLang("框选范围预览")).Tag("0")
            .HorizontalContentAlignment("Left").VerticalContentAlignment("Stretch")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        preview.InjectResources(ScreenAreaPreview.ButtonStyle(true))
        preview.Width("Auto").Margin("-7,0,4,0").SnapsToDevicePixels("True").UseLayoutRounding("True")
        labels := preview.Add("Grid").HorizontalAlignment("Stretch").VerticalAlignment("Stretch").IsHitTestVisible("False")
        labels.Rows("*", "*")
        CmdEditorForm.Label(labels, "起始坐标").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        CmdEditorForm.Label(labels, "终止坐标").Grid_Row(1).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        for i, endpoint in ["Start", "End"] {
            for j, axis in ["X", "Y"] {
                rp.Add("ComboBox").Grid_Row(i - 1).Grid_Column(2 * j - 1).Name(endpoint "Pos" axis)
                    .Height(28).MinHeight(28).VerticalAlignment("Center")
                    .HorizontalAlignment("Stretch").IsEditable("True")
            }
        }

        ; 进程面板
        proc := pStack.Add("StackPanel").Name("ProcPanel").Visibility("Collapsed")
        pp := CmdEditorForm.StretchRow(CmdEditorForm.Row(proc, "匹配方式")).Add("Grid").Grid_Column(1)
        pp.Cols(CmdEditorForm.FieldWidth, 16, CmdEditorForm.FieldWidth)
        this._Choice(pp, "ProcTargetTypeCon", WaitGui.ProcessTargetTypes)
        CmdEditorForm.Combo(pp, "ProcCon", true).Grid_Column(2)
        CmdEditorForm.Combo(pp, "ProcPidCon", true).Grid_Column(2).Visibility("Collapsed")

        ; 窗口面板
        wp := CmdEditorForm.StretchRow(CmdEditorForm.Row(pStack, "目标窗口", "WinPanel")).Visibility("Collapsed")
        winInput := wp.Add("Grid").Grid_Column(1)
        winInput.Cols("*", 6, "Auto")
        CmdEditorForm.WindowBindingCombo(winInput, "WinInfoCon")
        CmdEditorForm.TextButton(winInput, "BtnWinEdit", "编辑").Grid_Column(2)

        ; 文件面板
        fp := CmdEditorForm.StretchRow(CmdEditorForm.Row(pStack, "文件路径", "FilePanel")).Visibility("Collapsed")
        fileInput := fp.Add("Grid").Grid_Column(1)
        fileInput.Cols("*", 6, "Auto")
        fileField := fileInput.Add("Grid")
        CmdEditorForm.TextBox(fileField, "FilePathCon").Style("{StaticResource RmtSingleLineTextBox}")
        this._Placeholder(fileField, "FilePathCon", "请输入文件路径或选择浏览")
        CmdEditorForm.TextButton(fileInput, "BtnFileBrowse", "浏览").Grid_Column(2)

        pStack.Add("TextBlock").Name("HintPanel").TextWrapping("Wrap").Visibility("Collapsed").Margin("0,4")
            .Foreground("{DynamicResource TextSub}").VerticalAlignment("Center")

        tp := pStack.Add("StackPanel").Name("TimePanel").Visibility("Collapsed")
        tr := tp.Add("Grid")
        tr.Cols("*", 16, "*")
        timeMode := CmdEditorForm.Row(tr, "时间格式", "", "CommandLabel", "Center", "TimeModeLabel")
        this._Choice(timeMode, "TimeKindCon", []).Grid_Column(1)
        targetRow := CmdEditorForm.Row(tr, "目标", "TimeTargetFields", "CommandRightLabel", "Center", "TimeValueLabel").Grid_Column(2)
        CmdEditorForm.Combo(targetRow, "TimeValueCon", true).Grid_Column(1)
        tr.Add("CheckBox").Grid_Column(2).Name("TimeWaitOutsideCon")
            .Content(GetLang("在区间外继续")).VerticalAlignment("Center").Visibility("Collapsed")
        rangeRow := tp.Add("Grid").Name("TimeRangeFields")
        rangeRow.Cols("*", 16, "*")
        startRow := CmdEditorForm.Row(rangeRow, "开始", "", "CommandLabel", "Center", "TimeStartLabel")
        CmdEditorForm.Combo(startRow, "TimeStartCon", true).Grid_Column(1)
        endRow := CmdEditorForm.Row(rangeRow, "结束", "", "CommandRightLabel", "Center", "TimeEndLabel").Grid_Column(2)
        CmdEditorForm.Combo(endRow, "TimeEndCon", true).Grid_Column(1)

        confirm := pStack.Add("StackPanel").Name("ConfirmPanel").Visibility("Collapsed")
        promptRow := CmdEditorForm.Row(confirm, "提示")
        promptField := promptRow.Add("Grid").Grid_Column(1)
        CmdEditorForm.TextBox(promptField, "ConfirmPrompt").Style("{StaticResource RmtSingleLineTextBox}")
        this._Placeholder(promptField, "ConfirmPrompt", "请输入交互提示")
        option := WaitGui.ConfirmOptions[1]
        row := CmdEditorForm.Row(confirm, option[2])
        this._Choice(row, "Confirm" option[1], option[3]).Grid_Column(1)
        extra := confirm.Add("Grid").Name("ConfirmExtra")
        extra.Cols("*", 16, "*")
        for i, option in WaitGui.ConfirmOptions {
            if (i == 1)
                continue
            row := CmdEditorForm.Row(extra, option[2], "", i == 3 ? "CommandRightLabel" : "CommandLabel")
            if (i == 3)
                row.Name("ConfirmPauseBtnRow")
            this._Choice(row, "Confirm" option[1], option[3]).Grid_Column(1)
            if (i == 3)
                row.Grid_Column(2)
        }

        CommandTimeoutFields.Add(body, true, , , CmdEditorForm.LabelWidth())
        CmdEditorForm.Footer(body)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing", this.ui.id))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad", this.ui.id))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10034, "#指令手册/等待", this.TriggerConfirmation.Bind(this), "!l", "", this.OnClickPickArea.Bind(this))
        this.ui.BatchUpdate(CmdEditorF1Updates("area"))
        this.ui.OnEvent("WaitTypeCon", "SelectionChanged", ObjBindMethod(this, "OnWaitObjectChange"))
        this.ui.OnEvent("WaitConditionCon", "SelectionChanged", ObjBindMethod(this, "OnWaitConditionChange"))
        this.ui.OnEvent("ProcTargetTypeCon", "SelectionChanged", this.OnProcessTargetChange.Bind(this))
        this.ui.OnEvent("TimeKindCon", "SelectionChanged", ObjBindMethod(this, "OnTimeKindChange"))
        this.ui.OnEvent("BtnAddVar", "Click", ObjBindMethod(this, "OnAddCondition"))
        this.ui.Track("KeyCon")
        this.ui.OnEvent("KeyCon", "TextChanged", ObjBindMethod(this, "OnKeyTextChange"))
        this.ui.OnEvent("BtnWinEdit", "Click", ObjBindMethod(this, "OnClickWinEdit"))
        this.ui.OnEvent("BtnFileBrowse", "Click", ObjBindMethod(this, "OnClickFileBrowse"))
        this.ui.OnEvent("BtnPickKey", "Click", ObjBindMethod(this, "OnClickPickKey", false))
        this.ui.OnEvent("BtnPickJoy", "Click", ObjBindMethod(this, "OnClickPickKey", true))
        this.ui.OnEvent("BtnPreviewArea", "Click", this.OnPreviewArea.Bind(this))
        for name in ["StartPosX", "StartPosY", "EndPosX", "EndPosY"]
            this.ui.OnEvent(name, "LostFocus", this.RefreshAreaPreview.Bind(this))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    _ShowWindow() {
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    OnWindowLoad(id, *) {
        if (!IsObject(this.ui) || this.ui.id != id)
            return
        XamlWin.OnLoadTheme(this.ui)
        this.OnWaitConditionChange()
        if (IsObject(this.ui) && this.ui.id == id)
            this._RebuildConditions(this._initialConditions)
    }

    OnWindowClosing(id, *) {
        if (!IsObject(this.ui) || this.ui.id != id)
            return
        this._BindConfirmHotkey(false)
        this._ClearAreaInteraction()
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
        this._BindConfirmHotkey(false)
        this._ClearAreaInteraction()
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    _Placeholder(parent, field, text) {
        label := parent.Add("TextBlock").Name(field "Placeholder").Text(GetLang(text)).IsHitTestVisible("False")
            .Margin("6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}").Opacity("0.65")
        style := label.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" field "}").Value("")
            .Add("Setter").Property("Visibility").Value("Visible")
    }

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        if (!IsObject(this.ui))
            return
        batch := []
        this._QueueCombo(batch, comboName, items, text)
        this.ui.BatchUpdate(batch)
    }

    _QueueCombo(batch, comboName, items, text) {
        text := GetVariableComboText(items, text)
        batch.Push({ControlName: comboName, PropertyName: "ClearItems", Value: ""})
        for it in items {
            if (it == "")
                continue
            batch.Push(CmdEditorForm.ComboItemUpdate(comboName, it))
        }
        batch.Push({ControlName: comboName, PropertyName: "Text", Value: text})
    }

    _SelectedWaitType() {
        v := IsObject(this.ui) ? this.ui.Query("WaitConditionCon>SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0 || Integer(v) >= this._conditionKeys.Length)
            return ""
        if (this._waitObject == "确定")
            return "等待确定"
        return CmdEnumFromIndex(v, this._conditionKeys)
    }

    _PanelForWaitType(t) {
        switch t {
            case "等待变量值":
                return "VarPanel"
            case "等待按键按下", "等待按键松开":
                return "KeyPanel"
            case "等待屏幕变化":
                return "RangePanel"
            case "等待鼠标移动", "等待鼠标停止移动", "等待剪切板变化":
                return "HintPanel"
            case "等待进程存在", "等待进程关闭":
                return "ProcPanel"
            case "等待窗口存在", "等待窗口激活", "等待窗口屏幕变化", "等待窗口大小变化", "等待窗口移动", "等待窗口关闭", "等待窗口最小化":
                return "WinPanel"
            case "等待文件存在", "等待文件删除", "等待文件变化":
                return "FilePanel"
            case "等待时间", "等待时间区间":
                return "TimePanel"
            case "等待确定":
                return "ConfirmPanel"
        }
        return ""
    }

    Init(cmd) {
        cmdArr := cmd != "" ? SplitCommand(cmd) : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("等待")
        this.Data := GetMacroCMDData(this.SerialStr)
        sourceKey := GetLangKey(RegExReplace(this.SerialStr, "\d+"))
        if (sourceKey == "时间") {
            old := this.Data
            this.Data := WaitData()
            this.Data.WaitType := TimeNormSubMode(old) == "区间判断" ? "等待时间区间" : "等待时间"
            this.Data.TimeConfig := JSON.parse(JSON.stringify(old), , false)
            this.Data.Interval := old.CheckInterval
            ; 旧区间判断没有超时上限，保留原有的不匹配处理。
            this.Data.TimeoutMs := this.Data.WaitType == "等待时间区间" ? 0 : old.Timeout
            if (this.Data.WaitType == "等待时间区间")
                this.Data.TimeConfig.Param4 := TimeNormMismatch(old.Param4)
            this.SerialStr := AllocateCommandSerial("等待")
            this.Data.SerialStr := this.SerialStr
        } else if (sourceKey == "等待确定") {
            old := this.Data
            this.Data := WaitData()
            this.Data.WaitType := "等待确定"
            this.Data.TimeoutAction := ""
            this.Data.TimeoutMs := InputField(old, "TimeoutMs", 0)
            this.Data.ConfirmConfig.Type := InputField(old, "Type", "继续")
            this.Data.ConfirmConfig.Prompt := InputField(old, "Prompt", "")
            this.Data.ConfirmConfig.TimeoutAction := InputField(old, "TimeoutAction", "无")
            for option in WaitGui.ConfirmOptions {
                property := option[1]
                this.Data.ConfirmConfig.%property% := InputField(old, property, option[3][1])
            }
            this.SerialStr := AllocateCommandSerial("等待")
            this.Data.SerialStr := this.SerialStr
        }
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        batch := []
        batch.Push({ControlName: "RemarkCon", PropertyName: "Text", Value: cmdArr.Length >= 2 ? cmdArr[2] : ""})
        confirm := this.Data.ConfirmConfig
        this._confirmMode := InputField(confirm, "Type", "继续")
        this._SelectWaitType(CmdEnumWait(this.Data.WaitType))
        batch.Push({ControlName: "ConfirmPrompt", PropertyName: "Text", Value: InputField(confirm, "Prompt", "")})
        for option in WaitGui.ConfirmOptions {
            selected := InputField(confirm, option[1], option[3][1])
            batch.Push({ControlName: "Confirm" option[1], PropertyName: "SelectedIndex", Value: CmdEnumIndex(selected, option[3])})
        }
        action := TimeoutPolicy.Get(this.Data)
        CommandTimeoutFields.Init(this.ui, this.Data.TimeoutMs, action, this.Data.TimeoutStatusVar, true)
        panel := this._PanelForWaitType(CmdEnumWait(this.Data.WaitType))
        keyWait := panel == "KeyPanel"
        this._pickedKeyText := keyWait ? this.Data.Param1 : ""
        this._pickedKeys := keyWait ? this.Data.KeyOptions.KeyArr : []
        this._keyDevice := keyWait ? this.Data.KeyDevice : "键盘"
        if (this._keyDevice == "手柄" && this._pickedKeys.Length)
            this._pickedKeyText := this._FormatKeyText(this._pickedKeys, true)
        this._keyModes := []
        this._keyModeLabels := []
        batch.Push({ControlName: "KeyCon", PropertyName: "Text", Value: this._pickedKeyText})
        procWait := panel == "ProcPanel"
        processMode := procWait ? this.Data.ProcessTargetType : "进程名"
        name := procWait && processMode == "进程名" && this.Data.Param1 != "" ? this.Data.Param1 : "notepad.exe"
        pid := procWait && processMode == "PID" ? this.Data.Param1 : ""
        this._QueueCombo(batch, "ProcCon", GetGuiVarReferences("clipboard"), VariableInputText(name, true))
        this._QueueCombo(batch, "ProcPidCon", VariableInputItems("pid"), pid)
        batch.Push({ControlName: "ProcTargetTypeCon", PropertyName: "SelectedIndex",
            Value: CmdEnumIndex(processMode, WaitGui.ProcessTargetTypes)})
        winWait := panel == "WinPanel"
        batch.Push({ControlName: "WinInfoCon", PropertyName: "Text", Value: winWait ? this.Data.Param1 : "{宏设置窗口绑定}"})
        fileWait := panel == "FilePanel"
        batch.Push({ControlName: "FilePathCon", PropertyName: "Text", Value: fileWait ? this.Data.Param1 : ""})
        this.ui.BatchUpdate(batch)
        ; 坐标与下拉数据
        this._SetCombo("StartPosX", VariableInputItems("x"), GetLang(this.Data.StartPosX))
        this._SetCombo("StartPosY", VariableInputItems("y"), GetLang(this.Data.StartPosY))
        this._SetCombo("EndPosX", VariableInputItems("x"), GetLang(this.Data.EndPosX))
        this._SetCombo("EndPosY", VariableInputItems("y"), GetLang(this.Data.EndPosY))
        this._initialConditions := this.Data.Conditions
        if (!this._initialConditions.Length)
            this._initialConditions := [{Variable: "", Operator: "等于", Value: ""}]
        this._Choose("VarLogicCon", this.Data.ConditionLogic, CmdEnumLogicNames())
        timeState := ResolveWaitTimeEditorState(this.Data)
        cfg := timeState.config, range := timeState.range, kind := timeState.kind
        this._FillTimeKinds(range, kind)
        this._timeValues := Map()
        this._timeValueKey := ""
        saved := []
        if (cfg.Param1 != "")
            saved.Push(kind == "时间戳" ? this._NormalizeTimestampText(cfg.Param1) : cfg.Param1)
        second := range ? cfg.Param2 : InputField(cfg, "RandomMaxMs", "")
        if ((range || kind == "毫秒-随机") && second != "") {
            saved.Length := 2
            saved[2] := kind == "时间戳" ? this._NormalizeTimestampText(second) : second
        }
        if (saved.Length)
            this._timeValues[(range ? "区间" : "等待") kind] := saved
        this.ui.Update("TimeWaitOutsideCon", "IsChecked", InputField(cfg, "WaitOutside", false) ? "True" : "False")
        this._RefreshTimeTarget(range, kind)
        this._RefreshKeyCheckModes(this._pickedKeyText, keyWait ? this.Data.KeyOptions.CheckType : "")
        this._Choose("KeyStateTypeCon", keyWait ? this.Data.KeyOptions.StateType : "物理状态", CmdEnumStateNames())
    }

    ; 按类型显隐参数面板
    OnWaitConditionChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui) || this._loading)
            return
        ui := this.ui
        t := this._SelectedWaitType()
        ; 重填下拉列表时会短暂取消选中，等有效选项就绪后再刷新面板和快捷键。
        if (this.ui != ui || t == "")
            return
        show := this._PanelForWaitType(t)
        batch := []
        for name in ["VarPanel", "KeyPanel", "RangePanel", "ProcPanel", "WinPanel", "FilePanel", "HintPanel", "TimePanel", "ConfirmPanel"]
            batch.Push({ControlName: name, PropertyName: "Visibility", Value: name == show ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "VarLogicRow", PropertyName: "Visibility", Value: show == "VarPanel" ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "CommandTimeoutRow", PropertyName: "Visibility", Value: t == "等待时间" ? "Collapsed" : "Visible"})
        confirmation := t == "等待确定"
        if (confirmation)
            this._confirmMode := GetConfigKey(ui.Query("WaitConditionCon"), WaitGui.ConfirmModes)
        batch.Push({ControlName: "ConfirmExtra", PropertyName: "Visibility", Value: this._confirmMode != "继续" ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "ConfirmPauseBtnRow", PropertyName: "Visibility", Value: this._confirmMode == "继续&终止&暂停" ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "BtnCmdPlay", PropertyName: "Visibility", Value: confirmation ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "BtnCmdF1", PropertyName: "Visibility", Value: show == "RangePanel" ? "Visible" : "Collapsed"})
        hint := WaitConditionHint(t)
        if (hint != "")
            batch.Push({ControlName: "HintPanel", PropertyName: "Text", Value: GetLang(hint)})
        if (this.ui != ui)
            return
        ui.BatchUpdate(batch)
        if (this.ui != ui)
            return
        this._BindConfirmHotkey(confirmation)
        if (show == "RangePanel") {
            if (!this._areaHotkeys.Length && this.Hwnd())
                this._areaHotkeys := WinHotkey.Register(["F1"], this.OnClickPickArea.Bind(this), this.Hwnd(), true)
        } else {
            this._ClearAreaInteraction()
        }
        if (show == "KeyPanel")
            this._RefreshKeyCheckModes(ui.Query("KeyCon"))
        if (show == "ProcPanel")
            this.OnProcessTargetChange()
        if (show == "TimePanel") {
            range := t == "等待时间区间"
            kind := GetLangKey(ui.Query("TimeKindCon"))
            this._FillTimeKinds(range, kind)
            this.OnTimeKindChange()
        }
    }

    _ProcessTargetType() {
        return CmdEnumFromIndex(this.ui.Query("ProcTargetTypeCon>SelectedIndex"), WaitGui.ProcessTargetTypes)
    }

    OnProcessTargetChange(*) {
        if (!IsObject(this.ui) || this._loading)
            return
        byPid := this._ProcessTargetType() == "PID"
        this.ui.BatchUpdate([
            {ControlName: "ProcCon", PropertyName: "Visibility", Value: byPid ? "Collapsed" : "Visible"},
            {ControlName: "ProcPidCon", PropertyName: "Visibility", Value: byPid ? "Visible" : "Collapsed"}
        ])
    }

    OnClickWinEdit(state := "", ctrl := "", event := "") {
        if (MainSoftData.IsModalSubGui && this.ui != "") {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "WinInfoCon"))
    }

    OnClickFileBrowse(state := "", ctrl := "", event := "") {
        path := FileSelect(1, this.ui.Query("FilePathCon"), GetLang("选择文件"))
        if (path != "")
            this.ui.Update("FilePathCon", "Text", path)
    }

    OnClickPickKey(joy := false, *) {
        SetTimer(this._OpenKeyPicker.Bind(this, joy), -1)
    }

    _OpenKeyPicker(joy) {
        if (!IsObject(this.ui))
            return
        picker := joy ? JoyCheckGui() : KeyCheckGui()
        text := this.ui.Query("KeyCon")
        sameDevice := this._ResolveKeyDevice(text) == (joy ? "手柄" : "键盘")
        picker.SelectionData := {KeyArr: sameDevice ? this._ParseKeyText(text) : []}
        picker.OwnerHwnd := this.Hwnd()
        id := this.ui.id
        picker.SureBtnAction := (*) => IsObject(this.ui) && this.ui.id == id && this._AcceptKeys(picker, joy)
        this._keyPicker := picker
        picker.ShowGui("")
        if (joy)
            this._ShowJoyPickerInFront(picker)
    }

    _ShowJoyPickerInFront(picker, retries := 10) {
        ; 跨进程窗口拿到句柄时可能还没显示，此时请求激活会被系统忽略。
        hwnd := picker.Hwnd()
        if (!hwnd || this._keyPicker != picker || !picker.OwnerHwnd || picker.OwnerHwnd != this.Hwnd())
            return
        if (!DllCall("user32\IsWindowVisible", "Ptr", hwnd)) {
            if (retries > 0)
                SetTimer(this._ShowJoyPickerInFront.Bind(this, picker, retries - 1), -30)
            return
        }
        if (DllCall("user32\GetWindow", "Ptr", hwnd, "UInt", 4, "Ptr") != picker.OwnerHwnd)
            picker.ui.Update("Window", "NativeOwner", String(picker.OwnerHwnd))
        DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", 0,
            "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x03)
        DllCall("user32\SetForegroundWindow", "Ptr", hwnd)
    }

    _AcceptKeys(picker, joy) {
        if (!IsObject(this.ui))
            return
        picked := picker.Data.KeyArr.Clone()
        ; 手柄编辑器总是补齐摇杆的两个分量，单方向等待无需限制另一轴。
        if (joy && picked.Length == 2 && WaitKeysIncludeAxis(picked)) {
            if (RegExMatch(picked[1], ":0$") && !RegExMatch(picked[2], ":0$"))
                picked.RemoveAt(1)
            else if (RegExMatch(picked[2], ":0$") && !RegExMatch(picked[1], ":0$"))
                picked.RemoveAt(2)
        }
        keys := this._FormatKeyText(picked, joy)
        this._keyDevice := joy ? "手柄" : "键盘"
        this._pickedKeyText := keys
        this._pickedKeys := picked
        this.ui.Update("KeyCon", "Text", keys)
        this._RefreshKeyCheckModes(keys)
    }

    _FormatKeyText(keys, joy) {
        text := ""
        for key in keys {
            ; 保留 JoyA、JoyHome 等设备前缀，手动删减组合键时仍可辨认手柄。
            short := joy && RegExMatch(key, "^Joy(?:Dpad|Axis.+:)") ? JoyInternalToShort(key) : ""
            text .= (text == "" ? "" : "⎖") (short != "" ? short : key)
        }
        return text
    }

    _ResolveKeyDevice(text) {
        if (text == this._pickedKeyText)
            return this._keyDevice
        keys := GetPressKeyArr(text)
        for key in keys {
            if (RegExMatch(Trim(key), "i)^[1-4]?Joy|^(?:Dpad(?:Up|Down|Left|Right|None)|上|下|左|右|无方向|AxisLT|AxisRT|Axis[LR][XY](?:Min|Max))$"))
                return "手柄"
        }
        return WaitKeysIncludeAxis(keys) ? "手柄" : "键盘"
    }

    _ParseKeyText(text) {
        if (text == this._pickedKeyText && this._pickedKeys.Length)
            return this._pickedKeys.Clone()
        keys := []
        joy := this._ResolveKeyDevice(text) == "手柄"
        for key in GetPressKeyArr(text)
            if (Trim(key) != "")
                keys.Push(joy ? NormalizeWaitGamepadKey(Trim(key)) : Trim(key))
        return keys
    }

    OnKeyTextChange(state, *) {
        if (IsObject(this.ui) && !this._loading && IsObject(state) && state.Has("KeyCon"))
            this._RefreshKeyCheckModes(state["KeyCon"])
    }

    _RefreshKeyCheckModes(text, selected := "") {
        keys := this._ParseKeyText(text)
        analog := WaitKeysIncludeAxis(keys)
        modes := analog ? CmdEnumJoyAnalogNames() : CmdEnumKeyCheckNames()
        if (analog)
            modes.Push("按方向比较")
        axisDefault := analog ? DefaultWaitAxisComparison(keys) : ""
        release := !analog && this._SelectedWaitType() == "等待按键松开"
        labels := release ? ["全部松开", "有一个松开"] : modes
        if (this._keyModeLabels.Length && this._keyModeLabels[1] == labels[1]) {
            if (analog && axisDefault != this._axisDefault) {
                current := CmdEnumFromIndex(this.ui.Query("KeyCheckTypeCon>SelectedIndex"), modes)
                if (current == this._axisDefault)
                    this._Choose("KeyCheckTypeCon", axisDefault, modes)
                this._axisDefault := axisDefault
            }
            return
        }
        this._axisDefault := axisDefault
        this.ui.Update("KeyStateRow", "Visibility", analog ? "Collapsed" : "Visible")
        if (analog && selected == "")
            selected := axisDefault
        if (selected == "" && this._keyModes.Length)
            selected := CmdEnumFromIndex(this.ui.Query("KeyCheckTypeCon>SelectedIndex"), this._keyModes)
        this._keyModes := modes
        this._keyModeLabels := labels
        this.ui.Update("KeyCheckTypeCon", "ClearItems", "")
        for label in labels
            this.ui.Update("KeyCheckTypeCon", "AddItem", GetLang(label))
        this._Choose("KeyCheckTypeCon", selected, modes)
    }

    OnClickPickArea(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui) || this._SelectedWaitType() != "等待屏幕变化" || IsObject(this._areaAction))
            return
        id := this.ui.id
        ; 标题栏点击可能尚未松开，按键状态异常时放弃本次拾取。
        if !KeyWait("LButton", "T0.5")
            return
        if (!IsObject(this.ui) || this.ui.id != id || this._SelectedWaitType() != "等待屏幕变化"
            || IsObject(this._areaAction) || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        action := this.OnAreaPicked.Bind(this, id)
        this._areaAction := action
        try TogSelectArea(true, action)
        finally {
            if (this._areaAction == action)
                this._areaAction := ""
        }
    }

    OnAreaPicked(id, x1, y1, x2, y2) {
        if (!IsObject(this.ui) || this.ui.id != id || this._SelectedWaitType() != "等待屏幕变化")
            return
        if (Abs(x2 - x1) < WaitGui.MinScreenAreaSize || Abs(y2 - y1) < WaitGui.MinScreenAreaSize)
            return
        this._SetPreviewArea(x1, y1, x2, y2)
    }

    _SetPreviewArea(x1, y1, x2, y2) {
        this.ui.Update("StartPosX", "Text", x1)
        this.ui.Update("StartPosY", "Text", y1)
        this.ui.Update("EndPosX", "Text", x2)
        this.ui.Update("EndPosY", "Text", y2)
        this.RefreshAreaPreview()
    }

    OnPreviewArea(*) {
        if (this._SelectedWaitType() != "等待屏幕变化")
            return
        this._previewShowing := !this._previewShowing
        this.ui.Update("BtnPreviewArea", "Tag", this._previewShowing ? "1" : "0")
        this.RefreshAreaPreview()
    }

    RefreshAreaPreview(*) {
        if (!this._previewShowing) {
            this._areaPreview.Hide()
            return
        }
        x1 := this.ui.Query("StartPosX"), y1 := this.ui.Query("StartPosY")
        x2 := this.ui.Query("EndPosX"), y2 := this.ui.Query("EndPosY")
        if (IsNumber(x1) && IsNumber(y1) && IsNumber(x2) && IsNumber(y2) && x1 != x2 && y1 != y2)
            this._areaPreview.Show(Min(x1, x2), Min(y1, y2), Abs(x2 - x1), Abs(y2 - y1), this._SetPreviewArea.Bind(this))
        else
            this._areaPreview.Hide()
    }

    _ClearAreaInteraction() {
        WinHotkey.UnregisterAll(this._areaHotkeys)
        this._areaHotkeys := []
        if (IsObject(this._areaAction) && MainSoftData.SelectAreaAction == this._areaAction)
            SelectAreaCancel()
        if (this._previewShowing && IsObject(this.ui))
            this.ui.Update("BtnPreviewArea", "Tag", "0")
        this._previewShowing := false
        this._areaPreview.Hide()
    }

    _BindConfirmHotkey(enable) {
        if (enable && !this._confirmHotkeys.Length && this.Hwnd())
            this._confirmHotkeys := WinHotkey.Register(["!l"], this.TriggerConfirmation.Bind(this), this.Hwnd(), true)
        else if (!enable && this._confirmHotkeys.Length) {
            WinHotkey.UnregisterAll(this._confirmHotkeys)
            this._confirmHotkeys := []
        }
    }

    TriggerConfirmation(*) {
        if (this._SelectedWaitType() == "等待确定" && this.CheckIfValid()) {
            RunEditorMacroPreview(this.SaveWaitData())
        }
    }

    _GenerateRemark(data) {
        return data.WaitType == "等待确定" ? GetLang(data.ConfirmConfig.Type) : ""
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveWaitData()
        action := this.SureBtnAction
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    CheckIfValid() {
        t := this._SelectedWaitType()
        if (t == "") {
            RmtDialog.Info(GetLang("请选择等待条件"))
            return false
        }
        switch t {
            case "等待变量值":
                for condition in this._ReadConditions() {
                    if ((condition.Operator == "变量存在" || condition.Operator == "变量不存在")
                        && !WaitIsVariableReference(condition.Variable)) {
                        RmtDialog.Info(GetLang("检查变量是否存在时，请输入 {变量名}"))
                        return false
                    }
                    if (Trim(condition.Variable) == "") {
                        RmtDialog.Info(GetLang("请输入变量名或数值"))
                        return false
                    }
                }
            case "等待按键按下", "等待按键松开":
                if (!this._ParseKeyText(Trim(this.ui.Query("KeyCon"))).Length) {
                    RmtDialog.Info(GetLang("请输入等待的按键"))
                    return false
                }
            case "等待进程存在", "等待进程关闭":
                byPid := this._ProcessTargetType() == "PID"
                target := Trim(this.ui.Query(byPid ? "ProcPidCon" : "ProcCon"))
                if (byPid && (target == "" || (IsNumber(target) && !WaitParsePid(target)))) {
                    RmtDialog.Info(GetLang("请输入有效的 PID 或变量名"))
                    return false
                }
                if (target == "") {
                    RmtDialog.Info(GetLang("请输入进程名"))
                    return false
                }
            case "等待窗口存在", "等待窗口激活", "等待窗口屏幕变化", "等待窗口大小变化", "等待窗口移动", "等待窗口关闭", "等待窗口最小化":
                if (Trim(this.ui.Query("WinInfoCon")) == "") {
                    RmtDialog.Info(GetLang("目标窗口不能为空"))
                    return false
                }
            case "等待文件存在", "等待文件删除", "等待文件变化":
                if (Trim(this.ui.Query("FilePathCon")) == "") {
                    RmtDialog.Info(GetLang("请输入文件路径"))
                    return false
                }
            case "等待屏幕变化":
                if (!this._ValidateScreenArea())
                    return false
            case "等待时间":
                return this._ValidateTime()
            case "等待时间区间":
                if (!this._ValidateTime())
                    return false

        }
        data := {}
        CommandTimeoutFields.Read(this.ui, data, true)
        if (!TimeoutPolicy.ValidMs(data.TimeoutMs, 4294967295, 0)) {
            RmtDialog.Info(GetLang("超时请输入 0 到 4294967295 的整数（毫秒）"))
            return false
        }
        return CommandTimeoutFields.ValidateStatus(data)
    }

    SaveWaitData(commitRemark := false) {
        previousType := this.Data.WaitType
        this.Data.WaitType := this._SelectedWaitType()
        t := this.Data.WaitType
        if (t != "等待时间")
            CommandTimeoutFields.Read(this.ui, this.Data, true)
        switch t {
            case "等待确定":
                cfg := this.Data.ConfirmConfig
                cfg.Type := GetConfigKey(this.ui.Query("WaitConditionCon"), WaitGui.ConfirmModes)
                cfg.Prompt := this.ui.Query("ConfirmPrompt")
                for option in WaitGui.ConfirmOptions {
                    property := option[1]
                    cfg.%property% := GetConfigKey(this.ui.Query("Confirm" property), option[3])
                }
            case "等待变量值":
                this.Data.Conditions := this._ReadConditions()
                this.Data.Param1 := this.Data.Conditions[1].Variable
                this.Data.Param2 := this.Data.Conditions[1].Value
                this.Data.ConditionLogic := CmdEnumLogic(this.ui.Query("VarLogicCon"))
            case "等待按键按下", "等待按键松开":
                this.Data.Param1 := Trim(this.ui.Query("KeyCon"))
                this.Data.KeyDevice := this._ResolveKeyDevice(this.Data.Param1)
                keys := this._ParseKeyText(this.Data.Param1)
                if (this.Data.KeyDevice == "手柄")
                    this.Data.Param1 := this._FormatKeyText(keys, false)
                this.Data.KeyOptions := {
                    KeyArr: keys,
                    CheckType: CmdEnumFromIndex(this.ui.Query("KeyCheckTypeCon>SelectedIndex"), this._keyModes),
                    StateType: CmdEnumFromIndex(this.ui.Query("KeyStateTypeCon>SelectedIndex"), CmdEnumStateNames())
                }
                this.Data.Param2 := ""
            case "等待屏幕变化":
                this.Data.StartPosX := VariableInputText(this.ui.Query("StartPosX"))
                this.Data.StartPosY := VariableInputText(this.ui.Query("StartPosY"))
                this.Data.EndPosX := VariableInputText(this.ui.Query("EndPosX"))
                this.Data.EndPosY := VariableInputText(this.ui.Query("EndPosY"))
                this.Data.Param1 := ""
                this.Data.Param2 := ""
            case "等待鼠标移动", "等待鼠标停止移动", "等待剪切板变化":
                this.Data.Param1 := ""
                this.Data.Param2 := ""
            case "等待进程存在", "等待进程关闭":
                this.Data.ProcessTargetType := this._ProcessTargetType()
                StoreVariableInput(this.Data, "Param1", Trim(this.ui.Query(this.Data.ProcessTargetType == "PID" ? "ProcPidCon" : "ProcCon")))
                this.Data.Param2 := ""
            case "等待窗口存在", "等待窗口激活", "等待窗口屏幕变化", "等待窗口大小变化", "等待窗口移动", "等待窗口关闭", "等待窗口最小化":
                this.Data.Param1 := this.ui.Query("WinInfoCon")
                this.Data.Param2 := ""
            case "等待文件存在", "等待文件删除", "等待文件变化":
                StoreVariableInput(this.Data, "Param1", this.ui.Query("FilePathCon"))
                this.Data.Param2 := ""
            case "等待时间", "等待时间区间":
                cfg := this.Data.TimeConfig
                cfg.SubMode := t == "等待时间区间" ? "区间判断" : "等待"
                kind := GetLangKey(this.ui.Query("TimeKindCon"))
                if (t == "等待时间区间") {
                    cfg.Param1 := VariableInputText(this.ui.Query("TimeStartCon"))
                    cfg.Param2 := VariableInputText(this.ui.Query("TimeEndCon"))
                    if (kind == "时间戳") {
                        cfg.Param1 := this._NormalizeTimestampText(cfg.Param1)
                        cfg.Param2 := this._NormalizeTimestampText(cfg.Param2)
                    }
                    cfg.Param5 := kind
                    cfg.WaitOutside := this.ui.Query("TimeWaitOutsideCon") == "True" ? 1 : 0
                    if (previousType != "等待时间区间" || cfg.WaitOutside)
                        cfg.Param4 := "等待"
                } else {
                    cfg.Param1 := VariableInputText(this.ui.Query(kind == "毫秒-随机" ? "TimeStartCon" : "TimeValueCon"))
                    if (kind == "时间戳")
                        cfg.Param1 := this._NormalizeTimestampText(cfg.Param1)
                    if (kind == "毫秒-随机")
                        cfg.RandomMaxMs := this.ui.Query("TimeEndCon")
                    cfg.Param2 := kind
                }

        }
        CommandStr := FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark
            , this._GenerateRemark.Bind(this), commitRemark)
        SaveMacroCMDData(this.Data)
        if (t != "等待时间")
            TimeoutPolicy.RegisterStatus(this.Data)
        return CommandStr
    }

    _ValidateScreenArea() {
        vals := []
        for n in ["StartPosX", "StartPosY", "EndPosX", "EndPosY"] {
            v := Trim(this.ui.Query(n))
            if (v == "") {
                RmtDialog.Info(GetLang("屏幕范围过小"))
                return false
            }
            vals.Push(v)
        }
        loop 2 {
            start := vals[A_Index], finish := vals[A_Index + 2]
            if (IsNumber(start) && IsNumber(finish) && Abs(Integer(finish) - Integer(start)) < WaitGui.MinScreenAreaSize) {
                RmtDialog.Info(GetLang("屏幕范围过小"))
                return false
            }
        }
        return true
    }

    static CompareKeys := ["大于", "大于等于", "等于", "不等于", "小于等于", "小于", "包含", "变量存在", "变量不存在"]

    _Choice(parent, name, keys) {
        combo := CmdEditorForm.Combo(parent, name)
        for key in keys
            CmdEditorForm.ComboItem(combo, GetLang(key))
        return combo
    }

    _Choose(name, value, keys) {
        this.ui.Update(name, "SelectedIndex", String(CmdEnumIndex(value, keys)))
    }

    _SelectWaitType(type) {
        for index, waitObject in WaitObjectNames() {
            for key in WaitConditionsForObject(waitObject) {
                if (key == type) {
                    this.ui.Update("WaitTypeCon", "SelectedIndex", index - 1)
                    this._FillWaitConditions(waitObject, type)
                    return
                }
            }
        }
        this.ui.Update("WaitTypeCon", "SelectedIndex", CmdEnumIndex("时间", WaitObjectNames()))
        this._FillWaitConditions("时间", "等待时间")
    }

    _FillWaitConditions(waitObject, selected := "") {
        this._waitObject := waitObject
        this._conditionKeys := waitObject == "确定" ? WaitGui.ConfirmModes.Clone() : WaitConditionsForObject(waitObject)
        if (waitObject == "确定" && this.Data.ConfirmConfig.Type == "继续&取消")
            this._conditionKeys.Push("继续&取消")
        batch := [
            {ControlName: "WaitConditionRow", PropertyName: "Visibility", Value: this._conditionKeys.Length > 1 ? "Visible" : "Collapsed"},
            {ControlName: "WaitConditionCon", PropertyName: "ClearItems", Value: ""}
        ]
        for key in this._conditionKeys {
            label := waitObject == "确定" ? key : (key == "等待时间" ? "等待" : (key == "等待时间区间" ? "区间判断" : SubStr(key, 3)))
            batch.Push({ControlName: "WaitConditionCon", PropertyName: "AddItem", Value: GetLang(label)})
        }
        index := CmdEnumIndex(waitObject == "确定" ? this._confirmMode : selected, this._conditionKeys)
        batch.Push({ControlName: "WaitConditionCon", PropertyName: "SelectedIndex", Value: index})
        this.ui.BatchUpdate(batch)
    }

    OnWaitObjectChange(*) {
        if (this._loading || !IsObject(this.ui))
            return
        index := this.ui.Query("WaitTypeCon>SelectedIndex")
        waitObjects := WaitObjectNames()
        if (!IsNumber(index) || index < 0 || index >= waitObjects.Length)
            return
        waitObject := waitObjects[index + 1]
        if (this._waitObject != waitObject)
            this._FillWaitConditions(waitObject)
        this.OnWaitConditionChange()
    }

    _FillTimeKinds(range, selected) {
        keys := range ? ["时刻", "时间戳"] : ["毫秒", "毫秒-随机", "时间戳", "时长", "时刻"]
        if (this.HasProp("_timeRange") && this._timeRange == range)
            return
        this._timeRange := range
        this.ui.Update("TimeKindCon", "ClearItems", "")
        for key in keys
            this.ui.Update("TimeKindCon", "AddItem", GetLang(key))
        this._Choose("TimeKindCon", selected, keys)
    }

    OnTimeKindChange(*) {
        if (!IsObject(this.ui) || this._loading)
            return
        kind := GetLangKey(this.ui.Query("TimeKindCon"))
        if (kind == "")
            return
        range := this._timeRange
        random := kind == "毫秒-随机"
        pair := range || random
        this._RefreshTimeTarget(range, kind)
        label := kind == "毫秒" ? "时长(ms)" : (kind == "时刻" || kind == "时间戳" ? "目标时间" : "时长")
        help := CmdEditorForm.TimeValueTip(kind)
        for name in ["TimeValueLabel", "TimeStartLabel", "TimeEndLabel"]
            this.ui.Update(name, "ToolTip", help)
        this.ui.Update("TimeValueLabel", "Text", GetLang(label))
        this.ui.Update("TimeStartLabel", "Text", GetLang(random ? "最短" : "开始"))
        this.ui.Update("TimeEndLabel", "Text", GetLang(random ? "最长" : "结束"))
        this.ui.Update("TimeTargetFields", "Visibility", pair ? "Collapsed" : "Visible")
        this.ui.Update("TimeRangeFields", "Visibility", pair ? "Visible" : "Collapsed")
        this.ui.Update("TimeWaitOutsideCon", "Visibility", range ? "Visible" : "Collapsed")
    }

    _RefreshTimeTarget(range, kind) {
        key := (range ? "区间" : "等待") kind
        if (key == this._timeValueKey)
            return
        if (this._timeValueKey != "") {
            edited := []
            edited.Length := this._timeTargetControls.Length
            changed := false
            for i, name in this._timeTargetControls {
                current := this.ui.Query(name)
                if (current != this._timeDefaults[i]) {
                    edited[i] := current
                    changed := true
                }
            }
            if (changed)
                this._timeValues[this._timeValueKey] := edited
            else if (this._timeValues.Has(this._timeValueKey))
                this._timeValues.Delete(this._timeValueKey)
        }
        this._timeValueKey := key
        if (range) {
            this._timeTargetControls := ["TimeStartCon", "TimeEndCon"]
            today := SubStr(A_Now, 1, 8)
            this._timeDefaults := kind == "时间戳"
                ? [String(TimeStrToStamp(today "060000")), String(TimeStrToStamp(today "180000"))]
                : ["09:00:00", "18:00:00"]
        } else if (kind == "毫秒-随机") {
            this._timeTargetControls := ["TimeStartCon", "TimeEndCon"]
            this._timeDefaults := ["500", "1000"]
        } else {
            this._timeTargetControls := ["TimeValueCon"]
            switch kind {
                case "时长": this._timeDefaults := ["00:00:10"]
                case "毫秒": this._timeDefaults := ["500"]
                case "时间戳": this._timeDefaults := [String(UnixNow() + 60000)]
                default: this._timeDefaults := ["14:30:00"]
            }
        }
        saved := this._timeValues.Get(key, [])
        switch kind {
            case "时间戳": items := VariableInputItems("timeVars", "timestamp")
            case "时刻": items := VariableInputItems("clockText")
            default: items := VariableInputItems("scalar")
        }
        for i, name in this._timeTargetControls
            this._SetCombo(name, items, GetLang(saved.Has(i) ? saved[i] : this._timeDefaults[i]))
    }

    _NormalizeTimestampText(value) {
        ms := TimeEpochMilliseconds(value)
        return ms == "" ? value : String(ms)
    }

    _ConditionRow(i, canDelete) {
        row := XAML_Generator("Grid").Margin("0,2")
        ; 片段会被 XamlReader.Parse 单独解析，必须自带命名空间。
        ; DangerIconButton 注入的样式里有 x:Name="Bd"，只声明默认 xmlns 会报
        ; 「x 是未声明的前缀」，整行加不进来。
        row.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
        row.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
        row.Cols("*", 8, "*", 8, "*", 6, 28)
        ; 比较符两侧各让出 20px 给变量框，保留整行宽度与控件间距。
        CmdEditorForm.Combo(row, "VarName_" i, true).Margin("0,0,-20,0")
        this._Choice(row, "VarCompare_" i, WaitGui.CompareKeys).Grid_Column(2).Margin("20,0,20,0")
        CmdEditorForm.Combo(row, "VarValue_" i, true).Grid_Column(4).Margin("-20,0,0,0")
        CmdEditorForm.DangerIconButton(row, "BtnDeleteVar_" i, 0xE74D, "删除").Grid_Column(6)
            .IsEnabled(canDelete ? "True" : "False")
        return row.ToStringAndRelease()
    }

    _RebuildConditions(conditions) {
        ui := this.ui
        if (!IsObject(ui))
            return
        this._conditionCount := conditions.Length
        this.ui.Update("VarRows", "ClearItems", "")
        for i, condition in conditions {
            batch := [{ControlName: "VarRows", PropertyName: "AddXamlItem", Value: this._ConditionRow(i, conditions.Length > 1)}]
            items := GetCompareGuiVarArr(condition.Operator)
            this._QueueCombo(batch, "VarName_" i, items, TranslateBuiltinVarReferences(condition.Variable, true))
            this._QueueCombo(batch, "VarValue_" i, items, TranslateBuiltinVarReferences(condition.Value, true))
            batch.Push({ControlName: "VarCompare_" i, PropertyName: "SelectedIndex",
                Value: CmdEnumIndex(condition.Operator, WaitGui.CompareKeys)})
            existsTest := condition.Operator == "变量存在" || condition.Operator == "变量不存在"
            batch.Push({ControlName: "VarValue_" i, PropertyName: "Visibility", Value: existsTest ? "Collapsed" : "Visible"})
            if (this.ui != ui)
                return
            ui.BatchUpdate(batch)
            if (this.ui != ui)
                return
            this._BindConditionEvent("VarCompare_" i, "SelectionChanged", this.OnConditionOperator.Bind(this, i))
            this._BindConditionEvent("BtnDeleteVar_" i, "Click", this.OnDeleteCondition.Bind(this, i))
        }
    }

    _BindConditionEvent(name, event, handler) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(event))
            this.ui.events[name][event] := []
        this.ui.OnEvent(name, event, handler)
    }

    _ReadConditions() {
        conditions := []
        loop this._conditionCount {
            i := A_Index
            operator := GetLangKey(this.ui.Query("VarCompare_" i))
            conditions.Push({Variable: TranslateBuiltinVarReferences(this.ui.Query("VarName_" i)),
                Operator: operator, Value: TranslateBuiltinVarReferences(this.ui.Query("VarValue_" i))})
        }
        return conditions
    }

    OnAddCondition(*) {
        conditions := this._ReadConditions()
        conditions.Push({Variable: "", Operator: "等于", Value: ""})
        this._RebuildConditions(conditions)
        this.ui.Update("VarScroll", "ScrollToEnd", "")
    }

    OnDeleteCondition(i, *) {
        if (this._conditionCount <= 1)
            return
        conditions := this._ReadConditions()
        conditions.RemoveAt(i)
        this._RebuildConditions(conditions)
    }

    OnConditionOperator(i, *) {
        ui := this.ui
        if (!IsObject(ui))
            return
        values := ui.Query("VarCompare_" i, "VarName_" i, "VarValue_" i)
        if (this.ui != ui || values.Count != 3)
            return
        operator := GetLangKey(values["VarCompare_" i])
        items := GetCompareGuiVarArr(operator)
        for name in ["VarName_" i, "VarValue_" i]
            this._SetCombo(name, items, values[name])
        if (this.ui != ui)
            return
        this._RefreshConditionValue(i, operator)
    }

    _RefreshConditionValue(i, operator) {
        existsTest := operator == "变量存在" || operator == "变量不存在"
        this.ui.Update("VarValue_" i, "Visibility", existsTest ? "Collapsed" : "Visible")
    }

    _ValidateTime() {
        range := this._SelectedWaitType() == "等待时间区间"
        kind := GetLangKey(this.ui.Query("TimeKindCon"))
        random := kind == "毫秒-随机"
        value := Trim(this.ui.Query(range || random ? "TimeStartCon" : "TimeValueCon"))
        end := range || random ? Trim(this.ui.Query("TimeEndCon")) : ""
        if (random && (value == "" || end == "" || (IsNumber(end) && WaitParseMilliseconds(end) < 0)
            || (IsNumber(value) && IsNumber(end) && Number(value) >= Number(end)))) {
            RmtDialog.Info(GetLang("最短时间必须小于最长时间，均可使用变量"))
            return false
        }
        if (value == "" || (range && end == "")) {
            RmtDialog.Info(GetLang("请输入目标时间或区间起止时间"))
            return false
        }
        if ((kind == "毫秒" || random) && IsNumber(value) && WaitParseMilliseconds(value) < 0) {
            RmtDialog.Info(GetLang("请输入有效的毫秒整数或变量名"))
            return false
        }
        if (kind == "时刻") {
            for clock in [value, end] {
                if (RegExMatch(clock, "^[0-9: ]+$") && InStr(clock, ":") && StrSplit(clock, ":").Length < 6
                    && !RegExMatch(clock, "^(?:[01]?[0-9]|2[0-3]):[0-5]?[0-9](?::[0-5]?[0-9])?$")) {
                    RmtDialog.Info(GetLang("时刻格式应为 00:00:00 至 23:59:59"))
                    return false
                }
            }
        }
        if (kind == "时长" && RegExMatch(value, "^[0-9:. ]+$") && TimeParseDurationSecs(value, "时长") <= 0) {
            RmtDialog.Info(GetLang("时长必须大于0"))
            return false
        }
        return true
    }

}
