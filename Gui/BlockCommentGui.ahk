#Requires AutoHotkey v2.0

; =====================================================================
; 区块注释编辑器 —— 独立实现（不继承 CommentGui）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class BlockCommentGui {
    static Palette := [
        "#388BFA", "#16B3E5", "#12BAAE", "#26BB78", "#8BC63E", "#EDB526",
        "#FF8A34", "#F45A61", "#F05497", "#C55BE8", "#9266F2", "#606FF5"
    ]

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
        this._colors := BlockCommentGui.Palette
        this.SuggestedColor := this._colors[1]
        this._selectedColor := this.SuggestedColor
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
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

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
        body.Cols(CmdEditorForm.LabelWidth(), "*")
        CmdEditorForm.Label(body, "备注").Grid_Row(0)
        CmdEditorForm.TextBox(body, "TitleCon").Grid_Row(0).Grid_Column(1).VerticalAlignment("Center")

        CmdEditorForm.Label(body, "区块颜色").Grid_Row(1)
        swatchPanel := body.Add("UniformGrid").Grid_Row(1).Grid_Column(1).SetProp("Rows", 1)
            .Columns(this._colors.Length).Margin("-1,0,-1,0").VerticalAlignment("Center")
        for idx, hex in this._colors {
            frame := swatchPanel.Add("Border").Name("ColorFrame_" idx).Margin("1,0").Padding("2")
                .CornerRadius("5").BorderThickness("2").BorderBrush("Transparent")
            frame.Add("Button").Name("ColorBtn_" idx).Style("{StaticResource BlockColorSwatchBtn}")
                .Height(21).MinWidth(0).Padding("0").ToolTip(hex)
                .Background(hex).Foreground("White").BorderThickness("0").Content("")
        }

        CmdEditorForm.Label(body, "区块说明").Grid_Row(2).VerticalAlignment("Top").Margin("0,4,0,0")
        body.Add("TextBox").Grid_Row(2).Grid_Column(1).Name("DescCon").Style("{StaticResource RmtMultiLineTextBox}")
            .Margin("0,4,0,4").Padding("1.5,0,1.5,3").MinHeight(100)
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        btnRow := body.Add("StackPanel").Grid_Row(3).Grid_ColumnSpan(2).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 540, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 220))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        swatchRes := '<Style x:Key="BlockColorSwatchBtn" TargetType="Button">'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="SnapsToDevicePixels" Value="True"/>'
            . '<Setter Property="Template"><Setter.Value>'
            . '<ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.88"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.75"/></Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate>'
            . '</Setter.Value></Setter></Style>'
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', swatchRes)

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10007, "#指令手册/区块")
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        for idx, hex in this._colors {
            this.ui.OnEvent("ColorBtn_" idx, "Click", XamlWin.BindCurrent(this, "OnColorClick", hex))
        }
    }

    OnColorClick(hex, state, ctrl, event) {
        this._selectedColor := hex
        this._batching := true
        try this._UpdateColorSwatches()
        finally this._flushBatch()
    }

    _UpdateColorSwatches() {
        if (!IsObject(this.ui))
            return
        for idx, hex in this._colors {
            isSel := (hex = this._selectedColor)
            this._ComboPush("ColorFrame_" idx, "BorderBrush", isSel ? "{DynamicResource Accent}" : "Transparent")
            this._ComboPush("ColorBtn_" idx, "Content", isSel ? "✓" : "")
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
            this._selectedColor := cmd == "" ? this.SuggestedColor
                : RegExMatch(this.Data.Color, "^#[0-9A-Fa-f]{6}$") ? this.Data.Color : this._colors[1]
            this._UpdateColorSwatches()
            this.ui.Update("TitleCon", "Text", BlockCommentData.DisplayTitle(this.Data))
            this.ui.Update("DescCon", "Text", this.Data.Description)
        }
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this._ReadForm()
        action := this.SureBtnAction
        ; 修改已有区块时由树编辑器先记录撤销快照，再写入配置。
        if (this.HasOwnProp("_OpenEditType") && this._OpenEditType == 2)
            action(this.GetCommandStr(), this.Data)
        else {
            SaveMacroCMDData(this.Data)
            action(this.GetCommandStr())
        }
        this._CloseWindow()
    }

    CheckIfValid() {
        if (!IsObject(this.ui))
            return false
        return true
    }

    _ReadForm() {
        ; 取最新区块体的副本，避免提前改写缓存或覆盖开窗后的拖拽结果。
        this.Data := GetMacroCMDData(this.SerialStr).Clone()
        this.Data.SerialStr := this.SerialStr
        titleVal := Trim(this.ui.Query("TitleCon"))
        this.Data.Title := titleVal != "" ? titleVal : GetLang("区块注释")
        this.Data.Description := this.ui.Query("DescCon")
        this.Data.Color := this._selectedColor != "" ? this._selectedColor : this._colors[1]
    }

    GetCommandStr() {
        ; 配置保留原标题，宏串的备注不能包含指令分隔符。
        return GetLangCmd(this.Data.SerialStr, 1) "_" RegExReplace(this.Data.Title, "[_,，⫶\r\n]", " ")
    }
}
