#Requires AutoHotkey v2.0

class BrowserActions {
    static Names {
        get {
            static names := 0
            if (!names) {
                names := []
                for group in this.Groups {
                    ; 保留旧操作编号，截图仅用于读取已有配置。
                    if (group.name == "页面工具")
                        names.Push("网页截图")
                    for action in group.actions
                        names.Push(action)
                }
                ; 旧指令仍可执行，编辑时归并到交互或修改值表单。
                names.Push("等待元素", "等待文字", "等待加载", "双击", "右键", "滚动至元素", "悬停", "输入", "清空", "选择下拉", "勾选", "鼠标点击", "按键输入", "鼠标移动")
            }
            return names
        }
    }

    static PointModes := ["相对移动", "绝对移动-屏幕", "绝对移动-窗口", "元素匹配"]
    static PointMode(value) => this._Choice(value, ["相对移动", "绝对移动-屏幕", "绝对移动-窗口", "元素匹配", "绝对移动"], "目标点方式")
    static OpenModes := ["默认", "新窗口", "无痕模式"]
    static BrowserTypes := ["默认浏览器", "Chrome", "Edge", "Firefox", "Brave", "Vivaldi", "Opera", "Chromium", "自定义路径"]
    static CurrentTabActions := ["刷新", "后退", "前进", "关闭", "清空缓存"]
    static TabMatchModes := ["标签页ID", "网址", "标题", "正则表达式-网址", "正则表达式-标题", "元素匹配"]
    static CloseTabMatchModes := ["当前标签页", "标签页ID", "网址", "标题", "正则表达式-网址", "正则表达式-标题", "元素匹配"]
    static TabCloseModes := ["匹配标签页", "非匹配标签页"]
    static TabCloseMode(value) => this._Choice(value, this.TabCloseModes, "关闭方式")
    static MatchModes(action) => (action == "关闭标签页" || this.IsInput(action) || this.IsPageTool(action)) ? this.CloseTabMatchModes : this.TabMatchModes
    static IsPageTool(action) => action == "执行JS" || action == "Cookie操作" || action == "Storage操作"
    static MatchesTab(action) => action == "切换标签页" || action == "关闭标签页" || this.IsInput(action) || this.IsPageTool(action)
    static ToolBehaviors(action) => ["get", "getAll", "set", "setAll", "clear"]
    static ToolBehaviorLabel(value) => GetLang(Map("get", "读取", "set", "设置", "clear", "清空", "getAll", "读取所有", "setAll", "设置所有")[value])
    static ToolReads(value) => value == "get" || value == "getAll"
    static SavesResult(action, behavior) => (action != "Cookie操作" && action != "Storage操作") || this.ToolReads(this.ToolBehavior(behavior, action))
    static ToolBehavior(value, action) {
        value := GetLangKey(value)
        value := value == "设置" ? "set" : value == "清空" ? "clear" : value == "读取所有" ? "getAll" : value == "设置所有" ? "setAll" : value
        for choice in this.ToolBehaviors(action)
            if (choice == value)
                return choice
        return "get"
    }
    static ToolResultVar(action) => action == "执行JS" ? "JSResult" : action == "Cookie操作" ? "CookieResult" : "StorageResult"
    static MatchMode(value, action := "关闭标签页") => this._Choice(value, this.MatchModes(action), "标签页匹配方式")
    static Action(value) => this._Choice(value, this.Names, "浏览器操作")
    static BrowserType(value) => this._Choice(value, this.BrowserTypes, "浏览器类型")
    static GetOpenMode(data) => this._Choice(data.OpenMode, this.OpenModes, "打开方式")

    static _Choice(value, choices, label := "浏览器选项") {
        value := GetConfigKey(value, choices)
        for choice in choices
            if (Type(value) == "String" && value == choice)
                return choice
        throw ValueError(GetLang("不支持的") GetLang(label) "：" value)
    }

    static ChoiceIndex(value, choices) {
        value := this._Choice(value, choices)
        for index, choice in choices
            if (value == choice)
                return index - 1
    }

    static ClosesCurrentTabOnly(matchMode, closeMode := "匹配标签页") {
        return GetLangKey(matchMode) == "当前标签页" && GetLangKey(closeMode) == "匹配标签页"
    }

    static RequiresCDP(action, pageField := "网址", matchMode := "", closeMode := "匹配标签页") {
        action := this.Action(action)
        if (matchMode == "元素匹配")
            return true
        if (action == "关闭标签页" && this.ClosesCurrentTabOnly(matchMode, closeMode))
            return false
        return (action == "当前标签页" && pageField == "清空缓存") || (action != "打开网址" && action != "当前标签页"
            && (this.Action(action) != "标签页信息" || pageField == "标签页ID" || pageField == "加载状态"))
    }

    static IsTabAction(action) {
        action := this.Action(action)
        for group in this.Groups {
            if (group.name != "网页")
                continue
            for name in group.actions
                if (name == action)
                    return true
        }
        return false
    }

    static IsInput(action) => action == "鼠标移动" || action == "鼠标拖拽" || action == "鼠标滚轮" || this.IsKey(action)
    static IsKey(action) => action == "按键点击" || action == "按键按下" || action == "按键松开"

    static IsElementClick(action) => action == "点击" || action == "双击" || action == "右键"

    static ClickType(data) => data.ActionType == "双击" ? "左键双击"
        : data.ActionType == "右键" ? "右键单击" : this._Choice(data.ClickType, WindowControl.InteractionTypes, "操作类型")

    static UsesTimeout(action) {
        if (this.IsElementClick(action))
            return false
        static actions := Map(
            "等待条件", true, "打开网址", true, "等待元素", true, "等待文字", true, "等待加载", true,
            "输入", true, "清空", true, "选择下拉", true,
            "勾选", true, "滚动至元素", true, "悬停", true, "执行JS", true)
        return actions.Has(action)
    }

    ; 分组结构定义
    static Groups := [
        {
            name: "网页",
            actions: ["打开网址", "标签页信息", "当前标签页", "切换标签页", "关闭标签页"]
        },
        {
            name: "元素信息",
            actions: ["元素信息", "元素位置/宽高"]
        },
        {
            name: "元素交互",
            actions: ["点击"]
        },
        {
            name: "修改元素值",
            actions: ["修改元素值"]
        },
        {
            name: "键鼠模拟",
            actions: ["鼠标拖拽", "鼠标滚轮", "按键点击", "按键按下", "按键松开"]
        },
        {
            name: "等待条件",
            actions: ["等待条件"]
        },
        {
            name: "页面工具",
            actions: ["执行JS", "Cookie操作", "Storage操作"]
        }
    ]

    static UsesSelector(action) {
        static actions := Map("等待条件", true, "等待元素", true, "等待文字", true, "点击", true, "双击", true, "右键", true,
            "输入", true, "清空", true, "选择下拉", true, "勾选", true, "滚动至元素", true, "悬停", true,
            "元素信息", true, "元素位置/宽高", true, "修改元素值", true)
        return actions.Has(action)
    }

    static UsesTarget(action) {
        if (action == "等待条件" || this.IsInput(action) || action == "元素信息" || action == "元素位置/宽高" || action == "修改元素值" || this.IsElementClick(action))
            return false
        return this.UsesSelector(action) || action == "执行JS" || action == "网页截图"
            || action == "等待加载"
            || action == "鼠标移动" || action == "鼠标点击" || action == "鼠标滚轮"
            || action == "按键输入" || action == "Storage操作" || action == "Cookie操作"
    }
}
