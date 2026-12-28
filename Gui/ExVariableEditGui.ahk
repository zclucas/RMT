#Requires AutoHotkey v2.0

; =====================================================================
; 提取文本编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(ExtractStr) / SureAction / OwnerHwnd
; =====================================================================

class ExVariableEditGui {
    __new() {
        this.ui := ""
        this.Gui := ""
        this.OwnerHwnd := ""
        this.SureAction := ""
        this._closed := true
        this._batch := []
        this._batching := false
    }

    ShowGui(ExtractStr) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(ExtractStr)
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := GetLang("提取文本编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        main._IsCommandEditor := true
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("14,8,14,10")
        body.Rows("Auto", "Auto", "48")

        tip1 := GetLang("填写源文本和要取出的内容，确定后自动生成提取模板。")
        tip2 := GetLang("源文本留空则全部写入第一个变量；只需包含要提取的片段即可。")
        body.Add("TextBlock").Grid_Row(0).Text(Format("{}`n{}", tip1, tip2))
            .TextWrapping("Wrap").FontSize("11").Foreground("{DynamicResource TextSub}").Margin("2,0,2,8")

        content := body.Add("Grid").Grid_Row(1)
        content.Rows("Auto", "Auto")

        src := content.Add("Grid").Grid_Row(0).Margin("0,0,0,8")
        src.Rows("Auto", "Auto")
        CmdEditorForm.Label(src, "源文本内容").Grid_Row(0).HorizontalAlignment("Left")
            .Width("Auto").MinHeight(24).TextWrapping("Wrap")
        src.Add("TextBox").Grid_Row(1).Name("OriTextCon").TextAlignment("Left").AcceptsReturn("True").TextWrapping("Wrap")
            .VerticalContentAlignment("Top").Padding("2,2").FontSize("11").Height("71").MinHeight("71")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        CmdEditorForm.OutputVariablePlaceholder(src, "OriTextCon", GetLang("血量：100"), 0)
            .Grid_Row(1).VerticalAlignment("Top").Margin("6,3,6,0")

        extCard := content.Add("Border").Grid_Row(1).CornerRadius("{DynamicResource CardRadius}").Padding("0")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        extInner := extCard.Add("Grid")
        extInner.Rows("Auto", "Auto")
        extHead := extInner.Add("Border").Grid_Row(0).Background("{DynamicResource FoldHeaderBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0,1").Padding("12,8")
        heading := extHead.Add("Grid")
        heading.Cols("*", "Auto", "Auto")
        CmdEditorForm.IconButton(heading, "AddExtract", 0xE710, "添加").Grid_Column(1)
        CmdEditorForm.IconButton(heading, "RemoveExtract", 0xE738, "删除末尾").Grid_Column(2).Margin("6,0,0,0").IsEnabled("False")
        heading.Add("TextBlock").Text(GetLang("提取内容")).Foreground("{DynamicResource TextMain}")
            .FontSize("12").FontWeight("SemiBold").VerticalAlignment("Center")
        ext := extInner.Add("Grid").Grid_Row(1).Margin("12,10,12,12")
        ext.Cols("*", 12, "*")
        ext.Rows("Auto", "Auto", "Auto")
        loop 6 {
            i := A_Index
            slot := ext.Add("Grid").Name("ExtractSlot" i).Grid_Row((i - 1) // 2).Grid_Column(Mod(i - 1, 2) * 2)
                .MinHeight(32).Visibility(i == 1 ? "Visible" : "Collapsed")
            slot.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(slot, GetLang("提取内容") i)
            slot.Add("TextBox").Grid_Column(1).Name("VarText" i).Height(26).MinHeight(26)
                .Style("{StaticResource RmtSingleLineTextBox}").VerticalAlignment("Center")
                .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
                .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            if (i == 1)
                CmdEditorForm.OutputVariablePlaceholder(slot, "VarText1", "100", 1)
        }

        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="636" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("RemoveExtract", "Click", XamlWin.BindCurrent(this, "OnRemoveExtract"))
        this.ui.OnEvent("AddExtract", "Click", XamlWin.BindCurrent(this, "OnAddExtract"))
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnSureBtnClick"))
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

    Init(ExtractStr) {
        symbols := ExtractTemplatePlaceholders(ExtractStr)
        this._count := Min(6, Max(1, symbols.Count))
        src := StrReplace(StrReplace(ExtractStr, "&c", GetLang("<内容>")), "&x", GetLang("<数字>"))
        this._generatedCount := symbols.Count
        this._generatedSource := src
        this.ui.Update("OriTextCon", "Text", src)
        loop 6 {
            symbol := symbols.Get(A_Index, "")
            value := symbol == "" ? "" : GetLang(symbol == "&x" ? "<数字>" : "<内容>")
            this.ui.Update("VarText" A_Index, "Text", value)
            this.ui.Update("ExtractSlot" A_Index, "Visibility", A_Index <= this._count ? "Visible" : "Collapsed")
        }
        this._UpdateButtons()
    }

    _UpdateButtons() {
        this.ui.Update("AddExtract", "IsEnabled", this._count < 6 ? "True" : "False")
        this.ui.Update("RemoveExtract", "IsEnabled", this._count > 1 ? "True" : "False")
    }

    OnAddExtract(*) {
        if (this._count >= 6)
            return
        this._count++
        this.ui.Update("ExtractSlot" this._count, "Visibility", "Visible")
        this._UpdateButtons()
    }

    OnRemoveExtract(*) {
        if (this._count <= 1)
            return
        i := this._count
        ; 再次打开模板时源文本中的末项是还原的标记，不能将它存为字面量。
        ; 用户自己填写或修改的示例文本保持原样。
        if (this._generatedSource != "" && this.ui.Query("OriTextCon") == this._generatedSource) {
            pos := Max(InStr(this._generatedSource, GetLang("<数字>"), true, -1),
                InStr(this._generatedSource, GetLang("<内容>"), true, -1))
            if (pos && i == this._generatedCount) {
                this._generatedSource := SubStr(this._generatedSource, 1, pos - 1)
                this._generatedCount--
                this.ui.Update("OriTextCon", "Text", this._generatedSource)
            }
        }
        this.ui.Update("VarText" i, "Text", "")
        this.ui.Update("ExtractSlot" i, "Visibility", "Collapsed")
        this._count--
        this._UpdateButtons()
    }

    _Template(source, items) {
        last := items.Length
        while (last && Trim(items[last], " `t`r`n") == "")
            last--
        loop last {
            if (Trim(items[A_Index], " `t`r`n") == "")
                throw ValueError(Format(GetLang("请先填写提取内容{}"), A_Index))
        }
        if (!last)
            return ""
        ; 只向后查找，避免重复值及新插入的占位符被下一项再次匹配。
        pattern := "", start := 1
        loop last {
            item := items[A_Index]
            pos := InStr(source, item, true, start)
            if (!pos)
                throw ValueError(GetLang("提取内容") A_Index " " GetLang("未在源文本内容中出现，请修改"))
            pattern .= SubStr(source, start, pos - start)
            pattern .= (IsNumber(item) || item == GetLang("<数字>")) ? "&x" : "&c"
            start := pos + StrLen(item)
        }
        return pattern SubStr(source, start)
    }

    OnSureBtnClick(*) {
        names := ["OriTextCon"]
        loop this._count
            names.Push("VarText" A_Index)
        ui := this.ui
        values := ui.Query(names*)
        if (this.ui != ui || this._count + 1 != names.Length)
            return
        for name in names {
            if (!values.Has(name)) {
                RmtDialog.Info(GetLang("配置尚未保存，请稍后重试。"), "", this.Hwnd())
                return
            }
        }
        items := []
        loop this._count
            items.Push(values["VarText" A_Index])
        try pattern := this._Template(values["OriTextCon"], items)
        catch ValueError as err {
            RmtDialog.Info(err.Message, "", this.Hwnd())
            return
        }
        count := ExVariableData.OutputCount(pattern)
        if (count > 6) {
            RmtDialog.Info(GetLang("最多添加 6 项提取内容"), "", this.Hwnd())
            return
        }
        if (IsObject(this.SureAction))
            this.SureAction.Call(pattern, count)
        this._CloseWindow()
    }
}
