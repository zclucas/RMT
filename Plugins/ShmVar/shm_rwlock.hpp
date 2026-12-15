#ifndef SHM_RWLOCK_HPP
#define SHM_RWLOCK_HPP

#include "shm_internal.hpp"
#ifdef _WIN32
#include <windows.h>
#endif
#include <atomic>
#include <thread>
#include <chrono>

namespace shm {

#ifdef _WIN32
struct ShmSyncHandles {
    HANDLE hWriterMutex = nullptr;
    HANDLE hNotifyEvent = nullptr;
    ShmHeader::Participant* participant = nullptr;
};

inline uint64_t CreationTime(HANDLE process) noexcept {
    FILETIME start, end, kernel, user;
    if (!GetProcessTimes(process, &start, &end, &kernel, &user)) return 0;
    return (uint64_t(start.dwHighDateTime) << 32) | start.dwLowDateTime;
}

// Called under the writer mutex. Never discard a live process on an access error.
inline bool HasExited(const ShmHeader::Participant& p) noexcept {
    HANDLE process = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, p.pid);
    if (!process) return GetLastError() == ERROR_INVALID_PARAMETER;
    const auto start = CreationTime(process);
    bool gone = WaitForSingleObject(process, 0) == WAIT_OBJECT_0 ||
                (start && p.created && start != p.created);
    CloseHandle(process);
    return gone;
}

inline ShmHeader::Participant* RegisterProcess(ShmHeader& header) noexcept {
    for (unsigned i = 0; i < std::size(header.participants); ++i) {
        auto& p = header.participants[i];
        if (i < header.used && p.pid && !HasExited(p)) continue;
        for (auto& count : p.pins) count.store(0);
        p.created = CreationTime(GetCurrentProcess());
        p.pid = GetCurrentProcessId();
        if (i == header.used) ++header.used;
        return &p;
    }
    return nullptr;
}

// Readers and same-type numeric writers pin just one bucket stripe. They never
// acquire the allocator mutex on the fast path. No node pointer survives a pin.
class CrossProcessSharedLock {
    std::atomic<uint32_t>* pins = nullptr;
    HANDLE fallback = nullptr;
public:
    CrossProcessSharedLock(ShmHeader* header, const ShmSyncHandles& sync, uint32_t hash) {
        if (!sync.participant) {
            // More attached processes than fast-path slots. Still coordinate
            // with structural changes without limiting the worker count.
            DWORD rc = WaitForSingleObject(sync.hWriterMutex, 5000);
            if (rc == WAIT_OBJECT_0 || rc == WAIT_ABANDONED) {
                if (header->closed.load()) ReleaseMutex(sync.hWriterMutex);
                else fallback = sync.hWriterMutex;
            }
            return;
        }
        const auto stripe = hash % STRIPES;
        auto& count = sync.participant->pins[stripe];
        for (;;) {
            // Sequential consistency pairs increment/check with close/scan.
            count.fetch_add(1);
            if (!(header->closed.load() & (uint64_t(1) << stripe))) {
                pins = &count;
                return;
            }
            count.fetch_sub(1);
            DWORD rc = WaitForSingleObject(sync.hWriterMutex, 5000);
            if (rc != WAIT_OBJECT_0 && rc != WAIT_ABANDONED) return;
            const bool stale = header->closed.load() != 0;
            ReleaseMutex(sync.hWriterMutex);
            if (stale) return;
        }
    }
    ~CrossProcessSharedLock() {
        if (fallback) ReleaseMutex(fallback);
        if (pins) pins->fetch_sub(1, std::memory_order_release);
    }
    bool isLocked() const noexcept { return pins || fallback; }
    CrossProcessSharedLock(const CrossProcessSharedLock&) = delete;
};

// The buddy allocator and list links have a single writer. Only the affected
// stripe drains, except for a multi-key batch which closes all stripes.
class CrossProcessExclusiveLock {
    ShmHeader* header;
    HANDLE mutex = nullptr;
    unsigned first, last;
    bool closed = false;
public:
    CrossProcessExclusiveLock(ShmHeader* h, const ShmSyncHandles& sync,
                              unsigned stripe = STRIPES, bool defer = false)
        : header(h), first(stripe == STRIPES ? 0 : stripe),
          last(stripe == STRIPES ? STRIPES : stripe + 1) {
        DWORD rc = WaitForSingleObject(sync.hWriterMutex, 5000);
        if (rc != WAIT_OBJECT_0 && rc != WAIT_ABANDONED) return;
        // An abandoned structural mutation may have left inconsistent links.
        if (header->closed.load()) {
            ReleaseMutex(sync.hWriterMutex);
            return;
        }
        mutex = sync.hWriterMutex;
        if (!defer) drain();
    }
    void drain() {
        if (closed) return;
        closed = true;
        header->closed.store(last - first == STRIPES ? UINT64_MAX : uint64_t(1) << first);
        for (unsigned n = 0; n < header->used; ++n) {
            auto& p = header->participants[n];
            if (!p.pid) continue;
            for (auto i = first; i < last; ++i) {
                unsigned spins = 0;
                while (p.pins[i].load()) {
                    if (++spins == 256) {
                        if (HasExited(p)) {
                            p.pid = 0;
                            break;
                        }
                        spins = 0;
                    }
                    std::this_thread::yield();
                }
                if (!p.pid) break;
            }
        }
    }
    ~CrossProcessExclusiveLock() {
        if (closed) header->closed.store(0);
        if (mutex) ReleaseMutex(mutex);
    }
    bool isLocked() const noexcept { return mutex != nullptr; }
    CrossProcessExclusiveLock(const CrossProcessExclusiveLock&) = delete;
};

#else // POSIX (macOS / Linux)

struct ShmSyncHandles {
    // Synchronization primitives reside inside ShmHeader for POSIX
};

class CrossProcessExclusiveLock {
public:
    CrossProcessExclusiveLock(ShmHeader* header, const ShmSyncHandles&, uint32_t = 0xFFFFFFFFu, bool = false)
        : m_header(header), m_acquired(false) {
        if (!m_header) return;
        if (pthread_rwlock_wrlock(&m_header->rwlock) == 0) {
            m_acquired = true;
        }
    }

    void drain() {}
    ~CrossProcessExclusiveLock() {
        if (m_acquired) {
            pthread_rwlock_unlock(&m_header->rwlock);
        }
    }

    bool isLocked() const noexcept { return m_acquired; }

private:
    ShmHeader* m_header;
    bool m_acquired;
};

class CrossProcessSharedLock {
public:
    CrossProcessSharedLock(ShmHeader* header, const ShmSyncHandles&, uint32_t)
        : m_header(header), m_acquired(false) {
        if (!m_header) return;
        if (pthread_rwlock_rdlock(&m_header->rwlock) == 0) {
            m_acquired = true;
        }
    }

    ~CrossProcessSharedLock() {
        if (m_acquired) {
            pthread_rwlock_unlock(&m_header->rwlock);
        }
    }

    bool isLocked() const noexcept { return m_acquired; }

private:
    ShmHeader* m_header;
    bool m_acquired;
};

#endif // _WIN32

} // namespace shm

#endif // SHM_RWLOCK_HPP
