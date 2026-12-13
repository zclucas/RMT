#include "asr/WhisperDllAsrEngine.h"
#include "audio/WasapiCapture.h"

#include <atomic>
#include <chrono>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <thread>

static void SaveDebugWav(const char* path, const std::vector<float>& pcm) {
    std::ofstream f(path, std::ios::binary);
    if (!f.is_open()) return;
    uint32_t data_bytes = static_cast<uint32_t>(pcm.size() * 2);
    uint32_t riff_size = 36 + data_bytes;
    uint16_t fmt = 1, ch = 1, align = 2, bits = 16;
    uint32_t sr = 16000, br = 32000;
    f.write("RIFF", 4); f.write(reinterpret_cast<char*>(&riff_size), 4); f.write("WAVEfmt ", 8);
    uint32_t fsz = 16; f.write(reinterpret_cast<char*>(&fsz), 4);
    f.write(reinterpret_cast<char*>(&fmt), 2); f.write(reinterpret_cast<char*>(&ch), 2);
    f.write(reinterpret_cast<char*>(&sr), 4); f.write(reinterpret_cast<char*>(&br), 4);
    f.write(reinterpret_cast<char*>(&align), 2); f.write(reinterpret_cast<char*>(&bits), 2);
    f.write("data", 4); f.write(reinterpret_cast<char*>(&data_bytes), 4);
    for (float s : pcm) {
        if (s > 1.0f) s = 1.0f; else if (s < -1.0f) s = -1.0f;
        int16_t v = static_cast<int16_t>(s * 32767.0f);
        f.write(reinterpret_cast<char*>(&v), 2);
    }
}

int main() {
    tc::WhisperDllAsrEngine asr;
    if (!asr.Initialize("Test/models/ggml-tiny.bin")) {
        std::cerr << "[ERROR] Failed to initialize WhisperDllAsrEngine with Test/models/ggml-tiny.bin\n";
        return 1;
    }
    std::cout << "[OK] WhisperDllAsrEngine initialized.\n";

    tc::WasapiCapture capture;
    std::atomic<int> seg_count{0};
    if (!capture.Start(tc::AudioSource::SystemLoopback, [&](std::vector<float>&& pcm) {
            const int idx = ++seg_count;
            float max_abs = 0.0f;
            for (float s : pcm) {
                float a = s < 0.0f ? -s : s;
                if (a > max_abs) max_abs = a;
            }
            std::cout << "[Capture] Segment #" << idx << " (" << pcm.size() << " samples, max_abs=" << max_abs << ")\n" << std::flush;
            if (idx == 1) SaveDebugWav("Test/debug_seg1.wav", pcm);
            const std::string text = asr.Transcribe(pcm.data(), pcm.size());
            std::cout << "[ASR] #" << idx << " -> " << (text.empty() ? "(empty)" : text) << "\n" << std::flush;
        })) {
        std::cerr << "[ERROR] Failed to start WasapiCapture (SystemLoopback).\n";
        return 1;
    }

    std::cout << "[OK] Listening to system audio for 8 seconds...\n" << std::flush;
    std::this_thread::sleep_for(std::chrono::seconds(8));
    capture.Stop();
    std::cout << "[DONE] Total segments captured: " << seg_count.load() << "\n";
    return 0;
}
