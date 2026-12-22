#Requires AutoHotkey v2.0

class YoloTraining {
    static Current := ""
    static GallerySize := 6
    Root := RmtPaths.App("YoloTraining")
    ThumbRoot := RmtPaths.Cache("YoloTraining")
    Types := []
    TypeIndex := 0
    FilterIndex := 0
    SortIndex := 0
    Samples := Map()
    ShowPredictions := false
    Prediction := ""
    Files := []
    Folder := ""

    static Open(owner, preferred := "") {
        static opening := false
        if opening
            return
        opening := true
        try {
            if IsObject(this.Current) && this.Current.Activate()
                return
            view := YoloTraining()
            this.Current := view
            try view.Show(owner, preferred)
            catch as err {
                view.Detach()
                try view.ui.Update("Window", "Close", "")
                try RMTLogUi("模型训练", err.Message " " err.Stack, RMT_LV_WARN)
                RmtDialog.Info(err.Message, GetLang("模型训练"), owner)
            }
        } finally {
            opening := false
        }
    }

    Activate() {
        hwnd := this.ui.wpfHwnd
        if (this.ui._closeRequested || !hwnd || !DllCall("IsWindow", "Ptr", hwnd)
            || XAMLHost._instances.Get(this.ui.id, 0) != this.ui)
            return false
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd)
                WinShow(hwnd)
            if DllCall("IsIconic", "Ptr", hwnd)
                WinRestore(hwnd)
            WinActivate(hwnd)
        } catch as err {
            try RMTLogUi("模型训练", err.Message, RMT_LV_WARN)
        }
        return YoloTraining.Current == this && DllCall("IsWindow", "Ptr", hwnd)
    }

    Detach(*) {
        if (YoloTraining.Current == this)
            YoloTraining.Current := ""
    }

    Layout() {
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(30, "*", "Auto")
        XAMLHost.AddTitleBar(main, GetLang("模型训练"), 30)
        body := main.Add("Grid").Name("Browser").Background("Transparent").Grid_Row(1).Margin("16,12,16,16")
        body.Cols(196, 16, "*")
        body.Rows("Auto", 44, "*")
        model := body.Add("Grid").Grid_ColumnSpan(3)
        model.Cols(CmdEditorForm.LabelWidth(), "2*", 8, "Auto", "Auto", "*", "Auto")
        CmdEditorForm.Label(model, "模型")
        model.Add("ComboBox").Name("Models").Grid_Column(1).Height(32)
        model.Add("Border", this.ScoreBadge("Model", true)).Grid_Column(3).VerticalAlignment("Center")
        create := model.Add("Button").Name("AddModel").Grid_Column(4).Height(32).Padding("10,0")
            .Add("StackPanel").Orientation("Horizontal")
        create.Add("TextBlock").Text(Chr(0xE710)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(15).VerticalAlignment("Center").Margin("0,0,6,0")
        create.Add("TextBlock").Text(GetLang("创建模型")).VerticalAlignment("Center")
        model.Add("Button").Name("OpenDir").Grid_Column(6).Content(GetLang("打开目录")).Height(32)
        head := body.Add("Grid").Grid_Row(1)
        head.Cols("*", 28)
        head.Add("TextBlock").Text(GetLang("目标列表")).VerticalAlignment("Center").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
        CmdEditorForm.IconButton(head, "AddType", 0xE710, "添加目标").Grid_Column(1)
        body.Add("ListBox").Name("Types").Grid_Row(2).SetProp("ScrollViewer.HorizontalScrollBarVisibility", "Disabled")
            .Background("{DynamicResource InputBg}")
            .Foreground("{DynamicResource InputText}").BorderBrush("{DynamicResource ControlBorder}")
        tools := body.Add("Grid").Grid_Row(1).Grid_Column(2).Cols("*", "Auto", "Auto", "Auto")
        CmdEditorForm.IconButton(tools, "AddAtEnd", 0xE710, "添加图片").Grid_Column(3)
            .Margin("8,0,0,0").VerticalAlignment("Center").Visibility("Collapsed")
        filter := tools.Add("ComboBox").Name("SampleFilter").Grid_Column(1).MinWidth(114).MaxWidth(186).Height(28).SelectedIndex(0)
        for option in [GetLang("全部素材"), GetLang("未标注"), GetLang("未评估"), GetLang("低分素材（<70）"), GetLang("存在漏检"), GetLang("存在误检")]
            filter.Add("ComboBoxItem").Content(option)
        order := tools.Add("ComboBox").Name("SampleOrder").Grid_Column(2).Margin("8,0,0,0").MinWidth(128).MaxWidth(190).Height(28).SelectedIndex(0)
        for option in [GetLang("默认排序"), GetLang("评分从低到高"), GetLang("评分从高到低")]
            order.Add("ComboBoxItem").Content(option)
        tools.Add("TextBlock").Name("Summary").TextTrimming("CharacterEllipsis")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        frame := body.Add("Border").Grid_Row(2).Grid_Column(2).CornerRadius(6).Padding("4")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
        area := frame.Add("Grid")
        size := YoloTraining.GallerySize
        rows := []
        loop size
            rows.Push("*")
        area.Rows(rows*)
        area.Add("Border").Name("TileSize").Margin("0,0,0,2").IsHitTestVisible("False")
        gallery := area.Add("ListBox").Name("Gallery").Grid_RowSpan(size).Background("Transparent").BorderThickness(0).Padding("0")
            .SetProp("ScrollViewer.HorizontalScrollBarVisibility", "Disabled").SetProp("ScrollViewer.VerticalScrollBarVisibility", "Auto")
            .SetProp("ScrollViewer.CanContentScroll", "False")
        gallery.InjectResources('<Geometry x:Key="AnnotationBox">' RmtFormLabel._VectorSpec(RmtFormLabel.GlyphFor("目标选择")).data '</Geometry>')
        gallery.SetProp("Tag", "{Binding ActualHeight, ElementName=TileSize}")
        gallery.Add("ListBox.ItemsPanel").Add("ItemsPanelTemplate").Add("UniformGrid").Columns(size).VerticalAlignment("Top")
        style := gallery.Add("ListBox.ItemContainerStyle").Add("Style").TargetType("ListBoxItem")
        style.Add("Setter").Property("Cursor").Value("Hand")
        style.Add("Setter").Property("BorderBrush").Value("{DynamicResource ControlBorder}")
        template := style.Add("Setter").Property("Template").Add("Setter.Value").Add("ControlTemplate").TargetType("ListBoxItem")
        tile := template.Add("Border").Margin("3").CornerRadius(5).BorderThickness(1)
            .BorderBrush("{TemplateBinding BorderBrush}").Background("{DynamicResource InputBg}")
        tile.Add("ContentPresenter")
        style.Add("Style.Triggers").Add("Trigger").Property("IsMouseOver").Value("True")
            .Add("Setter").Property("BorderBrush").Value("{DynamicResource Accent}")

        footer := main.Add("Grid").Name("TrainFooter").Grid_Row(2).Margin("16,0,16,14")
        footer.Cols("*", "Auto", "Auto")
        status := footer.Add("StackPanel").VerticalAlignment("Center")
        status.Add("TextBlock").Name("TrainStatus").TextTrimming("CharacterEllipsis").Foreground("{DynamicResource TextSub}")
        status.Add("ProgressBar").Name("TrainBar").Height(5).Margin("0,5,0,0").Maximum(100).Visibility("Collapsed")
        footer.Add("TextBlock").Grid_Column(1).Name("TrainPercent").VerticalAlignment("Center").Margin("12,0").Foreground("{DynamicResource TextMain}")
        action := footer.Add("Button").Grid_Column(2).Name("TrainButton").Height(34).Padding("14,0")
            .Add("StackPanel").Orientation("Horizontal")
        action.Add("TextBlock").Name("TrainIcon").FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").VerticalAlignment("Center").Margin("0,0,6,0")
        action.Add("TextBlock").Name("TrainText").VerticalAlignment("Center")
        edit := main.Add("Grid").Name("Editor").Grid_Row(1).Margin("16,12,16,16").Visibility("Collapsed")
        edit.Rows("Auto", "*", "Auto")
        titleRow := edit.Add("Grid").Cols("*", "Auto")
        titleRow.Add("CheckBox").Name("ShowPredictions").Grid_Column(1).Margin("8,0,0,0")
            .Content(GetLang("显示预测框")).ToolTip(GetLang("绿色实线为人工标注，红色虚线为模型预测"))
        titleRow.Add("TextBlock").Name("Caption").TextTrimming("CharacterEllipsis").FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
        edit.InjectResources(RmtImageTools.TransparencyGrid())
        edit.Add("Border").Grid_Row(1).Margin("0,10").Background("{StaticResource ImageTransparencyGrid}").IsHitTestVisible("False")
        viewport := edit.Add("ScrollViewer").Name("Viewport").Grid_Row(1).Margin("0,10").Background("Transparent")
            .HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Auto")
            .HorizontalContentAlignment("Center").VerticalContentAlignment("Center").CanContentScroll("False").Focusable("True")
        work := viewport.Add("Grid").Name("Surface").Background("Transparent").ClipToBounds("True").Focusable("True")
            .UseLayoutRounding("False").SnapsToDevicePixels("False").Cursor("Cross")
            .Width("{Binding Source.PixelWidth, ElementName=Photo, FallbackValue=1, TargetNullValue=1}")
            .Height("{Binding Source.PixelHeight, ElementName=Photo, FallbackValue=1, TargetNullValue=1}")
        work.Add("Grid.LayoutTransform").Add("ScaleTransform").SetProp("x:Name", "ZoomScale").ScaleX(1).ScaleY(1)
        work.Add("Image").Name("Photo").Stretch("Fill").IsHitTestVisible("False")
        work.Add("Canvas").Name("Overlay").IsHitTestVisible("False")
        bar := edit.Add("Grid").Grid_Row(2)
        bar.Cols("*", "Auto", "Auto", "Auto")
        bar.Add("TextBlock").Text(GetLang("拖动框选，拖边调整")).TextWrapping("Wrap")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        for i, key in ["删除选框", "取消", "保存"]
            bar.Add("Button").Name(["RemoveBox", "Cancel", "Save"][i]).Grid_Column(i).Content(GetLang(key)).Height(32).Margin("8,0,0,0")
        return main.ToString()
    }

    Show(owner, preferred := "") {
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", 30)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", this.Layout()), "", owner)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(GetLang("模型训练")) '" Width="940" Height="700" MinWidth="700" MinHeight="460"')
        this.ui.xaml := StrReplace(this.ui.xaml, "%resources%", '<sys:Boolean x:Key="RmtRevealTimeout">True</sys:Boolean>')
        this.ui.disposeOnClose := true
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "Detach"))
        this.ui.OnEvent("Window", "LoadedHwnd", (*) => XamlWin.OnLoadTheme(this.ui))
        this.ui.OnEvent("BtnClosePanel", "Click", (*) => this.ui.Update("Window", "Close", ""))
        this.ui.OnEvent("TrainButton", "Click", ObjBindMethod(this, "TrainingAction"))
        this.ui.OnEvent("Models", "SelectionChanged", (*) => DllCall("IsWindow", "Ptr", this.ui.wpfHwnd) && this.SelectModel())
        this.ui.OnEvent("Types", "SelectionChanged", (*) => DllCall("IsWindow", "Ptr", this.ui.wpfHwnd) && this.SelectType())
        for control in ["SampleFilter", "SampleOrder"]
            this.ui.OnEvent(control, "SelectionChanged", ObjBindMethod(this, "ChangeView"))
        this.ui.OnEvent("ShowPredictions", "Checked", ObjBindMethod(this, "TogglePredictions", true))
        this.ui.OnEvent("ShowPredictions", "Unchecked", ObjBindMethod(this, "TogglePredictions", false))
        this.ui.OnEvent("Types", "PreviewMouseRightButtonDown", ObjBindMethod(this, "Context", true))
        this.ui.OnEvent("Gallery", "PreviewMouseRightButtonDown", ObjBindMethod(this, "Context", false))
        this.ui.OnEvent("Gallery", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "GalleryClick"))
        this.ui.OnEvent("AddAtEnd", "Click", (*) => this.Act("Pick", "add"))
        this.ui.OnEvent("Browser", "FileDrop", (state, *) => this.Act("Import", StrSplit(state.Get("FileDrop", ""), "|")))
        for btn in ["AddModel", "AddType", "OpenDir", "RemoveBox", "Save", "Cancel"]
            this.ui.OnEvent(btn, "Click", ObjBindMethod(this, "Act", btn, ""))
        this.ui.OnEvent("Viewport", "ImageViewChanged", ObjBindMethod(this, "ZoomChanged"))
        for event, phase in Map("PreviewMouseLeftButtonDown", "down", "PreviewMouseMove", "move", "PreviewMouseLeftButtonUp", "up")
            this.ui.OnEvent("Surface", event, ObjBindMethod(this, "Pointer", phase))
        DirCreate(this.Root)
        if (!XamlWin.Open(this.ui, "", owner, 8000))
            throw Error(GetLang("模型训练窗口打开超时，请重试。"))
        if (YoloTraining.Current != this || this.ui._closeRequested)
            return
        this.ui.Update("Browser", "EnableDropTarget", "YoloSample")
        this.ui.Update("Viewport", "EnableImageViewport", "Surface,Photo,ZoomScale")
        this.ReloadModels(IsObject(YoloTraining.Job) ? YoloTraining.Job.Name : preferred)
        this.ShowProgress(GetLang("使用已标注图片训练，首次运行需联网下载训练环境和权重。"))
    }

    static Job := ""

    TrainingAction(*) {
        if (IsObject(YoloTraining.Job)) {
            YoloTraining.Cancel()
            return
        }
        try {
            if (YoloModelTransfer.Busy)
                throw Error(GetLang("请等待模型导入或导出完成。"))
            name := GetLang("默认模型")
            if (this.Project != this.Root)
                SplitPath(this.Project, &name)
            transfer := YoloModelTransfer()
            transfer.CheckModelName(name)
            if (!this.HasLabels())
                throw Error(GetLang("请先为当前模型的图片框选目标并保存。"))
            if ((YoloModelStore.Get(name) != "" || FileExist(RmtPaths.App(transfer.Library "\" name ".onnx")))
                && RmtDialog.Choose(Format(GetLang("模型“{}”已存在，是否覆盖？"), name), GetLang("开始训练"),
                    GetLangArr(["覆盖", "取消"]), this.ui.wpfHwnd, 0, 2) != 1)
                return
            YoloTraining.Start(name, this.Project, this.ui.wpfHwnd)
        } catch as err {
            RmtDialog.Info(err.Message, GetLang("模型训练"), this.ui.wpfHwnd)
        }
    }

    HasBoxes(path) {
        if FileExist(path ".json") {
            try {
                boxes := JSON.parse(FileRead(path ".json", "UTF-8"))
                return boxes is Array && boxes.Length > 0
            }
        }
        return false
    }

    HasLabels(target := "") {
        for name in (target == "" ? this.Folders(this.Project) : [target]) {
            loop files this.Project "\" name "\*", "F" {
                if (!InStr(A_LoopFileAttrib, "L") && RegExMatch(A_LoopFileExt, "i)^(png|jpe?g|bmp)$")
                    && this.HasBoxes(A_LoopFileFullPath))
                    return true
            }
        }
        return false
    }

    static Start(name, project, owner) {
        if (IsObject(this.Job))
            return
        if (!A_Is64bitOS)
            throw Error(GetLang("模型训练需要 64 位 Windows。"))
        cache := RmtPaths.Cache("YoloTrainer")
        python := cache "\venv\Scripts\python.exe"
        dir := RMTLogBuildDir() "\YoloTrain-" A_Now "-" Random(100000, 999999)
        if (!DllCall("CreateDirectoryW", "Str", dir, "Ptr", 0))
            throw OSError()
        script := dir "\YoloTrainer.py"
        try {
            FileInstall("Main\Util\YoloTrainer.py", script, true)
            FileAppend(JSON.stringify({cache:cache, project:project, epochs:30}, 0), dir "\job.json", "UTF-8-RAW")
            cmd := '"' python '" -I -X utf8 "' script '"'
            ready := false
            if (FileExist(python))
                try ready := RunWait(cmd ' --check "' cache '"', dir, "Hide") == 0
            if (!ready) {
                prompt := GetLang("模型训练需要 64 位 Python。是否自动下载并安装缺少的 Python、训练依赖和预训练权重？")
                    . "`n`n" GetLang("安装到 RMT 缓存目录，不修改系统环境变量。安装完成后自动开始训练。")
                if (RmtDialog.Choose(prompt, GetLang("安装训练环境"), GetLangArr(["自动安装", "取消"]), owner) != 1) {
                    DirDelete(dir, true)
                    return
                }
                setup := dir "\YoloTrainerSetup.ps1"
                FileInstall("Main\Util\YoloTrainerSetup.ps1", setup, true)
                ps := RmtPaths.NativeSystem("WindowsPowerShell\v1.0\powershell.exe")
                cmd := '"' ps '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' setup '"'
            }
            stamps := Map()
            for target in YoloTraining().Folders(project)
                stamps[target] := YoloTraining.Stamp(project "\" target)
            Run(cmd, dir, "Hide", &pid)
        } catch as err {
            try DirDelete(dir, true)
            throw err
        }
        this.Job := {Name:name, Project:project, Stamps:stamps, Dir:dir, Pid:pid, Timer:ObjBindMethod(this, "Poll"),
            Exit:ObjBindMethod(this, "Cancel"), Status:GetLang("准备训练"), Percent:0, Cancelled:false}
        OnExit(this.Job.Exit)
        SetTimer(this.Job.Timer, 300)
        if IsObject(this.Current)
            this.Current.ShowProgress()
    }

    static Cancel(*) {
        job := this.Job
        if (IsObject(job) && !job.Cancelled) {
            FileAppend("", job.Dir "\cancel", "UTF-8-RAW")
            job.Cancelled := true
            job.Status := GetLang("正在取消训练")
            if IsObject(this.Current)
                this.Current.ShowProgress()
        }
    }

    ShowProgress(message := "", percent := 0) {
        job := YoloTraining.Job
        active := IsObject(job)
        if (active)
            message := job.Name "   ·   " job.Status, percent := job.Percent
        this.ui.BatchUpdate([
            {ControlName:"Browser", PropertyName:"IsEnabled", Value:active ? "False" : "True"},
            {ControlName:"TrainText", PropertyName:"Text", Value:GetLang(active ? "取消训练" : "开始训练")},
            {ControlName:"TrainIcon", PropertyName:"Text", Value:Chr(active ? 0xE71A : 0xE768)},
            {ControlName:"TrainButton", PropertyName:"IsEnabled", Value:active && job.Cancelled ? "False" : "True"},
            {ControlName:"TrainStatus", PropertyName:"Text", Value:message},
            {ControlName:"TrainStatus", PropertyName:"ToolTip", Value:message},
            {ControlName:"TrainBar", PropertyName:"Visibility", Value:active || percent ? "Visible" : "Collapsed"},
            {ControlName:"TrainBar", PropertyName:"IsIndeterminate", Value:active && percent < 8 ? "True" : "False"},
            {ControlName:"TrainBar", PropertyName:"Value", Value:percent},
            {ControlName:"TrainPercent", PropertyName:"Text", Value:percent >= 8 ? percent "%" : ""}])
    }

    static Poll() {
        static labels := Map("python", "正在下载并安装 Python", "install", "正在安装训练环境", "weights", "正在准备预训练权重",
            "dataset", "正在整理标注", "load", "正在加载模型", "export", "正在导出 ONNX", "evaluate", "正在评估素材", "ready", "正在验证模型")
        job := this.Job
        running := ProcessExist(job.Pid)
        state := ""
        try state := JSON.parse(FileRead(job.Dir "\progress.json", "UTF-8"), , false)
        if (running) {
            if (!IsObject(state) || job.Cancelled || state.stage == "error" || state.stage == "cancel")
                return
            status := state.stage == "train" ? Format(GetLang("正在训练，第 {} / {} 轮"), state.epoch, state.epochs)
                : GetLang(labels.Get(state.stage, "准备训练"))
            if (job.Status != status || job.Percent != state.percent) {
                job.Status := status, job.Percent := state.percent
                if IsObject(this.Current)
                    this.Current.ShowProgress()
            }
            return
        }
        SetTimer(job.Timer, 0)
        OnExit(job.Exit, 0)
        percent := 0, message := GetLang("训练已取消")
        transfer := YoloModelTransfer()
        try {
            if (job.Cancelled)
                return
            if (!IsObject(state))
                throw Error(GetLang("训练进程异常退出，请检查 Python 环境。"))
            if (state.stage == "error") {
                if (state.at == "python")
                    throw Error(GetLang("Python 环境安装失败，请检查网络后重试。") " " state.error)
                if (state.at == "empty")
                    throw Error(GetLang("请先为当前模型的图片框选目标并保存。"))
                if (state.at == "dataset")
                    throw Error(GetLang("标注文件无效") " " state.error)
                throw Error((labels.Has(state.at) ? GetLang(labels[state.at]) " · " : "") state.error)
            }
            if (state.stage != "ready" || !FileExist(job.Dir "\model.onnx"))
                throw Error(GetLang("训练失败"))
            scores := Yolo._Prop(state, "scores")
            if IsObject(scores) {
                for target in scores.targets
                    target.stamp := job.Stamps.Get(target.name, -1)
            }
            transfer.Install({Name:job.Name, Project:"", Weight:job.Dir "\model.onnx",
                Names:state.names, Scores:scores}, job.Dir "\backup")
            percent := 100
            message := Format(GetLang("训练完成，已添加模型“{}”。"), job.Name)
            if state.HasOwnProp("evaluation_error") {
                message .= " " GetLang("素材评估失败，模型已保留。")
                try RMTLogDiag("YOLO", state.evaluation_error, RMT_LV_WARN)
            }
        } catch as err {
            message := GetLang("训练失败") " · " err.Message
            try RMTLogDiag("YOLO", message, RMT_LV_ERROR)
        } finally {
            this.Job := ""
            if (!transfer.KeepBackup)
                try DirDelete(job.Dir, true)
            if IsObject(this.Current) {
                this.Current.ShowProgress(message, percent)
                if (percent == 100 && this.Current.Project = job.Project) {
                    this.Current.RefreshScores()
                    if (this.Current.Editing == "")
                        this.Current.Scan()
                    else
                        this.Current.RefreshPrediction()
                }
            }
            if (!job.Cancelled && (!percent || !IsObject(this.Current)))
                RmtDialog.Info(message, GetLang("模型训练"), IsObject(this.Current) ? this.Current.ui.wpfHwnd : 0)
        }
    }

    ; 旧版目标仍在根目录。新项目单独存放，避免与原有目标同名。
    ModelRoot => this.Root "\.models"
    Project := ""
    Editing := ""
    Zoom := 1
    Drag := ""
    static Item := '<ListBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Tag="'

    Folders(dir) {
        names := []
        loop files dir "\*", "D" {
            if (InStr(A_LoopFileAttrib, "L") || A_LoopFileFullPath = this.ModelRoot)
                continue
            names.Push(A_LoopFileName)
        }
        return names
    }

    ReloadModels(preferred := "") {
        this.Models := this.Folders(this.ModelRoot)
        this.Models.InsertAt(1, GetLang("默认模型"))
        updates := [{ControlName:"Models", PropertyName:"ClearItems", Value:""}]
        selected := 1
        for i, name in this.Models {
            updates.Push({ControlName:"Models", PropertyName:"AddItem", Value:name})
            if (name = preferred)
                selected := i
        }
        updates.Push({ControlName:"Models", PropertyName:"SelectedIndex", Value:selected-1})
        this.ui.BatchUpdate(updates)
        this.SelectModel()
    }

    SelectModel() {
        idx := this.ui.Query("Models>SelectedIndex")
        if (!IsInteger(idx) || !this.Models.Has(idx+1))
            return
        dir := idx ? this.ModelRoot "\" this.Models[idx+1] : this.Root
        if (dir != this.Project) {
            if (this.Project != "" && !IsObject(YoloTraining.Job))
                this.ShowProgress(GetLang("使用已标注图片训练，首次运行需联网下载训练环境和权重。"))
            this.Project := dir
            this.Reload()
        }
    }

    ; 用文件名、大小和高精度修改时间判断训练后是否变更，不解码图片。
    static Stamp(folder) {
        signature := 0
        loop files folder "\*", "F" {
            if (InStr(A_LoopFileAttrib, "L") || !RegExMatch(A_LoopFileExt, "i)^(png|jpe?g|bmp)$"))
                continue
            key := A_LoopFileName "|" FileStamp(A_LoopFileFullPath) "|" FileStamp(A_LoopFileFullPath ".json")
            signature ^= DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", key, "UInt", StrLen(key)*2, "UInt")
        }
        return signature
    }

    ReadScores(model) {
        value := CfgRead(YoloModelStore.File(), YoloModelStore.ScoreSection, model, "")
        if (value != "") {
            try {
                report := JSON.parse(value, , false)
                if this.ValidScores(report)
                    return report
            }
        }
        return ""
    }

    ValidScores(report) {
        if (!(report.targets is Array) || !report.targets.Length || !IsInteger(report.train)
            || report.train < 1 || !IsInteger(report.val) || report.val < 0)
            return false
        seen := Map(), total := 0, scored := 0
        for row in report.targets {
            if (Type(row.name) != "String" || row.name == "" || seen.Has(row.name) || !IsInteger(row.stamp)
                || !IsInteger(row.train) || row.train < 1 || row.train > report.train
                || !IsInteger(row.val) || row.val < 0 || row.val > report.val)
                return false
            seen[row.name] := true
            if (row.HasOwnProp("samples") && !this.ValidSamples(row.samples))
                return false
            if !row.HasOwnProp("ap50")
                continue
            if (row.val < 2)
                return false
            for field in ["ap50", "precision", "recall"]
                if (!IsNumber(row.%field%) || row.%field% < 0 || row.%field% > 1)
                    return false
            total += row.ap50
            scored++
        }
        return scored == seen.Count ? (IsNumber(report.map50) && Abs(report.map50 - total/scored) < 0.00001)
            : !report.HasOwnProp("map50")
    }

    ; 模型包不保留原文件时间。导出只携带是否匹配，导入时为随包素材重新计算。
    TransferScores(report, project, labels, importing) {
        valid := false
        try valid := this.ValidScores(report)
        if (!valid)
            throw Error(GetLang("无效的打包文件格式"))
        folders := Map()
        if (project != "")
            for name in this.Folders(project)
                folders[name] := project "\" name
        for row in report.targets {
            if (Type(row.name) != "String" || !IsInteger(row.train) || !IsInteger(row.val))
                throw Error(GetLang("无效的打包文件格式"))
            name := labels.Get(row.name, row.name)
            if (!folders.Has(name)) {
                row.stamp := -1
                if row.HasOwnProp("samples")
                    row.DeleteProp("samples")
                continue
            }
            if row.HasOwnProp("samples") {
                current := []
                for sample in row.samples {
                    path := folders[name] "\" sample.file
                    if (!FileExist(path) || !FileExist(path ".json"))
                        continue
                    fingerprint := this.SampleStamp(path)
                    if (!importing && sample.stamp != fingerprint)
                        continue
                    sample.stamp := importing ? fingerprint : ""
                    current.Push(sample)
                }
                row.samples := current
            }
            stamp := YoloTraining.Stamp(folders[name])
            row.stamp := importing ? (row.stamp == 1 ? stamp : -1) : Integer(row.stamp == stamp)
        }
    }

    ScoreBadge(id, overall := false) {
        return '<Border Name="ScoreBox' id '" DockPanel.Dock="Right" VerticalAlignment="Center" ToolTipService.ShowDuration="20000"'
            . ' Visibility="Collapsed" Margin="' (overall ? '0,0,10,0' : '0') '" BorderThickness="1" CornerRadius="5" Padding="' (overall ? '8,3' : '3,1') '" MinWidth="' (overall ? 96 : 46) '">'
            . '<TextBlock Name="ScoreText' id '" FontSize="' Max(10, XAMLHost.FontSize()-2) '"'
            . ' FontWeight="SemiBold" HorizontalAlignment="Center"/></Border>'
    }

    LoadScores() {
        model := GetLang("默认模型")
        if (this.Project != this.Root)
            SplitPath(this.Project, &model)
        this.Report := this.ReadScores(model)
        this.Scores := Map(), this.Changed := Map()
        if IsObject(this.Report) {
            labels := YoloModelStore.Labels(model)
            for row in this.Report.targets
                this.Scores[labels.Get(row.name, row.name)] := row
        }
    }

    RefreshScores(reload := true) {
        if (reload)
            this.LoadScores()
        updates := []
        for i, name in this.Types
            this.UpdateScore(updates, i)
        this.ModelScore(updates)
        this.ui.BatchUpdate(updates)
    }

    UpdateScore(updates, i) {
        if (!i || !this.Types.Has(i))
            return
        name := this.Types[i], row := this.Scores.Get(name, "")
        dirty := IsObject(row) ? row.stamp != YoloTraining.Stamp(this.Project "\" name)
            : IsObject(this.Report) && this.HasLabels(name)
        if (dirty)
            this.Changed[name] := true
        else if this.Changed.Has(name)
            this.Changed.Delete(name)
        this.RenderScore(updates, i, row, dirty)
    }

    ModelScore(updates) {
        if !this.HasOwnProp("Report")
            return
        ; 新增目标首次标注和已有目标变化由 Changed 记录，另检查已删除的训练目标。
        remaining := this.Scores.Count
        for name in this.Types
            if this.Scores.Has(name)
                remaining--
        this.RenderScore(updates, "Model", this.Report, this.Changed.Count > 0 || remaining > 0)
    }

    RenderScore(updates, id, row, dirty) {
        updates.Push({ControlName:"ScoreBox" id, PropertyName:"Visibility", Value:IsObject(row) ? "Visible" : "Collapsed"})
        if !IsObject(row)
            return
        overall := id == "Model"
        metric := overall ? "mAP50" : "AP50"
        tip := overall ? GetLang("mAP50 · 各目标 AP50 的平均值") : GetLang("AP50 · 目标框与标注框的交并比达到 50% 时的平均精度")
        value := Yolo._Prop(row, metric, -1)
        colors := ["#F0F2F5", "#CDD3DB", "#566171"]
        if (dirty) {
            text := "↻"
            tip .= "`n" GetLang("素材已变更，待重训")
            colors := ["#FFF4DD", "#EAC076", "#945300"]
        } else if (value < 0) {
            text := "…"
            tip .= "`n" GetLang("样本不足，每个目标至少需要 2 张独立验证图片")
        } else {
            text := Format("{:.1f}%", value * 100)
            colors := value >= 0.9 ? ["#DEF7EA", "#91D6B0", "#12643C"]
                : value >= 0.8 ? ["#EFF6D9", "#C3D68D", "#506910"]
                : value >= 0.6 ? ["#FFF0DA", "#F1BD77", "#954600"]
                : ["#FDE7E7", "#EEAAAA", "#AC2626"]
        }
        if (value >= 0) {
            tip .= "`n" metric "    " Format("{:.1f}%", value * 100)
            if (!overall)
                tip .= "`n" Format(GetLang("精确率 {} · 召回率 {}"), Format("{:.1f}%", row.precision * 100), Format("{:.1f}%", row.recall * 100))
        }
        tip .= "`n" Format(GetLang("训练 {} 张 · 验证 {} 张"), row.train, row.val)
        for prop, v in Map("Background",colors[1], "BorderBrush",colors[2], "ToolTip",tip)
            updates.Push({ControlName:"ScoreBox" id, PropertyName:prop, Value:v})
        updates.Push({ControlName:"ScoreText" id, PropertyName:"Foreground", Value:colors[3]})
        updates.Push({ControlName:"ScoreText" id, PropertyName:"Text", Value:(overall ? "mAP50  " : "") text})
    }

    Reload(preferred := "") {
        this.Types := this.Folders(this.Project)
        this.LoadScores()
        updates := [{ControlName:"Types", PropertyName:"ClearItems", Value:""}]
        selected := 0
        for i, name in this.Types {
            if (name = preferred)
                selected := i-1
            count := this.ScanSamples(this.Project "\" name)
            xml := YoloTraining.Item i '" HorizontalContentAlignment="Stretch"><DockPanel>'
                . this.ScoreBadge(i)
                . '<TextBlock DockPanel.Dock="Right" Name="SampleCount' i '" Text="' count '" Margin="4,0,6,0"'
                . ' VerticalAlignment="Center" FontSize="' Max(10, XAMLHost.FontSize()-2) '" Foreground="{DynamicResource TextSub}"/>'
                . '<TextBlock Text="{}' EscapeXamlXml(name) '" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>'
                . '</DockPanel></ListBoxItem>'
            updates.Push({ControlName:"Types", PropertyName:"AddXamlItem", Value:xml})
        }
        if (this.Types.Length)
            updates.Push({ControlName:"Types", PropertyName:"SelectedIndex", Value:selected})
        this.ui.BatchUpdate(updates)
        this.RefreshScores(false)
        this.SelectType()
    }

    SelectType() {
        idx := this.ui.Query("Types>SelectedIndex")
        this.TypeIndex := IsInteger(idx) && this.Types.Has(idx+1) ? idx+1 : 0
        dir := this.TypeIndex ? this.Project "\" this.Types[this.TypeIndex] : ""
        if (dir != "" && dir == this.Folder)
            return
        this.Folder := dir
        this.Scan()
    }

    ScanSamples(folder, paths := unset) {
        count := 0
        loop files folder "\*", "F" {
            if (InStr(A_LoopFileAttrib, "L") || !RegExMatch(A_LoopFileExt, "i)^(png|jpe?g|bmp)$"))
                continue
            count++
            if IsSet(paths)
                paths.Push(A_LoopFileFullPath)
        }
        return count
    }

    ValidSamples(samples) {
        if !(samples is Array)
            return false
        seen := Map()
        for s in samples {
            if (Type(s.file) != "String" || !RegExMatch(s.file, 'i)^[^\\/:*?"<>|\x00-\x1f]+\.(png|jpe?g|bmp)$')
                || seen.Has(s.file) || Type(s.stamp) != "String" || !IsInteger(s.score) || s.score < 0 || s.score > 100
                || !IsInteger(s.tp) || s.tp < 0 || !IsInteger(s.fn) || s.fn < 0 || s.tp + s.fn < 1
                || !IsNumber(s.iou) || s.iou < 0 || s.iou > 1 || !(s.predictions is Array)
                || s.predictions.Length < s.tp || !IsInteger(s.validation))
                return false
            seen[s.file] := true
            for box in s.predictions {
                if (!(box is Array) || box.Length != 5)
                    return false
                for v in box
                    if (!IsNumber(v) || v < 0 || v > 1000000)
                        return false
                if (box[3] <= box[1] || box[4] <= box[2] || box[5] > 1)
                    return false
            }
        }
        return true
    }

    SampleStamp(path) => FileStamp(path) ":" FileStamp(path ".json")

    ChangeView(*) {
        if (this.Project == "" || this.Editing != "")
            return
        state := this.ui.Query("SampleFilter>SelectedIndex", "SampleOrder>SelectedIndex")
        filter := state["SampleFilter>SelectedIndex"], order := state["SampleOrder>SelectedIndex"]
        if (!IsInteger(filter) || !IsInteger(order) || filter < 0 || order < 0)
            return
        if (filter != this.FilterIndex || order != this.SortIndex) {
            this.FilterIndex := Integer(filter), this.SortIndex := Integer(order)
            this.Scan()
        }
    }

    FilterSamples() {
        byName := Map(), buckets := Map(), visible := []
        this.Samples := Map()
        if (this.TypeIndex && this.Types.Has(this.TypeIndex)) {
            row := this.Scores.Get(this.Types[this.TypeIndex], "")
            for sample in Yolo._Prop(row, "samples", [])
                byName[sample.file] := sample
        }
        for path in this.Files {
            SplitPath(path, &name)
            marked := this.HasBoxes(path)
            s := byName.Get(name, "")
            if (!marked || !IsObject(s) || s.stamp != this.SampleStamp(path))
                s := ""
            scored := IsObject(s)
            switch this.FilterIndex {
                case 1: keep := !marked
                case 2: keep := marked && !scored
                case 3: keep := scored && s.score < 70
                case 4: keep := scored && s.fn > 0
                case 5: keep := scored && s.predictions.Length > s.tp
                default: keep := true
            }
            if !keep
                continue
            this.Samples[path] := {marked:marked, result:s}
            if !this.SortIndex {
                visible.Push(path)
                continue
            }
            ; 0 到 100 的整数分桶，同分沿用原顺序，未评估始终放在最后。
            key := !scored ? 101 : this.SortIndex == 1 ? s.score : 100-s.score
            if !buckets.Has(key)
                buckets[key] := []
            buckets[key].Push(path)
        }
        if this.SortIndex {
            loop 102
                if buckets.Has(A_Index-1)
                    for path in buckets[A_Index-1]
                        visible.Push(path)
        }
        this.Files := visible
    }

    SampleBadge(entry) {
        s := entry.result
        if !IsObject(s)
            return ""
        text := String(s.score)
        bg := s.score >= 95 ? "#EB087447" : s.score >= 85 ? "#EB39802B" : s.score >= 70 ? "#EB936400"
            : s.score >= 50 ? "#EBB44B09" : "#EBBE313D"
        tip := Format(GetLang("素材评分 {} / 100"), text) "  ·  " (s.validation ? GetLang("验证集") : GetLang("训练集"))
        tip .= "`n" Format(GetLang("标注 {} · 正确 {} · 漏检 {} · 误检 {}"), s.tp+s.fn, s.tp, s.fn, s.predictions.Length-s.tp)
        tip .= "`n" Format(GetLang("精确率 {} · 召回率 {}"), s.predictions.Length ? Format("{:.1f}%", 100*s.tp/s.predictions.Length) : "—",
            Format("{:.1f}%", 100*s.tp/(s.tp+s.fn)))
        tip .= "`n" "F1 " Format("{:.1f}%", 200*s.tp/(s.tp+s.fn+s.predictions.Length)) " · "
            . Format(GetLang("平均 IoU {}"), s.tp ? Format("{:.1f}%", 100*s.iou) : "—")
        tip .= "`n" GetLang("评分由 F1（60%）和平均 IoU（40%）组成")
        if (s.fn || s.predictions.Length > s.tp || s.score < 70)
            tip .= "`n" GetLang("建议对照预测框检查漏标、错标和框的位置")
        return '<Border Margin="0,2,0,0" Height="18" CornerRadius="4"'
            . ' Width="22" Padding="1" Background="' bg '" ToolTipService.ShowDuration="20000" ToolTip="'
            . StrReplace(EscapeXamlXml(tip), "`n", "&#10;") '"><Viewbox StretchDirection="DownOnly"><TextBlock Foreground="White"'
            . ' FontWeight="SemiBold" FontSize="11" Text="' text '"/></Viewbox></Border>'
    }

    TogglePredictions(enabled, *) {
        this.ShowPredictions := enabled
        if (this.Editing != "")
            this.Draw()
    }

    RefreshPrediction() {
        this.Prediction := ""
        SplitPath(this.Editing, &fileName, &folder)
        SplitPath(folder, &name)
        for sample in Yolo._Prop(this.Scores.Get(name, ""), "samples", []) {
            if (sample.file == fileName && sample.stamp == this.SampleStamp(this.Editing)) {
                this.Prediction := sample
                break
            }
        }
        this.ui.Update("ShowPredictions", "IsEnabled", IsObject(this.Prediction) ? "True" : "False")
        this.ui.Update("ShowPredictions", "Content", IsObject(this.Prediction) && !this.Prediction.predictions.Length
            ? GetLang("未检出当前目标") : GetLang("显示预测框"))
        this.Draw()
    }

    PredictionXml(unit) {
        xml := ""
        for b in this.Prediction.predictions {
            if (b[3] > this.W || b[4] > this.H)
                continue
            top := b[2] >= 18*unit ? b[2]-18*unit : b[2]
            left := Max(0, Min(b[1], this.W-43*unit))
            xml .= '<Rectangle Canvas.Left="' b[1] '" Canvas.Top="' b[2] '" Width="' (b[3]-b[1]) '" Height="' (b[4]-b[2])
                . '" Stroke="#FF4040" StrokeDashArray="4,2" StrokeThickness="' (2*unit) '"/>'
                . '<TextBlock Canvas.Left="' left '" Canvas.Top="' top '" Background="#D9B51B29" Foreground="White"'
                . ' FontWeight="SemiBold" FontSize="' (12*unit) '" Text=" ' Round(b[5]*100) '% "/>'
        }
        return xml
    }

    Scan() {
        this.Files := []
        updates := [{ControlName:"Gallery", PropertyName:"ClearItems", Value:""}]
        if (this.Folder != "") {
            count := this.ScanSamples(this.Folder, this.Files)
            this.FilterSamples()
            updates.Push({ControlName:"SampleCount" this.TypeIndex, PropertyName:"Text", Value:String(count)})
            this.UpdateScore(updates, this.TypeIndex)
            this.ModelScore(updates)
        }
        summary := this.Folder == "" ? GetLang("请先添加目标")
            : this.FilterIndex && !this.Files.Length ? GetLang("没有符合条件的素材") : GetLang("点击图片进行编辑")
        updates.Push({ControlName:"Summary", PropertyName:"Text", Value:summary})
        ; 预览区刚好铺满或启用筛选时，将添加按钮移到工具栏，避免遮住缩略图。
        toolbarAdd := this.Folder != "" && (this.Files.Length == YoloTraining.GallerySize ** 2 || this.FilterIndex)
        updates.Push({ControlName:"AddAtEnd", PropertyName:"Visibility", Value:toolbarAdd ? "Visible" : "Collapsed"})
        for i, path in this.Files {
            content := '<TextBlock Text="!" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            try content := '<Image Stretch="Uniform" Source="' EscapeXamlXml(RmtPaths.ImageSource(this.Thumbnail(path))) '"/>'
            entry := this.Samples[path]
            marked := entry.marked ? "Visible" : "Collapsed"
            ; 标注和评分上下对齐，窗口缩小时一起缩放，避免分数被裁切。
            content .= '<Viewbox StretchDirection="DownOnly" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="3">'
                . '<StackPanel><Border Name="Marked' i '" Visibility="' marked '" IsHitTestVisible="False" Width="22" Height="22" CornerRadius="5" Background="#CC166534">'
                . '<Path Data="{DynamicResource AnnotationBox}" Fill="White" Stretch="Uniform" Width="15" Height="15"/></Border>'
                . this.SampleBadge(entry) '</StackPanel></Viewbox>'
                . '<Canvas><Border Canvas.Right="3" Canvas.Top="3" Name="RemoveSample' i '" Width="22" Height="22" CornerRadius="11" ToolTip="' EscapeXamlXml(GetLang("删除该样本")) '">'
                . '<Border.Style><Style TargetType="Border"><Setter Property="Background" Value="#B3202020"/>'
                . '<Setter Property="Visibility" Value="Collapsed"/><Style.Triggers>'
                . '<DataTrigger Binding="{Binding IsMouseOver, RelativeSource={RelativeSource AncestorType=ListBoxItem}}" Value="True">'
                . '<Setter Property="Visibility" Value="Visible"/><Setter Property="Tag" Value="nRemove"/></DataTrigger>'
                . '<Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#C42B1C"/></Trigger></Style.Triggers></Style></Border.Style>'
                . '<TextBlock Text="&#xE711;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            content .= '</Canvas>'
            xml := YoloTraining.Item i '" Height="{Binding Tag, RelativeSource={RelativeSource AncestorType=ListBox}}" ToolTip="' EscapeXamlXml(path) '"><Grid>' content '</Grid></ListBoxItem>'
            updates.Push({ControlName:"Gallery", PropertyName:"AddXamlItem", Value:xml})
            if (Mod(i, 48) == 0)
                this.ui.BatchUpdate(updates), updates := []
        }
        if (this.Folder != "" && !toolbarAdd) {
            xml := YoloTraining.Item 'add" Height="{Binding Tag, RelativeSource={RelativeSource AncestorType=ListBox}}" ToolTip="' EscapeXamlXml(GetLang("添加图片")) '"><TextBlock Text="&#xE710;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="32" Foreground="{DynamicResource Accent}" HorizontalAlignment="Center" VerticalAlignment="Center"/></ListBoxItem>'
            updates.Push({ControlName:"Gallery", PropertyName:"AddXamlItem", Value:xml})
        }
        this.ui.BatchUpdate(updates)
    }

    Thumbnail(path) {
        SplitPath(path, &name, &parent)
        dir := this.ThumbRoot SubStr(parent, StrLen(this.Root)+1)
        thumb := dir "\" name "." FileGetTime(path) "." FileGetSize(path) ".png"
        if FileExist(thumb)
            return thumb
        DirCreate(dir)
        src := Gdip_CreateBitmapFromFile(path)
        if (!src)
            throw Error(GetLang("读取检测图片失败。"))
        dst := g := 0
        try {
            Gdip_GetImageDimensions(src, &w, &h)
            scale := Min(1, 320/w, 240/h)
            w := Max(1, Round(w*scale)), h := Max(1, Round(h*scale))
            dst := Gdip_CreateBitmap(w, h)
            g := Gdip_GraphicsFromImage(dst)
            Gdip_SetInterpolationMode(g, 7)
            if (Gdip_DrawImage(g, src, 0, 0, w, h) || Gdip_SaveBitmapToFile(dst, thumb))
                throw Error(GetLang("图片处理失败"))
            return thumb
        } finally {
            if (g)
                Gdip_DeleteGraphics(g)
            if (dst)
                Gdip_DisposeImage(dst)
            Gdip_DisposeImage(src)
        }
    }

    RenameError(dir, old, value) {
        return Trim(value) = old ? "" : this.NameError(dir, value)
    }

    NameError(dir, value) {
        name := Trim(value)
        if (name == "")
            return GetLang("名称不能为空")
        if (RegExMatch(name, 'i)[<>:"/\\|?*\x00-\x1f]|[.]$|^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)'))
            return Format(GetLang("无效文件名：{}"), name)
        if ((dir = this.Root && name = ".models") || (dir = this.ModelRoot && name = GetLang("默认模型")))
            return GetLang("目标已存在")
        if (dir = this.ModelRoot) {
            try YoloModelTransfer().CheckModelName(name)
            catch as err
                return err.Message
        }
        return FileExist(dir "\" name) ? GetLang("目标已存在") : ""
    }

    ; 复用图库的文件命名和标注格式。先验证整批，避免错误框留下部分样本。
    static PrepareSamples(model, target, samples) {
        if (IsObject(this.Job) || YoloModelTransfer.Busy || (IsObject(this.Current) && this.Current.Editing != ""))
            throw Error("请先结束训练、导入导出或当前图片编辑。")
        transfer := YoloModelTransfer()
        transfer.CheckModelName(model)
        transfer.CheckName(target)
        if (model = GetLang("默认模型") || !(samples is Array) || !samples.Length || samples.Length > 12)
            throw Error("请指定自定义模型和1~12张训练图片。")
        view := YoloTraining()
        project := view.ModelRoot "\" model
        folder := project "\" target
        for dir in [view.Root, view.ModelRoot, project, folder] {
            if (FileExist(dir) && (!DirExist(dir) || (RmtFileTools.Attr(dir) & 0x400)))
                throw Error("训练目录不可用：" dir)
        }
        batch := [], count := 0
        for sample in samples {
            path := sample["path"]
            if (!RmtPaths.IsDrivePath(path) || !RegExMatch(path, "i)\.(png|jpe?g|bmp)$") || !FileExist(path))
                throw Error("请提供本地 PNG、JPEG 或 BMP 图片：" path)
            bitmap := Gdip_CreateBitmapFromFile(path)
            if (!bitmap)
                throw Error(GetLang("读取检测图片失败。"))
            try Gdip_GetImageDimensions(bitmap, &w, &h)
            finally Gdip_DisposeImage(bitmap)
            boxes := [], input := sample.Get("boxes", [])
            if !(input is Array)
                throw Error(GetLang("标注文件无效"))
            for box in input {
                if (!(box is Array) || box.Length != 4)
                    throw Error(GetLang("标注文件无效"))
                pixels := []
                for i, v in box {
                    if (!IsNumber(v) || v < 0 || v > 1000)
                        throw Error(GetLang("标注文件无效"))
                    pixels.Push(Round(v * (Mod(i, 2) ? w : h) / 1000))
                }
                if (pixels[1] >= pixels[3] || pixels[2] >= pixels[4])
                    throw Error(GetLang("标注文件无效"))
                boxes.Push(pixels)
                count++
            }
            batch.Push({path:path, boxes:boxes})
        }
        DirCreate(folder)
        created := []
        try {
            for entry in batch {
                dest := this.CopySample(entry.path, folder)
                created.Push(dest)
                if (entry.boxes.Length) {
                    FileAppend(JSON.stringify(entry.boxes, 0), dest ".json", "UTF-8-RAW")
                    created.Push(dest ".json")
                }
            }
        } catch as err {
            for path in created
                try FileDelete(path)
            throw err
        }
        this.Open(0, model)
        if IsObject(this.Current) {
            if (this.Current.Project != project)
                this.Current.ReloadModels(model)
            if (this.Current.Folder = folder)
                this.Current.Scan()
            else
                this.Current.Reload(target)
        }
        return Map("model", model, "target", target, "folder", folder, "images", batch.Length,
            "boxes", count, "training_started", JSON.false, "review_window", IsObject(this.Current) ? JSON.true : JSON.false)
    }

    static CopySample(source, folder) {
        SplitPath(source, &name,, &ext, &base)
        dest := folder "\" name
        while (FileExist(dest) || FileExist(dest ".json"))
            dest := folder "\" base "_" A_Index "." ext
        FileCopy(source, dest, false)
        return dest
    }

    ImportFiles(paths) {
        failed := 0
        for source in paths {
            SplitPath(source,,, &ext)
            try {
                if (!RegExMatch(ext, "i)^(png|jpe?g|bmp)$") || !GdipCheckImage(source))
                    throw Error()
                YoloTraining.CopySample(source, this.Folder)
            } catch {
                failed++
            }
        }
        this.Scan()
        return failed

        GdipCheckImage(path) {
            bitmap := Gdip_CreateBitmapFromFile(path)
            if (!bitmap)
                return false
            Gdip_DisposeImage(bitmap)
            return true
        }
    }

    GalleryClick(state, *) {
        idx := state.Get("HitTag", "")
        ; HitTag 是外层图片序号，HitInfo 首段是命中的 n 前缀子元素。
        if (InStr(state.Get("HitInfo", ""), "nRemove|") == 1) {
            if (IsInteger(idx) && this.Files.Has(Integer(idx)))
                this.Act("RemoveFile", this.Files[Integer(idx)])
            return
        }
        this.Act("Pick", idx)
    }

    CheckRename(path) {
        if (IsObject(YoloTraining.Job) || YoloModelTransfer.Busy || this.Editing != "")
            throw Error(GetLang("请先结束训练、模型传输或图片编辑，再重命名目标。"))
        if (RmtPaths.Parent(path) != this.Project || !DirExist(path))
            throw Error(GetLang("文件夹不存在:") path)
        FolderPackager._RejectReparsePoint(path)
    }

    Context(isType, state, *) {
        idx := state.Get("HitTag", "")
        if (!IsInteger(idx) || !(isType ? this.Types : this.Files).Has(Integer(idx)))
            return
        path := isType ? this.Project "\" this.Types[Integer(idx)] : this.Files[Integer(idx)]
        popup := Menu()
        if (isType)
            popup.Add(GetLang("重命名"), ObjBindMethod(this, "Act", "RenameType", path))
        popup.Add(GetLang(isType ? "删除" : "删除该样本"), ObjBindMethod(this, "Act", isType ? "RemoveType" : "RemoveFile", path))
        popup.Show()
    }

    Act(action, value, *) {
        owner := this.ui.wpfHwnd
        title := GetLang("模型训练")
        try {
            switch action {
                case "AddModel", "AddType":
                    model := action == "AddModel"
                    dir := model ? this.ModelRoot : this.Project
                    input := RmtDialog.Input(GetLang(model ? "模型名称" : "目标名称"), model ? GetLang("创建模型") : title, "", owner, ObjBindMethod(this, "NameError", dir))
                    if (input.Result != "OK")
                        return
                    name := Trim(input.Value)
                    DirCreate(dir "\" name)
                    if (model)
                        this.ReloadModels(name)
                    else
                        this.Reload(name)
                case "RenameType":
                    this.CheckRename(value)
                    SplitPath(value, &old, &dir)
                    input := RmtDialog.Input(GetLang("目标名称"), GetLang("重命名"), old, owner,
                        ObjBindMethod(this, "RenameError", dir, old))
                    if (input.Result != "OK" || Trim(input.Value) == old)
                        return
                    name := Trim(input.Value)
                    this.CheckRename(value)
                    problem := this.RenameError(dir, old, name)
                    if (problem != "")
                        throw Error(problem)
                    model := GetLang("默认模型")
                    if (dir != this.Root)
                        SplitPath(dir, &model)
                    YoloTargetRename(model, old, name).Apply(value, dir "\" name)
                    this.Reload(name)
                case "OpenDir":
                    Run(this.Folder != "" ? this.Folder : this.Project)
                case "Pick":
                    if (value == "add") {
                        folder := this.Folder
                        paths := FileSelect("M3",, GetLang("选择样本图片"), GetLang("图片文件 (*.png;*.jpg;*.jpeg;*.bmp)"))
                        if (folder == this.Folder && IsObject(paths) && paths.Length)
                            this.Act("Import", paths)
                    } else if (IsInteger(value) && this.Files.Has(Integer(value)))
                        this.Edit(this.Files[Integer(value)], Integer(value))
                case "Import":
                    if (this.Folder == "")
                        return RmtDialog.Info(GetLang("请先添加目标"), title, owner)
                    if (this.ImportFiles(value))
                        RmtDialog.Info(GetLang("部分图片导入失败。"), title, owner)
                case "RemoveFile", "RemoveType":
                    if (!RmtDialog.Confirm(Format(GetLang("确认将“{}”移到回收站？"), value), title, owner))
                        return
                    FileRecycle(value)
                    if (action == "RemoveType")
                        this.Reload()
                    else {
                        if FileExist(value ".json")
                            FileRecycle(value ".json")
                        this.Scan()
                    }
                case "RemoveBox":
                    if (this.Active) {
                        this.Boxes.RemoveAt(this.Active)
                        this.Active := Min(this.Active, this.Boxes.Length)
                        this.Draw()
                    }
                case "Save", "Cancel":
                    if (action == "Save")
                        this.SaveBoxes()
                    this.Editing := "", this.Drag := ""
                    this.ui.Update("Editor", "Visibility", "Collapsed")
                    this.ui.Update("Photo", "Source", "")
                    this.ui.Update("TrainFooter", "Visibility", "Visible")
                    this.ui.Update("Browser", "Visibility", "Visible")
                    this.Scan()
            }
        } catch as err {
            RmtDialog.Info(err.Message, title, owner)
        }
    }

    ; 每张图片属于当前目标。矩形以原图像素存储为 [左, 上, 右, 下]。
    Edit(path, index := 1) {
        bitmap := Gdip_CreateBitmapFromFile(path)
        if (!bitmap)
            throw Error(GetLang("读取检测图片失败。"))
        try Gdip_GetImageDimensions(bitmap, &w, &h)
        finally Gdip_DisposeImage(bitmap)
        boxes := []
        if FileExist(path ".json") {
            boxes := JSON.parse(FileRead(path ".json", "UTF-8"))
            if !(boxes is Array)
                throw Error(GetLang("标注文件无效"))
            for b in boxes {
                if (!(b is Array) || b.Length != 4 || !IsNumber(b[1]) || !IsNumber(b[2]) || !IsNumber(b[3]) || !IsNumber(b[4])
                    || b[1] < 0 || b[2] < 0 || b[3] > w || b[4] > h || b[1] >= b[3] || b[2] >= b[4])
                    throw Error(GetLang("标注文件无效"))
            }
        }
        this.W := w, this.H := h, this.Boxes := boxes, this.Active := boxes.Length
        this.EditIndex := index, this.Editing := path, this.Drag := ""
        this.ui.Update("TrainFooter", "Visibility", "Collapsed")
        this.ui.Update("Browser", "Visibility", "Collapsed")
        this.ui.Update("Editor", "Visibility", "Visible")
        this.ui.Update("Photo", "Source", RmtPaths.ImageSource(path))
        this.ui.Update("Viewport", "FitImage", "")
        this.RefreshPrediction()
    }

    SaveBoxes() {
        path := this.Editing ".json"
        if (!this.Boxes.Length) {
            if FileExist(path)
                FileRecycle(path)
            return
        }
        saved := JSON.stringify(this.Boxes, 0)
        if (FileExist(path) && FileRead(path, "UTF-8") == saved)
            return
        tmp := path "." A_TickCount ".tmp"
        while FileExist(tmp)
            tmp := path "." A_TickCount "." A_Index ".tmp"
        try {
            FileAppend(saved, tmp, "UTF-8-RAW")
            FileMove(tmp, path, true)
        } finally {
            if FileExist(tmp)
                FileDelete(tmp)
        }
    }

    ZoomChanged(state, *) {
        zoom := state.Get("ImageViewChanged", "")
        if (IsNumber(zoom) && zoom > 0 && this.Editing != "") {
            this.Zoom := Number(zoom)
            this.Draw()
        }
    }

    Hit(x, y) {
        ; 优先命中边与角，再命中框内，允许从大框中选中小框。
        inside := 0
        loop this.Boxes.Length {
            i := this.Boxes.Length + 1 - A_Index
            b := this.Boxes[i]
            dx := Min(7 / this.Zoom, (b[3]-b[1])/3)
            dy := Min(7 / this.Zoom, (b[4]-b[2])/3)
            if (x < b[1]-dx || x > b[3]+dx || y < b[2]-dy || y > b[4]+dy)
                continue
            side := Abs(x-b[1]) <= dx ? 1 : Abs(x-b[3]) <= dx ? 3 : 0
            edge := Abs(y-b[2]) <= dy ? 2 : Abs(y-b[4]) <= dy ? 4 : 0
            if (side || edge)
                return {Index:i, X:side, Y:edge}
            if (!inside)
                inside := i
        }
        return {Index:inside, X:0, Y:0}
    }

    Pointer(phase, state, *) {
        if (this.Editing == "" || (phase != "down" && !IsObject(this.Drag)))
            return
        p := StrSplit(state.Get("Surface", ""), ",")
        if (p.Length != 2 || !IsNumber(p[1]) || !IsNumber(p[2]))
            return
        x := Max(0, Min(this.W, Round(p[1]))), y := Max(0, Min(this.H, Round(p[2])))
        if (phase == "down") {
            hit := GetKeyState("Shift") ? {Index:0, X:0, Y:0} : this.Hit(x, y)
            this.Active := hit.Index
            this.Drag := {StartX:x, StartY:y, Hit:hit, Original:hit.Index ? this.Boxes[hit.Index].Clone() : []}
        } else {
            d := this.Drag, hit := d.Hit
            if (phase == "up")
                this.Drag := ""
            if (!hit.Index) {
                if (x == d.StartX || y == d.StartY) {
                    if (this.Active) {
                        this.Boxes.Pop()
                        this.Active := 0
                        this.Draw()
                    }
                    return
                }
                b := [Min(x,d.StartX), Min(y,d.StartY), Max(x,d.StartX), Max(y,d.StartY)]
                if (!this.Active)
                    this.Boxes.Push(b), this.Active := this.Boxes.Length
            } else {
                b := d.Original.Clone()
                if (!hit.X && !hit.Y) {
                    dx := Max(-b[1], Min(this.W-b[3], x-d.StartX))
                    dy := Max(-b[2], Min(this.H-b[4], y-d.StartY))
                    b := [b[1]+dx, b[2]+dy, b[3]+dx, b[4]+dy]
                } else {
                    if (hit.X) {
                        left := b[hit.X]+x-d.StartX
                        b[hit.X] := hit.X == 1 ? Max(0, Min(left,b[3]-1)) : Min(this.W, Max(left,b[1]+1))
                    }
                    if (hit.Y) {
                        top := b[hit.Y]+y-d.StartY
                        b[hit.Y] := hit.Y == 2 ? Max(0, Min(top,b[4]-1)) : Min(this.H, Max(top,b[2]+1))
                    }
                }
            }
            this.Boxes[this.Active] := b
        }
        this.Draw()
    }

    Draw() {
        SplitPath(this.Editing, &name, &dir)
        SplitPath(dir, &label)
        caption := label "   /   " name "     ·     " this.Boxes.Length "     ·     " Round(this.Zoom*100) "%"
        updates := [{ControlName:"Caption", PropertyName:"Text", Value:caption},
            {ControlName:"RemoveBox", PropertyName:"IsEnabled", Value:this.Active ? "True" : "False"},
            {ControlName:"Overlay", PropertyName:"ClearItems", Value:""}]
        xml := "", unit := 1 / this.Zoom
        for i, b in this.Boxes {
            color := this.ShowPredictions && IsObject(this.Prediction) ? "#27D981" : (i == this.Active ? "#FFBF47" : "#36D8EC")
            xml .= '<Rectangle Canvas.Left="' b[1] '" Canvas.Top="' b[2] '" Width="{Binding Source=' (b[3]-b[1]) '}" Height="{Binding Source=' (b[4]-b[2]) '}" Stroke="' color '" StrokeThickness="' (2*unit) '" Fill="#1426B9EF"/>'
            if (i != this.Active)
                continue
            for x in [b[1], (b[1]+b[3])/2, b[3]] {
                for y in [b[2], (b[2]+b[4])/2, b[4]] {
                    if (x != b[1] && x != b[3] && y != b[2] && y != b[4])
                        continue
                    xml .= '<Rectangle Canvas.Left="' (x-3*unit) '" Canvas.Top="' (y-3*unit) '" Width="{Binding Source=' (6*unit) '}" Height="{Binding Source=' (6*unit) '}" Fill="White" Stroke="' color '" StrokeThickness="' unit '"/>'
                }
            }
        }
        if (this.ShowPredictions && IsObject(this.Prediction))
            xml .= this.PredictionXml(unit)
        if (xml != "")
            updates.Push({ControlName:"Overlay", PropertyName:"AddXamlItem", Value:'<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" IsHitTestVisible="False">' xml '</Canvas>'})
        this.ui.BatchUpdate(updates)
    }
}

; 训练目录是目标名的来源。先准备所有指令改动，再移动目录并逐文件原子写入。
class YoloTargetRename {
    __New(model, old, name) {
        this.Model := model
        this.Old := old
        this.Name := name
        this.Labels := YoloModelStore.Labels(model)
        this.Changes := []
    }

    CheckLabels() {
        this.Id := -1
        path := YoloModelStore.ResolvePath(this.Model)
        if (path == "")
            return
        if (Yolo.ProbeTask(path, &names) == "" || !IsSet(names) || !(names is Array))
            throw Error(GetLang("读取模型信息失败。"))
        ; 删除训练目录不会删除权重中的类别，必须按当前显示名校验冲突。
        for i, label in YoloModelStore.DisplayNames(names, this.Labels) {
            if (StrCompare(label, this.Old, false) == 0) {
                this.Id := i-1
                this.Original := String(names[i])
            } else if (StrCompare(label, this.Name, false) == 0)
                throw Error(GetLang("目标已存在"))
        }
    }

    Replace(text) {
        if (text == "")
            return text
        result := "", changed := false
        for i, part in StrSplit(text, [",", "，"]) {
            token := Trim(part)
            ; 新的数字名称不能抢占旧指令按序号选中的其他目标。
            if (IsNumber(token) && token == this.Name && token !== this.Old) {
                part := "@id:" token
                changed := true
            } else if (!RegExMatch(this.Old, "[,，{}]") && (token == "@name:" this.Old
                || (!RegExMatch(token, "^@(id|name):") && token = this.Old && (!IsNumber(token) || this.Id >= 0)))) {
                if (this.Id < 0 && RegExMatch(this.Name, "[,，{}]"))
                    throw Error(GetLang("读取模型信息失败。"))
                part := Yolo.ClassToken(this.Name, this.Id)
                changed := true
            }
            result .= (i == 1 ? "" : ",") part
        }
        return changed ? result : text
    }

    PrepareCommands(file) {
        root := Cfg_Load(file, true)
        if (!root.Has(SettingSection))
            return
        section := root[SettingSection].Clone(), changed := false
        for serial, value in root[SettingSection] {
            if (!InStr(value, '"Classes"'))
                continue
            data := JSON.parse(value, true)
            if (!(data is Map) || !data.Has("Classes") || YoloModelStore.EffectiveName(data) != this.Model)
                continue
            classes := this.Replace(data["Classes"])
            if (classes == data["Classes"])
                continue
            data["Classes"] := classes
            section[serial] := JSON.stringify(data, 0)
            changed := true
        }
        if (changed)
            this.Stage(file, root, SettingSection, section)
    }

    Stage(file, root, key, section) {
        updated := root.Clone()
        updated[key] := section
        this.Changes.Push({File:file, Before:root, After:updated})
    }

    PrepareLabels() {
        if (this.Id < 0)
            return
        ; 连续改名始终从权重原名直接映射到最新名，改回原名时清理映射。
        labels := this.Labels.Clone()
        if (this.Original == this.Name)
            labels.Delete(this.Original)
        else
            labels[this.Original] := this.Name
        file := YoloModelStore.File(), root := Cfg_Load(file, true)
        key := YoloModelStore.LabelSection
        section := root.Get(key, Map()).Clone()
        if (labels.Count)
            section[this.Model] := JSON.stringify(labels, 0)
        else if (section.Has(this.Model))
            section.Delete(this.Model)
        this.Stage(file, root, key, section)
    }

    Apply(source, dest) {
        this.CheckLabels()
        previous := A_IsCritical
        Critical("On")
        try {
            files := RmtPaths.PathMap()
            files[MySoftData.DataFileMap["YOLO"]] := true
            loop files RmtPaths.App("Setting\*"), "D" {
                if (InStr(A_LoopFileAttrib, "L"))
                    continue
                file := A_LoopFileFullPath "\YoloFile.toml"
                if (FileExist(file) && !InStr(FileGetAttrib(file), "L"))
                    files[file] := true
            }
            for file in files
                this.PrepareCommands(file)
            this.PrepareLabels()
            monitor := YoloMonitor.Settings
            syncMonitor := IsObject(monitor) && YoloModelStore.EffectiveName(monitor) = this.Model
            if (syncMonitor)
                selected := this.Replace(monitor.Classes)
            editors := Map()
            for editor in YoloGui.OpenEditors
                if (editor._modelName = this.Model)
                    editors[editor] := this.Replace(editor._TargetValue())

            if (!DllCall("MoveFileW", "Str", source, "Str", dest))
                throw OSError()
            written := 0
            try {
                for change in this.Changes {
                    Cfg_WriteRoot(change.After, change.File)
                    written++
                }
            } catch as err {
                if (!DllCall("MoveFileW", "Str", dest, "Str", source))
                    throw OSError()
                loop written {
                    change := this.Changes[written-A_Index+1]
                    Cfg_WriteRoot(change.Before, change.File)
                }
                throw err
            }
            for serial, data in MySoftData.DataCacheMap.Clone()
                if (InStr(serial, "YOLO") == 1)
                    MySoftData.DataCacheMap.Delete(serial)
            if (syncMonitor)
                monitor.Classes := selected
            if (written)
                HotReloadPublish(0, 0, false)
        } finally Critical(previous)
        for editor, text in editors
            try editor._RefreshTargets(text)
    }
}
