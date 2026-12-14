#include "timing_scheduler.h"

#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <queue>
#include <stop_token>
#include <thread>
#include <vector>

namespace {

struct HeapNode {
    TS_Event event;
    uint64_t seq;
};

struct HeapCompare {
    bool operator()(const HeapNode& a, const HeapNode& b) const noexcept {
        if (a.event.time_sec != b.event.time_sec)
            return a.event.time_sec > b.event.time_sec;
        return a.seq > b.seq;
    }
};

using EventQueue = std::priority_queue<HeapNode, std::vector<HeapNode>, HeapCompare>;

int64_t NowSec() noexcept {
    using namespace std::chrono;
    return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
}

class SchedulerImpl {
public:
    SchedulerImpl() {
        worker_ = std::jthread([this](std::stop_token st) { WorkerLoop(st); });
    }

    ~SchedulerImpl() {
        worker_.request_stop();
        cv_.notify_all();
    }

    void SetNotifyWindow(void* hwnd, uint32_t msg) {
        std::lock_guard lock(mtx_);
        hwnd_ = hwnd;
        msg_ = msg;
        notified_ = false;
        cv_.notify_all();
    }

    void Start() {
        std::lock_guard lock(mtx_);
        running_ = true;
        notified_ = false;
        cv_.notify_all();
    }

    void Suspend() {
        std::lock_guard lock(mtx_);
        running_ = false;
        notified_ = false;
        cv_.notify_all();
    }

    void Resume() {
        std::lock_guard lock(mtx_);
        running_ = true;
        notified_ = false;
        cv_.notify_all();
    }

    void Stop() {
        std::lock_guard lock(mtx_);
        running_ = false;
        notified_ = false;
        heap_ = EventQueue{};
        cv_.notify_all();
    }

    void Clear() {
        std::lock_guard lock(mtx_);
        notified_ = false;
        heap_ = EventQueue{};
        cv_.notify_all();
    }

    int32_t PushEvent(int64_t time_sec, int32_t kind, int64_t index, int64_t item_id, int64_t generation) {
        std::lock_guard lock(mtx_);
        TS_Event ev{};
        ev.time_sec = time_sec;
        ev.index = index;
        ev.item_id = item_id;
        ev.generation = generation;
        ev.kind = kind;
        ev.reserved = 0;

        heap_.push(HeapNode{ev, ++seq_});
        notified_ = false;
        cv_.notify_all();
        return 1;
    }

    int32_t PollDueEvents(int64_t now_sec, TS_Event* out_events, int32_t max_events) {
        if (!out_events || max_events <= 0)
            return 0;

        std::lock_guard lock(mtx_);
        int32_t count = 0;
        while (count < max_events && !heap_.empty()) {
            const TS_Event& top = heap_.top().event;
            if (top.time_sec > now_sec)
                break;
            out_events[count++] = top;
            heap_.pop();
        }
        notified_ = false;
        cv_.notify_all();
        return count;
    }

    int32_t IsRunning() const {
        std::lock_guard lock(mtx_);
        return running_ ? 1 : 0;
    }

    int32_t Size() const {
        std::lock_guard lock(mtx_);
        return static_cast<int32_t>(heap_.size());
    }

private:
    void WorkerLoop(std::stop_token st) {
        std::unique_lock lock(mtx_);
        while (!st.stop_requested()) {
            if (!running_ || heap_.empty() || notified_) {
                cv_.wait(lock, st, [this, &st]() {
                    return st.stop_requested() || (running_ && !heap_.empty() && !notified_);
                });
                if (st.stop_requested())
                    break;
                continue;
            }

            const int64_t target_sec = heap_.top().event.time_sec;
            const int64_t now_sec = NowSec();

            if (target_sec <= now_sec) {
                if (hwnd_ != nullptr && msg_ != 0) {
                    notified_ = true;
                    void* hwnd = hwnd_;
                    uint32_t msg = msg_;
                    lock.unlock();
                    ::PostMessageW(static_cast<HWND>(hwnd), msg, 0, 0);
                    lock.lock();
                } else {
                    notified_ = true;
                }
                continue;
            }

            using namespace std::chrono;
            const auto target_tp = system_clock::time_point{seconds{target_sec}};
            cv_.wait_until(lock, st, target_tp, [this, &st, target_sec]() {
                return st.stop_requested()
                    || !running_
                    || heap_.empty()
                    || notified_
                    || heap_.top().event.time_sec < target_sec;
            });
        }
    }

    mutable std::mutex mtx_;
    std::condition_variable_any cv_;
    EventQueue heap_;
    uint64_t seq_{0};
    void* hwnd_{nullptr};
    uint32_t msg_{0};
    bool running_{false};
    bool notified_{false};
    std::jthread worker_;
};

} // namespace

extern "C" {

TS_API void* TS_Create() {
    return new SchedulerImpl();
}

TS_API void TS_Destroy(void* handle) {
    delete static_cast<SchedulerImpl*>(handle);
}

TS_API void TS_SetNotifyWindow(void* handle, void* hwnd, uint32_t msg) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->SetNotifyWindow(hwnd, msg);
}

TS_API void TS_Start(void* handle) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->Start();
}

TS_API void TS_Suspend(void* handle) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->Suspend();
}

TS_API void TS_Resume(void* handle) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->Resume();
}

TS_API void TS_Stop(void* handle) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->Stop();
}

TS_API void TS_Clear(void* handle) {
    if (!handle) return;
    static_cast<SchedulerImpl*>(handle)->Clear();
}

TS_API int32_t TS_PushEvent(void* handle, int64_t time_sec, int32_t kind, int64_t index, int64_t item_id, int64_t generation) {
    if (!handle) return 0;
    return static_cast<SchedulerImpl*>(handle)->PushEvent(time_sec, kind, index, item_id, generation);
}

TS_API int32_t TS_PollDueEvents(void* handle, int64_t now_sec, TS_Event* out_events, int32_t max_events) {
    if (!handle) return 0;
    return static_cast<SchedulerImpl*>(handle)->PollDueEvents(now_sec, out_events, max_events);
}

TS_API int64_t TS_UnixNowSec() {
    return NowSec();
}

TS_API int32_t TS_IsRunning(void* handle) {
    if (!handle) return 0;
    return static_cast<SchedulerImpl*>(handle)->IsRunning();
}

TS_API int32_t TS_Size(void* handle) {
    if (!handle) return 0;
    return static_cast<SchedulerImpl*>(handle)->Size();
}

} // extern "C"
