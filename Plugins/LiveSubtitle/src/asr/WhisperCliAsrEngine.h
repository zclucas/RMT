#pragma once

#include "asr/IAsrEngine.h"

#include <string>

namespace tc {

class WhisperCliAsrEngine final : public IAsrEngine {
public:
    WhisperCliAsrEngine() = default;
    ~WhisperCliAsrEngine() override = default;

    bool Initialize(const std::string& model_path) override;
    std::string Transcribe(const float* pcm_16khz, size_t sample_count) override;

private:
    std::wstring FindWhisperCli() const;

    std::wstring exe_path_;
    std::wstring model_path_w_;
    bool ready_{false};
};

} // namespace tc
