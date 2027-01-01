#Requires AutoHotkey v2.0
#Include MacroEditGui.ahk

; =====================================================================
; 循环编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile / Hwnd()
; 内部 new MacroEditGui() 编辑循环体（引用保持）
; =====================================================================

class LoopGui {
    __new() {
        this.WindowBindingContext := ""
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this.RemarkCon := ""
        this.MacroGui := ""
        ; 原生 FocusCon 是「确定」按钮控件，供嵌套 MacroEditGui.SureFocusCon 关窗后 Focus；
        ; XAML 版无法持有原生控件，改用带 Focus() 的轻量 facade（聚焦 XAML 的 BtnSure）
        ; ⚠️ 闭包必须写成 (*) 变参：调用方是 facade.Focus() 方法式调用，AHK v2 会把 facade
        ;    自身作为首参传进来；ObjBindMethod 已绑定 this、不再吃参数
        ;    → 会报 "Too many parameters passed to function"（2026-09-10 实测修复）
        this.FocusCon := { Focus: (*) => this._FocusSureBtn() }
        this._closed := true
        this._title := ""

        this.Data := ""
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)   ; XAML 窗口不支持隐藏复用：关旧重建
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)
        this.OnRefresh()
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("循环编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Name("CmdRoot").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*", "48")

        ; === 标题栏（BodyScroll 承接拉矮后的裁切；底部确定钮固定在主布局）===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)
        shell := chrome.Body.Add("Grid")
        shell.Rows("Auto", "Auto", "Auto")

        ; === 循环次数 / 条件类型 左对齐；备注 / 逻辑关系 右列对齐 ===
        head := shell.Add("Grid").Grid_Row(0).Margin("16,8,16,6").ClipToBounds("False")
        head.Cols(CmdEditorForm.LabelWidth(), 0, CmdEditorForm.FieldWidth, CmdEditorForm.ColumnGap, CmdEditorForm.LabelWidth(), 0, CmdEditorForm.FieldWidth)
        head.Rows("36", "36")

        CmdEditorForm.Label(head, "循环次数").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        head.Add("ComboBox").Grid_Row(0).Grid_Column(2).Name("CountCon").Height(28).MinHeight(28).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SnapsToDevicePixels("True").ClipToBounds("False")
        CmdEditorForm.Label(head, "备注").Grid_Row(0).Grid_Column(4).VerticalAlignment("Center").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        head.Add("TextBox").Grid_Row(0).Grid_Column(6).Name("RemarkCon").Height(28).MinHeight(28).VerticalAlignment("Center")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").VerticalContentAlignment("Center").Padding("6,0")
            .SnapsToDevicePixels("True").ClipToBounds("False")
            .Style("{StaticResource RmtSingleLineTextBox}")

        CmdEditorForm.Label(head, "条件类型").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        condiCon := head.Add("ComboBox").Grid_Row(1).Grid_Column(2).Name("CondiCon").Height(28).MinHeight(28).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SnapsToDevicePixels("True").ClipToBounds("False")
        for t in GetLangArr(["无", "继续条件", "退出条件"])
            condiCon.Add("ComboBoxItem").Content(t)
        CmdEditorForm.Label(head, "逻辑关系").Grid_Row(1).Grid_Column(4).ToolTip(GetLang("选择全部条件成立，或任一条件成立。")).VerticalAlignment("Center").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        logicCon := head.Add("ComboBox").Grid_Row(1).Grid_Column(6).Name("LogicCon").Width(CmdEditorForm.FieldWidth).Height(28).MinHeight(28)
            .HorizontalAlignment("Left").VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SnapsToDevicePixels("True").ClipToBounds("False")
        for t in GetLangArr(["且", "或"])
            logicCon.Add("ComboBoxItem").Content(t)

        ; 四行条件和添加按钮均可见，更多条件只在框内滚动。
        scale := XAMLHost.GetUiScale()
        panel := CmdEditorForm.ConditionPanel(shell, "CondiBox", "CondiScroll", "CondiRowsPanel", "BtnAddCondi")
        panel.Grid_Row(1).Visibility("Visible").Margin("16,2,16,4").Padding("0,4")
        panel.Find("CondiScroll").Height(4 * (Ceil(28 * scale) + 4) + Ceil(26 * scale) + 4)

        ; === 循环体 ===
        body := shell.Add("StackPanel").Grid_Row(2).Orientation("Vertical").Margin("16,4,16,0")
        lbRow := body.Add("StackPanel").Orientation("Horizontal")
        CmdEditorForm.Label(lbRow, "循环体").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.IconButton(lbRow, "BtnEditMacro", 0xE70F, "编辑").Margin("10,0,0,0")
        body.Add("TextBox").Name("LoopBodyCon").Height(80).Margin("0,4,0,0").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("4,2").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Style("{StaticResource RmtMultiLineTextBox}")

        ; === 底部按钮（固定在主布局，不随 BodyScroll 滚动）===
        btnRow := main.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnSure")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', "")

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10022, "#指令手册/循环", (*) => this.TriggerMacro())
        this.ui.OnEvent("BtnEditMacro", "Click", ObjBindMethod(this, "OnEditMacroBtnClick"))
        this.ui.OnEvent("BtnSure", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("CondiCon", "SelectionChanged", ObjBindMethod(this, "OnRefresh"))
        this.ui.OnEvent("BtnAddCondi", "Click", ObjBindMethod(this, "OnAddCondi"))
    }

    _EnsureCondiDataLen() {
        if (!IsObject(this.Data))
            this.Data := LoopData()
        if (this.Data.ToggleArr.Length == 0) {
            defaults := LoopData()
            for field in ["ToggleArr", "NameArr", "CompareTypeArr", "VariableArr"]
                this.Data.%field% := defaults.%field%
        }
        n := this.Data.ToggleArr.Length
        while (this.Data.NameArr.Length < n)
            this.Data.NameArr.Push("{Value" (this.Data.NameArr.Length + 1) "}")
        while (this.Data.CompareTypeArr.Length < n)
            this.Data.CompareTypeArr.Push("大于")
        while (this.Data.VariableArr.Length < n)
            this.Data.VariableArr.Push("{Target" (this.Data.VariableArr.Length + 1) "}")
        while (this.Data.NameArr.Length > n)
            this.Data.NameArr.RemoveAt(this.Data.NameArr.Length)
        while (this.Data.CompareTypeArr.Length > n)
            this.Data.CompareTypeArr.RemoveAt(this.Data.CompareTypeArr.Length)
        while (this.Data.VariableArr.Length > n)
            this.Data.VariableArr.RemoveAt(this.Data.VariableArr.Length)
    }

    _CondiRowXml(i) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        cmpItems := ""
        for t in GetCompareTypeLangArr()
            cmpItems .= CmdEditorForm.ComboItemXml(t)
        tip := this._EscapeXml(GetLang("删除"))
        return '<Grid ' ns ' Margin="0,2">'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="*"/><ColumnDefinition Width="8"/>'
            . '<ColumnDefinition Width="110"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/><ColumnDefinition Width="28"/>'
            . '</Grid.ColumnDefinitions>'
            . '<ComboBox Grid.Column="0" Name="NameCon_' i '" Height="28" MinHeight="28" IsEditable="True" VerticalContentAlignment="Center" SnapsToDevicePixels="True"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<ComboBox Grid.Column="2" Name="CompareTypeCon_' i '" Height="28" MinHeight="28" VerticalContentAlignment="Center" SnapsToDevicePixels="True"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">' cmpItems '</ComboBox>'
            . '<ComboBox Grid.Column="4" Name="VariableCon_' i '" Height="28" MinHeight="28" IsEditable="True" VerticalContentAlignment="Center" SnapsToDevicePixels="True"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<Button Grid.Column="5" Name="DelCondi_' i '" Width="24" Height="24" MinHeight="24" Padding="0" Cursor="Hand" FocusVisualStyle="{DynamicResource GlobalFocusVisual}" IsHitTestVisible="True"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Content="&#xE74D;" ToolTip="' tip '"'
            . ' Foreground="{DynamicResource ErrorColor}" Background="{DynamicResource ControlBg}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Grid>'
    }

    _Bind(name, evt, cb) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(evt))
            this.ui.events[name][evt] := []
        this.ui.OnEvent(name, evt, cb)
        try this.ui.BindEventBatched(name, evt)
    }

    _BindRowEvents() {
        for i in this._activeRows {
            this._Bind("CompareTypeCon_" i, "SelectionChanged", this._OnCompareTypeChange.Bind(this, i))
            this._Bind("DelCondi_" i, "Click", ObjBindMethod(this, "OnDelCondi", i))
        }
    }

    _BatchSetCombo(batch, comboName, items, text) {
        text := GetVariableComboText(items, text)
        batch.Push({ControlName: comboName, PropertyName: "ClearItems", Value: ""})
        for it in items {
            if (it == "")
                continue
            batch.Push(CmdEditorForm.ComboItemUpdate(comboName, it))
        }
        batch.Push({ControlName: comboName, PropertyName: "Text", Value: text})
    }

    _RebuildRows() {
        if (!IsObject(this.ui))
            return
        this._EnsureCondiDataLen()
        batch := []
        batch.Push({ControlName: "CondiRowsPanel", PropertyName: "ClearItems", Value: ""})
        ; 旧宏可能含停用行。保留原数组下标和内容，只编辑启用行。
        this._activeRows := []
        for i, enabled in this.Data.ToggleArr {
            if (!enabled)
                continue
            this._activeRows.Push(i)
            batch.Push({ControlName: "CondiRowsPanel", PropertyName: "AddXamlItem", Value: this._CondiRowXml(i)})
        }
        this.ui.BatchUpdate(batch)
        this._BindRowEvents()
        this._FillRows()
    }

    _FillRows() {
        if (!IsObject(this.ui))
            return
        batch := []
        for i in this._activeRows {
            ct := this.Data.CompareTypeArr[i]
            items := GetCompareGuiVarArr(ct)
            this._BatchSetCombo(batch, "NameCon_" i, items, TranslateBuiltinVarReferences(this.Data.NameArr[i], true))
            batch.Push({ControlName: "CompareTypeCon_" i, PropertyName: "SelectedIndex", Value: String(CompareTypeToComboIndex(ct))})
            this._BatchSetCombo(batch, "VariableCon_" i, items, TranslateBuiltinVarReferences(this.Data.VariableArr[i], true))
            onlyOne := this._activeRows.Length <= 1
            batch.Push({ControlName: "DelCondi_" i, PropertyName: "IsEnabled", Value: onlyOne ? "False" : "True"})
        }
        this.ui.BatchUpdate(batch)
    }

    OnAddCondi(*) {
        if (!IsObject(this.ui))
            return
        this._ReadLoopData()
        n := this.Data.ToggleArr.Length + 1
        this.Data.ToggleArr.Push(1)
        this.Data.NameArr.Push("{Value" n "}")
        this.Data.CompareTypeArr.Push("大于")
        this.Data.VariableArr.Push("{Target" n "}")
        this._RebuildRows()
        try this.ui.Update("CondiScroll", "ScrollToEnd", "")
        this.OnRefresh()
    }

    OnDelCondi(n, *) {
        if (!IsObject(this.ui))
            return
        if (this._activeRows.Length <= 1) {
            RmtDialog.Info(GetLang("至少保留一个条件"), , "Owner" this.Hwnd())
            return
        }
        this._ReadLoopData()
        this.Data.ToggleArr.RemoveAt(n)
        this.Data.NameArr.RemoveAt(n)
        this.Data.CompareTypeArr.RemoveAt(n)
        this.Data.VariableArr.RemoveAt(n)
        this._RebuildRows()
        this.OnRefresh()
    }

    ; ---------------- 数据读写辅助 ----------------

    _SetCombo(comboName, items, text) {
        ui := this.ui
        if (!IsObject(ui))
            return
        text := GetVariableComboText(items, text)
        updates := [{ControlName: comboName, PropertyName: "ClearItems", Value: ""}]
        for it in items {
            if (it != "")
                updates.Push(CmdEditorForm.ComboItemUpdate(comboName, it))
        }
        updates.Push({ControlName: comboName, PropertyName: "Text", Value: text})
        if (this.ui == ui)
            ui.BatchUpdate(updates)
    }

    ; Query 在窗口未加载（wpfHwnd 为 0）时返回空串（§4.2）：一律 IsNumber 保护再算术
    _CondiIndex() {
        v := IsObject(this.ui) ? this.ui.Query("CondiCon>SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0)
            return 0
        return Integer(v)
    }

    _LogicIndex() {
        v := IsObject(this.ui) ? this.ui.Query("LogicCon>SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0)
            return 0
        return Integer(v)
    }

    _CompareIndex(idx) {
        v := IsObject(this.ui) ? this.ui.Query("CompareTypeCon_" idx ">SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0)
            return 0
        return Integer(v)
    }

    ; ---------------- 数据 ----------------

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("循环")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        ; 增删条件仅修改编辑副本，取消时不影响已缓存的指令。
        this.Data := GetMacroCMDData(this.SerialStr).Clone()
        for field in ["ToggleArr", "NameArr", "CompareTypeArr", "VariableArr"]
            this.Data.%field% := this.Data.%field%.Clone()

        CountVariableArr := VariableInputItems("count")
        CountVariableArr.InsertAt(CountVariableArr.Length - GetBuiltinVarNames("count").Length + 1, GetLang("无限"))
        this._SetCombo("CountCon", CountVariableArr, this.Data.LoopCount == -1 ? GetLang("无限") : GetLang(this.Data.LoopCount))

        ; 原生 DropDownList.Value 为 1-based，XAML SelectedIndex 为 0-based
        this.ui.Update("CondiCon", "SelectedIndex", String(CmdEnumIndex(this.Data.CondiType, CmdEnumCondiNames())))
        this.ui.Update("LogicCon", "SelectedIndex", String(CmdEnumIndex(this.Data.LogicType, CmdEnumLogicNames())))
        this.ui.Update("LoopBodyCon", "Text", GetLangMacro(this.Data.LoopBody, 1))
        this._RebuildRows()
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

    _OnCompareTypeChange(i, *) {
        ui := this.ui
        if (!IsObject(ui))
            return
        ; 只刷新变动行，避免初始化每个下拉框都重新查询全部条件。
        key := "CompareTypeCon_" i ">SelectedIndex"
        values := ui.Query(key, "NameCon_" i, "VariableCon_" i)
        if (this.ui != ui || !values.Has(key))
            return
        index := values[key]
        ct := ComboIndexToCompareType(IsNumber(index) && index >= 0 ? Integer(index) : 0)
        items := GetCompareGuiVarArr(ct)
        for name in ["NameCon_" i, "VariableCon_" i] {
            if (!values.Has(name) || this.ui != ui)
                return
            this._SetCombo(name, items, values[name])
        }
        existsTest := IsCompareExistVar(ct)
        ui.Update("VariableCon_" i, "Visibility", existsTest ? "Collapsed" : "Visible")
    }

    OnRefresh(*) {
        ui := this.ui
        if (!IsObject(ui))
            return
        keys := []
        rows := this._activeRows.Clone()
        for i in rows
            keys.Push("CompareTypeCon_" i ">SelectedIndex")
        if (!keys.Length)
            return
        try values := ui.Query(keys*)
        catch as err {
            if (this.ui != ui || ui._closeRequested)
                return
            throw
        }
        if (this.ui != ui || ui._closeRequested)
            return
        updates := []
        for row, key in keys {
            i := rows[row]
            v := keys.Length == 1 ? values : values.Get(key, "")
            existsTest := IsCompareExistVar(ComboIndexToCompareType(IsNumber(v) && v >= 0 ? Integer(v) : 0))
            updates.Push({ControlName: "VariableCon_" i, PropertyName: "Visibility", Value: existsTest ? "Collapsed" : "Visible"})
        }
        ui.BatchUpdate(updates)
    }

    OnEditMacroBtnClick(*) {
        if (this.MacroGui == "") {
            this.MacroGui := MacroEditGui()
            this.MacroGui.SureFocusCon := this.FocusCon

            ParentTile := StrReplace(this._title, GetLang("编辑器"), "")
            this.MacroGui.ParentTile := ParentTile "-"
        }

        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            this.MacroGui.OwnerHwnd := this.Hwnd()
        }
        else {
            this.MacroGui.OwnerHwnd := ""
        }

        SureAction(command) {
            command := GetLangMacro(command, 1)
            this.ui.Update("LoopBodyCon", "Text", command)
        }

        this.MacroGui.SureBtnAction := SureAction
        this.MacroGui.ShowGui(this.ui.Query("LoopBodyCon"), false, this.WindowBindingContext)
    }

    OnClickSureBtn(state, ctrl, event) {
        valid := this.CheckIfValid()
        if (!valid)
            return
        this.SaveLoopData()
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        action(CommandStr)
        this.OnGuiClose()
    }

    OnGuiClose() {
        this._CloseWindow()
    }

    CheckIfValid() {
        return true
    }

    TriggerMacro(*) {
        this.SaveLoopData()
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        CommandStr := CorrectRemark(CommandStr, this.ui.Query("RemarkCon"))
        return CommandStr
    }

    SaveLoopData() {
        this._ReadLoopData()
        SaveMacroCMDData(this.Data)
    }

    _ReadLoopData() {
        this.Data.LoopCount := this.ui.Query("CountCon") == GetLang("无限") ? -1 : VariableInputText(this.ui.Query("CountCon"))
        this.Data.CondiType := CmdEnumFromIndex(this._CondiIndex(), CmdEnumCondiNames())
        this.Data.LogicType := CmdEnumFromIndex(this._LogicIndex(), CmdEnumLogicNames())
        this.Data.LoopBody := GetLangMacro(this.ui.Query("LoopBodyCon"), 2)
        for i in this._activeRows {
            this.Data.NameArr[i] := TranslateBuiltinVarReferences(this.ui.Query("NameCon_" i))
            this.Data.CompareTypeArr[i] := ComboIndexToCompareType(this._CompareIndex(i))
            this.Data.VariableArr[i] := TranslateBuiltinVarReferences(this.ui.Query("VariableCon_" i))
        }
    }

    ; ---------------- 生命周期 ----------------

    _FocusSureBtn() {
        if (IsObject(this.ui))
            try this.ui.Update("BtnSure", "Focus", "True")
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
        this._Bind("BtnAddCondi", "Click", ObjBindMethod(this, "OnAddCondi"))
        this._BindRowEvents()
        this.OnRefresh()
    }

    OnWindowClosing(state, ctrl, event) {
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
}
