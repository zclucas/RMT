#Requires AutoHotkey v2.0
#Include PetActionPacks.ahk

; 按需下载的模型与外部组件，共用现有下载及安装流程。
; 下载大小于 2026-12-10 按发布文件核实，单位为字节；更新资源时同步维护。
; 界面只读取固定大小，不发起网络探测；已安装项目另显示实际占用。
class RmtExtensionCatalog {
    static entries := []

    static Init() {
        if (this.entries.Length)
            return
        if (RmtViiperSetup.Supported()) {
            spec := RmtViiperSetup.Spec()
            entry := this.NewEntry("viiper", "VIIPER", "viiper")
            entry.description := "通过 USBIP 模拟键盘、鼠标与手柄输入"
            entry.url := spec.urls[1], entry.urls := spec.urls.Clone(), entry.bytes := spec.bytes
            entry.icon := 0xE765, entry.driver := "viiper"
            entry.dir := RmtPaths.Cache("Downloads\VIIPER\" RmtViiperSetup.Version)
            entry.files.Push({fullPath: RmtViiperSetup.InstallerPath(), entry: spec.name})
        }
        ; 安装包与系统安装状态分开管理，只登记安装器，不包含运行库或卸载脚本。
        for spec in [["ahi", "AHI", "Plugins\AhiDriver\installer", "install-interception.exe", "为指定键盘、鼠标发送驱动输入", "keyboard-driver", 0xE765, 470528],
            ["vigem", "ViGEm", "Plugins\ViGEm\installer", "ViGEmBus.exe", "模拟 Xbox 360 与 DS4 虚拟手柄", "gamepad-driver", 0xE7FC, 6278576]] {
            entry := this.NewEntry("driver-installer:" spec[1], spec[2], "driver-installer")
            entry.driver := spec[1], entry.category := spec[6], entry.icon := spec[7]
            entry.description := spec[5], entry.dir := RmtPaths.App(spec[3])
            entry.files.Push({fullPath: RmtPaths.Join(entry.dir, spec[4]), entry: spec[4]})
            entry.bytes := spec[8]
        }
        entry := this.NewEntry("tesseract", "Tesseract OCR", "asset")
        entry.icon := 0xE8D2
        entry.module := "ocr-tesseract"
        entry.description := "多语言文字识别引擎。"
        entry.dir := RmtPaths.App("Plugins\TesseractOcr")
        ; 固定组件版本与哈希清单，开发版无需等待整包发行。
        entry.url := RmtAssetsBaseUrl("Common") "TesseractOcr_" (A_PtrSize == 8 ? "x64" : "x86") ".zip"
        entry.urls := [entry.url]
        if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
            entry.urls.Push(alternative)
        ; 引擎包附带默认语言，独立卸载语言不改变引擎的安装状态。
        entry.defaults := []
        for file in RmtTesseractResourceFiles() {
            files := InStr(file.entry, ".traineddata") ? entry.defaults : entry.files
            files.Push({fullPath: RmtPaths.App(file.path), entry: file.entry})
        }
        entry.bytes := A_PtrSize == 8 ? 6869185 : 6286966
        entry := this.NewEntry("subtitle", "Whisper Base", "subtitle")
        entry.category := "stt", entry.icon := 0xE720
        entry.description := GetLang("实时字幕")
        entry.dir := RmtPaths.Script("Plugins\LiveSubtitle\models")
        entry.files.Push({fullPath: this.SubtitlePath(), entry: "ggml-base.bin"})
        entry.bytes := this.SubtitleBytes
        suffix := "/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin"
        entry.url := "https://huggingface.co" suffix
        entry.urls := [entry.url, "https://hf-mirror.com" suffix]
        this.AddPetAnimations()
        this.AddAiModels()
        this.AddOcrModels()
        ; 其他随软件发行的运行库不重复列出；缺失修复仍由文件校验负责。
        if (A_PtrSize == 8) {
            for label, model in TranslateCommand.EngineModels {
                shortName := RegExMatch(model, "-(\d+B)\.", &match) ? match[1] : label
                entry := this.NewEntry("translate:" model, "翻译模型 · " shortName, "translate")
                is9B := shortName == "9B"
                entry.description := Format(GetLang("建议 {} GB 内存，可用 CPU，GPU 加速建议 {} GB 显存"), is9B ? 16 : 8, is9B ? 8 : 4)
                entry.model := model
                entry.urls := TranslateGui._ModelUrls(model)
                entry.url := entry.urls[1]
                entry.icon := 0xE8F2
                entry.dir := RmtPaths.App("Plugins\Translate\models")
                entry.files.Push({fullPath: RmtPaths.Join(entry.dir, model), entry: model})
                entry.bytes := is9B ? 5780090304 : 1312164352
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
            entry.urls := spec["urls"]
            entry.url := entry.urls[1]
            entry.icon := 0xE720
            entry.dir := spec["dir"]
            entry.bytes := spec["exactBytes"]
            for name in spec["files"]
                entry.files.Push({fullPath: RmtPaths.Join(entry.dir, name), entry: name})
        }
    }

    static Bundle(id, name, category, archive, bytes, dir, files, description, resourceTag := "Common") {
        entry := this.NewEntry(id, name, "bundle")
        entry.category := category, entry.archive := archive, entry.dir := dir
        entry.description := description, entry.icon := category == "ocr" ? 0xE8D2 : 0xE714
        entry.resourceTag := resourceTag
        entry.url := RmtAssetsBaseUrl(resourceTag) archive, entry.urls := [entry.url]
        if ((alternative := RmtDownloadDirectUrl(entry.url)) != "")
            entry.urls.Push(alternative)
        for file in files
            entry.files.Push({fullPath: RmtPaths.Join(dir, file), entry: file})
        entry.bytes := bytes
        return entry
    }

    static PetRoot(previous := false) => RmtPaths.Script(previous ? "Images\Soft\Pet\Extensions" : "Pet\Extensions")

    static PreviousPetPath(path) => RmtPaths.Join(this.PetRoot(true), RmtPaths.RelativeTo(path, this.PetRoot()))

    ; 只迁移清单登记的扩展，不搬动旧目录中的自定义资源。发生冲突或占用时保留原件，下次启动再试。
    static MigratePetRoot() {
        static attempted := false
        if (attempted)
            return
        attempted := true
        previous := this.PetRoot(true)
        if (!DirExist(previous))
            return
        folders := Map()
        for pack in RmtPetActionPacks() {
            for name, spec in pack.files {
                if (name == "actions.tsv")
                    continue
                for folder in [pack.folder, spec[2], spec[3]] {
                    if (folder == "")
                        continue
                    if (!folders.Has(folder))
                        folders[folder] := {files:[], table:folder == pack.folder || this.LegacyPetTable(folder)}
                    folders[folder].files.Push(name)
                }
            }
        }
        for folder, group in folders {
            source := RmtPaths.Join(previous, folder)
            if (!DirExist(source))
                continue
            try this.MovePetFiles(source, RmtPaths.Join(this.PetRoot(), folder), group)
            catch as err
                RMTLogSys(RMT_LV_WARN, "PetMigration", folder " " err.Message)
        }
    }

    static MovePetFiles(source, target, group) {
        oldTable := RmtPaths.Join(source, "actions.tsv"), table := RmtPaths.Join(target, "actions.tsv")
        RmtExtensionCleanup.CheckPath(oldTable)
        RmtExtensionCleanup.CheckPath(table)
        ; 两份帧表版本不同则整组保留在原处，不把图集配到另一版帧表。
        if (DirExist(oldTable) || DirExist(table))
            return
        if (group.table && FileExist(oldTable) && FileExist(table) && RmtPaths.FileSha256(oldTable) != RmtPaths.FileSha256(table))
            return
        known := false
        for name in group.files {
            old := RmtPaths.Join(source, name), path := RmtPaths.Join(target, name)
            if (FileExist(path)) {
                known := true
                continue
            }
            if (!FileExist(old) || DirExist(old))
                continue
            RmtExtensionCleanup.CheckPath(old)
            DirCreate(target)
            try {
                FileMove(old, path, false)
                known := true
            } catch as err
                RMTLogSys(RMT_LV_WARN, "PetMigration", name " " err.Message)
        }
        if (!known)
            return
        if (group.table && FileExist(oldTable) && !FileExist(table)) {
            ; 仍有旧图集时保留其原始帧表，避免破坏同目录下的其他动作。
            Loop Files RmtPaths.Join(source, "*.webp"), "F" {
                FileCopy(oldTable, table, false)
                return
            }
            FileMove(oldTable, table, false)
        }
        RmtExtensionCleanup.Prune(oldTable)
    }

    ; 桌宠与外设分组展示、分别通知宿主，共用帧表校验和安装流程。
    static IsAnimation(entry) => entry.HasOwnProp("category") && (entry.category == "pet" || entry.category == "peripheral")

    static AddPetAnimations() {
        this.MigratePetRoot()
        root := this.PetRoot()
        categories := Map("ChibiTouch", GetLang("桌面互动"), "ChibiLife", GetLang("休闲生活"),
            "ChibiSport", GetLang("运动竞技"), "ChibiQuest", GetLang("奇幻冒险"),
            "ChibiHuntTouch", GetLang("交互"), "ChibiHunt", GetLang("动作"))
        descriptions := Map("ChibiTouch", GetLang("共 {} 个动作，含点击、拖拽、语音互动和趴读。"),
            "ChibiLife", GetLang("共 {} 个动作，含瞌睡、乐器演奏和动物陪伴。"),
            "ChibiSport", GetLang("共 {} 个动作，含运动训练、对战和街机挑战。"),
            "ChibiQuest", GetLang("共 {} 个动作，含魔法、寻宝和星际冒险。"),
            "ChibiHuntTouch", GetLang("共 {} 个猎装动作，含点击、拖拽和语音互动。"),
            "ChibiHunt", GetLang("共 {} 个动作，展现狩猎旅途。"),
            "Mini", GetLang("共 {} 个动作，含跳键、追逐光标和摇杆瞄准。"),
            "Anime1", GetLang("含足球射门，共 {} 个动作。"),
            "Anime2", GetLang("含居合斩，共 {} 个动作。"))
        for pack in RmtPetActionPacks() {
            peripheral := pack.folder == "Mini"
            if peripheral
                title := GetLang("键盘、鼠标和手柄")
            else if (categories.Has(pack.folder))
                title := (InStr(pack.folder, "ChibiHunt") == 1 ? GetLang("怪猎") : GetLang("Q版")) " · " categories[pack.folder]
            else
                title := GetLang("动漫") " · " Format(GetLang("扩展 {}"), SubStr(pack.folder, -1))
            description := Format(descriptions[pack.folder], pack.count)
            files := []
            for name in pack.files {
                if (name != "actions.tsv")
                    files.Push(name)
            }
            ; 所有图集校验后再写帧表，切换时不会读到安装了一半的扩展。
            files.Push("actions.tsv")
            category := peripheral ? "peripheral" : "pet"
            pet := this.Bundle("pet-" StrLower(pack.folder), title, category, pack.archive, pack.bytes,
                RmtPaths.Join(root, pack.folder), files, description, "Common")
            pet.icon := peripheral ? 0xE7FC : 0xE768
            ; 下载地址指向首个附件，本地缓存是自动合并后的完整 ZIP。
            pet.archive := "Pet" pack.folder ".zip"
            pet.legacyFiles := [], pet.legacyDirs := Map()
            pins := ""
            for file in pet.files {
                spec := pack.files[file.entry]
                file.sha256 := spec[1]
                pins .= file.sha256
                ; 旧主题目录和旧两包目录可能同时存在。共享目录只登记本类别的精确文件名。
                for folder in [spec[2], spec[3]] {
                    if (folder == "")
                        continue
                    dir := RmtPaths.Join(root, folder)
                    pet.legacyDirs[dir] := folder
                    pet.legacyFiles.Push(RmtPaths.Join(dir, file.entry))
                }
            }
            ; 已移除的动作不计入下载和完整性检查，卸载时一并清理旧图集。
            if (pack.HasOwnProp("retired")) {
                pet.retiredFiles := []
                for name, folder in pack.retired {
                    dir := RmtPaths.Join(root, folder)
                    pet.legacyDirs[dir] := folder
                    pet.retiredFiles.Push(RmtPaths.Join(dir, name), RmtPaths.Join(pet.dir, name))
                    ; 运球和弯举曾归入旧 Chibi1，现随运动竞技清理。
                    if (pack.folder == "ChibiSport")
                        pet.retiredFiles.Push(RmtPaths.Join(root, "Chibi1\" name))
                }
                pet.legacyFiles.Push(pet.retiredFiles*)
            }
            ; 同一预览版也可能重发。按本版文件摘要区分缓存，安装时仍逐项校验 SHA-256。
            pet.cacheRevision := Format("{:08X}", DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", pins, "UInt", StrLen(pins) * 2, "UInt"))
        }
    }

    static LegacyPetTable(folder) => InStr(folder, "Actions") == 1 || folder == "Chibi1" || folder == "Chibi2"

    static AddAiModels() {
        for name, spec in AiLocalModels.Models {
            entry := this.NewEntry("ai:" name, name, "ai")
            entry.description := spec.description
            entry.icon := 0xE99A, entry.dir := RmtPaths.Join(AiLocalModels.Dir(), "models")
            entry.files := AiLocalModels.ModelFiles(name)
            entry.urls := entry.files[1].urls
            entry.url := entry.urls[1], entry.bytes := spec.bytes
        }
    }

    static RapidModelReady(model) {
        this.Init()
        for entry in this.entries {
            if (!entry.HasOwnProp("rapidModel") || entry.rapidModel != model)
                continue
            for file in entry.files
                if RmtAssetMissing(file.fullPath)
                    return false
            return !entry.installing
        }
        return false
    }

    static AddOcrModels() {
        labels := OcrLanguages.RapidLabels()
        rapid := this.Bundle("rapid-models", "PP-OCRv6 " labels[1], "ocr", "RapidOcrModels_PP-OCRv6_tiny.zip", 5721607,
            RmtPaths.App("Plugins\RapidOcr\ch_models"),
            ["ch_PP-OCRv6_det.onnx", "ch_PP-OCRv6_rec.onnx", "ppocrv6_tiny_dict.txt", "LICENSE.txt"],
            "统一识别49种语言，不含日语")
        rapid.module := "ocr-rapid", rapid.rapidModel := "tiny"
        for grade in ["small", "medium"] {
            rapid := this.Bundle("rapid-models:" grade, "PP-OCRv6 " labels[OcrLanguages.RapidIndex(grade)], "ocr", "RapidOcrModels_PP-OCRv6_" grade ".zip", grade == "medium" ? 105148999 : 26611366,
                RmtPaths.App("Plugins\RapidOcr\models\" grade),
                ["PP-OCRv6_det_" grade ".onnx", "PP-OCRv6_rec_" grade ".onnx", "ppocrv6_" grade "_dict.txt", "LICENSE.txt"],
                grade == "medium" ? "高精度模型，统一识别50种语言" : "均衡模型，统一识别50种语言")
            rapid.module := "ocr-rapid", rapid.rapidModel := grade
        }
        languageBytes := Map("chi_sim", 1731067, "eng", 1971145, "chi_tra", 1670792, "deu", 853387,
            "spa", 1131058, "fra", 608396, "ita", 1272305, "tur", 2005957)
        for code in ["chi_sim", "eng", "chi_tra", "deu", "spa", "fra", "ita", "tur"] {
            label := OcrLanguages.Tesseract[code]
            entry := this.Bundle("tess-lang:" code, "Tesseract · " GetLang(label), "ocr", "TesseractLang_" code ".zip", languageBytes[code],
                RmtPaths.App("Plugins\TesseractOcr\tessdata"), [code ".traineddata", code "-LICENSE.txt"],
                "Tesseract 识别语言包")
            entry.module := "ocr-tesseract"
        }
    }

    static NewEntry(id, name, kind) {
        entry := {id: id, name: name, kind: kind, description: "", files: [], dir: "", url: "", urls: [], icon: 0xEA86, bytes: 0,
            installed: false, busy: false, installing: false, detail: ""}
        this.entries.Push(entry)
        return entry
    }

    static SizeText(bytes) {
        if (bytes >= 1073741824)
            return Format("{:.2f} GB", bytes / 1073741824)
        return Format("{:.1f} MB", bytes / 1048576)
    }

    static SubtitleBytes := 147951465
    static SubtitlePath() => RmtPaths.Script("Plugins\LiveSubtitle\models\ggml-base.bin")

    static SubtitleReady(refresh := false) {
        static stamp := "", valid := false
        path := this.SubtitlePath()
        try {
            if (FileGetSize(path) != this.SubtitleBytes)
                return false
            current := FileGetTime(path, "M") FileGetTime(path, "C")
            if (refresh || stamp != current) {
                valid := RmtDownloadManager.FileSha256(path) == "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
                stamp := current
            }
            return valid
        }
        return false
    }

    static CheckSubtitle(job) {
        if (job.status == "completed" && !this.SubtitleReady(true)) {
            job.status := "failed"
            job.error := GetLang("下载文件无效")
            try FileDelete(job.targetPath)
            Toast.Error(job.error)
        }
    }

    ; 扩展面板每半秒刷新，仅在动画文件变化后重新核对摘要。
    static AnimationReady(entry) {
        try {
            current := ""
            for file in entry.files
                current .= "|" FileGetSize(file.fullPath) ":" FileGetTime(file.fullPath, "M") ":" FileGetTime(file.fullPath, "C")
            if (!entry.HasOwnProp("stamp") || entry.stamp != current) {
                entry.valid := true
                for file in entry.files {
                    if (RmtResourceNeedsRepair(file)) {
                        entry.valid := false
                        break
                    }
                }
                entry.stamp := current
            }
            return entry.valid
        }
        return false
    }

    static Snapshot() {
        this.Init()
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
            if (this.IsAnimation(entry)) {
                entry.installed := entry.installed && this.AnimationReady(entry)
                ; 旧版主题包可能只含当前扩展的一小部分，仍提供删除入口和完整包下载。
                entry.petLocal := localBytes > 0
                if (!entry.petLocal) {
                    for path in entry.legacyFiles {
                        if (FileExist(path)) {
                            entry.petLocal := true
                            break
                        }
                    }
                }
            }
            if (entry.kind == "subtitle")
                entry.installed := this.SubtitleReady()
            if (entry.kind == "ai") {
                entry.installed := AiLocalModels.ModelComplete(entry.name)
                entry.selected := MainSoftData.AiProvider == "local" && MainSoftData.AiModel == entry.name
            }
            if entry.HasOwnProp("rapidModel") {
                engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
                entry.selected := entry.installed && (engine == "RapidOCR" || engine == "RapidOCRLite") && MainSoftData.RapidOcrModel == entry.rapidModel
            }
            if (entry.kind == "viiper")
                entry.installed := RmtViiperSetup.HasInstaller()
            entry.busy := entry.installing || (entry.HasOwnProp("driver") && RmtDriverCatalog.running.Has(entry.driver))
            if (entry.kind == "viiper" && RmtUsbipSetup.Busy())
                entry.busy := true
            for job in jobs {
                if (job.status != "queued" && job.status != "downloading")
                    continue
                for url in job.urls {
                    if (this.HasUrl(entry, url)) {
                        entry.busy := true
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
                : GetLang("下载大小暂不可用")
            entry.detail := entry.installed && localBytes > 0 ? this.SizeText(localBytes) : size
            if (!entry.installed && entry.HasOwnProp("petLocal") && entry.petLocal)
                entry.detail := Format(GetLang("完整包 {}"), size)
        }
        return this.entries
    }

    static HasUrl(entry, url) {
        if (entry.kind == "ai") {
            for file in entry.files
                for candidate in file.urls
                    if (candidate == url)
                        return true
            return false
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

    static Activate(id, backup := false, origin := 0) {
        global SettingFile, SettingSection, MyMainWin
        for entry in this.Snapshot() {
            if (entry.id != id)
                continue
            if (entry.busy)
                return
            if (entry.installed) {
                if entry.HasOwnProp("rapidModel") {
                    MainSoftData.RapidOcrModel := entry.rapidModel
                    if (RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue) != "RapidOCRLite")
                        MainSoftData.OCRTypeValue := 1
                    CfgWrite(MainSoftData.OCRTypeValue, SettingFile, SettingSection, "OCRType")
                    CfgWrite(entry.rapidModel, SettingFile, SettingSection, "RapidOcrModel")
                    Cfg_FlushFile(SettingFile)
                    HotReloadPublish(0, 0)
                    if (IsSet(MyMainWin) && IsObject(MyMainWin) && MyMainWin.HasOwnProp("_builtTabs")
                        && MyMainWin._builtTabs.Has(GetTableIndexByID("Setting"))) {
                        try MyMainWin.ui.Update("CmbOCRType", "SelectedIndex", MainSoftData.OCRTypeValue == 4 ? "1" : "0")
                        try MyMainWin._RefreshOcrLanguage()
                    }
                    return
                }
                if (DirExist(entry.dir))
                    Run('"' entry.dir '"')
                return
            }
            if (!RmtDownloadManager.ConfirmOnline(XamlWin.ActiveOwner(), origin))
                return
            urls := entry.urls.Clone()
            urls := [urls[backup && urls.Length > 1 ? 2 : 1]]
            if (entry.kind == "subtitle") {
                target := this.SubtitlePath()
                if (FileExist(target) && !this.SubtitleReady(true))
                    FileDelete(target)
                RmtDownloadManager.Enqueue(entry.name, urls, target, entry.bytes, 1800, ObjBindMethod(this, "CheckSubtitle"), "", origin)
            } else if (entry.kind == "asset" || entry.kind == "bundle") {
                ; Tesseract 保留完整组件缓存名，避免复用此前缺许可证的旧 ZIP。
                archive := entry.kind == "bundle" ? entry.archive : "TesseractOcr_20261203_" (A_PtrSize == 8 ? "x64" : "x86") ".zip"
                ; 扩展包按发行版清单解析逻辑包名，版本附件优先，缺失时由下载器转到清单指定的共享包。
                tag := entry.kind == "bundle" ? entry.resourceTag : "Common"
                cache := entry.HasOwnProp("cacheRevision") ? tag "\" entry.cacheRevision : tag
                target := RmtPaths.Cache("Downloads\" cache "\" archive)
                timeout := this.IsAnimation(entry) ? 1800 : 120
                RmtDownloadManager.Enqueue(entry.name, urls, target, 1024, timeout,
                    ObjBindMethod(this, "InstallAsset", entry), tag)
            } else if (entry.kind == "stt")
                SttGui._BeginModelDownload(entry.language, urls[1])
            else if (entry.kind == "ai")
                AiLocalModels.DownloadModel(entry.name, backup)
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
            files := entry.files.Clone()
            if (entry.HasOwnProp("defaults"))
                files.Push(entry.defaults*)
            installed := false
            try {
                if (entry.kind == "bundle" && entry.category == "ocr")
                    RmtAttachModelDigests([files], entry.archive)
                installed := RmtExtractAssetBundle(job.targetPath, files, RmtSilentDownloadProgress()) == "ok"
            } catch as err {
                RMTLog(RMT_LV_WARN, "system", "InstallAsset", err.Message)
            }
            if (!installed) {
                job.status := "failed"
                job.error := GetLang("扩展解压失败，请重试")
                ; 下次点击下载或切换来源时不能再次命中同一份损坏的 ZIP。
                try FileDelete(job.targetPath)
                Toast.Error(job.error)
            } else {
                if (this.IsAnimation(entry))
                    this.FinishPetInstall(entry)
                if (entry.HasOwnProp("module") && (entry.module == "ocr-rapid" || entry.module == "ocr-tesseract")) {
                    if (IsSet(MyMainWin) && IsObject(MyMainWin))
                        try MyMainWin._RefreshOcrLanguage()
                }
            }
        } finally entry.installing := false
    }

    ; 下载和导入都在整包校验通过后清理旧图集，并让外设重新读取当前包。
    static FinishPetInstall(entry) {
        RmtExtensionCleanup.PetUpgrade(entry)
        if (entry.category == "peripheral")
            this.StopPetAnimation(entry)
    }

    static StopPetAnimation(entry) {
        host := entry.category == "peripheral" ? PeripheralHost : PetHost
        if host.Enabled
            host.Send(Map("cmd", "stopAnimation", "name", entry.id))
    }

    static Delete(id) {
        for entry in this.Snapshot() {
            if (entry.id != id)
                continue
            if (entry.busy)
                throw Error(GetLang("扩展正在下载或安装，请稍后重试。"))
            RmtExtensionCleanup.BeforeDelete(entry)
            plan := RmtExtensionCleanup.Plan(entry)
            RmtExtensionCleanup.Preflight(plan)
            if (entry.HasOwnProp("driver") && RmtDriverCatalog.IsInstalled(entry.driver)) {
                if (!RmtDriverCatalog.Activate(entry.driver, "uninstall"))
                    return false
            }
            RmtExtensionCleanup.Apply(plan)
            if (this.IsAnimation(entry))
                this.StopPetAnimation(entry)
            if (entry.HasOwnProp("module") && (entry.module == "ocr-rapid" || entry.module == "ocr-tesseract")) {
                if (IsSet(MyMainWin) && IsObject(MyMainWin))
                    try MyMainWin._RefreshOcrLanguage()
            }
            return true
        }
    }
}
