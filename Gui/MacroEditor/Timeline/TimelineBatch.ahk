    ; 临时候选只在自己的作用域解析，不能污染当前拖放路径或分支选择。
    _TLInspect(j,raw,writes:=0,groupClicks:=true) {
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
            if j.HasOwnProp("inline")
                temp.inline := true
            for node in nodes
                this._TLReadNode(temp,node)
            this._TLFinish(temp,groupClicks)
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
    _TLSlice(j,s,empty:=false,pasteKeys:=false) {
        l := s.l, r := s.r
        if (j.segment || (!pasteKeys && (j.held.Count || j.incoming.Count)) || j.forward.Count || j.control!="" || j.parallel)
            this._TLFail()
        x := {l:l,r:r,job:j,pre:[],body:[],post:[],warning:"",cross:[],span:[],available:0}
        for i,raw in j.raw {
            b := j.source[i], t := b.start, u := b.finish
            if b.HasOwnProp("dead") || (!pasteKeys && b.mark=="repeat")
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

    _TLSplice(p,x,items,duration,keep) {
        if x.cross.Length
            this._TLFail()
        p.out := [], p.auto := Map(), p.mapped := Map(), p.keep := keep
        delta := duration-(x.r-x.l), consume := keep ? Min(x.available,Max(0,delta)) : 0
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
