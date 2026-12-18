#include "core/TranslationEngineCore.h"
#include "asr/WhisperDllAsrEngine.h"
#include "engine/MockTranslationEngine.h"
#include "engine/OpenAICompatEngine.h"

#include <windows.h>

namespace tc {

TranslationEngineCore& TranslationEngineCore::Instance() {
    static TranslationEngineCore instance;
    return instance;
}

TranslationEngineCore::~TranslationEngineCore() {
    Shutdown();
}

TC_Status TranslationEngineCore::Initialize(const TC_Config* config) {
    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    if (initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_ALREADY_INITIALIZED;
    }

    uint32_t input_cap = TC_DEFAULT_INPUT_QUEUE_CAPACITY;
    uint32_t trans_cap = TC_DEFAULT_TRANSLATION_QUEUE_CAPACITY;
    uint32_t result_cap = TC_DEFAULT_RESULT_QUEUE_CAPACITY;
    uint32_t worker_cnt = TC_DEFAULT_WORKER_COUNT;
    uint32_t ctx_window = TC_DEFAULT_CONTEXT_WINDOW_SIZE;
    uint32_t aging_ms = TC_DEFAULT_AGING_INTERVAL_MS;
    uint32_t aging_step = TC_DEFAULT_AGING_BOOST_STEP;

    if (config != nullptr) {
        if (config->struct_size != sizeof(TC_Config) || config->abi_version != TC_ABI_VERSION) {
            return TC_STATUS_INVALID_ARG;
        }
        if (config->input_queue_capacity > 0) input_cap = config->input_queue_capacity;
        if (config->translation_queue_capacity > 0) trans_cap = config->translation_queue_capacity;
        if (config->result_queue_capacity > 0) result_cap = config->result_queue_capacity;
        if (config->worker_count > 0) worker_cnt = config->worker_count;
        ctx_window = config->context_window_size;
        if (config->aging_interval_ms > 0) aging_ms = config->aging_interval_ms;
        aging_step = config->aging_boost_step;
    }

    input_queue_ = std::make_unique<InputQueue>(input_cap, ctx_window);
    translation_queue_ = std::make_unique<TranslationQueue>(trans_cap, aging_ms, aging_step);
    result_queue_ = std::make_unique<ResultQueue>(result_cap);
    next_request_id_.store(1, std::memory_order_relaxed);

    initialized_.store(true, std::memory_order_release);

    dispatcher_thread_ = std::jthread([this](std::stop_token st) { DispatcherLoop(st); });
    worker_threads_.reserve(worker_cnt);
    for (uint32_t i = 0; i < worker_cnt; ++i) {
        worker_threads_.emplace_back([this](std::stop_token st) { WorkerLoop(st); });
    }

    return TC_STATUS_OK;
}

TC_Status TranslationEngineCore::Shutdown() {
    StopAudioCapture();

    std::lock_guard<std::mutex> lock(lifecycle_mutex_);
    if (!initialized_.exchange(false, std::memory_order_acq_rel)) {
        return TC_STATUS_NOT_INITIALIZED;
    }

    if (dispatcher_thread_.joinable()) {
        dispatcher_thread_.request_stop();
    }
    for (auto& w : worker_threads_) {
        if (w.joinable()) {
            w.request_stop();
        }
    }

    if (input_queue_) input_queue_->NotifyAll();
    if (translation_queue_) translation_queue_->NotifyAll();

    if (dispatcher_thread_.joinable()) {
        dispatcher_thread_.join();
    }
    for (auto& w : worker_threads_) {
        if (w.joinable()) {
            w.join();
        }
    }
    worker_threads_.clear();

    notifier_.Unregister();
    if (input_queue_) input_queue_->Clear();
    if (translation_queue_) translation_queue_->Clear();
    if (result_queue_) result_queue_->Clear();

    input_queue_.reset();
    translation_queue_.reset();
    result_queue_.reset();

    return TC_STATUS_OK;
}

TC_Status TranslationEngineCore::RegisterNotifier(void* hwnd, uint32_t msg_id) {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    return notifier_.Register(hwnd, msg_id);
}

TC_Status TranslationEngineCore::UnregisterNotifier() {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    notifier_.Unregister();
    return TC_STATUS_OK;
}

TC_Status TranslationEngineCore::Submit(const TC_Request* request, uint64_t* out_request_id) {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    if (request == nullptr || request->struct_size != sizeof(TC_Request) || request->abi_version != TC_ABI_VERSION) {
        return TC_STATUS_INVALID_ARG;
    }

    uint64_t assigned_id = request->request_id != 0
        ? request->request_id
        : next_request_id_.fetch_add(1, std::memory_order_relaxed);

    TC_Status status = input_queue_->Submit(*request, assigned_id);
    if (status == TC_STATUS_OK && out_request_id != nullptr) {
        *out_request_id = assigned_id;
    }
    return status;
}

TC_Status TranslationEngineCore::PollResult(TC_Result* out_results, uint32_t max_count, uint32_t* out_count) {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    if (out_count == nullptr) {
        return TC_STATUS_INVALID_ARG;
    }
    uint32_t count = 0;
    TC_Status status = result_queue_->Poll(out_results, max_count, count);
    *out_count = count;
    if (result_queue_->Size() == 0) {
        notifier_.ResetPending();
    }
    return status;
}

TC_Status TranslationEngineCore::Cancel(uint64_t request_id) {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    if (request_id == 0) {
        return TC_STATUS_INVALID_ARG;
    }
    translation_queue_->Cancel(request_id);
    result_queue_->MarkCancelled(request_id);
    return TC_STATUS_OK;
}

void TranslationEngineCore::DispatcherLoop(std::stop_token stop_token) {
    while (!stop_token.stop_requested()) {
        TranslationItem item;
        if (!input_queue_->Pop(stop_token, item)) {
            break;
        }
        translation_queue_->Enqueue(std::move(item));
    }
}

void TranslationEngineCore::WorkerLoop(std::stop_token stop_token) {
    while (!stop_token.stop_requested()) {
        TranslationItem item;
        if (!translation_queue_->PopNext(stop_token, item)) {
            break;
        }

        TranslationResultItem result;
        result.request_id = item.request_id;
        result.priority = item.priority;
        result.source_text = item.source_text;
        result.context_count = static_cast<uint32_t>(item.context_window.size());

        if (stop_token.stop_requested() || translation_queue_->IsCancelled(item.request_id)) {
            result.status = TC_STATUS_CANCELLED;
        } else {
            auto engine = GetEngine();
            result.status = engine->Translate(
                item.source_text,
                item.source_lang,
                item.target_lang,
                item.context_window,
                stop_token,
                result.translated_text);
        }

        if (result.status == TC_STATUS_OK) {
            if (result_queue_->Push(std::move(result)) == TC_STATUS_OK) {
                notifier_.NotifyResultAvailable();
            }
        }
    }
}

TC_Status TranslationEngineCore::SetTargetLanguage(const wchar_t* target_language) {
    if (!target_language || target_language[0] == L'\0') {
        return TC_STATUS_INVALID_ARG;
    }
    std::lock_guard<std::mutex> lock(engine_mutex_);
    default_target_language_ = target_language;
    return TC_STATUS_OK;
}

TC_Status TranslationEngineCore::ConfigureEngine(const TC_EngineConfig* config) {
    if (!config || config->struct_size != sizeof(TC_EngineConfig) || config->abi_version != TC_ABI_VERSION) {
        return TC_STATUS_INVALID_ARG;
    }

    std::shared_ptr<ITranslationEngine> new_engine;
    switch (config->engine_type) {
        case TC_ENGINE_MOCK: {
            new_engine = std::make_shared<MockTranslationEngine>();
            break;
        }
        case TC_ENGINE_LOCAL:
        case TC_ENGINE_CLOUD: {
            if (!config->endpoint || config->endpoint[0] == L'\0') {
                return TC_STATUS_INVALID_ARG;
            }
            OpenAICompatConfig engine_cfg;
            engine_cfg.endpoint = config->endpoint;
            if (config->api_key) {
                engine_cfg.api_key = config->api_key;
            }
            if (config->model) {
                engine_cfg.model = config->model;
            }
            engine_cfg.timeout_ms = config->timeout_ms;
            new_engine = std::make_shared<OpenAICompatEngine>(std::move(engine_cfg));
            break;
        }
        default:
            return TC_STATUS_INVALID_ARG;
    }

    std::lock_guard<std::mutex> lock(engine_mutex_);
    engine_ = std::move(new_engine);
    return TC_STATUS_OK;
}

std::shared_ptr<ITranslationEngine> TranslationEngineCore::GetEngine() const {
    std::lock_guard<std::mutex> lock(engine_mutex_);
    if (!engine_) {
        // Avoid allocating a fresh fallback engine for every work item.
        static const auto fallback_engine = std::make_shared<MockTranslationEngine>();
        return fallback_engine;
    }
    return engine_;
}

TC_Status TranslationEngineCore::StartAudioCapture(int32_t audio_source, const char* asr_model_path, TC_TranscriptCallback transcript) {
    if (!initialized_.load(std::memory_order_acquire)) {
        return TC_STATUS_NOT_INITIALIZED;
    }
    if (audio_source < 0 || audio_source > 2) {
        return TC_STATUS_INVALID_ARG;
    }

    StopAudioCapture();

    std::lock_guard<std::mutex> lock(audio_mutex_);
    auto engine = std::make_unique<WhisperDllAsrEngine>();
    if (!asr_model_path || !*asr_model_path || !engine->Initialize(asr_model_path)) {
        return TC_STATUS_INVALID_ARG;
    }
    asr_engine_ = std::move(engine);

    {
        std::lock_guard<std::mutex> qlock(asr_queue_mutex_);
        asr_segment_queue_.clear();
    }

    asr_thread_ = std::jthread([this, transcript](std::stop_token st) { AsrWorkerLoop(st, transcript); });

    audio_capture_ = std::make_unique<WasapiCapture>();
    const auto src = static_cast<AudioSource>(audio_source);
    WasapiCapture::SegmentCallback preview;
    if (transcript) {
        preview = [this](std::vector<float>&& samples) {
            std::lock_guard<std::mutex> lock(asr_queue_mutex_);
            if (!asr_segment_queue_.empty()) return;
            asr_segment_queue_.push_back({std::move(samples), true});
            asr_queue_cv_.notify_one();
        };
    }
    if (!audio_capture_->Start(src, [this](std::vector<float>&& segment) {
            {
                std::lock_guard<std::mutex> qlock(asr_queue_mutex_);
                if (!asr_segment_queue_.empty() && asr_segment_queue_.back().partial)
                    asr_segment_queue_.pop_back();
                if (asr_segment_queue_.size() >= 2) {
                    asr_segment_queue_.pop_front();
                }
                asr_segment_queue_.push_back({std::move(segment), false});
            }
            asr_queue_cv_.notify_one();
        }, {}, std::move(preview))) {
        asr_thread_.request_stop();
        asr_queue_cv_.notify_all();
        if (asr_thread_.joinable()) {
            asr_thread_.join();
        }
        audio_capture_.reset();
        asr_engine_.reset();
        return TC_STATUS_INTERNAL_ERROR;
    }

    return TC_STATUS_OK;
}

TC_Status TranslationEngineCore::StopAudioCapture() {
    std::lock_guard<std::mutex> lock(audio_mutex_);
    if (audio_capture_) {
        audio_capture_->Stop();
        audio_capture_.reset();
    }
    if (asr_thread_.joinable()) {
        asr_thread_.request_stop();
        asr_queue_cv_.notify_all();
        asr_thread_.join();
    }
    {
        std::lock_guard<std::mutex> qlock(asr_queue_mutex_);
        asr_segment_queue_.clear();
    }
    asr_engine_.reset();
    return TC_STATUS_OK;
}

void TranslationEngineCore::AsrWorkerLoop(std::stop_token stop_token, TC_TranscriptCallback transcript) {
    while (!stop_token.stop_requested()) {
        bool partial = false;
        std::vector<float> segment;
        {
            std::unique_lock<std::mutex> qlock(asr_queue_mutex_);
            asr_queue_cv_.wait(qlock, [&] {
                return stop_token.stop_requested() || !asr_segment_queue_.empty();
            });
            if (stop_token.stop_requested()) {
                break;
            }
            if (!asr_segment_queue_.empty()) {
                partial = asr_segment_queue_.front().partial;
                segment = std::move(asr_segment_queue_.front().samples);
                asr_segment_queue_.pop_front();
            }
        }

        if (segment.empty() || !asr_engine_) {
            continue;
        }

        OutputDebugStringA(("[TranslationCore] ASR segment samples=" + std::to_string(segment.size()) + "\n").c_str());
        const std::string text = asr_engine_->Transcribe(segment.data(), segment.size());
        if (transcript && !partial && text.empty()) transcript(L"", 0);
        if (!text.empty() && initialized_.load(std::memory_order_acquire)) {
            const int wlen = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
            if (wlen > 0) {
                std::wstring wtext(static_cast<size_t>(wlen), L'\0');
                MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), wtext.data(), wlen);
                if (transcript) {
                    transcript(wtext.c_str(), partial);
                    continue;
                }
                std::wstring target_lang;
                {
                    std::lock_guard<std::mutex> lock(engine_mutex_);
                    target_lang = default_target_language_;
                }
                TC_Request req{};
                req.struct_size = sizeof(TC_Request);
                req.abi_version = TC_ABI_VERSION;
                req.priority = TC_PRIORITY_P1;
                req.flags = TC_FLAG_NONE;
                req.source_text = wtext.c_str();
                req.target_lang = target_lang.empty() ? nullptr : target_lang.c_str();
                uint64_t req_id = 0;
                Submit(&req, &req_id);
            }
        }
    }
}

} // namespace tc
