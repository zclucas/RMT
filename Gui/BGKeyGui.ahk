#Requires AutoHotkey v2.0

; =====================================================================
; 后台按键编辑器 —— XAML 迁移版（独立实现，照 KeyGui 模式）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; 与 KeyGui 差异：仅键盘键位（无鼠标）；多窗口信息(FrontCon)+备注(RemarkCon)；跳过悬停高亮
; =====================================================================

class BGKeyGui {
    static KeyGap := 10
    static KeyHeight := 28
    static KeyRowPitch := 38
    static MainKeyWidth := 735

    _autoRemark := ""
    __new() {
        this.ParentTile := ""
        this.WindowBindingContext := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.SaveBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true

        this.SerialStr := ""
        this.Data := ""

        this.CheckedArr := []
        this.ConMap := Map()          ; key → 按键按钮控件名
        this._btnKeyMap := Map()      ; 控件名 → key
        this._keySeq := 0

        this.TriggerAction := (*) => this.TriggerMacro()

        this.SelectColor := "{DynamicResource ActionBg}"
        this.UnSelectColor := "{DynamicResource InputBg}"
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
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
        this.ToggleFunc(true)
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        ; 实例复用：重建前清空按键映射，避免 _btnKeyMap/_keySeq 累积导致事件重复绑定
        this.ConMap := Map()
        this._btnKeyMap := Map()
        this._keySeq := 0
        title := this.ParentTile GetLang("后台按键编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏（执行钮走通用 BtnCmdPlay）===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("20,6,20,20")
        body.Rows("Auto", "Auto", "Auto", "Auto")

        ; 行0：窗口信息与备注两列，输入起点由标签组件统一对齐
        top := body.Add("Grid").Name("BGKeyTopRow").Grid_Row(0).HorizontalAlignment("Center").Margin("0,2,0,4")
        top.Cols("Auto", "100", "Auto")

        front := top.Add("DockPanel").Name("BGKeyWindowSection").Grid_Column(0).VerticalAlignment("Center")
        CmdEditorForm.Label(front, "目标窗口").Name("BGKeyWindowLabel").Width(CmdEditorForm.LabelWidth()).DockPanel_Dock("Left").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            .ToolTip(this._BGHelpText())
        CmdEditorForm.IconButton(front, "BtnEdit", 0xE70F, "编辑").Background("Transparent").DockPanel_Dock("Right").Margin("6,0,0,0")
        CmdEditorForm.WindowBindingCombo(front, "FrontCon").Width(200)

        remark := top.Add("DockPanel").Name("BGKeyRemarkSection").Grid_Column(2).VerticalAlignment("Center")
        CmdEditorForm.Label(remark, "备注").Name("BGKeyRemarkLabel").Width(CmdEditorForm.LabelWidth()).DockPanel_Dock("Left").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        remark.Add("TextBox").Name("RemarkCon").Style("{StaticResource RmtSingleLineTextBox}").Width(200).Height(26).MinHeight(26)
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")

        ; 行1：按键网格（无 GroupBox / 无提示标题）
        sv := body.Add("ScrollViewer").Name("KeyboardViewport").Grid_Row(1).Margin("0,14,0,0")
            .VerticalScrollBarVisibility("Disabled").HorizontalScrollBarVisibility("Disabled").ClipToBounds("True")
        kbHost := sv.Add("Viewbox").Name("KeyboardViewbox").Stretch("Uniform").StretchDirection("DownOnly")
            .SetMarkup("Width", "{Binding ViewportWidth, ElementName=KeyboardViewport}")
        this._keyGrid := kbHost.Add("Canvas").Name("KeyboardCanvas").Tag("RmtKeyboardLayout")

        ; 行2：类型/时长/次数/间隔（按可见参数整体居中）
        bottom := body.Add("StackPanel").Name("KeyParameterRow").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center").Margin("10,18,10,8")
        typeBox := bottom.Add("StackPanel").Name("TypeBox").Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(typeBox, "按键操作").Width(CmdEditorForm.LabelWidth()).Name("KeyTypeLabel").VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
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

        ; 行3：清空 / 确定（同款样式，间距 300 DIP）
        btnRow := body.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Top").Margin("0,12,0,0")
        clearBtn := btnRow.Add("Button").Name("BtnClear").Content(GetLang("清空")).Width(88).Height(32).MinHeight(32).Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(CmdEditorForm.FontSize()).FontWeight("Bold")
            .Margin("0,0,300,0")
        clearBtn.InjectResources(FrontInfoGui._OkBtnHoverStyle())
        AddCmdOkBtn(btnRow, "BtnOk")

        ; === 生成按键网格 ===
        this._BuildKeyGrid()

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' (this._keyboardWidth + 48) '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 注册按键事件（ui 已建）===
        this._RegisterKeyEvents()

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/后台按键", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("BtnEdit", "Click", ObjBindMethod(this, "OnClickEditBtn"))
        this.ui.OnEvent("KeyTypeCon", "SelectionChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("HoldTimeCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("KeyCountCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("PerIntervalCon", "TextChanged", ObjBindMethod(this, "OnChangeEditValue"))
        this.ui.OnEvent("BtnClear", "Click", (*) => this.ClearCheckedArr())
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnSureBtnClick"))

        ; 类型默认「点击」
        this.ui.Update("KeyTypeCon", "SelectedIndex", "0")
    }

    ; ---------------- 按键网格（独立布局，仅保留可向目标窗口发送的键盘键位）----------------

    _SetKeyBtnState(con, selected) {
        this.ui.Update(con, "Background", selected ? this.SelectColor : this.UnSelectColor)
        this.ui.Update(con, "Tag", selected ? "1" : "0")
    }

    _PlaceKey(value, display, x, y, width) {
        this._keySeq += 1
        name := "KeyBtn_" this._keySeq
        btn := this._keyGrid.Add("Button").Name(name).Width(width).Height(BGKeyGui.KeyHeight)
            .SetProp("Canvas.Left", String(x - 20)).SetProp("Canvas.Top", String(y))
            .Content(display).FontSize(CmdEditorForm.FontSize()).Cursor("Hand").Padding("2,0").Tag("0")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource TextMain}")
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
            if (item[3] <= BGKeyGui.MainKeyWidth + 20)
                mainKeys.Push(item)
        }
        if (y >= 60 && mainKeys.Length) {
            totalWidth := 0
            for item in mainKeys
                totalWidth += item[4]
            rowWidth := (y == 210) ? (3 * 60 + 2 * BGKeyGui.KeyGap) : BGKeyGui.MainKeyWidth
            ; 移除 CapsLock 后保留字母区错行，A 行不拉伸到原锁定键位置。
            startX := y == 120 ? 120 : 20
            rowWidth -= startX - 20
            scale := (rowWidth - (mainKeys.Length - 1) * BGKeyGui.KeyGap) / totalWidth
            nextX := startX
            for item in mainKeys {
                item[3] := nextX
                item[4] := Round(item[4] * scale, 2)
                nextX += item[4] + BGKeyGui.KeyGap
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
            this._PlaceKey(item[1], item[2], item[3], y / 30 * BGKeyGui.KeyRowPitch, item[4])
    }

    _BuildKeyGrid() {
        nx := BGKeyGui.MainKeyWidth + 20 + 18, nw := 50, ng := BGKeyGui.KeyGap
        n1 := nx, n2 := nx + nw + ng, n3 := nx + 2 * (nw + ng)
        px := n3 + nw + 18, pw := 50, pg := BGKeyGui.KeyGap
        p1 := px, p2 := px + pw + pg, p3 := px + 2 * (pw + pg), p4 := px + 3 * (pw + pg)
        this._keyboardWidth := p4 + pw - 20
        this._keyGrid.Width(this._keyboardWidth).Height(7 * BGKeyGui.KeyRowPitch + BGKeyGui.KeyHeight + 4)

        this._AddKeyRow([
            ["F13","F13",120,35],["F14","F14",170,35],["F15","F15",220,35],["F16","F16",270,35],
            ["F17","F17",345,35],["F18","F18",395,35],["F19","F19",445,35],["F20","F20",495,35],
            ["F21","F21",570,35],["F22","F22",620,35],["F23","F23",670,35],["F24","F24",720,35]], 0)
        this._AddKeyRow([
            ["Esc","Esc",20,40],["F1","F1",120,35],["F2","F2",170,35],["F3","F3",220,35],["F4","F4",270,35],
            ["F5","F5",345,35],["F6","F6",395,35],["F7","F7",445,35],["F8","F8",495,35],
            ["F9","F9",570,35],["F10","F10",620,35],["F11","F11",670,35],["F12","F12",720,35],
            ["Pause","Pause",n3,nw]], 30)
        this._AddKeyRow([
            ["``","~",20,35],["1","1",70,35],["2","2",120,35],["3","3",170,35],["4","4",220,35],
            ["5","5",270,35],["6","6",320,35],["7","7",370,35],["8","8",420,35],["9","9",470,35],
            ["0","0",520,35],["-","-",570,35],["=","=",620,35],["BS","Backspace",670,85],
            ["Ins","Ins",n1,nw],["Home","Home",n2,nw],["PgUp","PgUp",n3,nw],
            ["NumpadDiv","/",p2,pw],["NumpadMult","*",p3,pw],["NumpadSub","-",p4,pw]], 60)
        this._AddKeyRow([
            ["Tab","Tab",20,60],["q","Q",100,35],["w","W",150,35],["e","E",200,35],["r","R",250,35],
            ["t","T",300,35],["y","Y",350,35],["u","U",400,35],["i","I",450,35],["o","O",500,35],
            ["p","P",550,35],["[","[",600,35],["]","]",650,35],["\","\",705,50],
            ["Del","Del",n1,nw],["End","End",n2,nw],["PgDn","PgDn",n3,nw],
            ["Numpad7","7",p1,pw],["Numpad8","8",p2,pw],["Numpad9","9",p3,pw],["NumpadAdd","+",p4,pw]], 90)
        this._AddKeyRow([
            ["a","A",120,35],["s","S",170,35],["d","D",220,35],["f","F",270,35],
            ["g","G",320,35],["h","H",370,35],["j","J",420,35],["k","K",470,35],["l","L",520,35],
            [";",";",570,35],["'","'",620,35],["Enter","Enter",680,75],
            ["Numpad4","4",p1,pw],["Numpad5","5",p2,pw],["Numpad6","6",p3,pw]], 120)
        this._AddKeyRow([
            ["LShift","LShift",20,85],["z","Z",130,35],["x","X",180,35],["c","C",230,35],["v","V",280,35],
            ["b","B",330,35],["n","N",380,35],["m","M",430,35],["逗号",",",480,35],[".",".",530,35],
            ["/","/",580,35],["RShift","RShift",670,85],["Up","↑",n2,nw],
            ["Numpad1","1",p1,pw],["Numpad2","2",p2,pw],["Numpad3","3",p3,pw],["NumpadEnter","Enter",p4,pw]], 150)
        this._AddKeyRow([
            ["LCtrl","LCtrl",20,60],["LAlt","LAlt",170,60],["Space","Space",245,210],
            ["RAlt","RAlt",470,60],["RCtrl","RCtrl",695,60],
            ["Left","←",n1,nw],["Down","↓",n2,nw],["Right","→",n3,nw],["Numpad0","0",p1,p2 + pw - p1],["NumpadDot","Del",p3,pw]], 180)
        this._AddKeyRow([
            ["Ctrl","Ctrl",20,60],["Shift","Shift",95,60],["Alt","Alt",170,60]], 210)
    }

    _RegisterKeyEvents() {
        for name, value in this._btnKeyMap
            this.ui.OnEvent(name, "Click", ObjBindMethod(this, "OnCheckedKey").Bind(value))
    }

    ; ---------------- 选项相关 ----------------

    OnCheckedKey(key, *) {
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

    RefreshCheckCon() {
        for key, name in this.ConMap
            this._SetKeyBtnState(name, false)

        for index, value in this.CheckedArr {
            if (this.ConMap.Has(value))
                this._SetKeyBtnState(this.ConMap[value], true)
        }
    }

    OnClickEditBtn(*) {
        if (MainSoftData.IsModalSubGui && this.Hwnd() != 0) {
            MyFrontInfoGui.OwnerHwnd := this.Hwnd()
        }
        else {
            MyFrontInfoGui.OwnerHwnd := ""
        }
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "FrontCon"))
    }

    ; ---------------- 数据 ----------------

    Init(cmd) {
        cmdArr := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("后台按键")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)

        this.ui.Update("RemarkCon", "Text", cmdArr.Length >= 2 ? cmdArr[2] : "")
        this.ui.Update("FrontCon", "Text", this.Data.FrontStr)
        this.CheckedArr := this.Data.KeyArr
        this.ui.Update("KeyTypeCon", "SelectedIndex", String(CmdEnumKeyActDisplayIndex(this.Data.Type)))
        this.ui.Update("HoldTimeCon", "Text", this.Data.ClickTime)
        this.ui.Update("KeyCountCon", "Text", this.Data.ClickCount)
        this.ui.Update("PerIntervalCon", "Text", this.Data.ClickInterval)

        this.RefreshCheckCon()
        this.Refresh()
    }

    _KeyTypeNames() => CmdEnumKeyActDisplayNames()

    _KeyTypeIndex() {
        v := IsObject(this.ui) ? this.ui.Query("KeyTypeCon>SelectedIndex") : ""
        return CmdEnumFromIndex(v, this._KeyTypeNames(), "点击")
    }

    Refresh() {
        isShowHoldTime := this._KeyTypeIndex() == "点击"
        isShowCount := isShowHoldTime
        isShowInterval := isShowCount && this.ui.Query("KeyCountCon") != 1
        this.ui.Update("HoldTimeBox", "Visibility", isShowHoldTime ? "Visible" : "Collapsed")
        this.ui.Update("KeyCountBox", "Visibility", isShowCount ? "Visible" : "Collapsed")
        this.ui.Update("PerIntervalBox", "Visibility", isShowInterval ? "Visible" : "Collapsed")
    }

    OnChangeEditValue(state, ctrl, event) {
        this.Refresh()
    }

    CheckIfValid() {
        if (this.ui.Query("FrontCon") == "" || this.ui.Query("FrontCon") == "⎖⎖⎖") {
            RmtDialog.Info(GetLang("请编辑目标窗口"))
            return false
        }

        if (this.CheckedArr == "" || this.CheckedArr.Length == 0) {
            RmtDialog.Info(GetLang("请选择按键！"), , this.Hwnd())
            return false
        }

        return this._KeyTypeIndex() != "点击" || KeyGui.CheckClickParameters(this.ui)
    }

    SaveBGKeyData() {
        this.Data.FrontStr := this.ui.Query("FrontCon")
        this.Data.KeyArr := this.CheckedArr
        this.Data.Type := this._KeyTypeIndex()
        this.Data.ClickTime := this.ui.Query("HoldTimeCon")
        this.Data.ClickCount := this._KeyTypeIndex() == "点击" ? this.ui.Query("KeyCountCon") : 1
        this.Data.ClickInterval := this.ui.Query("PerIntervalCon")

        FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return FormatCommandAutoRemark(this.Data, this.ui.Query("RemarkCon"), this._autoRemark, GenerateCommandAutoRemark, false)
    }

    OnSureBtnClick(state, ctrl, event) {
        valid := this.CheckIfValid()
        if (!valid)
            return

        this.SaveBGKeyData()
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this.OnGuiClose()
    }

    TriggerMacro(*) {
        valid := this.CheckIfValid()
        if (!valid)
            return

        this.SaveBGKeyData()
        RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
    }

    ToggleFunc(state) {
        if (state) {
            try Hotkey("!l", this.TriggerAction, "On")
        }
        else {
            try Hotkey("!l", this.TriggerAction, "Off")
        }
    }

    _BGHelpText() {
        str1 := GetLang("该指令需要管理员身份运行软件")
        str2 := GetLang("该指令部分窗口可能无效")
        str3 := GetLang("tip1:可通过对浏览器界面配置检测指令的正确性")
        str4 := GetLang("tip2:若浏览器界面正常，实际窗口无效，那就是该窗口不支持后台功能")
        return Format("{}`n{}`n{}`n{}", str1, str2, str3, str4)
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        KeyPickerHook.Attach(this, false)
    }

    OnWindowClosing(state, ctrl, event) {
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
