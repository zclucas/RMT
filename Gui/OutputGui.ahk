#Requires AutoHotkey v2.0

; =====================================================================
; 输出编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class OutputGui {
    static OutputKeys := ["发送内容", "粘贴内容", "悬浮显示", "宏监视器", "复制到剪切板"]

    _autoRemark := ""
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.Data := ""
        this.SerialStr := ""
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._batching := true
        try this.Init(cmd)
        finally {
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
        title := this.ParentTile GetLang("输出编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := chrome.Body.Add("Grid").Margin("16,10,16,12")
        ; HudPosRow 可折叠：Grid 行 Auto（Collapsed 收 0），行内 Height=36 与上下同间隔。
        body.Rows("36", "22", "Auto", "36", "Auto", "56")
        body.Cols(CmdEditorForm.PairColumns()*)

        ; 行0：输出类型 + 备注（白底，内边距与下拉框一致）
        CmdEditorForm.Label(body, "输出方式").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").Margin("0")
        ot := body.Add("ComboBox").Grid_Row(0).Grid_Column(1).Name("OutputTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        ; 输出方式选项由 Init 统一填充，保留原始字符串供回读与保存。
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(3).VerticalAlignment("Center")
        CmdEditorForm.TextBox(body, "RemarkCon", 26).Grid_Row(0).Grid_Column(4).VerticalAlignment("Center")

        ; 隐藏：旧「保存变量」仍供 Init/Save 读写，字符变量类型已移除故不展示
        hidden := body.Add("StackPanel").Grid_Row(4).Name("VarNameRow").Visibility("Collapsed")
        hidden.Add("ComboBox").Name("VariableNameCombo").IsEditable("True")

        ; 行1-2：输出内容换行；标签右移，与文本框内文字左对齐（内容边距保持不变）
        CmdEditorForm.Label(body, "输出内容").Grid_Row(1).Grid_Column(0).VerticalAlignment("Bottom").Margin("0")
        body.Add("TextBox").Grid_Row(2).Grid_Column(0).Grid_ColumnSpan(5).Name("TextCon").AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .VerticalContentAlignment("Top").HorizontalContentAlignment("Left").Padding("2,4").MinHeight(72).Margin("0,4,0,4")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        ; 行3：变量数组（标签与输出类型对齐）
        CmdEditorForm.Label(body, "变量数组").Grid_Row(3).Grid_Column(0).ToolTip(GetLang("追加名插入名称，追加值在执行时取值。")).VerticalAlignment("Center").Margin("0")
        varRow := body.Add("Grid").Grid_Row(3).Grid_Column(1).Grid_ColumnSpan(4)
        varRow.Cols("90", "8", "*", "8", "70", "8", "70")
        vt := varRow.Add("ComboBox").Grid_Column(0).Name("VarTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center").SelectedIndex("0")
        vt.Add("ComboBoxItem").Content(GetLang("变量"))
        vt.Add("ComboBoxItem").Content(GetLang("数组"))
        varRow.Add("ComboBox").Grid_Column(2).Name("VariCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        addName := varRow.Add("Button").Grid_Column(4).Name("BtnAddName").Content(GetLang("追加名")).Height(26).MinHeight(26).VerticalAlignment("Center")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand")
        addName.InjectResources(XamlFluentButtonStyle())
        addValue := varRow.Add("Button").Grid_Column(6).Name("BtnAddValue").Content(GetLang("追加值")).Height(26).MinHeight(26).VerticalAlignment("Center")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand")
        addValue.InjectResources(XamlFluentButtonStyle())

        ; 行 4：悬浮显示位置选择，其它输出类型下隐藏
        hudRow := body.Add("Grid").Grid_Row(4).Grid_ColumnSpan(5).Name("HudPosRow").Height(36).MinHeight(36).Visibility("Collapsed")
        hudRow.Cols(CmdEditorForm.LabelWidth(), "*", 16, CmdEditorForm.LabelWidth() + (CmdEditorForm.Width - 32 - 16) / 2 - CmdEditorForm.LabelWidth())
        CmdEditorForm.Label(hudRow, "显示位置").Grid_Column(0).VerticalAlignment("Center").Margin("0")
        hp := hudRow.Add("ComboBox").Grid_Column(1).Name("HudPosCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in HudPosLabels()
            hp.Add("ComboBoxItem").Content(t)
        hudRow.Add("TextBlock").Grid_Column(3).Text(GetLang("运行中可直接拖动调整")).VerticalAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource TextSub}")

        ; 行 5：确定
        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(5).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,6")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10027, "#指令手册/输出", XamlWin.BindCurrent(this, "TriggerMacro"))
        this.ui.OnEvent("OutputTypeCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnChangeOutputType"))
        this.ui.OnEvent("VarTypeCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnRefreshVarType"))
        this.ui.OnEvent("BtnAddName", "Click", XamlWin.BindCurrent(this, "OnClickAddVarNameBtn"))
        this.ui.OnEvent("BtnAddValue", "Click", XamlWin.BindCurrent(this, "OnClickAddVarValueBtn"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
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

    ; 非编辑 ComboBox：设置候选项 + 按文本选中
    _SetDDL(comboName, items, text) {
        if (!IsObject(this.ui))
            return
        this._ComboPush(comboName, "ClearItems", "")
        for i, it in items {
            if (it == "")
                continue
            if (comboName == "OutputTypeCombo")
                this._ComboPush(comboName, "AddXamlItem", this._OutputTypeItemXml(it, OutputGui.OutputKeys[i]))
            else
                this._ComboPush(comboName, "AddItem", it)
        }
        for i, it in items {
            if (it == text) {
                this._ComboPush(comboName, "SelectedIndex", String(i - 1))
                return
            }
        }
        ; 旧配置可能保存字符变量或已迁移到提示的类型，不能默认改成向前台发键。
        if (comboName == "OutputTypeCombo" && text != "") {
            this._ComboPush(comboName, "AddItem", text)
            this._ComboPush(comboName, "SelectedIndex", String(items.Length))
            return
        }
        this._ComboPush(comboName, "SelectedIndex", "0")
    }

    ; Content 保留原始文字，图标仅用于显示，不进入输出方式的保存值。
    _OutputTypeItemXml(label, key := "") {
        static glyphs := Map("发送内容", 0xE724, "粘贴内容", 0xE77F, "悬浮显示", 0xE8A7, "宏监视器", 0xE9D9, "复制到剪切板", 0xE8C8)
        item := XAML_Generator("ComboBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .Content(label).TextSearch_Text(label)
        panel := item.Add("ComboBoxItem.ContentTemplate").Add("DataTemplate").Add("StackPanel").Orientation("Horizontal")
        panel.Add("TextBlock").Text(Chr(glyphs[key != "" ? key : GetLangKey(label)])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(16).Margin("0,0,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        panel.Add("TextBlock").Text(label).VerticalAlignment("Center")
        return item.ToStringAndRelease()
    }

    ; 可编辑 ComboBox：候选项 + 当前文本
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

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("输出")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)
        this.DLVariableArr := GetGuiVarReferences("all")
        if (this.Data.VariableName == "")
            this.Data.VariableName := "Data"

        this.ui.Update("TextCon", "Text", GetLangStr(this.Data.Text, 1))
        this._SetDDL("OutputTypeCombo", GetLangArr(OutputGui.OutputKeys), GetLang(this.Data.OutputType))
        this._SetDDL("HudPosCombo", HudPosLabels(), this.Data.HudPos)
        this._SetCombo("VariableNameCombo", GetGuiVarArr(), GetLang(this.Data.VariableName))
        this._SetDDL("VarTypeCombo", GetLangArr(["变量", "数组"]), GetLang("变量"))
        this._SetDDL("VariCombo", this.DLVariableArr, "")
        this.ui.Update("VariCombo", "SelectedIndex", "0")

        ; Init 阶段的批量更新尚未提交，Query 取不到刚设置的下拉值，直接按 Data 判断
        this.ui.Update("HudPosRow", "Visibility", this.Data.OutputType == "悬浮显示" ? "Visible" : "Collapsed")
    }

    ToggleFunc(state) {
        if (state)
            Hotkey("!l", XamlWin.BindCurrent(this, "TriggerMacro"), "On")
        else
            try Hotkey("!l", "Off")
    }

    OnRefreshVarType(state := "", ctrl := "", event := "") {
        ui := this.ui
        if (!IsObject(ui))
            return
        values := ui.Query("VarTypeCombo", "VariCombo")
        if (this.ui != ui || values.Count != 2)
            return
        IsResVar := values["VarTypeCombo"] == GetLang("变量")
        DLArr := IsResVar ? GetGuiVarReferences("all") : GetArrayVariableNames()
        selected := VariableSelectionName(values["VariCombo"])
        this._SetDDL("VariCombo", DLArr, IsResVar && selected != "" ? "{" selected "}" : selected)
    }

    OnChangeOutputType(state := "", ctrl := "", event := "") {
        ui := this.ui
        if (!IsObject(ui))
            return
        ; 仅悬浮显示需要选位置，其它输出类型无此配置
        isHud := GetConfigKey(ui.Query("OutputTypeCombo"), OutputGui.OutputKeys) == "悬浮显示"
        if (this.ui == ui)
            ui.Update("HudPosRow", "Visibility", isHud ? "Visible" : "Collapsed")
    }

    OnClickAddVarNameBtn(state, ctrl, event) {
        ui := this.ui
        values := ui.Query("TextCon", "VariCombo")
        if (this.ui == ui && values.Count == 2)
            ui.Update("TextCon", "Text", values["TextCon"] . VariableSelectionName(values["VariCombo"]))
    }

    OnClickAddVarValueBtn(state, ctrl, event) {
        ui := this.ui
        values := ui.Query("TextCon", "VarTypeCombo", "VariCombo")
        if (this.ui == ui && values.Count == 3) {
            ArraySymbol := values["VarTypeCombo"] == GetLang("变量") ? "" : "ε"
            ui.Update("TextCon", "Text", values["TextCon"] . "{" ArraySymbol VariableSelectionName(values["VariCombo"]) "}")
        }
    }

    OnClickSureBtn(state, ctrl, event) {
        ui := this.ui
        if (!this.Hwnd())
            return
        action := this.SureBtnAction
        CommandStr := this.SaveOutputData()
        if (CommandStr == "" || this.ui != ui)
            return
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        ui := this.ui
        if (!this.Hwnd())
            return
        CommandStr := this.SaveOutputData()
        if (CommandStr != "" && this.ui == ui)
            RunEditorMacroPreview(CommandStr)
    }

    GetCommandStr(remark, commitRemark := false) {
        return FormatCommandAutoRemark(this.Data, remark, this._autoRemark, GenerateCommandAutoRemark, commitRemark)
    }

    SaveOutputData() {
        ui := this.ui
        if (!IsObject(ui))
            return ""
        hwnd := ui.wpfHwnd
        values := ui.Query("TextCon", "OutputTypeCombo", "VariableNameCombo", "HudPosCombo", "RemarkCon")
        if (this.ui != ui || ui.wpfHwnd != hwnd || values.Count != 5)
            return ""
        this.Data.Text := GetLangStr(values["TextCon"], 2)
        this.Data.OutputType := GetConfigKey(values["OutputTypeCombo"], OutputGui.OutputKeys)
        this.Data.VariableName := GetVarName(values["VariableNameCombo"])
        this.Data.HudPos := values["HudPosCombo"]
        CommandStr := this.GetCommandStr(values["RemarkCon"], true)
        SaveMacroCMDData(this.Data)
        ; 配置已变更，需通知 Worker 丢弃缓存的 Data，否则它仍按旧的 OutputType 执行
        ; （例如改为「悬浮显示」后，Worker 仍走「发送内容」分支，不会发出 HO）
        try {
            if (IsSet(MyWorkPool) && IsObject(MyWorkPool))
                MyWorkPool.BroadcastConfigRefresh()
        } catch as e {
            try RMTLogDiag("输出", "保存输出数据后广播失败: " e.Message)
        }
        return CommandStr
    }
}
