    ; 复用宏剪贴板指令列表。所有依赖先在内存中改号，直到提交才会写入。
    _TLDependency(p,key,configs,collect,same,seen,depth:=1) {
        if key=="" || seen.Has(key)
            return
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
            seen[key] := key
        } else {
            if !configs.Has(key)
                this._TLFail("缺少指令依赖")
            entry := configs[key]
            jsonStr := IsObject(entry) ? ObjAccess(entry,["配置","Config","config","Data","data"]) : entry
            d := JSON.parse(jsonStr!="" ? jsonStr : JSON.stringify(entry,0),,false)
            if (NormalizeClipboardCommandName(d.SerialStr)!=key || (!same && cmd=="宏操作" && d.MacroType!="当前宏"))
                this._TLFail("缺少指令依赖")
            NormalizeCommandData(cmd,d)
            seen[key] := this._TLStage(p,cmd,d)
        }
        for child in FindDependentSerials(d)
            this._TLDependency(p,child,configs,collect,same,seen,depth+1)
    }

    ; 带备注的编号指令可能仅在本次编辑或剪贴板内存在，不能依赖磁盘反查。
    _TLClipboardSerial(raw) {
        if RegExMatch(GetCmdStr(raw),"^((?:按键|后台按键|鼠标|后台鼠标|间隔)\d+)(?=_|$|\|)",&m)
            return m[1]
        return ExtractSerialFromCmd(raw)
    }

    _TLExport(j,body,ms,tracks:="",axes:=0) {
        body := GetLangMacro(body,2), configs := Map(), seen := Map()
        for raw in SplitMacro(body)
            this._TLDependency({job:j},this._TLClipboardSerial(raw),configs,true,true,seen)
        return JSON.stringify(Map("版本","RMTv" RMT_VERSION,"来源会话",MacroClipboardSource(),
            "指令列表",body,"指令配置",configs,"时间轴",Map("时长",ms,"轨道",tracks,"轴",IsObject(axes) ? axes : Map())),0)
    }

    _TLImport(p,text) {
        text := Trim(text), same := true, configs := Map(), ms := -1, tracks := [], axes := Map()
        if text=="" || StrLen(text)>16777216
            this._TLFail()
        plain := SubStr(text,1,1)!="{"
        if !plain {
            data := JSON.parse(text)
            text := ObjAccess(data,["指令列表","CommandList","commandList","MacroList","CmdList","cmdList","Macro"])
            same := ObjAccess(data,["来源会话"])==MacroClipboardSource()
            cfg := ObjAccess(data,["指令配置","ConfigMap","configMap"])
            if IsObject(cfg)
                configs := cfg
            meta := ObjAccess(data,["时间轴"])
            if IsObject(meta) {
                ms := ObjAccess(meta,["时长"])
                if meta.Has("轴") && meta["轴"] is Map
                    axes := meta["轴"]
                if meta.Has("轨道") && meta["轨道"] is Array
                    tracks := meta["轨道"]
                if !IsInteger(ms) || ms<0 || ms>0x1FFFFFFFFFFFFFFF
                    this._TLFail()
            }
        }
        if Trim(text)==""
            this._TLFail()
        text := GetLangMacro(text,2)
        if plain
            configs := JSON.parse(this._TLExport(p.job,text,0))["指令配置"]
        seen := Map()
        for raw in SplitMacro(text)
            this._TLDependency(p,this._TLClipboardSerial(raw),configs,false,same,seen)
        for old,key in seen
            UpdateConfigInternalRefs(p.writes[key],seen)
        return {raw:SplitMacro(GetLangMacro(RemapCommandSerials(text,seen),1)),duration:ms,tracks:tracks,axes:axes}
    }

    _TLRangeCopy(j,s,whole) {
        ; 简单状态按交集生成独立点击，原树不拆分。复杂正文按原顺序原样带走。
        ; 变量间隔整段保留，选区切到它时扩到完整间隔。
        this._TLCoverAtomGaps(j,s)
        x := this._TLSlice(j,s)
        if !x.cross.Length && !x.span.Length
            return this._TLBody(x)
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

    _TLCopy(j,s,whole:=false,lanes:=0) {
        ids := "", tracks := [], axes := Map()
        if !IsObject(lanes)
            lanes := Map()
        if s.chosen.Count {
            for b in j.blocks {
                if !s.chosen.Has(b.id)
                    continue
                ids .= (ids=="" ? "" : "+") b.id
                if b.identity || this._TLIsDiamond(b)
                    tracks.Push(lanes.Get(b.id,-1))
            }
            b := j.index[StrSplit(ids,"+")[1]]
            body := s.chosen.Count==1 && !b.pair ? b.raw : this._TLSelectedKeys(j,s)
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
            for b in j.blocks
                if b.start<s.r && b.finish>s.l && b.identity && (!whole || (b.start>=s.l && b.finish<=s.r))
                    tracks.Push(lanes.Get(b.id,-1))
        }
        return this._TLExport(j,body,s.r-s.l,tracks,axes)
    }

    _TLPasteLanes(p,tracks) {
        p.lanes := Map(), k := 0, picks := Map(), ends := Map()
        for pos in p.picks
            picks[pos] := true
        result := this._TLInspect(p.job,p.out,p.writes)
        p.pastedModel := result
        p.picks := []
        for b in result.blocks {
            if !picks.Has(b.pos) || (!b.identity && !this._TLIsDiamond(b))
                continue
            lane := tracks.Length ? tracks[Mod(k++,tracks.Length)+1] : -1
            lane := IsInteger(lane) && lane>=0 && lane<=4096 ? lane : 0
            while ends.Get(lane,-1)>b.start
                lane++
            ends[lane] := Max(b.finish,b.start+1)
            p.lanes[b.pos] := lane, p.picks.Push(b.pos)
        }
        return p
    }

    ; 只在同一编辑快照和同一份剪贴板内完成剪切，普通复制、撤销和外部写入均使旧来源失效。
    _TLPastePending(j,text,a) {
        cut := this.HasOwnProp("_tlPendingCut") ? this._tlPendingCut : ""
        if IsObject(cut) && (cut.source!=j || !(text==cut.text) || cut.seq!=DllCall("GetClipboardSequenceNumber","UInt")) {
            this._TLClearCut()
            cut := ""
        }
        p := this._TLPaste(j,text,a)
        if !IsObject(cut)
            return p

        ; 先粘贴，按节点映射在新时序中定位旧块，复用与删除相同的保护范围规则。
        next := p.HasOwnProp("pastedModel") ? p.pastedModel : this._TLInspect(j,p.out,p.writes)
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

    _TLPaste(j,text,a) {
        p := this._TLBase(j,"paste"), clip := this._TLImport(p,text)
        temp := this._TLInspect(j,clip.raw,p.writes)
        if !IsInteger(a) || a<0 || a>0x1FFFFFFFFFFFFFFF || temp.parallel || temp.segment || !temp.blocks.Length
            this._TLFail()
        for g in j.blocks
            if this._TLAtomGap(g) && a>g.start && a<g.finish
                this._TLFail("不能放入不确定间隔")
        first := temp.blocks[1]
        ; 单独按下、松开是完整的零时长指令，无需剪贴板同时包含配对端。
        atom := clip.raw.Length==1 && (this._TLStandaloneKey(temp,first)
            || (this._TLIsAtom(temp,first) && first.mark=="" && !first.HasOwnProp("unsafe")))
        if atom && clip.duration<=0 && !j.segment && !j.parallel && !j.forward.Count && j.control=="" {
            return this._TLPasteLanes(this._TLPlaceAtom(p,first.raw,a,0),clip.tracks)
        }
        if this._TLHardUnsafe(temp) || temp.held.Count {
            for b in temp.blocks {
                if this._TLStandaloneKey(temp,b) || (b.kind=="gap" && b.mark=="" && this._TLPlain(b.raw))
                    continue
                if !b.identity || !this._TLCan(temp,b) || b.HasOwnProp("unsafe")
                    this._TLFail()
            }
        }
        duration := temp.low==temp.high ? Max(temp.time,clip.duration) : temp.time
        if clip.raw.Length>100000 || p.writes.Count>10000 || StrLen(text)>67108864
            this._TLFail()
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
        expansion := this._TLExpansion(j,a,a+duration)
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
