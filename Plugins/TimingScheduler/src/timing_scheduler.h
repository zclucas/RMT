#pragma once

#include <cstdint>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#ifdef TIMINGSCHEDULER_EXPORTS
#define TS_API __declspec(dllexport)
#else
#define TS_API __declspec(dllimport)
#endif

#ifdef __cplusplus
extern "C" {
#endif

enum TS_EventKind : int32_t {
    TS_EVENT_TRIGGER  = 1,
    TS_EVENT_DURATION = 2,
    TS_EVENT_END      = 3
};

struct TS_Event {
    int64_t time_sec;
    int64_t index;
    int64_t item_id;
    int64_t generation;
    int32_t kind;
    int32_t reserved;
};

TS_API void*   TS_Create();
TS_API void    TS_Destroy(void* handle);
TS_API void    TS_SetNotifyWindow(void* handle, void* hwnd, uint32_t msg);
TS_API void    TS_Start(void* handle);
TS_API void    TS_Suspend(void* handle);
TS_API void    TS_Resume(void* handle);
TS_API void    TS_Stop(void* handle);
TS_API void    TS_Clear(void* handle);
TS_API int32_t TS_PushEvent(void* handle, int64_t time_sec, int32_t kind, int64_t index, int64_t item_id, int64_t generation);
TS_API int32_t TS_RemoveEvent(void* handle, int32_t kind, int64_t key_id);
TS_API int32_t TS_PollDueEvents(void* handle, int64_t now_sec, TS_Event* out_events, int32_t max_events);
TS_API int64_t TS_UnixNowSec();
TS_API int32_t TS_IsRunning(void* handle);
TS_API int32_t TS_Size(void* handle);

#ifdef __cplusplus
}
#endif
