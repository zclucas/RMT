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
        saveWait(raw) {
            vars := ["E",revision,"waitCommand",id,0,0,1,0,cursor,raw]
            if job.HasOwnProp("inline")
                vars.localPath := job.path
            SetTimer(ObjBindMethod(this,"_TLEdit",vars),-1)
        }
        form.SureBtnAction := saveWait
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

    ; 目标正文不属于主宏的树。复用原指令编辑器，但以打开时的目标和修订号确认写回。
    _TLOpenTargetCommand(job,id) {
        if !this._TLCurrent(job.rev) || this._tlBusy || this.CurrentItemID || this.RecordMacroCon.Value
            return
        if job.index.Has(id) && job.index[id].kind=="gap"
            return this._TLOpenWaitEditor(job,id,job.rev,this._tlModel.source[job.owner].start)
        pos := job.order[id], raw := job.raw[pos], cmd := GetCmdStr(RMTParseErrHandle(raw).cmd)
        cmd := MySoftData.CmdJoyNToJoyFriendly(MySoftData.ParseCmdJoyDisplay(cmd))
        name := GetCmdOnlyText(StrSplit(cmd,"_",,2)[1])
        if name==GetLang("按键") && IsJoyLegacyKeyCmd(cmd)
            name := GetLang("手柄")
        if PromptUsesEditor(cmd)
            name := GetLang("提示")
        if !this.SubGuiMap.Has(name)
            return
        shared := this.SubGuiMap[name]
        if shared is SearchProGui || shared is SearchComboGui
            shared := this._SearchNeedsMultiEditor(cmd) ? this.SearchComboGui : this.SearchGui
        token := job.rev ":" id, form := this.ResolveSubGuiInstance(shared,2,token)
        if this.IsSubGuiVisible(form) {
            try WinActivate("ahk_id " form.Hwnd())
            return
        }
        state := {job:job,pos:pos,rev:job.rev,window:this.ui,serial:this._TLSerial(cmd),temp:""}
        try {
            this._TLCheckTargets(Map(job.targetItem,{table:job.targetTable,before:job.body}))
            ; 部分编辑器在回调前自行保存，另一些直接修改缓存。先隔离副本，旧窗口即使
            ; 在切换引用后才确定，也不能覆盖原编号。确认时统一纳入时间轴的撤销事务。
            if state.serial!="" {
                SplitSerialTextAndNumbers(state.serial,&key,&num)
                original := this._TimelineConfig(job,key,num,state.serial)
                stamp := JSON.stringify(original,0)
                if !(job.stamps.Get(state.serial,stamp)==stamp)
                    this._TLFail()
                job.stamps[state.serial] := stamp
                copy := JSON.parse(stamp,,false)
                state.file := MySoftData.DataFileMap[key]
                state.cache := MySoftData.DataCacheMap
                state.temp := this._TLStage({job:job,writes:Map()},key,copy)
                RegisterCommandSerial(state.temp)
                state.cache[state.temp] := copy
                cmd := GetLangCmd(state.temp,1) SubStr(cmd,StrLen(StrSplit(cmd,"_",,2)[1])+1)
            }
            context := {TableID:job.targetTable.ID,ItemID:job.targetItem.ID}
            form._OpenEditType := 2, form._OpenItemId := token
            form.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
            if form.HasOwnProp("WindowBindingContext")
                form.WindowBindingContext := context
            form.SureBtnAction := action := ObjBindMethod(this,"_TLTargetCommand",state)
            FeedbackDiagnostics.ShowEditor(form,cmd,context)
            SetTimer(release,-500)
        } catch as err {
            this._TLReleaseTargetCommand(state)
            this._TLFeedback(job.rev,0,2,err is ValueError ? err.Message : GetLang("无法安全转换"),"",job.path)
        }
        ; 取消窗口没有确定回调，编辑器实例也可能马上被其他节点复用。
        release() {
            if !state.HasOwnProp("job") || state.HasOwnProp("confirming")
                return
            if form.SureBtnAction==action && (form.HasOwnProp("_closed") ? !form._closed : IsObject(form.ui))
                SetTimer(release,-500)
            else
                this._TLReleaseTargetCommand(state)
        }
    }

    _TLReleaseTargetCommand(state) {
        if !state.HasOwnProp("job")
            return
        state.DeleteProp("job"), state.DeleteProp("window")
        if state.temp!="" {
            cache := state.DeleteProp("cache")
            if cache.Has(state.temp)
                cache.Delete(state.temp)
            CfgDelete(state.file,SettingSection,state.temp)
        }
    }

    _TLTargetCommand(state,raw,data:="") {
        if !state.HasOwnProp("job") || state.HasOwnProp("confirming")
            return
        state.confirming := true
        job := state.job
        try {
            if !this._TLCurrent(state.rev) || this.ui!=state.window || !this._TLActiveBranch(job.path)
                || this._tlScopes[job.path]!=job || this._tlBusy || this.DebugItemID || this.CurrentItemID
                || this.RecordMacroCon.Value || this._undoBatch
                return
            this._TLCheckTargets(Map(job.targetItem,{table:job.targetTable,before:job.body}))
            if SplitMacro(raw).Length!=1
                this._TLFail()
            p := this._TLBase(job,"edit"), pos := state.pos, source := job.raw[pos]
            if state.temp!="" && this._TLSerial(raw)==state.temp {
                d := IsObject(data) ? data : GetMacroCMDData(state.temp)
                d.SerialStr := state.serial
                if !(JSON.stringify(d,0)==job.stamps[state.serial])
                    p.writes[state.serial] := d
                raw := GetLangCmd(state.serial,1) SubStr(raw,StrLen(StrSplit(raw,"_",,2)[1])+1)
            }
            ; 提交会立即刷新编号配置文件，先移除同一文件中的临时副本。
            this._TLReleaseTargetCommand(state)
            p.out[pos] := GetCmdSymbol(StrSplit(source,"_",,2)[1]) raw SubStr(source,StrLen(RMTParseErrHandle(source).cmd)+1)
            if p.out[pos]==source && !p.writes.Count
                return
            p.picks.Push(pos)
            message := ""
            this._TLCommit(this._TLLocal(p,&message),this._tlModel.source[job.owner].start)
        } catch as err {
            this._TLFeedback(state.rev,0,2,err is ValueError ? err.Message : GetLang("无法安全转换"),"",job.path)
        } finally this._TLReleaseTargetCommand(state)
    }

    _TLParameter(j,op,id,a,z) {
        if (!j.index.Has(id) || !j.order.Has(id))
            this._TLFail()
        b := j.index[id], i := j.order[id]
        p := this._TLBase(j,op)
        if (op=="downEdge" || op=="upEdge")
            return this._TLHeldEdge(j,b,p,op,a,z)
        if op=="retry" {
            d := j.configs[this._TLSerial(b.raw)]
            if (z>2147483647 || !d.HasOwnProp("SearchInterval") || !IsInteger(d.SearchInterval) || b.retry<0)
                this._TLFail()
            p.out[i] := this._TLConfigChange(p,b,{SearchInterval:z})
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

    ; 将隐藏边界从旧的平铺行映射到编辑后的行。交换只换内容，拆分产生的
    ; 新行跟随原指令。没有来源的插入行优先归入被替换的间隔所在位置。
    _TLWrapCuts(p,&sources) {
        n := p.job.raw.Length, sources := Map(), counts := Map()
        for old,next in p.mapped
            sources[next] := old
        if p.HasOwnProp("rowSources")
            for next,old in p.rowSources
                sources[next] := old
        prev := 0, left := 0
        loop p.out.Length+1 {
            at := A_Index
            if at<=p.out.Length && !sources.Has(at)
                continue
            right := sources.Get(at,n+1)
            loop at-prev-1 {
                slot := left+Floor(A_Index*(right-left)/(at-prev))
                slot := Max(1,Min(n,slot))
                counts[slot] := counts.Get(slot,0)+1
            }
            if at<=p.out.Length
                counts[right] := counts.Get(right,0)+1
            prev := at, left := right
        }
        cuts := Map(0,0)
        loop n
            cuts[A_Index] := cuts[A_Index-1]+counts.Get(A_Index,0)
        return cuts
    }

    ; 展平只用于排布。按原边界由内向外还原，注释、区块编号和备注逐条保留。
    ; 位置表随编辑计划存在，宏配置中不增加任何时间轴字段。
    _TLWrapPlan(p) {
        if !p.job.HasOwnProp("wrap")
            return p
        w := p.job.wrap, q := p.Clone(), q.job := p.job.Clone()
        q.job.nodes := w.roots, q.job.raw := [], q.job.order := Map()
        q.job.DeleteProp("wrap")
        for i,node in w.roots {
            q.job.raw.Push(this._TLNodeCmd(node))
            q.job.order[node.id] := i
        }
        cuts := this._TLWrapCuts(p,&sources)
        q.out := [], q.mapped := Map(), q.picks := [], q.events := []
        for prop in ["rowSources","pasteRuns","lanes"]
            if q.HasOwnProp(prop)
                q.DeleteProp(prop)
        stack := [], body := q.out, first := 1, roots := Map()
        loop p.out.Length+1 {
            pos := A_Index
            while first<=w.edges.Length && cuts[w.edges[first].at]==pos-1 {
                edge := w.edges[first++]
                if edge.kind=="close" {
                    parent := stack.Pop(), open := parent.edge
                    next := GetLangMacro(this._TLJoin(body),2), body := parent.body
                    if next==GetLangMacro(open.original,2)
                        continue
                    serial := open.serial
                    if !q.writes.Has(serial)
                        q.writes[serial] := JSON.parse(JSON.stringify(p.job.configs[serial],0),,false)
                    d := q.writes[serial]
                    if !(d.BodyMacro==open.original || d.BodyMacro==next)
                        this._TLFail()
                    d.BodyMacro := next
                    continue
                }
                body.Push(edge.raw)
                if edge.row
                    q.mapped[edge.row] := body.Length
                if edge.kind=="open" {
                    stack.Push({edge:edge,body:body})
                    body := []
                }
            }
            if pos>p.out.Length
                break
            body.Push(p.out[pos])
            roots[pos] := q.out.Length
            if !stack.Length && sources.Has(pos) {
                old := sources[pos], row := q.job.order.Get(p.job.nodes[old].id,0)
                if row && p.mapped.Get(old,0)==pos
                    q.mapped[row] := q.out.Length
            }
        }
        if stack.Length || first<=w.edges.Length
            this._TLFail()
        for i in p.picks
            if roots.Has(i)
                q.picks.Push(roots[i])
        return q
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
            wrapped := this._TLWrapPlan(part)
            field := c.field, body := GetLangMacro(this._TLJoin(wrapped.out),2)
            oldBody := GetLangMacro(this._TLJoin(wrapped.job.raw),2)
            if body==oldBody && !(c.HasOwnProp("targetItem") && part.writes.Count)
                continue
            if c.HasOwnProp("targetItem") {
                ; 两个操作编号可以指向同一宏。按条目合并，保留调用方式和次数。
                item := c.targetItem
                if !parent.HasOwnProp("targets")
                    parent.targets := Map()
                if parent.targets.Has(item) && !(parent.targets[item].after==body)
                    this._TLFail()
                parent.targets[item] := {table:c.targetTable,before:c.body,after:body}
                continue
            }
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

    _TLInlineBranch(j) {
        return j.HasOwnProp("inline") || (j.parent!="" && this._TLInlineOwner(this._tlScopes[j.parent].source[j.owner]))
    }

    _TLTransfer(from,ids,to,a,keep,seg:=0,collapse:=false) {
        if (from.readOnly || to.readOnly || from.path==to.path || a<0 || !ids)
            this._TLFail()
        ; 原子保留原始文本和同号引用。独立按下、松开需在目标层重新配对。
        atom := from.index.Get(ids,""), latest := 0
        if IsObject(atom) && this._TLTimedPoint(from,atom) {
            if seg<0 || seg>to.segment || a>0x1FFFFFFFFFFFFFFF
                this._TLFail()
            dest := this._TLPlaceAtom(this._TLBase(to,"atomMove"),atom.raw,a,seg)
        } else {
            clip := this._TLClip(from,ids,true,true)
            for part in clip.parts
                latest := Max(latest,part.finish)
            dest := this._TLPlan(to,"stamp","",a,seg,true,clip)
        }
        ; 是否补偿目标分支的增长与源位置的 Shift 收拢分别处理。
        src := this._TLRemove(from,ids,!collapse)
        plans := Map(from.path,src,to.path,dest)
        delta := Max(0,a+latest-to.time)
        note := from.caption " → " to.caption "  +" a " ms" Chr(10) GetLang("影响指令") "  " to.time " → " (to.time+delta) " ms"
        independent := this._TLInlineBranch(to) || (to.parent=="" && this._TLInlineBranch(from))
        if (to.parent!="" && !independent) {
            parent := this._tlScopes[to.parent], owner := parent.source[to.owner]
            note .= "  ×" owner.cycles
            if (delta && !keep)
                note .= "  ⚠ " GetLang("允许延长") " +" delta*owner.cycles " ms"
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
        if !independent
            p.note := note
        p.focus := dest.focus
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
        if from.index.Has(ids) && this._TLWholeBlock(from.index[ids])
            this._TLFail()
        ; 同号循环或搜索的同一临时轨道共用一份正文，两处视图间拖放就是在本层内移动。
        if to!=from && from.HasOwnProp("linkKey") && to.HasOwnProp("linkKey") && from.linkKey==to.linkKey {
            if from.readOnly || to.readOnly || !(this._TLJoin(from.raw)==this._TLJoin(to.raw))
                this._TLFail()
            to := from
        }
        if (from.index.Has(ids) && from.index[ids].HasOwnProp("paths"))
            return this._TLMoveScope(from,from.index[ids],to,a,z,keep)
        if (to.path==from.path) {
            atom := from.index.Get(ids,"")
            if this._TLIsAtom(from,atom) && atom.segment==z
                return this._TLAtomMove(from,ids,a,"",preview)
            return this._TLPlan(from,"move",ids,a,z,keep)
        }
        collapse := !keep
        if (preview || to.parent=="" || this._TLInlineBranch(to))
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
        if (this._TLWholeBlock(b) || to.readOnly || from.readOnly || from.path==to.path && a==b.start || InStr(to.path ".",from.path "." b.pos "b")==1)
            this._TLFail()
        ancestor := to
        while ancestor.parent!="" {
            j := this._tlScopes[ancestor.parent]
            if (this._TLSerial(j.raw[ancestor.owner])==this._TLSerial(b.raw))
                this._TLFail()
            ancestor := j
        }
        dur := b.finish-b.start
        if (keep && (b.HasOwnProp("unsafe") || b.low!=b.high))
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
        ; 临时轨道的局部时长独立于主轴，不补偿父层或其他结果分支。
        independent := this._TLInlineBranch(c)
        extended := !independent && p.HasOwnProp("now") && !p.bounded && p.now>c.time
        if independent
            message := ""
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
