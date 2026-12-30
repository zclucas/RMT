#Requires AutoHotkey v2.0

; 删除以组件清单为边界，同时覆盖跨会话下载缓存、断点与解压工作目录。
class RmtExtensionCleanup {
    static Full(path) {
        if (!InStr(path, "*") && !InStr(path, "?"))
            try return RTrim(RmtPaths.Full(path), "\")
        throw Error(GetLang("扩展文件路径无效。"))
    }

    static CheckPath(path) {
        current := this.Full(path)
        loop {
            attributes := DllCall("GetFileAttributesW", "Str", current, "UInt")
            if (attributes != 0xFFFFFFFF && attributes & 0x400)
                throw Error(GetLang("扩展文件路径无效。"))
            SplitPath(current, , &parent)
            if (parent == "" || parent == current)
                break
            current := parent
        }
    }

    static TreeFiles(root) {
        result := [], pending := [this.Full(root)]
        while (pending.Length) {
            directory := pending.Pop()
            this.CheckPath(directory)
            Loop Files RmtPaths.Join(directory, "*"), "FD" {
                this.CheckPath(A_LoopFileFullPath)
                if (InStr(A_LoopFileAttrib, "D"))
                    pending.Push(A_LoopFileFullPath)
                else
                    result.Push(A_LoopFileFullPath)
            }
        }
        return result
    }

    static Add(plan, path) {
        for suffix in ["", ".headers", ".part", ".part.unpacked", ".part.volume", ".part.progress"] {
            full := this.Full(path suffix)
            plan.files[StrLower(full)] := full
        }
    }

    static HasOtherAi(entry) {
        for name, spec in AiLocalModels.Models {
            if (name == entry.name)
                continue
            for file in AiLocalModels.ModelFiles(name) {
                if (FileExist(file.fullPath) || FileExist(file.fullPath ".part"))
                    return true
                id := StrLower(file.fullPath)
                if (RmtDownloadManager.jobs.Has(id) && (RmtDownloadManager.jobs[id].status == "queued" || RmtDownloadManager.jobs[id].status == "downloading"))
                    return true
            }
        }
        return false
    }

    ; 旧目录可能混有多种画风、多个类别。剩余动作还要使用原帧表。
    static AddLegacyPet(plan, entry, uninstall := false) {
        previous := uninstall && DirExist(RmtExtensionCatalog.PetRoot(true))
        for path in entry.legacyFiles {
            if (FileExist(path))
                this.Add(plan, path)
            ; 升级时保留迁移未成功的副本。只有显式卸载才处理两个根目录下的同类项。
            if (previous && FileExist(old := RmtExtensionCatalog.PreviousPetPath(path)))
                this.Add(plan, old)
        }
        if (previous)
            for file in entry.files
                if (FileExist(old := RmtExtensionCatalog.PreviousPetPath(file.fullPath)))
                    this.Add(plan, old)
        for dir, folder in entry.legacyDirs {
            keep := false, dirs := [dir]
            if (previous)
                dirs.Push(RmtExtensionCatalog.PreviousPetPath(dir))
            for location in dirs {
                if (!DirExist(location))
                    continue
                this.CheckPath(location)
                Loop Files RmtPaths.Join(location, "*.webp"), "F" {
                    if (!plan.files.Has(StrLower(this.Full(A_LoopFileFullPath)))) {
                        keep := true
                        break
                    }
                }
            }
            if (keep)
                continue
            if (RmtExtensionCatalog.LegacyPetTable(folder)) {
                for location in dirs
                    if (FileExist(table := RmtPaths.Join(location, "actions.tsv")))
                        this.Add(plan, table)
            }
            plan.names[StrLower("Pet" folder ".zip")] := true
        }
    }

    ; 升级不触碰其他下载任务或缓存。旧文件被占用时保留副本，新包仍可用。
    static PetUpgrade(entry) {
        try {
            plan := {files:Map(), names:Map()}
            this.AddLegacyPet(plan, entry)
            this.Preflight(plan)
            this.RemoveFiles(plan)
        } catch as err {
            RMTLogSys(RMT_LV_WARN, "PetUpgrade", entry.id " " err.Message)
        }
    }

    static Plan(entry) {
        plan := {files:Map(), directories:[], names:Map(), entry:entry}
        for file in entry.files
            this.Add(plan, file.fullPath)
        if (entry.HasOwnProp("legacyFiles"))
            this.AddLegacyPet(plan, entry, true)
        if (entry.kind == "viiper")
            this.Add(plan, RmtUsbipSetup.Spec().path)
        ; 独立语言包包含自己的许可证，卸载引擎时保留这份语言数据。
        if (entry.HasOwnProp("defaults")) {
            for file in entry.defaults {
                license := StrReplace(file.fullPath, ".traineddata", "-LICENSE.txt")
                if (!FileExist(license))
                    this.Add(plan, file.fullPath)
            }
        }
        for url in entry.urls {
            parts := StrSplit(RegExReplace(url, "[?#].*$"), "/")
            plan.names[StrLower(parts[-1])] := true
        }
        if (entry.HasOwnProp("archive"))
            plan.names[StrLower(entry.archive)] := true
        if (entry.HasOwnProp("driver") && entry.driver != "viiper") {
            plan.names[entry.driver == "ahi" ? "ahidriver.zip" : "vigem.zip"] := true
            if (entry.driver == "ahi")
                this.Add(plan, RmtPaths.Join(entry.dir, "install-log.txt"))
        }
        if (entry.kind == "asset") {
            for arch in ["x64", "x86"] {
                for prefix in ["TesseractOcr_20261203_", "TesseractOcr_"]
                    plan.names[StrLower(prefix arch ".zip")] := true
            }
        }
        if (entry.kind == "stt") {
            for spec in SttGui.ModelSpecs(entry.language) {
                name := spec.Has("pkg") ? spec["pkg"] : "stt-" SttEngine.ModelLanguage(entry.language)
                plan.names[StrLower(name ".download")] := true
            }
        }
        if (entry.kind == "ai") {
            this.Add(plan, AiLocalModels.ProjectorPath(entry.name))
            plan.lastAi := !this.HasOtherAi(entry)
            if (plan.lastAi) {
                for file in AiLocalModels.RuntimeFiles()
                    this.Add(plan, file.fullPath)
                parts := StrSplit(AiLocalModels.RuntimeUrl(), "/")
                plan.names[StrLower(parts[-1])] := true
            }
        }
        for file in this.TreeFiles(RmtPaths.Cache("Downloads")) {
            SplitPath(file, &name)
            base := StrLower(RegExReplace(name, "i)(?:\.headers|\.part(?:\.unpacked|\.volume|\.progress)?)$"))
            if (plan.names.Has(base) || (entry.kind == "ai" && plan.lastAi && RegExMatch(base, "^llama-[a-z0-9._-]+-(?:bin-win-)?vulkan-x64\.zip$")))
                this.Add(plan, RegExReplace(file, "i)(?:\.headers|\.part(?:\.unpacked|\.volume|\.progress)?)$"))
        }
        ; 下载任务也按实际落盘路径匹配，避免只依赖当前会话的 URL。
        for job in RmtDownloadManager.Snapshot() {
            SplitPath(job.targetPath, &jobName)
            if (plan.files.Has(StrLower(this.Full(job.targetPath))) || plan.names.Has(StrLower(jobName)) || RmtExtensionCatalog.HasUrl(entry, job.urls[1])) {
                if (job.status == "queued" || job.status == "downloading")
                    throw Error(GetLang("扩展正在下载或安装，请稍后重试。"))
                this.Add(plan, job.targetPath)
            }
        }
        this.WorkDirectories(plan)
        return plan
    }

    static WorkDirectories(plan) {
        entry := plan.entry
        if (entry.id == "tesseract")
            plan.directories.Push(RmtPaths.App("Cache\TesseractOcr"))
        if (entry.kind == "stt" && SttGui.activeDownload == "") {
            Loop Files RmtPaths.Cache("rmt-stt-model-*"), "D" {
                if (RegExMatch(A_LoopFileName, "^rmt-stt-model-\d+-\d+-\d+$"))
                    plan.directories.Push(A_LoopFileFullPath)
            }
        }
        if (entry.kind == "ai" && plan.lastAi) {
            plan.directories.Push(RmtPaths.Join(AiLocalModels.Dir(), "runtime"))
            Loop Files RmtPaths.Cache("Build\local-ai-*"), "D" {
                if (RegExMatch(A_LoopFileName, "^local-ai-\d+-\d+$"))
                    plan.directories.Push(A_LoopFileFullPath)
            }
        }
        Loop Files RmtPaths.Cache("Build\assets-*"), "D" {
            marker := RmtPaths.Join(A_LoopFileFullPath, ".rmt-archive")
            if (FileExist(marker) && plan.names.Has(StrLower(Trim(FileRead(marker, "UTF-8")))))
                plan.directories.Push(A_LoopFileFullPath)
        }
        ; 兼容旧版留在项目根目录的解压现场，仅处理所属进程已退出且内容匹配清单的目录。
        Loop Files RmtPaths.App(".rmt-assets-*"), "D" {
            if (!RegExMatch(A_LoopFileName, "^\.rmt-assets-(\d+)-\d+-\d+$", &match) || ProcessExist(Integer(match[1])))
                continue
            expected := Map(), matched := false, foreign := false
            for file in entry.files
                expected[StrLower(file.entry)] := true
            for path in this.TreeFiles(A_LoopFileFullPath) {
                relative := RmtPaths.RelativeTo(path, A_LoopFileFullPath)
                if (!expected.Has(StrLower(relative)))
                    foreign := true
                else
                    matched := true
            }
            if (matched && !foreign)
                plan.directories.Push(A_LoopFileFullPath)
        }
        for directory in plan.directories {
            for file in this.TreeFiles(directory)
                plan.files[StrLower(file)] := file
        }
    }

    static Preflight(plan) {
        for key, path in plan.files {
            this.CheckPath(path)
            if (!FileExist(path))
                continue
            if (InStr(FileExist(path), "D"))
                throw Error(GetLang("扩展文件路径无效。"))
            handle := DllCall("CreateFileW", "Str", path, "UInt", 0x10000, "UInt", 0,
                "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
            if (handle == -1)
                throw Error(GetLang("扩展文件正在使用或无法删除，请停止相关功能后重试。"))
            DllCall("CloseHandle", "Ptr", handle)
        }
    }

    static Prune(path) {
        SplitPath(path, , &directory)
        boundaries := [this.Full(RmtPaths.App("Plugins")), this.Full(RmtPaths.Cache()),
            this.Full(RmtExtensionCatalog.PetRoot()), this.Full(RmtExtensionCatalog.PetRoot(true))]
        while (directory != "") {
            allowed := false
            for boundary in boundaries
                if (RmtPaths.Contains(boundary, directory, false))
                    allowed := true
            if (!allowed)
                return
            this.CheckPath(directory)
            if (DirExist(directory)) {
                Loop Files RmtPaths.Join(directory, "*"), "FD"
                    return
                DirDelete(directory)
            }
            directory := RmtPaths.Parent(directory)
        }
    }

    static Apply(plan) {
        this.Preflight(plan)
        for job in RmtDownloadManager.Snapshot() {
            if (plan.files.Has(StrLower(this.Full(job.targetPath))))
                RmtDownloadManager.Delete(job.id)
        }
        this.RemoveFiles(plan)
        for directory in plan.directories {
            if (DirExist(directory)) {
                this.CheckPath(directory)
                ; 已逐文件清理，不递归删除残留的未知内容。
                DirDelete(directory)
            }
        }
        for key, path in plan.files
            if (FileExist(path))
                throw Error(GetLang("删除失败") "：" path)
        this.SharedDownloadWork()
    }

    static RemoveFiles(plan) {
        for key, path in plan.files {
            if (FileExist(path))
                FileDelete(path)
        }
        for key, path in plan.files
            this.Prune(path)
    }

    static SharedDownloadWork(root := "") {
        for job in RmtDownloadManager.Snapshot()
            if (job.status == "queued" || job.status == "downloading")
                return
        root := root == "" ? RmtPaths.Temp() : this.Full(root)
        ownPid := DllCall("GetCurrentProcessId")
        Loop Files RmtPaths.Join(root, "RMT-AssetDownload-*"), "D" {
            if (!RegExMatch(A_LoopFileName, "^RMT-AssetDownload-(\d+)$", &match))
                continue
            pid := Integer(match[1])
            if (pid != ownPid && ProcessExist(pid))
                continue
            directory := A_LoopFileFullPath
            this.CheckPath(directory)
            for name in ["Download.ps1", "RmtParallelDownload.ps1"] {
                path := RmtPaths.Join(directory, name)
                this.CheckPath(path)
                if (FileExist(path))
                    FileDelete(path)
            }
            empty := true
            Loop Files RmtPaths.Join(directory, "*"), "FD" {
                empty := false
                break
            }
            if (empty)
                DirDelete(directory)
        }
    }

    static Driver(id) {
        RmtExtensionCatalog.Init()
        for entry in RmtExtensionCatalog.entries {
            if (entry.HasOwnProp("driver") && entry.driver == id)
                this.Apply(this.Plan(entry))
        }
    }

    static BeforeDelete(entry) {
        if (entry.id == "runtime:ai")
            AiAssist.StopLocal()
        if (entry.kind == "ai")
            AiLocalModels.BeforeDelete(entry.name)
        if (entry.id == "tesseract" || InStr(entry.id, "tess-lang:") == 1)
            UnloadEnglishOcr()
        if (entry.HasOwnProp("rapidModel"))
            UnloadChineseOcr()
        if (entry.kind == "translate") {
            ToolTranslationWorker.Expire()
            if (IsObject(TranslateEngine._shared))
                TranslateEngine._shared.Unload()
        }
    }

    static JobOwner(job) {
        RmtExtensionCatalog.Init()
        for entry in RmtExtensionCatalog.entries {
            if (entry.kind == "ai" && StrLower(this.Full(AiLocalModels.ProjectorPath(entry.name))) == StrLower(this.Full(job.targetPath)))
                return entry
            for file in entry.files
                if (StrLower(this.Full(file.fullPath)) == StrLower(this.Full(job.targetPath)))
                    return entry
            if (job.HasOwnProp("urls"))
                for url in job.urls
                    if (RmtExtensionCatalog.HasUrl(entry, url))
                        return entry
        }
        SplitPath(job.targetPath, &name)
        if (RegExMatch(name, "i)^llama-[a-z0-9._-]+-(?:bin-win-)?vulkan-x64\.zip$"))
            return {id:"runtime:ai",kind:"bundle",name:job.name,archive:name,urls:job.urls,files:AiLocalModels.RuntimeFiles()}
        if (name == "Voice.zip" || name == "Translate.zip")
            return {id:"runtime:" name, kind:"bundle", name:job.name, archive:name, urls:job.urls
                , files:name == "Voice.zip" ? SttGui.MissingVoiceExtensionFiles(false) : TranslateGui.MissingRuntimeFiles(false)}
        return ""
    }

    static DeleteJob(job) {
        entry := this.JobOwner(job)
        if (!IsObject(entry))
            return RmtDownloadManager.Delete(job.id)
        if (InStr(entry.id, "runtime:") != 1)
            return RmtExtensionCatalog.Delete(entry.id)
        this.BeforeDelete(entry)
        plan := this.Plan(entry)
        this.Apply(plan)
        return true
    }
}
