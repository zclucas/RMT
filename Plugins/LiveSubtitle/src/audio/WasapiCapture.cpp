#include "audio/WasapiCapture.h"
#include "audio/LinearResampler.h"

#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <ksmedia.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

namespace tc {

namespace {

constexpr uint32_t kTargetSampleRate = 16000;
constexpr size_t kVadFrameSamples = 320; // 20ms at 16kHz

template <typename T>
struct ComPtr {
    T* ptr = nullptr;
    ~ComPtr() { Reset(); }
    ComPtr() = default;
    ComPtr(const ComPtr&) = delete;
    ComPtr& operator=(const ComPtr&) = delete;
    void Reset() {
        if (ptr) {
            ptr->Release();
            ptr = nullptr;
        }
    }
    T** Put() {
        Reset();
        return &ptr;
    }
    T* operator->() const { return ptr; }
    explicit operator bool() const { return ptr != nullptr; }
};

bool IsFloatFormat(const WAVEFORMATEX* fmt) {
    if (fmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
        return true;
    }
    if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE && fmt->cbSize >= 22) {
        const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
        return IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT) != 0;
    }
    return false;
}

bool IsPcm16Format(const WAVEFORMATEX* fmt) {
    if (fmt->wFormatTag == WAVE_FORMAT_PCM && fmt->wBitsPerSample == 16) {
        return true;
    }
    if (fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE && fmt->cbSize >= 22) {
        const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(fmt);
        return IsEqualGUID(ext->SubFormat, KSDATAFORMAT_SUBTYPE_PCM) && fmt->wBitsPerSample == 16;
    }
    return false;
}

void ConvertToMonoFloat(const BYTE* data, UINT32 num_frames, const WAVEFORMATEX* fmt, std::vector<float>& out_mono) {
    out_mono.clear();
    if (!data || num_frames == 0 || fmt->nChannels == 0) {
        return;
    }
    out_mono.resize(num_frames, 0.0f);
    const UINT16 channels = fmt->nChannels;
    const float inv_ch = 1.0f / static_cast<float>(channels);

    if (IsFloatFormat(fmt) && fmt->wBitsPerSample == 32) {
        const auto* samples = reinterpret_cast<const float*>(data);
        for (UINT32 i = 0; i < num_frames; ++i) {
            float sum = 0.0f;
            for (UINT16 c = 0; c < channels; ++c) {
                sum += samples[i * channels + c];
            }
            out_mono[i] = sum * inv_ch;
        }
    } else if (IsPcm16Format(fmt)) {
        const auto* samples = reinterpret_cast<const int16_t*>(data);
        constexpr float inv_i16 = 1.0f / 32768.0f;
        for (UINT32 i = 0; i < num_frames; ++i) {
            float sum = 0.0f;
            for (UINT16 c = 0; c < channels; ++c) {
                sum += static_cast<float>(samples[i * channels + c]) * inv_i16;
            }
            out_mono[i] = sum * inv_ch;
        }
    }
}

float ComputeRms(const float* samples, size_t count) {
    if (!samples || count == 0) {
        return 0.0f;
    }
    double sum_sq = 0.0;
    for (size_t i = 0; i < count; ++i) {
        const double s = static_cast<double>(samples[i]);
        sum_sq += s * s;
    }
    return static_cast<float>(std::sqrt(sum_sq / static_cast<double>(count)));
}

} // namespace

WasapiCapture::~WasapiCapture() {
    Stop();
}

bool WasapiCapture::Start(AudioSource source, SegmentCallback callback, VadConfig vad_config) {
    Stop();
    if (!callback) {
        return false;
    }

    source_ = source;
    callback_ = std::move(callback);
    vad_config_ = vad_config;

    {
        std::lock_guard<std::mutex> lock(mix_mutex_);
        mix_buf_0_.clear();
        mix_buf_1_.clear();
        mix_head_0_ = 0;
        mix_head_1_ = 0;
    }
    {
        std::lock_guard<std::mutex> lock(vad_mutex_);
        segment_buffer_.clear();
        in_speech_ = false;
        silence_samples_ = 0;
    }

    running_.store(true, std::memory_order_release);

    auto launch = [this](std::jthread& thread, bool loopback) {
        std::promise<bool> ready;
        auto started = ready.get_future();
        thread = std::jthread([this, loopback, ready = std::move(ready)]() mutable {
            try {
                CaptureLoop(loopback, loopback ? 0 : 1, std::move(ready));
            } catch (...) {
                // Destroying the unfulfilled promise signals initialization failure.
            }
        });
        try {
            return started.get();
        } catch (const std::future_error&) {
            return false;
        }
    };
    if ((source_ != AudioSource::Microphone && !launch(loopback_thread_, true)) ||
        (source_ != AudioSource::SystemLoopback && !launch(mic_thread_, false))) {
        Stop();
        return false;
    }
    return true;
}

void WasapiCapture::Stop() {
    if (!running_.exchange(false, std::memory_order_acq_rel)) {
        return;
    }

    if (loopback_thread_.joinable()) {
        loopback_thread_.join();
    }
    if (mic_thread_.joinable()) {
        mic_thread_.join();
    }

    FlushSegment();
}

void WasapiCapture::CaptureLoop(bool loopback, int stream_index, std::promise<bool> ready) {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    const bool com_init = SUCCEEDED(hr);

    ComPtr<IMMDeviceEnumerator> enumerator;
    hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                          __uuidof(IMMDeviceEnumerator), reinterpret_cast<void**>(enumerator.Put()));
    if (FAILED(hr) || !enumerator) {
        if (com_init) CoUninitialize();
        return;
    }

    ComPtr<IMMDevice> device;
    const EDataFlow flow = loopback ? eRender : eCapture;
    hr = enumerator->GetDefaultAudioEndpoint(flow, eConsole, device.Put());
    if (FAILED(hr) || !device) {
        if (com_init) CoUninitialize();
        return;
    }

    ComPtr<IAudioClient> audio_client;
    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(audio_client.Put()));
    if (FAILED(hr) || !audio_client) {
        if (com_init) CoUninitialize();
        return;
    }

    WAVEFORMATEX* mix_format = nullptr;
    hr = audio_client->GetMixFormat(&mix_format);
    if (FAILED(hr) || !mix_format) {
        if (com_init) CoUninitialize();
        return;
    }

    const DWORD stream_flags = loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0;
    constexpr REFERENCE_TIME hns_buffer_duration = 1000000; // 100ms
    hr = audio_client->Initialize(AUDCLNT_SHAREMODE_SHARED, stream_flags,
                                  hns_buffer_duration, 0, mix_format, nullptr);
    if (FAILED(hr)) {
        CoTaskMemFree(mix_format);
        if (com_init) CoUninitialize();
        return;
    }

    ComPtr<IAudioCaptureClient> capture_client;
    hr = audio_client->GetService(__uuidof(IAudioCaptureClient),
                                  reinterpret_cast<void**>(capture_client.Put()));
    if (FAILED(hr) || !capture_client) {
        CoTaskMemFree(mix_format);
        if (com_init) CoUninitialize();
        return;
    }

    hr = audio_client->Start();
    if (FAILED(hr)) {
        CoTaskMemFree(mix_format);
        if (com_init) CoUninitialize();
        return;
    }

    ready.set_value(true);
    std::vector<float> mono_buf;
    std::vector<float> resampled_buf;
    LinearResampler resampler(mix_format->nSamplesPerSec, kTargetSampleRate);

    while (running_.load(std::memory_order_acquire)) {
        UINT32 packet_length = 0;
        hr = capture_client->GetNextPacketSize(&packet_length);
        if (FAILED(hr)) {
            break;
        }

        if (packet_length == 0) {
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
            continue;
        }

        while (packet_length > 0 && running_.load(std::memory_order_acquire)) {
            BYTE* data = nullptr;
            UINT32 num_frames = 0;
            DWORD flags = 0;

            hr = capture_client->GetBuffer(&data, &num_frames, &flags, nullptr, nullptr);
            if (FAILED(hr)) {
                break;
            }

            if (num_frames > 0) {
                if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
                    mono_buf.assign(num_frames, 0.0f);
                } else {
                    ConvertToMonoFloat(data, num_frames, mix_format, mono_buf);
                }
                if (mix_format->nSamplesPerSec == kTargetSampleRate) {
                    OnPcm16kChunk(mono_buf.data(), mono_buf.size(), stream_index);
                } else {
                    resampler.Process(mono_buf.data(), mono_buf.size(), resampled_buf);
                    if (!resampled_buf.empty()) {
                        OnPcm16kChunk(resampled_buf.data(), resampled_buf.size(), stream_index);
                    }
                }
            }

            capture_client->ReleaseBuffer(num_frames);
            hr = capture_client->GetNextPacketSize(&packet_length);
            if (FAILED(hr)) {
                break;
            }
        }
    }

    audio_client->Stop();
    CoTaskMemFree(mix_format);
    if (com_init) {
        CoUninitialize();
    }
}

void WasapiCapture::OnPcm16kChunk(const float* samples, size_t count, int stream_index) {
    if (!samples || count == 0) {
        return;
    }

    if (source_ != AudioSource::Both) {
        ProcessVadFrame(samples, count);
        return;
    }

    std::vector<float> mixed;
    {
        std::lock_guard<std::mutex> lock(mix_mutex_);
        auto& target = (stream_index == 0) ? mix_buf_0_ : mix_buf_1_;
        target.insert(target.end(), samples, samples + count);

        const size_t available_0 = mix_buf_0_.size() - mix_head_0_;
        const size_t available_1 = mix_buf_1_.size() - mix_head_1_;
        const size_t ready = std::min(available_0, available_1);
        if (ready >= kVadFrameSamples) {
            mixed.resize(ready);
            const float* stream_0 = mix_buf_0_.data() + mix_head_0_;
            const float* stream_1 = mix_buf_1_.data() + mix_head_1_;
            for (size_t i = 0; i < ready; ++i) {
                mixed[i] = std::clamp(stream_0[i] + stream_1[i], -1.0f, 1.0f);
            }
            mix_head_0_ += ready;
            mix_head_1_ += ready;

            // Compact only after a sizeable prefix has been consumed. This
            // changes the old per-packet O(n) erase into an occasional copy.
            if (mix_head_0_ == mix_buf_0_.size()) {
                mix_buf_0_.clear();
                mix_head_0_ = 0;
            } else if (mix_head_0_ >= 8192) {
                mix_buf_0_.erase(mix_buf_0_.begin(), mix_buf_0_.begin() + static_cast<ptrdiff_t>(mix_head_0_));
                mix_head_0_ = 0;
            }
            if (mix_head_1_ == mix_buf_1_.size()) {
                mix_buf_1_.clear();
                mix_head_1_ = 0;
            } else if (mix_head_1_ >= 8192) {
                mix_buf_1_.erase(mix_buf_1_.begin(), mix_buf_1_.begin() + static_cast<ptrdiff_t>(mix_head_1_));
                mix_head_1_ = 0;
            }
        }
    }

    if (!mixed.empty()) {
        ProcessVadFrame(mixed.data(), mixed.size());
    }
}

void WasapiCapture::ProcessVadFrame(const float* frame_16k, size_t count) {
    std::vector<float> ready_segment;
    {
        std::lock_guard<std::mutex> lock(vad_mutex_);
        const size_t max_samples = (static_cast<size_t>(vad_config_.max_segment_ms) * kTargetSampleRate) / 1000;
        const size_t silence_limit = (static_cast<size_t>(vad_config_.silence_duration_ms) * kTargetSampleRate) / 1000;
        const size_t min_samples = (static_cast<size_t>(vad_config_.min_segment_ms) * kTargetSampleRate) / 1000;

        size_t offset = 0;
        while (offset < count) {
            const size_t chunk = std::min(kVadFrameSamples, count - offset);
            const float rms = ComputeRms(frame_16k + offset, chunk);
            const bool is_speech = rms >= vad_config_.speech_rms_threshold;

            if (is_speech) {
                in_speech_ = true;
                silence_samples_ = 0;
                segment_buffer_.insert(segment_buffer_.end(), frame_16k + offset, frame_16k + offset + chunk);
            } else if (in_speech_) {
                segment_buffer_.insert(segment_buffer_.end(), frame_16k + offset, frame_16k + offset + chunk);
                silence_samples_ += chunk;
                if (silence_samples_ >= silence_limit) {
                    if (segment_buffer_.size() >= min_samples) {
                        ready_segment = std::move(segment_buffer_);
                    }
                    segment_buffer_.clear();
                    in_speech_ = false;
                    silence_samples_ = 0;
                    break;
                }
            }

            if (in_speech_ && segment_buffer_.size() >= max_samples) {
                ready_segment = std::move(segment_buffer_);
                segment_buffer_.clear();
                in_speech_ = false;
                silence_samples_ = 0;
                break;
            }

            offset += chunk;
        }
    }

    if (!ready_segment.empty() && callback_) {
        callback_(std::move(ready_segment));
    }
}

void WasapiCapture::FlushSegment() {
    std::vector<float> ready_segment;
    {
        std::lock_guard<std::mutex> lock(vad_mutex_);
        const size_t min_samples = (static_cast<size_t>(vad_config_.min_segment_ms) * kTargetSampleRate) / 1000;
        if (in_speech_ && segment_buffer_.size() >= min_samples) {
            ready_segment = std::move(segment_buffer_);
        }
        segment_buffer_.clear();
        in_speech_ = false;
        silence_samples_ = 0;
    }

    if (!ready_segment.empty() && callback_) {
        callback_(std::move(ready_segment));
    }
}

} // namespace tc
