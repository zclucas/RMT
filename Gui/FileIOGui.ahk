#Requires AutoHotkey v2.0

; =====================================================================
; 文件读写编辑器 —— XAML 迁移版（独立实现）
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
        textModes := GetLangArr(["读取全部内容", "逐行读取", "指定行"])
        writeModes := GetLangArr(["覆盖写入", "追加写入", "追加写入-行", "指定行", "行号自增"])
        this.OperModeMap := Map(
            GetLang("读取Excel"),
            GetLangArr(["单元格", "指定行", "指定列", "指定区域-行", "指定区域-列"]),
            GetLang("写入Excel"),
            GetLangArr(["单元格", "行号自增", "列号自增", "指定区域-行", "指定区域-列"]),
            GetLang("目标标记"), GetLangArr(ExcelMark.Modes),
            GetLang("读取文件"), textModes,
            GetLang("写入文件"), writeModes,
            GetLang("读取文本文件"), textModes,
            GetLang("写入文本文件"), writeModes
        )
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
        CmdEditorForm.Open(this.ui, XamlWin.Owner(this))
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
        body.Rows("36", excel ? "Auto" : "36", "36", "36", "Auto", "Auto", "Auto", "Auto", "*", "44")
        body.Cols(CmdEditorForm.PairColumns()*)

        ; Excel 首行并排放操作类型和备注。普通文件保留原来的编码栏。
        remarkCol := excel ? 3 : 0
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(remarkCol).VerticalAlignment("Center")
        body.Add("TextBox").Grid_Row(0).Grid_Column(remarkCol + 1).Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26).MaxHeight(26).VerticalAlignment("Center")
            .VerticalContentAlignment("Center").Padding("2,0")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        typeRow := excel ? 0 : 1
        CmdEditorForm.Label(body, excel ? "操作类型" : "文件操作").Grid_Row(typeRow).Grid_Column(0).VerticalAlignment("Center")
        ot := body.Add("ComboBox").Grid_Row(typeRow).Grid_Column(1).Name("OperTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        for t in this._OperTypes()
            ot.Add("ComboBoxItem").Content(t)
        encRow := body.Add("Grid").Name("EncodingRow").Height(36).Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
        encRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(encRow, "文件编码").Grid_Column(0).VerticalAlignment("Center")
        encRow.Add("ComboBox").Grid_Column(1).Name("EncodingCombo").Height(26).MinHeight(26).VerticalAlignment("Center")

        ; 行2：文件路径 + 选择文件
        CmdEditorForm.Label(body, "文件路径").Grid_Row(2).Grid_Column(0).VerticalAlignment("Center")
        pathRow := body.Add("Grid").Grid_Row(2).Grid_Column(1).Grid_ColumnSpan(4)
        pathRow.Cols("*", excel ? "Auto" : CmdEditorForm.FieldWidth)
        pathRow.Add("ComboBox").Grid_Column(0).Name("FilePathCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        if (excel)
            CmdEditorForm.IconButton(pathRow, "BtnSelectFile", 0xE8E5, "选择文件").Grid_Column(1).Margin("8,0,0,0")
                .SetProp("AutomationProperties.Name", GetLang("选择文件"))
        else
            CmdEditorForm.TextButton(pathRow, "BtnSelectFile", "选择文件").Grid_Column(1).VerticalAlignment("Center").HorizontalAlignment("Left").Margin("8,0,0,0")

        ; 行3：操作模式 + 行号
        CmdEditorForm.Label(body, "匹配方式").Name("MatchLabel").Grid_Row(3).Grid_Column(0).VerticalAlignment("Center")
        CmdEditorForm.Label(body, "读写模式").Name("ModeLabel").Grid_Row(3).Grid_Column(0).VerticalAlignment("Center")
        body.Add("ComboBox").Grid_Row(3).Grid_Column(1).Name("OperModeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        textRow := body.Add("Grid").Name("TextRowRow").Grid_Row(3).Grid_Column(3).Grid_ColumnSpan(2).Visibility("Collapsed")
        textRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(textRow, "行号").Grid_Column(0).VerticalAlignment("Center")
        textRow.Add("ComboBox").Grid_Column(1).Name("TextRowCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 工作表与文本行号按操作类型互斥，共用读写模式右侧的位置。
        CmdEditorForm.Label(body, "表名或序号").Name("SheetLabel").Grid_Row(3).Grid_Column(3)
            .ToolTip(GetLang("填工作表名称，或从 1 开始的工作表序号。")).VerticalAlignment("Center").Visibility("Collapsed")
        body.Add("ComboBox").Grid_Row(3).Grid_Column(4).Name("NameOrSerialCon").Height(26).MinHeight(26)
            .IsEditable("True").VerticalAlignment("Center").Visibility("Collapsed")

        excelRow := body.Add("Grid").Name("ExcelRow").Grid_Row(4).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        excelRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(excelRow, "表格行号").Grid_Column(0).VerticalAlignment("Center")
        excelRow.Add("ComboBox").Grid_Column(1).Name("RowCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        CmdEditorForm.Label(excelRow, "表格列号").Grid_Column(3).VerticalAlignment("Center")
        excelRow.Add("ComboBox").Grid_Column(4).Name("ColCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 行5：终止行号 + 终止列号
        regionRow := body.Add("Grid").Name("RegionRow").Grid_Row(5).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        regionRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(regionRow, "终止行号").Grid_Column(0).VerticalAlignment("Center")
        regionRow.Add("ComboBox").Grid_Column(1).Name("RowEndCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")
        CmdEditorForm.Label(regionRow, "终止列号").Grid_Column(3).VerticalAlignment("Center")
        regionRow.Add("ComboBox").Grid_Column(4).Name("ColEndCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        mark := body.Add("Grid").Name("MarkRow").Grid_Row(6).Grid_ColumnSpan(5).Visibility("Collapsed")
        mark.Rows("36", "36", "36")
        mark.Cols(CmdEditorForm.PairColumns()*)
        for field in [["条件", "MarkOperator", 0, 0], ["标记类别", "MarkWhen", 1, 0], ["换色范围", "MarkScope", 1, 3]] {
            CmdEditorForm.Label(mark, field[1]).Name(field[2] "Label").Grid_Row(field[3]).Grid_Column(field[4]).VerticalAlignment("Center")
            mark.Add("ComboBox").Name(field[2]).Grid_Row(field[3]).Grid_Column(field[4] + 1).Height(26).VerticalAlignment("Center")
        }
        CmdEditorForm.Label(mark, "匹配值").Name("MarkValueLabel").Grid_Column(3).VerticalAlignment("Center")
        mark.Add("TextBox").Name("MarkValue").Grid_Column(4).Style("{StaticResource RmtSingleLineTextBox}").Height(26).VerticalAlignment("Center")
        CmdEditorForm.Label(mark, "正则表达式").Name("MarkRegexLabel").Grid_Column(0).VerticalAlignment("Center")
        mark.Add("TextBox").Name("MarkRegex").Grid_Column(1).Grid_ColumnSpan(4).Style("{StaticResource RmtSingleLineTextBox}").Height(26).VerticalAlignment("Center")
        CmdEditorForm.Label(mark, "背景色").Grid_Row(2).Grid_Column(0).VerticalAlignment("Center")
        colors := mark.Add("Grid").Grid_Row(2).Grid_Column(1)
        colors.Cols("*", "Auto")
        colors.Add("TextBox").Name("MarkColor").Style("{StaticResource RmtSingleLineTextBox}").Height(26).VerticalAlignment("Center")
        colors.Add("Button").Grid_Column(1).Name("PickMarkColor").Width(36).Height(26).Margin("6,0,0,0").Padding("0").ToolTip(GetLang("背景色"))
            .Add("Border").Name("MarkSwatch").Width(24).Height(16).CornerRadius(2)

        ; 行6：结果（去掉结果保存标题和边框）
        resultRow := body.Add("Grid").Name("ResultRow").Grid_Row(6).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        resultRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth, 0)
        CmdEditorForm.Label(resultRow, "结果").Grid_Column(0).VerticalAlignment("Center")
        st := resultRow.Add("ComboBox").Grid_Column(1).Name("SaveTypeCombo").Height(26).MinHeight(26).VerticalAlignment("Center")
        st.Add("ComboBoxItem").Content(GetLang("变量"))
        st.Add("ComboBoxItem").Content(GetLang("数组"))
        resultRow.Add("ComboBox").Grid_Column(3).Name("SaveNameCombo").Height(26).MinHeight(26).IsEditable("True").VerticalAlignment("Center")

        ; 行7：写入内容（白底框 + 右上角悬浮编辑，打开文本构造）/ 写入数组
        writeRow := body.Add("Grid").Name("WriteContentRow").Grid_Row(7).Grid_ColumnSpan(5)
            .Height(64).MinHeight(64).Visibility("Collapsed")
        writeRow.Add("TextBox").Name("ContentCon").Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("64")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        if (excel)
            CmdEditorForm.OutputVariablePlaceholder(writeRow, "ContentCon", GetLang("写入的内容"), 0)
                .VerticalAlignment("Top").Margin("7,5,30,0").FontSize(CmdEditorForm.FontSize())
        contentEditBtn := writeRow.Add("Button").Name("BtnContentEdit").Width("22").Height("22").MinHeight("22").Padding("0")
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
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 140))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, this.CmdKey == "Excel" ? "#指令手册/Excel" : "#指令手册/文件读写", ObjBindMethod(this, "TriggerMacro"))
        this.ui.OnEvent("OperTypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefreshType"))
        this.ui.OnEvent("OperModeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefreshOperMode"))
        this.ui.OnEvent("MarkOperator", "SelectionChanged", ObjBindMethod(this, "OnMarkOperator"))
        this.ui.OnEvent("MarkColor", "TextChanged", ObjBindMethod(this, "PreviewMarkColor"))
        this.ui.OnEvent("PickMarkColor", "Click", ObjBindMethod(this, "PickMarkColor"))
        this.ui.OnEvent("BtnSelectFile", "Click", ObjBindMethod(this, "OnSelectPathBtnClick"))
        this.ui.OnEvent("BtnContentEdit", "Click", ObjBindMethod(this, "OpenContentEditor"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
        this._syncing := false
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
        key := GetLangKey(textOnly)
        if (key == "Excel")
            this.CmdKey := "Excel"
        else if (key == "文件读写")
            this.CmdKey := "文件读写"
    }

    _OperTypes() {
        extra := IsObject(this.Data) ? this.Data.OperType : ""
        return FileIOOperTypes(this.CmdKey == "Excel" ? "excel" : "file", extra)
    }

    _EnsureDefaultOper() {
        if (this.CmdKey == "Excel") {
            if (!FileIOIsExcelType(this.Data.OperType)) {
                this.Data.OperType := "读取Excel"
                this.Data.OperMode := "单元格"
            }
        } else if (!FileIOIsTextType(this.Data.OperType)) {
            this.Data.OperType := "读取文件"
            this.Data.OperMode := "读取全部内容"
        }
    }

    Init(cmd) {
        this._ApplyCmdKeyFromCmd(cmd)
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial(this.CmdKey)
        this._ComboPush("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        if (cmd == "") {
            this._EnsureDefaultOper()
            if (this.CmdKey == "Excel")
                this.Data.Content := ""
        }
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        this.DLVarArr := GetGuiVarArr("count")
        this.DLArrayArr := GetArrayVariableNames()

        this._SetDDL("OperTypeCombo", this._OperTypes(), GetLang(this.Data.OperType))
        this._SetDDL("EncodingCombo", GetLangArr(MySoftData.FileEncodingArr), GetEncodingDisplayName(this.Data.Encoding))
        ; 路径下拉给的是 {变量} 形式：选中即得到可被 GetReplaceVarText 解析的完整占位符
        this._SetCombo("FilePathCombo", GetGuiVarReferences("clipboard"), TranslateBuiltinVarReferences(this.Data.FilePath, true))
        this._ComboPush("ContentCon", "Text", GetLangStr(this.Data.Content, 1))
        this._SetDDL("SaveTypeCombo", GetLangArr(["变量", "数组"]), GetLang(this.Data.SaveType))
        this._SetCombo("SaveNameCombo", GetGuiVarArr(), this.Data.SaveName)

        ModeArr := this.OperModeMap[GetLang(this.Data.OperType)]
        this._SetDDL("OperModeCombo", ModeArr, GetLang(this.Data.OperMode))
        this._markMode := ""
        this._SetDDL("MarkWhen", GetLangArr(ExcelMark.Categories), GetLang(this.Data.MarkWhen))
        this._SetDDL("MarkScope", GetLangArr(ExcelMark.Scopes), GetLang(this.Data.MarkScope))
        this._ComboPush(this.Data.OperMode == "正则匹配" ? "MarkRegex" : "MarkValue", "Text", this.Data.MarkValue)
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
            CurMode := GetLang(this.Data.OperMode)
        } else {
            CurType := this._TypeText()
            CurMode := this._ModeText()
        }
        IsRead := FileIOIsReadType(CurType)
        IsMark := CurType == GetLang("目标标记")
        this._Vis("ModeLabel", !IsMark)
        this._Vis("MatchLabel", IsMark)
        this._Vis("MarkRow", IsMark)
        if (IsMark)
            this.RefreshMark(GetConfigKey(CurMode, ExcelMark.Modes))
        IsWrite := !IsRead && !IsMark
        IsExcel := FileIOIsExcelType(CurType)
        IsText := FileIOIsTextType(CurType)

        IsExcelRange := IsExcel && (CurMode == GetLang("指定行") || CurMode == GetLang("指定列") || CurMode == GetLang("指定区域-行") || CurMode == GetLang("指定区域-列"))
        IsTextRange := IsText && CurMode == GetLang("逐行读取")
        IsExcelResOnlyVar := IsRead && IsExcel && CurMode == GetLang("单元格")
        IsTextResOnlyVar := IsRead && IsText && (CurMode == GetLang("读取全部内容") || CurMode == GetLang("指定行"))
        IsResOnlyVar := IsExcelResOnlyVar || IsTextResOnlyVar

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
        this._Vis("RegionRow", IsMark || HasExcelRegion)
        this._Vis("ResultRow", HasRes)
        this._Vis("WriteContentRow", HasWriteContent)
        this._Vis("WriteArrRow", HasWriteArr)

        this._SetDDL("SaveTypeCombo", GetLangArr(["变量", "数组"]), IsResOnlyVar ? GetLang("变量") : GetLang("数组"))
        ResArr := IsResOnlyVar ? GetGuiVarArr() : this.DLArrayArr
        curSave := (this._syncing && IsObject(this.Data)) ? this.Data.SaveName : this.ui.Query("SaveNameCombo")
        this._SetCombo("SaveNameCombo", ResArr, curSave)
        if (!this._syncing)
            this._FitToContent()
    }

    OnMarkOperator(*) {
        if (!this._syncing && IsObject(this.ui) && this._TypeText() == GetLang("目标标记"))
            this.RefreshMark(GetConfigKey(this._ModeText(), ExcelMark.Modes))
    }

    RefreshMark(mode) {
        regex := mode == "正则匹配"
        op := this._syncing ? GetLang(this.Data.MarkOperator) : this.ui.Query("MarkOperator")
        if (!regex && this._markMode != mode) {
            this._markMode := mode
            items := GetLangArr(ExcelMark.Operators(mode))
            this._SetDDL("MarkOperator", items, op == "" ? GetLang("等于") : op)
        }
        value := !regex && ExcelMark.NeedsValue(mode, GetConfigKey(op, ExcelMark.Operators(mode)))
        this._Vis("MarkOperator", !regex)
        this._Vis("MarkOperatorLabel", !regex)
        this._Vis("MarkValue", value)
        this._Vis("MarkValueLabel", value)
        this._Vis("MarkRegex", regex)
        this._Vis("MarkRegexLabel", regex)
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
        if (result.Status == "OK" && IsObject(this.ui))
            this.ui.Update("MarkColor", "Text", "#" SubStr(result.Color, -6))
    }

    ReadMarkRule() {
        mode := GetConfigKey(this._ModeText(), ExcelMark.Modes)
        op := mode == "正则匹配" ? "等于" : GetConfigKey(this.ui.Query("MarkOperator"), ExcelMark.Operators(mode))
        return {OperMode: mode, MarkOperator: op, MarkWhen: GetConfigKey(this.ui.Query("MarkWhen"), ExcelMark.Categories),
            MarkScope: GetConfigKey(this.ui.Query("MarkScope"), ExcelMark.Scopes), MarkColor: Trim(this.ui.Query("MarkColor")),
            MarkValue: ExcelMark.NeedsValue(mode, op) ? this.ui.Query(mode == "正则匹配" ? "MarkRegex" : "MarkValue") : ""}
    }

    _FitToContent() {
        if (IsObject(this.ui) && this.Hwnd())
            try this.ui.Update("Window", "SizeToContent", "Height")
    }

    OnSelectPathBtnClick(state := "", ctrl := "", event := "") {
        CurType := this._TypeText()
        IsExcel := FileIOIsExcelType(CurType)
        SymbolStr := IsExcel ? "Excel Files(*.xlsx; *.xls)" : ""
        path := FileSelect(1, , GetLang("选择输入的源文件"), SymbolStr)
        if (path != "")
            this.ui.Update("FilePathCombo", "Text", path)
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
        this.ContentEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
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
        varName := this.ContentEditGui.Query("ContentEditVariCombo")
        if (varName != "") {
            this.ContentEditGui.Update("ContentEditCon", "InsertText", varName)
            this.OnContentEditChange()
        }
    }

    OnContentEditAddValue(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ContentEditGui) || this._contentEditClosed)
            return
        varName := this.ContentEditGui.Query("ContentEditVariCombo")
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
        if (this.ui.Query("FilePathCombo") == "") {
            RmtDialog.Info("文件路径不能为空")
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
            err := ExcelMark.BoundsError(this.ui.Query("RowCombo"), this.ui.Query("ColCombo"), this.ui.Query("RowEndCombo"), this.ui.Query("ColEndCombo"))
            if (err == "")
                err := ExcelMark.RuleError(this.ReadMarkRule())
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
        if (this._TypeText() == GetLang("目标标记") && !this.CheckIfValid())
            return
        CommandStr := this.SaveData()
        RunEditorMacroPreview(CommandStr)

        CurType := this._TypeText()
        IsRead := FileIOIsReadType(CurType)
        if (IsRead) {
            Res := ""
            if (this.Data.SaveType == "变量" && MySoftData.VariableMap.Has(this.Data.SaveName))
                Res := MySoftData.VariableMap[this.Data.SaveName]
            if (this.Data.SaveType == "数组" && MySoftData.ArrayMap.Has(this.Data.SaveName))
                Res := FormatArrayText(MySoftData.ArrayMap[this.Data.SaveName])
            if (Res != "") {
                tip1 := Format(GetLang("变量：{}"), this.Data.SaveName)
                tip2 := Format(GetLang("值：{}"), Res)
                RmtDialog.Info(tip1 "`n" tip2)
            }
        }
    }

    _GenerateRemark(data) {
        return GetLang(data.OperType)
    }

    SaveData(commitRemark := false) {
        this.Data.OperType := FileIONormType(this._TypeText())
        this.Data.Encoding := GetAhkEncodingName(this.ui.Query("EncodingCombo"))
        this.Data.FilePath := TranslateBuiltinVarReferences(this.ui.Query("FilePathCombo"))
        this.Data.OperMode := GetLangKey(this._ModeText())
        if (this.Data.OperType == "目标标记") {
            for key, value in this.ReadMarkRule().OwnProps()
                this.Data.%key% := value
        }
        this.Data.TextRowVar := GetLangKey(this.ui.Query("TextRowCombo"))
        this.Data.NameOrSerial := TranslateBuiltinVarReferences(this.ui.Query("NameOrSerialCon"))
        this.Data.RowVar := GetLangKey(this.ui.Query("RowCombo"))
        this.Data.ColVar := GetLangKey(this.ui.Query("ColCombo"))
        this.Data.RowEndVar := GetLangKey(this.ui.Query("RowEndCombo"))
        this.Data.ColEndVar := GetLangKey(this.ui.Query("ColEndCombo"))

        this.Data.Content := GetLangStr(this.ui.Query("ContentCon"), 2)
        this.Data.ArrName := this.ui.Query("WriteArrCombo")

        this.Data.SaveType := GetLangKey(this.ui.Query("SaveTypeCombo"))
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
