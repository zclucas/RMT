#Requires AutoHotkey v2.0

; =====================================================================
; 注释编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
;
; 本类只服务「注释」这一条指令，不供其他编辑器继承。
; 其他指令编辑器不要 extends CommentGui —— 它的 SerialStr / Data 是注释业务字段。
; 编辑器之间本来就不共用代码：窗口生命周期各写各的，避免为省几行而耦合。
; =====================================================================

class CommentGui {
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
        title := this.ParentTile GetLang("注释编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时 * 量成 MinHeight
        main.Rows(titleHeight, "*")

        ; === 标题栏：不要 BodyScroll，否则高度被滚动区锁死；无 Body 时内容挂 main 第 1 行 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容：注释框 * 铺满；确定贴底 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        body.Rows("28", "*", "44")
        CmdEditorForm.Label(body, "注释内容").Grid_Row(0).Width("Auto").HorizontalAlignment("Left").VerticalAlignment("Center")
        body.Add("TextBox").Grid_Row(1).Name("ContentCon").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").MinHeight(120).Margin("0,4,0,4").Padding("2,3").FontSize(CmdEditorForm.FontSize())
            .Style("{StaticResource RmtMultiLineTextBox}")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        CmdEditorForm.OutputVariablePlaceholder(body, "ContentCon", GetLang("请输入注释内容"), 0)
            .Grid_Row(1).VerticalAlignment("Top").Margin("7,11,7,0").FontSize(CmdEditorForm.FontSize())
        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 558, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", titleHeight + 200))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10008, "#指令手册/注释")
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

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("注释")
        this.Data := GetMacroCMDData(this.SerialStr)
        if (IsObject(this.ui))
            this.ui.Update("ContentCon", "Text", this.Data.Content)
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
        if (Trim(this.ui.Query("ContentCon")) == "") {
            RmtDialog.Info(GetLang("注释内容不能为空"), "", "Owner" this.Hwnd())
            return false
        }
        return true
    }

    GetCommandStr() {
        textOnly := RegExReplace(this.Data.SerialStr, "\d+")
        numbersOnly := RegExReplace(this.Data.SerialStr, "\D+")
        CommandStr := Format("{}{}", GetLang(textOnly), numbersOnly)
        Remark := this.Data.Content
        if (StrLen(Remark) > 20) {
            Remark := SubStr(Remark, 1, 20) "..."
        }
        CommandStr := CorrectRemark(CommandStr, Remark)
        return CommandStr
    }

    SaveData() {
        this.Data.Content := Trim(this.ui.Query("ContentCon"))
        SaveMacroCMDData(this.Data)
    }
}
