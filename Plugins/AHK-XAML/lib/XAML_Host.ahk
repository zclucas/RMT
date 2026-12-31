#Requires AutoHotkey v2.0
#SingleInstance Force
#Include "XAML_Config.ahk"


class CodeBox {
    static Init() {
        if !DllCall("GetModuleHandle", "Str", "msftedit.dll", "Ptr")
            DllCall("LoadLibrary", "Str", "msftedit.dll", "Ptr")
    }

    static Add(guiObj, options, text := "", fgColor := 0xE0E0E0) {
        this.Init()

        ; Extract background option to handle natively for RichEdit
        bkgColor := 0x1E1E1E
        if RegExMatch(options, "i)Background([0-9a-fA-F]{6})", &m) {
            bkgColor := Integer("0x" m[1])
            options := RegExReplace(options, "i)Background[0-9a-fA-F]{6}", "")
        }

        ; Normalize newlines to CR for perfectly accurate regex index mapping
        text := StrReplace(StrReplace(text, "`r`n", "`n"), "`n", "`r")

        ; Base RichEdit properties: WS_VSCROLL | WS_HSCROLL | ES_READONLY | ES_NOHIDESEL | ES_AUTOHSCROLL | ES_AUTOVSCROLL | ES_MULTILINE
        ctrl := guiObj.Add("Custom", "ClassRichEdit50W +0x003009C4 " options, "")

        bgrBkg := ((bkgColor & 0xFF0000) >> 16) | (bkgColor & 0x00FF00) | ((bkgColor & 0x0000FF) << 16)
        SendMessage(0x0443, 0, bgrBkg, ctrl.Hwnd) ; EM_SETBKGNDCOLOR

        SendMessage(0x000C, 0, StrPtr(text), ctrl.Hwnd) ; WM_SETTEXT

        this.SetFormat(ctrl.Hwnd, fgColor, true, false)
        this.Highlight(ctrl.Hwnd, text)

        return ctrl
    }

    static Highlight(hwnd, text) {
        SendMessage(0x000B, 0, 0, hwnd) ; Disable redraw during syntax highlighting

        colors := Map(
            "Comment", 0x6A9955, "String", 0xCE9178, "Keyword", 0x569CD6,
            "Type", 0x4EC9B0, "Number", 0xB5CEA8, "Punctuation", 0x8F8F8F,
            "XMLTag", 0x569CD6, "Error", 0xF44747, "LogAt", 0xC586C0
        )

        ; Rule priority order is essential (later items overwrite earlier matches)
        rules := [{ p: "[\{\}\(\)\[\]<>]", c: colors["Punctuation"], b: false }, { p: "\b\d+(\.\d+)?\b", c: colors["Number"], b: false }, { p: "\b(string|int|bool|var|object|double|float|long|Exception)\b", c: colors["Type"], b: true }, { p: "\b(if|else|while|for|foreach|return|class|static|void|public|private|protected|async|await|try|catch|using|namespace|new)\b", c: colors["Keyword"], b: true }, { p: "\b(true|false|null)\b", c: colors["Keyword"], b: true }, { p: "\b(Error|Exception|Fail|Failed|Critical|FATAL|ERROR)\b", c: colors["Error"], b: true }, { p: "\b(at|in|line)\b", c: colors["LogAt"], b: false }, { p: "<\/?[\w:-]+>?", c: colors["XMLTag"], b: true }, { p: '(?m)".*?"', c: colors["String"], b: false }, { p: "(?m)'.*?'", c: colors["String"], b: false }, { p: "(?m)//.*", c: colors["Comment"], b: false }, { p: "(?s)<!--.*?-->", c: colors["Comment"], b: false }, { p: "(?s)/\*.*?\*/", c: colors["Comment"], b: false }
        ]

        for rule in rules {
            pos := 1
            while (match := RegExMatch(text, rule.p, &m, pos)) {
                this.SetSel(hwnd, match - 1, match - 1 + m.Len[0])
                this.SetFormat(hwnd, rule.c, false, rule.b)
                pos := match + m.Len[0]
            }
        }

        this.SetSel(hwnd, 0, 0)
        SendMessage(0x000B, 1, 0, hwnd) ; Re-enable redraw
        DllCall("InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
    }

    static SetSel(hwnd, start, end) {
        cr := Buffer(8, 0)
        NumPut("Int", start, cr, 0)
        NumPut("Int", end, cr, 4)
        SendMessage(0x0437, 0, cr.Ptr, hwnd) ; EM_EXSETSEL
    }

    static SetFormat(hwnd, colorRGB, isDefault := false, bold := false) {
        bgr := ((colorRGB & 0xFF0000) >> 16) | (colorRGB & 0x00FF00) | ((colorRGB & 0x0000FF) << 16)
        cf2 := Buffer(116, 0)
        NumPut("UInt", 116, cf2, 0)

        mask := 0x40000000 ; CFM_COLOR
        effects := 0
        if (bold) {
            mask |= 0x00000001 ; CFM_BOLD
            effects |= 0x00000001 ; CFE_BOLD
        }

        NumPut("UInt", mask, cf2, 4)
        NumPut("UInt", effects, cf2, 8)
        NumPut("UInt", bgr, cf2, 20)
        SendMessage(0x0444, isDefault ? 4 : 1, cf2.Ptr, hwnd) ; EM_SETCHARFORMAT
    }
}

class XAMLHost {
    ; 可选下拉项转换器，由宿主应用注册；通用库不依赖业务变量。
    static ComboItemNormalizer := 0
    ; 可选的业务观察器；界面库不依赖应用的反馈系统。
    static ActivityObserver := 0
    static ErrorContextProvider := 0

    _RunDiagnosticCallback(callback, args*) {
        previous := ""
        provider := XAMLHost.ErrorContextProvider
        try {
            if (this.HasOwnProp("feedbackEditor") && IsObject(provider))
                previous := provider.Call(this, "enter")
            return callback.Call(args*)
        } catch as err {
            if (!err.HasOwnProp("RmtCommandContext") && this.HasOwnProp("feedbackEditor") && IsObject(provider))
                try err.RmtCommandContext := provider.Call(this)
            throw err
        } finally {
            if (this.HasOwnProp("feedbackEditor") && IsObject(provider))
                provider.Call(this, "leave", previous)
        }
    }
    static LastTheme := "Dark Mica (Win 11)"
    static LastThemeIni := ""
    static LastScale := "Balanced"
    static LastRadius := "Smooth (8)"
    static LastIcon := 0
    static _instances := Map()
    static _msgHooked := false
    static daemonHwnd := 0
    static daemonProcessHandle := 0
    static daemonReceiver := 0
    static instanceCounter := 0
    static queryCounter := 0
    static _appDir := ""
    static CLR_Started := false
    static CLR_BridgeAssembly := ""
    static CLR_AppDomain := ""
    static CLR_BridgeClass := ""

    static GetAppDir() {
        if (XAMLHost._appDir != "")
            return XAMLHost._appDir
        
        if (A_IsCompiled) {
            XAMLHost._appDir := RmtPaths.Script()
        } else {
            SplitPath(A_LineFile, , &libDir)
            XAMLHost._appDir := RmtPaths.Join(libDir, "..")
        }
        
        logDir := RmtPaths.App("Log")
        if !DirExist(logDir)
            DirCreate(logDir)
        cacheDir := RmtPaths.App("Cache")
        if !DirExist(cacheDir)
            DirCreate(cacheDir)
        if !DirExist(RmtPaths.Join(XAMLHost._appDir, "Cache"))
            DirCreate(RmtPaths.Join(XAMLHost._appDir, "Cache"))

        EnvSet("RMT_LOG_DIR", logDir)
        EnvSet("RMT_CACHE_DIR", cacheDir)
            
        return XAMLHost._appDir
    }

    ; 日志统一由 RMT 的 LogUtil 按通道写入（Log\Plugin 等），库内不再直接写文件。
    static GetLogDir() {
        return RmtPaths.App("Log")
    }

    static GetEngineDllName() {
        global CUSTOM_DLL_BUNDLE_NAME, XAML_ENABLE_WEBVIEW, XAML_ENABLE_AVALONEDIT, XAML_ENABLE_DOCUMENT, XAML_ENABLE_SHADERS
        if (IsSet(CUSTOM_DLL_BUNDLE_NAME) && CUSTOM_DLL_BUNDLE_NAME != "")
            return CUSTOM_DLL_BUNDLE_NAME
        if (A_Args.Length > 0 && A_Args[1] == "/build") {
            if (A_Args.Length > 1 && A_Args[2] != "")
                return A_Args[2]
            SplitPath(A_ScriptName, , , , &nameNoExt)
            return nameNoExt "_bundled.dll"
        }
        if (A_IsCompiled) {
            depDir := RmtPaths.Script("Plugins\AHK-XAML\lib\dep\")
            ; 开发编译使用项目已有的 WebView2 引擎，发行包仍优先使用打包文件名。
            if (!FileExist(depDir "ahk-xaml.dll") && FileExist(depDir "ahk-xaml-wv2.dll"))
                return "ahk-xaml-wv2.dll"
            return "ahk-xaml.dll"
        }
        suffix := ""
        if (IsSet(XAML_ENABLE_WEBVIEW) && XAML_ENABLE_WEBVIEW)
            suffix .= "-wv2"
        if (IsSet(XAML_ENABLE_AVALONEDIT) && XAML_ENABLE_AVALONEDIT)
            suffix .= "-ava"
        if (IsSet(XAML_ENABLE_DOCUMENT) && XAML_ENABLE_DOCUMENT)
            suffix .= "-docs"
        if (IsSet(XAML_ENABLE_SHADERS) && XAML_ENABLE_SHADERS)
            suffix .= "-fx"
        return "ahk-xaml" suffix ".dll"
    }

    __New(xaml := "", exePath := "", ownerHwnd := 0) {
        if (!A_IsCompiled) {
            XAMLHost.RestoreWebView2Dlls()
            XAMLHost.RestoreAvalonEditDlls()
            XAMLHost.RestoreDocumentDlls()
        }
        XAMLHost.instanceCounter++
        this.id := "WPF_" A_TickCount "_" XAMLHost.instanceCounter "_" Random(1000, 9999)
        XAMLHost._instances[this.id] := this

        if (InStr(xaml, "%Width%"))
            xaml := StrReplace(xaml, "%Width%", "940")
        if (InStr(xaml, "%Height%"))
            xaml := StrReplace(xaml, "%Height%", "700")
        if (InStr(xaml, "%ResizeMode%"))
            xaml := StrReplace(xaml, "%ResizeMode%", "CanResize")
        if (InStr(xaml, "%FontSize%"))
            xaml := StrReplace(xaml, "%FontSize%", String(XAMLHost.GetDesignFontSize()))

        this.xaml := xaml
        this.exePath := exePath
        this.ownerHwnd := ownerHwnd
        this.events := Map()
        this.tracked := Map()
        this.wpfHwnd := 0
        this._closeRequested := false
        this.pid := 0
        this.skipFontScale := false
        ; 建窗是否走异步通道（共享内存 + PostMessage）。
        ; 建窗 XAML 常达数十 KB，WM_COPYDATA 仅支持 SendMessage，须等待 daemon 取走；
        ; daemon 繁忙时该等待为数十至数百毫秒，期间主线程阻塞，其他窗口刷新停滞。
        ; 默认走同步路径，由调用方按需开启。
        this.asyncCreate := false
        this._createMap := 0
        this._createAtom := 0
        ; 更新是否走异步通道（共享内存 + 序号 + 回执）。开启后 Update / BatchUpdate /
        ; SendRaw 入队即返回，不再等引擎把整批属性执行完；只影响「已经就绪」的窗口。
        ; 单槽只有在引擎写入完成序号后才能复用。旧版引擎继续使用同步更新。
        this.asyncUpdate := false
        this._asyncReady := false
        this._asyncLegacy := false
        this._asyncQ := []
        this._asyncSeq := 0
        this._asyncInFlight := 0
        this._asyncConfirmPtr := 0
        this._asyncStartedPtr := 0
        this._asyncSlotGeneration := 0
        XAMLHost.GetAppDir()
        ; 引擎崩溃转储不是日志：放 Cache\Build，与引擎共用 RMT_XAML_BUILD_DIR
        buildDir := RmtPaths.App("Cache\Build")
        try if !DirExist(buildDir)
            DirCreate(buildDir)
        EnvSet("RMT_XAML_BUILD_DIR", buildDir)
        this.errLog := RmtPaths.Join(buildDir, "AhkWpfError.log")


        this.receiver := Gui()
        DllCall("user32\ChangeWindowMessageFilterEx", "Ptr", this.receiver.Hwnd, "UInt", 0x004A, "UInt", 1, "Ptr", 0)

        if (!XAMLHost._msgHooked) {
            OnMessage(0x004A, ObjBindMethod(XAMLHost, "OnCopyData"), 255)
            XAMLHost._msgHooked := true
        }
        if (IsObject(XAMLHost.ActivityObserver))
            try XAMLHost.ActivityObserver.Call(this, "Window", "Created", Error().Stack)
    }

    OnEvent(controlName, eventName, callback, priority := 0) {
        if !this.events.Has(controlName)
            this.events[controlName] := Map()
        if !this.events[controlName].Has(eventName)
            this.events[controlName][eventName] := []

        evtObj := { Callback: callback, Priority: priority, LimitFPS: 0, QueueLimited: false }
        this.events[controlName][eventName].Push(evtObj)

        ; 窗口已开再登记的事件不会随建窗载荷送达引擎，必须现挂一次；
        ; 否则调用方忘了配 BindEventBatched 时回调永远不触发（静态绑定的静默失效）。
        ; 建窗期（wpfHwnd 还没回填）跳过——那份事件表 Show 时统一打包发出。
        if (this.wpfHwnd)
            try this.BindEventBatched(controlName, eventName)

        ; Return a chainable config object for this event registration
        return { Limit: (thisObj, fps, queue := false) => (evtObj.LimitFPS := fps, evtObj.QueueLimited := queue, this) }
    }

    Track(controlName) {
        this.tracked[controlName] := true
    }

    IsDevToolsWindow() {
        if (!IsSet(XAML_DevTools_Instance) || !IsObject(XAML_DevTools_Instance))
            return false
        try {
            if (HasProp(XAML_DevTools_Instance, "app") && XAML_DevTools_Instance.app && HasProp(XAML_DevTools_Instance.app, "host") && XAML_DevTools_Instance.app.host)
                return (this.id == XAML_DevTools_Instance.app.host.id)
        }
        return false
    }

    Update(controlName, propertyName, valueStr) {
        if (propertyName == "AddItem" && IsObject(XAMLHost.ComboItemNormalizer))
            XAMLHost.ComboItemNormalizer.Call(&propertyName, &valueStr)
        ; 动态注入的 XAML（AddXamlItem/InsertXamlItem/Document）与 Show 一致应用字体缩放，
        ; 否则设置页等运行时内容不随「字体大小」缩放，导致与主题窗口等烘焙内容字号不一致
        if (propertyName = "AddXamlItem" || propertyName = "InsertXamlItem" || propertyName = "Document")
            valueStr := XAMLHost.ApplyFontSizeDelta(valueStr, this.IsFontScaleSkipped())
        else if (propertyName = "FontSizeCustom" && IsNumber(valueStr)) {
            valueStr := String(XAMLHost.FormatFontSize(valueStr))
        }
        else if (propertyName = "FontSize" && IsNumber(valueStr))
            valueStr := String(XAMLHost.FormatFontSize(XAMLHost.ScaleFontSize(valueStr, this.IsFontScaleSkipped())))
        ; Window.Close 必须异步：若用 SendMessage 同步关窗，WPF Closing 回调里再 SendMessage 回 AHK 会死锁，
        ; 导致引擎卡死、之后所有 XAML 界面都打不开。
        ; 而且必须排在下面的 wpfHwnd 判空之前：句柄还没回填（窗口刚建、LoadedHwnd 未到）时，
        ; 关窗请求会被塞进 _updateQueue 等一个永远不会再来的 flush，窗口就关不掉了。
        if (controlName = "Window" && (propertyName = "Close" || propertyName = "close")) {
            this._closeRequested := true
            ; 异步创建可能还在消息队列中，保留映射到 LoadedHwnd，以便收到句柄后补发关闭。
            try this._ReleaseAsyncUpdSlot()
            if this.wpfHwnd
                DllCall("user32\PostMessageW", "Ptr", this.wpfHwnd, "UInt", 0x0010, "Ptr", 0, "Ptr", 0) ; WM_CLOSE
            else
                this._pendingClose := true   ; 等 LoadedHwnd 拿到句柄后补发
            return
        }
        if !this.wpfHwnd {
            if !this.HasOwnProp("_updateQueue")
                this._updateQueue := []
            this._updateQueue.Push({ type: "single", ctrl: controlName, prop: propertyName, val: valueStr })
            return
        }
        if (propertyName = "FontSizeCustom")
            propertyName := "FontSize"
        val := StrReplace(valueStr, "`r", "&#x0D;")
        val := StrReplace(val, "`n", "&#x0A;")
        payload := controlName "|" propertyName "|" val
        ; 收集模式：仅拼接不发送，由 EndCollect 统一投递（建窗后补主题与样式）
        if (this.HasOwnProp("_collectBuf")) {
            this._collectBuf .= (this._collectBuf == "" ? "" : "`n") payload
            return
        }
        ; 异步：入队即返回，由 _AsyncPump 按「一帧一帧、收到回执再发」投递。
        ; 引擎忙时不会再把这期间的主线程一起挂住（原来一次 SendMessage 可以等数百毫秒）。
        if (this.asyncUpdate && this._asyncConfirmPtr) {
            this._AsyncEnqueue(payload)
            return
        }
        if (!this.IsDevToolsWindow()) {
            XAMLHost.LogDevTools("OUT", payload)
        }
        buf := Buffer(StrPut(payload, "UTF-8"))
        StrPut(payload, buf, "UTF-8")

        cds := Buffer(A_PtrSize * 3)
        NumPut("Ptr", 0, cds, 0)
        NumPut("UInt", buf.Size, cds, A_PtrSize)
        NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)

        XAMLHost.SendCopyData(this.wpfHwnd, cds, XAMLHost._ControlTimeout(controlName))
        ; 注意：Opacity 由引擎 LWA_ALPHA 处理。禁止此处 WinHide/WinShow，否则会出现「白壳→隐藏→再显示」。
    }

    ; 窗口级鼠标移动按需开：主窗 AI 分栏、宏编辑器侧栏逻辑树都要 Window 级坐标，
    ; 但它们常复用同一个 ui（侧栏 attach 到主窗），所以用计数而不是布尔——谁需要谁加，
    ; 归零才关。日常没人拖时完全不回传，省掉每秒几十条全量状态报文。
    SetWindowMouseMove(on) {
        n := this.HasOwnProp("_winMouseMoveUsers") ? this._winMouseMoveUsers : 0
        n += on ? 1 : -1
        if (n < 0)
            n := 0
        this._winMouseMoveUsers := n
        try this.Update("CONFIG", "MouseMoveReport", n > 0 ? "1" : "0")
    }

    ; 给动态注入的控件补挂 WPF 事件。逐条 Update(ctrl,"BindEvent",evt) 每条都是一次同步
    ; 跨进程往返，一个折叠行 12 个按钮、一个侧栏 20 个控件就够呛。这里攒到本轮末尾，
    ; 用引擎的 RebindEvents 批量格式（ctrl:event,ctrl:event,...）一次发完。
    BindEventBatched(ctrl, evt) {
        if !this.HasOwnProp("_bindBatch") {
            this._bindBatch := []
            this._bindBatchTick := ObjBindMethod(this, "_FlushBindBatch")
        }
        this._bindBatch.Push(ctrl ":" evt)
        SetTimer(this._bindBatchTick, -1)
    }

    _FlushBindBatch() {
        if !this.HasOwnProp("_bindBatch") || !this._bindBatch.Length
            return
        pending := this._bindBatch
        this._bindBatch := []
        ; 同批里去重：OnEvent 已自动补挂一次，调用方再显式 BindEventBatched 会重复
        seen := Map()
        batch := ""
        for item in pending {
            if (seen.Has(item))
                continue
            seen[item] := true
            batch .= item ","
        }
        batch := RTrim(batch, ",")
        if (batch != "")
            try this.Update("Window", "RebindEvents", batch)
    }

    BatchUpdate(updatesArray) {
        if !this.wpfHwnd {
            if !this.HasOwnProp("_updateQueue")
                this._updateQueue := []
            this._updateQueue.Push({ type: "batch", arr: updatesArray })
            return
        }

        payload := this._BuildBatchPayload(updatesArray)

        if (payload != "") {
            ; 收集模式：仅拼接不发送，由 EndCollect 统一投递
            if (this.HasOwnProp("_collectBuf")) {
                this._collectBuf .= (this._collectBuf == "" ? "" : "`n") RTrim(payload, "`n")
                return
            }
            ; 异步：入队即返回（同 BatchUpdate 的多行格式，引擎一次结算布局）
            if (this.asyncUpdate && this._asyncConfirmPtr) {
                this._AsyncEnqueue(RTrim(payload, "`n"))
                return
            }
            if (!this.IsDevToolsWindow()) {
                XAMLHost.LogDevTools("OUT", payload)
            }
            buf := Buffer(StrPut(payload, "UTF-8"))
            StrPut(payload, buf, "UTF-8")

            cds := Buffer(A_PtrSize * 3)
            NumPut("Ptr", 0, cds, 0)
            NumPut("UInt", buf.Size, cds, A_PtrSize)
            NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)

            XAMLHost.SendCopyData(this.wpfHwnd, cds)
        }
    }

    ; ---------------------------------------------------------------
    ; 收集模式：区间内的 Update / BatchUpdate 仅拼接指令，不发送。
    ;
    ; 建窗后需补主题（约 30 条 Resource）与窗口位置尺寸，逐条发送即十余次同步 IPC，
    ; 每次均须等待 daemon 处理完成，主线程将被占用数十至数百毫秒，
    ; 其他窗口（含悬浮窗）的刷新定时器随之停滞。
    ;
    ; 合并为一条多行 payload 一次发送：引擎侧 ProcessMessage 按行解析，
    ; 并以 DisableProcessing 使这些失效仅结算一次布局，语义不变。
    ; ---------------------------------------------------------------
    BeginCollect() {
        this._collectBuf := ""
    }

    Collecting() {
        return this.HasOwnProp("_collectBuf")
    }

    EndCollect() {
        if (!this.HasOwnProp("_collectBuf"))
            return ""
        buf := this._collectBuf
        this.DeleteProp("_collectBuf")
        return buf
    }

    ; 指令编辑器事件统一合并刷新。独立于初始化与显式收集，嵌套回调沿用外层区间。
    RunEditorRefresh(callback, args*) {
        if (!this.wpfHwnd || this.Collecting())
            return callback.Call(args*)
        this.BeginCollect()
        this._editorRefreshActive := true
        try return callback.Call(args*)
        finally {
            this._editorRefreshActive := false
            this.SendRaw(this.EndCollect())
        }
    }

    ; 读取刚更新的值前，先同步数据操作；显隐、尺寸等留到回调结束，避免中间布局闪现。
    ; 明确查询布局属性或全部状态时须完整同步，保持 Query 的写后读语义。
    _FlushEditorRefresh(names*) {
        if (!this.HasOwnProp("_editorRefreshActive") || !this._editorRefreshActive || !this.Collecting() || this._collectBuf == "")
            return
        flushLayout := false
        for name in names {
            parts := StrSplit(name, ">", , 2)
            if (name == "*" || (parts.Length == 2 && (this._IsEditorVisualProperty(parts[2])
                || RegExMatch(parts[2], "^(Actual|Desired|Render)"))))
                flushLayout := true
        }
        pending := this._collectBuf
        this._collectBuf := ""
        data := ""
        for line in StrSplit(pending, "`n") {
            parts := StrSplit(line, "|", , 3)
            if (!flushLayout && parts.Length >= 2 && this._IsEditorVisualProperty(parts[2]))
                this._collectBuf .= (this._collectBuf == "" ? "" : "`n") line
            else
                data .= (data == "" ? "" : "`n") line
        }
        if (data != "")
            this.SendRaw(data)
    }

    _IsEditorVisualProperty(property) {
        return RegExMatch(property, "i)^(Visibility|(?:Min|Max)?(?:Width|Height)|Margin|Padding|HorizontalAlignment|VerticalAlignment|Opacity|Background|Foreground|BorderBrush|BorderThickness|FontSize|FontWeight|IsEnabled)$")
    }

    _RunEditorCallback(callback, state, control, event) {
        ; 定时回调可能晚于 WM_CLOSE，或同步查询期间收到关窗消息。
        if (this._closeRequested || !this.wpfHwnd)
            return
        ; 同一窗口只允许一个在途查询。保留事件，让当前查询先取回结果。
        if (this.HasOwnProp("_queryWaiting") && this._queryWaiting) {
            SetTimer(ObjBindMethod(this, "_RunEditorCallback", callback, state, control, event), -16)
            return
        }
        try return this.RunEditorRefresh(callback, state, control, event)
        catch as err {
            if ((this._closeRequested || !this.wpfHwnd)
                && (err.What == "XAMLHost.SendCopyData" || err.What == "XAMLHost.Query"))
                return
            throw
        }
    }

    ; 直接发送已拼装的多行指令（收集模式的产物）
    ; 收集首帧时会把分批发送的逻辑树行重新合并。按完整命令拆包，
    ; 保持 InitialBatch 在首包、InitialUpdateComplete 在末包。
    _SendInitialBatch(text) {
        start := 1
        macroRows := InStr(text, "`nMacroTree|MacroRow")
        timeoutMs := macroRows ? XAMLHost._ControlTimeout("MacroTree") : 2000
        if StrLen(text)>262144 && macroRows {
            while (cut := InStr(text, "`n", true, start+262144)) {
                this.SendRaw(SubStr(text,start,cut-start+1),timeoutMs)
                start := cut+1
            }
        }
        if start<=StrLen(text)
            this.SendRaw(start==1 ? text : SubStr(text,start),timeoutMs)
    }

    SendRaw(text,timeoutMs := 2000) {
        ; 回调可能已异步关窗；finally 中收集的刷新不得再发送给正在销毁的窗口。
        if (this._closeRequested || !this.wpfHwnd || text == "")
            return false
        ; 异步：整段同样是一帧多行指令，排队投递即可
        if (this.asyncUpdate && this._asyncConfirmPtr) {
            this._AsyncEnqueue(text)
            return true
        }
        buf := Buffer(StrPut(text, "UTF-8"))
        StrPut(text, buf, "UTF-8")
        cds := Buffer(A_PtrSize * 3)
        NumPut("Ptr", 0, cds, 0)
        NumPut("UInt", buf.Size, cds, A_PtrSize)
        NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)
        XAMLHost.SendCopyData(this.wpfHwnd, cds, timeoutMs)
        return true
    }

    ; 批量更新指令转多行 payload（BatchUpdate 与异步版本共用）
    _BuildBatchPayload(updatesArray) {
        payload := ""
        for updateObj in updatesArray {
            if (!updateObj.HasProp("ControlName") || !updateObj.HasProp("PropertyName") || !updateObj.HasProp("Value"))
                continue

            propertyName := updateObj.PropertyName
            val := String(updateObj.Value)
            if (propertyName == "AddItem" && IsObject(XAMLHost.ComboItemNormalizer))
                XAMLHost.ComboItemNormalizer.Call(&propertyName, &val)
            if (propertyName = "AddXamlItem" || propertyName = "InsertXamlItem" || propertyName = "Document")
                val := XAMLHost.ApplyFontSizeDelta(val, this.IsFontScaleSkipped())
            else if (propertyName = "FontSizeCustom" && IsNumber(val)) {
                val := String(XAMLHost.FormatFontSize(val))
                propertyName := "FontSize"
            }
            else if (propertyName = "FontSize" && IsNumber(val))
                val := String(XAMLHost.FormatFontSize(XAMLHost.ScaleFontSize(val, this.IsFontScaleSkipped())))
            val := StrReplace(val, "`r", "&#x0D;")
            val := StrReplace(val, "`n", "&#x0A;")
            payload .= updateObj.ControlName "|" propertyName "|" val "`n"
        }
        return payload
    }

    ; ---------------------------------------------------------------
    ; 异步批量更新：写共享内存 + PostMessage，不等待引擎回执
    ;
    ; 主窗口首次填充时单次 BatchUpdate 需设置数百条属性。IPC 虽仅一次，但引擎在
    ; WndProc 中同步逐条执行，SendMessage 须等待其完成（实测 344ms），期间主线程
    ; 无法处理其他任务。改走本通道后，发送即返回。
    ;
    ; 仅用于显式开启 asyncUpdate 的窗口（目前为主窗口）；任一环节失败即回退同步。
    ; ---------------------------------------------------------------
    static _asyncUpdMsg := 0
    static _asyncUpdSlotSize := 4 * 1024 * 1024

    static AsyncUpdateMsg() {
        if (!XAMLHost._asyncUpdMsg)
            XAMLHost._asyncUpdMsg := DllCall("user32\RegisterWindowMessageW", "Str", "RMT_HUD_TEXT", "UInt")
        return XAMLHost._asyncUpdMsg
    }

    ; 创建或复用本窗口的更新槽，并将槽名告知引擎（该步骤同步，引擎仅保存名称）
    _EnsureAsyncUpdSlot() {
        if (this.HasOwnProp("_asyncUpdPtr") && this._asyncUpdPtr
            && (this._asyncReady || this._asyncLegacy)
            && this.HasOwnProp("_asyncUpdHwnd") && this._asyncUpdHwnd == this.wpfHwnd)
            return true
        this._ReleaseAsyncUpdSlot()
        ; 旧引擎仍会识别 V3 前缀；每次挂接用新名称，防止沿用旧槽的握手数据。
        name := "RMT_XAU_V3_R4_" this.id "_" (++this._asyncSlotGeneration)
        size := XAMLHost._asyncUpdSlotSize
        hMap := DllCall("kernel32\CreateFileMappingW", "Ptr", -1, "Ptr", 0, "UInt", 4
            , "UInt", 0, "UInt", size + 16, "Str", name, "Ptr")
        if (!hMap)
            return false
        p := DllCall("kernel32\MapViewOfFile", "Ptr", hMap, "UInt", 6, "UInt", 0, "UInt", 0, "UPtr", size + 16, "Ptr")
        if (!p) {
            DllCall("kernel32\CloseHandle", "Ptr", hMap)
            return false
        }
        ; 引擎按名称 OpenFileMapping，句柄需保留至窗口销毁
        this._asyncUpdMap := hMap
        this._asyncUpdPtr := p
        this._asyncUpdHwnd := this.wpfHwnd
        this._asyncReady := false
        this._asyncLegacy := false
        try this.Update("Window", "AsyncAttach", name)
        ; 共享槽尾部存协议版本、完成序号；4 版另存开始处理的序号。
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (this._asyncUpdPtr != p)
                return false
            version := NumGet(p + size + 4, "UInt")
            if (version == 3 || version == 4) {
                this._asyncConfirmPtr := p + size + 8
                this._asyncStartedPtr := version == 4 ? p + size + 12 : 0
                this._asyncReady := true
                return true
            }
        } finally {
            Critical(previousCritical)
        }
        ; 旧引擎靠握手事件区分原始直写格式。排队更新仍走同步路径。
        deadline := A_TickCount + 300
        while (!this._asyncReady && A_TickCount < deadline)
            Sleep(2)
        if (!this._asyncReady)
            this._asyncLegacy := true
        return this._asyncUpdPtr == p
    }

    _ReleaseAsyncUpdSlot() {
        this._asyncConfirmPtr := 0
        this._asyncStartedPtr := 0
        if (this.HasOwnProp("_asyncUpdPtr") && this._asyncUpdPtr) {
            try DllCall("kernel32\UnmapViewOfFile", "Ptr", this._asyncUpdPtr)
            this._asyncUpdPtr := 0
        }
        if (this.HasOwnProp("_asyncUpdMap") && this._asyncUpdMap) {
            try DllCall("kernel32\CloseHandle", "Ptr", this._asyncUpdMap)
            this._asyncUpdMap := 0
        }
        this._asyncUpdHwnd := 0
        this._asyncReady := false
        this._asyncLegacy := false
        this._asyncInFlight := 0
        this._asyncQ := []
    }

    ; 异步投递一帧已拼装的多行指令。返回 false 表示通道不可用，调用方回退同步发送。
    ; 槽布局：+0 长度 / +4 序号 / +8 正文。序号由调用方给，引擎处理完原样回执。
    UpdateRawAsync(text, seq := 0) {
        if (!this.wpfHwnd || text == "")
            return false
        ; 排队帧已经挂接，发送期间不可重新挂槽并清空队列。
        if (seq) {
            if (!this._asyncConfirmPtr || this._asyncUpdHwnd != this.wpfHwnd)
                return false
        } else if (this._asyncInFlight || this._asyncQ.Length || !this._EnsureAsyncUpdSlot()) {
            return false
        }
        n := StrPut(text, "UTF-8") - 1
        p := this._asyncUpdPtr
        if (this._asyncLegacy) {
            ; 旧版引擎：+0 长度 / +4 正文，没有序号也没有回执
            if (n <= 0 || n + 4 > XAMLHost._asyncUpdSlotSize)
                return false
            StrPut(text, p + 4, "UTF-8")
            NumPut("UInt", n, p, 0)
        } else {
            if (n <= 0 || n + 8 > XAMLHost._asyncUpdSlotSize)
                return false
            StrPut(text, p + 8, "UTF-8")
            NumPut("UInt", n, p, 0)
            NumPut("UInt", seq, p, 4)
        }
        wakeSeq := this._asyncStartedPtr ? seq : 0
        sent := this._PostAsyncWake(wakeSeq)
        ; 帧已发布到槽内。4 版即使首次投递失败，也由定时器重投同一序号。
        return sent || wakeSeq != 0
    }

    _PostAsyncWake(seq) {
        try return DllCall("user32\PostMessageW", "Ptr", this.wpfHwnd
            , "UInt", XAMLHost.AsyncUpdateMsg(), "Ptr", seq, "Ptr", 0, "Int") != 0
        return false
    }

    BatchUpdateAsync(updatesArray) {
        payload := this._BuildBatchPayload(updatesArray)
        if (payload == "" || !this._EnsureAsyncUpdSlot() || !this._asyncConfirmPtr)
            return false
        return this._AsyncEnqueue(RTrim(payload, "`n"))
    }

    ; ---------------------------------------------------------------
    ; 异步更新队列
    ;
    ; 单槽 + 单条唤醒消息，天然不能并发：第二帧写在引擎取走第一帧之前就等于覆盖。
    ; 所以这里串成「发一帧 → 等引擎回执 → 发下一帧」，期间新到的更新只入队。
    ; 同一轮里连着的多次 Update 会被合并成一帧（一次布局结算），比逐条同步快得多。
    ;
    ; 回执只负责唤醒发送方。是否可复用共享槽，以引擎写入的完成序号为准。
    ; ---------------------------------------------------------------
    _AsyncEnqueue(text) {
        if (text == "")
            return true
        if (this._asyncQ.Length >= 1024)
            this._AsyncCheckCompletion()
        if (this._asyncQ.Length >= 1024)
            throw Error("界面更新积压，请稍后重试。", "XAMLHost._AsyncEnqueue")
        this._asyncQ.Push(text)
        this._AsyncPump()
        return true
    }

    _AsyncPump() {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (this._asyncInFlight || !this._asyncQ.Length)
                return
            parts := this._asyncQ
            this._asyncQ := []
            text := ""
            for part in parts
                text .= (text == "" ? "" : "`n") part
            seq := Mod(this._asyncSeq, 0x7FFFFFFF) + 1
            this._asyncSeq := seq
            this._asyncInFlight := seq
            if (!this.IsDevToolsWindow())
                XAMLHost.LogDevTools("OUT", text)
            if (this.UpdateRawAsync(text, seq)) {
                SetTimer(ObjBindMethod(this, "_AsyncTimeout", seq, A_TickCount), this._asyncStartedPtr ? -150 : -800)
                return
            }
            this._asyncInFlight := 0
            this.asyncUpdate := false
        } finally {
            Critical(previousCritical)
        }
        ; 投递失败或帧超出共享槽容量，退回同步发送。
        this._SendPayloadSync(text)
    }

    _AsyncTimeout(seq, sentAt, reported := false) {
        if (this._asyncInFlight != seq || this._AsyncCheckCompletion(seq))
            return
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (this._asyncInFlight != seq)
                return
            if (!DllCall("user32\IsWindow", "Ptr", this.wpfHwnd, "Int")) {
                this._ReleaseAsyncUpdSlot()
                return
            }
            canRetry := this._asyncStartedPtr != 0
            started := canRetry && NumGet(this._asyncStartedPtr, "UInt") == seq
            ; 只补发唤醒，不重写帧；引擎正在处理时仅查询完成序号。
            if (canRetry && !started)
                this._PostAsyncWake(seq)
            elapsed := A_TickCount - sentAt
            report := !reported && elapsed >= 800
            nextCheck := canRetry && !started && elapsed >= 800 ? -1000 : -150
            SetTimer(ObjBindMethod(this, "_AsyncTimeout", seq, sentAt, reported || report), nextCheck)
        } finally {
            Critical(previousCritical)
        }
        if (report) {
            phase := !canRetry ? "waiting-completion" : started ? "processing" : "waiting-dispatch"
            try RMTLogDiag("窗口/IPC", Format("异步更新等待超时 hwnd={} seq={} phase={} queued={} elapsedMs={}"
                , this.wpfHwnd, seq, phase, this._asyncQ.Length, elapsed), "warn")
        }
    }

    _AsyncCheckCompletion(seq := 0) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            inFlight := this._asyncInFlight
            if (!inFlight || (seq && seq != inFlight) || !this._asyncConfirmPtr
                || NumGet(this._asyncConfirmPtr, "UInt") != inFlight)
                return false
            this._asyncInFlight := 0
        } finally {
            Critical(previousCritical)
        }
        this._AsyncPump()
        return true
    }

    ; 引擎发出的唤醒事件允许丢失，超时轮询仍能确认已完成的帧。
    OnAsyncAck(seq) {
        this._AsyncCheckCompletion(Integer(seq))
    }

    ; 引擎握手（Window|AsyncReady|2）
    OnAsyncReady() {
        if (this.HasOwnProp("_asyncUpdPtr") && this._asyncUpdPtr) {
            this._asyncLegacy := false
            this._asyncReady := true
        }
    }

    HasPendingAsyncUpdates() {
        return this.HasOwnProp("_asyncQ") && (this._asyncInFlight || this._asyncQ.Length)
    }

    ; 把队列里的更新全部发完并等回执落地。Query 前调用以保证「先改后读」的顺序。
    FlushAsync() {
        if (!this.HasOwnProp("_asyncQ"))
            return
        deadline := A_TickCount + 900
        while (A_TickCount < deadline) {
            this._AsyncCheckCompletion()
            if (!this._asyncInFlight && !this._asyncQ.Length)
                return
            if (!this._asyncInFlight)
                this._AsyncPump()
            Sleep(2)
        }
        throw Error("界面更新尚未完成，请稍后重试。", "XAMLHost.FlushAsync")
    }

    ; 长宏切换时，树和时间轴的布局、释放与文本查询共用 WPF 线程。
    static _ControlTimeout(name) {
        return RegExMatch(name, "^Macro(Text|Tree|Timeline)(>|,|$)") ? 8000 : 2000
    }

    ; 所有同步控件消息共用超时保护。失败不能当作空值/成功，否则保存会覆盖原值。
    static SendCopyData(hwnd, cds, timeoutMs := 2000) {
        result := 0
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", hwnd, "UInt", 0x004A
            , "Ptr", 0, "Ptr", cds.Ptr, "UInt", 0x22, "UInt", timeoutMs, "UPtr*", &result, "Ptr")
        if (!ok) {
            XAMLHost.Diag("COPYDATA timeout/exit hwnd=" hwnd, "IPC")
            throw Error("界面暂时无响应，请稍后重试。", "XAMLHost.SendCopyData")
        }
        return result
    }

    ; 同步投递一帧（异步通道不可用时的兜底，也是 asyncUpdate 关闭时的原路径）
    _SendPayloadSync(text) {
        if (!this.wpfHwnd || text == "")
            return false
        if (!this.IsDevToolsWindow())
            XAMLHost.LogDevTools("OUT", text)
        buf := Buffer(StrPut(text, "UTF-8"))
        StrPut(text, buf, "UTF-8")
        cds := Buffer(A_PtrSize * 3)
        NumPut("Ptr", 0, cds, 0)
        NumPut("UInt", buf.Size, cds, A_PtrSize)
        NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)
        XAMLHost.SendCopyData(this.wpfHwnd, cds)
        return true
    }

    ; 冲刷建窗期间累积的 _updateQueue。
    ; 处于收集模式（BeginCollect 之后）时仅并入该 payload，由调用方统一投递。
    FlushQueueNow() {
        if (!this.HasOwnProp("_updateQueue"))
            return
        pending := this._updateQueue
        this._updateQueue := []
        batch := []
        for item in pending {
            if (item.type == "single")
                batch.Push({ ControlName: item.ctrl, PropertyName: item.prop, Value: item.val })
            else if (item.type == "batch") {
                for sub in item.arr
                    batch.Push(sub)
            }
        }
        if (batch.Length)
            try this.BatchUpdate(batch)
    }

    ; 在伪线程中将排队内容、主题与字体一次投递。
    ; 由 LoadedHwnd 回调的 SetTimer(-1) 触发：该步骤需发送同步 AsyncAttach，
    ; 不能位于引擎事件回调栈中，否则会与事件回执相互等待。
    static _FlushQueueAsync(instance, batch) {
        if (!IsObject(instance) || !instance.wpfHwnd)
            return
        instance.BeginCollect()
        try {
            if (batch.Length)
                try instance.BatchUpdate(batch)
            if (!instance.IsFontScaleSkipped()) {
                themeFs := XAMLHost.GetThemeFontSize()
                instance.Update("Window", "ApplyFonts", XAMLHost.BuildApplyFontsPayload(0, themeFs))
                if (InStr(instance.xaml, "AiChatFontSize"))
                    XAMLHost.SyncChatFontResources(instance)
                XAMLHost.SyncCmdEditorTitleFont(instance)
            }
        }
        cmds := instance.EndCollect()
        if (cmds == "")
            return
        ; 统一走 SendRaw：开了 asyncUpdate 就排队（与其它帧共用同一个槽，
        ; 不能绕过队列直接写，否则会覆盖正在等回执的那一帧）；否则同步一次。
        try instance.SendRaw("Window|InitialBatch`n" cmds)
        if (instance.asyncUpdate)
            instance._EnsureAsyncUpdSlot()
    }


    ; Enable lightweight event mode: events only include the triggering control's value.
    ; Use ui.Query("TxtName") or ui.Query("*") for additional values.
    ; This dramatically reduces IPC payload for UIs with many tracked controls.
    SetLightweightEvents(enabled := true) {
        if (!this.wpfHwnd)
            return
        this.Update("CONFIG", "LightweightEvents", enabled ? "1" : "0")
    }

    ; 引擎 HWND 是否仍有效（进程崩溃/被杀后需清零以便重启）
    static IsDaemonAlive() {
        if (!XAMLHost.daemonHwnd || !DllCall("user32\IsWindow", "Ptr", XAMLHost.daemonHwnd, "Int"))
            return false
        process := XAMLHost.daemonProcessHandle
        if (!process)
            return true
        pid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", XAMLHost.daemonHwnd, "UInt*", &pid)
        return DllCall("kernel32\WaitForSingleObject", "Ptr", process, "UInt", 0, "UInt") == 0x102
            && pid == DllCall("kernel32\GetProcessId", "Ptr", process, "UInt")
    }

    ; 窗口消息泵是否仍响应（卡死但 HWND 仍在时 IsWindow 为真，需用超时探测）
    static IsHwndResponsive(hwnd, timeoutMs := 400) {
        if (!hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
            return false
        ret := 0
        ; SMTO_ABORTIFHUNG = 0x0002
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", hwnd, "UInt", 0x0000, "Ptr", 0, "Ptr", 0
            , "UInt", 0x0002, "UInt", timeoutMs, "UPtr*", &ret, "Ptr")
        return ok != 0
    }

    static IsDaemonResponsive(timeoutMs := 400) {
        return XAMLHost.IsDaemonAlive() && XAMLHost.IsHwndResponsive(XAMLHost.daemonHwnd, timeoutMs)
    }

    ; 窗口复用前检查：存在、可见且未失去响应
    ;
    ; deep=false 仅做本地判断（IsWindow/IsWindowVisible），不跨进程查询引擎。
    ; 深探测使用同步 SendMessageTimeout：引擎排版或追加文本时调用方（主线程）
    ; 须一并等待，稳态下每 2 秒一次即造成可感知停顿。
    static CanReuseWindow(hwnd, deep := true) {
        if (!hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
            return false
        if (!DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int"))
            return false
        if (!deep)
            return true
        return XAMLHost.IsHwndResponsive(hwnd, 400)
    }

    static ResetDaemon() {
        XAMLHost.daemonHwnd := 0
    }

    ; 可选诊断：宿主若定义了全局函数 XamlUiDiag 则写日志，库本身不依赖
    static Diag(msg, tag := "XAMLHost") {
        try Func("XamlUiDiag").Call(msg, tag)
    }

    IsFontScaleSkipped() {
        return this.HasProp("skipFontScale") && this.skipFontScale
    }

    ; --- 统一字号接口（界面只声明 FontSize / TitleFontSize，Show 时再按主题 delta + Viewbox 缩放）---
    ; 实际字号 = max(主题字体大小, 声明字号 + (主题字体大小 - 基准))
    ; 设计与默认均为主题字体大小；后续单独设控件字号时声明相对基准的值。
    static FontSize(delta := 0) {
        return XAMLHost.FormatFontSize(XAMLHost.GetDesignFontSize() + delta)
    }

    static TitleFontSize() {
        return XAMLHost.FontSize(2)
    }

    ; 编辑器沿用主界面的标题栏设计高度，Viewbox 会统一缩放。
    static CmdTitleBarHeight() {
        return XAMLHost.GetTitleBarHeight()
    }

    static MacroTitleBarHeight() {
        return XAMLHost.GetTitleBarHeight()
    }

    static MacroTitleGlyphSize() {
        return XAMLHost.FormatFontSize(XAMLHost.GetThemeFontSize() + 2)
    }

    static CmdTitleFontSize() {
        return XAMLHost.FormatFontSize(XAMLHost.GetThemeFontSize() + 2)
    }

    static CmdChromeBtnWidth() {
        ; 与宏指令编辑器共用交互按钮宽度。
        return 46
    }

    static CmdTitleGlyphSize() {
        return XAMLHost.CmdTitleFontSize()
    }

    static MacroBodyFontSize() {
        ; 宏编辑器根内容铺满窗口，字号保持设计值，由界面缩放改控件。
        return XAMLHost.FontSize()
    }

    ; 标题栏关闭钮：与主界面 BtnWinClose 同款（46×标题栏高、TitleBarCloseButton、右上圆角 hover）
    static AddTitleCloseBtn(parent, name := "BtnClosePanel", titleHeight := "30", btnWidth := "46", glyphSize := 0) {
        btn := XAMLHost.AddTitleChromeBtn(parent, name, titleHeight, Chr(0xE8BB), "Visible", "{StaticResource TitleBarCloseButton}", btnWidth, glyphSize)
        try btn.Margin("0")
        return btn
    }

    static AddTitleChromeBtn(parent, name, titleHeight := "30", glyph := "", visibility := "Visible", style := "{StaticResource TitleBarChromeButton}", btnWidth := "46", glyphSize := 0, includeRangeGlyph := false) {
        if (!glyphSize)
            glyphSize := XAMLHost.TitleFontSize()
        btn := parent.Add("Button").Name(name)
            .Style(style).FontSize(glyphSize)
            .WindowChrome_IsHitTestVisibleInChrome("True")
            .Width(btnWidth).MinWidth(btnWidth).Height(titleHeight).MinHeight(titleHeight).Padding("0")
            .VerticalAlignment("Stretch").Background("Transparent")
            .Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
            .Visibility(visibility)
        content := includeRangeGlyph ? btn.Add("Grid") : btn
        XAMLHost._AddTitleChromeGlyph(content, name "Glyph", glyph, glyphSize)
        if (includeRangeGlyph)
            XAMLHost._AddTitleChromeGlyph(content, name "RangeGlyph", "RangeSelect", glyphSize).Visibility("Collapsed")
        return btn
    }

    static _AddTitleChromeGlyph(parent, name, glyph, glyphSize) {
        ; Win11 有 Segoe Fluent，沿用系统字形。Win10 只有 MDL2，里面没有 U+ECAF（POI 定位针），
        ; 会画出空方框，缺字宽度不稳时还会把右侧标题按钮挤出窗口。Win7 两套图标字体都没有。
        ; 这些情况改画固定尺寸的矢量，Win7~Win11 看到的是同一套按钮。
        spec := ""
        ; 关闭图标始终画矢量：字体文件存在不代表 WPF 已注册并能解析对应字形。
        if (glyph = Chr(0xE8BB) || glyph = "RangeSelect" || (!XAMLHost._HasSegoeFluent() && (!XAMLHost._HasMdl2() || glyph = Chr(0xECAF))))
            spec := XAMLHost._TitleChromeIconSpec(glyph)
        drawSize := XAMLHost._ChromeGlyphDrawSize(glyph, glyphSize)
        if (IsObject(spec)) {
            brush := glyph = Chr(0xE8BB) ? "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}" : "{DynamicResource TitleBarForeground}"
            icon := parent.Add("Path").Name(name).Data(spec.data)
                .Tag("RmtTitleChromeGlyph:" XAMLHost.FormatFontSize(drawSize / glyphSize))
                .Width(drawSize).Height(drawSize).Stretch("Uniform")
                .HorizontalAlignment("Center").VerticalAlignment("Center")
            ; Path.FillRule 的默认值就是 EvenOdd（定位针、取色针中间的孔靠它挖出来）。
            ; 再写成 FillRule="EvenOdd" 时，当前 WPF 宿主会报「未知成员 Path.FillRule」，
            ; 宏编辑窗口整页解析失败。默认值已经是 EvenOdd，不要把这个属性写进 XAML。
            if (spec.mode = "even" || spec.mode = "fill")
                icon.Fill(brush)
            else
                icon.Fill("Transparent").Stroke(brush)
                    .StrokeThickness(spec.thick).StrokeStartLineCap("Round").StrokeEndLineCap("Round")
                    .StrokeLineJoin("Round")
            return icon
        }
        return parent.Add("TextBlock").Name(name).Text(glyph).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets, Segoe UI Symbol")
            .FontSize(glyphSize).VerticalAlignment("Center").HorizontalAlignment("Center")
    }

    static _HasSegoeFluent() {
        static flag := ""
        if (flag = "")
            flag := (FileExist(RmtPaths.Windows("Fonts\SegoeFluentIcons.ttf")) || FileExist(RmtPaths.Windows("Fonts\Segoe Fluent Icons.ttf"))) ? 1 : 0
        return flag
    }

    static _HasMdl2() {
        static flag := ""
        if (flag = "")
            flag := FileExist(RmtPaths.Windows("Fonts\segmdl2.ttf")) ? 1 : 0
        return flag
    }

    ; 定位针尺寸兼顾系统字形与矢量回退。
    static _ChromeGlyphDrawSize(glyph, glyphSize) {
        if (glyph = Chr(0xECAF))
            return XAMLHost.FormatFontSize(glyphSize * 1.05)
        if (glyph = "RangeSelect")
            return XAMLHost.FormatFontSize(glyphSize * 14.3 / 16)
        return glyphSize
    }

    ; 标题栏铬钮矢量图标。坐标系 16×16，由 Path.Stretch 缩进按钮。
    static _TitleChromeIconSpec(glyph) {
        static specs := ""
        if (!IsObject(specs)) {
            specs := Map()
            ; POI：定位针（取点）。Win11 Fluent U+ECAF，Win10 MDL2 没有这个字。
            specs[Chr(0xECAF)] := { mode: "even", data: "M8,0.9 C4.7,0.9 2.2,3.4 2.2,6.6 C2.2,10.4 8,15.2 8,15.2 C8,15.2 13.8,10.4 13.8,6.6 C13.8,3.4 11.3,0.9 8,0.9 Z M8,4.4 A2.15,2.15 0 0 1 8,8.7 A2.15,2.15 0 0 1 8,4.4 Z" }
            ; 框选范围：十字拖选。
            specs["RangeSelect"] := { mode: "stroke", thick: "1.3"
                , data: "M2 6V2H6 M9 2H13.5V7 M2 9V13.5H7 M10 11H15 M12.5 8.5V13.5" }
            ; MapPin：定位取色器
            specs[Chr(0xE707)] := { mode: "even", data: "M8,1.2 C5.2,1.2 3,3.4 3,6.2 C3,9.6 8,14.6 8,14.6 C8,14.6 13,9.6 13,6.2 C13,3.4 10.8,1.2 8,1.2 Z M8,4.6 A1.7,1.7 0 0 1 8,8 A1.7,1.7 0 0 1 8,4.6 Z" }
            ; Crop：截图四角
            specs[Chr(0xE7A8)] := { mode: "stroke", thick: "1.5", data: "M2,6.2 V2 H6.2 M9.8,2 H14 V6.2 M14,9.8 V14 H9.8 M6.2,14 H2 V9.8" }
            ; Eyedropper
            specs[Chr(0xEF3C)] := { mode: "fill", data: "M10.2,1.2 L13.6,4.6 L12.2,6 L14.4,8.2 L12.6,10 L10.4,7.8 L6.2,12 L3.2,14.2 L1.8,12.8 L4,9.8 L8.2,5.6 L10.2,3.6 Z" }
            ; Play
            specs[Chr(0xE768)] := { mode: "fill", data: "M5,2.6 L13.4,8 L5,13.4 Z" }
            ; Info：系统变量说明
            specs[Chr(0xE946)] := { mode: "stroke", thick: "1.35", data: "M8,1.4 A6.6,6.6 0 1 1 8,14.6 A6.6,6.6 0 1 1 8,1.4 Z M8,4.5 V4.8 M8,7 V11.4" }
            ; Library：手册
            specs[Chr(0xE8F1)] := { mode: "stroke", thick: "1.4", data: "M3.4,2.2 H12.2 V13.8 H3.4 Z M6.2,2.2 V13.8" }
            ; Slideshow：视频
            specs[Chr(0xE786)] := { mode: "fill", data: "M1.6,4.4 H9.6 V11.6 H1.6 Z M9.6,6.2 L14.4,4.2 V11.8 L9.6,9.8 Z" }
            ; View
            specs[Chr(0xE890)] := { mode: "even", data: "M1.4,8 C3.2,4.6 5.4,3 8,3 C10.6,3 12.8,4.6 14.6,8 C12.8,11.4 10.6,13 8,13 C5.4,13 3.2,11.4 1.4,8 Z M8,5.6 A2.4,2.4 0 0 1 8,10.4 A2.4,2.4 0 0 1 8,5.6 Z" }
            ; OpenInNewWindow
            specs[Chr(0xE8A7)] := { mode: "stroke", thick: "1.4", data: "M6.2,4.2 H3.2 V13 H12 V9.6 M7.6,3 H13 V8.4 M13,3 L7.2,8.8" }
            ; ChromeClose
            specs[Chr(0xE8BB)] := { mode: "stroke", thick: "1.6", data: "M3.4,3.4 L12.6,12.6 M12.6,3.4 L3.4,12.6" }
            ; ChromeMinimize / Maximize
            specs[Chr(0xE921)] := { mode: "stroke", thick: "1.6", data: "M3.2,8.2 H12.8" }
            specs[Chr(0xE922)] := { mode: "stroke", thick: "1.4", data: "M3.2,3.2 H12.8 V12.8 H3.2 Z" }
            specs[Chr(0xE923)] := { mode: "stroke", thick: "1.4", data: "M5,6.2 H13 V13.2 H5 Z M3,3 H11 V4.6 M3,3 V10 H4.6" }
            ; Pin
            specs[Chr(0xE840)] := { mode: "fill", data: "M6.2,1.6 H9.8 V5.4 L12.4,8 V9.6 H9 V14.4 H7 V9.6 H3.6 V8 L6.2,5.4 Z" }
        }
        return specs.Has(glyph) ? specs[glyph] : ""
    }

    ; 框选范围：虚线圆角方框
    static AddTitleChromeDashRectBtn(parent, name, titleHeight := "30", visibility := "Visible", style := "{StaticResource TitleBarChromeButton}", btnWidth := "46", boxSize := 0) {
        if (!boxSize)
            boxSize := XAMLHost.TitleFontSize()
        btn := parent.Add("Button").Name(name)
            .Style(style)
            .WindowChrome_IsHitTestVisibleInChrome("True")
            .Width(btnWidth).MinWidth(btnWidth).Height(titleHeight).MinHeight(titleHeight).Padding("0")
            .VerticalAlignment("Stretch").Background("Transparent")
            .Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
            .Visibility(visibility)
        btn.Add("Rectangle").Name(name "Glyph").Tag("RmtTitleChromeGlyph:1").Width(boxSize).Height(boxSize)
            .RadiusX("2").RadiusY("2").Fill("Transparent")
            .Stroke("{DynamicResource TitleBarForeground}").StrokeThickness("1.4")
            .StrokeDashArray("2 1.6").HorizontalAlignment("Center").VerticalAlignment("Center")
            .SnapsToDevicePixels("True")
        return btn
    }

    ; 标题栏骨架（铬钮不进 DragArea）。titleIcon 画在标题文字左侧。返回 { Root, Drag, Btns }
    static AddTitleBarChrome(main, title, titleName := "", titleIcon := "", titleIconColor := "", iconSize := 18) {
        if (titleIcon == "") {
            titleIcon := Chr(0xE8A5)
            try titleIcon := RmtWindowTitleIcon(title)
        }
        tb := main.Add("DockPanel").Name("TitleBarRoot").Grid_Row(0).Background("{DynamicResource TitleBarColor}")
            .VerticalAlignment("Stretch").HorizontalAlignment("Stretch")
        ; 先分配右侧按钮，再让标题占剩余宽度；首帧改尺寸或切换按钮时始终优先保留按钮区域。
        tb.LastChildFill("True")
        ; 关闭钮先从右侧占位，定位、手册等按钮随可用宽度在左侧排布。
        closeHost := tb.Add("StackPanel").DockPanel_Dock("Right").VerticalAlignment("Stretch")
        btns := tb.Add("StackPanel").DockPanel_Dock("Right").Orientation("Horizontal").VerticalAlignment("Stretch").ClipToBounds("True")
        drag := tb.Add("Border").ClipToBounds("True").Background("{DynamicResource TitleBarColor}").Name("DragArea")
        row := drag.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center").Margin("15,0,0,0")
        if (titleIcon != "") {
            isImg := InStr(titleIcon, ".") || InStr(titleIcon, "\") || InStr(titleIcon, "/")
            if (titleIcon == "monitor:variable" || titleIcon == "monitor:macro" || titleIcon == "monitor:extension") {
                icColor := (titleIconColor != "") ? titleIconColor : "{DynamicResource TitleBarForeground}"
                row.Add("Grid", RmtMonitorIcons.Xaml(SubStr(titleIcon, 9), iconSize, icColor))
                    .Margin("0,0,10,0").VerticalAlignment("Center").IsHitTestVisible("False")
            } else if (SubStr(titleIcon, 1, 7) == "fluent:") {
                icColor := (titleIconColor != "") ? titleIconColor : "{DynamicResource TitleBarForeground}"
                row.Add("Grid", RmtWindowTitleFluentXaml(SubStr(titleIcon, 8), iconSize, icColor))
                    .Margin("0,0,10,0").VerticalAlignment("Center").IsHitTestVisible("False")
            } else if (isImg) {
                src := RmtPaths.AppImage(titleIcon)
                row.Add("Image").Source(src).Width(iconSize).Height(iconSize).Margin("0,0,10,0").VerticalAlignment("Center").Stretch("Uniform")
            } else {
                icColor := (titleIconColor != "") ? titleIconColor : "{DynamicResource TitleBarForeground}"
                icHost := row.Add("Border").Margin("0,1,10,0").VerticalAlignment("Center")
                icHost.Add("TextBlock").Name("TitleIconGlyph").Text(titleIcon).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
                    .FontSize(iconSize).Foreground(icColor)
                    .VerticalAlignment("Center")
            }
        }
        tbk := row.Add("TextBlock")
        if (titleName != "")
            tbk.Name(titleName)
        tbk.Text(title).Foreground("{DynamicResource TitleBarForeground}")
            .FontSize(XAMLHost.TitleFontSize()).FontWeight("Bold").VerticalAlignment("Center")
            .Margin("0").Padding("0")
        return { Root: tb, Drag: drag, Title: tbk, Btns: btns, CloseHost: closeHost }
    }

    ; 标准标题栏 + 关闭钮。返回 { Root, Drag, Btns, Close }
    static AddTitleBar(main, title, titleHeight := "30", closeName := "BtnClosePanel", titleName := "", titleIcon := "", titleIconColor := "") {
        chrome := XAMLHost.AddTitleBarChrome(main, title, titleName, titleIcon, titleIconColor)
        chrome.Minimize := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnMinimize", titleHeight, Chr(0xE921), "Collapsed")
        chrome.Maximize := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnMaximize", titleHeight, Chr(0xE922), "Collapsed")
        chrome.Pin := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnPin", titleHeight, Chr(0xE840), "Collapsed")
        chrome.Close := XAMLHost.AddTitleCloseBtn(chrome.CloseHost, closeName, titleHeight)
        return chrome
    }

    ; 指令编辑器与宏指令编辑器使用相同的标题字号和图标尺寸。
    static AddCmdTitleBar(main, title, titleHeight := "", closeName := "BtnClosePanel", titleName := "", titleIcon := "", titleIconColor := "", f1Glyph := Chr(0xECAF), withBodyScroll := true) {
        main._IsCommandEditor := true
        return XAMLHost._AddEditorTitleBar(main, title, titleHeight, closeName, titleName, titleIcon, titleIconColor, false, f1Glyph, false, withBodyScroll)
    }

    ; 宏指令编辑器标题栏使用较大的文字和图标。
    static AddMacroTitleBar(main, title, titleHeight := "", closeName := "BtnClosePanel", titleName := "", titleIcon := "", titleIconColor := "", pinBeforeHelp := false) {
        if (titleIcon == "")
            titleIcon := "fluent:script"
        return XAMLHost._AddEditorTitleBar(main, title, titleHeight, closeName, titleName, titleIcon, titleIconColor, true, Chr(0xECAF), pinBeforeHelp, false)
    }

    static _AddEditorTitleBar(main, title, titleHeight, closeName, titleName, titleIcon, titleIconColor, macroStyle, f1Glyph := Chr(0xECAF), pinBeforeHelp := false, withBodyScroll := true) {
        if (titleHeight == "")
            titleHeight := XAMLHost.GetTitleBarHeight()
        if (titleIcon == "") {
            try titleIcon := CmdEditorTitleIcon(title)
        }
        if (macroStyle) {
            if (titleName == "")
                titleName := "MacroEditorTitle"
            titleFs := XAMLHost.TitleFontSize()
            glyphSize := XAMLHost.MacroTitleGlyphSize()
            cmdBtnW := "46"
            iconSize := 22
        } else {
            if (titleName == "")
                titleName := "CmdEditorTitle"
            titleFs := XAMLHost.TitleFontSize()
            glyphSize := XAMLHost.CmdTitleGlyphSize()
            cmdBtnW := XAMLHost.CmdChromeBtnWidth()
            iconSize := 22
        }
        dispTitle := title
        try dispTitle := CmdEditorDisplayTitle(title)
        chrome := XAMLHost.AddTitleBarChrome(main, dispTitle, titleName, titleIcon, titleIconColor, iconSize)
        try chrome.Title.FontSize(titleFs).FontWeight("Bold")
        f1Tip := "F1：选取当前坐标"
        try {
            t := GetLang("F1:选取当前坐标")
            if (t != "")
                f1Tip := StrReplace(t, "F1:", "F1：")
        }
        ; 双点编辑与路径预览分开显示：编辑按钮在定位类按钮最左侧，预览按钮保留原图标。
        chrome.PointEdit := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdPointEdit", titleHeight, Chr(0xE8A7), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.Preview := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdPreview", titleHeight, Chr(0xE890), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.F1 := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdF1", titleHeight, f1Glyph, "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize, true)
        chrome.F1.ToolTip(f1Tip)
        f2Tip := "F2：截图"
        try {
            t2 := GetLang("F2：截图")
            if (t2 != "")
                f2Tip := t2
        }
        chrome.F2 := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdF2", titleHeight, Chr(0xE7A8), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.F2.ToolTip(f2Tip)
        f3Tip := "F3：选取当前颜色"
        try {
            t3 := GetLang("F3：选取当前颜色")
            if (t3 != "")
                f3Tip := t3
        }
        chrome.F3 := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdF3", titleHeight, Chr(0xEF3C), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.F3.ToolTip(f3Tip)
        tgtTip := "定位取色器"
        try tgtTip := GetLang("定位取色器")
        playTip := "Alt + L：执行"
        try playTip := CmdEditorPlayTip("!l")
        chrome.Targeter := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdTargeter", titleHeight, Chr(0xE707), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.Targeter.ToolTip(tgtTip)
        chrome.Play := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdPlay", titleHeight, Chr(0xE768), "Collapsed", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.Play.ToolTip(playTip)
        if (pinBeforeHelp) {
            chrome.EditPin := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnTopMost", titleHeight, Chr(0xE840), "Visible", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
            chrome.EditPin.ToolTip(GetLang("窗口置顶"))
        }
        chrome.Help := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdHelp", titleHeight, Chr(0xE8F1), "Visible", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        chrome.Video := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdVideo", titleHeight, Chr(0xE786), "Visible", "{StaticResource TitleBarChromeButton}", cmdBtnW, glyphSize)
        helpTip := "手册"
        videoTip := "视频"
        try {
            helpTip := GetLang("手册")
            videoTip := GetLang("视频")
        }
        chrome.Help.ToolTip(helpTip)
        chrome.Video.ToolTip(videoTip)
        chrome.Minimize := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnMinimize", titleHeight, Chr(0xE921), "Collapsed", "{StaticResource TitleBarChromeButton}", "46", glyphSize)
        chrome.Maximize := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnMaximize", titleHeight, Chr(0xE922), "Collapsed", "{StaticResource TitleBarChromeButton}", "46", glyphSize)
        chrome.Pin := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnPin", titleHeight, Chr(0xE840), "Collapsed", "{StaticResource TitleBarChromeButton}", "46", glyphSize)
        chrome.Close := XAMLHost.AddTitleCloseBtn(chrome.CloseHost, closeName, titleHeight, cmdBtnW, glyphSize)
        if (!macroStyle) {
            try chrome.Btns.VerticalAlignment("Stretch")
            btnHeight := Min(cmdBtnW, titleHeight)
            for btn in [chrome.PointEdit, chrome.Preview, chrome.F1, chrome.F2, chrome.F3, chrome.Targeter, chrome.Play, chrome.Help, chrome.Video] {
                try btn.Height(btnHeight).MinHeight(btnHeight).VerticalAlignment("Center").Margin("0")
            }
            ; 关闭钮贴齐标题栏右上角：全高 Stretch + TitleBarCloseButton 圆角，hover 才贴窗口弧
            try chrome.Close.VerticalAlignment("Stretch").Margin("0")
            if (withBodyScroll) {
                ; 指令窗内容区：窗口被用户拉矮/拉窄后由滚动条承接，避免裁切。
                ; 调用方把表单挂到 chrome.Body（不要再 main.Add(...).Grid_Row(1)）；内容行用 Auto/固定高，勿用 *。
                ; 需 * 行铺满且自带内层滚动的窗口（如如果Pro）传 withBodyScroll=false。
                chrome.BodyScroll := main.Add("ScrollViewer").Name("CmdEditorBodyScroll").Grid_Row(1)
                    .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Auto")
                    .Focusable("False")
                chrome.Body := chrome.BodyScroll
            }
        }
        return chrome
    }

    ; 独立弹层由引擎整体匹配放置控件的真实倍率，不再只补偿字号。
    static PopupFontSize() {
        return XAMLHost.FormatFontSize(XAMLHost.GetDesignFontSize())
    }

    static PopupFontSizeDeclared() {
        return XAMLHost.PopupFontSize()
    }

    ; 流式子窗不再整页缩放，这里只声明设计字号；主题增量随后由 ApplyFontSizeDelta 统一补上。
    static VisualFontSizeDeclared(extra := 0) {
        return XAMLHost.FormatFontSize(XAMLHost.GetDesignFontSize() + extra)
    }

    static GetThemeFontSize() {
        global XAML_FontSizeBase, XAML_FontSizeDelta
        XAMLHost.SyncThemeFontDelta()
        base := IsSet(XAML_FontSizeBase) ? XAML_FontSizeBase : 15
        delta := IsSet(XAML_FontSizeDelta) ? XAML_FontSizeDelta : 0
        return base + delta
    }

    ; 界面声明用的设计字号（与主题默认相同，当前为 15）；Show 时再按主题滑条缩放
    static GetDesignFontSize() {
        global XAML_FontSizeBase
        return IsSet(XAML_FontSizeBase) ? XAML_FontSizeBase : 15
    }

    ; 标题栏高度固定，不随主题字号变化
    static GetTitleBarHeight() {
        return 30
    }

    static ApplyTitleBarHeight(&xaml) {
    }

    ; 设计字号固定；缩放统一在窗口根视觉层处理，不再叠加旧字号增量。
    static SyncThemeFontDelta() {
        global XAML_FontSizeDelta
        XAML_FontSizeDelta := 0
    }

    static GetUiScale() {
        if (IsSet(MainSoftData) && IsObject(MainSoftData) && MainSoftData.HasProp("UiScale"))
            return NormalizeUiScale(MainSoftData.UiScale) / 100
        return 1.1
    }

    static ApplyUiScaleResources(&xaml, skip := false) {
        resources := '<Double xmlns="clr-namespace:System;assembly=mscorlib" x:Key="RmtUiScale">'
            . XAMLHost.GetUiScale() '</Double>'
            . '<Boolean xmlns="clr-namespace:System;assembly=mscorlib" x:Key="RmtSkipUiScale">'
            . (skip ? "True" : "False") '</Boolean>'
        xaml := StrReplace(xaml, "</Window.Resources>", resources "</Window.Resources>")
    }

    static ApplyUiScaleToAllWindows() {
        factor := String(XAMLHost.GetUiScale())
        for , host in XAMLHost._instances {
            if (!IsObject(host) || host.IsFontScaleSkipped())
                continue
            ; 未完成开窗的实例也入队，避免初始化期间切档留下旧倍率。
            try host.Update("Window", "ApplyUiScale", factor)
            ; 对话区字号靠 DynamicResource，引擎不会跟着缩放走，需要重新写一次资源。
            if (InStr(host.xaml, "AiChatFontSize"))
                XAMLHost.SyncChatFontResources(host)
        }
    }

    ; 只看资源后的第一个内容根。内部 Grid 的 Width 不代表窗口已按设计稿钉尺寸。
    static RootContentHasDesignSize(xaml) {
        pos := InStr(xaml, "</Window.Resources>")
        if (!pos)
            return false
        rest := SubStr(xaml, pos + StrLen("</Window.Resources>"))
        if (!RegExMatch(rest, "i)<(Grid|DockPanel|StackPanel|Border|Canvas)\b([^>]*)>", &m))
            return false
        return RegExMatch(m[2], '\bWidth=')
    }

    ; Win7 只有系统 DPI。先检查可用性，避免拖动、命中测试时反复调用不存在的入口。
    static WindowDpi(hwnd, fallback := A_ScreenDPI) {
        static getDpi := DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandleW", "Str", "user32.dll", "Ptr"),
            "AStr", "GetDpiForWindow", "Ptr")
        if (hwnd && getDpi) {
            dpi := DllCall(getDpi, "Ptr", hwnd, "UInt")
            if (dpi > 0)
                return dpi
        }
        return fallback
    }

    static MonitorDpi(monitor) {
        static supported := VerCompare(A_OSVersion, "6.3") >= 0
        if (monitor && supported) {
            dx := 0, dy := 0
            try {
                if (DllCall("shcore\GetDpiForMonitor", "Ptr", monitor, "Int", 0, "UInt*", &dx, "UInt*", &dy, "Int") == 0 && dx > 0)
                    return dx
            }
        }
        return A_ScreenDPI
    }

    ; 子窗口只跟主界面 Viewbox 比例，不因主题字号改变宽高。
    ; 主界面 / 主题选项 / 取色与准星等已自带根尺寸则跳过；图形节点 skipFontScale 跳过。
    ; 透明浮层、自由粘贴不改尺寸，避免坐标/内容被拉伸。
    static EditorDisplay(ownerHwnd := 0) {
        hwnd := IsInteger(ownerHwnd) && ownerHwnd ? Integer(ownerHwnd) : DllCall("GetForegroundWindow", "Ptr")
        monitor := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
        info := Buffer(40, 0)
        NumPut("UInt", 40, info)
        dpi := A_ScreenDPI
        width := A_ScreenWidth, height := A_ScreenHeight
        workWidth := width, workHeight := height
        if (DllCall("GetMonitorInfoW", "Ptr", monitor, "Ptr", info)) {
            width := NumGet(info, 12, "Int") - NumGet(info, 4, "Int")
            height := NumGet(info, 16, "Int") - NumGet(info, 8, "Int")
            workWidth := NumGet(info, 28, "Int") - NumGet(info, 20, "Int")
            workHeight := NumGet(info, 32, "Int") - NumGet(info, 24, "Int")
            dpi := XAMLHost.MonitorDpi(monitor)
            ; 主屏沿用主窗口的 AHK 屏幕坐标口径，兼容远程桌面分辨率虚拟化。
            if (NumGet(info, 36, "UInt") & 1) {
                workWidth *= A_ScreenWidth / width
                workHeight *= A_ScreenHeight / height
                width := A_ScreenWidth, height := A_ScreenHeight, dpi := A_ScreenDPI
            }
        }
        return {WorkWidth: workWidth * 96 / dpi, WorkHeight: workHeight * 96 / dpi}
    }

    static ApplyDialogVisualScale(&xaml, skip := false, ownerHwnd := 0) {
        if (skip || InStr(xaml, 'x:Key="RmtFluidDialogLayout"'))
            return
        winEnd := InStr(xaml, ">")
        windowHead := winEnd ? SubStr(xaml, 1, winEnd) : ""
        ; Popup 也会声明透明，不能把下拉弹层误判为透明窗口。
        if (InStr(windowHead, 'AllowsTransparency="True"'))
            return
        if (InStr(windowHead, "SizeToContent=") && InStr(windowHead, "WidthAndHeight"))
            return
        ; 保存尺寸的窗口显式跳过；MinWidth 只是布局约束，不能作为跳过缩放的依据。
        if (InStr(xaml, 'x:Key="RmtPreserveWindowSize"'))
            return
        if (XAMLHost.RootContentHasDesignSize(xaml))
            return
        pos := InStr(xaml, "</Window.Resources>")
        if (!pos)
            return
        isCommandEditor := InStr(xaml, 'Name="CmdEditorTitle"') || InStr(xaml, 'Name="MacroEditorTitle"')
        if (!isCommandEditor)
            return
        display := XAMLHost.EditorDisplay(ownerHwnd)
        hasSizeToContent := InStr(xaml, "SizeToContent=")
        if (hasSizeToContent && !InStr(windowHead, "MaxHeight=")) {
            maxHeight := Max(1, Floor(display.WorkHeight - 16))
            xaml := RegExReplace(xaml, "i)<Window\b", '<Window MaxHeight="' maxHeight '"', , 1)
        }
    }

    static ScaleFontSize(declared, skip := false) {
        global XAML_FontSizeDelta, XAML_FontSizeBase
        if (skip)
            return Float(declared)
        XAMLHost.SyncThemeFontDelta()
        base := IsSet(XAML_FontSizeBase) ? XAML_FontSizeBase : 15
        delta := IsSet(XAML_FontSizeDelta) ? XAML_FontSizeDelta : 0
        themeMin := base + delta
        v := Float(declared) + delta
        return Max(themeMin, Max(6, v))
    }

    ; 相对主题平移、不抬到主题下限。ScaleFontSize 有 themeMin，声明 12/11 在默认主题下会被抬成 15，改字号看不出变化。
    static ScaleFontSizeRelative(declared, skip := false) {
        global XAML_FontSizeDelta, XAML_FontSizeBase
        if (skip)
            return Float(declared)
        XAMLHost.SyncThemeFontDelta()
        delta := IsSet(XAML_FontSizeDelta) ? XAML_FontSizeDelta : 0
        return Max(6, Float(declared) + delta)
    }

    static ChatBodyDesignSize() {
        return 12
    }

    static ChatSmallDesignSize() {
        return 11
    }

    ; 对话区字号与界面其它文字一致：同样走 ScaleFontSize，受主题下限约束（100% 档位得 15）。
    ; 倍率在这里一次算好写进资源；引擎侧 ApplyUiMetricFont 会跳过 DynamicResource 表达式，
    ; 不会再乘一遍，否则 150% 会变成 15×1.5×1.5。
    static ChatBodyFontSize() {
        return XAMLHost.FormatFontSize(XAMLHost.ScaleFontSize(XAMLHost.ChatBodyDesignSize()) * XAMLHost.GetUiScale())
    }

    ; 代码块、表格、权限下拉与正文同字号，不再单独缩小。
    static ChatSmallFontSize() {
        return XAMLHost.ChatBodyFontSize()
    }

    static SyncChatFontResources(host) {
        if (!IsObject(host))
            return
        try host.Update("Resource", "AiChatFontSize", "Double:" XAMLHost.ChatBodyFontSize())
        try host.Update("Resource", "AiChatFontSizeSmall", "Double:" XAMLHost.ChatSmallFontSize())
    }

    static FormatFontSize(v) {
        v := Float(v)
        return (v = Floor(v)) ? Integer(v) : v
    }

    static ApplyFontSizeDelta(xaml, skip := false) {
        if (skip)
            return xaml
        original := xaml
        try {
            frozen := []
            customFrozen := []
            ; 前两次仅处理 Name="*Glyph" 图标（按自身尺寸缩放，不随主题）。
            ; 多数窗口不含此类控件，故先检测再执行正则：主窗口 XAML 为 114KB，
            ; 无条件执行带回调的全文本替换将耗时数十毫秒。
            if (InStr(xaml, 'Glyph"')) {
                xaml := XAMLHost._ReplaceFontMatches(xaml, 'Name="(\w*Glyph)"([^>]*?)FontSize="(\d+(?:\.\d+)?)"'
                    , (m) => (frozen.Push(m[3]), 'Name="' m[1] '"' m[2] 'FontSize="@@GLYPH' frozen.Length '@@"'))
                xaml := XAMLHost._ReplaceFontMatches(xaml, 'FontSize="(\d+(?:\.\d+)?)"([^>]*?)Name="(\w*Glyph)"'
                    , (m) => (frozen.Push(m[1]), 'FontSize="@@GLYPH' frozen.Length '@@"' m[2] 'Name="' m[3] '"'))
            }
            ; 自定义界面字号由控件配置决定，不随主题缩放。
            if (InStr(xaml, 'UIMacroCustomFont'))
                xaml := XAMLHost._ReplaceFontMatches(xaml, '<[^>]*\bTag="UIMacroCustomFont"[^>]*>'
                    , (m) => XAMLHost._FreezeCustomFontTag(m[0], customFrozen))
            scale(s) => XAMLHost._ReplaceFontMatches(s, 'FontSize="\K\d+(?:\.\d+)?'
                , (m) => XAMLHost.FormatFontSize(XAMLHost.ScaleFontSize(m[0])))
            dragPos := InStr(xaml, 'Name="DragArea"')
            result := ""
            if (!dragPos)
                result := scale(xaml)
            else {
                tagStart := InStr(SubStr(xaml, 1, dragPos), "<", , -1)
                endPos := XAMLHost._FindMatchingClose(xaml, tagStart)
                if (!tagStart || !endPos)
                    result := scale(xaml)
                else {
                    mid := SubStr(xaml, tagStart, endPos - tagStart + 1)
                    mid := XAMLHost._PatchTitleBarXaml(mid)
                    result := scale(SubStr(xaml, 1, tagStart - 1)) mid scale(SubStr(xaml, endPos + 1))
                }
            }
            loop frozen.Length
                result := StrReplace(result, "@@GLYPH" A_Index "@@", frozen[A_Index])
            loop customFrozen.Length
                result := StrReplace(result, "@@CUSTOMFONT" A_Index "@@", customFrozen[A_Index])
            return result
        } catch {
            return original
        }
    }

    ; AHK v2 的 RegExReplace 只接受替换字符串；逐个匹配调用转换函数。
    static _ReplaceFontMatches(source, pattern, replace) {
        result := "", position := 1
        while (found := RegExMatch(source, pattern, &match, position)) {
            result .= SubStr(source, position, found - position) replace(match)
            position := found + match.Len[0]
        }
        return result SubStr(source, position)
    }

    static _FreezeCustomFontTag(tag, frozen) {
        if (!RegExMatch(tag, 'FontSize="(\d+(?:\.\d+)?)"', &m))
            return tag
        frozen.Push(XAMLHost.FormatFontSize(m[1]))
        return RegExReplace(tag, 'FontSize="\d+(?:\.\d+)?"'
            , 'FontSize="@@CUSTOMFONT' frozen.Length '@@"', , 1)
    }

    ; 按标签嵌套找到与 tagStart 配对的结束标签，避免 Grid 标题栏误吃到后面的 </Border>
    static _FindMatchingClose(xaml, tagStart) {
        if (tagStart < 1 || !RegExMatch(SubStr(xaml, tagStart, 64), "^<([A-Za-z][A-Za-z0-9]*)", &m))
            return 0
        name := m[1]
        openPat := "<" name
        closePat := "</" name ">"
        depth := 0
        pos := tagStart
        loop 80 {
            nOpen := InStr(xaml, openPat, , pos)
            nClose := InStr(xaml, closePat, , pos)
            if (!nClose)
                return 0
            realOpen := 0
            if (nOpen && nOpen <= nClose) {
                ch := SubStr(xaml, nOpen + StrLen(openPat), 1)
                if (ch = " " || ch = ">" || ch = "`t" || ch = "`n" || ch = "`r")
                    realOpen := nOpen
            }
            if (realOpen) {
                depth += 1
                pos := realOpen + StrLen(openPat)
            } else {
                depth -= 1
                endPos := nClose + StrLen(closePat) - 1
                if (depth = 0)
                    return endPos
                pos := nClose + StrLen(closePat)
            }
        }
        return 0
    }

    ; 标题栏铬钮：关闭走 TitleBarCloseButton（右上圆角），最小/最大走 TitleBarChromeButton（直角）
    static IsTitleCloseButton(tag) {
        return InStr(tag, 'Name="BtnClosePanel"') || InStr(tag, 'Name="BtnWinClose"')
            || InStr(tag, 'Name="BtnClosePicker"') || InStr(tag, 'Name="BtnClose"')
    }

    static IsTitleChromeButton(tag) {
        return XAMLHost.IsTitleCloseButton(tag)
            || InStr(tag, 'Name="BtnMinimize"') || InStr(tag, 'Name="BtnMaximize"') || InStr(tag, 'Name="BtnPin"')
    }

    ; 主窗与指令/宏指令编辑器标题统一为主题字号+2 且粗体
    static _PatchTitleBarXaml(mid) {
        titleHeight := XAMLHost.GetTitleBarHeight()
        titleFs := XAMLHost.FormatFontSize(XAMLHost.GetThemeFontSize() + 2)
        cmdTitleFs := XAMLHost.FormatFontSize(XAMLHost.GetThemeFontSize())
        out := ""
        pos := 1
        while (RegExMatch(mid, "i)<(TextBlock|Button|StackPanel)\b[^>]*>", &m, pos)) {
            tag := m[0]
            out .= SubStr(mid, pos, m.Pos[0] - pos)
            kind := m[1]
            ; 状态徽章使用自身字号和图标间距，不套用主标题的粗体与图标归零规则。
            if (kind = "TextBlock" && InStr(tag, 'Tag="RmtTitleStatus"')) {
                out .= tag
                pos := m.Pos[0] + m.Len[0]
                continue
            }
            if (kind = "StackPanel") {
                if (InStr(tag, 'Orientation="Horizontal"') && InStr(tag, 'HorizontalAlignment="Right"')) {
                    if (InStr(tag, "VerticalAlignment="))
                        tag := RegExReplace(tag, '\bVerticalAlignment="[^"]*"', 'VerticalAlignment="Stretch"')
                    else
                        tag := RegExReplace(tag, "(/?)>$", ' VerticalAlignment="Stretch"$1>')
                }
            } else if (kind = "TextBlock") {
                isIcon := InStr(tag, "Segoe Fluent") || InStr(tag, "MDL2") || InStr(tag, 'FontSize="10"')
                if (isIcon) {
                    if (InStr(tag, "VerticalAlignment="))
                        tag := RegExReplace(tag, '\bVerticalAlignment="[^"]*"', 'VerticalAlignment="Center"')
                    else
                        tag := RegExReplace(tag, "(/?)>$", ' VerticalAlignment="Center"$1>')
                    if (InStr(tag, "Margin="))
                        tag := RegExReplace(tag, '\bMargin="[^"]*"', 'Margin="0"')
                } else {
                    useFs := titleFs
                    if (InStr(tag, 'Name="CmdEditorTitle"'))
                        useFs := XAMLHost.CmdTitleFontSize()
                    else if (InStr(tag, 'Name="MacroEditorTitle"'))
                        useFs := titleFs
                    if (RegExMatch(tag, 'FontSize="\d+(?:\.\d+)?"'))
                        tag := RegExReplace(tag, 'FontSize="\d+(?:\.\d+)?"', 'FontSize="' useFs '"')
                    else
                        tag := RegExReplace(tag, "(/?)>$", ' FontSize="' useFs '"$1>')
                    if (InStr(tag, "FontWeight="))
                        tag := RegExReplace(tag, 'FontWeight="[^"]*"', 'FontWeight="Bold"')
                    else
                        tag := RegExReplace(tag, "(/?)>$", ' FontWeight="Bold"$1>')
                }
            } else if (XAMLHost.IsTitleChromeButton(tag)) {
                if (InStr(tag, "Width="))
                    tag := RegExReplace(tag, '\bWidth="\d+(?:\.\d+)?"', 'Width="46"')
                else
                    tag := RegExReplace(tag, "(/?)>$", ' Width="46"$1>')
                if (InStr(tag, "Height="))
                    tag := RegExReplace(tag, '\bHeight="\d+(?:\.\d+)?"', 'Height="' titleHeight '"')
                else
                    tag := RegExReplace(tag, "(/?)>$", ' Height="' titleHeight '"$1>')
                if (InStr(tag, "MinHeight="))
                    tag := RegExReplace(tag, '\bMinHeight="\d+(?:\.\d+)?"', 'MinHeight="' titleHeight '"')
                else
                    tag := RegExReplace(tag, "(/?)>$", ' MinHeight="' titleHeight '"$1>')
                if (InStr(tag, "Padding="))
                    tag := RegExReplace(tag, '\bPadding="[^"]*"', 'Padding="0"')
                else
                    tag := RegExReplace(tag, "(/?)>$", ' Padding="0"$1>')
                if (InStr(tag, "VerticalAlignment="))
                    tag := RegExReplace(tag, '\bVerticalAlignment="[^"]*"', 'VerticalAlignment="Stretch"')
                else
                    tag := RegExReplace(tag, "(/?)>$", ' VerticalAlignment="Stretch"$1>')
                ; 静止透明（透出标题栏色），悬停与按下使用主题交互色。
                if (InStr(tag, "Background="))
                    tag := RegExReplace(tag, '\bBackground="[^"]*"', 'Background="Transparent"')
                if (!InStr(tag, "Style="))
                    tag := RegExReplace(tag, "(/?)>$", ' Style="{StaticResource TitleBarCloseButton}"$1>')
                else if (!InStr(tag, "TitleBarCloseButton"))
                    tag := RegExReplace(tag, '\bStyle="[^"]*"', 'Style="{StaticResource TitleBarCloseButton}"')
            }
            out .= tag
            pos := m.Pos[0] + m.Len[0]
        }
        return out SubStr(mid, pos)
    }

    static BuildApplyFontsPayload(change, minSize := "") {
        global XAML_FontWeight
        family := ""
        weight := XAML_FontWeight
        try {
            if (IsSet(MainSoftData) && IsObject(MainSoftData)) {
                if (MainSoftData.HasProp("FontType"))
                    family := MainSoftData.FontType
                if (MainSoftData.HasProp("FontWeight"))
                    weight := MainSoftData.FontWeight
            }
        }
        if (minSize == "")
            minSize := XAMLHost.GetThemeFontSize()
        return family "|" change "|" weight "|1|" minSize
    }

    static ApplyFontsToAllWindows(change, minSize := "", excludeHost := 0) {
        payload := XAMLHost.BuildApplyFontsPayload(change, minSize)
        for , host in XAMLHost._instances {
            if (!IsObject(host) || !host.HasProp("wpfHwnd") || !host.wpfHwnd)
                continue
            if (excludeHost != 0 && host == excludeHost)
                continue
            if (host.IsFontScaleSkipped())
                continue
            if (!DllCall("user32\IsWindow", "Ptr", host.wpfHwnd, "Int"))
                continue
            try host.Update("Window", "ApplyFonts", payload)
            XAMLHost.SyncChatFontResources(host)
            XAMLHost.SyncCmdEditorTitleFont(host)
        }
    }

    ; ApplyFonts 刷新通用标题栏样式后，再恢复编辑器的字号和按钮样式。
    static SyncCmdEditorTitleFont(host) {
        if (!IsObject(host) || !host.HasProp("xaml"))
            return
        ; 标题、字形与按钮尺寸一次投递，沿用外层已有的收集区间。
        if (!InStr(host.xaml, 'Name="CmdEditorTitle"') && !InStr(host.xaml, 'Name="MacroEditorTitle"'))
            return
        collect := host.wpfHwnd && !host.Collecting()
        if (collect)
            host.BeginCollect()
        oldSkip := host.HasProp("skipFontScale") ? host.skipFontScale : false
        host.skipFontScale := true
        try {
            if (InStr(host.xaml, 'Name="CmdEditorTitle"')) {
                try host.Update("CmdEditorTitle", "FontSize", String(XAMLHost.CmdTitleFontSize()))
                XAMLHost._SyncEditorTitleGlyphs(host, XAMLHost.CmdTitleGlyphSize())
                XAMLHost._SyncCmdChromeCentered(host)
                return
            }
            if (InStr(host.xaml, 'Name="MacroEditorTitle"')) {
                try host.Update("MacroEditorTitle", "FontSize", String(XAMLHost.GetThemeFontSize() + 2))
                XAMLHost._SyncEditorTitleBarSize(host, XAMLHost.MacroTitleBarHeight(), 46)
                XAMLHost._SyncEditorTitleGlyphs(host, XAMLHost.MacroTitleGlyphSize())
                XAMLHost._SyncChromeBtnWidth(host, 46)
            }
        } finally {
            host.skipFontScale := oldSkip
            if (collect)
                host.SendRaw(host.EndCollect())
        }
    }

    static _SyncEditorTitleGlyphs(host, glyphSize) {
        gs := String(glyphSize)
        pin := String(XAMLHost._ChromeGlyphDrawSize(Chr(0xECAF), glyphSize))
        for name in ["BtnClosePanelGlyph", "BtnMinimizeGlyph", "BtnMaximizeGlyph", "BtnPinGlyph", "BtnCmdPointEditGlyph", "BtnCmdPreviewGlyph", "BtnCmdF1Glyph", "BtnCmdF2Glyph", "BtnCmdF3Glyph", "BtnCmdTargeterGlyph", "BtnCmdPlayGlyph", "BtnCmdHelpGlyph", "BtnCmdVideoGlyph"] {
            try host.Update(name, "FontSize", gs)
        }
        closeSize := XAMLHost._ChromeGlyphDrawSize(Chr(0xE8BB), glyphSize)
        try host.Update("BtnClosePanelGlyph", "Width", closeSize)
        try host.Update("BtnClosePanelGlyph", "Height", closeSize)
        try host.Update("BtnCmdF1Glyph", "Width", pin)
        try host.Update("BtnCmdF1Glyph", "Height", pin)
        rangeSize := XAMLHost._ChromeGlyphDrawSize("RangeSelect", glyphSize)
        try host.Update("BtnCmdF1RangeGlyph", "Width", rangeSize)
        try host.Update("BtnCmdF1RangeGlyph", "Height", rangeSize)
        iconFs := "20"
        try host.Update("TitleIconGlyph", "FontSize", iconFs)
    }

    static _SyncCmdChromeCentered(host) {
        width := XAMLHost.CmdChromeBtnWidth()
        height := XAMLHost.CmdTitleBarHeight()
        w := String(width), h := String(height)
        btnHeight := String(Min(width, height))
        for name in ["BtnCmdPointEdit", "BtnCmdPreview", "BtnCmdF1", "BtnCmdF2", "BtnCmdF3", "BtnCmdTargeter", "BtnCmdPlay", "BtnCmdHelp", "BtnCmdVideo"] {
            try host.Update(name, "Width", w)
            try host.Update(name, "MinWidth", w)
            try host.Update(name, "Height", btnHeight)
            try host.Update(name, "MinHeight", btnHeight)
            try host.Update(name, "VerticalAlignment", "Center")
            try host.Update(name, "Margin", "0")
        }
        try host.Update("BtnClosePanel", "Width", w)
        try host.Update("BtnClosePanel", "MinWidth", w)
        try host.Update("BtnClosePanel", "Height", h)
        try host.Update("BtnClosePanel", "MinHeight", h)
        try host.Update("BtnClosePanel", "VerticalAlignment", "Stretch")
        try host.Update("BtnClosePanel", "Margin", "0")
        ; 叉号相对按钮中心左移，避开窗口右上圆弧
        try host.Update("BtnClosePanelGlyph", "Margin", "0,0,0,0")
    }

    static _SyncChromeBtnWidth(host, w) {
        ws := String(w)
        for name in ["BtnClosePanel", "BtnCmdPointEdit", "BtnCmdPreview", "BtnCmdF1", "BtnCmdF2", "BtnCmdF3", "BtnCmdTargeter", "BtnCmdPlay", "BtnCmdHelp", "BtnCmdVideo"] {
            try host.Update(name, "Width", ws)
            try host.Update(name, "MinWidth", ws)
            try host.Update(name, "Margin", "0")
            try host.Update(name, "VerticalAlignment", "Stretch")
        }
    }

    static _SyncEditorTitleBarSize(host, h, closeW) {
        h := String(h)
        for name in ["BtnClosePanel", "BtnMinimize", "BtnMaximize", "BtnPin", "BtnCmdF1", "BtnCmdF2", "BtnCmdF3", "BtnCmdTargeter", "BtnCmdPlay", "BtnCmdHelp", "BtnCmdVideo"] {
            try host.Update(name, "Height", h)
            try host.Update(name, "MinHeight", h)
        }
        try host.Update("BtnClosePanel", "Width", String(closeW))
        try host.Update("BtnClosePanel", "MinWidth", String(closeW))
    }

    ; 进程内 CLR 宿主时，daemon HWND 属于当前 AHK/RMT 进程，绝不能 ProcessClose 自身
    static IsInProcessDaemon() {
        return IsSet(XAML_IN_PROCESS_PREVIEW) && XAML_IN_PROCESS_PREVIEW
    }

    ; 强制结束卡死的 XAML 引擎进程，便于下次重新拉起
    static KillDaemon() {
        hwnd := XAMLHost.daemonHwnd
        XAMLHost.Diag("KillDaemon hwnd=" hwnd)
        XAMLHost.daemonHwnd := 0
        ; 重置健康检查时间窗，避免新 daemon 被判定为刚探测过
        XAMLHost._daemonHealthyTick := 0
        process := XAMLHost.daemonProcessHandle
        XAMLHost.daemonProcessHandle := 0
        if (process) {
            if (!XAMLHost.IsInProcessDaemon()) {
                if (DllCall("kernel32\TerminateProcess", "Ptr", process, "UInt", 0))
                    DllCall("kernel32\WaitForSingleObject", "Ptr", process, "UInt", 3000, "UInt")
            }
            DllCall("kernel32\CloseHandle", "Ptr", process)
        } else if (hwnd) {
            try {
                pid := 0
                DllCall("user32\GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid)
                ; 进程内模式或 PID 即自身时，只清句柄，禁止自杀式 ProcessClose
                if (pid && pid != ProcessExist() && !XAMLHost.IsInProcessDaemon()) {
                    ProcessClose(pid)
                    ProcessWaitClose(pid, 3)
                }
            }
        }
        ; 不按文件名清理：其他 RMT 实例或测试可能使用同名引擎。
    }

    ; 上次确认 daemon 健康的时刻。WM_NULL 探测为同步 ping：daemon 渲染时该消息
    ; 须排队处理，每次建窗执行一次会使主线程阻塞数百毫秒。
    ; 时间窗内直接复用结论，2 秒粒度足以识别真正卡死。
    static _daemonHealthyTick := 0

    static EnsureDaemonHealthy() {
        if (!XAMLHost.daemonHwnd)
            return
        alive := XAMLHost.IsDaemonAlive()
        ; HWND 的存活检查不能缓存，否则引擎刚退出时会把新建窗发给旧句柄。
        if (alive && XAMLHost._daemonHealthyTick && A_TickCount - XAMLHost._daemonHealthyTick < 2000)
            return
        checkedAt := XAMLHost._daemonHealthyTick
        resp := alive ? XAMLHost.IsDaemonResponsive(500) : false
        ; 探测期间若收到实际窗口回执，说明引擎仍在处理队列。
        if (alive && !resp && XAMLHost._daemonHealthyTick != checkedAt && XAMLHost.IsDaemonAlive())
            return
        if (!alive || !resp) {
            ; 暂时繁忙不等于崩溃。杀掉共享引擎会丢失所有窗口中的未保存内容。
            if (alive) {
                XAMLHost.Diag("EnsureDaemonHealthy busy; preserved", "IPC")
                throw Error("界面暂时繁忙，请稍后重试。", "XAMLHost.EnsureDaemonHealthy")
            }
            XAMLHost.Diag(Format("EnsureDaemonHealthy BAD alive={} resp={} -> Kill", alive, resp))
            XAMLHost.KillDaemon()
            XAMLHost._daemonHealthyTick := 0
            return
        }
        XAMLHost._daemonHealthyTick := A_TickCount
    }

    ; 取 daemon 进程映像路径（用于拒绝误连 Release 旧引擎）
    static GetDaemonExePath() {
        if (!XAMLHost.daemonHwnd)
            return ""
        pid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", XAMLHost.daemonHwnd, "UInt*", &pid)
        if (!pid)
            return ""
        hProc := DllCall("kernel32\OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")
        if (!hProc)
            return ""
        try {
            size := 520
            buf := Buffer(size * 2, 0)
            sz := size
            if DllCall("kernel32\QueryFullProcessImageNameW", "Ptr", hProc, "UInt", 0, "Ptr", buf.Ptr, "UInt*", &sz)
                return StrGet(buf, "UTF-16")
        } finally {
            DllCall("kernel32\CloseHandle", "Ptr", hProc)
        }
        return ""
    }

    ; 目录联接/符号链接可能指向同一引擎，不能按路径字面差异重启全部窗口。
    static FinalFilePath(path) {
        handle := DllCall("kernel32\CreateFileW", "Str", path, "UInt", 0, "UInt", 7, "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
        if (!handle || handle == -1)
            return path
        try {
            buf := Buffer(32768 * 2, 0)
            size := DllCall("kernel32\GetFinalPathNameByHandleW", "Ptr", handle, "Ptr", buf, "UInt", 32768, "UInt", 0, "UInt")
            return size && size < 32768 ? StrGet(buf, "UTF-16") : path
        } finally DllCall("kernel32\CloseHandle", "Ptr", handle)
    }

    static SameEnginePath(first, second) {
        return StrLower(first) == StrLower(second)
            || StrLower(this.FinalFilePath(first)) == StrLower(this.FinalFilePath(second))
    }

    ; 若当前 daemon 不是期望的 dll，杀掉以便重新拉起
    static EnsureDaemonMatches(expectedExe) {
        XAMLHost.EnsureDaemonHealthy()
        if (!XAMLHost.daemonHwnd || expectedExe == "")
            return
        ; 进程内宿主时映像路径是 AHK/RMT.exe，与 ahk-xaml.dll 必然不同，不能据此 Kill
        if (XAMLHost.IsInProcessDaemon())
            return
        actual := XAMLHost.GetDaemonExePath()
        if (actual == "")
            return
        if (!XAMLHost.SameEnginePath(actual, expectedExe)) {
            XAMLHost.Diag("EnsureDaemonMatches mismatch actual=" actual " expected=" expectedExe " -> Kill")
            XAMLHost.KillDaemon()
        }
    }

    static Prewarm(exePath := "") {
        ; global XAML_ENGINE_BUILD_LOCATION, XAML_WEBVIEW_USER_DATA_DIR
        ; 先设 RMT_LOG_DIR：引擎日志写哪由这个环境变量决定，Prewarm 是最早拉 daemon 的地方，
        ; 若此时还没实例化过 XAMLHost（GetAppDir 未跑），daemon 就会把日志写去软件目录 Cache\AhkWpf
        XAMLHost.GetAppDir()
        wvDataDir := (IsSet(XAML_WEBVIEW_USER_DATA_DIR) && XAML_WEBVIEW_USER_DATA_DIR != "") ? XAML_WEBVIEW_USER_DATA_DIR : RmtPaths.App("Cache\AhkWpf\WebView2Data")
        EnvSet("AHK_XAML_WEBVIEW_DIR", wvDataDir)
        XAMLHost.EnsureDaemonHealthy()
        if XAMLHost.daemonHwnd
            return
        if (!XAMLHost.daemonReceiver) {
            XAMLHost.daemonReceiver := Gui()
            DllCall("user32\ChangeWindowMessageFilterEx", "Ptr", XAMLHost.daemonReceiver.Hwnd, "UInt", 0x004A, "UInt", 1, "Ptr", 0)
            if (!XAMLHost._msgHooked) {
                OnMessage(0x004A, ObjBindMethod(XAMLHost, "OnCopyData"), 255)
                XAMLHost._msgHooked := true
            }
        }

        if !DirExist(RmtPaths.App("Cache\AhkWpf"))
            DirCreate(RmtPaths.App("Cache\AhkWpf"))

        baseDllName := XAMLHost.GetEngineDllName()
        targetExe := (exePath != "") ? exePath : RmtPaths.App("Cache\AhkWpf\" baseDllName)

        SplitPath(A_LineFile, , &libDir)
        sharedExe := RmtPaths.Join(libDir, "dep\" baseDllName)

        if (A_IsCompiled) {
            targetExe := RmtPaths.Script("Plugins\AHK-XAML\lib\dep\" baseDllName)
        } else if (!A_IsCompiled && exePath == "") {
            buildLoc := IsSet(XAML_ENGINE_BUILD_LOCATION) ? XAML_ENGINE_BUILD_LOCATION : "temp"
            if (exePath == "") {
                if (buildLoc == "lib/dep") {
                    targetExe := sharedExe
                } else {
                    targetExe := RmtPaths.App("Cache\AhkWpf\" baseDllName)
                }
            }

            if (buildLoc == "temp") {
                if !FileExist(targetExe) {
                    if FileExist(sharedExe) {
                        try FileCopy(sharedExe, targetExe, 1)
                    } else if !XAMLHost.CompileEngine(libDir, targetExe) {
                        return
                    }
                }
            } else if (buildLoc == "lib/dep") {
                if !FileExist(targetExe) {
                    if !XAMLHost.CompileEngine(libDir, targetExe)
                        return
                }
            } else { ; both
                if !FileExist(sharedExe) {
                    if !XAMLHost.CompileEngine(libDir, sharedExe)
                        return
                }
                if (!FileExist(targetExe) || FileGetTime(sharedExe) != FileGetTime(targetExe)) {
                    try FileCopy(sharedExe, targetExe, 1)
                }
            }

            XAMLHost.RestoreWebView2Dlls()
            XAMLHost.RestoreAvalonEditDlls()
            XAMLHost.RestoreDocumentDlls()
            SplitPath(targetExe, , &targetDir)
            XAMLHost.CopyRequiredDlls(libDir, targetDir)

        } else {
            ;;@Ahk2Exe-IgnoreBegin
            ;if !FileExist(targetExe)
            ;    FileInstall("dep\ahk-xaml.dll", targetExe, 1)
            ;;@Ahk2Exe-IgnoreEnd
        }

        logArg := (IsSet(XAML_ENABLE_LOGGING) && !XAML_ENABLE_LOGGING) ? ' --no-log' : ''
        ; 同一个引擎不要连拉两次：daemon 从进程创建到发布 hwnd 要两三百毫秒，
        ; 这段时间里 Prewarm 会被再调一次（脚本启动时一次、Show 里 _EnsureDaemon 又一次），
        ; 结果同时起两个 WPF 进程——两个冷启动互相抢 CPU，首帧明显变慢，还多留一个常驻进程。
        ; 只检查本实例持有的进程句柄，其他同名引擎不能阻止本实例启动。
        process := XAMLHost.daemonProcessHandle
        if (process) {
            if (DllCall("kernel32\WaitForSingleObject", "Ptr", process, "UInt", 0, "UInt") == 0x102)
                return
            DllCall("kernel32\CloseHandle", "Ptr", process)
            XAMLHost.daemonProcessHandle := 0
        }
        XAMLHost.daemonProcessHandle := XAMLHost.RunProcess(targetExe, '--daemon "' ProcessExist() '" "' String(XAMLHost.daemonReceiver.Hwnd) '"' logArg, "", true)
    }

    static RunProcess(exePath, args, workingDir := "", hide := true) {
        cmdLine := '"' exePath '" ' args
        siSize := A_PtrSize == 8 ? 104 : 68
        si := Buffer(siSize, 0)
        NumPut("UInt", siSize, si, 0) ; cb
        if (hide) {
            NumPut("UInt", 0x00000001, si, A_PtrSize == 8 ? 60 : 44) ; dwFlags = STARTF_USESHOWWINDOW
            NumPut("UShort", 0, si, A_PtrSize == 8 ? 64 : 48)        ; wShowWindow = SW_HIDE
        }
        piSize := A_PtrSize == 8 ? 24 : 16
        pi := Buffer(piSize, 0)
        status := DllCall("kernel32\CreateProcessW",
            "Ptr", 0,          ; lpApplicationName
            "Str", cmdLine,    ; lpCommandLine
            "Ptr", 0,          ; lpProcessAttributes
            "Ptr", 0,          ; lpThreadAttributes
            "Int", 0,          ; bInheritHandles
            "UInt", 0,         ; dwCreationFlags
            "Ptr", 0,          ; lpEnvironment
            "Ptr", workingDir == "" ? 0 : StrPtr(workingDir), ; lpCurrentDirectory
            "Ptr", si.Ptr,     ; lpStartupInfo
            "Ptr", pi.Ptr,     ; lpProcessInformation
            "Int"              ; Return type
        )
        if (!status)
            return false
        hProcess := NumGet(pi, 0, "Ptr")
        hThread := NumGet(pi, A_PtrSize, "Ptr")
        DllCall("kernel32\CloseHandle", "Ptr", hThread)
        ; 调用方持有进程句柄：用于预热去重、确认退出及只清理本实例的引擎。
        return hProcess
    }

    static RunProcessWait(exePath, args, workingDir := "", hide := true) {
        cmdLine := '"' exePath '" ' args
        siSize := A_PtrSize == 8 ? 104 : 68
        si := Buffer(siSize, 0)
        NumPut("UInt", siSize, si, 0) ; cb
        if (hide) {
            NumPut("UInt", 0x00000001, si, A_PtrSize == 8 ? 60 : 44) ; dwFlags = STARTF_USESHOWWINDOW
            NumPut("UShort", 0, si, A_PtrSize == 8 ? 64 : 48)        ; wShowWindow = SW_HIDE
        }
        piSize := A_PtrSize == 8 ? 24 : 16
        pi := Buffer(piSize, 0)
        status := DllCall("kernel32\CreateProcessW",
            "Ptr", 0,          ; lpApplicationName
            "Str", cmdLine,    ; lpCommandLine
            "Ptr", 0,          ; lpProcessAttributes
            "Ptr", 0,          ; lpThreadAttributes
            "Int", 0,          ; bInheritHandles
            "UInt", 0,         ; dwCreationFlags
            "Ptr", 0,          ; lpEnvironment
            "Ptr", workingDir == "" ? 0 : StrPtr(workingDir), ; lpCurrentDirectory
            "Ptr", si.Ptr,     ; lpStartupInfo
            "Ptr", pi.Ptr,     ; lpProcessInformation
            "Int"              ; Return type
        )
        if (!status)
            return -1
        hProcess := NumGet(pi, 0, "Ptr")
        hThread := NumGet(pi, A_PtrSize, "Ptr")
        DllCall("kernel32\WaitForSingleObject", "Ptr", hProcess, "UInt", 0xFFFFFFFF)
        exitCode := 0
        exitCodeBuf := Buffer(4, 0)
        DllCall("kernel32\GetExitCodeProcess", "Ptr", hProcess, "Ptr", exitCodeBuf.Ptr)
        exitCode := NumGet(exitCodeBuf, 0, "UInt")
        DllCall("kernel32\CloseHandle", "Ptr", hProcess)
        DllCall("kernel32\CloseHandle", "Ptr", hThread)
        return exitCode
    }

    ; SetTimer 按回调对象识别定时器，重新绑定同一方法无法取消原定时器。
    _StopCrashCheck() {
        if (this.HasOwnProp("_crashCheck") && IsObject(this._crashCheck)) {
            SetTimer(this._crashCheck, 0)
            this._crashCheck := ""
        }
    }

    CheckForCrashes() {
        if (this.wpfHwnd != 0) {
            this._StopCrashCheck()
            return
        }
        if FileExist(this.errLog) {
            try {
                err := FileRead(this.errLog)
                FileDelete(this.errLog)
            } catch {
                return
            }
            this._StopCrashCheck()

            ; CompileEngine 将编译器输出写入同一文件（AhkWpfError.log）。
            ; 启动时若正在重编译，本定时器可能先读到编译告警并将其误判为引擎崩溃
            ; （内容为 "warning CSxxxx"，不含异常栈）。此处按特征排除。
            if (Trim(err) == "" || RegExMatch(err, "i)warning CS\d+|error CS\d+"))
                return

            ahkLine := "Unknown"
            snippet := ""
            if RegExMatch(err, "s)AHK_LINE:(.*?)\nXAML_SNIPPET:(.*?)\n\n(.*)", &m) {
                ahkLine := m[1]
                snippet := m[2]
                err := m[3]
            }

            header := "The Background Engine crashed! Details below:"
            if (ahkLine != "Unknown") {
                header := "Engine crashed while rendering AHK Line " ahkLine "!"
            }

            lineNum := 0, colNum := 0
            if (RegExMatch(err, "i)Line\s*(?:number)?\s*['`"]?(\d+)['`"]?\s*(?:and|,)?\s*(?:line)?\s*position\s*['`"]?(\d+)['`"]?", &match)) {
                lineNum := Integer(match[1])
                colNum := Integer(match[2])
            }

            hasRetry := (IsSet(XAML_DIAGNOSTICS_ENABLED) && XAML_DIAGNOSTICS_ENABLED && lineNum > 0)

            while (true) {
                action := XAMLHost.ShowErrorDialog("Engine Crash", header, snippet, err, hasRetry)
                if (action == "skip_property") {
                    if (this.SkipPropertyAndRetry(err, lineNum, colNum)) {
                        break
                    }
                } else if (action == "skip_element") {
                    if (this.SkipElementAndRetry(err, lineNum, colNum)) {
                        break
                    }
                } else {
                    ExitApp()
                }
            }
        }
    }

    static ShowErrorDialog(title, header, snippet, details, hasRetryOptions := false, reason := "") {
        isCompileError := InStr(title, "Compile Error")
        displayTitle := XAMLHost.ErrorText(isCompileError ? "界面引擎编译错误" : "界面引擎异常")
        if (header == "The Background Engine crashed! Details below:")
            header := XAMLHost.ErrorText("界面引擎发生异常，详细信息如下：")
        else if (RegExMatch(header, "^Engine crashed while rendering AHK Line (.*?)!$", &headerMatch))
            header := Format(XAMLHost.ErrorText("渲染 AHK 第 {1} 行时引擎发生异常。"), headerMatch[1])
        else if (header == "Failed to compile background engine.")
            header := XAMLHost.ErrorText("界面引擎编译失败。")
        ; Pre-format the error text for better readability
        details := StrReplace(details, " ---> ", "`r`n`r`n---> ")
        details := StrReplace(details, "`r`n", "`n")
        details := StrReplace(details, "`n", "`r`n")
        details := StrReplace(details, "`r`n   at ", "`r`n`r`n   at ", , &_, 1)

        errGui := Gui("+Resize +MinSize800x600", displayTitle)
        errGui.BackColor := "White"
        errGui.MarginX := 20
        errGui.MarginY := 20

        errGui.SetFont("s13 bold cD00000", "Segoe UI")
        headerText := errGui.Add("Text", "w860", header)

        if (reason != "") {
            errGui.SetFont("s11 bold c003366", "Segoe UI")
            reasonLbl := errGui.Add("Text", "y+15", XAMLHost.ErrorText("错误原因："))
            errGui.SetFont("s10 bold cWhite", "Consolas")
            reasonEdit := CodeBox.Add(errGui, "y+5 w860 ReadOnly -Wrap -E0x200 Background1E1E1E", "`r`n  " reason "`r`n", 0xFFFFFF)
        } else {
            reasonLbl := ""
            reasonEdit := ""
        }

        exceptionMsg := ""
        stackTrace := ""
        ; 仅在下方单独显示堆栈时，才需要额外显示异常消息。
        if (!isCompileError && (pos := InStr(details, "   at ")) > 0) {
            exceptionMsg := Trim(SubStr(details, 1, pos - 1), "`r`n ")
            stackTrace := Trim(SubStr(details, pos), "`r`n ")
        }

        excEdit := ""
        if (exceptionMsg != "") {
            ; Use regex to add spacing and indentation
            exceptionMsg := RegExReplace(exceptionMsg, "m)^([\w\.]+Exception):\s*(.*)", "$1:`r`n    $2")
            exceptionMsg := RegExReplace(exceptionMsg, "m)^(--->\s*[\w\.]+Exception):\s*(.*)", "`r`n$1:`r`n    $2")

            ; Add empty lines at the top and bottom to create pseudo-padding inside the edit control
            exceptionMsg := "`r`n" exceptionMsg "`r`n"

            errGui.SetFont("s10 bold cWhite", "Consolas")
            excEdit := CodeBox.Add(errGui, "y+15 w860 ReadOnly -Wrap -E0x200 Background1E1E1E", exceptionMsg, 0xFFFFFF)
            lineCount := StrSplit(exceptionMsg, "`n").Length
            h := Min(200, Max(40, lineCount * 17 + 8))
            excEdit.Move(, , , h)
        }

        snipLbl := "", snipEdit := ""
        if (snippet != "") {
            errGui.SetFont("s11 bold c003366", "Segoe UI")
            snipLbl := errGui.Add("Text", "y+15", XAMLHost.ErrorText(isCompileError ? "代码片段：" : "生成的 XAML 片段："))
            errGui.SetFont("s9 norm cE0E0E0", "Consolas")
            snipEdit := CodeBox.Add(errGui, "y+5 w860 h150 ReadOnly +VScroll +HScroll -Wrap Background1E1E1E", "`r`n" snippet, 0xE0E0E0)

            ; Auto scroll to the '>>' marker
            lines := StrSplit(snippet, "`n", "`r")
            targetLine := 0
            for index, line in lines {
                if InStr(line, ">>") {
                    targetLine := index
                    break
                }
            }
            if (targetLine > 0) {
                SendMessage(0xB6, 0, targetLine > 3 ? targetLine - 3 : targetLine, snipEdit.Hwnd)
            }
        }

        errGui.SetFont("s11 bold c003366", "Segoe UI")
        traceLbl := errGui.Add("Text", "y+15", XAMLHost.ErrorText(stackTrace != "" ? "完整异常堆栈：" : "详细信息："))
        errGui.SetFont("s9 norm cE0E0E0", "Consolas")
        traceEdit := CodeBox.Add(errGui, "y+5 w860 h250 ReadOnly +VScroll +HScroll -Wrap Background1E1E1E", "`r`n" (stackTrace != "" ? stackTrace : details), 0xE0E0E0)

        userAction := "abort"

        errGui.SetFont("s10 norm cBlack", "Segoe UI")
        btnCopy := errGui.Add("Button", "w150 x20 y+20", XAMLHost.ErrorText("复制到剪切板"))
        btnExport := errGui.Add("Button", "w150 x+10", XAMLHost.ErrorText("导出到文件"))

        btnSkipProp := ""
        btnSkipElem := ""
        if (hasRetryOptions) {
            btnSkipProp := errGui.Add("Button", "w150 x+10", XAMLHost.ErrorText("跳过属性"))
            btnSkipElem := errGui.Add("Button", "w150 x+10", XAMLHost.ErrorText("跳过控件"))
            btnClose := errGui.Add("Button", "w120 x+10 Default", XAMLHost.ErrorText("终止"))
        } else {
            btnClose := errGui.Add("Button", "w120 x+340 Default", XAMLHost.ErrorText("关闭"))
        }

        btnCopy.OnEvent("Click", (*) => CopyToClipboard())
        CopyToClipboard() {
            content := header "`r`n`r`n"
            if (reason != "")
                content .= XAMLHost.ErrorText("错误原因：") "`r`n" reason "`r`n`r`n"
            if (snippet != "")
                content .= XAMLHost.ErrorText("生成的 XAML 片段：") "`r`n" snippet "`r`n`r`n"
            content .= XAMLHost.ErrorText("详细信息：") "`r`n" details
            btnCopy.Text := XAMLHost.ErrorText(XAMLHost.CopyErrorDetails(content) ? "已复制" : "复制失败，请重试")
        }

        btnExport.OnEvent("Click", (*) => ExportLog())
        ExportLog() {
            fileSavePath := FileSelect("S", "AhkEngineCrash_" A_Now ".log", XAMLHost.ErrorText("保存错误日志"), "*.log")
            if (fileSavePath != "") {
                try {
                    if FileExist(fileSavePath)
                        FileDelete(fileSavePath)
                    content := "TIME: " A_Now "`r`n"
                    content .= "HEADER: " header "`r`n`r`n"
                    if (snippet)
                        content .= "XAML SNIPPET:`r`n" snippet "`r`n`r`n"
                    content .= "EXCEPTION DETAILS:`r`n" details
                    FileAppend(content, fileSavePath)
                    MsgBox(XAMLHost.ErrorText("错误日志已保存。"), XAMLHost.ErrorText("导出完成"), "Iconi Owner" errGui.Hwnd)
                } catch as err {
                    MsgBox(XAMLHost.ErrorText("保存错误日志失败：") err.Message, XAMLHost.ErrorText("导出失败"), "Iconx Owner" errGui.Hwnd)
                }
            }
        }

        if (hasRetryOptions) {
            btnSkipProp.OnEvent("Click", (*) => (userAction := "skip_property", errGui.Destroy()))
            btnSkipElem.OnEvent("Click", (*) => (userAction := "skip_element", errGui.Destroy()))
            btnClose.OnEvent("Click", (*) => (userAction := "abort", errGui.Destroy()))
        } else {
            btnClose.OnEvent("Click", (*) => (userAction := "close", errGui.Destroy()))
        }
        errGui.OnEvent("Close", (*) => (userAction := "abort"))

        errGui.OnEvent("Size", Gui_Size)

        Gui_Size(guiObj, minMax, width, height) {
            if (minMax = -1)
                return
            marg := 20
            availW := width - marg * 2

            headerText.GetPos(&tx, &ty, &tw, &th)
            headerText.Move(, , availW)
            currentY := ty + th + 10

            if (reasonLbl != "") {
                reasonLbl.GetPos(&rx, &ry, &rw, &rh)
                reasonLbl.Move(, currentY)
                currentY += rh + 5
            }

            if (reasonEdit != "") {
                reasonEdit.GetPos(&rex, &rey, &rew, &reh)
                reasonEdit.Move(, currentY, availW)
                currentY += reh + 15
            }

            if (excEdit != "") {
                excEdit.GetPos(&ex, &ey, &ew, &eh)
                excEdit.Move(, currentY, availW)
                currentY += eh + 15
            }

            btnClose.GetPos(&bx, &by, &bw, &bh)
            btnY := height - marg - bh
            btnCopy.Move(, btnY)
            btnExport.Move(, btnY)
            if (hasRetryOptions) {
                btnClose.Move(width - marg - bw, btnY)
                btnSkipElem.Move(width - marg - bw - 10 - 150, btnY, 150)
                btnSkipProp.Move(width - marg - bw - 10 - 150 - 10 - 150, btnY, 150)
            } else {
                btnClose.Move(width - marg - bw, btnY)
            }

            availH := btnY - 15 - currentY

            if (snipEdit != "") {
                snipLbl.GetPos(&slx, &sly, &slw, &slh)
                snipLbl.Move(, currentY)
                currentY += slh + 5

                snipH := Max(60, availH * 0.35)
                snipEdit.Move(, currentY, availW, snipH)
                currentY += snipH + 15
                availH := btnY - 15 - currentY
            }

            traceLbl.GetPos(&tlx, &tly, &tlw, &tlh)
            traceLbl.Move(, currentY)
            currentY += tlh + 5

            traceH := Max(60, btnY - 15 - currentY)
            traceEdit.Move(, currentY, availW, traceH)
        }
        btnClose.Focus()

        errGui.Show()
        WinWaitClose(errGui)
        return userAction
    }

    static ErrorText(key) {
        try return GetLang(key)
        catch
            return key
    }

    static CopyErrorDetails(content) {
        loop 3 {
            try {
                A_Clipboard := content
                if (ClipWait(0.3) && A_Clipboard == content)
                    return true
            }
            Sleep(50)
        }
        return false
    }

    Export(filePath) {
        eventBindings := ""
        for ctrlName, events in this.events {
            for eventName, evtList in events {
                eventBindings .= ctrlName ":" eventName ","
            }
        }
        eventBindings := RTrim(eventBindings, ",")

        payload := this.xaml "`n---AHK-XAML-EVENTS---`n" eventBindings

        tempTxt := RmtPaths.App("Cache\AhkWpf\gui_temp.txt")
        if !DirExist(RmtPaths.App("Cache\AhkWpf"))
            DirCreate(RmtPaths.App("Cache\AhkWpf"))

        if FileExist(tempTxt)
            FileDelete(tempTxt)
        FileAppend(payload, tempTxt, "UTF-8")

        baseDllName := XAMLHost.GetEngineDllName()
        targetExe := (this.exePath != "") ? this.exePath : RmtPaths.App("Cache\AhkWpf\" baseDllName)
        SplitPath(A_LineFile, , &libDir)
        sharedExe := RmtPaths.Join(libDir, "dep\" baseDllName)

        if (A_IsCompiled) {
            targetExe := RmtPaths.Script("Plugins\AHK-XAML\lib\dep\" baseDllName)
        } else if (!A_IsCompiled) {
            if !FileExist(sharedExe) {
                if !XAMLHost.CompileEngine(libDir, sharedExe)
                    return
            }
            targetExe := sharedExe
        }

        if !FileExist(targetExe) {
            MsgBox("Fatal Error: Could not locate " baseDllName " to perform compilation.", "AHK-XAML", "Iconx")
            return
        }

        XAMLHost.RunProcessWait(targetExe, '--compress "' tempTxt '" "' filePath '"', "", true)

        if FileExist(tempTxt)
            FileDelete(tempTxt)
    }

    ; 按引擎所在位置解析源码，避免子目录入口漏编同级插件。
    static EngineSources(libDir) {
        sources := []
        for dir in ["dep\src", "..\..\JumpArrow"] {
            Loop Files RmtPaths.Join(libDir, dir "\*.cs")
                sources.Push(A_LoopFileFullPath)
        }
        return sources
    }

    static CompileEngine(libDir, sharedExe, extraResources := [], embedDeps := false) {
        global XAML_ENABLE_WEBVIEW, XAML_ENABLE_AVALONEDIT, XAML_ENABLE_DOCUMENT, XAML_ENABLE_SHADERS
        if (A_IsCompiled) {
            MsgBox("AHK-XAML: Dynamic compilation is not available when the script is compiled. Please compile the engine separately.")
            return
        }

        XAMLHost.RestoreWebView2Dlls()
        ; 清 Cache/DLL 后 Build 目录可能不存在；重定向到不存在的路径时 cmd 直接失败，
        ; 不会写出 AhkWpfError.log，界面只会看到 "Unknown compilation error."。
        buildDir := RmtPaths.App("Cache\Build")
        try if !DirExist(buildDir)
            DirCreate(buildDir)
        errLog := RmtPaths.Join(buildDir, "AhkWpfError.log")
        ; 桥接源码已拆分为 lib\dep\src\*.cs（单文件不超 1500 行），全部参与编译
        srcDir := RmtPaths.Join(libDir, "dep\src")
        if !DirExist(srcDir) {
            MsgBox("C# bridge sources not found in lib\dep\src directory!`nCannot compile shared engine.", "AHK-XAML", "Iconx")
            return false
        }
        SplitPath(sharedExe, , &outDir)
        if (outDir != "" && !DirExist(outDir)) {
            try DirCreate(outDir)
        }
        srcArgs := ""
        for source in XAMLHost.EngineSources(libDir)
            srcArgs .= ' "' source '"'

        cscPath := "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
        if !FileExist(cscPath)
            cscPath := "C:\Windows\Microsoft.NET\Framework\v4.0.30319\csc.exe"

        SplitPath(cscPath, , &cscDir)
        wpfDir := RmtPaths.Join(cscDir, "WPF")

        wvRefs := ""
        wvDef := ""
        if (IsSet(XAML_ENABLE_WEBVIEW) && XAML_ENABLE_WEBVIEW) {
            coreDll := RmtPaths.Join(libDir, "dep\WebView2\Microsoft.Web.WebView2.Core.dll")
            wpfDll := RmtPaths.Join(libDir, "dep\WebView2\Microsoft.Web.WebView2.Wpf.dll")
            if (FileExist(coreDll) && FileExist(wpfDll)) {
                wvRefs := ' /reference:"' coreDll '" /reference:"' wpfDll '"'
                if (embedDeps) {
                    wvRefs .= ' /resource:"' coreDll '",Microsoft.Web.WebView2.Core.dll /resource:"' wpfDll '",Microsoft.Web.WebView2.Wpf.dll'
                }
                wvDef := ' /define:ENABLE_WEBVIEW'
            } else {
                ToolTip("WebView2 DLLs not found in lib\dep\WebView2. Compiling without WebView2 support.")
                SetTimer(() => ToolTip(), -4000)
            }
        }

        ; --- AvalonEdit IDE Component ---
        aeRefs := ""
        aeDef := ""
        if (IsSet(XAML_ENABLE_AVALONEDIT) && XAML_ENABLE_AVALONEDIT) {
            aeDll := RmtPaths.Join(libDir, "dep\AvalonEdit\ICSharpCode.AvalonEdit.dll")
            if (FileExist(aeDll)) {
                aeRefs := ' /reference:"' aeDll '" /reference:System.Windows.Forms.dll /reference:WindowsFormsIntegration.dll'
                if (embedDeps) {
                    aeRefs .= ' /resource:"' aeDll '",ICSharpCode.AvalonEdit.dll'
                }
                aeDef := ' /define:ENABLE_AVALONEDIT'
            } else {
                ToolTip("AvalonEdit DLL not found in lib\dep\AvalonEdit. Compiling without IDE support.")
                SetTimer(() => ToolTip(), -4000)
            }
        }

        ; --- Document Editor (OpenXml + NPOI) ---
        docRefs := ""
        docDef := ""
        if (IsSet(XAML_ENABLE_DOCUMENT) && XAML_ENABLE_DOCUMENT) {
            oxDll := RmtPaths.Join(libDir, "dep\OpenXml\DocumentFormat.OpenXml.dll")
            if (FileExist(oxDll)) {
                docRefs := ' /reference:"' oxDll '"'
                if (embedDeps) {
                    docRefs .= ' /resource:"' oxDll '",DocumentFormat.OpenXml.dll'
                }
                ; Also add NPOI if available for .doc support
                npoiDll := RmtPaths.Join(libDir, "dep\OpenXml\NPOI.dll")
                if (FileExist(npoiDll)) {
                    docRefs .= ' /reference:"' npoiDll '"'
                    if (embedDeps) {
                        docRefs .= ' /resource:"' npoiDll '",NPOI.dll'
                    }
                    npoiOoxmlDll := RmtPaths.Join(libDir, "dep\OpenXml\NPOI.OOXML.dll")
                    npoiOpenXml4NetDll := RmtPaths.Join(libDir, "dep\OpenXml\NPOI.OpenXml4Net.dll")
                    if (FileExist(npoiOoxmlDll)) {
                        docRefs .= ' /reference:"' npoiOoxmlDll '"'
                        if (embedDeps) {
                            docRefs .= ' /resource:"' npoiOoxmlDll '",NPOI.OOXML.dll'
                        }
                    }
                    if (FileExist(npoiOpenXml4NetDll)) {
                        docRefs .= ' /reference:"' npoiOpenXml4NetDll '"'
                        if (embedDeps) {
                            docRefs .= ' /resource:"' npoiOpenXml4NetDll '",NPOI.OpenXml4Net.dll'
                        }
                    }
                }
                docDef := ' /define:ENABLE_DOCUMENT'
            } else {
                ToolTip("OpenXml DLL not found in lib\dep\OpenXml. Compiling without Document Editor support.")
                SetTimer(() => ToolTip(), -4000)
            }
        }

        shDef := ""
        if (IsSet(XAML_ENABLE_SHADERS) && XAML_ENABLE_SHADERS) {
            shDef := ' /define:ENABLE_SHADERS'
        }

        gifRef := ""
        gifDll := RmtPaths.Join(libDir, "dep\WpfAnimatedGif\WpfAnimatedGif.dll")
        if (FileExist(gifDll)) {
            gifRef := ' /reference:"' gifDll '"'
            if (embedDeps) {
                gifRef .= ' /resource:"' gifDll '",WpfAnimatedGif.dll'
            }
        }

        ; Embed component resources directly into the DLL for zero-disk-IO loading
        embeddedRes := ""
        bamlPath := RmtPaths.Join(libDir, "dep\xaml.components.baml")
        xamlPath := RmtPaths.Join(libDir, "dep\xaml.components.xaml")
        if FileExist(bamlPath) {
            embeddedRes .= ' /resource:"' bamlPath '",xaml.components.baml'
        } else if FileExist(xamlPath) {
            embeddedRes .= ' /resource:"' xamlPath '",xaml.components.xaml'
        }

        for _, res in extraResources {
            if FileExist(res) {
                SplitPath(res, &resName)
                embeddedRes .= ' /resource:"' res '",' resName
            }
        }

        ; 进程退出后，映像与安全软件的文件句柄可能稍晚释放；只短暂重试当前目标。
        loop 10 {
            try FileDelete(sharedExe)
            if (!FileExist(sharedExe))
                break
            if (A_Index < 10)
                Sleep(100)
        }
        if FileExist(sharedExe) {
            SplitPath(sharedExe, &sharedName)
            MsgBox("Error: The target DLL '" sharedName "' is locked by a running process.`n`nPlease close all running instances of your application and try compiling again.", "Build Error", "Iconx")
            return false
        }

        cmd := A_ComSpec ' /c ""' cscPath '" /nologo /target:winexe /out:"' sharedExe '" /lib:"' wpfDir '" /reference:System.dll /reference:System.Core.dll /reference:System.Xml.dll /reference:PresentationFramework.dll /reference:PresentationCore.dll /reference:WindowsBase.dll /reference:System.Xaml.dll /reference:UIAutomationProvider.dll /reference:UIAutomationTypes.dll' wvRefs wvDef aeRefs aeDef docRefs docDef shDef gifRef embeddedRes srcArgs ' > "' errLog '" 2>&1"'
        RunWait(cmd, "", "Hide")

        if !FileExist(sharedExe) {
            errOut := FileExist(errLog) ? FileRead(errLog) : ("Unknown compilation error.`n`nHint: compile log missing at:`n" errLog "`nOften means Cache\Build could not be created, or csc redirect failed.")
            snippet := ""
            reason := ""

            if RegExMatch(errOut, "m)^([a-zA-Z]:\\[^\(]+)\((\d+),(\d+)\):\s*error\s*(CS\d+:\s*[^\r\n]+)", &match) {
                filePath := match[1]
                lineNum := Integer(match[2])
                colNum := Integer(match[3])
                reason := match[4]

                if FileExist(filePath) {
                    try {
                        lines := StrSplit(FileRead(filePath), "`n", "`r")
                        if (lineNum > 0 && lineNum <= lines.Length) {
                            codeLine := lines[lineNum]
                            pointerLine := ""
                            loop colNum - 1
                                pointerLine .= " "
                            pointerLine .= "^"

                            startLine := Max(1, lineNum - 3)
                            endLine := Min(lines.Length, lineNum + 3)

                            for idx, lineStr in lines {
                                if (idx >= startLine && idx <= endLine) {
                                    if (idx == lineNum) {
                                        snippet .= ">> " idx ":  " codeLine "`n"
                                        snippet .= "   " RegExReplace(idx, ".", " ") "   " pointerLine "`n"
                                    } else {
                                        snippet .= "   " idx ":  " lineStr "`n"
                                    }
                                }
                            }
                            snippet := Trim(snippet, "`n")
                        }
                    }
                }
            }

            ; 编译日志本身不进日志中心（构建产物），但失败结果要能在日志里看到
            try RMTLogPlugin("界面引擎", "编译失败: " (reason != "" ? reason : "详见 " errLog), RMT_LV_ERROR)
            XAMLHost.ShowErrorDialog("Engine Compile Error", "Failed to compile background engine.", snippet, errOut, false, reason)
            return false
        }
        try FileDelete(errLog)
        return true
    }

    ; 目标已是最新就不复制：这些 dll 每次启动都被覆盖重写一遍，
    ; 白磁盘 IO 还会触发杀软实时扫描，实测能把引擎进程的启动推迟近 1 秒
    static _CopyIfStale(src, dst) {
        if (!FileExist(src))
            return
        if (FileExist(dst)) {
            try {
                if (FileGetSize(src) = FileGetSize(dst) && FileGetTime(src, "M") = FileGetTime(dst, "M"))
                    return
            }
        }
        try FileCopy(src, dst, 1)
    }

    static CopyRequiredDlls(libDir, targetDir) {
        depDir := RmtPaths.Join(libDir, "dep")
        if (IsSet(XAML_ENABLE_WEBVIEW) && XAML_ENABLE_WEBVIEW) {
            if FileExist(RmtPaths.Join(depDir, "WebView2\WebView2Loader.dll")) {
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "WebView2\WebView2Loader.dll"), RmtPaths.Join(targetDir, "WebView2Loader.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "WebView2\Microsoft.Web.WebView2.Core.dll"), RmtPaths.Join(targetDir, "Microsoft.Web.WebView2.Core.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "WebView2\Microsoft.Web.WebView2.Wpf.dll"), RmtPaths.Join(targetDir, "Microsoft.Web.WebView2.Wpf.dll"))
            }
        }
        if (IsSet(XAML_ENABLE_AVALONEDIT) && XAML_ENABLE_AVALONEDIT) {
            if FileExist(RmtPaths.Join(depDir, "AvalonEdit\ICSharpCode.AvalonEdit.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "AvalonEdit\ICSharpCode.AvalonEdit.dll"), RmtPaths.Join(targetDir, "ICSharpCode.AvalonEdit.dll"))
        }
        if (IsSet(XAML_ENABLE_DOCUMENT) && XAML_ENABLE_DOCUMENT) {
            if FileExist(RmtPaths.Join(depDir, "OpenXml\DocumentFormat.OpenXml.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "OpenXml\DocumentFormat.OpenXml.dll"), RmtPaths.Join(targetDir, "DocumentFormat.OpenXml.dll"))
            if FileExist(RmtPaths.Join(depDir, "OpenXml\NPOI.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "OpenXml\NPOI.dll"), RmtPaths.Join(targetDir, "NPOI.dll"))
            if FileExist(RmtPaths.Join(depDir, "OpenXml\NPOI.OOXML.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "OpenXml\NPOI.OOXML.dll"), RmtPaths.Join(targetDir, "NPOI.OOXML.dll"))
            if FileExist(RmtPaths.Join(depDir, "OpenXml\NPOI.OpenXml4Net.dll"))
                XAMLHost._CopyIfStale(RmtPaths.Join(depDir, "OpenXml\NPOI.OpenXml4Net.dll"), RmtPaths.Join(targetDir, "NPOI.OpenXml4Net.dll"))
        }
    }


    BundleCustomEngine(targetExe) {
        if (A_IsCompiled) {
            MsgBox("AHK-XAML: Dynamic compilation is not available when the script is compiled. Please compile the engine separately.")
            return
        }
        ; If running in /build mode, write AXML metadata directly to the source script for standalone compiled execution
        if (A_Args.Length > 0 && A_Args[1] == "/build" && IsSet(AXML) && HasProp(AXML, "ParsedData") && AXML.ParsedData.Length > 0) {
            metadataStr := AXML.SerializeParsedData()
            escapedMetadata := StrReplace(metadataStr, "`r", "")
            escapedMetadata := StrReplace(escapedMetadata, "`n", "``n")
            escapedMetadata := StrReplace(escapedMetadata, '"', '""')
            metadataBlock := '`n;=== AXML METADATA ===`nAXML_METADATA := "' escapedMetadata '"`n;=== AXML METADATA END ===`n'

            try {
                scriptContent := FileRead(RmtPaths.ScriptFile, "UTF-8")
                ; Strip existing metadata block if present
                scriptContent := RegExReplace(scriptContent, "s)(?:\r?\n)?[ \t]*;=== AXML METADATA ===.*;=== AXML METADATA END ===(?:\r?\n)?")

                ; Insert at the top of the file, right after #Requires if present, otherwise at the very top
                if (pos := RegExMatch(scriptContent, "mi)^[ \t]*#Requires\b")) {
                    posLineEnd := InStr(scriptContent, "`n", , pos)
                    left := SubStr(scriptContent, 1, posLineEnd)
                    right := SubStr(scriptContent, posLineEnd + 1)
                    scriptContent := left metadataBlock right
                } else {
                    scriptContent := metadataBlock scriptContent
                }

                FileDelete(RmtPaths.ScriptFile)
                FileAppend(scriptContent, RmtPaths.ScriptFile, "UTF-8")
            }
        }

        cleanXaml := StrReplace(this.xaml, "%resources%", "")
        cleanXaml := StrReplace(cleanXaml, "%components%", "")

        tempDir := RmtPaths.App("Cache\AhkWpf")
        if !DirExist(tempDir)
            DirCreate(tempDir)

        tempXaml := RmtPaths.Join(tempDir, "app_payload.xaml")
        tempBaml := RmtPaths.Join(tempDir, "app_payload.baml")
        tempEvents := RmtPaths.Join(tempDir, "app_payload.events")

        try FileDelete(tempXaml)
        try FileDelete(tempBaml)
        try FileDelete(tempEvents)

        FileAppend(cleanXaml, tempXaml, "UTF-8")

        SplitPath(A_LineFile, , &libDir)
        toolPath := RmtPaths.Join(libDir, "..\tools\compile_baml.ps1")
        forceXaml := (IsSet(XAML_FORCE_XAML_BUNDLING) && XAML_FORCE_XAML_BUNDLING) || EnvGet("AHK_XAML_FORCE_XAML") == "1"
        if (!forceXaml && FileExist(toolPath)) {
            cmd := 'powershell.exe -ExecutionPolicy Bypass -File "' toolPath '" -InputXaml "' tempXaml '" -OutputBaml "' tempBaml '"'
            RunWait(cmd, "", "Hide")
        }

        eventsStr := ""
        for ctrlName, evtMap in this.events {
            for evtName, arr in evtMap {
                limit := 0
                queue := false
                for evtObj in arr {
                    if (evtObj.HasProp("LimitFPS") && evtObj.LimitFPS > 0) {
                        limit := evtObj.LimitFPS
                        queue := evtObj.QueueLimited
                    }
                }

                evtToken := ctrlName ":" evtName
                if (limit > 0)
                    evtToken .= "@" limit (queue ? "Q" : "")

                eventsStr .= evtToken ","
            }
        }
        eventsStr := Trim(eventsStr, ",")
        if (eventsStr != "") {
            FileAppend(eventsStr, tempEvents, "UTF-8")
        }

        resList := []
        if FileExist(tempBaml) {
            resList.Push(tempBaml)
        } else {
            ToolTip("Warning: BAML compilation failed. Falling back to XAML bundling...")
            SetTimer(() => ToolTip(), -3000)
            if FileExist(tempXaml) {
                resList.Push(tempXaml)
            } else {
                MsgBox("Failed to bundle custom engine: XAML payload file not found.", "AHK-XAML", "Iconx")
                return false
            }
        }

        if FileExist(tempEvents)
            resList.Push(tempEvents)

        tempAxml := RmtPaths.Join(tempDir, "app_payload.axml")
        try FileDelete(tempAxml)
        if (IsSet(AXML) && HasProp(AXML, "ParsedData") && AXML.ParsedData.Length > 0) {
            FileAppend(AXML.SerializeParsedData(), tempAxml, "UTF-8")
            resList.Push(tempAxml)
        }

        SplitPath(targetExe, &targetName)
        try {
            while ProcessExist(targetName) {
                ProcessClose(targetName)
                Sleep(50)
            }
        }
        try FileDelete(targetExe)
        if FileExist(targetExe) {
            MsgBox("Error: The target DLL '" targetName "' is locked by a running process.`n`nPlease close all running instances of your application and try building again.", "Build Error", "Iconx")
            return false
        }

        success := XAMLHost.CompileEngine(libDir, targetExe, resList, true)

        if (success) {
            SplitPath(targetExe, , &targetDir)
            ; Copy native WebView2Loader.dll if WebView2 is enabled
            if (IsSet(XAML_ENABLE_WEBVIEW) && XAML_ENABLE_WEBVIEW) {
                depDir := RmtPaths.Join(libDir, "dep")
                if FileExist(RmtPaths.Join(depDir, "WebView2\WebView2Loader.dll")) {
                    try FileCopy(RmtPaths.Join(depDir, "WebView2\WebView2Loader.dll"), RmtPaths.Join(targetDir, "WebView2Loader.dll"), 1)
                }
            }
        }

        try FileDelete(tempXaml)
        try FileDelete(tempBaml)
        try FileDelete(tempEvents)
        try FileDelete(tempAxml)

        return success
    }

    _EnsureDaemon() {
        ; global XAML_ENGINE_BUILD_LOCATION, XAML_WEBVIEW_USER_DATA_DIR, XAML_FORCE_DYNAMIC_COMPILE
        ; 保证引擎日志进项目 Log\：spawn 前必须已设 RMT_LOG_DIR
        XAMLHost.GetAppDir()
        wvDataDir := (IsSet(XAML_WEBVIEW_USER_DATA_DIR) && XAML_WEBVIEW_USER_DATA_DIR != "") ? XAML_WEBVIEW_USER_DATA_DIR : RmtPaths.App("Cache\AhkWpf\WebView2Data")
        EnvSet("AHK_XAML_WEBVIEW_DIR", wvDataDir)
        baseDllName := XAMLHost.GetEngineDllName()
        targetExe := (this.exePath != "") ? this.exePath : RmtPaths.App("Cache\AhkWpf\" baseDllName)
        if !DirExist(RmtPaths.App("Cache\AhkWpf"))
            DirCreate(RmtPaths.App("Cache\AhkWpf"))
        try if !DirExist(RmtPaths.App("Cache\Build"))
            DirCreate(RmtPaths.App("Cache\Build"))
        if FileExist(this.errLog) {
            try FileDelete(this.errLog)
        }

        SplitPath(A_LineFile, , &libDir)
        sharedExe := RmtPaths.Join(libDir, "dep\" baseDllName)

        if (A_IsCompiled) {
            targetExe := RmtPaths.Script("Plugins\AHK-XAML\lib\dep\" baseDllName)
        } else if (!A_IsCompiled && this.exePath == "") {
            srcDir := RmtPaths.Join(libDir, "dep\src")
            ; 缓存判定与实际编译使用同一份源码列表。
            newestSrcTime := "00000000000000"
            for source in XAMLHost.EngineSources(libDir) {
                t := FileGetTime(source)
                if (t > newestSrcTime)
                    newestSrcTime := t
            }
            configAhk := RmtPaths.Join(libDir, "XAML_Config.ahk")
            configTime := FileExist(configAhk) ? FileGetTime(configAhk) : 0
            components := RmtPaths.Join(libDir, "dep\xaml.components")
            componentsPath := FileExist(components ".baml") ? components ".baml" : components ".xaml"
            componentsTime := FileExist(componentsPath) ? FileGetTime(componentsPath) : 0
            forceCompile := IsSet(XAML_FORCE_DYNAMIC_COMPILE) && XAML_FORCE_DYNAMIC_COMPILE
            buildLoc := IsSet(XAML_ENGINE_BUILD_LOCATION) ? XAML_ENGINE_BUILD_LOCATION : "temp"

            if (buildLoc == "lib/dep") {
                targetExe := sharedExe
            } else {
                targetExe := RmtPaths.App("Cache\AhkWpf\" baseDllName)
            }

            ; 只结束本实例的引擎；其他实例占用编译目标时应报告失败，不能按名称结束进程。
            if (forceCompile && DirExist(srcDir)) {
                compileTarget := (buildLoc == "temp") ? targetExe : sharedExe
                needCompile := !FileExist(compileTarget) || Max(newestSrcTime, configTime, componentsTime) > FileGetTime(compileTarget)
                if (needCompile) {
                    XAMLHost.KillDaemon()
                    try FileDelete(compileTarget)
                    if !XAMLHost.CompileEngine(libDir, compileTarget)
                        return ""
                }
            }

            if (!FileExist(targetExe)) {
                if (buildLoc == "temp" && FileExist(sharedExe)) {
                    try FileCopy(sharedExe, targetExe, 1)
                } else if (!forceCompile) {
                    if !XAMLHost.CompileEngine(libDir, targetExe)
                        return ""
                }
            }

            if (buildLoc == "both" && FileExist(sharedExe)) {
                if (!FileExist(targetExe) || FileGetTime(sharedExe) != FileGetTime(targetExe)) {
                    try FileCopy(sharedExe, targetExe, 1)
                }
            }

            if (this.exePath != "" && !FileExist(targetExe)) {
                MsgBox("Custom Engine DLL not found: " targetExe, "AHK-XAML", "Iconx")
                return ""
            }

            XAMLHost.RestoreWebView2Dlls()
            XAMLHost.RestoreAvalonEditDlls()
            XAMLHost.RestoreDocumentDlls()
            SplitPath(targetExe, , &targetDir)
            XAMLHost.CopyRequiredDlls(libDir, targetDir)
        } else {
            ;@Ahk2Exe-IgnoreBegin
            if !FileExist(targetExe)
                FileInstall("dep\ahk-xaml.dll", targetExe, 1)
            ;@Ahk2Exe-IgnoreEnd
        }

        ; 引擎已退出/卡死/路径不对时必须清掉并重启
        XAMLHost.EnsureDaemonHealthy()
        XAMLHost.EnsureDaemonMatches(targetExe)
        if XAMLHost.daemonHwnd
            return targetExe

        if FileExist(this.errLog) {
            try FileDelete(this.errLog)
        }

        if !XAMLHost.daemonHwnd {
            if (IsSet(XAML_IN_PROCESS_PREVIEW) && XAML_IN_PROCESS_PREVIEW) {
                if (!XAMLHost.daemonReceiver) {
                    XAMLHost.daemonReceiver := Gui()
                    DllCall("user32\ChangeWindowMessageFilterEx", "Ptr", XAMLHost.daemonReceiver.Hwnd, "UInt", 0x004A, "UInt", 1, "Ptr", 0)
                    if (!XAMLHost._msgHooked) {
                        OnMessage(0x004A, ObjBindMethod(XAMLHost, "OnCopyData"), 255)
                        XAMLHost._msgHooked := true
                    }
                }
                XAMLHost.InitializeInProcess(targetExe)
                engineType := XAMLHost.CLR_BridgeAssembly.GetType_2("AhkWpfEngine")
                static nullObj := ComValue(13, 0)
                args := ComObjArray(0xC, 1)
                args[0] := String(XAMLHost.daemonReceiver.Hwnd)
                XAMLHost.daemonHwnd := engineType.InvokeMember_3("StartInProcess", 0x158, nullObj, nullObj, args)
            } else {
                XAMLHost.Prewarm(targetExe)
                ; Ready 要等样式加载完才发。冷启动这一段能超过 5 秒，等不够就会放弃建窗，进程在但主界面不出现。
                startWait := A_TickCount
                while (!XAMLHost.daemonHwnd && A_TickCount - startWait < 60000) {
                    Sleep(10)
                }
            }
        }
        return targetExe
    }

    _BuildTrackedCsv() {
        uniqueCsv := Map()
        for ctrlName in this.events
            uniqueCsv[ctrlName] := true
        for ctrlName in this.tracked
            uniqueCsv[ctrlName] := true
        trackedCsv := ""
        for name in uniqueCsv
            trackedCsv .= name ","
        return RTrim(trackedCsv, ",")
    }

    _BuildEventBindings() {
        eventBindings := ""
        for cName, events in this.events {
            for eName, evtList in events {
                eventBindings .= cName ":" eName ","
            }
        }
        return RTrim(eventBindings, ",")
    }

    _SendCopyData(hwnd, buf, timeoutMs := 8000) {
        if (!hwnd)
            return false
        cds := Buffer(A_PtrSize * 3)
        NumPut("Ptr", 0, cds, 0)
        NumPut("UInt", buf.Size, cds, A_PtrSize)
        NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)
        ret := 0
        ; SMTO_ABORTIFHUNG：引擎卡死时超时返回，避免 AHK 永久挂起
        ok := DllCall("user32\SendMessageTimeoutW", "Ptr", hwnd, "UInt", 0x004A, "Ptr", 0, "Ptr", cds.Ptr
            , "UInt", 0x0002, "UInt", timeoutMs, "UPtr*", &ret, "Ptr")
        return ok != 0
    }

    _SendToEngine(payload) {
        if (!this.IsDevToolsWindow()) {
            XAMLHost.LogDevTools("OUT", payload)
        }
        XAMLHost.EnsureDaemonHealthy()
        if (!XAMLHost.daemonHwnd) {
            this._EnsureDaemon()
            startWait := A_TickCount
            while (!XAMLHost.daemonHwnd && A_TickCount - startWait < 60000)
                Sleep(10)
        }
        if (!XAMLHost.daemonHwnd || !XAMLHost.IsDaemonAlive())
            return
        buf := Buffer(StrPut(payload, "UTF-8"))
        StrPut(payload, buf, "UTF-8")
        head := SubStr(payload, 1, 48)
        t0 := A_TickCount
        if (this._SendCopyData(XAMLHost.daemonHwnd, buf, 20000)) {
            XAMLHost.Diag(Format("SendToEngine OK cost={}ms head=[{}]", A_TickCount - t0, head))
            return
        }
        ; 超时不代表消息被丢掉。冷启动时窗口可能马上就建出来，先等句柄，不要把引擎杀掉。
        XAMLHost.Diag(Format("SendToEngine TIMEOUT cost={}ms head=[{}] -> wait hwnd", A_TickCount - t0, head))
        startWait := A_TickCount
        while (!this.wpfHwnd && XAMLHost.IsDaemonAlive() && A_TickCount - startWait < 20000)
            Sleep(50)
        if (this.wpfHwnd)
            return
        if (XAMLHost.IsDaemonAlive())
            throw Error("界面创建尚未完成，请稍后重试。", "XAMLHost._SendToEngine")
        XAMLHost.Diag(Format("SendToEngine TIMEOUT cost={}ms head=[{}] -> Kill+retry", A_TickCount - t0, head))
        XAMLHost.KillDaemon()
        this._EnsureDaemon()
        startWait := A_TickCount
        while (!XAMLHost.daemonHwnd && A_TickCount - startWait < 60000)
            Sleep(10)
        if (XAMLHost.daemonHwnd && XAMLHost.IsDaemonAlive()) {
            ok2 := this._SendCopyData(XAMLHost.daemonHwnd, buf, 20000)
            XAMLHost.Diag("SendToEngine retry " (ok2 ? "OK" : "FAIL"))
        } else {
            XAMLHost.Diag("SendToEngine retry aborted: no daemon")
        }
    }

    ; ---------------------------------------------------------------
    ; 异步建窗：写共享内存 + PostMessage，投递即返回
    ;
    ; WM_COPYDATA 仅支持 SendMessage，须等待 daemon 从队列取出后才返回。
    ; daemon 为单线程，渲染其他窗口时该等待为数十至数百毫秒，期间 AHK 主线程
    ; 完全阻塞，其他窗口（含悬浮窗）的刷新定时器随之停滞。
    ; 此处将 payload 放入共享内存，仅以 PostMessage 传递原子号：
    ; 引擎在 WndProc 中同步取走，随后仍交由 Dispatcher 异步建窗。
    ;
    ; 返回 false 表示该路径不可用，调用方回退到同步的 _SendToEngine。
    ; ---------------------------------------------------------------
    ; 命名注意：不能命名为 asyncCreateMsg —— AHK 中方法名与属性名共用命名空间
    ; 且大小写不敏感，会与下方 AsyncCreateMsg() 冲突，赋值时报 "Property is read-only"
    static _asyncCreateMsgId := 0

    ; 双方以同一注册名获取同一消息 ID
    static AsyncCreateMsg() {
        if (!XAMLHost._asyncCreateMsgId)
            XAMLHost._asyncCreateMsgId := DllCall("user32\RegisterWindowMessageW", "Str", "RMT_XAML_CREATE", "UInt")
        return XAMLHost._asyncCreateMsgId
    }

    _SendToEngineAsync(payload) {
        ; 进程内预览模式无 daemon 接收窗口，异步消息无人处理，直接回退同步路径
        if (IsSet(XAML_IN_PROCESS_PREVIEW) && XAML_IN_PROCESS_PREVIEW)
            return false
        XAMLHost.EnsureDaemonHealthy()
        if (!XAMLHost.daemonHwnd) {
            this._EnsureDaemon()
            startWait := A_TickCount
            while (!XAMLHost.daemonHwnd && A_TickCount - startWait < 60000)
                Sleep(10)
        }
        if (!XAMLHost.daemonHwnd || !XAMLHost.IsDaemonAlive())
            return false

        msgId := XAMLHost.AsyncCreateMsg()
        if (!msgId)
            return false

        len := StrPut(payload, "UTF-8") - 1      ; 不含结尾 0
        if (len <= 0)
            return false
        size := 4 + len + 1   ; 长度头 + UTF-8 正文 + StrPut 写入的结尾 0

        ; 上一次的映射此时已读取完毕（两次 Show 之间包含完整的界面操作）
        this._ReleaseCreateMap()

        name := "RMT_XC_" this.id
        hMap := DllCall("kernel32\CreateFileMappingW", "Ptr", -1, "Ptr", 0, "UInt", 4
            , "UInt", 0, "UInt", size, "Str", name, "Ptr")
        if (!hMap)
            return false
        p := DllCall("kernel32\MapViewOfFile", "Ptr", hMap, "UInt", 6, "UInt", 0, "UInt", 0, "UPtr", size, "Ptr")
        if (!p) {
            DllCall("kernel32\CloseHandle", "Ptr", hMap)
            return false
        }
        try {
            NumPut("UInt", len, p, 0)
            StrPut(payload, p + 4, "UTF-8")
        } finally {
            DllCall("kernel32\UnmapViewOfFile", "Ptr", p)
        }

        ; 映射句柄须保留：引擎按名称 OpenFileMapping，句柄关闭后映射即失效
        this._createMap := hMap
        atom := DllCall("kernel32\GlobalAddAtomW", "Str", name, "UShort")
        if (!atom) {
            this._ReleaseCreateMap()
            return false
        }
        this._createAtom := atom

        sent := 0
        try sent := DllCall("user32\PostMessageW", "Ptr", XAMLHost.daemonHwnd
            , "UInt", msgId, "Ptr", atom, "Ptr", 0, "Int")
        if (!sent) {
            this._ReleaseCreateMap(true)
            return false
        }
        XAMLHost.Diag(Format("SendToEngineAsync head=[{}] size={}", SubStr(payload, 1, 32), len))
        return true
    }

    ; 原子为引用计数：消息送达后由引擎读取并删除，此处不可重复删除
    ; （重复删除会影响系统复用的原子）。仅在消息未送出时才自行撤销，
    ; 否则该原子将永久保留在系统原子表中。
    _ReleaseCreateMap(dropAtom := false) {
        if (this._createMap) {
            try DllCall("kernel32\CloseHandle", "Ptr", this._createMap)
            this._createMap := 0
        }
        if (dropAtom && this._createAtom) {
            try DllCall("kernel32\GlobalDeleteAtom", "UShort", this._createAtom)
        }
        this._createAtom := 0
    }

    ; 首帧就使用已排队的颜色；保留队列，Loaded 时仍同步引擎/应用级资源。
    ; 只传主题色和窗口圆角，避免每个颜色都在 AHK 中扫描、复制整份 XAML。
    _InitialBrushes() {
        colors := ""
        for item in this._updateQueue {
            if (item.type == "batch") {
                for entry in item.arr {
                    if (entry.ControlName == "Resource" && (SubStr(entry.Value, 1, 1) == "#" || entry.PropertyName == "WindowRadius"))
                        colors .= entry.PropertyName "=" entry.Value ";"
                }
            } else if (item.ctrl == "Resource" && (SubStr(item.val, 1, 1) == "#" || item.prop == "WindowRadius"))
                colors .= item.prop "=" item.val ";"
        }
        return colors
    }

    ; 让引擎解析窗口的同时在 AHK 准备初值。LoadedHwnd 可能在 Show 内重入，
    ; 填充结束前不公布句柄，所有 Update 仍走同一份首帧队列。
    ShowWithFill(fill) {
        this._deferredLoad := ""
        try {
            ; 只在已有预热进程且窗口提供了可中断准备任务时，利用握手等待期。
            prepare := this.HasOwnProp("_prepareOpening") ? this.DeleteProp("_prepareOpening") : ""
            cold := IsObject(prepare) && XAMLHost.daemonProcessHandle && !XAMLHost.daemonHwnd
            if cold {
                fill.Call()
                prepare.Call(true)
            }
            this.Show()
            if !cold
                fill.Call()
            if IsObject(prepare) && XAMLHost.daemonHwnd && !this._deferredLoad
                prepare.Call(false)
        } finally {
            payload := this.DeleteProp("_deferredLoad")
            if (payload != "")
                XAMLHost._DispatchPayload(payload)
        }
    }

    Show(assetPath := "") {
        targetExe := this._EnsureDaemon()
        if (targetExe == "")
            return

        if (!this.HasOwnProp("_pendingClose") || !this._pendingClose)
            this._closeRequested := false
        this._lastLoadedHwnd := 0
        trackedCsv := this._BuildTrackedCsv()

        if (assetPath != "") {
            ; File-based asset path (BAML or .bin)
            ; Build event bindings from runtime registrations (includes events added after ExportBAML)
            eventBindings := this._BuildEventBindings()
            payload := "CREATE_WINDOW|" this.id "|" trackedCsv "|" A_ScriptName "|" String(this.ownerHwnd) "|" assetPath "|" eventBindings
                . "|" XAMLHost.GetUiScale() "|" (this.IsFontScaleSkipped() ? "True" : "False")
            this.wpfHwnd := 0
            this._SendToEngine(payload)
        } else {
            ; Inline mode: embed XAML + events directly in the CREATE_WINDOW message
            ; This eliminates the Engine|Ready -> XAML_PAYLOAD round-trip entirely
            eventBindings := this._BuildEventBindings()
            ; 所有窗口都在创建前写入最终主题色，不能等异步 LoadedHwnd 再刷默认配色。
            brushes := this.HasOwnProp("_updateQueue") ? this._InitialBrushes() : ""
            cleanXaml := StrReplace(this.xaml, "%resources%", "")
            ; 只改窗口本身的 Transparent，避免把标题栏关闭/最小化钮也刷成 BgColor（和标题栏色不一致）
            winEnd := InStr(cleanXaml, ">")
            if (winEnd) {
                head := SubStr(cleanXaml, 1, winEnd)
                ; Popup 的透明属性不代表顶级窗口透明。
                if (!InStr(head, 'AllowsTransparency="True"')) {
                    head := StrReplace(head, 'Background="Transparent"', 'Background="{DynamicResource BgColor}"')
                    cleanXaml := head SubStr(cleanXaml, winEnd + 1)
                }
            }
            XAMLHost.SyncThemeFontDelta()
            cleanXaml := XAMLHost.ApplyFontSizeDelta(cleanXaml, this.IsFontScaleSkipped())
            if (!this.IsFontScaleSkipped())
                XAMLHost.ApplyTitleBarHeight(&cleanXaml)
            ; 主题字体粗细 / 文字清晰度（窗口级默认值，元素显式设置时以元素为准）
            try {
                global XAML_FontWeight, XAML_TextClarity
                if (!this.IsFontScaleSkipped()) {
                    fontFamily := ""
                    try {
                        if (IsSet(MainSoftData) && IsObject(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "")
                            fontFamily := MainSoftData.FontType
                    }
                    if (fontFamily != "") {
                        fontFamily := StrReplace(fontFamily, '"', "")
                        if (InStr(cleanXaml, "TextElement.FontFamily="))
                            cleanXaml := RegExReplace(cleanXaml, 'TextElement\.FontFamily="[^"]*"', 'TextElement.FontFamily="' fontFamily '"')
                        else
                            cleanXaml := StrReplace(cleanXaml, "TextElement.FontSize=", 'TextElement.FontFamily="' fontFamily '" TextElement.FontSize=')
                    }
                }
                cleanXaml := StrReplace(cleanXaml, 'TextElement.FontWeight="Normal"', 'TextElement.FontWeight="' XAML_FontWeight '"')
                if (XAML_TextClarity == 1) {
                    cleanXaml := StrReplace(cleanXaml, 'TextOptions.TextFormattingMode="Display"', 'TextOptions.TextFormattingMode="Ideal"')
                } else                 if (XAML_TextClarity == 3) {
                    cleanXaml := StrReplace(cleanXaml, 'TextOptions.TextRenderingMode="ClearType"', 'TextOptions.TextRenderingMode="Aliased"')
                }
            }
            XAMLHost.ApplyDialogVisualScale(&cleanXaml, this.IsFontScaleSkipped(), this.ownerHwnd)
            XAMLHost.ApplyUiScaleResources(&cleanXaml, this.IsFontScaleSkipped())
            inlinePayload := "#INIT#" (brushes == "" ? "" : "#BRUSH#" StrLen(brushes) ":" brushes) cleanXaml "`n---AHK-XAML-EVENTS---`n" eventBindings
            ; 后台启动（rmt -min）：让引擎建完窗立刻收起，避免「先显示再被隐藏」的那一下
            if (this.HasOwnProp("_startHidden") && this._startHidden)
                inlinePayload := "#HIDDEN#" inlinePayload
            payload := "CREATE_WINDOW_INLINE|" this.id "|" trackedCsv "|" A_ScriptName "|" String(this.ownerHwnd) "|" inlinePayload

            ; CRITICAL: Reset wpfHwnd BEFORE sending, not after.
            ; _SendToEngine uses SendMessageW which may trigger LoadedHwnd reentrantly
            ; (the daemon's Dispatcher can process the BeginInvoke during the synchronous wait).
            ; If we reset AFTER, we clobber the valid HWND set by the LoadedHwnd handler.
            this.wpfHwnd := 0
            ; 异步通道可用就不等回执：建窗要等 daemon 从队列里取出消息，几十到几百毫秒，
            ; 那段时间主线程全阻塞，界面上别的东西也跟着停。失败自动回退同步路径。
            if (!this.asyncCreate || !this._SendToEngineAsync(payload))
                this._SendToEngine(payload)
        }

        this._StopCrashCheck()
        if (!this.wpfHwnd && !this._closeRequested) {
            this._crashCheck := ObjBindMethod(this, "CheckForCrashes")
            SetTimer(this._crashCheck, 50)
        }
    }

    static LogDevTools(dir, payload) {
        try {
            if (IsSet(XAML_DevTools_Instance) && IsObject(XAML_DevTools_Instance) && HasMethod(XAML_DevTools_Instance, "LogIPC")) {
                SetTimer(LogIPCCallback, -1)
            }
        }

        LogIPCCallback() {
            try {
                if (IsSet(XAML_DevTools_Instance) && IsObject(XAML_DevTools_Instance) && HasMethod(XAML_DevTools_Instance, "LogIPC")) {
                    XAML_DevTools_Instance.LogIPC(dir, payload)
                }
            }
        }
    }

    static OnCopyData(wParam, lParam, msg, hwnd) {
        if (msg != 0x004A)
            return 0

        lpData := NumGet(lParam, A_PtrSize * 2, "Ptr")
        payload := StrGet(lpData, "UTF-8")
        parts := StrSplit(payload, "|", , 3)
        if (parts.Length >= 3) {
            isDevTools := false
            if (IsSet(XAML_DevTools_Instance) && IsObject(XAML_DevTools_Instance) && HasProp(XAML_DevTools_Instance, "app") && XAML_DevTools_Instance.app && HasProp(XAML_DevTools_Instance.app, "host") && XAML_DevTools_Instance.app.host) {
                isDevTools := (parts[2] == XAML_DevTools_Instance.app.host.id)
            }
            if (!isDevTools) {
                XAMLHost.LogDevTools("IN", payload)
            }
        }
        ; 统一走日志中心的「运行诊断」通道，不再单独写 AhkTrace.log
        if (!IsSet(XAML_ENABLE_LOGGING) || XAML_ENABLE_LOGGING)
            XAMLHost.Diag("OnCopyData: " payload, "管道")
        ; 引擎日志：引擎只负责投递，落盘、级别过滤、滚动全部由日志中心统一处理。
        ; 格式 LOG|级别|来源|消息，消息里的换行在引擎侧已转义为 \n 字面量。
        if (InStr(payload, "LOG|") == 1) {
            ; 一批可能有多条（引擎攒够一次投递），逐行处理
            for line in StrSplit(payload, "`n", "`r") {
                if (SubStr(line, 1, 4) != "LOG|")
                    continue
                lp := StrSplit(line, "|", , 4)
                if (lp.Length < 4)
                    continue
                level := lp[2], src := lp[3]
                body := StrReplace(lp[4], "\n", "`n")
                ; 引擎事件归「软件」通道；级别由引擎给出，是否真正落盘由通道级别决定
                RMTLog(level, "system", src, body)
            }
            return 1
        }

        if (!InStr(payload, "EVENT|") && !InStr(payload, "DAEMON|") && !InStr(payload, "MRESPONSE|") && !InStr(payload, "MRESPONSE2|"))
            return 0

        ; 字符串已复制到本进程。先释放等待建窗回执的发送线程，再反向发送首帧，
        ; 避免初始化期间占用事件队列，也避免把首帧布局耗时计入建窗通知的超时。
        if (SubStr(payload, 1, 6) == "EVENT|" && InStr(payload, "|Window|LoadedHwnd|")
            && (DllCall("user32\InSendMessageEx", "Ptr", 0, "UInt") & 9) == 1)
            DllCall("user32\ReplyMessage", "Ptr", 1)
        return XAMLHost._DispatchPayload(payload)
    }

    ; 回传丢失时也走正常分发流程，确保队列、回调和首帧通知顺序一致。
    RecoverLoadedHwnd(hwnd) {
        if (this.wpfHwnd || !hwnd || (this.HasOwnProp("_closeRequested") && this._closeRequested)
            || XAMLHost._instances.Get(this.id, 0) != this)
            return false
        return XAMLHost._DispatchPayload("EVENT|" this.id "|Window|LoadedHwnd|" hwnd)
    }

    static _DispatchPayload(payload) {
        lines := StrSplit(payload, "`n", "`r")
        parts := StrSplit(lines[1], "|", , 5)

        if (parts[1] == "DAEMON" && parts[2] == "Ready") {
            XAMLHost.daemonHwnd := Integer(parts[3])
            return 1
        }

        ; Handle MQUERY responses (targeted query results)
        if (parts[1] == "MRESPONSE" || parts[1] == "MRESPONSE2") {
            winId := parts[2]
            if !XAMLHost._instances.Has(winId)
                return 0
            inst := XAMLHost._instances[winId]
            ; 只接受本轮查询；超时后的迟到回包不能污染下一次读数。
            request := inst.HasOwnProp("_queryWaiting") ? inst._queryWaiting : false
            if (parts[1] != "MRESPONSE2" || parts.Length < 4
                || !IsObject(request) || parts[3] != String(request.id))
                return 1
            ; Parse length-prefixed state lines from lines[2..n]
            resultMap := Map()
            Loop lines.Length {
                if (A_Index == 1 || lines[A_Index] == "")
                    continue
                pos := InStr(lines[A_Index], "=")
                if pos {
                    k := SubStr(lines[A_Index], 1, pos - 1)
                    resultMap[k] := XAMLHost.DecodeValue(SubStr(lines[A_Index], pos + 1))
                }
            }
            XAMLHost._daemonHealthyTick := A_TickCount
            request.result := resultMap
            if inst._queryWaiting == request
                inst._queryWaiting := false
            return 1
        }

        if (parts.Length < 4)
            return 0

        winId := parts[2], ctrlName := parts[3], eventName := parts[4]
        if (eventName == "WebMessageReceived")
            XAMLHost.Diag("OnCopyData WebMessageReceived: " payload, "WebView")
        ; 异步更新的协议控制帧：不走事件表，也不该出现在回调里
        if (ctrlName == "Window" && (eventName == "AsyncAck" || eventName == "AsyncReady")) {
            if !XAMLHost._instances.Has(winId)
                return 0
            inst := XAMLHost._instances[winId]
            XAMLHost._daemonHealthyTick := A_TickCount
            if (eventName == "AsyncReady")
                inst.OnAsyncReady()
            else
                inst.OnAsyncAck(parts.Length >= 5 ? parts[5] : 0)
            return 1
        }
        if !XAMLHost._instances.Has(winId)
            return 0

        instance := XAMLHost._instances[winId]

        if (ctrlName == "Engine" && eventName == "Error") {
            instance._ReleaseCreateMap()
            instance._StopCrashCheck()
            ; The payload contains newlines which were truncated by StrSplit(lines[1])
            ; Re-extract from the original message to get the full exception!
            pos := InStr(payload, "|Engine|Error|")
            if (pos) {
                rawPayload := SubStr(payload, pos + 14)
                errorMsg := XAMLHost.DecodeValue(rawPayload)
            } else {
                errorMsg := XAMLHost.DecodeValue(parts[5])
            }

            ahkLine := "Unknown"
            snippet := ""
            reason := ""
            if RegExMatch(errorMsg, "s)AHK_LINE:(.*?)\nXAML_SNIPPET:(.*?)\nREASON:(.*?)\n\n(.*)", &m) {
                ahkLine := m[1]
                snippet := m[2]
                reason := m[3]
                errorMsg := m[4]
            } else if RegExMatch(errorMsg, "s)AHK_LINE:(.*?)\nXAML_SNIPPET:(.*?)\n\n(.*)", &m) {
                ahkLine := m[1]
                snippet := m[2]
                errorMsg := m[3]
            }

            header := "The Background Engine crashed! Details below:"
            if (ahkLine != "Unknown") {
                header := "Engine crashed while rendering AHK Line " ahkLine "!"
            }

            lineNum := 0, colNum := 0
            if (RegExMatch(errorMsg, "i)Line\s*(?:number)?\s*['`"]?(\d+)['`"]?\s*(?:and|,)?\s*(?:line)?\s*position\s*['`"]?(\d+)['`"]?", &match)) {
                lineNum := Integer(match[1])
                colNum := Integer(match[2])
            }

            hasRetry := (IsSet(XAML_DIAGNOSTICS_ENABLED) && XAML_DIAGNOSTICS_ENABLED && lineNum > 0)

            while (true) {
                action := XAMLHost.ShowErrorDialog("Engine Crash", header, snippet, errorMsg, hasRetry, reason)
                if (action == "skip_property") {
                    if (instance.SkipPropertyAndRetry(errorMsg, lineNum, colNum)) {
                        break
                    }
                } else if (action == "skip_element") {
                    if (instance.SkipElementAndRetry(errorMsg, lineNum, colNum)) {
                        break
                    }
                } else {
                    ExitApp()
                }
            }
            return 1
        }

        if (ctrlName == "Engine" && eventName == "Ready") {
            targetHwnd := Integer(parts[5])

            eventBindings := ""
            for cName, events in instance.events {
                for eName, evtList in events {
                    eventBindings .= cName ":" eName ","
                }
            }
            eventBindings := RTrim(eventBindings, ",")

            cleanXaml := StrReplace(instance.xaml, "%resources%", "")
            cleanXaml := XAMLHost.ApplyFontSizeDelta(cleanXaml, instance.IsFontScaleSkipped())
            XAMLHost.ApplyDialogVisualScale(&cleanXaml, instance.IsFontScaleSkipped(), instance.ownerHwnd)
            XAMLHost.ApplyUiScaleResources(&cleanXaml, instance.IsFontScaleSkipped())
            payload := "XAML_PAYLOAD|" cleanXaml "`n---AHK-XAML-EVENTS---`n" eventBindings
            buf := Buffer(StrPut(payload, "UTF-8"))
            StrPut(payload, buf, "UTF-8")

            cds := Buffer(A_PtrSize * 3)
            NumPut("Ptr", 0, cds, 0)
            NumPut("UInt", buf.Size, cds, A_PtrSize)
            NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)

            XAMLHost.SendCopyData(targetHwnd, cds)
            payload := ""
            buf := ""
            return 1
        }

        initSent := false
        if (ctrlName == "Window" && eventName == "LoadedHwnd") {
            if (instance.HasOwnProp("_deferredLoad")) {
                instance._deferredLoad := payload
                return 1
            }
            ; 发送超时重试或主窗补查后，迟到的通知不能重复初始化或重置回调计数。
            loadedHwnd := Integer(parts[5])
            if (instance.HasOwnProp("_lastLoadedHwnd") && instance._lastLoadedHwnd == loadedHwnd)
                return 1
            instance._ReleaseCreateMap()
            instance._StopCrashCheck()
            instance._lastLoadedHwnd := loadedHwnd
            instance.wpfHwnd := loadedHwnd
            instance._loadedOnce := true
            ; 刚收到建窗回执，复用健康检查窗口，避免连续开窗时在布局过程中同步探测。
            XAMLHost._daemonHealthyTick := A_TickCount
            ; 句柄回来之前就请求过关窗（窗口刚建就被点掉）：这里补发一次
            if (instance.HasOwnProp("_pendingClose") && instance._pendingClose) {
                instance._pendingClose := false
                instance._updateQueue := []
                try DllCall("user32\PostMessageW", "Ptr", instance.wpfHwnd, "UInt", 0x0010, "Ptr", 0, "Ptr", 0)
                return 1
            }
            ; 引擎在 HWND 显示前遮住首帧，等初始化完成和 WPF 绘制完成后才显示。
            ; skipQueueFlush：调用方接管这批更新（并入自身的 collect 一并投递），
            ; 此处不执行同步发送。指令窗口即采用该方式（有独立的补主题流程）。
            if (instance.HasOwnProp("_updateQueue")
                && !(instance.HasOwnProp("skipQueueFlush") && instance.skipQueueFlush)) {
                ; 排队期间的更新合并为一次发送。
                ; 量最大的来源是 ApplyXamlTheme（主题 ~30 条 Resource），本身已是一次批量；
                ; 剩下的零散项也并进去，避免多条同步 IPC 往返。
                pending := instance._updateQueue
                instance._updateQueue := []
                batch := []
                for item in pending {
                    if (item.type == "single")
                        batch.Push({ ControlName: item.ctrl, PropertyName: item.prop, Value: item.val })
                    else if (item.type == "batch") {
                        for sub in item.arr
                            batch.Push(sub)
                    }
                }

                ; 已开启异步更新的窗口：将内容、主题与字体合并进同一条 payload
                ; 一次投递。不可分两次异步发送：槽为覆盖式，后一次会覆盖前一次。
                ;
                ; 此处位于引擎事件回调栈中：建槽需发送同步 AsyncAttach，而引擎正在等待
                ; 该事件回执，再次发送会相互等待，因此整段操作移交伪线程执行。
                if (instance.HasProp("asyncUpdate") && instance.asyncUpdate) {
                    try SetTimer(ObjBindMethod(XAMLHost, "_FlushQueueAsync", instance, batch), -1)
                }
                else {
                    ; 同步窗口的初值、字体和标题栏按原顺序合并，避免逐次触发布局。
                    collect := !instance.Collecting()
                    if (collect)
                        instance.BeginCollect()
                    ; 大宏的初值可能有数百万字符。单独保留，避免每次追加标题栏属性都复制整份数据。
                    initial := ""
                    try {
                        if (batch.Length) {
                            if (collect) {
                                try initial := instance._BuildBatchPayload(batch)
                            } else
                                try instance.BatchUpdate(batch)
                        }
                        ; 控件样式（xaml.components）中固定写入的 FontSize 不参与 XAML 字符串替换；
                        ; 与主题滑条行为一致：开窗后按主题下限再夹取一次，重启后生效。
                        if (!instance.IsFontScaleSkipped()) {
                            try {
                                themeFs := XAMLHost.GetThemeFontSize()
                                instance.Update("Window", "ApplyFonts", XAMLHost.BuildApplyFontsPayload(0, themeFs))
                                ; AiChatFontSize 仅用于 AI 聊天界面；不含该资源的窗口每次开窗会多出两次无效同步 IPC
                                if (InStr(instance.xaml, "AiChatFontSize"))
                                    XAMLHost.SyncChatFontResources(instance)
                                XAMLHost.SyncCmdEditorTitleFont(instance)
                            }
                        }
                    } finally {
                        if (collect) {
                            ; 没有加载回调时，初值和完成标记共用一次 IPC，避免两次消息之间重新布局。
                            initSent := !instance.events.Has("Window") || !instance.events["Window"].Has("LoadedHwnd")
                            cmds := instance.EndCollect()
                            if (initSent)
                                cmds .= "`nWindow|InitialUpdateComplete|"
                            ; 异步建窗交出句柄后可能立刻收到关闭请求。只取消已销毁窗口的首帧。
                            try instance._SendInitialBatch("Window|InitialBatch`n" initial cmds)
                            catch as err {
                                if (err.What != "XAMLHost.SendCopyData" || (!instance._closeRequested && instance.wpfHwnd))
                                    throw
                            }
                        }
                    }
                }
            }
        }
        if (ctrlName == "Window" && eventName == "Closed") {
            ; 刚处理完关闭的窗口也能证明引擎在响应，避免紧接着开窗又同步探测。
            XAMLHost._daemonHealthyTick := A_TickCount
            instance._StopCrashCheck()
            instance.wpfHwnd := 0
            instance._ReleaseAsyncUpdSlot()
        }

        stateMap := Map()

        eventData := ""
        if (parts.Length >= 5) {
            prefix := "EVENT|" winId "|" ctrlName "|" eventName "|"
            pos := InStr(payload, prefix)
            if (pos) {
                rawPayload := SubStr(payload, pos + StrLen(prefix))
                eventData := XAMLHost.DecodeValue(rawPayload)
            } else {
                eventData := XAMLHost.DecodeValue(parts[5])
            }
            if (eventData != "")
                stateMap[eventName] := eventData
        }

        if (eventName == "Drop" && eventData != "") {
            stateMap["DropFiles"] := StrSplit(eventData, "|")
        }
        if (eventName == "DragMove" && eventData != "") {
            stateMap["DragCoords"] := eventData
        }

        Loop lines.Length {
            if (A_Index == 1 || lines[A_Index] == "")
                continue
            pos := InStr(lines[A_Index], "=")
            if pos {
                k := SubStr(lines[A_Index], 1, pos - 1)
                stateMap[k] := XAMLHost.DecodeValue(SubStr(lines[A_Index], pos + 1))
            }
        }

        baseEventName := eventName
        ; 在业务回调执行前记录，回调报错时仍保留触发错误的那一步。
        if (IsObject(XAMLHost.ActivityObserver))
            try XAMLHost.ActivityObserver.Call(instance, ctrlName, eventName)
        extraArg := ""
        if InStr(eventName, ":") {
            parts := StrSplit(eventName, ":", , 2)
            baseEventName := parts[1]
            extraArg := parts.Length >= 2 ? parts[2] : ""
        }

        ; 同时匹配完整名（如 KeyDown:Return）与基名（KeyDown），兼容两种注册方式
        matchNames := []
        if (instance.events.Has(ctrlName)) {
            if (instance.events[ctrlName].Has(eventName))
                matchNames.Push(eventName)
            if (baseEventName != eventName && instance.events[ctrlName].Has(baseEventName))
                matchNames.Push(baseEventName)
        }
        hasEvent := matchNames.Length > 0
        ; Loaded 回调仍在定时器中执行；最后一个回调结束后才通知引擎揭示窗口。
        if (ctrlName == "Window" && eventName == "LoadedHwnd") {
            instance._pendingLoadedCallbacks := 0
            for matchName in matchNames
                instance._pendingLoadedCallbacks += instance.events[ctrlName][matchName].Length
            if (!instance._pendingLoadedCallbacks && !initSent)
                instance.Update("Window", "InitialUpdateComplete", "")
        }
        if (!IsSet(XAML_ENABLE_LOGGING) || XAML_ENABLE_LOGGING)
            XAMLHost.Diag("dispatch " ctrlName "." eventName " hasEvent=" (hasEvent ? "true" : "false") " eventsCount=" (instance.events.Has(ctrlName) ? instance.events[ctrlName].Count : 0), "管道")

        if (hasEvent) {
            if (baseEventName == "SelectionBox" || baseEventName == "CtrlSelectionBox") {
                str := ""
                for k, v in stateMap
                    str .= k "=" v ", "
                if (!IsSet(XAML_ENABLE_LOGGING) || XAML_ENABLE_LOGGING)
                    XAMLHost.Diag("SelectionBox: " str, "管道")
            }
            for matchName in matchNames {
                evtList := instance.events[ctrlName][matchName]
                for evtObj in evtList {
                    cb := ObjBindMethod(instance, "_RunDiagnosticCallback", evtObj.Callback)

                    ; Handle optional event key args without breaking older 3-param callbacks
                    if (ctrlName == "Window" && eventName == "LoadedHwnd")
                        SetTimer(ObjBindMethod(instance, "_RunLoadedCallback", cb, stateMap), -1, evtObj.Priority)
                    else if (extraArg != "")
                        SetTimer(cb.Bind(stateMap, ctrlName, { Key: extraArg }), -1, evtObj.Priority)
                    else if (instance.HasOwnProp("_batchEditorRefresh") && instance._batchEditorRefresh
                        && (baseEventName == "SelectionChanged" || baseEventName == "Checked"
                            || baseEventName == "Unchecked" || baseEventName == "Click" || baseEventName == "TextChanged"))
                        SetTimer(ObjBindMethod(instance, "_RunEditorCallback", cb, stateMap, ctrlName, baseEventName), -1, evtObj.Priority)
                    else
                        SetTimer(cb.Bind(stateMap, ctrlName, baseEventName), -1, evtObj.Priority)
                }
            }
        }
        ; 一次性窗口在 Closed 回调全部入队后解除注册，并断开回调对宿主的反向引用。
        if (ctrlName == "Window" && eventName == "Closed" && instance.HasOwnProp("disposeOnClose") && instance.disposeOnClose) {
            if (instance.HasOwnProp("_bindBatchTick")) {
                SetTimer(instance._bindBatchTick, 0)
                instance.DeleteProp("_bindBatchTick")
            }
            instance.events.Clear()
            XAMLHost._instances.Delete(winId)
        }
        return 1
    }

    _RunLoadedCallback(callback, state) {
        try {
            if (this.wpfHwnd && !this._closeRequested)
                callback.Call(state, "Window", "LoadedHwnd")
        } catch as err {
            if ((this.wpfHwnd && !this._closeRequested)
                || (err.What != "XAMLHost.SendCopyData" && err.What != "XAMLHost.Query"))
                throw
        } finally {
            this._pendingLoadedCallbacks -= 1
            if (!this._pendingLoadedCallbacks && this.wpfHwnd && !this._closeRequested)
                this.Update("Window", "InitialUpdateComplete", "")
        }
    }

    ; =========================================================================
    ; Length-Prefixed Value Decoder (replaces Base64)
    ; Format: "BYTELEN:rawvalue" — e.g. "16:Hello😀 Worl|d"
    ; Falls back to base64 if value doesn't match length-prefix pattern.
    ; =========================================================================

    static DecodeValue(encoded) {
        if (encoded == "")
            return ""
        ; Length-prefixed format: "123:actual value here"
        if RegExMatch(encoded, "^(\d+):", &m) {
            byteLen := Integer(m[1])
            valueStart := m.Pos[0] + m.Len[0]
            rawAfterColon := SubStr(encoded, valueStart)
            if (byteLen == 0)
                return ""
            ; Count how many chars span byteLen UTF-8 bytes
            ; 完整长字段由系统一次核对字节数，避免 AHK 对几百万个字符逐个切片。
            if (byteLen >= 4096 && StrPut(rawAfterColon, "UTF-8") - 1 == byteLen)
                val := rawAfterColon
            else
                val := SubStr(rawAfterColon, 1, XAMLHost.UTF8BytesToCharCount(rawAfterColon, byteLen))
            ; 还原 LengthPrefix 里转义的 \r\n（与桥接侧对称）
            return StrReplace(StrReplace(val, "&#x0A;", "`n"), "&#x0D;", "`r")
        }
        ; Fallback: legacy base64 (safe to remove after long-term testing)
        return XAMLHost.Base64Decode(encoded)
    }

    ; Count how many characters span targetBytes UTF-8 bytes starting from the beginning of str
    static UTF8BytesToCharCount(str, targetBytes) {
        bytes := 0
        chars := 0
        sLen := StrLen(str)
        while (bytes < targetBytes && chars < sLen) {
            cp := Ord(SubStr(str, chars + 1, 1))
            if (cp <= 0x7F)
                bytes += 1
            else if (cp <= 0x7FF)
                bytes += 2
            else if (cp >= 0xD800 && cp <= 0xDBFF) {
                ; Surrogate pair in UTF-16 → 4 bytes in UTF-8
                bytes += 4
                chars += 1  ; skip low surrogate
            }
            else if (cp <= 0xFFFF)
                bytes += 3
            else
                bytes += 4
            chars++
        }
        return chars
    }

    ; =========================================================================
    ; Query API — on-demand value reads from the WPF process
    ; Supports single, multi, and wildcard (*) queries
    ; =========================================================================

    ; Query specific control values on-demand.
    ; Usage:
    ;   val := ui.Query("TxtName")              ; single → string
    ;   state := ui.Query("TxtName", "SldPower") ; multi → Map
    ;   all := ui.Query("*")                     ; wildcard → Map of all tracked
    Query(names*) {
        if (names.Length == 0)
            return Map()
        if (!this.wpfHwnd) {
            if (this.HasOwnProp("_loadedOnce") && this._loadedOnce)
                throw Error("界面已关闭，无法读取控件值。", "XAMLHost.Query")
            return this._QueryQueued(names*)
        }
        if (this.HasOwnProp("_queryWaiting") && this._queryWaiting)
            throw Error("界面查询正在进行，请稍后重试。", "XAMLHost.Query")
        this._FlushEditorRefresh(names*)
        ; 异步更新可能还在队列里：先发完再查，否则读到的是改动前的旧值
        this.FlushAsync()

        ; Build CSV of control names
        csv := ""
        for n in names
            csv .= n ","
        csv := RTrim(csv, ",")

        ; Send MQUERY to the WPF engine
        ; 回包后、调用方取值前，窗口就绪回调可能再次查询。每次调用独立持有自己的结果。
        request := {id: ++XAMLHost.queryCounter}
        payload := "MQUERY2|" request.id "|" csv
        buf := Buffer(StrPut(payload, "UTF-8"))
        StrPut(payload, buf, "UTF-8")
        cds := Buffer(A_PtrSize * 3)
        NumPut("Ptr", 0, cds, 0)
        NumPut("UInt", buf.Size, cds, A_PtrSize)
        NumPut("Ptr", buf.Ptr, cds, A_PtrSize * 2)

        this._queryWaiting := request
        try {
            ; 超大宏全量替换后，x86 可能仍在重排文本。只为正文读取预留排版时间。
            XAMLHost.SendCopyData(this.wpfHwnd, cds, XAMLHost._ControlTimeout(csv))
            startTick := A_TickCount
            while (!request.HasOwnProp("result") && A_TickCount - startTick < 500)
                Sleep(1)
            if !request.HasOwnProp("result")
                throw Error("界面查询未返回，请稍后重试。", "XAMLHost.Query")
            result := request.result
        } finally {
            if this._queryWaiting == request
                this._queryWaiting := false
        }

        ; Single query returns a plain string; multi returns Map
        if (names.Length == 1 && names[1] != "*")
            return (Type(result) == "Map" && result.Has(names[1])) ? result[names[1]] : ""
        return Type(result) == "Map" ? result : Map()
    }

    ; Show 前 Update/BatchUpdate 尚在队列里，初始化联动也必须能读到刚写入的值。
    ; 只投影显式写入的属性和下拉候选项，不模拟布局；建窗后始终以引擎查询为准。
    _QueryQueued(names*) {
        controls := Map()
        if (this.HasOwnProp("_updateQueue")) {
            for pending in this._updateQueue {
                entries := pending.type == "batch" ? pending.arr
                    : [{ControlName: pending.ctrl, PropertyName: pending.prop, Value: pending.val}]
                for entry in entries {
                    if (!entry.HasProp("ControlName") || !entry.HasProp("PropertyName") || !entry.HasProp("Value"))
                        continue
                    name := entry.ControlName, prop := entry.PropertyName, value := String(entry.Value)
                    if (!controls.Has(name))
                        controls[name] := {props: Map(), items: [], hasItems: false, value: ""}
                    c := controls[name]
                    c.props[prop] := value
                    switch prop {
                        case "ClearItems":
                            c.items := [], c.hasItems := true, c.value := ""
                            c.props["Text"] := "", c.props["SelectedIndex"] := "-1"
                        case "AddItem":
                            c.items.Push(value)
                        case "SelectedIndex":
                            c.value := ""
                            if (c.hasItems && IsInteger(value) && value >= 0 && value < c.items.Length)
                                c.value := c.items[Integer(value) + 1]
                            c.props["Text"] := c.value
                        case "Text", "Password", "Value", "SelectedItem", "SelectedValue", "SelectedDate":
                            c.value := value
                        case "IsChecked":
                            c.value := (value = "True" || value = "1") ? "True" : "False"
                            c.props[prop] := c.value
                    }
                }
            }
        }
        wanted := names
        if (names.Length == 1 && names[1] == "*") {
            wanted := []
            for name in this.tracked
                wanted.Push(name)
        }
        result := Map()
        for query in wanted {
            parts := StrSplit(query, ">", , 2)
            if (!controls.Has(parts[1]))
                continue
            c := controls[parts[1]]
            result[query] := parts.Length == 1 ? c.value : c.props.Get(parts[2], "")
        }
        return (names.Length == 1 && names[1] != "*") ? result.Get(names[1], "") : result
    }

    ; =========================================================================
    ; Legacy Base64 — DEPRECATED, kept as fallback during transition.
    ; TODO: Remove after long-term testing confirms length-prefix works everywhere.
    ; =========================================================================

    static Base64Encode(str) {
        if (str == "")
            return ""
        buf := Buffer(StrPut(str, "UTF-8"))
        StrPut(str, buf, "UTF-8")
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", buf.Size - 1, "UInt", 0x00000001, "Ptr", 0, "UInt*", &size := 0)
        b64 := Buffer(size * 2)
        DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", buf.Size - 1, "UInt", 0x00000001, "Ptr", b64, "UInt*", &size)
        return StrReplace(StrReplace(StrGet(b64, "UTF-16"), "`r", ""), "`n", "")
    }

    static Base64Decode(b64) {
        if (b64 == "")
            return ""
        size := 0
        DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &size, "Ptr", 0, "Ptr", 0)
        buf := Buffer(size)
        DllCall("crypt32\CryptStringToBinaryW", "Str", b64, "UInt", 0, "UInt", 1, "Ptr", buf, "UInt*", &size, "Ptr", 0, "Ptr", 0)
        return StrGet(buf, "UTF-8")
    }

    GetCharIndex(xaml, lineNumber, linePosition) {
        pos := 1
        Loop lineNumber - 1 {
            nextNewline := RegExMatch(xaml, "\r?\n", &m, pos)
            if (!nextNewline)
                break
            pos := nextNewline + m.Len[0]
        }
        return pos + linePosition - 1
    }

    FindElementBoundaries(xaml, index) {
        ; Find the start of the tag enclosing 'index'
        tagStart := 0
        p := index
        while (p > 0) {
            char := SubStr(xaml, p, 1)
            if (char == "<") {
                nextChar := SubStr(xaml, p + 1, 1)
                if (nextChar != "!" && nextChar != "/") {
                    tagStart := p
                    break
                }
            }
            p--
        }
        if (!tagStart)
            return ""

        ; Extract tag name
        subXaml := SubStr(xaml, tagStart)
        if (!RegExMatch(subXaml, "^<([\w:]+)", &m))
            return ""
        tagName := m[1]

        ; Check if it's self-closing before any nested tag of same name
        firstGt := InStr(xaml, ">", , tagStart)
        if (firstGt) {
            sub := SubStr(xaml, tagStart, firstGt - tagStart + 1)
            if (RegExMatch(sub, "/\s*>$")) {
                return { start: tagStart, end: firstGt, tag: tagName }
            }
        }

        ; Not self-closing, scan for matching </tagName>
        depth := 1
        pos := tagStart + 1
        len := StrLen(xaml)
        while (pos <= len) {
            char := SubStr(xaml, pos, 1)
            if (char == "<") {
                subAtPos := SubStr(xaml, pos)
                if (SubStr(xaml, pos + 1, 1) == "/") {
                    ; Closing tag?
                    if (RegExMatch(subAtPos, "^</" tagName "\s*>", &m)) {
                        depth--
                        if (depth == 0) {
                            return { start: tagStart, end: pos + m.Len[0] - 1, tag: tagName }
                        }
                        pos += m.Len[0]
                        continue
                    }
                } else {
                    ; Opening tag?
                    if (RegExMatch(subAtPos, "^<" tagName "\b", &m)) {
                        depth++
                        pos += m.Len[0]
                        continue
                    }
                }
            }
            pos++
        }
        return ""
    }

    GetPropertyCandidates(errorMsg) {
        firstLine := StrSplit(errorMsg, "`n")[1]
        candidates := []
        pos := 1
        while (RegExMatch(firstLine, "[" . Chr(39) . Chr(34) . "]([\w\.:]+)[" . Chr(39) . Chr(34) . "]", &m, pos)) {
            val := m[1]
            candidates.Push(val)
            if (InStr(val, ".")) {
                parts := StrSplit(val, ".")
                if (parts.Length >= 2) {
                    candidates.Push(parts[parts.Length - 1] . "." . parts[parts.Length])
                }
                candidates.Push(parts[parts.Length])
            }
            pos := m.Pos[0] + m.Len[0]
        }
        return candidates
    }

    SkipPropertyAndRetry(errorMsg, lineNum, colNum) {
        if (lineNum <= 0 || colNum <= 0) {
            MsgBox("Could not locate the exact error position to skip the property.", "Skip Failed", "Iconx")
            return false
        }

        charIndex := this.GetCharIndex(this.xaml, lineNum, colNum)
        if (charIndex <= 0) {
            MsgBox("Error position out of bounds.", "Skip Failed", "Iconx")
            return false
        }

        elem := this.FindElementBoundaries(this.xaml, charIndex)
        if (!elem) {
            MsgBox("Could not find the element at the error line.", "Skip Failed", "Iconx")
            return false
        }

        openingTagEnd := InStr(this.xaml, ">", , elem.start)
        if (!openingTagEnd || openingTagEnd > elem.end) {
            MsgBox("Malformed element opening tag.", "Skip Failed", "Iconx")
            return false
        }
        openingTag := SubStr(this.xaml, elem.start, openingTagEnd - elem.start + 1)

        candidates := this.GetPropertyCandidates(errorMsg)

        removed := false
        candidateName := ""
        for candidate in candidates {
            ; Match attribute: candidate="..." or candidate='...'
            pat := "i)\b([\w:]*?" . candidate . ")\s*=\s*(?:" . Chr(34) . "[^" . Chr(34) . "]*" . Chr(34) . "|'[^']*')"
            if (RegExMatch(openingTag, pat)) {
                openingTag := RegExReplace(openingTag, pat, "")
                removed := true
                candidateName := candidate
                break
            }
        }

        if (!removed) {
            MsgBox("Could not automatically identify the property to skip from error: " errorMsg, "Skip Failed", "Iconx")
            return false
        }

        this.xaml := SubStr(this.xaml, 1, elem.start - 1) . openingTag . SubStr(this.xaml, openingTagEnd + 1)

        ToolTip("Skipped property: " candidateName)
        SetTimer(() => ToolTip(), -3000)

        SetTimer(() => this.Show(), -10)
        return true
    }

    SkipElementAndRetry(errorMsg, lineNum, colNum) {
        if (lineNum <= 0 || colNum <= 0) {
            MsgBox("Could not locate the exact error position to skip the element.", "Skip Failed", "Iconx")
            return false
        }

        charIndex := this.GetCharIndex(this.xaml, lineNum, colNum)
        if (charIndex <= 0) {
            MsgBox("Error position out of bounds.", "Skip Failed", "Iconx")
            return false
        }

        elem := this.FindElementBoundaries(this.xaml, charIndex)
        if (!elem) {
            MsgBox("Could not find the element to skip at the error line.", "Skip Failed", "Iconx")
            return false
        }

        this.xaml := SubStr(this.xaml, 1, elem.start - 1) . SubStr(this.xaml, elem.end + 1)

        ToolTip("Skipped element: <" elem.tag ">")
        SetTimer(() => ToolTip(), -3000)

        SetTimer(() => this.Show(), -10)
        return true
    }

    static RestoreWebView2Dlls() {
        if (!IsSet(XAML_ENABLE_WEBVIEW) || !XAML_ENABLE_WEBVIEW)
            return false
        libDir := ""
        SplitPath(A_LineFile, , &libDir)
        wvDir := RmtPaths.Join(libDir, "dep\WebView2")

        if (FileExist(RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Core.dll")) &&
            FileExist(RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Wpf.dll")) &&
            FileExist(RmtPaths.Join(wvDir, "WebView2Loader.dll"))) {
            return false
        }

        loaderArch := (A_PtrSize == 8) ? "x64" : "x86"
        targetDlls := [
            RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Core.dll"),
            RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Wpf.dll"),
            RmtPaths.Join(wvDir, "WebView2Loader.dll")
        ]

        tmpDir := RmtPaths.App("Cache\AhkWpf\nuget_Microsoft_Web_WebView2")
        extractCmds := "Copy-Item '" RmtPaths.Join(tmpDir, "lib\net45\Microsoft.Web.WebView2.Core.dll") "' '" RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Core.dll") "' -Force; "
            . "Copy-Item '" RmtPaths.Join(tmpDir, "lib\net45\Microsoft.Web.WebView2.Wpf.dll") "' '" RmtPaths.Join(wvDir, "Microsoft.Web.WebView2.Wpf.dll") "' -Force; "
            . "Copy-Item '" RmtPaths.Join(tmpDir, "build\native\" loaderArch "\WebView2Loader.dll") "' '" RmtPaths.Join(wvDir, "WebView2Loader.dll") "' -Force"

        if XAMLHost.Downloader("Microsoft.Web.WebView2", "1.0.1722.45", "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/1.0.1722.45", wvDir, targetDlls, extractCmds) {
            try FileDelete(RmtPaths.Join(libDir, "dep\ahk-xaml-webview.dll"))
            try FileDelete(RmtPaths.App("Cache\AhkWpf\ahk-xaml-webview.dll"))
            return true
        }
        return false
    }

    ; Auto-download AvalonEdit from NuGet if not present in lib/dep/AvalonEdit/
    static RestoreAvalonEditDlls() {
        if (!IsSet(XAML_ENABLE_AVALONEDIT) || !XAML_ENABLE_AVALONEDIT)
            return false
        libDir := ""
        SplitPath(A_LineFile, , &libDir)
        aeDir := RmtPaths.Join(libDir, "dep\AvalonEdit")
        aeDll := RmtPaths.Join(aeDir, "ICSharpCode.AvalonEdit.dll")
        if FileExist(aeDll)
            return false

        tmpDir := RmtPaths.App("Cache\AhkWpf\nuget_AvalonEdit")
        extractCmds := "Copy-Item '" RmtPaths.Join(tmpDir, "lib\net462\ICSharpCode.AvalonEdit.dll") "' '" aeDll "' -Force"

        if XAMLHost.Downloader("AvalonEdit", "6.3.0.90", "https://www.nuget.org/api/v2/package/AvalonEdit/6.3.0.90", aeDir, [aeDll], extractCmds) {
            try FileDelete(RmtPaths.Join(libDir, "dep\ahk-xaml*.dll"))
            try FileDelete(RmtPaths.App("Cache\AhkWpf\ahk-xaml*.dll"))
            return true
        }
        return false
    }

    ; Auto-download DocumentFormat.OpenXml from NuGet if not present in lib/dep/OpenXml/
    static RestoreDocumentDlls() {
        if (!IsSet(XAML_ENABLE_DOCUMENT) || !XAML_ENABLE_DOCUMENT)
            return false
        libDir := ""
        SplitPath(A_LineFile, , &libDir)
        oxDir := RmtPaths.Join(libDir, "dep\OpenXml")
        oxDll := RmtPaths.Join(oxDir, "DocumentFormat.OpenXml.dll")
        if FileExist(oxDll)
            return false

        tmpDir := RmtPaths.App("Cache\AhkWpf\nuget_DocumentFormat_OpenXml")
        extractCmds := "Copy-Item '" RmtPaths.Join(tmpDir, "lib\net46\DocumentFormat.OpenXml.dll") "' '" oxDll "' -Force"

        if XAMLHost.Downloader("DocumentFormat.OpenXml", "2.20.0", "https://www.nuget.org/api/v2/package/DocumentFormat.OpenXml/2.20.0", oxDir, [oxDll], extractCmds) {
            try FileDelete(RmtPaths.Join(libDir, "dep\ahk-xaml*.dll"))
            try FileDelete(RmtPaths.App("Cache\AhkWpf\ahk-xaml*.dll"))
            return true
        }
        return false
    }

    ; Shared non-blocking rich GUI downloader helper
    static Downloader(packageName, version, url, installDir, targetDlls, extractCommands) {
        ; Create modern dark GUI
        pg := Gui("+AlwaysOnTop -MinimizeBox -SysMenu +ToolWindow", "AHK-XAML — Bootstrap Downloader")
        pg.SetFont("s10 bold", "Segoe UI")
        pg.BackColor := "0x11111b"

        pg.Add("Text", "x15 y12 w270 c89B4FA", "📦 Restoring Dependency")
        pg.SetFont("s9 norm", "Segoe UI")
        statusText := pg.Add("Text", "x15 y35 w270 h18 cCDD6F4", "Downloading " packageName " " version "...")
        progressBar := pg.Add("Progress", "x15 y58 w270 h6 c89B4FA Background313244 -Smooth +0x8", 50)
        pg.Show("w300 h78 NoActivate")

        ; Enable continuous marquee style (PBM_SETMARQUEE)
        SendMessage(0x040A, 1, 30, progressBar.Hwnd)

        tmpDir := RmtPaths.App("Cache\AhkWpf\nuget_" StrReplace(packageName, ".", "_"))
        nupkg := RmtPaths.Join(tmpDir, "package.nupkg.zip")

        try {
            if !DirExist(RmtPaths.App("Cache\AhkWpf"))
                DirCreate(RmtPaths.App("Cache\AhkWpf"))
            if DirExist(tmpDir)
                DirDelete(tmpDir, true)
            DirCreate(tmpDir)
        }

        ; Generate PowerShell command
        q := Chr(34)
        psCmd := "powershell.exe -NoProfile -Command " q
            . "try { "
            . "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; "
            . "Invoke-WebRequest -Uri '" url "' -OutFile '" nupkg "' -UserAgent 'Mozilla/5.0'; "
            . "Expand-Archive -Path '" nupkg "' -DestinationPath '" tmpDir "' -Force; "
            . "if (!(Test-Path '" installDir "')) { New-Item -ItemType Directory -Force -Path '" installDir "' | Out-Null }; "
            . extractCommands "; "
            . "} catch { $_.Exception.Message | Out-File '" RmtPaths.Join(tmpDir, "err.txt") "' }"
            . q

        success := false
        try {
            ; Run background process
            Run(psCmd, "", "Hide", &pid)

            ; Wait and animate
            dots := ""
            loopCount := 0
            while ProcessExist(pid) {
                loopCount++
                if (Mod(loopCount, 15) == 0) {
                    dots .= "."
                    if (StrLen(dots) > 3)
                        dots := ""
                    statusText.Value := "Downloading and extracting " dots
                }
                Sleep(50)
            }

            ; Inspect completion results
            if FileExist(RmtPaths.Join(tmpDir, "err.txt")) {
                errContent := FileRead(RmtPaths.Join(tmpDir, "err.txt"))
                throw Error(errContent)
            }

            ; Check that all target DLLs now exist
            for dll in targetDlls {
                if !FileExist(dll)
                    throw Error("Failed to extract: " dll)
            }

            success := true
            statusText.Value := "✓ Installed successfully!"
            progressBar.Opt("cA6E3A1") ; premium success green
            progressBar.Value := 100
            Sleep(800)
        } catch as e {
            success := false
            statusText.Value := "✗ Failed!"
            progressBar.Opt("cF38BA8") ; premium error red
            progressBar.Value := 100

            ; Show standard error dialog or tooltip
            MsgBox("Failed to restore " packageName " " version ":`n`n" e.Message, "Bootstrap Restore Error", "Iconx AlwaysOnTop")
        }

        pg.Destroy()
        try DirDelete(tmpDir, true)
        return success
    }

    static InitializeInProcess(dllPath) {
        if (XAMLHost.CLR_Started)
            return XAMLHost.CLR_BridgeClass

        CLSID := Buffer(16), IID := Buffer(16)
        DllCall("ole32\CLSIDFromString", "WStr", "{CB2F6723-AB3A-11D2-9C40-00C04FA30A3E}", "Ptr", CLSID)
        DllCall("ole32\CLSIDFromString", "WStr", "{CB2F6722-AB3A-11D2-9C40-00C04FA30A3E}", "Ptr", IID)

        hr := DllCall("mscoree\CorBindToRuntimeEx"
            , "WStr", "v4.0.30319"
            , "Ptr", 0
            , "UInt", 0
            , "Ptr", CLSID, "Ptr", IID
            , "Ptr*", &pHost := 0, "Int")
        if (hr < 0)
            throw Error("CorBindToRuntimeEx failed: " Format("0x{:08X}", hr))

        ComCall(10, pHost, "Int")   ; ICorRuntimeHost::Start
        ComCall(13, pHost, "Ptr*", &pDomain := 0, "Int")  ; GetDefaultDomain

        XAMLHost.CLR_AppDomain := ComValue(9, pDomain)

        domType := XAMLHost.CLR_AppDomain.GetType()
        mscorlib := domType.Assembly
        asmType := mscorlib.GetType_2("System.Reflection.Assembly")
        static nullObj := ComValue(13, 0)

        ; Pre-load all dependency DLLs in the directory first to ensure type loader references resolve successfully
        SplitPath(dllPath, &dllName, &dllDir)
        Loop Files, RmtPaths.Join(dllDir, "*.dll") {
            if (A_LoopFileName == dllName)
                continue
            try {
                depFileObj := FileOpen(A_LoopFileFullPath, "r")
                depSize := depFileObj.Length
                depBuf := Buffer(depSize)
                depFileObj.Pos := 0
                depFileObj.RawRead(depBuf, depSize)
                depFileObj.Close()

                depBytes := ComObjArray(0x11, depSize)
                depPvData := 0
                DllCall("oleaut32\SafeArrayAccessData", "Ptr", ComObjValue(depBytes), "Ptr*", &depPvData)
                DllCall("ntdll\RtlMoveMemory", "Ptr", depPvData, "Ptr", depBuf.Ptr, "Ptr", depSize)
                DllCall("oleaut32\SafeArrayUnaccessData", "Ptr", ComObjValue(depBytes))

                depLoadArgs := ComObjArray(0xC, 1)
                depLoadArgs[0] := depBytes
                asmType.InvokeMember_3("Load", 0x158, nullObj, nullObj, depLoadArgs)
            }
        }

        fileObj := FileOpen(dllPath, "r")
        fileSize := fileObj.Length
        rawBuf := Buffer(fileSize)
        fileObj.Pos := 0
        fileObj.RawRead(rawBuf, fileSize)
        fileObj.Close()

        bytes := ComObjArray(0x11, fileSize)
        pvData := 0
        DllCall("oleaut32\SafeArrayAccessData", "Ptr", ComObjValue(bytes), "Ptr*", &pvData)
        DllCall("ntdll\RtlMoveMemory", "Ptr", pvData, "Ptr", rawBuf.Ptr, "Ptr", fileSize)
        DllCall("oleaut32\SafeArrayUnaccessData", "Ptr", ComObjValue(bytes))

        loadArgs := ComObjArray(0xC, 1)
        loadArgs[0] := bytes
        bridgeAsm := asmType.InvokeMember_3("Load", 0x158, nullObj, nullObj, loadArgs)

        XAMLHost.CLR_BridgeAssembly := bridgeAsm
        try bridgeAsm.CreateInstance("AhkInProcessBootstrapper") ; Hook AssemblyResolve event
        XAMLHost.CLR_BridgeClass := bridgeAsm.CreateInstance("AhkWpfEngine")
        XAMLHost.CLR_Started := true

        return XAMLHost.CLR_BridgeClass
    }

    static DockWindow(childHwnd, parentHwnd, x := 0, y := 0, width := 0, height := 0) {
        ; 1. Set the parent relationship
        DllCall("user32\SetParent", "Ptr", childHwnd, "Ptr", parentHwnd, "Ptr")

        ; 2. Modify window styles: clear WS_POPUP, WS_CAPTION, WS_THICKFRAME
        ; and set WS_CHILD, WS_VISIBLE, WS_CLIPSIBLINGS
        GWL_STYLE := -16
        WS_POPUP := 0x80000000
        WS_CHILD := 0x40000000
        WS_VISIBLE := 0x10000000
        WS_CLIPSIBLINGS := 0x04000000
        WS_CAPTION := 0x00C00000
        WS_THICKFRAME := 0x00040000

        styles := DllCall("user32\GetWindowLongW", "Ptr", childHwnd, "Int", GWL_STYLE, "Int")
        styles := (styles & ~WS_POPUP & ~WS_CAPTION & ~WS_THICKFRAME) | WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS
        DllCall("user32\SetWindowLongW", "Ptr", childHwnd, "Int", GWL_STYLE, "Ptr", styles, "Ptr")

        ; 3. Resize and position child window
        if (width > 0 && height > 0) {
            DllCall("user32\MoveWindow", "Ptr", childHwnd, "Int", x, "Int", y, "Int", width, "Int", height, "Int", 1, "Int")
        }
    }
}

XAML_TEMPLATE := '
(
    <Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
            xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
            xmlns:sys="clr-namespace:System;assembly=mscorlib"
            xmlns:primitives="clr-namespace:System.Windows.Controls.Primitives;assembly=PresentationFramework"
            Width="%Width%" Height="%Height%"
            ResizeMode="%ResizeMode%"
            WindowStyle="None" AllowsTransparency="False" Background="Transparent"
            WindowStartupLocation="CenterScreen"
            TextElement.Foreground="{DynamicResource TextMain}" TextElement.FontSize="%FontSize%" TextElement.FontWeight="Normal"
            TextOptions.TextFormattingMode="Display" TextOptions.TextRenderingMode="ClearType"
            RenderOptions.ClearTypeHint="Enabled" UseLayoutRounding="True"
            SnapsToDevicePixels="True">
        
        <WindowChrome.WindowChrome>
            <WindowChrome GlassFrameThickness="0" ResizeBorderThickness="4" CaptionHeight="%CaptionHeight%" CornerRadius="{DynamicResource WindowRadius}" UseAeroCaptionButtons="False" />
        </WindowChrome.WindowChrome>
    
        <Window.Resources>
            <sys:Double x:Key="TitleBarHeight">%CaptionHeight%</sys:Double>
            <SolidColorBrush x:Key="BgColor" Color="#F0F0F0" />
            <SolidColorBrush x:Key="TitleBarColor" Color="#D8DDE5" />
            <SolidColorBrush x:Key="TitleBarForeground" Color="#1A1A1A" />
            <SolidColorBrush x:Key="TextMain" Color="#1A1A1A" />
            <SolidColorBrush x:Key="TextSub" Color="#666666" />
            <SolidColorBrush x:Key="SidebarColor" Color="#252526" />
            <SolidColorBrush x:Key="ControlBg" Color="#F0F0F0" />
            <SolidColorBrush x:Key="ControlBorder" Color="#CCCCCC" />
            <SolidColorBrush x:Key="GraphLine" Color="#FF333333" />
            <SolidColorBrush x:Key="GraphConn" Color="#FFFFFFFF" />
            <SolidColorBrush x:Key="GraphConnSel" Color="#FF0078D7" />
            <SolidColorBrush x:Key="InputBg" Color="#FFFFFF" />
            <SolidColorBrush x:Key="InputStroke" Color="#CCCCCC" />
            <SolidColorBrush x:Key="InputText" Color="#1A1A1A" />
            <SolidColorBrush x:Key="EditBg" Color="#FFFFFF" />
            <SolidColorBrush x:Key="EditStroke" Color="#CCCCCC" />
            <SolidColorBrush x:Key="EditText" Color="#1A1A1A" />
            <SolidColorBrush x:Key="EditHoverBg" Color="#E3F2FD" />
            <SolidColorBrush x:Key="EditHoverStroke" Color="#0078D7" />
            <SolidColorBrush x:Key="ActionBg" Color="#0078D7" />
            <SolidColorBrush x:Key="ActionStroke" Color="#0078D7" />
            <SolidColorBrush x:Key="ActionText" Color="#FFFFFF" />
            <SolidColorBrush x:Key="ActionHoverBg" Color="#106EBE" />
            <SolidColorBrush x:Key="ActionHoverStroke" Color="#106EBE" />
            <SolidColorBrush x:Key="ProgressBar" Color="#0078D7" />
            <SolidColorBrush x:Key="Accent" Color="#0078D7" />
            <CornerRadius x:Key="CloseBtnRadius">0,8,0,0</CornerRadius>
            <CornerRadius x:Key="WindowRadius">12</CornerRadius>
            <Thickness x:Key="WindowBorderThickness">0</Thickness>
            <SolidColorBrush x:Key="WindowBorderBrush" Color="#FF999999" />
            <sys:Double x:Key="TitleBarGradientOpacity">0</sys:Double>
            %resources%
        </Window.Resources>
    
        %app%
    </Window>
)'

; We no longer inject the massive xaml.components.xaml styles into every single window's XAML string.
; Instead, they are parsed exactly once in the background .NET daemon on startup and loaded into application-level resources,
; yielding a ~98% reduction in parsed XAML size per window and near-instant window creation/tear-off.
