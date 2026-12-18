    ; 投影只使用配置快照，不查询设备、窗口或光标。
    _TLPosition(j,node,cmd,d,args) {
        count := 1, gap := 0, speed := 100, human := false, target := "", mode := "绝对移动"
        if cmd=="移动" {
            x := IsObject(d) ? d.PosX : args[2], y := IsObject(d) ? d.PosY : args[3]
            speed := IsObject(d) ? d.Speed : args.Length>=4 ? args[4] : 90
            mode := CmdEnumMoveMode(IsObject(d) ? d.MoveMode : args.Length>=5 ? args[5] : 0)
        } else if cmd=="增量移动" {
            mode := cmd
            x := IsObject(d) ? d.DeltaX : args[2], y := IsObject(d) ? d.DeltaY : args[3]
            count := IsObject(d) ? (d.HasProp("Count") ? d.Count : 1) : args.Length>=4 ? args[4] : 1
        } else {
            bg := cmd=="后台鼠标", op := bg ? "后台窗口" : MouseOperationType(d)
            mode := CmdEnumMoveMode(d.MouseMoveMode)
            target := op=="屏幕" ? "" : GetLang(op) "/" GetLang(bg || MouseUsesClient(d) ? "客户区" : "窗口") "/" (bg ? d.TargetTitle : d.WinInfo)
            x := d.PosVarX, y := d.PosVarY
            if mode=="游戏视角" {
                count := d.HasProp("Count") ? d.Count : 1
                gap := d.HasProp("Interval") ? d.Interval : 0
            } else {
                speed := d.Speed
                human := d.HasProp("IsHumanMouse") && d.IsHumanMouse
            }
        }
        instant := IsInteger(speed) && speed==100 && !human && IsInteger(x) && IsInteger(y)
            && IsInteger(count) && count>0 && count<=1000000 && IsInteger(gap) && gap>=0 && gap<=2147483647
        label := GetLang(mode) " (" x ", " y ") " target
        if !instant
            return this._TimelineAdd(j,node,"unknown",label " · " speed " + ?",0,"smooth")
        b := this._TimelineAdd(j,node,"motion",label,(count-1)*gap,"motion")
        b.dx := Integer(x), b.dy := Integer(y), b.relative := mode!="绝对移动", b.mode := mode
        b.target := target, b.count := Integer(count), b.pause := Integer(gap)
        b.channel := cmd Chr(31) mode Chr(31) target
        return b
    }

    _TLWheel(j,node,d,action,target) {
        n := d.HasProp("ScrollCount") ? d.ScrollCount : 1
        ms := d.HasProp("ScrollInterval") && n>1 ? d.ScrollInterval : 0
        if d.HasProp("ScrollAction")
            action := d.ScrollAction
        if !IsInteger(n) || n<1 || n>2147483647 || !IsInteger(ms) || ms<0 || ms>2147483647
            return this._TimelineAdd(j,node,"unknown",GetLang("滚轮"))
        if d.HasProp("LegacyWheelAxes") && d.LegacyWheelAxes || d.HasProp("MouseType") && !d.HasProp("ScrollAction")
            return this._TimelineAdd(j,node,"point",GetLang("滚轮") " V " d.ScrollV " H " d.ScrollH)
        b := this._TimelineAdd(j,node,"wheel",GetLang(action) " ×" n,(n-1)*ms,"wheel")
        b.count := n, b.pause := ms, b.target := target
        return b
    }

    _TLSpecial(j,node,cmd,name,num,serial) {
        if cmd=="按键检测" || cmd=="手柄检测" || cmd=="时间"
            return this._TimelineAdd(j,node,"point",name)
        if cmd=="运行" {
            d := this._TimelineConfig(j,cmd,num,serial)
            if InStr(CmdEnumZh(d.Mode,CmdEnumRunModeNames()),"不等待")==1
                return this._TimelineAdd(j,node,"point",name)
        }
        if cmd=="提示" || cmd=="等待" || cmd=="等待确定" || cmd=="RMT指令" || cmd=="输出" {
            d := num!="" ? this._TimelineConfig(j,cmd,num,serial) : ""
            if cmd=="输出" && d.OutputType!="发送内容" && d.OutputType!="粘贴内容"
                return this._TimelineAdd(j,node,"point",GetLang(d.OutputType))
            if cmd=="提示" {
                name .= " · " GetLang(d.Type)
                if d.Type=="倒计时" && CountDownShows(d.CountDownMode) && GetLangKey(d.WaitEnd)!="不等待"
                    return this._TimelineAdd(j,node,"unknown",name)
                if d.Type=="音频" && d.AudioWait=="等待结束"
                    return this._TimelineAdd(j,node,"unknown",name)
                b := this._TimelineAdd(j,node,"point",name)
                field := d.Type=="屏幕边缘闪光" ? "FlashDuration" : "Duration"
                if (d.Type=="临时提示" || d.Type=="软件气泡" || d.Type=="区域高亮" && d.RegionMode!="关闭" && d.RegionMode!="关闭所有" || field=="FlashDuration") && IsInteger(d.%field%) {
                    b.display := Integer(d.%field%), b.field := field, b.mark := "display"
                    b.label .= " " b.display " ms"
                }
                return b
            }
            if cmd=="RMT指令" {
                action := RmtCommandActionKey(IsObject(d) ? d.CmdStr : StrSplit(node.text,"_")[3])
                if RegExMatch(action,"^(启用|禁用)(鼠标|键盘|键鼠)$",&m) {
                    b := this._TimelineAdd(j,node,"point",GetLang(action),0,"lock")
                    b.controlKey := m[2], b.begin := m[1]=="禁用"
                    return b
                }
            }
            if cmd=="等待" || cmd=="等待确定" {
                ; 纯毫秒等待只推进配置时间，不能当作可借用的普通间隔。
                if cmd=="等待" && IsObject(d) && CmdEnumWait(d.WaitType)=="等待时间" && IsObject(d.TimeConfig) {
                    cfg := d.TimeConfig, unit := TimeNormWaitType(cfg.Param2)
                    if unit=="毫秒" || unit=="毫秒-随机" {
                        ms := WaitParseMilliseconds(cfg.Param1)
                        if ms>=0 && unit=="毫秒"
                            return this._TimelineAdd(j,node,"wait",name " " ms " ms",ms,"fixedWait")
                        if ms>=0 && cfg.HasProp("RandomMaxMs") {
                            high := WaitParseMilliseconds(cfg.RandomMaxMs)
                            if high>ms
                                name .= " " ms "–" high " ms"
                        }
                    }
                }
                b := this._TimelineAdd(j,node,"unknown",name,0,"wait")
                if IsObject(d) && d.HasProp("TimeoutMs") && IsInteger(d.TimeoutMs) && !(cmd=="等待" && CmdEnumWait(d.WaitType)=="等待时间") {
                    b.timeout := Integer(d.TimeoutMs)
                    b.label .= b.timeout ? " ≤ " b.timeout " ms" : " ∞"
                }
                return b
            }
        }
        if this.HasOwnProp("TimelineDescriptors") && this.TimelineDescriptors.Has(cmd) {
            desc := this.TimelineDescriptors[cmd].Call(node.text)
            if desc.kind=="point"
                return this._TimelineAdd(j,node,"point",desc.label)
        }
        return this._TimelineAdd(j,node,"unknown",name)
    }

    _TLAxisValue(j,node,text) {
        if !RegExMatch(text,"^(?:JoyAxis)?(LX|LY|RX|RY|LT|RT):(-?\d+)$",&m)
            return this._TimelineAdd(j,node,"unknown",text)
        axis := m[1], val := Integer(m[2])
        if val>100 || val<(SubStr(axis,2)=="T" ? 0 : -100)
            return this._TimelineAdd(j,node,"unknown",text)
        b := this._TimelineAdd(j,node,"axis",axis " " val "%",0,"axis")
        b.axis := b.key := axis, b.value := val
        return b
    }

    _TLSeries(j) {
        pressed := Map(), previous := 0, axes := Map(), locks := Map(), j.series := Map(), j.axisExit := Map()
        background := j.raw.Length>=10000 && this.HasOwnProp("_tlJob") && this._tlJob==j
        for i,raw in j.raw {
            if background && !Mod(i,1024) {
                Sleep(-1)
                if j.rev!=this._tlRevision
                    return
            }
            if !j.source.Has(i)
                continue
            b := j.source[i]
            if b.HasProp("dead")
                continue
            if b.kind=="mouse" && b.pair {
                if i==j.order[b.id]
                    pressed[b.id] := true
                else if pressed.Has(b.id)
                    pressed.Delete(b.id)
            }
            if b.mark=="motion" {
                if pressed.Count==1
                    for key in pressed
                        b.button := key
                if !previous || previous.channel!=b.channel || b.start-previous.start>100 || previous.count>1 || b.count>1 {
                    group := b.id, j.series[group] := [], x := 0, y := 0
                }
                b.group := group
                b.px := x := (b.relative ? x : 0)+b.dx*b.count
                b.py := y := (b.relative ? y : 0)+b.dy*b.count
                j.series[group].Push(b), previous := b
            } else if !(b.kind=="comment" || b.kind=="key" || b.kind=="joy" || (b.kind=="gap" && b.mark==""))
                previous := 0
            if b.mark=="axes" {
                for a,val in b.axisOutputs {
                    if axes.Has(a)
                        axes.Delete(a).until := b.start
                    j.axisExit[a] := String(val)
                }
            }
            if b.mark=="axis" {
                a := b.axis
                if axes.Has(a)
                    axes[a].until := b.start
                else
                    j.series[b.id] := []
                b.group := axes.Has(a) ? axes[a].group : b.id
                j.series[b.group].Push(b)
                axes[a] := b, j.axisExit[a] := String(b.value)
            }
            if b.mark=="control" && (b.label==GetLang("暂停") || b.label==GetLang("恢复")) {
                d := j.configs[this._TLSerial(b.raw)]
                if !d.HasProp("MacroSerial")
                    continue
                b.controlKey := d.MacroSerial, b.begin := b.label==GetLang("暂停")
            }
            if b.HasProp("controlKey") {
                if b.begin
                    locks[b.controlKey] := b
                else if locks.Has(b.controlKey) {
                    opening := locks.Delete(b.controlKey)
                    opening.display := b.start-opening.start
                }
            }
            if b.HasProp("paths") && b.cycles>0 && b.mark!="trigger" {
                names := Map()
                for path in b.paths
                    for a in this._tlScopes[path].axisExit
                        names[a] := true
                b.axisOutputs := Map()
                for a in names {
                    values := Map(), label := ""
                    for path in b.paths {
                        child := this._tlScopes[path]
                        for val in StrSplit(child.axisExit.Get(a,j.axisExit.Get(a,"?")),"/")
                            values[val] := true
                    }
                    for val in values
                        label .= (label=="" ? "" : "/") val
                    j.axisExit[a] := b.axisOutputs[a] := label
                    b.label .= " · " a " " label "%"
                    if b.mark=="loop"
                        this._tlScopes[b.paths[1]].caption .= " ↻ " a " " label "%"
                }
            }
            if b.HasProp("paths") || b.kind=="unknown" || (b.kind=="gap" && b.mark!="") {
                for a,last in axes
                    last.until := b.start, last.openAxis := true
                axes := Map()
            }
        }
        for a,last in axes
            last.until := j.time, last.openAxis := last.value!=0
        for key,b in locks
            b.label .= " ⚠", b.display := j.time-b.start
        for group,points in j.series {
            first := points[1], last := points[-1]
            if first.mark=="motion" && points.Length>=3 {
                first.aggregate := true
                first.label := GetLang(first.mode) " (" first.px "," first.py ") → (" last.px "," last.py ") ×" points.Length " · " (last.start-first.start) " ms " first.target
            }
        }
    }

    _TLSignalPacket(b) {
        if b.mark=="drag" && b.HasProp("dragFields")
            return b.dragFields
        if b.mark=="motion"
            return b.group "," b.px "," b.py "," (b.relative?1:0) "," (b.HasProp("aggregate")?1:0) "," (b.HasProp("button")?b.button:"")
        if b.mark=="axis"
            return b.group "," b.value ",0," b.until "," (b.HasProp("openAxis")?1:0)
        if b.HasProp("display")
            return "0," b.display
        if b.mark=="wait" && b.HasProp("timeout")
            return "0," b.timeout
        return ""
    }
