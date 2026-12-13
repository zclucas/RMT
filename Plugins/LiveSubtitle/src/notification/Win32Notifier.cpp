#include "notification/Win32Notifier.h"

#if defined(_WIN32)
#include <Windows.h>
#endif

namespace tc {

TC_Status Win32Notifier::Register(void* hwnd, uint32_t msg_id) {
#if defined(_WIN32)
    if (hwnd == nullptr || msg_id == 0 || !IsWindow(static_cast<HWND>(hwnd))) {
        return TC_STATUS_INVALID_ARG;
    }
#else
    if (hwnd == nullptr || msg_id == 0) {
        return TC_STATUS_INVALID_ARG;
    }
#endif
    std::lock_guard<std::mutex> lock(mutex_);
    hwnd_ = hwnd;
    msg_id_ = msg_id;
    pending_notify_.store(false, std::memory_order_release);
    return TC_STATUS_OK;
}

void Win32Notifier::Unregister() {
    std::lock_guard<std::mutex> lock(mutex_);
    hwnd_ = nullptr;
    msg_id_ = 0;
    pending_notify_.store(false, std::memory_order_release);
}

bool Win32Notifier::NotifyResultAvailable() {
    if (pending_notify_.exchange(true, std::memory_order_acq_rel)) {
        return false; // Already notified (coalesced)
    }

    void* target_hwnd = nullptr;
    uint32_t target_msg = 0;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        target_hwnd = hwnd_;
        target_msg = msg_id_;
    }

    if (target_hwnd == nullptr || target_msg == 0) {
        // Pure pull mode: no valid HWND registered
        return false;
    }

#if defined(_WIN32)
    HWND hwnd = static_cast<HWND>(target_hwnd);
    if (!IsWindow(hwnd)) {
        return false;
    }
    return PostMessageW(hwnd, static_cast<UINT>(target_msg), 0, 0) != 0;
#else
    return false;
#endif
}

void Win32Notifier::ResetPending() {
    pending_notify_.store(false, std::memory_order_release);
}

bool Win32Notifier::IsRegistered() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return hwnd_ != nullptr && msg_id_ != 0;
}

bool Win32Notifier::IsPending() const {
    return pending_notify_.load(std::memory_order_acquire);
}

} // namespace tc
