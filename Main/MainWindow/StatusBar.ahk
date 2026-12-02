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
        this._AddStatusMetric(stats, "StatusCpu", "CPU", 0)
        this._AddStatusMetric(stats, "StatusGpu", "GPU", 1)
        this._AddStatusMetric(stats, "StatusMemory", GetLang("内存"), 2)
        statusButtons := status.Add("StackPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center")
        statusButtons.InjectResources('<Style x:Key="StatusMonitorSwitch" TargetType="CheckBox">'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">'
            . '<Border x:Name="Bd" Background="Transparent" CornerRadius="4" BorderBrush="Transparent" BorderThickness="1">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ActionBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ActionStroke}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource ActionText}"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/>'
            . '<Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        for spec in [["StatusVariableMonitor", "variable", "变量监视器", MainSoftData.IsOpenListenVar],
            ["StatusMacroMonitor", "macro", "宏监视器", MySoftData.CMDTip]] {
            monitor := statusButtons.Add("CheckBox").Name(spec[1]).Tag(GetLang(spec[3]))
                .Style("{StaticResource StatusMonitorSwitch}").IsChecked(spec[4] ? "True" : "False")
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(15)
                .Width(34).Height(32).Margin("0,0,4,0")
            RmtMonitorIcons.Add(monitor, spec[2])
        }
        for spec in [["StatusDownloads", 0xE896, "下载"], ["StatusNotifications", 0xEA8F, "通知"]] {
            btn := statusButtons.Add("Button").Name(spec[1]).Tag(GetLang(spec[3]) " 0")
                .Width(40).Height(32).MinHeight(32).Padding("0").Margin("0,0,4,0")
            icon := btn.Add("Grid").Width(28).Height(24)
            icon.Add("TextBlock").Name(spec[1] "Glyph").Visibility(spec[1] == "StatusDownloads" ? "Collapsed" : "Visible").Text(Chr(spec[2])).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
                .FontSize(15).VerticalAlignment("Center").HorizontalAlignment("Center")
            if (spec[1] == "StatusDownloads") {
                icon.Add("Grid", RmtMonitorIcons.Xaml("extension", "17")).Name("StatusExtensionIcon")
                icon.Add("Grid", RmtMonitorIcons.Xaml("download", "17")).Name("StatusDownloadIcon").Visibility("Collapsed")
            }
            icon.Add("TextBlock").Name(spec[1] "Count").Text("0").FontSize(9).FontWeight("Bold")
                .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,-1,-4,0")
                .Foreground("{DynamicResource Accent}").Visibility("Collapsed")
        }

        ; ---- 底栏资源明细浮层 ----
        ; 是窗口内的子控件，不是 Popup：跟着窗口一起移动，切到别的窗口也不会消失。
        ; 位置由引擎按被钉住的指标实时算（见 AnchoredPanel.cs），这里只留一个空壳。
        detailLayer := main.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2)
            .IsHitTestVisible("False").Panel_ZIndex(50)
        detailBox := detailLayer.Add("Border").Name("StatusDetail").Visibility("Collapsed")
            .HorizontalAlignment("Left").VerticalAlignment("Bottom").MaxWidth(460)
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource OutlineStroke}")
            .BorderThickness("1").CornerRadius("4").Padding("10,7").IsHitTestVisible("False")
        detailBox.Add("TextBlock").Name("StatusDetailText").Text("").Foreground("{DynamicResource TextMain}")
            .TextWrapping("Wrap")
        this._BuildStatusPop(main)
    }

    ; 下载和通知是窗口右下角的层，不再另开窗口。遮罩只盖住状态栏以上，底栏按钮仍可点。
    _BuildStatusPop(main) {
        this._statusPopOpen := false
        this._statusPopMode := ""
        this._statusPopSig := ""
        this._statusPopJobs := []
        this._statusDownloadTab := "extensions"
        layer := main.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2).Panel_ZIndex(40)
        layer.Add("Border").Name("StatusPopMask").Visibility("Collapsed")
            .Background("#01000000").Margin("0,0,0,36")
        pop := layer.Add("Border").Name("StatusPop").Visibility("Collapsed")
            .HorizontalAlignment("Right").VerticalAlignment("Bottom")
            .Width(440).MaxHeight(420).Margin("0,0,10,44").Panel_ZIndex(2)
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource OutlineStroke}")
            .BorderThickness("1").CornerRadius("4")
        g := pop.Add("Grid")
        g.Rows(40, "Auto", "*", 44)
        head := g.Add("Grid").Margin("14,0,6,0")
        head.Cols("*", "32")
        head.Add("TextBlock").Name("StatusPopTitle").Text(GetLang("通知"))
            .VerticalAlignment("Center").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
        head.Add("Button").Grid_Column(1).Name("StatusPopClose").Content(Chr(0xE8BB))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(32).Height(32).MinHeight(32).Padding("0")
            .Background("Transparent").BorderThickness("0").Cursor("Hand")
            .Foreground("{DynamicResource TextMain}")
        tabs := g.Add("StackPanel").Name("StatusDownloadTabs").Grid_Row(1).Orientation("Horizontal").Margin("12,0,12,8").Visibility("Collapsed")
        tabs.Add("RadioButton").Name("StatusTabExtensions").GroupName("StatusDownloadsTab").Content(GetLang("扩展")).IsChecked("True").Margin("0,0,16,0")
        tabs.Add("RadioButton").Name("StatusTabDownloads").GroupName("StatusDownloadsTab").Content(GetLang("下载中"))
        scroll := g.Add("ScrollViewer").Name("StatusPopScroll").Grid_Row(2).VerticalScrollBarVisibility("Auto").Margin("10,0,10,0")
        scroll.Add("StackPanel").Name("StatusPopItems")
        foot := g.Add("Grid").Grid_Row(3).Margin("12,0,12,0")
        foot.Cols("*", "Auto")
        foot.Add("TextBlock").Name("StatusPopSummary").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        foot.Add("Button").Grid_Column(1).Name("StatusPopAction").Content(GetLang("清除通知"))
            .Height(32).MinHeight(32).Padding("10,0").HorizontalAlignment("Right")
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
        for job in RmtDownloadManager.Snapshot()
            if (job.status == "queued" || job.status == "downloading")
                active++
        counters := active "|" RmtNotifications.unread
        if (counters != (this.HasOwnProp("_statusCounterSig") ? this._statusCounterSig : "")) {
            this._statusCounterSig := counters
            this.ui.Update("Window", "StatusBarCounts", counters)
            this.ui.Update("StatusExtensionIcon", "Visibility", active ? "Collapsed" : "Visible")
            this.ui.Update("StatusDownloadIcon", "Visibility", active ? "Visible" : "Collapsed")
            this.ui.Update("StatusDownloads", "Tag", GetLang(active ? "下载中" : "扩展") (active ? " " active : ""))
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
            label := this._StatusTableTypeName(table.Symbol) "-" table.Name
            if (macroName != "")
                label .= "-" macroName
            labels[worker.pid] := label
        }
        return labels
    }

    _StatusTableTypeName(symbol) {
        for entry in MacroCategoryDefs()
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
        this.ui.Update("StatusPopAction", "Content", mode == "download" ? GetLang("打开下载缓存") : GetLang("清除通知"))
        this.ui.Update("StatusDownloadTabs", "Visibility", mode == "download" ? "Visible" : "Collapsed")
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
    }

    _StatusPopAction(*) {
        SetTimer(ObjBindMethod(this, "_RunStatusPopAction"), -1)
    }

    _RunStatusPopAction(*) {
        if (!this._statusPopOpen)
            return
        if (this._statusPopMode == "download") {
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
    }

    _RefreshStatusDownloadTab() {
        if (this._statusDownloadTab == "downloads") {
            this._RefreshStatusDownloads()
            return
        }
        entries := RmtExtensionCatalog.Snapshot()
        signature := "extensions"
        for entry in entries
            signature .= "|" entry.id "|" entry.detail "|" entry.busy
        if (signature == this._statusPopSig)
            return
        this._statusPopSig := signature
        this._statusExtensions := entries
        installed := 0
        updates := [{ControlName: "StatusPopItems", PropertyName: "ClearItems", Value: ""}]
        for index, entry in entries {
            installed += entry.installed
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusExtensionRowXaml(index, entry)})
        }
        this.ui.BatchUpdate(updates)
        this.ui.Update("StatusPopSummary", "Text", Format(GetLang("共 {} 项扩展，已安装 {} 项"), entries.Length, installed))
        for index, entry in entries
            this._Bind("StatusExtension_" index, "Click", this._StatusExtensionClick(entry.id))
    }

    _StatusExtensionRowXaml(index, entry) {
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,8" Padding="10,8" CornerRadius="4" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<StackPanel Margin="0,0,8,0"><TextBlock Text="' this._XmlEsc(GetLang(entry.name)) '" FontWeight="SemiBold" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}"/>'
            . '<TextBlock Text="' this._XmlEsc(entry.detail) '" Margin="0,3,0,0" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            . '<Button Grid.Column="1" Name="StatusExtension_' index '" Content="' this._XmlEsc(GetLang(entry.installed ? "打开目录" : entry.busy ? "下载中" : "下载")) '" IsEnabled="' (entry.busy ? "False" : "True") '" Height="32" MinHeight="32" Padding="8,0" VerticalAlignment="Center"/>'
            . '</Grid></Border>'
    }

    _StatusExtensionClick(id) {
        return (*) => SetTimer((*) => this._RunStatusExtension(id), -1)
    }

    _RunStatusExtension(id) {
        try RmtExtensionCatalog.Activate(id)
        catch as error
            RmtDialog.Info(error.Message, GetLang("扩展"), this.ui.wpfHwnd)
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
    }

    _RefreshStatusDownloads() {
        jobs := RmtDownloadManager.Snapshot()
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
        updates := [{ControlName: "StatusPopItems", PropertyName: "ClearItems", Value: ""}]
        this._statusPopJobs := []
        if (!jobs.Length)
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusPopEmptyXaml(GetLang("暂无下载"))})
        for job in jobs {
            this._statusPopJobs.Push(job.id)
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusDownloadRowXaml(this._statusPopJobs.Length, job)})
        }
        this.ui.BatchUpdate(updates)
        for index, job in jobs {
            canCancel := job.status == "queued" || job.status == "downloading"
            removeAction := canCancel ? "Cancel" : "Delete"
            for action in ["Open", "Retry", removeAction]
                this._Bind("StatusDl" action "_" index, "Click", this._StatusPopJob(index, action))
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

    _StatusDownloadRowXaml(index, job) {
        canCancel := job.status == "queued" || job.status == "downloading"
        canRetry := job.status == "completed" || job.status == "failed" || job.status == "cancelled"
        removeAction := canCancel ? "Cancel" : "Delete"
        removeLabel := canCancel ? GetLang("取消") : GetLang("删除")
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
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Margin="0,0,0,8" Padding="10,8" CornerRadius="4" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1">'
            . '<StackPanel><TextBlock Text="' this._XmlEsc(job.name) '" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" Foreground="{DynamicResource TextMain}"/>'
            . '<TextBlock Text="' detail '" TextWrapping="Wrap" Margin="0,3,0,6" Foreground="{DynamicResource TextSub}"/>'
            . '<StackPanel Orientation="Horizontal" HorizontalAlignment="Right">'
            . '<Button Name="StatusDlOpen_' index '" Content="' this._XmlEsc(GetLang("打开目录")) '" Height="32" MinHeight="32" Padding="8,0" Margin="0,0,6,0"/>'
            . '<Button Name="StatusDlRetry_' index '" Content="' this._XmlEsc(GetLang("重试")) '" IsEnabled="' (canRetry ? "True" : "False") '" Height="32" MinHeight="32" Padding="8,0" Margin="0,0,6,0"/>'
            . '<Button Name="StatusDl' removeAction '_' index '" Content="' this._XmlEsc(removeLabel) '" Height="32" MinHeight="32" Padding="8,0"/>'
            . '</StackPanel></StackPanel></Border>'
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

    _StatusPopJob(index, action) {
        return (state, ctrl, event) => this._QueueStatusPopJob(index, action)
    }

    _QueueStatusPopJob(index, action) {
        this._statusPopJob := {index: index, action: action}
        SetTimer(ObjBindMethod(this, "_RunStatusPopJob"), -1)
    }

    _RunStatusPopJob(*) {
        job := this.HasOwnProp("_statusPopJob") ? this._statusPopJob : ""
        this._statusPopJob := ""
        if (!IsObject(job) || job.index < 1 || job.index > this._statusPopJobs.Length)
            return
        id := this._statusPopJobs[job.index]
        if (job.action == "Open") {
            if (RmtDownloadManager.jobs.Has(id)) {
                SplitPath(RmtDownloadManager.jobs[id].targetPath, , &dir)
                if (dir != "")
                    Run('"' dir '"')
            }
        } else {
            try {
                if (job.action == "Cancel")
                    RmtDownloadManager.Cancel(id)
                else if (job.action == "Delete")
                    RmtDownloadManager.Delete(id)
                else if (job.action == "Retry")
                    RmtDownloadManager.Retry(id)
            } catch as error {
                RmtDialog.Info(error.Message, GetLang("下载"), this.ui.wpfHwnd)
            }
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
