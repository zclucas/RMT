    ; 调试采样器只接收数字、树节点号、已归一的动作和分支标识，绝不保存指令串。
    class TimelineProbe {
        __New(rev,detail,capacity:=2048) {
            this.rev := rev, this.detail := detail, this.capacity := capacity
            this.ring := [], this.stats := Map(), this.owned := Map(), this.initial := Map()
            this.count := 0, this.dropped := 0, this.steps := 0, this.current := 0
            this.started := this.Now(), this.paused := 0, this.since := 0
            this.finished := 0, this.last := "", this.stopped := false
            this.round := 1, this.deadline := 0, this.route := "", this.incomplete := !detail
        }

        Now() {
            static hz := 0
            if !hz
                DllCall("QueryPerformanceFrequency","Int64*",&hz)
            DllCall("QueryPerformanceCounter","Int64*",&ticks:=0)
            return Round(ticks*1000/hz)
        }

        Pause(now) {
            if !this.since
                this.since := now
        }
        Resume(now) {
            if this.since
                this.paused += Max(0,now-this.since), this.since := 0
        }
        Idle(now) => this.paused+(this.since ? Max(0,now-this.since) : 0)

        Begin(id,path,kind,config,now) {
            this.Resume(now)
            this.current := {id:id,path:path,kind:kind,config:config,seq:++this.steps,t:now,draw:"",adjust:"",
                tries:0,branch:"",triggers:0,search:"",retry:"",success:true,inputs:0,events:"",calls:0,idle:this.paused}
        }

        Input(key,down,source) {
            if down && !this.initial.Has(key)
                this.owned[key] := source
            else if !down && this.owned.Has(key)
                this.owned.Delete(key)
            if IsObject(this.current) {
                c := this.current
                c.inputs++
                if this.detail {
                    if c.inputs<=64
                        c.events .= (down ? "↓" : "↑") (this.Now()-c.t) " "
                    else
                        this.incomplete := true
                }
            }
        }

        Sample(sample,adjust) {
            if IsObject(this.current) && this.current.kind=="间隔"
                this.current.draw := sample, this.current.adjust := adjust
        }

        Attempt(found,ms:="") {
            if !IsObject(this.current)
                return
            c := this.current
            c.tries++, c.branch := found ? "✓" : "×", c.success := !!found
            if ms!=""
                c.search := (c.search=="" ? 0 : c.search)+ms
        }

        Retry(ms) {
            if IsObject(this.current) {
                c := this.current
                c.retry := (c.retry=="" ? 0 : c.retry)+ms
            }
        }

        End(ok,now) {
            c := this.current
            if !IsObject(c)
                return
            c.ms := Max(0,now-c.t-this.Idle(now)+c.idle)
            c.success := c.success && ok
            if c.branch!=""
                this.route := c.path "  " c.branch
            this.current := 0, this.last := c
            if !this.detail
                return
            if !this.stats.Has(c.id)
                this.stats[c.id] := {n:0,sum:0,min:c.ms,max:c.ms,ok:0}
            s := this.stats[c.id]
            s.n++, s.ok += c.success, s.sum += c.ms, s.min := Min(s.min,c.ms), s.max := Max(s.max,c.ms)
            s.last := c.ms
            this.count++
            if this.ring.Length<this.capacity
                this.ring.Push(c)
            else {
                this.ring[Mod(this.count-1,this.capacity)+1] := c
                this.dropped++
            }
        }

        ; 不替物理输入、其他条目或调试开始前的持有状态发送松开。
        CanRelease(key,source) {
            if this.owned.Get(key,"")!=source
                return false
            if !InStr(source,"BG") && source!="Joy" && !InStr(source,"VIIPER:") {
                try {
                    if GetKeyState(key,"P")
                        return false
                } catch
                    return false
            }
            if MySoftData.HasOwnProp("TableInfo")
                for table in MySoftData.TableInfo
                    for item in table.Items
                        if item.HasProp("HoldKey") && IsObject(item.HoldKey) && item.HoldKey.Has(key)
                            return false
            return true
        }
    }

    _TLDLabels() {
        labels := [GetLang("时间预览"), GetLang("从此处预览"), GetLang("暂停"), GetLang("停止"),
            GetLang("上一事件"), GetLang("下一事件"), GetLang("循环预览选区"), GetLang("预览速度"),
            GetLang("真实调试"), GetLang("运行到此处"), GetLang("从此处开始"), GetLang("仅调试选区"),
            GetLang("次数"), GetLang("轮次间隔"), GetLang("循环"), GetLang("切换断点"),
            GetLang("按下"), GetLang("松开"), GetLang("详细记录"), GetLang("编辑"),
            GetLang("实测"), GetLang("对比"), GetLang("清除"), GetLang("上次耗时"),
            GetLang("平均耗时"), GetLang("自定义"), GetLang("未知耗时"), GetLang("配置时间"),
            GetLang("抽取值"), GetLang("浮动后"), GetLang("实际耗时"), GetLang("差值"),
            GetLang("成功"), GetLang("失败"), GetLang("最短"), GetLang("最长"),
            GetLang("尝试次数"), GetLang("分支"), GetLang("调试暂停"), GetLang("记录不完整"),
            GetLang("旧版本"), GetLang("预览"), GetLang("继续"), GetLang("步入"),
            GetLang("步过"), GetLang("步出"), GetLang("终止"), GetLang("等待"),
            GetLang("当前指令"), GetLang("未采集"), GetLang("下一次命中"), GetLang("指定命中次数"),
            GetLang("断点"), GetLang("耗时"), GetLang("执行路径"), GetLang("调试选区会真实执行，异步任务可能继续运行。"),
            GetLang("将跳过前置指令，变量、窗口、按键、搜索结果和循环上下文可能缺失。"), GetLang("选区缺少配对按键或包含越界跳转"), GetLang("单独执行分支将跳过外层判断"), GetLang("未进入目标路径"),
            GetLang("未设置预览耗时"), GetLang("识别耗时"), GetLang("重试等待"), GetLang("总耗时"),
            GetLang("运行次数"), GetLang("采集时间"), GetLang("错误"), GetLang("循环次数"),
            GetLang("时间轴"), GetLang("输入事件"), GetLang("已执行"), GetLang("调用"),
            GetLang("目标指令已失效"), GetLang("请输入非负整数"), GetLang("无可运行指令"), GetLang("请选择时间段"),
            GetLang("时间轴调试"), GetLang("并行任务"), GetLang("运行到此处将真实执行前置指令。"), GetLang("停止后只清理本次持有的输入。"),
            GetLang("运行上限"), GetLang("路径"), GetLang("终点"), GetLang("自定义耗时"),
            GetLang("当前耗时")]
        text := ""
        for label in labels
            text .= (text=="" ? "" : "|") this._TimelineField(label)
        return text
    }

    _TLDMeta() {
        if !this._tlVisible || this._closed || !IsObject(this._tlModel)
            return
        tree := this.MacroTreeViewCon, packet := this._tlRevision "|" this._bpAllowed "|" this._tlDetail
        ; 仅新建的纯指令树可证明从未设置过断点。首次加断点后沿用完整扫描。
        if tree.HasOwnProp("_hasDebugMarks") && !tree._hasDebugMarks {
            this.ui.Update("MacroTimeline","TL_D_META",packet)
            return
        }
        nodes := tree.nodes
        for b in this._tlModel.blocks {
            if nodes.Has(b.id) && nodes[b.id].debugBp
                packet .= "|" b.id
            if b.pair!="" && nodes.Has(b.pair) && nodes[b.pair].debugBp
                packet .= "|" b.pair
        }
        this.ui.Update("MacroTimeline","TL_D_META",packet)
    }

    _TLDProjection() {
        ; 仅在请求预览时投递选定路径的采样。循环按轮次寻址，不展开宏正文。
        packet := this._tlRevision "|" this._tlModel.path
        for path,j in this._tlScopes {
            if path!=this._tlModel.path && InStr(path,this._tlModel.path ".")!=1
                continue
            for b in j.blocks {
                if b.kind=="disabled" || b.HasOwnProp("dead")
                    continue
                child := b.HasOwnProp("paths") && b.paths.Length ? b.paths[b.choice] : ""
                key := b.mark=="axis" ? b.axis "=" b.value : b.key
                packet .= Chr(10) path "|" b.id "|" b.pair "|" b.start "|" b.finish "|" b.kind "|" b.mark "|"
                    . this._TimelineField(key) "|" child "|" (child!="" ? this._tlScopes[child].time : 0) "|"
                    . (child!="" ? b.cycles : 1) "|" (child!="" ? b.extra : 0) "|" (b.kind=="unknown" || b.kind=="search" || b.kind=="branch" || b.HasOwnProp("boundary") ? 1 : 0)
            }
        }
        this.ui.Update("MacroTimeline","TL_D_MAP",packet)
    }

    _TLDHighlight(id) {
        if this.DebugItemID && id!="" || this._closed
            return
        tree := this.MacroTreeViewCon
        if this._tlPreviewId && tree.nodes.Has(this._tlPreviewId)
            tree.SetCurrentPos(this._tlPreviewId,false)
        this._tlPreviewId := 0
        if id!="" && tree.nodes.Has(id)
            tree.SetCurrentPos(id,true), this._tlPreviewId := id
    }

    _TLDDrive(method,args*) {
        if this._tlDriving || IsObject(this._tlRecording)
            return
        this._tlDriving := true
        try {
            if IsObject(this._tlRun) {
                this._SyncDebugIndicator("running",true)
                this._tlRun.Resume(this._tlRun.Now())
            }
            this.%method%(args*)
        } finally {
            this._tlDriving := false
            if !IsObject(this._tlRun) && this.DebugItemID && !this._closed {
                this.MarkCurrentPosition(this.DebugItemID, true)
                this._SyncDebugIndicator("paused")
            }
            if IsObject(this._tlRun) {
                this._tlRun.Pause(this._tlRun.Now())
                this._tlRun.deadline := 0
                this._SyncDebugIndicator("paused")
                this._TLDPump()
            }
        }
    }

    _TLDStart() {
        if IsObject(this._tlRun)
            return this._tlRun
        table := MySoftData.SpecialTableItem
        if table.HasOwnProp("TLProbe") || table.Items.Length && table.Items[1].ColorState
            this._TLFail()
        this._TLDHighlight("")
        probe := MacroEditGui.TimelineProbe(this._tlRevision,this._tlDetail)
        if table.Items.Length && IsObject(table.Items[1].HoldKey)
            probe.initial := table.Items[1].HoldKey.Clone()
        probe.index := Map()
        for path,j in this._tlScopes {
            if j.readOnly
                continue
            for b in j.blocks {
                probe.index[b.id] := {path:path,ms:b.mark=="random" ? b.low "–" b.high : b.pair ? 0 : b.finish-b.start}
                if b.pair
                    probe.index[b.pair] := {path:path,ms:0}
            }
        }
        this._SyncDebugIndicator("running",true)
        this.ui.Update("MacroTimeline","TL_D_LOCK","1")
        this._tlRun := probe, table.TLProbe := probe
        if probe.detail
            this._tlResults := probe
        else if IsObject(this._tlResults)
            this._tlResults.incomplete := true
        this._tlPump := ObjBindMethod(this,"_TLDPump")
        SetTimer(this._tlPump,33)
        return probe
    }

    _TLDBegin(id,kind,config:="") {
        if !IsObject(this._tlRun) {
            if this._sideMode || !this._tlVisible || !IsObject(this._tlModel)
                return
            this._TLDStart()
        }
        p := this._tlRun, info := p.index.Get(id,{path:"?",ms:""})
        path := info.path " ×" p.round
        for frame in this.DebugStack
            path .= "/" frame.containerId (frame.iterIndex ? " ×" frame.iterIndex : "")
        if !p.deadline
            p.deadline := p.Now()+120000
        p.Begin(id,path,MacroCommandActions().Has(kind) ? kind : "?",config=="" ? info.ms : config,p.Now())
    }

    _TLDEnd(ok,hook:="") {
        p := this._tlRun
        if !IsObject(p) || !IsObject(p.current)
            return
        if IsObject(hook) && hook.recorded
            p.current.branch := hook.kind " " hook.hitIndex " " (hook.branchField=="TrueMacro" ? "✓" : hook.branchField=="FalseMacro" ? "×" : "")
        p.End(ok,p.Now())
        if !this._tlDriving
            p.Pause(p.Now()), p.deadline := 0
    }

    _TLDPump() {
        p := this._tlRun
        if !IsObject(p)
            return
        if this._closed || !IsObject(this.ui) || this.Hwnd() && !DllCall("IsWindow","Ptr",this.Hwnd()) || p.rev!=this._tlRevision || p.deadline && p.Now()>=p.deadline {
            this._TLDAbort()
            return
        }
        if this.DebugItemID && this.CurrentItemID!=this.DebugItemID
            this.MarkCurrentPosition(this.DebugItemID,true)
        now := p.Now(), c := IsObject(p.current) ? p.current : p.last
        held := ""
        for key in p.owned
            held .= " " (InStr(key,":") ? "●" : key)
        packet := p.rev "|" this.DebugItemID "|" p.steps "|" (now-p.started-p.Idle(now)) "|" p.Idle(now) "|" this._TimelineField(held)
        if IsObject(c)
            packet .= "|" this._TimelineField(c.path) "|" this._TimelineField(GetLang(c.kind)) "|" (IsObject(p.current) ? now-c.t : c.ms)
                . "|" c.tries "|" (c.branch!="" ? c.branch : p.route) "|" c.calls "|" c.triggers
        try this.ui.Update("MacroTimeline","TL_D_LIVE",packet)
        catch
            this._TLDAbort()
    }

    _TLDAbort() {
        if IsObject(this._tlRun) {
            table := MySoftData.SpecialTableItem
            if table.Items.Length
                table.Items[1].Killed := true
            this._tlRun.stopped := true
            this.ResetDebugState()
        }
    }

    _TLDFinish() {
        p := this._tlRun
        if !IsObject(p)
            return
        SetTimer(this._tlPump,0)
        this._tlPump := "", this._tlRun := ""
        p.finished := p.Now()
        if IsObject(p.current)
            p.End(false,p.finished)
        p.Resume(p.finished)
        table := MySoftData.SpecialTableItem
        if table.HasOwnProp("TLProbe") && table.TLProbe==p {
            if table.Items.Length && IsObject(table.Items[1].HoldKey) {
                bucket := table.Items[1].HoldKey
                for key,source in p.owned.Clone() {
                    if bucket.Get(key,"")!=source
                        continue
                    if p.CanRelease(key,source) {
                        try ReleaseTrackedKey(key,source,table,1)
                    } else
                        bucket.Delete(key)
                }
            }
            table.DeleteProp("TLProbe")
        }
        p.index := Map(), p.initial := Map(), p.owned := Map()
        if IsObject(this.ui) {
            try this.ui.Update("MacroTimeline","TL_D_LOCK","0")
            try this._SyncUndoBtns()
        }
    }

    _TLDResult(mode) {
        p := this._tlResults
        packet := mode "|" this._tlRevision
        if IsObject(p) {
            now := p.finished ? p.finished : p.Now()
            packet .= "|" p.rev "|" p.dropped "|" p.Idle(now) "|" p.incomplete "|" (now-p.started-p.Idle(now))
            loop p.ring.Length {
                c := p.ring[Mod(p.count-A_Index,p.ring.Length)+1], s := p.stats[c.id]
                packet .= Chr(10) c.id "|" c.seq "|" this._TimelineField(c.path) "|" this._TimelineField(GetLang(c.kind))
                    . "|" c.config "|" c.draw "|" c.adjust "|" c.ms "|" c.success "|" s.n "|" s.ok "|" s.min "|" s.max "|"
                    . Round(s.sum/s.n) "|" c.tries "|" c.branch "|" c.search "|" c.retry "|" c.events "|" c.calls "|" s.last "|" (c.t-p.started-c.idle) "|" c.triggers
            }
        }
        this.ui.Update("MacroTimeline","TL_D_RESULTS",packet)
    }

    _TLDTarget(j,id) {
        tree := this.MacroTreeViewCon
        if j.readOnly || !j.order.Has(id) || !tree.nodes.Has(id)
            this._TLFail("目标指令已失效")
        i := j.order[id], b := j.source[i]
        if b.kind=="disabled" || b.HasOwnProp("dead") || this._IsSkippable(this._RawText(id))
            this._TLFail("该指令不可作为运行目标")
        if MySoftData.ParseCmdJoyDisplay(CmdStripCurPos(tree.GetText(id)))!=j.raw[i]
            this._TLFail("目标指令已失效")
        return b
    }

    ; 只扫描配置中的引用名，不读取变量值或执行表达式。风险提示只展示数量。
    _TLDDependencies(j,rows) {
        assigned := Map(), unknown := Map()
        for row in rows {
            raw := row.raw, serial := this._TLSerial(raw)
            if serial!="" && j.configs.Has(serial)
                raw .= " " JSON.stringify(j.configs[serial],0)
            at := 1
            while at := RegExMatch(raw,"\{([^{}\x22\r\n]{1,100})\}",&m,at) {
                if !assigned.Has(m[1])
                    unknown[m[1]] := true
                at += m.Len
            }
            if RegExMatch(row.raw,"^([^_0-9]+)_([^_]+)_",&v) && GetCommandKey(v[1])=="变量"
                assigned[Trim(v[2],"{}")] := true
        }
        return unknown.Count
    }

    _TLDRange(j,a,z) {
        if a<0 || z<=a || j.readOnly
            this._TLFail("请选择时间段")
        rows := [], raw := [], missing := false
        for i,text in j.raw {
            b := j.source[i]
            if b.kind=="disabled"
                continue
            release := b.pair && j.order[b.pair]==i
            id := release ? b.pair : b.id
            if b.kind=="gap" && this._TLPlain(text) {
                ms := Min(z,b.finish)-Max(a,b.start)
                if ms<=0
                    continue
                text := this._TLWaitText(ms)
            } else {
                if b.start>=z || (b.finish<=a && b.start<a)
                    continue
                if b.start<a || b.finish>z || b.mark=="open" || b.mark=="up" || b.mark=="fork" || b.mark=="repeat"
                    this._TLFail("选区缺少配对按键或包含越界跳转")
            }
            this._TLDTarget(j,id)
            if RegExMatch(text,"循环-跳出|循环-跳过本轮|分支-跳出|^跳转") || b.HasOwnProp("stop") && b.stop!="" && b.stop!="无"
                this._TLFail("选区缺少配对按键或包含越界跳转")
            if b.mark=="variable" || b.kind=="point" || InStr(text,"{")
                missing := true
            if b.HasOwnProp("paths") && b.mark!="loop" {
                for path in b.paths {
                    exitType := this._tlScopes[path].control
                    if InStr(exitType,"循环-")
                        this._TLFail("选区缺少配对按键或包含越界跳转")
                }
            }
            rows.Push({id:id,raw:text}), raw.Push(text)
        }
        if !rows.Length
            this._TLFail("无可运行指令")
        temp := this._TLInspect(j,raw)
        if temp.held.Count || temp.incoming.Count || temp.forward.Count
            this._TLFail("选区缺少配对按键或包含越界跳转")
        return {rows:rows,i:1,round:1,missing:missing,dependencies:this._TLDDependencies(j,rows)}
    }

    _TLDAdvance() {
        s := this._tlSliceRun, p := this._tlRun
        if ++s.i>s.rows.Length {
            if s.n && s.round>=s.n
                return this.EndDebugRun()
            s.i := 1, p.round := ++s.round
            if s.gap {
                p.Resume(p.Now())
                untilAt := p.Now()+s.gap
                while this._tlRun==p && p.Now()<untilAt {
                    if p.deadline && p.Now()>=p.deadline
                        return this._TLDAbort()
                    Sleep(Min(20,Max(1,untilAt-p.Now())))
                }
            }
        }
        if this._tlRun==p
            this._Goto(s.rows[s.i].id)
    }

    _TLDRequest(parts) {
        if parts.Length<4 || this._closed
            return
        op := parts[3], id := parts[4]
        if op=="kill"
            return this._TLDAbort()
        if !this._TLCurrent(parts[2]) || IsObject(this._tlRecording)
            return
        try {
            if op=="map"
                return this._TLDProjection()
            if op=="focus"
                return this._TLDHighlight(id)
            if op=="measure" || op=="compare"
                return this._TLDResult(op)
            if op=="clear" && !IsObject(this._tlRun) {
                this._tlResults := ""
                return this._TLDResult("clear")
            }
            if op=="detail" && !IsObject(this._tlRun) {
                this._tlDetail := !this._tlDetail
                return this._TLDMeta()
            }
            j := this._tlModel, rev := j.rev
            if op=="bp" {
                this._TLDTarget(j,id)
                if !this._bpAllowed
                    this._TLFail("该行不可设置断点")
                tree := this.MacroTreeViewCon
                tree.SetBreakPoint(id,!tree.IsBreakPoint(id))
                return this._NotifyBpChanged()
            }
            if this._tlBusy || this._tlPrompt || this.RecordMacroCon.Value || this._undoBatch
                return
            if IsObject(this._tlRun) && IsObject(this._tlRun.current)
                return
            this._tlPrompt := true
            try this._TLDReal(j,op,id,parts)
            finally this._tlPrompt := false
        } catch as err {
            if !(err is ValueError)
                try RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
            this._TLFeedback(parts[2],0,2,err is ValueError ? err.Message : GetLang("无法安全转换"))
        }
    }

    _TLDReal(j,op,id,parts) {
        active := IsObject(this._tlRun), rev := j.rev
        if op=="continue" || op=="into" || op=="over" || op=="out" {
            if !active || !this.DebugItemID
                return
            if op=="continue"
                return this.ContinueRun()
            if op=="into"
                return this.StepInto()
            if op=="over"
                return this.StepOver()
            return this.StepOut()
        }
        if !RegExMatch(op,"^(run|next|nth|from|range)$") || IsObject(this._tlSliceRun)
            return
        a := Integer(parts[5]), z := Integer(parts[6]), n := 1, gap := 0
        title := GetLang("真实调试"), warning := GetLang("即将开始调试，宏会真实执行（键鼠会被操作）。继续吗？")
        if op=="range" {
            if active
                this._TLFail()
            s := this._TLDRange(j,a,z), n := Integer(parts[7])
            if n<0 {
                n := this._TLAsk("次数",2)
                if n==""
                    return
            }
            gap := this._TLAsk("轮次间隔",0)
            if gap==""
                return
            if !IsInteger(n) || !IsInteger(gap) || n<0 || n>100000 || gap<0 || gap>120000
                this._TLFail("请输入非负整数")
            s.n := Integer(n), s.gap := Integer(gap)
            warning .= Chr(10) GetLang("调试选区会真实执行，异步任务可能继续运行。") " " a "–" z " ms ×" (n ? n : "∞") " +" gap " ms"
            if j.path!="r"
                warning .= Chr(10) GetLang("单独执行分支将跳过外层判断")
            if s.dependencies
                warning .= Chr(10) GetLang("变量") " ×" s.dependencies " ?"
            if s.missing || s.dependencies || a>0 || j.path!="r"
                warning .= Chr(10) GetLang("将跳过前置指令，变量、窗口、按键、搜索结果和循环上下文可能缺失。")
        } else {
            b := this._TLDTarget(j,id), pos := j.order[id], at := b.pair==id ? b.finish : b.start
            warning .= Chr(10) j.caption "  #" pos "  " at " ms"
            if op=="from" {
                if active
                    this._TLFail()
                warning .= Chr(10) GetLang("将跳过前置指令，变量、窗口、按键、搜索结果和循环上下文可能缺失。") " ×" (pos-1)
                later := []
                for index,text in j.raw
                    if index>=pos
                        later.Push({raw:text})
                dependencies := this._TLDDependencies(j,later)
                if dependencies
                    warning .= Chr(10) GetLang("变量") " ×" dependencies " ?"
                for item in j.blocks
                    if item.identity && item.start<a && item.finish>=a
                        warning .= "  ↓" item.key
                if b.kind=="gap" && this._TLPlain(b.raw) && a>b.start && a<b.finish
                    warning .= Chr(10) GetLang("等待") " " (b.finish-a) " ms"
                choice := RmtDialog.Choose(warning,title,[GetLang("运行到此处"),GetLang("从此处开始"),GetLang("取消")],this.Hwnd())
                if choice!=1 && choice!=2
                    return
                op := choice==1 ? "run" : "from"
            } else {
                if op=="nth" {
                    n := this._TLAsk("指定命中次数",2)
                    if n==""
                        return
                    if !IsInteger(n) || n<1 || n>100000
                        this._TLFail()
                }
                warning .= Chr(10) GetLang("运行到此处将真实执行前置指令。") " ×" n
            }
        }
        if !IsSet(choice) && !RmtDialog.Confirm(warning Chr(10) GetLang("运行上限") " 120 s / 100000",title,this.Hwnd())
            return
        if !this._TLCurrent(rev) || this._tlModel!=j || this.RecordMacroCon.Value || active!=IsObject(this._tlRun)
            return
        if this._tlDriving || IsObject(this._tlRun) && IsObject(this._tlRun.current)
            return
        p := this._TLDStart()
        this._debugStartConfirmed := true
        if op=="range" {
            this._tlSliceRun := s
            this._Goto(s.rows[1].id)
            return this.ContinueRun()
        }
        if op=="from" {
            if b.kind=="gap" && this._TLPlain(b.raw) && a>b.start && a<b.finish
                this._tlRemaining := this._TLWaitText(b.finish-a)
            this._Goto(id)
            return this.ContinueRun()
        }
        this.RunToCursor(id,Integer(n),op=="next")
        if !this.DebugItemID && IsObject(p.last)
            this._TLFeedback(rev,0,1,GetLang("未进入目标路径") "  " p.route)
    }
