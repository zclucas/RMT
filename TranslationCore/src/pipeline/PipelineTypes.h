#pragma once

#include <chrono>
#include <cstdint>
#include <string>
#include <vector>
#include "TranslationCore/Types.h"

namespace tc {

struct TranslationItem {
    uint64_t request_id = 0;
    uint64_t sequence_id = 0;
    TC_Priority priority = TC_PRIORITY_P2;
    uint32_t flags = TC_FLAG_NONE;
    std::wstring source_id;
    std::wstring source_text;
    std::wstring source_lang;
    std::wstring target_lang;
    std::vector<std::wstring> context_window;
    std::chrono::steady_clock::time_point enqueue_time{};
};

struct TranslationResultItem {
    uint64_t request_id = 0;
    TC_Status status = TC_STATUS_OK;
    TC_Priority priority = TC_PRIORITY_P2;
    std::wstring translated_text;
    std::wstring source_text;
    uint32_t context_count = 0;
};

} // namespace tc
