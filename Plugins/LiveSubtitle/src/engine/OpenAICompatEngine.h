#pragma once

#include <cstdint>
#include <string>
#include "engine/ITranslationEngine.h"

namespace tc {

struct OpenAICompatConfig {
    std::wstring endpoint;
    std::wstring api_key;
    std::wstring model;
    uint32_t timeout_ms = 30000;
};

class OpenAICompatEngine final : public ITranslationEngine {
public:
    explicit OpenAICompatEngine(OpenAICompatConfig config);

    TC_Status Translate(
        const std::wstring& source_text,
        const std::wstring& source_lang,
        const std::wstring& target_lang,
        const std::vector<std::wstring>& context_window,
        std::stop_token stop_token,
        std::wstring& out_translated_text) override;

private:
    OpenAICompatConfig config_;
};

} // namespace tc
