#Requires AutoHotkey v2.0

; =====================================================================
; 数组编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class ArrayGui {
    static ActionKeys := ["创建", "克隆", "删除", "包含", "取值", "赋值", "插入", "追加", "移除", "移除最后", "反转", "长度"]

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
        this.InitEditGui := ""
        this._initEditClosed := true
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
        this.OnRefresh()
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
        title := this.ParentTile GetLang("数组编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; Auto：切换操作类型显隐行时，SizeToContent=Height 才能跟着收高/长高
        main.Rows(titleHeight, "Auto")

        ; === 标题栏：不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容：与输入窗同 PairColumns / 行高 36；动态行 Auto+行内定高，Collapsed 收 0 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        body.Rows("36", "36", "Auto", "Auto", "Auto", "Auto", "44")
        body.Cols(CmdEditorForm.PairColumns()*)

        ; 行0：数组操作 + 备注
        CmdEditorForm.Label(body, "数组操作").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        tc := body.Add("ComboBox").Grid_Row(0).Grid_Column(1).Name("TypeCombo").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SnapsToDevicePixels("True")
        for t in GetLangArr(ArrayGui.ActionKeys)
            tc.Add("ComboBoxItem").Content(t)
        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(3).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(0).Grid_Column(4).Name("RemarkCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .VerticalContentAlignment("Center").Padding("2,0").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")
            .Style("{StaticResource RmtSingleLineTextBox}")

        ; 行1：数组名 + 子数组 / 创建勾选
        CmdEditorForm.Label(body, "数组名").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("NameCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .SnapsToDevicePixels("True")
        subArrayRow := body.Add("Grid").Name("MainIndexRow").Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2)
            .VerticalAlignment("Center").Visibility("Collapsed")
        CmdEditorForm.SubArrayField(subArrayRow, "UseSubArray", "MainIndexCon", CmdEditorForm.FontSize())
            .Height(26).MinHeight(26).HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .VerticalContentAlignment("Center")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")
        body.Add("CheckBox").Grid_Row(1).Grid_Column(3).Grid_ColumnSpan(2).Name("IsIgnoreExist")
            .Content(GetLang("如果数组存在则不改变数据")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").Visibility("Collapsed")

        ; 行2：初始数据（整行 Collapsed；多行框 56，无额外 Margin，避免行距不齐）
        initRow := body.Add("Grid").Name("InitArrRow").Grid_Row(2).Grid_ColumnSpan(5)
            .Height(56).MinHeight(56).Visibility("Collapsed")
        initRow.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(initRow, "初始数据").Name("InitArrLabel").Grid_Column(0)
            .VerticalAlignment("Top").Margin("0,6,0,0").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            .ToolTip(GetLang("逗号分割；[ ] 表示子数组；\\ 表示原义字符"))
        initHost := initRow.Add("Grid").Name("InitArrHost").Grid_Column(1)
        initHost.Add("TextBox").Name("InitArrCon").AcceptsReturn("True").TextWrapping("Wrap").Text("1, 2, 3")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("56")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
            .Style("{StaticResource RmtMultiLineTextBox}")
        initEditBtn := initHost.Add("Button").Name("BtnInitEdit").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        initEditBtn.InjectResources(XamlFluentButtonStyle())

        ; 行3：索引（Auto + 行高 36，Collapsed 不占位）
        elementIndexRow := body.Add("Grid").Name("ArgsIndexRow").Grid_Row(3).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        elementIndexRow.Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(elementIndexRow, "索引").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        elementIndexRow.Add("ComboBox").Grid_Column(1).Name("ArgsIndexCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")

        ; 行4：数据（类型占左栏，名称跨右标签+右栏）
        argsDataRow := body.Add("Grid").Name("ArgsDataRow").Grid_Row(4).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        argsDataRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth, 0)
        CmdEditorForm.Label(argsDataRow, "数据").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        at := argsDataRow.Add("ComboBox").Grid_Column(1).Name("ArgsTypeCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")
        at.Add("ComboBoxItem").Content(GetLang("变量或值"))
        at.Add("ComboBoxItem").Content(GetLang("数组"))
        argsDataRow.Add("ComboBox").Grid_Column(3).Grid_ColumnSpan(2).Name("ArgsNameCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")

        ; 行5：结果
        resRow := body.Add("Grid").Name("ResultRow").Grid_Row(5).Grid_ColumnSpan(5)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        resRow.Cols(CmdEditorForm.LabelWidth(), CmdEditorForm.FieldWidth, CmdEditorForm.ColumnGap, CmdEditorForm.FieldWidth, 0)
        CmdEditorForm.Label(resRow, "结果").Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        st := resRow.Add("ComboBox").Grid_Column(1).Name("SaveTypeCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")
        st.Add("ComboBoxItem").Content(GetLang("变量"))
        st.Add("ComboBoxItem").Content(GetLang("数组"))
        resRow.Add("ComboBox").Grid_Column(3).Grid_ColumnSpan(2).Name("SaveNameCon").Height(26).MinHeight(26)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").IsEditable("True")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").SnapsToDevicePixels("True")

        ; 行6：确定（贴底，避免 MinHeight 余量看起来像行距）
        btnRow := body.Add("StackPanel").Grid_Row(6).Grid_ColumnSpan(5).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        ; 默认 MinContentHeight=280 会把矮布局撑出大块底空白；这里按标题+两行+按钮留底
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
        BindCmdEditorChrome(this.ui, 10005, "#指令手册/数组")
        this.ui.OnEvent("TypeCombo", "SelectionChanged", ObjBindMethod(this, "OnRefresh"))
        this.ui.OnEvent("ArgsTypeCon", "SelectionChanged", ObjBindMethod(this, "OnRefreshDataType"))
        this.ui.OnEvent("SaveTypeCon", "SelectionChanged", ObjBindMethod(this, "OnRefreshDataType"))
        this.ui.OnEvent("BtnInitEdit", "Click", ObjBindMethod(this, "OpenInitEditor"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        ui.RunEditorRefresh(XamlWin.BindCurrent(this, "OnRefresh"))
    }

    OnWindowClosing(state, ctrl, event) {
        this._CloseInitEditor()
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
        this._CloseInitEditor()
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
        if (IsObject(this.ui))
            this.ui.Update(name, "Visibility", show ? "Visible" : "Collapsed")
    }

    _ArrayActionText() => IsObject(this.ui) ? this.ui.Query("TypeCombo") : ""

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("数组")
        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        this.DLVariableArr := GetGuiVarReferences("all")
        this.DLArrayArr := GetArrayVariableNames()

        this._SetDDL("TypeCombo", GetLangArr(ArrayGui.ActionKeys), GetLang(this.Data.Type))
        this.ui.Update("IsIgnoreExist", "IsChecked", this.Data.IsIgnoreExist ? "True" : "False")
        this._SetCombo("NameCon", this.DLArrayArr, this.Data.Name)
        useSubArray := this.Data.MainIndex != 0 && this.Data.MainIndex != ""
        this.ui.Update("UseSubArray", "IsChecked", useSubArray ? "True" : "False")
        this._SetCombo("MainIndexCon", VariableInputItems("count"), useSubArray ? GetLang(this.Data.MainIndex) : "1")
        this.ui.Update("InitArrCon", "Text", FormatArrayText(this.Data.InitArr))
        this._SetCombo("ArgsIndexCon", VariableInputItems("count"), GetLang(this.Data.ArgsIndex))
        this._SetDDL("ArgsTypeCon", GetLangArr(["变量或值", "数组"]), GetLang(this.Data.ArgsType))
        this._SetCombo("ArgsNameCon", this.Data.ArgsType == "数组" ? this.DLArrayArr : this.DLVariableArr, this.Data.ArgsType == "数组" ? this.Data.ArgsName : VariableInputText(this.Data.ArgsName, true))
        this._SetDDL("SaveTypeCon", GetLangArr(["变量", "数组"]), GetLang(this.Data.SaveType))
        this._SetCombo("SaveNameCon", GetGuiVarArr(), this.Data.SaveName)
    }

    OnRefresh(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        ui := this.ui
        t := this._ArrayActionText()
        if (this.ui != ui)
            return
        IsCreate := t == GetLang("创建")
        IsClone := t == GetLang("克隆")
        IsDelete := t == GetLang("删除")
        IsContain := t == GetLang("包含")
        IsGet := t == GetLang("取值")
        IsSetValue := t == GetLang("赋值")
        IsInsert := t == GetLang("插入")
        IsAdd := t == GetLang("追加")
        IsRemove := t == GetLang("移除")
        IsRemoveLast := t == GetLang("移除最后")
        IsReverse := t == GetLang("反转")
        IsLength := t == GetLang("长度")
        OnlyResVar := IsLength || IsContain
        OnlyResArr := IsClone || IsReverse
        indexOnly := IsGet || IsRemove
        OnlyArgsData := IsAdd || IsContain
        IsShowRusult := IsGet || IsLength || IsClone || IsRemove || IsRemoveLast || IsContain || IsReverse
        showSubArray := !IsCreate && !IsDelete
        IsShowArgs := IsGet || IsSetValue || IsInsert || IsAdd || IsRemove || IsContain

        this._Vis("MainIndexRow", showSubArray)
        this._Vis("IsIgnoreExist", IsCreate)
        this._Vis("InitArrRow", IsCreate)
        this._Vis("ArgsIndexRow", IsShowArgs && !OnlyArgsData)
        this._Vis("ArgsDataRow", IsShowArgs && !indexOnly)
        this._Vis("ResultRow", IsShowRusult)
        ; 显隐行后重新按内容定高（最大化/拖边后若已 Manual，写回 Height 才会跟着变）
        try this.ui.Update("Window", "SizeToContent", "Height")

        if (OnlyResVar || OnlyResArr) {
            this._SetDDL("SaveTypeCon", GetLangArr(["变量", "数组"]), OnlyResVar ? GetLang("变量") : GetLang("数组"))
            ui.Update("SaveTypeCon", "IsEnabled", "False")
        }
        else {
            ui.Update("SaveTypeCon", "IsEnabled", "True")
        }
        if (this.ui != ui)
            return
        this.OnRefreshDataType()
    }

    OnRefreshDataType(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        ui := this.ui
        values := ui.Query("ArgsTypeCon", "SaveTypeCon", "ArgsNameCon", "SaveNameCon")
        if (this.ui != ui)
            return
        IsArgsVar := values.Get("ArgsTypeCon", "") == GetLang("变量或值")
        IsResVar := values.Get("SaveTypeCon", "") == GetLang("变量")
        ArgsArr := IsArgsVar ? this.DLVariableArr : this.DLArrayArr
        ResArr := IsResVar ? GetGuiVarArr() : this.DLArrayArr
        curArgs := values.Get("ArgsNameCon", "")
        if (!IsArgsVar)
            curArgs := VariableSelectionName(curArgs)
        curSave := values.Get("SaveNameCon", "")
        this._SetCombo("ArgsNameCon", ArgsArr, curArgs)
        this._SetCombo("SaveNameCon", ResArr, curSave)
    }

    _CloseInitEditor() {
        if (IsObject(this.InitEditGui) && !this._initEditClosed) {
            try this.InitEditGui.Update("Window", "Close", "")
            this.InitEditGui := ""
        }
        this._initEditClosed := true
    }

    OpenInitEditor(state := "", ctrl := "", event := "") {
        if (!IsObject(this.InitEditGui) || this._initEditClosed)
            this._BuildInitEditor()
        curText := IsObject(this.ui) ? this.ui.Query("InitArrCon") : ""
        this.InitEditGui.Update("InitEditCon", "Text", curText)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        if (!XamlWin.Open(this.InitEditGui, "", owner))
            this._CloseInitEditor()
    }

    _BuildInitEditor() {
        global MySoftData
        this._CloseInitEditor()
        this._initEditClosed := false
        title := this.ParentTile GetLang("初始数据")
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,8").ClipToBounds("False")
        body.Rows("Auto", "Auto", "48")

        body.Add("TextBox").Grid_Row(0).Name("InitEditCon").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("8,6").FontSize(CmdEditorForm.FontSize())
            .Height("180").MinHeight("140")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
            .Style("{StaticResource RmtMultiLineTextBox}")

        tip := body.Add("StackPanel").Grid_Row(1).Orientation("Vertical").Margin("0,8,0,0")
        tip.Add("TextBlock").Text(GetLang("1. 逗号分割数据")).Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize()).TextWrapping("Wrap")
        tip.Add("TextBlock").Text(GetLang("2. 中括号表示数组数据")).Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize()).TextWrapping("Wrap").Margin("0,2,0,0")
        tip.Add("TextBlock").Text(GetLang("3. 数据中使用\\符号，表示原本的功能")).Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize()).TextWrapping("Wrap").Margin("0,2,0,0")

        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnInitOk")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        owner := (this.Hwnd() ? this.Hwnd() : this.OwnerHwnd)
        this.InitEditGui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", owner)
        CmdEditorForm.ApplyWindowSize(this.InitEditGui, title, 568, owner)
        this.InitEditGui.xaml := StrReplace(this.InitEditGui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.InitEditGui.xaml := StrReplace(this.InitEditGui.xaml, '%resources%', '')

        this.InitEditGui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnInitEditClosing"))
        this.InitEditGui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnInitEditLoad"))
        this.InitEditGui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnInitEditClose"))
        this.InitEditGui.OnEvent("InitEditCon", "TextChanged", ObjBindMethod(this, "OnInitEditChange"))
        this.InitEditGui.OnEvent("BtnInitOk", "Click", ObjBindMethod(this, "OnInitEditClose"))
    }

    OnInitEditLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.InitEditGui)
    }

    OnInitEditClosing(state, ctrl, event) {
        this._initEditClosed := true
        this.InitEditGui := ""
    }

    OnInitEditClose(state := "", ctrl := "", event := "") {
        this._CloseInitEditor()
    }

    OnInitEditChange(state := "", ctrl := "", event := "") {
        if (IsObject(this.InitEditGui) && !this._initEditClosed && IsObject(this.ui))
            this.ui.Update("InitArrCon", "Text", this.InitEditGui.Query("InitEditCon"))
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        CommandStr := this.SaveSubMacroData()
        action := this.SureBtnAction
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    CheckIfValid() {
        t := this._ArrayActionText()
        showResult := t == GetLang("取值") || t == GetLang("长度") || t == GetLang("克隆")
            || t == GetLang("移除") || t == GetLang("移除最后") || t == GetLang("包含") || t == GetLang("反转")
        if (showResult && !CheckVarNameIfValid(this.ui.Query("SaveNameCon")))
            return false
        try ParseArrayText(this.ui.Query("InitArrCon"))
        catch ValueError as e {
            RMTErrorShow(e.Message, RMT_LV_WARN, "数组")
            return false
        }
        return true
    }

    _GenerateRemark(data) {
        remark := ""
        switch data.Type {
            case "创建":
                remark := Format(GetLang("创建{}"), data.Name)
            case "克隆":
                remark := Format(GetLang("克隆{}到{}"), data.Name, data.SaveName)
            case "删除":
                remark := Format(GetLang("删除{}"), data.Name)
            case "包含":
                tip1 := Format(GetLang("{}包含数据{}"), data.Name, data.ArgsName)
                tip2 := Format(GetLang("{}-{}包含数据{}"), data.Name, data.MainIndex, data.ArgsName)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "取值":
                tip1 := Format(GetLang("取值{}-{}到{}"), data.Name, data.ArgsIndex, data.SaveName)
                tip2 := Format(GetLang("取值{}-{}-{}到{}"), data.Name, data.MainIndex, data.ArgsIndex, data.SaveName)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "赋值":
                tip1 := Format(GetLang("{}-{}赋值为{}"), data.Name, data.ArgsIndex, data.ArgsName)
                tip2 := Format(GetLang("{}-{}-{}赋值为{}"), data.Name, data.MainIndex, data.ArgsIndex, data.ArgsName)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "插入":
                tip1 := Format(GetLang("{}-{}插入数据{}"), data.Name, data.ArgsIndex, data.ArgsName)
                tip2 := Format(GetLang("{}-{}-{}插入数据{}"), data.Name, data.MainIndex, data.ArgsIndex, data.ArgsName)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "追加":
                tip1 := Format(GetLang("{}追加数据{}"), data.Name, data.ArgsName)
                tip2 := Format(GetLang("{}-{}追加数据{}"), data.Name, data.MainIndex, data.ArgsName)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "移除":
                tip1 := Format(GetLang("移除{}-{}"), data.Name, data.ArgsIndex)
                tip2 := Format(GetLang("移除{}-{}-{}"), data.Name, data.MainIndex, data.ArgsIndex)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "移除最后":
                tip1 := Format(GetLang("移除{}-最后数据"), data.Name)
                tip2 := Format(GetLang("移除{}-{}最后数据"), data.Name, data.MainIndex)
                remark := data.MainIndex == 0 ? tip1 : tip2
            case "长度":
                tip1 := Format(GetLang("{}长度"), data.Name)
                tip2 := Format(GetLang("{}-{}长度"), data.Name, data.MainIndex)
                remark := data.MainIndex == 0 ? tip1 : tip2
        }
        return remark
    }

    SaveSubMacroData() {
        isCreate := this._ArrayActionText() == GetLang("创建")
        this.Data.IsIgnoreExist := isCreate ? (this.ui.Query("IsIgnoreExist") == "True") : 0
        this.Data.Type := GetConfigKey(this._ArrayActionText(), ArrayGui.ActionKeys)
        this.Data.Name := this.ui.Query("NameCon")
        this.Data.InitArr := ParseArrayText(this.ui.Query("InitArrCon"))
        subArrayIndex := this.ui.Query("UseSubArray") == "True" ? VariableInputText(this.ui.Query("MainIndexCon")) : 0
        this.Data.MainIndex := subArrayIndex == "" ? 1 : subArrayIndex
        this.Data.ArgsIndex := VariableInputText(this.ui.Query("ArgsIndexCon"))
        this.Data.ArgsType := GetConfigKey(this.ui.Query("ArgsTypeCon"), ["变量或值", "数组"])
        if (this.Data.ArgsType == "数组")
            this.Data.ArgsName := VariableSelectionName(this.ui.Query("ArgsNameCon"))
        else
            StoreVariableInput(this.Data, "ArgsName", this.ui.Query("ArgsNameCon"))
        this.Data.SaveType := GetConfigKey(this.ui.Query("SaveTypeCon"), ["变量", "数组"])
        this.Data.SaveName := GetVarName(this.ui.Query("SaveNameCon"))
        RegisterArrayOutputName(this.Data)
        RegisterArrayOutputVariable(this.Data)
        CommandStr := FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark
            , this._GenerateRemark.Bind(this), true)
        SaveMacroCMDData(this.Data)
        return CommandStr
    }
}
