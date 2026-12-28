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
        ; 勾选标记独立于底色，悬停、按下及低对比度主题下仍能识别。
        statusButtons.InjectResources('<Style x:Key="StatusMonitorSwitch" TargetType="CheckBox">'
            . '<Setter Property="Foreground" Value="{DynamicResource TitleBarForeground}"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">'
            . '<Border x:Name="Bd" Background="Transparent" CornerRadius="4"><Grid>'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '<Path x:Name="Check" Visibility="Collapsed" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,2,2" '
            . 'Data="M1,4 L3.5,6.5 L9,1" Stroke="{TemplateBinding Foreground}" StrokeThickness="2" StrokeLineJoin="Round"/>'
            . '</Grid></Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Check" Property="Visibility" Value="Visible"/>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource EditHoverBg}"/></Trigger>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainChromeHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainChromePressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        for spec in [["StatusYoloMonitor", "yolo", "YOLO监视器", IsObject(YoloMonitor.Timer)],
            ["StatusVariableMonitor", "variable", "变量监视器", MainSoftData.IsOpenListenVar],
            ["StatusPeripheral", "peripheral", "外设", !PeripheralHost.Hidden],
            ["StatusPet", "pet", "显示桌宠", !PetHost.Hidden],
            ["StatusMacroMonitor", "macro", "宏监视器", MySoftData.CMDTip]] {
            monitor := statusButtons.Add("CheckBox").Name(spec[1]).Tag(GetLang(spec[3]))
                .Style("{StaticResource StatusMonitorSwitch}").IsChecked(spec[4] ? "True" : "False")
                .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(15)
                .Width(34).Height(32).Margin("0,0,4,0")
            if (spec[2] == "pet" || spec[2] == "peripheral") {
                host := spec[2] == "pet" ? PetHost : PeripheralHost
                monitor.Visibility(host.Enabled ? "Visible" : "Collapsed").ToolTip(GetLang(spec[3]))
                if (spec[2] == "pet")
                    RmtFormLabel._AddGlyph(monitor, RmtFormLabel.GlyphFor("桌宠"), 19)
                else
                    monitor.Add("TextBlock").Name("StatusPeripheralGlyph").Text(PeripheralHost.StatusGlyph())
            } else if (spec[2] == "yolo")
                monitor.ToolTip(GetLang(spec[3])).Add("TextBlock").Text(Chr(0xE7B3))
            else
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
    }

    ; 通知保留窗口右下角浮层，扩展与下载由独立窗口管理。
    _BuildStatusPop(main) {
        this._statusPopOpen := false
        this._statusPopMode := ""
        this._statusPopSig := ""
        layer := main.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2).Panel_ZIndex(40)
        layer.Add("Border").Name("StatusPopMask").Visibility("Collapsed")
            .Background("{DynamicResource ModalScrim}").Margin("0,0,0,36")
        ; 浮层随主窗缩小，避免底部对齐时把顶部关闭按钮推到窗口外。
        slot := layer.Add("Grid").Name("StatusPopSlot").Margin("0,8,10,44").Panel_ZIndex(2)
        pop := slot.Add("Border").Name("StatusPop").Visibility("Collapsed")
            .HorizontalAlignment("Right").VerticalAlignment("Bottom")
            .Width("{Binding ActualWidth, ElementName=StatusPopSlot}").MaxWidth(540)
            .Height("{Binding ActualHeight, ElementName=StatusPopSlot}").MaxHeight(520)
            .Background("{DynamicResource SurfaceElevated}").BorderBrush("{DynamicResource OutlineStroke}")
            .BorderThickness("1").CornerRadius("4")
        g := pop.Add("Grid")
        g.Rows(40, "Auto", "*", "Auto")
        head := g.Add("DockPanel").LastChildFill("True").Margin("14,0,6,0")
        closeBtn := head.Add("Button").DockPanel_Dock("Right").Name("StatusPopClose")
            .Width(32).Height(32).MinHeight(32).Padding("0")
            .Background("Transparent").BorderThickness(1).Cursor("Hand")
            .Foreground("{DynamicResource TextMain}")
        XAMLHost._AddTitleChromeGlyph(closeBtn, "StatusPopCloseGlyph", Chr(0xE8BB), 12)
        head.Add("TextBlock").Name("StatusPopTitle").Text(GetLang("通知"))
            .TextTrimming("CharacterEllipsis").VerticalAlignment("Center").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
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
        DownloadManagerGui.Open()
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
        this.ui.Update("StatusNotificationsSel", "Visibility", "Visible")
        this.ui.Update("StatusPopFooter", "Visibility", "Visible")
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

    _StatusPopAction(*) {
        SetTimer(ObjBindMethod(this, "_RunStatusPopAction"), -1)
    }

    _RunStatusPopAction(*) {
        if (!this._statusPopOpen)
            return
        RmtNotifications.Clear()
        this._statusPopSig := ""
        this._RefreshStatusPop(true)
        this._PushStatusCounters()
    }

    _RefreshStatusPop(fromTimer := false) {
        if (!this._statusPopOpen || this.closed || !IsObject(this.ui))
            return
        this._RefreshStatusNotifications()
        if (!fromTimer)
            this._PushStatusCounters()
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
            updates.Push({ControlName: "StatusPopItems", PropertyName: "AddXamlItem", Value: this._StatusNoticeRowXaml(entry, A_Index)})
        }
        this.ui.BatchUpdate(updates)
        loop entries.Length {
            notice := entries[entries.Length - A_Index + 1].notice
            if (notice)
                this._Bind("EventLink_" A_Index, "Click", ObjBindMethod(RmtEventFeed, "Open", notice))
        }
        RmtNotifications.MarkRead()
    }

    _StatusNoticeRowXaml(entry, index) {
        if (entry.notice) {
            notice := entry.notice
            return '<Button xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="EventLink_' index '"'
                . ' Cursor="Hand" Margin="0,0,0,8" Padding="12,10" HorizontalContentAlignment="Stretch" Height="Auto">'
                . '<StackPanel><TextBlock FontWeight="SemiBold" TextWrapping="Wrap" Text="{}' this._XmlEsc(notice.title) '"/>'
                . '<TextBlock Margin="0,5" TextWrapping="Wrap" Text="{}' this._XmlEsc(notice.summary) '"/>'
                . '<TextBlock TextWrapping="Wrap" Foreground="{DynamicResource TextLink}" TextDecorations="Underline" Text="{}' this._XmlEsc(notice.linkText) '"/>'
                . '</StackPanel></Button>'
        }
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
        ; 底圆与 StatusPieGeometry 共用 18×18 坐标系，外层统一缩放，避免扇形偏心。
        pie := row.Add("Viewbox").Width(18).Height(18).Margin("2,0,0,0").VerticalAlignment("Center")
            .Stretch("Uniform").Add("Grid").UseLayoutRounding("False").SnapsToDevicePixels("False")
        pie.Add("Path").Fill("#CBD5E1").Add("Path.Data").Add("EllipseGeometry").Center("9,9").RadiusX(9).RadiusY(9)
        pie.Add("Path").Name(name "SystemPie").Fill("#22C55E")
        pie.Add("Path").Name(name "RmtPie").Fill("#3B82F6")
    }
