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
            req.Option[9] := 0x800
            req.setTimeouts(4500, 4500, 4500, 6500)
            req.open("GET", url, true)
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
                ; 部分进程的系统安全通道初始化失败，交由系统 curl 独立进程请求。
                ; 只处理通道内部错误，不绕过证书校验，也不更换更新源。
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

    static CurlPath() {
        path := A_WinDir (A_Is64bitOS && A_PtrSize == 4 ? "\Sysnative\curl.exe" : "\System32\curl.exe")
        return FileExist(path) ? path : ""
    }

    static RequestCurl(url, deadline) {
        if (A_TickCount >= deadline)
            throw Error("请求超时 · " url)
        if (!RegExMatch(url, '^https://[^"\r\n]+$'))
            throw ValueError("无效的更新地址")
        path := A_Temp "\RMT-Release-" ProcessExist() "-" A_TickCount "-" Random(100000, 999999)
        try {
            seconds := Max(0.001, (deadline - A_TickCount) / 1000)
            command := '"' this.CurlPath() '" --silent --location --fail --proto "=https" --proto-redir "=https"'
                . ' --max-time ' Format("{:.3f}", seconds) ' --user-agent "RMT-Updater"'
                . ' --output "' path '" --dump-header "' path '.headers" "' url '"'
            result := RunWait(command, , "Hide")
            if (result) {
                detail := result == 28 ? "请求超时" : "连接失败 (curl " result ")"
                if (result == 22 && FileExist(path ".headers")) {
                    headers := FileRead(path ".headers", "UTF-8")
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

    static ParseApi(text) {
        releases := JSON.parse(text, , false)
        if (!(releases is Array))
            throw ValueError("Invalid releases response")
        assets := []
        for release in releases {
            if (!release.HasProp("assets") || (release.HasProp("draft") && release.draft))
                continue
            for info in release.assets {
                asset := RmtRelease.Asset(info.name, info.browser_download_url,
                    info.HasProp("digest") ? info.digest : "", info.HasProp("size") ? info.size : 0)
                if (IsObject(asset))
                    assets.Push(asset)
            }
        }
        return assets
    }

    static GitHubHtml(current, deadline) {
        base := "https://github.com"
        repo := "/zclucas/RMT/releases/"
        html := this.Request(base repo, deadline)
        assets := []
        found := false
        pos := 1
        while (pos := RegExMatch(html, 'i)/zclucas/RMT/releases/expanded_assets/([a-z0-9._-]+)"', &match, pos)) {
            pos += match.Len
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
                    assets.Push(asset)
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
            assets.Push(this.ParseApi(this.Request("https://api.gitcode.com/api/v5/repos/ruomengtu/RMT/releases?direction=desc&page=1&per_page=100", A_TickCount + 8500))*)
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
