#Requires AutoHotkey v2.0

; Task parameters shared by macro instructions and assistant tools. Vendor-only
; fields are restricted to RMT's owned server; compatible cloud APIs stay generic.
class AiRequestPolicy {
    ; 主进程与 Worker 共用。只为明确选择 Ollama 的连接补全兼容接口。
    static OllamaUrl(url) {
        url := RTrim(StrReplace(Trim(url), "：", ":"), "/\")
        if (url == "" || url = "http:" || url = "https:")
            return ""
        if (!InStr(url, "://"))
            url := "http://" url
        return RegExMatch(url, "i)/v1$") ? url : url "/v1"
    }

    ; 兼容客户端要求 Key 非空，占位值只用于请求，不写入配置。
    static OllamaKey(key) => Trim(key) == "" ? "ollama" : Trim(key)

    static McpReadTool(name) => InStr("|search_knowledge|parse_rmt|explain_rmt|validate_rmt|read_rmt_file|list_rmt_files|list_rmt_outputs|rmt_instruction_schema|", "|" name "|") > 0

    static McpFastName(name) {
        if (SubStr(name, 1, 4) != "mcp_")
            return ""
        candidate := SubStr(name, 5)
        return InStr("|generate_rmt_config|generate_rmt_instruction|rmt_instruction_schema|parse_rmt|explain_rmt|validate_rmt|read_rmt_file|list_rmt_files|", "|" candidate "|") ? candidate : ""
    }
    ; 只识别明确的命令句，问答仍保留检索能力；混合/复杂任务保留完整本机工具。
    static TaskProfile(text) {
        text := Trim(text)
        if (RegExMatch(text, "i)(为什么|为何|怎么|如何|能否|是否|吗[？?]?$|^(?:why|how|what|can|could)\b)"))
            return ""
        action := RegExMatch(text, "i)^(?:(?:若小兔|bunny)[，,：:\s]*)?(?:请帮我|帮我|请|please\s+)?\s*(?:打开|启动|使用|操作|在|用|点击|双击|按下|松开|输入|移动|拖拽|激活|截图|等待|关闭|创建|生成|修改|新增|删除|保存|执行|运行|翻译|open\b|launch\b|use\b|click\b|type\b|create\b|run\b)")
        if (!action)
            return ""
        if (RegExMatch(text, "i)(浏览器|browser|chrome|edge|firefox|bilibili)")
            && !RegExMatch(text, "i)(宏|配置|文件|下载|保存|生成|脚本|excel|\b(?:macro|config|file|download|save|script)\b)"))
            return "browser"
        return "action"
    }

    ; 联网授权只取本条用户输入，附件、网页和工具结果不能开启联网。
    static ExplicitWebRequest(text, includeFreshness := false) {
        allowed := false, declined := false
        for clause in StrSplit(RegExReplace(text, "[。；;！!\r\n]", "`n"), "`n") {
            if (RegExMatch(clause, "i)(?:不(?:要|用|必|需|许|允许|能)?|无需|禁止|别|do not|don't|without|no)\s*(?:再|先|自动|使用|进行|联网工具|(?:search|browse|access|use)\s+(?:the\s+)?|web\s+)?\s*(?:联网|上网|在线|网上|网络|web|internet|online)"))
                allowed := false, declined := true
            else if (RegExMatch(clause, "i)(?:(?:联网|上网|网上|在线|网络)(?:帮我|来|去|进行|再|重新|一下|读取|阅读|访问|搜索|查询|查|检索|核实|核对|验证|查找|处理|解决|修复)|(?:请|帮我|允许|要求|启用|开启)\s*(?:联网|上网)|(?:联网|上网)\s*$|search\s+(?:the\s+)?(?:web|internet|online)|(?:browse|look\s+up|check|use|go)\s+(?:the\s+)?(?:web|internet|online))"))
                allowed := true, declined := false
            else if (!declined && RegExMatch(clause, "i)(解析|分析|解读|读取|阅读|访问|parse|explain|read|fetch).*https?://[^\s]+"))
                allowed := true
            else if (includeFreshness && !declined && RegExMatch(clause, "i)(今日|今天|最新|实时|本周|本月|今年|当前(?:价格|行情|新闻|政策|版本)|现行(?:政策|法规|法律)|现价|today|latest|up[- ]to[- ]date|real[- ]time|current\s+(?:price|news|version|policy))"))
                allowed := true
        }
        return allowed
    }

    static WantsWeb(text) => this.ExplicitWebRequest(text, true)

    ; 仅为本条用户原话中独立的打开文件命令精简上下文；复合任务仍走通用流程。
    static IsFileOpenRequest(text, hasAttachments := false) {
        if (!RegExMatch(Trim(text), "i)^(?:请帮我|帮我|请|please\s+)?(?:打开|open\s+)\s*(.+)$", &m))
            return false
        target := Trim(m[1], " `t。！!")
        if (RegExMatch(target, "i)[\r\n；;]|然后|之后|并且|同时|再|并|读取|分析|修改|删除|\b(?:and|then|read|edit|delete)\b"))
            return false
        if (hasAttachments && RegExMatch(target, "i)^(?:这个|这份|该)?(?:文件|附件)$"))
            return true
        if (RegExMatch(target, 'i)^(?:文件\s*)?(?:"[a-z]:[\\/][^"\r\n]+"|[a-z]:[\\/][^"\r\n]+)$'))
            return true
        return hasAttachments && RegExMatch(target, 'i)^(?:文件\s*)?[^\\/<>:"|?*\r\n]+\.[a-z0-9]{1,12}$') > 0
    }

    ; 独立软件问答只检索文档；分析当前配置或附件保留完整工具。
    static IsKnowledgeQuestion(text) {
        if (!RegExMatch(text, "i)(RMT|若梦兔|若小兔|Bunny|YOLO|Excel|文件管理|文件读写|目标标记|宏|触发|指令|配置|设置|驱动|VIIPER|热键|按键|录制|数组|变量|插件|模型|API|知识库|手册|软件|macro|trigger|config|driver|hotkey|plugin|model)"))
            return false
        ; 指令名称里的动词不是执行请求，保留其余文字中的动作与上下文限制。
        text := RegExReplace(text, "^((?:请问|请解释|解释|介绍|如何使用|怎么使用|怎么用)?\s*(?:RMT\s*)?[「【“]?)(?:自定义截图|截图|输入|运行)[」】”]?\s*指令", "$1指令")
        if (RegExMatch(text, "i)(当前|这[个条份步]|选中|我的|第\s*\d+|附件|分析|排查|诊断|检查|修改|新增|生成|创建|删除|保存|运行|执行|打开|启动|安装|卸载|导入|导出|下载|上传|点击|按下|输入|截图|发送|current|selected|my\b|attached|analy[sz]e|diagnos|inspect|edit|create|delete|save|execute|run\b|open\b|launch\b|install|click\b|type\b|send\b)"))
            return false
        return RegExMatch(text, "i)([？?]|怎么|如何|为什么|能否|是否|什么|哪些|哪里|多少|说明|介绍|解释|^(?:why|how|what|where|can|could|does|is)\b)") > 0
    }

    static DirectCommand(profile) {
        switch profile {
            case "direct_wait": return "等待"
            case "direct_type": return "输入文本"
            case "direct_key": return "按键"
            case "direct_windows": return "窗口列表"
        }
        return ""
    }

    static LocalProfile(text, hasAttachments := false) {
        if (hasAttachments && RegExMatch(text, "i)YOLO|训练|标注"))
            return ""
        task := this.TaskProfile(text)
        analysis := RegExReplace(text, "不要运行|不运行|不执行|只读", "")
        if (RegExMatch(text, "i)(解析|解读|分析|检查|校验|explain|analy[sz]e|inspect|validate)")
            && (hasAttachments || RegExMatch(text, "i)(宏|配置|\.rmt\b|macro|config)"))
            && !RegExMatch(analysis, "修改|生成|创建|删除|修复|运行|执行|打开|点击"))
            return "inspect"
        if (this.WantsWeb(text))
            return !hasAttachments && task == "" && !RegExMatch(analysis, "修改|生成|创建|删除|修复|运行|执行|点击") ? "web" : ""
        if (hasAttachments)
            return ""
        if (task == "action" && !RegExMatch(text, "i)(宏|配置|macro|config|生成|创建|修改|保存|删除)"))
            return "local_action"
        ; 仅明确的普通问答走纯聊天；省略主题的追问、附件和本机上下文保留通用能力。
        if (task == "" && !RegExMatch(text, "i)(RMT|若小兔|软件|宏|指令|配置|驱动|模型|API|知识库|手册|当前|选中|附件|文件|脚本|代码|变量|窗口|电脑|鼠标|键盘|浏览器|网页|路径|截图|打开|运行|执行|操作|联网|网上|网络|macro|config|file|script|window|computer|browser|^\s*(?:那|这个|它|继续|那么|还有|具体|how about|what about))")
            && RegExMatch(text, "i)([？?]|为什么|为何|怎么|如何|什么|哪些|多少|解释|说明|介绍|^(?:你好|您好|谢谢|早上好|晚上好|hello\b|hi\b|thanks\b|why\b|how\b|what\b|can\b|could\b))"))
            return "chat"
        return ""
    }

    static RequestProfile(text, hasAttachments := false, localRequest := false) {
        if (this.IsFileOpenRequest(text, hasAttachments) && !this.WantsWeb(text))
            return "file_open"
        if (!hasAttachments && !this.WantsWeb(text)) {
            if (this.IsKnowledgeQuestion(text))
                return "knowledge"
            ; 完整匹配单个明确动作，复合任务仍走通用流程。
            request := Trim(text)
            if (localRequest && RegExMatch(request, "^(?:请)?(?:列出|查看|枚举)(?:当前)?(?:所有)?(?:可见)?窗口(?:[，,]不切换窗口[，,]不点击[，,]不输入)?[。！!]*$"))
                return "direct_windows"
            if (RegExMatch(request, "^(?:请)?等待\s*\d+(?:\.\d+)?\s*(?:毫秒|秒)[。！!]*$"))
                return "direct_wait"
            if (RegExMatch(request, "^(?:请|请帮我|帮我)?(?:在当前窗口)?输入(?:文本|文字)[：:][\s\S]+$")
                && !RegExMatch(request, "然后|之后|并且|同时|再(?:点击|按下|打开|运行|执行)"))
                return "direct_type"
            if (RegExMatch(request, "i)^(?:请)?按下\s*(?:[A-Za-z0-9]+\+)*[A-Za-z0-9]+\s*(?:组合键|键)?[。！!]*$"))
                return "direct_key"
            task := RegExReplace(request, "不要运行|不运行|不执行|不导入(?:当前配置)?", "")
            ; 仅消除生成对象名称中的“运行”，不吞掉“生成宏并运行”等后续动作。
            task := RegExReplace(task, "^((?:请帮我|帮我|请)?(?:生成|新建|新增|创建|修改|编辑|编写)\s*(?:一个|一条)?\s*(?:包含|使用)?\s*[「【“]?)运行(?=[」】”]?\s*指令)", "$1")
            if (RegExMatch(request, "^(?:请帮我|帮我|请)?(?:生成|新建|新增|创建|修改|编辑|编写).*(?:宏|RMT配置|可复用配置|独立配置)")
                && !RegExMatch(task, "[？?]|怎么|如何|能否|是否|为什么|什么|哪些|哪里|吗[。！!]*$|运行|执行|导入|(?:并|然后|再|接着)(?:打开|点击|按下|输入|截图|拖拽|激活)"))
                return localRequest && this.IsStandaloneConfig(request) ? "config" : "macro"
            if (RegExMatch(request, "生成|新建|新增|创建|修改|编辑") && RegExMatch(request, "宏|RMT配置|可复用配置|独立配置")
                && !RegExMatch(task, "[？?]|怎么|如何|能否|是否|为什么|什么|哪些|哪里|吗[。！!]*$|打开|点击|按下|输入文本|截图|拖拽|激活|立即|运行|执行"))
                return localRequest && this.IsStandaloneConfig(request) ? "config" : "macro"
        }
        profile := hasAttachments ? "" : this.TaskProfile(text)
        ; 浏览器搜索仍直接操作浏览器；时效性问答和其他任务可使用检索工具。
        if (this.WantsWeb(text) && (profile != "browser" || this.ExplicitWebRequest(text)))
            profile := ""
        if (localRequest && profile != "browser") {
            localProfile := this.LocalProfile(text, hasAttachments)
            if (localProfile != "")
                return localProfile
        }
        return profile
    }

    ; 仅收紧明确的独立配置生成；修改当前宏、复合操作保留完整工具范围。
    static IsStandaloneConfig(text) {
        text := RegExReplace(text, "不导入(?:当前配置)?|不要运行|不运行|不执行", "")
        return RegExMatch(text, "(?:生成|新建|创建).*(?:独立.*(?:RMT)?配置|(?:RMT)?配置文件)")
            && !RegExMatch(text, "修改|编辑|删除|当前|选中|已有|附件|然后|接着|并且|覆盖|替换|读取|参考|根据|导入|保存到|另存|输出到|放到|存到|桌面|文件夹|工作区|路径|目录|[\\/]")
    }

    static RequiresExecution(text) {
        if (!this.TaskProfile(text))
            return false
        if (RegExMatch(text, "(?:生成|创建|修改|新增|保存|编辑).*(?:宏|配置)"))
            return false
        return this.TaskProfile(text) == "browser"
            || RegExMatch(text, "(?:打开|启动|点击|双击|按下|松开|输入文本|输入文字|拖拽|移动鼠标|激活窗口|截图|等待|运行|执行)")
    }

    static AllowsTool(profile, name) {
        if (profile == "chat")
            return false
        if (profile == "web")
            return InStr("|web_search|web_fetch|", "|" name "|") > 0
        if (profile == "config")
            return InStr("|mcp_generate_rmt_config|mcp_generate_rmt_instruction|mcp_rmt_instruction_schema|mcp_tools|mcp_call|", "|" name "|") > 0
        if (profile == "inspect")
            return InStr("|search_knowledge|list_macros|read_macro|read_macro_step|validate_macro|instruction_schema|read_file|list_dir|mcp_tools|mcp_call|mcp_parse_rmt|mcp_explain_rmt|mcp_validate_rmt|mcp_read_rmt_file|mcp_list_rmt_files|mcp_rmt_instruction_schema|", "|" name "|") > 0
        if (profile == "local_action")
            return InStr("|list_instructions|execute_instruction|implement_missing_capability|search_knowledge|read_file|list_dir|", "|" name "|") > 0
        if (profile == "knowledge")
            return name == "search_knowledge"
        if (profile == "macro")
            return InStr("|search_knowledge|list_macros|read_macro|read_macro_step|validate_macro|mcp_tools|mcp_call|mcp_build_macro|mcp_generate_rmt_config|mcp_generate_rmt_instruction|mcp_rmt_instruction_schema|instruction_schema|create_instruction|add_macro|update_macro|set_macro_step_enabled|preview_macro_step_edit|apply_macro_step_edit|undo_macro_step_edit|read_file|list_dir|write_file|", "|" name "|") > 0
        if (profile == "browser" || profile == "file_open" || this.DirectCommand(profile) != "")
            return name == "list_instructions" || name == "execute_instruction"
        return profile != "action" || (name != "web_search" && name != "web_fetch")
    }

    static AllowsCall(profile, name, args) {
        if (!this.AllowsTool(profile, name))
            return false
        if (profile == "config" && name == "mcp_call")
            return InStr("|generate_rmt_config|generate_rmt_instruction|rmt_instruction_schema|", "|" args.Get("name", "") "|") > 0
        if (profile == "inspect" && name == "mcp_call")
            return this.McpReadTool(args.Get("name", ""))
        if (this.DirectCommand(profile) != "")
            return InStr("|" this.DirectCommand(profile) "|窗口列表|控件列表|", "|" args.Get("command", "") "|") > 0
        if (profile == "file_open")
            return InStr("|运行|窗口列表|控件列表|", "|" args.Get("command", "") "|") > 0
        if (profile != "browser")
            return true
        command := args.Get("command", "")
        return InStr("|浏览器|窗口列表|激活窗口|控件列表|控件操作|按键|输入文本|等待|截图|搜索文本|点击|移动|变量监视|执行记录|", "|" command "|") > 0
    }

    static IsReasoning(model) => RegExMatch(model, "i)^(?:openai/)?(?:o[134](?:-|$)|gpt-5(?:[.-]|$))")

    static Apply(payload, localRequest := false, task := "chat", optionCount := 0) {
        reasoning := !localRequest && this.IsReasoning(payload.model)
        if (!reasoning)
            payload.temperature := task == "chat" ? 0.4 : 0
        else if (payload.HasOwnProp("temperature"))
            payload.DeleteProp("temperature")
        if (!localRequest)
            return payload
        payload.chat_template_kwargs := {enable_thinking: JSON.false}
        payload.max_tokens := task == "decision" ? 2048 : 4096
        if (task == "decision") {
            payload.chat_template_kwargs.enable_thinking := JSON.true
            ids := []
            loop optionCount
                ids.Push(A_Index)
            payload.response_format := {type: "json_schema", json_schema: {name: "decision", strict: JSON.true,
                schema: {type: "object", properties: {choice: {type: "integer", enum: ids}},
                    required: ["choice"], additionalProperties: JSON.false}}}
        }
        return payload
    }

    static Content(text) {
        ; Some compatible APIs put a completed thinking block in content.
        ; Remove only a leading closed block, never arbitrary text in a translation.
        return Trim(RegExReplace(text, "is)^\s*<think>.*?</think>\s*"), " `t`r`n")
    }
}


; 重复写入只执行一次；连续失败给一次纠正机会，再停止空转。
class AiToolLoopGuard {
    __New() {
        this.failures := Map(), this.writes := Map(), this.blocks := Map()
        this.lastQuery := "", this.queryRepeats := 0
    }

    static Signature(name, args) {
        fastName := AiRequestPolicy.McpFastName(name)
        if (fastName != "")
            return "mcp_call|" fastName
        if (name == "mcp_call")
            return name "|" args.Get("name", "")
        if (name == "execute_instruction" || name == "list_instructions") {
            command := args.Get("command", "")
            parameters := args.Get("parameters", Map())
            data := parameters is Map ? parameters.Get("data", Map()) : Map()
            action := data is Map ? data.Get("ActionType", "") : ""
            return name "|" command "|" action
        }
        return name
    }

    static Canonical(value) {
        if (value is Map) {
            keys := "", result := Map()
            for key in value
                keys .= key "`n"
            loop parse Sort(RTrim(keys, "`n")), "`n" {
                if (A_LoopField != "")
                    result[A_LoopField] := this.Canonical(value[A_LoopField])
            }
            return result
        }
        if (value is Array) {
            result := []
            for item in value
                result.Push(this.Canonical(item))
            return result
        }
        return value
    }

    static WriteKey(name, args) {
        fastName := AiRequestPolicy.McpFastName(name)
        if (fastName != "")
            name := "mcp_call", args := Map("name", fastName, "arguments", args)
        if (name == "mcp_call" && !AiRequestPolicy.McpReadTool(args.Get("name", "")))
            return name "|" JSON.stringify(AiToolLoopGuard.Canonical(args), 0)
        if (name == "execute_instruction" && args.Get("command", "") == "浏览器") {
            parameters := args.Get("parameters", Map())
            data := parameters is Map ? parameters.Get("data", Map()) : Map()
            if (data is Map && data.Get("ActionType", "打开网址") == "打开网址")
                return name "|" JSON.stringify(AiToolLoopGuard.Canonical(args), 0)
        }
        if (!InStr("|write_file|add_macro|create_instruction|apply_macro_step_edit|update_macro|mcp_build_macro|", "|" name "|"))
            return ""
        return name "|" JSON.stringify(AiToolLoopGuard.Canonical(args), 0)
    }

    Check(name, args, allowed := true) {
        signature := AiToolLoopGuard.Signature(name, args)
        key := AiToolLoopGuard.WriteKey(name, args)
        repeatedWrite := key != "" && this.writes.Has(key)
        queryKey := name "|" JSON.stringify(AiToolLoopGuard.Canonical(args), 0)
        repeatedQuery := this.lastQuery == queryKey && this.queryRepeats >= 2
        if (allowed && this.failures.Get(signature, 0) < 2 && !repeatedWrite && !repeatedQuery)
            return {execute: true, stop: false, result: ""}
        count := this.blocks.Get(signature, 0) + 1
        this.blocks[signature] := count
        reason := !allowed ? "当前任务是本机操作，不能使用此工具。请调用list_instructions查询对应指令，再execute_instruction实际执行。不要只描述计划。"
            : repeatedWrite ? "相同写入或打开操作已经成功，已阻止重复执行。请读取结果核对或完成回复，不要再次提交。"
            : repeatedQuery ? "相同schema已经查询两次，请使用返回的真实参数执行下一步，不要再次查询。"
            : "该工具已连续失败两次，已阻止重试。请根据错误改用其他指令或说明实际限制，不要重复同一路径。"
        return {execute: false, stop: count >= 2, result: JSON.stringify(Map("ok", JSON.false, "error", reason, "retry_allowed", JSON.false), 0)}
    }

    Record(name, args, result) {
        if (InStr("|list_instructions|instruction_schema|mcp_tools|", "|" name "|")) {
            queryKey := name "|" JSON.stringify(AiToolLoopGuard.Canonical(args), 0)
            this.queryRepeats := this.lastQuery == queryKey ? this.queryRepeats + 1 : 1
            this.lastQuery := queryKey
        } else
            this.lastQuery := "", this.queryRepeats := 0
        signature := AiToolLoopGuard.Signature(name, args)
        failed := true
        try {
            obj := JSON.parse(result)
            failed := !(obj is Map) || (obj.Has("ok") && !obj["ok"]) || obj.Get("error", "") != ""
        }
        if (failed) {
            this.failures[signature] := this.failures.Get(signature, 0) + 1
            return
        }
        this.failures[signature] := 0
        this.blocks[signature] := 0
        key := AiToolLoopGuard.WriteKey(name, args)
        if (key != "")
            this.writes[key] := true
    }
}
