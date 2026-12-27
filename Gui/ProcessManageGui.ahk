#Requires AutoHotkey v2.0

class ProcessManageGui {
    __New() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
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

    ShowGui(cmd) {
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

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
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

    ; 规范存储键为进程管理，界面显示为“进程”。
    static CmdKey := "进程管理"
    _autoRemark := ""
    static Outputs := ["ResultVar", "NameVar", "PidVar", "PathVar", "ResultArray", "ExistVar", ProcessInfo.Metrics*]
    static OutputDefaults := Map("ResultVar", "Res", "NameVar", "Name", "PidVar", "PID", "PathVar", "Path",
        "ResultArray", "Procs", "ExistVar", "Exists", "StatusVar", "Status", "StartTimeVar", "Start",
        "UptimeVar", "Time", "CpuVar", "CPU", "GpuVar", "GPU")
    static MetricRows := [
        [["NameVar", "进程名", "匹配进程的可执行文件名。"], ["StatusVar", "状态", "正常、无响应、阻塞、加载或挂起。"]],
        [["StartTimeVar", "启动时间", "本地时间，格式为 yyyy-MM-dd HH:mm:ss。"], ["UptimeVar", "运行时长", "从进程启动到查询时的秒数。"]],
        [["CpuVar", "CPU 占用", "短时采样，占全部逻辑处理器的百分比。"], ["GpuVar", "GPU 占用", "进程最忙的 GPU 引擎占用率（%）。"]]]
    WindowBindingContext := ""
    _playHotkeys := []
    _pickKeys := []
    _picking := false
    _targetIconPaths := []

    _BuildAndShow() {
        this._closed := false
        title := this.ParentTile GetLang(ProcessManageGui.CmdKey)
        height := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        ; *：内容区随窗高铺满；SizeToContent=Height 时弹性行量成 0，切换操作仍收/长高
        main.Rows(height, "*")
        chrome := XAMLHost.AddCmdTitleBar(main, title, height, , , , , , false)
        chrome.F1.ToolTip(StrReplace(GetLang("F1:确定信息"), "F1:", "F1："))

        body := main.Add("Grid").Grid_Row(1).Margin("16,10,16,12").ClipToBounds("False")
        body.Rows("Auto", "*", "44")

        form := body.Add("StackPanel").Grid_Row(0)
        row := this._Pair(form)
        this._Choice(row, "操作", "Action", ProcessManage.Actions)
        this._TextField(row, "备注", "Remark", true)

        row := this._Pair(form)
        this._Choice(row, "匹配方式", "MatchBy", ProcessManage.MatchModes)
        this._TargetField(row)

        tip := GetLang("成功：1、失败：0")
        row := this._Pair(form).Name("ProcessResultVariableRow")
        this._Output(row, "ResultVar", "结果变量", false, tip)
        this._ShowFor(row, [0])

        row := this._Pair(form)
        pick := this._Choice(row, "选取模式", "PickMatch", ProcessManage.MatchPicks)
        pick.Name("ProcessPickRow")
        this._Output(row, "ExistVar", "是否存在", true, GetLang("存在：1，不存在：0。"))
        this._ShowFor(row, [CurrentCommandChoiceIndex("进程信息", ProcessManage.Actions)])
        row := this._Pair(form)
        this._Output(row, "PidVar", "PID")
        this._Output(row, "PathVar", "程序路径", true)
        this._ShowFor(row, [CurrentCommandChoiceIndex("进程信息", ProcessManage.Actions)])
        for fields in ProcessManageGui.MetricRows {
            row := this._Pair(form)
            for i, field in fields
                this._Output(row, field[1], field[2], i == 2, GetLang(field[3]))
            this._ShowFor(row, [CurrentCommandChoiceIndex("进程信息", ProcessManage.Actions)])
        }
        row := this._Pair(form)
        this._Output(row, "ResultArray", "结果数组", false, GetLang("所有匹配的PID"))
        this._ShowFor(row, [CurrentCommandChoiceIndex("列出进程", ProcessManage.Actions)])

        ; 行1=* 弹性区；确定贴底（最大化/拖高时余量不拉开行距）
        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal")
            .HorizontalAlignment("Center").VerticalAlignment("Bottom").Margin("0,0,0,4")
        AddCmdOkBtn(btnRow)

        template := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", height)
        this.ui := XAMLHost(StrReplace(template, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd,
            Map("SizeToContent", "Height", "MinHeight", height + 140))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"',
            'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, "%resources%", "")
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("BtnCmdF1", "Click", XamlWin.BindCurrent(this, "_ToggleWindowPick"))
        this.ui.OnEvent("BtnEditProcessWindow", "Click", XamlWin.BindCurrent(this, "_EditWindowBinding"))
        this.ui.OnEvent("MatchBy", "SelectionChanged", XamlWin.BindCurrent(this, "_OnMatchByChanged"))
        this.ui.OnEvent("Action", "SelectionChanged", XamlWin.BindCurrent(this, "_OnActionChanged"))
        BindCmdEditorChrome(this.ui, "#指令手册/进程", XamlWin.BindCurrent(this, "Preview"))
    }

    _Pair(body) => body.Add("Grid").MinHeight(36).Cols("*", "16", "*")

    _FieldRow(body, label, right, tip := "") {
        labelWidth := CmdEditorForm.LabelWidth()
        row := body.Add("Grid").Grid_Column(right ? 2 : 0).VerticalAlignment("Center").Cols(labelWidth, CmdEditorForm.FieldWidth)
        caption := CmdEditorForm.Label(row, label).Margin("0").VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        if (tip != "")
            caption.ToolTip(tip)
        return row
    }

    _TextField(body, label, name, right := false, tip := "") {
        row := this._FieldRow(body, label, right, tip)
        CmdEditorForm.TextBox(row, name, 26).Grid_Column(1)
        return row
    }

    _Choice(body, label, name, choices, right := false) {
        row := this._FieldRow(body, label, right)
        combo := CmdEditorForm.Combo(row, name).Grid_Column(1)
        for choice in choices {
            item := combo.Add("ComboBoxItem").Content(GetLang(choice))
            if (name == "MatchBy" && choice == "PID") {
                item.Name("ProcessPidMatchOption")
                style := item.Add("ComboBoxItem.Style").Add("Style").TargetType("ComboBoxItem")
                trigger := style.Add("Style.Triggers").Add("DataTrigger")
                    .Binding("{Binding SelectedIndex, ElementName=Action}").Value(CurrentCommandChoiceIndex("列出进程", ProcessManage.Actions))
                trigger.Add("Setter").Property("Visibility").Value("Collapsed")
            }
        }
        return row
    }

    _TargetField(body) {
        row := this._FieldRow(body, "目标", true, GetLang("输入进程名、程序完整路径、PID 或正则，支持 {变量}。完整路径忽略大小写；正则匹配进程名。"))
            .Name("ProcessTargetRow")
        CmdEditorForm.Combo(row, "Target", true).Grid_Column(1)
        hint := row.Add("TextBlock").Name("TargetHint").Grid_Column(1)
            .Foreground("{DynamicResource TextSub}").VerticalAlignment("Center").Margin("8,0,24,0")
            .TextTrimming("CharacterEllipsis").IsHitTestVisible("False")
        style := hint.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Setter").Property("Text").Value(GetLang("请输入进程PID"))
        triggers := style.Add("Style.Triggers")
        trigger := triggers.Add("MultiDataTrigger")
        conditions := trigger.Add("MultiDataTrigger.Conditions")
        conditions.Add("Condition").Binding("{Binding SelectedIndex, ElementName=MatchBy}").Value(CurrentCommandChoiceIndex("PID", ProcessManage.MatchModes))
        conditions.Add("Condition").Binding("{Binding Text, ElementName=Target}").Value("")
        trigger.Add("Setter").Property("Visibility").Value("Visible")
        trigger := triggers.Add("MultiDataTrigger")
        conditions := trigger.Add("MultiDataTrigger.Conditions")
        conditions.Add("Condition").Binding("{Binding SelectedIndex, ElementName=MatchBy}").Value(CurrentCommandChoiceIndex("完整路径匹配", ProcessManage.MatchModes))
        conditions.Add("Condition").Binding("{Binding Text, ElementName=Target}").Value("")
        trigger.Add("Setter").Property("Visibility").Value("Visible")
        trigger.Add("Setter").Property("Text").Value(GetLang("请输入程序完整路径"))

        row := this._FieldRow(body, "目标窗口", true, GetLang("指定这条指令要操作的窗口。")).Name("ProcessWindowRow")
        binding := row.Add("Grid").Grid_Column(1).Cols("*", 6, 28)
        CmdEditorForm.WindowBindingCombo(binding, "ProcessWindowBinding").MaxHeight(26)
        CmdEditorForm.IconButton(binding, "BtnEditProcessWindow", 0xE70F, "编辑").Grid_Column(2)
    }

    _Output(body, name, label, right := false, tip := "") {
        row := this._FieldRow(body, label, right, tip)
        combo := CmdEditorForm.Combo(row, name, true).Grid_Column(1)
        return row
    }

    _ShowFor(row, indices, matchIndices := [""]) {
        style := row.Add("Grid.Style").Add("Style").TargetType("Grid")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        triggers := style.Add("Style.Triggers")
        for index in indices {
            for matchIndex in matchIndices {
                trigger := triggers.Add("MultiDataTrigger")
                conditions := trigger.Add("MultiDataTrigger.Conditions")
                conditions.Add("Condition").Binding("{Binding SelectedIndex, ElementName=Action}").Value(index)
                if (matchIndex != "")
                    conditions.Add("Condition").Binding("{Binding SelectedIndex, ElementName=MatchBy}").Value(matchIndex)
                trigger.Add("Setter").Property("Visibility").Value("Visible")
            }
        }
    }

    Init(cmd) {
        parts := cmd == "" ? [] : SplitCommand(cmd)
        this.SerialStr := parts.Length ? parts[1] : AllocateCommandSerial(ProcessManageGui.CmdKey)
        this.Data := GetMacroCMDData(this.SerialStr)
        this._autoRemark := ReadCommandAutoRemark(this.Data, GenerateCommandAutoRemark)
        this.SerialStr := this.Data.SerialStr
        this._matchMode := this.Data.MatchBy
        this._targets := Map(this._matchMode, parts.Length ? this.Data.Target : "notepad.exe")
        action := ProcessManage.ActionKey(this.Data.Action)
        if (action == "列出进程" && this._matchMode == "PID") {
            this._matchMode := "进程名"
            this._targets[this._matchMode] := ""
        }
        this._ComboPush("Action", "SelectedIndex", CurrentCommandChoiceIndex(action, ProcessManage.Actions))
        this._ComboPush("MatchBy", "SelectedIndex", CurrentCommandChoiceIndex(this._matchMode, ProcessManage.MatchModes))
        this._ComboPush("PickMatch", "SelectedIndex", action == "进程信息" ? CurrentCommandChoiceIndex(this.Data.PickMatch, ProcessManage.MatchPicks) : 0)
        ; 先不开枚举：全进程 Find+Path 很慢，等窗口 Loaded 再填目标下拉
        this._FillTargets(false)
        this._ComboPush("Remark", "Text", parts.Length >= 2 ? parts[2] : "")
        vars := GetGuiVarArr()
        arrays := GetArrayVariableNames()
        for field in ProcessManageGui.Outputs {
            for name in (field == "ResultArray" ? arrays : vars)
                this._ComboPush(field, "AddItem", name)
            value := parts.Length ? this.Data.%field% : ""
            if (value == "")
                value := ProcessManageGui.OutputDefaults.Get(field, "")
            this._ComboPush(field, "Text", value)
        }
    }

    ; loadProcesses=false：只摆显隐/变量项/当前文本，避开开窗前全量枚举
    _FillTargets(loadProcesses := true) {
        isBinding := this._matchMode == "窗口绑定"
        this._ComboPush("ProcessTargetRow", "Visibility", isBinding ? "Collapsed" : "Visible")
        this._ComboPush("ProcessWindowRow", "Visibility", isBinding ? "Visible" : "Collapsed")
        this._ComboPush("ProcessPickRow", "Visibility", this._matchMode == "PID" ? "Collapsed" : "Visible")
        if (isBinding) {
            this._ComboPush("ProcessWindowBinding", "Text", NormalizeWindowBinding(this._targets.Get(this._matchMode, "{运行时句柄ID}")))
            return
        }
        this._ComboPush("Target", "ClearItems", "")
        this._targetIconPaths := []
        if (loadProcesses && (this._matchMode == "进程名" || this._matchMode == "PID"))
            this._AddProcessTargets(this._matchMode == "PID")
        for reference in GetGuiVarReferences(this._matchMode == "PID" ? "pid" : "customText")
            this._ComboPush("Target", "AddItem", reference)
        this._ComboPush("Target", "Text", this._targets.Get(this._matchMode, ""))
    }

    _AddProcessTargets(byPid) {
        try processes := ProcessManage.Find("进程名", "")
        catch
            return
        groups := Map()
        groups.CaseSense := false
        for process in processes {
            value := byPid ? String(process.Pid) : process.Name
            if (value == "")
                continue
            if (!groups.Has(value)) {
                ; 路径只在新建分组时取一次：同名多实例不再重复 ProcessGetPath
                path := ProcessManage.Path(process.Pid)
                groups[value] := {Name: process.Name, Pid: process.Pid, Count: 1, Paths: path != "" ? [path] : []}
                continue
            }
            groups[value].Count += 1
        }
        values := ""
        for value in groups
            values .= value "`n"
        for value in StrSplit(Sort(RTrim(values, "`n"), byPid ? "N" : ""), "`n") {
            if (value == "")
                continue
            group := groups[value]
            detail := group.Count == 1 ? "PID " group.Pid : Format(GetLang("匹配进程数：{}"), group.Count)
            label := group.Name == "" ? detail : group.Name
            this._targetIconPaths.Push(group.Paths.Length ? group.Paths[1] : "")
            index := this._targetIconPaths.Length
            xaml := '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
                . ' TextSearch.Text="{}' this._EscapeXml(value) '">'
                . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="24"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . '<Image Name="TargetProcessIcon' index '" Width="16" Height="16" HorizontalAlignment="Left"/>'
                . '<StackPanel Grid.Column="1"><TextBlock Text="{}' this._EscapeXml(label) '" TextTrimming="CharacterEllipsis"/>'
            if (group.Name != "")
                xaml .= '<TextBlock Text="{}' this._EscapeXml(detail) '" Opacity="0.75" TextTrimming="CharacterEllipsis"/>'
            this._ComboPush("Target", "AddXamlItem", xaml '</StackPanel></Grid></ComboBoxItem>')
        }
    }

    _SetTargetIcons() {
        ui := this.ui
        if (!IsObject(ui) || !this._targetIconPaths.Length)
            return
        icons := Map()
        icons.CaseSense := false
        fallback := DllCall("user32\LoadIconW", "Ptr", 0, "Ptr", 32512, "Ptr")
        updates := []
        ; 等候窗口建好后同步传入 HICON，WPF 读取完即可释放提取的图标。
        try {
            for index, path in this._targetIconPaths {
                if (this.ui != ui)
                    return
                if (path != "" && !icons.Has(path)) {
                    icon := 0
                    DllCall("shell32\ExtractIconExW", "Str", path, "Int", 0, "Ptr", 0, "Ptr*", &icon, "UInt", 1, "UInt")
                    icons[path] := icon
                }
                icon := icons.Get(path, 0)
                if (!icon)
                    icon := fallback
                if (icon)
                    updates.Push({ControlName: "TargetProcessIcon" index, PropertyName: "Source", Value: "HICON:" icon})
            }
            if (this.ui == ui)
                ui.BatchUpdate(updates)
        } finally {
            for path, icon in icons
                if (icon)
                    DllCall("user32\DestroyIcon", "Ptr", icon)
        }
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        if (this.ui != ui)
            return
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "Preview"), this.Hwnd(), true)
        ; 开窗后再枚举进程/提图标，避免 ShowGui 卡住
        if (this._matchMode == "进程名" || this._matchMode == "PID") {
            this._batching := true
            try this._FillTargets(true)
            finally this._flushBatch()
            if (this.ui == ui)
                this._SetTargetIcons()
        }
        if (this.ui == ui)
            this._RefreshWindowPick()
    }

    _FitToContent() {
        if (IsObject(this.ui))
            try this.ui.Update("Window", "SizeToContent", "Height")
    }

    _OnActionChanged(*) {
        if (!this.Hwnd())
            return
        state := this.ui.Query("Action", "MatchBy")
        if (CurrentCommandChoice(state["Action"], ProcessManage.Actions) == "列出进程"
            && CurrentCommandChoice(state["MatchBy"], ProcessManage.MatchModes) == "PID") {
            this.ui.Update("MatchBy", "SelectedIndex", CurrentCommandChoiceIndex("进程名", ProcessManage.MatchModes))
            this._OnMatchByChanged()
        }
        ; 显隐结果行后按内容定高
        this._FitToContent()
    }

    _OnMatchByChanged(*) {
        if (!this.Hwnd())
            return
        state := this.ui.Query("MatchBy", "Target", "ProcessWindowBinding")
        if (state["MatchBy"] == "")
            return
        mode := CurrentCommandChoice(state["MatchBy"], ProcessManage.MatchModes)
        if (mode == this._matchMode)
            return
        this._StopWindowPick()
        this._targets[this._matchMode] := state[this._matchMode == "窗口绑定" ? "ProcessWindowBinding" : "Target"]
        this._matchMode := mode
        this._batching := true
        try this._FillTargets()
        finally this._flushBatch()
        if (mode == "进程名" || mode == "PID")
            this._SetTargetIcons()
        this._RefreshWindowPick()
        this._FitToContent()
    }

    _EditWindowBinding(*) {
        MyFrontInfoGui.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "ProcessWindowBinding"))
    }

    _RefreshWindowPick() {
        enabled := this._matchMode == "进程名" || this._matchMode == "PID"
        this.ui.Update("BtnCmdF1", "Visibility", enabled ? "Visible" : "Collapsed")
        if (enabled && !this._pickKeys.Length && this.Hwnd())
            this._pickKeys := WinHotkey.Register(["F1"], this._PickHoveredWindow.Bind(this), this.Hwnd(), true)
        else if (!enabled)
            this._ReleaseWindowPick()
    }

    _HoveredWindow() {
        MouseGetPos(, , &hwnd)
        return hwnd ? DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") : 0
    }

    _PickHoveredWindow(*) {
        if (!this.Hwnd() || !this._pickKeys.Length)
            return
        hwnd := this._HoveredWindow()
        this._StopWindowPick()
        if (!hwnd || hwnd == this.Hwnd())
            return
        try {
            value := this._matchMode == "PID" ? String(WinGetPID(hwnd)) : WinGetProcessName(hwnd)
            this.ui.Update("Target", "Text", value)
        } catch as e {
            try RMTLogDiag("进程管理", "读取进程信息失败: " e.Message)
            Toast.Info(GetLang("未找到目标窗口。"))
        }
    }

    _ToggleWindowPick(*) {
        if (this._picking) {
            this._StopWindowPick()
            return
        }
        if (!this._pickKeys.Length || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        if (!this.HasOwnProp("_pickClickWhen")) {
            this._pickClickWhen := (*) => this._picking && this._HoveredWindow() != this.Hwnd()
            this._pickCancelWhen := (*) => this._picking
        }
        this._picking := true
        try {
            this._BindWindowPickClicks("On")
            this.ui.Update("BtnCmdF1", "Background", "{DynamicResource ActionBg}")
            ToolTip(GetLang("请点击目标窗口，右键或 Esc 取消"), , , 20)
        } catch as e {
            try RMTLogDiag("进程管理", "启动窗口拾取失败: " e.Message)
            this._StopWindowPick()
        }
    }

    _BindWindowPickClicks(state) {
        try {
            HotIf(this._pickClickWhen)
            Hotkey("*LButton", this._PickHoveredWindow.Bind(this), state)
            HotIf(this._pickCancelWhen)
            Hotkey("*RButton", this._StopWindowPick.Bind(this), state)
            Hotkey("Escape", this._StopWindowPick.Bind(this), state)
        } finally HotIf()
    }

    _StopWindowPick(*) {
        if (!this._picking)
            return
        this._picking := false
        try this._BindWindowPickClicks("Off")
        ToolTip(, , , 20)
        if (IsObject(this.ui))
            try this.ui.Update("BtnCmdF1", "Background", "Transparent")
    }

    _ReleaseWindowPick() {
        this._StopWindowPick()
        WinHotkey.UnregisterAll(this._pickKeys)
        this._pickKeys := []
    }

    _CloseWindow() {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        this._ReleaseWindowPick()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    OnWindowClosing(state, ctrl, event) {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        this._ReleaseWindowPick()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    CheckIfValid() {
        try {
            controls := ["Action", "MatchBy", "Target", "ProcessWindowBinding", "PickMatch", "Remark"]
            controls.Push(ProcessManageGui.Outputs*)
            state := this.ui.Query(controls*)
            data := this._ReadOperation(state)
            ProcessManage.ValidateTarget(data, data.Target, true)

            fields := data.Action == "结束进程" ? [] : ProcessManage.OutputFields(data.Action)
            if (data.Action == "列出进程")
                fields.Push("ResultArray")
            saved := Map()
            for field in fields {
                if (field == "CountVar") {
                    ; 已配置的匹配数量变量继续写入。
                    data.CountVar := this.Data.CountVar
                    continue
                }
                name := Trim(state[field])
                if (name != "" && !this._AddOutput(data, field, name, saved))
                    return false
            }
            if (!saved.Count && data.CountVar == "" && data.ResultArray == "" && data.Action != "结束进程")
                throw ValueError(GetLang("请填写至少一个结果保存名称。"))
            this.Data := data
            this._remark := state["Remark"]
            return true
        } catch as e {
            RmtDialog.Info(e.Message, GetLang(ProcessManageGui.CmdKey), this.Hwnd())
            return false
        }
    }

    _ReadOperation(state) {
        data := ProcessManageData()
        data.SerialStr := this.SerialStr
        data.Action := CurrentCommandChoice(state["Action"], ProcessManage.Actions)
        data.MatchBy := CurrentCommandChoice(state["MatchBy"], ProcessManage.MatchModes)
        data.Target := Trim(state[data.MatchBy == "窗口绑定" ? "ProcessWindowBinding" : "Target"])
        data.PickMatch := data.Action == "进程信息" ? CurrentCommandChoice(state["PickMatch"], ProcessManage.MatchPicks) : InputField(this.Data, "PickMatch", "首个")
        return data
    }

    Preview(*) {
        owner := this.Hwnd()
        title := GetLang(ProcessManageGui.CmdKey)
        try {
            data := this._ReadOperation(this.ui.Query("Action", "MatchBy", "Target", "ProcessWindowBinding", "PickMatch"))
            title .= " · " GetLang(data.Action)
            resolve := (text) => GetReplaceVarText({Items: [{VariableMap: Map()}]}, 1, text, false)
            target := ProcessManage.ResolveTarget(data, resolve, (binding) => ResolveEditorBindWindow(this.WindowBindingContext, binding))
            if ((data.MatchBy == "进程名" || data.MatchBy == "PID") && RegExMatch(target, "\{([^{}]+)\}", &ref))
                throw ValueError(GetLang("当前环境不存在变量") " " ref[1])
            ProcessManage.ValidateTarget(data, target)
            if (data.Action == "结束进程") {
                action := GetLang("结束进程")
                if (RmtDialog.Choose(GetLang("目标") " " target "`n" action, title,
                    [GetLang("结束进程"), GetLang("取消")], owner) != 1)
                    return
            }
            result := ProcessManage.Execute(data, target, true)
            if (data.Action == "进程信息") {
                RmtDialog.InfoFields(this._PreviewFields(result), title, owner)
                return
            }
            message := this._PreviewMessage(data.Action, result)
        } catch as e {
            message := e.Message
        }
        RmtDialog.Info(message, title, owner)
    }

    _PreviewFields(result) {
        shown(value) => value == "" ? "—" : String(value)
        percent(value) => value == "" ? "—" : Format("{:.2f}%", value)
        fields := [
            [GetLang("是否存在"), String(result.ExistVar), GetLang("（1存在，0不存在）")],
            [GetLang("进程名"), shown(result.NameVar)],
            [GetLang("PID"), shown(result.PidVar)],
            [GetLang("程序路径"), shown(result.PathVar)],
            [GetLang("状态"), shown(result.StatusVar), GetLang("正常、无响应、阻塞、加载、挂起")],
            [[GetLang("启动时间"), shown(result.StartTimeVar)],
                [GetLang("运行时长"), result.UptimeVar == "" ? "—" : ProcessInfo.FormatUptime(result.UptimeVar)]],
            [[GetLang("CPU 占用"), percent(result.CpuVar)], [GetLang("GPU 占用"), percent(result.GpuVar)]]]
        if (result.ErrorVar != "")
            fields.Push([GetLang("错误信息"), result.ErrorVar])
        return fields
    }

    _PreviewMessage(action, result) {
        switch action {
            case "检测进程":
                message := GetLang("结果变量") " " result.ResultVar
            case "结束进程":
                message := Format(GetLang("已提交 {} 个结束请求。"), result.EndedCount)
            case "进程信息":
                message := ""
                for field in this._PreviewFields(result) {
                    line := field[1] is Array ? field[1][1] " " field[1][2] "    " field[2][1] " " field[2][2]
                        : field[1] " " field[2] (field.Length >= 3 ? "    " field[3] : "")
                    message .= (message == "" ? "" : "`n") line
                }
            case "列出进程":
                message := Format(GetLang("匹配进程数：{}"), result.ResultArray.Length)
                for pid in result.ResultArray
                    message .= "`nPID " pid
        }
        if (result.ErrorVar != "" && action != "进程信息")
            message .= "`n" Format(GetLang("错误信息：{}"), result.ErrorVar)
        return message
    }

    _AddOutput(data, field, name, saved) {
        if (field != "ResultArray")
            name := GetVarName(name)
        if (!CheckVarNameIfValid(name))
            return false
        if (field != "ResultArray") {
            if (saved.Has(name))
                throw ValueError(GetLang("结果变量名不能重复。"))
            saved[name] := true
        }
        data.%field% := name
        return true
    }

    SaveData() {
        ProcessManage.RegisterOutputs(this.Data)
        FormatCommandAutoRemark(this.Data, this._remark, this._autoRemark, GenerateCommandAutoRemark, true)
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return FormatCommandAutoRemark(this.Data, this._remark, this._autoRemark, GenerateCommandAutoRemark, false)
    }
}
