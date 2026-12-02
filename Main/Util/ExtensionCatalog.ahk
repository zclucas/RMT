#Requires AutoHotkey v2.0

; 扩展入口共用文件校验、语音和翻译的现有清单及安装流程。
class RmtExtensionCatalog {
    static entries := []
    static requests := []
    static pending := []
    static installing := Map()

    static Init() {
        if (this.entries.Length)
            return
        names := Map("RMT.zip", "核心组件", "Input.zip", "键鼠输入", "Audio.zip", "提示音",
            "ViGEm.zip", "虚拟手柄", "Xaml.zip", "界面引擎", "OpenCV.zip", "图像识别与抓图",
            "RapidOcr.zip", "OCR（RapidOCR）", "TesseractOcr.zip", "OCR（Tesseract）",
            "AhiDriver.zip", "键鼠驱动", "Yolo.zip", "YOLO 视觉检测", "Translate.zip", "本地翻译组件",
            "Lang.zip", "界面语言", "ico.zip", "界面图标")
        bundles := Map()
        for group in RmtResourceFileGroups() {
            for file in group {
                if (!bundles.Has(file.bundle)) {
                    entry := this.NewEntry(file.bundle, names.Get(file.bundle, file.bundle), "bundle")
                    entry.url := RmtAssetsBaseUrl(RmtAssetsReleaseTag()) file.bundle
                    bundles[file.bundle] := entry
                }
                bundles[file.bundle].files.Push({fullPath: A_WorkingDir "\" file.path, entry: file.entry})
            }
        }
        voice := this.NewEntry("Voice.zip", "语音扩展", "bundle")
        voice.files := SttGui.MissingVoiceExtensionFiles(false)
        voice.url := RmtAssetsBaseUrl(RmtAssetsReleaseTag()) "Voice.zip"
        ; 翻译清单由翻译模块维护，避免后端变体新增时漏装。
        if (A_PtrSize == 8)
            bundles["Translate.zip"].files := TranslateGui.MissingRuntimeFiles(false)
        seen := Map()
        for language, info in SttEngine.LanguageModels {
            code := SttEngine.ModelLanguage(language)
            if (seen.Has(code))
                continue
            seen[code] := true
            spec := SttGui.ModelSpecs(code)[1]
            entry := this.NewEntry("stt:" code, "语音模型 · " SttEngine.LanguageModels[code].label, "stt")
            entry.language := code
            entry.url := spec["url"]
            entry.dir := spec["dir"]
            entry.bytes := spec.Get("exactBytes", 0)
            for name in spec["files"]
                entry.files.Push({fullPath: entry.dir "\" name, entry: name})
            if (!entry.bytes)
                this.pending.Push(entry)
        }
        if (A_PtrSize == 8) {
            for label, model in TranslateCommand.EngineModels {
                entry := this.NewEntry("translate:" model, "翻译模型 · " label, "translate")
                entry.model := model
                entry.url := TranslateGui._ModelUrls(model)[1]
                entry.dir := A_WorkingDir "\Plugins\Translate\models"
                entry.files.Push({fullPath: entry.dir "\" model, entry: model})
                this.pending.Push(entry)
            }
        }
        ordered := [], remaining := this.entries.Clone()
        for id in ["Voice.zip", "stt:zh-en", "stt:es", "stt:fr", "stt:de", "stt:it",
            "RapidOcr.zip", "TesseractOcr.zip", "Translate.zip",
            "translate:Index-Translate-2B.Q4_K_M.gguf", "translate:Index-Translate-9B.Q4_K_M.gguf", "Yolo.zip"] {
            for index, entry in remaining {
                if (entry.id == id) {
                    ordered.Push(entry)
                    remaining.RemoveAt(index)
                    break
                }
            }
        }
        ordered.Push(remaining*)
        this.entries := ordered
        for entry in this.entries {
            if (entry.kind == "bundle") {
                cached := RmtCacheDir() "\Downloads\" RmtAssetsReleaseTag() "\" entry.id
                if (!RmtAssetMissing(cached))
                    try entry.bytes := FileGetSize(cached)
                if (!entry.bytes)
                    this.pending.Push(entry)
            }
            if (entry.dir == "" && entry.files.Length)
                SplitPath(entry.files[1].fullPath, , &dir), entry.dir := dir
        }
    }

    static NewEntry(id, name, kind) {
        entry := {id: id, name: name, kind: kind, files: [], dir: "", url: "", bytes: 0,
            sizeDone: false, installed: false, busy: false, detail: ""}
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
            entry.busy := this.installing.Has(entry.id)
            for job in jobs {
                if (job.status != "queued" && job.status != "downloading")
                    continue
                for url in job.urls {
                    if (url == entry.url) {
                        entry.busy := true
                        if (job.expectedBytes > 0)
                            entry.bytes := job.expectedBytes
                        break
                    }
                }
            }
            if (entry.kind == "stt" && IsObject(SttGui.activeDownload)
                && SttEngine.ModelLanguage(SttGui.activeDownload.language) == entry.language)
                entry.busy := true
            state := GetLang(entry.busy ? "下载中" : entry.installed ? "已安装" : "未安装")
            size := entry.bytes > 0 ? GetLang("下载大小") " " this.SizeText(entry.bytes)
                : GetLang(entry.sizeDone ? "下载大小暂不可用" : "正在读取下载大小")
            entry.detail := state " · " size
            if (localBytes > 0)
                entry.detail .= " · " GetLang("已占用") " " this.SizeText(localBytes)
        }
        return this.entries
    }

    ; HEAD 异步读取发布文件的 Content-Length，同时最多两个请求，避免阻塞界面。
    static PollSizes() {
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
            } catch {
                done := true
            }
            if (A_TickCount - item.started > 12000) {
                try item.req.Abort()
                done := true
            }
            if (done) {
                this.requests.RemoveAt(index)
                if (!item.entry.bytes && !item.fallback && (url := RmtDownloadDirectUrl(item.entry.url)) != "") {
                    this.StartSizeRequest(item.entry, url, true)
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
        } catch {
            entry.sizeDone := true
        }
    }

    static Activate(id) {
        for entry in this.Snapshot() {
            if (entry.id != id)
                continue
            if (entry.busy)
                return
            if (entry.installed) {
                if (DirExist(entry.dir))
                    Run('"' entry.dir '"')
                return
            }
            if (entry.kind == "stt") {
                SttGui.RequestModelDownload(entry.language)
            } else if (entry.kind == "translate") {
                TranslateGui.BeginModelDownload(entry.model)
            } else {
                target := RmtCacheDir() "\Downloads\" RmtAssetsReleaseTag() "\" entry.id
                RmtDownloadManager.Enqueue(GetLang(entry.name), [entry.url], target, 1, 7200,
                    ObjBindMethod(this, "OnBundleDownloaded", entry))
            }
            return
        }
    }

    static OnBundleDownloaded(entry, job) {
        if (job.status != "completed")
            return
        this.installing[entry.id] := true
        SetTimer(ObjBindMethod(this, "InstallBundle", entry, job.targetPath), -1)
    }

    static InstallBundle(entry, path) {
        try {
            missing := []
            for file in entry.files
                if (RmtAssetMissing(file.fullPath))
                    missing.Push(file)
            if (missing.Length && RmtExtractAssetBundle(path, missing, RmtSilentDownloadProgress()) != "ok")
                throw Error(GetLang("扩展解压失败，请重试") ": " GetLang(entry.name))
            if (entry.id == "Voice.zip")
                try MyMainWin.RefreshVoiceExtensionButton()
            if (entry.id == "Yolo.zip")
                Yolo.ResetDll()
            Toast.Success(GetLang(entry.name) " · " GetLang("已安装"))
        } catch as error {
            Toast.Error(error.Message)
        } finally {
            this.installing.Delete(entry.id)
        }
    }
}
