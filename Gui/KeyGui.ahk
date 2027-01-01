#Requires AutoHotkey v2.0

; =====================================================================
; 按键编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class KeyGui {
    static KeyGap := 10
    static KeyHeight := 28
    static KeyRowPitch := 38
    static MainKeyWidth := 735

    TrackPicker := false
    _playHotkeys := []
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.SaveBtnAction := ""
        this.OwnerHwnd := ""
        this.WindowBindingContext := ""
        this._closed := true

        this.CheckedArr := []
        this.ConMap := Map()          ; key → 按键按钮控件名
        this._btnKeyMap := Map()      ; 控件名 → key
        this._keySeq := 0

        this.TriggerAction := (*) => this.TriggerMacro()

        this.SelectColor := "{DynamicResource ActionBg}"
        this.UnSelectColor := "{DynamicResource BgColor}"
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)
        this.Refresh()
        if this.TrackPicker {
            this.ui.Update("OperationTypeCon","IsEnabled","False")
            for name in ["TypeBox","HoldTimeBox","KeyCountBox","PerIntervalBox"]
                try this.ui.Update(name,"Visibility","Collapsed")
        }
        if (!XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        this._targetWindow := false
        this.ConMap.Clear()
        this._btnKeyMap.Clear()
        this._keySeq := 0
        title := this.ParentTile GetLang("按键编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("20,2,20,20")
        body.Rows("Auto", "Auto", "Auto", "Auto", "Auto", "Auto")
        body.Cols("Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "*")

        top := body.Add("Grid").Grid_ColumnSpan(11).HorizontalAlignment("Center").Margin("0,2,0,8")
        top.Cols("Auto", "Auto", "Auto")
        operation := top.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(operation, "操作类型").VerticalAlignment("Center")
        modes := operation.Add("ComboBox").Name("OperationTypeCon").Width(140).Height(26).SelectedIndex(0)
        for mode in GetLangArr(["屏幕", "目标窗口"])
            modes.Add("ComboBoxItem").Content(mode)

        front := top.Add("DockPanel").Name("KeyWindowSection").Grid_Column(1).Margin("24,0,0,0").Visibility("Collapsed")
        CmdEditorForm.Label(front, "目标窗口").DockPanel_Dock("Left").VerticalAlignment("Center")
            .ToolTip(GetLang("该指令部分窗口可能无效"))
        CmdEditorForm.IconButton(front, "BtnEdit", 0xE70F, "编辑").Background("Transparent").DockPanel_Dock("Right").Margin("6,0,0,0")
        CmdEditorForm.WindowBindingCombo(front, "FrontCon").Width(200)

        remark := top.Add("DockPanel").Name("KeyRemarkSection").Grid_Column(2).Margin("24,0,0,0").Visibility("Collapsed")
        CmdEditorForm.Label(remark, "备注").DockPanel_Dock("Left").VerticalAlignment("Center")
        remark.Add("TextBox").Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}").Width(200).Height(26).MinHeight(26)
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 键盘，与上方功能键保持独立间距
        sv := body.Add("ScrollViewer").Name("KeyboardViewport").Grid_Row(2).Grid_ColumnSpan(11).Margin("0,14,0,0")
            .VerticalScrollBarVisibility("Disabled").HorizontalScrollBarVisibility("Disabled").ClipToBounds("True")
        kbHost := sv.Add("Viewbox").Name("KeyboardViewbox").Stretch("Uniform").StretchDirection("DownOnly")
            .SetMarkup("Width", "{Binding ViewportWidth, ElementName=KeyboardViewport}")
        this._keyGrid := kbHost.Add("Canvas").Name("KeyboardCanvas").Tag("RmtKeyboardLayout")

        ; 鼠标，图标使用 Fluent Mouse，并补充按键/滚动方向标识。
        mouseKeys := body.Add("UniformGrid").Name("MouseKeys").Grid_Row(3).Grid_ColumnSpan(11)
            .SetProp("Rows", 1).Columns(9).Margin("0,16,0,0")
        mouseDefs := [
            ["LButton", "左键", Chr(0xE962), "L"], ["MButton", "中键", Chr(0xE962), "M"],
            ["RButton", "右键", Chr(0xE962), "R"],
            ["WheelDown", "下滚轮", Chr(0xE962), "Down"],
            ["WheelUp", "上滚轮", Chr(0xE962), "Up"],
            ["WheelLeft", "滚轮左键", Chr(0xE962), "Left"],
            ["WheelRight", "滚轮右键", Chr(0xE962), "Right"],
            ["XButton1", "侧键1", Chr(0xE962), "1"], ["XButton2", "侧键2", Chr(0xE962), "2"]]
        for def in mouseDefs
            this._PlaceMouseKey(mouseKeys, def[1], GetLang(def[2]), def[3], def[4])

        ; 功能键位于键盘上方，不显示分区标题。
        functionKeys := body.Add("UniformGrid").Name("FunctionKeys").Grid_Row(1).Grid_ColumnSpan(11)
            .SetProp("Rows", 2).Columns(9).Margin("0,2,0,0")
        this._BuildFunctionKeys(functionKeys)

        ; 按键操作与点击参数
        bottom := body.Add("StackPanel").Name("KeyParameterRow").Grid_Row(4).Grid_ColumnSpan(11).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center").Margin("10,18,10,8")
        typeBox := bottom.Add("StackPanel").Name("TypeBox").Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(typeBox, "按键操作").Width(CmdEditorForm.LabelWidth()).Name("KeyTypeLabel").ToolTip(this._TypeHelpText()).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        kt := typeBox.Add("ComboBox").Name("KeyTypeCon").Width(120).Height(26).MinHeight(26).Margin("0")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for t in GetLangArr(this._KeyTypeNames())
            kt.Add("ComboBoxItem").Content(t)
        HoldTimeBox := bottom.Add("StackPanel").Name("HoldTimeBox").Orientation("Horizontal").VerticalAlignment("Center").Margin("40,0,0,0")
        CmdEditorForm.Label(HoldTimeBox, "点击时长").Width(CmdEditorForm.LabelWidth()).Name("HoldTimeTipCon").ToolTip(GetLang("从按下到松开的毫秒数。")).VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        HoldTimeBox.Add("TextBox").Name("HoldTimeCon").Width(120).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").Padding("4,0")
            .TextAlignment("Center").FontSize(CmdEditorForm.FontSize()).Margin("0")
            .Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Tag("NumOnly|NoIME|MaxLen:5")
        KeyCountBox := bottom.Add("StackPanel").Name("KeyCountBox").Orientation("Horizontal").VerticalAlignment("Center").Margin("40,0,0,0")
        CmdEditorForm.Label(KeyCountBox, "点击次数").Width(CmdEditorForm.LabelWidth()).Name("KeyCountTipCon").VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        KeyCountBox.Add("TextBox").Name("KeyCountCon").Width(120).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").Padding("4,0")
            .TextAlignment("Center").FontSize(CmdEditorForm.FontSize()).Margin("0")
            .Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Tag("NumOnly|NoIME|MaxLen:5")
        PerIntervalBox := bottom.Add("StackPanel").Name("PerIntervalBox").Orientation("Horizontal").VerticalAlignment("Center").Margin("40,0,0,0")
        CmdEditorForm.Label(PerIntervalBox, "每次间隔").Width(CmdEditorForm.LabelWidth()).Name("PerIntervalTipCon").ToolTip(GetLang("两次操作之间等待的毫秒数。")).VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        PerIntervalBox.Add("TextBox").Name("PerIntervalCon").Width(120).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").Padding("4,0")
            .TextAlignment("Center").FontSize(CmdEditorForm.FontSize()).Margin("0")
            .Foreground("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Tag("NumOnly|NoIME|MaxLen:5")

        ; 底部按钮行
        btnRow := body.Add("StackPanel").Grid_Row(5).Grid_ColumnSpan(11).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Top").Margin("0,12,0,0")
        clearBtn := btnRow.Add("Button").Name("BtnClear").Content(GetLang("清空")).Width(88).Height(32).MinHeight(32).Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(CmdEditorForm.FontSize()).FontWeight("Bold")
            .Margin("0,0,300,0")
        clearBtn.InjectResources(FrontInfoGui._OkBtnHoverStyle())
        AddCmdOkBtn(btnRow, "BtnOk")

        ; === 生成按键网格（加入 body，随后 main.ToString() 生效）===
        this._BuildKeyGrid()
        this._screenKeyboardKeys := ["PrintScreen", "ScrollLock", "NumLock", "CapsLock", "LWin", "RWin", "AppsKey"]

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        this._keyGrid := ""
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' (this._keyboardWidth + 48) '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 注册按键事件（ui 已建）===
        this._RegisterKeyEvents()

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10002, "#指令手册/按键", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("OperationTypeCon", "SelectionChanged", ObjBindMethod(this, "OnChangeOperationType"))
        this.ui.OnEvent("BtnEdit", "Click", ObjBindMethod(this, "OnClickWindowEdit"))
        this.ui.OnEvent("KeyTypeCon", "SelectionChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("HoldTimeCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("KeyCountCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("PerIntervalCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("BtnClear", "Click", (*) => this.ClearCheckedArr())
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnSureBtnClick"))

        ; 类型初始值
        this.ui.Update("KeyTypeCon", "SelectedIndex", "0")   ; 默认 点击

    }

    ; ---------------- 按键网格（Canvas 绝对定位，复刻原版键盘布局）----------------

    _PlaceLabel(text, x, y) {
        this._keyGrid.Add("TextBlock").Text(text).FontWeight("SemiBold").FontSize(CmdEditorForm.FontSize())
            .SetProp("Canvas.Left", String(x)).SetProp("Canvas.Top", String(y))
    }

    _SetKeyBtnState(con, selected) {
        this.ui.Update(con, "Background", selected ? this.SelectColor : this.UnSelectColor)
        this.ui.Update(con, "Tag", selected ? "1" : "0")
    }

    _PlaceKey(value, display, x, y, width) {
        this._keySeq += 1
        name := "KeyBtn_" this._keySeq
        btn := this._keyGrid.Add("Button").Name(name).Width(width).Height(KeyGui.KeyHeight)
            .SetProp("Canvas.Left", String(x - 20)).SetProp("Canvas.Top", String(y))
            .Content(display).FontSize(CmdEditorForm.FontSize()).Cursor("Hand").Padding("2,0").Tag("0")
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        btn.InjectResources(FrontInfoGui._KeyPickBtnStyle())
        this.ConMap.Set(value, name)
        this._btnKeyMap.Set(name, value)
    }

    _AddKeyRow(keys, y) {
        ; 主键区按原按键宽度比例排布，保留 Tab/Shift 等宽键与错行关系。
        ; 功能键保留分组，导航键与数字键由统一的列宽和间距定位。
        mainKeys := []
        for item in keys {
            if (item[3] <= KeyGui.MainKeyWidth + 20)
                mainKeys.Push(item)
        }
        if (y >= 60 && mainKeys.Length) {
            totalWidth := 0
            for item in mainKeys
                totalWidth += item[4]
            rowWidth := (y == 210) ? (3 * 60 + 2 * KeyGui.KeyGap) : KeyGui.MainKeyWidth
            scale := (rowWidth - (mainKeys.Length - 1) * KeyGui.KeyGap) / totalWidth
            nextX := 20
            for item in mainKeys {
                item[3] := nextX
                item[4] := Round(item[4] * scale, 2)
                nextX += item[4] + KeyGui.KeyGap
            }
        } else {
            for item in mainKeys {
                if (RegExMatch(item[1], "^F\d+$")) {
                    item[3] -= 5
                    item[4] := 40
                }
            }
        }
        for item in keys
            this._PlaceKey(item[1], item[2], item[3], y / 30 * KeyGui.KeyRowPitch, item[4])
    }

    _PlaceMouseKey(parent, value, display, glyphs, badge := "") {
        this._keySeq += 1
        name := "KeyBtn_" this._keySeq
        btn := parent.Add("Button").Name(name).Height(32).Margin("4").Padding("8,0").Cursor("Hand").Tag("0")
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        btn.InjectResources(FrontInfoGui._KeyPickBtnStyle())
        this._AddIconKeyContent(btn, display, glyphs, badge)
        this.ConMap.Set(value, name)
        this._btnKeyMap.Set(name, value)
    }

    _AddIconKeyContent(btn, display, glyphs, badge := "", iconData := "") {
        btn.ToolTip(display)
        row := btn.Add("DockPanel").LastChildFill("True")
        icons := row.Add("StackPanel").DockPanel_Dock("Left").Orientation("Horizontal").VerticalAlignment("Center").Margin("0,0,5,0")
        if (iconData != "") {
            icons.Add("Viewbox").Width(20).Height(20).VerticalAlignment("Center")
                .Add("Canvas").Width(24).Height(24).Add("Path").Data(iconData)
                .SetMarkup("Fill", "{DynamicResource TextMain}")
        } else {
            for glyph in StrSplit(glyphs)
                icons.Add("TextBlock").Text(glyph).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(16).VerticalAlignment("Center")
        }
        if (badge != "") {
            ; 所有辅助标识共用 12×12 坐标系，按可见轮廓归一化，避免字体行高和字宽造成大小不一。
            badgeBox := icons.Add("Viewbox").Width(12).Height(12).Stretch("Uniform")
                .VerticalAlignment("Center").Margin("1,0,0,0")
            ; 仅上移绘制位置，保留整行的居中布局与标识统一缩放。
            badgeBox.Add("Viewbox.RenderTransform").Add("TranslateTransform").Y(-5)
            badgeBox.Add("Canvas").Width(12).Height(12).Add("Path").Data(KeyGui._MouseKeyBadgeData(badge))
                .SetMarkup("Fill", "{DynamicResource TextMain}")
        }
        row.Add("Viewbox").Stretch("Uniform").StretchDirection("DownOnly").VerticalAlignment("Center").HorizontalAlignment("Left")
            .Add("TextBlock").Text(display).FontSize(CmdEditorForm.FontSize()).TextWrapping("NoWrap")
    }

    ; 字母和数字取 Segoe UI 常规字重，方向取 Segoe Fluent Icons；轮廓统一居中到 12 DIP。
    static _MouseKeyBadgeData(badge) {
        static paths := Map(
            "L", "F1M3.4059,1L4.5774,1 4.5774,9.94 8.5941,9.94 8.5941,11 3.4059,11 3.4059,1z",
            "M", "F1M1,1.0958L2.5185,1.0958 5.528,7.9357C5.7606,8.4601,5.9111,8.8523,5.9795,9.1122L6.0205,9.1122C6.2166,8.5741,6.3739,8.1728,6.4925,7.9083L9.5636,1.0958 11,1.0958 11,10.9042 9.8577,10.9042 9.8577,4.3242C9.8577,3.8044,9.8896,3.1683,9.9535,2.4159L9.9261,2.4159C9.8167,2.8582,9.7186,3.1751,9.632,3.3666L6.2804,10.9042 5.7196,10.9042 2.3748,3.4213C2.2791,3.2025,2.181,2.8673,2.0807,2.4159L2.0534,2.4159C2.0898,2.808,2.1081,3.4487,2.1081,4.3379L2.1081,10.9042 1,10.9042 1,1.0958z",
            "R", "F1M3.5872,2.06L3.5872,5.6862 5.1771,5.6862C5.47,5.6862 5.7408,5.642 5.9895,5.5537 6.2383,5.4654 6.4533,5.3387 6.6346,5.1736 6.8159,5.0086 6.9577,4.8064 7.06,4.5669 7.1623,4.3275 7.2134,4.059 7.2134,3.7615 7.2134,3.2269 7.0402,2.8096 6.6939,2.5098 6.3475,2.2099 5.8466,2.06 5.1911,2.06L3.5872,2.06z M2.4156,1L5.4003,1C5.8373,1 6.2406,1.0546 6.6102,1.1639 6.9798,1.2731 7.3006,1.4393 7.5725,1.6625 7.8445,1.8856 8.0572,2.1634 8.2106,2.4958 8.364,2.8282 8.4407,3.2176 8.4407,3.6639 8.4407,4.0126 8.3884,4.3322 8.2838,4.6227 8.1792,4.9133 8.0305,5.1725 7.8375,5.4003 7.6446,5.6281 7.4121,5.8222 7.1402,5.9826 6.8682,6.143 6.5625,6.2673 6.2232,6.3556L6.2232,6.3835C6.3905,6.4579 6.5358,6.5428 6.659,6.6381 6.7822,6.7334 6.8996,6.8461 7.0112,6.9763 7.1227,7.1065 7.2331,7.2541 7.3424,7.4191 7.4517,7.5841 7.5737,7.7759 7.7085,7.9944L9.5844,11 8.1897,11 6.516,8.1967C6.3626,7.9363 6.2139,7.7143 6.0697,7.5307 5.9256,7.347 5.778,7.1971 5.6269,7.0809 5.4758,6.9647 5.3131,6.8798 5.1388,6.8264 4.9644,6.7729 4.768,6.7462 4.5495,6.7462L3.5872,6.7462 3.5872,11 2.4156,11 2.4156,1z",
            "1", "F1M7.2688,1L7.6917,1 7.6917,11 6.573,11 6.573,2.5484C6.4866,2.6348 6.3604,2.7337 6.1944,2.8452 6.0284,2.9566 5.842,3.0668 5.6351,3.176 5.4281,3.2851 5.2099,3.3874 4.9802,3.4829 4.7506,3.5784 4.5266,3.6535 4.3083,3.708L4.3083,2.5757C4.5539,2.5075 4.8142,2.4154 5.0894,2.2995 5.3645,2.1835 5.6351,2.0539 5.9011,1.9106 6.1671,1.7674 6.4184,1.6173 6.6548,1.4604 6.8913,1.3035 7.096,1.1501 7.2688,1z",
            "2", "F1M5.8388,1C6.2412,1 6.6139,1.0583 6.9568,1.1749 7.2997,1.2915 7.5969,1.4618 7.8484,1.6859 8.0999,1.9099 8.2977,2.1866 8.4417,2.5158 8.5857,2.845 8.6578,3.2222 8.6578,3.6475 8.6578,4.0361 8.6132,4.3882 8.524,4.7037 8.4348,5.0192 8.3,5.3164 8.1193,5.5953 7.9387,5.8743 7.7112,6.1417 7.4369,6.3978 7.1626,6.6539 6.8402,6.9145 6.4698,7.1797 6.008,7.5089 5.6273,7.7901 5.3278,8.0233 5.0283,8.2565 4.7906,8.4749 4.6145,8.6783 4.4385,8.8818 4.315,9.0853 4.2442,9.2888 4.1733,9.4922 4.1379,9.7266 4.1379,9.9918L9.035,9.9918 9.035,11 2.965,11 2.965,10.513C2.965,10.0924 3.0107,9.722 3.1022,9.4019 3.1936,9.0818 3.3445,8.7778 3.5549,8.4897 3.7652,8.2016 4.0407,7.9136 4.3813,7.6255 4.722,7.3374 5.1392,7.0128 5.6331,6.6516 5.9897,6.3955 6.2881,6.1509 6.5281,5.9177 6.7682,5.6845 6.9614,5.4513 7.1077,5.2181 7.254,4.9849 7.358,4.7483 7.4198,4.5082 7.4815,4.2682 7.5123,4.0133 7.5123,3.7435 7.5123,3.4417 7.4655,3.1788 7.3717,2.9547 7.278,2.7307 7.15,2.5444 6.9877,2.3957 6.8253,2.2471 6.6344,2.1363 6.415,2.0631 6.1955,1.9899 5.9577,1.9534 5.7016,1.9534 5.4822,1.9534 5.2673,1.9831 5.0569,2.0425 4.8466,2.102 4.642,2.1843 4.4431,2.2894 4.2442,2.3946 4.0521,2.5203 3.8669,2.6667 3.6818,2.813 3.5091,2.9753 3.3491,3.1536L3.3491,1.9465C3.6646,1.6401 4.0178,1.4058 4.4088,1.2435 4.7997,1.0812 5.2764,1 5.8388,1z",
            "Down", "F1M6,1C6.0846,1 6.1579,1.0309 6.2197,1.0928 6.2816,1.1546 6.3125,1.2279 6.3125,1.3125L6.3125,9.9307 10.1553,6.0928C10.2171,6.0309 10.2904,6 10.375,6 10.4596,6 10.5329,6.0309 10.5947,6.0928 10.6566,6.1546 10.6875,6.2279 10.6875,6.3125 10.6875,6.3971 10.6566,6.4704 10.5947,6.5322L6.2344,10.8926C6.1986,10.9284 6.1636,10.9552 6.1294,10.9731 6.0952,10.991 6.0521,11 6,11 5.9479,11 5.9048,10.991 5.8706,10.9731 5.8364,10.9552 5.8014,10.9284 5.7656,10.8926L1.4053,6.5322C1.3434,6.4704 1.3125,6.3971 1.3125,6.3125 1.3125,6.2279 1.3434,6.1546 1.4053,6.0928 1.4671,6.0309 1.5404,6 1.625,6 1.7096,6 1.7829,6.0309 1.8447,6.0928L5.6875,9.9307 5.6875,1.3125C5.6875,1.2279 5.7184,1.1546 5.7803,1.0928 5.8421,1.0309 5.9154,1 6,1z",
            "Up", "F1M6,1C6.0521,1 6.0952,1.009 6.1294,1.0269 6.1636,1.0448 6.1986,1.0716 6.2344,1.1074L10.5947,5.4678C10.6566,5.5296 10.6875,5.6029 10.6875,5.6875 10.6875,5.7721 10.6566,5.8454 10.5947,5.9072 10.5329,5.9691 10.4596,6 10.375,6 10.2904,6 10.2171,5.9691 10.1553,5.9072L6.3125,2.0693 6.3125,10.6875C6.3125,10.7721 6.2816,10.8454 6.2197,10.9072 6.1579,10.9691 6.0846,11 6,11 5.9154,11 5.8421,10.9691 5.7803,10.9072 5.7184,10.8454 5.6875,10.7721 5.6875,10.6875L5.6875,2.0693 1.8447,5.9072C1.7829,5.9691 1.7096,6 1.625,6 1.5404,6 1.4671,5.9691 1.4053,5.9072 1.3434,5.8454 1.3125,5.7721 1.3125,5.6875 1.3125,5.6029 1.3434,5.5296 1.4053,5.4678L5.7656,1.1074C5.8014,1.0716 5.8364,1.0448 5.8706,1.0269 5.9048,1.009 5.9479,1 6,1z",
            "Left", "F1M5.6875,1.3125C5.7721,1.3125 5.8454,1.3434 5.9072,1.4053 5.9691,1.4671 6,1.5404 6,1.625 6,1.7096 5.9691,1.7829 5.9072,1.8447L2.0693,5.6875 10.6875,5.6875C10.7721,5.6875 10.8454,5.7184 10.9072,5.7803 10.9691,5.8421 11,5.9154 11,6 11,6.0846 10.9691,6.1579 10.9072,6.2197 10.8454,6.2816 10.7721,6.3125 10.6875,6.3125L2.0693,6.3125 5.9072,10.1553C5.9691,10.2171 6,10.2904 6,10.375 6,10.4596 5.9691,10.5329 5.9072,10.5947 5.8454,10.6566 5.7721,10.6875 5.6875,10.6875 5.6029,10.6875 5.5296,10.6566 5.4678,10.5947L1.1074,6.2344C1.0716,6.1986 1.0448,6.1628 1.0269,6.127 1.009,6.0911 1,6.0488 1,6 1,5.9512 1.009,5.9089 1.0269,5.873 1.0448,5.8372 1.0716,5.8014 1.1074,5.7656L5.4678,1.4053C5.5296,1.3434,5.6029,1.3125,5.6875,1.3125z",
            "Right", "F1M6.3125,1.3125C6.3971,1.3125,6.4704,1.3434,6.5322,1.4053L10.8926,5.7656C10.9284,5.8014 10.9552,5.8372 10.9731,5.873 10.991,5.9089 11,5.9512 11,6 11,6.0488 10.991,6.0911 10.9731,6.127 10.9552,6.1628 10.9284,6.1986 10.8926,6.2344L6.5322,10.5947C6.4704,10.6566 6.3971,10.6875 6.3125,10.6875 6.2279,10.6875 6.1546,10.6566 6.0928,10.5947 6.0309,10.5329 6,10.4596 6,10.375 6,10.2904 6.0309,10.2171 6.0928,10.1553L9.9307,6.3125 1.3125,6.3125C1.2279,6.3125 1.1546,6.2816 1.0928,6.2197 1.0309,6.1579 1,6.0846 1,6 1,5.9154 1.0309,5.8421 1.0928,5.7803 1.1546,5.7184 1.2279,5.6875 1.3125,5.6875L9.9307,5.6875 6.0928,1.8447C6.0309,1.7829 6,1.7096 6,1.625 6,1.5404 6.0309,1.4671 6.0928,1.4053 6.1546,1.3434 6.2279,1.3125 6.3125,1.3125z")
        return paths[badge]
    }

    _BuildKeyGrid() {
        nx := KeyGui.MainKeyWidth + 20 + 18, nw := 50, ng := KeyGui.KeyGap
        n1 := nx, n2 := nx + nw + ng, n3 := nx + 2 * (nw + ng)
        px := n3 + nw + 18, pw := 50, pg := KeyGui.KeyGap
        p1 := px, p2 := px + pw + pg, p3 := px + 2 * (pw + pg), p4 := px + 3 * (pw + pg)
        this._keyboardWidth := p4 + pw - 20
        this._keyGrid.Width(this._keyboardWidth).Height(7 * KeyGui.KeyRowPitch + KeyGui.KeyHeight + 4)

        this._AddKeyRow([
            ["F13","F13",120,35],["F14","F14",170,35],["F15","F15",220,35],["F16","F16",270,35],
            ["F17","F17",345,35],["F18","F18",395,35],["F19","F19",445,35],["F20","F20",495,35],
            ["F21","F21",570,35],["F22","F22",620,35],["F23","F23",670,35],["F24","F24",720,35]], 0)
        this._AddKeyRow([
            ["Esc","Esc",20,40],["F1","F1",120,35],["F2","F2",170,35],["F3","F3",220,35],["F4","F4",270,35],
            ["F5","F5",345,35],["F6","F6",395,35],["F7","F7",445,35],["F8","F8",495,35],
            ["F9","F9",570,35],["F10","F10",620,35],["F11","F11",670,35],["F12","F12",720,35],
            ["PrintScreen","PrtScr",n1,nw],["ScrollLock","Scroll",n2,nw],["Pause","Pause",n3,nw]], 30)
        this._AddKeyRow([
            ["``","~",20,35],["1","1",70,35],["2","2",120,35],["3","3",170,35],["4","4",220,35],
            ["5","5",270,35],["6","6",320,35],["7","7",370,35],["8","8",420,35],["9","9",470,35],
            ["0","0",520,35],["-","-",570,35],["=","=",620,35],["BS","Backspace",670,85],
            ["Ins","Ins",n1,nw],["Home","Home",n2,nw],["PgUp","PgUp",n3,nw],
            ["NumLock","Num",p1,pw],["NumpadDiv","/",p2,pw],["NumpadMult","*",p3,pw],["NumpadSub","-",p4,pw]], 60)
        this._AddKeyRow([
            ["Tab","Tab",20,60],["q","Q",100,35],["w","W",150,35],["e","E",200,35],["r","R",250,35],
            ["t","T",300,35],["y","Y",350,35],["u","U",400,35],["i","I",450,35],["o","O",500,35],
            ["p","P",550,35],["[","[",600,35],["]","]",650,35],["\","\",705,50],
            ["Del","Del",n1,nw],["End","End",n2,nw],["PgDn","PgDn",n3,nw],
            ["Numpad7","7",p1,pw],["Numpad8","8",p2,pw],["Numpad9","9",p3,pw],["NumpadAdd","+",p4,pw]], 90)
        this._AddKeyRow([
            ["CapsLock","CapsLock",20,75],["a","A",120,35],["s","S",170,35],["d","D",220,35],["f","F",270,35],
            ["g","G",320,35],["h","H",370,35],["j","J",420,35],["k","K",470,35],["l","L",520,35],
            [";",";",570,35],["'","'",620,35],["Enter","Enter",680,75],
            ["Numpad4","4",p1,pw],["Numpad5","5",p2,pw],["Numpad6","6",p3,pw]], 120)
        this._AddKeyRow([
            ["LShift","LShift",20,85],["z","Z",130,35],["x","X",180,35],["c","C",230,35],["v","V",280,35],
            ["b","B",330,35],["n","N",380,35],["m","M",430,35],["逗号",",",480,35],[".",".",530,35],
            ["/","/",580,35],["RShift","RShift",670,85],["Up","↑",n2,nw],
            ["Numpad1","1",p1,pw],["Numpad2","2",p2,pw],["Numpad3","3",p3,pw],["NumpadEnter","Enter",p4,pw]], 150)
        this._AddKeyRow([
            ["LCtrl","LCtrl",20,60],["LWin","LWin",95,60],["LAlt","LAlt",170,60],["Space","Space",245,210],
            ["RAlt","RAlt",470,60],["RWin","RWin",545,60],["AppsKey","AppsKey",620,60],["RCtrl","RCtrl",695,60],
            ["Left","←",n1,nw],["Down","↓",n2,nw],["Right","→",n3,nw],["Numpad0","0",p1,p2 + pw - p1],["NumpadDot","Del",p3,pw]], 180)
        this._AddKeyRow([
            ["Ctrl","Ctrl",20,60],["Shift","Shift",95,60],["Alt","Alt",170,60]], 210)
    }

    ; Microsoft Fluent UI System Icons / Play Circle 24 Regular（MIT）。
    ; https://raw.githubusercontent.com/microsoft/fluentui-system-icons/main/assets/Play%20Circle/SVG/ic_fluent_play_circle_24_regular.svg
    static _PlayPauseIconData() {
        return "F1 M10.8556 8.15498C10.0225 7.69354 9 8.29608 9 9.24847V14.7516C9 15.704 10.0225 16.3065 10.8556 15.8451L16.6134 12.6561C16.852 12.524 17 12.2727 17 12C17 11.7273 16.852 11.4761 16.6134 11.3439L10.8556 8.15498ZM12 2C6.47715 2 2 6.47715 2 12C2 17.5228 6.47715 22 12 22C17.5228 22 22 17.5228 22 12C22 6.47715 17.5228 2 12 2ZM3.5 12C3.5 7.30558 7.30558 3.5 12 3.5C16.6944 3.5 20.5 7.30558 20.5 12C20.5 16.6944 16.6944 20.5 12 20.5C7.30558 20.5 3.5 16.6944 3.5 12Z"
    }

    _BuildFunctionKeys(parent) {
        ; 图标来自 Segoe Fluent Icons；按实际动作匹配，保留原按键值与选择行为。
        defs := [
            ["Browser_Back", "后退", Chr(0xE72B)], ["Browser_Forward", "前进", Chr(0xE72A)],
            ["Browser_Refresh", "刷新", Chr(0xE72C)], ["Browser_Stop", "停止加载", Chr(0xE71A)],
            ["Browser_Search", "搜索", Chr(0xE721)], ["Browser_Favorites", "收藏夹", Chr(0xE734)],
            ["Browser_Home", "主页", Chr(0xE80F)], ["Launch_App1", "此电脑", Chr(0xEC4E)],
            ["Launch_App2", "计算器", Chr(0xE8EF)],
            ["Media_Prev", "上一首", Chr(0xE892)], ["Media_Play_Pause", "播放/暂停", ""],
            ["Media_Next", "下一首", Chr(0xE893)], ["Media_Stop", "停止播放", Chr(0xE71A)],
            ["Volume_Mute", "静音", Chr(0xE74F)], ["Volume_Down", "音量-", Chr(0xE993)],
            ["Volume_Up", "音量+", Chr(0xE995)], ["Bright_Down", "亮度-", Chr(0xE706)],
            ["Bright_Up", "亮度+", Chr(0xE706)]]
        for def in defs {
            this._keySeq += 1
            name := "KeyBtn_" this._keySeq
            btn := parent.Add("Button").Name(name).Height(32).Margin("4").Padding("8,0").Tag("0").Cursor("Hand")
                .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
                .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).ToolTip(GetLang(def[2]))
            btn.InjectResources(FrontInfoGui._KeyPickBtnStyle())
            this._AddIconKeyContent(btn, GetLang(def[2]), def[3], "", def[1] == "Media_Play_Pause" ? KeyGui._PlayPauseIconData() : "")
            this.ConMap.Set(def[1], name)
            this._btnKeyMap.Set(name, def[1])
        }
    }

    _RegisterKeyEvents() {
        for name, value in this._btnKeyMap
            this.ui.OnEvent(name, "Click", ObjBindMethod(this, "OnCheckedKey").Bind(value))
    }

    ; ---------------- 选项相关 ----------------

    OnCheckedKey(key, *) {
        if (this._targetWindow && !KeyCanTargetWindow(key))
            return
        isSelected := false
        arrayIndex := 0
        con := this.ConMap.Get(key)

        for index, value in this.CheckedArr {
            if (value == key) {
                isSelected := true
                arrayIndex := index
                break
            }
        }

        if (isSelected) {
            this._SetKeyBtnState(con, false)
            this.CheckedArr.RemoveAt(arrayIndex)
        }
        else {
            this._SetKeyBtnState(con, true)
            this.CheckedArr.Push(key)
        }

        this.Refresh()
    }

    ClearCheckedArr() {
        for index, value in this.CheckedArr {
            if (this.ConMap.Has(value))
                this._SetKeyBtnState(this.ConMap[value], false)
        }
        this.CheckedArr := []
        this.Refresh()
    }

    GetTriggerKey() {
        triggerKey := ""
        for index, value in this.CheckedArr
            triggerKey .= value "⎖"
        triggerKey := RTrim(triggerKey, "⎖")
        return triggerKey
    }

    _KeyTypeNames() => CmdEnumKeyActDisplayNames()

    _KeyTypeIndex() {
        v := IsObject(this.ui) ? this.ui.Query("KeyTypeCon>SelectedIndex") : ""
        return CmdEnumFromIndex(v, this._KeyTypeNames(), "点击")
    }

    _SetKeyType(text) {
        items := GetLangArr(this._KeyTypeNames())
        idx := 1
        for i, it in items
            if (it == text)
                idx := i
        this.ui.Update("KeyTypeCon", "SelectedIndex", String(idx - 1))
    }

    OnClickWindowEdit(*) {
        MyFrontInfoGui.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "FrontCon"))
    }

    OnChangeOperationType(state, ctrl, event) {
        target := this.ui.Query("OperationTypeCon>SelectedIndex") == "1"
        if (target == this._targetWindow)
            return
        if (target) {
            keys := []
            for key in this.CheckedArr {
                if (KeyCanTargetWindow(key))
                    keys.Push(key)
            }
            this.RefreshCheckedKeys(keys)
        }
        this.SetOperationType(target)
        this.Refresh()
    }

    SetOperationType(target) {
        this._targetWindow := target
        for name in ["KeyWindowSection", "KeyRemarkSection"]
            this.ui.Update(name, "Visibility", target ? "Visible" : "Collapsed")
        for name in ["FunctionKeys", "MouseKeys"]
            this.ui.Update(name, "Visibility", target ? "Collapsed" : "Visible")
        for key in this._screenKeyboardKeys
            this.ui.Update(this.ConMap[key], "Visibility", target ? "Collapsed" : "Visible")
    }

    Init(cmd) {
        this._sourceCommand := cmd
        cmd := RMTParseErrHandle(cmd).cmd

        cmdArr := cmd != "" ? SplitCommand(cmd) : []
        SplitSerialTextAndNumbers(cmdArr.Length >= 1 ? cmdArr[1] : "", &textOnly, &numbersOnly)
        key := GetCommandKey(textOnly)
        saved := numbersOnly != "" ? GetMacroCMDData(cmdArr[1]) : ""
        target := IsObject(saved) && (key == "后台按键" || KeyUsesTargetWindow(saved))
        this._editData := IsObject(saved) && this.HasOwnProp("_OpenEditType") && this._OpenEditType == 2
            ? saved.Clone() : ""
        this.WindowData := target ? saved.Clone() : KeyDataConfig()
        this.WindowData.OperationType := "目标窗口"
        if (key == "后台按键")
            this.WindowData.SerialStr := ""
        this._autoRemark := target ? ReadCommandAutoRemark(saved, GenerateCommandAutoRemark) : ""
        this.ui.Update("FrontCon", "Text", this.WindowData.FrontStr)
        this.ui.Update("RemarkCon", "Text", target ? SubStr(cmd, StrLen(cmdArr[1]) + 2) : "")
        this.SetOperationType(target)
        this.ui.Update("OperationTypeCon", "SelectedIndex", target ? "1" : "0")

        if (target) {
            this._SetKeyType(GetLang(CmdEnumKeyAct(saved.Type)))
            this.ui.Update("HoldTimeCon", "Text", saved.ClickTime)
            this.ui.Update("KeyCountCon", "Text", saved.ClickCount)
            this.ui.Update("PerIntervalCon", "Text", saved.ClickInterval)
            this.RefreshCheckedKeys(saved.KeyArr.Clone())
            this.Refresh()
            return
        }

        if (IsObject(saved)) {
            ; 旧版屏幕按键仍按原序号读写，保留共享关系。
            this.Data := saved
            this.KeyStr := this.Data.KeyName
            this._SetKeyType(GetLang(CmdEnumKeyAct(this.Data.KeyType)))
            this.ui.Update("HoldTimeCon", "Text", this.Data.HoldTime)
            this.ui.Update("KeyCountCon", "Text", this.Data.Count)
            this.ui.Update("PerIntervalCon", "Text", this.Data.IntervalTime)
        } else {
            this.Data := KeyDataConfig()
            this.KeyStr := cmdArr.Length >= 2 ? cmdArr[2] : ""
            this._SetKeyType(cmdArr.Length >= 3 ? cmdArr[3] : GetLang("点击"))
            this.ui.Update("HoldTimeCon", "Text", cmdArr.Length >= 4 ? cmdArr[4] : 100)
            this.ui.Update("KeyCountCon", "Text", cmdArr.Length >= 5 ? cmdArr[5] : 1)
            ; 多次点击省略末段表示零间隔，重新编辑不能改回新建时预填的 200 毫秒。
            interval := cmdArr.Length >= 6 ? cmdArr[6] : (cmdArr.Length >= 5 && cmdArr[5] != 1 ? 0 : 200)
            this.ui.Update("PerIntervalCon", "Text", interval)
        }

        this.RefreshCheckCon(this.KeyStr)
        this.Refresh()
    }

    RefreshCheckCon(KeyArrStr) {
        this.RefreshCheckedKeys(KeyArrStr != "" ? GetPressKeyArr(KeyArrStr) : [])
    }

    RefreshCheckedKeys(keys) {
        this.CheckedArr := keys

        for key, name in this.ConMap
            this._SetKeyBtnState(name, false)

        for index, value in this.CheckedArr {
            if (this.ConMap.Has(value))
                this._SetKeyBtnState(this.ConMap[value], true)
        }
    }

    OnSureBtnClick(state, ctrl, event) {
        if this.TrackPicker {
            if !this.CheckedArr.Length
                return
            action := this.SureBtnAction
            keys := this.CheckedArr.Clone()
            this.OnGuiClose()
            action(keys)
            return
        }
        if (!IsObject(this.UpdateCommandStr()))
            return
        valid := this.CheckIfValid()
        if (!valid)
            return

        action := this.SureBtnAction
        if IsObject(this._editData) && (this._targetWindow || !InStr(this._editData.SerialStr, "后台按键")) {
            ; 宏编辑器先保存撤销快照再落盘。手工切换旧后台按键为屏幕按键时才转换指令类型。
            data := this._ReadNumberedKey()
            ; 同号指令可在多个窗口中编辑。仅把本窗口改动的字段合并到最新配置。
            current := GetMacroCMDData(this._editData.SerialStr)
            merged := current.Clone(), changed := !(this.CommandStr == this._sourceCommand)
            for field, value in data.OwnProps() {
                if this._editData.HasOwnProp(field) {
                    old := this._editData.%field%
                    if IsObject(value) ? JSON.stringify(value, 0) == JSON.stringify(old, 0) : value == old
                        continue
                }
                merged.%field% := value
                changed := true
            }
            if changed {
                if KeyUsesTargetWindow(merged) || InStr(merged.SerialStr, "后台按键") {
                    if CmdEnumKeyAct(merged.Type) != "点击"
                        merged.ClickCount := 1
                } else if CmdEnumKeyAct(merged.KeyType) != "点击"
                    merged.Count := 1
                if !(this.CommandStr == this._sourceCommand) || !(JSON.stringify(merged, 0) == JSON.stringify(current, 0))
                    action(this.CommandStr, merged)
            }
        } else {
            if (this._targetWindow)
                this.SaveWindowCommand()
            action(this.GetCmdStr())
        }
        this.OnGuiClose()
    }

    GetCmdStr() {
        return this.CommandStr
    }

    ; 按键类型帮助提示（主界面样式：ToolTip 挂标签，不用问号按钮）
    _TypeHelpText() {
        str1 := GetLang("按下，松开是不消耗时间的，可以理解为瞬发")
        str2 := GetLang("指令按下a，不是连续不间断的输入a（物理键盘上长按a，系统会经过处理，不断的松开，然后再按下）")
        str3 := GetLang("按下后建议搭配一个松开，如果不松开再次按下，后续按下指令可能无效（卡键）")
        str4 := GetLang("点击时间小于200表现为点击， 大于250表现为长按")
        str5 := GetLang("点击消耗的时间：（点击时间+每次间隔）*点击次数 - 每次间隔")
        return Format("{}`n{}`n{}`n{}`n{}", str4, str5, str1, str2, str3)
    }

    OnChangeEditValue(state, ctrl, event) {
        this.Refresh()
    }

    Refresh() {
        ui := this.ui
        state := this.UpdateCommandStr()
        if (!IsObject(state) || this.ui != ui)
            return
        isShowClickParams := !this.TrackPicker && state.click
        isShowInterval := isShowClickParams && state.repeat
        ui.Update("HoldTimeBox", "Visibility", isShowClickParams ? "Visible" : "Collapsed")
        ui.Update("KeyCountBox", "Visibility", isShowClickParams ? "Visible" : "Collapsed")
        ui.Update("PerIntervalBox", "Visibility", isShowInterval ? "Visible" : "Collapsed")
    }

    ReadWindowData() {
        data := this.WindowData.Clone()
        data.FrontStr := this.ui.Query("FrontCon")
        data.KeyArr := this.CheckedArr.Clone()
        data.Type := this._KeyTypeIndex()
        data.ClickTime := this.ui.Query("HoldTimeCon")
        data.ClickCount := data.Type == "点击" ? this.ui.Query("KeyCountCon") : 1
        data.ClickInterval := this.ui.Query("PerIntervalCon")
        return data
    }

    _ReadNumberedKey() {
        values := this.ReadWindowData()
        if this._targetWindow {
            values.SerialStr := this._editData.SerialStr
            cmd := RMTParseErrHandle(this._sourceCommand).cmd
            this.CommandStr := FormatCommandAutoRemark(values, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
                . SubStr(this._sourceCommand, StrLen(cmd) + 1)
            return values
        }
        data := this._editData.Clone()
        data.OperationType := "屏幕"
        data.KeyName := this.KeyStr
        data.KeyType := values.Type
        if data.Count != values.ClickCount
            data.Count := values.ClickCount
        if data.KeyType == "点击" {
            if data.HoldTime != values.ClickTime
                data.HoldTime := values.ClickTime
            if data.Count > 1 && data.IntervalTime != values.ClickInterval
                data.IntervalTime := values.ClickInterval
        }
        this.CommandStr := this._sourceCommand
        return data
    }

    SaveWindowCommand() {
        data := this.ReadWindowData()
        if (data.SerialStr == "")
            data.SerialStr := AllocateCommandSerial("按键")
        this.CommandStr := FormatCommandAutoRemark(data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(data)
    }

    UpdateCommandStr() {
        ui := this.ui
        if (!IsObject(ui))
            return
        ; 一次读取同一帧的按键参数。查询返回前可能已关闭或重开编辑器。
        try values := ui.Query("KeyTypeCon>SelectedIndex", "HoldTimeCon", "KeyCountCon", "PerIntervalCon")
        catch as err {
            if (this.ui != ui || this._closed)
                return
            throw
        }
        if (this.ui != ui || this._closed)
            return
        this.KeyStr := this.GetTriggerKey()
        action := CmdEnumFromIndex(values["KeyTypeCon>SelectedIndex"], this._KeyTypeNames(), "点击")
        click := action == "点击"
        repeated := click && values["KeyCountCon"] != 1
        if (!this._targetWindow) {
            cmd := GetLang("按键") "_" this.KeyStr "_" GetLang(action)
            if (click)
                cmd .= "_" values["HoldTimeCon"]
            if (repeated) {
                cmd .= "_" values["KeyCountCon"]
                if (values["PerIntervalCon"] != 0)
                    cmd .= "_" values["PerIntervalCon"]
            }
            this.CommandStr := cmd
        }
        return {click:click, repeat:repeated}
    }

    CheckIfValid() {
        if (this._targetWindow && (Trim(this.ui.Query("FrontCon")) == "" || this.ui.Query("FrontCon") == "⎖⎖⎖")) {
            RmtDialog.Info(GetLang("请编辑目标窗口"), , this.Hwnd())
            return false
        }
        if (this.KeyStr == "") {
            RmtDialog.Info(GetLang("请选择按键！"), , this.Hwnd())
            return false
        }

        return this._KeyTypeIndex() != "点击" || KeyGui.CheckClickParameters(this.ui)
    }

    static CheckClickParameters(ui) {
        count := ui.Query("KeyCountCon")
        hold := ui.Query("HoldTimeCon")
        if (!IsInteger(count) || count < 1) {
            RmtDialog.Info(GetLang("按键次数必须为大于零的整数！"))
            return false
        }
        if (!IsInteger(hold) || hold < 0) {
            RmtDialog.Info(GetLang("按键时间请输入大于0的整数"))
            return false
        }
        if (count > 1) {
            interval := ui.Query("PerIntervalCon")
            if (!IsInteger(interval) || interval < 0) {
                RmtDialog.Info(GetLang("每次间隔时间只能是整数！！"))
                return false
            }
        }

        return true
    }

    TriggerMacro(*) {
        if this.TrackPicker
            return
        valid := this.CheckIfValid()
        if (!valid)
            return

        if (!IsObject(this.UpdateCommandStr()))
            return
        if (!this._targetWindow) {
            RunEditorMacroPreview(this.CommandStr)
            return
        }
        if (IsObject(DirectCommandScope()))
            return
        token := "按键0"
        DirectCommandScope({token: token, data: this.ReadWindowData(), messages: []})
        try RunEditorMacroPreview(token, false, this.WindowBindingContext)
        finally DirectCommandScope("")
    }

    ToggleFunc(state) {
        if this.TrackPicker
            return
        if (state) {
            try Hotkey("F1", this.TriggerAction, "On")
        }
        else {
            try Hotkey("F1", this.TriggerAction, "Off")
        }
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        if (this.ui != ui)
            return
        if this.TrackPicker
            return KeyPickerHook.Attach(this,false)
        this.ToggleFunc(true)
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
        KeyPickerHook.Attach(this, true)
    }

    OnWindowClosing(state, ctrl, event) {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        KeyPickerHook.Detach(this)
        try this.ToggleFunc(false)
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
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        KeyPickerHook.Detach(this)
        try this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    OnGuiClose() {
        this._CloseWindow()
    }
}
