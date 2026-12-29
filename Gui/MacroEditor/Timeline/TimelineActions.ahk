    _TLBlockCommand(job,id,op,keep,locked:="") {
        if !RegExMatch(op,"^(copy|cut|disable|delete)$") || !job.index.Has(id) || !job.order.Has(id)
            this._TLFail()
        b := job.index[id]
        if b.kind=="disabled" || b.HasOwnProp("dead") || (b.pair && !job.order.Has(b.pair))
            this._TLFail()
        if op=="copy" || op=="cut"
            return this._TLRangeAction(job,id,0,0,keep,op=="copy" ? "clip" : "cut",locked)
        if op=="delete" && b.kind!="gap"
            return this._TLRemove(job,id,keep)

        positions := Map(job.order[id],true)
        if b.HasOwnProp("members")
            for member in b.members {
                positions[job.order[member]] := true
                part := job.source[job.order[member]]
                if part.pair
                    positions[job.order[part.pair]] := true
            }
        if b.pair
            positions[job.order[b.pair]] := true
        p := this._TLBase(job,op)
        if op=="disable" {
            for pos in positions
                p.out[pos] := "🚫" p.out[pos]
        } else {
            p.out := [], p.mapped.Clear(), p.auto.Clear()
            for pos,raw in job.raw {
                if positions.Has(pos)
                    continue
                this._TLEmit(p,raw,pos,false,job.path=="r" && this._tlAuto.Has(pos))
            }
        }
        return p
    }

    _TLRemove(job,ids,keep:=true) {
        p := this._TLBase(job,"delete")
        return this._TLRemoveFromPlan(p,job,this._TLBounds(job,ids,0,0).chosen,keep)
    }

    ; 删除和剪切共用同一次扫描。配对的按下和松开不占用时间，由中间的指令推进时钟。
    _TLRemoveFromPlan(p,j,chosen,keep) {
        members := []
        for id in chosen {
            b := j.index[id]
            if b.kind=="disabled" || b.HasOwnProp("dead") || (b.pair && !j.order.Has(b.pair))
                this._TLFail()
            if b.HasOwnProp("members")
                for member in b.members
                    members.Push(member)
        }
        ranges := keep ? [] : this._TLCollapseRanges(j,chosen)
        for member in members
            chosen[member] := true
        return this._TLTrimPlan(p,j,chosen,ranges)
    }

    ; 只扣减已判定可移除的时间。嵌入或调整手柄后使用候选序列的坐标，
    ; 不重新按时间排序，避免原子与相邻按键的同刻顺序改变。
    _TLTrimPlan(p,j,chosen,ranges) {
        removed := Map(), sums := Map(), cursor := 1, total := 0, expected := 0
        for region in ranges
            expected += region.r-region.l
        for i,raw in j.raw {
            b := j.source[i], picked := chosen.Has(b.id)
            if picked && (b.pair || b.kind=="gap" || b.finish==b.start) {
                removed[i] := 0
                continue
            }
            if !picked && b.kind!="gap"
                continue
            while cursor<=ranges.Length && ranges[cursor].r<=b.start
                cursor++
            k := cursor, cut := 0
            while k<=ranges.Length && ranges[k].l<b.finish {
                zone := ranges[k++]
                cut += Min(b.finish,zone.r)-Max(b.start,zone.l)
            }
            if !picked && !cut
                continue
            total += cut
            remain := b.finish-b.start-cut
            if !remain {
                removed[i] := 0
                continue
            }
            if picked {
                ; 整条点击删除后只留下等效固定等待，断点与轨道不传给等待。
                waits := []
                while remain>0 {
                    step := Min(remain,2147483647)
                    waits.Push(this._TLWaitText(step))
                    remain -= step
                }
                sums[i] := waits
            } else {
                if this._TLAtomGap(b) || b.mark=="random"
                    this._TLFail("不能放入不确定间隔")
                sums[i] := this._TLDuration(p,b,remain,true)
            }
        }
        if total!=expected
            this._TLFail()
        if total {
            p.affected++, p.collapse := ranges
            if p.HasOwnProp("now")
                p.now -= total
        }
        this._TLCompactRows(p,removed,sums)
        return p
    }

    ; 剪切只记录来源和收拢意图，提交粘贴前不修改宏、历史或轨道。
    _TLRangeAction(j,ids,a,z,keep,input,locked:="") {
        args := StrSplit(input,"~"), op := args[1]
        if op!="clip" && op!="cut"
            this._TLFail()
        s := this._TLBounds(j,ids,a,z)
        if ids==""
            this._TLCoverAtomGaps(j,s)
        lanes := Map()
        if args.Length>1
            for token in StrSplit(args[2],";") {
                pair := StrSplit(token,"=")
                if pair.Length==2 && IsInteger(pair[2])
                    lanes[pair[1]] := Integer(pair[2])
            }
        text := this._TLCopy(j,s,op=="cut",lanes)
        if op=="cut" && ids=="" {
            for b in j.blocks {
                if b.start<s.l || b.finish>s.r || b.start>=s.r || b.kind=="gap"
                    continue
                ids .= (ids=="" ? "" : "+") b.id
            }
            if ids==""
                this._TLFail()
        }
        if op=="cut" && locked!="" {
            chosen := this._TLBounds(j,ids,0,0).chosen
            for id in StrSplit(locked,"+")
                if chosen.Has(id)
                    this._TLFail("轨道已锁定")
        }
        this._TLWriteClip(text)
        if op=="cut" {
            this._tlPendingCut := {source:j,ids:ids,keep:keep,text:text,locked:locked,seq:DllCall("GetClipboardSequenceNumber","UInt")}
            this.ui.Update("MacroTimeline","TL_CUT",ids)
        }
    }

    ; 在同一份原时序上计算待扣除的半开区间，返回按时间排序的并集。
    ; tail 是新右端。extra 按起点排列，代表移走旧指令前已嵌入的新指令。
    _TLCollapseRanges(job,selected,tail:=-1,extra:=0) {
        targets := [], occupied := [], atoms := [], breaks := []
        added := IsObject(extra) ? extra.Length : 0
        i := 1, j := 1, blocks := job.blocks
        while i<=blocks.Length || j<=added {
            fresh := j<=added && (i>blocks.Length || extra[j].start<blocks[i].start)
            b := fresh ? extra[j++] : blocks[i++]
            if b.kind=="disabled" || b.HasOwnProp("dead")
                continue
            l := b.start, r := b.finish
            if b.kind=="gap" {
                if b.mark=="random" || this._TLAtomGap(b)
                    breaks.Push({at:l,joint:false})
                continue
            }
            picked := !fresh && selected.Has(b.id)
            if !picked && r>l {
                if occupied.Length && occupied[-1].r>=l
                    occupied[-1].r := Max(occupied[-1].r,r)
                else
                    occupied.Push({l:l,r:r})
                continue
            }
            pos := fresh ? (b.HasProp("pos") ? b.pos : 0) : job.order.Get(b.id,0)
            if r==l {
                atoms.Push({at:l,pos:pos,picked:picked})
                continue
            }
            stop := b.HasOwnProp("members") ? b.stop : b.pair ? job.order[b.pair] : pos
            if !targets.Length || targets[-1].r<l {
                targets.Push({l:l,r:r,first:pos,last:stop})
                continue
            }
            ; 首尾相接的选中跨度合并，但保留跨原分界的内部间隔。
            prev := targets[-1]
            if prev.r==l
                breaks.Push({at:l,joint:true})
            if r>prev.r
                prev.r := r, prev.last := stop
            else if r==prev.r
                prev.last := Max(prev.last,stop)
        }
        if !targets.Length
            return []
        if targets.Length>1 && atoms.Length
            targets := this._TLConnectTargets(targets,atoms)

        ranges := [], a := 1, k := 1, m := 1
        for area in targets {
            l := area.l, r := area.r
            if r<=tail
                continue
            ; 原子在按下之后、松开之前才属于内部，同毫秒按指令顺序区分。
            first := r, last := l
            while a<=atoms.Length && atoms[a].at<=r {
                atom := atoms[a++], t := atom.at
                if atom.picked || t<l || (t==l && atom.pos<=area.first) || (t==r && atom.pos>=area.last)
                    continue
                first := Min(first,t), last := Max(last,t)
            }
            hasAtom := first<=last
            while k<=occupied.Length && occupied[k].r<=l
                k++
            cursor := l, n := k
            while n<=occupied.Length && occupied[n].l<r {
                span := occupied[n++]
                if hasAtom {
                    ; 多个原子或原子和按键混合时，保护首尾事件之间的整个区域。
                    first := Min(first,span.l), last := Max(last,span.r)
                    continue
                }
                if cursor<span.l {
                    ; 先判断完整内部间隔，再裁到缩短的尾部。两端的等待可以整条移除。
                    while m<=breaks.Length && breaks[m].at<cursor
                        m++
                    guarded := cursor>l && ((cursor<tail && tail<span.l)
                        || (m<=breaks.Length && (breaks[m].at<span.l || (breaks[m].joint && breaks[m].at==span.l))))
                    if !guarded && tail<span.l
                        ranges.Push({l:Max(cursor,tail),r:span.l})
                }
                cursor := span.r
            }
            ; 单个原子本身不占时间。
            if hasAtom && first<last {
                if Max(l,tail)<first
                    ranges.Push({l:Max(l,tail),r:first})
                cursor := last
            }
            if cursor<r
                ranges.Push({l:Max(cursor,tail),r:r})
        }
        return ranges
    }

    ; 单侧边界原子不连接两个区域。内部有未选中原子时，各段单独判断。
    _TLConnectTargets(targets,atoms) {
        joined := [targets[1]], i := 1
        loop targets.Length-1 {
            prev := joined[-1], next := targets[A_Index+1]
            left := right := inside := blocked := false
            while i<=atoms.Length && atoms[i].at<=next.l {
                atom := atoms[i++]
                if atom.at<prev.r
                    continue
                if atom.at==prev.r {
                    if atom.picked && atom.pos>prev.last
                        left := true
                } else if atom.at==next.l {
                    if atom.picked && atom.pos<next.first
                        right := true
                } else if atom.picked
                    inside := true
                else
                    blocked := true
            }
            if !blocked && (inside || (left && right))
                prev.r := next.r, prev.last := next.last
            else
                joined.Push(next)
        }
        return joined
    }
