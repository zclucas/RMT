    _TLSetAxis(axis,value) {
        if !RegExMatch(axis,"^(LX|LY|RX|RY|LT|RT)$") || !IsInteger(value) || value>100 || value<(SubStr(axis,2)=="T" ? 0 : -100)
            this._TLFail()
        return GetLang("按键") "_JoyAxis" axis ":" value
    }

    _TLAxisOverlay(j,ids,points) {
        if j.segment || j.control!="" || this._TLHardUnsafe(j) || j.parallel || j.held.Count
            this._TLFail()
        p := this._TLBase(j,"axisOverlay"), removed := Map(), events := [], order := ""
        p.out := [], p.mapped := Map(), p.auto := Map()
        low := 0x7FFFFFFFFFFFFFFF, high := 0
        for id in ids {
            b := j.index[id]
            if b.mark!="axis" || b.count!=1 || InStr(b.raw,"|EH:")
                this._TLFail()
            removed[id] := true
            low := Min(low,b.start), high := Max(high,b.start)
        }
        push(t,seq,raw,src,chosen) {
            events.Push({t:t,raw:raw,src:src,chosen:chosen})
            order .= Format("{:019}{:010}{:09}",t,seq,events.Length) Chr(10)
        }
        if points.Length>50000
            this._TLFail()
        for point in points {
            t := point.time
            if t<0 || t>0x1FFFFFFFFFFFFFFF
                this._TLFail()
            low := Min(low,t), high := Max(high,t)
            push(t,j.raw.Length+1,this._TLSetAxis(point.axis,point.value),0,true)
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
            if (b.kind=="gap" && this._TLPlain(raw)) || removed.Has(b.id) || b.kind=="motion" && b.count==1 || b.mark=="axis"
                || b.kind=="point" || b.pair && this._TLCan(j,b)
                continue
            if b.finish<=low && b.start<low
                first := i+1, from := b.finish
            else if b.start>=high {
                last := i-1, stopTime := b.start
                break
            } else if !this._TLCan(j,b) || !b.identity || b.count!=1 || this._TLSerial(raw)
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

    ; 手柄只修改原编号等待的时间字段，不吸收邻接间隔，也不把等待改写为间隔。
    _TLResizeWait(j,op,id,ms) {
        if !j.index.Has(id) || !j.order.Has(id)
            this._TLFail()
        b := j.index[id], serial := this._TLSerial(b.raw)
        if b.kind!="wait" || (b.mark!="fixedWait" && b.mark!="randomWait")
            || b.HasOwnProp("dead") || InStr(b.raw,"|EH:") || !j.configs.Has(serial)
            this._TLFail()
        cfg := j.configs[serial].TimeConfig, field := "Param1", value := String(ms)
        if op=="waitSize" && b.mark=="fixedWait" {
            if b.wholeSeconds {
                if ms<1000 || Mod(ms,1000)
                    this._TLFail()
                s := ms//1000
                value := InStr(cfg.Param1,":") ? Format("{:02}:{:02}:{:02}",s//3600,Mod(s//60,60),Mod(s,60)) : String(s)
            } else if ms>4294967295
                this._TLFail()
        } else if b.mark=="randomWait" && ms<=4294967295 {
            if op=="waitHigh" && ms>b.low
                field := "RandomMaxMs"
            else if op!="waitLow" || ms>=b.high
                this._TLFail()
        } else
            this._TLFail()
        p := this._TLBase(j,op)
        this._TLConfigChange(p,b,{})
        p.writes[serial].TimeConfig.%field% := value
        p.picks.Push(j.order[id])
        p.focus := b.Clone()
        if op!="waitLow"
            p.focus.finish := b.start+ms, p.focus.hold := ms
        if b.mark=="randomWait" {
            if op=="waitLow"
                p.focus.low := ms
            else
                p.focus.high := ms
        }
        return p
    }

    _TLAxisAt(j,t,inclusive:=true) {
        values := Map()
        if j.parent!="" && this._tlScopes.Has(j.parent) {
            parent := this._tlScopes[j.parent], owner := parent.source[j.owner]
            values := this._TLAxisAt(parent,owner.start,false)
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
