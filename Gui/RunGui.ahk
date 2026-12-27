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
        this._textEditTarget := "StdInCon"
        this._stdInText := ""
        this._stdInFile := ""
        this._StdInSrc := 0
        this._envVars := []
        this.EnvEditGui := ""
        this._envClosed := true
        this._envDraft := []
        this._advExpanded := false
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
        title := this.ParentTile GetLang("运行编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时弹性行量成 0，切换进阶/模式仍收/长高
        main.Rows(titleHeight, "*")

        ; === 标题栏：不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容：三段卡片布局；动态行 Auto（Collapsed 收 0）；* 吸余高，确定贴底 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        body.Rows("Auto", "Auto", "Auto", "Auto", "*", "44")

        ; 卡片1：备注 + 运行方式/窗口模式 + 目标
        topCard := body.Add("Border").Grid_Row(0).CornerRadius("8").Padding("14,8,14,8")
            .Background("{DynamicResource CardBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        topGrid := topCard.Add("Grid")
        topGrid.Rows("36", "Auto", "36", "Auto")
        topGrid.Cols(CmdEditorForm.PairColumns()*)

        ; 行0：备注
        CmdEditorForm.Label(topGrid, "备注").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        topGrid.Add("TextBox").Grid_Row(0).Grid_Column(1).Grid_ColumnSpan(4).Name("RemarkCon").Height(26).MinHeight(26).VerticalAlignment("Center")
            .Style("{StaticResource RmtSingleLineTextBox}")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行1：运行方式 + 窗口模式
        modeRow := topGrid.Add("Grid").Name("ModeRow").Height(36).MinHeight(36).Grid_Row(1).Grid_ColumnSpan(5)
        modeRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(modeRow, "运行方式").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        rm := modeRow.Add("ComboBox").Grid_Column(1).Name("RunModeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for m in [GetLang("普通模式"), GetLang("流重定向")]
            rm.Add("ComboBoxItem").Content(m)
        CmdEditorForm.Label(modeRow, "窗口模式").Grid_Column(3).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        opt := modeRow.Add("ComboBox").Grid_Column(4).Name("OptionCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for o in GetLangArr(["后台", "默认", "最小化", "最大化"])
            opt.Add("ComboBoxItem").Content(o)

        ; 行2：目标
        CmdEditorForm.Label(topGrid, "目标").Grid_Row(2).Grid_Column(0).Name("TargetLabel").ToolTip(GetLang("支持启动程序（如.exe、.bat）、打开文件（如.txt、.mp4）或网址等等") "`n" GetLang("倒计时结束时会强制关闭应用")).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        targetHost := topGrid.Add("Grid").Grid_Row(2).Grid_Column(1).Grid_ColumnSpan(4).Name("RunTargetHost")
        targetHost.Cols("*", "Auto", "Auto", "Auto")
        targetHost.Add("TextBox").Grid_Column(0).Name("PathTextCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.IconButton(targetHost, "BtnTargetEdit", 0xE70F, "文本构造").Grid_Column(1).Margin("8,0,0,0")
            .SetProp("AutomationProperties.Name", GetLang("文本构造"))
        CmdEditorForm.IconButton(targetHost, "BtnSelectFileMain", 0xE8E5, "选择文件").Grid_Column(2).Margin("8,0,0,0")
            .SetProp("AutomationProperties.Name", GetLang("选择文件"))
        targetHost.Add("ToggleButton").Grid_Column(3).Name("RunAsAdminCheck").Width("26").Height("26").MinHeight("26").Padding("0").Margin("8,0,0,0").Cursor("Hand")
            .VerticalAlignment("Center").HorizontalAlignment("Center")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xEA18))
            .ToolTip(GetLang("以管理员权限运行"))
            .SetProp("AutomationProperties.Name", GetLang("管理员运行"))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")

        ; 行3：返回值（与运行方式同宽对齐）
        sn1 := topGrid.Add("Grid").Name("SaveName1Row").Height(36).MinHeight(36).Grid_Row(3).Grid_ColumnSpan(5)
        sn1.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(sn1, "返回值").Name("SaveNameTip1").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn1.Add("ComboBox").Name("SaveName1").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 更多折叠开关
        body.Add("Button").Name("BtnToggleMore").Grid_Row(1).HorizontalAlignment("Left").Margin("2,8,0,6")
            .Background("Transparent").BorderThickness("0").Padding("2,2,6,2").Cursor("Hand")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
            .Content(Chr(0x25B8) " " GetLang("更多"))

        ; 卡片2（可折叠）：工作目录 + 环境变量
        advCard := body.Add("Border").Name("AdvancedPanel").Grid_Row(2).CornerRadius("8").Padding("14,8,14,8").Margin("0,0,0,8")
            .Background("{DynamicResource CardBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Visibility("Collapsed")
        advPanel := advCard.Add("Grid")
        advPanel.Rows("36", "36")
        advPanel.Cols(CmdEditorForm.LabelWidth(), "*", "Auto")
        CmdEditorForm.Label(advPanel, "工作目录").Grid_Row(0).Grid_Column(0).Name("WorkingDirLabel").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        advPanel.Add("TextBox").Grid_Row(0).Grid_Column(1).Name("WorkingDirCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.IconButton(advPanel, "BtnSelectWorkDir", 0xE8B7, "选择文件夹").Grid_Row(0).Grid_Column(2).Margin("8,0,0,0")
            .SetProp("AutomationProperties.Name", GetLang("选择文件夹"))
        CmdEditorForm.Label(advPanel, "环境变量").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        advPanel.Add("TextBox").Grid_Row(1).Grid_Column(1).Name("EnvSummaryText").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26)
            .IsReadOnly("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.IconButton(advPanel, "BtnEnvEdit", 0xE70F, "编辑").Grid_Row(1).Grid_Column(2).Margin("8,0,0,0")
            .SetProp("AutomationProperties.Name", GetLang("编辑"))

        ; 卡片3：stdout + stderr + stdin
        ioCard := body.Add("Border").Name("IoCard").Grid_Row(3).CornerRadius("8").Padding("14,8,14,10").Margin("0,2,0,0")
            .Background("{DynamicResource CardBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        ioGrid := ioCard.Add("Grid")
        ioGrid.Rows("Auto", "Auto", "Auto")

        ; stdout + 编码（右侧编码列统一宽度对齐）
        sn2 := ioGrid.Add("Grid").Name("SaveName2Row").Height(36).MinHeight(36).Grid_Row(0)
        sn2.Cols(CmdEditorForm.LabelWidth(), "*", "Auto", "104")
        CmdEditorForm.Label(sn2, "stdout").Name("SaveNameTip2").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn2.Add("ComboBox").Name("SaveName2").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.Label(sn2, "编码").Name("EncOutTip").Grid_Column(2).Width("Auto").Margin("12,0,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn2.Add("ComboBox").Name("EncOut").Grid_Column(3).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; stderr + 编码（右侧编码列统一宽度对齐）
        sn3 := ioGrid.Add("Grid").Name("SaveName3Row").Height(36).MinHeight(36).Grid_Row(1)
        sn3.Cols(CmdEditorForm.LabelWidth(), "*", "Auto", "104")
        CmdEditorForm.Label(sn3, "stderr").Name("SaveNameTip3").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn3.Add("ComboBox").Name("SaveName3").Grid_Column(1).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.Label(sn3, "编码").Name("EncErrTip").Grid_Column(2).Width("Auto").Margin("12,0,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sn3.Add("ComboBox").Name("EncErr").Grid_Column(3).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; stdin + 编码 + 输入来源（右侧编码列统一宽度对齐，输入来源置于编码下方）
        stdRow := ioGrid.Add("Grid").Name("StdInRow").Grid_Row(2).Margin("0,4,0,0")
        stdRow.Rows("Auto", "Auto")
        stdRow.Cols(CmdEditorForm.LabelWidth(), "*", "Auto", "104")
        CmdEditorForm.Label(stdRow, "stdin").Grid_Row(0).Grid_RowSpan(2).Grid_Column(0).VerticalAlignment("Top").Margin("0,6,0,0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        stdHost := stdRow.Add("Grid").Grid_Row(0).Grid_RowSpan(2).Grid_Column(1)
        stdHost.Rows("Auto", "Auto")
        stdHost.Cols("*", "Auto")
        stdHost.Add("TextBox").Grid_Row(0).Grid_RowSpan(2).Grid_Column(0).Name("StdInCon").AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("56").MaxHeight("60")
            .VerticalContentAlignment("Top").FontSize(CmdEditorForm.FontSize()).Padding("4,3,4,3")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        CmdEditorForm.IconButton(stdHost, "BtnStdInEdit", 0xE70F, "编辑").Grid_Row(0).Grid_Column(1).Margin("6,0,0,0").VerticalAlignment("Top")
            .SetProp("AutomationProperties.Name", GetLang("编辑"))
        CmdEditorForm.IconButton(stdHost, "BtnSelectStdInFile", 0xE8E5, "选择文件").Grid_Row(1).Grid_Column(1).Margin("6,4,0,0").VerticalAlignment("Top")
            .SetProp("AutomationProperties.Name", GetLang("选择文件"))
        CmdEditorForm.Label(stdRow, "编码").Name("EncInTip").Grid_Row(0).Grid_Column(2).Width("Auto").Margin("12,0,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        stdRow.Add("ComboBox").Name("EncIn").Grid_Row(0).Grid_Column(3).Height(26).MinHeight(26).VerticalAlignment("Center").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        CmdEditorForm.Label(stdRow, "来源").Name("StdInSrcTip").Grid_Row(1).Grid_Column(2).Width("Auto").Margin("12,4,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        smCombo := stdRow.Add("ComboBox").Name("StdInSrcCombo").Grid_Row(1).Grid_Column(3).Height(26).MinHeight(26).Margin("0,4,0,0").VerticalAlignment("Top")
            .ToolTip(GetLang("输入来源"))
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for s in GetLangArr(["文本", "文件"])
            smCombo.Add("ComboBoxItem").Content(s)

        ; 行4 吸收余高，行5为确定按钮。
        btnRow := body.Add("StackPanel").Grid_Row(5).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 140))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/运行", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("RunModeCombo", "SelectionChanged", ObjBindMethod(this, "OnModeChange"))
        this.ui.OnEvent("StdInSrcCombo", "SelectionChanged", ObjBindMethod(this, "OnStdInSrcChange"))
        this.ui.OnEvent("BtnSelectStdInFile", "Click", ObjBindMethod(this, "OnClickSelectStdInFile"))
        this.ui.OnEvent("BtnEnvEdit", "Click", ObjBindMethod(this, "OpenEnvEditor"))
        this.ui.OnEvent("SaveName1", "DropDownOpened", (*) => this._FilterMainVarCombo("SaveName1"))
        this.ui.OnEvent("SaveName2", "DropDownOpened", (*) => this._FilterMainVarCombo("SaveName2"))
        this.ui.OnEvent("SaveName3", "DropDownOpened", (*) => this._FilterMainVarCombo("SaveName3"))
        this.ui.OnEvent("PathTextCon", "GotKeyboardFocus", (*) => this._SetVariableTarget("PathTextCon"))
        this.ui.OnEvent("StdInCon", "GotKeyboardFocus", (*) => this._SetVariableTarget("StdInCon"))
        this.ui.OnEvent("BtnSelectFileMain", "Click", ObjBindMethod(this, "OnClickFileSelectBtn"))
        this.ui.OnEvent("BtnSelectWorkDir", "Click", ObjBindMethod(this, "OnClickSelectWorkDir"))
        this.ui.OnEvent("BtnToggleMore", "Click", ObjBindMethod(this, "OnToggleMore"))
        this.ui.OnEvent("WorkingDirCon", "GotKeyboardFocus", (*) => this._SetVariableTarget("WorkingDirCon"))
        this.ui.OnEvent("BtnTargetEdit", "Click", (*) => this.OpenTextEditor("PathTextCon"))
        this.ui.OnEvent("BtnStdInEdit", "Click", (*) => this.OpenTextEditor("StdInCon"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this.ToggleFunc(true)
    }

    _CloseStdInEditor() {
        if (IsObject(this.StdInEditGui) && !this._stdInClosed) {
            try this.StdInEditGui.Update("Window", "Close", "")
            this.StdInEditGui := ""
            this._stdInClosed := true
        }
    }

    _CloseEnvEditor() {
        if (IsObject(this.EnvEditGui) && !this._envClosed) {
            try this.EnvEditGui.Update("Window", "Close", "")
            this.EnvEditGui := ""
            this._envClosed := true
        }
    }

    OnWindowClosing(state, ctrl, event) {
        this.ToggleFunc(false)
        this._CloseStdInEditor()
        this._CloseEnvEditor()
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
        this._CloseEnvEditor()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    _FilterMainVarCombo(comboName) {
        if (!IsObject(this.ui) || this._closed)
            return
        typed := this.ui.Query(comboName)
        items := GetGuiVarArr()
        updates := [{ControlName: comboName, PropertyName: "ClearItems", Value: ""}]
        for name in items {
            if (name == "")
                continue
            if (typed == "" || InStr(name, typed) > 0)
                updates.Push({ControlName: comboName, PropertyName: "AddItem", Value: name})
        }
        this.ui.BatchUpdate(updates)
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
        this.ui.Update("WorkingDirCon", "Text", ObjHasOwnProp(this.Data, "WorkingDir") ? UnescapeVarText(this.Data.WorkingDir) : "")

        this.ActiveEdit := "PathTextCon"

        modeIdx := CmdEnumIndex(this.Data.Mode, CmdEnumRunModeNames())
        this.ui.Update("RunModeCombo", "SelectedIndex", (modeIdx >= 2) ? "1" : "0")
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
                saveText := ""
            this._SetCombo("SaveName" A_Index, GetGuiVarArr(), saveText)
        }
        this._StdInSrc := (ObjHasOwnProp(this.Data, "StdInSrc") && this.Data.StdInSrc = "file") ? 1 : 0
        if (this._StdInSrc == 1) {
            this._stdInFile := ObjHasOwnProp(this.Data, "StdIn") ? UnescapeVarText(this.Data.StdIn) : ""
            this._stdInText := ""
            this.ui.Update("StdInCon", "Text", this._stdInFile)
        } else {
            this._stdInFile := ""
            this._stdInText := ObjHasOwnProp(this.Data, "StdIn") ? UnescapeVarText(this.Data.StdIn) : ""
            this.ui.Update("StdInCon", "Text", this._stdInText)
        }
        this.ui.Update("StdInSrcCombo", "SelectedIndex", String(this._StdInSrc))
        this.ui.Update("RunAsAdminCheck", "IsChecked", (ObjHasOwnProp(this.Data, "RunAsAdmin") && this.Data.RunAsAdmin) ? "True" : "False")
        this._envVars := []
        if (ObjHasOwnProp(this.Data, "EnvVars") && IsObject(this.Data.EnvVars)) {
            for ev in this.Data.EnvVars {
                if (IsObject(ev) && ev.HasOwnProp("Key"))
                    this._envVars.Push({
                        Key: String(ev.Key),
                        Value: ev.HasOwnProp("Value") ? String(ev.Value) : "",
                        Mode: ev.HasOwnProp("Mode") ? String(ev.Mode) : "overwrite",
                        Mask: ev.HasOwnProp("Mask") ? !!ev.Mask : false
                    })
            }
        }
        this._RefreshEnvSummary()
        wdText := ObjHasOwnProp(this.Data, "WorkingDir") ? Trim(String(this.Data.WorkingDir)) : ""
        this._advExpanded := (wdText != "" || this._envVars.Length > 0)
        this._ApplyMoreExpanded()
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

    OnModeChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        isIO := (this._SelIndex("RunModeCombo") == 1)
        this._Vis("SaveName1Row", true)
        this._Vis("IoCard", isIO)
        this._Vis("SaveName2Row", isIO)
        this._Vis("SaveName3Row", isIO)
        this._Vis("StdInRow", isIO)
        this._Vis("RunAsAdminCheck", !isIO)
        if (isIO)
            this.ui.Update("RunAsAdminCheck", "IsChecked", "False")
        this.OnStdInSrcChange()
        this._FitToContent()
    }

    OnStdInSrcChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        newMode := this._SelIndex("StdInSrcCombo")
        if (newMode != this._StdInSrc) {
            curVal := this.ui.Query("StdInCon")
            if (this._StdInSrc == 1)
                this._stdInFile := curVal
            else
                this._stdInText := curVal
            this._StdInSrc := newMode
            this.ui.Update("StdInCon", "Text", (newMode == 1) ? this._stdInFile : this._stdInText)
        }
        isFile := (newMode == 1)
        this._Vis("BtnSelectStdInFile", isFile)
    }

    OnClickSelectStdInFile(state := "", ctrl := "", event := "") {
        fileString := FileSelect("S1", "", GetLang("选择文件"))
        if (fileString != "" && IsObject(this.ui)) {
            this._stdInFile := fileString
            this.ui.Update("StdInCon", "Text", fileString)
        }
    }

    OnToggleMore(state := "", ctrl := "", event := "") {
        this._advExpanded := !this._advExpanded
        this._ApplyMoreExpanded()
        this._FitToContent()
    }

    _ApplyMoreExpanded() {
        if (!IsObject(this.ui) || this._closed)
            return
        this.ui.Update("AdvancedPanel", "Visibility", this._advExpanded ? "Visible" : "Collapsed")
        this.ui.Update("BtnToggleMore", "Content", (this._advExpanded ? Chr(0x25BE) : Chr(0x25B8)) " " GetLang("更多"))
    }

    OnClickSelectWorkDir(state := "", ctrl := "", event := "") {
        dirString := DirSelect("", 0, GetLang("选择文件夹"))
        if (dirString != "" && IsObject(this.ui)) {
            this.ui.Update("WorkingDirCon", "Text", dirString)
        }
    }

    _RefreshEnvSummary() {
        if (!IsObject(this.ui) || this._closed)
            return
        summary := ""
        for idx, item in this._envVars {
            if (idx > 1)
                summary .= ", "
            summary .= item.Key
        }
        this.ui.Update("EnvSummaryText", "Text", summary)
    }

    OpenEnvEditor(state := "", ctrl := "", event := "") {
        this._envDraft := []
        for ev in this._envVars {
            this._envDraft.Push({Key: ev.Key, Value: ev.Value, Mode: ev.Mode, Mask: ev.Mask})
        }
        if (!IsObject(this.EnvEditGui) || this._envClosed) {
            this.AddEnvEditorGui()
        }
        this._RefreshEnvList()
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        if (!XamlWin.Open(this.EnvEditGui, "", owner))
            this._envClosed := true
    }

    AddEnvEditorGui() {
        global MySoftData
        this._CloseEnvEditor()
        this._envClosed := false
        title := this.ParentTile GetLang("环境变量")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("12,10,12,10").ClipToBounds("False")
        body.Rows("Auto", "*", "44")

        inputRow := body.Add("Grid").Grid_Row(0).Margin("0,0,0,6")
        inputRow.Cols("1.1*", "6", "1.4*", "6", "76", "6", "Auto", "6", "Auto", "6", "Auto")
        inputRow.Add("TextBox").Grid_Column(0).Name("EnvKeyCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).ToolTip(GetLang("变量名"))
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        inputRow.Add("TextBox").Grid_Column(2).Name("EnvValCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).ToolTip(GetLang("变量值"))
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        em := inputRow.Add("ComboBox").Grid_Column(4).Name("EnvModeCombo").Height(26).MinHeight(26).VerticalAlignment("Center").SelectedIndex("0")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for m in GetLangArr(["覆盖", "追加", "继承"])
            em.Add("ComboBoxItem").Content(m)
        inputRow.Add("ToggleButton").Grid_Column(6).Name("EnvMaskCheck").Width("26").Height("26").MinHeight("26").Padding("0").Cursor("Hand")
            .VerticalAlignment("Center").HorizontalAlignment("Center")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xED1A))
            .ToolTip(GetLang("在列表和日志中隐藏敏感值"))
            .SetProp("AutomationProperties.Name", GetLang("隐藏值"))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.IconButton(inputRow, "BtnEnvAdd", 0xE710, "添加").Grid_Column(8)
            .SetProp("AutomationProperties.Name", GetLang("添加"))
        CmdEditorForm.IconButton(inputRow, "BtnEnvDel", 0xE74D, "删除").Grid_Column(10)
            .SetProp("AutomationProperties.Name", GetLang("删除"))

        body.Add("ListBox").Grid_Row(1).Name("EnvListBox").MinHeight("140")
            .FontSize(CmdEditorForm.FontSize()).Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnEnvOk")
        CmdEditorForm.TextButton(btnRow, "BtnEnvCancel", "取消").Margin("10,0,0,0")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        this.EnvEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", owner)
        CmdEditorForm.ApplyWindowSize(this.EnvEditGui, title, 600, owner, Map("Height", 320, "MinHeight", 240))
        this.EnvEditGui.xaml := StrReplace(this.EnvEditGui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.EnvEditGui.xaml := StrReplace(this.EnvEditGui.xaml, '%resources%', '')

        this.EnvEditGui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnEnvWindowClosing"))
        this.EnvEditGui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnEnvWindowLoad"))
        this.EnvEditGui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClickEnvCancel"))
        this.EnvEditGui.OnEvent("BtnEnvAdd", "Click", ObjBindMethod(this, "OnClickEnvAdd"))
        this.EnvEditGui.OnEvent("BtnEnvDel", "Click", ObjBindMethod(this, "OnClickEnvDel"))
        this.EnvEditGui.OnEvent("BtnEnvOk", "Click", ObjBindMethod(this, "OnClickEnvOk"))
        this.EnvEditGui.OnEvent("BtnEnvCancel", "Click", ObjBindMethod(this, "OnClickEnvCancel"))
    }

    OnEnvWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.EnvEditGui)
    }

    OnEnvWindowClosing(state, ctrl, event) {
        this._envClosed := true
        this.EnvEditGui := ""
    }

    _RefreshEnvList() {
        if (!IsObject(this.EnvEditGui) || this._envClosed)
            return
        updates := [{ControlName: "EnvListBox", PropertyName: "ClearItems", Value: ""}]
        modeLabels := Map("overwrite", GetLang("覆盖"), "append", GetLang("追加"), "inherit", GetLang("继承"))
        for ev in this._envDraft {
            dispVal := ev.Mask ? "***" : ev.Value
            modeTxt := modeLabels.Has(ev.Mode) ? modeLabels[ev.Mode] : ev.Mode
            updates.Push({ControlName: "EnvListBox", PropertyName: "AddItem", Value: ev.Key "=" dispVal " [" modeTxt "]"})
        }
        this.EnvEditGui.BatchUpdate(updates)
    }

    OnClickEnvAdd(state := "", ctrl := "", event := "") {
        if (!IsObject(this.EnvEditGui) || this._envClosed)
            return
        k := Trim(this.EnvEditGui.Query("EnvKeyCon"))
        if (k == "")
            return
        v := this.EnvEditGui.Query("EnvValCon")
        mIdxRaw := this.EnvEditGui.Query("EnvModeCombo>SelectedIndex")
        mIdx := IsNumber(mIdxRaw) ? Integer(mIdxRaw) : 0
        mode := (mIdx == 1) ? "append" : (mIdx == 2) ? "inherit" : "overwrite"
        mask := (this.EnvEditGui.Query("EnvMaskCheck>IsChecked") == "True")
        this._envDraft.Push({Key: k, Value: v, Mode: mode, Mask: mask})
        this.EnvEditGui.Update("EnvKeyCon", "Text", "")
        this.EnvEditGui.Update("EnvValCon", "Text", "")
        this._RefreshEnvList()
    }

    OnClickEnvDel(state := "", ctrl := "", event := "") {
        if (!IsObject(this.EnvEditGui) || this._envClosed)
            return
        idxRaw := this.EnvEditGui.Query("EnvListBox>SelectedIndex")
        idx := IsNumber(idxRaw) ? Integer(idxRaw) : -1
        if (idx >= 0 && idx < this._envDraft.Length) {
            this._envDraft.RemoveAt(idx + 1)
            this._RefreshEnvList()
        }
    }

    OnClickEnvOk(state := "", ctrl := "", event := "") {
        this._envVars := this._envDraft
        this._envDraft := []
        this._RefreshEnvSummary()
        this._CloseEnvEditor()
    }

    OnClickEnvCancel(state := "", ctrl := "", event := "") {
        this._envDraft := []
        this._CloseEnvEditor()
    }

    _ResolveRunMode() {
        grp := this._SelIndex("RunModeCombo")
        sn1 := Trim(this.ui.Query("SaveName1"))
        sn2 := Trim(this.ui.Query("SaveName2"))
        sn3 := Trim(this.ui.Query("SaveName3"))
        if (grp == 0)
            return (sn1 != "") ? "等待+返回值" : "不等待"
        return (sn1 != "" || sn2 != "" || sn3 != "") ? "等待+输入输出" : "不等待+输入"
    }

    _FitToContent() {
        if (IsObject(this.ui) && this.Hwnd())
            try this.ui.Update("Window", "SizeToContent", "Height")
    }

    _ReplaceFirstSegment(text, replacement) {
        trimmed := LTrim(text)
        if (trimmed == "")
            return replacement
        if (SubStr(trimmed, 1, 1) == '"') {
            endQuote := InStr(trimmed, '"', , 2)
            if (endQuote > 0)
                return replacement SubStr(trimmed, endQuote + 1)
            return replacement
        }
        sp := InStr(trimmed, " ")
        if (sp > 0)
            return replacement SubStr(trimmed, sp)
        return replacement
    }

    OnClickFileSelectBtn(state := "", ctrl := "", event := "") {
        fileString := FileSelect("S1", "", GetLang("选择要运行的文件"))
        if (fileString == "")
            return
        quoted := '"' fileString '"'
        curText := IsObject(this.ui) ? this.ui.Query("PathTextCon") : ""
        newText := this._ReplaceFirstSegment(curText, quoted)
        if (IsObject(this.StdInEditGui) && !this._stdInClosed && this._textEditTarget == "PathTextCon") {
            this.StdInEditGui.Update("StdInEditCon", "Text", newText)
        }
        if (IsObject(this.ui))
            this.ui.Update("PathTextCon", "Text", newText)
    }

    OpenTextEditor(targetCtrl := "StdInCon") {
        this._textEditTarget := targetCtrl
        if (!IsObject(this.StdInEditGui) || this._stdInClosed) {
            this.AddStdInEditorGui()
        }
        this._FillStdInEditNameCombo()

        curText := IsObject(this.ui) ? this.ui.Query(targetCtrl) : ""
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
        body.Rows("*", "Auto", "6", "32", "48")

        ; 行0：内容框
        body.Add("TextBox").Grid_Row(0).Name("StdInEditCon").AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .VerticalAlignment("Stretch").VerticalContentAlignment("Top").Padding("2,3").FontSize(CmdEditorForm.FontSize())
            .MinHeight("180")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        ; 行1：输入 { 变量时的即时提示列表（无匹配时收起）
        body.Add("ListBox").Grid_Row(1).Name("StdInVarSuggestList").Visibility("Collapsed")
            .Margin("0,4,0,0").MaxHeight("110").FontSize(CmdEditorForm.FontSize())
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行3：变量数组 + 变量/数组 + 名称 + 追加名 + 追加值
        row1 := body.Add("Grid").Grid_Row(3).VerticalAlignment("Center")
        row1.Cols(CmdEditorForm.LabelWidth(), "90", "8", "*", "8", "78", "8", "78")
        CmdEditorForm.Label(row1, "变量数组").Grid_Column(0).ToolTip(GetLang("追加名插入名称，追加值在执行时取值。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        vt := row1.Add("ComboBox").Grid_Column(1).Name("StdInEditVarTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center").SelectedIndex("0")
        vt.Add("ComboBoxItem").Content(GetLang("变量"))
        vt.Add("ComboBoxItem").Content(GetLang("数组"))
        row1.Add("ComboBox").Grid_Column(3).Name("StdInEditVariCombo").Height(26).MinHeight(26).VerticalAlignment("Center").HorizontalAlignment("Stretch").IsEditable("True").IsTextSearchEnabled("False").StaysOpenOnEdit("True").MaxDropDownHeight(260)
        CmdEditorForm.TextButton(row1, "BtnStdInAddName", "追加名").Grid_Column(5)
        CmdEditorForm.TextButton(row1, "BtnStdInAddValue", "追加值").Grid_Column(7)

        ; 行4：确定
        btnRow := body.Add("StackPanel").Grid_Row(4).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnStdInOk")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        this.StdInEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", owner)
        CmdEditorForm.ApplyWindowSize(this.StdInEditGui, title, 760, owner)
        this.StdInEditGui.xaml := StrReplace(this.StdInEditGui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.StdInEditGui.xaml := StrReplace(this.StdInEditGui.xaml, '%resources%', '')

        ; === 事件 ===
        this.StdInEditGui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnStdInWindowClosing"))
        this.StdInEditGui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnStdInWindowLoad"))
        this.StdInEditGui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClickStdInEditorClose"))
        this.StdInEditGui.OnEvent("StdInEditVarTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnStdInEditVarTypeChange"))
        this.StdInEditGui.OnEvent("StdInEditVariCombo", "DropDownOpened", ObjBindMethod(this, "OnStdInEditVariDropDown"))
        this.StdInEditGui.OnEvent("BtnStdInAddName", "Click", ObjBindMethod(this, "OnClickStdInEditorAddVarNameBtn"))
        this.StdInEditGui.OnEvent("BtnStdInAddValue", "Click", ObjBindMethod(this, "OnClickStdInEditorAddVarValueBtn"))
        this.StdInEditGui.OnEvent("StdInEditCon", "TextChanged", ObjBindMethod(this, "OnStdInEditChange"))
        this.StdInEditGui.OnEvent("StdInEditCon", "GotKeyboardFocus", (*) => this.ActiveEdit := "StdInEditCon")
        this.StdInEditGui.OnEvent("StdInVarSuggestList", "SelectionChanged", ObjBindMethod(this, "OnStdInVarSuggestSelect"))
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
            this.ui.Update(this._textEditTarget, "Text", val)
            this._UpdateVarSuggest(val)
        }
    }

    _UpdateVarSuggest(val) {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        if (!RegExMatch(val, "\{([^{}\s]*)$", &m)) {
            this.StdInEditGui.Update("StdInVarSuggestList", "Visibility", "Collapsed")
            return
        }
        prefix := m[1]
        isArr := (SubStr(prefix, 1, 1) == "ε")
        search := isArr ? SubStr(prefix, 2) : prefix
        candidates := []
        src := isArr ? GetArrayVariableNames() : GetGuiVarArr()
        for item in src {
            if (item == "")
                continue
            if (search == "" || InStr(item, search) > 0)
                candidates.Push(item)
            if (candidates.Length >= 20)
                break
        }
        if (candidates.Length == 0) {
            this.StdInEditGui.Update("StdInVarSuggestList", "Visibility", "Collapsed")
            return
        }
        batch := [{ControlName: "StdInVarSuggestList", PropertyName: "ClearItems", Value: ""}]
        for name in candidates
            batch.Push({ControlName: "StdInVarSuggestList", PropertyName: "AddItem", Value: name})
        batch.Push({ControlName: "StdInVarSuggestList", PropertyName: "Visibility", Value: "Visible"})
        this.StdInEditGui.BatchUpdate(batch)
    }

    OnStdInVarSuggestSelect(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        picked := this.StdInEditGui.Query("StdInVarSuggestList>SelectedItem")
        if (picked == "")
            return
        cur := this.StdInEditGui.Query("StdInEditCon")
        if (RegExMatch(cur, "\{([^{}\s]*)$", &m)) {
            arrMark := (SubStr(m[1], 1, 1) == "ε") ? "ε" : ""
            newText := SubStr(cur, 1, m.Pos - 1) "{" arrMark picked "}"
            this.StdInEditGui.Update("StdInEditCon", "Text", newText)
            this.ui.Update(this._textEditTarget, "Text", newText)
        }
        this.StdInEditGui.Update("StdInVarSuggestList", "Visibility", "Collapsed")
    }

    _FillStdInEditNameCombo() {
        if (this._stdInClosed || !IsObject(this.StdInEditGui))
            return
        typeKey := "StdInEditVarTypeCombo>SelectedIndex"
        state := this.StdInEditGui.Query(typeKey, "StdInEditVariCombo")
        isArray := state.Get(typeKey, "") == "1"
        items := isArray ? GetArrayVariableNames() : VariableInputItems("all")
        currentName := VariableSelectionName(state.Get("StdInEditVariCombo", ""))
        updates := [{ControlName: "StdInEditVariCombo", PropertyName: "ClearItems", Value: ""}]
        selectedIndex := 0
        itemCount := 0
        for name in items {
            clean := Trim(name, " {}ε")
            if (clean == "")
                continue
            if (clean == currentName)
                selectedIndex := itemCount
            updates.Push({ControlName: "StdInEditVariCombo", PropertyName: "AddItem", Value: clean})
            itemCount++
        }
        if (itemCount > 0)
            updates.Push({ControlName: "StdInEditVariCombo", PropertyName: "SelectedIndex", Value: String(selectedIndex)})
        this.StdInEditGui.BatchUpdate(updates)
    }

    OnStdInEditVarTypeChange(state := "", ctrl := "", event := "") {
        this._FillStdInEditNameCombo()
    }

    OnStdInEditVariDropDown(state := "", ctrl := "", event := "") {
        if (this._stdInClosed || !IsObject(this.StdInEditGui))
            return
        typeKey := "StdInEditVarTypeCombo>SelectedIndex"
        q := this.StdInEditGui.Query(typeKey, "StdInEditVariCombo")
        typed := q.Get("StdInEditVariCombo", "")
        isArray := q.Get(typeKey, "") == "1"
        items := isArray ? GetArrayVariableNames() : VariableInputItems("all")
        updates := [{ControlName: "StdInEditVariCombo", PropertyName: "ClearItems", Value: ""}]
        for name in items {
            clean := Trim(name, " {}ε")
            if (clean == "")
                continue
            if (typed == "" || InStr(clean, typed) > 0)
                updates.Push({ControlName: "StdInEditVariCombo", PropertyName: "AddItem", Value: clean})
        }
        this.StdInEditGui.BatchUpdate(updates)
    }

    OnClickStdInEditorAddVarNameBtn(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        varName := VariableSelectionName(this.StdInEditGui.Query("StdInEditVariCombo"))
        if (varName != "") {
            this.StdInEditGui.Update("StdInEditCon", "InsertText", varName)
            this.OnStdInEditChange()
        }
    }

    OnClickStdInEditorAddVarValueBtn(state := "", ctrl := "", event := "") {
        if (!IsObject(this.StdInEditGui) || this._stdInClosed)
            return
        varName := VariableSelectionName(this.StdInEditGui.Query("StdInEditVariCombo"))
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
        mode := this._ResolveRunMode()
        ; ----- 编码提示（仅当模式为“不等待+输入”时）-----
        if (mode == "不等待+输入") {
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
        mode := this._ResolveRunMode()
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
        wd := Trim(this.ui.Query("WorkingDirCon"))
        if (wd != "")
            this.Data.WorkingDir := SmartEscapeVarText(TranslateBuiltinVarReferences(wd))
        else if (this.Data.HasOwnProp("WorkingDir"))
            this.Data.DeleteProp("WorkingDir")
        this.Data.Mode := this._ResolveRunMode()
        this.Data.Option := CmdEnumFromIndex(this._SelIndex("OptionCombo"), CmdEnumRunOptionNames())
        isFile := (this._SelIndex("StdInSrcCombo") == 1)
        curStdIn := this.ui.Query("StdInCon")
        this.Data.StdInSrc := isFile ? "file" : "text"
        this.Data.RunAsAdmin := this.ui.Query("RunAsAdminCheck>IsChecked") == "True"
        this.Data.EnvVars := this._envVars

        if (this.Data.Mode == "等待+返回值") {
            this.Data.SaveNameArr := [this.ui.Query("SaveName1")]
        } else if (this.Data.Mode == "不等待+输入") {
            this.Data.StdIn := SmartEscapeVarText(TranslateBuiltinVarReferences(curStdIn))
            enc := {}
            enc.In := this.ui.Query("EncIn")
            this.Data.Encoding := enc
        } else if (this.Data.Mode == "等待+输入输出") {
            this.Data.StdIn := SmartEscapeVarText(TranslateBuiltinVarReferences(curStdIn))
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
        items := name == "PathTextCon" ? GetGuiVarReferences("clipboard") : GetGuiVarReferences("all")
        this._SetCombo("VariCombo", items, this.ui.Query("VariCombo"))
    }

    OnClickAddVarNameBtn(state := "", ctrl := "", event := "") {
        target := this._ActiveEditTarget()
        this.InsertIntoEdit(target, VariableSelectionName(this.ui.Query("VariCombo")))
    }

    OnClickAddVarValueBtn(state := "", ctrl := "", event := "") {
        if (this.ui.Query("VariCombo") != "") {
            target := this._ActiveEditTarget()
            this.InsertIntoEdit(target, "{" VariableSelectionName(this.ui.Query("VariCombo")) "}")
        }
    }

    _ActiveEditTarget() {
        ; ActiveEdit 是控件名（PathTextCon / StdInCon / StdInEditCon），只读/不可见时回退 PathTextCon
        name := this.ActiveEdit
        if (name == "StdInEditCon")
            return "StdInEditCon"
        if (name == "WorkingDirCon")
            return "WorkingDirCon"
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
        if (IsObject(this.ui))
            this.ui.Update(target, "InsertText", text)
    }
}
