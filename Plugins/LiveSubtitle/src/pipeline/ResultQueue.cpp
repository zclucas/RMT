#include "pipeline/ResultQueue.h"
#include <algorithm>
#include <cstring>

namespace tc {

ResultQueue::ResultQueue(uint32_t capacity)
    : capacity_(capacity > 0 ? capacity : 1) {}

TC_Status ResultQueue::Push(TranslationResultItem item) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (cancelled_ids_.contains(item.request_id) || item.status == TC_STATUS_CANCELLED) {
        return TC_STATUS_CANCELLED;
    }
    if (queue_.size() >= capacity_) {
        return TC_STATUS_QUEUE_FULL;
    }
    queue_.push_back(std::move(item));
    return TC_STATUS_OK;
}

TC_Status ResultQueue::Poll(TC_Result* out_results, uint32_t max_count, uint32_t& out_count) {
    out_count = 0;
    if (out_results == nullptr || max_count == 0) {
        return TC_STATUS_INVALID_ARG;
    }

    std::lock_guard<std::mutex> lock(mutex_);
    while (out_count < max_count && !queue_.empty()) {
        TranslationResultItem item = std::move(queue_.front());
        queue_.pop_front();

        if (cancelled_ids_.contains(item.request_id)) {
            continue;
        }

        TC_Result& dst = out_results[out_count];
        std::memset(&dst, 0, sizeof(TC_Result));
        dst.struct_size = sizeof(TC_Result);
        dst.abi_version = TC_ABI_VERSION;
        dst.request_id = item.request_id;
        dst.status = static_cast<int32_t>(item.status);
        dst.priority = static_cast<uint32_t>(item.priority);
        dst.context_count = item.context_count;

        const size_t copy_len = std::min<size_t>(item.translated_text.size(), TC_MAX_TEXT_LEN - 1);
        if (copy_len > 0) {
            std::wmemcpy(dst.translated_text, item.translated_text.data(), copy_len);
        }
        dst.translated_text[copy_len] = L'\0';

        const size_t src_copy_len = std::min<size_t>(item.source_text.size(), std::size(dst.source_text) - 1);
        if (src_copy_len > 0) {
            std::wmemcpy(dst.source_text, item.source_text.data(), src_copy_len);
        }
        dst.source_text[src_copy_len] = L'\0';
        ++out_count;
    }

    return out_count > 0 ? TC_STATUS_OK : TC_STATUS_EMPTY;
}

void ResultQueue::MarkCancelled(uint64_t request_id) {
    std::lock_guard<std::mutex> lock(mutex_);
    cancelled_ids_.insert(request_id);
    std::erase_if(queue_, [request_id](const TranslationResultItem& item) {
        return item.request_id == request_id;
    });
}

size_t ResultQueue::Size() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return queue_.size();
}

void ResultQueue::Clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    queue_.clear();
    cancelled_ids_.clear();
}

} // namespace tc
