#include "TestAssert.h"
#include "TranslationCore/Api.h"
#include "notification/Win32Notifier.h"
#include <chrono>
#include <iostream>
#include <thread>

#if defined(_WIN32)
#include <Windows.h>
#endif

namespace {

void TestPullModeFallbackAndCoalescing() {
    tc::Win32Notifier notifier;
    TC_ASSERT(!notifier.IsRegistered());

    // Without HWND, NotifyResultAvailable safely degrades to pure pull
    TC_ASSERT(!notifier.NotifyResultAvailable());
    TC_ASSERT(notifier.IsPending());

    // Coalescing: second notify returns false while pending
    TC_ASSERT(!notifier.NotifyResultAvailable());

    notifier.ResetPending();
    TC_ASSERT(!notifier.IsPending());
}

void TestEndToEndPullPipeline() {
    TC_ASSERT(TC_Initialize(nullptr) == TC_STATUS_OK);

    TC_Request req{};
    req.struct_size = sizeof(TC_Request);
    req.abi_version = TC_ABI_VERSION;
    req.priority = TC_PRIORITY_P0;
    req.source_id = L"demo";
    req.source_text = L"Hello World";
    req.target_lang = L"zh-TW";

    uint64_t req_id = 0;
    TC_ASSERT(TC_Submit(&req, &req_id) == TC_STATUS_OK);
    TC_ASSERT(req_id > 0);

    TC_Result res[4]{};
    uint32_t count = 0;
    for (int i = 0; i < 50; ++i) {
        if (TC_PollResult(res, 4, &count) == TC_STATUS_OK && count > 0) {
            break;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }

    TC_ASSERT(count == 1);
    TC_ASSERT(res[0].request_id == req_id);
    TC_ASSERT(res[0].status == TC_STATUS_OK);
    TC_ASSERT(std::wstring(res[0].translated_text) == L"[MOCK:zh-TW] Hello World");

    TC_ASSERT(TC_Shutdown() == TC_STATUS_OK);
}

} // namespace

int main() {
    TestPullModeFallbackAndCoalescing();
    TestEndToEndPullPipeline();
    std::cout << "[PASS] NotificationTests (2/2)" << std::endl;
    return 0;
}
