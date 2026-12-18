    ; 录制事件均相对本次采集起点。每次改参数都从同一快照计算，避免累积舍入。
    _TLRecordRows(j,includeWaits:=false) {
        rows := []
        for b in j.blocks {
            if !includeWaits && b.kind=="gap" && this._TLPlain(b.raw)
                continue
            rows.Push({b:b,a:b.start,z:b.finish,down:b.raw,up:b.release,src:j.order[b.id],
                tail:b.pair ? j.order[b.pair] : 0,open:b.mark=="open",skip:false})
        }
        return rows
    }

    _TLRecordFit(r,o) {
        rows := this._TLRecordRows(r.source), first := 0x7FFFFFFFFFFFFFFF, endTime := 0
        for i,x in rows {
            if o.edits.Has(i) {
                edit := o.edits[i]
                if edit=="-" {
                    x.skip := true
                    continue
                }
                pair := StrSplit(edit,":")
                x.a := Integer(pair[1]), x.z := Integer(pair[2])
                if x.a<0 || x.z<x.a || x.z>2147483647 || !x.tail && !x.open && x.z!=x.a
                    this._TLFail()
            }
            first := Min(first,x.a), endTime := Max(endTime,x.z)
        }
        if first==0x7FFFFFFFFFFFFFFF
            this._TLFail("未录制到指令")
        base := o.head ? 0 : first
        duration := (o.tail || r.HasOwnProp("activeTail") && r.activeTail ? Max(endTime,r.elapsed) : endTime)-base
        span := r.z-r.a, ratio := 1, limit := duration
        if span>0 && duration>span {
            if o.fit==1 {
                if r.source.segment
                    this._TLFail("无法等比缩放动态指令")
                ratio := span/duration, limit := span
            } else if o.fit==2
                limit := span
        }
        a := o.at + Round(Max(0,span-limit)*o.align/2)
        if a<0 || a>0x1FFFFFFFFFFFFFFF-limit
            this._TLFail()
        axes := Map(), count := 0, warning := ""
        for x in rows {
            if x.skip
                continue
            x.a := a+Round((x.a-base)*ratio), x.z := a+Round((x.z-base)*ratio)
            if x.a>a+limit || x.a==a+limit && x.z>x.a {
                x.skip := true
                continue
            }
            if x.z>a+limit {
                x.z := a+limit
                if !r.loosen
                    x.open := true, x.up := ""
            }
            if x.open
                warning .= " ⚠ " x.b.label " " GetLang("未松开")
            if x.b.mark=="axis" {
                if !axes.Has(x.b.axis) || axes[x.b.axis].a<=x.a
                    axes[x.b.axis] := x
            }
            count++
        }
        if !count
            this._TLFail("未录制到指令")
        for axis,x in axes {
            if x.b.value==0
                continue
            if r.loosen && limit<duration && o.fit==2 {
                raw := this._TLSetAxis(axis,0)
                rows.Push({b:x.b,a:a+limit,z:a+limit,down:raw,up:"",src:r.source.raw.Length+rows.Length+1,tail:0,open:false,skip:false})
            } else
                warning .= " ⚠ " axis " ≠ 0"
        }
        return {rows:rows,a:a,z:a+limit,length:limit,warning:warning,count:count}
    }

    _TLRecordKey(x) {
        return x.b.mark=="axis" ? "@" x.b.axis : x.b.identity
    }

    _TLRecordMerge(r,o,f) {
        j := r.job, p := this._TLBase(j,"record"), originals := this._TLRecordRows(j,true)
        insert := o.mode==1, replace := o.mode==2, start := o.at, stop := Max(o.at+r.z-r.a,f.z)
        if r.source.segment && (j.time>f.a || o.fit==1)
            this._TLFail("无法等比缩放动态指令")
        if replace && r.z<=r.a || j.readOnly || j.parallel || MainSoftData.IntervalFloat || MainSoftData.PreIntervalFloat
            this._TLFail()
        p.keep := !insert, p.now := insert ? Max(j.time,f.a)+f.length : Max(j.time,stop)
        p.bounded := false, p.out := [], p.auto := Map(), p.mapped := Map()
        if j.segment || j.low!=j.high || r.target=="end" && f.a==j.time && !replace {
            if r.target!="end" || replace || f.a<j.time || j.held.Count
                this._TLFail("无法等比缩放动态指令")
            for i,raw in j.raw
                this._TLEmit(p,raw,i)
            originals := [], origin := j.time
        } else
            origin := 0
        byKey := Map(), conflicts := 0, reduced := 0
        for x in originals {
            b := x.b, key := this._TLRecordKey(x)
            ; 不接触目标区间的固定等待保留原节点、断点及手工拆分。
            if b.kind=="gap" && this._TLPlain(b.raw) && x.z>f.a && (x.a<f.z || x.a==f.a) {
                x.skip := true
                continue
            }
            if replace && !InStr(b.raw,"|EH:") && !b.HasOwnProp("paths") && x.a>=start && x.a<stop && x.z<=stop && (b.identity && !x.open && this._TLCan(j,b) || b.mark=="motion" || b.mark=="wheel" || b.mark=="axis") {
                x.skip := true
                continue
            }
            if insert {
                if x.a>=f.a
                    x.a += f.length, x.z += f.length
                else if x.z>f.a
                    x.z += f.length
            }
            if key!="" {
                if !byKey.Has(key)
                    byKey[key] := []
                byKey[key].Push(x)
            }
        }
        for y in f.rows {
            key := this._TLRecordKey(y)
            if y.skip || !byKey.Has(key)
                continue
            for x in byKey[key] {
                if x.skip
                    continue
                axis := y.b.mark=="axis"
                if axis ? x.a!=y.a : (x.z<=y.a && !x.open || y.z<=x.a && !y.open) && x.a!=y.a
                    continue
                conflicts++
                if o.conflict==0
                    throw ValueError(GetLang("同键时间冲突") " " y.b.label)
                if o.conflict==1 {
                    y.skip := true
                    break
                }
                if axis {
                    if o.conflict!=2
                        this._TLFail("同键时间冲突")
                    x.skip := true
                    continue
                }
                if !this._TLCan(j,x.b) || x.b.count!=1 || x.open || y.open || MainSoftData.HoldFloat
                    this._TLFail("同键时间冲突")
                if o.conflict==2
                    x.skip := true
                else if o.conflict==3 {
                    y.a := Min(x.a,y.a), y.z := Max(x.z,y.z), x.skip := true, reduced++
                } else {
                    if x.a>=y.a || x.z<=y.z
                        this._TLFail("同键时间冲突")
                    second := x.Clone(), second.a := y.z, second.src := 0, second.tail := 0
                    x.z := y.a, x.tail := 0, x.split := true, second.split := true
                    originals.Push(second)
                }
            }
        }
        p.summary := GetLang("同键时间冲突") " " conflicts "  ·  " GetLang("按下") " −" reduced
        this._TLRecordEmit(p,originals,f,origin,r)
        f.summary := p.summary
        return p
    }

    ; 原事件保留同毫秒顺序。只在录制覆盖范围内拆可等价表达的普通点击。
    _TLRecordEmit(p,originals,f,origin,r) {
        events := [], order := "", j := p.job, added := 0
        push(t,seq,raw,src,fresh,cost:=0) {
            events.Push({t:t,raw:raw,src:src,fresh:fresh,cost:cost})
            order .= Format("{:019}{:010}{:09}",t,seq,events.Length) Chr(10)
        }
        for list in [originals,f.rows] {
            fresh := list==f.rows
            for x in list {
                if x.skip
                    continue
                b := x.b, down := x.down, up := x.up, cost := 0
                if fresh {
                    added++
                    ; 内联点击自带等待。叠加时拆成两个端点，避免重复累计点击时长。
                    if up=="" && b.identity && !b.pair && b.hold>0 {
                        if b.count!=1 || MainSoftData.HoldFloat || this._TLSerial(down) || !this._TLCan(r.source,b)
                            this._TLFail()
                        down := this._TLKey(p,b,"按下"), up := x.open ? "" : this._TLKey(p,b,"松开")
                    }
                } else if up=="" && !x.open {
                    cost := b.finish-b.start
                    if x.HasOwnProp("split") || x.z-x.a!=cost || (cost && x.z>f.a && x.a<f.z && b.identity && this._TLCan(j,b) && b.count==1 && !this._TLSerial(down) && !MainSoftData.HoldFloat) {
                        if !b.identity || !this._TLCan(j,b) || b.count!=1 || MainSoftData.HoldFloat || this._TLSerial(down)
                            this._TLFail()
                        down := this._TLKey(p,b,"按下"), up := this._TLKey(p,b,"松开"), cost := 0
                    }
                }
                seq := (fresh ? 300000000 : 100000000)+x.src
                if !fresh && (!x.src || x.a>=f.z && (f.z>f.a || r.target!="end"))
                    seq += 400000000
                push(x.a,seq,down,fresh ? 0 : x.src,fresh,cost)
                if up!="" {
                    seqUp := x.tail ? (fresh ? 300000000 : 100000000)+x.tail : seq
                    if x.z==x.a
                        seqUp := Max(seq,seqUp)
                    push(x.z,seqUp,up,fresh ? 0 : x.tail,fresh)
                }
            }
        }
        if !added
            this._TLFail("未录制到指令")
        now := origin, waits := 0
        for line in StrSplit(Trim(Sort(order),Chr(10)),Chr(10)) {
            if line==""
                continue
            e := events[Integer(SubStr(line,-9))]
            if e.t<now
                this._TLFail()
            if e.t>now
                this._TLEmit(p,this._TLWaitText(e.t-now),0,false,true), waits++
            if e.fresh && r.writes.Has(e.raw)
                p.writes[e.raw] := r.writes[e.raw]
            this._TLEmit(p,e.raw,e.src,e.fresh)
            now := e.t+e.cost
        }
        if now<p.now
            this._TLEmit(p,this._TLWaitText(p.now-now),0,false,true), waits++
        q := this._TLInspect(j,p.out,p.writes)
        if q.time!=p.now
            this._TLFail()
        for b in q.blocks
            if b.mark=="repeat" || b.mark=="up"
                this._TLFail("同键时间冲突")
        for x in originals {
            if x.skip || !x.src || !x.b.identity || x.open
                continue
            check := q.source[p.mapped[x.src]]
            if check.start!=x.a || check.finish!=x.z || check.identity!=x.b.identity
                this._TLFail()
        }
        if r.locks!=""
            this._TLLockCheck(p,r.locks)
        f.count := added
        p.summary .= "  ·  " GetLang("间隔") " ×" waits "  ·  Δ " (p.now-j.time) " ms"
    }

    _TLRecordLabels() {
        labels := [GetLang("录制"), GetLang("录制当前宏"), GetLang("录制到游标"), GetLang("录制到选区"),
            GetLang("录制到末尾"), GetLang("录制选项"), GetLang("录制合并预览"), GetLang("叠加"),
            GetLang("插入"), GetLang("替换"), GetLang("左"), GetLang("居中"),
            GetLang("右"), GetLang("扩展范围"), GetLang("适应选区"), GetLang("截取"),
            GetLang("同键时间冲突"), GetLang("保留原有"), GetLang("使用新录制"), GetLang("合并按下"),
            GetLang("拆分长按"), GetLang("保留首次等待"), GetLang("保留末尾等待"), GetLang("重新录制"),
            GetLang("仅复制"), GetLang("应用"), GetLang("取消"), GetLang("开始时间"),
            GetLang("时长"), GetLang("删除"), GetLang("恢复默认"), GetLang("原宏"),
            GetLang("新录制"), GetLang("采集时间"), GetLang("每轮都会执行"), GetLang("无法等比缩放动态指令"),
            GetLang("无法安全转换"), GetLang("未松开"), GetLang("调整后"), GetLang("调整"),
            GetLang("录制位置已变更"), GetLang("首个动作对齐起点"), GetLang("自动松开"), GetLang("选区"),
            GetLang("复制原始录制"), GetLang("物理初始按住"), GetLang("保留原有按键时间"), GetLang("推后后续和跨点松开"),
            GetLang("只替换完整包含项")]
        text := ""
        for label in labels
            text .= (text=="" ? "" : "|") this._TimelineField(label)
        return text "|" Chr(RmtFormLabel.GlyphFor("开始时间")) "|" Chr(RmtFormLabel.GlyphFor("时长"))
    }

    _TLRecordStart(rev,target,a,z,locks) {
        if !this._TLCurrent(rev) || this._tlBusy || this._undoBatch || this.CurrentItemID || this.DebugItemID
            return
        if IsObject(this._tlRun) || IsObject(this._tlRecording) || UIControls.ToolCheckRecord.Value || IsObject(TimelineCapture())
            return
        if target=="settings"
            return ToolRecordSettingGui.ShowGui()
        if target=="current"
            return this._OnClickRecordBtn()
        j := this._tlModel
        if j.readOnly || a<0 || z<a || target=="range" && z==a
            this._TLFail()
        caption := j.caption
        c := j
        while c.path!="r" {
            parent := this._tlScopes[c.parent], owner := parent.source[c.owner]
            if owner.cycles>1 || owner.mark=="loop"
                caption .= "  ·  " GetLang("每轮都会执行") " ×" owner.cycles
            c := parent
        }
        if j.path!="r" && !RmtDialog.Confirm(caption "  +" a " ms",GetLang("录制"),this.Hwnd())
            return
        if !this._TLCurrent(rev) || UIControls.ToolCheckRecord.Value
            return
        static sequence := 0
        r := {editor:this,id:++sequence,rev:rev,job:j,target:target,a:a,z:z,caption:caption,locks:locks,
            writes:Map(),axes:Map(),loosen:MainSoftData.RecordAutoLoosen,initial:0,started:0,stop:0}
        this._tlRecording := r, MainSoftData.TimelineCapture := r
        MainSoftData.MacroEditGui := this, UIControls.RecordToggle := this.RecordMacroCon
        try {
            this.ui.Update("MacroTimeline","TL_REC_LOCK","1")
            OnToolRecordMacro(true)
        } catch as err {
            TimelineCancelCapture()
            UIControls.ToolCheckRecord.Value := false
            this.RecordMacroCon.Value := false
            SyncRecordButtons(false)
            throw err
        }
    }

    _TLRecordRelease(r) {
        if this._tlRecording!=r
            return
        this._tlRecording := ""
        if !this._closed && IsObject(this.ui)
            try this.ui.Update("MacroTimeline","TL_REC_LOCK","0")
        if !this._closed
            try this._SyncUndoBtns()
    }

    _TLRecordClose() {
        if !this.HasOwnProp("_tlRecording") || !IsObject(this._tlRecording)
            return
        if TimelineCapture()==this._tlRecording {
            global RI_isActive, RI_eventQueue
            RI_isActive := false, RI_eventQueue := []
            HideRecordCountdown()
            HideRecordBorder()
            UIControls.ToolCheckRecord.Value := false
            this.RecordMacroCon.Value := false
            SyncRecordButtons(false)
            TimelineCancelCapture()
        } else
            this._TLRecordRelease(this._tlRecording)
    }

    _TLRecordFinish(r,raw) {
        if this._tlRecording!=r || this._closed
            return
        this.RecordMacroCon.Value := false
        r.raw := raw, rows := []
        if raw!="" {
            r.source := this._TLInspect(r.job,SplitMacro(raw),r.writes)
            rows := this._TLRecordRows(r.source)
        }
        if !rows.Length {
            this._TLRecordRelease(r)
            return RmtDialog.Info(GetLang("未录制到指令"),GetLang("录制完成"),this.Hwnd())
        }
        packet := r.id "|" r.a "|" r.z "|" this._TimelineField(r.caption) "|" r.elapsed "|" r.loosen "|" r.initial
        for i,x in rows
            packet .= Chr(10) i "|" x.a "|" x.z "|" this._TimelineField(x.b.label) "|" (x.tail || x.open ? 1 : 0)
        this.ui.Update("MacroTimeline","TL_REC_OPEN",packet)
    }

    _TLRecordOptions(text) {
        v := StrSplit(text,"~")
        o := {mode:Integer(v[1]),at:Integer(v[2]),align:Integer(v[3]),fit:Integer(v[4]),conflict:Integer(v[5]),
            head:Integer(v[6]),tail:Integer(v[7]),edits:Map()}
        if o.at<0 || o.at>0xFFFFFFFFFFFF || o.mode<0 || o.mode>2 || o.align<0 || o.align>2 || o.fit<0 || o.fit>2 || o.conflict<0 || o.conflict>4
            this._TLFail()
        for line in StrSplit(v[8],";") {
            item := StrSplit(line,"=")
            if item.Length==2
                o.edits[Integer(item[1])] := item[2]
        }
        return o
    }

    _TLRecordRequest(parts) {
        action := parts[3], token := parts[2]
        if action=="begin" {
            try this._TLRecordStart(token,parts[4],Integer(parts[5]),Integer(parts[6]),parts[7])
            catch as err
                this._TLFeedback(token,0,2,err is ValueError ? err.Message : GetLang("无法安全转换"))
            return
        }
        r := this._tlRecording
        if !IsObject(r) || r.id!=token || !r.HasOwnProp("raw") || this._closed
            return
        if this._tlBusy
            return SetTimer(ObjBindMethod(this,"_TLRecordRequest",parts),-30)
        if action=="cancel"
            return this._TLRecordRelease(r)
        this._tlBusy := true
        try {
            if action=="copy" {
                saved := []
                try {
                    this._TLStoreConfigs(r,saved)
                    this._TLWriteClip({text:StrReplace(r.raw,",",Chr(10))})
                    for entry in saved
                        RegisterCommandSerial(entry.key)
                } catch as err {
                    this._TLUndoConfigs(saved)
                    throw err
                }
                return this._TLRecordRelease(r)
            }
            if !this._TLCurrent(r.rev) || this._tlModel!=r.job || MainSoftData.MacroEditGui!=this || this.DebugItemID || this.CurrentItemID || UIControls.ToolCheckRecord.Value
                this._TLFail("录制位置已变更")
            if action=="again" {
                this._TLRecordRelease(r)
                SetTimer(ObjBindMethod(this,"_TLRecordStart",r.rev,r.target,r.a,r.z,r.locks),-50)
                return
            }
            o := this._TLRecordOptions(parts[5])
            f := this._TLRecordFit(r,o)
            p := this._TLRecordMerge(r,o,f)
            message := ""
            if r.job.path!="r"
                p := this._TLLocal(p,&message)
            if action=="apply" {
                if !this._TLCurrent(r.rev) || this._tlRecording!=r || MainSoftData.MacroEditGui!=this || UIControls.ToolCheckRecord.Value
                    this._TLFail("录制位置已变更")
                if !r.HasOwnProp("approved") || r.approved!=parts[5] || this._TLJoin(p.out)!=r.body
                    this._TLFail("录制位置已变更")
                this._TLCommit(p,f.a)
                return this._TLRecordRelease(r)
            }
            r.approved := parts[5], r.body := this._TLJoin(p.out)
            summary := f.a "–" f.z " ms  ·  " f.length " ms  ·  +" f.count "  ·  " f.summary f.warning message
            this._TLRecordReply(r,parts[4],true,summary,f)
        } catch as err {
            if !(err is ValueError)
                try RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
            r.approved := ""
            this._TLRecordReply(r,parts[4],false,err is ValueError ? err.Message : GetLang("无法安全转换"),IsSet(f) ? f : 0)
        } finally this._tlBusy := false
    }

    _TLRecordReply(r,seq,ok,msg,f) {
        packet := r.id "|" seq "|" ok "|" this._TimelineField(msg)
        if IsObject(f)
            for i,x in f.rows
                if !x.skip
                    packet .= Chr(10) i "|" x.a "|" x.z "|" this._TimelineField(x.b.label)
        this.ui.Update("MacroTimeline","TL_REC_PLAN",packet)
    }
