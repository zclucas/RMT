#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cstdint>
#include <utility>
#include <mutex>
#include <cwchar>
#include <string>
#include <vector>
#include <deque>
#include "OnlineAsr.h"

#include "TranslationCore/Api.h"
#include "TranslationCore/Config.h"
#include "TranslationCore/Types.h"

namespace {

constexpr UINT WM_TC_NOTIFY = WM_APP + 101;
constexpr UINT_PTR TIMER_POLL_ID = 1;
constexpr UINT_PTR TIMER_FIT_ID = 2;
constexpr int HOTKEY_F8_ID = 1;
constexpr size_t MAX_HISTORY_ITEMS = 200;

struct AppConfig {
    std::wstring onlineDll;
    std::array<std::string,4> onlineFiles;
    uint32_t engineType = TC_ENGINE_LOCAL;
    std::wstring endpoint = L"http://127.0.0.1:8080/v1/chat/completions";
    std::wstring apiKey;
    std::wstring model = L"qwen2.5-0.5b-instruct";
    std::wstring targetLang = L"zh-TW";
    int32_t audioSource = 0;
    int fontSize = 16;
    std::string asrModelPath = "Plugins\\LiveSubtitle\\models\\ggml-base.bin";
};

// 与 Thread/Work.ahk 的字幕翻译进程共享匿名映射。每次仅一方持有文本槽。
// 0 空闲，1 原文待翻译，2 译文或错误可读。句柄仅由 RMT 在创建进程时传入。
// 流式模式另用 4 定稿请求、5 预览请求、3 中间译文可读、6 翻译中。
struct SubtitleChannel {
    LONG state;
    wchar_t text[8192];
    LONG cancelPreview;
    DWORD readyAt;
    DWORD decodeMs;
};
static_assert(sizeof(SubtitleChannel) == 16400);
SubtitleChannel* g_channel = nullptr;
HANDLE g_parent = nullptr;
bool g_stream = false;
bool g_partial = false;
std::mutex g_pendingMutex;
struct CaptionRequest {
    uint64_t sentence{};
    std::wstring text;
    DWORD readyAt{}, decodeMs{};
};
uint64_t g_sentence = 1;
CaptionRequest g_preview;
std::deque<CaptionRequest> g_finals;
std::wstring g_nextSource, g_currentSource;
bool g_sourceDirty = false;

// 原文不经过翻译队列。同一句的预览和定稿共用编号。
void OnlineTranscript(const std::wstring& text, bool partial, DWORD decodeMs) {
    std::lock_guard lock(g_pendingMutex);
    if (!text.empty()) {
        g_nextSource = text;
        g_sourceDirty = true;
    }
    CaptionRequest request{g_sentence, text, GetTickCount(), decodeMs};
    if (!partial) {
        ++g_sentence;
        g_preview = {};
        if (text.empty()) return;
        // 只对尚未开始翻译的定稿限流，正在生成的行不受排队影响。
        if (g_finals.size() >= 3) g_finals.pop_front();
        g_finals.push_back(std::move(request));
    } else if (g_stream && text.size() >= 2) {
        g_preview = std::move(request);
    }
}

void TC_CALL ReceiveTranscript(const wchar_t* text, int32_t partial) {
    OnlineTranscript(text, partial != 0, 0);
}

struct SubtitleEntry {
    std::wstring source;
    std::wstring translated;
};

// 行号只在新句的首个有效译文到达时切换，原文更新和请求派发都不清屏。
struct TranslationRows {
    std::array<std::wstring, 2> text;
    uint64_t sentence{};
    size_t active = 1;

    bool Publish(uint64_t id, const wchar_t* value, bool complete) {
        if (!*value || id < sentence) return false;
        if (id != sentence) {
            active ^= 1;
            sentence = id;
        } else {
            // 追加的词立即显示；有改写时等本轮输出完整后一次替换。
            if (!complete && !std::wstring_view(value).starts_with(text[active])) return false;
            if (text[active] == value) return false;
        }
        text[active] = value;
        return true;
    }
};

TranslationRows g_rows;
CaptionRequest g_inflight;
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

        if (arg == L"--online" && i + 5 < argc) {
            g_config.onlineDll = argv[++i];
            for (auto& file : g_config.onlineFiles) file = WideToUtf8(argv[++i]);
            continue;
        }
        if (arg == L"--stream") { g_stream = true; continue; }
        if (arg == L"--rmt" && i + 2 < argc) {
            const auto mapping = reinterpret_cast<HANDLE>(std::wcstoull(argv[++i], nullptr, 10));
            g_parent = reinterpret_cast<HANDLE>(std::wcstoull(argv[++i], nullptr, 10));
            g_channel = static_cast<SubtitleChannel*>(MapViewOfFile(mapping, FILE_MAP_WRITE, 0, 0, sizeof(SubtitleChannel)));
            CloseHandle(mapping);
        } else if (arg == L"--engine" && hasNext()) {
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

void AppendSubtitle(SubtitleEntry entry) {
    g_history.push_back(std::move(entry));
    if (g_history.size() > MAX_HISTORY_ITEMS) g_history.erase(g_history.begin());
    if (g_scrollOffset) g_scrollOffset = std::min(g_scrollOffset + 1, g_history.size());
}

struct DisplayLines {
    const std::wstring& source;
    const std::wstring& top;
    const std::wstring& bottom;
    size_t active;
};

DisplayLines VisibleLines() {
    static const std::wstring empty;
    if (g_scrollOffset) {
        const auto index = g_history.size() - g_scrollOffset;
        const auto& item = g_history[index];
        return {item.source, index ? g_history[index-1].translated : empty, item.translated, 1};
    }
    return {g_currentSource, g_rows.text[0], g_rows.text[1], g_rows.active};
}

constexpr UINT lineFlags = DT_WORDBREAK | DT_LEFT | DT_NOPREFIX | DT_EDITCONTROL;
int sourceHeightPx = 0, translationHeightPx = 0;

// 固定三个区域，长句才扩展行高。普通增量更新不重排，也不擦除背景。
void RefreshLines(HWND hwnd, bool reset = false) {
    const auto lines = VisibleLines();
    RECT window{};
    GetWindowRect(hwnd, &window);
    HDC dc = GetDC(hwnd);
    if (!dc) return;
    auto measure = [&](HFONT font, const std::wstring& text) {
        auto old = SelectObject(dc, font);
        RECT bounds{0, 0, window.right - window.left - 28, 0};
        int h = DrawTextW(dc, text.empty() ? L"国" : text.c_str(), -1, &bounds, lineFlags | DT_CALCRECT);
        SelectObject(dc, old);
        return h;
    };
    const int original = measure(g_fontSource, lines.source);
    const int translated = std::max(measure(g_fontTranslated, lines.top), measure(g_fontTranslated, lines.bottom));
    if (reset || (original >= sourceHeightPx && translated >= translationHeightPx)) {
        KillTimer(hwnd, TIMER_FIT_ID);
    } else {
        // 长句离开后延时收回空白，不随每个词反复改变窗口大小。
        SetTimer(hwnd, TIMER_FIT_ID, 2200, nullptr);
    }
    sourceHeightPx = reset ? original : std::max(sourceHeightPx, original);
    translationHeightPx = reset ? translated : std::max(translationHeightPx, translated);
    ReleaseDC(hwnd, dc);
    const int height = std::max(130, sourceHeightPx + 2 * translationHeightPx + 36);
    if (height != window.bottom - window.top) {
        MONITORINFO info{sizeof(info)};
        GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &info);
        const int top = std::max<LONG>(info.rcWork.top, window.bottom - height);
        SetWindowPos(hwnd, nullptr, window.left, top, window.right - window.left, height,
                     SWP_NOZORDER | SWP_NOACTIVATE);
    }
    InvalidateRect(hwnd, nullptr, FALSE);
}

void PollTranslationResults(HWND hwnd) {
    if (!g_tcInitialized) return;
    if (g_channel && WaitForSingleObject(g_parent, 0) != WAIT_TIMEOUT) {
        DestroyWindow(hwnd);
        return;
    }
    bool updated = false;
    const LONG state = g_channel ? InterlockedCompareExchange(&g_channel->state, 0, 0) : 0;
    // 同一句的修订可取消过时预览，已经派发的定稿一定读到完成。
    if (g_partial && state != 0) {
        std::lock_guard lock(g_pendingMutex);
        if ((!g_finals.empty() && (g_finals.front().sentence != g_inflight.sentence ||
                                  g_finals.front().text != g_inflight.text))
            || (g_preview.sentence == g_inflight.sentence && g_preview.text != g_inflight.text))
            InterlockedExchange(&g_channel->cancelPreview, 1);
    }
    if (state == 3 || state == 2) {
        g_channel->text[8191] = L'\0';
        const bool final = state == 2 && !g_partial;
        if (!(g_partial && g_channel->cancelPreview)) {
            updated = g_rows.Publish(g_inflight.sentence, g_channel->text, state == 2);
            if (final) {
                AppendSubtitle({std::move(g_inflight.text), g_channel->text});
                updated = true;
            }
        }
        InterlockedExchange(&g_channel->state, state == 3 ? 6 : 0);
    }

    // Whisper 非流式和独立命令行入口。
    if (g_config.onlineDll.empty() && !g_stream) {
        TC_Result results[16]{};
        uint32_t count = 0;
        while (TC_PollResult(results, 16, &count) == TC_STATUS_OK && count) {
            for (uint32_t i = 0; i < count; ++i) {
                if (g_channel) {
                    if (results[i].source_text[0]) OnlineTranscript(results[i].source_text, false, 0);
                } else if (results[i].status == TC_STATUS_OK && results[i].translated_text[0]) {
                    g_currentSource = results[i].source_text;
                    g_rows.Publish(g_sentence++, results[i].translated_text, true);
                    AppendSubtitle({g_currentSource, results[i].translated_text});
                    updated = true;
                }
            }
            if (count < 16) break;
        }
    }

    if (g_channel) {
        std::lock_guard lock(g_pendingMutex);
        if (g_sourceDirty) {
            g_currentSource = std::move(g_nextSource);
            g_sourceDirty = false;
            updated = true;
        }
        if ((!g_finals.empty() || g_preview.sentence) &&
            InterlockedCompareExchange(&g_channel->state, 0, 0) == 0) {
            g_partial = g_finals.empty();
            if (g_partial) {
                g_inflight = std::exchange(g_preview, CaptionRequest{});
            } else {
                g_inflight = std::move(g_finals.front());
                g_finals.pop_front();
            }
            InterlockedExchange(&g_channel->cancelPreview, 0);
            g_channel->readyAt = g_inflight.readyAt;
            g_channel->decodeMs = g_inflight.decodeMs;
            wcsncpy_s(g_channel->text, g_inflight.text.c_str(), _TRUNCATE);
            InterlockedExchange(&g_channel->state, g_stream ? (g_partial ? 5 : 4) : 1);
        }
    }

    if (updated && !g_scrollOffset) RefreshLines(hwnd);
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

    const auto lines = VisibleLines();
    const int start = (height - sourceHeightPx - 2 * translationHeightPx - 16) / 2;
    RECT original{14, start, width - 14, start + sourceHeightPx};
    SelectObject(memDC, g_fontSource);
    SetTextColor(memDC, RGB(85, 99, 117));
    DrawTextW(memDC, lines.source.empty() ? L"即時字幕已啟動，等待語音輸入..." : lines.source.c_str(),
              -1, &original, lineFlags);

    RECT divider{14, original.bottom + 4, width - 14, original.bottom + 5};
    SetDCBrushColor(memDC, RGB(220, 225, 231));
    FillRect(memDC, &divider, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
    SelectObject(memDC, g_fontTranslated);
    for (size_t i = 0; i < 2; ++i) {
        const int top = original.bottom + 10 + static_cast<int>(i) * (translationHeightPx + 6);
        RECT row{14, top, width - 14, top + translationHeightPx};
        SetTextColor(memDC, lines.active == i ? RGB(22, 26, 33) : RGB(100, 110, 125));
        DrawTextW(memDC, (i ? lines.bottom : lines.top).c_str(), -1, &row, lineFlags);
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
            SetTimer(hwnd, TIMER_POLL_ID, 16, nullptr);
            return 0;
        }
        case WM_TC_NOTIFY:
        case WM_TIMER: {
            if (msg == WM_TC_NOTIFY || wParam == TIMER_POLL_ID) {
                PollTranslationResults(hwnd);
            } else if (wParam == TIMER_FIT_ID) {
                RefreshLines(hwnd, true);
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
                RefreshLines(hwnd, true);
            } else if (!g_history.empty()) {
                if (delta > 0 && g_scrollOffset < g_history.size()) {
                    ++g_scrollOffset;
                } else if (delta < 0 && g_scrollOffset > 0) {
                    --g_scrollOffset;
                }
                RefreshLines(hwnd);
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
            KillTimer(hwnd, TIMER_FIT_ID);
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
    if (g_parent && !g_channel) return 4;
    g_stream = g_stream && g_channel;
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

    OnlineAsr online;
    int32_t initRc = TC_Initialize(&tcCfg);
    if (initRc == TC_STATUS_OK || initRc == TC_STATUS_ALREADY_INITIALIZED) {
        g_tcInitialized = true;

        // 仅保留独立命令行工具的显式配置。RMT 下只读原文，不向字幕进程传入密钥。
        if (!g_channel) {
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
        }
        TC_RegisterNotifier(hwnd, WM_TC_NOTIFY);
        if (!g_config.onlineDll.empty()) {
            if (!g_channel || !online.Load(g_config.onlineDll, g_config.onlineFiles)
                || !online.Start(g_config.audioSource, OnlineTranscript)) {
                DestroyWindow(hwnd);
                return 3;
            }
        } else {
            const auto rc = g_stream
                ? TC_StartStreamingCapture(g_config.audioSource, g_config.asrModelPath.c_str(), ReceiveTranscript)
                : TC_StartAudioCapture(g_config.audioSource, g_config.asrModelPath.c_str());
            if (rc != TC_STATUS_OK) {
                DestroyWindow(hwnd);
                return rc == TC_STATUS_INVALID_ARG ? 2 : 3;
            }
        }
    } else {
        DestroyWindow(hwnd);
        return 1;
    }
    RefreshLines(hwnd, true);
    ShowWindow(hwnd, nCmdShow);
    UpdateWindow(hwnd);

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    if (g_channel) UnmapViewOfFile(g_channel);
    if (g_parent) CloseHandle(g_parent);
    return static_cast<int>(msg.wParam);
}
