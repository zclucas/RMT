    _TLResetPaths() {
        this._tlRatios := Map(), this._tlLinks := ""
        this._tlFirst := true
        this._tlLayouts := Map()
        if this.HasOwnProp("_tlRestoreRows")
            this.DeleteProp("_tlRestoreRows")
        this._tlPath := "r", this._tlViews := Map(), this._tlOpenInline := ""
        this._tlScopes := Map(), this._tlLife := false
        this._tlHooks := "", this._tlHookUndo := [], this._tlHookRedo := []
        this._tlTargetEdits := Map(), this._tlWrappedRows := ""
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
            readOnly:readOnly,blocks:[],time:0,segment:0,held:Map(),pos:0,low:0,high:0,parallel:0,
            control:"",incoming:Map(),forward:Map(),unsafe:false,keys:Map(),rev:this._tlRevision,stack:[]}
        if nodes.Length>=512
            j.templates := Map()
        if register
            this._tlScopes[path] := j
        return j
    }

    ; 根层按保留的节点 ID 查找已解析事件。只平移固定间隔与独立点击，
    ; 按下、松开、控制流及跨段事件仍按新上下文配对。
    _TLReuseEvent(j,node) {
        if j.HasOwnProp("wrap") || j.control!="" || j.segment || j.forward.Count || !j.previous.Has(node.id)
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

    ; 注释与区块边界只参与写回。正文沿用外层时钟、按键配对和分支名额。
    ; 到达第一条隐藏指令才建立位置表，普通大宏仍走原有的增量解析。
    _TLHiddenNode(j,node) {
        if !RegExMatch(node.text,"^(?:按键|间隔)_") {
            head := StrSplit(CmdStripCurPos(node.text),["_","|"],,2)[1]
            SplitSerialTextAndNumbers(GetCmdStr(head),&name,&num)
            cmd := GetCommandKey(name)
            if cmd=="注释" || cmd=="区块注释" {
                if !j.HasOwnProp("wrap") {
                    j.wrap := {roots:j.nodes,edges:[],stack:Map(),level:0,row:j.pos}
                    j.nodes := []
                    loop j.pos
                        j.nodes.Push(j.wrap.roots[A_Index])
                }
                w := j.wrap
                if !w.level
                    w.row++
                edge := {at:j.pos,raw:this._TLNodeCmd(node),row:w.level ? 0 : w.row,kind:"note"}
                w.edges.Push(edge)
                if cmd=="注释" || num=="" || InStr(head,"🚫")
                    return true
                serial := cmd num
                if w.stack.Has(serial) || w.level>=64
                    return true
                try d := this._TimelineConfig(j,cmd,num,GetCmdStr(head))
                catch
                    return true
                edge.kind := "open", edge.serial := serial, edge.original := d.BodyMacro
                w.stack[serial] := true, w.level++
                try {
                    if d.BodyMacro!="" {
                        for i,raw in SplitMacro(GetLangMacro(d.BodyMacro,1)) {
                            if node.children.Has(i)
                                child := node.children[i]
                            else {
                                if ++this._tlVisits>50000
                                    this._TLFail()
                                child := {id:node.id "b" i,text:raw,children:[]}
                            }
                            this._TLReadNode(j,child)
                        }
                    }
                } finally {
                    w.level--, w.stack.Delete(serial)
                    w.edges.Push({at:j.pos,kind:"close"})
                }
                return true
            }
        }
        if j.HasOwnProp("wrap") {
            if !j.wrap.level
                j.wrap.row++
            j.nodes.Push(node)
        }
        return false
    }

    _TLReadNode(j,node) {
        if this._TLHiddenNode(j,node)
            return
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
        } else if (b.mark=="up" && !j.HasOwnProp("inline"))
            j.incoming[b.identity] := b
        else if (b.identity && j.forward.Has(b.identity))
            b.mark := "repeat"
        if (b.mark=="random" || b.mark=="randvar" || b.HasOwnProp("low")) {
            j.low += b.low, j.high += b.high
        } else
            j.low += j.time-t, j.high += j.time-t
        if (b.HasOwnProp("stop") && b.stop)
            j.control := b.stop
        if (b.mark=="repeat" || (b.mark=="up" && !j.HasOwnProp("inline")) || b.kind=="unknown" || b.mark=="variable" || b.mark=="randvar" || b.HasOwnProp("unsafe"))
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
            || old.unsafe || old.segment || old.refs.Count || old.control!=""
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

    _TLChild(j,node,field,body,caption,slot:=0,branch:=0,readOnly:=false,inline:=false,target:="") {
        path := j.path "." j.pos "b" branch
        if (StrLen(path)>180 || this._tlScopes.Count>=4096)
            this._TLFail()
        group := branch && node.children.Length>=branch ? node.children[branch] : node
        if !readOnly && !j.readOnly && group!=node {
            cached := this._TLReuseChild(j,path,group,body,j.caption " › " caption,field,slot)
            if IsObject(cached) && cached.HasOwnProp("inline")==inline
                return cached
        }
        nodes := []
        if (body!="") {
            for i,raw in SplitMacro(GetLangMacro(body,1)) {
                if (++this._tlVisits>50000)
                    this._TLFail()
                if (!readOnly && group!=node && i<=group.children.Length)
                    nodes.Push(group.children[i])
                else
                    nodes.Push({id:"v" path "n" i,text:raw,children:[]})
            }
        }
        c := this._TLScope(path,nodes,j.configs,j.caption " › " caption,j.path,j.pos,field,slot,j.readOnly||readOnly)
        c.body := body
        if inline
            c.inline := true
        if IsObject(target) {
            c.targetItem := target
            c.targetTable := GetItemTableGlobal(target.ID)
            c.linkKey := "Macro." target.ID
        } else if !c.readOnly
            c.linkKey := this._TLSerial(this._TLNodeCmd(node)) "." field "." slot
        c.group := group==node && branch ? "" : group.id
        for child in nodes
            this._TLReadNode(c,child)
        this._TLFinish(c)
        return c
    }

    _TLTarget(d) {
        table := GetMacroTypeTargetTable(d.MacroType,d.Serial)
        if !table
            return ""
        i := GetItemIndexInTable(table,d.Serial)
        return i ? table.Items[i] : ""
    }

    ; 同一条目的触发和调用共用正文。目标从全局条目草稿读取，不能写进宏操作指令本身。
    _TLMacroAction(j,node,d) {
        trigger := d.CallType=="触发"
        if !trigger && d.CallType!="插入到当前宏"
            return this._TimelineAdd(j,node,"point",GetLang(d.CallType))
        label := GetLang(trigger ? "触发" : "调用")
        if !trigger
            label .= " ×" (IsInteger(d.InsertCount) ? d.InsertCount : VariableInputText("{" Trim(d.InsertCount,"{}") "}",true))
        b := this._TimelineAdd(j,node,"container",label,200,trigger ? "trigger" : "call")
        ; 写回校验及子层只需占位。禁止沿引用链继续构造子宏，包含互相引用的宏。
        if !j.HasOwnProp("nodes") || j.path!="r" || j.HasOwnProp("inline") || d.MacroType=="当前宏"
            return b
        target := this._TLTarget(d)
        if !IsObject(target) || IsMacroFirstCmdGraphStart(text := ItemMacroEditors.Text(target)) {
            b.label := "⚠ " label
            return b
        }
        if this.HasOwnProp("_tlOwner") && target==this._tlOwner
            return b
        caption := target.HasProp("Remark") && target.Remark!="" ? target.Remark : GetLang(d.MacroType) " " d.Index
        b.label .= " · " caption
        ; 超出子层解析上限时仍保留占位，避免继续推算出错误的主宏时长。
        try body := this._TLChild(j,node,"Macro",text,caption,0,1,false,true,target)
        catch ValueError {
            b.label := "⚠ " b.label
            return b
        }
        b.paths := [body.path], b.choice := 1, b.cycles := trigger || d.InsertCount!=0
        b.extra := 0, b.retry := -1, b.pauses := ""
        return b
    }

    _TLContainer(j,node,cmd,d) {
        serial := d.SerialStr
        if this._tlStack.Has(serial)
            return this._TimelineAdd(j,node,"unknown","↻ " serial,0,"recursive")
        this._tlStack[serial] := true
        try return this._TLInlineBlock(j,node,cmd,d)
        finally this._tlStack.Delete(serial)
    }

    ; 搜索、条件分支和循环仅在主宏提供临时轨道。子层独立配对，正文、次数和控制流不参与主轴计时。
    _TLInlineBlock(j,node,cmd,d) {
        inline := j.path=="r" && !j.HasOwnProp("inline")
        paths := [], label := GetLang(cmd), active := 1
        if cmd=="循环" {
            body := this._TLChild(j,node,"LoopBody",d.LoopBody,GetLang("循环体"),0,node.children.Length,false,inline)
            paths.Push(body.path)
            times := d.LoopCount, condition := CmdEnumZh(d.CondiType,CmdEnumCondiNames())
            if IsInteger(times) {
                count := times==-1 ? "∞" : times
                active := times!=0
            } else
                count := VariableInputText("{" Trim(times,"{}") "}",true)
            label .= " ×" count (condition!="无" ? " · " GetLang("条件") : "")
            tip := this._TLLoopTip(body,d,condition) " · " StrSplit(node.text,"|EH:",,2)[1]
        } else if cmd=="如果Pro" {
            for i,body in d.MacroArr {
                child := this._TLChild(j,node,"MacroArr",body,GetLang("条件") " " i,i,i,false,inline)
                paths.Push(child.path)
            }
            child := this._TLChild(j,node,"DefaultMacro",d.DefaultMacro,GetLang("默认"),0,paths.Length+1,false,inline)
            paths.Push(child.path)
            tip := ""
        } else {
            for i,field in ["TrueMacro","FalseMacro"] {
                caption := cmd=="如果" ? (i==1 ? "真" : "假") : (i==1 ? "成功" : "失败")
                child := this._TLChild(j,node,field,d.%field%,GetLang(caption),0,i,false,inline)
                paths.Push(child.path)
            }
            tip := cmd=="如果" ? "" : GetLang("次数") " " (d.SearchCount==-1 ? "∞" : d.SearchCount)
                . " · " GetLang("重试间隔") " " d.SearchInterval " ms"
        }
        b := this._TimelineAdd(j,node,"container",label,200,cmd=="循环" ? "loop" : "search")
        b.paths := paths, b.choice := 1, b.cycles := active, b.extra := 0
        b.retry := -1, b.pauses := "", b.inlineTip := this._TLToken(tip)
        return b
    }

    ; 只在悬停提示里汇总可确定的配置时长，不把搜索、条件等待等视觉占位算进结果。
    _TLLoopTip(body,d,condition) {
        tip := GetLang("指令") " " body.nodes.Length
        if condition!="无"
            tip .= " · " GetLang(condition) " " LoopData.GetCondiStr(d)
        for b in body.blocks {
            if this._TLInlineOwner(b) || b.HasOwnProp("paths") || b.HasOwnProp("unsafe") || b.kind=="unknown" || b.kind=="branch"
                || b.mark=="variable" || b.mark=="randvar" || (b.kind=="wait" && b.mark!="fixedWait" && b.mark!="randomWait")
                return tip " · " GetLang("未知耗时")
        }
        lo := body.low, hi := body.high, n := d.LoopCount
        tip .= " · " GetLang("循环体") " " (lo==hi ? hi : lo "~" hi) " ms"
        if condition=="无" && IsInteger(n) && n>1 && n<=0x7FFFFFFFFFFFFFFF//Max(1,hi)
            tip .= " ×" n " = " (lo==hi ? hi*n : (lo*n) "~" (hi*n)) " ms"
        return tip
    }

    _TLView(j,op,id,n,input) {
        if (op=="target") {
            b := j.index[id]
            if j.path!="r" || !b.HasOwnProp("paths") || (b.mark!="trigger" && b.mark!="call")
                this._TLFail()
            d := j.configs[this._TLSerial(b.raw)]
            table := GetMacroTypeTargetTable(d.MacroType,d.Serial)
            if (!table || !(i := GetItemIndexInTable(table,d.Serial)))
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
                for suffix in ["p","v","n"]
                    if this._tlViews.Has(key suffix)
                        this._tlViews.Delete(key suffix)
            } else if (input=="v" || input=="p" || input=="n")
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
        if this._TLWholeBlock(b) || b.HasOwnProp("dead") || b.pair || InStr(b.raw,"|EH:") || i<1 || start<0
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
        draft.%field% := GetLangMacro(this._TLJoin(this._TLWrapPlan(p).out),2)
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
            . "|" (j.HasOwnProp("inline") ? "" : j.HasOwnProp("replayLayout") ? "!" j.replayLayout : j.path=="r" && this.HasOwnProp("_tlRestoreRows") ? "!" this._tlRestoreRows : this._TLLayout(j.path)) "|" phases "|" this._TLToken(GetLang("中断宏"))
        for word in ["最小值","平均","最大值","转为固定","预览值","清除预览","重试间隔","超时","次数","展开","全部展开","其他分支","允许延长","对齐分支结束时间","转为本地","条件","默认","变量","编辑宏","前置等待","后置等待","跳过","失败","循环次数","全部收起"]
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
        if b.kind=="wait" || b.mark=="loop" || b.mark=="call" || b.mark=="trigger"
            return b.label
        if !IsSet(serial)
            serial := b.HasOwnProp("raw") ? this._TLSerial(b.raw) : ""
        if serial==""
            return b.label
        fields := StrSplit(StrSplit(b.raw,"|EH:",,2)[1],"_",,2)
        detail := b.kind=="gap" || b.count>1 ? b.label : b.key
        return (detail!="" ? detail " · " : "") GetCmdStr(fields[1]) (fields.Length>1 ? " · " fields[2] : "")
    }

    _TLDetails(b) {
        extra := "|" (b.HasOwnProp("low") ? b.low : 0) "|" (b.HasOwnProp("high") ? b.high : 0)
        if !b.HasOwnProp("paths")
            return extra "|"
        ; 同次数的不同循环可能显示相同文字。撤销重建树后按原序号和路径找回展开项。
        owner := this._TLInlineOwner(b) ? this._TLToken(this._TLSerial(b.raw)) : -1
        extra .= "|" b.choice ";" b.cycles ";" b.extra ";" b.retry ";" owner ";" b.pauses ";" (b.HasOwnProp("inlineTip") ? b.inlineTip : "")
        for path in b.paths {
            c := this._tlScopes[path]
            title := RegExReplace(c.caption,"^.* › ")
            extra .= ";" path "," this._TLToken(title) "," c.time "," (c.readOnly?1:0) "," c.segment
            if c.HasOwnProp("inline")
                continue
            for child in c.blocks {
                if child.kind=="gap"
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
