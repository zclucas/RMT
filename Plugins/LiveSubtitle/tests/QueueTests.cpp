#include "TestAssert.h"
#include "TranslationCore/Api.h"
#include "pipeline/InputQueue.h"
#include "pipeline/ResultQueue.h"
#include <cstring>
#include <iostream>
#include <stop_token>

namespace {

TC_Request MakeRequest(const wchar_t* src_id, const wchar_t* text, uint32_t flags = TC_FLAG_NONE) {
    TC_Request req{};
    req.struct_size = sizeof(TC_Request);
    req.abi_version = TC_ABI_VERSION;
    req.priority = TC_PRIORITY_P2;
    req.flags = flags;
    req.source_id = src_id;
    req.source_text = text;
    req.source_lang = L"ja";
    req.target_lang = L"zh-TW";
    return req;
}

void TestInputQueueValidationAndDedup() {
    tc::InputQueue iq(4, 3);

    // Invalid empty text
    TC_Request empty_req = MakeRequest(L"win1", L"");
    TC_ASSERT(iq.Submit(empty_req, 1) == TC_STATUS_INVALID_ARG);

    // First valid submit
    TC_Request req1 = MakeRequest(L"win1", L"Hello");
    TC_ASSERT(iq.Submit(req1, 1) == TC_STATUS_OK);

    // Duplicate on same source_id
    TC_ASSERT(iq.Submit(req1, 2) == TC_STATUS_DUPLICATE);

    // Bypass dedup
    TC_Request req_bypass = MakeRequest(L"win1", L"Hello", TC_FLAG_BYPASS_DEDUP);
    TC_ASSERT(iq.Submit(req_bypass, 3) == TC_STATUS_OK);

    // Different source_id should not be deduplicated
    TC_Request req_other = MakeRequest(L"win2", L"Hello");
    TC_ASSERT(iq.Submit(req_other, 4) == TC_STATUS_OK);
}

void TestInputQueueBackpressureAndSlidingWindow() {
    tc::InputQueue iq(2, 2);

    TC_ASSERT(iq.Submit(MakeRequest(L"w", L"A"), 1) == TC_STATUS_OK);
    TC_ASSERT(iq.Submit(MakeRequest(L"w", L"B"), 2) == TC_STATUS_OK);
    TC_ASSERT(iq.Submit(MakeRequest(L"w", L"C"), 3) == TC_STATUS_QUEUE_FULL);

    std::stop_source ss;
    tc::TranslationItem item1{};
    TC_ASSERT(iq.Pop(ss.get_token(), item1));
    TC_ASSERT(item1.context_window.empty());

    tc::TranslationItem item2{};
    TC_ASSERT(iq.Pop(ss.get_token(), item2));
    TC_ASSERT(item2.context_window.size() == 1);
    TC_ASSERT(item2.context_window[0] == L"A");

    // Now queue has space; submit C and D
    TC_ASSERT(iq.Submit(MakeRequest(L"w", L"C"), 3) == TC_STATUS_OK);
    tc::TranslationItem item3{};
    TC_ASSERT(iq.Pop(ss.get_token(), item3));
    TC_ASSERT(item3.context_window.size() == 2);
    TC_ASSERT(item3.context_window[0] == L"A");
    TC_ASSERT(item3.context_window[1] == L"B");
}

void TestResultQueueBatchPoll() {
    tc::ResultQueue rq(4);
    for (uint64_t i = 1; i <= 3; ++i) {
        tc::TranslationResultItem r;
        r.request_id = i;
        r.status = TC_STATUS_OK;
        r.translated_text = L"OK";
        TC_ASSERT(rq.Push(r) == TC_STATUS_OK);
    }

    TC_Result out[2]{};
    uint32_t count = 0;
    TC_ASSERT(rq.Poll(out, 2, count) == TC_STATUS_OK);
    TC_ASSERT(count == 2);
    TC_ASSERT(out[0].request_id == 1);
    TC_ASSERT(out[1].request_id == 2);

    TC_ASSERT(rq.Poll(out, 2, count) == TC_STATUS_OK);
    TC_ASSERT(count == 1);
    TC_ASSERT(out[0].request_id == 3);

    TC_ASSERT(rq.Poll(out, 2, count) == TC_STATUS_EMPTY);
    TC_ASSERT(count == 0);
}

} // namespace

int main() {
    TestInputQueueValidationAndDedup();
    TestInputQueueBackpressureAndSlidingWindow();
    TestResultQueueBatchPoll();
    std::cout << "[PASS] QueueTests (3/3)" << std::endl;
    return 0;
}
