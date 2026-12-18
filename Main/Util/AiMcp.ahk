#Requires AutoHotkey v2.0

class AiMcp {
    static client := ""
    static path := ""
    static seq := 0
    static schemas := Map()
    static cancelled := false
    static exitBound := false
    static root := ""
    static preparedProfile := ""
    static preparedTools := []

    static IsReadTool(name) => AiRequestPolicy.McpReadTool(name)
    static FastName(name) => AiRequestPolicy.McpFastName(name)

    ; 每轮只预备一次真实MCP schema，直接暴露给模型，省去发现工具的模型往返。
    static Prepare(profile) {
        this.preparedProfile := profile, this.preparedTools := []
        if (profile != "macro" && profile != "config" && profile != "inspect")
            return ""
        try {
            this.Ensure(2000)
            this.preparedProfile := profile
            names := (profile == "macro" || profile == "config") ? ["generate_rmt_config", "generate_rmt_instruction", "rmt_instruction_schema"]
                : ["parse_rmt", "explain_rmt", "validate_rmt", "read_rmt_file", "list_rmt_files", "rmt_instruction_schema"]
            for name in names {
                if (!this.schemas.Has(name) || (!this.IsReadTool(name) && !AiAssist.CanWrite()))
                    continue
                schema := this.schemas[name]
                if (profile == "config" && name == "generate_rmt_config")
                    schema := this.ConfigToolSchema(schema)
                this.preparedTools.Push(JSON.stringify(Map("type", "function", "function", Map("name", "mcp_" name,
                    "description", schema.Get("description", ""), "parameters", schema["inputSchema"])), 0))
            }
            return "`n本轮内置MCP已就绪，真实schema已通过mcp_*工具直接提供，第一优先使用，无需重复mcp_tools或再次查同一schema。mcp_*直接传该工具参数，不包name/arguments。修改当前宏仍用mcp_build_macro写回并核对；读取当前宏用read_macro，不猜ID。"
        } catch as err {
            return "`n本轮MCP预备未成功：" err.Message "。可使用已有原生工具完成支持的任务；不要重复等待或声称已调用MCP。"
        }
    }

    ; 保留MCP真实参数形状。4B要求配置名必填，35B使用MCP已有字符串入口，
    ; 避免嵌套工具语法损坏字段名；完整配置仍由MCP严格解析、生成和校验。
    static ConfigToolSchema(schema) {
        if (MainSoftData.AiModel != "Qwen3.5-4B" && MainSoftData.AiModel != "Qwen4-35B-A3B")
            return schema
        schema := JSON.parse(JSON.stringify(schema, 0), true)
        if (MainSoftData.AiModel == "Qwen3.5-4B") {
            spec := schema["inputSchema"]["properties"]["spec"]
            spec["required"] := ["setting_name", "macros"]
            return schema
        }
        schema["inputSchema"] := Map("type", "object", "properties", Map("spec_json",
            Map("type", "string", "description", "完整spec对象的标准JSON字符串，包含setting_name和macros；用户已指定的配置名必须原样保留。使用双引号。")), "required", ["spec_json"])
        return schema
    }

    static Stop(*) {
        this.cancelled := true
        if (IsObject(this.client))
            try this.client.Stop()
        this.client := "", this.path := "", this.schemas := Map()
        this.preparedProfile := "", this.preparedTools := []
    }

    static BundledPath() => RmtPaths.App("Plugins\RMTMcps\RMTMcps.Core.dll")

    static Ensure(timeout := 10000) {
        if (!AiAssist.CanReadFile())
            throw Error("MCP需要读取权限。")
        path := this.BundledPath()
        path := AiAssist._ResolveUserPath(path, true)
        if (!FileExist(path) || !RegExMatch(path,"i)\.dll$"))
            throw Error("软件自带MCP组件缺失，请修复或重新安装软件包。")
        if (IsObject(this.client) && this.path == path && this.client.Running())
            return
        this.Stop()
        this.cancelled := false
        this.client := GetRmtAssembly().CreateInstance("RMT.AiMcpTransport")
        this.path := path
        SplitPath(path, , &directory)
        root := this.root != "" ? this.root : RmtPaths.App("Cache\AI\MCP")
        DirCreate(RmtPaths.Join(root, "workspaces")), DirCreate(RmtPaths.Join(root, "output"))
        this.client.Start(path,"",directory,RmtPaths.Join(root, "workspaces"),RmtPaths.Join(root, "output"))
        try {
            result := this.Request("initialize",Map("protocolVersion","2024-11-05","capabilities",Map(),"clientInfo",Map("name","RMT-AI","version",RMT_VERSION)),timeout,false)
            if (!result.Has("capabilities") || !result["capabilities"].Has("tools"))
                throw Error("MCP服务未提供指令生成工具。")
            this.client.Send(JSON.stringify(Map("jsonrpc","2.0","method","notifications/initialized"),0))
            this.schemas := Map()
            cursor := ""
            loop 10 {
                page := this.Request("tools/list",cursor == "" ? Map() : Map("cursor",cursor),timeout,false)
                for tool in page.Get("tools",[])
                    this.schemas[tool["name"]] := tool
                cursor := page.Get("nextCursor","")
                if (cursor == "")
                    break
            }
            if (cursor != "")
                throw Error("MCP工具列表过大，请缩小服务范围。")
            ; 宿主提供本地检索，MCP 不需要访问用户目录或接收全部原文。
            this.schemas["search_knowledge"] := Map("name", "search_knowledge", "description", "检索自定义知识库、RMT 知识库和用户手册",
                "inputSchema", Map("type", "object", "required", ["query"], "properties", Map("query", Map("type", "string"))))
            if (!this.exitBound) {
                OnExit(ObjBindMethod(this,"Stop"))
                this.exitBound := true
            }
        } catch as e {
            this.Stop()
            throw e
        }
    }

    static Request(method, parameters, timeout := 30000, writeRequired := true) {
        this.seq += 1
        id := this.seq
        this.client.Send(JSON.stringify(Map("jsonrpc","2.0","id",id,"method",method,"params",parameters),0))
        deadline := A_TickCount + timeout
        loop {
            if (this.cancelled || !AiAssist.CanReadFile() || (writeRequired && !AiAssist.CanWrite()))
                throw Error("MCP请求已取消或权限已撤销。")
            line := String(this.client.TakeLine())
            if (line != "") {
                try packet := JSON.parse(line, method == "tools/list")
                catch
                    continue
                if (Type(packet) != "Map")
                    continue
                if (packet.Has("method")) {
                    if (packet.Has("id"))
                        this.client.Send(JSON.stringify(Map("jsonrpc","2.0","id",packet["id"],"error",Map("code",-32601,"message","Unsupported server request")),0))
                    continue
                }
                if (packet.Get("id",-1) != id)
                    continue
                if (packet.Has("error"))
                    throw Error("MCP请求失败：" JSON.stringify(packet["error"],0))
                if (!packet.Has("result"))
                    throw Error("MCP响应缺少result。")
                return packet["result"]
            }
            if (!this.client.Running())
                throw Error("MCP服务已退出：" this.client.Error())
            if (A_TickCount >= deadline) {
                this.Stop()
                throw Error("MCP请求超时；请改用原生指令生成。")
            }
            Sleep(20)
        }
    }

    static Describe(args := 0) {
        try {
            this.Ensure()
            name := args is Map ? args.Get("name", "") : ""
            tools := Map()
            if (name != "") {
                if (!this.schemas.Has(name))
                    return JSON.stringify(Map("ok",JSON.false,"available",JSON.true,"error","未知MCP工具：" name),0)
                tools[name] := this.schemas[name]
            } else {
                for toolName, schema in this.schemas
                    tools[toolName] := Map("name",toolName,"description",StrSplit(schema.Get("description",""),"`n")[1])
            }
            return JSON.stringify(Map("ok",JSON.true,"available",JSON.true,"tools",tools,
                "schema_lookup","传name查询指定工具的完整schema；mcp_call前先查询对应工具。",
                "guidance","编写当前宏优先mcp_build_macro：自动使用本服务生成、校验并写回目标，保持宏ID及顺序。mcp_call操作独立工作区，不会自动更新当前宏。提示使用type=prompt，config.Type指定软件弹窗、软件气泡、倒计时等，config.Text填写内容。倒计时结束宏用顶层end_commands数组。不可用时才使用原生生成。"),0)
        } catch as e {
            return JSON.stringify(Map("ok",JSON.true,"available",JSON.false,"reason",e.Message,"fallback_tools",["instruction_schema","create_instruction"]),0)
        }
    }

    static Compile(commands) {
        this.Ensure()
        config := MySoftData.CurSettingName
        name := "RMT_AI_" A_TickCount
        spec := Map("setting_name",name,"macros",[Map("module","Normal","commands",commands)])
        reply := this.Request("tools/call",Map("name","generate_rmt_config","arguments",Map("spec",spec)))
        if (reply.Get("isError",false))
            throw Error("MCP生成失败：" JSON.stringify(reply,0))
        generated := ""
        for block in reply.Get("content",[]) {
            if (block.Get("type","") == "text") {
                generated := JSON.parse(block["text"])
                break
            }
        }
        if (Type(generated) != "Map" || !generated.Has("validation") || !generated["validation"].Get("valid",false))
            throw Error("MCP生成结果未通过校验。")
        workspace := generated.Get("workspace_id","")
        if (!RegExMatch(workspace,"^[a-zA-Z0-9_-]+$"))
            throw Error("MCP返回的工作区无效。")
        root := this.root != "" ? this.root : RmtPaths.App("Cache\AI\MCP")
        dir := RmtPaths.Join(root, "workspaces\" workspace "\" name)
        document := TomlUtil_Read(RmtPaths.Join(dir, "MacroFile.toml"))
        macro := ""
        for key, value in TomlUtil_RootMap(RmtPaths.Join(dir, "MacroFile.toml")) {
            if (RegExMatch(key,"^Normal\.[^.]+\.[^.]+$")) {
                macro := TomlUtil_Str(TomlUtil_Table(document,key),"Macro")
                break
            }
        }
        if (macro == "")
            throw Error("MCP没有生成宏指令。")
        replacements := Map(), records := [], seenFiles := Map(), reserved := Map()
        for kind, destination in MySoftData.DataFileMap {
            SplitPath(destination,&filename)
            source := RmtPaths.Join(dir, filename)
            if (!FileExist(source) || seenFiles.Has(source))
                continue
            seenFiles[source] := true
            section := TomlUtil_Table(TomlUtil_Read(source),SettingSection)
            if (!TomlUtil_Valid(section))
                continue
            for key, value in section.tomap() {
                data := JSON.parse(value,,false)
                original := data.SerialStr
                actualKind := MergeUtil.InferSerialType(original)
                if (!MySoftData.DataClassMap.Has(actualKind))
                    throw Error("MCP返回了不支持的指令：" original)
                target := MySoftData.DataFileMap[actualKind]
                if (!SerialMap.Has(actualKind))
                    SerialMap[actualKind] := SerialData(actualKind)
                while (reserved.Has(actualKind SerialMap[actualKind].CurNum)
                    || CfgRead(target,SettingSection,actualKind SerialMap[actualKind].CurNum,"") != "")
                    SerialMap[actualKind].CurNum += 1
                serial := AllocateCommandSerial(actualKind)
                reserved[serial] := true
                replacements[original] := serial
                data.SerialStr := serial
                records.Push({kind:actualKind,data:data,file:target,serial:serial})
            }
        }
        for record in records {
            UpdateConfigInternalRefs(record.data,replacements)
            RestoreCommandDefaults(record.kind,record.data)
            NormalizeCommandData(record.kind,record.data)
            AiInstructionBuilder.Validate(record.kind,record.data)
        }
        if (!AiAssist.CanWrite() || config != MySoftData.CurSettingName)
            throw Error("配置或权限已改变，已放弃MCP生成结果。")
        saved := []
        try {
            for record in records {
                SaveMacroCMDData(record.data)
                saved.Push(record)
                Cfg_FlushFile(record.file)
            }
        } catch as e {
            for record in saved {
                CfgDelete(record.file,SettingSection,record.serial)
                Cfg_FlushFile(record.file)
            }
            throw e
        }
        return RemapCommandSerials(macro,replacements)
    }

    ; 内置助手与MCP共享本机文件，已落盘的生成结果无需再把整个文件送给模型。
    ; 显式export_rmt_file仍保留base64；文件不存在时保留原始交付结果供排查。
    static HostFileResult(result) {
        for block in result.Get("content", []) {
            if (!(block is Map) || block.Get("type", "") != "text")
                continue
            try {
                document := JSON.parse(block["text"])
                if (!(document is Map) || !FileExist(document.Get("output_path", "")))
                    continue
                delivery := document.Get("delivery", "")
                if (!(delivery is Map) || !delivery.Has("base64"))
                    continue
                for key in ["base64", "sandbox_target_path", "do_not_copy", "send_workflow"] {
                    if (delivery.Has(key))
                        delivery.Delete(key)
                }
                delivery["host_file"] := "文件已在本机生成，直接使用output_path提供Markdown链接，无需复制到沙盒。"
                block["text"] := JSON.stringify(document, 0)
            }
        }
        return result
    }

    static Call(args, allowWeb := false) {
        name := args["name"]
        if (!this.IsReadTool(name) && !AiAssist.CanWrite())
            throw Error("MCP生成配置需要写入权限。")
        this.Ensure()
        if (!this.schemas.Has(name))
            throw Error("MCP工具不存在，请先mcp_tools查询实际schema。")
        parameters := args.Get("arguments",Map())
        if (Type(parameters) != "Map")
            throw Error("arguments必须是JSON对象。")
        if (name == "search_knowledge")
            return AiKnowledge.Search(parameters.Get("query", ""))
        if (name == "parse_rmt" && RegExMatch(parameters.Get("source", ""), "i)^https?://")
            && (!MainSoftData.IsDataReport || !allowWeb))
            throw Error("读取网络配置需要开启在线功能，并在本条请求中明确要求联网。可直接解析本地.rmt文件。")
        result := this.Request("tools/call",Map("name",name,"arguments",parameters),30000,!this.IsReadTool(name))
        if (name == "generate_rmt_config" || name == "pack_rmt")
            result := this.HostFileResult(result)
        return JSON.stringify(Map("ok",result.Get("isError",false) ? JSON.false : JSON.true,"mcp_result",result,
            "guidance","检查生成结果与validation；参数或效果不理想时修正参数，或使用instruction_schema/create_instruction生成对应原生指令。"),0)
    }
}
