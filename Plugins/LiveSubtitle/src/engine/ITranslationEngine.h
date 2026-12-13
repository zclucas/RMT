#pragma once

#include <stop_token>
#include <string>
#include <vector>
#include "TranslationCore/Types.h"

namespace tc {

class ITranslationEngine {
public:
    virtual ~ITranslationEngine() = default;

    virtual TC_Status Translate(
        const std::wstring& source_text,
        const std::wstring& source_lang,
        const std::wstring& target_lang,
        const std::vector<std::wstring>& context_window,
        std::stop_token stop_token,
        std::wstring& out_translated_text) = 0;
};

} // namespace tc
