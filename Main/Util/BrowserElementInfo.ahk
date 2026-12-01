#Requires AutoHotkey v2.0
#Include BrowserGeometry.ahk

class BrowserElementInfo {
    static InfoOutputs := Map("元素变量", "ElementRefVar", "存在变量", "ElementExistsVar", "元素值变量", "ElementValueVar", "标签页ID", "ElementTabIdVar", "元素状态", "ElementStateVar", "HTML变量", "ElementHtmlVar")
    static PositionOutputs := Map("屏幕坐标X", "ElementXVar", "屏幕坐标Y", "ElementYVar", "窗口坐标X", "ElementPageXVar", "窗口坐标Y", "ElementPageYVar", "宽度变量", "ElementWidthVar", "高度变量", "ElementHeightVar")
    static IsRead(action) => action == "元素信息" || action == "元素位置/宽高"
    static Outputs(action) => action == "元素信息" ? this.InfoOutputs : this.PositionOutputs

    ; 按指令登记来源，重命名输出变量或修改类型时替换旧记录。
    static RegisterReferenceSource(cmd, data) {
        if (!MySoftData.HasOwnProp("BrowserElementSources"))
            MySoftData.BrowserElementSources := Map()
        sources := MySoftData.BrowserElementSources
        if (sources.Has(data.SerialStr))
            sources.Delete(data.SerialStr)
        if (cmd == "浏览器" && data.ActionType == "元素信息" && data.ElementRefVar != "")
            sources[data.SerialStr] := {name: data.ElementRefVar, selectorType: data.SelectorType}
    }

    static ReferenceType(reference) {
        if (!RegExMatch(Trim(reference), "^\{([^{}\r\n]+)\}$", &match)
            || !MySoftData.HasOwnProp("BrowserElementSources"))
            return ""
        selectorType := ""
        for _, source in MySoftData.BrowserElementSources {
            if (source.name != match[1])
                continue
            if (selectorType != "" && selectorType != source.selectorType)
                return ""
            selectorType := source.selectorType
        }
        return selectorType == "CSS" || selectorType == "XPath" ? selectorType : ""
    }

    static SelectedTabs() {
        selected := [], port := BrowserUtil.ConnectionPort()
        for hwnd in WinGetList("ahk_class Chrome_WidgetWin_1") {
            if (!BrowserPageInfo.IsBrowser(hwnd) || !BrowserPageInfo.OwnsDebugPort(hwnd, port))
                continue
            try {
                for tab in BrowserPageInfo.Snapshot(hwnd).tabs
                    if (tab.selected)
                        selected.Push(tab.element)
            }
        }
        return selected
    }

    static RestoreTabs(previous, selected) {
        if (previous != "")
            try BrowserUtil.SwitchTab(previous)
        for element in selected
            try BrowserPageInfo.SelectTab(element)
    }

    static MatchTabs(selector, selectorType := "CSS", cancelled := "", targets := "") {
        if (Trim(selector) == "")
            throw ValueError(GetLang("元素选择器不能为空。"))
        BrowserPageInfo.CheckCancelled(cancelled)
        if (!IsObject(targets))
            targets := JSON.parse(BrowserUtil.GetTabs())
        previous := BrowserUtil.GetActiveTabId(), selected := this.SelectedTabs(), matches := []
        try {
            for target in targets {
                BrowserPageInfo.CheckCancelled(cancelled)
                id := target.Has("targetId") ? target["targetId"] : target["id"]
                BrowserUtil.SwitchTab(id)
                info := this.Read({ActionType:"元素信息", TimeoutMs:TimeoutPolicy.DefaultMs, ElementValueVar:"", ElementHtmlVar:""}, selector, selectorType)
                if (info["ElementExistsVar"])
                    matches.Push(id)
            }
            BrowserPageInfo.CheckCancelled(cancelled)
        } finally {
            this.RestoreTabs(previous, selected)
        }
        return matches
    }

    static ReadPageFields(selector, selectorType, fields, port := 9222, cancelled := "") {
        BrowserUtil.EnsureConnection(port)
        selected := this.SelectedTabs()
        matches := this.MatchTabs(selector, selectorType, cancelled)
        if (matches.Length != 1)
            throw TargetError(GetLang(matches.Length ? "匹配到多个标签页，请缩小匹配范围。" : "未找到匹配的标签页。"))
        previous := BrowserUtil.GetActiveTabId(), values := Map()
        try {
            BrowserUtil.SwitchTab(matches[1])
            for field in fields {
                BrowserPageInfo.CheckCancelled(cancelled)
                switch field {
                    case "标签页ID": values[field] := matches[1]
                    case "网址": values[field] := BrowserUtil.GetUrl()
                    case "标题": values[field] := BrowserUtil.GetTitle()
                    case "加载状态":
                        state := BrowserUtil.Evaluate("/^(?:chrome|edge)-error:/.test(document.documentURI) ? 'unreachable' : document.readyState")
                        states := Map("unreachable", "不可访问", "loading", "加载中", "interactive", "可交互", "complete", "加载完成")
                        if (!states.Has(state))
                            throw BrowserPageReadError(GetLang("无法读取网页加载状态。"))
                        values[field] := states[state]
                    default: throw ValueError(GetLang("未知的标签页信息类型。"))
                }
            }
        } finally {
            this.RestoreTabs(previous, selected)
        }
        return values
    }

    static ReadMatched(data, selector, selectorType, cancelled := "") {
        matches := this.MatchTabs(selector, selectorType, cancelled)
        if (matches.Length > 1)
            throw TargetError(GetLang("匹配到多个标签页，请缩小匹配范围。"))
        if (!matches.Length) {
            if (data.ActionType == "元素位置/宽高")
                throw TargetError(GetLang("未找到匹配的网页元素。"))
            return Map("ElementExistsVar", 0, "ElementRefVar", "", "ElementTabIdVar", "", "ElementStateVar", "不可见", "ElementHtmlVar", "", "ElementValueVar", "")
        }
        previous := BrowserUtil.GetActiveTabId(), selected := this.SelectedTabs()
        try {
            BrowserPageInfo.CheckCancelled(cancelled)
            BrowserUtil.SwitchTab(matches[1])
            return this.Read(data, selector, selectorType)
        } finally {
            this.RestoreTabs(previous, selected)
        }
    }

    static Read(data, selector, selectorType) {
        position := BrowserActions.Action(data.ActionType) == "元素位置/宽高"
        args := JSON.stringify([selector, selectorType, position, !position && data.ElementValueVar != "",
            !position && data.ElementHtmlVar != ""], 0)
        result := JSON.parse(BrowserUtil.EvaluateRead("
        (
            (([selector, type, position, readValue, readHtml]) => {
                let el;
                try {
                    el = type.toLowerCase() === 'xpath'
                        ? document.evaluate(selector, document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue
                        : document.querySelector(selector);
                    if (el && el.nodeType !== Node.ELEMENT_NODE)
                        throw new Error('The selector must locate a webpage element.');
                } catch (error) {
                    return JSON.stringify({error: String(error.message)});
                }
                if (!el) return JSON.stringify({ElementExistsVar: 0, ElementRefVar: '', ElementStateVar: '不可见', ElementValueVar: '', ElementHtmlVar: ''});
                const style = getComputedStyle(el);
                const rects = el.getClientRects();
                const visible = style.visibility !== 'hidden' && style.visibility !== 'collapse'
                    && Array.from(rects).some(r => r.width > 0 && r.height > 0);
                const interactive = visible && !el.matches(':disabled') && !el.closest('[inert]')
                    && el.getAttribute('aria-disabled') !== 'true' && style.pointerEvents !== 'none';
                const result = {ElementExistsVar: 1, ElementRefVar: selector, ElementValueVar: '', ElementHtmlVar: readHtml ? el.outerHTML : '',
                    ElementEnabled: !el.matches(':disabled') && !el.closest('[inert]') && el.getAttribute('aria-disabled') !== 'true',
                    ElementStateVar: (interactive ? '可交互' : '不可交互') + '-' + (visible ? '可见' : '不可见')};
                if (readValue) {
                    const state = value => value === 'mixed' ? 0.5 : value === 'true' ? 1 : 0;
                    const role = (el.getAttribute('role') || '').trim().split(/\s+/)[0];
                    const ratio = (value, low, high) => {
                        if (value === null || value === '' || low === null || high === null) return null;
                        const numbers = [value, low, high].map(Number);
                        return numbers.every(Number.isFinite) && numbers[2] > numbers[1]
                            ? Math.max(0, Math.min(1, (numbers[0] - numbers[1]) / (numbers[2] - numbers[1]))) : null;
                    };
                    const read = () => {
                        if (el.matches('input[type=checkbox],input[type=radio]'))
                            return el.type === 'checkbox' && el.indeterminate ? 0.5 : el.checked ? 1 : 0;
                        if (el.hasAttribute('aria-checked')) return state(el.getAttribute('aria-checked'));
                        if (el.hasAttribute('aria-pressed')) return state(el.getAttribute('aria-pressed'));
                        if (el.matches('select'))
                            return el.multiple ? JSON.stringify(Array.from(el.options, (option, index) => option.selected ? index + 1 : 0).filter(Boolean))
                                : el.selectedIndex + 1;
                        if (role === 'combobox' || role === 'listbox') {
                            const ids = (el.getAttribute('aria-controls') || el.getAttribute('aria-owns') || '').split(/\s+/).filter(Boolean);
                            const roots = [el, ...ids.map(id => document.getElementById(id)).filter(Boolean)];
                            const options = Array.from(new Set(roots.flatMap(root => Array.from(root.querySelectorAll('[role=option]')))));
                            if (options.length) {
                                const selected = options.flatMap((option, index) => option.getAttribute('aria-selected') === 'true'
                                    ? [Number(option.getAttribute('aria-posinset')) > 0 ? Number(option.getAttribute('aria-posinset')) : index + 1] : []);
                                return el.getAttribute('aria-multiselectable') === 'true' ? JSON.stringify(selected) : selected[0] ?? 0;
                            }
                        }
                        let range = null;
                        if (el.matches('input[type=range]')) range = ratio(el.value, el.min || 0, el.max || 100);
                        else if (el.matches('progress')) range = ratio(el.value, 0, el.max);
                        else if (el.matches('meter')) range = ratio(el.value, el.min, el.max);
                        else if (el.matches('input[type=number]')) range = ratio(el.value, el.min || null, el.max || null);
                        else if (['slider', 'spinbutton', 'progressbar', 'meter', 'scrollbar'].includes(role))
                            range = ratio(el.getAttribute('aria-valuenow'), el.getAttribute('aria-valuemin') ?? 0, el.getAttribute('aria-valuemax') ?? 100);
                        if (range !== null) return range;
                        if (el.matches('details')) return el.open ? 1 : 0;
                        if (el.hasAttribute('aria-expanded')) return state(el.getAttribute('aria-expanded'));
                        if (el.matches('option')) return el.selected ? 1 : 0;
                        if (el.hasAttribute('aria-selected')) return state(el.getAttribute('aria-selected'));
                        if (el.matches('input,textarea,select,output,progress,meter')) return String(el.value ?? '');
                        if (el.hasAttribute('aria-valuetext')) return el.getAttribute('aria-valuetext');
                        return el.innerText || el.textContent || el.getAttribute('aria-label') || el.getAttribute('alt') || '';
                    };
                    result.ElementValueVar = read();
                    result.ElementValueKind = typeof result.ElementValueVar === "number" ? "number" : "text";
                }
                if (position) {
                    const rect = el.getBoundingClientRect();
                    result.ElementXVar = rect.left + rect.width / 2;
                    result.ElementYVar = rect.top + rect.height / 2;
                    result.ElementPageXVar = result.ElementXVar + window.scrollX;
                    result.ElementPageYVar = result.ElementYVar + window.scrollY;
                    result.ElementWidthVar = rect.width;
                    result.ElementHeightVar = rect.height;
                }
                return JSON.stringify(result);
            })
        )" "(" args ")", Integer(data.TimeoutMs)))
        if (!(result is Map) || !result.Has("ElementExistsVar"))
            throw Error(result is Map && result.Has("error") ? result["error"] : GetLang("无法读取网页元素信息。"))
        if (position && !result["ElementExistsVar"])
            throw TargetError(GetLang("未找到匹配的网页元素。"))
        if (position && data.HasOwnProp("ElementScreenCoords") && data.ElementScreenCoords) {
            geometry := BrowserGeometry.ForActive()
            screen := BrowserGeometry.ToScreen(geometry, Map("x", result["ElementXVar"], "y", result["ElementYVar"]))
            window := BrowserGeometry.ToWindow(geometry, screen)
            result["ElementXVar"] := Round(screen["x"]), result["ElementYVar"] := Round(screen["y"])
            result["ElementPageXVar"] := Round(window["x"]), result["ElementPageYVar"] := Round(window["y"])
            result["ElementWidthVar"] := Round(result["ElementWidthVar"] * geometry.scale)
            result["ElementHeightVar"] := Round(result["ElementHeightVar"] * geometry.scale)
        }
        result["ElementTabIdVar"] := result["ElementExistsVar"] ? BrowserUtil.GetActiveTabId() : ""
        return result
    }
}
