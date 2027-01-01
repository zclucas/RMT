#Requires AutoHotkey v2.0
#Include XamlText.ahk

; =============================================================================
; RMT 通用提示/确认弹窗
; 窗口骨架与主题配置、快捷键编辑一致：XAML_TEMPLATE + 标题栏 + BgColor 内容区。
; =============================================================================
class RmtDialog {
    ; 固定大小的弹窗只用 XAML 标题栏。拖动区和客户区由引擎按实际控件位置区分。
    static WindowTemplate(titleHeight, startup := false, resources := "") {
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        tmp := StrReplace(tmp, "%ResizeMode%", "NoResize")
        tmp := RegExReplace(tmp, "s)<WindowChrome\.WindowChrome>.*?</WindowChrome\.WindowChrome>", "")
        resources .= '<sys:Boolean x:Key="RmtXamlCaptionOnly">True</sys:Boolean>'
        if (startup)
            resources .= '<sys:Boolean x:Key="RmtRevealTimeout">True</sys:Boolean>'
        return StrReplace(tmp, "%resources%", resources)
    }

    ; 单按钮提示（确定）
    static Info(msg, title := "", owner := 0) {
        owner := RmtDialog._NormalizeOwner(owner)
        RmtDialog._Trace("Info enter msg=" RmtDialog._Clip(msg))
        try {
            RmtDialog._Show(String(msg), title != "" ? title : GetLang("提示"), [GetLang("确定")], Chr(0xE946), "{DynamicResource Accent}", owner)
        } catch as e {
            RmtDialog._Log("Info", e)
        }
    }

    ; 确定/取消，返回是否点了确定
    static Confirm(msg, title := "", owner := 0, clickPoint := 0) {
        RmtDialog._Trace("Confirm enter msg=" RmtDialog._Clip(msg))
        try {
            btn := RmtDialog._Show(String(msg), title != "" ? title : GetLang("提示"), [GetLang("确定"), GetLang("取消")], Chr(0xE9CE), "{DynamicResource Accent}", owner, "", 0, 0, 0, clickPoint)
            ok := (btn == GetLang("确定"))
            RmtDialog._Trace("Confirm result ok=" ok " btn=" btn)
            return ok
        } catch as e {
            RmtDialog._Log("Confirm", e)
            return false
        }
    }

    ; 启动期间尚无主窗口和托盘，允许从任务栏找回询问窗口。
    static StartupConfirm(msg, title, defaultIdx) {
        try RMTLogUi("启动", "等待确认 " title, RMT_LV_INFO)
        try {
            yes := GetLang("是")
            return this._Show(msg, title, [yes, GetLang("否")], Chr(0xE9CE), "{DynamicResource Accent}",
                0, "", 0, 0, defaultIdx, 0, true) == yes
        } catch as e {
            try RMTLogUi("启动", title " 弹窗未能显示 " e.Message, RMT_LV_ERROR)
            return ""  ; 未显示时没有用户选择，下次启动再询问。
        } finally {
            try RMTLogUi("启动", "结束确认 " title, RMT_LV_INFO)
        }
    }

    ; 多按钮选择（XAML 版 CustomMsgBox）。返回按钮序号（1 起）；点关闭/按 Esc → 0。
    ; 返回值语义与旧 CustomMsgBox 一致，方便调用处 1:1 替换。
    ; defaultIdx：可选，指定 Enter 触发的按钮（按钮里没有「确定」时才有意义）。
    static Choose(msg, title := "", buttons := [], owner := 0, sourceUrls := 0, defaultIdx := 0, clickPoint := 0) {
        RmtDialog._Trace("Choose enter msg=" RmtDialog._Clip(msg) " n=" buttons.Length)
        try {
            btn := RmtDialog._Show(String(msg), title != "" ? title : GetLang("提示"), buttons, Chr(0xE9CE), "{DynamicResource Accent}", owner, "", 0, sourceUrls, defaultIdx, clickPoint)
            if (btn == "" || btn == "Closed")
                return 0
            loop buttons.Length {
                if (buttons[A_Index] == btn)
                    return A_Index
            }
            return 0
        } catch as e {
            RmtDialog._Log("Choose", e)
            return 0
        }
    }

    ; 单行文本输入（兼容 AHK InputBox 返回对象），使用同一套 XAML 外壳。
    ; validate：可选回调，收到输入串、返回空串表示通过，返回非空串即为就地显示的错误文案。
    ; 校验在「确定」分支内完成，失败不关窗、保留输入并重新聚焦全选，避免用户重开重打。
    static Input(prompt, title := "", defaultValue := "", owner := 0, validate := 0) {
        owner := XamlWin.ModalOwner(RmtDialog._NormalizeOwner(owner))
        if (title == "")
            title := GetLang("输入")
        try XAMLHost.EnsureDaemonHealthy()
        fs := XAMLHost.FontSize()
        ff := ""
        try if (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "")
            ff := MainSoftData.FontType
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(fs)
        if (ff != "")
            main.TextElement_FontFamily(ff)
        display := XAMLHost.EditorDisplay(owner)
        winW := Min(Floor(display.WorkWidth - 24), Ceil(420 * Max(1, XAMLHost.GetUiScale())))
        main.Rows("30", "*", "Auto")
        XAMLHost.AddTitleBar(main, title, "30", "BtnClose", "DialogTitle", Chr(0xE70F), "{DynamicResource Accent}")
        body := main.Add("ScrollViewer").Grid_Row(1).HorizontalScrollBarVisibility("Disabled").VerticalScrollBarVisibility("Auto")
            .Add("StackPanel").Margin("22,16,22,6")
        body.Add("TextBlock").Text(String(prompt)).Foreground("{DynamicResource TextMain}").TextWrapping("Wrap").Margin("0,0,0,10")
        input := body.Add("TextBox").Name("InputValue").Text(String(defaultValue)).Height(34).MinHeight(34)
            .Padding("6,0,18,0").VerticalContentAlignment("Center")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        inputTemplate := input.Add("TextBox.Template").Add("ControlTemplate").TargetType("TextBox")
        inputTemplate.Add("Border").CornerRadius("3").SnapsToDevicePixels("True").UseLayoutRounding("True")
            .Background("{TemplateBinding Background}").BorderBrush("{TemplateBinding BorderBrush}")
            .BorderThickness("{TemplateBinding BorderThickness}")
            .Add("ScrollViewer").Name("PART_ContentHost").VerticalAlignment("{TemplateBinding VerticalContentAlignment}")
        ; 字段级错误就地显示：窗口是 SizeToContent=Height，出现时自动长高，不需要预先估算高度。
        body.Add("TextBlock").Name("InputError").Foreground("{DynamicResource ErrorColor}")
            .TextWrapping("Wrap").MaxWidth(winW - 44).Margin("0,6,0,0").Visibility("Collapsed")
        row := main.Add("WrapPanel").Grid_Row(2).HorizontalAlignment("Center").Margin("0,4,0,10")
        row.Add("Button").Name("BtnOk").Content(GetLang("确定")).MinWidth(96).MinHeight(34).Margin("7,4,7,0").IsDefault("True")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").Cursor("Hand")
            .FocusVisualStyle("{DynamicResource GlobalFocusVisual}")
            .InjectResources(RmtDialog._PrimaryButtonStyle())
        row.Add("Button").Name("BtnCancel").Content(GetLang("取消")).MinWidth(96).MinHeight(34).Margin("7,4,7,0").IsCancel("True").Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").Cursor("Hand")
        tmp := RmtDialog.WindowTemplate("30")
        ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', 'Title="' RmtDialog._XmlEsc(title) '" ShowInTaskbar="False" Width="' winW '" MaxHeight="' Floor(display.WorkHeight - 24) '" SizeToContent="Height"')
        if (ff != "")
            ui.xaml := StrReplace(ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' RmtDialog._XmlEsc(ff) '"')
        rec := { Done: false, OK: false, Value: String(defaultValue), HasErr: false }
        finish := (ok) => (rec.Value := ok ? ui.Query("InputValue") : rec.Value, rec.OK := ok, rec.Done := true, ui.Update("Window", "Close", ""))
        ; 错误态只改显示，不动 rec.Done：外层 while 仍在等，窗口保持打开。
        ; 这里不碰光标：TextChanged 清错误态时若跟着全选，会把用户正在输入的字吃掉。
        ; HasErr 挡住重复刷新：TextChanged 每次按键都会来，无脑发 3 条 Update 是白跑。
        showErr := (msg) => (
            rec.HasErr := (msg != ""),
            ui.Update("InputError", "Text", msg),
            ui.Update("InputError", "Visibility", msg == "" ? "Collapsed" : "Visible"),
            ui.Update("InputValue", "BorderBrush", msg == "" ? "{DynamicResource InputStroke}" : "{DynamicResource ErrorColor}"))
        ui.OnEvent("Window", "Closing", (*) => (rec.Done := true))
        ui.OnEvent("Window", "LoadedHwnd", (*) => (XamlWin.OnLoadTheme(ui), RmtDialog._FocusSelect(ui, "InputValue")))
        ui.OnEvent("BtnCancel", "Click", (*) => finish(false))
        ; 确定（含 Enter，按钮是 IsDefault）：先校验，失败原地返回而不置 Done，窗口不关。
        ui.OnEvent("BtnOk", "Click", (*) => RmtDialog._AcceptInput(ui, rec, validate, finish, showErr))
        ; 输入变化即清错误态，避免红线挂到下一次提交；本来就没有错误时直接跳过。
        try ui.OnEvent("InputValue", "TextChanged", (*) => rec.HasErr ? showErr("") : "")
        ui._holdZOrder := true
        if (!XamlWin.OpenDialog(ui, owner)) {
            try ui.Update("Window", "Close", "")
            return { Value: String(defaultValue), Result: "Cancel" }
        }
        while (!rec.Done && DllCall("user32\IsWindow", "Ptr", ui.wpfHwnd, "Int"))
            Sleep(50)
        if (rec.Done && rec.OK)
            return { Value: rec.Value, Result: "OK" }
        return { Value: String(defaultValue), Result: "Cancel" }
    }

    ; 「确定」提交：校验通过才落值并关窗；失败就地提示并保持窗口。
    ; 不置 rec.Done，外层 while 继续等待，所以不需要额外的重入控制。
    static _AcceptInput(ui, rec, validate, finish, showErr) {
        val := ui.Query("InputValue")
        if (IsObject(validate)) {
            err := ""
            try err := String(validate.Call(val))
            catch as e {
                RMTLogUi("弹窗", "Input 校验回调异常: " e.Message, RMT_LV_ERROR)
                err := GetLang("输入无法校验，请修改后重试")
            }
            if (err != "") {
                showErr(err)
                RmtDialog._FocusSelect(ui, "InputValue")
                return
            }
        }
        rec.Value := val
        finish(true)
    }

    ; 聚焦并全选。SelectAll 命令在引擎里只对 RichTextBox 实现，
    ; 普通 TextBox 必须用 SelectionStart/SelectionLength 两条属性。
    static _FocusSelect(ui, ctrlName) {
        if (!IsObject(ui))
            return
        val := String(ui.Query(ctrlName))
        try ui.Update(ctrlName, "Focus", "True")
        try ui.Update(ctrlName, "SelectionStart", "0")
        try ui.Update(ctrlName, "SelectionLength", String(StrLen(val)))
    }

    static _PrimaryButtonStyle() {
        return '<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource ActionBg}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource ActionHoverBg}"/><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource ActionPressBg}"/><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    ; 只读正文右键：只换菜单外观（与 AI 助手同色/同结构），不改弹窗正文字号
    static _AttachReadonlyCtxMenu(el) {
        if (!IsObject(el))
            return
        ff := (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"
        cm := el.Add("FrameworkElement.ContextMenu").Add("ContextMenu")
            .MinWidth("140").Placement("MousePoint").FontFamily(ff)
            .Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
            .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        cm.Add("MenuItem").Header(GetLang("复制")).SetMarkup("Command", "Copy")
        cm.Add("Separator")
        cm.Add("MenuItem").Header(GetLang("全选")).SetMarkup("Command", "SelectAll")
    }

    static _LinePx(line, fs) {
        px := 0.0
        loop parse line {
            if (Ord(A_LoopField) <= 127)
                px += fs * 0.55
            else
                px += fs
        }
        return px
    }

    ; 多行说明段落之间补空行，避免挤成一团；已有空行的保持原样
    static _LoosenLines(msg) {
        msg := String(msg)
        if (!InStr(msg, "`n") || InStr(msg, "`n`n"))
            return msg
        return StrReplace(msg, "`n", "`n`n")
    }

    ; 短句按最长行收窗宽，避免左右大块留白；超过 2 行走宽窗 + 可滚动文本框。
    ; 下限 360：单行提示也保持正常弹窗尺寸，不至于缩成一个小方块。
    static _MsgLayout(msg, fs := 15) {
        nl := 1
        longest := 0.0
        if (InStr(msg, "`n")) {
            nl := 0
            loop parse msg, "`n" {
                nl++
                w := RmtDialog._LinePx(A_LoopField, fs)
                if (w > longest)
                    longest := w
            }
        } else {
            longest := RmtDialog._LinePx(msg, fs)
        }
        ; 行数多或单行太长都走「宽窗 + 可滚动只读框」，避免窗口被撑得又长又窄
        tall := nl > 2 || longest > 480
        w := tall ? 520 : Min(420, Max(360, Round(longest + 56)))
        return { Tall: tall, WinW: w, Lines: nl }
    }

    ; 字段式反馈沿用统一弹窗生命周期，避免用空格拼列或为每种指令另建窗口。
    static InfoFields(fields, title := "", owner := 0) {
        return this._Show("", title != "" ? title : GetLang("提示"), [GetLang("确定")],
            Chr(0xE946), "{DynamicResource Accent}", owner, "", ObjBindMethod(this, "_FieldsBody", fields))
    }

    static _FieldsBody(fields, panel) {
        labelWidth := 6 * XAMLHost.ScaleFontSize(XAMLHost.FontSize())
        box := panel.Add("Border").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("4").Padding("10,8")
        grid := box.Add("ScrollViewer").MaxHeight(440).VerticalScrollBarVisibility("Auto")
            .HorizontalScrollBarVisibility("Disabled").Add("Grid").Cols(labelWidth, "*", 12, labelWidth, "*")
        rows := []
        for field in fields
            rows.Push("Auto")
        grid.Rows(rows*)
        for index, field in fields {
            row := index - 1
            if (field[1] is Array) {
                for side, pair in field {
                    column := side == 1 ? 0 : 3
                    grid.Add("TextBlock").Grid_Row(row).Grid_Column(column).Text(pair[1]).Margin("0,5,0,5")
                        .VerticalAlignment("Center")
                    grid.Add("TextBlock").Grid_Row(row).Grid_Column(column + 1).Text(pair[2]).Margin("0,5,0,5")
                        .VerticalAlignment("Center").TextWrapping("Wrap")
                }
            } else {
                grid.Add("TextBlock").Grid_Row(row).Text(field[1]).Margin("0,5,0,5").VerticalAlignment("Top")
                grid.Add("TextBlock").Grid_Row(row).Grid_Column(1).Grid_ColumnSpan(field.Length >= 3 ? 1 : 4)
                    .Text(field[2]).Margin("0,5,0,5").TextWrapping("Wrap")
                if (field.Length >= 3)
                    grid.Add("TextBlock").Grid_Row(row).Grid_Column(3).Grid_ColumnSpan(2)
                        .Text(field[3]).Foreground("{DynamicResource TextSub}").Margin("0,5,0,5").TextWrapping("Wrap")
            }
        }
    }

    ; defaultIdx：多按钮且没有「确定」时，指定按 Enter 触发的按钮序号（1 起）；0 = 维持原规则。
    static _Show(msg, title, buttons, iconChar, iconColor, owner := 0, options := "", bodyBuilder := 0, sourceUrls := 0, defaultIdx := 0, clickPoint := 0, startup := false) {
        owner := startup ? 0 : XamlWin.ModalOwner(RmtDialog._NormalizeOwner(owner))
        try XAMLHost.EnsureDaemonHealthy()

        titleHeight := "30"
        fs := XAMLHost.FontSize()
        msg := RmtDialog._LoosenLines(msg)
        lay := bodyBuilder ? {Tall: true, WinW: Max(620, 34 * XAMLHost.ScaleFontSize(fs) + 56), Lines: 12} : RmtDialog._MsgLayout(msg, fs)
        winW := lay.WinW
        fontFamily := ""
        try {
            if (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "")
                fontFamily := MainSoftData.FontType
        }

        ; 按钮统一宽度（取最长按钮文字），按钮行总宽并入窗宽，
        ; 否则「覆盖导入 / 自增导入 / 取消导入」这种三按钮会被窗边裁掉两侧。
        btnW := 88
        loop buttons.Length
            btnW := Max(btnW, Round(RmtDialog._LinePx(buttons[A_Index], fs) + 36))
        gapX := (buttons.Length > 2) ? 18 : 52
        ; +56 = 内容区左右各 22 的边距 + 余量，保证按钮行不被窗口边缘裁切
        buttonWidth := IsObject(sourceUrls) ? 58 * sourceUrls.Length + Max(64, Round(RmtDialog._LinePx(GetLang("取消"), fs) + 24)) : btnW * buttons.Length
        if (!bodyBuilder)
            winW := Min(640, winW)
        display := XAMLHost.EditorDisplay(owner)
        winW := Max(winW, buttonWidth + gapX * Max(0, buttons.Length - 1) + 56)
        winW := Min(Floor(display.WorkWidth - 24), Ceil(winW * Max(1, XAMLHost.GetUiScale())))
        main := XAML_Generator("Grid").Name("RmtDialogRoot").Background("{DynamicResource BgColor}")
        if (fontFamily != "")
            main.TextElement_FontFamily(fontFamily)
        main.TextElement_FontSize(fs)
        main.Rows(titleHeight, "*", "Auto")

        XAMLHost.AddTitleBar(main, title, titleHeight, "BtnClose", "DialogTitle", iconChar, iconColor)

        body := main.Add("Border").Grid_Row(1).Background("{DynamicResource BgColor}")
        ; 正文区给一个下限高度，单行提示也不会扁成一条
        if (!lay.Tall)
            body.MinHeight("96")
        content := body.Add("ScrollViewer").HorizontalScrollBarVisibility("Disabled").VerticalScrollBarVisibility("Auto")
        panel := content.Add("StackPanel").Margin(lay.Tall ? "14,14,14,4" : "20,16,20,4")

        if (bodyBuilder) {
            bodyBuilder.Call(panel)
        } else if (!lay.Tall) {
            ; 短文案：整段居中，窗宽按最长行收紧
            msgTb := panel.Add("TextBlock").Text(msg).Foreground("{DynamicResource TextMain}").FontSize(fs)
                .HorizontalAlignment("Center").VerticalAlignment("Center")
                .TextAlignment("Center").TextWrapping("Wrap")
                .MaxWidth(winW - 44).Margin("0,4,0,0")
        } else {
            ; 长文案：边框包住只读文本，可框选复制、不可编辑
            roStyle := '<Style TargetType="TextBox"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox"><ScrollViewer x:Name="PART_ContentHost" Background="Transparent" Padding="0"/></ControlTemplate></Setter.Value></Setter></Style>'
            box := panel.Add("Border")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1.5").CornerRadius("4")
                .Background("{DynamicResource InputBg}").Padding("10,8,10,10")
            msgTb := box.Add("TextBox").Name("DlgMsgText").Text(msg).Foreground("{DynamicResource TextMain}").FontSize(fs)
                .Background("Transparent").BorderThickness("0").Padding("0")
                .IsReadOnly("True").IsReadOnlyCaretVisible("True").AcceptsReturn("True")
                .TextWrapping("Wrap")
                .HorizontalScrollBarVisibility("Disabled").VerticalScrollBarVisibility("Disabled")
                .CaretBrush("{DynamicResource TextMain}")
            msgTb.InjectResources(roStyle)
            RmtDialog._AttachReadonlyCtxMenu(msgTb)
        }
        if (fontFamily != "" && !bodyBuilder)
            msgTb.FontFamily(fontFamily)

        PrimaryBtnStyle := RmtDialog._PrimaryButtonStyle()
        ; 自定义消息允许任意数量的按钮，极端情况下仍为正文留出空间。
        footer := main.Add("ScrollViewer").Grid_Row(2).MaxHeight(Floor((display.WorkHeight - 54) * 0.65))
            .HorizontalScrollBarVisibility("Disabled").VerticalScrollBarVisibility("Auto")
        btnRow := footer.Add("WrapPanel").HorizontalAlignment("Center").Margin("8,0,8,14")
        okText := GetLang("确定")
        cancelText := GetLang("取消")
        loop buttons.Length {
            idx := A_Index
            btnText := buttons[idx]
            isLast := (idx == buttons.Length)
            ; 多按钮弹窗统一使用操作按钮配色，最后一项仍保留 Esc 取消行为。
            isCancel := ((buttons.Length > 2) && isLast) || btnText == cancelText
            btnEl := btnRow.Add("Button").Name("Btn" idx)
                .Background("{DynamicResource ActionBg}")
                .Foreground("{DynamicResource ActionText}")
                .FontWeight("Bold")
                .BorderBrush("{DynamicResource ActionStroke}")
                .BorderThickness("1")
                .FontSize(fs).Cursor("Hand")
            btnEl.Margin("8,6,8,0")
            if !IsObject(sourceUrls)
                btnEl.MinWidth(Min(btnW, Floor((winW - 36) / Max(1, XAMLHost.GetUiScale())))).MinHeight(34).Padding("12,4")
            btnEl.Tag("RmtDialogChoice")
            if (btnText == okText || buttons.Length == 1 || (defaultIdx && idx == defaultIdx))
                btnEl.IsDefault("True")
            if (isCancel)
                btnEl.IsCancel("True")
            if (IsObject(options) && options.Disabled == idx)
                btnEl.IsEnabled("False").Opacity("0.5").ToolTip(options.DisabledHint).SetProp("ToolTipService.ShowOnDisabled", "True")
            if (IsObject(sourceUrls) && idx <= sourceUrls.Length) {
                btnEl.Width(58).Height(32).MinHeight(32).Padding("0")
                    .FontWeight("Normal").ToolTip(btnText).SetProp("ToolTipService.ShowOnDisabled", "True")
                    .SetProp("AutomationProperties.Name", btnText)
                    .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderBrush(idx == 1 ? "{DynamicResource Accent}" : "{DynamicResource ControlBorder}")
                btnEl.Add("Grid", RmtDownloadSource.ContentXaml(sourceUrls[idx], idx == 1))
                btnEl.InjectResources(RmtDownloadSource.ButtonStyle())
            } else {
                btnEl.Add("TextBlock").Text(btnText).TextWrapping("Wrap").TextAlignment("Center")
                if (IsObject(sourceUrls))
                    btnEl.Width(Max(64, Round(RmtDialog._LinePx(btnText, fs) + 24)))
                btnEl.InjectResources(PrimaryBtnStyle)
            }
        }
        if (IsObject(options))
            panel.Add("CheckBox").Name("DialogSkip")
                .Foreground("{DynamicResource TextMain}").HorizontalAlignment("Left").Margin("0,14,0,0")
                .Add("TextBlock").Text(options.Checkbox).TextWrapping("Wrap")

        ; 落点写进 XAML：引擎揭盖时直接用 Left/Top，不再按「高 600」估，开窗就在正确位置。
        ; 尺寸仍由 SizeToContent 决定，estH 只参与算落点，估偏几像素不影响显示。
        lineH := Round(fs * 1.5)
        if (!lay.Tall)
            estH := 30 + 38 + 4 + lay.Lines * lineH + 20 + 34
        else
            estH := 30 + 28 + Min(lay.Lines * lineH, 440) + 21 + 20 + 34
        if (IsObject(options))
            estH += 34
        posAttr := (startup ? "" : XamlWin.PosAttr(winW, Min(estH, display.WorkHeight - 24), owner))
            . ' MaxHeight="' Floor(display.WorkHeight - 24) '"'

        tmp := RmtDialog.WindowTemplate(titleHeight, startup, '<CornerRadius x:Key="PanelRadius">8</CornerRadius>')
        ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
        ; 走与设置/编辑窗完全一致的管线（字号按 delta 缩放、标题栏补丁统一标题字号与关闭钮、视觉缩放），
        ; 因此不设 skipFontScale：正文声明基准字号→缩放到主题字号，标题由补丁强制为主题字号+2。
        safeTitle := RmtDialog._XmlEsc(title)
        ; 与其它小弹窗（XamlWin.Create）统一：不置顶，属主已保证压在主窗口上方；
        ; 高度随内容（SizeToContent=Height），宽度按正文/按钮行算好。
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', 'Title="' safeTitle '" ShowInTaskbar="' (startup ? "True" : "False") '"' posAttr ' Width="' winW '" SizeToContent="Height"')
        ; 窗口自身底色从 Transparent 换成标题栏色：Viewbox 等比缩放留边时不会露出白条
        winEnd := InStr(ui.xaml, ">")
        if (winEnd) {
            head := SubStr(ui.xaml, 1, winEnd)
            head := StrReplace(head, 'Background="Transparent"', 'Background="{DynamicResource TitleBarColor}"')
            ui.xaml := head SubStr(ui.xaml, winEnd + 1)
        }
        if (fontFamily != "")
            ui.xaml := StrReplace(ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' fontFamily '"')

        resultObj := { Button: "", Instance: ui, Options: options, ClickPoint: clickPoint }
        ownerDisabled := false

        ui.OnEvent("Window", "Closing", (state, ctrl, event) => RmtDialog._OnClosing(resultObj, owner))
        if (IsObject(options)) {
            ui.OnEvent("DialogSkip", "Checked", (*) => options.Checked := true)
            ui.OnEvent("DialogSkip", "Unchecked", (*) => options.Checked := false)
        }
        loop buttons.Length {
            idx := A_Index
            btnText := buttons[idx]
            ui.OnEvent("Btn" idx, "Click", ObjBindMethod(RmtDialog, "_OnPick", ui, resultObj, btnText, owner))
        }

        RmtDialog._Trace("Show start owner=" owner " w=" winW " fs=" fs)
        ui._holdZOrder := !startup
        if (!XamlWin.OpenDialog(ui, owner, startup ? 15000 : 0)) {
            try ui.Update("Window", "Close", "")
            if (startup)
                throw Error("未收到启动弹窗句柄")
            ; 失败现场留一份 XAML 到 Cache（排查产物，不是日志），并在日志里指路。
            dumpPath := RmtPaths.Cache("RmtDialog.last.xaml")
            try FileAppend(ui.xaml, dumpPath, "UTF-8")
            RMTLogUi("弹窗", "窗口打开失败，现场 XAML 已存到 " dumpPath, RMT_LV_ERROR)
            throw Error("Dialog window failed to open")
        }
        ; 落点已在 XAML 里给好，揭盖即到位；这里只做一次兜底校验（偏差 >40px 才纠正，
        ; 正常情况不动，不会有可见的重新定位）
        XamlWin.NudgeIfOff(ui, owner)

        ; 只限制首次显示的等待时间。已显示后用户可一直阅读，也可切换虚拟桌面。
        waitingForShow := startup
        revealDeadline := A_TickCount + 5000
        while (resultObj.Button == "" && DllCall("user32\IsWindow", "Ptr", ui.wpfHwnd, "Int")) {
            if (waitingForShow) {
                if (DllCall("user32\IsWindowVisible", "Ptr", ui.wpfHwnd, "Int") && !(XamlWin._CloakFlags(ui.wpfHwnd) & 1))
                    waitingForShow := false
                else if (A_TickCount >= revealDeadline) {
                    try ui.Update("Window", "Close", "")
                    throw Error("启动弹窗未显示")
                }
            }
            if (ui.wpfHwnd && owner && !ownerDisabled) {
                try WinSetEnabled(0, "ahk_id " owner)
                ownerDisabled := true
            }
            Sleep(50)
        }
        if (resultObj.Button == "")
            resultObj.Button := "Closed"
        if (owner) {
            try WinSetEnabled(1, "ahk_id " owner)
            try WinActivate("ahk_id " owner)
        }
        RmtDialog._Trace("Show done btn=" resultObj.Button)
        return resultObj.Button
    }

    static _OnClosing(resultObj, owner, state := "", ctrl := "", event := "") {
        if (!resultObj.HasProp("Button") || resultObj.Button == "")
            resultObj.Button := "Closed"
        if (owner) {
            try WinSetEnabled(1, "ahk_id " owner)
            try WinActivate("ahk_id " owner)
        }
    }

    static _OnPick(ui, resultObj, btnText, owner, state := "", ctrl := "", event := "") {
        ; 已关闭或已选按钮时，忽略排队中的重复点击，避免改写第一次选择。
        if (resultObj.HasProp("Button") && resultObj.Button != "")
            return
        if (resultObj.HasProp("Options") && IsObject(resultObj.Options))
            try resultObj.Options.Checked := ui.Query("DialogSkip>IsChecked") = "True"
        ; 弹窗关闭和下载前置检查都可能耗时，在点击回调里保留物理坐标。
        if (resultObj.HasProp("ClickPoint") && IsObject(resultObj.ClickPoint) && btnText != "Closed") {
            try {
                UIMacroScreen.Cursor(&x, &y)
                resultObj.ClickPoint.x := x, resultObj.ClickPoint.y := y
            }
        }
        resultObj.Button := btnText
        if (owner) {
            try WinSetEnabled(1, "ahk_id " owner)
            try WinActivate("ahk_id " owner)
        }
        try ui.Update("Window", "Close", "")
    }

    static _NormalizeOwner(owner) {
        if (Type(owner) == "String") {
            if RegExMatch(owner, "^Owner(\d+)$", &m)
                return Integer(m[1])
            return 0
        }
        ; 旧 MsgBox 的第三参数是图标/按钮选项（如 16、64），不能当窗口句柄。
        if (Type(owner) == "Integer" && owner > 0 && owner < 4096)
            return 0
        return owner
    }

    static _XmlEsc(s) => EscapeXamlXml(String(s))

    ; 弹窗过程诊断：界面与窗口通道（debug 级，默认不写）。
    static _Trace(msg) {
        RMTLogUi("弹窗", msg, RMT_LV_DEBUG)
    }

    static _Clip(s, n := 80) {
        s := StrReplace(String(s), "`n", " ")
        return StrLen(s) > n ? SubStr(s, 1, n) "..." : s
    }

    static _Log(where, e) {
        RMTLogUi("弹窗", "[" where "] " e.Message "`n" e.Stack, RMT_LV_ERROR)
    }
}
