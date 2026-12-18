#pragma once

#include <windows.h>
#include <sherpa-onnx/c-api/c-api.h>
#include <array>
#include <utility>
#include <condition_variable>
#include <string>
#include "audio/WasapiCapture.h"
#include "SubtitlePhrases.h"

class OnlineAsr {
    HMODULE dll{};
#define ONLINE_API(name) decltype(&SherpaOnnx##name) name{}
    ONLINE_API(CreateOnlineRecognizer);
    ONLINE_API(DestroyOnlineRecognizer);
    ONLINE_API(CreateOnlineStream);
    ONLINE_API(DestroyOnlineStream);
    ONLINE_API(OnlineStreamAcceptWaveform);
    ONLINE_API(IsOnlineStreamReady);
    ONLINE_API(DecodeOnlineStream);
    ONLINE_API(GetOnlineStreamResult);
    ONLINE_API(DestroyOnlineRecognizerResult);
    ONLINE_API(OnlineStreamIsEndpoint);
    ONLINE_API(OnlineStreamReset);
#undef ONLINE_API
    const SherpaOnnxOnlineRecognizer* recognizer{};
    const SherpaOnnxOnlineStream* stream{};
    tc::WasapiCapture capture;
    std::mutex mutex;
    std::condition_variable wake;
    std::vector<float> pending;
    bool stopping{}, dropped{};
    std::thread worker;
    SubtitlePhrases phrases;
    int64_t samplesSeen{}, streamStart{};

public:
    using Report = void (*)(const std::wstring&, bool, DWORD);
    ~OnlineAsr() {
        capture.Stop();
        {
            std::lock_guard lock(mutex);
            stopping = true;
        }
        wake.notify_one();
        if (worker.joinable()) worker.join();
        if (stream) DestroyOnlineStream(stream);
        if (recognizer) DestroyOnlineRecognizer(recognizer);
        if (dll) FreeLibrary(dll);
    }

    bool Load(const std::wstring& path, const std::array<std::string,4>& files) {
        dll = LoadLibraryExW(path.c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!dll) return false;
#define BIND(name) if (!(name = reinterpret_cast<decltype(name)>(GetProcAddress(dll, "SherpaOnnx" #name)))) return false
        BIND(CreateOnlineRecognizer);
        BIND(DestroyOnlineRecognizer);
        BIND(CreateOnlineStream);
        BIND(DestroyOnlineStream);
        BIND(OnlineStreamAcceptWaveform);
        BIND(IsOnlineStreamReady);
        BIND(DecodeOnlineStream);
        BIND(GetOnlineStreamResult);
        BIND(DestroyOnlineRecognizerResult);
        BIND(OnlineStreamIsEndpoint);
        BIND(OnlineStreamReset);
#undef BIND
        SherpaOnnxOnlineRecognizerConfig config{};
        config.feat_config.sample_rate = 16000;
        config.feat_config.feature_dim = 80;
        auto& model = config.model_config;
        if (files[1].empty()) model.zipformer2_ctc.model = files[0].c_str();
        else {
            model.transducer.encoder = files[0].c_str();
            model.transducer.decoder = files[1].c_str();
            model.transducer.joiner = files[2].c_str();
        }
        model.tokens = files[3].c_str();
        model.num_threads = 2;
        model.provider = "cpu";
        config.decoding_method = "greedy_search";
        config.enable_endpoint = 1;
        config.rule1_min_trailing_silence = 1.6f;
        config.rule2_min_trailing_silence = 0.48f;
        config.rule3_min_utterance_length = 60.f;
        recognizer = CreateOnlineRecognizer(&config);
        return recognizer && (stream = CreateOnlineStream(recognizer));
    }

    void Feed(const std::vector<float>& samples, Report report) {
        samplesSeen += samples.size();
        OnlineStreamAcceptWaveform(stream, 16000, samples.data(), static_cast<int>(samples.size()));
        while (IsOnlineStreamReady(recognizer, stream)) {
            const auto begin = std::chrono::steady_clock::now();
            DecodeOnlineStream(recognizer, stream);
            const auto* result = GetOnlineStreamResult(recognizer, stream);
            if (!result) continue;
            std::string text = result->text ? result->text : "";
            DestroyOnlineRecognizerResult(result);
            const bool endpoint = OnlineStreamIsEndpoint(recognizer, stream) != 0;
            const bool force = samplesSeen - streamStart >= 16000 * 60;
            int n = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
            std::wstring wide(n, 0);
            if (n) MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), wide.data(), n);
            const auto elapsed = std::chrono::steady_clock::now() - begin;
            const auto decodeMs = static_cast<DWORD>(std::chrono::duration_cast<std::chrono::milliseconds>(elapsed).count());
            phrases.Update(wide, samplesSeen / 16, endpoint, force,
                [=](const std::wstring& s, bool partial) { report(s, partial, decodeMs); });
            if (force || (endpoint && !phrases.Active())) {
                OnlineStreamReset(recognizer, stream);
                phrases.Reset();
                streamStart = samplesSeen;
            }
        }
    }

    bool Start(int source, Report report) {
        worker = std::thread([this, report] {
            std::vector<float> block;
            int idle = 0;
            for (;;) {
                std::unique_lock lock(mutex);
                wake.wait_for(lock, std::chrono::milliseconds(100), [this]{ return stopping || !pending.empty(); });
                if (stopping) return;
                // 回环停止时系统可能不再送包，补静音让模型提交末句。
                if (pending.empty()) {
                    if (idle >= 30) continue;
                    ++idle;
                    pending.resize(1600);
                } else idle = 0;
                block.swap(pending);
                bool reset = std::exchange(dropped, false);
                lock.unlock();
                if (reset) {
                    OnlineStreamReset(recognizer, stream);
                    phrases.Reset();
                    streamStart = samplesSeen;
                }
                Feed(block, report);
                block.clear();
            }
        });
        tc::VadConfig config;
        config.raw_pcm = true;
        return capture.Start(static_cast<tc::AudioSource>(source), [this](std::vector<float>&& pcm) {
            std::lock_guard lock(mutex);
            if (pending.size() + pcm.size() > 32000) {
                pending.clear();
                dropped = true;
            }
            pending.insert(pending.end(), pcm.begin(), pcm.end());
            wake.notify_one();
        }, config);
    }
};
