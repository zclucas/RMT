#Requires AutoHotkey v2.0
#Include ..\Main\Util\VideoCatalog.ahk

class Classroom {
    static catalog := 0
    static busy := false
    static status := ""
    static lastManual := ""

    static Current() {
        if IsObject(this.catalog)
            return this.catalog
        this.lastManual := ""
        current := VideoCatalog()
        try {
            if A_IsCompiled {
                path := RmtPaths.Cache("VideoCatalog.builtin.json")
                FileInstall("Common\VideoCatalog.json", path, true)
            } else
                path := RmtPaths.App("Common\VideoCatalog.json")
            current := VideoCatalog.Read(path)
        } catch as err {
            RMTLogNetwork("若梦课堂", err.Message, RMT_LV_WARN)
        }
        cache := RmtPaths.Cache("VideoCatalog.json")
        if FileExist(cache) {
            try {
                downloaded := VideoCatalog.Read(cache)
                this.lastManual := FileGetTime(cache, "M")
                if (downloaded.revision >= current.revision)
                    current := downloaded
            } catch as err
                RMTLogNetwork("若梦课堂", err.Message, RMT_LV_WARN)
        }
        return this.catalog := current
    }

    static Bind(ui, topic) {
        ui.classroomTopic := topic
        ui.OnEvent("BtnCmdVideo", "Click", ObjBindMethod(this, "OpenTopic", topic))
        this.Refresh(ui)
    }

    static Refresh(ui) {
        videos := this.Current().primary.Get(ui.classroomTopic, [])
        count := videos.Length
        tip := !count ? GetLang("暂无介绍视频") : count == 1 ? videos[1].title : Format(GetLang("查看相关视频（{1}）"), count)
        ui.Update("BtnCmdVideo", "ToolTip", tip)
        ui.Update("BtnCmdVideo", "Opacity", count ? "1" : "0.38")
        ui.Update("BtnCmdVideo", "IsEnabled", count ? "True" : "False")
    }

    static OpenTopic(topic, *) {
        videos := this.Current().primary.Get(topic, [])
        if (videos.Length == 1)
            this.Play(videos[1])
        else if (videos.Length > 1)
            ClassroomGui.ShowGui(topic)
    }

    static Play(video) {
        if !VideoCatalog.ValidUrl(video.url)
            return
        try Run(video.url)
        catch {
            Toast.Info(GetLang("无法打开视频。"))
            return
        }
        this.MarkPlayed(video.id)
    }

    ; 外部浏览器不回传播放进度。成功交给浏览器后按永久视频编号记录。
    static MarkPlayed(id) {
        path := RmtPaths.Cache("ClassroomHistory.toml")
        try {
            CfgWrite(1, path, "Played", String(id))
            Cfg_FlushFile(path)
        } catch as err {
            RMTLogConfig("若梦课堂", err.Message, RMT_LV_WARN)
            return
        }
        if IsObject(ClassroomGui.instance)
            ClassroomGui.instance.RefreshPlayed(id)
    }

    static PlayedVisibility(id) {
        return CfgRead(RmtPaths.Cache("ClassroomHistory.toml"), "Played", String(id), 0) ? "Visible" : "Collapsed"
    }

    static Owner() => IsObject(ClassroomGui.instance) ? ClassroomGui.instance.ui.wpfHwnd : 0

    static Update(*) {
        if this.busy || !RmtDownloadManager.ConfirmOnline(this.Owner())
            return
        this.busy := true
        this.status := GetLang("正在更新清单…")
        ClassroomGui.Sync()
        try {
            path := RmtPaths.Cache("VideoCatalog.pending.json")
            if FileExist(path)
                FileDelete(path)
            urls := RmtDownloadUrls(RmtAssetsBaseUrl("Common") "VideoCatalog.json")
            if RmtDownloadManager.Enqueue(GetLang("若梦课堂"), urls, path, 2, 60, ObjBindMethod(this, "Downloaded"), "Common") != ""
                return
            this.status := ""
        } catch as err {
            this.status := GetLang("更新失败。")
            RMTLogNetwork("若梦课堂", err.Message, RMT_LV_WARN)
        }
        this.busy := false
        ClassroomGui.Sync()
    }

    static Downloaded(job) {
        this.busy := false
        if (job.status == "cancelled") {
            this.status := ""
            ClassroomGui.Sync()
            return
        }
        try {
            if (job.status != "completed")
                throw Error(job.status " " job.error)
            next := VideoCatalog.Read(job.targetPath)
            if (next.revision < this.Current().revision)
                throw Error("VideoCatalog outdated revision " next.revision)
            ; 在临时文件上记录本次成功校验的本地时间，替换失败不影响旧时间。
            stamp := A_Now
            FileSetTime(stamp, job.targetPath, "M")
            FileMove(job.targetPath, RmtPaths.Cache("VideoCatalog.json"), true)
            this.lastManual := stamp
            this.catalog := next
            this.status := ""
        } catch as err {
            this.status := GetLang("更新失败。")
            RMTLogNetwork("若梦课堂", err.Message, RMT_LV_WARN)
            ClassroomGui.Sync()
            return
        }
        for _, host in XAMLHost._instances.Clone() {
            if host.HasOwnProp("classroomTopic")
                try this.Refresh(host)
        }
        ClassroomGui.Sync(true)
    }
}

class ClassroomGui {
    static instance := 0
    ui := 0
    topic := 0
    category := 0
    cardCount := 0
    rows := []

    static ShowGui(topic := 0) {
        if IsObject(this.instance) {
            view := this.instance
            view.topic := topic
            view.Reload()
            try WinActivate("ahk_id " view.ui.wpfHwnd)
            return
        }
        view := ClassroomGui()
        view.topic := topic
        view.ui := XamlWin.Create(GetLang("若梦课堂"), view.Content(), 880, 560)
        view.ui.disposeOnClose := true
        view.ui.OnEvent("Window", "Closing", (*) => (ClassroomGui.instance := 0))
        view.ui.OnEvent("ClassUpdate", "Click", ObjBindMethod(Classroom, "Update"))
        view.ui.OnEvent("ClassCategories", "SelectionChanged", ObjBindMethod(view, "Select"))
        loop view.cardCount
            view.ui.OnEvent("Lesson" A_Index, "Click", ObjBindMethod(view, "Play", A_Index))
        this.instance := view
        if !XamlWin.Open(view.ui, ObjBindMethod(view, "Reload"))
            this.instance := 0
    }

    static Sync(reload := false) {
        if IsObject(this.instance) {
            if reload
                this.instance.Reload()
            else
                this.instance.Status()
        }
    }

    Content() {
        body := XAML_Generator("Grid").Margin(16).Rows("Auto", "*")
        bar := body.Add("Grid").Cols("*", "Auto", "Auto")
        bar.Add("TextBlock").Name("ClassHeading").FontWeight("SemiBold").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").TextTrimming("CharacterEllipsis")
        info := bar.Add("StackPanel").Grid_Column(1).Margin("8,0,12,0").VerticalAlignment("Center")
        info.Add("TextBlock").Name("ClassLastManual").FontSize(12).HorizontalAlignment("Right").Foreground("{DynamicResource TextSub}")
        info.Add("TextBlock").Name("ClassStatus").HorizontalAlignment("Right").Foreground("{DynamicResource TextSub}")
        bar.Add("Button").Grid_Column(2).Name("ClassUpdate").Content(GetLang("更新清单")).MinWidth(108).Height(32)
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").InjectResources(XamlFluentPrimaryButtonStyle())
        area := body.Add("Grid").Grid_Row(1).Margin("0,12,0,0").Cols("Auto", "*")
        area.Add("ListBox").Name("ClassCategories").MinWidth(144).MaxWidth(240).Padding(6)
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderBrush("{DynamicResource ControlBorder}")
        pane := area.Add("Grid").Grid_Column(1).Margin("14,0,0,0")
        empty := pane.Add("StackPanel").Name("ClassEmpty").VerticalAlignment("Center").HorizontalAlignment("Center")
        empty.Add("TextBlock").Text(Chr(0xE714)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(36)
            .HorizontalAlignment("Center").Foreground("{DynamicResource TextSub}")
        empty.Add("TextBlock").Text(GetLang("暂无介绍视频")).Margin("0,12,0,0").Foreground("{DynamicResource TextSub}")
        grid := pane.Add("ScrollViewer").Name("LessonScroll").VerticalScrollBarVisibility("Auto")
            .HorizontalScrollBarVisibility("Disabled").Add("UniformGrid").Name("LessonGrid").Columns(2)
        this.cardCount := Classroom.Current().videos.Length
        loop this.cardCount
            this.Card(grid.Add("Button"), A_Index)
        return body
    }

    Card(btn, index) {
        name := "Lesson" index
        btn.Name(name).Margin("4,0,4,10").MinHeight(76).Padding("12,10").Visibility("Collapsed")
            .Background("{DynamicResource ControlBg}").HorizontalContentAlignment("Stretch")
        btn.InjectResources(StrReplace(XamlFluentButtonStyle(false, "", "8"), 'HorizontalAlignment="Center"', 'HorizontalAlignment="Stretch"'))
        card := btn.Add("Grid").Rows("*", "Auto")
        head := card.Add("Grid").Cols("Auto", "*", "Auto").MinHeight(26)
        head.Add("Border").Name(name "Icon").Width(19).Height(19).VerticalAlignment("Center")
        head.Add("TextBlock").Grid_Column(1).Name(name "Title").Margin("8,0").FontWeight("SemiBold")
            .VerticalAlignment("Center").TextWrapping("Wrap").MaxHeight(48).TextTrimming("CharacterEllipsis")
        badge := head.Add("Border").Grid_Column(2).Name(name "Played").Visibility("Collapsed").VerticalAlignment("Center")
            .Padding("7,2").CornerRadius(5).BorderThickness(1).BorderBrush("{DynamicResource SuccessColor}")
            .Background("{DynamicResource SuccessBadgeBg}")
        badge.Add("TextBlock").Text(GetLang("已播放")).Foreground("{DynamicResource SuccessColor}").FontSize(12)
        meta := card.Add("Grid").Grid_Row(1).Margin("0,8,0,0").Cols("*", "Auto")
        meta.Add("TextBlock").Name(name "Duration").ToolTip(GetLang("时长")).FontSize(12).Foreground("{DynamicResource TextSub}")
        meta.Add("TextBlock").Name(name "Published").Grid_Column(1).FontSize(12).Foreground("{DynamicResource TextSub}")
    }

    ; 主题名称可变，按首个主主题取图标。通用视频按分类取图标。
    Icon(video) {
        static topics := Map(
            10001,"鼠标", 10002,"按键", 10003,"搜索", 10004,"变量", 10005,"数组", 10006,"浏览器",
            10007,0xE8F1, 10008,0xE90A, 10009,"条件", 10010,"条件", 10011,"移动", 10012,"变量",
            10013,"目录", 10014,0xE80A, 10015,"逻辑关系", 10016,"URL", 10017,"输入", 10018,"手柄",
            10019,"手柄", 10020,"时间", 10021,"按键检测", 10022,"循环次数", 10023,"运行", 10024,"脚本",
            10025,"提示", 10026,"进程", 10027,"输出", 10028,"表达式", 10029,"移动", 10030,"文本",
            10031,"时间", 10032,0xF2B7, 10033,"宏", 10034,0xE916, 10035,0xE722, 10036,"搜索",
            10037,"检测区域", 10038,"窗口", 10039,"目标窗口", 10040,"窗口", 10041,"控件", 10042,"控件",
            10043,"模型", 20001,"脚本", 20002,"检测来源", 20003,0xE82D)
        static categories := Map(1,0xE895, 2,"指令", 3,0xE946, 4,0xEA80, 5,0xE8F1, 6,0xE714)
        static icons := Map()
        key := topics.Get(video.topic, categories.Get(video.category, 0xE714))
        glyph := Type(key) == "Integer" ? key : RmtFormLabel.GlyphFor(key)
        if !icons.Has(glyph) {
            root := XAML_Generator("Grid").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
                .TextElement_Foreground("{DynamicResource TextLink}")
            RmtFormLabel._AddGlyph(root, glyph, 18)
            icons[glyph] := root.ToStringAndRelease()
        }
        return icons[glyph]
    }

    RefreshPlayed(id) {
        for index, video in this.rows {
            if (video.id == id)
                this.ui.Update("Lesson" index "Played", "Visibility", Classroom.PlayedVisibility(id))
        }
    }

    Status() {
        stamp := Classroom.lastManual
        this.ui.Update("ClassLastManual", "Text", stamp == "" ? GetLang("尚未手动更新")
            : Format(GetLang("上次手动更新 {1}"), FormatTime(stamp, "yyyy-MM-dd HH:mm")))
        this.ui.Update("ClassUpdate", "IsEnabled", Classroom.busy ? "False" : "True")
        this.ui.Update("ClassStatus", "Text", Classroom.status)
        this.ui.Update("ClassStatus", "Visibility", Classroom.status == "" ? "Collapsed" : "Visible")
    }

    Reload() {
        this.Status()
        this.category := 0
        this.filters := [0]
        this.labels := VideoCatalog.DefaultCategories()
        this.labels[0] := GetLang("全部视频")
        this.labels[-1] := GetLang("相关视频")
        data := Classroom.Current()
        this.ui.Update("ClassCategories", "ClearItems", "")
        this.ui.Update("ClassCategories", "AddItem", this.labels[0])
        if this.topic {
            this.filters.Push(-1)
            this.ui.Update("ClassCategories", "AddItem", this.labels[-1])
            this.category := -1
        }
        for cat in data.categories {
            this.filters.Push(cat.id)
            if !this.labels.Has(cat.id)
                this.labels[cat.id] := cat.name
            this.ui.Update("ClassCategories", "AddItem", this.labels[cat.id])
        }
        this.ui.Update("ClassCategories", "SelectedIndex", this.topic ? "1" : "0")
        this.Render()
    }

    Select(*) {
        index := this.ui.Query("ClassCategories>SelectedIndex")
        if !IsInteger(index) || !this.filters.Has(index + 1) || this.category == this.filters[index + 1]
            return
        this.category := this.filters[index + 1]
        this.Render()
    }

    Play(index, *) {
        if this.rows.Has(index)
            Classroom.Play(this.rows[index])
    }

    Render() {
        data := Classroom.Current(), matches := []
        if (this.category == -1) {
            matches := data.primary.Get(this.topic, []).Clone()
            for video in data.related.Get(this.topic, [])
                matches.Push(video)
        } else {
            for video in data.videos {
                if (!this.category || video.category == this.category)
                    matches.Push(video)
            }
        }
        this.ui.Update("ClassHeading", "Text", this.labels[this.category] "  ·  " Format(GetLang("共 {1} 条"), matches.Length))
        previous := this.rows.Length
        this.rows := matches
        ; 清单在线扩充时仅追加新卡片，筛选复用现有按钮和点击事件。
        while (this.cardCount < matches.Length) {
            index := ++this.cardCount
            btn := XAML_Generator("Button").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
                .SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
            this.Card(btn, index)
            this.ui.Update("LessonGrid", "AddXamlItem", btn.ToStringAndRelease())
            this.ui.OnEvent("Lesson" index, "Click", ObjBindMethod(this, "Play", index))
        }
        batch := []
        put(control, prop, value) => batch.Push({ControlName:control, PropertyName:prop, Value:value})
        for index, video in matches {
            name := "Lesson" index
            put(name, "Visibility", "Visible")
            put(name, "ToolTip", video.title)
            put(name "Title", "Text", video.title)
            put(name "Icon", "AddXamlItem", this.Icon(video))
            put(name "Played", "Visibility", Classroom.PlayedVisibility(video.id))
            put(name "Duration", "Text", video.duration)
            put(name "Published", "Text", video.publishedOn)
        }
        loop Max(0, previous - matches.Length)
            put("Lesson" (matches.Length + A_Index), "Visibility", "Collapsed")
        put("ClassEmpty", "Visibility", matches.Length ? "Collapsed" : "Visible")
        put("LessonScroll", "ScrollToTop", "")
        this.ui.BatchUpdate(batch)
    }
}
