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
        SplitSerialTextAndNumbers(GetCmdStr(StrSplit(raw, ["_","|"], , 2)[1]), &name, &num)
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

    ; 可直接以原始文本写回的零时长指令也能留在按键内部。
    _TLTimedPoint(job,b) {
        return this._TLStandaloneKey(job,b) || (b.mark=="" && !b.HasOwnProp("unsafe")
            && b.kind=="point" && this._TLIsAtom(job,b))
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
            ; 断点跟随指令，轨道与菱形对齐信息留在交换前的位置。
            p.rowSources := Map(i1,i1,i2,i2)
            p.picks.Push(i2)
            p.focus := {start:second.start,finish:second.start}
            return p
        }
        this._TLFail()
    }

    ; 固定下限可被前面的事件消耗，变量上限保留原表达式。
    ; 优先从固定下限扣除，只有两侧均不够时才拆成两次抽样。
    _TLSplitRange(p,g,at,preferTail:=false) {
        left := at-g.start, right := g.finish-at
        if left<=0 || right<=0 || InStr(g.raw,"|EH:")
            this._TLFail()
        fixed := GetLang("间隔") "_"
        if left<=g.low && (!preferTail || right>g.low)
            return [fixed left,this._TLRangeRaw(p,g,g.low-left,right,false,true),2]
        if right<=g.low
            return [this._TLRangeRaw(p,g,g.low-right,left,false,true),fixed right,1]
        return [this._TLRangeRaw(p,g,0,left,false,true),fixed g.low "~" right,1]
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
        if SubStr(afterId,1,5)=="dock~" && this._TLTimedPoint(job,atom) {
            edge := StrSplit(afterId,"~")
            key := job.index.Get(edge[2],"")
            if !IsObject(key) || key.segment!=atom.segment || key.finish<=key.start
                || (targetMs!=key.start && targetMs!=key.finish)
                this._TLFail()
            return this._TLPlan(job,"move",id,targetMs,targetMs,true,afterId)
        }
        afterPos := 0
        if afterId!="" && SubStr(afterId,1,5)!="dock~" {
            before := SubStr(afterId,1,1)=="<"
            if before
                afterId := SubStr(afterId,2)
            prev := job.index.Get(afterId,"")
            if !IsObject(prev) || prev==atom || prev.segment!=atom.segment || prev.start!=targetMs
                || prev.finish!=targetMs || !job.order.Has(prev.id)
                this._TLFail()
            afterPos := job.order[prev.id]
            if prev.pair {
                if job.order.Get(prev.pair,0)!=afterPos+1
                    this._TLFail()
                if !before
                    afterPos++
            } else if !this._TLIsAtom(job,prev)
                this._TLFail()
            ; 负值表示在参考指令之前插入，包含首条指令之前的位置。
            if before
                afterPos := -afterPos
        }
        ; 原子允许跨过同键事件，按新顺序重新配对并显示警告。显式指定的邻居优先。
        if !afterPos && this._TLStandaloneKey(job,atom) {
            for other in job.blocks {
                if other.segment!=atom.segment || other.last!=atom.segment || other.identity!=atom.identity
                    || other.start>=targetMs || other.finish!=targetMs
                    continue
                ; 吸附到按键结束时，排在实际松开指令之后。
                endPos := job.order.Get(other.pair ? other.pair : other.id,0)
                if endPos && endPos<job.order[id]
                    afterPos := Max(afterPos,endPos)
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
        merged := template.Clone(), merged.count := count, merged.pause := pause, merged.expand := true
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
                if i==-afterPos {
                    this._TLEmit(p,atomRaw,srcPos,true)
                    placed := true
                }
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
                        if b.kind=="gap" && b.mark=="random" {
                            split := this._TLSplitRange(p,b,targetMs)
                            this._TLEmit(p,split[1],split[3]==1 ? i : 0)
                            this._TLEmit(p,atomRaw,srcPos,true)
                            this._TLEmit(p,split[2],split[3]==2 ? i : 0)
                            placed := true, segEnd := Max(segEnd,e)
                            continue
                        }
                        if (b.kind=="gap" && b.mark=="" && !InStr(raw,"|EH:")) {
                            this._TLEmit(p,this._TLDuration(p,b,targetMs-s,true),i)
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
        part := b.Clone(), part.count := before, part.expand := true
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

    ; 0 填充（兼容旧值 1）、2 扩容。按实际时间计算，不扣除菱形的显示宽度。
    _TLExpansion(job,start,finish) {
        mode := this.HasOwnProp("_tlEditMode") ? this._tlEditMode : 0
        if finish<=start
            return 0
        if mode==2
            return finish-start
        limit := job.HasOwnProp("roomEnd") ? job.roomEnd : 0x1FFFFFFFFFFFFFFF
        return Max(0,finish-Max(start,limit))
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
            if basis.raw==job.raw[pos]
                return basis
        }
        return b
    }

    _TLPlan(job, op, ids, a, z, keep := true, input := "") {
        if (!IsInteger(a) || !IsInteger(z) || Min(a,z) < 0 || Max(a,z) > 0x1FFFFFFFFFFFFFFF)
            this._TLFail()
        if (op=="downEdge" || op=="upEdge" || op=="lower" || op=="upper" || op=="fixed" || op=="retry" || op=="timeout" || op=="times")
            return this._TLParameter(job,op,ids,a,z)
        ; 先按原坐标嵌入或缩短，再从结果中扣除旧位置可释放的等待。
        ripple := !keep && (op=="move" || op=="right")
        if ripple
            keep := true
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
            point := stamping && focus.kind=="point" && focus.start==focus.finish && !focus.HasOwnProp("unsafe")
            if (IsPulseTriggerKey(focus.key) || tmp.segment || (!keyAtom && (tmp.held.Count || focus.mark))
                || !(point || focus.identity || focus.kind=="gap" || focus.kind=="comment"))
                this._TLFail()
            focus.start := a, focus.finish += a, focus.segment := z
            if (InStr(input,",") || RegExMatch(input,"[\r\n，⫶]"))
                this._TLFail()
        } else {
            for id in StrSplit(ids, "+") {
                if !job.index.Has(id) || (!this._TLCan(job,job.index[id])
                    && !(keep && op=="move" && this._TLTimedPoint(job,job.index[id])))
                    this._TLFail()
                selected[id] := true
            }
            focus := job.index[StrSplit(ids, "+")[1]]
        }
        p := {job:job, op:op, focus:focus, selected:selected, parts:[], writes:Map(), events:[], gaps:[],
            gapPos:1, out:[], auto:Map(), affected:0, impacts:"", mapped:Map(), picks:[], keep:keep, inserted:adding,
            before:0, limit:job.time, bounded:false, tail:false, start:1, stop:job.raw.Length, change:0}
        ; 单独按下和松开保留为原始事件，只有调间隔时才跟随后续指令平移。
        passKeys := keep && (stamping || op=="right" || op=="left" || op=="move" || op=="gap" || op=="resize")
        p.anchorRandom := passKeys && op!="gap"
        if (op=="move" || op=="right") && SubStr(input,1,5)=="rows~" {
            fields := StrSplit(input,"~",,3), input := fields[3]
            p.edgeRows := Map()
            for entry in StrSplit(fields[2],";") {
                pair := StrSplit(entry,"=")
                p.edgeRows[pair[1]] := Integer(pair[2])
            }
        }
        if (op=="move" || op=="left" || op=="right") && SubStr(input,1,5)=="dock~" {
            edge := StrSplit(input,"~")
            p.dock := edge[2], p.align := Integer(edge[3])
        }
        pos := adding ? job.raw.Length+1 : job.order[focus.id]
        loop job.raw.Length {
            i := A_Index
            if !job.source.Has(i)
                this._TLFail()
            b := job.source[i]
            if (b.segment == focus.segment && this._TLCan(job,b))
                continue
            if passKeys && b.segment==focus.segment && this._TLTimedPoint(job,b)
                continue
            left := adding ? (b.segment < focus.segment || (b.segment == focus.segment && b.finish <= a && (b.kind == "comment" || b.kind=="container" || b.kind=="wait"))) : i < pos
            if left {
                p.start := i+1, p.before := b.finish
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
        if (selected.Count>1 && op!="move")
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
        if op=="right" || (stamping && clip.HasOwnProp("duration")) {
            origin := stamping ? a : focus.finish
            goal := stamping ? a+clip.duration : z
            p.change := this._TLExpansion(job,origin,goal)
            p.cut := goal-p.change
            if p.change && !stamping && p.cut==focus.finish
                p.releaseIndex := focus.HasOwnProp("members") ? focus.stop : focus.pair ? job.order[focus.pair] : pos
        }
        if (op=="right" || op=="left" || op=="move") && focus.identity && focus.finish>focus.start {
            for g in job.blocks {
                if g.segment!=focus.segment || !this._TLAtomGap(g)
                    continue
                at := op=="right" ? z-p.change : z
                if (a>g.start && a<g.finish) || (at>g.start && at<g.finish)
                    this._TLFail("按键端点不能放在变量间隔内，请拖到任一侧边界")
            }
        }
        if op=="right" && !focus.HasOwnProp("members") && p.change==z-focus.finish && !p.HasOwnProp("dock") && !focus.pair && focus.identity && a==focus.start && z>=a {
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
        if !adding && focus.count>1 && (op=="left" || op=="right" || op=="resize") && baseMs
            p.ratio := {pos:pos,hold:basis.hold,pause:basis.pause}
        if (op=="gap" || (adding && focus.kind=="gap")) {
            if (focus.kind!="gap")
                this._TLFail()
            p.change := adding ? focus.hold : z-focus.finish
            p.cut := adding ? a : focus.finish
        }
        if p.change && p.bounded && !p.HasOwnProp("releaseIndex")
            this._TLFail("无法跨越不确定耗时指令")
        p.limit += p.change
        if (adding && focus.kind=="gap")
            p.limit := Max(p.limit,focus.finish)
        groups := Map()
        for group in job.blocks {
            if !group.HasOwnProp("members")
                continue
            ; 吸附到另一个点击边界时也要把原子离开的连点重新编排。
            if !selected.Has(group.id) && !(op=="move" && focus.start==focus.finish
                && focus.start>=group.start && focus.start<=group.finish && group.segment==focus.segment
                && job.order[group.id]>=p.start && group.stop<=p.stop)
                continue
            if group.stop>p.stop
                this._TLFail()
            for member in group.members
                groups[member] := group
        }
        for i, raw in job.raw {
            if (i < p.start)
                this._TLEmit(p,raw,i)
            if (i<p.start || i>p.stop)
                continue
            b := job.source[i]
            if (b.pair && (job.order[b.id]<p.start || job.order[b.pair]>p.stop))
                this._TLFail()
            if (b.pair && i==job.order[b.pair])
                continue
            if groups.Has(b.id) {
                if groups[b.id].id!=b.id
                    continue
                b := groups[b.id]
            }
            item := b.Clone(), item.seq := i, item.chosen := selected.Has(item.id)
            moveStart := p.change && (item.start>p.cut || (item.start==p.cut && (op!="gap" || i>pos)))
            if p.HasOwnProp("releaseIndex")
                moveStart := i>p.releaseIndex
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
                    if (!p.bounded && !item.chosen && !adding && keep)
                        p.tailGap := item
                }
                p.gaps.Push(item)
                continue
            }
            if item.chosen {
                if op=="move"
                    item.start += a-focus.start, item.finish += a-focus.start
                else if (op=="left" || op=="right" || op=="resize")
                    item.start := a, item.finish := z
                else
                    this._TLFail()
                if item.count>1 && (op=="left" || op=="right" || op=="resize")
                    item.hold := hold, item.pause := pause
                p.focus := item
            } else if p.change {
                if (b.start<p.cut && b.finish>p.cut && !b.pair) {
                    if b.count>1
                        item.insertAt := p.cut
                    else
                        item.forceWait := true
                }
                if moveStart
                    item.start += p.change
                ; 零间隔两侧时间相同，按原指令顺序区分先松开还是先等待。
                moveEnd := b.finish>p.cut || b.start>=p.cut
                if b.finish==p.cut && !adding && !p.HasOwnProp("lead") && op!="right"
                    moveEnd := (b.pair ? job.order[b.pair] : i)>pos
                if p.HasOwnProp("releaseIndex")
                    moveEnd := (b.pair ? job.order[b.pair] : i)>p.releaseIndex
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
        if op=="move" || op=="right" || (keep && job.HasOwnProp("path") && job.path!="r" && op!="gap")
            p.tail := true
        this._TLSortGaps(p)
        this._TLCompile(p)
        if ripple && (op=="move" || z<focus.finish) {
            extra := []
            if op=="move" {
                for part in p.parts
                    if part.chosen
                        extra.Push(part)
            }
            ranges := this._TLCollapseRanges(job,selected,op=="right" ? z : -1,extra)
            if ranges.Length
                this._TLTrimPlan(p,this._TLInspect(job,p.out,p.writes),Map(),ranges)
        }
        return p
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
            ; 随机和变量等待必须显式保留在按下与松开之间。
            if gap.start>=a && z<=gap.finish && (gap.mark=="" || (gap.mark=="random" && z-gap.start<=gap.low))
                continue
            if (gap.start<z && gap.finish>a)
                return true
        }
        return false
    }

    ; 变量间隔只能替代整次停顿，按松开时刻定位，后续点击从变量右界开始。
    _TLRepeatPauses(p,b) {
        period := b.hold+b.pause, origin := b.start
        b.finish := origin+b.count*period-b.pause
        for g in p.gaps {
            if !this._TLAtomGap(g) || g.finish<=b.start || g.start>=b.finish
                continue
            elapsed := g.start-origin-b.hold
            if period<=0 || elapsed<0 || Mod(elapsed,period) || elapsed//period>=b.count-1
                this._TLFail("不能放入不确定间隔")
            if !b.HasOwnProp("pauses")
                b.pauses := Map()
            delta := g.finish-g.start-b.pause
            b.pauses[elapsed//period+1] := delta
            origin += delta, b.finish += delta, b.force := true
        }
    }

    _TLCompile(p) {
        job := p.job
        if p.HasOwnProp("dock") {
            target := job.index[p.dock]
            p.dockTime := target.start==target.finish ? target.start : p.focus.start
            p.dockKey := target.start==target.finish ? p.focus : target
        }
        sortKeys := ""
        hasRepeat := false
        for item in p.parts {
            if (item.start<p.before || item.finish<item.start || (p.bounded && item.finish>p.limit))
                this._TLFail("可用间隔不足")
            if (item.count==1)
                item.hold := item.finish-item.start
            item.force := item.HasOwnProp("forceWait")
            if item.count>1 && (item.chosen || item.HasOwnProp("members")) && (p.op=="move" || p.op=="stamp" || p.op=="right")
                this._TLRepeatPauses(p,item)
            if item.count>1 && item.chosen && this._TLHasAtomicGapIn(p,item.start,item.finish)
                item.force := true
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
            plainPair := nextSame && b.pair && b.finish>b.start && b.hold<=2147483647 && b.seq && job.HasOwnProp("nodes")
                && !job.nodes[b.seq].HasOwnProp("tlExplicit") && (!job.nodes[job.order[b.pair]].HasOwnProp("debugBp") || !job.nodes[job.order[b.pair]].debugBp)
                && RegExMatch(b.raw,"^[^_0-9▶⭐🚫]+_[^_]+_[^_]+$")
                && RegExMatch(b.release,"^[^_0-9▶⭐🚫]+_[^_]+_[^_]+$")
                && (b.chosen || (p.op=="move" && b.start<=job.index[p.focus.id].start && b.finish>=job.index[p.focus.id].finish))
            combine := !e.up && nextSame && !hasGap && !b.force && (!b.pair || plainPair)
            if (!combine && !b.pair && !b.chosen && !e.up && !b.HasOwnProp("forceWait")) {
                p.affected++
                if (p.affected<=4)
                    p.impacts .= "  " b.label " → " GetLang("按下") "/" GetLang("松开")
            }
            if (b.count>1 && !combine)
                this._TLFail()
            raw := this._TLKey(p,b,combine ? "点击" : e.up ? "松开" : "按下")
            src := e.up ? (b.pair ? job.order[b.pair] : 0) : b.seq
            this._TLEmit(p,raw,src,b.chosen,false,!e.up && b.HasOwnProp("expand") ? job.order.Get(b.id,0) : 0)
            e.index := p.out.Length
            e.action := !combine ? (e.up ? "松开" : "按下")
                : b.mark=="up" ? "松开" : (b.mark=="open" || b.mark=="repeat") ? "按下" : ""
            if combine {
                skip := true
                p.now := b.finish
            }
        }
        if p.HasOwnProp("tailGap") && !p.tailGap.HasOwnProp("used") && p.now>p.tailGap.start
            && this._TLAtomGap(p.tailGap) {
            p.tailGap.start := p.now
            p.limit := p.tailGap.finish := p.now+p.tailGap.hold
        }
        ; 显式保留尾部时补足原时长，其他操作也不能丢失随机或变量等待。
        needTail := false, tailUntil := p.now
        for gap in p.gaps
            if (!gap.HasOwnProp("used") && !this._TLPlain(gap.raw))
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
        ; 只重排同刻同类的按键端点，原子对齐和首尾衔接仍沿用原来的位置。
        if p.HasOwnProp("edgeRows") {
            groups := Map()
            for i,edgeEvent in ordered {
                if edgeEvent.b.finish<=edgeEvent.b.start || !p.edgeRows.Has(edgeEvent.b.id) || (!edgeEvent.up && p.op=="right")
                    continue
                edge := edgeEvent.time ":" edgeEvent.up
                if !groups.Has(edge)
                    groups[edge] := {slots:[],keys:"",edited:false}
                group := groups[edge]
                group.slots.Push(i)
                group.keys .= Format("{:09}{:09}`n",p.edgeRows[edgeEvent.b.id],i)
                if edgeEvent.b.chosen
                    group.edited := true
            }
            for edge,group in groups {
                if !group.edited || group.slots.Length<2
                    continue
                sorted := []
                for key in StrSplit(RTrim(Sort(group.keys),"`n"),"`n")
                    sorted.Push(ordered[Integer(SubStr(key,-9))])
                for k,i in group.slots
                    ordered[i] := sorted[k]
            }
        }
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
            shift := 0
            loop b.count {
                part := b.Clone(), part.count := 1, part.pause := 0
                part.force := false
                part.origin := b
                if A_Index==1
                    part.run := b
                offset := (A_Index-1)*(b.hold+b.pause)+shift
                if b.HasOwnProp("pauses")
                    shift += b.pauses.Get(A_Index,0)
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
        ; 只在穿插事件和不定等待处分段，其余连续点击仍写成一条指令。
        events := this._TLSortedEvents(p,keys), result := [], i := 1
        while i<=events.Length {
            e := events[i++], first := e.b
            result.Push(e)
            if e.up || !first.HasOwnProp("origin") || events[i].b!=first || first.force
                continue
            last := events[i++]
            while i<events.Length {
                next := events[i].b
                if !next.HasOwnProp("origin") || next.origin!=first.origin || events[i+1].b!=next
                    || next.force || next.start-first.finish!=first.origin.pause
                    || this._TLHasAtomicGapIn(p,first.start,next.finish)
                    break
                first.count++, first.pause := first.origin.pause, first.finish := next.finish
                last.time := first.finish, i += 2
            }
            result.Push(last)
        }
        return result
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
            priority := unchanged ? 2 : up && b.finish>b.start ? 1 : 3
            ; 菱形中心在点击外，左尖或右尖与同侧边界对齐时排在点击内。
            if p.HasOwnProp("dockTime") && t==p.dockTime {
                if b.finish>b.start
                    priority := up ? 1 : 3
                else if b.id==p.dock || b.chosen {
                    priority := 2
                    if t==p.dockKey.start && p.align==1
                        priority := 4
                    else if t==p.dockKey.finish && p.align==3
                        priority := 0
                }
            }
            p.events.Push({time:t,b:b,up:up})
            keys .= Format("{:019}{:01}{:09}{:09}`n",t,priority,order,p.events.Length)
        }
    }

    _TLPlainWaitMs(raw,&ms) {
        if !RegExMatch(raw,"^([^_0-9▶⭐🚫|]+)_([0-9]{1,10})$",&m) || GetCommandKey(m[1])!="间隔"
            return false
        ms := Integer(m[2])
        return ms<=2147483647
    }

    _TLCompactWaits(p,locked:="") {
        ; 只合并固定等待。删除或移走指令释放的时间不能改写相邻随机区间。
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
            && this._TLPlainWaitMs(next[lo],&high)
            && this._TLPlainWaitMs(next[lo-1],&high)
            lo--
        removed := Map(), sums := Map(), i := lo
        while i<=hi {
            if protected.Has(i) || !this._TLPlainWaitMs(next[i],&high) {
                i++
                continue
            }
            first := i++
            while i<=next.Length && !protected.Has(i) {
                if !this._TLPlainWaitMs(next[i],&addHigh)
                    break
                if addHigh>2147483647-high
                    break
                high += addHigh, removed[i++] := first
            }
            if i>first+1
                sums[first] := this._TLWaitText(high)
        }
        if removed.Count
            this._TLCompactRows(p,removed,sums)
    }

    _TLCompactRows(p,removed,sums) {
        next := p.out
        out := [], remap := [], auto := Map()
        for index,raw in next {
            if removed.Has(index) {
                pos := removed[index] ? remap[removed[index]] : 0
                if pos && !p.auto.Has(index) && auto.Has(pos)
                    auto.Delete(pos)
            } else if sums.Has(index) && sums[index] is Array {
                pos := 0
                for wait in sums[index] {
                    out.Push(wait)
                    auto[out.Length] := true
                }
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
            if pos && !kept.Has(pos) {
                kept[pos] := true
                mapped[from] := pos
            }
        }
        for to in p.picks {
            pos := remap[to]
            if pos && !chosen.Has(pos) {
                chosen[pos] := true
                picks.Push(pos)
            }
        }
        if p.HasOwnProp("lanes") {
            lanes := Map()
            for to,lane in p.lanes
                if remap[to]
                    lanes[remap[to]] := lane
            p.lanes := lanes
        }
        if p.HasOwnProp("rowSources") {
            rows := Map()
            for to,from in p.rowSources
                if remap[to]
                    rows[remap[to]] := from
            p.rowSources := rows
        }
        if p.HasOwnProp("events")
            for e in p.events
                if e.HasOwnProp("index") {
                    if remap[e.index]
                        e.index := remap[e.index]
                    else
                        e.DeleteProp("index")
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
                if anchorRandom && untilMs<g.finish {
                    this._TLDelay(p,g.start-p.now)
                    preferTail := untilMs==p.focus.start && p.focus.finish>=g.finish
                    split := this._TLSplitRange(p,g,untilMs,preferTail)
                    this._TLEmit(p,split[1],split[3]==1 ? g.seq : 0)
                    g.low := split[3]==2 ? g.low-(untilMs-g.start) : Min(g.low,g.finish-untilMs)
                    g.start := p.now := untilMs, g.high := g.hold := g.finish-untilMs
                    g.raw := split[2]
                    if split[3]==1
                        g.seq := 0
                    if g.low==g.high
                        g.mark := ""
                    p.gapPos--
                    continue
                }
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
                    this._TLEmit(p,this._TLRangeRaw(p,g,g.low-used,g.high-used,false,used!=0),g.seq)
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
                raw := (diff || g.HasOwnProp("swapped")) ? this._TLRangeRaw(p,g,g.low+diff,g.high+diff,false,!g.chosen) : g.raw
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
                ; 填充消耗的是这段等待的局部，不能把远处同号的等待一并缩短。
                raw := this._TLDuration(p,g,ms,!g.chosen && ms!=g.hold)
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
            this._TLFail("不能放入不确定间隔")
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

    _TLDuration(p,b,ms,fragment:=false) {
        if (IsObject(b) && b.HasOwnProp("mark") && b.mark=="variable")
            this._TLFail()
        if (b.HasOwnProp("raw") && (InStr(b.raw,"{") || InStr(b.raw,"}")) && !InStr(String(ms),"~"))
            this._TLFail()
        if this._TLSerial(b.raw)
            return this._TLConfigChange(p,b,{Time1:ms},fragment)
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
        numberedGroup := b.HasOwnProp("members") && this._TLSerial(b.raw)
        if (!b.pair && action=="点击" && !numberedGroup && !b.HasOwnProp("expand") && old.raw==b.raw && old.hold==b.hold && old.pause==b.pause && old.count==b.count)
            return b.raw
        if this._TLSerial(b.raw) {
            data := p.job.configs[this._TLSerial(b.raw)]
            if (action!="点击") {
                if data.HasOwnProp("KeyType") && !KeyUsesTargetWindow(data)
                    return this._TLConfigChange(p,b,{KeyType:action,Count:1},true)
                if data.HasOwnProp("KeyArr")
                    return this._TLConfigChange(p,b,{Type:action,ClickCount:1},true)
                if data.HasOwnProp("MouseMoveMode") && data.HasOwnProp("ClickCount") {
                    if data.HasOwnProp("OperateType")
                        return this._TLConfigChange(p,b,{OperateType:action,ClickCount:1},true)
                    if data.HasOwnProp("ActionType")
                        return this._TLConfigChange(p,b,{ActionType:action,ClickCount:1},true)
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
            if b.count==1 && !b.HasOwnProp("expand")
                fields.DeleteProp(fields.HasOwnProp("IntervalTime") ? "IntervalTime" : "ClickInterval")
            if numberedGroup {
                ; 首个成员可能是被原子拆开的按下，应恢复为点击。
                name := fields.HasOwnProp("HoldTime") ? "KeyType" : data.HasOwnProp("KeyArr") ? "Type"
                    : data.HasOwnProp("OperateType") ? "OperateType" : "ActionType"
                fields.%name% := "点击"
            }
            return this._TLConfigChange(p,b,fields,numberedGroup || b.HasOwnProp("expand"))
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

    ; 编辑已有指令只暂存同一序号的配置，预览不改缓存。拆出的独立片段才需要新号。
    _TLConfigChange(p,b,fields,fragment:=false) {
        serial := this._TLSerial(b.raw)
        ; 同一次拆分中，余下的随机片段可能还要再次扣除时间。沿用本计划预留的序号。
        fresh := !p.job.configs.Has(serial)
        original := fresh ? p.writes[serial] : p.job.configs[serial]
        if fresh
            fragment := false
        d := !fragment && p.writes.Has(serial) ? p.writes[serial] : JSON.parse(JSON.stringify(original,0),,false)
        for name,value in fields.OwnProps() {
            if d.HasOwnProp(name) && d.%name%==value
                continue
            if !fragment && original.HasOwnProp(name) && d.%name%!=original.%name%
                this._TLFail()
            d.%name% := value
        }
        if !fragment {
            p.writes[serial] := d
            if p.HasOwnProp("parts") && p.job.refs.Get(serial,0)>1 {
                if !p.HasOwnProp("editedRows")
                    p.editedRows := Map()
                p.editedRows[p.out.Length+1] := true
            }
            return b.raw
        }
        SplitSerialTextAndNumbers(serial,&cmd,&num)
        n := SubStr(this._TLStage(p,cmd,d),StrLen(cmd)+1)
        return RegExReplace(b.raw,"^[^_]*?\K\d+(?=_|$)",n, ,1)
    }

    _TLStage(p,cmd,d) {
        file := MySoftData.DataFileMap[cmd]
        n := SerialMap.Has(cmd) ? SerialMap[cmd].CurNum : 1
        loop {
            candidate := cmd n
            if (!p.writes.Has(candidate) && !p.job.configs.Has(candidate) && !p.job.refs.Has(candidate) && !MySoftData.DataCacheMap.Has(candidate)
                && (!SerialMap.Has(cmd) || !SerialMap[cmd].NumMap.Has(n)) && ReadCommandConfig(file,candidate,cmd)=="")
                break
            n++
        }
        d.SerialStr := candidate
        p.writes[candidate] := d
        return candidate
    }

    _TLVerify(p) {
        check := {blocks:[],held:Map(),keyEvents:Map(),configs:p.job.configs.Clone(),time:0,segment:0}
        shared := Map()
        for serial,d in p.writes {
            check.configs[serial] := d
            if p.job.refs.Get(serial,0)>1
                shared[serial] := true
        }
        ; 先核对本次编排。未选中的同号指令在编排后统一同步，时长差单独计入本层。
        for i,raw in p.out {
            if (i<p.start || i>p.out.Length-(p.job.raw.Length-p.stop))
                continue
            if shared.Count && shared.Has(key := this._TLSerial(raw))
                check.configs[key] := p.editedRows.Has(i) ? p.writes[key] : p.job.configs[key]
            this._TimelineParse(check,{id:i,text:raw,children:[]})
        }
        if (check.segment || check.time!=p.now-p.before)
            this._TLFail()
        if shared.Count && !p.bounded
            p.now := this._TLInspect(p.job,p.out,p.writes).time
        ; 同键交叠后配对对象可以改变。逐条核对原子动作及时间，完整点击仍核对整段。
        byIndex := Map()
        for block in check.blocks
            byIndex[block.id] := block
        for e in p.events {
            wanted := e.b
            if !e.HasOwnProp("index")
                continue
            if e.action!="" {
                actual := check.keyEvents.Get(e.index,0)
                if !actual || actual.identity!=wanted.identity || actual.action!=e.action || actual.time+p.before!=e.time
                    this._TLFail()
                continue
            }
            if !byIndex.Has(e.index) || check.keyEvents.Has(e.index)
                this._TLFail()
            actual := byIndex[e.index]
            if (actual.identity!=wanted.identity || actual.start+p.before!=wanted.start
                || actual.finish+p.before!=wanted.finish || actual.count!=wanted.count || actual.mark!="")
                this._TLFail()
        }
    }
