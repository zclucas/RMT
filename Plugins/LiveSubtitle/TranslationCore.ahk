#Include ..\..\Main\Shared\Paths.ahk
#Requires AutoHotkey v2.0

; ============================================================================
; TranslationCore.ahk - AutoHotkey v2 wrapper for TranslationCore.dll (C ABI)
; ============================================================================

class TranslationCoreClient {
    ; ABI & Limits
    static ABI_VERSION := 1
    static MAX_TEXT_LEN := 2048

    ; TC_Priority
    static PRIORITY_P0 := 0  ; Highest (interactive / immediate)
    static PRIORITY_P1 := 1  ; High
    static PRIORITY_P2 := 2  ; Normal
    static PRIORITY_P3 := 3  ; Low / background

    ; TC_Status
    static STATUS_OK                  := 0
    static STATUS_INVALID_ARG         := -1
    static STATUS_NOT_INITIALIZED     := -2
    static STATUS_ALREADY_INITIALIZED := -3
    static STATUS_QUEUE_FULL          := -4
    static STATUS_DUPLICATE           := -5
    static STATUS_NOT_FOUND           := -6
    static STATUS_CANCELLED           := -7
    static STATUS_EMPTY               := -8
    static STATUS_INTERNAL_ERROR      := -99

    ; TC_Flags
    static FLAG_NONE         := 0
    static FLAG_BYPASS_DEDUP := 1
    static FLAG_HIGH_URGENCY := 2

    ; TC_EngineType
    static ENGINE_MOCK  := 0
    static ENGINE_LOCAL := 1
    static ENGINE_CLOUD := 2

    ; Default Config
    static DEFAULT_INPUT_QUEUE_CAPACITY       := 256
    static DEFAULT_TRANSLATION_QUEUE_CAPACITY := 256
    static DEFAULT_RESULT_QUEUE_CAPACITY      := 512
    static DEFAULT_WORKER_COUNT               := 2
    static DEFAULT_CONTEXT_WINDOW_SIZE        := 5
    static DEFAULT_AGING_INTERVAL_MS          := 500
    static DEFAULT_AGING_BOOST_STEP           := 1

    _hModule := 0
    _initialized := false
    _notifierHwnd := 0
    _notifierMsgId := 0
    _onResultCallback := ""
    _msgHandler := ""

    __New(dllPath := "") {
        if (dllPath = "") {
            SplitPath(A_LineFile, , &wrapperDir)
            defaultPath := RmtPaths.Join(wrapperDir, A_PtrSize == 4 ? "bin\x86\TranslationCore.dll" : "bin\TranslationCore.dll")
            if !FileExist(defaultPath)
                defaultPath := RmtPaths.Join(wrapperDir, "bin\TranslationCore.dll")
            if FileExist(defaultPath) {
                dllPath := defaultPath
            } else {
                dllPath := "TranslationCore.dll"
            }
        }
        this._hModule := DllCall("LoadLibraryExW", "WStr", dllPath, "Ptr", 0, "UInt", 0x1100, "Ptr")
        if !this._hModule {
            throw Error("Failed to load TranslationCore.dll from: " dllPath " (LastError=" A_LastError ")")
        }
    }

    __Delete() {
        this.Shutdown()
        if this._hModule {
            DllCall("FreeLibrary", "Ptr", this._hModule)
            this._hModule := 0
        }
    }

    ; ------------------------------------------------------------------------
    ; TC_Initialize(const TC_Config* config)
    ; ------------------------------------------------------------------------
    Initialize(config := unset) {
        if !IsSet(config) {
            status := DllCall(this._Fn("TC_Initialize"), "Ptr", 0, "Int")
        } else {
            buf := Buffer(36, 0)
            NumPut("UInt", 36, buf, 0)
            NumPut("UInt", TranslationCoreClient.ABI_VERSION, buf, 4)
            NumPut("UInt", config.HasProp("inputQueueCapacity") ? config.inputQueueCapacity : TranslationCoreClient.DEFAULT_INPUT_QUEUE_CAPACITY, buf, 8)
            NumPut("UInt", config.HasProp("translationQueueCapacity") ? config.translationQueueCapacity : TranslationCoreClient.DEFAULT_TRANSLATION_QUEUE_CAPACITY, buf, 12)
            NumPut("UInt", config.HasProp("resultQueueCapacity") ? config.resultQueueCapacity : TranslationCoreClient.DEFAULT_RESULT_QUEUE_CAPACITY, buf, 16)
            NumPut("UInt", config.HasProp("workerCount") ? config.workerCount : TranslationCoreClient.DEFAULT_WORKER_COUNT, buf, 20)
            NumPut("UInt", config.HasProp("contextWindowSize") ? config.contextWindowSize : TranslationCoreClient.DEFAULT_CONTEXT_WINDOW_SIZE, buf, 24)
            NumPut("UInt", config.HasProp("agingIntervalMs") ? config.agingIntervalMs : TranslationCoreClient.DEFAULT_AGING_INTERVAL_MS, buf, 28)
            NumPut("UInt", config.HasProp("agingBoostStep") ? config.agingBoostStep : TranslationCoreClient.DEFAULT_AGING_BOOST_STEP, buf, 32)
            status := DllCall(this._Fn("TC_Initialize"), "Ptr", buf.Ptr, "Int")
        }

        if (status = TranslationCoreClient.STATUS_OK || status = TranslationCoreClient.STATUS_ALREADY_INITIALIZED) {
            this._initialized := true
        }
        return status
    }

    ; ------------------------------------------------------------------------
    ; TC_ConfigureEngine(const TC_EngineConfig* config)
    ; ------------------------------------------------------------------------
    ConfigureEngine(engineType, endpoint := "", apiKey := "", model := "", timeoutMs := 0) {
        structSize := (A_PtrSize = 8) ? 48 : 28
        buf := Buffer(structSize, 0)

        NumPut("UInt", structSize, buf, 0)
        NumPut("UInt", TranslationCoreClient.ABI_VERSION, buf, 4)
        NumPut("UInt", engineType, buf, 8)

        ; Keep string buffers alive for the duration of DllCall
        pEndpoint := (endpoint != "") ? StrPtr(endpoint) : 0
        pApiKey   := (apiKey != "")   ? StrPtr(apiKey)   : 0
        pModel    := (model != "")    ? StrPtr(model)    : 0

        if (A_PtrSize = 8) {
            NumPut("Ptr", pEndpoint, buf, 16)
            NumPut("Ptr", pApiKey,   buf, 24)
            NumPut("Ptr", pModel,    buf, 32)
            NumPut("UInt", timeoutMs, buf, 40)
        } else {
            NumPut("Ptr", pEndpoint, buf, 12)
            NumPut("Ptr", pApiKey,   buf, 16)
            NumPut("Ptr", pModel,    buf, 20)
            NumPut("UInt", timeoutMs, buf, 24)
        }

        return DllCall(this._Fn("TC_ConfigureEngine"), "Ptr", buf.Ptr, "Int")
    }

    ; ------------------------------------------------------------------------
    ; TC_RegisterNotifier(void* hwnd, uint32_t msg_id)
    ; Hybrid mode: binds OnMessage(msgId) to auto-batch TC_PollResult
    ; ------------------------------------------------------------------------
    RegisterNotifier(hwnd, msgId, onResultCallback := unset) {
        this.UnregisterNotifier()

        this._notifierHwnd := hwnd
        this._notifierMsgId := msgId
        if IsSet(onResultCallback) {
            this._onResultCallback := onResultCallback
            this._msgHandler := this._OnNotifyMessage.Bind(this)
            OnMessage(msgId, this._msgHandler)
        }

        return DllCall(this._Fn("TC_RegisterNotifier"), "Ptr", hwnd, "UInt", msgId, "Int")
    }

    ; ------------------------------------------------------------------------
    ; TC_UnregisterNotifier(void)
    ; ------------------------------------------------------------------------
    UnregisterNotifier() {
        if this.HasProp("_msgHandler") && this._msgHandler && this._notifierMsgId {
            OnMessage(this._notifierMsgId, this._msgHandler, 0)
        }
        this._msgHandler := ""
        this._onResultCallback := ""
        this._notifierHwnd := 0
        this._notifierMsgId := 0

        if this._hModule {
            return DllCall(this._Fn("TC_UnregisterNotifier"), "Int")
        }
        return TranslationCoreClient.STATUS_OK
    }

    ; ------------------------------------------------------------------------
    ; TC_Submit(const TC_Request* request, uint64_t* out_request_id)
    ; ------------------------------------------------------------------------
    Submit(sourceText, priority := 2, sourceId := "", sourceLang := "", targetLang := "", flags := 0, requestId := 0) {
        structSize := 24 + 4 * A_PtrSize
        buf := Buffer(structSize, 0)

        NumPut("UInt", structSize, buf, 0)
        NumPut("UInt", TranslationCoreClient.ABI_VERSION, buf, 4)
        NumPut("UInt64", requestId, buf, 8)
        NumPut("UInt", priority, buf, 16)
        NumPut("UInt", flags, buf, 20)

        pSourceId   := (sourceId != "")   ? StrPtr(sourceId)   : 0
        pSourceText := StrPtr(sourceText)
        pSourceLang := (sourceLang != "") ? StrPtr(sourceLang) : 0
        pTargetLang := (targetLang != "") ? StrPtr(targetLang) : 0

        NumPut("Ptr", pSourceId,   buf, 24)
        NumPut("Ptr", pSourceText, buf, 24 + A_PtrSize)
        NumPut("Ptr", pSourceLang, buf, 24 + 2 * A_PtrSize)
        NumPut("Ptr", pTargetLang, buf, 24 + 3 * A_PtrSize)

        outId := 0
        status := DllCall(this._Fn("TC_Submit"), "Ptr", buf.Ptr, "UInt64*", &outId, "Int")
        return {status: status, requestId: outId}
    }

    ; ------------------------------------------------------------------------
    ; TC_PollResult(TC_Result* out_results, uint32_t max_count, uint32_t* out_count)
    ; ------------------------------------------------------------------------
    PollResult(maxCount := 16) {
        ; TC_Result 包含译文、原文和上下文计数，结构按 8 字节对齐。
        static CONTEXT_OFFSET := 24 + (TranslationCoreClient.MAX_TEXT_LEN + 1024) * 2
        static RESULT_SIZE := (CONTEXT_OFFSET + 4 + 7) & ~7
        results := []
        if (maxCount <= 0) {
            return results
        }

        buf := Buffer(RESULT_SIZE * maxCount, 0)
        ; Initialize struct_size & abi_version for each element
        Loop maxCount {
            offset := (A_Index - 1) * RESULT_SIZE
            NumPut("UInt", RESULT_SIZE, buf, offset)
            NumPut("UInt", TranslationCoreClient.ABI_VERSION, buf, offset + 4)
        }

        outCount := 0
        status := DllCall(this._Fn("TC_PollResult"), "Ptr", buf.Ptr, "UInt", maxCount, "UInt*", &outCount, "Int")
        if (status != TranslationCoreClient.STATUS_OK || outCount = 0) {
            return results
        }

        Loop outCount {
            offset := (A_Index - 1) * RESULT_SIZE
            reqId    := NumGet(buf, offset + 8, "UInt64")
            resStat  := NumGet(buf, offset + 16, "Int")
            prio     := NumGet(buf, offset + 20, "UInt")
            text     := StrGet(buf.Ptr + offset + 24, TranslationCoreClient.MAX_TEXT_LEN, "UTF-16")
            ctxCount := NumGet(buf, offset + CONTEXT_OFFSET, "UInt")
            results.Push({
                requestId: reqId,
                status: resStat,
                priority: prio,
                translatedText: text,
                contextCount: ctxCount
            })
        }
        return results
    }

    ; ------------------------------------------------------------------------
    ; TC_Cancel(uint64_t request_id)
    ; ------------------------------------------------------------------------
    Cancel(requestId) {
        return DllCall(this._Fn("TC_Cancel"), "UInt64", requestId, "Int")
    }

    ; ------------------------------------------------------------------------
    ; TC_StartAudioCapture(int32_t audio_source, const char* asr_model_path)
    ; ------------------------------------------------------------------------
    StartAudioCapture(audioSource := 0, asrModelPath := "") {
        if (asrModelPath != "") {
            buf := Buffer(StrPut(asrModelPath, "UTF-8"), 0)
            StrPut(asrModelPath, buf, "UTF-8")
            return DllCall(this._Fn("TC_StartAudioCapture"), "Int", audioSource, "Ptr", buf.Ptr, "Int")
        }
        return DllCall(this._Fn("TC_StartAudioCapture"), "Int", audioSource, "Ptr", 0, "Int")
    }

    ; ------------------------------------------------------------------------
    ; TC_StopAudioCapture(void)
    ; ------------------------------------------------------------------------
    StopAudioCapture() {
        return DllCall(this._Fn("TC_StopAudioCapture"), "Int")
    }

    ; ------------------------------------------------------------------------
    ; TC_Shutdown(void)
    ; ------------------------------------------------------------------------
    Shutdown() {
        this.UnregisterNotifier()
        if (this._initialized && this._hModule) {
            status := DllCall(this._Fn("TC_Shutdown"), "Int")
            this._initialized := false
            return status
        }
        return TranslationCoreClient.STATUS_OK
    }

    ; ------------------------------------------------------------------------
    ; Internal helpers
    ; ------------------------------------------------------------------------
    _Fn(name) {
        ; x86 的 __stdcall 导出名带参数字节数，x64 和未修饰的导出直接按原名查找。
        static sizes := Map("TC_Initialize", 4, "TC_ConfigureEngine", 4, "TC_RegisterNotifier", 8,
            "TC_UnregisterNotifier", 0, "TC_Submit", 8, "TC_PollResult", 12, "TC_Cancel", 8,
            "TC_StartAudioCapture", 8, "TC_StopAudioCapture", 0, "TC_Shutdown", 0)
        fn := DllCall("GetProcAddress", "Ptr", this._hModule, "AStr", name, "Ptr")
        if (!fn && A_PtrSize == 4)
            fn := DllCall("GetProcAddress", "Ptr", this._hModule, "AStr", "_" name "@" sizes[name], "Ptr")
        if (!fn)
            throw OSError(A_LastError, , name)
        return fn
    }

    _OnNotifyMessage(wParam, lParam, msg, hwnd) {
        if (hwnd != this._notifierHwnd || msg != this._notifierMsgId) {
            return
        }
        if !this.HasProp("_onResultCallback") || !this._onResultCallback {
            return
        }
        ; Batch-poll all available results
        Loop {
            batch := this.PollResult(16)
            if (batch.Length = 0) {
                break
            }
            for item in batch {
                (this._onResultCallback)(item)
            }
            if (batch.Length < 16) {
                break
            }
        }
        return 0
    }

    static StatusText(status) {
        switch status {
            case 0:   return "OK"
            case -1:  return "INVALID_ARG"
            case -2:  return "NOT_INITIALIZED"
            case -3:  return "ALREADY_INITIALIZED"
            case -4:  return "QUEUE_FULL"
            case -5:  return "DUPLICATE"
            case -6:  return "NOT_FOUND"
            case -7:  return "CANCELLED"
            case -8:  return "EMPTY"
            case -99: return "INTERNAL_ERROR"
            default:  return "UNKNOWN(" status ")"
        }
    }
}
