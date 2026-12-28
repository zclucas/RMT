    ; 开发选择器：保留单项选择，并支持逐项预览、确认整条选择链。
    _FluentPickerXaml() {
        if (A_IsCompiled)
            return ""
        root := RmtPaths.App("Main\DevTools\Fluent\")
        single := JSON.parse(FileRead(root "candidates.json", "UTF-8"))
        this._fluentSingles := [single["pet"], single]
        this._fluentSingle := this._fluentSingles[1]
        this._fluentSets := [JSON.parse(FileRead(root "series.json", "UTF-8")),
            JSON.parse(FileRead(root "mouse-series.json", "UTF-8")),
            JSON.parse(FileRead(root "drag-series.json", "UTF-8")),
            JSON.parse(FileRead(root "transfer-series.json", "UTF-8"))]
        this._fluentSetIndex := 4
        this._fluentGroups := this._fluentSets[this._fluentSetIndex]["groups"]
        if (this._fluentSets[1]["groups"].Length != 7 || this._fluentSets[2]["groups"].Length != 9 || this._fluentSets[3]["groups"].Length != 2 || this._fluentGroups.Length != 2 || this._fluentSingle["icons"].Length != 30 || single["icons"].Length != 30)
            throw Error("Fluent 候选配置不完整")
        for series in this._fluentSets {
            for group in series["groups"] {
                if (group["icons"].Length != 30)
                    throw Error(group["label"] " 必须提供 30 个候选")
            }
        }
        ; 每次打开从空白开始，撤销上一轮的临时标签预览。
        this._ClearFluentSelection(false)
        this._fluentMode := this._fluentSingle.Get("defaultMode", "single")
        this._fluentGroupIndex := this._fluentSets[this._fluentSetIndex].Get("defaultGroup", 1)
        this._fluentCandidates := this._fluentMode == "single" ? this._fluentSingle["icons"] : this._fluentGroups[this._fluentGroupIndex]["icons"]
        this._fluentTarget := this._fluentMode == "single" ? this._fluentSingle["label"] : this._fluentGroups[this._fluentGroupIndex]["label"]
        this._fluentSingleSelected := 0
        this._fluentSelected := this._FluentSelectedIndex()
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        chain := this._FluentGroupsXaml()
        label := XAML_Generator("Grid").Width(CmdEditorForm.LabelWidth()).VerticalAlignment("Center")
        CmdEditorForm.Label(label, "Label").FontSize(CmdEditorForm.FontSize())
        return '<Border ' ns ' Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1" CornerRadius="{DynamicResource CardRadius}" Margin="2,0,3,10">'
            . '<StackPanel><Border Background="{DynamicResource TitleBarColor}" Padding="12,10"><TextBlock Text="' GetLang("Fluent 图标选择") '" Foreground="{DynamicResource TitleBarForeground}" FontWeight="Bold"/></Border><StackPanel Margin="14,12">'
            . '<StackPanel Orientation="Horizontal" Margin="0,0,0,12"><RadioButton Name="FluentModeSeries" Content="' GetLang("系列选择") '" GroupName="FluentPickerMode" IsChecked="False" VerticalAlignment="Center" Margin="0,0,20,0"/><RadioButton Name="FluentModeSingle" Content="' GetLang("单项选择") '" GroupName="FluentPickerMode" IsChecked="True" VerticalAlignment="Center" Margin="0"/></StackPanel>'
            . '<StackPanel Name="FluentSeriesPanel"><ComboBox Name="FluentSeriesSet" Width="220" HorizontalAlignment="Left" SelectedIndex="3" Margin="0,0,0,10"><ComboBoxItem Content="' EscapeXamlXml(GetLang("选择链")) '"/><ComboBoxItem Content="' EscapeXamlXml(GetLang("鼠标按键")) '"/><ComboBoxItem Content="' EscapeXamlXml(GetLang("鼠标拖拽")) '"/><ComboBoxItem Content="' EscapeXamlXml(GetLang("扩展与下载")) '"/></ComboBox>'
            . '<WrapPanel Name="FluentGroupPanel">' chain '</WrapPanel><TextBlock Text="' GetLang("点击上方项目切换 30 个候选。鼠标拖拽提供手势、指针和起终点路径图标；系列卡片显示预览。") '" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}" Margin="0,2,0,4"/>'
            . '<TextBlock Text="' GetLang("逐项确定后复制当前系列结果；鼠标九项须用不同图标。切换系列、模式或重新打开会清空上一轮选择。") '" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}" Margin="0,0,0,12"/></StackPanel>'
            . '<StackPanel Orientation="Horizontal" Margin="0,0,0,10">' label.ToString()
            . '<ComboBox Name="FluentSingleSet" Width="150" SelectedIndex="0"><ComboBoxItem Content="' this._XmlEsc(GetLang("桌宠")) '"/><ComboBoxItem Content="' this._XmlEsc(GetLang("结果变量")) '"/></ComboBox>'
            . '<TextBox Name="FluentTarget" Visibility="Collapsed" Text="' EscapeXamlXml(GetLang(this._fluentTarget)) '" IsReadOnly="True" Width="150" Style="{StaticResource RmtSingleLineTextBox}"/>'
            . '<TextBlock Text="' GetLang("30 个候选 · Fluent / 组合") '" VerticalAlignment="Center" Margin="16,0,0,0" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<ScrollViewer HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Disabled"><Grid Name="FluentCandidates">' this._FluentTilesXaml() '</Grid></ScrollViewer>'
            . '<WrapPanel Name="FluentSeriesActions" Margin="0,12,0,0"><Button Name="FluentConfirm" Content="' GetLang("确定此项") '" Padding="12,4" Margin="0,0,8,6" IsEnabled="False"/>'
            . '<Button Name="FluentResetCurrent" Content="' GetLang("恢复当前") '" Padding="12,4" Margin="0,0,8,6"/><Button Name="FluentResetAll" Content="' GetLang("恢复全部原图") '" Padding="12,4" Margin="0,0,8,6"/>'
            . '<Button Name="FluentCopyAll" Content="' GetLang("复制整组结果") '" Padding="12,4" Margin="0,0,12,6" IsEnabled="False"/><TextBlock Name="FluentProgress" Text="0 / 2 ' GetLang("已确定") '" VerticalAlignment="Center" Margin="0,0,0,6"/></WrapPanel>'
            . '<TextBox Name="FluentSelection" IsReadOnly="True" Text="' GetLang("尚未选择图标") '" AcceptsReturn="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Height="142" Style="{StaticResource RmtMultiLineTextBox}" Margin="0,8,0,0"/>'
            . '</StackPanel></StackPanel></Border>'
    }

    _FluentMeaning(icon) {
        meaning := icon["meaning"]
        if (MainSoftData.Lang == "简中" || meaning == "")
            return meaning
        translated := GetLang(meaning)
        if (translated != meaning)
            return translated
        return RegExReplace(icon["name"], "i) / (Regular|Filled)$", "")
    }

    _FluentTilesXaml() {
        tiles := ""
        for i, icon in this._fluentCandidates {
            tiles .= '<Button Name="FluentTile_' i '" Margin="3" Padding="5,8" MinHeight="120" Background="{DynamicResource BgColor}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" HorizontalContentAlignment="Stretch" Cursor="Hand" ToolTip="' EscapeXamlXml(icon["symbol"] "`n" icon["meaning"]) '">'
                . '<StackPanel><Viewbox Width="32" Height="32" Margin="0,0,0,8"><Canvas Width="24" Height="24"><Path Data="' EscapeXamlXml(icon["data"]) '" Fill="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"/></Canvas></Viewbox>'
                . '<TextBlock Text="' EscapeXamlXml(icon["name"]) '" TextAlignment="Center" TextWrapping="Wrap" FontSize="10" Height="40"/>'
                . '<TextBlock Text="' EscapeXamlXml(this._FluentMeaning(icon)) '" TextAlignment="Center" Foreground="{DynamicResource TextSub}" FontSize="10"/></StackPanel></Button>'
        }
        return '<UniformGrid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Rows="2" Columns="15" MinWidth="1080" Width="{Binding ViewportWidth, RelativeSource={RelativeSource AncestorType=ScrollViewer}}">' tiles '</UniformGrid>'
    }

    _InitFluentPicker() {
        if (A_IsCompiled)
            return
        this._Bind("FluentModeSeries", "Click", ObjBindMethod(this, "_OnFluentMode", "series"))
        this._Bind("FluentModeSingle", "Click", ObjBindMethod(this, "_OnFluentMode", "single"))
        this._Bind("FluentSingleSet", "SelectionChanged", ObjBindMethod(this, "_OnFluentSingleSet"))
        this._Bind("FluentSeriesSet", "SelectionChanged", ObjBindMethod(this, "_OnFluentSet"))
        this._BindFluentGroups()
        this._Bind("FluentConfirm", "Click", ObjBindMethod(this, "_OnFluentConfirm"))
        this._Bind("FluentResetCurrent", "Click", ObjBindMethod(this, "_OnFluentReset", false))
        this._Bind("FluentResetAll", "Click", ObjBindMethod(this, "_OnFluentReset", true))
        this._Bind("FluentCopyAll", "Click", ObjBindMethod(this, "_OnFluentCopyAll"))
        this._BindFluentTiles()
        this._UpdateFluentState()
    }

    _BindFluentTiles() {
        loop 30
            this._Bind("FluentTile_" A_Index, "Click", ObjBindMethod(this, "_OnFluentPick", A_Index))
    }

    _OnFluentSingleSet(*) {
        index := this.ui.Query("FluentSingleSet>SelectedIndex")
        if !IsInteger(index) || index < 0 || index >= this._fluentSingles.Length
            return
        this._ClearFluentSelection()
        this._fluentSingle := this._fluentSingles[index + 1]
        this._OnFluentMode("single")
    }

    _OnFluentMode(mode, *) {
        if (mode != this._fluentMode)
            this._ClearFluentSelection()
        this._fluentMode := mode
        if (mode == "series") {
            group := this._fluentGroups[this._fluentGroupIndex]
            this._fluentCandidates := group["icons"]
            this._fluentTarget := group["label"]
        } else {
            this._fluentCandidates := this._fluentSingle["icons"]
            this._fluentTarget := this._fluentSingle["label"]
        }
        this._RefreshFluentCandidates()
    }

    _OnFluentGroup(index, *) {
        if (index < 1 || index > this._fluentGroups.Length)
            return
        this._fluentGroupIndex := index
        this._OnFluentMode("series")
    }

    _RefreshFluentCandidates() {
        this.ui.Update("FluentCandidates", "ClearItems", "")
        this.ui.Update("FluentCandidates", "AddXamlItem", this._FluentTilesXaml())
        this._BindFluentTiles()
        this._UpdateFluentState()
    }

    _FluentSelectedIndex() {
        if (this._fluentMode == "single")
            return this._fluentSingleSelected
        if (!this._fluentDraft.Has(this._fluentTarget))
            return 0
        chosen := this._fluentDraft[this._fluentTarget]["symbol"]
        for i, icon in this._fluentCandidates {
            if (icon["symbol"] == chosen)
                return i
        }
        return 0
    }

    _OnFluentPick(index, *) {
        if (index < 1 || index > this._fluentCandidates.Length)
            return
        icon := this._fluentCandidates[index]
        if (this._fluentMode == "single") {
            this._fluentSingleSelected := index
            if (this._fluentTarget == "结果变量" || this._fluentTarget == "桌宠")
                RmtFormLabel.PreviewGlyph(RmtFormLabel.GlyphFor(this._fluentTarget), icon["data"])
            A_Clipboard := this._fluentTarget " → " icon["symbol"]
        } else {
            if (this._fluentSetIndex == 2) {
                for group in this._fluentGroups {
                    label := group["label"]
                    if (label != this._fluentTarget && this._fluentDraft.Has(label) && this._fluentDraft[label]["symbol"] == icon["symbol"]) {
                        this.ui.Update("FluentSelection", "Text", Format(GetLang("此图标已用于“{}”，请为九个鼠标按键选择不同图标。"), GetLang(label)))
                        return
                    }
                }
            }
            this._fluentDraft[this._fluentTarget] := icon
            if (this._fluentConfirmed.Has(this._fluentTarget))
                this._fluentConfirmed.Delete(this._fluentTarget)
            this._PreviewFluentGroup(this._fluentTarget, icon["data"])
        }
        this._UpdateFluentState()
    }

    _OnFluentConfirm(*) {
        if (this._fluentMode != "series" || !this._fluentDraft.Has(this._fluentTarget))
            return
        this._fluentConfirmed[this._fluentTarget] := true
        this._UpdateFluentState()
    }

    _OnFluentReset(all, *) {
        for group in this._fluentGroups {
            label := group["label"]
            if (!all && label != this._fluentTarget)
                continue
            if (this._fluentDraft.Has(label))
                this._fluentDraft.Delete(label)
            if (this._fluentConfirmed.Has(label))
                this._fluentConfirmed.Delete(label)
            this._PreviewFluentGroup(label)
        }
        this._UpdateFluentState()
    }

    _FluentSeriesText(includeSources := false) {
        text := ""
        for group in this._fluentGroups {
            label := group["label"]
            selected := this._fluentDraft.Has(label)
            text .= (text == "" ? "" : "`n") GetLang(label) " → " (selected ? this._fluentDraft[label]["symbol"] : GetLang("未选择"))
            if (!includeSources && selected)
                text .= this._fluentConfirmed.Has(label) ? "（" GetLang("已确定") "）" : "（" GetLang("预览中") "）"
        }
        if (includeSources) {
            text := GetLang(this._fluentSets[this._fluentSetIndex]["name"]) " " GetLang("Fluent 图标调整") "`n" text "`n`n" GetLang("官方来源：") "`n"
            for group in this._fluentGroups {
                icon := this._fluentDraft[group["label"]]
                text .= GetLang(group["label"]) "：" icon["source"] "`n"
                if (icon.Has("componentSource"))
                    text .= "  " GetLang("组合元素：") icon["componentSource"] "`n"
            }
        }
        return text
    }

    _OnFluentCopyAll(*) {
        if (this._FluentConfirmedCount() != this._fluentGroups.Length) {
            this.ui.Update("FluentSelection", "Text", GetLang("请先为当前系列的每一项选择图标，并点击“确定此项”。") "`n" this._FluentSeriesText())
            return
        }
        A_Clipboard := this._FluentSeriesText(true)
        this.ui.Update("FluentSelection", "Text", GetLang("整组结果已复制，可粘贴给我统一调整正式映射。") "`n" A_Clipboard)
    }

    _UpdateFluentState() {
        series := this._fluentMode == "series"
        this._fluentSelected := this._FluentSelectedIndex()
        batch := [{ControlName: "FluentTarget", PropertyName: "Text", Value: GetLang(this._fluentTarget)},
            {ControlName: "FluentSingleSet", PropertyName: "Visibility", Value: series ? "Collapsed" : "Visible"},
            {ControlName: "FluentTarget", PropertyName: "Visibility", Value: series ? "Visible" : "Collapsed"},
            {ControlName: "FluentModeSeries", PropertyName: "IsChecked", Value: series ? "True" : "False"},
            {ControlName: "FluentModeSingle", PropertyName: "IsChecked", Value: series ? "False" : "True"},
            {ControlName: "FluentSeriesPanel", PropertyName: "Visibility", Value: series ? "Visible" : "Collapsed"},
            {ControlName: "FluentSeriesActions", PropertyName: "Visibility", Value: series ? "Visible" : "Collapsed"},
            {ControlName: "FluentConfirm", PropertyName: "IsEnabled", Value: series && this._fluentSelected ? "True" : "False"},
            {ControlName: "FluentCopyAll", PropertyName: "IsEnabled", Value: this._FluentConfirmedCount() == this._fluentGroups.Length ? "True" : "False"},
            {ControlName: "FluentProgress", PropertyName: "Text", Value: this._FluentConfirmedCount() " / " this._fluentGroups.Length " " GetLang("已确定")}]
        for i, group in this._fluentGroups {
            label := group["label"]
            chosen := this._fluentDraft.Has(label)
            state := this._fluentConfirmed.Has(label) ? GetLang("已确定") : (chosen ? GetLang("预览中") : GetLang("未选择"))
            batch.Push({ControlName: "FluentStatus_" i, PropertyName: "Text", Value: state})
            batch.Push({ControlName: "FluentGroup_" i, PropertyName: "BorderBrush", Value: i == this._fluentGroupIndex ? "{DynamicResource Accent}" : "{DynamicResource ControlBorder}"})
            batch.Push({ControlName: "FluentGroup_" i, PropertyName: "ToolTip", Value: chosen ? this._fluentDraft[label]["symbol"] : GetLang("当前正式图标")})
        }
        loop 30
            batch.Push({ControlName: "FluentTile_" A_Index, PropertyName: "BorderBrush", Value: A_Index == this._fluentSelected ? "{DynamicResource Accent}" : "{DynamicResource ControlBorder}"})
        text := series ? this._FluentSeriesText() : (this._fluentSelected ? GetLang("已复制：") GetLang(this._fluentTarget) " → " this._fluentCandidates[this._fluentSelected]["symbol"] : GetLang("点击图标复制官方名称，选定后统一替换对应标签。"))
        batch.Push({ControlName: "FluentSelection", PropertyName: "Text", Value: text})
        this.ui.BatchUpdate(batch)
    }

    _FluentConfirmedCount() {
        count := 0
        for group in this._fluentGroups {
            if (this._fluentConfirmed.Has(group["label"]))
                count += 1
        }
        return count
    }

    _FluentGroupsXaml() {
        tiles := ""
        for i, group in this._fluentGroups {
            label := group["label"]
            preview := XAML_Generator("Grid").Width(26).Height(26)
            if (glyph := RmtFormLabel._ChainGlyph(label)) {
                view := RmtFormLabel._AddGlyph(preview, glyph, 26)
                view._Children[1]._Children[1].Name("FluentChainPath_" i)
            } else {
                data := this._fluentDraft.Has(label) ? this._fluentDraft[label]["data"] : group["icons"][1]["data"]
                view := preview.Add("Viewbox").Width(26).Height(26)
                view.Add("Canvas").Width(24).Height(24).Add("Path").Name("FluentChainPath_" i).Data(data)
                    .SetMarkup("Fill", "{DynamicResource TextMain}")
            }
            tiles .= '<Button xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="FluentGroup_' i '" Width="116" Margin="0,0,6,6" Padding="8" Foreground="{DynamicResource TextMain}" Background="{DynamicResource BgColor}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" Cursor="Hand"><StackPanel>' preview.ToString()
                . '<TextBlock Text="' EscapeXamlXml(GetLang(label)) '" FontSize="16" TextAlignment="Center" Margin="0,5,0,3"/><TextBlock Name="FluentStatus_' i '" Text="' GetLang("未选择") '" FontSize="11" TextAlignment="Center" Foreground="{DynamicResource TextSub}"/></StackPanel></Button>'
        }
        return tiles
    }

    _BindFluentGroups() {
        for i, group in this._fluentGroups
            this._Bind("FluentGroup_" i, "Click", ObjBindMethod(this, "_OnFluentGroup", i))
    }

    _OnFluentSet(*) {
        index := this.ui.Query("FluentSeriesSet>SelectedIndex")
        if (!IsNumber(index))
            return
        index := Integer(index) + 1
        if (index < 1 || index > this._fluentSets.Length || index == this._fluentSetIndex)
            return
        this._ClearFluentSelection()
        this._fluentSetIndex := index
        this._fluentGroups := this._fluentSets[index]["groups"]
        this._fluentGroupIndex := this._fluentSets[this._fluentSetIndex].Get("defaultGroup", 1)
        this.ui.Update("FluentGroupPanel", "ClearItems", "")
        this.ui.Update("FluentGroupPanel", "AddXamlItem", '<WrapPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">' this._FluentGroupsXaml() '</WrapPanel>')
        this._BindFluentGroups()
        this._OnFluentMode("series")
    }

    _PreviewFluentGroup(label, data := "") {
        if (glyph := RmtFormLabel._ChainGlyph(label)) {
            RmtFormLabel.PreviewGlyph(glyph, data)
            return
        }
        for i, group in this._fluentGroups {
            if (group["label"] == label) {
                this.ui.Update("FluentChainPath_" i, "Data", data != "" ? data : group["icons"][1]["data"])
                return
            }
        }
    }

    _ClearFluentSelection(updateCards := true) {
        for glyph, data in RmtFormLabel._PreviewIcons.Clone()
            RmtFormLabel.PreviewGlyph(glyph)
        this._fluentDraft := Map()
        this._fluentConfirmed := Map()
        this._fluentSingleSelected := 0
        this._fluentSelected := 0
        if (updateCards) {
            for group in this._fluentGroups
                this._PreviewFluentGroup(group["label"])
        }
    }
