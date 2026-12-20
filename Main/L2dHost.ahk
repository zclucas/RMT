#Requires AutoHotkey v2.0
; Independent mascot host. GPU crash must not kill macros.
; AHK sends data/logic only; the host plays clips and draws the balloon.
; Commands: ping / say / tips / quit  (motion / expression / look_at / lipsync optional)
class L2dHost {
    static PipeName := "\\.\pipe\RMT_L2dHost"
    static Pid := 0
    static ProcessHandle := 0
    static Talking := false
    static WaitTries := 0
    static StartLines := ["开始干活啦", "出发咯", "看好了哦", "交给我吧"]
    static EndLines := ["搞定啦", "休息一下", "辛苦啦", "收工了"]
    static HeadLines := ["头发要乱了", "摸头是奖励吗", "再摸要收费了", "耳朵很敏感的"]
    static BodyLines := ["不要戳那里", "有话好好说", "我在认真工作", "嗯？干什么"]

    static Dir() {
        return RmtPaths.Script("Plugins\L2dHost")
    }

    static StartIfEnabled() {
        global MainSoftData
        if (MainSoftData.HasProp("ShowL2dMascot") && MainSoftData.ShowL2dMascot)
            L2dHost.Start()
        L2dHost._SyncWakeWords()
    }

    static ApplyEnabled(enabled) {
        if (enabled) {
            L2dHost.Start()
            ; 桌宠是启用之后才开的，启动链早跑完了，语音模型在这里补一次预热
            try PetVoiceWarmup()
        } else
            L2dHost.Stop()
        L2dHost._SyncWakeWords()
    }

    ; 桌宠开关一动，唤醒词就得跟着进/出 KWS 关键词集；
    ; 关键词集是扫配置表建的，表还没加载完时别去动它（启动早期的调用直接跳过）。
    static _SyncWakeWords() {
        global MySoftData
        if (!IsSet(MySoftData) || !IsObject(MySoftData) || !MySoftData.HasProp("TableInfo"))
            return
        try InitVoiceEngine().NotifyConfigChanged(0, 0)
    }

    static IsRunning() {
        return L2dHost.Pid && ProcessExist(L2dHost.Pid)
    }

    ; 缩放百分比：配置缺失或越界按默认，L2dHost.exe 侧也会再钳一次。
    ; 宿主只在启动时算一次尺寸，改大小要重开宿主（见 ApplyScale）。
    static ScalePct() {
        global MainSoftData
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData) || !MainSoftData.HasProp("L2dScale"))
            return 80
        return Max(40, Min(150, Integer(MainSoftData.L2dScale)))
    }

    ; 设置里改大小：宿主在跑就按新尺寸重开一次，位置由宿主自己记住。
    static ApplyScale() {
        if (!L2dHost.IsAlive())
            return
        L2dHost.Stop()
        Sleep(120)
        L2dHost.Start()
    }

    static Start() {
        ; 首次探测必定失败（宿主还没起），Ping 必须静默，否则每次开桌宠都弹一条假警告。
        if (L2dHost.Ping()) {
            L2dHost.SendTips()
            try L2dButtons.Start()
            return true
        }
        cmd := L2dHost._LaunchCommand()
        if (cmd == "")
            return L2dHost._FailStart()
        workDir := L2dHost.Dir()
        if (!DirExist(workDir))
            workDir := RmtPaths.Script()
        try Run(cmd, workDir, "Hide", &pid)
        catch as e {
            ; 起不来才值得上报：把 exe / 运行库 / 工作目录的在场情况一并记下来，免得现场只能猜。
            ; 日志留档但抑制气泡，用户侧提示统一由 _FailStart 给一次。
            global RMTLogSuppressNotify
            dir := L2dHost.Dir()
            detail := "启动桌宠失败: " . e.Message
                . "（exe=" . (FileExist(RmtPaths.Join(dir, "L2dHost.exe")) ? "在" : "缺失")
                . " dll=" . (FileExist(RmtPaths.Join(dir, "p2l_runtime.dll")) ? "在" : "缺失")
                . " 目录=" . workDir . "）"
            wasSuppressed := IsSet(RMTLogSuppressNotify) && RMTLogSuppressNotify
            RMTLogSuppressNotify := true
            try RMTLogUi("L2d", detail, RMT_LV_WARN)
            RMTLogSuppressNotify := wasSuppressed
            return L2dHost._FailStart()
        }
        ; 保存本次启动的进程句柄，停止时不凭可能已复用的 PID 强制结束进程。
        if (L2dHost.ProcessHandle)
            DllCall("CloseHandle", "Ptr", L2dHost.ProcessHandle)
        L2dHost.ProcessHandle := DllCall("OpenProcess", "UInt", 0x100001, "Int", false, "UInt", pid, "Ptr")
        L2dHost.Pid := pid
        L2dHost.WaitTries := 0
        SetTimer(L2dHostPollReady, 100)
        return true
    }

    static Stop() {
        SetTimer(L2dHostPollReady, 0)
        L2dHost.WaitTries := 0
        ; 先收会话再收按钮：会话还握着麦克风，得走 Close 才能把唤醒词监听还回去
        try L2dChat.Close()
        try L2dButtons.Close()
        if (L2dHost.IsAlive())
            L2dHost.Send(Map("cmd", "quit"), true)
        L2dHost.Talking := false
        L2dHost._ReleaseProcess(80)
    }

    static _ReleaseProcess(timeout) {
        handle := L2dHost.ProcessHandle
        L2dHost.ProcessHandle := 0
        L2dHost.Pid := 0
        if (!handle)
            return
        try {
            if (DllCall("WaitForSingleObject", "Ptr", handle, "UInt", timeout) == 0x102)
                DllCall("TerminateProcess", "Ptr", handle, "UInt", 1)
        } finally DllCall("CloseHandle", "Ptr", handle)
    }

    static IsAlive() {
        if (L2dHost.IsRunning())
            return true
        return L2dHost.Ping()
    }

    static Motion(name) {
        talking := (name = "talk")
        if (talking == L2dHost.Talking && name != "blink" && name != "nod")
            return
        L2dHost.Talking := talking
        L2dHost.Send(Map("cmd", "motion", "name", String(name)))
    }

    static Expression(name) {
        L2dHost.Send(Map("cmd", "expression", "name", String(name)))
    }

    static LookAt(x, y) {
        L2dHost.Send(Map("cmd", "look_at", "x", Number(x), "y", Number(y)))
    }

    static LipSync(open) {
        L2dHost.Send(Map("cmd", "lipsync", "open", Number(open)))
    }

    static OnMacroWorking(working) {
        global MainSoftData
        if (!MainSoftData.HasProp("ShowL2dMascot") || !MainSoftData.ShowL2dMascot)
            return
        if (MainSoftData.HasProp("L2dSayKind") && !MainSoftData.L2dSayKind)
            return
        L2dHost.SayKind(working ? "start" : "end")
    }

    static SayKind(kind) {
        if (L2dChat.IsBusy())
            return
        keys := (kind = "start") ? L2dHost.StartLines : L2dHost.EndLines
        texts := []
        for k in keys
            texts.Push(GetLang(k))
        if (texts.Length < 1)
            return
        pick := texts[Random(1, texts.Length)]
        L2dHost.Send(Map("cmd", "say", "kind", kind, "text", pick, "ms", 4500))
        ; 气泡和语音一起出：气泡保证看得到，语音负责「她真的在说话」。
        ; 语音没装或没启用时 Say 自己返回 false，气泡照旧。
        try TtsVoiceShared().Say(pick)
    }

    static JoinLang(keys) {
        joined := ""
        for k in keys {
            t := GetLang(k)
            if (t == "")
                continue
            joined .= (joined == "" ? "" : "|") t
        }
        return joined
    }

    static SendTips() {
        L2dHost.Send(Map("cmd", "tips", "head", L2dHost.JoinLang(L2dHost.HeadLines), "body", L2dHost.JoinLang(L2dHost.BodyLines)))
    }

    static _PollReady() {
        if (L2dHost.Ping()) {
            SetTimer(L2dHostPollReady, 0)
            L2dHost.WaitTries := 0
            L2dHost.SendTips()
            try L2dButtons.Start()
            return
        }
        L2dHost.WaitTries += 1
        if (L2dHost.WaitTries < 40)
            return
        SetTimer(L2dHostPollReady, 0)
        L2dHost.WaitTries := 0
        L2dHost._FailStart()
    }

    static Ping(quiet := true) {
        return L2dHost.Send(Map("cmd", "ping", "pid", ProcessExist()), quiet)
    }

    ; quiet=true：管道暂时连不上属于正常状态（宿主未起 / 正在重建实例），静默丢弃。
    ; 桌宠是可选装饰，指令送不到不该写日志、更不该弹提示；只有启动失败由 Start 自己上报。
    static Send(msg, quiet := true) {
        text := JSON.stringify(msg, 0) "`n"
        try {
            pipe := FileOpen(L2dHost.PipeName, "w", "UTF-8")
            if (!IsObject(pipe))
                return false
            pipe.Write(text)
            pipe.Close()
            return true
        } catch as e {
            if (!quiet)
                try RMTLogUi("L2d", "桌宠通信失败: " e.Message, RMT_LV_WARN)
            return false
        }
    }

    static _FailStart() {
        global MainSoftData
        L2dHost._ReleaseProcess(0)
        MainSoftData.ShowL2dMascot := false
        try {
            if (IsSet(MyMainWin) && IsObject(MyMainWin))
                MyMainWin.ui.Update("ChkL2dMascot", "IsChecked", "False")
        }
        Toast.Warning(GetLang("桌宠资源未找到"), 2500)
        return false
    }

    static _HasModel(dir) {
        if (FileExist(RmtPaths.Join(dir, "RuoMengTu.p2lrt")))
            return true
        loop files RmtPaths.Join(dir, "*.p2lrt")
            return true
        return false
    }

    static _LaunchCommand() {
        ; p2l_runtime.dll 需要 64 位系统及 WaitOnAddress。
        if (!A_Is64bitOS || !DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandle", "Str", "kernel32.dll", "Ptr"),
            "AStr", "WaitOnAddress", "Ptr"))
            return ""
        dir := L2dHost.Dir()
        exe := RmtPaths.Join(dir, "L2dHost.exe")
        ; exe、运行库、模型要齐，缺一个就不拉起子进程，避免它弹出错误框。
        if (!FileExist(exe) || !FileExist(RmtPaths.Join(dir, "p2l_runtime.dll")) || !L2dHost._HasModel(dir))
            return ""
        return '"' exe '" ' ProcessExist() ' ' L2dHost.ScalePct()
    }
}

L2dHostPollReady(*) {
    L2dHost._PollReady()
}
