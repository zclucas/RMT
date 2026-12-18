#include "asr/WhisperDllAsrEngine.h"

#include "whisper.h"

#include <algorithm>
#include <cctype>
#include <thread>

namespace tc {

namespace {

std::string TrimUtf8(std::string s) {
    auto not_space = [](unsigned char ch) { return !std::isspace(ch); };
    s.erase(s.begin(), std::find_if(s.begin(), s.end(), not_space));
    s.erase(std::find_if(s.rbegin(), s.rend(), not_space).base(), s.end());
    return s;
}

} // namespace

WhisperDllAsrEngine::~WhisperDllAsrEngine() {
    std::lock_guard<std::mutex> lock(mutex_);
    if (ctx_) {
        whisper_free(ctx_);
        ctx_ = nullptr;
    }
}

bool WhisperDllAsrEngine::Initialize(const std::string& model_path) {
    if (model_path.empty()) {
        return false;
    }

    std::lock_guard<std::mutex> lock(mutex_);
    if (ctx_) {
        whisper_free(ctx_);
        ctx_ = nullptr;
    }

    whisper_context_params cparams = whisper_context_default_params();
    ctx_ = whisper_init_from_file_with_params(model_path.c_str(), cparams);
    return ctx_ != nullptr;
}

std::string WhisperDllAsrEngine::Transcribe(const float* pcm_16khz, size_t sample_count) {
    if (!pcm_16khz || sample_count == 0) {
        return {};
    }

    std::lock_guard<std::mutex> lock(mutex_);
    if (!ctx_) {
        return {};
    }

    whisper_full_params wparams = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    wparams.language = "auto";
    // 20 ms 一个编码帧。短段仍预留静音上下文，长音频保持完整窗口。
    if (sample_count <= 4 * 16000 && whisper_n_audio_ctx(ctx_) >= 384)
        wparams.audio_ctx = 384;
    wparams.no_timestamps = true;
    wparams.suppress_nst = true;
    wparams.print_progress = false;
    wparams.print_realtime = false;
    wparams.print_timestamps = false;
    wparams.print_special = false;

    // Whisper's default thread count is conservative on some builds. Use the
    // available CPU parallelism for real-time ASR, while leaving one logical
    // processor free and capping at 8 to avoid excessive oversubscription.
    static const int whisper_threads = [] {
        const unsigned int detected = std::thread::hardware_concurrency();
        const unsigned int usable = detected > 1 ? detected - 1 : 1;
        return static_cast<int>(std::clamp(usable, 1u, 8u));
    }();
    wparams.n_threads = whisper_threads;

    if (whisper_full(ctx_, wparams, pcm_16khz, static_cast<int>(sample_count)) != 0) {
        return {};
    }

    std::string result;
    const int n_segments = whisper_full_n_segments(ctx_);
    for (int i = 0; i < n_segments; ++i) {
        const char* text = whisper_full_get_segment_text(ctx_, i);
        if (text) {
            result += text;
        }
    }
    return TrimUtf8(std::move(result));
}

} // namespace tc
