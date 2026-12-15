#include "TestAssert.h"
#include "TranslationCore/Api.h"
#include "asr/WhisperDllAsrEngine.h"

int main() {
    // 1. Calling TC_StartAudioCapture before initialize
    TC_ASSERT(TC_StartAudioCapture(0, "") == TC_STATUS_NOT_INITIALIZED);

    // 2. Initialize core
    TC_ASSERT(TC_Initialize(nullptr) == TC_STATUS_OK);

    // 3. Invalid audio_source
    TC_ASSERT(TC_StartAudioCapture(-1, "") == TC_STATUS_INVALID_ARG);
    TC_ASSERT(TC_StartAudioCapture(3, "") == TC_STATUS_INVALID_ARG);

    // Missing models must not start a silent capture session.
    TC_ASSERT(TC_StartAudioCapture(0, "") == TC_STATUS_INVALID_ARG);
    TC_ASSERT(TC_StartAudioCapture(0, "missing-model.bin") == TC_STATUS_INVALID_ARG);
    TC_ASSERT(TC_StopAudioCapture() == TC_STATUS_OK);

    // 5. ASR engine graceful fallback when model/cli missing
    tc::WhisperDllAsrEngine asr;
    TC_ASSERT(!asr.Initialize(""));
    float dummy[1600] = {};
    TC_ASSERT(asr.Transcribe(dummy, 1600).empty());

    TC_ASSERT(TC_Shutdown() == TC_STATUS_OK);
    return 0;
}
