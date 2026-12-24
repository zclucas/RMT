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
        ; 单条点击自带全部按住时间和连点间隔。直接移除原指令，避免按旧时间补等待。
        removeClick := op=="delete" && b.identity!="" && !b.pair && b.finish>b.start
        ; 外层按键也在使用这段时间时，保留一次等长等待。
        if removeClick && this._TLSharedEnd(job,b) {
            p := this._TLBase(job,op)
            p.out[job.order[id]] := this._TLWaitText(b.finish-b.start)
            return p
        }
        if !removeClick && b.kind!="gap" && b.mark=="" && this._TLCan(job,b)
            return this._TLPlan(job,op=="cut" ? "delete" : op,id,0,0,keep,op=="cut" ? "lift" : "")

        positions := Map(job.order[id],true)
        if b.pair
            positions[job.order[b.pair]] := true
        p := this._TLBase(job,op)
        if removeClick
            p.shiftAfter := job.order[id]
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
        return this._TLPlan(j,"delete",ids,0,0,keep)
    }
