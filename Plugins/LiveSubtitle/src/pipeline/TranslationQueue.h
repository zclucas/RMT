#pragma once

#include <array>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <stop_token>
#include <unordered_set>
#include <vector>
#include "pipeline/PipelineTypes.h"

namespace tc {

class TranslationQueue {
public:
    TranslationQueue(uint32_t capacity, uint32_t aging_interval_ms, uint32_t aging_boost_step);

    TC_Status Enqueue(TranslationItem item);
    bool PopNext(std::stop_token stop_token, TranslationItem& out_item);
    void Cancel(uint64_t request_id);
    bool IsCancelled(uint64_t request_id) const;
    TranslationResultItem ExecuteMockTranslation(const TranslationItem& item, std::stop_token stop_token) const;

    void NotifyAll();
    size_t Size() const;
    void Clear();

private:
    int ComputeEffectivePriority(const TranslationItem& item, std::chrono::steady_clock::time_point now) const;

    uint32_t capacity_;
    uint32_t aging_interval_ms_;
    uint32_t aging_boost_step_;

    mutable std::mutex mutex_;
    std::condition_variable_any cv_;
    // FIFO buckets by base priority. InputQueue assigns monotonically increasing
    // sequence IDs and the single dispatcher enqueues in that same order.
    // Therefore the oldest item in each bucket is its best aging candidate.
    std::array<std::vector<TranslationItem>, 4> items_;
    std::array<size_t, 4> heads_{};
    size_t item_count_ = 0;
    std::unordered_set<uint64_t> cancelled_ids_;
};

} // namespace tc
