    _TLBlockCommand(job,id,op,keep,&clip) {
        if !RegExMatch(op,"^(copy|cut|disable|delete)$") || !job.index.Has(id) || !job.order.Has(id)
            this._TLFail()
        b := job.index[id]
        if b.kind=="disabled" || b.HasOwnProp("dead") || (b.pair && !job.order.Has(b.pair))
            this._TLFail()
        if op=="copy" || op=="cut" {
            bounds := this._TLBounds(job,id,0,0)
            clip := {text:this._TLCopy(job,bounds)}
            if op=="copy" {
                this._TLWriteClip(clip)
                return
            }
        }
        if (op=="delete" || op=="cut") && b.kind!="gap"
            return this._TLRemove(job,id,op=="cut")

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

    ; 按原指令顺序扫描。选中跨度的并集只删除一次，有未选事件穿插则保留该段时间。
    _TLRemove(job,ids,lift:=false) {
        chosen := this._TLBounds(job,ids,0,0).chosen
        for id in chosen {
            b := job.index[id]
            if b.kind=="gap" || b.kind=="disabled" || b.HasOwnProp("dead") || (b.pair && !job.order.Has(b.pair))
                this._TLFail()
        }
        edges := Map(), members := []
        for id in chosen {
            b := job.index[id]
            if b.HasOwnProp("members") {
                edges[job.order[id]] := 1, edges[b.stop] := -1
                for member in b.members
                    members.Push(member)
            }
        }
        for member in members
            chosen[member] := true
        p := this._TLBase(job,lift ? "cut" : "delete")
        p.out := [], p.auto.Clear(), p.mapped.Clear()
        outer := 0, depth := 0, last := 0
        for i,raw in job.raw {
            b := job.source[i], picked := chosen.Has(b.id)
            closing := b.pair && job.order[b.pair]==i
            if !picked && b.pair
                outer += closing ? -1 : 1
            if !depth && !picked {
                this._TLEmit(p,raw,i)
                continue
            }
            if !depth
                first := i, retain := lift || outer>0
            depth += edges.Get(i,0)
            if picked && b.pair
                depth += closing ? -1 : 1
            if !picked && b.kind!="gap"
                retain := true
            if depth
                continue
            last := i
            if !retain
                continue
            loop i-first+1 {
                k := first+A_Index-1, part := job.source[k]
                if !chosen.Has(part.id)
                    this._TLEmit(p,job.raw[k],k)
                else if !part.pair && part.finish>part.start
                    this._TLDelayReplacement(p,part.finish-part.start)
            }
        }
        if depth || !last
            this._TLFail()
        return p
    }

    _TLDelayReplacement(p,ms) {
        while ms>0 {
            step := Min(ms,2147483647)
            this._TLEmit(p,this._TLWaitText(step),0,false,true)
            ms -= step
        }
    }

    _TLRangeAction(j,ids,a,z,keep,input,&clip) {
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
        clip := {text:text}
        if op!="cut"
            return this._TLWriteClip(clip)
        if ids=="" {
            x := this._TLSlice(j,s)
            if !x.cross.Length && !x.span.Length && x.body.Length
                return this._TLSplice(this._TLBase(j,"cut"),x,[],0,keep)
            for b in j.blocks {
                if b.start<s.l || b.finish>s.r || b.start>=s.r || b.kind=="gap"
                    continue
                ids .= (ids=="" ? "" : "+") b.id
            }
        }
        if ids==""
            this._TLFail()
        if !InStr(ids,"+") && !this._TLCan(j,j.index[ids]) {
            if this._TLStandaloneKey(j,j.index[ids])
                return this._TLBlockCommand(j,ids,"delete",keep,&unused)
            x := this._TLSlice(j,s)
            if x.warning!="" || x.body.Length!=1
                this._TLFail()
            return this._TLSplice(this._TLBase(j,"cut"),x,[],0,keep)
        }
        return this._TLRemove(j,ids,true)
    }
