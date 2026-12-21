#Requires AutoHotkey v2.0
#Include ..\Main\Util\MergeUtil.ahk

class ConfigMergeGui {
    static instances := Map()
    static _opening := false

    __New() {
        this.ui := 0
        this.closed := false
        this._instanceKey := ""
        this.dynamicNames := []
        this._applyingUI := false
        this.TreeRoot := ""
        this.SourceType := ""
        this.SourcePath := ""
        this.SourceName := ""
        this.IsFromRmt := false
        this._localSettings := []
    }

    ; 兼容旧入口 MyConfigMergeGui.ShowGui()
    ShowGui() {
        ConfigMergeGui.ShowGui()
    }

    static ShowGui() {
        key := "global"
        if (ConfigMergeGui.instances.Has(key)) {
            oldInst := ConfigMergeGui.instances[key]
            hwnd := (IsObject(oldInst.ui) && oldInst.ui.HasProp("wpfHwnd")) ? oldInst.ui.wpfHwnd : 0
            if (!oldInst.closed && XAMLHost.CanReuseWindow(hwnd)) {
                try WinActivate("ahk_id " hwnd)
                oldInst.RefreshLocalConfigList()
                return
            }
            try {
                if (!oldInst.closed && IsObject(oldInst.ui))
                    oldInst.Close()
            }
            if ConfigMergeGui.instances.Get(key, "") == oldInst
                ConfigMergeGui.instances.Delete(key)
        }

        XAMLHost.EnsureDaemonHealthy()
        if (ConfigMergeGui._opening)
            return
        ConfigMergeGui._opening := true
        try {
            inst := ConfigMergeGui()
            inst._instanceKey := key
            inst._BuildAndShow()
            if !inst.closed
                ConfigMergeGui.instances[key] := inst
        } finally {
            ConfigMergeGui._opening := false
        }
    }

    _BuildAndShow() {
        this.closed := false
        title := GetLang("合并导入")
        titleHeight := "30"
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        XAMLHost.AddTitleBar(main, title, titleHeight)
        root := main.Add("Grid").Grid_Row(1).Margin("20,12,20,18")
        root.Rows("Auto", "*", "Auto")
        steps := root.Add("Grid").Margin("0,2,0,16")
        steps.Cols("Auto", "*", "Auto", "*", "Auto")
        for i, label in ["选择来源", "选择宏", "确认分组及导入"] {
            step := steps.Add("StackPanel").Orientation("Horizontal").Grid_Column(2*i-2)
            step.Add("Border").Name("Circle" i).CornerRadius(13).Width(26).Height(26)
                .Add("TextBlock").Name("Number" i).Text(i).VerticalAlignment("Center").HorizontalAlignment("Center")
            step.Add("TextBlock").Name("Step" i).Text(GetLang(label)).VerticalAlignment("Center").Margin("8,0").FontWeight("SemiBold")
            if i < 3
                steps.Add("Border").Grid_Column(2*i-1).Height(1).Background("{DynamicResource EditStroke}").Margin(10)
        }
        this._SourcePage(root.Add("Grid").Name("Page1").Grid_Row(1))
        this._MacroPage(root.Add("Grid").Name("Page2").Grid_Row(1).Visibility("Collapsed"))
        this._ReviewPage(root.Add("Grid").Name("Page3").Grid_Row(1).Visibility("Collapsed"))

        foot := root.Add("Border").Grid_Row(2).BorderBrush("{DynamicResource EditStroke}").BorderThickness("0,1,0,0")
            .Margin("0,12,0,0").Padding("0,14,0,0").Add("Grid")
        SettingMgrGui.DialogButton(foot,"BackBtn","上一步","arrow_left").HorizontalAlignment("Left")
        actions := foot.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Right")
        SettingMgrGui.DialogButton(actions,"CancelBtn","取消").MinWidth(84)
        SettingMgrGui.DialogButton(actions,"ExportBtn","导出 .rmt","arrow_upload")
        SettingMgrGui.DialogButton(actions,"NextBtn","下一步","arrow_right",true)
        SettingMgrGui.DialogButton(actions,"ExecuteBtn","合并导入","merge",true)



        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", "")
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '" ShowInTaskbar="True" Width="998" Height="780" MinWidth="820" MinHeight="580"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'CornerRadius="{DynamicResource WindowRadius}"', 'CornerRadius="{DynamicResource PanelRadius}"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '<CornerRadius x:Key="PanelRadius">8</CornerRadius>' this._CheckStyle())
        this._BindWizard()
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("CancelBtn", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("ExecuteBtn", "Click", ObjBindMethod(this, "OnExecuteMerge"))
        this.ui.OnEvent("ExportBtn", "Click", ObjBindMethod(this, "OnExportRmt"))
        this.ui.OnEvent("SelectFileBtn", "Click", ObjBindMethod(this, "OnSelectFile"))
        this.ui.Track("LocalConfigDDL")
        this.ui.OnEvent("LocalConfigDDL", "SelectionChanged", ObjBindMethod(this, "OnLocalConfigChange"))

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.closed := true
    }

    _Card(parent, bg := "InputBg") {
        return parent.Add("Border").CornerRadius(8).BorderBrush("{DynamicResource EditStroke}")
            .BorderThickness(1).Background("{DynamicResource " bg "}")
    }

    _Label(parent, label, brush := "TextMain") {
        return parent.Add("TextBlock").Text(label).VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
            .Foreground("{DynamicResource " brush "}")
    }

    _Scroll(parent, name) {
        return parent.Add("ScrollViewer").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .Add("StackPanel").Name(name)
    }

    _SearchBox(parent, name, hint) {
        box := parent.Add("Grid").HorizontalAlignment("Right").Width(322)
        box.Add("TextBox").Name(name).Style("{StaticResource RmtSingleLineTextBox}").MinHeight(34)
            .SetProp("AutomationProperties.Name", GetLang(hint))
        placeholder := box.Add("StackPanel").Name(name "Hint").Orientation("Horizontal").Margin("10,0").IsHitTestVisible("False")
        SettingMgrGui.Glyph(placeholder,"search",17,"TextSub").Margin("0,0,6,0")
        this._Label(placeholder,GetLang(hint),"TextSub").FontSize(13)
    }

    _Route(parent, suffix) {
        row := parent.Add("Grid").Margin("0,0,0,12")
        row.Cols("*","*")
        route := row.Add("Grid")
        route.Cols("Auto","*","Auto","Auto","*")
        SettingMgrGui.Glyph(route,"folder",18,"TextLink").Margin("0,0,8,0")
        this._Label(route,"").Name("From" suffix).Grid_Column(1).FontWeight("SemiBold")
        SettingMgrGui.Glyph(route,"arrow_right",18,"SuccessColor").Grid_Column(2).Margin(8)
        SettingMgrGui.Glyph(route,"layer",18,"TextLink").Grid_Column(3).Margin("0,0,8,0")
        this._Label(route,"").Name("To" suffix).Grid_Column(4).FontWeight("SemiBold")
        return row
    }

    _SourcePage(page) {
        page.Rows("Auto","Auto","*","Auto")
        card := this._Card(page,"InputBg").Padding("16,12").Add("Grid")
        card.Cols("1.25*","Auto","*")
        src := card.Add("StackPanel")
        this._Heading(src,"folder","来源配置")
        picker := src.Add("Grid")
        picker.Cols("*","Auto")
        picker.Add("ComboBox").Name("LocalConfigDDL").MinHeight(34).ToolTip(GetLang("本地配置导入"))
        this._Label(picker,GetLang("本地配置"),"TextSub").Name("SourceHint").Margin("10,0,32,0").IsHitTestVisible("False")
        SettingMgrGui.DialogButton(picker,"SelectFileBtn","选择 .rmt","folder_open").Grid_Column(1).Visibility("Collapsed")
        this._Label(src,"","TextLink").Name("FileName").Visibility("Collapsed").Margin("0,4,0,0")
        SettingMgrGui.Glyph(card,"arrow_right",21,"TextSub").Grid_Column(1).Margin("24,0")
        dst := card.Add("StackPanel").Grid_Column(2).VerticalAlignment("Center")
        this._Heading(dst,"layer","当前配置")
        this._Label(dst,"").Name("MergeTarget").FontWeight("SemiBold").FontSize(17)
        bar := page.Add("Grid").Grid_Row(1).Margin("0,14,0,10")
        bar.Cols("Auto","*","Auto")
        this._Label(bar,GetLang("来源分组")).FontWeight("SemiBold").FontSize(16)
        this._Label(bar,"","TextSub").Grid_Column(1).Name("SourceTotal").FontSize(13).Margin("12,0")
        this._SearchBox(bar.Add("Grid").Grid_Column(2),"CatalogSearch","查找分组或模块")
        body := this._Card(page).Grid_Row(2).Add("Grid")
        this._Scroll(body,"Catalog")
        this._Label(body,"","TextSub").Name("CatalogEmpty").HorizontalAlignment("Center")
        this._Label(page,GetLang("下一步可按分组、模块或单个宏选择导入内容。"),"TextSub").Grid_Row(3).Margin("0,10,0,0").FontSize(13)
    }

    _MacroPage(page) {
        page.Rows("Auto","*","Auto")
        this._SearchBox(this._Route(page,2).Add("Grid").Grid_Column(1),"MergeSearch","搜索分组、模块、宏或触发键")
        body := this._Card(page).Grid_Row(1).Add("Grid")
        body.Cols("27*","73*")
        side := body.Add("Border").Background("{DynamicResource ListAltBg}").CornerRadius("8,0,0,8")
            .BorderThickness("0,0,1,0").BorderBrush("{DynamicResource EditStroke}").Add("Grid")
        side.Rows("Auto","Auto","Auto","*")
        for i, label in ["全部宏","仅看已选"] {
            btn := side.Add("Button").Name("Scope" i).Style("{DynamicResource MergeFlat}").Grid_Row(i-1).Margin("6,3")
            row := btn.Add("Grid").Margin("8,7")
            row.Cols("Auto","*","Auto")
            SettingMgrGui.Glyph(row,i == 1 ? "layer" : "shield_checkmark",16,"TextLink").Margin("0,0,6,0")
            this._Label(row,GetLang(label)).Grid_Column(1)
            this._Label(row,"","TextSub").Grid_Column(2).Name("Total" i).FontSize(12)
        }
        this._Label(side,GetLang("来源分组") "  ·  " GetLang("已选择") " / " GetLang("总数"),"TextSub").Grid_Row(2).Margin(12).FontSize(12)
        this._Scroll(side.Add("Grid").Grid_Row(3),"Scopes")
        list := body.Add("Grid").Grid_Column(1)
        list.Rows("Auto","*","Auto")
        header := list.Add("CheckBox").Name("SelectResults").Style("{DynamicResource MergeCheck}").MinHeight(38)
            .Background("{DynamicResource ListAltBg}")
        fields := header.Add("Grid")
        fields.Cols("4*","4*","2.5*")
        this._Label(fields,"").Name("CheckTitle").FontSize(13)
        this._Label(fields,GetLang("分组 / 模块"),"TextSub").Grid_Column(1).FontSize(13)
        this._Label(fields,GetLang("触发键/类型"),"TextSub").Grid_Column(2).FontSize(13).HorizontalAlignment("Right")
        center := list.Add("Grid").Grid_Row(1)
        this._Label(center,GetLang("没有匹配的内容"),"TextSub").Name("NoResults").HorizontalAlignment("Center")
        rows := center.Add("ScrollViewer").Name("ResultScroll").VerticalScrollBarVisibility("Auto").Add("StackPanel")
        loop ConfigMergeGui.pageSize {
            i := A_Index
            row := rows.Add("Border").Name("Line" i).BorderThickness("0,1,0,0").BorderBrush("{DynamicResource EditStroke}")
            fields := row.Add("CheckBox").Name("Pick" i).Style("{DynamicResource MergeCheck}").MinHeight(41).Add("Grid")
            fields.Cols("4*","4*","2.5*")
            this._Label(fields,"").Name("MacroName" i).Margin("0,0,8,0")
            this._Label(fields,"","TextSub").Name("Location" i).Grid_Column(1).FontSize(13)
            badge := fields.Add("Border").Grid_Column(2).Background("{DynamicResource ListAltBg}").CornerRadius(4)
                .Padding("6,2").HorizontalAlignment("Right")
            this._Label(badge,"").Name("Trigger" i).FontSize(12)
        }
        bottom := list.Add("Grid").Grid_Row(2).Margin("10,5")
        bottom.Cols("*","Auto")
        this._Label(bottom,"","TextSub").Name("ScopeTitle").FontSize(13)
        pager := bottom.Add("StackPanel").Grid_Column(1).Orientation("Horizontal")
        for i, label in ["上一页","下一页"] {
            if i == 2 {
                pager.Add("ComboBox").Name("PageNumber").MinWidth(68)
                this._Label(pager,"","TextSub").Name("PageTotal").Margin("6,0")
            }
            arrow := pager.Add("Button").Name("Turn" i).ToolTip(GetLang(label)).Style("{DynamicResource MergeFlat}")
            SettingMgrGui.Glyph(arrow,i==1 ? "arrow_left" : "arrow_right",17,"TextMain").Margin(8)
        }
        summary := page.Add("Grid").Grid_Row(2).Margin("0,10,0,0")
        summary.Cols("*","Auto")
        this._Label(summary,"","TextLink").Name("SelectedTotal")
        SettingMgrGui.DialogButton(summary,"ClearBtn","清空选择").Grid_Column(1)
    }

    _ReviewPage(page) {
        page.Rows("Auto","Auto","Auto","*","Auto")
        this._Label(this._Route(page,3),"","TextSub").Name("ReviewTotal").Grid_Column(1).HorizontalAlignment("Right").FontSize(13)
        modes := page.Add("Grid").Grid_Row(1)
        modes.Cols("*","*","*")
        for i, option in [["layer","保留来源分组","按原结构新建分组"],["folder","导入指定分组","统一放入一个已有分组"],["arrow_swap","自定义分组映射","逐组指定导入位置"]] {
            shell := this._Card(modes).Name("ModeBorder" i).Grid_Column(i-1).Margin("3,0")
            choice := shell.Add("Button").Name("Mode" i).Style("{DynamicResource MergeFlat}").Add("Grid").Margin("12,10")
            choice.Cols("Auto","*")
            SettingMgrGui.Glyph(choice,option[1],19,"TextLink").Margin("0,0,10,0")
            stack := choice.Add("StackPanel").Grid_Column(1)
            this._Label(stack,GetLang(option[2])).FontWeight("SemiBold").ToolTip(GetLang(option[2]))
            this._Label(stack,GetLang(option[3]),"TextSub").FontSize(12).Margin("0,4,0,0").ToolTip(GetLang(option[3]))
        }
        bar := page.Add("Grid").Grid_Row(2).Margin("0,14,0,10")
        bar.Cols("Auto","*","Auto")
        this._Label(bar,GetLang("分组去向")).FontWeight("SemiBold").FontSize(16)
        this._Label(bar,"","TextSub").Name("NewTotal").Grid_Column(1).Margin("12,0").FontSize(13)
        bar.Add("ComboBox").Grid_Column(1).Name("SingleTarget").Margin("12,0").Visibility("Collapsed")
        this._SearchBox(bar.Add("Grid").Grid_Column(2),"MapSearch","搜索来源或目标分组")
        body := this._Card(page).Grid_Row(3).Add("Grid")
        body.Rows("Auto","*")
        header := body.Add("Grid").Background("{DynamicResource ListAltBg}").MinHeight(38)
        header.Cols("*","*","*")
        for i, label in ["来源分组","已选内容","目标分组"]
            this._Label(header,GetLang(label),"TextSub").Grid_Column(i-1).Margin("14,0").FontSize(13)
        center := body.Add("Grid").Grid_Row(1)
        this._Scroll(center,"Destinations")
        this._Label(center,GetLang("没有匹配的内容"),"TextSub").Name("NoMappings").HorizontalAlignment("Center")
        this._Label(page,GetLang("只新建模块，已有宏保持不变。同名新分组自动追加序号。"),"TextSub").Grid_Row(4).Margin("0,10,0,0").FontSize(13)
    }


    _Heading(parent, icon, label) {
        row := parent.Add("StackPanel").Orientation("Horizontal").Margin("0,0,0,6")
        SettingMgrGui.Glyph(row, icon, 17, "TextLink").Margin("0,0,2,0")
        row.Add("TextBlock").Text(GetLang(label)).Foreground("{DynamicResource TextSub}").FontSize(13).VerticalAlignment("Center")
    }

    _CheckStyle() {
        return '
        (
        <Style x:Key="MergeFlat" TargetType="Button">
          <Setter Property="Cursor" Value="Hand"/>
          <Setter Property="Background" Value="Transparent"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="Button">
                <Border x:Name="Flat" CornerRadius="5" Background="{TemplateBinding Background}">
                  <ContentPresenter VerticalAlignment="Center"/>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Flat" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>
                  <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Flat" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>
                  <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Flat" Property="Opacity" Value="0.35"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Style>
        <Style x:Key="MergeCheck" TargetType="CheckBox">
          <Setter Property="Cursor" Value="Hand"/>
          <Setter Property="Foreground" Value="{DynamicResource TextMain}"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="CheckBox">
                <Border x:Name="Row" Background="Transparent" Padding="5,6,5,6">
                  <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="26"/><ColumnDefinition/></Grid.ColumnDefinitions>
                    <Border x:Name="Box" Width="16" Height="16" CornerRadius="4" BorderThickness="1"
                            HorizontalAlignment="Left" BorderBrush="{DynamicResource TextSub}">
                      <TextBlock x:Name="Mark" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12"
                                 HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource ActionText}"/>
                    </Border>
                    <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
                  </Grid>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Row" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>
                  <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Row" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>
                  <Trigger Property="IsChecked" Value="True">
                    <Setter TargetName="Row" Property="Background" Value="{DynamicResource IconBadgeBg}"/>
                    <Setter TargetName="Box" Property="Background" Value="{DynamicResource ActionBg}"/>
                    <Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource ActionBg}"/>
                    <Setter TargetName="Mark" Property="Text" Value="&#xE73E;"/>
                  </Trigger>
                  <Trigger Property="Tag" Value="Partial">
                    <Setter TargetName="Box" Property="Background" Value="{DynamicResource ActionBg}"/>
                    <Setter TargetName="Box" Property="BorderBrush" Value="{DynamicResource ActionBg}"/>
                    <Setter TargetName="Mark" Property="Text" Value="&#xE738;"/>
                  </Trigger>
                  <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Row" Property="Opacity" Value="0.5"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Style>
        )'
    }


    OnWindowClosing(state, ctrl, event) {
        this.closed := true
        if (this._instanceKey != "" && ConfigMergeGui.instances.Get(this._instanceKey, "") == this)
            ConfigMergeGui.instances.Delete(this._instanceKey)
        this.ui := ""
        this.CleanupSource()
        try {
            if (!XAMLHost.IsDaemonAlive())
                XAMLHost.ResetDaemon()
        }
    }

    OnWindowLoad(state, ctrl, event) {
        try {
            XamlWin.OnLoadTheme(this.ui)
            this.RefreshLocalConfigList()
            this.PopulateListView()
        } finally {
            this.ui.Update("Window", "Opacity", "1")
        }
    }

    OnCancelClick(state := unset, ctrl := unset, event := unset) {
        if IsObject(this.ui)
            this.ui.Update("Window", "Close", "")
    }

    Close() {
        this.closed := true
        if IsObject(this.ui) {
            try this.ui.Update("Window", "Close", "")
            this.ui := ""
        }
        this.CleanupSource()
    }

    OnClose() {
        this.Close()
    }

    RefreshLocalConfigList() {
        settingList := StrSplit(MainSoftData.SettingArrStr, "π")
        this._localSettings := []
        for name in settingList {
            if (Compat_IsSettingName(name) && !(name = MySoftData.CurSettingName) && DirExist(RmtPaths.Profile(name)))
                this._localSettings.Push(name)
        }
        if (!IsObject(this.ui))
            return

        this._applyingUI := true
        try {
            this.ui.Update("LocalConfigDDL", "ClearItems", "")
            idx := -1
            for name in this._localSettings {
                if this.SourceType == "local" && this.SourceName == name
                    idx := A_Index - 1
                content := SubStr(name,1,1) == "{" ? "{}" name : name
                this.ui.Update("LocalConfigDDL", "AddXamlItem",
                    '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Content="' EscapeXamlXml(content) '"/>')
            }
            this.ui.Update("LocalConfigDDL","AddXamlItem",this._Option(GetLang("自定义")))
            if this.SourceType == "file"
                idx := this._localSettings.Length
            this.ui.Update("LocalConfigDDL", "SelectedIndex", idx)
            this.ui.Update("MergeTarget", "Text", MySoftData.CurSettingName)
            this.ui.Update("MergeTarget", "ToolTip", MySoftData.CurSettingName)
            if idx < 0 && this.SourceType == "local" {
                this.CleanupSource()
                this.TreeRoot := ""
                this.PopulateListView()
            }
        } finally {
            this._applyingUI := false
        }
    }

    OnSelectFile(state := unset, ctrl := unset, event := unset) {
        if this.SourceType != "file" || this.stage != 1
            return
        selectedFile := FileSelect(1, , GetLang("选择要合并导入的 RMT 文件"), "RMT Files (*.rmt)")
        if (selectedFile == "")
            return

        SplitPath selectedFile, &fileName, , &fileExt, &fileNameNoExt
        if (fileExt != "rmt") {
            RmtDialog.Info(GetLang("请选择 .rmt 文件！"), GetLang("错误"), this.ui.wpfHwnd)
            return
        }

        this.CleanupSource()
        this.SourceType := "file"
        this.SourceName := fileNameNoExt
        this.IsFromRmt := true

        try {
            RmtProgress.Run(GetLang("正在加载配置"), fileNameNoExt
                , (progress) => this.LoadRmtSourceConfig(selectedFile, ObjBindMethod(progress, "Report"))
                , this.ui.wpfHwnd)
        } catch as e {
            this.CleanupSource()
            this.SourceType := "file"
            this.TreeRoot := ""
            this.PopulateListView()
            RmtDialog.Info(GetLang("解包失败: ") e.Message, GetLang("错误"), this.ui.wpfHwnd)
        }
    }

    OnLocalConfigChange(state := unset, ctrl := unset, event := unset) {
        if (this._applyingUI)
            return
        idx := this.ui.Query("LocalConfigDDL>SelectedIndex")
        if !IsNumber(idx) || idx < 0 || idx > this._localSettings.Length
            return
        if idx == this._localSettings.Length {
            if this.SourceType != "file" {
                this.CleanupSource()
                this.SourceType := "file"
                this.TreeRoot := ""
                this.PopulateListView()
            }
            return
        }
        configName := this._localSettings[Integer(idx) + 1]
        if configName = MySoftData.CurSettingName || (this.SourceType == "local" && this.SourceName == configName && this.TreeRoot)
            return

        this.CleanupSource()
        this.SourceType := "local"
        this.SourceName := configName
        settingDir := RmtPaths.Profile(configName)
        this.IsFromRmt := false
        try {
            RmtProgress.Run(GetLang("正在加载配置"), configName
                , (*) => this.LoadLocalSourceConfig(settingDir), this.ui.wpfHwnd)
        } catch as e {
            this.CleanupSource()
            this.ui.Update("LocalConfigDDL", "SelectedIndex", -1)
            this.TreeRoot := ""
            this.PopulateListView()
            RmtDialog.Info(GetLang("导入失败: ") e.Message, GetLang("错误"), this.ui.wpfHwnd)
        }
    }

    LoadLocalSourceConfig(settingDir) {
        if !DirExist(settingDir)
            throw Error(GetLang("源配置目录不存在"))
        Compat_RejectReparseAncestors(settingDir)
        Compat_CheckPlainTree(settingDir)
        ; 1.2.2 的 INI 转换会移除旧文件。只在副本升级，取消、导出都不改变原方案。
        Compat_FlushProfile(settingDir)
        Compat_ValidateProfile(settingDir)
        this._localStamp := Compat_SourceStamp(settingDir, &bytes)
        this.SourcePath := MergeUtil.NewTempDir()
        Cfg_RequireSpace(this.SourcePath, bytes)
        DirCopy(settingDir, this.SourcePath, true)
        Compat_CheckPlainTree(this.SourcePath)
        Compat_UpgradeDir(this.SourcePath)
        Compat_RebindIcons(this.SourcePath, this.SourcePath)
        this.LoadSourceConfig(this.SourcePath)
    }

    LoadRmtSourceConfig(file, report) {
        this._package := file
        this._packageStamp := FileStamp(file)
        this.SourcePath := MergeUtil.PrepareTempFromRmt(file, report)
        this.LoadSourceConfig(this.SourcePath)
    }

    CleanupSource() {
        if this.SourcePath != ""
            MergeUtil.CleanupTemp(this.SourcePath)
        this.SourceType := ""
        this.SourcePath := ""
        this.SourceName := ""
        this.IsFromRmt := false
    }

    LoadSourceConfig(settingDir) {
        this._sourceStamp := Compat_SourceStamp(settingDir)
        this.TreeRoot := MergeUtil.ParseSourceConfig(settingDir)
        this.PopulateListView()
    }

    ; 窗口可以一直开着。目录被删除或宏表被替换时，不把旧选择与新资源混合。
    _CheckSource(tree) {
        if !IsObject(this.ui) || tree != this.TreeRoot
            return false
        try {
            if this.SourcePath == "" || !DirExist(this.SourcePath)
                throw Error(GetLang("源配置目录不存在"))
            if this.SourceType == "local" {
                original := RmtPaths.Profile(this.SourceName)
                Compat_RejectReparseAncestors(original)
                if !DirExist(original) || !(Compat_SourceStamp(original) == this._localStamp)
                    throw Error(GetLang("来源配置已变化，请重新选择。"))
            } else if (this.SourceType == "file" && FileStamp(this._package) != this._packageStamp)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
            if !(Compat_SourceStamp(this.SourcePath) == this._sourceStamp)
                throw Error(GetLang("来源配置已变化，请重新选择。"))
            return true
        } catch as err {
            this.CleanupSource()
            this.TreeRoot := ""
            this.ui.Update("LocalConfigDDL", "SelectedIndex", -1)
            this.PopulateListView()
            this.RefreshLocalConfigList()
            RmtDialog.Info(err.Message, GetLang("错误"), this.ui.wpfHwnd)
            return false
        }
    }

    static pageSize := 40

    _BindWizard() {
        for name in ["CatalogSearch","MergeSearch","MapSearch"] {
            this.ui.Track(name)
            this.ui.OnEvent(name,"TextChanged",ObjBindMethod(this,"_Search",name))
        }
        for name, args in Map("BackBtn",["_Move",-1],"NextBtn",["_Move",1],"Scope1",["_Scope",1],"Scope2",["_Scope",2],
            "Turn1",["_Turn",-1],"Turn2",["_Turn",1],"SelectResults",["_Toggle",0],"ClearBtn",["_Toggle",-1])
            this.ui.OnEvent(name,"Click",ObjBindMethod(this,args[1],args[2]))
        loop 3
            this.ui.OnEvent("Mode" A_Index,"Click",ObjBindMethod(this,"_Mode",A_Index))
        loop ConfigMergeGui.pageSize
            this.ui.OnEvent("Pick" A_Index,"Click",ObjBindMethod(this,"_Toggle",A_Index))
        this.ui.OnEvent("PageNumber","SelectionChanged",ObjBindMethod(this,"_Turn",0))
        this.ui.OnEvent("SingleTarget","SelectionChanged",ObjBindMethod(this,"_Target",0))
    }

    _BindRow(name, method, index, event := "Click") {
        this.dynamicNames.Push(name)
        this.ui.OnEvent(name,event,ObjBindMethod(this,method,index))
    }

    _Row() {
        return XAML_Generator("Grid").SetProp("xmlns","http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .SetProp("xmlns:x","http://schemas.microsoft.com/winfx/2006/xaml")
    }

    _Option(label) {
        return XAML_Generator("ComboBoxItem").SetProp("xmlns","http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .Content(label).ToString()
    }

    ; 每次只发送有变化的行，避免一次勾选刷新所有分组和整页文本。
    _Set(name, prop, value) {
        key := name "." prop
        if this.last.Has(key) && this.last[key] == value
            return
        this.last[key] := value
        this.pending.Push({ControlName:name,PropertyName:prop,Value:value})
    }

    _Show(name, visible) {
        this._Set(name,"Visibility",visible ? "Visible" : "Collapsed")
    }

    _Text(name, label) {
        this._Set(name,"Text",label)
        this._Set(name,"ToolTip",label)
    }

    _Flush() {
        batch := this.pending
        this.pending := []
        if batch.Length
            this.ui.BatchUpdate(batch)
    }

    _Counts(groups, modules, macros) {
        return Format(GetLang("{} 个分组"),groups) "  ·  " Format(GetLang("{} 个模块 · {} 个宏"),modules,macros)
    }

    PopulateListView() {
        if IsObject(this.ui)
            this.ui.RunEditorRefresh(ObjBindMethod(this,"_ResetSource"))
    }

    _ResetSource() {
        for name in this.dynamicNames
            if this.ui.events.Has(name)
                this.ui.events.Delete(name)
        this.dynamicNames := []
        this.last := Map(), this.pending := []
        this.scopes := [ {Name:GetLang("全部宏"),Items:[]}, {Name:GetLang("仅看已选"),Items:[]} ]
        this.groups := [], this.items := this.scopes[1].Items
        this.scope := 1, this.page := 1, this.pages := 0, this.mode := 1
        this.queries := Map("CatalogSearch","","MergeSearch","","MapSearch","")
        this.stage := 1
        this.matches := [], this.rows := [], this.selected := 0, this.plan := Map()
        for name in this.queries {
            this.ui.Update(name,"Text","")
            this._Show(name "Hint",true)
        }
        for panel in ["Scopes","Destinations","SingleTarget"]
            this.ui.Update(panel,"ClearItems","")
        this.targets := MySoftData.MacroGroupOrder.Clone()
        this.names := MySoftData.MacroGroups.Clone()
        this.single := this.targets[1]
        for id in this.targets
            this.ui.Update("SingleTarget","AddXamlItem",this._Option(this.names[id]))
        this.ui.Update("SingleTarget","SelectedIndex",0)
        this.targetProfile := MySoftData.CurSettingName
        this._Text("MergeTarget",this.targetProfile)
        this._Show("SourceHint",this.SourceType == "")
        this._Show("SelectFileBtn",this.SourceType == "file")
        this._Show("FileName",this.IsFromRmt)
        this._Text("FileName",this.SourceName ".rmt")
        for i in [2,3] {
            this._Text("From" i,this.SourceName (this.IsFromRmt ? ".rmt" : ""))
            this._Text("To" i,this.targetProfile)
        }
        if this.TreeRoot
            this._IndexSource()
        this._Text("SourceTotal",this.TreeRoot ? this._Counts(this.groups.Length,this.scopes.Length-2-this.groups.Length,this.items.Length) : "")
        this._Catalog()
        this._Move(0)
    }

    _IndexSource() {
        data := this.TreeRoot.GroupData
        byGroup := Map(), used := Map()
        for id, name in this.names
            used[name] := true
        for tab in this.TreeRoot.Children {
            for node in tab.Children {
                if !node.Children.Length
                    continue
                if !byGroup.Has(node.SourceGroupID)
                    byGroup[node.SourceGroupID] := []
                byGroup[node.SourceGroupID].Push(node)
            }
        }
        for id in data.MacroGroupOrder {
            if !byGroup.Has(id)
                continue
            name := data.MacroGroups[id], suggested := name
            while used.Has(suggested)
                suggested := name " (" (A_Index+1) ")"
            used[suggested] := true
            g := {ID:id,Name:name,NewName:suggested,Target:"",Items:[],Modules:byGroup[id],Summary:"",
                Expanded:!this.groups.Length,Details:false,Index:this.scopes.Length+1}
            this.groups.Push(g)
            this.scopes.Push(g)
            for node in g.Modules {
                node.Name := node.ModuleName
                node.Index := this.scopes.Length+1
                node.Items := node.Children
                this.scopes.Push(node)
                g.Summary .= (g.Summary == "" ? "" : "、") node.Name
                symbol := GetTableSymbol(node.TabIndex)
                wheel := node.HasOwnProp("Kind") ? node.Kind == "Wheel" : symbol == "Menu"
                for item in node.Items {
                    item.Title := item.DisplayName != "" ? item.DisplayName : GetLang("宏") " " item.ItemIndex
                    gesture := item.HasOwnProp("Options") ? (item.Options.TriggerSource == "Mouse" || item.Options.TriggerSource == "Touch")
                        : symbol == "Gesture"
                    item.Trigger := item.TriggerKey == "" ? GetLang("无触发键")
                        : gesture ? GestureDisplay(item.TriggerKey) : item.TriggerKey
                    item.Location := name "  ›  " node.Name
                    item.SearchText := item.Location Chr(10) item.Title Chr(10) item.Trigger Chr(10) item.TriggerKey Chr(10) item.TabName
                    item.MenuScope := wheel ? node.Index : 0
                    this.items.Push(item)
                    g.Items.Push(item)
                }
            }
            this._AddScope(g,true)
            for node in g.Modules
                this._AddScope(node,false)
            this._AddMapping(g)
        }
    }

    _Catalog() {
        query := this.queries["CatalogSearch"]
        batch := [{ControlName:"Catalog",PropertyName:"ClearItems",Value:""}]
        count := 0
        for g in this.groups {
            if query != "" && !InStr(g.Name Chr(10) g.Summary,query)
                continue
            if !Mod(count,2) {
                row := this._Row()
                row.Cols("*","*")
            }
            cell := row.Add("Border").Grid_Column(Mod(count,2)).BorderThickness("0,0,1,1")
                .BorderBrush("{DynamicResource EditStroke}").Padding("12,10").Add("Grid")
            cell.Cols("Auto","*")
            kind := SettingMgrGui.Prototype._ProfileIcon(g.Name)
            badge := cell.Add("Border").CornerRadius(18).Width(36).Height(36).Margin("0,0,10,0").Background("{DynamicResource IconBadgeBg}")
            SettingMgrGui.Glyph(badge,kind[2],18,kind[3])
            content := cell.Add("StackPanel").Grid_Column(1)
            title := content.Add("Grid")
            title.Cols("*","Auto")
            this._Label(title,g.Name).FontWeight("SemiBold")
            this._Label(title,Format(GetLang("{} 个模块 · {} 个宏"),g.Modules.Length,g.Items.Length),"TextSub").Grid_Column(1).FontSize(12)
            this._Label(content,g.Summary,"TextSub").FontSize(13).Margin("0,6,0,0")
            tip := g.Name Chr(10) g.Summary
            cell.ToolTip(SubStr(tip,1,1) == "{" ? "{}" tip : tip)
            if !Mod(++count,2)
                batch.Push({ControlName:"Catalog",PropertyName:"AddXamlItem",Value:row.ToString()})
        }
        if Mod(count,2)
            batch.Push({ControlName:"Catalog",PropertyName:"AddXamlItem",Value:row.ToString()})
        this.ui.BatchUpdate(batch)
        this._Show("CatalogEmpty",!count)
        empty := this.SourceType == "file" ? GetLang("请选择文件") "  (.rmt)" : GetLang("请先选择源配置")
        this._Set("CatalogEmpty","Text",this.TreeRoot ? GetLang("没有匹配的内容") : empty)
        this._Flush()
    }

    _AddScope(node, group) {
        i := node.Index
        row := this._Row().Name("Nav" i).Margin("5,1")
        row.Cols("26","*","30")
        if group
            row.Add("Button").Name("Expand" i).Style("{DynamicResource MergeFlat}").Add("TextBlock")
                .Name("Arrow" i).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(11).Margin(6).Foreground("{DynamicResource TextSub}")
        btn := row.Add("Button").Name("Scope" i).Grid_Column(1).Style("{DynamicResource MergeFlat}")
        tip := group ? node.Name : node.Name "  ·  " node.TabName
        btn.ToolTip(SubStr(tip,1,1) == "{" ? "{}" tip : tip)
        line := btn.Add("Grid").Margin(group ? "3,7" : "12,6,3,6")
        line.Cols("Auto","*","Auto")
        SettingMgrGui.Glyph(line,group ? "layer" : "folder",15,"TextSub").Margin("0,0,5,0")
        this._Label(line,node.Name).FontSize(13)
            .Grid_Column(1).FontWeight(group ? "SemiBold" : "Normal")
        this._Label(line,"","TextSub").Name("Count" i).Grid_Column(2).FontSize(12)
        row.Add("CheckBox").Name("Batch" i).Grid_Column(2).Style("{DynamicResource MergeCheck}").ToolTip(GetLang("全选") " " node.Name)
        this.ui.Update("Scopes","AddXamlItem",row.ToString())
        if group
            this._BindRow("Expand" i,"_Expand",i)
        this._BindRow("Scope" i,"_Scope",i)
        this._BindRow("Batch" i,"_Batch",i)
    }

    _Search(name, state, *) {
        if !state.Has(name) || !IsObject(this.ui)
            return
        query := Trim(state[name])
        this._Show(name "Hint",state[name] == "")
        this._Flush()
        if query == this.queries[name]
            return
        this.queries[name] := query
        if name == "CatalogSearch"
            this._Catalog()
        else if name == "MergeSearch"
            this._Scope(this.scope)
        else
            this._Review()
    }

    _Move(delta, *) {
        stage := this.stage + delta
        if stage < 1 || stage > 3 || (stage > 1 && !this.items.Length) || (stage == 3 && !this.selected)
            return
        this.stage := stage
        loop 3 {
            i := A_Index
            this._Show("Page" i,stage == i)
            this._Set("Step" i,"Foreground",i <= stage ? "{DynamicResource TextLink}" : "{DynamicResource TextSub}")
            this._Set("Circle" i,"Background",i <= stage ? "{DynamicResource ActionBg}" : "{DynamicResource InputBg}")
            this._Set("Number" i,"Foreground",i <= stage ? "{DynamicResource ActionText}" : "{DynamicResource TextSub}")
            this._Set("Number" i,"Text",i < stage ? "✓" : i)
        }
        for name in ["BackBtn","ExportBtn"]
            this._Show(name,stage > 1)
        this._Show("NextBtn",stage != 3)
        this._Show("ExecuteBtn",stage == 3)
        if stage == 2
            this._Refresh()
        else if stage == 3
            this._Review()
        else {
            this._Set("NextBtn","IsEnabled",this.items.Length ? "True" : "False")
            this._Flush()
        }
    }

    _Expand(i, *) {
        g := this.scopes[i]
        g.Expanded := !g.Expanded
        if !g.Expanded && this.scope > i && this.scope <= i+g.Modules.Length
            this._Scope(i)
        else
            this._Refresh()
    }

    _Scope(i, *) {
        if this.scope != i && this.queries["MergeSearch"] != "" {
            this.ui.Update("MergeSearch","Text","")
            this.queries["MergeSearch"] := ""
            this._Show("MergeSearchHint",true)
        }
        this.scope := i
        this.page := 1
        this._Refresh(true)
    }

    _Turn(delta, *) {
        if this.stage != 2
            return
        idx := delta ? this.page+delta-1 : this.ui.Query("PageNumber>SelectedIndex")
        if IsNumber(idx) && idx >= 0 && idx < this.pages && idx+1 != this.page {
            this.page := Integer(idx)+1
            this._Refresh(true)
        }
    }

    _Batch(i, *) {
        scope := this.scopes[i]
        checked := scope.Count < scope.Items.Length
        for item in scope.Items
            item.IsChecked := checked
        this._Refresh()
    }

    ; 搜索结果可跨页批选。菜单项共享一个菜单，必须一起勾选和导入。
    _Toggle(slot, *) {
        if this.stage != 2
            return
        if slot < 0 {
            for item in this.items
                item.IsChecked := false
        } else if !slot {
            checked := this.matchedCount < this.matches.Length
            for item in this.matches
                this._Pick(item,checked)
        } else if this.rows.Has(slot) {
            ; 仅看已选时下一条会顶替刚取消的行，须还原控件自身的切换。
            this.last.Delete("Pick" slot ".IsChecked")
            this._Pick(this.rows[slot],!this.rows[slot].IsChecked)
        }
        this._Refresh()
    }

    _Pick(item, checked) {
        if item.MenuScope {
            for sibling in this.scopes[item.MenuScope].Items
                sibling.IsChecked := checked
        } else
            item.IsChecked := checked
    }

    _Check(name, count, total) {
        this._Set(name,"IsChecked",total && count == total ? "True" : "False")
        this._Set(name,"Tag",count && count < total ? "Partial" : "All")
    }

    _Refresh(reset := false) {
        this.matches := [], this.matchedCount := 0
        query := this.queries["MergeSearch"]
        picked := this.scopes[2].Items := []
        modules := 0, groups := 0
        for g in this.groups {
            g.Count := g.ModuleCount := 0
            this._Set("Arrow" g.Index,"Text",Chr(g.Expanded ? 0xE70D : 0xE76C))
            this._Set("Expand" g.Index,"ToolTip",GetLang(g.Expanded ? "收起" : "展开"))
            for node in g.Modules {
                node.Count := 0
                this._Show("Nav" node.Index,g.Expanded)
                for item in node.Items {
                    if item.IsChecked {
                        picked.Push(item)
                        node.Count++
                    }
                }
                g.Count += node.Count
                g.ModuleCount += node.Count > 0
            }
            modules += g.ModuleCount
            groups += g.Count > 0
        }
        this.selected := picked.Length
        for i, node in this.scopes {
            this._Set("Scope" i,"Background",this.scope == i ? "{DynamicResource IconBadgeBg}" : "Transparent")
            if i <= 2
                this._Set("Total" i,"Text",node.Items.Length)
            else {
                this._Set("Count" i,"Text",node.Count "/" node.Items.Length)
                this._Check("Batch" i,node.Count,node.Items.Length)
            }
        }
        scope := this.scopes[this.scope]
        for item in scope.Items {
            if query == "" || InStr(item.SearchText,query) {
                this.matches.Push(item)
                this.matchedCount += item.IsChecked
            }
        }
        total := this.matches.Length
        this._Check("SelectResults",this.matchedCount,total)
        this._Set("SelectResults","IsEnabled",total ? "True" : "False")
        action := query != "" ? "全选搜索结果" : this.scope == 2 ? "取消全选" : "全选"
        this._Text("CheckTitle",GetLang(action) " (" total ")")
        this._Text("ScopeTitle",scope.Name "  ·  " Format(GetLang("{} 个宏"),total))
        this._Text("SelectedTotal",GetLang("已选择") "   " this._Counts(groups,modules,this.selected))
        this._Text("ReviewTotal",this._Counts(groups,modules,this.selected))
        for name in ["NextBtn","ExportBtn","ClearBtn"]
            this._Set(name,"IsEnabled",this.selected ? "True" : "False")
        this._Show("NoResults",!total)
        size := ConfigMergeGui.pageSize
        pages := Max(1,Ceil(total/size))
        this.page := Min(this.page,pages)
        if pages != this.pages {
            reset := true
            this.pages := pages
            batch := [{ControlName:"PageNumber",PropertyName:"ClearItems",Value:""}]
            loop pages
                batch.Push({ControlName:"PageNumber",PropertyName:"AddXamlItem",Value:this._Option(A_Index)})
            this.ui.BatchUpdate(batch)
            this._Set("PageTotal","Text","/ " pages)
        }
        if reset || this.last.Get("PageNumber.SelectedIndex",-1) != this.page-1
            this.ui.Update("PageNumber","SelectedIndex",this.page-1)
        this.last["PageNumber.SelectedIndex"] := this.page-1
        this._Set("Turn1","IsEnabled",this.page > 1 ? "True" : "False")
        this._Set("Turn2","IsEnabled",this.page < pages ? "True" : "False")
        this.rows := []
        loop size {
            i := A_Index, index := (this.page-1)*size+i
            this._Show("Line" i,index <= total)
            if index > total
                continue
            item := this.matches[index]
            this.rows.Push(item)
            this._Set("Pick" i,"IsChecked",item.IsChecked ? "True" : "False")
            this._Text("MacroName" i,item.Title)
            this._Text("Location" i,item.Location)
            this._Text("Trigger" i,item.MenuScope ? GetLang("轮盘宏") : item.Trigger)
            this._Set("Pick" i,"ToolTip",item.TabName "  ·  " item.Location (item.MenuScope ? Chr(10) GetLang("菜单模块将整体导入。") : ""))
        }
        this._Flush()
        if reset
            this.ui.Update("ResultScroll","ScrollToTop","")
    }


    _AddMapping(g) {
        i := g.Index
        root := this._Row().Name("Mapping" i)
        root.Rows("Auto","Auto")
        row := root.Add("Border").BorderBrush("{DynamicResource EditStroke}").BorderThickness("0,1,0,0")
            .Padding("10,8").Add("Grid").MinHeight(36)
        row.Cols("*","*","*")
        btn := row.Add("Button").Name("Detail" i).Style("{DynamicResource MergeFlat}").Add("Grid")
        btn.Cols("Auto","*")
        this._Label(btn,"").Name("Twist" i).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12).Margin("5,0,8,0")
        this._Label(btn,g.Name).Grid_Column(1).FontWeight("SemiBold").ToolTip(SubStr(g.Name,1,1) == "{" ? "{}" g.Name : g.Name)
        this._Label(row,"","TextSub").Name("Picked" i).Grid_Column(1).Margin("6,0,30,0").FontSize(13)
        SettingMgrGui.Glyph(row,"arrow_right",16,"TextSub").Grid_Column(1).HorizontalAlignment("Right").Margin("0,0,14,0")
        this._Label(row,"","TextLink").Grid_Column(2).Name("Destination" i).Margin("8,0")
        combo := row.Add("ComboBox").Name("MapTo" i).Grid_Column(2).SelectedIndex(0)
        combo.Add("ComboBoxItem").Content(GetLang("新建分组") " · " g.NewName)
        for id in this.targets
            combo.Add("ComboBoxItem").Content(this.names[id])
        root.Add("TextBlock").Name("Details" i).Grid_Row(1).TextWrapping("Wrap").Margin("36,4,16,12")
            .Foreground("{DynamicResource TextSub}").FontSize(13)
        this.ui.Update("Destinations","AddXamlItem",root.ToString())
        this._BindRow("MapTo" i,"_Target",i,"SelectionChanged")
        this._BindRow("Detail" i,"_Detail",i)
    }

    _Detail(i, *) {
        g := this.scopes[i]
        g.Details := !g.Details
        this._Review()
    }

    _Mode(i, *) {
        this.ui.Update("MapSearch","Text","")
        this.queries["MapSearch"] := ""
        this._Show("MapSearchHint",true)
        this.mode := i
        this._Review()
    }

    _Target(i, *) {
        if this.stage != 3
            return
        idx := this.ui.Query((i ? "MapTo" i : "SingleTarget") ">SelectedIndex")
        if !IsNumber(idx) || idx < 0
            return
        pos := Integer(idx) + (i ? 0 : 1)
        if pos > this.targets.Length
            return
        if i
            this.scopes[i].Target := pos ? this.targets[pos] : ""
        else
            this.single := this.targets[pos]
        this._Review()
    }

    _Review() {
        this.plan := Map()
        loop 3 {
            active := this.mode == A_Index
            this._Set("ModeBorder" A_Index,"BorderBrush",active ? "{DynamicResource TextLink}" : "{DynamicResource EditStroke}")
            this._Set("ModeBorder" A_Index,"Background",active ? "{DynamicResource IconBadgeBg}" : "{DynamicResource InputBg}")
        }
        this._Show("SingleTarget",this.mode == 2)
        this._Show("NewTotal",this.mode != 2)
        query := this.queries["MapSearch"], added := 0, shown := 0
        for g in this.groups {
            i := g.Index
            if !g.Count {
                this._Show("Mapping" i,false)
                continue
            }
            id := this.mode == 1 ? "" : this.mode == 2 ? this.single : g.Target
            name := id == "" ? g.NewName : this.names[id]
            this.plan[g.ID] := {ID:id,Name:name}
            added += id == ""
            visible := query == "" || InStr(g.Name Chr(10) name,query)
            this._Show("Mapping" i,visible)
            if !visible
                continue
            shown++
            this._Text("Picked" i,Format(GetLang("{} 个模块 · {} 个宏"),g.ModuleCount,g.Count))
            this._Text("Destination" i,(id == "" ? GetLang("新建分组") " · " : "") name)
            this._Show("Destination" i,this.mode != 3)
            this._Show("MapTo" i,this.mode == 3)
            this._Set("Twist" i,"Text",Chr(g.Details ? 0xE70D : 0xE76C))
            this._Set("Detail" i,"ToolTip",GetLang(g.Details ? "收起" : "展开"))
            this._Show("Details" i,g.Details)
            if g.Details {
                details := ""
                for node in g.Modules {
                    if !node.Count
                        continue
                    names := ""
                    for item in node.Items
                        if item.IsChecked
                            names .= (names == "" ? "" : "、") item.Title
                    details .= (details == "" ? "" : Chr(10)) node.Name "  ·  " names
                }
                this._Set("Details" i,"Text",details)
            }
        }
        this._Show("NoMappings",!shown)
        this._Set("NewTotal","Text",GetLang("新建分组") "  ·  " added)
        this._Flush()
    }


    _CollectCheckedItems(node, arr) {
        if (!node)
            return
        if (node.Type == "Item" && node.IsChecked)
            arr.Push(node)
        if (node.HasOwnProp("Children")) {
            for child in node.Children
                this._CollectCheckedItems(child, arr)
        }
    }

    OnExecuteMerge(state := unset, ctrl := unset, event := unset) {
        if (!this.TreeRoot) {
            RmtDialog.Info(GetLang("请先选择源配置"), GetLang("提示"), this.ui.wpfHwnd)
            return
        }

        tree := this.TreeRoot
        if !this._CheckSource(tree)
            return
        checkedItems := []
        this._CollectCheckedItems(tree, checkedItems)

        if (checkedItems.Length == 0) {
            RmtDialog.Info(GetLang("请至少选择一个宏进行导入"), GetLang("提示"), this.ui.wpfHwnd)
            return
        }

        global MyMainWin
        if this.stage != 3
            return
        plan := this.plan
        try {
            if this.targetProfile != MySoftData.CurSettingName
                throw Error(GetLang("分组已变化，请重新确认导入位置。"))
            MergeUtil.ValidateGroupPlan(checkedItems,plan)
        } catch as err {
            RmtDialog.Info(err.Message,GetLang("提示"),this.ui.wpfHwnd)
            this.PopulateListView()
            return
        }
        sourceDir := this.SourcePath

        serialReplaceMap := MergeUtil.PreviewSerialReplaceMap(checkedItems, sourceDir)
        if (GetObjectCount(serialReplaceMap) > 0) {
            tipStr := GetLang("检测到以下资源序列号与当前配置存在冲突，将自动重命名：") "`n`n"
            shown := 0
            for oldSerial, newSerial in serialReplaceMap {
                tipStr .= "  - " oldSerial " → " newSerial "`n"
                shown++
                if (shown >= 30) {
                    tipStr .= "  ...`n"
                    break
                }
            }
            RmtDialog.Info(tipStr, GetLang("资源冲突提示"), this.ui.wpfHwnd)
        }

        varReplaceMap := MergeUtil.PreviewVarReplaceMap(checkedItems, sourceDir)
        if (GetObjectCount(varReplaceMap) > 0) {
            tipStr := GetLang("检测到以下变量名与当前配置存在冲突，将仅在导入侧自动重命名：") "`n`n"
            shown := 0
            for oldName, newName in varReplaceMap {
                tipStr .= "  - " oldName " → " newName "`n"
                shown++
                if (shown >= 30) {
                    tipStr .= "  ...`n"
                    break
                }
            }
            RmtDialog.Info(tipStr, GetLang("变量冲突提示"), this.ui.wpfHwnd)
        }

        moduleCount := MergeUtil.GetModuleCountFromItems(checkedItems)
        resultMsg := Format("{}: {}`n{}: {}`n{}: {}",
            GetLang("来源配置"), this.SourceName "  →  " MySoftData.CurSettingName,
            GetLang("导入模块数"), moduleCount,
            GetLang("导入宏数"), checkedItems.Length)

        if (!RmtDialog.Confirm(resultMsg, GetLang("确认合并导入"), this.ui.wpfHwnd))
            return

        if !this._CheckSource(tree) || this.stage != 3 || this.plan != plan
            return
        owner := this.ui.wpfHwnd
        applied := false
        try {
            if this.targetProfile != MySoftData.CurSettingName
                throw Error(GetLang("分组已变化，请重新确认导入位置。"))
            if MacroFileMustKeep("")
                throw Error(GetLang("当前软件无法读取此配置，请更新 RMT 或恢复可用的配置备份。"))
            if IsSet(MyMainWin) && IsObject(MyMainWin)
                MyMainWin._CommitMacroGroupEdits()
            result := RmtProgress.Run(GetLang("合并导入"), GetLang("正在应用配置")
                , (*) => MergeUtil.ExecuteMerge(checkedItems, this.SourceName, sourceDir, plan), this.ui.wpfHwnd)

            ; 资源和宏表已经提交，后续刷新失败时不能再次导入。
            applied := true
            OnSaveSetting()
            if IsSet(MyMainWin) && IsObject(MyMainWin)
                MyMainWin._RefreshMacroGroupViews()
            if SettingMgrGui.instances.Has("global")
                try SettingMgrGui.instances["global"].Refresh()

            successMsg := GetLang("合并导入成功") "!`n`n"
            successMsg .= Format("{}: {}`n", GetLang("创建模块数"), result.ModuleCount)
            successMsg .= Format("{}: {}`n", GetLang("导入宏数"), checkedItems.Length)
            successMsg .= Format("{}: {}", GetLang("来源配置"), result.SourceName)

            if (result.RenamedResources.Length > 0)
                successMsg .= "`n" Format("{}: {}", GetLang("重命名资源"), result.RenamedResources.Length)
            if (result.RenamedVariables.Length > 0)
                successMsg .= "`n" Format("{}: {}", GetLang("重命名变量"), result.RenamedVariables.Length)
            if (result.CopiedImages.Length > 0)
                successMsg .= "`n" Format("{}: {}", GetLang("复制图片"), result.CopiedImages.Length)

            RmtDialog.Info(successMsg, GetLang("成功"), owner)
        } catch as e {
            message := applied ? GetLang("宏已合并到内存，保存或应用失败，请勿重复导入。") : GetLang("合并导入失败:")
            RmtDialog.Info(message Chr(10) e.Message, GetLang("错误"), owner)
        } finally {
            if applied
                this.OnClose()
        }
    }

    ; 导出 .rmt：把勾选项打包成自洽最小配置目录 → 弹上传分享窗口
    OnExportRmt(state := unset, ctrl := unset, event := unset) {
        if (!this.TreeRoot) {
            RmtDialog.Info(GetLang("请先选择源配置"), GetLang("提示"), this.ui.wpfHwnd)
            return
        }

        tree := this.TreeRoot
        if !this._CheckSource(tree)
            return
        checkedItems := []
        this._CollectCheckedItems(tree, checkedItems)
        if (checkedItems.Length == 0) {
            RmtDialog.Info(GetLang("请至少选择一个宏进行导出"), GetLang("提示"), this.ui.wpfHwnd)
            return
        }

        sourceDir := this.SourcePath

        fileName := ShareExportUtil.SuggestName(checkedItems, this.SourceName)
        try package := ShareExportUtil.BuildPackage(checkedItems, sourceDir, fileName, this.ui.wpfHwnd)
        catch as e {
            RmtDialog.Info(GetLang("导出失败: ") e.Message, GetLang("错误"), this.ui.wpfHwnd)
            return
        }

        askMsg := Format("{}: {}`n{}: {}`n`n{}",
            GetLang("导出宏数"), checkedItems.Length,
            GetLang("文件"), package.Path,
            GetLang("是否继续发布到共享论坛？"))
        if (!RmtDialog.Confirm(askMsg, GetLang("导出完成"), this.ui.wpfHwnd))
            return

        this.OnClose()
        ShareUploadGui.ShowGui(package.Path, fileName, GetLang("配置"))
    }
}
