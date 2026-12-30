    _TLResetPaths() {
        this._tlRatios := Map(), this._tlLinks := ""
        this._tlFirst := true
        this._tlLayouts := Map()
        if this.HasOwnProp("_tlRestoreRows")
            this.DeleteProp("_tlRestoreRows")
        this._tlPath := "r", this._tlViews := Map()
        this._tlScopes := Map(), this._tlLife := false
        this._tlHooks := "", this._tlHookUndo := [], this._tlHookRedo := []
    }

    _TLInterval(job,node,ms) {
        parts := StrSplit(ms,"~"), lo := Trim(parts[1]), hi := Trim(parts[-1])
        random := parts.Length>1
        if parts.Length>2
            return this._TLVariableGap(job,node,ms)
        loFixed := IsInteger(lo) && Integer(lo)>=0
        hiFixed := random && IsInteger(hi) && Integer(hi)>=0
        if !loFixed || (random && !hiFixed)
            return this._TLVariableGap(job,node,ms)
        low := Integer(lo)
        if !random
            return this._TimelineAdd(job,node,"gap",ms " ms",low)
        high := Integer(hi)
        if low>high
            tmp := low, low := high, high := tmp
        b := this._TimelineAdd(job,node,"gap",low "~" high " ms",high,"random")
        b.low := low, b.high := high, b.lowVar := false, b.highVar := false
        return b
    }

    ; 变量和含变量的随机表达式都是一条不可分割的等待，预览值不参与定位。
    _TLVariableGap(job,node,ms) {
        return this._TimelineAdd(job,node,"gap","ƒ " ms,100,"variable")
    }

    _TLScope(path,nodes,configs,caption,parent:="",owner:=0,field:="",slot:=0,readOnly:=false,register:=true) {
        j := {path:path,nodes:nodes,configs:configs,caption:caption,parent:parent,owner:owner,field:field,slot:slot,
            readOnly:readOnly,blocks:[],time:0,segment:0,held:Map(),vars:Map(),pos:0,low:0,high:0,parallel:0,
            control:"",incoming:Map(),forward:Map(),unsafe:false,keys:Map(),tasks:Map(),forks:[],rev:this._tlRevision,stack:[]}
        if nodes.Length>=512
            j.templates := Map()
        if register
            this._tlScopes[path] := j
        return j
    }

    ; 根层按保留的节点 ID 查找已解析事件。只平移固定间隔与独立点击，
    ; 按下、松开、控制流及跨段事件仍按新上下文配对。
    _TLReuseEvent(j,node) {
        if j.control!="" || j.segment || j.forward.Count || !j.previous.Has(node.id)
            return false
        b := j.previous[node.id]
        if (b.kind!="key" && b.kind!="gap") || b.pair || b.mark!="" || b.segment || b.HasOwnProp("dead") || !(b.raw==node.text)
            || !RegExMatch(b.raw,"^(间隔_\d+|按键_[A-Za-z0-9]_点击(_[0-9]+)*)$")
            || this._tlViews.Get(j.path "." (j.pos+1) "fail",false)
            return false
        duration := b.finish-b.start
        if duration<0 || duration>0x7FFFFFFFFFFFFFFF-j.time
            return false
        next := b.Clone()
        next.pos := ++j.pos, next.start := j.time, next.finish := j.time+duration
        j.blocks.Push(next)
        j.time := next.finish, j.low += duration, j.high += duration
        if next.identity
            j.keys[next.identity] := true
        return true
    }

    _TLFixedNode(j,node) {
        raw := node.text, cache := j.fixed
        if !cache.Has(raw) {
            ; 只缓存已由通用解析器确认的普通单键和固定等待。不能让省略字段、
            ; 配置引用、手柄显示名、异常配对等沿用别的指令的语义。
            if !RegExMatch(raw,"^(间隔_[0-9]{1,10}|按键_[A-Za-z0-9]_(按下|松开|点击_[0-9]{1,10}))$") {
                j.DeleteProp("fixed")
                return false
            }
            i := j.pos+1, t := j.time
            if InStr(raw,"_松开") {
                keyName := StrSplit(raw,"_")[2]
                ; 松开时通用解析器会从 held 取走按下事件，提前保留其引用。
                for identity,down in j.held
                    if down.key==keyName {
                        paired := down
                        break
                    }
                if !IsSet(paired) {
                    j.DeleteProp("fixed")
                    return false
                }
            }
            this._TLReadNode(j,node)
            ; 达到模板上限后继续逐条解析新值，不为不同长度的等待重建前面的索引。
            b := IsSet(paired) ? paired : j.blocks[-1]
            if j.unsafe || j.segment || (b.kind!="key" && b.kind!="gap") || b.mark!="" {
                j.DeleteProp("fixed")
                return true
            }
            action := IsSet(paired) ? "松开" : b.kind=="gap" ? "" : InStr(raw,"_按下") ? "按下" : "点击"
            if cache.Count<2048
                cache[raw] := action=="松开" ? {action:action,identity:b.identity}
                    : {action:action,identity:b.identity,proto:b.Clone(),duration:j.time-t}
        } else {
            meta := cache[raw], key := meta.identity, action := meta.action
            if action=="松开" {
                if !j.held.Has(key) {
                    j.DeleteProp("fixed")
                    return false
                }
                b := this._TLPopDown(j,key)
                b.finish := j.time, b.pair := node.id, b.release := raw, b.hold := j.time-b.start
                i := ++j.pos
            } else {
                if meta.duration>0x7FFFFFFFFFFFFFFF-j.time {
                    j.DeleteProp("fixed")
                    return false
                }
                i := ++j.pos
                ; 只共享只读原型。时间、节点、配对、后续编辑值写在各自实例。
                b := {base:meta.proto,id:node.id,pos:i,start:j.time,finish:j.time+meta.duration}
                j.blocks.Push(b)
                if action=="按下"
                    this._TLPushDown(j,b)
                j.time := b.finish, j.high := j.low := j.time
            }
        }
        j.raw.Push(raw), j.source.Push(b)
        if !j.HasOwnProp("wire") {
            j.order[node.id] := i
            if action!="松开"
                j.index[node.id] := b
        }
        return true
    }

    _TLReadNode(j,node) {
        j.pos++
        n := j.blocks.Length, t := j.time
        failKey := j.path "." j.pos "fail"
        try {
            if this._tlViews.Get(failKey,false) {
                cfg := RMTParseErrHandle(node.text).cfg
                mode := IsObject(cfg) ? cfg.mode : "stop"
                delay := mode=="retry" ? cfg.retryCount*cfg.retryInterval : 0
                b := this._TimelineAdd(j,node,"unknown","⚠ " GetLang("失败") " · " GetLang(mode=="ignore" ? "忽略" : mode=="retry" ? "重试" : "停止"),delay,"error")
                if (mode!="ignore")
                    b.stop := GetLang("失败")
            } else if InStr(node.text,"|EH:") {
                clean := {id:node.id,text:RMTParseErrHandle(node.text).cmd,children:node.children}
                this._TimelineParse(j,clean)
                j.unsafe := true
            } else
                this._TimelineParse(j,node)
        } catch {
            while j.blocks.Length>n
                j.blocks.Pop()
            j.time := t
            this._TimelineAdd(j,node,"unknown",GetLang("未知耗时") " · " node.text)
        }
        if (j.blocks.Length==n)
            return
        b := j.blocks[-1], b.pos := j.pos
        if (j.control!="") {
            b.dead := true
            b.start := b.finish := t, j.time := t
            return
        }
        if b.identity
            j.keys[b.identity] := true
        if (b.mark=="up" && j.forward.Has(b.identity)) {
            list := j.forward.Delete(b.identity)
            b.mark := "fork", b.label .= " ↖ " list.Length
            for e in list {
                if (e.block.mark!="repeat")
                    e.block.mark := "fork"
                e.block.label .= " ↗"
            }
        } else if (b.mark=="up")
            j.incoming[b.identity] := b
        else if (b.identity && j.forward.Has(b.identity))
            b.mark := "repeat"
        if (b.kind=="point" || b.HasOwnProp("paths") || b.kind=="unknown") {
            assigned := RegExMatch(b.raw,"^[^_0-9]+_([^_]+)_(\d+)$",&m) && GetCommandKey(StrSplit(b.raw,"_")[1])=="变量"
            if assigned
                j.vars[Trim(m[1],"{}")] := m[2]
            else
                j.vars.Clear()
        }
        if (b.mark=="random" || b.mark=="randvar" || b.HasOwnProp("low")) {
            j.low += b.low, j.high += b.high
        } else
            j.low += j.time-t, j.high += j.time-t
        if (b.HasOwnProp("stop") && b.stop)
            j.control := b.stop
        if (b.mark=="repeat" || b.mark=="up" || b.kind=="unknown" || b.mark=="variable" || b.mark=="randvar" || b.HasOwnProp("unsafe"))
            j.unsafe := true
    }

    ; 变量间隔只影响预览，不阻止范围内的按键和等待编辑。
    _TLHardUnsafe(j) {
        if !j.unsafe
            return false
        if (j.segment || j.parallel || j.held.Count || j.control!="")
            return true
        for b in j.blocks {
            if (b.HasOwnProp("dead") || b.HasOwnProp("unsafe") || b.kind=="unknown" || b.mark=="repeat" || b.mark=="up" || b.mark=="open")
                return true
        }
        return false
    }

    _TLFinish(j,groupClicks:=true) {
        if j.held.Count {
            this._TLMarkHeld(j)
            j.unsafe := true
        }
        for fork in j.forks {
            if (fork.pause<0) {
                j.parallel := Max(j.parallel,fork.until)
                fork.b.label .= " ↗ " fork.until " ms"
            } else
                fork.b.label .= " ↗ ?"

            for k in fork.keys
                if j.keys.Has(k) {
                    fork.b.label .= " ⚠ " StrSplit(k,Chr(31))[-1]
                    break
                }
        }
        if j.HasOwnProp("templates")
            j.DeleteProp("templates")
        if j.HasOwnProp("fixed") {
            j.fixed.Clear()
            j.axisExit := Map()
            if j.unsafe
                j.DeleteProp("fixed")
        } else {
            if !this._TLIndex(j,j.nodes)
                return
            this._TLSignalState(j)
        }
        if !j.HasOwnProp("partial") && this.HasOwnProp("_tlLinks") && IsObject(this._tlLinks) {
            links := j.path=="r" ? this._tlLinks : j.HasOwnProp("linkKey") && this._tlLinks.HasOwnProp("children")
                ? this._tlLinks.children.Get(j.linkKey,0) : 0
            if IsObject(links) && j.raw.Length==links.size && this._TLJoin(j.raw)==links.text
                this._TLApplyLinks(j,links)
        }
        ; 剪切尚未删除源指令时，候选中可能同时存在两个副本，只按明确的成员关系处理。
        if groupClicks && j.keys.Count && j.blocks.Length>1
            this._TLGroupClicks(j)

        if (j.control!="") {
            j.localExit := true
            j.unsafe := true
        }
    }

    ; 只复用仍由同一组真实节点承载、没有外部状态的闭合子层。
    _TLReuseChild(j,path,group,body,caption,field,slot) {
        if !this.HasOwnProp("_tlReuse") || !this._tlReuse.Has(group.id)
            return
        old := this._tlReuse[group.id]
        if !old.HasOwnProp("body") || old.readOnly || old.group!=group.id || old.field!=field || old.slot!=slot
            || !(old.caption==caption) || !(old.body==body) || old.nodes.Length!=group.children.Length
            || old.unsafe || old.segment || old.refs.Count || old.control!="" || old.forks.Length
            || old.incoming.Count || old.held.Count || old.forward.Count || !old.nodes.Length
            return
        for i,n in old.nodes
            if this._tlViews.Get(path "." i "fail",false) || n!=group.children[i] || !(old.raw[i]==n.text) || !RegExMatch(n.text,"^(间隔_\d+|按键_[A-Za-z0-9]_(按下|松开|点击)(_[0-9]+)*)$")
                return
        this._tlVisits += old.nodes.Length
        if this._tlVisits>50000
            this._TLFail()
        c := old.Clone(), c.rev := j.rev, c.configs := j.configs
        c.path := path, c.parent := j.path, c.owner := j.pos
        this._tlScopes[path] := c
        return c
    }

    _TLChild(j,node,field,body,caption,slot:=0,branch:=0,readOnly:=false) {
        path := j.path "." j.pos "b" branch
        if (StrLen(path)>180 || this._tlScopes.Count>=4096)
            this._TLFail()
        group := branch && node.children.Length>=branch ? node.children[branch] : node
        if !readOnly && !j.readOnly && (group!=node || field=="BodyMacro") {
            cached := this._TLReuseChild(j,path,group,body,j.caption " › " caption,field,slot)
            if IsObject(cached)
                return cached
        }
        nodes := []
        if (body!="") {
            for i,raw in SplitMacro(GetLangMacro(body,1)) {
                if (++this._tlVisits>50000)
                    this._TLFail()
                if (!readOnly && (group!=node || field=="BodyMacro") && i<=group.children.Length)
                    nodes.Push(group.children[i])
                else
                    nodes.Push({id:"v" path "n" i,text:raw,children:[]})
            }
        }
        c := this._TLScope(path,nodes,j.configs,j.caption " › " caption,j.path,j.pos,field,slot,j.readOnly||readOnly)
        c.body := body
        if !c.readOnly
            c.linkKey := this._TLSerial(this._TLNodeCmd(node)) "." field "." slot
        c.group := group==node && branch ? "" : group.id
        for child in nodes
            this._TLReadNode(c,child)
        this._TLFinish(c)
        return c
    }

    _TLTarget(d) {
        if (d.MacroType=="当前宏")
            return this._tlOwner
        table := GetMacroTypeTargetTable(d.MacroType,d.Serial)
        if !table
            return ""
        i := GetItemIndexInTable(table,d.Serial)
        return i ? table.Items[i] : ""
    }

    _TLContainer(j,node,cmd,d) {
        serial := d.SerialStr
        if this._tlStack.Has(serial)
            return this._TimelineAdd(j,node,"unknown","↻ " serial,0,"recursive")
        this._tlStack[serial] := true
        try return this._TLDescribe(j,node,cmd,d)
        finally this._tlStack.Delete(serial)
    }

    _TLDescribe(j,node,cmd,d) {
        name := GetLang(cmd), paths := [], cycles := 1, ctrl := "", unknown := false, unsafe := false
        id := j.path "." j.pos, preview := this._tlViews, extra := 0, retry := -1, timeout := -1
        parallel := false, kind := "container", mark := "scope", condition := false, forever := false
        if (cmd=="循环") {
            paths.Push(this._TLChild(j,node,"LoopBody",d.LoopBody,name,0,node.children.Length))
            cycles := d.LoopCount, mark := "loop", condition := CmdEnumZh(d.CondiType,CmdEnumCondiNames())!="无"
        } else if (cmd=="区块注释") {
            SplitSerialTextAndNumbers(d.SerialStr,&blockName,&number)
            name .= number
            paths.Push(this._TLChild(j,node,"BodyMacro",d.BodyMacro,name))
        } else if (cmd=="宏操作") {
            action := d.CallType
            if (action!="插入到当前宏" && action!="触发") {
                current := d.MacroType=="当前宏"
                b := this._TimelineAdd(j,node,current && action=="暂停" ? "unknown" : "point",GetLang(action),0,"control")
                if (current && (action=="终止" || InStr(action,"跳出") || InStr(action,"下一轮") || InStr(action,"跳过")))
                    b.stop := action
                b.unsafe := true
                if !current
                    this._TLControlTask(j,d,b)
                return b
            }
            parallel := action=="触发", mark := parallel ? "trigger" : "call"
            name := GetLang(parallel ? "触发" : "调用") " " d.Serial
            target := this._TLTarget(d)
            if (!IsObject(target) || IsMacroFirstCmdGraphStart(target.Macro))
                return this._TimelineAdd(j,node,parallel ? "point" : "unknown","⚠ " name,0,"missing")
            if (target.HasProp("Remark") && target.Remark!="")
                name .= " · " target.Remark
            cycles := parallel ? target.LoopCount : d.InsertCount
            body := target.Macro
            if (target.HasProp("ID") && this.HasOwnProp("_tlOwner") && IsObject(this._tlOwner) && this._tlOwner.HasProp("ID") && target.ID==this._tlOwner.ID)
                body := this.GetTreeMacroStr(0)
            paths.Push(this._TLChild(j,node,"Macro",cycles==0 ? "" : body,name,0,1,true))
            if parallel {
                for field in ["PreMacro","PostMacro"] {
                    if (target.HasProp(field) && target.%field%!="") {
                        h := this._TLChild(j,node,field,target.%field%,GetLang(field=="PreMacro" ? "执行前" : "执行后"),0,field=="PreMacro" ? 2 : 3,true)
                        extra += h.time
                        if h.segment
                            name .= " + ?"
                    }
                }
            }
        } else if (cmd=="如果Pro") {
            mark := "if"
            for i,body in d.MacroArr {
                c := this._TLChild(j,node,"MacroArr",body,GetLang("条件") " " i,i,i)
                paths.Push(c)
                if (d.ControlTypeArr[i]!="无")
                    c.control := d.ControlTypeArr[i], c.unsafe := true
            }
            c := this._TLChild(j,node,"DefaultMacro",d.DefaultMacro,GetLang("默认"),0,paths.Length+1)
            paths.Push(c)
            if (d.DefaultControlType!="无")
                c.control := d.DefaultControlType,c.unsafe := true
        } else {
            search := cmd!="如果", mark := search ? "search" : "if"
            if search {
                attempts := d.SearchCount, retry := d.SearchInterval
                if !IsInteger(retry) || retry<0
                    retry := -1
                tries := preview.Get(id "n",1)
                if (IsInteger(attempts) && attempts>0)
                    tries := Min(tries,attempts)
                cost := preview.Get(id "v","")
                unknown := !IsInteger(cost)
                if !unknown
                    extra := cost+Max(0,tries-1)*Max(0,retry)
                name .= " ×" (attempts==-1 ? "∞" : attempts) " · 0–" (IsInteger(attempts) && attempts>0 && retry>=0 ? (attempts-1)*retry : "?") " ms + T"
                if (attempts==1)
                    retry := -1
                for f in ["TimeoutMs","Timeout"]
                    if (d.HasOwnProp(f) && IsInteger(d.%f%))
                        timeout := d.%f%,name .= " ≤" (timeout ? timeout : "∞")
            }
            for i,field in ["TrueMacro","FalseMacro"] {
                if (search && d.SearchCount==-1 && i==2)
                    break
                c := this._TLChild(j,node,field,d.%field%,GetLang(i==1 ? "真" : "假"),0,i)
                paths.Push(c)
                f := i==1 ? "TrueControlType" : "FalseControlType"
                if (d.HasOwnProp(f) && d.%f%!="无")
                    c.control := d.%f%,c.unsafe := true
            }
        }
        choice := Min(paths.Length,Max(1,preview.Get(id "p",this._TLChoice(cmd,d,j.vars))))
        selected := paths[choice], lo := selected.low, hi := selected.high
        for c in paths {
            lo := Min(lo,c.low), hi := Max(hi,c.high)
            unsafe := unsafe || c.unsafe || c.segment
            if !parallel {
                for key in c.keys
                    j.keys[key] := true
            }
        }
        if !IsInteger(cycles) {
            unknown := !preview.Has(id "n"), cycles := preview.Get(id "n",1),unsafe := true
        }
        if (cycles==-1) {
            forever := true,cycles := Max(1,preview.Get(id "n",3)),unsafe := true
            if (!condition && !selected.unsafe)
                ctrl := "∞"
        }
        if condition {
            limit := this._TLLimit(d,cycles)
            unsafe := true
            if (limit<0 || forever && limit==cycles) {
                lo := 0
                cycles := Min(cycles,preview.Get(id "n",cycles))
                name .= " · " GetLang("条件") " ?"
            } else
                cycles := limit, forever := false
        }
        if (cycles>0 && selected.control!="") {
            if (mark=="loop" && selected.control=="循环-跳出")
                cycles := 1
            else if ((mark!="loop" || (!InStr(selected.control,"下一轮") && !InStr(selected.control,"跳过"))) && !(selected.control=="分支-跳出" && selected.HasOwnProp("localExit")))
                ctrl := selected.control
        }
        if (cycles<0 || cycles>0x1FFFFFFFFFFFFFFF//Max(1,hi,selected.time))
            this._TLFail()
        if (mark=="loop" || mark=="call")
            name .= " ×" (forever ? "∞" : cycles)
        span := selected.time*cycles+extra
        if (mark=="loop" && preview.Has(id "seq") && selected.blocks.Length==1 && selected.blocks[1].mark=="if") {
            seq := preview[id "seq"], sub := selected.blocks[1]
            if (seq.Length==cycles) {
                span := 0, lengths := ""
                for ix in seq {
                    if Integer(ix)>sub.paths.Length
                        this._TLFail()
                    duration := this._tlScopes[sub.paths[Integer(ix)]].time
                    span += duration
                    lengths .= duration ","
                }
            }
        }
        if (parallel) {
            if (selected.segment || forever || unknown)
                name .= " + ?"
            name .= " ⋮"
        } else {
            unknown := unknown || (selected.segment && cycles)
            if selected.parallel
                j.parallel := Max(j.parallel,j.time+Max(0,cycles-1)*selected.time+selected.parallel)
        }
        if (lo!=hi)
            name .= " · " (lo*cycles) "–" (hi*cycles) " ms"
        b := this._TimelineAdd(j,node,kind,name,parallel ? 0 : span,mark)
        b.paths := [], b.choice := choice, b.cycles := cycles,b.extra := extra,b.retry := retry,b.timeout := timeout
        b.low := parallel ? 0 : lo*cycles+extra, b.high := parallel ? 0 : hi*cycles+extra
        b.stop := parallel ? "" : ctrl
        if (unsafe || unknown || forever)
            b.unsafe := true
        for c in paths
            b.paths.Push(c.path)
        b.pauses := "", b.lengths := IsSet(lengths) ? lengths : ""
        if parallel {
            task := {b:b,keys:selected.keys,until:b.start+span,pause:-1,ended:false,segment:j.segment}
            j.forks.Push(task)
            j.tasks[d.Serial] := (j.tasks.Has(d.Serial) || unsafe || selected.low!=selected.high) ? "" : task
        }
        if (!parallel && cycles>0)
            this._TLFlow(j,b,paths)
        if (unknown && !parallel)
            b.boundary := true,j.segment++
        return b
    }

    _TLView(j,op,id,n,input) {
        if (op=="target") {
            b := j.index[id], d := j.configs[this._TLSerial(b.raw)]
            table := GetMacroTypeTargetTable(d.MacroType,d.Serial)
            i := GetItemIndexInTable(table,d.Serial)
            if (!table || !i)
                this._TLFail()
            return OnItemEditMacro(table,i)
        }
        if (op=="navigate") {
            if !this._tlScopes.Has(input)
                this._TLFail()
            this._tlPath := input,this._tlSeek := 0
            this._tlViews[input "round"] := Max(1,n)
        } else if (op=="life") {
            if !this._tlLife && !IsObject(this._tlHooks) {
                owner := this.HasOwnProp("_tlOwner") && this.HasOwnProp("_itemKey") ? this._tlOwner : ""
                if !IsObject(owner) || (!owner.HasProp("PreMacro") || owner.PreMacro=="") && (!owner.HasProp("PostMacro") || owner.PostMacro=="")
                    return RmtDialog.Info(GetLang("未配置执行前宏或结束后宏。"),GetLang("生命周期"),this.Hwnd())
                pre := owner.HasProp("PreMacro") ? owner.PreMacro : ""
                post := owner.HasProp("PostMacro") ? owner.PostMacro : ""
                this._tlHooks := {PreMacro:pre,PostMacro:post,basePre:pre,basePost:post,writes:Map(),originals:Map()}
            }
            this._tlLife := !this._tlLife, this._tlSeek := 0
        } else {
            key := j.path "." j.order[id]
            if (input=="fail")
                this._tlViews[key "fail"] := !this._tlViews.Get(key "fail",false)
            else if (input=="clear") {
                for suffix in ["p","v","n","seq"]
                    if this._tlViews.Has(key suffix)
                        this._tlViews.Delete(key suffix)
            } else if RegExMatch(input,"^seq:([1-9][0-9]*( [1-9][0-9]*){0,999})$",&m)
                this._tlViews[key "seq"] := StrSplit(m[1]," ")
            else if (input=="v" || input=="p" || input=="n")
                this._tlViews[key input] := Max(0,Min(2147483647,n))
        }
        ; 导航仅重建投影，保留未提交的剪切。其他编辑仍会清除来源。
        cut := op=="navigate" ? this._tlPendingCut : ""
        this._ScheduleTimeline()
        if IsObject(cut)
            this._tlPendingCut := cut
    }

    ; 两个钩子各自解析和编译。合成视图只复制时间与分段，绝不将主宏送入钩子编译器。
    _TLHookProjection(root) {
        draft := this._tlHooks
        configs := root.configs.Clone()
        for key,data in draft.writes
            configs[key] := data
        view := this._TLScope("r",[],configs,GetLang("主宏"),"",0,"",0,false,false)
        view.hooks := Map(), view.index := Map(), view.order := Map()
        for i,field in ["PreMacro","PostMacro"] {
            if i==2 {
                main := this._TimelineAdd(view,{id:"main",text:GetLang("主宏")},"container",GetLang("主宏"),root.time,"main")
                if root.segment
                    main.boundary := true, view.segment++
                view.index[main.id] := main
            }
            path := i==1 ? "pre" : "post"
            nodes := []
            if draft.%field%!="" {
                for n,raw in SplitMacro(GetLangMacro(draft.%field%,1))
                    nodes.Push({id:path "n" n,text:raw,children:[]})
            }
            part := this._TLScope(path,nodes,configs,GetLang(i==1 ? "执行前宏" : "结束后宏"))
            part.hookField := field, part.offset := view.time
            for node in nodes
                this._TLReadNode(part,node)
            this._TLFinish(part)
            for b in part.blocks {
                face := b.Clone()
                face.start += part.offset, face.finish += part.offset
                face.segment += view.segment, face.last += view.segment
                view.blocks.Push(face), view.index[b.id] := face, view.hooks[b.id] := part
                view.order[b.id] := view.blocks.Length
            }
            view.time += part.time, view.segment += part.segment
        }
        view.low := view.high := view.time
        return view
    }

    ; 无时长或不确定时长的指令只通过相邻固定等待移动，不跨越其他指令。
    _TLHookShift(job,id,start,keep) {
        b := job.index[id], i := job.order[id], delta := start-b.start
        if b.HasOwnProp("dead") || b.pair || InStr(b.raw,"|EH:") || i<1 || start<0
            this._TLFail()
        p := this._TLBase(job,"shift")
        before := i>1 && job.source.Has(i-1) && job.source[i-1].kind=="gap" && this._TLPlain(job.raw[i-1]) ? job.source[i-1].hold : 0
        if before+delta<0 || before+delta>2147483647
            this._TLFail()
        if keep && i<job.raw.Length {
            after := job.source.Get(i+1,"")
            if IsObject(after) && after.kind=="gap" && this._TLPlain(job.raw[i+1]) {
                if after.hold-delta<0 || after.hold-delta>2147483647
                    this._TLFail()
                p.out[i+1] := GetLang("间隔") "_" (after.hold-delta)
            } else if delta
                this._TLFail()
        }
        if before
            p.out[i-1] := GetLang("间隔") "_" (before+delta)
        else if delta>0
            p.out.InsertAt(i,GetLang("间隔") "_" delta)
        p.focus := {start:start,finish:b.finish+delta}
        return p
    }

    _TLHookCommit(p,cursor) {
        draft := this._tlHooks.Clone(), field := p.job.hookField
        draft.ratios := draft.HasOwnProp("ratios") ? draft.ratios.Clone() : Map()
        this._TLUpdateRatioTable(draft.ratios,p,"")
        draft.%field% := GetLangMacro(this._TLJoin(p.out),2)
        ; 前后钩子共享同一份草稿，第一次修改时记住保存前的值，避免覆盖主宏后续的编辑。
        draft.writes := draft.writes.Clone(), draft.originals := draft.originals.Clone()
        changed := draft.%field%!=this._tlHooks.%field%
        for key,data in p.writes {
            next := JSON.stringify(data,0)
            if p.job.configs.Has(key) {
                previous := JSON.stringify(p.job.configs[key],0)
                ; 原编辑器可能直接修改缓存对象；用投影发出时的快照识别过期操作。
                if IsObject(this._tlModel) && this._tlModel.HasOwnProp("stamps") && !(this._tlModel.stamps.Get(key,"")==previous)
                    this._TLFail()
                if next==previous
                    continue
                if !draft.writes.Has(key)
                    draft.originals[key] := previous
            }
            changed := true
            if next==draft.originals.Get(key,"") {
                draft.originals.Delete(key)
                draft.writes.Delete(key)
            } else
                draft.writes[key] := data
        }
        if !changed
            return
        this._tlHookUndo.Push(this._tlHooks), this._tlHookRedo := []
        this._tlHooks := draft, this._tlSeek := cursor
        this._SetDirty(true)
        this._ScheduleTimeline()
    }

    _TLHooksChanged(d) => IsObject(d) && (d.writes.Count || d.PreMacro!=d.basePre || d.PostMacro!=d.basePost)

    _TLSaveWithHooks(action,macroStr) {
        d := this.HasOwnProp("_tlHooks") ? this._tlHooks : ""
        owner := this.HasOwnProp("_tlOwner") ? this._tlOwner : ""
        if !this._TLApplyHooks(action,macroStr,d,owner,this.Hwnd())
            return false
        if this._TLHooksChanged(d) {
            ; 无待写值的历史版本此前使用旧配置。保存后要能撤销回旧值，也要能重做回新值。
            saved := Map(), old := Map()
            for key in d.writes {
                saved[key] := JSON.stringify(GetMacroCMDData(key),0)
                if d.originals.Has(key)
                    old[key] := JSON.parse(d.originals[key],,false)
            }
            for stack in [this._tlHookUndo,this._tlHookRedo] {
                for draft in stack {
                    draft.basePre := d.PreMacro, draft.basePost := d.PostMacro
                    for key,stamp in saved {
                        if !draft.writes.Has(key) {
                            if !old.Has(key)
                                continue
                            draft.writes[key] := old[key]
                        }
                        if JSON.stringify(draft.writes[key],0)==stamp {
                            draft.writes.Delete(key)
                            if draft.originals.Has(key)
                                draft.originals.Delete(key)
                        } else
                            draft.originals[key] := stamp
                    }
                }
            }
            d.basePre := d.PreMacro, d.basePost := d.PostMacro
            d.writes.Clear(), d.originals.Clear()
            if saved.Count
                this._ScheduleTimeline()
        }
        this._TLStoreView(this._TLCaptureView())
        return true
    }

    _TLApplyHooks(action,macroStr,d,owner,hwnd) {
        changed := this._TLHooksChanged(d)
        if changed && (owner.PreMacro!=d.basePre || owner.PostMacro!=d.basePost) {
            RmtDialog.Info(GetLang("生命周期") " · " GetLang("无法安全转换"),GetLang("时间轴"),hwnd)
            return false
        }
        saved := []
        try {
            if changed {
                previous := A_IsCritical
                Critical("On")
                try {
                    this._TLStoreConfigs(d,saved,d.originals)
                    if !Cfg_BatchDepth
                        for configPath,state in saved.files
                            state.flushed := Cfg_FlushFile(configPath)
                } finally Critical(previous)
                owner.PreMacro := d.PreMacro, owner.PostMacro := d.PostMacro
            }
            action(macroStr)
            for entry in saved
                if !d.originals.Has(entry.key)
                    RegisterCommandSerial(entry.key)
        } catch as err {
            if changed {
                owner.PreMacro := d.basePre, owner.PostMacro := d.basePost
                try this._TLUndoConfigs(saved)
                catch as rollback
                    try RMTLogUi("时间轴",rollback.Message,RMT_LV_ERROR)
            }
            try RMTLogUi("宏编辑器",err.Message,RMT_LV_ERROR)
            RmtDialog.Info(GetLang("宏保存失败，请检查配置文件后重试。"),GetLang("宏指令编辑器"),hwnd)
            return false
        }
        return true
    }

    ; 仅保存视图选择。下标按导出的原始指令计数，避免前面的折叠点击挤占位置。
    _TLLayoutFile() {
        if this._sideMode || !this.HasOwnProp("_tlOwner") || !IsObject(this._tlOwner)
            || !this._tlOwner.HasProp("ID") || this._tlOwner.ID==""
            return ""
        SplitPath(MacroFile,,&dir)
        return RmtPaths.Join(dir,"TimelineLayout.toml")
    }

    _TLCaptureView() {
        file := this._TLLayoutFile()
        if file=="" || this.EditModeCon.Value!=1
            return ""
        saved := [], pos := 1
        for node in this.MacroTreeViewCon.roots {
            if node.text=="" || SubStr(node.text,1,1)=="⎖"
                continue
            if node.HasOwnProp("tlExplicit")
                saved.Push([pos,GetLangMacro(this._TLNodeCmd(node),2)])
            pos += node.HasOwnProp("tlTriple") ? this._TLExpandedParts(node).Length : 1
        }
        return {file:file, id:this._tlOwner.ID, layouts:this._tlLayouts.Clone(),
            splits:saved.Length ? JSON.stringify(saved,0) : ""}
    }

    _TLStoreView(view) {
        if !IsObject(view)
            return
        for path,data in view.layouts
            this._TLWriteLayout(view.file,view.id,path,data)
        if view.splits!=""
            CfgWrite(view.splits,view.file,"SplitKeys",view.id)
        else
            CfgDelete(view.file,"SplitKeys",view.id)
    }

    _TLRestoreSplits(view := "") {
        file := this._TLLayoutFile()
        if file==""
            return
        if IsObject(view)
            this._tlLayouts := view.layouts.Clone()
        data := IsObject(view) ? view.splits : CfgRead(file,"SplitKeys",this._tlOwner.ID,"")
        if data==""
            return
        roots := this.MacroTreeViewCon.roots
        try {
            for entry in JSON.parse(data) {
                i := entry[1]
                if IsInteger(i) && i>0 && i<=roots.Length && GetLangMacro(this._TLNodeCmd(roots[i]),2)==entry[2]
                    roots[i].tlExplicit := true
            }
        }
    }

    _TLPreviewHeader(j) {
        phases := j.HasOwnProp("hooks") ? "1" : ""
        title := j.caption
        if j.parent!="" {
            parent := this._tlScopes[j.parent].source[j.owner]
            if (parent.cycles>1)
                title .= "  " Min(parent.cycles,this._tlViews.Get(j.path "round",1)) "/" parent.cycles
        }
        if (j.control!="")
            title .= " · " j.control
        ancestry := j.path, parentJob := j
        while parentJob.parent!="" {
            parentJob := this._tlScopes[parentJob.parent]
            ancestry .= ";" parentJob.path "," parentJob.time "," this._TLToken(RegExReplace(parentJob.caption,"^.* › "))
        }
        packet := "|" ancestry "|" this._TimelineField(title) "|" j.low "|" j.high "|" j.parallel "|1|" (j.readOnly?1:0)
            . "|" (j.HasOwnProp("replayLayout") ? "!" j.replayLayout : j.path=="r" && this.HasOwnProp("_tlRestoreRows") ? "!" this._tlRestoreRows : this._TLLayout(j.path)) "|" phases "|" this._TLToken(GetLang("中断宏"))
        for word in ["最小值","平均","最大值","转为固定","预览值","清除预览","重试间隔","超时","次数","展开","全部展开","其他分支","允许延长","对齐分支结束时间","转为本地","条件","默认","变量","调用次数","前置等待","后置等待","跳过","失败","循环次数","全部收起"]
            packet .= "|" this._TimelineField(GetLang(word))
        return packet
    }

    ; 仅保存视图布局。方案目录随整套配置迁移，不写入 MacroFile。
    _TLLayout(path, data := unset) {
        if !this.HasOwnProp("_tlLayouts")
            this._tlLayouts := Map()
        if IsSet(data)
            this._tlLayouts[path] := data
        else if this._tlLayouts.Has(path)
            return this._tlLayouts[path]
        file := this._TLLayoutFile()
        if file==""
            return ""
        if IsSet(data) {
            ; 未保存的指令顺序只对应当前草稿。纯换轨仍立即保存。
            if !this._dirty
                this._TLWriteLayout(file,this._tlOwner.ID,path,data)
            return
        }
        key := this._tlOwner.ID "_" StrReplace(path,".","_")
        layout := CfgRead(file,"Tracks",key,"")
        return RegExMatch(layout,"^[0-9:;]*$") ? layout : ""
    }

    _TLWriteLayout(file,id,path,data) {
        key := id "_" StrReplace(path,".","_")
        return data=="" ? CfgDelete(file,"Tracks",key) : CfgWrite(data,file,"Tracks",key)
    }

    _TLFace(b,serial := unset) {
        if b.mark=="waitStamp" || b.mark=="fixedWait"
            return b.label
        if !IsSet(serial)
            serial := b.HasOwnProp("raw") ? this._TLSerial(b.raw) : ""
        if serial==""
            return b.label
        if RegExMatch(serial,"^区块注释([0-9]+)$",&block)
            return GetLang("区块注释") block[1]
        fields := StrSplit(StrSplit(b.raw,"|EH:",,2)[1],"_",,2)
        detail := b.kind=="gap" || b.mark=="call" || b.mark=="trigger" || b.count>1 ? b.label : b.key
        return (detail!="" ? detail " · " : "") GetCmdStr(fields[1]) (fields.Length>1 ? " · " fields[2] : "")
    }

    _TLDetails(b) {
        extra := "|" (b.HasOwnProp("low") ? b.low : 0) "|" (b.HasOwnProp("high") ? b.high : 0)
        if !b.HasOwnProp("paths")
            return extra "|"
        extra .= "|" b.choice ";" b.cycles ";" b.extra ";" b.retry ";" b.timeout ";" b.pauses ";" b.lengths
        for path in b.paths {
            c := this._tlScopes[path]
            title := RegExReplace(c.caption,"^.* › ")
            extra .= ";" path "," this._TLToken(title) "," c.time "," (c.readOnly?1:0) "," c.segment
            for child in c.blocks {
                if (child.kind=="gap" || child.kind=="comment")
                    continue
                label := child.mark=="waitStamp" ? StrReplace(this._TimelineField(child.label),":","%3A") : this._TLToken(this._TLFace(child))
                extra .= "," child.start ":" child.finish ":" label ":" this._TLIcon(child)
            }
        }
        return extra
    }

    _TLToken(value) {
        return RegExReplace(this._TimelineField(value),"[,;:]"," ")
    }
    ; 只合并各出口的按键状态。分支候选是来源集合，不对所有路径做笛卡尔积。
    _TLFlow(j,b,paths) {
        releases := Map(), presses := Map()
        for c in paths {
            for identity,x in c.incoming {
                if !releases.Has(identity)
                    releases[identity] := []
                releases[identity].Push({block:x,path:c.path})
            }
            for identity,x in c.held {
                if !presses.Has(identity)
                    presses[identity] := []
                presses[identity].Push({block:x,path:c.path})
            }
            for identity,x in c.forward {
                if !presses.Has(identity)
                    presses[identity] := []
                for candidate in x
                    presses[identity].Push(candidate)
            }
        }
        for identity,list in releases {
            if j.held.Has(identity) {
                down := j.held[identity]
                down.mark := "fork",down.label .= " ↗ " list.Length "/" paths.Length
                down.finish := b.start,down.last := b.segment
                for e in list {
                    e.block.mark := "fork",e.block.label .= " ↙"
                    down.finish := Max(down.finish,b.start+b.extra+e.block.start)
                }
                if (list.Length==paths.Length)
                    this._TLPopDown(j,identity)
                else
                    down.label .= " ⚠ " GetLang("未松开")
            } else
                j.incoming[identity] := list[1].block
            j.unsafe := true
        }
        for identity,list in presses {
            if (b.cycles>1 || j.held.Has(identity) || j.forward.Has(identity)) {
                b.label .= " ⚠ " GetLang("重复按下")
                for e in list
                    e.block.mark := "repeat"
            }
            j.forward[identity] := list,j.unsafe := true
        }
    }

    _TLHeldEdge(j,b,p,op,a,z) {
        if (b.mark!="uncertain" || !b.pair)
            this._TLFail()
        i := j.order[op=="downEdge" ? b.id : b.pair]
        delta := op=="downEdge" ? a-b.start : z-b.finish
        if (!delta || i<2 || j.source[i-1].kind!="gap" || !this._TLPlain(j.raw[i-1]))
            this._TLFail()
        before := j.source[i-1].hold+delta
        if (before<0)
            this._TLFail()
        p.out[i-1] := this._TLDuration(p,j.source[i-1],before)
        if (i<j.raw.Length) {
            after := j.source[i+1]
            if (after.kind!="gap" || !this._TLPlain(after.raw) || after.hold<delta)
                this._TLFail()
            p.out[i+1] := this._TLDuration(p,after,after.hold-delta)
        }
        p.focus := {start:a,finish:z}
        return p
    }

    ; 仅投影本路径中唯一、已知时长的触发任务，不能据外部命令推测运行状态。
    _TLControlTask(j,d,b) {
        if !j.tasks.Has(d.Serial)
            return
        task := j.tasks[d.Serial]
        if (!IsObject(task) || task.segment!=b.segment || task.ended)
            return
        if (task.pause<0 && b.start>=task.until)
            return
        if (d.CallType=="暂停" && task.pause<0)
            task.pause := b.start
        else if (d.CallType=="取消暂停" && task.pause>=0) {
            task.until += b.start-task.pause
            task.b.pauses .= (task.pause-task.b.start) ":" (b.start-task.b.start) ","
            task.pause := -1
        } else if (d.CallType=="终止")
            task.until := b.start,task.ended := true,task.pause := -1
    }

    ; 只对字面量、已知局部值和循环轮次推演，不读取运行时变量或求值表达式。
    _TLCondition(d,vars,round:=0,slot:=0) {
        names := slot ? d.VariNameArr[slot] : d.NameArr
        ops := slot ? d.CompareTypeArr[slot] : d.CompareTypeArr
        values := slot ? d.VariableArr[slot] : d.VariableArr
        logic := slot ? d.LogicTypeArr[slot] : round ? d.LogicType : d.LogicalType
        all := CmdEnumLogic(logic)=="且"
        for i,left in names {
            if (!slot && !d.ToggleArr[i])
                continue
            pair := [left,values[i]]
            for k,v in pair {
                if RegExMatch(v,"^\{([^{}]+)\}$",&m) {
                    if (round && m[1]=="循环次数")
                        pair[k] := round
                    else if vars.Has(m[1])
                        pair[k] := vars[m[1]]
                    else
                        return -1
                }
            }
            if (!IsNumber(pair[1]) || !IsNumber(pair[2]))
                return -1
            x := Number(pair[1]), y := Number(pair[2])
            switch CmdEnumCompare(ops[i]) {
                case "大于": match := x>y
                case "大于等于": match := x>=y
                case "等于": match := x==y
                case "小于等于": match := x<=y
                case "小于": match := x<y
                case "不等于": match := x!=y
                default: return -1
            }
            if (match!=all)
                return match
        }
        return all
    }

    _TLChoice(cmd,d,vars) {
        if (cmd=="如果")
            return this._TLCondition(d,vars)==0 ? 2 : 1
        if (cmd=="如果Pro") {
            for i,row in d.MacroArr
                if this._TLCondition(d,vars,0,i)!=0
                    return i
            return d.MacroArr.Length+1
        }
        return 1
    }

    _TLLimit(d,cycles) {
        keep := CmdEnumZh(d.CondiType,CmdEnumCondiNames())=="继续条件"
        vars := Map()
        loop Min(cycles,1000) {
            test := this._TLCondition(d,vars,A_Index)
            if test==-1
                return -1
            if test!=keep
                return A_Index-1
        }
        return cycles<=1000 ? cycles : -1
    }
