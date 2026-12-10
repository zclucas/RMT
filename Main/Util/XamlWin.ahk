#Requires AutoHotkey v2.0
#Include XamlText.ahk

; =============================================================================
; XamlWin — 所有 XAML 子窗统一开窗：先入队主题/内容，再 Show
;
; 主题、内容和首帧绘制完成后才显示窗口：
;   1. Show 前 ApplyXamlTheme + 填表，Update 进 _updateQueue
;   2. Show 将排队的最终主题色写进 XAML，首帧即使用当前配色
;   3. LoadedHwnd 一次刷入其余更新、字号和回调内容，然后通知引擎初始化完成
;   4. 引擎等 WPF 绘制完成后揭示窗口；OnWindowLoad 不再重复 ApplyXamlTheme
;
; 用法：
;   建好 ui、绑事件后：
;     XamlWin.Open(this.ui, () => this.Init(cmd), this.OwnerHwnd)
;   OnWindowLoad 里只写：
;     XamlWin.OnLoadTheme(this.ui)
; =============================================================================

class XamlWin {
    static _getWindowLong := A_PtrSize == 8 ? "user32\GetWindowLongPtrW" : "user32\GetWindowLongW"
    static _setWindowLong := A_PtrSize == 8 ? "user32\SetWindowLongPtrW" : "user32\SetWindowLongW"

    ; Small business dialogs share the same chrome and theme.
    static Create(title, content, width, height, fluidContent := false) {
        bodyFont := fluidContent ? XAMLHost.VisualFontSizeDeclared() : XAMLHost.FontSize()
        baseTitleHeight := XAMLHost.GetTitleBarHeight()
        main := XAML_Generator("Grid").Name("RmtDialogRoot").Background("{DynamicResource BgColor}")
            .TextElement_FontFamily(MainSoftData.FontType).TextElement_FontSize(bodyFont)
        main.Rows(baseTitleHeight, "*")
        chrome := XAMLHost.AddTitleBar(main, title, baseTitleHeight, "BtnClosePanel", "DialogTitle")
        if (fluidContent) {
            try chrome.Title.FontSize(XAMLHost.VisualFontSizeDeclared(2))
        }
        body := main.Add("Border").Grid_Row(1)
        body._Children.Push(content)
        content._Parent := body
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", baseTitleHeight)
        ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()))
        safeTitle := StrReplace(StrReplace(StrReplace(title, "&", "&amp;"), '"', "&quot;"), "<", "&lt;")
        ; 窗口尺寸按设计 DIP 发出；界面缩放只改字号和控件，不再按主窗口放大整窗。
        heightAttr := height == "Auto" ? 'SizeToContent="Height"' : 'Height="' Round(height) '"'
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', 'Title="' safeTitle '" ShowInTaskbar="False" Width="' Round(width) '" ' heightAttr)
        ; 窗口四角在标题行之外，用标题栏色填充；否则圆角处会露出默认底色。
        winEnd := InStr(ui.xaml, ">")
        if (winEnd) {
            head := SubStr(ui.xaml, 1, winEnd)
            head := StrReplace(head, 'Background="Transparent"', 'Background="{DynamicResource TitleBarColor}"')
            ui.xaml := head SubStr(ui.xaml, winEnd + 1)
        }
        resources := fluidContent ? '<Boolean xmlns="clr-namespace:System;assembly=mscorlib" x:Key="RmtFluidDialogLayout">True</Boolean>' : ""
        ui.xaml := StrReplace(ui.xaml, "%resources%", resources)
        ui.OnEvent("BtnClosePanel", "Click", (*) => ui.Update("Window", "Close", ""))
        ui.OnEvent("Window", "LoadedHwnd", (*) => XamlWin.OnLoadTheme(ui))
        return ui
    }

    static Owner(obj) {
        if (!IsObject(obj))
            return ""
        if (obj.HasProp("OwnerHwnd") && obj.OwnerHwnd != "")
            return obj.OwnerHwnd
        if (obj.HasProp("ParentHwnd") && obj.ParentHwnd != "")
            return obj.ParentHwnd
        return ""
    }

    ; XAML 回调由定时器分发。编辑器重用时，旧窗的回调不能操作新窗。
    static BindCurrent(editor, method, boundArgs*) {
        ui := editor.HasProp("ui") ? editor.ui : ""
        callback := ObjBindMethod(editor, method, boundArgs*)
        return (args*) => (IsObject(ui) && editor.HasProp("ui") && editor.ui == ui)
            ? ui._RunDiagnosticCallback(callback, args*) : ""
    }

    ; 弹窗该挂哪个窗口当属主：当前用户正在用的那一层（搜索 Pro / 宏编辑 / 主窗口）。
    ; XAML 窗口在引擎进程里，不能只认本进程，否则会退回主窗口。
    ; 属主一旦是主窗口，系统显示弹窗时会把主窗口和它直接拥有的宏编辑一起抬上来，
    ; 更深一层（搜索 Pro）就被压到主窗口下面。
    static ActiveOwner() {
        fg := 0
        try fg := DllCall("user32\GetForegroundWindow", "Ptr")
        if (XamlWin._IsStackWindow(fg))
            return fg
        for hwnd in XamlWin.AppZOrder() {
            ex := 0
            try ex := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -20, "Ptr")
            if (ex & 0x8)   ; WS_EX_TOPMOST：悬浮面板，不当普通弹窗的属主
                continue
            return hwnd
        }
        try {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui) && MyMainWin.ui.wpfHwnd)
                return MyMainWin.ui.wpfHwnd
        }
        return 0
    }

    ; 调用方传了更底层的属主（常见是主窗口）时，改挂当前最上面的业务窗口。
    ; 这样禁用属主、关闭后激活属主，都回到用户正在编辑的那一层。
    static ModalOwner(requested := 0) {
        if (Type(requested) = "String") {
            if (requested = "" || requested = "0" || !IsInteger(requested))
                requested := 0
            else
                requested := Integer(requested)
        }
        top := XamlWin.ActiveOwner()
        if (!requested || !DllCall("user32\IsWindow", "Ptr", requested, "Int"))
            return top ? top : 0
        ; 调用方给的属主已经在更底层（例如主窗口），弹窗仍挂到当前最上面的编辑窗
        if (top && requested != top && XamlWin._IsAbove(top, requested))
            return top
        return requested
    }

    static _IsAbove(above, below) {
        if (!above || !below || above = below)
            return false
        hwnd := DllCall("user32\GetTopWindow", "Ptr", 0, "Ptr")
        seen := Map()
        loop 400 {
            if (!hwnd || seen.Has(hwnd))
                return false
            seen[hwnd] := true
            if (hwnd = above)
                return true
            if (hwnd = below)
                return false
            hwnd := DllCall("user32\GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
        }
        return false
    }

    ; 自上而下的业务窗口（不含置顶浮层）。弹窗出现前记一笔，用来把被系统打乱的层级压回去。
    static AppZOrder() {
        list := []
        hwnd := DllCall("user32\GetTopWindow", "Ptr", 0, "Ptr")
        seen := Map()
        loop 400 {
            if (!hwnd || seen.Has(hwnd))
                break
            seen[hwnd] := true
            if (XamlWin._IsOrderWindow(hwnd))
                list.Push(hwnd)
            hwnd := DllCall("user32\GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
        }
        return list
    }

    static _DaemonPid() {
        hwnd := 0
        try {
            if (IsSet(XAMLHost) && XAMLHost.daemonHwnd)
                hwnd := XAMLHost.daemonHwnd
        }
        if (!hwnd)
            return 0
        pid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid)
        return pid
    }

    static _IsAppPid(pid) {
        if (!pid)
            return false
        if (pid == ProcessExist())
            return true
        daemon := XamlWin._DaemonPid()
        return daemon && pid == daemon
    }

    static _IsCloaked(hwnd) {
        try {
            cloaked := 0
            hr := DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Int*", &cloaked, "UInt", 4, "Int")
            return hr = 0 && cloaked
        } catch as e {
            try RMTLogDiag("窗口", "读取 DWM 隐藏状态失败: " e.Message)
            return false
        }
    }

    ; 可参与层级记录的窗口：本程序或 XAML 引擎的可见顶级窗，排除透明浮层和工具窗。
    static _IsStackWindow(hwnd) {
        if (!hwnd || !DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int") || XamlWin._IsCloaked(hwnd))
            return false
        ex := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -20, "Ptr")
        if (ex & 0x80000)   ; WS_EX_LAYERED
            return false
        if (ex & 0x80)      ; WS_EX_TOOLWINDOW
            return false
        rc := Buffer(16, 0)
        if (!DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int"))
            return false
        if (NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int") < 8 || NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int") < 8)
            return false
        pid := 0
        DllCall("user32\GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid)
        return XamlWin._IsAppPid(pid)
    }

    ; 参与「压回原顺序」的窗口。置顶浮层保持原样，避免被摘掉置顶。
    static _IsOrderWindow(hwnd) {
        if (!XamlWin._IsStackWindow(hwnd))
            return false
        ex := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -20, "Ptr")
        return !(ex & 0x8)
    }

    static _IsPopupUi(ui) {
        if (!IsObject(ui) || !ui.HasProp("xaml"))
            return false
        return InStr(ui.xaml, 'ShowInTaskbar="False"') && !InStr(ui.xaml, 'Topmost="True"')
    }

    ; 弹窗上方若还有「不属于这次打开前那叠窗口」的普通窗（别的程序，或后开的弹窗），就不要抢层级。
    static _BlockedByOutsider(dialog, stack) {
        mine := Map()
        if (dialog)
            mine[dialog] := true
        if (IsObject(stack)) {
            for hwnd in stack
                mine[hwnd] := true
        }
        hwnd := DllCall("user32\GetTopWindow", "Ptr", 0, "Ptr")
        seen := Map()
        loop 400 {
            if (!hwnd || seen.Has(hwnd))
                return false
            seen[hwnd] := true
            if (dialog && hwnd = dialog)
                return false
            if (XamlWin._IsPlainTop(hwnd) && !mine.Has(hwnd))
                return true
            hwnd := DllCall("user32\GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
        }
        return false
    }

    static _IsPlainTop(hwnd) {
        if (!hwnd || !DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int") || XamlWin._IsCloaked(hwnd))
            return false
        ex := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -20, "Ptr")
        return !(ex & 0x80088)   ; TOPMOST | TOOLWINDOW | LAYERED
    }

    static _OrderOk(dialog, stack) {
        expected := []
        if (dialog && DllCall("user32\IsWindow", "Ptr", dialog, "Int") && DllCall("user32\IsWindowVisible", "Ptr", dialog, "Int"))
            expected.Push(dialog)
        if (IsObject(stack)) {
            for hwnd in stack {
                if (!hwnd || hwnd = dialog)
                    continue
                if (!DllCall("user32\IsWindow", "Ptr", hwnd, "Int") || !DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int"))
                    continue
                if (!XamlWin._IsOrderWindow(hwnd))
                    continue
                expected.Push(hwnd)
            }
        }
        if (expected.Length < 2)
            return true
        need := Map()
        for h in expected
            need[h] := true
        got := []
        hwnd := DllCall("user32\GetTopWindow", "Ptr", 0, "Ptr")
        seen := Map()
        loop 400 {
            if (!hwnd || seen.Has(hwnd) || got.Length >= expected.Length)
                break
            seen[hwnd] := true
            if (need.Has(hwnd))
                got.Push(hwnd)
            hwnd := DllCall("user32\GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
        }
        if (got.Length != expected.Length)
            return false
        loop got.Length
            if (got[A_Index] != expected[A_Index])
                return false
        return true
    }

    ; 弹窗打开后系统会激活属主链，把宏编辑/主窗口插到当前编辑窗前面。这里按打开前的顺序压回去：
    ; 弹窗、当时最前面的编辑窗、再往下的各层。
    static HoldModalOrder(dialog, stack) {
        if (!dialog || !DllCall("user32\IsWindow", "Ptr", dialog, "Int"))
            return
        if (XamlWin._BlockedByOutsider(dialog, stack))
            return
        if (XamlWin._OrderOk(dialog, stack))
            return
        ; NOSIZE | NOMOVE | NOACTIVATE | NOOWNERZORDER | NOCOPYBITS
        flags := 0x0313
        DllCall("user32\SetWindowPos", "Ptr", dialog, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", flags)
        prev := dialog
        if (!IsObject(stack))
            return
        for hwnd in stack {
            if (!hwnd || hwnd = dialog)
                continue
            if (!DllCall("user32\IsWindow", "Ptr", hwnd, "Int") || !DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int"))
                continue
            if (!XamlWin._IsOrderWindow(hwnd))
                continue
            DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", prev, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", flags)
            prev := hwnd
        }
    }

    static _ArmModalGuard(ui) {
        if (!IsObject(ui))
            return
        fn := ObjBindMethod(XamlWin, "_ModalGuardTick", ui)
        ui._modalGuardFn := fn
        SetTimer(fn, 50)
        XamlWin._ModalGuardTick(ui)
    }

    static _ModalGuardTick(ui) {
        if (!IsObject(ui) || !ui.HasProp("_modalGuardFn"))
            return
        hwnd := (ui.HasProp("wpfHwnd") && ui.wpfHwnd) ? ui.wpfHwnd : 0
        ; 句柄销毁才停。揭盖前窗口会短暂不可见，这时停掉定时器，后面的层级就没人管了。
        if (!hwnd || !DllCall("user32\IsWindow", "Ptr", hwnd, "Int")) {
            fn := ui._modalGuardFn
            ui._modalGuardFn := ""
            SetTimer(fn, 0)
            return
        }
        if (!DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int"))
            return
        stack := ui.HasProp("_modalStack") ? ui._modalStack : []
        XamlWin.HoldModalOrder(hwnd, stack)
    }

    static QueueTheme(ui) {
        if (!IsObject(ui))
            return
        ui._xamlThemeQueued := true
        try {
            themeName := "RMT_Light"
            if (IsSet(MainSoftData) && IsObject(MainSoftData) && MainSoftData.HasProp("Theme") && MainSoftData.Theme != "")
                themeName := MainSoftData.Theme
            ApplyXamlTheme(ui, themeName)
        } catch as e {
            try RMTLogUi("窗口", "应用主题失败: " e.Message)
        }
    }

    ; OnWindowLoad：开窗已入队则跳过，避免揭盖后再刷主题
    static OnLoadTheme(ui) {
        if (!IsObject(ui))
            return
        if (ui.HasProp("_xamlThemeQueued") && ui._xamlThemeQueued)
            return
        XamlWin.QueueTheme(ui)
    }

    ; 算窗口落点写进 XAML 的 Left/Top —— 引擎揭盖时会照 XAML 里的 Left/Top 定位
    ; （没写时它按 SizeToContent 窗口的高 600 兜底算，小窗就会明显偏上）。
    ; 尺寸仍由 SizeToContent 决定，这里的高度只用来算落点，估偏了只差几像素，不会裁内容。
    ; 入参是设计尺寸（DIP），返回 DIP —— 引擎揭盖时会再乘一次 DPI 缩放。
    static PresetPos(designW, designH, refHwnd := 0) {
        dpi := 96
        try dpi := A_ScreenDPI
        scale := dpi / 96

        l := 0, t := 0, r := 0, b := 0
        ref := (refHwnd && DllCall("user32\IsWindow", "Ptr", refHwnd, "Int")) ? refHwnd : 0
        mon := DllCall("user32\MonitorFromWindow", "Ptr", ref, "UInt", 2, "Ptr")
        if (mon) {
            mi := Buffer(40, 0)
            NumPut("UInt", 40, mi, 0)
            if (DllCall("user32\GetMonitorInfoW", "Ptr", mon, "Ptr", mi, "Int")) {
                l := NumGet(mi, 20, "Int"), t := NumGet(mi, 24, "Int")
                r := NumGet(mi, 28, "Int"), b := NumGet(mi, 32, "Int")
            }
        }
        if (r <= l || b <= t)
            return ""
        wPhys := designW * scale
        hPhys := designH * scale
        x := l + (r - l - wPhys) / 2
        y := t + (b - t - hPhys) / 2
        return { Left: Round(x / scale, 1), Top: Round(y / scale, 1) }
    }

    ; 把 PresetPos 结果拼成 XAML 属性片段；算不出来就返回空串（退回引擎默认落点）
    static PosAttr(designW, designH, refHwnd := 0) {
        pos := XamlWin.PresetPos(designW, designH, refHwnd)
        if (!IsObject(pos))
            return ""
        return ' Left="' pos.Left '" Top="' pos.Top '"'
    }

    ; 揭盖后校验：落点与目标偏差超过 tol 才纠正。
    ; tol 给 40px 是有意的 —— 估算高度总会差几十 DIP，对应落点偏移只有一半，
    ; 落在容差内就不动（不动 = 打开即到位，没有可见的重新定位）；只有 DPI/缩放算错这种大偏差才纠正。
    static NudgeIfOff(ui, refHwnd := 0, tol := 40) {
        if (!IsObject(ui) || !ui.HasProp("wpfHwnd") || !ui.wpfHwnd)
            return
        hwnd := ui.wpfHwnd
        rc := Buffer(16, 0)
        if (!DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rc, "Int"))
            return
        w := NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int")
        h := NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int")
        l := NumGet(rc, 0, "Int"), t := NumGet(rc, 4, "Int")
        ; 目标 = 参考窗口所在显示器工作区居中
        ref := (refHwnd && DllCall("user32\IsWindow", "Ptr", refHwnd, "Int")) ? refHwnd : hwnd
        mon := DllCall("user32\MonitorFromWindow", "Ptr", ref, "UInt", 2, "Ptr")
        if (!mon)
            return
        mi := Buffer(40, 0)
        NumPut("UInt", 40, mi, 0)
        if (!DllCall("user32\GetMonitorInfoW", "Ptr", mon, "Ptr", mi, "Int"))
            return
        wl := NumGet(mi, 20, "Int"), wt := NumGet(mi, 24, "Int")
        wr := NumGet(mi, 28, "Int"), wb := NumGet(mi, 32, "Int")
        tx := wl + (wr - wl - w) // 2
        ty := wt + (wb - wt - h) // 2
        if (Abs(tx - l) <= tol && Abs(ty - t) <= tol)
            return
        DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", tx, "Int", ty
            , "Int", 0, "Int", 0, "UInt", 0x0001 | 0x0004)
    }

    ; fill：Show 前入队内容的回调（Func / BoundFunc / 有 Call 的对象）
    static Open(ui, fill := "", ownerHwnd := "", activate := true, waitMs := 0) {
        if (!IsObject(ui))
            return false
        XamlWin.QueueTheme(ui)
        if (fill != "") {
            try {
                if (HasMethod(fill, "Call"))
                    fill.Call()
            } catch as e {
                ; 填充回调失败会让窗口内容空白，属于要能排查的问题
                try RMTLogUi("窗口", "Open 填充回调失败: " e.Message, RMT_LV_WARN)
            }
        }
        ; 只有提示/确认这种短弹窗打 _holdZOrder。界面浮窗同样不进任务栏，不能拿来锁整叠窗口。
        ; 本身已经置顶的弹窗不再改层级，避免把置顶标志清掉。
        xaml := ui.HasProp("xaml") ? ui.xaml : ""
        if (ui.HasProp("_holdZOrder") && ui._holdZOrder && !InStr(xaml, 'Topmost="True"')) {
            ownerHwnd := XamlWin.ModalOwner(ownerHwnd)
            ui._modalStack := XamlWin.AppZOrder()
        }
        ; Set the native owner in CREATE_WINDOW, before the hidden window is shown.
        ; Applying it after reveal changes z-order/activation and produces visible flashes.
        if (ownerHwnd != "")
            ui.ownerHwnd := ownerHwnd
        ui.Show()
        ok := XamlWin.WaitHwnd(ui, ownerHwnd, activate, waitMs)
        if (ok && ui.HasProp("_modalStack"))
            XamlWin._ArmModalGuard(ui)
        return ok
    }

    ; 句柄就绪后的窗口修饰：属主、任务栏位置、激活、独立性兜底。
    ; 返回 false 表示句柄尚未就绪。Open/WaitHwnd 与 OpenNoWait 共用此实现。
    static _ApplyChrome(ui, ownerHwnd := "", activate := true) {
        if (!IsObject(ui) || !ui.HasProp("wpfHwnd") || !ui.wpfHwnd)
            return false
        ; 属主标记：_EnforceIndependent 据此判断该窗口已设属主，不应清除。
        ui._modalOwner := ownerHwnd
        popup := InStr(ui.xaml, 'ShowInTaskbar="False"')
        if (!popup) {
            owner := DllCall(XamlWin._getWindowLong, "Ptr", ui.wpfHwnd, "Int", -8, "Ptr")
            if (ownerHwnd != "") {
                ; 模态窗口：保留或补设属主，使窗口始终位于主窗口之上
                if (owner == 0)
                    try ui.Update("Window", "NativeOwner", String(ownerHwnd))
            } else if (owner != 0) {
                ; 非模态：解除属主（daemon 创建时可能已设置）。
                ; 只改样式位 + FRAMECHANGED，禁止 hide/show —— 否则任务栏会注销再登记，图标闪一下。
                DllCall(XamlWin._setWindowLong, "Ptr", ui.wpfHwnd, "Int", -8, "Ptr", 0)
                DllCall("user32\SetWindowPos", "Ptr", ui.wpfHwnd, "Ptr", 0
                    , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)
            }
            ; 有属主 + APPWINDOW：保留自身任务栏按钮与 Alt+Tab 项，同时位于主窗口之上；
            ; 无属主 + APPWINDOW：确保独立窗口始终具有任务栏按钮。
            ; 引擎 Show 前已 ApplyTaskbarExStyle；这里只做兜底，同样不 hide/show。
            ex := DllCall(XamlWin._getWindowLong, "Ptr", ui.wpfHwnd, "Int", -20, "Ptr")
            if (!(ex & 0x40000)) {
                DllCall(XamlWin._setWindowLong, "Ptr", ui.wpfHwnd, "Int", -20, "Ptr", ex | 0x40000)
                DllCall("user32\SetWindowPos", "Ptr", ui.wpfHwnd, "Ptr", 0
                    , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)
            }
        }
        if (activate) {
            ; daemon 的 Show 已完成窗口激活，此时窗口已显示；AHK 再同步调用
            ; SetForegroundWindow / WinActivate 属重复操作，且跨进程调用耗时约 125ms。
            XamlWin._DeferActivate(ui)
        }
        ; 兜底：若 daemon 事后异步修改属主，在 2s 与 5s 后各反制一次
        if (!popup) {
            SetTimer(() => XamlWin._EnforceIndependent(ui), -2000)
            SetTimer(() => XamlWin._EnforceIndependent(ui), -5000)
        }
        return true
    }

    ; 不等待句柄的建窗：Show 后立即返回，句柄回传时再补窗口修饰。
    ; 常规 Open 会原地 Sleep 轮询 daemon 回传句柄（实测 200~700ms，最坏 2 秒），
    ; 期间主线程被完全占用，是指令窗口打开时停顿一两秒的原因。
    ; 代价：首帧的数百毫秒内窗口尚未具备任务栏与属主修饰，可能产生一次视觉跳变。
    static OpenNoWait(ui, fill := "", ownerHwnd := "", deferTheme := false, asyncCreate := true) {
        if (!IsObject(ui))
            return false
        ; deferTheme：将主题推迟到窗口显示之后。主题为约 30 条 Resource 的同步批量更新，
        ; 与 Show 叠加会使主线程额外阻塞百余毫秒；代价是首帧使用默认配色，随后更正。
        if (!deferTheme)
            XamlWin.QueueTheme(ui)
        if (fill != "") {
            try {
                if (HasMethod(fill, "Call"))
                    fill.Call()
            } catch as e {
                try RMTLogUi("窗口", "Create 填充回调失败: " e.Message, RMT_LV_WARN)
            }
        }
        xaml := ui.HasProp("xaml") ? ui.xaml : ""
        if (ui.HasProp("_holdZOrder") && ui._holdZOrder && !InStr(xaml, 'Topmost="True"')) {
            ownerHwnd := XamlWin.ModalOwner(ownerHwnd)
            ui._modalStack := XamlWin.AppZOrder()
        }
        if (ownerHwnd != "")
            ui.ownerHwnd := ownerHwnd
        try ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(XamlWin, "_OnLoadedNoWait", ui, ownerHwnd))
        ; 建窗同样异步：payload 放入共享内存，仅发送一条 PostMessage，不等待 daemon 取走。
        ; 该步骤属于「不等待」语义的一部分，否则 Show 仍会阻塞主线程。
        ui.asyncCreate := asyncCreate
        ui.Show()
        return true
    }

    static _OnLoadedNoWait(ui, ownerHwnd, state, ctrlName, eventName) {
        try XamlWin._ApplyChrome(ui, ownerHwnd, false)
        if (IsObject(ui) && ui.HasProp("_modalStack") && ui._modalStack)
            try XamlWin._ArmModalGuard(ui)
    }

    ; timeoutMs 只在「首次建窗」这类需要等引擎冷启动的场合显式给：默认 2 秒是按热引擎
    ; （daemon 已就绪、WPF 已初始化）算的，新机器上第一扇窗要等 WPF 首次初始化，2 秒不够。
    static WaitHwnd(ui, ownerHwnd := "", activate := true, timeoutMs := 0) {
        if (!IsObject(ui))
            return false
        ui._modalOwner := ownerHwnd
        ; 探 HWND：头部密一点（窗口多半这时已建好），之后放宽，默认总上限 2 秒
        if (timeoutMs <= 0)
            timeoutMs := 2000
        deadline := A_TickCount + timeoutMs
        loop {
            if (XamlWin._ApplyChrome(ui, ownerHwnd, activate))
                return true
            if (A_TickCount >= deadline)
                return false
            ; 前 40 轮 5ms、之后 20ms：Sleep 的实际粒度常被系统 timer 分辨率拉到 15ms 以上，
            ; 而窗口句柄通常在 200~700ms 才由 daemon 回传，密集探测能省掉「多睡一轮」的延迟
            Sleep(A_Index <= 40 ? 5 : 20)
        }
    }

    ; 开窗不在这里同步激活，交给消息循环下一轮再看（见 WaitHwnd 里的说明）。
    static _DeferActivate(ui) {
        SetTimer(ObjBindMethod(XamlWin, "_DoDeferActivate", ui), -1)
    }

    static _DoDeferActivate(ui) {
        try {
            if (!IsObject(ui) || !ui.HasProp("wpfHwnd") || !ui.wpfHwnd)
                return
            hw := ui.wpfHwnd
            if (DllCall("user32\GetForegroundWindow", "Ptr") == hw)
                return
            ; 不用 WinActivate：它内部「等窗口真的变前台」的循环粒度很粗，实测恒定 125ms。
            ; 自己每 5ms 探一次，拿到前台立刻返回（实测 16ms）。
            t := A_TickCount
            DllCall("user32\SetForegroundWindow", "Ptr", hw)
            while (A_TickCount - t < 400) {
                if (DllCall("user32\GetForegroundWindow", "Ptr") == hw)
                    break
                Sleep(5)
            }
        }
    }

    ; 开窗后的状态兜底：非模态窗口保持独立身份（属主被异步设回则解除）；
    ; 模态窗口保留属主（压主窗口上方）。
    ; RmtTaskbarGroup 已禁用折叠，不再 DeleteTab/AddTab（那会让任务栏图标反复注销/登记闪烁）。
    static _EnforceIndependent(ui) {
        if (!IsObject(ui) || !ui.HasProp("wpfHwnd") || !ui.wpfHwnd)
            return
        ; 无任务栏浮层不参与独立窗口修饰，尤其不能在关闭后被延迟任务 WinShow。
        if (InStr(ui.xaml, 'ShowInTaskbar="False"'))
            return
        try {
            hwnd := ui.wpfHwnd
            modal := ui.HasProp("_modalOwner") && ui._modalOwner != ""
            owner := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -8, "Ptr")
            changed := false
            if (!modal && owner != 0) {
                DllCall(XamlWin._setWindowLong, "Ptr", hwnd, "Int", -8, "Ptr", 0)
                changed := true
            }
            ex := DllCall(XamlWin._getWindowLong, "Ptr", hwnd, "Int", -20, "Ptr")
            if (!(ex & 0x40000)) {
                DllCall(XamlWin._setWindowLong, "Ptr", hwnd, "Int", -20, "Ptr", ex | 0x40000)
                changed := true
            }
            if (changed)
                DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", 0
                    , "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x37)
        }
    }

    ; ITaskbarList 薄封装：slot 3=HrInit 4=AddTab 5=DeleteTab
    static _tl := 0
    static _TabOp(hwnd, slot) {
        try {
            if (!XamlWin._tl) {
                clsid := Buffer(16), iid := Buffer(16)
                DllCall("ole32\CLSIDFromString", "WStr", "{56FDF344-FD6D-11d0-958A-006097C9A090}", "Ptr", clsid)
                DllCall("ole32\IIDFromString", "WStr", "{56FDF342-FD6D-11d0-958A-006097C9A090}", "Ptr", iid)
                p := 0
                hr := DllCall("ole32\CoCreateInstance", "Ptr", clsid, "Ptr", 0, "UInt", 1, "Ptr", iid, "Ptr*", &p, "HRESULT")
                if (hr != 0 || !p)
                    return
                v := NumGet(NumGet(p, "Ptr"), 3 * A_PtrSize, "Ptr")
                DllCall(v, "Ptr", p, "HRESULT")
                XamlWin._tl := p
            }
            v := NumGet(NumGet(XamlWin._tl, "Ptr"), slot * A_PtrSize, "Ptr")
            DllCall(v, "Ptr", XamlWin._tl, "Ptr", hwnd, "HRESULT")
        }
    }
}

; 子窗普通按钮：与主界面一致的悬停/按下（MainButton* + Accent 描边）。
; keyed=true 时带 x:Key，便于注入资源字典；false 时作 TargetType 默认样式。
; AddXamlItem 片段经 XamlReader 独立解析，看不到 Window.Resources，
; 动态按钮请用 XamlFluentButtonStyleElement() 嵌进 Button 本体，勿写 StaticResource。
XamlFluentButtonStyle(keyed := false, key := "RmtFluentButton", cornerRadius := "4") {
    styleKey := keyed ? (' x:Key="' key '"') : ""
    return '<Style' styleKey ' TargetType="Button"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="' cornerRadius '" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '<Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
}

; 供 AddXamlItem 动态按钮内联：片段解析时查不到 Window 资源字典。
XamlFluentButtonStyleElement(cornerRadius := "4") {
    return '<Button.Style>' XamlFluentButtonStyle(false, "RmtFluentButton", cornerRadius) '</Button.Style>'
}

; 子窗主操作按钮：Action 底 + MainAction* 悬停/按下。
XamlFluentPrimaryButtonStyle(keyed := false, key := "RmtFluentPrimaryButton", cornerRadius := "4") {
    styleKey := keyed ? (' x:Key="' key '"') : ""
    return '<Style' styleKey ' TargetType="Button"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ActionStroke}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="' cornerRadius '" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '<Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
}

; 普通状态按钮：透明底和边框，选中填色，悬停独立反馈。
XamlStateButtonStyle(key, targetType := "CheckBox", padding := "0", setters := "") {
    return '<Style x:Key="' key '" TargetType="' targetType '"><Setter Property="BorderThickness" Value="1"/>' setters '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="' targetType '"><Border x:Name="Bd" Background="Transparent" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Padding="' padding '"><Grid><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid></Border><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource EditHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
        . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainNavSelectedHoverBg}"/></MultiTrigger>'
        . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>'
        . '</Style>'
}

XamlTabOptionStyle(showDot := true, centerContent := false) {
    contentMargin := showDot ? (centerContent ? "10,0" : "5,0,15,0") : "5,0"
    return '<Style x:Key="SetTabButton" TargetType="ToggleButton">'
        . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="Cursor" Value="Hand"/>'
        . '<Setter Property="MinWidth" Value="54"/><Setter Property="Height" Value="32"/><Setter Property="Margin" Value="0,4,8,4"/>'
        . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">'
        . '<Border x:Name="Bd" CornerRadius="{DynamicResource CardRadius}" Background="Transparent" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"><Grid>'
        . '<ContentPresenter Margin="' contentMargin '" HorizontalAlignment="Stretch" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}">'
        . '<ContentPresenter.ContentTemplate><DataTemplate><TextBlock Text="{Binding}" TextAlignment="Center" HorizontalAlignment="Stretch" TextTrimming="CharacterEllipsis" TextWrapping="NoWrap"/></DataTemplate></ContentPresenter.ContentTemplate></ContentPresenter>'
        . '<Ellipse x:Name="Dot" Visibility="Collapsed" Width="7" Height="7" Fill="{DynamicResource TextMain}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,5,6,0"/>'
        . '</Grid></Border><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True">'
        . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
        . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource EditHoverBg}"/>'
        . (showDot ? '<Setter TargetName="Dot" Property="Visibility" Value="Visible"/>' : '')
        . '<Setter Property="FontWeight" Value="Bold"/>'
        . '</Trigger>'
        . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
        . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainNavSelectedHoverBg}"/></MultiTrigger>'
        . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
}

; ---------------- XAML 窗口诊断与主题应用（仅主进程） ----------------
; 只服务设置窗与主窗，放在主进程文件里，XAMLHost 可以直接引用，不必再用动态名兜编译。

; XAML 窗口诊断（排查：打不开 / 打开了但看不见）
; 统一走「运行诊断」通道（Log\Diagnostic\日期.log），不再单独建 XamlUiDiag.log。
XamlUiDiag(msg, tag := "diag", level := RMT_LV_DEBUG) {
    RMTLogDiag("窗口/" tag, msg, level)
}

XamlUiDiagDaemon(tag := "daemon") {
    try {
        host := XAMLHost
        hwnd := host.daemonHwnd
        alive := host.IsDaemonAlive()
        resp := alive ? host.IsDaemonResponsive(300) : false
        XamlUiDiag(Format("daemonHwnd={} alive={} responsive={}", hwnd, alive, resp), tag)
    } catch as e {
        XamlUiDiag("daemon status err: " e.Message, tag)
    }
}

; 记录窗口位置/可见性；若疑似透明或跑出屏幕则强制可见并居中
XamlUiDiagWindow(hwnd, tag := "win", fixIfHidden := false) {
    if (!hwnd) {
        XamlUiDiag("hwnd=0 (no window)", tag)
        return false
    }
    exists := DllCall("user32\IsWindow", "Ptr", hwnd, "Int")
    visible := DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int")
    try {
        WinGetPos(&x, &y, &w, &h, "ahk_id " hwnd)
        title := ""
        try title := WinGetTitle("ahk_id " hwnd)
        XamlUiDiag(Format("hwnd={} exists={} visible={} pos=({},{}) size={}x{} title=[{}] screen={}x{}"
            , hwnd, exists, visible, x, y, w, h, title, A_ScreenWidth, A_ScreenHeight), tag)
        odd := (w < 40 || h < 40 || x < -3000 || y < -3000
            || x > A_ScreenWidth + 200 || y > A_ScreenHeight + 200 || !visible)
        if (fixIfHidden && odd) {
            nw := (w > 40) ? w : 540
            nh := (h > 40) ? h : 640
            cx := Max(0, (A_ScreenWidth - nw) // 2)
            cy := Max(0, (A_ScreenHeight - nh) // 2)
            XamlUiDiag(Format("FIX offscreen/hidden -> Move({},{}) size={}x{}", cx, cy, nw, nh), tag)
            try WinMove(cx, cy, nw, nh, "ahk_id " hwnd)
            try WinShow("ahk_id " hwnd)
            try WinActivate("ahk_id " hwnd)
            WinGetPos(&x2, &y2, &w2, &h2, "ahk_id " hwnd)
            XamlUiDiag(Format("after FIX pos=({},{}) size={}x{} visible={}"
                , x2, y2, w2, h2, DllCall("user32\IsWindowVisible", "Ptr", hwnd, "Int")), tag)
        }
        return true
    } catch as e {
        XamlUiDiag(Format("hwnd={} exists={} visible={} WinGetPos err={}", hwnd, exists, visible, e.Message), tag)
        return false
    }
}

; useAppWinTheme：是否用 AppTheme「通用窗口」色覆盖 XAML Resource（设置窗默认 true）
ApplyXamlTheme(ui, themeName, iniPath := "", useAppWinTheme := true) {
    if (iniPath == "")
        iniPath := A_WorkingDir "\Setting\themes.toml"
    if FileExist(iniPath) {
        themeMap := Map()
        try themeMap := CfgSection(iniPath, themeName)
        if (themeMap.Count > 0) {
            ; 合并为一次 BatchUpdate：theme 资源 ~30 条，逐条 Update 是 30 次同步 IPC 往返（拖慢开窗）
            batch := []
            for key, val in themeMap {
                key := Trim(key)
                val := Trim(val)
                if (key == "Window_DWM") {
                    ; 不透明窗口铺实色 BgColor，Mica 不可见且首帧闪紫：backdrop 置 0，保留 dark 模式
                    if (ui.HasProp("xaml") && InStr(ui.xaml, 'AllowsTransparency="True"'))
                        batch.Push({ControlName: "Window", PropertyName: "DWM", Value: val})
                    else {
                        dwmParts := StrSplit(val, ",", " `t")
                        dwmDark := dwmParts.Length > 1 ? dwmParts[2] : "0"
                        batch.Push({ControlName: "Window", PropertyName: "DWM", Value: "0," dwmDark})
                    }
                }
                else if (InStr(key, "Resource_") == 1)
                    batch.Push({ControlName: "Resource", PropertyName: SubStr(key, 10), Value: val})
            }
            if (batch.Length > 0 && ui.HasMethod("BatchUpdate"))
                ui.BatchUpdate(batch)
        }
    }
    if (useAppWinTheme) {
        AppThemeUtil.ApplyWinThemeToXaml(ui)
    }
}
