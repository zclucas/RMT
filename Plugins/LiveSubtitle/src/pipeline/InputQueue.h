#pragma once

#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <mutex>
#include <stop_token>
#include <string>
#include <unordered_map>
#include "TranslationCore/Types.h"
#include "pipeline/PipelineTypes.h"

namespace tc {

class InputQueue {
public:
    InputQueue(uint32_t capacity, uint32_t context_window_size);

    TC_Status Submit(const TC_Request& request, uint64_t assigned_id);
    bool Pop(std::stop_token stop_token, TranslationItem& out_item);
    void NotifyAll();
    size_t Size() const;
    void Clear();

private:
    uint32_t capacity_;
    uint32_t context_window_size_;
    uint64_t next_sequence_id_ = 1;

    mutable std::mutex mutex_;
    std::condition_variable_any cv_;
    std::deque<TranslationItem> queue_;
    std::unordered_map<std::wstring, std::wstring> last_text_by_source_;
    std::unordered_map<std::wstring, std::deque<std::wstring>> context_by_source_;
};

} // namespace tc
