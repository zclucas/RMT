    ; 复用宏剪贴板指令列表。所有依赖先在内存中改号，直到提交才会写入。
    _TLDependency(p,key,configs,collect,shared,same,seen,depth:=1) {
        if key=="" || seen.Has(key)
            return
        if depth>10 || seen.Count>=10000
            this._TLFail("缺少指令依赖")
        SplitSerialTextAndNumbers(key,&cmd,&num)
        if (!num || !MySoftData.DataClassMap.Has(cmd) || !MySoftData.DataFileMap.Has(cmd))
            this._TLFail("缺少指令依赖")
        if collect || shared {
            if !same
                this._TLFail()
            d := this._TimelineConfig(p.job,cmd,num,key)
            if !IsObject(d)
                this._TLFail("缺少指令依赖")
            if collect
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
            this._TLDependency(p,child,configs,collect,shared,same,seen,depth+1)
    }

    _TLExport(j,body,ms,shared:=false,tracks:="",axes:=0) {
        body := GetLangMacro(body,2), configs := Map(), seen := Map()
        for raw in SplitMacro(body)
            this._TLDependency({job:j},ExtractSerialFromCmd(raw),configs,true,shared,true,seen)
        return JSON.stringify(Map("版本","RMTv" RMT_VERSION,"来源会话",MacroClipboardSource(),
            "指令列表",body,"指令配置",configs,"时间轴",Map("时长",ms,"共享",shared,"轨道",tracks,"轴",IsObject(axes) ? axes : Map())),0)
    }

    _TLImport(p,text) {
        text := Trim(text), shared := false, same := true, configs := Map(), ms := -1, tracks := [], axes := Map()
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
                shared := ObjAccess(meta,["共享"])==1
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
            this._TLDependency(p,ExtractSerialFromCmd(raw),configs,false,shared,same,seen)
        if !shared
            for old,key in seen
                UpdateConfigInternalRefs(p.writes[key],seen)
        return {raw:SplitMacro(GetLangMacro(RemapCommandSerials(text,seen),1)),duration:ms,shared:shared,tracks:tracks,axes:axes}
    }

    _TLRangeCopy(j,s,policy) {
        ; 简单状态按交集生成独立点击，原树不拆分。复杂正文按原顺序原样带走。
        ; 变量间隔整段保留，选区切到它时扩到完整间隔。
        this._TLCoverAtomGaps(j,s)
        x := this._TLSlice(j,s)
        if policy=="expand" {
            while x.cross.Length || x.span.Length {
                for list in [x.cross,x.span]
                    for b in list
                        s.l := Min(s.l,b.start), s.r := Max(s.r,b.finish)
                x := this._TLSlice(j,s)
            }
        }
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
            if policy=="whole" && (b.start<s.l || b.finish>s.r)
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

    _TLCopy(j,s,policy:="clip",shared:=false,lanes:=0) {
        ids := "", tracks := [], axes := Map()
        if !IsObject(lanes)
            lanes := Map()
        if s.chosen.Count {
            for b in j.blocks {
                if !s.chosen.Has(b.id)
                    continue
                ids .= (ids=="" ? "" : "+") b.id
                if b.identity
                    tracks.Push(lanes.Get(b.id,-1))
            }
            b := j.index[StrSplit(ids,"+")[1]]
            if s.chosen.Count==1 && !b.pair
                body := b.raw
            else {
                simple := true
                for id in s.chosen {
                    item := j.index[id]
                    if !item.identity || this._TLSerial(item.raw) || this._TLSerial(item.release)
                        simple := false
                }
                if simple
                    body := this._TLClip(j,ids).text
                else {
                    x := this._TLSlice(j,s)
                    if x.cross.Length || x.warning!=""
                        this._TLFail()
                    body := this._TLBody(x)
                }
            }
        } else {
            body := this._TLRangeCopy(j,s,policy)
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
                if b.start<s.r && b.finish>s.l && b.identity && (policy!="whole" || (b.start>=s.l && b.finish<=s.r))
                    tracks.Push(lanes.Get(b.id,-1))
        }
        return this._TLExport(j,body,s.r-s.l,shared,tracks,axes)
    }

    _TLPasteLanes(p,tracks) {
        if !tracks.Length
            return p
        p.lanes := Map(), k := 0, picks := Map()
        for pos in p.picks
            picks[pos] := true
        result := this._TLInspect(p.job,p.out,p.writes)
        for b in result.blocks {
            if !b.identity || !picks.Has(b.pos)
                continue
            lane := tracks[Mod(k++,tracks.Length)+1]
            if IsInteger(lane) && lane>=0 && lane<=4096
                p.lanes[b.pos] := lane
        }
        return p
    }

    _TLPaste(j,text,mode,a,z,keep,n:=1,pause:=0) {
        p := this._TLBase(j,"paste"), clip := this._TLImport(p,text)
        temp := this._TLInspect(j,clip.raw,p.writes)
        if this._TLHardUnsafe(temp) || temp.parallel || temp.segment || temp.held.Count || !temp.blocks.Length
            this._TLFail()
        duration := temp.low==temp.high ? Max(temp.time,clip.duration) : temp.time
        if mode=="fit" {
            if z<=a || !duration || temp.low!=temp.high
                this._TLFail()
            q := this._TLBatch(temp,this._TLBounds(temp,"",0,duration),"total",z-a,false)
            if q.writes.Count
                this._TLFail()
            clip.raw := q.out, duration := z-a
        }
        if n<1 || n>10000 || pause<0 || n*clip.raw.Length>100000 || duration>0x1FFFFFFFFFFFFFFF//n
            this._TLFail()
        if (n*p.writes.Count>10000 || n*StrLen(text)>67108864)
            this._TLFail()
        raw := []
        loop n {
            if A_Index>1 && pause
                raw.Push(this._TLWaitText(pause))
            part := A_Index>1 && p.writes.Count ? this._TLImport(p,text) : clip
            for row in part.raw
                raw.Push(row)
            if (mode!="fit" && duration>temp.time)
                raw.Push(this._TLWaitText(duration-temp.time))
        }
        duration := n*duration+(n-1)*pause
        if a+duration>0x1FFFFFFFFFFFFFFF
            this._TLFail()
        if clip.axes.Count && duration>0 {
            restoreAt := mode=="insert" ? a : mode=="replace" || mode=="fit" ? z : a+duration
            values := this._TLAxisAt(j,restoreAt,false)
            for axis in clip.axes {
                if this._TLAxisEndpoint(j,axis,restoreAt)
                    continue
                value := values.Get(axis,"?")
                if !IsInteger(value) {
                    value := this._TLAsk("结束",0)
                    if value==""
                        this._TLFail()
                }
                raw.Push(this._TLSetAxis(axis,value))
            }
            if mode=="overlay" && !p.writes.Count {
                only := true, rows := "", ids := ""
                for b in temp.blocks
                    if b.kind!="gap" && b.mark!="axis"
                        only := false
                if only {
                    source := this._TLInspect(j,raw)
                    for b in j.blocks
                        if b.mark=="axis" && clip.axes.Has(b.axis) && b.start>=a && b.start<a+duration
                            ids .= (ids=="" ? "" : "+") b.id
                    for b in source.blocks
                        if b.mark=="axis"
                            rows .= "*~" (a+b.start) "~" b.value "~0~" b.axis ";"
                    return this._TLSignalPlan(j,ids,rows)
                }
            }
        }
        if mode=="overlay" || mode=="repeat" {
            x := this._TLSlice(j,{l:a,r:a,chosen:Map()},true)
            if (x.cross.Length || x.span.Length || (x.available<duration && x.post.Length && x.available!=j.time-a)) {
                source := this._TLInspect(j,raw,p.writes), ids := ""
                for b in source.blocks {
                    if b.kind=="gap" && this._TLPlain(b.raw)
                        continue
                    ids .= (ids=="" ? "" : "+") b.id
                }
                if ids=="" || p.writes.Count
                    this._TLFail()
                block := this._TLClip(source,ids), block.duration := duration
                offset := source.index[StrSplit(ids,"+")[1]].start
                for part in block.parts
                    part.start += offset, part.finish += offset
                return this._TLPasteLanes(this._TLPlan(j,"stamp","",a,0,true,block),clip.tracks)
            }
            keep := true
        } else {
            insert := mode=="insert"
            if !insert && z<=a
                this._TLFail()
            range := {l:a,r:insert ? a : z,chosen:Map()}
            if !insert
                this._TLCoverAtomGaps(j,range)
            x := this._TLSlice(j,range,insert)
            if insert
                keep := false
        }
        if x.span.Length || x.cross.Length
            this._TLFail()
        return this._TLPasteLanes(this._TLSplice(p,x,raw,duration,keep),clip.tracks)
    }
