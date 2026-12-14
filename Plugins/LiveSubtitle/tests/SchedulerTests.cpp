#include "TestAssert.h"
#include "pipeline/TranslationQueue.h"
#include <algorithm>
#include <chrono>
#include <iostream>
#include <stop_token>

namespace {

tc::TranslationItem MakeItem(uint64_t id, uint64_t seq, TC_Priority prio, std::chrono::steady_clock::time_point t) {
    tc::TranslationItem item;
    item.request_id = id;
    item.sequence_id = seq;
    item.priority = prio;
    item.source_text = L"Text";
    item.enqueue_time = t;
    return item;
}

void TestPriorityAndFifoOrder() {
    tc::TranslationQueue tq(16, 10000, 1);
    auto now = std::chrono::steady_clock::now();

    TC_ASSERT(tq.Enqueue(MakeItem(1, 1, TC_PRIORITY_P3, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(2, 2, TC_PRIORITY_P1, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(3, 3, TC_PRIORITY_P1, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(4, 4, TC_PRIORITY_P0, now)) == TC_STATUS_OK);

    std::stop_source ss;
    tc::TranslationItem out{};

    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 4); // P0
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 2); // P1 (seq 2)
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 3); // P1 (seq 3)
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 1); // P3
}

void TestAgingPreventsStarvation() {
    // Aging interval = 100ms, boost = 1 per interval
    tc::TranslationQueue tq(16, 100, 1);
    auto now = std::chrono::steady_clock::now();
    auto old_time = now - std::chrono::milliseconds(350); // P3 boosted by 3 -> effective P0

    TC_ASSERT(tq.Enqueue(MakeItem(10, 1, TC_PRIORITY_P3, old_time)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(11, 2, TC_PRIORITY_P1, now)) == TC_STATUS_OK);

    std::stop_source ss;
    tc::TranslationItem out{};
    TC_ASSERT(tq.PopNext(ss.get_token(), out));
    TC_ASSERT(out.request_id == 10); // Aged P3 beats fresh P1
}

void TestBucketOrderMatchesReferenceScan() {
    constexpr uint64_t item_count = 512;
    tc::TranslationQueue tq(static_cast<uint32_t>(item_count), 1000, 0);
    std::vector<tc::TranslationItem> reference;
    reference.reserve(item_count);
    const auto now = std::chrono::steady_clock::now();

    for (uint64_t i = 0; i < item_count; ++i) {
        const auto priority = static_cast<TC_Priority>((i * 17 + i / 7) % 4);
        auto item = MakeItem(i + 1, i + 1, priority, now);
        reference.push_back(item);
        TC_ASSERT(tq.Enqueue(std::move(item)) == TC_STATUS_OK);
    }

    std::stable_sort(reference.begin(), reference.end(), [](const auto& a, const auto& b) {
        if (a.priority != b.priority) return a.priority < b.priority;
        return a.sequence_id < b.sequence_id;
    });

    std::stop_source ss;
    tc::TranslationItem out{};
    for (const auto& expected : reference) {
        TC_ASSERT(tq.PopNext(ss.get_token(), out));
        TC_ASSERT(out.request_id == expected.request_id);
    }
    TC_ASSERT(tq.Size() == 0);
}

void TestCancelMaintainsBucketHeadsAndSize() {
    tc::TranslationQueue tq(8, 10000, 1);
    const auto now = std::chrono::steady_clock::now();
    TC_ASSERT(tq.Enqueue(MakeItem(1, 1, TC_PRIORITY_P2, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(2, 2, TC_PRIORITY_P1, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(3, 3, TC_PRIORITY_P2, now)) == TC_STATUS_OK);
    TC_ASSERT(tq.Enqueue(MakeItem(4, 4, TC_PRIORITY_P0, now)) == TC_STATUS_OK);

    tq.Cancel(3);
    TC_ASSERT(tq.Size() == 3);

    std::stop_source ss;
    tc::TranslationItem out{};
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 4);
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 2);
    TC_ASSERT(tq.PopNext(ss.get_token(), out) && out.request_id == 1);
    TC_ASSERT(tq.Size() == 0);
}

} // namespace

int main() {
    TestPriorityAndFifoOrder();
    TestAgingPreventsStarvation();
    TestBucketOrderMatchesReferenceScan();
    TestCancelMaintainsBucketHeadsAndSize();
    std::cout << "[PASS] SchedulerTests (4/4)" << std::endl;
    return 0;
}
