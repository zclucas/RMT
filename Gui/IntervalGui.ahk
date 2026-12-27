#Requires AutoHotkey v2.0

; =====================================================================
; 间隔编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class IntervalGui {
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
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
        title := this.ParentTile GetLang("间隔编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; Auto：切换固定/随机显隐时间B时，SizeToContent=Height 跟着收高/长高
        main.Rows(titleHeight, "Auto")

        ; 不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        ; 时间B：Grid 行 Auto（Collapsed 收成 0），行内 Height=36 与上下固定行同间隔
        body.Rows("36", "36", "36", "Auto", "28", "44")
        body.Cols(CmdEditorForm.SingleColumns()*)

        CmdEditorForm.Label(body, "备注").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(0).Grid_Column(1).Name("RemarkCon").Height(26).MinHeight(26)
            .VerticalAlignment("Center").Style("{StaticResource RmtSingleLineTextBox}")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        CmdEditorForm.Label(body, "间隔模式").Grid_Row(1).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        combo := body.Add("ComboBox").Grid_Row(1).Grid_Column(1).Name("TypeCombo").Height(26).MinHeight(26).SelectedIndex("0")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        combo.Add("ComboBoxItem").Content(GetLang("固定")).Tag("1")
        combo.Add("ComboBoxItem").Content(GetLang("随机")).Tag("2")

        CmdEditorForm.Label(body, "时间A").Grid_Row(2).Grid_Column(0).Name("TimeTip1")
            .ToolTip(GetLang("等待的毫秒数；随机模式下为最短时长。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("ComboBox").Grid_Row(2).Grid_Column(1).Name("TimeVarCon1").Height(26).MinHeight(26).IsEditable("True")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        timeRow2 := body.Add("Grid").Name("TimeRow2").Grid_Row(3).Grid_ColumnSpan(2)
            .Height(36).MinHeight(36).Visibility("Collapsed")
        timeRow2.Cols(CmdEditorForm.SingleColumns()*)
        CmdEditorForm.Label(timeRow2, "时间B").Grid_Column(0).ToolTip(GetLang("随机等待的最长毫秒数。"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        timeRow2.Add("ComboBox").Grid_Column(1).Name("TimeVarCon2").Height(26).MinHeight(26).IsEditable("True")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        body.Add("TextBlock").Grid_Row(4).Grid_ColumnSpan(2).Text(GetLang("单位：毫秒"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())

        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(2).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        ; 默认 MinContentHeight=280 会把矮布局撑出底空白；固定/随机切换靠 SizeToContent
        ; 单列表单两侧各留 16 DIP。宿主缩放标签列，200 DIP 输入列保持原宽。
        width := 32 + Ceil(CmdEditorForm.LabelWidth() * XAMLHost.GetUiScale()) + CmdEditorForm.FieldWidth
        CmdEditorForm.ApplyWindowSize(this.ui, title, width, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinWidth", width, "MinHeight", titleHeight + 140))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/间隔")
        this.ui.OnEvent("TypeCombo", "SelectionChanged", ObjBindMethod(this, "OnIntervalModeChange"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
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
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    ; 设置可编辑 ComboBox 候选项 + 当前文本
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

    _SelectedIntervalMode() {
        v := IsObject(this.ui) ? this.ui.Query("TypeCombo>SelectedIndex") : ""
        return CmdEnumFromIndex(v, CmdEnumIntervalNames())
    }

    Init(cmd) {
        global MySoftData
        cmd := RMTParseErrHandle(cmd).cmd
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        DLVarArr := VariableInputItems("scalar")
        this.Data := IntervalData()
        SplitSerialTextAndNumbers(cmdArr.Length >= 1 ? cmdArr[1] : "", &textOnly, &numbersOnly)
        if (numbersOnly != "" && MySoftData.DataFileMap.Has(textOnly)) {
            this.Data := GetMacroCMDData(cmdArr[1])
            this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
            this.ui.Update("TypeCombo", "SelectedIndex", CmdEnumZh(this.Data.Type, CmdEnumIntervalNames()) == "随机" ? "1" : "0")
            this._SetCombo("TimeVarCon1", DLVarArr, GetLang(this.Data.Time1))
            this._SetCombo("TimeVarCon2", DLVarArr, GetLang(this.Data.Time2))
        } else if (cmdArr.Length <= 1) {
            this.ui.Update("RemarkCon", "Text", "")
            this.ui.Update("TypeCombo", "SelectedIndex", "0")
            this._SetCombo("TimeVarCon1", DLVarArr, "500")
            this._SetCombo("TimeVarCon2", DLVarArr, "1000")
        } else {
            ; 间隔_时间A_备注  /  间隔_时间A~时间B_备注
            timePart := cmdArr[2]
            remark := ""
            if (cmdArr.Length >= 3) {
                remark := cmdArr[3]
                loop cmdArr.Length - 3
                    remark .= "_" cmdArr[A_Index + 3]
            }
            this.ui.Update("RemarkCon", "Text", remark)
            TimeArr := StrSplit(timePart, "~")
            if (TimeArr.Length <= 1) {
                this.ui.Update("TypeCombo", "SelectedIndex", "0")
                this._SetCombo("TimeVarCon1", DLVarArr, timePart)
                this._SetCombo("TimeVarCon2", DLVarArr, "1000")
            } else {
                this.ui.Update("TypeCombo", "SelectedIndex", "1")
                this._SetCombo("TimeVarCon1", DLVarArr, TimeArr[1])
                this._SetCombo("TimeVarCon2", DLVarArr, TimeArr[2])
            }
        }
        this.OnIntervalModeChange()
    }

    ; 间隔_时间A_备注  /  间隔_时间A~时间B_备注
    GetCmdStr() {
        time1 := VariableInputText(this.ui.Query("TimeVarCon1"))
        timePart := this._SelectedIntervalMode() == "随机" ? time1 "~" VariableInputText(this.ui.Query("TimeVarCon2")) : time1
        return CorrectRemark(GetLang("间隔") "_" timePart, Trim(this.ui.Query("RemarkCon")))
    }

    OnIntervalModeChange(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        showTime2 := this._SelectedIntervalMode() == "随机"
        this.ui.Update("TimeRow2", "Visibility", showTime2 ? "Visible" : "Collapsed")
        ; 显隐时间B后按内容定高（最大化/拖边后若已 Manual，写回才会跟着变）
        try this.ui.Update("Window", "SizeToContent", "Height")
    }

    OnClickSureBtn(state, ctrl, event) {
        if (this.SureBtnAction == "")
            return

        timeText := this.ui.Query("TimeVarCon1")
        if (IsNumber(timeText)) {
            if (IsFloat(timeText) || timeText < 0) {
                RmtDialog.Info(GetLang("请输入大于0的整数"))
                return
            }
        }

        if (this._SelectedIntervalMode() == "随机") {
            timeText := this.ui.Query("TimeVarCon2")
            if (IsNumber(timeText)) {
                if (IsFloat(timeText) || timeText < 0) {
                    RmtDialog.Info(GetLang("请输入大于0的整数"))
                    return
                }
            }

            if (IsNumber(this.ui.Query("TimeVarCon1")) && IsNumber(this.ui.Query("TimeVarCon2"))) {
                if (this.ui.Query("TimeVarCon1") >= this.ui.Query("TimeVarCon2")) {
                    RmtDialog.Info(GetLang("时间A 需要小于 时间B"))
                    return
                }
            }
        }

        action := this.SureBtnAction
        action(this.GetCmdStr())
        this._CloseWindow()
    }
}
