#Requires AutoHotkey v2.0

; 只在更新助手的独立进程中运行。主进程负责在线开关、配置写入和日志。
class SupportHistory {
    static cacheHours := 6
    static historyTimeoutMs := 10000
    retry := ""
    failure := ""
    warning := ""

    Run(args) {
        if (args.Length != 8 || !(args[8] == "GitHub" || args[8] == "GitCode") || !RegExMatch(args[2], "^\d+-\d+-\d+$")
            || !IsTime(args[3]) || !IsTime(args[4]) || !IsObject(version := RmtRelease.Version(args[5])))
            return
        RmtPaths.Root := RmtPaths.Parent(RmtPaths.Script())
        this.source := args[8]
        this.gitCode := this.source == "GitCode"
        this.api := this.gitCode ? "https://api.gitcode.com/api/v5/repos/ruomengtu/RMT" : "https://api.github.com/repos/zclucas/RMT"
        this.version := version
        this.includeStart := args[6] == "1"
        this.retry := args[7]
        history := this.LoadHistory(args[3], args[4])
        if history.Has("count") {
            history["source"] := this.source
            latest := 0
            for row in history["rows"] {
                if (row["stamp"] > latest) {
                    latest := row["stamp"]
                    history["latestSha"] := row["sha"]
                }
            }
            history["latest"] := latest
        }
        response := Map("history", history, "error", this.failure, "warning", this.warning, "retry", this.retry)
        FileAppend(JSON.stringify(response, 0), RmtPaths.Cache("Support-" args[2] ".json"), "UTF-8-RAW")
    }

    LoadHistory(since, now) {
        ; 近期提交、标签和版本比较的所有分页共享同一超时预算。
        this.deadline := DllCall("GetTickCount64", "UInt64") + SupportHistory.historyTimeoutMs
        recent := this.LoadRecent(since, now)
        if (recent.Get("count", -1) != 0)
            return recent
        version := this.version
        if (!IsObject(version) || version.preview)
            return recent
        try {
            stable := this.StableHistory(version, now)
            if (stable.Get("count", 0) > 0) {
                ; 版本区间只用于展示，增量查询仍从有效快照的截止时间继续。
                stable["checkedUntil"] := recent["until"]
                return stable
            }
        } catch as e {
            this.HistoryError(e, now)
        }
        return recent
    }

    HistoryError(e, now) {
        this.failure := e.Message
        ; 遵守各平台指定的重试时间，普通网络错误也避免反复请求。
        retry := this.retry
        if (!IsTime(retry) || retry <= now)
            this.retry := DateAdd(now, 10, "Minutes")
    }

    LoadRecent(since, now) {
        path := RmtPaths.Cache(this.gitCode ? "SupportGitCodeCommits.json" : "SupportCommits.json")
        cache := Map()
        try {
            data := JSON.parse(FileRead(path, "UTF-8"))
            if (data is Map && IsTime(data.Get("since", "")) && IsTime(data.Get("until", ""))
                && data["since"] == since && data["until"] >= since && data["until"] <= now
                && data.Get("includeStart", -1) == this.includeStart
                && IsInteger(data.Get("count", "")) && data.Get("rows", 0) is Array && data["rows"].Length == data["count"]) {
                cache := data
                ; 仅复用起点和边界规则相同的快照，不能把上一封信的提交当成新提交。
                if (DateDiff(now, cache["until"], "Seconds") < SupportHistory.cacheHours * 3600)
                    return cache
                if (cache["count"] == 0)
                    cache := Map()
            }
        }
        retry := this.retry
        if (IsTime(retry) && retry > now)
            return cache
        try {
            history := this.Fetch(since, now)
        } catch as e {
            this.HistoryError(e, now)
            return cache
        }
        result := Map("since", since, "until", now, "includeStart", Integer(this.includeStart), "count", history.count, "contributors", history.authors.Count, "rows", history.rows)
        this.SaveHistory(path, result)
        return result
    }

    ; 标签之间的比较独立缓存，避免旧版本记录混入近期提交。
    StableHistory(version, now) {
        path := RmtPaths.Cache(this.gitCode ? "SupportGitCodeStableCommits.json" : "SupportStableCommits.json")
        try {
            saved := JSON.parse(FileRead(path, "UTF-8"))
            if (saved["version"] == version.label && saved["rows"] is Array
                && saved["rows"].Length == saved["count"] && IsTime(saved["until"])
                && RegExMatch(saved["base"], "i)^(?:RMT)?v[0-9.]+$")
                && RegExMatch(saved["head"], "i)^(?:RMT)?v[0-9.]+$")
                && RmtRelease.Compare(RmtRelease.Version(saved["head"]), version) == 0
                && RmtRelease.Compare(RmtRelease.Version(saved["base"]), version) < 0)
                return saved
        }
        retry := this.retry
        if (IsTime(retry) && retry > now)
            return Map()
        api := this.api
        base := "", head := "", previous := ""
        loop {
            tags := this.Request(api "/tags?per_page=100&page=" A_Index, &more)
            if !(tags is Array)
                throw Error(this.source " 标签格式错误")
            for tag in tags {
                name := tag["name"]
                if !RegExMatch(name, "i)^(?:RMT)?v[0-9.]+$")
                    continue
                candidate := RmtRelease.Version(name)
                if !IsObject(candidate)
                    continue
                cmp := RmtRelease.Compare(candidate, version)
                if (cmp == 0)
                    head := name
                else if (cmp < 0 && (!IsObject(previous) || RmtRelease.Compare(candidate, previous) > 0)) {
                    previous := candidate
                    base := name
                }
            }
            if (!more)
                break
        }
        if (base == "" || head == "")
            return Map()

        history := {count: 0, rows: [], seen: Map(), authors: Map()}
        loop {
            data := this.Request(api "/compare/" base "..." head "?per_page=100&page=" A_Index, &more)
            if !(data is Map && data.Get("commits", "") is Array)
                throw Error(this.source " 版本比较格式错误")
            if (A_Index == 1) {
                ; GitCode 比较接口一次返回，缺少总数时拒绝截断的响应。
                if (this.gitCode && data.Get("truncated", false) && !data.Has("total_commits"))
                    throw Error("GitCode 版本比较记录不完整")
                total := this.gitCode ? data.Get("total_commits", data["commits"].Length) : data["total_commits"]
            }
            this.AppendPage(history, data["commits"], "", "")
            if (!more)
                break
        }
        if (history.count != total)
            throw Error(this.source " 版本比较记录不完整")
        if (!total)
            return Map()
        ; GitHub 比较结果从旧到新，GitCode 从新到旧。
        rows := history.rows
        if (!this.gitCode) {
            rows := []
            loop history.count
                rows.Push(history.rows[-A_Index])
        }
        result := Map("version", version.label, "base", base, "head", head, "until", rows[1]["stamp"],
            "count", history.count, "contributors", history.authors.Count, "rows", rows)
        this.SaveHistory(path, result)
        return result
    }

    SaveHistory(path, result) {
        try {
            file := FileOpen(path ".tmp", "w", "UTF-8-RAW")
            try file.Write(JSON.stringify(result, 0))
            finally file.Close()
            FileMove(path ".tmp", path, 1)
        } catch as e
            this.warning := e.Message
    }

    Fetch(since, now) {
        ; 仅按 UTC 日期请求公开记录，精确的启动时间留在本机筛选。
        url := this.api "/commits?sha=Dev&per_page=100&since="
            . FormatTime(since, "yyyy-MM-dd") "T00:00:00Z&until=" FormatTime(now, "yyyy-MM-dd") "T23:59:59Z"
        history := {count: 0, rows: [], seen: Map(), authors: Map()}
        loop {
            page := this.Request(url "&page=" A_Index, &more)
            if !(page is Array)
                throw Error(this.source " 提交记录格式错误")
            this.AppendPage(history, page, since, now)
            if (DllCall("GetTickCount64", "UInt64") >= this.deadline)
                throw Error(this.source " 请求超时")
            if (!more)
                return history
        }
    }

    Request(url, &more) {
        deadline := this.deadline
        remaining := deadline - DllCall("GetTickCount64", "UInt64")
        if (remaining <= 0)
            throw Error(this.source " 请求超时")
        headers := ""
        try {
            try text := this.RequestWinHttp(url, remaining, &headers)
            catch as err {
                ; 部分环境中 WinHTTP 无法初始化安全通道，沿用更新器的系统 curl 和证书校验。
                if (!InStr(err.Message, "0x80072F7D") || RmtReleaseScan.CurlPath() == "")
                    throw err
                remaining := deadline - DllCall("GetTickCount64", "UInt64")
                text := RmtReleaseScan.RequestCurl(url, A_TickCount + remaining, &headers)
            }
        } catch as err {
            if RegExMatch(err.Message, "\bHTTP (403|429)\b") {
                this.retry := DateAdd(A_NowUTC, 5, "Minutes")
                if (RegExMatch(headers, "im)^X-RateLimit-Remaining: *0\s*$")
                    && RegExMatch(headers, "im)^X-RateLimit-Reset: *(\d+)", &reset))
                    this.retry := DateAdd("19700101", Integer(reset[1]) + 1, "Seconds")
                else if RegExMatch(headers, "im)^Retry-After: *(\d+)", &after)
                    this.retry := DateAdd(A_NowUTC, Integer(after[1]), "Seconds")
            }
            throw err
        }
        data := JSON.parse(text)
        more := InStr(headers, 'rel="next"')
        if (this.gitCode && data is Array && RegExMatch(url, "[?&]page=(\d+)", &current)) {
            ; GitCode 的分页信息在 total_page 中，缺失时继续读到不足一页。
            more := data.Length == 100
            if RegExMatch(headers, "im)^total_page: *(\d+)", &pages)
                more := Integer(current[1]) < Integer(pages[1])
        }
        if (DllCall("GetTickCount64", "UInt64") >= deadline)
            throw Error(this.source " 请求超时")
        return data
    }

    RequestWinHttp(url, remaining, &headers) {
        deadline := this.deadline
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetTimeouts(remaining, remaining, remaining, remaining)
        req.Open("GET", url, true)
        if (VerCompare(A_OSVersion, "6.3") < 0)
            try req.Option[9] := 0x800  ; 旧版 WinHTTP 显式启用 TLS 1.2，保留证书校验。
        req.SetRequestHeader("User-Agent", "RMT")
        req.Send()
        while (!req.WaitForResponse(0)) {
            remaining := deadline - DllCall("GetTickCount64", "UInt64")
            if (remaining <= 0) {
                req.Abort()
                throw Error(this.source " 请求已取消或超时")
            }
            Sleep(Min(25, remaining))
        }
        headers := req.GetAllResponseHeaders()
        if (req.Status != 200)
            throw Error(this.source " HTTP " req.Status)
        ; GitCode 响应可能缺少 charset，WinHTTP 的 ResponseText 会把中文按单字节解码。
        stream := ComObject("ADODB.Stream")
        stream.Type := 1
        stream.Open()
        try {
            stream.Write(req.ResponseBody)
            stream.Position := 0
            stream.Type := 2
            stream.Charset := "utf-8"
            return stream.ReadText()
        } finally {
            stream.Close()
        }
    }

    ; GitHub 使用 Z，GitCode 也可能返回带小数秒和时区偏移的时间。
    UtcStamp(value) {
        if !RegExMatch(value, "i)^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.\d+)?(Z|([+-])(\d\d):?(\d\d))$", &parts)
            throw Error(this.source " 提交时间格式错误")
        stamp := RegExReplace(parts[1], "\D")
        offset := parts[3] == "" ? 0 : (parts[4] * 60 + parts[5]) * (parts[3] == "+" ? 1 : -1)
        return DateAdd(stamp, -offset, "Minutes")
    }

    AppendPage(history, page, since, now) {
        for item in page {
            commit := item["commit"]
            stamp := this.UtcStamp(commit["committer"]["date"])
            if (history.seen.Has(item["sha"]) || (since != "" && (stamp < since || (stamp == since && !this.includeStart) || stamp > now)))
                continue
            history.seen[item["sha"]] := true
            ; 优先按平台账号去重，未关联账号时用提交作者名。缓存只保留人数。
            user := item.Get("author", "")
            author := commit.Get("author", "")
            name := author is Map ? author.Get("name", "") : ""
            login := user is Map ? user.Get("login", "") : ""
            if (!(user is Map && user.Get("type", "") == "Bot") && !RegExMatch(login " " name, "i)\[bot\]")) {
                key := StrLower(Trim(login != "" ? login : name))
                if (key != "")
                    history.authors[key] := true
            }
            subject := Trim(StrSplit(commit["message"], "`n", "`r", 2)[1])
            history.rows.Push(Map("sha", item["sha"], "stamp", stamp, "title", subject != "" ? subject : SubStr(item["sha"], 1, 7)))
            history.count++
        }
    }
}
