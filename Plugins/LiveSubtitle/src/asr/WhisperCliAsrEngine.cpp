#include "asr/WhisperCliAsrEngine.h"

#include <windows.h>

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

namespace tc {

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) {
        return {};
    }
    const int len = MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
    if (len <= 0) {
        return {};
    }
    std::wstring out(static_cast<size_t>(len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), out.data(), len);
    return out;
}

bool WriteWav16kMono(const std::wstring& path, const float* samples, size_t count) {
    std::ofstream file(std::filesystem::path(path), std::ios::binary);
    if (!file.is_open()) {
        return false;
    }

    const uint32_t data_bytes = static_cast<uint32_t>(count * sizeof(int16_t));
    const uint32_t riff_size = 36 + data_bytes;
    const uint16_t audio_format = 1; // PCM
    const uint16_t num_channels = 1;
    const uint32_t sample_rate = 16000;
    const uint32_t byte_rate = sample_rate * num_channels * sizeof(int16_t);
    const uint16_t block_align = num_channels * sizeof(int16_t);
    const uint16_t bits_per_sample = 16;

    file.write("RIFF", 4);
    file.write(reinterpret_cast<const char*>(&riff_size), 4);
    file.write("WAVE", 4);
    file.write("fmt ", 4);
    const uint32_t fmt_size = 16;
    file.write(reinterpret_cast<const char*>(&fmt_size), 4);
    file.write(reinterpret_cast<const char*>(&audio_format), 2);
    file.write(reinterpret_cast<const char*>(&num_channels), 2);
    file.write(reinterpret_cast<const char*>(&sample_rate), 4);
    file.write(reinterpret_cast<const char*>(&byte_rate), 4);
    file.write(reinterpret_cast<const char*>(&block_align), 2);
    file.write(reinterpret_cast<const char*>(&bits_per_sample), 2);
    file.write("data", 4);
    file.write(reinterpret_cast<const char*>(&data_bytes), 4);

    std::vector<int16_t> pcm16(count);
    for (size_t i = 0; i < count; ++i) {
        const float clamped = std::clamp(samples[i], -1.0f, 1.0f);
        pcm16[i] = static_cast<int16_t>(clamped * 32767.0f);
    }
    file.write(reinterpret_cast<const char*>(pcm16.data()), static_cast<std::streamsize>(data_bytes));
    return file.good();
}

std::string TrimUtf8(std::string s) {
    const auto is_ws = [](unsigned char c) {
        return c == ' ' || c == '\t' || c == '\r' || c == '\n';
    };
    while (!s.empty() && is_ws(static_cast<unsigned char>(s.front()))) {
        s.erase(s.begin());
    }
    while (!s.empty() && is_ws(static_cast<unsigned char>(s.back()))) {
        s.pop_back();
    }
    return s;
}

} // namespace

std::wstring WhisperCliAsrEngine::FindWhisperCli() const {
    // 1. Check alongside current module
    static const int kModuleAnchor = 0;
    wchar_t module_path[MAX_PATH] = {};
    HMODULE hm = nullptr;
    if (GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                           reinterpret_cast<LPCWSTR>(&kModuleAnchor), &hm)) {
        if (GetModuleFileNameW(hm, module_path, MAX_PATH) > 0) {
            std::filesystem::path dir = std::filesystem::path(module_path).parent_path();
            auto candidate = dir / L"whisper-cli.exe";
            if (std::filesystem::exists(candidate)) {
                return candidate.wstring();
            }
        }
    }

    // 2. Check PATH via SearchPathW
    wchar_t found[MAX_PATH] = {};
    if (SearchPathW(nullptr, L"whisper-cli.exe", nullptr, MAX_PATH, found, nullptr) > 0) {
        return std::wstring(found);
    }

    return {};
}

bool WhisperCliAsrEngine::Initialize(const std::string& model_path) {
    ready_ = false;
    exe_path_ = FindWhisperCli();
    if (exe_path_.empty()) {
        return false;
    }

    model_path_w_ = Utf8ToWide(model_path);
    if (model_path_w_.empty() || !std::filesystem::exists(std::filesystem::path(model_path_w_))) {
        return false;
    }

    ready_ = true;
    return true;
}

std::string WhisperCliAsrEngine::Transcribe(const float* pcm_16khz, size_t sample_count) {
    if (!ready_ || !pcm_16khz || sample_count == 0) {
        return {};
    }

    wchar_t temp_dir[MAX_PATH] = {};
    if (GetTempPathW(MAX_PATH, temp_dir) == 0) {
        return {};
    }

    static std::atomic<uint64_t> seq{1};
    const uint64_t id = seq.fetch_add(1, std::memory_order_relaxed);
    std::wstring wav_path = std::wstring(temp_dir) + L"tc_asr_" + std::to_wstring(GetCurrentProcessId()) +
                            L"_" + std::to_wstring(id) + L".wav";

    if (!WriteWav16kMono(wav_path, pcm_16khz, sample_count)) {
        DeleteFileW(wav_path.c_str());
        return {};
    }

    SECURITY_ATTRIBUTES sa{};
    sa.nLength = sizeof(sa);
    sa.bInheritHandle = TRUE;
    HANDLE read_pipe = nullptr;
    HANDLE write_pipe = nullptr;
    if (!CreatePipe(&read_pipe, &write_pipe, &sa, 0)) {
        DeleteFileW(wav_path.c_str());
        return {};
    }
    SetHandleInformation(read_pipe, HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdOutput = write_pipe;
    si.hStdError = nullptr;

    std::wstring cmd = L"\"" + exe_path_ + L"\" -m \"" + model_path_w_ + L"\" -f \"" + wav_path + L"\" -nt -np -l auto";

    PROCESS_INFORMATION pi{};
    const BOOL created = CreateProcessW(
        nullptr,
        cmd.data(),
        nullptr,
        nullptr,
        TRUE,
        CREATE_NO_WINDOW,
        nullptr,
        nullptr,
        &si,
        &pi);

    CloseHandle(write_pipe);

    std::string output;
    if (created) {
        char buf[1024];
        DWORD bytes_read = 0;
        while (ReadFile(read_pipe, buf, sizeof(buf), &bytes_read, nullptr) && bytes_read > 0) {
            output.append(buf, bytes_read);
        }
        WaitForSingleObject(pi.hProcess, 15000);
        DWORD exit_code = 0;
        GetExitCodeProcess(pi.hProcess, &exit_code);
        if (output.empty()) {
            std::cerr << "[WhisperCli] empty stdout, exit_code=" << exit_code << "\n";
        }
        CloseHandle(pi.hProcess);
        CloseHandle(pi.hThread);
    } else {
        std::cerr << "[WhisperCli] CreateProcessW failed, err=" << GetLastError() << "\n";
    }

    CloseHandle(read_pipe);
    DeleteFileW(wav_path.c_str());

    return TrimUtf8(std::move(output));
}

} // namespace tc
