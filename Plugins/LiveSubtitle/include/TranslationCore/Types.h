#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define TC_ABI_VERSION 1U
#define TC_MAX_TEXT_LEN 2048U

typedef enum TC_Priority {
    TC_PRIORITY_P0 = 0, // Highest (e.g., interactive / immediate)
    TC_PRIORITY_P1 = 1, // High
    TC_PRIORITY_P2 = 2, // Normal
    TC_PRIORITY_P3 = 3  // Low / background
} TC_Priority;

typedef enum TC_Status {
    TC_STATUS_OK                  =  0,
    TC_STATUS_INVALID_ARG         = -1,
    TC_STATUS_NOT_INITIALIZED     = -2,
    TC_STATUS_ALREADY_INITIALIZED = -3,
    TC_STATUS_QUEUE_FULL          = -4,
    TC_STATUS_DUPLICATE           = -5,
    TC_STATUS_NOT_FOUND           = -6,
    TC_STATUS_CANCELLED           = -7,
    TC_STATUS_EMPTY               = -8,
    TC_STATUS_INTERNAL_ERROR      = -99
} TC_Status;

typedef enum TC_Flags {
    TC_FLAG_NONE         = 0U,
    TC_FLAG_BYPASS_DEDUP = 1U << 0,
    TC_FLAG_HIGH_URGENCY = 1U << 1
} TC_Flags;

typedef struct TC_Request {
    uint32_t       struct_size;
    uint32_t       abi_version;
    uint64_t       request_id;   // Optional: 0 means auto-assign
    uint32_t       priority;     // TC_Priority
    uint32_t       flags;        // TC_Flags bitmask
    const wchar_t* source_id;    // Nullable: identifies source window/channel for context & dedup
    const wchar_t* source_text;  // Required: UTF-16LE text to translate
    const wchar_t* source_lang;  // Nullable: e.g. L"ja"
    const wchar_t* target_lang;  // Nullable: e.g. L"zh-TW"
} TC_Request;

typedef struct TC_Result {
    uint32_t struct_size;
    uint32_t abi_version;
    uint64_t request_id;
    int32_t  status;                             // TC_Status
    uint32_t priority;                           // TC_Priority
    wchar_t  translated_text[TC_MAX_TEXT_LEN];   // UTF-16LE null-terminated
    wchar_t  source_text[1024];                  // UTF-16LE null-terminated
    uint32_t context_count;                      // Number of context entries attached from sliding window
} TC_Result;

typedef enum TC_EngineType {
    TC_ENGINE_MOCK  = 0,
    TC_ENGINE_LOCAL = 1,
    TC_ENGINE_CLOUD = 2
} TC_EngineType;

typedef struct TC_EngineConfig {
    uint32_t       struct_size;
    uint32_t       abi_version;
    uint32_t       engine_type; // TC_EngineType
    const wchar_t* endpoint;    // Nullable for Mock; required for Local/Cloud
    const wchar_t* api_key;     // Nullable (optional for Local, recommended for Cloud)
    const wchar_t* model;       // Nullable (uses default if null/empty)
    uint32_t       timeout_ms;  // 0 means default (30000 ms)
} TC_EngineConfig;

#ifdef __cplusplus
}
#endif
