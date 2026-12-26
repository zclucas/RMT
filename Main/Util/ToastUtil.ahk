#Requires AutoHotkey v2.0

; ============================================================
; 通用右下角提示窗口（Toast）
; 基于 AHK-XAML，在屏幕右下角显示一段信息，停留后向右移动并渐隐消失。
;
; 用法：
;   Toast.Show("已复制")              ; info 类型，默认停留 1.5 秒
;   Toast.Show("已复制", "success")   ; 指定类别（success / info / warning / error）
;   Toast.Show("已复制", "success", 2000) ; 指定类别 + 停留 2 秒
;   Toast.Show("已复制", 2000)        ; 兼容旧用法：纯数字视为 holdMs
;
;   Toast.Success("操作成功")         ; 绿色成功提示
;   Toast.Info("提示信息")            ; 蓝色信息提示（默认）
;   Toast.Info("提示信息", 0, false)  ; 静音信息提示
;   Toast.Warning("请注意")           ; 黄色警告提示
;   Toast.Error("发生错误")           ; 红色错误提示
;
;   Toast.HoldMs := 2000              ; 修改默认停留时长（毫秒）
; ============================================================
class Toast {
    static HoldMs := 1500    ; 默认停留时长（毫秒）
    static _inst := ""       ; 当前活动实例
    static _pending := ""    ; 延后开窗任务（避免 XAML Click 回调里同步 CREATE_WINDOW）

    ; ── 分类快捷方法 ──────────────────────────────────────────
    static Show(msg, typeOrHold := "", holdMs := 0) {
        ; 兼容：Toast.Show(msg) / Toast.Show(msg, "success") / Toast.Show(msg, 2000) / Toast.Show(msg, "error", 2000)
        if (IsNumber(typeOrHold)) {
            Toast._ShowTyped(msg, "info", Integer(typeOrHold))
            return
        }
        type := (typeOrHold == "") ? "info" : String(typeOrHold)
        Toast._ShowTyped(msg, type, holdMs)
    }
    static Success(msg, holdMs := 0) {
        Toast._ShowTyped(msg, "success", holdMs)
    }
    static Info(msg, holdMs := 0, playSound := true) {
        Toast._ShowTyped(msg, "info", holdMs, playSound)
    }
    static Warning(msg, holdMs := 0) {
        Toast._ShowTyped(msg, "warning", holdMs)
    }
    static Error(msg, holdMs := 0) {
        Toast._ShowTyped(msg, "error", holdMs)
    }

    static ShowPrompt(msg, holdMs, monitor, onShow) {
        Toast._ShowTyped(msg, "info", holdMs, onShow, monitor)
    }

    ; Repeated progress updates refresh one toast instead of reopening the window.
    static Progress(msg) {
        Toast._ShowTyped(msg, "progress", 3000)
    }

    ; ── 内部统一入口 ─────────────────────────────────────────
    static _ShowTyped(msg, type := "info", holdMs := 0, playSound := true, monitor := 0, notice := 0) {
        msg := Trim(String(msg))
        if (msg == "")
            return
        if (type != "progress" && !notice)
            RmtNotifications.Add(msg, type)
        ; 不能在 XAML Click/SendMessage 回调里同步 CREATE_WINDOW：会嵌套死锁，
        ; _SendToEngine 超时后 KillDaemon，表现为点按钮闪退。
        job := { retries: 0, queuedAt: A_TickCount, msg: msg, type: type, holdMs: holdMs, playSound: playSound, monitor: monitor, notice: notice }
        Toast._pending := job
        SetTimer(ObjBindMethod(Toast, "_FlushPending", job), -1)
    }

    static _FlushPending(job) {
        if (Toast._pending != job)
            return
        ; 预加载正在等待界面更新时，不插入同步的建窗探测。
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin.HasOwnProp("_preloadBusy")
            && MyMainWin._preloadBusy && A_TickCount - job.queuedAt < 2000) {
            SetTimer(ObjBindMethod(Toast, "_FlushPending", job), -100)
            return
        }
        Toast._pending := ""
        if (job.type == "progress" && IsObject(Toast._inst) && Toast._inst.type == "progress"
            && !Toast._inst.closed && IsObject(Toast._inst.ui)) {
            Toast._inst.msg := job.msg
            Toast._inst.ui.Update("ToastText", "Text", "ℹ " job.msg)
            Toast._inst.ui.Update("Window", "Opacity", "1")
            Toast._inst.phase := "hold"
            Toast._inst.phaseTick := A_TickCount
            return
        }
        ; 关闭仍在显示的旧提示，避免叠加
        if (IsObject(Toast._inst)) {
            try Toast._inst.Close()
            Toast._inst := ""
        }
        inst := Toast.Instance(job.msg, job.type, job.holdMs > 0 ? job.holdMs : Toast.HoldMs, job.playSound, job.monitor, job.notice)
        Toast._inst := inst
        try inst.Start()
        catch as e {
            if (Toast._inst != inst)
                return
            Toast._inst := ""
            if (e.What != "XAMLHost.EnsureDaemonHealthy")
                throw e
            if (IsObject(Toast._pending))
                return
            if (++job.retries > 2) {
                RMTLogUi("气泡", e.Message, RMT_LV_WARN)
                return
            }
            Toast._pending := job
            SetTimer(ObjBindMethod(Toast, "_FlushPending", job), -250 * job.retries)
        }
    }

    ; ── 单个提示实例 ──────────────────────────────────────────
    class Instance {
        ui := ""
        msg := ""
        type := "info"       ; success / info / warning / error
        holdMs := 1500
        playSound := true
        phase := ""          ; fadein / hold / fadeout
        phaseTick := 0
        gen := 0
        closed := false
        buildTick := 0
        curLeft := 0.0
        startLeft := 0.0
        lastW := 0
        lastH := 0
        restoreHwnd := 0     ; 提示出现前处于前台的活动窗口，展示后抢回焦点
        ownerHwnd := 0       ; 提示所属的编辑器窗口（定位跟随时使用），展示后不再复用 restoreHwnd
        _tickFn := ""
        fadeInMs := 120
        fadeOutMs := 320
        slideDIP := 48       ; 右移距离（逻辑像素）

        __New(msg, type, holdMs, playSound := true, monitor := 0, notice := 0) {
            this.notice := notice
            this.msg := msg
            this.playSound := playSound
            this.type := (type == "") ? "info" : type
            this.monitor := monitor
            this.holdMs := (monitor || notice) ? Max(1, Integer(holdMs)) : Max(1000, Min(3000, Integer(holdMs)))
        }

        ; 根据 type 返回 [icon前缀, fill, stroke, text] 四元素；语义色跟主题走。
        _TypeStyle() {
            colors := IsObject(MainSoftData.ThemeColors) ? MainSoftData.ThemeColors : Map()
            switch this.type {
            case "success":
                icon := "✔ ", key := "Win_SuccessColor"
            case "warning":
                icon := "⚠ ", key := "Win_WarnColor"
            case "error":
                icon := "✖ ", key := "Win_ErrorColor"
            default:
                return ["ℹ ", AppThemeUtil.GetWheelColor("NormalFill", "#FFF0F7FF")
                    , AppThemeUtil.GetWheelColor("NormalStroke", "#FF90CAF9")
                    , AppThemeUtil.GetWheelColor("NormalText", "#CC1A365D")]
            }

            ; 气泡是独立透明窗口，先在主题浮层底色上混合状态色，避免透出桌面。
            status := AppThemeUtil.ResolveColor(colors, key)
            surface := AppThemeUtil.ResolveColor(colors, "Win_ElevatedBg")
            fill := AppThemeUtil.BlendRgb(surface, status, 0.09)
            stroke := AppThemeUtil.BlendRgb(fill, status, 0.56)
            ; 保留状态色的色相，只在对比度不足时逐步加深或提亮。
            bg := Integer("0x" AppThemeUtil.ArgbToRgb6(fill))
            target := AppThemeUtil._ContrastOn(bg, 0xFFFFFF) >= 4.5 ? "#FFFFFFFF" : "#FF000000"
            loop 21 {
                text := AppThemeUtil.BlendRgb(status, target, (A_Index - 1) / 20)
                if (AppThemeUtil._ContrastOn(bg, Integer("0x" AppThemeUtil.ArgbToRgb6(text))) >= 4.5)
                    break
            }
            return [icon, fill, stroke, text]
        }

        Start() {
            style := this._TypeStyle()
            icon := style[1], fill := style[2], stroke := style[3], text := style[4]
            displayMsg := icon . this.msg

            win := XAML_Generator("Window")
            win.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            win.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
            ; 先放到屏幕外，等尺寸稳定后再定位到右下角
            win.Left(-20000).Top(-20000)
            win.WindowStyle("None").AllowsTransparency("True").Background("{x:Null}")
            win.ShowInTaskbar("False").Topmost("True").ResizeMode("NoResize")
            win.ShowActivated("False").SizeToContent("WidthAndHeight")
            win.WindowStartupLocation("Manual").Opacity(0)

            border := win.Add("Border")
            border.CornerRadius(8).Background(fill).BorderBrush(stroke).BorderThickness(1)
            border.Padding("16,10,16,10").MaxWidth(380)
            if (!this.notice)
                border.IsHitTestVisible("False")

            ; 柔和投影
            eff := border.Add("Border.Effect").Add("DropShadowEffect")
            eff.BlurRadius(10).ShadowDepth(1).Opacity(0.35).SetProp("Color", "#66000000")

            body := border
            if (this.notice) {
                content := border.Add("StackPanel")
                body := content.Add("StackPanel").Name("EventCard").Cursor("Hand").Background("Transparent")
                displayMsg := this.notice.title
            }
            lbl := body.Add("TextBlock").Name("ToastText")
            lbl.Text(displayMsg).TextWrapping("Wrap").Foreground(text)
            lbl.FontFamily("Segoe UI Variable Display, Segoe UI, Microsoft YaHei UI, sans-serif")
            lbl.FontSize(14)
            if (this.notice) {
                lbl.FontWeight("SemiBold").FontSize(16)
                body.Add("TextBlock").Text(this.notice.summary).TextWrapping("Wrap").Foreground(text).Margin("0,6,0,6").FontSize(14)
                body.Add("TextBlock").Text(this.notice.linkText).TextWrapping("Wrap").Foreground(text).TextDecorations("Underline").FontSize(13)
                track := RmtPaths.App("Audio\GalaxyNotice.mp3")
                if (this.notice.music == "galaxy" && FileExist(track))
                    content.Add("MediaElement").Source(RmtPaths.FileUri(track)).Width(0).Height(0)
                        .LoadedBehavior("Play").UnloadedBehavior("Close").Volume("0.12")
                if (this.notice.links.Length) {
                    links := content.Add("Border").BorderThickness("0,1,0,0").BorderBrush(stroke).Margin("0,10,0,0")
                        .Padding("0,8,0,0").Add("WrapPanel")
                    for i, link in this.notice.links
                        links.Add("TextBlock").Name("EventSite" i).Text(link.label).Cursor("Hand").Margin("0,0,20,0")
                            .Foreground(text).TextDecorations("Underline").FontSize(13)
                }
            }

            ; 记录展示前的前台窗口（通常是逻辑树编辑器），展示后抢回焦点
            this.restoreHwnd := DllCall("user32\GetForegroundWindow", "Ptr")
            if (this.restoreHwnd && !DllCall("user32\IsWindow", "Ptr", this.restoreHwnd, "Int"))
                this.restoreHwnd := 0
            ; 定位跟随用：保存编辑器窗口句柄，供 _Position 依据窗口所在屏幕定位（而不是鼠标所在屏幕）
            this.ownerHwnd := this.restoreHwnd
            this._FocusDiag("Toast.Start capture", " restore=" this.restoreHwnd)

            try {
                ; 将提示窗挂到展示前的前台窗口（如逻辑树编辑器）下，作为其 owner。
                ; 这样 WPF 用 ShowActivated=False 显示时不抢前台，关闭时桥接层也会把焦点还给 owner，
                ; 彻底避免每次粘贴时主界面短暂盖过编辑器造成闪烁。
                this.ui := XAMLHost(win.ToString(), "", this.monitor ? 0 : this.restoreHwnd)
                this.ui.disposeOnClose := true
                this.ui.skipFontScale := true
                if (this.notice) {
                    this.ui.OnEvent("EventCard", "MouseLeftButtonUp", ObjBindMethod(this, "_OpenEvent", this.notice))
                    for i, link in this.notice.links
                        this.ui.OnEvent("EventSite" i, "MouseLeftButtonUp", ObjBindMethod(this, "_OpenEvent", link))
                }
                this.ui.Show()
            } catch as e {
                if (e.What == "XAMLHost.EnsureDaemonHealthy") {
                    ; 健康检查在 CREATE_WINDOW 前失败，没有 Closed 事件负责注销。
                    XAMLHost._instances.Delete(this.ui.id)
                    this.closed := true
                    throw e
                }
                RMTLogUi("气泡", e.Message "`n" e.Stack, RMT_LV_ERROR)
                this.ui := ""
                this.closed := true
                return
            }

            this._FocusDiag("Toast.Start after Show")

            ; 展示后立刻抢回焦点（若被提示窗抢走），尽量缩短主界面盖过编辑器的时间，减少闪烁
            this._RestoreFocus()
            this._FocusDiag("Toast.Start after RestoreFocus")

            this.buildTick := A_TickCount
            this.gen += 1
            SetTimer(ObjBindMethod(this, "_WaitHwnd", this.gen), -20)
        }

        ; 异步轮询 WPF 窗口句柄，就绪后定位并开始动画
        _WaitHwnd(gen) {
            if (gen != this.gen || this.closed)
                return
            if (!IsObject(this.ui))
                return
            ; 超时保护：引擎异常时静默清理
            if (A_TickCount - this.buildTick > 5000) {
                this.Close()
                return
            }
            if (!this.ui.wpfHwnd) {
                SetTimer(ObjBindMethod(this, "_WaitHwnd", gen), -20)
                return
            }
            this._FocusDiag("WaitHwnd wpfHwnd=" this.ui.wpfHwnd)
            ; 防止抢焦点 / 出现在 Alt-Tab 列表
            try {
                WinSetExStyle("+0x08000000", "ahk_id " this.ui.wpfHwnd) ; WS_EX_NOACTIVATE
                WinSetExStyle("+0x00000080", "ahk_id " this.ui.wpfHwnd) ; WS_EX_TOOLWINDOW
            }
            ; 兜底：若提示窗稍后才异步抢走焦点，再把焦点还给之前的前台窗口（如逻辑树编辑器）
            this._RestoreFocus()
            this._Position()
            if (IsObject(this.playSound))
                this.playSound.Call()
            else if (this.playSound)
                DllCall("user32\MessageBeep", "UInt", 0x40)
            this.phase := "fadein"
            this.phaseTick := A_TickCount
            this._tickFn := ObjBindMethod(this, "_Tick")
            SetTimer(this._tickFn, 16)
        }

        _OpenEvent(destination, *) {
            if (!this.closed) {
                SetTimer(ObjBindMethod(this, "Close"), -1)
                RmtEventFeed.Open(destination)
            }
        }

        _Tick() {
            if (this.closed || !IsObject(this.ui) || !this.ui.wpfHwnd)
                return
            now := A_TickCount
            switch this.phase {
            case "fadein":
                ; SizeToContent 尺寸可能晚一帧稳定，尺寸变化时重新定位
                this._Position()
                t := (now - this.phaseTick) / this.fadeInMs
                if (t >= 1) {
                    this._SetOpacity(1)
                    this.phase := "hold"
                    this.phaseTick := now
                } else {
                    this._SetOpacity(t * t * (3 - 2 * t)) ; smoothstep 缓入
                }
            case "hold":
                if (now - this.phaseTick >= this.holdMs) {
                    this.phase := "fadeout"
                    this.phaseTick := now
                    this.startLeft := this.curLeft
                }
            case "fadeout":
                t := (now - this.phaseTick) / this.fadeOutMs
                if (t >= 1) {
                    this.Close()
                    return
                }
                e := t * t * (3 - 2 * t) ; smoothstep 缓动
                this._SetOpacity(1 - e)
                try this.ui.Update("Window", "Left", String(Round(this.startLeft + e * this.slideDIP, 1)))
            }
        }

        ; 前台窗口可短暂为空，或在读取标题前销毁；诊断不能打断提示生命周期。
        _FocusDiag(stage, extra := "") {
            hwnd := DllCall("user32\GetForegroundWindow", "Ptr")
            title := ""
            if (hwnd)
                try title := WinGetTitle("ahk_id " hwnd)
            try XamlUiDiag(stage " active=" hwnd " title=" title extra, "focus")
        }

        ; 抢回提示窗可能抢走的前台焦点。仅当焦点确实被抢走（当前前台不是原窗口）才激活原窗口，
        ; 避免每次粘贴都强制激活原窗口造成界面闪烁。
        _RestoreFocus() {
            if (!this.restoreHwnd)
                return
            this._FocusDiag("RestoreFocus restore=" this.restoreHwnd)
            try {
                if (DllCall("user32\GetForegroundWindow", "Ptr") != this.restoreHwnd) {
                    ; 用 SetForegroundWindow 直接抢回焦点。WinActivate 内部有约百毫秒的焦点抢占 hack 开销，
                    ; 会造成主界面短暂盖过编辑器（闪烁）。脚本进程本身持有前台时，此调用即时生效。
                    if (!DllCall("SetForegroundWindow", "Ptr", this.restoreHwnd))
                        WinActivate("ahk_id " this.restoreHwnd)
                }
            }
            this.restoreHwnd := 0
        }

        ; 定位到编辑器窗口所在屏幕的工作区右下角（跟随编辑器窗口所在屏幕，而非鼠标所在屏幕）
        _Position() {
            ; 防御：this.ui 可能因 Close()/Show() 失败被置为 ""（String），访问 wpfHwnd 会报错
            if (!IsObject(this.ui) || !this.ui.wpfHwnd)
                return
            monitor := this.monitor
            if (!monitor)
                monitor := this._ReferenceMonitor()
            found := false
            try found := MonitorGetWorkArea(monitor, &targetL, &targetT, &targetR, &targetB)
            if (!found)
                MonitorGetWorkArea(MonitorGetPrimary(), &targetL, &targetT, &targetR, &targetB)

            dpi := this._GetDpiScale((targetL + targetR) // 2, (targetT + targetB) // 2)
            try WinGetPos(, , &ww, &wh, "ahk_id " this.ui.wpfHwnd)
            catch TargetError
                return
            if (ww <= 0 || wh <= 0)
                return
            if (ww == this.lastW && wh == this.lastH)
                return
            this.lastW := ww
            this.lastH := wh
            left := (targetR / dpi) - (ww / dpi) - 16
            top  := (targetB / dpi) - (wh / dpi) - 16
            try this.ui.Update("Window", "Left", String(Round(left, 1)))
            try this.ui.Update("Window", "Top", String(Round(top, 1)))
            this.curLeft := left
        }

        _ReferenceMonitor() {
            ; 优先用 owner 窗口中心点判断所在屏幕；取不到时退回鼠标位置。
            px := 0, py := 0
            hasRef := false
            if (this.ownerHwnd) {
                try {
                    WinGetPos(&ox, &oy, &ow, &oh, "ahk_id " this.ownerHwnd)
                    px := ox + ow // 2
                    py := oy + oh // 2
                    hasRef := true
                } catch as e {
                    try RMTLogDiag("气泡", "读取 owner 窗口位置失败: " e.Message)
                    hasRef := false
                }
            }
            if (!hasRef)
                MouseGetPos(&px, &py)

            loop MonitorGetCount() {
                MonitorGet(A_Index, &mL, &mT, &mR, &mB)
                if (px >= mL && px < mR && py >= mT && py < mB)
                    return A_Index
            }
            return MonitorGetPrimary()
        }

        _GetDpiScale(x, y) {
            pt := Buffer(8, 0)
            NumPut("Int", x, pt, 0)
            NumPut("Int", y, pt, 4)
            ; POINT 按值传递，x86/x64 均为 8 字节，不能传缓冲区指针。
            hMon := DllCall("user32\MonitorFromPoint", "Int64", NumGet(pt, 0, "Int64"), "UInt", 2, "Ptr")
            return XAMLHost.MonitorDpi(hMon) / 96.0
        }

        _SetOpacity(o) {
            o := Max(0.0, Min(1.0, o))
            try this.ui.Update("Window", "Opacity", String(Round(o, 3)))
        }

        Close() {
            if (this.closed)
                return
            this.closed := true
            this.gen += 1
            if (this._tickFn) {
                SetTimer(this._tickFn, 0)
                this._tickFn := ""
            }
            if (IsObject(this.ui)) {
                try this.ui.Update("Window", "Close", "")
            }
            this.ui := ""
            if (Toast._inst == this)
                Toast._inst := ""
        }
    }
}
