    ; 投影只使用配置快照，不查询设备、窗口或光标。
    _TLPosition(j,node,cmd,d,args) {
        ; 独立移动只标示执行时刻。速度、变量和偏移次数保留在原指令中，不切分时间轴。
        if cmd=="移动" {
            x := IsObject(d) ? d.PosX : args[2], y := IsObject(d) ? d.PosY : args[3]
            speed := IsObject(d) ? d.Speed : args.Length>=4 ? args[4] : 90
            mode := CmdEnumMoveMode(IsObject(d) ? d.MoveMode : args.Length>=5 ? args[5] : 0)
            return this._TimelineAdd(j,node,"motion",GetLang(mode) " (" x ", " y ") · " GetLang("移动速度") " " speed)
        }
        if cmd=="增量移动" {
            x := IsObject(d) ? d.DeltaX : args[2], y := IsObject(d) ? d.DeltaY : args[3]
            count := IsObject(d) ? (d.HasProp("Count") ? d.Count : 1) : args.Length>=4 ? args[4] : 1
            return this._TimelineAdd(j,node,"motion",GetLang(cmd) " (" x ", " y ") · " GetLang("偏移次数") " " count)
        }
    }

    _TLSpecial(j,node,cmd,name,num,serial) {
        if cmd=="时间"
            return this._TimelineAdd(j,node,"point",name)
        if cmd=="等待" || cmd=="等待确定" {
            d := num!="" ? this._TimelineConfig(j,cmd,num,serial) : ""
            return this._TLWaitBlock(j,node,cmd,d)
        }
        if this.HasOwnProp("TimelineDescriptors") && this.TimelineDescriptors.Has(cmd) {
            desc := this.TimelineDescriptors[cmd].Call(node.text)
            if desc.kind=="point"
                return this._TimelineAdd(j,node,"point",desc.label)
        }
        return this._TimelineAdd(j,node,"unknown",name)
    }

    ; 所有等待只生成一个指令块。占位用于排布，写回时原指令只发出一次。
    _TLWaitBlock(j,node,cmd,d) {
        type := cmd=="等待确定" ? cmd : CmdEnumWait(InputField(d,"WaitType","等待时间"))
        cfg := InputField(d,"TimeConfig")
        if type=="等待时间" && IsObject(cfg) {
            unit := TimeNormWaitType(cfg.Param2), value := Trim(cfg.Param1)
            if unit=="时刻" || unit=="时间戳" {
                target := unit=="时间戳" ? this._TLTimestampFace(value) : value
                b := this._TimelineAdd(j,node,"wait",target!="" ? target : value,200,"waitStamp")
                b.waitTip := GetLang(unit) " " value
                return b
            }
            if unit=="时长" {
                if IsNumber(value) || RegExMatch(value,"^-?[0-9]+:-?[0-9]+:-?[0-9]+$") {
                    seconds := TimeParseDurationSecs(value,unit)
                    if seconds>0 && seconds<=0x1FFFFFFFFFFFFFFF//1000
                        return this._TLFixedWait(j,node,seconds*1000,true)
                }
            } else {
                ms := WaitParseMilliseconds(value)
                if ms>=0 && unit=="毫秒"
                    return this._TLFixedWait(j,node,ms)
                if unit=="毫秒-随机" {
                    top := Trim(InputField(cfg,"RandomMaxMs")), high := WaitParseMilliseconds(top)
                    if ms>=0 && high>ms {
                        b := this._TimelineAdd(j,node,"wait",ms "~" high " ms",high,"randomWait")
                        b.low := ms, b.high := high
                        return b
                    }
                    value .= "~" top
                }
            }
            ; 和变量间隔保持相同的显示宽度，不读取或覆盖运行时变量。
            return this._TimelineAdd(j,node,"wait","ƒ " value,100,"variableWait")
        }

        ; 超时是单次检查上限，重试次数和轮询间隔不参与宽度计算。
        label := type=="等待时间区间" ? GetLang("区间判断") : type=="等待时间" ? GetLang("等待") : GetLang(type)
        target := InputField(d,"Param1")
        if type=="等待时间区间" && IsObject(cfg) {
            target := cfg.Param1 "～" cfg.Param2
            if InputField(cfg,"WaitOutside",false)
                target .= " · " GetLang("在区间外继续")
        } else if type=="等待确定"
            target := GetLang(InputField(InputField(d,"ConfirmConfig",d),"Type","继续"))
        else if type=="等待按键按下" || type=="等待按键松开" {
            options := InputField(d,"KeyOptions")
            if target=="" && IsObject(keys := InputField(options,"KeyArr")) {
                for key in keys
                    target .= (target!="" ? "+" : "") key
            }
            if InputField(options,"StateType")!=""
                target .= " · " GetLang(options.StateType)
        }
        ms := InputField(d,"TimeoutMs",0), unlimited := IsInteger(ms) && Integer(ms)==0
        action := InputField(d,"TimeoutAction")
        timeout := unlimited ? "∞" : ms " ms"
        tries := !unlimited ? TimeoutPolicy.RetryLimits.Get(action,0) : 0
        label .= " · " timeout (tries ? " ↻" (tries<0 ? "∞" : tries) : "")
        b := this._TimelineAdd(j,node,"wait",label,200,"wait")
        tip := target!="" ? SubStr(target,1,65) " · " : ""
        if type!="等待确定" && InputField(d,"Interval")!=""
            tip .= GetLang("检测间隔(ms)") " " d.Interval " · "
        tip .= GetLang("单次超时") " " timeout
        if !unlimited && action!=""
            tip .= " · " GetLang("超时处理") " " GetLang(action)
        b.waitTip := tip
        return b
    }

    _TLTimestampFace(value, now := A_Now) {
        stamp := TimeEpochMilliseconds(value)
        if stamp==""
            return ""
        target := StampToTimeStr(stamp)
        if SubStr(target,1,8)==SubStr(now,1,8)
            return FormatTime(target,"HH:mm:ss")
        label := FormatTime(target,"dd-HH:mm:ss")
        if SubStr(target,5,2)!=SubStr(now,5,2)
            label := SubStr(target,5,2) "/" label
        if SubStr(target,1,4)!=SubStr(now,1,4)
            label := SubStr(target,1,4) "/" label
        return label
    }

    _TLFixedWait(j,node,ms,wholeSeconds:=false) {
        label := ms " ms"
        if ms>=1000 {
            label := String(ms//1000)
            if Mod(ms,1000)
                label .= "." RTrim(Format("{:03}",Mod(ms,1000)),"0")
            label .= "s"
        }
        b := this._TimelineAdd(j,node,"wait",label,ms,"fixedWait")
        b.wholeSeconds := wholeSeconds
        return b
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

    _TLSignalState(j) {
        axes := Map(), j.axisExit := Map()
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
                axes[a] := b, j.axisExit[a] := String(b.value)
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
                    if b.mark!="loop" && b.mark!="call"
                        b.label .= " · " a " " label "%"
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
    }

    _TLSignalPacket(b) {
        if b.mark=="axis"
            return "0," b.value ",0," b.until "," (b.HasProp("openAxis")?1:0)
        if b.kind=="wait" {
            tip := b.HasOwnProp("waitTip") ? b.waitTip " · " : ""
            return (b.HasOwnProp("wholeSeconds") && b.wholeSeconds ? 1 : 0) "," this._TimelineField(tip StrSplit(b.raw,"|EH:",,2)[1])
        }
        return ""
    }
