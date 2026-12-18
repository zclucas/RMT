#Requires AutoHotkey v2.0

; =================================================================
; 语音转文字窗口（SttGui）—— XAML 版，本地流式识别
; 工具页入口 → 打开窗口 →「开始」边说边出字 →「停止」出最终结果 → 可复制。
; 全部本地 CPU 推理，不联网。
;
; 模型：x-asr streaming zipformer2 transducer（中英混排，带标点）
;   目录 models\stt_stream\ —— encoder/decoder/joiner + tokens.txt + bpe.model
;   chunk 档位 160/480/960/1920ms，见 SttGui.StreamPkg（默认 480ms）
; 见 Main\Util\SttUtil.ahk 的 SttEngine.Stream* 系列封装。
; 西班牙语、法语、德语使用 Kroko 流式模型，首次使用时按需下载。
; 默认不置顶；标题栏提供置顶按钮，支持按住麦克风或 Space 说话。
; =================================================================

class SttGui {
    ; ---------- 单例入口 ----------
    static instances := Map()
    static activeDownload := ""
    static pendingArchives := []

    static _promptQueued := false
    static _extensionInstalling := false

    ; 语音入口共用的自检。引擎和模型就绪时返回 true，模型未就绪时再询问下载。
    static RequestModelDownload(language) {
        if (SttGui._extensionInstalling)
            return false
        engine := InitSttEngine()
        if (engine._TryLoadDll() && engine.IsStreamModelReady(language))
            return true
        if (IsObject(SttGui.activeDownload)) {
            DownloadManagerGui.Open()
            return false
        }
        ; 离开语音按钮的点击回调再开确认框，避免在回调里同步开窗。
        if (SttGui._promptQueued)
            return false
        SttGui._promptQueued := true
        SetTimer(ObjBindMethod(SttGui, "_PromptModelDownload", language), -1)
        return false
    }

    static _PromptModelDownload(language) {
        try {
            engine := InitSttEngine()
            if (SttGui._extensionInstalling || IsObject(SttGui.activeDownload))
                return
            if (!engine._TryLoadDll()) {
                SttGui._InstallVoiceExtension(language)
                return
            }
            if (engine.IsStreamModelReady(language))
                return
            SttGui._BeginModelDownload(language)
        } finally {
            SttGui._promptQueued := false
        }
    }

    static _BeginModelDownload(language, sourceUrl := "") {
        if (IsObject(SttGui.activeDownload))
            return true
        origin := {}
        if (sourceUrl == "") {
            spec := SttGui.ModelSpecs(language)[1]
            sourceUrl := RmtDownloadSource.Choose(GetLang("语音识别模型未就绪，请选择下载源。"), GetLang("下载识别模型"), spec["urls"], 0, false, origin)
            if (sourceUrl == "")
                return false
        }
        inst := SttGui()
        inst._StartModelDownload(language, sourceUrl, origin)
        return inst.downloadState == "wait" || inst.downloadState == "dl" || inst.downloadState == "ex"
    }

    static DownloadVoiceExtension(*) {
        SttGui._InstallVoiceExtension(SttEngine.DefaultLanguage())
    }

    static _InstallVoiceExtension(language) {
        if (SttGui._extensionInstalling)
            return
        SttGui._extensionInstalling := true
        try {
            missing := SttGui.MissingVoiceExtensionFiles()
            if (!missing.Length) {
                SttGui._CompleteVoiceExtensionInstall(language)
                return
            }
            origin := {}
            sourceUrl := RmtDownloadSource.Choose(GetLang("语音引擎未就绪，请选择下载源。"), GetLang("下载语音扩展"),
                RmtAssetsBaseUrl(RmtAssetsReleaseTag()) "Voice.zip", 0, false, origin)
            if (sourceUrl == "") {
                SttGui._extensionInstalling := false
                return
            }
            targetPath := RmtPaths.Cache("Downloads\" RmtAssetsReleaseTag() "\Voice.zip")
            RmtDownloadManager.Enqueue(GetLang("下载语音扩展"), [sourceUrl], targetPath,
                10 * 1024 * 1024, 3600,
                ObjBindMethod(SttGui, "_OnVoiceExtensionDownloaded", language), "", origin)
        } catch as error {
            SttGui._extensionInstalling := false
            RMTErrorShow("语音扩展下载任务创建失败：" error.Message, RMT_LV_ERROR, "SttGui")
            Toast.Error(GetLang("语音扩展下载失败，请稍后重试"))
        }
    }

    static MissingVoiceExtensionFiles(missingOnly := true) {
        runDir := RmtPaths.App("Plugins\Voice\" (A_PtrSize == 8 ? "x64" : "x86"))
        ; 只列系统拿不到的私有组件。VC++ 运行库由主进程检测并装进系统，
        ; 扩展包里不再重复携带，否则这里会永远判定「缺文件」并反复触发下载。
        runtimeFiles := ["sherpa-onnx-c-api.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll"
            , "VoiceDll.dll"]

        missing := []
        for file in runtimeFiles
            if (!missingOnly || RmtAssetMissing(RmtPaths.Join(runDir, file)))
                missing.Push({fullPath: RmtPaths.Join(runDir, file), entry: file})

        for rel in ["models\vad\silero_vad.onnx", "THIRD_PARTY_NOTICES.txt"] {
            target := RmtPaths.App("Plugins\Voice\" rel)
            if (!missingOnly || RmtAssetMissing(target)) {
                SplitPath(target, &entryName)
                missing.Push({fullPath: target, entry: entryName})
            }
        }

        kwsDir := RmtPaths.App("Plugins\Voice\models\kws\")
        kwsFiles := ["decoder-epoch-13-avg-2-chunk-16-left-64.onnx", "encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx"
            , "joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx", "tokens.txt"]
        for file in kwsFiles
            if (!missingOnly || RmtAssetMissing(kwsDir file))
                missing.Push({fullPath: kwsDir file, entry: file})

        return missing
    }

    static _OnVoiceExtensionDownloaded(language, job) {
        SttGui._extensionInstalling := false
        if (job.status != "completed") {
            if (job.status != "cancelled")
                Toast.Error(GetLang("语音扩展下载失败，请稍后重试"))
            return
        }
        try {
            missing := SttGui.MissingVoiceExtensionFiles()
            if (missing.Length
                && RmtExtractAssetBundle(job.targetPath, missing, RmtSilentDownloadProgress()) != "ok")
                throw Error("Voice extension extraction failed")
            SttGui._CompleteVoiceExtensionInstall(language)
        } catch as error {
            RMTErrorShow("语音扩展安装失败：" error.Message, RMT_LV_ERROR, "SttGui")
            Toast.Error(GetLang("语音扩展下载失败，请稍后重试"))
        }
    }

    static _CompleteVoiceExtensionInstall(language) {
        SttGui._extensionInstalling := false
        engine := InitSttEngine()
        if (!engine._TryLoadDll()) {
            Toast.Warning(GetLang("语音引擎未就绪"))
            return
        }
        voice := InitVoiceEngine()
        if (!voice.IsSupported()) {
            voice._InitEngine()
            voice.Start()
        }
        if (IsObject(SttGui.activeDownload)) {
            DownloadManagerGui.Open()
        } else if (!engine.IsStreamModelReady(language)) {
            SttGui._BeginModelDownload(language)
        }
    }

    ; 流式模型包（chunksize 越大越准、延迟越高：160ms / 480ms / 960ms / 1920ms）
    ; 默认 480ms。试过 160ms：实测文本变化间隔只从 500ms 缩到约 300ms，
    ; 但解码耗时涨到 3 倍，且 4 句测试里有 2 句出现错字（礼拜二→礼八二、时态→时代），
    ; chunk 变小后每次解码的固定开销摊不薄，性价比不成立，故退回 480ms。
    static StreamPkg := "sherpa-onnx-x-asr-480ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05"
    ; Banafo Kroko-ASR 社区模型（CC BY-SA），下载包中的 README 保留上游署名与许可链接。
    static KrokoArchiveBytes := Map("es", 124394665, "fr", 57220361, "de", 57565698)
    static KrokoArchiveHashes := Map(
        "es", "31b2230a95d23290b308b393da930015a4b2105cb3abb9367aed35f7fcf29cf1",
        "fr", "e6ffd3dc43725cd6c8137b05c739f15607d0df946b9b90eb141e10059efca024",
        "de", "9e27b783c20e67b0d0f13a258c1861fce199917c969d9176a438bee38df64962")
    static ItalianModelSource := "https://huggingface.co/Banafo/Kroko-ASR/resolve/d45212aeb212dd66083dd22710c9954f40ff8cc1/Kroko-IT-Community-64-L-Streaming-001.data"

    static Toggle() {
        if (this.instances.Has("global") && this.instances["global"].hasGui)
            this.instances["global"].OnClose()
        else
            this.ShowGui()
    }

    static ShowGui() {
        key := "global"
        if (SttGui.instances.Has(key)) {
            inst := SttGui.instances[key]
            if (inst.hasGui) {
                try WinActivate("ahk_id " inst.Hwnd())
                return
            }
            SttGui.instances.Delete(key)
        }
        inst := SttGui()
        SttGui.instances[key] := inst
        try inst._BuildAndShow()
        catch {
            if (SttGui.instances.Get(key, "") == inst)
                SttGui.instances.Delete(key)
            throw
        } finally SyncToolStates()
    }

    __New() {
        this.ui := ""
        this.hasGui := false
        this.language := "zh-en"
        this.recording := false
        this.microphoneError := ""
        this.microphoneCheckTick := 0
        this.inputError := ""
        this.holdSource := ""
        this.spaceDown := false
        this.spacePassKeys := []
        this.baseText := ""
        this.audioLevel := 0.0
        this.recordStartTick := 0
        this.lastLiveText := ""        ; 上一次 Poll 到的文本（避免重复入队）
        this.shownText := ""           ; 已上屏文本
        this.pendingText := ""         ; 待逐字上屏队列（平滑渲染用）
        this.liveRate := 1.0           ; 每 tick 放字数（按积压量自适应）
        this.liveAcc := 0.0            ; 小数累加器
        this.loading := false          ; 正在加载模型（会阻塞，用于状态提示）
        ; 下载流程状态："" 无 / "wait" 排队中 / "dl" 等待解压 / "ex" 解压中 / "err" 失败
        this.downloadState := ""
        this.dlQueue := []             ; 待下载模型队列
        this.dlPid := 0
        this.dlTar := ""
        this.dlJobId := ""
        this.dlDir := ""
        this.dlSpec := ""              ; 当前模型规格（Map）
        this._lastProgressTick := 0
        this._topOn := false
        this.timerFunc := ObjBindMethod(this, "OnTimer")
        this.preloadFunc := ObjBindMethod(this, "OnPreload")
    }

    ; 窗口打开后预热：先把流式模型加载好（约 0.6s），让「开始」几乎零等待。
    ; 离线精修模型（约 0.8s）不在这里加载——推迟到点停止时，反正那时也要等结果。
    OnPreload() {
        if (!this.hasGui || !IsObject(this.ui))
            return
        engine := InitSttEngine()
        if (engine.streamLanguage == this.language || !engine.IsStreamReady(this.language) || engine.StreamBusy())
            return
        this.loading := true
        this._RefreshUi()
        try engine.StreamEnsureInit(this.language)
        this.loading := false
        try this._RefreshUi()
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; ---------- 模型下载清单 ----------
    ; 返回所选语言缺失的模型规格
    _MissingModels(language) {
        engine := InitSttEngine()
        if (engine.IsStreamModelReady(language))
            return []
        return SttGui.ModelSpecs(language)
    }

    static ModelSpecs(language) {
        engine := InitSttEngine()
        language := SttEngine.ModelLanguage(language)
        if (language == "zh-en")
            return [Map(
                "pkg", SttGui.StreamPkg,
                "urls", RmtDownloadUrls(RmtLargeAssetUrl(SttGui.StreamPkg ".tar.bz2")),
                "dir", engine.StreamModelDir,
                "files", ["encoder.int8.onnx", "decoder.onnx", "joiner.int8.onnx", "tokens.txt", "bpe.model"],
                "minBytes", 100 * 1024 * 1024,
                "exactBytes", 133900098
            )]
        if (language == "it")
            return [Map(
                "urls", ["https://modelscope.cn/models/Banafo/Kroko-ASR/resolve/6d52ff17774ece0a765a90ccc5bd9bb5a0336e2b/Kroko-IT-Community-64-L-Streaming-001.data",
                    SttGui.ItalianModelSource],
                "dir", engine.StreamDirectory(language),
                "files", ["encoder.onnx", "decoder.onnx", "joiner.onnx", "tokens.txt", "voice-models-LICENSE.txt"],
                "sha256", "e74cd91f89970639476353cfb7ba5044da10e36d8fb99c3a7a41c8b7c253726d",
                "krokoBlocks", [154878660, 617488, 336817, 6107],
                "exactBytes", 155839229
            )]
        pkg := "sherpa-onnx-streaming-zipformer-" language "-kroko-2025-08-06"
        url := "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/" pkg ".tar.bz2"
        return [Map(
            "pkg", pkg,
            "urls", [url, RmtGitHubAcceleratedUrl(url)],
            "sha256", SttGui.KrokoArchiveHashes[language],
            "dir", engine.StreamDirectory(language),
            "files", ["encoder.onnx", "decoder.onnx", "joiner.onnx", "README.md", "tokens.txt"],
            "exactBytes", SttGui.KrokoArchiveBytes[language]
        )]
    }

    _BuildAndShow() {
        global MainSoftData
        this.hasGui := true
        title := GetLang("语音输入")
        titleHeight := "30"

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        ; === 标题栏 ===
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)
        chrome.Pin.Visibility("Visible").ToolTip(GetLang("窗口置顶"))

        ; === 内容 ===
        body := main.Add("Grid").Grid_Row(1).Margin("12,10")
        body.Rows("Auto", "*", "Auto")

        header := body.Add("Grid").Margin("0,0,0,8")
        header.Rows("Auto", "Auto")
        header.Cols(CmdEditorForm.LabelWidth(), "*", "Auto")
        selector := header
        CmdEditorForm.Label(selector, "识别语言").VerticalAlignment("Center")
        languageItems := LanguageOptionXaml("zh-en", GetLang("中英混合"))
        for code, info in SttEngine.LanguageModels {
            if (code != "zh-en")
                languageItems .= LanguageOptionXaml(code, info.label, info.flag)
        }

        ; 两行卡片：图标在上、文字在下，按钮组与内容框右边缘对齐。
        this.voiceButtonsWidth := 0
        voiceButtons := header.Add("StackPanel").Grid_Column(2).Grid_RowSpan(2).Orientation("Horizontal").VerticalAlignment("Top")
        hold := this._VoiceButton(voiceButtons, "BtnHold", "按住说话", false).Margin("0,0,8,0")
        hold.ToolTip(GetLang("Space：按住输入"))
        holdContent := hold.Add("StackPanel").VerticalAlignment("Center")
        mic := holdContent.Add("Viewbox").Width(22).Height(22).HorizontalAlignment("Center")
            .Add("Grid").Name("HoldGlyph").Width(24).Height(24)
        ; Microsoft Fluent UI System Icons / Mic 24 Regular（MIT）。
        ; https://github.com/microsoft/fluentui-system-icons/blob/main/assets/Mic/SVG/ic_fluent_mic_24_regular.svg
        mic.Add("Path").Data("M18.25 11C18.6297 11 18.9435 11.2822 18.9932 11.6482L19 11.75V12.25C19 15.8094 16.245 18.7254 12.751 18.9817L12.75 21.25C12.75 21.6642 12.4142 22 12 22C11.6203 22 11.3065 21.7178 11.2568 21.3518L11.25 21.25L11.25 18.9818C7.83323 18.7316 5.12283 15.938 5.00406 12.4863L5 12.25V11.75C5 11.3358 5.33579 11 5.75 11C6.1297 11 6.44349 11.2822 6.49315 11.6482L6.5 11.75V12.25C6.5 15.077 8.73445 17.3821 11.5336 17.4956L11.75 17.5H12.25C15.077 17.5 17.3821 15.2656 17.4956 12.4664L17.5 12.25V11.75C17.5 11.3358 17.8358 11 18.25 11ZM12 2C14.2091 2 16 3.79086 16 6V12C16 14.2091 14.2091 16 12 16C9.79086 16 8 14.2091 8 12V6C8 3.79086 9.79086 2 12 2ZM12 3.5C10.6193 3.5 9.5 4.61929 9.5 6V12C9.5 13.3807 10.6193 14.5 12 14.5C13.3807 14.5 14.5 13.3807 14.5 12V6C14.5 4.61929 13.3807 3.5 12 3.5Z")
            .Fill("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        mic.Add("Border").Name("MicFill").Width(5).Height(0).CornerRadius("2.5")
            .HorizontalAlignment("Left").VerticalAlignment("Bottom").Margin("9.5,0,0,9.5")
            .Background("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        holdContent.Add("TextBlock").Name("HoldCaption").Text(GetLang("按住说话"))
            .HorizontalAlignment("Center").TextAlignment("Center").Margin("0,4,0,0")
        continuous := this._VoiceButton(voiceButtons, "BtnToggle", "连续输入", true)
        continuousContent := continuous.Add("StackPanel").VerticalAlignment("Center")
        wave := continuousContent.Add("Viewbox").Width(22).Height(22).HorizontalAlignment("Center")
            .Add("Grid").Name("WaveGlyph").Width(26).Height(26)
        wave.Add("Path").Name("WaveBars").Data(this._WavePath(0, 0))
            .Stroke("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
            .StrokeThickness(2).StrokeStartLineCap("Round").StrokeEndLineCap("Round")
        continuousContent.Add("TextBlock").Name("ToggleCaption").Text(GetLang("连续输入"))
            .HorizontalAlignment("Center").TextAlignment("Center").Margin("0,4,0,0")

        ; 输入内容标签与复制、清空共用框外标题行。
        CmdEditorForm.Label(header, "输入内容").Grid_Row(1).Margin("0,4,0,0").VerticalAlignment("Center")
        actions := header.Add("StackPanel").Grid_Row(1).Grid_Column(1).Orientation("Horizontal")
            .HorizontalAlignment("Left").VerticalAlignment("Center").Margin("0,4,0,0")
        CmdEditorForm.IconButton(actions, "BtnCopy", 0xE8C8, "复制").FontSize(16).Margin("0,0,4,0").Focusable("False")
        CmdEditorForm.DangerIconButton(actions, "BtnClear", 0xE74D, "清空").FontSize(16).Focusable("False")
        body.Add("TextBox").Grid_Row(1).Name("EdResult").Style("{StaticResource RmtMultiLineTextBox}")
            .TextWrapping("Wrap").IsReadOnly("True").VerticalContentAlignment("Top")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")

        ; 加载、录音和错误状态统一显示在输入内容框下方。
        body.Add("TextBlock").Grid_Row(2).Name("TxtStatus").Text("").Foreground("{DynamicResource TextSub}")
            .TextWrapping("Wrap").Margin("0,6,0,0")

        ; === 创建 XAMLHost ===
        ownerHwnd := (IsObject(MainSoftData.MyGui) && MainSoftData.MyGui.HasProp("Hwnd")) ? MainSoftData.MyGui.Hwnd : 0
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        selector.Add("ComboBox", languageItems).Grid_Column(1).Name("SttLanguage").Width(200).MinWidth(200).HorizontalAlignment("Left").MinHeight(28).SelectedIndex(0)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", ownerHwnd)
        minWidth := Max(600, Ceil((CmdEditorForm.LabelWidth() + 200 + this.voiceButtonsWidth + 44) * Max(1, XAMLHost.GetUiScale())))
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' Max(688, minWidth) '" Height="380" MinWidth="' minWidth '" MinHeight="300"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        ; === 事件 ===
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnClose"))
        this.ui.OnEvent("BtnToggle", "Click", ObjBindMethod(this, "OnToggleClick"))
        this.ui.OnEvent("BtnHold", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnHoldMouseDown"))
        this.ui.OnEvent("BtnHold", "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnHoldMouseUp"))
        this.ui.OnEvent("Window", "Deactivated", ObjBindMethod(this, "OnHoldFocusLost"))
        this.ui.OnEvent("Window", "PreviewKeyDown:Space", ObjBindMethod(this, "OnHoldSpaceDown"))
        this.ui.OnEvent("Window", "PreviewKeyUp:Space", ObjBindMethod(this, "OnHoldSpaceUp"))
        this.ui.OnEvent("BtnCopy", "Click", ObjBindMethod(this, "OnCopyClick"))
        this.ui.OnEvent("BtnClear", "Click", ObjBindMethod(this, "OnClearClick"))
        this.ui.OnEvent("SttLanguage", "SelectionChanged", ObjBindMethod(this, "OnLanguageChanged"))
        this.ui.OnEvent("BtnPin", "Click", ObjBindMethod(this, "OnTogTop"))

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this.hasGui := false
            SttGui.instances.Delete("global")
            return
        }
        this._RefreshUi()
        ; 100ms：管道延迟更低，同时作为逐字上屏的节拍（10 字/秒，快于说话速度）
        SetTimer(this.timerFunc, 100)
        ; 窗口已显示，300ms 后再预热模型，避免拖慢开窗本身
        SetTimer(this.preloadFunc, -300)
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
        ; 让窗口收到 Space，避免全局宏热键先吞键；输入状态仍由 WPF 事件管理。
        this.spacePassKeys := WinHotkey.Register(["~*Space", "~*Space Up"], (*) => 0, this.Hwnd())
    }

    OnWindowClosing(state, ctrl, event) {
        this._Cleanup()
    }

    OnLanguageChanged(state, ctrl, event) {
        language := this.ui.Query(ctrl)
        if (!SttEngine.LanguageModels.Has(language) || this.recording || this.loading)
            return
        this.language := language
        this._RefreshUi()
        SetTimer(this.preloadFunc, -300)
    }

    ; ---------- 开关 ----------
    OnTogTop(state := unset, ctrl := unset, event := unset) {
        this._topOn := !this._topOn
        this._ApplyTopMost()
    }

    _ApplyTopMost() {
        if (!IsObject(this.ui))
            return
        this.ui.Update("BtnPin", "Background", this._topOn ? "{DynamicResource MainButtonPressBg}" : "Transparent")
        this.ui.Update("BtnPin", "Foreground", this._topOn ? "{DynamicResource Accent}" : "{DynamicResource TitleBarForeground}")
        try this.ui.Update("Window", "Topmost", this._topOn ? "True" : "False")
        hwnd := this.Hwnd()
        if (hwnd)
            try WinSetAlwaysOnTop(this._topOn ? 1 : 0, "ahk_id " hwnd)
    }

    _VoiceButton(parent, name, caption, primary) {
        activeCaption := primary ? GetLang("停止输入") : GetLang("正在聆听…")
        width := Max(90, Ceil(Max(RmtDialog._LinePx(GetLang(caption), 13), RmtDialog._LinePx(activeCaption, 13)) + 16))
        this.voiceButtonsWidth += width
        button := parent.Add("Button").Name(name).Width(width).MinWidth(width).Height(60).MinHeight(60)
            .Padding("8,6").FontSize(XAMLHost.FontSize(-2)).Cursor("Hand").Focusable("False")
            .Background("Transparent").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .Foreground("{DynamicResource Accent}")
        button.InjectResources('<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid><Border x:Name="Card" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><Ellipse x:Name="StateDot" Width="5" Height="5" Fill="{DynamicResource ActionText}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="6" Visibility="Collapsed" IsHitTestVisible="False"/></Grid><ControlTemplate.Triggers><Trigger Property="Tag" Value="VoiceInputActive"><Setter TargetName="StateDot" Property="Visibility" Value="Visible"/></Trigger><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Card" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="VoiceInputActive"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Card" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Card" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="Card" Property="Opacity" Value="0.45"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        return button
    }

    ; 与 VoiceDll 的 WASAPI 采集设备一致：优先通信麦克风，再回退默认麦克风。
    ; 只读取 IAudioMeterInformation 的峰值，不创建第二路录音。
    _ReadAudioLevel() {
        if (!this.HasProp("audioMeterTried") || !this.audioMeterTried) {
            this.audioMeterTried := true
            this.audioMeter := 0
            device := 0
            try {
                audioEnumerator := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
                try ComCall(4, audioEnumerator, "Int", 1, "Int", 2, "Ptr*", &device)
                catch
                    ComCall(4, audioEnumerator, "Int", 1, "Int", 0, "Ptr*", &device)
                iid := Buffer(16)
                DllCall("ole32\IIDFromString", "WStr", "{C02216F6-8C67-4B5B-9D00-D008E73E0064}", "Ptr", iid, "HRESULT")
                meter := 0
                ComCall(3, device, "Ptr", iid, "UInt", 23, "Ptr", 0, "Ptr*", &meter)
                this.audioMeter := meter
            } catch {
                this.audioMeter := 0
            } finally {
                if (device)
                    ObjRelease(device)
            }
        }
        peak := 0.0
        if (this.audioMeter) {
            try ComCall(3, this.audioMeter, "Float*", &peak)
            catch {
                this._CloseAudioMeter()
                this.audioMeterTried := true
            }
        }
        return Min(1.0, Max(0.0, peak))
    }

    _CloseAudioMeter() {
        if (this.HasProp("audioMeter") && this.audioMeter)
            ObjRelease(this.audioMeter)
        this.audioMeter := 0
        this.audioMeterTried := false
    }

    _AnimateVoice() {
        ; 平方根放大小音量，快起慢落，避免每拍骤变；静音时填充归零。
        target := Sqrt(this._ReadAudioLevel())
        this.audioLevel := target > this.audioLevel ? target : Max(target, this.audioLevel * 0.65)
        phase := (A_TickCount - this.recordStartTick) / 150
        glyph := this.holdSource != "" ? "HoldGlyph" : "WaveGlyph"
        this.ui.Update(glyph, "Opacity", Format("{:.2f}", 0.85 + 0.15 * Sin(phase)))
        if (this.holdSource != "")
            this.ui.Update("MicFill", "Height", Format("{:.2f}", 11 * this.audioLevel))
        else
            this.ui.Update("WaveBars", "Data", this._WavePath(this.audioLevel, phase))
    }

    _WavePath(level, phase) {
        path := ""
        loop 5 {
            ; Fluent 风格圆端声波，五根竖线随音量和相位循环变化。
            height := level == 0 && phase == 0 ? [7, 13, 21, 13, 7][A_Index]
                : 3 + 20 * level * (0.35 + 0.65 * Abs(Sin(phase + A_Index * 0.8)))
            x := 3 + (A_Index - 1) * 5
            path .= Format("M{} {:.2f}V{:.2f} ", x, 13 - height / 2, 13 + height / 2)
        }
        return path
    }

    _CheckMicrophone(force := false) {
        if (!force && this.microphoneCheckTick && A_TickCount - this.microphoneCheckTick < 1000)
            return false
        previous := this.microphoneError
        this.microphoneError := InitSttEngine().CaptureDeviceError()
        this.microphoneCheckTick := A_TickCount
        if (previous != "" && this.microphoneError == "")
            this.inputError := ""
        return previous != this.microphoneError
    }

    ; ---------- 状态刷新 ----------
    _RefreshUi() {
        if (!IsObject(this.ui))
            return
        engine := InitSttEngine()
        if (!this.recording)
            this._CheckMicrophone()
        dllOk := engine.IsDllReady()
        streamOk := engine.IsStreamModelReady(this.language)
        download := SttGui.activeDownload
        downloading := IsObject(download)
            && SttEngine.ModelLanguage(download.language) == SttEngine.ModelLanguage(this.language)
        canStart := !this.recording && !this.loading && !downloading

        canRecord := canStart && (!dllOk || !streamOk || this.microphoneError == "")
        if (this.loading) {
            status := GetLang("模型正在加载…")
        } else if (downloading && (download.downloadState == "wait" || download.downloadState == "dl")) {
            job := download.dlJobId != "" && RmtDownloadManager.jobs.Has(download.dlJobId)
                ? RmtDownloadManager.jobs[download.dlJobId] : ""
            status := IsObject(job) && job.status == "queued"
                ? GetLang("排队中") : GetLang("模型下载中，请稍候")
        } else if (downloading) {
            status := GetLang("模型解压中……")
        } else if (this.recording) {
            status := GetLang("正在聆听…")
        } else if (!dllOk) {
            status := GetLang("语音插件未安装（缺少 VoiceDll.dll）")
        } else if (!streamOk) {
            status := GetLang("识别模型未就绪，请先下载模型")
        } else if (this.microphoneError != "") {
            status := engine._ErrText(this.microphoneError, false)
        } else if (this.inputError != "") {
            status := this.inputError
        } else if (engine.streamLanguage != this.language) {
            status := GetLang("就绪（模型预热中）")
        } else {
            status := GetLang("就绪（流式模型已加载）")
        }
        this.ui.Update("TxtStatus", "Text", status)
        held := this.recording && this.holdSource != ""
        continuous := this.recording && !held
        this.ui.Update("HoldCaption", "Text", held ? GetLang("正在聆听…") : GetLang("按住说话"))
        this.ui.Update("ToggleCaption", "Text", continuous ? GetLang("停止输入") : GetLang("连续输入"))
        this.ui.Update("BtnToggle", "ToolTip", continuous ? GetLang("停止输入") : (dllOk && streamOk ? GetLang("连续输入") : GetLang("下载识别模型")))
        this.ui.Update("BtnToggle", "IsEnabled", (canRecord || continuous) ? "True" : "False")
        this.ui.Update("BtnHold", "IsEnabled", (canRecord || this.recording && this.holdSource != "") ? "True" : "False")
        this.ui.Update("BtnHold", "Background", held ? "{DynamicResource MainActionPressBg}" : "Transparent")
        this.ui.Update("BtnHold", "Foreground", held ? "{DynamicResource ActionText}" : "{DynamicResource Accent}")
        this.ui.Update("BtnToggle", "Background", continuous ? "{DynamicResource MainActionPressBg}" : "Transparent")
        this.ui.Update("BtnToggle", "Foreground", continuous ? "{DynamicResource ActionText}" : "{DynamicResource Accent}")
        this.ui.Update("BtnHold", "Tag", held ? "VoiceInputActive" : "")
        this.ui.Update("BtnToggle", "Tag", continuous ? "VoiceInputActive" : "")
        this.ui.Update("BtnHold", "BorderBrush", held ? "{DynamicResource Accent}" : "{DynamicResource InputStroke}")
        this.ui.Update("BtnToggle", "BorderBrush", continuous ? "{DynamicResource Accent}" : "{DynamicResource InputStroke}")
        this.ui.Update("HoldGlyph", "Opacity", "1")
        this.ui.Update("WaveGlyph", "Opacity", "1")
        this.ui.Update("MicFill", "Height", "0")
        this.ui.Update("WaveBars", "Data", this._WavePath(0, 0))
        if (!this.recording) {
            this.audioLevel := 0.0
            this._CloseAudioMeter()
        }
        this.ui.Update("SttLanguage", "IsEnabled", canStart ? "True" : "False")
        this.ui.Update("BtnClear", "IsEnabled", this.recording || this.loading ? "False" : "True")
    }

    _FormatElapsed() {
        sec := Floor((A_TickCount - this.recordStartTick) / 1000)
        return Format("{:02d}:{:02d}", Floor(sec / 60), Mod(sec, 60))
    }

    ; ---------- 定时器：实时上屏 + 模型解压 ----------
    OnTimer() {
        ; --- 模型下载/解压 ---
        if (this.downloadState == "wait") {
            if (A_TickCount - this._lastProgressTick >= 500) {
                this._lastProgressTick := A_TickCount
                if (SttGui.instances.Has("global"))
                    SttGui.instances["global"]._RefreshUi()
            }
            return
        }
        if (this.downloadState == "dl" || this.downloadState == "ex") {
            oldState := this.downloadState
            if (!this.dlPid || !ProcessExist(this.dlPid)) {
                if (this.downloadState == "dl") {
                    if (this._StartExtract())
                        this.downloadState := "ex"
                    else
                        this.downloadState := "err"
                } else {
                    if (!this._FinishExtract()) {
                        this.downloadState := "err"
                    } else if (this.dlQueue.Length) {
                        if (!this._StartNextDownload())
                            this.downloadState := "err"
                    } else {
                        this.downloadState := ""
                    }
                }
            }
            if (oldState != this.downloadState) {
                if (this.downloadState == "ex") {
                    if (SttGui.instances.Has("global"))
                        SttGui.instances["global"]._RefreshUi()
                    return
                }
                if (this.downloadState == "wait" || this.downloadState == "dl") {
                    if (SttGui.instances.Has("global"))
                        SttGui.instances["global"]._RefreshUi()
                    return
                }
                this._ClearDownloadFiles()
                SetTimer(this.timerFunc, 0)
                if (SttGui.activeDownload == this)
                    SttGui.activeDownload := ""
                if (SttGui.instances.Has("global")) {
                    window := SttGui.instances["global"]
                    window._RefreshUi()
                    SetTimer(window.preloadFunc, -300)
                }
                if (this.downloadState != "")
                    Toast.Error(GetLang("模型下载失败，请检查网络后重试"))
                SttGui._StartPendingArchive()
            }
            return
        }

        if (!this.hasGui || !IsObject(this.ui))
            return

        if (this.holdSource != "") {
            if (!WinActive("ahk_id " this.Hwnd()) || !this._IsHoldPressed(this.holdSource)) {
                this._EndHold()
                return
            }
        }
        if (!this.recording) {
            if (this._CheckMicrophone())
                this._RefreshUi()
            return
        }

        this._AnimateVoice()
        engine := InitSttEngine()

        ; --- 流式：增量上屏（平滑逐字渲染） ---
        txt := engine.StreamPoll()
        if (txt != this.lastLiveText) {
            this.lastLiveText := txt
            this._EnqueueLive(txt)
        }
        this._FlushLive()
    }

    ; ---------- 平滑上屏：把模型一次性吐出的一块文本，按节拍逐字流出 ----------
    ; 模型每 ~0.7s 出一个 chunk（5~7 字），整段替换会一顿一顿；
    ; 这里把新增部分排进队列，每 tick 追加 1~3 字，观感即匀速流出，真实延迟不变。
    _EnqueueLive(txt) {
        if (txt == "")
            return
        ; 已知文本 = 已上屏 + 待上屏队列。Poll 返回的是累积全文，
        ; 必须按「已知文本」取差集，否则会把队列里未上屏的部分重复追加。
        known := this.shownText this.pendingText
        newPart := (known == "") ? txt : (InStr(txt, known) == 1 ? SubStr(txt, StrLen(known) + 1) : "")
        if (known != "" && newPart == "") {
            ; 模型回溯改写了已上屏内容：直接整段替换为最新结果，放弃动画
            this._SetFinalText(txt)
            return
        }
        this.pendingText .= newPart

        ; 放字速率 = 积压量 / 目标排空时长。
        ; 排空时长决定「显示滞后语音」多少：3 拍=300ms，够平滑又不至于落后。
        ; 下限 1.0 字/拍（10 字/秒）必须高于说话速度，否则滞后会越积越多；
        ; 积压超 8 字说明落后了，压到 2 拍内追平。
        plen := StrLen(this.pendingText)
        div := (plen > 8) ? 2.0 : 3.0
        this.liveRate := Min(4.0, Max(1.0, plen / div))
    }

    ; 按小数累加器匀速放字（不足 1 字时攒着，下一 tick 再放）
    _FlushLive() {
        if (this.pendingText == "")
            return
        this.liveAcc += this.liveRate
        n := Floor(this.liveAcc)
        if (n < 1)
            return
        if (n > StrLen(this.pendingText))
            n := StrLen(this.pendingText)
        this.liveAcc := 0
        this.shownText .= SubStr(this.pendingText, 1, n)
        this.pendingText := SubStr(this.pendingText, n + 1)
        this._RenderResult(this.shownText)
    }

    ; 写结果框并滚到末尾
    _RenderResult(t) {
        text := this.baseText (this.baseText != "" && t != "" && !RegExMatch(this.baseText, "\s$") ? " " : "") t
        this.ui.Update("EdResult", "Text", text)
        try this.ui.Update("EdResult", "CaretIndex", StrLen(text))
    }

    ; 最终文本（精修结果/回溯修正）：整段落地，不走动画
    _SetFinalText(t) {
        this.pendingText := ""
        this.shownText := t
        this.liveAcc := 0.0
        this._RenderResult(t)
    }

    ; ---------- 按钮 ----------
    OnToggleClick(*) {
        if (this.recording)
            this.OnStopClick()
        else
            this.OnStartClick()
    }

    OnHoldMouseDown(*) => this._BeginHold("mouse")
    OnHoldMouseUp(*) {
        if (this.holdSource == "mouse")
            this._EndHold()
    }

    OnHoldSpaceDown(*) {
        if (this.spaceDown)
            return
        this.spaceDown := true
        this._BeginHold("space")
    }

    OnHoldSpaceUp(*) {
        this.spaceDown := false
        if (this.holdSource == "space")
            this._EndHold()
    }

    OnHoldFocusLost(*) {
        this.spaceDown := false
        this._EndHold()
    }

    ; WPF owns Space events; querying the AHK process key queue can miss a foreign window's key state.
    _IsHoldPressed(source) => source == "space" ? this.spaceDown : (DllCall("user32\GetAsyncKeyState", "Int", 1, "Short") & 0x8000) != 0

    _BeginHold(source) {
        if (!this.hasGui || this.recording || this.loading || this.holdSource != "")
            return
        if (!this._IsHoldPressed(source) || !WinActive("ahk_id " this.Hwnd()))
            return
        this.holdSource := source
        this.OnStartClick()
        ; 加载期间可能已经松开，不能在模型就绪后继续录音。
        if (!this.recording || !this._IsHoldPressed(source) || !WinActive("ahk_id " this.Hwnd()))
            this._EndHold()
    }

    _EndHold() {
        if (this.holdSource == "")
            return
        this.holdSource := ""
        if (this.recording)
            this.OnStopClick()
        else if (this.hasGui)
            this._RefreshUi()
    }

    OnStartClick(state := "", ctrl := "", event := "") {
        engine := InitSttEngine()
        if (!this.hasGui || this.recording || this.loading)
            return

        if (!SttGui.RequestModelDownload(this.language))
            return
        this.inputError := ""
        this._CheckMicrophone(true)
        if (this.microphoneError != "") {
            this._RefreshUi()
            return
        }

        hold := this.holdSource
        ; 若预热还没跑完（开窗 300ms 内就点了开始），这里会阻塞加载一次；
        ; 正常情况下 OnPreload 已加载好，这一步直接返回。
        if (engine.streamLanguage != this.language) {
            this.loading := true
            this._RefreshUi()
            Sleep(50)
        }
        if (!this.hasGui || (hold != "" && (this.holdSource != hold
            || !this._IsHoldPressed(hold) || !WinActive("ahk_id " this.Hwnd())))) {
            this.loading := false
            if (this.hasGui)
                this._RefreshUi()
            return
        }
        ok := engine.StreamBegin(this.language)
        this.loading := false
        if (!ok) {
            this.inputError := GetLang("开始录音失败：") engine._ErrText(engine.lastError)
            level := InStr(engine.lastError, "WASAPI ") == 1 ? RMT_LV_WARN : RMT_LV_ERROR
            try RMTLogUi("语音输入", "录音启动失败: " engine.lastError, level)
            this.ui.Update("EdResult", "Foreground", "{DynamicResource InputText}")
            this._CheckMicrophone(true)
            this._RefreshUi()
            return
        }
        this.recording := true
        this.baseText := this.ui.Query("EdResult")
        this.lastLiveText := ""
        this.shownText := ""
        this.pendingText := ""
        this.liveRate := 1.0
        this.liveAcc := 0.0
        this.recordStartTick := A_TickCount
        this.ui.Update("EdResult", "Foreground", "{DynamicResource TextSub}")
        this._RefreshUi()
    }

    OnStopClick(state := "", ctrl := "", event := "") {
        if (!this.recording)
            return
        engine := InitSttEngine()
        ; 单模型：停止即收尾（refine=0），最终结果由流式识别器直接给出
        if (!engine.StreamEnd(0)) {
            this.recording := false
            this.inputError := GetLang("识别失败：") engine._ErrText(engine.StreamGetLastError())
            this.ui.Update("EdResult", "Foreground", "{DynamicResource InputText}")
            this._RefreshUi()
            return
        }
        this._SetFinalText(engine.StreamGetResult())
        this.recording := false
        this.ui.Update("EdResult", "Foreground", "{DynamicResource InputText}")
        this._RefreshUi()
    }

    OnCopyClick(state := "", ctrl := "", event := "") {
        text := this.ui.Query("EdResult")
        if (Trim(text) == "")
            return
        A_Clipboard := text
        this.ui.Update("TxtStatus", "Text", GetLang("已复制到剪贴板"))
    }

    OnClearClick(state := "", ctrl := "", event := "") {
        if (this.recording || this.loading)
            return
        this.baseText := ""
        this.ui.Update("EdResult", "Text", "")
        this.ui.Update("EdResult", "Foreground", "{DynamicResource InputText}")
        this.lastLiveText := ""
        this.shownText := ""
        this.pendingText := ""
        this.liveAcc := 0.0
    }

    ; ---------- 模型按需下载（统一下载平台 + tar 解压） ----------
    _StartModelDownload(language, sourceUrl := "", origin := 0) {
        if (IsObject(SttGui.activeDownload))
            return
        this.language := language
        this.dlQueue := this._MissingModels(language)
        if (sourceUrl != "" && this.dlQueue.Length)
            this.dlQueue[1]["urls"] := [sourceUrl]
        if (!this.dlQueue.Length)
            return
        SttGui.activeDownload := this
        this._lastProgressTick := 0
        SetTimer(this.timerFunc, 0)
        SetTimer(this.timerFunc, 100)
        if (!this._StartNextDownload(origin)) {
            this.downloadState := "err"
            SttGui.activeDownload := ""
            SetTimer(this.timerFunc, 0)
            this._ClearDownloadFiles()
            this._RefreshUi()
            Toast.Error(GetLang("模型下载启动失败，请稍后重试"))
            return
        }
        if (SttGui.instances.Has("global"))
            SttGui.instances["global"]._RefreshUi()
    }

    _StartNextDownload(origin := 0) {
        if (!this.dlQueue.Length)
            return false
        spec := this.dlQueue.RemoveAt(1)
        this.dlSpec := spec
        try {
            assetName := spec.Has("pkg") ? spec["pkg"] : "stt-" SttEngine.ModelLanguage(this.language)
            this.dlTar := RmtPaths.Cache("Downloads\" RmtAssetsReleaseTag() "\Stt\" assetName ".download")
            urls := [spec["urls"][1]]
            minBytes := spec.Get("exactBytes", spec.Get("minBytes", 0))
            this.downloadState := "wait"
            this.dlJobId := RmtDownloadManager.Enqueue(
                GetLang("下载识别模型") " - " this.language, urls, this.dlTar, minBytes, 7200,
                ObjBindMethod(this, "_OnModelArchiveDownloaded"),
                RmtIsAssetUrl(urls[1]) ? "Common" : "", origin)
            return true
        } catch as error {
            RMTErrorShow("语音模型下载任务创建失败：" error.Message, RMT_LV_ERROR, "SttGui")
            this._ClearDownloadFiles()
            return false
        }
    }

    _OnModelArchiveDownloaded(job) {
        if (job.status == "completed" && this.dlSpec.Has("sha256")) {
            valid := false
            try valid := GetRmtAi().VerifyLocalRuntimeArchive(job.targetPath, this.dlSpec["sha256"])
            if (!valid) {
                job.status := "failed", job.error := GetLang("下载文件无效")
                try FileDelete(job.targetPath)
            }
        }
        if (job.status == "completed") {
            if (IsObject(SttGui.activeDownload) && SttGui.activeDownload != this) {
                SttGui.pendingArchives.Push({instance: this, job: job})
                return
            }
            SttGui.activeDownload := this
            this.dlTar := job.targetPath
            this.dlPid := 0
            this.downloadState := "dl"
            SetTimer(this.timerFunc, 100)
            if (SttGui.instances.Has("global"))
                SttGui.instances["global"]._RefreshUi()
            return
        }

        if (SttGui.activeDownload == this)
            SttGui.activeDownload := ""
        this.downloadState := job.status == "cancelled" ? "" : "err"
        this.dlPid := 0
        this._ClearDownloadFiles()
        SetTimer(this.timerFunc, 0)
        if (job.status != "cancelled")
            Toast.Error(GetLang("模型下载失败，请检查网络后重试"))
        if (SttGui.instances.Has("global")) {
            window := SttGui.instances["global"]
            window._RefreshUi()
            SetTimer(window.preloadFunc, -300)
        }
        SttGui._StartPendingArchive()
    }

    static _StartPendingArchive() {
        if (IsObject(SttGui.activeDownload) || !SttGui.pendingArchives.Length)
            return
        while (SttGui.pendingArchives.Length) {
            pending := SttGui.pendingArchives.RemoveAt(1)
            instance := pending.instance
            if (!IsObject(instance))
                continue
            SttGui.activeDownload := instance
            instance.dlTar := pending.job.targetPath
            instance.dlPid := 0
            instance.downloadState := "dl"
            SetTimer(instance.timerFunc, 100)
            if (SttGui.instances.Has("global"))
                SttGui.instances["global"]._RefreshUi()
            return
        }
    }

    _StartExtract() {
        try {
            ; 每次使用独立目录；tar -C 要求目标目录已存在。
            if (!FileExist(this.dlTar))
                return false
            bytes := FileGetSize(this.dlTar)
            if (this.dlSpec.Has("exactBytes") ? bytes != this.dlSpec["exactBytes"] : bytes < this.dlSpec["minBytes"])
                return false
            this.dlDir := RmtPaths.Cache("rmt-stt-model-" DllCall("GetCurrentProcessId") "-" A_TickCount "-" Random(1000, 9999))
            DirCreate(this.dlDir)
            if (this.dlSpec.Has("krokoBlocks")) {
                this.dlPid := 0
                return this._ExtractKrokoModel()
            }
            cmd := Format('"{}" -xjf "{}" -C "{}"', RmtPaths.NativeSystem("tar.exe"), this.dlTar, this.dlDir)
            Run(cmd, RmtPaths.Cache(), "Hide", &pid)
            this.dlPid := pid
            return true
        } catch as e {
            try RMTLogDiag("璇煶璇嗗埆", "瑙ｅ帇妯″瀷澶辫触: " e.Message)
            return false
        }
    }

    _ExtractKrokoModel() {
        ; Kroko 社区容器：小端 UInt 长度、JSON 头，再跟四个带长度的文件。
        spec := this.dlSpec
        source := FileOpen(this.dlTar, "r")
        headerSize := source.ReadUInt()
        if (headerSize == 0 || headerSize > 4096)
            return false
        headerBytes := Buffer(headerSize)
        if (source.RawRead(headerBytes, headerSize) != headerSize)
            return false
        header := JSON.parse(StrGet(headerBytes, headerSize, "UTF-8"))
        if (!header["free"] || header["language"]["iso"] != "IT")
            return false
        chunk := Buffer(1024 * 1024)
        for i, expected in spec["krokoBlocks"] {
            if (source.ReadUInt() != expected || source.Pos + expected > source.Length)
                return false
            target := FileOpen(RmtPaths.Join(this.dlDir, spec["files"][i]), "w")
            remaining := expected
            while (remaining > 0) {
                count := Min(remaining, chunk.Size)
                if (source.RawRead(chunk, count) != count || target.RawWrite(chunk, count) != count)
                    return false
                remaining -= count
            }
            target.Close()
        }
        if (!source.AtEOF)
            return false
        source.Close()
        FileAppend("Banafo Kroko-ASR, Italian 64-L Community model (CC BY-SA).`n"
            . "ONNX files extracted from the upstream container without modifying the weights.`n"
            . "https://huggingface.co/Banafo/Kroko-ASR`n" SttGui.ItalianModelSource "`n"
            , RmtPaths.Join(this.dlDir, "voice-models-LICENSE.txt"), "UTF-8")
        return true
    }

    _FinishExtract() {
        spec := this.dlSpec
        src := spec.Has("pkg") ? RmtPaths.Join(this.dlDir, spec["pkg"]) : this.dlDir
        files := spec.Has("files") ? spec["files"] : ["model.int8.onnx", "tokens.txt"]
        try {
            ; 校验完整文件集后再部署，避免损坏/不完整的压缩包被当作成功。
            for f in files {
                if (!FileExist(RmtPaths.Join(src, f)) || FileGetSize(RmtPaths.Join(src, f)) == 0)
                    return false
            }
            DirCreate(spec["dir"])
            for f in files
                FileCopy(RmtPaths.Join(src, f), RmtPaths.Join(spec["dir"], f), true)
            license := "voice-models-LICENSE.txt"
            if (FileExist(RmtPaths.Join(src, license)) && !spec.Has("krokoBlocks"))
                FileCopy(RmtPaths.Join(src, license), RmtPaths.Join(spec["dir"], license), true)
        } catch as e {
            try RMTLogDiag("璇煶璇嗗埆", "澶嶅埗璁稿彲鏂囦欢澶辫触: " e.Message)
            return false
        }
        return true
    }

    _ClearDownloadFiles() {
        if (this.dlTar != "") {
            try FileDelete(this.dlTar ".headers")
            try FileDelete(this.dlTar)
        }
        if (this.dlDir != "")
            try DirDelete(this.dlDir, true)
        this.dlTar := ""
        this.dlDir := ""
    }

    ; ---------- 关闭 ----------
    _Cleanup() {
        if (this != SttGui.activeDownload)
            SetTimer(this.timerFunc, 0)
        SetTimer(this.preloadFunc, 0)
        WinHotkey.UnregisterAll(this.spacePassKeys)
        this.spacePassKeys := []
        this.holdSource := ""
        this.spaceDown := false
        this._CloseAudioMeter()
        engine := InitSttEngine()
        if (this.recording)
            engine.StreamCancel()
        ; 识别中则等下一轮轮询自然结束（结果丢弃）；释放模型回收内存
        if (!engine.StreamBusy())
            engine.Close()
        this.ui := ""
        this.hasGui := false
        if (SttGui.instances.Has("global"))
            SttGui.instances.Delete("global")
        SyncToolStates()
    }

    OnClose(state := "", ctrl := "", event := "") {
        if (IsObject(this.ui))
            try this.ui.Update("Window", "Close", "")
    }
}

; 模型缺失时的下载引导（供输入弹窗等外部模块调用）。
; 包成全局函数而不是让调用方直接写 SttGui.RequestModelDownload()：
; 跨文件引用类名时，AHK 的 #Warn 会把它当成「从未赋值的局部变量」，
; 而且类定义在本文件末尾的 include 顺序也会影响解析。函数调用没有这个问题。
; language 省略时按界面语言选（与 VoiceInput 开录时的口径一致）。
SttPromptModelDownload(language := "") {
    if (language == "")
        language := SttEngine.DefaultLanguage()
    return SttGui.RequestModelDownload(language)
}
