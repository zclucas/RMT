#Requires AutoHotkey v2.0

class AiMcp {
    static client := ""
    static path := ""
    static seq := 0
    static schemas := Map()
    static cancelled := false
    static exitBound := false
    static root := ""

    static Stop(*) {
        this.cancelled := true
        if (IsObject(this.client))
            try this.client.Stop()
        this.client := "", this.path := "", this.schemas := Map()
    }

    static BundledPath() => A_WorkingDir "\Plugins\RMTMcps\RMTMcps.Core.dll"

    static Ensure() {
        if (!AiAssist.CanWrite())
            throw Error("MCP生成配置需要写入权限。")
        path := this.BundledPath()
        path := AiAssist._ResolveUserPath(path, true)
        if (!FileExist(path) || !RegExMatch(path,"i)\.dll$"))
            throw Error("软件自带MCP组件缺失，请修复或重新安装软件包。")
        if (IsObject(this.client) && this.path == path && this.client.Running())
            return
        this.Stop()
        this.cancelled := false
        this.client := RMT_ASM.CreateInstance("RMT.AiMcpTransport")
        this.path := path
        SplitPath(path, , &directory)
        root := this.root != "" ? this.root : A_WorkingDir "\Cache\AI\MCP"
        DirCreate(root "\workspaces"), DirCreate(root "\output")
        this.client.Start(path,"",directory,root "\workspaces",root "\output")
        try {
            result := this.Request("initialize",Map("protocolVersion","2024-11-05","capabilities",Map(),"clientInfo",Map("name","RMT-AI","version",RMT_VERSION)),10000)
            if (!result.Has("capabilities") || !result["capabilities"].Has("tools"))
                throw Error("MCP服务未提供指令生成工具。")
            this.client.Send(JSON.stringify(Map("jsonrpc","2.0","method","notifications/initialized"),0))
            this.schemas := Map()
            cursor := ""
            loop 10 {
                page := this.Request("tools/list",cursor == "" ? Map() : Map("cursor",cursor),10000)
                for tool in page.Get("tools",[])
                    this.schemas[tool["name"]] := tool
                cursor := page.Get("nextCursor","")
                if (cursor == "")
                    break
            }
            if (cursor != "")
                throw Error("MCP工具列表过大，请缩小服务范围。")
            if (!this.exitBound) {
                OnExit(ObjBindMethod(this,"Stop"))
                this.exitBound := true
            }
        } catch as e {
            this.Stop()
            throw e
        }
    }

    static Request(method, parameters, timeout := 30000) {
        this.seq += 1
        id := this.seq
        this.client.Send(JSON.stringify(Map("jsonrpc","2.0","id",id,"method",method,"params",parameters),0))
        deadline := A_TickCount + timeout
        loop {
            if (this.cancelled || !AiAssist.CanWrite())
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
                "guidance","编写当前宏优先mcp_build_macro：自动使用本服务生成、校验并写回目标，保持宏ID及顺序。mcp_call操作独立工作区，不会自动更新当前宏。弹窗使用type=output、mode=软件弹窗、text=提示文字。不可用时才使用原生生成。"),0)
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
        root := this.root != "" ? this.root : A_WorkingDir "\Cache\AI\MCP"
        dir := root "\workspaces\" workspace "\" name
        document := TomlUtil_Read(dir "\MacroFile.toml")
        macro := ""
        for key, value in TomlUtil_RootMap(dir "\MacroFile.toml") {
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
            source := dir "\" filename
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
                for key in ["base64", "sandbox_target_path", "do_not_copy"] {
                    if (delivery.Has(key))
                        delivery.Delete(key)
                }
                delivery["host_file"] := "文件已在本机生成，直接使用output_path提供Markdown链接，无需复制到沙盒。"
                block["text"] := JSON.stringify(document, 0)
            }
        }
        return result
    }

    static Call(args) {
        if (!AiAssist.CanWrite())
            throw Error("MCP生成配置需要写入权限。")
        this.Ensure()
        name := args["name"]
        if (!this.schemas.Has(name))
            throw Error("MCP工具不存在，请先mcp_tools查询实际schema。")
        parameters := args.Get("arguments",Map())
        if (Type(parameters) != "Map")
            throw Error("arguments必须是JSON对象。")
        if (!AiAssist._NeedApproval("MCP工具：" name "`n" JSON.stringify(parameters,0)))
            throw Error("用户拒绝审批。")
        result := this.Request("tools/call",Map("name",name,"arguments",parameters))
        if (name == "generate_rmt_config" || name == "pack_rmt")
            result := this.HostFileResult(result)
        return JSON.stringify(Map("ok",result.Get("isError",false) ? JSON.false : JSON.true,"mcp_result",result,
            "guidance","检查生成结果与validation；参数或效果不理想时修正参数，或使用instruction_schema/create_instruction生成对应原生指令。"),0)
    }
}
