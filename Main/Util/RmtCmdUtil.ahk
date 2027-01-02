#Requires AutoHotkey v2.0

; =================================================================
; RMT 命令行（供其他软件调用）
;
;   rmt --help 查看完整用法。宏按 g-m-n（分组、模块、宏）寻址，从 1 开始。
;   rmt --set / --get 用 --type str|int|float|arr 指定变量类型。
;
; 环境变量 rmt = 程序完整路径（未编译时为 rmt.cmd）。
; 同时把 rmt.cmd 所在目录加入用户 PATH，因此新开的终端可直接输入 rmt。
; 已以管理员运行时，再写入系统环境变量 rmt，并把命令目录加入系统 PATH。
;
; 单实例：命名互斥。已有实例时，把参数写入命令队列，由常驻实例执行，
; 避免再次启动把正在跑的宏杀掉。需要结果的调用在进程退出前把文本写到标准输出。
; =================================================================

global RMT_CmdMutex := 0
global RMT_ShowEvent := 0
global RMT_ShowEventName := "Local\RMT_ShowMainWindow"
global RMT_CmdQueueDir := ""
global RMT_PidFile := ""
global RMT_CmdReadyFile := ""
global RMT_CmdOwnConsole := false

RmtCmdInitPaths() {
    global RMT_CmdQueueDir, RMT_PidFile, RMT_CmdReadyFile
    ; 队列/单实例文件放软件目录 Cache\，不用 %TEMP%（部分用户账户对该目录无写权限）。
    ; CLI 客户端进程也走这里，A_ScriptDir 对主程序与编译版都指向软件根目录。
    cacheDir := RmtPaths.Script("Cache")
    if (!DirExist(cacheDir))
        DirCreate(cacheDir)
    RMT_CmdQueueDir := RmtPaths.Join(cacheDir, "RMT_CmdQueue")
    RMT_PidFile := RmtPaths.Join(cacheDir, "RMT_SingleInstance.pid")
    RMT_CmdReadyFile := RmtPaths.Join(cacheDir, "RMT_SingleInstance.ready")
}

; 创建并持有命名互斥。已被占用时返回 0。
RmtCreateMutex(&errorCode := 0) {
    h := DllCall("kernel32\CreateMutexW", "Ptr", 0, "Int", 1, "WStr", "Local\RMT_SingleInstance", "Ptr")
    err := A_LastError
    errorCode := err
    if (!h)
        return 0
    if (err == 183) {    ; ERROR_ALREADY_EXISTS
        DllCall("kernel32\CloseHandle", "Ptr", h)
        return 0
    }
    return h
}

RmtReleaseMutex(h) {
    global RMT_CmdMutex
    if (h) {
        DllCall("kernel32\ReleaseMutex", "Ptr", h)
        DllCall("kernel32\CloseHandle", "Ptr", h)
    }
    if (RMT_CmdMutex = h)
        RMT_CmdMutex := 0
}

; 唯一实例返回 true。命令行调用在本函数内转发并退出，不会返回。
EnsureSingleInstance() {
    global RMT_CmdMutex
    RmtCmdInitPaths()
    if (!DirExist(RMT_CmdQueueDir))
        DirCreate(RMT_CmdQueueDir)

    if (RmtCmdHasMutuallyExclusiveWindowFlags(A_Args))
        RmtCmdEmit(GetLang("参数冲突：--min 与 --show 不能同时使用"), 1)
    if (helpText := RmtCmdHelpForArgs(A_Args))
        RmtCmdEmit(helpText, 0)
    if (RmtCmdIsVersion(A_Args))
        RmtCmdEmit(RmtCmdVersionText(), 0)

    loop {
        mutex := RmtCreateMutex(&mutexError)
        if (mutex) {
            if (RmtCmdIsExit(A_Args)) {
                RmtReleaseMutex(mutex)
                RmtCmdEmit("", 0)
            }
            if (RmtCmdHasAction(A_Args)) {
                if (RmtCmdIsUnknownCommand(A_Args)) {
                    cmdArgs := RmtCmdStripLaunchFlags(A_Args)
                    RmtReleaseMutex(mutex)
                    RmtCmdEmit(Format(GetLang("未知指令: {}，使用 rmt --help 查看"), cmdArgs[1]), 1)
                }
                ; 这次启动只做客户端：放开互斥，拉起常驻实例，转发指令后退出
                RmtReleaseMutex(mutex)
                if (!RmtCmdSpawnServer(A_Args) || !RmtCmdWaitReady(120000)) {
                    RmtCmdEmit("若梦兔启动失败或超时", 2)
                    return false
                }
                RmtCmdClientFinish(RmtCmdClientArgs(A_Args))
                return false
            }
            RMT_CmdMutex := mutex
            RmtWritePid()
            return true
        }

        ; 已有实例：普通再次启动只唤出窗口；仅明确的提权切换才接管。
        if (RmtCmdIsTakeover(A_Args)) {
            ; 普通权限进程不能读取或结束管理员实例；先提权，再校验旧进程并接管。
            ; ERROR_ACCESS_DENIED 也可能来自管理员实例创建的互斥对象。
            if (!IsProcessElevated() && (mutexError == 5 || RmtCmdProcessIsElevated(RmtReadPid()))) {
                ElevateToAdmin()
                return false
            }
            h := RmtCmdTakeover()
            if (h) {
                RMT_CmdMutex := h
                RmtWritePid()
                return true
            }
            return false
        }
        ; 普通启动等待显示窗口时，原实例可能正在退出；退出后重新竞争互斥，不重放业务指令。
        args := RmtCmdClientArgs(A_Args)
        if (args.Length == 1 && (args[1] = "--show" || args[1] = "--min") && !RmtCmdLocalServer()) {
            ; 互斥按会话共享，文件队列按安装目录隔离。跨目录只允许请求显示。
            if (args[1] = "--show" && RmtCmdSignalShow())
                return false
            if (RmtCmdLaunchTargetExited(0))
                continue
            if (args[1] = "--min")
                return false
            msg := GetLang("另一个 RMT 实例正在运行，请先从托盘退出后再打开。")
            if (RmtCmdHasAction(A_Args))
                RmtCmdEmit(msg, 2)
            StandaloneXaml.Message(msg, "RMT", "Icon!")
            return false
        }
        RmtCmdClientFinish(args, !RmtCmdHasAction(A_Args))
        Sleep(50)
    }
}

RmtCmdLocalServer() {
    ; 刚取得互斥的实例可能还没写 PID。避免把请求留在无人处理的目录中。
    loop 20 {
        pid := RmtReadPid()
        if (pid > 0 && pid != ProcessExist() && ProcessExist(pid)) {
            ; 复制整个安装目录时可能连同运行中的 PID 一起复制，不能据此认定队列也在本目录。
            if (A_IsCompiled) {
                try {
                    SplitPath(ProcessGetPath(pid), , &dir)
                    return dir = A_ScriptDir
                }
            } else {
                try {
                    for proc in ComObjGet("winmgmts:").ExecQuery("Select CommandLine from Win32_Process where ProcessId=" pid) {
                        if (proc.CommandLine != "")
                            return !!InStr(proc.CommandLine, A_ScriptDir "\")
                    }
                }
            }
            ; 旧实例权限较高时可能无法读取进程信息，沿用原有本地转发。
            return true
        }
        if (RmtCmdLaunchTargetExited(0))
            return false
        Sleep(50)
    }
    return false
}

RmtCmdConsumeShow() {
    return RMT_ShowEvent && DllCall("kernel32\WaitForSingleObject", "Ptr", RMT_ShowEvent, "UInt", 0, "UInt") == 0
}

RmtCmdSignalShow() {
    event := DllCall("kernel32\OpenEventW", "UInt", 2, "Int", false, "Str", RMT_ShowEventName, "Ptr")
    if (!event)
        return false
    try return DllCall("kernel32\SetEvent", "Ptr", event, "Int")
    finally DllCall("kernel32\CloseHandle", "Ptr", event)
}

RmtWritePid() {
    global RMT_PidFile, RMT_ShowEvent
    ; 自动复位事件可保留建窗期间的显示请求，由常驻实例的命令轮询消费。
    RMT_ShowEvent := DllCall("kernel32\CreateEventW", "Ptr", 0, "Int", false, "Int", false,
        "Str", RMT_ShowEventName, "Ptr")
    try FileDelete(RMT_PidFile)
    FileAppend(ProcessExist(), RMT_PidFile)
}

RmtReadPid() {
    global RMT_PidFile
    if (!FileExist(RMT_PidFile))
        return 0
    try
        return Integer(Trim(FileRead(RMT_PidFile)))
    return 0
}

; 结束旧实例并拿到互斥句柄。句柄必须交还给调用方，不能在这里丢掉。
RmtCmdTakeover() {
    oldPid := RmtReadPid()
    if (RmtCmdProcessIsThisApp(oldPid)) {
        try ProcessClose(oldPid)
    }
    loop 200 {
        h := RmtCreateMutex()
        if (h)
            return h
        Sleep(50)
    }
    return 0
}

RmtCmdProcessIsElevated(pid) {
    if (!pid)
        return false
    process := DllCall("kernel32\OpenProcess", "UInt", 0x1000, "Int", false, "UInt", pid, "Ptr")
    if (!process)
        return A_LastError == 5
    token := 0
    try {
        if (!DllCall("advapi32\OpenProcessToken", "Ptr", process, "UInt", 0x0008, "Ptr*", &token))
            return A_LastError == 5
        elevated := 0, size := 0
        return DllCall("advapi32\GetTokenInformation", "Ptr", token, "Int", 20
            , "UInt*", &elevated, "UInt", 4, "UInt*", &size) && elevated != 0
    } finally {
        if (token)
            DllCall("kernel32\CloseHandle", "Ptr", token)
        DllCall("kernel32\CloseHandle", "Ptr", process)
    }
}

RmtCmdProcessIsThisApp(pid) {
    if (!pid || pid == ProcessExist() || !ProcessExist(pid))
        return false
    cmd := ""
    try {
        wmi := ComObjGet("winmgmts:")
        query := wmi.ExecQuery("Select CommandLine from Win32_Process where ProcessId=" pid)
        for proc in query
            cmd := proc.CommandLine
    }
    if (cmd != "" && InStr(cmd, RmtPaths.ScriptFile))
        return true
    try {
        path := ProcessGetPath(pid)
        if (StrLower(path) = StrLower(RmtPaths.ScriptFile))
            return true
    }
    return false
}

; ---------- 参数分类 ----------

RmtCmdSame(a, b) {
    return StrLower(a) = StrLower(b)
}

RmtCmdLaunchFlag(arg) {
    switch StrLower(arg) {
        case "--min": return "--min"
        case "--show": return "--show"
        case "--admin": return "--admin"
        case "--elevated": return "--elevated"
    }
    return ""
}

RmtCmdHasMutuallyExclusiveWindowFlags(args) {
    if !(args is Array)
        return false
    hasMin := false
    hasShow := false
    for a in args {
        flag := RmtCmdLaunchFlag(a)
        if (flag == "")
            break
        if (flag == "--min")
            hasMin := true
        else if (flag == "--show")
            hasShow := true
    }
    return hasMin && hasShow
}

RmtCmdStripLaunchFlags(args) {
    rest := []
    if !(args is Array)
        return rest
    inCmd := false
    for a in args {
        if (!inCmd && RmtCmdLaunchFlag(a) != "")
            continue
        inCmd := true
        rest.Push(a)
    }
    return rest
}

RmtCmdIsLaunchFlag(arg) {
    return RmtCmdLaunchFlag(arg) != ""
}

RmtCmdHelpForArgs(args) {
    cmdArgs := RmtCmdStripLaunchFlags(args)
    if (cmdArgs.Length < 1)
        return ""
    a := StrLower(Trim(cmdArgs[1]))
    if (a = "--help")
        return RmtCmdHelpText()
    if (a = "macro" || a = "var") {
        if (cmdArgs.Length < 2 || StrLower(Trim(cmdArgs[2])) = "--help") {
            switch a {
                case "macro": return RmtCmdMacroHelpText()
                case "var": return RmtCmdVarHelpText()
            }
        }
    }
    return ""
}

RmtCmdIsHelp(args) {
    return RmtCmdHelpForArgs(args) != ""
}

RmtCmdIsVersion(args) {
    cmdArgs := RmtCmdStripLaunchFlags(args)
    if (cmdArgs.Length < 1)
        return false
    a := StrLower(Trim(cmdArgs[1]))
    return a = "--version"
}

RmtCmdIsExit(args) {
    cmdArgs := RmtCmdStripLaunchFlags(args)
    if (cmdArgs.Length < 1)
        return false
    a := StrLower(Trim(cmdArgs[1]))
    return a = "exit"
}

RmtCmdIsUnknownCommand(args) {
    cmdArgs := RmtCmdStripLaunchFlags(args)
    if (cmdArgs.Length < 1)
        return false
    a := StrLower(Trim(cmdArgs[1]))
    return !(a = "macro" || a = "var" || a = "exit" || a = "--help" || a = "--version")
}

RmtCmdVersionText() {
    global RMT_VERSION
    return "RMTv" RMT_VERSION
}

; 除全局启动选项外，还有需要执行的指令
RmtCmdHasAction(args) {
    return RmtCmdStripLaunchFlags(args).Length > 0
}

; 仅有提权标记时关掉旧实例并接管；普通双击或任务栏入口不能终止原进程。
RmtCmdIsTakeover(args) {
    if !(args is Array) || args.Length = 0
        return false
    for a in args {
        if (RmtCmdLaunchFlag(a) != "--elevated")
            return false
    }
    return true
}

; 转发给常驻实例的参数。--min / --show 若与命令组合会先调整窗口状态再执行命令。
RmtCmdClientArgs(args) {
    action := []
    hasMin := false
    hasShow := false
    for a in args {
        flag := action.Length ? "" : RmtCmdLaunchFlag(a)
        if (flag == "--min")
            hasMin := true
        else if (flag == "--show")
            hasShow := true
        else if (flag == "")
            action.Push(a)
    }
    if (action.Length) {
        if (hasMin)
            action.InsertAt(1, "--min")
        else if (hasShow)
            action.InsertAt(1, "--show")
        return action
    }
    if (hasMin)
        return ["--min"]
    return ["--show"]
}

RmtCmdTail(args, index) {
    text := ""
    if (args.Length < index)
        return ""
    loop args.Length - index + 1 {
        if (A_Index > 1)
            text .= " "
        text .= args[index + A_Index - 1]
    }
    return text
}

RmtCmdQuote(text) {
    return '"' StrReplace(text, '"', '""') '"'
}

; ---------- 客户端：拉起常驻实例、转发、取回结果 ----------

RmtCmdHostCommand(switches := "") {
    command := RmtCmdQuote(A_IsCompiled ? RmtPaths.ScriptFile : RmtPaths.Interpreter)
    if (switches != "")
        command .= " " switches
    if (A_IsCompiled)
        return command
    return command " " RmtCmdQuote(RmtPaths.ScriptFile)
}

; 配置升级发生在 HandleOpenArg 之前。重启时只传启动参数，避免重放业务命令。
RmtCmdLaunchOptions(args) {
    launch := ""
    for a in args {
        flag := RmtCmdLaunchFlag(a)
        if (flag == "")
            break
        if (flag != "--elevated")
            launch .= " " RmtCmdQuote(flag)
    }
    return launch
}

RmtCmdSpawnServer(args) {
    global RMT_CmdReadyFile
    try FileDelete(RMT_CmdReadyFile)
    launch := RmtCmdLaunchOptions(args)
    ; 直接 CreateProcess 且不继承句柄，避免常驻实例一直占用客户端
    ; 重定向的输出文件或管道，导致文件无法删除或管道无法结束。
    ; DETACHED_PROCESS 保持「脱离当前控制台」的原语义。
    exe := A_IsCompiled ? RmtPaths.ScriptFile : RmtPaths.Interpreter
    cmdLine := RmtCmdQuote(exe)
    if (!A_IsCompiled)
        cmdLine .= " " RmtCmdQuote(RmtPaths.ScriptFile)
    cmdLine .= launch
    cmdBuf := Buffer((StrLen(cmdLine) + 1) * 2, 0)
    StrPut(cmdLine, cmdBuf, "UTF-16")
    si := Buffer(A_PtrSize == 8 ? 104 : 68, 0)
    NumPut("UInt", si.Size, si)
    pi := Buffer(A_PtrSize * 2 + 8, 0)
    if (DllCall("CreateProcessW"
        , "Ptr", 0
        , "Ptr", cmdBuf.Ptr
        , "Ptr", 0
        , "Ptr", 0
        , "Int", 0          ; bInheritHandles = FALSE
        , "UInt", 0x8       ; DETACHED_PROCESS
        , "Ptr", 0
        , "Ptr", 0
        , "Ptr", si
        , "Ptr", pi)) {
        DllCall("CloseHandle", "Ptr", NumGet(pi, 0, "Ptr"))     ; hProcess
        DllCall("CloseHandle", "Ptr", NumGet(pi, A_PtrSize, "Ptr"))     ; hThread
        return true
    }
    ; 兜底：老方式经 cmd start 启动（可能继承句柄，但不至于起不来）
    cmd := RmtCmdQuote(A_ComSpec) " /c start `"`" " RmtCmdHostCommand() launch
    try {
        Run(cmd)
        return true
    } catch as e {
        try RMTLogDiag("RMT指令", "执行命令失败: " e.Message)
        return false
    }
}

RmtCmdWaitReady(timeoutMs) {
    global RMT_CmdReadyFile
    end := A_TickCount + timeoutMs
    while (A_TickCount < end) {
        if (FileExist(RMT_CmdReadyFile)) {
            pid := 0
            try pid := Integer(Trim(FileRead(RMT_CmdReadyFile)))
            if (pid > 0 && ProcessExist(pid))
                return true
        }
        Sleep(100)
    }
    return false
}

RmtCmdClientFinish(args, recoverLaunch := false) {
    if !(args is Array) || args.Length = 0
        RmtCmdEmit("", 0)
    serverPid := recoverLaunch ? RmtReadPid() : 0
    reqId := RmtCmdForward(args)
    packed := RmtCmdWaitResult(reqId, recoverLaunch ? 120000 : 15000, serverPid, recoverLaunch)
    code := 0
    text := ""
    if (packed != "")
        RmtCmdUnpack(packed, &code, &text)
    if (packed == "" && (recoverLaunch || args[1] = "--show")) {
        ; 显示/后台启动请求可安全重试；取消旧请求，避免下次启动再执行过期请求。
        global RMT_CmdQueueDir
        try FileDelete(RmtPaths.Join(RMT_CmdQueueDir, "req_" reqId ".cmd"))
        try FileDelete(RmtPaths.Join(RMT_CmdQueueDir, "res_" reqId ".txt"))
        if (recoverLaunch && RmtCmdLaunchTargetExited(serverPid))
            return false
    }
    if (packed == "")
        RmtCmdEmit("指令执行超时", 2)
    RmtCmdEmit(text, code)
}

RmtCmdForward(args) {
    global RMT_CmdQueueDir
    ; 把本次任务栏/双击启动取得的前台权限交给已有实例，允许它激活引擎窗口。
    if (args.Length && RmtCmdSame(args[1], "--show")) {
        pid := RmtReadPid()
        if (pid)
            DllCall("user32\AllowSetForegroundWindow", "UInt", pid)
    }
    if (!DirExist(RMT_CmdQueueDir))
        DirCreate(RMT_CmdQueueDir)
    reqId := Format("{}_{}_{}", A_Now, ProcessExist(), Random(1000, 99999))
    content := ""
    for a in args
        content .= a Chr(31)
    content := RegExReplace(content, Chr(31) "$")
    FileAppend(content, RmtPaths.Join(RMT_CmdQueueDir, "req_" reqId ".cmd"), "UTF-8-RAW")
    return reqId
}

; 退出回调可能先删除 PID 文件、稍后才释放互斥；无 PID 时以互斥是否已释放为准。
RmtCmdLaunchTargetExited(serverPid) {
    if (serverPid)
        return !ProcessExist(serverPid)
    mutex := RmtCreateMutex()
    if (!mutex)
        return false
    RmtReleaseMutex(mutex)
    return true
}

RmtCmdWaitResult(reqId, timeoutMs, serverPid := 0, recoverLaunch := false) {
    global RMT_CmdQueueDir
    resFile := RmtPaths.Join(RMT_CmdQueueDir, "res_" reqId ".txt")
    end := A_TickCount + timeoutMs
    while (A_TickCount < end) {
        if (FileExist(resFile)) {
            try {
                res := FileRead(resFile, "UTF-8")
                try FileDelete(resFile)
                return res
            }
        }
        if (recoverLaunch && RmtCmdLaunchTargetExited(serverPid))
            return ""
        Sleep(50)
    }
    return ""
}

RmtCmdPack(result) {
    return result.code "`n" result.text
}

RmtCmdUnpack(packed, &code, &text) {
    code := 0
    text := ""
    pos := InStr(packed, "`n")
    if (!pos) {
        text := packed
        return
    }
    head := SubStr(packed, 1, pos - 1)
    text := SubStr(packed, pos + 1)
    if (IsNumber(head))
        code := Integer(head)
    else
        text := packed
}

; ---------- 常驻实例 ----------

StartCmdQueueListener() {
    global RMT_CmdQueueDir, RMT_CmdReadyFile
    RmtCmdInitPaths()
    if (!DirExist(RMT_CmdQueueDir))
        DirCreate(RMT_CmdQueueDir)
    SetTimer(RmtCmdPoll, 200)
    OnExit(RmtCmdOnExit)
    try FileDelete(RMT_CmdReadyFile)
    FileAppend(ProcessExist(), RMT_CmdReadyFile)
}

RmtCmdOnExit(*) {
    global RMT_PidFile, RMT_CmdReadyFile, RMT_ShowEvent
    if (RMT_ShowEvent) {
        DllCall("kernel32\CloseHandle", "Ptr", RMT_ShowEvent)
        RMT_ShowEvent := 0
    }
    me := ProcessExist()
    if (RmtReadPid() = me)
        try FileDelete(RMT_PidFile)
    readyPid := 0
    try readyPid := Integer(Trim(FileRead(RMT_CmdReadyFile)))
    if (readyPid = me)
        try FileDelete(RMT_CmdReadyFile)
}

RmtCmdPoll(*) {
    global RMT_CmdQueueDir
    if (RmtCmdConsumeShow())
        RefreshGui()
    if (!DirExist(RMT_CmdQueueDir))
        return
    loop files, RmtPaths.Join(RMT_CmdQueueDir, "req_*.cmd") {
        filePath := A_LoopFilePath
        SplitPath(filePath, , , , &nameNoExt)
        reqId := StrReplace(nameNoExt, "req_", "")
        result := RmtCmdFail("指令执行失败")
        try {
            content := FileRead(filePath, "UTF-8")
            args := StrSplit(content, Chr(31))
            result := RmtCmdDispatch(args)
        } catch as e {
            result := RmtCmdFail(e.Message)
        }
        RmtCmdPublishResult(reqId, result)
        try FileDelete(filePath)
    }
}

RmtCmdPublishResult(reqId, result) {
    global RMT_CmdQueueDir
    dest := RmtPaths.Join(RMT_CmdQueueDir, "res_" reqId ".txt")
    tmp := dest ".tmp"
    try FileDelete(tmp)
    FileAppend(RmtCmdPack(result), tmp, "UTF-8-RAW")
    try FileMove(tmp, dest, 1)
}

; 本进程自己就是常驻实例时（例如只带 --min 启动），启动完成后执行残留参数
RmtRunStartupCommands() {
    global MySoftData
    if (!IsObject(MySoftData) || !MySoftData.HasProp("StartupCmdArr") || MySoftData.StartupCmdArr.Length == 0)
        return
    args := MySoftData.StartupCmdArr
    MySoftData.StartupCmdArr := []
    try result := RmtCmdDispatch(args)
    catch as e
        result := RmtCmdFail(e.Message)
    if (result.text != "")
        RmtCmdWriteOut(result.text)
}

; ---------- 指令执行 ----------

RmtCmdOk(text := "") {
    return { code: 0, text: String(text) }
}

RmtCmdFail(text) {
    return { code: 1, text: String(text) }
}

RmtParseGMN(str, &g, &m, &n) {
    g := 0, m := 0, n := 0
    parts := StrSplit(str, "-")
    if (parts.Length == 3 && RegExMatch(parts[1], "^\d+$") && RegExMatch(parts[2], "^\d+$") && RegExMatch(parts[3], "^\d+$")) {
        g := Integer(parts[1])
        m := Integer(parts[2])
        n := Integer(parts[3])
    }
}

RmtTableItemByGMN(g, m, n, &tableItem, &index) {
    global MySoftData
    tableItem := ""
    index := 0
    if (!IsObject(MySoftData) || g < 1 || m < 1 || n < 1 || g > MySoftData.MacroGroupOrder.Length)
        return false
    groupId := MySoftData.MacroGroupOrder[g]
    ; 分组属于模块。表内序号可能跨模块，不能直接用模块内序号访问 Items。
    for table in MySoftData.TableInfo {
        if (IsStaticTable(table))
            continue
        for fold in table.Folds {
            if (fold.GroupID != groupId)
                continue
            if (--m > 0)
                continue
            for i, row in table.Items {
                if (row.FoldID == fold.ID && --n == 0) {
                    tableItem := table
                    index := i
                    return true
                }
            }
            return false
        }
    }
    return false
}

RmtCmdItemStatus(item) {
    paused := false
    try paused := (item.Pause = 1 || item.Pause = true)
    state := 0
    try state := Integer(item.ColorState)
    if (paused || state = 2)
        return "2"
    if (state = 1)
        return "1"
    return "0"
}

RmtCmdSafeStr(value) {
    if (IsObject(value))
        return ""
    return String(value)
}

RmtCmdHideMain() {
    try {
        if (IsSet(MainSoftData) && IsObject(MainSoftData) && IsObject(MainSoftData.MyGui))
            MainSoftData.MyGui.Hide()
    }
}

RmtCmdDispatch(args) {
    global MySoftData, MainSoftData
    if !(args is Array) || args.Length < 1
        return RmtCmdFail("缺少指令，使用 rmt --help 查看")
    if (RmtCmdHasMutuallyExclusiveWindowFlags(args))
        return RmtCmdFail(GetLang("参数冲突：--min 与 --show 不能同时使用"))
    idx := 1
    while (idx <= args.Length) {
        flag := RmtCmdLaunchFlag(args[idx])
        if (flag == "")
            break
        if (flag == "--min") {
            MainSoftData.IsMinStart := true
            RmtCmdHideMain()
        } else if (flag == "--show") {
            MainSoftData.IsMinStart := false
            RefreshGui()
        }
        idx += 1
    }
    if (idx > args.Length)
        return RmtCmdOk()
    rest := []
    loop args.Length - idx + 1
        rest.Push(args[idx + A_Index - 1])
    top := StrLower(Trim(rest[1]))
    switch top {
        case "--help":
            return RmtCmdOk(RmtCmdHelpText())
        case "--version":
            return RmtCmdOk(RmtCmdVersionText())
        case "exit":
            SetTimer(() => ExitApp(), -50)
            return RmtCmdOk()
        case "macro":
            return RmtCmdMacroDispatch(rest)
        case "var":
            return RmtCmdVarDispatch(rest)
        default:
            return RmtCmdFail(Format(GetLang("未知指令: {}，使用 rmt --help 查看"), rest[1]))
    }
}

RmtCmdMacroDispatch(args) {
    if (args.Length < 2)
        return RmtCmdOk(RmtCmdMacroHelpText())
    sub := StrLower(Trim(args[2]))
    switch sub {
        case "--help":
            return RmtCmdOk(RmtCmdMacroHelpText())
        case "run", "kill", "pause", "resume", "enable", "disable", "status":
            subArgs := [sub]
            loop args.Length - 2
                subArgs.Push(args[A_Index + 2])
            return RmtCmdMacroOp(sub, subArgs)
        default:
            return RmtCmdFail("未知子命令: macro " args[2] "，使用 rmt macro --help 查看")
    }
}

RmtCmdVarDispatch(args) {
    if (args.Length < 2)
        return RmtCmdOk(RmtCmdVarHelpText())
    sub := StrLower(Trim(args[2]))
    subArgs := [sub]
    loop args.Length - 2
        subArgs.Push(args[A_Index + 2])
    switch sub {
        case "--help":
            return RmtCmdOk(RmtCmdVarHelpText())
        case "set":
            return RmtCmdSetVar(subArgs)
        case "get":
            return RmtCmdGetVar(subArgs)
        case "unset":
            return RmtCmdUnsetVar(subArgs)
        case "list":
            return RmtCmdListVars(subArgs)
        default:
            return RmtCmdFail("未知子命令: var " args[2] "，使用 rmt var --help 查看")
    }
}

RmtCmdStatusAll() {
    global MySoftData
    if (!IsObject(MySoftData) || !IsObject(MySoftData.TabTable))
        return RmtCmdOk("")
    lines := []
    gIdx := 0
    for tab in MySoftData.TabTable {
        if (!IsObject(tab) || !IsObject(tab.TableList))
            continue
        gIdx += 1
        mIdx := 0
        for tbl in tab.TableList {
            if (!IsObject(tbl) || !IsObject(tbl.Items))
                continue
            mIdx += 1
            nIdx := 0
            for item in tbl.Items {
                nIdx += 1
                lines.Push(gIdx "-" mIdx "-" nIdx " = " RmtCmdItemStatus(item))
            }
        }
    }
    text := ""
    for i, line in lines {
        if (i > 1)
            text .= "`n"
        text .= line
    }
    return RmtCmdOk(text)
}

RmtCmdMacroOp(cmd, args) {
    if (args.Length < 2) {
        if (cmd = "kill" || cmd = "pause" || cmd = "resume")
            return RmtCmdFail("用法: rmt macro " cmd " <g-m-n|all>")
        return RmtCmdFail("用法: rmt macro " cmd " <g-m-n>")
    }
    target := StrLower(Trim(args[2]))
    if (target == "all") {
        switch cmd {
            case "kill":
                OnKillAllMacro()
                return RmtCmdOk()
            case "pause":
                SetPauseState(true)
                return RmtCmdOk()
            case "resume":
                SetPauseState(false)
                return RmtCmdOk()
            default:
                return RmtCmdFail("用法: rmt macro " cmd " <g-m-n>")
        }
    }
    RmtParseGMN(args[2], &g, &m, &n)
    if (g < 1 || m < 1 || n < 1)
        return RmtCmdFail("位置格式应为 g-m-n，例如 1-1-2")
    if (!RmtTableItemByGMN(g, m, n, &tableItem, &index))
        return RmtCmdFail("分组、模块或宏不存在: " args[2])
    n := index
    item := tableItem.Items[n]
    switch cmd {
        case "status":
            return RmtCmdOk(RmtCmdItemStatus(item))
        case "run":
            if (ParseBoolInt(item.Forbid) || GetItemFoldForbidState(tableItem, n))
                return RmtCmdFail("该宏已禁用")
            TriggerMacroHandler(tableItem, n, "命令行")
        case "kill":
            MyStopMacro(tableItem, n)
        case "pause":
            SetItemPauseState(tableItem, n, 1)
        case "resume":
            SetItemPauseState(tableItem, n, 0)
        case "enable":
            item.Forbid := 0
        case "disable":
            item.Forbid := 1
    }
    return RmtCmdOk()
}

RmtCmdNormalizeVarType(text) {
    switch StrLower(Trim(text)) {
        case "str", "int", "float", "arr":
            return StrLower(Trim(text))
        default:
            return ""
    }
}

RmtCmdParseVarTypeOption(args, startIdx, &varType, &valueArgs, &errMsg) {
    varType := ""
    valueArgs := []
    errMsg := ""
    i := startIdx
    stopOpts := false
    while (i <= args.Length) {
        tok := Trim(args[i])
        if (!stopOpts && tok = "--") {
            stopOpts := true
            i += 1
            continue
        }
        if (!stopOpts && RegExMatch(tok, "i)^--type=(.*)$", &eq)) {
            if (eq[1] == "") {
                errMsg := "缺少类型参数，可选: str / int / float / arr"
                return false
            }
            varType := RmtCmdNormalizeVarType(eq[1])
            if (varType == "") {
                errMsg := "未知类型: " eq[1] "，可选: str / int / float / arr"
                return false
            }
            i += 1
            continue
        }
        valueArgs.Push(args[i])
        i += 1
    }
    return true
}

RmtCmdSetVar(args) {
    if (args.Length < 3)
        return RmtCmdFail("用法: rmt var set <var_name> <value> [--type=str|int|float|arr]")
    key := Trim(args[2])
    if (key == "")
        return RmtCmdFail("变量名不能为空")
    if ((error := CustomVariableNameError(key)) != "")
        return RmtCmdFail(GetLang(error))
    if (!RmtCmdParseVarTypeOption(args, 3, &varType, &valueArgs, &errMsg))
        return RmtCmdFail(errMsg)
    if (valueArgs.Length < 1)
        return RmtCmdFail("用法: rmt --set key value [--type str|int|float|arr]")
    raw := RmtCmdTail(valueArgs, 1)
    trimmed := Trim(raw)
    if (varType == "arr") {
        try arr := RmtCmdParseArray(trimmed)
        catch
            return RmtCmdFail("数组格式错误，应为 [1,2,3]")
        SetGlobalArray(key, arr)
        return RmtCmdOk()
    }
    if (varType == "int") {
        if (!RegExMatch(trimmed, "^[+-]?\d+$"))
            return RmtCmdFail("整数格式错误: " trimmed)
        SetGlobalVariable([key], [Integer(trimmed)], false)
        return RmtCmdOk()
    }
    if (varType == "float") {
        if (!RegExMatch(trimmed, "^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$"))
            return RmtCmdFail("浮点数格式错误: " trimmed)
        SetGlobalVariable([key], [Float(trimmed)], false)
        return RmtCmdOk()
    }
    if (varType == "str") {
        SetGlobalVariable([key], [raw], false)
        return RmtCmdOk()
    }
    if (StrLen(trimmed) >= 2) {
        if (SubStr(trimmed, 1, 1) = "[" && SubStr(trimmed, -1) = "]" && FindMatchingArrayBracket(trimmed, 0) == StrLen(trimmed)) {
            try arr := RmtCmdParseArray(trimmed)
            catch
                return RmtCmdFail("数组格式错误，应为 [1,2,3]")
            SetGlobalArray(key, arr)
            return RmtCmdOk()
        }
    }
    value := raw
    if (RegExMatch(trimmed, "^[+-]?\d+$"))
        value := Integer(trimmed)
    else if (RegExMatch(trimmed, "^[+-]?(\d+\.\d*|\.\d+)([eE][+-]?\d+)?$") || RegExMatch(trimmed, "^[+-]?\d+[eE][+-]?\d+$"))
        value := Float(trimmed)
    SetGlobalVariable([key], [value], false)
    return RmtCmdOk()
}

RmtCmdGetVar(args) {
    global MySoftData
    if (args.Length != 2 || Trim(args[2]) == "")
        return RmtCmdFail("用法: rmt var get <var_name>")
    key := Trim(args[2])
    if (!IsObject(MySoftData))
        return RmtCmdFail("变量不存在: " key)
    if (MySoftData.VariableMap.Has(key))
        return RmtCmdOk(RmtCmdSafeStr(MySoftData.VariableMap[key]))
    if (MySoftData.ArrayMap.Has(key))
        return RmtCmdOk(RmtCmdFormatArray(MySoftData.ArrayMap[key]))
    return RmtCmdFail("变量不存在: " key)
}

RmtCmdUnsetVar(args) {
    global MySoftData
    if (args.Length != 2 || Trim(args[2]) == "")
        return RmtCmdFail("用法: rmt var unset <var_name>")
    key := Trim(args[2])
    if (!IsObject(MySoftData))
        return RmtCmdFail("变量不存在: " key)
    deleted := false
    if (MySoftData.VariableMap.Has(key)) {
        DelGlobalVariable([key])
        deleted := true
    }
    if (MySoftData.ArrayMap.Has(key)) {
        DeleteGlobalArray(key)
        deleted := true
    }
    if (!deleted)
        return RmtCmdFail("变量不存在: " key)
    return RmtCmdOk()
}

RmtCmdListVars(args := "") {
    global MySoftData
    varType := ""
    if (args is Array && args.Length >= 2) {
        i := 2
        while (i <= args.Length) {
            tok := Trim(args[i])
            if (RegExMatch(tok, "i)^--type=(.+)$", &m)) {
                varType := RmtCmdNormalizeVarType(m[1])
                if (varType == "")
                    return RmtCmdFail("不支持的变量类型: " m[1] "，可选: str / int / float / arr")
            } else {
                return RmtCmdFail("用法: rmt var list [--type=str|int|float|arr]")
            }
            i += 1
        }
    }
    if (!IsObject(MySoftData))
        return RmtCmdOk("")
    lines := []
    if (varType == "" || varType != "arr") {
        for k, v in MySoftData.VariableMap {
            if (varType == "str" && (v is Integer || v is Float))
                continue
            if (varType == "int" && !(v is Integer))
                continue
            if (varType == "float" && !(v is Float))
                continue
            lines.Push(String(k) " = " RmtCmdSafeStr(v))
        }
    }
    if (varType == "" || varType == "arr") {
        for k, v in MySoftData.ArrayMap
            lines.Push(String(k) " = " RmtCmdFormatArray(v))
    }
    text := ""
    for i, line in lines {
        if (i > 1)
            text .= "`n"
        text .= line
    }
    return RmtCmdOk(text)
}

; 外层方括号只表示「这是数组」。内部格式沿用软件自己的数组文本。
RmtCmdParseArray(text) {
    text := Trim(text)
    if (StrLen(text) >= 2) {
        if (SubStr(text, 1, 1) = "[" && SubStr(text, -1) = "]" && FindMatchingArrayBracket(text, 0) == StrLen(text))
            text := SubStr(text, 2, StrLen(text) - 2)
    }
    arr := ParseArrayText(text)
    RmtCmdTrimArray(arr)
    return arr
}

RmtCmdTrimArray(arr) {
    if !(arr is Array)
        return
    loop arr.Length {
        value := arr[A_Index]
        if (value is Array) {
            RmtCmdTrimArray(value)
        } else {
            s := Trim(String(value))
            if (RegExMatch(s, "^[+-]?\d+$"))
                arr[A_Index] := Integer(s)
            else if (RegExMatch(s, "^[+-]?(\d+\.\d*|\.\d+)([eE][+-]?\d+)?$") || RegExMatch(s, "^[+-]?\d+[eE][+-]?\d+$"))
                arr[A_Index] := Float(s)
            else
                arr[A_Index] := s
        }
    }
}

RmtCmdFormatArray(arr) {
    if !(arr is Array)
        return "[]"
    return "[" FormatArrayText(arr) "]"
}

RmtCmdPadCol(text, width := 27) {
    col := 0
    Loop Parse, text
        col += (Ord(A_LoopField) > 0x7F) ? 2 : 1
    pad := width - col
    if (pad < 1)
        pad := 1
    spaces := ""
    Loop pad
        spaces .= " "
    return text . spaces
}

RmtCmdHelpText() {
    return GetLang("用法: rmt [全局选项] [命令] [参数] [命令选项]") "`n"
        . "`n"
        . GetLang("全局选项:") "`n"
        . "  --help                     " GetLang("显示帮助信息。") "`n"
        . "  --version                  " GetLang("显示版本信息。") "`n"
        . "  --min                      " GetLang("隐藏 RMT 主窗口至系统托盘。") "`n"
        . "  --show                     " GetLang("显示 RMT 主窗口。") "`n"
        . "  --admin                    " GetLang("以管理员身份运行 RMT。") "`n"
        . "`n"
        . GetLang("命令:") "`n"
        . "  " RmtCmdPadCol("macro <" GetLang("子命令") ">") GetLang("宏管理。") "`n"
        . "  " RmtCmdPadCol("var <" GetLang("子命令") ">") GetLang("全局变量管理。") "`n"
        . "  " RmtCmdPadCol("exit") GetLang("退出 RMT。") "`n"
        . "`n"
        . GetLang("更多信息:") "`n"
        . "  rmt macro --help           " GetLang("查看宏管理帮助。") "`n"
        . "  rmt var --help             " GetLang("查看全局变量帮助。") "`n"
        . "`n"
        . GetLang("退出码:") "`n"
        . "  0                          " GetLang("执行成功。") "`n"
        . "  1                          " GetLang("执行失败。") "`n"
        . "  2                          " GetLang("执行超时。")
}

RmtCmdMacroHelpText() {
    return GetLang("用法: rmt macro <子命令> [参数]") "`n"
        . "`n"
        . GetLang("子命令:") "`n"
        . "  run <g-m-n>                " GetLang("启动指定宏。") "`n"
        . "  kill <g-m-n|all>           " GetLang("终止指定宏或全部宏。") "`n"
        . "  pause <g-m-n|all>          " GetLang("暂停指定宏或全部宏。") "`n"
        . "  resume <g-m-n|all>         " GetLang("恢复指定宏或全部宏。") "`n"
        . "  enable <g-m-n>             " GetLang("启用指定宏。") "`n"
        . "  disable <g-m-n>            " GetLang("禁用指定宏。") "`n"
        . "  status <g-m-n>             " GetLang("查询指定宏的状态：") "`n"
        . "                               0 = " GetLang("闲置（包含已禁用）") "`n"
        . "                               1 = " GetLang("运行中") "`n"
        . "                               2 = " GetLang("已暂停")
}

RmtCmdVarHelpText() {
    return GetLang("用法: rmt var <子命令> [参数]") "`n"
        . "`n"
        . GetLang("子命令:") "`n"
        . "  set <name> <value> [--type=str|int|float|arr]`n"
        . "                             " GetLang("设置全局变量；不存在时自动新增。") "`n"
        . "                             " GetLang("未指定 --type 时，自动推断变量类型。") "`n"
        . "  get <name>                 " GetLang("获取全局变量。") "`n"
        . "  unset <name>               " GetLang("删除全局变量。") "`n"
        . "  list [--type=str|int|float|arr]`n"
        . "                             " GetLang("列出所有全局变量，可按类型过滤。")
}

; ---------- 标准输出 ----------

RmtCmdEmit(text, code := 0) {
    RmtCmdWriteOut(text)
    RmtCmdWaitOwnConsole()
    ExitApp(code)
}

RmtCmdWriteOut(text) {
    global RMT_CmdOwnConsole
    if (text == "")
        return
    text := StrReplace(text, "`r`n", "`n")
    text := StrReplace(text, "`n", "`r`n")
    if (SubStr(text, -1) != "`n")
        text .= "`r`n"
    if (RmtCmdWriteStd(text))
        return
    if (DllCall("kernel32\AttachConsole", "UInt", 0xFFFFFFFF) && RmtCmdWriteConsole(text))
        return
    if (DllCall("kernel32\AllocConsole")) {
        RMT_CmdOwnConsole := true
        RmtCmdWriteConsole(text)
    }
}

RmtCmdWriteStd(text) {
    h := DllCall("kernel32\GetStdHandle", "Int", -11, "Ptr")
    if (!h || h = -1)
        return false
    kind := DllCall("kernel32\GetFileType", "Ptr", h, "UInt") & 0xFFFF
    if (kind = 2)
        return RmtCmdWriteConsoleHandle(h, text)
    if (kind = 1 || kind = 3)
        return RmtCmdWriteFileUtf8(h, text)
    return false
}

RmtCmdWriteConsole(text) {
    h := DllCall("kernel32\CreateFileW", "WStr", "CONOUT$", "UInt", 0x40000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    if (!h || h = -1)
        return false
    ok := RmtCmdWriteConsoleHandle(h, text)
    DllCall("kernel32\CloseHandle", "Ptr", h)
    return ok
}

RmtCmdWriteConsoleHandle(h, text) {
    written := 0
    return DllCall("kernel32\WriteConsoleW", "Ptr", h, "WStr", text, "UInt", StrLen(text), "UInt*", &written, "Ptr", 0)
}

RmtCmdWriteFileUtf8(h, text) {
    n := StrPut(text, "UTF-8")
    if (n <= 1)
        return true
    buf := Buffer(n, 0)
    StrPut(text, buf, "UTF-8")
    written := 0
    return DllCall("kernel32\WriteFile", "Ptr", h, "Ptr", buf, "UInt", n - 1, "UInt*", &written, "Ptr", 0)
}

RmtCmdWaitOwnConsole() {
    global RMT_CmdOwnConsole
    if (!RMT_CmdOwnConsole)
        return
    RmtCmdWriteConsole("按任意键关闭...`r`n")
    hIn := DllCall("kernel32\CreateFileW", "WStr", "CONIN$", "UInt", 0x80000000, "UInt", 3, "Ptr", 0, "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
    if (!hIn || hIn = -1)
        return
    buf := Buffer(8, 0)
    read := 0
    DllCall("kernel32\ReadConsoleW", "Ptr", hIn, "Ptr", buf, "UInt", 1, "UInt*", &read, "Ptr", 0)
    DllCall("kernel32\CloseHandle", "Ptr", hIn)
}

; ---------- 环境变量 rmt 与 rmt 命令 ----------

RmtRegisterCliCommand() {
    try {
        changed := false
        if (A_IsCompiled) {
            target := RmtPaths.ScriptFile
            exeDir := RmtPaths.ScriptDir
            if (RmtSetEnvString("HKCU\Environment", "rmt", target))
                changed := true
            if (exeDir != "" && RmtAppendEnvPath("HKCU\Environment", exeDir))
                changed := true
        } else {
            cacheDir := RmtPaths.Join(RmtPaths.Script(), "Cache")
            userCmd := RmtCmdInstallLauncher(cacheDir)
            if (RmtSetEnvString("HKCU\Environment", "rmt", userCmd))
                changed := true
            if (RmtAppendEnvPath("HKCU\Environment", cacheDir))
                changed := true
        }
        if (changed)
            RmtBroadcastEnvChange()
    } catch as e {
        try RMTLogDiag("RMT指令", "环境变量同步失败: " e.Message)
    }
}

RmtUnregisterCliCommand() {
    try {
        changed := false
        if (RmtDeleteEnvValue("HKCU\Environment", "rmt"))
            changed := true
        exeDir := RmtPaths.ScriptDir
        if (exeDir != "" && RmtRemoveEnvPath("HKCU\Environment", exeDir))
            changed := true
        cacheDir := RmtPaths.Join(RmtPaths.Script(), "Cache")
        if (RmtRemoveEnvPath("HKCU\Environment", cacheDir))
            changed := true
        try FileDelete(RmtPaths.Join(cacheDir, "rmt.cmd"))
        if (changed)
            RmtBroadcastEnvChange()
    } catch as e {
        try RMTLogDiag("RMT指令", "环境变量清理失败: " e.Message)
    }
}

RmtProcessIsElevated() {
    hToken := 0
    if !DllCall("advapi32\OpenProcessToken", "Ptr", DllCall("kernel32\GetCurrentProcess", "Ptr"), "UInt", 0x0008, "Ptr*", &hToken)
        return false
    elev := 0
    retLen := 0
    ok := DllCall("advapi32\GetTokenInformation", "Ptr", hToken, "Int", 20, "UInt*", &elev, "UInt", 4, "UInt*", &retLen)
    DllCall("kernel32\CloseHandle", "Ptr", hToken)
    return ok && (elev != 0)
}

RmtCmdInstallLauncher(dir) {
    if (!DirExist(dir))
        DirCreate(dir)
    path := RmtPaths.Join(dir, "rmt.cmd")
    text := RmtCmdLauncherText()
    old := ""
    if (FileExist(path)) {
        ; UTF-8-RAW 读回不剥 BOM：旧版写入带 BOM 时这里能检出差异并重写修复。
        try old := FileRead(path, "UTF-8-RAW")
    }
    if (old != text) {
        try FileDelete(path)
        ; cmd.exe 按 ANSI 解析批处理，开头不能有 BOM，否则 @echo off 失效、全脚本回显。
        FileAppend(text, path, "UTF-8-RAW")
    }
    return path
}

RmtCmdLauncherText() {
    ; 批处理会等待 GUI 程序退出。由程序直接输出：控制台用 WriteConsoleW，
    ; 重定向用 UTF-8；不切换代码页，避免终端清屏或丢失滚动历史。
    tail := "set `"RMT_EC=%ERRORLEVEL%`"`r`n"
        . "exit /b %RMT_EC%`r`n"
    if (A_IsCompiled) {
        exe := RmtPaths.ScriptFile
        return "@echo off`r`nsetlocal EnableExtensions`r`n"
            . "set `"RMT_EXE=" . exe . "`"`r`n"
            . "`"%RMT_EXE%`" %*`r`n"
            . tail
    }
    return "@echo off`r`nsetlocal EnableExtensions`r`n"
        . "set `"RMT_HOST=" . RmtPaths.Interpreter . "`"`r`n"
        . "set `"RMT_SCRIPT=" . RmtPaths.ScriptFile . "`"`r`n"
        . "`"%RMT_HOST%`" `"%RMT_SCRIPT%`" %*`r`n"
        . tail
}

RmtCmdPathAdd(pathValue, dir) {
    dir := RTrim(dir, "\/")
    if (dir == "")
        return pathValue
    parts := StrSplit(pathValue, ";")
    for part in parts {
        raw := RTrim(Trim(part), "\/")
        if (raw == "")
            continue
        expanded := RTrim(RmtExpandEnv(raw), "\/")
        if (StrLower(raw) = StrLower(dir) || StrLower(expanded) = StrLower(dir))
            return pathValue
    }
    pathValue := RTrim(pathValue, "; ")
    if (pathValue == "")
        return dir
    return pathValue ";" dir
}

RmtExpandEnv(text) {
    need := DllCall("kernel32\ExpandEnvironmentStringsW", "WStr", text, "Ptr", 0, "UInt", 0)
    if (need <= 1)
        return text
    buf := Buffer(need * 2, 0)
    DllCall("kernel32\ExpandEnvironmentStringsW", "WStr", text, "Ptr", buf, "UInt", need)
    return StrGet(buf, "UTF-16")
}

RmtCmdPathRemove(pathValue, dir) {
    dir := RTrim(dir, "\/")
    if (dir == "")
        return pathValue
    out := ""
    parts := StrSplit(pathValue, ";")
    for part in parts {
        raw := RTrim(Trim(part), "\/")
        if (raw == "")
            continue
        expanded := RTrim(RmtExpandEnv(raw), "\/")
        if (StrLower(raw) = StrLower(dir) || StrLower(expanded) = StrLower(dir))
            continue
        out .= (out == "" ? "" : ";") Trim(part)
    }
    return out
}

RmtRemoveEnvPath(key, dir) {
    dir := RTrim(dir, "\/")
    if (dir == "")
        return false
    value := ""
    type := 1
    if (!RmtRegReadValue(key, "Path", &value, &type))
        return false
    if (type != 1 && type != 2)
        type := 1
    next := RmtCmdPathRemove(value, dir)
    if (next = value)
        return false
    return RmtRegWriteString(key, "Path", next, type)
}

RmtDeleteEnvValue(key, name) {
    hKey := 0
    if (!RmtRegOpenKey(key, &hKey, 0x0002))
        return false
    err := DllCall("advapi32\RegDeleteValueW", "Ptr", hKey, "WStr", name)
    DllCall("advapi32\RegCloseKey", "Ptr", hKey)
    return err = 0
}

RmtAppendEnvPath(key, dir) {
    dir := RTrim(dir, "\/")
    if (dir == "")
        return false
    value := ""
    type := 1
    if (!RmtRegReadValue(key, "Path", &value, &type)) {
        value := ""
        type := 2
    }
    if (type != 1 && type != 2)
        type := 1
    next := RmtCmdPathAdd(value, dir)
    if (next = value)
        return false
    return RmtRegWriteString(key, "Path", next, type)
}

RmtSetEnvString(key, name, value) {
    old := ""
    type := 1
    if (RmtRegReadValue(key, name, &old, &type) && old = value)
        return false
    return RmtRegWriteString(key, name, value, 1)
}

RmtRegOpenKey(path, &hKey, access) {
    hKey := 0
    hive := 0x80000001
    sub := path
    if (SubStr(path, 1, 5) = "HKLM\") {
        hive := 0x80000002
        sub := SubStr(path, 6)
    } else if (SubStr(path, 1, 5) = "HKCU\") {
        hive := 0x80000001
        sub := SubStr(path, 6)
    }
    err := DllCall("advapi32\RegOpenKeyExW", "Ptr", hive, "WStr", sub, "UInt", 0, "UInt", access, "Ptr*", &hKey)
    return err = 0 && hKey
}

RmtRegReadValue(path, name, &value, &type) {
    value := ""
    type := 0
    if (!RmtRegOpenKey(path, &hKey, 0x20019))
        return false
    size := 0
    typ := 0
    DllCall("advapi32\RegQueryValueExW", "Ptr", hKey, "WStr", name, "Ptr", 0, "UInt*", &typ, "Ptr", 0, "UInt*", &size)
    if (size <= 0) {
        DllCall("advapi32\RegCloseKey", "Ptr", hKey)
        return false
    }
    buf := Buffer(size + 4, 0)
    err := DllCall("advapi32\RegQueryValueExW", "Ptr", hKey, "WStr", name, "Ptr", 0, "UInt*", &typ, "Ptr", buf, "UInt*", &size)
    DllCall("advapi32\RegCloseKey", "Ptr", hKey)
    if (err != 0)
        return false
    type := typ
    if (typ = 1 || typ = 2)
        value := StrGet(buf, "UTF-16")
    return true
}

RmtRegWriteString(path, name, value, type) {
    if (!RmtRegOpenKey(path, &hKey, 0x0002))
        return false
    cb := (StrLen(value) + 1) * 2
    err := DllCall("advapi32\RegSetValueExW", "Ptr", hKey, "WStr", name, "UInt", 0, "UInt", type, "WStr", value, "UInt", cb)
    DllCall("advapi32\RegCloseKey", "Ptr", hKey)
    return err = 0
}

RmtRegDeleteValue(path, name) {
    if (!RmtRegOpenKey(path, &hKey, 0x0002))
        return false
    err := DllCall("advapi32\RegDeleteValueW", "Ptr", hKey, "WStr", name)
    DllCall("advapi32\RegCloseKey", "Ptr", hKey)
    return err = 0
}

RmtBroadcastEnvChange() {
    r := 0
    DllCall("user32\SendMessageTimeoutW", "Ptr", 0xFFFF, "UInt", 0x001A, "Ptr", 0, "Ptr", StrPtr("Environment"), "UInt", 0x0002, "UInt", 5000, "Ptr*", &r)
}
