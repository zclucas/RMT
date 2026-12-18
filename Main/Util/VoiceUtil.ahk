#Requires AutoHotkey v2.0

; =================================================================
; VoiceUtil — 语音触发监听模块（RMT）
;
; 职责：
;   1. 收集所有表中启用了语音触发的宏及其唤醒关键词
;   2. 维护 关键词 -> (tableIndex, itemIndex) 的全局映射
;   3. 通过可替换的底层引擎（默认 sherpa-onnx KWS 封装的 VoiceDll）
;      持续监听麦克风；命中关键词即调用 TriggerMacroHandler 触发对应宏
;   4. 支持运行时动态 新增/删除/修改/启用/禁用 关键词，即时生效（重建引擎实例）
;   5. 生命周期 Start/Stop/Suspend/Resume，与 RMT 休眠/暂停联动
;
; 引擎抽象：底层识别引擎是插件化的。默认使用 sherpa-onnx KeywordSpotter，
; 封装在 Plugins\Voice\VoiceDll.dll（C++，导出 Voice_* 接口）。
; 若 DLL/模型缺失则安全降级（不监听、不报错硬阻止），其余功能不受影响。
; =================================================================

; ---------- 引擎接口约定（供具体引擎实现） ----------
; VoiceEngine 需要实现：
;   Start(keywordList)     启动监听，keywordList 为 { [keyword, tableIndex, itemIndex], ... } 数组
;   Rebuild(keywordList)   运行时按新关键词集重建（停旧建新接流）
;   Stop() / Suspend() / Resume()
;   GetTriggered()         返回最近命中的 keyword（无则空），供轮询取
;   IsReady()              引擎是否可用（DLL/模型存在）
;   EnabledCount()         当前生效的关键词数量

; =================================================================
; 哨兵引擎：引擎 DLL/模型缺失时的安全占位，什么都不做
; =================================================================
class DisabledVoiceEngine {
    IsReady() {
        return false
    }
    EnabledCount() {
        return 0
    }
    Start(args := "") {
        return false
    }
    Rebuild(args := "") {
        return false
    }
    Stop() {
    }
    Suspend() {
    }
    Resume(args := "") {
    }
    GetTriggered() {
        return ""
    }
}

; =================================================================
; sherpa-onnx 封装引擎（VoiceDll.dll）
; 通过 AHK DllCall 调用 C++ 导出的 Voice_* 接口。
; 初始化参数：模型路径等从 Plugins\Voice\config 读取，或用默认约定。
; =================================================================
class SherpaVoiceEngine {
    __New() {
        this.hDll := 0
        this.engineLoaded := false      ; 模型是否已在 DLL 内加载（Voice_Init 成功）
        this.running := false           ; 采集/工作线程是否在跑
        this.suspended := false
        this.keywordList := []
        this.lastError := ""
        this.defaultId := ""
        this.canProbe := false
        this.InitPaths()
        this._TryLoadDll()
    }

    InitPaths() {
        ; 按 AHK 进程位宽选择运行时目录：64 位 AHK → x64\，32 位 AHK → x86\
        ; （用 A_PtrSize 判断，与 SelfCheck.ahk 一致；A_Is64bit 在某些 AHK 版本会触发
        ;   "local variable never assigned" 警告，且失败时静默回落 x86 导致 DLL 加载错位）
        arch := (A_PtrSize == 8) ? "x64" : "x86"
        this.RunDir := RmtPaths.App("Plugins\Voice\" arch)
        this.DllPath := RmtPaths.Join(this.RunDir, "VoiceDll.dll")
        this.ModelDir := RmtPaths.App("Plugins\Voice\models\kws")
    }

    ; 尝试加载 VoiceDll。失败则进入禁用态。
    ; 先按完整路径预加载其依赖 DLL（sherpa-onnx-c-api / onnxruntime 与 VoiceDll 同目录），
    ; 把 x64\x86 目录提前纳入依赖搜索路径，避免 VoiceDll 加载时找不到依赖。
    _TryLoadDll() {
        if (this.hDll != 0)
            return true
        if (!FileExist(this.DllPath))
            return false
        ; 用 LOAD_WITH_ALTERED_SEARCH_PATH(0x8)：依赖从插件目录开始解析，
        ; 同目录的 onnxruntime / sherpa 自动找到；
        ; VC++ 运行库不随包携带，会继续按标准路径落到系统目录。
        ; 不再手工枚举依赖清单——列了会漏，也管不了以后新加的依赖。
        try {
            this.hDll := DllCall("LoadLibraryExW", "Str", this.DllPath, "Ptr", 0, "UInt", 0x8, "Ptr")
            if (this.hDll != 0)
                return true
        } catch as e {
            this.lastError := "DLL加载失败: " (e.HasProp("Message") ? e.Message : "")
        }
        this.hDll := 0
        return false
    }

    IsReady() {
        return (this.hDll != 0)
        && FileExist(RmtPaths.Join(this.ModelDir, "decoder*.onnx"))
        && FileExist(RmtPaths.Join(this.ModelDir, "encoder*.onnx"))
        && FileExist(RmtPaths.Join(this.ModelDir, "joiner*.onnx"))
        && FileExist(RmtPaths.Join(this.ModelDir, "tokens.txt"))
    }

    ; 组装 keyword 集为 “|” 分隔的汉字串传 DLL
    _KeywordsToStr() {
        s := ""
        for i, entry in this.keywordList {
            if (i > 1)
                s .= "|"
            ; 两个默认唤醒词共用“小兔”尾音，轻微补偿短词竞争，保留原命中阈值与回显。
            if (entry[2] == "L2d" && entry[1] == "若小兔")
                s .= "r uò x iǎo t ù :1.15 @若小兔"
            else
                s .= entry[1]
        }
        return s
    }

    ; ---------- 生命周期 ----------
    Start(keywordList := "") {
        if (IsSet(keywordList) && keywordList != "")
            this.keywordList := keywordList
        if (!this.IsReady() || this.keywordList.Length == 0)
            return false
        ; 模型未加载或上次被 Close 过 -> 重新 Voice_Init
        if (!this.engineLoaded) {
            if (!this._CallInit())
                return false
        }
        ; 用最新关键词重建 KWS 流
        if (!this._CallKeywords())
            return false
        this.suspended := false
        ; 启动麦克风采集 + 工作线程
        if (!this.running) {
            if (!this._CallStart())
                return false
            this.running := true
        }
        return true
    }

    Rebuild(keywordList := "") {
        if (IsSet(keywordList) && keywordList != "")
            this.keywordList := keywordList
        if (this.keywordList.Length == 0) {
            this.Stop()
            return false
        }
        if (!this.IsReady())
            return false
        ; 保持采集运行，仅重建关键词流
        if (!this.engineLoaded) {
            if (!this._CallInit())
                return false
        }
        if (!this._CallKeywords())
            return false
        if (!this.running) {
            if (!this._CallStart())
                return false
            this.running := true
        }
        this.suspended := false
        return true
    }

    Stop() {
        ; 只停采集/工作线程，保留模型与关键词流（下次 Start 快速重启）
        if (this.hDll != 0 && this.running)
            this._CallStop()
        this.running := false
    }

    Suspend() {
        ; DLL 无独立 Pause：用 Stop 暂停采集（保留模型），Resume 时恢复
        if (this.running && !this.suspended && this.hDll != 0) {
            this._CallStop()
            this.running := false
        }
        this.suspended := true
    }

    ; 恢复监听。Voice_Stop 会把 DLL 内的 enabled 清零，单押 Voice_Start 会被它自己的
    ; 前置判断挡回去（采集根本起不来），所以必须先重设关键词把 enabled 拉回来；
    ; 顺带让工作线程重建流，丢掉暂停期间的旧音频。
    Resume(keywordList := "") {
        if (!this.suspended)
            return true
        if (!this.engineLoaded || this.keywordList.Length == 0) {
            this.suspended := false
            return false
        }
        ; 借麦期间改过关键词的话，重建被跳过了，这里一并补上
        if (IsSet(keywordList) && keywordList != "" && keywordList.Length)
            this.keywordList := keywordList
        if (!this._CallKeywords())
            return false        ; 保持 suspended，下次还麦时再试
        if (!this.running) {
            if (!this._CallStart())
                return false
            this.running := true
        }
        this.suspended := false
        return true
    }

    GetTriggered() {
        ; Voice_GetTriggered 内部 Pop 即消费，无需单独 ConsumeTriggered
        if (!this.running || this.suspended || this.hDll == 0)
            return ""
        buf := Buffer(256)
        DllCall(this.DllPath "\Voice_GetTriggered", "Ptr", buf, "Int", 256, "CDecl Int")
        return StrGet(buf, 256, "UTF-8")
    }

    EnabledCount() {
        return this.keywordList.Length
    }

    ; ---------- DLL 内部调用 ----------
    _CallInit() {
        m := this._FindKwsModels()
        if (m == "")
            return false
        if (this.hDll == 0)
            return false
        r := DllCall(this.DllPath "\Voice_Init",
            "WStr", m.encoder, "WStr", m.decoder,
            "WStr", m.joiner, "WStr", m.tokens, "CDecl Int")
        if (r) {
            this.engineLoaded := true
            this.lastError := ""
        } else {
            this.engineLoaded := false
            this.lastError := this._GetLastError()
        }
        return r != 0
    }

    _CallKeywords() {
        if (this.hDll == 0 || !this.engineLoaded)
            return false
        ; 普通词由 DLL 转音素，带 @ 的词使用显式音素与回显。
        r := DllCall(this.DllPath "\Voice_SetKeywordsZh", "WStr", this._KeywordsToStr(), "CDecl Int")
        if (!r)
            this.lastError := this._GetLastError()
        return r != 0
    }

    _CallStart() {
        id := PetMicrophones.Current()
        this.defaultId := id == "" ? PetMicrophones.DefaultId() : ""
        this.canProbe := !!DllCall("GetProcAddress", "Ptr", this.hDll, "AStr", "Voice_IsListening", "Ptr")
        ok := id == "" ? DllCall(this.DllPath "\Voice_Start", "CDecl Int")
            : DllCall(this.DllPath "\Voice_StartDevice", "WStr", id, "CDecl Int")
        this.lastError := ok ? "" : this._GetLastError()
        return ok != 0
    }

    IsListening() {
        if (!this.running || this.suspended)
            return false
        if (this.canProbe && !DllCall(this.DllPath "\Voice_IsListening", "CDecl Int"))
            return false
        return PetMicrophones.Current() != "" || this.defaultId = PetMicrophones.DefaultId()
    }

    _CallStop() {
        DllCall(this.DllPath "\Voice_Stop", "CDecl Int")
    }

    _GetLastError() {
        if (this.hDll == 0)
            return ""
        buf := Buffer(512)
        DllCall(this.DllPath "\Voice_GetLastError", "Ptr", buf, "Int", 512, "CDecl Int")
        return StrGet(buf, 512, "UTF-8")
    }

    ; 解析模型目录，返回 { encoder, decoder, joiner, tokens }；缺失返回 ""
    _FindKwsModels() {
        enc := this._FindFirst(RmtPaths.Join(this.ModelDir, "encoder*.onnx"))
        dec := this._FindFirst(RmtPaths.Join(this.ModelDir, "decoder*.onnx"))
        joi := this._FindFirst(RmtPaths.Join(this.ModelDir, "joiner*.onnx"))
        tok := this._FindFirst(RmtPaths.Join(this.ModelDir, "tokens.txt"))
        if (enc == "" || dec == "" || joi == "" || tok == "")
            return ""
        ; 优先 int8 encoder/joiner（体积小、官方推荐），否则用原尺寸
        encInt8 := this._FindFirst(RmtPaths.Join(this.ModelDir, "encoder*.int8.onnx"))
        joiInt8 := this._FindFirst(RmtPaths.Join(this.ModelDir, "joiner*.int8.onnx"))
        if (encInt8 != "") enc := encInt8
        if (joiInt8 != "") joi := joiInt8
        return { encoder: enc, decoder: dec, joiner: joi, tokens: tok }
    }

    ; 返回目录下第一个匹配 glob 的完整路径；无则 ""
    _FindFirst(p) {
        loop files, p {
            return A_LoopFileFullPath
        }
        return ""
    }
}

; =================================================================
; VoiceEngineMgr — 全局管理器（对外主入口）
; =================================================================
class VoiceEngineMgr {
    __New() {
        global MyHotReloadBus
        this.engine := ""          ; 当前对接的引擎实例
        this.timerFunc := ObjBindMethod(this, "OnPoll")
        this.running := false      ; 是否开启监听（受启用的关键词数控制）
        this.suspended := false
        this.retry := false
        this.nextCheck := 0
        this.keywordMap := Map()   ; keyword -> "tableIndex|itemIndex"
        this.enabledItems := []    ; [ [tableIndex,itemIndex], ... ]
        ; 注册热重载订阅：任意 item 表行配置变更 → 空闲时重建关键词集
        if (IsSet(MyHotReloadBus) && IsObject(MyHotReloadBus))
            MyHotReloadBus.Subscribe(ObjBindMethod(this, "NotifyConfigChanged"), (t) => IsMacroTable(t))
    }

    _InitEngine() {
        ; 优先用 sherpa 引擎；若不可用用哨兵（安全降级）
        s := SherpaVoiceEngine()
        if (s.IsReady())
            this.engine := s
        else
            this.engine := DisabledVoiceEngine()
    }

    IsSupported() {
        if (!IsObject(this.engine))
            this._InitEngine()
        return this.engine.IsReady()
    }

    ; ---------- 关键词集收集（从所有表扫描） ----------
    RebuildKeywords() {
        global MySoftData
        this.keywordMap := Map()
        this.enabledItems := []
        scanList := []
        for t in MySoftData.TableInfo {
            if (!IsMacroTable(GetTableIndexByID(t.ID)))
                continue
            ; 模块级唤醒词只对轮盘/浮窗模块生效，按模块种类判定
            for fold in t.Folds {
                if (!FoldIsModuleKeyKind(fold, t))
                    continue
                if (fold.ForbidState || GetFoldTriggerSource(fold) != "Voice")
                    continue
                for kw in StrSplit(fold.VoiceKeywords, ",") {
                    kw := Trim(kw)
                    if (kw == "" || this.keywordMap.Has(kw))
                        continue
                    this.keywordMap[kw] := t.ID "|" fold.ID "|Fold"
                    scanList.Push([kw, t.ID, fold.ID])
                }
            }
            ; 启用/禁用由主界面「禁用」（Forbid）控制：禁用则跳过；关键词非空即可作为唤醒词
            for i, item in t.Items {
                ; §2 模块级禁用联动：所属模块禁用则该模块语音宏不触发
                if ((IsLegacyTriggerSymbol(t.Symbol) && GetMacroTriggerSymbol(t, item) != "Voice" && !item.TriggerBindings.Has("LegacyVoice")) || item.Forbid || GetItemFoldForbidState(t, i))
                    continue
                kwStr := item.VoiceKeywords
                if (kwStr == "")
                    continue
                for kw in StrSplit(kwStr, ",") {
                    kw := Trim(kw)
                    if (kw == "")
                        continue
                    if (this.keywordMap.Has(kw)) {
                        ; 避免同关键词重复；仅保留第一处
                        continue
                    }
                    this.keywordMap[kw] := t.ID "|" item.ID
                    scanList.Push([kw, t.ID, item.ID])
                }
            }
        }
        ; 桌宠唤醒词：不进配置表，跟桌宠开关走；和宏关键词混在同一次 Rebuild 里
        ; 桌宠没开（或没 include 到）就是空表，KWS 行为与原来完全一致
        try {
            for kw in L2dChat.WakeKeywords() {
                if (kw == "" || this.keywordMap.Has(kw))
                    continue
                this.keywordMap[kw] := "L2d|0|Wake"
                scanList.Push([kw, "L2d", 0])
            }
        }
        return scanList.Length
    }

    Start() {
        if (!this.running)
            this.NotifyConfigChanged(0, 0)
    }

    Stop() {
        SetTimer(this.timerFunc, 0)
        if (IsObject(this.engine))
            this.engine.Stop()
        this.running := false
        this.suspended := false
        this.retry := false
    }

    _Blocked() {
        global MainSoftData
        return MainSoftData.IsSuspend || MainSoftData.IsPause || L2dChat.MicHold
    }

    Suspend() {
        if (this.suspended)
            return
        SetTimer(this.timerFunc, 0)
        this.suspended := true
        if (this.running)
            this.engine.Suspend()
    }

    Resume() {
        if (!this.suspended || this._Blocked())
            return
        this.suspended := false
        this._Sync()
    }

    NotifyConfigChanged(tableIndex, itemIndex) {
        this.RebuildKeywords()
        this._Sync()
    }

    ; 启动、借麦归还、更新关键词和断线重试统一按当前配置恢复。
    _Sync() {
        if (!this.keywordMap.Count) {
            this.Stop()
            return
        }
        if (this._Blocked()) {
            this.Suspend()
            return
        }
        if (this.suspended || !this.IsSupported())
            return
        list := this._ScanToEngineList()
        ok := false
        reason := ""
        try {
            if (!this.running)
                ok := this.engine.Start(list)
            else if (this.engine.suspended)
                ok := this.engine.Resume(list)
            else
                ok := this.engine.Rebuild(list)
            if (!ok)
                reason := this.engine.lastError
        } catch as e {
            reason := e.Message
        }
        if (!ok) {
            this.engine.Stop()
            this.running := false
            if (!this.retry) {
                try RMTLogDiag("语音触发", "监听失败，稍后重试：" reason, RMT_LV_WARN)
                if (PetMicrophones.Current() != "")
                    try Toast.Warning(GetLang("麦克风不可用，请检查权限或设备占用"), 2500)
            }
            this.retry := true
            SetTimer(this.timerFunc, 3000)
            return
        }
        if (this.retry)
            try RMTLogDiag("语音触发", "关键词监听已恢复")
        this.retry := false
        this.running := true
        this.nextCheck := A_TickCount + 3000
        SetTimer(this.timerFunc, 150)
    }

    _ScanToEngineList() {
        ; 引擎（Start/Rebuild）只消费 entry[1]（关键词）；p1/p2 为表 ID / 条目 ID 字符串，透传不使用。
        ; 注意：表身份已固定为 Symbol（如 "Voice"，不再是数字 t_xxx），不能对 p[1]/p[2] 做 Integer()。
        list := []
        for kw, loc in this.keywordMap {
            p := StrSplit(loc, "|")
            list.Push([kw, p[1], p[2]])
        }
        return list
    }

    ; 定时轮询：取最近命中关键词 → 查找映射 → 触发宏
    OnPoll() {
        global MySoftData
        if (this.suspended || this._Blocked())
            return
        if (this.retry)
            return this._Sync()
        if (!this.running)
            return
        if (A_TickCount >= this.nextCheck) {
            this.nextCheck := A_TickCount + 3000
            if (!this.engine.IsListening()) {
                try RMTLogDiag("语音触发", "采集已中断或默认输入设备已改变，重新监听")
                this.engine.Stop()
                this.running := false
                return this._Sync()
            }
        }
        kw := this.engine.GetTriggered()
        if (kw == "")
            return
        if (!this.keywordMap.Has(kw))
            return
        loc := this.keywordMap[kw]
        p := StrSplit(loc, "|")
        ; 唤醒词：开不开麦由桌宠自己判定（在播报、已开麦都会拒），这里不再当宏触发
        if (p.Length == 3 && p[3] == "Wake") {
            try L2dChat.Wake()
            catch as e
                try RMTLogDiag("桌宠唤醒", "命中后启动对话失败：" e.Message, RMT_LV_WARN)
            return
        }
        if (p.Length == 3 && p[3] == "Fold") {
            TriggerFoldPanel(p[1], p[2], "Voice")
            return
        }
        if (p.Length != 2)
            return
        tableID := p[1], itemID := p[2]
        ; 触发时做合法性复查：宏存在、未禁用（主界面禁用开关/§2 模块级禁用）
        tableItem := GetTableByID(tableID)
        item := GetItemGlobal(itemID)
        if (!tableItem || !item)
            return
        if (item.Forbid || GetItemFoldForbidState(tableItem, GetItemIndexInTable(tableItem, itemID)))
            return
        if (item.VoiceKeywords == "")
            return
        ; TriggerMacroHandler 内部用表对象定位（tableItem.Index 仅作 UI 槽位），身份=ID
        TriggerMacroHandler(GetItemTableGlobal(itemID), item, "语音")
    }
}

; ---------- 全局单例 ----------
global MyVoiceEngine := ""
InitVoiceEngine() {
    global MyVoiceEngine
    if (!IsSet(MyVoiceEngine) || !IsObject(MyVoiceEngine))
        MyVoiceEngine := VoiceEngineMgr()
    return MyVoiceEngine
}

; 工具函数：获取某宏的语音触发配置（供 GUI/其它模块读取）
GetItemVoiceKeywords(tableItem, index) {
    item := tableItem.Items[index]
    if (!item)
        return { Enable: 0, Keywords: "" }
    return { Enable: item.VoiceKeywords == "" ? 0 : 1, Keywords: item.VoiceKeywords }
}

; 只枚举可用录音端点，不打开采集。端点 ID 跨重启稳定，列表序号和名称可能改变。
class PetMicrophones {
    static _Default(en) {
        selected := 0
        try {
            try ComCall(4, en, "Int", 1, "Int", 2, "Ptr*", &selected)
            catch
                ComCall(4, en, "Int", 1, "Int", 0, "Ptr*", &selected)
            return this._Id(selected)
        } catch {
            return ""
        } finally {
            if (selected)
                ObjRelease(selected)
        }
    }

    static DefaultId() {
        try return this._Default(ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}"))
        return ""
    }

    static Devices() {
        devices := []
        list := 0
        try {
            en := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
            defaultId := this._Default(en)
            ComCall(3, en, "Int", 1, "UInt", 1, "Ptr*", &list)
            ComCall(3, list, "UInt*", &count := 0)
            loop count {
                dev := 0
                try {
                    ComCall(4, list, "UInt", A_Index - 1, "Ptr*", &dev)
                    id := this._Id(dev)
                    devices.Push({id: id, name: this._Name(dev), isDefault: id = defaultId})
                } catch {
                    continue
                } finally {
                    if (dev)
                        ObjRelease(dev)
                }
            }
        } catch as e {
            try RMTLogDiag("桌宠麦克风", e.Message)
        } finally {
            if (list)
                ObjRelease(list)
        }
        return devices
    }

    static _Id(dev) {
        ComCall(5, dev, "Ptr*", &ptrId := 0)
        try return StrGet(ptrId, "UTF-16")
        finally DllCall("ole32\CoTaskMemFree", "Ptr", ptrId)
    }

    static _Name(dev) {
        key := Buffer(20, 0), value := Buffer(8 + 2 * A_PtrSize, 0)
        DllCall("ole32\CLSIDFromString", "WStr", "{a45c254e-df1c-4efd-8020-67d146a850e0}", "Ptr", key, "HRESULT")
        NumPut("UInt", 14, key, 16)
        ComCall(4, dev, "UInt", 0, "Ptr*", &props := 0)
        try {
            ComCall(5, props, "Ptr", key, "Ptr", value)
            return NumGet(value, "UShort") == 31 ? StrGet(NumGet(value, 8, "Ptr"), "UTF-16") : ""
        } finally {
            DllCall("ole32\PropVariantClear", "Ptr", value)
            ObjRelease(props)
        }
    }

    static Current() {
        global MainSoftData
        return MainSoftData.HasProp("L2dMicId") ? MainSoftData.L2dMicId : ""
    }

    static Choices() {
        current := this.Current()
        names := [GetLang("跟随系统")], ids := [""], selected := 1
        devices := this.Devices()
        for d in devices {
            label := d.name != "" ? d.name : d.id
            for other in devices {
                if (other.id != d.id && other.name == d.name) {
                    label .= " (" SubStr(d.id, -7, 6) ")"
                    break
                }
            }
            if (d.isDefault)
                names[1] .= " · " label
            names.Push(label)
            ids.Push(d.id)
            if (d.id = current)
                selected := ids.Length
        }
        if (!devices.Length)
            names[1] .= " · " GetLang("无可用麦克风")
        if (current != "" && selected == 1) {
            names.Push(GetLang("麦克风已断开"))
            ids.Push(current)
            selected := ids.Length
        }
        return {names: names, ids: ids, selected: selected}
    }

    static Apply(id) {
        global MainSoftData, MyVoiceEngine
        MainSoftData.L2dMicId := id
        ; 当前对话沿用本轮端点，还麦时 Resume 自动使用新选择。
        if (L2dChat.MicHold || !IsObject(MyVoiceEngine) || MainSoftData.IsSuspend || MyVoiceEngine.suspended)
            return
        MyVoiceEngine.Stop()
        MyVoiceEngine.Start()
    }
}
