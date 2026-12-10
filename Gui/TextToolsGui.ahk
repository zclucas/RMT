#Requires AutoHotkey v2.0

; 工具页的独立文本窗口，不读写宏指令数据。
class ToolTextTranslateGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed && IsObject(old.ui)) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        inst := ToolTextTranslateGui()
        this.instance := inst
        inst.Show()
    }

    Show() {
        this.closed := false
        this.ui := XamlWin.Create(GetLang("文本翻译"), this.BuildContent(), 900, 560)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("TranslateTarget", "SelectionChanged", ObjBindMethod(this, "OnTargetChanged"))
        this.ui.OnEvent("BtnTranslate", "Click", ObjBindMethod(this, "Translate"))
        this.ui.OnEvent("BtnCopyTranslation", "Click", ObjBindMethod(this, "Copy"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin("14,10,14,14").Rows("Auto", "Auto", "*", "Auto")
        row := CmdEditorForm.Row(body, "目标语言").Grid_Row(0)
        defaults := TranslateCommand.WithDefaultTarget(TranslateData())
        target := row.Add("ComboBox").Grid_Column(1).Name("TranslateTarget")
            .SelectedIndex(CurrentCommandChoiceIndex(defaults.Target, TranslateCommand.Targets)).MinHeight(28)
        for language in TranslateCommand.Targets
            target.Add("ComboBoxItem").Content(GetLang(language))
        custom := CmdEditorForm.Row(body, "自定义语言", "TranslateCustomRow").Grid_Row(1)
            .Visibility(defaults.Target == "自定义" ? "Visible" : "Collapsed")
        CmdEditorForm.TextBox(custom, "TranslateCustom").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text(defaults.TargetCustom)
        columns := body.Add("Grid").Grid_Row(2).Margin("0,8,0,10").Cols("*", 14, "*")
        for index, spec in [["原文", "TranslateSource"], ["译文", "TranslateResult"]] {
            pane := columns.Add("Grid").Grid_Column((index - 1) * 2).Rows("Auto", "*")
            CmdEditorForm.Label(pane, spec[1]).Margin("0,0,0,6")
            pane.Add("TextBox").Grid_Row(1).Name(spec[2]).AcceptsReturn("True").TextWrapping("Wrap")
                .Style("{StaticResource RmtMultiLineTextBox}").VerticalContentAlignment("Top")
                .ScrollViewer_VerticalScrollBarVisibility("Auto")
                .IsReadOnly(index == 2 ? "True" : "False")
                .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
                .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        }
        footer := body.Add("Grid").Grid_Row(3).Cols("*", "Auto")
        footer.Add("TextBlock").Name("TranslateStatus").VerticalAlignment("Center").TextWrapping("Wrap")
            .Foreground("{DynamicResource TextSub}").Margin("0,0,10,0")
        buttons := footer.Add("StackPanel").Grid_Column(1).Orientation("Horizontal")
        translateBtn := buttons.Add("Button").Name("BtnTranslate").Content(GetLang("翻译")).MinWidth(90).Height(32).Margin("0,0,10,0")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontWeight("Bold")
        translateBtn.InjectResources(XamlFluentPrimaryButtonStyle())
        copyBtn := buttons.Add("Button").Name("BtnCopyTranslation").Content(GetLang("复制译文")).MinWidth(100).Height(32).IsEnabled("False")
        copyBtn.InjectResources(XamlFluentButtonStyle())
        return body
    }

    Target() {
        selected := this.ui.Query("TranslateTarget")
        for language in TranslateCommand.Targets {
            if (GetLang(language) == selected)
                return language
        }
        return TranslateCommand.Targets[1]
    }

    OnTargetChanged(*) {
        if (!this.closed && IsObject(this.ui))
            this.ui.Update("TranslateCustomRow", "Visibility", this.Target() == "自定义" ? "Visible" : "Collapsed")
    }

    Translate(*) {
        if (this.closed || this.busy || !IsObject(this.ui))
            return
        text := this.ui.Query("TranslateSource")
        if (Trim(text) == "") {
            RmtDialog.Info(GetLang("翻译内容为空"), GetLang("文本翻译"), this.ui.wpfHwnd)
            return
        }
        data := TranslateData()
        data.Source := "固定文本", data.Text := text
        data.Target := this.Target(), data.TargetCustom := this.ui.Query("TranslateCustom")
        data.RemoteTimeout := true, data.TimeoutMs := TranslateCommand.TimeoutMs()
        current := this.ui
        this.busy := true
        current.Update("BtnTranslate", "IsEnabled", "False")
        current.Update("TranslateStatus", "Text", GetLang("正在翻译…"))
        try {
            result := TranslateCommand.Execute(data, (value) => value, () => this.closed, &timedOut)
            if (this.closed || this.ui != current)
                return
            if (timedOut && Trim(result) == "")
                throw TranslateCommand.UserError(GetLang("请求超时"))
            current.Update("TranslateResult", "Text", result)
            current.Update("BtnCopyTranslation", "IsEnabled", result == "" ? "False" : "True")
            current.Update("TranslateStatus", "Text", timedOut ? GetLang("结果可能不完整") : "")
        } catch as error {
            if (!this.closed && this.ui == current) {
                current.Update("TranslateStatus", "Text", "")
                ToolShowTranslationError(error, current.wpfHwnd)
            }
        } finally {
            this.busy := false
            if (!this.closed && this.ui == current)
                current.Update("BtnTranslate", "IsEnabled", "True")
        }
    }

    Copy(*) {
        if (!this.closed && IsObject(this.ui)) {
            SetClipboard(this.ui.Query("TranslateResult"))
            this.ui.Update("TranslateStatus", "Text", GetLang("已复制"))
        }
    }

    OnWindowClosing(*) {
        this.closed := true
        this.ui := ""
    }
}

class ToolTextDiffGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed && IsObject(old.ui)) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        inst := ToolTextDiffGui()
        this.instance := inst
        inst.Show()
    }

    Show() {
        this.closed := false
        this.ui := XamlWin.Create(GetLang("文本对比"), this.BuildContent(), 960, 700)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("BtnCompareText", "Click", ObjBindMethod(this, "Compare"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin("14,10,14,14").Rows("*", "Auto", "2*")
        inputs := body.Add("Grid").Grid_Row(0).Cols("*", 14, "*")
        for index, spec in [["原始文本", "DiffOriginal"], ["修改文本", "DiffModified"]] {
            pane := inputs.Add("Grid").Grid_Column((index - 1) * 2).Rows("Auto", "*")
            CmdEditorForm.Label(pane, spec[1]).Margin("0,0,0,6")
            pane.Add("TextBox").Grid_Row(1).Name(spec[2]).AcceptsReturn("True").AcceptsTab("True")
                .Style("{StaticResource RmtMultiLineTextBox}").VerticalContentAlignment("Top").TextWrapping("NoWrap")
                .ScrollViewer_VerticalScrollBarVisibility("Auto").ScrollViewer_HorizontalScrollBarVisibility("Auto")
                .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
                .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
                .ToolTip(GetLang("每侧最多 2000 行、10 万字符。"))
        }
        tools := body.Add("Grid").Grid_Row(1).Margin("0,10").Cols("Auto", "*")
        compareBtn := tools.Add("Button").Name("BtnCompareText").Content(GetLang("开始对比")).MinWidth(100).Height(32)
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontWeight("Bold")
        compareBtn.InjectResources(XamlFluentPrimaryButtonStyle())
        tools.Add("TextBlock").Grid_Column(1).Name("DiffSummary").VerticalAlignment("Center").TextWrapping("Wrap")
            .Margin("12,0,0,0").Foreground("{DynamicResource TextSub}")
        body.Add("Border").Grid_Row(2).BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .Background("{DynamicResource InputBg}").Add("ScrollViewer")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Auto")
            .Add("Grid").Name("DiffRows")
        return body
    }

    Compare(*) {
        if (this.closed || this.busy || !IsObject(this.ui))
            return
        current := this.ui
        this.busy := true
        current.Update("BtnCompareText", "IsEnabled", "False")
        try {
            result := this.BuildDiff(current.Query("DiffOriginal"), current.Query("DiffModified"))
            if (this.closed || this.ui != current)
                return
            current.Update("DiffRows", "ClearItems", "")
            current.Update("DiffRows", "AddXamlItem", result.xaml)
            current.Update("DiffSummary", "Text", result.added + result.removed == 0 ? GetLang("文本一致")
                : Format(GetLang("新增 {} 行，删除 {} 行，未变 {} 行"), result.added, result.removed, result.same))
        } catch as error {
            if (!this.closed && this.ui == current)
                RmtDialog.Info(error.Message, GetLang("文本对比"), current.wpfHwnd)
        } finally {
            this.busy := false
            if (!this.closed && this.ui == current)
                current.Update("BtnCompareText", "IsEnabled", "True")
        }
    }

    BuildDiff(left, right) {
        for text in [left, right] {
            if (StrLen(text) > 100000 || StrSplit(text, "`n").Length > 2000)
                throw ValueError(GetLang("每侧最多 2000 行、10 万字符。"))
        }
        ; 最长公共子序列保留未修改行，避免长段插入被误报成删除。
        diff := this.ComputeDiff(left, right)
        added := 0, removed := 0, same := 0
        xaml := '<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">'
        for line in diff {
            switch line.Type {
                case "+": added++
                case "-": removed++
                default: same++
            }
            color := line.Type == "+" ? "{DynamicResource Accent}" : line.Type == "-" ? "{DynamicResource ErrorColor}" : "{DynamicResource TextMain}"
            text := StrReplace(EscapeXamlXml(line.Text), "`t", "&#x9;")
            if (SubStr(text, 1, 1) == "{")
                text := "{}" text
            xaml .= '<Grid Margin="4,1"><Grid.ColumnDefinitions><ColumnDefinition Width="45"/><ColumnDefinition Width="45"/><ColumnDefinition Width="22"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . '<TextBlock Text="' line.L1 '" Foreground="{DynamicResource TextSub}" TextAlignment="Right" Margin="0,0,6,0"/>'
                . '<TextBlock Grid.Column="1" Text="' line.L2 '" Foreground="{DynamicResource TextSub}" TextAlignment="Right" Margin="0,0,6,0"/>'
                . '<TextBlock Grid.Column="2" Text="' (line.Type == "=" ? "" : line.Type) '" Foreground="' color '" FontWeight="Bold" TextAlignment="Center"/>'
                . '<TextBlock Grid.Column="3" Text="' text '" Foreground="' color '"/></Grid>'
        }
        return {xaml:xaml '</StackPanel>', added:added, removed:removed, same:same}
    }

    ComputeDiff(left, right) {
        a := StrSplit(StrReplace(left, "`r"), "`n"), b := StrSplit(StrReplace(right, "`r"), "`n")
        rows := [], prefix := 0, suffix := 0
        while (prefix < a.Length && prefix < b.Length && a[prefix + 1] == b[prefix + 1]) {
            prefix++
            rows.Push({Type:"=", Text:a[prefix], L1:prefix, L2:prefix})
        }
        while (suffix < a.Length - prefix && suffix < b.Length - prefix
            && a[a.Length - suffix] == b[b.Length - suffix])
            suffix++
        n := a.Length - prefix - suffix, m := b.Length - prefix - suffix
        columns := m + 1
        ; 每个长度最多 2000 行，UShort 足够；最坏约 8 MB，兼容 x86。
        lengths := Buffer((n + 1) * columns * 2, 0)
        i := n
        while (i >= 1) {
            j := m
            while (j >= 1) {
                offset := ((i - 1) * columns + j - 1) * 2
                length := a[prefix + i] == b[prefix + j]
                    ? NumGet(lengths, (i * columns + j) * 2, "UShort") + 1
                    : Max(NumGet(lengths, (i * columns + j - 1) * 2, "UShort"), NumGet(lengths, ((i - 1) * columns + j) * 2, "UShort"))
                NumPut("UShort", length, lengths, offset)
                j--
            }
            i--
        }
        i := 1, j := 1
        while (i <= n || j <= m) {
            if (i <= n && j <= m && a[prefix + i] == b[prefix + j]) {
                rows.Push({Type:"=", Text:a[prefix + i], L1:prefix + i, L2:prefix + j})
                i++, j++
            } else if (i <= n && (j > m || NumGet(lengths, (i * columns + j - 1) * 2, "UShort") >= NumGet(lengths, ((i - 1) * columns + j) * 2, "UShort"))) {
                rows.Push({Type:"-", Text:a[prefix + i], L1:prefix + i, L2:""})
                i++
            } else {
                rows.Push({Type:"+", Text:b[prefix + j], L1:"", L2:prefix + j})
                j++
            }
        }
        loop suffix {
            x := a.Length - suffix + A_Index, y := b.Length - suffix + A_Index
            rows.Push({Type:"=", Text:a[x], L1:x, L2:y})
        }
        return rows
    }

    OnWindowClosing(*) {
        this.closed := true
        this.ui := ""
    }
}
