    ; 时间轴专用选键窗口不注册试运行。选轨和捕获本身不写任何指令配置。
    _TLChooseKey(rev,path:="") {
        if (this.HasOwnProp("_tlPicker") && IsObject(this._tlPicker) && !this._tlPicker._closed)
            return
        picker := KeyGui()
        this._tlPicker := picker
        picker.TrackPicker := true
        picker.OwnerHwnd := this.Hwnd()
        picker.SureBtnAction := ObjBindMethod(this,"_TLKeyPicked",rev,path)
        picker.ShowGui(GetLang("按键") "__" GetLang("点击") "_100")
    }

    _TLKeyPicked(rev,path,keys) {
        if !this._TLCurrent(rev)
            return
        for key in keys {
            if this._TLValidClickKey(key)
                return this._TLReply(path,"TL_KEY_PICKED",key)
        }
    }

    _TLValidClickKey(key) {
        return key!="" && !IsPulseTriggerKey(key) && !InStr(key,"Axis") && !RegExMatch(key,"[|,~\r\n⎖，⫶]")
    }

    ; 同一确定时间段内的多选。剪贴板仍为普通宏文本，内部仅缓存无编号的相对块。
    _TLClip(job,ids,allowAtoms:=false,transfer:=false) {
        parts := [], first := 0x7FFFFFFFFFFFFFFF
        ; 跨层只带走所选按键和原子。按原指令位置扣掉留在源轨的特殊原子。
        offsets := Map(), skipped := 0
        if transfer {
            for i,raw in job.raw {
                b := job.source[i]
                if this._TLWholeBlock(b)
                    skipped += b.finish-b.start
                if skipped
                    offsets[i] := skipped
            }
        }
        for id in StrSplit(ids,"+") {
            b := job.index[id]
            ; 跨层移动沿用同一编辑器的原号。外部剪贴板的独立副本仍走配置导入。
            if ((!this._TLCan(job,b) && !(allowAtoms && this._TLTimedPoint(job,b))) || b.kind=="gap"
                || ((!transfer || b.pair) && (this._TLSerial(b.raw) || this._TLSerial(b.release)))
                || InStr(b.raw,"▶") || InStr(b.release,"▶") || (parts.Length && b.segment!=parts[1].segment))
                this._TLFail()
            x := b.Clone()
            if transfer {
                if (serial := this._TLSerial(b.raw)) && !job.configs.Has(serial) {
                    SplitSerialTextAndNumbers(serial,&cmd,&num)
                    this._TimelineConfig(job,cmd,num,serial)
                }
                x.start -= offsets.Get(job.order[b.id],0)
                x.finish -= offsets.Get(job.order[b.pair ? b.pair : b.id],0)
            }
            if b.pair {
                x.hold := x.finish-x.start
                x.raw := this._TLKey({job:job},x,"点击"), x.pair := "", x.release := ""
            }
            x.chosen := true, x.seq := 0, x.id := "clip" parts.Length
            if (first>x.start)
                first := x.start, parts.InsertAt(1,x)
            else
                parts.Push(x)
        }
        for x in parts
            x.start -= first, x.finish -= first
        p := {job:job,op:"copy",parts:parts,events:[],before:0,tail:false,bounded:false,start:1,stop:job.raw.Length,
            out:[],gapPos:1,gaps:[],mapped:Map(),auto:Map(),picks:[],writes:Map()}
        this._TLCompile(p)
        return {parts:parts,text:this._TLJoin(p.out)}
    }

    ; 剪切跨层后，来源的锁定状态以离开该层时为准。共享正文的另一视图按原位置对应节点。
    _TLPasteLocks(destination,locked,source) {
        cut := this._tlPendingCut
        if IsObject(cut) && cut.source.path!=destination.job.path && cut.locked!="" {
            if IsObject(source)
                this._TLLockCheck(source,cut.locked,true)
            else
                for id in StrSplit(cut.locked,"+")
                    locked .= (locked=="" ? "" : "+") destination.job.nodes[cut.source.order[id]].id
        }
        if locked!=""
            this._TLLockCheck(destination,locked,true)
    }

    _TLLockCheck(p,locked,inspect:=false) {
        ; 搜索、循环和等待在间隔列表中，删改它们或前面的指令时须从候选宏核对锁定项的两端。
        if p.job.HasOwnProp("hasWholeBlocks")
            inspect := true
        ; 同号引用可能在编辑位置之前，锁定项也要按同步后的实际时刻检查。
        for serial in p.writes
            if p.job.refs.Get(serial,0)>1 {
                inspect := true
                break
            }
        ; 粘贴可能直接拼接而没有事件列表。剪切还会删除原位置，以两步完成后的实际时刻为准。
        if inspect {
            result := this._TLInspect(p.job,p.out,p.writes,false)
            this._TLApplyLinks(result,this._TLCollectLinks(p))
        }
        ; 即使未直接选中，修改等待、拆点击和删除也可能波及锁定轨。
        for id in StrSplit(locked,"+") {
            if !p.job.index.Has(id)
                this._TLFail()
            b := p.job.index[id]
            if !p.job.order.Has(id)
                continue
            i := p.job.order[id]
            if p.writes.Has(this._TLSerial(b.raw)) || (b.pair && p.writes.Has(this._TLSerial(b.release)))
                this._TLFail("轨道已锁定")
            if !inspect && p.HasOwnProp("collapse") && p.collapse[1].l<b.finish
                this._TLFail("轨道已锁定")
            if p.HasOwnProp("shiftAfter") && (i>p.shiftAfter || (b.pair && p.job.order[b.pair]>p.shiftAfter))
                this._TLFail("轨道已锁定")
            if !inspect && (i<p.start || i>p.stop)
                continue
            ; 拆开的连点在投影中只有一条合成指令，逐段核对实际节点及配对端。
            for member in b.HasOwnProp("members") ? b.members : [id] {
                pos := p.job.order[member], part := p.job.source[pos]
                if !p.mapped.Has(pos) || p.out[p.mapped[pos]]!=part.raw
                    this._TLFail("轨道已锁定")
                if part.pair && (!p.mapped.Has(p.job.order[part.pair]) || p.out[p.mapped[p.job.order[part.pair]]]!=part.release)
                    this._TLFail("轨道已锁定")
            }
            if inspect {
                next := result.index.Get(result.nodes[p.mapped[i]].id,0)
                if !IsObject(next) || next.kind!=b.kind || next.identity!=b.identity || next.mark!=b.mark
                    || next.start!=b.start || next.finish!=b.finish || next.count!=b.count
                    || (b.pair ? p.mapped[p.job.order[b.pair]]!=result.order.Get(next.pair,0) : next.pair!="")
                    this._TLFail("轨道已锁定")
                continue
            }
            for e in p.events
                if (e.b.id==id && (e.b.start!=b.start || e.b.finish!=b.finish || e.b.chosen))
                    this._TLFail("轨道已锁定")
        }
    }
