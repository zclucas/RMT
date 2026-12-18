#Requires AutoHotkey v2.0

; 字幕只保留采集和显示配置。翻译进程按段读取翻译模块的设置。
global _tcFontSize := 16
global _tcAudioSource := "system"
global _tcOverlay := 0, _tcTranslator := 0, _tcOverlayVisible := false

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
    global _tcOverlay, _tcTranslator, _tcFontSize, _tcAudioSource, SettingFile
    if IsObject(_tcOverlay) {
        ShutdownTranslationCore()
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
        cmd := '"' exePath '" --audio ' audio ' --font-size ' _tcFontSize ' --asr-model "' RmtExtensionCatalog.SubtitlePath() '"'
        cmd .= TranslateCommand.IsLocal(settings.Engine) ? " --stream --rmt" : " --rmt"
        memory := SharedMemory(4 + 8192 * 2)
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
}
