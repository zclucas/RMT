#include "engine/OpenAICompatEngine.h"

#include <Windows.h>
#include <winhttp.h>

#include <algorithm>
#include <array>
#include <cstdio>
#include <string>
#include <vector>

namespace tc {
namespace {

struct WinHttpHandle {
    HINTERNET handle = nullptr;
    WinHttpHandle() = default;
    explicit WinHttpHandle(HINTERNET h) : handle(h) {}
    ~WinHttpHandle() {
        if (handle) {
            WinHttpCloseHandle(handle);
        }
    }
    WinHttpHandle(const WinHttpHandle&) = delete;
    WinHttpHandle& operator=(const WinHttpHandle&) = delete;
    explicit operator bool() const { return handle != nullptr; }
};

std::string WideToUtf8(const std::wstring& wide) {
    if (wide.empty()) {
        return {};
    }
    int len = WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr);
    if (len <= 0) {
        return {};
    }
    std::string utf8(static_cast<size_t>(len), '\0');
    WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), utf8.data(), len, nullptr, nullptr);
    return utf8;
}

std::wstring Utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) {
        return {};
    }
    int len = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
    if (len <= 0) {
        return {};
    }
    std::wstring wide(static_cast<size_t>(len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), wide.data(), len);
    return wide;
}

std::string JsonEscape(const std::string& input) {
    std::string out;
    out.reserve(input.size() + 16);
    for (unsigned char c : input) {
        switch (c) {
            case '"':  out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c < 0x20) {
                    char buf[7];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned int>(c));
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
                break;
        }
    }
    return out;
}

void AppendUtf8CodePoint(std::string& out, uint32_t cp) {
    if (cp <= 0x7F) {
        out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
        out.push_back(static_cast<char>(0xC0 | (cp >> 6)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
        out.push_back(static_cast<char>(0xE0 | (cp >> 12)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0x10FFFF) {
        out.push_back(static_cast<char>(0xF0 | (cp >> 18)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

bool ParseHex4(const std::string& s, size_t pos, uint32_t& out_val) {
    if (pos + 4 > s.size()) {
        return false;
    }
    uint32_t val = 0;
    for (size_t i = 0; i < 4; ++i) {
        char c = s[pos + i];
        val <<= 4;
        if (c >= '0' && c <= '9') {
            val |= static_cast<uint32_t>(c - '0');
        } else if (c >= 'a' && c <= 'f') {
            val |= static_cast<uint32_t>(c - 'a' + 10);
        } else if (c >= 'A' && c <= 'F') {
            val |= static_cast<uint32_t>(c - 'A' + 10);
        } else {
            return false;
        }
    }
    out_val = val;
    return true;
}

bool ExtractFirstMessageContent(const std::string& json, std::string& out_content) {
    size_t choices_pos = json.find("\"choices\"");
    if (choices_pos == std::string::npos) {
        return false;
    }
    size_t content_key_pos = json.find("\"content\"", choices_pos);
    if (content_key_pos == std::string::npos) {
        return false;
    }
    size_t colon_pos = json.find(':', content_key_pos + 9);
    if (colon_pos == std::string::npos) {
        return false;
    }
    size_t quote_start = json.find('"', colon_pos + 1);
    if (quote_start == std::string::npos) {
        return false;
    }

    std::string result;
    size_t i = quote_start + 1;
    while (i < json.size()) {
        char c = json[i];
        if (c == '"') {
            out_content = std::move(result);
            return true;
        }
        if (c == '\\') {
            if (i + 1 >= json.size()) {
                return false;
            }
            char esc = json[i + 1];
            switch (esc) {
                case '"':  result.push_back('"'); i += 2; break;
                case '\\': result.push_back('\\'); i += 2; break;
                case '/':  result.push_back('/'); i += 2; break;
                case 'b':  result.push_back('\b'); i += 2; break;
                case 'f':  result.push_back('\f'); i += 2; break;
                case 'n':  result.push_back('\n'); i += 2; break;
                case 'r':  result.push_back('\r'); i += 2; break;
                case 't':  result.push_back('\t'); i += 2; break;
                case 'u': {
                    uint32_t cp = 0;
                    if (!ParseHex4(json, i + 2, cp)) {
                        return false;
                    }
                    i += 6;
                    if (cp >= 0xD800 && cp <= 0xDBFF && i + 6 <= json.size() && json[i] == '\\' && json[i + 1] == 'u') {
                        uint32_t low = 0;
                        if (ParseHex4(json, i + 2, low) && low >= 0xDC00 && low <= 0xDFFF) {
                            cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                            i += 6;
                        }
                    }
                    AppendUtf8CodePoint(result, cp);
                    break;
                }
                default:
                    result.push_back(esc);
                    i += 2;
                    break;
            }
        } else {
            result.push_back(c);
            ++i;
        }
    }
    return false;
}

std::string BuildSystemPrompt(
    const std::wstring& source_lang,
    const std::wstring& target_lang,
    const std::vector<std::wstring>& context_window) {
    std::string target = target_lang.empty() ? "Traditional Chinese (繁體中文)" : WideToUtf8(target_lang);
    std::string prompt = "You are a strict translator. Translate the user's input";
    if (!source_lang.empty()) {
        prompt += " from " + WideToUtf8(source_lang);
    }
    prompt += " into " + target + ". Output ONLY the translation in " + target +
              ". NEVER repeat the original text. Do not add any notes or explanations.";

    if (!context_window.empty()) {
        prompt += "\nRecent context:\n";
        for (const auto& ctx : context_window) {
            prompt += "- " + WideToUtf8(ctx) + "\n";
        }
    }
    return prompt;
}

} // namespace

struct OpenAICompatEngine::Transport {
    HINTERNET session = nullptr;
    HINTERNET connect = nullptr;
    std::wstring host;
    std::wstring path;
    INTERNET_PORT port = INTERNET_DEFAULT_HTTP_PORT;
    DWORD request_flags = 0;
    bool url_valid = false;

    explicit Transport(const OpenAICompatConfig& config) {
        URL_COMPONENTS url{};
        url.dwStructSize = sizeof(url);
        url.dwSchemeLength = static_cast<DWORD>(-1);
        url.dwHostNameLength = static_cast<DWORD>(-1);
        url.dwUrlPathLength = static_cast<DWORD>(-1);
        url.dwExtraInfoLength = static_cast<DWORD>(-1);

        if (!WinHttpCrackUrl(config.endpoint.c_str(), static_cast<DWORD>(config.endpoint.size()), 0, &url) ||
            url.dwHostNameLength == 0) {
            return;
        }

        url_valid = true;
        host.assign(url.lpszHostName, url.dwHostNameLength);
        if (url.dwUrlPathLength > 0) {
            path.assign(url.lpszUrlPath, url.dwUrlPathLength);
        } else {
            path = L"/v1/chat/completions";
        }
        if (url.dwExtraInfoLength > 0) {
            path.append(url.lpszExtraInfo, url.dwExtraInfoLength);
        }
        port = url.nPort;
        request_flags = (url.nScheme == INTERNET_SCHEME_HTTPS) ? WINHTTP_FLAG_SECURE : 0;

        session = WinHttpOpen(
            L"TranslationCore/1.1",
            WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
            WINHTTP_NO_PROXY_NAME,
            WINHTTP_NO_PROXY_BYPASS,
            0);
        if (!session) {
            return;
        }

        const int timeout = static_cast<int>(config.timeout_ms);
        WinHttpSetTimeouts(session, timeout, timeout, timeout, timeout);
        connect = WinHttpConnect(session, host.c_str(), port, 0);
    }

    ~Transport() {
        if (connect) {
            WinHttpCloseHandle(connect);
        }
        if (session) {
            WinHttpCloseHandle(session);
        }
    }

    explicit operator bool() const noexcept {
        return url_valid && session != nullptr && connect != nullptr;
    }
};

OpenAICompatEngine::OpenAICompatEngine(OpenAICompatConfig config)
    : config_(std::move(config)) {
    if (config_.timeout_ms == 0) {
        config_.timeout_ms = 30000;
    }
    if (config_.model.empty()) {
        config_.model = L"gpt-4o-mini";
    }
    transport_ = std::make_unique<Transport>(config_);
}

OpenAICompatEngine::~OpenAICompatEngine() = default;

TC_Status OpenAICompatEngine::Translate(
    const std::wstring& source_text,
    const std::wstring& source_lang,
    const std::wstring& target_lang,
    const std::vector<std::wstring>& context_window,
    std::stop_token stop_token,
    std::wstring& out_translated_text) {
    if (stop_token.stop_requested()) {
        return TC_STATUS_CANCELLED;
    }
    if (config_.endpoint.empty()) {
        return TC_STATUS_INVALID_ARG;
    }

    // One session + connection is kept for the lifetime of this engine. WinHTTP
    // can then reuse keep-alive/TLS connections across subtitle requests.
    if (!transport_ || !transport_->url_valid) {
        return TC_STATUS_INVALID_ARG;
    }
    if (!*transport_) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    if (stop_token.stop_requested()) {
        return TC_STATUS_CANCELLED;
    }

    WinHttpHandle request(WinHttpOpenRequest(
        transport_->connect,
        L"POST",
        transport_->path.c_str(),
        nullptr,
        WINHTTP_NO_REFERER,
        WINHTTP_DEFAULT_ACCEPT_TYPES,
        transport_->request_flags));
    if (!request) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    std::wstring headers = L"Content-Type: application/json\r\n";
    if (!config_.api_key.empty()) {
        headers += L"Authorization: Bearer " + config_.api_key + L"\r\n";
    }

    const std::string system_prompt = BuildSystemPrompt(source_lang, target_lang, context_window);
    const std::string user_text = WideToUtf8(source_text);
    const std::string model_utf8 = WideToUtf8(config_.model);

    std::string body;
    body.reserve(system_prompt.size() + user_text.size() + model_utf8.size() + 160);
    body = "{";
    body += "\"model\":\"" + JsonEscape(model_utf8) + "\",";
    body += "\"temperature\":0.1,";
    body += "\"messages\":[";
    body += "{\"role\":\"system\",\"content\":\"" + JsonEscape(system_prompt) + "\"},";
    body += "{\"role\":\"user\",\"content\":\"" + JsonEscape(user_text) + "\"}";
    body += "]}";

    if (stop_token.stop_requested()) {
        return TC_STATUS_CANCELLED;
    }

    if (!WinHttpSendRequest(
            request.handle,
            headers.c_str(),
            static_cast<DWORD>(headers.size()),
            body.data(),
            static_cast<DWORD>(body.size()),
            static_cast<DWORD>(body.size()),
            0)) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    if (!WinHttpReceiveResponse(request.handle, nullptr)) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    DWORD status_code = 0;
    DWORD status_code_size = sizeof(status_code);
    if (!WinHttpQueryHeaders(
            request.handle,
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX,
            &status_code,
            &status_code_size,
            WINHTTP_NO_HEADER_INDEX)) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    std::string response_body;
    response_body.reserve(8 * 1024);
    for (;;) {
        if (stop_token.stop_requested()) {
            return TC_STATUS_CANCELLED;
        }
        DWORD available = 0;
        if (!WinHttpQueryDataAvailable(request.handle, &available)) {
            return TC_STATUS_INTERNAL_ERROR;
        }
        if (available == 0) {
            break;
        }
        const DWORD read_capacity = std::min<DWORD>(available, 16 * 1024);
        const size_t old_size = response_body.size();
        response_body.resize(old_size + read_capacity);
        DWORD read_bytes = 0;
        if (!WinHttpReadData(request.handle, response_body.data() + old_size, read_capacity, &read_bytes)) {
            response_body.resize(old_size);
            return TC_STATUS_INTERNAL_ERROR;
        }
        response_body.resize(old_size + read_bytes);
    }

    if (status_code < 200 || status_code >= 300) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    std::string content_utf8;
    if (!ExtractFirstMessageContent(response_body, content_utf8)) {
        return TC_STATUS_INTERNAL_ERROR;
    }

    out_translated_text = Utf8ToWide(content_utf8);
    return TC_STATUS_OK;
}

} // namespace tc
