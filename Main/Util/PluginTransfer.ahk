#Requires AutoHotkey v2.0

; 扩展目录沿用下载及文件校验清单；不读取系统驱动文件，也不执行安装程序。
class RmtPluginTransfer {
    static Busy := false

    static Rules(&pendingPet := unset) {
        exact := Map(), trees := [], pendingPet := []
        for group in RmtResourceFileGroups() {
            for file in group {
                if (InStr(file.path, "Plugins\") != 1)
                    continue
                ; 旧包混入了随主程序更新的组件，只保留导入校验所需的路径。
                exact[file.path] := file.bundle != "RMT.zip" && file.bundle != "Xaml.zip" && file.bundle != "Yolo.zip"
            }
        }
        ; 开发运行可使用 WebView2 引擎，发行包沿用固定的 ahk-xaml.dll 路径。
        exact["Plugins\AHK-XAML\lib\dep\ahk-xaml.dll"] := false
        exact["Plugins\AHK-XAML\lib\dep\ahk-xaml-wv2.dll"] := false
        for file in SttGui.MissingVoiceExtensionFiles(false)
            exact[RmtPaths.RelativeTo(file.fullPath, RmtPaths.App())] := true
        RmtExtensionCatalog.Init()
        for entry in RmtExtensionCatalog.entries {
            for file in entry.files
                exact[RmtPaths.RelativeTo(file.fullPath, RmtPaths.App())] := true
            ; 新包完整时，旧副本只参与导入校验，不再重复导出或写回。
            if (entry.HasOwnProp("legacyFiles")) {
                needLegacy := !RmtExtensionCatalog.AnimationReady(entry)
                if (needLegacy)
                    pendingPet.Push(entry)
                for path in entry.legacyFiles
                    exact[RmtPaths.RelativeTo(path, RmtPaths.App())] := needLegacy
                ; 允许读取旧导出包，跳过已下架的图集。
                if (entry.HasOwnProp("retiredFiles")) {
                    for path in entry.retiredFiles
                        exact[RmtPaths.RelativeTo(path, RmtPaths.App())] := false
                }
                ; 旧帧表由多个类别共用，任一类仍依赖旧包时保留。
                for dir, folder in entry.legacyDirs {
                    if (!RmtExtensionCatalog.LegacyPetTable(folder))
                        continue
                    path := RmtPaths.RelativeTo(RmtPaths.Join(dir, "actions.tsv"), RmtPaths.App())
                    exact[path] := needLegacy || exact.Get(path, false)
                }
            }
        }
        for file in AiLocalModels.RuntimeFiles()
            exact[RmtPaths.RelativeTo(file.fullPath, RmtPaths.App())] := true
        exact["Plugins\AI\LICENSE-llama.cpp.txt"] := true
        exact["Plugins\AI\LICENSE-Qwen.txt"] := true
        exact["Plugins\AI\README.md"] := true
        ; 模型库可含用户自行安装的模型及配套词表；只接收数据扩展名。
        for dir in ["Plugins\AI\models", "Plugins\Voice\models", "Plugins\Translate\models", "Plugins\YOLO\models", "Plugins\RapidOcr\ch_models", "Plugins\TesseractOcr\tessdata"]
            trees.Push(dir)
        paths := [], legacy := []
        for path, transferable in exact
            (transferable ? paths : legacy).Push(path)
        return {exact: paths, trees: trees, legacy: legacy}
    }

    static Files(rules) {
        files := Map()
        for path in rules.exact {
            full := RmtPaths.App(path)
            if (!RmtAssetMissing(full))
                files[StrLower(path)] := {path: path, source: full}
        }
        for dir in rules.trees {
            loop files, RmtPaths.App(dir "\*"), "FR" {
                if (RegExMatch(A_LoopFileName, "i)\.(onnx|traineddata|gguf|bin|model|txt|md|json|yaml|yml|tokens|vocab)$") && !RmtAssetMissing(A_LoopFileFullPath)) {
                    path := RmtPaths.RelativeTo(A_LoopFileFullPath, RmtPaths.App())
                    files[StrLower(path)] := {path: path, source: A_LoopFileFullPath}
                }
            }
        }
        ; 保留各插件已有的许可证与署名，避免把开发源码或下载断点打进包。
        dirs := Map()
        for key, file in files {
            SplitPath(file.source, , &dir)
            dirs[dir] := true
        }
        for dir in dirs {
            loop files, RmtPaths.Join(dir, "*"), "F" {
                if (RegExMatch(A_LoopFileName, "i)^(?:.*(?:LICENSE|COPYING|NOTICE|README).*)\.(txt|md)$")) {
                    path := RmtPaths.RelativeTo(A_LoopFileFullPath, RmtPaths.App())
                    files[StrLower(path)] := {path: path, source: A_LoopFileFullPath}
                }
            }
        }
        ; 扫描模型目录与许可证时也会找到内置文件。
        for path in rules.legacy
            if (files.Has(StrLower(path)))
                files.Delete(StrLower(path))
        result := []
        for key, file in files
            result.Push(file)
        return result
    }

    static Export(owner := 0) {
        if (this.Busy)
            return
        this.Busy := true
        try {
            if (!RmtDialog.Confirm(GetLang("确定将本地已安装的扩展和驱动安装资源导出为 RMT-Plugins.zip 吗？不包含软件本体和个人配置。"), GetLang("扩展导出"), owner))
                return
            folder := DirSelect(, , GetLang("选择扩展包保存目录"))
            if (folder == "")
                return
            path := RmtPaths.Join(folder, "RMT-Plugins.zip")
            overwrite := !!FileExist(path)
            if (overwrite && !RmtDialog.Confirm(GetLang("文件已存在，是否覆盖？"), GetLang("扩展导出"), owner))
                return
            rules := this.Rules()
            files := this.Files(rules)
            if (!files.Length)
                throw Error(GetLang("未找到可导出的本地扩展。"))
            this.Run({mode: "export", root: RmtPaths.App(), archive: path, overwrite: overwrite, rules: rules, files: files}, GetLang("扩展导出"), owner)
            RmtDialog.Info(GetLang("扩展导出完成。") "`n" path, GetLang("扩展导出"), owner)
        } catch as err
            this.Error(err, owner)
        finally this.Busy := false
    }

    static Import(owner := 0) {
        if (this.Busy)
            return
        this.Busy := true
        try {
            path := FileSelect(1, , GetLang("选择 RMT-Plugins.zip"), "RMT-Plugins.zip (RMT-Plugins.zip)")
            if (path == "")
                return
            SplitPath(path, &name)
            if (StrLower(name) != "rmt-plugins.zip")
                throw Error(GetLang("只能选择 RMT-Plugins.zip 文件。"))
            rules := this.Rules(&pendingPet)
            result := this.Run({mode: "import", root: RmtPaths.App(), archive: path, rules: rules}, GetLang("扩展导入"), owner)
            ; 仅迁移本次从缺失或不完整变为完整的扩展，旧包单独导入时保留原布局。
            for entry in pendingPet
                if (RmtExtensionCatalog.AnimationReady(entry))
                    RmtExtensionCatalog.FinishPetInstall(entry)
            RmtDriverCatalog.checkedAt := 0
            message := GetLang("扩展导入完成，重启 RMT 后生效。")
            if (result.drivers)
                message .= "`n`n" GetLang("已导入驱动安装资源，驱动需要安装后才能正式生效。")
            RmtDialog.Info(message, GetLang("扩展导入"), owner)
        } catch as err
            this.Error(err, owner)
        finally this.Busy := false
    }

    static Run(job, title, owner) {
        job.arch := A_PtrSize == 8 ? "x64" : "x86"
        job.version := RMT_VERSION
        work := RmtPaths.Join(RMTLogBuildDir(), "PluginTransfer-" A_Now "-" A_TickCount "-" Random(100000, 999999))
        DirCreate(work)
        script := RmtPaths.Join(work, "PluginTransfer.ps1")
        FileInstall("Main\Util\PluginTransfer.ps1", script, true)
        FileAppend(JSON.stringify(job, 0), RmtPaths.Join(work, "job.json"), "UTF-8")
        progress := RmtProgress(title, GetLang("正在处理扩展文件…"), owner)
        pid := 0
        try {
            progress.Show()
            ps := RmtPaths.Windows("System32\WindowsPowerShell\v1.0\powershell.exe")
            Run('"' ps '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' script '" -JobPath "' RmtPaths.Join(work, "job.json") '"', work, "Hide", &pid)
            while (ProcessExist(pid))
                Sleep(100)
            if (!FileExist(RmtPaths.Join(work, "success")))
                throw Error(FileExist(RmtPaths.Join(work, "error.txt")) ? FileRead(RmtPaths.Join(work, "error.txt"), "UTF-8") : GetLang("扩展处理失败，请检查文件是否被占用。"))
            return JSON.parse(FileRead(RmtPaths.Join(work, "success"), "UTF-8"), , false)
        } finally progress.Close()
    }

    static Error(err, owner) {
        RMTLogSys(RMT_LV_WARN, "PluginTransfer", err.Message)
        RmtDialog.Info(GetLang("扩展处理失败，请检查文件是否被占用。") "`n" err.Message, GetLang("提示"), owner)
    }
}
