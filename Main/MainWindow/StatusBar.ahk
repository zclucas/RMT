    _BuildStatusBar(main) {
        status := main.Add("Grid").Grid_Row(2).Grid_ColumnSpan(2).Background("{DynamicResource TitleBarColor}")
        status.Cols("*", "Auto")
        status.InjectResources('<Style x:Key="RmtStatusHover" TargetType="Grid">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Style.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '</Trigger></Style.Triggers></Style>')
        lead := status.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Stretch")
        runBox := lead.Add("Grid").Name("StatusRunBox").Style("{StaticResource RmtStatusHover}").MinWidth(96).Margin("4,3,6,3")
            .Tag(GetLang("运行个数") "：0`n" GetLang("宏执行次数") "：" FormatIntegerWithCommas(MySoftData.MacroTotalCount))
        runRow := runBox.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center").Margin("8,0")
        runRow.Add("TextBlock").Name("TxtStatusRun").Text("0")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        runRow.Add("TextBlock").Text("|").Margin("6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        runRow.Add("TextBlock").Name("TxtStatusTotal").Text(FormatIntegerWithCommas(MySoftData.MacroTotalCount))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}")
        stats := lead.Add("Grid").VerticalAlignment("Stretch").Margin("0")
        stats.Cols(104, 104, 104)
        this._AddStatusMetric(stats, "StatusCpu", GetLang("CPU"), 0)
        this._AddStatusMetric(stats, "StatusGpu", GetLang("GPU"), 1)
        this._AddStatusMetric(stats, "StatusMemory", GetLang("内存"), 2)
        statusButtons := status.Add("StackPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center")
        statusButtons.InjectResources(StrReplace(StrReplace(StrReplace(XamlStateButtonStyle("StatusMonitorSwitch", "CheckBox", "0"), "MainButtonHoverBg", "MainChromeHoverBg"), "MainButtonPressBg", "MainChromePressBg"), "MainNavSelectedHoverBg", "MainChromeHoverBg"))
        for spec in [["StatusVariableMonitor", "variable", "变量监视器", MainSoftData.IsOpenListenVar],
            ["StatusMacroMonitor", "macro", "宏监视器", MySoftData.CMDTip]] {
            monitor := statusButtons.Add("CheckBox").Name(spec[1]).Tag(GetLang(spec[3]))
                .Style("{StaticResource StatusMonitorSwitch}").BorderThickness(0).IsChecked(spec[4] ? "True" : "False")
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(15)
                .Width(34).Height(32).Margin("0,0,4,0")
            RmtMonitorIcons.Add(monitor, spec[2])
        }
        for spec in [["StatusDownloads", 0xE896, "下载"], ["StatusNotifications", 0xEA8F, "通知"]] {
            box := statusButtons.Add("Grid")
            btn := box.Add("Button").Name(spec[1]).Tag(GetLang(spec[3]) " 0")
                .Width(40).Height(32).MinHeight(32).Padding("0").Margin("0,0,4,0")
            icon := btn.Add("Grid").Width(28).Height(24)
            icon.Add("TextBlock").Name(spec[1] "Glyph").Visibility(spec[1] == "StatusDownloads" ? "Collapsed" : "Visible").Text(Chr(spec[2])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
                .FontSize(15).VerticalAlignment("Center").HorizontalAlignment("Center")
            if (spec[1] == "StatusDownloads") {
                icon.Add("Grid", RmtMonitorIcons.Xaml("extension", "17")).Name("StatusExtensionIcon")
                icon.Add("Grid", RmtMonitorIcons.Xaml("download", "17")).Name("StatusDownloadIcon").Visibility("Collapsed")
            }
            if (spec[1] == "StatusDownloads")
                icon.Add("TextBlock").Name(spec[1] "Count").Text("0").FontSize(9).FontWeight("Bold")
                    .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,-1,-4,0")
                    .Foreground("{DynamicResource Accent}").Visibility("Collapsed")
            else {
                box.Add("Border").Name("StatusNotificationsUnread").Background("{DynamicResource Accent}").Opacity("0.22")
                    .CornerRadius("4").Margin("0,0,4,0").Visibility("Collapsed").IsHitTestVisible("False")
            }
            box.Add("Border").Name(spec[1] "Sel").Background("{DynamicResource Accent}").Opacity("0.22")
                .CornerRadius("4").Margin("0,0,4,0").Visibility("Collapsed").IsHitTestVisible("False")
            if (spec[1] == "StatusNotifications")
                box.Add("Border").Name("StatusNotificationsDot").Width(7).Height(7).CornerRadius("4")
                    .Background("{DynamicResource ErrorColor}").HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,3,7,0")
                    .Visibility("Collapsed").IsHitTestVisible("False")
        }

        ; ---- 底栏资源明细浮层 ----
        ; 是窗口内的子控件，不是 Popup：跟着窗口一起移动，切到别的窗口也不会消失。
        ; 位置由引擎按被钉住的指标实时算（见 AnchoredPanel.cs），这里只留一个空壳。
        detailLayer := main.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2)
            .IsHitTestVisible("False").Panel_ZIndex(50)
        detailBox := detailLayer.Add("Border").Name("StatusDetail").Visibility("Collapsed")
            .HorizontalAlignment("Left").VerticalAlignment("Bottom").MaxWidth(460)
            .Background("{DynamicResource SurfaceElevated}").BorderBrush("{DynamicResource OutlineStroke}")
            .BorderThickness("1").CornerRadius("4").Padding("10,7").IsHitTestVisible("False")
        detailBox.Add("TextBlock").Name("StatusDetailText").Text("").Foreground("{DynamicResource TextMain}")
            .TextWrapping("Wrap")
        this._BuildStatusPop(main)
        main.Add("Canvas").Name("StatusDownloadFlightLayer").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2)
            .Panel_ZIndex(100).IsHitTestVisible("False")
    }

    ; 下载和通知是窗口右下角的层，不再另开窗口。遮罩只盖住状态栏以上，底栏按钮仍可点。
    _BuildStatusPop(main) {
        this._statusPopOpen := false
        this._statusPopMode := ""
        this._statusPopSig := ""
        this._statusDownloadTab := "extensions"
        layer := main.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2).Panel_ZIndex(40)
        layer.Add("Border").Name("StatusPopMask").Visibility("Collapsed")
            .Background("{DynamicResource ModalScrim}").Margin("0,0,0,36")
        pop := layer.Add("Border").Name("StatusPop").Visibility("Collapsed")
            .HorizontalAlignment("Right").VerticalAlignment("Bottom")
            .Width(540).Height(520).MaxHeight(520).Margin("0,0,10,44").Panel_ZIndex(2)
            .Background("{DynamicResource SurfaceElevated}").BorderBrush("{DynamicResource OutlineStroke}")
            .BorderThickness("1").CornerRadius("4")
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
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ActionBg}"/></Trigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        g := pop.Add("Grid")
        g.Rows(40, "Auto", "*", "Auto")
        head := g.Add("Grid").Margin("14,0,6,0")
        head.Cols("*", "Auto")
        head.Add("TextBlock").Name("StatusPopTitle").Text(GetLang("通知"))
            .VerticalAlignment("Center").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
        head.Add("Button").Grid_Column(1).Name("StatusPopClose").Content(Chr(0xE8BB))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(32).Height(32).MinHeight(32).Padding("0")
            .Background("Transparent").BorderThickness(1).Cursor("Hand")
            .Foreground("{DynamicResource TextMain}")
        transfer := head.Add("StackPanel").Grid_Column(1).Name("StatusPluginTransfer").Orientation("Horizontal")
            .VerticalAlignment("Center").Visibility("Collapsed")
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
        tabs := g.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Left").Name("StatusDownloadTabs").Grid_Row(1).Margin("10,0,10,0").Visibility("Collapsed")
        pop.InjectResources(XamlStateButtonStyle("StatusDownloadTab", "RadioButton", "8,4"))
        for spec in [["Extensions", "模型", 0xE99A], ["OCR", "OCR", 0xE8D2], ["Drivers", "驱动", 0xE964], ["Downloaded", "已下载", 0xE930], ["Downloads", "下载中", 0xE896]] {
            tab := tabs.Add("RadioButton").Name("StatusTab" spec[1]).GroupName("StatusDownloadsTab")
                .Style("{StaticResource StatusDownloadTab}").MinHeight(0).Height(30).IsChecked(spec[1] == "Extensions" ? "True" : "False")
            row := tab.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
            row.Add("TextBlock").Name("StatusTab" spec[1] "Glyph").Text(Chr(spec[3])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(16)
                .Width(20).Margin("0,0,6,0").VerticalAlignment("Center").TextAlignment("Center")
            row.Add("TextBlock").Name("StatusTab" spec[1] "Text").Text(GetLang(spec[2])).VerticalAlignment("Center")
        }
        scroll := g.Add("ScrollViewer").Name("StatusPopScroll").Grid_Row(2).VerticalScrollBarVisibility("Auto").Margin("10,0,10,0")
        scroll.Add("StackPanel").Name("StatusPopItems")
        foot := g.Add("Grid").Name("StatusPopFooter").Grid_Row(3).Height(44).Margin("12,0,12,0").Visibility("Collapsed")
        foot.Cols("*", "Auto")
        foot.Add("TextBlock").Name("StatusPopSummary").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        action := foot.Add("Button").Grid_Column(1).Name("StatusPopAction")
            .Height(32).MinHeight(32).Padding("8,0").HorizontalAlignment("Right")
        actionContent := action.Add("Grid")
        actionContent.Add("TextBlock").Name("StatusPopActionGlyph").Text(Chr(0xE8B7))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(16).Visibility("Collapsed")
        actionContent.Add("TextBlock").Name("StatusPopActionText").Text(GetLang("清除通知"))
    }

    ; 底栏读数、资源明细、悬停与钉住都在引擎进程里（Plugins/AHK-XAML/lib/dep/src/StatusBarHost.cs）：
    ; 采样走 PDH + Toolhelp，跑在后台线程，不再经过 AHK 的定时器与批量更新。
    ; AHK 只推两样，都不涉及持久化：启动、下载/通知计数与运行中宏的标签。
    _StartStatusBar(*) {
        if (this.closed || !IsObject(this.ui))
            return
        this.ui.Update("Window", "StatusBarStart", "")
        ; 计数与标签没有变更通知，1 秒轮询一次，只在变化时推；稳态下不发任何指令
        this._statusCounterTimer := ObjBindMethod(this, "_PushStatusCounters")
        this._PushStatusCounters()
        SetTimer(this._statusCounterTimer, 1000)
    }

    ; 引擎在窗口 Closed 时自己停采样。这里不能再同步投递指令：
    ; OnWindowClosing 是从引擎的 Closing 回调里进来的，此刻 SendMessage 会和引擎互相等待。
    _StopStatusBar() {
        if (this.HasOwnProp("_statusCounterTimer"))
            SetTimer(this._statusCounterTimer, 0)
    }

    _PushStatusCounters(*) {
        if (this.closed || !IsObject(this.ui))
            return
        if (this.HasOwnProp("_statusPopOpen") && this._statusPopOpen)
            this._RefreshStatusPop(true)
        active := 0
        for job in AiLocalModels.DownloadSnapshot(RmtDownloadManager.Snapshot()) {
            if (job.status != "queued" && job.status != "downloading")
                continue
            ; 按任务 ID 延后计数，不影响途中失败、取消或其他并发下载。
            inFlight := false
            if (this.HasOwnProp("_statusFlights"))
                for , jobId in this._statusFlights
                    if (jobId == job.id || (job.HasOwnProp("jobIds") && this._StatusJobContains(job, jobId))) {
                        inFlight := true
                        break
                    }
            if (!inFlight)
                active++
        }
        counters := active "|" RmtNotifications.unread
        if (counters != (this.HasOwnProp("_statusCounterSig") ? this._statusCounterSig : "")) {
            this._statusCounterSig := counters
            this.ui.Update("Window", "StatusBarCounts", counters)
            unreadVisibility := RmtNotifications.unread > 0 ? "Visible" : "Collapsed"
            this.ui.Update("StatusNotificationsUnread", "Visibility", unreadVisibility)
            this.ui.Update("StatusNotificationsDot", "Visibility", unreadVisibility)
            this.ui.Update("StatusExtensionIcon", "Visibility", active ? "Collapsed" : "Visible")
            this.ui.Update("StatusDownloadIcon", "Visibility", active ? "Visible" : "Collapsed")
            this.ui.Update("StatusDownloads", "Tag", GetLang(active ? "下载中" : "扩展") (active ? " " active : ""))
            this.ui.Update("StatusTabDownloadsText", "Text", this._StatusDownloadTabText(active))
        }

        ; 宏标签随 Worker 启停变化，签名不变就不推，避免每秒一条 IPC。
        ; 载荷以 | 分项、= 分键值，标签里的同名字符会把结构拆坏，先替换掉。
        labels := this._StatusMacroLabels()
        ; 单线程宏在主进程执行，没有 Worker 标签，改用宏生命周期维护的运行计数。
        runCount := WorkPoolEnabled() ? labels.Count : MySoftData.MacroRunningCount
        if (runCount != (this.HasOwnProp("_statusRunSig") ? this._statusRunSig : -1)) {
            this._statusRunSig := runCount
            this.ui.Update("TxtStatusRun", "Text", String(runCount))
            this.ui.Update("TxtStatusRun", "Foreground", runCount > 0 ? "{DynamicResource Accent}" : "{DynamicResource TextMain}")
        }
        totalCount := MySoftData.MacroTotalCount
        if (totalCount != (this.HasOwnProp("_statusTotalSig") ? this._statusTotalSig : -1)) {
            this._statusTotalSig := totalCount
            this.ui.Update("TxtStatusTotal", "Text", FormatIntegerWithCommas(totalCount))
        }
        runTooltip := GetLang("运行个数") "：" runCount "`n" GetLang("宏执行次数") "：" FormatIntegerWithCommas(totalCount)
        if (runTooltip != (this.HasOwnProp("_statusRunTooltipSig") ? this._statusRunTooltipSig : "")) {
            this._statusRunTooltipSig := runTooltip
            this.ui.Update("StatusRunBox", "Tag", runTooltip)
        }
        signature := ""
        for pid, label in labels {
            if (signature != "")
                signature .= "|"
            signature .= pid "=" StrReplace(StrReplace(label, "|", " "), "=", " ")
        }
        ; 明细浮层的固定词一起推：引擎是 .NET 进程，拿不到 GetLang，
        ; 这几个词只有 AHK 侧能翻译。用 Tab 分隔，最后一段之后不再追加。
        localeParts := [GetLang("内存"), GetLang("系统"), GetLang("不可用")
            , GetLang("利用率"), GetLang("部分内部进程未计入"), GetLang("无数据")]
        localePayload := ""
        for part in localeParts {
            if (localePayload != "")
                localePayload .= A_Tab
            localePayload .= StrReplace(StrReplace(String(part), A_Tab, " "), "|", " ")
        }
        if (localePayload != (this.HasOwnProp("_statusLocaleSig") ? this._statusLocaleSig : "")) {
            this._statusLocaleSig := localePayload
            this.ui.Update("Window", "StatusBarLocale", localePayload)
        }
        if (signature != (this.HasOwnProp("_statusLabelSig") ? this._statusLabelSig : "")) {
            this._statusLabelSig := signature
            this.ui.Update("Window", "StatusBarLabels", signature)
        }
    }

    ; Worker 正在跑宏时给出「宏类型-模块名-宏名」标注，pid -> 标签
    _StatusMacroLabels() {
        global MyWorkPool
        labels := Map()
        if (!IsSet(MyWorkPool) || !IsObject(MyWorkPool))
            return labels
        for index, worker in MyWorkPool.workerMap {
            if (!worker.pid || worker.tableID == "" || worker.itemID == "")
                continue
            table := GetTableByID(worker.tableID)
            if (!table)
                continue
            item := table.GetItem(worker.itemID)
            macroName := (IsObject(item) && item.Remark != "") ? item.Remark
                : (IsObject(item) && item.TK != "") ? item.TK : ""
            ; 宏表页签名就叫「宏」，和类型名相同，不再重复拼一遍
            typeName := this._StatusTableTypeName(table.Symbol)
            label := (table.Name != "" && GetLang(table.Name) != typeName) ? typeName "-" table.Name : typeName
            if (macroName != "")
                label .= "-" macroName
            labels[worker.pid] := label
        }
        return labels
    }

    _StatusTableTypeName(symbol) {
        ; 合并后的宏表页签名就是「宏」，类型名与页签名一致
        if (symbol == "Normal")
            return GetLang("宏")
        for entry in MacroCategoryDefs()
            if (entry[1] == symbol)
                return GetLang(entry[2])
        for entry in LegacyMacroCategoryDefs()
            if (entry[1] == symbol)
                return GetLang(entry[2])
        return symbol
    }

    _OpenStatusDownloads(*) {
        this._QueueStatusPop("download")
    }

    _OpenStatusNotifications(*) {
        this._QueueStatusPop("notify")
    }

    _QueueStatusPop(mode) {
        this._statusPopPending := mode
        SetTimer(ObjBindMethod(this, "_FlushStatusPop"), -1)
    }

    _FlushStatusPop(*) {
        mode := this.HasOwnProp("_statusPopPending") ? this._statusPopPending : ""
        if (mode == "" || this.closed || !IsObject(this.ui))
            return
        if (this._statusPopOpen && this._statusPopMode == mode) {
            this._CloseStatusPop()
            return
        }
        this._statusPopMode := mode
        this._statusPopOpen := true
        this._statusPopSig := ""
        this.ui.Update("StatusPopMask", "Visibility", "Visible")
        this.ui.Update("StatusPop", "Visibility", "Visible")
        this.ui.Update("StatusPopTitle", "Text", mode == "download" ? GetLang("扩展与下载") : GetLang("通知"))
        this.ui.Update("StatusPopClose", "Visibility", mode == "download" ? "Collapsed" : "Visible")
        this.ui.Update("StatusPluginTransfer", "Visibility", mode == "download" ? "Visible" : "Collapsed")
        this.ui.Update("StatusDownloadTabs", "Visibility", mode == "download" ? "Visible" : "Collapsed")
        this.ui.Update("StatusDownloadsSel", "Visibility", mode == "download" ? "Visible" : "Collapsed")
        this.ui.Update("StatusNotificationsSel", "Visibility", mode == "notify" ? "Visible" : "Collapsed")
        this._RefreshStatusPop(false)
    }

    _CloseStatusPop(*) {
        this._statusPopOpen := false
        this._statusPopMode := ""
        this._statusPopSig := ""
        SetTimer(ObjBindMethod(this, "_HideStatusPop"), -1)
    }

    _HideStatusPop(*) {
        if (this._statusPopOpen || this.closed || !IsObject(this.ui))
            return
        this.ui.Update("StatusPop", "Visibility", "Collapsed")
        this.ui.Update("StatusPopMask", "Visibility", "Collapsed")
        this.ui.Update("StatusDownloadsSel", "Visibility", "Collapsed")
        this.ui.Update("StatusNotificationsSel", "Visibility", "Collapsed")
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

    _StatusPopAction(*) {
        SetTimer(ObjBindMethod(this, "_RunStatusPopAction"), -1)
    }

    _RunStatusPopAction(*) {
        if (!this._statusPopOpen)
            return
        if (this._statusPopMode == "download") {
            if (this._statusDownloadTab != "downloads")
                return
            DirCreate(RmtCacheDir() "\\Downloads")
            Run('"' RmtCacheDir() '\\Downloads"')
        } else {
            RmtNotifications.Clear()
            this._statusPopSig := ""
            this._RefreshStatusPop(true)
            this._PushStatusCounters()
        }
    }

    _RefreshStatusPop(fromTimer := false) {
        if (!this._statusPopOpen || this.closed || !IsObject(this.ui))
            return
        this._UpdateStatusPopAction()
        if (this._statusPopMode == "download")
            this._RefreshStatusDownloadTab()
        else
            this._RefreshStatusNotifications()
        if (!fromTimer)
            this._PushStatusCounters()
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
            signature .= "|" entry.id "|" entry.detail "|" entry.busy "|" entry.installed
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
            if (this._statusDownloadTab != "ocr" && (this._statusDownloadTab == "downloaded") != !!entry.installed)
                continue
            if (this._statusDownloadTab == "extensions" && entry.busy)
                continue
            visibleCount++
            this._StatusGroupAdd(groups, this._StatusEntryCategory(entry), this._StatusExtensionRowXaml(index, entry))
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
        this._BindStatusGroupToggles()
        for index, entry in entries {
            if (!this._StatusEntryVisible(entry))
                continue
            if (this._statusDownloadTab != "ocr" && (this._statusDownloadTab == "downloaded") != !!entry.installed)
                continue
            if (this._statusDownloadTab == "extensions" && entry.busy)
                continue
            this._Bind("StatusExtension_" index, "Click", this._StatusExtensionClick(entry.id))
            if (entry.installed)
                this._Bind("StatusExtensionDelete_" index, "Click", this._StatusExtensionDeleteClick(entry.id))
            if (!entry.installed && entry.urls.Length > 1)
                this._Bind("StatusExtensionBackup_" index, "Click", this._StatusExtensionClick(entry.id, true))
        }
        for index, job in completed
            for action in ["Open", "Retry", "Delete"]
                this._Bind("StatusDl" action "_" index, "Click", this._StatusPopJob(job.id, action))
    }

    _StatusEntryVisible(entry) {
        if (entry.kind == "viiper" || entry.kind == "driver-installer")
            return this._statusDownloadTab == "downloaded" && entry.installed
        ocr := InStr(this._StatusEntryCategory(entry), "ocr") == 1
        return this._statusDownloadTab == "ocr" ? ocr : this._statusDownloadTab == "extensions" ? !ocr : true
    }

    _StatusEntryCategory(entry) {
        if (entry.HasOwnProp("module"))
            return entry.module
        if (entry.HasOwnProp("category"))
            return entry.category
        return entry.kind == "asset" ? "ocr" : entry.kind == "yolo" ? "vision" : entry.kind == "viiper" ? "keyboard-driver" : entry.kind
    }

    _StatusDriverCategory(entry) {
        return entry.id == "vigem" ? "gamepad-driver" : "keyboard-driver"
    }

    _StatusCategoryTitle(category) {
        switch category {
            case "ai": return GetLang("若小兔")
            case "stt": return GetLang("语音模型")
            case "translate": return GetLang("翻译模型")
            case "ocr": return "OCR"
            case "ocr-tesseract": return "Tesseract OCR"
            case "ocr-rapid": return "RapidOCR"
            case "vision": return "YOLO"
            case "keyboard-driver": return GetLang("键盘驱动")
            case "gamepad-driver": return GetLang("手柄驱动")
            default: return GetLang("文件下载")
        }
    }

    _StatusCategoryColor(category) {
        switch category {
            case "ai": return "#208B5CF6"
            case "stt": return "#200EA5E9"
            case "translate": return "#208B5CF6"
            case "ocr", "ocr-tesseract", "ocr-rapid": return "#20F59E0B"
            case "vision": return "#203B82F6"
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
        model := entry.HasOwnProp("kind") && (entry.kind == "ai" || entry.kind == "bundle" || entry.kind == "stt" || entry.kind == "translate")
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
        this._statusGroupOverflow := []
        if (!this.HasOwnProp("_statusGroupExpanded"))
            this._statusGroupExpanded := Map()
        if (!groups.HasOwnProp("order"))
            return updates
        order := []
        ; 模型按 AI 助手、语音、翻译、YOLO 排列；OCR 保持 Rapid、Tesseract 顺序。
        preferred := ["ai", "stt", "translate", "vision", "ocr-rapid", "ocr-tesseract"]
        ordered := Map()
        for category in preferred
            if (groups.Has(category)) {
                order.Push(category)
                ordered[category] := true
            }
        for category in groups.order
            if (!ordered.Has(category))
                order.Push(category)
        for category in order {
            rows := groups[category]
            expanded := this._statusGroupExpanded.Get(this._statusDownloadTab "|" category, false)
            preview := "", overflow := "", overflowCount := 0
            for index, row in rows {
                separator := index > 1 ? '<Border Height="1" Margin="10,0" Background="{DynamicResource InputStroke}"/>' : ""
                if (index > 2) {
                    overflow .= separator row
                    overflowCount++
                } else
                    preview .= separator row
            }
            xaml := '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,12" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4"><StackPanel>'
                . '<TextBlock Text="' this._XmlEsc(this._StatusCategoryTitle(category)) '" FontWeight="SemiBold" Margin="10,8,10,0" Foreground="{DynamicResource TextSub}"/>' preview
            if (overflowCount) {
                this._statusGroupOverflow.Push(category)
                xaml .= '<StackPanel Visibility="' (expanded ? "Visible" : "Collapsed") '">' overflow '</StackPanel>'
                    . '<Button Name="StatusGroupMore_' StrReplace(category, "-", "_") '" Margin="10,6,10,8" Padding="8,5" HorizontalAlignment="Stretch" HorizontalContentAlignment="Center" Content="'
                    . this._XmlEsc(expanded ? GetLang("收起") : Format(GetLang("展开其余 {} 项"), overflowCount)) '"/>'
            }
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: xaml '</StackPanel></Border>'})
        }
        return updates
    }

    _BindStatusGroupToggles() {
        for category in this._statusGroupOverflow
            this._Bind("StatusGroupMore_" StrReplace(category, "-", "_"), "Click", ObjBindMethod(this, "OnStatusGroupMore", category))
    }

    OnStatusGroupMore(category, *) {
        key := this._statusDownloadTab "|" category
        this._statusGroupExpanded[key] := !this._statusGroupExpanded.Get(key, false)
        this._statusPopSig := ""
        this._RefreshStatusDownloadTab()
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
            signature .= "|" entry.id "|" entry.installed "|" entry.busy "|" (entry.HasOwnProp("available") && entry.available) "|" (entry.HasOwnProp("needsSetup") && entry.needsSetup)
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        groups := Map()
        for index, entry in entries
            this._StatusGroupAdd(groups, this._StatusDriverCategory(entry), this._StatusDriverRowXaml(index, entry))
        this.ui.BatchUpdate(this._StatusGroupUpdates(groups))
        this._BindStatusGroupToggles()
        for index, entry in entries {
            if (entry.id == "viiper" && !entry.available) {
                this._Bind("StatusExtension_DriverViiper", "Click", this._StatusExtensionClick("viiper"))
                this._Bind("StatusExtensionBackup_DriverViiper", "Click", this._StatusExtensionClick("viiper", true))
                continue
            }
            this._Bind("StatusDriver_" index, "Click", this._StatusDriverClick(entry.id, entry.installed ? "uninstall" : "install"))
            if (entry.HasOwnProp("needsSetup") && entry.needsSetup)
                this._Bind("StatusDriverSetup_" index, "Click", this._StatusDriverClick(entry.id, "repair"))
        }
    }

    _StatusDriverRowXaml(index, entry) {
        if (entry.id == "viiper" && !entry.available)
            return this._StatusExtensionRowXaml("DriverViiper", entry.download)
        needsSetup := entry.HasOwnProp("needsSetup") && entry.needsSetup
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0" Padding="10,10" Background="Transparent" BorderThickness="0">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="' Chr(entry.icon) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="30" Margin="0,0,10,0" VerticalAlignment="Center" HorizontalAlignment="Center" Foreground="{DynamicResource TextMain}"/>'
            . '<StackPanel Grid.Column="1" Margin="0,0,10,0" VerticalAlignment="Center">'
            . '<Border Background="' this._StatusCategoryColor(this._StatusDriverCategory(entry)) '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="7,3" HorizontalAlignment="Left"><TextBlock Text="' this._XmlEsc(entry.name) '" FontWeight="SemiBold" Foreground="{DynamicResource TextMain}"/></Border>'
            . '<TextBlock Text="' this._XmlEsc(this._StatusEntryDescription(entry)) '" FontSize="12" Margin="0,6,0,0" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<StackPanel Grid.Column="2" VerticalAlignment="Center"><TextBlock Text="' this._XmlEsc(GetLang(needsSetup ? "USBIP 未就绪" : entry.installed ? "已安装" : "未安装")) '" FontSize="12" HorizontalAlignment="Right" Margin="0,0,0,5" Foreground="{DynamicResource TextSub}"/>'
            . '<StackPanel Orientation="Horizontal">'
            . (needsSetup ? this._StatusIconButtonXaml("StatusDriverSetup_" index, 0xE713, "安装依赖", !entry.busy) : "")
            . (entry.installed ? this._StatusDriverActionButtonXaml("StatusDriver_" index, false, !entry.busy) : this._StatusDriverActionButtonXaml("StatusDriver_" index, true, !entry.busy)) '</StackPanel></StackPanel>'
            . '</Grid></Border>'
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

    _StatusExtensionRowXaml(index, entry) {
        button := entry.installed
            ? ((entry.HasOwnProp("rapidModel") || entry.kind == "ai")
                ? this._StatusIconButtonXaml("StatusExtension_" index, 0xE73E, entry.selected ? "当前模型" : "使用模型", !entry.busy && !entry.selected)
                : this._StatusIconButtonXaml("StatusExtension_" index, 0xE8B7, "打开目录"))
                . this._StatusIconButtonXaml("StatusExtensionDelete_" index, 0xE74D, (entry.HasOwnProp("rapidModel") || entry.kind == "ai") && entry.selected ? "当前模型" : "删除", !entry.busy && !((entry.HasOwnProp("rapidModel") || entry.kind == "ai") && entry.selected), true)
            : this._StatusExtensionDownloadButtonXaml("StatusExtension_" index, entry.urls[1], true, entry.busy)
        if (!entry.installed && entry.urls.Length > 1)
            button .= this._StatusExtensionDownloadButtonXaml("StatusExtensionBackup_" index, entry.urls[2], false, entry.busy)
        badge := this._StatusCategoryColor(this._StatusEntryCategory(entry))
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0" Padding="10,10" Background="Transparent" BorderThickness="0">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Name="StatusExtensionIcon_' index '" Text="' Chr(entry.icon) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="30" VerticalAlignment="Center" HorizontalAlignment="Center" Margin="0,0,10,0" Foreground="{DynamicResource TextMain}"/>'
            . '<StackPanel Grid.Column="1" Margin="0,0,8,0" VerticalAlignment="Center">'
            . '<Border Background="' badge '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="7,3" HorizontalAlignment="Left">'
            . '<TextBlock Text="' this._XmlEsc(this._StatusEntryLabel(entry)) '" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}"/></Border>'
            . '<TextBlock Text="' this._XmlEsc(this._StatusEntryDescription(entry)) '" FontSize="12" Margin="0,6,0,0" TextTrimming="CharacterEllipsis" ToolTip="' this._XmlEsc(this._StatusEntryDescription(entry)) '" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<StackPanel Grid.Column="2" VerticalAlignment="Center">'
            . '<TextBlock Text="' this._XmlEsc(entry.detail) '" FontSize="12" Margin="0,0,0,5" HorizontalAlignment="Right" Foreground="{DynamicResource TextSub}"/>'
            . '<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">' button '</StackPanel>'
            . '</StackPanel></Grid></Border>'
    }

    _StatusExtensionDeleteClick(id) {
        return (*) => SetTimer(ObjBindMethod(this, "_RunStatusExtensionDelete", id), -1)
    }

    _RunStatusExtensionDelete(id, *) {
        for entry in RmtExtensionCatalog.Snapshot() {
            if (entry.id == id && !RmtDialog.Confirm(Format(GetLang("确定删除“{}”及其文件吗？"), GetLang(entry.name)), GetLang("删除确认"), this.ui.wpfHwnd))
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
        try {
            RmtExtensionCatalog.Activate(id, backup)
            if (!this.HasOwnProp("_statusFlights"))
                this._statusFlights := Map()
            if (this._statusPopOpen && this._statusDownloadTab == "extensions" && !this._statusFlights.Has(id)) {
                for entry in RmtExtensionCatalog.Snapshot() {
                    if (entry.id != id || !entry.busy || entry.installed)
                        continue
                    for index, shown in this._statusExtensions {
                        if (shown.id != id)
                            continue
                        jobId := ""
                        for job in RmtDownloadManager.Snapshot()
                            if ((job.status == "queued" || job.status == "downloading") && this._StatusJobEntry(job, [entry])) {
                                jobId := job.id
                                break
                            }
                        if (jobId == "")
                            break
                        this._statusFlights[id] := jobId
                        this.ui.Update("Window", "StatusExtensionFlight", "StatusExtensionIcon_" index)
                        SetTimer(ObjBindMethod(this, "_FinishStatusExtensionFlight", id), -480)
                        break
                    }
                    break
                }
            }
        } catch as error
            RmtDialog.Info(error.Message, GetLang("扩展"), this.ui.wpfHwnd)
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
    }

    _FinishStatusExtensionFlight(id, *) {
        if (this.HasOwnProp("_statusFlights") && this._statusFlights.Has(id))
            this._statusFlights.Delete(id)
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
        this._BindStatusGroupToggles()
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

    _RefreshStatusNotifications() {
        entries := RmtNotifications.entries
        text := RmtNotifications.Text()
        signature := "notify|" text
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        this.ui.Update("StatusPopSummary", "Text", GetLang("通知") " " entries.Length)
        updates := [{ControlName: "StatusPopItems", PropertyName: "ClearItems", Value: ""}]
        if (!entries.Length)
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusPopEmptyXaml(GetLang("暂无通知"))})
        loop entries.Length {
            entry := entries[entries.Length - A_Index + 1]
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusNoticeRowXaml(entry)})
        }
        this.ui.BatchUpdate(updates)
        RmtNotifications.MarkRead()
    }

    _StatusNoticeRowXaml(entry) {
        text := this._XmlEsc(RmtNotifications.EntryText(entry))
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,8" Padding="10,8"'
            . ' Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="6">'
            . '<TextBox Style="{StaticResource RmtMultiLineTextBox}" Text="' text '" IsReadOnly="True" AcceptsReturn="True"'
            . ' TextWrapping="Wrap" VerticalScrollBarVisibility="Disabled" HorizontalScrollBarVisibility="Disabled"'
            . ' Background="Transparent" BorderThickness="0" Padding="0" Foreground="{DynamicResource TextMain}"/>'
            . '</Border>'
    }

    _StatusPopEmptyXaml(text) {
        return '<TextBlock xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Text="' this._XmlEsc(text) '" Margin="4,8" Foreground="{DynamicResource TextSub}"/>'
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
        if (job.status == "downloading") {
            got := Format("{:.1f} MB", job.receivedBytes / 1048576)
            total := job.expectedBytes > 0 ? Format(" / {:.1f} MB", job.expectedBytes / 1048576) : ""
            percent := job.expectedBytes > 0 ? Format("  {:.0f}%", Min(100, 100 * job.receivedBytes / job.expectedBytes)) : ""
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
            . (canCancel ? '<ProgressBar Foreground="{DynamicResource Accent}" Background="{DynamicResource InputStroke}" Height="4" Margin="0,8,0,2" Minimum="0" Maximum="100" Value="' (job.expectedBytes > 0 ? Min(100, 100 * job.receivedBytes / job.expectedBytes) : 0) '" IsIndeterminate="' (job.expectedBytes > 0 ? "False" : "True") '"/>' : '')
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
        if (action == "Delete" && !RmtDialog.Confirm(Format(GetLang("确定删除“{}”及其文件吗？"), job.name), GetLang("删除确认"), this.ui.wpfHwnd))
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
                        RmtDownloadManager.Delete(member)
                    else if (action == "Retry")
                        RmtDownloadManager.Retry(member)
                }
            }
        } catch as error {
            RmtDialog.Info(error.Message, GetLang("下载"), this.ui.wpfHwnd)
        }
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
        this._PushStatusCounters()
    }

    ; 底栏指标：文字与饼图作为整体点击，选中时高亮并固定明细。
    ; 选中态不用动态样式与触发器：底色是独立一层 Border，只切 Visibility。
    ; 运行时给 Background 传画刷要走反射 + 类型转换，能给 DynamicResource 的只有建窗期。
    ; 明细不在这里建：它是窗口内的锚定浮层 StatusDetail（见 MainWindowXaml），不是 Popup。
    ; 悬停/点击由引擎直接接管容器上的鼠标事件，AHK 不再绑定。
    _AddStatusMetric(parent, name, text, column) {
        box := parent.Add("Grid").Name(name "Box").Grid_Column(column).VerticalAlignment("Stretch")
            .Margin("0,0,8,0").Style("{StaticResource RmtStatusHover}").Cursor("Hand")
        box.Add("Border").Name(name "Sel").Background("{DynamicResource Accent}").Opacity("0.22")
            .CornerRadius("4").Margin("0,3").Visibility("Collapsed").IsHitTestVisible("False")
        ; 文字与图标都不吃鼠标：命中统一落在容器上，整块区域行为一致
        row := box.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
            .Margin("6,0").IsHitTestVisible("False")
        row.Add("TextBlock").Name(name).Text(text).Margin("0").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}")
        pie := row.Add("Grid").Width(18).Height(18).Margin("2,0,0,0").VerticalAlignment("Center")
        ; 整圆代表全部资源：蓝色 RMT、系统占用按负载渐变、灰色剩余资源。
        pie.Add("Ellipse").Fill("#CBD5E1")
        pie.Add("Path").Name(name "SystemPie").Fill("#22C55E")
        pie.Add("Path").Name(name "RmtPie").Fill("#3B82F6")
    }
