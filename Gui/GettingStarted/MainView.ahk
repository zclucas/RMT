    ; 帮助页只保留重开入口。其余内容全部挂在当前窗口的 AdornerLayer 上。
    static BindMain(ui) {
        this.Reset()
        button := this.Element("Button").Name("GuideHelp").Content(GetLang("新手引导"))
            .HorizontalAlignment("Right").Margin("0,2,0,8").Padding("14,4").Cursor("Hand")
            .InjectResources(XamlFluentPrimaryButtonStyle())
        ui.Update("Panel_" GetTableIndexByID("Help"), "AddXamlItem", button.ToString())
        ui.OnEvent("GuideHelp", "Click", ObjBindMethod(this, "Start"))
        ui.OnEvent("Window", "Closing", ObjBindMethod(this, "MainClosed", ui.id))
        WaitMainWinReady(ObjBindMethod(this, "Ready", ui))
    }

    static Ready(ui) {
        if (MyMainWin.closed || MyMainWin.ui != ui)
            return
        ui.BindEventBatched("GuideHelp", "Click")
        if this.ShouldOffer()
            SetTimer(ObjBindMethod(this, "Offer", ui), -1)
    }

    static MainClosed(id, *) {
        if (this.current && this.current.ui.id == id)
            this.Reset()
    }

    static Element(tag) {
        return XAML_Generator(tag).SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
    }

    static Card(name, width) {
        card := this.Element("Border").Name(name).MaxWidth(width).Padding("16,13")
            .Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}")
            .BorderThickness(1).CornerRadius(10).TextElement_FontSize(XAMLHost.FontSize())
        card.Add("Border.Effect").Add("DropShadowEffect").BlurRadius(20).ShadowDepth(4).Opacity("0.28")
        return card
    }

    static Badge(row, name, text) {
        row.Add("Border").Background("{DynamicResource ActionBg}").CornerRadius(5)
            .VerticalAlignment("Center").Padding("10,3").Margin("0,0,10,0")
            .Add("TextBlock").Name(name).Text(text).Foreground("{DynamicResource ActionText}")
            .FontWeight("SemiBold").HorizontalAlignment("Center")
    }

    static ExitButton(row, name, text) {
        row.Add("Button").Name(name).Content(text).Padding("12,3").MinHeight(30).Cursor("Hand")
            .VerticalAlignment("Center").InjectResources(XamlFluentButtonStyle())
    }

    MountMain() {
        ui := this.ui
        bar := GettingStartedGui.Card("GuideBar", 400).Width(400)
        row := bar.Add("StackPanel")
        head := row.Add("Grid").Cols("Auto", "*")
        GettingStartedGui.Badge(head, "GuideProgress", "1 / 5")
        head.Add("TextBlock").Name("GuideTitle").Grid_Column(1).VerticalAlignment("Center")
            .FontWeight("SemiBold").TextWrapping("Wrap").Foreground("{DynamicResource TextMain}")
        row.Add("TextBlock").Name("GuideHint").Margin("0,10,0,0").TextWrapping("Wrap")
            .Foreground("{DynamicResource TextMain}").SetProp("AutomationProperties.LiveSetting", "Polite")
        test := row.Add("DockPanel").Name("GuideTestRow").Visibility("Collapsed").Margin("0,12,0,0")
        test.Add("Button").Name("GuideClear").DockPanel_Dock("Right").Content(GetLang("清空"))
            .Margin("8,0,0,0").Padding("12,3").Cursor("Hand").InjectResources(XamlFluentButtonStyle())
        test.Add("TextBox").Name("GuideTest").Style("{StaticResource RmtSingleLineTextBox}").MinHeight(32).MaxLength(64)
            .SetProp("InputMethod.IsInputMethodEnabled", "False").SetProp("AutomationProperties.Name", GetLang("按键测试"))
        buttons := row.Add("WrapPanel").HorizontalAlignment("Right").Margin("0,14,0,0")
        GettingStartedGui.ExitButton(buttons, "GuideDismiss", GetLang("结束引导"))
        GettingStartedGui.ExitButton(buttons, "GuideDisable", GetLang("禁用此宏"))
        buttons.Add("Button").Name("GuideAction").Margin("8,0,0,0").MinHeight(30).Padding("12,3")
            .VerticalAlignment("Center").Cursor("Hand").InjectResources(XamlFluentPrimaryButtonStyle())
        try ui.Update("Window", "Spotlight", "-|" bar.ToString())
        finally bar.ReleaseTree()
        for name, method in Map("GuideAction","Action", "GuideDismiss","Dismiss", "GuideDisable","DisableMacro",
            "GuideClear","ClearTest", "GuideTest","CheckResult")
            ui.OnEvent(name, name == "GuideTest" ? "TextChanged" : "Click", ObjBindMethod(GettingStartedGui, method))
    }

    Target(stage) {
        t := this.table.Index
        list := "TabGrid_" t ":"
        switch stage {
            case "Module": return list "A" t "_0:AddFold"
            case "Add": return list "F" t "_" this.foldIndex ":FoldAddMacro"
            case "Key": return list "R" t "_" this.row ":TKBtn"
            case "Edit": return list "R" t "_" this.row ":Edit"
            case "Save": return "BtnSave"
        }
        return "-"
    }

    ; 这些窗口级快捷键由 AHK 在 WPF 之前处理。只暂停主窗的前台快捷键，保留全局应急键。
    SetMainShortcuts(enabled) {
        title := "ahk_id " this.ui.wpfHwnd
        HotIfWinActive(title)
        try {
            for token, entry in WinHotkey._ahkHkEntries {
                if (entry.winTitle != title || IsObject(entry.condition))
                    continue
                if !enabled {
                    Hotkey(entry.key, "Off")
                    this.pausedKeys[token] := entry
                } else if (this.pausedKeys.Get(token, "") == entry)
                    Hotkey(entry.key, "On")
            }
        } finally HotIf()
    }

    ; 仅改变这一页的可见性，原侧栏开关、动画状态和用户偏好保持不变。
    SetSideVisible(visible) {
        t := this.table.Index
        if MyMainWin.aiAssistOpen && MyMainWin._aiPanels.Has(t)
            this.ui.Update("AiWrap_" t, "Visibility", visible ? "Visible" : "Collapsed")
    }

    DismissGuideBar() {
        this.SetSideVisible(true)
        this.ui.Update("Window", "Spotlight", "")
        for name in ["GuideAction", "GuideDismiss", "GuideDisable", "GuideClear", "GuideTest"]
            if this.ui.events.Has(name)
                this.ui.events.Delete(name)
    }
