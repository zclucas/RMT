#Requires AutoHotkey v2.0

; 每次发送创建一个实例。只有模型提交的检索词进入索引，搜索结果在下一次请求生效。
class AiAgentTools {
    __New() {
        this.active := Map()
        this.recent := Map()
        this.sequence := 0
        this.offered := Map()
        this.catalog := Map()
        this.skills := Map()
        this.access := ""
        this.mcpError := ""
        this.coreTools := AiAgentTools.Core()
        this.encoded := ""
    }

    static Core() {
        static definitions := Map()
        if (definitions.Count)
            return definitions
        query := '[{"name":"query","type":"string","desc":"空格分隔关键词或准确名称","req":true}]'
        for raw in [
            AiAssist._ToolDef("search_tools", "查找并加载具体操作工具，最多返回五项。可按功能、RMT指令名或 MCP 工具名搜索，下一轮直接调用。", query),
            AiAssist._ToolDef("search_skills", "查找技能，传 * 列出前20项。", query),
            AiAssist._ToolDef("read_skill", "按 name 读取技能，reference 可指定返回的参考文件，offset 为已读字符数。", '[{"name":"name","type":"string","req":true},{"name":"reference","type":"string"},{"name":"offset","type":"integer"}]'),
            AiAssist._KnowledgeTool()
        ] {
            fn := JSON.parse(raw, true)["function"]
            definitions[fn["name"]] := fn
        }
        return definitions
    }

    RefreshAccess() {
        key := AiAssist.AccessLabel() "|" MainSoftData.IsDataReport
        if (key != this.access) {
            this.access := key
            this.active.Clear()
            this.recent.Clear()
            this.catalog.Clear()
            this.encoded := ""
        }
    }

    Definitions() {
        this.RefreshAccess()
        if (this.encoded != "")
            return this.encoded
        this.offered := this.coreTools.Clone()
        for name, fn in this.active
            this.offered[name] := fn
        tools := []
        for name, fn in this.offered
            tools.Push(Map("type","function","function",fn))
        this.encoded := JSON.stringify(tools, 0)
        return this.encoded
    }

    ; 这些名称属于工具契约，仅索引模型传给 search_tools 的关键词。
    static ToolName(command) {
        static names := Map("等待","wait","输入文本","type_text","按键","press_keys","移动","mouse_move",
            "点击","mouse_click","拖拽","mouse_drag","截图","screenshot","窗口列表","list_windows",
            "窗口信息","window_info","窗口操作","window_action","激活窗口","activate_window",
            "控件列表","list_controls","控件操作","control_action","搜索图片","find_image","搜索文本","find_text",
            "诊断环境","diagnostics","重试插件","reload_plugin","YOLO训练","train_yolo","YOLO","yolo",
            "Excel读取","read_excel","Excel写入","write_excel","Excel","excel","AI判断","ai_decision",
            "变量","variable","手柄","gamepad","运行","launch","提示","prompt","运算","calculate",
            "文本处理","process_text","数组","array","变量提取","extract_variable","网络请求","http_request",
            "浏览器","browser","进程管理","process","文件读写","file_io","按键检测","key_state",
            "手柄检测","gamepad_state","后台鼠标","background_mouse","翻译","translate","时间","time",
            "输入","input_dialog","等待确定","confirm_dialog","RMT指令","instruction","变量监视","watch_variable",
            "执行记录","execution_history","调试状态","debug_status","调试操作","debug_action")
        if (names.Has(command))
            return "rmt_" names[command]
        id := "rmt"
        loop parse command
            id .= "_" Format("{:x}",Ord(A_LoopField))
        return id
    }

    static Aliases(name) {
        static keywords := Map("rmt_wait","延时 延迟 间隔 暂停 sleep delay duration",
            "rmt_press_keys","键盘 快捷键 组合键 热键 keyboard shortcut hotkey ctrl shift alt",
            "rmt_type_text","键入 输入文字 打字 keyboard input typing text",
            "rmt_launch","打开 启动 open run","rmt_mouse_move","移动鼠标 鼠标移动",
            "rmt_mouse_click","点击鼠标 鼠标点击 单击 双击","rmt_find_image","找图 识图",
            "read_file","读文件 读取文件 查看文件 文件读取 读取文本 读取文本文件 文件内容 文本文件 文件 file",
            "write_file","写文件 写入文件 创建文件 新建文件 保存文件 文件写入 保存文本 写入文本 文本文件 文件 file",
            "list_dir","目录 列目录 列出目录 文件夹 文件列表 列出文件 文件 目录列表 folder directory",
            "run_macro","运行宏 执行宏 启动宏 宏运行 宏执行",
            "macro_run_status","宏运行状态 宏执行状态 查询运行状态",
            "validate_macro","检查宏 校验宏 验证宏 静态检查 宏校验 宏检查",
            "list_instructions","直接指令 指令列表 指令参数 查询指令",
            "rmt_read_excel","读取Excel 读Excel 读取表格 读表格 工作簿",
            "rmt_write_excel","写入Excel 写Excel 写入表格 写表格 工作簿",
            "list_macros","宏列表 所有宏 列出宏 查看宏 触发键 备注 macro-editor",
            "read_macro","读取宏 查看宏 查询宏 宏内容 宏正文 宏详情 触发键 备注 macro-editor",
            "read_macro_step","宏步骤 指令详情 步骤参数",
            "set_macro_step_enabled","启用步骤 跳过步骤 禁用步骤",
            "preview_macro_step_edit","预览步骤 修改步骤 参数预览",
            "apply_macro_step_edit","应用预览 保存步骤","undo_macro_step_edit","撤销修改 撤销步骤",
            "add_macro","创建宏 新增宏 新建宏",
            "update_macro","编辑宏 修改宏 更新宏 修改热键 修改备注 修改触发类型","draw_image","生成图片 绘图 画图 drawing",
            "web_search","搜索引擎 联网搜索 网络搜索","web_fetch","网页 网址 URL")
        return keywords.Get(name,"")
    }

    static LocalCatalog(access) {
        static catalogs := Map()
        if (catalogs.Has(access))
            return catalogs[access].Clone()
        catalog := Map()
        for raw in AiAssist.CatalogTools() {
            fn := JSON.parse(raw, true)["function"]
            name := fn["name"]
            catalog[name] := {label:name, description:fn["description"], fn:fn}
        }
        if (AiAssist.CanRun()) {
            for command, spec in AiDirectControl.Catalog() {
                name := this.ToolName(command)
                catalog[name] := {label:command, description:StrReplace(spec.help, "parameters={data:{字段:值}}", "data={字段:值}"), command:command, spec:spec}
            }
        }
        catalogs[access] := catalog
        return catalog.Clone()
    }

    IndexTools() {
        this.RefreshAccess()
        if (this.catalog.Count)
            return
        this.mcpError := ""
        this.catalog := AiAgentTools.LocalCatalog(this.access)
        ; 内置 MCP 握手推迟到模型首次检索。组件缺失不阻塞本地工具。
        try {
            AiMcp.Ensure()
            for id, schema in AiMcp.schemas {
                name := "mcp_" id
                if (id == "search_knowledge" || this.catalog.Has(name) || (!AiMcp.IsReadTool(id) && !AiAssist.CanWrite()))
                    continue
                this.catalog[name] := {label:name, description:schema.Get("description",""), mcp:id}
            }
        } catch as err {
            this.mcpError := err.Message
        }
    }

    Load(name, entry) {
        if (this.active.Has(name)) {
            this.recent[name] := ++this.sequence
            return
        }
        if (entry.HasOwnProp("command")) {
            command := entry.command
            schema := AiAssist.DirectSchema(command, entry.spec)
            description := entry.description
            ; 原生指令只在命中后展开可覆盖字段，沿用执行端的字段与枚举来源。
            if (entry.spec.fields == "data") {
                try {
                    defaults := AiDirectNative.Defaults(command)
                    choices := Map()
                    try choices := AiInstructionBuilder.Choices(command)
                    ; 直接执行的限制比宏编辑严格，不能将禁止的选项提供给模型。
                    if (command == "浏览器") {
                        if (defaults.Has("JsCode"))
                            defaults.Delete("JsCode")
                        actions := []
                        for action in choices.Get("ActionType",[])
                            if (action != "执行JS" && !InStr(action,"脚本") && !InStr(action,"JavaScript"))
                                actions.Push(action)
                        choices["ActionType"] := actions
                    } else if (command == "网络请求")
                        choices["Method"] := ["GET","POST","PUT","DELETE"]
                    else if (command == "运行")
                        choices["Mode"] := ["不等待"]
                    fields := Map()
                    for key, value in defaults {
                        fields[key] := choices.Has(key) && choices[key] is Array && choices[key].Length
                            ? Map("enum", choices[key]) : Map()
                    }
                    schema["properties"]["data"] := Map("type","object","properties",fields,"additionalProperties",JSON.false)
                    description := StrReplace(description, "先单独查询本指令取得defaults；", "需要默认值时用 list_instructions 查询；")
                }
            }
            fn := Map("name",name,"description",command " " description,"parameters",schema)
        } else if (entry.HasOwnProp("mcp")) {
            ; 适配时不可改变 MCP 缓存中的原始 schema。
            schema := JSON.parse(JSON.stringify(AiMcp.schemas[entry.mcp]["inputSchema"],0), true)
            fn := Map("name",name,"description",entry.description,"parameters",schema)
            AiModelAdapter.AdaptTool(Map("function",fn))
        } else
            fn := entry.fn
        if (this.active.Count >= 10) {
            oldest := this.sequence + 1
            for key, stamp in this.recent {
                if (stamp < oldest)
                    oldest := stamp, oldName := key
            }
            this.active.Delete(oldName)
            this.recent.Delete(oldName)
        }
        this.recent[name] := ++this.sequence
        this.active[name] := fn
        this.encoded := ""
    }

    static Matches(catalog, query, limit) {
        ; 优先准确名称，复合检索词按名称、别名、描述顺序计分。无关工具不补足名额。
        terms := Map()
        for word in StrSplit(query, [" ",",","，","、","+","/",";","；","`t","`n","`r"]) {
            if (word != "")
                terms[StrLower(word)] := true
        }
        hits := []
        for name, entry in catalog {
            score := query == "*" ? 1 : 0
            aliases := AiAgentTools.Aliases(name)
            for term in terms {
                if (name = term || entry.label = term || name = "rmt_" term)
                    score += 100
                else if (StrLen(term) < 2 && Ord(term) < 0x4e00)
                    continue
                else if (InStr(name,term) || InStr(entry.label,term) || InStr(" " aliases " "," " term " "))
                    score += 25
                else if (Ord(term) >= 0x4e00 && InStr(aliases,term))
                    score += 18
                else if (InStr(entry.description,term))
                    score += 8
                else if (StrLen(term) > 2) {
                    ; 连续中文无需预先分词。
                    loop StrLen(term)-1 {
                        pair := SubStr(term,A_Index,2)
                        if (Ord(pair) < 0x4e00)
                            continue
                        if (InStr(entry.label,pair) || InStr(aliases,pair))
                            score += 4
                        else if (InStr(entry.description,pair))
                            score++
                    }
                }
            }
            if (!score)
                continue
            pos := 1
            while (pos <= hits.Length && hits[pos].score >= score)
                pos++
            if (pos <= limit) {
                hits.InsertAt(pos, {name:name,score:score})
                if (hits.Length > limit)
                    hits.Pop()
            }
        }
        return hits
    }

    static SkillRoot() => RmtPaths.App("Plugins\AI\Skills")

    IndexSkills() {
        if (this.skills.Count)
            return
        this.skills["macro-editor"] := {label:"宏编辑", description:"创建、读取、修改和验证 RMT 宏与步骤"}
        this.skills["drawing"] := {label:"绘图", description:"draw_image 图片绘制、图层和几何参数"}
        root := AiAgentTools.SkillRoot()
        if (!DirExist(root) || InStr(FileGetAttrib(root),"L"))
            return
        loop files root "\*", "D" {
            path := A_LoopFileFullPath "\SKILL.md"
            try {
                if (InStr(A_LoopFileAttrib,"L") || !FileExist(path) || InStr(FileGetAttrib(path),"L"))
                    continue
                file := FileOpen(path,"r","UTF-8")
                header := file.Read(2048)
                file.Close()
                if (!RegExMatch(header, "s)^---\R(.*?)\R---(?:\R|$)", &meta)
                    || !RegExMatch(meta[1], "m)^name:[ \t]*([a-z0-9-]{1,64})[ \t]*\r?$", &id)
                    || !RegExMatch(meta[1], "m)^description:[ \t]*([^\r\n]+)", &desc) || this.skills.Has(id[1]))
                    continue
                this.skills[id[1]] := {label:id[1],description:Trim(desc[1]),path:path}
            } catch as err {
                try RMTLogDiag("AI助手", "读取技能索引失败 " err.Message)
            }
        }
    }

    ReadSkill(args) {
        this.IndexSkills()
        name := args["name"]
        if (!this.skills.Has(name))
            throw Error("未知技能，请用 search_skills 查询。")
        references := Map()
        ref := args.Get("reference","")
        if (ref != "" && !this.skills[name].HasOwnProp("path"))
            throw Error("该技能没有独立参考文件。")
        switch name {
            case "macro-editor":
                body := "用 search_tools 加载所需工具。list_macros 定位页签。新增用 add_macro。修改已有宏先 read_macro，再用 update_macro 传 tab、index、item_id 和要改的字段，省略未修改字段。整宏写回用 mcp_build_macro 和完整 commands。"
                    . "单步修改用 read_macro_step、preview_macro_step_edit、apply_macro_step_edit，启用或跳过用 set_macro_step_enabled。修改后回读并 validate_macro。独立配置用 mcp_generate_rmt_config。生成配置不代表授权运行。"
            case "drawing":
                body := AiAssist.DrawingGuide()
            default:
                path := this.skills[name].path
                SplitPath(path, , &dir)
                if (InStr(FileGetAttrib(AiAgentTools.SkillRoot()),"L") || InStr(FileGetAttrib(dir),"L"))
                    throw Error("技能目录已变化。")
                ; 只读索引中的普通 Markdown 文件，绝不拼接模型传入的路径或运行技能脚本。
                refDir := dir "\references"
                if (DirExist(refDir) && !InStr(FileGetAttrib(refDir),"L")) {
                    loop files refDir "\*.md", "F" {
                        if (!InStr(A_LoopFileAttrib,"L"))
                            references[A_LoopFileName] := A_LoopFileFullPath
                    }
                }
                if (ref != "") {
                    ref := StrReplace(ref, "\", "/")
                    if (SubStr(ref,1,11) == "references/")
                        ref := SubStr(ref,12)
                    if (!references.Has(ref))
                        throw Error("参考文件不存在，请先读取技能目录。")
                    path := references[ref]
                }
                if (InStr(FileGetAttrib(path),"L") || FileGetSize(path) > 262144)
                    throw Error("技能文件不可用或超过 256 KiB。")
                body := FileRead(path, "UTF-8")
        }
        offset := args.Get("offset",0)
        if (!IsInteger(offset) || offset < 0 || offset > StrLen(body))
            throw Error("offset 超出技能范围。")
        response := Map("ok",JSON.true,"name",name,"content",SubStr(body,offset+1,4000),
            "next_offset",offset+4000 < StrLen(body) ? offset+4000 : 0)
        if (references.Count && ref == "") {
            response["references"] := []
            for file in references
                response["references"].Push("references/" file)
        }
        return response
    }

    Discover(name, args) {
        if (name == "read_skill")
            return JSON.stringify(this.ReadSkill(args),0)
        query := Trim(args["query"])
        if (query == "" || StrLen(query) > 160)
            throw Error("请提供 1 到 160 字符的简短检索词。")
        tools := name == "search_tools"
        if (tools)
            this.IndexTools()
        else
            this.IndexSkills()
        catalog := tools ? this.catalog : this.skills
        results := []
        hits := AiAgentTools.Matches(catalog, query, tools ? 5 : 20)
        termsCount := StrSplit(query, [" ",",","，","、"]).Length
        for hit in hits {
            if (tools && hits[1].score > hit.score * 4 && termsCount == 1)
                break
            item := catalog[hit.name]
            if (tools)
                this.Load(hit.name,item)
            results.Push(Map("name",hit.name,"label",item.label,"description",SubStr(item.description,1,56)))
        }
        response := Map("ok",JSON.true,"results",results)
        if (tools && this.mcpError != "")
            response["mcp_error"] := this.mcpError
        return JSON.stringify(response,0)
    }

    ; 必须来自本次已发送的工具集合。保留原始 tool_call_id 和模型消息，仅为本地执行还原指令名。
    Resolve(&name, &raw) {
        this.RefreshAccess()
        if (!this.offered.Has(name) || (!this.coreTools.Has(name) && !this.active.Has(name)))
            throw Error("未加载该工具，请调用 search_tools 查看当前权限下可用的函数。")
        args := AiAssist.ParseArguments(raw, true)
        schema := this.offered[name]["parameters"]
        for field in schema.Get("required",[])
            if (!args.Has(field))
                throw Error("缺少工具参数 " field)
        props := schema.Get("properties",Map())
        for key, value in args {
            if (!props.Has(key))
                continue
            kind := props[key].Get("type","")
            if (kind is Array)
                continue
            if ((kind == "string" && Type(value) != "String") || (kind == "integer" && Type(value) != "Integer")
                || (kind == "boolean" && value !== JSON.true && value !== JSON.false)
                || (kind == "object" && !(value is Map))
                || (kind == "array" && !(value is Array) && !(key == "commands" && Type(value) == "String")))
                throw Error("工具参数 " key " 需要 " kind)
        }
        if (!this.coreTools.Has(name)) {
            this.recent[name] := ++this.sequence
            entry := this.catalog[name]
            if (entry.HasOwnProp("command")) {
                for field in args
                    if (!schema["properties"].Has(field))
                        throw Error("未知指令参数 " field)
                args := Map("command",entry.command,"parameters",args)
                name := "execute_instruction"
            } else if (entry.HasOwnProp("mcp") && AiMcp.FastName(name) == "") {
                args := Map("name",entry.mcp,"arguments",args)
                name := "mcp_call"
            }
        }
        ; 调度检查与实际执行使用同一份已校验的参数，不再解析原始输入。
        raw := JSON.stringify(args,0)
        return JSON.parse(raw)
    }
}
