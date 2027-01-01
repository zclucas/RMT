#Requires AutoHotkey v2.0

; =====================================================================
; YOLO 指令编辑器。
;
; 独立实现，不继承任何窗口类：开窗、模态、关闭这些窗口生命周期在本类里各写一份，
; 只与其它指令编辑器共用 CmdEditorForm 的行 / 控件工厂。
;
; 任务由模型决定，参数与输出也跟着任务走：所有行先建好，再按任务把用不上的行
; 收起来（Visibility），而不是给每个任务各写一套编辑器。这样保存时是一次
; 全字段读取，更换模型后仍保留已填参数。
; =====================================================================

class YoloGui {
    CmdKey := "YOLO"
    _pickAction := ""      ; 框选进行中的回调，用于 Esc 取消
    _task := ""            ; 当前模型的任务码
    _rows := Map()         ; 字段名 → 行控件（用于按任务显隐）
    _singleTarget := false
    _source := "屏幕"
    WindowBindingContext := ""
    Live := false
    MacroGui := ""
    static SortOrders := ["上下左右", "上下右左", "下上左右", "下上右左"]
    _targetNames := []
    _targetLabels := []
    _selectedTargets := Map()
    _oldTargets := ""
    _modelName := ""
    _targetRows := 0
    static Coords := ["StartPosX", "StartPosY", "EndPosX", "EndPosY"]
    _preview := ""
    _mouseTimer := ""
    _previewOn := false
    static SourceLabels := Map("屏幕", "屏幕目标", "窗口", "窗口目标", "图片文件", "图片")

    _SourceValue(text) {
        label := this._EnumValue(text, this._sources)
        if (this.Live)
            return label
        for key, name in YoloGui.SourceLabels
            if (label == name)
                return key
        return "屏幕"
    }

    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.SerialStr := ""
        this.Data := ""
        this._title := ""
        ; 编辑器在宏编辑器和节点编辑器里各有一个实例，这几个容器必须一人一份。
        this._rows := Map()
        this._task := ""
        this._singleTarget := false
        this._pickAction := ""
    }

    ; 打开编辑器。Init 里的多次控件更新先攒着，一次性批投递，避免几十次 IPC。
    ShowGui(cmd) {
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._targetRows := 0
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._batching := true
        try this.Init(cmd)
        finally {
            this._flushBatch()
        }
        if (!XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else if (IsObject(this.ui))
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        if (IsObject(this.ui) && this._batch.Length > 0) {
            this.ui.BatchUpdate(this._batch)
            this._batch := []
        }
    }

    ; 任务 → 需要显示的行。模型读不出来时用 Fallback，保证还能填常用的几项。
    static Layout := Map(
        "detect", ["ConfLevel", "Iou", "CountVar"],
        "segment", ["ConfLevel", "Iou", "MinMaskRatio", "CountVar"],
        "pose", ["ConfLevel", "Iou", "KeypointConf", "AnchorKpt", "CountVar"],
        "obb", ["ConfLevel", "Iou", "CountVar"],
        "classify", ["ConfLevel", "TopK", "ClassVar", "ConfVar"],
        "semantic", ["MinRatio", "ClassVar", "RatioVar"],
        "depth", ["SamplePoint", "DepthVar"])

    static Fallback := ["ConfLevel", "Iou", "CountVar",
        "ClassVar", "ConfVar", "RatioVar", "DepthVar", "TopK", "MinRatio", "SamplePoint"]


    _BuildAndShow() {
        this._closed := false
        this._rows := Map()
        title := this.Live ? GetLang("YOLO监视器") : this.ParentTile GetLang(this.CmdKey)
        this._title := title
        height := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(height, "*")
        chrome := XAMLHost.AddCmdTitleBar(main, title, height)
        chrome.BodyScroll.HorizontalScrollBarVisibility("Disabled")
        if (!this.Live) {
            chrome.Title.Parent().Add("TextBlock").Margin("18,0,0,0").VerticalAlignment("Center")
                .Foreground("{DynamicResource TitleBarForeground}").Add("Run").Name("ImageSearchTime")
                .FontWeight("Normal").FontSize("{Binding FontSize, ElementName=CmdEditorTitle}")
        }
        body := chrome.Body.Add("StackPanel").Margin("16,8,16,12").Grid_IsSharedSizeScope("True")
        this._BuildFields(body)
        if (this.Live) {
            this._BuildMonitor(body)
            buttons := body.Add("StackPanel").HorizontalAlignment("Center").Margin("0,8,0,0")
            AddCmdOkBtn(buttons, "BtnOk", "", GetLang("执行"))
        } else {
            this._BuildExecution(body)
            this._BuildResultFields(body)
            CmdEditorForm.Footer(body)
        }

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", height)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 768, this.OwnerHwnd, Map("MinWidth", 640))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, "%resources%", "")
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        if (!this.Live)
            this.ui.OnEvent("BtnImage", "Click", (*) => SetTimer(ObjBindMethod(this, "_BrowseImage"), -1))
        this.ui.OnEvent("BtnWinEdit", "Click", XamlWin.BindCurrent(this, "_EditWindow"))
        this.ui.OnEvent("ModelName", "SelectionChanged", XamlWin.BindCurrent(this, "_ModelChanged"))
        this.ui.OnEvent("Source", "SelectionChanged", XamlWin.BindCurrent(this, "OnSourceChanged"))
        if (!this.Live) {
            this.ui.OnEvent("MatchMode", "SelectionChanged", XamlWin.BindCurrent(this, "_UpdateMatch"))
            this.ui.OnEvent("MouseActionTypeCon", "SelectionChanged", XamlWin.BindCurrent(this, "_UpdateMouse"))
            this.ui.OnEvent("BtnEditFoundMacro", "Click", (*) => this._EditBranch("TrueMacroCon"))
            this.ui.OnEvent("BtnEditUnFoundMacro", "Click", (*) => this._EditBranch("FalseMacroCon"))
        }
        this.ui.OnEvent("YoloAll", "Click", XamlWin.BindCurrent(this, "_SelectAll"))
        this.ui.OnEvent("BtnPreviewArea", "Click", XamlWin.BindCurrent(this, "_TogglePreview"))
        for field in YoloGui.Coords
            this.ui.OnEvent(field, "LostFocus", XamlWin.BindCurrent(this, "_RefreshPreview"))
        play := this.Live ? "" : (*) => this._RunPreview()
        BindCmdEditorChrome(this.ui, this.Live ? 20002 : 10037, "#指令手册/" this.CmdKey, play, "!l", "", (*) => this._Pick(this.ui))
        this.ui.BatchUpdate(CmdEditorF1Updates("area"))
    }

    _Row(body, label, name, labelAlignment := "Center", labelGroup := "CommandLabel", labelTip := "") {
        row := CmdEditorForm.Row(body, label, name "Row", labelGroup, labelAlignment, name "Label", labelTip)
        return CmdEditorForm.StretchRow(row).Margin("0,2")
    }

    _ThresholdSlider(body, label, name, minimum, tip) {
        row := this._Row(body, label, name)
        this._rows[name] := row
        field := row.Add("Grid").Grid_Column(1).MinHeight(28).Cols("*", 46, "Auto")
        field.Add("Slider").Name(name).Minimum(minimum).Maximum(100)
            .TickFrequency(1).SmallChange(1).LargeChange(10)
            .IsSnapToTickEnabled("True").IsMoveToPointEnabled("True").VerticalAlignment("Center")
        field.Add("TextBlock").Name(name "Value").Grid_Column(1).VerticalAlignment("Center").HorizontalAlignment("Right")
            .SetMarkup("Text", "{Binding ElementName=" name ", Path=Value, StringFormat='{}{0:F0}%'}")
        field.Add("Grid", CmdEditorForm.HelpXaml(name "Help", GetLang(label), tip)).Grid_Column(2)
    }

    _Field(body, label, name) {
        row := CmdEditorForm.StretchRow(this._Row(body, label, name))
        return CmdEditorForm.TextBox(row, name).Grid_Column(1)
    }

    _Columns(body, &left, &right) {
        grid := body.Add("Grid")
        grid.Cols("*", CmdEditorForm.ColumnGap, "*")
        left := grid.Add("StackPanel")
        right := grid.Add("StackPanel").Grid_Column(2)
    }

    ; 参数行：建好并登记，之后按任务决定显隐。
    _Param(body, label, name, tip := "") {
        row := this._Row(body, label, name, "Center", "CommandLabel", tip)
        CmdEditorForm.TextBox(row, name).Grid_Column(1)
        this._rows[name] := row
        return row
    }

    ; perTask 为真时登记到 _rows，由任务布局控制显隐；结果/错误变量与任务无关，始终显示。
    _Variable(body, label, name, perTask := true) {
        row := this._Row(body, label, name, "Center", "CommandLabel")
        CmdEditorForm.Combo(row, name, true).Grid_Column(1)
        if (perTask)
            this._rows[name] := row
        return row
    }

    _Section(body, title) {
        body.Add("Border").Height(1).Background("{DynamicResource ControlBorder}").Margin("0,6,0,4")
        body.Add("TextBlock").Text(title).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").Margin("0,0,0,4")
    }

    _BuildArea(body) {
        grid := body.Add("Grid").Name("RegionRow")
        grid.Rows(32, 32)
        grid.Cols(CmdEditorForm.LabelWidth(), "*", 8, "*")
        preview := grid.Add("Button").Name("BtnPreviewArea").Grid_RowSpan(2).Tag("0")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").Width("Auto").Margin("-7,0,4,0")
            .HorizontalContentAlignment("Left").VerticalContentAlignment("Stretch").Focusable("False")
            .Cursor("Hand").ToolTip(GetLang("搜索范围"))
        preview.InjectResources(ScreenAreaPreview.ButtonStyle(true))
        labels := preview.Add("Grid").IsHitTestVisible("False")
        labels.Rows("*", "*")
        CmdEditorForm.Label(labels, "起始坐标").VerticalAlignment("Center")
        CmdEditorForm.Label(labels, "终止坐标").Grid_Row(1).VerticalAlignment("Center")
        for i, field in YoloGui.Coords {
            input := this.Live ? CmdEditorForm.TextBox(grid, field).Tag("Int|NoIME") : CmdEditorForm.Combo(grid, field, true)
            input.Grid_Row(i <= 2 ? 0 : 1).Grid_Column(Mod(i, 2) ? 1 : 3)
                .HorizontalAlignment("Stretch").ToolTip(GetLang("留空检测整个屏幕或窗口客户区，窗口坐标相对客户区。"))
        }
    }

    _BuildMonitor(body) {
        this._Section(body, GetLang("监视设置"))
        this._Columns(body, &left, &right)
        row := this._Row(left, "刷新间隔", "RefreshInterval").Add("Grid").Grid_Column(1)
        row.Cols(90, 6, "*")
        CmdEditorForm.TextBox(row, "RefreshInterval").TextAlignment("Center").Tag("NumOnly|NoIME|MaxLen:5")
        row.Add("TextBlock").Grid_Column(2).Text("ms").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        CmdEditorForm.Combo(this._Row(right, "监视日志", "MonitorLog"), "MonitorLog").Grid_Column(1)
        CmdEditorForm.Combo(this._Row(left, "YOLO目标标记", "TargetMarker"), "TargetMarker").Grid_Column(1)
    }

    _BuildFields(body) {
        if (!this.Live) {
            for label in ["屏幕坐标", "窗口坐标"] {
                name := label == "屏幕坐标" ? "ScreenPos" : "ClientPos"
                this._Row(body, label, name).Add("TextBlock").Grid_Column(1).Name(name)
                    .VerticalAlignment("Center").Height(24).LineHeight(24).Foreground("{DynamicResource TextMain}")
            }
        }
        this._Columns(body, &left, &right)
        sourceGrid := this._Row(left, "搜索类型", "Source").Add("Grid").Grid_Column(1)
        sourceGrid.Cols("*", 8, "*")
        CmdEditorForm.Combo(sourceGrid, "Source")
        CmdEditorForm.Combo(sourceGrid, "MatchMode").Grid_Column(2)
        if (!this.Live) {
            this._Field(right, "备注", "Remark")
            this._Columns(body, &left, &right)
            this._CountRow(left)
        }
        win := this._Row(right, "目标窗口", "WinInfo").Add("Grid").Grid_Column(1)
        win.Cols("*", 6, "Auto")
        if (this.Live)
            CmdEditorForm.Combo(win, "WinInfo", true)
        else
            CmdEditorForm.WindowBindingCombo(win, "WinInfo")
        CmdEditorForm.IconButton(win, "BtnWinEdit", 0xE70F, "编辑目标窗口").Grid_Column(2).Height(28)
        this._Section(body, GetLang("目标条件"))
        this._Columns(body, &left, &right)
        this._TaskRow(left)
        this._BuildTargets(right)
        this._Columns(body, &left, &right)
        this._BuildArea(left)
        if (!this.Live)
            this._PickerField(left, "图片路径", "ImagePath", "图片文件在后台检测，结果为图片坐标，不执行屏幕点击。")
        this._ThresholdSlider(right, "相似度(%)", "ConfLevel", 1,
            GetLang("只保留模型评分达到此值的目标，默认 40%。调高可减少误检，调低可减少漏检。"))
        this._ThresholdSlider(right, "目标重叠", "Iou", 0,
            GetLang("同类目标框的重叠程度（IoU）超过此值时，只保留评分较高的框。默认 80%。重复框多时调低，密集目标漏检时调高。"))
        this._Columns(body, &left, &right)
        this._Param(left, "掩膜下限", "MinMaskRatio", GetLang("掩膜面积占画面的比例下限，0~1；太小的碎块直接丢掉"))
        this._Param(left, "关键点阈值", "KeypointConf", GetLang("关键点可信度下限，0~1；低于它的点不参与定位"))
        this._Param(right, "点击锚点", "AnchorKpt", GetLang("用第几个关键点当点击位置，-1 表示用框中心（COCO：0 鼻子、5 左肩、6 右肩…）"))
        this._Param(right, "Top-K", "TopK", GetLang("分类结果保留前多少个候选，1~20"))
        this._Param(left, "覆盖率下限", "MinRatio", GetLang("类别像素占比下限，0~1；低于它的类别不输出"))
        this._BuildSampleRow(left)
    }

    ; 采样点是两个数，放一行；用不到的任务整行收起。
    _BuildSampleRow(body) {
        row := this._Row(body, "采样点", "SamplePoint", "Center", "CommandLabel",
            GetLang("检测坐标 X,Y；图片文件用图片像素坐标，留空取区域平均距离"))
        inner := row.Add("StackPanel").Orientation("Horizontal").Grid_Column(1)
        inner.Add("TextBlock").Text("X").Margin("0,0,4,0").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}")
        CmdEditorForm.TextBox(inner, "SampleX").Width(70)
        inner.Add("TextBlock").Text("Y").Margin("14,0,4,0").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}")
        CmdEditorForm.TextBox(inner, "SampleY").Width(70)
        this._rows["SamplePoint"] := row
    }

    _TaskRow(body) {
        row := CmdEditorForm.StretchRow(this._Row(body, "模型", "ModelName", , , GetLang("任务由模型元数据决定，参数和输出都跟着任务走")))
        CmdEditorForm.Combo(row, "ModelName").Grid_Column(1)
    }

    ; 模型决定候选项和顺序。仅把常见的 COCO 名称翻译为当前界面语言。
    static _TargetLabel(name) {
        static labels := Map(
            "person", "人", "bicycle", "自行车", "car", "汽车", "motorcycle", "摩托车",
            "airplane", "飞机", "bus", "公交车", "train", "火车", "truck", "卡车",
            "boat", "船", "traffic light", "红绿灯", "fire hydrant", "消防栓", "stop sign", "停车标志",
            "parking meter", "停车计时器", "bench", "长椅", "bird", "鸟", "cat", "猫",
            "dog", "狗", "horse", "马", "sheep", "羊", "cow", "牛",
            "elephant", "大象", "bear", "熊", "zebra", "斑马", "giraffe", "长颈鹿",
            "backpack", "背包", "umbrella", "雨伞", "handbag", "手提包", "tie", "领带",
            "suitcase", "行李箱", "frisbee", "飞盘", "skis", "双板滑雪板", "snowboard", "单板滑雪板",
            "sports ball", "运动球", "kite", "风筝", "baseball bat", "棒球棒", "baseball glove", "棒球手套",
            "skateboard", "滑板", "surfboard", "冲浪板", "tennis racket", "网球拍", "bottle", "瓶子",
            "wine glass", "酒杯", "cup", "杯子", "fork", "叉子", "knife", "刀",
            "spoon", "勺子", "bowl", "碗", "banana", "香蕉", "apple", "苹果",
            "sandwich", "三明治", "orange", "橙子", "broccoli", "西兰花", "carrot", "胡萝卜",
            "hot dog", "热狗", "pizza", "披萨", "donut", "甜甜圈", "cake", "蛋糕",
            "chair", "椅子", "couch", "沙发", "potted plant", "盆栽", "bed", "床",
            "dining table", "餐桌", "toilet", "马桶", "tv", "电视", "laptop", "笔记本电脑",
            "mouse", "鼠标", "remote", "遥控器", "keyboard", "键盘", "cell phone", "手机",
            "microwave", "微波炉", "oven", "烤箱", "toaster", "烤面包机", "sink", "水槽",
            "refrigerator", "冰箱", "book", "书", "clock", "时钟", "vase", "花瓶",
            "scissors", "剪刀", "teddy bear", "泰迪熊", "hair drier", "吹风机", "toothbrush", "牙刷")
        return labels.Has(name) ? GetLang(labels[name]) : name
    }

    _LoadTargets() {
        this._targetNames := []
        this._targetLabels := []
        this._groups := []
        this._selectedTargets := Map()
        this._oldTargets := ""
        path := this._modelName == "" ? "" : YoloModelStore.ResolvePath(this._modelName)
        if (!FileExist(path))
            return
        try info := Yolo.ConfiguredInfo(path, this.Data)
        catch
            return
        if (Yolo._Prop(info, "task") == "depth")
            return
        names := YoloModelStore.DisplayNames(Yolo._Prop(info, "names", []), YoloModelStore.Labels(this._modelName))
        if (!(names is Array))
            return
        loop Max(names.Length, Yolo._Prop(info, "nc", 0)) {
            name := names.Has(A_Index) ? Trim(String(names[A_Index])) : ""
            this._targetNames.Push(name == "" ? String(A_Index - 1) : name)
        }
        SplitPath(path, &file)
        this._GroupTargets(file)
    }

    _GroupTargets(file) {
        ; COCO 的 80 个类别按模型输出顺序连续排列，区间使用从 1 开始的数组下标。
        static categories := [["人",1], ["交通工具",9], ["户外设施",14], ["动物",24], ["配饰",29],
            ["运动用品",39], ["厨具",46], ["食物",56], ["家具",62], ["电子设备",68], ["家电",73], ["室内用品",80]]
        if ((this._modelName = "YOLO26n" || file = "yolo26n.onnx") && this._targetNames.Length == 80
            && this._targetNames[1] = "person" && this._targetNames[80] = "toothbrush") {
            start := 1
            for category in categories {
                tip := ""
                loop category[2] - start + 1
                    tip .= (A_Index == 1 ? "" : " · ") YoloGui._TargetLabel(this._targetNames[start+A_Index-1])
                this._targetLabels.Push(GetLang(category[1]))
                this._groups.Push({First:start, Last:category[2], Tip:tip})
                start := category[2]+1
            }
        } else {
            for i, name in this._targetNames {
                this._targetLabels.Push(name)
                this._groups.Push({First:i, Last:i, Tip:(i-1) " · " name})
            }
        }
    }

    static OpenEditors := Map()

    static ModelAdded(name) {
        for editor in this.OpenEditors {
            if (editor._ModelIndex(name) < 0) {
                editor._models.Push(name)
                editor.ui.Update("ModelName", "AddItem", name)
            }
            if (editor._modelName == "")
                editor.ui.Update("ModelName", "SelectedIndex", editor._ModelIndex(name))
            else if (editor._modelName = name) {
                editor._RefreshTargets(editor._TargetValue())
                editor._ApplyTask(Yolo.TaskOf(name), name)
                editor._ApplySource(editor._source)
            }
        }
    }

    _ModelIndex(name) {
        for i, model in this._models
            if (model = name)
                return i-1
        return -1
    }

    _InitModels() {
        this._models := YoloModelStore.List()
        this._modelName := YoloModelStore.EffectiveName(this.Data)
        if (this._modelName != "" && !this._Has(this._models, this._modelName))
            this._models.Push(this._modelName)
        this._ComboPush("ModelName", "ClearItems", "")
        for name in this._models
            this._ComboPush("ModelName", "AddItem", name)
        this._ComboPush("ModelName", "SelectedIndex", this._ModelIndex(this._modelName))
    }

    _ModelChanged(*) {
        index := this.ui.Query("ModelName>SelectedIndex")
        if (!IsInteger(index) || !this._models.Has(index+1) || this._models[index+1] == this._modelName)
            return
        this._modelName := this._models[index+1]
        this._batching := true
        try {
            this._RefreshTargets("")
            this._ApplyTask(Yolo.TaskOf(this._modelName), this._modelName)
            this._ApplySource(this._source)
        } finally this._flushBatch()
    }

    _BuildTargets(body) {
        host := this._Row(body, "识别目标", "Targets").Add("Grid").Grid_Column(1)
        host.InjectResources('<Style TargetType="ToggleButton">'
            . '<Setter Property="FocusVisualStyle" Value="{x:Null}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">'
            . '<Border x:Name="Bd" CornerRadius="{DynamicResource ControlRadius}" Background="{DynamicResource InputBg}"'
            . ' BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" SnapsToDevicePixels="True" UseLayoutRounding="True">'
            . '<ContentPresenter Margin="6,0" HorizontalAlignment="Stretch" VerticalAlignment="Center"/>'
            . '</Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>')
        btn := host.Add("ToggleButton").Name("YoloTargets").Height(28).MinHeight(28).Cursor("Hand")
        face := btn.Add("Grid")
        face.Cols("*", "Auto")
        face.Add("TextBlock").Name("YoloSummary").TextTrimming("CharacterEllipsis").VerticalAlignment("Center")
            .Foreground("{DynamicResource InputText}")
        face.Add("TextBlock").Grid_Column(1).Text(Chr(0xE70D)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(11).Margin("5,0,2,0").Foreground("{DynamicResource InputText}").VerticalAlignment("Center")
        popup := host.Add("Popup").Name("YoloPopup").Placement("Bottom").StaysOpen("False").AllowsTransparency("True")
            .SetMarkup("PlacementTarget", "{Binding ElementName=YoloTargets}")
            .SetMarkup("IsOpen", "{Binding IsChecked, ElementName=YoloTargets, Mode=TwoWay}")
        panel := popup.Add("Border").Width("{Binding ActualWidth, ElementName=YoloTargets}").MinWidth(180)
            .Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
            .CornerRadius("{DynamicResource ControlRadius}").Padding(5).Add("StackPanel")
        ; 由外层控制行高，复选框及文字以自然高度整体居中。
        panel.Add("Grid").MinHeight(28).Add("CheckBox").Name("YoloAll").Content(GetLang("全部"))
            .VerticalAlignment("Center").IsChecked("True").Foreground("{DynamicResource TextMain}")
        panel.Add("Border").Height(1).Margin("0,3").Background("{DynamicResource ControlBorder}")
        list := panel.Add("ScrollViewer").MaxHeight(336).VerticalScrollBarVisibility("Auto")
            .HorizontalScrollBarVisibility("Disabled").Add("StackPanel").Name("TargetItems")
        list.Add("TextBlock").Name("NoTargets").Text(GetLang("读取模型信息失败。")).TextWrapping("Wrap").Foreground("{DynamicResource TextSub}")
    }

    _RefreshTargets(text) {
        this._LoadTargets()
        this._ComboPush("NoTargets", "Visibility", this._groups.Length ? "Collapsed" : "Visible")
        ; 复用已绑定的行，只为较大的模型补充控件。
        loop Max(this._targetRows, this._groups.Length) {
            i := A_Index
            if (i > this._targetRows) {
                xml := '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="TargetRow' i '" MinHeight="28">'
                    . '<CheckBox Name="YoloClass' i '" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}">'
                    . '<TextBlock Name="TargetText' i '" TextTrimming="CharacterEllipsis"/></CheckBox></Grid>'
                this.ui.Update("TargetItems", "AddXamlItem", xml)
                this.ui.OnEvent("YoloClass" i, "Checked", XamlWin.BindCurrent(this, "_ToggleTarget", i, true))
                this.ui.OnEvent("YoloClass" i, "Unchecked", XamlWin.BindCurrent(this, "_ToggleTarget", i, false))
                this._targetRows := i
            }
            this._ComboPush("TargetRow" i, "Visibility", this._groups.Has(i) ? "Visible" : "Collapsed")
            if (this._groups.Has(i)) {
                this._ComboPush("TargetText" i, "Text", this._targetLabels[i])
                this._ComboPush("YoloClass" i, "ToolTip", this._groups[i].Tip)
            }
        }
        this._RestoreTargets(text)
    }

    _RestoreTargets(text) {
        rules := Yolo.ParseClasses(text, this._targetNames)
        ; 旧指令可能只选中了组内部分目标，未修改时原样保存。
        this._oldTargets := text
        for i, group in this._groups {
            if (rules.Length) {
                ids := []
                loop group.Last-group.First+1 {
                    id := group.First+A_Index-1
                    if (Yolo.MatchClass({name:this._targetNames[id], cls:id-1}, rules))
                        ids.Push(id)
                }
                ; 保留旧指令在组内的精确选择，只有重新勾选该组才选择整组。
                if (ids.Length)
                    this._selectedTargets[i] := ids.Length == group.Last-group.First+1 ? true : ids
            }
            this._ComboPush("YoloClass" i, "IsChecked", this._selectedTargets.Has(i) ? "True" : "False")
        }
        this._TargetSummary()
    }

    _SelectAll(*) {
        previous := this._selectedTargets
        this._selectedTargets := Map()
        this._oldTargets := ""
        for i in previous
            this._ComboPush("YoloClass" i, "IsChecked", "False")
        this._TargetSummary()
    }

    _ToggleTarget(i, checked, *) {
        if (this._selectedTargets.Has(i) == checked)
            return
        this._oldTargets := ""
        if (checked)
            this._selectedTargets[i] := true
        else
            this._selectedTargets.Delete(i)
        this._TargetSummary()
    }

    _TargetSummary() {
        text := ""
        separator := MainSoftData.Lang == "简中" || MainSoftData.Lang == "繁體中文" ? "、" : ", "
        for i, label in this._targetLabels {
            if (!this._selectedTargets.Has(i))
                continue
            if (this._selectedTargets[i] is Array) {
                for id in this._selectedTargets[i]
                    text .= (text == "" ? "" : separator) YoloGui._TargetLabel(this._targetNames[id])
            } else
                text .= (text == "" ? "" : separator) label
        }
        if (text == "")
            text := this._oldTargets
        this._ComboPush("YoloAll", "IsChecked", text == "" ? "True" : "False")
        if (text == "")
            text := GetLang("全部")
        this._ComboPush("YoloSummary", "Text", text)
        this._ComboPush("YoloTargets", "ToolTip", text)
    }

    _TargetValue() {
        if (this._oldTargets != "")
            return this._oldTargets
        text := ""
        for i, group in this._groups {
            if (!this._selectedTargets.Has(i))
                continue
            subset := this._selectedTargets[i]
            loop (subset is Array) ? subset.Length : group.Last-group.First+1 {
                id := (subset is Array) ? subset[A_Index] : group.First+A_Index-1
                name := Yolo.ClassToken(this._targetNames[id], id-1)
                text .= (text == "" ? "" : ",") name
            }
        }
        return text
    }

    _CountRow(body) {
        countRow := body.Add("Grid").Height(32)
        countRow.Cols(CmdEditorForm.LabelWidth(), 0, "*", "8", "*")
        CmdEditorForm.Label(countRow, "搜索次数").Grid_Row(0).Grid_Column(0).ToolTip(GetLang("左侧设置尝试次数，右侧设置重试前等待的毫秒数。")).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.Combo(countRow, "SearchCountCon", true).Grid_Column(2)
        intervalHost := countRow.Add("Grid").Grid_Row(0).Grid_Column(4).Name("SearchIntervalHost").ToolTip(GetLang("每次间隔：两次搜索之间等待的毫秒数，仅在继续搜索时生效。"))
        triggers := intervalHost.Add("Grid.Style").Add("Style").TargetType("Grid").Add("Style.Triggers")
        for value in ["", "1"]
            triggers.Add("DataTrigger").SetMarkup("Binding", "{Binding Text, ElementName=SearchCountCon}").Value(value)
                .Add("Setter").Property("Visibility").Value("Collapsed")
        intervalHost.Add("TextBox").Name("SearchIntervalCon").Height(28).MinHeight(28)
            .ToolTip(GetLang("每次间隔：两次搜索之间等待的毫秒数，仅在继续搜索时生效。"))
            .Style("{StaticResource RmtSingleLineTextBox}")
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
            .Padding("2,0,18,0").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:6")
        intervalHost.Add("TextBlock").Text("ms").FontSize("8").IsHitTestVisible("False")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,1,4,0")
            .Foreground("{DynamicResource TextSub}")
    }

    _SortField(coord) {
        CmdEditorForm.Label(coord, "搜索顺序").Grid_Row(0).ToolTip(GetLang("决定匹配坐标在结果数组中的排列顺序。")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        sort := coord.Add("ComboBox").Grid_Row(0).Grid_Column(2).Grid_ColumnSpan(3).Name("AllSortCon").Height(28).MinHeight(28)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        for label in GetLangArr(YoloGui.SortOrders)
            sort.Add("ComboBoxItem").Content(label)
    }

    _BuildExecution(body) {
        macroWrap := body.Add("StackPanel").Margin("0,4,0,0")
        globalHeader := macroWrap.Add("StackPanel").Name("GlobalSectionHeader").Orientation("Vertical").Margin("0,4,0,4")
            .Visibility("Visible")
        globalHeader.Add("Border").Height("1").Background("{DynamicResource ControlBorder}").Margin("0,0,0,4")
        globalHeader.Add("TextBlock").Text(GetLang("执行与结果")).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        globalOpts := macroWrap.Add("Grid").Name("MouseOptions").Margin("0,0,0,6")
        globalOpts.Cols("*", CmdEditorForm.ColumnGap, "*")
        globalLeft := globalOpts.Add("Grid").Grid_Column(0)
        globalLeft.Rows("Auto", "Auto", "Auto", "Auto", "Auto")
        globalLeft.Cols(CmdEditorForm.LabelWidth(), 0, "*", "8", "*")
        allSortHost := globalLeft.Add("Grid").Grid_Row(3).Grid_ColumnSpan(5).Name("AllSortHost")
            .Visibility("Collapsed")
        allSortHost.Cols(CmdEditorForm.LabelWidth(), 0, "*", "8", "*")
        this._SortField(allSortHost)

        mouseActHost := globalLeft.Add("Grid").Grid_Row(1).Grid_ColumnSpan(5).Name("MouseActHost")
            .Visibility("Visible")
        mouseActHost.Cols(CmdEditorForm.LabelWidth(), 0, "*", "8", "*")
        CmdEditorForm.Label(mouseActHost, "鼠标动作").Grid_Row(0).Grid_Column(0).VerticalAlignment("Center").HorizontalAlignment("Left")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        mac := mouseActHost.Add("ComboBox").Grid_Row(0).Grid_Column(2).Grid_ColumnSpan(3).Name("MouseActionTypeCon").Height(28).MinHeight(28)
            .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.SearchMouseActionItemStyle(mac, true)
        for t in GetLangArr(CmdEnumSearchMouseActItems(true))
            mac.Add("ComboBoxItem").Content(t)
        {
            speedHost := globalOpts.Add("Grid").Grid_Column(2).VerticalAlignment("Top")
            speedHost.Cols(CmdEditorForm.LabelWidth(), 0, "*", "8", "*")
            CmdEditorForm.Label(speedHost, "移动速度").Grid_Row(0).Grid_Column(0).Name("SpeedTipCon").ToolTip(GetLang("左侧填写移动速度，右侧填写点击次数。")).VerticalAlignment("Center").HorizontalAlignment("Left")
                .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
            speedHost.Add("TextBox").Grid_Row(0).Grid_Column(2).Name("SpeedCon").Height(28).MinHeight(28)
                .Style("{StaticResource RmtSingleLineTextBox}")
                .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center").TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
                .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:3")
            speedHost.Add("TextBox").Grid_Row(0).Grid_Column(4).Name("ClickCountCon").ToolTip(GetLang("鼠标点击次数")).Height(28).MinHeight(28)
                .Style("{StaticResource RmtSingleLineTextBox}")
                .HorizontalAlignment("Stretch").VerticalAlignment("Center").VerticalContentAlignment("Center")
                .TextAlignment("Center").FontSize(CmdEditorForm.FontSize())
                .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
                .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").Tag("NumOnly|NoIME|MaxLen:4")
        }
        macroRow := macroWrap.Add("Grid")
        macroRow.Cols("*", CmdEditorForm.ColumnGap, "*")
        foundCol := macroRow.Add("Grid").Grid_Column(0)
        foundCol.Rows("22", "66")
        foundCol.Add("TextBlock").Grid_Row(0).Text(GetLang("找到后执行（可选）")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        foundHost := foundCol.Add("Grid").Grid_Row(1)
        foundHost.Rows("66")
        foundHost.Add("TextBox").Name("TrueMacroCon").AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("66")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        foundHost.Add("Button").Name("BtnEditFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .InjectResources(XamlFluentButtonStyle())
        missCol := macroRow.Add("Grid").Grid_Column(2)
        missCol.Rows("22", "66")
        missCol.Add("TextBlock").Grid_Row(0).Name("FalseMacroTipCon").Text(GetLang("未找到后执行（可选）")).VerticalAlignment("Center")
            .Foreground("{DynamicResource TextSub}").FontSize(CmdEditorForm.FontSize())
        missArea := missCol.Add("Grid").Grid_Row(1).Name("FalseMacroHost")
        missHost := CmdEditorForm.SearchMissEditor(missArea, 66)
        missHost.Add("TextBox").Name("FalseMacroCon").AcceptsReturn("True").TextWrapping("Wrap")
            .Style("{StaticResource RmtMultiLineTextBox}")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch").MinHeight("66")
            .VerticalContentAlignment("Top").Padding("4,3,26,3").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
        missHost.Add("Button").Name("BtnEditUnFoundMacro").Width("22").Height("22").MinHeight("22").Padding("0")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").Cursor("Hand")
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize("12").Content(Chr(0xE70F))
            .ToolTip(GetLang("编辑")).Foreground("{DynamicResource TextMain}")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .InjectResources(XamlFluentButtonStyle())

        ; 行4：结果保存 | 目标点保存
        saveRow := body.Add("Grid").Name("SearchOutputs").Margin("0,6,0,0")
        saveRow.Cols("*", CmdEditorForm.ColumnGap, "*")
        labelWidth := CmdEditorForm.LabelWidth()
        resCol := saveRow.Add("Grid").Name("CountVarRow").VerticalAlignment("Center").Cols(labelWidth, "*")
        CmdEditorForm.Label(resCol, "搜索结果").Name("ResultSaveLabel")
            .ToolTip(GetLang("找到时保存 1，未找到时保存 0；留空则不保存。"))
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        resCol.Add("ComboBox").Grid_Column(1).Name("CountVar").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .HorizontalAlignment("Stretch")
        CmdEditorForm.OutputVariablePlaceholder(resCol, "CountVar", "Res", 1)
        allSaveHost := saveRow.Add("Grid").Grid_Column(2).Name("AllSaveHost")
            .Visibility("Collapsed")
        allSaveHost.Cols(labelWidth, "*")
        CmdEditorForm.Label(allSaveHost, "坐标数据").Name("AllSaveLabel").VerticalAlignment("Center")
            .Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        CmdEditorForm.Combo(allSaveHost, "AllSaveNameCon", true).Grid_Column(1).Width("{Binding ActualWidth, ElementName=SearchCountCon}").HorizontalAlignment("Left")

        coordCol := saveRow.Add("Grid").Grid_Column(2).Name("CoordSaveHost").VerticalAlignment("Center")
            .Visibility("Visible")
        coordCol.Cols(labelWidth, "*", "8", "*")
        CmdEditorForm.Label(coordCol, "目标坐标").Name("CoordSaveLabel")
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        coordCol.Add("ComboBox").Grid_Column(1).Name("CoordXName").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        coordCol.Add("ComboBox").Grid_Column(3).Name("CoordYName").Height(28).MinHeight(28)
            .IsEditable("True").VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
        CmdEditorForm.OutputVariablePlaceholder(coordCol, "CoordXName", "Resx", 1)
        CmdEditorForm.OutputVariablePlaceholder(coordCol, "CoordYName", "ResY", 3)
    }

    _BuildResultFields(body) {
        first := body.Add("Grid")
        first.Cols("*", CmdEditorForm.ColumnGap, "*")
        left := first.Add("StackPanel").Grid_Column(0)
        this._Variable(left, "类别变量", "ClassVar")
        this._Variable(left, "相似度变量", "ConfVar")
        this._Variable(left, "覆盖率变量", "RatioVar")
        this._Variable(left, "距离变量", "DepthVar")
        right := first.Add("StackPanel").Grid_Column(2)
        this._Variable(right, "结果变量", "ResultVar", false)
        this._Variable(right, "错误变量", "ErrorVar", false)
    }

    _PickerField(body, label, name, tip) {
        row := this._Row(body, label, name)
        inner := row.Add("Grid").Grid_Column(1)
        inner.Cols("*", 6, "Auto")
        CmdEditorForm.TextBox(inner, name)
        CmdEditorForm.IconButton(inner, "BtnImage", 0xE8E5, tip).Grid_Column(2).Height(28)
    }

    Init(cmd) {
        parts := cmd == "" ? [] : StrSplit(cmd, "_")
        if (this.Live) {
            this.Data := YoloMonitor.Settings.Clone()
            this._ComboPush("RefreshInterval", "Text", String(this.Data.RefreshInterval))
            this._ComboPush("MonitorLog", "AddItem", GetLang("禁用日志"))
            this._ComboPush("MonitorLog", "AddItem", GetLang("写入系统日志"))
            this._ComboPush("MonitorLog", "SelectedIndex", this.Data.LogCount ? 1 : 0)
            this._FillChoice("TargetMarker", YoloMonitor.Markers, this.Data.TargetMarker)
        } else {
            this.SerialStr := parts.Length ? parts[1] : AllocateCommandSerial(this.CmdKey)
            this.Data := GetMacroCMDData(this.SerialStr)
            this._ComboPush("Remark", "Text", parts.Length >= 2 ? SubStr(cmd, StrLen(parts[1]) + 2) : "")
        }

        this._InitModels()
        model := this._modelName
        task := Yolo.TaskOf(model)
        this._sources := this.Live ? ["屏幕", "窗口"] : ["屏幕目标", "窗口目标", "图片"]
        this._source := this.Data.Source
        this._FillChoice("Source", this._sources, this.Live ? this._source : YoloGui.SourceLabels[this._source])
        this._FillChoice("MatchMode", Yolo.Matches, Yolo._Prop(this.Data, "MatchMode") == "匹配所有" ? "匹配所有" : "匹配一个")
        this._ComboPush("WinInfo", "Text", Yolo._Prop(this.Data, "WinInfo"))
        if (!this.Live) {
            this._ComboPush("ImagePath", "Text", this.Data.ImagePath)
            this._InitExecution(cmd == "")
        }

        for field in ["MinMaskRatio", "KeypointConf", "AnchorKpt", "TopK", "MinRatio", "SampleX", "SampleY"]
            this._ComboPush(field, "Text", String(this.Data.%field%))
        this._ComboPush("Iou", "Value", Round(Yolo.CommandIou(this.Data) * 100))
        value := this.Data.ConfLevel
        if (IsNumber(value) && value > 0 && value <= 1)
            value := RTrim(RTrim(Format("{:.12f}", value * 100), "0"), ".")
        this._ComboPush("ConfLevel", "Value", IsNumber(value) ? value : Yolo.DefaultConf * 100)
        ; 旧指令的空范围仍表示整个虚拟桌面或窗口客户区。
        this._WriteRegion(!this.Live && cmd == "" ? YoloGui._DefaultRegion() : this.Data.Region, this._source)

        if (!this.Live) {
            varFields := ["CountVar", "ClassVar", "ConfVar", "RatioVar", "DepthVar", "ResultVar", "ErrorVar", "CoordXName", "CoordYName"]
            for varName in GetGuiVarArr() {
                for field in varFields
                    this._ComboPush(field, "AddItem", varName)
            }
            for field in varFields
                this._ComboPush(field, "Text", String(this.Data.%field%))
        }

        this._ApplyTask(task, model)
        this._ApplySource(this.Data.Source)
    }

    _FillChoice(name, names, current) {
        this._ComboPush(name, "ClearItems", "")
        for item in names
            this._ComboPush(name, "AddItem", GetLang(item))
        selected := CurrentCommandChoice(current, names)
        this._ComboPush(name, "Text", GetLang(selected))
    }

    ; 把界面上显示的译文还原成中文键，再落盘。
    _EnumValue(text, names) {
        for name in names {
            if (GetLang(name) == text || name == text)
                return name
        }
        return names[1]
    }

    ; ---------- 按任务显隐 ----------

    _ApplyTask(task, modelName := "") {
        this._task := task
        layout := YoloGui.Layout.Has(task) ? YoloGui.Layout[task] : YoloGui.Fallback
        for name, _ in this._rows {
            this._ComboPush(name "Row", "Visibility",
                this._Has(layout, name) ? "Visible" : "Collapsed")
        }
        summary := this._TaskText(task, modelName)
        this._ComboPush("ModelName", "ToolTip", summary)
        this._ComboPush("TargetsRow", "Visibility", task == "depth" ? "Collapsed" : "Visible")
    }

    _TaskText(task, modelName) {
        if (task == "") {
            if (Trim(modelName) == "")
                return GetLang("请先安装并选择 YOLO 模型。")
            return GetLang("未知：读不到模型信息，已按通用参数显示")
        }
        name := Yolo.Tasks.Has(task) ? GetLang(Yolo.Tasks[task]) : task
        return name " · " modelName
    }

    _InitExecution(isNew) {
        d := this.Data
        this._ComboPush("SearchCountCon", "AddItem", GetLang("无限"))
        this._ComboPush("SearchCountCon", "Text", d.SearchCount == -1 ? GetLang("无限") : String(d.SearchCount))
        this._ComboPush("SearchIntervalCon", "Text", String(d.SearchInterval))
        for field in ["TrueMacro", "FalseMacro"]
            this._ComboPush(field "Con", "Text", GetLangMacro(d.%field%, 1))
        for name in GetArrayVariableNames()
            this._ComboPush("AllSaveNameCon", "AddItem", name)
        this._ComboPush("AllSaveNameCon", "Text", isNew ? "Coords" : d.AllSaveName)
        this._ComboPush("AllSortCon", "SelectedIndex", String(CmdEnumIndex(d.AllSort, YoloGui.SortOrders)))
        this._mouseIndex := d.ActionType == "无动作" ? CmdEnumSearchMouseActIndex(d.MouseActionType, true)
            : (d.ActionType == "右键单击" ? 3 : 2)
        this._ComboPush("MouseActionTypeCon", "SelectedIndex", String(this._mouseIndex))
        this._ComboPush("SpeedCon", "Text", String(d.Speed))
        this._ComboPush("ClickCountCon", "Text", (d.ActionType == "左键双击"
            || (d.ActionType == "无动作" && CmdEnumMouseAct(d.MouseActionType) == "移动至目标点击2次")) ? "2" : String(d.ClickCount))
    }

    _UpdateMouse(*) {
        index := this._batching ? this._mouseIndex : this.ui.Query("MouseActionTypeCon>SelectedIndex")
        speed := this._singleTarget && this._source == "屏幕" && IsNumber(index) && index > 0
        for name in ["SpeedTipCon", "SpeedCon"]
            this._ComboPush(name, "Visibility", speed ? "Visible" : "Collapsed")
        this._ComboPush("ClickCountCon", "Visibility", this._singleTarget && (index == 2 || index == 3) ? "Visible" : "Collapsed")
    }

    _EditBranch(field) {
        if (!IsObject(this.MacroGui)) {
            this.MacroGui := MacroEditGui()
            this.MacroGui.SureFocusCon := {Focus: (*) => ""}
            this.MacroGui.ParentTile := this._title "-"
        }
        ui := this.ui
        this.MacroGui.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        this.MacroGui.SureBtnAction := apply
        apply(cmd) {
            if (this.ui == ui)
                ui.Update(field, "Text", cmd)
        }
        this.MacroGui.ShowGui(ui.Query(field), false, this.WindowBindingContext)
    }

    _RunPreview() {
        if ((this.HasOwnProp("_testing") && this._testing) || !this.CheckIfValid())
            return
        this._StopPreview()
        this.SaveData()
        ui := this.ui
        ui.Update("ImageSearchTime", "Text", "")
        timing := {SerialStr: this.Data.SerialStr, Ticks: 0, Count: 0, Succeeded: false}
        table := MySoftData.SpecialTableItem
        hadTiming := table.HasOwnProp("ImageSearchTestTiming")
        previous := hadTiming ? table.ImageSearchTestTiming : ""
        table.ImageSearchTestTiming := timing
        this._testing := true
        try RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
        finally {
            this._testing := false
            if (hadTiming)
                table.ImageSearchTestTiming := previous
            else
                table.DeleteProp("ImageSearchTestTiming")
        }
        if (timing.Succeeded && this.ui == ui) {
            frequency := 0
            DllCall("QueryPerformanceFrequency", "Int64*", &frequency)
            ui.Update("ImageSearchTime", "Text", Format(GetLang("耗时{1}ms"), Round(timing.Ticks * 1000 / frequency)))
        }
    }

    _EditWindow(*) {
        MyFrontInfoGui.HideAction := ""
        MyFrontInfoGui.OwnerHwnd := MainSoftData.IsModalSubGui ? this.Hwnd() : ""
        MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "WinInfo"), false, this.Live ? "tool" : "command")
    }

    OnSourceChanged(*) {
        source := this._SourceValue(this.ui.Query("Source"))
        if ((source == "窗口") != (this._source == "窗口"))
            this._WriteRegion(YoloGui._DefaultRegion(), source)
        this._ApplySource(source)
    }

    _UpdateMatch(*) {
        if (this.Live)
            return
        one := this._batching ? Yolo._Prop(this.Data, "MatchMode") != "匹配所有"
            : this._EnumValue(this.ui.Query("MatchMode"), Yolo.Matches) == "匹配一个"
        image := this._source == "图片文件"
        boxes := this._task != "classify" && this._task != "depth"
        this._singleTarget := boxes && !image && one
        all := boxes && !image && !one
        this._ComboPush("MouseOptions", "Visibility", !image && boxes ? "Visible" : "Collapsed")
        this._ComboPush("SearchOutputs", "Visibility", boxes ? "Visible" : "Collapsed")
        for name in ["MouseActHost", "CoordSaveHost"]
            this._ComboPush(name, "Visibility", this._singleTarget ? "Visible" : "Collapsed")
        for name in ["AllSortHost", "AllSaveHost"]
            this._ComboPush(name, "Visibility", all ? "Visible" : "Collapsed")
        this._ComboPush("ResultSaveLabel", "Text", GetLang(image ? "数量变量" : one ? "搜索结果" : "搜索数量"))
        this._ComboPush("ResultSaveLabel", "ToolTip", one && !image ? GetLang("找到时保存 1，未找到时保存 0；留空则不保存。") : "")
        win := this._source == "窗口"
        this._ComboPush("AllSaveLabel", "ToolTip", GetLang(win ? "保存为坐标数组，每项为 [X, Y]，使用窗口坐标。" : "保存为坐标数组，每项为 [X, Y]，使用屏幕坐标。"))
        this._ComboPush("CoordSaveLabel", "ToolTip", GetLang(win ? "保存目标的窗口 X、Y 坐标；两项留空则不保存。" : "保存目标的屏幕 X、Y 坐标；两项留空则不保存。"))
        this._UpdateMouse()
    }

    _ApplySource(source) {
        if (source != this._source)
            this._StopPreview()
        if (!this.Live) {
            this._ComboPush("ScreenPosRow", "Visibility", source != "窗口" ? "Visible" : "Collapsed")
            this._ComboPush("ClientPosRow", "Visibility", source == "窗口" ? "Visible" : "Collapsed")
        }
        this._source := source
        image := source == "图片文件"
        boxes := this._task != "classify" && this._task != "depth"
        if (!this.Live)
            this._ComboPush("ImagePathRow", "Visibility", image ? "Visible" : "Collapsed")
        this._ComboPush("RegionRow", "Visibility", image ? "Collapsed" : "Visible")
        this._ComboPush("WinInfoRow", "Visibility", source == "窗口" ? "Visible" : "Collapsed")
        this._ComboPush("Source", "Grid.ColumnSpan", !image && boxes ? 1 : 3)
        this._ComboPush("MatchMode", "Visibility", !image && boxes ? "Visible" : "Collapsed")
        if (this.Live)
            return
        layout := YoloGui.Layout.Has(this._task) ? YoloGui.Layout[this._task] : YoloGui.Fallback
        for field in ["CountVar", "ClassVar", "ConfVar", "RatioVar", "DepthVar", "ResultVar", "ErrorVar"] {
            visible := boxes ? field == "CountVar" : (field == "ResultVar" || field == "ErrorVar" || this._Has(layout, field))
            this._ComboPush(field "Row", "Visibility", visible ? "Visible" : "Collapsed")
        }
        this._UpdateMatch()
    }

    _Has(list, value) {
        for item in list
            if (item == value)
                return true
        return false
    }

    ; 窗口加载完成后同步任务和来源对应的行。
    _HideUnusedRows() {
        if (!IsObject(this.ui))
            return
        this._batching := true
        try this._ApplySource(this._source)
        finally this._flushBatch()
    }

    _ReadData() {
        fields := ["Source", "MatchMode", "WinInfo", "ConfLevel", "Iou",
            "MinMaskRatio", "KeypointConf", "AnchorKpt", "TopK", "MinRatio", "SampleX", "SampleY", YoloGui.Coords*]
        if (this.Live)
            fields.Push("RefreshInterval", "MonitorLog>SelectedIndex", "TargetMarker")
        else {
            fields.Push("ImagePath", "CountVar", "ClassVar", "ConfVar", "RatioVar", "DepthVar", "ResultVar", "ErrorVar")
            fields.Push("SearchCountCon", "SearchIntervalCon", "MouseActionTypeCon>SelectedIndex",
                "SpeedCon", "ClickCountCon", "TrueMacroCon", "FalseMacroCon", "CoordXName", "CoordYName",
                "AllSaveNameCon", "AllSortCon>SelectedIndex")
        }
        state := this.ui.Query(fields*)

        data := this.Data.Clone()
        data.ModelName := this._modelName
        data.Source := this._SourceValue(state["Source"])
        data.WinInfo := Trim(state["WinInfo"])
        data.MatchMode := data.Source == "图片文件" ? "匹配所有" : this._EnumValue(state["MatchMode"], Yolo.Matches)
        data.Iou := Number(state["Iou"]) / 100
        if (this.Live) {
            data.TargetMarker := this._EnumValue(state["TargetMarker"], YoloMonitor.Markers)
            data.LogCount := state["MonitorLog>SelectedIndex"] == 1
            data.RefreshInterval := Yolo.ParseInt(state["RefreshInterval"], YoloMonitor.DefaultInterval, 1, 60000, GetLang("刷新间隔须为 1 到 60000 毫秒的整数。"))
        } else
            data.ImagePath := Trim(state["ImagePath"])
        task := CommandYoloTask(data)
        if (data.MatchMode == "匹配所有")
            data.TargetMode := Yolo.Targets[1]
        data.ActionType := "无动作"
        if (!this.Live)
            this._ReadExecution(data, state, task)
        data.Classes := this._TargetValue()
        data.Region := this._RegionText(state)
        data.ConfLevel := Trim(state["ConfLevel"])
        if (data.ConfLevel != "") {
            if (!IsNumber(data.ConfLevel) || data.ConfLevel <= 0 || data.ConfLevel > 100)
                throw Error(GetLang("相似度须大于 0 且不超过 100。"))
            data.ConfLevel := Format("{:.15g}", data.ConfLevel / 100)
        }
        if (this.Live && data.ConfLevel == "")
            data.ConfLevel := Format("{:.15g}", Yolo.DefaultConf)
        for field in ["MinMaskRatio", "KeypointConf", "AnchorKpt", "TopK", "MinRatio", "SampleX", "SampleY"]
            data.%field% := Trim(state[field])
        if (!this.Live) {
            for field in ["CountVar", "ClassVar", "ConfVar", "RatioVar", "DepthVar", "ResultVar", "ErrorVar"]
                data.%field% := GetVarName(Trim(state[field]))
        }
        return data
    }

    _ReadExecution(data, state, task) {
        text := Trim(state["SearchCountCon"])
        if (text == GetLang("无限"))
            data.SearchCount := -1
        else if (IsInteger(text) && text > 0)
            data.SearchCount := Integer(text)
        else
            throw Error(GetLang("搜索次数请输入大于0的数字"))
        data.SearchInterval := Yolo.ParseInt(state["SearchIntervalCon"], 1000, 0, 999999, GetLang("每次间隔不能为负数"))
        data.TrueMacro := GetLangMacro(state["TrueMacroCon"], 2)
        data.FalseMacro := GetLangMacro(state["FalseMacroCon"], 2)
        boxes := data.Source != "图片文件" && task != "depth" && task != "classify"
        one := boxes && data.MatchMode == "匹配一个"
        data.MouseActionType := one ? CmdEnumFromIndex(state["MouseActionTypeCon>SelectedIndex"], CmdEnumSearchMouseActValues(true)) : "无动作"
        if (data.MouseActionType != "无动作" && data.Source == "屏幕")
            data.Speed := Yolo.ParseInt(state["SpeedCon"], 90, 0, 100, GetLang("移动速度请输入0~100的数字"))
        if (data.MouseActionType == "移动并左击" || data.MouseActionType == "移动并右击")
            data.ClickCount := Yolo.ParseInt(state["ClickCountCon"], 1, 1, 9999, GetLang("点击次数须为正整数。"))
        data.CoordXName := one ? GetVarName(Trim(state["CoordXName"])) : ""
        data.CoordYName := one ? GetVarName(Trim(state["CoordYName"])) : ""
        if ((data.CoordXName == "") != (data.CoordYName == ""))
            throw Error(GetLang("请同时填写 X、Y 坐标变量，或同时留空。"))
        data.AllSaveName := boxes && !one ? GetVarName(Trim(state["AllSaveNameCon"])) : ""
        data.AllSort := CmdEnumFromIndex(state["AllSortCon>SelectedIndex"], YoloGui.SortOrders)
    }

    CheckIfValid() {
        try {
            data := this._ReadData()
            model := data.ModelName
            if (model == "")
                throw Error(GetLang("请先安装并选择 YOLO 模型。"))
            if (YoloModelStore.ResolvePath(model) == "")
                throw Error(Format(GetLang("模型「{}」不在模型库中，请重新选择。"), model))

            task := Yolo.TaskOf(model)
            if (data.Source == "图片文件") {
                if (data.ImagePath == "" || (!InStr(data.ImagePath, "{") && !FileExist(data.ImagePath)))
                    throw Error(GetLang("请填写有效的检测图片路径。"))
                region := [0, 0, 640, 640]
            } else if (data.Source == "窗口") {
                if (data.WinInfo == "" || (this.Live && !Yolo.WindowHandle(data.WinInfo)))
                    throw Error(GetLang("未找到目标窗口。"))
                region := Yolo.ParseRegion(data.Region, 0x7fffffff, 0x7fffffff, !this.Live)
            } else
                region := Yolo.ParseRegion(data.Region, , , !this.Live)
            if (this.Live && (task == "classify" || task == "depth"))
                throw Error(GetLang("实时识别需要能输出目标框的模型。"))
            ; 参数校验直接复用运行时那一套，避免编辑器放行、执行时才报错。
            Yolo.BuildOptions(task == "" ? "detect" : task, data, (text) => text, region)

            if (this.Live)
                return true
        } catch as e {
            RmtDialog.Info(e.Message, GetLang(this.CmdKey), this.Hwnd())
            return false
        }
        fields := Yolo.OutputFields(CommandYoloTask(data))
        fields.Push("CoordXName", "CoordYName", "AllSaveName")
        for field in fields {
            name := data.%field%
            if (name != "" && !CheckVarNameIfValid(name))
                return false
        }
        return true
    }

    SaveData() {
        this.Data := this._ReadData()
        RegisterYoloVars(this.Data)
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return CorrectRemark(GetLang(this.CmdKey) RegExReplace(this.Data.SerialStr, "\D+"), this.ui.Query("Remark"))
    }

    _BrowseImage() {
        ui := this.ui
        path := FileSelect(3, , GetLang("图片路径"), "*.png; *.jpg; *.jpeg; *.bmp; *.webp")
        if (path != "" && !this._closed && this.ui == ui)
            this.ui.Update("ImagePath", "Text", path)
    }

    static _DefaultRegion() => Format("0,0,{},{}", A_ScreenWidth, A_ScreenHeight)

    _WriteRegion(text, source := "") {
        parts := StrSplit(text, ",")
        for i, field in YoloGui.Coords {
            ; 仅初始化及切换坐标系时刷新候选，拖动预览框只更新文本。
            if (!this.Live && source != "") {
                this._ComboPush(field, "ClearItems", "")
                for item in GetGuiVarReferences(GuiCoordinateCategory(field, source != "窗口"))
                    this._ComboPush(field, "AddItem", item)
            }
            value := parts.Has(i) ? Trim(parts[i]) : ""
            if (!this.Live && RegExMatch(value, "^\{([^{}]+)\}$", &ref))
                value := TranslateBuiltinVarReferences(value, true)
            this._ComboPush(field, "Text", value)
        }
    }

    _RegionText(state) {
        coords := []
        for field in YoloGui.Coords {
            value := Trim(state[field])
            if (this.Live) {
                if (value != "" && !IsInteger(value))
                    throw Error(GetLang("检测区域坐标无效。"))
                coords.Push(value)
                continue
            }
            ; Region 在执行时按 {变量名} 替换，兼容手填的裸变量名。
            if (RegExMatch(value, "^\{([^{}]+)\}$", &ref))
                value := Trim(ref[1])
            if (value != "" && !IsNumber(value))
                value := "{" GetBuiltinVarName(value) "}"
            coords.Push(value)
        }
        text := Format("{},{},{},{}", coords*)
        return text == ",,," ? "" : text
    }

    _WindowTarget() {
        info := ResolveEditorBindWindow(this.WindowBindingContext, this.ui.Query("WinInfo"))
        return this._previewOn ? this._preview.FindTargetWindow(info, false) : Yolo.WindowHandle(info)
    }

    _UpdatePosition(*) {
        if (this._closed || this._pickAction != "" || !IsObject(this.ui))
            return
        window := this._source == "窗口"
        if (this.Live) {
            if (window && this._previewOn && !this._preview.IsDragging())
                this._RefreshPreview()
            return
        }
        CoordMode("Mouse", "Screen")
        MouseGetPos(&x, &y)
        try {
            hwnd := window ? this._WindowTarget() : 0
            if (window && hwnd) {
                WinGetClientPos(&dx, &dy,,, hwnd)
                x -= dx, y -= dy
            }
            this.ui.Update(window ? "ClientPos" : "ScreenPos", "Text", window && !hwnd ? "—" : x "," y)
            if (window && this._previewOn && !this._preview.IsDragging())
                this._RefreshPreview()
        }
    }

    _TogglePreview(*) {
        if (this._previewOn)
            return this._StopPreview()
        this._preview := ScreenAreaPreview()
        this._previewOn := true
        this.ui.Update("BtnPreviewArea", "Tag", "1")
        this._RefreshPreview()
    }

    _RefreshPreview(*) {
        if (!this._previewOn || !IsObject(this.ui))
            return
        try {
            text := this._RegionText(this.ui.Query(YoloGui.Coords*))
            dx := dy := hwnd := 0
            if (this._source == "窗口") {
                hwnd := this._WindowTarget()
                if (!hwnd)
                    return this._preview.Hide()
                WinGetClientPos(&dx, &dy, &w, &h, hwnd)
                rect := Yolo.ParseRegion(text, w, h)
            } else
                rect := Yolo.ParseRegion(text)
            this._preview.Show(rect[1]+dx, rect[2]+dy, rect[3]-rect[1], rect[4]-rect[2],
                ObjBindMethod(this, "_SetCoords"), hwnd, this._source)
        } catch {
            this._preview.Hide()
        }
    }

    _StopPreview() {
        if (!this._previewOn)
            return
        this._previewOn := false
        this._preview.Hide()
        this._preview := ""
        if (IsObject(this.ui))
            try this.ui.Update("BtnPreviewArea", "Tag", "0")
    }

    _StopTracking() {
        if (IsObject(this._mouseTimer))
            SetTimer(this._mouseTimer, 0)
        this._mouseTimer := ""
        this._StopPreview()
    }

    _SetCoords(x1, y1, x2, y2) {
        this._WriteRegion(Format("{},{},{},{}", x1, y1, x2, y2))
        this._RefreshPreview()
    }

    _Pick(ui) {
        if (this.ui != ui || this._pickAction != "" || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        ; 标题栏点击可能尚未松开，按键状态异常时放弃本次拾取。
        if !KeyWait("LButton", "T0.5")
            return
        if (this.ui != ui || this._pickAction != "" || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        this._StopPreview()
        result := []
        action := (x1, y1, x2, y2) => result.Push(x1, y1, x2, y2)
        this._pickAction := action
        keys := []
        title := "ahk_id " this.Hwnd()
        failure := ""
        try {
            keys := WinHotkey.Register(["Escape"], this._CancelPick.Bind(this))
            WinHide(title)
            TogSelectArea(true, action)
            if (this.ui == ui && result.Length)
                this._ApplyPick(ui, result)
        } catch as e {
            failure := e.Message
        } finally {
            WinHotkey.UnregisterAll(keys)
            this._pickAction := ""
            if (this.ui == ui) {
                wasDetectingHidden := A_DetectHiddenWindows
                DetectHiddenWindows(true)
                try WinShow(title)
                finally DetectHiddenWindows(wasDetectingHidden)
                try WinActivate(title)
            }
        }
        if (this.ui == ui && failure != "")
            RmtDialog.Info(failure, GetLang(this.CmdKey), this.Hwnd())
    }

    _ApplyPick(ui, coords) {
        if (this._source == "窗口") {
            if (coords[1] == coords[3] || coords[2] == coords[4])
                return
            binding := ui.Query("WinInfo")
            autoBind := !this.Live && IsDefaultEditorWindow(binding)
            hwnd := autoBind ? SelectAreaState.startHwnd : Yolo.WindowHandle(ResolveEditorBindWindow(this.WindowBindingContext, binding))
            info := autoBind ? EditorPickedWindowInfo(hwnd) : ""
            if (!hwnd || (autoBind && info == ""))
                throw Error(GetLang("未找到目标窗口。"))
            WinGetClientPos(&x, &y, &w, &h, hwnd)
            coords := Yolo.ParseRegion(Format("{},{},{},{}", coords[1]-x, coords[2]-y, coords[3]-x, coords[4]-y), w, h)
            if (autoBind)
                ui.Update("WinInfo", "Text", info)
        }
        if (coords[1] != coords[3] && coords[2] != coords[4])
            this._SetCoords(coords*)
    }

    _CancelPick(*) {
        if (this._pickAction != "" && MainSoftData.SelectAreaAction == this._pickAction)
            TogSelectArea(false)
    }

    ; ---------- 窗口生命周期 ----------

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        if (this.Live) {
            YoloMonitor.Settings := this._ReadData()
            this._CloseWindow(false)
            YoloMonitor.Start()
            return
        }
        this.SaveData()
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this._CloseWindow()
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        ; 初始数据就绪后再创建分类行、更新显隐，关闭时不再启动追踪。
        this._batching := true
        try this._RefreshTargets(this.Data.Classes)
        finally this._flushBatch()
        if (this.ui != ui)
            return
        this._HideUnusedRows()
        if (this.ui != ui)
            return
        YoloGui.OpenEditors[this] := true
        this._mouseTimer := ObjBindMethod(this, "_UpdatePosition")
        SetTimer(this._mouseTimer, 120)
    }

    OnWindowClosing(state, ctrl, event) {
        if (YoloGui.OpenEditors.Has(this))
            YoloGui.OpenEditors.Delete(this)
        this._StopTracking()
        this._CancelPick()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
        if (this.Live && IsObject(YoloMonitor.Timer))
            SetTimer(YoloMonitor.Timer, -1)
    }

    _CloseWindow(resumeMonitor := true) {
        if (YoloGui.OpenEditors.Has(this))
            YoloGui.OpenEditors.Delete(this)
        this._StopTracking()
        this._CancelPick()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
        if (resumeMonitor && this.Live && IsObject(YoloMonitor.Timer))
            SetTimer(YoloMonitor.Timer, -1)
    }
}

; 工具窗口独立于宏，复用同一套检测参数，不写指令或变量。
class YoloMonitor {
    static DefaultInterval := 100
    static LastCount := -1
    static Settings := ""
    static Editor := ""
    static Badge := ""
    static Overlay := ""
    static Markers := ["不显示", "红框", "红框 + 相似度", "中心点"]
    static ScoreLabels := []
    static Timer := ""
    static Generation := 0

    static _SyncStatus() {
        try MyMainWin.ui.Update("StatusYoloMonitor", "IsChecked", IsObject(this.Timer) ? "True" : "False")
    }

    static Edit(*) {
        this._SyncStatus()
        if (IsObject(this.Editor) && !this.Editor._closed) {
            try WinActivate(this.Editor.Hwnd())
            return
        }
        if (!IsObject(this.Settings)) {
            this.Settings := YoloData()
            this.Settings.Region := YoloGui._DefaultRegion()
            this.Settings.MatchMode := "匹配所有"
            this.Settings.RefreshInterval := this.DefaultInterval
            this.Settings.LogCount := false
            this.Settings.TargetMarker := "红框"
        }
        if (IsObject(this.Timer)) {
            SetTimer(this.Timer, 0)
            this.Draw([])
            this._ShowCount(0)
        }
        this.Editor := YoloGui()
        this.Editor.Live := true
        this.Editor.ShowGui("")
    }

    static Start() {
        this.LastCount := -1
        ; 编辑后继续使用原浮窗，避免先取消勾选再建窗时，迟到的 Unchecked 停掉新任务。
        if (IsObject(this.Badge)) {
            if (IsObject(this.Timer))
                this._StartTimer()
            return
        }
        size := MacroStatusSettings.Normalize("StatusFloatSize", MainSoftData.StatusFloatSize)
        extent := size + 16
        UIMacroScreen.PrimarySize(&sw, &sh)
        dpi := UIMacroScreen.DpiAt(0, 0) / 96
        x := sw - Round((extent + 24) * dpi), y := Round(240 * dpi)
        coords := StrSplit(CfgRead(SettingFile, SettingSection, "YoloFloatPos", ""), "π")
        bounds := UIMacroScreen.VirtualRect()
        if (coords.Length == 2 && IsInteger(coords[1]) && IsInteger(coords[2])
            && coords[1] >= bounds.x && coords[1] < bounds.x + bounds.w
            && coords[2] >= bounds.y && coords[2] < bounds.y + bounds.h) {
            x := Integer(coords[1]), y := Integer(coords[2])
            dpi := UIMacroScreen.DpiAt(x, y) / 96
        }
        badge := XAMLHost(MonitorBallXaml("RMT YOLO Monitor", "YoloBall", GetLang("YOLO监视器"),
            size, x / dpi, y / dpi, this._Icon(size)))
        this.Badge := badge
        this.DisplayCount := 0
        badge.OnEvent("YoloBall", "BallDrag", (state, *) => this._Gesture(badge, state))
        badge.OnEvent("YoloBall", "PreviewMouseRightButtonDown", (*) => this.Badge == badge ? this.Stop() : "")
        badge.OnEvent("Window", "Closing", (*) => this._Closed(badge))
        badge.OnEvent("Window", "LoadedHwnd", (*) => this._Loaded(badge, x, y))
        badge.asyncCreate := true
        try badge.Show()
        catch {
            this.Stop()
            throw
        }
    }

    static _Loaded(badge, x, y) {
        if (this.Badge != badge || !badge.wpfHwnd)
            return
        UIMacroScreen.Move(badge.wpfHwnd, x, y)
        this._StartTimer()
    }

    static _StartTimer() {
        if (IsObject(this.Timer))
            SetTimer(this.Timer, 0)
        this.Generation++
        this.Timer := ObjBindMethod(this, "Tick", this.Generation)
        this._SyncStatus()
        SetTimer(this.Timer, -1)
    }

    static _Icon(size) {
        dot := Max(12, Round(size * 0.36))
        return '<Grid Width="' size '" Height="' size '" HorizontalAlignment="Center" VerticalAlignment="Center">'
            . MonitorFloatIconXaml(RmtPaths.Image("Soft\rabbitYolo.png"), Round(size * 0.72), "YoloMonitorIcon")
            . '<Border MinWidth="' dot '" Height="' dot '" CornerRadius="' dot / 2 '" Padding="3,0" '
            . 'HorizontalAlignment="Right" VerticalAlignment="Top" Background="#FFFFFF">'
            . '<Viewbox StretchDirection="DownOnly"><TextBlock Name="YoloCount" Text="0" FontWeight="Bold" '
            . 'FontSize="' Round(dot * 0.68) '" Foreground="#174A88"/></Viewbox></Border></Grid>'
    }

    static _Gesture(badge, state) {
        if (this.Badge != badge)
            return
        gesture := state.Get("BallDrag", "")
        if (gesture == "click")
            this.Edit()
        else if (RegExMatch(gesture, "^move\|(-?\d+),(-?\d+)$", &pos))
            CfgWrite(pos[1] "π" pos[2], SettingFile, SettingSection, "YoloFloatPos")
    }

    static _Closed(badge) {
        if (this.Badge == badge) {
            this.Badge := ""
            this.Stop()
        }
    }

    static _ShowCount(count) {
        if (this.DisplayCount != count) {
            this.Badge.Update("YoloCount", "Text", String(count))
            this.DisplayCount := count
        }
    }

    static Stop(*) {
        this.Generation++
        if (IsObject(this.Timer))
            SetTimer(this.Timer, 0)
        if (IsObject(this.Overlay))
            this.Overlay.Destroy()
        this.ScoreLabels := []
        badge := this.Badge
        this.Overlay := this.Badge := this.Timer := ""
        if (IsObject(badge))
            try badge.Update("Window", "Close", "")
        this._SyncStatus()
    }

    static Tick(generation) {
        if (generation != this.Generation)
            return
        started := A_TickCount
        try {
            if (IsObject(this.Editor) && !this.Editor._closed)
                return
            items := Yolo.Execute(this.Settings, (v) => v, () => generation != this.Generation, true)
            if (generation != this.Generation || (IsObject(this.Editor) && !this.Editor._closed))
                return
            this._ShowCount(items.Length)
            this._RecordCount(items.Length)
            this.Draw(items)
            SetTimer(this.Timer, -Max(1, this.Settings.RefreshInterval - (A_TickCount - started)))
        } catch as err {
            if (generation == this.Generation) {
                this.Stop()
                RmtDialog.Info(err.Message, GetLang("YOLO监视器"))
            }
        }
    }

    ; 只比较成功推理的结果，编辑时清空红框不算目标消失。
    static _RecordCount(count) {
        if (!this.Settings.LogCount || count == this.LastCount)
            return
        previous := this.LastCount
        this.LastCount := count
        if (previous >= 0)
            RMTLog(RMT_LV_INFO, "system", GetLang("YOLO监视器"), String(count), true)
    }

    ; 分数标签与框共用穿透窗口，复用控件并把标签范围并入窗口裁剪区。
    static _DrawScore(full, index, score, x, y, width) {
        w := Round(52 * A_ScreenDPI / 96), h := Round(20 * A_ScreenDPI / 96)
        x := Max(0, Min(x, width - w))
        y := y >= h ? y - h : Max(0, y)
        if (index > this.ScoreLabels.Length) {
            label := this.Overlay.AddText("Hidden Center +0x200 BackgroundB81414 cFFFFFF w" w " h" h)
            this.ScoreLabels.Push(label)
        }
        label := this.ScoreLabels[index]
        label.Move(x, y)
        label.Text := Round(score * 100) "%"
        label.Visible := true
        rect := DllCall("gdi32\CreateRectRgn", "Int", x, "Int", y, "Int", x+w, "Int", y+h, "Ptr")
        try DllCall("gdi32\CombineRgn", "Ptr", full, "Ptr", full, "Ptr", rect, "Int", 2)
        finally DeleteObject(rect)
    }

    static Draw(items) {
        ; 仅运行中的监视器绘制标记，编辑或停止后不接受迟到的结果。
        if (!items.Length || !IsObject(this.Timer) || !IsObject(this.Badge)
            || (IsObject(this.Editor) && !this.Editor._closed) || this.Settings.TargetMarker == "不显示") {
            if (IsObject(this.Overlay))
                this.Overlay.Hide()
            return
        }
        if (!IsObject(this.Overlay)) {
            this.Overlay := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale")
            this.Overlay.BackColor := "FF2020"
            this.Overlay.SetFont("s10 Bold", "Segoe UI")
            WinSetTransparent(255, this.Overlay.Hwnd)
            DllCall("SetWindowDisplayAffinity", "Ptr", this.Overlay.Hwnd, "UInt", 0x11)
        }
        left := SysGet(76), top := SysGet(77), width := SysGet(78)
        used := 0, radius := Round(3 * A_ScreenDPI / 96)
        full := DllCall("gdi32\CreateRectRgn", "Int", 0, "Int", 0, "Int", 0, "Int", 0, "Ptr")
        try {
            for item in items {
                box := item.box
                if (this.Settings.TargetMarker == "中心点") {
                    cx := Round((box[1] + box[3]) / 2) - left
                    cy := Round((box[2] + box[4]) / 2) - top
                    dot := DllCall("gdi32\CreateEllipticRgn", "Int", cx-radius, "Int", cy-radius,
                        "Int", cx+radius+1, "Int", cy+radius+1, "Ptr")
                    try DllCall("gdi32\CombineRgn", "Ptr", full, "Ptr", full, "Ptr", dot, "Int", 2)
                    finally DeleteObject(dot)
                    continue
                }
                x := Floor(box[1])-left, y := Floor(box[2])-top
                r := Ceil(box[3])-left, b := Ceil(box[4])-top
                outer := DllCall("gdi32\CreateRectRgn", "Int", x, "Int", y, "Int", r, "Int", b, "Ptr")
                inner := DllCall("gdi32\CreateRectRgn", "Int", x+2, "Int", y+2, "Int", r-2, "Int", b-2, "Ptr")
                try {
                    if (r-x > 4 && b-y > 4)
                        DllCall("gdi32\CombineRgn", "Ptr", outer, "Ptr", outer, "Ptr", inner, "Int", 4)
                    DllCall("gdi32\CombineRgn", "Ptr", full, "Ptr", full, "Ptr", outer, "Int", 2)
                } finally {
                    DeleteObject(inner)
                    DeleteObject(outer)
                }
                if (this.Settings.TargetMarker == "红框 + 相似度" && IsNumber(score := Yolo._Prop(item, "conf")) && score >= 0 && score <= 1)
                    this._DrawScore(full, ++used, score, x, y, width)
            }
            loop this.ScoreLabels.Length - used
                this.ScoreLabels[used + A_Index].Visible := false
            if (DllCall("SetWindowRgn", "Ptr", this.Overlay.Hwnd, "Ptr", full, "Int", 1))
                full := 0
            else
                throw OSError()
            this.Overlay.Show("NA x" left " y" top " w" width " h" SysGet(79))
        } finally {
            if (full)
                DeleteObject(full)
        }
    }
}
