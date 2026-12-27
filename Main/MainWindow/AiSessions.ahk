
    _AiHistPush(t, role, content) {
        this._AiHistPushMap(t, Map("role", role, "content", content))
    }

    _AiHistPushMap(t, m) {
        if (!IsObject(this._aiHist))
            this._aiHist := Map()
        if (!this._aiHist.Has(t))
            this._aiHist[t] := []
        this._aiHist[t].Push(m)
        ; 同一轮的用户、工具和助手消息合并保存，避免每条都重写历史库。
        this._aiPersistDirty[t] := true
        SetTimer(this.aiPersistTick, -600)
    }

    AiGetSessionId(t) {
        if (!IsObject(this._aiSessionId) || !this._aiSessionId.Has(t))
            return ""
        return String(this._aiSessionId[t])
    }

    ; saveCurrent=true 时先落盘当前会话再清空
    AiNewChat(t, saveCurrent := true, showToast := true) {
        if (this._AiIsBusy(t)) {
            Toast.Info(GetLang("正在等待上一条回复…"))
            return
        }
        t := Integer(t)
        if (t < 1)
            return
        if (saveCurrent)
            this._AiPersistSession(t)
        this._AiClearChatUi(t)
        if (!IsObject(this._aiHist))
            this._aiHist := Map()
        this._aiHist[t] := []
        if (!IsObject(this._aiSessionId))
            this._aiSessionId := Map()
        this._aiSessionId[t] := ""
        if (!IsObject(this._aiSeededTabs))
            this._aiSeededTabs := Map()
        this._aiSeededTabs[t] := true  ; 阻止再次注入演示对话
        if (showToast)
            Toast.Success(GetLang("已新建对话"))
    }

    AiLoadSession(t, id) {
        if (this._AiIsBusy(t)) {
            Toast.Info(GetLang("正在等待上一条回复…"))
            return
        }
        t := Integer(t)
        id := Trim(String(id))
        if (t < 1 || id == "")
            return
        ; 延迟保存尚未落盘时，重新打开当前会话也必须先保存再读取。
        if (this._aiPersistDirty.Has(t))
            this._AiPersistSession(t)
        sess := AiChatStore.Get(id)
        if (!IsObject(sess)) {
            Toast.Warning(GetLang("找不到该对话记录"))
            return
        }
        ; 切换前保存当前（不同会话时）
        curId := this.AiGetSessionId(t)
        if (curId != "" && curId != id)
            this._AiPersistSession(t)
        else if (curId == "" && IsObject(this._aiHist) && this._aiHist.Has(t) && this._aiHist[t].Length > 0)
            this._AiPersistSession(t)

        msgs := []
        if (sess.Has("messages") && Type(sess["messages"]) = "Array") {
            for m in sess["messages"] {
                if (Type(m) != "Map")
                    continue
                role := m.Has("role") ? String(m["role"]) : "user"
                content := m.Has("content") ? String(m["content"]) : ""
                if (role = "system" || (Trim(content) == "" && !m.Has("tool_calls") && role != "tool"))
                    continue
                rec := Map("role", role, "content", content)
                if (m.Has("tool_calls"))
                    rec["tool_calls"] := String(m["tool_calls"])
                if (m.Has("tool_call_id"))
                    rec["tool_call_id"] := String(m["tool_call_id"])
                if (m.Has("reasoning_content") && m["reasoning_content"] != "")
                    rec["reasoning_content"] := String(m["reasoning_content"])
                msgs.Push(rec)
            }
        }
        this._AiClearChatUi(t)
        if (!IsObject(this._aiHist))
            this._aiHist := Map()
        this._aiHist[t] := msgs.Clone()
        if (!IsObject(this._aiSessionId))
            this._aiSessionId := Map()
        this._aiSessionId[t] := id
        if (!IsObject(this._aiSeededTabs))
            this._aiSeededTabs := Map()
        this._aiSeededTabs[t] := true
        this._AiQueueHistory(t, msgs)
        Toast.Success(GetLang("已打开对话"))
    }

    ; 历史独占一个宿主，新消息追加在它之后；加载期间发送也不会穿插乱序。
    _AiQueueHistory(t, messages) {
        visible := []
        for m in messages {
            if (m.Has("role") && m.Has("content") && (m["role"] == "user" || m["role"] == "assistant") && Trim(m["content"]) != "")
                visible.Push(m)
        }
        if (!visible.Length)
            return
        this._aiLinkSeq += 1
        host := "AiHistoryMsgs_" this._aiLinkSeq
        this.ui.Update("SideAiMsgs_" t, "AddXamlItem", '<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' host '"/>')
        this._aiHistoryJobs[t] := {messages: visible, next: 1, host: host}
        SetTimer(this.aiHistoryTick, -15)
    }

    _AiRenderHistoryBatch() {
        if (this.closed || !IsObject(this.ui)) {
            this._aiHistoryJobs.Clear()
            return
        }
        ; 每次最多两段；达到 12ms 后不再开始下一段，让输入和取消事件有机会执行。
        started := A_TickCount
        for t, job in this._aiHistoryJobs.Clone() {
            completed := false
            stick := this._AiIsStickBottom(t)
            loop 2 {
                ; 查询可能处理迟到事件；切换会话后不能再向旧宿主追加。
                if (!this._aiHistoryJobs.Has(t) || this._aiHistoryJobs[t] != job)
                    break
                m := job.messages[job.next]
                this._AiAppendMsg(t, m["role"] == "user", m["content"], job.host, false)
                if (!this._aiHistoryJobs.Has(t) || this._aiHistoryJobs[t] != job)
                    break
                job.next += 1
                if (job.next > job.messages.Length) {
                    this._aiHistoryJobs.Delete(t)
                    completed := true
                    break
                }
                if (A_TickCount - started >= 12)
                    break
            }
            if (stick && (completed || (this._aiHistoryJobs.Has(t) && this._aiHistoryJobs[t] == job)))
                this._AiScrollToEndSoon(t)
            if (A_TickCount - started >= 12)
                break
        }
        if (this._aiHistoryJobs.Count)
            SetTimer(this.aiHistoryTick, -15)
    }

    _AiSaveDirtySessions() {
        for t in this._aiPersistDirty.Clone()
            this._AiPersistSession(t)
    }

    _AiPersistAllTabs() {
        SetTimer(this.aiPersistTick, 0)
        if (!IsObject(this._aiHist))
            return
        for t, _ in this._aiHist
            this._AiPersistSession(t)
    }

    _AiPersistSession(t) {
        if (!IsObject(this._aiHist) || !this._aiHist.Has(t))
            return
        msgs := this._aiHist[t]
        if (Type(msgs) != "Array" || msgs.Length < 1)
            return
        if (!IsObject(this._aiSessionId))
            this._aiSessionId := Map()
        curId := this._aiSessionId.Has(t) ? String(this._aiSessionId[t]) : ""
        newId := ""
        try newId := AiChatStore.Upsert(curId, msgs)
        if (newId != "") {
            this._aiSessionId[t] := newId
            if (this._aiPersistDirty.Has(t))
                this._aiPersistDirty.Delete(t)
        }
        try {
            if (AiHistoryGui.instances.Has("main")) {
                inst := AiHistoryGui.instances["main"]
                if (IsObject(inst) && !inst.closed)
                    inst._RefreshList()
            }
        }
    }

    _AiClearChatUi(t) {
        if (this.HasProp("_aiMessageBindings") && this._aiMessageBindings.Has(t))
            this._AiReleaseBindings(this._aiMessageBindings.Delete(t))
        if (this.HasProp("_aiPagesByName")) {
            for id, state in this._aiPagesByName.Clone() {
                if (state.tab != t)
                    continue
                state.bindings.Push(id "_Prev", id "_Next", id "_Copy")
                this._AiReleaseBindings(state.bindings)
                this._aiPagesByName.Delete(id)
            }
        }
        if (this._aiHistoryJobs.Has(t))
            this._aiHistoryJobs.Delete(t)
        if (this._aiStream.Has(t))
            this._AiReleaseBindings(this._aiStream.Delete(t).bindings)
        if (this._aiPersistDirty.Has(t))
            this._aiPersistDirty.Delete(t)
        if (this._aiScrollTab == t) {
            SetTimer(this.aiScrollTick, 0)
            this._aiScrollTab := 0
        }
        try this.ui.Update("SideAiMsgs_" t, "ClearItems", "")
        this._AiHideThinking(t)
    }

    _AiBuildApiMessages(t) {
        msgs := []
        selectedIndex := 0
        if (this.HasOwnProp("_aiRequestMacro") && IsObject(this._aiRequestMacro)
            && this._aiRequestConfig = MySoftData.CurSettingName
            && t >= 1 && t <= MySoftData.TableInfo.Length && IsMacroTable(t)) {
            tableItem := MySoftData.TableInfo[t]
            idx := GetItemIndexInTable(tableItem, this._aiRequestMacro.ID)
            if (idx > 0 && tableItem.Items[idx] == this._aiRequestMacro)
                selectedIndex := idx
        }
        systemPrompt := AiAssist.BuildSystemPrompt(t, selectedIndex, this.HasOwnProp("_aiTaskProfile") ? this._aiTaskProfile : "")
        ; 纯问答不带工具，不重复附加原文和工具参数说明。
        if (this.HasOwnProp("_aiRequestText") && (!this.HasOwnProp("_aiTaskProfile") || !InStr("|chat|vision|drawing|", "|" this._aiTaskProfile "|")))
            systemPrompt .= AiAssist.RequestContext(this._aiRequestText)
        if (this.HasOwnProp("_aiKnowledgeContext"))
            systemPrompt .= this._aiKnowledgeContext
        if (this.HasOwnProp("_aiMcpContext"))
            systemPrompt .= this._aiMcpContext
        msgs.Push(Map("role", "system", "content", systemPrompt))
        if (IsObject(this._aiHist) && this._aiHist.Has(t)) {
            arr := this._aiHist[t]
            start := 1
            maxKeep := 24
            if (arr.Length > maxKeep)
                start := arr.Length - maxKeep + 1
            ; Keep a whole user turn: a fixed message cutoff can orphan tool
            ; results from their assistant tool_calls (or split a parallel batch).
            while (start > 1) {
                first := arr[start]
                if (Type(first) = "Map" && first.Has("role") && first["role"] = "user")
                    break
                start--
            }
            ; 独立的浏览器或文件打开任务只携带当前任务，避免旧工具循环。
            if (this.HasOwnProp("_aiTaskProfile") && (this._aiTaskProfile == "browser" || this._aiTaskProfile == "file_open" || AiRequestPolicy.DirectCommand(this._aiTaskProfile) != "")) {
                if (this.HasOwnProp("_aiTaskHistoryStart"))
                    start := this._aiTaskHistoryStart
            }
            i := start
            while (i <= arr.Length) {
                m := arr[i]
                if (Type(m) = "Map") {
                    msg := this._AiApiMessage(m)
                    if (this.HasOwnProp("_aiTaskHistoryStart") && i == this._aiTaskHistoryStart
                        && this.HasOwnProp("_aiRequestImages") && this._aiRequestImages.Length
                        && this._aiTaskProfile != "file_open" && msg["role"] == "user")
                        msg["localImages"] := this._aiRequestImages
                    msgs.Push(msg)
                }
                i++
            }
        }
        return msgs
    }

    _AiApiMessage(m) {
        role := m.Has("role") ? String(m["role"]) : "user"
        content := m.Has("content") ? String(m["content"]) : ""
        if (role = "user")
            content := this._AiExpandAttachForApi(content)
        out := Map("role", role, "content", content)
        if (m.Has("tool_calls"))
            out["tool_calls"] := m["tool_calls"]
        if (m.Has("tool_call_id"))
            out["tool_call_id"] := m["tool_call_id"]
        if (m.Has("reasoning_content") && m["reasoning_content"] != "")
            out["reasoning_content"] := m["reasoning_content"]
        else if (m.Has("reasoning") && m["reasoning"] != "")
            out["reasoning_content"] := m["reasoning"]
        if (m.Has("raw"))
            out["raw"] := m["raw"]
        return out
    }

    _AiExpandAttachForApi(text) {
        paths := this._AiExtractFilePaths(text)
        if (paths.Length < 1)
            return text
        display := Trim(RegExReplace(text, "\[([^\]]+)\]\(rmtfile:[^)]+\)", "$1"))
        extra := ""
        if (this.HasOwnProp("_aiTaskProfile") && this._aiTaskProfile == "file_open") {
            for path in paths {
                SplitPath(path, &name)
                extra .= "`n[附件路径] " name "：" path
            }
            return display extra
        }
        for path in paths {
            extra .= this._AiReadAttachBody(path)
        }
        return Trim(display) extra
    }

    _AiReadAttachBody(path) {
        if (path == "" || !FileExist(path))
            return "`n`n[文件不存在] " path
        SplitPath(path, &name, , &ext)
        ext := StrLower(ext)
        if (this._AiIsImageFile(path) && this.HasOwnProp("_aiTaskProfile") && this._aiTaskProfile == "vision")
            return ""
        if (this._AiIsImageFile(path))
            return "`n`n[图片] " name " 路径: " path
        ; 音视频附件不能作为 UTF-8 文本发送，避免乱码和虚构的转写。
        if (RegExMatch(ext, "i)^(wav|mp3|m4a|aac|ogg|opus|flac|wma|mp4|mkv|webm|mov|avi|wmv|m4v)$"))
            return "`n`n[音视频附件，仅提供路径，未解码音视频内容] " path
        maxChars := 24000
        raw := ""
        try {
            f := FileOpen(path, "r", "UTF-8")
            raw := f.Read(maxChars + 1)
            f.Close()
        } catch as e1 {
            try RMTLogDiag("AI会话", "以 UTF-8 读取附件失败，改用默认编码: " e1.Message)
            try {
                f := FileOpen(path, "r")
                raw := f.Read(maxChars + 1)
                f.Close()
            } catch as e2 {
                try RMTLogDiag("AI会话", "读取附件失败: " e2.Message)
                return "`n`n[无法读取] " name " 路径: " path
            }
        }
        if (StrLen(raw) > maxChars)
            raw := SubStr(raw, 1, maxChars) "`n…(已截断)"
        fence := Chr(96) Chr(96) Chr(96)
        return "`n`n### 附件 " name "`n路径: " path "`n" fence ext "`n" raw "`n" fence
    }
