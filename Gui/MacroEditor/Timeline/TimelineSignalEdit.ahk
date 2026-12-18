    ; 交换整个当前层的左右摇杆，扳机和原始同毫秒顺序不变。
    _TLSwapSticks(j) {
        if j.segment || j.control!="" || j.unsafe
            this._TLFail()
        p := this._TLBase(j,"swapSticks")
        for b in j.blocks {
            if b.mark!="axis" || SubStr(b.axis,2)=="T"
                continue
            name := (SubStr(b.axis,1,1)=="L" ? "R" : "L") SubStr(b.axis,2)
            if this._TLSerial(b.raw)
                p.out[b.pos] := this._TLConfigChange(p,b,{KeyName:"JoyAxis" name})
            else
                p.out[b.pos] := StrReplace(b.raw,b.axis ":",name ":",true,,1)
            p.picks.Push(b.pos)
        }
        if !p.picks.Length
            this._TLFail()
        p.note := j.caption " · " GetLang("左右交换") " LX/LY ↔ RX/RY ×" p.picks.Length
        return p
    }

    _TLSetAxis(axis,value) {
        if !RegExMatch(axis,"^(LX|LY|RX|RY|LT|RT)$") || !IsInteger(value) || value>100 || value<(SubStr(axis,2)=="T" ? 0 : -100)
            this._TLFail()
        return GetLang("按键") "_JoyAxis" axis ":" value
    }

    _TLPointRaw(p,b,x,y,add:=false) {
        if !IsInteger(x) || !IsInteger(y) || Max(Abs(x),Abs(y))>2147483647
            this._TLFail()
        if b.mark=="axis" {
            raw := this._TLSetAxis(b.axis,x)
            if add
                return raw
            if b.value==x
                return b.raw
            if this._TLSerial(b.raw)
                return this._TLConfigChange(p,b,{AxisValue:x})
            return RegExReplace(b.raw,":-?\d+",":" x,,1)
        }
        if b.count!=1
            this._TLFail()
        if !add && x==b.dx && y==b.dy
            return b.raw
        if this._TLSerial(b.raw) {
            d := p.job.configs[this._TLSerial(b.raw)]
            changes := d.HasProp("DeltaX") ? {DeltaX:x,DeltaY:y} : d.HasProp("PosVarX") ? {PosVarX:x,PosVarY:y} : {PosX:x,PosY:y}
            return this._TLConfigChange(p,b,changes)
        }
        fields := StrSplit(b.raw,"_")
        fields[2] := x, fields[3] := y
        raw := add ? GetCmdStr(fields[1]) : fields[1]
        for i,value in fields
            if i>1
                raw .= "_" value
        return raw
    }

    ; 输入为完整选中系列，格式为 原节点或+、毫秒、X、Y、模板节点或轴。
    _TLSignalPlan(j,ids,input) {
        if j.segment || j.control!="" || j.unsafe || j.parallel || j.held.Count || MainSoftData.IntervalFloat
            this._TLFail()
        p := this._TLBase(j,"signal"), removed := Map(), used := Map(), events := [], order := ""
        p.out := [], p.mapped := Map(), p.auto := Map()
        low := 0x7FFFFFFFFFFFFFFF, high := 0
        for id in StrSplit(ids,"+") {
            if id==""
                continue
            b := j.index[id]
            if (b.mark!="axis" && b.mark!="motion") || b.count!=1 || InStr(b.raw,"|EH:")
                this._TLFail()
            removed[id] := true
            low := Min(low,b.start), high := Max(high,b.start)
        }
        push(t,seq,raw,src,chosen) {
            events.Push({t:t,raw:raw,src:src,chosen:chosen})
            order .= Format("{:019}{:010}{:09}",t,seq,events.Length) Chr(10)
        }
        px := 0, py := 0, prev := -1
        for line in StrSplit(input,";") {
            if line==""
                continue
            f := StrSplit(line,"~")
            if f.Length!=5 || events.Length>=50000
                this._TLFail()
            id := f[1], t := Integer(f[2]), x := Integer(f[3]), y := Integer(f[4]), tpl := f[5]
            if Max(Abs(x),Abs(y))>2147483647 || t<prev || t<0 || t>0x1FFFFFFFFFFFFFFF
                this._TLFail()
            low := Min(low,t), high := Max(high,t), prev := t
            fresh := id=="*", src := 0
            if fresh && RegExMatch(tpl,"^(LX|LY|RX|RY|LT|RT)$")
                raw := this._TLSetAxis(tpl,x)
            else if fresh && tpl=="screen"
                raw := GetLang("移动") "_" x "_" y "_100_0"
            else {
                if !removed.Has(fresh ? tpl : id) || !fresh && used.Has(id)
                    this._TLFail()
                b := j.index[fresh ? tpl : id]
                if !fresh
                    src := j.order[id], used[id] := true
                if b.mark=="motion" && b.relative {
                    dx := x-px, dy := y-py, px := x, py := y
                } else
                    dx := x, dy := y
                raw := this._TLPointRaw(p,b,dx,dy,fresh)
            }
            push(t,src ? src : j.raw.Length+1,raw,src,true)
        }
        if low>high
            this._TLFail()
        first := 1, last := j.raw.Length, from := 0, stopTime := Max(j.time,high)
        for i,raw in j.raw {
            b := j.source[i]
            if !removed.Has(b.id) {
                t := b.pair && j.order[b.pair]==i ? b.finish : b.start
                u := b.pair ? t : b.finish
                if u<=low && t<low {
                    first := i+1, from := u
                    continue
                }
                if t>high {
                    last := i-1, stopTime := t
                    break
                }
            }
            if (b.kind=="gap" && this._TLPlain(raw)) || removed.Has(b.id) || b.mark=="motion" && b.count==1 || b.mark=="axis"
                || b.kind=="comment" || b.kind=="point" && b.mark!="lock" || b.pair && this._TLCan(j,b)
                continue
            if b.finish<=low && b.start<low
                first := i+1, from := b.finish
            else if b.start>=high {
                last := i-1, stopTime := b.start
                break
            } else if !this._TLCan(j,b) || !b.identity || b.count!=1 || this._TLSerial(raw) || MainSoftData.HoldFloat
                this._TLFail()
        }
        for id in removed
            if j.order[id]<first || j.order[id]>last
                this._TLFail()
        for i,raw in j.raw {
            b := j.source[i]
            if i<first {
                this._TLEmit(p,raw,i)
                continue
            }
            if i>last
                break
            if removed.Has(b.id) || b.kind=="gap"
                continue
            if b.identity && !b.pair && b.finish>b.start {
                push(b.start,i,this._TLKey(p,b,"按下"),i,false)
                push(b.finish,i,this._TLKey(p,b,"松开"),0,false)
            } else
                push(b.pair && j.order[b.pair]==i ? b.finish : b.start,i,raw,i,false)
        }
        now := from
        for line in StrSplit(Trim(Sort(order),Chr(10)),Chr(10)) {
            if line==""
                continue
            e := events[Integer(SubStr(line,-9))]
            if e.t<now || e.t>stopTime
                this._TLFail()
            if e.t>now
                this._TLEmit(p,this._TLWaitText(e.t-now),0,false,true)
            this._TLEmit(p,e.raw,e.src,e.chosen), now := e.t
        }
        if now<stopTime
            this._TLEmit(p,this._TLWaitText(stopTime-now),0,false,true)
        loop j.raw.Length-last {
            i := last+A_Index
            this._TLEmit(p,j.raw[i],i)
        }
        q := this._TLInspect(j,p.out,p.writes)
        if q.time!=Max(j.time,high) || q.segment || q.unsafe
            this._TLFail()
        for b in j.blocks {
            if !b.identity
                continue
            check := q.source[p.mapped[j.order[b.id]]]
            if check.start!=b.start || check.finish!=b.finish || check.identity!=b.identity
                this._TLFail()
        }
        p.now := q.time, p.bounded := false
        p.note := GetLang("选中") " " removed.Count " → " p.picks.Length "  ·  " low "–" high " ms  Δ " (q.time-j.time) " ms"
        return p
    }

    _TLSignalParam(j,id,op,n,z) {
        b := j.index[id], p := this._TLBase(j,op)
        if z<0 || z>2147483647
            this._TLFail()
        if op=="display" && b.mark=="display" {
            if b.field=="FlashDuration" ? z<50 || z>5000 : z<1 || z>600000
                this._TLFail()
            changes := {}, changes.%b.field% := z
        } else if op=="wheel" && b.mark=="wheel" {
            if n<1 || n>1000000
                this._TLFail()
            if b.key!="" {
                if this._TLSerial(b.raw)
                    changes := {Count:n,IntervalTime:z}
                else {
                    fields := StrSplit(b.raw,"_")
                    if fields.Length<3 || fields.Length>6 || CmdEnumKeyAct(fields[3])!="点击"
                        this._TLFail()
                    raw := fields[1] "_" fields[2] "_" fields[3] "_" (fields.Length>3 ? fields[4] : 0) "_" n "_" z
                }
            } else
                changes := {ScrollCount:n,ScrollInterval:z}
        } else
            this._TLFail()
        p.out[b.pos] := IsSet(raw) ? raw : this._TLConfigChange(p,b,changes), p.picks.Push(b.pos)
        p.note := b.label " → " (op=="wheel" ? "×" n "  " : "") z " ms"
        if op=="wheel" {
            delta := (n-1)*z-(b.finish-b.start)
            p.note .= "  Δ " delta " ms"
            p.now := j.time+delta, p.bounded := false
        }
        return p
    }
    _TLAxisAt(j,t,inclusive:=true) {
        values := Map()
        if j.parent!="" && this._tlScopes.Has(j.parent) {
            parent := this._tlScopes[j.parent], owner := parent.source[j.owner]
            values := this._TLAxisAt(parent,owner.start,false)
            if owner.mark=="loop" && owner.cycles>1
                for a,v in j.axisExit
                    if values.Get(a,"?")!=v
                        values[a] := values.Get(a,"?") "/" v
        }
        for b in j.blocks {
            if b.start>t || (!inclusive && b.start==t)
                break
            if b.mark=="axis"
                values[b.axis] := b.value
            if b.HasProp("axisOutputs") && b.finish<=t
                for a,v in b.axisOutputs
                    values[a] := v
        }
        return values
    }

    _TLAxisEndpoint(j,axis,t) {
        for b in j.blocks
            if b.start==t && b.mark=="axis" && b.axis==axis
                return true
        return false
    }
    _TLWheelPaint(j,t,stop,code,ms) {
        if t<0 || stop<t || ms<1 || ms>2147483647 || code<1 || code>4
            this._TLFail()
        d := MMProData(), d.MouseMoveMode := "不移动", d.MouseObject := "滚轮"
        d.ActionType := ["向上滚动","向下滚动","向左滚动","向右滚动"][code]
        d.ScrollCount := 1+(stop-t)//ms, d.ScrollInterval := ms
        if d.ScrollCount>1000000
            this._TLFail()
        x := this._TLSlice(j,{l:t,r:t,chosen:Map()},true)
        if x.span.Length || x.cross.Length
            this._TLFail()
        p := this._TLBase(j,"wheelPaint")
        raw := GetLangCmd(this._TLStage(p,"鼠标",d),1)
        return this._TLSplice(p,x,[raw],(d.ScrollCount-1)*ms,true)
    }

    _TLDragEdit(j,id,op,text) {
        b := j.index[id], p := this._TLBase(j,op), i := b.pos
        if b.mark!="drag" && b.mark!="smooth" && b.mark!="motion"
            this._TLFail()
        if op=="dragTime" {
            if !IsInteger(text) || Abs(text)>2147483647 || MainSoftData.IntervalFloat
                this._TLFail()
            delta := Integer(text)
            if b.HasProp("button") {
                first := j.order[b.button], last := j.order[j.index[b.button].pair]
                loop last-first-1 {
                    mid := j.source[first+A_Index]
                    if mid.mark!="motion" && mid.kind!="gap"
                        this._TLFail()
                }
            } else
                first := last := i
            if first<2 || last>=j.raw.Length
                this._TLFail()
            for pos,change in Map(first-1,delta,last+1,-delta) {
                g := j.source[pos]
                if g.kind!="gap" || !this._TLPlain(g.raw) || g.hold+change<0
                    this._TLFail()
                p.out[pos] := this._TLWaitText(g.hold+change)
            }
        } else {
            d := j.configs[this._TLSerial(b.raw)]
            f := StrSplit(text,"~")
            if f.Length!=5 || !d.HasProp("EndPosVarX") || b.mark!="drag"
                this._TLFail()
            for v in f
                if !IsInteger(v) || Abs(v)>2147483647
                    this._TLFail()
            if f[5]<0 || f[5]>100
                this._TLFail()
            p.out[i] := this._TLConfigChange(p,b,{PosVarX:f[1],PosVarY:f[2],EndPosVarX:f[3],EndPosVarY:f[4],Speed:f[5]})
        }
        p.picks.Push(i), p.note := b.label " → " text
        return p
    }
