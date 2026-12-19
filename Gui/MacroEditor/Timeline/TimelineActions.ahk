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
        if b.kind!="gap" && b.mark=="" && this._TLCan(job,b)
            return this._TLPlan(job,op=="cut" ? "delete" : op,id,0,0,keep)

        positions := Map(job.order[id],true)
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

    _TLAsk(label,value) {
        unit := label=="时间比例" ? " (%)" : label=="执行速度" ? " (×)" : label=="循环周期" ? " (ms)" : ""
        answer := RmtDialog.Input(GetLang(label) unit,GetLang("时间轴"),value,this.Hwnd())
        return answer.Result=="OK" ? Trim(answer.Value) : ""
    }

    _TLRangeAction(j,ids,a,z,keep,input,cursor,&clip) {
        args := StrSplit(input,"~"), op := args[1]
        if (op=="overlay" || op=="insert" || op=="repeat" || op=="replace" || op=="fit") {
            n := 1, pause := 0, text := A_Clipboard
            if op=="repeat" {
                n := this._TLAsk("次数",2)
                if n==""
                    return
                pause := this._TLAsk("间隔",0)
                if pause==""
                    return
                if !IsInteger(n) || !IsInteger(pause) || pause>2147483647
                    this._TLFail()
            }
            return this._TLPaste(j,text,op,(op=="replace" || op=="fit") ? a : cursor,z,keep,n,pause)
        }
        s := this._TLBounds(j,ids,a,z)
        if ids==""
            this._TLCoverAtomGaps(j,s)
        if op=="clone" || op=="clip" || op=="whole" || op=="expand" || op=="shared" || op=="cut" {
            lanes := Map()
            if args.Length>1
                for token in StrSplit(args[2],";") {
                    pair := StrSplit(token,"=")
                    if pair.Length==2 && IsInteger(pair[2])
                        lanes[pair[1]] := Integer(pair[2])
                }
            text := this._TLCopy(j,s,op=="cut" ? "whole" : op,op=="shared",lanes)
            if op=="clone"
                return this._TLPaste(j,text,"overlay",s.r,0,true)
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
                x := this._TLSlice(j,s)
                if x.warning!="" || x.body.Length!=1
                    this._TLFail()
                return this._TLSplice(this._TLBase(j,"cut"),x,[],0,keep)
            }
            return this._TLPlan(j,"delete",ids,0,0,keep)
        }
        if op=="loop" || op=="if" || op=="pro" || op=="block" || op=="extract" {
            x := this._TLRegion(j,s)
            if !IsObject(x)
                return
            if op=="extract"
                return this._TLExtract(j,x)
            cmd := Map("loop","循环","if","如果","pro","如果Pro","block","区块注释")[op], slot := 1
            if op=="if" || op=="pro" {
                choices := op=="if" ? [GetLang("真"),GetLang("假")] : [GetLang("条件") " 1",GetLang("条件") " 2",GetLang("默认")]
                slot := RmtDialog.Choose(GetLang("分支"),GetLang(cmd),choices)
                if !slot
                    return
                if slot==3
                    slot := 0
            }
            d := this._TLWrapDraft(cmd,x,keep,slot)
            if op=="loop" && x.r>x.l {
                period := this._TLAsk("循环周期",x.r-x.l)
                if period==""
                    return
                if IsInteger(period) && period<x.r-x.l && !RmtDialog.Confirm(GetLang("时间比例") " " Round(100*period/(x.r-x.l),2) "%",GetLang("循环周期"))
                    return
                d.LoopBody := this._TLPeriod(j,d.LoopBody,period,x.r-x.l)
            }
            if op=="block" {
                d.Title := this._TLAsk("标题",d.Title)
                if d.Title==""
                    return
                return this._TLWrap(j,x,cmd,d,keep,d.Title)
            }
            form := op=="loop" ? LoopGui() : op=="if" ? CompareGui() : CompareProGui()
            form.TimelineDraft := d, form.OwnerHwnd := this.Hwnd(), form.WindowBindingContext := this.WindowBindingContext
            form.ParentTile := (x.r-x.l) " ms · " GetLang("后置等待") " " x.available " ms · "
            form.SureBtnAction := ObjBindMethod(this,"_TLApplyDraft",j,x,cmd,d,keep,cursor)
            form.ShowGui(d.SerialStr)
            return
        }
        gap := InStr(op,".")
        if gap
            all := SubStr(op,1,gap-1)=="all", op := SubStr(op,gap+1)
        value := 0, high := 0
        if args.Length>1
            value := args[2]
        else if !InStr("|left|right|center|reverse|spread|average|min|max|zero|","|" op "|") {
            value := this._TLAsk(op=="speed" ? "执行速度" : op=="ratio" || op=="percent" ? "时间比例" :
                op=="runtime" || op=="roll" || op=="width" ? "最小值" : "时长(ms)",
                op=="total" ? s.r-s.l : op=="speed" ? 1 : op=="chain" || op=="shift" || op=="delta" ? 0 : 100)
            if value==""
                return
            if op=="runtime" || op=="roll" {
                high := this._TLAsk("最大值",value)
                if high==""
                    return
            }
        }
        if gap {
            loop {
                p := this._TLGaps(j,s,op=="zero" ? "gap" : op,value,keep,all,high)
                if op!="roll"
                    return p
                choice := RmtDialog.Choose(p.note,GetLang("随机"),[GetLang("确定"),GetLang("重新生成"),GetLang("取消")])
                if choice==1
                    return p
                if choice!=2
                    return
            }
        }
        return this._TLBatch(j,s,op,value,keep)
    }

    _TLApplyDraft(j,x,cmd,d,keep,cursor,result) {
        try {
            if (!this._TLCurrent(j.rev) || this._tlBusy || this._undoBatch || this.DebugItemID || this.CurrentItemID || this.RecordMacroCon.Value)
                this._TLFail()
            fields := StrSplit(result,"_",,2)
            p := this._TLWrap(j,x,cmd,d,keep,fields.Length==2 ? fields[2] : "")
            message := p.note
            if j.path!="r"
                p := this._TLLocal(p,&message)
            if !RmtDialog.Confirm(message,GetLang("时间轴"))
                return false
            if !this._TLCurrent(j.rev) || this.RecordMacroCon.Value || this.DebugItemID || this.CurrentItemID
                this._TLFail()
            this._tlBusy := true
            try this._TLCommit(p,cursor)
            finally this._tlBusy := false
            return true
        } catch as err {
            RmtDialog.Info(err is ValueError ? err.Message : GetLang("无法安全转换"))
            return false
        }
    }

    _TLExtract(j,x) {
        if !this.HasOwnProp("_tlOwner") || !IsObject(this._tlOwner) || x.span.Length || !x.body.Length
            this._TLFail()
        for e in x.body {
            if e.ms
                continue
            b := j.source[e.src]
            if (!this._TLCan(j,b) || this._TLSerial(e.raw) || InStr(e.raw,"{") || b.target!="" || b.mark!="")
                this._TLFail()
        }
        owner := this._tlOwner, table := GetItemTableGlobal(owner.ID)
        if !table || !table.GetFold(owner.FoldID) || GetFoldKind(table.GetFold(owner.FoldID),table)!="Trigger"
            this._TLFail()
        name := this._TLAsk("宏名称",GetLang("选区") " " x.l "–" x.r)
        if name==""
            return
        item := MacroItem(), item.Remark := name, item.FoldID := owner.FoldID
        item.Mode := owner.Mode, item.BindWindow := owner.BindWindow
        item.ID := NewMacroPath(table,item.FoldID,false), item.Macro := GetLangMacro(this._TLBody(x),2)
        d := SubMacroData(), d.MacroSerial := item.ID, d.Index := table.Items.Length+1
        p := this._TLBase(j,"extract"), raw := GetLangCmd(this._TLStage(p,"宏操作",d),1)
        this._TLSplice(p,x,[CorrectRemark(raw,name)],x.r-x.l,true)
        p.extract := {table:table,item:item,index:d.Index}
        p.note .= Chr(10) GetLang("调用") " " item.ID " " name Chr(10) item.Macro
        return p
    }
