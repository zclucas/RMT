#Requires AutoHotkey v2.0
#Include MacroEditGui.ahk

; =====================================================================
; 如果编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile / Hwnd()
; 内部 new MacroEditGui() 编辑真/假分支指令（引用保持）
; =====================================================================

class CompareGui {
    __new() {
        this.WindowBindingContext := ""
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this.RemarkCon := ""
        this.MacroGui := ""
        ; 原生 FocusCon 是「备注」标签控件，供嵌套 MacroEditGui.SureFocusCon 关窗后 Focus；
        ; XAML 版无法持有原生控件，改用带 Focus() 的轻量 facade（聚焦 XAML 的 RemarkCon）
        ; ⚠️ 闭包必须写成 (*) 变参：调用方是 facade.Focus() 方法式调用，AHK v2 会把 facade
        ;    自身作为首参传进来；ObjBindMethod 已绑定 this、不再吃参数
        ;    → 会报 "Too many parameters passed to function"（2026-09-10 实测修复）
        this.FocusCon := { Focus: (*) => this._FocusRemark() }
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
        CmdEditorForm.Open(this.ui, XamlWin.Owner(this))
        this.ToggleFunc(true)
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("如果编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Name("CmdRoot").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏：条件区 * 铺满；首开 SizeToContent=Height，最大化由引擎 Prepare 切 Manual ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,14")
        body.Rows("36", "*", "108", "36", "48")
        body.Cols("28", "*", "8", "90", "8", "*", "28")
        btnStyle := XamlFluentButtonStyle()

        ; === 逻辑关系 + 备注（备注与比较下拉左对齐）===
        top := body.Add("Grid").Grid_Row(0).Grid_ColumnSpan(7)
        top.Cols("28", "*", "8", CmdEditorForm.LabelWidth(), "8", "*", "28")
        logicSp := top.Add("StackPanel").Grid_Column(0).Grid_ColumnSpan(2).Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(logicSp, "逻辑关系").ToolTip(GetLang("选择全部条件成立，或任一条件成立。")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        logicCon := logicSp.Add("ComboBox").Name("LogicalTypeCon").Width(70).Height(26).MinHeight(26).Margin("4,0,0,0").SelectedIndex("0")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for t in GetLangArr(["且", "或"])
            logicCon.Add("ComboBoxItem").Content(t)
        CmdEditorForm.Label(top, "备注").Grid_Column(3).VerticalAlignment("Center").HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        top.Add("TextBox").Grid_Column(5).Grid_ColumnSpan(2).Name("RemarkCon").Height(26).MinHeight(26).VerticalAlignment("Center")
            .Style("{StaticResource RmtSingleLineTextBox}")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").VerticalContentAlignment("Center").Padding("4,0")

        ; === 条件边框：* 随窗伸缩，行多时框内滚动（与运算列表同模式）===
        bd := body.Add("Border").Name("CondiBox").Grid_Row(1).Grid_ColumnSpan(7).MinHeight(this._CondiBoxRowH())
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("4")
            .Padding("8,6,0,6").Margin("0,2,0,4").ClipToBounds("True")
        sv := bd.Add("ScrollViewer").Name("CondiScroll").MinHeight(this._CondiViewH())
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .Padding("0").Margin("0").Style("{StaticResource IfThemedSV}")
        condiHost := sv.Add("StackPanel")
        condiHost.Add("StackPanel").Name("CondiRowsPanel")
        plusRow := condiHost.Add("Grid").Name("BtnAddCondiRow").Margin("0,2,0,0")
        plusRow.Cols("*", "8", "90", "8", "*", "28")
        addCondi := plusRow.Add("Button").Name("BtnAddCondi").Grid_Column(2).Width(24).Height(24).MinHeight(24)
            .HorizontalAlignment("Center").VerticalAlignment("Center").Cursor("Hand").ToolTip(GetLang("添加"))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE710))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Padding("0")
        addCondi.InjectResources(btnStyle)

        ; === 真/假 分支指令 ===
        macroRow := body.Add("Grid").Grid_Row(2).Grid_ColumnSpan(7)
        macroRow.Cols("*", "8", "*")

        foundCol := macroRow.Add("StackPanel").Grid_Column(0).Orientation("Vertical")
        ft := foundCol.Add("StackPanel").Orientation("Horizontal")
        ft.Add("TextBlock").Text(GetLang("真-分支指令:（可选）")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        trueEdit := ft.Add("Button").Name("BtnTrueEdit").Content(GetLang("编辑")).Height(26).MinHeight(26).Margin("8,0,0,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        trueEdit.InjectResources(btnStyle)
        foundCol.Add("TextBox").Name("TrueMacroCon").Height(66).Margin("0,2,0,0").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("4,2").FontSize(CmdEditorForm.FontSize())
            .Style("{StaticResource RmtMultiLineTextBox}")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        unfoundCol := macroRow.Add("StackPanel").Grid_Column(2).Orientation("Vertical")
        ft2 := unfoundCol.Add("StackPanel").Orientation("Horizontal")
        ft2.Add("TextBlock").Text(GetLang("假-分支指令:（可选）")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        falseEdit := ft2.Add("Button").Name("BtnFalseEdit").Content(GetLang("编辑")).Height(26).MinHeight(26).Margin("8,0,0,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        falseEdit.InjectResources(btnStyle)
        unfoundCol.Add("TextBox").Name("FalseMacroCon").Height(66).Margin("0,2,0,0").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("4,2").FontSize(CmdEditorForm.FontSize())
            .Style("{StaticResource RmtMultiLineTextBox}")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; === 结果变量 ===
        saveRow := body.Add("Grid").Grid_Row(3).Grid_ColumnSpan(7).VerticalAlignment("Center")
        saveRow.Cols("*", "8", "*")
        saveLeft := saveRow.Add("Grid").Grid_Column(0)
        saveLeft.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(saveLeft, "结果变量").Name("ResultSaveLabel")
            .ToolTip(GetLang("条件成立时保存 1，不成立时保存 0；留空则不保存。"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        saveLeft.Add("ComboBox").Grid_Column(1).Name("SaveNameCon").Height(26).MinHeight(26)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        CmdEditorForm.OutputVariablePlaceholder(saveLeft, "SaveNameCon", "Res", 1)

        ; === 底部按钮 ===
        btnRow := body.Add("StackPanel").Grid_Row(4).Grid_ColumnSpan(7).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnSure")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd, Map(
            "SizeToContent", "Height",
            "MinHeight", this._FitHeight()
        ))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', this._CondiScrollStyles() XamlFluentButtonStyle(true, "RmtFluentButton"))

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/如果", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("BtnSure", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("BtnTrueEdit", "Click", ObjBindMethod(this, "OnTrueBtnClick"))
        this.ui.OnEvent("BtnFalseEdit", "Click", ObjBindMethod(this, "OnFalseBtnClick"))
        this.ui.OnEvent("BtnAddCondi", "Click", ObjBindMethod(this, "OnAddCondi"))
    }

    _CondiScrollStyles() {
        return '<ControlTemplate x:Key="IfSbThumb" TargetType="Thumb">'
            . '<Border x:Name="bd" Background="{DynamicResource ControlBorder}" CornerRadius="3" Opacity="0.7" Margin="1"/>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="bd" Property="Opacity" Value="1"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate>'
            . '<Style x:Key="IfSbVertical" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="true">'
            . '<Track.Thumb><Thumb Template="{StaticResource IfSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
            . '<Style x:Key="IfThemedSV" TargetType="ScrollViewer">'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer"><Grid>'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/></Grid.ColumnDefinitions>'
            . '<ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Grid.Column="0" Margin="{TemplateBinding Padding}" Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" CanContentScroll="{TemplateBinding CanContentScroll}"/>'
            . '<ScrollBar x:Name="PART_VerticalScrollBar" Width="8" MinWidth="8" Grid.Column="1" Value="{TemplateBinding VerticalOffset}" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}" Style="{StaticResource IfSbVertical}"/>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _CondiViewH() {
        return 30 * 4
    }

    _CondiBoxRowH() {
        return 8 + 2 + 12 + this._CondiViewH()
    }

    _FitHeight() {
        ; 标题 + body 边距 + 顶栏/条件Min/真假/结果/确定
        return Integer(XAMLHost.CmdTitleBarHeight()) + 10 + 14 + 36 + this._CondiBoxRowH() + 108 + 36 + 48 + 24
    }

    _EnsureCondiDataLen() {
        if (!IsObject(this.Data))
            this.Data := CompareData()
        if (this.Data.ToggleArr.Length == 0) {
            this.Data.ToggleArr := [1]
            this.Data.NameArr := ["{Value1}"]
            this.Data.CompareTypeArr := [1]
            this.Data.VariableArr := ["{Target1}"]
        }
        n := this.Data.ToggleArr.Length
        while (this.Data.NameArr.Length < n)
            this.Data.NameArr.Push("{Value" (this.Data.NameArr.Length + 1) "}")
        while (this.Data.CompareTypeArr.Length < n)
            this.Data.CompareTypeArr.Push(1)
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
            . '<ComboBox Grid.Column="0" Name="NameCon_' i '" Height="26" MinHeight="26" IsEditable="True" VerticalContentAlignment="Center"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '<ComboBox Grid.Column="2" Name="CompareTypeCon_' i '" Height="26" MinHeight="26" VerticalContentAlignment="Center"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1">' cmpItems '</ComboBox>'
            . '<ComboBox Grid.Column="4" Name="VariableCon_' i '" Height="26" MinHeight="26" IsEditable="True" VerticalContentAlignment="Center"'
            . ' Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '<Button Grid.Column="5" Name="DelCondi_' i '" Width="24" Height="24" MinHeight="24" Padding="0" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Content="&#xE74D;" ToolTip="' tip '"'
            . ' Foreground="{DynamicResource ErrorColor}" Background="{DynamicResource ControlBg}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center">'
            . XamlFluentButtonStyleElement() '</Button>'
            . '</Grid>'
    }

    _Bind(name, evt, cb) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(evt))
            this.ui.events[name][evt] := []
        this.ui.OnEvent(name, evt, cb)
        this.ui.BindEventBatched(name, evt)
    }

    _BindRowEvents() {
        loop this.Data.ToggleArr.Length {
            i := A_Index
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
        loop this.Data.ToggleArr.Length
            batch.Push({ControlName: "CondiRowsPanel", PropertyName: "AddXamlItem", Value: this._CondiRowXml(A_Index)})
        this.ui.BatchUpdate(batch)
        this._BindRowEvents()
        this._FillRows()
    }

    _FillRows() {
        if (!IsObject(this.ui))
            return
        batch := []
        loop this.Data.ToggleArr.Length {
            i := A_Index
            ct := this.Data.CompareTypeArr[i]
            items := GetCompareGuiVarArr(ct)
            this._BatchSetCombo(batch, "NameCon_" i, items, TranslateBuiltinVarReferences(this.Data.NameArr[i], true))
            batch.Push({ControlName: "CompareTypeCon_" i, PropertyName: "SelectedIndex", Value: String(CompareTypeToComboIndex(ct))})
            this._BatchSetCombo(batch, "VariableCon_" i, items, TranslateBuiltinVarReferences(this.Data.VariableArr[i], true))
            onlyOne := this.Data.ToggleArr.Length <= 1
            batch.Push({ControlName: "DelCondi_" i, PropertyName: "IsEnabled", Value: onlyOne ? "False" : "True"})
        }
        this.ui.BatchUpdate(batch)
    }

    OnAddCondi(*) {
        if (!IsObject(this.ui))
            return
        this.SaveCompareData()
        n := this.Data.ToggleArr.Length + 1
        this.Data.ToggleArr.Push(1)
        this.Data.NameArr.Push("{Value" n "}")
        this.Data.CompareTypeArr.Push(1)
        this.Data.VariableArr.Push("{Target" n "}")
        this._RebuildRows()
        try this.ui.Update("CondiScroll", "ScrollToEnd", "")
        this.OnRefresh()
    }

    OnDelCondi(n, *) {
        if (!IsObject(this.ui))
            return
        if (this.Data.ToggleArr.Length <= 1) {
            RmtDialog.Info(GetLang("至少保留一个条件"), , "Owner" this.Hwnd())
            return
        }
        this.SaveCompareData()
        this.Data.ToggleArr.RemoveAt(n)
        this.Data.NameArr.RemoveAt(n)
        this.Data.CompareTypeArr.RemoveAt(n)
        this.Data.VariableArr.RemoveAt(n)
        this._RebuildRows()
        this.OnRefresh()
    }

    ; ---------------- 数据读写辅助 ----------------

    _SetCombo(comboName, items, text) {
        text := GetVariableComboText(items, text)
        this.ui.Update(comboName, "ClearItems", "")
        for it in items {
            if (it == "")
                continue
            this.ui.BatchUpdate([CmdEditorForm.ComboItemUpdate(comboName, it)])
        }
        this.ui.Update(comboName, "Text", text)
    }

    ; 非编辑 ComboBox 按文本匹配设置 SelectedIndex（等价原生 DropDownList.Text 赋值）
    _SetComboByText(comboName, items, text) {
        idx := 0
        for i, it in items {
            if (it == text) {
                idx := i - 1
                break
            }
        }
        this.ui.Update(comboName, "SelectedIndex", String(idx))
    }

    _ToggleInt(v) {
        return (v == 1 || v == "1" || v == true || v == "True") ? 1 : 0
    }

    ; Query 在窗口未加载（wpfHwnd 为 0）时返回空串（§4.2）：一律 IsNumber 保护再算术
    _CompareIndex(idx) {
        v := IsObject(this.ui) ? this.ui.Query("CompareTypeCon_" idx ">SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0)
            return 0
        return Integer(v)
    }

    _LogicalIndex() {
        v := IsObject(this.ui) ? this.ui.Query("LogicalTypeCon>SelectedIndex") : ""
        if (!IsNumber(v) || Integer(v) < 0)
            return 0
        return Integer(v)
    }

    ; ---------------- 数据 ----------------

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("如果")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this.Data.SerialStr := this.SerialStr
        ; 旧配置的停用条件不再显示，避免去掉勾选框后意外启用。
        this._EnsureCondiDataLen()
        i := this.Data.ToggleArr.Length
        while (i > 0) {
            if (!this._ToggleInt(this.Data.ToggleArr[i])) {
                this.Data.ToggleArr.RemoveAt(i)
                this.Data.NameArr.RemoveAt(i)
                this.Data.CompareTypeArr.RemoveAt(i)
                this.Data.VariableArr.RemoveAt(i)
            }
            i -= 1
        }

        ; 原生 DropDownList.Value 为 1-based，XAML SelectedIndex 为 0-based
        this.ui.Update("TrueMacroCon", "Text", GetLangMacro(ObjHasOwnProp(this.Data, "TrueMacro") ? this.Data.TrueMacro : "", 1))
        this.ui.Update("FalseMacroCon", "Text", GetLangMacro(ObjHasOwnProp(this.Data, "FalseMacro") ? this.Data.FalseMacro : "", 1))
        this._SetCombo("SaveNameCon", GetGuiVarArr(), cmd != "" && this.Data.SaveToggle ? this.Data.SaveName : "")
        logical := ObjHasOwnProp(this.Data, "LogicalType") ? this.Data.LogicalType : "且"
        this.ui.Update("LogicalTypeCon", "SelectedIndex", String(CmdEnumIndex(logical, CmdEnumLogicNames())))
        this._RebuildRows()
    }

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        CommandStr := CorrectRemark(CommandStr, this.ui.Query("RemarkCon"))
        return CommandStr
    }

    CheckIfValid() {
        if (Trim(this.ui.Query("SaveNameCon")) != "" && !CheckVarNameIfValid(this.ui.Query("SaveNameCon")))
            return false

        return true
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
        if (!IsObject(this.ui))
            return
        items := GetCompareGuiVarArr(ComboIndexToCompareType(this._CompareIndex(i)))
        for name in ["NameCon_" i, "VariableCon_" i]
            this._SetCombo(name, items, this.ui.Query(name))
        this.OnRefresh()
    }

    OnRefresh(*) {
        if (!IsObject(this.ui))
            return
        loop this.Data.ToggleArr.Length {
            i := A_Index
            this.ui.Update("NameCon_" i, "IsEnabled", "True")
            this.ui.Update("CompareTypeCon_" i, "IsEnabled", "True")
            enableVari := !IsCompareExistVar(ComboIndexToCompareType(this._CompareIndex(i)))
            this.ui.Update("VariableCon_" i, "IsEnabled", enableVari ? "True" : "False")
            this.ui.Update("VariableCon_" i, "Visibility", enableVari ? "Visible" : "Collapsed")
        }
    }

    OnClickSureBtn(state, ctrl, event) {
        valid := this.CheckIfValid()
        if (!valid)
            return

        this.SaveCompareData()
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this.OnGuiClose()
    }

    OnTrueSure(CommandStr) {
        CommandStr := GetLangMacro(CommandStr, 1)
        this.ui.Update("TrueMacroCon", "Text", CommandStr)
    }

    OnFalseSure(CommandStr) {
        CommandStr := GetLangMacro(CommandStr, 1)
        this.ui.Update("FalseMacroCon", "Text", CommandStr)
    }

    OnTrueBtnClick(*) {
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

        this.MacroGui.SureBtnAction := (command) => this.OnTrueSure(command)
        this.MacroGui.ShowGui(this.ui.Query("TrueMacroCon"), false, this.WindowBindingContext)
    }

    OnFalseBtnClick(*) {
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

        this.MacroGui.SureBtnAction := (command) => this.OnFalseSure(command)
        this.MacroGui.ShowGui(this.ui.Query("FalseMacroCon"), false, this.WindowBindingContext)
    }

    TriggerMacro(*) {
        valid := this.CheckIfValid()
        if (!valid)
            return

        this.SaveCompareData()
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    SaveCompareData() {
        this.Data.TrueMacro := GetLangMacro(this.ui.Query("TrueMacroCon"), 2)
        this.Data.FalseMacro := GetLangMacro(this.ui.Query("FalseMacroCon"), 2)
        this.Data.SaveToggle := Trim(this.ui.Query("SaveNameCon")) != "" ? 1 : 0
        this.Data.SaveName := GetVarName(this.ui.Query("SaveNameCon"))
        this.Data.TrueValue := 1
        this.Data.FalseValue := 0
        this.Data.LogicalType := CmdEnumFromIndex(this._LogicalIndex(), CmdEnumLogicNames())
        n := this.Data.ToggleArr.Length
        this.Data.ToggleArr := []
        this.Data.NameArr := []
        this.Data.CompareTypeArr := []
        this.Data.VariableArr := []
        loop n {
            i := A_Index
            this.Data.ToggleArr.Push(1)
            this.Data.NameArr.Push(TranslateBuiltinVarReferences(this.ui.Query("NameCon_" i)))
            this.Data.CompareTypeArr.Push(ComboIndexToCompareType(this._CompareIndex(i)))
            this.Data.VariableArr.Push(TranslateBuiltinVarReferences(this.ui.Query("VariableCon_" i)))
        }

        ; 添加全局变量，方便下拉选取
        if (this.Data.SaveToggle) {
            MySoftData.GlobalVariMap[this.Data.SaveName] := true
        }

        SaveMacroCMDData(this.Data)
    }

    ; ---------------- 生命周期 ----------------

    _FocusRemark() {
        if (IsObject(this.ui))
            try this.ui.Update("RemarkCon", "Focus", "True")
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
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

    OnGuiClose() {
        this._CloseWindow()
    }
}
