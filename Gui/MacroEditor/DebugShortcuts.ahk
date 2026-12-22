
    ; IDE 式调试热键（设置→快捷键）。字段名沿用历史：
    ;   DebugRunHotkey→「继续」、DebugStepHotkey→「步入」。不改写存量值，仅改 getter 语义：
    ;   旧默认 f6 自动升 f11；用户自定义值原样保留。
    _GetContinueHotkey() {                          ; 旧 DebugRunHotkey；旧默认 f5 恰=新 F5
        v := MainSoftData.HasProp("DebugRunHotkey") ? MainSoftData.DebugRunHotkey : ""
        return (v == "" || v == "f5") ? "f5" : v
    }

    _GetStepIntoHotkey() {                          ; 旧 DebugStepHotkey；旧默认 f6 → 新默认 f11
        v := MainSoftData.HasProp("DebugStepHotkey") ? MainSoftData.DebugStepHotkey : ""
        return (v == "" || v == "f6") ? "f11" : v
    }

    ; 其余调试热键：全部走设置（设置→快捷键「调试」块），空值回落到默认
    _GetStepOverHotkey() {
        v := MainSoftData.HasProp("DebugStepOverHotkey") ? MainSoftData.DebugStepOverHotkey : ""
        return v == "" ? "f10" : v
    }

    _GetStepOutHotkey() {
        v := MainSoftData.HasProp("DebugStepOutHotkey") ? MainSoftData.DebugStepOutHotkey : ""
        return v == "" ? "+f11" : v
    }

    _GetRunToCursorHotkey() {
        v := MainSoftData.HasProp("DebugRunToCursorHotkey") ? MainSoftData.DebugRunToCursorHotkey : ""
        return v == "" ? "^f10" : v
    }

    _GetToggleSkipHotkey() {
        v := MainSoftData.HasProp("DebugToggleSkipHotkey") ? MainSoftData.DebugToggleSkipHotkey : ""
        return v == "" ? "^/" : v
    }

    _GetRunAllHotkey() {
        v := MainSoftData.HasProp("DebugRunAllHotkey") ? MainSoftData.DebugRunAllHotkey : ""
        return v == "" ? "^f5" : v
    }

    _ContinueLabel() {
        return GetLang("继续") " (" FormatHotkeyDisplay(this._GetContinueHotkey()) ")"
    }

    _StepOverLabel() {
        return GetLang("步进") " (" FormatHotkeyDisplay(this._GetStepOverHotkey()) ")"
    }

    _StepIntoLabel() {
        return GetLang("步入") " (" FormatHotkeyDisplay(this._GetStepIntoHotkey()) ")"
    }

    _StepOutLabel() {
        return GetLang("步出") " (" FormatHotkeyDisplay(this._GetStepOutHotkey()) ")"
    }

    _RunToCursorLabel() {
        return GetLang("运行到光标处") " (" FormatHotkeyDisplay(this._GetRunToCursorHotkey()) ")"
    }

    _ToggleSkipLabel() {
        return GetLang("跳过指令") " (" FormatHotkeyDisplay(this._GetToggleSkipHotkey()) ")"
    }

    _DebugRunLabel() {
        return GetLang("运行") " (" FormatHotkeyDisplay(this._GetRunAllHotkey()) ")"
    }

    ; 调试浮窗只接管调试命令，编辑、剪贴板和关闭快捷键仍由前台窗口处理。
    _DebugBindings() {
        bindings := Map(), seen := Map()
        ; 同一按键延续原菜单顺序，前缀和大小写不改变优先级。
        Add(key, method) {
            id := StrLower(LTrim(key, "$~"))
            if (id == "" || seen.Has(id))
                return
            seen[id] := true
            bindings[key] := method
        }
        Add(this._GetContinueHotkey(), "_ContinueLabel")
        Add(this._GetStepOverHotkey(), "_StepOverLabel")
        Add(this._GetStepIntoHotkey(), "_StepIntoLabel")
        Add(this._GetStepOutHotkey(), "_StepOutLabel")
        Add(this._GetRunToCursorHotkey(), "_RunToCursorLabel")
        Add("$" LTrim(this._GetToggleSkipHotkey(), "$"), "_ToggleSkipLabel")
        Add(this._GetRunAllHotkey(), "_DebugRunLabel")
        return bindings
    }

    _BindDebugHotkeys(refresh := false) {
        hwnd := this.Hwnd()
        if (!hwnd)
            return
        this._hkIds := WinHotkey.Register(this._EditorHotkeys(!this._sideMode), ObjBindMethod(this, "_OnHotkey"), hwnd)
        if (refresh && !this._sideMode) {
            for action in MacroDebugToolbar.Actions {
                if (action.label != "")
                    try this.ui.Update("Menu" action.name, "Header", MacroDebugToolbar.Label(this, action.label))
            }
            try this.ui.Update("MenuToggleSkip", "Header", this._ToggleSkipLabel())
            try this.ui.Update("MenuDebugRun", "Header", this._DebugRunLabel())
        }
    }

    _EditorHotkeys(standalone := false) {
        keys := []
        for key in this._DebugBindings() {
            if (LTrim(key, "$~") != "^s")
                keys.Push(key)
        }
        keys.Push("$Delete", "$^c", "$^v", "$^z", "$^y")
        if (standalone)
            keys.Push("$!F4", "$^s")
        return keys
    }

    ; 主窗与独立编辑器共用按键锁。确定会关闭窗口，长按时不能再触发下层窗口保存。
    static SaveHotkey(source, *) {
        static saving := false
        if saving
            return
        saving := true
        try {
            if (source is MacroEditGui)
                editor := source
            else {
                if (source.closed || !IsObject(source.ui))
                    return
                editor := ""
                ; 非模态编辑器允许切回主窗，最近打开的独立编辑器优先。
                clients := MacroDebugHotkeys.clients
                loop clients.Length {
                    candidate := clients[clients.Length - A_Index + 1]
                    if (candidate is MacroEditGui && !candidate._sideMode && !candidate._closed
                        && XAMLHost.CanReuseWindow(candidate.Hwnd(), false)) {
                        editor := candidate
                        break
                    }
                }
                if !IsObject(editor) {
                    OnSaveSetting()
                    return
                }
            }
            if (!editor._closed && !editor._sideMode && IsObject(editor.ui) && !editor.ui._closeRequested
                && DllCall("IsWindowEnabled", "Ptr", editor.Hwnd()))
                editor.OnSureBtnClick()
        } finally {
            KeyWait("s")
            saving := false
        }
    }
