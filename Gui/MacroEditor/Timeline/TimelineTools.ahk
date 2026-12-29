    ; 时间轴专用选键窗口不注册试运行。选轨和捕获本身不写任何指令配置。
    _TLChooseKey(rev) {
        if (this.HasOwnProp("_tlPicker") && IsObject(this._tlPicker) && !this._tlPicker._closed)
            return
        picker := KeyGui()
        this._tlPicker := picker
        picker.TrackPicker := true
        picker.OwnerHwnd := this.Hwnd()
        picker.SureBtnAction := ObjBindMethod(this,"_TLKeyPicked",rev)
        picker.ShowGui(GetLang("按键") "__" GetLang("点击") "_100")
    }

    _TLKeyPicked(rev,keys) {
        if !this._TLCurrent(rev)
            return
        for key in keys {
            if this._TLValidClickKey(key)
                return this.ui.Update("MacroTimeline","TL_KEY_PICKED",key)
        }
    }

    _TLValidClickKey(key) {
        return key!="" && !IsPulseTriggerKey(key) && !InStr(key,"Axis") && !RegExMatch(key,"[|,~\r\n⎖，⫶]")
    }

    ; 同一确定时间段内的多选。剪贴板仍为普通宏文本，内部仅缓存无编号的相对块。
    _TLClip(job,ids,allowAtoms:=false) {
        parts := [], first := 0x7FFFFFFFFFFFFFFF
        for id in StrSplit(ids,"+") {
            b := job.index[id]
            if ((!this._TLCan(job,b) && !(allowAtoms && this._TLStandaloneKey(job,b))) || b.kind=="gap" || this._TLSerial(b.raw) || this._TLSerial(b.release)
                || InStr(b.raw,"▶") || InStr(b.release,"▶") || (parts.Length && b.segment!=parts[1].segment))
                this._TLFail()
            x := b.Clone()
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

    _TLLockCheck(p,locked) {
        ; 即使未直接选中，修改等待、拆点击和删除也可能波及锁定轨。
        for id in StrSplit(locked,"+") {
            if !p.job.index.Has(id)
                this._TLFail()
            b := p.job.index[id]
            if !p.job.order.Has(id)
                continue
            i := p.job.order[id]
            if p.HasOwnProp("collapse") && p.collapse[1].l<b.finish
                this._TLFail("轨道已锁定")
            if p.HasOwnProp("shiftAfter") && (i>p.shiftAfter || (b.pair && p.job.order[b.pair]>p.shiftAfter))
                this._TLFail("轨道已锁定")
            if (i<p.start || i>p.stop)
                continue
            if (!p.mapped.Has(i) || p.out[p.mapped[i]]!=b.raw)
                this._TLFail("轨道已锁定")
            if (b.pair && (!p.mapped.Has(p.job.order[b.pair]) || p.out[p.mapped[p.job.order[b.pair]]]!=b.release))
                this._TLFail("轨道已锁定")
            for e in p.events
                if (e.b.id==id && (e.b.start!=b.start || e.b.finish!=b.finish || e.b.chosen))
                    this._TLFail("轨道已锁定")
        }
    }
