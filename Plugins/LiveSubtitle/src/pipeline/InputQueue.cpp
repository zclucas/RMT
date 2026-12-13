#include "pipeline/InputQueue.h"
#include <chrono>

namespace tc {

InputQueue::InputQueue(uint32_t capacity, uint32_t context_window_size)
    : capacity_(capacity > 0 ? capacity : 1)
    , context_window_size_(context_window_size) {}

TC_Status InputQueue::Submit(const TC_Request& request, uint64_t assigned_id) {
    if (request.source_text == nullptr || request.source_text[0] == L'\0') {
        return TC_STATUS_INVALID_ARG;
    }
    if (request.priority > TC_PRIORITY_P3) {
        return TC_STATUS_INVALID_ARG;
    }

    std::wstring src_id = request.source_id ? std::wstring(request.source_id) : std::wstring(L"__default__");
    std::wstring src_text(request.source_text);
    std::wstring src_lang = request.source_lang ? std::wstring(request.source_lang) : std::wstring();
    std::wstring tgt_lang = request.target_lang ? std::wstring(request.target_lang) : std::wstring();

    std::lock_guard<std::mutex> lock(mutex_);

    if (queue_.size() >= capacity_) {
        return TC_STATUS_QUEUE_FULL;
    }

    const bool bypass_dedup = (request.flags & TC_FLAG_BYPASS_DEDUP) != 0;
    if (!bypass_dedup) {
        auto it = last_text_by_source_.find(src_id);
        if (it != last_text_by_source_.end() && it->second == src_text) {
            return TC_STATUS_DUPLICATE;
        }
    }

    TranslationItem item;
    item.request_id = assigned_id;
    item.sequence_id = next_sequence_id_++;
    item.priority = static_cast<TC_Priority>(request.priority);
    item.flags = request.flags;
    item.source_id = src_id;
    item.source_text = src_text;
    item.source_lang = std::move(src_lang);
    item.target_lang = std::move(tgt_lang);
    item.enqueue_time = std::chrono::steady_clock::now();

    if (context_window_size_ > 0) {
        auto& window = context_by_source_[src_id];
        item.context_window.assign(window.begin(), window.end());
        if (window.size() >= context_window_size_) {
            window.pop_front();
        }
        window.push_back(src_text);
    }

    last_text_by_source_[src_id] = src_text;
    queue_.push_back(std::move(item));
    cv_.notify_one();
    return TC_STATUS_OK;
}

bool InputQueue::Pop(std::stop_token stop_token, TranslationItem& out_item) {
    std::unique_lock<std::mutex> lock(mutex_);
    cv_.wait(lock, stop_token, [this]() { return !queue_.empty(); });
    if (stop_token.stop_requested() && queue_.empty()) {
        return false;
    }
    if (queue_.empty()) {
        return false;
    }
    out_item = std::move(queue_.front());
    queue_.pop_front();
    return true;
}

void InputQueue::NotifyAll() {
    cv_.notify_all();
}

size_t InputQueue::Size() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return queue_.size();
}

void InputQueue::Clear() {
    std::lock_guard<std::mutex> lock(mutex_);
    queue_.clear();
    last_text_by_source_.clear();
    context_by_source_.clear();
}

} // namespace tc
