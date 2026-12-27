
    _AiSendTabInput(t) {
        text := ""
        try text := this.ui.Query("AiInput_" t)
        text := Trim(this._AiNormalizeNewlines(text, false), "`n")
        if (text == "" && this._AiAttachList(t).Length < 1)
            return
        if (this._AiAnyBusy()) {
            Toast.Info(GetLang("正在等待上一条回复…"))
            return
        }
        this._CommitAiSettingsForm()
        AiAssist.EnsureDefaults()
        if (!AiAssist.IsConfigured()) {
            Toast.Warning(GetLang(MainSoftData.AiProvider == "local" ? "请先在“模型”页下载本地 AI 模型。" : "请先在设置中填写 API Key、API URL 与模型"))
            AiSettingGui.ShowGui()
            return
        }
        this._aiBusy[t] := true
        if (!IsObject(this._aiCancel))
            this._aiCancel := Map()
        this._aiCancel[t] := false
        if (!IsObject(this._aiEmptyRetry))
            this._aiEmptyRetry := Map()
        this._aiEmptyRetry[t] := false
        this._aiChatTab := t
        ; 发起请求时锁定目标宏和配置，工具轮次不会跟随用户后来切换的选中项。
        this._aiRequestMacro := this._ResolveSideTreeItem(t)
        this._aiRequestConfig := MySoftData.CurSettingName
        AiAssist.SetWriteIntent(text,t,this._aiRequestMacro)
        if (!this.HasOwnProp("_aiWriteRepeats"))
            this._aiWriteRepeats := Map()
        this._aiWriteRepeats[t] := Map()
        if (!IsObject(this._aiToolRound))
            this._aiToolRound := Map()
        this._aiToolRound[t] := 0
        this._aiRequestText := text
        this._aiKnowledgeContext := ""
        this._aiMcpContext := ""
        this._aiDirectStarted := false
        this._aiAllowWeb := AiRequestPolicy.WantsWeb(text)
        attachments := this._AiAttachList(t)
        imagesOnly := attachments.Length > 0
        ; 只授权本轮附件栏中的图片，聊天文本中的 rmtfile 链接不能触发上传。
        this._aiRequestImages := []
        for attachment in attachments {
            if (this._AiIsImageFile(attachment["path"]))
                this._aiRequestImages.Push(attachment["path"])
            else
                imagesOnly := false
        }
        this._aiTaskProfile := AiRequestPolicy.RequestProfile(text, attachments.Length > 0, AiLocalModels.IsEndpoint(MainSoftData.AiApiBaseUrl), imagesOnly)
        this._aiToolGuard := AiToolLoopGuard()
        this._aiNeedsExecute := this._aiTaskProfile != "vision" && this._aiTaskProfile != "drawing" && AiRequestPolicy.RequiresExecution(text)
        this._aiTaskStarted := A_TickCount
        this._AiClearToolNotes(t)
        this._AiSetSendMode(t, true)
        this._AiShowThinking(t, false, GetLang("正在分析你的问题"))
        try this.ui.Update("AiInput_" t, "Text", "")
        try {
            if (AiAssist.CanWriteFile())
                DirCreate(AiAssist.AiWorkspaceRoot())
            attTxt := this._AiConsumeAttachText(t)
            if (attTxt != "")
                text := Trim(text attTxt)
            this._FitAiInput(t)
            try this._AiAppendMsg(t, true, text)
            catch
                this._AiAppendMsg(t, true, this._AiPlainAttachLabel(text))
            try this._AiHistPush(t, "user", text)
            this._aiTaskHistoryStart := this._aiHist[t].Length
        } catch as e {
            this._AiFinishChat(t, "", this._AiErrText(e))
            return
        }
        SetTimer(this.aiStartTick, -30)
    }

    _AiStartChat(*) {
        t := this._aiChatTab
        if (t < 1 || !this._AiIsBusy(t) || this._AiCancelRequested(t))
            return
        try {
            if (this.HasOwnProp("_aiNeedsExecute") && this._aiNeedsExecute && !AiAssist.CanRun()) {
                this._AiFinishChat(t, AiAssist.PermissionText("完全访问"), "")
                return
            }
            if (this._aiTaskProfile == "drawing" && !AiAssist.CanWriteFile()) {
                this._AiFinishChat(t, AiAssist.PermissionText("工作区"), "")
                return
            }
            if (this._aiTaskProfile != "vision" && this._aiTaskProfile != "drawing")
                this._aiKnowledgeContext := AiKnowledge.Context(this._aiRequestText, this._aiHist[t], this._aiTaskProfile)
            this._aiMcpContext := AiMcp.Prepare(this._aiTaskProfile)
            if (this._AiExecuteKnownRequest(t))
                return
            if (this._AiCancelRequested(t))
                return
            msgs := this._AiBuildApiMessages(t)
            this._AiBeginRequest(t, msgs)
            SetTimer(this.aiChatTick, 80)
        } catch as e {
            this._AiFinishChat(t, "", this._AiErrText(e))
        }
    }

    _AiExecuteKnownRequest(t) {
        if (!AiLocalModels.IsEndpoint(MainSoftData.AiApiBaseUrl)
            || this.HasOwnProp("_aiDirectStarted") && this._aiDirectStarted)
            return
        known := AiAssist.KnownToolRequest(this._aiRequestText, this._aiTaskProfile, this.HasOwnProp("_aiAllowWeb") && this._aiAllowWeb, t)
        if (!(known is Map) || AiAssist.ToolRequiredPermission(known["name"], known["args"]) != "")
            return
        this._aiDirectStarted := true
        if (known["name"] == "web_search" || known["name"] == "web_fetch")
            GetRmtAi().PrepareToolRequest()
        result := this._AiRecordKnownTool(t, known["name"], known["args"])
        if (known["name"] == "execute_instruction") {
            packet := JSON.parse(result)
            if (packet.Get("ok", false)) {
                command := known["args"]["command"]
                if (command == "等待" && packet.Get("matched", false))
                    reply := Format(GetLang("等待完成，实际耗时 {} 毫秒。"), packet.Get("elapsed_ms", 0))
                else if (command == "输入文本")
                    reply := GetLang("已提交文本输入。")
                else if (command == "按键")
                    reply := GetLang("已提交按键操作。")
                else if (command == "窗口列表") {
                    windows := packet.Get("windows", [])
                    reply := Format(GetLang("当前可见窗口 {} 个"), windows.Length)
                    quote := Chr(96)
                    for window in windows {
                        title := StrReplace(RegExReplace(window.Get("title", ""), "[\r\n]", " "), quote, "'")
                        process := StrReplace(window.Get("process", ""), quote, "'")
                        reply .= "`n- " quote title quote " (" quote process quote ")"
                    }
                } else
                    return
                this._AiFinishChat(t, reply, "")
                return true
            }
        }
        if (known["name"] == "web_search" || known["name"] == "web_fetch") {
            packet := JSON.parse(result)
            if (!packet.Get("ok", false)) {
                this._AiFinishChat(t, "", GetLang("联网查询失败，未取得可核实的网络资料。") "`n" packet.Get("error", ""))
                return true
            }
        }
        if (known["name"] == "mcp_parse_rmt" && !this._AiCancelRequested(t)) {
            try {
                packet := JSON.parse(result)
                if (!packet.Get("ok", false))
                    return
                for block in packet["mcp_result"].Get("content", []) {
                    if (block.Get("type", "") != "text")
                        continue
                    parsed := JSON.parse(block["text"])
                    if (parsed.Has("workspace_id")) {
                        this._AiRecordKnownTool(t, "mcp_explain_rmt", Map("workspace_id", parsed["workspace_id"]))
                        break
                    }
                }
            }
        }
    }

    _AiRecordKnownTool(t, name, args) {
        id := "rmt_direct_" A_TickCount "_" this._aiHist[t].Length
        argsJson := JSON.stringify(args, 0)
        call := Map("id", id, "type", "function", "function", Map("name", name, "arguments", argsJson))
        this._AiHistPushMap(t, Map("role", "assistant", "content", "", "tool_calls", JSON.stringify([call], 0)))
        this._AiShowThinking(t, true, this._AiToolDoingText(name, argsJson))
        check := this._aiToolGuard.Check(name, args, AiRequestPolicy.AllowsCall(this._aiTaskProfile, name, args))
        if (InStr(name, "_macro") && this.HasOwnProp("_aiRequestConfig") && this._aiRequestConfig != MySoftData.CurSettingName)
            result := '{"ok":false,"error":"当前配置已切换，请在目标配置中重新发送消息"}'
        else
            result := check.execute ? AiAssist.ExecTool(name, argsJson, this.HasOwnProp("_aiAllowWeb") && this._aiAllowWeb) : check.result
        if (check.execute)
            this._aiToolGuard.Record(name, args, result)
        this._AiNoteToolResult(t, name, argsJson, result)
        this._AiHistPushMap(t, Map("role", "tool", "tool_call_id", id, "content", result))
        return result
    }

    _AiPlainAttachLabel(text) {
        t := Trim(RegExReplace(String(text), "\[([^\]]+)\]\(rmtfile:[^)]+\)", "$1"))
        return (t != "") ? t : GetLang("附件")
    }

    _AiBeginRequest(t, messages) {
        if (!this.HasOwnProp("_aiRequestStarted") || !IsObject(this._aiRequestStarted))
            this._aiRequestStarted := Map()
        this._aiRequestStarted[t] := A_TickCount
        this._aiThinkNextPulse := 0
        profile := this.HasOwnProp("_aiTaskProfile") ? this._aiTaskProfile : ""
        allowWeb := this.HasOwnProp("_aiAllowWeb") && this._aiAllowWeb
        ; 空回复重试只整理已有结果，不能让补充提示再次触发执行。
        if (this._AiEmptyRetried(t))
            profile := "chat"
        this._aiToolRequired := AiAssist.RequiresTool(profile, messages, allowWeb, this._aiNeedsExecute)
        AiAssist.BeginChat(messages, , , , profile, allowWeb, this._aiToolRequired)
    }

    _AiErrText(e) {
        errMsg := IsObject(e) && e.HasProp("Message") ? e.Message : String(e)
        if (RegExMatch(errMsg, "HTTP (401|403)\b"))
            errMsg .= "`n" GetLang("请在设置 → 扩展 → 若小兔中核对 API URL 与 API Key，Key 必须属于该接口对应的模型商及套餐。")
        detail := errMsg
        if (IsObject(e) && e.HasProp("File") && e.File != "")
            detail .= "`n" e.File (e.HasProp("Line") ? ":" e.Line : "")
        try RMTLogSys(RMT_LV_WARN, "AI", detail)
        errMsg := RegExReplace(errMsg, "i)^\s*\(0x[0-9a-f]+\)\s*")
        return AiLocalModels.ErrorText(Trim(RegExReplace(errMsg, "i)\s*Source:\s*RMT\s*$")))
    }

    _AiPollChat() {
        t := this._aiChatTab
        if (t < 1) {
            SetTimer(this.aiChatTick, 0)
            return
        }
        if (this._AiCancelRequested(t)) {
            this._AiFinishChat(t, "", "", true)
            return
        }
        st := 0
        try st := AiAssist.ChatState()
        catch {
            this._AiFinishChat(t, "", GetLang("无法读取请求状态"))
            return
        }
        elapsed := this.HasOwnProp("_aiRequestStarted") && this._aiRequestStarted.Has(t)
            ? A_TickCount - this._aiRequestStarted[t] : 0
        preparing := AiAssist.LocalPreparationText()
        if (IsObject(AiAssist.localPending))
            this._aiRequestStarted[t] := A_TickCount
        localRequest := AiAssist.localRequest
        if ((st == 1 && !IsObject(AiAssist.localPending) && elapsed >= (localRequest ? 600000 : 180000)) || (st == 0 && elapsed >= 1500)) {
            AiAssist.CancelChat()
            this._AiFinishChat(t, "", st == 0 ? GetLang("请求已中断，请重新发送任务。") : GetLang("模型响应超时，请检查网络或稍后重试。"))
            return
        }
        if (st == 1) {
            if (preparing != "")
                this._aiThinkDetail[t] := preparing
            else if (this._aiThinkDetail.Has(t) && (this._aiThinkDetail[t] == GetLang("正在准备本地推理组件") || this._aiThinkDetail[t] == GetLang("正在加载本地模型")))
                this._aiThinkDetail[t] := GetLang("正在分析你的问题")
            try this._AiUpdateStream(t)
            if (A_TickCount >= this._aiThinkNextPulse) {
                this._AiPulseThinking(t)
                this._aiThinkNextPulse := A_TickCount + 400
            }
            return
        }
        if (st == 0) {
            ; 保留短暂状态切换窗口；异常空闲由上方兜底结束，不能永久占用 busy。
            return
        }
        ; Stop polling while synchronous tools are running.
        ; The next request installs its own poll timer after the tool batch ends.
        SetTimer(this.aiChatTick, 0)
        reply := ""
        errMsg := ""
        try RMTLogDiag("AI耗时", "模型请求完成 round=" this._aiToolRound.Get(t, 0) " elapsed_ms=" elapsed, RMT_LV_INFO)
        try reply := AiAssist.TakeChat()
        catch as e
            errMsg := this._AiErrText(e)
        if (errMsg == "") {
            this._aiExecutingTools := true
            try {
                if (this._AiRunToolsAndResumeChat(t, reply))
                    return
            } catch as e {
                errMsg := this._AiErrText(e)
            } finally {
                this._aiExecutingTools := false
            }
        }
        this._AiFinishChat(t, reply, errMsg)
    }

    _AiWriteCallKey(name, args) {
        if (name != "update_macro" && name != "mcp_build_macro")
            return ""
        try args := JSON.stringify(JSON.parse(args),0)
        return "macro-write|" args
    }

    ; 返回 true 表示已接管本轮，调用者应等待下一轮或由这里结束对话。
    _AiRunToolsAndResumeChat(t, reply) {
        payload := AiAssist.ParseToolPayload(reply)
        calls := (IsObject(payload) && payload.Has("calls") && Type(payload["calls"]) = "Array") ? payload["calls"] : []
        if (calls.Length < 1) {
            if (this._aiToolRequired) {
                this._AiFinishChat(t, GetLang("模型未返回所需工具调用，任务尚未完成，请重试。"), "")
                return true
            }
            return false
        }
        if (this._AiEmptyRetried(t)) {
            this._AiFinishChat(t, "", "")
            return true
        }
        if (!IsObject(this._aiToolRound))
            this._aiToolRound := Map()
        rnd := this._aiToolRound.Has(t) ? Integer(this._aiToolRound[t]) : 0
        if (this._AiCancelRequested(t))
            return false
        if (this._aiTaskProfile == "drawing" && (calls.Length != 1 || calls[1].Get("name","") != "draw_image")) {
            this._AiFinishChat(t, GetLang("模型未返回所需工具调用，任务尚未完成，请重试。"), "")
            return true
        }
        if (rnd >= 64) {
            this._aiToolRound[t] := 0
            this._AiFinishChat(t, GetLang("本轮已达到64轮工具调用，请检查已完成结果后继续。"), "")
            return true
        }
        if (!this.HasOwnProp("_aiWriteRepeats"))
            this._aiWriteRepeats := Map()
        if (!this._aiWriteRepeats.Has(t))
            this._aiWriteRepeats[t] := Map()
        for call in calls {
            key := this._AiWriteCallKey(call.Get("name",""),call.Get("arguments","{}"))
            if (key == "")
                continue
            count := this._aiWriteRepeats[t].Get(key,0) + 1
            this._aiWriteRepeats[t][key] := count
            if (count >= 4) {
                this._AiFinishChat(t,GetLang("模型反复提交相同修改，任务已停止。已保存的修改会保留，请核对后重试。"),"")
                return true
            }
        }
        this._aiToolRound[t] := rnd + 1
        if (!this.HasOwnProp("_aiToolGuard"))
            this._aiToolGuard := AiToolLoopGuard()
        this._AiShowThinking(t, true, GetLang("正在调用工具"))
        content := payload.Has("content") ? String(payload["content"]) : ""
        if (Trim(content) != "")
            this._AiCommitReply(t, content)
        tcParts := ""
        for call in calls {
            if (Type(call) != "Map")
                continue
            cid := call.Has("id") ? String(call["id"]) : ("call_" A_Index)
            name := call.Has("name") ? String(call["name"]) : ""
            args := call.Has("arguments") ? String(call["arguments"]) : "{}"
            if (tcParts != "")
                tcParts .= ","
            tc := Map("id", cid, "type", "function", "function", Map("name", name, "arguments", args))
            if (call.Has("extra_content") && Type(call["extra_content"]) == "Map")
                tc["extra_content"] := call["extra_content"]
            tcParts .= JSON.stringify(tc, 0)
        }
        asst := Map("role", "assistant", "content", content, "tool_calls", "[" tcParts "]")
        reason := AiAssist.ReasoningOf(payload)
        if (reason != "")
            asst["reasoning_content"] := reason
        this._AiHistPushMap(t, asst)
        for callIndex, call in calls {
            if (Type(call) != "Map")
                continue
            cid := call.Has("id") ? String(call["id"]) : ("call_" A_Index)
            name := call.Has("name") ? String(call["name"]) : ""
            args := call.Has("arguments") ? String(call["arguments"]) : "{}"
            parsedArgs := Map()
            try parsedArgs := JSON.parse(args)
            if (!(parsedArgs is Map))
                parsedArgs := Map()
            profile := this.HasOwnProp("_aiTaskProfile") ? this._aiTaskProfile : ""
            check := this._aiToolGuard.Check(name, parsedArgs, AiRequestPolicy.AllowsCall(profile, name, parsedArgs))
            required := AiAssist.ToolRequiredPermission(name, parsedArgs)
            if (required != "")
                check := {execute: false, stop: false, result: AiAssist.PermissionResult(required)}
            if (check.stop) {
                this._AiClosePendingTools(t, calls, callIndex, check.result)
                try RMTLogDiag("AI工具", "重复调用已停止 tool=" name " round=" (rnd + 1), RMT_LV_WARN)
                this._AiFinishChat(t, GetLang("模型反复调用相同工具且未取得进展，任务已停止。请检查结果后重试。"), "")
                return true
            }
            toolStarted := A_TickCount
            this._AiShowThinking(t, true, this._AiToolDoingText(name, args))
            if (this._AiCancelRequested(t))
                result := "Cancelled by user"
            else if (InStr(name, "_macro") && this._aiRequestConfig != MySoftData.CurSettingName)
                result := '{"ok":false,"error":"当前配置已切换，请在目标配置中重新发送消息"}'
            else if ((key := this._AiWriteCallKey(name,args)) != "" && this._aiWriteRepeats[t].Get(key,0) > 2)
                result := '{"ok":false,"error":"相同修改已提交两次，禁止重复写入。请read_macro核对；缺少步骤时调整commands，优先使用MCP，不要再次提交相同参数。"}'
            else if (!check.execute)
                result := check.result
            else
                result := AiAssist.ExecTool(name, args, this.HasOwnProp("_aiAllowWeb") && this._aiAllowWeb)
            if (check.execute)
                this._aiToolGuard.Record(name, parsedArgs, result)
            try RMTLogDiag("AI耗时", "工具完成 tool=" name " round=" (rnd + 1) " elapsed_ms=" (A_TickCount - toolStarted) " executed=" check.execute, RMT_LV_INFO)
            this._AiNoteToolResult(t, name, args, result)
            this._AiHistPushMap(t, Map("role", "tool", "content", result, "tool_call_id", cid))
            denied := ""
            try {
                outcome := JSON.parse(result)
                if (outcome is Map) {
                    if (outcome.Get("error_code", "") == "permission_denied")
                        denied := AiAssist.PermissionText(outcome["required_permission"])
                    else if (outcome.Get("error_code", "") == "system_permission_denied" || outcome.Get("error_code", "") == "network_not_requested")
                        denied := outcome["error"]
                }
            }
            if (denied != "") {
                this._AiClosePendingTools(t, calls, callIndex + 1, result)
                this._AiFinishChat(t, denied, "")
                return true
            }
        }
        if (this._AiCancelRequested(t))
            return false
        ; 图片只展示工具实际生成的文件，不依赖模型再次抄写路径。
        if (profile == "drawing") {
            packet := JSON.parse(result)
            if (packet.Get("ok", false) && FileExist(packet["path"])) {
                this._AiFinishChat(t, "![" GetLang("图片") "](" RmtPaths.ChatLink(packet["path"]) ")", "")
                return true
            }
            if (rnd >= 1) {
                this._AiFinishChat(t, "", packet.Get("error", GetLang("工具失败")))
                return true
            }
        }
        this._AiShowThinking(t, false, GetLang("正在根据工具结果继续思考"))
        try {
            msgs := this._AiBuildApiMessages(t)
            this._AiBeginRequest(t, msgs)
            SetTimer(this.aiChatTick, 80)
            return true
        } catch as e {
            this._AiFinishChat(t, "", this._AiErrText(e))
            return true
        }
    }

    _AiClosePendingTools(t, calls, start, result) {
        loop Max(0, calls.Length - start + 1) {
            pendingCall := calls[start + A_Index - 1]
            if (pendingCall is Map)
                this._AiHistPushMap(t, Map("role", "tool", "content", result,
                    "tool_call_id", pendingCall.Get("id", "call_" (start + A_Index - 1))))
        }
    }

    _AiFinishChat(t, reply, errMsg, cancelled := false) {
        if (this.HasOwnProp("_aiTaskStarted"))
            try RMTLogDiag("AI耗时", "任务结束 rounds=" this._aiToolRound.Get(t, 0) " elapsed_ms=" (A_TickCount - this._aiTaskStarted) " cancelled=" cancelled, RMT_LV_INFO)
        SetTimer(this.aiChatTick, 0)
        if (!IsObject(this._aiBusy))
            this._aiBusy := Map()
        if (cancelled || this._AiCancelRequested(t)) {
            this._aiBusy[t] := false
            if (!IsObject(this._aiCancel))
                this._aiCancel := Map()
            this._aiCancel[t] := false
            if (IsObject(this._aiToolRound) && this._aiToolRound.Has(t))
                this._aiToolRound[t] := 0
            this._AiSetSendMode(t, false)
            this._AiHideThinking(t)
            msg := GetLang("（已取消）")
            if (this._aiStream.Has(t) && this._aiStream[t].text != "")
                msg := this._aiStream[t].text "`n`n" msg
            this._AiCommitReply(t, msg)
            try this._AiHistPush(t, "assistant", msg)
            this._AiClearToolNotes(t)
            return
        }
        if (errMsg != "") {
            this._aiBusy[t] := false
            if (IsObject(this._aiToolRound) && this._aiToolRound.Has(t))
                this._aiToolRound[t] := 0
            this._AiSetSendMode(t, false)
            this._AiHideThinking(t)
            fail := GetLang("请求失败") "：`n" errMsg
            if (this._aiStream.Has(t) && this._aiStream[t].text != "")
                fail := this._aiStream[t].text "`n`n" fail
            this._AiCommitReply(t, fail)
            try this._AiHistPush(t, "assistant", fail)
            this._AiClearToolNotes(t)
            return
        }
        payload := AiAssist.ParseToolPayload(reply)
        reason := ""
        if (IsObject(payload) && payload.Has("content"))
            reply := String(payload["content"])
        if (IsObject(payload))
            reason := AiAssist.ReasoningOf(payload)
        reply := Trim(reply)
        if (reply == "")
            reply := Trim(this._AiComposeToolReply(t))
        if (reply == "" && !this._AiEmptyRetried(t)) {
            this._AiRetryEmptyReply(t)
            return
        }
        this._aiBusy[t] := false
        if (IsObject(this._aiToolRound) && this._aiToolRound.Has(t))
            this._aiToolRound[t] := 0
        this._AiSetSendMode(t, false)
        this._AiHideThinking(t)
        if (reply == "")
            reply := GetLang("这次没有生成说明。请再试一次，或把目标宏说得更具体（例如 1:2、触发键、要做的动作）。")
        else if (this._AiHasPermissionFail(t) && !InStr(reply, "写入权限") && !InStr(reply, "完全访问")) {
            extra := this._AiComposeToolFailReply(t)
            if (extra != "")
                reply .= "`n`n" extra
        }
        asst := Map("role", "assistant", "content", reply)
        if (reason != "")
            asst["reasoning_content"] := reason
        try this._AiHistPushMap(t, asst)
        this._AiCommitReply(t, reply)
        this._AiClearToolNotes(t)
        if (IsObject(this._aiEmptyRetry))
            this._aiEmptyRetry[t] := false
    }

    _AiAnyBusy() {
        if (IsObject(this._aiBusy)) {
            for tab, busy in this._aiBusy {
                if (busy)
                    return true
            }
        }
        return false
    }

    _AiIsBusy(t) {
        return IsObject(this._aiBusy) && this._aiBusy.Has(t) && this._aiBusy[t]
    }

    _AiCancelRequested(t) {
        return IsObject(this._aiCancel) && this._aiCancel.Has(t) && this._aiCancel[t]
    }

    _AiCancelFromUser(t) {
        if (!this._AiIsBusy(t))
            return
        SetTimer(this.aiStartTick, 0)
        if (!IsObject(this._aiCancel))
            this._aiCancel := Map()
        this._aiCancel[t] := true
        this._aiChatTab := t
        AiAssist.CancelChat()
        if (this.HasOwnProp("_aiExecutingTools") && this._aiExecutingTools)
            return
        this._AiFinishChat(t, "", "", true)
    }

    _AiSetSendMode(t, busy) {
        glyph := busy ? Chr(0xE769) : Chr(0xE724)
        tip := busy ? GetLang("取消") : "Enter：" GetLang("发送")
        try this.ui.Update("AiSend_" t, "Content", glyph)
        try this.ui.Update("AiSend_" t, "ToolTip", tip)
        try this.ui.Update("AiSend_" t, "IsEnabled", "True")
    }

    _AiEmptyRetried(t) {
        return IsObject(this._aiEmptyRetry) && this._aiEmptyRetry.Has(t) && this._aiEmptyRetry[t]
    }

    _AiRetryEmptyReply(t) {
        if (!IsObject(this._aiEmptyRetry))
            this._aiEmptyRetry := Map()
        this._aiEmptyRetry[t] := true
        this._aiBusy[t] := true
        this._aiChatTab := t
        this._AiSetSendMode(t, true)
        this._AiShowThinking(t, false, GetLang("正在整理回复"))
        this._AiHistPush(t, "user", "请用中文说明刚才的结果或无法完成的原因，不要空回复。")
        try {
            msgs := this._AiBuildApiMessages(t)
            this._AiBeginRequest(t, msgs)
            SetTimer(this.aiChatTick, 80)
        } catch as e {
            this._AiFinishChat(t, "", this._AiErrText(e))
        }
    }

    _AiThinkLabel(t) {
        if (IsObject(this._aiThinkDetail) && this._aiThinkDetail.Has(t) && Trim(this._aiThinkDetail[t]) != "")
            return this._aiThinkDetail[t]
        if (IsObject(this._aiThinkMode) && this._aiThinkMode.Has(t) && this._aiThinkMode[t] = "edit")
            return GetLang("正在编辑")
        return GetLang("正在思考")
    }

    _AiShowThinking(t, editing := false, detail := "") {
        if (!IsObject(this._aiThinkPhase))
            this._aiThinkPhase := Map()
        if (!IsObject(this._aiThinkMode))
            this._aiThinkMode := Map()
        if (!IsObject(this._aiThinkDetail))
            this._aiThinkDetail := Map()
        this._aiThinkPhase[t] := 0
        this._aiThinkMode[t] := editing ? "edit" : "think"
        if (detail != "")
            this._aiThinkDetail[t] := detail
        else if (!this._aiThinkDetail.Has(t) || this._aiThinkDetail[t] == "")
            this._aiThinkDetail[t] := editing ? GetLang("正在编辑") : GetLang("正在思考")
        try this.ui.Update("AiThinkTxt_" t, "Text", this._AiThinkLabel(t) "…")
        try this.ui.Update("AiThinkTxt_" t, "Visibility", "Visible")
    }

    _AiPulseThinking(t) {
        if (!IsObject(this._aiThinkPhase))
            this._aiThinkPhase := Map()
        phase := this._aiThinkPhase.Has(t) ? Integer(this._aiThinkPhase[t]) : 0
        phase := Mod(phase + 1, 4)
        this._aiThinkPhase[t] := phase
        dots := ""
        loop phase
            dots .= "."
        if (dots == "")
            dots := "…"
        try this.ui.Update("AiThinkTxt_" t, "Text", this._AiThinkLabel(t) dots)
        if (this.HasOwnProp("_aiRequestStarted") && this._aiRequestStarted.Has(t)) {
            seconds := (A_TickCount - this._aiRequestStarted[t]) // 1000
            if (seconds >= 10) {
                label := this._AiThinkLabel(t) "（" seconds "s）"
                try this.ui.Update("AiThinkTxt_" t, "Text", label dots)
            }
        }
    }

    _AiHideThinking(t) {
        if (IsObject(this._aiThinkMode) && this._aiThinkMode.Has(t))
            this._aiThinkMode[t] := "think"
        if (IsObject(this._aiThinkDetail) && this._aiThinkDetail.Has(t))
            this._aiThinkDetail[t] := ""
        try this.ui.Update("AiThinkTxt_" t, "Visibility", "Collapsed")
    }

    _AiToolArgPath(argsJson) {
        try {
            obj := JSON.parse(argsJson)
            if (Type(obj) = "Map") {
                if (obj.Has("path") && Trim(String(obj["path"])) != "")
                    return String(obj["path"])
                if (obj.Has("command") && Trim(String(obj["command"])) != "")
                    return String(obj["command"])
            }
        } catch as e {
            try RMTLogDiag("AI助手", "解析命令参数失败: " e.Message)
        }
        return ""
    }

    _AiToolDoingText(name, argsJson) {
        if (AiMcp.FastName(name) != "")
            return GetLang("正在调用") " MCP"
        path := this._AiToolArgPath(argsJson)
        SplitPath(path, &fn)
        switch name {
            case "write_file":
                return GetLang("正在写入文件") (fn != "" ? "：" fn : "")
            case "read_file":
                return GetLang("正在读取文件") (fn != "" ? "：" fn : "")
            case "list_dir":
                return GetLang("正在列出目录") (path != "" ? "：" path : "")
            case "run_command":
                return GetLang("正在执行命令")
            case "list_instructions":
                return GetLang("正在查询指令参数")
            case "execute_instruction":
                return GetLang("正在直接执行指令") (path != "" ? "：" path : "")
            case "run_script":
                return GetLang("正在运行脚本") (fn != "" ? "：" fn : "")
            case "update_macro", "mcp_build_macro", "set_macro_step_enabled", "apply_macro_step_edit", "undo_macro_step_edit":
                return GetLang("正在修改宏")
            case "add_macro":
                return GetLang("正在新增宏")
            case "list_macros":
                return GetLang("正在查看宏列表")
            case "read_macro", "read_macro_step":
                return GetLang("正在读取宏")
            case "preview_macro_step_edit":
                return GetLang("正在生成修改预览")
            case "validate_macro":
                return GetLang("正在校验宏")
            default:
                return GetLang("正在调用") " " name
        }
    }

    _AiNoteToolResult(t, name, argsJson, result) {
        if (!IsObject(this._aiToolNotes))
            this._aiToolNotes := Map()
        if (!this._aiToolNotes.Has(t))
            this._aiToolNotes[t] := []
        ok := true
        err := ""
        summary := "", required := ""
        try {
            obj := JSON.parse(result)
            if (Type(obj) = "Map") {
                if (obj.Has("ok") && !obj["ok"])
                    ok := false
                if (obj.Has("error"))
                    err := String(obj["error"])
                required := obj.Get("required_permission", "")
                if (ok && name = "validate_macro")
                    summary := AiMacroValidation.FormatReport(obj)
                else if (ok && name = "execute_instruction") {
                    summary := obj.Get("command", "") "：" (obj.Get("timed_out", false) ? GetLang("等待超时，条件未满足") : GetLang("已执行"))
                    if (obj.Get("timed_out", false)) {
                        ok := false
                        err := GetLang("等待超时，条件未满足")
                    }
                    if (obj.Has("value"))
                        summary .= "，" String(obj["value"])
                    if (obj.Has("path"))
                        summary .= "`n" String(obj["path"])
                }
                else if (ok && name = "preview_macro_step_edit") {
                    summary := obj.Get("changed", false) ? GetLang("预览已生成，尚未保存。") : GetLang("参数没有变化。")
                    for change in obj.Get("changes", [])
                        summary .= "`n`n" change["field"] "："
                            . JSON.stringify(change["before"], 0) " → " JSON.stringify(change["after"], 0)
                }
            }
        } catch as e {
            try RMTLogDiag("AI助手", "解析工具参数路径失败: " e.Message)
        }
        path := this._AiToolArgPath(argsJson)
        this._aiToolNotes[t].Push(Map("name", name, "ok", ok, "error", err, "path", path, "summary", summary, "required_permission", required))
        if (!ok && err != "")
            this._AiShowThinking(t, true, GetLang("工具失败") "：" this._AiShortErr(err))
    }

    _AiShortErr(err) {
        e := Trim(RegExReplace(String(err), "[\r\n]+", " "))
        if (StrLen(e) > 48)
            return SubStr(e, 1, 48) "…"
        return e
    }

    _AiHasPermissionFail(t) {
        if (!IsObject(this._aiToolNotes) || !this._aiToolNotes.Has(t))
            return false
        for n in this._aiToolNotes[t] {
            if (Type(n) != "Map" || !n.Has("error"))
                continue
            if (n.Get("required_permission", "") != "")
                return true
        }
        return false
    }

    _AiComposeToolReply(t) {
        fail := this._AiComposeToolFailReply(t)
        if (fail != "")
            return fail
        if (!IsObject(this._aiToolNotes) || !this._aiToolNotes.Has(t))
            return ""
        okN := 0
        failN := 0
        done := ""
        summaries := ""
        firstError := ""
        for n in this._aiToolNotes[t] {
            if (Type(n) != "Map")
                continue
            nm := n.Has("name") ? String(n["name"]) : ""
            if (n.Has("ok") && n["ok"]) {
                okN += 1
                if (nm = "undo_macro_step_edit")
                    done := GetLang("已撤销参数修改")
                else if (nm = "update_macro" || nm = "mcp_build_macro" || nm = "set_macro_step_enabled" || nm = "apply_macro_step_edit")
                    done := GetLang("已按你的要求改好对应宏")
                else if (nm = "add_macro" && done == "")
                    done := GetLang("已新增宏")
                if (n.Get("summary", "") != "")
                    summaries .= (summaries == "" ? "" : "`n`n") n["summary"]
            } else {
                failN += 1
                if (firstError == "" && n.Get("error", "") != "")
                    firstError := n["error"]
            }
        }
        if (okN < 1 && failN < 1)
            return ""
        if (okN > 0 && failN < 1)
            return done != "" ? done "。" : (summaries != "" ? summaries : GetLang("操作已完成") "。")
        if (firstError != "")
            return (summaries != "" ? summaries "`n`n" : "") GetLang("工具失败") "：" firstError
        if (okN > 0)
            return GetLang("部分操作已完成，另有步骤失败。请换种说法再试，或检查目标宏是否存在。")
        return GetLang("操作未成功。请检查目标宏是否存在，或把页签和序号说得更具体。")
    }

    _AiComposeToolFailReply(t) {
        if (!this._AiHasPermissionFail(t))
            return ""
        lines := []
        required := AiAssist.CanWrite() ? "完全访问" : "工作区"
        for note in this._aiToolNotes[t] {
            if (note is Map && note.Get("required_permission", "") != "") {
                required := note["required_permission"]
                break
            }
        }
        lines.Push(AiAssist.PermissionText(required))
        seen := Map()
        for n in this._aiToolNotes[t] {
            if (Type(n) != "Map" || (n.Has("ok") && n["ok"]))
                continue
            p := n.Has("path") ? Trim(n["path"]) : ""
            if (p != "" && !seen.Has(p)) {
                seen[p] := true
                lines.Push("")
                fence := Chr(96) Chr(96) Chr(96)
                lines.Push(GetLang("目标："))
                lines.Push(fence)
                lines.Push(p)
                lines.Push(fence)
            }
        }
        out := ""
        for line in lines
            out .= (out == "" ? "" : "`n") line
        return out
    }

    _AiClearToolNotes(t) {
        if (IsObject(this._aiToolNotes) && this._aiToolNotes.Has(t))
            this._aiToolNotes[t] := []
    }
