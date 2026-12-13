#pragma once

#include <stdint.h>
#include "TranslationCore/Types.h"

#ifdef __cplusplus
extern "C" {
#endif

#define TC_DEFAULT_INPUT_QUEUE_CAPACITY       256U
#define TC_DEFAULT_TRANSLATION_QUEUE_CAPACITY 256U
#define TC_DEFAULT_RESULT_QUEUE_CAPACITY      512U
#define TC_DEFAULT_WORKER_COUNT               2U
#define TC_DEFAULT_CONTEXT_WINDOW_SIZE        5U
#define TC_DEFAULT_AGING_INTERVAL_MS          500U
#define TC_DEFAULT_AGING_BOOST_STEP           1U

typedef struct TC_Config {
    uint32_t struct_size;
    uint32_t abi_version;
    uint32_t input_queue_capacity;
    uint32_t translation_queue_capacity;
    uint32_t result_queue_capacity;
    uint32_t worker_count;
    uint32_t context_window_size;
    uint32_t aging_interval_ms;
    uint32_t aging_boost_step;
} TC_Config;

#ifdef __cplusplus
}
#endif
