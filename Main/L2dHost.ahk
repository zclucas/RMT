#Requires AutoHotkey v2.0
; Independent mascot host. GPU crash must not kill macros.
; AHK sends data/logic only; the host plays clips and draws the balloon.
; Commands: ping / say / tips / quit  (motion / expression / look_at / lipsync optional)
class L2dHost {
    static ExeName := "L2dHost.exe"
    static ShowKey := "ShowL2dMascot"
    static ShowCtrl := "ChkL2dMascot"
    static Bar => L2dButtons.First
    static PollTimer => L2dHostPollReady
    static Enabled => MainSoftData.ShowL2dMascot
    static AnyEnabled() => L2dHost.Enabled || Pet2Host.Enabled

    static Broadcast(msg) {
        for host in [L2dHost, Pet2Host]
            if host.Enabled
                host.Send(msg)
    }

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
            this.Start()
        if Pet2Host.Enabled
            Pet2Host.Start()
        if PeripheralHost.Enabled
            PeripheralHost.Start()
        this._SyncWakeWords()
    }

    static ApplyEnabled(enabled) {
        if (enabled) {
            this.Start()
            ; 桌宠是启用之后才开的，启动链早跑完了，语音模型在这里补一次预热
            try PetVoiceWarmup()
        } else
            this.Stop()
        this._SyncWakeWords()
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
        return this.Pid && ProcessExist(this.Pid)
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
        if (!this.IsAlive())
            return
        this.Stop()
        Sleep(120)
        this.Start()
    }

    static Start() {
        ; 首次探测必定失败（宿主还没起），Ping 必须静默，否则每次开桌宠都弹一条假警告。
        if (this.Ping()) {
            this.SendTips()
            if this.Bar
                try this.Bar.Start()
            return true
        }
        cmd := this._LaunchCommand()
        if (cmd == "")
            return this._FailStart()
        workDir := this.Dir()
        if (!DirExist(workDir))
            workDir := RmtPaths.Script()
        try Run(cmd, workDir, "Hide", &pid)
        catch as e {
            ; 起不来才值得上报：把 exe / 工作目录的在场情况一并记下来，免得现场只能猜。
            ; 日志留档但抑制气泡，用户侧提示统一由 _FailStart 给一次。
            global RMTLogSuppressNotify
            dir := this.Dir()
            detail := "启动桌宠失败: " . e.Message
                . "（exe=" . (FileExist(RmtPaths.Join(dir, this.ExeName)) ? "在" : "缺失")
                . " 目录=" . workDir . "）"
            wasSuppressed := IsSet(RMTLogSuppressNotify) && RMTLogSuppressNotify
            RMTLogSuppressNotify := true
            try RMTLogUi("L2d", detail, RMT_LV_WARN)
            RMTLogSuppressNotify := wasSuppressed
            return this._FailStart()
        }
        ; 保存本次启动的进程句柄，停止时不凭可能已复用的 PID 强制结束进程。
        if (this.ProcessHandle)
            DllCall("CloseHandle", "Ptr", this.ProcessHandle)
        this.ProcessHandle := DllCall("OpenProcess", "UInt", 0x100001, "Int", false, "UInt", pid, "Ptr")
        this.Pid := pid
        this.WaitTries := 0
        SetTimer(this.PollTimer, 100)
        return true
    }

    static Stop() {
        SetTimer(this.PollTimer, 0)
        this.WaitTries := 0
        ; 先收会话再收按钮：会话还握着麦克风，得走 Close 才能把唤醒词监听还回去
        if this.Bar && !this.AnyEnabled()
            try L2dChat.Close()
        if this.Bar
            try this.Bar.Close()
        if (this.IsAlive())
            this.Send(Map("cmd", "quit"), true)
        this.Talking := false
        this._ReleaseProcess(80)
    }

    static _ReleaseProcess(timeout) {
        handle := this.ProcessHandle
        this.ProcessHandle := 0
        this.Pid := 0
        if (!handle)
            return
        try {
            if (DllCall("WaitForSingleObject", "Ptr", handle, "UInt", timeout) == 0x102)
                DllCall("TerminateProcess", "Ptr", handle, "UInt", 1)
        } finally DllCall("CloseHandle", "Ptr", handle)
    }

    static IsAlive() {
        if (this.IsRunning())
            return true
        return this.Ping()
    }

    static Motion(name) {
        talking := (name = "talk")
        if (talking == this.Talking && name != "blink" && name != "nod")
            return
        this.Talking := talking
        this.Send(Map("cmd", "motion", "name", String(name)))
    }

    static Expression(name) {
        this.Send(Map("cmd", "expression", "name", String(name)))
    }

    static LookAt(x, y) {
        this.Send(Map("cmd", "look_at", "x", Number(x), "y", Number(y)))
    }

    static LipSync(open) {
        this.Broadcast(Map("cmd", "lipsync", "open", Number(open)))
    }

    static OnMacroWorking(working) {
        global MainSoftData
        if PeripheralHost.Enabled
            PeripheralHost.Send(Map("cmd", "macro", "active", working ? 1 : 0))
        if (!this.AnyEnabled())
            return
        this.Broadcast(Map("cmd", "macro", "active", working ? 1 : 0))
        if (!(L2dHost.Enabled && MainSoftData.L2dSayKind) && !(Pet2Host.Enabled && MainSoftData.Pet2SayKind))
            return
        this.SayKind(working ? "start" : "end")
    }

    static SayKind(kind) {
        if (L2dChat.IsBusy())
            return
        keys := (kind = "start") ? this.StartLines : this.EndLines
        texts := []
        for k in keys
            texts.Push(GetLang(k))
        if (texts.Length < 1)
            return
        pick := texts[Random(1, texts.Length)]
        msg := Map("cmd", "say", "kind", kind, "text", pick, "ms", 4500)
        if L2dHost.Enabled && MainSoftData.L2dSayKind
            L2dHost.Send(msg)
        if Pet2Host.Enabled && MainSoftData.Pet2SayKind
            Pet2Host.Send(msg)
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
        global MySoftData
        this.Send(Map("cmd", "macro", "active", MySoftData.IsMacroWorking ? 1 : 0))
        this.Send(Map("cmd", "tips", "head", this.JoinLang(this.HeadLines), "body", this.JoinLang(this.BodyLines)))
    }

    static _PollReady() {
        if (this.Ping()) {
            SetTimer(this.PollTimer, 0)
            this.WaitTries := 0
            this.SendTips()
            if this.Bar
                try this.Bar.Start()
            return
        }
        this.WaitTries += 1
        if (this.WaitTries < 40)
            return
        SetTimer(this.PollTimer, 0)
        this.WaitTries := 0
        this._FailStart()
    }

    static Ping(quiet := true) {
        return this.Send(Map("cmd", "ping", "pid", ProcessExist()), quiet)
    }

    ; quiet=true：管道暂时连不上属于正常状态（宿主未起 / 正在重建实例），静默丢弃。
    ; 桌宠是可选装饰，指令送不到不该写日志、更不该弹提示；只有启动失败由 Start 自己上报。
    static Send(msg, quiet := true) {
        text := JSON.stringify(msg, 0) "`n"
        try {
            ; 管道一次接收一个客户端，紧邻的状态和气泡命令可能撞上上一条断开。
            try pipe := FileOpen(this.PipeName, "w", "UTF-8-RAW")
            catch OSError as err {
                if (err.Number != 231 && !this.IsRunning())
                    return false
                DllCall("WaitNamedPipeW", "Str", this.PipeName, "UInt", 12)
                pipe := FileOpen(this.PipeName, "w", "UTF-8-RAW")
            }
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
        this._ReleaseProcess(0)
        field := this.ShowKey
        MainSoftData.%field% := this.Bar ? false : 1
        try {
            if (IsSet(MyMainWin) && IsObject(MyMainWin))
                MyMainWin.ui.Update(this.ShowCtrl, this.Bar ? "IsChecked" : "SelectedIndex", this.Bar ? "False" : "0")
        }
        Toast.Warning(this.Bar ? GetLang("桌宠资源未找到") : GetLang("外设显示启动失败"), 2500)
        return false
    }

    static _LaunchCommand() {
        if !A_Is64bitOS
            return ""
        exe := RmtPaths.Join(this.Dir(), this.ExeName)
        if !FileExist(exe)
            return ""
        return '"' exe '" ' ProcessExist() ' ' this.ScalePct()
    }
}

L2dHostPollReady(*) {
    L2dHost._PollReady()
}

class Pet2Host extends L2dHost {
    static PipeName := "\\.\pipe\RMT_Pet2Host"
    static ExeName := "Pet2Host.exe"
    static ShowKey := "ShowPet2"
    static ShowCtrl := "ChkPet2Show"
    static Bar => L2dButtons.Second
    static PollTimer => Pet2HostPollReady
    static Enabled => MainSoftData.ShowPet2
    static Pid := 0
    static ProcessHandle := 0
    static Talking := false
    static WaitTries := 0

    static ScalePct() => Max(40, Min(150, Integer(MainSoftData.Pet2Scale)))

    ; 只在实际选中支持页时计时，后台预加载不算停留。
    static SupportWindow := 0
    static SupportSince := 0
    static SupportTick := ObjBindMethod(Pet2Host, "_CheckSupport")

    static WatchSupport(hwnd, idx) {
        SetTimer(this.SupportTick, 0)
        this.SupportWindow := 0
        this.SupportSince := 0
        if !hwnd || idx != GetTableIndexByID("Reward") || !this.Enabled
            return
        last := CfgRead(SettingFile, "SupportReminder", "Pet2PurseUTC", "")
        if last != "" && IsTime(last) && DateDiff(A_NowUTC, last, "Seconds") < 7 * 24 * 60 * 60
            return
        this.SupportWindow := hwnd
        this._CheckSupport()
        SetTimer(this.SupportTick, 200)
    }

    static _CheckSupport(*) {
        hwnd := this.SupportWindow
        if !this.Enabled || !hwnd || !DllCall("IsWindow", "Ptr", hwnd) || MainSoftData.TableIndex != GetTableIndexByID("Reward") {
            this.WatchSupport(0, 0)
            return
        }
        if !WinActive("ahk_id " hwnd) || DllCall("IsIconic", "Ptr", hwnd) || !DllCall("IsWindowVisible", "Ptr", hwnd) {
            this.SupportSince := 0
            return
        }
        now := DllCall("GetTickCount64", "UInt64")
        static previous := 0
        if !this.SupportSince || now - previous > 1000
            this.SupportSince := now
        previous := now
        if now - this.SupportSince <= 10000
            return
        ; 宿主忙碌或未成功呈现时不消耗冷却，继续停留才会重试。
        this.SupportSince := now
        if WinExist("ahk_class RMT_Pet2Host")
            this.Send(Map("cmd", "purse", "window", String(hwnd)))
    }

    static _PurseShown(host, unused, msg, hwnd) {
        if hwnd != A_ScriptHwnd || !host || host != WinExist("ahk_class RMT_Pet2Host")
            return
        this.WatchSupport(0, 0)
        CfgWrite(A_NowUTC, SettingFile, "SupportReminder", "Pet2PurseUTC")
        Cfg_FlushFile(SettingFile)
    }

    ; 随宿主握手登记右键消息接收窗口，复用已有进程时也会刷新。
    static Ping(quiet := true) {
        static registered := OnMessage(0x82B3, ObjBindMethod(Pet2Host, "_PurseShown"))
        return this.Send(Map("cmd", "ping", "pid", ProcessExist(), "buttons", String(A_ScriptHwnd)), quiet)
    }

    static SendTips() {
        super.SendTips()
        this.Configure()
    }

    static Configure() {
        if !this.Enabled
            return
        color := "9873CE"
        if MainSoftData.Pet2Theme
            try color := SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color01"), -6)
        this.Bar.ApplyPalette("#FF" color, MainSoftData.Pet2Theme ? MainSoftData.ThemeColors : 0)
        this.Send(Map("cmd", "pet2", "name", "1,0,0," color, "purse", GetLang("咦？一分钱都没了……")
            , "active", MainSoftData.Pet2HideFullscreen ? 1 : 0))
    }
}

Pet2HostPollReady(*) => Pet2Host._PollReady()

; 共用宿主程序，独立管道、进程、窗口和位置，不接入桌宠语音或交互按钮。
class PeripheralHost extends L2dHost {
    static PipeName := "\\.\pipe\RMT_PeripheralHost"
    static ExeName := "Pet2Host.exe"
    static ShowKey := "PeripheralDisplayType"
    static ShowCtrl := "CmbPeripheralMode"
    static Bar => 0
    static PollTimer => PeripheralHostPollReady
    ; 下拉顺序与配置编号分离，保留已有显示类型的编号。
    static DisplayOrder := [1, 5, 2, 3, 4]
    static DisplayIndex() {
        for index, id in this.DisplayOrder
            if id == MainSoftData.PeripheralDisplayType
                return index
        return 1
    }
    static Enabled => MainSoftData.PeripheralDisplayType > 1
    static ApplyDisplayType() {
        if !this.Enabled
            this.Stop()
        else if this.IsRunning()
            this.Configure()
        else
            this.Start()
    }
    static Pid := 0
    static ProcessHandle := 0
    static WaitTries := 0
    static JoySlot() {
        global ViGJoy
        if IsSet(ViGJoy) && IsObject(ViGJoy) && ViGJoy.HasProp("XInputSlot")
            return ViGJoy.XInputSlot
        return ViiperGamepad.XInputSlot
    }

    ; XInput 槽位用于排除本程序的虚拟手柄。同步输出值也支持不占 XInput 槽位的 PS 手柄。
    static JoyEvent(kind, key, value) {
        if MainSoftData.PeripheralDisplayType != 4
            return
        static buttons := Map("A",0x1000, "B",0x2000, "X",0x4000, "Y",0x8000, "LB",256, "RB",512,
            "LS",64, "RS",128, "Back",32, "Start",16, "Guide",1024)
        static directions := Map("None",0, "Up",1, "Down",2, "Left",4, "Right",8,
            "UpLeft",5, "UpRight",9, "DownLeft",6, "DownRight",10)
        static axes := Map("LX",258, "LY",259, "RX",260, "RY",261, "LT",262, "RT",263)
        switch kind {
            case "Btn":
                code := 256
                value := buttons.Get(JoyBackendButton(key, false), 0) * (value ? 1 : -1)
            case "Dpad":
                code := 257
                value := directions.Get(key, 0)
            case "Axis": code := axes[key]
            case "Reset": code := 264
            default: return
        }
        hwnd := DllCall("FindWindowW", "Str", "RMT_PeripheralHost", "Ptr", 0, "Ptr")
        if hwnd
            DllCall("PostMessageW", "Ptr", hwnd, "UInt", 0x82B3, "UPtr", code | ((this.JoySlot()+1) << 16), "Ptr", value)
    }

    static ScalePct() => MainSoftData.PeripheralScale
    static _LaunchCommand() {
        cmd := super._LaunchCommand()
        return cmd == "" ? "" : cmd " --peripheral"
    }
    static SendTips() {
        this.Configure()
        this.Send(Map("cmd", "macro", "active", MySoftData.IsMacroWorking ? 1 : 0))
    }
    static Configure() {
        if !this.Enabled
            return
        color := SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color01"), -6)
        options := MainSoftData.PeripheralDisplayType ",0,0," color "," (MainSoftData.TriggerJoyType == "PS5" ? 1 : 0)
        for slot in ["03", "06", "07", "08", "10", "14", "15"]
            options .= "," SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color" slot), -6)
        options .= "," (MainSoftData.PeripheralShowPet ? 1 : 0) "," MainSoftData.PeripheralKeyType "," this.JoySlot()
        this.Send(Map("cmd", "pet2", "name", options, "scale", MainSoftData.PeripheralScale, "active", 0))
    }
}

PeripheralHostPollReady(*) => PeripheralHost._PollReady()
