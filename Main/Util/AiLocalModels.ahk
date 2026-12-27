#Requires AutoHotkey v2.0
#Include AiRequestPolicy.ahk

; 本地模型、下载目录与推理组件使用同一份定义；无需安装或配置第三方服务。
class AiLocalModels {
    static Endpoint := "rmt-local://qwen"
    static RuntimeVersion := "b12977"
    static RuntimeBytes := 38599391
    static RuntimeHash := "7eb25d19b6279242eadcd6bca45a1ffb2660b7de7fe074014ae6e2dc739c511f"
    static Models := Map(
        "Qwen3.5-4B", {msRevision: "167b4afc359863325cb4164418c715421b4e9118", revision: "e87f176479d0855a907a41277aca2f8ee7a09523", bytes: 2740937888, projectorBytes: 672423616, description: "建议8GB显存+16GB内存"},
        "Qwen3.5-9B", {msRevision: "ae90f0d1c1be2b9250b0ef68265615f6fe3c777b", revision: "3885219b6810b007914f3a7950a8d1b469d598a5", bytes: 5680522464, projectorBytes: 918166080, description: "建议16GB显存+32GB内存"},
        "Qwen4-35B-A3B", {msRevision: "665334bb323f5d8132b7589111c5e794695a14a1", revision: "252c8a4e6592fd0e6e9a603f0230eb55eddcbe5c", bytes: 35184587040, projectorBytes: 899283200,
            description: "建议24GB显存+64GB内存",
            files: [
                {file: "Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf", remote: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf", bytes: 23664328800},
                {file: "Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf", remote: "UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf", bytes: 11520258240}]})

    static IsEndpoint(url) => RTrim(Trim(url), "/") == this.Endpoint
    static IsModel(model) => this.Models.Has(model)
    static Dir() {
        return RmtPaths.App("Plugins\AI")
    }
    ; 分片保持上游文件名；llama-server 从首片自动读取其余分片。
    static ModelFiles(model) {
        spec := this.Models[model]
        files := spec.HasOwnProp("files") ? spec.files : [{file: model "-Q4_K_M.gguf", remote: model "-Q4_K_M.gguf", bytes: spec.bytes}]
        result := []
        for file in files
            result.Push({fullPath: RmtPaths.Join(this.Dir(), "models\" file.file), entry: file.file,
                urls: this.FileUrls(model, file.remote), bytes: file.bytes})
        return result
    }
    static ModelPath(model) => this.ModelFiles(model)[1].fullPath
    static FileUrls(model, remote) {
        spec := this.Models[model]
        return ["https://modelscope.cn/models/unsloth/" model "-GGUF/resolve/" spec.msRevision "/" remote,
            "https://huggingface.co/unsloth/" model "-GGUF/resolve/" spec.revision "/" remote]
    }
    ; 分片重试与按需下载的视觉模型沿用该模型最近一次选择。
    static SourceIndex(model) {
        global SettingFile, SettingSection
        return CfgRead(SettingFile, SettingSection, "AiModelSource." model, "") == "HuggingFace" ? 2 : 1
    }
    static ModelComplete(model) {
        for file in this.ModelFiles(model)
            if (!this.Complete(file.fullPath, file.bytes))
                return false
        return true
    }
    static DownloadModel(model, backup := unset) {
        global SettingFile, SettingSection
        if (IsSet(backup))
            CfgWrite(backup ? "HuggingFace" : "ModelScope", SettingFile, SettingSection, "AiModelSource." model)
        source := IsSet(backup) ? (backup ? 2 : 1) : this.SourceIndex(model)
        jobs := []
        for file in this.ModelFiles(model)
            if (!this.Complete(file.fullPath, file.bytes))
                jobs.Push(RmtDownloadManager.Enqueue(file.entry, [file.urls[source]], file.fullPath, file.bytes, 7200,
                    ObjBindMethod(this, "_OnModelDownloaded", model)))
        return jobs
    }

    static _OnModelDownloaded(model, job) {
        global MainSoftData, MyMainWin, SettingFile, SettingSection
        ; 分片可乱序完成，只有最后一片落盘后才更新配置和下拉框。
        if (job.status != "completed" || !A_Is64bitOS || !this.ModelComplete(model))
            return
        localProvider := MainSoftData.AiProvider == "local"
        hasMain := IsSet(MyMainWin) && IsObject(MyMainWin)
        if (Trim(MainSoftData.AiApiKey) == ""
            && Trim(CfgRead(SettingFile, SettingSection, "AiApiKey", "")) == ""
            && (localProvider ? MainSoftData.AiModel == "" : !AiAssist.IsConfigured())
            && (!hasMain || !MyMainWin._HasPendingAiKey()) && AiSettingGui.CanAutoSelectLocal()) {
            this.Select(model)
            AiSettingGui.SyncCurrent()
            return
        }
        if (localProvider && hasMain)
            try MyMainWin._RefreshAiSettingsUi()
        AiSettingGui.RefreshLocalModels()
    }

    ; 下载仍由分片任务并发执行；展示时按完整模型汇总，已完成的分片也计入总进度。
    static DownloadSnapshot(jobs) {
        byPath := Map(), grouped := Map(), result := []
        for job in jobs
            byPath[StrLower(job.targetPath)] := job
        for model, spec in this.Models {
            files := this.ModelFiles(model)
            if (files.Length < 2)
                continue
            ids := [], received := 0, total := 0, downloading := false, queued := false
            failed := false, cancelled := false, error := ""
            for file in files {
                total += file.bytes
                path := StrLower(file.fullPath)
                if (byPath.Has(path)) {
                    job := byPath[path]
                    ids.Push(job.id), grouped[job.id] := true
                    received += job.status == "completed" ? file.bytes : Min(file.bytes, Max(0, job.receivedBytes))
                    downloading := downloading || job.status == "downloading"
                    queued := queued || job.status == "queued"
                    failed := failed || job.status == "failed"
                    cancelled := cancelled || job.status == "cancelled"
                    if (job.error != "")
                        error .= (error == "" ? "" : "`n") job.error
                } else if (this.Complete(file.fullPath, file.bytes))
                    received += file.bytes
                else
                    failed := true
            }
            if (!ids.Length)
                continue
            status := downloading ? "downloading" : queued ? "queued" : failed ? "failed" : cancelled ? "cancelled" : "completed"
            result.Push({id: "ai-model:" model, model: model, name: model, targetPath: files[1].fullPath,
                jobIds: ids, status: status, receivedBytes: received, expectedBytes: total, error: error})
        }
        for job in jobs
            if (!grouped.Has(job.id))
                result.Push(job)
        return result
    }

    static ProjectorPath(model) => RmtPaths.Join(this.Dir(), "models\" model "-mmproj-F16.gguf")
    static RuntimeDir() => RmtPaths.Join(this.Dir(), "runtime\" this.RuntimeVersion)
    static Executable() => RmtPaths.Join(this.RuntimeDir(), "llama-server.exe")
    static RuntimeUrl() => "https://github.com/ggml-org/llama.cpp/releases/download/" this.RuntimeVersion "/llama-" this.RuntimeVersion "-bin-win-vulkan-x64.zip"

    ; 自动准备时不弹窗，手动重试时可为依赖项改选来源。
    static DependencyUrls(job) {
        runtime := this.RuntimeUrl()
        if (job.urls[1] == runtime || job.urls[1] == RmtGitHubAcceleratedUrl(runtime))
            return [runtime, RmtGitHubAcceleratedUrl(runtime)]
        for model in this.Models
            if (job.targetPath = this.ProjectorPath(model))
                return this.FileUrls(model, "mmproj-F16.gguf")
        return []
    }

    static Complete(path, bytes) {
        try return FileExist(path) && FileGetSize(path) == bytes
        return false
    }

    static AvailableModels(requireAny := false) {
        result := []
        if (A_Is64bitOS)
            for model, spec in this.Models
                if (this.ModelComplete(model))
                    result.Push(model)
        if (requireAny && !result.Length)
            throw Error(GetLang("请先在“模型”页下载本地 AI 模型。"))
        return result
    }

    static RequireModel(model) {
        if (!A_Is64bitOS)
            throw Error(GetLang("本地 AI 模型需要 64 位 Windows。"))
        if (!this.IsModel(model) || !this.ModelComplete(model))
            throw Error(GetLang("请先在“模型”页下载本地 AI 模型。"))
    }

    static RuntimeFiles() {
        result := []
        for name in ["llama-server.exe", "llama-server-impl.dll", "llama-common.dll", "llama.dll", "mtmd.dll", "ggml.dll", "ggml-base.dll", "ggml-vulkan.dll", "ggml-rpc.dll", "libomp.dll",
            "ggml-cpu-alderlake.dll", "ggml-cpu-cannonlake.dll", "ggml-cpu-cascadelake.dll", "ggml-cpu-cooperlake.dll", "ggml-cpu-haswell.dll", "ggml-cpu-icelake.dll", "ggml-cpu-ivybridge.dll",
            "ggml-cpu-piledriver.dll", "ggml-cpu-sandybridge.dll", "ggml-cpu-sapphirerapids.dll", "ggml-cpu-skylakex.dll", "ggml-cpu-sse42.dll", "ggml-cpu-x64.dll", "ggml-cpu-zen4.dll", "LICENSE-LLVM-OpenMP"]
            result.Push({fullPath: RmtPaths.Join(this.RuntimeDir(), name), entry: name})
        return result
    }

    static RuntimeReady() {
        for file in this.RuntimeFiles()
            if (!FileExist(file.fullPath))
                return false
        return true
    }

    static RequireRuntime() {
        if (!this.RuntimeReady())
            throw Error(GetLang("本地推理组件未就绪，请在下载管理中重试。"))
    }

    static Prepare(model, messagesJson) {
        jobs := []
        if (!this.RuntimeReady()) {
            archive := RmtPaths.Cache("Downloads\AI\llama-" this.RuntimeVersion "-vulkan-x64.zip")
            jobs.Push(RmtDownloadManager.Enqueue(GetLang("本地推理组件"), [this.RuntimeUrl()], archive, this.RuntimeBytes, 1800,
                ObjBindMethod(this, "InstallRuntime")))
        }
        if (InStr(messagesJson, '"image_url"') && !this.Complete(this.ProjectorPath(model), this.Models[model].projectorBytes))
            jobs.Push(RmtDownloadManager.Enqueue(model " · " GetLang("视觉模型"), [this.FileUrls(model, "mmproj-F16.gguf")[this.SourceIndex(model)]], this.ProjectorPath(model), this.Models[model].projectorBytes, 7200))
        return jobs
    }

    static InstallRuntime(job) {
        if (job.status != "completed")
            return
        stage := RmtPaths.Cache("Build\local-ai-" DllCall("GetCurrentProcessId") "-" A_TickCount)
        try {
            if (!GetRmtAi().VerifyLocalRuntimeArchive(job.targetPath, this.RuntimeHash))
                throw Error(GetLang("本地推理组件校验失败，请删除下载任务后重试。"))
            if (RmtExtractAssetBundle(job.targetPath, this.RuntimeFiles(), RmtSilentDownloadProgress(), stage) != "ok")
                throw Error(GetLang("本地推理组件未就绪，请在下载管理中重试。"))
            RMTLog(RMT_LV_INFO, "plugin", "LocalAI", "本地推理组件已就绪 " this.RuntimeVersion)
        } catch as e {
            job.status := "failed", job.error := e.Message
            RMTLog(RMT_LV_ERROR, "plugin", "LocalAI", e.Message)
        } finally {
            if (DirExist(stage))
                DirDelete(stage, true)
        }
    }

    static ProjectorFor(model, messagesJson) {
        ; 纯文本冷启动不加载视觉权重。已启动的视觉实例可直接接受文本请求。
        if (!InStr(messagesJson, '"image_url"'))
            return ""
        path := this.ProjectorPath(model)
        if (!this.Complete(path, this.Models[model].projectorBytes))
            throw Error(GetLang("本地视觉模型未下载。"))
        return path
    }

    static Connection(model, messagesJson, cancelled := () => false) {
        this.RequireModel(model)
        if (cancelled())
            throw Error(GetLang("已取消"))
        jobs := this.Prepare(model, messagesJson)
        deadline := A_TickCount + 600000
        for id in jobs {
            loop {
                if (cancelled())
                    throw Error(GetLang("已取消"))
                job := RmtDownloadManager.jobs[id]
                if (job.status == "completed")
                    break
                if (job.status == "failed" || job.status == "cancelled")
                    throw Error(GetLang("本地推理组件下载失败，请在下载管理中重试。") "`n" job.error)
                if (A_TickCount >= deadline)
                    throw Error(GetLang("请求超时"))
                Sleep(25)
            }
        }
        this.RequireRuntime()
        if (cancelled())
            throw Error(GetLang("已取消"))
        projector := this.ProjectorFor(model, messagesJson)
        ai := GetRmtAi()
        ai.BeginLocalConnection(this.Executable(), this.ModelPath(model), projector, model)
        try {
            while (ai.GetLocalConnectionState() == 1) {
                if (cancelled())
                    throw Error(GetLang("已取消"))
                Sleep(25)
            }
            if (cancelled())
                throw Error(GetLang("已取消"))
            return JSON.parse(ai.TakeLocalConnection())
        } catch {
            ai.CancelLocalConnection()
            throw
        }
    }

    static Select(model) {
        global MainSoftData, MyMainWin, SettingFile
        this.RequireModel(model)
        if (MainSoftData.AiProvider != "local" || MainSoftData.AiModel != model)
            AiAssist.StopLocal()
        MainSoftData.AiProvider := "local", MainSoftData.AiApiBaseUrl := this.Endpoint
        MainSoftData.AiApiKey := "", MainSoftData.AiModel := model, MainSoftData.AiModelList := ""
        AiAssist.SaveToToml()
        Cfg_FlushFile(SettingFile)
        HotReloadPublish(0, 0)
        if (IsSet(MyMainWin) && IsObject(MyMainWin))
            try MyMainWin._RefreshAiSettingsUi()
        Toast.Success(GetLang("AI 设置已保存"))
    }

    ; 删除前释放推理进程及文件占用，配置不能继续指向待删除模型。
    static BeforeDelete(model) {
        global MainSoftData, MyMainWin, SettingFile
        if (MainSoftData.AiProvider == "local" && MainSoftData.AiModel == model) {
            for candidate in this.AvailableModels() {
                if (candidate != model) {
                    this.Select(candidate)
                    return
                }
            }
            AiAssist.StopLocal()
            ; 没有替代模型时保持未配置状态，不自动转用付费接口。
            MainSoftData.AiProvider := "custom", MainSoftData.AiApiBaseUrl := ""
            MainSoftData.AiApiKey := "", MainSoftData.AiModel := "", MainSoftData.AiModelList := ""
            AiAssist.SaveToToml()
            Cfg_FlushFile(SettingFile)
            HotReloadPublish(0, 0)
            if (IsSet(MyMainWin) && IsObject(MyMainWin))
                try MyMainWin._RefreshAiSettingsUi()
        } else
            AiAssist.StopLocal()
    }

    static ErrorText(message) {
        for key in ["本地推理组件或模型文件缺失，请重新下载。", "本地视觉模型未下载。", "本地模型加载超时，请检查可用内存和显存。", "本地模型启动失败，请检查模型文件与运行组件。"]
            if (InStr(message, key))
                return StrReplace(message, key, GetLang(key))
        return message
    }

    static Stop() {
        global RMT_Ai
        if (IsSet(RMT_Ai) && IsObject(RMT_Ai))
            try RMT_Ai.StopLocalModel()
    }
}
