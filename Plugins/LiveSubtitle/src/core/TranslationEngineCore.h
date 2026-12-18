#pragma once

#include <atomic>
#include <cstdint>
#include <condition_variable>
#include <deque>
#include <memory>
#include <mutex>
#include <stop_token>
#include <thread>
#include <vector>
#include "TranslationCore/Api.h"
#include "TranslationCore/Types.h"
#include "asr/IAsrEngine.h"
#include "audio/WasapiCapture.h"
#include "engine/ITranslationEngine.h"
#include "notification/Win32Notifier.h"
#include "pipeline/InputQueue.h"
#include "pipeline/ResultQueue.h"
#include "pipeline/TranslationQueue.h"

namespace tc {

class TranslationEngineCore {
public:
    static TranslationEngineCore& Instance();

    TC_Status Initialize(const TC_Config* config);
    TC_Status ConfigureEngine(const TC_EngineConfig* config);
    TC_Status SetTargetLanguage(const wchar_t* target_language);
    TC_Status Shutdown();

    TC_Status RegisterNotifier(void* hwnd, uint32_t msg_id);
    TC_Status UnregisterNotifier();

    TC_Status Submit(const TC_Request* request, uint64_t* out_request_id);
    TC_Status PollResult(TC_Result* out_results, uint32_t max_count, uint32_t* out_count);
    TC_Status Cancel(uint64_t request_id);

    TC_Status StartAudioCapture(int32_t audio_source, const char* asr_model_path, TC_TranscriptCallback transcript = nullptr);
    TC_Status StopAudioCapture();

private:
    TranslationEngineCore() = default;
    ~TranslationEngineCore();

    TranslationEngineCore(const TranslationEngineCore&) = delete;
    TranslationEngineCore& operator=(const TranslationEngineCore&) = delete;

    void DispatcherLoop(std::stop_token stop_token);
    void WorkerLoop(std::stop_token stop_token);
    void AsrWorkerLoop(std::stop_token stop_token, TC_TranscriptCallback transcript);
    std::shared_ptr<ITranslationEngine> GetEngine() const;

    mutable std::mutex lifecycle_mutex_;
    mutable std::mutex engine_mutex_;
    std::shared_ptr<ITranslationEngine> engine_;
    std::wstring default_target_language_{L"zh-TW"};
    std::atomic<bool> initialized_{false};
    std::atomic<uint64_t> next_request_id_{1};

    std::unique_ptr<InputQueue> input_queue_;
    std::unique_ptr<TranslationQueue> translation_queue_;
    std::unique_ptr<ResultQueue> result_queue_;
    Win32Notifier notifier_;

    std::jthread dispatcher_thread_;
    std::vector<std::jthread> worker_threads_;

    std::mutex audio_mutex_;
    std::unique_ptr<WasapiCapture> audio_capture_;
    std::unique_ptr<IAsrEngine> asr_engine_;
    std::mutex asr_queue_mutex_;
    std::condition_variable asr_queue_cv_;
    struct AudioSegment { std::vector<float> samples; bool partial; };
    std::deque<AudioSegment> asr_segment_queue_;
    std::jthread asr_thread_;
};

} // namespace tc
