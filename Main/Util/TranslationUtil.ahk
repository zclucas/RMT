#Requires AutoHotkey v2.0

; 字幕只保留采集、识别和显示配置。翻译进程按段读取翻译模块的设置。
global _tcFontSize := 16
global _tcAudioSource := "system"
global _tcOverlay := 0, _tcTranslator := 0, _tcOverlayVisible := false

SubtitleLanguages() {
    codes := []
    for code in SttEngine.LanguageModels {
        if (SttEngine.ModelLanguage(code) == code)
            codes.Push(code)
    }
    codes.Push("whisper")
    return codes
}

SubtitleLanguage() {
    global SettingFile, SettingSection
    code := CfgRead(SettingFile, SettingSection, "LiveSubtitleLanguage", "")
    return (code == "whisper" || SttEngine.LanguageModels.Has(code)) ? SttEngine.ModelLanguage(code)
        : SttEngine.ModelLanguage(SttEngine.DefaultLanguage())
}

SetSubtitleLanguage(index) {
    global SettingFile, SettingSection
    codes := SubtitleLanguages()
    if codes.Has(index)
        CfgWrite(codes[index], SettingFile, SettingSection, "LiveSubtitleLanguage")
}

LoadLiveSubtitleSettings() {
    global _tcFontSize, _tcAudioSource, SettingFile, SettingSection
    size := CfgRead(SettingFile, SettingSection, "LiveSubtitleFontSize", 16)
    _tcFontSize := IsInteger(size) ? Min(36, Max(10, Integer(size))) : 16
    _tcAudioSource := CfgRead(SettingFile, SettingSection, "LiveSubtitleAudioSource", "system")
}

ApplyLiveSubtitleSettings(fontSize := unset, audioSource := unset) {
    global _tcFontSize, _tcAudioSource, SettingFile, SettingSection
    if IsSet(fontSize) && IsInteger(fontSize) {
        _tcFontSize := Min(36, Max(10, Integer(fontSize)))
        CfgWrite(_tcFontSize, SettingFile, SettingSection, "LiveSubtitleFontSize")
    }
    if IsSet(audioSource) {
        _tcAudioSource := audioSource
        CfgWrite(audioSource, SettingFile, SettingSection, "LiveSubtitleAudioSource")
    }
}

SubtitleBinDir() {
    dir := RmtPaths.Script("Plugins\LiveSubtitle\bin")
    return !A_IsCompiled && A_PtrSize == 4 ? RmtPaths.Join(dir, "x86") : dir
}

SubtitleRunning(child) => IsObject(child) && DllCall("WaitForSingleObject", "Ptr", child.handle, "UInt", 0) == 258

CheckSubtitleProcess() {
    global _tcOverlay, _tcTranslator, _tcOverlayVisible
    if (!SubtitleRunning(_tcOverlay) || !SubtitleRunning(_tcTranslator)) {
        failed := !_tcOverlayVisible || SubtitleRunning(_tcOverlay)
        ShutdownTranslationCore()
        if failed
            RmtDialog.Info(GetLang("字幕启动失败，请检查模型、组件和音频设备。"), GetLang("实时字幕"))
        return
    }
    if (!_tcOverlayVisible && WinExist("ahk_class RMTLiveSubtitleWindow ahk_pid " _tcOverlay.pid)) {
        _tcOverlayVisible := true
        SetTimer(CheckSubtitleProcess, 1000)
        RMTLogPlugin("LiveSubtitle", "实时字幕已启动", RMT_LV_INFO)
    }
}

ToggleSubtitleOverlay(*) {
    try StartOrStopSubtitle()
    finally SyncToolStates()
}

StartOrStopSubtitle() {
    global _tcOverlay, _tcTranslator, _tcFontSize, _tcAudioSource, SettingFile
    if IsObject(_tcOverlay) {
        ShutdownTranslationCore()
        return
    }
    LoadLiveSubtitleSettings()
    try {
        ; LiveSubtitle → TranslationCore → whisper → ggml-cpu 静态依赖此接口。
        if !DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandle", "Str", "kernel32.dll", "Ptr"),
            "AStr", "SetThreadInformation", "Ptr") {
            RmtDialog.Info(Format(GetLang("当前 Windows 版本缺少 {} 所需的系统接口。"), GetLang("实时字幕")), GetLang("实时字幕"))
            return
        }
        dir := SubtitleBinDir()
        for name in ["LiveSubtitle.exe", "TranslationCore.dll", "whisper.dll", "ggml.dll", "ggml-base.dll", "ggml-cpu.dll"] {
            if (!FileExist(RmtPaths.Join(dir, name)) || !FileGetSize(RmtPaths.Join(dir, name))) {
                RmtDialog.Info(Format(GetLang("字幕组件缺失或损坏，请重新解压发行包。{}"), name), GetLang("实时字幕"))
                return
            }
        }
        exePath := RmtPaths.Join(dir, "LiveSubtitle.exe")
        language := SubtitleLanguage()
        if (language == "whisper") {
            if (!RmtExtensionCatalog.SubtitleReady(true)) {
                if FileExist(RmtExtensionCatalog.SubtitlePath()) {
                    message := GetLang("Whisper Base 语音识别模型已损坏，是否重新下载（约 141 MB）？")
                    action := GetLang("重新下载")
                } else {
                    message := GetLang("实时字幕需要 Whisper Base 语音识别模型，是否立即下载（约 141 MB）？")
                    action := GetLang("立即下载")
                }
                origin := {}
                if (RmtDialog.Choose(message, GetLang("实时字幕"), [action, GetLang("取消")], 0, 0, 1, origin) == 1)
                    RmtExtensionCatalog.Activate("subtitle", false, origin)
                return
            }
            asr := ' --asr-model "' RmtExtensionCatalog.SubtitlePath() '"'
        } else {
            stt := InitSttEngine()
            if !stt.IsStreamModelReady(language) {
                Toast.Warning(GetLang("识别模型未就绪，请先下载模型"), 2500)
                RmtExtensionCatalog.Activate("stt:" language)
                return
            }
            runtime := RmtPaths.Join(stt.RunDir, "sherpa-onnx-c-api.dll")
            if !FileExist(runtime)
                throw Error(Format(GetLang("字幕组件缺失或损坏，请重新解压发行包。{}"), runtime))
            asr := ' --online "' runtime '"'
            for path in stt._StreamFiles(language)
                asr .= ' "' path '"'
        }
        settings := TranslateCommand.Settings()
        if TranslateCommand.IsLocal(settings.Engine) {
            if (A_PtrSize == 4)
                throw Error(GetLang("翻译组件仅支持 64 位"))
            if !TranslateEngine.Available()
                throw Error(GetLang("翻译组件缺失，请先编译 Plugins\Translate"))
            model := TranslateCommand.EngineModels[settings.Engine]
            if !TranslateEngine.HasModel(model) {
                TranslateGui._PromptModelDownload(model)
                return
            }
        }
        Cfg_FlushFile(SettingFile)
        audio := _tcAudioSource == "mic" ? 1 : (_tcAudioSource == "both" ? 2 : 0)
        cmd := '"' exePath '" --audio ' audio ' --font-size ' _tcFontSize asr
        cmd .= TranslateCommand.IsLocal(settings.Engine) ? " --stream --rmt" : " --rmt"
        memory := SharedMemory(SubtitleTranslationSlot.Size)
        _tcOverlay := LaunchWithHandles(exePath, cmd, exePath, memory.hMap)
        _tcTranslator := LaunchWorkerProcess("--subtitle-translate", memory.hMap, _tcOverlay.handle)
        SetTimer(CheckSubtitleProcess, 200)
    } catch as e {
        ShutdownTranslationCore()
        RMTLogPlugin("LiveSubtitle", e.Message, RMT_LV_ERROR)
        RmtDialog.Info(e.Message, GetLang("实时字幕"))
    }
}

ShutdownTranslationCore(*) {
    global _tcOverlay, _tcTranslator, _tcOverlayVisible
    SetTimer(CheckSubtitleProcess, 0)
    _tcOverlayVisible := false
    if SubtitleRunning(_tcOverlay)
        try WinClose("ahk_class RMTLiveSubtitleWindow ahk_pid " _tcOverlay.pid)
    ; 采集退出后翻译进程自行结束。超时时只终止本次创建的进程，避免 PID 复用。
    for child in [_tcOverlay, _tcTranslator] {
        if !IsObject(child)
            continue
        if (DllCall("WaitForSingleObject", "Ptr", child.handle, "UInt", 1000) == 258)
            DllCall("TerminateProcess", "Ptr", child.handle, "UInt", 1)
        CloseHandle(child.handle)
    }
    _tcOverlay := 0, _tcTranslator := 0
    SyncToolStates()
}

; 截图、图片和文本翻译共用一个空闲进程。运行中的请求由发起窗口独占。
class ToolTranslationWorker {
    static spare := 0
    static liveCount := 0
    static expiry := ObjBindMethod(ToolTranslationWorker, "Expire")
    child := 0
    signal := 0
    timer := 0

    __New() {
        this.channel := PreviewTranslationChannel()
        this.signal := DllCall("CreateEventW", "Ptr", 0, "Int", false, "Int", false, "Ptr", 0, "Ptr")
        if (!this.signal)
            throw OSError()
        try {
            this.child := LaunchWorkerProcess("--preview-translate", this.channel.hMap, this.signal)
            ToolTranslationWorker.liveCount++
        } catch as err {
            CloseHandle(this.signal)
            throw err
        }
    }

    static WarmUp() {
        ; 其他窗口仍在翻译时不重复预加载，避免选图期间多驻留一份模型。
        try {
            if (!this.liveCount && A_PtrSize == 8 && TranslateCommand.IsLocal(TranslateCommand.Settings().Engine))
                ToolTranslationWorker().Release()
        }
    }

    static Acquire() {
        worker := this.spare
        if (worker) {
            this.spare := 0
            SetTimer(this.expiry, 0)
            if (worker.Alive())
                return worker
            worker.Close()
        }
        return ToolTranslationWorker()
    }

    static Expire() {
        worker := this.spare
        this.spare := 0
        if (worker)
            worker.Close()
    }

    Alive() => this.child && DllCall("WaitForSingleObject", "Ptr", this.child.handle, "UInt", 0) == 258

    Start(text, target, custom, callback) {
        timeout := TranslateCommand.TimeoutMs()
        payload := JSON.stringify({text:text, target:target, custom:custom, timeout:timeout}, 0)
        this.channel.Send(PreviewTranslationChannel.Request, payload)
        if (!DllCall("SetEvent", "Ptr", this.signal))
            throw OSError()
        this.timer := this.Poll.Bind(this, DllCall("GetTickCount64", "Int64") + timeout, callback)
        SetTimer(this.timer, 15)
    }

    Poll(deadline, callback) {
        Critical("On")
        if (!this.timer)
            return
        state := this.channel.State
        if (state == PreviewTranslationChannel.Request) {
            alive := this.Alive()
            if (alive && DllCall("GetTickCount64", "Int64") < deadline)
                return
            this.Close()
            callback.Call("", false, Error(alive ? GetLang("请求超时") : GetLang("请求失败")))
            return
        }
        SetTimer(this.timer, 0)
        this.timer := 0
        result := this.channel.Read()
        this.Release()
        if (state == PreviewTranslationChannel.Failed)
            callback.Call("", false, Error(result))
        else
            callback.Call(result, state == PreviewTranslationChannel.Partial, "")
    }

    Release() {
        if (ToolTranslationWorker.spare) {
            this.Close()
            return
        }
        ; 空闲时只保留模型，清空共享区里的原文和译文。
        DllCall("ntdll\RtlZeroMemory", "Ptr", this.channel.ptr, "UPtr", this.channel.size)
        ToolTranslationWorker.spare := this
        SetTimer(ToolTranslationWorker.expiry, -60000)
    }

    Close() {
        if (this.timer)
            SetTimer(this.timer, 0)
        this.timer := 0
        if (!this.child)
            return
        busy := this.channel.State == PreviewTranslationChannel.Request
        this.channel.State := PreviewTranslationChannel.Stop
        if (busy)
            DllCall("TerminateProcess", "Ptr", this.child.handle, "UInt", 1)
        else
            DllCall("SetEvent", "Ptr", this.signal)
        CloseHandle(this.child.handle)
        ToolTranslationWorker.liveCount--
        CloseHandle(this.signal)
        this.child := 0
        this.channel := 0
    }
}
