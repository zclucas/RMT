#Requires AutoHotkey v2.0

; =====================================================================
; 宏高级设置 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(tableIndex, itemIndex) / OwnerHwnd
; =====================================================================

class MacroSettingGui {
    ; 显示列表可调整顺序，保存时按文本映射为固定的历史配置值。
    static KeyModeOptions := ["AHK Send", "keybd_event", "罗技", "AHI", "VIIPER"]
    static StartCueOptions := ["无", "触发提示", "循环首次提示"]
    static EndCueOptions := ["无", "结束提示", "循环结束提示"]
    static StopCueOptions := ["无", "终止提示"]
    __new() {
        this.ui := ""
        this.Gui := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.TableID := ""
        this.ItemID := ""
        this.DisabledOwner := 0
        this.MacroGui := ""     ; 执行前/后钩子的宏编辑器（首次点击时创建）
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
        global MySoftData
        this._closed := false
        title := GetLang("宏高级设置")
        this._title := title
        titleHeight := "30"
        labelWidth := CmdEditorForm.LabelWidth()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        XAMLHost.AddTitleBar(main, title, titleHeight)

        ; === 内容 ===
        ; 左右边距与控件操作编辑器一致，上下保留原有布局。
        body := main.Add("Grid").Grid_Row(1).Margin("16,4,16,10")
        body.Rows("36", "36", "36", "36", "36", "*")
        toolHover := FrontInfoGui._ToolBtnHoverStyle()
        okStyle := FrontInfoGui._OkBtnHoverStyle()

        ; 窗口绑定放在首行，默认值由 MacroItem.BindWindow 提供
        bwGrid := body.Add("Grid").Grid_Row(0).VerticalAlignment("Center")
        bwGrid.Cols(labelWidth, "*", "Auto")
        bwGrid.Add("TextBlock").Grid_Column(0).Text(GetLang("窗口绑定：")).VerticalAlignment("Center")
        bwGrid.Add("TextBox").Grid_Column(1).Name("BindWindowCon").IsReadOnly("True").Height(26).MinHeight(26).Margin("0,0,6,0")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").VerticalContentAlignment("Center").Padding("4,0")
        editBtn := bwGrid.Add("Button").Grid_Column(2).Name("BtnBindWinEdit").Content(Chr(0xE70F)).ToolTip(GetLang("编辑"))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(28).Height(26).MinHeight(26).Padding("0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1.25")
            .Foreground("{DynamicResource TextMain}")
        editBtn.InjectResources(toolHover)

        ; 按键类型
        tkRow := body.Add("Grid").Grid_Row(1).Cols(CmdEditorForm.PairColumns()*).VerticalAlignment("Center")
        tkRow.Add("TextBlock").Grid_Column(0).Text(GetLang("按键类型：")).VerticalAlignment("Center")
        tk := tkRow.Add("ComboBox").Grid_Column(1).Name("TKTypeCombo").Height(26).MinHeight(26)
        for t in GetLangArr(MacroSettingGui.KeyModeOptions)
            tk.Add("ComboBoxItem").Content(t)
        helpBtn := FrontInfoGui._AddSquareHelpBtn(tkRow, "BtnHelp").Grid_Column(3).HorizontalAlignment("Left")
        helpBtn.InjectResources(toolHover)

        ; 与控件操作编辑器共用等宽双列，所有选项填满标签后的剩余空间。
        tipGrid := body.Add("Grid").Grid_Row(2).VerticalAlignment("Center")
        tipGrid.Cols(CmdEditorForm.PairColumns()*)
        tipGrid.Add("TextBlock").Grid_Column(0).Text(GetLang("开始音效：")).VerticalAlignment("Center")
        st := tipGrid.Add("ComboBox").Grid_Column(1).Name("StartTipCombo").Height(26).MinHeight(26)
        for t in GetLangArr(MacroSettingGui.StartCueOptions)
            st.Add("ComboBoxItem").Content(t)
        tipGrid.Add("TextBlock").Grid_Column(3).Text(GetLang("结束音效：")).VerticalAlignment("Center")
        et := tipGrid.Add("ComboBox").Grid_Column(4).Name("EndTipCombo").Height(26).MinHeight(26).HorizontalAlignment("Stretch")
        for t in GetLangArr(MacroSettingGui.EndCueOptions)
            et.Add("ComboBoxItem").Content(t)

        stopGrid := body.Add("Grid").Grid_Row(3).VerticalAlignment("Center")
        stopGrid.Cols(CmdEditorForm.PairColumns()*)
        stopGrid.Add("TextBlock").Grid_Column(0).Text(GetLang("终止音效：")).VerticalAlignment("Center")
        stop := stopGrid.Add("ComboBox").Grid_Column(1).Name("StopTipCombo").Height(26).MinHeight(26)
        for t in GetLangArr(MacroSettingGui.StopCueOptions)
            stop.Add("ComboBoxItem").Content(t)

        ; 执行前 / 执行后钩子：在 Worker 里于主宏循环前后各执行一次的宏串，留空即不启用
        hookRow := body.Add("StackPanel").Grid_Row(4).Orientation("Horizontal").VerticalAlignment("Center")
        hookRow.Add("TextBlock").Text(GetLang("执行钩子：")).Width(labelWidth).VerticalAlignment("Center")
        preBtn := hookRow.Add("Button").Name("BtnPreHookEdit").Content(GetLang("执行前")).Width(80).Height(26).MinHeight(26).Padding("8,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1.25")
            .Foreground("{DynamicResource TextMain}").Margin("0,0,8,0")
        preBtn.InjectResources(toolHover)
        postBtn := hookRow.Add("Button").Name("BtnPostHookEdit").Content(GetLang("执行后")).Width(80).Height(26).MinHeight(26).Padding("8,0").Cursor("Hand")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1.25")
            .Foreground("{DynamicResource TextMain}")
        postBtn.InjectResources(toolHover)

        btnRow := body.Add("StackPanel").Grid_Row(5).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        okBtn := btnRow.Add("Button").Name("BtnOk").Content(GetLang("确定")).Width(80).Height(32).MinHeight(32).Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(13).FontWeight("Bold")
        okBtn.InjectResources(okStyle)

        ; === 创建 XAMLHost ===
        ; 窗口宽度统一为 620，标签按当前字号预留五字加全角冒号。
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="620" Height="290"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing", this.ui))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("BtnHelp", "Click", ObjBindMethod(this, "OnClickModeHelpBtn"))
        this.ui.OnEvent("BtnBindWinEdit", "Click", ObjBindMethod(this, "OnClickBindWinEdit"))
        this.ui.OnEvent("BtnPreHookEdit", "Click", ObjBindMethod(this, "OnClickHookEdit", "PreMacro"))
        this.ui.OnEvent("BtnPostHookEdit", "Click", ObjBindMethod(this, "OnClickHookEdit", "PostMacro"))
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnSureBtnClick"))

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
        this.ui.Update("TKTypeCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("KeyMode", item.Mode), MacroSettingGui.KeyModeOptions)))
        this.ui.Update("StartTipCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("StartTipSound", item.StartTipSound), MacroSettingGui.StartCueOptions)))
        this.ui.Update("EndTipCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("EndTipSound", item.EndTipSound), MacroSettingGui.EndCueOptions)))
        this.ui.Update("StopTipCombo", "SelectedIndex", String(CmdEnumIndex(RuntimeChoice.Key("StopTipSound", item.StopTipSound), MacroSettingGui.StopCueOptions)))
        ; 未设置时默认继承所属模块。空串是旧数据里的未设置值，不是「所有窗口」。
        bw := ObjHasOwnProp(item, "BindWindow") ? item.BindWindow : "{模块窗口绑定}"
        if (bw == "")
            bw := "{模块窗口绑定}"
        this.ui.Update("BindWindowCon", "Text", bw)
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

    ; §钩子：执行前/执行后宏串，复用宏编辑器。保存即写回条目并热重载，
    ; 否则运行中的 Worker 还拿着旧配置（Worker 只在 CF 广播或下次启动时重载）。
    OnClickHookEdit(field, *) {
        if (this._closed)
            return
        resolved := ResolveMacroItem(this.TableID, this.ItemID)
        if (!resolved)
            return
        item := resolved.Item
        if (!IsObject(this.MacroGui))
            this.MacroGui := MacroEditGui()
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0)
            this.MacroGui.OwnerHwnd := this.Hwnd()
        else
            this.MacroGui.OwnerHwnd := ""
        this.MacroGui.ParentTile := GetLang(field == "PreMacro" ? "执行前钩子" : "执行后钩子")
        this.MacroGui.SureBtnAction := ObjBindMethod(this, "_OnHookEdited", resolved.Table.ID, item.ID, field)
        cur := item.HasProp(field) ? item.%field% : ""
        this.MacroGui.ShowGui(cur, true, {TableID: resolved.Table.ID, ItemID: item.ID})
    }

    _OnHookEdited(tableID, itemID, field, command) {
        resolved := ResolveMacroItem(tableID, itemID)
        if (!resolved)
            return
        this._SaveFields(resolved, Map(field, command))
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
        startSound := RuntimeChoice.Code("StartTipSound", ui.Query("StartTipCombo"))
        endSound := RuntimeChoice.Code("EndTipSound", ui.Query("EndTipCombo"))
        stopSound := RuntimeChoice.Code("StopTipSound", ui.Query("StopTipCombo"))
        ; 清空窗口绑定时继承所属模块。
        bw := Trim(ui.Query("BindWindowCon"))
        if (mode < 1 || mode > 5 || startSound < 1 || startSound > 3
            || endSound < 1 || endSound > 3 || stopSound < 1 || stopSound > 2)
            return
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
        values := Map("Mode", mode, "StartTipSound", startSound,
            "EndTipSound", endSound, "StopTipSound", stopSound,
            "BindWindow", bw == "" ? "{模块窗口绑定}" : bw)
        if (!this._SaveFields(resolved, values))
            return
        this._CloseWindow()
        if (needReboot)
            Shutdown(2)
    }
}
