#Requires AutoHotkey v2.0

; 资源来源由用户选择；GitHub 地址始终指向原文件。
RmtLargeAssetProxy() => "https://ghfile.geekertao.top/"
RmtModelDownloadMode() => "lfs"

RmtLargeAssetUrl(name) {
    if (name == "Index-Translate-2B.Q4_K_M.gguf") {
        switch RmtModelDownloadMode() {
            case "github":
                return RmtLargeAssetProxy() "https://github.com/zclucas/RMTAssets/releases/download/Common/" name
            case "zip":
                name .= ".zip"
        }
    }
    return "https://gitcode.com/ruomengtu/RMTAssets/releases/download/Common/" name
}

RmtIsAssetUrl(url) {
    return RegExMatch(url, "^https://(?:gitcode\.com/ruomengtu/RMTAssets|github\.com/zclucas/RMTAssets)/releases/download/[^/]+/[^/?]+$")
        || RegExMatch(url, "^https://(?:raw\.)?gitcode\.com/ruomengtu/RMTAssets/raw/main/Common/[^/?]+$")
}

RmtDownloadDirectUrl(url) {
    prefix := RmtLargeAssetProxy()
    if (InStr(url, prefix "https://github.com/zclucas/RMTAssets/releases/download/Common/") == 1)
        return SubStr(url, StrLen(prefix) + 1)
    if RegExMatch(url, "^https://gitcode\.com/ruomengtu/(RMT(?:Assets)?)/(releases/download/.+)$", &match) {
        path := match[2]
        if (path == "releases/download/Common/Index-Translate-2B.Q4_K_M.gguf.zip")
            path := SubStr(path, 1, -4)
        return "https://github.com/zclucas/" match[1] "/" path
    }
    if RegExMatch(url, "^https://(?:raw\.)?gitcode\.com/ruomengtu/RMTAssets/raw/main/Common/([^/?]+)$", &match)
        return "https://github.com/zclucas/RMTAssets/releases/download/Common/" match[1]
    return ""
}


RmtDownloadContentLength(path) {
    try {
        headers := FileRead(path, "UTF-8")
        ; 只读最后一组响应头，避免使用重定向或代理连接响应的长度。
        if (RegExMatch(headers, "m)^HTTP/\S+ 200[^\r\n]*\R((?:[^\r\n]+\R)*)\R\z", &response)
            && RegExMatch(response[1], "im)^Content-Length:[ \t]*(\d+)", &length))
            return Integer(length[1])
    }
    return 0
}

RmtDownloadReceivedBytes(path) {
    ; Random range writes can extend the file before earlier ranges finish.
    try {
        received := Trim(FileRead(path ".progress", "UTF-8"))
        if (RegExMatch(received, "^\d+$"))
            return Integer(received)
    }
    return FileExist(path ".progress") ? 0 : FileGetSize(path)
}

; 仅列出可供用户选择的地址；下载执行器不会自动尝试其他站点。
RmtDownloadUrls(urls) {
    expand := !IsObject(urls)
    if (expand)
        urls := [String(urls)]
    result := [], seen := Map()
    for url in urls {
        candidates := [url]
        direct := RmtDownloadDirectUrl(url)
        if (expand && direct != "")
            candidates.Push(direct)
        if (expand && RegExMatch(url, "^https://github\.com/zclucas/(RMT(?:Assets)?)/(releases/download/.+)$", &match))
            candidates.Push("https://gitcode.com/ruomengtu/" match[1] "/" match[2])
        for candidate in candidates {
            if (candidate == "" || seen.Has(candidate))
                continue
            seen[candidate] := true
            result.Push(candidate)
        }
    }
    return result
}

RmtDownloadSourceName(url) {
    if RegExMatch(url, "^https?://(?:raw\.)?gitcode\.com/", &match)
        return "GitCode"
    if (InStr(url, "https://github.com/") == 1)
        return "GitHub"
    if (InStr(url, "https://modelscope.cn/") == 1)
        return "ModelScope"
    if (InStr(url, "https://huggingface.co/") == 1)
        return "Hugging Face"
    return RegExMatch(url, "^https?://([^/]+)", &match) ? match[1] : "Download"
}
