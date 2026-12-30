    ; E,修订,操作,块集合,起点,终点或参数,保持时间,预览序号(0=提交),游标,输入
    _TLEdit(parts) {
        if parts.Length>=9 && IsObject(this._tlEarly) && parts[2]==this._tlEarly.rev
            return this._TLEarlyEdge(this._tlEarly,parts)
        if (parts.Length<9 || !this._TLCurrent(parts[2]))
            return
        if this._tlBusy {
            if !parts[8]
                SetTimer(ObjBindMethod(this,"_TLEdit",parts),-30)
            return
        }
        this._tlBusy := true
        rev := parts[2], token := parts[8], op := parts[3]
        branch := parts.HasOwnProp("localPath") ? parts.localPath : ""
        try {
            if branch!="" && (!this._TLActiveBranch(branch) || this._tlScopes[branch].readOnly)
                return
            if op=="cancelCut"
                return this._TLClearCut()
            if (op=="prefs") {
                if parts.Length>=10 && parts[10]=="mode" {
                    if RegExMatch(parts[5],"^[02]$")
                        CfgWrite(this._tlEditMode := Integer(parts[5]),SettingFile,SettingSection,"TimelineEditMode")
                } else
                    CfgWrite(parts[5],SettingFile,SettingSection,"TimelineSnap")
                return
            }
            if (this.DebugItemID || this.CurrentItemID || this.RecordMacroCon.Value || this._undoBatch)
                this._TLFail()
            if (op=="picker")
                return this._TLChooseKey(rev,branch)
            job := branch=="" ? this._tlModel : this._tlScopes[branch]
            ids := parts[4]=="" ? [""] : StrSplit(parts[4],":",,2)
            parts[4] := ids[1], locked := ids.Length==2 ? ids[2] : ""
            if InStr(parts[4],"+") && RegExMatch(op,"^(left|right|resize|disable)$")
                this._TLFail()
            hook := job.HasOwnProp("hooks")
            if branch!="" && (op=="navigate" || op=="view" || op=="life")
                this._TLFail()
            if hook && (op=="undo" || op=="redo") {
                src := op=="undo" ? this._tlHookUndo : this._tlHookRedo
                dst := op=="undo" ? this._tlHookRedo : this._tlHookUndo
                if src.Length {
                    dst.Push(this._tlHooks), this._tlHooks := src.Pop()
                    this._SetDirty(true)
                    this._ScheduleTimeline()
                }
                return
            }
            if (op=="undo" || op=="redo") {
                if (op=="undo")
                    this.Undo(Integer(parts[9]))
                else
                    this.Redo(Integer(parts[9]))
                return
            }
            if hook && op!="life" {
                if !RegExMatch(op,"^(copy|cut|delete|editWait|waitCommand|blockCommand|swapBlocks|atomMove|move|left|right|gap|lead|downEdge|upEdge|lower|upper|fixed|retry|waitSize|waitLow|waitHigh)$")
                    this._TLFail()
                part := ""
                for id in StrSplit(parts[4],"+") {
                    if !job.hooks.Has(id) || (IsObject(part) && part!=job.hooks[id])
                        this._TLFail()
                    part := job.hooks[id]
                }
                job := part
                if locked!=""
                    this._TLFail("轨道已锁定")
                if !RegExMatch(op,"^(copy|cut|delete|swapBlocks|blockCommand|editWait|waitCommand)$")
                    parts[5] := Integer(parts[5])-part.offset
                if RegExMatch(op,"^(atomMove|move|left|right|gap|lead|downEdge|upEdge)$")
                    parts[6] := Integer(parts[6])-part.offset
                if parts[5]<0 || parts[6]<0
                    this._TLFail()
            }
            if op=="navigate" && IsObject(this._tlPendingCut) && this._tlPendingCut.source.path==job.path
                this._tlPendingCut.locked := locked
            if (op=="target" || op=="navigate" || op=="view" || op=="life")
                return this._TLView(job,op,parts[4],Integer(parts[5]),parts.Length>=10 ? parts[10] : "")
            if job.readOnly
                this._TLFail()
            a := Integer(parts[5]), z := Integer(parts[6])
            input := parts.Length>=10 ? parts[10] : ""
            if op=="right" || op=="paste" {
                job.roomEnd := 0x1FFFFFFFFFFFFFFF
                if RegExMatch(input,"^room~([0-9]+)~(.*)$",&room) {
                    job.roomEnd := Max(0,Integer(room[1])-(hook ? job.offset : 0))
                    input := room[2]
                }
            }
            pasteMode := op=="paste"
            if (op=="copy" || op=="cut" || pasteMode || op=="range") {
                if !pasteMode
                    return this._TLRangeAction(job,parts[4],a,z,Integer(parts[7]),input,locked)
                try clipText := A_Clipboard
                catch
                    this._TLFail("读取剪贴板失败，请重试")
                p := this._TLPastePending(job,clipText,a)
                destination := p, op := "range"
            }
            if (op=="addKey") {
                if !this._TLValidClickKey(input)
                    this._TLFail()
                input := GetLang("按键") "_" input "_" GetLang("点击") "_100", op := "add"
            }
            if (op=="wait")
                input := GetLang("间隔") "_" Integer(input), op := "add"
            if (op=="add" && (input=="" || StrLen(input)>2048 || RegExMatch(input,"[，,\r\n⫶]")))
                this._TLFail()
            if hook && op=="move" && job.index.Has(parts[4]) && !this._TLCan(job,job.index[parts[4]])
                p := this._TLHookShift(job,parts[4],a,Integer(parts[7]))
            else if (op=="drop")
                p := this._TLDrop(job,parts[4],a,z,Integer(parts[7]),input,token)
            else if op=="editWait"
                return this._TLOpenWaitEditor(job,parts[4],rev,Integer(parts[9]))
            else if op=="waitCommand"
                p := this._TLSetWaitCommand(job,parts[4],input)
            else if op=="swapBlocks"
                p := this._TLSwapBlocks(job,parts[4])
            else if op=="atomMove"
                p := this._TLAtomMove(job,parts[4],a,input,token,locked)
            else if op=="delete"
                p := this._TLRemove(job,parts[4],Integer(parts[7]))
            else if op=="blockCommand" {
                p := this._TLBlockCommand(job,parts[4],input,Integer(parts[7]),locked)
                if !IsObject(p)
                    return
            }
            else if op!="range"
                p := this._TLInteractivePlan(job,op,parts[4],a,z,Integer(parts[7]),input)
            if (op!="range" && locked!="") {
                if (op=="drop" || op=="lower" || op=="upper" || op=="fixed" || p.HasOwnProp("note"))
                    this._TLFail("轨道已锁定")
                this._TLLockCheck(p,locked)
            }
            if token && !hook && p.job.path=="r"
                this._TLGuardInline(p)
            if (p.HasOwnProp("note") && token)
                return this._TLFeedback(rev,token,1,"","",branch)
            if token {
                level := (p.affected || p.writes.Count || !p.keep) ? 1 : 0
                preview := ""
                if !hook && RegExMatch(op,"^(gap|lower|upper)$")
                    try preview := this._TLDragProjection(p,locked)
                this._TLFeedback(rev,token,level,"",preview,branch)
                return
            }
            if RegExMatch(op,"^(delete|waitCommand|left|right|move|atomMove|gap|lead|resize|swapBlocks|downEdge|upEdge|lower|upper|fixed|retry)$")
                || (op=="drop" && p.HasOwnProp("op") && p.op=="atomMove")
                || (op=="blockCommand" && input=="delete")
                this._TLCompactWaits(p,locked)
            else if (pasteMode && p.op!="cut") || op=="add" || (op=="drop" && !p.HasOwnProp("subPlans"))
                this._TLCompactRandomWaits(p,locked)
            message := p.HasOwnProp("note") ? p.note : ""
            if hook {
                if message!="" && !RmtDialog.Confirm(message,GetLang("生命周期"))
                    return
                if this._TLCurrent(rev) {
                    this._TLHookCommit(p,Integer(parts[9]))
                }
                return
            }
            if p.HasOwnProp("cutSource") {
                ; 两层的写回合并到同一个根计划，确认、历史和失败回退均只执行一次。
                src := p.DeleteProp("cutSource")
                if p.job.path=="r" {
                    p.cutDestination := true
                    p := this._TLFold(Map("r",p,src.job.path,src))
                } else
                    p := this._TLLocal(p,&message,src)
            } else if (p.job.HasOwnProp("path") && p.job.path!="r") {
                p := this._TLLocal(p,&message)
            }
            if pasteMode
                this._TLPasteLocks(destination,locked,src ?? "")
            if message!="" && !pasteMode {
                if !RmtDialog.Confirm(message,GetLang("时间轴"))
                    return
            }
            if (!this._TLCurrent(rev) || this.RecordMacroCon.Value || this.DebugItemID || this.CurrentItemID)
                return
            this._TLCommit(p,Integer(parts[9]))
            if pasteMode && this.HasOwnProp("_tlPendingCut") && IsObject(this._tlPendingCut)
                this._TLClearCut()
        } catch as err {
            if !(err is ValueError)
                try RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
            this._TLFeedback(rev,token,2,err is ValueError ? err.Message : GetLang("无法安全转换"),"",branch)
        } finally {
            this._tlBusy := false
            if (!token && this._TLCurrent(rev))
                try this._TLReply(branch,"TL_DONE",rev)
        }
    }

    _TLEarlyEdge(job,parts) {
        token := parts[8], rev := job.rev
        if this._tlBusy {
            if !token
                SetTimer(ObjBindMethod(this,"_TLEdit",parts),-30)
            return
        }
        this._tlBusy := true
        try {
            id := parts[4], op := parts[3]
            if !this._TLSpanCurrent(job) || this.DebugItemID || this.CurrentItemID || this.RecordMacroCon.Value
                || this._undoBatch || (!parts[7] && op!="right")
                || !job.index.Has(id) || !job.index[id].HasOwnProp("edges")
                || !(job.index[id].edges & (op=="left" ? 32 : op=="right" ? 64 : 0))
                this._TLFail()
            job.roomEnd := parts.Length>=10 && RegExMatch(parts[10],"^room~([0-9]+)~",&room) ? Integer(room[1]) : 0x1FFFFFFFFFFFFFFF
            p := this._TLInteractivePlan(job,op,id,Integer(parts[5]),Integer(parts[6]),Integer(parts[7]))
            if token {
                this.ui.Update("MacroTimeline","TL_RESULT",rev "|" token "|0|" p.focus.start "–" p.focus.finish " ms")
                return
            }
            tree := this.MacroTreeViewCon
            offset := job.HasOwnProp("offset") ? job.offset : 0
            for i,n in job.nodes
                if tree.roots[offset+i]!=n || !(n.text==job.raw[i]) || n.debugBp || n.children.Length
                    this._TLFail()
            ; 历史必须保存整棵树，不能用前缀替代未加载的尾部。
            this._TLCommitSpan(p,Integer(parts[9]),this._TLEarlySnapshot(Integer(parts[9])))
        } catch as err {
            if !(err is ValueError)
                try RMTLogUi("时间轴",err.Message " " err.Line,RMT_LV_WARN)
            if this._TLSpanCurrent(job)
                this.ui.Update("MacroTimeline","TL_RESULT",rev "|" token "|2|" this._TimelineField(err is ValueError ? err.Message : GetLang("无法安全转换")))
        } finally {
            this._tlBusy := false
            if !token && this._TLSpanCurrent(job)
                try this.ui.Update("MacroTimeline","TL_DONE",rev)
        }
    }

    _TLEarlySnapshot(cursor) {
        ; 普通长宏合并断点、选择和正文采集。存在分支或需要显示名转换时保留完整快照路径。
        text := "", picks := [], known := Map()
        for i,n in this.MacroTreeViewCon.roots {
            if n.children.Length || n.debugBp
                return this._TLHistory(this._CaptureUndoSnapshot(false,true),cursor)
            if !known.Has(n.text) {
                if !RegExMatch(n.text,"^(间隔_[0-9]+|按键_[a-zA-Z0-9]_(按下|松开|点击_[0-9]+))$")
                    return this._TLHistory(this._CaptureUndoSnapshot(false,true),cursor)
                if known.Count<2048
                    known[n.text] := true
            }
            text .= (i==1 ? "" : ",") n.text
            if this.MultiSelectItems.Has(n.id)
                picks.Push(i)
        }
        return {root:text,data:Map(),captureData:false,bp:"",view:Map(),
            timeline:{picks:picks,auto:this._tlAuto.Clone(),cursor:cursor,layout:this._TLLayout("r"),ratios:this._tlRatios,links:this._tlLinks}}
    }

    _TLSpanCurrent(job) {
        return job.HasOwnProp("partial") ? this._tlEarly==job && this._tlRevision==job.rev
            && !this._closed && this._tlVisible && !this._sideMode && this.EditModeCon.Value==1
            : this._TLCurrent(job.rev) && job==this._tlModel
    }

    _TLClearCut() {
        this._tlPendingCut := ""
        this.ui.Update("MacroTimeline","TL_CUT","")
    }

    _TLWriteClip(text) {
        try A_Clipboard := text
        catch
            this._TLFail("复制到剪贴板失败，请重试")
        if this.HasOwnProp("_tlPendingCut") && IsObject(this._tlPendingCut)
            this._TLClearCut()
    }

    _TLCurrent(rev) {
        return !this._closed && !this._sideMode && this._tlVisible && this._tlRevision==rev
            && IsObject(this._tlModel) && this._tlModel.rev==rev && this.EditModeCon.Value==1
    }

    ; 拖动期间只解析候选按键和间隔，不改树、不写配置。分页宏没有完整上下文，沿用局部预览。
    _TLDragProjection(p,locked) {
        if p.job.segment || p.job.HasOwnProp("partial") || p.job.HasOwnProp("directory")
            return ""
        if p.HasOwnProp("localSpan") {
            span := p
            p := this._TLBase(span.job,span.op)
            p.out[span.i] := span.keyRaw, p.out[span.k] := span.gapRaw
        }
        if !p.HasOwnProp("out")
            return ""
        for b in p.job.blocks
            if b.kind!="gap" && b.kind!="key" && b.kind!="mouse" && b.kind!="joy"
                return ""
        this._TLCompactWaits(p,locked)
        src := Map()
        for from,to in p.mapped
            src[to] := from
        if p.HasOwnProp("rowSources")
            for to,from in p.rowSources
                src[to] := from
        check := {blocks:[],held:Map(),configs:p.job.configs.Clone(),time:0,segment:0,templates:Map()}
        if p.job.HasOwnProp("inline")
            check.inline := true
        for serial,data in p.writes
            check.configs[serial] := data
        for i,raw in p.out {
            check.pos := i
            this._TimelineParse(check,{id:i,text:raw,children:[]})
        }
        this._TLMarkHeld(check)
        data := ""
        for b in check.blocks {
            old := src.Has(b.id) ? p.job.source[src[b.id]].id : ""
            flags := (b.HasOwnProp("lowVar") && b.lowVar ? 128 : 0) + (b.HasOwnProp("highVar") && b.highVar ? 256 : 0)
            data .= (data=="" ? "" : ";") old "," b.kind "," b.start "," b.finish "," b.mark "," flags
                . "," (b.HasOwnProp("low") ? b.low : 0) "," (b.HasOwnProp("high") ? b.high : 0)
                . "," b.count "," b.hold "," b.pause
        }
        return data
    }

    _TLFeedback(rev,token,level,message,preview:="",branch:="") {
        if this._TLCurrent(rev)
            this._TLReply(branch,"TL_RESULT",rev "|" token "|" level "|" this._TimelineField(message) (preview!="" ? "|" preview : ""))
    }

    _TLHistory(snap,cursor:=0) {
        tree := this.MacroTreeViewCon
        if !snap.HasOwnProp("bp")
            snap.bp := this.GetTreeBreakpoints()
        snap.timeline := {picks:[],path:this._tlPath,auto:this._tlAuto.Clone(),cursor:cursor,layout:this._TLLayout("r"),ratios:this._tlRatios,links:this._tlLinks}
        for i,node in tree.roots
            if this.MultiSelectItems.Has(node.id)
                snap.timeline.picks.Push(i)
        if this._tlPath!="r" && this._tlScopes.Has(this._tlPath) {
            localView := {picks:[],lanes:Map(),layout:this._TLLayout(this._tlPath)}
            for i,node in this._tlScopes[this._tlPath].nodes
                if this.MultiSelectItems.Has(node.id)
                    localView.picks.Push(i)
            snap.timeline.localView := localView
        }
        return snap
    }

    _TLRestore(state) {
        if state.HasOwnProp("path")
            this._tlPath := state.path
        this._tlLocalSelection := state.HasOwnProp("localView") ? state.localView : ""
        if state.HasOwnProp("links")
            this._tlLinks := state.links
        if state.HasOwnProp("ratios")
            this._tlRatios := state.ratios
        if state.HasOwnProp("layout") {
            this._tlRestoreRows := state.layout
            this._tlRemap := Map()
        }
        this._tlAuto := state.auto
        this._tlAutoRoot := this._tlAuto.Count ? this.GetTreeMacroStr(0) : ""
        this._tlSeek := state.cursor
        picks := ""
        this._tlLanes := Map()
        this.CurItemID := 0
        this.ClearMultiSelection()
        for i in state.picks {
            if i>this.MacroTreeViewCon.roots.Length
                continue
            id := this.MacroTreeViewCon.roots[i].id
            picks .= "|" id
            if !this.CurItemID {
                this.CurItemID := id
                this.SetSingleMultiSelection(id)
                this.MacroTreeViewCon.Modify(id,"Select")
            } else
                this.SetMultiSelected(id,true)
        }
        this._tlPicks := picks
    }

    _TLJoin(items) {
        text := ""
        for item in items
            text .= (text=="" ? "" : ",") item
        return text
    }

    ; 同一序号只有一份配置。只有带原快照的键允许覆盖，新编号仍须确认未被占用。
    _TLStoreConfigs(p,saved,originals:=unset) {
        saved.files := RmtPaths.PathMap()
        for key,d in p.writes {
            SplitSerialTextAndNumbers(key,&cmd,&num)
            configPath := RmtPaths.Clean(MySoftData.DataFileMap[cmd])
            cache := MySoftData.DataCacheMap
            existing := IsSet(originals) && originals.Has(key)
            if existing {
                current := this._TimelineConfig({configs:Map()},cmd,num,key)
                if !(JSON.stringify(current,0)==originals[key])
                    this._TLFail()
            } else if (cache.Has(key) || ReadCommandConfig(configPath,key,cmd)!="")
                this._TLFail()
            if !saved.files.Has(configPath)
                saved.files[configPath] := {dirty:Cfg_Dirty.Has(configPath),flushed:false}
            saved.Push({file:configPath,key:key,old:CfgRead(configPath,SettingSection,key,""),cached:cache.Get(key,"")})
            SaveMacroCMDData(d)
            if (CfgRead(configPath,SettingSection,key,"")=="")
                this._TLFail()
        }
    }

    _TLUndoConfigs(saved) {
        for entry in saved {
            if IsObject(entry.cached)
                MySoftData.DataCacheMap[entry.key] := entry.cached
            else if MySoftData.DataCacheMap.Has(entry.key)
                MySoftData.DataCacheMap.Delete(entry.key)
            if entry.old!=""
                CfgWrite(entry.old,entry.file,SettingSection,entry.key)
            else
                CfgDelete(entry.file,SettingSection,entry.key)
        }
        if Cfg_BatchDepth || !saved.HasOwnProp("files")
            return
        for file,state in saved.files {
            if state.flushed {
                ; 已经落盘的文件补偿写回。再次失败时保留脏标记交给配置中心重试。
                try Cfg_FlushFile(file)
                catch as err
                    try RMTLogUi("时间轴",err.Message,RMT_LV_ERROR)
            } else if !state.dirty {
                if Cfg_Dirty.Has(file)
                    Cfg_Dirty.Delete(file)
                if Cfg_Cache.Has(file)
                    Cfg_Cache.Delete(file)
            }
        }
    }

    _TLPlainKey(raw) => RegExMatch(raw,"^[^_0-9▶⭐🚫]+_[a-zA-Z0-9]+_[^_]+_[0-9]+$")

    ; 分页独立点击调右端只改一行；左端调整相邻固定等待，维持结束位置。
    _TLInteractivePlan(job,op,id,a,z,keep,input:="") {
        if (keep || op=="right") && (op=="right" || op=="left") && job.path=="r" && !job.unsafe && !job.HasOwnProp("wrap")
            && !job.segment && !job.configs.Count && !job.axisExit.Count
            && job.index.Has(id) && a>=0 && z>a && z<=0x1FFFFFFFFFFFFFFF {
            b := job.index[id], right := op=="right"
            i := job.order[id], k := i+(right ? 1 : -1)
            g := k>=1 && k<=job.raw.Length ? job.source.Get(k,"") : ""
            if right && job.HasOwnProp("partial") && b.kind=="key" && !b.pair && b.count==1 && a==b.start
                && b.hold>0 && z-a<=2147483647 && this._TLCan(job,b) && this._TLPlainKey(b.raw) {
                focus := b.Clone(), focus.finish := z, focus.hold := z-a
                delta := !keep && z<b.finish ? 0 : z-b.finish-this._TLExpansion(job,b.finish,z)
                if delta && IsObject(g) && g.kind=="gap" && g.mark=="" && this._TLPlain(g.raw)
                    && g.start==b.finish && g.hold>delta && g.hold-delta<=2147483647 {
                    wait := g.hold-delta
                    return {job:job,op:op,focus:focus,keep:true,affected:0,impacts:"",writes:Map(),localSpan:true,
                        i:i,k:k,keyRaw:this._TLKey({job:job},focus,"点击"),gapRaw:this._TLDuration({},g,wait),wait:wait}
                }
                if delta
                    this._TLFail("时间轴正在加载，请稍候")
                return {job:job,op:op,focus:focus,keep:true,affected:0,impacts:"",writes:Map(),
                    localSpan:true,i:i,k:0,keyRaw:this._TLKey({job:job},focus,"点击")}
            }
            nearWait := IsObject(g) && (job.HasOwnProp("partial") ? false
                : (k>1 && k-1!=i && this._TLPlainWaitMs(job.raw[k-1],&ms))
                    || (k<job.raw.Length && k+1!=i && this._TLPlainWaitMs(job.raw[k+1],&ms)))
            if IsObject(g) && g.kind=="gap" && g.mark=="" && this._TLPlain(g.raw) && !nearWait
                && !right
                && b.kind=="key" && !b.pair && b.count==1 && b.hold>0 && this._TLCan(job,b)
                && this._TLPlainKey(b.raw)
                && z==b.finish && (a>g.start || (job.HasOwnProp("partial") && a==g.start)) && g.finish==b.start
                && !this._bpStr && !this.MacroTreeViewCon.IsBreakPoint(id) && !this.MacroTreeViewCon.IsBreakPoint(g.id) {
                focus := b.Clone(), focus.start := a, focus.finish := z, focus.hold := z-a
                wait := a-g.start
                keyRaw := this._TLKey({job:job},focus,"点击"), gapRaw := this._TLDuration({},g,wait)
                check := {blocks:[],time:0,segment:0,held:Map(),configs:Map()}
                this._TimelineParse(check,{id:id,text:keyRaw})
                this._TimelineParse(check,{id:g.id,text:gapRaw})
                if check.blocks[1].identity!=b.identity || check.blocks[1].hold!=z-a || check.blocks[2].hold!=wait
                    this._TLFail()
                return {job:job,op:op,focus:focus,keep:true,affected:0,impacts:"",writes:Map(),
                    localSpan:true,i:i,k:k,keyRaw:keyRaw,gapRaw:gapRaw,wait:wait}
            }
        }
        if job.HasOwnProp("partial")
            this._TLFail()
        return this._TLPlan(job,op,id,a,z,keep,input)
    }

    ; 大宏的相邻调边不改变节点顺序。共享未改动的 512 条正文块，
    ; 块数组同时标识快照版本。切换模式或投影失效时仍可还原完整正文。
    _TLChunk(raw,part) {
        start := (part-1)*512, text := ""
        loop Min(512,raw.Length-start)
            text .= (A_Index==1 ? "" : ",") raw[start+A_Index]
        return {text:text}
    }

    class SpanSnapshot {
        root {
            get {
                text := ""
                for part in this.chunks
                    text .= (A_Index==1 ? "" : ",") part.text
                return text
            }
        }
    }

    _TLSpanSnapshot(job,i,k,picks,cursor) {
        if !job.HasOwnProp("chunks") {
            chunks := []
            loop Ceil(job.raw.Length/512)
                chunks.Push(this._TLChunk(job.raw,A_Index))
            job.chunks := chunks
        }
        snap := MacroEditGui.SpanSnapshot()
        snap.chunks := job.chunks
        snap.data := Map(), snap.captureData := false, snap.bp := "", snap.view := Map()
        snap.timeline := {picks:picks,auto:this._tlAuto.Clone(),cursor:cursor,layout:this._TLLayout("r"),ratios:this._tlRatios,links:this._tlLinks}
        triples := this._TLCaptureClickTriples()
        if triples.Length
            snap.clickTriples := triples
        b := job.source[i], g := job.source[k]
        snap.span := {i:i,k:k,keyRaw:b.raw,gapRaw:g.raw,wait:g.hold,
            focus:{start:b.start,finish:b.finish,hold:b.hold}}
        return snap
    }

    _TLSpanSelection(job) {
        roots := this.MacroTreeViewCon.roots
        if roots.Length!=job.raw.Length
            return false
        picks := [], baseId := job.order.idBase
        for i,n in roots {
            if n.children.Length || n.debugBp || !(n.text==job.raw[i]) || !(n.id==("n" (baseId+i)))
                return false
            if this.MultiSelectItems.Has(n.id)
                picks.Push(i)
        }
        return picks
    }

    _TLSpanInverse(snap,cursor:=-1) {
        job := this._tlModel
        if !(snap is MacroEditGui.SpanSnapshot) || !IsObject(job) || !job.HasOwnProp("chunks")
            || snap.timeline.layout!=this._TLLayout("r") || job.chunks!=snap.expected || !this._TLSpanCurrent(job) || this._bpStr!=""
            || this.DebugItemID || this.CurrentItemID
            return false
        picks := this._TLSpanSelection(job)
        if !IsObject(picks) || !this._TLSpanCurrent(job)
            return false
        inverse := this._TLSpanSnapshot(job,snap.span.i,snap.span.k,picks,cursor>=0 ? cursor : snap.timeline.cursor)
        inverse.expected := snap.chunks
        return inverse
    }

    _TLCommitSpan(p,cursor,original,replay:="") {
        tree := this.MacroTreeViewCon, job := p.job, b := job.source[p.i], g := p.k ? job.source[p.k] : ""
        if original.bp!="" || !this._TLSpanCurrent(job)
            this._TLFail()
        if p.keyRaw==b.raw && (!p.k || p.gapRaw==g.raw)
            return
        oldCritical := A_IsCritical
        Critical("On")
        try {
            tree.Modify(b.id,"",p.keyRaw)
            if p.k
                tree.Modify(g.id,"",p.gapRaw)
            this._TLRefreshClickTriple(b.id)
            if tree.GetText(b.id)!=p.keyRaw || (p.k && tree.GetText(g.id)!=p.gapRaw)
                this._TLFail()
        } catch as err {
            this.InitTreeView(original.root,false,original.view)
            if original.HasOwnProp("clickTriples")
                this._TLApplyClickTriples(original.clickTriples)
            this._TLRestore(original.timeline)
            throw err
        } finally Critical(oldCritical)
        ; 旧计划持有旧修订号，重复提交必须失效。
        next := job.Clone(), next.rev := ++this._tlRevision
        b.raw := next.raw[p.i] := p.keyRaw
        b.start := p.focus.start, b.finish := p.focus.finish, b.hold := p.focus.hold
        if p.k {
            g.raw := next.raw[p.k] := p.gapRaw
            if p.k>p.i
                g.start := b.finish, g.finish := b.finish+p.wait
            else
                g.finish := b.start
            g.hold := p.wait, g.label := p.wait " ms"
        }
        spanPacket := job.rev "|" next.rev "|" b.id "|" (p.k ? g.id : "") "|" b.start "|" b.finish
            . (p.k ? "|" g.start "|" g.finish : "|0|0") "|" cursor
            . "|" this._TLTreeField(b) "|" (p.k ? this._TLTreeField(g) : "")
        partial := job.HasOwnProp("partial")
        if partial
            this._tlEarly := next
        else
            this._tlScopes["r"] := this._tlModel := next
        if IsObject(replay)
            next.chunks := replay.chunks
        else {
            if original is MacroEditGui.SpanSnapshot {
                next.chunks := original.chunks.Clone()
                first := Ceil(p.i/512), second := Ceil(p.k/512)
                next.chunks[first] := this._TLChunk(next.raw,first)
                if first!=second
                    next.chunks[second] := this._TLChunk(next.raw,second)
                original.expected := next.chunks
            } else if next.HasOwnProp("chunks")
                next.DeleteProp("chunks")
            this._undoStack.Push(original)
            if this._undoStack.Length>100
                this._undoStack.RemoveAt(1)
            this._redoStack := []
        }
        try {
            if IsObject(replay) {
                this._treeExport := ""
                tree.Unselect()
                this._TLRestore(replay.timeline)
                if this.HasOwnProp("_tlRestoreRows")
                    this.DeleteProp("_tlRestoreRows")
                this._tlSeek := -1
                this.ui.Update("MacroTimeline","TL_SPAN",spanPacket)
                this.ui.Update("MacroTimeline","TL_SELECT",next.rev "|+" this._tlPicks)
                this._tlPicks := ""
                this._ScheduleMinimapRefresh(false)
                return
            }
            this._SetDirty(true)
            this._SyncUndoBtns()
            this._tlAutoRoot := this._tlAuto.Count ? this._TLJoin(next.raw) : ""
            this.CurItemID := b.id
            this.SetSingleMultiSelection(b.id)
            tree.Modify(b.id,"Select")
            this.ui.Update("MacroTimeline","TL_SPAN",spanPacket)
            this._ScheduleMinimapRefresh(false)
            if partial {
                this._tlFirst := !job.HasOwnProp("offset")
                this._ScheduleTimeline()
            }
        } catch as err {
            try RMTLogUi("时间轴",err.Message,RMT_LV_WARN)
            this._ScheduleTimeline()
        }
    }

    ; 保留前后未变的根节点及其分支，只替换中间连续变化的卡片。
    _TLRefreshRoots(p,view) {
        tree := this.MacroTreeViewCon, prev := p.job.raw, next := p.out
        if tree._redrawSuspended || tree._suppressRender || tree._rendering || tree._splitRenderPending
            return false
        head := 0, tail := 0, limit := Min(prev.Length,next.Length)
        while head<limit && prev[head+1]==next[head+1] && p.mapped.Get(head+1,head+1)==head+1
            head++
        while head+tail<limit && prev[prev.Length-tail]==next[next.Length-tail]
            && p.mapped.Get(prev.Length-tail,next.Length-tail)==next.Length-tail
            tail++
        if !head && !tail
            return false
        remove := prev.Length-head-tail, insert := next.Length-head-tail
        ; 只修改引用宏正文时，主树连同末条节点均未变动。
        if !remove && !insert
            return true
        this.ResetDebugState()
        this.ClearMultiSelection()
        start := head<prev.Length ? tree._FlatIndexOf(tree.roots[head+1].id) : -1
        oldRows := [], cards := [], updates := []
        loop remove
            tree._CollectSplitRows(tree.roots[head+A_Index],&oldRows)
        for row in oldRows
            updates.Push({ControlName:tree.treeName,PropertyName:"RemoveItem",Value:row.HasOwnProp("true") ? tree._SplitTag(row) : row.id})
        tree._redrawSuspended := true
        try {
            loop remove
                tree._RemoveRecursive(tree.roots[head+A_Index])
            if remove
                tree.roots.RemoveAt(head+1,remove)
            oldCount := tree.roots.Length
            loop insert {
                cmd := CmdStripCurPos(next[head+A_Index])
                if GetCommandKey(GetCmdOnlyText(StrSplit(cmd,"_",,2)[1]))=="区块注释"
                    cmd := GetLangCmd(cmd,1)
                id := tree.Add(MySoftData.FormatCmdJoyDisplay(cmd),0,this.GetCmdIconStr(cmd))
                this.TreeAddBranch(id,cmd)
            }
            if insert
                tree._MoveAppendedRoots(head+1,oldCount)
            else
                tree._ReindexFrom(tree.roots,head+1)
            this._SyncBranchView(tree.roots,view,true)
            this._ApplyBreakpoints(this._bpStr)
            this.LastItemID := tree.roots.Length ? tree.roots[-1].id : 0
        } finally tree._redrawSuspended := false
        if start<0
            start := tree._FlatIndexOf(tree.roots[head+1].id)
        loop insert
            tree._AppendVisibleCards(tree.roots[head+A_Index],0,&cards,start)
        tree._BatchPushCards(cards,start,updates)
        if Mod(cards.Length-oldRows.Length,2)
            tree._RefreshRowStripes(start+cards.Length)
        return true
    }

    ; 只保留本次编辑中的原始比例，按源位置迁移。快照持有旧表，不原地改写。
    _TLRemapRatios(p,merged) {
        tables := this._tlRatios.Clone()
        this._TLUpdateRatioTable(tables,p,merged)
        if p.HasOwnProp("subPlans") {
            for path,part in p.subPlans
                this._TLUpdateRatioTable(tables,part,"")
        }
        this._tlRatios := tables
    }

    _TLUpdateRatioTable(tables,p,merged) {
        path := p.job.HasOwnProp("targetItem") ? p.job.linkKey : p.job.path
        if !tables.Has(path) && !p.HasOwnProp("ratio")
            return
        next := Map()
        for i,basis in tables.Get(path,Map()) {
            if !p.mapped.Has(i) || p.job.raw[i]!=basis.raw
                continue
            k := p.mapped[i]
            if p.out[k]==basis.raw && (!IsObject(merged) || merged.Has(k))
                next[IsObject(merged) ? merged[k] : k] := basis
        }
        if p.HasOwnProp("ratio") && p.mapped.Has(p.ratio.pos) {
            k := p.mapped[p.ratio.pos]
            if !IsObject(merged) || merged.Has(k)
                next[IsObject(merged) ? merged[k] : k] := {raw:p.out[k],hold:p.ratio.hold,pause:p.ratio.pause}
        }
        tables[path] := next
    }

    ; 只按本次提交的节点序号保存配对与连点，不改变宏文本。手工改写宏后旧映射失效。
    _TLCollectLinks(p) {
        links := {pairs:Map(),runs:Map()}, job := p.job
        for b in job.blocks {
            if !b.identity || !job.order.Has(b.id)
                continue
            i := job.order[b.id], k := p.mapped.Get(i,0)
            if !k
                continue
            if b.pair && job.order.Has(b.pair) && (stop := p.mapped.Get(job.order[b.pair],0))>k
                links.pairs[k] := stop
            if b.count>1 && (b.HasOwnProp("members") || p.out[k]!=job.raw[i])
                links.runs[k] := b
        }
        ; 剪切收拢后，粘贴选区的位置已随正文更新。
        if p.HasOwnProp("pasteRuns")
            for ordinal,group in p.pasteRuns
                links.runs[p.picks[ordinal]] := group
        starts := Map()
        if p.HasOwnProp("events") {
            for e in p.events {
                if !e.HasOwnProp("index") || !e.b.identity || e.b.start==e.b.finish
                    continue
                if !e.up {
                    starts[e.b] := e.index
                    if e.b.HasOwnProp("run")
                        links.runs[e.index] := e.b.run
                } else if starts.Has(e.b)
                    links.pairs[starts[e.b]] := e.index
            }
        }
        return links
    }

    ; 子层按容器序号和分支保存本次编辑的配对。多处引用同一正文时展示同一组连点。
    _TLCommitLinks(p,links,merged,roots) {
        result := p.job.HasOwnProp("wrap") ? this._TLMapLinks(links,"",[],p.out) : this._TLMapLinks(links,merged,roots)
        previous := this._tlLinks
        children := IsObject(previous) && previous.HasOwnProp("children") ? previous.children.Clone() : Map()
        if p.HasOwnProp("subPlans") {
            for path,part in p.subPlans {
                if !part.job.HasOwnProp("linkKey")
                    continue
                key := part.job.linkKey
                child := this._TLMapLinks(this._TLCollectLinks(part),"",[],part.out)
                if IsObject(child)
                    children[key] := child
                else if children.Has(key)
                    children.Delete(key)
            }
        }
        if children.Count {
            if !IsObject(result)
                result := {size:-1}
            result.children := children
        }
        return result
    }

    _TLMapLinks(links,merged,roots,body:=unset) {
        if !links.pairs.Count && !links.runs.Count
            return ""
        raw := [], pairs := Map(), runs := Map()
        for n in roots
            raw.Push(this._TLNodeCmd(n))
        for i,k in links.pairs {
            if IsObject(merged)
                i := merged[i], k := merged[k]
            if i<k
                pairs[i] := k
        }
        for i,b in links.runs
            runs[IsObject(merged) ? merged[i] : i] := {identity:b.identity,hold:b.hold,pause:b.pause,count:b.count}
        return {size:IsSet(body) ? body.Length : raw.Length,text:this._TLJoin(IsSet(body) ? body : raw),pairs:pairs,runs:runs}
    }

    ; 从当前正文识别同键、同按住时长且节奏一致的连点。只生成显示组，
    ; 不改写成员指令。中间的原子和替代一次停顿的不定间隔仍独立显示。
    _TLGroupClicks(j) {
        runs := Map(), prev := 0, atom := false, wait := 0
        for b in j.blocks {
            if b.kind=="gap" {
                if b.mark!=""
                    wait := b
                continue
            }
            if !b.identity || b.mark!="" || (b.start==b.finish && IsObject(prev) && (prev.hold>0 || b.identity!=prev.identity)) {
                if this._TLIsDiamond(b)
                    atom := true
                else
                    prev := 0
                continue
            }
            if b.HasOwnProp("members") || b.HasOwnProp("dead") {
                prev := 0
                continue
            }
            dynamic := IsObject(wait) && IsObject(prev) && this._TLAtomGap(wait)
                && wait.start==prev.finish && wait.finish==b.start
            same := IsObject(prev) && prev.identity==b.identity && prev.hold==b.hold && prev.segment==b.segment
                && prev.finish<=b.start && (!IsObject(wait) || dynamic)
            if same {
                gap := dynamic ? (b.count>1 ? b.pause : pause) : b.start-prev.finish
                ; 两个单击的间隔尚不能确定节奏，允许第二击接上后面的连点。
                if total==2 && first!=prev.pos && !runs.Has(first) && pause!=gap
                    first := prev.pos, total := 1, pause := -1
                same := (pause<0 || gap==pause) && (b.count==1 || b.pause==gap) && gap<=2147483647
                    && (sig:=this._TLClickSignature(j,b.pos))!="" && sig==this._TLClickSignature(j,prev.pos)
                    && (!prev.pair || this._TLRunPress(j,prev,&atom)) && (!b.pair || this._TLRunPress(j,b,&atom))
            }
            if same {
                total += b.count, pause := gap
                if total>=3 || atom || dynamic
                    runs[first] := {identity:b.identity,hold:b.hold,count:total,pause:Max(0,pause)}
            } else
                first := b.pos, total := b.count, pause := b.count>1 ? b.pause : -1
            prev := b, atom := false, wait := 0
        }
        if !runs.Count
            return
        ; 大宏的紧凑行号索引是只读的。出现合成块才切回逐行投影。
        if j.HasOwnProp("wire") {
            j.DeleteProp("wire")
            if !this._TLIndex(j,j.nodes)
                return
        }
        this._TLApplyLinks(j,{pairs:Map(),runs:runs})
    }

    ; 按住中途插入原子后，本次点击会变成按下、若干固定等待和松开。
    _TLRunPress(j,b,&atom) {
        i := b.pos, stop := j.order[b.pair]
        while ++i<stop {
            part := j.source.Get(i,0)
            if !IsObject(part)
                return false
            if part.kind=="gap" && part.mark==""
                continue
            if !this._TLIsDiamond(part)
                return false
            atom := true
        }
        return true
    }

    _TLApplyLinks(j,links) {
        ends := Map(), starts := Map()
        for i,k in links.pairs {
            a := j.source.Get(i,0), z := j.source.Get(k,0)
            if !IsObject(a) || !IsObject(z) || !a.pair || !z.pair || a.identity!=z.identity
                continue
            starts[i] := a, ends[k] := {id:z.pair,time:z.finish,last:z.last}
        }
        ; 仅重排端点集合完整的配对，独立按下或松开仍由解析器处理。
        for i,b in starts
            if !ends.Has(j.order[b.pair]) {
                starts.Clear()
                break
            }
        for i,b in starts {
            k := links.pairs[i], z := ends[k]
            b.pair := z.id, b.last := z.last, b.finish := z.time
            b.release := j.raw[k], b.hold := b.finish-b.start, j.source[k] := b
        }
        if !links.runs.Count
            return
        hidden := j.HasOwnProp("clickHeads") ? j.clickHeads : Map()
        for i,r in links.runs {
            first := j.source.Get(i,0)
            if !IsObject(first) || first.count>=r.count
                continue
            members := [], total := 0, at := first.start, stop := i
            loop j.raw.Length-i+1 {
                k := i+A_Index-1, b := j.source.Get(k,0)
                if !IsObject(b) || b.start>at || this._TLWholeBlock(b)
                    break
                if this._TLAtomGap(b) && total && b.start==at-r.pause {
                    at := b.finish
                    continue
                }
                if b.start!=at || b.identity!=r.identity || b.mark!="" || b.hold!=r.hold
                    || j.order[b.id]!=k || (b.count>1 && b.pause!=r.pause) || (!total && k!=i)
                    continue
                members.Push(b.id), total += b.count, at := b.finish+r.pause
                stop := b.pair ? j.order[b.pair] : k
                if total>=r.count
                    break
            }
            if total!=r.count || members.Length<2 || members[1]!=first.id
                continue
            group := first.Clone(), group.members := members, group.stop := stop
            group.pair := "", group.release := "", group.count := total, group.pause := r.pause
            group.finish := at-r.pause, group.label := group.key " ×" total
            ; 编号组以首个真实成员为模板，不在投影阶段分配序号。
            if !this._TLSerial(first.raw) {
                group.expand := true, group.raw := this._TLKey({job:j},group,"点击")
                group.DeleteProp("expand")
            }
            j.index[first.id] := group
            for id in members {
                if id!=first.id
                    hidden[id] := first.id
                part := j.source[j.order[id]]
                if part.pair
                    hidden[part.pair] := first.id
            }
        }
        if hidden.Count {
            ; 树中仍可选中各成员和松开端，投影时只高亮它们所属的连点块。
            j.clickHeads := hidden
            blocks := []
            for b in j.blocks
                if !hidden.Has(b.id)
                    blocks.Push(j.index.Get(b.id,b))
            j.blocks := blocks
        }
    }

    ; 锁定展开项的具体出现位置，允许修改其正文及同号引用。删前项、调时和粘贴也可能推动它。
    _TLGuardInline(p) {
        if !this.HasOwnProp("_tlOpenInline") || this._tlOpenInline=="" || !p.job.index.Has(this._tlOpenInline)
            return
        b := p.job.index[this._tlOpenInline]
        if !this._TLInlineOwner(b)
            return
        pos := p.mapped.Get(b.pos,0)
        if !pos || p.out[pos]!=b.raw
            this._TLFail("轨道已锁定")
        if p.op=="scope" && p.writes.Count==1 && p.writes.Has(this._TLSerial(b.raw))
            && this._TLJoin(p.out)==this._TLJoin(p.job.raw)
            return
        check := this._TLInspect(p.job,p.out,p.writes,false)
        after := check.source.Get(pos,0)
        if !IsObject(after) || after.mark!=b.mark || after.start!=b.start || after.segment!=b.segment
            this._TLFail("轨道已锁定")
    }

    ; 宏操作的所有引用指向同一条目，撤销时也只能改回本次实际写入的版本。
    _TLReverseTargets(changes) {
        reverse := Map()
        for item,change in changes
            reverse[item] := {table:change.table,before:change.after,after:change.before}
        return reverse
    }

    _TLCheckTargets(changes) {
        for item,change in changes {
            table := change.table
            if !IsObject(table) || GetItemTableGlobal(item.ID)!=table || !(i := GetItemIndexInTable(table,item.ID))
                || table.Items[i]!=item
                this._TLFail("宏不存在")
            if ItemMacroEditors.windows.Has(table.ID "|" item.ID)
                this._TLFail("请先关闭目标宏的编辑器。")
            draft := ItemMacroEditors.drafts.Get(item,"")
            if !(ItemMacroEditors.Text(item)==change.before)
                || (IsObject(draft) && draft.HasOwnProp("inlineBase") && !(item.Macro==draft.inlineBase))
                this._TLFail()
        }
    }

    _TLWriteTargets(changes) {
        for item,change in changes {
            if !(change.before==change.after) {
                ItemMacroEditors.StageTarget(change.table,item,change.after)
                this._tlTargetEdits[item] := change.table
            }
            try ItemMacroEditors.RefreshReferences(item,this)
        }
    }

    _TLCommit(p,cursor) {
        if !this._TLCurrent(p.job.rev)
            return
        this._TLGuardInline(p)
        flat := p, p := this._TLWrapPlan(p)
        tree := this.MacroTreeViewCon
        ; 无分支、无断点时一次遍历核对节点并保存选择，避免重复递归读取十万条树节点。
        if p.HasOwnProp("localSpan") && tree.roots.Length==p.job.raw.Length {
            if p.job.order is MacroEditGui.TimelineOrdinal {
                picks := this._TLSpanSelection(p.job)
                if IsObject(picks)
                    return this._TLCommitSpan(p,cursor,this._TLSpanSnapshot(p.job,p.i,p.k,picks,cursor))
            }
            picks := [], plain := true
            for i,node in tree.roots {
                if node.children.Length || node.debugBp || !(node.text==p.job.raw[i]) || p.job.order.Get(node.id,0)!=i {
                    plain := false
                    break
                }
                if this.MultiSelectItems.Has(node.id)
                    picks.Push(i)
            }
            if plain {
                original := {root:this._TLJoin(p.job.raw),data:Map(),captureData:false,bp:"",view:Map(),
                    timeline:{picks:picks,auto:this._tlAuto.Clone(),cursor:cursor,layout:this._TLLayout("r"),ratios:this._tlRatios,links:this._tlLinks}}
                triples := this._TLCaptureClickTriples()
                if triples.Length
                    original.clickTriples := triples
                return this._TLCommitSpan(p,cursor,original)
            }
        }
        clickTags := this._TLCaptureClickTriples()
        original := this._TLHistory(this._CaptureUndoSnapshot(false,true),cursor)
        if (tree.roots.Length!=p.job.raw.Length || !(original.root==this._TLJoin(p.job.raw)))
            this._TLFail()
        for i,node in tree.roots
            if (p.job.order.Get(node.id,0)!=i)
                this._TLFail()
        if p.HasOwnProp("localSpan")
            return this._TLCommitSpan(p,cursor,original)
        for key,stamp in p.job.stamps {
            SplitSerialTextAndNumbers(key,&cmd,&number)
            d := this._TimelineConfig({configs:Map()},cmd,number,key)
            if (JSON.stringify(d,0)!=stamp)
                this._TLFail()
        }
        root := this._TLJoin(p.out)
        ; 改参数和改子层正文都可以保留原宏串。只收集实际改过的序号，供撤销和重做使用。
        for key,data in p.writes.Clone() {
            if !p.job.stamps.Has(key)
                continue
            if JSON.stringify(data,0)==p.job.stamps[key]
                p.writes.Delete(key)
            else
                original.data[key] := p.job.stamps[key]
        }
        if p.HasOwnProp("targets") {
            this._TLCheckTargets(p.targets)
            original.targets := this._TLReverseTargets(p.targets)
        } else if (root==original.root && !original.data.Count)
            return
        ; 分支视图按出现位置迁移，断点按旧签名传播到保留的节点。
        view := Map(), bp := original.bp
        for path,data in original.view {
            if (RegExMatch(path,"^/(\d+)(.*)$",&m) && p.mapped.Has(Integer(m[1])))
                view["/" p.mapped[Integer(m[1])] m[2]] := data
        }
        for i,node in tree.roots {
            if !tree.IsBreakPoint(node.id)
                continue
            old := BpSig(node.text)
            if !p.mapped.Has(i) {
                if (p.op!="delete" && p.op!="cut")
                    this._TLFail()
                bp := StrReplace(bp,"," old ",",",")
                continue
            }
            neu := BpSig(p.out[p.mapped[i]])
            if (old!=neu) {
                if !InStr("," root ",","," p.job.raw[i] ",")
                    bp := StrReplace(bp,"," old ",",",")
                if !InStr(bp,"," neu ",")
                    bp := (bp=="" ? "," : bp) neu ","
            }
        }
        if (bp==",")
            bp := ""
        if !this._TLCurrent(p.job.rev)
            return
        saved := [], oldCritical := A_IsCritical
        Critical("On")
        try {
            if p.HasOwnProp("targets")
                this._TLCheckTargets(p.targets)
            this._TLStoreConfigs(p,saved,original.data)
            this._bpStr := bp
            this._tlRemap := Map()
            for i,next in p.mapped
                this._tlRemap[next] := tree.roots[i].id
            if p.HasOwnProp("rowSources")
                for next,i in p.rowSources
                    this._tlRemap[next] := tree.roots[i].id
            previousScopes := this._tlScopes
            if bp!=original.bp && original.bp!="" {
                for id,node in tree.nodes
                    if node.debugBp
                        tree.SetBreakPoint(id,false)
            }
            incremental := !original.data.Count && this._TLRefreshRoots(p,view)
            if !incremental
                this.InitTreeView(root,false,view)
            if (tree.roots.Length!=p.out.Length || !(this.GetTreeMacroStr(0)==root))
                this._TLFail()
            this._TLApplyClickTriples(clickTags,p)
            ; 普通编辑在历史入栈前确认每个涉及的配置文件已落盘。外层批处理仍由调用者统一提交。
            if !Cfg_BatchDepth {
                for file,state in saved.files
                    state.flushed := Cfg_FlushFile(file)
            }
            for entry in saved
                RegisterCommandSerial(entry.key)
            if p.HasOwnProp("targets")
                this._TLWriteTargets(p.targets)
        } catch as err {
            try this._TLUndoConfigs(saved)
            catch as rollbackError
                try RMTLogUi("时间轴",rollbackError.Message,RMT_LV_ERROR)
            this._tlRemap := Map()
            this._bpStr := original.bp
            this.InitTreeView(original.root,false,original.view)
            if original.HasOwnProp("clickTriples")
                this._TLApplyClickTriples(original.clickTriples)
            this._TLRestore(original.timeline)
            throw err
        } finally Critical(oldCritical)
        ; 树已提交。此后只修复视图，不重放写入。
        this._undoStack.Push(original)
        if (this._undoStack.Length>100)
            this._undoStack.RemoveAt(1)
        this._redoStack := []
        try {
            this._SetDirty(true)
            this._SyncUndoBtns()
            links := this._TLCollectLinks(flat)
            for i,k in flat==p ? links.pairs : Map()
                if k!=i+2 && i+2<=tree.roots.Length && this._TLPressTriple(tree.roots,i,&info,&click)
                    tree.roots[i].tlExplicit := true
            merged := this._TLMergePressTriples()
            this._tlLinks := this._TLCommitLinks(flat,links,flat==p ? merged : "",tree.roots)
            if IsObject(merged) {
                picks := [], seen := Map()
                for index in p.picks {
                    if merged.Has(index) && !seen.Has(merged[index]) {
                        seen[merged[index]] := true
                        picks.Push(merged[index])
                    }
                }
                p.picks := picks
                if p.HasOwnProp("lanes") {
                    lanes := Map()
                    for pos,row in p.lanes {
                        if merged.Has(pos)
                            lanes[merged[pos]] := row
                    }
                    p.lanes := lanes
                }
                ; 按下、间隔、松开自动合并后，沿用按下节点的轨道，并同步后续指令的新位置。
                remap := Map()
                for pos,previousId in this._tlRemap {
                    if merged.Has(pos) && !remap.Has(merged[pos])
                        remap[merged[pos]] := previousId
                }
                this._tlRemap := remap
            }
            this._TLRemapRatios(flat,flat==p ? merged : "")
            this._TLRestore({picks:p.picks,auto:p.auto,cursor:cursor})
            ; 区块里的真实子节点在重建逻辑树后才有新 ID。按平铺行恢复轨道和选择。
            if flat!=p && !IsObject(merged) {
                rows := Map()
                for old,next in flat.mapped
                    rows[next] := flat.job.nodes[old].id
                if flat.HasOwnProp("rowSources")
                    for next,old in flat.rowSources
                        rows[next] := flat.job.nodes[old].id
                this._tlWrappedRows := {rows:rows,picks:flat.picks,lanes:flat.HasOwnProp("lanes") ? flat.lanes : Map(),text:this._TLJoin(flat.out)}
            }
            if p.HasOwnProp("destination") {
                dest := p.destination
                pos := IsObject(merged) ? merged.Get(dest.root,0) : dest.root
                if pos {
                    path := "r." pos dest.suffix
                    if this._tlPath=="r" && this.HasOwnProp("_tlOpenInline") && this._tlOpenInline!=""
                        dest.inlinePath := path
                    else
                        this._tlPath := path
                    this._tlLocalSelection := dest
                }
            }
            if p.HasOwnProp("lanes") {
                this._tlLanes := Map()
                for pos,row in p.lanes
                    this._tlLanes[tree.roots[pos].id] := row
            }
        } catch as viewError {
            try RMTLogUi("时间轴",viewError.Message,RMT_LV_WARN)
            this._ScheduleTimeline()
        }
        finally {
            this._NotifyMacroChanged()
            if incremental && previousScopes.Has("r") && this.HasOwnProp("_tlTick") && !IsObject(this._tlJob) {
                ; 前面插入或删除指令会改变路径。按保留下来的树节点找回同一分支。
                reuse := Map("r",previousScopes["r"].index)
                for path,scope in previousScopes
                    if path!="r" && scope.HasOwnProp("group") && scope.group!="" && tree.nodes.Has(scope.group)
                        reuse[scope.group] := scope
                this._tlReuse := reuse
            }
            if (bp!=original.bp)
                this._NotifyBpChanged()
        }
    }
