#Requires AutoHotkey v2.0

; =================================================================
; TtsUtil — 本地文字转语音（桌宠说话）
;
; 本文件两层，职责不混：
;   class TtsEngine   DLL 宿主层。LoadLibrary、模型路径探测、全部 DllCall 都在这。
;                     契约以 Plugins\Voice\src\VoiceDll.h 的 Tts_* 为准。
;   class TtsVoice    会话编排层。负责预热、播报和停止。
;                     不持有窗口、不碰控件、不弹提示，一个 DllCall 都没有。
;
; 合成与播放都在 DLL 内部线程完成：这里只负责提交文本。
; 对话结果可在模型未就绪时使用 Windows 本地语音，普通动作仍只使用桌宠模型。
;
; 用法：
;   tts := TtsVoice()
;   tts.EnsureReady()        ; 首次调用后台加载模型，不阻塞界面
;   tts.Say("我来处理这一步")
;   tts.Stop()               ; 打断当前说话
; =================================================================

class TtsEngine {
    ; MeloTTS 中英混合（sherpa-onnx 发行版）。放在 models\tts\ 下，跨架构共享。
    static ModelName := "vits-melo-tts-zh_en"

    __New(loadDll := true) {
        this.hDll := 0
        this.lastError := ""
        arch := (A_PtrSize == 8) ? "x64" : "x86"
        this.RunDir := RmtPaths.App("Plugins\Voice\" arch)
        this.DllPath := RmtPaths.Join(this.RunDir, "VoiceDll.dll")
        this.ModelDir := RmtPaths.App("Plugins\Voice\models\tts\" TtsEngine.ModelName)
        if (loadDll)
            this._TryLoadDll()
    }

    ; 与 SttEngine 同一套加载方式：LOAD_WITH_ALTERED_SEARCH_PATH，
    ; 依赖（onnxruntime / sherpa）从 DLL 同目录解析，不维护依赖清单。
    _TryLoadDll() {
        if (this.hDll != 0)
            return true
        if (!FileExist(this.DllPath))
            return false
        try {
            this.hDll := DllCall("LoadLibraryExW", "Str", this.DllPath, "Ptr", 0, "UInt", 0x8, "Ptr")
            if (this.hDll != 0)
                return true
        } catch as e {
            this.lastError := "DLL加载失败: " (e.HasProp("Message") ? e.Message : "")
        }
        this.hDll := 0
        return false
    }

    IsDllReady() => this.hDll != 0

    ; DLL 的 ABI 版本。Tts_* 是第 4 版加的，旧 DLL 没有这些导出。
    ApiVersion() {
        if (!this.IsDllReady())
            return -1
        try
            return DllCall(this.DllPath "\Voice_ApiVersion", "CDecl Int")
        catch
            return -1
    }

    ; MeloTTS 的文件是可选的：lexicon / espeak-ng-data / dict 有就用，没有就传空。
    ; rule_fsts 决定数字、日期怎么念，缺了会把「2026」逐字读，所以按存在性拼。
    ModelFiles() {
        dir := this.ModelDir
        fsts := ""
        for name in ["phone.fst", "date.fst", "number.fst"] {
            if (!FileExist(RmtPaths.Join(dir, name)))
                continue
            fsts .= (fsts == "" ? "" : ",") RmtPaths.Join(dir, name)
        }
        return Map(
            "model", RmtPaths.Join(dir, "model.onnx"),
            "tokens", RmtPaths.Join(dir, "tokens.txt"),
            "lexicon", FileExist(RmtPaths.Join(dir, "lexicon.txt")) ? RmtPaths.Join(dir, "lexicon.txt") : "",
            "dataDir", DirExist(RmtPaths.Join(dir, "espeak-ng-data")) ? RmtPaths.Join(dir, "espeak-ng-data") : "",
            "dictDir", DirExist(RmtPaths.Join(dir, "dict")) ? RmtPaths.Join(dir, "dict") : "",
            "ruleFsts", fsts)
    }

    HasModel() {
        f := this.ModelFiles()
        return FileExist(f["model"]) && FileExist(f["tokens"])
    }

    IsReady() {
        return this.IsDllReady() && this.HasModel() && this.InitState() == 2
    }

    ; 后台加载模型（1~3 秒），立即返回。加载进度看 InitState。
    InitAsync(numThreads := 2) {
        if (!this.IsDllReady())
            return false
        if (!this.HasModel()) {
            this.lastError := "模型未安装"
            return false
        }
        if (this.InitState() == 1)
            return true
        f := this.ModelFiles()
        try {
            return DllCall(this.DllPath "\Tts_InitAsync"
                , "WStr", f["model"], "WStr", f["tokens"], "WStr", f["lexicon"]
                , "WStr", f["dataDir"], "WStr", f["dictDir"], "WStr", f["ruleFsts"]
                , "Int", numThreads, "CDecl Int") ? true : false
        } catch as e {
            this.lastError := e.Message
            return false
        }
    }

    ; 0 未开始 / 1 加载中 / 2 成功 / 3 失败
    InitState() {
        if (!this.IsDllReady())
            return 0
        try
            return DllCall(this.DllPath "\Tts_InitState", "CDecl Int")
        catch
            return 0
    }

    ; 入队即返回。sid 是 0 基说话人序号，speed 1.0 为原速。
    Speak(text, sid := 0, speed := 1.0) {
        if (!this.IsReady() || text == "")
            return false
        try {
            return DllCall(this.DllPath "\Tts_Speak", "WStr", text, "Int", sid, "Float", speed, "CDecl Int")
                ? true : false
        } catch as e {
            this.lastError := e.Message
            return false
        }
    }

    Stop() {
        if (!this.IsDllReady())
            return
        try DllCall(this.DllPath "\Tts_Stop", "CDecl")
    }

    ; 0 空闲 / 1 说话中 / 2 错误
    State() {
        if (!this.IsDllReady())
            return 0
        try
            return DllCall(this.DllPath "\Tts_GetState", "CDecl Int")
        catch
            return 0
    }

    SampleRate() {
        if (!this.IsDllReady())
            return 0
        try
            return DllCall(this.DllPath "\Tts_GetSampleRate", "CDecl Int")
        catch
            return 0
    }

    SpeakerCount() {
        if (!this.IsDllReady())
            return 1
        try
            return DllCall(this.DllPath "\Tts_GetSpeakerCount", "CDecl Int")
        catch
            return 1
    }

    ; 注意别叫 LastError：AHK 的属性名不分大小写，会和 this.lastError 撞成只读属性。
    GetLastError() {
        if (!this.IsDllReady())
            return this.lastError
        buf := Buffer(1024, 0)
        try
            DllCall(this.DllPath "\Tts_GetLastError", "Ptr", buf, "Int", 1024, "CDecl Int")
        catch
            return this.lastError
        return StrGet(buf, "UTF-8")
    }

    ; 离线合成到 wav（不占扬声器）。用于自检与配音试听。
    TestWav(text, wavPath, sid := 0, speed := 1.0) {
        if (!this.IsReady())
            return false
        try
            return DllCall(this.DllPath "\Tts_TestWav"
                , "WStr", text, "Int", sid, "Float", speed, "WStr", wavPath, "CDecl Int") ? true : false
        catch as e {
            this.lastError := e.Message
            return false
        }
    }

    Close() {
        if (!this.IsDllReady())
            return
        try DllCall(this.DllPath "\Tts_Close", "CDecl")
    }
}

; =================================================================
; 会话编排：预热、说话
; =================================================================
class TtsVoice {
    __New() {
        this.Engine := TtsEngine(false)
        this.ready := false
        this.enabled := false
        this.enabledSet := false
        this.systemVoice := 0
        this.initTries := 0
        this.initTimer := ""
    }

    ; 宿主可用：模型与 DLL 是否都齐（决定要不要显示"语音"相关入口）
    Available() {
        return this.Engine.HasModel() && this.Engine._TryLoadDll()
    }

    ; 启停总开关：关掉时立刻停止播放。
    SetEnabled(on) {
        this.enabledSet := true
        this.enabled := !!on
        if (!this.enabled) {
            this.Stop()
            return
        }
        this.EnsureReady()
    }

    ; 后台加载模型。已经加载好的直接返回；正在加载的不重复发起。
    EnsureReady() {
        if (this.ready)
            return true
        if (!this.Available())
            return false
        state := this.Engine.InitState()
        if (state == 2) {
            this.ready := true
            return true
        }
        if (state == 1)
            return false
        if (!this.Engine.InitAsync())
            return false
        ; 加载期间每 250ms 问一次状态，成功即停；失败一次就不再纠缠（避免反复加载刷日志）
        this.initTries := 0
        this.initTimer := ObjBindMethod(this, "_PollInit")
        SetTimer(this.initTimer, 250)
        return false
    }

    _PollInit(*) {
        state := this.Engine.InitState()
        if (state == 2) {
            this.ready := true
            this._StopInitTimer()
            return
        }
        if (state == 3) {
            this._StopInitTimer()
            return
        }
        this.initTries += 1
        if (this.initTries > 120)   ; 30 秒还没好，当作失败，下次再试
            this._StopInitTimer()
    }

    _StopInitTimer() {
        if (this.initTimer != "") {
            SetTimer(this.initTimer, 0)
            this.initTimer := ""
        }
    }

    IsReady() => this.ready && this.Engine.IsReady()

    IsSpeaking() {
        if this.systemVoice {
            try {
                if !this.systemVoice.WaitUntilDone(0)
                    return true
            }
        }
        return this.IsReady() && this.Engine.State() == 1
    }

    Say(text, allowSystem := false) {
        if (text == "")
            return false
        ; 首次使用读取配置，之后保留按钮或设置页指定的静音状态。
        if (!this.enabledSet)
            this.SetEnabled(this._ConfigEnabled())
        if (!this.enabled)
            return false
        if ((this.ready || this.EnsureReady()) && this.Engine.Speak(text, 0, this.Speed()))
            return true
        if !allowSystem
            return false
        ; 仅朗读当前结果，不排队等模型加载。异步、清空旧队列、按纯文本处理。
        try {
            if !this.systemVoice
                this.systemVoice := ComObject("SAPI.SpVoice")
            this.systemVoice.Rate := Round(10 * Log(this.Speed()) / Log(2))
            this.systemVoice.Speak(text, 1 | 2 | 16)
            return true
        } catch {
            this.systemVoice := 0
            return false
        }
    }

    ; 设置里「说话」的实际取值：没配置时按开处理。
    _ConfigEnabled() {
        global MainSoftData
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData))
            return true
        return !MainSoftData.HasProp("PetTtsEnabled") || MainSoftData.PetTtsEnabled
    }

    ; 语速倍数：设置里存的是百分比，没配置或越界按原速。
    Speed() {
        global MainSoftData
        if (!IsSet(MainSoftData) || !IsObject(MainSoftData) || !MainSoftData.HasProp("PetTtsSpeed"))
            return 1.0
        v := Integer(MainSoftData.PetTtsSpeed)
        if (v < 50 || v > 200)
            return 1.0
        return v / 100
    }

    Stop() {
        if this.systemVoice
            try this.systemVoice.Speak("", 1 | 2 | 16)
        if (this.Engine.IsDllReady())
            this.Engine.Stop()
    }

    Close() {
        this.Stop()
        this.systemVoice := 0
        this._StopInitTimer()
        this.Engine.Close()
    }
}

; =================================================================
; 全局单例
;
; DLL 内只有一份合成引擎、一路播放线程，界面各处共用一个 TtsVoice 即可：
; 谁要说话就 TtsVoiceShared().Say(...)，不要各自 new——两份实例会互相抢设备。
; =================================================================
TtsVoiceShared() {
    global _rmtTtsVoice
    if (!IsSet(_rmtTtsVoice) || !IsObject(_rmtTtsVoice))
        _rmtTtsVoice := TtsVoice()
    return _rmtTtsVoice
}

; 启动链末尾调用：桌宠开着就把模型在后台加载好，第一次说话不用干等。
; 模型没装时 Available() 为假，这里什么也不做。
PetVoiceWarmup() {
    global MainSoftData
    if (!PetHost.Enabled)
        return
    ; 静音时只同步开关，不加载语音 DLL。启用时由 EnsureReady 检查模型。
    TtsVoiceShared().SetEnabled(!MainSoftData.HasProp("PetTtsEnabled") || MainSoftData.PetTtsEnabled)
}
