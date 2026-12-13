#pragma once

#include "asr/IAsrEngine.h"

#include <mutex>
#include <string>

struct whisper_context;

namespace tc {

class WhisperDllAsrEngine final : public IAsrEngine {
public:
    WhisperDllAsrEngine() = default;
    ~WhisperDllAsrEngine() override;

    WhisperDllAsrEngine(const WhisperDllAsrEngine&) = delete;
    WhisperDllAsrEngine& operator=(const WhisperDllAsrEngine&) = delete;

    bool Initialize(const std::string& model_path) override;
    std::string Transcribe(const float* pcm_16khz, size_t sample_count) override;

private:
    std::mutex mutex_;
    whisper_context* ctx_ = nullptr;
};

} // namespace tc
