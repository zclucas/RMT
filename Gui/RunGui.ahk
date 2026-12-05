#Requires AutoHotkey v2.0

; =====================================================================
; 运行编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class RunGui {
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
        this.ActiveEdit := ""

        this.StdInEditGui := ""
        this._stdInClosed := true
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
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
        this.ToggleFunc(true)
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    static AddTargetCombo(parent) {
        combo := parent.Add("ComboBox").Name("PathTextCon").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).IsEditable("True").IsTextSearchEnabled("False")
        combo.Add("ComboBoxItem").Content(GetLang("30 秒后关机")).TextSearch_Text("shutdown.exe /s /t 30")
        combo.Add("ComboBoxItem").Content(GetLang("30 秒后重启")).TextSearch_Text("shutdown.exe /r /t 30")
        return combo
    }

    static ResetTargetSelection(ui, *) {
        if (ui.Query("PathTextCon>SelectedIndex") == -1)
            return
        target := ui.Query("PathTextCon")
        ; 手动编辑后清掉旧选中项，展开时可以重新选回同一个预设。
        ui.BatchUpdate([
            {ControlName: "PathTextCon", PropertyName: "SelectedIndex", Value: "-1"},
            {ControlName: "PathTextCon", PropertyName: "Text", Value: target}
        ])
    }

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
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
        title := this.ParentTile GetLang("运行编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)

        ; === 内容：统一列，返回值/输入编码、输出/输出编码分别左对齐 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12")
        body.Rows("34", "Auto", "Auto", "34", "Auto", "Auto", "Auto", "40")
        body.Cols(CmdEditorForm.LabelWidth(), "*", "16", CmdEditorForm.LabelWidth(), "*", "12", "80", "*")

        ; 行0：备注 + 进阶开关
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(0).Grid_Column(1).Grid_ColumnSpan(5).Name("RemarkCon").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Padding("2,0")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        body.Add("CheckBox").Grid_Row(0).Grid_Column(7).Name("AdvToggle").Content(GetLang("进阶")).VerticalAlignment("Center").HorizontalAlignment("Right")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize()).Cursor("Hand")

        ; 行1：运行方式 + 窗口模式（进阶）
        modeRow := body.Add("Grid").Name("ModeRow").Height("34").Grid_Row(1).Grid_ColumnSpan(8)
        modeRow.Cols(CmdEditorForm.LabelWidth(), "*", "16", CmdEditorForm.LabelWidth(), "*", "12", "80", "*")
        CmdEditorForm.Label(modeRow, "运行方式").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        rm := modeRow.Add("ComboBox").Grid_Column(1).Name("RunModeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for m in [GetLang("不等待"), GetLang("等待+返回值"), GetLang("不等待+输入"), GetLang("等待+输入输出")]
            rm.Add("ComboBoxItem").Content(m)
        CmdEditorForm.Label(modeRow, "窗口模式").Grid_Column(3).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        opt := modeRow.Add("ComboBox").Grid_Column(4).Name("OptionCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for o in GetLangArr(["后台", "默认", "最小化", "最大化"])
            opt.Add("ComboBoxItem").Content(o)

        ; 行2：变量（进阶）
        varRow := body.Add("Grid").Name("VarRow").Height("34").Grid_Row(2).Grid_ColumnSpan(8)
        varRow.Cols(CmdEditorForm.LabelWidth(), "*", "16", CmdEditorForm.LabelWidth(), "*", "12", "80", "*")
        CmdEditorForm.Label(varRow, "变量").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        varRow.Add("ComboBox").Grid_Column(1).Name("VariCombo").Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        varBtns := varRow.Add("StackPanel").Grid_Column(3).Grid_ColumnSpan(5).Orientation("Horizontal").VerticalAlignment("Center")
        varBtns.Add("Button").Name("BtnAddName").Content(GetLang("追加名")).Height(26).MinHeight(26).Cursor("Hand")
        varBtns.Add("Button").Name("BtnAddValue").Content(GetLang("追加值")).Height(26).MinHeight(26).Margin("6,0,0,0").Cursor("Hand")

        ; 行3：目标
        CmdEditorForm.Label(body, "目标").Grid_Row(3).Grid_Column(0).Name("TargetLabel").ToolTip(GetLang("支持启动程序（如.exe、.bat）、打开文件（如.txt、.mp4）或网址等等") "`n" GetLang("倒计时结束时会强制关闭应用")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        targetHost := body.Add("Grid").Grid_Row(3).Grid_Column(1).Grid_ColumnSpan(6).Name("RunTargetHost").Margin("0,0,8,0")
        RunGui.AddTargetCombo(targetHost)
        body.Add("Button").Grid_Row(3).Grid_Column(7).Name("BtnSelectFile").Content(GetLang("选择文件")).Height(26).MinHeight(26).VerticalAlignment("Center").HorizontalAlignment("Stretch").Cursor("Hand")

        ; 行4：返回值 / 输出 / 错误
        sn1 := body.Add("Grid").Name("SaveName1Row").Height("34").Grid_Row(4).Grid_Column(0).Grid_ColumnSpan(2)
        sn1.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(sn1, "返回值").Name("SaveNameTip1").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn1.Add("ComboBox").Name("SaveName1").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        sn2 := body.Add("Grid").Name("SaveName2Row").Height("34").Grid_Row(4).Grid_Column(3).Grid_ColumnSpan(2)
        sn2.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(sn2, "输出").Name("SaveNameTip2").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn2.Add("ComboBox").Name("SaveName2").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        sn3 := body.Add("Grid").Name("SaveName3Row").Height("34").Grid_Row(4).Grid_Column(6).Grid_ColumnSpan(2)
        sn3.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(sn3, "错误").Name("SaveNameTip3").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn3.Add("ComboBox").Name("SaveName3").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行5：输入编码 / 输出编码 / 错误编码
        ei := body.Add("Grid").Name("EncInRow").Height("34").Grid_Row(5).Grid_Column(0).Grid_ColumnSpan(2)
        ei.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(ei, "输入编码").Name("EncInTip").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        ei.Add("ComboBox").Name("EncIn").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        eo := body.Add("Grid").Name("EncOutRow").Height("34").Grid_Row(5).Grid_Column(3).Grid_ColumnSpan(2)
        eo.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(eo, "输出编码").Name("EncOutTip").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        eo.Add("ComboBox").Name("EncOut").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        ee := body.Add("Grid").Name("EncErrRow").Height("34").Grid_Row(5).Grid_Column(6).Grid_ColumnSpan(2)
        ee.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(ee, "错误编码").Name("EncErrTip").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        ee.Add("ComboBox").Name("EncErr").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行6：输入（白底框 + 右上角悬浮编辑，打开文本构造）
        stdRow := body.Add("Grid").Name("StdInRow").Height("52").Grid_Row(6).Grid_ColumnSpan(8)
        stdRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(stdRow, "输入").Grid_Column(0).VerticalAlignment("Top").Margin("0,6,0,0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        stdHost := stdRow.Add("Grid").Grid_Column(1)
        stdHost.Add("TextBox").Name("StdInCon").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("44")
            .VerticalContentAlignment("Top").FontSize(CmdEditorForm.FontSize()).Padding("4,3,26,3")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        stdHost.Add("Button").Name("BtnStdInEdit").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 行7：确定
        btnRow := body.Add("StackPanel").Grid_Row(7).Grid_ColumnSpan(8).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="728" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/运行", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("AdvToggle", "Checked", ObjBindMethod(this, "OnAdvToggle"))
        this.ui.OnEvent("AdvToggle", "Unchecked", ObjBindMethod(this, "OnAdvToggle"))
        this.ui.OnEvent("RunModeCombo", "SelectionChanged", ObjBindMethod(this, "OnModeChange"))
        this.ui.OnEvent("BtnAddName", "Click", ObjBindMethod(this, "OnClickAddVarNameBtn"))
        this.ui.OnEvent("BtnAddValue", "Click", ObjBindMethod(this, "OnClickAddVarValueBtn"))
        this.ui.OnEvent("PathTextCon", "GotKeyboardFocus", (*) => this._SetVariableTarget("PathTextCon"))
        this.ui.OnEvent("PathTextCon", "DropDownOpened", RunGui.ResetTargetSelection.Bind(RunGui, this.ui))
        this.ui.OnEvent("StdInCon", "GotKeyboardFocus", (*) => this._SetVariableTarget("StdInCon"))
        this.ui.OnEvent("BtnSelectFile", "Click", ObjBindMethod(this, "OnClickFileSelectBtn"))
        this.ui.OnEvent("BtnStdInEdit", "Click", ObjBindMethod(this, "OpenStdInEditor"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    _CloseStdInEditor() {
        if (IsObject(this.StdInEditGui) && !this._stdInClosed) {
            try this.StdInEditGui.Update("Window", "Close", "")
            this.StdInEditGui := ""
            this._stdInClosed := true
        }
    }

    OnWindowClosing(state, ctrl, event) {
        this.ToggleFunc(false)
        this._CloseStdInEditor()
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
        this.ToggleFunc(false)
        this._CloseStdInEditor()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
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

    _SelIndex(comboName) {
        v := IsObject(this.ui) ? this.ui.Query(comboName ">SelectedIndex") : ""
        return IsNumber(v) ? Integer(v) : 0
    }

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("运行")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)

        ; 還原跳脫的花括號供介面顯示（{{xxx}} → {xxx}）
        this.ui.Update("PathTextCon", "Text", UnescapeVarText(this.Data.Target))

        this.ActiveEdit := "PathTextCon"
        this._SetCombo("VariCombo", GetGuiVarArr("clipboard"), "")

        this.ui.Update("RunModeCombo", "SelectedIndex", String(CmdEnumIndex(this.Data.Mode, CmdEnumRunModeNames())))
        this.ui.Update("OptionCombo", "SelectedIndex", String(CmdEnumIndex(ObjHasOwnProp(this.Data, "Option") ? this.Data.Option : "默认", CmdEnumRunOptionNames(), 0)))
        this.ui.Update("StdInCon", "Text", ObjHasOwnProp(this.Data, "StdIn") ? UnescapeVarText(this.Data.StdIn) : "")

        ; Load encoding - default to UTF-8
        this._SetCombo("EncIn", ["UTF-8", "UTF-16", "CP0"], (ObjHasOwnProp(this.Data, "Encoding") && ObjHasOwnProp(this.Data.Encoding, "In")) ? this.Data.Encoding.In : "UTF-8")
        this._SetCombo("EncOut", ["UTF-8", "UTF-16", "CP0"], (ObjHasOwnProp(this.Data, "Encoding") && ObjHasOwnProp(this.Data.Encoding, "Out")) ? this.Data.Encoding.Out : "UTF-8")
        this._SetCombo("EncErr", ["UTF-8", "UTF-16", "CP0"], (ObjHasOwnProp(this.Data, "Encoding") && ObjHasOwnProp(this.Data.Encoding, "Err")) ? this.Data.Encoding.Err : "UTF-8")

        loop 3 {
            if (ObjHasOwnProp(this.Data, "SaveNameArr") && this.Data.SaveNameArr.Length >= A_Index)
                saveText := this.Data.SaveNameArr[A_Index]
            else
                saveText := (A_Index == 1 ? "ExitCode" : (A_Index == 2 ? "StdOut" : "StdErr"))
            this._SetCombo("SaveName" A_Index, GetGuiVarArr(), saveText)
        }
        modeVal := CmdEnumFromIndex(CmdEnumIndex(this.Data.Mode, CmdEnumRunModeNames()), CmdEnumRunModeNames())
        optVal := ObjHasOwnProp(this.Data, "Option") ? CmdEnumFromIndex(CmdEnumIndex(this.Data.Option, CmdEnumRunOptionNames(), 0), CmdEnumRunOptionNames()) : "默认"
        stdInVal := ObjHasOwnProp(this.Data, "StdIn") ? this.Data.StdIn : ""
        isAdv := (modeVal != "不等待" || optVal != "默认" || stdInVal != "")
        this._ComboPush("AdvToggle", "IsChecked", isAdv ? "True" : "False")
        this.OnModeChange()
    }

    GetCommandStr() {
        textOnly := RTrim(this.Data.SerialStr, "0123456789")
        numbersOnly := SubStr(this.Data.SerialStr, StrLen(textOnly) + 1)
        commandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        commandStr := CorrectRemark(commandStr, this.ui.Query("RemarkCon"))
        return commandStr
    }

    ToggleFunc(state) {
        MacroAction := (*) => this.TriggerMacro()
        Hotkey("!l", MacroAction, state ? "On" : "Off")
    }

    _Vis(name, vis) {
        if (IsObject(this.ui))
            this.ui.Update(name, "Visibility", vis ? "Visible" : "Collapsed")
    }

    OnAdvToggle(state := "", ctrl := "", event := "") {
        this.OnModeChange()
    }

    OnModeChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        adv := (this.ui.Query("AdvToggle>IsChecked") == "True")
        this._Vis("ModeRow", adv)
        this._Vis("VarRow", adv)
        val := CmdEnumFromIndex(this._SelIndex("RunModeCombo"), CmdEnumRunModeNames())
        showSN1 := adv && (val == "等待+返回值" || val == "等待+输入输出")
        showSN23 := adv && (val == "等待+输入输出")
        showStdIn := adv && (val == "不等待+输入" || val == "等待+输入输出")
        showEncIn := adv && (val == "不等待+输入" || val == "等待+输入输出")
        showEncOutErr := adv && (val == "等待+输入输出")
        this._Vis("SaveName1Row", showSN1)
        this._Vis("SaveName2Row", showSN23)
        this._Vis("SaveName3Row", showSN23)
        this._Vis("EncInRow", showEncIn)
        this._Vis("EncOutRow", showEncOutErr)
        this._Vis("EncErrRow", showEncOutErr)
        this._Vis("StdInRow", showStdIn)
    }

    OnClickFileSelectBtn(state := "", ctrl := "", event := "") {
        fileString := FileSelect("S1", "", GetLang("选择要运行的文件"))
        if (fileString == "")
            return
        this.ui.Update("PathTextCon", "Text", '"' fileString '"')
    }

    OpenStdInEditor(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed) {
            this.AddStdInEditorGui()
        }
        this._FillStdInEditNameCombo()

        curText := IsObject(this.ui) ? this.ui.Query("StdInCon") : ""
        this.StdInEditGui.Update("StdInEditCon", "Text", curText)

        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        if (!XamlWin.Open(this.StdInEditGui, "", owner))
            this._stdInClosed := true
    }

    AddStdInEditorGui() {
        global MySoftData
        this._CloseStdInEditor()
        this._stdInClosed := false
        title := this.ParentTile GetLang("文本构造")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("10,8").ClipToBounds("False")
        body.Rows("Auto", "6", "32", "48")

        ; 行0：内容框
        body.Add("TextBox").Grid_Row(0).Name("StdInEditCon").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("2,3").FontSize(CmdEditorForm.FontSize())
            .Height("95").MinHeight("95")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        ; 行2：变量数组 + 变量/数组 + 名称 + 追加名 + 追加值
        row1 := body.Add("Grid").Grid_Row(2).VerticalAlignment("Center")
        row1.Cols(CmdEditorForm.LabelWidth(), "80", "8", "200", "8", "70", "8", "70")
        CmdEditorForm.Label(row1, "变量数组").Grid_Column(0).ToolTip(GetLang("追加名插入名称，追加值在执行时取值。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        vt := row1.Add("ComboBox").Grid_Column(1).Name("StdInEditVarTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center").SelectedIndex("0")
        vt.Add("ComboBoxItem").Content(GetLang("变量"))
        vt.Add("ComboBoxItem").Content(GetLang("数组"))
        row1.Add("ComboBox").Grid_Column(3).Name("StdInEditVariCombo").Width("200").Height(26).MinHeight(26).VerticalAlignment("Center").HorizontalAlignment("Left").IsEditable("True")
        row1.Add("Button").Grid_Column(5).Name("BtnStdInAddName").Content(GetLang("追加名")).Height(26).MinHeight(26).VerticalAlignment("Center")
        row1.Add("Button").Grid_Column(7).Name("BtnStdInAddValue").Content(GetLang("追加值")).Height(26).MinHeight(26).VerticalAlignment("Center")

        ; 行3：确定
        btnRow := body.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnStdInOk")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        this.StdInEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
        this.StdInEditGui.xaml := StrReplace(this.StdInEditGui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="628" SizeToContent="Height"')
        this.StdInEditGui.xaml := StrReplace(this.StdInEditGui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.StdInEditGui.xaml := StrReplace(this.StdInEditGui.xaml, '%resources%', '')

        ; === 事件 ===
        this.StdInEditGui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnStdInWindowClosing"))
        this.StdInEditGui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnStdInWindowLoad"))
        this.StdInEditGui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClickStdInEditorClose"))
        this.StdInEditGui.OnEvent("StdInEditVarTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnStdInEditVarTypeChange"))
        this.StdInEditGui.OnEvent("BtnStdInAddName", "Click", ObjBindMethod(this, "OnClickStdInEditorAddVarNameBtn"))
        this.StdInEditGui.OnEvent("BtnStdInAddValue", "Click", ObjBindMethod(this, "OnClickStdInEditorAddVarValueBtn"))
        this.StdInEditGui.OnEvent("StdInEditCon", "TextChanged", ObjBindMethod(this, "OnStdInEditChange"))
        this.StdInEditGui.OnEvent("StdInEditCon", "GotKeyboardFocus", (*) => this.ActiveEdit := "StdInEditCon")
        this.StdInEditGui.OnEvent("BtnStdInOk", "Click", ObjBindMethod(this, "OnClickStdInEditorClose"))
    }

    OnStdInWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.StdInEditGui)
    }

    OnStdInWindowClosing(state, ctrl, event) {
        this._stdInClosed := true
        this.StdInEditGui := ""
    }

    OnStdInEditChange(state := "", ctrl := "", event := "") {
        if (IsObject(this.StdInEditGui) && !this._stdInClosed && IsObject(this.ui)) {
            val := this.StdInEditGui.Query("StdInEditCon")
            this.ui.Update("StdInCon", "Text", val)
        }
    }

    _FillStdInEditNameCombo() {
        if (!this._stdInClosed)
            CharVarEditGui.RefreshNameCombo(this.StdInEditGui, "StdInEditVarTypeCombo", "StdInEditVariCombo")
    }

    OnStdInEditVarTypeChange(state := "", ctrl := "", event := "") {
        this._FillStdInEditNameCombo()
    }

    OnClickStdInEditorAddVarNameBtn(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        varName := this.StdInEditGui.Query("StdInEditVariCombo")
        if (varName != "") {
            this.StdInEditGui.Update("StdInEditCon", "InsertText", varName)
            this.OnStdInEditChange()
        }
    }

    OnClickStdInEditorAddVarValueBtn(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        varName := this.StdInEditGui.Query("StdInEditVariCombo")
        if (varName != "") {
            arrMark := this.StdInEditGui.Query("StdInEditVarTypeCombo") == GetLang("变量") ? "" : "ε"
            this.StdInEditGui.Update("StdInEditCon", "InsertText", "{" arrMark varName "}")
            this.OnStdInEditChange()
        }
    }

    OnClickStdInEditorClose(state := "", ctrl := "", event := "") {
        this._CloseStdInEditor()
    }

    OnClickSureBtn(state, ctrl, event) {
        ; ----- 编码提示（仅当模式为“等待+输入输出”时）-----
        if (CmdEnumFromIndex(this._SelIndex("RunModeCombo"), CmdEnumRunModeNames()) == "不等待+输入") {
            for enc in [this.ui.Query("EncIn"), this.ui.Query("EncOut")] {
                if (enc != "UTF-8" && enc != "UTF-16" && (SubStr(enc, 1, 2) != "CP")) {
                    RmtDialog.Info(Format(GetLang("不支持{}编码"), enc))
                    return
                }
            }
        }

        if (!this.CheckIfValid())
            return
        this.SaveRunData()
        this.ToggleFunc(false)
        action := this.SureBtnAction
        action(this.GetCommandStr())

        this._CloseWindow()
    }

    OnGuiClose() {
        this._CloseWindow()
    }

    CheckIfValid() {
        if (this.ui.Query("PathTextCon") == "") {
            RmtDialog.Info(GetLang("目标不能为空！"))
            return false
        }
        mode := CmdEnumFromIndex(this._SelIndex("RunModeCombo"), CmdEnumRunModeNames())
        count := mode == "等待+输入输出" ? 3 : mode == "等待+返回值" ? 1 : 0
        Loop count {
            name := Trim(this.ui.Query("SaveName" A_Index))
            if (name != "" && !CheckVarNameIfValid(name))
                return false
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!this.CheckIfValid())
            return
        this.SaveRunData()
        RunEditorMacroPreview(this.GetCommandStr())
    }

    SaveRunData() {
        this.Data.Target := SmartEscapeVarText(TranslateBuiltinVarReferences(this.ui.Query("PathTextCon")))
        this.Data.Mode := CmdEnumFromIndex(this._SelIndex("RunModeCombo"), CmdEnumRunModeNames())
        this.Data.Option := CmdEnumFromIndex(this._SelIndex("OptionCombo"), CmdEnumRunOptionNames())

        if (this.Data.Mode == "不等待") {
            if (ObjHasOwnProp(this.Data, "StdIn"))
                this.Data.DeleteProp("StdIn")
            if (ObjHasOwnProp(this.Data, "SaveNameArr"))
                this.Data.DeleteProp("SaveNameArr")
            if (ObjHasOwnProp(this.Data, "Encoding"))
                this.Data.DeleteProp("Encoding")
        } else if (this.Data.Mode == "等待+返回值") {
            if (ObjHasOwnProp(this.Data, "StdIn"))
                this.Data.DeleteProp("StdIn")
            this.Data.SaveNameArr := [this.ui.Query("SaveName1")]
            if (ObjHasOwnProp(this.Data, "Encoding"))
                this.Data.DeleteProp("Encoding")
        } else if (this.Data.Mode == "不等待+输入") {
            this.Data.StdIn := SmartEscapeVarText(TranslateBuiltinVarReferences(this.ui.Query("StdInCon")))
            if (ObjHasOwnProp(this.Data, "SaveNameArr"))
                this.Data.DeleteProp("SaveNameArr")
            enc := {}
            enc.In := this.ui.Query("EncIn")
            this.Data.Encoding := enc
        } else if (this.Data.Mode == "等待+输入输出") {
            this.Data.StdIn := SmartEscapeVarText(TranslateBuiltinVarReferences(this.ui.Query("StdInCon")))
            this.Data.SaveNameArr := [this.ui.Query("SaveName1"), this.ui.Query("SaveName2"), this.ui.Query("SaveName3")]
            enc := {}
            enc.In := this.ui.Query("EncIn")
            enc.Out := this.ui.Query("EncOut")
            enc.Err := this.ui.Query("EncErr")
            this.Data.Encoding := enc
        }
        SaveMacroCMDData(this.Data)
    }

    _SetVariableTarget(name) {
        this.ActiveEdit := name
        items := name == "PathTextCon" ? GetGuiVarArr("clipboard") : GetGuiVarArr("all")
        this._SetCombo("VariCombo", items, this.ui.Query("VariCombo"))
    }

    OnClickAddVarNameBtn(state := "", ctrl := "", event := "") {
        target := this._ActiveEditTarget()
        this.InsertIntoEdit(target, this.ui.Query("VariCombo"))
    }

    OnClickAddVarValueBtn(state := "", ctrl := "", event := "") {
        if (this.ui.Query("VariCombo") != "") {
            target := this._ActiveEditTarget()
            this.InsertIntoEdit(target, "{" this.ui.Query("VariCombo") "}")
        }
    }

    _ActiveEditTarget() {
        ; ActiveEdit 是控件名（PathTextCon / StdInCon / StdInEditCon），只读/不可见时回退 PathTextCon
        name := this.ActiveEdit
        if (name == "StdInEditCon")
            return "StdInEditCon"
        if (name == "StdInCon" && IsObject(this.ui) && this.ui.Query("StdInCon>Visibility") == "Visible")
            return "StdInCon"
        return "PathTextCon"
    }

    InsertIntoEdit(target, text) {
        if (target == "StdInEditCon") {
            if (IsObject(this.StdInEditGui) && !this._stdInClosed) {
                this.StdInEditGui.Update("StdInEditCon", "InsertText", text)
                this.OnStdInEditChange()
            }
            return
        }
        if (IsObject(this.ui)) {
            ; 可编辑下拉框的光标位于模板内的文本框。
            edit := target == "PathTextCon" ? "RunTargetHost>PART_EditableTextBox" : target
            this.ui.Update(edit, "InsertText", text)
        }
    }
}
