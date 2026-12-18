#define KEYBOARDCORE_EXPORTS
#include "KeyboardCore.hpp"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <SetupAPI.h>
#include <Cfgmgr32.h>
#include <hidsdi.h>

#include <algorithm>
#include <atomic>
#include <cwctype>
#include <future>
#include <mutex>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <vector>

namespace {

constexpr GUID kGuidDevInterfaceKeyboard = {
    0x884b96c3, 0x56ef, 0x11d1, {0xbc, 0x8c, 0x00, 0xa0, 0xc9, 0x14, 0x05, 0xdd}
};

std::wstring NormalizeUpper(const wchar_t* str) {
    if (!str) return {};
    std::wstring out(str);
    std::ranges::transform(out, out.begin(), [](wchar_t ch) {
        return static_cast<wchar_t>(std::towupper(ch));
    });
    return out;
}

std::wstring GetRawDevicePath(HANDLE hDevice) {
    if (!hDevice) return {};
    UINT charCount = 0;
    if (GetRawInputDeviceInfoW(hDevice, RIDI_DEVICENAME, nullptr, &charCount) != 0 || charCount == 0) {
        return {};
    }
    std::wstring path(charCount, L'\0');
    UINT copied = GetRawInputDeviceInfoW(hDevice, RIDI_DEVICENAME, path.data(), &charCount);
    if (copied == static_cast<UINT>(-1) || copied == 0) {
        return {};
    }
    while (!path.empty() && path.back() == L'\0') {
        path.pop_back();
    }
    return path;
}

void ParseDevicePathMetadata(const std::wstring& normPath,
                             std::wstring& outVid,
                             std::wstring& outPid,
                             std::wstring& outTransport) {
    outVid.clear();
    outPid.clear();
    outTransport.clear();
    if (normPath.empty()) return;

    auto extractHex4 = [&](std::wstring_view prefix) -> std::wstring {
        size_t pos = normPath.find(prefix);
        if (pos == std::wstring::npos) return {};
        pos += prefix.size();
        if (pos + 4 <= normPath.size()) {
            return normPath.substr(pos, 4);
        }
        return {};
    };

    outVid = extractHex4(L"VID_");
    if (outVid.empty()) outVid = extractHex4(L"VID&");
    outPid = extractHex4(L"PID_");
    if (outPid.empty()) outPid = extractHex4(L"PID&");

    if (normPath.find(L"BTHLE") != std::wstring::npos) {
        outTransport = L"BLE";
    } else if (normPath.find(L"BTHENUM") != std::wstring::npos || normPath.find(L"BTH") != std::wstring::npos) {
        outTransport = L"BT";
    } else if (normPath.find(L"HID") != std::wstring::npos) {
        outTransport = L"USB";
    }
}

std::wstring QueryPhysicalIdentity(DEVINST devInst, const wchar_t* interfacePath,
                                   const std::wstring& normInterfacePath) {
    std::wstring usbInstanceId;
    DEVINST curr = devInst;
    for (int depth = 0; depth < 16 && curr != 0; ++depth) {
        wchar_t devIdBuf[MAX_DEVICE_ID_LEN] = {};
        if (CM_Get_Device_IDW(curr, devIdBuf, MAX_DEVICE_ID_LEN, 0) == CR_SUCCESS) {
            std::wstring devId = NormalizeUpper(devIdBuf);
            if (devId.starts_with(L"BTHENUM\\DEV_") ||
                devId.starts_with(L"BTHLEDEVICE\\") ||
                devId.starts_with(L"BTHLE\\")) {
                return devId;
            }
            if (usbInstanceId.empty() && devId.starts_with(L"USB\\")) {
                usbInstanceId = devId;
            }
        }
        DEVINST parent = 0;
        if (CM_Get_Parent(&parent, curr, 0) != CR_SUCCESS) {
            break;
        }
        curr = parent;
    }

    if (!usbInstanceId.empty()) {
        if (interfacePath && interfacePath[0] != L'\0') {
            HANDLE hDev = CreateFileW(
                interfacePath,
                0,
                FILE_SHARE_READ | FILE_SHARE_WRITE,
                nullptr,
                OPEN_EXISTING,
                0,
                nullptr
            );
            if (hDev != INVALID_HANDLE_VALUE) {
                wchar_t serialBuf[256] = {};
                BOOL ok = HidD_GetSerialNumberString(hDev, serialBuf, sizeof(serialBuf));
                CloseHandle(hDev);
                if (ok && serialBuf[0] != L'\0') {
                    std::wstring hardwareId = usbInstanceId;
                    if (auto pos = hardwareId.rfind(L'\\'); pos != std::wstring::npos) {
                        hardwareId.resize(pos);
                    }
                    return L"USB-SERIAL|" + hardwareId + L"|" + NormalizeUpper(serialBuf);
                }
            }
        }
        return L"USB-INSTANCE|" + usbInstanceId;
    }

    return normInterfacePath;
}

struct SlotFingerprint {
    bool active = false;
    std::wstring deviceName;
    std::wstring physicalIdentity;
    std::wstring vid;
    std::wstring pid;
    std::wstring transport;
    std::wstring alias;
};

struct ActiveDeviceInfo {
    std::wstring vid;
    std::wstring pid;
    std::wstring transport;
};

class KeyboardCoreContext {
public:
    KeyboardCoreContext() {
        RefreshDeviceInterfaces();
    }

    ~KeyboardCoreContext() {
        StopCapture();
    }

    int SetSlot(int slot, const wchar_t* deviceName, const wchar_t* vid,
                const wchar_t* pid, const wchar_t* transport, const wchar_t* alias) {
        if (slot < 1) return 0;
        std::scoped_lock lock(mutex_);
        auto& s = slots_[slot];
        s.active = true;
        s.deviceName = NormalizeUpper(deviceName);
        s.physicalIdentity = ResolvePhysicalIdentity(s.deviceName);
        s.vid = NormalizeUpper(vid);
        s.pid = NormalizeUpper(pid);
        s.transport = NormalizeUpper(transport);
        s.alias = alias ? std::wstring(alias) : std::wstring{};
        handleCache_.clear();
        return 1;
    }

    int ClearSlot(int slot) {
        if (slot < 1) return 0;
        std::scoped_lock lock(mutex_);
        slots_.erase(slot);
        handleCache_.clear();
        return 1;
    }

    int ResolveDevice(uint64_t hDevice, const wchar_t* deviceName,
                      const wchar_t* vid, const wchar_t* pid, const wchar_t* transport) {
        std::scoped_lock lock(mutex_);

        if (hDevice != 0) {
            if (auto it = handleCache_.find(hDevice); it != handleCache_.end()) {
                return it->second;
            }
        }

        const std::wstring normName = NormalizeUpper(deviceName);
        const std::wstring normPhysical = ResolvePhysicalIdentity(normName);
        const std::wstring normVid = NormalizeUpper(vid);
        const std::wstring normPid = NormalizeUpper(pid);
        const std::wstring normTransport = NormalizeUpper(transport);

        if (!normName.empty()) {
            activeDevices_[normName] = ActiveDeviceInfo{normVid, normPid, normTransport};
        }

        int result = 0;

        // Tier 1: Exact physicalIdentity or exact deviceName match
        if (!normName.empty()) {
            int exactMatch = 0;
            int exactCount = 0;
            for (const auto& [slotId, fp] : slots_) {
                if (fp.active &&
                    ((!normPhysical.empty() && !fp.physicalIdentity.empty() &&
                      fp.physicalIdentity == normPhysical) ||
                     (!fp.deviceName.empty() && fp.deviceName == normName))) {
                    exactMatch = slotId;
                    ++exactCount;
                }
            }
            if (exactCount == 1) {
                result = exactMatch;
            } else if (exactCount > 1) {
                result = -1;
            }
        }

        // Tier 2: vid + pid + transport match (only if not ambiguous)
        if (result == 0 && !normVid.empty() && !normPid.empty()) {
            int vidPidMatch = 0;
            int vidPidCount = 0;
            for (const auto& [slotId, fp] : slots_) {
                if (fp.active &&
                    fp.vid == normVid &&
                    fp.pid == normPid &&
                    fp.transport == normTransport) {
                    vidPidMatch = slotId;
                    ++vidPidCount;
                }
            }

            if (vidPidCount > 1) {
                result = -1;
            } else if (vidPidCount == 1) {
                bool ambiguous = false;
                if (!normName.empty()) {
                    for (const auto& [devName, info] : activeDevices_) {
                        if (devName != normName &&
                            info.vid == normVid &&
                            info.pid == normPid &&
                            info.transport == normTransport) {
                            ambiguous = true;
                            break;
                        }
                    }
                }
                result = ambiguous ? -1 : vidPidMatch;
            }
        }

        if (hDevice != 0 && result >= 0) {
            handleCache_[hDevice] = result;
        }
        return result;
    }

    void InvalidateHandle(uint64_t hDevice) {
        std::scoped_lock lock(mutex_);
        handleCache_.erase(hDevice);
        RefreshDeviceInterfaces();
    }

    void ClearHandles() {
        std::scoped_lock lock(mutex_);
        handleCache_.clear();
        activeDevices_.clear();
        RefreshDeviceInterfaces();
    }

    int StartCapture() {
        if (captureRunning_.load(std::memory_order_acquire)) {
            return 1;
        }
        std::promise<bool> readyPromise;
        auto readyFuture = readyPromise.get_future();
        captureRunning_.store(true, std::memory_order_release);
        captureThread_ = std::thread(&KeyboardCoreContext::CaptureThreadProc, this, std::move(readyPromise));
        bool ok = readyFuture.get();
        if (!ok) {
            if (captureThread_.joinable()) {
                captureThread_.join();
            }
            captureRunning_.store(false, std::memory_order_release);
            return 0;
        }
        return 1;
    }

    void StopCapture() {
        if (!captureRunning_.exchange(false, std::memory_order_acq_rel)) {
            return;
        }
        HWND hwnd = captureHwnd_.load(std::memory_order_acquire);
        if (hwnd) {
            PostMessageW(hwnd, WM_QUIT, 0, 0);
        }
        if (captureThread_.joinable()) {
            captureThread_.join();
        }
        captureHwnd_.store(nullptr, std::memory_order_release);
    }

    int GetLastTriggeredSlot() const {
        return lastTriggeredSlot_.load(std::memory_order_acquire);
    }

private:
    static LRESULT CALLBACK CaptureWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        if (msg == WM_NCCREATE) {
            auto* cs = reinterpret_cast<CREATESTRUCTW*>(lParam);
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
            return TRUE;
        }
        auto* self = reinterpret_cast<KeyboardCoreContext*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        if (!self) {
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }
        if (msg == WM_INPUT) {
            UINT size = 0;
            if (GetRawInputData(reinterpret_cast<HRAWINPUT>(lParam), RID_INPUT, nullptr, &size, sizeof(RAWINPUTHEADER)) == 0 && size > 0) {
                std::vector<BYTE> buf(size);
                if (GetRawInputData(reinterpret_cast<HRAWINPUT>(lParam), RID_INPUT, buf.data(), &size, sizeof(RAWINPUTHEADER)) == size) {
                    const auto* raw = reinterpret_cast<const RAWINPUT*>(buf.data());
                    if (raw->header.dwType == RIM_TYPEKEYBOARD) {
                        const bool isKeyDown = (raw->data.keyboard.Flags & RI_KEY_BREAK) == 0;
                        if (isKeyDown) {
                            const uint64_t hDev = reinterpret_cast<uint64_t>(raw->header.hDevice);
                            int slot = 0;
                            {
                                std::scoped_lock lock(self->mutex_);
                                if (auto it = self->handleCache_.find(hDev); it != self->handleCache_.end()) {
                                    slot = it->second;
                                }
                            }
                            if (slot == 0 && hDev != 0) {
                                std::wstring devPath = GetRawDevicePath(raw->header.hDevice);
                                std::wstring normPath = NormalizeUpper(devPath.c_str());
                                std::wstring vid, pid, transport;
                                ParseDevicePathMetadata(normPath, vid, pid, transport);
                                slot = self->ResolveDevice(hDev, devPath.c_str(), vid.c_str(), pid.c_str(), transport.c_str());
                            }
                            self->lastTriggeredSlot_.store(slot >= 1 ? slot : 0, std::memory_order_release);
                        }
                    }
                }
            }
            return 0;
        }
        if (msg == WM_INPUT_DEVICE_CHANGE) {
            self->InvalidateHandle(static_cast<uint64_t>(lParam));
            return 0;
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    void CaptureThreadProc(std::promise<bool> readyPromise) {
        HINSTANCE hInst = GetModuleHandleW(nullptr);
        const wchar_t* className = L"RMT_KeyboardCore_RawInputClass";

        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(WNDCLASSEXW);
        wc.lpfnWndProc = CaptureWndProc;
        wc.hInstance = hInst;
        wc.lpszClassName = className;
        RegisterClassExW(&wc);

        HWND hwnd = CreateWindowExW(
            WS_EX_TOOLWINDOW,
            className,
            L"",
            WS_POPUP,
            0, 0, 0, 0,
            nullptr,
            nullptr,
            hInst,
            this
        );
        if (!hwnd) {
            readyPromise.set_value(false);
            return;
        }

        RAWINPUTDEVICE rid{};
        rid.usUsagePage = 0x01;
        rid.usUsage = 0x06;
        rid.dwFlags = RIDEV_INPUTSINK | RIDEV_DEVNOTIFY;
        rid.hwndTarget = hwnd;
        if (!RegisterRawInputDevices(&rid, 1, sizeof(RAWINPUTDEVICE))) {
            DestroyWindow(hwnd);
            UnregisterClassW(className, hInst);
            readyPromise.set_value(false);
            return;
        }

        captureHwnd_.store(hwnd, std::memory_order_release);
        readyPromise.set_value(true);

        MSG msg;
        while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        captureHwnd_.store(nullptr, std::memory_order_release);
        DestroyWindow(hwnd);
        UnregisterClassW(className, hInst);
    }
    void RefreshDeviceInterfaces() {
        interfaceToPhysical_.clear();
        HDEVINFO hDevInfo = SetupDiGetClassDevsW(
            &kGuidDevInterfaceKeyboard,
            nullptr,
            nullptr,
            DIGCF_PRESENT | DIGCF_DEVICEINTERFACE
        );
        if (hDevInfo == INVALID_HANDLE_VALUE) {
            return;
        }

        SP_DEVICE_INTERFACE_DATA ifData{};
        ifData.cbSize = sizeof(SP_DEVICE_INTERFACE_DATA);
        for (DWORD index = 0;
             SetupDiEnumDeviceInterfaces(hDevInfo, nullptr, &kGuidDevInterfaceKeyboard, index, &ifData);
             ++index) {
            DWORD requiredSize = 0;
            SetupDiGetDeviceInterfaceDetailW(hDevInfo, &ifData, nullptr, 0, &requiredSize, nullptr);
            if (requiredSize == 0) {
                continue;
            }

            std::vector<BYTE> buffer(requiredSize);
            auto* detailData = reinterpret_cast<SP_DEVICE_INTERFACE_DETAIL_DATA_W*>(buffer.data());
            detailData->cbSize = sizeof(SP_DEVICE_INTERFACE_DETAIL_DATA_W);

            SP_DEVINFO_DATA devInfoData{};
            devInfoData.cbSize = sizeof(SP_DEVINFO_DATA);
            if (!SetupDiGetDeviceInterfaceDetailW(
                    hDevInfo, &ifData, detailData, requiredSize, nullptr, &devInfoData)) {
                continue;
            }

            std::wstring normPath = NormalizeUpper(detailData->DevicePath);
            if (!normPath.empty()) {
                interfaceToPhysical_[normPath] =
                    QueryPhysicalIdentity(devInfoData.DevInst, detailData->DevicePath, normPath);
            }
        }

        SetupDiDestroyDeviceInfoList(hDevInfo);
    }

    std::wstring ResolvePhysicalIdentity(const std::wstring& normDeviceName) {
        if (normDeviceName.empty()) {
            return {};
        }
        if (auto it = interfaceToPhysical_.find(normDeviceName); it != interfaceToPhysical_.end()) {
            return it->second;
        }
        RefreshDeviceInterfaces();
        if (auto it = interfaceToPhysical_.find(normDeviceName); it != interfaceToPhysical_.end()) {
            return it->second;
        }
        return normDeviceName;
    }

    std::mutex mutex_;
    std::unordered_map<int, SlotFingerprint> slots_;
    std::unordered_map<uint64_t, int> handleCache_;
    std::unordered_map<std::wstring, ActiveDeviceInfo> activeDevices_;
    std::unordered_map<std::wstring, std::wstring> interfaceToPhysical_;
    std::atomic<int> lastTriggeredSlot_{0};
    std::atomic<bool> captureRunning_{false};
    std::atomic<HWND> captureHwnd_{nullptr};
    std::thread captureThread_;
};

}  // namespace

extern "C" {

KBDCORE_API void* KbdCore_Create() {
    return new KeyboardCoreContext();
}

KBDCORE_API void KbdCore_Destroy(void* ctx) {
    delete static_cast<KeyboardCoreContext*>(ctx);
}

KBDCORE_API int KbdCore_SetSlot(
    void* ctx,
    int slot,
    const wchar_t* deviceName,
    const wchar_t* vid,
    const wchar_t* pid,
    const wchar_t* transport,
    const wchar_t* alias
) {
    if (!ctx) return 0;
    return static_cast<KeyboardCoreContext*>(ctx)->SetSlot(
        slot, deviceName, vid, pid, transport, alias
    );
}

KBDCORE_API int KbdCore_ClearSlot(void* ctx, int slot) {
    if (!ctx) return 0;
    return static_cast<KeyboardCoreContext*>(ctx)->ClearSlot(slot);
}

KBDCORE_API int KbdCore_ResolveDevice(
    void* ctx,
    uint64_t hDevice,
    const wchar_t* deviceName,
    const wchar_t* vid,
    const wchar_t* pid,
    const wchar_t* transport
) {
    if (!ctx) return 0;
    return static_cast<KeyboardCoreContext*>(ctx)->ResolveDevice(
        hDevice, deviceName, vid, pid, transport
    );
}

KBDCORE_API void KbdCore_InvalidateHandle(void* ctx, uint64_t hDevice) {
    if (!ctx) return;
    static_cast<KeyboardCoreContext*>(ctx)->InvalidateHandle(hDevice);
}

KBDCORE_API void KbdCore_ClearHandles(void* ctx) {
    if (!ctx) return;
    static_cast<KeyboardCoreContext*>(ctx)->ClearHandles();
}

KBDCORE_API int KbdCore_StartCapture(void* ctx) {
    if (!ctx) return 0;
    return static_cast<KeyboardCoreContext*>(ctx)->StartCapture();
}

KBDCORE_API void KbdCore_StopCapture(void* ctx) {
    if (!ctx) return;
    static_cast<KeyboardCoreContext*>(ctx)->StopCapture();
}

KBDCORE_API int KbdCore_GetLastTriggeredSlot(void* ctx) {
    if (!ctx) return 0;
    return static_cast<KeyboardCoreContext*>(ctx)->GetLastTriggeredSlot();
}

}
