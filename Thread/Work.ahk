#Requires AutoHotkey v2.0
#Include ..\Main\Shared\Paths.ahk
RmtPaths.Root := RmtPaths.Full(RmtPaths.Script(".."))
#Warn All, Off
#Include "..\Main\Util\JsonUtil.ahk"

if (A_Args.Length == 3 && A_Args[1] == "--mouse-gpu-info") {
    try {
        memory := SharedMemory(ProcessInfo.MouseSampleSize, Integer(A_Args[2]))
        MouseGpuSampler.Run(memory, Integer(A_Args[3]))
    }
    ExitApp()
}

; 兼容尚未重启的旧主进程；新鼠标监视只使用上方的常驻 GPU 采样入口。
if (A_Args.Length == 5 && A_Args[1] == "--mouse-process-info") {
    try {
        memory := SharedMemory(ProcessInfo.MouseSampleSize, Integer(A_Args[4]))
        parent := Integer(A_Args[5])
        if (DllCall("WaitForSingleObject", "Ptr", parent, "UInt", 0, "UInt") == 258) {
            publish := (sample) => ProcessInfo.PublishMouseSample(memory, sample)
            sample := ProcessInfo.MouseSample(Integer(A_Args[2]), Integer(A_Args[3]), publish)
            publish.Call(sample)
        }
    }
    ExitApp()
}

; Worker 不加载任何界面：所有对话框请求都转给主进程渲染，本进程只发请求、等回执。
; 走项目已有的「输入 / 等待确认」通道（InputRequest → 主进程独立弹窗 → IBR 回传）。
; 宏卡在等人确认是预期行为，这里的超时只用于防止主进程消失时永久挂住。
class RmtDialog {
    ; 10 分钟：用户离开一会儿再回来处理也来得及
    static TimeoutMs := 600000

    static Info(msg, title := "", owner := 0) {
        ; 通知型：单向投递，不等回执
        try WorkMsgBoxContent(String(msg))
    }

    static Confirm(msg, title := "", owner := 0) {
        r := InputRequest("IB", "1", String(msg), "", "", "to=" RmtDialog.TimeoutMs)
        return IsObject(r) && r.Length >= 1 && r[1] == "true"
    }

    ; buttons：数组或 "|" 分隔字符串；返回按钮序号（关闭 / 超时返回 0）
    static Choose(msg, title := "", buttons := [], owner := 0) {
        opts := IsObject(buttons) ? buttons : StrSplit(String(buttons), "|")
        if (!opts.Length)
            return 0
        joined := ""
        for i, o in opts
            joined .= (i > 1 ? "," : "") String(o)
        r := InputRequest("IB", "5", String(msg), joined, String(opts[1]), "to=" RmtDialog.TimeoutMs)
        if (!IsObject(r) || !r.Length)
            return 0
        v := String(r[1])
        if (SubStr(v, 1, 4) == "sel:")
            v := SubStr(v, 5)
        for i, o in opts {
            if (String(o) == v)
                return i
        }
        return 0
    }
}

#Include "..\Main\Util\Gdip_All.ahk"
; 采样进程只需匹配算法，不加载编辑器窗口、画布和工具。
class SampleAlignmentWorker {
    SampleMode := true
    _sampleSession := 0
    _samplePairCache := Map()
    _sampleEdgeCache := Map()
    _sampleEdgeCacheBytes := 0
    _sampleEdgeCacheTick := 0
    _sampleEdgeCacheHits := 0
    _sampleEdgeCacheBuilds := 0
    _sampleNativeAlignmentModules := Map()
    #Include "..\Gui\ImageEditor\SampleAlignmentMatching.ahk"
    #Include "..\Gui\ImageEditor\SampleAlignmentEdges.ahk"
}

if (A_Args.Length >= 3 && A_Args[1] == "--sample-align-worker") {
    prefix := A_Args[2]
    requestPath := prefix ".request.json"
    resultPath := prefix ".result.json"
    resultTempPath := resultPath ".tmp"
    readyPath := prefix ".ready"
    stopPath := prefix ".stop"
    token := 0
    try {
        token := Gdip_Startup()
        if (!token)
            throw Error("GDI+ startup failed")
        editor := SampleAlignmentWorker()
        editor._sampleWorkerRoot := RmtPaths.App()
        editor._sampleEdgeCacheLimit := Max(0, Integer(A_Args[3]))
        FileAppend("ready", readyPath, "UTF-8")
        loop {
            if (FileExist(stopPath))
                break
            if (!FileExist(requestPath)) {
                Sleep(5)
                continue
            }

            request := JSON.parse(FileRead(requestPath), false, true)
            FileDelete(requestPath)
            response := {match: 0, diagnostic: {}, error: ""
                , edgeCacheHits: 0, edgeCacheBuilds: 0}
            try {
                ref := {Path: request["refPath"], W: request["refW"], H: request["refH"]}
                sample := {Path: request["samplePath"], W: request["sampleW"], H: request["sampleH"]}
                hitsBefore := editor._sampleEdgeCacheHits
                buildsBefore := editor._sampleEdgeCacheBuilds
                mode := request.Has("mode") ? request["mode"] : "align"
                if (mode == "verify")
                    response.match := editor._SampleVerifyPairAtOffset(ref, sample
                        , request["expectedX"], request["expectedY"], response.diagnostic)
                else if (mode == "effect")
                    response.match := editor._SampleAlignEffectCandidate(
                        ref, sample, response.diagnostic)
                else
                    response.match := editor._AlignPairTo(ref, sample, response.diagnostic)
                response.edgeCacheHits := editor._sampleEdgeCacheHits - hitsBefore
                response.edgeCacheBuilds := editor._sampleEdgeCacheBuilds - buildsBefore
            } catch as e {
                response.error := e.Message
            }
            try FileDelete(resultTempPath)
            FileAppend(JSON.stringify(response), resultTempPath, "UTF-8")
            FileMove(resultTempPath, resultPath, true)
        }
    } catch as e {
        response := {match: 0, diagnostic: {}, error: e.Message
            , edgeCacheHits: 0, edgeCacheBuilds: 0}
        try FileAppend(JSON.stringify(response), resultTempPath, "UTF-8")
        try FileMove(resultTempPath, resultPath, true)
    } finally {
        if (token)
            Gdip_Shutdown(token)
    }
    ExitApp()
}

#Include "..\Main\AssetUtil.ahk"
#Include "..\Main\Util\LogUtil.ahk"
#Include "..\Main\Util\SharedMemory.ahk"
#Include "..\Main\Util\RingBuffer.ahk"
#Include InputFilePicker.ahk
#Include WorkUtil.ahk
#Include WorkGlobalUtil.ahk

if (A_Args.Length == 5 && A_Args[1] == "--preview-ocr") {
    try RunPreviewOcr(Integer(A_Args[2]), Integer(A_Args[3]), Integer(A_Args[4]), Integer(A_Args[5]))
    catch as err {
        try RMTLogPlugin("PreviewOcr", err.Message, RMT_LV_ERROR)
        ExitApp(1)
    }
    ExitApp()
}

RunPreviewOcr(bytes, mapping, signal, parent) {
    global MainSoftData, SettingSection
    SettingSection := "UserSettings"
    channel := PreviewOcrChannel(bytes, mapping)
    handles := Buffer(2 * A_PtrSize)
    NumPut("Ptr", parent, "Ptr", signal, handles)
    while (DllCall("WaitForMultipleObjects", "UInt", 2, "Ptr", handles, "Int", false, "UInt", 0xFFFFFFFF) == 1) {
        if (channel.State != PreviewOcrChannel.Request)
            break
        try {
            request := JSON.parse(channel.Read())
            for key in PreviewOcrChannel.Settings
                MainSoftData.%key% := request[key]
            LangKeysInit()
            if (request["path"] != "")
                result := ExtractToolOcrFile(request["path"])
            else {
                w := request["width"], h := request["height"]
                if (w <= 0 || h <= 0 || w > bytes // 4 // h)
                    throw OSError(87)
                data := Buffer(A_PtrSize + 16)
                NumPut("Ptr", channel.pixels, "Int", w * 4, "Int", w, "Int", h, "Int", 4, data)
                result := ToolOcrLayout.Format(GetChineseOcr().ocr_from_bitmapdata(data, , true))
            }
            channel.Send(PreviewOcrChannel.Ready, result)
        } catch as err {
            channel.Send(PreviewOcrChannel.Failed, err.Message)
        }
    }
}

ExtractToolOcrFile(path) {
    ; 文件以宽字符 API 读取，再传二进制给引擎，支持表情及所有 Unicode 文件名。
    ocr := GetChineseOcr()
    if (HasMethod(ocr, "ocr_from_binary")) {
        data := FileRead(path, "RAW")
        result := ocr.ocr_from_binary(data, data.Size, , true)
    } else {
        ; RapidOCRLite 的文件接口内部使用宽字符路径加载位图。
        result := ocr.ocr_from_file(path, , true)
    }
    return ToolOcrLayout.Format(result)
}

; 翻译工具的独立进程，等待请求时不占用宏工作池。
if (A_Args.Length == 4 && A_Args[1] == "--preview-translate") {
    try {
        RunPreviewTranslation(Integer(A_Args[2]), Integer(A_Args[3]), Integer(A_Args[4]))
        ExitApp(0)
    } catch as err {
        try RMTLogPlugin("PreviewTranslation", err.Message, RMT_LV_ERROR)
        ExitApp(1)
    }
}

RunPreviewTranslation(mapping, signal, parent) {
    global MainSoftData, SettingFile, SettingSection
    SettingSection := "UserSettings"
    MainSoftData.Lang := CfgRead(SettingFile, SettingSection, "Lang", "简中")
    LangKeysInit()
    ; 仅调整翻译工具进程，减少长文本预填充的显存峰值，优先保障桌面绘制。
    TranslateEngine.DefaultBatch := 128
    try DllCall("gdi32\D3DKMTSetProcessSchedulingPriorityClass", "Ptr", -1, "Int", 1, "Int") ; BELOW_NORMAL
    channel := PreviewTranslationChannel(mapping)
    stopped := () => channel.State == PreviewTranslationChannel.Stop
        || DllCall("WaitForSingleObject", "Ptr", parent, "UInt", 0) != 258
    ; 选图、框选或输入期间提前加载本地模型。失败时由正式请求报告具体原因。
    try {
        settings := TranslateCommand.Settings()
        if (!stopped() && TranslateCommand.IsLocal(settings.Engine))
            TranslateCommand.EnsureLocalEngine(settings)
    }
    handles := Buffer(2 * A_PtrSize)
    NumPut("Ptr", parent, "Ptr", signal, handles)
    while (DllCall("WaitForMultipleObjects", "UInt", 2, "Ptr", handles, "Int", false, "UInt", 0xFFFFFFFF) == 1) {
        if (stopped())
            break
        try {
            LoadTranslationSettings()
            request := JSON.parse(channel.Read())
            data := TranslateData()
            data.Source := "固定文本", data.Text := request["text"]
            data.Target := request["target"], data.TargetCustom := request["custom"]
            data.RemoteTimeout := true, data.TimeoutMs := request["timeout"]
            request := ""
            result := TranslateCommand.Execute(data, (value) => value, stopped, &timedOut)
            if (stopped())
                break
            if (Trim(result, " `r`n`t") == "")
                throw TranslateCommand.UserError(timedOut ? GetLang("请求超时") : GetLang("翻译内容为空"))
            channel.Send(timedOut ? PreviewTranslationChannel.Partial : PreviewTranslationChannel.Ready, result)
        } catch as err {
            if (!stopped())
                channel.Send(PreviewTranslationChannel.Failed, err.Message)
        } finally {
            data := "", request := "", result := ""
        }
    }
}

; 与 LiveSubtitleMain.cpp 共享一个 UTF-16 文本槽。独立于宏工作池，阻塞推理不会卡住主界面或采音。
if (A_Args.Length == 4 && A_Args[1] == "--subtitle-translate") {
    try {
        RunSubtitleTranslation(Integer(A_Args[2]), Integer(A_Args[3]), Integer(A_Args[4]))
        ExitApp(0)
    } catch as err {
        try RMTLogPlugin("LiveSubtitle", err.Message, RMT_LV_ERROR)
        ExitApp(1)
    }
}

; DLL 在调用线程同步返回完整前缀。窗口还没读完上一帧时跳过，不能阻塞推理。
PublishSubtitleProgress(channel, request, text) {
    ; 在同一推理线程的 token 回调中只设置原子取消标志，定稿不取消。
    if (request.preview && NumGet(channel.ptr, SubtitleTranslationSlot.Cancel, "Int")) {
        request.engine.Cancel()
        return 0
    }
    if (NumGet(channel.ptr, "Int") != 6)
        return 0
    try {
        if (request.first < 0)
            request.first := (A_TickCount - request.start) & 0xFFFFFFFF
        value := StrGet(text, "UTF-16")
        if (StrLen(value) < 8192) {
            StrPut(value, channel.ptr + 4, 8192, "UTF-16")
            NumPut("Int", 3, channel.ptr)
        }
    }
    return 0
}

RunSubtitleTranslation(mapping, overlay, parent) {
    global MainSoftData, SettingFile, SettingSection
    SettingSection := "UserSettings"
    MainSoftData.Lang := CfgRead(SettingFile, SettingSection, "Lang", "简中")
    LangKeysInit()
    RMTLogApplyChannelConfig(CfgRead(SettingFile, SettingSection, "LogChannelLevels",
        "system=" CfgRead(SettingFile, SettingSection, "SysLogLevels", "warn,error")))
    channel := SharedMemory(SubtitleTranslationSlot.Size, mapping)
    stopped := () => DllCall("WaitForSingleObject", "Ptr", parent, "UInt", 0) != 258
        || DllCall("WaitForSingleObject", "Ptr", overlay, "UInt", 0) != 258
    ; 采音期间预加载本地翻译模型。失败时由首句的正常翻译流程报告错误。
    try {
        settings := TranslateCommand.Settings()
        if (A_PtrSize == 8 && !stopped() && TranslateCommand.IsLocal(settings.Engine)) {
            start := A_TickCount
            engine := TranslateCommand.EnsureLocalEngine(settings)
            loaded := A_TickCount
            ; 已有实际请求时让它直接完成首轮推理，避免额外阻塞。
            if (!stopped() && NumGet(channel.ptr, "Int") == 0) {
                warm := engine.Translate("Hello", "简体中文", [], 15000)
                try RMTLogPlugin("LiveSubtitle", Format("加载 {} ms，预热 {} ms，成功 {}", loaded - start, A_TickCount - loaded, warm["ok"]), RMT_LV_INFO)
            }
        }
    }
    count := 0
    while !stopped() {
        state := NumGet(channel.ptr, "Int")
        if (state != 1 && state != 4 && state != 5) {
            Sleep(15)
            continue
        }
        if (state == 5 && NumGet(channel.ptr, SubtitleTranslationSlot.Cancel, "Int")) {
            NumPut("Int", 0, channel.ptr)
            continue
        }
        request := {preview: state == 5, start: A_TickCount, first: -1}
        queued := (request.start - NumGet(channel.ptr, SubtitleTranslationSlot.ReadyAt, "UInt")) & 0xFFFFFFFF
        decode := NumGet(channel.ptr, SubtitleTranslationSlot.DecodeMs, "UInt")
        progress := 0
        try {
            ; 每段重新读取翻译工具的目标、设备、超时、术语表及 AI 配置。
            LoadTranslationSettings()
            data := TranslateCommand.WithDefaultTarget(TranslateData())
            data.Source := "固定文本"
            data.Text := StrGet(channel.ptr + 4, "UTF-16")
            if (state != 1) {
                NumPut("Int", 6, channel.ptr)
                localModel := TranslateCommand.IsLocal(TranslateCommand.Settings().Engine)
                ; 切换到远程 AI 后跳过预览，不为同一句重复发请求。
                if (!localModel && state == 5) {
                    NumPut("UShort", 0, channel.ptr + 4)
                    NumPut("Int", 2, channel.ptr)
                    continue
                }
                if (localModel && A_PtrSize == 8) {
                    engine := TranslateEngine.Shared()
                    setter := DllCall("GetProcAddress", "Ptr", engine.hDll, "AStr", "Translate_SetProgress", "Ptr")
                    if setter {
                        request.engine := engine
                        progress := CallbackCreate(PublishSubtitleProgress.Bind(channel, request), "C Fast", 1)
                        DllCall(setter, "Ptr", progress, "CDecl")
                    }
                }
            }
            output := TranslateCommand.Execute(data, (v) => v, stopped, &timedOut)
            if (timedOut || output == "")
                throw TranslateCommand.UserError(GetLang("请求超时"))
        } catch as err {
            prefix := TranslateCommand.FriendlyErrorPrefix
            output := InStr(err.Message, prefix) == 1 ? SubStr(err.Message, StrLen(prefix) + 1)
                : GetLang("字幕翻译失败，请检查翻译设置")
        } finally {
            if progress {
                DllCall(setter, "Ptr", 0, "CDecl")
                CallbackFree(progress)
            }
        }
        while (NumGet(channel.ptr, "Int") == 3 && !stopped())
            Sleep(5)
        if stopped()
            break
        cancelled := request.preview && NumGet(channel.ptr, SubtitleTranslationSlot.Cancel, "Int")
        if !cancelled
            StrPut(SubStr(output, 1, 8191), channel.ptr + 4, 8192, "UTF-16")
        NumPut("Int", cancelled ? 0 : 2, channel.ptr)
        elapsed := (A_TickCount - request.start) & 0xFFFFFFFF
        ; 只记录耗时，不写入字幕内容。首批、低频抽样与慢请求供排查。
        count += 1
        if (count <= 5 || Mod(count, 30) == 0 || elapsed >= 1000)
            try RMTLogPlugin("LiveSubtitle", Format("{} 解码 {} ms，排队 {} ms，首字 {} ms，翻译 {} ms",
                cancelled ? "取消预览" : (request.preview ? "预览" : "定稿"), decode, queued,
                request.first < 0 ? (cancelled ? "-" : elapsed) : request.first, elapsed), RMT_LV_INFO)
    }
    try FlushRMTLogAsync()
}

if (A_Args.Length == 4 && A_Args[1] == "--input-file") {
    RunInputFilePicker(Integer(A_Args[2]), Integer(A_Args[3]), Integer(A_Args[4]))
    ExitApp()
}

BootWorkerConfig()          ;读配置 + 建路径 + 解析命令行（唯一序列，见 WorkUtil）
InitWork()                  ;工作器特别初始化

; 注册消息
OnMessage(WM_MASTER_TO_WORKER, OnMasterToWorker)        ;主进程分发任务/广播通知
WorkNotifyReady()   ;加载完成，同步通知主线程
WaitAndProcessTasks()
