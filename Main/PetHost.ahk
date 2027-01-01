#Requires AutoHotkey v2.0
; Independent pet host. GPU crash must not kill macros.
; AHK sends data/logic only; the host plays clips and draws the balloon.
; Commands: ping / say / tips / quit / macro / pet / visibility / stopAnimation / reaction
class PetHostBase {
    static StartLines := ["开始干活啦", "出发咯", "看好了哦", "交给我吧"]
    static EndLines := ["搞定啦", "休息一下", "辛苦啦", "收工了"]
    static HeadLines := ["头发要乱了", "摸头是奖励吗", "再摸要收费了", "耳朵很敏感的"]
    static BodyLines := ["不要戳那里", "有话好好说", "我在认真工作", "嗯？干什么"]

    static Dir() {
        return RmtPaths.Script("Plugins\PetHost")
    }

    ; 仅本次运行有效，配置和全屏避让均独立于底栏开关。
    static Hidden := false
    static SetVisible(show) {
        if !this.Enabled || show == !this.Hidden
            return
        ; 以用户刚点击的状态为准，避免管道短暂占用时底栏勾选回弹。
        this.Hidden := !show
        if this.Bar && !show {
            this.Bar._Hide()
            PetChatPopup.Close()
        }
        this._SendVisibility(this.Hidden, 3)
        if this.Bar
            try PetWeather.Sync()
    }

    static _SendVisibility(hidden, retries) {
        if !this.Enabled || this.Hidden != hidden
            return
        ; 外设没有全屏避让，直接核对窗口实际状态。主桌宠允许被全屏应用临时遮蔽。
        if !this.Bar && retries < 3 {
            hwnd := this.WindowHandle()
            if hwnd && !!DllCall("IsWindowVisible", "Ptr", hwnd) == !hidden
                return
        }
        sent := this.Send(Map("cmd", "visibility", "hidden", hidden ? 1 : 0))
        if sent && this.Bar {
            if !hidden
                PetHost.SyncPhases()
            return
        }
        if retries
            SetTimer(ObjBindMethod(this, "_SendVisibility", hidden, retries - 1), -70)
        else if !sent && !this.IsRunning() && !hidden
            this.Start()
    }

    static StartIfEnabled() {
        global MainSoftData
        if PetHost.Enabled
            PetHost.Start()
        if PeripheralHost.Enabled
            PeripheralHost.Start()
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

    ; 设置里改大小：宿主在跑就按新尺寸重开一次，位置由宿主自己记住。
    static ApplyScale() {
        if (!this.IsAlive())
            return
        this.Stop()
        Sleep(120)
        if this.Enabled
            this.Start()
    }

    static Start() {
        RmtExtensionCatalog.MigratePetRoot()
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
            try RMTLogUi("Pet", detail, RMT_LV_WARN)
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
        if this.Bar && !PetHost.Enabled
            try PetChat.Close()
        if this.Bar
            PetChatPopup.Close()
        if this.Bar
            try this.Bar.Close()
        if (this.IsAlive())
            this.Send(Map("cmd", "quit"), true)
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

    static OnMacroWorking(working, cancelled := false) {
        global MainSoftData
        if PeripheralHost.Enabled
            PeripheralHost.Send(Map("cmd", "macro", "active", working ? 1 : 0))
        if (!PetHost.Enabled)
            return
        PetHost.SendState("Cmd", Map("cmd", "macro", "active", working ? 1 : 0, "animate", 1, "cancel", cancelled ? 1 : 0))
        if cancelled || !MainSoftData.PetSayKind
            return
        this.SayKind(working ? "start" : "end")
    }

    static SayKind(kind) {
        ; 文字请求、独立听写和唤醒对话各自占用气泡或麦克风。
        if PetChat.IsBusy() || PetChat.MicHold || PetChatPopup.Tab || PetChatPopup.Dictating()
            return
        try {
            if TtsVoiceShared().IsSpeaking()
                return
        }
        keys := (kind = "start") ? this.StartLines : this.EndLines
        texts := []
        for k in keys
            texts.Push(GetLang(k))
        if (texts.Length < 1)
            return
        pick := texts[Random(1, texts.Length)]
        msg := Map("cmd", "say", "text", pick, "ms", 4500)
        if PetHost.Enabled && MainSoftData.PetSayKind
            PetHost.Send(msg)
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
                try RMTLogUi("Pet", "桌宠通信失败: " e.Message, RMT_LV_WARN)
            return false
        }
    }

    static _FailStart() {
        global MainSoftData
        this._ReleaseProcess(0)
        field := this.ShowKey
        MainSoftData.%field% := this.Bar ? 0 : 1
        try {
            if (IsSet(MyMainWin) && IsObject(MyMainWin))
                MyMainWin.ui.Update(this.ShowCtrl, "SelectedIndex", "0")
        }
        SyncMonitorButtons()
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

class PetHost extends PetHostBase {
    static PipeName := "\\.\pipe\RMT_PetHost"
    static ExeName := "PetHost.exe"
    static ShowKey := "ShowPet"
    static ShowCtrl := "CmbPetMode"
    static Bar => PetButtons.Instance
    static PollTimer => PetHostPollReady
    ; 暂时隐藏动漫选项及对应下载。保留旧配置的风格编号，界面和宿主使用当前可用的风格。
    static MaxDisplayMode => 3
    ; 界面下标与持久化编号分开，旧动漫编号 2 仍显示为 Q 版。
    static DisplayMode => [0, 1, 1, 2, 3][MainSoftData.ShowPet + 1]
    static Enabled => this.DisplayMode > 0
    static Pid := 0
    static ProcessHandle := 0
    static WaitTries := 0

    static ScalePct() => Max(40, Min(150, Integer(MainSoftData.PetScale)))

    ; 全屏避让由宿主控制，后台查询前还要确认窗口实际可见。
    static IsVisible() {
        if !this.Enabled || this.Hidden
            return false
        hwnd := DllCall("FindWindowW", "Str", "RMT_PetHost", "Ptr", 0, "Ptr")
        return hwnd && DllCall("IsWindowVisible", "Ptr", hwnd)
    }

    ; 只记录持续阶段。短提醒、气泡文字和已完成的收尾都不能在重连时补播。
    static ActivePhases := Map()
    static Signal(phase, bubble := 0) {
        static starts := Map("Wake", "Voice", "Hear", "Voice", "Think", "Voice", "Speak", "Voice", "Follow", "Voice"
            , "Chat", "Chat", "Task", "Task")
        static ends := Map("Heard", "Voice", "Spoken", "Voice", "VoiceCancel", "Voice"
            , "Answer", "Chat", "ChatCancel", "Chat", "TaskEnd", "Task", "TaskCancel", "Task")
        try {
            if starts.Has(phase) {
                source := starts[phase]
                this.ActivePhases[source] := phase
            } else if ends.Has(phase) {
                source := ends[phase]
                current := this.ActivePhases.Get(source, "")
                if (phase == "Heard" && current != "Hear") || (phase == "Spoken" && current != "Speak")
                    return
                if current != ""
                    this.ActivePhases.Delete(source)
            } else {
                if (phase == "Alert1" || phase == "Alert2" || phase == "Alert3") && !this.Hidden && this.Enabled
                    this.Send(Map("cmd", "reaction", "name", phase))
                return
            }
            if !this.Enabled
                return
            if bubble
                bubble["phase"] := phase
            this.SendState(source, bubble ? bubble : Map("cmd", "reaction", "name", phase))
        }
    }

    ; 连接暂不可用时只重查最新状态，不能把已经取消的对话或宏重新启动。
    static Retries := Map()
    static SendState(source, message, retries := 2) {
        if this.Retries.Has(source)
            SetTimer(this.Retries.Delete(source), 0)
        if !this.Send(message) && retries && this.IsRunning() {
            this.Retries[source] := ObjBindMethod(this, "_SyncPhase", source, retries - 1)
            SetTimer(this.Retries[source], -100)
        }
    }

    static _SyncPhase(source, retries := 2) {
        global MySoftData
        if !this.Enabled
            return
        phase := source == "Cmd" ? (MySoftData.IsMacroWorking ? "Cmd" : "") : this.ActivePhases.Get(source, "")
        if phase != ""
            msg := Map("cmd", "reaction", "name", phase, "snapshot", 1)
        else if source == "Cmd"
            msg := Map("cmd", "macro", "active", 0, "animate", 1, "cancel", 1)
        else
            msg := Map("cmd", "reaction", "name", source "Cancel")
        this.SendState(source, msg, retries)
    }

    static SyncPhases() {
        global MySoftData
        for source in ["Voice", "Chat", "Task", "Cmd"] {
            if (source == "Cmd" ? MySoftData.IsMacroWorking : this.ActivePhases.Has(source))
                this._SyncPhase(source)
        }
    }

    static Stop() {
        SetTimer(PetHostSyncPhases, 0)
        try PetWeather.Stop()
        super.Stop()
        for source, retry in this.Retries
            SetTimer(retry, 0)
        this.Retries.Clear()
    }

    ; 热键重新打开时沿用本次运行最后选择的风格。
    static LastStyle := 1
    static ApplyDisplayType(mode) {
        if !mode && this.Enabled
            this.LastStyle := this.DisplayMode
        MainSoftData.ShowPet := [0, 1, 3, 4][mode + 1]
        this.Hidden := false
        SyncMonitorButtons()
        if !this.Enabled
            this.Stop()
        else if this.IsRunning() {
            this.Configure()
            this.SyncPhases()
            try this.Bar.Start()
        } else {
            this.Start()
            try PetVoiceWarmup()
        }
        CfgWrite(MainSoftData.ShowPet, SettingFile, SettingSection, "ShowPet")
        this._SyncWakeWords()
        PetWeather.Stop()
        PetWeather.Sync()
    }

    static _LaunchCommand() {
        cmd := super._LaunchCommand()
        suffix := ["", "", " /hunt", " /allpets"][this.DisplayMode + 1]
        return cmd == "" ? "" : cmd suffix
    }

    ; 随宿主握手登记右键消息接收窗口，复用已有进程时也会刷新。
    static Ping(quiet := true) {
        return this.Send(Map("cmd", "ping", "pid", ProcessExist(), "buttons", String(A_ScriptHwnd)), quiet)
    }

    static SendTips() {
        super.SendTips()
        this.Configure()
        this.SyncPhases()
        SetTimer(PetHostSyncPhases, 20000)
    }

    static Configure(retries := 2) {
        if !this.Enabled
            return
        color := "9873CE"
        try color := SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color01"), -6)
        this.Bar.ApplyPalette("#FF" color, MainSoftData.ThemeColors)
        sent := this.Send(Map("cmd", "pet", "hidden", this.Hidden ? 1 : 0, "name", [0, 1, 3, 4][this.DisplayMode + 1] ",0,0," color
            , "active", MainSoftData.PetHideFullscreen ? 1 : 0, "frequency", MainSoftData.PetAnimationFrequency))
        try PetWeather.Sync()
        ; 快速切换时管道可能仍在处理前一条消息，重试只发送最新选择。
        if !sent && retries
            SetTimer(ObjBindMethod(this, "Configure", retries - 1), -70)
    }
}

PetHostPollReady(*) => PetHost._PollReady()
PetHostSyncPhases(*) => PetHost.SyncPhases()

; 共用宿主程序，独立管道、进程、窗口和位置，不接入桌宠语音或交互按钮。
class PeripheralHost extends PetHostBase {
    static PipeName := "\\.\pipe\RMT_PeripheralHost"
    static ExeName := "PetHost.exe"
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
    ; 与宏列表的键鼠、手柄触发入口保持一致，纯键盘单独显示。
    static StatusGlyph() {
        mode := MainSoftData.PeripheralDisplayType
        return Chr(mode == 5 ? 0xE765 : mode == 4 ? 0xE7FC : 0xE92E)
    }

    static WindowHandle() => DllCall("FindWindowW", "Str", "RMT_PeripheralHost", "Ptr", 0, "Ptr")

    static ApplyDisplayType() {
        this.Hidden := false
        SyncMonitorButtons()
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
        hwnd := this.WindowHandle()
        if hwnd
            DllCall("PostMessageW", "Ptr", hwnd, "UInt", 0x82B3, "UPtr", code | ((this.JoySlot()+1) << 16), "Ptr", value)
    }

    static ScalePct() => MainSoftData.PeripheralScale
    static _LaunchCommand() {
        cmd := super._LaunchCommand()
        return cmd == "" ? "" : cmd " --peripheral"
    }
    ; 管道可连接时窗口可能仍是透明的。复用宿主时也要确认本次配置已绘制。
    static ReadyId := 0
    static ReadyTries := 0
    static SendTips() {
        this.ReadyId := Random(1, 0xFFFFFF) ; 宿主按 float 读取数字
        this.ReadyTries := 0
        SetTimer(PeripheralHostConfirmReady, 100)
        this.Configure()
    }
    static Stop() {
        SetTimer(PeripheralHostConfirmReady, 0)
        this.ReadyId := 0
        super.Stop()
    }
    static ConfirmReady() {
        hwnd := this.WindowHandle()
        if !this.Enabled || (hwnd && DllCall("GetPropW", "Ptr", hwnd, "Str", "RMT_PeripheralReady", "UPtr") == this.ReadyId) {
            SetTimer(PeripheralHostConfirmReady, 0)
            this.ReadyId := 0
            return
        }
        if ++this.ReadyTries < 40 {
            this.Configure()
            return
        }
        ; 只取消本次显示，保留外设类型，底栏再次勾选时可重新启动。
        this.Hidden := true
        this.Stop()
        SyncMonitorButtons()
        Toast.Warning(GetLang("外设显示启动失败"), 2500)
    }
    static Configure() {
        if !this.Enabled
            return
        color := SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color01"), -6)
        options := MainSoftData.PeripheralDisplayType ",0,0," color "," (MainSoftData.TriggerJoyType == "PS5" ? 1 : 0)
        for slot in ["03", "06", "07", "08", "10", "14", "15"]
            options .= "," SubStr(AppThemeUtil.ResolveColor(MainSoftData.ThemeColors, "Theme_Color" slot), -6)
        options .= "," (MainSoftData.PeripheralShowPet ? 1 : 0) "," MainSoftData.PeripheralKeyType "," this.JoySlot()
        this.Send(Map("cmd", "pet", "hidden", this.Hidden ? 1 : 0, "name", options, "scale", MainSoftData.PeripheralScale,
            "active", 0, "ready", this.ReadyId, "working", MySoftData.IsMacroWorking ? 1 : 0))
    }
}

PeripheralHostPollReady(*) => PeripheralHost._PollReady()
PeripheralHostConfirmReady(*) => PeripheralHost.ConfirmReady()
