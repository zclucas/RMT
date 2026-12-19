    ; 临时候选只在自己的作用域解析，不能污染当前拖放路径或分支选择。
    _TLInspect(j,raw,writes:=0) {
        scopes := this._tlScopes, stack := this._tlStack, visits := this._tlVisits, views := this._tlViews
        try {
            this._tlScopes := Map(), this._tlStack := Map(), this._tlVisits := 0, this._tlViews := Map()
            cfg := j.configs.Clone(), nodes := []
            if IsObject(writes)
                for key,d in writes
                    cfg[key] := d
            for i,s in raw
                nodes.Push({id:"t" i,text:s,children:[]})
            temp := this._TLScope("r",nodes,cfg,"")
            for node in nodes
                this._TLReadNode(temp,node)
            this._TLFinish(temp)
            return temp
        } finally {
            this._tlScopes := scopes, this._tlStack := stack, this._tlVisits := visits, this._tlViews := views
        }
    }

    _TLBounds(j,ids,l,r) {
        chosen := Map()
        if ids!="" {
            l := 0x7FFFFFFFFFFFFFFF, r := 0
            for id in StrSplit(ids,"+") {
                if !j.index.Has(id)
                    this._TLFail()
                b := j.index[id], chosen[id] := true
                l := Min(l,b.start), r := Max(r,b.finish)
            }
        }
        if (l<0 || r<l || r>0x1FFFFFFFFFFFFFFF)
            this._TLFail()
        return {l:l,r:r,chosen:chosen}
    }

    _TLWaitText(ms) => GetLang("间隔") "_" ms

    ; 只切普通等待。跨越选区的配对留在原层，单端落入交由调用者决定。
    _TLSlice(j,s,empty:=false) {
        l := s.l, r := s.r
        if (j.segment || j.held.Count || j.incoming.Count || j.forward.Count || j.control!="" || j.parallel)
            this._TLFail()
        x := {l:l,r:r,job:j,pre:[],body:[],post:[],warning:"",cross:[],span:[],available:0}
        for i,raw in j.raw {
            b := j.source[i], t := b.start, u := b.finish
            if b.HasOwnProp("dead") || b.mark=="repeat"
                this._TLFail()
            ; 只切普通固定等待。变量间隔是整段原子，不能按选区切开。
            if (b.kind=="gap" && this._TLPlain(raw) && b.mark=="" && u>t) {
                for range in [[x.pre,t,Min(l,u)],[x.body,Max(t,l),Min(u,r)],[x.post,Max(t,r),u]] {
                    ms := range[3]-range[2]
                    if ms>0
                        range[1].Push({raw:this._TLWaitText(ms),src:i,ms:ms})
                }
                continue
            }
            picked := s.chosen.Has(b.id)
            if (b.pair && t<l && u>r) {
                dest := i==j.order[b.id] ? x.pre : x.post
                if i==j.order[b.id]
                    x.span.Push(b)
            } else if (u<l || (u==l && t<l && !picked))
                dest := x.pre
            else if (empty && t>=l || t>r || (t==r && !picked && (u>r || !s.chosen.Count)))
                dest := x.post
            else if (t<l || u>r) {
                if i==j.order[b.id]
                    x.cross.Push(b)
                continue
            } else {
                dest := x.body
                if (i==j.order[b.id] && s.chosen.Count && !picked && b.kind!="gap")
                    x.warning .= Chr(10) t " ms  " b.label
            }
            dest.Push({raw:raw,src:i,ms:0})
        }
        if l>j.time
            x.pre.Push({raw:this._TLWaitText(l-j.time),src:0,ms:l-j.time})
        if r>Max(j.time,l)
            x.body.Push({raw:this._TLWaitText(r-Max(j.time,l)),src:0,ms:r-Max(j.time,l)})
        for e in x.post {
            if !e.ms
                break
            x.available += e.ms
        }
        return x
    }

    _TLBody(x) {
        raw := []
        for e in x.body
            raw.Push(e.raw)
        return this._TLJoin(raw)
    }

    _TLRegion(j,s) {
        this._TLCoverAtomGaps(j,s)
        loop {
            x := this._TLSlice(j,s)
            if !x.cross.Length
                break
            b := x.cross[1]
            answer := RmtDialog.Choose(b.label "  " b.start "–" b.finish " ms",GetLang("选区"),
                [GetLang("扩至完整"),GetLang("缩小选区"),GetLang("取消")])
            if answer==1
                s.l := Min(s.l,b.start), s.r := Max(s.r,b.finish)
            else if answer==2 {
                if b.start<s.l
                    s.l := b.finish
                else
                    s.r := b.start
                if s.l>=s.r
                    return 0
            } else
                return 0
        }
        if x.warning!="" && !RmtDialog.Confirm(GetLang("一并加入未选指令？") x.warning,GetLang("选区"))
            return 0
        return x
    }

    _TLSplice(p,x,items,duration,keep) {
        if x.cross.Length
            this._TLFail()
        p.out := [], p.auto := Map(), p.mapped := Map(), p.keep := keep
        delta := duration-(x.r-x.l), consume := keep ? Max(0,delta) : 0
        shift := keep ? Max(0,delta-x.available) : delta
        if (shift && x.span.Length)
            this._TLFail()
        for e in x.pre
            this._TLEmit(p,e.raw,e.src)
        for raw in items
            this._TLEmit(p,raw,0,true)
        if (keep && delta<0)
            this._TLEmit(p,this._TLWaitText(-delta),0,false,true)
        for e in x.post {
            if consume && e.ms {
                used := Min(consume,e.ms), consume -= used
                if (used<e.ms)
                    this._TLEmit(p,this._TLWaitText(e.ms-used),e.src)
                continue
            }
            consume := 0
            this._TLEmit(p,e.raw,e.src)
            if shift {
                p.affected++
                if p.affected<=5
                    p.impacts .= Chr(10) e.raw
            }
        }
        p.now := Max(p.job.time,x.r)+shift, p.bounded := false
        p.note := GetLang("选区") " " x.l "–" x.r " ms → " duration " ms  Δ " delta " ms"
            . Chr(10) GetLang("后置等待") " " x.available " ms  ·  " GetLang("影响指令") " " p.affected "  Δ " shift " ms" p.impacts
        return p
    }

    _TLPeriod(j,body,period,original) {
        if !IsInteger(period) || period<1 || period>2147483647
            this._TLFail()
        if period==original
            return body
        if period>original
            return body ",间隔_" (period-original)
        temp := this._TLInspect(j,SplitMacro(GetLangMacro(body,1)))
        if temp.low!=temp.high || temp.time!=original
            this._TLFail()
        q := this._TLBatch(temp,this._TLBounds(temp,"",0,original),"total",period,false)
        if q.writes.Count
            this._TLFail()
        return GetLangMacro(this._TLJoin(q.out),2)
    }

    ; 另一条路径独立抽样，保留随机等待个数和各自的上下界。
    _TLBranchWait(x) {
        fixed := x.r-x.l, waits := []
        for e in x.body {
            if !e.src
                continue
            b := x.job.source[e.src]
            if (b.mark=="variable" || b.mark=="randvar") {
                fixed -= b.finish-b.start
                waits.Push(b.raw)
            } else if b.mark=="random" {
                fixed -= b.finish-b.start
                waits.Push("间隔_" b.low "~" b.high)
            }
        }
        if fixed>0
            waits.Push("间隔_" fixed)
        return this._TLJoin(waits)
    }

    _TLWrapDraft(cmd,x,keep,slot:=1) {
        body := GetLangMacro(this._TLBody(x),2)
        if body==""
            this._TLFail()
        pad := keep ? this._TLBranchWait(x) : ""
        d := MySoftData.DataClassMap[cmd].Call()
        d.SerialStr := cmd "1"
        switch cmd {
            case "循环":
                d.LoopBody := body, d.LoopCount := 2
            case "如果":
                d.TrueMacro := slot==1 ? body : pad, d.FalseMacro := slot==2 ? body : pad
            case "如果Pro":
                for i,_ in d.MacroArr
                    d.MacroArr[i] := slot==i ? body : pad
                d.DefaultMacro := slot==0 ? body : pad
            case "区块注释":
                d.BodyMacro := body
        }
        return d
    }

    ; 编辑器允许改写正文。提交前按正常出口复核一次，给较短的路径补齐差额。
    _TLPadBranches(j,cmd,d) {
        paths := cmd=="如果" ? [d.TrueMacro,d.FalseMacro] : d.MacroArr.Clone()
        if cmd=="如果Pro"
            paths.Push(d.DefaultMacro)
        durations := [], longest := 0
        for body in paths {
            q := this._TLInspect(j,SplitMacro(GetLangMacro(body,1)))
            if this._TLHardUnsafe(q) || q.segment || q.parallel
                this._TLFail()
            durations.Push(q.time), longest := Max(longest,q.time)
        }
        for i,body in paths {
            if durations[i]<longest
                paths[i] .= (body=="" ? "" : ",") "间隔_" (longest-durations[i])
        }
        if cmd=="如果"
            d.TrueMacro := paths[1], d.FalseMacro := paths[2]
        else
            d.DefaultMacro := paths.Pop(), d.MacroArr := paths
    }

    _TLWrap(j,x,cmd,d,keep,remark:="") {
        if keep && (cmd=="如果" || cmd=="如果Pro") {
            d := d.Clone()
            this._TLPadBranches(j,cmd,d)
        }
        p := this._TLBase(j,"wrap")
        raw := GetLangCmd(this._TLStage(p,cmd,d),1)
        probe := this._TLInspect(j,[raw],p.writes)
        conditional := cmd=="循环" && CmdEnumZh(d.CondiType,CmdEnumCondiNames())!="无"
        if conditional {
            cycle := this._TLInspect(j,SplitMacro(GetLangMacro(d.LoopBody,1)))
            if !IsInteger(d.LoopCount) || d.LoopCount<1 || this._TLHardUnsafe(cycle) || cycle.segment || x.span.Length
                this._TLFail()
        }
        if (probe.segment || probe.parallel || probe.control!="" || (this._TLHardUnsafe(probe) && !conditional) || probe.blocks[1].kind!="container")
            this._TLFail()
        for held in x.span
            if (probe.low!=probe.high || probe.keys.Has(held.identity) || (!keep && probe.time!=x.r-x.l))
                this._TLFail()
        p := this._TLSplice(p,x,[CorrectRemark(raw,remark)],probe.time,keep)
        for held in x.span
            p.note .= Chr(10) GetLang("跨界项") " " held.label " " held.start "–" held.finish " ms"
        p.note .= Chr(10) GetLang(cmd) " " probe.low "–" probe.high " ms"
        if cmd=="循环" {
            if !conditional
                cycle := this._TLInspect(j,SplitMacro(GetLangMacro(d.LoopBody,1)))
            p.note .= Chr(10) GetLang("循环周期") " " cycle.time " ms × " d.LoopCount "  " GetLang("条件") " " GetLang(d.CondiType)
        }
        if probe.low!=probe.high || conditional
            p.note .= Chr(10) "⚠ " GetLang("预计") " · " GetLang("分支")
        return p
    }
    _TLBatch(j,s,mode,value,keep) {
        l := s.l, r := s.r, span := r-l
        if (j.segment || this._TLHardUnsafe(j) || j.parallel)
            this._TLFail()
        list := [], ids := "", times := Map()
        for b in j.blocks {
            if (s.chosen.Count ? !s.chosen.Has(b.id) : b.finish<=l || b.start>=r)
                continue
            if b.kind=="gap" && !s.chosen.Count
                continue
            if (!this._TLCan(j,b) || !b.identity || b.count!=1 || b.start<l || b.finish>r)
                this._TLFail()
            list.Push(b), ids .= (ids=="" ? "" : "+") b.id
        }
        if !list.Length || span<=0 || !IsNumber(value) || Abs(value)>2147483647
            this._TLFail()
        if mode=="speed" || mode=="ratio" {
            if value<=0
                this._TLFail()
            value := Round(span*(mode=="speed" ? 1/value : value/100))
            mode := "total"
        }
        if !IsInteger(value)
            this._TLFail()
        first := 0x7FFFFFFFFFFFFFFF, last := 0, pos := l
        for i,b in list {
            t := b.start, h := b.finish-t
            switch mode {
                case "total","leftTotal":
                    if value<=0 || value>2147483647
                        this._TLFail()
                    base := mode=="total" ? l : r-value
                    t := base+Round((b.start-l)/span*value)
                    h := base+Round((b.finish-l)/span*value)-t
                case "shift":
                    t += value
                case "hold","holdEnd","holdMid","delta":
                    h := mode=="delta" ? h+value : value
                    if mode=="holdEnd"
                        t := b.finish-h
                    if mode=="holdMid"
                        t := Round((b.start+b.finish-h)/2)
                case "left":
                    t := l
                case "right":
                    t := r-h
                case "center":
                    t := Round((l+r-h)/2)
                case "spread":
                    t := l+Round((list[-1].start-l)*(i-1)/Max(1,list.Length-1))
                case "chain":
                    if value<0
                        this._TLFail()
                    t := pos, pos += h+value
                case "reverse":
                    t := l+(r-b.finish)
                default:
                    this._TLFail()
            }
            if t<0 || h<1 || t+h>0x1FFFFFFFFFFFFFFF
                this._TLFail()
            times[b.id] := {start:t,finish:t+h}
            first := Min(first,t), last := Max(last,t+h)
        }
        finish := mode=="total" ? l+value : last
        p := this._TLPlan(j,"batch",ids,0,0,keep,{times:times,limit:finish,cut:r})
        detail := ""
        for b in list {
            if A_Index>6
                break
            detail .= Chr(10) b.label "  " b.start "–" b.finish " → " times[b.id].start "–" times[b.id].finish " ms"
        }
        p.note := GetLang("选中") " " list.Length "  " l "–" r " ms → " first "–" last " ms  Δ " (last-first-span) " ms"
            . Chr(10) GetLang("影响指令") " " p.affected p.impacts detail
        return p
    }

    _TLGaps(j,s,mode,value,keep,all:=false,high:=0) {
        if (this._TLHardUnsafe(j) || j.segment || j.parallel)
            this._TLFail()
        if !IsInteger(value) || !IsInteger(high) || Max(Abs(value),Abs(high))>2147483647
            this._TLFail()
        p := this._TLBase(j,"gaps"), p.keep := keep
        p.out := [], p.mapped := Map(), p.auto := Map()
        delta := 0, count := 0, detail := "", active := 0, at := 0
        for i,raw in j.raw {
            b := j.source[i]
            if b.pair && !all && b.start<s.r && b.finish>s.r && b.start>=s.l
                this._TLFail()
            if b.pair
                active += i==j.order[b.id] ? 1 : -1
            if (b.kind=="container" && b.start<s.r && b.finish>s.l && b.low!=b.high)
                this._TLFail()
            if (b.kind!="gap" || b.start<s.l || b.finish>s.r || (active && !all)) {
                this._TLEmit(p,raw,i)
                continue
            }
            if (b.mark=="variable" || b.mark=="randvar") {
                this._TLEmit(p,raw,i)
                continue
            }
            if (!this._TLCan(j,b) || (b.mark!="random" && !this._TLPlain(raw)))
                this._TLFail()
            rand := b.mark=="random", old := b.finish-b.start
            low := rand ? b.low : old, hi := rand ? b.high : old
            switch mode {
                case "runtime","roll":
                    if value<0 || high<value
                        this._TLFail()
                    if mode=="roll"
                        low := hi := Random(value,high)
                    else
                        low := value, hi := high
                case "width":
                    hi := value+(hi-low), low := value
                case "percent":
                    low := Round(low*value/100), hi := Round(hi*value/100)
                case "average":
                    low := hi := Round((low+hi)/2)
                case "min":
                    hi := low
                case "max":
                    low := hi
                case "gap":
                    low := hi := value
                case "cap":
                    low := Min(low,value), hi := Min(hi,value)
                default:
                    this._TLFail()
            }
            if (low<0 || hi>2147483647)
                this._TLFail()
            ms := hi
            delta += ms-old, count++
            if count<=8
                detail .= Chr(10) raw " → " low (hi==low ? "" : "~" hi)
            if (hi || this._TLSerial(raw) || !this._TLPlain(raw))
                this._TLEmit(p,this._TLRangeRaw(p,b,low,hi,low==hi),i,true)
            at := p.out.Length
        }
        if !count
            this._TLFail()
        if keep && delta<0 {
            ; 在选区末尾补偿，避免插入到仍有状态跨越的位置。
            for i,raw in j.raw {
                b := j.source[i]
                t := b.pair && i==j.order[b.pair] ? b.finish : b.start
                if t>=s.r && !(b.pair && i==j.order[b.pair] && t==s.r)
                    break
                if p.mapped.Has(i)
                    at := Max(at,p.mapped[i])
            }
            p.out.InsertAt(at+1,this._TLWaitText(-delta))
            for i,n in p.mapped
                if n>at
                    p.mapped[i]++
            nextAuto := Map(at+1,true)
            for n in p.auto
                nextAuto[n+(n>at)] := true
            p.auto := nextAuto
        } else if keep && delta>0 {
            remaining := delta
            for i,raw in j.raw {
                b := j.source[i]
                if b.start<s.r
                    continue
                if !remaining || b.kind!="gap" || !this._TLPlain(raw)
                    break
                used := Min(remaining,b.hold), remaining -= used
                p.out[p.mapped[i]] := this._TLWaitText(b.hold-used)
            }
            delta := remaining
        }
        p.now := j.time+(keep ? Max(0,delta) : delta), p.bounded := false
        p.note := GetLang("间隔") " × " count "  " GetLang("预计") " Δ " delta " ms" detail
        return p
    }
