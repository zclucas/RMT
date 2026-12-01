#Requires AutoHotkey v2.0
#Include BrowserGeometry.ahk

class BrowserInput {
    static Held := Map()

    static CanonicalKey(key) => RegExMatch(key, "i)^(?:Key)?([a-z])$", &letter) ? "Key" StrUpper(letter[1]) : key

    static DisplayKeys(text) {
        result := ""
        for key in this.ParseKeys(text) {
            key := RegExMatch(key, "i)^Key([a-z])$", &letter) ? StrUpper(letter[1]) : key
            result .= (result == "" ? "" : "⎖") key
        }
        return result
    }

    static NativeKeyName(key) {
        static aliases := Map("PageUp", "PgUp", "PageDown", "PgDn", "ArrowUp", "Up", "ArrowDown", "Down", "ArrowLeft", "Left", "ArrowRight", "Right", "ControlLeft", "LCtrl", "ControlRight", "RCtrl", "ShiftLeft", "LShift", "ShiftRight", "RShift", "AltLeft", "LAlt", "AltRight", "RAlt", "MetaLeft", "LWin", "MetaRight", "RWin", "NumpadDivide", "NumpadDiv", "NumpadMultiply", "NumpadMult", "NumpadSubtract", "NumpadSub", "NumpadDecimal", "NumpadDot", "Space", "Space")
        return RegExMatch(key, "i)^Key([a-z])$", &letter) ? StrUpper(letter[1]) : aliases.Get(key, key)
    }

    static KeyHoldMs(value) {
        if (!IsNumber(Trim(String(value))) || Number(value) <= 0)
            throw ValueError(GetLang("点击时长必须是大于0的数值。"))
        return Number(value)
    }

    static ParseKeys(text) {
        ; 新选择器用 ⎖ 分隔，逗号本身也是可选按键；兼容旧逗号分隔配置。
        keys := []
        delimiter := InStr(text, "⎖") || Trim(text) == "," ? "⎖" : ","
        for key in StrSplit(text, delimiter) {
            key := Trim(key)
            if (key != "")
                keys.Push(key)
        }
        return keys
    }

    static Number(value) {
        if (!IsNumber(Trim(String(value))))
            throw ValueError(GetLang("坐标和偏移值必须为数值。"))
        return Float(value)
    }

    static Validate(data) {
        action := data.ActionType
        mode := action == "鼠标拖拽" && data.DragElementStart ? "元素匹配" : BrowserActions.MatchMode(data.TabMatchMode, action)
        if (mode == "元素匹配" && Trim(data.Selector) == "")
            throw ValueError(GetLang("元素选择器不能为空。"))
        if (mode != "元素匹配" && mode != "当前标签页" && Trim(data.TargetRef) == "")
            throw ValueError(GetLang("请填写标签页匹配值。"))
        fields := []
        if (mode != "元素匹配" && action != "鼠标移动")
            fields.Push("CoordX", "CoordY")
        if (action == "鼠标移动" || action == "鼠标拖拽") {
            pointMode := BrowserActions.PointMode(data.PointMode)
            if ((pointMode == "元素匹配" || (pointMode == "相对移动" && !data.DragElementStart)) && Trim(data.EndSelector) == "")
                throw ValueError(GetLang("请填写目标或基准元素。"))
            if (pointMode != "元素匹配")
                fields.Push("EndX", "EndY")
        }
        if (action == "鼠标滚轮")
            fields.Push("WheelX", "WheelY")
        for name in fields
            if (!RegExMatch(String(data.%name%), "\{[^{}]+\}"))
                this.Number(data.%name%)
        if (BrowserActions.IsKey(action) && Trim(data.Text) == "")
            throw ValueError(GetLang("按键不能为空。"))
        if (action == "按键点击")
            this.KeyHoldMs(data.KeyHoldMs)
    }

    static Dispatch(method, params) {
        if (!BrowserUtil.InitDll())
            throw Error("RMT_Browser.dll 未找到或加载失败")
        result := DllCall("RMT_Browser\Browser_DispatchInput", "Ptr", BrowserUtil._Utf8(method),
            "Ptr", BrowserUtil._Utf8(JSON.stringify(params, 0)), "Cdecl Int")
        if (result != 0)
            BrowserUtil._ThrowLastError()
        return true
    }

    static Mouse(point, type := "mouseMoved", button := "none", buttons := 0, dx := 0, dy := 0, modifiers := 0) {
        tab := BrowserUtil.GetActiveTabId()
        if (this.Held.Has(tab))
            for _, flag in this.Held[tab]
                modifiers |= flag
        params := Map("type", type, "x", point["x"], "y", point["y"], "button", button, "buttons", buttons, "modifiers", modifiers)
        if (type == "mouseWheel")
            params["deltaX"] := dx, params["deltaY"] := dy
        if (type == "mousePressed" || type == "mouseReleased")
            params["clickCount"] := 1
        return this.Dispatch("Input.dispatchMouseEvent", params)
    }

    static Key(key, pressed, modifiers := 0) {
        key := this.CanonicalKey(key)
        tab := BrowserUtil.GetActiveTabId()
        held := this.Held.Has(tab) ? this.Held[tab] : Map()
        for _, flag in held
            modifiers |= flag
        code := key, domKey := key, ahkKey := this.NativeKeyName(key), location := 0
        punctuation := Map("1", "Digit1", "2", "Digit2", "3", "Digit3", "4", "Digit4", "5", "Digit5", "6", "Digit6", "7", "Digit7", "8", "Digit8", "9", "Digit9", "0", "Digit0", "-", "Minus", "=", "Equal", "[", "BracketLeft", "]", "BracketRight", "\", "Backslash", ";", "Semicolon", "'", "Quote", ",", "Comma", ".", "Period", "/", "Slash", Chr(96), "Backquote")
        code := punctuation.Get(key, code)
        if (RegExMatch(key, "^Key([A-Z])$", &letter)) {
            ahkKey := letter[1], domKey := modifiers & 8 ? letter[1] : StrLower(letter[1])
        } else if (StrLen(key) == 1 && RegExMatch(key, "i)^[a-z]$")) {
            code := "Key" StrUpper(key), domKey := modifiers & 8 ? StrUpper(key) : StrLower(key)
        } else if (RegExMatch(key, "^(Control|Shift|Alt|Meta)(Left|Right)$", &modifier)) {
            domKey := modifier[1], location := modifier[2] == "Right" ? 2 : 1
        } else if (key == "Space")
            domKey := " "
        else if (SubStr(key, 1, 6) == "Numpad") {
            location := 3
            names := Map("NumpadEnter", "Enter", "NumpadAdd", "+", "NumpadSubtract", "-", "NumpadMultiply", "*", "NumpadDivide", "/", "NumpadDecimal", ".")
            domKey := names.Get(key, SubStr(key, 7))
        }
        if ((modifiers & 8) && StrLen(key) == 1) {
            unshifted := "1234567890-=[]\;',./" Chr(96)
            shifted := '!@#$%^&*()_+{}|:"<>?~'
            if (position := InStr(unshifted, key, true))
                domKey := SubStr(shifted, position, 1)
        }
        vk := GetKeyVK(ahkKey)
        if (!vk)
            throw ValueError(GetLang("不支持的浏览器按键：") key)
        if (domKey == "Control")
            vk := 17
        else if (domKey == "Shift")
            vk := 16
        else if (domKey == "Alt")
            vk := 18
        bit := domKey == "Alt" ? 1 : domKey == "Control" ? 2 : domKey == "Meta" ? 4 : domKey == "Shift" ? 8 : 0
        nextHeld := held.Clone()
        if (pressed)
            nextHeld[key] := bit
        else if (nextHeld.Has(key))
            nextHeld.Delete(key)
        modifiers := Integer(modifiers) & ~bit
        for _, flag in nextHeld
            modifiers |= flag
        params := Map("type", pressed ? "keyDown" : "keyUp", "key", domKey, "code", code, "windowsVirtualKeyCode", vk, "nativeVirtualKeyCode", vk, "location", location, "modifiers", modifiers)
        if (pressed && !(modifiers & 7)) {
            text := StrLen(domKey) == 1 ? domKey : domKey == "Enter" ? "`r" : ""
            if (text != "")
                params["text"] := text, params["unmodifiedText"] := text
        }
        this.Dispatch("Input.dispatchKeyEvent", params)
        this.Held[tab] := nextHeld
        return true
    }

    static DragPoints(data, resolve, geometry := "") {
        mode := BrowserActions.PointMode(data.PointMode)
        start := BrowserUtil._ElementPoint(resolve(data.Selector), data.SelectorType, true)
        if (mode == "元素匹配") {
            finish := BrowserUtil._ElementPoint(resolve(data.EndSelector), data.EndSelectorType, true)
            start := BrowserUtil._ElementPoint(resolve(data.Selector), data.SelectorType, true, false)
        } else if (mode == "相对移动") {
            scale := IsObject(geometry) ? geometry.scale : Number(BrowserUtil.Evaluate("devicePixelRatio"))
            finish := Map("x", start["x"] + this.Number(resolve(data.EndX)) / scale, "y", start["y"] + this.Number(resolve(data.EndY)) / scale)
        } else if (mode == "绝对移动") {
            finish := Map("x", this.Number(resolve(data.EndX)), "y", this.Number(resolve(data.EndY)))
        } else {
            if (!IsObject(geometry))
                geometry := BrowserGeometry.ForActive()
            point := Map("x", this.Number(resolve(data.EndX)), "y", this.Number(resolve(data.EndY)))
            if (mode == "绝对移动-窗口")
                point["x"] += geometry.clientX, point["y"] += geometry.clientY
            finish := BrowserGeometry.ToViewport(geometry, point)
        }
        return {start: start, finish: finish}
    }

    static Execute(tableItem, index, data, resolve) {
        this.Validate(data)
        cancelled := () => tableItem.Items[index].Killed
        BrowserPageInfo.CheckCancelled(cancelled)
        if (data.ActionType == "鼠标拖拽" && data.DragElementStart) {
            data := data.Clone()
            data.TabMatchMode := "元素匹配"
        }
        target := BrowserMatchedTarget(tableItem, index, data, resolve)
        BrowserUtil.SwitchTab(target)
        mode := BrowserActions.MatchMode(data.TabMatchMode, data.ActionType)
        action := data.ActionType
        if (action == "鼠标拖拽" && data.DragElementStart) {
            points := this.DragPoints(data, resolve)
            start := points.start, finish := points.finish
        } else if (action == "鼠标移动" || action == "鼠标拖拽") {
            pointMode := BrowserActions.PointMode(data.PointMode)
            finish := pointMode == "绝对移动" ? Map("x", this.Number(resolve(data.EndX)), "y", this.Number(resolve(data.EndY)))
                : BrowserUtil._ElementPoint(resolve(data.EndSelector), data.EndSelectorType, true)
            if (pointMode == "相对移动")
                finish["x"] += this.Number(resolve(data.EndX)), finish["y"] += this.Number(resolve(data.EndY))
        }
        if (action == "鼠标移动") {
            BrowserPageInfo.CheckCancelled(cancelled)
            return this.Mouse(finish)
        }
        if (!(action == "鼠标拖拽" && data.DragElementStart))
            start := mode == "元素匹配" ? BrowserUtil._ElementPoint(resolve(data.Selector), data.SelectorType, true, action != "鼠标拖拽")
                : Map("x", this.Number(resolve(data.CoordX)), "y", this.Number(resolve(data.CoordY)))
        if (mode != "元素匹配" && ((action == "鼠标滚轮" && data.WheelWindowCoords)
            || (BrowserActions.IsKey(action) && data.KeyWindowCoords))) {
            geometry := BrowserGeometry.ForActive()
            screen := Map("x", geometry.clientX + start["x"], "y", geometry.clientY + start["y"])
            start := BrowserGeometry.ToViewport(geometry, screen)
        }
        BrowserPageInfo.CheckCancelled(cancelled)
        if (action == "鼠标拖拽") {
            button := data.MouseBtn == "右键" ? "right" : data.MouseBtn == "中键" ? "middle" : "left"
            buttons := button == "right" ? 2 : button == "middle" ? 4 : 1
            this.Mouse(start)
            point := start
            try {
                this.Mouse(start, "mousePressed", button, buttons)
                loop 20 {
                    BrowserPageInfo.CheckCancelled(cancelled)
                    point := Map("x", start["x"] + (finish["x"] - start["x"]) * A_Index / 20, "y", start["y"] + (finish["y"] - start["y"]) * A_Index / 20)
                    this.Mouse(point, "mouseMoved", button, buttons)
                    Sleep(10)
                }
            } finally this.Mouse(point, "mouseReleased", button)
            return true
        }
        this.Mouse(start)
        if (action == "鼠标滚轮")
            return this.Mouse(start, "mouseWheel", "none", 0, this.Number(resolve(data.WheelX)), this.Number(resolve(data.WheelY)))
        if (mode == "元素匹配")
            BrowserUtil.InteractElement(resolve(data.Selector), data.SelectorType, "聚焦", 0, cancelled)
        else {
            args := JSON.stringify([start["x"], start["y"]], 0)
            BrowserUtil.Evaluate("(([x,y])=>{ const hit=document.elementFromPoint(x,y); const el=hit?.closest('input,textarea,select,button,a,[tabindex],[contenteditable]')||hit; if(el)el.focus(); }) (" args ")")
        }
        keys := this.ParseKeys(resolve(data.Text))
        if (!keys.Length)
            throw ValueError(GetLang("按键不能为空。"))
        if (action == "按键点击") {
            pressed := []
            try {
                for key in keys {
                    BrowserPageInfo.CheckCancelled(cancelled)
                    this.Key(key, true, Integer(data.Modifiers))
                    pressed.Push(key)
                }
                deadline := A_TickCount + this.KeyHoldMs(data.KeyHoldMs)
                while (A_TickCount < deadline) {
                    BrowserPageInfo.CheckCancelled(cancelled)
                    Sleep(Max(1, Min(20, deadline - A_TickCount)))
                }
            } finally {
                while (pressed.Length)
                    this.Key(pressed.Pop(), false, Integer(data.Modifiers))
            }
        } else {
            for key in keys {
                BrowserPageInfo.CheckCancelled(cancelled)
                this.Key(key, action == "按键按下", Integer(data.Modifiers))
            }
        }
        return true
    }
}
