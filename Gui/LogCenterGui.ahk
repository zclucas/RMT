#Requires AutoHotkey v2.0

; 按日期浏览系统、业务与监视器日志，中文级别筛选，自动更新文件尾部。

class LogCenterGui {
    static instances := Map()
    static _opening := false

    __New() {
        this.ui := ""
        this.closed := true
        this._date := FormatTime(, "yyyy-MM-dd")
        this._today := this._date
        this._dates := []
        this._dateSignature := ""
        this._dateCheckTick := 0
        this._syncDates := false
        this._signature := ""
        this._levelFilter := ""         ; 空=全部；debug/info/warn/error
        this._filterCurrent := ""
        this._filterTail := ""
        this._shown := ""
        this._maxChars := 60000         ; 界面只留最近一段，整文件（可达数 MB）会堵死 WPF 和主线程
        this._busy := false
        this._pendingFull := false
        this._ready := false
        this._timerCb := ""
        this._loadCb := ""
        this._kickCb := ""
    }

    static ShowGui() {
        if (LogCenterGui._opening)
            return
        key := "main"
        oldInst := LogCenterGui.instances.Get(key, 0)
        if (IsObject(oldInst) && !oldInst.closed && IsObject(oldInst.ui))
            return

        LogCenterGui._opening := true
        try {
            try XAMLHost.EnsureDaemonHealthy()
            inst := LogCenterGui()
            inst._BuildAndShow()
            if (!inst.closed)
                LogCenterGui.instances[key] := inst
        } finally {
            LogCenterGui._opening := false
        }
    }

    LogDir() {
        return CMDLogAppDir() "\Log"
    }

    _Sources() {
        dir := CMDLogResolveDir(MainSoftData.CMDLogFilePath)
        return [
            {dir: this.LogDir() "\System", legacy: this.LogDir() "\System.log", level: ""},
            {dir: this.LogDir() "\Business", legacy: this.LogDir() "\Business.log", level: ""},
            {dir: dir, legacy: CMDLogLegacyFile(MainSoftData.CMDLogFilePath), level: "monitor"}
        ]
    }

    _FindDates() {
        dates := Map(FormatTime(, "yyyy-MM-dd"), true)
        legacy := false
        for source in this._Sources() {
            loop files source.dir "\*.log", "F" {
                if (RegExMatch(A_LoopFileName, "^(\d{4}-\d{2}-\d{2})\.log$", &date))
                    dates[date[1]] := true
            }
            if (FileExist(source.legacy) || FileExist(source.legacy ".old"))
                legacy := true
        }
        list := ""
        for date in dates
            list .= date "`n"
        result := StrSplit(Trim(Sort(list, "R"), "`n"), "`n")
        if (legacy)
            result.Push("legacy")
        return result
    }

    _RefreshDates() {
        today := FormatTime(, "yyyy-MM-dd")
        if (today != this._today) {
            if (this._date == this._today)
                this._date := today
            this._today := today
        }
        dates := this._FindDates()
        signature := ""
        for date in dates
            signature .= date "|"
        signature .= this._date
        if (signature == this._dateSignature)
            return
        this._dateSignature := signature
        this._dates := dates
        selected := 0
        updates := [{ControlName: "CmbDate", PropertyName: "ClearItems", Value: ""}]
        for i, date in dates {
            updates.Push({ControlName: "CmbDate", PropertyName: "AddItem", Value: date == "legacy" ? GetLang("旧版日志") : date})
            if (date == this._date)
                selected := i - 1
        }
        this._syncDates := true
        try {
            this._date := dates[selected + 1]
            updates.Push({ControlName: "CmbDate", PropertyName: "SelectedIndex", Value: String(selected)})
            this.ui.BatchUpdate(updates)
        } finally this._syncDates := false
    }

    _CurrentPaths() {
        paths := []
        seen := Map()
        for source in this._Sources() {
            candidates := this._date == "legacy" ? [source.legacy ".old", source.legacy] : [source.dir "\" this._date ".log"]
            for path in candidates {
                if (!seen.Has(StrLower(path))) {
                    paths.Push({path: path, level: this._date == "legacy" ? source.level : ""})
                    seen[StrLower(path)] := true
                }
            }
        }
        return paths
    }

    _BuildAndShow() {
        this.closed := false
        title := GetLang("日志中心")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        ; === 主体 ===
        body := main.Add("Grid").Grid_Row(1).Margin("10,6,10,10")
        body.Rows("Auto", "*")
        body.Cols("*", "Auto", "Auto")

        ; 顶栏：日期、中文级别、清空与导出。
        topBar := body.Add("StackPanel").Grid_Row(0).Grid_ColumnSpan(3).Orientation("Horizontal").VerticalAlignment("Center").Margin("0,0,0,6")
        topBar.Add("TextBlock").Text(GetLang("日期：")).VerticalAlignment("Center").Margin("0,0,4,0").Foreground("{DynamicResource TextSub}")
        topBar.Add("ComboBox").Name("CmbDate").Width(138).Height(28).MinHeight(28).VerticalContentAlignment("Center")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Margin("0,0,12,0")
        topBar.Add("TextBlock").Text(GetLang("级别：")).VerticalAlignment("Center").Margin("0,0,4,0").Foreground("{DynamicResource TextSub}")
        lvCombo := topBar.Add("ComboBox").Name("CmbLevel").Width(150).Height(28).MinHeight(28).VerticalContentAlignment("Center").Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").VerticalAlignment("Center").Margin("0,0,12,0")
        for label in ["全部", "调试", "信息", "警告", "错误", "宏监视器", "宏监视器置顶"]
            lvCombo.Add("ComboBoxItem").Content(GetLang(label))
        lvCombo.SelectedIndex("0")

        btnClear := topBar.Add("Button").Name("BtnClear").Content(GetLang("清空")).Height(28).MinHeight(28).Padding("14,0").Margin("0,4,8,4")
        btnExport := topBar.Add("Button").Name("BtnExport").Content(GetLang("导出")).Height(28).MinHeight(28).Padding("14,0").Margin("0,4,0,4")

        ; 日志内容区
        ; 外层 Border 提供背景/边框；内层 ScrollViewer 管理滚动，滚动条固定在外层 ScrollViewer 底部/右侧
        ; （即文本框控件区域的边缘，属于控件本身、不随内容滚动）；内层 TextBox 仅承载文本、禁用内部滚动
        contentBdr := body.Add("Border").Grid_Row(1).Grid_ColumnSpan(3)
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        contentSv := contentBdr.Add("ScrollViewer").Name("LogScroll").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Auto")
        this._content := contentSv.Add("TextBox").Name("LogCon")
            .AcceptsReturn("True").TextWrapping("NoWrap").IsReadOnly("True")
            .VerticalContentAlignment("Top").HorizontalAlignment("Left").VerticalAlignment("Top")
            .FontFamily("Consolas").FontSize("11")
            .Background("Transparent").Foreground("{DynamicResource InputText}")
            .BorderThickness("0").Padding("4,4,4,4")
            .ScrollViewer_VerticalScrollBarVisibility("Disabled")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", 0)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '" Width="760" Height="480"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCloseClick"))
        this.ui.OnEvent("CmbDate", "SelectionChanged", ObjBindMethod(this, "OnDateChanged"))
        this.ui.OnEvent("CmbLevel", "SelectionChanged", ObjBindMethod(this, "OnLevelChanged"))
        this.ui.OnEvent("BtnClear", "Click", ObjBindMethod(this, "OnClear"))
        this.ui.OnEvent("BtnExport", "Click", ObjBindMethod(this, "OnExport"))

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)) || this.closed) {
            this.closed := true
            return
        }

        ; 先让窗口能点，再异步读日志尾部。同步灌入整文件时 SendMessage 会把主线程和日志窗口一起卡住
        this._RefreshDates()
        this._ready := true
        this._loadCb := ObjBindMethod(this, "_InitialLoad")
        SetTimer(this._loadCb, -50)
        this._notifyCb := ObjBindMethod(this, "_OnLogWritten")
        RMTLogSetNotify(this._notifyCb)
    }

    _InitialLoad() {
        if (this.closed || !IsObject(this.ui))
            return
        this._Reload(true)
        if (this.closed || this._timerCb)
            return
        this._timerCb := ObjBindMethod(this, "_PollTick")
        SetTimer(this._timerCb, 800)
    }

    ; 写入通知只做合并：连续日志不逐条读文件、不逐条刷新界面
    _OnLogWritten() {
        if (this.closed || !IsObject(this.ui) || this._kickCb)
            return
        this._kickCb := ObjBindMethod(this, "_KickRefresh")
        SetTimer(this._kickCb, -200)
    }

    _KickRefresh() {
        this._kickCb := ""
        if (this.closed || !IsObject(this.ui))
            return
        this._FlushPendingLogs()
        this._Reload(false)
    }

    ; ============ 事件 ============

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
        Critical "On"
        this.ui := ""
        this.closed := true
        if (LogCenterGui.instances.Get("main", 0) == this)
            LogCenterGui.instances.Delete("main")
        if (this.HasOwnProp("_notifyCb") && this._notifyCb) {
            RMTLogClearNotify(this._notifyCb)
            this._notifyCb := ""
        }
        if (this._loadCb)
            SetTimer(this._loadCb, 0)
        if (this._timerCb)
            SetTimer(this._timerCb, 0)
        if (this._kickCb)
            SetTimer(this._kickCb, 0)
        this._loadCb := ""
        this._timerCb := ""
        this._kickCb := ""
    }

    OnCloseClick(state, ctrl, event) {
        try this.ui.Update("Window", "Close", "")
    }

    OnDateChanged(state, ctrl, event) {
        if (!this._ready || this._syncDates || this.closed || !IsObject(this.ui))
            return
        idx := this.ui.Query("CmbDate>SelectedIndex")
        if (!IsNumber(idx) || idx < 0 || idx >= this._dates.Length)
            return
        date := this._dates[Integer(idx) + 1]
        if (date == this._date)
            return
        this._date := date
        this._Reload(true)
    }

    OnLevelChanged(state, ctrl, event) {
        if (!this._ready || this.closed || !IsObject(this.ui))
            return
        idxRaw := this.ui.Query("CmbLevel>SelectedIndex")
        idx := IsNumber(idxRaw) ? Integer(idxRaw) : 0
        idx := Min(6, Max(0, idx))
        filter := idx <= 0 ? "" : ["debug", "info", "warn", "error", "monitor", "pinned"][idx]
        if (filter == this._levelFilter)
            return
        this._levelFilter := filter
        this._Reload(true)
    }

    OnClear(state, ctrl, event) {
        ; 清空所选日期的日志文件（确认后）。
        result := RmtDialog.Confirm(GetLang("确定清空所选日期的全部日志文件？"), GetLang("日志中心"))
        if (!result)
            return
        this._FlushPendingLogs()
        for item in this._CurrentPaths() {
            try FileDelete(item.path)
        }
        this._signature := ""
        this._shown := ""
        this._Reload(true)
    }

    OnExport(state, ctrl, event) {
        txt := this._shown
        if (txt == "")
            return
        defName := this._date == "legacy" ? "Legacy.log" : this._date ".log"
        savePath := FileSelect("S16", defName, GetLang("导出日志"), "日志文件 (*.log)")
        if (savePath == "")
            return
        for item in this._CurrentPaths() {
            if (ResolvePathNoDotDot(savePath) = ResolvePathNoDotDot(item.path)) {
                Toast.Warning(GetLang("请选择不同于当前日志的导出文件"))
                return
            }
        }
        try {
            output := FileOpen(savePath, "w", "UTF-8")
            try output.Write(txt)
            finally output.Close()
            Toast.Success(GetLang("已导出"))
        } catch as e {
            Toast.Error(e.Message)
        }
    }

    ; ============ 加载 ============

    _PollTick() {
        if (this.closed || !IsObject(this.ui))
            return
        if (!this._dateCheckTick || A_TickCount - this._dateCheckTick >= 5000) {
            this._dateCheckTick := A_TickCount
            this._RefreshDates()
        }
        this._Reload(false)
    }

    _FlushPendingLogs() {
        try FlushRMTLogAsync()
        if (IsSet(MyCMDTipGui) && IsObject(MyCMDTipGui))
            try MyCMDTipGui._FlushLog()
    }

    ; 仅在文件改变时读取各来源的有限尾部，合并后最多显示 _maxChars 个字符。
    _Reload(full := false) {
        if (this.closed || !IsObject(this.ui))
            return
        if (this._busy) {
            if (full)
                this._pendingFull := true
            return
        }
        this._busy := true
        this._pendingFull := false
        try {
            paths := this._CurrentPaths()
            signature := this._date "|" this._levelFilter
            for item in paths {
                if (FileExist(item.path))
                    signature .= "|" item.path ":" FileGetSize(item.path) ":" FileGetTime(item.path)
            }
            if (!full && signature == this._signature)
                return
            this._signature := signature
            chunks := []
            for item in paths {
                if (!FileExist(item.path))
                    continue
                text := this._ReadTail(item.path, &pos)
                if (item.level == "monitor") {
                    ts := FormatTime(FileGetTime(item.path), "yyyy-MM-dd HH:mm:ss")
                    text := "[宏监视器] [0] [" ts "] [monitor] " text "`n"
                }
                chunks.Push(this._Filter(text))
            }
            text := this._TrimShown(this._Merge(chunks))
            if (full || text != this._shown) {
                this._shown := text
                this.ui.Update("LogCon", "Text", text)
                try this.ui.Update("LogScroll", "ScrollToEnd", "")
            }
        } catch {
        } finally {
            this._busy := false
            if (this._pendingFull && !this.closed && IsObject(this.ui))
                this._Reload(true)
        }
    }

    _ReadTail(path, &pos) {
        pos := 0
        f := ""
        try f := FileOpen(path, "r-wd", "UTF-8")
        catch
            return ""
        if (!IsObject(f))
            return ""
        try {
            size := f.Length
            budget := this._maxChars * 4
            if (size > budget) {
                f.Pos := size - budget
                try f.ReadLine()
            }
            text := f.Read()
            pos := f.Pos
            return text
        } finally {
            f.Close()
        }
    }

    ; 按日志头时间合并多个来源，续行/堆栈始终跟随所属记录。
    _Merge(chunks) {
        entries := Map()
        keys := ""
        sequence := 0
        for chunk in chunks {
            key := ""
            for line in StrSplit(chunk, "`n", "`r") {
                if (line == "" && key == "")
                    continue
                isHeader := RegExMatch(line, RMTLogHeaderPattern(), &header)
                if (isHeader || key == "") {
                    sequence++
                    key := (isHeader ? header[1] : "0000-00-00 00:00:00") "|" Format("{:08}", sequence)
                    keys .= key "`n"
                    entries[key] := ""
                }
                entries[key] .= line "`n"
            }
        }
        merged := ""
        for key in StrSplit(Trim(Sort(keys), "`n"), "`n") {
            if (entries.Has(key))
                merged .= entries[key]
        }
        return merged
    }

    _TrimShown(text) {
        if (StrLen(text) <= this._maxChars)
            return text
        text := SubStr(text, -this._maxChars)
        nl := InStr(text, "`n")
        if (nl)
            text := SubStr(text, nl + 1)
        return GetLang("仅显示最近日志") "`n" text
    }

    _Filter(content, reset := true) {
        if (reset) {
            this._filterCurrent := ""
            this._filterTail := ""
        }
        if (this._levelFilter == "")
            return content
        ; 只识别真正的日志头；匹配该条的级别后，保留所有续行和堆栈。
        ; 轮询可能读到尚未写完的一行，等下次补齐再解析。
        lines := StrSplit(this._filterTail content, "`n", "`r")
        this._filterTail := lines.Length ? lines.Pop() : ""
        filtered := ""
        VarSetStrCapacity(&filtered, StrLen(content))
        for line in lines {
            if (RegExMatch(line, RMTLogHeaderPattern(), &header))
                this._filterCurrent := header[2]
            if (this._filterCurrent == this._levelFilter)
                filtered .= line "`n"
        }
        return filtered
    }
}
