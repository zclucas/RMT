#Requires AutoHotkey v2.0

; =====================================================================
; 运算子编辑器 —— XAML 迁移版（嵌套编辑器）
; 公开接口保持：ShowGui(Index, ExpressStr) / Gui / SureBtnAction
;   / OwnerHwnd / ParentTile / Index
; 调用方：Gui/OperationGui.ahk:229-245、Gui/MacroGraph/MacroGraphFormal.ahk:569-582
; =====================================================================

class OperationSubGui {
    __new() {
        this.ParentTile := ""
        this.Gui := ""
        this.ui := ""
        this.OwnerHwnd := ""
        this.SureBtnAction := ""
        this.Index := 0
        this.DLVariableArr := []
        this._closed := true
        ; 运算符：符号 / 控件名 / hover 提示
        this._OpBtnPairs := [
            ["+", "BtnOpAdd", "+（加）"], ["-", "BtnOpSub", "-（减）"], ["*", "BtnOpMul", "*（乘）"],
            ["/", "BtnOpDiv", "/（除）"], ["%", "BtnOpMod", "%（取余）"],
            ["^", "BtnOpPow", "^（乘方）"], ["(", "BtnOpLParen", "(（左括号）"], [")", "BtnOpRParen", ")（右括号）"]]
        ; 数值处理：Fluent/符号 / 控件名 / 函数名 / hover / 双参 / 字体
        fluent := "Segoe Fluent Icons, Segoe MDL2 Assets"
        symbol := "Segoe UI Symbol, Segoe UI, " fluent
        this._NumProcPairs := [
            ["≈", "BtnNumRound", "round", "四舍五入取整", false, symbol],
            [Chr(0xE74A), "BtnNumCeil", "ceil", "向上取整", false, fluent],
            [Chr(0xE74B), "BtnNumFloor", "floor", "向下取整", false, fluent],
            ["|x|", "BtnNumAbs", "abs", "绝对值", false, "Segoe UI, " fluent],
            [GetLang("最大值"), "BtnNumMax", "max", "最大值", true, ""],
            [GetLang("最小值"), "BtnNumMin", "min", "最小值", true, ""]]
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(Index, ExpressStr) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)   ; XAML 窗口不支持隐藏复用：关旧重建
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(Index, ExpressStr)
        CmdEditorForm.Open(this.ui, XamlWin.Owner(this))
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        this._tab := 1
        this._numericNames := Map()
        title := this.ParentTile GetLang("表达式")
        this._title := title
        titleHeight := "30"
        btnStyle := XamlFluentButtonStyle()
        okStyle := XamlFluentPrimaryButtonStyle()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        main._IsCommandEditor := true
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        ; === 内容 ===
        root := main.Add("StackPanel").Grid_Row(1).Margin("12,8,12,10")
        tabs := root.Add("Grid").Cols("*", "6", "*", "6", "*").Margin("0,0,0,8")
            .InjectResources(StrReplace(XamlTabOptionStyle(false), "ToggleButton", "RadioButton"))
        for i, label in ["常用", "坐标", "时间"]
            tabs.Add("RadioButton").Name("ExprTab" i).GroupName("ExprTabs").Grid_Column(2 * i - 2)
                .Style("{StaticResource SetTabButton}").Margin("0").Content(GetLang(label))
                .IsChecked(i == 1 ? "True" : "False")
        ; 隐藏页保留测量高度，切换时不移动底部按钮，也不清空草稿。
        pages := root.Add("Grid")
        body := pages.Add("StackPanel").Name("ExprPage1")
        this._BuildCoordinates(pages.Add("StackPanel").Name("ExprPage2").Visibility("Hidden"))
        this._BuildTime(pages.Add("StackPanel").Name("ExprPage3").Visibility("Hidden"))

        ; 当前运算表达式（可编辑）+ 右侧清空
        body.Add("TextBlock").Text(GetLang("当前运算表达式（可编辑）")).Foreground("{DynamicResource TextMain}").FontSize("12")
        exprRow := body.Add("Grid").Margin("0,4,0,0")
        exprRow.Cols("*", "6", "26")
        exprRow.Add("TextBox").Name("ExpressionCon").Grid_Column(0).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").Padding("4,0").FontSize("11")
            .Style("{StaticResource RmtSingleLineTextBox}")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        clearExpr := exprRow.Add("Button").Name("BtnClearExpr").Grid_Column(2).Width(26).Height(26).MinHeight(26)
            .Content(Chr(0xE74D)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12")
            .Cursor("Hand").ToolTip(GetLang("清空")).Padding("0")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
            .Foreground("{DynamicResource ErrorColor}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        clearExpr.InjectResources(btnStyle)

        ; 变量：下拉框 + 添加（紧挨表达式下方）
        varRow := body.Add("StackPanel").Orientation("Horizontal").Margin("0,8,0,0")
        CmdEditorForm.Label(varRow, "变量").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        varRow.Add("ComboBox").Name("OperaVariableCon").Width(CmdEditorForm.FieldWidth).Height(26).MinHeight(26).Margin("8,0,0,0")
            .VerticalContentAlignment("Center").FontSize("11")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        addVarBtn := varRow.Add("Button").Name("BtnAddVariable").Content(GetLang("添加")).Width(52).Height(26).MinHeight(26).Margin("8,0,0,0").Cursor("Hand")
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
        addVarBtn.InjectResources(btnStyle)

        ; 运算符：单行正方形按钮
        body.Add("TextBlock").Text(GetLang("运算符")).Margin("0,8,0,0").Foreground("{DynamicResource TextMain}").FontSize("12")
        opRow := body.Add("StackPanel").Orientation("Horizontal").Margin("0,4,0,0")
        for pair in this._OpBtnPairs {
            opBtn := opRow.Add("Button").Name(pair[2]).Content(pair[1]).Width(30).Height(30).MinHeight(30).Margin("0,0,6,0")
                .Cursor("Hand").ToolTip(GetLang(pair[3])).Padding("0")
                .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
                .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            opBtn.InjectResources(btnStyle)
        }

        ; 数值处理：符号按钮；最大值/最小值用文本
        body.Add("TextBlock").Text(GetLang("数值处理")).Margin("0,8,0,0").Foreground("{DynamicResource TextMain}").FontSize("12")
        numRow := body.Add("StackPanel").Orientation("Horizontal").Margin("0,4,0,0")
        for pair in this._NumProcPairs {
            isText := (pair[2] == "BtnNumMax" || pair[2] == "BtnNumMin")
            btn := numRow.Add("Button").Name(pair[2]).Content(pair[1]).Height(30).MinHeight(30).Margin("0,0,6,0")
                .Cursor("Hand").ToolTip(GetLang(pair[4])).Padding(isText ? "8,0" : "0")
                .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
                .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            if (isText)
                btn.FontSize("11")
            else
                btn.Width(30).FontFamily(pair[6]).FontSize("13")
            btn.InjectResources(btnStyle)
        }

        ; 底部：计算结果（与确定同款）+ 确定，间距 50px
        btnRow := root.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,12,0,0")
        calcBtn := btnRow.Add("Button").Name("BtnCalcResult").Content(GetLang("计算结果"))
            .Width(100).Height(32).MinHeight(32).Margin("0,0,50,0").Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(13).FontWeight("Bold")
        calcBtn.InjectResources(okStyle)
        AddCmdOkBtn(btnRow, "BtnSure")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.Gui := this.ui   ; 兼容访问器：外部仅做空判断（MacroGraphFormal.ahk:576）
        CmdEditorForm.ApplyWindowSize(this.ui, title, 448, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        for pair in this._OpBtnPairs
            this.ui.OnEvent(pair[2], "Click", this.OnClickOperatorBtn.Bind(this, pair[1]))
        for pair in this._NumProcPairs
            this.ui.OnEvent(pair[2], "Click", this.OnClickNumProcBtn.Bind(this, pair[3], pair[5]))
        for i in [1, 2, 3]
            this.ui.OnEvent("ExprTab" i, "Click", this._SelectTab.Bind(this, i))
        this.ui.OnEvent("TimeSource", "SelectionChanged", XamlWin.BindCurrent(this, "_SyncTimeSource"))
        refresh := XamlWin.BindCurrent(this, "_RefreshPreview")
        for field in ["Point1X", "Point1Y", "Point2X", "Point2Y", "StampLeft", "StampRight"] {
            this.ui.OnEvent(field, "TextChanged", refresh)
            this.ui.OnEvent(field, "SelectionChanged", refresh)
        }
        loop 3
            this.ui.OnEvent("ClockPart" A_Index, "TextChanged", refresh)
        this.ui.OnEvent("TimeOperator", "SelectionChanged", refresh)
        this.ui.OnEvent("BtnClearExpr", "Click", ObjBindMethod(this, "OnClearExprClick"))
        this.ui.OnEvent("BtnAddVariable", "Click", ObjBindMethod(this, "OnVariableChanged"))
        this.ui.OnEvent("BtnCalcResult", "Click", ObjBindMethod(this, "OnCalculateResultBtnClick"))
        this.ui.OnEvent("BtnSure", "Click", ObjBindMethod(this, "OnClickSureBtn"))
    }

    _Field(page, label, rowName := "", hidden := false) {
        row := page.Add("Grid").Cols(CmdEditorForm.LabelWidth(), "*").Margin("0,4")
        if (rowName != "")
            row.Name(rowName)
        if (hidden)
            row.Visibility("Hidden")
        CmdEditorForm.Label(row, label)
        return row.Add("Grid").Grid_Column(1)
    }

    _VariableField(parent, name, options) {
        combo := CmdEditorForm.Combo(parent, name, true)
        for value in options {
            ; 全角数字也可能是合法变量名，选择后优先保留引用。
            if (this._IsNumericName(value))
                this._numericNames[value] := true
            CmdEditorForm.ComboItem(combo, value)
        }
        return combo
    }

    _BuildCoordinates(page) {
        options := Map("X", GetGuiVarArr("x"), "Y", GetGuiVarArr("y"))
        for i, label in ["起始坐标", "终止坐标"] {
            row := this._Field(page, label).Cols("Auto", "*", "Auto", "*")
            for j, axis in ["X", "Y"] {
                row.Add("TextBlock").Text(axis).Grid_Column(2 * j - 2).VerticalAlignment("Center")
                    .Margin(j == 1 ? "0,0,6,0" : "12,0,6,0").Foreground("{DynamicResource TextSub}")
                this._VariableField(row, "Point" i axis, options[axis]).Grid_Column(2 * j - 1)
            }
        }
        this._PreviewRow(page, "DistancePreview")
        page.Add("TextBlock").Text(GetLang("计算两点直线距离，结果保留两位小数。"))
            .TextWrapping("Wrap").Margin("0,8,0,0").Foreground("{DynamicResource TextSub}")
    }

    _BuildTime(page) {
        source := CmdEditorForm.Combo(this._Field(page, "来源类型"), "TimeSource").SelectedIndex(0)
        for label in ["时刻", "时间戳"]
            source.Add("ComboBoxItem").Content(GetLang(label))
        input := page.Add("Grid")
        clock := this._Field(input, "时刻", "ClockRow").Cols("*", "Auto", "*", "Auto", "*")
            .ToolTip(GetLang("按宏运行当天的时刻转换为毫秒时间戳。"))
        for i, label in ["时", "分", "秒"] {
            if (i > 1)
                clock.Add("TextBlock").Text(":").Grid_Column(i * 2 - 3).Margin("6,0").VerticalAlignment("Center")
                    .Foreground("{DynamicResource TextMain}")
            CmdEditorForm.TextBox(clock, "ClockPart" i).Grid_Column(i * 2 - 2)
                .Text("00").MaxLength(2).TextAlignment("Center").ToolTip(GetLang(label))
        }
        stamps := GetGuiVarArr("timeVars", "timestamp", "custom")
        first := this._Field(input, "时间戳", "StampRow", true)
        this._VariableField(first, "StampLeft", stamps).ToolTip(GetLang("填写毫秒时间戳或选择时间变量。"))
        op := CmdEditorForm.Combo(this._Field(page, "运算符"), "TimeOperator").SelectedIndex(0)
        op.Add("ComboBoxItem").Content("+  " GetLang("加"))
        op.Add("ComboBoxItem").Content("−  " GetLang("减"))
        last := this._Field(page, "时间戳")
        this._VariableField(last, "StampRight", stamps).ToolTip(GetLang("填写毫秒时间戳或选择时间变量。"))
        CmdEditorForm.OutputVariablePlaceholder(last, "StampRight", "60000", 0)
        this._PreviewRow(page, "TimePreview")
    }

    _PreviewRow(page, name) {
        this._Field(page, "结果").Add("Border").CornerRadius(4).Background("{DynamicResource EditHoverBg}")
            .Padding("8,5").Add("TextBlock").Name(name).Text("—").FontWeight("SemiBold")
            .Foreground("{DynamicResource TextMain}").TextTrimming("CharacterEllipsis")
    }

    _RefreshPreview(*) {
        if (this._tab == 1 || !IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        text := "—"
        try {
            expr := this._Expression()
            value := EvaluateExpression(expr, , true, &count)
            text := count ? GetLang("运行时计算") : value
        }
        this.ui.Update(this._tab == 2 ? "DistancePreview" : "TimePreview", "Text", text)
    }

    _SelectTab(index, *) {
        this._tab := index
        updates := []
        loop 3
            updates.Push({ControlName: "ExprPage" A_Index, PropertyName: "Visibility", Value: A_Index == index ? "Visible" : "Hidden"})
        updates.Push({ControlName: "ExprTab" index, PropertyName: "IsChecked", Value: "True"})
        this.ui.BatchUpdate(updates)
        this._RefreshPreview()
    }

    _SyncTimeSource(*) {
        if (!IsObject(this.ui))
            return
        stamp := this.ui.Query("TimeSource>SelectedIndex") == 1
        this.ui.Update("ClockRow", "Visibility", stamp ? "Hidden" : "Visible")
        this.ui.Update("StampRow", "Visibility", stamp ? "Visible" : "Hidden")
        this._RefreshPreview()
    }

    _Operand(input) {
        value := Trim(input)
        if (value == "")
            throw ValueError("请输入变量名或数值")
        if (RegExMatch(value, "^\{[^{}]+\}$"))
            return value
        if (this._numericNames.Has(value))
            return "{" value "}"
        number := NormalizeOperationSymbols(value)
        if (RegExMatch(number, "^" this._NumberPattern "$"))
            return number
        if (RegExMatch(value, "[{}\r\n]"))
            throw ValueError("表达式错误：变量引用格式不正确")
        return "{" value "}"
    }

    _NumberPattern := "[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?"

    _IsNumericName(value) {
        return RegExMatch(value, "[０-９＋－．−]") && RegExMatch(NormalizeOperationSymbols(value), "^" this._NumberPattern "$")
    }

    _RestoreOperand(value) {
        name := Trim(value, "{}")
        ; 没有出现在当前候选列表的变量也必须能原样保存。
        return this._IsNumericName(name) ? value : name
    }

    _Expression() {
        if (this._tab == 1)
            return this.ui.Query("ExpressionCon")
        if (this._tab == 2) {
            values := this.ui.Query("Point1X", "Point1Y", "Point2X", "Point2Y")
            return "distance(" this._Operand(values["Point1X"]) "," this._Operand(values["Point1Y"]) ","
                . this._Operand(values["Point2X"]) "," this._Operand(values["Point2Y"]) ")"
        }
        values := this.ui.Query("TimeSource>SelectedIndex", "TimeOperator>SelectedIndex",
            "ClockPart1", "ClockPart2", "ClockPart3", "StampLeft", "StampRight")
        if (values["TimeSource>SelectedIndex"] == 1)
            left := "timestamp(" this._Operand(values["StampLeft"]) ")"
        else {
            parts := []
            loop 3 {
                part := NormalizeOperationSymbols(Trim(values["ClockPart" A_Index]))
                if (!RegExMatch(part, "^\d{1,2}$"))
                    throw ValueError("时刻格式应为 00:00:00 至 23:59:59")
                parts.Push(Integer(part))
            }
            left := Format("clock({},{},{})", parts*)
        }
        op := values["TimeOperator>SelectedIndex"] == 1 ? "-" : "+"
        return left op this._Operand(values["StampRight"])
    }

    ; 仅识别表单生成的完整表达式，自由组合或嵌套函数仍由常用页编辑。
    _RestorePage(expr) {
        operand := "(\{[^{}]+\}|" this._NumberPattern ")"
        if (RegExMatch(expr, "^distance\(" operand "," operand "," operand "," operand "\)$", &m)) {
            for i, field in ["Point1X", "Point1Y", "Point2X", "Point2Y"]
                this.ui.Update(field, "Text", this._RestoreOperand(m[i]))
            return 2
        }
        if (RegExMatch(expr, "^clock\((\d{1,2}),(\d{1,2}),(\d{1,2})\)([+-])" operand "$", &m)) {
            loop 3
                this.ui.Update("ClockPart" A_Index, "Text", Format("{:02}", Integer(m[A_Index])))
            op := m[4], right := m[5]
        } else if (RegExMatch(expr, "^timestamp\(" operand "\)([+-])" operand "$", &m)) {
            this.ui.Update("TimeSource", "SelectedIndex", "1")
            this.ui.Update("StampLeft", "Text", this._RestoreOperand(m[1]))
            op := m[2], right := m[3]
        } else
            return 1
        this.ui.Update("TimeOperator", "SelectedIndex", op == "-" ? "1" : "0")
        this.ui.Update("StampRight", "Text", this._RestoreOperand(right))
        return 3
    }

    Init(Index, ExpressStr) {
        this.DLVariableArr := GetGuiVarArr("number")
        this.Index := Index

        ; 初始化变量列表下拉框（每次打开都重建，等价原生 Delete+Add+Text）
        this.ui.Update("OperaVariableCon", "ClearItems", "")
        for item in this.DLVariableArr {
            if (item == "")
                continue
            this.ui.Update("OperaVariableCon", "AddItem", item)
        }
        if (this.DLVariableArr.Length > 0)
            this.ui.Update("OperaVariableCon", "Text", this.DLVariableArr[1])
        ; 设置表达式（每次打开都要设置）
        this.ui.Update("ExpressionCon", "Text", ExpressStr)
        this._tab := this._RestorePage(ExpressStr)
        if (this._tab != 1)
            this._SelectTab(this._tab)
        if (this._tab == 1)
            try this.ui.Update("ExpressionCon", "Focus", "True")
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this._SyncTimeSource()
    }

    OnWindowClosing(state, ctrl, event) {
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this.Gui := ""
        this._closed := true
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this.Gui := ""
        this._closed := true
    }

    OnClickOperatorBtn(Symbol, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        expr := this.ui.Query("ExpressionCon")
        this.ui.Update("ExpressionCon", "Text", expr Symbol)
    }

    ; 数值处理：用函数包裹当前表达式；max/min 第二参默认 10
    OnClickNumProcBtn(fnName, dualArg, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        expr := this.ui.Query("ExpressionCon")
        if (expr == "")
            expr := "0"
        if (dualArg)
            this.ui.Update("ExpressionCon", "Text", fnName "(" expr ",10)")
        else
            this.ui.Update("ExpressionCon", "Text", fnName "(" expr ")")
    }

    OnClearExprClick(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        this.ui.Update("ExpressionCon", "Text", "")
        try this.ui.Update("ExpressionCon", "Focus", "True")
    }

    OnVariableChanged(state := "", ctrl := "", event := "") {
        ; 当用户选择变量时，自动添加到表达式
        if (!IsObject(this.ui))
            return
        VarName := this.ui.Query("OperaVariableCon")
        if (VarName != "") {
            currentExpr := this.ui.Query("ExpressionCon")
            this.ui.Update("ExpressionCon", "Text", currentExpr "{" VarName "}")
        }
    }

    OnCalculateResultBtnClick(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        try expression := this._Expression()
        catch Error as e {
            RmtDialog.Info(GetLang(e.Message))
            return
        }
        if (IsOperationExpressionBlank(expression)) {
            RmtDialog.Info(GetLang("表达式不能为空"))
            return
        }

        variableCount := 0
        try {
            result := EvaluateExpression(expression, , true, &variableCount)
            if (variableCount > 0) {
                result := EvaluateExpression(expression)
                RmtDialog.Info(Format("{}：{}", GetLang("假定所有变量均为10，计算结果"), result) "`n"
                    GetLang("提示：实际运行时会使用真实的变量值"))
            } else {
                RmtDialog.Info(Format(GetLang("计算结果：{}"), result))
            }
        } catch OperationExpressionSyntaxError as e {
            RmtDialog.Info(Format(GetLang("表达式语法错误：{}"), GetLang(e.Message)))
        } catch Error as e {
            if (variableCount > 0)
                RmtDialog.Info(Format(GetLang("假定所有变量均为10，无法计算：{}"), GetLang(e.Message)) "`n"
                    GetLang("提示：实际运行时会使用真实的变量值"))
            else
                RmtDialog.Info(Format(GetLang("表达式计算失败：{}"), GetLang(e.Message)))
        }
    }

    OnClickSureBtn(state := "", ctrl := "", event := "") {
        if (this.SureBtnAction == "")
            return

        try {
            expression := this._Expression()
            EvaluateExpression(expression, , true)
        } catch Error as e {
            message := (e is OperationExpressionSyntaxError) ? "表达式语法错误：{}" : "表达式计算失败：{}"
            RmtDialog.Info(Format(GetLang(message), GetLang(e.Message)))
            return
        }

        action := this.SureBtnAction
        action(this.Index, expression)
        this._CloseWindow()
    }
}
