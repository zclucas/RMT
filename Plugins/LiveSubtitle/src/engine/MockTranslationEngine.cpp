#include "engine/MockTranslationEngine.h"

namespace tc {

TC_Status MockTranslationEngine::Translate(
    const std::wstring& source_text,
    const std::wstring& /*source_lang*/,
    const std::wstring& target_lang,
    const std::vector<std::wstring>& /*context_window*/,
    std::stop_token stop_token,
    std::wstring& out_translated_text) {
    if (stop_token.stop_requested()) {
        return TC_STATUS_CANCELLED;
    }

    if (!target_lang.empty()) {
        out_translated_text = L"[MOCK:" + target_lang + L"] " + source_text;
    } else {
        out_translated_text = L"[MOCK] " + source_text;
    }
    return TC_STATUS_OK;
}

} // namespace tc
