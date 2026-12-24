#Requires AutoHotkey v2.0
#Include Util\SharedMemory.ahk
#Include Util\RingBuffer.ahk
#Include Util\JsonUtil.ahk

WorkerEntry(root := RmtPaths.Script()) {
    return RmtPaths.Join(root, "Thread\Work." (A_IsCompiled ? "exe" : "ahk"))
}

WorkerCommand(root := RmtPaths.Script()) {
    entry := WorkerEntry(root)
    if (!FileExist(entry))
        throw Error("找不到 Worker 文件 " entry)
    return A_IsCompiled ? '"' entry '"' : '"' RmtPaths.Interpreter '" /ErrorStdOut=UTF-8 "' entry '"'
}

; 匿名共享对象仅通过显式句柄清单交给本次创建的 Worker。
LaunchWorkerProcess(arguments, handles*) {
    exe := A_IsCompiled ? WorkerEntry() : RmtPaths.Interpreter
    return LaunchWithHandles(exe, WorkerCommand() " " arguments, WorkerEntry(), handles*)
}

; 字幕采集与翻译也复用显式句柄继承，避免开端口或把识别文本写入磁盘。
LaunchWithHandles(exe, cmd, entry, handles*) {
    process := DllCall("GetCurrentProcess", "ptr")
    inherited := []
    listReady := false
    attrs := 0
    try {
        handles.Push(process)
        for handle in handles {
            copy := 0
            access := handle == process ? 0x00100000 : 0 ; 父进程句柄仅用于等待退出
            if (!DllCall("DuplicateHandle", "ptr", process, "ptr", handle, "ptr", process
                , "ptr*", &copy, "uint", access, "int", true, "uint", access ? 0 : 2))
                throw OSError()
            inherited.Push(copy)
        }
        handleList := Buffer(inherited.Length * A_PtrSize)
        for i, handle in inherited
            NumPut("ptr", handle, handleList, (i - 1) * A_PtrSize)
        size := 0
        DllCall("InitializeProcThreadAttributeList", "ptr", 0, "uint", 1, "uint", 0, "uptr*", &size)
        attrs := Buffer(size)
        if (!DllCall("InitializeProcThreadAttributeList", "ptr", attrs, "uint", 1, "uint", 0, "uptr*", &size))
            throw OSError()
        listReady := true
        if (!DllCall("UpdateProcThreadAttribute", "ptr", attrs, "uint", 0, "uptr", 0x20002
            , "ptr", handleList, "uptr", handleList.Size, "ptr", 0, "ptr", 0))
            throw OSError()

        startupSize := A_PtrSize == 8 ? 104 : 68
        startup := Buffer(startupSize + A_PtrSize, 0)
        NumPut("uint", startup.Size, startup)
        NumPut("ptr", attrs.Ptr, startup, startupSize)
        info := Buffer(A_PtrSize * 2 + 8, 0)
        for handle in inherited
            cmd .= " " handle
        cmdBuffer := Buffer((StrLen(cmd) + 1) * 2)
        StrPut(cmd, cmdBuffer, "UTF-16")
        SplitPath(entry, , &workerDir)
        if (!DllCall("CreateProcessW", "str", exe, "ptr", cmdBuffer, "ptr", 0, "ptr", 0
            , "int", true, "uint", 0x80000, "ptr", 0, "str", workerDir, "ptr", startup, "ptr", info))
            throw OSError()
        CloseHandle(NumGet(info, A_PtrSize, "ptr"))
        return {handle: NumGet(info, "ptr"), pid: NumGet(info, A_PtrSize * 2, "uint")}
    } finally {
        if (listReady)
            DllCall("DeleteProcThreadAttributeList", "ptr", attrs)
        for handle in inherited
            CloseHandle(handle)
    }
}

class TaskQueue {
    ; 仅限制待分派任务。UTF-16 正文预算 16 MiB，收尾钩子另留 64 项和 256 KiB。
    static MaxTasks := 4096
    static MaxChars := 8 * 1024 * 1024
    queuedChars := 0
    nextWarning := 0

    __New(dynamic := false) {
        this.dynamic := dynamic
        this.queue := []
        this.windowStart := 0
        this.sources := Map()
        this.slowUntil := 0
    }
    CanFit(count, chars, hook := false) {
        return this.queue.Length + count <= TaskQueue.MaxTasks + (hook ? 64 : 0)
            && this.queuedChars + chars <= TaskQueue.MaxChars + (hook ? 131072 : 0)
    }

    Reject(tableID, itemID) {
        now := DllCall("GetTickCount64", "UInt64")
        if (now >= this.nextWarning) {
            this.nextWarning := now + 5000
            try RMTLogSys(RMT_LV_WARN, "工作池", GetLang("宏任务队列已满，无法提交新任务。")
                " [" tableID "/" itemID "]")
        }
        return false
    }

    TryPush(task) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!this.CanFit(1, StrLen(task.cmd), task.isHook))
                return this.Reject(task.tableID, task.itemID)
            this.Append(task)
            return true
        } finally Critical(previousCritical)
    }

    ; 调用方在同一临界区更新分支计数。整批编码通过后才入队，避免部分分派。
    TryBranches(tableID, itemID, nodes, first := 1) {
        count := nodes.Length - first + 1
        if (!this.CanFit(count, 0))
            return this.Reject(tableID, itemID)
        tasks := []
        chars := 0
        loop count {
            cmd := EncodeBatch(EncodeCommand("TR", tableID, itemID, nodes[first + A_Index - 1]))
            chars += StrLen(cmd)
            if (!this.CanFit(count, chars))
                return this.Reject(tableID, itemID)
            tasks.Push({cmd: cmd, tableID: tableID, itemID: itemID, isGraphBranch: true, isHook: false})
        }
        for task in tasks
            this.Append(task)
        return true
    }

    Append(task) {
        this.queue.Push(task)
        this.queuedChars += StrLen(task.cmd)
        ; 仅在队列已积压时统计。短宏复用现有进程，不因递归分支的瞬时洪峰大量扩容。
        if (!this.dynamic || this.queue.Length < 256)
            return
        now := DllCall("GetTickCount64", "UInt64")
        if (now - this.windowStart >= 1000) {
            this.windowStart := now
            this.sources.Clear()
        }
        source := task.tableID "/" task.itemID
        count := this.sources.Get(source, 0) + 1
        this.sources[source] := count
        if (count == 256) {
            if (now >= this.slowUntil)
                try RMTLogSys(RMT_LV_WARN, "工作池", Format("任务持续积压，减缓扩容。来源={1} 排队={2}", source, this.queue.Length))
            this.slowUntil := now + 2000
        }
    }
    Pop() {
        if (!this.queue.Length)
            return ""
        task := this.queue.RemoveAt(1)
        this.queuedChars -= StrLen(task.cmd)
        return task
    }

    RestoreFront(task) {
        ; 分派失败仍在同一临界区，原任务退回队首，不重复占用预算。
        this.queue.InsertAt(1, task)
        this.queuedChars += StrLen(task.cmd)
    }

    Drain(tableID, itemID) {
        kept := []
        for task in this.queue {
            if (task.tableID == tableID && task.itemID == itemID)
                this.queuedChars -= StrLen(task.cmd)
            else
                kept.Push(task)
        }
        drained := this.queue.Length - kept.Length
        this.queue := kept
        return drained
    }

    Size() => this.queue.Length
}

; Worker 数据封装：每个 Worker 进程的所有相关数据集中管理
class WorkerData {
    __New(idx) {
        this.idx := idx               ; Worker 唯一索引编号（递增分配）

        ; === 进程信息 ===
        this.pid := 0                 ; Worker 进程 PID
        this.hProc := 0               ; 创建 Worker 时返回的进程句柄
        this.terminationRequested := false

        ; === 窗口/通信 ===
        this.hwnd := 0                ; Worker 主窗口句柄，用于 PostMessage 发送指令
        this.isPending := true        ; Worker 是否正在启动中（true=启动中，false=已就绪）

        ; === 共享内存通道 ===
        this.shmTx := 0               ; 主进程→Worker 的共享内存对象（SharedMemory）
        this.shmRx := 0               ; Worker→主进程 的共享内存对象（SharedMemory）
        this.tx := 0                  ; 主进程→Worker 的环形缓冲区（RingBuffer），用于发送任务和广播
        this.rx := 0                  ; Worker→主进程 的环形缓冲区（RingBuffer），用于接收结果和事件
        this.hEvt := 0                ; 边沿触发通知用的 Event 句柄
        ; 悬浮窗最新帧单槽：Worker 覆盖写，主进程按自身节奏读取，不进事件队列
        this.shmHud := 0              ; 共享内存对象（SharedMemory）
        this.hudSeq := 0              ; 已处理的帧序号，用于跳过重复读取

        ; === 状态追踪 ===
        this.idleTick := 0            ; Worker 进入空闲状态的时间戳（A_TickCount），用于弹性缩容判断
        this.createTick := 0          ; Worker 进程创建时间戳，用于检测启动超时
        this.tableID := ""            ; Worker 当前正在处理的宏所属的表 ID（空=空闲）
        this.itemID := ""             ; Worker 当前正在处理的宏的条目 ID（空=空闲）
        this.taskID := 0              ; 当前任务的分派令牌
        this.stopRequested := false
        this.stopTimer := 0
        this.stopDeadline := 0
        this.isGraphBranch := false   ; 是否为图形宏并行分支任务
        this.graphNodeSerial := ""    ; 图形分支起始节点（异常退出时重派）
        this.rxBusy := false          ; ProcessWorkerRx 重入保护
        this.configDirty := false     ; §17 热重载：主进程保存后待补发配置刷新（CF）的标志
    }

    ArmStopDeadline(timeoutMs) {
        ; Win32 定时器在系统线程执行。两个参数分别对应 TerminateProcess 的进程句柄和退出码。
        ; 回调直接进入 Win32，主线程或 Worker 的 AHK 消息循环阻塞时仍可终止进程。
        static terminate := DllCall("GetProcAddress", "ptr", DllCall("GetModuleHandleW", "str", "kernel32.dll", "ptr")
            , "astr", "TerminateProcess", "ptr")
        if (this.stopDeadline)
            return
        this.stopDeadline := DllCall("GetTickCount64", "uint64") + timeoutMs
        timer := 0
        if (DllCall("CreateTimerQueueTimer", "ptr*", &timer, "ptr", 0, "ptr", terminate, "ptr", this.hProc
            , "uint", timeoutMs, "uint", 0, "uint", 0x8)) { ; WT_EXECUTEONLYONCE
            this.stopTimer := timer
        } else {
            this.stopDeadline := 1
            DllCall("TerminateProcess", "ptr", this.hProc, "uint", 1)
        }
    }

    CancelStopDeadline() {
        if (!this.stopTimer)
            return true
        ; 等回调退出后才能释放进程句柄，避免句柄值被复用。
        if (!DllCall("DeleteTimerQueueTimer", "ptr", 0, "ptr", this.stopTimer, "ptr", -1))
            return false
        this.stopTimer := 0
        return true
    }
}

class WorkPool {
    __New() {
        this.maxSize := MainSoftData.MutiThreadNum
        this.isDynamic := (this.maxSize == -1)
        this.nextGrowth := 0
        this.startFailures := 0
        this.cpuSample := 0
        this.cpuLoad := 0
        this.cpuSince := 0
        this.cpuPaused := false
        this.growthBlock := ""
        this.peakWorkers := 0
        this.nextIdlePoll := 0
        this.corePoolSize := MainSoftData.DynamicCorePoolSize
        this.elasticTimeout := MainSoftData.ElasticTimeout * 1000
        this.stopTimeoutMs := 150      ; 协作终止等待超时(ms)，超时后强杀进程重建

        this.freePool := Map()        ; idx -> WorkerData，空闲可用的 Worker
        this.usePool := Map()         ; idx -> WorkerData，正在执行任务的 Worker
        this.pending := Map()         ; idx -> WorkerData，正在启动尚未就绪的 Worker
        this.workerMap := Map()       ; idx -> WorkerData，所有存活 Worker（用于 rx 读取）

        this.taskQueue := TaskQueue(this.isDynamic)     ; 等待分发的任务队列，每项 {cmd, tableID, itemID}
        this.idxCounter := 0          ; Worker 索引计数器（递增，用于分配唯一 idx）
        this.stoppedWorkerIndex := 0  ; 全局停止前已分配的编号，旧补建定时器不再使用
        this.taskSequence := 0
        this.isDispatching := false    ; Dispatch 防重入标志
        this.dispatchPending := false
        this.rxPollFunc := ""
        this._inputGuis := Map()      ; 活动输入弹窗实例（key=req）
        this._nativeFileQueue := []
        this._nativeFileActive := false
        this._nativeFileCurrent := ""
        this._nativeFileNext := ""

        this.rxWakeFunc := ObjBindMethod(this, "OnWorkerToMaster")
        OnMessage(WM_WORKER_TO_MASTER, this.rxWakeFunc)

        ; §17 热重载订阅：整表保存（OnSaveSetting 选「否」→ Publish(0,0)，落盘后）→ 广播 Worker 重载配置，
        ; 使「新增宏 / 修改宏内容」保存选「否」后 Worker（Work.exe 启动快照）立即生效，不必重启
        global MyHotReloadBus
        if (IsSet(MyHotReloadBus) && IsObject(MyHotReloadBus))
            MyHotReloadBus.Subscribe(ObjBindMethod(this, "OnHotReloadConfigChanged"))

        if (this.isDynamic) {
            this.shrinkTimerFunc := ObjBindMethod(this, "FreeShrinkCheck")
            SetTimer(this.shrinkTimerFunc, 1000)
        }

        if (this.isDynamic)
            this.GrowIfNeeded()
        else {
            loop this.maxSize
                this.CreateWorker(A_Index)
            this.idxCounter := this.maxSize
        }

        this.rxPollFunc := ObjBindMethod(this, "PollWorkerRx")
        SetTimer(this.rxPollFunc, 50)

    }

    __Delete() {
        this.Clear()
    }

    Clear() {
        if (this.HasOwnProp("closing"))
            return
        this.closing := true
        if (this._nativeFileNext != "") {
            SetTimer(this._nativeFileNext, 0)
            this._nativeFileNext := ""
        }
        this._nativeFileQueue := []
        requests := []
        for req in this._inputGuis
            requests.Push(req)
        for req in requests
            this._CancelInput(req)
        OnMessage(WM_WORKER_TO_MASTER, this.rxWakeFunc, 0)

        if (this.rxPollFunc != "") {
            SetTimer(this.rxPollFunc, 0)
            this.rxPollFunc := ""
        }
        if (this.isDynamic && this.shrinkTimerFunc != "") {
            SetTimer(this.shrinkTimerFunc, 0)
            this.shrinkTimerFunc := ""
        }
        allWorkers := []
        ; 先让所有自建 Worker 同时退出，再确认停止、读取按键记录和释放共享内存。
        for idx, wd in this.workerMap {
            allWorkers.Push(wd)
            if (wd.hProc && !this.IsProcessDead(wd))
                wd.terminationRequested := DllCall("TerminateProcess", "ptr", wd.hProc, "uint", 1)
        }
        for wd in allWorkers
            this.CleanUpWorker(wd, false, true, true)

        this.freePool := Map()
        this.usePool := Map()
        this.pending := Map()
        this.workerMap := Map()

        this.taskQueue := TaskQueue(this.isDynamic)
        this.idxCounter := 0
    }

    CreateWorker(reuseIdx := 0) {
        previousCritical := A_IsCritical
        Critical("On")
        if (this.HasOwnProp("closing") || MainSoftData.IsSuspend) {
            Critical(previousCritical)
            return
        }
        idx := reuseIdx > 0 ? reuseIdx : ++this.idxCounter
        wd := WorkerData(idx)
        this.workerMap[idx] := wd
        this.pending[idx] := wd
        try {
            wd.shmTx := SharedMemory(WorkerIpcLayout.RingMappingBytes())
            wd.tx := RingBuffer(wd.shmTx.ptr, WorkerIpcLayout.ChannelCapacityBytes)
            wd.shmRx := SharedMemory(WorkerIpcLayout.RingMappingBytes())
            wd.rx := RingBuffer(wd.shmRx.ptr, WorkerIpcLayout.ChannelCapacityBytes)
            ; 悬浮窗单槽：主进程写最新帧与引擎窗口句柄表，Worker 只读
            wd.shmHud := SharedMemory(WorkerIpcLayout.HudMappingBytes())
            wd.hudSeq := NumGet(wd.shmHud.ptr, 4, "UInt")
            wd.hEvt := CreateEvent()
            if (!wd.hEvt)
                throw OSError()
            wd.createTick := A_TickCount
            child := LaunchWorkerProcess("--macro-worker " idx " " A_ScriptHwnd
                , wd.shmTx.hMap, wd.shmRx.hMap, wd.shmHud.hMap, wd.hEvt)
            wd.hProc := child.handle
            wd.pid := child.pid
            this.peakWorkers := Max(this.peakWorkers, this.workerMap.Count)
        } catch as e {
            try RMTLogSys(RMT_LV_ERROR, "工作池", "启动 Worker 失败: " e.Message)
            this.CleanUpWorker(wd, false, true)
            throw
        } finally Critical(previousCritical)
        GraphPoolLog("CreateWorker", Format("Worker#{1} 已启动 pid={2} pending={3} maxSize={4}"
            , idx, wd.pid, this.pending.Count, this.maxSize))
    }

    StopAllWorkers() {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            this.stoppedWorkerIndex := this.idxCounter
            tasks := this.taskQueue.queue
            this.taskQueue := TaskQueue(this.isDynamic)
            workers := []
            ; 先发出全部终止请求，再回收通道，避免逐个等待时其它 Worker 继续发送输入。
            for idx, wd in this.workerMap {
                workers.Push(wd)
                wd.stopRequested := true
                if (wd.taskID)
                    tasks.Push(wd)
                if (wd.hProc)
                    DllCall("TerminateProcess", "ptr", wd.hProc, "uint", 1)
            }
            this.TerminateResidualWorkers()
            for wd in workers {
                try this.CleanUpWorker(wd, false, true)
                catch as e {
                    GraphPoolLog("全局停止清理失败", Format("Worker#{1} {2}", wd.idx, e.Message))
                }
            }
            ; 回收进程后，松开最后同步的按键并清除排队任务、分支和后置钩子的占用。
            for task in tasks {
                tableItem := GetTableByID(task.tableID)
                itemIndex := GetItemIndexInTable(tableItem, RegExReplace(task.itemID, "_hook$"))
                item := GetItemByIndex(tableItem, itemIndex)
                if (!item)
                    continue
                item.Killed := true
                item.ToggleState := false
                item.GraphBranchCount := 0
                item.IsWorkIndex := 0
                try ReleaseTableItemHoldKeys(tableItem, itemIndex)
                try SetTableItemState(tableItem, itemIndex, 3)
            }
        } finally {
            this.ScheduleCoreWorkers()
            Critical(previousCritical)
        }
    }

    LogWorkerSourceError() {
        static checked := false
        if (checked || A_IsCompiled)
            return
        checked := true
        ; 仅在启动失败时复查一次，正常启动不额外加载脚本。
        try {
            check := ComObject("WScript.Shell").Exec('"' RmtPaths.Interpreter '" /ErrorStdOut /Validate "' WorkerEntry() '"')
            detail := Trim(check.StdOut.ReadAll())
            if (detail != "")
                RMTLogSys(RMT_LV_ERROR, "工作池", detail)
        } catch as e {
            try RMTLogSys(RMT_LV_WARN, "工作池", "Worker 源码校验失败 " e.Message)
        }
    }

    TerminateResidualWorkers() {
        ; 源码模式只按池中持有的进程句柄停止，解释器路径无法区分其他脚本。
        if (!A_IsCompiled)
            return
        ; 进程可能已脱离池登记。按完整路径核对，覆盖本目录的所有 Work.exe。
        entry := Buffer(A_PtrSize == 8 ? 568 : 556, 0) ; PROCESSENTRY32W
        nameOffset := A_PtrSize == 8 ? 44 : 36
        NumPut("uint", entry.Size, entry)
        path := Buffer(32768 * 2)
        snapshot := DllCall("CreateToolhelp32Snapshot", "uint", 2, "uint", 0, "ptr") ; TH32CS_SNAPPROCESS
        if (snapshot == -1)
            return
        try {
            found := DllCall("Process32FirstW", "ptr", snapshot, "ptr", entry)
            while (found) {
                if (StrGet(entry.Ptr + nameOffset, "UTF-16") = "Work.exe") {
                    pid := NumGet(entry, 8, "uint")
                    process := DllCall("OpenProcess", "uint", 0x1001, "int", false, "uint", pid, "ptr") ; 查询路径和终止权限
                    if (process) {
                        try {
                            length := path.Size // 2
                            if (DllCall("QueryFullProcessImageNameW", "ptr", process, "uint", 0
                                , "ptr", path, "uint*", &length) && StrGet(path, length, "UTF-16") = WorkerEntry())
                                DllCall("TerminateProcess", "ptr", process, "uint", 1)
                        } finally CloseHandle(process)
                    }
                }
                found := DllCall("Process32NextW", "ptr", snapshot, "ptr", entry)
            }
        } finally CloseHandle(snapshot)
    }

    ScheduleCoreWorkers() {
        if (!MainSoftData.IsSuspend && !this.HasOwnProp("closing"))
            SetTimer(ObjBindMethod(this, "RestoreCoreWorkers"), -500)
    }

    RestoreCoreWorkers() {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (MainSoftData.IsSuspend || this.HasOwnProp("closing"))
                return
            if (this.isDynamic)
                return this.GrowIfNeeded()
            target := this.maxSize
            loop Max(0, target - this.GetActiveWorkerCount())
                this.CreateWorker()
        } finally Critical(previousCritical)
    }

    ; 使用现有 50ms 轮询续建，避免每个入队事件各自注册重试定时器。
    GrowthDemand() {
        return Max(0, this.corePoolSize - this.GetActiveWorkerCount()
            , this.taskQueue.Size() - this.freePool.Count - this.pending.Count)
    }

    MemorySlots() {
        info := Buffer(64, 0)
        NumPut("UInt", info.Size, info)
        if (!DllCall("GlobalMemoryStatusEx", "Ptr", info))
            return 0
        mb := 1048576
        reserve := Min(4096, Max(1024, NumGet(info, 8, "Int64") / mb / 10))
        ; 每个冷启动预留 48 MiB，另保留提交余量及主进程映射空间（尤其 x86）。
        available := Min(NumGet(info, 16, "Int64") / mb - reserve
            , NumGet(info, 32, "Int64") / mb - 512)
        return Min(Floor(available / 48) - this.pending.Count
            , Floor((NumGet(info, 48, "Int64") / mb - 128) / 3))
    }

    SampleCpu(now) {
        prev := this.cpuSample
        if (prev && now - prev.tick < 500)
            return
        idle := kernel := user := 0
        if (!DllCall("GetSystemTimes", "Int64*", &idle, "Int64*", &kernel, "Int64*", &user))
            return
        total := kernel + user
        this.cpuSample := {tick: now, total: total, idle: idle}
        if (!prev || now - prev.tick > 2500 || total <= prev.total) {
            this.cpuSince := 0
            this.cpuLoad := 0
            this.cpuPaused := false
            return
        }
        this.cpuLoad := 100 * (1 - (idle - prev.idle) / (total - prev.total))
        if (this.cpuPaused ? this.cpuLoad < 80 : this.cpuLoad >= 95) {
            if (!this.cpuSince)
                this.cpuSince := now
            else if (now - this.cpuSince >= 2000) {
                this.cpuPaused := !this.cpuPaused
                this.cpuSince := 0
            }
        } else
            this.cpuSince := 0
    }

    StartFailed() {
        this.startFailures := Min(6, this.startFailures + 1)
        this.nextGrowth := DllCall("GetTickCount64", "UInt64")
            + [500, 1000, 2000, 5000, 10000, 30000][this.startFailures]
    }

    GrowIfNeeded() {
        if (this.HasOwnProp("closing") || MainSoftData.IsSuspend || !this.GrowthDemand())
            return
        previousCritical := A_IsCritical
        Critical("On")
        try {
            now := DllCall("GetTickCount64", "UInt64")
            if (now < this.nextGrowth || this.pending.Count >= 8)
                return
            slots := this.MemorySlots()
            this.SampleCpu(now)
            reason := slots < 1 ? "内存余量不足" : this.cpuPaused ? "CPU 持续繁忙" : ""
            if (reason != this.growthBlock) {
                this.growthBlock := reason
                try RMTLogSys(RMT_LV_INFO, "工作池", reason ? "暂停扩容：" reason : "恢复扩容")
            }
            if (reason) {
                this.nextGrowth := now + 1000
                return
            }
            count := this.GetActiveWorkerCount()
            batch := count <= 32 ? 4 : count <= 64 ? 3 : count <= 128 ? 2 : 1
            delay := count <= 8 ? 50 : count <= 32 ? 100 : count <= 64 ? 150 : count <= 128 ? 200 : 250
            if (this.cpuLoad >= 70 || slots <= 4)
                delay *= 2
            if (slots <= 4 || this.cpuLoad >= 85)
                batch := 1
            if (now < this.taskQueue.slowUntil) {
                batch := 1
                delay := Max(500, delay)
            }
            this.nextGrowth := now + delay
            loop Min(batch, slots, 8 - this.pending.Count, this.GrowthDemand()) {
                if (this.HasOwnProp("closing") || MainSoftData.IsSuspend)
                    break
                try this.CreateWorker()
                catch {
                    ; CreateWorker 已记录错误并释放部分创建的 IPC 对象。
                    this.StartFailed()
                    break
                }
            }
        } finally Critical(previousCritical)
    }

    GetActiveWorkerCount() {
        return this.freePool.Count + this.usePool.Count + this.pending.Count
    }

    GetPoolStatsStr() {
        return Format("闲置={1} 忙碌={2} 启动中={3} 队列={4}"
            , this.freePool.Count, this.usePool.Count, this.pending.Count, this.taskQueue.Size())
    }

    GetPendingWorkerIds() {
        ids := ""
        for idx in this.pending
            ids .= (ids != "" ? "," : "") idx
        return ids != "" ? ids : "无"
    }

    GetFreeWorkerIds() {
        ids := ""
        for idx in this.freePool
            ids .= (ids != "" ? "," : "") idx
        return ids != "" ? ids : "无"
    }

    Submit(cmd, tableID := "", itemID := "") {
        if (!this.taskQueue.TryPush({cmd: cmd, tableID: tableID, itemID: itemID, isGraphBranch: false, isHook: false}))
            return false
        this.Dispatch()
        return true
    }

    ; 向所有 Worker 广播事件（master 本地发起，无需排除）
    Broadcast(opcode, args*) {
        this.BroadcastEx(0, opcode, args*)
    }

    ; 向 Worker 广播事件，excludeIdx 为需要跳过的发起者 Worker idx（0=不跳过）。
    BroadcastEx(excludeIdx, opcode, args*) {
        cmd := EncodeCommand(opcode, args*)
        payload := EncodeBatch(cmd)
        this.BroadcastPayloadEx(excludeIdx, payload)
    }

    BroadcastPayloadEx(excludeIdx, payload) {
        if (this.HasOwnProp("closing") || (!this.isDynamic && this.maxSize < 1))
            return

        previousCritical := A_IsCritical
        Critical("On")
        try {
            for idx, wd in this.workerMap {
                if (!wd.isPending && idx != excludeIdx)
                    this.PushTask(wd, MsgType.EVENT, 0, payload)
            }
        } finally Critical(previousCritical)
    }

    ; 图形宏全部分支 Worker 结束后，释放宏项占用状态
    FinishGraphMacroItem(tableID, itemID) {
        this.DrainItemTaskQueue(tableID, itemID)
        tableItem := GetTableByID(tableID)
        if (!tableItem)
            return
        itemIndex := GetItemIndexInTable(tableItem, itemID)
        item := GetItemByIndex(tableItem, itemIndex)
        if (!item)
            return
        itemState := 0
        if (item.Killed) {
            itemState := 3
            ReleaseTableItemHoldKeys(tableItem, itemIndex)
        }
        wasKilled := item.Killed
        item.Killed := false
        item.IsWorkIndex := 0
        item.GraphBranchCount := 0
        SetTableItemState(tableItem, itemIndex, itemState)
        GraphPoolLog("图形宏结束", Format("tab={1} item={2} state={3}", tableID, itemID, itemState))
        ; 多分支场景：分支 Worker 只跑自己那条链，谁都不负责后置钩子，
        ; 由这里统一补派一次（钩子宏串仍交给 Worker 执行，主进程只投递）。
        if (!wasKilled && item.TipSoundRules != "")
            MacroCueRules.PlayPhase(item, "post")
        this.DispatchPostHook(tableItem, item, wasKilled ? "stop" : "post")
    }

    DrainItemTaskQueue(tableID, itemID) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            drained := this.taskQueue.Drain(tableID, itemID)
        } finally Critical(previousCritical)
        if (drained > 0)
            GraphPoolLog("清空任务队列", Format("tab={1} item={2} 丢弃={3}", tableID, itemID, drained))
    }

    ; 强制终止正在执行某宏项的 Worker 进程并安排重建。
    ; 搜图等 DllCall 期间协作式 Killed/ST 无法打断，只能杀进程。
    KillWorkersForItem(tableID, itemID) {
        toKill := []
        previousCritical := A_IsCritical
        Critical("On")
        try {
            for idx, wd in this.usePool {
                if (wd.tableID == tableID && wd.itemID == itemID) {
                    wd.stopRequested := true
                    toKill.Push({worker: wd, id: wd.taskID})
                }
            }
        } finally Critical(previousCritical)
        killed := 0
        for assignment in toKill {
            wd := assignment.worker
            GraphPoolLog("强制停止Worker", Format("Worker#{1} tab={2} item={3} pid={4}"
                , wd.idx, tableID, itemID, wd.pid))
            if (this.CleanUpWorker(wd, false, true, false, assignment.id)) {
                killed++
                this.ScheduleRecreateWorker(wd.idx)
            }
        }
        return killed
    }

    ; 分支申请来自接收回调。退出回调后再停，确保能接收停止回执，且不误停下一次运行。
    StopRejectedBranches(wd, taskID) {
        if (this.IsInstanceAlive(wd) && wd.taskID == taskID && !wd.stopRequested)
            this.ForceStopItem(wd.tableID, wd.itemID)
    }

    ; 用户停止宏：按 MainSoftData.MacroStopType 选择终止策略。
    ; 智能终止(1)：协作式终止（置 Killed + ST 通知 Worker），Worker 完成后回发 FINISH 确认；
    ;   超过 this.stopTimeoutMs 仍未确认（如 Worker 卡在搜图 DllCall）则强制杀进程重建。
    ; 强制终止(2)：不等待协作退出，直接杀进程重建，响应更快但频繁重建较耗资源。
    ForceStopItem(tableID, itemID) {
        this.DrainItemTaskQueue(tableID, itemID)
        tableItem := GetTableByID(tableID)
        if (!tableItem)
            return
        itemIndex := GetItemIndexInTable(tableItem, itemID)
        item := GetItemByIndex(tableItem, itemIndex)
        if (!item || item.HasOwnProp("Stopping"))
            return
        item.Stopping := true
        try this.StopItemRun(tableItem, itemIndex, item)
        finally item.DeleteProp("Stopping")
    }

    StopItemRun(tableItem, itemIndex, item) {
        tableID := tableItem.ID
        itemID := item.ID
        item.GraphBranchCount := 0

        ; 协作终止由 Worker 松键，主进程在 Worker 停止后释放剩余按键。
        item.Killed := true
        item.ToggleState := false

        if (RuntimeChoice.Key("MacroStopType", MainSoftData.MacroStopType) == "强制终止") {
            ; 强制终止：直接杀进程重建，不等待 Worker 协作退出
            killed := this.KillWorkersForItem(tableID, itemID)
            GraphPoolLog("停止宏-强制终止", Format("tab={1} item={2} 强杀Worker={3} 忙碌=[{4}]"
                , tableID, itemID, killed, this.GetBusyWorkerIds()))
        } else {
            start := DllCall("GetTickCount64", "uint64")
            this.RequestItemStop(tableID, itemID)
            GraphPoolLog("停止宏-请求终止", Format("tab={1} item={2} 超时阈值={3}ms 忙碌=[{4}]"
                , tableID, itemID, this.stopTimeoutMs, this.GetBusyWorkerIds()))

            ; 由正常的 IPC 消息和轮询处理 FINISH；原生定时器独立执行强杀兜底。
            while (DllCall("GetTickCount64", "uint64") - start < this.stopTimeoutMs && this.HasItemWork(tableID, itemID))
                Sleep(10)
            elapsed := DllCall("GetTickCount64", "uint64") - start

            ; 3) 超时仍未确认 → 强制杀进程重建
            if (this.HasItemWork(tableID, itemID)) {
                killed := this.KillWorkersForItem(tableID, itemID)
                GraphPoolLog("停止宏-强杀", Format("tab={1} item={2} 协作超时={3}ms 强杀Worker={4} 忙碌=[{5}]"
                    , tableID, itemID, elapsed, killed, this.GetBusyWorkerIds()))
            } else {
                GraphPoolLog("停止宏-协作终止", Format("tab={1} item={2} 确认耗时={3}ms 未杀进程 忙碌=[{4}]"
                    , tableID, itemID, elapsed, this.GetBusyWorkerIds()))
            }
        }

        ReleaseTableItemHoldKeys(tableItem, itemIndex)
        item.IsWorkIndex := 0
        SetTableItemState(tableItem, itemIndex, 3)
        ; 停止确认后，由主进程统一补派终止宏，普通 Worker 不执行这段收尾。
        ; 此时 Killed 已经是 true，钩子以 force 模式执行，否则清理会被自身的终止判断拦住。
        this.DispatchPostHook(tableItem, item, "stop")
    }

    ; 派发正常结束或终止宏：主进程只投递，宏串仍在 Worker 里执行。
    ; 任务身份用「主条目 ID + _hook」而不是主条目 ID —— 否则会被 HasItemWork 判成
    ; 「宏还在跑」，导致 FinishGraphMacroItem 永远收尾不了；也会被按主 ID 过滤的
    ; DrainItemTaskQueue 当成残留任务清掉。
    DispatchPostHook(tableItem, item, phase := "post") {
        if (phase == "stop" && this.HasOwnProp("deferStopHooks") && this.deferStopHooks)
            return false
        field := phase == "stop" ? "StopMacro" : "PostMacro"
        fired := phase == "stop" ? "StopHookFired" : "PostHookFired"
        if (!IsObject(item) || !item.HasProp(field))
            return false
        if (Trim(item.%field%) == "")
            return false
        if (!WorkPoolEnabled())
            return false
        cmd := EncodeBatch(EncodeCommand("HM", tableItem.ID, item.ID, phase, "1"))
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (item.%fired% || !this.taskQueue.TryPush({cmd: cmd, tableID: tableItem.ID, itemID: item.ID "_hook", isGraphBranch: false, isHook: true}))
                return false
            item.%fired% := true
        } finally Critical(previousCritical)
        GraphPoolLog("后置钩子派发", Format("tab={1} item={2} 队列={3}"
            , tableItem.ID, item.ID, this.taskQueue.Size()))
        this.Dispatch()
        return true
    }

    ; 新一次宏触发前：清队列、强停残留 Worker、重置状态
    PrepareItemRun(tableID, itemID) {
        this.DrainItemTaskQueue(tableID, itemID)
        killed := this.KillWorkersForItem(tableID, itemID)
        tableItem := GetTableByID(tableID)
        if (!tableItem)
            return
        itemIndex := GetItemIndexInTable(tableItem, itemID)
        item := GetItemByIndex(tableItem, itemIndex)
        if (!item)
            return
        item.GraphBranchCount := 0
        item.Killed := false
        item.IsWorkIndex := 0
        if (killed)
            ReleaseTableItemHoldKeys(tableItem, itemIndex)
        item.HoldKey := Map()
        item.PostHookFired := false   ; 新一轮触发：收尾宏重新可派
        item.StopHookFired := false
    }

    ; 协作式通知 Worker 停止并松开按键（强杀前尽量先走这一步）
    RequestItemStop(tableID, itemID) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            workers := []
            for idx, wd in this.usePool {
                if (wd.tableID == tableID && wd.itemID == itemID) {
                    wd.stopRequested := true
                    wd.ArmStopDeadline(this.stopTimeoutMs)
                    workers.Push(wd)
                }
            }
            for wd in workers
                this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("ST", wd.taskID)))
        } finally Critical(previousCritical)
    }

    SendItemPause(tableID, itemID, state) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            for idx, wd in this.usePool {
                if (wd.tableID == tableID && wd.itemID == itemID)
                    this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("PS", wd.taskID, state)))
            }
        } finally Critical(previousCritical)
    }

    ;分配任务
    Dispatch() {
        if (this.HasOwnProp("closing") || MainSoftData.IsSuspend)
            return
        if (this.isDispatching) {
            this.dispatchPending := true
            return
        }
        this.isDispatching := true

        try {
            this.RemoveDeadFreeWorkers()
            while (this.taskQueue.Size() > 0 && this.freePool.Count > 0) {
                if (!this.AssignTask())
                    break
            }
            if (this.isDynamic)
                this.GrowIfNeeded()
        } finally {
            this.isDispatching := false
            if (this.dispatchPending) {
                this.dispatchPending := false
                SetTimer(() => this.Dispatch(), -1)
            }
        }
    }

    ; 移除已退出的空闲 Worker，并安排补建
    RemoveDeadFreeWorkers() {
        toClean := []
        for idx, wd in this.freePool {
            if (this.IsProcessDead(wd))
                toClean.Push(wd)
        }
        for wd in toClean {
            GraphPoolLog("Worker不可用", Format("Worker#{1} pid={2} 进程已退出 移出并补建", wd.idx, wd.pid))
            if (this.CleanUpWorker(wd))
                this.ScheduleRecreateWorker(wd.idx)
        }
    }

    ; 从 freePool 取一个 Worker，从 taskQueue 取一个任务，绑定后通知 Worker
    AssignTask() {
        previousCritical := A_IsCritical
        Critical("On")
        try return this._AssignTask()
        finally Critical(previousCritical)
    }

    _AssignTask() {
        if (MainSoftData.IsSuspend || !this.freePool.Count || !this.taskQueue.Size())
            return false
        for key, worker in this.freePool {
            idx := key
            wd := worker
            break
        }

        task := this.taskQueue.Pop()
        this.taskSequence := (this.taskSequence & 0xFFFFFFFF) + 1
        if (this.taskSequence > 0xFFFFFFFF)
            this.taskSequence := 1
        this.freePool.Delete(idx)
        this.usePool[idx] := wd
        wd.taskID := this.taskSequence
        wd.stopRequested := false
        wd.tableID := task.tableID
        wd.itemID := task.itemID
        wd.isGraphBranch := task.HasOwnProp("isGraphBranch") ? task.isGraphBranch : false
        wd.graphNodeSerial := ""
        if (wd.isGraphBranch) {
            ; R1 IPC 编码：TR|tableID|itemID|nodeSerial → 提取 nodeSerial
            try {
                if (SubStr(task.cmd, 1, 2) == "R1") {
                    rec := StrSplit(SubStr(task.cmd, 3), IPC_REC)[1]
                    parts := StrSplit(rec, IPC_SEP)
                    if (parts.Length >= 4)
                        wd.graphNodeSerial := UnescapeIPC(parts[4])
                }
            }
        }
        wd.idleTick := 0

        tableItem := GetTableByID(task.tableID)
        item := GetItemByIndex(tableItem, GetItemIndexInTable(tableItem, task.itemID))
        paused := item && item.Pause ? 1 : 0
        if (!this.PushTask(wd, MsgType.TASK, wd.taskID, task.cmd, paused)) {
            this.taskQueue.RestoreFront(task)
            if (this.CleanUpWorker(wd, false, true))
                this.ScheduleRecreateWorker(wd.idx)
            return false
        }
        GraphPoolLog("Dispatch分配", Format("Worker#{1} tab={2} item={3} graph={4} 闲置={5} 队列={6}"
            , wd.idx, task.tableID, task.itemID, task.isGraphBranch ? 1 : 0
            , this.freePool.Count, this.taskQueue.Size()))
        ; 钩子任务是收尾流程的附带执行，不计入宏执行次数。
        ; isHook 用 HasProp 判：任务对象是临时 Map，漏字段时直接访问会抛异常。
        if (!task.isGraphBranch && !(task.HasProp("isHook") && task.isHook))
            MySoftData.MacroTotalCount += 1
        return true
    }

    ; 检查该宏项是否还有未完成的工作（usePool 中的忙碌 Worker 或 taskQueue 中排队的图形分支）
    HasItemWork(tableID, itemID) {
        for idx, w in this.usePool {
            if (w.tableID == tableID && w.itemID == itemID)
                return true
        }
        for task in this.taskQueue.queue {
            if (task.tableID == tableID && task.itemID == itemID)
                return true
        }
        return false
    }

    ; 重置 Worker 的任务状态（任务完成或中止时调用）
    ; state: 0=正常完成, 3=异常中止
    ResetWorkerTaskState(wd, state) {
        if (wd.tableID == "" || wd.itemID == "") {
            wd.tableID := ""
            wd.itemID := ""
            return
        }

        tableItem := GetTableByID(wd.tableID)
        if (!tableItem) {
            wd.tableID := ""
            wd.itemID := ""
            wd.isGraphBranch := false
            return
        }
        itemIndex := GetItemIndexInTable(tableItem, wd.itemID)
        ; 用 GetItemByIndex 而非 Items[n]：钩子任务的身份是「主 ID + _hook」，
        ; 查不到会返回 0，直接下标会抛 Invalid index
        item := GetItemByIndex(tableItem, itemIndex)
        ; 图形宏并行分支：单项 Worker 结束时不改宏项全局占用/颜色，由 FinishGraphMacroItem 统一释放
        skipMacroRelease := wd.isGraphBranch && item && item.GraphBranchCount > 0

        if (!skipMacroRelease && item) {
            item.IsWorkIndex := 0
            if (state == 0) {
                itemState := item.Killed ? 3 : 0
            } else {
                itemState := 3
            }
            item.Killed := false
            SetTableItemState(tableItem, itemIndex, itemState)
        }

        wd.tableID := ""
        wd.itemID := ""
        wd.isGraphBranch := false
    }

    OnWorkerReady(wd, hwnd) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!wd.isPending || this.IsProcessDead(wd) || !this.IsInstanceAlive(wd))
                return
            pid := 0
            DllCall("GetWindowThreadProcessId", "ptr", hwnd, "uint*", &pid)
            if (pid != wd.pid)
                return

            wd.hwnd := hwnd
            wd.idleTick := A_TickCount
            this.SyncStateToWorker(wd)
            if (wd.configDirty)
                this.SendConfigRefresh(wd)
            this.pending.Delete(wd.idx)
            wd.isPending := false
            this.startFailures := 0
            this.freePool[wd.idx] := wd
        } finally Critical(previousCritical)
        this.Dispatch()
    }

    ; 快照与后续增量、任务使用同一条有序通道。
    SyncStateToWorker(wd) {
        this.PushTask(wd, MsgType.EVENT, 0, EncodeCommand("CT", MySoftData.CMDTip))
    }

    ; ---- §17 热重载：配置变更 → Worker 重载（新增宏/宏内容保存选「否」即生效） ----

    ; §17/§18 总线回调：宏表整表变更（itemIndex==0 = 新增/删除宏/模块/内容/字段等 live 编辑已即时落盘）
    ; 与全量 Publish(0,0) → 广播 Worker 重载配置；行级变更（触发键/语音关键词等主进程消费）不重载 Worker
    OnHotReloadConfigChanged(tableIndex, itemIndex) {
        if (itemIndex != 0)
            return
        this.BroadcastConfigRefresh()
    }

    ; 广播配置刷新：空闲 Worker 立即发 CF；忙/启动中的置 configDirty，回空闲（FINISH/就绪）时补发
    BroadcastConfigRefresh() {
        if (this.workerMap.Count == 0)
            return
        GraphPoolLog("热重载", Format("Worker配置刷新 存活={1} 空闲={2} 忙={3} 启动中={4}"
            , this.workerMap.Count, this.freePool.Count, this.usePool.Count, this.pending.Count))
        for idx, wd in this.workerMap {
            wd.configDirty := true
        }
        for idx, wd in this.freePool {
            this.SendConfigRefresh(wd)
        }
    }

    ; 向指定 Worker 发送 CF（配置重载）事件并清标志
    SendConfigRefresh(wd) {
        if (!wd || !wd.tx)
            return
        if (this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("CF"))))
            wd.configDirty := false
    }

    ; 只摘除「同一个对象」：同编号的新实例（重建）不能被旧实例的清理顺带删掉。
    RemoveWorkerFromPools(wd) {
        for pool in [this.freePool, this.usePool, this.pending] {
            if (pool.Has(wd.idx) && pool[wd.idx] == wd)
                pool.Delete(wd.idx)
        }
    }

    ; FINISH 处理后把 Worker 放回空闲池。
    ; 处理过程中的状态更新（GetTableByID / SetTableItemState / 日志 / Dispatch）可能触发消息泵，
    ; 被新一轮热键或强制停止重入并清掉这个 wd。此时若照旧往池里放，空闲池就留下一个
    ; tx=0 的僵尸实例，下次分派时 wd.tx.Push 直接抛「Integer has no method named Push」。
    ReleaseWorkerToFreePool(wd) {
        this._CancelWorkerInputs(wd)
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!this.IsInstanceAlive(wd))
                return false
            if (wd.stopDeadline) {
                ; 期限附近即使已收到 FINISH，强杀回调也可能已经发出终止请求。
                ; 这种 Worker 继续留在 usePool，由停止流程回收，不能分派新任务。
                if (DllCall("GetTickCount64", "uint64") >= wd.stopDeadline || !wd.CancelStopDeadline()
                    || DllCall("GetTickCount64", "uint64") >= wd.stopDeadline)
                    return false
                wd.stopDeadline := 0
            }
            this.usePool.Delete(wd.idx)
            wd.taskID := 0
            wd.tableID := ""
            wd.itemID := ""
            wd.isGraphBranch := false
            wd.graphNodeSerial := ""
            wd.idleTick := A_TickCount
            if (wd.configDirty)
                this.SendConfigRefresh(wd)
            this.freePool[wd.idx] := wd
            return true
        } finally Critical(previousCritical)
    }

    ; wd 是否仍是线程池里登记在册的活实例（未被强杀/缩容/重载清理，也未被同编号新实例替换）。
    ; 清理过的实例 tx/rx 已置 0，再拿去 wd.tx.Push 会抛「Integer has no method named Push」。
    IsInstanceAlive(wd) {
        return wd && wd.tx && this.workerMap.Has(wd.idx) && this.workerMap[wd.idx] == wd
    }

    ; 先停止进程，再读取最后已提交的按键状态并关闭通道。
    CleanUpWorker(wd, resetTask := true, terminateProcess := false, releaseKeys := false, expectedTaskID := 0) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!wd || !this.workerMap.Has(wd.idx) || this.workerMap[wd.idx] != wd)
                return false
            if (expectedTaskID && wd.taskID != expectedTaskID)
                return false
            if (wd.hProc && !this.IsProcessDead(wd)) {
                if (!terminateProcess) {
                    this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("QT")))
                    DllCall("WaitForSingleObject", "ptr", wd.hProc, "uint", this.stopTimeoutMs)
                }
                if (!this.IsProcessDead(wd)) {
                    if (!wd.terminationRequested)
                        DllCall("TerminateProcess", "ptr", wd.hProc, "uint", 1)
                    if (DllCall("WaitForSingleObject", "ptr", wd.hProc, "uint", 200, "uint") != 0)
                        return false
                }
            }
            if (!wd.CancelStopDeadline())
                return false

            this.ReleaseViiperTask(wd, true)
            this.workerMap.Delete(wd.idx)
            this.RemoveWorkerFromPools(wd)
            if (wd.taskID)
                this.DrainWorkerHoldEvents(wd)
            if (wd.tx)
                wd.tx.Invalidate()
            if (wd.rx)
                wd.rx.Invalidate()
            wd.tx := 0
            wd.rx := 0
            if (wd.shmTx)
                wd.shmTx.Close()
            if (wd.shmRx)
                wd.shmRx.Close()
            if (wd.shmHud)
                wd.shmHud.Close()
            if (wd.hEvt)
                CloseHandle(wd.hEvt)
            if (wd.hProc)
                CloseHandle(wd.hProc)
            wd.hEvt := 0
            wd.hProc := 0
        } finally Critical(previousCritical)
        if (releaseKeys && wd.taskID)
            this.ReleaseWorkerTaskKeys(wd)
        if (resetTask)
            this.ResetWorkerTaskState(wd, 3)
        this._CancelWorkerInputs(wd)
        if (wd.pid)
            try CloseXamlCountDownForWorker(wd.pid)
        return true
    }

    DrainWorkerHoldEvents(wd) {
        try {
            while (wd.rx && wd.rx.Pop(&type, &id, &payload)) {
                if (type != MsgType.EVENT || id != wd.taskID)
                    continue
                for record in StrSplit(SubStr(payload, 3), IPC_REC) {
                    parts := StrSplit(record, IPC_SEP)
                    if (parts.Length == 6 && parts[1] == "HK")
                        SyncWorkerHoldKey(UnescapeIPC(parts[2]), UnescapeIPC(parts[3]), UnescapeIPC(parts[4])
                            , UnescapeIPC(parts[5]), UnescapeIPC(parts[6]))
                }
            }
        }
    }

    ReleaseWorkerTaskKeys(wd) {
        tableItem := GetTableByID(wd.tableID)
        if (tableItem)
            ReleaseTableItemHoldKeys(tableItem, GetItemIndexInTable(tableItem, wd.itemID))
    }

    ScheduleRecreateWorker(index) {
        if (!this.HasOwnProp("closing"))
            SetTimer(() => this.TryRecreateWorker(index), -500)
    }

    TryRecreateWorker(index) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (this.HasOwnProp("closing") || this.workerMap.Has(index))
                return
            if (this.isDynamic || index <= this.stoppedWorkerIndex)
                this.RestoreCoreWorkers()
            else
                this.CreateWorker(index)
        } finally Critical(previousCritical)
        this.Dispatch()
    }

    IsProcessDead(wd) {
        return wd.hProc && DllCall("WaitForSingleObject", "ptr", wd.hProc, "uint", 0, "uint") == 0
    }

    AbortDeadWorkerTask(wd) {
        tableID := wd.tableID
        itemID := wd.itemID
        wasStopping := wd.stopRequested
        tableItem := GetTableByID(tableID)
        index := GetItemIndexInTable(tableItem, itemID)
        item := GetItemByIndex(tableItem, index)
        ; 当前停止流程负责回收并记录强杀结果，避免 IPC 轮询提前摘除后误记为协作终止。
        if (wasStopping && item && item.HasOwnProp("Stopping"))
            return
        if (!this.CleanUpWorker(wd, false, true))
            return
        this.ScheduleRecreateWorker(wd.idx)
        if (item && !wasStopping) {
            ; 图形分支共享按键状态，先停下同一轮的其它分支，再统一松键。
            if (wd.isGraphBranch || item.GraphBranchCount > 0)
                this.ForceStopItem(tableID, itemID)
            else {
                this.ReleaseWorkerTaskKeys(wd)
                item.ToggleState := false
                this.ResetWorkerTaskState(wd, 3)
            }
        }
        this.Dispatch()
    }

    FreeShrinkCheck() {
        if (this.taskQueue.Size() || this.HasOwnProp("closing"))
            return
        maxShrink := Min(4, this.freePool.Count - this.corePoolSize)
        if (maxShrink <= 0)
            return

        now := A_TickCount
        pressure := this.MemorySlots() < 1
        count := this.GetActiveWorkerCount()
        timeout := this.elasticTimeout * (count <= 16 ? 1 : count <= 64 ? 2/3 : count <= 128 ? 0.5 : 1/3)
        toShrink := []
        for idx, wd in this.freePool {
            if (!pressure && (!wd.idleTick || now - wd.idleTick < timeout))
                continue
            pos := toShrink.Length + 1
            while (pos > 1 && toShrink[pos - 1].idleTick > wd.idleTick)
                pos--
            toShrink.InsertAt(pos, wd)
            if (toShrink.Length > maxShrink)
                toShrink.Pop()
        }
        ; 先收集再清理：CleanUpWorker 会从 freePool 删除元素，直接在遍历中删会跳过/漏项
        for wd in toShrink {
            if (this.taskQueue.Size() || this.freePool.Count <= this.corePoolSize)
                break
            if (this.freePool.Has(wd.idx) && this.freePool[wd.idx] == wd && wd.idleTick <= now)
                this.CleanUpWorker(wd)
        }
    }

    PollWorkerRx() {
        if (this.HasOwnProp("closing"))
            return
        ; 就绪和任务仍每 50ms 兜底。闲置进程依靠消息唤醒，每秒补查一次。
        now := DllCall("GetTickCount64", "UInt64")
        pollIdle := now >= this.nextIdlePoll
        if (pollIdle)
            this.nextIdlePoll := now + 1000
        workers := []
        for idx, wd in this.workerMap {
            if (pollIdle || !this.freePool.Has(idx) || (wd.tx && wd.tx.outbox.Length))
                workers.Push(wd)
        }
        for wd in workers {
            if (!this.IsInstanceAlive(wd) || wd.rxBusy)
                continue
            if (wd.tx.outbox.Length && wd.tx.Flush())
                this.WakeWorker(wd)
            if (!wd.rx.IsEmpty())
                this.ProcessWorkerRx(wd)
            if (!this.IsInstanceAlive(wd))
                continue
            if (this.IsProcessDead(wd) || (wd.isPending && A_TickCount - wd.createTick > 30000)) {
                if (wd.isPending && !A_IsCompiled)
                    this.LogWorkerSourceError()
                if (this.isDynamic && wd.isPending) {
                    this.StartFailed()
                    try RMTLogSys(RMT_LV_WARN, "工作池", "Worker 启动超时或提前退出 #" wd.idx)
                }
                this.AbortDeadWorkerTask(wd)
            }
        }
        if (this.isDynamic && !MainSoftData.IsSuspend && (this.taskQueue.Size() || this.GrowthDemand())) {
            if (this.taskQueue.Size() && this.freePool.Count)
                this.Dispatch()
            else
                this.GrowIfNeeded()
        }
    }

    ; Worker→主线程消息处理：读取 RingBuffer 中的结果与事件
    ; 返回 0 符合 OnMessage 约定（0 表示不拦截该消息）。
    OnWorkerToMaster(wParam := 0, lParam := 0, msg := 0, hwnd := 0) {
        if (this.HasOwnProp("closing"))
            return 0
        idx := wParam
        if (!this.workerMap.Has(idx)) {
            GraphPoolLog("Worker消息无目标", Format("idx={1} 不在workerMap 闲置=[{2}] 忙碌=[{3}]"
                , idx, this.GetFreeWorkerIds(), this.GetBusyWorkerIds()))
            return 0
        }
        ; 先取出实例引用：ProcessWorkerRx 处理 FINISH 时可能触发 CleanUpWorker，
        ; 其中会执行 workerMap.Delete(idx)；此后访问该键会触发
        ; "No value was returned"（宏停止时必然出现）。
        wd := this.workerMap[idx]
        ; 先读悬浮窗单槽，再处理事件队列：队列可能积压数百条，处理期间无法读槽，
        ; 悬浮窗更新随之延迟。读槽仅比较一次序号，开销可忽略。
        this.ReadWorkerHud(wd)
        this.ProcessWorkerRx(wd)
        return 0
    }

    ; 读取 Worker 的悬浮窗单槽。
    ; 槽中仅保留最新帧：Worker 覆盖写入，主进程读取即为最新值，中间帧被覆盖属预期行为。
    ; pending 标志在成功取走一帧后才清除，避免 Worker 在主进程频繁处理其他消息时
    ; 重复补发通知。
    ; 返回 1 表示本次读到一帧，0 表示无新帧。
    ReadWorkerHud(wd) {
        global MyHudSlotMap
        ; IsInstanceAlive 同时校验实例仍在 workerMap 中且通道有效：
        ; 调用方可能传入刚被回收的实例，其共享内存已不可访问。
        if (!IsObject(wd) || !wd.shmHud || !this.IsInstanceAlive(wd))
            return 0
        slotPtr := wd.shmHud.ptr
        loop 3 {
            frameSequence := NumGet(slotPtr, WorkerIpcLayout.HudSequenceOffset, "UInt")
            if (frameSequence == wd.hudSeq)
                return 0        ; 无新帧：不清 pending，否则 Worker 会反复补发通知
            payloadBytes := NumGet(slotPtr, WorkerIpcLayout.HudLengthOffset, "UInt")
            if (payloadBytes = 0 || payloadBytes > WorkerIpcLayout.HudMaxPayloadBytes)
                return 0
            payloadText := StrGet(slotPtr + WorkerIpcLayout.HudPayloadOffset, payloadBytes, "UTF-8")
            ; 读取期间 Worker 可能覆盖新帧：序号变化则重读，避免取到不一致的数据
            if (NumGet(slotPtr, WorkerIpcLayout.HudSequenceOffset, "UInt") != frameSequence)
                continue
            wd.hudSeq := frameSequence
            NumPut("UInt", 0, slotPtr, WorkerIpcLayout.HudPendingOffset)     ; 标记已取走，允许发送下一次通知
            parts := StrSplit(payloadText, Chr(1), , 4)
            if (parts.Length < 4)
                return 0
            ; 记录该指令所属 Worker 的槽基址：窗口建好后把引擎句柄登记进去，
            ; Worker 下一帧即可直连投递
            try MyHudSlotMap[parts[1]] := slotPtr
            HudOutputShow(parts[1], parts[4], parts[2], parts[3])
            return 1
        }
        return 0
    }

    GetBusyWorkerIds() {
        ids := ""
        for idx in this.usePool
            ids .= (ids != "" ? "," : "") idx
        return ids != "" ? ids : "无"
    }

    ProcessWorkerRx(wd) {
        if (!this.IsInstanceAlive(wd) || wd.rxBusy)
            return
        wd.rxBusy := true
        ; 单次处理预算：条数与时间双上限。
        ; 仅限制条数不足：指令显示开启时每条事件都要同步更新 XAML，
        ; 200 条可阻塞数百毫秒，期间 Worker 持续投递会顶满主线程队列（1 万条），
        ; 后续 PostMessage 返回 1816，其他 Worker 的通知一并丢失。
        ; 时间上限使主线程约每 15ms 返回一次消息循环。
        maxPerCall := 200
        maxMs := 15
        startTick := A_TickCount
        handled := 0
        more := false
        failed := false
        try {
            while (this.IsInstanceAlive(wd) && wd.rx.Pop(&type, &id, &result)) {
                if (!this.IsInstanceAlive(wd))
                    break
                switch type {
                    case MsgType.READY:
                        this.OnWorkerReady(wd, Integer(result))
                    case MsgType.FINISH:
                        if (wd.taskID == id && this.usePool.Has(wd.idx))
                            this.HandleWorkerFinish(wd, result)
                    case MsgType.EVENT:
                        if (!wd.isPending && (id == 0 || id == wd.taskID))
                            this.OnWorkerEvent(wd, result)
                    default:
                        throw Error("Unexpected Worker packet")
                }
                handled += 1
                if (handled >= maxPerCall || (A_TickCount - startTick) >= maxMs) {
                    more := true
                    break
                }
            }
        } catch as err {
            failed := true
            GraphPoolLog("Worker通信失败", Format("Worker#{1} line={2} op={3}", wd.idx, err.Line, err.What))
        } finally wd.rxBusy := false
        if (failed && this.IsInstanceAlive(wd)) {
            this.AbortDeadWorkerTask(wd)
        }

        ; 仍有积压：将自身重新投递到消息队列末尾，而非用定时器立即续抽。
        ; 定时器会先于其他 Worker 的通知反复触发，仍可造成其他 Worker 饥饿；
        ; 重新投递遵循 FIFO，可与其他 Worker 的通知自然轮转。
        ;
        ; 队列满（1816）时 PostMessage 抛出 OSError 而非返回 0；此时退化为一次性
        ; 伪线程执行，否则积压无法消化（缺少后续通知触发续抽）。
        if (more) {
            ok := false
            try ok := PostMessage(WM_WORKER_TO_MASTER, wd.idx, 0, , "ahk_id " A_ScriptHwnd)
            if (!ok)
                SetTimer(ObjBindMethod(this, "ProcessWorkerRx", wd), -1)
        }
    }

    HandleWorkerFinish(wd, result) {
        this.ReleaseViiperTask(wd, wd.stopRequested || result != "0")
        tableID := wd.tableID
        itemID := wd.itemID
        tableItem := GetTableByID(tableID)
        index := GetItemIndexInTable(tableItem, itemID)
        item := GetItemByIndex(tableItem, index)
        isGraphTask := item && (wd.isGraphBranch || item.GraphBranchCount > 0)
        if (item && !isGraphTask && result == "0")
            item.PostHookFired := true
        if (!wd.stopRequested && item) {
            if (isGraphTask) {
                item.GraphBranchCount := Max(0, item.GraphBranchCount - 1)
                if (result != "0")
                    item.Killed := true
            } else {
                if (result != "0") {
                    this.ReleaseWorkerTaskKeys(wd)
                    item.ToggleState := false
                }
                this.ResetWorkerTaskState(wd, result == "0" ? 0 : 3)
            }
        }
        stopping := wd.stopRequested
        if (!this.ReleaseWorkerToFreePool(wd))
            return
        if (isGraphTask && !stopping) {
            if (result != "0" && this.HasItemWork(tableID, itemID))
                this.ForceStopItem(tableID, itemID)
            else if (!this.HasItemWork(tableID, itemID))
                this.FinishGraphMacroItem(tableID, itemID)
        }
        if (item && !isGraphTask && !stopping && result != "0")
            this.DispatchPostHook(tableItem, item, "stop")
        this.Dispatch()
    }

    OnWorkerEvent(wd, payload) {
        if (SubStr(payload, 1, 2) != "R1")
            return

        commandsStr := SubStr(payload, 3)
        for record in StrSplit(commandsStr, IPC_REC) {
            if (!this.IsInstanceAlive(wd))
                break
            if (record == "")
                continue

            parts := StrSplit(record, IPC_SEP)
            if (parts.Length == 0)
                continue

            opcode := parts[1]
            args := []
            loop parts.Length - 1 {
                args.Push(UnescapeIPC(parts[A_Index + 1]))
            }

            try {
                switch opcode {
                    case "VI":
                        this.ApplyViiperRequest(wd, args*)
                    case "GS":
                        this.CommitWorkerData(wd, args[1], Integer(args[2]), args[3])
                    case "RP":
                        CMDReport(args[1])
                    case "FR":
                        ; 输出→指令窗口：强制显示，不经 CMDTip 门控
                        CmdTipForceShow(args[1])
                    case "RC":
                        ExecuteRmtCommand(args[1], args.Length >= 2 ? args[2] : "", args.Length >= 3 ? args[3] : "")
                    case "PS":
                        tableItem := GetTableByID(args[1])
                        if (tableItem)
                            SetItemPauseState(tableItem, GetItemIndexInTable(tableItem, args[2]), args[3])
                    case "NT":
                        QueuePromptDisplay(args[1])
                    case "ID":
                        assetId := args[1]
                        SetTimer((*) => TranslateGui.RequestInternalDownload(assetId), -10)
                    case "CD":
                        ; 交给空闲任务建窗，避免在 Worker 消息回调中同步创建 XAML。
                        SetTimer(this._CountDownUiRequest.Bind(this, args.Clone(), wd, wd.pid), -10)
                    case "MB":
                        MsgBoxContent(args[1])
                    case "TT":
                        ToolTipContent(args[1])
                    case "OT":
                        OutputTipContent(args[1])
                    case "HO":
                        ; 输出→悬浮显示：文本已在 Worker 侧按条目变量渲染完成，主进程仅负责显示
                        HudOutputShow(args.Length >= 1 ? args[1] : ""
                            , args.Length >= 2 ? args[2] : ""
                            , args.Length >= 3 ? args[3] : ""
                            , args.Length >= 4 ? args[4] : "")
                    case "IP", "IB", "IF", "IS":
                        this._QueueWorkerInput(wd, Integer(args.RemoveAt(1)), opcode, args*)
                    case "IC":
                        this._CancelWorkerInput(wd, Integer(args[1]))
                    case "JY":
                        if (args.Length == 3)
                            ApplyJoyOutput(args[1], args[2], args[3])
                    case "ER":
                        ; Worker 错误上报（统一日志 C 项）：payload = "级别|workerIdx|完整信息"
                        ; 主进程写系统日志 + 弹错误弹窗；弹窗内已有 ErrorList 累积显示
                        try {
                            erParts := StrSplit(args[1], "|", , 3)
                            erLevel := erParts.Length >= 1 ? erParts[1] : "error"
                            erSrc := erParts.Length >= 2 ? ("Worker#" erParts[2]) : ("Worker#" wd.idx)
                            erMsg := erParts.Length >= 3 ? erParts[3] : args[1]
                            ; 走 RMTErrorShow 统一按级别提示（warn 气泡 / error 错误弹窗，均可开关）
                            erContext := ""
                            if (args.Length >= 2 && args[2] != "") {
                                try {
                                    parsed := JSON.parse(args[2])
                                    erContext := {mode: parsed["mode"], location: parsed["location"], command: parsed["command"]}
                                }
                            }
                            AiInstructionBuilder.RecordError(wd.tableID,wd.itemID,erMsg,erLevel,erContext)
                            RMTErrorShow("宏执行异常: " erMsg, erLevel, erSrc, erContext)
                        } catch as e2 {
                            try RMTLogDiag("工作池", "解析错误帧异常: " e2.Message)
                            RMTLogSys(RMT_LV_ERROR, "Worker#" wd.idx, "ER解析失败: " args[1])
                            MyErrorMsgBoxGui.ShowGui(args[1])
                        }
                    case "ST":
                        tableItem := GetTableByID(args[1])
                        if (tableItem) {
                            stopIndex := GetItemIndexInTable(tableItem, args[2])
                            stopItem := GetItemByIndex(tableItem, stopIndex)
                            if (stopItem && !(wd.tableID == args[1] && wd.itemID == args[2]))
                                SetTimer(StopMacro.Bind(tableItem, stopIndex), -1)
                        }
                    case "HK":
                        ; Worker 同步按键按住状态：tableID, itemID, key, state, source
                        SyncWorkerHoldKey(args[1], args[2], args[3], args[4], args.Length >= 5 ? args[5] : "")
                    case "GB":
                        tIdx := args[1]
                        iIdx := args[2]
                        nodeSerials := []
                        loop args.Length - 2 {
                            nodeSerials.Push(args[A_Index + 2])
                        }
                        HandleWorkerGraphBranches(wd, tIdx, iIdx, nodeSerials)
                    case "TR":
                        ; Worker 请求主进程触发（TR_MACRO 分支指令）：args = tableID, itemID
                        TriggerMacroHandler(args[1], args[2], "宏指令")
                }
            } catch as e {
                try RMTLogDiag("工作池", "处理 Worker 事件失败: " e.Message)
            }
        }
    }

    ; 归属取自当前分派令牌和条目，Worker 不能指定另一个宏或操作总线。
    ApplyViiperRequest(wd, requestID, deadline, kind, args*) {
        previous := A_IsCritical
        Critical("On")
        try {
            if (!wd.taskID || wd.stopRequested || !this.IsInstanceAlive(wd)
                || DllCall("GetTickCount64", "UInt64") >= Integer(deadline))
                return
            reply := "OK"
            try {
                switch kind {
                    case "key", "click":
                        owner := kind == "click" ? "click/" wd.taskID : ViiperInput.Owner(wd.tableID, wd.itemID)
                        if !ViiperInput.Key(args[1], Integer(args[2]), owner)
                            throw ValueError("Unsupported key: " args[1])
                    case "mouse":
                        ViiperInput.Mouse(Integer(args[1]), Integer(args[2]), Integer(args[3]), Integer(args[4]))
                    default:
                        throw ValueError("VIIPER: invalid operation")
                }
            } catch as err {
                reply := "VIIPER: " err.Message
            }
            this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("VA", requestID, reply)))
        } finally Critical(previous)
    }

    ReleaseViiperTask(wd, stopped) {
        if !wd.taskID
            return
        ; 点击和拖动在任务异常退出时也要收尾。正常结束允许跨次触发保持按下。
        try ViiperInput.ReleaseOwner("click/" wd.taskID)
        if stopped
            try ViiperInput.ReleaseOwner(ViiperInput.Owner(wd.tableID, wd.itemID))
    }

    CommitWorkerData(wd, requestID, deadline, payload) {
        ok := false
        previousCritical := A_IsCritical
        try {
            request := JSON.parse(payload)
            Critical("On")
            if (this.IsInstanceAlive(wd) && wd.taskID && !wd.stopRequested
                && DllCall("GetTickCount64", "uint64") < deadline) {
                CommitGlobalData(request[1], request[2])
                ok := true
            }
        } catch as e {
            try RMTLogDiag("工作池", "提交全局数据失败: " e.Message)
            ok := false
        } finally Critical(previousCritical)
        this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("VR", requestID, ok)))
    }

    _RemoveInputGui(req) {
        if (IsObject(this._inputGuis) && this._inputGuis.Has(req))
            this._inputGuis.Delete(req)
    }

    ; 输入弹窗：每请求独立实例（并发互不阻塞）；Worker 请求结果跨进程回传，主进程宏请求写本地槽位
    _QueueWorkerInput(wd, requestID, opcode, args*) {
        if (!wd.taskID || wd.stopRequested)
            return
        req := {wd: wd, taskID: wd.taskID, id: requestID, local: false, done: false}
        this._inputGuis[req] := true
        SetTimer((*) => this._ShowInputDialogReq(req, opcode, args*), -10)
    }

    _CancelWorkerInput(wd, id) {
        for req in this._inputGuis {
            if (!req.local && req.wd == wd && req.id == id) {
                this._CancelInput(req)
                break
            }
        }
    }

    _CancelWorkerInputs(wd) {
        pending := []
        for req in this._inputGuis {
            if (!req.local && req.wd == wd)
                pending.Push(req)
        }
        for req in pending
            this._CancelInput(req)
    }

    _CancelInput(req) {
        req.done := true
        this._RemoveInputGui(req)
        try req.gui._CloseWindow()
        req.gui := ""
    }

    ; 主进程宏输入请求：SetTimer 异步弹窗（避免宏执行上下文同步 XAMLHost），结果写回 req.result
    RequestLocalInput(opcode, timeoutMs, item, args*) {
        req := { wd: { idx: 0 }, local: true, done: false, result: "", item: item }
        argArr := []
        for a in args
            argArr.Push(a)
        SetTimer((*) => this._ShowInputDialogReq(req, opcode, argArr*), -10)
        deadline := InputResponseDeadline(timeoutMs, 500, item)
        loop {
            Sleep(100)
            if (IsObject(item) && item.Killed) {
                this._CancelInput(req)
                return ""
            }
            if (req.done)
                break
            if (deadline && A_TickCount > deadline) {
                this._TimeoutInputDialog(req, opcode)
                break
            }
        }
        this._RemoveInputGui(req)
        return req.result
    }

    _ShowInputDialogReq(req, opcode, args*) {
        if (req.done)
            return
        this._inputGuis[req] := true   ; 追踪活动实例
        GraphPoolLog("输入请求处理", Format("wd=#{1} op={2}", req.wd.idx, opcode))
        pack := SplitInputReqArgs(args)
        real := pack.args
        try {
            if (opcode == "IS") {
                if (MainSoftData.SelectAreaAction != "") {
                    SetTimer((*) => this._ShowInputDialogReq(req, opcode, args*), -100)
                    return
                }
                selector := RuntimeScreenShotArea()
                req.gui := selector
                cancelCheck := () => req.local && IsObject(req.item) && req.item.Killed && this._CancelInput(req)
                SetTimer(cancelCheck, 50)
                try area := selector.Select()
                finally SetTimer(cancelCheck, 0)
                this._SendInputResult(req, "IR", area*)
                return
            }
            if (opcode == "IF") {
                req.nativeFile := true
                this._nativeFileQueue.Push({req: req, timeoutMs: pack.timeoutMs,
                    title: real.Length ? SubStr(real[1], 7) : GetLang("选择文件"),
                    folder: real.Length >= 2 && real[2] == "folder=1"})
                this._ScheduleNativeFile()
                return
            }
            if (opcode == "IB") {
                ; 输入按钮条
                gui := InputBtnXamlGui()
                req.gui := gui
                gui.TrueAction := (*) => this._SendInputResult(req, "IR", "true")
                gui.FalseAction := (*) => this._SendInputResult(req, "IR", "false")
                gui.ContinueAction := (*) => this._SendInputResult(req, "IR", "continue")
                gui.CancelAction := (*) => this._SendInputResult(req, "IR", "cancel")
                gui.PauseAction := (*) => this._SendInputResult(req, "IR", "pause")
                gui.TerminateAction := (*) => this._SendInputResult(req, "IR", "terminate")
                gui.SelectAction := (val) => this._SendInputResult(req, "IR", val)
                gui.HideAction := (*) => this._SendInputResult(req, "IR", "cancel")
                gui.ShowGui(Integer(real.Length >= 1 ? real[1] : 1)
                    , real.Length >= 2 ? real[2] : ""
                    , real.Length >= 3 ? real[3] : ""
                    , real.Length >= 4 ? real[4] : "")
            } else {
                ; XAML 输入框
                gui := CustomInputGui()
                req.gui := gui
                gui.SureAction := (val) => this._SendInputResult(req, "IR", "1", val)
                gui.HideAction := (*) => this._SendInputResult(req, "IR", "0", "")
                gui.CloseAction := (*) => this._SendInputResult(req, "IR", "0", "")
                gui.ShowGui(real.Length >= 1 ? real[1] : "", real.Length >= 2 ? real[2] : "")
            }
            if (pack.timeoutMs > 0)
                SetTimer((*) => this._TimeoutInputDialog(req, opcode), -pack.timeoutMs)
        } catch as e {
            GraphPoolLog("输入弹窗异常", Format("err={1} wd=#{2}", e.Message, req.wd.idx))
            if (opcode == "IB")
                this._SendInputResult(req, "IR", "cancel")
            else
                this._SendInputResult(req, "IR", "0", "")
        }
    }

    _ScheduleNativeFile() {
        if (!this._nativeFileActive && this._nativeFileQueue.Length && this._nativeFileNext = "") {
            this._nativeFileNext := ObjBindMethod(this, "_ShowNextNativeFile")
            SetTimer(this._nativeFileNext, -1)
        }
    }

    _ShowNextNativeFile() {
        this._nativeFileNext := ""
        if (this._nativeFileActive)
            return
        while (this._nativeFileQueue.Length) {
            request := this._nativeFileQueue.RemoveAt(1)
            req := request.req
            if (req.done)
                continue
            ; Windows 原生文件选择器在主线程使用模态循环，不在其中嵌套另一个。
            this._nativeFileActive := true
            timeoutCheck := (*) => this._TimeoutInputDialog(req, "IF")
            cancelCheck := () => req.item.Killed && this._CancelInput(req)
            try {
                dialog := InputFileDialog()
                this._nativeFileCurrent := dialog
                req.gui := dialog
                if (request.timeoutMs > 0)
                    SetTimer(timeoutCheck, -request.timeoutMs)
                if (req.local && IsObject(req.item))
                    SetTimer(cancelCheck, 100)
                path := dialog.Show(request.title, request.folder)
                if (req.HasOwnProp("fileTimedOut"))
                    this._SendInputResult(req, "IR", "timeout")
                else
                    this._SendInputResult(req, "IR", path != "" ? "1" : "0", path)
            } catch as e {
                GraphPoolLog("输入弹窗异常", Format("err={1} wd=#{2}", e.Message, req.wd.idx))
                this._SendInputResult(req, "IR", req.HasOwnProp("fileTimedOut") ? "timeout" : "0", "")
            } finally {
                SetTimer(timeoutCheck, 0)
                SetTimer(cancelCheck, 0)
                this._nativeFileCurrent := ""
                this._nativeFileActive := false
                this._ScheduleNativeFile()
            }
            return
        }
    }

    _TimeoutInputDialog(req, opcode) {
        if (req.done)
            return
        gui := req.HasOwnProp("gui") ? req.gui : ""
        if (opcode == "IF" && gui is InputFileDialog) {
            ; 先退出原生模态循环，再回传结果，避免 Worker 紧接着重入文件选择。
            req.fileTimedOut := true
            gui._CloseWindow()
            return
        }
        this._SendInputResult(req, "IR", "timeout")
        try gui._CloseWindow()
    }

    ; 回传输入结果（同一请求只回传一次）
    _SendInputResult(req, opcode, args*) {
        if (req.done)
            return
        req.done := true
        this._RemoveInputGui(req)
        try req.gui := ""
        catch {
            ; 注意：catch 必须带大括号，否则会吞掉下方回传 try 块
        }
        if (req.local) {
            req.result := args
        } else if (this.IsInstanceAlive(req.wd) && req.wd.taskID == req.taskID) {
            payload := EncodeBatch(EncodeCommand(opcode, req.id, args*))
            this.PushTask(req.wd, MsgType.EVENT, 0, payload)
        }
    }

    _CountDownUiRequest(args, wd, pid) {
        if (args[1] == "closeAt") {
            CloseXamlCountDowns(args[2], args.Length >= 3 ? args[3] : "")
            return
        }
        if (args[1] == "stop") {
            CloseXamlCountDown(args[2])
            return
        }
        if (wd.pid != pid || !this.IsInstanceAlive(wd))
            return
        token := args[2]
        done := (*) => this._CountDownUiClosed(wd, pid, token)
        ownerPid := args.Length >= 6 && args[6] == "1" ? 0 : pid
        name := args.Length >= 7 ? args[7] : ""
        options := args.Length >= 8 ? args[8] : ""
        try StartXamlCountDown(token, Number(args[3]), Number(args[4]), Number(args[5]), done, ownerPid, name, options)
        catch as e {
            RMTLogSys(RMT_LV_ERROR, "CountDown", e.Message)
            done.Call()
        }
    }

    _CountDownUiClosed(wd, pid, token) {
        if (wd.pid == pid)
            this.PushTask(wd, MsgType.EVENT, 0, EncodeBatch(EncodeCommand("CC", token)))
    }

    PushTask(wd, type, id, payload, flags := 0) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!this.IsInstanceAlive(wd) || !wd.tx.Send(type, id, payload, flags))
                return false
            this.WakeWorker(wd)
            return true
        } finally Critical(previousCritical)
    }

    WakeWorker(wd) {
        if (wd.hEvt)
            SetEvent(wd.hEvt)
        if (wd.hwnd)
            DllCall("PostMessageW", "ptr", wd.hwnd, "uint", WM_MASTER_TO_WORKER, "uptr", 0, "ptr", 0)
    }
}
