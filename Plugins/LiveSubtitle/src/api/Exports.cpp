#include "TranslationCore/Api.h"
#include "core/TranslationEngineCore.h"

extern "C" {

TC_API int32_t TC_CALL TC_Initialize(const TC_Config* config) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().Initialize(config));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_ConfigureEngine(const TC_EngineConfig* config) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().ConfigureEngine(config));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_SetTargetLanguage(const wchar_t* target_language) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().SetTargetLanguage(target_language));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_RegisterNotifier(void* hwnd, uint32_t msg_id) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().RegisterNotifier(hwnd, msg_id));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_UnregisterNotifier(void) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().UnregisterNotifier());
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_Submit(const TC_Request* request, uint64_t* out_request_id) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().Submit(request, out_request_id));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_PollResult(TC_Result* out_results, uint32_t max_count, uint32_t* out_count) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().PollResult(out_results, max_count, out_count));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_Cancel(uint64_t request_id) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().Cancel(request_id));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_StartAudioCapture(int32_t audio_source, const char* asr_model_path) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().StartAudioCapture(audio_source, asr_model_path));
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_StartStreamingCapture(int32_t source, const char* path, TC_TranscriptCallback callback) {
    if (!callback) return TC_STATUS_INVALID_ARG;
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().StartAudioCapture(source, path, callback));
    } catch (...) {
        return TC_STATUS_INTERNAL_ERROR;
    }
}

TC_API int32_t TC_CALL TC_StopAudioCapture(void) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().StopAudioCapture());
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

TC_API int32_t TC_CALL TC_Shutdown(void) {
    try {
        return static_cast<int32_t>(tc::TranslationEngineCore::Instance().Shutdown());
    } catch (...) {
        return static_cast<int32_t>(TC_STATUS_INTERNAL_ERROR);
    }
}

} // extern "C"
