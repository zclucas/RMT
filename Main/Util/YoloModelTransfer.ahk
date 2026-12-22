#Requires AutoHotkey v2.0

; 模型包复用 RMPK 容器。包内只使用序号定位数据，绝不沿用来源机器的模型路径。
class YoloModelTransfer {
    static Busy := false
    Training := YoloTraining()
    Library := "Plugins\YOLO\models\custom"
    KeepBackup := false

    static Run(exporting, owner) {
        if (this.Busy)
            return
        this.Busy := true
        job := YoloModelTransfer()
        title := GetLang(exporting ? "导出模型" : "导入模型")
        try {
            if (exporting) {
                items := job.Catalog()
                if (!items.Length)
                    return RmtDialog.Info(GetLang("没有可导出的模型"), title, owner)
                selected := job.Pick(items, owner)
                if (!selected.Items.Length)
                    return
                file := FileSelect("S", "RMT-YOLO.rmtyolo", title, "RMT YOLO (*.rmtyolo)")
                if (file == "")
                    return
                if (!RegExMatch(file, "i)\.rmtyolo$"))
                    file .= ".rmtyolo"
                if (FileExist(file) && !RmtDialog.Confirm(GetLang("文件已存在，是否覆盖？"), title, owner))
                    return
                job.Export(selected.Items, file, selected.IncludeTraining)
                RmtDialog.Info(GetLang("导出完成") "`n" file, title, owner)
            } else {
                if (IsObject(YoloTraining.Job))
                    return RmtDialog.Info(GetLang("请等待训练结束后再导入模型。"), title, owner)
                file := FileSelect(3, , title, "RMT YOLO (*.rmtyolo;*.onnx)")
                if (file == "")
                    return
                result := job.Import(file, (name) => RmtDialog.Choose(
                    Format(GetLang("模型“{}”已存在，是否覆盖？"), name), title, GetLangArr(["覆盖", "跳过"]), owner, 0, 2) == 1)
                RmtDialog.Info(Format(GetLang("已导入 {} 个模型，跳过 {} 个。"), result.Done, result.Skipped), title, owner)
            }
        } catch as err {
            RmtDialog.Info(err.Message, title, owner)
        } finally {
            this.Busy := false
        }
    }

    Pick(items, owner) {
        title := GetLang("导出模型")
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(30, "Auto", "*", "Auto")
        XAMLHost.AddTitleBar(main, title, 30)
        main.Add("CheckBox").Grid_Row(1).Name("IncludeTraining").IsChecked("False").Margin("16,12,16,8")
            .Foreground("{DynamicResource InputText}").Add("TextBlock").TextWrapping("Wrap").Text(GetLang("包含训练数据（原图和标注）"))
        list := main.Add("Border").Grid_Row(2).Margin("16,0").Padding("10,4").CornerRadius(5)
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1).Background("{DynamicResource InputBg}")
            .Add("ScrollViewer").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled").Add("StackPanel")
        for i, item in items {
            row := list.Add("Grid").MinHeight(34)
            row.Cols("*", "Auto")
            row.Add("CheckBox").Name("Model" i).IsEnabled(item.Weight == "" ? "False" : "True").VerticalAlignment("Center").Foreground("{DynamicResource InputText}")
                .Add("TextBlock").Text(SubStr(item.Name, 1, 1) == "{" ? "{}" item.Name : item.Name).TextTrimming("CharacterEllipsis")
            kind := item.Weight == "" ? GetLang("训练数据") : "ONNX"
            row.Add("TextBlock").Name("Kind" i).Grid_Column(1).Margin("8,0,0,0").VerticalAlignment("Center").Text(kind).Foreground("{DynamicResource TextSub}")
        }
        bar := main.Add("StackPanel").Grid_Row(3).Orientation("Horizontal").HorizontalAlignment("Right").Margin("16,12")
        bar.Add("Button").Name("Cancel").Height(32).MinWidth(86).Content(GetLang("取消")).IsCancel("True")
        bar.Add("Button").Name("Export").Height(32).MinWidth(86).Margin("8,0,0,0").Content(GetLang("导出")).IsDefault("True")
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", 30)
        ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
        ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(title) '" Width="460" Height="380" MinWidth="360" MinHeight="240"')
        ui.xaml := StrReplace(ui.xaml, "%resources%", "")
        selected := {Items:[], IncludeTraining:false}, closed := false
        close := (*) => ui.Update("Window", "Close", "")
        toggleTraining(enabled, *) {
            for i, item in items {
                if (item.Weight == "") {
                    if (!enabled)
                        ui.Update("Model" i, "IsChecked", "False")
                    ui.Update("Model" i, "IsEnabled", enabled ? "True" : "False")
                } else if (item.Project != "")
                    ui.Update("Kind" i, "Text", enabled ? "ONNX + " GetLang("训练数据") : "ONNX")
            }
        }
        accept(*) {
            selected.IncludeTraining := ui.Query("IncludeTraining>IsChecked") = "True"
            for i, item in items
                if ((item.Weight != "" || selected.IncludeTraining) && ui.Query("Model" i ">IsChecked") = "True")
                    selected.Items.Push(item)
            if (!selected.Items.Length)
                return RmtDialog.Info(GetLang("请至少选择一个模型"), title, ui.wpfHwnd)
            close()
        }
        ui.OnEvent("Window", "Closing", (*) => (closed := true))
        ui.OnEvent("Window", "LoadedHwnd", (*) => XamlWin.OnLoadTheme(ui))
        ui.OnEvent("BtnClosePanel", "Click", close)
        ui.OnEvent("Cancel", "Click", close)
        ui.OnEvent("IncludeTraining", "Checked", toggleTraining.Bind(true))
        ui.OnEvent("IncludeTraining", "Unchecked", toggleTraining.Bind(false))
        ui.OnEvent("Export", "Click", accept)
        if (XamlWin.Open(ui, "", owner))
            while (!closed && WinExist(ui.wpfHwnd))
                Sleep(40)
        return selected
    }

    BuiltIn(name, path := "") {
        SplitPath(path, &file)
        return RegExMatch(name, "i)^yolo(?:26n|n26)(?:\.onnx)?$") || file = "yolo26n.onnx"
    }

    Catalog() {
        t := this.Training
        models := Map()
        models.CaseSense := "Off"
        for name in YoloModelStore.List() {
            path := YoloModelStore.ResolvePath(name)
            if (!this.BuiltIn(name, path) && RegExMatch(path, "i)\.onnx$") && FileExist(path))
                models[name] := {Name:name, Weight:path, Project:"", Legacy:0}
        }
        names := t.Folders(t.ModelRoot)
        if (t.Folders(t.Root).Length)
            names.Push(GetLang("默认模型"))
        for name in names {
            if (this.BuiltIn(name, YoloModelStore.ResolvePath(name)))
                continue
            if (!models.Has(name))
                models[name] := {Name:name, Weight:"", Project:"", Legacy:0}
            item := models[name]
            item.Legacy := name = GetLang("默认模型")
            item.Project := item.Legacy ? t.Root : t.ModelRoot "\" name
        }
        result := []
        for name, item in models
            result.Push(item)
        return result
    }

    CheckName(name) {
        if (Type(name) != "String" || name == "" || Trim(name) != name || InStr(name, "\") || name = ".models")
            throw Error(GetLang("无效的打包文件格式"))
        FolderPackager._ValidateEntry(name "\check.json")
    }

    CheckModelName(name) {
        this.CheckName(name)
        if (this.BuiltIn(name, YoloModelStore.ResolvePath(name)))
            throw Error(GetLang("请创建其他模型，不能覆盖内置模型。"))
    }

    Stage() {
        dir := RmtPaths.Cache("YoloTransfer-" A_TickCount "-" Random(100000,999999))
        if (!DllCall("CreateDirectoryW", "Str", dir, "Ptr", 0))
            throw OSError()
        return dir
    }

    ; 只传递样本原图和它的标注，避免夹带同目录的其他个人文件。
    Samples(source, dest) {
        count := 0
        DirCreate(dest)
        FolderPackager._RejectReparsePoint(source)
        loop files source "\*", "F" {
            if (!RegExMatch(A_LoopFileExt, "i)^(png|jpe?g|bmp)$"))
                continue
            path := A_LoopFileFullPath
            FolderPackager._RejectReparsePoint(path)
            FileCopy(path, dest "\" A_LoopFileName)
            count++
            if (FileExist(path ".json")) {
                FolderPackager._RejectReparsePoint(path ".json")
                FileCopy(path ".json", dest "\" A_LoopFileName ".json")
                count++
            }
        }
        return count
    }

    Export(items, file, includeTraining := false) {
        stage := this.Stage()
        try {
            models := []
            for i, item in items {
                this.CheckName(item.Name)
                withProject := includeTraining && item.Project != ""
                if (!withProject && item.Weight == "")
                    throw Error(GetLang("没有可导出的模型"))
                if (withProject && !DirExist(item.Project))
                    throw Error(GetLang("文件夹不存在:") item.Project)
                targets := withProject ? this.Training.Folders(item.Project) : ""
                model := {Name:item.Name, Legacy:withProject && item.Legacy, Targets:targets, Weight:item.Weight != ""}
                models.Push(model)
                dir := stage "\" i
                DirCreate(dir)
                if (model.Weight) {
                    FileCopy(item.Weight, dir "\model.onnx")
                    if (!FileGetSize(dir "\model.onnx"))
                        throw Error(GetLang("读取模型信息失败。"))
                    scores := this.Training.ReadScores(item.Name)
                    if IsObject(scores) {
                        this.Training.TransferScores(scores, withProject ? item.Project : "", YoloModelStore.Labels(item.Name), false)
                        model.Scores := scores
                    }
                    labels := YoloModelStore.Labels(item.Name)
                    if (labels.Count)
                        model.TargetNames := JSON.stringify(labels, 0)
                    task := YoloModelStore.GetTask(item.Name)
                    if (Yolo.Tasks.Has(task))
                        model.Task := task
                }
                if (withProject) {
                    model.SampleFiles := 0
                    for j, target in targets {
                        this.CheckName(target)
                        model.SampleFiles += this.Samples(item.Project "\" target, dir "\" j)
                    }
                }
            }
            FileAppend(JSON.stringify({Version:1, Models:models}, 0), stage "\models.json", "UTF-8-RAW")
            FolderPackager.PackFolder(stage, file, "", false)
        } finally {
            try DirDelete(stage, true)
        }
    }

    ReadPackage(file, stage) {
        if (RegExMatch(file, "i)\.onnx$")) {
            SplitPath(file, , , , &name)
            this.CheckModelName(name)
            if (!FileGetSize(file))
                throw Error(GetLang("无效的打包文件格式"))
            return [{Name:name, Weight:file, Project:"", Legacy:0}]
        }
        source := stage "\unpack"
        FolderPackager.UnpackFile(file, source)
        invalid := GetLang("无效的打包文件格式")
        if (!FileExist(source "\models.json"))
            throw Error(invalid)
        manifest := JSON.parse(FileRead(source "\models.json", "UTF-8"), , false)
        if (manifest.Version != 1 || !(manifest.Models is Array) || !manifest.Models.Length)
            throw Error(invalid)
        items := [], seen := Map()
        seen.CaseSense := "Off"
        for i, model in manifest.Models {
            name := model.Legacy ? GetLang("默认模型") : model.Name
            this.CheckModelName(name)
            if (seen.Has(name) || (!model.Legacy && model.Targets is Array && name = GetLang("默认模型")))
                throw Error(invalid)
            seen[name] := true
            dir := source "\" i
            weight := model.Weight ? dir "\model.onnx" : ""
            if (weight != "" && (!FileExist(weight) || !FileGetSize(weight)))
                throw Error(invalid)
            project := ""
            if (model.Targets is Array) {
                project := stage "\project" i
                DirCreate(project)
                sampleFiles := 0
                for j, target in model.Targets {
                    this.CheckName(target)
                    if (FileExist(project "\" target))
                        throw Error(invalid)
                    sampleFiles += this.Samples(dir "\" j, project "\" target)
                }
                ; 空目标没有文件条目。新包额外核对原图和标注总数，旧包沿用原有校验。
                if (model.HasOwnProp("SampleFiles") && model.SampleFiles != sampleFiles)
                    throw Error(invalid)
            } else if (weight == "" || model.Legacy)
                throw Error(invalid)
            task := model.HasOwnProp("Task") && Yolo.Tasks.Has(model.Task) ? model.Task : ""
            targetNames := model.HasOwnProp("TargetNames") ? model.TargetNames : ""
            if (targetNames != "") {
                labels := JSON.parse(targetNames)
                if !(labels is Map)
                    throw Error(invalid)
                for original, label in labels
                    this.CheckName(label)
            }
            scores := Yolo._Prop(model, "Scores")
            if IsObject(scores) {
                this.Training.TransferScores(scores, project, targetNames == "" ? Map() : JSON.parse(targetNames), true)
            }
            items.Push({Name:name, Project:project, Weight:weight, Legacy:model.Legacy, Task:task,
                TargetNames:targetNames, Scores:scores})
        }
        return items
    }

    Import(file, overwrite) {
        stage := this.Stage()
        count := 0
        try {
            items := this.ReadPackage(file, stage)
            t := this.Training
            registered := Map()
            registered.CaseSense := "Off"
            for name in YoloModelStore.List()
                registered[name] := name
            for i, item in items {
                name := registered.Get(item.Name, item.Name)
                item.Name := name
                exists := item.Legacy ? t.Folders(t.Root).Length : DirExist(t.ModelRoot "\" name)
                if ((exists || registered.Has(name) || FileExist(RmtPaths.App(this.Library "\" name ".onnx"))) && !overwrite.Call(name))
                    continue
                if (item.Project != "" && IsObject(view := YoloTraining.Current) && view.Editing != ""
                    && view.Project = (item.Legacy ? t.Root : t.ModelRoot "\" name))
                    throw Error(GetLang("请先保存或取消当前图片标注。"))
                this.Install(item, stage "\backup" i)
                count++
            }
            return {Done:count, Skipped:items.Length-count}
        } finally {
            if (!this.KeepBackup)
                try DirDelete(stage, true)
            if (count && IsObject(view := YoloTraining.Current)) {
                SplitPath(view.Project, &current)
                if (view.Project = view.Root)
                    current := ""
                view.Project := "", view.Folder := ""
                view.ReloadModels(current)
            }
        }
    }

    SetScores(name, scores) {
        if IsObject(scores)
            CfgWrite(JSON.stringify(scores, 0), YoloModelStore.File(), YoloModelStore.ScoreSection, name)
        else
            CfgDelete(YoloModelStore.File(), YoloModelStore.ScoreSection, name)
    }

    SetLabels(name, value) {
        if (value == "")
            CfgDelete(YoloModelStore.File(), YoloModelStore.LabelSection, name)
        else
            CfgWrite(value, YoloModelStore.File(), YoloModelStore.LabelSection, name)
    }

    ; 单个模型独立提交。外部登记的模型只改指向，不写回原文件。
    Install(item, backup) {
        t := this.Training, name := item.Name
        this.CheckModelName(name)
        changes := []
        if (item.Project != "") {
            FolderPackager._RejectReparsePoint(t.Root)
            FolderPackager._RejectReparsePoint(t.ModelRoot)
            if (item.Legacy) {
                ; 旧项目与其他项目共享根目录，只替换包里包含的目标。
                for target in t.Folders(item.Project)
                    changes.Push({Source:item.Project "\" target, Dest:t.Root "\" target})
            } else
                changes.Push({Source:item.Project, Dest:t.ModelRoot "\" name})
        }
        if (item.Weight != "") {
            relative := this.Library "\" name ".onnx"
            dest := RmtPaths.App(relative)
            for folder in ["Plugins", "Plugins\YOLO", "Plugins\YOLO\models", this.Library]
                FolderPackager._RejectReparsePoint(RmtPaths.App(folder))
            previous := YoloModelStore.Get(name), task := YoloModelStore.GetTask(name)
            oldScores := t.ReadScores(name)
            oldLabels := CfgRead(YoloModelStore.File(), YoloModelStore.LabelSection, name, "")
            FileCopy(item.Weight, backup ".onnx")
            ; 未安装推理组件时沿用包内任务类型，能加载 ONNX 时以实际探测为准。
            detected := item.HasOwnProp("Names") ? "detect" : (item.HasOwnProp("Task") ? item.Task : "")
            if (!Yolo.MissingFiles().Length && Yolo.IsAvailable()) {
                detected := Yolo.ProbeTask(backup ".onnx", &names)
                if (item.HasOwnProp("Names") && (detected != "detect" || JSON.stringify(names, 0) != JSON.stringify(item.Names, 0)))
                    throw Error(GetLang("读取模型信息失败。"))
                if (detected == "")
                    throw Error(GetLang("读取模型信息失败。"))
            }
            changes.Push({Source:backup ".onnx", Dest:dest})
        }
        DirCreate(backup)
        undo := [], updating := false
        try {
            for i, change in changes {
                path := change.Dest
                FolderPackager._RejectReparsePoint(path)
                SplitPath(path, , &parent)
                DirCreate(parent)
                old := backup "\" i
                if (FileExist(path)) {
                    if (!!DirExist(path) != !!DirExist(change.Source))
                        throw Error(GetLang("目标已存在"))
                    this.Move(path, old)
                    undo.InsertAt(1, {Source:old, Dest:path})
                }
                this.Move(change.Source, path)
                undo.InsertAt(1, {Source:path, Dest:change.Source})
            }
            if (item.Weight != "") {
                updating := true
                YoloModelStore.Set(name, relative)
                ; 新训练的权重已包含新名称，只有导入旧权重时才需要包内映射。
                this.SetLabels(name, Yolo._Prop(item, "TargetNames"))
                this.SetScores(name, Yolo._Prop(item, "Scores"))
                if (detected == "")
                    CfgDelete(YoloModelStore.File(), YoloModelStore.TaskSection, name)
                else
                    YoloModelStore.SetTask(name, detected)
                Cfg_FlushFile(YoloModelStore.File())
                Yolo.ReleaseAll()
            }
        } catch as err {
            this.KeepBackup := true
            for change in undo
                this.Move(change.Source, change.Dest)
            if (updating) {
                if (previous == "")
                    YoloModelStore.Delete(name)
                else
                    YoloModelStore.Set(name, previous)
                YoloModelStore.SetTask(name, task)
                this.SetLabels(name, oldLabels)
                this.SetScores(name, oldScores)
                Cfg_FlushFile(YoloModelStore.File())
            }
            this.KeepBackup := false
            throw err
        }
        ; 仅在权重与登记均提交后通知，界面刷新失败不回滚已安装的模型。
        if (item.Weight != "")
            try YoloGui.ModelAdded(name)
    }

    Move(source, dest) {
        if (DirExist(source))
            DirMove(source, dest)
        else
            FileMove(source, dest)
    }
}
