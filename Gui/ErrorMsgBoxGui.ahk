#Requires AutoHotkey v2.0

; =====================================================================
; RMT 错误 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(Desc)
; =====================================================================

class ErrorMsgBoxGui {
    __new() {
        this.ui := ""
        this.Gui := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.Desc := ""
        this.ErrorList := []
        this.ContextList := []
    }

    ShowGui(Desc, commandContext := "") {
        this._diagnostics := FeedbackDiagnostics.Capture(this.Hwnd(), commandContext)
        ; 每条错误保存自己的上下文，合并展示时不会把上一条指令归给下一条错误。
        text := Trim(String(Desc))
        if (text == "")
            text := GetLang("发生未知错误（无详细信息）。")
        this.ErrorList.Push(text)
        this.ContextList.Push(this._diagnostics)
        owner := XamlWin.ActiveOwner()
        if (IsObject(this.ui) && !this._closed) {
            if (owner && owner == this.Hwnd())
                owner := DllCall("user32\GetWindow", "Ptr", owner, "UInt", 4, "Ptr")
            this._TearDownWindow()
        }
        if (owner && (!DllCall("user32\IsWindowVisible", "Ptr", owner, "Int")
            || DllCall("user32\IsIconic", "Ptr", owner, "Int")))
            owner := 0
        this._BuildAndShow(owner)
        full := this.GetErrorText()
        if (IsObject(this.ui))
            this.ui.Update("TextCon", "Text", full)
        if (!XamlWin.Open(this.ui, "", owner ? owner : ""))
            this._closed := true
        ; Open 后再写一次：建窗前 Update 偶发未刷上，避免用户看到空白报错框。
        if (IsObject(this.ui) && !this._closed)
            try this.ui.Update("TextCon", "Text", full)
    }

    GetErrorText(includeEnvironment := true) {
        text := ""
        for i, error in this.ErrorList {
            if (i > 1)
                text .= "`n" . "=" . "=" . "=" . "=" . "=" . "`n"
            text .= error
            if (i <= this.ContextList.Length) {
                details := RTrim(FeedbackDiagnostics.Details(this.ContextList[i]), "`r`n")
                if (details != "")
                    text .= "`n`n" details
            }
        }
        return includeEnvironment ? RTrim(text, "`r`n") "`n`n" GetLang("环境信息") "`n" this._diagnostics.environment : text
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow(owner) {
        global MySoftData
        this._closed := false
        title := GetLang("RMT错误")
        this._title := title
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddTitleBar(main, title, titleHeight, "BtnClose")
        ; 环境信息放入拖动区，保留通用标题栏右侧按钮。
        titleContent := chrome.Drag._Children.RemoveAt(1)
        titleRow := chrome.Drag.Add("Grid").Cols("Auto", "*")
        titleContent._Parent := titleRow
        titleRow._Children.Push(titleContent)
        titleRow.Add("TextBlock").Grid_Column(1).Text(this._diagnostics.environment)
            .HorizontalAlignment("Right").VerticalAlignment("Center").Margin("18,0,10,0")
            .Foreground("{DynamicResource TextSub}").FontSize(11).FontWeight("Normal")
            .TextTrimming("CharacterEllipsis").IsHitTestVisible("False")
        closeBtn := chrome.Close

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("12,12")
        body.Rows("*", "Auto", "52")
        body.Add("TextBox").Grid_Row(0).Name("TextCon").AcceptsReturn("True").TextWrapping("Wrap").IsReadOnly("True")
            .VerticalContentAlignment("Top")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        body.Add("TextBlock").Grid_Row(1).Text(GetLang("总是报错很烦恼吧，反馈一下吧，开发者帮您解决。"))
            .Foreground("{DynamicResource TextSub}").FontSize(12).TextAlignment("Center").TextWrapping("Wrap").Margin("0,8,0,0")
        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnCopy", "0,0,50,0", GetLang("复制"))
        feedback := btnRow.Add("Grid").Margin("0,0,50,0")
        ; 实心光晕底板置于按钮后方，柔光从按钮边缘向外渐隐，避免外框间隙。
        pulse := feedback.Add("Border").Name("FeedbackPulseBorder").Margin(-1)
            .CornerRadius(5).Background("{DynamicResource WarnColor}")
            .Opacity(0).IsHitTestVisible("False")
        pulse.Add("Border.Effect").Add("DropShadowEffect").ShadowDepth(0).BlurRadius(30).Opacity(1)
            .SetProp("Color", "{Binding Background.Color, ElementName=FeedbackPulseBorder}")
        triggers := pulse.Add("Border.Triggers")
        triggers.Add("EventTrigger").RoutedEvent("Loaded").Add("BeginStoryboard").Name("FeedbackPulseStoryboard")
            .Add("Storyboard").Add("DoubleAnimation").Storyboard_TargetProperty("Opacity")
            .From(0).To(1).Duration("0:0:0.75").AutoReverse("True").RepeatBehavior("Forever")
        triggers.Add("EventTrigger").RoutedEvent("Unloaded").Add("StopStoryboard").BeginStoryboardName("FeedbackPulseStoryboard")
        AddCmdOkBtn(feedback, "BtnFeedback", "", GetLang("反馈"))
            .ToolTip(GetLang("把这段报错带到论坛反馈窗口"))
        AddCmdOkBtn(btnRow)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", 0)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title "  " this._diagnostics.environment) '"' (owner ? ' ShowInTaskbar="False"' : '') ' Width="720" Height="470" MinWidth="600"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClose", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnCopy", "Click", XamlWin.BindCurrent(this, "OnCopyBtnClick"))
        this.ui.OnEvent("BtnFeedback", "Click", XamlWin.BindCurrent(this, "OnFeedbackClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
        this.ui := ""
        this._closed := true
        this._ResetHistory()
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    _CloseWindow() {
        this._TearDownWindow()
        ; 关闭即清空历史：否则下次报错会带着上一次的旧错一起显示，
        ; 用户分不清哪条是刚发生的，正文也会越滚越长。
        this._ResetHistory()
    }

    ; 只拆窗口、不动历史。重建窗口时必须走这个，
    ; 否则 ShowGui 里先 Push 的新错误会被一并清掉。
    _TearDownWindow() {
        previous := this.ui
        this.ui := ""
        this._closed := true
        if (IsObject(previous))
            try previous.Update("Window", "Close", "")
    }

    ; 清空累积的错误与上下文（保留环境信息，它每次 ShowGui 都会重新采集）。
    _ResetHistory() {
        this.ErrorList := []
        this.ContextList := []
        this.Desc := ""
    }

    OnCopyBtnClick(state, ctrl, event) {
        ; 优先取界面上的文本框内容；取不到就退回内存里的错误正文，
        ; 保证「复制」永远有东西可复制（否则静默失败，用户无从判断）。
        txt := ""
        if (IsObject(this.ui)) {
            try txt := this.ui.Query("TextCon>Text")
        }
        ; Query 也可能返回控件对象而不是文本，统一转成字符串再判断
        try txt := String(txt)
        catch
            txt := ""
        if (Trim(txt) == "") {
            try txt := String(this.GetErrorText())
            catch
                txt := ""
        }
        if (Trim(txt) == "") {
            Toast.Warning(GetLang("没有可复制的内容"))
            return
        }
        A_Clipboard := txt
        if (A_Clipboard == txt)
            Toast.Success(GetLang("已复制"))
        else
            Toast.Error(GetLang("复制失败"))
    }

    ; 把这段报错原样带进反馈窗口，用户只需补复现步骤就能发帖
    OnFeedbackClick(state, ctrl, event) {
        ; 每条错误与对应的诊断一起传递，反馈窗口另行显示环境信息。
        snapshot := {environment: this._diagnostics.environment, steps: ""}
        if (FeedbackGui.ShowGui("bug", this.GetErrorText(false), snapshot))
            this._CloseWindow()
        else
            Toast.Warning(GetLang("正在提交，请稍候"))
    }

}
