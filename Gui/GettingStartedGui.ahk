#Requires AutoHotkey v2.0

; 主窗实例建立后载入。未安装此模块时，宏页、帮助和编辑器沿用默认行为。
MyMainWin.listFactory := GettingStartedGui.List

; 引导只定位真实控件并观察当前配置。所有改动都走用户平时使用的新增、编辑和应用流程。
class GettingStartedGui {
    static current := ""
    static watching := false

    static ShouldOffer() {
        if (MainSoftData.IsReload || MainSoftData.IsMinStart || MySoftData.HasProp("StartupCmdArr"))
            return false
        table := GetTableByID("Normal")
        return table && !table.Items.Length && !MainSoftData.HasSaved && !CfgRead(SettingFile, SettingSection, "MacroGuideDismissed", false)
    }

    ; 只在首次交互启动且主窗已显示后询问。跳过和关闭弹窗均保留帮助页入口。
    static Offer(ui) {
        if (MyMainWin.closed || MyMainWin.ui != ui || this.current || !this.ShouldOffer())
            return
        if (ui.HasOwnProp("_showMainTick")) {
            SetTimer(ObjBindMethod(this, "Offer", ui), -75)
            return
        }
        if (!MainWinHwndReady() || !DllCall("user32\IsWindowVisible", "Ptr", ui.wpfHwnd) || XamlWin._IsCloaked(ui.wpfHwnd))
            return
        choice := RmtDialog.Choose(Format(GetLang("创建首个宏。稍后可从「{1}」进入。"), GetLang("帮助")),
            GetLang("要开始新手引导吗？"), [GetLang("开始引导"), GetLang("跳过")], ui.wpfHwnd, 0, 1)
        this.RememberChoice()
        if (choice == 1 && !MyMainWin.closed && MyMainWin.ui == ui)
            this.Start()
    }

    static RememberChoice() {
        if !CfgRead(SettingFile, SettingSection, "MacroGuideDismissed", false) {
            CfgWrite(true, SettingFile, SettingSection, "MacroGuideDismissed")
            Cfg_FlushFile(SettingFile)
        }
    }

    #Include GettingStarted\MainView.ahk
    #Include GettingStarted\EditorView.ahk

    static Start(*) {
        table := GetTableByID("Normal")
        if (!table || MyMainWin.closed)
            return
        if !this.watching {
            MyHotReloadBus.Subscribe(ObjBindMethod(this, "ConfigChanged"))
            this.watching := true
        }
        if !this.Active() {
            g := this.current := GettingStartedGui()
            g.ui := MyMainWin.ui
            g.table := table
            g.list := MyMainWin._vl
            g.MountMain()
            g.SetMainShortcuts(false)
            g.watch := ObjBindMethod(this, "Watch")
            SetTimer(g.watch, 100)
            this.RememberChoice()
        }
        MainSoftData.TabCtrl.Value := table.Index
        this.current.SetSideVisible(false)
        this.current.Render(true)
    }

    static Reset() {
        g := this.current
        if !g
            return
        this.current := ""
        SetTimer(g.watch, 0)
        g.SetMainShortcuts(true)
        if (graph := g.WindowHost("graph"))
            graph.ui.Update("Window", "Spotlight", "")
        ; 先取消未确认的选键，再走编辑器本身的关窗流程，保留已经添加的指令草稿。
        for role in ["picker", "editor"]
            if (host := g.WindowHost(role))
                host.OnCancelClick("", "", "")
        g.windows.Clear()
    }

    static Dismiss(*) {
        g := this.current
        this.Reset()
        if (g && !MyMainWin.closed && g.ui == MyMainWin.ui)
            g.DismissGuideBar()
    }

    static Active() {
        g := this.current
        if (g && (MyMainWin.closed || MyMainWin.ui != g.ui))
            this.Reset()
        else if (g && g.table != GetTableByID("Normal"))
            this.Dismiss()
        return this.current
    }

    ; 热重载可能来自其他修改。只有本条草稿已被应用且写入成功才进入测试。
    static ConfigChanged(t, i) {
        if !(g := this.Active()) || (t && t != g.table.Index)
            return
        if (!t && g.stage == "Save" && g.Index() && !g.table.HasOwnProp("_pendingMacroSave")
            && !ItemMacroEditors.drafts.Has(g.item) && !IsEmptyMacroStr(g.item.Macro))
            g.applied := {key:g.item.TK, macro:g.item.Macro}
        g.Render()
    }

    ; 暂停、休眠和未应用的编辑器草稿不发送配置通知。只比较内存状态，变化时才更新界面。
    static Watch() {
        if !(g := this.Active())
            return
        state := MainSoftData.IsSuspend "|" MainSoftData.IsPause "|" MyMainWin._SelectedMacroGroup()
        if (g.state != state) {
            g.state := state
            g.Render()
        }
        if g.windows.Has("graph") && !g.WindowHost("graph") {
            if (editor := g.CurrentEditor()) && editor is MacroEditGui && !editor._itemOpening {
                g.windows.Delete("graph")
                g.BindEditor(editor)
            }
        }
        if g.windows.Has("editor") && !g.WindowHost("editor") {
            g.windows.Delete("editor")
            if (picker := g.WindowHost("picker"))
                picker.OnCancelClick("", "", "")
            g.Render()
        }
    }

    ; 沿用列表宿主的事件分发。只在当前宏页引导时过滤点击和拖放。
    class List extends VirtualListHost {
        __New(ui) {
            super.__New(ui)
            GettingStartedGui.BindMain(ui)
        }

        _OnVLClick(t, state, ctrl, event) {
            if GettingStartedGui.current {
                parts := StrSplit(state["VL_CLICK"], US)
                if (parts.Length < 2 || !GettingStartedGui.RouteList(MySoftData.TableInfo[t], parts[1], parts[2]))
                    return
            }
            super._OnVLClick(t, state, ctrl, event)
        }

        _OnVLDrop(t, state, ctrl, event) {
            if !GettingStartedGui.current || GettingStartedGui.RouteList(MySoftData.TableInfo[t], "", "Drop")
                super._OnVLDrop(t, state, ctrl, event)
        }

        UpdateColor(t, i) {
            g := GettingStartedGui.current
            if (g && g.stage == "Test" && g.table.Index == t && g.table.Items.Has(i) && g.table.Items[i] == g.item)
                try g.ObserveRun()
            super.UpdateColor(t, i)
        }
    }

    ; 提示卡和列表走同一个操作入口，双击、右键和拖放也不能绕过当前步骤。
    static RouteList(table, id, action) {
        g := this.Active()
        if (!g || g.table != table || g.stage == "Check" || g.stage == "Custom")
            return true
        if (action == "Drop" || !RegExMatch(id, "^([AFR])\d+_(\d+)$", &m))
            return false
        i := Integer(m[2])
        if (m[1] == "A")
            return g.stage == "Module" && action == "AddFold"
        if (m[1] == "F" && g.stage == "Add" && action == "FoldAddMacro" && table.Folds.Has(i) && g.Usable(table.Folds[i]))
            g.Add(i)
        if (m[1] == "R" && i && i == g.Index()
            && ((g.stage == "Key" && (action == "TKBtnKeyboard" || action == "TKBtn")) || (g.stage == "Edit" && action == "Edit")))
            g.list._DeferDialog(action, ObjBindMethod(g, "OpenStep", g.stage))
        return false
    }

    Add(foldIndex) {
        if (this.item || this.busy)
            return
        this.busy := true
        try {
            idx := GetFoldAddItemIndex(this.table, foldIndex)
            count := this.table.Items.Length
            OnItemAddMacroBtnClick(this.table, foldIndex)
            if (this.table.Items.Length == count + 1 && this.table.Items[idx].FoldID == this.table.Folds[foldIndex].ID)
                this.item := this.table.Items[idx]
            this.Render(true)
        } finally this.busy := false
    }

    OpenStep(stage) {
        if (GettingStartedGui.Active() != this || stage != this.stage || this.busy || !this.Index() || this.FocusPicker())
            return
        this.busy := true
        try {
            if (stage == "Key") {
                OnItemEditTriggerKey(this.table, this.Index(), "keyboard")
                this.BindPicker(MyTriggerKeyGui, true)
            } else if (stage == "Edit") {
                OnItemEditMacro(this.table, this.Index())
                if (editor := this.CurrentEditor())
                    this.BindEditor(editor)
            }
        } finally this.busy := false
    }

    static Action(*) {
        if !(g := this.Active())
            return
        ; 只接受当前步骤的操作。行被删除或配置改变时先重新定位。
        stage := g.stage
        g.Render(true)
        if (stage != g.stage)
            return
        switch stage {
            case "Module": OnItemAddFoldBtnClick(g.table, g.table.Folds.Length)
            case "Add": g.Add(g.foldIndex)
            case "Key", "Edit": g.OpenStep(stage)
            case "Paused":
                if MainSoftData.IsSuspend
                    OnSuspendHotkey()
                else if MainSoftData.IsPause
                    OnPauseHotKey(g.ui)
            case "Done": this.Dismiss()
        }
    }

    static DisableMacro(*) {
        if !(g := this.Active()) || g.stage != "Done" || !(i := g.Index())
            return
        if !g.item.Forbid
            OnItemForbidToggle(g.table, i)
        this.Dismiss()
    }

    state := ""
    busy := false
    windows := Map()
    pausedKeys := Map()
    item := ""
    applied := ""
    stage := ""
    row := 0
    expected := ""
    triggeredAt := 0

    Index() {
        if !this.item
            return 0
        index := GetItemIndexInTable(this.table, this.item.ID)
        return index && this.table.Items[index] == this.item ? index : 0
    }

    Usable(fold) {
        return GetFoldKind(fold, this.table) == "Trigger" && !fold.ForbidState && fold.FrontInfo == ""
            && MyMainWin._MacroGroupMatches(this.table.Index, fold)
    }

    BindingFor(key, slot) {
        bindings := slot ? MySoftData.KbTriggerKeyMap : MySoftData.TriggerKeyMap
        return bindings.Get(slot ? slot ":" key : key, "")
    }

    ; 仅检查 RMT 的绑定，不注册或试按快捷键。同一条宏重新打开时排除自身。
    KeyInUse(tk) {
        key := StrLower(LTrim(ParseTriggerKeySlot(tk, &slot), "~"))
        for shortcut in [MainSoftData.SuspendHotkey, MainSoftData.PauseHotkey, MainSoftData.KillMacroHotkey,
            MainSoftData.ToolCheckHotKey, MainSoftData.ToolRecordMacroHotKey, MainSoftData.GlobalSearchHotkey] {
            if (key = LTrim(shortcut, "~"))
                return true
        }
        for def in ToolShortcutDefs() {
            if (key = LTrim(MainSoftData.%def.f%, "~"))
                return true
        }
        data := this.BindingFor(key, slot)
        if !data
            return false
        for group in [data.OriDownArr, data.OriLoosenArr, data.OriLoosenStopArr, data.OriTogArr, data.OriHoldArr, data.OriDblClickArr] {
            for info in group {
                if (info.targetKind != "条目宏" || info.GetItem() != this.item)
                    return true
            }
        }
        return false
    }

    SuggestKey() {
        for key in ["F8", "F9", "F6", "F7", "F4", "F12", "F2", "F3", "F5", "F10", "F11"] {
            if !this.KeyInUse(key)
                return key
        }
        return ""
    }

    OutputKey() {
        trigger := LTrim(ParseTriggerKeySlot(this.item.TK), "~")
        loop 26 {
            letter := Chr(64 + A_Index)
            if (trigger != letter && !this.KeyInUse(letter))
                return letter
        }
        return ""
    }

    Render(locate := false) {
        i := this.Index()
        if (!i) {
            this.item := "", this.applied := "", this.row := 0
            for f, fold in this.table.Folds {
                if this.Usable(fold) {
                    this.foldIndex := f
                    return this.ShowStep("Add", 1, GetLang("新增宏"),
                        Format(GetLang("点「{1}」模块右侧高亮的小加号，添加一行。底部大加号用于新增模块。"), GetLang("触发宏")), GetLang("新增宏"))
                }
            }
            return this.ShowStep("Module", 1, GetLang("新增模块"),
                Format(GetLang("当前分组没有可用的全局触发模块。点底部大加号，新建「{1}」模块。"), GetLang("触发宏")), GetLang("新增模块"))
        }
        item := this.item
        if (locate || this.row != i)
            MyMainWin.SelectSideTreeItem(this.table.Index, i, false)
        this.row := i
        f := GetFoldIndexInTable(this.table, item.FoldID)
        if (!f || !this.Usable(this.table.Folds[f]) || item.Forbid || GetMacroTriggerSource(this.table, item) != "Keyboard")
            return this.ShowStep("Check", 2, GetLang("选择触发键"),
                Format(GetLang("请回到新建宏所在的分组，启用宏和全局触发模块，将触发来源选为「{1}」。"), GetLang("键鼠")))
        if (this.applied && (this.applied.key != item.TK || this.applied.macro != item.Macro || ItemMacroEditors.drafts.Has(item)))
            this.applied := ""
        key := FormatHotkeyDisplay(item.TK)
        if (item.TK == "" || this.KeyInUse(item.TK)) {
            suggested := this.SuggestKey()
            if !suggested
                return this.NoExampleKey(2)
            hint := item.TK == "" ? Format(GetLang("点新行的键盘图标，选择高亮的 {1}。"), suggested)
                : Format(GetLang("快捷键 {1} 已被占用。点触发键，改选高亮的 {2}。"), key, suggested)
            return this.ShowStep("Key", 2, GetLang("选择触发键"), hint, GetLang("触发键"))
        }
        if IsEmptyMacroStr(ItemMacroEditors.Text(item)) {
            if !this.OutputKey()
                return this.NoExampleKey(3)
            return this.ShowStep("Edit", 3, GetLang("编辑宏"),
                Format(GetLang("已选 {1}。点高亮的「{2}」，添加一条「{3}」指令。"), key, GetLang("编辑宏"), GetLang("按键")), GetLang("编辑宏"))
        }
        if !this.applied
            return this.ShowStep("Save", 4, GetLang("应用并保存"),
                Format(GetLang("触发键为 {1}。检查这条宏，点击左下角「{2}」，同时保存其他待应用的修改。"), key, GetLang("应用并保存")))
        expected := this.ExpectedText()
        if (expected == "")
            return this.ShowStep("Custom", 5, GetLang("配置已保存"),
                Format(GetLang("请先核对自定义动作和目标窗口。关闭引导后，可点击「{1}」停止运行。"), GetLang("终止")))
        if (this.stage == "Done" && this.expected == expected)
            return
        if (MainSoftData.IsSuspend || MainSoftData.IsPause) {
            resume := MainSoftData.IsSuspend ? GetLang("唤醒") : GetLang("继续")
            return this.ShowStep("Paused", 5, GetLang("按键测试"), Format(GetLang("宏暂时无法运行。点击「{1}」恢复所有宏后，再进行测试。"), resume), resume)
        }
        this.expected := expected
        this.ShowStep("Test", 5, GetLang("按键测试"),
            Format(GetLang("点击下方测试框，按一次 {1}，应看到 {2}。请勿在其他窗口试按。"), key, expected))
    }

    NoExampleKey(step) {
        this.ShowStep("Check", step, GetLang("新手引导"), GetLang("没有可用的示例按键。请结束引导，手动选择不冲突的按键。"))
    }

    ; 测试框只引导运行简单的字母或数字点击，不自动执行用户自定义的命令。
    ExpectedText() {
        m := this.item
        if (m.TriggerType != 1 || m.LoopCount != 1 || m.PreMacro != "" || m.PostMacro != "" || m.StopMacro != ""
            || (m.BindWindow != "" && m.BindWindow != "{模块窗口绑定}")
            || !RegExMatch(m.Macro, "i)^按键_([a-z0-9])_点击_\d+(?:_([1-9]|10)(?:_\d+)?)?$", &match))
            return ""
        if (LTrim(ParseTriggerKeySlot(m.TK), "~") = match[1] || this.KeyInUse(match[1]))
            return ""
        result := ""
        loop (match[2] == "" ? 1 : Integer(match[2]))
            result .= match[1]
        return result
    }

    ShowStep(stage, step, title, hint, action := "") {
        changed := this.stage != stage
        this.stage := stage
        showTest := stage == "Test" || stage == "Done"
        updates := [
            {ControlName:"Window", PropertyName:"Spotlight", Value:this.Target(stage)},
            {ControlName:"GuideBar", PropertyName:"Tag", Value:"Guide" stage},
            {ControlName:"GuideProgress", PropertyName:"Text", Value:step " / 5"},
            {ControlName:"GuideTitle", PropertyName:"Text", Value:title},
            {ControlName:"GuideHint", PropertyName:"Text", Value:hint},
            {ControlName:"GuideDismiss", PropertyName:"Visibility", Value:stage == "Done" ? "Collapsed" : "Visible"},
            {ControlName:"GuideDismiss", PropertyName:"Content", Value:stage == "Custom" ? GetLang("关闭") : GetLang("结束引导")},
            {ControlName:"GuideDisable", PropertyName:"Visibility", Value:stage == "Done" ? "Visible" : "Collapsed"},
            {ControlName:"GuideAction", PropertyName:"Content", Value:action},
            {ControlName:"GuideAction", PropertyName:"Visibility", Value:action != "" ? "Visible" : "Collapsed"},
            {ControlName:"GuideTestRow", PropertyName:"Visibility", Value:showTest ? "Visible" : "Collapsed"},
            {ControlName:"GuideClear", PropertyName:"Visibility", Value:stage == "Test" ? "Visible" : "Collapsed"},
            {ControlName:"GuideTest", PropertyName:"IsReadOnly", Value:stage == "Done" ? "True" : "False"}
        ]
        if (stage == "Test" && changed) {
            this.triggeredAt := 0
            updates.Push({ControlName:"GuideTest", PropertyName:"Text", Value:""})
            updates.Push({ControlName:"GuideTest", PropertyName:"Focus", Value:"True"})
        }
        this.ui.BatchUpdate(updates)
    }

    static ClearTest(*) {
        if !(g := this.Active()) || g.stage != "Test"
            return
        g.triggeredAt := 0
        g.ui.Update("GuideTest", "Text", "")
        g.ui.Update("GuideTest", "Focus", "True")
    }

    ; 列表会同步收到本行的运行和结束状态。只认已按下且绑定到本行的触发键。
    ObserveRun() {
        switch this.item.ColorState {
            case 1:
                key := StrLower(LTrim(ParseTriggerKeySlot(this.item.TK, &slot), "~"))
                binding := this.BindingFor(key, slot)
                if !binding || !binding.DblClickKeyDown
                    return
                for info in binding.DownArr {
                    if (info.targetKind == "条目宏" && info.GetItem() == this.item) {
                        this.triggeredAt := A_TickCount
                        break
                    }
                }
            case 3:
                this.triggeredAt := 0
        }
        if this.triggeredAt
            SetTimer(ObjBindMethod(GettingStartedGui, "CheckResult"), -1)
    }

    static CheckResult(*) {
        g := this.Active()
        if (!g || g.stage != "Test" || !g.triggeredAt || A_TickCount - g.triggeredAt > 10000 || !g.Index())
            return
        if (g.ui.Query("GuideTest>IsKeyboardFocused") != "True") {
            g.triggeredAt := 0
            return
        }
        if (g.item.ColorState != 0 || g.ui.Query("GuideTest>Text") != g.expected)
            return
        g.ShowStep("Done", 5, GetLang("引导完成"),
            Format(GetLang("按下 {1} 后已输入 {2}。选择「{3}」可保留宏并停用快捷键。"),
                FormatHotkeyDisplay(g.item.TK), g.expected, GetLang("禁用此宏")), GetLang("保持启用"))
    }
}
