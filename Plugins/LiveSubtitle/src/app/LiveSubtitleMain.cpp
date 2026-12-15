#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cstdint>
#include <string>
#include <vector>

#include "TranslationCore/Api.h"
#include "TranslationCore/Config.h"
#include "TranslationCore/Types.h"

namespace {

constexpr UINT WM_TC_NOTIFY = WM_APP + 101;
constexpr UINT_PTR TIMER_POLL_ID = 1;
constexpr int HOTKEY_F8_ID = 1;
constexpr size_t MAX_HISTORY_ITEMS = 200;

struct AppConfig {
    uint32_t engineType = TC_ENGINE_LOCAL;
    std::wstring endpoint = L"http://127.0.0.1:8080/v1/chat/completions";
    std::wstring apiKey;
    std::wstring model = L"qwen2.5-0.5b-instruct";
    std::wstring targetLang = L"zh-TW";
    int32_t audioSource = 0;
    int fontSize = 16;
    std::string asrModelPath = "Plugins\\LiveSubtitle\\models\\ggml-base.bin";
};

struct SubtitleEntry {
    std::wstring source;
    std::wstring translated;
};

AppConfig g_config;
std::vector<SubtitleEntry> g_history;
size_t g_scrollOffset = 0;
bool g_clickThrough = false;
HFONT g_fontSource = nullptr;
HFONT g_fontTranslated = nullptr;
bool g_tcInitialized = false;

std::string WideToUtf8(const std::wstring& wide) {
    if (wide.empty()) return {};
    int len = WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr);
    if (len <= 0) return {};
    std::string out(static_cast<size_t>(len), '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide.c_str(), static_cast<int>(wide.size()), out.data(), len, nullptr, nullptr);
    return out;
}

void RebuildFont() {
    if (g_fontSource) {
        DeleteObject(g_fontSource);
        g_fontSource = nullptr;
    }
    if (g_fontTranslated) {
        DeleteObject(g_fontTranslated);
        g_fontTranslated = nullptr;
    }
    HDC hdc = GetDC(nullptr);
    int dpiY = hdc ? GetDeviceCaps(hdc, LOGPIXELSY) : 96;
    if (hdc) ReleaseDC(nullptr, hdc);

    int sourceSize = std::max(10, g_config.fontSize - 3);
    int sourceHeight = -MulDiv(sourceSize, dpiY, 72);
    g_fontSource = CreateFontW(
        sourceHeight, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Microsoft YaHei UI"
    );

    int transHeight = -MulDiv(g_config.fontSize, dpiY, 72);
    g_fontTranslated = CreateFontW(
        transHeight, 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_DONTCARE, L"Microsoft YaHei UI"
    );
}

void ParseCommandLine() {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return;

    for (int i = 1; i < argc; ++i) {
        std::wstring arg = argv[i];
        auto hasNext = [&]() { return i + 1 < argc; };

        if (arg == L"--engine" && hasNext()) {
            int val = _wtoi(argv[++i]);
            if (val == 1) g_config.engineType = TC_ENGINE_LOCAL;
            else if (val == 2) g_config.engineType = TC_ENGINE_CLOUD;
            else if (val == 0) g_config.engineType = TC_ENGINE_MOCK;
        } else if (arg == L"--endpoint" && hasNext()) {
            g_config.endpoint = argv[++i];
        } else if (arg == L"--api-key" && hasNext()) {
            g_config.apiKey = argv[++i];
        } else if (arg == L"--model" && hasNext()) {
            g_config.model = argv[++i];
        } else if (arg == L"--target" && hasNext()) {
            g_config.targetLang = argv[++i];
        } else if (arg == L"--audio" && hasNext()) {
            g_config.audioSource = _wtoi(argv[++i]);
        } else if (arg == L"--font-size" && hasNext()) {
            g_config.fontSize = std::clamp(_wtoi(argv[++i]), 10, 48);
        } else if (arg == L"--asr-model" && hasNext()) {
            g_config.asrModelPath = WideToUtf8(argv[++i]);
        }
    }

    LocalFree(argv);
}

void PollTranslationResults(HWND hwnd) {
    if (!g_tcInitialized) return;

    TC_Result results[16]{};
    uint32_t count = 0;
    bool updated = false;

    for (;;) {
        int32_t rc = TC_PollResult(results, 16, &count);
        if (rc != TC_STATUS_OK || count == 0) break;

        for (uint32_t i = 0; i < count; ++i) {
            if (results[i].status == TC_STATUS_OK && results[i].translated_text[0] != L'\0') {
                SubtitleEntry entry;
                entry.source = results[i].source_text;
                entry.translated = results[i].translated_text;
                g_history.push_back(std::move(entry));
                if (g_history.size() > MAX_HISTORY_ITEMS) {
                    g_history.erase(g_history.begin());
                }
                g_scrollOffset = 0;
                updated = true;
            }
        }
        if (count < 16) break;
    }

    if (updated) {
        InvalidateRect(hwnd, nullptr, TRUE);
    }
}

void ToggleClickThrough(HWND hwnd) {
    g_clickThrough = !g_clickThrough;
    LONG_PTR exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if (g_clickThrough) {
        exStyle |= WS_EX_TRANSPARENT;
    } else {
        exStyle &= ~WS_EX_TRANSPARENT;
    }
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, exStyle);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
}

void PaintSubtitleWindow(HWND hwnd) {
    PAINTSTRUCT ps{};
    HDC hdc = BeginPaint(hwnd, &ps);
    if (!hdc) return;

    RECT rc{};
    GetClientRect(hwnd, &rc);
    int width = rc.right - rc.left;
    int height = rc.bottom - rc.top;

    HDC memDC = CreateCompatibleDC(hdc);
    HBITMAP memBmp = CreateCompatibleBitmap(hdc, width, height);
    HGDIOBJ oldBmp = SelectObject(memDC, memBmp);

    HBRUSH bgBrush = CreateSolidBrush(RGB(255, 255, 255));
    FillRect(memDC, &rc, bgBrush);
    DeleteObject(bgBrush);

    HPEN borderPen = CreatePen(PS_SOLID, 1, RGB(210, 210, 210));
    HGDIOBJ oldPen = SelectObject(memDC, borderPen);
    HGDIOBJ oldBrush = SelectObject(memDC, GetStockObject(NULL_BRUSH));
    Rectangle(memDC, 0, 0, width, height);
    SelectObject(memDC, oldBrush);
    SelectObject(memDC, oldPen);
    DeleteObject(borderPen);

    SetBkMode(memDC, TRANSPARENT);
    HGDIOBJ oldFont = g_fontTranslated ? SelectObject(memDC, g_fontTranslated) : nullptr;

    RECT textRect = rc;
    textRect.left += 14;
    textRect.top += 10;
    textRect.right -= 14;
    textRect.bottom -= 10;

    if (g_history.empty()) {
        SetTextColor(memDC, RGB(110, 110, 110));
        const wchar_t* waiting = L"即時字幕已啟動，等待語音輸入...";
        DrawTextW(memDC, waiting, -1, &textRect, DT_WORDBREAK | DT_LEFT | DT_TOP | DT_NOPREFIX);
    } else {
        size_t idx = (g_scrollOffset < g_history.size())
                         ? (g_history.size() - 1 - g_scrollOffset)
                         : 0;
        const SubtitleEntry& entry = g_history[idx];

        if (!entry.source.empty()) {
            if (g_fontSource) SelectObject(memDC, g_fontSource);
            SetTextColor(memDC, RGB(95, 105, 118));
            RECT calcRect = textRect;
            int srcHeight = DrawTextW(memDC, entry.source.c_str(), static_cast<int>(entry.source.size()),
                                      &calcRect, DT_CALCRECT | DT_WORDBREAK | DT_LEFT | DT_TOP | DT_NOPREFIX);
            DrawTextW(memDC, entry.source.c_str(), static_cast<int>(entry.source.size()),
                      &textRect, DT_WORDBREAK | DT_LEFT | DT_TOP | DT_NOPREFIX);
            textRect.top += srcHeight + 4;
        }

        if (g_fontTranslated) SelectObject(memDC, g_fontTranslated);
        SetTextColor(memDC, RGB(24, 24, 28));
        DrawTextW(memDC, entry.translated.c_str(), static_cast<int>(entry.translated.size()),
                  &textRect, DT_WORDBREAK | DT_LEFT | DT_TOP | DT_NOPREFIX);
    }

    if (oldFont) SelectObject(memDC, oldFont);

    BitBlt(hdc, 0, 0, width, height, memDC, 0, 0, SRCCOPY);
    SelectObject(memDC, oldBmp);
    DeleteObject(memBmp);
    DeleteDC(memDC);

    EndPaint(hwnd, &ps);
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CREATE: {
            RegisterHotKey(hwnd, HOTKEY_F8_ID, 0, VK_F8);
            SetTimer(hwnd, TIMER_POLL_ID, 100, nullptr);
            return 0;
        }
        case WM_TC_NOTIFY:
        case WM_TIMER: {
            if (msg == WM_TC_NOTIFY || wParam == TIMER_POLL_ID) {
                PollTranslationResults(hwnd);
            }
            return 0;
        }
        case WM_LBUTTONDOWN: {
            if (!g_clickThrough) {
                ReleaseCapture();
                SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
            }
            return 0;
        }
        case WM_MOUSEWHEEL: {
            int delta = GET_WHEEL_DELTA_WPARAM(wParam);
            if (GET_KEYSTATE_WPARAM(wParam) & MK_CONTROL) {
                g_config.fontSize = std::clamp(g_config.fontSize + (delta > 0 ? 2 : -2), 10, 48);
                RebuildFont();
                InvalidateRect(hwnd, nullptr, TRUE);
            } else if (!g_history.empty()) {
                if (delta > 0 && g_scrollOffset + 1 < g_history.size()) {
                    ++g_scrollOffset;
                } else if (delta < 0 && g_scrollOffset > 0) {
                    --g_scrollOffset;
                }
                InvalidateRect(hwnd, nullptr, TRUE);
            }
            return 0;
        }
        case WM_HOTKEY: {
            if (wParam == HOTKEY_F8_ID) {
                ToggleClickThrough(hwnd);
            }
            return 0;
        }
        case WM_KEYDOWN: {
            if (wParam == VK_F8) {
                ToggleClickThrough(hwnd);
            }
            return 0;
        }
        case WM_PAINT: {
            PaintSubtitleWindow(hwnd);
            return 0;
        }
        case WM_DESTROY: {
            KillTimer(hwnd, TIMER_POLL_ID);
            UnregisterHotKey(hwnd, HOTKEY_F8_ID);
            if (g_tcInitialized) {
                TC_StopAudioCapture();
                TC_UnregisterNotifier();
                TC_Shutdown();
                g_tcInitialized = false;
            }
            if (g_fontSource) {
                DeleteObject(g_fontSource);
                g_fontSource = nullptr;
            }
            if (g_fontTranslated) {
                DeleteObject(g_fontTranslated);
                g_fontTranslated = nullptr;
            }
            PostQuitMessage(0);
            return 0;
        }
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
}

} // namespace

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int nCmdShow) {
    ParseCommandLine();
    RebuildFont();

    const wchar_t* kClassName = L"RMTLiveSubtitleWindow";
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = WndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpszClassName = kClassName;
    if (!RegisterClassExW(&wc)) {
        return 1;
    }

    RECT workArea{};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &workArea, 0);
    constexpr int kWidth = 680;
    constexpr int kHeight = 130;
    int x = workArea.left + ((workArea.right - workArea.left) - kWidth) / 2;
    int y = workArea.bottom - kHeight - 40;

    HWND hwnd = CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_TOOLWINDOW,
        kClassName,
        L"RMT Live Subtitle",
        WS_POPUP,
        x, y, kWidth, kHeight,
        nullptr, nullptr, hInstance, nullptr
    );
    if (!hwnd) {
        return 1;
    }

    SetLayeredWindowAttributes(hwnd, 0, 230, LWA_ALPHA);

    TC_Config tcCfg{};
    tcCfg.struct_size = sizeof(TC_Config);
    tcCfg.abi_version = TC_ABI_VERSION;
    tcCfg.input_queue_capacity = TC_DEFAULT_INPUT_QUEUE_CAPACITY;
    tcCfg.translation_queue_capacity = TC_DEFAULT_TRANSLATION_QUEUE_CAPACITY;
    tcCfg.result_queue_capacity = TC_DEFAULT_RESULT_QUEUE_CAPACITY;
    tcCfg.worker_count = TC_DEFAULT_WORKER_COUNT;
    tcCfg.context_window_size = TC_DEFAULT_CONTEXT_WINDOW_SIZE;
    tcCfg.aging_interval_ms = TC_DEFAULT_AGING_INTERVAL_MS;
    tcCfg.aging_boost_step = TC_DEFAULT_AGING_BOOST_STEP;

    int32_t initRc = TC_Initialize(&tcCfg);
    if (initRc == TC_STATUS_OK || initRc == TC_STATUS_ALREADY_INITIALIZED) {
        g_tcInitialized = true;

        TC_EngineConfig engCfg{};
        engCfg.struct_size = sizeof(TC_EngineConfig);
        engCfg.abi_version = TC_ABI_VERSION;
        engCfg.engine_type = g_config.engineType;
        engCfg.endpoint = g_config.endpoint.empty() ? nullptr : g_config.endpoint.c_str();
        engCfg.api_key = g_config.apiKey.empty() ? nullptr : g_config.apiKey.c_str();
        engCfg.model = g_config.model.empty() ? nullptr : g_config.model.c_str();
        engCfg.timeout_ms = 0;

        TC_ConfigureEngine(&engCfg);
        if (!g_config.targetLang.empty()) {
            TC_SetTargetLanguage(g_config.targetLang.c_str());
        }
        TC_RegisterNotifier(hwnd, WM_TC_NOTIFY);
        const auto rc = TC_StartAudioCapture(g_config.audioSource, g_config.asrModelPath.c_str());
        if (rc != TC_STATUS_OK) {
            DestroyWindow(hwnd);
            return rc == TC_STATUS_INVALID_ARG ? 2 : 3;
        }
    } else {
        DestroyWindow(hwnd);
        return 1;
    }
    ShowWindow(hwnd, nCmdShow);
    UpdateWindow(hwnd);

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    return static_cast<int>(msg.wParam);
}
