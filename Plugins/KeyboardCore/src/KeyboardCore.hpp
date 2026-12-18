#pragma once

#include <cstdint>

#ifdef KEYBOARDCORE_EXPORTS
#define KBDCORE_API __declspec(dllexport)
#else
#define KBDCORE_API __declspec(dllimport)
#endif

extern "C" {

KBDCORE_API void* KbdCore_Create();
KBDCORE_API void KbdCore_Destroy(void* ctx);

KBDCORE_API int KbdCore_SetSlot(
    void* ctx,
    int slot,
    const wchar_t* deviceName,
    const wchar_t* vid,
    const wchar_t* pid,
    const wchar_t* transport,
    const wchar_t* alias
);

KBDCORE_API int KbdCore_ClearSlot(void* ctx, int slot);

KBDCORE_API int KbdCore_ResolveDevice(
    void* ctx,
    uint64_t hDevice,
    const wchar_t* deviceName,
    const wchar_t* vid,
    const wchar_t* pid,
    const wchar_t* transport
);

KBDCORE_API void KbdCore_InvalidateHandle(void* ctx, uint64_t hDevice);
KBDCORE_API void KbdCore_ClearHandles(void* ctx);

KBDCORE_API int KbdCore_StartCapture(void* ctx);
KBDCORE_API void KbdCore_StopCapture(void* ctx);
KBDCORE_API int KbdCore_GetLastTriggeredSlot(void* ctx);

}
