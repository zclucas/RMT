#Requires AutoHotkey v2.0

; 统一日志中心：按「通道 + 级别」浏览软件的全部日志，自动更新文件尾部，可清空或导出。
; 路径、通道、文件命名一律来自 LogUtil（RMTLogChannelPath / RMTLogDir），这里不拼任何路径。

class LogCenterGui {
    static instances := Map()
    static _opening := false

    __New() {
        this.ui := ""
        this.closed := true
        this._signature := ""
        this._levelFilter := "info"     ; 显示该级别及以上；默认看信息以上（调试太吵）
        this._channelFilter := ""       ; 空=全部通道
        this._filterTail := ""
        this._fileTails := Map()        ; 通道 key → 该文件上次留下的半行
        this._shown := ""
        ; 按行分页：打开只读最后 N 行（日志工具都这么做），点「加载更多」往前加一页。
        ; 一次把 10 MB 全灌进 WPF 文本框会直接卡死。
        this._maxLines := 800
        this._linesStep := 800
        this._linesCap := 8000          ; 上限：再多文本框也扛不住
        this._loadingMore := false
        this._userScrolled := false     ; 用户下拉查看更早日志后不再自动回到顶部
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

    ; 当前要读的日志文件：全部通道，或选中的那一个。
    _CurrentPaths() {
        paths := []
        for def in RMTLogChannelDefs() {
            if (this._channelFilter != "" && this._channelFilter != def.key)
                continue
            paths.Push({path: RMTLogChannelPath(def.key), key: def.key})
        }
        return paths
    }

    _BuildAndShow() {
        this.closed := false
        title := GetLang("日志中心")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("10,6,10,10")
        body.Rows("Auto", "*")
        body.Cols("*", "Auto", "Auto")

        ; 顶栏分两行：通道单选 + 级别按钮（与设置页同一套外观），右侧放清空与导出。
        toolBar := body.Add("Grid").Grid_Row(0).Grid_ColumnSpan(3).Margin("0,0,0,6")
        toolBar.Cols("*", "Auto")

        filters := toolBar.Add("StackPanel").Orientation("Vertical").VerticalAlignment("Center").Margin("0,0,10,0")
        chRow := filters.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center").Margin("0,0,0,6")

        ; 通道：横向单选（全部通道 + 每个通道）
        CmdEditorForm.Label(chRow, "通道").VerticalAlignment("Center").Margin("0,0,6,0").Foreground("{DynamicResource TextSub}")
        chKeys := [""]
        chChoices := [GetLang("全部通道")]
        for def in RMTLogChannelDefs() {
            chKeys.Push(def.key)
            chChoices.Push(GetLang(def.label))
        }
        for i, text in chChoices {
            chRow.Add("RadioButton").Name("Ch" (i - 1)).Content(text).GroupName("LogChannelFilter")
                .Style("{StaticResource LogRadio}").IsChecked(i == 1 ? "True" : "False")
                .Margin("0,0,16,0").VerticalAlignment("Center")
        }

        ; 级别沿用一般日志工具的习惯：选中的级别**及其以上**都显示。
        ; 选「警告」= 看警告和错误；选「调试」= 全都看。没有单独的「全部」档。
        lvRow := filters.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        CmdEditorForm.Label(lvRow, "级别").VerticalAlignment("Center").Margin("0,0,6,0").Foreground("{DynamicResource TextSub}")
        lvChoices := [GetLang("调试"), GetLang("信息"), GetLang("警告"), GetLang("错误")]
        for i, text in lvChoices {
            ; 默认选中「信息」（索引 1）
            lvRow.Add("RadioButton").Name("Lv" (i - 1)).Content(text).GroupName("LogLevelFilter")
                .Style("{StaticResource LogLevelBtn}").IsChecked(i == 2 ? "True" : "False")
                .VerticalAlignment("Center")
        }

        btnRow := toolBar.Add("StackPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center")
        fluentBtn := XamlFluentButtonStyle()
        for spec in [["BtnOpenDir", "打开目录", "0,0,8,0"], ["BtnClear", "清空", "0,0,8,0"], ["BtnExport", "导出", ""]] {
            b := btnRow.Add("Button").Name(spec[1]).Content(GetLang(spec[2])).Height(28).MinHeight(28).Padding("14,0")
                .Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
                .BorderBrush("{DynamicResource EditStroke}").BorderThickness("1").Cursor("Hand")
            if (spec[3] != "")
                b.Margin(spec[3])
            b.InjectResources(fluentBtn)
        }

        ; 内容区：外层 Border 提供背景/边框，内层 ScrollViewer 管滚动，TextBox 只承载文本。
        contentBdr := body.Add("Border").Grid_Row(1).Grid_ColumnSpan(3)
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        contentSv := contentBdr.Add("ScrollViewer").Name("LogScroll").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Auto")
        contentSv.Add("TextBox").Name("LogCon")
            .AcceptsReturn("True").TextWrapping("NoWrap").IsReadOnly("True")
            .VerticalContentAlignment("Top").HorizontalAlignment("Left").VerticalAlignment("Top")
            .FontFamily("Consolas").FontSize("11")
            .Background("Transparent").Foreground("{DynamicResource InputText}")
            .BorderThickness("0").Padding("4,4,4,4")
            .ScrollViewer_VerticalScrollBarVisibility("Disabled")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", 0)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '" Width="928" Height="480"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', LogCenterFilterStyles())

        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCloseClick"))
        for idx, key in chKeys
            this.ui.OnEvent("Ch" (idx - 1), "Click", ObjBindMethod(this, "OnChannelClick", key))
        Loop lvChoices.Length
            this.ui.OnEvent("Lv" (A_Index - 1), "Click", ObjBindMethod(this, "OnLevelClick", A_Index - 1))
        ; 滚到底自动往前加载一页（日志工具的常见做法）
        this.ui.Track("LogScroll>VerticalOffset")
        this.ui.Track("LogScroll>ScrollableHeight")
        this.ui.Track("LogScroll>ViewportHeight")
        this.ui.OnEvent("LogScroll", "ScrollChanged", ObjBindMethod(this, "OnScrollChanged")).Limit(60)
        this.ui.OnEvent("BtnOpenDir", "Click", ObjBindMethod(this, "OnOpenDir"))
        this.ui.OnEvent("BtnClear", "Click", ObjBindMethod(this, "OnClear"))
        this.ui.OnEvent("BtnExport", "Click", ObjBindMethod(this, "OnExport"))

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)) || this.closed) {
            this.closed := true
            return
        }

        ; 先让窗口能点，再异步读日志尾部。同步灌入整文件时 SendMessage 会把主线程和日志窗口一起卡住
        this._PaintLevelButtons(1)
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
        ; 关窗前把缓冲写下去：用户可能是看完就走，别让这几条留在内存里
        try FlushRMTLogAsync()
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

    OnChannelClick(ch, state := "", ctrl := "", event := "") {
        if (!this._ready || this.closed || !IsObject(this.ui))
            return
        if (ch == this._channelFilter)
            return
        this._channelFilter := ch
        this._userScrolled := false
        this._Reload(true)
    }

    OnLevelClick(idx, state := "", ctrl := "", event := "") {
        if (!this._ready || this.closed || !IsObject(this.ui))
            return
        idx := Min(3, Max(0, Integer(idx)))
        filter := ["debug", "info", "warn", "error"][idx + 1]
        if (filter == this._levelFilter)
            return
        this._levelFilter := filter
        this._userScrolled := false
        this._PaintLevelButtons(idx)
        this._Reload(true)
    }

    ; 级别按钮涂色：选中的最深，它右侧（级别更高、也会显示）的浅色，左侧未选中样式。
    ; 与设置页「日志」页的规则一致：右侧发亮 = 这些级别同样会出现在列表里。
    _PaintLevelButtons(levelIdx) {
        if (!IsObject(this.ui))
            return
        updates := []
        Loop 4 {
            pos := A_Index - 1
            name := "Lv" pos
            if (pos == levelIdx) {
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource ActionText}"})
            } else if (pos > levelIdx) {
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource FoldHeaderBg}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource Accent}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource TextMain}"})
            } else {
                updates.Push({ControlName: name, PropertyName: "Background", Value: "{DynamicResource InputBg}"})
                updates.Push({ControlName: name, PropertyName: "BorderBrush", Value: "{DynamicResource ControlBorder}"})
                updates.Push({ControlName: name, PropertyName: "Foreground", Value: "{DynamicResource TextSub}"})
            }
        }
        try this.ui.BatchUpdate(updates)
    }

    ; 滚到底部时自动多加载一页。逆序显示（最新在上）时，
    ; 「更早的日志」在下方，所以触底 = 想看更早的内容。
    OnScrollChanged(state := "", ctrl := "", event := "") {
        if (this.closed || !IsObject(this.ui) || !this._ready)
            return
        if (this._maxLines >= this._linesCap || this._loadingMore)
            return
        offset := 0.0
        scrollable := 0.0
        viewport := 0.0
        if (IsObject(state)) {
            if (state.Has("LogScroll>VerticalOffset"))
                offset := Float(state["LogScroll>VerticalOffset"])
            if (state.Has("LogScroll>ScrollableHeight"))
                scrollable := Float(state["LogScroll>ScrollableHeight"])
            if (state.Has("LogScroll>ViewportHeight"))
                viewport := Float(state["LogScroll>ViewportHeight"])
        }
        if (scrollable <= 0)
            return
        ; 用户已经往下翻看更早的日志：后续刷新不要把他拉回顶部
        if (offset > 8)
            this._userScrolled := true
        ; 离底部不足 40 像素就补一页
        if (offset + viewport < scrollable - 40)
            return
        this._loadingMore := true
        try {
            this._maxLines := Min(this._linesCap, this._maxLines + this._linesStep)
            this._signature := ""       ; 强制重读
            this._Reload(true)
        } finally {
            this._loadingMore := false
        }
    }

    ; 打开日志目录：找不到就现建一个，避免资源管理器弹"位置不可用"
    OnOpenDir(state, ctrl, event) {
        dir := RMTLogDir()
        if (!DirExist(dir)) {
            try DirCreate(dir)
        }
        if (!DirExist(dir)) {
            Toast.Warning(GetLang("日志目录不存在"))
            return
        }
        try Run('explorer.exe "' dir '"')
    }

    OnClear(state, ctrl, event) {
        scope := this._channelFilter == "" ? GetLang("全部通道") : GetLang(RMTLogChannelDef(this._channelFilter).label)
        if (!RmtDialog.Confirm(Format(GetLang("确定清空「{}」的日志文件？"), scope), GetLang("日志中心")))
            return
        this._FlushPendingLogs()
        for item in this._CurrentPaths() {
            RMTLogDropChannel(item.key)
            ; 文件没了，上次留下的半行也必须清掉，否则会拼进清空后的新内容
            if (this._fileTails.Has(item.key))
                this._fileTails.Delete(item.key)
        }
        this._signature := ""
        this._shown := ""
        this._Reload(true)
    }

    OnExport(state, ctrl, event) {
        ; 导出的是磁盘上的完整日志，不是界面上截断过的那一段
        this._FlushPendingLogs()
        paths := this._CurrentPaths()
        hasAny := false
        for item in paths {
            if FileExist(item.path) {
                hasAny := true
                break
            }
        }
        if (!hasAny) {
            Toast.Warning(GetLang("没有日志可导出"))
            return
        }
        defName := this._channelFilter == "" ? "RMT-Log.log" : RMTLogChannelDef(this._channelFilter).file ".log"
        savePath := FileSelect("S16", defName, GetLang("导出日志"), "日志文件 (*.log)")
        if (savePath == "")
            return
        for item in paths {
            if (RmtPaths.Clean(savePath) = RmtPaths.Clean(item.path)) {
                Toast.Warning(GetLang("请选择不同于当前日志的导出文件"))
                return
            }
        }
        try {
            output := FileOpen(savePath, "w", "UTF-8")
            try {
                for item in paths {
                    if !FileExist(item.path)
                        continue
                    ; 多通道导出时用一行分隔，避免内容直接串在一起
                    if (paths.Length > 1)
                        output.Write("===== " item.key " =====" "`n")
                    output.Write(FileRead(item.path, "UTF-8"))
                }
            } finally output.Close()
            Toast.Success(GetLang("已导出"))
        } catch as e {
            Toast.Error(e.Message)
        }
    }

    ; ============ 加载 ============

    _PollTick() {
        if (this.closed || !IsObject(this.ui))
            return
        this._Reload(false)
    }

    _FlushPendingLogs() {
        try FlushRMTLogAsync()
        if (IsSet(MyCMDTipGui) && IsObject(MyCMDTipGui))
            try MyCMDTipGui._FlushLog()
    }

    ; 仅在文件改变时读取各通道最后 _maxLines 行，合并后同样按行截断。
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
            signature := this._channelFilter "|" this._levelFilter
            for item in paths {
                if (FileExist(item.path))
                    signature .= "|" item.path ":" FileGetSize(item.path) ":" FileGetTime(item.path)
            }
            if (!full && signature == this._signature)
                return
            this._signature := signature
            chunks := []
            for item in paths {
                if (!FileExist(item.path)) {
                    ; 文件不在（被清空或还没生成）：对应残留半行也要丢掉
                    if (this._fileTails.Has(item.key))
                        this._fileTails.Delete(item.key)
                    continue
                }
                ; 每个通道各自的重读状态：跨通道共用会把上一个文件的残行拼进来
                tail := this._fileTails.Has(item.key) ? this._fileTails[item.key] : ""
                text := this._ReadLastLines(item.path, this._maxLines)
                filtered := this._Filter(text, tail)
                this._fileTails[item.key] := this._filterTail
                chunks.Push(filtered)
            }
            text := this._TrimLines(this._Merge(chunks))
            if (full || text != this._shown) {
                this._shown := text
                this.ui.Update("LogCon", "Text", text)
                ; 逆序显示，最新内容在顶部：切换到顶部而不是末尾。
                ; 但用户正在往下翻看更早日志时不要把视图拉走。
                if (!this._userScrolled)
                    try this.ui.Update("LogScroll", "ScrollToTop", "")
            }
        } catch as e {
            try RMTLogDiag("日志中心", "刷新日志视图失败: " e.Message)
        } finally {
            this._busy := false
            if (this._pendingFull && !this.closed && IsObject(this.ui))
                this._Reload(true)
        }
    }

    ; 读取文件最后 maxLines 行。
    ;
    ; 做法：以字节为单位定位起点——从文件尾部每次回退一块，统计块内换行数，
    ; 凑够 maxLines 就停；然后从算出的字节偏移读到最后。这样 10 MB 文件也只读几十 KB。
    ; 注意不要混用 File.Read(n)（参数是字符数）和字节偏移，否则 UTF-8 汉字会被截断。
    _ReadLastLines(path, maxLines) {
        f := ""
        try f := FileOpen(path, "r-wd", "UTF-8")
        catch
            return ""
        if (!IsObject(f))
            return ""
        try {
            size := f.Length
            if (size <= 0)
                return ""
            ; 先粗扫：按 64 KB 回退，累计换行数
            blockSize := 64 * 1024
            pos := size
            newlines := 0
            dataStart := 0
            while (pos > 0 && newlines < maxLines) {
                readSize := Min(blockSize, pos)
                pos -= readSize
                f.Pos := pos
                buf := f.Read(readSize)
                newlines += this._CountNewlines(buf)
                dataStart := pos
            }
            ; dataStart 处可能从半行开始，读到最后再去掉首行残缺
            f.Pos := dataStart
            text := f.Read()
            if (dataStart > 0) {
                nl := InStr(text, "`n")
                if (nl)
                    text := SubStr(text, nl + 1)
            }
            return text
        } finally {
            f.Close()
        }
    }

    _CountNewlines(text) {
        n := 0
        p := 0
        while (p := InStr(text, "`n", , p + 1))
            n++
        return n
    }

    ; 按日志头时间合并多个来源，续行/堆栈始终跟随所属记录。
    _Merge(chunks) {
        entries := Map()
        keys := ""
        sequence := 0
        for chunk in chunks {
            key := ""
            ; 先剥掉末尾换行再按行拆：留着的话 StrSplit 会多出一个空元素，
            ; 它会被拼进上一条记录，显示时每两条之间就多出一个空行。
            text := RTrim(chunk, "`r`n")
            if (text == "")
                continue
            for line in StrSplit(text, "`n", "`r") {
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
        ; 逆序输出：最新的记录在最上面。按记录块整体倒排，
        ; 续行/堆栈始终跟在它所属的那条记录后面。
        keyList := StrSplit(Trim(Sort(keys, "R"), "`n"), "`n")
        merged := ""
        for key in keyList {
            if (entries.Has(key))
                merged .= entries[key]
        }
        return merged
    }

    ; 逆序显示：内容已经是「新 → 旧」，截断时保留最前面（最新）的 N 行，
    ; 并在末尾提示下方还能继续加载。
    _TrimLines(text) {
        if (text == "")
            return ""
        lines := StrSplit(RTrim(text, "`n"), "`n", "`r")
        if (lines.Length <= this._maxLines)
            return text
        out := ""
        loop this._maxLines
            out .= lines[A_Index] "`n"
        return out Format(GetLang("↑ 上方为最新 · 下拉可加载更早的日志（已显示 {1} 行）"), this._maxLines) "`n"
    }

    ; content: 本次读到的内容；tail: 上次留下的半行（每个通道各自保存）
    ; 结束时把本次末尾的半行写回 this._filterTail，由调用方存回该通道。
    _Filter(content, tail := "") {
        ; 「调试」等于不过滤，直接原样返回，省掉整轮正则
        if (this._levelFilter == "" || this._levelFilter == "debug") {
            this._filterTail := ""
            return content
        }
        minLevel := RMTLogLevelRank(this._levelFilter)
        ; content 以换行结尾时最后一个是空串，不是"半行"，不该留到下次
        combined := tail content
        endsWithNewline := SubStr(combined, -1) == "`n"
        lines := StrSplit(combined, "`n", "`r")
        if (endsWithNewline) {
            this._filterTail := ""
            if (lines.Length && lines[lines.Length] == "")
                lines.Pop()
        } else {
            ; 真正的半行：留到下次和续读内容拼起来再判断
            this._filterTail := lines.Length ? lines.Pop() : ""
        }
        filtered := ""
        VarSetStrCapacity(&filtered, StrLen(content))
        ; 首行若不带头（是从上次截断处接上的），级别未知，不显示
        showCurrent := false
        for line in lines {
            if (RegExMatch(line, RMTLogHeaderPattern(), &header))
                showCurrent := RMTLogLevelRank(header[2]) >= minLevel
            if (showCurrent)
                filtered .= line "`n"
        }
        return filtered
    }
}

; 日志中心的筛选控件样式：
;   LogLevelBtn —— 与设置页「日志」页同一套外观（圆角按钮）
;   LogRadio    —— 通道用简单圆圈单选
LogCenterFilterStyles() {
    ; 选中/浅色/未选中三态都由代码涂（见 _PaintLevelButtons），
    ; 因为"选中项右侧也会显示"这件事单选控件自身表达不了。
    style := '<Style x:Key="LogLevelBtn" TargetType="RadioButton">'
        . '<Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12"/>'
        . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
        . '<Setter Property="Background" Value="{DynamicResource InputBg}"/>'
        . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
        . '<Setter Property="Width" Value="58"/><Setter Property="Height" Value="30"/>'
        . '<Setter Property="Margin" Value="0,0,6,0"/>'
        . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">'
        . '<Border x:Name="Bd" CornerRadius="{DynamicResource CardRadius}" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">'
        . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>'
        . '</Border>'
        . '<ControlTemplate.Triggers>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    style .= '<Style x:Key="LogRadio" TargetType="RadioButton">'
        . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="FontSize" Value="12"/>'
        . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">'
        . '<StackPanel Orientation="Horizontal" Background="Transparent">'
        . '<Grid Width="16" Height="16" VerticalAlignment="Center" Margin="0,0,6,0">'
        . '<Ellipse x:Name="Ring" Fill="{DynamicResource InputBg}" Stroke="{DynamicResource InputStroke}" StrokeThickness="1"/>'
        . '<Ellipse x:Name="Dot" Width="8" Height="8" Fill="{DynamicResource Accent}" Visibility="Collapsed"/>'
        . '</Grid>'
        . '<ContentPresenter VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>'
        . '</StackPanel>'
        . '<ControlTemplate.Triggers>'
        . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource Accent}"/><Setter TargetName="Dot" Property="Visibility" Value="Visible"/></Trigger>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource Accent}"/></Trigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    return style
}
