#pragma once

#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <unordered_set>
#include "TranslationCore/Types.h"
#include "pipeline/PipelineTypes.h"

namespace tc {

class ResultQueue {
public:
    explicit ResultQueue(uint32_t capacity);

    TC_Status Push(TranslationResultItem item);
    TC_Status Poll(TC_Result* out_results, uint32_t max_count, uint32_t& out_count);
    void MarkCancelled(uint64_t request_id);
    size_t Size() const;
    void Clear();

private:
    uint32_t capacity_;
    mutable std::mutex mutex_;
    std::deque<TranslationResultItem> queue_;
    std::unordered_set<uint64_t> cancelled_ids_;
};

} // namespace tc
