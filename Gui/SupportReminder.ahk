#Requires AutoHotkey v2.0

class SupportReminder {
    static Due(days, lastDay, today) {
        if (lastDay == "")
            return days >= 3
        version := RmtRelease.Version(RMT_VERSION)
        interval := IsObject(version) && version.preview ? 7 : 14
        return DateDiff(today, lastDay, "Days") >= interval
    }

    static countedDay := ""
    static previewCount := 6
    static startupHandled := false
    static updateRestart := false
    static pending := ""
    static TestMode => !A_IsCompiled && !!FileExist(RmtPaths.App("Test\force-support-reminder.flag"))

    ; 首次迁移只计算已有启动和提醒记录能证明的使用日，不补算中间的空档。
    static CountDay(today) {
        count := CfgRead(SettingFile, "SupportReminder", "ActiveDays", 0)
        last := CfgRead(SettingFile, "SupportReminder", "LastActiveDay")
        if (!IsInteger(count) || count < 1 || !IsTime(last)) {
            known := Map(today, true)
            for key in ["FirstDay", "LastDay"] {
                day := CfgRead(SettingFile, "SupportReminder", key)
                if (StrLen(day) == 8 && IsTime(day) && day < today)
                    known[day] := true
            }
            count := known.Count
        } else if (today > last)
            count++
        else
            return count
        CfgWrite(count, SettingFile, "SupportReminder", "ActiveDays")
        CfgWrite(today, SettingFile, "SupportReminder", "LastActiveDay")
        return count
    }

    ; 跨日驻留时由实际界面操作或宏运行触发，不把空闲挂机的每一天算进去。
    static OnActivity() {
        if (!this.countedDay || this.countedDay == (today := SubStr(A_Now, 1, 8)))
            return
        try {
            this.CountDay(today)
            this.countedDay := today
        } catch as e
            RMTLogUi("支持我们", e.Message, RMT_LV_WARN)
    }

    static LastShownDay() {
        last := CfgRead(SettingFile, "SupportReminder", "LastDay")
        return IsTime(last) ? last : ""
    }

    static OnStartup(background := false) {
        ; 同一进程重建主窗或重复收到首帧通知，只安排一次。
        if (this.startupHandled)
            return
        this.startupHandled := true
        try {
            today := SubStr(A_Now, 1, 8)
            days := this.CountDay(today)
            this.countedDay := today
            if (!CfgRead(SettingFile, "SupportReminder", "FirstDay"))
                CfgWrite(today, SettingFile, "SupportReminder", "FirstDay")
            testMode := this.TestMode
            if (!testMode && (background || this.updateRestart || RmtDataReportSession.SkipStartup
                || MainSoftData.IsReload || RmtCmdIsTakeover(A_Args) || !this.Due(days, this.LastShownDay(), today)))
                return
            reminder := SupportReminder()
            reminder.testRun := testMode
            reminder.WhenVisible()
        } catch as e {
            RMTLogUi("支持我们", e.Message, RMT_LV_WARN)
            return
        }
    }

    testRun := false
    firstLetter := false
    lastDay := ""
    includeStart := false

    ; 提醒周期看实际展示日期，提交范围只看已展示的有效快照。
    StartBoundary(now) {
        previous := CfgRead(SettingFile, "SupportReminder", "ShownUTC")
        if (!IsTime(previous))
            previous := CfgRead(SettingFile, "SupportReminder", "LastUTC")
        ; 旧版在断网时也可能写入截止时间，此时从本版起点重新取数。
        failed := CfgRead(SettingFile, "SupportReminder", "LastHistory") == "unavailable"
        this.includeStart := this.testRun || failed || !IsTime(previous) || previous > now
        if (!this.includeStart)
            return previous
        pending := CfgRead(SettingFile, "SupportReminder", "PendingStart")
        return !this.testRun && IsTime(pending) && pending <= now ? pending : RMT_VERSION_START_UTC
    }

    Greeting(days, previousDays) {
        if (days <= 3)
            return GetLang("很高兴与你相遇！")
        ; 提醒可能错过当天，只庆祝最近跨过的一个节点。
        for milestone in [730, 365, 100, 30, 7] {
            if (days < milestone || previousDays >= milestone)
                continue
            switch milestone {
                case 7: return GetLang("很高兴，我们已经相伴一周了！")
                case 30: return GetLang("不知不觉，RMT 已经陪伴你一个月了！")
                case 100: return GetLang("我们已经相伴 100 天了，感谢有你！")
                case 365: return GetLang("一周年快乐！感谢这一年来的陪伴。")
                case 730: return GetLang("两年了，很高兴你依然在使用 RMT。")
            }
        }
        return Format(GetLang("很高兴，RMT 已经陪伴你 {1} 天了！"), days)
    }

    ; 只在用户回到主界面且停止操作后显示。等待网络期间可能切到游戏，开窗前再次检查。
    CanShow() {
        global MyWorkPool
        if (this.testRun)
            return IsObject(MyMainWin.ui) && MyMainWin.ui.wpfHwnd && !MyMainWin.closed
        if (MyMainWin.closed || !IsObject(MyMainWin.ui) || !(hwnd := MyMainWin.ui.wpfHwnd)
            || !WinActive("ahk_id " hwnd) || DllCall("user32\IsIconic", "Ptr", hwnd)
            || A_TimeIdle < 2000 || RI_isActive || RecordCountdownGui != "" || MySoftData.MacroRunningCount)
            return false
        if (IsSet(MyWorkPool) && IsObject(MyWorkPool) && (MyWorkPool.usePool.Count || MyWorkPool.taskQueue.queue.Length))
            return false
        editor := MainSoftData.MacroEditGui
        if (MyMacroGui.DebugItemID || MyMacroGui._debugDriving
            || (IsObject(editor) && (editor.DebugItemID || editor._debugDriving)))
            return false
        cloaked := 0
        try DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
        return !cloaked
    }

    WhenVisible(since := "", history := "") {
        try {
            if (MyMainWin.closed)
                return
            if (!IsObject(history) && this.CanShow()) {
                ; 等待空闲期间可能已跨日或显示过提醒，确认仍应弹窗后再读缓存、访问远端仓库。
                today := SubStr(A_Now, 1, 8)
                this.lastDay := SupportReminder.LastShownDay()
                if (!this.testRun && !SupportReminder.Due(SupportReminder.CountDay(today), this.lastDay, today))
                    return
                this.firstLetter := this.testRun || !this.lastDay
                now := A_NowUTC
                since := this.StartBoundary(now)
                if (MainSoftData.IsDataReport) {
                    this.BeginHistory(since, now)
                    return
                }
                history := Map()
            }
            if (!IsObject(history) || !this.CanShow()) {
                SetTimer(ObjBindMethod(this, "WhenVisible", since, history), -1000)
                return
            }
            today := SubStr(A_Now, 1, 8)
            if (!this.testRun && this.lastDay != SupportReminder.LastShownDay())
                return
            if (!MainSoftData.IsDataReport)
                history := Map()
            else if (!this.testRun && (history.Get("count", -1) == 0 || (!this.firstLetter && !history.Has("count"))))
                return
            this.signature := this.HistorySignature(history)
            if (!this.testRun && history.Has("count") && this.signature == CfgRead(SettingFile, "SupportReminder", "LastHistory"))
                return
            this.Show(SupportReminder.CountDay(today), since, today, history)
        } catch as e
            RMTLogUi("支持我们", e.Message, RMT_LV_WARN)
    }

    ; 只比较完整的提交集合，忽略查询时间、排序、语言和缓存状态。
    HistorySignature(history) {
        if !history.Has("count")
            return "unavailable"
        if (!history["count"])
            return "empty"
        ids := ""
        for row in history["rows"]
            ids .= row["sha"] "`n"
        ids := Sort(ids, "C")
        size := 32, digest := Buffer(size)
        if !DllCall("crypt32\CryptHashCertificate2", "WStr", "SHA256", "UInt", 0, "Ptr", 0,
            "Ptr", StrPtr(ids), "UInt", StrLen(ids) * 2, "Ptr", digest, "UInt*", &size)
            throw OSError()
        key := ""
        loop size
            key .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
        return key
    }

    LocalDate(stamp) {
        ticks := (DateDiff(stamp, "19700101000000", "Seconds") + 11644473600) * 10000000
        return SubStr(ProcessInfo.LocalTime(ticks), 1, 10)
    }

    ; EditorDisplay 已扣除任务栏并转换为 DIP，Win7/8 使用系统 DPI。
    static WindowSize(display) {
        return {w: Max(1, Min(640, Floor(display.WorkWidth - 16))),
            maxH: Max(1, Floor(display.WorkHeight - 16))}
    }

    Show(days, since, today, history) {
        owner := MyMainWin.ui.wpfHwnd
        size := SupportReminder.WindowSize(XAMLHost.EditorDisplay(owner))
        compact := size.w < 390 * XAMLHost.GetUiScale()
        inset := compact ? 10 : 24
        title := GetLang("给 RMT 用户的一封信")
        fs := XAMLHost.FontSize()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(fs)
        main.Rows("30", "*", "Auto")
        XAMLHost.AddTitleBar(main, title, "30", "BtnClosePanel", "", RmtPaths.Image("Soft\rabbit.ico"))
        body := main.Add("ScrollViewer").Name("LetterScroll").Grid_Row(1).VerticalScrollBarVisibility("Auto")
            .HorizontalScrollBarVisibility("Disabled").Padding(inset ",12," inset ",0").Add("StackPanel")
        stats := body.Add("Grid").Margin("0,0,0,4")
        if (compact)
            stats.Rows("Auto", "Auto")
        else
            stats.Cols("*", "Auto")
        previousDays := CfgRead(SettingFile, "SupportReminder", "LastShownDays", 0)
        stats.Add("TextBlock").Text(this.Greeting(days, previousDays))
            .FontSize(fs + 3).FontWeight("Bold").TextWrapping("Wrap").Foreground("{DynamicResource TextMain}")
        if (MySoftData.MacroTotalCount >= 100)
            stats.Add("TextBlock").Grid_Row(compact ? 1 : 0).Grid_Column(compact ? 0 : 1).Text(FormatIntegerWithCommas(MySoftData.MacroTotalCount))
                .ToolTip(GetLang("宏执行次数")).Margin("16,0,0,0").VerticalAlignment("Center")
                .TextAlignment("Right").Foreground("{DynamicResource TextSub}")

        if (this.firstLetter) {
            paragraphs := [GetLang("感谢你一直以来的陪伴与信任。"),
                GetLang("在你使用 RMT 的这些日子里，我们也一直在修复问题、完善功能，希望每一次更新都能让你的操作更加轻松、顺手。"),
                GetLang("RMT 的持续开发和维护离不开大家的支持。如果它曾为你节省时间、带来便利，欢迎请我们喝一杯咖啡，帮助我们继续完善它。"),
                GetLang("当然，分享给朋友、反馈问题、为项目点亮一颗 Star，也都是对我们很大的鼓励。")]
        } else {
            elapsed := this.lastDay ? DateDiff(today, this.lastDay, "Days") : 0
            paragraphs := []
            if (elapsed > 0)
                paragraphs.Push(Format(GetLang("距上次给你写信，已经过去了 {1} 天。"), elapsed))
            paragraphs.Push(GetLang("我们还在修复问题、打磨功能，希望 RMT 越来越顺手。感谢你的每一份支持与陪伴。"))
        }
        for paragraph in paragraphs
            body.Add("TextBlock").Text(paragraph).TextWrapping("Wrap").Margin("0,10,0,0").Foreground("{DynamicResource TextMain}")
        body.Add("TextBlock").Text(GetLang("RMT 始终免费，所有功能均可正常使用，支持完全自愿。"))
            .TextWrapping("Wrap").Margin("0,10,0,0").FontWeight("Bold").Foreground("{DynamicResource TextMain}")
        if (this.firstLetter)
            body.Add("TextBlock").Text(GetLang("感谢你的每一份陪伴。")).TextWrapping("Wrap").Margin("0,10,0,0").Foreground("{DynamicResource TextMain}")
        body.Add("TextBlock").Text(GetLang("—— RMT 开发团队")).TextAlignment("Right")
            .TextWrapping("Wrap").Margin("0,10,0,0").Foreground("{DynamicResource TextMain}")
        showHistory := MainSoftData.IsDataReport && history.Get("count", -1) != 0
        rows := showHistory ? this.VisibleCommits(history.Get("rows", [])) : []
        if (showHistory) {
            preview := this.Preview(rows)
            this.AddHistoryCard(body, history, compact, rows, preview)
        }
        ; 底部按钮独立居中，极窄时等比缩小。
        fit := main.Add("Viewbox").Grid_Row(2).Stretch("Uniform").StretchDirection("DownOnly").Margin("8,10")
            .HorizontalAlignment("Center").VerticalAlignment("Center")
        btn := fit.Add("Button").Name("Support").Content(GetLang("支持我们")).MinWidth(100).Height(32)
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
        btn.InjectResources(XamlFluentPrimaryButtonStyle())
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        tmp := StrReplace(tmp, 'Width="%Width%" Height="%Height%"', 'Title="' EscapeXamlXml(title) '" Width="' size.w '" SizeToContent="Height" MaxHeight="' size.maxH '"')
        tmp := StrReplace(tmp, 'WindowStartupLocation="CenterScreen"', 'WindowStartupLocation="CenterOwner"')
        tmp := StrReplace(tmp, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' EscapeXamlXml(MainSoftData.FontType) '"')
        xaml := StrReplace(StrReplace(tmp, "%resources%", ""), "%app%", main.ToString())
        ; 等待网络或生成界面时可能切换到其他窗口，开窗前再确认。
        if (!this.CanShow()) {
            SetTimer(ObjBindMethod(this, "WhenVisible", since, history), -1000)
            return
        }
        ui := XAMLHost(xaml, "", 0)
        ui.OnEvent("Window", "LoadedHwnd", (*) => XamlWin.OnLoadTheme(ui))
        ui.OnEvent("BtnClosePanel", "Click", (*) => ui.Update("Window", "Close", ""))
        if (showHistory)
            ui.OnEvent("ViewCommits", "Click", (*) => Run(this.HistoryLink(history)))
        if (rows.Length)
            ui.OnEvent("MoreCommits", "Expanded", (*) => this.ShowCommits(ui, rows))
        ui.OnEvent("Window", "PreviewKeyDown:Escape", (*) => ui.Update("Window", "Close", ""))
        ui.OnEvent("Support", "Click", (*) => this.OpenSupport(ui))
        if (!XamlWin.Open(ui, "", owner, 15000)) {
            try ui.Update("Window", "Close", "")
            throw Error("支持提醒窗口未就绪")
        }
        ; 按收起状态确定初始高度，展开长列表时只滚动正文，底部按钮保持可见。
        if (rows.Length) {
            if (preview.Length)
                try this.FitPreview(ui, preview.Length)
            ui.Update("Window", "SizeToContent", "Manual")
        }
        if (!this.testRun)
            this.RecordShown(history, days, today, since)
        try XamlWin.NudgeIfOff(ui, owner, 2)
    }

    ; 小屏或长标题换行时，从末尾收起预览，为展开入口留出空间。完整列表不受影响。
    FitPreview(ui, count) {
        fields := ["LetterScroll>ScrollableHeight"]
        loop count
            fields.Push("PreviewRow" A_Index ">ActualHeight")
        sizes := ui.Query(fields*)
        overflow := Float(sizes[fields[1]])
        changes := []
        while (overflow > 0 && count > 0) {
            overflow -= Float(sizes[fields[count + 1]])
            changes.Push({ControlName: "PreviewRow" count, PropertyName: "Visibility", Value: "Collapsed"})
            count--
        }
        if (changes.Length)
            ui.BatchUpdate(changes)
    }

    RecordShown(history, days, today, since) {
        if history.Has("until")
            CfgWrite(history.Get("checkedUntil", history["until"]), SettingFile, "SupportReminder", "ShownUTC")
        else if (this.includeStart)
            CfgWrite(since, SettingFile, "SupportReminder", "PendingStart")
        CfgWrite(days, SettingFile, "SupportReminder", "LastShownDays")
        CfgWrite(today, SettingFile, "SupportReminder", "LastDay")
        if history.Has("until")
            CfgWrite(this.signature, SettingFile, "SupportReminder", "LastHistory")
        ; 展示成功即持久化，不依赖退出或延迟写入。
        Cfg_FlushFile(SettingFile)
    }

    ; 新数据和旧缓存使用相同的展示规则，提交总数仍按原始记录统计。
    VisibleCommits(rows) {
        visible := []
        for row in rows {
            if !RegExMatch(Trim(row["title"]), "i)^(merge\s+(?:pull request|branch|branches|remote-tracking branch|tag|commit)\b|合并(?:远端|分支|拉取请求)|合併(?:遠端|分支|拉取請求))")
                visible.Push(row)
        }
        return visible
    }

    Preview(rows) {
        highlights := [], other := [], seen := Map()
        for row in rows {
            title := Trim(row["title"])
            if (RegExMatch(title, "i)^(merge\b|(?:ci|build|chore|test|release|style|refactor)(?:\([^)]*\))?!?:|自动(构建|打包|发布)|切换开发版本|(?:更新|调整|提升|升级|修改)版本(?:号|至|为)|bump\b|(?:RMT)?v?\d+(?:\.\d+)+(?:F\d+)?$)")
                || RegExMatch(title, "i)^(同步|刷新|重建|生成|更新)(离线帮助|版本清单|更新日志|签名清单|语言包|打包脚本)"))
                continue
            text := RegExReplace(title, "\s*\(#\d+\)$")
            text := RegExReplace(text, "i)^(feat|fix|perf|docs)(?:\([^)]*\))?!?:\s*")
            kind := ""
            if RegExMatch(title, "i)^(feat\b|新增|添加|增加|加入|支持|支援)")
                kind := GetLang("新增")
            else if RegExMatch(title, "i)^(fix\b|修复|修復|修正|解决|解決)")
                kind := GetLang("修复")
            else if RegExMatch(title, "i)^(perf\b|优化|優化|改进|改善|完善|简化)")
                kind := GetLang("优化")
            else if RegExMatch(text, "新增|新支持|新支援")
                kind := GetLang("新增")
            else if RegExMatch(text, "修复|修復|修正")
                kind := GetLang("修复")
            else if RegExMatch(text, "优化|優化|改进|改善")
                kind := GetLang("优化")
            text := Trim(RegExReplace(text, "^(新增|修复|修復|优化|優化)[：: ]*"))
            if (text == "" || seen.Has(text))
                continue
            seen[text] := true
            if (kind != "")
                highlights.Push({kind: kind, title: text})
            else if (other.Length < SupportReminder.previewCount)
                other.Push({kind: GetLang("更新"), title: text})
            if (highlights.Length == SupportReminder.previewCount)
                break
        }
        for item in other {
            if (highlights.Length == SupportReminder.previewCount)
                break
            highlights.Push(item)
        }
        return highlights
    }

    HistoryLink(history) {
        root := history.Get("source", "") == "GitCode" ? "https://gitcode.com/ruomengtu/RMT" : "https://github.com/zclucas/RMT"
        return root (history.Has("base") ? "/compare/" history["base"] "..." history["head"] : "/commits/Dev/")
    }

    AddHistoryCard(body, history, compact, rows, preview) {
        source := history.Get("source", "GitHub")
        card := body
        if history.Has("until") {
            range := history.Has("base") ? history["base"] " → " history["head"]
                : this.LocalDate(history["since"]) " - " this.LocalDate(history["until"])
            card := body.Add("Border").Background("{DynamicResource InputBg}").CornerRadius("7").Padding("14,12")
                .Margin("0,16,0,0").Add("StackPanel")
            heading := card.Add("Grid")
            if (compact)
                heading.Rows("Auto", "Auto")
            else
                heading.Cols("*", "Auto")
            summary := heading.Add("StackPanel")
            summary.Add("TextBlock").Text(range).Foreground("{DynamicResource TextSub}").TextWrapping("Wrap")
            summary.Add("TextBlock").Name("Summary").Text(Format(GetLang("RMT 在 {1} 上有 {2} 次提交"), source, history["count"]))
                .TextWrapping("Wrap").FontWeight("Bold").FontSize(XAMLHost.FontSize(2)).Foreground("{DynamicResource TextLink}")
            if (history.Get("contributors", 0) > 0)
                heading.Add("TextBlock").Grid_Row(compact ? 1 : 0).Grid_Column(compact ? 0 : 1)
                    .Text(Format(GetLang("{1} 位开发者参与"), history["contributors"]))
                    .VerticalAlignment("Center").Margin(compact ? "0,4,0,0" : "12,0,0,0").TextWrapping("Wrap").MaxWidth(170).HorizontalAlignment("Left").Foreground("{DynamicResource TextMain}")
            for index, item in preview {
                entry := card.Add("Border").Name("PreviewRow" index).Padding("0,8,0,0").Add("Grid")
                entry.Cols("Auto", "*")
                entry.Add("TextBlock").Text(item.kind).FontWeight("Bold").Foreground("{DynamicResource TextLink}")
                entry.Add("TextBlock").Grid_Column(1).Margin("10,0,0,0").Text(item.title)
                    .TextWrapping("Wrap").Foreground("{DynamicResource InputText}")
            }
            if (rows.Length) {
                more := card.Add("Expander").Name("MoreCommits").Header(GetLang("查看全部提交记录")).Margin("0,10,0,0")
                    .IsExpanded("False").Foreground("{DynamicResource TextLink}")
                more.Add("TextBlock").Name("HistoryRest").TextWrapping("Wrap").Foreground("{DynamicResource InputText}")
            }
        }

        link := card.Add("Button").Name("ViewCommits").HorizontalAlignment("Left").Margin("0,10,0,0")
            .Padding(0).MinWidth(0).MinHeight(0).Cursor("Hand").ToolTip(this.HistoryLink(history))
        link.Add("Button.Template").Add("ControlTemplate").TargetType("Button").Add("ContentPresenter")
        link.Add("TextBlock").Text(Format(GetLang("查看 {1} 提交记录"), source)).TextDecorations("Underline").Foreground("{DynamicResource TextLink}")
    }

    historyLoaded := false

    ; 首次展开时一次填充，收起后再次展开复用已有内容。
    ShowCommits(ui, rows) {
        if (this.historyLoaded)
            return
        text := "", day := ""
        for row in rows {
            date := this.LocalDate(row["stamp"])
            if (date != day)
                text .= (day == "" ? "" : "`n`n") date
            day := date
            text .= "`n•  " row["title"]
        }
        ui.Update("HistoryRest", "Text", text)
        this.historyLoaded := true
    }

    OpenSupport(ui) {
        ui.Update("Window", "Close", "")
        MainSoftData.TabCtrl.Value := GetTableIndexByID("Reward")
    }

    ; 两个助手并行分页，分别处理限流、缓存和失败，主窗口只轮询退出信号。
    BeginHistory(since, now) {
        this.since := since
        this.jobs := []
        this.best := Map()
        command := A_IsCompiled ? '"' RmtPaths.App("Thread\Update.exe") '"'
            : '"' RmtPaths.Interpreter '" /ErrorStdOut "' RmtPaths.App("Thread\Update.ahk") '"'
        ; 10 秒网络预算外仅留助手启动、缓存和退出的余量。
        this.deadline := DllCall("GetTickCount64", "UInt64") + 13000
        SupportReminder.pending := this
        static cleanup := ObjBindMethod(SupportReminder, "CancelHistory")
        OnExit(cleanup)
        for source in ["GitHub", "GitCode"] {
            if (!MainSoftData.IsDataReport)
                break
            try {
                id := ProcessExist() "-" A_TickCount "-" Random(100000, 999999) A_Index
                path := RmtPaths.Cache("Support-" id ".json")
                key := source == "GitHub" ? "RetryUTC" : "GitCodeRetryUTC"
                retry := CfgRead(SettingFile, "SupportReminder", key)
                Run(command ' --support-history ' id ' ' since ' ' now ' "' RMT_VERSION '" ' Integer(this.includeStart)
                    . ' ' (IsTime(retry) ? retry : 0) ' ' source, RmtPaths.Root, "Hide", &pid)
                handle := DllCall("OpenProcess", "UInt", 0x100001, "Int", false, "UInt", pid, "Ptr")
                if (!handle && !FileExist(path))
                    throw OSError()
                this.jobs.Push({handle: handle, path: path, key: key, source: source})
            } catch as e
                RMTLogNetwork("支持我们", source " " e.Message, RMT_LV_WARN)
        }
        this.poll := ObjBindMethod(this, "PollHistory")
        SetTimer(this.poll, -100)
    }

    static CancelHistory(*) {
        if IsObject(this.pending)
            this.pending.EndHistory()
    }

    CloseJob(job) {
        if (job.handle) {
            if (DllCall("WaitForSingleObject", "Ptr", job.handle, "UInt", 0) == 258)
                DllCall("TerminateProcess", "Ptr", job.handle, "UInt", 1)
            DllCall("CloseHandle", "Ptr", job.handle)
            job.handle := 0
        }
        try FileDelete(job.path)
    }

    EndHistory() {
        SupportReminder.pending := ""
        if this.HasOwnProp("poll") {
            SetTimer(this.poll, 0)
            this.DeleteProp("poll")
        }
        for job in this.jobs
            this.CloseJob(job)
        this.jobs := []
    }

    ; 两个镜像不能相加。近期提交优先于正式版回顾，再按最新提交时间和数量择优。
    PreferHistory(candidate, current) {
        if !candidate.Has("count")
            return false
        if !current.Has("count")
            return true
        if (!candidate["count"] || !current["count"])
            return candidate["count"] > current["count"]
        if (candidate.Has("base") != current.Has("base"))
            return !candidate.Has("base")
        ; 同一提交在镜像列表中的作者时间和提交时间可能不同，先按 SHA 确认是否已经同步。
        sameLatest := candidate["latestSha"] == current["latestSha"]
        if (!sameLatest && candidate["latest"] != current["latest"])
            return candidate["latest"] > current["latest"]
        if (candidate["count"] != current["count"])
            return candidate["count"] > current["count"]
        return candidate["source"] == "GitHub"
    }

    PollHistory() {
        if (MyMainWin.closed || !MainSoftData.IsDataReport) {
            this.EndHistory()
            if (!MyMainWin.closed)
                this.WhenVisible(this.since, Map())
            return
        }
        count := this.jobs.Length
        loop count {
            index := count + 1 - A_Index
            job := this.jobs[index]
            waiting := job.handle && DllCall("WaitForSingleObject", "Ptr", job.handle, "UInt", 0) == 258
            if (waiting && DllCall("GetTickCount64", "UInt64") < this.deadline)
                continue
            try {
                if (waiting)
                    throw Error(job.source " 请求超时")
                result := JSON.parse(FileRead(job.path, "UTF-8"))
                if (result["warning"] != "")
                    RMTLogUi("支持我们", result["warning"], RMT_LV_WARN)
                if (result["error"] != "") {
                    RMTLogNetwork("支持我们", result["error"], RMT_LV_WARN)
                    CfgWrite(result["retry"], SettingFile, "SupportReminder", job.key)
                }
                if this.PreferHistory(result["history"], this.best)
                    this.best := result["history"]
            } catch as e {
                RMTLogNetwork("支持我们", e.Message, RMT_LV_WARN)
                CfgWrite(DateAdd(A_NowUTC, 10, "Minutes"), SettingFile, "SupportReminder", job.key)
            } finally {
                this.CloseJob(job)
                this.jobs.RemoveAt(index)
            }
        }
        if (this.jobs.Length) {
            SetTimer(this.poll, -100)
            return
        }
        this.EndHistory()
        this.WhenVisible(this.since, this.best)
    }
}
