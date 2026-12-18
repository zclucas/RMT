#pragma once

#include <stdint.h>
#include "TranslationCore/Types.h"
#include "TranslationCore/Config.h"

#if defined(_WIN32)
    #if defined(TRANSLATIONCORE_EXPORTS)
        #define TC_API __declspec(dllexport)
    #else
        #define TC_API __declspec(dllimport)
    #endif
    #define TC_CALL __stdcall
#else
    #define TC_API
    #define TC_CALL
#endif

#ifdef __cplusplus
extern "C" {
#endif

TC_API int32_t TC_CALL TC_Initialize(const TC_Config* config);
TC_API int32_t TC_CALL TC_ConfigureEngine(const TC_EngineConfig* config);
TC_API int32_t TC_CALL TC_SetTargetLanguage(const wchar_t* target_language);
TC_API int32_t TC_CALL TC_RegisterNotifier(void* hwnd, uint32_t msg_id);
TC_API int32_t TC_CALL TC_UnregisterNotifier(void);
TC_API int32_t TC_CALL TC_Submit(const TC_Request* request, uint64_t* out_request_id);
TC_API int32_t TC_CALL TC_PollResult(TC_Result* out_results, uint32_t max_count, uint32_t* out_count);
TC_API int32_t TC_CALL TC_Cancel(uint64_t request_id);
TC_API int32_t TC_CALL TC_StartAudioCapture(int32_t audio_source, const char* asr_model_path);
// ASR 线程同步回调，文本指针仅本次有效。partial=0 结束当前句，空串撤回预览。
typedef void (TC_CALL *TC_TranscriptCallback)(const wchar_t* text, int32_t partial);
TC_API int32_t TC_CALL TC_StartStreamingCapture(int32_t audio_source, const char* asr_model_path, TC_TranscriptCallback callback);
TC_API int32_t TC_CALL TC_StopAudioCapture(void);
TC_API int32_t TC_CALL TC_Shutdown(void);

#ifdef __cplusplus
}
#endif
