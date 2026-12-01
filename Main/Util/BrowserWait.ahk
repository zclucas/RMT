#Requires AutoHotkey v2.0

class BrowserWait {
    static Types := ["等待出现", "等待消失", "可见", "不可见", "可用", "禁用", "值变化", "值满足条件", "值不满足条件"]
    static ValueKind(profile) {
        kind := profile.Get("kind", "text")
        return kind == "state" ? "state" : kind == "value" ? profile.Get("subtype", "number") : "text"
    }

    static Execute(data, resolve, cancelled := "") {
        selector := Trim(resolve(data.Selector))
        if (selector == "")
            throw ValueError(GetLang("元素选择器不能为空。"))
        waitType := BrowserActions._Choice(data.WaitType, this.Types)
        baseline := {set: false, value: ""}
        deadline := A_TickCount + data.TimeoutMs
        loop {
            BrowserPageInfo.CheckCancelled(cancelled)
            remaining := deadline - A_TickCount
            if (remaining <= 0)
                throw BrowserTimeoutError(GetLang("等待网页元素超时。"))
            snapshot := this.Snapshot(selector, data.SelectorType, deadline, cancelled,
                waitType == "值变化" || waitType == "值满足条件" || waitType == "值不满足条件")
            BrowserPageInfo.CheckCancelled(cancelled)
            if (A_TickCount >= deadline)
                throw BrowserTimeoutError(GetLang("等待网页元素超时。"))
            if (this.Ready(snapshot, waitType, data, baseline, resolve))
                return true
            remaining := deadline - A_TickCount
            if (remaining > 0)
                Sleep(Min(50, remaining))
        }
    }

    ; 每轮检查当前 CDP 连接中的标签页，结束后恢复原页签。
    static Snapshot(selector, selectorType, deadline, cancelled, readValue) {
        targets := JSON.parse(BrowserUtil.GetTabs())
        previous := BrowserUtil.GetActiveTabId(), selected := BrowserElementInfo.SelectedTabs()
        result := Map("ElementExistsVar", 0), matches := 0
        try {
            for target in targets {
                BrowserPageInfo.CheckCancelled(cancelled)
                remaining := deadline - A_TickCount
                if (remaining <= 0)
                    throw BrowserTimeoutError(GetLang("等待网页元素超时。"))
                id := target.Has("targetId") ? target["targetId"] : target["id"]
                BrowserUtil.SwitchTab(id)
                info := BrowserElementInfo.Read({ActionType: "元素信息", TimeoutMs: remaining,
                    ElementValueVar: readValue ? "value" : "", ElementHtmlVar: ""}, selector, selectorType)
                if (!info["ElementExistsVar"])
                    continue
                if (++matches > 1)
                    throw TargetError(GetLang("匹配到多个标签页，请缩小匹配范围。"))
                result := info
            }
        } finally {
            BrowserElementInfo.RestoreTabs(previous, selected)
        }
        return result
    }

    static Ready(info, waitType, data, baseline, resolve) {
        exists := !!info["ElementExistsVar"]
        if (waitType == "等待消失")
            return !exists
        if (!exists)
            return false
        if (waitType == "等待出现")
            return true
        state := info["ElementStateVar"]
        switch waitType {
            case "可见": return SubStr(state, -2) == "可见" && SubStr(state, -3) != "不可见"
            case "不可见": return SubStr(state, -3) == "不可见"
            case "可用": return !!info["ElementEnabled"]
            case "禁用": return !info["ElementEnabled"]
        }
        value := info["ElementValueVar"]
        if (waitType == "值变化") {
            if (!baseline.set) {
                baseline.set := true, baseline.value := String(value)
                return false
            }
            return !(String(value) == baseline.value)
        }
        matched := WindowControl.MatchWaitConditions(value, data, info.Get("ElementValueKind", "text"), resolve)
        return waitType == "值不满足条件" ? !matched : matched
    }
}
