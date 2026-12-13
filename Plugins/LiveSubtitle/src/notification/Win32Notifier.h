#pragma once

#include <atomic>
#include <cstdint>
#include <mutex>
#include "TranslationCore/Types.h"

namespace tc {

class Win32Notifier {
public:
    Win32Notifier() = default;

    TC_Status Register(void* hwnd, uint32_t msg_id);
    void Unregister();
    bool NotifyResultAvailable();
    void ResetPending();

    bool IsRegistered() const;
    bool IsPending() const;

private:
    mutable std::mutex mutex_;
    void* hwnd_ = nullptr;
    uint32_t msg_id_ = 0;
    std::atomic<bool> pending_notify_{false};
};

} // namespace tc
