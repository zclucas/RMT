#include "RMT_Browser.h"
#include "FirefoxBiDi.hpp"

#include <cdp/CDP.hpp>
#include <string>
#include <memory>
#include <mutex>
#include <cstring>
#include <algorithm>
#include <chrono>
#include <charconv>
#include <thread>
#include <vector>
#include <sstream>

static std::mutex g_browserMutex;
static std::unique_ptr<cdp::quick::QuickBrowser> g_browser = nullptr;
static cdp::quick::QuickPage* g_activePage = nullptr;
static std::string g_lastError = "";
static int g_lastErrorCode = 0;
static std::string g_host = "127.0.0.1";
static int g_port = 9222;
static std::string g_browserEndpoint;
static std::string g_launchKey;
static std::string g_privateContextId;
static bool g_useFirefox = false;
static bidi::Session g_firefox;

static void SetLastError(const std::string& err, int code = -1) {
    g_lastError = err;
    g_lastErrorCode = code;
}

static void CopyToOut(const std::string& str, char* outResult, int maxLen) {
    if (!outResult || maxLen <= 0) return;
    size_t copyLen = (str.length() < (size_t)(maxLen - 1)) ? str.length() : (size_t)(maxLen - 1);
    memcpy(outResult, str.data(), copyLen);
    outResult[copyLen] = '\0';
}

BROWSER_API int Browser_GetLastError(char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    CopyToOut(g_lastError, outResult, maxLen);
    return 0;
}

BROWSER_API int Browser_GetLastErrorCode() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    return g_lastErrorCode;
}

// Convert selector & selectorType into a JavaScript expression that evaluates to an Element or null
static std::string BuildElementQueryJs(const std::string& selector, const std::string& selectorType) {
    std::string sType = selectorType;
    std::transform(sType.begin(), sType.end(), sType.begin(), ::tolower);

    std::string escapedSel = "";
    for (char c : selector) {
        if (c == '\\') escapedSel += "\\\\";
        else if (c == '\'') escapedSel += "\\'";
        else escapedSel += c;
    }

    if (sType == "xpath") {
        return "document.evaluate('" + escapedSel + "', document, null, XPathResult.FIRST_ORDERED_NODE_TYPE, null).singleNodeValue";
    } else {
        return "document.querySelector('" + escapedSel + "')";
    }
}

static bool AttachToFirstPage(bool allowCreate = false) {
    if (!g_browser) return false;
    const auto pages = g_browser->pages();
    for (const auto& target : g_browser->listPages()) {
        for (auto* page : pages) {
            if (page->targetId() == target.id && page->isConnected() && !page->isClosed()) {
                g_activePage = page;
                return true;
            }
        }
        auto attached = g_browser->connectToPage(target);
        if (attached.ok()) {
            g_activePage = attached.page;
            return true;
        }
    }
    if (!allowCreate) {
        g_activePage = nullptr;
        SetLastError("No available webpage; open the target URL in a controlled browser", -4);
        return false;
    }
    auto newP = g_browser->newPage("about:blank");
    if (newP.ok()) {
        g_activePage = newP.page;
        return true;
    }
    SetLastError("Failed to create/get active page", -4);
    return false;
}

// Reconnect only. Page operations must never launch a browser or create a blank tab.
static bool EnsureBrowserConnected() {
    if (g_browser && g_browser->isConnected() && !g_browser->version().empty()) return true;
    g_activePage = nullptr;
    g_browser = nullptr;
    g_launchKey.clear();
    g_privateContextId.clear();
    auto res = g_browserEndpoint.empty() ? cdp::quick::connect(g_host, g_port)
        : cdp::quick::connectWs(g_browserEndpoint);
    if (!res.ok()) {
        SetLastError("Browser connection unavailable; open the target URL in a controlled browser", -5);
        return false;
    }
    g_browser = std::move(res.browser);
    return true;
}

static bool EnsureActivePage() {
    if (!EnsureBrowserConnected()) return false;
    if (g_activePage && !g_activePage->isClosed() && g_activePage->isConnected()) return true;
    return AttachToFirstPage();
}

BROWSER_API int Browser_GetConnectionPort() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) return g_firefox.IsConnected() ? g_firefox.Port() : 0;
    return g_browser && g_browser->isConnected() && !g_browser->version().empty() ? g_port : 0;
}

BROWSER_API int Browser_Connect(const char* host, int port) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    try {
        const std::string requestedHost = (host && host[0] != '\0') ? host : "127.0.0.1";
        const int requestedPort = port > 0 ? port : 9222;
        if (g_useFirefox && g_firefox.IsConnected() && g_firefox.Port() == requestedPort) {
            SetLastError("", 0);
            return 0;
        }
        if (g_host == requestedHost && g_port == requestedPort && g_browser
            && g_browser->isConnected() && !g_browser->version().empty()) return 0;
        auto res = cdp::quick::connect(requestedHost, requestedPort);
        if (!res.ok()) {
            SetLastError("Connect failed: " + res.error, -5);
            return -5;
        }

        g_activePage = nullptr;
        g_browser = std::move(res.browser);
        g_host = requestedHost;
        g_port = requestedPort;
        g_browserEndpoint.clear();
        g_launchKey.clear();
        g_privateContextId.clear();
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_ConnectWebSocket(const char* endpoint, int port) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    try {
        if (!endpoint || !*endpoint || port < 1 || port > 65535) {
            SetLastError("Invalid browser endpoint", -6);
            return -6;
        }
        if (g_browserEndpoint == endpoint && g_browser && g_browser->isConnected()) return 0;
        auto result = cdp::quick::connectWs(endpoint);
        if (!result.ok()) {
            SetLastError("Browser connection was not approved", -5);
            return -5;
        }
        g_activePage = nullptr;
        g_browser = std::move(result.browser);
        g_browserEndpoint = endpoint;
        g_host = "127.0.0.1";
        g_port = port;
        g_launchKey.clear();
        g_privateContextId.clear();
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -5);
        return -5;
    }
}

static int LaunchBrowser(const char* browserType, const char* browserPath, int headless, const char* userDataDir, int port, bool noStartupWindow, bool& launched) {
    try {
        launched = false;
        const int requestedPort = port >= 0 ? port : 9222;
        const std::string key = std::string(browserType ? browserType : "") + "\n"
            + (browserPath ? browserPath : "") + "\n" + (userDataDir ? userDataDir : "")
            + "\n" + std::to_string(headless) + "\n" + std::to_string(requestedPort);
        if (g_browser && g_launchKey == key && g_browser->isConnected()
            && !g_browser->version().empty()) {
            SetLastError("", 0);
            return 0;
        }
        g_activePage = nullptr;
        g_browser = nullptr;
        g_firefox.Disconnect();
        g_useFirefox = bidi::IsFirefoxPathOrType(browserType, browserPath);
        g_launchKey.clear();
        g_port = requestedPort;
        g_host = "127.0.0.1";
        g_browserEndpoint.clear();
        g_privateContextId.clear();
        if (g_useFirefox) {
            std::string exe = (browserPath && browserPath[0] != '\0') ? browserPath : "";
            std::string profile = (userDataDir && userDataDir[0] != '\0') ? userDataDir : "";
            if (!g_firefox.Launch(exe, headless, profile, g_port, noStartupWindow)) {
                SetLastError("Launch Firefox BiDi failed: " + g_firefox.LastError(), -5);
                return -5;
            }
            g_launchKey = key;
            g_port = g_firefox.Port();
            launched = true;
            SetLastError("", 0);
            return 0;
        }
        cdp::ChromeLaunchOptions opts;
        // Browser windows outlive individual worker connections.
        opts.killOnDestruct = false;
        opts.cleanupTempProfile = false;
        opts.headless = (headless != 0);
        opts.debuggingPort = g_port;
        opts.host = "127.0.0.1";

        std::string bType = browserType ? browserType : "";
        std::transform(bType.begin(), bType.end(), bType.begin(), ::tolower);

        if (bType.find("edge") != std::string::npos || bType.find("msedge") != std::string::npos) {
            opts.preferredChannel = cdp::ChromeChannel::Edge;
        } else if (bType.find("chromium") != std::string::npos) {
            opts.preferredChannel = cdp::ChromeChannel::Chromium;
        } else if (bType.find("canary") != std::string::npos) {
            opts.preferredChannel = cdp::ChromeChannel::Canary;
        } else if (bType.find("beta") != std::string::npos) {
            opts.preferredChannel = cdp::ChromeChannel::Beta;
        } else if (browserPath && browserPath[0] != '\0') {
            opts.preferredChannel = cdp::ChromeChannel::Custom;
            opts.customChromePath = browserPath;
        } else {
            opts.preferredChannel = cdp::ChromeChannel::Stable;
        }

        if (browserPath && browserPath[0] != '\0') {
            opts.customChromePath = browserPath;
        }
        if (userDataDir && userDataDir[0] != '\0') {
            opts.userDataDir = userDataDir;
            opts.useTempProfile = false;
        }

        if (noStartupWindow && !headless) {
            opts.startUrl.clear();
            opts.additionalFlags.push_back("--no-startup-window");
        }

        auto res = cdp::quick::launch(opts);
        if (!res.ok()) {
            SetLastError("Launch browser failed: " + res.error, -5);
            return -5;
        }

        g_activePage = nullptr;
        g_browser = std::move(res.browser);
        g_launchKey = key;
        g_port = g_browser->debuggingPort();
        launched = true;
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Launch(const char* browserType, const char* browserPath, int headless, const char* userDataDir, int port) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    bool launched = false;
    const int result = LaunchBrowser(browserType, browserPath, headless, userDataDir, port, false, launched);
    if (result) return result;
    if (g_useFirefox) return g_firefox.EnsureActiveContext() ? 0 : -4;
    return AttachToFirstPage(true) ? 0 : -4;
}

static int OpenUrlInBrowser(const char* url, int incognito, int timeoutMs, bool launched) {
    try {
        if (!url || !*url) {
            SetLastError("URL cannot be empty", -6);
            return -6;
        }
        if (g_useFirefox) {
            std::string ctxId;
            if (incognito == 2 || (!launched && incognito == 0)) {
                if (!g_firefox.NewTab(url, incognito == 2, ctxId)) {
                    SetLastError(g_firefox.LastError(), -1);
                    return -1;
                }
            } else {
                if (!g_firefox.Navigate(url)) {
                    SetLastError(g_firefox.LastError(), -1);
                    return -1;
                }
            }
            SetLastError("", 0);
            return 0;
        }
        cdp::quick::QuickContext* context = nullptr;
        if (incognito == 1) {
            for (auto* candidate : g_browser->contexts()) {
                if (candidate && !g_privateContextId.empty() && candidate->id() == g_privateContextId) {
                    for (auto* page : candidate->pages()) {
                        if (!page->isClosed()) {
                            context = candidate;
                            break;
                        }
                    }
                    break;
                }
            }
            if (!context) {
                auto created = g_browser->newContext();
                if (!created.ok()) {
                    SetLastError(created.error, -1);
                    return -1;
                }
                context = created.context;
                g_privateContextId = context->id();
            }
        }
        cdp::quick::QuickPage* page = nullptr;
        if (incognito == 2 && !launched) {
            auto created = g_browser->browserClient().Target.createTarget("about:blank", 0, 0, "", false, true, false);
            if (created.hasError) {
                SetLastError(created.errorMessage, -4);
                return -4;
            }
            const auto id = created.result["targetId"].getString();
            for (const auto& target : g_browser->listPages()) {
                if (target.id != id) continue;
                auto attached = g_browser->connectToPage(target);
                if (attached.ok()) page = attached.page;
                break;
            }
            if (!page) {
                g_browser->browserClient().Target.closeTarget(id);
                SetLastError("Failed to attach new window", -4);
                return -4;
            }
        } else if (context || !launched) {
            auto created = context ? context->newPage("about:blank") : g_browser->newPage("about:blank");
            if (!created.ok()) {
                if (context) context->close();
                SetLastError(created.error, -4);
                return -4;
            }
            page = created.page;
        } else {
            if (!AttachToFirstPage(true)) return -4;
            page = g_activePage;
        }
        g_activePage = page;
        if (!page->navigate(url, timeoutMs > 0 ? timeoutMs : 30000)) {
            SetLastError(page->lastError().empty() ? "Navigation failed" : page->lastError(), -2);
            return -2;
        }
        page->bringToFront();
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Navigate(const char* url, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!url || !*url) { SetLastError("URL cannot be empty", -6); return -6; }
        if (!g_firefox.Navigate(url)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!url || url[0] == '\0') {
            SetLastError("URL cannot be empty", -6);
            return -6;
        }

        int to = (timeoutMs > 0) ? timeoutMs : 30000;
        if (!g_activePage->navigate(url, to)) {
            SetLastError(g_activePage->lastError().empty() ? "Navigation failed" : g_activePage->lastError(), -2);
            return -2;
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Reload(int ignoreCache) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.Reload(ignoreCache != 0)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!g_activePage->reload(ignoreCache != 0)) {
            SetLastError(g_activePage->lastError().empty() ? "Reload failed" : g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_ClearCacheAndReload() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.Reload(true)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        auto response = g_activePage->client().Network.clearBrowserCache();
        if (response.hasError) {
            SetLastError("Clear browser cache failed: " + response.errorMessage, -1);
            return -1;
        }
        if (!g_activePage->reload(true)) {
            SetLastError(g_activePage->lastError().empty() ? "Reload failed" : g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GoBack() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.GoBack()) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!g_activePage->back()) {
            SetLastError(g_activePage->lastError().empty() ? "GoBack failed" : g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GoForward() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.GoForward()) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!g_activePage->forward()) {
            SetLastError(g_activePage->lastError().empty() ? "GoForward failed" : g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_CloseTab() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.CloseTab()) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (g_activePage) {
            g_activePage->close();
            g_activePage = nullptr;
        }
        if (g_browser) {
            auto pages = g_browser->pages();
            if (!pages.empty()) {
                g_activePage = pages[0];
            }
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_CloseBrowser() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        g_firefox.CloseBrowser();
        g_useFirefox = false;
        SetLastError("", 0);
        return 0;
    }
    try {
        g_activePage = nullptr;
        if (g_browser) {
            if (!g_browser->close()) {
                SetLastError(g_browser->lastError(), -1);
                return -1;
            }
            g_browser = nullptr;
        }
        g_launchKey.clear();
        g_privateContextId.clear();
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_OpenUrl(const char* browserType, const char* browserPath, int headless, const char* userDataDir, int port, const char* url, int openMode, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (!url || !*url) { SetLastError("URL cannot be empty", -6); return -6; }
    bool launched = false;
    int result = LaunchBrowser(browserType, browserPath, headless, userDataDir, port, openMode == 1, launched);
    return result ? result : OpenUrlInBrowser(url, openMode, timeoutMs, launched);
}

BROWSER_API int Browser_OpenConnectedUrl(const char* url, int openMode, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (!EnsureBrowserConnected()) return -5;
    return OpenUrlInBrowser(url, openMode, timeoutMs, false);
}

// --- Tab Management ---

BROWSER_API int Browser_GetTabs(char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        CopyToOut(g_firefox.GetTabsJson(), outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureBrowserConnected()) return -5;

        auto targets = g_browser->listPages();
        cdp::JsonArray tabs;
        for (const auto& target : targets) {
            tabs.emplace_back(cdp::JsonObject{
                {"index", static_cast<int>(tabs.size() + 1)}, {"targetId", target.id},
                {"title", target.title}, {"url", target.url}, {"type", target.type}
            });
        }
        CopyToOut(cdp::JsonValue(tabs).serialize(), outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

static std::string LowerAscii(std::string value) {
    for (char& c : value) {
        if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    }
    return value;
}

// Both selection and close accept the same 1-based index, target ID or title/URL keyword.
static cdp::quick::QuickPage* FindTab(const std::string& ref) {
    const auto targets = g_browser->listPages();
    auto target = targets.end();
    size_t index = 0;
    const auto parsed = std::from_chars(ref.data(), ref.data() + ref.size(), index);
    if (parsed.ec == std::errc{} && parsed.ptr == ref.data() + ref.size()
        && index > 0 && index <= targets.size()) {
        target = targets.begin() + (index - 1);
    } else {
        target = std::find_if(targets.begin(), targets.end(), [&](const auto& tab) { return tab.id == ref; });
        if (target == targets.end()) {
            const auto keyword = LowerAscii(ref);
            target = std::find_if(targets.begin(), targets.end(), [&](const auto& tab) {
                return LowerAscii(tab.title).find(keyword) != std::string::npos
                    || LowerAscii(tab.url).find(keyword) != std::string::npos;
            });
        }
    }
    if (target == targets.end()) {
        SetLastError("Target tab not found: " + ref, -4);
        return nullptr;
    }
    for (auto* page : g_browser->pages()) {
        if (page->targetId() == target->id) return page;
    }
    auto connected = g_browser->connectToPage(*target);
    if (!connected.ok()) {
        SetLastError(connected.error, -4);
        return nullptr;
    }
    return connected.page;
}

BROWSER_API int Browser_SwitchTab(const char* targetRef) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!targetRef || !*targetRef) { SetLastError("targetRef cannot be empty", -6); return -6; }
        if (!g_firefox.SwitchTab(targetRef)) { SetLastError(g_firefox.LastError(), -4); return -4; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!targetRef || !*targetRef) {
            SetLastError("Target reference cannot be empty", -6);
            return -6;
        }
        if (!EnsureBrowserConnected()) return -5;
        auto* page = FindTab(targetRef);
        if (!page) return -4;
        page->bringToFront();
        g_activePage = page;
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetActiveTabId(char* outTargetId, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.EnsureActiveContext()) { SetLastError(g_firefox.LastError(), -4); return -4; }
        CopyToOut(g_firefox.ActiveContext(), outTargetId, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        CopyToOut(g_activePage->targetId(), outTargetId, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_NewTab(const char* url, char* outTargetId, int maxLen) {
    return Browser_NewTabInContext(url, "", outTargetId, maxLen);
}

BROWSER_API int Browser_CreateContext(char* outContextId, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        SetLastError("Browser contexts are not supported in Firefox BiDi mode", -1);
        return -1;
    }
    try {
        if (!EnsureBrowserConnected()) return -5;

        auto cRes = g_browser->newContext();
        if (!cRes.ok() || !cRes.context) {
            SetLastError("Failed to create browser context: " + cRes.error, -1);
            return -1;
        }

        CopyToOut(cRes.context->id(), outContextId, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_NewTabInContext(const char* url, const char* contextId, char* outTargetId, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string targetUrl = (url && url[0] != '\0') ? url : "about:blank";
        std::string newCtxId;
        if (!g_firefox.NewTab(targetUrl, false, newCtxId)) {
            SetLastError(g_firefox.LastError(), -1);
            return -1;
        }
        CopyToOut(newCtxId, outTargetId, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureBrowserConnected()) return -5;

        std::string targetUrl = (url && url[0] != '\0') ? url : "about:blank";
        std::string ctxId = (contextId && contextId[0] != '\0') ? contextId : "";

        cdp::quick::QuickContext* context = nullptr;
        if (!ctxId.empty()) {
            for (auto* candidate : g_browser->contexts()) {
                if (candidate && candidate->id() == ctxId) {
                    context = candidate;
                    break;
                }
            }
            if (!context) {
                SetLastError("Browser context not found: " + ctxId, -4);
                return -4;
            }
        }
        // Connect before navigating so a fast page cannot finish before we subscribe.
        auto created = context ? context->newPage("about:blank") : g_browser->newPage("about:blank");
        if (!created.ok()) {
            SetLastError("Failed to create new tab: " + created.error, -1);
            return -1;
        }
        if (targetUrl != "about:blank" && !created.page->navigate(targetUrl, 30000)) {
            SetLastError(created.page->lastError(), -2);
            created.page->close();
            return -2;
        }
        g_activePage = created.page;
        g_activePage->bringToFront();
        CopyToOut(g_activePage->targetId(), outTargetId, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_CloseContext(const char* contextId) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        SetLastError("Browser contexts are not supported in Firefox BiDi mode", -1);
        return -1;
    }
    try {
        if (!g_browser) return 0;
        if (!contextId || contextId[0] == '\0') return 0;

        std::string ctxId = contextId;
        for (auto* c : g_browser->contexts()) {
            if (c && c->id() == ctxId) {
                c->close();
                break;
            }
        }
        // If active page was in this context, reset activePage
        g_activePage = nullptr;
        AttachToFirstPage();
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_CloseTabByRef(const char* targetRef) {
    if (!targetRef || targetRef[0] == '\0') {
        return Browser_CloseTab();
    }
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::vector<bidi::TabInfo> tabs;
        if (!g_firefox.GetTabsList(tabs) || tabs.empty()) {
            SetLastError(g_firefox.LastError().empty() ? "No tabs available" : g_firefox.LastError(), -4);
            return -4;
        }
        std::string ref = targetRef;
        std::string chosen;
        bool isNum = !ref.empty() && std::all_of(ref.begin(), ref.end(),
            [](unsigned char c) { return std::isdigit(c); });
        if (isNum) {
            size_t idx = static_cast<size_t>(std::stoi(ref));
            if (idx >= 1 && idx <= tabs.size()) chosen = tabs[idx - 1].context;
        }
        if (chosen.empty()) {
            for (const auto& t : tabs) {
                if (t.context == ref || t.url.find(ref) != std::string::npos || t.title.find(ref) != std::string::npos) {
                    chosen = t.context;
                    break;
                }
            }
        }
        if (chosen.empty()) {
            SetLastError("Target tab not found: " + ref, -4);
            return -4;
        }
        if (!g_firefox.CloseTab(chosen)) {
            SetLastError(g_firefox.LastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureBrowserConnected()) return -5;
        auto* page = FindTab(targetRef);
        if (!page) return -4;
        if (!page->close()) {
            SetLastError(page->lastError(), -1);
            return -1;
        }
        if (g_activePage == page) {
            const auto remaining = g_browser->pages();
            g_activePage = remaining.empty() ? nullptr : remaining.front();
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// --- Wait Conditions ---

BROWSER_API int Browser_WaitElement(const char* selector, const char* selectorType, const char* condition, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string cond = condition ? condition : "appear";
        std::string q = BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css");
        auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs > 0 ? timeoutMs : 5000);
        for (;;) {
            std::string js = "(() => { const el = " + q + "; if ('" + bidi::JsonEscape(cond) + "' === 'disappear') return !el ? 'OK' : 'WAIT'; if ('" + bidi::JsonEscape(cond) + "' === 'visible') return (el && el.getBoundingClientRect().width > 0 && el.getBoundingClientRect().height > 0) ? 'OK' : 'WAIT'; return el ? 'OK' : 'WAIT'; })()";
            std::string val;
            if (g_firefox.Evaluate(js, val) && val == "OK") { SetLastError("", 0); return 0; }
            if (std::chrono::steady_clock::now() >= deadline) { SetLastError("Wait element timeout", -2); return -2; }
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string cond = condition ? condition : "appear";
        std::transform(cond.begin(), cond.end(), cond.begin(), ::tolower);
        std::string sType = selectorType ? selectorType : "css";

        int totalTimeout = (timeoutMs > 0) ? timeoutMs : 10000;
        int intervalMs = 100;
        auto start = std::chrono::steady_clock::now();

        std::string queryElem = BuildElementQueryJs(selector, sType);

        while (true) {
            std::string checkJs = "";
            if (cond == "appear") {
                checkJs = "(() => { return (" + queryElem + ") !== null; })()";
            } else if (cond == "disappear") {
                checkJs = "(() => { const el = " + queryElem + "; return el === null || el.offsetParent === null; })()";
            } else if (cond == "visible") {
                checkJs = "(() => { const el = " + queryElem + "; return el !== null && (el.offsetWidth > 0 || el.offsetHeight > 0 || el.getClientRects().length > 0); })()";
            } else {
                checkJs = "(() => { return (" + queryElem + ") !== null; })()";
            }

            std::string res = g_activePage->evalString(checkJs);
            if (res == "true") {
                SetLastError("", 0);
                return 0;
            }

            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - start).count();
            if (elapsed >= totalTimeout) {
                SetLastError("Timeout waiting for element condition: " + cond, -2);
                return -2;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(intervalMs));
        }
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_WaitText(const char* selector, const char* selectorType, const char* expectedText, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string q = BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css");
        std::string exp = bidi::JsonEscape(expectedText ? expectedText : "");
        auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs > 0 ? timeoutMs : 5000);
        for (;;) {
            std::string js = "(() => { const el = " + q + "; return (el && String(el.innerText ?? el.textContent ?? '').includes('" + exp + "')) ? 'OK' : 'WAIT'; })()";
            std::string val;
            if (g_firefox.Evaluate(js, val) && val == "OK") { SetLastError("", 0); return 0; }
            if (std::chrono::steady_clock::now() >= deadline) { SetLastError("Wait text timeout", -2); return -2; }
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!expectedText) {
            SetLastError("Expected text cannot be null", -6);
            return -6;
        }

        std::string expTxt = expectedText;
        std::string escapedText = "";
        for (char c : expTxt) {
            if (c == '\\') escapedText += "\\\\";
            else if (c == '\'') escapedText += "\\'";
            else escapedText += c;
        }

        std::string sel = selector ? selector : "";
        std::string sType = selectorType ? selectorType : "css";
        int totalTimeout = (timeoutMs > 0) ? timeoutMs : 10000;
        int intervalMs = 100;
        auto start = std::chrono::steady_clock::now();

        std::string checkJs;
        if (sel.empty()) {
            checkJs = "(() => { return document.body ? document.body.innerText.includes('" + escapedText + "') : false; })()";
        } else {
            std::string queryElem = BuildElementQueryJs(sel, sType);
            checkJs = "(() => { const el = " + queryElem + "; return el ? (el.innerText || el.textContent || '').includes('" + escapedText + "') : false; })()";
        }

        while (true) {
            std::string res = g_activePage->evalString(checkJs);
            if (res == "true") {
                SetLastError("", 0);
                return 0;
            }

            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - start).count();
            if (elapsed >= totalTimeout) {
                SetLastError("Timeout waiting for text: " + expTxt, -2);
                return -2;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(intervalMs));
        }
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_WaitPageLoad(const char* loadState, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string st = loadState ? loadState : "load";
        auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs > 0 ? timeoutMs : 5000);
        for (;;) {
            std::string js = "(() => { const s = document.readyState; if ('" + bidi::JsonEscape(st) + "' === 'domcontentloaded') return (s === 'interactive' || s === 'complete') ? 'OK' : 'WAIT'; return s === 'complete' ? 'OK' : 'WAIT'; })()";
            std::string val;
            if (g_firefox.Evaluate(js, val) && val == "OK") { SetLastError("", 0); return 0; }
            if (std::chrono::steady_clock::now() >= deadline) { SetLastError("Wait page load timeout", -2); return -2; }
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    }
    try {
        if (!EnsureActivePage()) return -1;
        int totalTimeout = (timeoutMs > 0) ? timeoutMs : 30000;

        std::string state = loadState ? loadState : "load";
        std::transform(state.begin(), state.end(), state.begin(), ::tolower);

        if (state == "networkidle") {
            if (g_activePage->waitNetworkIdle(500, totalTimeout)) {
                SetLastError("", 0);
                return 0;
            } else {
                SetLastError("Timeout waiting for network idle", -2);
                return -2;
            }
        }

        auto start = std::chrono::steady_clock::now();
        while (true) {
            std::string readyState = g_activePage->evalString("document.readyState");
            if (state == "domcontentloaded") {
                if (readyState == "interactive" || readyState == "complete") {
                    SetLastError("", 0);
                    return 0;
                }
            } else { // default "load" -> "complete"
                if (readyState == "complete") {
                    SetLastError("", 0);
                    return 0;
                }
            }

            auto now = std::chrono::steady_clock::now();
            auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(now - start).count();
            if (elapsed >= totalTimeout) {
                SetLastError("Timeout waiting for page readyState: " + state, -2);
                return -2;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// --- DOM & Interactions ---

BROWSER_API int Browser_Click(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; if (!el) return 'ERR'; el.click(); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->click(selector, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Click failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsClick = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.scrollIntoView({block:'center'}); el.click(); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsClick);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for click: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_DoubleClick(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; if (!el) return 'ERR'; el.dispatchEvent(new MouseEvent('dblclick', {bubbles:true, cancelable:true})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->doubleClick(selector, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "DoubleClick failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsDbl = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.scrollIntoView({block:'center'}); el.dispatchEvent(new MouseEvent('dblclick', {bubbles:true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsDbl);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for doubleClick: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_RightClick(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; if (!el) return 'ERR'; el.dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, cancelable:true, button:2})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        std::string queryElem = BuildElementQueryJs(selector, sType);
        std::string jsRight = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.scrollIntoView({block:'center'}); el.dispatchEvent(new MouseEvent('contextmenu', {bubbles:true, button:2})); return 'OK'; })()";
        std::string res = g_activePage->evalString(jsRight);
        if (res == "NOT_FOUND") {
            SetLastError("Element not found for right click: " + std::string(selector), -3);
            return -3;
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Type(const char* selector, const char* selectorType, const char* text, int clearBefore, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.focus(); " + (clearBefore ? "el.value='';" : "")
            + "el.value += '" + bidi::JsonEscape(text ? text : "") + "'; el.dispatchEvent(new Event('input', {bubbles:true})); el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;
        std::string txt = text ? text : "";

        if (sType == "css" || sType == "") {
            if (clearBefore) {
                g_activePage->clear(selector, waitMs);
            }
            if (!g_activePage->type(selector, txt, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Type failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string escapedTxt = "";
            for (char c : txt) {
                if (c == '\\') escapedTxt += "\\\\";
                else if (c == '\'') escapedTxt += "\\'";
                else escapedTxt += c;
            }

            std::string jsType = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.focus(); "
                + (clearBefore ? "el.value = ''; " : "")
                + "el.value = (el.value || '') + '" + escapedTxt + "'; el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsType);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for type: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Clear(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.focus(); el.value=''; el.dispatchEvent(new Event('input', {bubbles:true})); el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->clear(selector, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Clear failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsClear = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.focus(); el.value = ''; el.dispatchEvent(new Event('input', {bubbles: true})); el.dispatchEvent(new Event('change', {bubbles: true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsClear);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for clear: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Select(const char* selector, const char* selectorType, const char* value, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.value='" + bidi::JsonEscape(value ? value : "") + "'; el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string val = value ? value : "";
        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->select(selector, val, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Select failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string escapedVal = "";
            for (char c : val) {
                if (c == '\\') escapedVal += "\\\\";
                else if (c == '\'') escapedVal += "\\'";
                else escapedVal += c;
            }
            std::string jsSelect = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.value = '" + escapedVal + "'; el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsSelect);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for select: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Check(const char* selector, const char* selectorType, int checked, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.checked=" + (checked ? "true" : "false") + "; el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->check(selector, checked != 0, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Check failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsCheck = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.checked = " + (checked ? "true" : "false") + "; el.dispatchEvent(new Event('change', {bubbles:true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsCheck);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for check: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_ScrollTo(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.scrollIntoView({block:'center', inline:'center'}); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->scrollTo(selector, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "ScrollTo failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsScroll = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.scrollIntoView({behavior:'smooth', block:'center'}); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsScroll);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for scroll: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_Hover(const char* selector, const char* selectorType, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css")
            + "; if (!el) return 'ERR'; el.dispatchEvent(new MouseEvent('mouseover', {bubbles:true})); el.dispatchEvent(new MouseEvent('mouseenter', {bubbles:false})); return 'OK'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val) || val == "ERR") { SetLastError(val == "ERR" ? "Element not found" : g_firefox.LastError(), val == "ERR" ? -3 : -1); return val == "ERR" ? -3 : -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        int waitMs = (timeoutMs > 0) ? timeoutMs : 5000;

        if (sType == "css" || sType == "") {
            if (!g_activePage->hover(selector, waitMs)) {
                SetLastError(g_activePage->lastError().empty() ? "Hover failed" : g_activePage->lastError(), -3);
                return -3;
            }
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string jsHover = "(() => { const el = " + queryElem + "; if(!el) return 'NOT_FOUND'; el.dispatchEvent(new MouseEvent('mouseover', {bubbles:true})); return 'OK'; })()";
            std::string res = g_activePage->evalString(jsHover);
            if (res == "NOT_FOUND") {
                SetLastError("Element not found for hover: " + std::string(selector), -3);
                return -3;
            }
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetElementCount(const char* selector, const char* selectorType, int* outCount) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!outCount) { SetLastError("outCount cannot be null", -6); return -6; }
        std::string sType = selectorType ? selectorType : "css";
        std::transform(sType.begin(), sType.end(), sType.begin(), ::tolower);
        std::string sel = bidi::JsonEscape(selector ? selector : "");
        std::string js = (sType == "xpath")
            ? "(() => { const r = document.evaluate('" + sel + "', document, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null); return String(r.snapshotLength); })()"
            : "(() => { return String(document.querySelectorAll('" + sel + "').length); })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        try { *outCount = std::stoi(val); } catch (...) { *outCount = 0; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!outCount) return -6;
        *outCount = 0;

        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        if (sType == "css" || sType == "") {
            *outCount = g_activePage->count(selector);
        } else {
            std::string escapedSel = "";
            for (char c : std::string(selector)) {
                if (c == '\\') escapedSel += "\\\\";
                else if (c == '\'') escapedSel += "\\'";
                else escapedSel += c;
            }
            std::string jsCount = "(() => { const res = document.evaluate('" + escapedSel + "', document, null, XPathResult.ORDERED_NODE_SNAPSHOT_TYPE, null); return res.snapshotLength; })()";
            std::string cntStr = g_activePage->evalString(jsCount);
            *outCount = (!cntStr.empty()) ? std::atoi(cntStr.c_str()) : 0;
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetElementState(const char* selector, const char* selectorType, char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string q = BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css");
        std::string js = "(() => { const el = " + q + "; if (!el) return JSON.stringify({exists:false}); const r = el.getBoundingClientRect(); const cs = getComputedStyle(el); return JSON.stringify({exists:true, visible:(r.width>0 && r.height>0 && cs.visibility!=='hidden' && cs.display!=='none'), enabled:!el.disabled, checked:!!el.checked, value:String(el.value ?? ''), tag:el.tagName, x:r.x, y:r.y, width:r.width, height:r.height}); })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0') {
            SetLastError("Selector cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        std::string queryElem = BuildElementQueryJs(selector, sType);
        std::string jsState = "(() => { const el = " + queryElem + "; if(!el) return JSON.stringify({exists:false,visible:false,enabled:false});"
            + " const rect = el.getBoundingClientRect();"
            + " const visible = (el.offsetWidth > 0 || el.offsetHeight > 0 || rect.width > 0 || rect.height > 0) && window.getComputedStyle(el).visibility !== 'hidden';"
            + " const enabled = !el.disabled;"
            + " return JSON.stringify({exists:true,visible:visible,enabled:enabled}); })()";

        std::string res = g_activePage->evalString(jsState);
        CopyToOut(res, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// --- CDP Input (Mouse & Keyboard) ---

BROWSER_API int Browser_MouseMove(double x, double y) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.MouseMove(x, y)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        auto response = g_activePage->client().sendCommand("Input.dispatchMouseEvent",
            cdp::Params().set("type", "mouseMoved").set("x", x).set("y", y)
                .set("button", "none").set("buttons", 0).build());
        if (response.hasError) {
            SetLastError("Mouse move failed", -3);
            return -3;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// Separate press/release lets the AHK runner cancel a hold and release in finally.
BROWSER_API int Browser_ElementMouseEvent(double x, double y, const char* button, int pressed, int clickCount) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.MouseClick(x, y, button ? button : "left")) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        const std::string btn = button ? button : "left";
        if ((btn != "left" && btn != "right") || clickCount < 1 || clickCount > 2) {
            SetLastError("Invalid element mouse event", -6);
            return -6;
        }
        auto response = g_activePage->client().sendCommand("Input.dispatchMouseEvent",
            cdp::Params().set("type", pressed ? "mousePressed" : "mouseReleased")
                .set("x", x).set("y", y).set("button", btn)
                .set("buttons", pressed ? (btn == "right" ? 2 : 1) : 0)
                .set("clickCount", clickCount).build());
        if (response.hasError) {
            SetLastError("Element mouse event failed", -3);
            return -3;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_MouseClick(double x, double y, const char* button) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.MouseClick(x, y, button ? button : "left")) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        cdp::highlevel::Mouse mouse(g_activePage->client().connection());
        std::string btn = button ? button : "left";
        std::transform(btn.begin(), btn.end(), btn.begin(), ::tolower);

        cdp::MouseButton mBtn = cdp::MouseButton::Left;
        if (btn == "right") mBtn = cdp::MouseButton::Right;
        else if (btn == "middle") mBtn = cdp::MouseButton::Middle;

        mouse.clickAt(x, y, mBtn);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_MouseWheel(double deltaX, double deltaY) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.MouseWheel(deltaX, deltaY)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        cdp::highlevel::Mouse mouse(g_activePage->client().connection());
        mouse.scroll(deltaX, deltaY);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_KeyPress(const char* key, int modifiers) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!key || !*key) { SetLastError("key cannot be empty", -6); return -6; }
        if (!g_firefox.KeyPress(key)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!key || key[0] == '\0') {
            SetLastError("Key cannot be empty", -6);
            return -6;
        }

        cdp::highlevel::Keyboard kbd(g_activePage->client().connection());
        kbd.press(key, modifiers);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_DispatchInput(const char* method, const char* parameters) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    try {
        if (!EnsureActivePage()) return -1;
        const std::string command = method ? method : "";
        if (command != "Input.dispatchMouseEvent" && command != "Input.dispatchKeyEvent") {
            SetLastError("Unsupported input command", -6);
            return -6;
        }
        auto params = cdp::JsonValue::parse(parameters ? parameters : "{}");
        if (!params.isObject()) {
            SetLastError("Input parameters must be an object", -6);
            return -6;
        }
        auto response = g_activePage->client().sendCommand(command, params);
        if (response.hasError) {
            SetLastError("Input dispatch failed: " + response.errorMessage, -3);
            return -3;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// --- Data Extraction & JS ---

BROWSER_API int Browser_Evaluate(const char* script, char* outResult, int maxLen, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!script || !*script) { SetLastError("script cannot be empty", -6); return -6; }
        std::string val;
        if (!g_firefox.Evaluate(script, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!script || script[0] == '\0') {
            SetLastError("Script cannot be empty", -6);
            return -6;
        }

        const int timeout = timeoutMs > 0 ? timeoutMs : 5000;
        cdp::JsonObject params;
        params["expression"] = std::string(script);
        params["returnByValue"] = true;
        params["timeout"] = timeout;
        auto response = g_activePage->client().connection().sendCommandSync(
            "Runtime.evaluate", cdp::JsonValue(params), timeout);
        if (response.hasError) {
            const auto& message = response.errorMessage;
            const bool timedOut = message.find("terminated") != std::string::npos
                || message.find("Timeout") != std::string::npos || message.find("timeout") != std::string::npos;
            SetLastError(timedOut ? "Timeout executing JavaScript: " + message : message, timedOut ? -2 : -3);
            return timedOut ? -2 : -3;
        }
        if (const auto* details = response.result.find("exceptionDetails")) {
            std::string message = "JavaScript execution failed";
            if (const auto* exception = details->find("exception")) {
                if (const auto* description = exception->find("description"); description && description->isString())
                    message = description->asString();
            } else if (const auto* text = details->find("text"); text && text->isString()) {
                message = text->asString();
            }
            SetLastError("JavaScript error: " + message, -3);
            return -3;
        }
        const auto* result = response.result.find("result");
        if (!result) {
            SetLastError("JavaScript evaluation returned no result", -3);
            return -3;
        }
        std::string resStr;
        if (const auto* value = result->find("value")) {
            if (value->isString()) resStr = value->asString();
            else if (value->isNumber()) {
                const double number = value->getNumber();
                resStr = number == static_cast<int64_t>(number)
                    ? std::to_string(static_cast<int64_t>(number)) : std::to_string(number);
            } else resStr = value->serialize();
        } else if (const auto* description = result->find("description"); description && description->isString()) {
            resStr = description->asString();
        }
        CopyToOut(resStr, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetText(const char* selector, const char* selectorType, char* outResult, int maxLen, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; return el ? (el.innerText ?? el.textContent ?? '') : ''; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string sel = selector ? selector : "";
        std::string sType = selectorType ? selectorType : "css";

        if (sel.empty()) {
            std::string txt = g_activePage->text();
            CopyToOut(txt, outResult, maxLen);
        } else if (sType == "css" || sType == "") {
            std::string txt = g_activePage->text(sel);
            CopyToOut(txt, outResult, maxLen);
        } else {
            std::string queryElem = BuildElementQueryJs(sel, sType);
            std::string jsGet = "(() => { const el = " + queryElem + "; return el ? (el.innerText || el.textContent || '') : ''; })()";
            std::string txt = g_activePage->evalString(jsGet);
            CopyToOut(txt, outResult, maxLen);
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetAttribute(const char* selector, const char* selectorType, const char* attrName, char* outResult, int maxLen, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; return el ? String(el.getAttribute('" + bidi::JsonEscape(attrName ? attrName : "") + "') ?? '') : ''; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!selector || selector[0] == '\0' || !attrName || attrName[0] == '\0') {
            SetLastError("Selector and Attribute Name cannot be empty", -6);
            return -6;
        }

        std::string sType = selectorType ? selectorType : "css";
        if (sType == "css" || sType == "") {
            std::string val = g_activePage->attribute(selector, attrName);
            CopyToOut(val, outResult, maxLen);
        } else {
            std::string queryElem = BuildElementQueryJs(selector, sType);
            std::string escapedAttr = "";
            for (char c : std::string(attrName)) {
                if (c == '\\') escapedAttr += "\\\\";
                else if (c == '\'') escapedAttr += "\\'";
                else escapedAttr += c;
            }
            std::string jsAttr = "(() => { const el = " + queryElem + "; return el ? (el.getAttribute('" + escapedAttr + "') || '') : ''; })()";
            std::string val = g_activePage->evalString(jsAttr);
            CopyToOut(val, outResult, maxLen);
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetHtml(const char* selector, const char* selectorType, int outerHtml, char* outResult, int maxLen, int timeoutMs) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string prop = outerHtml ? "outerHTML" : "innerHTML";
        std::string js = "(() => { const el = " + BuildElementQueryJs(selector ? selector : "", selectorType ? selectorType : "css") + "; return el ? String(el." + prop + " ?? '') : ''; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string sel = selector ? selector : "";
        std::string sType = selectorType ? selectorType : "css";

        if (sel.empty()) {
            std::string h = g_activePage->html();
            CopyToOut(h, outResult, maxLen);
        } else {
            std::string queryElem = BuildElementQueryJs(sel, sType);
            std::string prop = outerHtml ? "outerHTML" : "innerHTML";
            std::string jsHtml = "(() => { const el = " + queryElem + "; return el ? (el." + prop + " || '') : ''; })()";
            std::string h = g_activePage->evalString(jsHtml);
            CopyToOut(h, outResult, maxLen);
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetUrl(char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string val;
        if (!g_firefox.GetUrl(val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string u = g_activePage->url();
        CopyToOut(u, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetTitle(char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string val;
        if (!g_firefox.GetTitle(val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string t = g_activePage->title();
        CopyToOut(t, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_CaptureScreenshot(const char* filePath, int fullPage) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!filePath || !*filePath) { SetLastError("filePath cannot be empty", -6); return -6; }
        if (!g_firefox.CaptureScreenshot(filePath)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!filePath || filePath[0] == '\0') {
            SetLastError("File path cannot be empty", -6);
            return -6;
        }

        bool ok = false;
        if (fullPage) {
            ok = g_activePage->screenshotFullPage(filePath);
        } else {
            ok = g_activePage->screenshot(filePath);
        }

        if (!ok) {
            SetLastError("Screenshot capture failed: " + g_activePage->lastError(), -1);
            return -1;
        }

        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

// --- Storage & Cookies ---

BROWSER_API int Browser_GetCookie(const char* name, char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string js = "(() => { const m = document.cookie.match(new RegExp('(?:^|; )' + '" + bidi::JsonEscape(name ? name : "") + "'.replace(/([.$?*|{}()\\[\\]\\\\\\/+^])/g,'\\\\$1') + '=([^;]*)')); return m ? decodeURIComponent(m[1]) : ''; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0); return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string n = name ? name : "";
        std::string val = n.empty() ? g_activePage->getAllCookies() : g_activePage->getCookie(n);
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetCookies(char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string json;
        if (!g_firefox.GetCookies(json)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(json, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        auto response = g_activePage->client().Network.getCookies();
        if (response.hasError) {
            SetLastError("GetCookies failed: " + response.errorMessage, -3);
            return -3;
        }
        const auto* cookies = response.result.find("cookies");
        if (!cookies || !cookies->isArray()) {
            SetLastError("GetCookies returned an invalid result", -3);
            return -3;
        }
        CopyToOut(cookies->serialize(), outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_SetCookies(const char* cookiesJson) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    try {
        if (!EnsureActivePage()) return -1;
        auto input = cdp::JsonValue::parse(cookiesJson ? cookiesJson : "");
        if (!input.isArray()) throw std::invalid_argument("Cookies must be a JSON array");
        cdp::JsonArray cookies;
        for (size_t i = 0; i < input.size(); ++i) {
            const auto& source = input[i];
            if (!source.isObject()) throw std::invalid_argument("Each cookie must be an object");
            const auto* name = source.find("name");
            const auto* value = source.find("value");
            if (!name || !name->isString() || name->asString().empty() || !value || !value->isString())
                throw std::invalid_argument("Each cookie requires a non-empty name and a string value");
            cdp::JsonObject cookie;
            // Network.getCookies 包含只读字段；只回写 CookieParam 支持的属性。
            for (const char* field : {"name", "value", "url", "domain", "path", "secure", "httpOnly", "sameSite", "priority", "sameParty", "sourceScheme", "sourcePort", "partitionKey"}) {
                if (const auto* property = source.find(field)) cookie[field] = *property;
            }
            if (const auto* expires = source.find("expires")) {
                if (!expires->isNumber()) throw std::invalid_argument("Cookie expires must be a number");
                if (expires->getNumber() >= 0) cookie["expires"] = *expires;
            }
            if (!source.contains("url") && !source.contains("domain")) cookie["url"] = g_activePage->url();
            cookies.emplace_back(cookie);
        }
        if (!cookies.empty()) {
            cdp::JsonObject params;
            params["cookies"] = cookies;
            auto response = g_activePage->client().sendCommand("Network.setCookies", cdp::JsonValue(params));
            if (response.hasError) {
                SetLastError("SetCookies failed: " + response.errorMessage, -3);
                return -3;
            }
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_SetCookie(const char* name, const char* value, const char* domain, const char* path) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!name || !*name) { SetLastError("cookie name cannot be empty", -6); return -6; }
        if (!g_firefox.SetCookie(name, value ? value : "", domain ? domain : "", path ? path : "/")) {
            SetLastError(g_firefox.LastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!name || name[0] == '\0') {
            SetLastError("Cookie name cannot be empty", -6);
            return -6;
        }
        std::string n = name;
        std::string v = value ? value : "";
        std::string d = domain ? domain : "";
        std::string p = (path && path[0] != '\0') ? path : "/";

        if (!g_activePage->setCookie(n, v, d, p)) {
            SetLastError("SetCookie failed: " + g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_ClearCookies() {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        if (!g_firefox.ClearCookies()) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!g_activePage->deleteAllCookies()) {
            SetLastError("ClearCookies failed: " + g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_GetStorage(const char* storageType, const char* key, char* outResult, int maxLen) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string st = (storageType && std::string(storageType) == "session") ? "sessionStorage" : "localStorage";
        std::string js = "(() => { return String(" + st + ".getItem('" + bidi::JsonEscape(key ? key : "") + "') ?? ''); })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        CopyToOut(val, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        std::string sType = storageType ? storageType : "local";
        std::string storageName = (sType == "session") ? "sessionStorage" : "localStorage";
        std::string k = key ? key : "";

        std::string js;
        if (k.empty()) {
            js = "(() => { return JSON.stringify(" + storageName + "); })()";
        } else {
            js = storageName + ".getItem(" + cdp::JsonValue(k).serialize() + ") || ''";
        }

        std::string res = g_activePage->evalString(js);
        CopyToOut(res, outResult, maxLen);
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}

BROWSER_API int Browser_SetStorage(const char* storageType, const char* key, const char* value) {
    std::lock_guard<std::mutex> lock(g_browserMutex);
    if (g_useFirefox) {
        std::string st = (storageType && std::string(storageType) == "session") ? "sessionStorage" : "localStorage";
        std::string js = "(() => { " + st + ".setItem('" + bidi::JsonEscape(key ? key : "") + "', '" + bidi::JsonEscape(value ? value : "") + "'); return 'ok'; })()";
        std::string val;
        if (!g_firefox.Evaluate(js, val)) { SetLastError(g_firefox.LastError(), -1); return -1; }
        SetLastError("", 0);
        return 0;
    }
    try {
        if (!EnsureActivePage()) return -1;
        if (!key || key[0] == '\0') {
            SetLastError("Storage key cannot be empty", -6);
            return -6;
        }
        std::string sType = storageType ? storageType : "local";
        std::string storageName = (sType == "session") ? "sessionStorage" : "localStorage";

        const std::string js = storageName + ".setItem(" + cdp::JsonValue(key).serialize()
            + ", " + cdp::JsonValue(value ? value : "").serialize() + ")";
        if (g_activePage->evalString("(() => { " + js + "; return true; })()") != "true") {
            SetLastError("SetStorage failed: " + g_activePage->lastError(), -1);
            return -1;
        }
        SetLastError("", 0);
        return 0;
    } catch (const std::exception& e) {
        SetLastError(e.what(), -1);
        return -1;
    }
}
