
    ; 首次启动调试的一次性确认：F5 未开始调试时会真实执行宏，先问一句。
    ; 不能在被调用的按键回调里同步弹窗（嵌套死锁），统一延后一拍。
    _ConfirmDebugStart() {
        job := this._pendingDebugStart
        this._pendingDebugStart := ""
        if (!IsObject(job) || this._closed)
            return
        if (!RmtDialog.Confirm(GetLang("即将开始调试，宏会真实执行（键鼠会被操作）。继续吗？"), GetLang("开始调试")))
            return
        this._debugStartConfirmed := true
        if this._closed
            return
        if (job.kind == "continue")
            this.ContinueRun()
        else if job.kind=="target"
            this.RunToCursor(job.id)
        else if job.kind=="step"
            this.DoDebugStep(job.into)
    }

    ; 重置调试状态（清空位置/→标记 + 清空步入栈 + 关闭拦截钩子 + 清控制标志）
    ResetDebugState() {
        this._RestoreRootCallFrame()
        this.DebugItemID := 0
        if IsObject(this.MacroTreeViewCon)
            JumpArrowOverlay.Stop(this.MacroTreeViewCon)
        this.ClearCurrentPosition()
        if (IsObject(this.DebugStack))
            this.DebugStack := []
        this._CloseDebugHook()
        this._ClearFlags()
        ; 回到空闲：工具栏圆点收起，恢复文本模式按钮
        this._SyncDebugIndicator("")
    }

    ; 同步工具栏调试态：running = 正在逐条执行；paused = 停在某条上等下一步。
    _SyncDebugIndicator(state := "") {
        if (state!="" && this._tlVisible && IsObject(this.ui))
            this.ui.Update("MacroTimeline","TL_CANCEL","1")
        if (IsObject(this._debugToolbar))
            try this._debugToolbar.SetState(state)
        if (IsObject(this.ui)) {
            enabled := state == "" ? "True" : "False"
            opacity := state == "" ? "1" : "0.4"
            try this.ui.Update("BtnModeText", "IsEnabled", enabled)
            try this.ui.Update("BtnModeText", "Opacity", opacity)
            try this.ui.Update("EditModeCombo", "IsEnabled", enabled)
        }
    }

    ; 标记当前位置（纯指针：只改节点字段 + Cur_ 图标可见性，绝不写文本，解 G1）
    MarkCurrentPosition(itemID,force:=false) {
        if !force && this._debugDriving {
            ; 连续推进只按帧显示位置，暂停时强制补上最终落点。
            if this.HasOwnProp("_lastDebugPaint") && A_TickCount - this._lastDebugPaint < 32
                return
            this._lastDebugPaint := A_TickCount
        }
        ; 先清除旧位置
        if (this.CurrentItemID && this.CurrentItemID != itemID) {
            try this.MacroTreeViewCon.SetCurrentPos(this.CurrentItemID, false)
            catch {
                ; 旧项可能已失效或适配器不支持，忽略
            }
        }
        ; 在新项上标记（🚫 禁用 / ⎖ 容器配置项不作位置标记）
        try {
            text := this.MacroTreeViewCon.GetText(itemID)
            cleanText := CmdStripCurPos(CmdStripDebug(text))
            if (SubStr(cleanText, 1, 2) != "🚫" && SubStr(cleanText, 1, 1) != "⎖")
                this.MacroTreeViewCon.SetCurrentPos(itemID, true)
        } catch as e {
            ; 忽略
            try RMTLogDiag("调试", "标记当前位置失败: " e.Message)
        }
        this.CurrentItemID := itemID
        if (this.DebugItemID && !this._closed)
            JumpArrowOverlay.Debug(this.MacroTreeViewCon)
    }

    ; 清除当前位置标记（纯指针）
    ClearCurrentPosition() {
        if (!this.CurrentItemID)
            return
        try this.MacroTreeViewCon.SetCurrentPos(this.CurrentItemID, false)
        catch {
            ; 忽略
        }
        this.CurrentItemID := 0
    }

    ; ==================== 调试步入内核（全容器步入 + 断点，v2 §12） ====================

    ; 惰性建立调试拦截钩子（主进程调试期非空；Worker 不实例化本类 → 恒不存在）
    _EnsureDebugHook() {
        if (!MySoftData.HasProp("DebugHook"))
            MySoftData.DebugHook := { active: false, recorded: false, containerId: 0, kind: "", branchField: "", hitIndex: -1, controlType: "" }
        return MySoftData.DebugHook
    }

    ; 关闭钩子（清激活标志；保留结构供下次复用）
    _CloseDebugHook() {
        if (MySoftData.HasProp("DebugHook") && IsObject(MySoftData.DebugHook))
            MySoftData.DebugHook.active := false
    }

    ; 落位：设 DebugItemID 并标 →（纯指针，不写文本）
    _Goto(itemID) {
        this.DebugItemID := itemID
        this.MarkCurrentPosition(itemID)
        ; 停下等下一步 = 已暂停（区别于「正在逐条跑」）
        this._SyncDebugIndicator("paused")
    }

    ; 节点文本：去 →/▶/⭐（保留 🚫/⎖，供 _IsSkippable 判定）
    _RawText(id) {
        t := ""
        try t := this.MacroTreeViewCon.GetText(id)
        return CmdStripCurPos(CmdStripDebug(t))
    }

    ; 节点文本：完全清洗（去 →/▶/⭐/🚫/⎖/空格），供分支容器名比较
    _CleanText(id) {
        t := this._RawText(id)
        while (t != "") {
            ch := SubStr(t, 1, 1)
            if (ch == "🚫" || ch == "⎖" || ch == " ")
                t := SubStr(t, 2)
            else
                break
        }
        return t
    }

    _IsSkipRow(t) => SubStr(t, 1, 2) == "🚫"

    _IsCfgRow(t) => SubStr(t, 1, 1) == "⎖"

    _IsSkippable(t) => (this._IsSkipRow(t) || this._IsCfgRow(t))

    ; 单步执行用的 scratch 条目（SpecialTableItem；空表返回 ""）
    _SpecialItem() {
        ti := MySoftData.SpecialTableItem
        if (!IsObject(ti) || ti.Items.Length < 1)
            return ""
        return ti.Items[1]
    }

    ; 保留层数，不能把多层跳转压成布尔值。
    _Flags() {
        item := this._SpecialItem()
        vars := item && IsObject(item.VariableMap) ? item.VariableMap : Map()
        return {brk:vars.Get("循环-跳出", 0), skip:vars.Get("循环-下一轮", 0),
            brch:vars.Get("分支-跳出", 0), block:vars.Get("区块-跳出", 0)}
    }

    _ClearFlags() {
        item := this._SpecialItem()
        if (!item || !IsObject(item.VariableMap))
            return
        for action in FlowControlActions() {
            if item.VariableMap.Has(action)
                item.VariableMap[action] := false
        }
    }

    ; 区块直接承载子指令，分支另有真、假或条件行。只计入同类帧。
    _ExitDebugScope(levels, block) {
        while this.DebugStack.Length {
            kind := this.DebugStack[-1].kind
            if (kind != "Loop" && (kind == "Block") == block && --levels <= 0)
                break
            this.DebugStack.Pop()
        }
        return this.CompleteTopFrame()
    }

    ; 安全取同级下一条（异常 → 0）
    _SafeGetNext(id) {
        try
            return this.MacroTreeViewCon.GetNext(id)
        catch
            return 0
    }

    ; 由容器命令节点 + 钩子回报的命中分支，定位「分支容器节点」。
    ; 注：钩子 hitIndex 为 1 基（守卫直传 A_Index），故此处条件序号按 1 基计数。
    _FindBranchChild(containerID, kind, hitIndex, branchField) {
        if (kind == "Block")
            return containerID
        childID := 0
        try childID := this.MacroTreeViewCon.GetChild(containerID)
        catch
            return 0
        condIdx := 0
        condPrefix := GetLang("条件")
        defaultCondText := GetLang("条件：以上都不是")
        while (childID) {
            t := this._CleanText(childID)
            if (kind == "If" || kind == "Search" || kind == "SearchAll" || kind == "SearchPro" || kind == "SearchCombo" || kind == "SearchMulti") {
                if (branchField == "TrueMacro" && t == GetLang("真"))
                    return childID
                if (branchField == "FalseMacro" && t == GetLang("假"))
                    return childID
            }
            else if (kind == "Loop") {
                if (t == GetLang("循环体"))
                    return childID
            }
            else if (kind == "IfPro") {
                if (branchField == "DefaultMacro") {
                    if (t == defaultCondText)
                        return childID
                }
                else if (condPrefix != "" && SubStr(t, 1, StrLen(condPrefix)) == condPrefix && t != defaultCondText) {
                    condIdx += 1
                    if (condIdx == hitIndex)
                        return childID
                }
            }
            try childID := this.MacroTreeViewCon.GetNext(childID)
            catch
                break
        }
        return 0
    }

    ; 取某分支容器的「首个可执行子节点」（跳过 🚫/⎖；空 → 0）
    _FirstExecChild(parentID) {
        child := 0
        try child := this.MacroTreeViewCon.GetChild(parentID)
        catch
            return 0
        while (child) {
            if (!this._IsSkippable(this._RawText(child)))
                return child
            try child := this.MacroTreeViewCon.GetNext(child)
            catch
                break
        }
        return 0
    }

    ; 钩子命中 → 压帧 + 下潜（F6 阶段4，hook.recorded==true 时调用）
    _EnterBranchFromHook() {
        try {
            hook := MySoftData.DebugHook
            containerId := hook.containerId
            kind := hook.kind
            branchNodeId := this._FindBranchChild(containerId, kind, hook.hitIndex, hook.branchField)
            if (!branchNodeId) {
                ; H3：找不到分支节点 = 动态内容（宏操作插入串/子宏调用/图形宏）的容器被守卫拦截，
                ; 树上无对应分支可下潜。降级：视为已处理继续推进，不再 EndDebugRun（静默中止会话）。
                ; ⚠️ 分支体未执行（守卫已吞），与真实运行存在差异——Toast 明示。
                this._ClearFlags()
                Toast.Show(GetLang("该分支不支持单步，已跳过"))
                return this.AdvanceToNext()
            }
            loopCount := 0
            infinite := false
            ; N11：取「命令名」（首段）用于 GetMacroCMDData，与 OnLoop 的 StrSplit(cmd,"_")[1] 惯例一致；
            ; 绝不用 BpSig（身份签名）当命令名 —— 旧格式「循环_5」经 BpSig 会得到含 `_` 的整串而抛错。
            cmdName := StrSplit(GetCmdStr(this._CleanText(containerId)), "_")[1]
            if (kind == "Loop") {
                Data := GetMacroCMDData(cmdName)
                if (Data.LoopCount == -1)
                    infinite := true
                else {
                    v := ""
                    hasValue := TryGetTabVarValue(&v, MySoftData.SpecialTableItem, 1, Data.LoopCount)
                    loopCount := hasValue ? Integer(v) : 0
                }
            }
            frame := { containerId: containerId, kind: kind, serial: cmdName, branchNodeId: branchNodeId, branchField: hook.branchField, controlType: hook.controlType, iterIndex: (kind == "Loop") ? 1 : 0, loopCount: loopCount, infinite: infinite, returnNextId: this._SafeGetNext(containerId) }
            ; 自动展开父容器 + 分支容器，保证 → 可见（v1 §3.6）
            try this.MacroTreeViewCon.Modify(containerId, "Expand")
            if (branchNodeId != containerId)
                try this.MacroTreeViewCon.Modify(branchNodeId, "Expand")
            this.DebugStack.Push(frame)
            ; 循环帧：镜像 OnLoop 在体执行前设置「循环次数」，供体内指令读取
            if (kind == "Loop") {
                item := this._SpecialItem()
                if (item && IsObject(item.VariableMap) && item.VariableMap.Has("循环次数"))
                    item.VariableMap["循环次数"] := frame.iterIndex
            }
            ; N1：镜像 OnLoop「写 循环次数:=A_Index → 判本轮条件 → 不通过整轮 break」
            ; （MacroUtil:868-870/:898-900，无限循环分支 :869 同样每轮判）——条件首轮即假时
            ; 真身体一次不进，调试也不得潜入（旧实现无条件直潜 → 恒多跑 1 轮体）。
            ; 判定必须放在 Push+写 循环次数 之后（条件可引用 {循环次数}，与 H1 同理）。
            if (kind == "Loop" && !this._EvalLoopCondition(frame)) {
                this.DebugStack.Pop()
                return this._ResumeAfterFrame(frame)
            }
            first := this._FirstExecChild(branchNodeId)
            if (!first)                                 ; 空分支体 → 立即结算（解 G4）
                return this.CompleteTopFrame()
            this._Goto(first)
        } catch as e {
            try RMTLogUi("调试", "进入分支体失败: " e.Message, RMT_LV_WARN)
            this._ClearFlags()
            this.EndDebugRun()
        }
    }

    ; 帧结算：某帧分支体已执行到末尾（GetNext==0）时调用。
    ; 语义 = 运行时「容器执行完毕 → HandleControlType 设标志 → 所在块 for 逐层消费」的复刻。
    CompleteTopFrame() {
        try {
            if (this.DebugStack.Length == 0) {
                this.EndDebugRun()
                return
            }
            frame := this.DebugStack.Pop()
            ; (1) 镜像 HandleControlType：分支体跑完后设本帧分支 ControlType
            ;     （Loop 帧 controlType 恒为 "" → no-op，与 OnLoop 不调 HandleControlType 一致）
            if (frame.controlType != "" && frame.controlType != "无")
                HandleControlType(MySoftData.SpecialTableItem, 1, frame.controlType)
            ; (2) 读取控制标志
            f := this._Flags()
            ; (3) 判定优先级：循环-跳出 > 循环-跳过本轮 > 分支-跳出 > 无
            if (f.brk) {
                this._ClearFlags()
                return this._PopToNearestLoop(f.brk)
            }
            if (f.skip) {
                this._ClearFlags()
                return this._SkipToNearestLoopIteration(f.skip)
            }
            if (f.brch) {
                this._ClearFlags()
                return this.CompleteTopFrame()
            }
            ; (4) 无控制标志 → 正常回落。
            ;     Loop 帧 → 进入下一轮（计数/条件判定在 _NextLoopIteration 内）
            this._ClearFlags()
            if (frame.kind == "Loop")
                return this._NextLoopIteration(frame)
            return this._ResumeAfterFrame(frame)
        } catch as e {
            try RMTLogUi("调试", "恢复执行失败: " e.Message, RMT_LV_WARN)
            this._ClearFlags()
            this.EndDebugRun()
        }
    }

    ; 只按循环帧计层，不把中间的分支算作循环。
    _PopToNearestLoop(levels := 1) {
        loop {
            if (this.DebugStack.Length == 0) {
                this.EndDebugRun()
                return
            }
            f := this.DebugStack.Pop()
            if (f.kind == "Loop") {
                if (--levels > 0)
                    continue
                if (f.returnNextId) {
                    this._Goto(f.returnNextId)
                    return
                }
                return this.CompleteTopFrame()
            }
            ; M1：真实传播途中，中间容器完成仍执行其 HandleControlType（OnCompare:686-687 等）；
            ; 调试弹帧须镜像，否则隔层控制类型（如 分支-跳出）永久丢失
            if (f.controlType != "" && f.controlType != "无")
                HandleControlType(MySoftData.SpecialTableItem, 1, f.controlType)
            ; N3（QA ISSUE-1）：合法消费点（CompleteTopFrame/H2）都在调用本助手前读+清标志，
            ; 此处是唯一「无消费点」的裸置位——真身中该标志由紧邻块级 for 立即消费
            ; （MacroUtil:94-96），弹帧 unwind 本身就是那次消费的镜像 → 置位后立即清除，
            ; 严禁残留到下一帧结算（否则跨帧 unwind 会多弹一层/误终止循环）。
            this._ClearFlags()
        }
    }

    ; 循环-跳过本轮：进入指定层循环的下一轮。
    _SkipToNearestLoopIteration(levels := 1) {
        loop {
            if (this.DebugStack.Length == 0) {
                this.EndDebugRun()
                return
            }
            f := this.DebugStack.Pop()
            if (f.kind == "Loop") {
                if (--levels > 0)
                    continue
                return this._NextLoopIteration(f)
            }
            ; M1：同 _PopToNearestLoop，镜像中间容器的 HandleControlType
            if (f.controlType != "" && f.controlType != "无")
                HandleControlType(MySoftData.SpecialTableItem, 1, f.controlType)
            ; N3：同 _PopToNearestLoop——置位后立即清除，防止残留污染下一帧结算
            this._ClearFlags()
        }
    }

    ; 正常回落：回「容器所在块」的下一条；容器是该块末尾 → 结算父帧
    _ResumeAfterFrame(frame) {
        if (frame.returnNextId) {
            this._Goto(frame.returnNextId)
            return
        }
        return this.CompleteTopFrame()
    }

    ; 循环下一轮：严格镜像真身 OnLoop（MacroUtil:896-919）的轮内次序——
    ;   ①计数边界：loop Value 至多 Value 轮，第 N+1 轮不存在 → 不写「循环次数」、不判条件，直接回落
    ;   ②先写 循环次数:=candidate（H1 修复：真身每轮「先写 A_Index → 再判条件」，
    ;     条件引用 {循环次数} 时必须看到本轮序号；旧实现先判后写 → 恒多跑一轮）
    ;   ③判条件（复用真身 GetLoopState）；失败 → 停在 candidate（真身失败轮同样保留该值，L1 同步对齐）
    ;   ④通过 → iterIndex:=candidate、重新压帧、下潜执行本轮体
    ; 必须重新 Push(frame)：本帧在 CompleteTopFrame 中已被弹出，若不再入栈，
    ; 体末再次 CompleteTopFrame 会误 Pop 父帧。
    _NextLoopIteration(frame) {
        candidate := frame.iterIndex + 1
        if (!frame.infinite && candidate > frame.loopCount)
            return this._ResumeAfterFrame(frame)
        item := this._SpecialItem()
        if (item && IsObject(item.VariableMap) && item.VariableMap.Has("循环次数"))
            item.VariableMap["循环次数"] := candidate
        if (!this._EvalLoopCondition(frame))
            return this._ResumeAfterFrame(frame)
        frame.iterIndex := candidate
        this.DebugStack.Push(frame)          ; 重新入栈：本帧继续追踪下一轮
        first := this._FirstExecChild(frame.branchNodeId)
        if (!first) {                        ; 体结构异常/无内容 → 安全回落，勿递归 CompleteTopFrame
            this.DebugStack.Pop()
            return this._ResumeAfterFrame(frame)
        }
        this._Goto(first)
    }

    ; 重判循环条件：复用运行时 GetLoopState（MacroUtil.ahk，一行不改）
    ; 被 _NextLoopIteration 调用；cmd 传 frame.serial（命令名首段）、index 恒为 1，
    ; 与 OnLoop 内 GetLoopState(tableItem, cmd, index, Data) 等价。
    _EvalLoopCondition(frame) {
        try {
            Data := GetMacroCMDData(frame.serial)
            return GetLoopState(MySoftData.SpecialTableItem, frame.serial, 1, Data)
        } catch as e {
            try RMTLogDiag("调试", "求值循环条件失败: " e.Message)
            return false
        }
    }

    ; 结束调试运行：若在子宏调用栈中则弹出并返回父宏，否则清状态并提示
    EndDebugRun() {
        if (this._EnsureCallStack().Length > 0) {
            this._PopCallFrame()
            return
        }
        this.ResetDebugState()
        Toast.Show(GetLang("单步运行结束"))
    }

    ; 「继续」(F5)：到下一断点；无断点 → 跑到宏结束（IDE 语义，删去旧 F7 的零断点早退）。
    ; F1：起始/上次停留节点即使本身是断点，也先执行一步 —— 否则连按会在同一断点原地复停。
    ; 走步入引擎逐条执行；maxSteps 兜底防止异常宏卡死。
    _DriveDebugSteps(method,args*) {
        if this._debugDriving
            return
        this._debugDriving := true
        try this.%method%(args*)
        finally {
            this._debugDriving := false
            if this.DebugItemID && !this._closed {
                this.MarkCurrentPosition(this.DebugItemID,true)
                this._SyncDebugIndicator("paused")
            }
        }
    }

    ContinueRun() => this._DriveDebugSteps("_ContinueSteps")
    StepOut() => this._DriveDebugSteps("_LeaveSteps")
    RunToCursor(target:=0,occurrence:=1,skipCurrent:=false) {
        if !this.DebugItemID && !this._debugStartConfirmed && this._tlVisible && !this._sideMode {
            this._pendingDebugStart := {kind:"target",id:target ? target : this.CurItemID}
            SetTimer(this._debugStartTimer,-1)
            return
        }
        this._DriveDebugSteps("_TargetSteps",target,occurrence,skipCurrent)
    }

    _ContinueSteps() {
        if this._closed
            return
        tableItem := MySoftData.SpecialTableItem
        if (tableItem.Items.Length >= 1 && tableItem.Items[1].ColorState != 0)
            return
        maxSteps := 100000
        steps := 0
        deadline := A_TickCount + 120000            ; V2：2 分钟硬上限（继续=跑到断点，批量执行请用 Ctrl+F5）
        ; 无会话 → 定位起点（=IDE F5 启动）
        if (this.DebugItemID == 0) {
            ; 首次从「未开始调试」状态按 F5 会真实逐条执行宏（键鼠真的在动），
            ; 给一次确认，避免误按后在游戏/工作窗口中乱动。确认过就记住，不再打扰。
            if (!this._debugStartConfirmed) {
                this._pendingDebugStart := {kind: "continue"}
                SetTimer(this._debugStartTimer, -1)
                return
            }
            MyCMDTipGui.Hide()
            id := this.FindDebugStartItem()
            if (!id)
                id := this.MacroTreeViewCon.GetNext(0)
            if (!id) {
                Toast.Show(GetLang("无可运行指令"))
                return
            }
            this._Goto(id)
        }
        this._ClearFlags()                          ; V3：清上次运行残留控制标志（Kill 强杀时 OnLoop 未消费 → 脏标志误读）
        this.DoDebugStep()                          ; F1：先执行一步保进度
        loop {
            if (++steps > maxSteps) {
                this.ResetDebugState()
                Toast.Show(GetLang("调试步骤过多，已退出"))
                return
            }
            if (A_TickCount > deadline) {           ; V2：时间兜底（无人值守冻结逃生）
                this.ResetDebugState()
                Toast.Show(GetLang("调试运行超时，已退出"))
                return
            }
            cur := this.DebugItemID
            if (!cur)                               ; 宏结束（EndDebugRun 已清态）
                return
            if (this._IsSkippable(this._RawText(cur))) {   ; 不可执行项 → 只推进
                this.AdvanceToNext()
                continue
            }
            if (this.MacroTreeViewCon.IsBreakPoint(cur) && this._ShouldPauseAtBp(cur))   ; 新抵达断点 → 停在此（下次执行）
                return
            this.DoDebugStep()                      ; 继续执行一步（容器则步入）
        }
    }

    ; 步入（F11）：进入容器分支（=旧 F6 语义，零算法改动）
    StepInto() => this._DriveDebugSteps("DoDebugStep", true)

    ; 步进（F10）：不进入容器，整体真实执行（into=false → 不给 hook 置 active，容器整段运行）
    StepOver() => this._DriveDebugSteps("DoDebugStep", false)

    ; 重新执行：终止当前运行并重置调试状态，回到起点等待下一步
    RestartDebug() {
        if this._closed
            return
        KillSingleTableMacro(MySoftData.SpecialTableItem)
        this.ResetDebugState()
        MyCMDTipGui.Hide()
        id := this.FindDebugStartItem()
        if (!id)
            id := this.MacroTreeViewCon.GetNext(0)
        if (!id) {
            Toast.Show(GetLang("无可运行指令"))
            return
        }
        this._Goto(id)
    }

    ; 步出（Shift+F11）：跑完/离开当前帧再停（字面帧退出，Q-B）。into=false：不调试嵌套容器内部。
    _LeaveSteps() {
        tableItem := MySoftData.SpecialTableItem
        if (tableItem.Items.Length >= 1 && tableItem.Items[1].ColorState != 0)
            return
        if (this.DebugItemID == 0) {
            Toast.Show(GetLang("请先开始调试"))
            return
        }
        depth := this.DebugStack.Length
        callDepth := this._EnsureCallStack().Length
        if (depth == 0 && callDepth == 0) {         ; 顶层且不在子宏调用帧中
            Toast.Show(GetLang("已在顶层，运行到结束"))
            return this.ContinueRun()
        }
        maxSteps := 100000
        steps := 0
        deadline := A_TickCount + 120000            ; V2：时间兜底（无限循环步出防冻结）
        loop {
            if (++steps > maxSteps) {
                this.ResetDebugState()
                Toast.Show(GetLang("调试步骤过多，已退出"))
                return
            }
            if (A_TickCount > deadline) {
                this.ResetDebugState()
                Toast.Show(GetLang("调试运行超时，已退出"))
                return
            }
            this.DoDebugStep(false)                 ; 只关心当前帧何时结束
            if (this._EnsureCallStack().Length < callDepth) ; 已离开当前调用帧 → 停
                return
            if (this.DebugStack.Length < depth)     ; 已离开当前帧 → 停
                return
            if (this.DebugItemID == 0)              ; 宏结束（EndDebugRun 已清态）
                return
        }
    }

    ; 运行到光标处（Ctrl+F10）：跑到 CurItemID；到达即停（不执行目标，等价 IDE 停在该行前）
    _TargetSteps(target,occurrence,skipCurrent) {
        tableItem := MySoftData.SpecialTableItem
        if (tableItem.Items.Length >= 1 && tableItem.Items[1].ColorState != 0)
            return
        target := target ? target : this.CurItemID
        if (!target) {
            Toast.Show(GetLang("请先选中要运行的指令"))
            return
        }
        try t := this.MacroTreeViewCon.GetText(target)
        catch {
            Toast.Show(GetLang("目标指令已失效"))
            return
        }
        if (t == "") {                              ; V1：死 id 适配器返回 "" 不抛错 → 显式判死
            Toast.Show(GetLang("目标指令已失效"))
            return
        }
        ; 🚫/⎖ 永被跳过 → 预拒绝（不启动）
        if (SubStr(t, 1, 2) == "🚫" || SubStr(t, 1, 1) == "⎖") {
            Toast.Show(GetLang("该指令不可作为运行目标"))
            return
        }
        ; 无会话 → 定位起点
        if (this.DebugItemID == 0) {
            MyCMDTipGui.Hide()
            id := this.FindDebugStartItem()
            if (!id)
                id := this.MacroTreeViewCon.GetNext(0)
            if (!id) {
                Toast.Show(GetLang("无可运行指令"))
                return
            }
            this._Goto(id)
        }
        this._ClearFlags()                          ; V3：同 ContinueRun，清残留控制标志
        if (this.DebugItemID == target && occurrence==1 && !skipCurrent) {           ; Q-D：原地不动
            Toast.Show(GetLang("已停在光标处"))
            return
        }
        maxSteps := 100000
        steps := 0
        deadline := A_TickCount + 120000            ; V2：时间兜底
        loop {
            if (++steps > maxSteps) {
                this.ResetDebugState()
                Toast.Show(GetLang("调试步骤过多，已退出"))
                return
            }
            if (A_TickCount > deadline) {
                this.ResetDebugState()
                Toast.Show(GetLang("调试运行超时，已退出"))
                return
            }
            cur := this.DebugItemID
            if (!cur) {                             ; 宏结束/跨分支/被删
                Toast.Show(GetLang("未到达光标处，已运行到结束"))
                return
            }
            if (this._IsSkippable(this._RawText(cur))) {   ; 不可执行项 → 只推进
                this.AdvanceToNext()
                continue
            }
            if (cur == target && !skipCurrent && --occurrence==0)
                return
            skipCurrent := false
            this.DoDebugStep()                      ; 步入语义：保证分支内目标可达
        }
    }

    ; 深度遍历整棵逻辑树，收集带断点（debugBp）节点的命令签名，规范化为 ",sig1,sig2,"
    GetTreeBreakpoints() {
        seen := Map(), result := ""
        this._CollectBpSigs(this.MacroTreeViewCon.roots, seen, &result)
        return result == "" ? "" : result ","
    }

    ; 保留首次出现的树序。用签名集合去重，避免大量断点两两比较。
    _CollectBpSigs(nodes, seen, &result) {
        for node in nodes {
            if node.debugBp {
                t := CmdStripCurPos(CmdStripDebug(node.text))
                if (t != "" && SubStr(t, 1, 1) != "⎖") {
                    sig := BpSig(t)
                    if (sig != "" && !seen.Has(sig)) {
                        seen[sig] := true
                        result .= "," sig
                    }
                }
            }
            if node.children.Length
                this._CollectBpSigs(node.children, seen, &result)
        }
    }

    ; 与 BpStrHas 一样忽略大小写，只匹配逗号分隔的完整签名。
    _ApplyBreakpoints(bpStr) {
        if (bpStr == "")
            return
        signatures := Map()
        signatures.CaseSense := "Off"
        for sig in StrSplit(bpStr, ",")
            if (sig != "")
                signatures[sig] := true
        tree := this.MacroTreeViewCon
        for id, node in tree.nodes {
            if node.debugBp
                continue
            t := CmdStripCurPos(CmdStripDebug(node.text))
            if (t != "" && SubStr(t, 1, 1) != "⎖" && signatures.Has(BpSig(t)))
                tree.SetBreakPoint(id, true)
        }
    }

    ; 断点变更：刷新本地缓存 + 通知宿主写回（侧栏宿主 → _WriteSideTreeBreakpoints）
    _NotifyBpChanged() {
        bpStr := this.GetTreeBreakpoints()
        this._bpStr := bpStr
        if (IsObject(this.OnBpChanged))
            try this.OnBpChanged.Call(bpStr)
    }

    ; 单步一次：定位 → 跳过不可执行 → 执行一步（into 语义见阶段3）→ 推进
    ; into=true（步入 F11）：容器被钩子拦截 → 下潜分支
    ; into=false（步进 F10 / 步出 / 继续内部推进）：不给 hook 置 active → 容器整体真实执行（天然 Step Over）
    DoDebugStep(into := true) {
        if !this.DebugItemID && !this._debugStartConfirmed && this._tlVisible && !this._sideMode {
            this._pendingDebugStart := {kind:"step",into:into}
            SetTimer(this._debugStartTimer,-1)
            return
        }
        if this._closed
            return
        tableItem := MySoftData.SpecialTableItem
        if (tableItem.Items.Length >= 1 && tableItem.Items[1].ColorState != 0)
            return
        ; 一旦真正开始执行，工具栏切到「运行中」
        this._SyncDebugIndicator("running")
        ; 阶段1: 定位（首次或终止后，查找⭐起点或第一项）
        if (this.DebugItemID == 0) {
            MyCMDTipGui.Hide()
            this.DebugItemID := this.FindDebugStartItem()
            if (!this.DebugItemID)
                this.DebugItemID := this.MacroTreeViewCon.GetNext(0)
            this._ClearFlags()                      ; V3：清上次运行残留控制标志
        }
        if (!this.DebugItemID)
            return
        try
            CurCMD := this.MacroTreeViewCon.GetText(this.DebugItemID)
        catch {
            this.EndDebugRun()
            return
        }
        if (CurCMD == "") {                         ; V1：死 id 适配器返回 "" 不抛错 → 显式判死
            this.EndDebugRun()
            return
        }
        ; 阶段2: 跳过不可执行项（🚫禁用和⎖容器配置），自动推进不消耗步数
        while (SubStr(CurCMD, 1, 2) == "🚫" || SubStr(CurCMD, 1, 1) == "⎖") {
            this.AdvanceToNext()
            if (!this.DebugItemID)
                return
            try
                CurCMD := this.MacroTreeViewCon.GetText(this.DebugItemID)
            catch {
                this.EndDebugRun()
                return
            }
            if (CurCMD == "") {                     ; V1：死 id 判死（同上）
                this.EndDebugRun()
                return
            }
        }
        ; 阶段3: 标记当前位置 → 激活钩子（active=into）→ 执行单条
        this.MarkCurrentPosition(this.DebugItemID)
        hook := ""
        try {
            CleanCMD := CmdStripCurPos(CmdStripDebug(CurCMD))
            ; 还原格式化的手柄键名后执行
            CleanCMD := MySoftData.ParseCmdJoyDisplay(CleanCMD)
            CurLangCMD := GetLangMacro(CleanCMD, 2)
            SplitSerialTextAndNumbers(StrSplit(CurLangCMD, "_", , 2)[1], &command, &numbers)
            if (into && command == "宏操作" && this._TryStepIntoSubMacro(CurLangCMD))
                return
            ; F8：钩子建立/激活一并纳入 try，避免 _EnsureDebugHook 异常外抛
            hook := this._EnsureDebugHook()
            if (IsObject(hook)) {
                hook.recorded := false            ; ★每步复位，杜绝上一步残留
                hook.containerId := this.DebugItemID
                ; 宏操作插入的指令没有对应树节点，作为一条指令完整执行。
                hook.active := into && command != "宏操作"
            }
            ok := RunEditorMacroPreview(CurLangCMD, true, this.WindowBindingContext)
            if (!ok || !this.DebugItemID) {
                this.ResetDebugState()
                return
            }
        } catch as e {
            ; 兜底契约：异常即关钩子 + 清标志 + 退出调试（宁可退出，绝不继续不一致状态）
            try RMTLogUi("调试", "单步执行异常，已退出调试: " e.Message, RMT_LV_WARN)
            this._ClearFlags()
            this.ResetDebugState()
            Toast.Show(GetLang("调试状态异常，已退出调试"))
            return
        } finally {
            if (IsObject(hook))
                hook.active := false
        }
        ; 单步执行跳转后立即按调试栈结算，避免先执行本应跳过的同级指令。
        flags := this._Flags()
        if (flags.brk || flags.skip || flags.brch || flags.block) {
            this._ClearFlags()
            if (flags.brk)
                return this._PopToNearestLoop(flags.brk)
            if (flags.skip)
                return this._SkipToNearestLoopIteration(flags.skip)
            if (flags.block)
                return this._ExitDebugScope(flags.block, true)
            if (command == "流程控制")
                return this._ExitDebugScope(flags.brch, false)
            return this.CompleteTopFrame()
        }
        ; 阶段4: 按 hook.recorded 分叉——容器被拦截则步入，否则推进到下一项
        if (IsObject(hook) && hook.recorded) {
            this._EnterBranchFromHook()
            return
        }
        this.AdvanceToNext()
    }

    ; 推进到下一个可执行位置；同级耗尽时结算栈顶帧（栈空则结束）
    AdvanceToNext() {
        ; V1：当前节点已被删除（死 id）时 GetNext 会误判「体末」→ 显式判死退出
        try {
            if (this.MacroTreeViewCon.GetText(this.DebugItemID) == "") {
                this.EndDebugRun()
                return
            }
        } catch as e {
            try RMTLogUi("调试", "读取当前节点失败，已结束调试: " e.Message, RMT_LV_WARN)
            this.EndDebugRun()
            return
        }
        try
            nextID := this.MacroTreeViewCon.GetNext(this.DebugItemID)
        catch {
            this.EndDebugRun()
            return
        }
        if (nextID) {
            this.DebugItemID := nextID
            this.MarkCurrentPosition(nextID)
            return
        }
        this.CompleteTopFrame()
    }

    ; 递归遍历整个TreeView（含子分支），查找带⭐的调试起点项
    FindDebugStartItem(startID := 0) {
        itemID := this.MacroTreeViewCon.GetNext(startID)
        while (itemID) {
            try
                text := this.MacroTreeViewCon.GetText(itemID)
            catch {
                try
                    itemID := this.MacroTreeViewCon.GetNext(itemID)
                catch
                    break
                continue
            }
            ; 当前项就是调试起点
            if (CmdIsDebug(text))
                return itemID
            ; 递归检查子分支（支持任意层级嵌套）
            found := this._FindStarInChildren(itemID)
            if (found)
                return found
            try
                itemID := this.MacroTreeViewCon.GetNext(itemID)
            catch
                break
        }
        return 0
    }

    ; 在指定节点的所有后代中递归查找⭐
    _FindStarInChildren(parentID) {
        try
            childID := this.MacroTreeViewCon.GetChild(parentID)
        catch
            return 0
        while (childID) {
            try
                childText := this.MacroTreeViewCon.GetText(childID)
            catch {
                try
                    childID := this.MacroTreeViewCon.GetNext(childID)
                catch
                    break
                continue
            }
            if (CmdIsDebug(childText))
                return childID
            ; 递归深入子节点的子节点
            deeper := this._FindStarInChildren(childID)
            if (deeper)
                return deeper
            try
                childID := this.MacroTreeViewCon.GetNext(childID)
            catch
                break
        }
        return 0
    }

    ; 新旧起点一起撤销、写回各自的分支，保留节点 ID 和折叠状态。
    _ToggleDebugStart(cmd) {
        id := this.CurItemID
        tree := this.MacroTreeViewCon
        if (!tree.nodes.Has(id))
            return
        this._PushUndo()
        this.ResetDebugState()
        changed := [tree.nodes[id]]
        removing := CmdIsDebug(cmd)
        if (!removing) {
            for otherID, node in tree.nodes {
                if (otherID != id && CmdIsDebug(node.text)) {
                    tree.Modify(otherID, , CmdStripDebug(node.text))
                    changed.Push(node)
                }
            }
        }
        tree.Modify(id, , removing ? CmdStripDebug(cmd) : CmdDebugMark() cmd)
        this._CommitNodeEdits(changed)
        this._NotifyMacroChanged()
    }

    ; ==================== 同窗口子宏步入 / 调用栈 / 步出 ====================

    _EnsureCallStack() {
        if (!this.HasOwnProp("_callStack") || !IsObject(this._callStack))
            this._callStack := []
        return this._callStack
    }

    _UpdateCallStackTitle() {
        if (!IsObject(this.ui))
            return
        stack := this._EnsureCallStack()
        if (stack.Length == 0) {
            if (this.HasOwnProp("_baseDebugTitle") && this._baseDebugTitle != "") {
                try this.ui.Update("Window", "Title", this._baseDebugTitle)
                try this.ui.Update("MacroTitleText", "Text", this._baseDebugTitle)
                this._baseDebugTitle := ""
            }
            return
        }
        baseTitle := (this.HasOwnProp("_baseDebugTitle") && this._baseDebugTitle != "")
            ? this._baseDebugTitle : (IsObject(this.Gui) ? this.Gui.Title : "")
        this._baseDebugTitle := baseTitle
        chain := ""
        for frame in stack {
            chain .= (chain == "" ? "" : " → ") frame.label
        }
        newTitle := baseTitle "  [" chain "]"
        try this.ui.Update("Window", "Title", newTitle)
        try this.ui.Update("MacroTitleText", "Text", newTitle)
    }

    _TryStepIntoSubMacro(curLangCMD) {
        serial := StrSplit(curLangCMD, "_", , 2)[1]
        Data := GetMacroCMDData(serial)
        if (!IsObject(Data) || !Data.HasOwnProp("CallType") || Data.CallType != "插入到当前宏")
            return false
        if (!Data.HasOwnProp("MacroType") || Data.MacroType == "当前宏")
            return false
        targetID := Data.HasOwnProp("Serial") ? Data.Serial : ""
        macroItem := GetMacroTypeTargetTable(Data.MacroType, targetID)
        if (!macroItem)
            return false
        macroIndex := GetItemIndexInTable(macroItem, targetID)
        if (!macroIndex)
            return false
        targetItem := macroItem.Items[macroIndex]
        if (!IsObject(targetItem) || targetItem.Macro == "" || IsMacroFirstCmdGraphStart(targetItem.Macro))
            return false
        label := (Data.HasOwnProp("AutoRemark") && Data.AutoRemark != "")
            ? Data.AutoRemark
            : ((targetItem.HasOwnProp("Remark") && targetItem.Remark != "") ? targetItem.Remark : targetID)
        stack := this._EnsureCallStack()
        frame := {
            title: IsObject(this.Gui) ? this.Gui.Title : "",
            macroText: this.GetTreeMacroStr(0),
            itemPath: this._GetTreeNodePath(this.DebugItemID),
            debugStack: this.DebugStack,
            bpStr: this._bpStr,
            label: label
        }
        stack.Push(frame)
        this._bpStr := ""
        this.DebugStack := []
        this._inCallFrameSwitch := true
        try this.InitTreeView(targetItem.Macro)
        finally this._inCallFrameSwitch := false
        startId := this.FindDebugStartItem()
        if (!startId)
            startId := this.MacroTreeViewCon.GetNext(0)
        this.DebugItemID := startId
        if (startId)
            this.MarkCurrentPosition(startId, true)
        this._UpdateCallStackTitle()
        return true
    }

    _PopCallFrame() {
        stack := this._EnsureCallStack()
        if (stack.Length == 0)
            return false
        frame := stack.Pop()
        this._bpStr := frame.bpStr
        this._inCallFrameSwitch := true
        try this.InitTreeView(frame.macroText)
        finally this._inCallFrameSwitch := false
        this.DebugStack := frame.debugStack
        this.DebugItemID := this._FindTreeNodeByPath(frame.itemPath)
        this._UpdateCallStackTitle()
        if (this.DebugItemID) {
            this.MarkCurrentPosition(this.DebugItemID, true)
            this.AdvanceToNext()
        }
        return true
    }

    _GetTreeNodePath(itemId) {
        path := []
        tree := this.MacroTreeViewCon
        cur := itemId
        while (cur) {
            parent := 0
            try parent := tree.GetParent(cur)
            idx := 0
            sib := 0
            try sib := parent ? tree.GetChild(parent) : tree.GetNext(0)
            while (sib) {
                idx++
                if (sib == cur)
                    break
                try sib := tree.GetNext(sib)
                catch
                    break
            }
            if (idx == 0)
                break
            path.InsertAt(1, idx)
            cur := parent
        }
        return path
    }

    _FindTreeNodeByPath(path) {
        if (!IsObject(path) || path.Length == 0)
            return 0
        tree := this.MacroTreeViewCon
        parent := 0
        for targetIdx in path {
            sib := 0
            try sib := parent ? tree.GetChild(parent) : tree.GetNext(0)
            idx := 0
            found := 0
            while (sib) {
                idx++
                if (idx == targetIdx) {
                    found := sib
                    break
                }
                try sib := tree.GetNext(sib)
                catch
                    break
            }
            if (!found)
                return 0
            parent := found
        }
        return parent
    }

    _RestoreRootCallFrame() {
        stack := this._EnsureCallStack()
        if (stack.Length == 0)
            return
        root := stack[1]
        this._callStack := []
        this._bpStr := root.bpStr
        this._inCallFrameSwitch := true
        try this.InitTreeView(root.macroText)
        finally this._inCallFrameSwitch := false
        this._UpdateCallStackTitle()
    }

    ; ==================== 条件断点（持久化到 Cache/BpConds.json） ====================

    _BpCondsPath() => A_ScriptDir "\Cache\BpConds.json"

    _EnsureBpConds() {
        if (this.HasOwnProp("_bpConds") && IsObject(this._bpConds))
            return this._bpConds
        this._bpConds := Map()
        path := this._BpCondsPath()
        if (FileExist(path)) {
            try {
                raw := FileRead(path, "UTF-8")
                obj := JSON.parse(raw, , false)
                if (obj is Map) {
                    for k, v in obj
                        this._bpConds[String(k)] := String(v)
                }
            } catch {
                this._bpConds := Map()
            }
        }
        return this._bpConds
    }

    _SaveBpConds() {
        conds := this._EnsureBpConds()
        path := this._BpCondsPath()
        dir := A_ScriptDir "\Cache"
        if (!DirExist(dir))
            DirCreate(dir)
        f := FileOpen(path, "w", "UTF-8")
        if (IsObject(f)) {
            f.Write(JSON.stringify(conds))
            f.Close()
        }
    }

    GetBreakpointCondition(itemId) {
        sig := BpSig(this._RawText(itemId))
        if (sig == "")
            return ""
        conds := this._EnsureBpConds()
        return conds.Has(sig) ? conds[sig] : ""
    }

    SetBreakpointCondition(itemId, cond) {
        sig := BpSig(this._RawText(itemId))
        if (sig == "")
            return false
        conds := this._EnsureBpConds()
        cond := Trim(String(cond))
        if (cond == "") {
            if (conds.Has(sig))
                conds.Delete(sig)
        } else {
            conds[sig] := cond
        }
        this._SaveBpConds()
        return true
    }

    _ShouldPauseAtBp(itemId) {
        cond := this.GetBreakpointCondition(itemId)
        if (cond == "")
            return true
        varMap := Map()
        try {
            ti := MySoftData.SpecialTableItem
            if (IsObject(ti) && ti.Items.Length >= 1 && IsObject(ti.Items[1].VariableMap))
                varMap := ti.Items[1].VariableMap
        }
        return this._EvalBpCond(cond, varMap)
    }

    _ShowBpCondDialog(itemId, curCond) {
        title := GetLang("条件断点")
        titleHeight := "30"
        btnStyle := XamlFluentButtonStyle()
        okStyle := XamlFluentPrimaryButtonStyle()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        main._IsCommandEditor := true
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("StackPanel").Grid_Row(1).Margin("12,8,12,12")

        CmdEditorForm.Label(body, "表达式").Width("Auto")
        exprRow := body.Add("Grid").Margin("0,4,0,0")
        exprRow.Cols("*", "6", "26")
        exprRow.Add("TextBox").Name("BpCondInput").Grid_Column(0).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").Padding("4,0").FontSize("11")
            .Style("{StaticResource RmtSingleLineTextBox}").Text(curCond)
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        clearExpr := exprRow.Add("Button").Name("BpCondClear").Grid_Column(2).Width(26).Height(26).MinHeight(26)
            .Content(Chr(0xE74D)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12")
            .Cursor("Hand").ToolTip(GetLang("清空")).Padding("0")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
            .Foreground("{DynamicResource ErrorColor}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        clearExpr.InjectResources(btnStyle)

        varNames := GetGuiVarReferences()
        varRow := body.Add("Grid").Cols(CmdEditorForm.LabelWidth(), "*", "Auto").Margin("0,8,0,0")
        CmdEditorForm.Label(varRow, "变量")
        varCombo := varRow.Add("ComboBox").Name("BpVarCombo").Grid_Column(1).Height(26).MinHeight(26)
            .VerticalContentAlignment("Center").FontSize("11")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        for vn in varNames {
            if (vn != "")
                varCombo.Add("ComboBoxItem").Content(vn)
        }
        if (varNames.Length > 0)
            varCombo.SelectedIndex("0")
        addVarBtn := varRow.Add("Button").Grid_Column(2).Name("BpAddVar").Content(GetLang("添加"))
            .Width(52).Height(26).MinHeight(26).Margin("8,0,0,0").Cursor("Hand")
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
        addVarBtn.InjectResources(btnStyle)

        opLabelRow := body.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center").Margin("0,8,0,0")
        CmdEditorForm.Label(opLabelRow, "运算符").Width("Auto")
        opHelpBtn := opLabelRow.Add("Button").Name("BpOpHelp")
            .Content(Chr(0xE946)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12")
            .Width(20).Height(20).MinHeight(20).Margin("6,0,0,0").Padding("0")
            .Cursor("Hand").ToolTip(GetLang("运算符优先级"))
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
            .Foreground("{DynamicResource TextSub}").Background("Transparent")
            .BorderBrush("Transparent").BorderThickness("0")
        opHelpBtn.InjectResources(btnStyle)
        opGroups := [
            ["+", "-", "*", "/", "%", "(", ")"],
            [">", "<", ">=", "<=", "==", "!=", "&&", "||", "!"],
            ["true", "false"]
        ]
        opIdx := 0
        opMap := []
        for gIdx, group in opGroups {
            row := body.Add("StackPanel").Orientation("Horizontal").Margin(gIdx == 1 ? "0,4,0,0" : "0,0,0,0")
            for op in group {
                opIdx++
                opMap.Push(op)
                opBtn := row.Add("Button").Name("BpOp" opIdx).Content(op)
                    .MinWidth(32).Height(28).MinHeight(28).Margin("0,0,6,6").Padding("6,0")
                    .Cursor("Hand").HorizontalContentAlignment("Center").VerticalContentAlignment("Center")
                    .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
                    .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
                opBtn.InjectResources(btnStyle)
            }
        }

        btnRow := body.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Right").Margin("0,10,0,0")
        cancelBtn := btnRow.Add("Button").Name("BpCondCancel").Content(GetLang("取消"))
            .Width(76).Height(28).MinHeight(28).Margin("0,0,8,0").Cursor("Hand")
            .Foreground("{DynamicResource TextMain}").Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        cancelBtn.InjectResources(btnStyle)
        okBtn := btnRow.Add("Button").Name("BpCondOk").Content(GetLang("确定"))
            .Width(76).Height(28).MinHeight(28).Cursor("Hand")
        okBtn.InjectResources(okStyle)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        dlg := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.Hwnd())
        CmdEditorForm.ApplyWindowSize(dlg, title, 420, this.Hwnd())
        dlg.OnEvent("BtnClosePanel", "Click", (*) => dlg.Update("Window", "Close", ""))
        dlg.OnEvent("BpCondCancel", "Click", (*) => dlg.Update("Window", "Close", ""))
        dlg.OnEvent("BpCondClear", "Click", (*) => dlg.Update("BpCondInput", "Text", ""))
        dlg.OnEvent("BpAddVar", "Click", (*) => (
            sel := Trim(dlg.Query("BpVarCombo")),
            sel != "" ? dlg.Update("BpCondInput", "InsertText", sel) : 0
        ))
        dlg.OnEvent("BpOpHelp", "Click", (*) => this._ShowBpOpPrecedenceDialog(this.Hwnd()))
        for idx, op in opMap {
            tok := (op == "&&" || op == "||" || op == "==" || op == "!=" || op == ">" || op == "<" || op == ">=" || op == "<=" || op == "+" || op == "-" || op == "*" || op == "/" || op == "%")
                ? " " op " " : op
            dlg.OnEvent("BpOp" idx, "Click", ((t, *) => dlg.Update("BpCondInput", "InsertText", t)).Bind(tok))
        }
        dlg.OnEvent("BpCondOk", "Click", (*) => (
            val := Trim(dlg.Query("BpCondInput")),
            val := (val == "true") ? "" : TranslateBuiltinVarReferences(val),
            this.SetBreakpointCondition(itemId, val),
            (val != "" && !this.MacroTreeViewCon.IsBreakPoint(itemId)) ? (
                this.MacroTreeViewCon.SetBreakPoint(itemId, true),
                this._NotifyBpChanged()
            ) : 0,
            dlg.Update("Window", "Close", "")
        ))
        CmdEditorForm.Open(dlg, this.Hwnd())
    }

    _ShowBpOpPrecedenceDialog(ownerHwnd := 0) {
        title := GetLang("运算符优先级")
        titleHeight := "30"
        btnStyle := XamlFluentButtonStyle()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        main._IsCommandEditor := true
        XAMLHost.AddTitleBar(main, title, titleHeight)

        body := main.Add("StackPanel").Grid_Row(1).Margin("12,8,12,12")
        body.Add("TextBlock").Text(GetLang("由高到低依次计算"))
            .Foreground("{DynamicResource TextSub}").FontSize("11").Margin("0,0,0,6")

        rows := [
            ["1", "()", "括号"],
            ["2", "!  +  -", "一元运算"],
            ["3", "*  /  %", "乘除取模"],
            ["4", "+  -", "加减"],
            ["5", ">  <  >=  <=  ==  !=", "比较"],
            ["6", "&&", "逻辑与"],
            ["7", "||", "逻辑或"]
        ]
        tbl := body.Add("Border").CornerRadius("4").BorderThickness("1")
            .BorderBrush("{DynamicResource ControlBorder}").Background("{DynamicResource InputBg}")
            .Padding("8,4")
        grid := tbl.Add("Grid")
        grid.Cols("24", "Auto", "*")
        grid.Rows("Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto")
        for idx, item in rows {
            r := idx - 1
            grid.Add("TextBlock").Grid_Row(r).Grid_Column(0).Text(item[1])
                .Foreground("{DynamicResource TextSub}").Margin("0,3,8,3")
            grid.Add("TextBlock").Grid_Row(r).Grid_Column(1).Text(item[2])
                .Foreground("{DynamicResource TextMain}").FontFamily("Consolas").Margin("0,3,16,3")
            grid.Add("TextBlock").Grid_Row(r).Grid_Column(2).Text(GetLang(item[3]))
                .Foreground("{DynamicResource TextMain}").Margin("0,3,0,3")
        }

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        helpDlg := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", ownerHwnd ? ownerHwnd : this.Hwnd())
        CmdEditorForm.ApplyWindowSize(helpDlg, title, 340, ownerHwnd ? ownerHwnd : this.Hwnd())
        helpDlg.OnEvent("BtnClosePanel", "Click", (*) => helpDlg.Update("Window", "Close", ""))
        CmdEditorForm.Open(helpDlg, ownerHwnd ? ownerHwnd : this.Hwnd())
    }

    _EvalBpCond(expr, varMap) {
        expr := Trim(String(expr))
        if (expr == "")
            return true
        pos := 1
        len := StrLen(expr)
        try {
            val := this._BpParseOr(expr, &pos, len, varMap)
            return !!val
        } catch {
            return true
        }
    }

    _BpSkipWs(s, &pos, len) {
        while (pos <= len) {
            ch := SubStr(s, pos, 1)
            if (ch == " " || ch == "`t" || ch == "`r" || ch == "`n")
                pos++
            else
                break
        }
    }

    _BpParseOr(s, &pos, len, varMap) {
        left := this._BpParseAnd(s, &pos, len, varMap)
        loop {
            this._BpSkipWs(s, &pos, len)
            if (SubStr(s, pos, 2) == "||") {
                pos += 2
                right := this._BpParseAnd(s, &pos, len, varMap)
                left := (left || right)
            } else
                break
        }
        return left
    }

    _BpParseAnd(s, &pos, len, varMap) {
        left := this._BpParseUnary(s, &pos, len, varMap)
        loop {
            this._BpSkipWs(s, &pos, len)
            if (SubStr(s, pos, 2) == "&&") {
                pos += 2
                right := this._BpParseUnary(s, &pos, len, varMap)
                left := (left && right)
            } else
                break
        }
        return left
    }

    _BpParseUnary(s, &pos, len, varMap) {
        this._BpSkipWs(s, &pos, len)
        if (SubStr(s, pos, 1) == "!" && SubStr(s, pos, 2) != "!=") {
            pos++
            return !this._BpParseUnary(s, &pos, len, varMap)
        }
        return this._BpParseCompare(s, &pos, len, varMap)
    }

    _BpParseCompare(s, &pos, len, varMap) {
        left := this._BpParseAdd(s, &pos, len, varMap)
        this._BpSkipWs(s, &pos, len)
        op2 := SubStr(s, pos, 2)
        op1 := SubStr(s, pos, 1)
        if (op2 == "==" || op2 == "!=" || op2 == ">=" || op2 == "<=") {
            pos += 2
            right := this._BpParseAdd(s, &pos, len, varMap)
            switch op2 {
                case "==": return left == right
                case "!=": return left != right
                case ">=": return (IsNumber(left) && IsNumber(right)) ? (Number(left) >= Number(right)) : (String(left) >= String(right))
                case "<=": return (IsNumber(left) && IsNumber(right)) ? (Number(left) <= Number(right)) : (String(left) <= String(right))
            }
        } else if (op1 == ">" || op1 == "<") {
            pos += 1
            right := this._BpParseAdd(s, &pos, len, varMap)
            switch op1 {
                case ">": return (IsNumber(left) && IsNumber(right)) ? (Number(left) > Number(right)) : (String(left) > String(right))
                case "<": return (IsNumber(left) && IsNumber(right)) ? (Number(left) < Number(right)) : (String(left) < String(right))
            }
        }
        return left
    }

    _BpParseAdd(s, &pos, len, varMap) {
        left := this._BpParseMul(s, &pos, len, varMap)
        loop {
            this._BpSkipWs(s, &pos, len)
            op := SubStr(s, pos, 1)
            if (op == "+" || op == "-") {
                pos++
                right := this._BpParseMul(s, &pos, len, varMap)
                if (op == "+")
                    left := (IsNumber(left) && IsNumber(right)) ? (Number(left) + Number(right)) : (String(left) String(right))
                else
                    left := (IsNumber(left) && IsNumber(right)) ? (Number(left) - Number(right)) : 0
            } else
                break
        }
        return left
    }

    _BpParseMul(s, &pos, len, varMap) {
        left := this._BpParseFactor(s, &pos, len, varMap)
        loop {
            this._BpSkipWs(s, &pos, len)
            op := SubStr(s, pos, 1)
            if (op == "*" || op == "/" || op == "%") {
                pos++
                right := this._BpParseFactor(s, &pos, len, varMap)
                if (!IsNumber(left) || !IsNumber(right)) {
                    left := 0
                    continue
                }
                l := Number(left), r := Number(right)
                if (op == "*")
                    left := l * r
                else if (op == "/")
                    left := (r == 0) ? 0 : (l / r)
                else
                    left := (r == 0) ? 0 : Mod(l, r)
            } else
                break
        }
        return left
    }

    _BpParseFactor(s, &pos, len, varMap) {
        this._BpSkipWs(s, &pos, len)
        ch := SubStr(s, pos, 1)
        if (ch == "-" || ch == "+") {
            pos++
            val := this._BpParseFactor(s, &pos, len, varMap)
            return IsNumber(val) ? (ch == "-" ? -Number(val) : Number(val)) : 0
        }
        return this._BpParsePrimary(s, &pos, len, varMap)
    }

    _BpParsePrimary(s, &pos, len, varMap) {
        this._BpSkipWs(s, &pos, len)
        if (pos > len)
            throw ValueError("Unexpected end of expression")
        ch := SubStr(s, pos, 1)
        if (ch == "(") {
            pos++
            val := this._BpParseOr(s, &pos, len, varMap)
            this._BpSkipWs(s, &pos, len)
            if (SubStr(s, pos, 1) == ")")
                pos++
            return val
        }
        if (ch == '"' || ch == "'") {
            quote := ch
            pos++
            str := ""
            while (pos <= len) {
                c := SubStr(s, pos, 1)
                if (c == quote) {
                    pos++
                    break
                }
                str .= c
                pos++
            }
            return str
        }
        if (ch == "{") {
            closePos := InStr(s, "}", false, pos + 1)
            if (closePos > pos + 1) {
                varName := SubStr(s, pos + 1, closePos - pos - 1)
                pos := closePos + 1
                if (varMap.Has(varName))
                    return varMap[varName]
                ti := MySoftData.SpecialTableItem
                if (IsObject(ti) && ti.Items.Length >= 1) {
                    val := ""
                    if (TryGetTabVarValue(&val, ti, 1, varName, false, false))
                        return val
                }
                return ""
            }
        }
        ; 标识符 / 数字
        tok := ""
        while (pos <= len) {
            c := SubStr(s, pos, 1)
            if (InStr(" `t`r`n()!&|=<>+-*/%", c))
                break
            tok .= c
            pos++
        }
        if (tok == "true")
            return true
        if (tok == "false")
            return false
        if (IsNumber(tok))
            return Number(tok)
        if (varMap.Has(tok))
            return varMap[tok]
        return ""
    }
