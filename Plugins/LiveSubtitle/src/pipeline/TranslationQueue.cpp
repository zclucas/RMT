#include "pipeline/TranslationQueue.h"
#include <algorithm>
#include <chrono>
#include <limits>

namespace tc {

TranslationQueue::TranslationQueue(uint32_t capacity, uint32_t aging_interval_ms, uint32_t aging_boost_step)
    : capacity_(capacity > 0 ? capacity : 1)
    , aging_interval_ms_(aging_interval_ms > 0 ? aging_interval_ms : 1)
    , aging_boost_step_(aging_boost_step) {
    const size_t initial_bucket_capacity = (static_cast<size_t>(capacity_) + 3) / 4;
    for (auto& bucket : items_) {
        bucket.reserve(initial_bucket_capacity);
    }
}

TC_Status TranslationQueue::Enqueue(TranslationItem item) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (cancelled_ids_.contains(item.request_id)) {
        return TC_STATUS_CANCELLED;
    }
    if (item_count_ >= capacity_) {
        return TC_STATUS_QUEUE_FULL;
    }

    const auto priority = static_cast<size_t>(item.priority);
    if (priority >= items_.size()) {
        return TC_STATUS_INVALID_ARG;
    }

    items_[priority].push_back(std::move(item));
    ++item_count_;
    cv_.notify_one();
    return TC_STATUS_OK;
}

int TranslationQueue::ComputeEffectivePriority(
    const TranslationItem& item,
    std::chrono::steady_clock::time_point now) const {
    int base = static_cast<int>(item.priority);
    if (aging_boost_step_ == 0 || aging_interval_ms_ == 0) {
        return base;
    }
    auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - item.enqueue_time).count();
    if (elapsed_ms <= 0) {
        return base;
    }
    int boosts = static_cast<int>(elapsed_ms / aging_interval_ms_) * static_cast<int>(aging_boost_step_);
    return std::max(0, base - boosts);
}

bool TranslationQueue::PopNext(std::stop_token stop_token, TranslationItem& out_item) {
    std::unique_lock<std::mutex> lock(mutex_);
    cv_.wait(lock, stop_token, [this]() { return item_count_ != 0; });
    if (item_count_ == 0) {
        return false;
    }

    // Aging is monotonic within a base-priority bucket: earlier items have had
    // at least as much time to age as later items. Only four bucket heads need
    // to be compared, rather than scanning the full pending queue.
    const auto now = std::chrono::steady_clock::now();
    size_t best_bucket = items_.size();
    int best_priority = std::numeric_limits<int>::max();
    uint64_t best_sequence = std::numeric_limits<uint64_t>::max();

    for (size_t bucket = 0; bucket < items_.size(); ++bucket) {
        const auto& queue = items_[bucket];
        if (queue.empty()) {
            continue;
        }

        const auto& candidate = queue[heads_[bucket]];
        const int effective_priority = ComputeEffectivePriority(candidate, now);
        if (effective_priority < best_priority ||
            (effective_priority == best_priority && candidate.sequence_id < best_sequence)) {
            best_bucket = bucket;
            best_priority = effective_priority;
            best_sequence = candidate.sequence_id;
        }
    }

    if (best_bucket == items_.size()) {
        return false;
    }

    auto& selected = items_[best_bucket];
    out_item = std::move(selected[heads_[best_bucket]]);
    ++heads_[best_bucket];
    --item_count_;

    if (heads_[best_bucket] == selected.size()) {
        selected.clear();
        heads_[best_bucket] = 0;
    } else if (heads_[best_bucket] >= 64 && heads_[best_bucket] * 2 >= selected.size()) {
        selected.erase(selected.begin(), selected.begin() + static_cast<ptrdiff_t>(heads_[best_bucket]));
        heads_[best_bucket] = 0;
    }
    return true;
}

void TranslationQueue::Cancel(uint64_t request_id) {
    std::lock_guard<std::mutex> lock(mutex_);
    cancelled_ids_.insert(request_id);
    for (size_t bucket = 0; bucket < items_.size(); ++bucket) {
        auto& queue = items_[bucket];
        auto first = queue.begin() + static_cast<ptrdiff_t>(heads_[bucket]);
        const auto old_size = queue.size();
        const auto new_end = std::remove_if(first, queue.end(), [request_id](const TranslationItem& item) {
            return item.request_id == request_id;
        });
        queue.erase(new_end, queue.end());
        item_count_ -= old_size - queue.size();
        if (heads_[bucket] == queue.size()) {
            queue.clear();
            heads_[bucket] = 0;
        }
    }
}

bool TranslationQueue::IsCancelled(uint64_t request_id) const {
    std::lock_guard<std::mutex> lock(mutex_);
    return cancelled_ids_.contains(request_id);
}

TranslationResultItem TranslationQueue::ExecuteMockTranslation(
    const TranslationItem& item,
    std::stop_token stop_token) const {
    TranslationResultItem result;
    result.request_id = item.request_id;
    result.priority = item.priority;
    result.context_count = static_cast<uint32_t>(item.context_window.size());

    if (stop_token.stop_requested() || IsCancelled(item.request_id)) {
        result.status = TC_STATUS_CANCELLED;
        return result;
    }

    result.status = TC_STATUS_OK;
    result.source_text = item.source_text;
    if (!item.target_lang.empty()) {
        result.translated_text = L"[MOCK:" + item.target_lang + L"] " + item.source_text;
    } else {
        result.translated_text = L"[MOCK] " + item.source_text;
    }
    return result;
}

void TranslationQueue::NotifyAll() {
    cv_.notify_all();
}

size_t TranslationQueue::Size() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return item_count_;
}

void TranslationQueue::Clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    for (size_t bucket = 0; bucket < items_.size(); ++bucket) {
        items_[bucket].clear();
        heads_[bucket] = 0;
    }
    item_count_ = 0;
    cancelled_ids_.clear();
}

} // namespace tc
