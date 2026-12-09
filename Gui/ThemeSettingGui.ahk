#Requires AutoHotkey v2.0

class ThemeSettingGui {
    static instances := Map()
    static _opening := false

    __new() {
        this.ui := 0
        this.closed := false
        this._instanceKey := ""
        this._themeKey := AppThemeUtil.DefaultThemeKey
        this._colors := Map()
        this._applyingTheme := false
    }

    static ShowGui() {
        key := "global"
        XamlUiDiag("ShowGui enter _opening=" ThemeSettingGui._opening " hasInst=" ThemeSettingGui.instances.Has(key), "Theme")
        XamlUiDiagDaemon("Theme.pre")
        if (ThemeSettingGui.instances.Has(key)) {
            oldInst := ThemeSettingGui.instances[key]
            hwnd := (IsObject(oldInst.ui) && oldInst.ui.HasProp("wpfHwnd")) ? oldInst.ui.wpfHwnd : 0
            reuse := (!oldInst.closed && XAMLHost.CanReuseWindow(hwnd))
            XamlUiDiag(Format("oldInst closed={} hwnd={} reuse={}", oldInst.closed, hwnd, reuse), "Theme")
            XamlUiDiagWindow(hwnd, "Theme.oldInst", false)
            if (reuse) {
                try WinActivate("ahk_id " hwnd)
                XamlUiDiag("reuse existing window + Activate", "Theme")
                XamlUiDiagWindow(hwnd, "Theme.reuse", true)
                return
            }
            ; 窗口已失效/卡死但实例残留：清理后重建
            try {
                if (!oldInst.closed && IsObject(oldInst.ui))
                    oldInst.Close()
            }
            ThemeSettingGui.instances.Delete(key)
            XamlUiDiag("deleted stale instance", "Theme")
        }

        t0 := A_TickCount
        XAMLHost.EnsureDaemonHealthy()
        XamlUiDiag("EnsureDaemonHealthy cost=" (A_TickCount - t0) "ms", "Theme")
        XamlUiDiagDaemon("Theme.afterHealthy")
        if (ThemeSettingGui._opening) {
            XamlUiDiag("ABORT: _opening=true (reentry)", "Theme")
            return
        }
        ThemeSettingGui._opening := true
        try {
            inst := ThemeSettingGui()
            inst._instanceKey := key
            inst._BuildAndShow()
            ThemeSettingGui.instances[key] := inst
            XamlUiDiag("ShowGui done hwnd=" (IsObject(inst.ui) && inst.ui.HasProp("wpfHwnd") ? inst.ui.wpfHwnd : 0), "Theme")
        } catch as e {
            XamlUiDiag("ShowGui EXCEPTION: " e.Message " @ " e.File ":" e.Line, "Theme")
        } finally {
            ThemeSettingGui._opening := false
        }
    }

    _BuildAndShow() {
        this.closed := false
        title := GetLang("主题选项")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}")
        if (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "")
            main.TextElement_FontFamily(MainSoftData.FontType)
        main.TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Border").Name("WindowBody").Grid_Row(1).Background("{DynamicResource BgColor}")
        scrollViewer := body.Add("ScrollViewer").VerticalScrollBarVisibility("Hidden").HorizontalScrollBarVisibility("Disabled")
        panel := scrollViewer.Add("StackPanel").Margin("5,5,10,10")

        uiFs := XAMLHost.FontSize()
        this._colorUi := {
            labelFg: "{DynamicResource TextMain}", labelFs: uiFs, labelW: CmdEditorForm.LabelWidth(),
            boxW: 110, boxH: 26, boxFs: uiFs,
            previewW: 26, previewH: 26, previewMargin: 6, colGap: "50,0,0,0"
        }
        this._colorUi.itemW := this._colorUi.labelW + this._colorUi.boxW + this._colorUi.previewMargin + this._colorUi.previewW
        this._colorUi.colGapW := 50
        this._colorUi.twoColW := this._colorUi.itemW * 2 + this._colorUi.colGapW
        this._colorUi.comboW := this._colorUi.itemW - this._colorUi.labelW
        this._colorUi.themeComboW := this._colorUi.twoColW - this._colorUi.labelW
        designW := 29 + 29 + 12 + 12 + 4 + this._colorUi.twoColW - 10
        designH := 440
        main.Width(designW).Height(designH)

        fontRow := panel.Add("Grid").Margin("0,0,0,0").Width(this._colorUi.twoColW)
        fontRow.Cols(String(this._colorUi.itemW), String(this._colorUi.itemW + this._colorUi.colGapW))

        familyCol := fontRow.Add("Grid").Grid_Column(0).HorizontalAlignment("Left").Width(this._colorUi.itemW)
        familyCol.Cols(String(this._colorUi.labelW), "*")
        CmdEditorForm.Label(familyCol, "软件字体").Grid_Column(0)
            .Foreground(this._colorUi.labelFg).FontSize(this._colorUi.labelFs)
            .VerticalAlignment("Center")
        fontCombo := familyCol.Add("ComboBox").Grid_Column(1).Name("FontFamilyCon")
            .Width(this._colorUi.comboW).Height(this._colorUi.boxH).MinHeight(this._colorUi.boxH).HorizontalAlignment("Left")
            .VerticalContentAlignment("Center").FontSize(this._colorUi.labelFs)
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        if (IsObject(MainSoftData.FontList)) {
            for font in MainSoftData.FontList
                fontCombo.Add("ComboBoxItem").Content(font)
        }

        sizeCol := panel.Add("Grid").Width(this._colorUi.twoColW).HorizontalAlignment("Left").Margin("0,6,0,0")
        sizeCol.Cols(String(this._colorUi.labelW), "*")
        CmdEditorForm.Label(sizeCol, "界面缩放").Grid_Column(0)
            .Foreground(this._colorUi.labelFg).FontSize(this._colorUi.labelFs)
            .VerticalAlignment("Center")
        sizeCol.Add("Grid", UiScaleSelectorXaml("UiScaleCon", MainSoftData.UiScale, 260, this._instanceKey, false)).Grid_Column(1)

        themeRow := panel.Add("Grid").Margin("0,10,0,0").Width(this._colorUi.twoColW)
        themeRow.Cols(String(this._colorUi.labelW), "*")
        CmdEditorForm.Label(themeRow, "选择主题").Grid_Column(0)
            .Foreground(this._colorUi.labelFg).FontSize(this._colorUi.labelFs)
            .VerticalAlignment("Center")
        themeCombo := themeRow.Add("ComboBox").Grid_Column(1).Name("ThemeCombo")
            .Width(this._colorUi.comboW).Height(this._colorUi.boxH).MinHeight(this._colorUi.boxH).HorizontalAlignment("Left")
            .VerticalContentAlignment("Center").FontSize(this._colorUi.labelFs)
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        ; 内置 + 用户主题；选中仍靠 SelectedIndex。
        this._themeList := AppThemeUtil.GetThemeList()
        this._comboCount := this._themeList.Length
        for item in this._themeList {
            swatch := item.HasProp("Theme_Color01") ? item.Theme_Color01 : "{DynamicResource ActionBg}"
            this._AddThemeOption(themeCombo, item.Name, swatch)
        }

        colorGroup := panel.Add("Border").Margin("0,10,0,0")
            .BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("1.5")
            .CornerRadius("4").Padding("12,4")
            .Width(this._colorUi.twoColW + 30).HorizontalAlignment("Center")
        colorInner := colorGroup.Add("StackPanel")
        slot := 1
        while (slot <= AppThemeUtil.ColorDefs.Length) {
            rowIndex := Ceil(slot / 2)
            row := colorInner.Add("Grid").Name("PaletteRow_" rowIndex)
                .Margin(slot == 1 ? "0,2,0,0" : "0,3,0,0").Width(this._colorUi.twoColW)
            row.Cols(String(this._colorUi.itemW), String(this._colorUi.itemW + this._colorUi.colGapW))
            this._AddPaletteItem(row, slot, 0)
            slot += 1
            if (slot <= AppThemeUtil.ColorDefs.Length) {
                this._AddPaletteItem(row, slot, 1)
                slot += 1
            }
        }
        PrimaryBtnStyle := '<Style TargetType="Button"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource ActionHoverBg}"/><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        btnRow := panel.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,18,0,10")
        iconFont := "Segoe Fluent Icons, Segoe MDL2 Assets"
        newBtn := btnRow.Add("Button").Name("BtnThemeNew").Content(Chr(0xE710)).FontFamily(iconFont).FontSize(14).Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand").Width(32).Height(32).MinWidth(32).Padding("0").Margin("0,0,8,0").ToolTip(GetLang("新建主题"))
        newBtn.InjectResources(PrimaryBtnStyle)
        renameBtn := btnRow.Add("Button").Name("BtnThemeRename").Content(Chr(0xE8AC)).FontFamily(iconFont).FontSize(14).Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand").Width(32).Height(32).MinWidth(32).Padding("0").Margin("0,0,8,0").ToolTip(GetLang("重命名"))
        renameBtn.InjectResources(PrimaryBtnStyle)
        deleteBtn := btnRow.Add("Button").Name("BtnThemeDelete").Content(Chr(0xE74D)).FontFamily(iconFont).FontSize(14).Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Cursor("Hand").Width(32).Height(32).MinWidth(32).Padding("0").Margin("0,0,8,0").ToolTip(GetLang("删除"))
        deleteBtn.InjectResources(PrimaryBtnStyle)
        okBtn := btnRow.Add("Button").Name("BtnConfirm").Content(GetLang("确定")).Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").FontWeight("Bold").BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(XAMLHost.FontSize()).Cursor("Hand").Width(80).Height(32).Padding("10,4")
        okBtn.InjectResources(PrimaryBtnStyle)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", "")
        ; 界面缩放只改字号与控件，窗口大小按设计稿给，不再乘缩放比。
        winW := Round(designW)
        winH := Round(designH)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '" ShowInTaskbar="False" Width="' winW '" Height="' winH '"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'CornerRadius="{DynamicResource WindowRadius}"', 'CornerRadius="{DynamicResource PanelRadius}"')
        groupBoxStyle := '<Style TargetType="GroupBox"><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/></Style>'
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '<CornerRadius x:Key="PanelRadius">8</CornerRadius>' groupBoxStyle)

        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.Track("ThemeCombo")
        for percent in RMT_UiScalePresets
            this.ui.OnEvent("UiScaleCon_" percent, "Click", ObjBindMethod(this, "OnUiScaleChanged", percent))
        this.ui.OnEvent("ThemeCombo", "SelectionChanged", ObjBindMethod(this, "OnThemeSelectionChanged"))
        this.ui.OnEvent("BtnThemeNew", "Click", ObjBindMethod(this, "OnNewClick"))
        this.ui.OnEvent("BtnThemeRename", "Click", ObjBindMethod(this, "OnRenameClick"))
        this.ui.OnEvent("BtnThemeDelete", "Click", ObjBindMethod(this, "OnDeleteClick"))
        this.ui.OnEvent("BtnConfirm", "Click", ObjBindMethod(this, "OnConfirmClick"))

        loop AppThemeUtil.ColorDefs.Length
            this.ui.OnEvent("PalettePreview_" A_Index, "MouseLeftButtonDown", ObjBindMethod(this, "OnPickColor", A_Index))

        this._applyingTheme := true
        this.LoadInitValues()
        this.ApplyValuesToUI()
        if (!XamlWin.Open(this.ui)) {
            XamlUiDiag("FAIL: no wpfHwnd after wait (LoadedHwnd missing?)", "Theme")
            XamlUiDiagDaemon("Theme.noHwnd")
        }
    }

    ; 按 ColorDefs 顺序收集该组 Key，两两一行（新增颜色项无需改此处）
    _AddPaletteItem(row, slot, col) {
        ui := this._colorUi
        item := row.Add("Grid").Name("PaletteItem_" slot).Grid_Column(col)
            .VerticalAlignment("Center").HorizontalAlignment("Left").Width(ui.itemW)
        if (col == 1)
            item.Margin(ui.colGap)
        item.Cols(String(ui.labelW), String(ui.boxW), "Auto")
        CmdEditorForm.Label(item, GetLang("颜色") slot).Name("PaletteLabel_" slot).Grid_Column(0)
            .Foreground(ui.labelFg).FontSize(ui.labelFs)
            .VerticalAlignment("Center")
        item.Add("TextBox").Name("PaletteText_" slot).Grid_Column(1)
            .Width(ui.boxW).Height(ui.boxH).MinHeight(ui.boxH).Padding("4,0")
            .Text("#FF000000").FontSize(ui.boxFs).TextAlignment("Center")
            .VerticalContentAlignment("Center").IsReadOnly("True")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1.5")
        item.Add("Border").Grid_Column(2).Name("PalettePreview_" slot)
            .Width(ui.previewW).Height(ui.previewH).CornerRadius("3").Margin(ui.previewMargin ",0,0,0")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1.5")
            .Background("#FF000000").Cursor("Arrow").VerticalAlignment("Center")
            .SnapsToDevicePixels("True").UseLayoutRounding("True")
    }

    _AddThemeOption(combo, name, color) {
        option := combo.Add("ComboBoxItem")
        row := option.Add("StackPanel").Orientation("Horizontal")
        row.Add("Border").Width(14).Height(14).CornerRadius("2").Margin("0,0,6,0")
            .Background(color).BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .VerticalAlignment("Center")
        row.Add("TextBlock").Text(GetLang(name)).VerticalAlignment("Center")
    }
    LoadInitValues() {
        AppThemeUtil.EnsureThemesLoaded()
        this._themeList := AppThemeUtil.GetThemeList()
        this._themeKey := MainSoftData.HasProp("AppTheme") ? MainSoftData.AppTheme : AppThemeUtil.DefaultThemeKey
        if (this._themeKey == "" || !AppThemeUtil.IsThemeKey(this._themeKey))
            this._themeKey := AppThemeUtil.DefaultThemeKey
        if (IsObject(MainSoftData.ThemeColors))
            this._colors := AppThemeUtil.CloneColorMap(MainSoftData.ThemeColors)
        else
            this._colors := AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.FindPreset(this._themeKey))
        this._originalThemeKey := this._themeKey
        this._originalColors := AppThemeUtil.CloneColorMap(this._colors)
    }

    _ThemeListIndex(key) {
        list := IsObject(this._themeList) ? this._themeList : AppThemeUtil.GetThemeList()
        for i, item in list {
            if (item.Key == key)
                return i - 1
        }
        return 0
    }

    _ThemeOptionXaml(name, color) {
        label := this._XmlEsc(GetLang(name))
        swatch := this._XmlEsc(color)
        return '<ComboBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">'
            . '<StackPanel Orientation="Horizontal">'
            . '<Border Width="14" Height="14" CornerRadius="2" Margin="0,0,6,0" Background="' swatch '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" VerticalAlignment="Center"/>'
            . '<TextBlock Text="' label '" VerticalAlignment="Center"/>'
            . '</StackPanel></ComboBoxItem>'
    }

    _XmlEsc(s) => EscapeXamlXml(s)

    _RefreshThemeComboSelection() {
        this._themeList := AppThemeUtil.GetThemeList()
        this._comboCount := this._themeList.Length
        idx := this._ThemeListIndex(this._themeKey)
        updates := [{ControlName: "ThemeCombo", PropertyName: "ClearItems", Value: ""}]
        for item in this._themeList {
            swatch := item.HasProp("Theme_Color01") ? item.Theme_Color01 : "{DynamicResource ActionBg}"
            updates.Push({ControlName: "ThemeCombo", PropertyName: "AddXamlItem", Value: this._ThemeOptionXaml(item.Name, swatch)})
        }
        updates.Push({ControlName: "ThemeCombo", PropertyName: "SelectedIndex", Value: String(idx)})
        this._applyingTheme := true
        try {
            if (this.ui.HasMethod("BatchUpdate"))
                this.ui.BatchUpdate(updates)
            else {
                for update in updates
                    this.ui.Update(update.ControlName, update.PropertyName, update.Value)
            }
        } finally this._applyingTheme := false
    }

    ApplyValuesToUI() {
        wasApplying := this._applyingTheme
        this._applyingTheme := true
        try {
            this.ui.Update("ThemeCombo", "SelectedIndex", String(this._ThemeListIndex(this._themeKey)))
            this.RebuildPalette()
            this._previewUiScale := MainSoftData.UiScale
            SyncUiScaleSelector(this.ui, "UiScaleCon", this._previewUiScale)
            fIdx := 0
            if (IsObject(MainSoftData.FontList)) {
                for i, f in MainSoftData.FontList {
                    if (f == MainSoftData.FontType) {
                        fIdx := i - 1
                        break
                    }
                }
            }
            this.ui.Update("FontFamilyCon", "SelectedIndex", String(fIdx))
        } finally {
            if (!wasApplying)
                this._applyingTheme := false
        }
    }

    RebuildPalette() {
        this._palette := AppThemeUtil.BuildPalette(this._colors)
        updates := []
        editable := AppThemeUtil.IsEditableTheme(this._themeKey)
        isUser := AppThemeUtil.IsUserThemeKey(this._themeKey)
        loop AppThemeUtil.ColorDefs.Length {
            slot := A_Index
            visible := slot <= this._palette.Length
            updates.Push({ControlName: "PaletteItem_" slot, PropertyName: "Visibility", Value: visible ? "Visible" : "Collapsed"})
            if (!visible)
                continue
            entry := this._palette[slot]
            updates.Push({ControlName: "PaletteLabel_" slot, PropertyName: "Text", Value: GetLang("颜色") slot})
            updates.Push({ControlName: "PaletteText_" slot, PropertyName: "Text", Value: entry.Color})
            updates.Push({ControlName: "PalettePreview_" slot, PropertyName: "Background", Value: entry.Color})
            updates.Push({ControlName: "PalettePreview_" slot, PropertyName: "BorderBrush", Value: AppThemeUtil.PaletteSwatchStroke(this._colors, entry.Color)})
            updates.Push({ControlName: "PalettePreview_" slot, PropertyName: "Cursor", Value: editable ? "Hand" : "Arrow"})
            updates.Push({ControlName: "PalettePreview_" slot, PropertyName: "IsHitTestVisible", Value: editable ? "True" : "False"})
        }
        loop Ceil(AppThemeUtil.ColorDefs.Length / 2)
            updates.Push({ControlName: "PaletteRow_" A_Index, PropertyName: "Visibility", Value: (A_Index * 2 - 1 <= this._palette.Length) ? "Visible" : "Collapsed"})
        updates.Push({ControlName: "BtnThemeRename", PropertyName: "IsEnabled", Value: isUser ? "True" : "False"})
        updates.Push({ControlName: "BtnThemeDelete", PropertyName: "IsEnabled", Value: isUser ? "True" : "False"})
        if (this.ui.HasMethod("BatchUpdate"))
            this.ui.BatchUpdate(updates)
        else {
            for update in updates
                this.ui.Update(update.ControlName, update.PropertyName, update.Value)
        }
    }

    OnThemeSelectionChanged(state, ctrl, event) {
        if (this._applyingTheme)
            return
        idx := this.ui.Query("ThemeCombo>SelectedIndex")
        if (!IsNumber(idx))
            return
        idx := Integer(idx)
        list := IsObject(this._themeList) ? this._themeList : AppThemeUtil.GetThemeList()
        if (idx < 0 || idx >= list.Length)
            return
        preset := list[idx + 1]
        this._themeKey := preset.Key
        this._colors := AppThemeUtil.NewColorMapFromPreset(preset)
        this.RebuildPalette()
        AppThemeUtil.ApplyWinThemeToXaml(this.ui, this._colors)
    }

    ; 主设置页切档时同步另一入口；随后全窗口广播负责实际缩放。
    static SyncUiScale(value) {
        percent := NormalizeUiScale(value)
        for , inst in ThemeSettingGui.instances {
            if (inst.closed || !IsObject(inst.ui))
                continue
            wasApplying := inst._applyingTheme
            inst._applyingTheme := true
            inst._previewUiScale := percent
            try SyncUiScaleSelector(inst.ui, "UiScaleCon", percent)
            finally inst._applyingTheme := wasApplying
        }
    }

    OnUiScaleChanged(percent, state, ctrl, event) {
        if (this._applyingTheme)
            return
        ; 只绑定用户 Click；程序同步 IsChecked 不进入预览，避免旧事件回写。
        if (this.HasProp("_previewUiScale") && this._previewUiScale == percent)
            return
        this._previewUiScale := percent
        ; 独立主题窗口仅预览自身；取消/关闭不改变全局设置。
        this.ui.Update("Window", "ApplyUiScale", String(this._previewUiScale / 100))
    }

    _PromptThemeName(titleKey, defaultName := "") {
        if (defaultName == "")
            defaultName := GetLang("自定义")
        result := RmtDialog.Input(GetLang("请输入主题名称"), GetLang(titleKey), defaultName)
        if (result.Result = "Cancel" || Trim(result.Value) = "")
            return ""
        return Trim(result.Value)
    }

    _EnsureEditableUserTheme() {
        if (AppThemeUtil.IsEditableTheme(this._themeKey))
            return true
        name := this._PromptThemeName("新建主题")
        if (name == "")
            return false
        key := AppThemeUtil.CreateUserTheme(name, this._colors, this._themeKey)
        this._themeKey := key
        this._colors := AppThemeUtil.CloneColorMap(this._colors)
        this._RefreshThemeComboSelection()
        this.RebuildPalette()
        return true
    }

    OnNewClick(state, ctrl, event) {
        name := this._PromptThemeName("新建主题")
        if (name == "")
            return
        colors := AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.GetDefaultPreset())
        key := AppThemeUtil.CreateUserTheme(name, colors, AppThemeUtil.DefaultThemeKey)
        this._themeKey := key
        this._colors := colors
        this._RefreshThemeComboSelection()
        this.RebuildPalette()
        AppThemeUtil.ApplyWinThemeToXaml(this.ui, this._colors)
    }

    OnRenameClick(state, ctrl, event) {
        if (!AppThemeUtil.IsUserThemeKey(this._themeKey))
            return
        theme := AppThemeUtil.FindTheme(this._themeKey)
        curName := IsObject(theme) && theme.HasProp("Name") ? theme.Name : AppThemeUtil.UserThemeStem(this._themeKey)
        name := this._PromptThemeName("重命名", curName)
        if (name == "")
            return
        AppThemeUtil.RenameUserTheme(this._themeKey, name)
        this._RefreshThemeComboSelection()
        this.RebuildPalette()
    }

    OnDeleteClick(state, ctrl, event) {
        if (!AppThemeUtil.IsUserThemeKey(this._themeKey))
            return
        theme := AppThemeUtil.FindTheme(this._themeKey)
        name := IsObject(theme) ? AppThemeUtil.ThemeDisplayName(theme) : AppThemeUtil.UserThemeStem(this._themeKey)
        if (!RmtDialog.Confirm(Format(GetLang("确定删除主题「{}」吗？"), name), GetLang("删除确认"), this.ui.wpfHwnd))
            return
        AppThemeUtil.DeleteUserTheme(this._themeKey)
        this._themeKey := AppThemeUtil.DefaultThemeKey
        this._colors := AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.GetDefaultPreset())
        this._RefreshThemeComboSelection()
        this.RebuildPalette()
        AppThemeUtil.ApplyWinThemeToXaml(this.ui, this._colors)
    }

    OnPickColor(slot, state, ctrl, event) {
        if (!this._EnsureEditableUserTheme())
            return
        if (!IsObject(this._palette) || slot < 1 || slot > this._palette.Length)
            return
        entry := this._palette[slot]
        cur := entry.Color
        result := XColorPicker.Show({
            Title: GetLang("颜色") slot,
            DefaultColor: cur,
            Owner: this.ui.wpfHwnd,
            Modal: true
        })
        if (result.Status != "OK")
            return
        AppThemeUtil.SetPaletteColor(this._colors, entry, result.Color)
        this.RebuildPalette()
        AppThemeUtil.ApplyWinThemeToXaml(this.ui, this._colors)
        this._RefreshThemeComboSelection()
    }

    OnConfirmClick(state, ctrl, event) {
        this.SaveData()
        this.ui.Update("Window", "Close", "")
    }

    OnCancelClick(state, ctrl, event) {
        if (this.HasProp("_originalColors") && IsObject(this._originalColors)) {
            MainSoftData.AppTheme := this._originalThemeKey
            MainSoftData.ThemeColors := AppThemeUtil.CloneColorMap(this._originalColors)
            AppThemeUtil.ApplyToRuntime(MainSoftData.ThemeColors)
            AppThemeUtil.ApplyWinThemeToXaml(this.ui, MainSoftData.ThemeColors)
        }
        this.ui.Update("Window", "Close", "")
    }

    SaveData() {
        if (this._themeKey == "" || !AppThemeUtil.IsThemeKey(this._themeKey))
            this._themeKey := AppThemeUtil.DefaultThemeKey
        MainSoftData.AppTheme := this._themeKey
        ; 补齐缺失项后再落盘，保证后续新增 ColorDefs 写入默认主题色
        MainSoftData.ThemeColors := AppThemeUtil.CloneColorMap(this._colors)
        AppThemeUtil.ApplyToRuntime(MainSoftData.ThemeColors)
        AppThemeUtil.SaveToToml()
        global XAML_TextClarity
        idx := this.ui.Query("FontFamilyCon>SelectedIndex")
        if (IsInteger(idx) && IsObject(MainSoftData.FontList) && idx >= 0 && idx < MainSoftData.FontList.Length) {
            MainSoftData.FontType := MainSoftData.FontList[Integer(idx) + 1]
            CfgWrite(MainSoftData.FontType, SettingFile, SettingSection, "FontType")
        }
        ApplyUserUiScale(this._previewUiScale, true)
        MainSoftData.FontClarity := "1"
        XAML_TextClarity := 1
        XAMLHost.ApplyFontsToAllWindows(0, XAMLHost.GetDesignFontSize())
        XAMLHost.ApplyUiScaleToAllWindows()
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui))
            try SyncUiScaleSelector(MyMainWin.ui, "ThemeUiScaleCon", MainSoftData.UiScale)
        ; 已打开的全部界面同步「通用窗口」色与业务浮层色
        AppThemeUtil.RefreshAllOpenWindows()
    }

    OnWindowClosing(state, ctrl, event) {
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        XamlUiDiag("OnWindowClosing hwnd=" hwnd, "Theme")
        XamlUiDiagWindow(hwnd, "Theme.closing", false)
        this.closed := true
        ThemeSettingGui._opening := false
        if (this._instanceKey != "" && ThemeSettingGui.instances.Has(this._instanceKey))
            ThemeSettingGui.instances.Delete(this._instanceKey)
        this.ui := ""
        ; 仅清理已退出的句柄；卡死检测放在下次 ShowGui / 发送消息时处理
        try {
            if (!XAMLHost.IsDaemonAlive())
                XAMLHost.ResetDaemon()
        }
        XamlUiDiagDaemon("Theme.afterClose")
    }

    OnWindowLoad(state, ctrl, event) {
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        XamlUiDiag("OnWindowLoad enter hwnd=" hwnd, "Theme")
        ; 主题/色值已在 Show 前入队，LoadedHwnd 揭盖前已刷完。这里再 ApplyXamlTheme 会后补描边、滚动条和阴影。
        if (this._applyingTheme)
            SetTimer(ObjBindMethod(this, "_ReleaseApplyingGuard"), -200)
        try this.ui.Update("Window", "Opacity", "1")
        XamlUiDiagWindow(hwnd, "Theme.loaded", true)
    }

    _ReleaseApplyingGuard(*) {
        this._applyingTheme := false
    }

    Close() {
        this.closed := true
        if IsObject(this.ui) {
            try this.ui.Update("Window", "Close", "")
            this.ui := ""
        }
    }
}
