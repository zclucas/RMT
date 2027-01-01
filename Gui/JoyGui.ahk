#Requires AutoHotkey v2.0

; =====================================================================
; 手柄指令编辑器 —— 可视化手柄，点击按键/摇杆/扳机生成
; 指令格式：
;   手柄_A_点击_100[_次数[_间隔]]
;   手柄_A+B_按下
;   手柄_上_按下
;   手柄_LX:80[_LY:20]
;   手柄_LT:50
; =====================================================================

class JoyGui {
    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._loading := false
        this._closing := false
        this.TriggerAction := (*) => this.TriggerMacro()

        this.SelectColor := "{DynamicResource ActionBg}"
        this.CheckedArr := []          ; 数字按键短名：A、上、LB…
        this.AxisMap := Map()          ; 轴短名 → 数值  LX/LY/RX/RY/LT/RT
        this.Mode := "digital"         ; digital | analog
        this.CommandStr := ""
        this._btnDefBg := Map()        ; 控件名 → 默认背景
        this._btnDefBd := Map()        ; 控件名 → 默认边框
        this._btnKeyMap := Map()       ; 控件名 → 短名或 AxisLS 等
        this._padBtnLayout := Map()
        this._axisGroup := ""          ; AxisLS / AxisRS / AxisLT / AxisRT
        this._stickLayout := Map()
        this._stickDrag := ""
        this._stickDragMoved := false
        this._trigClick := ""
        this._pendingPadClick := ""
        this._ignoreClick := false
        this._dragOffX := 0
        this._dragOffY := 0
        this._dragStartX := 0
        this._dragStartY := 0
        this._stickTick := ""
        this._clickResetTimer := ""
        this._joyListenPrev := Map()
        this._joyUserOff := Map()
        this._joyStickOff := Map()
        this._selBorder := "{DynamicResource ActionStroke}"
        this._syncing := false
        this._joyClickSeq := 0
        this._joySession := 0
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _UiAlive() {
        return !(this.HasProp("_closed") && this._closed) && IsObject(this.ui)
    }

    ; 输入回调内的同步查询会让出消息处理；阻止其他输入定时器插入刷新中间。
    ; WM_COPYDATA 属于紧急消息，Critical 期间仍能正常接收查询回包。
    _BindInput(method, params*) {
        return ObjBindMethod(this, "_RunInput", this.ui, method, ObjBindMethod(this, method, params*))
    }

    _RunInput(ui, method, callback, args*) {
        if (!this._UiAlive() || this.ui != ui || this._loading)
            return
        wasCritical := A_IsCritical
        Critical("On")
        try return callback.Call(args*)
        catch as e {
            this._JoyLog("input FAIL method=" method " " e.Message " @ " e.What " L" e.Line "`n" e.Stack, RMT_LV_ERROR)
            throw e
        } finally Critical(wasCritical)
    }

    _DeferClickReset(delay) {
        if (IsObject(this._clickResetTimer))
            SetTimer(this._clickResetTimer, 0)
        this._clickResetTimer := this._BindInput("_ResetIgnoreClick")
        SetTimer(this._clickResetTimer, -delay)
    }

    _ResetIgnoreClick(*) {
        this._ignoreClick := false
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._loading := true
        this._closing := false
        this._joySession += 1
        this._joyClickSeq := 0
        this._JoyLog("open begin ahk=" A_AhkVersion " ptrSize=" A_PtrSize)
        try {
            this._BuildAndShow()
            if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
                try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
            }
            this.Init(cmd)
            if (!XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))) {
                this._CloseWindow()
                return
            }
            this._JoyLog("open queued")
        } catch {
            this._CloseWindow()
            throw
        }
    }

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        this._analogVis := "Hidden"
        this._btnDefBg := Map()
        this._btnDefBd := Map()
        this._btnKeyMap := Map()
        this._padBtnLayout := Map()
        this._stickLayout := Map()
        this._stickDrag := ""
        this._trigClick := ""
        this._pendingPadClick := ""
        try SetTimer(this._stickTick, 0)
        title := this.ParentTile GetLang("手柄编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")
        XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        body := main.Add("Grid").Grid_Row(1).Margin("14")
        body.Rows("Auto", "Auto", "48")

        padCard := body.Add("Border").Grid_Row(0).CornerRadius("10").Padding("12")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        this._AddPadView(padCard)

        paramCard := body.Add("Border").Grid_Row(1).CornerRadius("8").Padding("12").Margin("0,14,0,0")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        param := paramCard.Add("StackPanel")

        digitalRow := param.Add("Grid").Name("DigitalRow").Grid_IsSharedSizeScope("True").HorizontalAlignment("Center").VerticalAlignment("Center").MinHeight("26")
        digitalRow.Rows("Auto", "Auto", "Auto")
        digitalCols := digitalRow.Add("Grid.ColumnDefinitions")
        digitalCols.Add("ColumnDefinition").Width("Auto").SharedSizeGroup("JoyParamLeft")
        digitalCols.Add("ColumnDefinition").Width("Auto").SharedSizeGroup("JoyParamRight")
        typeBox := digitalRow.Add("StackPanel").Name("TypeBox").Grid_Row(0).Grid_Column(0).Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(typeBox, "按键操作").Name("KeyTypeLabel").Width(CmdEditorForm.LabelWidth()).ToolTip(this._TypeHelpText()).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        kt := typeBox.Add("ComboBox").Name("KeyTypeCon").Width(120).Height(26).MinHeight(26).Margin("0")
            .VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize()).Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for t in GetLangArr(this._KeyTypeNames())
            kt.Add("ComboBoxItem").Content(t)
        HoldTimeBox := digitalRow.Add("StackPanel").Name("HoldTimeBox").Grid_Row(0).Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center").Margin("40,0,0,0")
        CmdEditorForm.Label(HoldTimeBox, "点击时长").Width(CmdEditorForm.LabelWidth()).Name("HoldTimeTipCon").ToolTip(GetLang("从按下到松开的毫秒数。")).VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddNumBox(HoldTimeBox, "HoldTimeCon", "120", "100")
        KeyCountBox := digitalRow.Add("StackPanel").Name("KeyCountBox").Grid_Row(1).Grid_Column(0).Orientation("Horizontal").VerticalAlignment("Center").Margin("0,12,0,0")
        CmdEditorForm.Label(KeyCountBox, "点击次数").Width(CmdEditorForm.LabelWidth()).Name("KeyCountTipCon").VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddNumBox(KeyCountBox, "KeyCountCon", "120", "1")
        PerIntervalBox := digitalRow.Add("StackPanel").Name("PerIntervalBox").Grid_Row(1).Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center").Margin("40,12,0,0").Visibility("Collapsed")
        CmdEditorForm.Label(PerIntervalBox, "每次间隔").Width(CmdEditorForm.LabelWidth()).Name("PerIntervalTipCon").ToolTip(GetLang("两次操作之间等待的毫秒数。")).VerticalAlignment("Center").Margin("0").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        this._AddNumBox(PerIntervalBox, "PerIntervalCon", "120", "200")

        ; 模拟轴共用数字参数的两列边界，滑条弹性填充，数值框右沿对齐。
        this._AddAxisControls(digitalRow, 2)

        param.Add("StackPanel").Name("CommandStrCon").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,8,0,0")
            .VerticalAlignment("Center").MinHeight("22").Height("22")

        btnRow := body.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        clearBtn := btnRow.Add("Button").Name("BtnClear").Content(GetLang("清空")).Width(88).Height(32).MinHeight(32).Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(CmdEditorForm.FontSize()).FontWeight("Bold")
            .Margin("0,0,150,0")
        clearBtn.InjectResources(FrontInfoGui._OkBtnHoverStyle())
        AddCmdOkBtn(btnRow, "BtnOk")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        ; 参数每行两项，窗口宽度按手柄与参数区的实际内容收紧。
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="640" MinWidth="640" Height="660" SizeToContent="WidthAndHeight"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this._BindPadInputEvents()
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10018, "#指令手册/手柄", ObjBindMethod(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("KeyTypeCon", "SelectionChanged", this._BindInput("OnChangeEditValue"))
        this.ui.OnEvent("HoldTimeCon", "TextChanged", this._BindInput("OnChangeEditValue"))
        this.ui.OnEvent("KeyCountCon", "TextChanged", this._BindInput("OnChangeEditValue"))
        this.ui.OnEvent("PerIntervalCon", "TextChanged", this._BindInput("OnChangeEditValue"))
        this.ui.OnEvent("BtnClear", "Click", this._BindInput("ClearAll"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnSureBtnClick"))
    }

    ; 指令和检测共用手柄视图与输入，业务选择和保存由各自逻辑处理。
    _AddPadView(parent) {
        vb := parent.Add("Viewbox").Name("JoyPadViewbox").Stretch("Uniform").Height(330)
        ; 裁掉画布两侧空区，保留原坐标系与按钮、摇杆的命中坐标。
        padHost := vb.Add("Grid").Width(480).Height(380).ClipToBounds("True")
        this._pad := padHost.Add("Canvas").Name("JoyPadCanvas").Width(640).Height(380).HorizontalAlignment("Left").Background("Transparent")
        this._pad.Add("Canvas.RenderTransform").Add("TranslateTransform").X(-80)
        this._BuildPad()
    }

    _AddAxisControls(parent, row) {
        analogRow := parent.Add("Grid").Name("AnalogRow").Grid_Row(row).Grid_ColumnSpan(2)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").Margin("0,12,0,0").MinHeight(26).Visibility("Hidden")
        analogCols := analogRow.Add("Grid.ColumnDefinitions")
        analogCols.Add("ColumnDefinition").Width("Auto").SharedSizeGroup("JoyParamLeft")
        analogCols.Add("ColumnDefinition").Width("Auto").SharedSizeGroup("JoyParamRight")
        for which in [1, 2] {
            axisCell := analogRow.Add("Grid").Name("AxisCell" which).Grid_Column(which == 1 ? 0 : 1).Margin(which == 1 ? "0" : "40,0,0,0")
            axisCell.Cols(CmdEditorForm.IconWidth(), 28, "*", 6, 48)
            axisCell.Add("TextBlock").Name("AxisTip" which).Text(which == 1 ? "LX" : "LY").Grid_Column(1)
                .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            axisCell.Add("Slider").Name("AxisSlider" which).Grid_Column(2).MinWidth(60).Height(26)
                .Minimum(-100).Maximum(100).Value(which == 1 ? 100 : 0).IsMoveToPointEnabled("True").VerticalAlignment("Center")
            axisCell.Add("TextBox").Name("AxisVal" which).Grid_Column(4).Style("{StaticResource RmtSingleLineTextBox}")
                .Height(26).MinHeight(26).VerticalContentAlignment("Center").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
                .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
                .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        }
    }

    _BindPadInputEvents() {
        this._stickTick := this._BindInput("OnStickDragTick")
        this._RegisterPadEvents()
        this.ui.OnEvent("JoyPadCanvas", "PreviewMouseLeftButtonDown", this._BindInput("OnPadMouseDown"))
        this.ui.OnEvent("JoyPadCanvas", "PreviewMouseMove", this._BindInput("OnPadMouseMove"))
        this.ui.OnEvent("JoyPadCanvas", "PreviewMouseLeftButtonUp", this._BindInput("OnPadMouseUp"))
        this.ui.OnEvent("AxisSlider1", "ValueChanged", this._BindInput("OnAxisSlider", 1))
        this.ui.OnEvent("AxisSlider2", "ValueChanged", this._BindInput("OnAxisSlider", 2))
        this.ui.OnEvent("AxisVal1", "TextChanged", this._BindInput("OnAxisText", 1))
        this.ui.OnEvent("AxisVal2", "TextChanged", this._BindInput("OnAxisText", 2))
        this.ui.OnEvent("AxisVal1", "LostFocus", this._BindInput("OnAxisTextCommit", 1))
        this.ui.OnEvent("AxisVal2", "LostFocus", this._BindInput("OnAxisTextCommit", 2))
    }

    _AddNumBox(parent, name, width, text := "", vis := "") {
        tb := parent.Add("TextBox").Name(name).Style("{StaticResource RmtSingleLineTextBox}").Width(width).Height(26).MinHeight(26).Margin("0")
            .VerticalContentAlignment("Center").TextAlignment("Center").FontSize(CmdEditorForm.FontSize()).Padding("4,0")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:5")
        if (text != "")
            tb.Text(text)
        if (vis != "")
            tb.Visibility(vis)
    }

    _FluentFont() {
        return "Segoe Fluent Icons, Segoe MDL2 Assets"
    }

    _Mdl2Font() {
        return "Segoe MDL2 Assets, Segoe Fluent Icons"
    }

    _CommandFont() {
        global MainSoftData
        base := (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "Microsoft YaHei UI"
        return base ", Segoe Fluent Icons, Segoe MDL2 Assets"
    }

    _PadBtnStyle(radius) {
        return '<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="' radius '" SnapsToDevicePixels="True" UseLayoutRounding="True"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.88"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _IconBtnStyle() {
        return '<Style TargetType="Button"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid ClipToBounds="False" SnapsToDevicePixels="True" UseLayoutRounding="False"><Ellipse x:Name="bd" Margin="1.5" Fill="{TemplateBinding Background}" Stroke="{TemplateBinding BorderBrush}" StrokeThickness="1.5" SnapsToDevicePixels="True"/><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.88"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _PlacePadBtn(id, label, x, y, w, h, bg, fg := "{DynamicResource TextMain}", radius := 6, bd := "{DynamicResource ControlBorder}", fontSize := 11, fontFamily := "", tip := "", glyphMargin := "", rotate := 0) {
        name := "Pad_" id
        btn := this._pad.Add("Button").Name(name).Width(String(w)).Height(String(h))
            .SetProp("Canvas.Left", String(x)).SetProp("Canvas.Top", String(y))
            .SetProp("Panel.ZIndex", "10")
            .FontSize(fontSize).FontWeight("SemiBold").Cursor("Hand").Padding("0")
            .Background(bg).Foreground(fg).BorderBrush(bd).BorderThickness("1.5")
            .SetProp("SnapsToDevicePixels", "True").SetProp("UseLayoutRounding", "False")
        if (glyphMargin != "" || rotate != 0) {
            tb := btn.Add("TextBlock").Text(label).FontSize(fontSize).FontWeight("SemiBold")
                .HorizontalAlignment("Center").VerticalAlignment("Center")
                .Margin(glyphMargin == "" ? "0" : glyphMargin).Padding("0").IsHitTestVisible("False")
                .SetProp("LineStackingStrategy", "BlockLineHeight").LineHeight(String(fontSize))
            if (fontFamily != "")
                tb.FontFamily(fontFamily)
            if (rotate != 0) {
                tb.SetProp("RenderTransformOrigin", "0.5,0.5")
                tb.Add("TextBlock.LayoutTransform").Add("RotateTransform").Angle(String(rotate))
            }
        } else {
            btn.Content(label)
            if (fontFamily != "")
                btn.FontFamily(fontFamily)
        }
        if (tip != "")
            btn.ToolTip(tip)
        btn.InjectResources(this._PadBtnStyle(radius))
        this._btnKeyMap.Set(name, id)
        this._btnDefBg.Set(name, bg)
        this._btnDefBd.Set(name, bd)
        this._padBtnLayout[id] := { x: x, y: y, w: w, h: h }
    }

    _PlaceIconBtn(id, glyph, tip, x, y, size, fontSize := 15, ring := true) {
        name := "Pad_" id
        bg := ring ? "{DynamicResource ControlBg}" : "#00FFFFFF"
        bd := ring ? "{DynamicResource ControlBorder}" : "#00FFFFFF"
        btn := this._pad.Add("Button").Name(name).Width(String(size)).Height(String(size))
            .SetProp("Canvas.Left", String(x)).SetProp("Canvas.Top", String(y))
            .SetProp("Panel.ZIndex", "10")
            .Cursor("Hand").Padding("0")
            .Background(bg).Foreground("{DynamicResource TextMain}").BorderBrush(bd).BorderThickness("1.5")
            .ToolTip(tip)
            .SetProp("SnapsToDevicePixels", "True").SetProp("UseLayoutRounding", "False")
        btn.Add("TextBlock").Text(glyph).FontFamily(this._FluentFont()).FontSize(fontSize).FontWeight("SemiBold")
            .Foreground("{DynamicResource TextMain}").HorizontalAlignment("Center").VerticalAlignment("Center")
            .Margin("0.5,-1,0,1").IsHitTestVisible("False")
        btn.InjectResources(this._IconBtnStyle())
        this._btnKeyMap.Set(name, id)
        this._btnDefBg.Set(name, bg)
        this._btnDefBd.Set(name, bd)
        this._padBtnLayout[id] := { x: x, y: y, w: size, h: size }
    }

    ; PS5 符号共用 14×14 矢量画布，不依赖字体轮廓与字形基线。
    _PlacePs5SymbolBtn(id, data, x, y, w, h, bg, fg, bd, round := true, tip := "") {
        name := "Pad_" id
        btn := this._pad.Add("Button").Name(name)
            .SetMarkup("Width", "{DynamicResource Ps5ButtonWidth}").SetMarkup("Height", "{DynamicResource Ps5ButtonHeight}")
            .SetProp("Canvas.Left", String(x)).SetProp("Canvas.Top", String(y)).SetProp("Panel.ZIndex", 10)
            .Cursor("Hand").Padding(0).Background(bg).Foreground(fg).BorderBrush(bd).BorderThickness(1.5)
            .ToolTip(tip != "" ? tip : MySoftData.GetJoyDisplayName("Joy" id)).SetProp("UseLayoutRounding", "False")
        ; 固定坐标画布只由外层 Viewbox 缩放，避免控件被独立放大后相互挤压。
        btn.InjectResources('<Double xmlns="clr-namespace:System;assembly=mscorlib" x:Key="Ps5ButtonWidth">' w '</Double>'
            . '<Double xmlns="clr-namespace:System;assembly=mscorlib" x:Key="Ps5ButtonHeight">' h '</Double>'
            . '<Double xmlns="clr-namespace:System;assembly=mscorlib" x:Key="Ps5SymbolSize">14</Double>')
        if (data != "") {
            glyph := btn.Add("Canvas").Name(name "Symbol")
                .SetMarkup("Width", "{DynamicResource Ps5SymbolSize}").SetMarkup("Height", "{DynamicResource Ps5SymbolSize}")
                .HorizontalAlignment("Center").VerticalAlignment("Center").IsHitTestVisible("False")
            glyph.Add("Path").Name(name "Glyph").Data(data).Fill("Transparent").StrokeThickness(1.3)
                .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
                .SetProp("StrokeLineJoin", "Round").SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
                .SetProp("SnapsToDevicePixels", "False").SetProp("UseLayoutRounding", "False")
        }
        btn.InjectResources(round ? this._IconBtnStyle() : this._PadBtnStyle(6))
        this._btnKeyMap[name] := id
        this._btnDefBg[name] := bg
        this._btnDefBd[name] := bd
        this._padBtnLayout[id] := {x:x, y:y, w:w, h:h}
    }

    _PlaceRectIconBtn(id, glyph, tip, x, y, w := 38, h := 22, fontSize := 12, fontFamily := "") {
        if (fontFamily == "")
            fontFamily := this._FluentFont()
        this._PlacePadBtn(id, glyph, x, y, w, h, "{DynamicResource ControlBg}", "{DynamicResource TextMain}", 4, "{DynamicResource ControlBorder}", fontSize, fontFamily, tip)
    }

    _PlaceStick(id, x, y, size, knob) {
        ; 摇杆拖到最大半径时，旋钮会越过外圈边缘；预留完整的安全边距，
        ; 避免 Grid/Canvas 在左右和上下方向裁掉旋钮。
        pad := 9
        hostSize := size + pad * 2
        wellR := Integer((size - knob) / 2)
        maxR := wellR + 5
        host := this._pad.Add("Grid").Width(String(hostSize)).Height(String(hostSize)).Cursor("SizeAll")
            .SetProp("Canvas.Left", String(x - pad)).SetProp("Canvas.Top", String(y - pad))
            .SetProp("Panel.ZIndex", "8").ClipToBounds("False")
            .SetProp("SnapsToDevicePixels", "True").SetProp("UseLayoutRounding", "False")
        host.Add("Ellipse").Width(String(size)).Height(String(size))
            .Fill("{DynamicResource DropdownBg}").Stroke("{DynamicResource ControlBorder}").StrokeThickness("2")
            .HorizontalAlignment("Center").VerticalAlignment("Center").IsHitTestVisible("False")
            .SetProp("SnapsToDevicePixels", "True")
        host.Add("Ellipse").Name("Pad_" id "Bg").Width(String(size - 6)).Height(String(size - 6))
            .Fill("{DynamicResource InputBg}").Stroke("{DynamicResource ControlBorder}").StrokeThickness("1.5")
            .HorizontalAlignment("Center").VerticalAlignment("Center")
            .SetProp("SnapsToDevicePixels", "True")
        knobBox := host.Add("Grid").Name("Pad_" id "Knob").Width(String(knob)).Height(String(knob))
            .HorizontalAlignment("Center").VerticalAlignment("Center").Margin("0")
        knobBox.Add("Grid.RenderTransform").Add("TranslateTransform").SetProp("x:Name", "Pad_" id "KnobOffset").X(0).Y(0)
        knobBox.Add("Ellipse").Name("Pad_" id "KnobFill").Width(String(knob)).Height(String(knob))
            .Fill("{DynamicResource ControlBg}").Stroke("{DynamicResource ControlBorder}").StrokeThickness("1.5")
            .SetProp("SnapsToDevicePixels", "True")
        tag := (id == "AxisLS") ? "L" : "R"
        knobBox.Add("TextBlock").Name("Pad_" id "Tag").Text(tag).FontSize(CmdEditorForm.FontSize()).FontWeight("Bold")
            .Foreground("{DynamicResource TextMain}")
            .HorizontalAlignment("Center").VerticalAlignment("Center").IsHitTestVisible("False")
        this._stickLayout[id] := { kind: "stick", x: x, y: y, size: size, knob: knob, maxR: maxR, wellR: wellR, pad: pad }
        this._btnKeyMap.Set("Pad_" id, id)
        this._btnDefBg.Set("Pad_" id "Bg", "{DynamicResource InputBg}")
        this._btnDefBg.Set("Pad_" id "KnobFill", "{DynamicResource ControlBg}")
    }

    _PlaceTrigger(id, label, x, y, w, h) {
        r := Integer(w / 2)
        innerW := w - 3
        innerH := h - 3
        innerR := Max(r - 2, 1)
        host := this._pad.Add("Grid").Width(String(w)).Height(String(h)).Cursor("Hand")
            .SetProp("Canvas.Left", String(x)).SetProp("Canvas.Top", String(y))
            .ToolTip(GetLang("单击为满行程，轴值在下方修改"))
        pill := host.Add("Border").Name("Pad_" id "Bg").Width(String(w)).Height(String(h))
            .CornerRadius(String(r)).Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1.5")
        inner := pill.Add("Grid")
        clip := inner.Add("Border").Name("Pad_" id "FillClip").HorizontalAlignment("Stretch").VerticalAlignment("Bottom")
            .Height("0").Visibility("Collapsed").ClipToBounds("True").BorderThickness("0").Background("#00FFFFFF")
        clip.Add("Border").Width(String(innerW)).Height(String(innerH)).VerticalAlignment("Bottom").HorizontalAlignment("Center")
            .CornerRadius(String(innerR)).Background("{DynamicResource Accent}").IsHitTestVisible("False")
        inner.Add("TextBlock").Name("Pad_" id "Label").Text(label).FontSize(CmdEditorForm.FontSize()).FontWeight("SemiBold")
            .Foreground("{DynamicResource TextMain}").HorizontalAlignment("Center").VerticalAlignment("Center")
            .IsHitTestVisible("False")
        this._stickLayout[id] := { kind: "trig", x: x, y: y, w: w, h: h, innerH: innerH, label: label }
        this._btnKeyMap.Set("Pad_" id, id)
        this._btnDefBg.Set("Pad_" id "Bg", "{DynamicResource ControlBg}")
    }

    _PlaceDpad(cx, cy) {
        global MainSoftData
        ff := this._FluentFont()
        bg := "{DynamicResource DropdownBg}"
        fg := "{DynamicResource TextMain}"
        bd := "{DynamicResource ControlBorder}"
        isPs5 := (IsSet(MainSoftData) && MainSoftData.TriggerJoyType == "PS5")
        if (isPs5) {
            btn := 26, d := 25
            half := btn / 2
            this._PlacePs5SymbolBtn("DpadUp", "M3,9 L7,5 L11,9", cx - half, cy - d - half, btn, btn, bg, fg, bd, false, GetLang("上"))
            this._PlacePs5SymbolBtn("DpadDown", "M3,5 L7,9 L11,5", cx - half, cy + d - half, btn, btn, bg, fg, bd, false, GetLang("下"))
            this._PlacePs5SymbolBtn("DpadLeft", "M9,3 L5,7 L9,11", cx - d - half, cy - half, btn, btn, bg, fg, bd, false, GetLang("左"))
            this._PlacePs5SymbolBtn("DpadRight", "M5,3 L9,7 L5,11", cx + d - half, cy - half, btn, btn, bg, fg, bd, false, GetLang("右"))
            this._PlacePs5SymbolBtn("DpadNone", "", cx - 6, cy - 6, 12, 12, "{DynamicResource ControlBg}", fg, bd, true, GetLang("无方向"))
        } else {
            size := 68, th := 24, well := 82
            this._pad.Add("Ellipse").Width(String(well)).Height(String(well))
                .Fill("{DynamicResource ControlBg}").Stroke(bd).StrokeThickness("1.5")
                .SetProp("Canvas.Left", String(cx - well / 2)).SetProp("Canvas.Top", String(cy - well / 2))
                .IsHitTestVisible("False")
            this._pad.Add("Border").Width(String(th)).Height(String(size)).CornerRadius(String(Integer(th / 2)))
                .Background(bg).BorderBrush(bd).BorderThickness("1.5")
                .SetProp("Canvas.Left", String(cx - th / 2)).SetProp("Canvas.Top", String(cy - size / 2)).IsHitTestVisible("False")
            this._pad.Add("Border").Width(String(size)).Height(String(th)).CornerRadius(String(Integer(th / 2)))
                .Background(bg).BorderBrush(bd).BorderThickness("1.5")
                .SetProp("Canvas.Left", String(cx - size / 2)).SetProp("Canvas.Top", String(cy - th / 2)).IsHitTestVisible("False")
            arm := 22
            this._PlacePadBtn("DpadUp", Chr(0xE70E), cx - 11, cy - size / 2 + 2, 22, arm, bg, fg, 8, "#00FFFFFF", 11, ff, GetLang("上"))
            this._PlacePadBtn("DpadDown", Chr(0xE70D), cx - 11, cy + size / 2 - arm - 2, 22, arm, bg, fg, 8, "#00FFFFFF", 11, ff, GetLang("下"))
            this._PlacePadBtn("DpadLeft", Chr(0xE76B), cx - size / 2 + 2, cy - 11, arm, 22, bg, fg, 8, "#00FFFFFF", 11, ff, GetLang("左"))
            this._PlacePadBtn("DpadRight", Chr(0xE76C), cx + size / 2 - arm - 2, cy - 11, arm, 22, bg, fg, 8, "#00FFFFFF", 11, ff, GetLang("右"))
            this._PlacePadBtn("DpadNone", "", cx - 9, cy - 9, 18, 18, "{DynamicResource ControlBg}", fg, 9, bd, 10, "", GetLang("无方向"))
        }
        this._btnKeyMap["Pad_DpadUp"] := "上"
        this._btnKeyMap["Pad_DpadDown"] := "下"
        this._btnKeyMap["Pad_DpadLeft"] := "左"
        this._btnKeyMap["Pad_DpadRight"] := "右"
        this._btnKeyMap["Pad_DpadNone"] := "无方向"
    }

    _PlaceAbxy(cx, cy) {
        global MySoftData, MainSoftData
        well := 92, btn := 28, d := 24
        wellC := "{DynamicResource ControlBg}"
        fg := "{DynamicResource TextMain}"
        bd := "{DynamicResource ControlBorder}"
        half := btn / 2
        isPs5 := (IsSet(MainSoftData) && MainSoftData.TriggerJoyType == "PS5")
        if (!isPs5) {
            this._pad.Add("Ellipse").Width(String(well)).Height(String(well)).Fill(wellC).Stroke(bd).StrokeThickness("1.5")
                .SetProp("Canvas.Left", String(cx - well / 2)).SetProp("Canvas.Top", String(cy - well / 2))
                .IsHitTestVisible("False")
        }
        if (isPs5) {
            btn := 30, half := btn / 2
            this._PlacePs5SymbolBtn("Y", "M7,1 L13,12 H1 Z", cx - half, cy - d - half, btn, btn, wellC, fg, bd)
            this._PlacePs5SymbolBtn("X", "M1,1 H13 V13 H1 Z", cx - d - half, cy - half, btn, btn, wellC, fg, bd)
            this._PlacePs5SymbolBtn("B", "M7,1 A6,6 0 1 1 7,13 A6,6 0 1 1 7,1 Z", cx + d - half, cy - half, btn, btn, wellC, fg, bd)
            this._PlacePs5SymbolBtn("A", "M2,2 L12,12 M12,2 L2,12", cx - half, cy + d - half, btn, btn, wellC, fg, bd)
        } else {
            this._PlacePadBtn("Y", MySoftData.GetJoyDisplayName("JoyY"), cx - half, cy - d - half, btn, btn, wellC, fg, half, bd, 12)
            this._PlacePadBtn("X", MySoftData.GetJoyDisplayName("JoyX"), cx - d - half, cy - half, btn, btn, wellC, fg, half, bd, 12)
            this._PlacePadBtn("B", MySoftData.GetJoyDisplayName("JoyB"), cx + d - half, cy - half, btn, btn, wellC, fg, half, bd, 12)
            this._PlacePadBtn("A", MySoftData.GetJoyDisplayName("JoyA"), cx - half, cy + d - half, btn, btn, wellC, fg, half, bd, 12)
        }
    }

    _BuildPad() {
        global MainSoftData
        isPs5 := (IsSet(MainSoftData) && MainSoftData.TriggerJoyType == "PS5")
        if (isPs5)
            this._BuildPs5Pad()
        else
            this._BuildXboxPad()
    }

    _BuildXboxPad() {
        global MySoftData
        shell := "{DynamicResource DropdownBg}"
        well := "{DynamicResource ControlBg}"
        bd := "{DynamicResource ControlBorder}"
        fg := "{DynamicResource TextMain}"

        bodyData := "M 186,92 L 454,92 C 510,92 540,200 548,270 C 556,340 528,417 442,292 L 198,292 C 112,417 84,340 92,270 C 100,200 130,92 186,92 Z"
        this._pad.Add("Path").Data(bodyData).Fill(shell).Stroke(bd).StrokeThickness("1.6")
            .SetProp("StrokeLineJoin", "Round").SetProp("Panel.ZIndex", "0").IsHitTestVisible("False")
        this._pad.Add("Path").Data("M 528,188 L 448,276").Stroke(bd).StrokeThickness("1.4")
            .Fill("#00FFFFFF").SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
            .SetProp("Panel.ZIndex", "1").IsHitTestVisible("False")
        this._pad.Add("Path").Data("M 112,188 L 192,276").Stroke(bd).StrokeThickness("1.4")
            .Fill("#00FFFFFF").SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
            .SetProp("Panel.ZIndex", "1").IsHitTestVisible("False")

        this._PlaceLtRt(190, 14, 32, 42)
        this._PlacePadBtn("LB", MySoftData.GetJoyDisplayName("JoyLB"), 178, 58, 56, 13, well, fg, 7, bd, 10)
        this._PlacePadBtn("RB", MySoftData.GetJoyDisplayName("JoyRB"), 406, 58, 56, 13, well, fg, 7, bd, 10)

        topY := 142
        lowY := 238
        stick := 76
        this._PlaceStick("AxisLS", 198 - stick / 2, topY - stick / 2, stick, 42)
        this._PlaceAbxy(442, topY)
        this._PlaceIconBtn("Home", Chr(0xE80F), MySoftData.GetJoyDisplayName("JoyHome"), 306, 126, 28, 13, true)
        this._PlaceRectIconBtn("Back", Chr(0x2B8C), MySoftData.GetJoyDisplayName("JoyBack"), 255, 170, 38, 22, 12, "Segoe UI Symbol, Segoe UI")
        this._PlaceRectIconBtn("Pad", Chr(0xE74A), MySoftData.GetJoyDisplayName("JoyPad"), 301, 170)
        this._PlaceRectIconBtn("Start", Chr(0xE700), MySoftData.GetJoyDisplayName("JoyStart"), 347, 170)
        this._PlaceDpad(238, lowY)
        this._PlaceStick("AxisRS", 402 - stick / 2, lowY - stick / 2, stick, 42)
    }

    _BuildPs5Pad() {
        global MySoftData
        shell := "{DynamicResource DropdownBg}"
        well := "{DynamicResource ControlBg}"
        bd := "{DynamicResource ControlBorder}"
        fg := "{DynamicResource TextMain}"

        bodyData := "M 184,82 Q 320,70 456,82 C 504,88 532,162 544,242 C 552,296 544,334 522,354 C 506,364 486,364 472,350 C 454,322 436,282 418,274 L 222,274 C 204,282 186,322 168,350 C 154,364 134,364 118,354 C 96,334 88,296 96,242 C 108,162 136,88 184,82 Z"
        this._pad.Add("Path").Data(bodyData).Fill(shell).Stroke(bd).StrokeThickness("1.6")
            .SetProp("StrokeLineJoin", "Round").SetProp("Panel.ZIndex", "0").IsHitTestVisible("False")
        ; DualSense 标志性双色领口分割线：从触控板底角向外斜下至握把内侧，再沿握把内缘延伸至底部
        this._pad.Add("Path").Data("M 244,160 L 184,226 C 170,248 160,296 156,356").Stroke(bd).StrokeThickness("1.4")
            .Fill("#00FFFFFF").SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
            .SetProp("Panel.ZIndex", "1").IsHitTestVisible("False")
        this._pad.Add("Path").Data("M 396,160 L 456,226 C 470,248 480,296 484,356").Stroke(bd).StrokeThickness("1.4")
            .Fill("#00FFFFFF").SetProp("StrokeStartLineCap", "Round").SetProp("StrokeEndLineCap", "Round")
            .SetProp("Panel.ZIndex", "1").IsHitTestVisible("False")

        this._PlaceLtRt(190, 34, 32, 32)
        this._PlacePadBtn("LB", MySoftData.GetJoyDisplayName("JoyLB"), 178, 66, 56, 14, well, fg, 7, bd, 10)
        this._PlacePadBtn("RB", MySoftData.GetJoyDisplayName("JoyRB"), 406, 66, 56, 14, well, fg, 7, bd, 10)

        topY := 142
        lowY := 238
        stick := 76
        this._PlaceDpad(198, topY)
        this._PlaceAbxy(442, topY)
        ; DualSense 中央布局：顶部大触控板、两侧 Create/Options 竖条、扬声器孔、PS Home 圆键、静音指示
        this._PlacePs5SymbolBtn("Pad", "", 244, 78, 152, 82, well, fg, bd, false)
        this._PlacePs5SymbolBtn("Back", "M3,5 L1,3 M7,3 V0.5 M11,5 L13,3 M4,9 H10", 216, 94, 20, 28, well, fg, bd, false)
        this._PlacePs5SymbolBtn("Start", "M3,3 H11 M3,7 H11 M3,11 H11", 404, 94, 20, 28, well, fg, bd, false)
        Loop 6 {
            dx := 305 + (A_Index - 1) * 6
            this._pad.Add("Ellipse").Width("2.4").Height("2.4").Fill(bd)
                .SetProp("Canvas.Left", String(dx)).SetProp("Canvas.Top", "182").IsHitTestVisible("False")
        }
        Loop 5 {
            dx := 308 + (A_Index - 1) * 6
            this._pad.Add("Ellipse").Width("2.4").Height("2.4").Fill(bd)
                .SetProp("Canvas.Left", String(dx)).SetProp("Canvas.Top", "189").IsHitTestVisible("False")
        }
        this._PlaceIconBtn("Home", Chr(0xE80F), MySoftData.GetJoyDisplayName("JoyHome"), 306, 202, 28, 14, true)
        this._pad.Add("Border").Width("16").Height("6").CornerRadius("3")
            .Background("#00FFFFFF").BorderBrush(bd).BorderThickness("1.2")
            .SetProp("Canvas.Left", "312").SetProp("Canvas.Top", "242").IsHitTestVisible("False")
        this._PlaceStick("AxisLS", 238 - stick / 2, lowY - stick / 2, stick, 42)
        this._PlaceStick("AxisRS", 402 - stick / 2, lowY - stick / 2, stick, 42)
    }

    _LtRtAsButton() {
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData) || !MainSoftData.HasProp("JoyLtRtAsButton"))
            return true
        return !!MainSoftData.JoyLtRtAsButton
    }

    _PlaceLtRt(x, y, w, h) {
        global MySoftData
        if (this._LtRtAsButton()) {
            well := "{DynamicResource ControlBg}"
            fg := "{DynamicResource TextMain}"
            bd := "{DynamicResource ControlBorder}"
            this._PlacePadBtn("LT", MySoftData.GetJoyDisplayName("JoyLT"), x, y, w, h, well, fg, Integer(w / 2), bd, 10)
            this._PlacePadBtn("RT", MySoftData.GetJoyDisplayName("JoyRT"), 418, y, w, h, well, fg, Integer(w / 2), bd, 10)
            return
        }
        this._PlaceTrigger("AxisLT", MySoftData.GetJoyDisplayName("JoyLT"), x, y, w, h)
        this._PlaceTrigger("AxisRT", MySoftData.GetJoyDisplayName("JoyRT"), 418, y, w, h)
    }

    _RegisterPadEvents() {
        for name, id in this._btnKeyMap {
            if (this._IsAnalogId(id))
                continue
            clickId := id
            this.ui.OnEvent(name, "Click", this._BindInput("OnPadButtonClick", clickId))
        }
    }

    _HitPadButton(px, py) {
        if (px < 0 || !IsObject(this._padBtnLayout))
            return ""
        for id, r in this._padBtnLayout {
            if (px >= r.x && px <= r.x + r.w && py >= r.y && py <= r.y + r.h)
                return id
        }
        return ""
    }

    _EventXY(state) {
        raw := ""
        if (IsObject(state)) {
            if (state.Has("JoyPadCanvas"))
                raw := state["JoyPadCanvas"]
            else if (state.Has("PreviewMouseLeftButtonDown"))
                raw := state["PreviewMouseLeftButtonDown"]
            else if (state.Has("PreviewMouseMove"))
                raw := state["PreviewMouseMove"]
            else if (state.Has("PreviewMouseLeftButtonUp"))
                raw := state["PreviewMouseLeftButtonUp"]
        }
        if (!InStr(raw, ","))
            return { x: -1, y: -1 }
        parts := StrSplit(raw, ",")
        return { x: Integer(parts[1]), y: Integer(parts[2]) }
    }

    _HitAnalog(px, py) {
        if (px < 0)
            return ""
        for id, layout in this._stickLayout {
            if (layout.kind == "stick") {
                cx := layout.x + layout.size / 2
                cy := layout.y + layout.size / 2
                dx := px - cx, dy := py - cy
                hitR := layout.size / 2 + 5
                if (dx * dx + dy * dy <= hitR * hitR)
                    return id
            }
        }
        return ""
    }

    _HitTrigger(px, py) {
        if (px < 0)
            return ""
        for id, layout in this._stickLayout {
            if (layout.kind == "trig") {
                if (px >= layout.x && px <= layout.x + layout.w && py >= layout.y && py <= layout.y + layout.h)
                    return id
            }
        }
        return ""
    }

    _LayoutClickId(layoutId) {
        name := "Pad_" layoutId
        if (this._btnKeyMap.Has(name))
            return this._btnKeyMap[name]
        return layoutId
    }

    OnPadMouseDown(state, *) {
        xy := this._EventXY(state)
        padId := this._HitPadButton(xy.x, xy.y)
        this._JoyLog("mouse down x=" xy.x " y=" xy.y " hit=" padId)
        if (padId != "") {
            this._pendingPadClick := ""
            this._ignoreClick := false
            this.OnPadClick(this._LayoutClickId(padId))
            this._ignoreClick := true
            this._DeferClickReset(180)
            return
        }
        this._pendingPadClick := ""
        id := this._HitAnalog(xy.x, xy.y)
        if (id == "") {
            this._trigClick := this._HitTrigger(xy.x, xy.y)
            return
        }
        this._trigClick := ""
        this._stickDrag := id
        this._stickDragMoved := false
        CoordMode("Mouse", "Client")
        MouseGetPos(&mx, &my)
        this._dragOffX := mx - xy.x
        this._dragOffY := my - xy.y
        this._dragStartX := xy.x
        this._dragStartY := xy.y
        try SetTimer(this._stickTick, 0)
        try SetTimer(this._stickTick, 16)
    }

    OnPadMouseMove(state, *) {
        if (this._stickDrag == "")
            return
        this._stickDragMoved := true
        this.OnStickDragTick()
    }

    OnStickDragTick(*) {
        if (this._stickDrag == "" || !IsObject(this.ui))
            return
        if (!GetKeyState("LButton", "P")) {
            this.OnPadMouseUp()
            return
        }
        CoordMode("Mouse", "Client")
        MouseGetPos(&mx, &my)
        cx := mx - this._dragOffX
        cy := my - this._dragOffY
        if (!this._stickDragMoved) {
            dx := cx - this._dragStartX
            dy := cy - this._dragStartY
            if (dx * dx + dy * dy < 25)
                return
            this._stickDragMoved := true
        }
        this._ApplyAnalogFromPoint(this._stickDrag, cx, cy)
    }

    OnPadMouseUp(*) {
        if (this._trigClick != "") {
            id := this._trigClick
            this._trigClick := ""
            this.OnPadClick(id)
            return
        }
        if (this._stickDrag == "")
            return
        id := this._stickDrag
        moved := this._stickDragMoved
        this._stickDrag := ""
        try SetTimer(this._stickTick, 0)
        if (!moved) {
            if (id == "AxisLS")
                this.OnPadClick(this._AnalogSelected("AxisLS") ? "AxisLS" : "LS")
            else if (id == "AxisRS")
                this.OnPadClick(this._AnalogSelected("AxisRS") ? "AxisRS" : "RS")
            return
        }
        this._ignoreClick := true
        this._DeferClickReset(80)
        this._RefreshPadHighlight()
        this.Refresh()
    }

    _ApplyAnalogFromPoint(id, px, py) {
        if (!this._stickLayout.Has(id))
            return
        layout := this._stickLayout[id]
        if (layout.kind == "stick") {
            this._axisGroup := id
            cx := layout.x + layout.size / 2
            cy := layout.y + layout.size / 2
            maxR := layout.HasProp("maxR") ? layout.maxR : (layout.size / 2 - layout.knob / 2)
            if (maxR < 1)
                maxR := 1
            nx := (px - cx) / maxR
            ny := (py - cy) / maxR
            pair := this._ClampStickVector(Round(nx * 100), Round(-ny * 100))
            a1 := (id == "AxisLS") ? "LX" : "RX"
            a2 := (id == "AxisLS") ? "LY" : "RY"
            this.AxisMap[a1] := pair.x
            this.AxisMap[a2] := pair.y
        }
        this._SyncAnalogRowVis()
        this._SyncAxisControls()
        this._UpdateAnalogVisuals()
        this._RefreshPadHighlight()
        this.UpdateCommandStr()
    }

    _SyncAnalogRowVis() {
        if (!this._UiAlive())
            return
        hasAxis := this.AxisMap.Count > 0
        dual := this._axisGroup == "AxisLS" || this._axisGroup == "AxisRS"
        want := hasAxis ? "Visible" : "Hidden"
        if (!(this.HasProp("_analogVis") && this._analogVis == want)) {
            this.ui.Update("AnalogRow", "Visibility", want)
            this._analogVis := want
        }
        vis2 := dual ? "Visible" : "Hidden"
        this.ui.Update("AxisTip2", "Visibility", vis2)
        this.ui.Update("AxisSlider2", "Visibility", vis2)
        this.ui.Update("AxisVal2", "Visibility", vis2)
    }

    _CenterStickKnob(id, nx, ny) {
        if (!IsObject(this.ui) || !this._stickLayout.Has(id))
            return
        layout := this._stickLayout[id]
        maxR := layout.HasProp("maxR") ? layout.maxR : ((layout.size - layout.knob) / 2)
        ; 中心由 Grid 对齐负责，偏转只叠加位移，避免缩放尺寸与固定 Margin 不一致。
        factor := XAMLHost.GetUiScale()
        this.ui.BatchUpdate([
            {ControlName: "Pad_" id "KnobOffset", PropertyName: "X", Value: String(nx * maxR * factor)},
            {ControlName: "Pad_" id "KnobOffset", PropertyName: "Y", Value: String(ny * maxR * factor)}
        ])
    }

    _UpdateAnalogVisuals() {
        if (!IsObject(this.ui))
            return
        logUi := this.HasProp("_joyLogUi") && this._joyLogUi
        if (logUi)
            this._JoyLog("_UpdateAnalogVisuals begin")
        for id, layout in this._stickLayout {
            if (layout.kind == "stick") {
                a1 := (id == "AxisLS") ? "LX" : "RX"
                a2 := (id == "AxisLS") ? "LY" : "RY"
                vx := 0, vy := 0
                if (this.AxisMap.Has(a1) || this.AxisMap.Has(a2)) {
                    vx := this.AxisMap.Get(a1, 0) / 100.0
                    vy := -this.AxisMap.Get(a2, 0) / 100.0
                }
                this._CenterStickKnob(id, vx, vy)
            } else {
                name := (id == "AxisLT") ? "LT" : "RT"
                v := this.AxisMap.Has(name) ? this.AxisMap.Get(name, 0) : 0
                innerH := layout.HasProp("innerH") ? layout.innerH : (layout.h - 3)
                fillH := (v <= 0) ? 0 : Integer(Round(innerH * v / 100.0))
                if (fillH > innerH)
                    fillH := innerH
                clipName := "Pad_" id "FillClip"
                if (fillH <= 0) {
                    this.ui.Update(clipName, "Height", "0")
                    this.ui.Update(clipName, "Visibility", "Collapsed")
                } else {
                    this.ui.Update(clipName, "Visibility", "Visible")
                    this.ui.Update(clipName, "Height", String(fillH))
                }
                this.ui.Update("Pad_" id "Label", "Text", layout.label)
            }
        }
        if (logUi)
            this._JoyLog("_UpdateAnalogVisuals end")
    }

    _IsAnalogId(id) {
        if (id == "AxisLS" || id == "AxisRS")
            return true
        if ((id == "AxisLT" || id == "AxisRT") && !this._LtRtAsButton())
            return true
        return false
    }

    _AnalogSelected(id) {
        if (id == "AxisLS")
            return this.AxisMap.Has("LX") || this.AxisMap.Has("LY")
        if (id == "AxisRS")
            return this.AxisMap.Has("RX") || this.AxisMap.Has("RY")
        if (id == "AxisLT")
            return this.AxisMap.Has("LT")
        if (id == "AxisRT")
            return this.AxisMap.Has("RT")
        return false
    }

    _ClearAnalogGroup(id) {
        if (id == "AxisLS") {
            if (this.AxisMap.Has("LX"))
                this.AxisMap.Delete("LX")
            if (this.AxisMap.Has("LY"))
                this.AxisMap.Delete("LY")
        } else if (id == "AxisRS") {
            if (this.AxisMap.Has("RX"))
                this.AxisMap.Delete("RX")
            if (this.AxisMap.Has("RY"))
                this.AxisMap.Delete("RY")
        } else if (id == "AxisLT" && this.AxisMap.Has("LT"))
            this.AxisMap.Delete("LT")
        else if (id == "AxisRT" && this.AxisMap.Has("RT"))
            this.AxisMap.Delete("RT")
        if (this._axisGroup == id)
            this._axisGroup := ""
        if (this.AxisMap.Has("LX") || this.AxisMap.Has("LY"))
            this._axisGroup := "AxisLS"
        else if (this.AxisMap.Has("RX") || this.AxisMap.Has("RY"))
            this._axisGroup := "AxisRS"
        else if (this.AxisMap.Has("LT"))
            this._axisGroup := "AxisLT"
        else if (this.AxisMap.Has("RT"))
            this._axisGroup := "AxisRT"
        if (!IsObject(this._joyStickOff))
            this._joyStickOff := Map()
        this._joyStickOff[id] := true
    }

    _DpadSet() {
        return Map("上", true, "下", true, "左", true, "右", true, "无方向", true)
    }

    OnPadButtonClick(id, *) {
        this._JoyLog("button Click id=" id " ignore=" this._ignoreClick)
        this.OnPadClick(id)
    }

    OnPadClick(id, *) {
        this._joyClickSeq += 1
        started := A_TickCount
        this._JoyLog("OnPadClick " id " selected=" this.CheckedArr.Length " axes=" this.AxisMap.Count " ignore=" this._ignoreClick " live=" (this.HasProp("_joyLiveClick") && this._joyLiveClick))
        if (!this._UiAlive())
            return
        if (this._ignoreClick && !(this.HasProp("_joyLiveClick") && this._joyLiveClick))
            return
        if (!(this.HasProp("_joyLiveClick") && this._joyLiveClick)) {
            this._ignoreClick := true
            this._DeferClickReset(200)
        }
        if (this._IsAnalogId(id)) {
            if (this._AnalogSelected(id)) {
                this._JoyLog("OnPadClick analog off " id)
                this._ClearAnalogGroup(id)
                this._SyncAnalogRowVis()
                this._UpdateAnalogVisuals()
                this._RefreshPadHighlight()
                this.Refresh()
                this._JoyLog("OnPadClick analog off done " id)
                return
            }
            if (IsObject(this._joyStickOff) && this._joyStickOff.Has(id))
                this._joyStickOff.Delete(id)
            this._axisGroup := id
            if (id == "AxisLS") {
                this.AxisMap["LX"] := 100
                this.AxisMap["LY"] := 0
            } else if (id == "AxisRS") {
                this.AxisMap["RX"] := 100
                this.AxisMap["RY"] := 0
            } else if (id == "AxisLT")
                this.AxisMap["LT"] := 100
            else if (id == "AxisRT")
                this.AxisMap["RT"] := 100
            this._JoyLog("OnPadClick analog " id)
            this._SyncAxisControls()
            this._RefreshPadHighlight()
            this.Refresh()
            this._JoyLog("OnPadClick analog done " id)
            return
        }

        found := 0
        for i, v in this.CheckedArr {
            if (v == id) {
                found := i
                break
            }
        }
        dpad := this._DpadSet()
        if (found) {
            this.CheckedArr.RemoveAt(found)
            if (!IsObject(this._joyUserOff))
                this._joyUserOff := Map()
            this._joyUserOff[id] := true
        } else {
            if (IsObject(this._joyUserOff) && this._joyUserOff.Has(id))
                this._joyUserOff.Delete(id)
            if (dpad.Has(id)) {
                i := this.CheckedArr.Length
                while (i >= 1) {
                    if (dpad.Has(this.CheckedArr[i]))
                        this.CheckedArr.RemoveAt(i)
                    i--
                }
            }
            this.CheckedArr.Push(id)
        }
        this._JoyLog("OnPadClick digital " id " found=" found " selected=" this.CheckedArr.Length " highlight begin")
        this._RefreshPadHighlight()
        this.Refresh()
        this._JoyLog("OnPadClick digital done " id " elapsed=" (A_TickCount - started) "ms command=" this.CommandStr)
    }

    _RefreshPadHighlight() {
        if (!this._UiAlive())
            return
        this._JoyLog("_RefreshPadHighlight begin")
        selected := Map()
        for v in this.CheckedArr
            selected[v] := true
        if (this.AxisMap.Has("LX") || this.AxisMap.Has("LY"))
            selected["AxisLS"] := true
        if (this.AxisMap.Has("RX") || this.AxisMap.Has("RY"))
            selected["AxisRS"] := true
        if (this.AxisMap.Has("LT"))
            selected["AxisLT"] := true
        if (this.AxisMap.Has("RT"))
            selected["AxisRT"] := true
        for name, id in this._btnKeyMap {
            on := selected.Has(id)
            if (id == "AxisLS")
                on := on || selected.Has("LS")
            else if (id == "AxisRS")
                on := on || selected.Has("RS")
            else if (id == "AxisLT")
                on := on || selected.Has("LT")
            else if (id == "AxisRT")
                on := on || selected.Has("RT")
            this._JoyLog("highlight begin name=" name " on=" on, RMT_LV_DEBUG)
            try {
                if (id == "AxisLS" || id == "AxisRS") {
                    knobName := "Pad_" id "KnobFill"
                    tagName := "Pad_" id "Tag"
                    this.ui.Update(knobName, "Fill", on ? this.SelectColor : "{DynamicResource ControlBg}")
                    this.ui.Update(knobName, "Stroke", on ? this._selBorder : "{DynamicResource ControlBorder}")
                    this.ui.Update(tagName, "Foreground", on ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}")
                } else if (id == "AxisLT" || id == "AxisRT") {
                    bgName := "Pad_" id "Bg"
                    this.ui.Update(bgName, "BorderBrush", on ? this._selBorder : "{DynamicResource ControlBorder}")
                } else {
                    defBg := this._btnDefBg.Get(name, "{DynamicResource ControlBg}")
                    defBd := this._btnDefBd.Get(name, "{DynamicResource ControlBorder}")
                    this.ui.Update(name, "Background", on ? this.SelectColor : defBg)
                    this.ui.Update(name, "Foreground", on ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}")
                    this.ui.Update(name, "BorderBrush", on ? this._selBorder : defBd)
                    this.ui.Update(name, "BorderThickness", "1.5")

                }
                this._JoyLog("highlight end name=" name, RMT_LV_DEBUG)
            } catch as e {
                this._JoyLog("HL FAIL " name " id=" id " " e.Message " L" e.Line, RMT_LV_ERROR)
            }
        }
        this._JoyLog("_RefreshPadHighlight end")
    }

    _SyncAxisControls() {
        if (!this._UiAlive() || this.AxisMap.Count == 0 || this._axisGroup == "")
            return
        this._JoyLog("_SyncAxisControls " this._axisGroup)
        wasSyncing := this._syncing
        this._syncing := true
        try {
            if (this._axisGroup == "AxisLS" || this._axisGroup == "AxisRS") {
                a1 := (this._axisGroup == "AxisLS") ? "LX" : "RX"
                a2 := (this._axisGroup == "AxisLS") ? "LY" : "RY"
                this.ui.Update("AxisTip1", "Text", a1)
                this.ui.Update("AxisTip2", "Text", a2)
                this.ui.Update("AxisSlider1", "Minimum", "-100")
                this.ui.Update("AxisSlider1", "Maximum", "100")
                this.ui.Update("AxisSlider2", "Minimum", "-100")
                this.ui.Update("AxisSlider2", "Maximum", "100")
                v1 := this.AxisMap.Get(a1, 100)
                v2 := this.AxisMap.Get(a2, 0)
                this.ui.Update("AxisSlider1", "Value", String(v1))
                this.ui.Update("AxisSlider2", "Value", String(v2))
                this.ui.Update("AxisVal1", "Text", String(v1))
                this.ui.Update("AxisVal2", "Text", String(v2))
            } else {
                a1 := (this._axisGroup == "AxisLT") ? "LT" : "RT"
                this.ui.Update("AxisTip1", "Text", a1)
                this.ui.Update("AxisSlider1", "Minimum", "0")
                this.ui.Update("AxisSlider1", "Maximum", "100")
                v1 := this.AxisMap.Get(a1, 100)
                this.ui.Update("AxisSlider1", "Value", String(v1))
                this.ui.Update("AxisVal1", "Text", String(v1))
            }
        } finally this._syncing := wasSyncing
        this._UpdateAnalogVisuals()
        this._JoyLog("_SyncAxisControls done")
    }

    _AxisNames() {
        if (this._axisGroup == "AxisLS")
            return ["LX", "LY"]
        if (this._axisGroup == "AxisRS")
            return ["RX", "RY"]
        if (this._axisGroup == "AxisLT")
            return ["LT"]
        if (this._axisGroup == "AxisRT")
            return ["RT"]
        return []
    }

    _ClampAxis(name, v) {
        if (!IsNumber(v))
            v := (name == "LT" || name == "RT" || name == "LX" || name == "RX") ? 100 : 0
        v := Integer(v)
        if (name == "LT" || name == "RT") {
            if (v < 0)
                return 0
            if (v > 100)
                return 100
            return v
        }
        if (v < -100)
            return -100
        if (v > 100)
            return 100
        return v
    }

    _StickVecLimit() {
        return 125
    }

    _ClampStickVector(x, y) {
        x := this._ClampAxis("LX", x)
        y := this._ClampAxis("LY", y)
        lim := this._StickVecLimit()
        len := Sqrt(x * x + y * y)
        if (len > lim && len > 0) {
            x := Round(x * lim / len)
            y := Round(y * lim / len)
            x := this._ClampAxis("LX", x)
            y := this._ClampAxis("LY", y)
        }
        return { x: x, y: y }
    }

    _StickFitOther(kept) {
        kept := Integer(kept)
        lim := this._StickVecLimit()
        rem := lim * lim - kept * kept
        if (rem <= 0)
            return 0
        return Integer(Sqrt(rem))
    }

    _NormalizeStickPair(keepName := "") {
        names := this._AxisNames()
        if (names.Length != 2)
            return
        xName := names[1], yName := names[2]
        x := this._ClampAxis(xName, this.AxisMap.Get(xName, 0))
        y := this._ClampAxis(yName, this.AxisMap.Get(yName, 0))
        if (keepName == yName) {
            maxX := this._StickFitOther(y)
            if (Abs(x) > maxX)
                x := (x < 0) ? -maxX : maxX
        } else {
            maxY := this._StickFitOther(x)
            if (Abs(y) > maxY)
                y := (y < 0) ? -maxY : maxY
        }
        this.AxisMap[xName] := x
        this.AxisMap[yName] := y
    }

    _ApplyAxisInput(which, raw) {
        names := this._AxisNames()
        if (which < 1 || which > names.Length)
            return
        name := names[which]
        this.AxisMap[name] := this._ClampAxis(name, raw)
        if (names.Length == 2)
            this._NormalizeStickPair(name)
        this._SyncAxisControls()
        this.Refresh()
    }

    OnAxisSlider(which, state, ctrl, *) {
        if (this._syncing || this._axisGroup == "")
            return
        raw := state.Get(ctrl, "")
        if (IsNumber(raw))
            this._ApplyAxisInput(which, Round(Float(raw)))
    }

    OnAxisText(which, state, ctrl, *) {
        if (this._syncing || this._axisGroup == "")
            return
        raw := state.Get(ctrl, "")
        if (!IsNumber(raw))
            return
        this._ApplyAxisInput(which, raw)
    }

    OnAxisTextCommit(which, state, ctrl, *) {
        if (this._syncing || this._axisGroup == "")
            return
        raw := state.Get(ctrl, "")
        if (!IsNumber(raw)) {
            this._SyncAxisControls()
            return
        }
        this._ApplyAxisInput(which, raw)
    }

    ClearAll(*) {
        this.Mode := "digital"
        this.CheckedArr := []
        this.AxisMap := Map()
        this._axisGroup := ""
        this._RefreshPadHighlight()
        this.Refresh()
    }

    Init(cmd) {
        cmd := RMTParseErrHandle(cmd).cmd
        cmd := JoyLegacyKeyToJoyCmd(cmd)
        this.Mode := "digital"
        this.CheckedArr := []
        this.AxisMap := Map()
        this._axisGroup := ""
        this.ui.Update("HoldTimeCon", "Text", "100")
        this.ui.Update("KeyCountCon", "Text", "1")
        this.ui.Update("PerIntervalCon", "Text", "200")
        this._SetKeyType(GetLang("点击"))

        paramArr := cmd != "" ? SplitCommand(cmd) : []
        if (paramArr.Length < 2) {
            this.CheckedArr := ["A"]
            this._RefreshPadHighlight()
            this.Refresh()
            return
        }

        typeWords := Map(GetLang("按下"), true, GetLang("松开"), true, GetLang("点击"), true)
        i := 2
        while (i <= paramArr.Length) {
            p := paramArr[i]
            if (RegExMatch(p, "^(LX|LY|RX|RY|LT|RT):(-?[0-9]+)$", &m)) {
                this.AxisMap[m[1]] := Integer(m[2])
            } else if (typeWords.Has(p)) {
                this._SetKeyType(p)
                if (i + 1 <= paramArr.Length)
                    this.ui.Update("HoldTimeCon", "Text", paramArr[i + 1])
                if (i + 2 <= paramArr.Length)
                    this.ui.Update("KeyCountCon", "Text", paramArr[i + 2])
                if (i + 3 <= paramArr.Length)
                    this.ui.Update("PerIntervalCon", "Text", paramArr[i + 3])
                else if (i + 2 <= paramArr.Length && paramArr[i + 2] != 1)
                    this.ui.Update("PerIntervalCon", "Text", "0")
                break
            } else {
                for short in StrSplit(StrReplace(p, "+", "⎖"), "⎖") {
                    short := Trim(short)
                    if (short != "")
                        this.CheckedArr.Push(JoyInternalToShort(short))
                }
            }
            i++
        }

        this._ApplyLtRtMode()
        if (this.AxisMap.Count > 0) {
            if (this.AxisMap.Has("LX") || this.AxisMap.Has("LY"))
                this._axisGroup := "AxisLS"
            else if (this.AxisMap.Has("RX") || this.AxisMap.Has("RY"))
                this._axisGroup := "AxisRS"
            else if (this.AxisMap.Has("LT"))
                this._axisGroup := "AxisLT"
            else if (this.AxisMap.Has("RT"))
                this._axisGroup := "AxisRT"
            this._NormalizeStickPair("")
            this._SyncAxisControls()
        }
        this._RefreshPadHighlight()
        this.Refresh()
    }

    _ApplyLtRtMode() {
        if (this._LtRtAsButton()) {
            for name in ["LT", "RT"] {
                if (!this.AxisMap.Has(name))
                    continue
                if (Integer(this.AxisMap[name]) > 0) {
                    found := false
                    for v in this.CheckedArr {
                        if (v == name) {
                            found := true
                            break
                        }
                    }
                    if (!found)
                        this.CheckedArr.Push(name)
                }
                this.AxisMap.Delete(name)
            }
            if (this._axisGroup == "AxisLT" || this._axisGroup == "AxisRT")
                this._axisGroup := ""
            return
        }
        kept := []
        for v in this.CheckedArr {
            if (v == "LT" || v == "RT") {
                if (!this.AxisMap.Has(v))
                    this.AxisMap[v] := 100
            } else {
                kept.Push(v)
            }
        }
        this.CheckedArr := kept
        if (this._axisGroup == "" && this.AxisMap.Has("LT"))
            this._axisGroup := "AxisLT"
        else if (this._axisGroup == "" && this.AxisMap.Has("RT"))
            this._axisGroup := "AxisRT"
    }

    _KeyTypeNames() => CmdEnumKeyActDisplayNames()

    _KeyTypeIndex() {
        v := IsObject(this.ui) ? this.ui.Query("KeyTypeCon>SelectedIndex") : ""
        return CmdEnumFromIndex(v, this._KeyTypeNames(), "点击")
    }

    _KeyTypeText() {
        return GetLang(this._KeyTypeIndex())
    }

    _SetKeyType(text) {
        items := GetLangArr(this._KeyTypeNames())
        idx := 1
        for i, it in items
            if (it == text)
                idx := i
        this.ui.Update("KeyTypeCon", "SelectedIndex", String(idx - 1))
    }

    _TypeHelpText() {
        str1 := GetLang("按下，松开是不消耗时间的，可以理解为瞬发")
        str2 := GetLang("按下后建议搭配一个松开，如果不松开再次按下，后续按下指令可能无效（卡键）")
        str3 := GetLang("点击时间小于200表现为点击， 大于250表现为长按")
        return Format("{}`n{}`n{}", str3, str1, str2)
    }

    OnChangeEditValue(*) {
        if ((this.HasProp("_loading") && this._loading) || !this._UiAlive())
            return
        this.Refresh()
    }

    UpdateCommandStr() {
        CommandStr := GetLang("手柄")
        order := ["LX", "LY", "RX", "RY", "LT", "RT"]
        for name in order {
            if (this.AxisMap.Has(name))
                CommandStr .= "_" name ":" this.AxisMap[name]
        }
        if (this.CheckedArr.Length > 0) {
            keys := ""
            for v in this.CheckedArr
                keys .= (keys == "" ? "" : "+") v
            CommandStr .= "_" keys
            CommandStr .= "_" this._KeyTypeText()
            if (this._KeyTypeIndex() == "点击") {
                CommandStr .= "_" this.ui.Query("HoldTimeCon")
                if (this.ui.Query("KeyCountCon") != 1) {
                    CommandStr .= "_" this.ui.Query("KeyCountCon")
                    if (this.ui.Query("PerIntervalCon") != 0)
                        CommandStr .= "_" this.ui.Query("PerIntervalCon")
                }
            }
        }
        this.CommandStr := CommandStr
    }

    Refresh() {
        if (!this._UiAlive())
            return
        this._JoyLog("Refresh begin")
        this.UpdateCommandStr()
        this._JoyLog("Refresh command built=" this.CommandStr)
        isClick := this._KeyTypeIndex() == "点击"
        isCount := isClick
        isInter := isCount && this.ui.Query("KeyCountCon") != 1

        this.ui.Update("HoldTimeBox", "Visibility", isClick ? "Visible" : "Collapsed")
        this.ui.Update("KeyCountBox", "Visibility", isCount ? "Visible" : "Collapsed")
        this.ui.Update("PerIntervalBox", "Visibility", isInter ? "Visible" : "Collapsed")
        this._JoyLog("Refresh vis+cmd")
        this._SyncAnalogRowVis()
        this._ShowCommandStr()
        this._UpdateAnalogVisuals()
        this._JoyLog("Refresh end")
    }

    _ShowCommandStr() {
        global MySoftData
        if (!this._UiAlive())
            return
        if (this.HasProp("_loading") && this._loading)
            return
        ui := this.ui
        try {
            disp := IsObject(MySoftData) ? MySoftData.FormatCmdJoyDisplay(this.CommandStr) : this.CommandStr
            full := (this.CommandStr == "")
                ? GetLang("当前指令：无")
                : Format("{}{}", GetLang("当前指令："), disp)
            xaml := this._CommandStrXaml(full)
            this._JoyLog("_ShowCommandStr len=" StrLen(xaml) " text=" full)
            if (this.ui != ui || this._closed)
                return
            ui.BatchUpdate([{ControlName: "CommandStrCon", PropertyName: "ClearItems", Value: ""},
                {ControlName: "CommandStrCon", PropertyName: "AddXamlItem", Value: xaml}])
            this._JoyLog("_ShowCommandStr done")
        } catch as e {
            this._JoyLog("_ShowCommandStr FAIL " e.Message " L" e.Line, RMT_LV_ERROR)
        }
    }

    _CommandGlyphKind(ch) {
        c := Ord(ch)
        if (c == 0x25B3 || c == 0x25B2 || c == 0xF13A || c == 0xF139 || c == 0xEA82 || c == 0xE768)
            return "tri"
        if (c == 0xE711 || c == 0xE8BB || c == 0xD7 || c == 0x2715)
            return "cross"
        if (c >= 0xE000 && c <= 0xF8FF)
            return "fluent"
        return ""
    }

    _CommandTextXaml(s) {
        return '<TextBlock Text="' this._EscapeXml(s) '" FontSize="15" VerticalAlignment="Center"'
            . ' Foreground="{DynamicResource TextMain}" FontFamily="' this._EscapeXml(this._CommandFont()) '"/>'
    }

    _CommandGlyphXaml(kind, ch) {
        fg := "{DynamicResource TextMain}"
        fam := (kind == "tri") ? "Segoe UI Symbol, Segoe UI" : this._FluentFont()
        return '<TextBlock Text="&#x' Format("{:X}", Ord(ch)) ';" FontSize="15" VerticalAlignment="Center" Margin="0,1,0,0"'
            . ' Foreground="' fg '" FontFamily="' this._EscapeXml(fam) '"/>'
    }

    _CommandStrXaml(text) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
        inner := "", buf := ""
        Loop Parse text {
            kind := this._CommandGlyphKind(A_LoopField)
            if (kind == "") {
                buf .= A_LoopField
                continue
            }
            if (buf != "") {
                inner .= this._CommandTextXaml(buf)
                buf := ""
            }
            inner .= this._CommandGlyphXaml(kind, A_LoopField)
        }
        if (buf != "")
            inner .= this._CommandTextXaml(buf)
        return '<StackPanel ' ns ' Orientation="Horizontal" VerticalAlignment="Center">' inner '</StackPanel>'
    }

    CheckIfValid() {
        if (this.AxisMap.Count == 0 && this.CheckedArr.Length == 0) {
            RmtDialog.Info(GetLang("请选择手柄按键或摇杆！"))
            return false
        }
        return !this.CheckedArr.Length || this._KeyTypeIndex() != "点击" || KeyGui.CheckClickParameters(this.ui)
    }

    OnSureBtnClick(*) {
        this.UpdateCommandStr()
        if (!this.CheckIfValid())
            return
        if (!RmtJoyOutputReady()) {
            RmtDialog.Info(RmtJoyDriverHelp())
            return
        }
        action := this.SureBtnAction
        action(this.CommandStr)
        this.OnGuiClose()
    }

    TriggerMacro(*) {
        if (!this.CheckIfValid())
            return
        this.UpdateCommandStr()
        RunEditorMacroPreview(this.CommandStr)
    }

    ToggleFunc(state) {
        if (state) {
            try Hotkey("!l", this.TriggerAction, "On")
        } else {
            try Hotkey("!l", this.TriggerAction, "Off")
        }
    }

    _OnLiveAnalogPicked() {
    }

    ; 诊断走日志中心并立即落盘，非法内存访问不会触发 AHK 的 catch/OnExit。
    ; 软件日志选择「信息」可记录完整点击链，「调试」另含逐控件刷新。
    _JoyLog(msg, level := RMT_LV_INFO) {
        try RMTLogDiag("手柄编辑", "session=" this._joySession " click=" this._joyClickSeq " tick=" A_TickCount " " msg, level)
    }

    _OnLiveButton(short) {
        this._JoyLog("_OnLiveButton " short)
        if (!IsObject(this.ui) || (this.HasProp("_closed") && this._closed))
            return
        if (this.HasProp("_joyUserOff") && IsObject(this._joyUserOff) && this._joyUserOff.Has(short)) {
            this._JoyLog("_OnLiveButton skip userOff " short)
            return
        }
        this._joyLiveClick := true
        try this.OnPadClick(short)
        catch as e
            this._JoyLog("_OnLiveButton OnPadClick FAIL " short " " e.Message " L" e.Line, RMT_LV_ERROR)
        finally this._joyLiveClick := false
        this._JoyLog("_OnLiveButton done " short)
    }

    _ApplyLiveStick(id, a1, a2, x, y) {
        if (!IsObject(this.ui) || (this.HasProp("_closed") && this._closed))
            return
        if (this.HasProp("_stickDrag") && this._stickDrag != "")
            return
        pair := this._ClampStickVector(x, y)
        x := pair.x
        y := pair.y
        if (Sqrt(x * x + y * y) < 20) {
            this._joyListenPrev[id] := false
            if (IsObject(this._joyStickOff) && this._joyStickOff.Has(id))
                this._joyStickOff.Delete(id)
            return
        }
        if (this.HasProp("_joyStickOff") && IsObject(this._joyStickOff) && this._joyStickOff.Has(id))
            return
        oldX := this.AxisMap.Get(a1, 0)
        oldY := this.AxisMap.Get(a2, 0)
        first := !this._joyListenPrev.Get(id, false)
        this.AxisMap[a1] := x
        this.AxisMap[a2] := y
        this._axisGroup := id
        this._NormalizeStickPair("")
        nx := this.AxisMap[a1]
        ny := this.AxisMap[a2]
        if (!first && nx == oldX && ny == oldY)
            return
        this._JoyLog("_ApplyLiveStick " id " " nx "," ny " first=" first)
        this._OnLiveAnalogPicked()
        try this._SyncAxisControls()
        if (first) {
            try this.UpdateCommandStr()
            try this._ShowCommandStr()
            try this._RefreshPadHighlight()
            try this.Refresh()
        }
        this._joyListenPrev[id] := true
        this._JoyLog("_ApplyLiveStick done " id)
    }

    _ApplyLiveTriggersExclusive(lt, rt) {
        if (this._LtRtAsButton())
            return
        lt := this._ClampAxis("LT", lt)
        rt := this._ClampAxis("RT", rt)
        lOn := lt >= 8
        rOn := rt >= 8
        if (!lOn && !rOn) {
            if (IsObject(this._joyStickOff)) {
                if (this._joyStickOff.Has("AxisLT"))
                    this._joyStickOff.Delete("AxisLT")
                if (this._joyStickOff.Has("AxisRT"))
                    this._joyStickOff.Delete("AxisRT")
            }
            return
        }
        if (lOn && (!rOn || lt >= rt))
            this._SetLiveTriggerOnly("LT", "AxisLT", lt)
        else
            this._SetLiveTriggerOnly("RT", "AxisRT", rt)
    }

    _SetLiveTriggerOnly(name, id, v) {
        if (!IsObject(this.ui) || (this.HasProp("_closed") && this._closed))
            return
        if (this.HasProp("_joyStickOff") && IsObject(this._joyStickOff) && this._joyStickOff.Has(id))
            return
        other := (name == "LT") ? "RT" : "LT"
        if (this.AxisMap.Has(other))
            this.AxisMap.Delete(other)
        first := !this._joyListenPrev.Get(id, false)
        if (!first && this.AxisMap.Has(name) && Abs(this.AxisMap[name] - v) < 2)
            return
        this.AxisMap[name] := v
        this._axisGroup := id
        this._OnLiveAnalogPicked()
        try this._SyncAxisControls()
        if (first) {
            try this.UpdateCommandStr()
            try this._ShowCommandStr()
            try this._RefreshPadHighlight()
            try this.Refresh()
        }
        this._joyListenPrev[id] := true
        this._joyListenPrev[(id == "AxisLT") ? "AxisRT" : "AxisLT"] := false
    }

    OnWindowLoad(*) {
        if (!this._UiAlive())
            return
        ui := this.ui
        try XamlWin.OnLoadTheme(ui)
        if (this.ui != ui || this._closed)
            return
        this.ToggleFunc(true)
        ; 打开编辑器后保留手柄自动选择。JoyPickerHook 自己负责边沿检测，
        ; 因此按住按键不会重复写入编辑状态。
        this._JoyLog("load attach begin")
        try JoyPickerHook.Attach(this)
        catch as e
            this._JoyLog("load attach FAIL " e.Message " L" e.Line, RMT_LV_ERROR)
        if (this.ui != ui || this._closed)
            return
        this._JoyLog("load attach done")
        this._loading := false
        try this._ShowCommandStr()
    }

    _StopJoyHook() {
        this._JoyLog("close stop hook")
        this._closed := true
        this._loading := false
        try JoyPickerHook.Detach(this)
        this._stickDrag := ""
        try SetTimer(this._stickTick, 0)
        try SetTimer(this._clickResetTimer, 0)
        this._stickTick := ""
        this._clickResetTimer := ""
        this._trigClick := ""
        this._ignoreClick := false
        try this.ToggleFunc(false)
    }

    OnWindowClosing(*) {
        if (this.HasProp("_closing") && this._closing) {
            this.ui := ""
            return
        }
        this._closing := true
        this._StopJoyHook()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
    }

    OnCancelClick(*) {
        this._CloseWindow()
    }

    _CloseWindow() {
        if (this.HasProp("_closing") && this._closing)
            return
        this._closing := true
        this._StopJoyHook()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        ui := this.ui
        this.ui := ""
        if (IsObject(ui)) {
            try ui.Update("Window", "Close", "")
        }
    }

    OnGuiClose() {
        this._CloseWindow()
    }
}

; JoyShortToInternal / JoyInternalToShort 已移到 Main\Util\JoyNameUtil.ahk（Worker 进程也要用）

IsJoyLegacyKeyCmd(cmd) {
    if (cmd == "")
        return false
    paramArr := SplitCommand(cmd)
    if (paramArr.Length < 1)
        return false
    SplitSerialTextAndNumbers(paramArr[1], &textOnly, &numbersOnly)
    if (GetCmdOnlyText(textOnly) != GetLang("按键"))
        return false
    keyName := ""
    if (numbersOnly != "") {
        try keyName := GetMacroCMDData(paramArr[1]).KeyName
    } else if (paramArr.Length >= 2) {
        keyName := paramArr[2]
    }
    return InStr(keyName, "Joy") || InStr(keyName, "Axis") || InStr(keyName, "Dpad")
}

JoyLegacyKeyToJoyCmd(cmd) {
    if (cmd == "")
        return cmd
    paramArr := SplitCommand(cmd)
    if (paramArr.Length < 1)
        return cmd
    SplitSerialTextAndNumbers(paramArr[1], &textOnly, &numbersOnly)
    if (GetCmdOnlyText(textOnly) == GetLang("手柄"))
        return cmd
    if (GetCmdOnlyText(textOnly) != GetLang("按键"))
        return cmd
    if (!IsJoyLegacyKeyCmd(cmd))
        return cmd

    keyName := ""
    ktype := GetLang("点击")
    hold := 100
    count := 1
    interval := 0
    axisCmd := ""
    if (numbersOnly != "") {
        Data := GetMacroCMDData(paramArr[1])
        keyName := Data.KeyName
        if (IsObject(Data) && Data.IsAxis && InStr(Data.KeyName, "JoyAxis")) {
            axisCmd := JoyInternalToShort(Data.KeyName) ":" (Data.HasOwnProp("AxisValue") ? Data.AxisValue : 0)
        } else {
            ktype := GetLang(CmdEnumKeyAct(Data.KeyType))
            hold := Data.HoldTime
            count := Data.Count
            interval := Data.IntervalTime
        }
    } else {
        keyName := paramArr[2]
        if (RegExMatch(keyName, "^(JoyAxisL[XY]|JoyAxisR[XY]|JoyAxisLT|JoyAxisRT):(-?[0-9]+)$", &am))
            axisCmd := SubStr(am[1], 8) ":" am[2]
        else {
            if (paramArr.Length >= 3)
                ktype := paramArr[3]
            if (paramArr.Length >= 4)
                hold := paramArr[4]
            if (paramArr.Length >= 5)
                count := paramArr[5]
            if (paramArr.Length >= 6)
                interval := paramArr[6]
        }
    }
    if (axisCmd != "")
        return GetLang("手柄") "_" axisCmd

    shorts := ""
    for part in StrSplit(keyName, "⎖") {
        s := JoyInternalToShort(part)
        shorts .= (shorts == "" ? "" : "+") s
    }
    out := GetLang("手柄") "_" shorts "_" ktype
    if (ktype == GetLang("点击")) {
        out .= "_" hold
        if (count != 1 && count != "1") {
            out .= "_" count
            if (interval != 0 && interval != "0")
                out .= "_" interval
        }
    }
    return out
}

; JoyCmdToPressKeyParts 已移到 Main\Util\JoyNameUtil.ahk（Worker 进程的 MacroUtil 也要调用）
