; 独立窗口的只读投影。编辑器实例可复用，修订号跨窗口持续递增。
    _ToggleTimeline(*) {
        this._tlVisible := !this._tlVisible
        this._SyncFoldToggle("BtnTimeline", this._tlVisible)
        this._SyncTimelineMode(true, true)
        CfgWrite(this._tlVisible ? "1" : "0", SettingFile, SettingSection, "MacroTimelineVisible")
    }

    _StopTimeline(releaseTimer := true) {
        if this.HasOwnProp("_tlPrepared")
            this.DeleteProp("_tlPrepared")
        this._tlRevision++
        this._tlPendingCut := ""
        this._tlModel := ""
        this._tlEarly := ""
        this._tlJob := ""
        this._tlReuse := Map()
        this._tlScopes := Map(), this._tlStack := Map()
        if this.HasOwnProp("_tlPageTick") {
            SetTimer(this._tlPageTick,0)
            this.DeleteProp("_tlPageTick")
            if this.HasOwnProp("_tlPageRequest")
                this.DeleteProp("_tlPageRequest")
        }
        if (this.HasOwnProp("_tlTick")) {
            SetTimer(this._tlTick, 0)
            if releaseTimer
                this.DeleteProp("_tlTick")
        }
    }

    _SyncTimelineMode(schedule := true, toggled := false) {
        ; 未启用时切换树和文本无需拆分节点或向引擎发送时间轴消息。
        if ((!this._tlVisible && !toggled) || this._sideMode || !IsObject(this.ui))
            return
        show := this._tlVisible && this.EditModeCon.Value == 1
        this.ui.Update("MacroTimeline", "Visibility", show ? "Visible" : "Collapsed")
        if (show) {
            if schedule
                this._ScheduleTimeline()
        } else {
            this._TLSplitPressTriples()
            this._StopTimeline()
            this._tlOpenInline := ""
            this.ui.Update("MacroTimeline", "TL_DISPOSE", "1")
            ; 下次显示将创建新控件，重新校验首屏和紧凑序列，避免长宏退回逐行传输。
            this._tlFirst := true
        }
    }

    _ScheduleTimeline() {
        if (!this._tlVisible || this._sideMode || this._closed || !IsObject(this.ui)
            || !IsObject(this.EditModeCon) || this.EditModeCon.Value != 1)
            return
        this._StopTimeline(false)
        if (!this.HasOwnProp("_tlTick"))
            this._tlTick := ObjBindMethod(this, "_TimelineBatch")
        SetTimer(this._tlTick, -25)
    }

    _TimelineBatch() {
        if !this.HasOwnProp("_tlTick")
            return
        ; 初始卡片发送可能跨过定时器周期，先让窗口完成打开，避免解析抢占首屏。
        if this._tlBusy || (this.HasOwnProp("_restoringHistory") && this._restoringHistory) || this.MacroTreeViewCon._redrawSuspended
            || (this._suppressModeChange && this.MacroTreeViewCon.roots.Length>=1000) {
            SetTimer(this._tlTick,-25)
            return
        }
        rev := this._tlRevision
        try {
            ; 小批之间处理消息，长任务定期退出计时器，让编辑和窗口事件先运行。
            slice := A_TickCount
            loop {
                this._BuildTimelineBatch()
                if rev!=this._tlRevision || !IsObject(this._tlJob)
                    break
                waiting := this._tlJob.HasOwnProp("pending")
                if waiting || A_TickCount-slice>=80 {
                    SetTimer(this._tlTick,waiting ? -30 : -1)
                    return
                }
                Sleep(-1)
                if rev!=this._tlRevision
                    break
            }
        } catch as e {
            if rev != this._tlRevision
                return
            this._StopTimeline()
            try this.ui.Update("MacroTimeline","TL_DISPOSE","1")
            try RMTLogUi("时间轴", e.Message, RMT_LV_WARN)
        }
    }

    ; 首屏单独解析短且闭合的前缀，不用于全量编辑。
    _TLFirstRows(nodes,opening:=false) {
        if nodes.Length<10000 || this._tlPath!="r" || this._tlLife || this._tlViews.Count
            || this._bpStr
            || !(this.ui is XAMLHost) || (!opening && !this.ui.wpfHwnd)
            return
        prefix := [], closed := 0
        j := this._TLScope("r",prefix,Map(),GetLang("主宏") " …")
        loop 32 {
            n := nodes[A_Index]
            if n.children.Length || n.debugBp || !RegExMatch(n.text,"^(间隔_[0-9]+|按键_[a-zA-Z0-9]+_(按下|松开|点击_[0-9]+))$")
                break
            prefix.Push(n)
            this._TLReadNode(j,n)
            if j.unsafe || j.segment || j.configs.Count || (j.blocks.Length && j.blocks[-1].kind=="gap" && j.blocks[-1].hold>400)
                return
            if !j.held.Count
                closed := A_Index
            if closed>=20
                break
        }
        if !closed
            return
        ; 未闭合的按下不能推测松开时间。
        if closed!=prefix.Length {
            prefix.Length := closed
            j := this._TLScope("r",prefix,Map(),GetLang("主宏") " …")
            for n in prefix
                this._TLReadNode(j,n)
        }
        this._TLFinish(j)
        if this._TLMarkEdges(j) && j.rev==this._tlRevision {
            j.partial := true, j.opening := opening
            this._TLSendProjection(j,j,true)
        }
    }

    _TLMarkEdges(j) {
        found := false
        for b in j.blocks {
            if b.kind!="key" || b.pair || b.count!=1 || b.hold<=0
                continue
            ; 已闭合的独立点击右端只改自身，后文整体平移，不依赖下一条已加载。
            b.edges := 64, found := true
            g := j.source.Get(b.pos-1,"")
            if IsObject(g) && g.kind=="gap" && g.hold>0 && this._TLPlain(g.raw)
                b.edges |= 32
        }
        return found
    }

    ; 仅确定的线性输入建立时间目录。每个切点两侧都没有悬挂按键，
    ; 时间和根节点位置均为绝对值。随机、长间隔压缩和动态控制流等完整投影。
    _TLScanPages(job,opening:=false) {
        scan := job.scan, codes := ""
        loop 1024 {
            if scan.pos>job.nodes.Length {
                job.DeleteProp("scan")
                if !scan.down.Count && scan.time>0 && job.rev==this._tlRevision && (opening || IsObject(this._tlEarly)) {
                    scan.pages.Push({pos:scan.pos,time:scan.time})
                    if scan.compact {
                        ; 已逐个核对连续编号。反查直接使用按原位置存储的事件，不再建立两份字符串映射。
                        job.order := MacroEditGui.TimelineOrdinal(job.source,false,scan.idBase)
                        job.index := MacroEditGui.TimelineOrdinal(job.source,true,scan.idBase)
                        scan.codes .= codes
                        job.wire := scan
                    }
                    if opening {
                        job.directory := scan.pages
                        return
                    }
                    this._tlEarly.pages := scan.pages
                    this.ui.Update("MacroTimeline","TL_RANGE",job.rev "|" scan.time)
                }
                return
            }
            n := job.nodes[scan.pos], raw := n.text
            if n.children.Length {
                job.DeleteProp("scan")
                return
            }
            if scan.cache.Has(raw)
                spec := scan.cache[raw]
            else {
                if !RegExMatch(raw,"^(?:间隔_([0-9]{1,4})|按键_([A-Za-z0-9])_(按下|松开|点击_([0-9]{1,9})))\z",&m)
                    || (m[1]!="" && Integer(m[1])>400) {
                    job.DeleteProp("scan")
                    return
                }
                spec := {ms:Integer(m[1]!="" ? m[1] : m[4]!="" ? m[4] : 0),key:StrLower(m[2]),op:m[4]!="" ? "点击" : m[3]}
                if scan.cache.Count<2048 {
                    spec.code := Chr(256+scan.cache.Count)
                    spec.pos := scan.pos
                    scan.cache[raw] := spec
                } else
                    scan.compact := false
            }
            ; 文本编辑重建树后编号仍递增。逐项核对，重排或编号有缺口时保留完整 ID。
            if scan.compact {
                if scan.pos==1
                    scan.idBase := RegExMatch(n.id,"^n[1-9][0-9]{0,9}\z") ? Integer(SubStr(n.id,2))-1 : 0
                if n.id==("n" (scan.idBase+scan.pos))
                    codes .= spec.code
                else
                    scan.compact := false
            }
            if spec.op=="按下" {
                if scan.down.Has(spec.key) {
                    job.DeleteProp("scan")
                    return
                }
                scan.down[spec.key] := true
            } else if spec.op=="松开" {
                if !scan.down.Has(spec.key) {
                    job.DeleteProp("scan")
                    return
                }
                scan.down.Delete(spec.key)
            }
            scan.time += spec.ms, scan.pos++
            count := scan.pos-scan.pages[-1].pos
            if count>=128 && !scan.down.Count && scan.pos<=job.nodes.Length
                scan.pages.Push({pos:scan.pos,time:scan.time})
            else if count>=1024 {
                job.DeleteProp("scan")
                return
            }
        }
        if scan.compact
            scan.codes .= codes
    }

    _TLPage(parts,position:=0) {
        early := this._tlEarly
        if !IsObject(early) || !early.HasOwnProp("pages") || !this._TLSpanCurrent(early)
            || this._tlBusy || parts.Length!=4 || parts[2]!=early.rev || !IsInteger(parts[3]) || !IsInteger(parts[4])
            return
        if position && this.HasOwnProp("_tlPageRequest") {
            SetTimer(this._tlPageTick,0)
            this.DeleteProp("_tlPageRequest")
        }
        pages := early.pages, lo := 1, hi := pages.Length-1
        while lo<hi {
            mid := (lo+hi+1)//2
            if (position ? pages[mid].pos<=position : pages[mid].time<=parts[3])
                lo := mid
            else
                hi := mid-1
        }
        ; 左右预留相邻段，跨界拖动仍检查真实的固定间隔。
        from := pages[Max(1,lo-1)], end := Min(pages.Length,lo+2)
        while !position && end<pages.Length && pages[end].time<parts[4] && pages[end+1].pos-from.pos<=2048
            end++
        if this.ui.Query("MacroTimeline>TimelineBusy")=="1" || !this._TLSpanCurrent(early)
            return
        roots := this.MacroTreeViewCon.roots, nodes := []
        j := this._TLScope("r",nodes,Map(),GetLang("主宏") " …","",0,"",0,false,false)
        j.offset := from.pos-1, j.time := j.low := j.high := from.time
        loop pages[end].pos-from.pos {
            n := roots[j.offset+A_Index]
            nodes.Push(n)
            this._TLReadNode(j,n)
        }
        this._TLFinish(j)
        if j.unsafe || j.segment || j.time!=pages[end].time || !this._TLSpanCurrent(early)
            return
        this._TLMarkEdges(j)
        j.pages := pages, j.partial := true
        this._TLSendProjection(j,j,true)
    }

    class TimelineOrdinal {
        __New(source,blocks,idBase:=0) {
            this.idBase := idBase
            this.source := source
            this.blocks := blocks
        }
        Get(id,fallback) {
            if !RegExMatch(id,"^n[1-9][0-9]{0,9}\z")
                return fallback
            i := Integer(SubStr(id,2))-this.idBase
            if i<1 || i>this.source.Length
                return fallback
            ; 松开节点在顺序表中有位置，但不能作为独立事件被编辑。
            return !this.blocks ? i : this.source[i].id==id ? this.source[i] : fallback
        }
        Has(id) => this.Get(id,0)!=0
        __Item[id] {
            get {
                value := this.Get(id,0)
                if !value
                    throw UnsetItemError(id)
                return value
            }
        }
    }

    _TLRootJob(nodes,opening:=false) {
        job := this._TLScope("r",nodes,Map(),GetLang("主宏"),"",0,"",0,false,!opening)
        if this._tlLife && IsObject(this._tlHooks)
            job.configs := this._tlHooks.writes.Clone()
        else if this.HasOwnProp("_tlReuse") && this._tlReuse.Has("r")
            job.previous := this._tlReuse["r"]
        ; 固定根序列在读节点时同步建立索引。遇到复杂指令即退回通用解析。
        if nodes.Length>=10000 && !this._tlViews.Count && !job.HasOwnProp("previous") {
            job.fixed := Map(), job.index := Map(), job.source := [], job.order := Map(), job.refs := Map(), job.raw := []
            for store in [job.source,job.raw,job.blocks]
                store.Capacity := nodes.Length
        }
        job.stack.Push({nodes:nodes,pos:1})
        if opening || IsObject(this._tlEarly)
            job.scan := {compact:job.HasOwnProp("fixed"),codes:"",pos:1,time:0,pages:[{pos:1,time:0}],down:Map(),cache:Map()}
        return job
    }

    ; 在引擎握手和窗口创建期间只处理未展示的纯指令树。每个小批泵消息，
    ; 收到句柄立即让出，不提前发送窗口指令，也不等整份宏解析完毕。
    _TLPrepareOpening(handshake) {
        tree := this.MacroTreeViewCon, ui := this.ui
        if this._closed || !tree.HasOwnProp("_hasDebugMarks") || !this._tlFirst || this._tlViews.Count
            return
        start := A_TickCount
        try {
            if !this.HasOwnProp("_tlPrepared")
                this._tlPrepared := this._TLRootJob(tree.roots,true)
            job := this._tlPrepared
            while !this._closed && job.rev==this._tlRevision && this.ui==ui
                && (handshake ? !XAMLHost.daemonHwnd : !ui._deferredLoad) && A_TickCount-start<(handshake ? 700 : 250) {
                if job.HasOwnProp("scan")
                    this._TLScanPages(job,true)
                else if job.HasOwnProp("directory") && job.HasOwnProp("fixed") {
                    frame := job.stack[1]
                    if frame.pos>tree.roots.Length
                        break
                    loop Min(256,tree.roots.Length-frame.pos+1) {
                        if !this._TLFixedNode(job,tree.roots[frame.pos]) || !job.HasOwnProp("fixed") {
                            this.DeleteProp("_tlPrepared")
                            return
                        }
                        frame.pos++
                    }
                } else
                    break
                Sleep(-1)
            }
        } catch as e {
            if this.HasOwnProp("_tlPrepared")
                this.DeleteProp("_tlPrepared")
            try RMTLogUi("时间轴",e.Message,RMT_LV_WARN)
        }
    }

    ; 只传逻辑树已登记的图标键，不重复发送图片路径。
    _TLIcon(b) {
        if b.mark=="main"
            return ""
        tree := this.MacroTreeViewCon
        if !IsObject(tree) || !tree.HasOwnProp("_rowIcons")
            return ""
        ; 调用宏的虚拟节点不在当前树中，仍使用同一套指令图标映射。
        if tree.nodes.Has(b.id) && tree._rowIcons.Has(tree.nodes[b.id].icon)
            return tree._rowIcons[tree.nodes[b.id].icon]
        return tree._rowIcons.Get(this.GetCmdIconStr(b.raw),"")
    }

    _TLWindowReady(id,*) {
        if this._closed || !IsObject(this.ui) || this.ui.id!=id
            return
        ; 首包已经包含可编辑前缀。只启动剩余投影，不再次切换修订号或清空视口。
        if IsObject(this._tlEarly) && this._tlEarly.HasOwnProp("opening") && this._tlEarly.opening
            && this._tlFirst && this._TLSpanCurrent(this._tlEarly) {
            this._tlFirst := false
            this._ScheduleMinimapRefresh(false)
            if !this.HasOwnProp("_tlTick")
                this._tlTick := ObjBindMethod(this,"_TimelineBatch")
            SetTimer(this._tlTick,-1)
            return
        }
        job := this.HasOwnProp("_tlPrepared") ? this.DeleteProp("_tlPrepared") : ""
        rev := this._tlRevision
        this._ScheduleMinimapRefresh()
        if IsObject(job) && job.rev==rev && this._tlRevision==rev+1 && this._tlFirst {
            job.rev := this._tlRevision
            this._tlPrepared := job
        }
    }

    _BuildTimelineBatch() {
        if (this._closed || !this._tlVisible || !IsObject(this.ui) || this._sideMode)
            return
        if (!this.HasOwnProp("_tlMergedRev") || this._tlMergedRev!=this._tlRevision) {
            rev := this._tlRevision
            this._TLMergePressTriples()
            if rev!=this._tlRevision
                return
            this._tlMergedRev := this._tlRevision
        }
        job := this._tlJob
        if IsObject(job) && job.HasOwnProp("pending")
            return this._TLPublish(job)
        if (!IsObject(job)) {
            this._tlScopes := Map(),this._tlStack := Map(),this._tlVisits := 0
            nodes := this.MacroTreeViewCon.roots
            if this.HasOwnProp("_tlFirst") && this._tlFirst {
                this._tlFirst := false
                rev := this._tlRevision
                this._TLFirstRows(nodes)
                if rev!=this._tlRevision
                    return
            }
            if this.HasOwnProp("_tlPrepared") {
                prepared := this.DeleteProp("_tlPrepared")
                if prepared.nodes==nodes && prepared.rev==this._tlRevision && IsObject(this._tlEarly) && !this._tlViews.Count {
                    job := this._tlScopes["r"] := prepared
                    if job.HasOwnProp("directory") {
                        this._tlEarly.pages := job.DeleteProp("directory")
                        this.ui.Update("MacroTimeline","TL_RANGE",job.rev "|" this._tlEarly.pages[-1].time)
                    }
                }
            }
            if !IsObject(job)
                job := this._TLRootJob(nodes)
            this._tlJob := job
            if nodes.Length>=1000 && !IsObject(this._tlEarly)
                this.ui.Update("MacroTimeline","TL_LOADING",job.rev "|" this._TimelineField(GetLang("时间轴")) " …")
        }
        if job.HasOwnProp("scan")
            return this._TLScanPages(job)
        start := A_TickCount
        loop 256 {
            if !Mod(A_Index,32) && A_TickCount-start>=8
                break
            if (job.rev != this._tlRevision)
                return
            if (!job.stack.Length)
                break
            frame := job.stack[-1]
            if (frame.pos > frame.nodes.Length) {
                job.stack.Pop()
                continue
            }
            node := frame.nodes[frame.pos++]
            if job.HasOwnProp("fixed") && this._TLFixedNode(job,node)
                continue
            if !job.HasOwnProp("previous") || !this._TLReuseEvent(job,node)
                this._TLReadNode(job,node)
            if (A_TickCount - start >= 8)
                break
        }
        if (job.rev != this._tlRevision)
            return
        if (job.stack.Length)
            return
        if job.HasOwnProp("previous")
            job.DeleteProp("previous")
        this._TLFinish(job)
        if (job.rev != this._tlRevision)
            return
        this._tlReuse := Map()
        root := job
        job := this._tlScopes.Get(this._tlPath,root)
        if !job.HasOwnProp("index")
            job := root
        if this.HasOwnProp("_tlWrappedRows") && IsObject(this._tlWrappedRows) {
            dest := this.DeleteProp("_tlWrappedRows")
            if job==root && job.HasOwnProp("wrap") && this._TLJoin(job.raw)==dest.text {
                job.localRows := dest.rows, this._tlPicks := ""
                for pos in dest.picks
                    if job.nodes.Has(pos)
                        this._tlPicks .= "|" job.nodes[pos].id
                for pos,lane in dest.lanes
                    if job.nodes.Has(pos)
                        this._tlLanes[job.nodes[pos].id] := lane
                this._tlAutoRoot := dest.text
            }
        }
        if this.HasOwnProp("_tlLocalSelection") && IsObject(this._tlLocalSelection) {
            dest := this.DeleteProp("_tlLocalSelection")
            if dest.HasOwnProp("inlinePath") && this._tlScopes.Has(dest.inlinePath) {
                child := this._tlScopes[dest.inlinePath]
                child.localRows := dest.remap
                child.selection := ""
                for pos in dest.picks
                    if child.nodes.Length>=pos
                        child.selection .= "|" child.nodes[pos].id
            } else if job.path==this._tlPath && job.path!="r" {
                this._tlPicks := "", this._tlLanes := Map()
                job.localRows := dest.HasOwnProp("remap") ? dest.remap : Map()
                if dest.HasOwnProp("layout")
                    job.replayLayout := dest.layout
                for pos in dest.picks {
                    if pos>job.nodes.Length
                        continue
                    id := job.nodes[pos].id
                    this._tlPicks .= "|" id
                    if dest.lanes.Has(pos)
                        this._tlLanes[id] := dest.lanes[pos]
                }
            }
        }
        this._tlPath := job.path
        if this._tlLife && job==root
            job := this._TLHookProjection(root)
        this._TLSendProjection(job,root)
    }

    _TLIsDiamond(b) {
        return b.start==b.finish && b.mark!="axis" && b.mark!="main"
            && !b.HasOwnProp("paths") && !b.HasOwnProp("boundary")
            && (b.kind=="point" || b.kind=="motion" || b.kind=="wheel" || b.kind=="key" || b.kind=="mouse" || b.kind=="joy")
    }

    _TLRatioPacket(job) {
        table := this._TLRatioTable(job), result := ""
        if IsObject(table) {
            for pos,basis in table {
                if job.source.Has(pos) && job.raw[pos]==basis.raw
                    result .= job.source[pos].id ":" basis.hold ":" basis.pause ";"
            }
        }
        return result
    }

    _TLPacketHeader(job,root,partial,header) {
        ; 维持首包字段位置，只发送当前界面使用的文案。
        labels := Map(0,GetLang("主宏"),1,GetLang("轨道"),
            12,GetLang("同一个键尚未松开，又被按下。"),13,GetLang("这次松开没有对应的按下指令。"),
            15,GetLang("未松开"),16,GetLang("重复按下"),17,GetLang("独立松开"),18,GetLang("未知耗时"),
            20,GetLang("显示调用"),21,GetLang("生命周期"),22,GetLang("执行前宏"),23,GetLang("结束后宏"),24,GetLang("时间轴"))
        packet := job.rev "|" job.time "|" job.segment "|" XAMLHost.MacroBodyFontSize()
        loop 30
            packet .= "|" (labels.Has(A_Index-1) ? this._TimelineField(labels[A_Index-1]) : "")
        if !partial && this.HasOwnProp("_tlAuto") && this._tlAuto.Count && (!this.HasOwnProp("_tlAutoRoot") || this._tlAutoRoot!=this._TLJoin(root.raw))
            this._tlAuto := Map()
        job.stamps := Map(), root.stamps := job.stamps
        for serial,data in job.configs
            job.stamps[serial] := JSON.stringify(data,0)
        mode := CfgRead(SettingFile,SettingSection,"TimelineEditMode","0")
        this._tlEditMode := mode=="2" ? 2 : 0
        packet .= "|" job.blocks.Length "|" this._tlEditMode
            . "|" CfgRead(SettingFile,SettingSection,"TimelineSnap","1") "|" (this.HasOwnProp("_tlSeek") ? this._tlSeek : -1)
        edits := Map(0,GetLang("双击编辑"),1,GetLang("吸附"),2,GetLang("可用间隔不足"),3,GetLang("无法安全转换"),4,GetLang("按键端点不能放在随机或变量间隔内，请拖到任一侧边界"),5,GetLang("已到时间轴起点"),6,GetLang("持续时长"),7,GetLang("时间轴正在加载，请稍候"),
            8,GetLang("填充"),10,GetLang("扩容"),
            11,GetLang("每次间隔"),13,GetLang("开始时间"),14,GetLang("结束时间"),
            15,GetLang("次数"),16,GetLang("复制"),17,GetLang("剪切"),18,GetLang("禁用"),19,GetLang("删除"),
            20,GetLang("删除并收拢"),21,GetLang("剪切并收拢"),22,GetLang("收拢"),23,GetLang("保持时间"),26,GetLang("粘贴"))
        loop 35
            packet .= "|" (edits.Has(A_Index-1) ? this._TimelineField(edits[A_Index-1]) : "")
        ; 保持投影协议的 49 个轨道字段，已移除的工具不再发送文案。
        tracks := Map(0,"等待",1,"添加轨道",2,"不能在随机或变量间隔内插入指令",3,"目标位置已有指令",4,"压缩时长",5,"实际范围",6,"停留 500 ms 后放置",41,"已隐藏",42,"完整项",43,"跨界项",44,"轨道已锁定")
        loop 49
            packet .= "|" (tracks.Has(A_Index-1) ? this._TimelineField(GetLang(tracks[A_Index-1])) : "")
        packet .= header
        ; 第 157 字段传送本次编辑中调过时长的连点比例。模板行仍复用原始指令。
        packet .= "|"
        if !partial {
            if job.HasOwnProp("hooks") {
                for path in ["pre","post"]
                    packet .= this._TLRatioPacket(this._tlScopes[path])
            } else
                packet .= this._TLRatioPacket(job)
        }
        ; 预览按真实松开位置区分同一毫秒的内部事件和后续指令。
        packet .= "|"
        if !partial && !job.HasOwnProp("hooks") && job.blocks.Length<=2048 {
            for b in job.blocks {
                if !b.pair || !job.order.Has(b.pair)
                    continue
                stop := job.order[b.pair], lo := A_Index+1, hi := job.blocks.Length+1
                while lo<hi {
                    mid := (lo+hi)//2
                    if job.order.Get(job.blocks[mid].id,stop+1)<stop
                        lo := mid+1
                    else
                        hi := mid
                }
                packet .= b.id ":" lo ";"
            }
        }
        loop 42
            packet .= "|"
        ; 保留现有时间轴消息的字段位置。
        signalWords := Map(34,"缩放",49,"滚轮",50,"未知等待")
        loop 58 {
            label := signalWords.Get(A_Index-1,"")
            packet .= "|" this._TimelineField(label!="" ? GetLang(label) : "")
        }
        return packet
    }

    _TLSendProjection(job,root,partial := false,branchHeader := "") {
        currentPage := partial && job.HasOwnProp("offset") ? this._tlEarly : ""
        header := this._TLPreviewHeader(job)
        if (job.rev != this._tlRevision)
            return
        if branchHeader!="" {
            ; 复用根包的文案、编辑模式和样式；游标、作用域和命令数据属于分支自身。
            packet := job.rev "|" job.time "|" job.segment "|" branchHeader.labels "|" job.blocks.Length
                . branchHeader.controls "|-1|" branchHeader.edits header "|||" branchHeader.signals
            job.stamps := root.stamps
        } else
            packet := this._TLPacketHeader(job,root,partial,header)
        ; 固定间隔和普通按键的不可变字段只编码一次。配对、时间、分段与轨道始终逐事件写入。
        fields := Map()
        packed := job.HasOwnProp("fixed") && this.ui is XAMLHost
            && (!this.HasOwnProp("_tlLanes") || !this._tlLanes.Count) && (!this.HasOwnProp("_tlRemap") || !this._tlRemap.Count)
        if job.HasOwnProp("wire") {
            wire := job.DeleteProp("wire")
            if packed && wire.time==job.time && StrLen(wire.codes)==job.nodes.Length {
                ; Map 以字符串排序迭代，按首次出现时分配的码位写入模板。
                templates := []
                templates.Length := wire.cache.Count
                for raw,spec in wire.cache {
                    b := job.source[spec.pos]
                    op := spec.op=="按下" ? "D" : spec.op=="松开" ? "U" : spec.op=="点击" ? "C" : "G"
                    templates[Ord(spec.code)-255] := op "|" spec.key "|" spec.ms "|" this._TLCan(job,b)
                        . "|" this._TimelineField(b.label) "|" this._TimelineField(b.key) "|" this._TimelineField(b.target)
                        . "|" b.count "|" b.pause "|" b.hold "|" this._TLTreeField(b)
                }
                packet .= "`n~" (wire.idBase ? wire.idBase ":" : "") wire.codes
                for row in templates
                    packet .= "`n" row
                return this._TLPublish(job,packet)
            }
        }
        simple := !job.HasOwnProp("hooks") && !partial && job.blocks.Length>=512 && !job.readOnly && !job.segment && !job.unsafe
        childHeader := "", branches := ""
        rows := job.HasOwnProp("localRows") ? job.localRows : job.path=="r" && this.HasOwnProp("_tlRemap") ? this._tlRemap : Map()
        for b in job.blocks {
            if !Mod(A_Index,512)
                Sleep(-1)
            if (job.rev != this._tlRevision)
                return
            ; 固定根序列的重复行只传模板行号、独立节点、配对和两端时间。
            if packed && fields.Has(b.raw) {
                packet .= "`n!" fields[b.raw].line "|" b.id "|" b.pair "|" b.start "|" b.finish
                continue
            }
            lane := this.HasOwnProp("_tlLanes") ? this._tlLanes.Get(b.id,-1) : -1
            binding := lane>=0 ? "@" lane : rows.Get(job.order.Get(b.id,0),"")
            prefix := "`n" b.id "|" b.pair "|" b.kind "|" b.start "|" b.finish "|" b.segment "|" b.last "|" b.mark "|"
            cacheable := job.HasOwnProp("fixed") || simple && b.mark=="" && (b.kind=="gap" || b.kind=="key") && !b.HasOwnProp("boundary")
                && !b.HasOwnProp("dead") && RegExMatch(b.raw,"^(间隔_[0-9]+|按键_[a-zA-Z0-9]_(按下|点击)(_[0-9]+)*)$")
                && (!b.pair || !InStr(b.release,"|EH:"))
            if cacheable && fields.Has(b.raw) {
                row := fields[b.raw]
                packet .= prefix row.label b.hold row.key binding row.extra
                continue
            }
            localJob := job.HasOwnProp("hooks") ? job.hooks.Get(b.id,"") : job
            editable := IsObject(localJob) && !job.readOnly && !b.HasOwnProp("dead")
                && (this._TLCan(localJob,b) || (!partial && this._TLStandaloneKey(localJob,b))
                    || (!partial && b.kind=="wait" && (b.mark=="fixedWait" || b.mark=="randomWait") && !InStr(b.raw,"|EH:")))
            serial := b.mark=="main" ? "" : this._TLSerial(b.raw)
            flags := (editable ? 1 : 0) + (serial!="" ? 2 : 0) + (InStr(b.key,"⎖") ? 4 : 0)
            flags += (b.HasOwnProp("boundary") ? 8 : 0) + (b.HasOwnProp("dead") ? 16 : 0)
            flags += (b.HasOwnProp("lowVar") && b.lowVar ? 128 : 0) + (b.HasOwnProp("highVar") && b.highVar ? 256 : 0)
            if branchHeader!="" && (b.mark=="open" || b.mark=="up")
                flags += 512
            if partial
                flags := b.HasOwnProp("edges") && editable ? b.edges+1 : 0
            isDiamond := this._TLIsDiamond(b)
            if isDiamond && b.kind=="motion" && b.mark==""
                displayLabel := b.label (serial!="" ? " · " StrSplit(b.raw,"|EH:",,2)[1] : "")
            else
                displayLabel := isDiamond ? StrSplit(b.raw,"|EH:",,2)[1] : (serial!="" ? this._TLFace(b,serial) : b.label)
            labelFields := this._TimelineField(displayLabel) "|" flags "|" b.count "|"
            keyFields := "|" b.pause "|" this._TimelineField(b.key) "|" this._TimelineField(b.target) "|"
            extraFields := this._TLDetails(b) "|" this._TLSignalPacket(b) "|" this._TLIcon(b) "|" this._TLTreeField(b)
            if cacheable && fields.Count<2048
                fields[b.raw] := {label:labelFields,key:keyFields,extra:extraFields,line:A_Index}
            if this._TLInlineOwner(b) && job.path=="r" && !partial && !job.HasOwnProp("hooks") && b.HasOwnProp("paths") {
                if !IsObject(childHeader) {
                    h := StrSplit(StrSplit(packet,Chr(10),,2)[1],"|")
                    childHeader := {labels:this._TLHeaderFields(h,4,34),controls:"|" h[36] "|" h[37],
                        edits:this._TLHeaderFields(h,39,122),signals:this._TLHeaderFields(h,160,h.Length)}
                }
                for path in b.paths {
                    c := this._tlScopes[path]
                    if c.HasOwnProp("inline")
                        branches .= Chr(10) "^" path Chr(10) this._TLSendProjection(c,root,false,childHeader)
                }
            }
            packet .= prefix labelFields b.hold keyFields binding extraFields
        }
        if job.rev!=this._tlRevision || this._closed
            return
        if partial {
            if IsObject(currentPage) && !this._TLSpanCurrent(currentPage)
                return
            this._tlEarly := job
            this.ui.Update("MacroTimeline",job.HasOwnProp("offset") ? "TL_PAGE" : "TL_PREFIX",packet)
            return
        }
        if IsObject(branchHeader)
            return packet
        this._TLPublish(job,packet branches)
    }

    _TLHeaderFields(fields,first,last) {
        s := fields[first]
        loop last-first
            s .= "|" fields[first+A_Index]
        return s
    }

    _TLPublish(job,packet := unset) {
        ; 已经开始的拖动优先，松开后再升级视图。提交修改会作废本次后台结果。
        if IsObject(this._tlEarly) && this.ui.Query("MacroTimeline>TimelineBusy")=="1" {
            if IsSet(packet)
                job.pending := packet
            return
        }
        if (job.rev == this._tlRevision && !this._closed) {
            if job.HasOwnProp("pending")
                packet := job.DeleteProp("pending")
            this._tlEarly := ""
            this._tlJob := ""
            this._tlModel := job
            if job.path=="r" && this.HasOwnProp("_tlRestoreRows")
                this.DeleteProp("_tlRestoreRows")
            this._tlLanes := Map()
            this._tlRemap := Map()
            this._tlSeek := -1
            this.ui.Update("MacroTimeline", "TL_RESET", packet)
            if IsObject(this._tlPendingCut) {
                cut := this._tlPendingCut
                ; 其他层不高亮源指令，但仍允许 Esc 取消。
                this.ui.Update("MacroTimeline","TL_CUT",cut.source.path==job.path ? cut.ids : "otherScope")
                if cut.source.HasOwnProp("inline")
                    this._TLReply(cut.source.path,"TL_CUT",cut.ids)
            }
            if (this.HasOwnProp("_tlPicks") && this._tlPicks!="") {
                if job.HasOwnProp("localRows") {
                    ids := StrSplit(LTrim(this._tlPicks,"|"),"|")
                    first := job.index.Get(ids[1],"")
                    if IsObject(first)
                        this._ApplyTimelinePick([job.rev,first.id,first.pair,"1+" StrReplace(SubStr(this._tlPicks,2),"|","+")])
                }
                this.ui.Update("MacroTimeline","TL_SELECT",job.rev "|+" this._TLVisiblePicks(this._tlPicks))
                this._tlPicks := ""
            } else if (this.CurItemID)
                this._TimelineSelect(this.CurItemID)
            if job.path=="r" && !job.HasOwnProp("hooks") {
                for path,child in this._tlScopes
                    if child.HasOwnProp("selection") && child.selection!=""
                        this._TLReply(path,"TL_SELECT",job.rev "|+" child.selection)
            }
        }
    }

    ; 悬停只读逻辑树实际显示的文字。配对按键或合并连点取块对应的首个真实节点。
    _TLTreeField(b) {
        tree := this.MacroTreeViewCon
        if IsObject(tree) && tree.nodes.Has(b.id) {
            node := tree.nodes[b.id]
            text := tree._DisplayText(node.text,node)
        } else
            text := IsObject(tree) ? tree._DisplayText(b.raw) : CmdStripDebug(b.raw)
        return this._TimelineField(text,true)
    }

    _TimelineField(text,full:=false) {
        if text=="" || (full || StrLen(text)<=180) && !RegExMatch(text,"[[:cntrl:]%|&]")
            return text
        if !full
            text := RegExReplace(SubStr(text, 1, 180), "[[:cntrl:]]", " ")
        text := StrReplace(StrReplace(StrReplace(text, "%", "%25"), "|", "%7C"), "&", "%26")
        return full ? StrReplace(StrReplace(text,Chr(13),"%0D"),Chr(10),"%0A") : text
    }

    _TLVisiblePicks(ids) {
        if !IsObject(this._tlModel) || !this._tlModel.HasOwnProp("clickHeads")
            return ids
        visible := "", heads := this._tlModel.clickHeads
        for id in StrSplit(ids,"|")
            if id!=""
                visible .= "|" heads.Get(id,id)
        return visible
    }

    _TimelineSelect(id) {
        if (!this._tlVisible || this._sideMode || this._closed || !IsObject(this.ui))
            return
        ids := ""
        tree := this.MacroTreeViewCon
        if id && IsObject(this._tlEarly) && this._tlEarly.HasOwnProp("pages") && !this._tlEarly.order.Has(id) && tree.nodes.Has(id)
            this._TLPage(["P",this._tlRevision,0,0],tree.nodes[id].siblingIndex)
        if id && this.MultiSelectItems.Count>1 && this.MultiSelectItems.Has(id) {
            ids := "|+"
            for node in this.GetMultiSelectedItems() {
                if tree.GetParent(node)!=tree.GetParent(id) {
                    ids := ""
                    break
                }
                ids .= "|" node
            }
            if ids!=""
                return this.ui.Update("MacroTimeline","TL_SELECT",this._tlRevision this._TLVisiblePicks(ids))
        }
        while (id && tree.nodes.Has(id)) {
            ids .= "|" id
            id := tree.GetParent(id)
        }
        this.ui.Update("MacroTimeline", "TL_SELECT", this._tlRevision this._TLVisiblePicks(ids))
    }

    _OnTimelinePick(state, *) {
        if !this._tlVisible || this._sideMode || this._closed || this.EditModeCon.Value != 1
            return
        if state.Has("TimelinePick") {
            message := state["TimelinePick"], localPath := ""
            if SubStr(message,1,2)=="B," {
                branch := StrSplit(message,",",,3)
                if branch.Length!=3 || !this._TLActiveBranch(branch[2])
                    return
                localPath := branch[2], message := branch[3]
            }
            parts := StrSplit(message, ",", , 10)
            if parts[1]=="O" {
                if localPath=="" && parts.Length==3 && this._TLCurrent(parts[2]) {
                    b := this._tlModel.index.Get(parts[3],0)
                    this._tlOpenInline := IsObject(b) && this._TLInlineOwner(b) && b.HasOwnProp("paths") && this._tlModel.path=="r"
                        && !this._tlModel.HasOwnProp("hooks") ? b.id : ""
                }
                return
            }
            if localPath!=""
                parts.localPath := localPath
            if parts[1]=="L" {
                if parts.Length==4 && parts[2]==this._tlRevision && parts[3]==this._tlPath
                    && RegExMatch(parts[4],"^[0-9:;]*$")
                    this._TLLayout(parts[3],parts[4])
                return
            }
            if parts[1]=="P" {
                if parts.Length!=4 || !IsObject(this._tlEarly) || parts[2]!=this._tlRevision
                    return
                this._tlPageRequest := parts
                if !this.HasOwnProp("_tlPageTick")
                    this._tlPageTick := ObjBindMethod(this,"_TLReadPageRequest")
                SetTimer(this._tlPageTick,-10)
                return
            }
            SetTimer(ObjBindMethod(this, parts[1]=="E" ? "_TLEdit" : "_ApplyTimelinePick", parts), -1)
        }
    }

    _TLActiveBranch(path) {
        if !this.HasOwnProp("_tlOpenInline") || this._tlOpenInline=="" || !IsObject(this._tlModel)
            || this._tlModel.HasOwnProp("hooks") || this._tlModel.path!="r" || !this._tlScopes.Has(path)
            return false
        c := this._tlScopes[path]
        return c.HasOwnProp("inline") && c.parent=="r" && this._tlModel.source.Has(c.owner)
            && this._tlModel.source[c.owner].id==this._tlOpenInline
    }

    _TLReply(path,op,data) {
        if path!=""
            return this.ui.Update("MacroTimeline","TL_BRANCH",path "," op "," data)
        return this.ui.Update("MacroTimeline",op,data)
    }

    _TLReadPageRequest() {
        if this.HasOwnProp("_tlPageRequest")
            this._TLPage(this.DeleteProp("_tlPageRequest"))
    }

    _ApplyTimelinePick(parts) {
        if (this.DebugItemID || parts.Length != 4 || this._closed || parts[1] != this._tlRevision || !this._tlVisible)
            return
        if parts.HasOwnProp("localPath") && (!this._TLActiveBranch(parts.localPath) || this._tlScopes[parts.localPath].readOnly)
            return
        tree := this.MacroTreeViewCon
        id := parts[2]
        ; 目标宏正文只有临时节点，不能把它的选择或编辑交给主宏逻辑树。
        if parts.HasOwnProp("localPath") && (child := this._tlScopes[parts.localPath]).HasOwnProp("targetItem") {
            if parts[4]=="2" && child.order.Has(id)
                this._TLOpenTargetCommand(child,id)
            return
        }
        if (id == "")
            return this._ClearTreeSelection()
        if (!tree.nodes.Has(id))
            return
        path := []
        for endpoint in [id, parts[3]] {
            if (!tree.nodes.Has(endpoint))
                continue
            parent := tree.GetParent(endpoint)
            while parent {
                path.InsertAt(1, parent)
                parent := tree.GetParent(parent)
            }
        }
        for ancestor in path
            tree.Modify(ancestor, "Expand")
        this.CurItemID := id
        this.SetSingleMultiSelection(id)
        if (parts[3] != "" && tree.nodes.Has(parts[3]))
            this.SetMultiSelected(parts[3], true)
        if (SubStr(parts[4],1,2)=="1+") {
            model := parts.HasOwnProp("localPath") ? this._tlScopes[parts.localPath] : this._tlModel
            for blockId in StrSplit(SubStr(parts[4],3),"+") {
                if (blockId==id || !model.index.Has(blockId))
                    continue
                block := model.index[blockId]
                this.SetMultiSelected(block.id,true)
                if block.pair
                    this.SetMultiSelected(block.pair,true)
            }
        }
        tree.Modify(id, "Select")
        this.ui.Update("CardBd_" id, "BringIntoView", "")
        if (parts[4] == "2")
            this.OnDoubleClick(tree, id)
    }

    _TLNodeCmd(node) {
        return MySoftData.ParseCmdJoyDisplay(CmdStripCurPos(node.text))
    }

    _TLIsSimpleClick(cmd, &key, &hold) {
        args := SplitCommand(cmd)
        if (args.Length!=4 || GetCommandKey(args[1])!="按键" || CmdEnumKeyAct(args[3])!="点击" || !RegExMatch(args[4],"^\d+$"))
            return false
        key := args[2], hold := Integer(args[4])
        return true
    }

    _TLClickWait(wait, hold) {
        return RegExReplace(wait, "_\d+$", "_" hold)
    }

    _TLPressTriple(roots, i, &info, &click) {
        if (i+2>roots.Length)
            return false
        a := roots[i], b := roots[i+1], c := roots[i+2]
        if (a.HasOwnProp("tlExplicit") || a.children.Length || b.children.Length || c.children.Length || a.debugBp || b.debugBp || c.debugBp)
            return false
        press := this._TLNodeCmd(a), wait := this._TLNodeCmd(b), release := this._TLNodeCmd(c)
        down := SplitCommand(press), gap := SplitCommand(wait), up := SplitCommand(release)
        if (down.Length!=3 || gap.Length!=2 || up.Length!=3)
            return false
        if (GetCommandKey(down[1])!="按键" || CmdEnumKeyAct(down[3])!="按下" || GetCommandKey(gap[1])!="间隔" || !RegExMatch(gap[2],"^\d+$"))
            return false
        if (GetCommandKey(up[1])!="按键" || CmdEnumKeyAct(up[3])!="松开" || StrLower(down[2])!=StrLower(up[2]))
            return false
        hold := Integer(gap[2])
        click := down[1] "_" down[2] "_" GetLang("点击") "_" hold
        info := {press:press, wait:wait, release:release, key:down[2], hold:hold}
        return true
    }

    _TLRefreshClickTriple(id) {
        tree := this.MacroTreeViewCon
        if !tree.nodes.Has(id)
            return
        node := tree.nodes[id]
        if !node.HasOwnProp("tlTriple")
            return
        cmd := this._TLNodeCmd(node)
        if !this._TLIsSimpleClick(cmd, &key, &hold) || StrLower(key)!=StrLower(node.tlTriple.key) {
            node.DeleteProp("tlTriple")
            return
        }
        node.tlTriple.wait := this._TLClickWait(node.tlTriple.wait, hold)
        node.tlTriple.hold := hold
    }

    _TLCaptureClickTriples() {
        list := []
        for i,node in this.MacroTreeViewCon.roots {
            if node.HasOwnProp("tlExplicit")
                list.Push({index:i,explicit:true})
            else if node.HasOwnProp("tlTriple")
                list.Push({index:i, press:node.tlTriple.press, wait:node.tlTriple.wait, release:node.tlTriple.release,
                    key:node.tlTriple.key, hold:node.tlTriple.hold})
        }
        return list
    }

    _TLApplyClickTriples(list, plan:="") {
        roots := this.MacroTreeViewCon.roots
        for item in list {
            index := item.index
            if IsObject(plan) {
                if !plan.mapped.Has(index)
                    continue
                index := plan.mapped[index]
            }
            if (index<1 || index>roots.Length)
                continue
            node := roots[index], cmd := this._TLNodeCmd(node)
            if item.HasOwnProp("explicit") {
                node.tlExplicit := true
                continue
            }
            if !this._TLIsSimpleClick(cmd, &key, &hold) || StrLower(key)!=StrLower(item.key)
                continue
            node.tlTriple := {press:item.press, wait:this._TLClickWait(item.wait, hold), release:item.release, key:item.key, hold:hold}
        }
        if (!this._tlVisible || this.EditModeCon.Value!=1) && list.Length
            this._TLSplitPressTriples()
    }

    _TLExpandedParts(node) {
        cmd := this._TLNodeCmd(node)
        if node.HasOwnProp("tlTriple") && this._TLIsSimpleClick(cmd, &key, &hold) && StrLower(key)==StrLower(node.tlTriple.key)
            return [node.tlTriple.press, this._TLClickWait(node.tlTriple.wait, hold), node.tlTriple.release]
        return [cmd]
    }

    _TLExportRoots() {
        text := ""
        for node in this.MacroTreeViewCon.roots {
            if (node.text=="" || SubStr(node.text,1,1)=="⎖")
                continue
            for cmd in this._TLExpandedParts(node)
                text .= cmd ","
        }
        return Trim(text, ",")
    }

    _TLMergePressTriples() {
        if (this._sideMode || !this._tlVisible || this.EditModeCon.Value!=1 || !IsObject(this.MacroTreeViewCon))
            return
        roots := this.MacroTreeViewCon.roots, cmds := [], carried := [], explicit := [], indexMap := Map(), i := 1, changed := false
        while i<=roots.Length {
            if this._TLPressTriple(roots, i, &info, &click) {
                cmds.Push(click), carried.Push(info)
                indexMap[i] := cmds.Length, indexMap[i+1] := cmds.Length, indexMap[i+2] := cmds.Length
                i += 3, changed := true
                continue
            }
            node := roots[i]
            cmds.Push(this._TLNodeCmd(node))
            carried.Push(node.HasOwnProp("tlTriple") ? node.tlTriple : "")
            if node.HasOwnProp("tlExplicit")
                explicit.Push(cmds.Length)
            indexMap[i] := cmds.Length
            i++
        }
        if !changed
            return ""
        dirty := this.HasOwnProp("_dirty") && this._dirty
        this.InitTreeView(this._TLJoin(cmds))
        roots := this.MacroTreeViewCon.roots
        if (roots.Length==carried.Length) {
            for index in explicit
                roots[index].tlExplicit := true
            for index,info in carried {
                if IsObject(info)
                    roots[index].tlTriple := info
            }
        }
        if this.HasOwnProp("_dirty")
            this._dirty := dirty
        this._tlMergedRev := this._tlRevision
        return indexMap
    }

    _TLSplitPressTriples() {
        if !IsObject(this.MacroTreeViewCon)
            return
        cmds := [], changed := false, explicit := []
        for node in this.MacroTreeViewCon.roots {
            if node.HasOwnProp("tlExplicit")
                explicit.Push(cmds.Length+1)
            parts := this._TLExpandedParts(node)
            if (parts.Length>1)
                changed := true
            for cmd in parts
                cmds.Push(cmd)
        }
        if !changed
            return
        dirty := this.HasOwnProp("_dirty") && this._dirty
        this.InitTreeView(this._TLJoin(cmds))
        for i in explicit
            this.MacroTreeViewCon.roots[i].tlExplicit := true
        if this.HasOwnProp("_dirty")
            this._dirty := dirty
    }
