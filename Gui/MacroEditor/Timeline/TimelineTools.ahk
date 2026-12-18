    ; 时间轴专用选键窗口不注册试运行。选轨和捕获本身不写任何指令配置。
    _TLChooseKeys(rev,mode) {
        if (this.HasOwnProp("_tlPicker") && IsObject(this._tlPicker) && !this._tlPicker._closed)
            return
        picker := KeyGui()
        this._tlPicker := picker
        picker.TrackPicker := true
        picker.OwnerHwnd := this.Hwnd()
        picker.SureBtnAction := ObjBindMethod(this,"_TLKeysPicked",rev,mode)
        picker.ShowGui(GetLang("按键") "__" GetLang("点击") "_100")
    }

    _TLKeysPicked(rev,mode,keys) {
        if !this._TLCurrent(rev)
            return
        names := []
        for key in keys {
            if !IsPulseTriggerKey(key) && !InStr(key,"Axis") && !RegExMatch(key,"[|,~\r\n]")
                names.Push(key)
        }
        if names.Length
            this.ui.Update("MacroTimeline","TL_KEYS",mode "|" this._TLJoin(names))
    }

    _TLBrushKey(name) {
        if (name=="" || RegExMatch(name,"[,|~\r\n⫶，]") || IsPulseTriggerKey(name) || InStr(name,"JoyAxis"))
            this._TLFail()
        return GetLang("按键") "_" name "_" GetLang("点击")
    }

    ; 单击或拖出的画笔区间独立于重复点击最后一次松开的时间。
    _TLBrush(job,a,z,params) {
        f := StrSplit(params,"~")
        if (f.Length!=7 || z<=a)
            this._TLFail()
        key := f[1], hold := Integer(f[2]), pause := Integer(f[3]), mode := Integer(f[4])
        segment := Integer(f[5]), repeat := Integer(f[6]), template := f[7]
        if (hold<1 || pause<0 || Max(hold,pause)>2147483647 || mode<0 || mode>2)
            this._TLFail()
        count := 1
        if repeat {
            count := (z-a+pause)//(hold+pause)
            if (count<1)
                this._TLFail("选区过短")
            if (count>10000)
                this._TLFail()
        } else
            hold := z-a, pause := 0
        raw := this._TLBrushKey(key) "_" hold
        if count>1
            raw .= "_" count "_" pause
        spec := {start:a,stop:z,segment:segment,mode:mode,raw:raw,template:template}
        if template!="" {
            if (!job.index.Has(template) || !this._TLCan(job,job.index[template]))
                this._TLFail()
            src := job.index[template]
            if (src.key!=key || src.count!=1 || !this._TLSerial(src.raw))
                this._TLFail()
            spec.source := src
        }
        return spec
    }

    _TLBrushTemplate(p,x,spec) {
        src := spec.source
        serial := this._TLSerial(src.raw)
        data := p.job.configs[serial]
        ; 只继承发送目标与键值，使用全新默认配置，不携带错误处理、备注或共享身份。
        if !data.HasOwnProp("KeyArr") || !src.target
            this._TLFail()
        cmd := "按键"
        d := KeyDataConfig()
        d.OperationType := "目标窗口", d.FrontStr := data.FrontStr, d.KeyArr := data.KeyArr.Clone()
        d.Type := "点击", d.ClickTime := x.hold, d.ClickCount := x.count, d.ClickInterval := x.pause
        x.raw := GetLangCmd(this._TLStage(p,cmd,d),1)
        x.identity := src.identity, x.target := src.target, x.kind := src.kind
        x.staged := true
    }

    _TLReshape(p,item,a,z,input) {
        if (p.op=="scale") {
            if (p.max<=p.min || z<=a || item.count>1)
                this._TLFail()
            item.start := a+Round((item.start-p.min)/(p.max-p.min)*(z-a))
            item.finish := a+Round((item.finish-p.min)/(p.max-p.min)*(z-a))
            if item.finish<=item.start
                this._TLFail("选区过短")
            return
        }
        if (p.op=="rekey") {
            f := StrSplit(input,"~")
            key := f[1]
            this._TLBrushKey(key)
            if (item.target!="" && (f.Length<2 || !p.job.index.Has(f[2]) || p.job.index[f[2]].target!=item.target
                || p.job.index[f[2]].key!=key))
                this._TLFail()
            kind := RegExMatch(key,"i)^Joy") ? "joy" : RegExMatch(key,"i)^(L|R|M|X1|X2)Button$") ? "mouse" : "key"
            if (kind!=item.kind)
                this._TLFail()
            for field in ["raw","release"] {
                raw := item.%field%
                if !raw
                    continue
                if this._TLSerial(raw) {
                    old := p.job.configs[this._TLSerial(raw)]
                    if !old.HasOwnProp("KeyArr")
                        this._TLFail()
                    changes := item.target!="" ? {KeyArr:StrSplit(key,"⎖")} : {KeyName:key}
                    item.%field% := this._TLConfigChange(p,{raw:raw},changes)
                    continue
                }
                args := SplitCommand(raw)
                if (GetCommandKey(GetCmdStr(args[1]))=="手柄") {
                    name := ""
                    for btn in StrSplit(key,"⎖")
                        name .= (name=="" ? "" : "+") JoyInternalToShort(btn)
                    item.%field% := args[1] "_" name SubStr(raw,StrLen(args[1])+StrLen(args[2])+2)
                    continue
                }
                if (GetCommandKey(GetCmdStr(args[1]))!="按键")
                    this._TLFail()
                item.%field% := args[1] "_" key SubStr(raw,StrLen(args[1])+StrLen(args[2])+2)
            }
            item.key := key, item.identity := kind Chr(31) item.target Chr(31) StrLower(key)
            item.start := a,item.finish := z
            return
        }
        if (p.op=="cutpoint") {
            if (item.count!=1 || a<=item.start || a+z>=item.finish || this._TLSerial(item.raw)
                || this._TLSerial(item.release) || MainSoftData.HoldFloat || MainSoftData.IntervalFloat)
                this._TLFail()
            right := item.Clone()
            right.start := a+z, right.seq := 0, right.id := "split"
            right.raw := GetCmdStr(item.raw)
            right.forceWait := true, item.forceWait := true
            item.finish := a
            p.parts.Push(right)
        }
    }

    _TLBrushOverlap(p,spec) {
        x := p.focus
        for y in p.parts.Clone() {
            if (y==x || !this._TLOverlap(x,y))
                continue
            if (!spec.mode || x.identity!=y.identity)
                this._TLFail("同键时间冲突")
            if (y.count>1 || this._TLSerial(y.raw) || this._TLSerial(y.release)
                || InStr(y.raw,"▶") || InStr(y.release,"▶") || MainSoftData.HoldFloat || MainSoftData.IntervalFloat)
                this._TLFail()
            p.affected++
            p.impacts .= " " y.key " " y.start "–" y.finish
            if spec.mode==1 {
                if x.count>1
                    this._TLFail()
                x.start := Min(x.start,y.start),x.finish := Max(x.finish,y.finish)
                x.raw := this._TLBrushKey(x.key) "_" (x.finish-x.start)
            } else {
                if (y.start<x.start) {
                    first := y.Clone()
                    first.finish := x.start,first.chosen := true
                    p.parts.Push(first)
                }
                if (y.finish>x.finish) {
                    last := y.Clone()
                    last.start := x.finish,last.chosen := true
                    p.parts.Push(last)
                }
            }
            y.omit := true
        }
        if (p.bounded && spec.stop>p.limit)
            this._TLFail()
        if (spec.stop>x.finish && spec.stop>p.limit)
            p.tail := true,p.limit := spec.stop
        if (x.count>1) {
            for y in p.parts {
                if (y!=x && !y.HasOwnProp("omit") && ((x.start<y.start && y.start<x.finish)
                    || (x.start<y.finish && y.finish<x.finish)))
                    x.expand := true
            }
        }
    }

    ; 同一确定时间段内的多选。剪贴板仍为普通宏文本，内部仅缓存无编号的相对块。
    _TLClip(job,ids) {
        parts := [], first := 0x7FFFFFFFFFFFFFFF
        for id in StrSplit(ids,"+") {
            b := job.index[id]
            if (!this._TLCan(job,b) || b.kind=="gap" || this._TLSerial(b.raw) || this._TLSerial(b.release)
                || InStr(b.raw,"▶") || InStr(b.release,"▶") || (parts.Length && b.segment!=parts[1].segment))
                this._TLFail()
            x := b.Clone()
            if b.pair {
                if (MainSoftData.IntervalFloat || MainSoftData.HoldFloat)
                    this._TLFail()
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
