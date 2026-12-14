#include "timing_scheduler.h"

#include <cassert>
#include <chrono>
#include <cstdint>
#include <iostream>
#include <thread>
#include <windows.h>

namespace {

void TestPost2038AndLongDelay() {
    void* ts = TS_Create();
    assert(ts != nullptr);

    // 2050-01-01 00:00:00 UTC in milliseconds (well past 2038-01-19)
    constexpr int64_t kYear2050Ms = 2524608000000LL;
    // > 2147483647 ms (~57.8 days)
    const int64_t now = TS_UnixNowSec();
    const int64_t longDelayMs = now + 5000000000LL;

    TS_PushEvent(ts, kYear2050Ms, TS_EVENT_TRIGGER, 1, 0, 0);
    TS_PushEvent(ts, longDelayMs, TS_EVENT_DURATION, 0, 42, 7);
    assert(TS_Size(ts) == 2);

    TS_Event out[4]{};
    // Neither should be due at 'now'
    assert(TS_PollDueEvents(ts, now, out, 4) == 0);
    assert(TS_Size(ts) == 2);

    // At longDelayMs, only longDelayMs should be due
    int32_t n = TS_PollDueEvents(ts, longDelayMs, out, 4);
    assert(n == 1);
    assert(out[0].kind == TS_EVENT_DURATION);
    assert(out[0].item_id == 42);
    assert(out[0].generation == 7);
    assert(out[0].time_sec == longDelayMs);

    // At kYear2050Ms, the 2050 event should be due
    n = TS_PollDueEvents(ts, kYear2050Ms, out, 4);
    assert(n == 1);
    assert(out[0].kind == TS_EVENT_TRIGGER);
    assert(out[0].index == 1);
    assert(out[0].time_sec == kYear2050Ms);
    assert(TS_Size(ts) == 0);

    TS_Destroy(ts);
    std::cout << "[PASS] TestPost2038AndLongDelay\n";
}

void TestSuspendResumeClearStop() {
    void* ts = TS_Create();
    assert(ts != nullptr);
    assert(TS_IsRunning(ts) == 0);

    TS_Start(ts);
    assert(TS_IsRunning(ts) == 1);

    TS_PushEvent(ts, 1000, TS_EVENT_TRIGGER, 10, 0, 0);
    TS_PushEvent(ts, 2000, TS_EVENT_END, 0, 0, 3);
    assert(TS_Size(ts) == 2);

    TS_Suspend(ts);
    assert(TS_IsRunning(ts) == 0);
    assert(TS_Size(ts) == 2);

    TS_Resume(ts);
    assert(TS_IsRunning(ts) == 1);
    assert(TS_Size(ts) == 2);

    TS_Clear(ts);
    assert(TS_Size(ts) == 0);
    assert(TS_IsRunning(ts) == 1);

    TS_PushEvent(ts, 3000, TS_EVENT_TRIGGER, 11, 0, 0);
    assert(TS_Size(ts) == 1);

    TS_Stop(ts);
    assert(TS_IsRunning(ts) == 0);
    assert(TS_Size(ts) == 0);

    TS_Destroy(ts);
    std::cout << "[PASS] TestSuspendResumeClearStop\n";
}

void TestPostMessageWakeup() {
    constexpr UINT WM_TEST_SCHED = WM_APP + 0x101;
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"TimingSchedulerTestMsgWnd";
    RegisterClassExW(&wc);

    HWND hwnd = CreateWindowExW(
        0, wc.lpszClassName, L"", 0,
        0, 0, 0, 0,
        HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
    assert(hwnd != nullptr);

    void* ts = TS_Create();
    TS_SetNotifyWindow(ts, hwnd, WM_TEST_SCHED);
    TS_Start(ts);

    const int64_t targetMs = TS_UnixNowSec() + 1;
    TS_PushEvent(ts, targetMs, TS_EVENT_TRIGGER, 99, 0, 0);

    bool received = false;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(2);
    MSG msg{};
    while (std::chrono::steady_clock::now() < deadline) {
        while (PeekMessageW(&msg, hwnd, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_TEST_SCHED) {
                received = true;
                break;
            }
            DispatchMessageW(&msg);
        }
        if (received)
            break;
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    assert(received);

    TS_Event out[4]{};
    int32_t count = TS_PollDueEvents(ts, TS_UnixNowSec(), out, 4);
    assert(count == 1);
    assert(out[0].kind == TS_EVENT_TRIGGER);
    assert(out[0].index == 99);

    TS_Destroy(ts);
    DestroyWindow(hwnd);
    UnregisterClassW(wc.lpszClassName, wc.hInstance);
    std::cout << "[PASS] TestPostMessageWakeup\n";
}

void TestUpsertAndRemoveEvent() {
    void* ts = TS_Create();
    assert(ts != nullptr);

    // Insert 3 events: trigger(1)=300, duration(42)=200, end(0)=100
    TS_PushEvent(ts, 300, TS_EVENT_TRIGGER, 1, 0, 0);
    TS_PushEvent(ts, 200, TS_EVENT_DURATION, 0, 42, 0);
    TS_PushEvent(ts, 100, TS_EVENT_END, 0, 0, 0);
    assert(TS_Size(ts) == 3);

    // Upsert trigger(1) to 50 (SiftUp to top)
    TS_PushEvent(ts, 50, TS_EVENT_TRIGGER, 1, 0, 0);
    assert(TS_Size(ts) == 3);

    TS_Event out[4]{};
    // At 60, only trigger(1) at 50 is due
    assert(TS_PollDueEvents(ts, 60, out, 4) == 1);
    assert(out[0].kind == TS_EVENT_TRIGGER);
    assert(out[0].index == 1);
    assert(out[0].time_sec == 50);
    assert(TS_Size(ts) == 2);

    // Upsert end(0) from 100 to 250 (SiftDown below duration(42)=200)
    TS_PushEvent(ts, 250, TS_EVENT_END, 0, 0, 0);
    assert(TS_Size(ts) == 2);

    // Remove duration(42)
    assert(TS_RemoveEvent(ts, TS_EVENT_DURATION, 42) == 1);
    assert(TS_RemoveEvent(ts, TS_EVENT_DURATION, 42) == 0);
    assert(TS_Size(ts) == 1);

    // Only end(0) at 250 remains
    assert(TS_PollDueEvents(ts, 249, out, 4) == 0);
    assert(TS_PollDueEvents(ts, 250, out, 4) == 1);
    assert(out[0].kind == TS_EVENT_END);
    assert(out[0].time_sec == 250);
    assert(TS_Size(ts) == 0);

    TS_Destroy(ts);
    std::cout << "[PASS] TestUpsertAndRemoveEvent\n";
}

} // namespace

int main() {
    TestPost2038AndLongDelay();
    TestSuspendResumeClearStop();
    TestPostMessageWakeup();
    TestUpsertAndRemoveEvent();
    std::cout << "All TimingScheduler tests passed.\n";
    return 0;
}
