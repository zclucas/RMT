#pragma once

#include <cstddef>
#include <string>

namespace tc {

class IAsrEngine {
public:
    virtual ~IAsrEngine() = default;

    // Initialize ASR engine with model path (UTF-8). Returns true on success.
    virtual bool Initialize(const std::string& model_path) = 0;

    // Transcribe 16kHz mono float PCM into UTF-8 text. Returns empty string on failure or silence.
    virtual std::string Transcribe(const float* pcm_16khz, size_t sample_count) = 0;
};

} // namespace tc
