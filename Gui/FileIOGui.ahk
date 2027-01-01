#Requires AutoHotkey v2.0

; =====================================================================
; 文件管理与 Excel 编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class FileIOGui {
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
        this._syncing := false
        this.Data := ""
        this.SerialStr := ""
        this.ContentEditGui := ""
        this._contentEditClosed := true
        this.CmdKey := "文件读写"
        this.categories := ["文本读写", FileManagerCommand.Categories*]
        this.OperModeMap := Map(GetLang("目标标记"), GetLangArr(ExcelMark.Ranges))
        for operation, modes in FileManagerCommand.ReadWriteModes
            this.OperModeMap[GetLang(operation)] := GetLangArr(modes)
        this.OperModeMap[GetLang("读取文本文件")] := this.OperModeMap[GetLang("读取文件")]
        this.OperModeMap[GetLang("写入文本文件")] := this.OperModeMap[GetLang("写入文件")]
    }

    ShowGui(cmd) {
        global MySoftData
        this._ApplyCmdKeyFromCmd(cmd)
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._syncing := true
        this._batching := true
        try {
            this.Init(cmd)
            this.RefreshConVisable()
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
        CmdEditorForm.NormalizeComboItem(&propertyName, &value)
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
        title := this.ParentTile GetLang(this.CmdKey == "Excel" ? "Excel编辑器" : "文件读写编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时弹性行量成 0，切换读写模式仍收/长高
        main.Rows(titleHeight, "*")

        ; === 标题栏：不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容：Excel/区域/写入行 Auto（Collapsed 收 0）；* 吸余高，确定贴底 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        excel := this.CmdKey == "Excel"
        body.Rows("36", excel ? "Auto" : "36", "36", "Auto", "Auto", "Auto", "Auto", "Auto", "*", "44")
        body.Cols(CmdEditorForm.PairColumns()*)

        if (!excel) {
            CmdEditorForm.Label(body, "类别").Grid_Row(0).Grid_Column(0)
            body.Add("ComboBox").Name("CategoryCombo").Grid_Row(0).Grid_Column(1).Height(26).VerticalAlignment("Center")
            body.Add("ComboBox").Name("ActionCombo").Grid_Row(1).Grid_Column(1).Height(26).VerticalAlignment("Center").Visibility("Collapsed")
            extRow := body.Add("Grid").Name("ExtensionRow").Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
            extRow.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(extRow, "文件后缀").Grid_Column(0)
            extRow.Add("ComboBox").Name("ExtensionCombo").Grid_Column(1).Height(26).VerticalAlignment("Center")
                .ToolTip(GetLang("选择后缀会补全或替换原后缀。创建 Office 文件需安装对应应用。"))
            scope := body.Add("Grid").Name("ScopeRow").Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
            scope.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(scope, "查找范围").Grid_Column(0)
            scope.Add("ComboBox").Name("ScopeCombo").Grid_Column(1).Height(26).VerticalAlignment("Center")
            conflict := body.Add("Grid").Name("ConflictRow").Grid_Row(4).Grid_ColumnSpan(2).Height(36).Visibility("Collapsed")
            conflict.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(conflict, "重名处理").Grid_Column(0)
            conflict.Add("ComboBox").Name("ConflictCombo").Grid_Column(1).Height(26).VerticalAlignment("Center")
                .ToolTip(GetLang("默认由 Windows 询问。弹窗使用 RMT，可选择覆盖、跳过或自动重命名。"))
            dest := body.Add("Grid").Name("TargetRow").Grid_Row(3).Grid_ColumnSpan(5).Height(36).Visibility("Collapsed")
            dest.Cols(CmdEditorForm.LabelWidth(), "*", "Auto")
            CmdEditorForm.Label(dest, "目标路径").Name("FileTargetLabel").Grid_Column(0)
            dest.Add("ComboBox").Name("TargetCombo").Grid_Column(1).IsEditable("True").Height(26).VerticalAlignment("Center")
            this._PathButton(dest, 2, "BtnSaveTarget", 0xE74E, "保存文件")
            this._PathButton(dest, 2, "BtnTargetFolder", 0xE8B7, "选择上级目录")
        }
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(3).VerticalAlignment("Center")
        body.Add("TextBox").Grid_Row(0).Grid_Column(4).Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).MaxHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").Padding("2,0")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        typeRow := excel ? 0 : 1
        CmdEditorForm.Label(body, excel ? "操作类型" : "操作").Grid_Row(typeRow).Grid_Column(0).VerticalAlignment("Center")
        ot := body.Add("ComboBox").Grid_Row(typeRow).Grid_Column(1).Name("OperTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in this._OperTypes()
            ot.Add("ComboBoxItem").Content(t)
        encRow := body.Add("Grid").Name("EncodingRow").Height(36).Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
        encRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(encRow, "文件编码").Grid_Column(0).VerticalAlignment("Center")
        encRow.Add("ComboBox").Grid_Column(1).Name("EncodingCombo").Height(26).MinHeight(26).VerticalAlignment("Center")

        sourceLabel := CmdEditorForm.Label(body, "文件路径").Grid_Row(2).Grid_Column(0)
        pathRow := body.Add("Grid").Grid_Row(2).Grid_Column(1).Grid_ColumnSpan(4)
        pathRow.Cols("*", "Auto", "Auto")
        pathRow.Add("ComboBox").Grid_Column(0).Name("FilePathCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        this._PathButton(pathRow, 1, "BtnSelectFile", 0xE8E5, "选择文件")
        if (!excel) {
            sourceLabel.Name("FileSourceLabel")
            this._PathButton(pathRow, 2, "BtnSelectFolder", 0xE8B7, "选择目录")
            this._PathButton(pathRow, 1, "BtnNewFolder", 0xE8F4, "选择上级目录")
            this._PathButton(pathRow, 1, "BtnSaveFile", 0xE74E, "保存文件")
        }

        ; 行3：操作模式 + 行号
        modeRow := body.Add("Grid").Name("ModeRow").Grid_Row(3).Grid_ColumnSpan(5).Height(36)
        modeRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(modeRow, excel ? "目标范围" : "读写模式").Grid_Column(0).VerticalAlignment("Center")
        modeRow.Add("ComboBox").Grid_Column(1).Name("OperModeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        textRow := modeRow.Add("Grid").Name("TextRowRow").Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
        textRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(textRow, "起始行号").Name("TextRowLabel").Grid_Column(0).VerticalAlignment("Center")
        textRow.Add("ComboBox").Grid_Column(1).Name("TextRowCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 工作表与文本行号按操作类型互斥，共用读写模式右侧的位置。
        CmdEditorForm.Label(modeRow, "表名或序号").Name("SheetLabel").Grid_Column(3)
            .ToolTip(GetLang("填工作表名称，或从 1 开始的工作表序号。")).VerticalAlignment("Center").Visibility("Collapsed")
        modeRow.Add("ComboBox").Grid_Column(4).Name("NameOrSerialCon").Height(26).MinHeight(26)
            .IsEditable("True").VerticalAlignment("Center").Visibility("Collapsed")

        excelRow := body.Add("Grid").Name("ExcelRow").Grid_Row(4).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        excelRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(excelRow, "表格行号").Name("ExcelRowLabel").Grid_Column(0).VerticalAlignment("Center")
        excelRow.Add("ComboBox").Grid_Column(1).Name("RowCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        CmdEditorForm.Label(excelRow, "表格列号").Name("ExcelColLabel").Grid_Column(3).VerticalAlignment("Center")
        excelRow.Add("ComboBox").Grid_Column(4).Name("ColCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 行5：终止行号 + 终止列号
        regionRow := body.Add("Grid").Name("RegionRow").Grid_Row(5).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        regionRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(regionRow, "终止行号").Name("RowEndLabel").Grid_Column(0).VerticalAlignment("Center")
        regionRow.Add("ComboBox").Grid_Column(1).Name("RowEndCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        CmdEditorForm.Label(regionRow, "终止列号").Name("ColEndLabel").Grid_Column(3).VerticalAlignment("Center")
        regionRow.Add("ComboBox").Grid_Column(4).Name("ColEndCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        mark := body.Add("Grid").Name("MarkRow").Grid_Row(6).Grid_ColumnSpan(5).Visibility("Collapsed")
        mark.Rows("36", "Auto", "36", "36")
        mark.Cols(CmdEditorForm.PairColumns()*)
        for field in [["匹配方式", "MarkMode", 0, 0], ["条件关系", "MarkLogic", 0, 3],
            ["标记类别", "MarkWhen", 2, 0], ["换色范围", "MarkScope", 2, 3]] {
            CmdEditorForm.Label(mark, field[1]).Name(field[2] "Label").Grid_Row(field[3]).Grid_Column(field[4]).VerticalAlignment("Center")
            mark.Add("ComboBox").Name(field[2]).Grid_Row(field[3]).Grid_Column(field[4] + 1).Height(26).VerticalAlignment("Center")
        }
        mark.Find("MarkLogic").ToolTip(GetLang("选择全部条件成立，或任一条件成立。"))
        panel := CmdEditorForm.ConditionPanel(mark, "MarkPanel", "MarkScroll", "MarkRows", "AddMarkCondition")
        panel.Grid_Row(1).Grid_ColumnSpan(5).Padding("0,3")
        panel.Find("MarkScroll").Height("Auto").MaxHeight(4 * (Ceil(28 * XAMLHost.GetUiScale()) + 4) + 34)
        CmdEditorForm.Label(mark, "正则表达式").Name("MarkRegexLabel").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center")
        mark.Add("TextBox").Name("MarkRegex").Grid_Row(1).Grid_Column(1).Grid_ColumnSpan(4).Style("{StaticResource RmtSingleLineTextBox}")
            .Height(26).Margin("0,5").VerticalAlignment("Center").Background("{DynamicResource InputBg}")
        CmdEditorForm.Label(mark, "背景色").Grid_Row(3).Grid_Column(0).VerticalAlignment("Center")
        colorRow := mark.Add("Grid").Grid_Row(3).Grid_Column(1)
        colorRow.Cols("*", 8, 26)
        colorRow.Add("TextBox").Name("MarkColor").Grid_Column(0).Style("{StaticResource RmtSingleLineTextBox}")
            .Height(26).VerticalAlignment("Center").Background("{DynamicResource InputBg}")
        colorRow.Add("Button").Grid_Column(2).Name("PickMarkColor").Width(26).Height(26).MinWidth(0).MinHeight(0).Padding("0")
            .HorizontalContentAlignment("Stretch").VerticalContentAlignment("Stretch").ToolTip(GetLang("背景色")).Cursor("Hand")
            .SetProp("AutomationProperties.Name", GetLang("背景色"))
            .Add("Border").Name("MarkSwatch").CornerRadius(3)

        ; 行6：结果（去掉结果保存标题和边框）
        resultRow := body.Add("Grid").Name("ResultRow").Grid_Row(6).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        resultRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(resultRow, "结果变量").Name("FileResultLabel").Grid_Column(0)
        resultRow.Add("ComboBox").Grid_Column(1).Name("SaveNameCombo").Height(26).MinHeight(26)
            .IsEditable("True").IsTextSearchEnabled("False").VerticalAlignment("Center")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")

        ; 行7：写入内容（白底框 + 右上角悬浮编辑，打开文本构造）/ 写入数组
        writeRow := body.Add("Grid").Name("WriteContentRow").Grid_Row(7).Grid_ColumnSpan(5)
            .Height(64).MinHeight(64).Visibility("Collapsed")
        if (!excel) {
            writeRow.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(writeRow, "写入内容").Grid_Column(0)
        }
        contentCol := excel ? 0 : 1
        writeRow.Add("TextBox").Grid_Column(contentCol).Name("ContentCon").Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("64")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        if (excel)
            CmdEditorForm.OutputVariablePlaceholder(writeRow, "ContentCon", GetLang("写入的内容"), 0)
                .VerticalAlignment("Top").Margin("7,5,30,0").FontSize(CmdEditorForm.FontSize())
        contentEditBtn := writeRow.Add("Button").Grid_Column(contentCol).Name("BtnContentEdit").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        contentEditBtn.InjectResources(XamlFluentButtonStyle())

        writeArrRow := body.Add("Grid").Name("WriteArrRow").Grid_Row(7).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        writeArrRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(writeArrRow, "写入数组").Grid_Column(0).VerticalAlignment("Center")
        writeArrRow.Add("ComboBox").Grid_Column(1).Name("WriteArrCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 行8=* 弹性区；行9确定贴底（最大化/拖高时余量不拉开行距）
        btnRow := body.Add("StackPanel").Grid_Row(9).Grid_ColumnSpan(5).Orientation("Horizontal")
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
        BindCmdEditorChrome(this.ui, this.CmdKey == "Excel" ? 10014 : 10013, this.CmdKey == "Excel" ? "#指令手册/Excel" : "#指令手册/文件管理", ObjBindMethod(this, "TriggerMacro"))
        if (!excel) {
            for button in ["BtnSelectFolder", "BtnNewFolder", "BtnSaveFile"]
                this.ui.OnEvent(button, "Click", XamlWin.BindCurrent(this, "OnSelectPathBtnClick"))
            for button in ["BtnSaveTarget", "BtnTargetFolder"]
                this.ui.OnEvent(button, "Click", XamlWin.BindCurrent(this, "OnSelectTarget"))
        } else {
            this.ui.OnEvent("AddMarkCondition", "Click", XamlWin.BindCurrent(this, "AddMarkCondition"))
            this.ui.OnEvent("PickMarkColor", "Click", XamlWin.BindCurrent(this, "PickMarkColor"))
        }
        this.ui.OnEvent("BtnSelectFile", "Click", XamlWin.BindCurrent(this, "OnSelectPathBtnClick"))
        this.ui.OnEvent("BtnContentEdit", "Click", XamlWin.BindCurrent(this, "OpenContentEditor"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
        ; 初始值已由 Init 批量写入。此时再绑定联动事件，避免回填触发重复查询和模式重置。
        this.ui.OnEvent("OperTypeCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnRefreshType"))
        this.ui.OnEvent("OperModeCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnRefreshOperMode"))
        if (this.CmdKey == "Excel") {
            this.ui.OnEvent("MarkMode", "SelectionChanged", XamlWin.BindCurrent(this, "OnMarkMode"))
            this.ui.OnEvent("MarkColor", "TextChanged", XamlWin.BindCurrent(this, "PreviewMarkColor"))
        } else {
            this.ui.OnEvent("CategoryCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnCategory"))
            this.ui.OnEvent("ActionCombo", "SelectionChanged", XamlWin.BindCurrent(this, "OnRefreshOperMode"))
        }
        this._syncing := false
        if (this.Data.OperType == "目标标记")
            this.OnMarkMode()
    }

    OnWindowClosing(state, ctrl, event) {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        this._CloseContentEditor()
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
        this._CloseContentEditor()
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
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

    _Vis(name, show) {
        this._ComboPush(name, "Visibility", show ? "Visible" : "Collapsed")
    }

    _TypeText() => IsObject(this.ui) ? this.ui.Query("OperTypeCombo") : ""
    _ModeText() => IsObject(this.ui) ? this.ui.Query("OperModeCombo") : ""

    _ApplyCmdKeyFromCmd(cmd) {
        if (cmd == "")
            return
        param := StrSplit(cmd, "_")[1]
        SplitSerialTextAndNumbers(param, &textOnly, &dummy)
        key := GetCommandKey(textOnly)
        if (key == "Excel")
            this.CmdKey := "Excel"
        else if (key == "文件读写")
            this.CmdKey := "文件读写"
    }

    _OperTypes() {
        return this.CmdKey == "Excel" ? FileIOOperTypes("excel") : GetLangArr(["读取文件", "写入文件"])
    }

    _Category() {
        return this.CmdKey == "Excel" ? "" : GetConfigKey(this.ui.Query("CategoryCombo"), this.categories)
    }

    OnCategory(state, ctrl, event) {
        if (this._syncing || !IsObject(this.ui))
            return
        kind := this._Category()
        if (kind == "" || kind == this._activeCategory)
            return
        this._activeCategory := kind
        if (FileManagerCommand.Actions.Has(kind)) {
            actions := FileManagerCommand.Actions[kind]
            this._SetDDL("ActionCombo", GetLangArr(actions), GetLang(actions[1]))
        }
        this.RefreshConVisable()
    }

    Init(cmd) {
        this._ApplyCmdKeyFromCmd(cmd)
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial(this.CmdKey)
        this._ComboPush("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        if (cmd == "") {
            this.Data.InitRead(this.CmdKey == "Excel")
            if (this.CmdKey == "Excel")
                this.Data.Content := ""
        }
        this._lastResultType := this.Data.SaveType
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        this.DLVarArr := VariableInputItems("count")
        this.DLArrayArr := GetArrayVariableNames()

        kind := this.Data.OperType
        managed := FileManagerCommand.Actions.Has(kind)
        if (this.CmdKey != "Excel") {
            this._activeCategory := managed ? kind : "文本读写"
            this._SetDDL("CategoryCombo", GetLangArr(this.categories), GetLang(this._activeCategory))
            if (managed)
                this._SetDDL("ActionCombo", GetLangArr(FileManagerCommand.Actions[kind]), GetLang(this.Data.OperMode))
            this._SetDDL("ConflictCombo", GetLangArr(FileManagerCommand.ConflictModes), GetLang(this.Data.ConflictMode))
            this._SetDDL("ExtensionCombo", [GetLang("跟随路径"), FileManagerCommand.CreateExtensions*], StrLower(this.Data.FileExtension))
            this._SetCombo("TargetCombo", GetGuiVarReferences("clipboard"), TranslateBuiltinVarReferences(this.Data.TargetPath, true))
            this._SetDDL("ScopeCombo", GetLangArr(["当前目录", "当前目录及子目录"]), GetLang(this.Data.IncludeSubdirs ? "当前目录及子目录" : "当前目录"))
        }
        this._SetDDL("OperTypeCombo", this._OperTypes(), GetLang(managed ? "读取文件" : kind))
        this._SetDDL("EncodingCombo", GetLangArr(MySoftData.FileEncodingArr), GetEncodingDisplayName(this.Data.Encoding))
        ; 路径下拉给的是 {变量} 形式：选中即得到可被 GetReplaceVarText 解析的完整占位符
        this._SetCombo("FilePathCombo", GetGuiVarReferences("clipboard"), TranslateBuiltinVarReferences(this.Data.FilePath, true))
        this._ComboPush("ContentCon", "Text", GetLangStr(this.Data.Content, 1))

        ModeArr := this.OperModeMap[GetLang(managed ? "读取文件" : kind)]
        target := this.Data.OperType == "目标标记" ? this.Data.MarkRange : this.Data.OperMode
        this._SetDDL("OperModeCombo", ModeArr, GetLang(target))
        this._SetDDL("MarkMode", GetLangArr(ExcelMark.Modes), GetLang(this.Data.OperMode))
        this._markCount := 0
        this._SetDDL("MarkLogic", GetLangArr(CmdEnumLogicNames()), GetLang(this.Data.MarkLogic))
        this._SetDDL("MarkWhen", GetLangArr(ExcelMark.Categories), GetLang(this.Data.MarkWhen))
        this._SetDDL("MarkScope", GetLangArr(ExcelMark.Scopes), GetLang(this.Data.MarkScope))
        this._ComboPush("MarkRegex", "Text", this.Data.MarkValue)
        this._ComboPush("MarkColor", "Text", this.Data.MarkColor)
        this._ComboPush("MarkSwatch", "Background", this._ColorPreview(this.Data.MarkColor))
        this._SetCombo("TextRowCombo", this.DLVarArr, GetLang(this.Data.TextRowVar))
        sheetOptions := ["1", GetGuiVarReferences("count", "clipboard")*]
        this._SetCombo("NameOrSerialCon", sheetOptions, TranslateBuiltinVarReferences(this.Data.NameOrSerial, true))
        this._SetCombo("RowCombo", this.DLVarArr, GetLang(this.Data.RowVar))
        this._SetCombo("ColCombo", this.DLVarArr, GetLang(this.Data.ColVar))
        this._SetCombo("RowEndCombo", this.DLVarArr, GetLang(this.Data.RowEndVar))
        this._SetCombo("ColEndCombo", this.DLVarArr, GetLang(this.Data.ColEndVar))
        this._SetCombo("WriteArrCombo", this.DLArrayArr, this.Data.ArrName)
    }

    OnRefreshType(state := "", ctrl := "", event := "") {
        if (this._syncing || !IsObject(this.ui))
            return
        if (!this.OperModeMap.Has(this._TypeText()))
            return
        ModeArr := this.OperModeMap[this._TypeText()]
        this._SetDDL("OperModeCombo", ModeArr, this._ModeText())
        this.RefreshConVisable()
    }

    OnRefreshOperMode(state := "", ctrl := "", event := "") {
        if (this._syncing || !IsObject(this.ui))
            return
        this.RefreshConVisable()
    }

    RefreshConVisable() {
        if (!IsObject(this.ui))
            return
        ; 开窗同步期控件尚未落地，用 Data 判断显隐，避免 Query 到默认项后再闪一次
        if (this._syncing && IsObject(this.Data)) {
            CurType := GetLang(this.Data.OperType)
            CurMode := GetLang(this.Data.OperType == "目标标记" ? this.Data.MarkRange : this.Data.OperMode)
        } else {
            CurType := this._TypeText()
            CurMode := this._ModeText()
        }
        kind := this._syncing ? this.Data.OperType : this._Category()
        managed := FileManagerCommand.Actions.Has(kind)
        if (this.CmdKey != "Excel") {
            this._Vis("ActionCombo", managed)
            this._Vis("OperTypeCombo", !managed)
            this._Vis("ModeRow", !managed)
            if (managed) {
                action := this._syncing ? this.Data.OperMode : GetConfigKey(this.ui.Query("ActionCombo"), FileManagerCommand.Actions[kind])
                CurType := GetLang(kind), CurMode := GetLang(action)
            } else
                action := ""
            this._Vis("ConflictRow", FileManagerCommand.HasConflict(kind, action))
            this._Vis("ExtensionRow", FileManagerCommand.IsFileCreate(kind, action))
            this._Vis("ScopeRow", FileManagerCommand.IsList(kind, action))
            this._RefreshPaths(kind, action, CurType)
        }
        modeKey := managed ? action : GetLangKey(CurMode)
        resultType := FileIOResultType(managed ? kind : FileIONormType(CurType), modeKey)
        IsRead := resultType != ""
        IsMark := CurType == GetLang("目标标记")
        this._Vis("MarkRow", IsMark)
        if (IsMark)
            this.RefreshMark(this._syncing ? GetLang(this.Data.OperMode) : this.ui.Query("MarkMode"))
        IsWrite := !managed && !IsRead && !IsMark
        IsExcel := FileIOIsExcelType(CurType)
        IsText := FileIOIsTextType(CurType)

        IsExcelRange := IsExcel && (CurMode == GetLang("指定行") || CurMode == GetLang("指定列") || CurMode == GetLang("指定区域-行") || CurMode == GetLang("指定区域-列"))

        HasEncoding := IsText
        HasTextRow := IsText && (CurMode == GetLang("指定行") || CurMode == GetLang("逐行读取") || CurMode == GetLang("行号自增"))
        HasExcel := IsExcel
        HasExcelRegion := IsRead && (CurMode == GetLang("指定区域-行") || CurMode == GetLang("指定区域-列"))
        HasRes := IsRead
        HasWriteArr := IsWrite && IsExcelRange
        HasWriteContent := IsWrite && !HasWriteArr

        this._Vis("EncodingRow", HasEncoding)
        this._Vis("TextRowRow", HasTextRow)
        this._Vis("SheetLabel", HasExcel)
        this._Vis("NameOrSerialCon", HasExcel)
        this._Vis("ExcelRow", HasExcel)
        target := IsMark ? GetConfigKey(CurMode, ExcelMark.Ranges) : ""
        if (HasTextRow || HasExcel) {
            position := FileIOPositionLabels(IsMark ? target : modeKey)
            if (HasTextRow)
                this._ComboPush("TextRowLabel", "Text", GetLang(position.row))
            if (HasExcel) {
                this._ComboPush("ExcelRowLabel", "Text", GetLang(position.row))
                this._ComboPush("ExcelColLabel", "Text", GetLang(position.col))
            }
        }
        endRow := HasExcelRegion || ExcelMark.HasEndRow(target)
        endCol := HasExcelRegion || ExcelMark.HasEndCol(target)
        this._Vis("RegionRow", endRow || endCol)
        this._Vis("RowEndLabel", endRow)
        this._Vis("RowEndCombo", endRow)
        this._Vis("ColEndLabel", endCol)
        this._Vis("ColEndCombo", endCol)
        this._Vis("ResultRow", HasRes)
        this._Vis("WriteContentRow", HasWriteContent)
        this._Vis("WriteArrRow", HasWriteArr)

        if (HasRes)
            this._ComboPush("FileResultLabel", "Text", GetLang(resultType == "数组" ? "结果数组" : "结果变量"))
        if (HasRes || this._syncing) {
            names := resultType == "数组" ? this.DLArrayArr : GetGuiVarArr()
            curSave := this._syncing ? this.Data.SaveName : this.ui.Query("SaveNameCombo")
            if (HasRes) {
                if (!this._syncing)
                    curSave := FileIOSwitchResultName(curSave, this._lastResultType, resultType)
                this._lastResultType := resultType
            }
            this._SetCombo("SaveNameCombo", names, curSave)
        }
        if (!this._syncing)
            this._FitToContent()
    }

    OnMarkMode(*) {
        if (this._syncing || !IsObject(this.ui) || this._TypeText() != GetLang("目标标记"))
            return
        this.RefreshMark(this.ui.Query("MarkMode"))
        this._FitToContent()
    }

    RefreshMark(mode) {
        regex := mode == GetLang("正则匹配")
        this._Vis("MarkLogic", !regex)
        this._Vis("MarkLogicLabel", !regex)
        this._Vis("MarkPanel", !regex)
        this._Vis("MarkRegex", regex)
        this._Vis("MarkRegexLabel", regex)
        if (!regex && !this._syncing && !this._markCount) {
            rows := this.Data.MarkConditions
            this.BuildMarkRows(rows.Length ? rows : [{Op: "等于", Value: ""}])
        }
    }

    MarkRowXml(i, onlyOne) {
        row := XAML_Generator("Grid").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml").Margin("0,2")
        row.Cols(CmdEditorForm.LabelWidth(), "*", 8, "1.5*", 34)
        CmdEditorForm.Label(row, "单元格值").Grid_Column(0)
        row.Add("ComboBox").Grid_Column(1).Name("MarkOp_" i).Height(28).VerticalAlignment("Center")
        row.Add("ComboBox").Grid_Column(3).Name("MarkValue_" i).Height(28).IsEditable("True").VerticalAlignment("Center")
            .ToolTip(GetLang("值应为数值或 {变量}。"))
        CmdEditorForm.DangerIconButton(row, "MarkDelete_" i, 0xE74D, "删除").Grid_Column(4)
            .HorizontalAlignment("Right").IsEnabled(onlyOne ? "False" : "True")
        return row.ToStringAndRelease()
    }

    BuildMarkRows(rows) {
        this._markCount := rows.Length
        batch := [{ControlName: "MarkRows", PropertyName: "ClearItems", Value: ""}]
        loop rows.Length
            batch.Push({ControlName: "MarkRows", PropertyName: "AddXamlItem", Value: this.MarkRowXml(A_Index, rows.Length == 1)})
        this.ui.BatchUpdate(batch)
        values := GetGuiVarReferences("number")
        this._batching := true
        try {
            for i, entry in rows {
                name := "MarkDelete_" i
                if (this.ui.events.Has(name) && this.ui.events[name].Has("Click"))
                    this.ui.events[name]["Click"] := []
                this.ui.OnEvent(name, "Click", ObjBindMethod(this, "DeleteMarkCondition", i))
                this.ui.BindEventBatched(name, "Click")
                this._SetDDL("MarkOp_" i, GetLangArr(ExcelMark.Operators), GetLang(entry.Op))
                this._SetCombo("MarkValue_" i, values, TranslateBuiltinVarReferences(entry.Value, true))
            }
        } finally {
            this._flushBatch()
        }
    }

    ReadMarkRows() {
        rows := []
        loop this._markCount {
            op := GetConfigKey(this.ui.Query("MarkOp_" A_Index), ExcelMark.Operators)
            value := TranslateBuiltinVarReferences(Trim(this.ui.Query("MarkValue_" A_Index)))
            rows.Push({Op: op, Value: value})
        }
        return rows
    }

    AddMarkCondition(*) {
        rows := this.ReadMarkRows()
        ; 上下界成对填写时，默认补另一侧的比较符。
        op := "等于"
        if (rows.Length == 1) {
            switch rows[1].Op {
                case "大于", "大于等于": op := "小于等于"
                case "小于", "小于等于": op := "大于等于"
            }
        }
        rows.Push({Op: op, Value: ""})
        this.BuildMarkRows(rows)
        this._FitToContent()
        this.ui.Update("MarkScroll", "ScrollToEnd", "")
        this.ui.Update("MarkValue_" rows.Length, "Focus", "True")
    }

    DeleteMarkCondition(i, *) {
        if (this._markCount <= 1 || i > this._markCount)
            return
        rows := this.ReadMarkRows()
        rows.RemoveAt(i)
        this.BuildMarkRows(rows)
        this._FitToContent()
    }

    _ColorPreview(color) => RegExMatch(color, "^#[0-9a-fA-F]{6}$") ? color : "Transparent"

    PreviewMarkColor(*) {
        if (!this._syncing && IsObject(this.ui))
            this.ui.Update("MarkSwatch", "Background", this._ColorPreview(Trim(this.ui.Query("MarkColor"))))
    }

    PickMarkColor(*) {
        color := this._ColorPreview(Trim(this.ui.Query("MarkColor")))
        result := XColorPicker.Show({Title: GetLang("背景色"), DefaultColor: color == "Transparent" ? "#FFE699" : color,
            Owner: this.ui.wpfHwnd, Modal: true})
        if (result.Status == "OK" && IsObject(this.ui)) {
            rgb := "#" SubStr(result.Color, -6)
            this.ui.Update("MarkColor", "Text", rgb)
            this.ui.Update("MarkSwatch", "Background", rgb)
        }
    }

    ReadMarkRule() {
        mode := GetConfigKey(this.ui.Query("MarkMode"), ExcelMark.Modes)
        return {OperMode: mode, MarkRange: GetConfigKey(this._ModeText(), ExcelMark.Ranges),
            MarkLogic: GetConfigKey(this.ui.Query("MarkLogic"), CmdEnumLogicNames()),
            MarkConditions: mode == "数值条件" ? this.ReadMarkRows() : [],
            MarkWhen: GetConfigKey(this.ui.Query("MarkWhen"), ExcelMark.Categories),
            MarkScope: GetConfigKey(this.ui.Query("MarkScope"), ExcelMark.Scopes), MarkColor: Trim(this.ui.Query("MarkColor")),
            MarkValue: mode == "正则匹配" ? this.ui.Query("MarkRegex") : ""}
    }

    _FitToContent() {
        if (IsObject(this.ui) && this.Hwnd())
            try this.ui.Update("Window", "SizeToContent", "Height")
    }

    _PathButton(row, col, name, glyph, tip) {
        CmdEditorForm.IconButton(row, name, glyph, tip).Grid_Column(col).Margin("8,0,0,0")
            .SetProp("AutomationProperties.Name", GetLang(tip))
    }

    _RefreshPaths(kind, action, curType) {
        folder := FileManagerCommand.IsFolder(kind, action)
        saving := !folder && (action == "创建" || curType == GetLang("写入文件"))
        source := folder ? "目录" : action == "解压文件" ? "压缩包" : kind == "文件信息" && action == "是否存在" ? "路径" : "文件路径"
        this._ComboPush("FileSourceLabel", "Text", GetLang(source))
        this._Vis("BtnSelectFile", !saving && !folder)
        this._Vis("BtnSelectFolder", (folder && action != "创建") || action == "是否存在")
        this._Vis("BtnNewFolder", folder && action == "创建")
        this._Vis("BtnSaveFile", saving)
        target := FileManagerCommand.HasTarget(kind, action)
        this._Vis("TargetRow", target)
        if (!target)
            return
        rename := action == "重命名"
        dirTarget := kind == "文件夹操作" || action == "解压文件"
        label := rename ? "新名称" : dirTarget ? "目标目录" : kind == "文件压缩" ? "压缩包" : "目标路径"
        this._ComboPush("FileTargetLabel", "Text", GetLang(label))
        this._ComboPush("TargetCombo", "ToolTip", GetLang(rename ? "仅填写新名称，不含路径。" : "填写完整目标路径，遇到重名时按所选方式处理。"))
        this._Vis("BtnSaveTarget", !rename && !dirTarget)
        this._Vis("BtnTargetFolder", !rename && dirTarget)
    }

    _NameError(name) {
        try RmtFileTools.ValidName(name)
        catch as err
            return err.Message
        return ""
    }

    ; 选择上级目录，再拼出尚不存在的目标。选择器本身不创建宏要操作的目录。
    _NewFolderPath(suggested := "") {
        parent := DirSelect(, 1, GetLang("选择上级目录"))
        if (parent == "")
            return ""
        if (suggested == "" || InStr(suggested, "{")) {
            input := RmtDialog.Input(GetLang("新名称"), GetLang("目标目录"), "", this.Hwnd(), ObjBindMethod(this, "_NameError"))
            if (input.Result == "Cancel" || input.Value == "")
                return ""
            suggested := input.Value
        }
        return RmtPaths.Join(parent, suggested)
    }

    _SelectedExtension() {
        ext := this.ui.Query("ExtensionCombo")
        return ext == GetLang("跟随路径") ? "" : ext
    }

    OnSelectPathBtnClick(state, ctrl, event) {
        if (ctrl == "BtnNewFolder")
            path := this._NewFolderPath()
        else if (ctrl == "BtnSelectFolder")
            path := DirSelect(, 1, GetLang("选择目录"))
        else if (ctrl == "BtnSaveFile") {
            ext := this._Category() == "文件操作" ? this._SelectedExtension() : ""
            path := FileSelect("S", , GetLang("保存文件"), ext == "" ? "" : StrUpper(ext) " (*." ext ")")
            if (path != "" && ext != "")
                path := FileManagerCommand.CreatePath(path, ext)
        } else {
            filter := this.CmdKey == "Excel" ? "Excel Files (*.xlsx; *.xls)" : ""
            if (this._Category() == "文件压缩")
                filter := "ZIP (*.zip)"
            path := FileSelect(1, , GetLang("选择文件"), filter)
        }
        if (path != "")
            this.ui.Update("FilePathCombo", "Text", path)
    }

    OnSelectTarget(state, ctrl, event) {
        source := RmtPaths.Key(RmtPaths.Native(this.ui.Query("FilePathCombo")))
        SplitPath(source, &name, , , &stem)
        archive := this._Category() == "文件压缩"
        if (ctrl == "BtnTargetFolder") {
            path := this._NewFolderPath(archive ? stem : name)
            if (path == "")
                return
        } else {
            if (InStr(name, "{"))
                name := ""
            suggested := archive && name != "" ? name ".zip" : name
            path := FileSelect("S", suggested, GetLang("保存文件"), archive ? "ZIP (*.zip)" : "")
            if (path == "")
                return
            if (archive && !RegExMatch(path, "i)\.zip$"))
                path .= ".zip"
        }
        this.ui.Update("TargetCombo", "Text", path)
    }

    _CloseContentEditor() {
        if (IsObject(this.ContentEditGui) && !this._contentEditClosed) {
            try this.ContentEditGui.Update("Window", "Close", "")
            this.ContentEditGui := ""
            this._contentEditClosed := true
        }
    }

    OpenContentEditor(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ContentEditGui) || this._contentEditClosed)
            this._BuildContentEditor()
        this._FillContentEditNameCombo()
        curText := IsObject(this.ui) ? this.ui.Query("ContentCon") : ""
        this.ContentEditGui.Update("ContentEditCon", "Text", curText)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        if (!XamlWin.Open(this.ContentEditGui, "", owner))
            this._CloseContentEditor()
    }

    _BuildContentEditor() {
        global MySoftData
        this._CloseContentEditor()
        this._contentEditClosed := false
        title := this.ParentTile GetLang("文本构造")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("10,8").ClipToBounds("False")
        body.Rows("Auto", "6", "32", "48")

        body.Add("TextBox").Grid_Row(0).Name("ContentEditCon").Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("2,3").FontSize(CmdEditorForm.FontSize())
            .Height("95").MinHeight("95")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        row1 := body.Add("Grid").Grid_Row(2).VerticalAlignment("Center")
        row1.Cols(CmdEditorForm.LabelWidth(), "80", "8", "200", "8", "70", "8", "70")
        CmdEditorForm.Label(row1, "变量数组").Grid_Column(0).ToolTip(GetLang("追加名插入名称，追加值在执行时取值。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        vt := row1.Add("ComboBox").Grid_Column(1).Name("ContentEditVarTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center").SelectedIndex("0")
        vt.Add("ComboBoxItem").Content(GetLang("变量"))
        vt.Add("ComboBoxItem").Content(GetLang("数组"))
        row1.Add("ComboBox").Grid_Column(3).Name("ContentEditVariCombo").Width("200").Height(26).MinHeight(26).VerticalAlignment("Center").HorizontalAlignment("Left").IsEditable("True")
        CmdEditorForm.TextButton(row1, "BtnContentAddName", "追加名").Grid_Column(5).VerticalAlignment("Center")
        CmdEditorForm.TextButton(row1, "BtnContentAddValue", "追加值").Grid_Column(7).VerticalAlignment("Center")

        btnRow := body.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnContentOk")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        this.ContentEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", owner)
        this.ContentEditGui._batchEditorRefresh := true
        CmdEditorForm.ApplyWindowSize(this.ContentEditGui, title, 628, owner)
        this.ContentEditGui.xaml := StrReplace(this.ContentEditGui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ContentEditGui.xaml := StrReplace(this.ContentEditGui.xaml, '%resources%', '')

        this.ContentEditGui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnContentEditClosing"))
        this.ContentEditGui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnContentEditLoad"))
        this.ContentEditGui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnContentEditClose"))
        this.ContentEditGui.OnEvent("ContentEditVarTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnContentEditVarTypeChange"))
        this.ContentEditGui.OnEvent("BtnContentAddName", "Click", ObjBindMethod(this, "OnContentEditAddName"))
        this.ContentEditGui.OnEvent("BtnContentAddValue", "Click", ObjBindMethod(this, "OnContentEditAddValue"))
        this.ContentEditGui.OnEvent("ContentEditCon", "TextChanged", ObjBindMethod(this, "OnContentEditChange"))
        this.ContentEditGui.OnEvent("BtnContentOk", "Click", ObjBindMethod(this, "OnContentEditClose"))
    }

    OnContentEditLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ContentEditGui)
    }

    OnContentEditClosing(state, ctrl, event) {
        this._contentEditClosed := true
        this.ContentEditGui := ""
    }

    OnContentEditChange(state := "", ctrl := "", event := "") {
        if (IsObject(this.ContentEditGui) && !this._contentEditClosed && IsObject(this.ui))
            this.ui.Update("ContentCon", "Text", this.ContentEditGui.Query("ContentEditCon"))
    }

    _FillContentEditNameCombo() {
        if (!this._contentEditClosed)
            CharVarEditGui.RefreshNameCombo(this.ContentEditGui, "ContentEditVarTypeCombo", "ContentEditVariCombo")
    }

    OnContentEditVarTypeChange(state := "", ctrl := "", event := "") {
        this._FillContentEditNameCombo()
    }

    OnContentEditAddName(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ContentEditGui) || this._contentEditClosed)
            return
        varName := VariableSelectionName(this.ContentEditGui.Query("ContentEditVariCombo"))
        if (varName != "") {
            this.ContentEditGui.Update("ContentEditCon", "InsertText", varName)
            this.OnContentEditChange()
        }
    }

    OnContentEditAddValue(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ContentEditGui) || this._contentEditClosed)
            return
        varName := VariableSelectionName(this.ContentEditGui.Query("ContentEditVariCombo"))
        if (varName != "") {
            arrMark := this.ContentEditGui.Query("ContentEditVarTypeCombo") == GetLang("变量") ? "" : "ε"
            this.ContentEditGui.Update("ContentEditCon", "InsertText", "{" arrMark varName "}")
            this.OnContentEditChange()
        }
    }

    OnContentEditClose(state := "", ctrl := "", event := "") {
        this._CloseContentEditor()
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveData(true)
        action := this.SureBtnAction
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    CheckIfValid() {
        kind := this._Category()
        if (FileManagerCommand.Actions.Has(kind)) {
            action := GetConfigKey(this.ui.Query("ActionCombo"), FileManagerCommand.Actions[kind])
            if (FileManagerCommand.HasTarget(kind, action)) {
                target := this.ui.Query("TargetCombo")
                err := Trim(target) == "" ? GetLang("目标不能为空！") : ""
                if (err == "" && action == "重命名" && !InStr(target, "{"))
                    err := this._NameError(target)
                if (err != "") {
                    RmtDialog.Info(err)
                    return false
                }
            }
        }
        if (Trim(this.ui.Query("FilePathCombo")) == "") {
            RmtDialog.Info(GetLang("路径不能为空"))
            return false
        }
        if (this.ui.Query("ResultRow>Visibility") != "Collapsed") {
            if (!CheckVarNameIfValid(this.ui.Query("SaveNameCombo")))
                return false
        }

        CurType := this._TypeText()
        CurMode := this._ModeText()
        IsRead := FileIOIsReadType(CurType)
        HasExcelRegion := IsRead && (CurMode == GetLang("指定区域-行") || CurMode == GetLang("指定区域-列"))
        if (CurType == GetLang("目标标记")) {
            rule := this.ReadMarkRule()
            r := this.ui.Query("RowCombo"), c := this.ui.Query("ColCombo")
            err := ExcelMark.BoundsError(r, c, ExcelMark.HasEndRow(rule.MarkRange) ? this.ui.Query("RowEndCombo") : r,
                ExcelMark.HasEndCol(rule.MarkRange) ? this.ui.Query("ColEndCombo") : c)
            if (err == "")
                err := ExcelMark.RuleError(rule)
            if (err != "") {
                RmtDialog.Info(GetLang(err))
                return false
            }
        } else if (HasExcelRegion) {
            err := CheckExcelRegionBounds(this.ui.Query("RowCombo"), this.ui.Query("ColCombo"), this.ui.Query("RowEndCombo"), this.ui.Query("ColEndCombo"))
            if (err != "") {
                RmtDialog.Info(err)
                return false
            }
        }
        return true
    }

    TriggerMacro(state := "", ctrl := "", event := "") {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveData()
        RunEditorMacroPreview(CommandStr)

        if (this.ui.Query("ResultRow>Visibility") != "Collapsed") {
            Res := ""
            if (this.Data.SaveType == "变量" && MySoftData.VariableMap.Has(this.Data.SaveName))
                Res := MySoftData.VariableMap[this.Data.SaveName]
            if (this.Data.SaveType == "数组" && MySoftData.ArrayMap.Has(this.Data.SaveName))
                Res := FormatArrayText(MySoftData.ArrayMap[this.Data.SaveName])
            if (Res != "") {
                tip1 := GetLang(this.Data.SaveType == "数组" ? "结果数组" : "结果变量") " " this.Data.SaveName
                tip2 := Format(GetLang("值：{}"), Res)
                RmtDialog.Info(tip1 "`n" tip2)
            }
        }
    }

    _GenerateRemark(data) {
        if (FileManagerCommand.Actions.Has(data.OperType))
            return GetLang(data.OperType) " · " GetLang(data.OperMode)
        return GetLang(data.OperType)
    }

    SaveData(commitRemark := false) {
        this.Data.OperType := FileIONormType(this._TypeText())
        this.Data.Encoding := GetAhkEncodingName(this.ui.Query("EncodingCombo"))
        this.Data.FilePath := TranslateBuiltinVarReferences(this.ui.Query("FilePathCombo"))
        this.Data.OperMode := GetLangKey(this._ModeText())
        kind := this._Category()
        if (FileManagerCommand.Actions.Has(kind)) {
            this.Data.OperType := kind
            this.Data.OperMode := CurrentCommandChoice(this.ui.Query("ActionCombo"), FileManagerCommand.Actions[kind])
            this.Data.ConflictMode := CurrentCommandChoice(this.ui.Query("ConflictCombo"), FileManagerCommand.ConflictModes)
            this.Data.FileExtension := FileManagerCommand.IsFileCreate(kind, this.Data.OperMode) ? this._SelectedExtension() : ""
            this.Data.TargetPath := TranslateBuiltinVarReferences(this.ui.Query("TargetCombo"))
            this.Data.IncludeSubdirs := this.ui.Query("ScopeCombo") == GetLang("当前目录及子目录")
        }
        if (this.Data.OperType == "目标标记") {
            for key, value in this.ReadMarkRule().OwnProps()
                this.Data.%key% := value
        }
        this.Data.TextRowVar := VariableInputText(this.ui.Query("TextRowCombo"))
        this.Data.NameOrSerial := TranslateBuiltinVarReferences(this.ui.Query("NameOrSerialCon"))
        this.Data.RowVar := VariableInputText(this.ui.Query("RowCombo"))
        this.Data.ColVar := VariableInputText(this.ui.Query("ColCombo"))
        this.Data.RowEndVar := VariableInputText(this.ui.Query("RowEndCombo"))
        this.Data.ColEndVar := VariableInputText(this.ui.Query("ColEndCombo"))

        this.Data.Content := GetLangStr(this.ui.Query("ContentCon"), 2)
        this.Data.ArrName := this.ui.Query("WriteArrCombo")

        if (resultType := FileIOResultType(this.Data.OperType, this.Data.OperMode))
            this.Data.SaveType := resultType
        this.Data.SaveName := GetVarName(this.ui.Query("SaveNameCombo"))

        if (this.ui.Query("ResultRow>Visibility") != "Collapsed") {
            if (this.Data.SaveType == "变量")
                MySoftData.GlobalVariMap[this.Data.SaveName] := true
            if (this.Data.SaveType == "数组")
                MySoftData.GlobalArrMap[this.Data.SaveName] := true
        }
        CommandStr := FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark
            , this._GenerateRemark.Bind(this), commitRemark)
        SaveMacroCMDData(this.Data)
        return CommandStr
    }
}
