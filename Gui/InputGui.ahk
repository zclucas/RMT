#Requires AutoHotkey v2.0

; =====================================================================
; 输入编辑器 —— XAML 迁移版（独立实现）
; 类型：弹窗 / 状态 / 单选 / 多选 / 选择文件 / 选择目录（旧 继续 / 继续&取消 仍可打开已存指令）
; =====================================================================

class InputGui {
    _playHotkeys := []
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
        this.RefreshConVisable()
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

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
        title := this.ParentTile GetLang("输入编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        body := chrome.Body.Add("Grid").Margin("16,10,16,12")
        ; 选项区按行编辑；切换为其他类型时整行折叠。
        body.Rows("36", "36", "36", "Auto", "Auto", "56")
        body.Cols(CmdEditorForm.PairColumns()*)

        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center")
        CmdEditorForm.TextBox(body, "RemarkCon", 26).Grid_Row(0).Grid_Column(1).VerticalAlignment("Center")
        cancelRow := body.Add("Grid").Grid_Row(0).Grid_Column(3).Grid_ColumnSpan(2).Name("CancelRow").Visibility("Collapsed")
        cancelRow.Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(cancelRow, "取消时").Grid_Column(0).VerticalAlignment("Center")
        ct := cancelRow.Add("ComboBox").Grid_Column(1).Name("CancelTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in GetLangArr(["终止当前宏", "终止所有宏"])
            ct.Add("ComboBoxItem").Content(t)

        CmdEditorForm.Label(body, "输入类型").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center")
        tc := body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("TypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in GetLangArr(InputTypeKeys())
            tc.Add("ComboBoxItem").Content(t)
        CmdEditorForm.Label(body, "交互时").Grid_Row(1).Grid_Column(3).VerticalAlignment("Center")
        pt := body.Add("ComboBox").Grid_Row(1).Grid_Column(4).Name("PauseTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in GetLangArr(["暂停当前宏", "暂停所有宏"])
            pt.Add("ComboBoxItem").Content(t)

        CmdEditorForm.Label(body, "提示").Grid_Row(2).Grid_Column(0).VerticalAlignment("Center")
        CmdEditorForm.TextBox(body, "PromptCon", 26).Grid_Row(2).Grid_Column(1).VerticalAlignment("Center")

        optRow := body.Add("Grid").Grid_Row(3).Grid_ColumnSpan(5).Name("OptionsRow").Margin("0,4")
        optRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(optRow, "选项").Grid_Column(0).VerticalAlignment("Top").Margin("0,5,0,0")
        border := optRow.Add("Border").Grid_Column(1).BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1).CornerRadius(4)
        scroll := border.Add("ScrollViewer").Name("ChoicesScroll").Height(120)
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        list := scroll.Add("StackPanel").Margin("6,0")
        list.Add("StackPanel").Name("ChoiceRows")
        add := list.Add("Button").Name("AddChoice").ToolTip(GetLang("添加选项"))
            .Width(28).Height(26).MinHeight(26).Padding("0").Cursor("Hand")
            .HorizontalAlignment("Center").Margin("0,2")
        add.InjectResources(XamlFluentButtonStyle())
        add.Add("Path").Data("M 0,5 H 10 M 5,0 V 10").Width(12).Height(12).Stretch("Uniform")
            .Stroke("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}").StrokeThickness(1.2)

        defRow := body.Add("Grid").Grid_Row(4).Grid_ColumnSpan(5).Name("DefaultRow").Height(36).MinHeight(36)
        defRow.Cols(CmdEditorForm.PairColumns()*)
        resultRow := defRow.Add("Grid").Grid_Column(0).Grid_ColumnSpan(2).Name("ResultRow")
        resultRow.Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(resultRow, "结果变量").Grid_Column(0).VerticalAlignment("Center")
        resultRow.Add("ComboBox").Grid_Column(1).Name("SaveNameCombo").Width(CmdEditorForm.FieldWidth).HorizontalAlignment("Left").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        CmdEditorForm.Label(defRow, "默认值").Grid_Column(3).Name("DefaultLabel").VerticalAlignment("Center")
        CmdEditorForm.TextBox(defRow, "DefaultCon", 26).Width(CmdEditorForm.FieldWidth).HorizontalAlignment("Left").Grid_Column(4).VerticalAlignment("Center")

        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(5).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10017, "#指令手册/输入", ObjBindMethod(this, "TriggerMacro"))
        this.ui.OnEvent("TypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefreshType"))
        this.ui.OnEvent("AddChoice", "Click", XamlWin.BindCurrent(this, "OnAddChoice"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        if (this.ui != ui)
            return
        ; 首次建窗时选项行在事件表下发后才插入，需补绑删除按钮。
        loop this._options.Length
            ui.BindEventBatched("DeleteChoice_" A_Index, "Click")
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
    }

    OnWindowClosing(state, ctrl, event) {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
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
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    _SetDDL(comboName, items, text) {
        if (!IsObject(this.ui))
            return
        this._ComboPush(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this._ComboPush(comboName, "AddItem", it)
        }
        for i, it in items {
            if (it == text) {
                this._ComboPush(comboName, "SelectedIndex", String(i - 1))
                return
            }
        }
        this._ComboPush(comboName, "SelectedIndex", "0")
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

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("输入")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        EnsureInputData(this.Data)
        this.DLArrayArr := GetArrayVariableNames()

        this._SetDDL("TypeCombo", GetLangArr(InputTypeKeys(this.Data.Type)), GetLang(this.Data.Type))
        this._SetDDL("PauseTypeCombo", GetLangArr(["暂停当前宏", "暂停所有宏"]), GetLang(this.Data.PauseType))
        this._SetDDL("CancelTypeCombo", GetLangArr(["终止当前宏", "终止所有宏"]), GetLang(this.Data.CancelType))
        this._SetCombo("SaveNameCombo", GetGuiVarArr(), this.Data.SaveName)
        prompt := this.Data.Prompt
        if (prompt == "" || prompt == "提示文本" || prompt == InputDefaultPrompt())
            prompt := InputDefaultPrompt(this.Data.Type)
        this._promptType := this.Data.Type
        opts := this.Data.Options
        if (opts == "")
            opts := InputDefaultOptions()
        this._ComboPush("PromptCon", "Text", prompt)
        this._RenderOptions(InputOptionArr(opts))
        this._ComboPush("DefaultCon", "Text", this.Data.DefaultValue)
    }

    OnRefreshType(state := "", ctrl := "", event := "") {
        if (this._batching)
            return
        this.RefreshConVisable()
    }

    ; 译文可能与其他控件重名，按当前下拉框可选项回读。
    _TypeKey(text) => GetConfigKey(text, InputTypeKeys(this.Data.Type))

    RefreshConVisable() {
        if (!IsObject(this.ui))
            return
        typeText := this.ui.Query("TypeCombo")
        IsState := typeText == GetLang("状态")
        IsChoice := typeText == GetLang("单选")
        IsMulti := typeText == GetLang("多选")
        IsGoOnAndCancel := typeText == GetLang("继续&取消")

        HasOptions := IsChoice || IsMulti
        type := this._TypeKey(typeText)
        HasRes := InputHasResult(type)
        HasDefault := IsChoice || IsMulti || typeText == GetLang("弹窗")
        prompt := this.ui.Query("PromptCon")
        if (prompt == "" || prompt == InputDefaultPrompt(this._promptType))
            this.ui.Update("PromptCon", "Text", InputDefaultPrompt(type))
        this._promptType := type
        if (IsState && this.ui.Query("DefaultCon") == "")
            this.ui.Update("DefaultCon", "Text", "1")

        this.ui.Update("OptionsRow", "Visibility", HasOptions ? "Visible" : "Collapsed")
        this.ui.Update("DefaultRow", "Visibility", (HasDefault || HasRes) ? "Visible" : "Collapsed")
        this.ui.Update("DefaultLabel", "Visibility", HasDefault ? "Visible" : "Collapsed")
        this.ui.Update("DefaultCon", "Visibility", HasDefault ? "Visible" : "Collapsed")
        this.ui.Update("ResultRow", "Visibility", HasRes ? "Visible" : "Collapsed")
        this.ui.Update("CancelRow", "Visibility", IsGoOnAndCancel ? "Visible" : "Collapsed")
    }

    _ReadOptions(expectedType := "") {
        ui := this.ui, rows := this._options
        ; 同时查询类型，单行时也返回 Map，区分空选项与缺失控件。
        fields := ["TypeCombo"]
        loop rows.Length
            fields.Push("OptionLabel_" A_Index)
        state := ui.Query(fields*)
        if (this.ui != ui || this._options != rows)
            return false
        type := this._TypeKey(state.Get("TypeCombo", ""))
        if ((type != "单选" && type != "多选") || (expectedType != "" && type != expectedType))
            return false
        options := []
        loop rows.Length {
            name := "OptionLabel_" A_Index
            if (!state.Has(name)) {
                RmtDialog.Info(GetLang("配置尚未保存，请稍后重试。"), "", this.Hwnd())
                return false
            }
            options.Push(state[name])
        }
        return options
    }

    _RenderOptions(options) {
        this._options := options
        this._ComboPush("ChoiceRows", "ClearItems", "")
        for i, option in options {
            name := "DeleteChoice_" i
            row := XAML_Generator("Grid").Margin("0,2")
            row.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            row.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
            row.Cols("*", 8, 28)
            CmdEditorForm.TextBox(row, "OptionLabel_" i, 26).VerticalAlignment("Center")
            CmdEditorForm.DangerIconButton(row, name, 0xE74D, "删除").Grid_Column(2)
                .IsEnabled(options.Length > 1 ? "True" : "False")
            this._ComboPush("ChoiceRows", "AddXamlItem", row.ToStringAndRelease())
            this._ComboPush("OptionLabel_" i, "Text", option)
            if (this.ui.events.Has(name) && this.ui.events[name].Has("Click"))
                this.ui.events[name]["Click"] := []
            this.ui.OnEvent(name, "Click", this.OnDeleteChoice.Bind(this, i))
        }
    }

    OnAddChoice(*) {
        options := this._ReadOptions()
        if (!IsObject(options))
            return
        options.Push("")
        this._RenderOptions(options)
        this.ui.Update("ChoicesScroll", "ScrollToEnd", "")
        this.ui.Update("OptionLabel_" options.Length, "Focus", "")
    }

    OnDeleteChoice(index, *) {
        options := this._ReadOptions()
        if (!IsObject(options) || options.Length <= 1 || !options.Has(index))
            return
        options.RemoveAt(index)
        this._RenderOptions(options)
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveData(true)
        if (CommandStr == "")
            return
        action := this.SureBtnAction
        action(CommandStr)
        this._CloseWindow()
    }

    CheckIfValid() {
        if (this.ui.Query("ResultRow>Visibility") != "Collapsed") {
            if (!CheckVarNameIfValid(this.ui.Query("SaveNameCombo")))
                return false
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        CommandStr := this.SaveData()
        if (CommandStr == "")
            return
        RunEditorMacroPreview(CommandStr)

        typeText := this.ui.Query("TypeCombo")
        HasRes := InputHasResult(this._TypeKey(typeText))
        if (HasRes) {
            Res := ""
            if (MySoftData.VariableMap.Has(this.Data.SaveName))
                Res := MySoftData.VariableMap[this.Data.SaveName]

            if (Res != "") {
                tip1 := Format(GetLang("变量：{}"), this.Data.SaveName)
                tip2 := Format(GetLang("值：{}"), Res)
                RmtDialog.Info(tip1 "`n" tip2)
            }
        }
    }

    _GenerateRemark(data) {
        return GetLang(data.Type)
    }

    SaveData(commitRemark := false) {
        type := this._TypeKey(this.ui.Query("TypeCombo"))
        if (type == "")
            return ""
        if (type == "单选" || type == "多选") {
            options := this._ReadOptions(type)
            if (!IsObject(options))
                return ""
            text := ""
            for option in options {
                option := Trim(option)
                if (option != "")
                    text .= (text == "" ? "" : "`n") option
            }
            this.Data.Options := text == "" ? InputDefaultOptions() : text
        }
        this.Data.Type := type
        this.Data.PauseType := GetConfigKey(this.ui.Query("PauseTypeCombo"), ["暂停当前宏", "暂停所有宏"])
        this.Data.CancelType := GetConfigKey(this.ui.Query("CancelTypeCombo"), ["终止当前宏", "终止所有宏"])
        this.Data.SaveName := GetVarName(this.ui.Query("SaveNameCombo"))
        this.Data.Prompt := this.ui.Query("PromptCon")
        if (this.Data.Prompt == "")
            this.Data.Prompt := InputDefaultPrompt(this.Data.Type)
        this.Data.DefaultValue := this.ui.Query("DefaultCon")
        if (this.Data.Type == "状态" && this.Data.DefaultValue == "")
            this.Data.DefaultValue := "1"

        if (this.ui.Query("ResultRow>Visibility") != "Collapsed") {
            MySoftData.GlobalVariMap[this.Data.SaveName] := true
        }
        CommandStr := FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark
            , this._GenerateRemark.Bind(this), commitRemark)
        SaveMacroCMDData(this.Data)
        return CommandStr
    }
}
