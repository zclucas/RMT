#Requires AutoHotkey v2.0

; =====================================================================
; 宏高级设置 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(tableIndex, itemIndex) / OwnerHwnd
; =====================================================================

class MacroSettingGui {
    ; 显示列表可调整顺序，保存时按文本映射为固定的历史配置值。
    static KeyModeOptions := ["AHK Send", "keybd_event", "罗技", "AHI", "VIIPER"]
    static MacroRules := [
        {key: "pre", title: "开始前", field: "PreMacro"},
        {key: "post", title: "正常结束后", field: "PostMacro"},
        {key: "stop", title: "被终止时", field: "StopMacro"}]
    static CueRules := [
        {key: "pre", title: "开始时"}, {key: "post", title: "正常结束时"},
        {key: "stop", title: "被终止时"}, {key: "loopPre", title: "每轮开始时"},
        {key: "loopPost", title: "每轮结束时"}]
    static CueNames := ["开始提示音", "结束提示音", "终止提示音", "自定义音频…"]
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
        XAMLHost.AddTitleBar(main, this._title, "30")
        scroll := main.Add("ScrollViewer").Grid_Row(1).VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        body := scroll.Add("StackPanel").Margin("16,10,16,12")
        base := body.Add("Grid").Margin("0,0,0,18")
        base.Cols(labelWidth, "0.85*", "32", "12", labelWidth, "*", "28")
        base.Add("TextBlock").Text(GetLang("按键类型：")).VerticalAlignment("Center")
        combo := base.Add("ComboBox").Grid_Column(1).Name("TKTypeCombo").Height(28)
        for text in GetLangArr(MacroSettingGui.KeyModeOptions)
            combo.Add("ComboBoxItem").Content(text)
        FrontInfoGui._AddSquareHelpBtn(base, "BtnHelp").Grid_Column(2)
        base.Add("TextBlock").Grid_Column(4).Text(GetLang("窗口绑定：")).VerticalAlignment("Center")
        base.Add("TextBox").Grid_Column(5).Name("BindWindowCon").IsReadOnly("True")
            .Style("{StaticResource RmtSingleLineTextBox}").Height(28).Margin("0,0,4,0")
        this._Button(base, "BtnBindWinEdit", Chr(0xE70F)).Grid_Column(6).Width(28)
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").ToolTip(GetLang("编辑窗口绑定"))

        this._Section(body, "自动执行宏", "BtnAddMacro", "每个时机执行一次。")
        body.Add("TextBlock").Name("MacroEmpty").Text(GetLang("尚未添加自动执行的宏，点击“添加”开始设置。"))
            .Foreground("{DynamicResource TextSub}").Margin("4,12,0,12").TextWrapping("Wrap")
        for rule in MacroSettingGui.MacroRules {
            row := body.Add("Grid").Name("MacroRow_" rule.key).Margin("0,4,0,4").Visibility("Collapsed")
            row.Cols("Auto", "*", "80", "32")
            this._TimingCombo(row, "macro", rule.key, MacroSettingGui.MacroRules)
            row.Add("TextBlock").Grid_Column(1).Name("MacroSummary_" rule.key).VerticalAlignment("Center")
                .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
            this._Button(row, "MacroEdit_" rule.key, GetLang("编辑宏")).Grid_Column(2)
            this._Button(row, "MacroRemove_" rule.key, "×").Grid_Column(3).Margin("4,0,0,0").ToolTip(GetLang("删除"))
        }
        this._Section(body, "提示音", "BtnAddCue", "未添加的时机保持静音。")
        body.Add("TextBlock").Name("CueEmpty").Text(GetLang("尚未添加提示音，点击“添加”开始设置。"))
            .Foreground("{DynamicResource TextSub}").Margin("4,12,0,12").TextWrapping("Wrap")
        for rule in MacroSettingGui.CueRules {
            row := body.Add("Grid").Name("CueRow_" rule.key).Margin("0,4,0,4").Visibility("Collapsed")
            row.Cols("Auto", "*", "28", "60", "32")
            row.Rows("28", "Auto")
            this._TimingCombo(row, "cue", rule.key, MacroSettingGui.CueRules)
            cue := row.Add("ComboBox").Grid_Column(1).Name("CueSound_" rule.key).Height(28).Margin("0,0,8,0")
            for text in GetLangArr(MacroSettingGui.CueNames)
                cue.Add("ComboBoxItem").Content(text)
            this._Button(row, "CueBrowse_" rule.key, Chr(0xE70F)).Grid_Column(2).Margin("0,0,4,0")
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").ToolTip(GetLang("选择提示音"))
            this._Button(row, "CuePlay_" rule.key, GetLang("试听")).Grid_Column(3)
            row.Add("TextBlock").Grid_Row(1).Grid_Column(1).Name("CueFile_" rule.key)
                .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis").Margin("0,3,0,2")
            this._Button(row, "CueRemove_" rule.key, "×").Grid_Column(4).Margin("4,0,0,0").ToolTip(GetLang("删除"))
        }
        footer := main.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Right").Margin("16,8,16,10")
        this._Button(footer, "BtnCancel", GetLang("取消")).Width(80).Margin("0,0,8,0")
        this._Button(footer, "BtnOk", GetLang("确定")).Width(80)
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(this._title) '" Width="700" Height="620"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing", this.ui))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("BtnCancel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("BtnHelp", "Click", ObjBindMethod(this, "OnClickModeHelpBtn"))
        this.ui.OnEvent("BtnBindWinEdit", "Click", ObjBindMethod(this, "OnClickBindWinEdit"))
        this.ui.OnEvent("BtnAddMacro", "Click", ObjBindMethod(this, "OnAddRule", "macro"))
        this.ui.OnEvent("BtnAddCue", "Click", ObjBindMethod(this, "OnAddRule", "cue"))
        for rule in MacroSettingGui.MacroRules {
            this.ui.OnEvent("macroTiming_" rule.key, "SelectionChanged", ObjBindMethod(this, "OnTimingChanged", "macro", rule.key))
            this.ui.OnEvent("MacroEdit_" rule.key, "Click", ObjBindMethod(this, "OnClickHookEdit", rule.field))
            this.ui.OnEvent("MacroRemove_" rule.key, "Click", ObjBindMethod(this, "OnRemoveRule", "macro", rule.key))
        }
        for rule in MacroSettingGui.CueRules {
            this.ui.OnEvent("cueTiming_" rule.key, "SelectionChanged", ObjBindMethod(this, "OnTimingChanged", "cue", rule.key))
            this.ui.OnEvent("CueSound_" rule.key, "SelectionChanged", ObjBindMethod(this, "OnCueChanged", rule.key))
            this.ui.OnEvent("CueBrowse_" rule.key, "Click", ObjBindMethod(this, "OnBrowseCue", rule.key))
            this.ui.OnEvent("CuePlay_" rule.key, "Click", ObjBindMethod(this, "OnPlayCue", rule.key))
            this.ui.OnEvent("CueRemove_" rule.key, "Click", ObjBindMethod(this, "OnRemoveRule", "cue", rule.key))
        }
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnSureBtnClick"))
    }

    _Button(parent, name, text) {
        button := parent.Add("Button").Name(name).Content(text).Height(28).MinHeight(28).Padding("6,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        button.InjectResources(FrontInfoGui._ToolBtnHoverStyle())
        return button
    }

    _Section(parent, title, name, hint) {
        row := parent.Add("Grid").Margin(name == "BtnAddCue" ? "0,18,0,8" : "0,0,0,8")
        row.Cols("Auto", "*", "80")
        row.Add("TextBlock").Text(GetLang(title)).FontWeight("Bold").VerticalAlignment("Center")
        row.Add("TextBlock").Grid_Column(1).Text(GetLang(hint)).Foreground("{DynamicResource TextSub}")
            .TextWrapping("Wrap").VerticalAlignment("Center").Margin("10,0,10,0")
        this._Button(row, name, GetLang("＋ 添加")).Grid_Column(2)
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
        this._cueTiming := Map()
        this._editingGeneration := HasProp(this, "_editingGeneration") ? this._editingGeneration + 1 : 1
        for rule in MacroSettingGui.MacroRules {
            this._macroTiming[rule.key] := rule.key
            this._draft[rule.field] := item.%rule.field%
            if (Trim(item.%rule.field%) != "")
                this._present[rule.key] := true
        }
        this._cues := MacroCueRules.Get(item)
        for rule in MacroSettingGui.CueRules
            this._cueTiming[rule.key] := rule.key
        this.ui.Update("TKTypeCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("KeyMode", item.Mode), MacroSettingGui.KeyModeOptions)))
        bw := item.BindWindow == "" ? "{模块窗口绑定}" : item.BindWindow
        this.ui.Update("BindWindowCon", "Text", bw)
        this._RefreshRules()
    }

    _RefreshRules() {
        this._refreshing := true
        try {
            this._RefreshTimings("macro")
            this._RefreshTimings("cue")
            for rule in MacroSettingGui.MacroRules {
                active := this._present.Has(rule.key)
                this.ui.Update("MacroRow_" rule.key, "Visibility", active ? "Visible" : "Collapsed")
                text := Trim(this._draft[rule.field])
                this.ui.Update("MacroSummary_" rule.key, "Text", text == "" ? GetLang("尚未设置宏") : Format(GetLang("{} 条指令"), SplitMacro(text).Length))
            }
            this.ui.Update("MacroEmpty", "Visibility", this._present.Count ? "Collapsed" : "Visible")
            this.ui.Update("BtnAddMacro", "IsEnabled", this._present.Count < 3 ? "True" : "False")
            for rule in MacroSettingGui.CueRules {
                active := this._cues.Has(rule.key)
                this.ui.Update("CueRow_" rule.key, "Visibility", active ? "Visible" : "Collapsed")
                if (!active)
                    continue
                sound := this._cues[rule.key]
                index := sound == "开始" ? 0 : sound == "结束" ? 1 : sound == "终止" ? 2 : 3
                this.ui.Update("CueSound_" rule.key, "SelectedIndex", String(index))
                this.ui.Update("CueSound_" rule.key, "ToolTip", index == 3 ? sound : GetLang(MacroSettingGui.CueNames[index + 1]))
                this.ui.Update("CueFile_" rule.key, "Text", index == 3 ? sound : "")
                this.ui.Update("CueFile_" rule.key, "Visibility", index == 3 ? "Visible" : "Collapsed")
            }
            this.ui.Update("CueEmpty", "Visibility", this._cues.Count ? "Collapsed" : "Visible")
            this.ui.Update("BtnAddCue", "IsEnabled", this._cues.Count < 5 ? "True" : "False")
        } finally this._refreshing := false
    }

    OnAddRule(kind, *) {
        if (this._closed)
            return
        rules := kind == "macro" ? MacroSettingGui.MacroRules : MacroSettingGui.CueRules
        present := kind == "macro" ? this._present : this._cues
        timings := kind == "macro" ? this._macroTiming : this._cueTiming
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
                if (kind == "macro")
                    present[rule.key] := true
                else
                    present[rule.key] := timing.key == "stop" ? "终止" : (timing.key == "pre" || timing.key == "loopPre") ? "开始" : "结束"
                this._RefreshRules()
                return
            }
        }
    }

    _RefreshTimings(kind) {
        rules := kind == "macro" ? MacroSettingGui.MacroRules : MacroSettingGui.CueRules
        present := kind == "macro" ? this._present : this._cues
        timings := kind == "macro" ? this._macroTiming : this._cueTiming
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
        rules := kind == "macro" ? MacroSettingGui.MacroRules : MacroSettingGui.CueRules
        present := kind == "macro" ? this._present : this._cues
        timings := kind == "macro" ? this._macroTiming : this._cueTiming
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
        if (kind == "macro") {
            this._present.Delete(key)
            for rule in MacroSettingGui.MacroRules {
                if (rule.key == key)
                    this._draft[rule.field] := ""
            }
        } else
            this._cues.Delete(key)
        this._RefreshRules()
    }

    OnCueChanged(key, *) {
        if (this._closed || this._refreshing || !this._cues.Has(key))
            return
        index := this._SelIndex("CueSound_" key)
        if (index < 0)
            return
        if (index < 3)
            this._cues[key] := ["开始", "结束", "终止"][index + 1]
        else {
            this.OnBrowseCue(key)
            return
        }
        this._RefreshRules()
    }

    OnBrowseCue(key, *) {
        if (this._closed || !this._cues.Has(key))
            return
        generation := this._editingGeneration
        path := FileSelect(1, , GetLang("选择提示音"), "音频文件 (*.wav;*.mp3;*.wma;*.aac;*.flac)")
        if (this._closed || generation != this._editingGeneration)
            return
        if (path != "")
            this._cues[key] := path
        this._RefreshRules()
    }

    OnPlayCue(key, *) {
        if (this._cues.Has(key))
            MacroCueRules.Play(this._cues[key])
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
                        this.MacroGui.ParentTile := GetLang("自动执行宏") " · " GetLang(timing.title)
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

    OnClickModeHelpBtn(state, ctrl, event) {
        str1 := GetLang("AHK Send：通用方式，适合办公软件与大多数游戏（管理员权限可以让更多游戏有效）。")
        str2 := GetLang("keybd_event：调用 Win 系统接口模拟按键，适用比较旧的软件或游戏（需管理员权限）。")
        str3 := GetLang("罗技：调用罗技驱动模拟按键（需管理员权限，并使用 G HUB 2022.2.1154 及以前版本）。")
        str4 := GetLang("AHI：调用 Interception 驱动模拟按键（需安装 Interception 驱动，安装后需要重启）。")
        strViiper := GetLang("VIIPER：虚拟 USB 键鼠。先安装 usbip-win2，运行 viiper server（本机默认端口 3242）。详见 Plugins\VIIPER\README.md。")
        str5 := GetLang("Tip:罗技按键类型（含键盘与鼠标）仅支持 G HUB 2022.2.1154 及以前版本") "`n" GetLang(
            "Tip:AHI驱动需要安装Interception驱动并以管理员权限运行")
        str6 := GetLang("**keybd_event、罗技、AHI、VIIPER 的按键可以作为宏的触发按键，切勿自己触发自己导致死循环**")
        str := Format("{}`n`n{}`n`n{}`n`n{}`n`n{}`n`n{}", str1, str2, str3, str4 "`n`n" strViiper, str5, str6)
        RmtDialog.Info(str, GetLang("按键类型"))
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
        mode := RuntimeChoice.Code("KeyMode", ui.Query("TKTypeCombo"))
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
        ; 改成罗技(3)/AHI(4)时检查对应驱动是否已安装，未安装则弹出安装提示（运行时检测逻辑保持不变）
        needReboot := false
        if (mode == 3) {
            InitLogitechGHubNew()
        } else if (mode == 4) {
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
        cues := Map()
        for key, sound in this._cues
            cues[this._cueTiming[key]] := sound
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
