#Requires AutoHotkey v2.0

class RmtNotifications {
    static entries := []
    static unread := 0
    static instance := ""
    static limit := 200

    static Add(message, level := "info", notice := 0, read := false) {
        message := Trim(String(message))
        if (message == "")
            return
        this.entries.Push({message: message, level: level, time: FormatTime(, "HH:mm:ss"), read: read, notice: notice})
        if (!read)
            this.unread++
        if !read && !notice && (level == "warn" || level == "warning" || level == "error")
            PetHost.Signal("Alert1")
        if (this.entries.Length > this.limit) {
            removed := this.entries.RemoveAt(1)
            if (!removed.read)
                this.unread--
        }
    }

    static MarkRead() {
        for entry in this.entries {
            if (!entry.read && entry.notice)
                RmtEventFeed.Save(entry.notice.id, "read")
            entry.read := true
        }
        this.unread := 0
    }

    static Clear() {
        for entry in this.entries
            if (entry.notice)
                RmtEventFeed.Save(entry.notice.id, "cleared")
        this.entries := []
        this.unread := 0
    }

    static Text() {
        text := ""
        loop this.entries.Length {
            entry := this.entries[this.entries.Length - A_Index + 1]
            text .= (A_Index > 1 ? "`r`n`r`n" : "") this.EntryText(entry)
        }
        return text
    }

    static EntryText(entry) {
        level := entry.level
        if (level == "warn" || level == "warning")
            level := GetLang("警告")
        else if (level == "error")
            level := GetLang("错误")
        else if (level == "info")
            level := GetLang("信息")
        else if (level == "success")
            level := GetLang("成功")
        return entry.time "  [" level "]  " entry.message
    }

    static Open() {
        if (IsObject(this.instance) && IsObject(this.instance.ui)) {
            WinActivate("ahk_id " this.instance.ui.wpfHwnd)
            return
        }
        this.instance := RmtNotificationWindow()
        this.instance.Show()
    }
}

class RmtEventFeed {
    static origin := "https://rmt.ruomengtu.com"
    static received := Map()
    static queue := []
    static popup := ObjBindMethod(RmtEventFeed, "ShowNext")
    static busy := false
    static timer := ObjBindMethod(RmtEventFeed, "Check")

    static Online() => MainSoftData.HasProp("IsDataReport") && MainSoftData.IsDataReport

    static Start() {
        if (!this.busy)
            SetTimer(this.timer, this.Online() ? -1500 : 0)
    }

    static Check(*) {
        if (this.busy || !this.Online())
            return
        this.busy := true
        delay := 300000
        try {
            req := ComObject("WinHttp.WinHttpRequest.5.1")
            req.SetTimeouts(4000, 4000, 4000, 6000)
            req.Open("GET", this.origin "/notifications", true)
            req.Option[6] := false
            req.Send()
            deadline := A_TickCount + 15000
            while (!req.WaitForResponse(0)) {
                if (!this.Online() || A_TickCount >= deadline) {
                    req.Abort()
                    return
                }
                Sleep(100)
            }
            if (!this.Online() || req.Status != 200)
                return
            data := JSON.parse(req.ResponseText)
            delay := Max(1000, Min(900000, Integer(data["nextCheckMs"])))
            for row in data["notifications"]
                this.Receive(row)
        } catch {
            ; 本轮未获取到活动时保留已有通知，按原计划继续轮询。
            return
        } finally {
            this.busy := false
            if (this.Online())
                SetTimer(this.timer, -delay)
        }
    }

    static Save(id, state) {
        try IniWrite(state, RmtPaths.Cache("EventNotifications.ini"), "Events", id)
        catch as err
            RMTLogNetwork("通知", err.Message, RMT_LV_WARN)
    }

    static Receive(row) {
        id := row["id"], path := row["path"]
        if (!RegExMatch(id, "^[a-z0-9_-]{1,64}\z") || this.received.Has(id)
            || !RegExMatch(path, "^/events/[a-z0-9_-]+/\z"))
            return
        title := Trim(row["title"]), summary := Trim(row["summary"])
        if (!title || !summary || StrLen(title) > 48 || StrLen(summary) > 120 || RegExMatch(title summary, "[\x00-\x1f]"))
            return
        state := IniRead(RmtPaths.Cache("EventNotifications.ini"), "Events", id, "")
        this.received[id] := true
        if (state == "cleared")
            return
        linkText := Trim(row.Get("linkText", ""))
        if (linkText == "" || StrLen(linkText) > 20 || RegExMatch(linkText, "[\x00-\x1f]"))
            linkText := GetLang("打开")
        notice := {id: id, title: title, summary: summary, linkText: linkText, url: this.origin path, links: []}
        targets := Map("home", "https://rmt.ruomengtu.com/", "forum", "https://forum.ruomengtu.com/",
            "supporters", "https://rmt.ruomengtu.com/supporters/")
        for link in row.Get("links", []) {
            if (notice.links.Length >= 3)
                break
            if (!(link is Map) || !targets.Has(link.Get("target", "")))
                continue
            label := Trim(link.Get("label", ""))
            if (label != "" && StrLen(label) <= 12 && !RegExMatch(label, "[\x00-\x1f]"))
                notice.links.Push({label: label, url: targets[link["target"]]})
        }
        message := title "`n" summary "`n" notice.linkText
        RmtNotifications.Add(message, "info", notice, state == "read")
        if (state == "") {
            this.Save(id, "shown")
            this.queue.Push(notice)
            this.ShowNext()
        }
    }

    ; 共用一个气泡位置，多条活动依次展示。已查看或清除的条目不再弹出。
    static ShowNext(*) {
        if (!this.queue.Length)
            return
        if (!IsObject(Toast._pending) && !IsObject(Toast._inst)) {
            notice := this.queue.RemoveAt(1)
            for entry in RmtNotifications.entries {
                if (entry.notice == notice && !entry.read) {
                    Toast._ShowTyped(entry.message, "info", 12000, true, 0, notice)
                    PetHost.Signal("Alert3")
                    break
                }
            }
        }
        if (this.queue.Length)
            SetTimer(this.popup, -500)
    }

    static Open(notice, *) {
        try Run(notice.url)
        catch as err
            RMTLogNetwork("通知", err.Message, RMT_LV_WARN)
    }
}

class RmtNotificationWindow {
    __New() {
        this.ui := ""
        this.signature := ""
        this.timer := ObjBindMethod(this, "Refresh")
    }

    Show() {
        title := GetLang("通知")
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows("30", "*", "48")
        XAMLHost.AddTitleBar(main, title, "30")
        main.Add("TextBox").Name("NotificationItems").Grid_Row(1).Margin("12,10,12,0")
            .Style("{StaticResource RmtMultiLineTextBox}").IsReadOnly("True").AcceptsReturn("True")
            .TextWrapping("Wrap").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .Background("{DynamicResource ControlBg}").Foreground("{DynamicResource TextMain}").BorderThickness("0")
        buttons := main.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Right").Margin("0,0,12,0")
        buttons.Add("Button").Name("BtnClearNotifications").Content(GetLang("清除通知")).Padding("10,4").Margin("0,0,8,0")
        buttons.Add("Button").Name("BtnCloseNotifications").Content(GetLang("关闭")).Padding("10,4")
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()))
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(title) '" Width="560" Height="460"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, "%resources%", "")
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnClosing"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClose"))
        this.ui.OnEvent("BtnCloseNotifications", "Click", ObjBindMethod(this, "OnClose"))
        this.ui.OnEvent("BtnClearNotifications", "Click", ObjBindMethod(this, "OnClear"))
        if (!XamlWin.Open(this.ui)) {
            this.ui := ""
            RmtNotifications.instance := ""
            return
        }
        this.Refresh()
        SetTimer(this.timer, 500)
    }

    Refresh(*) {
        if (!IsObject(this.ui))
            return
        entries := RmtNotifications.entries
        text := RmtNotifications.Text()
        signature := entries.Length "|" text
        if (signature == this.signature)
            return
        this.ui.Update("NotificationItems", "Text", entries.Length ? text : GetLang("暂无通知"))
        RmtNotifications.MarkRead()
        this.signature := signature
    }

    OnClear(*) {
        RmtNotifications.Clear()
        this.signature := ""
        this.Refresh()
    }

    OnClose(*) {
        if (IsObject(this.ui))
            this.ui.Update("Window", "Close", "")
    }

    OnClosing(*) {
        SetTimer(this.timer, 0)
        this.ui := ""
        RmtNotifications.instance := ""
    }
}
