#pragma once

#include "engine/ITranslationEngine.h"

namespace tc {

class MockTranslationEngine final : public ITranslationEngine {
public:
    TC_Status Translate(
        const std::wstring& source_text,
        const std::wstring& source_lang,
        const std::wstring& target_lang,
        const std::vector<std::wstring>& context_window,
        std::stop_token stop_token,
        std::wstring& out_translated_text) override;
};

} // namespace tc
