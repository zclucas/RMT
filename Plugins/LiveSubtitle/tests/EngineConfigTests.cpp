#include <chrono>
#include <stop_token>
#include <string>
#include <thread>
#include <vector>

#include "TranslationCore/Api.h"
#include "TranslationCore/Config.h"
#include "TranslationCore/Types.h"
#include "engine/OpenAICompatEngine.h"
#include "TestAssert.h"

int main() {
    // 1. Parameter validation
    TC_ASSERT(TC_ConfigureEngine(nullptr) == TC_STATUS_INVALID_ARG);

    TC_EngineConfig bad_size{};
    bad_size.struct_size = 1;
    bad_size.abi_version = TC_ABI_VERSION;
    bad_size.engine_type = TC_ENGINE_MOCK;
    TC_ASSERT(TC_ConfigureEngine(&bad_size) == TC_STATUS_INVALID_ARG);

    TC_EngineConfig bad_abi{};
    bad_abi.struct_size = sizeof(TC_EngineConfig);
    bad_abi.abi_version = TC_ABI_VERSION + 1;
    bad_abi.engine_type = TC_ENGINE_MOCK;
    TC_ASSERT(TC_ConfigureEngine(&bad_abi) == TC_STATUS_INVALID_ARG);

    TC_EngineConfig bad_type{};
    bad_type.struct_size = sizeof(TC_EngineConfig);
    bad_type.abi_version = TC_ABI_VERSION;
    bad_type.engine_type = 999;
    TC_ASSERT(TC_ConfigureEngine(&bad_type) == TC_STATUS_INVALID_ARG);

    TC_EngineConfig local_no_endpoint{};
    local_no_endpoint.struct_size = sizeof(TC_EngineConfig);
    local_no_endpoint.abi_version = TC_ABI_VERSION;
    local_no_endpoint.engine_type = TC_ENGINE_LOCAL;
    local_no_endpoint.endpoint = nullptr;
    TC_ASSERT(TC_ConfigureEngine(&local_no_endpoint) == TC_STATUS_INVALID_ARG);

    TC_EngineConfig cloud_empty_endpoint{};
    cloud_empty_endpoint.struct_size = sizeof(TC_EngineConfig);
    cloud_empty_endpoint.abi_version = TC_ABI_VERSION;
    cloud_empty_endpoint.engine_type = TC_ENGINE_CLOUD;
    cloud_empty_endpoint.endpoint = L"";
    TC_ASSERT(TC_ConfigureEngine(&cloud_empty_endpoint) == TC_STATUS_INVALID_ARG);

    // 2. Valid Local / Cloud / Mock switching
    TC_EngineConfig local_cfg{};
    local_cfg.struct_size = sizeof(TC_EngineConfig);
    local_cfg.abi_version = TC_ABI_VERSION;
    local_cfg.engine_type = TC_ENGINE_LOCAL;
    local_cfg.endpoint = L"http://127.0.0.1:11434/v1/chat/completions";
    local_cfg.model = L"llama3.2";
    local_cfg.timeout_ms = 5000;
    TC_ASSERT(TC_ConfigureEngine(&local_cfg) == TC_STATUS_OK);

    TC_EngineConfig cloud_cfg{};
    cloud_cfg.struct_size = sizeof(TC_EngineConfig);
    cloud_cfg.abi_version = TC_ABI_VERSION;
    cloud_cfg.engine_type = TC_ENGINE_CLOUD;
    cloud_cfg.endpoint = L"https://api.openai.com/v1/chat/completions";
    cloud_cfg.api_key = L"sk-test-key";
    cloud_cfg.model = L"gpt-4o-mini";
    cloud_cfg.timeout_ms = 10000;
    TC_ASSERT(TC_ConfigureEngine(&cloud_cfg) == TC_STATUS_OK);

    TC_EngineConfig mock_cfg{};
    mock_cfg.struct_size = sizeof(TC_EngineConfig);
    mock_cfg.abi_version = TC_ABI_VERSION;
    mock_cfg.engine_type = TC_ENGINE_MOCK;
    TC_ASSERT(TC_ConfigureEngine(&mock_cfg) == TC_STATUS_OK);

    // 3. Cancellation check on OpenAICompatEngine without network
    {
        tc::OpenAICompatConfig cfg;
        cfg.endpoint = L"http://127.0.0.1:11434/v1/chat/completions";
        cfg.model = L"llama3.2";
        tc::OpenAICompatEngine engine(cfg);

        std::stop_source stop_src;
        stop_src.request_stop();
        std::wstring out;
        TC_Status st = engine.Translate(L"Hello", L"en", L"zh-TW", {}, stop_src.get_token(), out);
        TC_ASSERT(st == TC_STATUS_CANCELLED);
    }

    // 4. End-to-end Mock translation via C ABI after switching back to Mock
    TC_Config init_cfg{};
    init_cfg.struct_size = sizeof(TC_Config);
    init_cfg.abi_version = TC_ABI_VERSION;
    init_cfg.worker_count = 1;
    init_cfg.input_queue_capacity = 16;
    init_cfg.translation_queue_capacity = 16;
    init_cfg.result_queue_capacity = 16;
    TC_ASSERT(TC_Initialize(&init_cfg) == TC_STATUS_OK);

    TC_Request req{};
    req.struct_size = sizeof(TC_Request);
    req.abi_version = TC_ABI_VERSION;
    req.priority = TC_PRIORITY_P0;
    req.source_text = L"Hello";
    req.source_lang = L"en";
    req.target_lang = L"zh-TW";
    uint64_t req_id = 0;
    TC_ASSERT(TC_Submit(&req, &req_id) == TC_STATUS_OK);

    TC_Result res{};
    uint32_t count = 0;
    for (int i = 0; i < 50; ++i) {
        if (TC_PollResult(&res, 1, &count) == TC_STATUS_OK && count == 1) {
            break;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    TC_ASSERT(count == 1U);
    TC_ASSERT(res.status == TC_STATUS_OK);
    TC_ASSERT(std::wstring(res.translated_text) == L"[MOCK:zh-TW] Hello");

    TC_ASSERT(TC_Shutdown() == TC_STATUS_OK);
    return 0;
}
