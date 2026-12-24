; 只读。未知耗时独立分段，永不把预览宽度累计到后续事件的配置时间。
    _TimelineAdd(job, node, kind, label, duration := 0, mark := "") {
        if (!IsInteger(duration) || duration < 0 || duration > 0x7FFFFFFFFFFFFFFF - job.time)
            throw ValueError("duration")
        b := {id:node.id, pair:"", kind:kind, label:label, mark:mark, start:job.time,
            finish:job.time + duration, segment:job.segment, last:job.segment}
        b.raw := CmdStripCurPos(node.text)
        b.identity := "", b.count := 1, b.pause := 0, b.hold := duration
        b.release := "", b.key := "", b.target := ""
        job.blocks.Push(b)
        job.time := b.finish
        if (kind == "unknown" || kind == "branch" || kind == "search")
            job.segment++
        return b
    }

    _TimelineConfig(job, cmd, number, serial) {
        key := cmd number
        if job.configs.Has(key)
            return job.configs[key]
        if MySoftData.DataCacheMap.Has(key)
            data := MySoftData.DataCacheMap[key]
        else {
            raw := ReadCommandConfig(MySoftData.DataFileMap[cmd], serial, cmd)
            if (raw == "")
                throw ValueError("config")
            data := JSON.parse(raw, , false)
            data.SerialStr := key
            NormalizeCommandData(cmd, data)
        }
        job.configs[key] := data
        return data
    }

    _TimelineParse(job, node) {
        if job.HasOwnProp("templates") && job.templates.Has(node.text) {
            template := job.templates[node.text]
            if template.kind=="gap"
                return this._TimelineAdd(job,node,"gap",template.label,template.hold)
            return this._TLKeyEvent(job,node,node.text,template.kind,template.key,"",template.identity,template.action,template.count,template.hold,template.gap,template.label)
        }
        raw := CmdStripCurPos(node.text)
        serial := GetCmdStr(StrSplit(raw, "_", , 2)[1])
        SplitSerialTextAndNumbers(serial, &name, &number)
        cmd := GetCommandKey(name)
        label := GetLang(cmd)
        if InStr(StrSplit(raw, "_", , 2)[1], "🚫")
            return this._TimelineAdd(job, node, "disabled", label)
        if (job.HasOwnProp("path") && number!="" && (cmd=="区块注释" || cmd=="循环" || cmd=="宏操作"
            || cmd=="如果Pro" || this._IsTrueFalseCommand(cmd)))
            return this._TLContainer(job,node,cmd,this._TimelineConfig(job,cmd,number,serial))
        if (cmd == "区块注释") {
            this._TimelineAdd(job, node, "comment", label)
            job.stack.Push({nodes:node.children, pos:1})
            return
        }
        if (cmd == "注释") {
            if (number != "") {
                try label := this._TimelineConfig(job, cmd, number, serial).Content
            } else
                label := SubStr(raw, StrLen(serial)+2)
            return this._TimelineAdd(job, node, "comment", label)
        }
        if (cmd == "变量" || cmd == "数组" || cmd == "运算" || cmd == "文本处理" || cmd == "变量提取")
            return this._TimelineAdd(job, node, "point", label)
        if (cmd == "如果" || cmd == "如果Pro" || cmd == "循环" || cmd == "宏操作")
            return this._TimelineAdd(job, node, "branch", label, 0, cmd == "宏操作" ? "call" : "")
        if (InStr(cmd, "搜索") || InStr(cmd, "YOLO"))
            return this._TimelineAdd(job, node, "search", label)
        if (cmd != "间隔" && cmd != "按键" && cmd != "手柄" && cmd != "后台按键"
            && cmd != "鼠标" && cmd != "后台鼠标" && cmd != "移动" && cmd != "增量移动")
            return this._TLSpecial(job,node,cmd,label,number,serial)
        d := number != "" ? this._TimelineConfig(job, cmd, number, serial) : ""
        if (!IsObject(d) && cmd != "手柄")
            args := SplitCommand(MySoftData.ParseCmdJoyDisplay(raw))
        if (cmd == "间隔") {
            ms := IsObject(d) ? d.Time1 : args[2]
            if (IsObject(d) && CmdEnumZh(d.Type, CmdEnumIntervalNames()) == "随机")
                ms .= "~" d.Time2
            interval := this._TLInterval(job,node,ms)
            if job.HasOwnProp("templates") && job.templates.Count<2048 && !IsObject(d) && interval.mark==""
                job.templates[node.text] := {kind:"gap",label:interval.label,hold:interval.hold}
            return interval
        }
        if cmd=="移动" || cmd=="增量移动"
            return this._TLPosition(job,node,cmd,d,IsSet(args) ? args : [])
        target := ""
        kind := "key"
        count := 1, hold := 100, gap := 0
        if (cmd == "手柄") {
            info := JoyCmdToPressKeyParts(MySoftData.ParseCmdJoyDisplay(raw))
            if info.axes.Length==1 && !info.buttons.Length
                return this._TLAxisValue(job,node,info.axes[1])
            if info.axes.Length && !info.buttons.Length {
                b := this._TimelineAdd(job,node,"point",raw,0,"axes")
                b.axisOutputs := Map()
                for axis in info.axes {
                    pair := StrSplit(SubStr(axis,8),":")
                    this._TLSetAxis(pair[1],pair[2])
                    b.axisOutputs[pair[1]] := Integer(pair[2])
                }
                return b
            }
            if info.axes.Length
                return this._TimelineAdd(job,node,"unknown",raw)
            if !info.buttons.Length
                return this._TimelineAdd(job, node, "point", label)
            key := ""
            for button in info.buttons
                key .= (key == "" ? "" : "⎖") button
            kind := "joy", action := CmdEnumKeyAct(info.ktype)
            if (info.rest.Length)
                hold := info.rest[1]
            if (info.rest.Length >= 2)
                count := info.rest[2]
            if (info.rest.Length >= 3)
                gap := info.rest[3]
        } else if (cmd == "鼠标" || cmd == "后台鼠标") {
            bg := cmd == "后台鼠标"
            kind := "mouse"
            target := bg ? "后台窗口/" d.TargetTitle : MouseOperationType(d) "/" d.WinInfo
            key := bg ? CmdEnumZh(d.MouseType, CmdEnumBGMouseNames()) : MMProMouseObject(d)
            action := bg ? CmdEnumZh(d.OperateType, CmdEnumBgOperNames()) : MMProExecuteAction(d)
            mode := CmdEnumMoveMode(d.MouseMoveMode)
            if mode=="游戏视角" || key!="滚轮" && (action=="移动" || key=="光标")
                return this._TLPosition(job,node,cmd,d,[])
            moving := mode!="不移动" && !(d.HasProp("NoMove") && d.NoMove)
            if InStr(action,"拖拽")
                return this._TimelineAdd(job,node,"unknown",GetLang(action) " " target,0,"drag")
            smooth := moving && (!bg || d.HasProp("UseMouseSpeed") && d.UseMouseSpeed) && !(d.HasProp("LegacyBGInstant") && d.LegacyBGInstant)
                && (d.Speed!=100 || d.HasProp("IsHumanMouse") && d.IsHumanMouse)
            if smooth {
                n := key=="滚轮" ? (d.HasProp("ScrollCount") ? d.ScrollCount : 1)
                    : bg ? (d.HasProp("ClickCount") ? d.ClickCount : action=="双击" ? 2 : 1) : MMProClickCount(d)
                h := key=="滚轮" ? 0 : d.ClickTime
                pause := key=="滚轮" ? (d.HasProp("ScrollInterval") ? d.ScrollInterval : 0) : d.ClickInterval
                known := 0
                if (action=="点击" || action=="双击" || key=="滚轮") && IsInteger(n) && n>0 && n<=1000000
                    && IsInteger(h) && IsInteger(pause) && Min(h,pause)>=0 && Max(h,pause)<=2147483647
                    known := h*n+(n-1)*pause
                return this._TimelineAdd(job,node,"unknown",GetLang(mode) " → " GetLang(action) " + " known " ms",known,"smooth")
            }
            if key=="滚轮"
                return this._TLWheel(job,node,d,action,target)
            count := bg ? (d.HasProp("ClickCount") ? d.ClickCount : action == "双击" ? 2 : 1) : MMProClickCount(d)
            if (action == "双击")
                action := "点击"
            hold := d.HasProp("ClickTime") ? d.ClickTime : 50, gap := d.HasProp("ClickInterval") ? d.ClickInterval : 0
        } else if (IsObject(d) && (cmd == "后台按键" || KeyUsesTargetWindow(d))) {
            key := ""
            for k in d.KeyArr
                key .= (key == "" ? "" : "⎖") k
            target := "BG/" d.FrontStr
            action := CmdEnumKeyAct(d.Type)
            count := d.ClickCount, hold := d.ClickTime, gap := d.ClickInterval
        } else if IsObject(d) {
            if (d.HasOwnProp("IsAxis") && d.IsAxis)
                return this._TLAxisValue(job,node,d.KeyName ":" (d.HasProp("AxisValue") ? d.AxisValue : 0))
            key := d.KeyName, action := CmdEnumKeyAct(d.KeyType)
            count := d.Count, hold := d.HoldTime, gap := d.IntervalTime
        } else {
            key := args[2]
            if InStr(key, "JoyAxis") && InStr(key, ":")
                return this._TLAxisValue(job,node,key)
            action := CmdEnumKeyAct(args[3])
            if (args.Length >= 4)
                hold := args[4]
            if (args.Length >= 5)
                count := args[5]
            if (args.Length >= 6)
                gap := args[6]
        }
        if (key == "")
            return this._TimelineAdd(job, node, "unknown", label)
        if (cmd == "按键" && target == "")
            key := MySoftData.GetJoyFriendlyKey(key)
        if RegExMatch(key, "i)^Joy")
            kind := "joy"
        else if RegExMatch(key, "i)^(L|R|M|X1|X2)Button$")
            kind := "mouse"
        if RegExMatch(key,"i)^Wheel(Up|Down|Left|Right)$") {
            if !IsInteger(count) || !IsInteger(gap) || count<1 || count>1000000 || gap<0 || gap>2147483647
                return this._TimelineAdd(job,node,"unknown",key)
            b := this._TimelineAdd(job,node,"wheel",key " ×" count,(count-1)*gap,"wheel")
            b.count := count, b.pause := gap, b.key := key
            return b
        }
        identity := kind Chr(31) target Chr(31) StrLower(key)
        if job.HasOwnProp("templates") && job.templates.Count<2048 && !IsObject(d) && cmd=="按键" && raw==node.text
            job.templates[raw] := {kind:kind,key:key,identity:identity,action:action,count:count,hold:hold,gap:gap,label:label}
        return this._TLKeyEvent(job,node,raw,kind,key,target,identity,action,count,hold,gap,label)
    }

    ; held 保留最近一次按下。只有同键嵌套时才为之前的按下分配栈。
    _TLPushDown(j,b) {
        key := b.identity
        if j.held.Has(key) {
            if !j.HasOwnProp("earlierDown")
                j.earlierDown := Map()
            if !j.earlierDown.Has(key)
                j.earlierDown[key] := []
            j.earlierDown[key].Push(j.held[key])
        }
        j.held[key] := b
    }

    _TLPopDown(j,key) {
        b := j.held.Delete(key)
        if j.HasOwnProp("earlierDown") && j.earlierDown.Has(key) {
            stack := j.earlierDown[key]
            j.held[key] := stack.Pop()
            if !stack.Length
                j.earlierDown.Delete(key)
        }
        return b
    }

    _TLMarkHeld(j) {
        for key,b in j.held {
            nested := j.HasOwnProp("earlierDown") && j.earlierDown.Has(key)
            if nested {
                for i,down in j.earlierDown[key]
                    if down.mark!="fork"
                        down.mark := i==1 ? "open" : "repeat"
            }
            if b.mark!="fork"
                b.mark := nested ? "repeat" : "open"
        }
    }

    _TLKeyEvent(job,node,raw,kind,key,target,identity,action,count,hold,gap,label) {
        if job.HasOwnProp("keyEvents") && (action=="按下" || action=="松开")
            job.keyEvents[node.id] := {identity:identity,time:job.time,action:action}
        if (action == "点击") {
            if (count == 1)
                gap := 0
            if (!IsInteger(count) || !IsInteger(hold) || !IsInteger(gap) || count < 1 || hold < 0 || gap < 0
                || hold > 0x7FFFFFFFFFFFFFFF // count || (count > 1 && gap > (0x7FFFFFFFFFFFFFFF - hold*count) // (count-1)))
                return this._TimelineAdd(job, node, "unknown", key)
            b := this._TimelineAdd(job, node, kind, key (count > 1 ? " ×" count : ""), hold*count + gap*(count-1))
            b.identity := identity, b.key := key, b.target := target
            b.count := Integer(count), b.hold := Integer(hold), b.pause := Integer(gap)
            return b
        }
        if (action == "按下") {
            b := this._TimelineAdd(job, node, kind, key)
            b.identity := identity, b.key := key, b.target := target
            this._TLPushDown(job,b)
        } else if (action == "松开") {
            if (!job.held.Has(identity)) {
                b := this._TimelineAdd(job,node,kind,key,0,"up")
                b.identity := identity,b.key := key,b.target := target
                return b
            }
            b := this._TLPopDown(job,identity)
            b.finish := job.time, b.last := job.segment, b.pair := node.id
            b.release := raw, b.hold := job.time - b.start
            if (b.segment != b.last && b.mark!="fork")
                b.mark := "uncertain", b.label .= " · " b.hold " ms + T"
        } else
            this._TimelineAdd(job, node, "unknown", label)
    }
