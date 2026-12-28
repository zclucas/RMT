#Requires AutoHotkey v2.0
#Include TimeoutPolicy.ahk
#Include BrowserActions.ahk

class BrowserConnectionError extends Error {
}

class BrowserTimeoutError extends Error {
}

; ==============================================================================
; 浏览器操作底层工具 (CDP / RMT_Browser.dll)
; ==============================================================================

class BrowserUtil {
    static _hDll := 0
    static _dllPath := ""

    static InitDll() {
        if (this._hDll)
            return true
        dllName := "RMT_Browser.dll"
        paths := []
        arch := A_PtrSize == 8 ? "x64" : "x86"
        for root in [RmtPaths.Working(), RmtPaths.Working(".."), RmtPaths.Script(), RmtPaths.Script("..")] {
            if (arch == "x86")
                paths.Push(RmtPaths.Join(root, "Plugins\Browser\x86\" dllName))
            paths.Push(RmtPaths.Join(root, "Plugins\Browser\" dllName))
        }
        paths.Push(RmtPaths.Working("Release" arch "\Plugins\Browser\" dllName))
        for p in paths {
            if (FileExist(p)) {
                this._hDll := DllCall("LoadLibrary", "Str", p, "Ptr")
                if (this._hDll) {
                    this._dllPath := p
                    return true
                }
            }
        }
        return false
    }

    static _Utf8(value) {
        bytes := Buffer(StrPut(String(value), "UTF-8"))
        StrPut(String(value), bytes, "UTF-8")
        return bytes
    }

    static GetLastError() {
        if (!this.InitDll())
            return "RMT_Browser.dll 未找到或加载失败"
        buf := Buffer(2048, 0)
        DllCall("RMT_Browser\Browser_GetLastError", "Ptr", buf.Ptr, "Int", 2048, "Cdecl Int")
        return StrGet(buf.Ptr, "UTF-8")
    }

    static GetLastErrorCode() {
        if (!this.InitDll())
            return -1
        return DllCall("RMT_Browser\Browser_GetLastErrorCode", "Cdecl Int")
    }

    static _ThrowLastError(selectorType := "") {
        message := this.GetLastError()
        if (this.GetLastErrorCode() == -5 && InStr(message, "Launch browser failed:") != 1)
            throw BrowserConnectionError(GetLang("该指令需要 CDP / BiDi 支持，请先在「浏览器 → 网页 → 打开网址」勾选调试协议打开目标网页。"))
        ; CSS 交互在找元素超时后返回 Element not found，XPath 的即时查找用另一种错误。
        if (InStr(message, "Element not found") == 1) {
            if (selectorType = "CSS" && InStr(message, "Element not found:") == 1)
                throw BrowserTimeoutError(message)
        } else if (RegExMatch(message, "i)^(?:(?:Launch browser failed|Connect failed):\s*)?(?:timeout\b|timed out\b)|\b(?:ERR_(?:CONNECTION_)?TIMED_OUT|(?:request|navigation|operation|command|response) (?:timed out|timeout))\b"))
            throw BrowserTimeoutError(message)
        throw Error(message)
    }

    ; WOW64 默认走 32 位视图，手拼 WOW6432Node 无法补查 64 位安装项。
    static AppPaths(exe) {
        paths := []
        previous := A_RegView
        try {
            for view in (A_Is64bitOS ? [64, 32] : [32]) {
                SetRegView(view)
                for root in ["HKLM", "HKCU"]
                    try paths.Push(Trim(RegRead(root "\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" exe), '" '))
            }
        } finally SetRegView(previous)
        return paths
    }

    ; 获取系统中已安装的 Chromium 浏览器列表及路径
    static GetInstalledBrowsers() {
        list := []
        seenPaths := RmtPaths.PathMap()

        checkAdd := (name, p) => (
            p != "" && FileExist(p) && !seenPaths.Has(p) ? (seenPaths[p] := true, list.Push({name: name, path: p})) : 0
        )

        pf  := RmtPaths.ProgramFiles
        pfx := RmtPaths.ProgramFilesX86
        pf64 := RmtPaths.ProgramFilesX64
        lad := RmtPaths.LocalAppData

        ; 1. Chrome
        for path in this.AppPaths("chrome.exe")
            checkAdd("Chrome", path)
        for p in [
            RmtPaths.Join(lad, "Google\Chrome\Application\chrome.exe"),
            RmtPaths.Join(pf, "Google\Chrome\Application\chrome.exe"),
            RmtPaths.Join(pfx, "Google\Chrome\Application\chrome.exe")
        ] {
            checkAdd("Chrome", p)
        }

        ; 2. Edge
        for path in this.AppPaths("msedge.exe")
            checkAdd("Edge", path)
        for p in [
            RmtPaths.Join(pfx, "Microsoft\Edge\Application\msedge.exe"),
            RmtPaths.Join(pf, "Microsoft\Edge\Application\msedge.exe"),
            RmtPaths.Join(lad, "Microsoft\Edge\Application\msedge.exe")
        ] {
            checkAdd("Edge", p)
        }

        ; 2.5 Firefox
        for path in this.AppPaths("firefox.exe")
            checkAdd("Firefox", path)
        for p in [
            RmtPaths.Join(pf, "Mozilla Firefox\firefox.exe"),
            RmtPaths.Join(pfx, "Mozilla Firefox\firefox.exe"),
            RmtPaths.Join(pf64, "Mozilla Firefox\firefox.exe"),
            RmtPaths.Join(lad, "Mozilla Firefox\firefox.exe")
        ] {
            checkAdd("Firefox", p)
        }

        ; 3. Brave
        for p in [
            RmtPaths.Join(pf, "BraveSoftware\Brave-Browser\Application\brave.exe"),
            RmtPaths.Join(pfx, "BraveSoftware\Brave-Browser\Application\brave.exe"),
            RmtPaths.Join(lad, "BraveSoftware\Brave-Browser\Application\brave.exe")
        ] {
            checkAdd("Brave", p)
        }

        ; 4. Vivaldi
        for p in [
            RmtPaths.Join(lad, "Vivaldi\Application\vivaldi.exe"),
            RmtPaths.Join(pf, "Vivaldi\Application\vivaldi.exe")
        ] {
            checkAdd("Vivaldi", p)
        }

        ; 5. Opera
        for p in [
            RmtPaths.Join(lad, "Programs\Opera\opera.exe"),
            RmtPaths.Join(pf, "Opera\opera.exe")
        ] {
            checkAdd("Opera", p)
        }

        ; 补全 Chromium 及其衍生浏览器的 App Paths 注册与常见安装位置。
        for name, exe in Map("Brave", "brave.exe", "Vivaldi", "vivaldi.exe", "Opera", "opera.exe", "Chromium", "chromium.exe") {
            for path in this.AppPaths(exe)
                checkAdd(name, path)
        }
        for root in [pf, pfx, pf64, lad] {
            if (root == "")
                continue
            checkAdd("Chrome", RmtPaths.Join(root, "Google\Chrome\Application\chrome.exe"))
            checkAdd("Edge", RmtPaths.Join(root, "Microsoft\Edge\Application\msedge.exe"))
            checkAdd("Brave", RmtPaths.Join(root, "BraveSoftware\Brave-Browser\Application\brave.exe"))
            checkAdd("Chromium", RmtPaths.Join(root, "Chromium\Application\chrome.exe"))
            checkAdd("Chromium", RmtPaths.Join(root, "Chromium\Application\chromium.exe"))
            checkAdd("Vivaldi", RmtPaths.Join(root, "Vivaldi\Application\vivaldi.exe"))
            checkAdd("Opera", RmtPaths.Join(root, "Opera\opera.exe"))
            checkAdd("Opera", RmtPaths.Join(root, "Programs\Opera\opera.exe"))
        }
        return list
    }

    static GetDefaultBrowserPath() {
        ; 查询 HTTPS 协议的当前关联程序，跟随系统默认浏览器设置。
        chars := 0
        DllCall("Shlwapi\AssocQueryStringW", "UInt", 0, "UInt", 2, "Str", "https", "Str", "open", "Ptr", 0, "UInt*", &chars, "Int")
        if (!chars)
            throw Error("无法获取系统默认浏览器路径")
        path := Buffer(chars * 2, 0)
        result := DllCall("Shlwapi\AssocQueryStringW", "UInt", 0, "UInt", 2, "Str", "https", "Str", "open", "Ptr", path.Ptr, "UInt*", &chars, "Int")
        executable := StrGet(path, "UTF-16")
        if (result != 0 || executable == "" || !FileExist(executable))
            throw Error("无法获取系统默认浏览器路径")
        return executable
    }

    static Launch(browserType := "Chrome", browserPath := "", headless := 0, userDataDir := "", port := 9222) {
        if (BrowserActions.BrowserType(browserType) == "默认浏览器") {
            browserPath := this.GetDefaultBrowserPath()
            browserType := "自定义路径"
        }
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Launch", "Ptr", this._Utf8(browserType), "Ptr", this._Utf8(browserPath), "Int", headless, "Ptr", this._Utf8(userDataDir), "Int", port, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static OpenUrl(url, browserType := "Chrome", browserPath := "", incognito := false, headless := 0, userDataDir := "", port := 9222, timeoutMs := 5000, newWindow := false, useDebugProtocol := false, persistProfile := false) {
        browserPath := this.ResolveBrowserPath(browserType, browserPath)
        command := this.OpenUrlCommand(url, "自定义路径", browserPath, incognito, newWindow)
        if (!useDebugProtocol) {
            Run(command)
            return true
        }
        if (persistProfile && userDataDir == "" && !incognito) {
            userDataDir := this.PersistentProfileDir(browserPath)
        }
        if ((headless || userDataDir != "") && this.TryLaunchConnection(browserPath, userDataDir, headless, port)) {
            this.OpenConnectedUrl(url, incognito ? 1 : (newWindow ? 2 : 0), timeoutMs)
            return true
        }
        if (!headless && userDataDir == "" && this.TryManagedConnection(browserPath, port, true)) {
            this.OpenConnectedUrl(url, incognito ? 1 : (newWindow ? 2 : 0), timeoutMs)
            return true
        }
        if (this.HasPort(BrowserPageInfo.DebugPorts(0), port))
            port := 0
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_OpenUrl", "Ptr", this._Utf8("自定义路径"), "Ptr", this._Utf8(browserPath),
            "Int", headless, "Ptr", this._Utf8(userDataDir), "Int", port, "Ptr", this._Utf8(url),
            "Int", incognito ? 1 : (newWindow ? 2 : 0), "Int", timeoutMs, "Cdecl Int")
        if (this.ConnectionPort())
            this.RegisterCDPSession(browserPath, userDataDir, headless)
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static ResolveBrowserPath(browserType, browserPath := "") {
        browserType := BrowserActions.BrowserType(browserType)
        if (browserType == "默认浏览器")
            browserPath := this.GetDefaultBrowserPath()
        else if (browserType != "自定义路径" && browserType != "自定义") {
            browserPath := ""
            for browser in this.GetInstalledBrowsers() {
                if (browser.name == browserType) {
                    browserPath := browser.path
                    break
                }
            }
        }
        browserPath := RmtPaths.Native(browserPath)
        if (browserPath == "" || !FileExist(browserPath) || InStr(browserPath, '"'))
            throw Error("找不到所选浏览器，请检查安装或自定义路径")
        return browserPath
    }

    static OpenUrlCommand(url, browserType := "Chrome", browserPath := "", incognito := false, newWindow := false) {
        browserPath := this.ResolveBrowserPath(browserType, browserPath)
        if (Trim(url) == "" || InStr(url, "`r") || InStr(url, "`n"))
            throw Error("请输入有效的网址")
        SplitPath(browserPath, &exeName)
        isFirefox := StrLower(exeName) == "firefox.exe"
        if (incognito)
            options := StrLower(exeName) == "msedge.exe" ? "--inprivate --new-tab"
                : isFirefox ? "-private-window" : "--incognito --new-tab"
        else
            options := isFirefox ? (newWindow ? "-new-window" : "-new-tab") : (newWindow ? "--new-window" : "--new-tab")
        ; URL 置于选项终止符后，避免被解析为浏览器启动参数。
        if (isFirefox)
            return '"' browserPath '" ' options ' "' StrReplace(url, '"', "%22") '"'
        return '"' browserPath '" ' options ' -- "' StrReplace(url, '"', "%22") '"'
    }

    static BrowserWindows(browserPath := "") {
        windows := []
        for cls in ["Chrome_WidgetWin_1", "MozillaWindowClass"] {
            for hwnd in WinGetList("ahk_class " cls) {
                try {
                    if (!DllCall("IsWindowVisible", "Ptr", hwnd))
                        continue
                    if (browserPath != "" ? StrCompare(WinGetProcessPath(hwnd), browserPath, false) != 0
                        : !RegExMatch(WinGetProcessName(hwnd), "i)^(chrome|msedge|chromium|brave|vivaldi|opera|firefox)\.exe$"))
                        continue
                    windows.Push(hwnd)
                }
            }
        }
        return windows
    }

    static HasPort(ports, wanted) {
        for port in ports
            if (port == wanted)
                return true
        return false
    }

    static ConnectionPort() {
        if (!this.InitDll())
            return 0
        return DllCall("RMT_Browser\Browser_GetConnectionPort", "Cdecl Int")
    }

    static CDPStateDir() => RmtPaths.Cache("BrowserCDP")

    static PersistentProfileDir(browserPath) {
        SplitPath(browserPath, , , , &baseName)
        dstRoot := RmtPaths.Cache("BrowserProfiles\" StrLower(baseName))
        if (!DirExist(dstRoot))
            DirCreate(dstRoot)
        return dstRoot
    }

    static ProcessStamp(pid) {
        handle := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", pid, "Ptr")
        if (!handle)
            return ""
        try {
            times := Buffer(32)
            if (!DllCall("GetProcessTimes", "Ptr", handle, "Ptr", times, "Ptr", times.Ptr + 8, "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24))
                return ""
            return Format("{:X}", NumGet(times, 0, "Int64"))
        } finally DllCall("CloseHandle", "Ptr", handle)
    }

    static DebugPortPID(port) {
        bytes := 0
        DllCall("iphlpapi\GetExtendedTcpTable", "Ptr", 0, "UInt*", &bytes, "Int", false, "UInt", 2, "Int", 3, "UInt", 0)
        if (!bytes)
            return 0
        table := Buffer(bytes)
        if (DllCall("iphlpapi\GetExtendedTcpTable", "Ptr", table, "UInt*", &bytes, "Int", false, "UInt", 2, "Int", 3, "UInt", 0))
            return 0
        loop NumGet(table, 0, "UInt") {
            offset := 4 + (A_Index - 1) * 24
            localPort := DllCall("Ws2_32\ntohs", "UShort", NumGet(table, offset + 8, "UShort"), "UShort")
            address := NumGet(table, offset + 4, "UInt")
            if (localPort == port && NumGet(table, offset, "UInt") == 2 && (address == 0 || address == 0x0100007F))
                return NumGet(table, offset + 20, "UInt")
        }
        return 0
    }

    static RegisterCDPSession(browserPath, userDataDir := "", headless := 0) {
        port := this.ConnectionPort(), pid := this.DebugPortPID(port)
        stamp := this.ProcessStamp(pid)
        if (!pid || stamp == "")
            throw BrowserConnectionError(GetLang("无法记录 CDP 会话，请重新勾选 CDP 打开网址。"))
        actualPath := ProcessGetPath(pid)
        if (StrCompare(actualPath, browserPath, false) != 0)
            throw BrowserConnectionError(GetLang("CDP 会话与所选浏览器不匹配，请重新打开网址。"))
        dir := this.CDPStateDir()
        DirCreate(dir)
        record := Map("port", port, "pid", pid, "stamp", stamp, "path", actualPath,
            "userDataDir", userDataDir == "" ? "" : RmtPaths.Clean(userDataDir), "headless", headless ? 1 : 0)
        temporary := RmtPaths.Join(dir, port "-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount ".tmp")
        file := FileOpen(temporary, "w", "UTF-8-RAW")
        file.Write(JSON.stringify(record))
        file.Close()
        FileMove(temporary, RmtPaths.Join(dir, port ".json"), 1)
    }

    static CDPSessions() {
        sessions := []
        loop files RmtPaths.Join(this.CDPStateDir(), "*.json") {
            try {
                session := JSON.parse(FileRead(A_LoopFileFullPath, "UTF-8"))
                pid := session["pid"]
                if (this.DebugPortPID(session["port"]) == pid && this.ProcessStamp(pid) == session["stamp"]
                    && StrCompare(ProcessGetPath(pid), session["path"], false) == 0)
                    sessions.Push(session)
            }
        }
        return sessions
    }

    static ManagedSessionForWindow(hwnd) {
        pid := WinGetPID(hwnd)
        for session in this.CDPSessions()
            if (session["pid"] == pid)
                return session
        return ""
    }

    static TryManagedConnection(browserPath := "", preferredPort := 9222, visibleOnly := false) {
        sessions := this.CDPSessions(), current := this.ConnectionPort()
        for session in sessions {
            if (visibleOnly && session.Get("headless", 0))
                continue
            if (browserPath != "" && StrCompare(session["path"], browserPath, false) != 0)
                continue
            if (session["port"] == current)
                return true
        }
        for wanted in [preferredPort, 0] {
            for session in sessions {
                if (visibleOnly && session.Get("headless", 0))
                    continue
                if ((wanted && session["port"] != wanted)
                    || (browserPath != "" && StrCompare(session["path"], browserPath, false) != 0))
                    continue
                try {
                    this.Connect("127.0.0.1", session["port"])
                    return true
                }
            }
        }
        return false
    }

    ; 显式指定的后台/独立配置目录只能复用完全匹配的会话。
    ; 重启 Worker 后直接重新启动同一目录，浏览器单实例会把请求转发到旧进程，
    ; 新分配的调试端口不会监听，最终一直等到超时。
    static TryLaunchConnection(browserPath, userDataDir, headless, port) {
        profile := userDataDir == "" ? "" : RmtPaths.Clean(userDataDir)
        for session in this.CDPSessions() {
            if (StrCompare(session["path"], browserPath, false) != 0
                || !session.Has("headless") || session["headless"] != (headless ? 1 : 0)
                || !session.Has("userDataDir") || StrCompare(session["userDataDir"], profile, false) != 0
                || (profile == "" && session["port"] != port))
                continue
            try {
                this.Connect("127.0.0.1", session["port"])
                return true
            }
        }
        return false
    }

    static EnsureConnection(port := 9222) {
        if (this.TryManagedConnection("", port))
            return true
        throw BrowserConnectionError(GetLang("该指令需要 CDP 支持，请先在「浏览器 → 网页 → 打开网址」勾选 CDP 打开目标网页。"))
    }

    static OpenConnectedUrl(url, mode := 0, timeoutMs := 5000) {
        res := DllCall("RMT_Browser\Browser_OpenConnectedUrl", "Ptr", this._Utf8(url), "Int", mode, "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static Connect(host := "127.0.0.1", port := 9222) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Connect", "Ptr", this._Utf8(host), "Int", port, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static Navigate(url, timeoutMs := 30000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Navigate", "Ptr", this._Utf8(url), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static Reload(ignoreCache := 0) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Reload", "Int", ignoreCache, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static GoBack() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_GoBack", "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static GoForward() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_GoForward", "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    ; --- 标签页管理 ---

    static GetTabs() {
        this.EnsureConnection()
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(65536, 0)
        res := DllCall("RMT_Browser\Browser_GetTabs", "Ptr", buf.Ptr, "Int", 65536, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static SwitchTab(targetRef) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_SwitchTab", "Ptr", this._Utf8(String(targetRef)), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static GetActiveTabId() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(256, 0)
        res := DllCall("RMT_Browser\Browser_GetActiveTabId", "Ptr", buf.Ptr, "Int", 256, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static NewTab(url := "about:blank") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(256, 0)
        res := DllCall("RMT_Browser\Browser_NewTab", "Ptr", this._Utf8(url), "Ptr", buf.Ptr, "Int", 256, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static NewTabInContext(url := "about:blank", contextId := "") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(256, 0)
        res := DllCall("RMT_Browser\Browser_NewTabInContext", "Ptr", this._Utf8(url), "Ptr", this._Utf8(contextId), "Ptr", buf.Ptr, "Int", 256, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static CreateContext() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(256, 0)
        res := DllCall("RMT_Browser\Browser_CreateContext", "Ptr", buf.Ptr, "Int", 256, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static CloseContext(contextId) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_CloseContext", "Ptr", this._Utf8(String(contextId)), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static CloseTabByRef(targetRef := "") {
        if (targetRef == "")
            return this.CloseTab()
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_CloseTabByRef", "Ptr", this._Utf8(String(targetRef)), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    ; --- 等待条件 ---

    static WaitElement(selector, selectorType := "CSS", condition := "appear", timeoutMs := 10000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_WaitElement", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Ptr", this._Utf8(condition), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static WaitText(selector, selectorType := "CSS", expectedText := "", timeoutMs := 10000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_WaitText", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Ptr", this._Utf8(expectedText), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static WaitPageLoad(loadState := "load", timeoutMs := 30000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_WaitPageLoad", "Ptr", this._Utf8(loadState), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    ; --- DOM 交互 ---

    static InteractElement(selector, selectorType, kind, holdMs := 0, cancelled := "") {
        BrowserPageInfo.CheckCancelled(cancelled)
        kind := WindowControl.Choice(kind, WindowControl.InteractionTypes, "操作类型")
        if (kind == "悬停") {
            point := this._ElementPoint(selector, selectorType, true)
            BrowserPageInfo.CheckCancelled(cancelled)
            return this.MouseMove(point["x"], point["y"])
        }
        if (kind == "聚焦" || kind == "滚动到目标") {
            args := JSON.stringify([selector, selectorType, kind], 0)
            result := this.Evaluate("
            (
                (([selector, type, kind]) => {
                    const el = type === 'XPath'
                        ? document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue
                        : document.querySelector(selector);
                    if (!el || el.nodeType !== Node.ELEMENT_NODE) throw new Error('Element not found');
                    if (kind === '滚动到目标') {
                        el.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
                    } else {
                        el.focus();
                        if (document.activeElement !== el) throw new Error('Element cannot receive focus');
                    }
                    return 'OK';
                })
            )" "(" args ")")
            BrowserPageInfo.CheckCancelled(cancelled)
            if (result != "OK")
                throw Error(GetLang("无法聚焦或滚动到目标元素。"))
            return true
        }
        return this.ClickElement(selector, selectorType, kind, holdMs, cancelled)
    }

    ; 用 CDP 鼠标事件统一 CSS/XPath 点击，长按可被宏停止打断。
    static ClickElement(selector, selectorType, kind, holdMs := 0, cancelled := "") {
        kind := WindowControl.Choice(kind, WindowControl.ClickTypes, "操作类型")
        BrowserPageInfo.CheckCancelled(cancelled)
        point := this._ElementPoint(selector, selectorType)
        button := InStr(kind, "右键") ? "right" : "left"
        count := InStr(kind, "双击") ? 2 : 1
        loop count {
            BrowserPageInfo.CheckCancelled(cancelled)
            this._ElementMouseEvent(point, button, true, A_Index)
            try {
                start := A_TickCount
                while (A_TickCount - start < holdMs) {
                    BrowserPageInfo.CheckCancelled(cancelled)
                    Sleep(Max(1, Min(20, holdMs - (A_TickCount - start))))
                }
            } finally {
                this._ElementMouseEvent(point, button, false, A_Index)
            }
        }
        return true
    }

    static _ElementPoint(selector, selectorType, allowDisabled := false, scrollIntoView := true) {
        args := JSON.stringify([selector, selectorType, allowDisabled, scrollIntoView], 0)
        return JSON.parse(this.Evaluate("
        (
            (([selector, type, allowDisabled, scrollIntoView]) => {
                const el = type === 'XPath'
                    ? document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue
                    : document.querySelector(selector);
                if (!el || el.nodeType !== Node.ELEMENT_NODE) throw new Error('Element not found');
                if (!allowDisabled && (el.matches(':disabled') || el.closest('[inert]') || el.getAttribute('aria-disabled') === 'true'))
                    throw new Error('Element is disabled');
                if (scrollIntoView) el.scrollIntoView({block: 'center', inline: 'center', behavior: 'instant'});
                const r = el.getBoundingClientRect(), style = getComputedStyle(el);
                const left = Math.max(0, r.left), right = Math.min(innerWidth, r.right);
                const top = Math.max(0, r.top), bottom = Math.min(innerHeight, r.bottom);
                if (right <= left || bottom <= top || style.visibility !== 'visible' || style.pointerEvents === 'none')
                    throw new Error('Element is not visible or interactive');
                const x = (left + right) / 2, y = (top + bottom) / 2;
                if (!el.contains(document.elementFromPoint(x, y))) throw new Error('Element is covered');
                return JSON.stringify({x, y});
            })
        )" "(" args ")"))
    }

    static _ElementMouseEvent(point, button, pressed, count) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        result := DllCall("RMT_Browser\Browser_ElementMouseEvent", "Double", point["x"], "Double", point["y"],
            "Ptr", this._Utf8(button), "Int", pressed, "Int", count, "Cdecl Int")
        if (result != 0)
            this._ThrowLastError()
    }

    static Click(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Click", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static DoubleClick(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_DoubleClick", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static RightClick(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_RightClick", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static Type(selector, selectorType := "CSS", text := "", clearBefore := 1, timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Type", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Ptr", this._Utf8(text), "Int", clearBefore, "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static Clear(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Clear", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static Select(selector, selectorType := "CSS", value := "", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Select", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Ptr", this._Utf8(value), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static Check(selector, selectorType := "CSS", checked := 1, timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Check", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", checked, "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static ScrollTo(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_ScrollTo", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static Hover(selector, selectorType := "CSS", timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_Hover", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError(selectorType)
        return true
    }

    static GetElementCount(selector, selectorType := "CSS") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        count := 0
        res := DllCall("RMT_Browser\Browser_GetElementCount", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Int*", &count, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return count
    }

    static GetElementState(selector, selectorType := "CSS") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(2048, 0)
        res := DllCall("RMT_Browser\Browser_GetElementState", "Ptr", this._Utf8(selector), "Ptr", this._Utf8(StrLower(selectorType)), "Ptr", buf.Ptr, "Int", 2048, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    ; --- CDP 鼠标与键盘模拟 ---

    static MouseMove(x, y) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_MouseMove", "Double", Float(x), "Double", Float(y), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static MouseClick(x, y, button := "left") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_MouseClick", "Double", Float(x), "Double", Float(y), "Ptr", this._Utf8(button), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static MouseWheel(deltaX, deltaY) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_MouseWheel", "Double", Float(deltaX), "Double", Float(deltaY), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static KeyPress(key, modifiers := 0) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_KeyPress", "Ptr", this._Utf8(key), "Int", modifiers, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    ; --- Storage & Cookies ---

    static GetCookie(name := "") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(65536, 0)
        res := DllCall("RMT_Browser\Browser_GetCookie", "Ptr", this._Utf8(name), "Ptr", buf.Ptr, "Int", 65536, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static SetCookie(name, value, domain := "", path := "/") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_SetCookie", "Ptr", this._Utf8(name), "Ptr", this._Utf8(value), "Ptr", this._Utf8(domain), "Ptr", this._Utf8(path), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static GetAllCookies() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        capacity := 65536
        loop {
            buf := Buffer(capacity, 0)
            code := DllCall("RMT_Browser\Browser_GetCookies", "Ptr", buf.Ptr, "Int", capacity, "Cdecl Int")
            if (code != 0)
                this._ThrowLastError()
            if (DllCall("lstrlenA", "Ptr", buf.Ptr, "Int") < capacity-1)
                return StrGet(buf.Ptr, "UTF-8")
            if (capacity >= 64*1024*1024)
                throw Error(GetLang("读取网页信息超出大小限制。"))
            capacity *= 2
        }
    }

    static SetAllCookies(text) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        code := DllCall("RMT_Browser\Browser_SetCookies", "Ptr", this._Utf8(text), "Cdecl Int")
        if (code != 0)
            this._ThrowLastError()
        return true
    }

    static StorageName(storageType) {
        storageType := StrLower(storageType)
        if (storageType != "local" && storageType != "session")
            throw ValueError(GetLang("不支持的存储类型。"))
        return storageType == "local" ? "localStorage" : "sessionStorage"
    }

    static GetAllStorage(storageType) {
        storage := this.StorageName(storageType)
        return this.EvaluateRead("JSON.stringify(Object.fromEntries(Object.keys(" storage ").map(k=>[k," storage ".getItem(k)])))")
    }

    static SetAllStorage(storageType, text) {
        storage := this.StorageName(storageType)
        try values := JSON.parse(text, true)
        catch
            throw ValueError(GetLang("设置所有需要有效的JSON对象，且值必须为文本。"))
        if (!(values is Map))
            throw ValueError(GetLang("设置所有需要有效的JSON对象，且值必须为文本。"))
        for key, value in values
            if (Type(value) != "String")
                throw ValueError(GetLang("设置所有需要有效的JSON对象，且值必须为文本。"))
        this.Evaluate("Object.entries(JSON.parse(" JSON.stringify([text], 0) "[0])).forEach(([k,v])=>" storage ".setItem(k,v))")
        return true
    }

    static ClearStorage(storageType) {
        this.Evaluate(this.StorageName(storageType) ".clear()")
        return true
    }

    static ClearCookies() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_ClearCookies", "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static GetStorage(storageType := "local", key := "") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(65536, 0)
        res := DllCall("RMT_Browser\Browser_GetStorage", "Ptr", this._Utf8(StrLower(storageType)), "Ptr", this._Utf8(key), "Ptr", buf.Ptr, "Int", 65536, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static SetStorage(storageType := "local", key := "", value := "") {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_SetStorage", "Ptr", this._Utf8(StrLower(storageType)), "Ptr", this._Utf8(key), "Ptr", this._Utf8(value), "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    ; --- 数据提取与 JS ---

    static Evaluate(script, timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(65536, 0)
        res := DllCall("RMT_Browser\Browser_Evaluate", "Ptr", this._Utf8(script), "Ptr", buf.Ptr, "Int", 65536, "Int", timeoutMs, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    ; 只读表达式允许重新求值扩容；操作脚本仍使用 Evaluate，避免重复执行操作。
    static EvaluateRead(script, timeoutMs := 5000) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        deadline := A_TickCount + Integer(timeoutMs), capacity := 65536
        loop {
            remaining := deadline - A_TickCount
            if (remaining <= 0)
                throw BrowserTimeoutError(GetLang("读取网页信息超时。"))
            buf := Buffer(capacity, 0)
            res := DllCall("RMT_Browser\Browser_Evaluate", "Ptr", this._Utf8(script), "Ptr", buf.Ptr,
                "Int", capacity, "Int", remaining, "Cdecl Int")
            if (res != 0)
                this._ThrowLastError()
            ; 在 UTF-8 解码前检查字节数，避免截断多字节字符后误判长度。
            if (DllCall("lstrlenA", "Ptr", buf.Ptr, "Int") < capacity - 1)
                return StrGet(buf.Ptr, "UTF-8")
            if (capacity >= 64 * 1024 * 1024)
                throw Error(GetLang("网页信息超过64MB，无法完整读取。"))
            capacity *= 2
        }
    }

    static StartElementPicker(token, selectorType, preferControl := false) {
        args := JSON.stringify([token, selectorType, preferControl], 0)
        script := "
        (
            (([token, type, preferControl]) => {
                window.__rmtActivePicker?.stop();
                const overlay = document.createElement('rmt-element-picker');
                overlay.style.cssText = 'all:initial!important;position:fixed!important;inset:0!important;'
                    + 'display:block!important;pointer-events:none!important;z-index:2147483647!important';
                const canvas = document.createElement('canvas');
                canvas.style.cssText = 'display:block;width:100%;height:100%;pointer-events:none';
                overlay.attachShadow({mode: 'closed'}).append(canvas);
                const ctx = canvas.getContext('2d');
                document.documentElement.append(overlay);
                let pointer = null, frame = 0, lastRect = '';

                function selectorFor(el) {
                    if (type === 'CSS' && el.id) {
                        const byId = '#' + CSS.escape(el.id);
                        const matches = document.querySelectorAll(byId);
                        if (matches.length === 1 && matches[0] === el) return byId;
                    }
                    const parts = [];
                    for (let node = el; node; node = node.parentElement) {
                        const name = node.localName;
                        let index = 1;
                        let hasSibling = false;
                        for (let sibling = node.previousElementSibling; sibling; sibling = sibling.previousElementSibling) {
                            if (sibling.localName === name) {
                                index++;
                                hasSibling = true;
                            }
                        }
                        if (type === 'XPath') {
                            parts.unshift('*[local-name()="' + name + '"][' + index + ']');
                        } else {
                            for (let sibling = node.nextElementSibling; !hasSibling && sibling; sibling = sibling.nextElementSibling)
                                hasSibling = sibling.localName === name;
                            parts.unshift(CSS.escape(name) + (hasSibling ? ':nth-of-type(' + index + ')' : ''));
                        }
                    }
                    return type === 'XPath' ? '/' + parts.join('/') : parts.join(' > ');
                }

                function targetFor(target) {
                    if (!(target instanceof Element) || target.getRootNode() !== document) return null;
                    return preferControl ? target.closest('button,a,input,select,textarea,[role=button],[contenteditable]') || target : target;
                }
                function hover(event) {
                    pointer = [event.clientX, event.clientY];
                    if (!frame) frame = requestAnimationFrame(draw);
                }
                function clearOverlay() {
                    if (!lastRect) return;
                    ctx.resetTransform();
                    ctx.clearRect(0, 0, canvas.width, canvas.height);
                    lastRect = '';
                }
                function leave(event) {
                    if (event.type === 'pointerout' && event.relatedTarget) return;
                    if (event.type === 'blur' && event.target !== window) return;
                    pointer = null;
                    cancelAnimationFrame(frame);
                    frame = 0;
                    clearOverlay();
                }
                function draw() {
                    // 重新命中鼠标位置，滚动和布局变化时高亮也能跟上。
                    frame = requestAnimationFrame(draw);
                    const target = targetFor(document.elementFromPoint(...pointer));
                    if (!target || target.matches('iframe,frame')) return clearOverlay();
                    const rect = target.getBoundingClientRect();
                    const w = innerWidth, h = innerHeight, scale = devicePixelRatio || 1;
                    const l = Math.max(0, rect.left), t = Math.max(0, rect.top);
                    const r = Math.min(w, rect.right), b = Math.min(h, rect.bottom);
                    if (r <= l || b <= t) return clearOverlay();

                    let pl = 0, pt = 0, pr = w, pb = h;
                    for (let node = target.parentElement; node; node = node.parentElement) {
                        const parent = node.getBoundingClientRect();
                        if (parent.left > rect.left || parent.top > rect.top
                            || parent.right < rect.right || parent.bottom < rect.bottom) continue;
                        if (parent.left === rect.left && parent.top === rect.top
                            && parent.right === rect.right && parent.bottom === rect.bottom) continue;
                        pl = Math.max(0, parent.left);
                        pt = Math.max(0, parent.top);
                        pr = Math.min(w, parent.right);
                        pb = Math.min(h, parent.bottom);
                        break;
                    }
                    const key = [w, h, scale, l, t, r, b, pl, pt, pr, pb].join();
                    if (key === lastRect) return;
                    lastRect = key;
                    const width = Math.round(w * scale), height = Math.round(h * scale);
                    if (canvas.width !== width) canvas.width = width;
                    if (canvas.height !== height) canvas.height = height;
                    ctx.setTransform(scale, 0, 0, scale, 0, 0);
                    ctx.clearRect(0, 0, w, h);
                    ctx.fillStyle = '#0c142260';
                    ctx.beginPath();
                    ctx.rect(0, 0, w, h);
                    ctx.rect(l, t, r - l, b - t);
                    ctx.fill('evenodd');
                    ctx.fillStyle = '#2c90ef38';
                    ctx.fillRect(l, t, r - l, b - t);

                    ctx.lineWidth = 1;
                    ctx.strokeStyle = '#9bd5ffe6';
                    ctx.setLineDash([4, 3]);
                    ctx.beginPath();
                    for (const x of [l, r]) {
                        ctx.moveTo(x, t); ctx.lineTo(x, pt);
                        ctx.moveTo(x, b); ctx.lineTo(x, pb);
                    }
                    for (const y of [t, b]) {
                        ctx.moveTo(l, y); ctx.lineTo(pl, y);
                        ctx.moveTo(r, y); ctx.lineTo(pr, y);
                    }
                    ctx.stroke();
                    ctx.setLineDash([]);
                    ctx.strokeStyle = '#55b5ff';
                    ctx.strokeRect(l, t, r - l, b - t);
                }
                function suppress(event) {
                    if (event.button !== 0) return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                }
                function confirm() {
                    const target = targetFor(pointer ? document.elementFromPoint(...pointer)
                        : Array.from(document.querySelectorAll(':hover')).pop());
                    if (target && !target.matches('iframe,frame')) finish('picked:' + selectorFor(target));
                    return picker.result;
                }
                function escape(event) {
                    if (event.key !== 'Escape') return;
                    event.preventDefault();
                    event.stopImmediatePropagation();
                    finish('cancelled');
                }
                function finish(result) {
                    if (picker.result !== 'pending') return;
                    picker.result = result;
                    clearTimeout(deadline);
                    cancelAnimationFrame(frame);
                    overlay.remove();
                    for (const [type, listener] of Object.entries(listeners))
                        window.removeEventListener(type, listener, true);
                }
                const picker = {
                    result: 'pending',
                    confirm,
                    stop() {
                        finish('cancelled');
                        delete window[token];
                        if (window.__rmtActivePicker === picker) delete window.__rmtActivePicker;
                    }
                };
                const listeners = {pointermove: hover, pointerout: leave, blur: leave,
                    pointerdown: suppress, pointerup: suppress, click: suppress, keydown: escape};
                const deadline = setTimeout(() => finish('cancelled'), 120000);
                window[token] = window.__rmtActivePicker = picker;
                for (const [type, listener] of Object.entries(listeners))
                    window.addEventListener(type, listener, true);
                return 'ready';
            })
        )"
        if (this.Evaluate(script "(" args ")") != "ready")
            throw Error(GetLang("无法在当前网页启动元素拾取。"))
    }

    static GetUrl() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(4096, 0)
        res := DllCall("RMT_Browser\Browser_GetUrl", "Ptr", buf.Ptr, "Int", 4096, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static GetTitle() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        buf := Buffer(4096, 0)
        res := DllCall("RMT_Browser\Browser_GetTitle", "Ptr", buf.Ptr, "Int", 4096, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return StrGet(buf.Ptr, "UTF-8")
    }

    static CaptureScreenshot(filePath, fullPage := 0) {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_CaptureScreenshot", "Ptr", this._Utf8(filePath), "Int", fullPage, "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static CloseTab() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        res := DllCall("RMT_Browser\Browser_CloseTab", "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        return true
    }

    static CloseBrowser() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        port := this.ConnectionPort()
        res := DllCall("RMT_Browser\Browser_CloseBrowser", "Cdecl Int")
        if (res != 0)
            this._ThrowLastError()
        ; 关闭响应可能早于进程退出，先撤销记录，防止再次连接退出中的实例。
        if (port > 0)
            try FileDelete(RmtPaths.Join(this.CDPStateDir(), port ".json"))
        return true
    }

    static ClearCacheAndReload() {
        if (!this.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        result := DllCall("RMT_Browser\Browser_ClearCacheAndReload", "Cdecl Int")
        if (result != 0)
            this._ThrowLastError()
        return true
    }

    static CurrentTabAction(operation, cancelled := "", port := 9222) {
        snapshot := "", hwnd := 0
        for candidate in WinGetList("ahk_class Chrome_WidgetWin_1") {
            BrowserPageInfo.CheckCancelled(cancelled)
            if (!BrowserPageInfo.IsBrowser(candidate) || !DllCall("IsWindowVisible", "Ptr", candidate))
                continue
            try info := BrowserPageInfo.Snapshot(candidate)
            catch OSError
                continue
            if (info.tabs.Length) {
                snapshot := info
                hwnd := candidate
                break
            }
        }
        if (!IsObject(snapshot))
            throw TargetError(GetLang("未找到带标签页的浏览器窗口。"))
        BrowserPageInfo.CheckCancelled(cancelled)
        if (operation == "清空缓存") {
            id := BrowserPageInfo.TargetId(snapshot, port)
            this.SwitchTab(id)
            return this.ClearCacheAndReload()
        }
        if (operation == "关闭") {
            walker := WindowControl._Object(14, WindowControl._Automation())
            for tab in snapshot.tabs {
                if (!tab.selected)
                    continue
                BrowserPageInfo.CheckCancelled(cancelled)
                if (this._InvokeTabClose(tab.element, walker))
                    return true
                tab.selection := WindowControl._Pattern(tab.element, "selection")
                if (tab.selection && this._MiddleClickTab(hwnd, tab, cancelled))
                    return true
                throw Error(GetLang("无法关闭当前标签页。"))
            }
            throw TargetError(GetLang("未找到当前标签页。"))
        }
        commands := Map("后退", 1, "前进", 2, "刷新", 3)
        if (!commands.Has(operation))
            throw ValueError(GetLang("未知的标签页操作。"))
        ; WM_APPCOMMAND 直接交给目标浏览器处理，无需 CDP 或切换前台焦点。
        SendMessage(0x319, hwnd, commands[operation] << 16, , hwnd, , , , 1000)
        return true
    }

    static _InvokeTabClose(tab, walker) {
        child := WindowControl._Object(4, walker, "Ptr", tab)
        while (child) {
            if (RegExMatch(WindowControl._String(child, 30), "^(?:Edge)?TabCloseButton$")) {
                invoke := WindowControl._Pattern(child, "invoke")
                if (invoke) {
                    ComCall(3, invoke)
                    return true
                }
            }
            child := WindowControl._Object(6, walker, "Ptr", child)
        }
        return false
    }

    static _MiddleClickTab(hwnd, tab, cancelled) {
        ; 固定标签页可能没有关闭按钮，中键只发送到当前匹配窗口的标签页位置。
        if (WindowControl._Int(tab.element, 38)) ; get_CurrentIsOffscreen
            return false
        rect := Buffer(16)
        ComCall(43, tab.element, "Ptr", rect)
        left := NumGet(rect, 0, "Int"), top := NumGet(rect, 4, "Int")
        right := NumGet(rect, 8, "Int"), bottom := NumGet(rect, 12, "Int")
        if (right <= left || bottom <= top)
            return false
        point := Buffer(8)
        NumPut("Int", (left + right) // 2, "Int", (top + bottom) // 2, point)
        if (!DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", point))
            return false
        ControlClick("x" NumGet(point, 0, "Int") " y" NumGet(point, 4, "Int"), hwnd, , "Middle", 1, "NA Pos")
        ; 等浏览器处理这次点击，再继续切换或关闭其他标签页。
        loop 10 {
            if (cancelled())
                break
            try {
                if (!WindowControl._Int(tab.selection, 6))
                    return true
            } catch as e {
                try RMTLogDiag("浏览器", "检查标签选中状态失败: " e.Message)
                return true
            }
            Sleep(25)
        }
        return false
    }
}

; 宏指令执行分发函数

#Include BrowserCommand.ahk
