#Requires AutoHotkey v2.0

; 扩展与下载使用独立窗口；任务生命周期由下载中心管理，不随窗口关闭停止。
class DownloadManagerGui {
    static instance := ""

    static Open() {
        SetTimer(ObjBindMethod(DownloadManagerGui, "_OpenDeferred"), -1)
    }

    static _OpenDeferred() {
        inst := DownloadManagerGui.instance
        if (IsObject(inst) && !inst.closed && IsObject(inst.ui)) {
            hwnd := inst.Hwnd()
            if (!hwnd)
                return
            if (DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
                if (WinGetMinMax("ahk_id " hwnd) == -1)
                    inst.ui.Update("Window", "WindowState", "Normal")
                try WinActivate("ahk_id " hwnd)
                return
            }
            inst.OnClosing()
        }
        inst := DownloadManagerGui()
        DownloadManagerGui.instance := inst
        inst.Show()
    }

    __New() {
        this.ui := "", this.closed := false
        this._statusPopOpen := true, this._statusPopMode := "download"
        this._statusPopSig := "", this._statusDownloadTab := "extensions"
        this.timer := ObjBindMethod(this, "_RefreshStatusPop", true)
    }

    Hwnd() => IsObject(this.ui) ? this.ui.wpfHwnd : 0

    Show() {
        xaml := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        xaml := StrReplace(xaml, "%app%", this._BuildContent())
        xaml := StrReplace(xaml, "%resources%", "")
        this.ui := XAMLHost(xaml)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(GetLang("扩展与下载")) '" Width="1160" Height="760" MinWidth="940" MinHeight="480"')
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnClosing"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClose"))
        this.ui.OnEvent("StatusPluginExport", "Click", ObjBindMethod(this, "_StatusPluginTransfer", "export"))
        this.ui.OnEvent("StatusPluginImport", "Click", ObjBindMethod(this, "_StatusPluginTransfer", "import"))
        this.ui.OnEvent("StatusPopAction", "Click", ObjBindMethod(this, "_StatusPopAction"))
        for spec in [["Extensions", "extensions"], ["OCR", "ocr"], ["Drivers", "drivers"], ["Other", "other"], ["Downloaded", "downloaded"], ["Downloads", "downloads"]]
            this.ui.OnEvent("StatusTab" spec[1], "Click", ObjBindMethod(this, "_SelectStatusDownloadTab", spec[2]))
        if (!XamlWin.Open(this.ui, "", 0)) {
            this.OnClosing()
            return
        }
        this._RefreshStatusPop(true)
        SetTimer(this.timer, 500)
    }

    OnClose(*) {
        if (IsObject(this.ui))
            this.ui.Update("Window", "Close", "")
    }

    OnClosing(*) {
        SetTimer(this.timer, 0)
        this.closed := true, this._statusPopOpen := false
        this.ui := ""
        if (DownloadManagerGui.instance == this)
            DownloadManagerGui.instance := ""
    }

    _Bind(name, event, callback) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(event))
            this.ui.events[name][event] := []
        this.ui.OnEvent(name, event, callback)
        this.ui.BindEventBatched(name, event)
    }

    _XmlEsc(text) => EscapeXamlXml(text)

    _PushStatusCounters() {
        try MyMainWin._PushStatusCounters()
    }

    _StatusPopAction(*) {
        SetTimer(ObjBindMethod(this, "_RunStatusPopAction"), -1)
    }

    _RunStatusPopAction(*) {
        if (this.closed)
            return
        DirCreate(RmtPaths.Cache("Downloads"))
        Run('"' RmtPaths.Cache("Downloads") '"')
    }

    _RefreshStatusPop(fromTimer := false) {
        if (this.closed || !IsObject(this.ui))
            return
        this._UpdateStatusPopAction()
        this._RefreshStatusDownloadTab()
        active := 0
        for job in AiLocalModels.DownloadSnapshot(RmtDownloadManager.Snapshot())
            if (job.status == "queued" || job.status == "downloading")
                active++
        if (active != (this.HasOwnProp("_activeCount") ? this._activeCount : -1)) {
            this._activeCount := active
            this.ui.Update("StatusTabDownloadsText", "Text", this._StatusDownloadTabText(active))
        }
    }

    _BuildContent() {
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows("30", "*")
        XAMLHost.AddTitleBar(main, GetLang("扩展与下载"), "30")
        pop := main.Add("Grid").Grid_Row(1).Margin("10,6")
        pop.InjectResources(RmtDownloadSource.ButtonStyle("StatusDownloadSourceButton"))
        pop.InjectResources('<Style x:Key="StatusDeleteButton" TargetType="Button"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="Background" Value="{DynamicResource MainDeleteButtonBg}"/>'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="4" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ErrorColor}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerPressBg}"/></Trigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        pop.InjectResources('<Style x:Key="StatusIconButton" TargetType="Button"><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource InputStroke}"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        g := pop.Add("Grid")
        g.Rows("Auto", "*", "Auto")
        head := g.Add("Grid").MinHeight(40).Margin("10,0,6,0")
        head.Cols("*", "Auto")
        transfer := head.Add("StackPanel").Grid_Column(1).Name("StatusPluginTransfer").Orientation("Horizontal")
            .VerticalAlignment("Center")
        for spec in [["Export", "导出"], ["Import", "导入"]] {
            button := transfer.Add("Button").Name("StatusPlugin" spec[1]).Height(30).MinHeight(30)
                .Padding("8,0").Margin("4,0,0,0")
            row := button.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
            if (spec[1] == "Export")
                row.Add("Grid", RmtTransferIcons.ExportXaml()).Margin("0,0,4,0")
            else
                row.Add("Grid", RmtTransferIcons.ImportXaml()).Margin("0,0,4,0")
            row.Add("TextBlock").Text(GetLang(spec[2])).VerticalAlignment("Center")
        }
        tabs := head.Add("WrapPanel").Orientation("Horizontal").HorizontalAlignment("Left").VerticalAlignment("Center").Name("StatusDownloadTabs").Margin("0")
        pop.InjectResources(XamlStateButtonStyle("StatusDownloadTab", "RadioButton", "8,4"))
        for spec in [["Extensions", "模型", 0xE99A], ["OCR", "OCR", 0xE8D2], ["Drivers", "驱动", 0xE964], ["Other", "其他", 0xE712], ["Downloaded", "已下载", 0xE930], ["Downloads", "下载中", 0xE896]] {
            tab := tabs.Add("RadioButton").Name("StatusTab" spec[1]).GroupName("StatusDownloadsTab")
                .Style("{StaticResource StatusDownloadTab}").MinHeight(0).Height(30).IsChecked(spec[1] == "Extensions" ? "True" : "False")
            row := tab.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
            row.Add("TextBlock").Name("StatusTab" spec[1] "Glyph").Text(Chr(spec[3])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(16)
                .Width(20).Margin("0,0,6,0").VerticalAlignment("Center").TextAlignment("Center")
            row.Add("TextBlock").Name("StatusTab" spec[1] "Text").Text(GetLang(spec[2])).VerticalAlignment("Center")
        }
        scroll := g.Add("ScrollViewer").Name("StatusPopScroll").Grid_Row(1).VerticalScrollBarVisibility("Auto").Margin("10,0,10,0")
        scroll.HorizontalScrollBarVisibility("Disabled").Add("StackPanel").Name("StatusPopItems")
        foot := g.Add("Grid").Name("StatusPopFooter").Grid_Row(2).Height(44).Margin("12,0,12,0").Visibility("Collapsed")
        foot.Cols("*", "Auto")
        foot.Add("TextBlock").Name("StatusPopSummary").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        action := foot.Add("Button").Grid_Column(1).Name("StatusPopAction")
            .Height(32).MinHeight(32).Padding("8,0").HorizontalAlignment("Right")
        actionContent := action.Add("Grid")
        actionContent.Add("TextBlock").Name("StatusPopActionGlyph").Text(Chr(0xE8B7))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(16).Visibility("Collapsed")
        actionContent.Add("TextBlock").Name("StatusPopActionText").Text(GetLang("清除通知"))
        return main.ToString()
    }

    _StatusPluginTransfer(mode, *) {
        SetTimer(ObjBindMethod(this, "_RunStatusPluginTransfer", mode), -1)
    }

    _RunStatusPluginTransfer(mode, *) {
        if (this.closed || !IsObject(this.ui))
            return
        if (mode == "export")
            RmtPluginTransfer.Export(this.ui.wpfHwnd)
        else
            RmtPluginTransfer.Import(this.ui.wpfHwnd)
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
    }

    _SelectStatusDownloadTab(tab, *) {
        this._statusDownloadTab := tab
        this._statusPopSig := ""
        SetTimer(ObjBindMethod(this, "_RefreshStatusPop"), -1)
        this.ui.Update("StatusPopScroll", "ScrollToTop", "")
    }

    _StatusDownloadTabText(active) {
        return GetLang("下载中") (active > 0 ? "(" active ")" : "")
    }

    _UpdateStatusPopAction() {
        signature := this._statusPopMode "|" this._statusDownloadTab
        if (signature == (this.HasOwnProp("_statusFooterSig") ? this._statusFooterSig : ""))
            return
        this._statusFooterSig := signature
        download := this._statusPopMode == "download"
        this.ui.BatchUpdate([
            {ControlName: "StatusPopFooter", PropertyName: "Visibility", Value: !download || this._statusDownloadTab == "downloads" ? "Visible" : "Collapsed"},
            {ControlName: "StatusPopAction", PropertyName: "Visibility", Value: !download || this._statusDownloadTab == "downloads" ? "Visible" : "Collapsed"},
            {ControlName: "StatusPopSummary", PropertyName: "Visibility", Value: !download || this._statusDownloadTab == "downloads" ? "Visible" : "Collapsed"},
            {ControlName: "StatusPopAction", PropertyName: "Tag", Value: GetLang(download ? "打开下载缓存" : "清除通知")},
            {ControlName: "StatusPopActionGlyph", PropertyName: "Visibility", Value: download ? "Visible" : "Collapsed"},
            {ControlName: "StatusPopActionText", PropertyName: "Visibility", Value: download ? "Collapsed" : "Visible"}
        ])
    }

    _RefreshStatusDownloadTab() {
        if (this._statusDownloadTab == "drivers") {
            this._RefreshStatusDrivers()
            return
        }
        if (this._statusDownloadTab == "downloads") {
            this._RefreshStatusDownloads()
            return
        }
        entries := RmtExtensionCatalog.Snapshot()
        signature := this._statusDownloadTab
        for entry in entries
            signature .= "|" entry.id "|" entry.detail "|" entry.busy "|" entry.installed "|" (entry.HasOwnProp("selected") && entry.selected)
                . "|" (entry.HasOwnProp("petLocal") && entry.petLocal)
        if (this._statusDownloadTab == "downloaded")
            for job in RmtDownloadManager.Snapshot()
                signature .= "|" job.id "|" job.status
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        this._statusExtensions := entries
        visibleCount := 0
        groups := Map()
        for index, entry in entries {
            if (!this._StatusEntryVisible(entry))
                continue
            visibleCount++
            this._StatusGroupAdd(groups, this._StatusEntryCategory(entry), this._StatusExtensionRowXaml(index, entry))
        }
        if (this._statusDownloadTab == "other") {
            for animation in RmtExtensionCatalog.BuiltInPetAnimations() {
                visibleCount++
                this._StatusGroupAdd(groups, "pet", this._StatusEntryRowXaml(animation.id, animation, "pet",
                    animation.name, animation.description, GetLang("内置"), ""))
            }
        }
        ; 已完成的普通文件也归入「已下载」，保留打开目录、重试和删除入口。
        completed := []
        if (this._statusDownloadTab == "downloaded") {
            for job in RmtDownloadManager.Snapshot() {
                if (job.status == "completed" && this._StatusStandaloneDownload(job, entries)) {
                    completed.Push(job)
                    this._StatusGroupAdd(groups, this._StatusJobCategory(job, entries), this._StatusDownloadRowXaml(completed.Length, job, entries))
                }
            }
        }
        updates := this._StatusGroupUpdates(groups)
        if (!visibleCount && !completed.Length)
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusPopEmptyXaml(GetLang(this._statusDownloadTab == "downloaded" ? "暂无已下载扩展或文件" : "暂无可下载扩展"))})
        this.ui.BatchUpdate(updates)
        for index, entry in entries {
            if (!this._StatusEntryVisible(entry))
                continue
            this._Bind("StatusExtension_" index, "Click", this._StatusExtensionClick(entry.id))
            if (entry.installed || (entry.HasOwnProp("petLocal") && entry.petLocal))
                this._Bind("StatusExtensionDelete_" index, "Click", this._StatusExtensionDeleteClick(entry.id))
            if (!entry.installed && entry.urls.Length > 1)
                this._Bind("StatusExtensionBackup_" index, "Click", this._StatusExtensionClick(entry.id, true))
        }
        for index, job in completed
            for action in ["Open", "Retry", "Delete"]
                this._Bind("StatusDl" action "_" index, "Click", this._StatusPopJob(job.id, action))
    }

    _StatusEntryVisible(entry) {
        ; 只隐藏列表入口，保留扩展登记供旧包识别和导入导出。
        if (!PetHost.AnimeVisible && InStr(entry.id, "pet-anime") == 1)
            return false
        if (this._statusDownloadTab == "downloaded")
            return entry.installed || (entry.HasOwnProp("petLocal") && entry.petLocal)
        if (entry.kind == "viiper" || entry.kind == "driver-installer")
            return false
        category := this._StatusEntryCategory(entry)
        if (category == "pet")
            return this._statusDownloadTab == "other"
        if (InStr(category, "ocr") == 1)
            return this._statusDownloadTab == "ocr"
        return this._statusDownloadTab == "extensions" && !entry.installed && !entry.busy
    }

    _StatusEntryCategory(entry) {
        if (entry.HasOwnProp("module"))
            return entry.module
        if (entry.HasOwnProp("category"))
            return entry.category
        return entry.kind == "asset" ? "ocr" : entry.kind == "viiper" ? "keyboard-driver" : entry.kind
    }

    _StatusDriverCategory(entry) {
        return entry.id == "vigem" ? "gamepad-driver" : "keyboard-driver"
    }

    _StatusCategoryTitle(category) {
        switch category {
            case "pet": return GetLang("桌宠动画")
            case "ai": return GetLang("若小兔")
            case "stt": return GetLang("语音模型")
            case "translate": return GetLang("翻译模型")
            case "ocr": return "OCR"
            case "ocr-tesseract": return "Tesseract OCR"
            case "ocr-rapid": return "RapidOCR"
            case "keyboard-driver": return GetLang("键鼠驱动")
            case "gamepad-driver": return GetLang("手柄驱动")
            default: return GetLang("文件下载")
        }
    }

    _StatusCategoryColor(category) {
        switch category {
            case "pet": return "#20EC4899"
            case "ai": return "#208B5CF6"
            case "stt": return "#200EA5E9"
            case "translate": return "#208B5CF6"
            case "ocr", "ocr-tesseract", "ocr-rapid": return "#20F59E0B"
            case "keyboard-driver": return "#2010B981"
            case "gamepad-driver": return "#20EC4899"
            default: return "#2094A3B8"
        }
    }

    _StatusEntryLabel(entry) {
        label := RegExReplace(entry.name, "^(语音模型|翻译模型)\s*[·・]\s*")
        return GetLang(entry.kind == "asset" ? RegExReplace(label, "\s+OCR$", "") : label)
    }

    _StatusEntryDescription(entry) {
        if (this._statusDownloadTab != "extensions")
            return GetLang(entry.description)
        model := entry.HasOwnProp("kind") && (entry.kind == "ai" || entry.kind == "bundle" || entry.kind == "subtitle" || entry.kind == "stt" || entry.kind == "translate")
        return Format(GetLang(model ? "模型：{}" : "组件：{}"), GetLang(entry.description))
    }

    _StatusJobEntry(job, entries) {
        for entry in entries {
            if (job.HasOwnProp("urls"))
                for url in job.urls
                    if (RmtExtensionCatalog.HasUrl(entry, url))
                        return entry
            if (job.HasOwnProp("targetPath") && entry.HasOwnProp("files"))
                for file in entry.files
                    if (file.fullPath == job.targetPath)
                        return entry
        }
        return 0
    }

    _StatusJobCategory(job, entries) {
        entry := this._StatusJobEntry(job, entries)
        return entry ? this._StatusEntryCategory(entry) : "files"
    }

    _StatusGroupAdd(groups, category, row) {
        if (!groups.HasOwnProp("order"))
            groups.order := []
        if (!groups.Has(category)) {
            groups[category] := []
            groups.order.Push(category)
        }
        groups[category].Push(row)
    }

    _StatusGroupUpdates(groups) {
        updates := [{ControlName: "StatusPopItems", PropertyName: "ClearItems", Value: ""}]
        if (!groups.HasOwnProp("order"))
            return updates
        order := [], ordered := Map()
        for category in ["ai", "stt", "translate", "ocr-rapid", "ocr-tesseract"]
            if (groups.Has(category)) {
                order.Push(category)
                ordered[category] := true
            }
        for category in groups.order
            if (!ordered.Has(category))
                order.Push(category)
        for category in order {
            rows := groups[category]
            xaml := '<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,12">'
                . '<TextBlock Text="' this._XmlEsc(this._StatusCategoryTitle(category)) '" FontWeight="SemiBold" Margin="4,8,4,4" Foreground="{DynamicResource TextSub}"/>'
                . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Grid.RowDefinitions>'
            loop Ceil(rows.Length / 2)
                xaml .= '<RowDefinition Height="Auto"/>'
            xaml .= '</Grid.RowDefinitions>'
            for index, row in rows
                xaml .= '<Border Grid.Row="' ((index - 1) // 2) '" Grid.Column="' Mod(index - 1, 2) '" Margin="4" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4">' row '</Border>'
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: xaml '</Grid></StackPanel>'})
        }
        return updates
    }


    _StatusStandaloneDownload(job, entries) {
        if (job.HasOwnProp("targetPath") && !FileExist(job.targetPath))
            return false
        for entry in entries {
            if (job.HasOwnProp("urls"))
                for url in job.urls
                    if (RmtExtensionCatalog.HasUrl(entry, url))
                        return false
            if (job.HasOwnProp("targetPath") && entry.HasOwnProp("files"))
                for file in entry.files
                    if (file.fullPath == job.targetPath)
                        return false
        }
        return !job.HasOwnProp("targetPath") || job.targetPath != RmtViiperSetup.InstallerPath()
    }

    _RefreshStatusDrivers() {
        entries := RmtDriverCatalog.Snapshot()
        signature := "drivers"
        for entry in entries
            signature .= "|" entry.id "|" entry.installed "|" entry.needsReboot "|" entry.serviceWarning "|" entry.busy "|" (entry.HasOwnProp("available") && entry.available) "|" (entry.HasOwnProp("needsSetup") && entry.needsSetup)
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        try MyMainWin._RefreshJoyOutputOptions()
        groups := Map(), rows := []
        for index, entry in entries {
            categories := entry.id == "viiper" ? ["keyboard-driver", "gamepad-driver"] : [this._StatusDriverCategory(entry)]
            for category in categories {
                key := index (entry.id == "viiper" && category == "gamepad-driver" ? "_Gamepad" : "")
                rows.Push({key:key, entry:entry})
                this._StatusGroupAdd(groups, category, this._StatusDriverRowXaml(key, entry, category))
            }
        }
        this.ui.BatchUpdate(this._StatusGroupUpdates(groups))
        for row in rows {
            entry := row.entry, key := row.key
            if (entry.id == "viiper" && !entry.available) {
                this._Bind("StatusExtension_DriverViiper_" key, "Click", this._StatusExtensionClick("viiper"))
                this._Bind("StatusExtensionBackup_DriverViiper_" key, "Click", this._StatusExtensionClick("viiper", true))
                continue
            }
            this._Bind("StatusDriver_" key, "Click", this._StatusDriverClick(entry.id, entry.installed ? "uninstall" : "install"))
            if (entry.HasOwnProp("needsSetup") && entry.needsSetup)
                this._Bind("StatusDriverSetup_" key, "Click", this._StatusDriverClick(entry.id, "repair"))
        }
    }

    _StatusDriverRowXaml(index, entry, category := "") {
        if (category == "")
            category := this._StatusDriverCategory(entry)
        if (entry.id == "viiper" && !entry.available)
            return this._StatusExtensionRowXaml("DriverViiper_" index, entry.download, category)
        needsSetup := entry.HasOwnProp("needsSetup") && entry.needsSetup
        warning := entry.needsReboot ? GetLang("重启电脑后生效") : entry.serviceWarning
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0" Padding="10,10" Background="Transparent" BorderThickness="0">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . this._StatusEntryIconXaml(entry)
            . '<StackPanel Grid.Column="1" Margin="0,0,10,0" VerticalAlignment="Center">'
            . '<WrapPanel VerticalAlignment="Center"><Border Background="' this._StatusCategoryColor(category) '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="7,3" HorizontalAlignment="Left"><TextBlock Text="' this._XmlEsc(entry.name) '" FontWeight="SemiBold" Foreground="{DynamicResource TextMain}"/></Border>'
            . (warning != "" ? '<TextBlock Text="' this._XmlEsc(warning) '" TextWrapping="Wrap" Margin="8,0,0,0" VerticalAlignment="Center" Foreground="{DynamicResource ErrorColor}"/>' : '') '</WrapPanel>'
            . '<TextBlock Text="' this._XmlEsc(this._StatusEntryDescription(entry)) '" FontSize="12" Margin="0,6,0,0" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<StackPanel Grid.Column="2" VerticalAlignment="Center"><TextBlock Text="' this._XmlEsc(GetLang(needsSetup ? "USBIP 未就绪" : entry.installed ? "已安装" : "未安装")) '" FontSize="12" HorizontalAlignment="Right" Margin="0,0,0,5" Foreground="{DynamicResource TextSub}"/>'
            . '<StackPanel Orientation="Horizontal">'
            . (needsSetup ? this._StatusIconButtonXaml("StatusDriverSetup_" index, 0xE713, "安装依赖", !entry.busy) : "")
            . (entry.installed ? this._StatusDriverActionButtonXaml("StatusDriver_" index, false, !entry.busy) : this._StatusDriverActionButtonXaml("StatusDriver_" index, true, !entry.busy)) '</StackPanel></StackPanel>'
            . '</Grid></Border>'
    }

    _StatusEntryIconXaml(entry, name := "") {
        attr := name == "" ? "" : ' Name="' name '"'
        if (entry.id == "viiper")
            return '<Grid' attr ' Width="34" Height="40" Margin="0,0,10,0" VerticalAlignment="Center" HorizontalAlignment="Center">'
                . '<TextBlock Text="' Chr(0xE765) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="28" HorizontalAlignment="Left" VerticalAlignment="Top" Foreground="{DynamicResource TextMain}"/>'
                . '<Border Background="{DynamicResource InputBg}" CornerRadius="3" Margin="5,16,0,0" VerticalAlignment="Top"><TextBlock Text="' Chr(0xE7FC) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="27" Foreground="{DynamicResource TextMain}"/></Border></Grid>'
        return '<TextBlock' attr ' Text="' Chr(entry.icon) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="30" VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,0,10,0" Foreground="{DynamicResource TextMain}"/>'
    }

    _StatusDriverClick(id, action) {
        return (*) => SetTimer(ObjBindMethod(this, "_RunStatusDriver", id, action), -1)
    }

    _RunStatusDriver(id, action, *) {
        try RmtDriverCatalog.Activate(id, action)
        catch OSError as error {
            if (error.Number != 1223)
                RmtDialog.Info(error.Message, GetLang("驱动"), this.ui.wpfHwnd)
        } catch as error {
            RmtDialog.Info(error.Message, GetLang("驱动"), this.ui.wpfHwnd)
        }
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
    }

    _StatusIconButtonXaml(name, glyph, tip, enabled := true, danger := false) {
        return '<Button Style="{DynamicResource ' (danger ? "StatusDeleteButton" : "StatusIconButton") '}" Name="' name '" Content="' Chr(glyph) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" ToolTipService.ShowOnDisabled="True" ToolTip="' this._XmlEsc(GetLang(tip)) '" IsEnabled="' (enabled ? "True" : "False") '" Width="32" Height="32" MinHeight="32" Padding="0" Margin="6,0,0,0"/>'
    }

    _StatusDriverActionButtonXaml(name, install, enabled := true) {
        ; 安装使用包装盒；卸载在右下角叠加圆圈减号。
        geometry := install
            ? "M3 7 L12 3 L21 7 L12 11 Z M3 7 V17 L12 21 L21 17 V7 M12 11 V21 M7.5 5 L16.5 9"
            : "M3 7 L12 3 L21 7 L12 11 Z M3 7 V17 L11 20.55 M12 11 V14 M21 7 V11 M7.5 5 L16.5 9 M23 18 A5 5 0 1 1 13 18 A5 5 0 1 1 23 18 M15.5 18 H20.5"
        return '<Button Style="{DynamicResource ' (install ? "StatusIconButton" : "StatusDeleteButton") '}" Name="' name '" ToolTipService.ShowOnDisabled="True" ToolTip="' this._XmlEsc(GetLang(enabled ? (install ? "安装" : "卸载") : "处理中…")) '" IsEnabled="' (enabled ? "True" : "False") '" Width="32" Height="32" MinHeight="32" Padding="0" Margin="6,0,0,0">'
            . '<Viewbox Width="20" Height="20"><Canvas Width="24" Height="24"><Path Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Data="' geometry '"/></Canvas></Viewbox></Button>'
    }

    _StatusExtensionDownloadButtonXaml(name, url, primary, busy) {
        return '<Button Style="{DynamicResource StatusDownloadSourceButton}" Name="' name '" ToolTipService.ShowOnDisabled="True" ToolTip="' this._XmlEsc(RmtExtensionCatalog.SourceTip(url)) '" IsEnabled="' (busy ? "False" : "True") '" Width="58" Height="32" MinHeight="32" Padding="0" Margin="6,0,0,0"'
            . (primary ? ' BorderBrush="{DynamicResource Accent}"' : '') '>'
            . RmtDownloadSource.ContentXaml(url, primary) '</Button>'
    }

    _StatusExtensionRowXaml(index, entry, category := "") {
        button := entry.installed
            ? (entry.HasOwnProp("rapidModel")
                ? this._StatusIconButtonXaml("StatusExtension_" index, 0xE73E, entry.selected ? "当前模型" : "使用模型", !entry.busy && !entry.selected)
                : this._StatusIconButtonXaml("StatusExtension_" index, 0xE8B7, "打开目录"))
                . this._StatusIconButtonXaml("StatusExtensionDelete_" index, 0xE74D, entry.HasOwnProp("driver") ? "卸载并删除" : entry.HasOwnProp("rapidModel") && entry.selected ? "当前模型" : "删除", !entry.busy && !(entry.HasOwnProp("rapidModel") && entry.selected), true)
            : this._StatusExtensionDownloadButtonXaml("StatusExtension_" index, entry.urls[1], true, entry.busy)
        if (!entry.installed && entry.urls.Length > 1)
            button .= this._StatusExtensionDownloadButtonXaml("StatusExtensionBackup_" index, entry.urls[2], false, entry.busy)
        if (!entry.installed && entry.HasOwnProp("petLocal") && entry.petLocal)
            button .= this._StatusIconButtonXaml("StatusExtensionDelete_" index, 0xE74D, "删除", !entry.busy, true)
        return this._StatusEntryRowXaml(index, entry, category == "" ? this._StatusEntryCategory(entry) : category,
            this._StatusEntryLabel(entry), this._StatusEntryDescription(entry), entry.detail, button)
    }

    _StatusEntryRowXaml(index, entry, category, label, description, detail, button) {
        badge := this._StatusCategoryColor(category)
        layout := category == "pet" ? 'TextWrapping="Wrap"' : 'TextTrimming="CharacterEllipsis"'
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0" Padding="10,10" Background="Transparent" BorderThickness="0">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . this._StatusEntryIconXaml(entry, "StatusExtensionIcon_" index)
            . '<StackPanel Grid.Column="1" Margin="0,0,8,0" VerticalAlignment="Center">'
            . '<Border Background="' badge '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="7,3" HorizontalAlignment="Left">'
            . '<TextBlock Text="' this._XmlEsc(label) '" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}"/></Border>'
            . '<TextBlock Text="' this._XmlEsc(description) '" FontSize="12" Margin="0,6,0,0" ' layout ' ToolTip="' this._XmlEsc(description) '" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<StackPanel Grid.Column="2" VerticalAlignment="Center">'
            . '<TextBlock Text="' this._XmlEsc(detail) '" FontSize="12" Margin="0,0,0,5" HorizontalAlignment="Right" Foreground="{DynamicResource TextSub}"/>'
            . '<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">' button '</StackPanel>'
            . '</StackPanel></Grid></Border>'
    }

    _StatusExtensionDeleteClick(id) {
        return (*) => SetTimer(ObjBindMethod(this, "_RunStatusExtensionDelete", id), -1)
    }

    _RunStatusExtensionDelete(id, *) {
        for entry in RmtExtensionCatalog.Snapshot() {
            if (entry.id == id && !RmtDialog.Confirm(Format(GetLang(entry.HasOwnProp("driver") ? "确定卸载“{}”并删除其安装文件吗？" : "确定删除“{}”及其文件吗？"), GetLang(entry.name)), GetLang("删除确认"), this.ui.wpfHwnd))
                return
        }
        try RmtExtensionCatalog.Delete(id)
        catch as error
            RmtDialog.Info(error.Message, GetLang("删除扩展"), this.ui.wpfHwnd)
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
    }

    _StatusExtensionClick(id, backup := false) {
        return (*) => SetTimer((*) => this._RunStatusExtension(id, backup), -1)
    }

    _RunStatusExtension(id, backup := false) {
        try RmtExtensionCatalog.Activate(id, backup)
        catch as error
            RmtDialog.Info(error.Message, GetLang("扩展"), this.Hwnd())
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
        this._PushStatusCounters()
    }


    _RefreshStatusDownloads() {
        jobs := []
        for job in AiLocalModels.DownloadSnapshot(RmtDownloadManager.Snapshot())
            if (job.status != "completed")
                jobs.Push(job)
        signature := "download"
        for job in jobs
            signature .= "|" job.id "|" job.status "|" job.receivedBytes "|" job.error
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        active := 0
        for job in jobs
            if (job.status == "queued" || job.status == "downloading")
                active++
        this.ui.Update("StatusPopSummary", "Text", Format(GetLang("共 {} 个下载任务，{} 个进行中"), jobs.Length, active))
        groups := Map(), entries := RmtExtensionCatalog.Snapshot()
        for index, job in jobs
            this._StatusGroupAdd(groups, this._StatusJobCategory(job, entries), this._StatusDownloadRowXaml(index, job, entries))
        updates := this._StatusGroupUpdates(groups)
        if (!jobs.Length)
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusPopEmptyXaml(GetLang("暂无下载"))})
        this.ui.BatchUpdate(updates)
        for index, job in jobs {
            canCancel := job.status == "queued" || job.status == "downloading"
            removeAction := canCancel ? "Cancel" : "Delete"
            actions := ["Open", removeAction]
            if (!canCancel)
                actions.Push("Retry")
            for action in actions
                this._Bind("StatusDl" action "_" index, "Click", this._StatusPopJob(job.id, action))
        }
    }

    _StatusDownloadRowXaml(index, job, entries := 0) {
        if (!IsObject(entries))
            entries := RmtExtensionCatalog.Snapshot()
        entry := this._StatusJobEntry(job, entries)
        category := entry ? this._StatusEntryCategory(entry) : "files"
        label := entry ? this._StatusEntryLabel(entry) : job.name
        icon := entry ? entry.icon : 0xE896
        canCancel := job.status == "queued" || job.status == "downloading"
        canRetry := job.status == "completed" || job.status == "failed" || job.status == "cancelled"
        removeAction := canCancel ? "Cancel" : "Delete"
        progress := ""
        progressValue := job.expectedBytes > 0 ? Min(99, 100 * job.receivedBytes / job.expectedBytes) : 0
        if (job.status == "downloading") {
            got := Format("{:.1f} MB", job.receivedBytes / 1048576)
            total := job.expectedBytes > 0 ? Format(" / {:.1f} MB", job.expectedBytes / 1048576) : ""
            percent := job.expectedBytes > 0 ? Format("  {:.0f}%", progressValue) : ""
            progress := percent "  " got total
        }
        detail := this._StatusDownloadStatus(job) . progress
        if (job.error != "")
            detail .= "`n" job.error
        detail := StrReplace(this._XmlEsc(detail), "`n", "&#10;")
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0" Padding="10,8" Background="Transparent" BorderThickness="0">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="' Chr(icon) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="30" VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,0,10,0" Foreground="{DynamicResource TextMain}"/>'
            . '<StackPanel Grid.Column="1"><Border Background="' this._StatusCategoryColor(category) '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="7,3" HorizontalAlignment="Left"><TextBlock Text="' this._XmlEsc(label) '" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}"/></Border>'
            . '<Grid Margin="0,6,0,0"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><StackPanel VerticalAlignment="Center">'
            . (canCancel ? '<ProgressBar Foreground="{DynamicResource Accent}" Background="{DynamicResource InputStroke}" Height="4" Margin="0,8,0,2" Minimum="0" Maximum="100" Value="' progressValue '" IsIndeterminate="' (job.expectedBytes > 0 ? "False" : "True") '"/>' : '')
            . '<TextBlock Text="' detail '" TextWrapping="Wrap" Margin="0,3,0,6" Foreground="{DynamicResource TextSub}"/>'
            . '</StackPanel><StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" HorizontalAlignment="Right">'
            . this._StatusIconButtonXaml("StatusDlOpen_" index, 0xE8B7, "打开目录")
            . (canRetry ? this._StatusIconButtonXaml("StatusDlRetry_" index, 0xE72C, "重试") : "")
            . this._StatusIconButtonXaml("StatusDl" removeAction "_" index, canCancel ? 0xE711 : 0xE74D, canCancel ? "取消" : "删除", true, !canCancel)
            . '</StackPanel></Grid></StackPanel></Grid></Border>'
    }

    _StatusDownloadStatus(job) {
        switch job.status {
            case "queued": return GetLang("排队中")
            case "downloading": return GetLang("下载中")
            case "completed": return GetLang("已完成")
            case "failed": return GetLang("失败")
            case "cancelled": return GetLang("已取消")
            default: return job.status
        }
    }

    _StatusPopJob(id, action) {
        return (*) => this._QueueStatusPopJob(id, action)
    }

    _QueueStatusPopJob(id, action) {
        ; 方法名与属性名不区分大小写；直接绑定稳定 ID，避免同名冲突及刷新后索引漂移。
        SetTimer(ObjBindMethod(this, "_RunStatusPopJob", id, action), -1)
    }

    _StatusJobContains(job, id) {
        for member in job.jobIds
            if (member == id)
                return true
        return false
    }

    _RunStatusPopJob(id, action, *) {
        job := 0
        for candidate in AiLocalModels.DownloadSnapshot(RmtDownloadManager.Snapshot())
            if (candidate.id == id) {
                job := candidate
                break
            }
        if (!job)
            return
        owner := action == "Delete" && !job.HasOwnProp("model") ? RmtExtensionCleanup.JobOwner(job) : ""
        confirmKey := IsObject(owner) && owner.HasOwnProp("driver") ? "确定卸载“{}”并删除其安装文件吗？" : "确定删除“{}”及其文件吗？"
        if (action == "Delete" && !RmtDialog.Confirm(Format(GetLang(confirmKey), job.name), GetLang("删除确认"), this.ui.wpfHwnd))
            return
        if (action == "Retry" && !RmtDownloadManager.ConfirmOnline(this.ui.wpfHwnd))
            return
        try {
            if (action == "Open") {
                SplitPath(job.targetPath, , &dir)
                if (dir != "")
                    Run('"' dir '"')
            } else if (job.HasOwnProp("model") && action == "Delete")
                RmtExtensionCatalog.Delete("ai:" job.model)
            else if (job.HasOwnProp("model") && action == "Retry")
                AiLocalModels.DownloadModel(job.model)
            else {
                ids := job.HasOwnProp("jobIds") ? job.jobIds : [job.id]
                for member in ids {
                    if (!RmtDownloadManager.jobs.Has(member))
                        continue
                    if (action == "Cancel")
                        RmtDownloadManager.Cancel(member)
                    else if (action == "Delete")
                        RmtExtensionCleanup.DeleteJob(RmtDownloadManager.jobs[member])
                    else if (action == "Retry") {
                        sources := RmtDownloadManager.jobs[member].targetPath = RmtUsbipSetup.Spec().path
                            ? RmtUsbipSetup.Spec().urls : AiLocalModels.DependencyUrls(RmtDownloadManager.jobs[member])
                        selected := ""
                        if (sources.Length) {
                            selected := RmtDownloadSource.Choose(Format(GetLang("请选择“{}”的下载源。"), job.name),
                                GetLang("下载"), sources, this.ui.wpfHwnd)
                            if (selected == "")
                                return
                        }
                        RmtDownloadManager.Retry(member, selected)
                    }
                }
            }
        } catch as error {
            RmtDialog.Info(error.Message, GetLang("下载"), this.ui.wpfHwnd)
        }
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
        this._PushStatusCounters()
    }

    _StatusPopEmptyXaml(text) {
        return '<TextBlock xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Text="' this._XmlEsc(text) '" Margin="4,8" Foreground="{DynamicResource TextSub}"/>'
    }
}
