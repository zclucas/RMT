#Requires AutoHotkey v2.0

; ============================================================
; YOLO 指令：数据类、全局模型库、DLL 门面
;
; 分层与语音那套一致：
;   - 推理内核在 Plugins/YOLO/dll（Rust + ONNX Runtime），只认 src/RMT_Yolo.h 的合同，
;     不知道宿主怎么用结果。
;   - 本文件是 AHK 侧唯一入口：截图、调 DLL、解析结果、写变量、按需点击。
;   - Gui/YoloGui.ahk 只负责改 YoloData，不碰 DLL。
;
; 任务（检测/分割/姿态/旋转框/分类/语义/深度）由模型元数据决定，指令里不选任务，
; 但**参数和输出跟着任务走**：分类没有框和点击，深度没有目标数量，
; 姿态要多一个关键点阈值和锚点。每项任务只写自己那几个字段。
; ============================================================

class YoloData {
    ModelName := ""       ; 未指定模型的旧指令继续读取原设置
    SerialStr := ""
    Source := "屏幕"
    WinInfo := ""
    MatchMode := ""        ; 旧指令保留全部结果，只操作首项
    SearchCount := 1
    SearchInterval := 1000
    TrueMacro := ""
    FalseMacro := ""
    MouseActionType := "无动作"
    Speed := 90
    ClickCount := 1
    CoordXName := ""
    CoordYName := ""
    AllSaveName := ""
    AllSort := "上下左右"
    ImagePath := ""
    Region := ""           ; x1,y1,x2,y2，留空取整个虚拟屏幕或窗口客户区

    ; --- detect / segment / pose / obb
    Iou := Yolo.DefaultIou
    ConfLevel := Format("{:.15g}", Yolo.DefaultConf)    ; 置信度阈值 0~1
    Classes := ""          ; 类别过滤：名称或序号，逗号分隔，空=全部
    TargetMode := "最高置信度"
    ActionType := "无动作"
    OffsetX := "0"
    OffsetY := "0"

    ; --- pose
    KeypointConf := "0.5"  ; 关键点可信阈值
    AnchorKpt := "-1"      ; 点击锚点用第几个关键点，-1=框中心

    ; --- segment / semantic
    MinMaskRatio := "0"    ; 实例分割：掩膜面积占比下限 0~1
    MinRatio := "0.005"    ; 语义分割：类别覆盖率下限 0~1

    ; --- classify
    TopK := "5"

    ; --- depth
    SampleX := ""          ; 采样点屏幕坐标，留空=用区域平均距离
    SampleY := ""

    ; --- 输出（按任务取用）
    CountVar := ""         ; detect/segment/pose/obb：命中数量
    ClassVar := ""         ; classify/semantic：类别名
    ConfVar := ""          ; classify：置信度
    RatioVar := ""         ; semantic：覆盖率
    DepthVar := ""         ; depth：距离
    ResultVar := ""        ; 完整结果 JSON
    ErrorVar := ""         ; 失败原因
}

; 全局模型库：所有配置共用一份，避免每条指令重复填路径。
class YoloModelStore {
    static Section := "Models"
    static TaskSection := "Tasks"
    static LabelSection := "TargetNames"
    static ScoreSection := "TrainingScores"

    ; 权重中的原始类别名不变。按模型映射到训练目录现名，不修改共享会话的元数据。
    static Labels(model) {
        value := CfgRead(this.File(), this.LabelSection, model, "")
        return value == "" ? Map() : JSON.parse(value)
    }

    static DisplayNames(names, labels) {
        if (!labels.Count || !(names is Array))
            return names
        result := []
        for name in names
            result.Push(labels.Get(String(name), name))
        return result
    }

    static ApplyLabels(raw, labels) {
        if (!labels.Count)
            return
        for field in ["items", "probs"] {
            for item in Yolo._Prop(raw, field, []) {
                if (item.HasOwnProp("name"))
                    item.name := labels.Get(String(item.name), item.name)
            }
        }
        if (raw.HasOwnProp("top1") && IsObject(raw.top1) && raw.top1.HasOwnProp("name"))
            raw.top1.name := labels.Get(String(raw.top1.name), raw.top1.name)
    }

    static File() {
        return RmtPaths.App("Setting\YoloModels.toml")
    }

    static BuiltInPath := "Plugins\YOLO\models\yolo26n.onnx"

    ; 旧版扩展可能已登记模型；同名自定义模型继续使用原路径。
    static BuiltInName() {
        name := "YOLO26n"
        loop {
            path := CfgRead(this.File(), this.Section, name, "")
            if (path == "" || RmtPaths.Resolve(RmtPaths.App(), path) = RmtPaths.App(this.BuiltInPath))
                return name
            name := "YOLO26n (RMT" (A_Index == 1 ? "" : " " A_Index) ")"
        }
    }

    static List() {
        names := []
        root := Cfg_Load(this.File())
        builtin := this.BuiltInName()
        if (root.Has(this.Section)) {
            for name, _ in root[this.Section]
                if (name != builtin)
                    names.Push(name)
        }
        if (FileExist(RmtPaths.App(this.BuiltInPath)))
            names.Push(builtin)
        return this._Sort(names)
    }

    static DefaultName(preferred) {
        if (preferred != "")
            return preferred
        if (FileExist(RmtPaths.App(this.BuiltInPath)))
            return this.BuiltInName()
        for name in this.List()
            if (FileExist(this.ResolvePath(name)))
                return name
        return ""
    }

    static EffectiveName(data := "") {
        model := Yolo._Prop(data, "ModelName")
        if (model != "")
            return model
        return this.DefaultName(CfgRead(SettingFile, SettingSection, "YoloModel", ""))
    }

    static Get(name) {
        if (name == this.BuiltInName())
            return this.BuiltInPath
        return CfgRead(this.File(), this.Section, name, "")
    }

    static Set(name, path) {
        CfgWrite(path, this.File(), this.Section, name)
    }

    static Delete(name) {
        CfgDelete(this.File(), this.Section, name)
        CfgDelete(this.File(), this.LabelSection, name)
        CfgDelete(this.File(), this.ScoreSection, name)
    }

    ; 任务名缓存：编辑器要靠它决定显示哪些参数，不能每次都去加载模型。
    static GetTask(name) {
        if (name == this.BuiltInName())
            return "detect"
        return CfgRead(this.File(), this.TaskSection, name, "")
    }

    static SetTask(name, task) {
        CfgWrite(task, this.File(), this.TaskSection, name)
    }

    ; 模型库里登记的是绝对路径或相对程序根目录的路径，这里统一成绝对路径。
    static ResolvePath(name) {
        path := Trim(this.Get(name))
        if (path == "")
            return ""
        return RmtPaths.Resolve(RmtPaths.App(), path)
    }

    static _Sort(names) {
        ; AHK 没有内置排序；模型数量很少，插入排序足够。
        loop names.Length - 1 {
            i := A_Index
            while (i >= 1 && StrCompare(names[i], names[i + 1], false) > 0) {
                tmp := names[i]
                names[i] := names[i + 1]
                names[i + 1] := tmp
                i--
            }
        }
        return names
    }
}

class Yolo {
    static DefaultConf := 0.4
    static DefaultIou := 0.8
    static DefaultMaxDet := 10
    static Sources := ["屏幕", "图片文件", "窗口"]
    static Matches := ["匹配一个", "匹配所有"]
    static ApiVersion := 2
    static _devices := []
    static _deviceIds := Map("自动", -1, "CPU", 0)
    static Devices {
        get {
            if (this._devices.Length)
                return this._devices
            choices := ["自动"]
            if (this.IsAvailable()) {
                for gpu in this._Adapters() {
                    label := "DirectML · " gpu.name
                    if (this._deviceIds.Has(label))
                        label .= " (" (gpu.id - 1000) ")"
                    choices.Push(label)
                    this._deviceIds[label] := gpu.id
                }
            }
            choices.Push("CPU")
            if (this._ready)
                this._devices := choices
            return choices
        }
    }

    static _Adapters() {
        ; 兼容没有设备枚举入口的旧版 v2 内核。
        module := DllCall("GetModuleHandle", "Str", "RMT_YOLO.dll", "Ptr")
        probe := DllCall("GetProcAddress", "Ptr", module, "AStr", "RMT_Yolo_Devices", "Ptr")
        if (!probe)
            return []
        size := DllCall(probe, "Ptr", 0, "Int", 0, "Cdecl Int")
        if (size <= 0)
            return []
        buf := Buffer(size, 0)
        if (DllCall(probe, "Ptr", buf, "Int", size, "Cdecl Int") <= 0)
            return []
        return JSON.parse(StrGet(buf, "UTF-8"), , false)
    }

    ; 自动和 CPU 不必在 Worker 启动时枚举显卡。换机后找不到已保存的显卡则改用自动。
    static Device(value) {
        if (value == "自动" || value == "CPU")
            return value
        for name in this.Devices
            if (name == value)
                return name
        return "自动"
    }

    static Actions := ["无动作", "左键单击", "左键双击", "右键单击"]
    static Targets := ["最高置信度", "最左", "最上", "面积最大"]

    ; 任务码 → 界面名。任务码来自内核 Info 的 task 字段。
    static Tasks := Map(
        "detect", "目标检测",
        "segment", "实例分割",
        "pose", "姿态估计",
        "obb", "旋转框",
        "classify", "图像分类",
        "semantic", "语义分割",
        "depth", "深度估计")

    static _models := Map() ; 文件路径 → 当前文件版本及各设备、阈值的会话

    ; 执行中的帧持有会话引用，导入或定时器刷新缓存时不能提前销毁句柄。
    class Session {
        __New(handle) {
            this.Handle := handle
        }

        __Delete() {
            if (DllCall("GetModuleHandle", "Str", "RMT_YOLO.dll", "Ptr"))
                DllCall("RMT_YOLO.dll\RMT_Yolo_Destroy", "Ptr", this.Handle, "Cdecl")
        }

        Info() {
            if (!this.HasOwnProp("Metadata"))
                this.Metadata := Yolo._ReadInfo(this.Handle)
            return this.Metadata
        }
    }
    static _ready := false
    static _dllError := ""     ; 加载失败原因（会话内只诊断一次）

    ; ---------- DLL 加载 ----------

    ; 内核目录与必需文件。文件校验（SelfCheck）与编辑器共用这一份清单，
    ; 免得三处各写一份、换架构或换运行库时漏改。
    static Dir() {
        return RmtPaths.App("Plugins\YOLO\" (A_PtrSize = 4 ? "x86" : "x64"))
    }

    ; 内核用 load-dynamic 找 onnxruntime.dll，两者必须同目录成套存在。
    static Files := ["RMT_YOLO.dll", "DirectML.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll"]

    ; 返回缺失文件的完整路径。只做文件系统判断，不碰界面（Worker 也 include 本文件）。
    static MissingFiles() {
        dir := this.Dir()
        missing := []
        for name in this.Files {
            path := RmtPaths.Join(dir, name)
            attrs := FileExist(path)
            usable := false
            if (attrs && !InStr(attrs, "D")) {
                try usable := FileGetSize(path) > 0
            }
            if (!usable)
                missing.Push(path)
        }
        return missing
    }

    ; 补齐文件后清掉一次性诊断，让下一次调用重新加载。
    static ResetDll() {
        this._devices := []
        this._deviceIds := Map("自动", -1, "CPU", 0)
        this._dllError := ""
        this._ready := false
    }

    ; 返回 "" 表示可用，否则返回失败原因。
    static EnsureDll() {
        if (this._ready)
            return ""
        if (this._dllError != "")
            return this._dllError
        if !DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandle", "Str", "kernel32.dll", "Ptr"),
            "AStr", "GetSystemTimePreciseAsFileTime", "Ptr")
            return Format(GetLang("当前 Windows 版本缺少 {} 所需的系统接口。"), "YOLO")
        ; 缺文件时一次报全，用户才知道要补几个，而不是补一个又撞下一个。
        missing := this.MissingFiles()
        if (missing.Length) {
            list := ""
            for path in missing
                list .= (list == "" ? "" : "、") path
            ; Worker 会跨下载任务复用，缺文件的结论只对本次检查有效。
            return Format(GetLang("YOLO 组件文件缺失：{}"), list)
        }
        if (DllCall("GetModuleHandle", "Str", "RMT_YOLO.dll", "Ptr")) {
            this._ready := true
            return ""
        }

        dir := this.Dir()
        main := RmtPaths.Join(dir, "RMT_YOLO.dll")

        ; 仅加载随包提供的依赖。内核按自身目录绑定 ORT，避免命中语音插件的 CPU 版。
        for name in ["DirectML.dll", "onnxruntime_providers_shared.dll", "onnxruntime.dll"]
            DllCall("LoadLibraryEx", "Str", RmtPaths.Join(dir, name), "Ptr", 0, "UInt", 8, "Ptr")
        if (!DllCall("LoadLibraryEx", "Str", main, "Ptr", 0, "UInt", 8, "Ptr")) {
            this._dllError := Format(GetLang("RMT_YOLO.dll 加载失败（错误码 {}），请确认运行库与其同目录"), A_LastError)
            return this._dllError
        }

        version := DllCall("RMT_YOLO.dll\RMT_Yolo_ApiVersion", "Cdecl Int")
        if (version != this.ApiVersion) {
            this._dllError := Format(GetLang("YOLO 内核版本不匹配（期望 {}，实际 {}），请重新安装 RMT"), this.ApiVersion, version)
            return this._dllError
        }
        this._ready := true
        return ""
    }

    static IsAvailable() {
        return this.EnsureDll() == ""
    }

    ; ---------- 句柄与模型信息 ----------

    ; 导入先复制再替换，时间与大小可能完全相同。常驻进程还需比较文件标识。
    static _ModelStamp(path) {
        file := DllCall("CreateFileW", "Str", path, "UInt", 0, "UInt", 7, "Ptr", 0,
            "UInt", 3, "UInt", 0, "Ptr", 0, "Ptr")
        if (file == -1)
            throw OSError()
        try {
            info := Buffer(52)
            if (!DllCall("GetFileInformationByHandle", "Ptr", file, "Ptr", info))
                throw OSError()
            return NumGet(info, 28, "UInt") "|" NumGet(info, 44, "Int64") "|"
                . NumGet(info, 20, "Int64") "|" NumGet(info, 32, "Int64")
        } finally DllCall("CloseHandle", "Ptr", file)
    }

    static _Session(path, device, iou) {
        reason := this.EnsureDll()
        if (reason != "")
            throw Error(reason)
        stamp := this._ModelStamp(path)
        if (!this._models.Has(path) || this._models[path].Stamp != stamp)
            this._models[path] := {Stamp:stamp, Sessions:Map()}
        sessions := this._models[path].Sessions
        key := device "|" iou
        if (sessions.Has(key))
            return sessions[key]

        deviceId := this._deviceIds[this.Device(device)]
        handle := 0
        ; 已发布的 v2 内核把 0 当作默认值，传入极小正数以兼容旧版。
        rc := DllCall("RMT_YOLO.dll\RMT_Yolo_Create", "WStr", path, "Int", deviceId,
            "Float", iou == 0 ? 1.0e-30 : iou, "Ptr*", &handle, "Cdecl Int")
        if (rc != 0 || !handle)
            throw Error(Format(GetLang("模型加载失败（{}）：{}"), rc, path))

        return sessions[key] := this.Session(handle)
    }

    static Acquire(path, device, iou := unset) {
        return this._Session(path, device, iou ?? Number(this.DefaultIou)).Handle
    }

    static Info(path, device, iou := unset) {
        return this._Session(path, device, iou ?? Number(this.DefaultIou)).Info()
    }

    ; 编辑器与推理使用同一模型及设备，复用已有的元数据和模型句柄。
    static ConfiguredInfo(path, data) {
        device := this.Device(CfgRead(SettingFile, SettingSection, "YoloDevice", "自动"))
        return this.Info(path, device, this.CommandIou(data))
    }

    ; 读元数据。句柄由调用方负责生命周期。
    static _ReadInfo(handle) {
        size := DllCall("RMT_YOLO.dll\RMT_Yolo_Info", "Ptr", handle, "Ptr", 0, "Int", 0, "Cdecl Int")
        if (size <= 0)
            throw Error(GetLang("读取模型信息失败。"))
        buf := Buffer(size + 1, 0)
        if (DllCall("RMT_YOLO.dll\RMT_Yolo_Info", "Ptr", handle, "Ptr", buf, "Int", buf.Size, "Cdecl Int") < 0)
            throw Error(GetLang("读取模型信息失败。"))
        return JSON.parse(StrGet(buf, "UTF-8"), , false)
    }

    ; 释放全部句柄。模型常驻内存，程序退出或切换配置时调用。
    static ReleaseAll() {
        this._models := Map()
    }

    ; ---------- 任务探测 ----------

    ; 模型对应的任务码；读不到返回 ""。
    ; 先查模型库里的缓存，避免每次打开编辑器都加载一遍模型。
    static TaskOf(modelName) {
        modelName := Trim(String(modelName))
        if (modelName == "")
            return ""
        cached := YoloModelStore.GetTask(modelName)
        if (cached != "")
            return cached
        path := YoloModelStore.ResolvePath(modelName)
        if (path == "")
            return ""
        task := this.ProbeTask(path)
        if (task != "")
            YoloModelStore.SetTask(modelName, task)
        return task
    }

    ; 真正去加载模型读元数据。贵，只在登记模型或首次执行时调用。
    ; 用一个临时句柄读，读完立刻释放：探测用的设备/阈值未必是执行时的那套，
    ; 留在缓存里只会白占一份模型内存。
    static ProbeTask(path, &names := unset) {
        if (!FileExist(path) || !this.IsAvailable())
            return ""
        handle := 0
        rc := DllCall("RMT_YOLO.dll\RMT_Yolo_Create", "WStr", path, "Int", 0,
            "Float", this.DefaultIou, "Ptr*", &handle, "Cdecl Int")
        if (rc != 0 || !handle)
            return ""
        try {
            info := this._ReadInfo(handle)
            names := this._Prop(info, "names", [])
        } catch as e {
            try RMTLogDiag("YOLO", "读取模型信息失败: " e.Message)
            return ""
        } finally {
            DllCall("RMT_YOLO.dll\RMT_Yolo_Destroy", "Ptr", handle, "Cdecl")
        }
        return this._Prop(info, "task", "")
    }

    ; ---------- 执行 ----------

    static WindowHandle(info) {
        for hwnd in GetHwndList(info, false)
            if (hwnd && WinExist("ahk_id " hwnd) && WinGetMinMax(hwnd) != -1)
                return hwnd
        return 0
    }

    static Execute(data, resolve, cancelled, live := false) {
        reason := this.EnsureDll()
        if (reason != "")
            throw Error(reason)

        modelName := YoloModelStore.EffectiveName(data)
        if (modelName == "")
            throw Error(GetLang("请先安装并选择 YOLO 模型。"))
        path := YoloModelStore.ResolvePath(modelName)
        if (path == "")
            throw Error(Format(GetLang("模型「{}」不在模型库中，请重新选择。"), modelName))
        if !FileExist(path)
            throw Error(Format(GetLang("模型文件不存在：{}"), path))

        device := this.Device(CfgRead(SettingFile, SettingSection, "YoloDevice", "自动"))
        iou := this.CommandIou(data)
        session := this._Session(path, device, iou)
        info := session.Info()
        task := this._Prop(info, "task", "")
        if (task == "")
            task := "detect"

        source := data.HasOwnProp("Source") ? CurrentCommandChoice(resolve(data.Source), this.Sources) : "屏幕"
        hwnd := 0
        imagePath := ""
        if (source == "图片文件") {
            imagePath := RmtPaths.Native(Trim(resolve(data.ImagePath)))
            if (imagePath == "" || !FileExist(imagePath))
                throw Error(GetLang("检测图片文件不存在：") imagePath)
            if (CurrentCommandChoice(data.ActionType, this.Actions) != "无动作")
                throw Error(GetLang("图片文件检测不能点击屏幕，请将找到后设为无动作。"))
            size := GetImageSize(imagePath)
            region := [0, 0, size[1], size[2]]
        } else if (source == "窗口") {
            hwnd := this.WindowHandle(data.WinInfo)
            if (!hwnd) {
                if (live)
                    return []
                throw Error(GetLang("未找到目标窗口。"))
            }
            WinGetClientPos(,, &w, &h, hwnd)
            region := this.ParseRegion(resolve(data.Region), w, h)
        } else
            region := this.ParseRegion(resolve(data.Region))
        opts := this.BuildOptions(task, data, resolve, region)
        opts.iou := iou
        labels := YoloModelStore.Labels(modelName)
        opts.names := YoloModelStore.DisplayNames(this._Prop(info, "names", []), labels)

        if (cancelled())
            return ""

        opts.hwnd := hwnd
        opts.cancelled := cancelled
        raw := this.RunFrame(session.Handle, region, opts, imagePath, hwnd)
        YoloModelStore.ApplyLabels(raw, labels)
        raw.coordinateSpace := hwnd ? "client" : imagePath == "" ? "screen" : "image"
        if (live) {
            if (task == "depth" || task == "classify")
                throw Error(GetLang("实时识别需要能输出目标框的模型。"))
            items := this.PrepareItems(raw, data, resolve, region, task, opts)
            if (hwnd) {
                if (!WinExist("ahk_id " hwnd) || WinGetMinMax(hwnd) == -1)
                    return []
                WinGetClientPos(&dx, &dy,,, hwnd)
                this.ShiftItems(items, dx, dy)
            }
            return items
        }
        if (cancelled())
            return ""

        return this.BuildOutcome(task, raw, data, resolve, region, opts)
    }

    static CommandIou(data) {
        value := this._Prop(data, "Iou")
        return IsNumber(value) && value >= 0 && value <= 1 ? Number(value) : this.DefaultIou
    }

    static ConfiguredMaxDet() {
        value := CfgRead(SettingFile, SettingSection, "YoloMaxDet", this.DefaultMaxDet)
        return IsInteger(value) ? Max(1, Min(100, Integer(value))) : this.DefaultMaxDet
    }

    ; 截屏 → 推理 → 解析。输入区域是屏幕坐标，内核拿到的是区域内的图。
    static RunFrame(handle, region, opts, imagePath := "", hwnd := 0) {
        x := region[1], y := region[2]
        width := region[3] - region[1], height := region[4] - region[2]
        if (width <= 0 || height <= 0)
            throw Error(GetLang("检测区域无效。"))

        if (hwnd) {
            client := Gdip_BitmapFromHWND(hwnd, true)
            if (!client)
                throw Error(GetLang("屏幕截图失败。"))
            try pBitmap := Gdip_CloneBitmapArea(client, x, y, width, height)
            finally Gdip_DisposeImage(client)
        } else
            pBitmap := imagePath == "" ? Gdip_BitmapFromScreen(Format("{}|{}|{}|{}", x, y, width, height)) : Gdip_CreateBitmapFromFile(imagePath)
        if (!pBitmap)
            throw Error(GetLang(imagePath == "" ? "屏幕截图失败。" : "读取检测图片失败。"))

        stride := 0, scan0 := 0, bitmapData := 0
        locked := false
        try {
            if (Gdip_LockBits(pBitmap, 0, 0, width, height, &stride, &scan0, &bitmapData) != 0)
                throw Error(GetLang("读取截图数据失败。"))
            locked := true

            ; 布局见 RMT_Yolo.h：10 个 4 字节字段，共 40。
            options := Buffer(40, 0)
            NumPut("Int", 40, options, 0)              ; structSize
            NumPut("Float", opts.conf, options, 4)
            ; 先取内核候选，避免其他类别和重复框提前占用用户的目标名额。
            NumPut("Int", 300, options, 8)
            NumPut("Int", opts.topK, options, 12)
            NumPut("Float", opts.keypointConf, options, 16)
            NumPut("Float", opts.minMaskRatio, options, 20)
            NumPut("Int", opts.anchorKpt, options, 24)
            NumPut("Int", opts.sampleX, options, 28)
            NumPut("Int", opts.sampleY, options, 32)
            NumPut("Int", 0, options, 36)

            ; 300 个目标的 JSON 约 60KB，1MB 足够；真不够时按返回值扩容重试一次。
            capacity := 1 << 20
            loop 2 {
                buf := Buffer(capacity, 0)
                rc := DllCall("RMT_YOLO.dll\RMT_Yolo_Run", "Ptr", handle, "Ptr", scan0,
                    "Int", width, "Int", height, "Int", stride, "Ptr", options,
                    "Ptr", buf, "Int", buf.Size, "Cdecl Int")
                if (rc >= 0)
                    return JSON.parse(StrGet(buf, "UTF-8"), , false)
                if (rc != -4)
                    throw Error(Format(GetLang("YOLO 推理失败（{}）"), rc))
                capacity *= 8
            }
            throw Error(GetLang("YOLO 推理结果过大。"))
        } finally {
            if (locked)
                Gdip_UnlockBits(pBitmap, &bitmapData)
            Gdip_DisposeImage(pBitmap)
        }
    }

    ; ---------- 参数 ----------

    ; 只填当前任务用得上的那几项，其余留 0 / -1 让内核取默认值。
    static BuildOptions(task, data, resolve, region) {
        opts := {conf: this.DefaultConf, topK: 5, keypointConf: 0.5,
            minMaskRatio: 0.0, anchorKpt: -1, sampleX: -1, sampleY: -1}

        if (task == "depth") {
            point := this.ParsePoint(resolve(data.SampleX), resolve(data.SampleY), region)
            if (point[1] >= 0) {
                opts.sampleX := point[1]
                opts.sampleY := point[2]
            }
            return opts
        }
        if (task == "semantic") {
            opts.minMaskRatio := this.ParseRatio(resolve(data.MinRatio),
                GetLang("比例须为 0~1 之间的数字。"))
            return opts
        }

        opts.conf := this.ParseConf(resolve(data.ConfLevel))

        if (task == "classify") {
            opts.topK := this.ParseInt(resolve(data.TopK), 5, 1, 20,
                GetLang("Top-K 须为 1~20 的整数。"))
            return opts
        }

        opts.maxDet := this.ConfiguredMaxDet()

        if (task == "pose") {
            opts.keypointConf := this.ParseRatio(resolve(data.KeypointConf),
                GetLang("关键点阈值须为 0~1 之间的数字。"))
            opts.anchorKpt := this.ParseInt(resolve(data.AnchorKpt), -1, -1, 100,
                GetLang("点击锚点须为不小于 -1 的整数。"))
        } else if (task == "segment") {
            opts.minMaskRatio := this.ParseRatio(resolve(data.MinMaskRatio),
                GetLang("比例须为 0~1 之间的数字。"))
        }
        return opts
    }

    ; ---------- 结果 ----------

    ; 把内核的原始 JSON 变成“该任务要写的那几个变量”。
    static BuildOutcome(task, raw, data, resolve, region, opts) {
        out := {task: task, points: [], hwnd: this._Prop(opts, "hwnd", 0), count: "", name: "", conf: "", ratio: "", depth: "", result: ""}

        switch task {
            case "classify":
                list := this._Prop(raw, "probs", [])
                rules := this.ParseClasses(resolve(data.Classes), this._Prop(opts, "names", []))
                if (rules.Length && IsObject(list)) {
                    filtered := []
                    for item in list
                        if (this.MatchClass(item, rules))
                            filtered.Push(item)
                    list := raw.probs := filtered
                    raw.top1 := list.Length ? list[1] : ""
                }
                if (IsObject(list) && list.Length) {
                    out.name := this._Prop(list[1], "name", "")
                    out.conf := this.ToText(this._Prop(list[1], "conf", ""))
                }
                out.result := JSON.stringify(raw, 0)
            case "depth":
                depth := this._Prop(raw, "depth", "")
                if (!IsObject(depth))
                    throw Error(GetLang("深度模型没有返回距离数据。"))
                if (opts.sampleX >= 0) {
                    value := this._Prop(depth, "point", "")
                    if (value == "")
                        throw Error(GetLang("采样点超出检测区域，或该点没有有效深度。"))
                    out.depth := this.ToText(value)
                } else {
                    out.depth := this.ToText(this._Prop(depth, "mean", ""))
                }
                out.result := JSON.stringify(raw, 0)
            case "semantic":
                items := this.PrepareItems(raw, data, resolve, region, task, opts)
                out.count := items.Length
                if (items.Length) {
                    out.name := this._Prop(items[1], "name", "")
                    out.ratio := this.ToText(this._Prop(items[1], "ratio", ""))
                    this.ApplyActions(items, data, resolve, opts)
                }
                out.result := JSON.stringify(raw, 0)
            default:
                items := this.PrepareItems(raw, data, resolve, region, task, opts)
                out.count := items.Length
                out.result := JSON.stringify(raw, 0)
                this.ApplyActions(items, data, resolve, opts)
        }
        if (IsSet(items)) {
            for item in items {
                anchor := this._Prop(item, "anchor")
                if (IsObject(anchor) && anchor.Length >= 2)
                    out.points.Push([Round(anchor[1]), Round(anchor[2])])
                else if (item.HasProp("cx") && item.HasProp("cy"))
                    out.points.Push([Round(item.cx), Round(item.cy)])
            }
        }
        return out
    }

    static OutputFields(task) {
        switch task {
            case "detect", "segment", "pose", "obb": fields := ["CountVar"]
            case "classify": fields := ["ClassVar", "ConfVar"]
            case "semantic": fields := ["ClassVar", "RatioVar", "CountVar"]
            case "depth": fields := ["DepthVar"]
            default: fields := ["CountVar", "ClassVar", "ConfVar", "RatioVar", "DepthVar"]
        }
        fields.Push("ResultVar", "ErrorVar")
        return fields
    }

    ; JSON 里的双精度直接转字符串会变成 0.67720000000000002，写进变量很难看。
    static ToText(value) {
        if (!IsNumber(value))
            return String(value)
        return String(Round(value, 4))
    }

    ; 类别过滤 + 排序 + 坐标换算。byRatio 为真时按覆盖率排（语义分割没有置信度）。
    static PrepareItems(raw, data, resolve, region, task, opts) {
        byRatio := task == "semantic"
        source := this._Prop(raw, "items", [])
        if (!IsObject(source))
            return []
        items := []

        one := this._Prop(data, "MatchMode") == "匹配一个" && this._Prop(data, "Source") != "图片文件"
        rules := this.ParseClasses(resolve(data.Classes), this._Prop(opts, "names", []))
        for item in source {
            if (rules.Length && !this.MatchClass(item, rules))
                continue
            ; 内核按置信度降序返回。端到端模型可能跳过 NMS，在这里补齐同类框去重。
            ; 旋转框沿用内核的旋转 IoU，不能拿外接矩形替代。
            if (!byRatio && task != "obb" && opts.iou < 1 && this.OverlapsKept(item, items, opts.iou))
                continue
            items.Push(item)
            if (!byRatio && !one && items.Length >= opts.maxDet)
                break
        }

        if (byRatio) {
            items := this._SortBy(items, "ratio", true)
        } else {
            switch CurrentCommandChoice(data.TargetMode, this.Targets) {
                case "最左": items := this._SortBy(items, "cx", false)
                case "最上": items := this._SortBy(items, "cy", false)
                case "面积最大": items := this._SortBy(items, "_area", true)
                default: items := this._SortBy(items, "conf", true)
            }
        }

        ; 先在所有候选中择优，避免只在置信度最高的几个框中找最左目标。
        if (one && items.Length > 1)
            items.Length := 1
        this.ShiftItems(items, region[1], region[2])
        raw.items := items
        raw.count := items.Length
        return items
    }

    static OverlapsKept(item, kept, threshold) {
        a := item.box
        for prior in kept {
            if (prior.cls != item.cls)
                continue
            b := prior.box
            w := Min(a[3], b[3]) - Max(a[1], b[1])
            if (w <= 0)
                continue
            h := Min(a[4], b[4]) - Max(a[2], b[2])
            if (h <= 0)
                continue
            intersection := w * h
            union := (a[3] - a[1]) * (a[4] - a[2]) + (b[3] - b[1]) * (b[4] - b[2]) - intersection
            if (intersection > threshold * union)
                return true
        }
        return false
    }

    static ClassToken(name, id) {
        if (RegExMatch(name, "[,，{}]"))
            return "@id:" id
        return IsNumber(name) || RegExMatch(name, "^@(id|name):") ? "@name:" name : name
    }

    static ParseClasses(text, names := []) {
        rules := []
        text := Trim(text)
        if (text == "")
            return rules
        for part in StrSplit(text, [",", "，"]) {
            part := Trim(part)
            if (part == "")
                continue
            ; 旧指令的数字优先匹配实际名称，模型中没有同名目标时仍按序号处理。
            if (IsNumber(part) && names is Array) {
                for name in names {
                    if (String(name) == part) {
                        part := "@name:" part
                        break
                    }
                }
            }
            rules.Push(part)
        }
        return rules
    }

    static MatchClass(item, rules) {
        name := this._Prop(item, "name", "")
        cls := this._Prop(item, "cls", "")
        for rule in rules {
            if (SubStr(rule, 1, 6) == "@name:") {
                if (SubStr(rule, 7) == String(name))
                    return true
            } else if (SubStr(rule, 1, 4) == "@id:") {
                if (SubStr(rule, 5) == String(cls))
                    return true
            } else if (rule = String(name) || rule = String(cls))
                return true
        }
        return false
    }

    ; 区域内坐标转为屏幕或窗口客户区坐标。
    static ShiftItems(items, dx, dy) {
        if (!IsObject(items) || (dx == 0 && dy == 0))
            return
        for item in items {
            if (!IsObject(item))
                continue
            box := this._Prop(item, "box", "")
            if (IsObject(box) && box.Length >= 4) {
                box[1] += dx
                box[2] += dy
                box[3] += dx
                box[4] += dy
            }
            for pair in [["cx", dx], ["cy", dy]] {
                if (item.HasProp(pair[1]) && IsNumber(item.%pair[1]%))
                    item.%pair[1]% := item.%pair[1]% + pair[2]
            }
            anchor := this._Prop(item, "anchor", "")
            if (IsObject(anchor) && anchor.Length >= 2) {
                anchor[1] += dx
                anchor[2] += dy
            }
            keypoints := this._Prop(item, "keypoints", "")
            if (IsObject(keypoints)) {
                for point in keypoints {
                    if (IsObject(point) && point.Length >= 2) {
                        point[1] += dx
                        point[2] += dy
                    }
                }
            }
        }
    }

    static _SortBy(items, field, descending) {
        ; 插入排序：目标数量级在几十到几百，且结果进来时已按置信度排过，接近有序。
        loop items.Length - 1 {
            i := A_Index
            while (i >= 1 && this._Before(items[i + 1], items[i], field, descending)) {
                tmp := items[i]
                items[i] := items[i + 1]
                items[i + 1] := tmp
                i--
            }
        }
        return items
    }

    static _Before(left, right, field, descending) {
        a := this._FieldValue(left, field)
        b := this._FieldValue(right, field)
        return descending ? (a > b) : (a < b)
    }

    static _FieldValue(item, field) {
        if (field = "_area") {
            w := this._Prop(item, "w", 0)
            h := this._Prop(item, "h", 0)
            return (IsNumber(w) ? w : 0) * (IsNumber(h) ? h : 0)
        }
        value := this._Prop(item, field, 0)
        return IsNumber(value) ? value : 0
    }

    ; 优先用内核给的 anchor（姿态是选定的关键点，语义分割是重心），没有才退回框中心。
    static ApplyActions(items, data, resolve, opts) {
        if (CurrentCommandChoice(data.ActionType, this.Actions) == "无动作")
            return
        cancelled := this._Prop(opts, "cancelled")
        for item in items {
            if (cancelled && cancelled())
                break
            this.ClickTarget(item, data, resolve, this._Prop(opts, "hwnd", 0))
            if (this._Prop(data, "MatchMode") != "匹配所有")
                break
        }
    }

    static ClickTarget(item, data, resolve, hwnd := 0) {
        x := "", y := ""
        anchor := this._Prop(item, "anchor", "")
        if (IsObject(anchor) && anchor.Length >= 2) {
            x := anchor[1], y := anchor[2]
        } else {
            x := this._Prop(item, "cx", ""), y := this._Prop(item, "cy", "")
        }
        if (!IsNumber(x) || !IsNumber(y))
            return

        offsetX := this._IntOr(resolve(data.OffsetX), 0)
        offsetY := this._IntOr(resolve(data.OffsetY), 0)
        x := Round(x) + offsetX, y := Round(y) + offsetY
        if (hwnd) {
            action := CurrentCommandChoice(data.ActionType, this.Actions)
            ControlClick("x" x " y" y, "ahk_id " hwnd,, action == "右键单击" ? "Right" : "Left",
                action == "左键双击" ? 2 : 1, "NA Pos")
            return
        }
        MouseMove(x, y, 0)
        switch CurrentCommandChoice(data.ActionType, this.Actions) {
            case "左键单击": Click
            case "左键双击": Click 2
            case "右键单击": Click "Right"
        }
    }

    ; ---------- 参数解析 ----------

    static ParseConf(text) {
        text := Trim(String(text))
        if (text == "")
            return this.DefaultConf
        if (!IsNumber(text))
            throw Error(GetLang("置信度须为 0~1 之间的数字。"))
        value := Float(text)
        if (value > 1 && value <= 100)
            value /= 100          ; 允许填 50 表示 50%
        if (value <= 0 || value > 1)
            throw Error(GetLang("置信度须为 0~1 之间的数字。"))
        return value
    }

    ; 0~1 的比例，允许填百分数；空值按 fallback 处理。
    static ParseRatio(text, message) {
        text := Trim(String(text))
        if (text == "")
            return 0.0
        if (!IsNumber(text))
            throw Error(message)
        value := Float(text)
        if (value > 1 && value <= 100)
            value /= 100
        if (value < 0 || value > 1)
            throw Error(message)
        return value
    }

    static ParseInt(text, fallback, min, max, message) {
        text := Trim(String(text))
        if (text == "")
            return fallback
        if (!IsInteger(text))
            throw Error(message)
        value := Integer(text)
        if (value < min || value > max)
            throw Error(message)
        return value
    }

    ; 采样点：屏幕坐标 → 检测区域内的像素坐标。两个都留空表示不采样。
    static ParsePoint(xText, yText, region) {
        xText := Trim(String(xText)), yText := Trim(String(yText))
        if (xText == "" && yText == "")
            return [-1, -1]
        if (!IsInteger(xText) || !IsInteger(yText))
            throw Error(GetLang("采样点须为 X、Y 两个整数。"))
        x := Integer(xText) - region[1]
        y := Integer(yText) - region[2]
        if (x < 0 || y < 0 || x >= region[3] - region[1] || y >= region[4] - region[2])
            throw Error(GetLang("采样点不在检测区域内。"))
        return [x, y]
    }

    ; 空表示整个虚拟桌面或窗口客户区；否则是 "x1,y1,x2,y2"，超屏部分会被夹到屏幕内。
    static ParseRegion(text, w := unset, h := unset, allowVariables := false) {
        text := Trim(String(text))
        left := IsSet(w) ? 0 : SysGet(76), top := IsSet(h) ? 0 : SysGet(77)
        right := IsSet(w) ? w : left + SysGet(78), bottom := IsSet(h) ? h : top + SysGet(79)
        if (text == "")
            return [left, top, right, bottom]

        coords := StrSplit(text, ",")
        if (coords.Length != 4)
            throw Error(GetLang("请先框选检测区域。"))
        for i, coord in coords {
            ; 编辑时用可用边界代替未知坐标，仍检查其余数值。运行时必须全部解析为整数。
            if (allowVariables && RegExMatch(Trim(coord), "^\{[^{}\r\n]+\}$")) {
                coords[i] := [left, top, right, bottom][i]
                continue
            }
            if (!IsInteger(Trim(coord)))
                throw Error(GetLang("检测区域坐标无效。"))
            coords[i] := Integer(Trim(coord))
        }
        if (coords[3] <= coords[1] || coords[4] <= coords[2])
            throw Error(GetLang("检测区域坐标无效。"))
        if (coords[1] >= right || coords[2] >= bottom || coords[3] <= left || coords[4] <= top)
            throw Error(GetLang("检测区域无效。"))
        return [
            Max(coords[1], left), Max(coords[2], top),
            Min(coords[3], right), Min(coords[4], bottom)
        ]
    }

    ; ---------- 杂项 ----------

    static _Prop(obj, name, default := "") {
        if (!IsObject(obj))
            return default
        if (obj is Map)
            return obj.Has(name) ? obj[name] : default
        return obj.HasProp(name) ? obj.%name% : default
    }

    static _IntOr(text, fallback) {
        text := Trim(String(text))
        return IsInteger(text) ? Integer(text) : fallback
    }
}

OnYolo(tableItem, cmd, index) {
    data := GetMacroCMDData(StrSplit(cmd, "_")[1])
    cancelled := () => tableItem.Items[index].Killed
    if (cancelled())
        return

    if (data.Source == "窗口") {
        data := data.Clone()
        data.WinInfo := ResolveBindWindow(tableItem, index, data.WinInfo)
    }
    all := data.Source != "图片文件" && data.MatchMode == "匹配所有"
    if (all && data.AllSaveName != "")
        MySetGlobalArray(data.AllSaveName, [])
    timing := Yolo._Prop(tableItem, "ImageSearchTestTiming")
    measure := IsObject(timing) && timing.SerialStr == data.SerialStr
    ; 无限搜索每次只运行一轮，通过宏队列重试，允许暂停和终止。
    attempts := data.SearchCount == -1 ? 1 : Max(1, Integer(data.SearchCount))
    loop attempts {
        WaitIfPaused(tableItem, index)
        if (cancelled())
            return
        if (measure) {
            started := 0
            DllCall("QueryPerformanceCounter", "Int64*", &started)
        }
        try out := Yolo.Execute(data, (text) => GetReplaceVarText(tableItem, index, text), cancelled)
        catch as e {
            if (!cancelled())
                SaveYoloResult(data, "", e.Message)
            return
        }
        if (cancelled() || !IsObject(out))
            return
        found := out.task == "classify" ? out.name != "" : out.task == "depth" ? out.depth != "" : out.count > 0
        if (measure) {
            ended := 0
            DllCall("QueryPerformanceCounter", "Int64*", &ended)
            timing.Ticks += ended - started
            timing.Count++
            timing.Succeeded := found
        }
        if (found)
            break
        if (A_Index < attempts || data.SearchCount == -1) {
            InterruptibleSleep(tableItem, index, RandomizeDurationByPercent(data.SearchInterval, MainSoftData.PreIntervalFloat))
            if (cancelled())
                return
            if (data.SearchCount == -1)
                return [cmd]
        }
    }
    SaveYoloResult(data, out, "")
    if (found && data.Source != "图片文件" && out.points.Length) {
        if (all) {
            if (data.AllSaveName != "")
                MySetGlobalArray(data.AllSaveName, SearchAllSort(out.points, data.AllSort))
        } else {
            point := out.points[1]
            if (data.CoordXName != "" && data.CoordYName != "")
                MySetGlobalVariable([data.CoordXName, data.CoordYName], point, false)
            if (data.MouseActionType != "无动作" && !cancelled()) {
                CoordMode("Mouse", "Screen")
                SendMode("Event")
                point := [RandomizeValueByOffset(point[1], MainSoftData.CoordXFloat),
                    RandomizeValueByOffset(point[2], MainSoftData.CoordYFloat)]
                DoMouseAction(tableItem, data, index, point, out.hwnd, data.Speed, !!out.hwnd)
            }
        }
    }
    field := found ? "TrueMacro" : "FalseMacro"
    if (!cancelled() && data.%field% != "" && !TryInterceptDebugBranch("Search", field, "", -1))
        RunMacroBodyOnce(tableItem, data.%field%, index)
}

RegisterYoloVars(data) {
    if (data.Source != "图片文件") {
        if (data.MatchMode == "匹配所有" && data.AllSaveName != "")
            MySoftData.GlobalArrMap[data.AllSaveName] := true
        if (data.MatchMode == "匹配一个" && data.CoordXName != "" && data.CoordYName != "") {
            MySoftData.GlobalVariMap[data.CoordXName] := true
            MySoftData.GlobalVariMap[data.CoordYName] := true
        }
    }
    for field in Yolo.OutputFields(CommandYoloTask(data)) {
        name := data.%field%
        if (name != "")
            MySoftData.GlobalVariMap[name] := true
    }
}

SaveYoloResult(data, out, failure) {
    if (!IsObject(out))
        out := {count: "", name: "", conf: "", ratio: "", depth: "", result: ""}

    names := []
    values := []
    task := out.HasOwnProp("task") ? out.task : CommandYoloTask(data)
    resultFields := Map("CountVar", "count", "ClassVar", "name", "ConfVar", "conf", "RatioVar", "ratio", "DepthVar", "depth", "ResultVar", "result")
    for field in Yolo.OutputFields(task) {
        if (data.%field% == "")
            continue
        names.Push(data.%field%)
        values.Push(field == "ErrorVar" ? failure : out.%resultFields[field]%)
    }
    if (names.Length)
        MySetGlobalVariable(names, values, false)
    ; 没填错误变量时，失败要中断宏，否则用户会以为检测过但没找到。
    if (failure != "" && data.ErrorVar == "")
        throw Error(failure)
}
