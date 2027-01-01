#Requires AutoHotkey v2.0

class PromptGui {
    _autoRemark := ""
    _playHotkeys := []
    static WindowWidth := CmdEditorForm.Width
    static BodyInset := 16
    static TimePartGap := 16

    __New() {
        this.ParentTile := ""
        this.OwnerHwnd := ""
        this.SureBtnAction := ""
        this.ui := ""
        this._closed := true
        this._pickAction := ""
        this._pickHotkeys := []
        this._pickMode := ""
        this._areaPreview := ScreenAreaPreview()
        this._previewShowing := false
    }

    ShowGui(cmd) {
        if (IsObject(this.ui))
            this.Close()
        parts := cmd == "" ? [] : StrSplit(cmd, "_", , 2)
        serial := parts.Length ? parts[1] : ""
        this.data := serial == "" ? PromptData() : GetMacroCMDData(serial).Clone()
        if (serial == "") {
            this.data.PasteName := "自由贴"
            this.data.RegionName := "框选范围"
            this.data.CountDownName := "倒计时"
        }
        if (!this.data.HasProp("PastePosition")) ; 1.2.2自由贴迁移
            this.data.PastePosition := "鼠标位置"
        this._autoRemark := ReadCommandAutoRemark(this.data, GenerateCommandAutoRemark)
        this.remark := parts.Length > 1 ? parts[2] : ""
        if (serial != "" && !RegExMatch(serial, "\d+$"))
            this.remark := ""
        this.previewSerial := ""
        this.fields := Map()
        this.Build()
        this._closed := false
        if (this.OwnerHwnd && MainSoftData.IsModalSubGui) {
            this.disabledOwner := this.OwnerHwnd
            try SafeGuiFromHwnd(this.disabledOwner).Opt("+Disabled")
        }
        try {
            if (!XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this)))
                this.Close()
        } catch as e {
            try RMTLogUi("提示窗", "打开失败: " e.Message, RMT_LV_WARN)
            this.Close()
            throw
        }
    }

    Build() {
        title := this.ParentTile GetLang("提示编辑器")
        titleHeight := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*", 56)
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight)
        chrome.F1.Style("{StaticResource PromptPickButton}").Tag("0")
        main.InjectResources('<Style x:Key="PromptPickButton" TargetType="Button" BasedOn="{StaticResource TitleBarChromeButton}"><Setter Property="BorderThickness" Value="0"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="surface" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="surface" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>'
            . '<Trigger Property="Tag" Value="1"><Setter TargetName="surface" Property="Background" Value="{DynamicResource BtnPressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        chrome.BodyScroll.HorizontalScrollBarVisibility("Disabled")
        body := chrome.Body.Add("StackPanel").Margin(PromptGui.BodyInset ",14," PromptGui.BodyInset ",0")
        this.AddPair(body, &left, &right)
        this.AddField(left, "Type", "提示类型", PromptTypes())
        this.AddField(right, "Remark", "备注")

        this.AddPair(body, &left, &right)
        sounds := PromptBeepModes(&soundAliases)
        bubbleSounds := sounds.Clone()
        bubbleSounds.Push("静音")
        this.soundAliases := soundAliases
        if (this.data.SerialStr == "" && !soundAliases.Has(this.data.Beep) && sounds.Length)
            this.data.Beep := sounds[1]
        this.AddField(left, "AudioMode", "音频类型", ["系统提示音", "系统语音", "自定义音频"])
        this.AddField(left, "TipMode", "内容对象", ["文本", "图片"])
        this.AddField(left, "BubbleScreen", "显示屏", ["主屏", "副屏", "自定义"])
        this.AddField(left, "PasteMode", "操作", ["文本", "图片", "关闭", "关闭所有"])
        this.AddField(left, "RegionMode", "操作", ["显示", "关闭", "关闭所有"])
        this.AddField(left, "FlashMode", "显示屏", ["主屏", "副屏", "所有屏", "自定义"])
        this.AddField(left, "CountDownMode", "操作", PromptCountDownModes())
        this.AddField(right, "Beep", "提示音", sounds, "sound")
        this.AddField(right, "BubbleMonitor", "屏幕编号")
        this.AddField(right, "AudioPlayback", "播放方式", ["后台播放", "使用播放器"])
        this.AddField(right, "TextSource", "内容来源", ["直接填写", "剪贴板"])
        clipboardSource := this.data.PasteTextSource == "剪贴板图文" ? "剪贴板图文" : "剪贴板"
        this.AddField(right, "PasteTextSource", "内容来源", ["直接填写", clipboardSource])
        this.AddField(right, "ImageSource", "内容来源", ["文件", "剪贴板"])
        this.AddField(right, "Monitors", "屏幕编号", , , GetLang("多个屏幕编号用逗号分隔"))
        this.AddField(right, "Param2", "计时方式", ["时长", "时刻", "时间戳"])
        this.AddField(right, "RegionName", "名称", , "name", GetLang("同名框选会替换，关闭时留空则关闭最后一个"))

        this.AddPair(body, &left, &right)
        this.AddField(left, "AudioWait", "播放时", ["不等待", "等待结束"])
        this.AddField(left, "PasteName", "名称", , "name", GetLang("同名贴片会替换，关闭时留空则关闭最后一张"))
        this.AddField(left, "CountDownName", "名称", , "name")
        this.AddField(right, "PastePosition", "位置模式", ["鼠标位置", "固定位置"])
        this.AddField(left, "Duration", "显示时长", , , GetLang("内容在屏幕上停留的毫秒数。"))
        this.AddField(right, "WaitEnd", "显示后", ["不等待", "等待结束"])
        this.AddField(right, "BubbleBeep", "提示音", bubbleSounds, "sound")

        this.AddPair(body, &left, &right)
        this.AddField(left, "PosX", "屏幕 X")
        this.AddField(right, "PosY", "屏幕 Y")

        this.AddPair(body, &left, &right)
        this.AddField(left, "Param1", "时间戳", , "timestamp", GetLang("填写毫秒时间戳或选择时间变量。"))
        this.AddCountDownTime(body)

        this.AddRegionFields(body)

        this.AddPair(body, &left, &right)
        this.AddField(left, "Color", "颜色")

        this.AddPair(body, &left, &right)
        this.AddField(left, "FlashDuration", "单次闪光", , , GetLang("每次闪光持续的毫秒数。"))
        this.AddField(right, "FlashCount", "闪光次数")

        this.AddField(body, "SubMacro", "结束宏", , "macro")
        this.AddField(body, "ImagePath", "图片路径", , "file")
        this.AddField(body, "AudioPath", "音频路径", , "file")
        this.AddField(body, "Text", "提示内容", , "multiline")
        vars := this.AddField(body, "Vars", "变量数组", , "tools")
        vars.Cols("90", "*", "Auto", "Auto")
        kind := CmdEditorForm.Combo(vars, "InsertKind").SelectedIndex(0)
        for label in ["变量", "数组"]
            kind.Add("ComboBoxItem").Content(GetLang(label))
        names := CmdEditorForm.Combo(vars, "InsertValue").Grid_Column(1).SelectedIndex(0).Margin("8,0,0,0")
        for name in GetGuiVarReferences("all") {
            if (name != "")
                CmdEditorForm.ComboItem(names, name)
        }
        CmdEditorForm.TextButton(vars, "AddName", "追加名").Grid_Column(2).Height(28).MinHeight(28).MinWidth(70).Margin("8,0,0,0")
        CmdEditorForm.TextButton(vars, "AddValue", "追加值").Grid_Column(3).Height(28).MinHeight(28).MinWidth(70).Margin("8,0,0,0")

        buttons := main.Add("StackPanel").Grid_Row(2).VerticalAlignment("Center").HorizontalAlignment("Center")
        AddCmdOkBtn(buttons)
        template := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(template, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, PromptGui.WindowWidth, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')
        this.ui.OnEvent("Window", "LoadedHwnd", this.OnLoaded.Bind(this, this.ui))
        this.ui.OnEvent("Window", "Closing", this.OnClosing.Bind(this, this.ui))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "Close"))
        BindCmdEditorChrome(this.ui, 10025, "#指令手册/提示", XamlWin.BindCurrent(this, "Preview"), "!l", XamlWin.BindCurrent(this, "PickFlashColor"), XamlWin.BindCurrent(this, "PickScreen"))
        this.ui.Update("BtnCmdTargeter", "Visibility", this.FieldVisible("Color", this.data) ? "Visible" : "Collapsed")
        this.ui.BatchUpdate(CmdEditorF1Updates(this.PickMode(this.data)))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "Save"))
        this.ui.OnEvent("BtnPreviewArea", "Click", this.ToggleAreaPreview.Bind(this))
        for name, value in Map("RegionStartX", this.data.PosX, "RegionStartY", this.data.PosY
            , "RegionEndX", this.RegionEnd(this.data, "X", "Width"), "RegionEndY", this.RegionEnd(this.data, "Y", "Height")) {
            this.ui.Track(name)
            this.ui.Update(name, "Text", String(value))
            this.ui.OnEvent(name, "LostFocus", XamlWin.BindCurrent(this, "RefreshAreaPreview"))
        }
        this.ui.OnEvent("InsertKind", "SelectionChanged", this.RefreshInsertNames.Bind(this))
        this.ui.OnEvent("AddName", "Click", this.AppendSelection.Bind(this, false))
        this.ui.OnEvent("AddValue", "Click", this.AppendSelection.Bind(this, true))
        this.ui.OnEvent("BrowseImagePath", "Click", this.Browse.Bind(this, "ImagePath", "Images (*.png; *.jpg; *.jpeg; *.bmp; *.gif; *.ico)"))
        this.ui.OnEvent("BrowseAudioPath", "Click", this.Browse.Bind(this, "AudioPath", "Audio (*.wav; *.mp3; *.wma; *.mid; *.midi)"))
        this.ui.OnEvent("EditSubMacro", "Click", XamlWin.BindCurrent(this, "EditEndMacro"))
        this.ui.OnEvent("CountDownName", "TextChanged", XamlWin.BindCurrent(this, "Refresh"))
        this.ui.OnEvent("CountDownName", "SelectionChanged", XamlWin.BindCurrent(this, "Refresh"))
        for name, field in this.fields {
            if (field.kind == "tools")
                continue
            this.ui.Track(name)
            if (field.isChoice) {
                if (field.kind != "sound" && name != "WaitEnd" && name != "AudioWait")
                    this.ui.OnEvent(name, "SelectionChanged", XamlWin.BindCurrent(this, "Refresh"))
            } else
                this.ui.Update(name, "Text", name == "Remark" ? this.remark
                    : name == "Text" ? GetLangStr(this.data.Text, 1)
                    : field.kind == "macro" ? GetLangMacro(this.data.%name%, 1)
                    : field.kind == "name" ? TranslateBuiltinVarReferences(this.data.%name%, true)
                    : name == "Param1" ? (this.data.Param2 == "时间戳" ? GetVariableComboText(VariableInputItems("timeVars", "timestamp"), this.data.Param1) : "")
                    : String(this.data.%name%))
        }
        for prefix in ["CountDownDuration", "CountDownClock"]
            for part in ["Hour", "Min", "Sec"]
                this.ui.Track(prefix part)
    }

    AddPair(body, &left, &right) {
        row := body.Add("Grid").Cols("*", CmdEditorForm.ColumnGap, "*")
        left := row.Add("StackPanel")
        right := row.Add("StackPanel").Grid_Column(2)
    }

    LabelColumnWidth() => CmdEditorForm.LabelWidth()

    PairedInputWidth() => CmdEditorForm.FieldWidth

    AddRegionFields(body) {
        area := body.Add("Grid").Name("RegionFields").Margin("0")
            .HorizontalAlignment("Left").Visibility(this.PickMode(this.data) == "area" ? "Visible" : "Collapsed")
        inputWidth := this.PairedInputWidth()
        area.Rows(32, 32).Cols(this.LabelColumnWidth(), inputWidth, 8, inputWidth)
        button := area.Add("Button").Name("BtnPreviewArea").Grid_RowSpan(2).Tag("0")
            .Focusable("False").Cursor("Hand").ToolTip(GetLang("框选范围预览"))
            .HorizontalContentAlignment("Stretch").VerticalContentAlignment("Stretch")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
        button.InjectResources(ScreenAreaPreview.ButtonStyle(true))
        button.Width("Auto").HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
            .Margin("-7,0,4,0").SnapsToDevicePixels("True").UseLayoutRounding("True")
        labels := button.Add("Grid").Rows("*", "*")
        CmdEditorForm.Label(labels, "起始坐标").Name("RegionStartLabel").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").IsHitTestVisible("False")
        CmdEditorForm.Label(labels, "终止坐标").Name("RegionEndLabel").Grid_Row(1).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").IsHitTestVisible("False")
        for field in [["RegionStartX", 0, 1], ["RegionStartY", 0, 3]
            , ["RegionEndX", 1, 1], ["RegionEndY", 1, 3]]
            CmdEditorForm.TextBox(area, field[1]).Grid_Row(field[2]).Grid_Column(field[3])
    }

    RegionEnd(data, axis, size) => data.%"EndPos" axis%

    AddField(body, name, label, options := [], kind := "", labelTip := "") {
        isChoice := options.Length || kind == "sound"
        this.fields[name] := {label: label, options: options, kind: kind, isChoice: isChoice}
        ; 与搜索表单一致，单行控件高 28 DIP，行高 32 DIP。
        row := body.Add("Grid").Name("Row" name)
        row.Visibility(this.FieldVisible(name, this.data) ? "Visible" : "Collapsed")
        caption := CmdEditorForm.Label(row, this.FieldCaption(name, this.data)).Name("Label" name)
        if (labelTip != "")
            caption.ToolTip(labelTip)
        if (kind == "multiline") {
            row.Margin("0,0,0,8").Rows("Auto", "Auto")
            caption.HorizontalAlignment("Left").Margin("0,0,0,4")
            target := row.Add("Grid").Grid_Row(1)
        } else {
            row.Height(32).MinHeight(32)
            row.Cols(this.LabelColumnWidth(), "*")
            caption.TextWrapping("NoWrap").VerticalAlignment("Center").Margin("0")
            target := row.Add("Grid").Grid_Column(1)
        }
        if (kind == "tools")
            return target
        if (kind == "timestamp")
            return this.AddEditableCombo(target, name, VariableInputItems("timeVars", "timestamp"))
        if (kind == "name") {
            items := name == "PasteName" ? GetGuiVarReferences("customText") : GetGuiVarReferences("text")
            return this.AddEditableCombo(target, name, items).IsTextSearchEnabled("False")
        }
        if (isChoice) {
            selected := this.data.%name%
            index := 0
            if (kind == "sound") {
                ; 旧配置的声音事件在本机可能缺失或与其它事件共用文件。
                ; 保留原事件，避免编辑无关字段时改写提示音。
                if (selected != "" && selected != "静音") {
                    alias := this.soundAliases.Get(selected, "")
                    if (alias == "")
                        options.Push(selected)
                    else if (alias != selected) {
                        for i, eventName in options {
                            if (eventName == alias) {
                                options[i] := selected
                                break
                            }
                        }
                    }
                }
                index := -1
            }
            for i, value in options {
                if (selected == value)
                    index := i - 1
            }
            combo := CmdEditorForm.Combo(target, name).SelectedIndex(index)
            for value in options {
                label := this.OptionCaption(name, value)
                item := combo.Add("ComboBoxItem").Content(label)
                if (name == "Type")
                    this.AddTypeIcon(item, value)
            }
            return combo
        }
        if (kind == "macro") {
            target.Cols("*", 6, 28)
            CmdEditorForm.IconButton(target, "Edit" name, 0xE70F, "编辑宏").Grid_Column(2).Height(28).MinHeight(28)
            box := CmdEditorForm.TextBox(target, name).IsReadOnly("True")
            hint := target.Add("TextBlock").Name(name "Placeholder").Text(GetLang("倒计时自然结束后执行此宏"))
                .Margin("5,0").VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
                .Foreground("{DynamicResource TextSub}").Opacity("0.65").IsHitTestVisible("False")
            style := hint.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
            style.Add("Setter").Property("Visibility").Value("Collapsed")
            style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" name "}").Value("")
                .Add("Setter").Property("Visibility").Value("Visible")
            return box
        }
        if (kind == "file") {
            target.Cols("*", 6, 28)
            tip := name == "ImagePath" ? "选择图片" : "选择文件"
            CmdEditorForm.IconButton(target, "Browse" name, 0xE8E5, tip).Grid_Column(2)
                .Height(28).MinHeight(28).FontSize(13).SetProp("AutomationProperties.Name", GetLang(tip))
            if (name == "ImagePath")
                return this.AddEditableCombo(target, name, GetGuiVarReferences("customText")).IsTextSearchEnabled("False")
        }
        box := CmdEditorForm.TextBox(target, name, kind == "multiline" ? 112 : 28)
        if (name == "Duration" || name == "FlashDuration") {
            unitPadding := Ceil(XAMLHost.GetThemeFontSize()) + 3
            box.Padding("1.5,0," unitPadding ",0")
            target.Add("TextBlock").Name(name "Unit").Text("ms").IsHitTestVisible("False")
                .HorizontalAlignment("Right").VerticalAlignment("Center").Margin("0,0,6,0")
                .Foreground("{DynamicResource TextSub}")
        }
        return box
    }

    AddTypeIcon(item, value) {
        static glyphs := Map("软件弹窗", 0xE8A7, "音频", 0xE767, "临时提示", 0xE7E7,
            "软件气泡", 0xE90A, "自由贴", 0xE70B, "区域高亮", 0xE7A8, "屏幕边缘闪光", 0xE945, "倒计时", 0xE916)
        panel := item.Add("ComboBoxItem.ContentTemplate").Add("DataTemplate").Add("StackPanel").Orientation("Horizontal")
        panel.Add("TextBlock").Text(Chr(glyphs[value])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(16).Margin("0,0,6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        panel.Add("TextBlock").SetMarkup("Text", "{Binding}").VerticalAlignment("Center")
    }

    AddEditableCombo(parent, name, items) {
        combo := CmdEditorForm.Combo(parent, name, true).IsTextSearchEnabled("True").MaxDropDownHeight(260)
        for item in items
            CmdEditorForm.ComboItem(combo, item)
        return combo
    }

    AddCountDownTime(body) {
        data := this.data
        clock := ["14", "30", "00"]
        if (data.Param2 == "时刻") {
            clock := [data.Hour, data.Min, data.Sec]
            if (data.Param1 != "") {
                raw := Trim(data.Param1)
                parts := StrSplit(raw, ":", " `t")
                if (parts.Length >= 2 && parts.Length <= 3 && !RegExMatch(raw, "^\d{4}[-/.]"))
                    clock := [parts[1], parts[2], parts.Length == 3 ? parts[3] : "00"]
            }
        }
        this.AddCountDownParts(body, "CountDownDuration", "时长", [data.Hour, data.Min, data.Sec], 59)
        this.AddCountDownParts(body, "CountDownClock", "目标时间", clock, 23)
    }

    AddCountDownParts(body, prefix, label, values, maxHour) {
        gap := PromptGui.TimePartGap
        row := this.AddField(body, prefix, label, , "tools", prefix == "CountDownClock"
            ? GetLang("按时、分、秒填写一天中的时刻。") : GetLang("按时、分、秒填写持续时间。"))
        row.Cols("*", gap, "*", gap, "*")
        for i, part in ["Hour", "Min", "Sec"] {
            col := (i - 1) * 2
            if (i > 1)
                row.Add("TextBlock").Grid_Column(col - 1).Text(":").HorizontalAlignment("Center")
                    .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
            items := []
            Loop (i == 1 ? maxHour + 1 : 60)
                items.Push(Format("{:02}", A_Index - 1))
            items.AcceptBareName := true
            for variable in GetGuiVarReferences(["hour", "minute", "second"][i])
                items.Push(variable)
            value := values[i]
            if (IsInteger(value))
                value := Format("{:02}", Integer(value))
            this.AddEditableCombo(row, prefix part, items).Grid_Column(col).SetProp("Text", GetVariableComboText(items, GetLang(value)))
                .ToolTip(GetLang(["时", "分", "秒"][i]))
        }
    }

    FieldCaption(name, data) {
        label := this.fields[name].label
        if (name == "Text" && data.Type == "音频" && data.AudioMode == "系统语音")
            label := "语音文本"
        if (data.Type == "自由贴") {
            if (name == "PosX")
                label := "中心 X"
            else if (name == "PosY")
                label := "中心 Y"
        }
        text := GetLang(label)
        return RTrim(text, " `t:：")
    }

    OptionCaption(name, value) {
        if (name == "Beep" || name == "BubbleBeep")
            return PromptBeepCaption(value)
        if (name == "PasteTextSource" && value == "剪贴板图文")
            return GetLang("剪贴板")
        return name == "Type" && value == "区域高亮" ? GetLang("框选范围") : GetLang(value)
    }

    FieldVisible(name, data) {
        type := data.Type
        tip := type == "临时提示"
        bubble := type == "软件气泡"
        paste := type == "自由贴"
        region := type == "区域高亮"
        showRegion := region && data.RegionMode == "显示"
        flash := type == "屏幕边缘闪光"
        audio := type == "音频"
        countdown := type == "倒计时"
        showTimer := countdown && CountDownShows(data.CountDownMode)
        tipText := tip && data.TipMode == "文本"
        pasteText := paste && data.PasteMode == "文本"
        pasteShown := paste && (data.PasteMode == "文本" || data.PasteMode == "图片")
        image := tip && data.TipMode == "图片" || paste && data.PasteMode == "图片"
        text := type == "软件弹窗" || bubble || audio && data.AudioMode == "系统语音" || showRegion
            || tipText && data.TextSource == "直接填写" || pasteText && data.PasteTextSource == "直接填写"
        switch name {
            case "AudioMode": return audio
            case "TipMode": return tip
            case "BubbleScreen", "BubbleBeep": return bubble
            case "BubbleMonitor": return bubble && data.BubbleScreen == "自定义"
            case "PasteMode": return paste
            case "RegionMode": return region
            case "RegionName": return region && data.RegionMode != "关闭所有"
            case "FlashMode": return flash
            case "CountDownMode": return countdown
            case "CountDownName": return countdown && data.CountDownMode != "关闭所有"
            case "TextSource": return tipText
            case "PasteTextSource": return pasteText
            case "ImageSource": return image
            case "Text", "Vars": return text
            case "ImagePath": return image && data.ImageSource == "文件"
            case "AudioPath", "AudioPlayback": return audio && data.AudioMode == "自定义音频"
            case "AudioWait": return audio && data.AudioMode == "自定义音频" && data.AudioPlayback == "后台播放"
            case "Beep": return audio && data.AudioMode == "系统提示音"
            case "PasteName": return paste && data.PasteMode != "关闭所有"
            case "PastePosition": return pasteShown
            case "PosX", "PosY":
                return showTimer || countdown && data.CountDownMode == "关闭" && data.CountDownName == ""
                    || pasteShown && data.PastePosition == "固定位置"
            case "Color": return flash
            case "Duration": return tip || bubble || showRegion
            case "FlashDuration", "FlashCount": return flash
            case "Monitors": return flash && data.FlashMode == "自定义"
            case "Param2", "WaitEnd", "SubMacro": return showTimer
            case "CountDownDuration": return showTimer && data.Param2 == "时长"
            case "CountDownClock": return showTimer && data.Param2 == "时刻"
            case "Param1": return showTimer && data.Param2 == "时间戳"
            default: return true
        }
    }

    ReadChoices(data, state) {
        for name, field in this.fields {
            if (field.isChoice) {
                value := state.Get(name, "")
                for option in field.options {
                    if (this.OptionCaption(name, option) == value) {
                        data.%name% := option
                        break
                    }
                }
            }
        }
        data.CountDownName := Trim(state.Get("CountDownName", ""))
    }

    Refresh(state := "", *) {
        if (!IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        ui := this.ui
        data := this.data.Clone()
        ; 事件已携带受跟踪控件的快照，避免每次输入倒计时名称都阻塞查询。
        if (!IsObject(state) || !state.Has("Type") || !state.Has("CountDownMode"))
            state := ui.Query("*")
        if (this.ui != ui)
            return
        this.ReadChoices(data, state)
        changes := []
        for name in this.fields
            changes.Push({ControlName: "Row" name, PropertyName: "Visibility", Value: this.FieldVisible(name, data) ? "Visible" : "Collapsed"})
        for name in ["Text", "PosX", "PosY"]
            changes.Push({ControlName: "Label" name, PropertyName: "Text", Value: this.FieldCaption(name, data)})
        changes.Push({ControlName: "BtnCmdTargeter", PropertyName: "Visibility", Value: this.FieldVisible("Color", data) ? "Visible" : "Collapsed"})
        mode := this.PickMode(data)
        if (this.ui != ui)
            return
        if (mode != this._pickMode) {
            this.CancelPick()
            if (mode != "area" && this._previewShowing)
                this.SetAreaPreview(false)
            this.BindPickHotkey(mode)
            changes.Push(CmdEditorF1Updates(mode)*)
        }
        changes.Push({ControlName: "RegionFields", PropertyName: "Visibility", Value: mode == "area" ? "Visible" : "Collapsed"})
        if (this.ui == ui)
            ui.BatchUpdate(changes)
    }

    PickFlashColor(*) {
        if (IsObject(this.ui) && this.ui.Query("Type") == GetLang("屏幕边缘闪光"))
            MyTargetGui.ShowGui(XamlWin.BindCurrent(this, "ApplyFlashColor"))
    }

    ApplyFlashColor(x, y, color) {
        if (this.ui.Query("Type") == GetLang("屏幕边缘闪光"))
            this.ui.Update("Color", "Text", SearchColorHex(color))
    }

    Browse(field, filter, *) {
        path := FileSelect(1, this.ui.Query(field), GetLang("选择文件"), filter)
        if (path != "" && IsObject(this.ui))
            this.ui.Update(field, "Text", path)
    }

    RefreshInsertNames(*) {
        if (!IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        names := this.ui.Query("InsertKind") == GetLang("数组") ? GetArrayVariableNames() : GetGuiVarReferences("all")
        changes := [{ControlName: "InsertValue", PropertyName: "ClearItems", Value: ""}]
        for name in names {
            if (name != "")
                changes.Push({ControlName: "InsertValue", PropertyName: "AddItem", Value: name})
        }
        if (changes.Length > 1)
            changes.Push({ControlName: "InsertValue", PropertyName: "SelectedIndex", Value: "0"})
        this.ui.BatchUpdate(changes)
    }

    AppendSelection(asValue, *) {
        name := VariableSelectionName(this.ui.Query("InsertValue"))
        if (name == "")
            return
        if (asValue) {
            prefix := this.ui.Query("InsertKind") == GetLang("数组") ? "ε" : ""
            name := "{" prefix name "}"
        }
        this.ui.Update("Text", "Text", this.ui.Query("Text") name)
    }

    PickMode(data) {
        if (data.Type == "区域高亮" && data.RegionMode == "显示")
            return "area"
        return this.FieldVisible("PosX", data) ? "point" : ""
    }

    BindPickHotkey(mode) {
        if (mode == "" && this._pickHotkeys.Length) {
            WinHotkey.UnregisterAll(this._pickHotkeys)
            this._pickHotkeys := []
        } else if (mode != "" && !this._pickHotkeys.Length) {
            this._pickHotkeys := WinHotkey.Register(["F1"], this.OnF1.Bind(this), this.ui.wpfHwnd, true)
        }
        this._pickMode := mode
    }

    OnF1(*) {
        if (this._pickMode == "area") {
            this.PickScreen()
        } else if (this._pickMode == "point" && IsObject(this.ui)) {
            this.CancelPick()
            point := Buffer(8)
            if (DllCall("user32\GetCursorPos", "Ptr", point, "Int"))
                this.ApplyPick(this.ui, "point", NumGet(point, 0, "Int"), NumGet(point, 4, "Int"), 0, 0)
        }
    }

    PickScreen(*) {
        ui := this.ui
        mode := this._pickMode
        if (!IsObject(ui) || mode == "" || this._pickAction != "")
            return
        ; 标题栏点击可能尚未松开，按键状态异常时放弃本次拾取。
        if !KeyWait("LButton", "T0.5")
            return
        if (this.ui != ui || this._pickMode != mode || this._pickAction != ""
            || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        action := this.ApplyPick.Bind(this, ui, mode)
        this._pickAction := action
        cancelKeys := []
        try {
            cancelKeys := WinHotkey.Register(["Escape"], this.CancelPick.Bind(this), ui.wpfHwnd, true)
            ui.Update("BtnCmdF1", "Tag", "1")
            if (mode == "area")
                this._areaPreview.Hide()
            TogSelectArea(true, action, true, mode == "point")
        } finally {
            WinHotkey.UnregisterAll(cancelKeys)
            if (this._pickAction == action)
                this._pickAction := ""
            if (this.ui == ui) {
                ui.Update("BtnCmdF1", "Tag", "0")
                this.RefreshAreaPreview()
            }
        }
    }

    CancelPick(*) {
        if (this._pickAction != "" && MainSoftData.SelectAreaAction == this._pickAction)
            SelectAreaCancel()
    }

    ApplyPick(ui, mode, x1, y1, x2, y2) {
        if (this.ui != ui || this._pickMode != mode)
            return
        if (mode == "area") {
            this.ApplyRegion(ui, x1, y1, x2, y2)
        } else {
            ui.BatchUpdate([
                {ControlName: "PosX", PropertyName: "Text", Value: String(x1)},
                {ControlName: "PosY", PropertyName: "Text", Value: String(y1)}])
        }
    }

    ApplyRegion(ui, x1, y1, x2, y2) {
        if (this.ui != ui || this._pickMode != "area" || x2 <= x1 || y2 <= y1)
            return
        ui.BatchUpdate([
            {ControlName: "RegionStartX", PropertyName: "Text", Value: String(x1)},
            {ControlName: "RegionStartY", PropertyName: "Text", Value: String(y1)},
            {ControlName: "RegionEndX", PropertyName: "Text", Value: String(x2)},
            {ControlName: "RegionEndY", PropertyName: "Text", Value: String(y2)}])
        this.RefreshAreaPreview()
    }

    ToggleAreaPreview(*) {
        if (this._pickMode == "area" && this._pickAction == "")
            this.SetAreaPreview(!this._previewShowing)
    }

    SetAreaPreview(showing) {
        this._previewShowing := showing
        this.ui.Update("BtnPreviewArea", "Tag", showing ? "1" : "0")
        this.RefreshAreaPreview()
    }

    RefreshAreaPreview(*) {
        if (!IsObject(this.ui) || !this._previewShowing || this._pickAction != "" || this._pickMode != "area") {
            this._areaPreview.Hide()
            return
        }
        ui := this.ui
        state := ui.Query("RegionStartX", "RegionStartY", "RegionEndX", "RegionEndY")
        x1 := state.Get("RegionStartX", ""), y1 := state.Get("RegionStartY", "")
        x2 := state.Get("RegionEndX", ""), y2 := state.Get("RegionEndY", "")
        resolve := (value) => value
        try {
            x := PromptRangeAxis(x1, x2, resolve)
            y := PromptRangeAxis(y1, y2, resolve)
        } catch ValueError {
            this._areaPreview.Hide()
            return
        }
        this._areaPreview.Show(x[1], y[1], x[2], y[2], this.ApplyRegion.Bind(this, ui))
    }

    ReadRegion(data, state) {
        for axis, size in Map("X", "Width", "Y", "Height") {
            start := Trim(state.Get("RegionStart" axis, ""))
            end := Trim(state.Get("RegionEnd" axis, ""))
            if (start == "" || (end == "" && this.RegionEnd(this.data, axis, size) != ""))
                throw ValueError(GetLang("提示参数不能为空") ": " GetLang("框选范围"))
            if (IsNumber(start) && (end == "" ? IsNumber(data.%size%) : IsNumber(end)))
                PromptRangeAxis(start, end, (value) => value)
            startField := "Pos" axis, endField := "EndPos" axis
            data.%startField% := start
            data.%endField% := end
        }
    }

    ReadData() {
        data := this.data.Clone()
        state := this.ui.Query("*")
        this.ReadChoices(data, state)
        for name, field in this.fields {
            if (name == "Remark" || field.isChoice || field.kind == "tools" || !this.FieldVisible(name, data))
                continue
            value := state.Get(name, "")
            data.%name% := name == "Text" ? GetLangStr(value, 2)
                : field.kind == "macro" ? GetLangMacro(value, 2)
                : field.kind == "name" ? TranslateBuiltinVarReferences(Trim(value)) : Trim(value)
            if (name != "Text" && field.kind != "name" && field.kind != "macro" && data.%name% == "")
                throw ValueError(GetLang("提示参数不能为空") ": " GetLang(field.label))
        }
        if (this.FieldVisible("Text", data) && data.Type != "区域高亮" && Trim(data.Text) == "") {
            if (data.Type == "音频")
                throw ValueError(GetLang("提示参数不能为空") ": " GetLang("语音文本"))
            throw ValueError(GetLang("提示内容不能为空"))
        }
        if (this.PickMode(data) == "area")
            this.ReadRegion(data, state)
        if (data.Type == "倒计时" && CountDownShows(data.CountDownMode))
            this.ReadCountDownTime(data, state)
        for name, range in Map("PosX", [-32768, 32767], "PosY", [-32768, 32767],
            "Duration", [1, 600000], "BubbleMonitor", [1, MonitorGetCount()], "FlashDuration", [50, 5000], "FlashCount", [1, 20]) {
            if (this.FieldVisible(name, data) && IsNumber(data.%name%))
                PromptInt(data.%name%, range[1], range[2])
        }
        if (this.FieldVisible("Color", data) && !InStr(data.Color, "{") && !RegExMatch(data.Color, "i)^#?[0-9a-f]{6}$"))
            throw ValueError(GetLang("颜色使用六位十六进制 RGB"))
        if (this.FieldVisible("Monitors", data) && !InStr(data.Monitors, "{"))
            PromptMonitorNumbers(data.Monitors)
        return data
    }

    EditEndMacro(*) {
        ui := this.ui
        if (!IsObject(ui) || this._closed)
            return
        if (!this.HasOwnProp("EndMacroGui"))
            this.EndMacroGui := MacroEditGui()
        this.EndMacroGui.OwnerHwnd := MainSoftData.IsModalSubGui ? ui.wpfHwnd : ""
        this.EndMacroGui.ParentTile := GetLang("倒计时") " · " GetLang("结束宏") " - "
        this.EndMacroGui.SureBtnAction := (commands) => this.UpdateEndMacro(ui, commands)
        this.EndMacroGui.ShowGui(ui.Query("SubMacro"), true)
    }

    UpdateEndMacro(ui, commands) {
        if (this.ui == ui && !this._closed)
            ui.Update("SubMacro", "Text", GetLangMacro(commands, 1))
    }

    ReadCountDownTime(data, state) {
        if (data.Param2 == "时间戳") {
            data.Param1 := VariableInputText(data.Param1)
            return
        }
        duration := data.Param2 == "时长"
        prefix := duration ? "CountDownDuration" : "CountDownClock"
        parts := []
        for part in ["Hour", "Min", "Sec"]
            parts.Push(VariableInputText(Trim(state.Get(prefix part, ""))))
        limits := duration ? [8760, 525600, 31536000] : [23, 59, 59]
        for i, value in parts {
            if (value == "")
                throw ValueError(GetLang("提示参数不能为空") ": " GetLang(["小时", "分钟", "秒数"][i]))
            if (IsNumber(value))
                PromptInt(value, 0, limits[i])
        }
        if (!duration) {
            data.Param1 := parts[1] ":" parts[2] ":" parts[3]
            return
        }
        data.Hour := parts[1], data.Min := parts[2], data.Sec := parts[3]
        if (IsNumber(data.Hour) && IsNumber(data.Min) && IsNumber(data.Sec) && data.Hour * 3600 + data.Min * 60 + data.Sec <= 0)
            throw ValueError(GetLang("倒计时时长必须大于零"))
        data.Seconds := 0
    }

    GetCommand(data, preview := false) {
        if (preview) {
            if (this.previewSerial == "")
                this.previewSerial := AllocateCommandSerial("提示")
            data.SerialStr := this.previewSerial
        } else if (data.SerialStr == "")
            data.SerialStr := AllocateCommandSerial("提示")
        command := FormatCommandAutoRemark(data, this.ui.Query("Remark"), this._autoRemark, GenerateCommandAutoRemark, !preview)
        SaveMacroCMDData(data)
        return command
    }

    Save(*) {
        try command := this.GetCommand(this.ReadData())
        catch as err {
            RmtDialog.Info(err.Message, "", "Owner" this.ui.wpfHwnd)
            return
        }
        action := this.SureBtnAction
        this.Close()
        if (IsObject(action))
            action(command)
    }

    Preview(*) {
        try command := this.GetCommand(this.ReadData(), true)
        catch as err {
            RmtDialog.Info(err.Message, "", "Owner" this.ui.wpfHwnd)
            return
        }
        try RunEditorMacroPreview(command)
        finally {
            CfgDelete(PromptFile, SettingSection, this.previewSerial)
            if (MySoftData.DataCacheMap.Has(this.previewSerial))
                MySoftData.DataCacheMap.Delete(this.previewSerial)
        }
    }

    OnLoaded(ui, *) {
        if (this.ui == ui) {
            XamlWin.OnLoadTheme(ui)
            this._playHotkeys := WinHotkey.Register(["!l"], (*) => this.Preview(), ui.wpfHwnd, true)
            this.Refresh()
        }
    }

    OnClosing(ui, *) {
        if (this.ui != ui)
            return
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        this.CancelPick()
        this.BindPickHotkey("")
        this._previewShowing := false
        this._areaPreview.Hide()
        if (this.HasOwnProp("disabledOwner")) {
            try SafeGuiFromHwnd(this.disabledOwner).Opt("-Disabled")
            this.DeleteProp("disabledOwner")
        }
        this.ui := ""
        this._closed := true
        if (this.HasOwnProp("EndMacroGui"))
            try this.EndMacroGui._CloseWindow()
    }

    Close(*) {
        ui := this.ui
        this.OnClosing(ui)
        if (IsObject(ui))
            try ui.Update("Window", "Close", "")
    }
}
