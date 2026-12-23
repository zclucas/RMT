    ; 只处理根层连续确定时间段。原树和投影始终不参与候选修改。
    _TLIndex(job, roots) {
        job.index := Map(), job.source := Map(), job.order := Map(), job.refs := Map()
        job.raw := []
        ; 同一轮索引内复用规范化结果，引用计数和位置仍按每个节点累加。
        normalized := Map()
        background := roots.Length>=10000 && this.HasOwnProp("_tlJob") && this._tlJob==job
        for i, n in roots {
            if background && !Mod(i,1024) {
                Sleep(-1)
                if job.rev!=this._tlRevision
                    return false
            }
            if normalized.Has(n.text) {
                entry := normalized[n.text]
                raw := entry.raw, serial := entry.serial
            } else {
                raw := MySoftData.ParseCmdJoyDisplay(CmdStripCurPos(n.text))
                serial := this._TLSerial(raw)
                if roots.Length>=512 && normalized.Count<2048
                    normalized[n.text] := {raw:raw,serial:serial}
            }
            job.raw.Push(raw), job.order[n.id] := i
            if serial
                job.refs[serial] := job.refs.Get(serial, 0) + 1
        }
        for b in job.blocks {
            if background && !Mod(A_Index,1024) {
                Sleep(-1)
                if job.rev!=this._tlRevision
                    return false
            }
            job.index[b.id] := b
            if job.order.Has(b.id) {
                job.source[job.order[b.id]] := b
                b.raw := job.raw[job.order[b.id]]
            }
            if b.pair && job.order.Has(b.pair)
                job.source[job.order[b.pair]] := b, b.release := job.raw[job.order[b.pair]]
        }
        return true
    }

    _TLSerial(raw) {
        if (raw=="" || RegExMatch(raw,"^[^_0-9]+_"))
            return ""
        SplitSerialTextAndNumbers(GetCmdStr(StrSplit(raw, "_", , 2)[1]), &name, &num)
        return num == "" ? "" : GetCommandKey(name) num
    }

    _TLCan(job, b) {
        return !InStr(b.raw,"|EH:") && !InStr(b.release,"|EH:") && !b.HasOwnProp("dead") && !IsPulseTriggerKey(b.key) && job.order.Has(b.id) && (b.mark == "" || b.mark=="random" || b.mark=="randvar" || b.mark=="variable") && b.segment == b.last
            && (b.kind == "gap" || (b.identity != "" && (!b.pair || job.order.Has(b.pair))))
    }

    _TLStandaloneKey(job,b) {
        return (b.mark=="open" || b.mark=="up" || b.mark=="repeat") && b.identity!=""
            && !IsPulseTriggerKey(b.key) && !b.HasOwnProp("unsafe") && this._TLIsAtom(job,b)
    }

    _TLIsAtom(job, b) {
        return IsObject(b) && job.order.Has(b.id) && !b.pair && b.start == b.finish
            && b.kind != "gap" && b.kind != "comment" && b.kind != "disabled"
            && b.mark != "axis" && b.mark != "main" && !b.HasOwnProp("paths") && !b.HasOwnProp("boundary")
            && !b.HasOwnProp("dead") && !InStr(b.raw, "|EH:")
    }

    _TLSwapBlocks(job,ids) {
        items := StrSplit(ids,"+")
        if items.Length!=2 || !job.index.Has(items[1]) || !job.index.Has(items[2])
            this._TLFail()
        first := job.index[items[1]], second := job.index[items[2]]
        if this._TLIsAtom(job,first) && this._TLIsAtom(job,second) && first.segment==second.segment {
            i1 := job.order[first.id], i2 := job.order[second.id]
            p := this._TLBase(job,"swapBlocks")
            tmp := p.out[i1], p.out[i1] := p.out[i2], p.out[i2] := tmp
            p.mapped[i1] := i2, p.mapped[i2] := i1
            p.picks.Push(i2)
            p.focus := {start:second.start,finish:second.start}
            return p
        }
        times := Map()
        for b in [first,second] {
            if !this._TLCan(job,b) || b.mark!="" || b.identity=="" || b.finish<=b.start || b.segment!=first.segment
                this._TLFail()
            start := b==first ? second.start : first.start
            if start>0x1FFFFFFFFFFFFFFF-(b.finish-b.start)
                this._TLFail()
            end := start+(b.finish-b.start)
            times[b.id] := {start:start,finish:end}
        }
        return this._TLPlan(job,"swap",ids,0,0,true,times)
    }

    ; 固定下限可被前面的事件消耗，变量上限保留原表达式。
    _TLFixedPrefix(g) {
        return (g.mark=="random" || (g.mark=="randvar" && !g.lowVar && g.highVar)) && !InStr(g.raw,"|EH:") ? g.low : 0
    }

    _TLRemainingRange(p,g,used) {
        return g.mark=="random" ? this._TLRangeRaw(p,g,g.low-used,g.high-used)
            : this._TLRandVarRaw(p,g,"lower",g.low-used)
    }

    _TLAtomMove(job,id,targetMs,afterId:="",preview:=0,locked:="") {
        if (!IsInteger(targetMs) || targetMs<0 || targetMs>0x1FFFFFFFFFFFFFFF || !job.index.Has(id))
            this._TLFail()
        atom := job.index[id]
        ; 紧邻的按下和松开可作为整体移动，不允许撕开中间还有其他指令的配对。
        paired := atom.pair && atom.start==atom.finish && this._TLCan(job,atom)
            && job.order[atom.pair]==job.order[id]+1
        if !paired && !this._TLIsAtom(job,atom)
            this._TLFail()
        ; 紧靠同轨原子时按指令顺序插入，零时长配对必须整体保留。
        afterPos := 0
        if afterId!="" {
            prev := job.index.Get(afterId,"")
            if !IsObject(prev) || prev==atom || prev.segment!=atom.segment || prev.start!=targetMs
                || prev.finish!=targetMs || !job.order.Has(prev.id)
                this._TLFail()
            afterPos := job.order[prev.id]
            if prev.pair {
                if job.order.Get(prev.pair,0)!=afterPos+1
                    this._TLFail()
                afterPos++
            } else if !this._TLIsAtom(job,prev)
                this._TLFail()
        }
        ; 单独按下或松开不能越过同键事件，否则会改变原有配对。
        if atom.key!="" {
            for other in job.blocks {
                if other==atom || other.segment!=atom.segment || other.target!=atom.target || !job.order.Has(other.id)
                    continue
                if other.finish<Min(atom.start,targetMs) || other.start>Max(atom.start,targetMs)
                    continue
                otherPos := job.order[other.id]
                ; 同键结束点允许紧接着插入原子，配对块须排在实际松开指令之后。
                if (!afterPos && targetMs==other.finish && other.start<targetMs && other.last==atom.segment
                    && this._TLStandaloneKey(job,atom) && other.identity==atom.identity) {
                    endPos := other.pair ? job.order.Get(other.pair,0) : otherPos
                    if (endPos && endPos<job.order[id])
                        afterPos := endPos
                }
                ; 已指定插入位置时直接比较指令顺序，同一毫秒内也不能跨过同键事件。
                if otherPos<job.order[id]
                    crosses := afterPos ? afterPos<job.order.Get(other.pair,otherPos) : targetMs<=other.finish
                else
                    crosses := afterPos ? afterPos>=otherPos : targetMs>other.start
                if !crosses
                    continue
                for key in StrSplit(atom.key,"⎖")
                    for k in StrSplit(other.key,"⎖")
                        if key=k
                            this._TLFail("同键时间冲突")
            }
        }
        srcPos := job.order[id], p := this._TLBase(job,"atomMove")
        if paired
            p.releasePos := srcPos+1
        p := this._TLPlaceAtom(p,job.raw[srcPos],targetMs,atom.segment,srcPos,afterPos,preview)
        if !preview && targetMs!=atom.start
            this._TLRejoinClicks(p,srcPos,locked)
        return p
    }

    ; 从原子原来的位置向两侧寻找点击，只跨过固定间隔。
    _TLClickNeighbor(job,i,step,&gap) {
        gap := 0
        while job.source.Has(i) {
            b := job.source[i]
            if b.kind!="gap"
                return i
            if b.mark!="" || !this._TLPlain(job.raw[i])
                break
            gap += b.hold, i += step
        }
        return 0
    }

    _TLClickSignature(job,i) {
        b := job.source[i], raw := job.raw[i]
        if (b.kind!="key" && b.kind!="joy" && b.kind!="mouse") || b.mark!="" || b.hold<0
            || !this._TLCan(job,b) || RegExMatch(raw,"[▶⭐🚫]")
            return ""
        serial := this._TLSerial(raw)
        if !serial {
            args := SplitCommand(raw)
            return args.Length>=3 && args.Length<=6 ? args[1] "_" args[2] : ""
        }
        data := job.configs.Get(serial,"")
        if !IsObject(data) || (data.HasOwnProp("ErrMode") && data.ErrMode!="" && data.ErrMode!="stop")
            return ""
        if data.HasOwnProp("MouseMoveMode") && CmdEnumMoveMode(data.MouseMoveMode)!="不移动"
            && !(data.HasProp("NoMove") && data.NoMove)
            return ""
        d := data.Clone()
        fields := d.HasOwnProp("KeyType") && !KeyUsesTargetWindow(d)
            ? ["KeyType","Count","IntervalTime"] : ["Type","ActionType","OperateType","ClickCount","ClickInterval"]
        fields.Push("SerialStr")
        for name in fields
            if d.HasOwnProp(name)
                d.DeleteProp(name)
        return RegExReplace(raw,"^[^_]*?\K\d+(?=_|$)","",,1) "_" JSON.stringify(d,0)
    }

    _TLRejoinClicks(p,src,locked) {
        if MainSoftData.IntervalFloat || MainSoftData.PreIntervalFloat || MainSoftData.HoldFloat
            return
        job := p.job, stop := p.HasOwnProp("releasePos") ? p.releasePos : src
        first := this._TLClickNeighbor(job,src-1,-1,&left)
        last := this._TLClickNeighbor(job,stop+1,1,&right)
        if !first || !last
            return
        a := job.source[first], z := job.source[last], sig := this._TLClickSignature(job,first)
        if sig=="" || a.identity!=z.identity || a.hold!=z.hold || this._TLClickSignature(job,last)!=sig
            return
        if a==z {
            ; 原子位于一次按住期间，先还原这一击，再接回左右两段连点。
            if !a.pair || job.order[a.id]!=first || job.order[a.pair]!=last || left+right!=a.hold
                return
            count := 1, pause := -1, sides := []
            for step in [-1,1] {
                pos := this._TLClickNeighbor(job,step<0 ? first-1 : last+1,step,&gap)
                if !pos
                    continue
                b := job.source[pos]
                if b.pair || b.identity!=a.identity || b.hold!=a.hold || (b.count>1 && gap!=b.pause)
                    || this._TLClickSignature(job,pos)!=sig
                    continue
                ; 已有连点的间隔优先，避免把首击并入左侧节奏不同的单击。
                if b.count>1 {
                    if pause>=0 && pause!=gap
                        return
                    pause := gap
                }
                sides.Push({pos:pos,gap:gap})
            }
            for side in sides {
                pos := side.pos, gap := side.gap, b := job.source[pos]
                if pause>=0 && pause!=gap
                    continue
                if pos<first
                    first := pos
                else
                    last := pos
                count += b.count, pause := gap, template := b
            }
            if count==1
                return
        } else {
            pause := left+right, count := a.count+z.count, template := a
            if a.pair || z.pair || (a.count>1 && a.pause!=pause) || (z.count>1 && z.pause!=pause)
                return
        }
        if pause>2147483647 || count>2147483647
            || job.source[last].finish-job.source[first].start!=count*a.hold+(count-1)*pause
            return
        for id in StrSplit(locked,"+") {
            pos := job.order.Get(id,0)
            if pos>=first && pos<=last
                return
        }
        ; 新落点仍在这几行之内、存在断点或显式拆分时，保留原结构。
        head := p.mapped.Get(first,0), next := head
        if !head
            return
        loop last-first+1 {
            i := first+A_Index-1
            if i==src || i==stop
                continue
            node := job.nodes[i]
            if p.mapped.Get(i,0)!=next || p.out[next]!=job.raw[i] || node.HasOwnProp("tlExplicit")
                || node.HasOwnProp("tlTriple") || (node.HasOwnProp("debugBp") && node.debugBp)
                return
            next++
        }
        merged := template.Clone(), merged.count := count, merged.pause := pause
        removed := Map()
        loop next-head-1
            removed[head+A_Index] := head
        this._TLCompactRows(p,removed,Map(head,this._TLKey(p,merged,"点击")))
    }

    ; 粘贴与移动共用落点拆分逻辑。源位置为零时保留原指令。
    _TLPlaceAtom(p,atomRaw,targetMs,targetSeg,srcPos:=0,afterPos:=0,preview:=0) {
        job := p.job
        p.out := [], p.mapped.Clear(), p.auto.Clear(), p.picks := []
        p.focus := {start:targetMs,finish:targetMs}
        placed := false, segEnd := 0, seenSeg := false
        for i, raw in job.raw {
            if (i == srcPos || (p.HasOwnProp("releasePos") && i==p.releasePos))
                continue
            b := job.source.Get(i,"")
            if !IsObject(b)
                this._TLFail()
            if afterPos {
                this._TLEmit(p,raw,i,false,job.path=="r" && this._tlAuto.Has(i))
                if i==afterPos {
                    this._TLEmit(p,atomRaw,srcPos,true)
                    placed := true
                }
                continue
            }
            if b.pair {
                if (i == job.order[b.id])
                    s := b.start, e := b.start, seg := b.segment
                else
                    s := b.finish, e := b.finish, seg := b.last
            } else {
                s := b.start, e := b.finish, seg := b.segment
            }
            if (!placed && seenSeg && seg > targetSeg) {
                if (targetMs > segEnd)
                    this._TLEmit(p,GetLang("间隔") "_" (targetMs - segEnd),0,false,true)
                this._TLEmit(p,atomRaw,srcPos,true)
                placed := true
            }
            if (seg == targetSeg) {
                seenSeg := true
                if !placed {
                    if (targetMs == s) {
                        this._TLEmit(p,atomRaw,srcPos,true)
                        placed := true
                    } else if (s < targetMs && targetMs < e) {
                        if (b.kind=="gap" && targetMs-s<=this._TLFixedPrefix(b)) {
                            used := targetMs-s
                            this._TLEmit(p,GetLang("间隔") "_" used,0,false,true)
                            this._TLEmit(p,atomRaw,srcPos,true)
                            this._TLEmit(p,this._TLRemainingRange(p,b,used),i)
                            placed := true, segEnd := Max(segEnd,e)
                            continue
                        }
                        if (b.kind=="gap" && b.mark=="" && !InStr(raw,"|EH:")) {
                            this._TLEmit(p,this._TLDuration(p,b,targetMs-s),i)
                            this._TLEmit(p,atomRaw,srcPos,true)
                            this._TLEmit(p,GetLang("间隔") "_" (e - targetMs),0,false,true)
                            placed := true, segEnd := Max(segEnd,e)
                            continue
                        }
                        if b.kind=="gap"
                            this._TLFail("不能放入不确定间隔")
                        if InStr(raw,"|EH:") || b.HasOwnProp("dead") || InStr(raw,"🚫")
                            this._TLFail("拆分会改变指令的执行条件")
                        if (b.kind=="key" || b.kind=="joy" || b.kind=="mouse") && !b.pair && b.mark=="" {
                            serial := this._TLSerial(raw)
                            if serial {
                                data := job.configs[serial]
                                if !data.HasOwnProp("KeyType") && !data.HasOwnProp("KeyArr") {
                                    if !data.HasOwnProp("MouseMoveMode") || (CmdEnumMoveMode(data.MouseMoveMode)!="不移动"
                                        && !(data.HasProp("NoMove") && data.NoMove))
                                        this._TLFail("拆分会重复执行鼠标移动")
                                    if !data.HasOwnProp("ClickCount") || (!data.HasOwnProp("ActionType") && !data.HasOwnProp("OperateType"))
                                        this._TLFail("该指令不支持拆分为按下和松开")
                                }
                                if data.HasOwnProp("ErrMode") && data.ErrMode!="" && data.ErrMode!="stop"
                                    this._TLFail("拆分会改变指令的执行条件")
                            } else if SplitCommand(raw).Length>6
                                this._TLFail("该指令不支持拆分为按下和松开")
                            ; 预览只反馈落点和锁定冲突，松手后才生成拆分指令及配置。
                            if preview && b.count>1 {
                                check := this._TLBase(job,"atomMove")
                                check.affected := 1
                                check.mapped.Delete(i)
                                return check
                            }
                            this._TLInsertKeyPoint(p,b,i,targetMs,atomRaw,srcPos)
                            p.affected++
                            if (p.affected<=4)
                                p.impacts .= "  " b.label " → " GetLang("按下") "/" GetLang("松开")
                            placed := true, segEnd := Max(segEnd,e)
                            continue
                        }
                        this._TLFail("该指令不支持拆分为按下和松开")
                    }
                }
                segEnd := Max(segEnd,e)
            }
            this._TLEmit(p,raw,i,false,job.path=="r" && this._tlAuto.Has(i))
        }
        if !placed {
            if (targetMs > segEnd)
                this._TLEmit(p,GetLang("间隔") "_" (targetMs - segEnd),0,false,true)
            this._TLEmit(p,atomRaw,srcPos,true)
        }
        return p
    }

    _TLInsertKeyPoint(p,b,i,targetMs,atomRaw,srcPos) {
        s := b.start
        ; 只拆落点所在的一次点击，两侧完整的连点各保留一条指令。
        cycle := b.hold+b.pause, index := (targetMs-s)//cycle
        offset := targetMs-s-index*cycle
        inside := offset>0 && offset<b.hold
        before := index+(offset>=b.hold), after := b.count-before-inside
        part := b.Clone(), part.count := before
        if before
            this._TLEmit(p,this._TLKey(p,part,"点击"),i)
        p.now := before ? s+(before-1)*cycle+b.hold : s
        if inside {
            this._TLDelay(p,targetMs-offset-p.now)
            this._TLEmit(p,this._TLKey(p,b,"按下"),before ? 0 : i,false,false,i)
        }
        this._TLDelay(p,targetMs-p.now)
        this._TLEmit(p,atomRaw,srcPos,true)
        if inside {
            this._TLDelay(p,b.hold-offset)
            this._TLEmit(p,this._TLKey(p,b,"松开"))
        }
        if after {
            this._TLDelay(p,s+(b.count-after)*cycle-p.now)
            part.count := after
            this._TLEmit(p,this._TLKey(p,part,"点击"),0,false,false,i)
        }
        p.DeleteProp("now")
    }

    _TLFail(word := "无法安全转换") {
        throw ValueError(GetLang(word))
    }

    ; 从松开端向前消耗固定等待。零时长事件保持顺序，不动外部间隔。
    _TLPairRight(job,focus,pos,z) {
        stop := job.order[focus.pair], delta := z-focus.finish
        p := this._TLBase(job,"right")
        p.focus := focus.Clone(), p.focus.finish := z, p.focus.hold := z-focus.start
        p.picks.Push(pos), p.shiftAfter := stop-1
        if !delta
            return p
        i := stop-1
        while i>pos {
            g := job.source[i]
            if g.kind=="gap" {
                if g.mark!="" || InStr(g.raw,"|EH:")
                    this._TLFail("不能放入不确定间隔")
                ms := Max(0,g.hold+delta)
                if ms>2147483647
                    this._TLFail("可用间隔不足")
                p.out[i] := this._TLDuration(p,g,ms)
                delta += g.hold-ms
                p.shiftAfter := i
                if !delta
                    return p
            } else if delta>0
                break
            else if !g.pair && g.finish>g.start
                this._TLFail("内部指令需要保留执行时间")
            i--
        }
        if delta<0 || delta>2147483647
            this._TLFail("可用间隔不足")
        p.out.InsertAt(stop,this._TLWaitText(delta))
        loop job.raw.Length-stop+1 {
            i := job.raw.Length-A_Index+1
            p.mapped[i] := i+1
            if p.auto.Has(i)
                p.auto[i+1] := p.auto.Delete(i)
        }
        p.auto[stop] := true
        return p
    }

    _TLRatioTable(job) {
        if job.HasOwnProp("hookField")
            return this._tlHooks.HasOwnProp("ratios") ? this._tlHooks.ratios.Get(job.path,0) : 0
        return this._tlRatios.Get(job.path,0)
    }

    _TLRatio(job,b,pos) {
        table := this._TLRatioTable(job)
        if IsObject(table) && table.Has(pos) {
            basis := table[pos]
            if basis.raw==b.raw
                return basis
        }
        return b
    }

    _TLPlan(job, op, ids, a, z, keep := true, input := "") {
        if (!IsInteger(a) || !IsInteger(z) || Min(a,z) < 0 || Max(a,z) > 0x1FFFFFFFFFFFFFFF)
            this._TLFail()
        if (op=="downEdge" || op=="upEdge" || op=="lower" || op=="upper" || op=="fixed" || op=="retry" || op=="timeout" || op=="times")
            return this._TLParameter(job,op,ids,a,z)
        stamping := op=="stamp"
        if stamping {
            clip := input, input := clip.parts[1].raw
        }
        adding := op=="add" || stamping
        selected := Map()
        if adding {
            sample := {id:"new", text:input, children:[]}
            tmp := {blocks:[],time:0,segment:0,configs:job.configs.Clone(),held:Map()}
            serial := this._TLSerial(input)
            if (serial && !job.configs.Has(serial))
                this._TLFail()
            this._TimelineParse(tmp, sample)
            focus := tmp.blocks[1]
            keyAtom := stamping && (clip.parts[1].mark=="open" || clip.parts[1].mark=="up")
            if (IsPulseTriggerKey(focus.key) || tmp.segment || (!keyAtom && (tmp.held.Count || focus.mark)) || !(focus.identity || focus.kind == "gap" || focus.kind == "comment"))
                this._TLFail()
            focus.start := a, focus.finish += a, focus.segment := z
            if (InStr(input,",") || RegExMatch(input,"[\r\n，⫶]"))
                this._TLFail()
        } else {
            for id in StrSplit(ids, "+") {
                if !job.index.Has(id) || (!this._TLCan(job,job.index[id])
                    && !(keep && (op=="delete" || op=="move") && this._TLStandaloneKey(job,job.index[id])))
                    this._TLFail()
                selected[id] := true
            }
            focus := job.index[StrSplit(ids, "+")[1]]
        }
        p := {job:job, op:op, focus:focus, selected:selected, parts:[], writes:Map(), events:[], gaps:[],
            gapPos:1, out:[], auto:Map(), affected:0, impacts:"", mapped:Map(), picks:[], keep:keep, inserted:adding,
            before:0, limit:job.time, bounded:false, tail:false, start:1, stop:job.raw.Length, change:0}
        ; 单独按下和松开保留为原始事件，只有调间隔时才跟随后续指令平移。
        p.openKeys := Map()
        passKeys := keep && (stamping || op=="delete" || op=="right" || op=="left" || op=="move" || op=="gap" || op=="resize")
        p.anchorRandom := passKeys && op!="gap"
        pos := adding ? job.raw.Length+1 : job.order[focus.id]
        if op=="right" && selected.Count==1 && focus.pair && a==focus.start && z>=a
            return this._TLPairRight(job,focus,pos,z)
        loop job.raw.Length {
            i := A_Index
            if !job.source.Has(i)
                this._TLFail()
            b := job.source[i]
            if (b.segment == focus.segment && this._TLCan(job,b))
                continue
            if passKeys && b.segment==focus.segment && this._TLStandaloneKey(job,b) {
                if b.mark=="open" && (op=="move" || !selected.Has(b.id))
                    p.openKeys[b.identity] := i
                continue
            }
            left := adding ? (b.segment < focus.segment || (b.segment == focus.segment && b.finish <= a && (b.kind == "comment" || b.kind=="container" || b.kind=="wait"))) : i < pos
            if left {
                p.start := i+1, p.before := b.finish
                p.openKeys.Clear()
            } else {
                p.stop := i-1, p.limit := b.start, p.bounded := true
                break
            }
        }
        if (!adding && focus.kind=="gap" && z<focus.start)
            this._TLFail()
        if (adding && (a<p.before || (p.bounded && a>p.limit)))
            this._TLFail()
        if (p.limit > 0x1FFFFFFFFFFFFFFF || (adding && focus.segment > job.segment))
            this._TLFail()
        for id in selected {
            b := job.index[id]
            if (job.order[id] < p.start || job.order[id] > p.stop || (b.pair && job.order[b.pair]>p.stop))
                this._TLFail()
        }
        if (selected.Count>1 && op!="move" && op!="delete" && op!="swap")
            this._TLFail()
        if (op=="lead") {
            if (focus.kind=="gap" || focus.identity=="" || z<focus.start)
                this._TLFail()
            p.change := z-focus.start, p.cut := focus.start, p.lead := true
            if (p.change<1)
                this._TLFail()
            selected.Clear()
        }
        if (!adding && (focus.mark=="random" || focus.mark=="randvar") && op!="lower" && op!="upper")
            this._TLFail()
        if (!adding && focus.mark=="variable" && op!="gap")
            this._TLFail()
        ; 连点按总跨度同比缩放，最后一次点击后没有间隔。用取整后的实际时长定位另一端。
        if !adding && focus.count>1 && (op=="left" || op=="right" || op=="resize") {
            span := Max(0,z-a), original := focus.finish-focus.start
            basis := this._TLRatio(job,focus,pos)
            baseMs := basis.hold*focus.count+basis.pause*(focus.count-1)
            ; 左端固定结束时间，只能消耗前面的固定间隔。
            limit := op=="left" ? z : 0x1FFFFFFFFFFFFFFF-a
            if keep && op=="left" && span>original {
                k := pos-1
                while k>=1 && job.source[k].kind=="gap" && this._TLPlain(job.raw[k])
                    k--
                if k>=1
                    limit := Max(original,z-job.source[k].finish)
            }
            ; 按住和间隔分别取整后仍可能越界，回退到能容纳的最大档位。
            loSpan := 0, hiSpan := Min(span,limit), span := hiSpan
            loop {
                ratio := baseMs ? span/baseMs : 0
                hold := baseMs ? Round(basis.hold*ratio) : Round(span/focus.count)
                pause := Round(basis.pause*ratio)
                if Max(hold,pause)>2147483647
                    this._TLFail()
                duration := hold*focus.count+pause*(focus.count-1)
                if duration<=limit {
                    if span==hiSpan
                        break
                    loSpan := span
                } else
                    hiSpan := span-1
                span := (loSpan+hiSpan+1)//2
            }
            if op=="left"
                a := z-duration
            else
                z := a+duration
        }
        ; 右手柄和滚轮只修改点击自身，后续指令随实际时长差平移，原间隔不变。
        if op=="right" && !focus.pair && focus.identity && a==focus.start && z>=a {
            p := this._TLBase(job,op)
            item := focus.Clone(), item.finish := z
            item.hold := focus.count>1 ? hold : z-a
            if focus.count>1
                item.pause := pause
            if item.hold>2147483647 || z>0x1FFFFFFFFFFFFFFF
                this._TLFail()
            p.out[pos] := this._TLKey(p,item,"点击")
            if focus.count>1 && baseMs
                p.ratio := {pos:pos,hold:basis.hold,pause:basis.pause}
            p.focus := item, p.picks.Push(pos), p.shiftAfter := pos
            return p
        }
        if !adding && focus.count>1 && (op=="left" || op=="resize") && baseMs
            p.ratio := {pos:pos,hold:basis.hold,pause:basis.pause}
        if (op=="gap" || (adding && focus.kind=="gap")) {
            if (focus.kind!="gap")
                this._TLFail()
            p.change := adding ? focus.hold : z-focus.finish
            p.cut := adding ? a : focus.finish
        } else if (!keep && !adding && selected.Count==1 && (op=="move" || op=="delete" || op=="right")) {
            ; 配对按键只收拢独占的固定间隔，不能删除穿插的按键或备注。
            if focus.pair && op=="delete" {
                stop := job.order[focus.pair]
                loop stop-pos-1 {
                    k := pos+A_Index
                    if job.source[k].kind!="gap" || !this._TLPlain(job.raw[k])
                        this._TLFail()
                }
                p.closeEnd := stop, p.cut := focus.finish, p.change := focus.start-focus.finish
            } else if (!focus.pair && focus.identity) {
                p.cut := focus.finish
                p.change := op=="right" ? z-focus.finish : focus.start-focus.finish
            }
        }
        if op=="swap"
            p.tail := true
        if p.change && p.bounded
            this._TLFail("无法跨越不确定耗时指令")
        p.limit += p.change
        if (adding && focus.kind=="gap")
            p.limit := Max(p.limit,focus.finish)
        for i, raw in job.raw {
            if (i < p.start)
                this._TLEmit(p,raw,i)
            if (i<p.start || i>p.stop || (p.HasOwnProp("closeEnd") && i>pos && i<p.closeEnd))
                continue
            b := job.source[i]
            if (b.pair && (job.order[b.id]<p.start || job.order[b.pair]>p.stop))
                this._TLFail()
            if (b.pair && i==job.order[b.pair])
                continue
            item := b.Clone(), item.seq := i, item.chosen := selected.Has(item.id)
            moveStart := p.change && (item.start>p.cut || (item.start==p.cut && (op!="gap" || i>pos)))
            if (item.kind=="gap") {
                if (item.chosen && op!="gap")
                    this._TLFail()
                if (item.chosen)
                    item.finish := z
                else if moveStart
                    item.start += p.change, item.finish += p.change
                if (item.finish<item.start)
                    this._TLFail()
                if (i==p.stop && !this._tlAuto.Has(i)) {
                    p.tail := true
                    if (!p.bounded && !item.chosen && !adding && keep && op!="swap")
                        p.tailGap := item
                }
                p.gaps.Push(item)
                continue
            }
            if item.chosen {
                if (op=="delete" || op=="cut")
                    continue
                if op=="swap" {
                    item.start := input[item.id].start, item.finish := input[item.id].finish
                } else if op=="move"
                    item.start += a-focus.start, item.finish += a-focus.start
                else if (op=="left" || op=="right" || op=="resize" || op=="union")
                    item.start := a, item.finish := z
                else if op!="disable"
                    this._TLFail()
                if item.count>1 && (op=="left" || op=="right" || op=="resize")
                    item.hold := hold, item.pause := pause
                p.focus := item
            } else if p.change {
                if (adding && b.start<p.cut && b.finish>p.cut && !b.pair) {
                    if b.count>1
                        item.insertAt := p.cut
                    else
                        item.forceWait := true
                }
                if moveStart
                    item.start += p.change
                ; 零间隔两侧时间相同，按原指令顺序区分先松开还是先等待。
                moveEnd := b.finish>p.cut || b.start>=p.cut
                if b.finish==p.cut && !adding && !p.HasOwnProp("lead")
                    moveEnd := (b.pair ? job.order[b.pair] : i)>pos
                if moveEnd
                    item.finish += p.change
                if (item.start!=b.start || item.finish!=b.finish) {
                    p.affected++
                    if (p.affected<=4)
                        p.impacts .= "  " item.label " " item.start "–" item.finish
                }
            }
            p.parts.Push(item)
        }
        if adding {
            focus.seq := 0, focus.chosen := true
            if (focus.kind=="gap")
            {
                idx := 1
                while (idx<=p.gaps.Length && p.gaps[idx].start<a)
                    idx++
                p.gaps.InsertAt(idx,focus)
                p.tail := true
            }
            else if stamping {
                if clip.HasOwnProp("duration") {
                    if p.bounded && a+clip.duration>p.limit
                        this._TLFail()
                    p.limit := Max(p.limit,a+clip.duration), p.tail := true
                }
                for x in clip.parts {
                    part := x.Clone()
                    part.start += a, part.finish += a, part.segment := z
                    p.parts.Push(part)
                }
            } else
                p.parts.Push(focus)
        }
        if (p.HasOwnProp("lead")) {
            gap := {kind:"gap",id:"lead",start:p.cut,finish:p.cut+p.change,hold:p.change,
                raw:GetLang("间隔") "_" p.change,mark:"",chosen:true,seq:0,count:1,
                label:p.change " ms",pause:0,release:"",key:"",target:"",identity:""}
            idx := 1
            while (idx<=p.gaps.Length && p.gaps[idx].start<p.cut)
                idx++
            p.gaps.InsertAt(idx,gap)
            p.focus := {start:p.cut,finish:p.cut+p.change}
        }
        if (focus.kind=="gap" && !adding)
            p.focus := {start:focus.start,finish:z}
        if (keep && job.HasOwnProp("path") && (input=="lift" || (job.path!="r" && op!="gap")))
            p.tail := true
        this._TLAttachVariableGaps(p)
        this._TLCompile(p)
        return p
    }

    ; 随机间隔可先消耗固定下限，其余变量部分保持完整。
    _TLAttachVariableGaps(p) {
        if (p.op=="gap")
            return
        this._TLSortGaps(p)
        loop p.gaps.Length {
            g := p.gaps[A_Index]
            if (g.mark!="variable" && g.mark!="randvar" && !(p.anchorRandom && g.mark=="random"))
                continue
            minT := 0x7FFFFFFFFFFFFFFF, maxT := -1
            for part in p.parts {
                if part.HasOwnProp("omit")
                    continue
                if (part.start>g.start && part.start<g.finish) {
                    minT := Min(minT,part.start), maxT := Max(maxT,part.start)
                }
                if (part.finish>g.start && part.finish<g.finish) {
                    minT := Min(minT,part.finish), maxT := Max(maxT,part.finish)
                }
            }
            if (maxT<0)
                continue
            if (p.anchorRandom && maxT-g.start<=this._TLFixedPrefix(g)) {
                used := maxT-g.start
                g.raw := this._TLRemainingRange(p,g,used)
                g.start += used, g.low -= used, g.high -= used, g.hold -= used
                if !p.HasOwnProp("adjustedGaps")
                    p.adjustedGaps := Map()
                p.adjustedGaps[g.seq] := g
                continue
            }
            if p.anchorRandom
                this._TLFail("不能放入不确定间隔")
            oldStart := g.start, oldFinish := g.finish
            delta := maxT-oldStart
            next := this._TLPlainAdjacentGap(p,oldFinish,true)
            if (IsObject(next) && next.hold>=delta && !this._TLHasPartEventIn(p,oldFinish,oldFinish+delta)) {
                g.start += delta, g.finish += delta
                next.start += delta, next.hold -= delta
                next.finish := next.start+next.hold
                next.raw := GetLang("间隔") "_" next.hold
                continue
            }
            shiftLeft := oldFinish-minT
            prev := this._TLPlainAdjacentGap(p,oldStart,false)
            if (IsObject(prev) && prev.hold>=shiftLeft && !this._TLHasPartEventIn(p,oldStart-shiftLeft,oldStart)) {
                prev.hold -= shiftLeft
                prev.finish := prev.start+prev.hold
                prev.raw := GetLang("间隔") "_" prev.hold
                g.start -= shiftLeft, g.finish -= shiftLeft
                continue
            }
            loop p.parts.Length + 1 {
                newStart := oldStart + delta, newFinish := oldFinish + delta
                bump := -1
                for part in p.parts {
                    if (part.HasOwnProp("omit") || !part.chosen)
                        continue
                    if (part.start>newStart && part.start<newFinish)
                        bump := Max(bump,part.start)
                    if (part.finish>newStart && part.finish<newFinish)
                        bump := Max(bump,part.finish)
                }
                if (bump<0)
                    break
                delta := bump-oldStart
            }
            g.start += delta, g.finish += delta
            for other in p.gaps {
                if (other!=g && other.start>=oldFinish)
                    other.start += delta, other.finish += delta
            }
            for part in p.parts {
                if (part.HasOwnProp("omit") || part.chosen)
                    continue
                if (part.start>=oldFinish)
                    part.start += delta, part.finish += delta
                else if (part.finish>=oldFinish)
                    part.finish += delta
            }
            p.limit := Max(p.before,p.limit+delta)
        }
        this._TLSortGaps(p)
    }

    _TLPlainAdjacentGap(p,edge,after) {
        for gap in p.gaps {
            if (gap.mark!="" || !this._TLPlain(gap.raw))
                continue
            if (after ? gap.start==edge : gap.finish==edge)
                return gap
        }
        return ""
    }

    _TLHasPartEventIn(p,a,z) {
        for part in p.parts {
            if part.HasOwnProp("omit")
                continue
            if ((part.start>a && part.start<z) || (part.finish>a && part.finish<z))
                return true
        }
        return false
    }

    _TLSortGaps(p) {
        loop p.gaps.Length {
            i := A_Index
            while (i>1 && (p.gaps[i].start<p.gaps[i-1].start || (p.gaps[i].start==p.gaps[i-1].start && p.gaps[i].seq<p.gaps[i-1].seq))) {
                tmp := p.gaps[i], p.gaps[i] := p.gaps[i-1], p.gaps[i-1] := tmp
                i--
            }
        }
    }

    _TLHasAtomicGapIn(p,a,z) {
        if (z<=a)
            return false
        for gap in p.gaps {
            if (gap.HasOwnProp("used") || this._TLPlain(gap.raw))
                continue
            ; 按键右边缘可以占用后续固定等待或随机等待的最小值。
            if gap.start>=a && z<=gap.finish && (gap.mark=="" || (gap.mark=="random" && z-gap.start<=gap.low))
                continue
            if (gap.start<z && gap.finish>a)
                return true
        }
        return false
    }

    _TLOverlap(x,y) {
        return x.start<y.finish && y.start<x.finish && this._TLShareKey(x,y)
    }

    _TLShareKey(x,y) {
        if (x.target != y.target)
            return false
        for key in StrSplit(x.key,"⎖")
            for other in StrSplit(y.key,"⎖")
                if (key=other)
                    return true
        return false
    }

    _TLCompile(p) {
        job := p.job
        if (p.op=="union") {
            x := p.focus, merged := false
            for y in p.parts {
                if (x==y || x.identity!=y.identity || x.finish<y.start || y.finish<x.start)
                    continue
                if (x.count!=1 || y.count!=1 || this._TLSerial(y.raw) || InStr(y.raw,"▶"))
                    this._TLFail()
                x.start := Min(x.start,y.start), x.finish := Max(x.finish,y.finish)
                y.omit := true, merged := true
            }
            if !merged
                this._TLFail("同键时间冲突")
        }
        sortKeys := ""
        hasRepeat := false
        for item in p.parts {
            if item.HasOwnProp("omit")
                continue
            if (item.start<p.before || item.finish<item.start || (p.bounded && item.finish>p.limit))
                this._TLFail("可用间隔不足")
            if item.chosen {
                for other in p.parts {
                    if item==other || other.HasOwnProp("omit")
                        continue
                    ; 零时长事件没有交叠面积，另行检查同键的指令顺序。
                    ; 同一剪贴组内的指令沿用原顺序，均没有目标序号。
                    crosses := (item.seq || other.seq) && (other.mark=="open" || other.mark=="up" || other.mark=="repeat")
                        && (item.seq<other.seq ? item.finish>other.start : item.start<other.start)
                    if this._TLOverlap(item,other) || (crosses && this._TLShareKey(item,other))
                        this._TLFail("同键时间冲突")
                }
            }
            if (item.count==1)
                item.hold := item.finish-item.start
            item.force := item.HasOwnProp("forceWait")
            if item.count>1
                hasRepeat := true
            this._TLPair(p,item,&sortKeys)
        }
        ordered := this._TLSortedEvents(p,sortKeys)
        if hasRepeat
            ordered := this._TLExpandRepeats(p,ordered)
        p.events := ordered, p.now := p.before
        skip := false
        for i,e in ordered {
            if skip {
                skip := false
                continue
            }
            b := e.b
            this._TLWait(p,e.time,e.up && b.pair ? job.order[b.pair] : b.seq)
            nextSame := i<ordered.Length && ordered[i+1].b==b
            hasGap := !e.up && nextSame && this._TLHasAtomicGapIn(p,b.start,b.finish)
            combine := !e.up && nextSame && !hasGap && !b.force && !b.pair
            if (!combine && !b.pair && !b.chosen && !e.up && !b.HasOwnProp("forceWait")) {
                p.affected++
                if (p.affected<=4)
                    p.impacts .= "  " b.label " → " GetLang("按下") "/" GetLang("松开")
            }
            if (b.count>1 && !combine)
                this._TLFail()
            raw := this._TLKey(p,b,combine ? "点击" : e.up ? "松开" : "按下")
            if (b.chosen && p.op=="disable")
                raw := "🚫" raw
            src := e.up ? (b.pair ? job.order[b.pair] : 0) : b.seq
            this._TLEmit(p,raw,src,b.chosen,false,!e.up && b.HasOwnProp("expand") ? job.order.Get(b.id,0) : 0)
            e.index := p.out.Length
            if combine {
                skip := true
                if !(b.chosen && p.op=="disable")
                    p.now := b.finish
            }
        }
        if p.HasOwnProp("tailGap") && !p.tailGap.HasOwnProp("used") && p.now>p.tailGap.start
            && this._TLAtomGap(p.tailGap) {
            p.tailGap.start := p.now
            p.limit := p.tailGap.finish := p.now+p.tailGap.hold
        }
        ; 删除末尾按键后，保留剩余间隔到其结束点，不补回已删点击的时长。
        needTail := false, tailUntil := p.now
        for gap in p.gaps
            if (!gap.HasOwnProp("used") && (p.op=="delete" || !this._TLPlain(gap.raw)))
                needTail := true, tailUntil := Max(tailUntil,gap.finish)
        if (p.bounded || p.tail)
            this._TLWait(p,Max(p.limit,p.now))
        else if (needTail)
            this._TLWait(p,tailUntil)
        for gap in p.gaps
            if (!gap.HasOwnProp("used") && !this._TLPlain(gap.raw))
                this._TLFail()
        loop job.raw.Length-p.stop {
            i := p.stop+A_Index
            this._TLEmit(p,job.raw[i],i)
        }
        this._TLVerify(p)
    }

    _TLSortedEvents(p,keys) {
        ordered := []
        for index in StrSplit(RTrim(Sort(keys),"`n"),"`n")
            if index!=""
                ordered.Push(p.events[Integer(SubStr(index,-9))])
        return ordered
    }

    ; 先按整段排序。只有内部出现其他事件、插入等待时才逐次展开。
    _TLExpandRepeats(p,ordered) {
        expand := false, endMs := -1
        for i,e in ordered {
            b := e.b
            if e.up || b.count<=1
                continue
            if b.force || b.HasOwnProp("insertAt")
                || b.start<endMs || ordered[i+1].b!=b {
                ; 调整手柄不应隐式执行拆分，其他编辑仍可显式插入事件。
                if p.op=="left" || p.op=="right" || p.op=="resize" || (p.op=="move" && p.selected.Count>1)
                    this._TLFail("可用间隔不足")
                if b.count>10000
                    this._TLFail()
                b.expand := true, expand := true
                endMs := Max(endMs,b.finish)
            }
        }
        if !expand
            return ordered
        p.events := [], keys := ""
        for e in ordered {
            if e.up
                continue
            b := e.b
            if !b.HasOwnProp("expand") {
                this._TLPair(p,b,&keys)
                continue
            }
            loop b.count {
                part := b.Clone(), part.count := 1, part.pause := 0
                offset := (A_Index-1)*(b.hold+b.pause)
                part.start := b.start+offset, part.finish := part.start+b.hold
                if b.HasOwnProp("insertAt") {
                    if part.start>=b.insertAt
                        part.start += p.change, part.finish += p.change
                    else if part.finish>b.insertAt
                        part.finish += p.change, part.force := true
                }
                part.hold := part.finish-part.start
                if A_Index>1
                    part.seq := 0, part.raw := GetCmdStr(b.raw)
                this._TLPair(p,part,&keys)
            }
        }
        return this._TLSortedEvents(p,keys)
    }

    _TLPair(p,b,&keys) {
        ; 同毫秒内先结束非零区间。零时长按键的两端按原次序相邻。
        loop 2 {
            up := A_Index==2
            t := up ? b.finish : b.start
            order := up && b.pair ? p.job.order[b.pair] : b.seq
            old := p.job.index.Get(b.id,"")
            unchanged := IsObject(old) && t==(up ? old.finish : old.start)
            if (b.finish==b.start)
                unchanged := IsObject(old) && old.start==old.finish && b.start==old.start
            priority := unchanged ? 1 : up && b.finish>b.start ? 0 : 2
            p.events.Push({time:t,b:b,up:up})
            keys .= Format("{:019}{:01}{:09}{:09}`n",t,priority,order,p.events.Length)
        }
    }

    _TLCompactBounds(job,raw,&lo,&hi,&serial,writes:=0) {
        serial := ""
        if InStr(raw,"{") || InStr(raw,"}")
            return false
        if job.source.Has(1) {
            for b in job.blocks {
                if (b.raw==raw && this._TLAtomGap(b))
                    return false
            }
        }
        if RegExMatch(raw,"^([^_0-9▶⭐🚫|]+)_([0-9]{1,10})(?:~([0-9]{1,10}))?$",&m) && GetCommandKey(m[1])=="间隔" {
            lo := Integer(m[2]), hi := m[3]!="" ? Integer(m[3]) : lo
            if lo>hi
                tmp := lo, lo := hi, hi := tmp
            return hi<=2147483647
        }
        if !RegExMatch(raw,"^[^_0-9▶⭐🚫|]+[0-9]+(?:_[^|]*)?$")
            return false
        key := this._TLSerial(raw)
        if !RegExMatch(key,"^间隔[0-9]+$")
            return false
        d := IsObject(writes) && writes.Has(key) ? writes[key] : job.configs.Get(key,"")
        if !IsObject(d) || CmdEnumZh(d.Type,CmdEnumIntervalNames())!="随机"
            return false
        lo := d.Time1, hi := d.Time2
        if !IsInteger(lo) || !IsInteger(hi) || lo<0 || hi<0
            return false
        if lo>hi
            tmp := lo, lo := hi, hi := tmp
        if hi>2147483647
            return false
        serial := key
        return true
    }

    _TLCompactWaits(p,locked:="") {
        ; 固定量可以平移一个随机区间。两次独立抽样必须保留，变量间隔不参与合并。
        if p.HasOwnProp("shiftAfter") || p.HasOwnProp("localSpan") || p.out.Length<2 || MainSoftData.IntervalFloat!=0
            return
        prev := p.job.raw, next := p.out, head := 0, tail := 0
        limit := Min(prev.Length,next.Length)
        while head<limit && prev[head+1]==next[head+1]
            head++
        if head==prev.Length && head==next.Length
            return
        while tail<limit-head && prev[prev.Length-tail]==next[next.Length-tail]
            tail++
        ; 只整理此次编辑碰到的相邻间隔，保留无关区域的原始写法。
        lo := Max(1,head), hi := Min(next.Length,next.Length-tail+1)
        protected := Map()
        ; 调整按键时，随机间隔前后的固定等待必须独立，否则会改写抽样上下限。
        if p.HasOwnProp("anchorRandom") && p.anchorRandom {
            for g in p.gaps
                if g.mark=="random" && p.mapped.Has(g.seq)
                    protected[p.mapped[g.seq]] := true
        }
        ; 在标尺上单独调整零间隔时，保留相邻指令及被选中的间隔。
        if p.HasOwnProp("op") && p.op=="gap" {
            for from,to in p.mapped {
                if p.job.source.Has(from) && p.job.source[from].kind=="gap"
                    && (p.job.source[from].hold==0 || next[to]==GetLang("间隔") "_0")
                    protected[to] := true
            }
        }
        if locked!=""
            for id in StrSplit(locked,"+") {
                pos := p.job.order.Get(id,0)
                if p.mapped.Has(pos)
                    protected[p.mapped[pos]] := true
            }
        if this._bpStr
            for pos,index in p.mapped {
                if pos<=p.job.nodes.Length && p.job.nodes[pos].HasOwnProp("debugBp") && p.job.nodes[pos].debugBp
                    protected[index] := true
            }
        ; 向前找到与编辑边界相接的间隔串。
        while lo>1 && !protected.Has(lo) && !protected.Has(lo-1)
            && this._TLCompactBounds(p.job,next[lo],&low,&high,&serial,p.writes)
            && this._TLCompactBounds(p.job,next[lo-1],&low,&high,&serial,p.writes)
            lo--
        removed := Map(), sums := Map(), i := lo
        while i<=hi {
            if protected.Has(i) || !this._TLCompactBounds(p.job,next[i],&low,&high,&serial,p.writes) {
                i++
                continue
            }
            first := i, random := low!=high || serial!="", randomRaw := next[i], i++
            while i<=next.Length && !protected.Has(i) {
                if !this._TLCompactBounds(p.job,next[i],&addLow,&addHigh,&addSerial,p.writes)
                    break
                addRandom := addLow!=addHigh || addSerial!=""
                if (random && addRandom) || addHigh>2147483647-high
                    break
                low += addLow, high += addHigh
                if addRandom {
                    random := true, serial := addSerial, randomRaw := next[i]
                }
                removed[i] := first, i++
            }
            if i>first+1 {
                if serial!="" {
                    data := p.writes.Get(serial,p.job.configs.Get(serial,""))
                    d := JSON.parse(JSON.stringify(data,0),,false)
                    d.Time1 := low, d.Time2 := high
                    n := SubStr(this._TLStage(p,"间隔",d),3)
                    sums[first] := RegExReplace(randomRaw,"^[^_]*?\K\d+(?=_|$)",n,,1)
                    p.unlink := true
                } else
                    sums[first] := GetLang("间隔") "_" low (random ? "~" high : "")
            }
        }
        if removed.Count
            this._TLCompactRows(p,removed,sums)
    }

    _TLCompactRows(p,removed,sums) {
        next := p.out
        out := [], remap := [], auto := Map()
        for index,raw in next {
            if removed.Has(index) {
                pos := remap[removed[index]]
                if !p.auto.Has(index) && auto.Has(pos)
                    auto.Delete(pos)
            } else {
                out.Push(sums.Get(index,raw))
                pos := out.Length
                if p.auto.Has(index)
                    auto[pos] := true
            }
            remap.Push(pos)
        }
        mapped := Map(), kept := Map(), picks := [], chosen := Map()
        for from,to in p.mapped {
            pos := remap[to]
            if !kept.Has(pos) {
                kept[pos] := true
                mapped[from] := pos
            }
        }
        for to in p.picks {
            pos := remap[to]
            if !chosen.Has(pos) {
                chosen[pos] := true
                picks.Push(pos)
            }
        }
        if p.HasOwnProp("lanes") {
            lanes := Map()
            for to,lane in p.lanes
                lanes[remap[to]] := lane
            p.lanes := lanes
        }
        if p.HasOwnProp("rowSources") {
            rows := Map()
            for to,from in p.rowSources
                rows[remap[to]] := from
            p.rowSources := rows
        }
        p.out := out, p.mapped := mapped, p.picks := picks, p.auto := auto
    }

    _TLPlain(raw) {
        return RegExMatch(raw,"^[^_0-9▶⭐🚫]+_[0-9]+$")
    }

    _TLEmit(p,raw,src:=0,chosen:=false,auto:=false,rowSource:=0) {
        p.out.Push(raw)
        ; 一对多的轨道继承与断点、选择的一对一映射分开保存。
        if rowSource && !src {
            if !p.HasOwnProp("rowSources")
                p.rowSources := Map()
            p.rowSources[p.out.Length] := rowSource
        }
        if src && !p.mapped.Has(src)
            p.mapped[src] := p.out.Length
        if chosen
            p.picks.Push(p.out.Length)
        if auto || (src && this._tlAuto.Has(src))
            p.auto[p.out.Length] := true
        if chosen && p.HasOwnProp("releasePos")
            this._TLEmit(p,p.job.raw[p.releasePos],p.releasePos)
    }

    _TLWait(p,untilMs,eventSeq:=0) {
        if (untilMs<p.now)
            this._TLFail()
        anchorRandom := p.HasOwnProp("anchorRandom") && p.anchorRandom
        while p.gapPos<=p.gaps.Length {
            g := p.gaps[p.gapPos]
            ; 同一时刻的零间隔按指令顺序穿插，不能提前移到所有按键前。
            if (g.start>untilMs || (g.start==untilMs && (g.finish>g.start || (eventSeq && g.seq>eventSeq))))
                break
            p.gapPos++
            if (g.mark=="variable" || g.mark=="randvar") {
                this._TLVariableWait(p,g,untilMs)
                continue
            }
            if (g.mark=="random") {
                ; 仅移动上下界，不改变同一随机量的宽度或抽样次数。
                if (untilMs<g.finish && untilMs<=g.start+g.low && p.inserted) {
                    p.gapPos--
                    g.extract := true
                    break
                }
                if (g.start<p.now && p.now<=g.start+g.low)
                    g.extract := true
                if (g.start<p.now && !g.HasOwnProp("extract"))
                    this._TLFail()
                if g.HasOwnProp("extract") {
                    if untilMs<g.finish
                        this._TLFail()
                    used := p.now-g.start
                    if (used<0 || used>g.low)
                        this._TLFail()
                    this._TLEmit(p,this._TLRangeRaw(p,g,g.low-used,g.high-used),g.seq)
                    p.now := g.finish, g.used := true
                    continue
                }
                this._TLDelay(p,g.start-p.now)
                diff := untilMs-g.finish
                if (diff>0 && (anchorRandom || (p.op=="gap" && p.keep)))
                    diff := 0
                if (p.gapPos<=p.gaps.Length && p.gaps[p.gapPos].start==g.finish)
                    diff := Min(0,diff)
                if (diff && g.low+diff<0)
                    this._TLFail("可用间隔不足")
                raw := (diff || g.HasOwnProp("swapped")) ? this._TLRangeRaw(p,g,g.low+diff,g.high+diff) : g.raw
                this._TLEmit(p,raw,g.seq)
                p.now += g.hold+diff, g.used := true
                continue
            }
            if (g.start<p.now) {
                if this._TLPlain(g.raw) || g.finish<p.now
                    continue
                ; 带备注或编号的固定间隔也可被前一按键消耗，保留原节点。
                g.start := p.now
            }
            if (g.start>p.now && (g.chosen || !this._TLPlain(g.raw)))
                this._TLDelay(p,g.start-p.now)
            stop := untilMs
            if (p.gapPos<=p.gaps.Length) {
                nextGap := p.gaps[p.gapPos]
                if ((nextGap.mark=="random" || nextGap.mark=="randvar" || nextGap.mark=="variable") && nextGap.start==g.finish && untilMs>g.finish && !g.chosen && this._TLPlain(g.raw)
                    && !anchorRandom && !p.inserted && (p.gapPos==p.gaps.Length || p.gaps[p.gapPos+1].start>untilMs)) {
                    shift := untilMs-nextGap.finish
                    if (nextGap.mark=="randvar" || nextGap.mark=="variable")
                        shift := untilMs>=g.start+nextGap.hold ? Min(0,shift) : 0
                    shift := Max(-g.hold,shift)
                    nextGap.start += shift,nextGap.finish += shift
                }
                stop := Min(stop,nextGap.start)
            }
            preserve := g.finish==stop || !this._TLPlain(g.raw) || g.chosen || g.hold==0 || g.mark=="variable" || g.mark=="randvar"
            if (preserve && g.finish<=stop && g.start==p.now && g.hold==g.finish-g.start) {
                this._TLEmit(p,g.raw,g.seq,g.chosen)
                g.used := true, p.now := g.finish
            } else if (p.now<stop || g.chosen || !this._TLPlain(g.raw)) {
                ms := stop-p.now
                if g.chosen
                    ms := g.finish-g.start
                raw := this._TLDuration(p,g,ms)
                this._TLEmit(p,raw,g.seq,g.chosen)
                g.used := true, p.now += ms
            }
        }
        this._TLDelay(p,untilMs-p.now)
    }

    ; 变量间隔保持原指令。拉长预览时只在旁边补固定等待，缩短则不能切开这段原子间隔。
    _TLVariableWait(p,g,untilMs) {
        chosen := g.chosen && p.op=="gap"
        if (g.start<p.now)
            this._TLFail()
        this._TLDelay(p,g.start-p.now)
        want := chosen ? g.finish-g.start : g.hold
        if (want<g.hold || (!chosen && untilMs<g.start+g.hold))
            this._TLFail()
        this._TLEmit(p,g.raw,g.seq,g.chosen)
        g.used := true, p.now := g.start+g.hold
        if (want>g.hold)
            this._TLDelay(p,want-g.hold)
    }

    _TLDelay(p,ms) {
        if ms<0
            this._TLFail()
        if !ms
            return
        this._TLEmit(p,GetLang("间隔") "_" ms,0,false,true)
        p.now += ms
    }

    _TLAtomGap(b) {
        return IsObject(b) && b.kind=="gap" && (b.mark=="variable" || b.mark=="randvar")
    }

    _TLCoverAtomGaps(j,s) {
        changed := true
        while changed {
            changed := false
            for b in j.blocks {
                if (!this._TLAtomGap(b) || b.start>=s.r || b.finish<=s.l)
                    continue
                if (b.start<s.l || b.finish>s.r) {
                    s.l := Min(s.l,b.start), s.r := Max(s.r,b.finish)
                    changed := true
                }
            }
        }
    }

    _TLDuration(p,b,ms) {
        if (IsObject(b) && b.HasOwnProp("mark") && b.mark=="variable")
            this._TLFail()
        if (b.HasOwnProp("raw") && (InStr(b.raw,"{") || InStr(b.raw,"}")) && !InStr(String(ms),"~"))
            this._TLFail()
        if this._TLSerial(b.raw)
            return this._TLConfigChange(p,b,{Time1:ms})
        args := StrSplit(b.raw,"_",,3)
        return args[1] "_" ms (args.Length>2 ? "_" args[3] : "")
    }

    _TLKey(p,b,action) {
        if (b.kind=="comment") {
            data := CommentData()
            data.Content := Trim(b.label)
            if (data.Content=="")
                this._TLFail()
            serial := this._TLStage(p,"注释",data)
            return CorrectRemark(GetLangCmd(serial,1),SubStr(data.Content,1,20))
        }
        if (b.pair && action!="点击")
            return action=="松开" ? b.release : b.raw
        if (b.id=="new" && !b.HasOwnProp("expand") && action=="点击" && this._TLSerial(b.raw)) {
            source := this._TLSerial(b.raw)
            SplitSerialTextAndNumbers(source,&cmd,&num)
            original := this._TimelineConfig({configs:Map()},cmd,num,source)
            temp := JSON.parse(JSON.stringify(original,0),,false)
            return GetLangCmd(this._TLStage(p,cmd,temp),1)
        }
        old := p.job.index.Get(b.id,b)
        if (!b.pair && action=="点击" && !b.HasOwnProp("expand") && old.hold==b.hold && old.pause==b.pause && old.count==b.count)
            return b.raw
        if this._TLSerial(b.raw) {
            data := p.job.configs[this._TLSerial(b.raw)]
            if (action!="点击") {
                if data.HasOwnProp("KeyType") && !KeyUsesTargetWindow(data)
                    return this._TLConfigChange(p,b,{KeyType:action,Count:1})
                if data.HasOwnProp("KeyArr")
                    return this._TLConfigChange(p,b,{Type:action,ClickCount:1})
                if data.HasOwnProp("MouseMoveMode") && data.HasOwnProp("ClickCount") {
                    if data.HasOwnProp("OperateType")
                        return this._TLConfigChange(p,b,{OperateType:action,ClickCount:1})
                    if data.HasOwnProp("ActionType")
                        return this._TLConfigChange(p,b,{ActionType:action,ClickCount:1})
                }
                this._TLFail()
            }
            if data.HasOwnProp("KeyType") && !KeyUsesTargetWindow(data)
                fields := {HoldTime:b.hold,Count:b.count,IntervalTime:b.pause}
            else {
                if (!data.HasOwnProp("ClickCount") || data.ClickCount=="")
                    this._TLFail()
                fields := {ClickTime:b.hold,ClickCount:b.count,ClickInterval:b.pause}
            }
            return this._TLConfigChange(p,b,fields)
        }
        args := SplitCommand(b.raw)
        if (args.Length>6 || (b.pair && action=="点击" && SplitCommand(b.release).Length>3))
            this._TLFail()
        head := args[1]
        if (action=="松开")
            head := GetCmdStr(head)
        result := head "_" args[2] "_" GetLang(action)
        if (action=="点击") {
            result .= "_" b.hold
            if (b.count>1)
                result .= "_" b.count
            if (b.count>1 && b.pause)
                result .= "_" b.pause
        }
        return result
    }

    ; 修改编号指令时预留空闲编号，提交前不分配、不清缓存、不写配置。
    _TLConfigChange(p,b,fields) {
        serial := this._TLSerial(b.raw)
        SplitSerialTextAndNumbers(serial,&cmd,&num)
        d := JSON.parse(JSON.stringify(p.job.configs[serial],0),,false)
        for name,value in fields.OwnProps()
            d.%name% := value
        p.unlink := true
        n := SubStr(this._TLStage(p,cmd,d),StrLen(cmd)+1)
        return RegExReplace(b.raw,"^[^_]*?\K\d+(?=_|$)",n, ,1)
    }

    _TLStage(p,cmd,d) {
        file := MySoftData.DataFileMap[cmd]
        n := SerialMap.Has(cmd) ? SerialMap[cmd].CurNum : 1
        loop {
            candidate := cmd n
            if (!p.writes.Has(candidate) && !p.job.refs.Has(candidate) && !MySoftData.DataCacheMap.Has(candidate)
                && (!SerialMap.Has(cmd) || !SerialMap[cmd].NumMap.Has(n)) && ReadCommandConfig(file,candidate,cmd)=="")
                break
            n++
        }
        d.SerialStr := candidate
        p.writes[candidate] := d
        return candidate
    }

    _TLVerify(p) {
        check := {blocks:[],held:Map(),configs:p.job.configs.Clone(),time:0,segment:0}
        for serial,d in p.writes
            check.configs[serial] := d
        seen := Map()
        for i,raw in p.out {
            if (i<p.start || i>p.out.Length-(p.job.raw.Length-p.stop))
                continue
            this._TimelineParse(check,{id:i,text:raw,children:[]})
            this._TLAdoptGapPreview(check,p,i,seen)
        }
        openKeys := p.HasOwnProp("openKeys") ? p.openKeys : Map()
        for identity,pos in openKeys {
            if (!check.held.Has(identity) || check.held[identity].id!=p.mapped[pos])
                this._TLFail()
        }
        if (check.segment || check.time!=p.now-p.before)
            this._TLFail()
        addedOpen := 0
        byIndex := Map()
        for block in check.blocks
            byIndex[block.id] := block
        for e in p.events {
            if e.up || (e.b.chosen && p.op=="disable")
                continue
            if !byIndex.Has(e.index)
                this._TLFail()
            actual := byIndex[e.index], wanted := e.b
            ; 剪贴板中新按下的键没有原树序号，按实际输出位置核对。
            if wanted.mark=="open" && !wanted.seq {
                if !check.held.Has(wanted.identity) || check.held[wanted.identity].id!=e.index
                    this._TLFail()
                addedOpen++
            }
            expectedMark := wanted.mark=="up" || wanted.mark=="repeat" ? wanted.mark : ""
            ; 删除首次按下后，剩余的第一次重复按下会成为新的独立按下。
            if (p.op=="delete" || p.op=="copy") && wanted.mark=="repeat" && check.held.Has(wanted.identity)
                && check.held[wanted.identity].id==e.index
                expectedMark := "", addedOpen++
            if (actual.identity!=wanted.identity || actual.start+p.before!=wanted.start
                || actual.finish+p.before!=wanted.finish || actual.count!=wanted.count || actual.mark!=expectedMark)
                this._TLFail()
        }
        if check.held.Count!=openKeys.Count+addedOpen
            this._TLFail()
    }

    _TLAdoptGapPreview(check,p,index,seen) {
        if !check.blocks.Length
            return
        b := check.blocks[-1]
        if (b.kind!="gap" || (b.mark!="variable" && b.mark!="randvar"))
            return
        src := 0
        for from,to in p.mapped {
            if (to==index) {
                src := from
                break
            }
        }
        if (src && p.job.source.Has(src)) {
            x := p.HasOwnProp("adjustedGaps") ? p.adjustedGaps.Get(src,p.job.source[src]) : p.job.source[src]
            if (x.kind=="gap" && (x.mark=="variable" || x.mark=="randvar")) {
                this._TLRestoreGapPreview(check,b,x)
                return
            }
        }
        seen[b.raw] := seen.Get(b.raw,0)+1
        n := 0
        for x in p.job.blocks {
            if (x.kind!="gap" || x.raw!=b.raw || (x.mark!="variable" && x.mark!="randvar"))
                continue
            n++
            if (n!=seen[b.raw])
                continue
            this._TLRestoreGapPreview(check,b,x)
            return
        }
    }

    _TLRestoreGapPreview(check,b,x) {
        check.time += x.hold-b.hold
        b.hold := x.hold, b.finish := b.start+x.hold
        if x.HasOwnProp("low")
            b.low := x.low, b.high := x.high
    }
