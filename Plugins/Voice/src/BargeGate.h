#pragma once
#include <memory>
#include <array>

void* EchoNew();
void EchoDelete(void*);
void EchoProcess(void*, const float*, float*);

// Only the render thread writes the reference. The decoder owns AEC and VAD.
// Keep inference, resampling and mic processing off the WASAPI render thread.
class BargeGate {
    std::mutex mx;
    std::vector<float> rendered;
    int rate = 0, fromRate = 0;
    const SherpaOnnxLinearResampler* converter = nullptr;
    const SherpaOnnxVoiceActivityDetector* vad = nullptr;
    void* echo = nullptr;
    std::deque<float> ref, pending, history;
    std::atomic<int> state{0}; // 0 off, 1 monitoring, 2 near-end speech, -1 failed
    int frames = 0;

    void PullReference() {
        std::vector<float> data;
        int hz;
        {
            std::lock_guard<std::mutex> lk(mx);
            data.swap(rendered);
            hz = rate;
        }
        if (data.empty()) return;
        if (fromRate != hz) {
            if (converter) SherpaOnnxDestroyLinearResampler(converter);
            converter = hz == 16000 ? nullptr : SherpaOnnxCreateLinearResampler(hz, 16000, 0, 0);
            fromRate = hz;
        }
        if (hz == 16000) ref.insert(ref.end(), data.begin(), data.end());
        else if (converter) {
            auto* out = SherpaOnnxLinearResamplerResample(converter, data.data(), int(data.size()), 0);
            if (!out) { state = -1; return; }
            if (out->n) ref.insert(ref.end(), out->samples, out->samples + out->n);
            SherpaOnnxLinearResamplerResampleFree(out);
        } else { state = -1; return; }
        while (ref.size() > 4800) ref.pop_front();
    }
public:
    int State() const { return state.load(); }

    bool Begin(const std::string& model) {
        if (model.empty()) return false;
        SherpaOnnxVadModelConfig cfg{};
        cfg.sample_rate = 16000;
        cfg.num_threads = 1;
        cfg.provider = "cpu";
        cfg.silero_vad.model = model.c_str();
        cfg.silero_vad.window_size = 512;
        cfg.silero_vad.threshold = 0.65f;
        cfg.silero_vad.min_speech_duration = 0.28f;
        cfg.silero_vad.min_silence_duration = 0.15f;
        cfg.silero_vad.max_speech_duration = 10.f;
        vad = SherpaOnnxCreateVoiceActivityDetector(&cfg, 15.f);
        if (!vad) return false;
        echo = EchoNew();
        frames = 0;
        state = 1;
        return true;
    }

    void Render(const std::vector<float>& audio, int hz) {
        if (state <= 0) return;
        std::lock_guard<std::mutex> lk(mx);
        if (state <= 0) return;
        if (rate != hz || rendered.size() > size_t(hz)) rendered.clear();
        rate = hz;
        rendered.insert(rendered.end(), audio.begin(), audio.end());
    }

    // Consume complete 10 ms frames. Until VAD confirms speech no audio
    // reaches the recognizer. Keep 500 ms to include the first syllable.
    void Filter(std::vector<float>& audio) {
        if (!state) return;
        if (state < 0) { audio.clear(); return; }
        try {
            PullReference();
            pending.insert(pending.end(), audio.begin(), audio.end());
            audio.clear();
            while (pending.size() >= 160 && state > 0) {
                float mic[160], playback[160]{};
                for (int i = 0; i < 160; ++i) {
                    mic[i] = pending.front(); pending.pop_front();
                    if (!ref.empty()) { playback[i] = ref.front(); ref.pop_front(); }
                }
                EchoProcess(echo, playback, mic);
                if (state == 2) {
                    audio.insert(audio.end(), mic, mic + 160);
                    continue;
                }
                history.insert(history.end(), mic, mic + 160);
                while (history.size() > 8000) history.pop_front();
                ++frames;
                SherpaOnnxVoiceActivityDetectorAcceptWaveform(vad, mic, 160);
                if (frames >= 40 && SherpaOnnxVoiceActivityDetectorDetected(vad)) {
                    audio.assign(history.begin(), history.end());
                    history.clear();
                    state = 2;
                }
                while (!SherpaOnnxVoiceActivityDetectorEmpty(vad))
                    SherpaOnnxVoiceActivityDetectorPop(vad);
            }
        } catch (...) { audio.clear(); state = -1; }
    }

    // Called only after joining the decode thread.
    void End() {
        state = 0;
        { std::lock_guard<std::mutex> lk(mx); rendered.clear(); }
        if (vad) SherpaOnnxDestroyVoiceActivityDetector(vad);
        if (converter) SherpaOnnxDestroyLinearResampler(converter);
        EchoDelete(echo);
        echo = nullptr; vad = nullptr; converter = nullptr; fromRate = 0;
        history.clear(); pending.clear(); ref.clear();
    }
};
