    ; 复用宏剪贴板指令列表。所有依赖先在内存中改号，直到提交才会写入。
    _TLDependency(p,key,configs,collect,same,seen,depth:=1) {
        if key==""
            return
        if seen.Has(key) {
            ; 同号引用共享副本，但不能在处理循环体或分支时再次引用上级。
            if seen[key]==""
                this._TLFail("缺少指令依赖")
            return
        }
        if depth>10 || seen.Count>=10000
            this._TLFail("缺少指令依赖")
        SplitSerialTextAndNumbers(key,&cmd,&num)
        if (!num || !MySoftData.DataClassMap.Has(cmd) || !MySoftData.DataFileMap.Has(cmd))
            this._TLFail("缺少指令依赖")
        if collect {
            if !same
                this._TLFail()
            d := this._TimelineConfig(p.job,cmd,num,key)
            if !IsObject(d)
                this._TLFail("缺少指令依赖")
            configs[key] := Map("类型",cmd,"配置",SerializeCommandData(d,cmd))
            target := key
        } else {
            if !configs.Has(key)
                this._TLFail("缺少指令依赖")
            entry := configs[key]
            jsonStr := IsObject(entry) ? ObjAccess(entry,["配置","Config","config","Data","data"]) : entry
            d := JSON.parse(jsonStr!="" ? jsonStr : JSON.stringify(entry,0),,false)
            if (NormalizeClipboardCommandName(d.SerialStr)!=key || (!same && cmd=="宏操作" && d.MacroType!="当前宏"))
                this._TLFail("缺少指令依赖")
            NormalizeCommandData(cmd,d)
            target := this._TLStage(p,cmd,d)
        }
        seen[key] := ""
        for child in FindDependentSerials(d) {
            if InStr(child,"_") || InStr(child,"|")
                child := this._TLClipboardSerial(child)
            this._TLDependency(p,child,configs,collect,same,seen,depth+1)
        }
        seen[key] := target
    }

    ; 带备注的编号指令可能仅在本次编辑或剪贴板内存在，不能依赖磁盘反查。
    _TLClipboardSerial(raw) {
        if RegExMatch(GetCmdStr(raw),"^([^_\d|]+)(\d+)(?=_|$|\|)",&m) {
            key := GetCommandKey(m[1])
            if MySoftData.DataClassMap.Has(key)
                return key m[2]
        }
        return ExtractSerialFromCmd(raw)
    }

    _TLExport(j,body,ms,tracks:="",axes:=0,runs:=0) {
        body := GetLangMacro(body,2), configs := Map(), seen := Map()
        for raw in SplitMacro(body)
            this._TLDependency({job:j},this._TLClipboardSerial(raw),configs,true,true,seen)
        meta := Map("时长",ms,"轨道",tracks,"轴",IsObject(axes) ? axes : Map())
        if IsObject(runs) && runs.Length
            meta["连点"] := runs
        return JSON.stringify(Map("版本","RMTv" RMT_VERSION,"来源会话",MacroClipboardSource(),
            "指令列表",body,"指令配置",configs,"时间轴",meta),0)
    }

    _TLImport(p,text,cut:=false) {
        text := Trim(text), same := true, configs := Map(), ms := -1, tracks := [], axes := Map()
        if text=="" || StrLen(text)>16777216
            this._TLFail()
        plain := SubStr(text,1,1)!="{"
        if !plain {
            data := JSON.parse(text)
            text := ObjAccess(data,["指令列表","CommandList","commandList","MacroList","CmdList","cmdList","Macro"])
            same := ObjAccess(data,["来源会话"])==MacroClipboardSource()
            cfg := ObjAccess(data,["指令配置","ConfigMap","configMap"])
            if cfg is Map {
                ; 旧剪贴板中分支内指令和配置索引都可能使用旧名称，先统一再递归改号。
                for key,entry in cfg {
                    serial := NormalizeClipboardCommandName(key)
                    if configs.Has(serial)
                        this._TLFail("缺少指令依赖")
                    configs[serial] := entry
                }
            }
            meta := ObjAccess(data,["时间轴"])
            if IsObject(meta) {
                ms := ObjAccess(meta,["时长"])
                if meta.Has("轴") && meta["轴"] is Map
                    axes := meta["轴"]
                if meta.Has("轨道") && meta["轨道"] is Array
                    tracks := meta["轨道"]
                if meta.Has("连点") && meta["连点"] is Array
                    p.copiedRuns := meta["连点"]
                if !IsInteger(ms) || ms<0 || ms>0x1FFFFFFFFFFFFFFF
                    this._TLFail()
            }
        }
        if Trim(text)==""
            this._TLFail()
        text := GetLangMacro(text,2)
        if cut && (plain || !same)
            this._TLFail()
        if plain
            configs := JSON.parse(this._TLExport(p.job,text,0))["指令配置"]
        ; 搜索和循环不能贴入自己的临时轨道，连带依赖或另一处同号引用也要检查。
        if same && configs.Count {
            scope := p.job
            while scope.parent!="" {
                parent := this._tlScopes[scope.parent]
                if (cut || this._TLInlineOwner(parent.source[scope.owner])) && configs.Has(this._TLSerial(parent.raw[scope.owner]))
                    this._TLFail()
                scope := parent
            }
        }
        ; 仅当前编辑器仍有效的剪切能沿用原号。普通复制和跨会话粘贴仍导入独立配置。
        if cut {
            for key,entry in configs {
                SplitSerialTextAndNumbers(key,&cmd,&num)
                current := this._TimelineConfig(p.job,cmd,num,key)
                if !(SerializeCommandData(current,cmd)==entry["配置"])
                    this._TLFail()
            }
            return {raw:SplitMacro(GetLangMacro(text,1)),duration:ms,tracks:tracks,axes:axes}
        }
        seen := Map()
        for raw in SplitMacro(text)
            this._TLDependency(p,this._TLClipboardSerial(raw),configs,false,same,seen)
        for old,key in seen
            UpdateConfigInternalRefs(p.writes[key],seen)
        return {raw:SplitMacro(GetLangMacro(RemapCommandSerials(text,seen),1)),duration:ms,tracks:tracks,axes:axes}
    }

    _TLRangeCopy(j,s,whole) {
        ; 简单状态按交集生成独立点击，原树不拆分。复杂正文按原顺序原样带走。
        ; 随机和变量间隔整段保留，选区切到它时扩到完整间隔。
        this._TLCoverAtomGaps(j,s)
        x := this._TLSlice(j,s)
        if !x.cross.Length && !x.span.Length
            return this._TLBody(x)
        ; 外层按键裁到选区边缘时，仍按原行序夹住特殊原子，不能把占位写成按键时长。
        for row in x.body {
            if !row.src || !this._TLWholeBlock(j.source[row.src])
                continue
            rows := Map(), body := []
            for e in x.body
                rows[e.src] := e.raw
            if !whole {
                for group in [x.span,x.cross] {
                    for b in group {
                        if b.pair {
                            rows[j.order[b.id]] := b.raw
                            rows[j.order[b.pair]] := b.release
                        } else {
                            if !this._TLCan(j,b) || b.count!=1 || !b.identity || InStr(b.key,"⎖") || this._TLSerial(b.raw)
                                this._TLFail()
                            part := b.Clone(), part.hold := Min(b.finish,s.r)-Max(b.start,s.l)
                            rows[j.order[b.id]] := this._TLKey({job:j},part,"点击")
                        }
                    }
                }
            }
            for i,cmd in j.raw
                if rows.Has(i)
                    body.Push(rows[i])
            if rows.Has(0)
                body.Push(rows[0])
            return this._TLJoin(body)
        }
        list := []
        for b in j.blocks {
            if (b.start>=s.r || b.finish<=s.l)
                continue
            if b.kind=="gap" && this._TLPlain(b.raw)
                continue
            if !this._TLCan(j,b) || b.count!=1 || !b.identity || InStr(b.key,"⎖") || this._TLSerial(b.raw) || this._TLSerial(b.release)
                this._TLFail()
            if whole && (b.start<s.l || b.finish>s.r)
                continue
            part := b.Clone(), part.start := Max(b.start,s.l)-s.l, part.finish := Min(b.finish,s.r)-s.l
            part.chosen := true, part.seq := 0
            list.Push(part)
        }
        p := {job:j,op:"copy",parts:list,events:[],before:0,tail:true,limit:s.r-s.l,bounded:false,start:1,stop:j.raw.Length,
            out:[],gapPos:1,gaps:[],mapped:Map(),auto:Map(),picks:[],writes:Map()}
        this._TLCompile(p)
        return this._TLJoin(p.out)
    }

    ; 独立按键和原子可按原始指令复制，跳过未选中的事件并保留相对时间和编号依赖。
    _TLSelectedKeys(j,s) {
        body := [], now := s.l, segment := -1
        for b in j.blocks {
            if !s.chosen.Has(b.id)
                continue
            if b.pair || b.kind=="gap" || b.start<now || (segment>=0 && segment!=b.segment)
                return ""
            if !this._TLCan(j,b) && !this._TLTimedPoint(j,b)
                return ""
            if b.start>now
                body.Push(this._TLWaitText(b.start-now))
            body.Push(b.raw)
            now := b.finish, segment := b.segment
        }
        return this._TLJoin(body)
    }

    ; 选中跨度跨过变量或随机等待时，按原顺序提取按下、松开及真实连点成员。
    ; 省略的独立事件只补确定时差。相交的按键共用同一条等待，只抽样一次。
    _TLTimedCopy(j,s,waits,runs) {
        selected := s.chosen.Clone(), segment := -1
        for id in s.chosen {
            b := j.index[id]
            if (!this._TLWholeBlock(b) && !this._TLCan(j,b) && !this._TLTimedPoint(j,b)) || (segment>=0 && b.segment!=segment)
                this._TLFail()
            segment := b.segment
            if b.HasOwnProp("members")
                for member in b.members
                    selected[member] := true
        }
        body := [], now := s.l, skipped := 0
        for i,raw in j.raw {
            b := j.source[i]
            if !selected.Has(b.id) && !waits.Has(i) {
                ; 未选中的特殊原子不随按键复制，显示宽度也不补成间隔。
                if this._TLWholeBlock(b) && b.start>=s.l && b.finish<=s.r
                    now += b.finish-b.start, skipped += b.finish-b.start
                continue
            }
            t := b.pair && j.order[b.pair]==i ? b.finish : b.start
            if t<now
                this._TLFail()
            if t>now
                body.Push(this._TLWaitText(t-now))
            body.Push(raw)
            if s.chosen.Has(b.id) && j.order[b.id]==i && j.index[b.id].HasOwnProp("members") {
                group := j.index[b.id]
                runs.Push([body.Length,group.count,group.pause])
            }
            now := b.pair ? t : b.finish
        }
        if now!=s.r
            this._TLFail()
        s.r -= skipped
        return this._TLJoin(body)
    }

    _TLClipboardLane(b) => b.identity || this._TLWholeBlock(b) || this._TLIsDiamond(b)

    _TLCopy(j,s,whole:=false,lanes:=0) {
        ids := "", tracks := [], axes := Map(), runs := []
        if !IsObject(lanes)
            lanes := Map()
        if s.chosen.Count {
            s := s.Clone(), waits := Map(), stop := 0, numberedGroup := false, wholeBlock := false
            for b in j.blocks {
                if this._TLWholeBlock(b) && b.start>=s.l && b.finish<=s.r
                    wholeBlock := true
                if b.kind=="gap" && b.mark!="" && b.pos<stop
                    waits[b.pos] := true
                if !s.chosen.Has(b.id)
                    continue
                if b.HasOwnProp("members") {
                    stop := Max(stop,b.stop)
                    if this._TLSerial(b.raw)
                        numberedGroup := true
                } else if b.pair
                    stop := Max(stop,j.order[b.pair])
                ids .= (ids=="" ? "" : "+") b.id
                if this._TLClipboardLane(b)
                    tracks.Push(lanes.Get(b.id,-1))
            }
            b := j.index[StrSplit(ids,"+")[1]]
            body := waits.Count || numberedGroup || wholeBlock ? this._TLTimedCopy(j,s,waits,runs)
                : s.chosen.Count==1 && !b.pair ? b.raw : this._TLSelectedKeys(j,s)
            if body=="" {
                simple := true
                for id in s.chosen {
                    item := j.index[id]
                    if (!item.identity && !this._TLTimedPoint(j,item)) || this._TLSerial(item.raw) || this._TLSerial(item.release)
                        simple := false
                }
                if simple
                    body := this._TLClip(j,ids,true).text
                else {
                    x := this._TLSlice(j,s)
                    if x.cross.Length || x.warning!=""
                        this._TLFail()
                    body := this._TLBody(x)
                }
            }
        } else {
            body := this._TLRangeCopy(j,s,whole)
            for a,value in this._TLAxisAt(j,s.l,false) {
                if !IsInteger(value)
                    this._TLFail()
                axes[a] := value
                body := this._TLSetAxis(a,value) (body=="" ? "" : "," body)
            }
            for b in j.blocks
                if b.mark=="axis" && b.start>=s.l && b.start<s.r
                    axes[b.axis] := b.value
            ; 与选区正文使用相同的左闭右开边界。零时长原子也要记录轨道，避免后续循环等错位。
            for b in j.blocks {
                if b.start>=s.r || (b.start<s.l && b.finish<=s.l) || !this._TLClipboardLane(b)
                    continue
                if !whole || (b.start>=s.l && b.finish<=s.r)
                    tracks.Push(lanes.Get(b.id,-1))
            }
        }
        return this._TLExport(j,body,s.r-s.l,tracks,axes,runs)
    }

    ; 剪贴板只带首行、总次数和原间隔。按键身份和按住时间取自实际指令，
    ; 按现有配对规则复查分组，不能把粘贴范围外的原按键并入连点。
    _TLPasteRuns(p,j) {
        if p.copiedRuns.Length>p.picks.Length
            this._TLFail()
        links := {pairs:Map(),runs:Map()}
        for row in p.copiedRuns {
            if !(row is Array) || row.Length!=3 || !IsInteger(row[1]) || row[1]<1 || row[1]>p.picks.Length
                || !IsInteger(row[2]) || row[2]<2 || row[2]>10000 || !IsInteger(row[3]) || row[3]<0 || row[3]>2147483647
                this._TLFail()
            i := p.picks[row[1]], b := j.source[i]
            if !b.identity || j.order[b.id]!=i || links.runs.Has(i)
                this._TLFail()
            links.runs[i] := {identity:b.identity,hold:b.hold,count:row[2],pause:row[3]}
        }
        this._TLApplyLinks(j,links)
        for i in links.runs {
            group := j.index[j.source[i].id]
            if !group.HasOwnProp("members") || group.stop>p.picks[-1]
                this._TLFail()
        }
    }

    _TLPasteLanes(p,tracks) {
        p.lanes := Map(), k := 0, picks := Map(), ends := Map()
        for pos in p.picks
            picks[pos] := true
        result := this._TLInspect(p.job,p.out,p.writes,false)
        if p.HasOwnProp("copiedRuns")
            this._TLPasteRuns(p,result)
        p.pastedModel := result
        p.picks := []
        for b in result.blocks {
            if !picks.Has(b.pos) || !this._TLClipboardLane(b)
                continue
            lane := tracks.Length ? tracks[Mod(k++,tracks.Length)+1] : -1
            lane := IsInteger(lane) && lane>=0 && lane<=4096 ? lane : 0
            while ends.Get(lane,-1)>b.start
                lane++
            ends[lane] := Max(b.finish,b.start+1)
            p.lanes[b.pos] := lane, p.picks.Push(b.pos)
            if b.HasOwnProp("members") {
                if !p.HasOwnProp("pasteRuns")
                    p.pasteRuns := Map()
                p.pasteRuns[p.picks.Length] := b
            }
        }
        return p
    }

    ; 只在同一编辑快照和同一份剪贴板内完成剪切，普通复制、撤销和外部写入均使旧来源失效。
    _TLPastePending(j,text,a) {
        cut := this.HasOwnProp("_tlPendingCut") ? this._tlPendingCut : ""
        if IsObject(cut) && (!(text==cut.text) || cut.seq!=DllCall("GetClipboardSequenceNumber","UInt")) {
            this._TLClearCut()
            cut := ""
        }
        if !IsObject(cut)
            return this._TLPaste(j,text,a)

        ; 导航后只接受仍在原路径、原位置的同一组节点，避免误删重建后的同名指令。
        source := this._tlScopes.Get(cut.source.path,"")
        if !IsObject(source) || source.readOnly || !source.HasOwnProp("index")
            this._TLFail()
        if source!=cut.source {
            if !(this._TLJoin(source.raw)==this._TLJoin(cut.source.raw))
                this._TLFail()
            for id in StrSplit(cut.ids,"+")
                if !source.index.Has(id) || source.order.Get(id,0)!=cut.source.order.Get(id,0)
                    this._TLFail()
        }
        p := this._TLPaste(j,text,a,true)
        ; 两处共享引用的同一分支只有一份正文。按源位置找回目标视图中的同一节点。
        if source!=j && source.HasOwnProp("linkKey") && j.HasOwnProp("linkKey") && source.linkKey==j.linkKey {
            if !(this._TLJoin(source.raw)==this._TLJoin(j.raw))
                this._TLFail()
            ids := ""
            for id in StrSplit(cut.ids,"+")
                ids .= (ids=="" ? "" : "+") j.nodes[source.order[id]].id
            cut := cut.Clone(), cut.ids := ids, source := j
        }
        if source!=j {
            p.cutSource := this._TLRemove(source,cut.ids,cut.keep)
            this._TLCompactWaits(p.cutSource)
            return p
        }

        ; 先粘贴，按节点映射在新时序中定位旧块，复用与删除相同的保护范围规则。
        next := p.HasOwnProp("pastedModel") ? p.pastedModel : this._TLInspect(j,p.out,p.writes,false)
        this._TLApplyLinks(next,this._TLCollectLinks(p))
        chosen := Map()
        for id in StrSplit(cut.ids,"+") {
            at := p.mapped.Get(j.order[id],0)
            if !at || !next.source.Has(at)
                this._TLFail()
            old := j.index[id], b := next.source[at]
            if next.order[b.id]!=at || old.kind!=b.kind || old.identity!=b.identity
                this._TLFail()
            ; 独立原子不能在临时序列里带走新配对的另一端。
            if !old.pair && old.start==old.finish && b.pair
                this._TLFail()
            if old.pair && b.pair && p.mapped.Get(j.order[old.pair],0)!=next.order[b.pair]
                this._TLFail()
            chosen[b.id] := true
        }
        p.op := "cut"
        this._TLRemoveFromPlan(p,next,chosen,cut.keep)
        this._TLCompactWaits(p)
        return p
    }

    ; 外层按键在粘贴段中途松开。优先放到已有事件边界，禁止切开随机或变量等待。
    _TLPasteRelease(p,temp,raw,at,release) {
        for i,cmd in temp.raw {
            item := temp.source[i]
            t := item.pair && temp.order[item.pair]==i ? item.finish : item.start
            if t==at {
                raw.InsertAt(i,release)
                p.extraRows := [i]
                return
            }
            if this._TLWholeBlock(item) && at>t && at<item.finish
                this._TLFail("目标位置已有指令")
            if item.kind!="gap" || at<=t || at>=item.finish
                continue
            if item.mark=="" && this._TLPlain(cmd)
                left := this._TLWaitText(at-t), right := this._TLWaitText(item.finish-at)
            else
                this._TLFail("不能在随机或变量间隔内插入指令")
            raw[i] := left
            raw.InsertAt(i+1,release,right)
            p.extraRows := [i+2,i+1]
            return
        }
        if at==temp.time {
            raw.Push(release)
            p.extraRows := [raw.Length]
            return
        }
        this._TLFail()
    }

    ; 剪贴板内的动态等待不能转换为固定点击。拆开外层点击，
    ; 保留内部指令的顺序、表达式、编号和连点分组。
    _TLNestPaste(p,x,temp,raw,used) {
        if x.cross.Length>1 || (!x.cross.Length && (!x.span.Length || used>x.available))
            return false
        held := Map()
        for b in x.span {
            if !this._TLCan(p.job,b) || b.count!=1 || b.finish<=x.l+used
                || !p.job.index.Has(b.id) || p.job.index[b.id].HasOwnProp("members")
                return false
            held[b.identity] := true
        }
        if x.cross.Length {
            b := x.cross[1]
            if !this._TLCan(p.job,b) || !b.identity || b.count!=1 || b.pair
                || (x.post.Length && b.finish+x.available<x.l+used)
                || !p.job.index.Has(b.id) || p.job.index[b.id].HasOwnProp("members")
                return false
            held[b.identity] := true
        }
        preserve := p.writes.Count || p.HasOwnProp("copiedRuns")
        for item in temp.blocks {
            if item.identity && held.Has(item.identity)
                return false
            if (item.kind=="gap" && item.mark!="") || this._TLSerial(item.raw) || this._TLSerial(item.release)
                preserve := true
        }
        if !preserve
            return false
        if x.cross.Length {
            b := x.cross.Pop(), pos := p.job.order[b.id]
            x.pre.Push({raw:this._TLKey(p,b,"按下"),src:pos,ms:0})
            x.pre.Push({raw:this._TLWaitText(x.l-b.start),src:0,ms:x.l-b.start})
            remaining := b.finish-x.l, release := this._TLKey(p,b,"松开")
            if remaining<=used {
                this._TLPasteRelease(p,temp,raw,remaining,release)
                used := Min(used,remaining+x.available)
            } else
                x.post.InsertAt(1,{raw:release,src:0,ms:0})
            x.post.InsertAt(1,{raw:this._TLWaitText(remaining),src:0,ms:remaining})
        }
        ; 已逐个检查跨过光标的按键，扩容时按下不动，松开随正文顺延。
        x.span := [], x.available := used
        return true
    }

    _TLPaste(j,text,a,cut:=false) {
        p := this._TLBase(j,"paste"), clip := this._TLImport(p,text,cut)
        temp := this._TLInspect(j,clip.raw,p.writes)
        if !IsInteger(a) || a<0 || a>0x1FFFFFFFFFFFFFFF || temp.parallel || temp.segment || !temp.blocks.Length
            this._TLFail()
        if clip.raw.Length>100000 || p.writes.Count>10000 || StrLen(text)>67108864
            this._TLFail()
        first := temp.blocks[1], hasWhole := temp.HasOwnProp("hasWholeBlocks")
        for g in j.blocks {
            if this._TLBlockedSpan(g) && a>g.start && a<g.finish
                this._TLFail(this._TLWholeBlock(g) ? "目标位置已有指令" : "不能在随机或变量间隔内插入指令")
            if hasWhole && this._TLWholeBlock(g) && a<g.finish && a+temp.time>g.start
                this._TLFail("目标位置已有指令")
        }
        ; 单独按下、松开是完整的零时长指令，无需剪贴板同时包含配对端。
        atom := clip.raw.Length==1 && (this._TLStandaloneKey(temp,first)
            || (this._TLIsAtom(temp,first) && first.mark=="" && !first.HasOwnProp("unsafe")))
        if atom && clip.duration<=0 && !j.segment && !j.parallel && !j.forward.Count && j.control=="" {
            return this._TLPasteLanes(this._TLPlaceAtom(p,first.raw,a,0),clip.tracks)
        }
        if this._TLHardUnsafe(temp) || temp.held.Count {
            for b in temp.blocks {
                if this._TLTimedPoint(temp,b) || this._TLWholeBlock(b) || (b.kind=="gap" && this._TLCan(temp,b))
                    continue
                if !b.identity || !this._TLCan(temp,b) || b.HasOwnProp("unsafe")
                    this._TLFail()
            }
        }
        duration := !hasWhole && temp.low==temp.high ? Max(temp.time,clip.duration) : temp.time
        raw := clip.raw.Clone()
        if duration>temp.time
            raw.Push(this._TLWaitText(duration-temp.time))
        if a+duration>0x1FFFFFFFFFFFFFFF
            this._TLFail()
        if clip.axes.Count && duration>0 {
            restoreAt := a+duration
            values := this._TLAxisAt(j,restoreAt,false)
            for axis in clip.axes {
                if this._TLAxisEndpoint(j,axis,restoreAt)
                    continue
                value := values.Get(axis,"?")
                if !IsInteger(value) {
                    answer := RmtDialog.Input(GetLang("结束"),GetLang("时间轴"),0,this.Hwnd())
                    if answer.Result!="OK" || Trim(answer.Value)==""
                        this._TLFail()
                    value := Trim(answer.Value)
                    if !IsInteger(value)
                        this._TLFail()
                }
                raw.Push(this._TLSetAxis(axis,value))
            }
            if !p.writes.Count {
                only := true
                for b in temp.blocks
                    if b.kind!="gap" && b.mark!="axis"
                        only := false
                if only {
                    source := this._TLInspect(j,raw), ids := [], points := []
                    for b in j.blocks
                        if b.mark=="axis" && clip.axes.Has(b.axis) && b.start>=a && b.start<a+duration
                            ids.Push(b.id)
                    for b in source.blocks
                        if b.mark=="axis"
                            points.Push({time:a+b.start,axis:b.axis,value:b.value})
                    return this._TLAxisOverlay(j,ids,points)
                }
            }
        }
        x := this._TLSlice(j,{l:a,r:a,chosen:Map()},true,true)
        ; 粘贴单个特殊原子时只拆开命中的连点，保留原节奏和整条指令。
        if this._TLWholeBlock(first) && raw.Length==1 && x.cross.Length==1 && x.cross[1].count>1 {
            this._TLPlaceAtom(p,raw[1],a,x.cross[1].segment)
            return this._TLPasteLanes(p,clip.tracks)
        }
        expansion := this._TLExpansion(j,a,a+duration)
        if (x.cross.Length || (x.span.Length && expansion)) && this._TLNestPaste(p,x,temp,raw,duration-expansion) {
            this._TLSplice(p,x,raw,duration,true)
            ; 连点首行和选区仍按剪贴板原行号映射，剔除额外插入的松开和等待。
            if p.HasOwnProp("extraRows")
                for i in p.extraRows
                    p.picks.RemoveAt(i)
            return this._TLPasteLanes(p,clip.tracks)
        }
        ; 特殊原子只能整体粘贴。可用间隔不足时顺延后续，不能按普通按键重排或拆成间隔。
        if hasWhole && !x.cross.Length && !x.span.Length
            expansion := Max(expansion,duration-x.available)
        ; 普通间隔直接拼接。在已开始的按键内或跨越多个事件时按时间重排。
        if x.cross.Length || (x.span.Length && expansion) || (duration-expansion>x.available && x.post.Length) {
            source := this._TLInspect(j,raw,p.writes), ids := ""
            for b in source.blocks {
                if b.kind=="gap" && this._TLPlain(b.raw)
                    continue
                ids .= (ids=="" ? "" : "+") b.id
            }
            if ids=="" || p.writes.Count
                this._TLFail()
            block := this._TLClip(source,ids,true), block.duration := duration
            offset := source.index[StrSplit(ids,"+")[1]].start
            for part in block.parts
                part.start += offset, part.finish += offset
            return this._TLPasteLanes(this._TLPlan(j,"stamp","",a,0,true,block),clip.tracks)
        }
        if expansion && expansion<duration
            x.available := duration-expansion
        return this._TLPasteLanes(this._TLSplice(p,x,raw,duration,expansion!=duration || !duration),clip.tracks)
    }
