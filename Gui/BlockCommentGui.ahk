#Requires AutoHotkey v2.0

; =====================================================================
; 区块注释编辑器 —— 独立实现（不继承 CommentGui）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class BlockCommentGui {
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.SerialStr := ""
        this.Data := ""
        this._colors := ["#3B82F6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#06B6D4", "#6B7280"]
        this._selectedColor := "#3B82F6"
    }

    ShowGui(cmd) {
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
        CmdEditorForm.Open(this.ui, XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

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
        this._closed := false
        title := this.ParentTile GetLang("区块注释编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时说明框按 MinHeight 定高
        main.Rows(titleHeight, "*")

        ; 不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        ; 标题/颜色固定；说明 * 铺满；确定贴底
        body.Rows("36", "36", "*", "44")

        ; 第 0 行：区块标题
        row0 := CmdEditorForm.Row(body, "").Grid_Row(0).VerticalAlignment("Center")
        CmdEditorForm.Label(row0, "区块标题").Grid_Column(0).VerticalAlignment("Center")
        row0.Add("TextBox").Grid_Column(1).Name("TitleCon").Height(26).MinHeight(26).VerticalAlignment("Center")
            .Style("{StaticResource RmtSingleLineTextBox}")

        ; 第 1 行：区块颜色（可点击色块）
        row1 := CmdEditorForm.Row(body, "").Grid_Row(1).VerticalAlignment("Center")
        CmdEditorForm.Label(row1, "区块颜色").Grid_Column(0).VerticalAlignment("Center")
        swatchPanel := row1.Add("StackPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center")
        for idx, hex in this._colors {
            swatchPanel.Add("Button").Name("ColorBtn_" idx).Width("24").Height("24").Margin("0,0,6,0")
                .Background(hex).BorderBrush("Transparent").BorderThickness("2").Content("")
        }

        ; 第 2 行：区块说明（* 随窗伸缩）
        descGrid := CmdEditorForm.Row(body, "").Grid_Row(2).Margin("0,4,0,4")
        CmdEditorForm.Label(descGrid, "区块说明").Grid_Column(0).VerticalAlignment("Top").Margin("0,4,2,0")
        descGrid.Add("TextBox").Grid_Column(1).Name("DescCon").Style("{StaticResource RmtMultiLineTextBox}")
            .AcceptsReturn("True").TextWrapping("Wrap").MinHeight(100)
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        ; 第 3 行：确定贴底
        btnRow := body.Add("StackPanel").Grid_Row(3).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 540, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 220))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/区块注释")
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        for idx, hex in this._colors {
            this.ui.OnEvent("ColorBtn_" idx, "Click", XamlWin.BindCurrent(this, "OnColorClick", hex))
        }
    }

    OnColorClick(hex, state, ctrl, event) {
        this._selectedColor := hex
        this._UpdateColorSwatches()
    }

    _UpdateColorSwatches() {
        if (!IsObject(this.ui))
            return
        for idx, hex in this._colors {
            isSel := (hex == this._selectedColor)
            this.ui.Update("ColorBtn_" idx, "BorderBrush", isSel ? "{DynamicResource TextMain}" : "Transparent")
        }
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

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("区块注释")
        this.Data := GetMacroCMDData(this.SerialStr)

        if (IsObject(this.ui)) {
            this._selectedColor := (this.Data.Color != "" && RegExMatch(this.Data.Color, "^#[0-9A-Fa-f]{6}$")) ? this.Data.Color : "#3B82F6"
            this._UpdateColorSwatches()
            this.ui.Update("TitleCon", "Text", this.Data.Title)
            this.ui.Update("DescCon", "Text", this.Data.Description)
        }
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveData()
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        action(CommandStr)
        this._CloseWindow()
    }

    CheckIfValid() {
        if (!IsObject(this.ui))
            return false
        return true
    }

    SaveData() {
        this.Data.SerialStr := this.SerialStr
        titleVal := Trim(this.ui.Query("TitleCon"))
        this.Data.Title := titleVal != "" ? titleVal : GetLang("区块注释")
        this.Data.Description := this.ui.Query("DescCon")
        this.Data.Color := this._selectedColor != "" ? this._selectedColor : "#3B82F6"
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        titleVal := StrReplace(StrReplace(this.Data.Title, "_", " "), "`n", " ")
        return this.SerialStr "_" titleVal
    }
}
