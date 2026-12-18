; ============================================================================
; TranslationUtil.ahk - TranslationCore 与实时字幕悬浮窗集成管理
; ============================================================================

global MyTranslationCore := ""
global MySubtitleOverlay := ""
global _tcOverlayVisible := false
global _tcSubtitlePid := 0
global _tcCurrentEngine := TranslationCoreClient.ENGINE_LOCAL
global _tcEndpoint := "http://127.0.0.1:8080/v1/chat/completions"
global _tcApiKey := ""
global _tcModel := "qwen2.5-0.5b-instruct"
global _tcFontSize := 16
global _tcTargetLang := "zh-TW"
global _tcAudioSource := "system"
global _tcSettingsLoaded := false

LoadLiveSubtitleSettings() {
    global _tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel, _tcFontSize, _tcTargetLang, _tcAudioSource, _tcSettingsLoaded
    global SettingFile, SettingSection
    if (_tcSettingsLoaded || !IsSet(SettingFile) || SettingFile = "")
        return
    try {
        _tcCurrentEngine := Integer(CfgRead(SettingFile, SettingSection, "LiveSubtitleEngine", TranslationCoreClient.ENGINE_LOCAL))
        _tcEndpoint := CfgRead(SettingFile, SettingSection, "LiveSubtitleEndpoint", "http://127.0.0.1:8080/v1/chat/completions")
        _tcApiKey := CfgRead(SettingFile, SettingSection, "LiveSubtitleApiKey", "")
        _tcModel := CfgRead(SettingFile, SettingSection, "LiveSubtitleModel", "qwen2.5-0.5b-instruct")
        _tcFontSize := Integer(CfgRead(SettingFile, SettingSection, "LiveSubtitleFontSize", 16))
        _tcTargetLang := CfgRead(SettingFile, SettingSection, "LiveSubtitleTargetLang", "zh-TW")
        _tcAudioSource := CfgRead(SettingFile, SettingSection, "LiveSubtitleAudioSource", "system")
        _tcSettingsLoaded := true
    } catch {
    }
}

EnsureTranslationCore() {
    global MyTranslationCore, _tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel
    LoadLiveSubtitleSettings()
    if (IsObject(MyTranslationCore))
        return true
    try {
        dllPath := RmtPaths.Join(SubtitleBinDir(), "TranslationCore.dll")
        if !FileExist(dllPath)
            return false
        client := TranslationCoreClient(dllPath)
        status := client.Initialize()
        if (status != TranslationCoreClient.STATUS_OK && status != TranslationCoreClient.STATUS_ALREADY_INITIALIZED) {
            RMTLogSys(RMT_LV_ERROR, "TranslationCore", "初始化失败, status=" status)
            RmtDialog.Info("TranslationCore 初始化失败 (status=" status ")", GetLang("实时字幕"))
            return false
        }
        client.ConfigureEngine(_tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel)
        MyTranslationCore := client
        RMTLogSys(RMT_LV_INFO, "TranslationCore", "引擎已初始化, engine=" _tcCurrentEngine)
        return true
    } catch as e {
        RMTLogSys(RMT_LV_ERROR, "TranslationCore", "加载或初始化异常: " e.Message)
        RmtDialog.Info(e.Message, GetLang("实时字幕"))
        return false
    }
}

_PollTranslationResults() {
    global MyTranslationCore, _tcOverlayVisible
    if (_tcOverlayVisible && IsObject(MyTranslationCore)) {
        try MyTranslationCore.PollResults(_OnTranslationResult)
    }
}

_OnTranslationResult(result) {
    global MySubtitleOverlay
    if (IsObject(MySubtitleOverlay)) {
        if (result.translatedText != "") {
            try MySubtitleOverlay.AddSubtitle(result.translatedText, result.sourceText)
        } else if (result.sourceText != "") {
            try MySubtitleOverlay.AddSubtitle("[原文] " result.sourceText, result.errorMessage)
        }
    }
}

SubtitleBinDir() {
    dir := RmtPaths.Script("Plugins\LiveSubtitle\bin")
    return !A_IsCompiled && A_PtrSize == 4 ? RmtPaths.Join(dir, "x86") : dir
}

; 只在子进程完成模型加载和音频初始化并显示窗口后标记成功。
CheckSubtitleProcess() {
    global _tcSubtitlePid, _tcOverlayVisible
    if (!_tcSubtitlePid) {
        SetTimer(CheckSubtitleProcess, 0)
        return
    }
    if (!ProcessExist(_tcSubtitlePid)) {
        SetTimer(CheckSubtitleProcess, 0)
        _tcSubtitlePid := 0
        _tcOverlayVisible := false
        RmtDialog.Info(GetLang("字幕启动失败，请检查模型、组件和音频设备。"), GetLang("实时字幕"))
    } else if ((hwnd := WinExist("ahk_class RMTLiveSubtitleWindow ahk_pid " _tcSubtitlePid))
        && DllCall("User32\IsWindowVisible", "Ptr", hwnd, "Int")) {
        SetTimer(CheckSubtitleProcess, 0)
        _tcOverlayVisible := true
        RMTLogPlugin("LiveSubtitle", "实时字幕悬浮窗已显示 (PID=" _tcSubtitlePid ")", RMT_LV_INFO)
    }
}

ToggleSubtitleOverlay(*) {
    global _tcOverlayVisible, _tcSubtitlePid
    global _tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel, _tcFontSize, _tcTargetLang, _tcAudioSource
    if (_tcSubtitlePid && ProcessExist(_tcSubtitlePid)) {
        SetTimer(CheckSubtitleProcess, 0)
        try WinClose("ahk_pid " _tcSubtitlePid)
        if !ProcessWaitClose(_tcSubtitlePid, 1) {
            try ProcessClose(_tcSubtitlePid)
        }
        _tcSubtitlePid := 0
        _tcOverlayVisible := false
        RMTLogSys(RMT_LV_INFO, "TranslationCore", "实时字幕悬浮窗已隐藏")
        return
    }
    LoadLiveSubtitleSettings()
    try {
        dir := SubtitleBinDir()
        for name in ["LiveSubtitle.exe", "TranslationCore.dll", "whisper.dll", "ggml.dll", "ggml-base.dll", "ggml-cpu.dll"] {
            if (!FileExist(RmtPaths.Join(dir, name)) || !FileGetSize(RmtPaths.Join(dir, name))) {
                RmtDialog.Info(Format(GetLang("字幕组件缺失或损坏，请重新解压发行包。{}"), name), GetLang("实时字幕"))
                return
            }
        }
        exePath := RmtPaths.Join(dir, "LiveSubtitle.exe")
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
        asrModel := RmtExtensionCatalog.SubtitlePath()
        audioIdx := (_tcAudioSource = "mic") ? 1 : (_tcAudioSource = "both") ? 2 : 0
        cmd := '"' exePath '" --engine ' _tcCurrentEngine ' --endpoint "' _tcEndpoint '" --model "' _tcModel '" --target "' _tcTargetLang '" --audio ' audioIdx ' --font-size ' _tcFontSize ' --asr-model "' asrModel '"'
        if (_tcApiKey != "")
            cmd .= ' --api-key "' _tcApiKey '"'
        pid := 0
        Run(cmd, RmtPaths.Script(), , &pid)
        _tcSubtitlePid := pid
        SetTimer(CheckSubtitleProcess, 200)
    } catch as e {
        _tcSubtitlePid := 0
        _tcOverlayVisible := false
        RMTLogSys(RMT_LV_ERROR, "TranslationCore", "显示实时字幕悬浮窗失败: " e.Message)
        RmtDialog.Info(e.Message, GetLang("实时字幕"))
    }
}

SetTranslationEngine(engineType) {
    global MyTranslationCore, _tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel
    _tcCurrentEngine := engineType
    if (IsObject(MyTranslationCore)) {
        try {
            MyTranslationCore.ConfigureEngine(engineType, _tcEndpoint, _tcApiKey, _tcModel)
            RMTLogSys(RMT_LV_INFO, "TranslationCore", "切换翻译引擎: " engineType)
        } catch as e {
            RMTLogSys(RMT_LV_ERROR, "TranslationCore", "切换翻译引擎失败: " e.Message)
        }
    } else {
        RMTLogSys(RMT_LV_INFO, "TranslationCore", "预设翻译引擎: " engineType)
    }
}

ApplyLiveSubtitleSettings(engineType := unset, endpoint := unset, model := unset, fontSize := unset, targetLang := unset, audioSource := unset, apiKey := unset) {
    global MyTranslationCore, MySubtitleOverlay, _tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel, _tcFontSize, _tcTargetLang, _tcAudioSource
    if IsSet(engineType)
        _tcCurrentEngine := Integer(engineType)
    if IsSet(endpoint)
        _tcEndpoint := Trim(endpoint)
    if IsSet(apiKey)
        _tcApiKey := Trim(apiKey)
    if IsSet(model)
        _tcModel := Trim(model)
    if IsSet(fontSize) && IsNumber(fontSize)
        _tcFontSize := Integer(fontSize)
    if IsSet(targetLang)
        _tcTargetLang := targetLang
    if IsSet(audioSource)
        _tcAudioSource := audioSource

    if (IsSet(SettingFile) && SettingFile != "") {
        try {
            CfgWrite(_tcCurrentEngine, SettingFile, SettingSection, "LiveSubtitleEngine")
            CfgWrite(_tcEndpoint, SettingFile, SettingSection, "LiveSubtitleEndpoint")
            CfgWrite(_tcApiKey, SettingFile, SettingSection, "LiveSubtitleApiKey")
            CfgWrite(_tcModel, SettingFile, SettingSection, "LiveSubtitleModel")
            CfgWrite(_tcFontSize, SettingFile, SettingSection, "LiveSubtitleFontSize")
            CfgWrite(_tcTargetLang, SettingFile, SettingSection, "LiveSubtitleTargetLang")
            CfgWrite(_tcAudioSource, SettingFile, SettingSection, "LiveSubtitleAudioSource")
        } catch {
        }
    }

    if (IsObject(MyTranslationCore)) {
        try {
            MyTranslationCore.ConfigureEngine(_tcCurrentEngine, _tcEndpoint, _tcApiKey, _tcModel)
            RMTLogSys(RMT_LV_INFO, "TranslationCore", "已套用实时字幕设置: engine=" _tcCurrentEngine ", target=" _tcTargetLang ", audio=" _tcAudioSource)
        } catch as e {
            RMTLogSys(RMT_LV_ERROR, "TranslationCore", "套用实时字幕设置失败: " e.Message)
        }
    }
    if (IsObject(MySubtitleOverlay)) {
        try MySubtitleOverlay.SetFontSize(_tcFontSize)
    }
}

ShutdownTranslationCore(*) {
    global MyTranslationCore, MySubtitleOverlay, _tcOverlayVisible, _tcSubtitlePid
    _tcOverlayVisible := false
    if (_tcSubtitlePid && ProcessExist(_tcSubtitlePid)) {
        SetTimer(CheckSubtitleProcess, 0)
        try WinClose("ahk_pid " _tcSubtitlePid)
        if !ProcessWaitClose(_tcSubtitlePid, 1) {
            try ProcessClose(_tcSubtitlePid)
        }
        _tcSubtitlePid := 0
    }
    if (IsObject(MySubtitleOverlay)) {
        try MySubtitleOverlay.Destroy()
        MySubtitleOverlay := ""
    }
    if (IsObject(MyTranslationCore)) {
        try {
            MyTranslationCore.Shutdown()
            RMTLogSys(RMT_LV_INFO, "TranslationCore", "引擎已安全关闭")
        } catch as e {
            RMTLogSys(RMT_LV_WARN, "TranslationCore", "引擎关闭异常: " e.Message)
        }
        MyTranslationCore := ""
    }
}
