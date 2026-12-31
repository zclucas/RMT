; =====================================================================
; RMT 统一日志
;
; 软件内所有运行时日志只有一条写入路径：RMTLog(级别, 通道, 来源, 消息)。
; 任何模块都不再自己写独立的日志文件（编译日志、打包日志除外）。
;
; 通道（每个通道一个文件，直接放在日志目录下，不建子目录、不按日期命名）：
;   system   软件与界面    Log\system.log   ← 启动、热键、主窗、编辑器、弹窗
;   macro    宏执行        Log\macro.log    ← 宏流水、网络触发、宏监视器输出
;   config   配置读写      Log\config.log
;   plugin   插件与引擎    Log\plugin.log
;   diag     运行诊断      Log\diag.log
;
; 行格式统一：[来源] [pid] [时间戳] [级别] 消息
;   来源：Master / Worker#N / Engine / DLL / Plugin / 宏 / 界面 …
;   pid：进程标识（同一进程所有日志同 pid，可关联成一组运行）
;   级别：[debug]/[info]/[warn]/[error]
;
; 大小与保留：每个文件超过 1 MB 时滚动一次——当前文件改名为 xxx.1.log，
; 上一份历史直接覆盖，然后新建空文件继续写。单文件不会超限，总量约 2 MB/通道。
;
; 通道级别：关闭 / 调试 / 信息 / 警告 / 错误，按「该级别及以上」写入。
; 特性：
;   - 内存缓冲 + SetTimer 异步刷新（不阻塞按键/消息处理）
;   - Worker 与主进程共用本文件，都写软件目录下的日志目录
; 使用：
;   RMTLog(RMT_LV_INFO, "system", "Master", "配置加载完成")
;   RMTLogSysError("Worker#2", "宏执行异常: ...")
;   RMTLogBusiness("宏:(连招)", "tab1 item3 指令: 按键_a")
;   RMTLogUi("主窗", "建窗失败: ...", RMT_LV_ERROR)
;   RMTLogDiag("抓图", "保存失败: ...", RMT_LV_WARN)
; =====================================================================

; ---------------- 级别常量 ----------------
global RMT_LV_DEBUG := "debug"
global RMT_LV_INFO  := "info"
global RMT_LV_WARN  := "warn"
global RMT_LV_ERROR := "error"

; ---------------- 通道定义 ----------------
; 只分两类：system（软件自身）与 macro（宏执行）。其余内容不是独立通道，
; 差异体现在级别上——插件、配置、诊断的事件按严重程度记为 info/warn/error 即可。
;
; key：代码里用的通道名；file：日志目录下的文件名（不含扩展名）；
; label：界面显示名；def：默认写入级别集合（空 = 默认关）。
RMTLogChannelDefs() {
    return [
        {key: "system", file: "system", label: "软件", def: "warn,error"},
        {key: "macro",  file: "macro",  label: "宏执行", def: "info,warn,error"}
    ]
}

RMTLogChannelDef(key) {
    for def in RMTLogChannelDefs() {
        if (def.key == key)
            return def
    }
    return ""
}

; 通道名兜底：未知通道归入软件与界面，保证任何调用都不会写出游离文件。
RMTLogChannelNormalize(key) {
    key := StrLower(Trim(String(key)))
    return RMTLogChannelDef(key) == "" ? "system" : key
}

; ---------------- 通道级别 ----------------
; 各通道当前写入级别（逗号分隔的级别集合）。
global RMTLogChannelLevels := Map()

; 系统日志写入级别（system 通道）。
global RMTLogSysMinLevel := "warn,error"

; 宏执行通道开关（macro 通道）：默认开启（info 级），可在设置里单独关掉。
global RMTLogBusinessEnabled := true

; 通道级别的持久化串：channel=levels，用 ; 分隔。
RMTLogChannelConfigString() {
    out := ""
    for def in RMTLogChannelDefs()
        out .= (out == "" ? "" : ";") def.key "=" RMTLogChannelSelected(def.key)
    return out
}

; 读取持久化串（未出现的通道保持当前值）。
; 从 "system=warn,error;macro=info,warn,error" 这样的串恢复通道级别。
; 空值表示「关闭」，未知通道忽略。
RMTLogApplyChannelConfig(str) {
    global RMTLogChannelLevels, RMTLogSysMinLevel, RMTLogBusinessEnabled
    s := Trim(String(str))
    if (s == "")
        return
    for part in StrSplit(s, ";") {
        kv := StrSplit(part, "=")
        if (kv.Length < 1)
            continue
        key := StrLower(Trim(kv[1]))
        val := kv.Length >= 2 ? Trim(kv[2]) : ""
        if (RMTLogChannelDef(key) == "")
            continue
        if (key == "system")
            RMTLogSysMinLevel := val
        else {
            RMTLogChannelLevels[key] := val
            if (key == "macro")
                RMTLogBusinessEnabled := val != ""
        }
    }
}

; 通道当前生效的级别集合。表里没有时回退到通道定义里的默认档。
RMTLogChannelSelected(key) {
    global RMTLogChannelLevels, RMTLogSysMinLevel
    key := RMTLogChannelNormalize(key)
    if (key == "system")
        return RMTLogSysMinLevel
    if (RMTLogChannelLevels.Has(key))
        return RMTLogChannelLevels[key]
    return RMTLogChannelDef(key).def
}

; 级别按钮组，从左到右由宽到严：
;   调试 信息 警告 错误 关闭
; 点中某一档 = 该档及以上都记录，所以「点亮」是从最左延伸到点中的那一档；
; 关闭放最右，点它时光亮区为空，语义和观感一致。
RMTLogLevelChoices() {
    return ["调试", "信息", "警告", "错误", "关闭"]
}

RMTLogChoiceLevels(index) {
    switch Integer(index) {
        case 0: return "debug,info,warn,error"
        case 1: return "info,warn,error"
        case 2: return "warn,error"
        case 3: return "error"
        default: return ""
    }
}

RMTLogLevelsChoice(levels) {
    switch levels {
        case "debug,info,warn,error": return 0
        case "info,warn,error": return 1
        case "warn,error": return 2
        case "error": return 3
        default: return 4
    }
}

; 设置页单通道下拉的写入口。
RMTLogSetChannelChoice(key, index) {
    RMTLogSetChannelLevels(key, RMTLogChoiceLevels(index))
}

; 直接按级别集合写入通道。空串表示「关闭」。
RMTLogSetChannelLevels(key, levels) {
    global RMTLogChannelLevels, RMTLogBusinessEnabled, RMTLogSysMinLevel
    key := RMTLogChannelNormalize(key)
    if (key == "system")
        RMTLogSysMinLevel := levels
    else {
        RMTLogChannelLevels[key] := levels
        if (key == "macro")
            RMTLogBusinessEnabled := levels != ""
    }
}

; ---------------- 内部状态 ----------------
global _rmtLogBuffers := Map()      ; 文件路径 → 待落盘文本
global _rmtLogTimerOn := false
global _rmtLogNotifyCb := 0
global _rmtLogPublishedDir := ""

; 日志刷新周期（毫秒）：内存缓冲攒够此间隔落盘一次。
global RMTLogFlushInterval := 1000

; 写入即通知：日志中心注册回调，日志写入后异步触发。
RMTLogSetNotify(cb) {
    global _rmtLogNotifyCb
    _rmtLogNotifyCb := cb
}
RMTLogClearNotify(cb) {
    global _rmtLogNotifyCb
    if (_rmtLogNotifyCb == cb)
        _rmtLogNotifyCb := 0
}
_rmtLogNotify() {
    global _rmtLogNotifyCb
    if (_rmtLogNotifyCb)
        SetTimer(_rmtLogNotifyCb, -1)   ; 异步触发，不阻塞写入路径
}

; 构建产物目录：编译日志（csc / Ahk2Exe 输出、打包记录）不属于日志中心，统一放 Cache\Build。
RMTLogBuildDir() {
    dir := RmtPaths.Cache("Build")
    try if (!DirExist(dir))
        DirCreate(dir)
    return dir
}

;; ---------------- 路径 ----------------
;; 日志目录：软件所在目录\Log（可在设置里改成别的目录）。
;; 目录里只放日志文件，不建子目录、不按日期命名。
RMTLogDir() {
    global _rmtLogPublishedDir
    ; 启动早期先写默认目录，等配置就绪后再向子进程发布日志路径。
    if (!IsSet(MainSoftData))
        return RMTLogResolveDir("")
    dir := RMTLogResolveDir(MainSoftData.HasProp("LogDir") ? MainSoftData.LogDir : "")
    ; 启动诊断可能早于 LogDir 配置读取，路径变化后重新发布给引擎。
    if (_rmtLogPublishedDir != dir) {
        try {
            EnvSet("RMT_LOG_DIR", dir)
            _rmtLogPublishedDir := dir
        }
    }
    return dir
}

; 用户配置的目录（空 = 软件目录\Log，相对路径跟着软件走）。
RMTLogResolveDir(stored) {
    if (stored == "")
        return RmtPaths.App("Log")
    return RmtPaths.Resolve(RmtPaths.App(), stored)
}

; 通道文件：<日志目录>\<通道>.log
RMTLogChannelPath(key) {
    def := RMTLogChannelDef(RMTLogChannelNormalize(key))
    return RmtPaths.Join(RMTLogDir(), def.file ".log")
}

; 单个日志文件上限与保留的历史份数（超出即滚动）。
; 10 MB 是桌面软件的常见取值（log4net / NLog 的 RollingFileAppender 默认就是 10 MB），
; 1 MB 对「宏执行」这种逐条流水太紧，出问题时往往还没轮到用户反馈就已经滚掉了。
; 两份合计 20 MB/通道，两个通道 40 MB，对普通用户可接受。
global RMTLogMaxBytes := 10 * 1024 * 1024
global RMTLogKeepFiles := 1

CMDLogNorm(p) => RmtPaths.Directory(Trim(String(p)))

CMDLogIsUnder(path, root) {
    p := StrLower(CMDLogNorm(path))
    r := StrLower(CMDLogNorm(root))
    if (p == "" || r == "")
        return false
    return RmtPaths.Contains(r, p)
}

CMDLogDirPrefix() {
    return GetLang("软件所在目录")
}

; 用户在输入框里看到的文字 → 配置里保存的值（空 = 默认日志目录）
CMDLogStoreFromUserText(text) {
    t := CMDLogNorm(text)
    prefix := CMDLogDirPrefix()
    if (t == "" || t == prefix || t == prefix "\Log" || t == "软件所在目录" || t == "软件所在目录\Log" || t == ".\Log" || StrLower(t) == "log")
        return ""
    lowT := StrLower(t)
    lowP := StrLower(prefix)
    if (lowP != "" && InStr(lowT, lowP "\") == 1)
        t := SubStr(t, StrLen(prefix) + 2)
    else if (InStr(lowT, "软件所在目录\") == 1)
        t := SubStr(t, StrLen("软件所在目录") + 2)
    return CMDLogCalibrateStored(t)
}

CMDLogPathDisplay(stored) {
    s := CMDLogCalibrateStored(stored)
    if (s == "")
        return CMDLogDirPrefix() "\Log"
    if (RmtPaths.IsAbsolute(s))
        return s
    return CMDLogDirPrefix() "\" s
}

; 目录配置校正：旧版存过「目录\CMDLog.txt」或日期文件，统一收成目录。
CMDLogCalibrateStored(stored) {
    s := CMDLogNorm(stored)
    if (s == "" || s == "." || s == ".\Log" || StrLower(s) == "log")
        return ""
    if (StrLen(s) > 11 && SubStr(StrLower(s), -10) == "cmdlog.txt" && SubStr(s, -11, 1) == "\")
        s := Rtrim(SubStr(s, 1, StrLen(s) - 11), "\")
    if (s == "" || StrLower(s) == "log")
        return ""

    app := RmtPaths.App()
    full := RmtPaths.Resolve(app, s)
    full := CMDLogNorm(full)
    if (CMDLogIsUnder(full, app)) {
        rel := SubStr(full, StrLen(CMDLogNorm(app)) + 2)
        if (rel == "" || StrLower(rel) == "log")
            return ""
        return rel
    }

    ; 共享目录可能暂时离线，不能据此推断它是旧安装目录。
    if (RmtPaths.IsUnc(full))
        return full
    moved := CMDLogMovedInstallRel(full)
    if (moved != "")
        return (StrLower(moved) == "log") ? "" : moved
    return RmtPaths.IsAbsolute(s) ? full : s
}

; 旧安装目录下的 Log（文件夹已挪走，或旁边还留着一份旧的 RMT）→ 相对当前软件目录的尾巴
CMDLogMovedInstallRel(abs) {
    low := StrLower(CMDLogNorm(abs))
    app := StrLower(RmtPaths.App())
    pos := 1
    while (pos := InStr(low, "\log", , pos)) {
        root := SubStr(abs, 1, pos - 1)
        rest := SubStr(abs, pos + 1)
        restLow := StrLower(rest)
        pos += 4
        if (restLow != "log" && InStr(restLow, "log\") != 1)
            continue
        rootNorm := StrLower(CMDLogNorm(root))
        if (rootNorm == "" || rootNorm == app || CMDLogIsUnder(root, RmtPaths.App()) || CMDLogIsUnder(RmtPaths.App(), root))
            continue
        if (DirExist(root) && !DirExist(RmtPaths.Join(root, "Setting")) && !FileExist(RmtPaths.Join(root, "RMT.exe")) && !FileExist(RmtPaths.Join(root, "RMT.ahk")))
            continue
        return rest
    }
    return ""
}

; 日志头：[来源] [pid] [时间戳] [级别] 消息
RMTLogHeaderPattern() {
    return "^\[.*?\] \[\d+\] \[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\] \[(debug|info|warn|error)\](?: |$)"
}

; 进程 PID（缓存，AHK v2 无 A_PID 内置；用于日志线程标识——同一进程所有日志同 pid）
global _rmtLogPid := 0
RMTLogPid() {
    global _rmtLogPid
    if (!_rmtLogPid)
        _rmtLogPid := DllCall("GetCurrentProcessId")
    return _rmtLogPid
}

; ---------------- 级别工具 ----------------
; 级别排序：用于「显示该级别及以上」的筛选
RMTLogLevelRank(level) {
    switch StrLower(String(level)) {
        case "debug": return 0
        case "info": return 1
        case "warn": return 2
        case "error": return 3
        default: return 1
    }
}

RMTLogLevelEnabled(level, selected) {
    return level != "" && InStr("," selected ",", "," level ",")
}

; ---------------- 主入口：统一日志 ----------------
; 所有通道的唯一写入口：级别 + 通道 + 来源 + 消息。
; 返回 false 表示该通道的当前级别不写这一条。
RMTLog(level, channel, source, msg, explicitInfo := false) {
    global _rmtLogBuffers, _rmtLogTimerOn, RMTLogFlushInterval

    ch := RMTLogChannelNormalize(channel)
    selected := RMTLogChannelSelected(ch)
    ; 用户单独启用的信息记录不受默认警告阈值影响，仍遵守通道关闭设置。
    optedIn := explicitInfo && ch == "system" && level == RMT_LV_INFO && selected != ""
    if (!optedIn && !RMTLogLevelEnabled(level, selected))
        return false

    ; 告警分发：日志本身只落盘；气泡与错误弹窗是各自独立的开关，
    ; 由 MainSoftData.LogWarnMode / LogErrorMode 控制，宏执行通道不打扰用户。
    ; 调用方要自己负责弹窗时（如 _ShowError），置 RMTLogSuppressNotify 跳过这一步。
    global RMTLogSuppressNotify
    suppress := (IsSet(RMTLogSuppressNotify) && RMTLogSuppressNotify)
    if (!suppress && (level == RMT_LV_WARN || level == RMT_LV_ERROR) && ch == "system")
        RMTLogNotifyUser(level, source, msg)

    ts := FormatTime(, "yyyy-MM-dd HH:mm:ss")
    path := RMTLogChannelPath(ch)
    line := "[" source "] [" RMTLogPid() "] [" ts "] [" level "] " msg "`n"

    ; 缓冲区可能已被 SetTimer(-1) 触发的 flush 整个替换掉，这里一律重新取。
    ; 长度直接用"旧内容 + 新行"的局部值判断，不再二次读 Map——
    ; 否则 flush 在两次读之间清空缓冲时会抛 "Item has no value"。
    pending := _rmtLogBuffers.Has(path) ? _rmtLogBuffers[path] : ""
    pending .= line
    _rmtLogBuffers[path] := pending
    tooBig := StrLen(pending) >= 1024 * 50

    if (!_rmtLogTimerOn) {
        _rmtLogTimerOn := true
        SetTimer(FlushRMTLogAsync, RMTLogFlushInterval)
    }
    if (tooBig)
        SetTimer(FlushRMTLogAsync, -1)
    _rmtLogNotify()
    return true
}

; 立即落盘：崩溃前必须留下痕迹的场合（启动期错误、诊断通道）使用。
RMTLogNow(level, channel, source, msg, explicitInfo := false) {
    written := RMTLog(level, channel, source, msg, explicitInfo)
    if (written)
        FlushRMTLogAsync()
    return written
}

; Win7 闪退时可能没有机会执行退出回调。进入每个阶段前同步写入，避免触发警告弹窗。
; 只由主入口启用，配置加载后仍遵守软件日志关闭设置。
RMTLogStartup(stage, version := "") {
    static enabled := false, started := 0
    try {
        if (version != "") {
            enabled := InStr(A_OSVersion, "6.1.") == 1 || A_OSVersion == "6.1"
            if (enabled) {
                started := A_TickCount
                stage := "RMT " version " Windows=" A_OSVersion " OS=" (A_Is64bitOS ? "x64" : "x86")
                    . " AHK=" A_AhkVersion " 进程=" (A_PtrSize == 8 ? "x64" : "x86") " " stage
            }
        }
        if (enabled)
            RMTLogNow(RMT_LV_INFO, "system", "启动诊断", "+" ((A_TickCount - started) & 0xFFFFFFFF) "ms " stage, true)
    }
}

; ---------------- 便捷封装 ----------------
; 只剩两类通道，其余封装只是"用哪个来源名 + 什么级别"的快捷写法。
RMTLogSys(level, source, msg) {
    return RMTLog(level, "system", source, msg)
}
RMTLogUi(source, msg, level := RMT_LV_INFO) {
    return RMTLog(level, "system", "界面:" source, msg)
}
RMTLogBusiness(source, msg) {
    return RMTLog(RMT_LV_INFO, "macro", source, msg)
}
; 网络触发是宏跑起来的记录，与宏流水同类。
RMTLogNetwork(source, msg, level := RMT_LV_INFO) {
    return RMTLog(level, "macro", source, msg)
}
; 配置读写、插件引擎、运行诊断都不是独立通道：按级别并入软件通道。
; 诊断类事件默认只留 warn 以上，避免抓图/搜索的逐条细节把文件刷满。
RMTLogConfig(source, msg, level := RMT_LV_WARN) {
    return RMTLog(level, "system", source, msg)
}
RMTLogPlugin(source, msg, level := RMT_LV_WARN) {
    return RMTLog(level, "system", source, msg)
}
; 诊断写入后立即落盘：闪退时也能看到最后一行。
RMTLogDiag(source, msg, level := RMT_LV_DEBUG) {
    return RMTLogNow(level, "system", source, msg)
}

; 宏监视器的内容「也能」进日志中心：普通指令流水与输出指令的自定义内容都记宏执行通道。
; 但宏监视器本身是业务逻辑——是否显示、显示什么，由它自己决定，
; 这里只负责抄一份到日志；日志关掉不影响监视器继续显示。
RMTLogMonitor(source, msg) {
    return RMTLog(RMT_LV_INFO, "macro", source, msg)
}

; ---------------- 告警提示方式 ----------------
; 警告与错误各自三选一：不提示 / 气泡 / 弹窗。两者互不影响。
;
; 临时显示 ≠ 记录：
;   - 通知面板（RmtNotifications）只用于「下载完成、驱动装好」这类业务事件，
;     不从日志里来，也不该因为写了一条日志就多一条通知；
;   - 气泡、弹窗是告警的即时呈现，属于提示方式，不是日志的一部分；
;   - 真正留得住的只有日志文件。
global RMT_NOTIFY_NONE  := 0
global RMT_NOTIFY_TIP   := 1
global RMT_NOTIFY_POPUP := 2

; 旧布尔配置 → 提示方式。新键有值时直接用新键，否则按旧开关还原原语义。
RmtNotifyModeFromCfg(rawMode, legacyFlag, defMode) {
    if (rawMode != "" && IsNumber(rawMode)) {
        v := Integer(rawMode)
        return (v >= 0 && v <= 2) ? v : defMode
    }
    if (RawBoolIsOn(legacyFlag))
        return defMode
    return RMT_NOTIFY_NONE
}

RawBoolIsOn(v) {
    if (IsNumber(v))
        return v != 0
    return StrLower(Trim(String(v))) == "true"
}

; 设置页下拉：不提示 / 气泡 / 弹窗（索引 0 起）
RMTNotifyModeNames() {
    return ["不提示", "气泡", "弹窗"]
}

RMTLogNotifyUser(level, source, msg) {
    if (!IsSet(MainSoftData))
        return
    mode := RMTNotifyModeFor(level)
    if (mode == RMT_NOTIFY_NONE)
        return

    text := Format("[{1}] {2}", source, msg)

    if (mode == RMT_NOTIFY_TIP) {
        ; 气泡：走软件自己的 Toast，不用 TrayTip。
        ; TrayTip 会弹 Windows 系统通知横幅，与界面风格完全割裂，用户会以为不是本软件的提示。
        ; Toast 只在主进程（GlobalUtil 链）加载，Worker 侧没有该类；catch 掉即可静默——
        ; 宏执行通道本就不该打扰用户。宁可静默，也不弹系统横幅。
        try Toast.Warning(text)
        return
    }

    ; 弹窗：带现场快照与反馈入口，用户主动关闭。
    if (IsSet(MyErrorMsgBoxGui) && IsObject(MyErrorMsgBoxGui))
        try MyErrorMsgBoxGui.ShowGui(text, CommandErrorContext.Current())
}

; 某个级别当前选用的提示方式；未配置时按默认（警告气泡、错误弹窗）。
RMTNotifyModeFor(level) {
    key := level == RMT_LV_WARN ? "LogWarnMode" : "LogErrorMode"
    if (!IsSet(MainSoftData) || !MainSoftData.HasProp(key))
        return level == RMT_LV_WARN ? RMT_NOTIFY_TIP : RMT_NOTIFY_POPUP
    mode := MainSoftData.%key%
    return IsNumber(mode) ? Integer(mode) : RMT_NOTIFY_TIP
}

FlushRMTLogAsync() {
    global _rmtLogBuffers, _rmtLogTimerOn
    if (_rmtLogBuffers.Count == 0) {
        if (_rmtLogTimerOn) {
            SetTimer(FlushRMTLogAsync, 0)
            _rmtLogTimerOn := false
        }
        return
    }
    buffers := _rmtLogBuffers
    _rmtLogBuffers := Map()
    for path, buffer in buffers
        _AppendChannelLog(path, buffer)
}

; 追加写入并按大小滚动：超过上限就把当前文件改名成 xxx.1.log（上一份直接覆盖），
; 再新建空文件。这样单个文件不会超过上限，磁盘占用也有硬上限。
_AppendChannelLog(path, buffer) {
    global RMTLogMaxBytes, RMTLogKeepFiles
    if (path == "")
        return
    try {
        SplitPath(path, , &logDir)
        if !DirExist(logDir)
            DirCreate(logDir)

        ; 先按「当前大小 + 本次写入量」判断是否需要滚动
        size := 0
        try size := FileGetSize(path)
        if (size + StrLen(buffer) > RMTLogMaxBytes && size > 0) {
            RMTLogRotate(path, RMTLogKeepFiles)
        }
        FileAppend(buffer, path, "UTF-8")
    }
}

; 滚动：xxx.log → xxx.1.log → …（保留 keep 份历史，最旧的被覆盖）
RMTLogRotate(path, keep) {
    ; SplitPath 带 ext 参数时 name 已是不含扩展名的文件名，直接拿来做前缀。
    ; 以前这里又判断了一遍 ".log"，SubStr(x, -3) 取到的是 "log" 少了点、
    ; 永远匹配不上，base 就一直带着 .log，滚出来的文件叫 macro.log.1.log。
    SplitPath(path, &name, &dir)
    base := name
    ; 从最旧的历史往前挪
    Loop keep - 1 {
        i := keep - A_Index
        src := RmtPaths.Join(dir, base "." i ".log")
        dst := RmtPaths.Join(dir, base "." (i + 1) ".log")
        if FileExist(src) {
            try FileDelete(dst)
            try FileMove(src, dst, true)
        }
    }
    if (keep >= 1) {
        dst := RmtPaths.Join(dir, base ".1.log")
        try FileDelete(dst)
        try FileMove(path, dst, true)
    } else {
        try FileDelete(path)
    }
}

; 清空一个通道的日志（当前文件 + 历史文件）。日志中心「清空」按钮走这里。
RMTLogDropChannel(key) {
    path := RMTLogChannelPath(key)
    SplitPath(path, &name, &dir)
    base := StrLen(name) > 4 ? SubStr(name, 1, StrLen(name) - 4) : name
    try FileDelete(path)
    ; 历史文件是连续的：遇到第一个不存在的就说明后面也没有了
    Loop 8 {
        hist := RmtPaths.Join(dir, base "." A_Index ".log")
        if !FileExist(hist)
            break
        try FileDelete(hist)
    }
}

; ---------------- 指令错误处理 ----------------
; 指令错误处理配置：{mode: "stop"/"ignore"/"retry", retryCount, retryInterval}
; 默认：停止运行（用户需显式配置"忽略"或"重试"才会继续）
; 存储：指令字符串尾部追加 `|EH:<mode>[;<count>;<interval>]`（每条指令独立配置）
;   例：间隔_500|EH:stop           （默认，也可省略）
;       间隔_500|EH:ignore
;       间隔_500|EH:retry;3;500    （重试3次，间隔500ms；耗尽仍失败→停止）
; 说明：EH 段不参与指令参数解析（_ 分隔），各编辑器/执行处先经 RMTParseErrHandle 剥离
RMTGetErrorHandle(cmdType) {
    ; 无 EH 段的指令兜底：停止运行（保持旧行为）
    return { mode: "stop", retryCount: 3, retryInterval: 500 }
}

; 解析指令字符串中的 EH 段
; 返回 { cmd: 剥离后的纯指令, cfg: {mode,...} | "" }
RMTParseErrHandle(cmdStr) {
    if (!(pos := InStr(cmdStr, "|EH:")))
        return { cmd: cmdStr, cfg: "" }

    cleanCmd := SubStr(cmdStr, 1, pos - 1)
    ehStr := SubStr(cmdStr, pos + 4)
    parts := StrSplit(ehStr, ";")
    mode := parts[1]

    if (mode == "retry") {
        cfg := { mode: "retry"
            , retryCount: parts.Length >= 2 ? Integer(parts[2]) : 3
            , retryInterval: parts.Length >= 3 ? Integer(parts[3]) : 500 }
    } else {
        cfg := { mode: mode }
    }

    return { cmd: cleanCmd, cfg: cfg }
}

; 构建 EH 段后缀（cfg 为 "" 或 mode=stop 时不追加）
RMTBuildErrHandleSuffix(cfg) {
    if (!IsObject(cfg) || cfg.mode == "stop")
        return ""
    if (cfg.mode == "ignore")
        return "|EH:ignore"
    return "|EH:retry;" cfg.retryCount ";" cfg.retryInterval
}

; 指令错误统一处理（ExecuteMacroCmdOnce catch 接入）
; err: 异常对象；cmdType: 指令类型（如 "间隔"）；ehCfg: 指令自带配置（无则用 RMTGetErrorHandle）
; execFunc: 重试时的重新执行闭包（仅 retry 用）
; 返回 [continue, result]：continue=false 表示应终止当前宏（调用方负责 KillTableItemMacro）
RMTHandleError(err, cmdType, ehCfg := "", execFunc := 0) {
    cfg := IsObject(ehCfg) ? ehCfg : RMTGetErrorHandle(cmdType)
    errMsg := IsObject(err) && err.HasProp("Message") ? err.Message : String(err)
    switch cfg.mode {
        case "ignore":
            RMTErrorShow(Format("[{1}] {2}", cmdType, errMsg), RMT_LV_WARN, "宏")
            return [true, ""]
        case "retry":
            loop cfg.retryCount {
                Sleep(cfg.retryInterval)
                try {
                    r := execFunc()
                    return [true, r]
                } catch as re {
                    errMsg := IsObject(re) && re.HasProp("Message") ? re.Message : String(re)
                }
            }
            RMTErrorShow(Format("[{1}] 重试{2}次仍失败: {3}", cmdType, cfg.retryCount, errMsg), RMT_LV_ERROR, "宏")
            return [false, ""]
        default: ; stop
            RMTErrorShow(Format("[{1}] {2}", cmdType, errMsg), RMT_LV_ERROR, "宏")
            return [false, ""]
    }
}
