#Requires AutoHotkey v2.0

; 首次启动只在用户明确选择「同意」时继续。
class AgreementGui {
    static ShowAndWait() {
        ui := this._Build()
        choice := ""
        pick := (state, control, *) => (choice == "" ? (choice := control) : "")
        ui.OnEvent("BtnAgree", "Click", pick)
        ui.OnEvent("BtnDisagree", "Click", pick)
        ui.OnEvent("Window", "Closing", pick)

        ; 第一扇窗需等待 WPF 冷启动。超时也请求关闭，避免迟到的窗口留在桌面上。
        if (!XamlWin.OpenDialog(ui, "", 15000)) {
            try ui.Update("Window", "Close", "")
            try RMTLogSys(RMT_LV_ERROR, "Startup", "免责声明窗口创建失败：引擎未在 15 秒内回传窗口句柄")
            try FlushRMTLogAsync()
            RmtDialog.Info("免责声明窗口未能显示，RMT 无法继续启动。`n`n"
                . "如果这是本机第一次运行，重启 RMT 再试一次（首次启动要初始化界面引擎，会比较慢）；`n"
                . "仍然不行的话，请把 " RmtPaths.App("Log") " 目录整个发给开发者。", "RMT 启动失败")
            return false
        }

        ; 关闭钮由 WPF 直接关窗。即使关闭通知丢失，也不会再等待已经销毁的窗口。
        hwnd := ui.wpfHwnd
        while (choice == "" && ui.wpfHwnd && DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
            Sleep(50)
        if (choice == "BtnAgree" || choice == "BtnDisagree")
            ui.Update("Window", "Close", "")
        return choice == "BtnAgree"
    }

    static _Build() {
        title := GetLang("免责声明")
        titleHeight := "30"

        ; 组装条款文本
        Agreement1 := GetLang('1. 本软件按"原样"提供，开发者不承担因使用、修改或分发导致的任何法律责任。')
        Agreement2 := GetLang("2. 严禁用于违法用途，包括但不限于：游戏作弊、未经授权的系统访问或数据篡改。")
        Agreement3 := GetLang("3. 使用者需自行承担所有风险，开发者对因违反法律或第三方条款导致的后果概不负责。")
        Agreement4 := GetLang("4. 通过使用本软件，您确认：不会将其用于任何非法目的、已充分了解并接受所有潜在法律风险、同意免除开发者因滥用行为导致的一切追责权利。")
        Agreement5 := GetLang("若不同意上述条款，请立即停止使用本软件。")
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        XAMLHost.AddTitleBar(main, title, titleHeight, "BtnClose")

        ; === 内容：条款文本 + 按钮 ===
        ; 全局 TextBox 模板把内容宿主按垂直对齐收成一行，横向又不给换行宽度，
        ; 条款会在第一行右侧被裁掉，后面几条也排不出来。这里用可滚动的换行文本。
        body := main.Add("Grid").Grid_Row(1).Margin("10,12")
        body.Rows("*", "Auto")
        frame := body.Add("Border").Grid_Row(0).Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").CornerRadius("3")
        scroller := frame.Add("ScrollViewer").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled").Padding("10,8")
        clauses := scroller.Add("StackPanel")
        for clause in [Agreement1, Agreement2, Agreement3, Agreement4, Agreement5]
            clauses.Add("TextBlock").Text(clause).TextWrapping("Wrap").Foreground("{DynamicResource InputText}").Margin("0,0,0,12")
        ; 按按钮实际高度留位。窄屏或较长翻译允许换行，条款区域单独收缩。
        btnRow := body.Add("WrapPanel").Grid_Row(1).HorizontalAlignment("Center").Margin("0,6,0,0")
        disagreeBtn := btnRow.Add("Button").Name("BtnDisagree").Tag("RmtDialogChoice").IsCancel("True").Content(GetLang("不同意")).MinWidth(100).Padding("10,4").MinHeight(30).Margin("8,4,8,0")
            .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource EditStroke}").BorderThickness("1").Cursor("Hand")
        disagreeBtn.InjectResources(XamlFluentButtonStyle())
        agreeBtn := btnRow.Add("Button").Name("BtnAgree").Tag("RmtDialogChoice").Content(GetLang("同意")).MinWidth(100).Padding("10,4").MinHeight(30).Margin("8,4,8,0")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").FontWeight("Bold")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").Cursor("Hand")
        agreeBtn.InjectResources(XamlFluentPrimaryButtonStyle())

        tmp := RmtDialog.WindowTemplate(titleHeight, true)
        display := XAMLHost.EditorDisplay()
        scale := XAMLHost.GetUiScale()
        maxH := Floor(display.WorkHeight - 24)
        ; 低分辨率时优先利用横向空间。正文按内容增高，最大高度留在当前工作区内。
        width := Min(Floor(display.WorkWidth - 24), Round((maxH < 440 * scale ? 660 : 520) * Max(1, scale)))
        tmp := StrReplace(tmp, 'Width="%Width%" Height="%Height%"', 'Title="' EscapeXamlXml(title)
            . '" Width="' width '" SizeToContent="Height" MaxHeight="' maxH '"')
        return XAMLHost(StrReplace(tmp, "%app%", main.ToString()))
    }
}
