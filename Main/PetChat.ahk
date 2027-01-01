#Requires AutoHotkey v2.0
; 唤醒词启动连续对话。开启语音打断时，播报期间也采集近端人声。
class PetChat {
    static Monitoring := false
    static Continuous := false
    static Pages := []
    static PageUntil := 0
    static Spoken := false
    static ReplyPhase := ""
    static LastPage := ""
    static State := "idle"
    static Voice := 0
    static Heard := ""
    static HeardAt := 0
    static StartedAt := 0
    static History := []
    static HistoryLimit := 12
    static RequestId := 0

    ; 说完判定：字数停住这么久就当这句完了；最长不超 15 秒，空场 8 秒放弃
    static SilentMs := 900
    static ListenLimit := 15000
    static EmptyLimit := 8000

    ; 唤醒词走 KWS 关键词集，两段叠字比单喊名字更抗误触
    static WakeWords := ["小兔小兔", "若小兔"]
    ; 麦克风借出状态：true = 唤醒词监听被扣着，会话结束且播报停止后才还
    static MicHold := false

    ; 只匹配用户主动提交给桌宠的短句。限定完整分句，避免把问题、否定句或操作指令当成实况。
    static ContextFor(text) {
        static phrases := [
            ["SaluteHi", "早安|早上好|早啊|早呀|good morning|guten morgen|bonjour|buenos días|buongiorno|günaydın"],
            ["HomeAgain", "我回[来來]了|我到家了|i(?: am|['’]m) (?:back|home)|ich bin wieder da|je suis de retour|ya volví|sono tornat[oa]|eve geldim"],
            ["Farewell", "再[见見]|拜拜|我出[门門]了|bye(?: bye)?|goodbye|tschüss|au revoir|adiós|arrivederci|hoşça kal"],
            ["Grateful", "[谢謝][谢謝](?:你)?|多[谢謝]|thank you|thanks|danke|merci|gracias|grazie|teşekkürler"],
            ["Compliment", "你(?:真|好|太)棒了?|做得好|well done|good job|gut gemacht|bravo|bien hecho|ottimo lavoro|aferin"],
            ["RootFor", "(?:[给給]我)?加油|[为為]我打[气氣]|cheer me on|feuer mich an|encourage-moi|dame ánimos|fammi il tifo|bana destek ol"],
            ["BlueMood", "我(?:有[点點]|很|好)?(?:[难難][过過]|不[开開]心|[伤傷]心)|i(?: am|['’]m) sad|ich bin traurig|je suis triste|estoy triste|sono triste|üzgünüm"],
            ["BirthdayWish", "(?:是)?我(?:的)?生日|我[过過]生日|生日快[乐樂]|happy birthday|it(?: is|['’]s) my birthday|alles gute zum geburtstag|joyeux anniversaire|feliz cumpleaños|buon compleanno|doğum günün kutlu olsun"],
            ["Thirsty", "我(?:口|好|很|有[点點])?渴了?|我想喝水|i(?: am|['’]m) thirsty|ich habe durst|j’ai soif|j'ai soif|tengo sed|ho sete|susadım"],
            ["SleepWell", "晚安|我去睡[觉覺]了|good ?night|gute nacht|bonne nuit|buenas noches|buonanotte|iyi geceler"],
            ["Sick", "(?:我)?(?:好像|有[点點]|好像有[点點])?(?:感冒|着凉|著涼)(?:了)?(?:怎么[办辦]|怎麼辦)?|i (?:have|caught) a cold|ich bin erkältet|je suis enrhumée?|estoy resfriad[oa]|ho il raffreddore|üşüttüm"],
            ["Hungry", "(?:我)?(?:肚子)?(?:好|很|有[点點]|太|快|真)?[饿餓](?:了|[坏壞]了|死了)?|i(?: am|['’]m) (?:so |very )?hungry|ich habe hunger|j['’]ai faim|tengo hambre|ho fame|açım"],
            ["Snow", "(?:正在|在|[开開]始|又)?下(?:起了?|着|著)?[大中小暴]?雪了?|it(?: is|['’]s) snowing|es schneit|il neige|nieva|nevica|kar yağıyor"],
            ["Rain", "(?:正在|在|[开開]始|又)?下(?:起了?|着|著)?[大中小暴雷陣阵]*雨了?|it(?: is|['’]s) raining|es regnet|il pleut|llueve|piove|yağmur yağıyor"],
            ["Cold", "(?:天气|天氣|天|我)?(?:好|很|太|真|有[点點])?冷(?:了|死了)?|it(?: is|['’]s) (?:very |so )?cold|es ist kalt|il fait froid|hace frío|fa freddo|hava soğuk"],
            ["Hot", "(?:天气|天氣|天|我)?(?:好|很|太|真|有[点點])?[热熱](?:了|死了)?|it(?: is|['’]s) (?:very |so )?hot|es ist heiß|il fait chaud|hace calor|fa caldo|hava sıcak"],
            ["Sunny", "(?:是?晴天|天晴|放晴|出太[阳陽]|[阳陽]光明媚|[艳艷]阳高照)了?|it(?: is|['’]s) sunny|es ist sonnig|il fait beau|hace sol|c['’]è il sole|hava güneşli"]
        ]
        if StrLen(text) > 128
            return ""
        ; 多个独立陈述以最新一项为准，输入法和听写都可能带末尾标点。
        result := ""
        for part in StrSplit(text, ["，", "。", "！", "!", ",", ".", "、"]) {
            part := Trim(part, " " Chr(9) Chr(10) Chr(13) Chr(0x3000))
            if part == ""
                continue
            for pair in phrases {
                if RegExMatch(part, "i)^(?:今天|现在|現在|外面|窗外|这里|這裡){0,2}(?:" pair[2] ")[啊呀啦呢哦哎~～]*$") {
                    result := pair[1]
                    break
                }
            }
        }
        return result
    }

    static ReactTo(text) {
        if !PetHost.Enabled || PetHost.Hidden || !MainSoftData.PetAnimationFrequency
            return
        if tag := this.ContextFor(text)
            PetHost.Send(Map("cmd", "context", "context", tag))
    }

    ; ===== 唤醒 =====

    ; 唤醒词集：只跟桌宠开关走，配置里给了自定义词就用配置的
    static WakeKeywords() {
        global MainSoftData
        if (!PetHost.Enabled)
            return []
        if (MainSoftData.HasProp("PetWake") && !MainSoftData.PetWake)
            return []
        if (MainSoftData.HasProp("PetWakeWords") && Trim(MainSoftData.PetWakeWords) != "") {
            out := []
            for part in StrSplit(MainSoftData.PetWakeWords, ",")
                if (Trim(part) != "")
                    out.Push(Trim(part))
            if (out.Length)
                return out
        }
        return this.WakeWords
    }

    ; 断句与听音上限跟着设置走；没配置时用类默认值。
    static SilentThreshold() {
        global MainSoftData
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData) || !MainSoftData.HasProp("PetSilentMs"))
            return this.SilentMs
        v := Integer(MainSoftData.PetSilentMs)
        return (v >= 300 && v <= 3000) ? v : this.SilentMs
    }

    static ListenLimitMs() {
        global MainSoftData
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData) || !MainSoftData.HasProp("PetListenMs"))
            return this.ListenLimit
        v := Integer(MainSoftData.PetListenMs)
        return (v >= 3000 && v <= 60000) ? v : this.ListenLimit
    }

    static Wake() {
        if (this.State != "idle" || this.MicHold || PetChatPopup.Dictating())
            return this._WakeRefused(this.State)
        if (PetHost.Hidden || !PetHost.IsAlive())
            return this._WakeRefused("宿主未运行")
        if (TtsVoiceShared().IsSpeaking())
            return this._WakeRefused("正在播报")
        return this._Listen()
    }

    static _WakeRefused(why) {
        try RMTLogDiag("桌宠唤醒", "唤醒词命中但未开麦：" why)
        return false
    }

    ; ===== 对外的口子 =====

    static IsBusy() => this.State != "idle"

    static Abort() {
        this.RequestId += 1
        if (this.State == "thinking" && PetChatPopup.FromWake && PetChatPopup.Tab) {
            this.State := "idle"
            this._Bubble("", 3000, "", false, "VoiceCancel")
            try MyMainWin._AiCancelFromUser(PetChatPopup.Tab)
        }
        this.Monitoring := false
        if (this.Voice) {
            this.Voice.CancelWait()
            this.Voice.Stop(false)
        }
        global _rmtTtsVoice
        if (IsSet(_rmtTtsVoice) && IsObject(_rmtTtsVoice))
            try _rmtTtsVoice.Stop()
        if this.IsBusy() {
            chat := this.State == "speaking" && (this.ReplyPhase == "Answer" || this.ReplyPhase == "ChatCancel")
            this._Bubble("", 3000, "", false, chat ? "ChatCancel" : "VoiceCancel")
        }
        this._End(false)
    }

    static Close() {
        this.Abort()
        if (this.Voice)
            try this.Voice.Close()
        this.Voice := 0
        SetTimer(PetChatTick, 0)
    }

    ; ===== 听 =====

    static _Listen(follow := false) {
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin._AiAnyBusy()) {
            Toast.Info(GetLang("正在等待上一条回复…"))
            return false
        }
        if (!SttStreamModelOnDisk(SttEngine.DefaultLanguage())) {
            this._End()
            Toast.Warning(GetLang("识别模型未就绪，请先下载模型"), 2500)
            return false
        }
        if (!this.Voice) {
            this.Voice := VoiceInput()
            this.Voice.OnState := (state) => (state == "recording" ? PetChat._Recording() : 0)
            this.Voice.OnText := (t) => PetChat._OnHeard(t)
            this.Voice.OnNotify := (k, d) => PetChat._OnMicNotify(k, d)
        }
        this.Voice.deviceId := PetMicrophones.Current()
        this.Heard := ""
        this.HeardAt := A_TickCount
        this.StartedAt := A_TickCount
        this.Continuous := true
        this.State := follow ? "followup" : "listening"
        ; 开麦之前先让唤醒词监听让路：声卡只有一路，两边同时开会互相抢
        this._TakeMic()
        started := false
        try started := this.Voice.Start(false)
        catch as e {
            try RMTLogDiag("桌宠语音", "麦克风启动失败：" e.Message, RMT_LV_WARN)
            Toast.Warning(GetLang("麦克风不可用，请检查权限或设备占用"), 2500)
        }
        if !started {
            this._End()
            return false
        }
        SetTimer(PetChatTick, 100)
        return true
    }

    static _Bubble(text, ms := 3000, hint := "", reply := false, phase := "") {
        msg := Map("cmd", "say", "text", text, "ms", ms, "hint", hint, "reply", reply ? 1 : 0)
        if phase == ""
            PetHost.Send(msg)
        else
            PetHost.Signal(phase, msg)
    }

    static _Recording(barge := false) {
        this.StartedAt := A_TickCount
        if (this.State == "followup")
            this._Bubble(this.LastPage, this.EmptyLimit, GetLang("可以继续说…"), true, "Follow")
        else
            this._Bubble(GetLang("正在听你说…"), this.ListenLimitMs(), "", false, barge ? "Hear" : "Wake")
    }

    ; 实时文本：边听边把字挂在气泡上，用户能看出她听到了什么
    static _OnHeard(text) {
        if (this.Monitoring)
            this._CheckBarge()
        if (this.State != "listening" && this.State != "followup")
            return
        text := Trim(text)
        if (text == "" || text == this.Heard)
            return
        if (this.State == "followup") {
            this.StartedAt := A_TickCount
            this.State := "listening"
        }
        first := this.Heard == ""
        this.Heard := text
        this.HeardAt := A_TickCount
        ; 气泡底下挂一行小字标出这是用户说的话：她的回复没有这一行，一眼分得清
        this._Bubble(this._Split(text).Pop(), 5000, GetLang("正在听你说…"), false, first ? "Hear" : "")
    }

    static _OnMicNotify(key, detail := "") {
        switch key {
            case "loading":
                PetHost.Send(Map("cmd", "say", "text", GetLang("语音模型加载中"), "ms", 3000))
            case "loadFailed", "startFailed":
                this._End()
                Toast.Warning(key == "startFailed" ? GetLang("麦克风不可用，请检查权限或设备占用")
                    : GetLang("语音模型加载失败，请重试"), 2500)
        }
    }

    ; 收尾：Stop(true) 会在里面把最终文本回抛给 _OnHeard，
    ; 所以这里取 this.Heard 拿到的已经是落定后的整句。
    static _StopMic() {
        if (this.Voice.IsWaiting())
            return this.Abort()
        SetTimer(PetChatTick, 0)
        this.Voice.Stop(true)
        text := Trim(this.Heard)
        if (text == "")
            return this.Abort()
        this._BeginThink(text)
    }

    ; ===== 想 =====

    static _BeginThink(text) {
        this.State := "thinking"
        this.StartedAt := A_TickCount
        this.Heard := text
        this._Bubble(GetLang("正在思考…"), 60000, "", false, "Think")
        this.RequestId += 1
        if !MainWinHwndReady() {
            RefreshGui()
            WaitMainWinReady(ObjBindMethod(this, "_SendTask", this.RequestId))
            return
        }
        this._SendTask(this.RequestId)
    }

    ; 与手动对话共用工具、权限和目标宏。主窗恢复期间已停止的指令不能补发。
    static _SendTask(id) {
        if this.State != "thinking" || id != this.RequestId
            return
        try {
            if MainWinHwndReady() && MyMainWin.SendPetChat(this.Heard, true)
                return
        } catch as e {
            try RMTLogDiag("桌宠语音", "任务启动失败：" e.Message, RMT_LV_WARN)
        }
        if this.State == "thinking" && id == this.RequestId
            this._Say(GetLang("模型暂时用不了，先不聊了"), false, "VoiceCancel")
    }

    static TaskFinished(reply, success, fromWake, showResult := true) {
        if fromWake && this.State != "thinking"
            return
        if !PetHost.Enabled || reply == "" {
            this._Bubble("", 3000, "", false, fromWake ? "VoiceCancel" : "ChatCancel")
            return this._End(false)
        }
        if fromWake && success {
            this.History.Push(Map("role", "user", "content", this.Heard))
            this.History.Push(Map("role", "assistant", "content", reply))
            while this.History.Length > this.HistoryLimit
                this.History.RemoveAt(1)
        }
        spoken := this._PetReply(reply)
        ; 工具停止说明仍按原有逻辑显示、朗读和追问，只取消本轮动画。
        valid := success && spoken != ""
        if valid && showResult
            phase := fromWake ? "Speak" : "Answer"
        else
            phase := fromWake ? "VoiceCancel" : "ChatCancel"
        this._Say(spoken != "" ? spoken : GetLang("这个我没答上来"), fromWake && valid, phase)
    }

    ; ===== 定时器 =====

    static _Tick() {
        switch this.State {
            case "listening", "followup":
                this._TickListen()
            case "speaking":
                this._TickSpeak()
            default:
                SetTimer(PetChatTick, 0)
        }
    }

    static _TickListen() {
        if (this.Voice.IsWaiting())
            return
        if (!this.Voice.IsRecording())
            return this._End()

        now := A_TickCount
        if (this.State == "followup") {
            if (now - this.StartedAt >= this.EmptyLimit)
                this.Abort()
            return
        }
        if (this.Heard != "" && now - this.HeardAt >= this.SilentThreshold())
            return this._StopMic()
        if (this.Heard == "" && now - this.StartedAt >= this.EmptyLimit)
            return this.Abort()
        if (now - this.StartedAt >= this.ListenLimitMs())
            return this._StopMic()
    }

    static _PetReply(text) {
        text := RegExReplace(Trim(text), "s)`r?`n+", " ")
        text := RegExReplace(text, "\[([^\]]+)\]\([^)]+\)", "$1")
        text := RegExReplace(text, "[#*_`>|]", "")
        text := Trim(RegExReplace(text, "\s+", " "))
        ; 短回复完整保留。过长时优先取完整首句，否则为省略号留出 UTF-8 空间。
        if StrPut(text, "UTF-8") <= 96
            return text
        if RegExMatch(text, "^.+?(?:[。！？!?]|\.(?=\s|$))", &sentence) && StrPut(sentence[0], "UTF-8") <= 96
            return sentence[0]
        n := Min(92, StrLen(text))
        while n && ((Ord(SubStr(text, n, 1)) >> 10 == 54) || StrPut(SubStr(text, 1, n), "UTF-8") > 93)
            n--
        return RTrim(SubStr(text, 1, n)) "…"
    }

    ; 宿主 SAY_LEN 为 96 字节，保留结尾零。优先在标点或空格处分段。
    static _Split(text) {
        pages := []
        while (text != "") {
            n := Min(95, StrLen(text))
            while (StrPut(SubStr(text, 1, n), "UTF-8") > 96 || (Ord(SubStr(text, n, 1)) >> 10 == 54))
                n--
            if (n < StrLen(text) && RegExMatch(SubStr(text, 1, n), "^.+[。！？.!?，,、；;\s]", &m))
                n := m.Len
            pages.Push(SubStr(text, 1, n))
            text := SubStr(text, n + 1)
        }
        return pages
    }

    static _Say(text, success := true, phase := "Speak") {
        this.State := "speaking"
        this.ReplyPhase := phase
        this.Continuous := this.Continuous && success
        this.BargeTried := false
        this.Pages := this._Split(text)
        this.Spoken := false
        this.PageUntil := 0
        SetTimer(PetChatTick, 100)
        this._TickSpeak()
    }

    static _StartBarge() {
        global MainSoftData
        if (!MainSoftData.HasProp("PetBarge") || !MainSoftData.PetBarge || !this.Voice)
            return
        try this.Monitoring := this.Voice.StartBarge()
        if (!this.Monitoring)
            try RMTLogDiag("桌宠语音", "语音打断不可用，请检查语音扩展、模型和麦克风占用")
    }

    static StopBarge() {
        if (!this.Monitoring)
            return
        this.Monitoring := false
        this.Voice.Stop(false)
    }

    static _CheckBarge() {
        state := 0
        try state := this.Voice.BargeState()
        if (state <= 0) {
            this.StopBarge()
            return false
        }
        if (state != 2)
            return false
        this.Monitoring := false
        this.State := "listening"
        this.Heard := ""
        this.Pages := []
        this.Spoken := false
        TtsVoiceShared().Stop()
        this._Recording(true)
        return true
    }

    static _TickSpeak() {
        if (this.Monitoring && !TtsVoiceShared().enabled)
            this.StopBarge()
        if (this.Monitoring && this._CheckBarge())
            return
        if (this.Spoken && TtsVoiceShared().IsSpeaking()) {
            if (A_TickCount - this.StartedAt >= 60000)
                return this.Abort()
            this.PageUntil := A_TickCount + 300
            return
        }
        if (A_TickCount < this.PageUntil)
            return
        if (!this.Pages.Length) {
            this.StopBarge()
            if (this.Continuous && this.WakeKeywords().Length)
                return this._Listen(true)
            return this._End()
        }
        this.LastPage := this.Pages.RemoveAt(1)
        ms := 1800 + StrLen(this.LastPage) * 110
        this._Bubble(this.LastPage, ms, "", true, this.BargeTried ? "" : this.ReplyPhase)
        this.StartedAt := A_TickCount
        this.Spoken := false
        if (!this.BargeTried) {
            this.BargeTried := true
            if (this.Continuous && TtsVoiceShared().IsReady() && TtsVoiceShared().enabled)
                this._StartBarge()
        }
        try this.Spoken := TtsVoiceShared().Say(this.LastPage, true)
        if (!this.Spoken)
            this.StopBarge()
        if (!this.Spoken && !this.Pages.Length && this.Continuous)
            ms := 0
        this.PageUntil := A_TickCount + (this.Spoken ? 300 : ms)
    }

    static _End(notify := true) {
        SetTimer(PetChatTick, 0)
        this.StopBarge()
        if notify && this.State != "idle" {
            if this.State != "speaking"
                PetHost.Signal("VoiceCancel")
            else if this.ReplyPhase == "Speak"
                PetHost.Signal("Spoken")
        }
        this.State := "idle"
        this.LastPage := ""
        this.Continuous := false
        this.History := []
        this.Pages := []
        this.Heard := ""
        this._ReleaseMic()
    }

    static _ReleaseMic() {
        if (this.MicHold) {
            this.MicHold := false
            try InitVoiceEngine().Resume()
        }
    }

    static _TakeMic() {
        if (this.MicHold)
            return
        this.MicHold := true
        try InitVoiceEngine().Suspend()
    }
}

PetChatTick(*) {
    PetChat._Tick()
}
