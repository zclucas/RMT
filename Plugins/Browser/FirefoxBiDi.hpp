#pragma once

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <winhttp.h>
#include <string>
#include <vector>
#include <mutex>
#include <atomic>
#include <sstream>
#include <iomanip>
#include <algorithm>
#include <cctype>
#include <chrono>
#include <thread>
#include <fstream>

namespace bidi {

inline bool IsFirefoxPathOrType(const char* browserType, const char* browserPath) {
    auto lower = [](const char* s) {
        std::string out = s ? s : "";
        std::transform(out.begin(), out.end(), out.begin(),
            [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        return out;
    };
    const std::string t = lower(browserType);
    const std::string p = lower(browserPath);
    return t.find("firefox") != std::string::npos || p.find("firefox.exe") != std::string::npos;
}

inline std::wstring Utf8ToWide(const std::string& s) {
    if (s.empty()) return L"";
    int n = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return L"";
    std::wstring out(n, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), &out[0], n);
    return out;
}

inline std::string WideToUtf8(const std::wstring& s) {
    if (s.empty()) return "";
    int n = WideCharToMultiByte(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), nullptr, 0, nullptr, nullptr);
    if (n <= 0) return "";
    std::string out(n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, s.c_str(), static_cast<int>(s.size()), &out[0], n, nullptr, nullptr);
    return out;
}

inline std::string JsonEscape(const std::string& s) {
    std::ostringstream o;
    for (unsigned char c : s) {
        switch (c) {
            case '"':  o << "\\\""; break;
            case '\\': o << "\\\\"; break;
            case '\b': o << "\\b";  break;
            case '\f': o << "\\f";  break;
            case '\n': o << "\\n";  break;
            case '\r': o << "\\r";  break;
            case '\t': o << "\\t";  break;
            default:
                if (c < 0x20) {
                    o << "\\u" << std::hex << std::setw(4) << std::setfill('0') << static_cast<int>(c) << std::dec;
                } else {
                    o << static_cast<char>(c);
                }
                break;
        }
    }
    return o.str();
}

inline bool ParseHex4(const std::string& s, size_t pos, unsigned int& out) {
    if (pos + 4 > s.size()) return false;
    unsigned int val = 0;
    for (size_t i = 0; i < 4; ++i) {
        char c = s[pos + i];
        val <<= 4;
        if (c >= '0' && c <= '9') val |= static_cast<unsigned int>(c - '0');
        else if (c >= 'a' && c <= 'f') val |= static_cast<unsigned int>(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F') val |= static_cast<unsigned int>(c - 'A' + 10);
        else return false;
    }
    out = val;
    return true;
}

inline void AppendUtf8(std::string& out, unsigned int cp) {
    if (cp <= 0x7F) {
        out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
        out.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
        out.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0x10FFFF) {
        out.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

// Extract a JSON string value by key from a raw JSON object/string (minimal helper).
inline bool ExtractJsonString(const std::string& json, const std::string& key, std::string& out, size_t startPos = 0) {
    const std::string token = "\"" + key + "\"";
    size_t pos = json.find(token, startPos);
    if (pos == std::string::npos) return false;
    pos = json.find(':', pos + token.size());
    if (pos == std::string::npos) return false;
    ++pos;
    while (pos < json.size() && std::isspace(static_cast<unsigned char>(json[pos]))) ++pos;
    if (pos >= json.size() || json[pos] != '"') return false;
    ++pos;
    std::string val;
    while (pos < json.size()) {
        char c = json[pos++];
        if (c == '\\' && pos < json.size()) {
            char next = json[pos++];
            switch (next) {
                case '"':  val.push_back('"');  break;
                case '\\': val.push_back('\\'); break;
                case '/':  val.push_back('/');  break;
                case 'b':  val.push_back('\b'); break;
                case 'f':  val.push_back('\f'); break;
                case 'n':  val.push_back('\n'); break;
                case 'r':  val.push_back('\r'); break;
                case 't':  val.push_back('\t'); break;
                case 'u': {
                    unsigned int cp = 0;
                    if (ParseHex4(json, pos, cp)) {
                        pos += 4;
                        if (cp >= 0xD800 && cp <= 0xDBFF && pos + 6 <= json.size()
                            && json[pos] == '\\' && json[pos + 1] == 'u') {
                            unsigned int low = 0;
                            if (ParseHex4(json, pos + 2, low) && low >= 0xDC00 && low <= 0xDFFF) {
                                cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                                pos += 6;
                            }
                        }
                        AppendUtf8(val, cp);
                    } else {
                        val.push_back('u');
                    }
                    break;
                }
                default:   val.push_back(next); break;
            }
        } else if (c == '"') {
            out = std::move(val);
            return true;
        } else {
            val.push_back(c);
        }
    }
    return false;
}

inline bool MatchesCommandId(const std::string& msg, int id) {
    const std::string idStr = std::to_string(id);
    size_t pos = 0;
    while ((pos = msg.find("\"id\"", pos)) != std::string::npos) {
        size_t p = pos + 4;
        while (p < msg.size() && std::isspace(static_cast<unsigned char>(msg[p]))) ++p;
        if (p >= msg.size() || msg[p] != ':') { pos += 4; continue; }
        ++p;
        while (p < msg.size() && std::isspace(static_cast<unsigned char>(msg[p]))) ++p;
        if (p + idStr.size() <= msg.size() && msg.compare(p, idStr.size(), idStr) == 0) {
            size_t after = p + idStr.size();
            if (after >= msg.size() || !std::isdigit(static_cast<unsigned char>(msg[after]))) {
                return true;
            }
        }
        pos = p;
    }
    return false;
}

inline bool ExtractJsonRawValue(const std::string& json, const std::string& key, std::string& out, size_t startPos = 0) {
    const std::string token = "\"" + key + "\"";
    size_t pos = json.find(token, startPos);
    if (pos == std::string::npos) return false;
    pos = json.find(':', pos + token.size());
    if (pos == std::string::npos) return false;
    ++pos;
    while (pos < json.size() && std::isspace(static_cast<unsigned char>(json[pos]))) ++pos;
    if (pos >= json.size()) return false;
    if (json[pos] == '"') {
        return ExtractJsonString(json, key, out, startPos);
    }
    size_t end = pos;
    while (end < json.size() && json[end] != ',' && json[end] != '}' && json[end] != ']'
           && !std::isspace(static_cast<unsigned char>(json[end]))) {
        ++end;
    }
    if (end == pos) return false;
    out = json.substr(pos, end - pos);
    return true;
}

inline std::vector<unsigned char> Base64Decode(const std::string& in) {
    static const int T[256] = {
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
        -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,
        52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-1,-1,-1,
        -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,
        15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
        -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,
        41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1
    };
    std::vector<unsigned char> out;
    int val = 0, valb = -8;
    for (unsigned char c : in) {
        if (T[c] == -1) continue;
        val = (val << 6) + T[c];
        valb += 6;
        if (valb >= 0) {
            out.push_back(static_cast<unsigned char>((val >> valb) & 0xFF));
            valb -= 8;
        }
    }
    return out;
}

struct TabInfo {
    std::string context;
    std::string url;
    std::string title;
};

class Session {
public:
    ~Session() { Disconnect(); }

    bool IsConnected() const { return ws_ != nullptr; }
    int Port() const { return port_; }
    const std::string& ActiveContext() const { return activeContext_; }
    const std::string& LastError() const { return lastError_; }

    // --- Phase 1: Launch, Connect, Session, Tabs, Navigation ---
    bool Launch(const std::string& exePath, int headless, const std::string& userDataDir, int port, bool incognito = false) {
        Disconnect();
        if (exePath.empty()) {
            lastError_ = "Firefox executable path is empty";
            return false;
        }
        port_ = port > 0 ? port : 9222;
        std::wstring cmd = L"\"" + Utf8ToWide(exePath) + L"\" --remote-debugging-port=" + std::to_wstring(port_);
        if (headless) cmd += L" -headless";
        if (incognito) cmd += L" -private-window";
        if (!userDataDir.empty()) {
            cmd += L" -profile \"" + Utf8ToWide(userDataDir) + L"\"";
        }
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION pi{};
        std::vector<wchar_t> cmdBuf(cmd.begin(), cmd.end());
        cmdBuf.push_back(L'\0');
        if (!CreateProcessW(nullptr, cmdBuf.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
            lastError_ = "CreateProcessW failed for Firefox";
            return false;
        }
        proc_ = pi.hProcess;
        CloseHandle(pi.hThread);

        for (int i = 0; i < 40; ++i) {
            if (Connect("127.0.0.1", port_, "/session"))
                return true;
            std::this_thread::sleep_for(std::chrono::milliseconds(250));
        }
        return false;
    }

    bool Connect(const std::string& host, int port, const std::string& path = "/session") {
        Disconnect();
        hSession_ = WinHttpOpen(L"RMT_Browser_BiDi/1.0", WINHTTP_ACCESS_TYPE_NO_PROXY, nullptr, nullptr, 0);
        if (!hSession_) { lastError_ = "WinHttpOpen failed"; return false; }
        hConnect_ = WinHttpConnect(hSession_, Utf8ToWide(host).c_str(), static_cast<INTERNET_PORT>(port), 0);
        if (!hConnect_) { lastError_ = "WinHttpConnect failed"; Disconnect(); return false; }
        HINTERNET hReq = WinHttpOpenRequest(hConnect_, L"GET", Utf8ToWide(path).c_str(), nullptr, nullptr, nullptr, 0);
        if (!hReq) { lastError_ = "WinHttpOpenRequest failed"; Disconnect(); return false; }
        if (!WinHttpSetOption(hReq, WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET, nullptr, 0)) {
            WinHttpCloseHandle(hReq); Disconnect(); lastError_ = "WebSocket upgrade option failed"; return false;
        }
        if (!WinHttpSendRequest(hReq, WINHTTP_NO_ADDITIONAL_HEADERS, 0, nullptr, 0, 0, 0) ||
            !WinHttpReceiveResponse(hReq, nullptr)) {
            WinHttpCloseHandle(hReq); Disconnect(); lastError_ = "WebSocket handshake failed"; return false;
        }
        ws_ = WinHttpWebSocketCompleteUpgrade(hReq, 0);
        WinHttpCloseHandle(hReq);
        if (!ws_) { Disconnect(); lastError_ = "WinHttpWebSocketCompleteUpgrade failed"; return false; }
        port_ = port;

        std::string resp;
        if (!SendCommand("session.new", "{\"capabilities\":{}}", resp)) {
            Disconnect();
            return false;
        }
        std::vector<TabInfo> tabs;
        if (GetTabsList(tabs) && !tabs.empty()) {
            activeContext_ = tabs[0].context;
        }
        return true;
    }

    void Disconnect() {
        if (ws_) { WinHttpWebSocketClose(ws_, WINHTTP_WEB_SOCKET_SUCCESS_CLOSE_STATUS, nullptr, 0); WinHttpCloseHandle(ws_); ws_ = nullptr; }
        if (hConnect_) { WinHttpCloseHandle(hConnect_); hConnect_ = nullptr; }
        if (hSession_) { WinHttpCloseHandle(hSession_); hSession_ = nullptr; }
        if (proc_) { CloseHandle(proc_); proc_ = nullptr; }
        activeContext_.clear();
    }

    bool CloseBrowser() {
        std::string resp;
        SendCommand("browser.close", "{}", resp);
        Disconnect();
        return true;
    }

    bool SendCommand(const std::string& method, const std::string& paramsJson, std::string& outResponse) {
        std::lock_guard<std::mutex> lock(ioMutex_);
        if (!ws_) { lastError_ = "Not connected to Firefox BiDi"; return false; }
        const int id = ++nextId_;
        std::string payload = "{\"id\":" + std::to_string(id) + ",\"method\":\"" + JsonEscape(method) + "\",\"params\":" + paramsJson + "}";
        DWORD err = WinHttpWebSocketSend(ws_, WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE,
            const_cast<char*>(payload.data()), static_cast<DWORD>(payload.size()));
        if (err != NO_ERROR) { lastError_ = "WebSocket send failed"; return false; }

        for (int tries = 0; tries < 200; ++tries) {
            std::string msg;
            if (!ReceiveMessage(msg)) {
                if (ws_) { WinHttpCloseHandle(ws_); ws_ = nullptr; }
                return false;
            }
            if (MatchesCommandId(msg, id)) {
                if (msg.find("\"type\":\"error\"") != std::string::npos) {
                    std::string errMsg;
                    ExtractJsonString(msg, "message", errMsg);
                    lastError_ = errMsg.empty() ? msg : errMsg;
                    outResponse = msg;
                    return false;
                }
                outResponse = std::move(msg);
                return true;
            }
        }
        lastError_ = "BiDi response timeout";
        return false;
    }

    bool GetTabsList(std::vector<TabInfo>& outTabs) {
        outTabs.clear();
        std::string resp;
        if (!SendCommand("browsingContext.getTree", "{}", resp)) return false;
        size_t pos = 0;
        while ((pos = resp.find("\"context\"", pos)) != std::string::npos) {
            TabInfo info;
            if (!ExtractJsonString(resp, "context", info.context, pos)) break;
            size_t nextPos = resp.find("\"context\"", pos + 9);
            size_t chunkEnd = nextPos == std::string::npos ? resp.size() : nextPos;
            std::string chunk = resp.substr(pos, chunkEnd - pos);
            ExtractJsonString(chunk, "url", info.url);
            // Note: browsingContext.getTree may omit title; keep empty fallback if absent.
            ExtractJsonString(chunk, "title", info.title);
            if (!info.context.empty()) outTabs.push_back(std::move(info));
            pos = chunkEnd;
        }
        return true;
    }

    std::string GetTabsJson() {
        std::vector<TabInfo> tabs;
        if (!GetTabsList(tabs)) return "[]";
        std::ostringstream o;
        o << "[";
        for (size_t i = 0; i < tabs.size(); ++i) {
            if (i) o << ",";
            o << "{\"index\":" << (i + 1)
              << ",\"targetId\":\"" << JsonEscape(tabs[i].context) << "\""
              << ",\"title\":\"" << JsonEscape(tabs[i].title) << "\""
              << ",\"url\":\"" << JsonEscape(tabs[i].url) << "\""
              << ",\"type\":\"page\"}";
        }
        o << "]";
        return o.str();
    }

    bool EnsureActiveContext() {
        if (!activeContext_.empty()) return true;
        std::vector<TabInfo> tabs;
        if (GetTabsList(tabs) && !tabs.empty()) {
            activeContext_ = tabs[0].context;
            return true;
        }
        lastError_ = "No active browsing context";
        return false;
    }

    bool SwitchTab(const std::string& targetRef) {
        std::vector<TabInfo> tabs;
        if (!GetTabsList(tabs) || tabs.empty()) return false;
        std::string chosen;
        bool isNum = !targetRef.empty() && std::all_of(targetRef.begin(), targetRef.end(),
            [](unsigned char c) { return std::isdigit(c); });
        if (isNum) {
            size_t idx = static_cast<size_t>(std::stoi(targetRef));
            if (idx >= 1 && idx <= tabs.size()) chosen = tabs[idx - 1].context;
        }
        if (chosen.empty()) {
            for (const auto& t : tabs) {
                if (t.context == targetRef || t.url.find(targetRef) != std::string::npos || t.title.find(targetRef) != std::string::npos) {
                    chosen = t.context; break;
                }
            }
        }
        if (chosen.empty()) { lastError_ = "Target tab not found"; return false; }
        activeContext_ = chosen;
        std::string resp;
        return SendCommand("browsingContext.activate", "{\"context\":\"" + JsonEscape(activeContext_) + "\"}", resp);
    }

    bool NewTab(const std::string& url, bool newWindow, std::string& outContextId) {
        std::string resp;
        std::string typeStr = newWindow ? "window" : "tab";
        if (!SendCommand("browsingContext.create", "{\"type\":\"" + typeStr + "\"}", resp)) return false;
        if (!ExtractJsonString(resp, "context", outContextId)) return false;
        activeContext_ = outContextId;
        if (!url.empty()) return Navigate(url);
        return true;
    }

    bool CloseTab(const std::string& contextId = "") {
        std::string ctx = contextId.empty() ? activeContext_ : contextId;
        if (ctx.empty()) return false;
        std::string resp;
        bool ok = SendCommand("browsingContext.close", "{\"context\":\"" + JsonEscape(ctx) + "\"}", resp);
        if (ctx == activeContext_) activeContext_.clear();
        return ok;
    }

    bool Navigate(const std::string& url) {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        return SendCommand("browsingContext.navigate",
            "{\"context\":\"" + JsonEscape(activeContext_) + "\",\"url\":\"" + JsonEscape(url) + "\",\"wait\":\"complete\"}", resp);
    }

    bool Reload(bool ignoreCache) {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        return SendCommand("browsingContext.reload",
            "{\"context\":\"" + JsonEscape(activeContext_) + "\",\"ignoreCache\":" + (ignoreCache ? "true" : "false") + "}", resp);
    }

    bool GoBack() {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        return SendCommand("browsingContext.traverseHistory",
            "{\"context\":\"" + JsonEscape(activeContext_) + "\",\"delta\":-1}", resp);
    }

    bool GoForward() {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        return SendCommand("browsingContext.traverseHistory",
            "{\"context\":\"" + JsonEscape(activeContext_) + "\",\"delta\":1}", resp);
    }

    // --- Phase 2: Script, Evaluate, Element Ops, Screenshot ---
    bool Evaluate(const std::string& expression, std::string& outValue) {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        std::string params = "{\"expression\":\"" + JsonEscape(expression)
            + "\",\"target\":{\"context\":\"" + JsonEscape(activeContext_)
            + "\"},\"awaitPromise\":true,\"resultOwnership\":\"none\"}";
        if (!SendCommand("script.evaluate", params, resp)) return false;
        if (resp.find("\"type\":\"exception\"") != std::string::npos) {
            std::string errText;
            size_t exPos = resp.find("\"exceptionDetails\"");
            if (exPos != std::string::npos) {
                ExtractJsonString(resp, "text", errText, exPos);
            }
            if (errText.empty()) {
                ExtractJsonString(resp, "text", errText);
            }
            lastError_ = errText.empty() ? resp : errText;
            outValue.clear();
            return false;
        }
        size_t resPos = resp.find("\"result\"");
        size_t searchPos = (resPos == std::string::npos) ? 0 : resPos;
        if (ExtractJsonString(resp, "value", outValue, searchPos)) {
            return true;
        }
        if (ExtractJsonRawValue(resp, "value", outValue, searchPos)) {
            return true;
        }
        std::string resType;
        if (ExtractJsonString(resp, "type", resType, searchPos)) {
            if (resType == "undefined" || resType == "null") {
                outValue = resType;
                return true;
            }
        }
        outValue.clear();
        return true;
    }

    bool GetUrl(std::string& outUrl) {
        return Evaluate("location.href", outUrl);
    }

    bool GetTitle(std::string& outTitle) {
        return Evaluate("document.title", outTitle);
    }

    bool CaptureScreenshot(const std::string& filePath) {
        if (!EnsureActiveContext()) return false;
        std::string resp;
        if (!SendCommand("browsingContext.captureScreenshot", "{\"context\":\"" + JsonEscape(activeContext_) + "\"}", resp)) return false;
        std::string b64;
        if (!ExtractJsonString(resp, "data", b64)) { lastError_ = "Screenshot data missing"; return false; }
        auto bytes = Base64Decode(b64);
        std::ofstream f(filePath, std::ios::binary);
        if (!f) { lastError_ = "Cannot open screenshot file for write"; return false; }
        f.write(reinterpret_cast<const char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()));
        return f.good();
    }

    // --- Phase 3: Input (Mouse / Keyboard / Wheel) & Storage / Cookies ---
    bool MouseMove(double x, double y) {
        if (!EnsureActiveContext()) return false;
        std::ostringstream p;
        p << "{\"context\":\"" << JsonEscape(activeContext_) << "\",\"actions\":[{\"type\":\"pointer\",\"id\":\"mouse\",\"parameters\":{\"pointerType\":\"mouse\"},\"actions\":["
          << "{\"type\":\"pointerMove\",\"duration\":0,\"x\":" << static_cast<int>(x) << ",\"y\":" << static_cast<int>(y) << "}"
          << "]}]}";
        std::string resp;
        return SendCommand("input.performActions", p.str(), resp);
    }

    bool MouseClick(double x, double y, const std::string& button = "left") {
        if (!EnsureActiveContext()) return false;
        int btn = (button == "right") ? 2 : (button == "middle") ? 1 : 0;
        std::ostringstream p;
        p << "{\"context\":\"" << JsonEscape(activeContext_) << "\",\"actions\":[{\"type\":\"pointer\",\"id\":\"mouse\",\"parameters\":{\"pointerType\":\"mouse\"},\"actions\":["
          << "{\"type\":\"pointerMove\",\"duration\":0,\"x\":" << static_cast<int>(x) << ",\"y\":" << static_cast<int>(y) << "},"
          << "{\"type\":\"pointerDown\",\"button\":" << btn << "},"
          << "{\"type\":\"pointerUp\",\"button\":" << btn << "}"
          << "]}]}";
        std::string resp;
        return SendCommand("input.performActions", p.str(), resp);
    }

    bool MouseWheel(double deltaX, double deltaY) {
        if (!EnsureActiveContext()) return false;
        std::ostringstream p;
        p << "{\"context\":\"" << JsonEscape(activeContext_) << "\",\"actions\":[{\"type\":\"wheel\",\"id\":\"wheel\",\"actions\":["
          << "{\"type\":\"scroll\",\"x\":0,\"y\":0,\"deltaX\":" << static_cast<int>(deltaX) << ",\"deltaY\":" << static_cast<int>(deltaY) << "}"
          << "]}]}";
        std::string resp;
        return SendCommand("input.performActions", p.str(), resp);
    }

    bool KeyPress(const std::string& key) {
        if (!EnsureActiveContext()) return false;
        std::ostringstream p;
        p << "{\"context\":\"" << JsonEscape(activeContext_) << "\",\"actions\":[{\"type\":\"key\",\"id\":\"kb\",\"actions\":["
          << "{\"type\":\"keyDown\",\"value\":\"" << JsonEscape(key) << "\"},"
          << "{\"type\":\"keyUp\",\"value\":\"" << JsonEscape(key) << "\"}"
          << "]}]}";
        std::string resp;
        return SendCommand("input.performActions", p.str(), resp);
    }

    bool GetCookies(std::string& outJson) {
        return SendCommand("storage.getCookies", "{}", outJson);
    }

    bool SetCookie(const std::string& name, const std::string& value, const std::string& domain, const std::string& path) {
        std::string resp;
        std::string p = "{\"cookie\":{\"name\":\"" + JsonEscape(name)
            + "\",\"value\":{\"type\":\"string\",\"value\":\"" + JsonEscape(value)
            + "\"},\"domain\":\"" + JsonEscape(domain)
            + "\",\"path\":\"" + JsonEscape(path.empty() ? "/" : path) + "\"}}";
        return SendCommand("storage.setCookie", p, resp);
    }

    bool ClearCookies() {
        std::string resp;
        return SendCommand("storage.deleteCookies", "{}", resp);
    }

private:
    bool ReceiveMessage(std::string& outMsg) {
        outMsg.clear();
        char buf[8192];
        for (;;) {
            DWORD bytesRead = 0;
            WINHTTP_WEB_SOCKET_BUFFER_TYPE bufType = WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE;
            DWORD err = WinHttpWebSocketReceive(ws_, buf, sizeof(buf), &bytesRead, &bufType);
            if (err != NO_ERROR) { lastError_ = "WebSocket receive failed"; return false; }
            if (bufType == WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE) { lastError_ = "WebSocket closed"; return false; }
            outMsg.append(buf, bytesRead);
            if (bufType == WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE || bufType == WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE)
                return true;
        }
    }

    HINTERNET hSession_ = nullptr;
    HINTERNET hConnect_ = nullptr;
    HINTERNET ws_ = nullptr;
    HANDLE proc_ = nullptr;
    int port_ = 0;
    std::string activeContext_;
    std::string lastError_;
    std::atomic<int> nextId_{0};
    std::mutex ioMutex_;
};

} // namespace bidi
