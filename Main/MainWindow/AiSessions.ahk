
    _AiHistPush(t, role, content) {
        this._AiHistPushMap(t, Map("role", role, "content", content))
    }

    _AiHistPushMap(t, m) {
        if (PetChatPopup.Tab == t) {
            PetChatPopup.Messages.Push(m)
            return
        }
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
        if (saveCurrent && !this._AiPersistSession(t))
            return
        if (!saveCurrent && this._aiPersistDirty.Has(t))
            this._aiPersistDirty.Delete(t)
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
        if (this._aiPersistDirty.Has(t) && !this._AiPersistSession(t))
            return false
        sess := AiChatStore.Get(id)
        if (!IsObject(sess)) {
            Toast.Warning(GetLang("找不到该对话记录"))
            return
        }
        ; 脏会话已在读取前保存。浏览历史不重写整库，也不改变原会话的更新时间。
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
        return true
    }

    ; 只管理可见行。旧消息保留原记录引用，不切断模型上下文或工具调用链。
    _AiWindow(t) {
        if (!this._aiWindows.Has(t))
            this._aiWindows[t] := {rows:[], older:[], limit:10}
        return this._aiWindows[t]
    }

    _AiMoreButton(t, view) {
        more := view.older.Length > 0
        this.ui.Update("AiMore_" t, "Visibility", more ? "Visible" : "Collapsed")
        if (more)
            this.ui.Update("AiMore_" t, "IsEnabled", this._aiHistoryJobs.Has(t) ? "False" : "True")
    }

    _AiDropRow(row) {
        row.active := false
        this._AiReleaseBindings(row.bindings)
        if (row.page != "" && this._aiPagesByName.Has(row.page)) {
            page := this._aiPagesByName.Delete(row.page)
            page.bindings.Push(row.page "_Prev", row.page "_Next", row.page "_Copy")
            this._AiReleaseBindings(page.bindings)
        }
    }

    _AiAddRow(t, msg, prepend := false, batch := "") {
        view := this._AiWindow(t)
        panel := "SideAiMsgs_" t
        if (!prepend && view.rows.Length >= view.limit) {
            old := view.rows.RemoveAt(1)
            this._AiDropRow(old)
            this.ui.Update(panel, "RemoveItem", old.host)
            if (old.msg.Has("role")) {
                view.older.Push(old.msg)
                if (view.older.Length == 1)
                    this._AiMoreButton(t, view)
            }
        }
        id := "AiStream_Row_" this._AiNextLinkId()
        row := {host:id, msg:msg, bindings:[], page:"", active:true}
        xaml := '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' id '" Tag="' id '"/>'
        if (prepend)
            view.rows.InsertAt(1, row)
        else
            view.rows.Push(row)
        prop := prepend ? "InsertXamlItem" : "AddXamlItem"
        value := prepend ? "0|" xaml : xaml
        if IsObject(batch)
            batch.Push({ControlName:panel, PropertyName:prop, Value:value})
        else
            this.ui.Update(panel, prop, value)
        return row
    }

    _AiQueueHistory(t, messages) {
        view := this._AiWindow(t)
        for m in messages {
            role := m.Get("role", "")
            if ((role == "user" || role == "assistant") && Trim(m.Get("content", ""), " `t`r`n") != "")
                view.older.Push(m)
        }
        this._AiLoadRows(t, view, false)
    }

    OnAiMore(t, *) {
        if (this._aiHistoryJobs.Has(t) || !this._aiWindows.Has(t))
            return
        view := this._aiWindows[t]
        if (!view.older.Length)
            return
        if (this._aiScrollTab == t) {
            SetTimer(this.aiScrollTick, 0)
            this._aiScrollTab := 0
        }
        view.limit += 10
        this._AiLoadRows(t, view, true)
    }

    _AiLoadRows(t, view, prepend) {
        count := Min(10, view.older.Length)
        if (!count)
            return
        ; 先占位，渲染期间收到的新回复始终排在历史后面。
        job := {rows:[], next:1, pendingRows:true, prepend:prepend, checks:Map(), heavy:false, retries:0, started:A_TickCount}
        this._aiHistoryJobs[t] := job
        batch := []
        first := view.older.Length - count + 1
        loop count {
            if (this._aiHistoryJobs.Get(t, 0) != job)
                return
            msg := prepend ? view.older.Pop() : view.older.RemoveAt(first)
            job.rows.Push(this._AiAddRow(t, msg, prepend, batch))
        }
        if (this._aiHistoryJobs.Get(t, 0) != job)
            return
        this._AiSendHistoryRows(t, view, job, batch)
    }

    _AiSendHistoryRows(t, view, job, batch, retrying := false) {
        if (this.closed || this._aiHistoryJobs.Get(t, 0) != job)
            return
        ; 一页占位一次投递。超时可能已经生效，重试先按唯一标签撤销，再按原顺序插到新回复前。
        if (retrying) {
            retry := []
            for row in job.rows
                retry.Push({ControlName:"SideAiMsgs_" t, PropertyName:"RemoveItem", Value:row.host})
            loop job.rows.Length {
                i := job.prepend ? A_Index : job.rows.Length + 1 - A_Index
                if (job.rows[i].active) {
                    item := batch[i]
                    retry.Push({ControlName:item.ControlName, PropertyName:"InsertXamlItem",
                        Value:job.prepend ? item.Value : "0|" item.Value})
                }
            }
            batch := retry
        }
        try this.ui.BatchUpdate(batch)
        catch as err {
            if (this.closed || this._aiHistoryJobs.Get(t, 0) != job)
                return
            if (err.What != "XAMLHost.SendCopyData" || retrying) {
                this._aiHistoryJobs.Delete(t)
                throw
            }
            SetTimer(this._AiSendHistoryRows.Bind(this, t, view, job, batch, true), -120)
            return
        }
        if (this._aiHistoryJobs.Get(t, 0) != job)
            return
        job.DeleteProp("pendingRows")
        this._AiMoreButton(t, view)
        SetTimer(this.aiHistoryTick, -15)
    }

    _AiRenderHistoryBatch() {
        if (this.closed || !IsObject(this.ui)) {
            this._aiHistoryJobs.Clear()
            return
        }
        started := A_TickCount
        for t, job in this._aiHistoryJobs.Clone() {
            if (job.HasOwnProp("pendingRows"))
                continue
            if (job.next > job.rows.Length) {
                ; 只在异步投递结束后集中核对一次，避免逐行 FlushAsync 等待布局。
                if (this._AiCheckHistory(t, job) && this._aiHistoryJobs.Get(t, 0) == job) {
                    this._aiHistoryJobs.Delete(t)
                    this._AiMoreButton(t, this._aiWindows[t])
                }
                continue
            }
            loop 3 {
                if (this._aiHistoryJobs.Get(t, 0) != job)
                    break
                row := job.rows[job.next++]
                if (row.active)
                    this._AiAppendMsg(t, row.msg["role"] == "user", row.msg["content"], row.host, false, 0, 0, row, job)
                if (job.heavy || job.next > job.rows.Length || A_TickCount - started >= 10)
                    break
            }
            if (!job.prepend && this._aiHistoryJobs.Get(t, 0) == job)
                this._AiScrollToEndSoon(t)
            if (A_TickCount - started >= 12)
                break
        }
        if (this._aiHistoryJobs.Count)
            SetTimer(this.aiHistoryTick, -15)
    }

    _AiCheckHistory(t, job) {
        if (!job.checks.Count)
            return true
        if ((this.ui.HasProp("_queryWaiting") && this.ui._queryWaiting)
            || (A_TickCount - job.started < 150 && HasMethod(this.ui, "HasPendingAsyncUpdates") && this.ui.HasPendingAsyncUpdates()))
            return false
        names := []
        for key, check in job.checks {
            if (check.row.active)
                names.Push(key)
        }
        if (!names.Length)
            return true
        try result := this.ui.Query(names*)
        catch as err {
            if (++job.retries < 3)
                return false
            RMTLogDiag("AI会话", "历史显示核验失败：" err.Message)
            return true
        }
        for key, check in job.checks {
            if (!check.row.active || this._aiHistoryJobs.Get(t, 0) != job
                || (IsObject(check.page) && check.page.index != 1))
                continue
            tag := IsObject(result) ? result.Get(key, "") : result
            if (tag != "AiMessageReady") {
                this._AiReleaseBindings(IsObject(check.page) ? check.page.bindings : check.row.bindings)
                this._AiPlainFallback(check.host, check.text, check.row)
            }
        }
        return true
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
            return true
        if (!this._aiPersistDirty.Has(t) && this.AiGetSessionId(t) != "")
            return true
        msgs := this._aiHist[t]
        if (Type(msgs) != "Array" || msgs.Length < 1)
            return true
        if (!IsObject(this._aiSessionId))
            this._aiSessionId := Map()
        curId := this._aiSessionId.Has(t) ? String(this._aiSessionId[t]) : ""
        newId := ""
        try newId := AiChatStore.Upsert(curId, msgs)
        if (newId == "") {
            Toast.Warning(GetLang("写入失败：") GetLang("对话记录"))
            return false
        } else {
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
        return true
    }

    _AiClearChatUi(t) {
        if (this._aiWindows.Has(t)) {
            for row in this._aiWindows.Delete(t).rows
                this._AiDropRow(row)
        }
        try this.ui.Update("AiMore_" t, "Visibility", "Collapsed")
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
        systemPrompt := AiAssist.BuildSystemPrompt(t, selectedIndex)
        if (PetChatPopup.Tab == t)
            systemPrompt .= "`n最终回复用于桌宠气泡和朗读。按指定语言用一句简短的纯文本直接回答或说明实际结果，中文尽量不超过25字。失败或部分完成时先说限制。省略操作过程、寒暄和 Markdown。"
        msgs.Push(Map("role", "system", "content", systemPrompt))
        if (PetChatPopup.Tab == t || (IsObject(this._aiHist) && this._aiHist.Has(t))) {
            arr := PetChatPopup.Tab == t ? PetChatPopup.Messages : this._aiHist[t]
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
            ; 当前轮本身已超过条数限制时，仍携带上一轮问题与最终答复。
            if (start > 1 && this.HasOwnProp("_aiTaskHistoryStart") && start == this._aiTaskHistoryStart) {
                prev := start - 1
                while (prev > 0 && arr[prev].Get("role", "") != "user")
                    prev--
                if (prev > 0) {
                    msgs.Push(this._AiApiMessage(arr[prev]))
                    last := arr[start - 1]
                    if (last.Get("role", "") == "assistant" && !last.Has("tool_calls"))
                        msgs.Push(this._AiApiMessage(last))
                }
            }
            i := start
            while (i <= arr.Length) {
                m := arr[i]
                if (Type(m) = "Map") {
                    msg := this._AiApiMessage(m)
                    if (this.HasOwnProp("_aiTaskHistoryStart") && i == this._aiTaskHistoryStart && msg["role"] == "user") {
                        msg["content"] := this._aiRequestContent
                        if (this._aiRequestImages.Length) {
                            msg["localImages"] := this._aiRequestImages
                            msg["imageCache"] := this._aiImageCache
                        }
                    }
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

    _AiReadAttachBody(path) {
        if (path == "" || !FileExist(path))
            return "`n`n[文件不存在] " path
        SplitPath(path, &name, , &ext)
        ext := StrLower(ext)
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
