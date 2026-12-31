#Requires AutoHotkey v2.0
#Include RmtDownload.ahk

class RmtReleaseScan {
    static Request(url, deadline) {
        if (A_TickCount >= deadline)
            throw Error("请求超时 · " url)
        deadline := Min(deadline, A_TickCount + 8500)
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        try {
            ; 与扩展目录一致，显式启用 TLS 1.2，并保留系统证书校验。
            req.setTimeouts(4500, 4500, 4500, 6500)
            req.open("GET", url, true)
            req.Option[9] := 0x800
            req.setRequestHeader("User-Agent", "RMT-Updater")
            req.send()
            ; 等待异步响应并取得连接错误；单读 readyState 会把失败误报为超时。
            loop {
                if (A_TickCount >= deadline)
                    throw Error("请求超时")
                if (req.waitForResponse(0))
                    break
                Sleep(45)
            }
            if (req.status != 200)
                throw Error("HTTP " req.status)
            return req.responseText
        } catch as err {
            detail := err.Message
            ; AHK 的 COM 异常将 HRESULT 放在消息开头，并不提供 Number 属性。
            if (RegExMatch(detail, "i)^\(0x([0-9a-f]{8})\)", &code)) {
                number := Integer("0x" code[1])
                ; 旧系统的 WinHTTP 可能拒绝 TLS 1.2 参数，或无法初始化安全通道。
                if ((number == 0x80070057 || number == 0x80072F7D) && VerCompare(A_OSVersion, "6.2") < 0) {
                    try return this.RequestLegacy(url, deadline)
                    catch as legacyErr
                        throw Error("WinHTTP (" Format("0x{:08X}", number) ") · " legacyErr.Message)
                }
                ; 系统安全通道初始化失败时也可交给独立的 curl 进程。
                if (number == 0x80072F7D && this.CurlPath() != "")
                    return this.RequestCurl(url, deadline)
                detail := number == 0x80072EE2 ? "请求超时"
                    : number == 0x80072F7D || number == 0x80072F8F ? "TLS 安全连接失败" : "连接失败"
                detail .= " (" Format("0x{:08X}", number) ")"
            }
            throw Error(detail " · " url)
        } finally {
            try req.abort()
        }
    }

    static RequestLegacy(url, deadline) {
        if (A_TickCount >= deadline)
            throw Error("请求超时 · " url)
        if (!RegExMatch(url, '^https://[^"\r\n]+$') || InStr(url, "'"))
            throw ValueError("无效的更新地址")
        powershell := RmtPaths.Windows("System32\WindowsPowerShell\v1.0\powershell.exe")
        path := RmtPaths.Temp("RMT-Release-" ProcessExist() "-" A_TickCount "-" Random(100000, 999999))
        target := StrReplace(path, "'", "''")
        ; Win7 自带 PowerShell 2.0；已更新的 .NET 3.5.1 可用 TLS 1.2 编号 3072。
        script := "$ErrorActionPreference = 'Stop'; "
            . "[Net.ServicePointManager]::SecurityProtocol = [Enum]::ToObject([Net.SecurityProtocolType], 3072); "
            . "$request = [Net.HttpWebRequest]::Create('" url "'); "
            . "$request.UserAgent = 'RMT-Updater'; $request.AllowAutoRedirect = $false; "
            . "$response = $request.GetResponse(); "
            . "try { if ([int]$response.StatusCode -ne 200) { exit 1 }; "
            . "$inputStream = $response.GetResponseStream(); $output = [IO.File]::Create('" target ".part'); "
            . "try { $buffer = New-Object byte[] 8192; "
            . "while (($count = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) { $output.Write($buffer, 0, $count) } "
            . "} finally { $output.Dispose() } "
            . "} finally { $response.Dispose() }; "
            . "[IO.File]::Move('" target ".part', '" target "')"
        try {
            Run('"' powershell '" -NoProfile -NonInteractive -Command "' script '"', , "Hide", &pid)
            remaining := Max(0, (deadline - A_TickCount) / 1000)
            if (ProcessWaitClose(pid, remaining)) {
                try ProcessClose(pid)
                try ProcessWaitClose(pid, 0.25)
                throw Error("请求超时 · " url)
            }
            if (!FileExist(path))
                throw Error("TLS 1.2 备用请求失败 · " url)
            return FileRead(path, "UTF-8")
        } finally {
            for file in [path, path ".part"] {
                if (FileExist(file))
                    try FileDelete(file)
            }
        }
    }

    static CurlPath() {
        path := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative\curl.exe" : "System32\curl.exe"))
        return FileExist(path) ? path : ""
    }

    static RequestCurl(url, deadline, &headers := "") {
        if (A_TickCount >= deadline)
            throw Error("请求超时 · " url)
        if (!RegExMatch(url, '^https://[^"\r\n]+$'))
            throw ValueError("无效的更新地址")
        path := RmtPaths.Temp("RMT-Release-" ProcessExist() "-" A_TickCount "-" Random(100000, 999999))
        try {
            seconds := Max(0.001, (deadline - A_TickCount) / 1000)
            command := '"' this.CurlPath() '" --silent --location --fail --proto "=https" --proto-redir "=https"'
                . ' --max-time ' Format("{:.3f}", seconds) ' --user-agent "RMT-Updater"'
                . ' --output "' path '" --dump-header "' path '.headers" "' url '"'
            result := RunWait(command, , "Hide")
            headers := FileExist(path ".headers") ? FileRead(path ".headers", "UTF-8") : ""
            if (result) {
                detail := result == 28 ? "请求超时" : "连接失败 (curl " result ")"
                if (result == 22 && headers != "") {
                    pos := 1
                    while (pos := RegExMatch(headers, "m)^HTTP/\S+ (\d{3})", &status, pos)) {
                        detail := "HTTP " status[1]
                        pos += status.Len
                    }
                }
                throw Error(detail " · " url)
            }
            return FileRead(path, "UTF-8")
        } finally {
            for file in [path, path ".headers"] {
                if (FileExist(file))
                    try FileDelete(file)
            }
        }
    }

    static PublishedUtc(value) {
        if (Type(value) != "String" || !RegExMatch(value, "i)^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?(Z|([+-])(\d\d):?(\d\d))$", &m))
            return ""
        stamp := m[1] m[2] m[3] m[4] m[5] m[6]
        if !IsTime(stamp)
            return ""
        if (m[7] = "Z")
            return stamp
        if (Integer(m[9]) > 23 || Integer(m[10]) > 59)
            return ""
        try return DateAdd(stamp, (m[8] == "+" ? -1 : 1) * (Integer(m[9]) * 60 + Integer(m[10])), "Minutes")
        return ""
    }

    static ParseApi(text, gitCode := false) {
        releases := JSON.parse(text, , false)
        if (!(releases is Array))
            throw ValueError("Invalid releases response")
        assets := []
        for release in releases {
            if (!release.HasProp("assets") || (release.HasProp("draft") && release.draft))
                continue
            ; GitCode 的发行记录可能只提供 created_at，GitHub 草稿创建时间不能当作发布时间。
            published := release.HasProp("published_at") ? release.published_at
                : gitCode && release.HasProp("created_at") ? release.created_at : ""
            publishedUtc := this.PublishedUtc(published)
            for info in release.assets {
                asset := RmtRelease.Asset(info.name, info.browser_download_url,
                    info.HasProp("digest") ? info.digest : "", info.HasProp("size") ? info.size : 0)
                if (IsObject(asset))
                    asset.publishedUtc := publishedUtc, assets.Push(asset)
            }
        }
        return assets
    }

    static GitHubHtml(current, deadline) {
        base := "https://github.com"
        repo := "/zclucas/RMT/releases/"
        html := this.Request(base RTrim(repo, "/"), deadline)
        assets := []
        found := false
        pos := 1
        while (pos := RegExMatch(html, 'is)<section\b[^>]*\bid="release-([a-z0-9._-]+)"[^>]*>(.*?)</section>', &match, pos)) {
            pos += match.Len
            if !InStr(match[2], repo "expanded_assets/" match[1] '"')
                continue
            publishedUtc := RegExMatch(match[2], 'i)<relative-time\b[^>]*\bdatetime="([^"]+)"', &time)
                ? this.PublishedUtc(time[1]) : ""
            found := true
            version := RmtRelease.Version(match[1])
            if (IsObject(version) && RmtRelease.Compare(version, current) <= 0)
                continue
            if (!IsObject(version) && match[1] != "RMT-Pre")
                continue
            links := this.Request(base repo "expanded_assets/" match[1], deadline)
            offset := 1
            while (offset := RegExMatch(links, 'i)href="(/zclucas/RMT/releases/download/[a-z0-9._-]+/([a-z0-9._-]+))"', &link, offset)) {
                offset += link.Len
                asset := RmtRelease.Asset(link[2], base link[1])
                if (IsObject(asset))
                    asset.publishedUtc := publishedUtc, assets.Push(asset)
            }
        }
        if (!found)
            throw Error("GitHub Releases")
        return assets
    }

    static FetchReleases(current) {
        assets := []
        errors := []
        sources := 0
        try {
            assets.Push(this.ParseApi(this.Request("https://api.gitcode.com/api/v5/repos/ruomengtu/RMT/releases?direction=desc&page=1&per_page=100", A_TickCount + 8500), true)*)
            sources++
        } catch as err
            errors.Push(err.Message)

        gitHubDeadline := A_TickCount + 21000
        try {
            assets.Push(this.ParseApi(this.Request("https://api.github.com/repos/zclucas/RMT/releases?per_page=30", gitHubDeadline))*)
            sources++
        } catch as err {
            try {
                assets.Push(this.GitHubHtml(current, gitHubDeadline)*)
                sources++
            } catch as htmlErr
                errors.Push(err.Message "`n" htmlErr.Message)
        }
        if (!sources) {
            detail := ""
            for message in errors
                detail .= (detail == "" ? "" : "`n") message
            throw Error("检查更新失败，所有更新源均不可用。`n" detail)
        }
        ; 同一包保留 GitHub 的大小和摘要，优先使用 GitCode 附件。
        github := Map()
        for asset in assets {
            if InStr(asset.url, "https://github.com/") == 1
                github[asset.url] := asset
        }
        for asset in assets {
            backup := RmtDownloadDirectUrl(asset.url)
            if (backup != "" && github.Has(backup)) {
                if (github[backup].digest != "")
                    asset.digest := github[backup].digest
                if (github[backup].bytes)
                    asset.bytes := github[backup].bytes
            }
        }
        return assets
    }
}
