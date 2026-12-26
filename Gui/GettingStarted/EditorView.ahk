    CurrentEditor() {
        return ItemMacroEditors.windows.Get(this.table.ID "|" this.item.ID, "")
    }

    ; 每个编辑器保留自身的布局、原有确认和取消逻辑。覆盖层随本次窗口销毁。
    WindowHost(role) {
        w := this.windows.Get(role, "")
        return w && IsObject(w.host.ui) && w.host.ui.id == w.id
            && (role == "graph" || !w.host._closed) ? w.host : ""
    }

    FocusPicker() {
        if !(picker := this.WindowHost("picker"))
            return false
        if (hwnd := picker.Hwnd())
            try WinActivate("ahk_id " hwnd)
        return true
    }

    ShowTip(host, role, target, text, badge) {
        ui := host.ui
        this.windows[role] := {host:host, id:ui.id}
        tip := GettingStartedGui.Card("GuideTip", 348)
        row := tip.Add("StackPanel")
        top := row.Add("DockPanel").LastChildFill("False")
        GettingStartedGui.Badge(top, "GuideBadge", badge)
        GettingStartedGui.ExitButton(top, "GuideExit", GetLang("结束引导"))
        top.Children()[-1].DockPanel_Dock("Right")
        row.Add("TextBlock").Name("GuideTipText").Margin("0,10,0,0").Text(text).TextWrapping("Wrap")
            .Foreground("{DynamicResource TextMain}").SetProp("AutomationProperties.LiveSetting", "Polite")
        try ui.Update("Window", "Spotlight", target "|" tip.ToString())
        finally tip.ReleaseTree()
        ui.OnEvent("GuideExit", "Click", ObjBindMethod(GettingStartedGui, "ExitWindow", role, ui.id))
    }

    static ExitWindow(role, id, *) {
        g := this.current
        if (g && (host := g.WindowHost(role)) && host.ui.id == id)
            this.Dismiss()
    }

    static UpdateTip(ui, target, text, badge) {
        ui.BatchUpdate([
            {ControlName:"Window", PropertyName:"Spotlight", Value:target},
            {ControlName:"GuideBadge", PropertyName:"Text", Value:badge},
            {ControlName:"GuideTipText", PropertyName:"Text", Value:text}
        ])
    }

    BindEditor(editor) {
        if !IsObject(editor.ui) || this.WindowHost("editor") || this.WindowHost("graph")
            return
        if (editor is MacroGraphGui) {
            this.ShowTip(editor, "graph", "MG_BtnToTree", GetLang("逻辑树"), "3 / 5")
            return
        }
        MacroDebugHotkeys.Detach(editor)
        ui := editor.ui
        favorite := editor._favOpen && editor._favSet.Has("按键")
        this.commandButton := favorite ? "CmdBtnFav_KeyGui" : "CmdBtn_KeyGui"
        if !favorite {
            for idx, cat in editor.CmdCategory {
                for name in cat.cmds {
                    if name == "按键" {
                        ui.Update("CatPanel_" idx, "Visibility", "Visible")
                        ui.Update("CatArrow_" idx, "Text", Chr(0xE70D))
                    }
                }
            }
        }
        ; 当前指令入口只保留点击，不允许拖拽、收藏或重复插入。
        ui.events.Delete(this.commandButton)
        ui.OnEvent(this.commandButton, "Click", ObjBindMethod(GettingStartedGui, "OpenCommand", ui.id))
        this.ShowTip(editor, "editor", this.commandButton,
            Format(GetLang("点击左侧高亮的「{1}」，设置快捷键触发后要执行的动作。"), GetLang("按键")), "3 / 5")
    }

    static OpenCommand(id, *) {
        g := this.Active()
        if (!g || g.busy || !(editor := g.WindowHost("editor")) || editor.ui.id != id || g.commandButton == "" || g.FocusPicker())
            return
        g.busy := true
        try {
            editor.OnOpenSubGui(editor.KeyGui)
            for picker in editor.GetSubGuiInstances(editor.KeyGui) {
                if !picker._closed && IsObject(picker.ui) && !picker.TrackPicker {
                    g.BindPicker(picker, false)
                    break
                }
            }
        } finally g.busy := false
    }

    BindPicker(host, trigger) {
        if (this.WindowHost("picker") || host._closed || !IsObject(host.ui))
            return
        ui := host.ui
        this.triggerPicker := trigger
        this.phase := "Key"
        this.key := trigger ? this.SuggestKey() : StrLower(this.OutputKey())
        this.keyButton := host.ConMap[this.key]
        if trigger && this.item.TK != "" {
            host.ClearCheckedArr()
            host.Init("")
            host.Refresh()
        }
        if !trigger
            host.ToggleFunc(false)
        ; 首帧可能异步送达。只撤销该实例的选键钩子，不注册全局热键。
        hint := trigger ? GetLang("点击高亮的 {1}，把它设为触发键。") : GetLang("点击高亮的 {1}，让宏按下这个键。")
        this.ShowTip(host, "picker", this.keyButton, Format(hint, StrUpper(this.key)), StrUpper(this.key))
        for key, name in host.ConMap
            if ui.events.Has(name)
                ui.events.Delete(name)
        pick := ObjBindMethod(GettingStartedGui, "Pick", ui.id, this.key)
        ui.OnEvent(this.keyButton, "Click", pick)
        ui.OnEvent("Window", "PreviewKeyDown:" StrUpper(this.key), pick)
        ui.events.Delete("BtnOk")
        ui.OnEvent("BtnOk", "Click", ObjBindMethod(GettingStartedGui, "Confirm", ui.id))
        if !trigger
            ui.OnEvent("KeyCountCon", "TextChanged", ObjBindMethod(GettingStartedGui, "CountChanged", ui.id))
        this.PickerReady(ui.id)
    }

    PickerReady(id) {
        if (GettingStartedGui.current != this || !(host := this.WindowHost("picker")) || host.ui.id != id)
            return
        ui := host.ui
        if (!ui.wpfHwnd || !ui.HasOwnProp("_pendingLoadedCallbacks") || ui._pendingLoadedCallbacks) {
            SetTimer(ObjBindMethod(this, "PickerReady", id), -15)
            return
        }
        KeyPickerHook.Detach(host)
        if !this.triggerPicker {
            WinHotkey.UnregisterAll(host._playHotkeys)
            host._playHotkeys := []
            ui.BindEventBatched("KeyCountCon", "TextChanged")
        }
        ui.BindEventBatched("GuideExit", "Click")
        ui.BindEventBatched("Window", "PreviewKeyDown:" StrUpper(this.key))
        if this.phase == "Key"
            ui.Update(this.keyButton, "Focus", "True")
    }

    static Pick(id, key, *) {
        g := this.Active()
        if (!g || !(picker := g.WindowHost("picker")) || picker.ui.id != id || g.phase != "Key" || g.key != key)
            return
        g.phase := "Picked"
        picker.OnCheckedKey(key)
        if (picker.GetTriggerKey() != g.key) {
            g.phase := "Key"
            return
        }
        if g.triggerPicker {
            g.phase := "Confirm"
            this.UpdateTip(picker.ui, "BtnOk", Format(GetLang("已选 {1}，点击「{2}」确认触发键。"), g.key, GetLang("确定")), "✓")
        } else
            this.CountChanged(id)
    }

    static CountChanged(id, *) {
        g := this.Active()
        if (!g || g.triggerPicker || g.phase == "Key" || !(picker := g.WindowHost("picker")) || picker.ui.id != id)
            return
        ui := picker.ui
        ready := ui.Query("KeyCountCon") == "3"
        phase := ready ? "Confirm" : "Count"
        if (phase == g.phase)
            return
        g.phase := phase
        if ready {
            this.UpdateTip(ui, "BtnOk", Format(GetLang("将连续按下 {1} 三次。点击「{2}」添加指令。"), StrUpper(g.key), GetLang("确定")), "✓")
            return
        }
        this.UpdateTip(ui, "KeyCountCon", Format(GetLang("在「{1}」中输入 3。"), GetLang("点击次数")), "3")
        ; 点击事件会合并更新。等输入框真正启用后再移入焦点，且不能抢回已切走的窗口。
        SetTimer(ObjBindMethod(this, "FocusCount", id), -1)
    }

    static FocusCount(id) {
        g := this.Active()
        if (!g || g.phase != "Count" || !(picker := g.WindowHost("picker")) || picker.ui.id != id
            || !WinActive("ahk_id " picker.Hwnd()))
            return
        ui := picker.ui
        ui.Update("KeyCountCon", "Focus", "True")
        ui.Update("KeyCountCon", "SelectionStart", "0")
        ui.Update("KeyCountCon", "SelectionLength", StrLen(ui.Query("KeyCountCon")))
    }

    static Confirm(id, *) {
        g := this.Active()
        if (!g || !(picker := g.WindowHost("picker")) || picker.ui.id != id || g.phase != "Confirm" || picker.GetTriggerKey() != g.key)
            return
        if !g.triggerPicker && (picker._targetWindow || picker._KeyTypeIndex() != "点击" || picker.ui.Query("KeyCountCon") != "3")
            return
        picker.OnSureBtnClick("", "BtnOk", "Click")
        if (g.triggerPicker || !picker._closed || !(editor := g.WindowHost("editor")) || IsEmptyMacroStr(editor.GetMacroStr()))
            return
        g.commandButton := ""
        this.UpdateTip(editor.ui, "BtnClosePanel",
            Format(GetLang("检查刚加入的指令，点右上角 × 返回宏页，再点「{1}」。"), GetLang("应用并保存")), "3 / 5")
    }
