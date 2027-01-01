#Requires AutoHotkey v2.0

; =====================================================================
; 变量编辑器 —— XAML 迁移版（独立实现）
; 公开接口保持：ShowGui(cmd) / SureBtnAction / OwnerHwnd / ParentTile
; =====================================================================

class VariableGui {
    _playHotkeys := []

    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this.Data := ""
        this.SerialStr := ""
        this._charEditGui := ""      ; §21.3 字符变量编辑窗实例
    }

    ShowGui(cmd) {
        global MySoftData
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this.Init(cmd)      ; 在 Show 前设值（wpfHwnd 未建，BatchUpdate 入队，窗口创建时一起应用）
        this._ShowWindow()
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _VarScrollStyles() {
        return '<ControlTemplate x:Key="VarSbThumb" TargetType="Thumb">'
            . '<Border x:Name="bd" Background="{DynamicResource ControlBorder}" CornerRadius="3" Opacity="0.7" Margin="1"/>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="bd" Property="Opacity" Value="1"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate>'
            . '<Style x:Key="VarSbVertical" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Width" Value="8"/><Setter Property="MinWidth" Value="8"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="true">'
            . '<Track.Thumb><Thumb Template="{StaticResource VarSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
            . '<Style x:Key="VarThemedSV" TargetType="ScrollViewer">'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer"><Grid>'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/></Grid.ColumnDefinitions>'
            . '<ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Grid.Column="0" Margin="{TemplateBinding Padding}" Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" CanContentScroll="{TemplateBinding CanContentScroll}"/>'
            . '<ScrollBar x:Name="PART_VerticalScrollBar" Width="8" MinWidth="8" Grid.Column="1" Value="{TemplateBinding VerticalOffset}" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}" Style="{StaticResource VarSbVertical}"/>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        global MySoftData
        this._closed := false
        title := this.ParentTile GetLang("变量编辑器")
        this._title := title
        titleHeight := XAMLHost.CmdTitleBarHeight()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏：变量列表自带滚动并用 * 铺满；外层 BodyScroll 会把拉高变成留白 ===
        chrome := XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)

        ; 沿用公共标题栏的执行、手册顺序，在两者之间插入变量说明。
        info := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnSystemVarHelp", titleHeight, Chr(0xE946),
            "Visible", "{StaticResource TitleBarChromeButton}", XAMLHost.CmdChromeBtnWidth(), XAMLHost.CmdTitleGlyphSize())
        info.ToolTip(GetLang("系统变量说明")).SetProp("AutomationProperties.Name", GetLang("系统变量说明"))
            .VerticalAlignment("Center").Margin("0")
        buttons := chrome.Btns.Children()
        for i, button in buttons {
            if (button == chrome.Help) {
                buttons.InsertAt(i, buttons.Pop())
                break
            }
        }

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("16,8,16,12")
        body.Rows("36", "22", "*", "40")

        ; 行0：存在则不改 / 备注
        top := body.Add("Grid").Grid_Row(0).Cols(CmdEditorForm.PairColumns()*)
        CmdEditorForm.Label(top, "备注").Grid_Column(3).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontWeight("Bold")
        CmdEditorForm.TextBox(top, "RemarkCon", 26).Grid_Column(4).VerticalAlignment("Center")
        ignore := top.Add("CheckBox").Grid_Column(0).Grid_ColumnSpan(2).HorizontalAlignment("Left")
            .Name("IsIgnoreExist").Content(GetLang("如果变量存在则不改变数值"))
            .VerticalAlignment("Center").Margin("0,0,8,0").Padding("0").Foreground("{DynamicResource TextMain}")
        ignore.InjectResources(this._IgnoreExistStyle())

        ; 列标题放在外框上方，与滚动区预留的滚动条宽度对齐。
        body.Add("StackPanel").Grid_Row(1).Name("VarHeaderPanel").Margin("7,0,15,0")

        ; 行2：变量框随窗口高度伸缩；行多时在框内滚动
        ; 加号行放在 VarRowsPanel 外，ClearItems 重建行时不会拆掉添加钮（与运算编辑器一致）
        box := body.Add("Border").Grid_Row(2).Padding("0,4")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("4")
            .Background("{DynamicResource ControlBg}").SnapsToDevicePixels("True")
        sv := box.Add("ScrollViewer").MinHeight("0")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .Style("{StaticResource VarThemedSV}")
        varHost := sv.Add("StackPanel").Margin("6,0")
        varHost.Add("StackPanel").Name("VarRowsPanel")
        plusRow := varHost.Add("StackPanel").Orientation("Horizontal").Height(28).Margin("0,2,0,0")
            .HorizontalAlignment("Center")
        plusBtn := plusRow.Add("Button").Name("BtnAddVar").Width(22).Height(22).MinHeight(22).Padding("0")
            .Cursor("Hand").ToolTip(GetLang("添加变量"))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Content(Chr(0xE710))
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .HorizontalAlignment("Center").VerticalAlignment("Center")
        plusBtn.InjectResources(XamlFluentButtonStyle())

        ; 行3：确定
        btnRow := body.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow, "BtnOk")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, CmdEditorForm.Width, this.OwnerHwnd, Map("Height", 362))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', this._VarScrollStyles() . XamlFluentButtonStyle(true))

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnSystemVarHelp", "Click", XamlWin.BindCurrent(this, "OnSystemVarHelp"))
        BindCmdEditorChrome(this.ui, 10004, "#指令手册/变量", XamlWin.BindCurrent(this, "TriggerMacro"), "!l")
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("BtnAddVar", "Click", XamlWin.BindCurrent(this, "OnAddVarRow"))
        ; 行内 OpType/EditChar/DelRow 在 _RebuildRows / 增量追加时绑定
    }

    _ShowWindow() {
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
    }

    OnWindowClosing(state, ctrl, event) {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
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
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    ; 批量设置 ComboBox（把 ClearItems/AddXamlItem/Text 合并进 batch，最后一次性 BatchUpdate）
    _BatchSetCombo(batch, comboName, items, text) {
        text := GetVariableComboText(items, text)
        batch.Push({ControlName: comboName, PropertyName: "ClearItems", Value: ""})
        for it in items {
            if (it == "")
                continue
            batch.Push(CmdEditorForm.ComboItemUpdate(comboName, it))
        }
        batch.Push({ControlName: comboName, PropertyName: "Text", Value: text})
    }

    _UiOpIndex(i) {
        ot := (IsObject(this.Data) && this.Data.OperaTypeArr.Length >= i) ? this.Data.OperaTypeArr[i] : "赋值"
        return CmdEnumIndex(CmdEnumOpera(ot), CmdEnumVariableNames())
    }

    Init(cmd) {
        cmdArr := cmd != "" ? SplitCommand(cmd) : []
        this.SerialStr := cmdArr.Length >= 1 ? cmdArr[1] : AllocateCommandSerial("变量")
        this.Data := JSON.parse(JSON.stringify(GetMacroCMDData(this.SerialStr)), , false)

        this._EnsureVarDataLen()
        rows := this.Data.ToggleArr.Length
        Loop rows {
            row := rows - A_Index + 1
            if (!this.Data.ToggleArr[row])
                this._RemoveVarRow(row)
        }
        this._EnsureVarDataLen()
        this._autoRemark := ReadCommandAutoRemark(this.Data, this._GenerateRemark.Bind(this))
        this._RebuildRows()
        batch := []
        batch.Push({ControlName: "RemarkCon", PropertyName: "Text", Value: cmdArr.Length >= 2 ? cmdArr[2] : ""})
        batch.Push({ControlName: "IsIgnoreExist", PropertyName: "IsChecked", Value: this.Data.IsIgnoreExist ? "True" : "False"})
        this.ui.BatchUpdate(batch)
    }

    ; ---------- §15.2 动态行区 ----------

    ; 保证 6 个并行数组长度一致且至少 1 行（兼容旧配置 4 行/缺字段）
    _EnsureVarDataLen() {
        if (!IsObject(this.Data)) {
            this.Data := VariableData()
            this.Data.SerialStr := this.SerialStr
        }
        if (this.Data.ToggleArr.Length == 0) {
            this.Data.ToggleArr := [1]
            this.Data.OperaTypeArr := ["赋值"]
            this.Data.VariableArr := ["Data1"]
            this.Data.CopyVariableArr := ["0"]
            this.Data.MinVariableArr := ["0"]
            this.Data.MaxVariableArr := ["10"]
        }
        n := this.Data.ToggleArr.Length
        while (this.Data.OperaTypeArr.Length < n)
            this.Data.OperaTypeArr.Push("赋值")
        while (this.Data.VariableArr.Length < n)
            this.Data.VariableArr.Push("Data" (this.Data.VariableArr.Length + 1))
        while (this.Data.CopyVariableArr.Length < n)
            this.Data.CopyVariableArr.Push("0")
        while (this.Data.MinVariableArr.Length < n)
            this.Data.MinVariableArr.Push("0")
        while (this.Data.MaxVariableArr.Length < n)
            this.Data.MaxVariableArr.Push("10")
        while (this.Data.OperaTypeArr.Length > n)
            this.Data.OperaTypeArr.RemoveAt(this.Data.OperaTypeArr.Length)
        while (this.Data.VariableArr.Length > n)
            this.Data.VariableArr.RemoveAt(this.Data.VariableArr.Length)
        while (this.Data.CopyVariableArr.Length > n)
            this.Data.CopyVariableArr.RemoveAt(this.Data.CopyVariableArr.Length)
        while (this.Data.MinVariableArr.Length > n)
            this.Data.MinVariableArr.RemoveAt(this.Data.MinVariableArr.Length)
        if (!this.Data.HasOwnProp("ValueTypeArr") || !(this.Data.ValueTypeArr is Array))
            this.Data.ValueTypeArr := []
        while (this.Data.ValueTypeArr.Length < n)
            this.Data.ValueTypeArr.Push("")
        while (this.Data.MaxVariableArr.Length > n)
            this.Data.MaxVariableArr.RemoveAt(this.Data.MaxVariableArr.Length)
        while (this.Data.ValueTypeArr.Length > n)
            this.Data.ValueTypeArr.RemoveAt(this.Data.ValueTypeArr.Length)
    }

    _IconBtnXml(name, glyph, tip, vis := "Visible", col := "", margin := "") {
        colAttr := col != "" ? ' Grid.Column="' col '"' : ""
        marAttr := margin != "" ? ' Margin="' margin '"' : ""
        ; 删除类图标用错误色，与新增等中性操作区分开。
        isDanger := InStr(glyph, "E74D") ? true : false
        fg := isDanger ? "{DynamicResource ErrorColor}" : "{DynamicResource TextMain}"
        return '<Button Name="' name '"' colAttr marAttr ' Width="22" Height="22" MinHeight="22" Padding="0" Cursor="Hand"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Content="' glyph '"'
            . ' ToolTip="' this._EscapeXml(tip) '" Visibility="' vis '"'
            . ' Foreground="' fg '" Background="{DynamicResource ControlBg}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"'
            . ' HorizontalAlignment="Center" VerticalAlignment="Center">'
            . XamlFluentButtonStyleElement() '</Button>'
    }

    _IgnoreExistStyle() {
        return '<Style TargetType="CheckBox"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">'
            . '<StackPanel Orientation="Horizontal" Background="Transparent">'
            . '<Border x:Name="Box" Width="17" Height="17" CornerRadius="3" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" Background="{DynamicResource InputBg}">'
            . '<TextBlock x:Name="Check" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed" Foreground="{DynamicResource ActionText}"/></Border>'
            . '<ContentPresenter Margin="4,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/></StackPanel>'
            . '<ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Check" Property="Visibility" Value="Visible"/><Setter TargetName="Box" Property="Background" Value="{DynamicResource ActionBg}"/></Trigger>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _VarColumnsXml() {
        return '<Grid.ColumnDefinitions><ColumnDefinition Width="1.3*"/><ColumnDefinition Width="8"/>'
            . '<ColumnDefinition Width="90"/><ColumnDefinition Width="8"/>'
            . '<ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/>'
            . '<ColumnDefinition Width="8"/><ColumnDefinition Width="22"/></Grid.ColumnDefinitions>'
    }

    ; 标题只取决于第一行；各行独立切换值或随机范围，共用相同总宽度。
    _VarHeaderXml(random) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
        label := ' TextAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}"/>'
        xml := '<Grid ' ns ' Height="22">' this._VarColumnsXml()
            . '<TextBlock Grid.Column="0" Text="' GetLang("新变量") '"' label
            . '<TextBlock Grid.Column="2" Text="' GetLang("类型") '"' label
        if (random)
            xml .= '<TextBlock Grid.Column="4" Text="' GetLang("最小值") '"' label
                . '<TextBlock Grid.Column="6" Text="' GetLang("最大值") '"' label
        else
            xml .= '<TextBlock Grid.Column="4" Grid.ColumnSpan="3" Text="' GetLang("值") '"' label
        return xml '</Grid>'
    }

    static ValueTypeCodes := ["", "str", "int", "float", "arr"]

    static _ValueTypeIconXml(code) {
        c := '{DynamicResource TextMain}'
        switch code {
            case "":
                ; 自动：环形双箭头 + 中间闪电（纯矢量）
                return '<Viewbox Width="20" Height="20" VerticalAlignment="Center"><Canvas Width="24" Height="24">'
                    . '<Path Data="M6,9.5 A6.5,6.5 0 0,1 18,7.5" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '<Path Data="M15.2,4.6 L18.4,7.6 L14.8,8.5" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path Data="M18,14.5 A6.5,6.5 0 0,1 6,16.5" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '<Path Data="M8.8,19.4 L5.6,16.4 L9.2,15.5" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path Data="M12.9,7.5 L9.4,12.5 L12.1,12.5 L11.1,16.5 L14.6,11.5 L11.9,11.5 Z" Fill="' c '"/>'
                    . '</Canvas></Viewbox>'
            case "str":
                ; 字符串：四角框 + Aa（纯矢量，不依赖字体缩放）
                return '<Viewbox Width="20" Height="20" VerticalAlignment="Center"><Canvas Width="24" Height="24">'
                    . '<Path Data="M2.5,8 L2.5,3.5 L7,3.5 M17,3.5 L21.5,3.5 L21.5,8 M21.5,16 L21.5,20.5 L17,20.5 M7,20.5 L2.5,20.5 L2.5,16" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '<Path Data="M6,16.5 L8.8,7.5 L11.6,16.5 M7,13.5 L10.6,13.5" Stroke="' c '" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path Data="M13.8,11.8 C14.5,10.5 17.5,10.5 17.6,12.4 L17.6,16.5 M17.6,13.6 C15,13.4 13.5,14.2 13.5,15.3 C13.5,16.4 15.6,17 17.6,15.7" Stroke="' c '" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '</Canvas></Viewbox>'
            case "int":
                ; 整数：圆角方框 + 123（纯矢量，不依赖字体缩放）
                return '<Viewbox Width="20" Height="20" VerticalAlignment="Center"><Canvas Width="24" Height="24">'
                    . '<Rectangle Canvas.Left="1.5" Canvas.Top="4" Width="21" Height="16" RadiusX="3.5" RadiusY="3.5" Stroke="' c '" StrokeThickness="1.9"/>'
                    . '<Path Data="M5.5,9.8 L7,8.5 L7,15.5" Stroke="' c '" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path Data="M10.2,10 C10.4,8.6 13.4,8.6 13.4,10.3 C13.4,12 10.2,13.6 10.2,15.5 L13.8,15.5" Stroke="' c '" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path Data="M16.2,9.2 C17.5,8 19.6,8.8 19.6,10.2 C19.6,11.3 18.6,11.9 17.5,11.9 C18.8,11.9 19.8,12.7 19.8,13.9 C19.8,15.5 17.5,16.2 16,14.8" Stroke="' c '" StrokeThickness="1.7" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '</Canvas></Viewbox>'
            case "float":
                ; 浮点数：圆角方框 + 0.5（纯矢量，不依赖字体缩放）
                return '<Viewbox Width="20" Height="20" VerticalAlignment="Center"><Canvas Width="24" Height="24">'
                    . '<Rectangle Canvas.Left="1.5" Canvas.Top="4" Width="21" Height="16" RadiusX="3.5" RadiusY="3.5" Stroke="' c '" StrokeThickness="1.9"/>'
                    . '<Ellipse Canvas.Left="5.2" Canvas.Top="8.5" Width="4.4" Height="7" Stroke="' c '" StrokeThickness="1.6"/>'
                    . '<Ellipse Canvas.Left="11.2" Canvas.Top="14" Width="1.9" Height="1.9" Fill="' c '"/>'
                    . '<Path Data="M18.4,8.7 L15,8.7 L14.8,11.6 C16.2,11 18.6,11.7 18.6,13.5 C18.6,15.3 16.4,16.1 14.6,15" Stroke="' c '" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '</Canvas></Viewbox>'
            case "arr":
                ; 数组：方括号 + 2x2 方格 + 底线（纯矢量）
                return '<Viewbox Width="20" Height="20" VerticalAlignment="Center"><Canvas Width="24" Height="24">'
                    . '<Path Data="M6,3 L3,3 L3,21 L6,21 M18,3 L21,3 L21,21 L18,21" Stroke="' c '" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '<Rectangle Canvas.Left="7" Canvas.Top="5" Width="4" Height="4" RadiusX="0.8" RadiusY="0.8" Stroke="' c '" StrokeThickness="1.5"/>'
                    . '<Rectangle Canvas.Left="13" Canvas.Top="5" Width="4" Height="4" RadiusX="0.8" RadiusY="0.8" Stroke="' c '" StrokeThickness="1.5"/>'
                    . '<Rectangle Canvas.Left="7" Canvas.Top="11" Width="4" Height="4" RadiusX="0.8" RadiusY="0.8" Stroke="' c '" StrokeThickness="1.5"/>'
                    . '<Rectangle Canvas.Left="13" Canvas.Top="11" Width="4" Height="4" RadiusX="0.8" RadiusY="0.8" Stroke="' c '" StrokeThickness="1.5"/>'
                    . '<Line X1="7" Y1="18.5" X2="17" Y2="18.5" Stroke="' c '" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                    . '</Canvas></Viewbox>'
        }
        return ""
    }

    static _ValueTypeDefs() => [
        {code: "", label: GetLang("自动")},
        {code: "str", label: GetLang("字符串")},
        {code: "int", label: GetLang("整数")},
        {code: "float", label: GetLang("浮点数")},
        {code: "arr", label: GetLang("数组")}
    ]

    static _ValueTypeIndex(code) {
        for i, v in VariableGui.ValueTypeCodes {
            if (v == code)
                return i - 1
        }
        return 0
    }

    _VarRowXml(i) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        opItems := ""
        for type in GetLangArr(CmdEnumVariableNames())
            opItems .= '<ComboBoxItem Content="' this._EscapeXml(type) '"/>'
        valTypeItems := ""
        for def in VariableGui._ValueTypeDefs() {
            escLabel := this._EscapeXml(def.label)
            valTypeItems .= '<ComboBoxItem ToolTip="' escLabel '">'
                . '<StackPanel Orientation="Horizontal" VerticalAlignment="Center">'
                . VariableGui._ValueTypeIconXml(def.code)
                . '<TextBlock Text="' escLabel '" Margin="6,0,0,0" VerticalAlignment="Center">'
                . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding IsVisible, RelativeSource={RelativeSource AncestorType=ComboBoxItem}}" Value="True">'
                . '<Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers></Style></TextBlock.Style>'
                . '</TextBlock></StackPanel></ComboBoxItem>'
        }
        combo := ' Height="26" MinHeight="26" VerticalAlignment="Center" VerticalContentAlignment="Center"'
            . ' Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}"'
            . ' BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"'
        type := CmdEnumOpera(this.Data.OperaTypeArr[i])
        random := type == "随机数值"
        copyOn := type == "赋值" || type == "系统" || type == "时间"
        isAssign := type == "赋值"
        randomVisibility := random ? "Visible" : "Collapsed"
        ; 跨列值区域随列宽伸展，右侧留出布局取整余量，避免边框裁切。
        return '<Grid ' ns ' Height="32">' this._VarColumnsXml()
            . '<Grid Grid.Column="0" Name="VarCell' i '">'
            . '<ComboBox Name="Var' i '" IsEditable="True"' combo '/></Grid>'
            . '<ComboBox Grid.Column="2" Name="OpType' i '"' combo '>' opItems '</ComboBox>'
            . '<Grid Grid.Column="4" Name="CopyCell' i '" Grid.ColumnSpan="3" Margin="0,0,1,0" Visibility="' (random ? "Collapsed" : "Visible") '">'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<ComboBox Name="Copy' i '" IsEditable="True" Visibility="' (copyOn ? "Visible" : "Hidden") '"' combo '/>'
            . '<ComboBox Grid.Column="1" Name="ValueType' i '" Width="52" Margin="6,0,0,0" ToolTip="' this._EscapeXml(GetLang("类型")) '" Visibility="' (isAssign ? "Visible" : "Collapsed") '"' combo '>' valTypeItems '</ComboBox>'
            . '<TextBlock Name="HintCopy' i '" Text="—" Visibility="' (copyOn ? "Hidden" : "Visible") '" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/>'
            . this._IconBtnXml("EditChar" i, "&#xE70F;", GetLang("编辑"), isAssign ? "Visible" : "Collapsed", "2", "8,0,0,0")
            . '</Grid>'
            . '<Grid Grid.Column="4" Name="MinCell' i '" Visibility="' randomVisibility '">'
            . '<ComboBox Name="Min' i '" IsEditable="True"' combo '/></Grid>'
            . '<Grid Grid.Column="6" Name="MaxCell' i '" Visibility="' randomVisibility '">'
            . '<ComboBox Name="Max' i '" IsEditable="True"' combo '/></Grid>'
            . this._IconBtnXml("DelRow" i, "&#xE74D;", GetLang("删除该变量"), "Visible", "8")
            . '</Grid>'
    }

    static MaxVarRows := 80

    ; 重建全部行：ClearItems + 注入 + 绑定事件 + 填值（加号在 VarRowsPanel 外）
    _RebuildRows() {
        if (!IsObject(this.ui))
            return
        this._EnsureVarDataLen()
        NormalizeVariableAssignmentRows(this.Data)
        random := CmdEnumOpera(this.Data.OperaTypeArr[1]) == "随机数值"
        batch := []
        batch.Push({ControlName: "VarHeaderPanel", PropertyName: "ClearItems", Value: ""})
        batch.Push({ControlName: "VarHeaderPanel", PropertyName: "AddXamlItem", Value: this._VarHeaderXml(random)})
        batch.Push({ControlName: "VarRowsPanel", PropertyName: "ClearItems", Value: ""})
        loop this.Data.ToggleArr.Length
            batch.Push({ControlName: "VarRowsPanel", PropertyName: "AddXamlItem", Value: this._VarRowXml(A_Index)})
        this.ui.BatchUpdate(batch)
        this._BindRowEvents()
        this._FillRows()
    }

    ; 动态注入控件的行事件：清旧回调再挂（AddXamlItem 之后才可绑定）
    _Bind(name, evt, cb) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(evt))
            this.ui.events[name][evt] := []
        this.ui.OnEvent(name, evt, cb)
        this.ui.BindEventBatched(name, evt)
    }

    _BindRowEvents(fromIdx := 1, toIdx := 0) {
        if (toIdx <= 0)
            toIdx := this.Data.ToggleArr.Length
        loop (toIdx - fromIdx + 1) {
            i := fromIdx + A_Index - 1
            this._Bind("OpType" i, "SelectionChanged", XamlWin.BindCurrent(this, "OnRefresh", i))
            this._Bind("EditChar" i, "Click", XamlWin.BindCurrent(this, "OnClickEditChar", i))
            this._Bind("DelRow" i, "Click", XamlWin.BindCurrent(this, "OnDelVarRow", i))
        }
    }

    _FillRows(fromIdx := 1, toIdx := 0) {
        if (!IsObject(this.ui))
            return
        if (toIdx <= 0)
            toIdx := this.Data.ToggleArr.Length
        batch := []
        loop (toIdx - fromIdx + 1) {
            i := fromIdx + A_Index - 1
            this._BatchSetCombo(batch, "Var" i, GetGuiVarArr(), GetLang(this.Data.VariableArr[i]))
            batch.Push({ControlName: "OpType" i, PropertyName: "SelectedIndex", Value: String(this._UiOpIndex(i))})
            copyVal := this.Data.CopyVariableArr[i]
            this._BatchSetCombo(batch, "Copy" i, this.GetGuiVarArrByType(CmdEnumFromIndex(this._UiOpIndex(i), CmdEnumVariableNames())), TranslateBuiltinVarReferences(copyVal, true))
            valType := (this.Data.HasOwnProp("ValueTypeArr") && this.Data.ValueTypeArr.Has(i)) ? this.Data.ValueTypeArr[i] : ""
            batch.Push({ControlName: "ValueType" i, PropertyName: "SelectedIndex", Value: String(VariableGui._ValueTypeIndex(valType))})
            this._BatchSetCombo(batch, "Min" i, VariableInputItems("number"), GetLang(this.Data.MinVariableArr[i]))
            this._BatchSetCombo(batch, "Max" i, VariableInputItems("number"), GetLang(this.Data.MaxVariableArr[i]))
        }
        if (batch.Length)
            this.ui.BatchUpdate(batch)
    }

    ; 添加一行：只追加末行，避免整表 Clear+重填把 IPC 撑爆/超时后弹出空报错
    OnAddVarRow(state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        try {
            if (this.Data.ToggleArr.Length >= VariableGui.MaxVarRows) {
                RmtDialog.Info(Format(GetLang("最多添加 {1} 个变量"), VariableGui.MaxVarRows))
                return
            }
            if (!this._ReadVariableRows())
                return
            n := this.Data.ToggleArr.Length + 1
            this.Data.ToggleArr.Push(1)
            this.Data.OperaTypeArr.Push("赋值")
            this.Data.VariableArr.Push("Data" n)
            this.Data.CopyVariableArr.Push("0")
            this.Data.MinVariableArr.Push("0")
            this.Data.MaxVariableArr.Push("10")
            this.Data.ValueTypeArr.Push("")
            this.ui.Update("VarRowsPanel", "AddXamlItem", this._VarRowXml(n))
            this._BindRowEvents(n, n)
            this._FillRows(n, n)
        } catch as e {
            msg := ""
            try msg := Trim(String(e.Message))
            if (msg == "")
                try msg := Trim(String(e.What))
            if (msg == "")
                msg := GetLang("添加变量失败，请稍后重试。")
            RmtDialog.Info(msg)
        }
    }

    OnDelVarRow(n, state := "", ctrl := "", event := "") {
        if (!IsObject(this.ui))
            return
        if (this.Data.ToggleArr.Length <= 1) {
            RmtDialog.Info(GetLang("至少保留一个变量"))
            return
        }
        if (n > this.Data.ToggleArr.Length || !this._ReadVariableRows())
            return
        this._RemoveVarRow(n)
        this._RebuildRows()
    }

    _RemoveVarRow(n) {
        this.Data.ToggleArr.RemoveAt(n)
        this.Data.OperaTypeArr.RemoveAt(n)
        this.Data.VariableArr.RemoveAt(n)
        this.Data.CopyVariableArr.RemoveAt(n)
        this.Data.MinVariableArr.RemoveAt(n)
        this.Data.MaxVariableArr.RemoveAt(n)
        if (this.Data.HasOwnProp("ValueTypeArr") && this.Data.ValueTypeArr.Has(n))
            this.Data.ValueTypeArr.RemoveAt(n)
    }

    GetGuiVarArrByType(type) {
        switch CmdEnumOpera(type) {
            case "赋值":
                return GetGuiVarReferences("all")
            case "系统":
                return BuiltinInputItems(GetSystemVarArr())
            case "时间":
                return BuiltinInputItems(GetTimeCategoryVarArr())
            case "随机数值", "删除":
                return []
        }
        return []
    }

    ; 建行时已经设置各列显隐。切换类型只刷新当前行，保留其它行的输入状态。
    OnRefresh(i, *) {
        if (!IsObject(this.ui) || i > this.Data.ToggleArr.Length)
            return
        ui := this.ui
        key := "OpType" i ">SelectedIndex"
        state := ui.Query(key, "Copy" i)
        if (this.ui != ui || i > this.Data.ToggleArr.Length)
            return
        index := state.Get(key, -1)
        if (!IsInteger(index) || index < 0 || !state.Has("Copy" i))
            return
        type := CmdEnumFromIndex(index, CmdEnumVariableNames())
        random := type == "随机数值"
        copyOn := type == "赋值" || type == "系统" || type == "时间"
        batch := []
        if (i == 1) {
            batch.Push({ControlName: "VarHeaderPanel", PropertyName: "ClearItems", Value: ""})
            batch.Push({ControlName: "VarHeaderPanel", PropertyName: "AddXamlItem", Value: this._VarHeaderXml(random)})
        }
        batch.Push({ControlName: "CopyCell" i, PropertyName: "Visibility", Value: random ? "Collapsed" : "Visible"})
        for cell in ["MinCell", "MaxCell"]
            batch.Push({ControlName: cell i, PropertyName: "Visibility", Value: random ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "Copy" i, PropertyName: "Visibility", Value: copyOn ? "Visible" : "Hidden"})
        batch.Push({ControlName: "HintCopy" i, PropertyName: "Visibility", Value: copyOn ? "Hidden" : "Visible"})
        batch.Push({ControlName: "ValueType" i, PropertyName: "Visibility", Value: type == "赋值" ? "Visible" : "Collapsed"})
        batch.Push({ControlName: "EditChar" i, PropertyName: "Visibility", Value: type == "赋值" ? "Visible" : "Collapsed"})
        this._BatchSetCombo(batch, "Copy" i, this.GetGuiVarArrByType(type), state["Copy" i])
        if (this.ui == ui && i <= this.Data.ToggleArr.Length)
            ui.BatchUpdate(batch)
    }

    ; §21.3 字符变量「编辑」按钮：打开构建窗，确定后写回该行「选择/输入」
    OnClickEditChar(rowIdx, state, ctrl, event) {
        if (!IsObject(this.ui))
            return
        if (this._charEditGui == "")
            this._charEditGui := CharVarEditGui()
        this._charEditGui.OwnerHwnd := this.Hwnd()
        this._charEditGui.ParentTile := StrReplace(this._title, GetLang("变量编辑器"), "") "-"
        this._charEditGui.SureBtnAction := (text) => this._OnCharEditSure(rowIdx, text)
        this._charEditGui.ShowGui(this.ui.Query("Copy" rowIdx))
    }

    _OnCharEditSure(rowIdx, text) {
        if (IsObject(this.ui))
            this.ui.Update("Copy" rowIdx, "Text", text)
        if (this._charEditGui != "")
            this._charEditGui.OwnerHwnd := ""
    }

    OnSystemVarHelp(*) {
        RmtDialog._Show("", GetLang("系统变量说明"), [GetLang("确定")], Chr(0xE946),
            "{DynamicResource Accent}", this.Hwnd(), "", ObjBindMethod(this, "_SystemHelpBody"))
    }

    _SystemHelpBody(panel) {
        entries := [
            "循环次数：如指令上级存在 循环 指令，则该变量为该循环体执行的次数",
            "宏循环次数：配置整体执行的次数",
            "运行时鼠标句柄：实时获取当前鼠标窗口句柄ID",
            "运行时鼠标颜色：实时获取当前鼠标指针下颜色（形如EEFF44）",
            "运行时坐标X：实时获取当前鼠标X",
            "运行时坐标Y：实时获取当前鼠标Y",
            "运行时剪切板：仅剪切板是文本时有效，否则变量值为「空」",
            "运行时时间戳：当前Unix时间戳（毫秒）",
            "运行时年：当前年份（形如2026）",
            "运行时月：当前月份（形如4）",
            "运行时周：当前是一年中的第几周（形如41）",
            "运行时星期：形如1-7，1代表周一",
            "运行时日：当前日（形如12）",
            "运行时时：当前小时（形如19）",
            "运行时分：当前分钟（形如46）",
            "运行时秒：当前秒（形如58）",
            "运行时窗口坐标X：鼠标相对所在窗口客户区的X坐标",
            "运行时窗口坐标Y：鼠标相对所在窗口客户区的Y坐标",
            "日期文本：当前日期，格式为 yyyy-MM-dd（如 2026-04-12）",
            "时分文本：当前时分，格式为 HH:mm（如 19:46）",
            "时分秒文本：当前时分秒，格式为 HH:mm:ss（如 19:46:58）"
        ]
        tabs := panel.Add("TabControl").Name("SystemHelpTabs").SelectedIndex(0)
            .Background("{DynamicResource BgColor}").BorderThickness("0")
        tabs.InjectResources(this._SystemHelpTabStyles())
        timeNames := Map()
        for name in GetTimeCategoryVarArr()
            timeNames[GetBuiltinVarName(name)] := true
        for category in ["系统", "时间"] {
            tab := tabs.Add("TabItem").Header(GetLang(category))
            selected := []
            for entry in entries {
                name := StrSplit(entry, "：", , 2)[1]
                if (timeNames.Has(name) == (category == "时间"))
                    selected.Push(entry)
            }
            this._SystemHelpTable(tab, selected)
        }
    }

    _SystemHelpTabStyles() {
        return '<Style TargetType="TabControl"><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabControl">'
            . '<Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>'
            . '<TabPanel IsItemsHost="True" Margin="0,0,0,8"/>'
            . '<ContentPresenter Grid.Row="1" ContentSource="SelectedContent"/>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
            . '<Style TargetType="TabItem"><Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabItem">'
            . '<Border x:Name="TabBg" Padding="18,7" Margin="0,0,6,0" CornerRadius="4" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="TabBg" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>'
            . '<Trigger Property="IsSelected" Value="True"><Setter TargetName="TabBg" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="TabBg" Property="BorderBrush" Value="{DynamicResource ActionStroke}"/><Setter Property="Foreground" Value="{DynamicResource ActionText}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    }

    _SystemHelpTable(parent, entries) {
        scroll := parent.Add("ScrollViewer").MaxHeight(440).VerticalScrollBarVisibility("Auto")
            .HorizontalScrollBarVisibility("Disabled")
        table := scroll.Add("Border").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .Background("{DynamicResource InputBg}").TextElement_Foreground("{DynamicResource TextMain}")
            .Add("Grid").Cols("Auto", "*")
        heights := []
        for entry in entries
            heights.Push("Auto")
        table.Rows(heights*)
        for index, entry in entries {
            parts := StrSplit(entry, "：", , 2)
            translated := GetLang(entry)
            description := RegExReplace(translated, "^[^：:]+[：:]\s*", "")
            bottom := index == entries.Length ? "0" : "1"
            table.Add("Border").Grid_Row(index - 1).Padding("8,6")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,1," bottom)
                .Add("TextBlock").Text(GetLang(parts[1])).VerticalAlignment("Center")
            detail := table.Add("Border").Grid_Row(index - 1).Grid_Column(1).Padding("8,6")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0," bottom)
                .Add("Grid").Cols("24", "*")
            detail.Add("TextBlock").Text(GetBuiltinVariableIcon(parts[1]))
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Foreground("{DynamicResource TextSub}")
                .HorizontalAlignment("Left").Margin("0,2,0,0")
            detail.Add("TextBlock").Grid_Column(1).Text(description).TextWrapping("Wrap")
        }
    }

    ; 复用运行时的赋值与引用解析。内置变量优先解析，其他引用在这里
    ; 截止，不读取真实的全局变量。编辑器中按第一轮循环预览。
    class PreviewVariables {
        usedCustom := false
        Has(name) => true
        __Item[name] {
            get {
                if (Trim(name) == "")
                    throw ValueError()
                if (name == "循环次数" || name == "宏循环次数")
                    return 1
                this.usedCustom := true
                return 10
            }
        }
    }

    TriggerMacro(*) {
        if (!this._ReadVariableRows(true))
            return
        RmtDialog.Info(this._PreviewResult(), GetLang("变量预览"), this.Hwnd())
    }

    _PreviewResult() {
        vars := VariableGui.PreviewVariables()
        preview := {Items: [{VariableMap: vars}]}
        result := ""
        for i, name in this.Data.VariableArr {
            if (!this.Data.ToggleArr[i])
                continue
            type := this.Data.OperaTypeArr[i]
            source := this.Data.CopyVariableArr[i]
            try {
                switch type {
                    case "删除":
                        result .= Format(GetLang("将删除变量「{1}」"), name) "`n"
                        continue
                    case "赋值":
                        TryGetAssignmentValue(&value, preview, 1, source)
                    case "随机数值":
                        TryGetVarValue(&low, this.Data.MinVariableArr[i], false, vars)
                        TryGetVarValue(&high, this.Data.MaxVariableArr[i], false, vars)
                        value := Random(low, high)
                    case "系统", "时间":
                        TryGetVarValue(&value, source, false, vars)
                    default:
                        throw ValueError()
                }
                result .= name " = " value "`n"
            } catch {
                result .= name " — " GetLang("无法预览该值") "`n"
            }
        }
        if (vars.usedCustom)
            result .= "`n" GetLang("预览时自定义变量按 10 计算。")
        return RTrim(result, "`n")
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this._ReadVariableRows(true))
            return
        CommandStr := this.SaveVariableData()
        action := this.SureBtnAction
        this._CloseWindow()
        if (action != "")
            action(CommandStr)
    }

    _GenerateRemark(data) {
        remark := ""
        loop data.ToggleArr.Length {
            i := A_Index
            part := GetLang(data.VariableArr[i])
            switch CmdEnumOpera(data.OperaTypeArr[i]) {
                case "赋值":
                    value := data.CopyVariableArr[i]
                    if (IsNumber(value))
                        part .= "=" value
                case "随机数值":
                    part .= GetLang("随机")
                    min := data.MinVariableArr[i], max := data.MaxVariableArr[i]
                    if (IsNumber(min) && IsNumber(max))
                        part .= min "~" max
                case "时间":
                    part .= GetLang("时间")
                case "删除":
                    part .= GetLang("删除")
            }
            remark .= part "&"
        }
        return RTrim(remark, "&")
    }

    _ReadVariableRows(validate := false) {
        names := ["IsIgnoreExist", "RemarkCon"]
        loop this.Data.ToggleArr.Length {
            i := A_Index
            names.Push("Var" i, "OpType" i ">SelectedIndex", "Copy" i, "ValueType" i ">SelectedIndex", "Min" i, "Max" i)
        }
        ; 在同一份快照上校验并保存，防止取值中途切换行或关闭窗口。
        ui := this.ui
        if (!IsObject(ui))
            return false
        try state := ui.Query(names*)
        catch Error as err {
            if (this.ui == ui) {
                try RMTLogUi("变量窗口", "读取失败 " err.Message, RMT_LV_WARN)
                RmtDialog.Info(GetLang("配置尚未保存，请稍后重试。"), "", this.Hwnd())
            }
            return false
        }
        if (this.ui != ui || names.Length != 2 + 6 * this.Data.ToggleArr.Length)
            return false
        for name in names {
            if (!state.Has(name)) {
                RmtDialog.Info(GetLang("配置尚未保存，请稍后重试。"), "", this.Hwnd())
                return false
            }
        }
        types := CmdEnumVariableNames()
        loop this.Data.ToggleArr.Length {
            index := state["OpType" A_Index ">SelectedIndex"]
            if (!IsInteger(index) || index < 0 || index >= types.Length)
                return false
            if (validate && !CheckVarNameIfValid(state["Var" A_Index]))
                return false
        }
        this.Data.IsIgnoreExist := state["IsIgnoreExist"] == "True" ? 1 : 0
        loop this.Data.ToggleArr.Length {
            i := A_Index
            this.Data.ToggleArr[i] := 1
            this.Data.VariableArr[i] := GetVarName(state["Var" i])
            this.Data.OperaTypeArr[i] := CmdEnumFromIndex(state["OpType" i ">SelectedIndex"], types)
            this.Data.CopyVariableArr[i] := this.Data.OperaTypeArr[i] == "赋值"
                ? TranslateBuiltinVarReferences(state["Copy" i]) : GetBuiltinVarName(VariableSelectionName(state["Copy" i]))
            this.Data.MinVariableArr[i] := VariableInputText(state["Min" i])
            this.Data.MaxVariableArr[i] := VariableInputText(state["Max" i])
            vtIdx := state["ValueType" i ">SelectedIndex"]
            this.Data.ValueTypeArr[i] := (IsInteger(vtIdx) && vtIdx >= 0 && vtIdx < VariableGui.ValueTypeCodes.Length)
                ? VariableGui.ValueTypeCodes[vtIdx + 1] : ""
        }
        this._remarkText := state["RemarkCon"]
        return true
    }

    SaveVariableData() {
        loop this.Data.ToggleArr.Length {
            if (!this.Data.ToggleArr[A_Index])
                continue
            name := this.Data.VariableArr[A_Index]
            vt := (this.Data.HasOwnProp("ValueTypeArr") && this.Data.ValueTypeArr.Has(A_Index)) ? this.Data.ValueTypeArr[A_Index] : ""
            src := Trim(String(this.Data.CopyVariableArr[A_Index]))
            isArr := CmdEnumOpera(this.Data.OperaTypeArr[A_Index]) == "赋值"
                && (vt == "arr" || (vt == "" && StrLen(src) >= 2 && SubStr(src, 1, 1) = "[" && SubStr(src, -1) = "]" && FindMatchingArrayBracket(src, 0) == StrLen(src)))
            if (isArr) {
                MySoftData.GlobalArrMap[name] := true
            } else {
                MySoftData.GlobalVariMap[name] := true
            }
        }
        CommandStr := FormatCommandAutoRemark(this.Data, this._remarkText, this._autoRemark
            , this._GenerateRemark.Bind(this), true)
        SaveMacroCMDData(this.Data)
        return CommandStr
    }
}
