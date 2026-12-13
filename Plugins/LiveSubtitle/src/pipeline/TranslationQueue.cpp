#include "pipeline/TranslationQueue.h"
#include <algorithm>
#include <chrono>

namespace tc {

TranslationQueue::TranslationQueue(uint32_t capacity, uint32_t aging_interval_ms, uint32_t aging_boost_step)
    : capacity_(capacity > 0 ? capacity : 1)
    , aging_interval_ms_(aging_interval_ms > 0 ? aging_interval_ms : 1)
    , aging_boost_step_(aging_boost_step) {}

TC_Status TranslationQueue::Enqueue(TranslationItem item) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (cancelled_ids_.contains(item.request_id)) {
        return TC_STATUS_CANCELLED;
    }
    if (items_.size() >= capacity_) {
        return TC_STATUS_QUEUE_FULL;
    }
    items_.push_back(std::move(item));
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
    cv_.wait(lock, stop_token, [this]() { return !items_.empty(); });
    if (items_.empty()) {
        return false;
    }

    auto now = std::chrono::steady_clock::now();
    auto best_it = items_.begin();
    int best_prio = ComputeEffectivePriority(*best_it, now);

    for (auto it = std::next(items_.begin()); it != items_.end(); ++it) {
        int prio = ComputeEffectivePriority(*it, now);
        if (prio < best_prio || (prio == best_prio && it->sequence_id < best_it->sequence_id)) {
            best_it = it;
            best_prio = prio;
        }
    }

    out_item = std::move(*best_it);
    items_.erase(best_it);
    return true;
}

void TranslationQueue::Cancel(uint64_t request_id) {
    std::lock_guard<std::mutex> lock(mutex_);
    cancelled_ids_.insert(request_id);
    std::erase_if(items_, [request_id](const TranslationItem& item) {
        return item.request_id == request_id;
    });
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
    return items_.size();
}

void TranslationQueue::Clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    items_.clear();
    cancelled_ids_.clear();
}

} // namespace tc
