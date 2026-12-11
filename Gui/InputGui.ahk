#Requires AutoHotkey v2.0

; =====================================================================
; 输入编辑器 —— XAML 迁移版（独立实现）
; 类型：弹窗 / 状态 / 选择 / 选择文件 / 选择目录 / 多选（旧 继续 / 继续&取消 仍可打开已存指令）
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
        CmdEditorForm.Open(this.ui, XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else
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
        ; 选项/默认值行：Grid 行 Auto（Collapsed 收成 0），行内 Height=36 与上下固定行同间隔。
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

        optRow := body.Add("Grid").Grid_Row(3).Grid_ColumnSpan(2).Name("OptionsRow").Height(36).MinHeight(36)
        optRow.Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(optRow, "选项").Grid_Column(0).ToolTip(GetLang("逗号分隔选项")).VerticalAlignment("Center")
        CmdEditorForm.TextBox(optRow, "OptionsCon", 26).Grid_Column(1).VerticalAlignment("Center")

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
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/输入", ObjBindMethod(this, "TriggerMacro"))
        this.ui.OnEvent("TypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefreshType"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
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
        if (prompt == "")
            prompt := InputDefaultPrompt()
        opts := this.Data.Options
        if (opts == "")
            opts := InputDefaultOptions()
        this._ComboPush("PromptCon", "Text", prompt)
        this._ComboPush("OptionsCon", "Text", opts)
        this._ComboPush("DefaultCon", "Text", this.Data.DefaultValue)
    }

    OnRefreshType(state := "", ctrl := "", event := "") {
        this.RefreshConVisable()
    }

    RefreshConVisable() {
        if (!IsObject(this.ui))
            return
        typeText := this.ui.Query("TypeCombo")
        IsState := typeText == GetLang("状态")
        IsChoice := typeText == GetLang("选择")
        IsMulti := typeText == GetLang("多选")
        IsGoOnAndCancel := typeText == GetLang("继续&取消")

        HasOptions := IsChoice || IsMulti
        HasRes := InputHasResult(GetLangKey(typeText))
        HasDefault := IsChoice || IsMulti || typeText == GetLang("弹窗")
        if (this.ui.Query("PromptCon") == "")
            this.ui.Update("PromptCon", "Text", InputDefaultPrompt())
        if (HasOptions && this.ui.Query("OptionsCon") == "")
            this.ui.Update("OptionsCon", "Text", InputDefaultOptions())
        if (IsState && this.ui.Query("DefaultCon") == "")
            this.ui.Update("DefaultCon", "Text", "1")

        this.ui.Update("OptionsRow", "Visibility", HasOptions ? "Visible" : "Collapsed")
        this.ui.Update("DefaultRow", "Visibility", (HasDefault || HasRes) ? "Visible" : "Collapsed")
        this.ui.Update("DefaultLabel", "Visibility", HasDefault ? "Visible" : "Collapsed")
        this.ui.Update("DefaultCon", "Visibility", HasDefault ? "Visible" : "Collapsed")
        this.ui.Update("ResultRow", "Visibility", HasRes ? "Visible" : "Collapsed")
        this.ui.Update("CancelRow", "Visibility", IsGoOnAndCancel ? "Visible" : "Collapsed")
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveData(true)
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
        RunEditorMacroPreview(CommandStr)

        typeText := this.ui.Query("TypeCombo")
        HasRes := InputHasResult(GetLangKey(typeText))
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
        this.Data.Type := GetLangKey(this.ui.Query("TypeCombo"))
        this.Data.PauseType := GetLangKey(this.ui.Query("PauseTypeCombo"))
        this.Data.CancelType := GetLangKey(this.ui.Query("CancelTypeCombo"))
        this.Data.SaveName := GetVarName(this.ui.Query("SaveNameCombo"))
        this.Data.Prompt := this.ui.Query("PromptCon")
        if (this.Data.Prompt == "")
            this.Data.Prompt := "提示文本"
        this.Data.Options := this.ui.Query("OptionsCon")
        if (this.Data.Options == "")
            this.Data.Options := "选项一，选项二，选项三"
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
