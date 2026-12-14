#include <array>
#include "api/echo_canceller3_factory.h"
#include "api/environment.h"
#include "audio_processing/audio_buffer.h"

namespace {
struct Echo {
    webrtc::Environment env;
    webrtc::EchoCanceller3Factory factory{webrtc::EchoCanceller3Config{}};
    std::unique_ptr<webrtc::EchoControl> aec = factory.Create(env, 16000, 1, 1);
    webrtc::AudioBuffer render{16000,1,16000,1,16000,1};
    webrtc::AudioBuffer capture{16000,1,16000,1,16000,1};
};
}

void* EchoNew() { return new Echo; }
void EchoDelete(void* p) { delete static_cast<Echo*>(p); }

// WebRTC AudioBuffer uses signed 16-bit amplitude in float storage.
void EchoProcess(void* p, const float* ref, float* mic) {
    auto& e = *static_cast<Echo*>(p);
    for (int i = 0; i < 160; ++i) {
        e.render.channels()[0][i] = ref[i] * 32768.f;
        e.capture.channels()[0][i] = mic[i] * 32768.f;
    }
    e.aec->AnalyzeRender(&e.render);
    e.aec->AnalyzeCapture(&e.capture);
    e.aec->ProcessCapture(&e.capture, false);
    for (int i = 0; i < 160; ++i)
        mic[i] = e.capture.channels_const()[0][i] / 32768.f;
}
