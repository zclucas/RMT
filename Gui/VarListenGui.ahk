#Requires AutoHotkey v2.0
#Include VarModifyGui.ahk

; 兼容外部对 .Gui.Hwnd / .Show / .Hide / .GetPos 的调用
class VarListenGuiFacade {
    __New(owner) {
        this._owner := owner
    }

    Hwnd {
        get => (IsObject(this._owner.ui) && this._owner.ui.HasProp("wpfHwnd")) ? this._owner.ui.wpfHwnd : 0
    }

    Show(opts := "") {
        this._owner._ShowExisting(opts)
    }

    Hide() {
        this._owner._HideWindow()
    }

    GetPos(&x := 0, &y := 0, &w := 0, &h := 0) {
        hwnd := this.Hwnd
        if (!hwnd) {
            x := 0, y := 0, w := 0, h := 0
            return
        }
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
    }
}

class VarListenGui {
    static instances := Map()
    static _opening := false

    __new() {
        this.ball := ""
        this.ui := 0
        this.Gui := ""
        this.closed := true
        this.ModifyGui := VarModifyGui()
        this._rows := []
        this._refreshing := false
        this._refreshTimer := ObjBindMethod(this, "Refresh")
        this._rowKeys := []          ; 当前列表顺序对应的 key（数组前缀 ε）
        this._btnStyle := ""
        this._lastClickTick := 0
        this._lastClickRow := 0
        this._initX := ""            ; 物理像素；建窗前写入，避免先居中再跳位
        this._initY := ""
        this._saveSizeTimer := ObjBindMethod(this, "_SaveWindowSize")
        this._interactionTimer := ObjBindMethod(this, "_RefreshClickThrough")
        this._clickThrough := false
        this._interactionRect := ""
        this._exiting := false
    }

    ; x/y 为物理像素；未保存位置时默认位于宏监视器下方、右对齐。
    ShowGui(x := "", y := "") {
        MainSoftData.IsOpenListenVar := true
        CfgWrite(true, SettingFile, SettingSection, "IsOpenListenVar")
        SyncMonitorButtons()
        if (MainSoftData.VarMonitorCollapsed) {
            this._ShowBall()
            return
        }
        this._CloseBall()
        if (x == "" && y == "" && this.closed) {
            pos := GetVariableMonitorPosition()
            x := pos.x, y := pos.y
        }
        this._initX := (x != "" && IsNumber(x)) ? Integer(x) : ""
        this._initY := (y != "" && IsNumber(y)) ? Integer(y) : ""

        ; 收起后的主窗口处于隐藏状态，展开时复用原句柄。
        hwnd := IsObject(this.ui) && this.ui.HasProp("wpfHwnd") ? this.ui.wpfHwnd : 0
        if (!this.closed && hwnd && DllCall("user32\IsWindow", "Ptr", hwnd, "Int") && XAMLHost.IsHwndResponsive(hwnd, 400)) {
            opts := ""
            if (this._initX != "" && this._initY != "")
                opts := Format("x{} y{}", this._initX, this._initY)
            this._ShowExisting(opts)
            this._ApplyTopMost()
            this.Refresh()
            return
        }

        XAMLHost.EnsureDaemonHealthy()
        if (VarListenGui._opening)
            return
        VarListenGui._opening := true
        try {
            this._BuildAndShow()
        } finally {
            VarListenGui._opening := false
        }

        this._ApplyTopMost()
        this.Refresh()
    }

    _BuildAndShow() {
        SetTimer(this._refreshTimer, 0)
        SetTimer(this._interactionTimer, 0)
        this._clickThrough := false
        this._interactionRect := ""
        this.closed := false
        this._rows := []
        title := GetLang("变量监视器")
        titleHeight := "30"
        this._btnStyle := '<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Opacity" Value="0.85"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'

        ; 配置/WinGetPos 为物理像素，XAML 宽高为 DIP
        winW := PhysToDip(Integer(MainSoftData.VarListenWidth))
        winH := PhysToDip(Integer(MainSoftData.VarListenHeight))
        minW := PhysToDip(320)
        minH := PhysToDip(320)
        if (winW < minW)
            winW := minW
        if (winH < minH)
            winH := minH

        main := XAML_Generator("Grid").Background("Transparent").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        main.Add("Border").Grid_Row(1).Background("{DynamicResource BgColor}")

        ; 标题栏
        chrome := XAMLHost.AddTitleBarChrome(main, title, , "monitor:variable")
        collapse := chrome.Btns.Add("Button").Name("BtnCollapseVarMonitor")
            .Style("{StaticResource TitleBarChromeButton}").WindowChrome_IsHitTestVisibleInChrome("True")
            .Width(46).Height(titleHeight).MinHeight(titleHeight).Padding(0)
            .Background("Transparent").Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
            .ToolTip(GetLang("收起为状态浮窗"))
        collapse.Add("Ellipse").Width(8).Height(8).Fill("{DynamicResource TitleBarForeground}")
            .HorizontalAlignment("Center").VerticalAlignment("Center")
        XAMLHost.AddTitleCloseBtn(chrome.CloseHost, "BtnClosePanel", titleHeight)

        ; 列表
        listGrid := main.Add("Grid").Name("VariableMonitorBody").Grid_Row(1).Margin("0,0,0,4")
            .Background("Transparent")
        listGrid.Rows("Auto", "*")
        listGrid.IsSharedSizeScope("True")

        ; 表头：变量名/类型/值，列间插入 GridSplitter 以便拖动调整列宽
        header := listGrid.Add("Grid").Grid_Row(0).Height(28).Background("{DynamicResource FoldHeaderBg}")
        ratios := this._ColumnRatios()
        hColDefs := header.Add("Grid.ColumnDefinitions")
        hColDefs.Add("ColumnDefinition").Width(ratios[1] "*")
        hColDefs.Add("ColumnDefinition").Width("7")
        hColDefs.Add("ColumnDefinition").Width(ratios[2] "*")
        hColDefs.Add("ColumnDefinition").Width("7")
        hColDefs.Add("ColumnDefinition").Width(ratios[3] "*")
        header.Add("TextBlock").Name("VarNameHeader").Text(GetLang("变量名")).Grid_Column(0)
            .Foreground("{DynamicResource TextMain}").FontSize(XAMLHost.FontSize()).FontWeight("SemiBold")
            .VerticalAlignment("Center").Padding("15,0,0,0")
        header.Add("Border").Grid_Column(1).Width(1).HorizontalAlignment("Center")
            .Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        header.Add("GridSplitter").Name("VarNameSplitter").Grid_Column(1).Width(7).HorizontalAlignment("Center").VerticalAlignment("Stretch")
            .Background("Transparent").Cursor("SizeWE").ResizeBehavior("PreviousAndNext")
        header.Add("TextBlock").Name("VarTypeHeader").Text(GetLang("类型")).Grid_Column(2)
            .Foreground("{DynamicResource TextMain}").FontSize(XAMLHost.FontSize()).FontWeight("SemiBold")
            .VerticalAlignment("Center").TextAlignment("Center")
        header.Add("Border").Grid_Column(3).Width(1).HorizontalAlignment("Center")
            .Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        header.Add("GridSplitter").Name("VarTypeSplitter").Grid_Column(3).Width(7).HorizontalAlignment("Center").VerticalAlignment("Stretch")
            .Background("Transparent").Cursor("SizeWE").ResizeBehavior("PreviousAndNext")
        header.Add("TextBlock").Name("VarValueHeader").Text(GetLang("值")).Grid_Column(4)
            .Foreground("{DynamicResource TextMain}").FontSize(XAMLHost.FontSize()).FontWeight("SemiBold")
            .VerticalAlignment("Center").Padding("8,0,0,0")

        ; 共享列按表头排版后的实际宽度对齐，窗口缩放和分隔线拖动都会更新行宽。
        dummy := listGrid.Add("Grid").Grid_Row(0).Height(0).IsHitTestVisible("False")
        dColDefs := dummy.Add("Grid.ColumnDefinitions")
        dColDefs.Add("ColumnDefinition").Width("{Binding ElementName=VarNameHeader, Path=ActualWidth}").SharedSizeGroup("VCol1")
        dColDefs.Add("ColumnDefinition").Width("{Binding ElementName=VarTypeHeader, Path=ActualWidth}").SharedSizeGroup("VCol2")

        ; 列表改用 ListBox：自带选中高亮，点击反馈明显
        lb := listGrid.Add("ListBox").Grid_Row(1).Name("VarList")
            .Background("Transparent").BorderThickness("0").Padding("0")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
            .HorizontalContentAlignment("Stretch")
            .VirtualizingPanel_IsVirtualizing("False")
        lb.InjectResources('<Style TargetType="ListBoxItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="BorderThickness" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border x:Name="Bd" Background="{TemplateBinding Background}" SnapsToDevicePixels="True"><ContentPresenter/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ControlBg}"/></Trigger><Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", "")
        this.ui.xaml := StrReplace(this.ui.xaml, 'AllowsTransparency="False"', 'AllowsTransparency="True" Topmost="True"')
        this.ui.xaml := StrReplace(this.ui.xaml, "</Window.Resources>", '<sys:Boolean x:Key="RmtPreserveWindowSize">True</sys:Boolean></Window.Resources>')
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"',
            'Tag="RmtExcludeFromCapture" Title="' title '" ShowInTaskbar="True" Width="' winW '" Height="' winH '" MinWidth="' minW '" MinHeight="' minH '"')
        ; 有保存坐标时建窗即定位，避免先 CenterScreen 再跳转闪烁
        if (this._initX != "" && this._initY != "") {
            this.ui.xaml := StrReplace(this.ui.xaml, 'WindowStartupLocation="CenterScreen"',
                Format('Left="{}" Top="{}" WindowStartupLocation="Manual"', PhysToDip(this._initX), PhysToDip(this._initY)))
        }
        this.ui.xaml := StrReplace(this.ui.xaml, 'CornerRadius="{DynamicResource WindowRadius}"', 'CornerRadius="{DynamicResource PanelRadius}"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%',
            '<CornerRadius x:Key="PanelRadius">8</CornerRadius>')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("Window", "SizeChanged", XamlWin.BindCurrent(this, "OnWindowSize"))
        this.ui.OnEvent("Window", "LocationChanged", XamlWin.BindCurrent(this, "OnWindowSize"))
        for splitter in ["VarNameSplitter", "VarTypeSplitter"]
            this.ui.OnEvent(splitter, "DragCompleted", XamlWin.BindCurrent(this, "_SaveColumnRatios"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCloseClick"))
        this.ui.OnEvent("BtnCollapseVarMonitor", "Click", XamlWin.BindCurrent(this, "OnCollapse"))
        this.Gui := VarListenGuiFacade(this)
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.closed := true
    }

    OnWindowLoad(state, ctrl, event) {
        try {
            this.ui.Update("Window", "Icon", RmtPaths.ImageSource(RmtPaths.Image("Soft\rabbit.ico")))
        }
        XamlWin.OnLoadTheme(this.ui)
        this._ApplyBackgroundTransparency()
        UIMacroScreen.Size(this.ui.wpfHwnd, Max(320, Integer(MainSoftData.VarListenWidth)), Max(320, Integer(MainSoftData.VarListenHeight)))
        this._ApplyTopMost()
        this.Refresh()
        SetTimer(this._refreshTimer, 200)
    }

    OnWindowClosing(state, ctrl, event) {
        this._OnClosed()
    }

    OnCloseClick(state := unset, ctrl := unset, event := unset) {
        this._CloseBall()
        this.SaveGeometry()
        MainSoftData.IsOpenListenVar := false
        CfgWrite(false, SettingFile, SettingSection, "IsOpenListenVar")
        SyncMonitorButtons()
        if IsObject(this.ui)
            this.ui.Update("Window", "Close", "")
        this._OnClosed()
    }

    _OnClosed() {
        this._CloseBall()
        SetTimer(this._saveSizeTimer, 0)
        SetTimer(this._refreshTimer, 0)
        SetTimer(this._interactionTimer, 0)
        this.closed := true
        VarListenGui._opening := false
        this.ui := ""
        this.Gui := ""
        this._rowKeys := []
        if (MainSoftData.MacroEditGui != "" && MainSoftData.MacroEditGui.Gui != "") {
            try {
                style := WinGetStyle("ahk_id " MainSoftData.MacroEditGui.Gui.Hwnd)
                if (style & 0x10000000)
                    MainSoftData.MacroEditGui.ToolMenu.Uncheck(GetLang("变量监视"))
            }
        }
        if (!this._exiting) {
            MainSoftData.IsOpenListenVar := false
            CfgWrite(false, SettingFile, SettingSection, "IsOpenListenVar")
            SyncMonitorButtons()
        }
        try {
            if (!XAMLHost.IsDaemonAlive())
                XAMLHost.ResetDaemon()
        }
    }

    _ColumnRatios() {
        saved := CfgRead(SettingFile, SettingSection, "VarListenColumnRatios")
        if RegExMatch(saved, "^\d{1,8},\d{1,8},\d{1,8}$") {
            ratios := StrSplit(saved, ",")
            if (ratios[1] + ratios[2] + ratios[3] > 0)
                return ratios
        }
        return [2, 1, 3]
    }

    _SaveColumnRatios(*) {
        ; 只在拖动结束时记录表头宽度作为星号权重，排除分隔线和列表滚动条。
        keys := ["VarNameHeader>ActualWidth", "VarTypeHeader>ActualWidth", "VarValueHeader>ActualWidth"]
        try sizes := this.ui.Query(keys*)
        catch
            return
        ratios := []
        for key in keys {
            width := sizes.Get(key, "")
            if !IsNumber(width) || width < 0
                return
            ratios.Push(Round(width * 1000))
        }
        if (ratios[1] + ratios[2] + ratios[3] > 0)
            CfgWrite(Format("{},{},{}", ratios*), SettingFile, SettingSection, "VarListenColumnRatios")
    }

    OnWindowSize(state := unset, ctrl := unset, event := unset) {
        if (this.closed || !IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        ; ApplyUiScale 会连续触发 SizeChanged；等引擎本轮布局结束再读稳定基准。
        SetTimer(this._saveSizeTimer, -150)
    }

    _SaveWindowSize() {
        this.SaveGeometry()
    }

    SaveGeometry() {
        if (!IsObject(this.ui) || !this.ui.wpfHwnd || !WinExist("ahk_id " this.ui.wpfHwnd) || WinGetMinMax("ahk_id " this.ui.wpfHwnd) != 0)
            return
        rect := UIMacroScreen.Rect(this.ui.wpfHwnd)
        MainSoftData.ListenVarPos := rect["left"] "π" rect["top"]
        CfgWrite(MainSoftData.ListenVarPos, SettingFile, SettingSection, "ListenVarPos")
        ; 当前引擎的界面缩放只调整内容，窗口几何沿用物理像素。
        for key, value in Map("VarListenWidth", rect["right"] - rect["left"], "VarListenHeight", rect["bottom"] - rect["top"]) {
            MainSoftData.%key% := value
            CfgWrite(value, SettingFile, SettingSection, key)
        }
    }

    ApplySettings() {
        if (MainSoftData.IsOpenListenVar && MainSoftData.VarMonitorCollapsed) {
            this._CloseBall()
            this._ShowBall()
        }
        this._ApplyTopMost()
        if (!IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        this._ApplyBackgroundTransparency()
        UIMacroScreen.Size(this.ui.wpfHwnd, Max(320, Integer(MainSoftData.VarListenWidth)), Max(320, Integer(MainSoftData.VarListenHeight)))
        pos := GetVariableMonitorPosition()
        UIMacroScreen.Move(this.ui.wpfHwnd, pos.x, pos.y)
    }

    _ApplyBackgroundTransparency() {
        if (!IsObject(this.ui))
            return
        opacity := (100 - Max(0, Min(100, Integer(MainSoftData.VarListenTransparency)))) / 100
        colors := MainSoftData.ThemeColors
        batch := []
        for resource, key in Map("BgColor", "Win_WindowBg", "TitleBarColor", "Win_TitleBg", "FoldHeaderBg", "Win_WindowBg", "InputBg", "Win_InputBg", "ControlBg", "Win_WindowBg", "SurfaceElevated", "Win_ElevatedBg") {
            color := AppThemeUtil.NormalizeArgb(AppThemeUtil.ResolveColor(colors, key))
            alpha := Round(Integer("0x" SubStr(color, 2, 2)) * opacity)
            batch.Push({ControlName: "Resource", PropertyName: resource, Value: Format("#{:02X}{}", alpha, SubStr(color, 4))})
        }
        title := AppThemeUtil.ResolveColor(colors, "Win_TitleBg")
        batch.Push({ControlName: "Resource", PropertyName: "ListAltBg", Value: AppThemeUtil.WithAlpha(title, Format("{:02X}", Round(64 * opacity)))})
        ; 主题会直接设置拖动区底色，改回透明以使用父标题栏的半透明背景。
        batch.Push({ControlName: "DragArea", PropertyName: "Background", Value: "Transparent"})
        batch.Push({ControlName: "Window", PropertyName: "Background", Value: "Transparent"})
        this.ui.BatchUpdate(batch)
    }

    _ApplyTopMost() {
        MainSoftData.VarListenTop := true
        if (!IsObject(this.ui))
            return
        try this.ui.Update("Window", "Topmost", "True")
        hwnd := this.ui.HasProp("wpfHwnd") ? this.ui.wpfHwnd : 0
        if (hwnd) {
            previous := A_DetectHiddenWindows
            DetectHiddenWindows(true)
            try {
                if (WinExist("ahk_id " hwnd)) {
                    WinSetAlwaysOnTop(1, "ahk_id " hwnd)
                    this._ApplyInteraction()
                }
            } finally DetectHiddenWindows(previous)
        }
    }

    _ApplyInteraction() {
        enabled := !!MainSoftData.VarListenInteractive
        this._lastClickTick := 0
        this._lastClickRow := 0
        this.ui.Update("Window", "IsHitTestVisible", "True")
        this.ui.Update("VariableMonitorBody", "IsHitTestVisible", enabled ? "True" : "False")
        WinSetExStyle("-0x20", "ahk_id " this.ui.wpfHwnd)
        this._clickThrough := false
        this._interactionRect := ""
        ; 分区域切换原生穿透标志，标题栏保持可点击，内容仍穿透到其他进程。
        SetTimer(this._interactionTimer, enabled ? 0 : 16)
        if (!enabled)
            this._RefreshClickThrough()
    }

    _RefreshClickThrough() {
        if (!IsObject(this.ui) || !this.ui.HasProp("wpfHwnd") || !this.ui.wpfHwnd || this.closed) {
            SetTimer(this._interactionTimer, 0)
            return
        }
        try UIMacroScreen.Cursor(&x, &y)
        catch OSError as err {
            ; UAC / 锁屏切到安全桌面时暂时无法读取鼠标，保留定时器等待恢复。
            if (err.Number == 5)
                return
            throw err
        }
        this._SetClickThroughAt(x, y)
    }

    _SetClickThroughAt(x, y) {
        ui := this.ui
        hwnd := (IsObject(ui) && ui.HasProp("wpfHwnd")) ? ui.wpfHwnd : 0
        ; 引擎关窗后 Closing 回调可能尚未送达，非零句柄也可能已经失效。
        if (this.closed || !hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
            SetTimer(this._interactionTimer, 0)
            return
        }
        if (!DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int"))
            return
        try rect := UIMacroScreen.Rect(hwnd)
        catch OSError as err {
            if (err.Number != 1400)
                throw err
            SetTimer(this._interactionTimer, 0)
            return
        }
        geometry := rect["left"] "|" rect["top"] "|" rect["right"] "|" rect["bottom"]
        if (geometry != this._interactionRect) {
            center := MonitorFloatScreenPoint(ui, "TitleBarRoot")
            ; 查询引擎期间会处理消息，窗口可能已关闭或被重建。
            if (this.closed || this.ui != ui || ui.wpfHwnd != hwnd)
                return
            if (!DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
                SetTimer(this._interactionTimer, 0)
                return
            }
            if (!IsObject(center))
                return
            this._titleHeightPx := 2 * (center.y - rect["top"])
            this._interactionRect := geometry
        }
        titleHeight := this._titleHeightPx
        through := !MainSoftData.VarListenInteractive && x >= rect["left"] && x < rect["right"]
            && y >= rect["top"] + titleHeight && y < rect["bottom"]
        if (through != this._clickThrough) {
            try WinSetExStyle(through ? "+0x20" : "-0x20", "ahk_id " hwnd)
            catch TargetError {
                SetTimer(this._interactionTimer, 0)
                return
            }
            this._clickThrough := through
        }
    }

    _ShowExisting(opts := "") {
        this._CloseBall()
        MainSoftData.VarMonitorCollapsed := false
        CfgWrite(false, SettingFile, SettingSection, "VarMonitorCollapsed")
        MainSoftData.IsOpenListenVar := true
        CfgWrite(true, SettingFile, SettingSection, "IsOpenListenVar")
        SyncMonitorButtons()
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        if (!hwnd)
            return
        if (opts != "") {
            ; Show("x.. y..") 传入的是物理像素（与旧 AHK Gui / ListenVarPos 一致）
            if RegExMatch(opts, "i)x\s*(-?\d+)", &mx)
                try this.ui.Update("Window", "Left", String(PhysToDip(mx[1])))
            if RegExMatch(opts, "i)y\s*(-?\d+)", &my)
                try this.ui.Update("Window", "Top", String(PhysToDip(my[1])))
        }
        try WinShow("ahk_id " hwnd)
        this._ApplyInteraction()
        this.Refresh()
        SetTimer(this._refreshTimer, 200)
        try WinActivate("ahk_id " hwnd)
    }

    _HideWindow() {
        SetTimer(this._refreshTimer, 0)
        SetTimer(this._interactionTimer, 0)
        this._CloseBall()
        this.SaveGeometry()
        MainSoftData.IsOpenListenVar := false
        CfgWrite(false, SettingFile, SettingSection, "IsOpenListenVar")
        SyncMonitorButtons()
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        if (hwnd)
            try WinHide("ahk_id " hwnd)
    }

    OnCollapse(*) {
        SetTimer(this._refreshTimer, 0)
        SetTimer(this._interactionTimer, 0)
        this._collapsePoint := MonitorFloatScreenPoint(this.ui, "BtnCollapseVarMonitor")
        this.SaveGeometry()
        MainSoftData.VarMonitorCollapsed := true
        CfgWrite(true, SettingFile, SettingSection, "VarMonitorCollapsed")
        if (IsObject(this.ui) && this.ui.wpfHwnd)
            WinHide("ahk_id " this.ui.wpfHwnd)
        this._ShowBall()
    }

    _CloseBall() {
        if (IsObject(this.ball))
            this.ball.Update("Window", "Close", "")
        this.ball := ""
    }

    ; 主题切换后同步球的底色（球用实色写入，不引用 DynamicResource）
    ApplyBallThemeColor() {
        if (!IsObject(this.ball) || !this.ball.HasProp("wpfHwnd") || !this.ball.wpfHwnd)
            return
        bg := (IsObject(MainSoftData) && MainSoftData.HasProp("UIPanelTitleBg")) ? MainSoftData.UIPanelTitleBg : ""
        if (bg == "")
            return
        try this.ball.Update("VariableBall", "Background", bg)
    }

    _ShowBall() {
        if (IsObject(this.ball))
            return
        size := MacroStatusSettings.Normalize("StatusFloatSize", MainSoftData.StatusFloatSize), extent := size + 16
        UIMacroScreen.PrimarySize(&sw, &sh)
        dpi := UIMacroScreen.DpiAt(0, 0) / 96
        x := sw - Round((extent + 24) * dpi), y := Round(160 * dpi)
        coords := StrSplit(MainSoftData.VarFloatPos, "π")
        bounds := UIMacroScreen.VirtualRect()
        if (coords.Length == 2 && IsInteger(coords[1]) && IsInteger(coords[2])
            && coords[1] >= bounds.x && coords[1] < bounds.x + bounds.w
            && coords[2] >= bounds.y && coords[2] < bounds.y + bounds.h)
            x := Integer(coords[1]), y := Integer(coords[2])
        point := this.HasOwnProp("_collapsePoint") ? this._collapsePoint : ""
        if (IsObject(point)) {
            dpi := UIMacroScreen.DpiAt(point.x, point.y) / 96
            x := Round(point.x - extent * dpi / 2), y := Round(point.y - extent * dpi / 2)
        }
        xaml := MonitorBallXaml("RMT Variable Monitor", "VariableBall", GetLang("变量监视器"),
            size, x / dpi, y / dpi, VariableMonitorIconXaml(Round(size * 0.72)))
        ball := XAMLHost(xaml)
        this.ball := ball
        ball.OnEvent("Window", "LoadedHwnd", (*) => this._OnBallLoaded(ball, point))
        ball.OnEvent("VariableBall", "BallDrag", (state, *) => this._OnBallGesture(ball, state))
        ball.OnEvent("Window", "Closing", (*) => this.ball == ball ? this.ball := "" : "")
        ball.asyncCreate := true
        try ball.Show()
        catch {
            this._CloseBall()
            throw
        }
    }

    _OnBallLoaded(ball, point) {
        if (this.ball != ball || !IsObject(point))
            return
        pos := MonitorFloatCenterAt(ball, point)
        MainSoftData.VarFloatPos := pos.x "π" pos.y
        CfgWrite(MainSoftData.VarFloatPos, SettingFile, SettingSection, "VarFloatPos")
        this._collapsePoint := ""
    }

    _OnBallGesture(ball, state) {
        if (this.ball != ball)
            return
        gesture := state.Get("BallDrag", "")
        if (gesture == "click") {
            this._CloseBall()
            MainSoftData.VarMonitorCollapsed := false
            CfgWrite(false, SettingFile, SettingSection, "VarMonitorCollapsed")
            this.ShowGui()
        } else if (SubStr(gesture, 1, 5) == "move|") {
            coords := StrSplit(SubStr(gesture, 6), ",")
            if (coords.Length == 2 && IsInteger(coords[1]) && IsInteger(coords[2])) {
                MainSoftData.VarFloatPos := Integer(coords[1]) "π" Integer(coords[2])
                CfgWrite(MainSoftData.VarFloatPos, SettingFile, SettingSection, "VarFloatPos")
            }
        }
    }

    _IsVisible() {
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        if (!hwnd || !WinExist("ahk_id " hwnd))
            return false
        try {
            style := WinGetStyle("ahk_id " hwnd)
            return !!(style & 0x10000000)
        }
        return false
    }

    Refresh() {
        if (this._refreshing || !IsObject(this.ui) || this.closed || !this._IsVisible())
            return
        this._refreshing := true
        try this._RefreshRows()
        finally this._refreshing := false
    }

    _RefreshRows() {
        ; Worker 直接写共享内存，不经过主进程的 CommitGlobalData 通知。
        ; 可见期间轮询快照，仅在名称/顺序变化时重建列表。
        rows := []
        for key, value in MySoftData.VariableMap
            rows.Push([key, IsTimeVar(key) ? GetLang("时间") : this._ValueTypeText(value), this._ValueDisplayText(value), false])
        for key, value in MySoftData.ArrayMap
            rows.Push([key, GetLang("数组"), "[" FormatArrayText(value) "]", true])

        rebuild := rows.Length != this._rows.Length
        if (!rebuild) {
            for i, row in rows {
                old := this._rows[i]
                if (!(row[1] == old[1]) || row[4] != old[4]) {
                    rebuild := true
                    break
                }
            }
        }
        if (!rebuild) {
            batch := []
            for i, row in rows {
                old := this._rows[i]
                if (!(row[2] == old[2]))
                    batch.Push({ControlName: "VarType_" i, PropertyName: "Text", Value: row[2]})
                if (!(row[3] == old[3])) {
                    batch.Push({ControlName: "VarValue_" i, PropertyName: "Text", Value: row[3]})
                    batch.Push({ControlName: "VarValue_" i, PropertyName: "ToolTip", Value: row[3]})
                }
            }
            if (batch.Length)
                this.ui.BatchUpdate(batch)
            this._rows := rows
            return
        }

        ; 清理旧行事件，保留表头和窗口事件。
        toDel := []
        for key, _ in this.ui.events {
            if (InStr(key, "VarRow_") == 1)
                toDel.Push(key)
        }
        for key in toDel
            this.ui.events.Delete(key)

        this.ui.Update("VarList", "ClearItems", "")
        this._rowKeys := []
        this._lastClickTick := 0
        this._lastClickRow := 0
        for i, row in rows {
            this._rowKeys.Push((row[4] ? "ε" : "") row[1])
            this._AddRow(i, row[1], row[2], row[3], row[4])
        }
        this._rows := rows
    }

    _ValueDisplayText(value) {
        if (!(value is Float))
            return String(value)
        if (value == 0)
            return "0"
        return Format("{:.15g}", value)
    }

    _ValueTypeText(value) {
        if (value is Integer)
            return GetLang("整数")
        if (value is Float)
            return GetLang("浮点数")
        return GetLang("字符串")
    }

    _AddRow(rowId, name, typeText, valueText, isArray) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
        rowName := "VarRow_" rowId
        ; 偶数行用主题 ListAltBg（标题色半透明），奇数行透明；背景放在 ListBoxItem 上便于选中高亮覆盖
        bg := (Mod(rowId, 2) == 0) ? "{DynamicResource ListAltBg}" : "Transparent"
        xaml := '<ListBoxItem ' ns ' Name="' rowName '" Background="' bg '" Cursor="Hand">'
            . '<Grid Height="28" Margin="0,0,0,1">'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="0" SharedSizeGroup="VCol1"/>'
            . '<ColumnDefinition Width="7"/>'
            . '<ColumnDefinition Width="0" SharedSizeGroup="VCol2"/>'
            . '<ColumnDefinition Width="7"/>'
            . '<ColumnDefinition Width="*"/>'
            . '</Grid.ColumnDefinitions>'
            . '<TextBlock Grid.Column="0" Text="' this._XmlEsc(name) '" Foreground="{DynamicResource TextMain}"'
            . ' FontSize="12" VerticalAlignment="Center" Margin="4,0,4,0" TextTrimming="CharacterEllipsis"/>'
            . '<TextBlock Name="VarType_' rowId '" Grid.Column="2" Text="' this._XmlEsc(typeText) '" Foreground="{DynamicResource TextSub}"'
            . ' FontSize="12" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
            . '<TextBlock Name="VarValue_' rowId '" Grid.Column="4" Text="' this._XmlEsc(valueText) '" ToolTip="' this._XmlEsc(valueText) '" Foreground="{DynamicResource TextMain}"'
            . ' FontSize="12" VerticalAlignment="Center" Margin="8,0,8,0" TextTrimming="CharacterEllipsis"/>'
            . '</Grid>'
            . '</ListBoxItem>'

        this.ui.Update("VarList", "AddXamlItem", xaml)
        ; 双击用间隔识别（原逻辑），ListBoxItem 原生支持选中高亮
        this.ui.OnEvent(rowName, "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnRowClick", rowId))
        this.ui.BindEventBatched(rowName, "PreviewMouseLeftButtonDown")
    }

    OnRowClick(rowId, state := unset, ctrl := unset, event := unset) {
        if (!MainSoftData.VarListenInteractive)
            return
        if (A_TickCount - this._lastClickTick < 400 && this._lastClickRow == rowId) {
            this._lastClickTick := 0
            this._lastClickRow := 0
            this.OnRowDoubleClick(rowId)
            return
        }
        this._lastClickTick := A_TickCount
        this._lastClickRow := rowId
    }

    OnRowDoubleClick(rowId, state := unset, ctrl := unset, event := unset) {
        if (!MainSoftData.VarListenInteractive)
            return
        if (rowId < 1 || rowId > this._rowKeys.Length)
            return
        rawKey := this._rowKeys[rowId]
        isArray := (SubStr(rawKey, 1, 1) == "ε")
        varName := LTrim(rawKey, "ε")
        curValue := ""
        if (isArray && MySoftData.ArrayMap.Has(varName))
            curValue := FormatArrayText(MySoftData.ArrayMap[varName])
        else if (MySoftData.VariableMap.Has(varName))
            curValue := this._ValueDisplayText(MySoftData.VariableMap[varName])

        SureAction := this.OnModifySureAction.Bind(this, isArray)
        this.ModifyGui.ParentHwnd := this.Gui.Hwnd
        this.ModifyGui.SureAction := SureAction
        this.ModifyGui.ShowGui(varName, curValue)
    }

    OnModifySureAction(isArray, Name, Value) {
        if (isArray) {
            if (Value == "")
                DeleteGlobalArray(Name)
            else
                SetGlobalArray(Name, ParseArrayText(Value))
            return true
        }
        if (Value == "") {
            DelGlobalVariable([Name])
            return true
        }
        newValue := Value
        if (MySoftData.VariableMap.Has(Name)) {
            origValue := MySoftData.VariableMap[Name]
            if (origValue is Integer) {
                trimmed := Trim(Value)
                if (!RegExMatch(trimmed, "^[+-]?\d+$")) {
                    Toast.Error(GetLang("输入值与原类型不匹配") " (" GetLang("整数") ")")
                    return false
                }
                newValue := Integer(trimmed)
            } else if (origValue is Float) {
                trimmed := Trim(Value)
                if (!IsNumber(trimmed)) {
                    Toast.Error(GetLang("输入值与原类型不匹配") " (" GetLang("浮点数") ")")
                    return false
                }
                newValue := Float(trimmed)
            }
        }
        SetGlobalVariable([Name], [newValue], false)
        return true
    }

    _XmlEsc(s) => "{}" EscapeXamlXml(RegExReplace(String(s), "[\x00-\x08\x0B\x0C\x0E-\x1F]", ""))
}
