#include "TestAssert.h"
#include "TranslationCore/Api.h"
#include "pipeline/ResultQueue.h"
#include "pipeline/TranslationQueue.h"
#include <iostream>
#include <stop_token>

namespace {

void TestCancelBeforeAndAfterResult() {
    tc::TranslationQueue tq(8, 500, 1);
    tc::ResultQueue rq(8);

    tc::TranslationItem item;
    item.request_id = 42;
    item.sequence_id = 1;
    item.priority = TC_PRIORITY_P2;
    item.source_text = L"CancelMe";
    item.enqueue_time = std::chrono::steady_clock::now();

    TC_ASSERT(tq.Enqueue(item) == TC_STATUS_OK);
    tq.Cancel(42);
    TC_ASSERT(tq.IsCancelled(42));
    TC_ASSERT(tq.Size() == 0);

    // Even if a result was already pushed, MarkCancelled filters it out
    tc::TranslationResultItem res;
    res.request_id = 99;
    res.status = TC_STATUS_OK;
    res.translated_text = L"Done";
    TC_ASSERT(rq.Push(res) == TC_STATUS_OK);
    rq.MarkCancelled(99);

    TC_Result out[1]{};
    uint32_t count = 0;
    TC_ASSERT(rq.Poll(out, 1, count) == TC_STATUS_EMPTY);
    TC_ASSERT(count == 0);
}

void TestEndToEndApiCancel() {
    TC_Config cfg{};
    cfg.struct_size = sizeof(TC_Config);
    cfg.abi_version = TC_ABI_VERSION;
    cfg.worker_count = 1;
    TC_ASSERT(TC_Initialize(&cfg) == TC_STATUS_OK);

    TC_Request req{};
    req.struct_size = sizeof(TC_Request);
    req.abi_version = TC_ABI_VERSION;
    req.priority = TC_PRIORITY_P2;
    req.source_text = L"Test";
    uint64_t id = 0;
    TC_ASSERT(TC_Submit(&req, &id) == TC_STATUS_OK);
    TC_ASSERT(TC_Cancel(id) == TC_STATUS_OK);

    TC_ASSERT(TC_Shutdown() == TC_STATUS_OK);
}

} // namespace

int main() {
    TestCancelBeforeAndAfterResult();
    TestEndToEndApiCancel();
    std::cout << "[PASS] CancellationTests (2/2)" << std::endl;
    return 0;
}
