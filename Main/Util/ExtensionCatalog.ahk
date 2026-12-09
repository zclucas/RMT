#Requires AutoHotkey v2.0

; 按需下载的模型与外部组件，共用现有下载及安装流程。
class RmtExtensionCatalog {
    static entries := []
    static requests := []
    static pending := []

    static Init() {
        if (this.entries.Length)
            return
        if (RmtViiperSetup.Supported()) {
            spec := RmtViiperSetup.Spec()
            entry := this.NewEntry("viiper", "VIIPER", "viiper")
            entry.description := "通过 USBIP 模拟键盘、鼠标输入"
            entry.url := spec.urls[1], entry.urls := spec.urls.Clone(), entry.bytes := spec.bytes
            entry.icon := 0xE765, entry.driver := "viiper"
            entry.dir := RmtCacheDir() "\Downloads\VIIPER\" RmtViiperSetup.Version
            entry.files.Push({fullPath: RmtViiperSetup.InstallerPath(), entry: spec.name})
        }
        ; 安装包与系统安装状态分开管理，只登记安装器，不包含运行库或卸载脚本。
        for spec in [["ahi", "AHI", "Plugins\AhiDriver\installer", "install-interception.exe", "为指定键盘、鼠标发送驱动输入", "keyboard-driver", 0xE765],
            ["vigem", "ViGEm", "Plugins\ViGEm\installer", "ViGEmBus.exe", "模拟 Xbox 360 与 DS4 虚拟手柄", "gamepad-driver", 0xE7FC]] {
            entry := this.NewEntry("driver-installer:" spec[1], spec[2], "driver-installer")
            entry.driver := spec[1], entry.category := spec[6], entry.icon := spec[7]
            entry.description := spec[5], entry.dir := A_WorkingDir "\" spec[3]
            entry.files.Push({fullPath: entry.dir "\" spec[4], entry: spec[4]})
            entry.sizeDone := true
        }
        entry := this.NewEntry("tesseract", "Tesseract OCR", "asset")
        entry.icon := 0xE8D2
        entry.module := "ocr-tesseract"
        entry.description := "多语言文字识别引擎。"
        entry.dir := A_WorkingDir "\Plugins\TesseractOcr"
        ; 固定组件版本与哈希清单，开发版无需等待整包发行。
        entry.url := RmtAssetsBaseUrl("Common") "TesseractOcr_" (A_PtrSize == 8 ? "x64" : "x86") ".zip"
        entry.urls := [entry.url]
        if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
            entry.urls.Push(alternative)
        for file in RmtTesseractResourceFiles()
            entry.files.Push({fullPath: A_WorkingDir "\" file.path, entry: file.entry})
        this.pending.Push(entry)
        this.AddAiModels()
        this.AddOcrModels()
        this.AddYoloModels()
        entry := this.NewEntry("yolo", "YOLO", "yolo")
        entry.icon := 0xE714
        entry.description := "YOLO 推理组件，需另下载模型"
        entry.dir := Yolo.Dir()
        entry.url := RmtAssetsBaseUrl("Common") "Yolo_" (A_PtrSize == 8 ? "x64" : "x86") ".zip"
        entry.urls := [entry.url]
        if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
            entry.urls.Push(alternative)
        for name in Yolo.Files
            entry.files.Push({fullPath: entry.dir "\" name, entry: name})
        ; 2026-12-09 已用范围 GET 核实 GitCode/GitHub 的双架构组件。
        entry.bytes := A_PtrSize == 8 ? 7845099 : 6667515
        ; 其他随软件发行的运行库不重复列出；缺失修复仍由文件校验负责。
        if (A_PtrSize == 8) {
            for label, model in TranslateCommand.EngineModels {
                shortName := RegExMatch(model, "-(\d+B)\.", &match) ? match[1] : label
                entry := this.NewEntry("translate:" model, "翻译模型 · " shortName, "translate")
                entry.description := "离线翻译文本，支持多种语言"
                entry.model := model
                entry.urls := TranslateGui._ModelUrls(model)
                entry.url := entry.urls[1]
                entry.icon := 0xE8F2
                entry.dir := A_WorkingDir "\Plugins\Translate\models"
                entry.files.Push({fullPath: entry.dir "\" model, entry: model})
                this.pending.Push(entry)
            }
        }
        languages := Map("zh-en", "中英文", "es", "西班牙语", "fr", "法语", "de", "德语", "it", "意大利语")
        seen := Map()
        for language, info in SttEngine.LanguageModels {
            code := SttEngine.ModelLanguage(language)
            if (seen.Has(code))
                continue
            seen[code] := true
            spec := SttGui.ModelSpecs(code)[1]
            entry := this.NewEntry("stt:" code, "语音模型 · " SttEngine.LanguageModels[code].label, "stt")
            entry.language := code
            entry.description := Format(GetLang("将语音实时转换为{}"), GetLang(languages.Get(code, info.label)))
            entry.url := spec["url"]
            entry.urls := [entry.url]
            if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
                entry.urls.Push(alternative)
            entry.icon := 0xE720
            entry.dir := spec["dir"]
            entry.bytes := spec.Get("exactBytes", 0)
            for name in spec["files"]
                entry.files.Push({fullPath: entry.dir "\" name, entry: name})
            if (!entry.bytes)
                this.pending.Push(entry)
        }
        for entry in this.entries
            if (entry.bytes)
                entry.sizeDone := true
    }

    static Bundle(id, name, category, archive, dir, files, description) {
        entry := this.NewEntry(id, name, "bundle")
        entry.category := category, entry.archive := archive, entry.dir := dir
        entry.description := description, entry.icon := category == "ocr" ? 0xE8D2 : 0xE714
        entry.url := RmtAssetsBaseUrl("Common") archive, entry.urls := [entry.url]
        if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
            entry.urls.Push(alternative)
        for file in files
            entry.files.Push({fullPath: dir "\" file, entry: file})
        this.pending.Push(entry)
        return entry
    }

    static AddAiModels() {
        for name, spec in AiLocalModels.Models {
            entry := this.NewEntry("ai:" name, name, "ai")
            entry.description := spec.description
            entry.icon := 0xE99A, entry.dir := AiLocalModels.Dir() "\models"
            entry.url := AiLocalModels.ModelUrl(name), entry.urls := [entry.url], entry.bytes := spec.bytes
            entry.files := AiLocalModels.ModelFiles(name)
        }
    }

    static AddOcrModels() {
        rapid := this.Bundle("rapid-models", "RapidOCR · PP-OCRv6 tiny", "ocr", "RapidOcrModels_PP-OCRv6_tiny.zip",
            A_WorkingDir "\Plugins\RapidOcr\ch_models",
            ["ch_PP-OCRv6_det.onnx", "ch_PP-OCRv6_rec.onnx", "ppocrv6_tiny_dict.txt", "LICENSE.txt"],
            "统一识别49种语言，不含日语")
        rapid.module := "ocr-rapid", rapid.rapidModel := "tiny"
        for grade in ["small", "medium"] {
            rapid := this.Bundle("rapid-models:" grade, "RapidOCR · PP-OCRv6 " grade, "ocr", "RapidOcrModels_PP-OCRv6_" grade ".zip",
                A_WorkingDir "\Plugins\RapidOcr\models\" grade,
                ["PP-OCRv6_det_" grade ".onnx", "PP-OCRv6_rec_" grade ".onnx", "ppocrv6_" grade "_dict.txt", "LICENSE.txt"],
                grade == "medium" ? "高精度模型，统一识别50种语言" : "均衡模型，统一识别50种语言")
            rapid.module := "ocr-rapid", rapid.rapidModel := grade
        }
        for code in ["chi_sim", "eng", "chi_tra", "deu", "spa", "fra", "ita", "tur"] {
            label := OcrLanguages.Tesseract[code]
            entry := this.Bundle("tess-lang:" code, "Tesseract · " GetLang(label), "ocr", "TesseractLang_" code ".zip",
                A_WorkingDir "\Plugins\TesseractOcr\tessdata", [code ".traineddata", code "-LICENSE.txt"],
                "Tesseract 识别语言包")
            entry.module := "ocr-tesseract"
        }
    }

    static AddYoloModels() {
        entry := this.Bundle("yolo-model:detect", "YOLO26n", "vision", "YoloModel_yolo26n_ultralytics.zip",
            A_WorkingDir "\Plugins\YOLO\models", ["yolo26n.onnx", "yolo26n-LICENSE.txt"],
            "通用目标检测，支持80类物体")
        entry.bytes := 8848446 ; 已核实的下载包大小；模型本体为 9941957 字节。
        entry.modelName := "YOLO26n", entry.modelFile := "yolo26n.onnx", entry.task := "detect"
    }

    static NewEntry(id, name, kind) {
        entry := {id: id, name: name, kind: kind, description: "", files: [], dir: "", url: "", urls: [], icon: 0xEA86, bytes: 0,
            sizeDone: false, installed: false, busy: false, installing: false, detail: ""}
        this.entries.Push(entry)
        return entry
    }

    static SizeText(bytes) {
        if (bytes >= 1073741824)
            return Format("{:.2f} GB", bytes / 1073741824)
        return Format("{:.1f} MB", bytes / 1048576)
    }

    static Snapshot() {
        this.Init()
        this.PollSizes()
        jobs := RmtDownloadManager.Snapshot()
        for entry in this.entries {
            installed := true, localBytes := 0
            for file in entry.files {
                if (RmtAssetMissing(file.fullPath))
                    installed := false
                else
                    try localBytes += FileGetSize(file.fullPath)
            }
            entry.installed := installed && entry.files.Length > 0
            if (entry.kind == "ai") {
                entry.installed := AiLocalModels.ModelComplete(entry.name)
                entry.selected := MainSoftData.AiProvider == "local" && MainSoftData.AiModel == entry.name
            }
            if entry.HasOwnProp("rapidModel")
                entry.selected := entry.installed && MainSoftData.RapidOcrModel == entry.rapidModel
            if (entry.kind == "viiper")
                entry.installed := RmtViiperSetup.HasInstaller()
            entry.busy := entry.installing
            for job in jobs {
                if (job.status != "queued" && job.status != "downloading")
                    continue
                for url in job.urls {
                    if (this.HasUrl(entry, url)) {
                        entry.busy := true
                        if (entry.kind != "ai" && job.expectedBytes > 0)
                            entry.bytes := job.expectedBytes
                        break
                    }
                }
            }
            if (entry.kind == "stt" && IsObject(SttGui.activeDownload)
                && SttEngine.ModelLanguage(SttGui.activeDownload.language) == entry.language)
                entry.busy := true
            if (entry.HasOwnProp("driver"))
                entry.busy := entry.busy || RmtDriverCatalog.running.Has(entry.driver)
            size := entry.bytes > 0 ? this.SizeText(entry.bytes)
                : GetLang(entry.sizeDone ? "下载大小暂不可用" : "正在读取下载大小")
            entry.detail := entry.installed && localBytes > 0 ? this.SizeText(localBytes) : size
        }
        return this.entries
    }

    ; HEAD 异步读取发布文件的 Content-Length，同时最多两个请求，避免阻塞界面。
    static PollSizes() {
        if (!MainSoftData.IsDataReport)
            return
        count := this.requests.Length
        loop count {
            index := count - A_Index + 1
            item := this.requests[index]
            done := false
            try {
                if (item.req.WaitForResponse(0)) {
                    if (item.req.Status >= 200 && item.req.Status < 300
                        && !InStr(item.req.GetResponseHeader("Content-Type"), "text/html"))
                        item.entry.bytes := Max(0, Integer(item.req.GetResponseHeader("Content-Length")))
                    done := true
                }
            } catch as e {
                try RMTLogDiag("扩展", "获取扩展大小失败: " e.Message)
                done := true
            }
            if (A_TickCount - item.started > 12000) {
                try item.req.Abort()
                done := true
            }
            if (done) {
                this.requests.RemoveAt(index)
                if (!item.entry.bytes && !item.fallback && item.entry.urls.Length > 1) {
                    this.StartSizeRequest(item.entry, item.entry.urls[2], true)
                } else {
                    item.entry.sizeDone := true
                }
            }
        }
        while (this.requests.Length < 2 && this.pending.Length) {
            entry := this.pending.RemoveAt(1)
            this.StartSizeRequest(entry, entry.url)
        }
    }

    static StartSizeRequest(entry, url, fallback := false) {
        try {
            req := ComObject("WinHttp.WinHttpRequest.5.1")
            ; Win7 默认协议可能未启用 TLS 1.2；仍保留系统证书校验。
            try req.Option[9] := 0x800
            req.SetTimeouts(2500, 2500, 2500, 5000)
            req.Open("HEAD", url, true)
            req.SetRequestHeader("User-Agent", "RMT-Extensions")
            req.Send()
            this.requests.Push({entry: entry, req: req, started: A_TickCount, fallback: fallback})
        } catch as e {
            try RMTLogDiag("扩展", "发起下载请求失败: " e.Message)
            entry.sizeDone := true
        }
    }

    static HasUrl(entry, url) {
        if (entry.kind == "ai") {
            for file in entry.files
                if (file.url == url)
                    return true
        }
        for candidate in entry.urls
            if (candidate == url)
                return true
        return false
    }

    static SourceTip(url) => RmtDownloadSourceName(url)

    ; Platform marks: Simple Icons (CC0), downloaded from https://cdn.jsdelivr.net/npm/simple-icons@latest/icons/{slug}.svg
    ; Marks identify download sources; their trademarks belong to the respective owners.
    static SourceLogoXaml(url) {
        static paths := Map(
            "GitHub", "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12",
            "GitCode", "m15.585 4.586.486-.274q.032.17.06.303c.032.158.06.289.072.418.103 1.118.665 1.941 1.462 2.127 1.165.27 2.264-.177 2.856-1.164.711-1.184.403-2.634-.808-3.507C16.346.061 12.647-.609 8.663.56.072 3.095-2.867 13.65 3.23 20.122c2.608 2.769 5.92 3.964 9.68 3.873 4.817-.113 8.285-2.513 10.5-6.674 1.57-2.952-.137-6.178-3.405-6.849a21 21 0 0 0-5.675-.362 4.8 4.8 0 0 0-1.805.548c-.625.325-.805.998-.735 1.666.065.608.531.972 1.086 1.064 1.118.175 2.25.277 3.378.37.327.027.657.03.986.033.473.005.944.01 1.405.086 1.314.217 1.766 1.284 1.09 2.425a4.7 4.7 0 0 1-.577.766 6.55 6.55 0 0 1-3.318 1.964c-2.333.57-4.669.603-6.99-.13-2.645-.835-4.221-2.777-4.277-5.392A9.1 9.1 0 0 1 5.76 8.907c.36-.654.558-1.327.503-2.067a26 26 0 0 1-.05-.972l-.025-.565q.401.084.792.212c1.011.406 2.007.592 3.102.294a5.6 5.6 0 0 1 1.902-.122 4.76 4.76 0 0 0 2.921-.714c.218-.128.439-.251.681-.387",
            "ModelScope", "M2.667 5.333V8H0v5.333h2.667v-2.666H.5V8.5h2.166v2.166h2.666V8H8V5.333Zm0 8v5.334H8V16H5.333v-2.667Zm13.333-8V8h2.667v2.667h2.666V8.5H23.5v2.166h-2.166v2.666H24V8h-2.667V5.333Zm5.333 8h-2.666V16H16v2.667h5.333zM8 10.667v2.666h2.667v-2.666zm2.667 2.666V16h2.666v-2.667zm2.666 0H16v-2.666h-2.667z",
            "Hugging Face", "M12.025 1.13c-5.77 0-10.449 4.647-10.449 10.378 0 1.112.178 2.181.503 3.185.064-.222.203-.444.416-.577a.96.96 0 0 1 .524-.15c.293 0 .584.124.84.284.278.173.48.408.71.694.226.282.458.611.684.951v-.014c.017-.324.106-.622.264-.874s.403-.487.762-.543c.3-.047.596.06.787.203s.31.313.4.467c.15.257.212.468.233.542.01.026.653 1.552 1.657 2.54.616.605 1.01 1.223 1.082 1.912.055.537-.096 1.059-.38 1.572.637.121 1.294.187 1.967.187.657 0 1.298-.063 1.921-.178-.287-.517-.44-1.041-.384-1.581.07-.69.465-1.307 1.081-1.913 1.004-.987 1.647-2.513 1.657-2.539.021-.074.083-.285.233-.542.09-.154.208-.323.4-.467a1.08 1.08 0 0 1 .787-.203c.359.056.604.29.762.543s.247.55.265.874v.015c.225-.34.457-.67.683-.952.23-.286.432-.52.71-.694.257-.16.547-.284.84-.285a.97.97 0 0 1 .524.151c.228.143.373.388.43.625l.006.04a10.3 10.3 0 0 0 .534-3.273c0-5.731-4.678-10.378-10.449-10.378M8.327 6.583a1.5 1.5 0 0 1 .713.174 1.487 1.487 0 0 1 .617 2.013c-.183.343-.762-.214-1.102-.094-.38.134-.532.914-.917.71a1.487 1.487 0 0 1 .69-2.803m7.486 0a1.487 1.487 0 0 1 .689 2.803c-.385.204-.536-.576-.916-.71-.34-.12-.92.437-1.103.094a1.487 1.487 0 0 1 .617-2.013 1.5 1.5 0 0 1 .713-.174m-10.68 1.55a.96.96 0 1 1 0 1.921.96.96 0 0 1 0-1.92m13.838 0a.96.96 0 1 1 0 1.92.96.96 0 0 1 0-1.92M8.489 11.458c.588.01 1.965 1.157 3.572 1.164 1.607-.007 2.984-1.155 3.572-1.164.196-.003.305.12.305.454 0 .886-.424 2.328-1.563 3.202-.22-.756-1.396-1.366-1.63-1.32q-.011.001-.02.006l-.044.026-.01.008-.03.024q-.018.017-.035.036l-.032.04a1 1 0 0 0-.058.09l-.014.025q-.049.088-.11.19a1 1 0 0 1-.083.116 1.2 1.2 0 0 1-.173.18q-.035.029-.075.058a1.3 1.3 0 0 1-.251-.243 1 1 0 0 1-.076-.107c-.124-.193-.177-.363-.337-.444-.034-.016-.104-.008-.2.022q-.094.03-.216.087-.06.028-.125.063l-.13.074q-.067.04-.136.086a3 3 0 0 0-.135.096 3 3 0 0 0-.26.219 2 2 0 0 0-.12.121 2 2 0 0 0-.106.128l-.002.002a2 2 0 0 0-.09.132l-.001.001a1.2 1.2 0 0 0-.105.212q-.013.036-.024.073c-1.139-.875-1.563-2.317-1.563-3.203 0-.334.109-.457.305-.454m.836 10.354c.824-1.19.766-2.082-.365-3.194-1.13-1.112-1.789-2.738-1.789-2.738s-.246-.945-.806-.858-.97 1.499.202 2.362c1.173.864-.233 1.45-.685.64-.45-.812-1.683-2.896-2.322-3.295s-1.089-.175-.938.647 2.822 2.813 2.562 3.244-1.176-.506-1.176-.506-2.866-2.567-3.49-1.898.473 1.23 2.037 2.16c1.564.932 1.686 1.178 1.464 1.53s-3.675-2.511-4-1.297c-.323 1.214 3.524 1.567 3.287 2.405-.238.839-2.71-1.587-3.216-.642-.506.946 3.49 2.056 3.522 2.064 1.29.33 4.568 1.028 5.713-.624m5.349 0c-.824-1.19-.766-2.082.365-3.194 1.13-1.112 1.789-2.738 1.789-2.738s.246-.945.806-.858.97 1.499-.202 2.362c-1.173.864.233 1.45.685.64.451-.812 1.683-2.896 2.322-3.295s1.089-.175.938.647-2.822 2.813-2.562 3.244 1.176-.506 1.176-.506 2.866-2.567 3.49-1.898-.473 1.23-2.037 2.16c-1.564.932-1.686 1.178-1.464 1.53s3.675-2.511 4-1.297c.323 1.214-3.524 1.567-3.287 2.405.238.839 2.71-1.587 3.216-.642.506.946-3.49 2.056-3.522 2.064-1.29.33-4.568 1.028-5.713-.624")
        name := this.SourceTip(url)
        if (!paths.Has(name))
            return '<TextBlock Text="' Chr(0xE774) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16"/>'
        color := name == "GitCode" ? "#DA203E" : name == "ModelScope" ? "#624AFF" : name == "Hugging Face" ? "#EAAA00" : "{DynamicResource TextMain}"
        return '<Path Width="17" Height="17" Stretch="Uniform" Fill="' color '" Data="F1 ' paths[name] '"/>'
    }

    static Activate(id, backup := false) {
        global SettingFile, SettingSection, MyMainWin
        for entry in this.Snapshot() {
            if (entry.id != id)
                continue
            if (entry.busy)
                return
            if (entry.installed) {
                if (entry.kind == "ai") {
                    AiLocalModels.Select(entry.name)
                    return
                }
                if entry.HasOwnProp("rapidModel") {
                    MainSoftData.RapidOcrModel := entry.rapidModel
                    CfgWrite(entry.rapidModel, SettingFile, SettingSection, "RapidOcrModel")
                    Cfg_FlushFile(SettingFile)
                    HotReloadPublish(0, 0)
                    if (IsSet(MyMainWin) && IsObject(MyMainWin))
                        try MyMainWin._RefreshOcrLanguage()
                    return
                }
                if (DirExist(entry.dir))
                    Run('"' entry.dir '"')
                return
            }
            RmtDownloadManager.RequireOnline()
            urls := entry.urls.Clone()
            urls := [urls[backup && urls.Length > 1 ? 2 : 1]]
            if (entry.kind == "asset" || entry.kind == "yolo" || entry.kind == "bundle") {
                ; Tesseract 保留完整组件缓存名，避免复用此前缺许可证的旧 ZIP。
                archive := entry.kind == "bundle" ? entry.archive : (entry.kind == "yolo" ? "Yolo_" : "TesseractOcr_20261203_") (A_PtrSize == 8 ? "x64" : "x86") ".zip"
                target := RmtCacheDir() "\Downloads\Common\" archive
                RmtDownloadManager.Enqueue(entry.name, urls, target, 1024, 120,
                    ObjBindMethod(this, "InstallAsset", entry), "Common")
            } else if (entry.kind == "stt")
                SttGui._BeginModelDownload(entry.language, urls[1])
            else if (entry.kind == "ai")
                AiLocalModels.DownloadModel(entry.name)
            else if (entry.kind == "translate")
                TranslateGui.BeginModelDownload(entry.model, urls)
            else if (entry.kind == "viiper")
                RmtViiperSetup.Download(urls)
            return
        }
    }

    static InstallAsset(entry, job) {
        if (job.status != "completed")
            return
        entry.installing := true
        try {
            if (RmtExtractAssetBundle(job.targetPath, entry.files, RmtSilentDownloadProgress()) != "ok") {
                job.status := "failed"
                job.error := GetLang("扩展解压失败，请重试")
                Toast.Error(job.error)
            } else {
                if (entry.kind == "yolo")
                    Yolo.ResetDll()
                if (entry.HasOwnProp("modelFile")) {
                    ; 不覆盖用户已登记的同名模型。
                    name := entry.modelName
                    if (YoloModelStore.Get(name) != "" && YoloModelStore.ResolvePath(name) != entry.dir "\" entry.modelFile)
                        name .= " (RMT)"
                    if (YoloModelStore.Get(name) == "" || YoloModelStore.ResolvePath(name) == entry.dir "\" entry.modelFile) {
                        YoloModelStore.Set(name, "Plugins\YOLO\models\" entry.modelFile)
                        YoloModelStore.SetTask(name, entry.task)
                    }
                }
            }
        } finally entry.installing := false
    }

    static Delete(id) {
        for entry in this.Snapshot() {
            if (entry.id != id)
                continue
            if (entry.kind == "ai" && entry.selected)
                throw Error(GetLang("请先切换 AI 模型，再删除当前模型。"))
            if (entry.busy)
                throw Error(GetLang("扩展正在下载或安装，请稍后重试。"))
            ; 只删除清单内文件，保留目录中的其他文件；先检查占用，避免删除到一半才失败。
            for file in entry.files {
                path := file.fullPath
                if (!FileExist(path))
                    continue
                if (InStr(path, "*") || InStr(path, "?") || InStr(FileExist(path), "D"))
                    throw Error(GetLang("扩展文件路径无效。"))
                handle := DllCall("CreateFileW", "Str", path, "UInt", 0x10000, "UInt", 0,
                    "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
                if (handle == -1)
                    throw Error(GetLang("扩展文件正在使用或无法删除，请停止相关功能后重试。"))
                DllCall("CloseHandle", "Ptr", handle)
            }
            for file in entry.files
                if (FileExist(file.fullPath))
                    FileDelete(file.fullPath)
            for job in RmtDownloadManager.Snapshot() {
                for url in job.urls {
                    if (this.HasUrl(entry, url)) {
                        RmtDownloadManager.Delete(job.id)
                        break
                    }
                }
            }
            return
        }
    }
}
