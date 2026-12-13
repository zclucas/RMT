#include "audio/WasapiCapture.h"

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

void ResampleLinear(const std::vector<float>& in, uint32_t in_rate, std::vector<float>& out, uint32_t out_rate) {
    out.clear();
    if (in.empty() || in_rate == 0 || out_rate == 0) {
        return;
    }
    if (in_rate == out_rate) {
        out = in;
        return;
    }
    const double ratio = static_cast<double>(in_rate) / static_cast<double>(out_rate);
    const size_t out_count = static_cast<size_t>(static_cast<double>(in.size()) / ratio);
    if (out_count == 0) {
        return;
    }
    out.resize(out_count);
    for (size_t i = 0; i < out_count; ++i) {
        const double src_pos = static_cast<double>(i) * ratio;
        const size_t idx0 = static_cast<size_t>(src_pos);
        const size_t idx1 = std::min(idx0 + 1, in.size() - 1);
        const float frac = static_cast<float>(src_pos - static_cast<double>(idx0));
        out[i] = in[idx0] * (1.0f - frac) + in[idx1] * frac;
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
    }
    {
        std::lock_guard<std::mutex> lock(vad_mutex_);
        segment_buffer_.clear();
        in_speech_ = false;
        silence_samples_ = 0;
    }

    running_.store(true, std::memory_order_release);

    if (source_ == AudioSource::SystemLoopback || source_ == AudioSource::Both) {
        loopback_thread_ = std::jthread([this](std::stop_token) {
            CaptureLoop(true, 0);
        });
    }
    if (source_ == AudioSource::Microphone || source_ == AudioSource::Both) {
        mic_thread_ = std::jthread([this](std::stop_token) {
            CaptureLoop(false, 1);
        });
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

void WasapiCapture::CaptureLoop(bool loopback, int stream_index) {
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

    std::vector<float> mono_buf;
    std::vector<float> resampled_buf;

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
                ResampleLinear(mono_buf, mix_format->nSamplesPerSec, resampled_buf, kTargetSampleRate);
                if (!resampled_buf.empty()) {
                    OnPcm16kChunk(resampled_buf.data(), resampled_buf.size(), stream_index);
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

        const size_t ready = std::min(mix_buf_0_.size(), mix_buf_1_.size());
        if (ready >= kVadFrameSamples) {
            mixed.resize(ready);
            for (size_t i = 0; i < ready; ++i) {
                mixed[i] = std::clamp(mix_buf_0_[i] + mix_buf_1_[i], -1.0f, 1.0f);
            }
            mix_buf_0_.erase(mix_buf_0_.begin(), mix_buf_0_.begin() + static_cast<ptrdiff_t>(ready));
            mix_buf_1_.erase(mix_buf_1_.begin(), mix_buf_1_.begin() + static_cast<ptrdiff_t>(ready));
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
