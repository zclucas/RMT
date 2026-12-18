#pragma once

#include <atomic>
#include <cstdint>
#include <functional>
#include <future>
#include <mutex>
#include <thread>
#include <vector>

namespace tc {

enum class AudioSource : int32_t {
    SystemLoopback = 0,
    Microphone = 1,
    Both = 2
};

struct VadConfig {
    bool raw_pcm = false;
    float speech_rms_threshold = 0.002f;
    uint32_t silence_duration_ms = 220;
    uint32_t max_segment_ms = 2600;
    uint32_t min_segment_ms = 250;
};

class WasapiCapture {
public:
    using SegmentCallback = std::function<void(std::vector<float>&& pcm_16khz)>;

    WasapiCapture() = default;
    ~WasapiCapture();

    WasapiCapture(const WasapiCapture&) = delete;
    WasapiCapture& operator=(const WasapiCapture&) = delete;

    bool Start(AudioSource source, SegmentCallback callback, VadConfig vad_config = {}, SegmentCallback preview = {});
    void Stop();
    bool IsRunning() const { return running_.load(std::memory_order_acquire); }

private:
    void CaptureLoop(bool loopback, int stream_index, std::promise<bool> ready);
    void OnPcm16kChunk(const float* samples, size_t count, int stream_index);
    void ProcessVadFrame(const float* frame_16k, size_t count);
    void FlushSegment();

    std::atomic<bool> running_{false};
    AudioSource source_{AudioSource::SystemLoopback};
    SegmentCallback callback_;
    SegmentCallback preview_;
    bool preview_sent_{false};
    VadConfig vad_config_;

    std::jthread loopback_thread_;
    std::jthread mic_thread_;

    // Mixing buffers when source == Both
    std::mutex mix_mutex_;
    std::vector<float> mix_buf_0_;
    std::vector<float> mix_buf_1_;
    size_t mix_head_0_ = 0;
    size_t mix_head_1_ = 0;

    // VAD state (protected by vad_mutex_)
    std::mutex vad_mutex_;
    std::vector<float> segment_buffer_;
    bool in_speech_{false};
    size_t silence_samples_{0};
    size_t voiced_samples_{0};
    float recent_peak_{0};
};

} // namespace tc
