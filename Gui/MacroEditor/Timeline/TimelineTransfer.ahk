    _TLBase(job,op) {
        p := {op:op,job:job,writes:Map(),out:job.raw.Clone(),auto:Map(),mapped:Map(),picks:[],affected:0,impacts:"",keep:true,
            start:1,stop:job.raw.Length,events:[]}
        for i,raw in job.raw {
            p.mapped[i] := i
            if (job.path=="r" && this._tlAuto.Has(i))
                p.auto[i] := true
        }
        return p
    }

    _TLRangeRaw(p,b,low,high,fixed:=false) {
        if (low<0 || high<low)
            this._TLFail()
        if this._TLSerial(b.raw)
            return this._TLConfigChange(p,b,{Time1:low,Time2:high,Type:fixed ? "固定" : "随机"})
        return this._TLDuration(p,b,fixed ? low : low "~" high)
    }

    ; 随机变量只改非变量的那一端，变量端保持原子不可覆盖。
    _TLRandVarRaw(p,b,op,value) {
        lowVar := b.HasOwnProp("lowVar") && b.lowVar
        highVar := b.HasOwnProp("highVar") && b.highVar
        if (op=="lower" && lowVar) || (op=="upper" && highVar)
            this._TLFail()
        if (value<0 || value>2147483647 || (op=="lower" && !highVar && value>b.high) || (op=="upper" && !lowVar && value<b.low))
            this._TLFail()
        serial := this._TLSerial(b.raw)
        if serial {
            if !p.job.configs.Has(serial)
                this._TLFail()
            return this._TLConfigChange(p,b,op=="lower" ? {Time1:value, Type:"随机"} : {Time2:value, Type:"随机"})
        }
        args := StrSplit(b.raw,"_",,3)
        bounds := StrSplit(args.Length>=2 ? args[2] : "","~")
        if (bounds.Length<2)
            this._TLFail()
        if (op=="lower")
            bounds[1] := value
        else
            bounds[2] := value
        raw := args[1] "_" bounds[1] "~" bounds[2]
        if (args.Length>2)
            raw .= "_" args[3]
        return raw
    }

    _TLOpenWaitEditor(job,id,revision,cursor) {
        if !job.index.Has(id) || !job.order.Has(id) || job.index[id].kind!="gap"
            this._TLFail()
        cmd := RMTParseErrHandle(job.index[id].raw).cmd
        serial := this._TLSerial(cmd)
        ; 标尺上编辑间隔统一走时间轴回调，合并新相邻的随机间隔，并保留编号引用。
        if serial {
            d := job.configs[serial], parts := StrSplit(cmd,"_",,2)
            value := d.Time1
            if CmdEnumZh(d.Type,CmdEnumIntervalNames())=="随机"
                value .= "~" d.Time2
            cmd := GetLang("间隔") "_" value (parts.Length>1 ? "_" parts[2] : "")
        }
        form := IntervalGui()
        form.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        form.SureBtnAction := (raw) => SetTimer(ObjBindMethod(this,"_TLEdit",
            ["E",revision,"waitCommand",id,0,0,1,0,cursor,raw]),-1)
        this._ShowDiagnosticSubGui(form,serial ? cmd : GetCmdStr(cmd))
    }

    _TLSetWaitCommand(job,id,raw) {
        if !job.order.Has(id) || !job.index.Has(id) || job.index[id].kind!="gap"
            this._TLFail()
        commands := SplitMacro(raw)
        if commands.Length!=1
            this._TLFail()
        parts := StrSplit(commands[1],"_",,3)
        if parts.Length<2 || GetCommandKey(parts[1])!="间隔"
            this._TLFail()
        pos := job.order[id], p := this._TLBase(job,"waitCommand")
        source := job.raw[pos], cmd := RMTParseErrHandle(source).cmd
        if this._TLSerial(cmd) {
            bounds := StrSplit(parts[2],"~")
            if !bounds.Length || bounds.Length>2
                this._TLFail()
            fields := {Type:bounds.Length==2 ? "随机" : "固定",Time1:bounds[1]}
            if bounds.Length==2
                fields.Time2 := bounds[2]
            b := job.index[id].Clone(), b.raw := cmd
            this._TLConfigChange(p,b,fields)
            ; 仅此处的备注跟随编辑框，保留原来的标记及错误处理后缀。
            p.out[pos] := StrSplit(cmd,"_",,2)[1] (parts.Length==3 ? "_" parts[3] : "")
        } else
            p.out[pos] := GetCmdSymbol(StrSplit(cmd,"_",,2)[1]) commands[1]
        p.out[pos] .= SubStr(source,StrLen(cmd)+1)
        p.picks.Push(pos)
        return p
    }

    _TLParameter(j,op,id,a,z) {
        if (!j.index.Has(id) || !j.order.Has(id))
            this._TLFail()
        b := j.index[id], i := j.order[id]
        p := this._TLBase(j,op)
        if (op=="downEdge" || op=="upEdge")
            return this._TLHeldEdge(j,b,p,op,a,z)
        if (op=="retry" || op=="timeout" || op=="times") {
            if (z>2147483647)
                this._TLFail()
            d := j.configs[this._TLSerial(b.raw)]
            field := op=="retry" ? "SearchInterval" : op=="times" ? "InsertCount" : d.HasOwnProp("TimeoutMs") ? "TimeoutMs" : "Timeout"
            if (!d.HasOwnProp(field) || !IsInteger(d.%field%) || (op=="retry" && b.retry<0) || (op=="times" && b.mark!="call"))
                this._TLFail()
            props := {}, props.%field% := z
            p.out[i] := this._TLConfigChange(p,b,props)
            p.focus := b
        } else {
            if (z>2147483647 || (op!="lower" && op!="upper" && op!="fixed"))
                this._TLFail()
            if (b.mark!="random" && b.mark!="randvar" && !(op=="fixed" && b.mark=="variable"))
                this._TLFail()
            if (b.mark=="randvar") {
                if (op!="lower" && op!="upper")
                    this._TLFail()
                if (op=="lower" && b.HasOwnProp("lowVar") && b.lowVar) || (op=="upper" && b.HasOwnProp("highVar") && b.highVar)
                    this._TLFail()
            }
            lo := op=="fixed" ? z : op=="lower" ? z : b.low
            hi := op=="fixed" ? z : op=="upper" ? z : b.high
            if (b.mark=="randvar" && op=="lower" && b.HasOwnProp("highVar") && b.highVar && hi<lo)
                hi := lo
            if (b.mark=="randvar" && op=="upper" && b.HasOwnProp("lowVar") && b.lowVar && lo>hi)
                lo := hi
            p.out[i] := b.mark=="randvar" ? this._TLRandVarRaw(p,b,op,op=="lower" ? lo : hi) : this._TLRangeRaw(p,b,lo,hi,op=="fixed")
            p.focus := {start:b.start,finish:b.start+hi}
        }
        p.picks.Push(p.mapped.Get(i,i))
        return p
    }

    ; 从最深正文逐层写回，同一序号的不同分支合并到同一份配置。
    _TLFold(plans) {
        scopes := this._tlScopes, writes := Map(), order := "", staged := Map()
        for path,part in plans.Clone() {
            if (part.job.readOnly)
                this._TLFail()
            for key,d in part.writes {
                if writes.Has(key) && (!part.job.configs.Has(key) || !(JSON.stringify(writes[key],0)==JSON.stringify(d,0)))
                    this._TLFail()
                writes[key] := d
            }
            j := part.job
            while j.parent!="" {
                j := scopes[j.parent]
                if !plans.Has(j.path)
                    plans[j.path] := this._TLBase(j,"scope")
            }
        }
        for path,p in plans {
            order .= Format("{:04}",StrLen(path)) path Chr(10)
            p.writes := writes
        }
        for line in StrSplit(Trim(Sort(order,"R"),Chr(10)),Chr(10)) {
            path := SubStr(line,5)
            if (path=="r")
                continue
            part := plans[path], c := part.job, parent := plans[c.parent]
            pos := parent.mapped[c.owner], b := parent.job.source[c.owner]
            if (!b.HasOwnProp("paths") || !this._TLContainsPath(b,c.path) || parent.out[pos]!=b.raw)
                this._TLFail()
            if !parent.HasOwnProp("cutDestination")
                parent.picks.Push(pos)
            field := c.field, body := GetLangMacro(this._TLJoin(part.out),2)
            oldBody := GetLangMacro(this._TLJoin(c.raw),2)
            if body==oldBody
                continue
            serial := this._TLSerial(b.raw), key := serial "." field "." c.slot
            if staged.Has(key) {
                if !(staged[key]==body)
                    this._TLFail()
                continue
            }
            staged[key] := body
            this._TLConfigChange(parent,b,{})
            d := writes[serial]
            if !(oldBody==GetLangMacro(field=="MacroArr" ? d.MacroArr[c.slot] : d.%field%,2))
                this._TLFail()
            if (field=="MacroArr")
                d.MacroArr[c.slot] := body
            else
                d.%field% := body
        }
        root := plans["r"]
        root.subPlans := plans.Clone()
        root.subPlans.Delete("r")
        return root
    }

    _TLContainsPath(b,path) {
        for candidate in b.paths
            if (candidate==path)
                return true
        return false
    }

    _TLFindNode(id,&scope,&item) {
        for path,j in this._tlScopes {
            if j.readOnly
                continue
            if j.order.Has(id) {
                scope := j,item := j.source[j.order[id]]
                return true
            }
            if (j.HasOwnProp("group") && j.group==id && id!="") {
                scope := j,item := ""
                return true
            }
        }
        return false
    }

    _TLTransfer(from,ids,to,a,keep,seg:=0,collapse:=false) {
        if (from.readOnly || to.readOnly || from.path==to.path || a<0 || !ids)
            this._TLFail()
        clip := this._TLClip(from,ids), latest := 0
        for part in clip.parts {
            latest := Max(latest,part.finish)
        }
        ; 是否补偿目标分支的增长与源位置的 Shift 收拢分别处理。
        dest := this._TLPlan(to,"stamp","",a,seg,true,clip)
        src := this._TLRemove(from,ids,!collapse)
        plans := Map(from.path,src,to.path,dest)
        delta := Max(0,a+latest-to.time)
        note := from.caption " → " to.caption "  +" a " ms" Chr(10) GetLang("影响指令") "  " to.time " → " (to.time+delta) " ms"
        if (to.parent!="") {
            parent := this._tlScopes[to.parent], owner := parent.source[to.owner]
            note .= "  ×" owner.cycles
            if (delta && !keep)
                note .= "  ⚠ " GetLang("允许延长") " +" delta*owner.cycles " ms"
            if (owner.mark=="search")
                note .= "  ⚠ " GetLang("变量") " / " GetLang("搜索")
            if (delta && owner.mark=="loop")
                note .= Chr(10) "Δ₂ +" delta " ms   Δ" owner.cycles " +" (delta*Max(0,owner.cycles-1)) " ms"
            if (delta && keep) {
                if (!plans.Has(parent.path))
                    plans[parent.path] := this._TLBase(parent,"scope")
                this._TLCompensate(plans,parent,owner,to,delta)
                note .= Chr(10) GetLang("间隔") " −" (owner.cycles*delta) " ms"
                if (owner.paths.Length>1)
                    note .= " · " GetLang("其他分支") " +" delta " ms"
            }
        }
        this._TLCompactRandomWaits(src)
        this._TLCompactRandomWaits(dest)
        p := this._TLFold(plans)
        p.note := note, p.focus := dest.focus
        return p
    }

    _TLCompensate(plans,j,b,c,delta) {
        if (InStr(b.raw,"▶") || InStr(b.raw,"⭐") || b.HasOwnProp("unsafe") || j.control!="" || c.unsafe || b.cycles<1)
            this._TLFail()
        p := plans[j.path], i := p.mapped[b.pos]+1
        if (j.refs.Get(this._TLSerial(b.raw),0)>1 || c.low!=c.high)
            this._TLFail()
        if this.HasOwnProp("MacroTreeViewCon") && IsObject(this.MacroTreeViewCon) && j.nodes.Length>b.pos && (this.MacroTreeViewCon.IsBreakPoint(b.id)
            || this.MacroTreeViewCon.IsBreakPoint(j.nodes[b.pos+1].id))
            this._TLFail()
        need := delta*b.cycles
        if (i>p.out.Length || !this._TLPlain(p.out[i]) || GetCommandKey(StrSplit(p.out[i],"_")[1])!="间隔")
            this._TLFail()
        remain := Integer(StrSplit(p.out[i],"_")[2])-need
        if (remain<0)
            this._TLFail()
        for path in b.paths {
            if path==c.path
                continue
            other := this._tlScopes[path]
            if (other.unsafe || other.segment || plans.Has(path))
                this._TLFail()
            patch := this._TLBase(other,"scope")
            patch.out.Push(GetLang("间隔") "_" delta)
            plans[path] := patch
        }
        p.out[i] := GetLang("间隔") "_" remain
    }

    _TLDrop(j,ids,a,z,keep,input,preview:=0) {
        fields := StrSplit(input,"~"), way := fields[1]
        if (way=="node" ? fields.Length!=3 : (way!="tree" && way!="path") || fields.Length!=2)
            this._TLFail()
        from := j, to := j
        if (way=="tree") {
            if !this._TLFindNode(ids,&from,&item) || !IsObject(item)
                this._TLFail()
            ids := item.id
            if (item.identity && this.MultiSelectItems.Has(item.id)) {
                for b in from.blocks
                    if (b.id!=item.id && b.identity && this.MultiSelectItems.Has(b.id))
                        ids .= "+" b.id
            }
        } else if (way=="node") {
            if !this._TLFindNode(fields[2],&to,&item)
                this._TLFail()
            if IsObject(item) {
                a := fields[3]=="top" ? item.start : item.finish
                z := item.segment+(item.HasOwnProp("boundary") && fields[3]!="top" ? 1 : 0)
            } else
                a := to.time,z := to.segment
        }
        if (way!="node" && fields[2]!="")
            to := this._tlScopes[fields[2]]
        if (from.index.Has(ids) && from.index[ids].HasOwnProp("paths"))
            return this._TLMoveScope(from,from.index[ids],to,a,z,keep)
        if (to.path==from.path) {
            atom := from.index.Get(ids,"")
            if this._TLIsAtom(from,atom) && atom.segment==z
                return this._TLAtomMove(from,ids,a,"",preview)
            return this._TLPlan(from,"move",ids,a,z,keep)
        }
        collapse := !keep
        if (preview || to.parent=="")
            return this._TLTransfer(from,ids,to,a,true,z,collapse)
        try return this._TLTransfer(from,ids,to,a,true,z,collapse)
        catch ValueError as e {
            clip := this._TLClip(from,ids), length := 0
            for x in clip.parts
                length := Max(length,x.finish)
            if (a+length<=to.time)
                throw e
            extended := this._TLTransfer(from,ids,to,a,false,z,collapse)
            buttons := [GetLang("允许延长"),GetLang("取消")]
            if (to.time>=length) {
                try {
                    nearest := this._TLTransfer(from,ids,to,to.time-length,true,z,collapse)
                    buttons.InsertAt(1,GetLang("保持时间") " " (to.time-length) " ms")
                }
            }
            choice := RmtDialog.Choose(extended.note,GetLang("时间轴"),buttons,this.Hwnd(),0,buttons.Length)
            if (choice==1 && buttons.Length==3)
                return nearest
            if (choice==buttons.Length-1)
                return extended
            throw e
        }
    }

    _TLMoveScope(from,b,to,a,seg,keep) {
        if (to.readOnly || from.readOnly || from.path==to.path && a==b.start || InStr(to.path ".",from.path "." b.pos "b")==1)
            this._TLFail()
        ancestor := to
        while ancestor.parent!="" {
            j := this._tlScopes[ancestor.parent]
            if (this._TLSerial(j.raw[ancestor.owner])==this._TLSerial(b.raw))
                this._TLFail()
            ancestor := j
        }
        dur := b.finish-b.start
        if (keep && (b.HasOwnProp("unsafe") || b.low!=b.high || b.mark=="trigger" || b.mark=="call"))
            this._TLFail()
        if (from==to && seg!=b.segment)
            this._TLFail()
        src := this._TLBase(from,"scope"), dest := from==to ? src : this._TLBase(to,"scope")
        if keep {
            src.out[b.pos] := GetLang("间隔") "_" dur
            src.mapped.Delete(b.pos)
        }
        pieces := [], at := 0, remove := false
        for i,raw in to.raw {
            x := to.source[i]
            if (x.segment!=seg)
                continue
            if (!keep && x.start==a && (!x.pair || x.id==to.nodes[i].id)) {
                at := i
                break
            }
            if (keep && x.kind=="gap" && this._TLPlain(raw) && x.start<=a && a+dur<=x.finish) {
                for key,held in to.held
                    this._TLFail()
                for item in to.blocks
                    if (item.identity && item.start<a+dur && item.finish>a)
                        this._TLFail()
                at := i,remove := true
                if (x.start<a)
                    pieces.Push(GetLang("间隔") "_" (a-x.start))
                break
            }
        }
        if (!at && a==to.time && seg==to.segment && !keep)
            at := to.raw.Length+1
        if !at
            this._TLFail()
        newIndex := at+pieces.Length
        pieces.Push(b.raw)
        if remove {
            dest.out.RemoveAt(at)
            dest.mapped.Delete(at)
            rest := to.source[at].finish-a-dur
            if (rest>0)
                pieces.Push(GetLang("间隔") "_" rest)
        }
        dest.out.InsertAt(at,pieces*)
        for i,idx in dest.mapped
            if idx>=at
                dest.mapped[i] := idx+pieces.Length-(remove?1:0)
        if !keep {
            old := src.mapped[b.pos]
            src.out.RemoveAt(old),src.mapped.Delete(b.pos)
            for i,idx in src.mapped
                if idx>old
                    src.mapped[i] := idx-1
            if (src==dest && old<newIndex)
                newIndex--
        }
        if (src==dest)
            src.mapped[b.pos] := newIndex
        dest.picks.Push(newIndex)
        src.auto := Map(),dest.auto := Map()
        this._TLCompactRandomWaits(src)
        if src!=dest
            this._TLCompactRandomWaits(dest)
        p := this._TLFold(Map(from.path,src,to.path,dest))
        p.note := from.caption " → " to.caption "  +" a " ms  " b.label "  " (keep ? GetLang("保持时间") : "⚠ " GetLang("流程控制"))
        return p
    }

    _TLLocal(p,&message,source:="") {
        c := p.job, plans := Map(c.path,p)
        if IsObject(source)
            plans[source.job.path] := source
        parent := this._tlScopes[c.parent], owner := parent.source[c.owner]
        extended := p.HasOwnProp("now") && !p.bounded && p.now>c.time
        if message!="" || extended
            message .= (message=="" ? "" : Chr(10)) c.caption "  ×" owner.cycles
        if extended {
            delta := p.now-c.time
            message .= Chr(10) GetLang("影响指令") "  " c.time " → " p.now " ms"
            if (owner.cycles>1)
                message .= "  Δ₂ +" delta " ms  Δ" owner.cycles " +" (delta*(owner.cycles-1)) " ms"
            if p.keep {
                if !plans.Has(parent.path)
                    plans[parent.path] := this._TLBase(parent,"scope")
                try {
                    this._TLCompensate(plans,parent,owner,c,delta)
                    message .= Chr(10) GetLang("间隔") " −" owner.cycles*delta " ms"
                    if (owner.paths.Length>1)
                        message .= " · " GetLang("其他分支") " +" delta " ms"
                } catch ValueError {
                    plans := Map(c.path,p)
                    if IsObject(source)
                        plans[source.job.path] := source
                    message .= Chr(10) "⚠ " GetLang("允许延长") " +" delta*owner.cycles " ms"
                }
            }
        }
        root := this._TLFold(plans)
        ; 剪切收拢可能改变上级容器序号。按各层的写回映射重建目标路径。
        if p.picks.Length || p.HasOwnProp("lanes") {
            suffix := "", child := c
            loop {
                parentPlan := plans[child.parent]
                pos := parentPlan.mapped[child.owner]
                suffix := SubStr(child.path,StrLen(child.parent "." child.owner)+1) suffix
                if child.parent=="r"
                    break
                suffix := "." pos suffix
                child := parentPlan.job
            }
            remap := Map()
            for old,next in p.mapped
                remap[next] := c.nodes[old].id
            if p.HasOwnProp("rowSources")
                for next,old in p.rowSources
                    remap[next] := c.nodes[old].id
            root.destination := {root:pos,suffix:suffix,picks:p.picks,remap:remap,lanes:p.HasOwnProp("lanes") ? p.lanes : Map()}
        }
        return root
    }
