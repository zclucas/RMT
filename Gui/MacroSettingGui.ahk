#Requires AutoHotkey v2.0

; =====================================================================
; 宏高级设置 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(tableIndex, itemIndex) / OwnerHwnd
; =====================================================================

class MacroSettingGui {
    ; 显示顺序与历史配置编号分离，禁止改动 RuntimeChoice 中的旧编号。
    static KeyModeOptions := ["AHK Send", "AHI", "VIIPER", "keybd_event"]
    static KeyModeLabels := ["AHK", "AHI", "VIIPER", "keybd_event"]

    static KeyModeCode(index) {
        return index >= 0 && index < this.KeyModeOptions.Length
            ? RuntimeChoice.Code("KeyMode", this.KeyModeOptions[index + 1]) : 0
    }
    static MacroRules := [
        {key: "pre", title: "开始前", field: "PreMacro"},
        {key: "post", title: "正常结束后", field: "PostMacro"},
        {key: "stop", title: "被终止时", field: "StopMacro"}]
    static CueRules := [
        {key: "pre", title: "开始时"}, {key: "post", title: "正常结束时"},
        {key: "stop", title: "被终止时"}]
    static CueNames := ["开始提示音", "结束提示音", "终止提示音"]
    __new() {
        this.ui := ""
        this.Gui := ""
        this.OwnerHwnd := ""
        this._closed := true
        this.TableID := ""
        this.ItemID := ""
        this.DisabledOwner := 0
        this.MacroGui := ""     ; 自动执行宏的编辑器（首次点击时创建）
        this._refreshing := false
    }

    ; 表身份 = TableItem 对象（位置不代表身份）
    ShowGui(tableItem, itemIndex) {
        item := GetItemByIndex(tableItem, itemIndex)
        if (!item)
            return
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this.TableID := tableItem.ID
        this.ItemID := item.ID
        try {
            this._BuildAndShow()
            if (this.OwnerHwnd && MainSoftData.IsModalSubGui
                && DllCall("IsWindowEnabled", "Ptr", this.OwnerHwnd)) {
                SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
                this.DisabledOwner := this.OwnerHwnd
            }
            this.Init(item)
            if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
                this._CloseWindow()
        } catch as err {
            this._CloseWindow()
            throw err
        }
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        this._closed := false
        this._title := GetLang("宏高级设置")
        labelWidth := CmdEditorForm.LabelWidth()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows("30", "*", "52")
        XAMLHost.AddTitleBar(main, this._title, "30", "BtnClosePanel")
        scroll := main.Add("ScrollViewer").Grid_Row(1).VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        body := scroll.Add("StackPanel").Margin("16,12,16,12")
        base := body.Add("Grid").Margin("0,0,0,16")
        base.Cols(labelWidth, "0.85*", "32", "12", labelWidth, "*", "28")
        CmdEditorForm.Label(base, "输入方式").VerticalAlignment("Center")
        combo := base.Add("ComboBox").Grid_Column(1).Name("TKTypeCombo").Height(28)
        for index, text in GetLangArr(MacroSettingGui.KeyModeLabels) {
            option := combo.Add("ComboBoxItem").Content(text)
            ; 暂时隐藏 keybd_event，保留索引及旧配置，后续可恢复。
            if (MacroSettingGui.KeyModeOptions[index] == "keybd_event")
                option.Visibility("Collapsed").IsEnabled("False")
        }
        FrontInfoGui._AddSquareHelpBtn(base, "BtnHelp", MacroSettingGui.KeyModeHelpTip()).Grid_Column(2)
        CmdEditorForm.Label(base, "目标窗口").Grid_Column(4).VerticalAlignment("Center")
        base.Add("TextBox").Grid_Column(5).Name("BindWindowCon").IsReadOnly("True")
            .Style("{StaticResource RmtSingleLineTextBox}").Height(28).Margin("0,0,4,0")
        this._IconButton(base, "BtnBindWinEdit", 0xE70F, "编辑目标窗口").Grid_Column(6)

        cueSection := this._Section(body, "提示音", "BtnAddCue", "未添加的时机保持静音。", 0xE767)
        cueItems := cueSection.Add("UniformGrid").SetProp("Rows", 1).Columns(3).Margin("4,4,4,4")
        for rule in MacroSettingGui.CueRules {
            row := cueItems.Add("Border").Name("CueRow_" rule.key).Margin("4,0").Visibility("Collapsed")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("4")
                .Background("{DynamicResource InputBg}").Add("Grid")
            row.Cols("*", "28", "28")
            cue := row.Add("ComboBox").Name("CueSound_" rule.key).Height(28)
                .BorderThickness("0").Background("{DynamicResource InputBg}")
            for index, text in GetLangArr(MacroSettingGui.CueNames)
                cue.Add("ComboBoxItem").Name("CueOption_" rule.key "_" index).Content(text)
            this._IconButton(row, "CuePlay_" rule.key, 0xE768, "播放").Grid_Column(1)
                .BorderThickness("0").Background("Transparent")
            this._Button(row, "CueRemove_" rule.key, "×").Grid_Column(2)
                .BorderThickness("0").Background("Transparent").ToolTip(GetLang("删除"))
            row.Add("Border").Grid_Column(1).BorderBrush("{DynamicResource ControlBorder}")
                .BorderThickness("1,0,1,0").IsHitTestVisible("False")
        }
        macroSection := this._Section(body, "生命周期宏", "BtnAddMacro", "每个时机执行一次。", 0xE895)
        for rule in MacroSettingGui.MacroRules {
            row := this._RuleRow(macroSection, "MacroRow_" rule.key)
            row.Cols("Auto", "*", "28", "32")
            this._TimingCombo(row, "macro", rule.key, MacroSettingGui.MacroRules)
            summary := row.Add("Grid").Grid_Column(1).Margin("0,0,4,0")
            summary.Add("TextBox").Name("MacroSummary_" rule.key).IsReadOnly("True")
                .Style("{StaticResource RmtSingleLineTextBox}").Height(28)
            summary.Add("ScrollViewer").Margin("6,2").VerticalScrollBarVisibility("Disabled")
                .HorizontalScrollBarVisibility("Hidden").Add("StackPanel").Name("MacroIcons_" rule.key)
                .Orientation("Horizontal").VerticalAlignment("Center")
            summary.Add("TextBlock").Name("MacroPlaceholder_" rule.key).Text(GetLang("尚未设置宏"))
                .Foreground("{DynamicResource TextSub}").Opacity("0.65").Margin("6,0")
                .VerticalAlignment("Center").IsHitTestVisible("False")
            this._IconButton(row, "MacroEdit_" rule.key, 0xE70F, "编辑宏").Grid_Column(2)
            this._Button(row, "MacroRemove_" rule.key, "×").Grid_Column(3).Margin("4,0,0,0").ToolTip(GetLang("删除"))
        }
        footer := main.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").Margin("16,8,16,10")
        AddCmdOkBtn(footer)
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        maxHeight := Max(1, Floor(XAMLHost.EditorDisplay(this.OwnerHwnd).WorkHeight - 16))
        minHeight := Min(360, maxHeight)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(this._title) '" Width="748" MinHeight="' minHeight '" MaxHeight="' maxHeight '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing", this.ui))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("BtnBindWinEdit", "Click", ObjBindMethod(this, "OnClickBindWinEdit"))
        this.ui.OnEvent("BtnAddMacro", "Click", ObjBindMethod(this, "OnAddRule", "macro"))
        this.ui.OnEvent("BtnAddCue", "Click", ObjBindMethod(this, "OnAddRule", "cue"))
        for rule in MacroSettingGui.MacroRules {
            this.ui.OnEvent("macroTiming_" rule.key, "SelectionChanged", ObjBindMethod(this, "OnTimingChanged", "macro", rule.key))
            this.ui.OnEvent("MacroEdit_" rule.key, "Click", ObjBindMethod(this, "OnClickHookEdit", rule.field))
            this.ui.OnEvent("MacroRemove_" rule.key, "Click", ObjBindMethod(this, "OnRemoveRule", "macro", rule.key))
        }
        for rule in MacroSettingGui.CueRules {
            this.ui.OnEvent("CueSound_" rule.key, "SelectionChanged", ObjBindMethod(this, "OnCueChanged", rule.key))
            this.ui.OnEvent("CuePlay_" rule.key, "Click", ObjBindMethod(this, "OnPlayCue", rule.key))
            this.ui.OnEvent("CueRemove_" rule.key, "Click", ObjBindMethod(this, "OnRemoveRule", "cue", rule.key))
        }
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnSureBtnClick"))
    }

    _Button(parent, name, text) {
        button := parent.Add("Button").Name(name).Content(text).Height(28).MinHeight(28).Padding("6,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        button.InjectResources(XamlFluentButtonStyle())
        return button
    }

    _IconButton(parent, name, glyph, tip) {
        return this._Button(parent, name, Chr(glyph)).Width(28).Padding("0")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").ToolTip(GetLang(tip))
    }

    _Section(parent, title, name, hint, glyph) {
        section := parent.Add("Border").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("{DynamicResource CardRadius}").Margin("0,0,0,12").Background("{DynamicResource ControlBg}").Add("StackPanel")
        head := section.Add("Border").Background("{DynamicResource FoldHeaderBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0,1")
            .CornerRadius("{DynamicResource CardHeaderRadius}").Padding("12,0")
        row := head.Add("Grid").Height(36)
        row.Cols("Auto", "*", "80")
        heading := row.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        heading.Add("TextBlock").Text(Chr(glyph)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource TextLink}").VerticalAlignment("Center").Margin("0,0,8,0")
        heading.Add("TextBlock").Text(GetLang(title)).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").VerticalAlignment("Center")
        row.Add("TextBlock").Grid_Column(1).Name(name "Hint").Text(GetLang(hint)).Foreground("{DynamicResource TextSub}")
            .TextWrapping("Wrap").VerticalAlignment("Center").Margin("12,0,12,0")
        this._Button(row, name, GetLang("＋ 添加")).Grid_Column(2).VerticalAlignment("Center")
        return section.Add("StackPanel").Margin("8,4,8,8")
    }

    _RuleRow(parent, name) {
        row := parent.Add("Grid").Name(name).Margin("0,0,0,4").Visibility("Collapsed")
        return row.Add("Grid").Margin("4,4")
    }

    _TimingCombo(parent, kind, key, rules) {
        combo := parent.Add("ComboBox").Name(kind "Timing_" key).Height(28).MinWidth(CmdEditorForm.LabelWidth() + 28).Margin("0,0,8,0")
        if (kind == "macro")
            combo.ToolTip(GetLang("正常跑完触发“正常结束后”；手动停止或被终止触发“被终止时”，两者不会同时触发。"))
        for rule in rules
            combo.Add("ComboBoxItem").Name(kind "Timing_" key "_" rule.key).Content(GetLang(rule.title))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(closingUI, *) {
        if (closingUI != this.ui)
            return
        this._RestoreOwner()
        this.ui := ""
        this._closed := true
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        closingUI := this.ui
        this.ui := ""
        this._closed := true
        this._RestoreOwner()
        if (IsObject(closingUI))
            try closingUI.Update("Window", "Close", "")
    }

    _RestoreOwner() {
        hwnd := this.DisabledOwner
        this.DisabledOwner := 0
        if (hwnd)
            try SafeGuiFromHwnd(hwnd).Opt("-Disabled")
    }

    _SelIndex(comboName) {
        v := IsObject(this.ui) ? this.ui.Query(comboName ">SelectedIndex") : ""
        return IsNumber(v) ? Integer(v) : -1
    }

    Init(item) {
        this._draft := Map()
        this._present := Map()
        ; 行身份保持不变，时机单独映射，切换时不丢失内容或编辑器回写。
        this._macroTiming := Map()
        this._editingGeneration := HasProp(this, "_editingGeneration") ? this._editingGeneration + 1 : 1
        for rule in MacroSettingGui.MacroRules {
            this._macroTiming[rule.key] := rule.key
            this._draft[rule.field] := item.%rule.field%
            if (Trim(item.%rule.field%) != "")
                this._present[rule.key] := true
        }
        this._LoadCues(MacroCueRules.Get(item))
        this.ui.Update("TKTypeCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("KeyMode", item.Mode), MacroSettingGui.KeyModeOptions)))
        bw := item.BindWindow == "" ? "{模块窗口绑定}" : item.BindWindow
        this.ui.Update("BindWindowCon", "Text", bw)
        this._RefreshRules()
    }

    _RefreshRules() {
        this._refreshing := true
        try {
            this._RefreshTimings("macro")
            for rule in MacroSettingGui.MacroRules {
                active := this._present.Has(rule.key)
                this.ui.Update("MacroRow_" rule.key, "Visibility", active ? "Visible" : "Collapsed")
                text := Trim(this._draft[rule.field])
                this.ui.Update("MacroIcons_" rule.key, "ClearItems", "")
                if (text != "")
                    this.ui.Update("MacroIcons_" rule.key, "AddXamlItem", this._MacroIconsXaml(text))
                this.ui.Update("MacroPlaceholder_" rule.key, "Visibility", text == "" ? "Visible" : "Collapsed")
            }
            this.ui.Update("BtnAddMacro", "IsEnabled", this._present.Count < 3 ? "True" : "False")
            usedSounds := Map()
            for key, sound in this._cues
                usedSounds[sound] := true
            for rule in MacroSettingGui.CueRules {
                active := this._cues.Has(rule.key)
                this.ui.Update("CueRow_" rule.key, "Visibility", active ? "Visible" : "Collapsed")
                if (!active)
                    continue
                sound := this._cues[rule.key]
                for optionIndex, optionSound in ["开始", "结束", "终止"]
                    this.ui.Update("CueOption_" rule.key "_" optionIndex, "IsEnabled",
                        sound == optionSound || !usedSounds.Has(optionSound) ? "True" : "False")
                index := sound == "开始" ? 0 : sound == "结束" ? 1 : 2
                this.ui.Update("CueSound_" rule.key, "SelectedIndex", String(index))
                this.ui.Update("CueSound_" rule.key, "ToolTip", GetLang(MacroSettingGui.CueNames[index + 1]))
            }
            this.ui.Update("BtnAddCue", "IsEnabled", this._cues.Count < 3 ? "True" : "False")
            this.ui.Update("BtnAddCueHint", "Visibility", this._cues.Count ? "Collapsed" : "Visible")
        } finally this._refreshing := false
    }

    OnAddRule(kind, *) {
        if (this._closed)
            return
        if (kind == "cue") {
            for rule in MacroSettingGui.CueRules {
                if (this._cues.Has(rule.key))
                    continue
                usedSounds := Map()
                for key, sound in this._cues
                    usedSounds[sound] := true
                for sound in ["开始", "结束", "终止"] {
                    if (!usedSounds.Has(sound)) {
                        this._cues[rule.key] := sound
                        break
                    }
                }
                this._cuesChanged := true
                this._RefreshRules()
                return
            }
            return
        }
        rules := MacroSettingGui.MacroRules
        present := this._present
        timings := this._macroTiming
        used := Map()
        for key in present
            used[timings[key]] := true
        for rule in rules {
            if (present.Has(rule.key))
                continue
            for timing in rules {
                if (used.Has(timing.key))
                    continue
                timings[rule.key] := timing.key
                present[rule.key] := true
                this._RefreshRules()
                return
            }
        }
    }

    _RefreshTimings(kind) {
        rules := MacroSettingGui.MacroRules
        present := this._present
        timings := this._macroTiming
        used := Map()
        for key in present
            used[timings[key]] := true
        for key in present {
            for index, rule in rules {
                selected := timings[key] == rule.key
                this.ui.Update(kind "Timing_" key "_" rule.key, "IsEnabled", selected || !used.Has(rule.key) ? "True" : "False")
                if (selected)
                    this.ui.Update(kind "Timing_" key, "SelectedIndex", String(index - 1))
            }
        }
    }

    OnTimingChanged(kind, key, *) {
        if (this._closed || this._refreshing)
            return
        rules := MacroSettingGui.MacroRules
        present := this._present
        timings := this._macroTiming
        index := this._SelIndex(kind "Timing_" key) + 1
        if (!present.Has(key) || index < 1 || index > rules.Length)
            return
        target := rules[index].key
        for other in present {
            if (other != key && timings[other] == target) {
                this._RefreshRules()
                return
            }
        }
        timings[key] := target
        this._RefreshRules()
    }

    OnRemoveRule(kind, key, *) {
        if (this._closed)
            return
        if (kind == "macro") {
            if (!this._present.Has(key))
                return
            generation := this._editingGeneration
            if (!RmtDialog.Confirm(GetLang("确定删除这条生命周期宏？"), GetLang("删除生命周期宏"), this.Hwnd()))
                return
            if (this._closed || generation != this._editingGeneration || !this._present.Has(key))
                return
            this._present.Delete(key)
            for rule in MacroSettingGui.MacroRules {
                if (rule.key == key)
                    this._draft[rule.field] := ""
            }
        } else if (this._cues.Has(key)) {
            this._cues.Delete(key)
            this._cuesChanged := true
        }
        this._RefreshRules()
    }

    OnCueChanged(key, *) {
        if (this._closed || this._refreshing || !this._cues.Has(key))
            return
        index := this._SelIndex("CueSound_" key)
        if (index < 0 || index >= 3)
            return
        sound := ["开始", "结束", "终止"][index + 1]
        if (this._cues[key] == sound)
            return
        for otherKey, otherSound in this._cues {
            if (otherKey != key && otherSound == sound) {
                this._RefreshRules()
                return
            }
        }
        this._cues[key] := sound
        this._cuesChanged := true
        this._RefreshRules()
    }

    _LoadCues(rules) {
        ; 未修改提示音时保留旧版循环时机及自定义音频，避免只改其他设置就丢失配置。
        this._originalCues := rules.Clone()
        this._cuesChanged := false
        this._cues := Map()
        used := Map()
        for phase, sound in rules {
            if (sound != "开始" && sound != "结束" && sound != "终止")
                continue
            if (used.Has(sound))
                continue
            used[sound] := true
            this._cues[MacroSettingGui.CueRules[this._cues.Count + 1].key] := sound
        }
    }

    _CueValues() {
        if (!this._cuesChanged)
            return this._originalCues.Clone()
        cues := Map()
        phases := Map("开始", "pre", "结束", "post", "终止", "stop")
        for key, sound in this._cues
            cues[phases[sound]] := sound
        return cues
    }

    OnPlayCue(key, *) {
        if (!this._closed && this._cues.Has(key))
            MacroCueRules.Play(this._cues[key])
    }

    _MacroIconsXaml(text) {
        global MyMacroGui
        icons := XAML_Generator("StackPanel").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .Orientation("Horizontal")
        for command in SplitMacro(text) {
            path := IsObject(MyMacroGui) ? MyMacroGui.GetCmdIconStr(command) : ""
            if (path != "")
                icons.Add("Image").Source(path).Width(20).Height(20).Margin("0,0,4,0").ToolTip(command)
            else
                icons.Add("TextBlock").Text(Chr(0xE713)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
                    .Width(20).Margin("0,0,4,0").VerticalAlignment("Center").ToolTip(command)
        }
        return icons.ToString()
    }

    ; §22 窗口绑定编辑：复用 FrontInfoGui 选窗
    OnClickBindWinEdit(state := "", ctrl := "", event := "") {
        if (this._closed)
            return
        if (MainSoftData.IsModalSubGui && this.ui != "") {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "BindWindowCon"), false, "macro")
    }

    ; 宏编辑器只回写本窗口草稿，点击高级设置“确定”后统一落盘。
    OnClickHookEdit(field, *) {
        if (this._closed)
            return
        if (!IsObject(this.MacroGui))
            this.MacroGui := MacroEditGui()
        this.MacroGui.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        for rule in MacroSettingGui.MacroRules {
            if (rule.field == field) {
                for timing in MacroSettingGui.MacroRules {
                    if (timing.key == this._macroTiming[rule.key])
                        this.MacroGui.ParentTile := GetLang("生命周期宏") " · " GetLang(timing.title)
                }
            }
        }
        this.MacroGui.SureBtnAction := ObjBindMethod(this, "_OnHookEdited", this._editingGeneration, field)
        this.MacroGui.ShowGui(this._draft[field], true, {TableID: this.TableID, ItemID: this.ItemID})
    }

    _OnHookEdited(generation, field, command) {
        if (this._closed || generation != this._editingGeneration)
            return
        this._draft[field] := command
        this._RefreshRules()
    }

    _SaveFields(resolved, values) {
        previousCritical := A_IsCritical
        Critical()
        item := resolved.Item
        previous := Map()
        failed := false
        try {
            for field, value in values {
                previous[field] := item.%field%
                item.%field% := value
            }
            if (!SaveTableItemInfo(resolved.Table))
                throw Error(GetLang("无法写入当前配置"))
        } catch as err {
            for field, value in previous
                item.%field% := value
            try RMTLogSys(RMT_LV_ERROR, "MacroSetting", err.Message)
            failed := true
        } finally {
            Critical(previousCritical)
        }
        if (failed) {
            RmtDialog.Info(GetLang("无法写入当前配置"), GetLang("宏高级设置"))
            return false
        }
        HotReloadPublish(resolved.Table.Index, 0, false)
        return true
    }

    static KeyModeHelpTip() {
        str1 := GetLang("AHK Send：通用方式，适合办公软件与大多数游戏（管理员权限可以让更多游戏有效）。")
        str2 := GetLang("keybd_event：调用 Win 系统接口模拟按键，适用比较旧的软件或游戏（需管理员权限）。")
        str4 := GetLang("AHI：调用 Interception 驱动模拟按键（需安装 Interception 驱动，安装后需要重启）。")
        strViiper := GetLang("VIIPER：虚拟 USB 键鼠。先安装 usbip-win2，运行 viiper server（本机默认端口 3242）。详见 Plugins\VIIPER\README.md。")
        str5 := GetLang("Tip:AHI驱动需要安装Interception驱动并以管理员权限运行")
        str6 := GetLang("**AHI、VIIPER、keybd_event 的按键可以作为宏的触发按键，切勿自己触发自己导致死循环**")
        return Format("{}`n`n{}`n`n{}`n`n{}`n`n{}`n`n{}", str1, str4, strViiper, str2, str5, str6)
    }

    OnSureBtnClick(state, ctrl, event) {
        if (this._closed)
            return
        tableID := this.TableID
        itemID := this.ItemID
        if (!ResolveMacroItem(tableID, itemID)) {
            this._CloseWindow()
            return
        }
        ui := this.ui
        mode := MacroSettingGui.KeyModeCode(this._SelIndex("TKTypeCombo"))
        ; 清空窗口绑定时继承所属模块。
        bw := Trim(ui.Query("BindWindowCon"))
        if (mode < 1 || mode > 5)
            return
        for rule in MacroSettingGui.MacroRules {
            if (this._present.Has(rule.key) && Trim(this._draft[rule.field]) == "") {
                RmtDialog.Info(GetLang("请设置已添加的宏，或删除空白规则。"), GetLang("宏高级设置"))
                return
            }
        }
        ; 改成 AHI 时检查驱动，未安装则弹出安装提示。
        needReboot := false
        if (mode == 4) {
            if (!IsInterceptionInstalled())
                needReboot := (ShowInterceptionInstallTip() = "reboot")
        }
        if (mode == 5) {
            if (!RmtViiperSetup.Available()) {
                try RmtViiperSetup.Download()
                catch as err
                    RmtDialog.Info(err.Message, "VIIPER")
                return
            }
            try ViiperInput.Request("ping")
            catch as err {
                RmtDialog.Info(err.Message, "VIIPER")
                return
            }
        }
        resolved := ResolveMacroItem(tableID, itemID)
        if (!resolved || this._closed || this.ui != ui || this.TableID != tableID || this.ItemID != itemID)
            return
        values := this._DraftValues(mode, bw)
        if (!this._SaveFields(resolved, values))
            return
        this._CloseWindow()
        if (needReboot)
            Shutdown(2)
    }

    _DraftValues(mode, bw) {
        cues := this._CueValues()
        values := Map("Mode", mode, "TipSoundRules", JSON.stringify(cues, 0),
            "BindWindow", bw == "" ? "{模块窗口绑定}" : bw)
        for rule in MacroSettingGui.MacroRules
            values[rule.field] := ""
        for rule in MacroSettingGui.MacroRules {
            if (!this._present.Has(rule.key))
                continue
            for timing in MacroSettingGui.MacroRules {
                if (timing.key == this._macroTiming[rule.key])
                    values[timing.field] := this._draft[rule.field]
            }
        }
        return values
    }
}
