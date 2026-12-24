// =====================================================================
// VoiceDll.cpp — RMT 语音触发引擎封装
// 封装 sherpa-onnx KWS (sherpa-onnx-c-api.dll) + WASAPI 麦克风采集
// 导出简单 C 接口供 AHK DllCall 调用。
//
// 边界：本 DLL 只处理「流」——采集、分块、解码、出文本。
//   · 不认识窗口：不 PostMessage、不找 HWND、不做任何 UI 动作
//   · 不假设调用方：文本怎么显示、何时显示、要不要拼接，都是调用方的事
//   · 设备知识不外泄：设备缓冲有多深、采集线程多久拉一次，收尾时由本文件自己
//     等干净再落定（见 WasapiCapture::Stop 的 drainMs），调用方松手调 End 即可
//
// 导出函数（参数均为宽字符 UTF-16，DLL 内转 UTF-8，避开 ANSI/GBK 乱码）：
//   int   Voice_Init(const wchar_t* encoder, const wchar_t* decoder,
//                     const wchar_t* joiner, const wchar_t* tokens)
//   int   Voice_SetKeywords(const wchar_t* keywords)   ; 纯汉字，| 分隔；内部 G2P 转拼音音素
//   int   Voice_SetKeywordsZh(const wchar_t* keywords) ; 同 SetKeywords（保留汉字语义名）
//   int   Voice_Start()
//   int   Voice_Stop()
//   int   Voice_GetTriggered(char* buf, int bufSize) ; 取一个命中的关键词
//   int   Voice_GetLastError(char* buf, int bufSize)
//   void  Voice_Close()
//   int   Voice_TestWav(const wchar_t* wavPath, char* out, int outSize)
//
// STT（离线语音转文字，sherpa-onnx OfflineRecognizer + paraformer）：
//   int   Stt_Init(const wchar_t* model, const wchar_t* tokens)
//   int   Stt_Begin()                        ; 开始录音（独立 WASAPI 实例，与 KWS 互不干扰）
//   int   Stt_End()                          ; 停止录音并异步解码
//   int   Stt_Cancel()                       ; 停止录音并丢弃（不解码）
//   int   Stt_GetState()                     ; 0空闲 1录音中 2解码中 3完成 4错误
//   int   Stt_GetResult(char* buf, int bufSize) ; 解码完成后取全文（UTF-8）
//   int   Stt_GetLastError(char* buf, int bufSize)
//   void  Stt_Close()
//   int   Stt_TestWav(const wchar_t* wavPath, char* out, int outSize)
//
// STT 流式（本地在线识别，sherpa-onnx OnlineRecognizer + zipformer2 CTC，不联网）：
//   int   SttStream_Init(const wchar_t* model, const wchar_t* tokens)
//   int   SttStream_Begin()                   ; 建流 + 起采集
//   int   SttStream_Poll(char* out, int outSize) ; 取当前文本（解码在 DLL 内部线程完成，本调用仅内存拷贝）
//   int   SttStream_End(int refine)           ; 收尾解码（内部先等设备尾音落定）；refine!=0 时再交给离线识别器精修
//   int   SttStream_Cancel()
//   int   SttStream_GetState()                ; 0空闲 1录音中 2精修中 3完成 4错误
//   int   SttStream_GetResult(char* buf, int bufSize)
//   int   SttStream_GetLastError(char* buf, int bufSize)
//   void  SttStream_Close()
//   int   SttStream_TestWav(const wchar_t* wavPath, char* out, int outSize)
//
// TTS（本地合成，sherpa-onnx OfflineTts + WASAPI 播放）：
//   int   Tts_Init(const wchar_t* model, const wchar_t* tokens, const wchar_t* lexicon,
//                  const wchar_t* dataDir, const wchar_t* dictDir, int numThreads)
//   int   Tts_InitAsync(...)                  ; 后台加载，进度看 Tts_InitState
//   int   Tts_InitState()                     ; 0未开始 1加载中 2成功 3失败
//   int   Tts_Speak(const wchar_t* text, int speakerId, float speed) ; 入队即返回
//   void  Tts_Stop()                          ; 清队列并静音
//   int   Tts_GetState()                      ; 0空闲 1说话中 2错误
//   float Tts_GetLevel()                      ; 最近一块的播放电平，驱动口型
//   int   Tts_GetSampleRate() / Tts_GetSpeakerCount()
//   int   Tts_GetLastError(char* buf, int bufSize)
//   int   Tts_TestWav(const wchar_t* text, int speakerId, float speed, const wchar_t* wavPath)
//   void  Tts_Close()
//
// 编译：MSVC x64 + 链接 sherpa-onnx-c-api.lib + WASAPI(winmm/ole32? no)
//       WASAPI 需要 avrt.lib 用于 MMCSS。COM CoInitializeEx + ole32.
// 依赖运行时：sherpa-onnx-c-api.dll + onnxruntime.dll 与最新 DLL 同目录。
// =====================================================================
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <avrt.h>
#include <functiondiscoverykeys_devpkey.h>
#include <combaseapi.h>

#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <string>
#include <vector>
#include <deque>
#include <mutex>
#include <thread>
#include <atomic>
#include <chrono>
#include <algorithm>
#include <condition_variable>
#include <cmath>

#include "sherpa-onnx/c-api/c-api.h"

// 对外契约：所有导出的签名以 VoiceDll.h 为准（宿主换语言也只依赖它）
#define VOICE_BUILD
#include "VoiceDll.h"
#include "BargeGate.h"
static BargeGate g_barge;

// ---- 汉字 -> 带声调拼音音素 内置映射表（生成物，勿手改） ----
#include "g2p_data.hpp"

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "Avrt.lib")
#pragma comment(lib, "uuid.lib")

// ---------------------------------------------------------------------
// 编码辅助：宽字符 -> UTF-8 字节串（避开跨语言 ANSI/GBK 乱码）
// ---------------------------------------------------------------------
static std::string WToUtf8(const wchar_t* w) {
    if (!w) return std::string();
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    if (n <= 1) return std::string();
    std::string out(n - 1, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, &out[0], n, nullptr, nullptr);
    return out;
}

// ---------------------------------------------------------------------
// 汉字(码点) -> 带声调拼音音素串（G2P），二分查内置表。
// ---------------------------------------------------------------------
static const char* G2pLookup(unsigned int cp) {
    int lo = 0, hi = kG2pCount - 1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        unsigned int m = kG2pTable[mid].cp;
        if (m == cp) return kG2pTable[mid].phones;
        if (m < cp) lo = mid + 1; else hi = mid - 1;
    }
    return nullptr;
}

// ---------------------------------------------------------------------
// 线程安全 FIFO（存命中的关键词）
// ---------------------------------------------------------------------
class TriggerQueue {
public:
    void Push(const std::string& s) {
        std::lock_guard<std::mutex> lk(m_);
        if (q_.size() > 256) q_.pop_front();   // 上限防爆
        q_.push_back(s);
    }
    std::string Pop() {
        std::lock_guard<std::mutex> lk(m_);
        if (q_.empty()) return std::string();
        std::string s = q_.front();
        q_.pop_front();
        return s;
    }
private:
    std::mutex m_;
    std::deque<std::string> q_;
};

// ---------------------------------------------------------------------
// WASAPI 麦克风采集（16k 单声道 float）
// ---------------------------------------------------------------------
// WASAPI uses the device mix format; conversion to mono/16 kHz stays in this worker.
class WasapiCapture {
public:
    bool Start(int targetRate, const wchar_t* deviceId = nullptr);
    void Stop(int drainMs = 0);
    bool Running() const { return running_.load(); }
    int PullSamples(std::vector<float>& out);
    std::string LastError() { std::lock_guard<std::mutex> lock(errorMx_); return error_; }
private:
    void CaptureLoop();
    void SetError(const char* step, HRESULT hr) {
        char text[160];
        snprintf(text, sizeof(text), "WASAPI %s (0x%08lX)", step, static_cast<unsigned long>(hr));
        std::lock_guard<std::mutex> lock(errorMx_);
        error_ = text;
    }
    std::atomic<bool> running_{false};
    std::thread thread_;
    std::wstring deviceId_;
    int sampleRate_ = 16000;
    std::vector<float> pool_;
    std::mutex poolMx_, errorMx_, startupMx_;
    std::condition_variable startupCv_;
    bool startupReady_ = false, startupOk_ = false;
    std::string error_;
};

// The valid bits in extensible PCM are left-aligned in their storage container.
static float CaptureSample(const BYTE* p, WORD bits, bool floatingPoint) {
    if (floatingPoint) {
        double value = 0;
        if (bits == 32) { float sample; memcpy(&sample, p, 4); value = sample; }
        else if (bits == 64) memcpy(&value, p, 8);
        return std::isfinite(value) ? static_cast<float>(std::max(-1.0, std::min(1.0, value))) : 0.0f;
    }
    if (bits == 8) return (static_cast<int>(*p) - 128) / 128.0f;
    if (bits == 16) { int16_t v; memcpy(&v, p, 2); return v / 32768.0f; }
    if (bits == 24) {
        int32_t v = p[0] | (p[1] << 8) | (p[2] << 16);
        if (v & 0x800000) v |= ~0xffffff;
        return v / 8388608.0f;
    }
    int32_t v; memcpy(&v, p, 4); return static_cast<float>(v / 2147483648.0);
}

bool WasapiCapture::Start(int targetRate, const wchar_t* deviceId) {
    Stop();
    deviceId_ = deviceId ? deviceId : L"";
    sampleRate_ = targetRate;
    { std::lock_guard<std::mutex> lock(poolMx_); pool_.clear(); }
    { std::lock_guard<std::mutex> lock(errorMx_); error_.clear(); }
    startupReady_ = startupOk_ = false;
    running_ = true;
    try { thread_ = std::thread(&WasapiCapture::CaptureLoop, this); }
    catch (...) { running_ = false; SetError("thread", E_OUTOFMEMORY); return false; }
    std::unique_lock<std::mutex> lock(startupMx_);
    startupCv_.wait(lock, [this] { return startupReady_; });
    bool ok = startupOk_;
    lock.unlock();
    if (!ok && thread_.joinable()) thread_.join();
    return ok;
}

void WasapiCapture::Stop(int drainMs) {
    if (drainMs > 0 && running_) Sleep(drainMs);
    running_ = false;
    if (thread_.joinable()) thread_.join();
}

void WasapiCapture::CaptureLoop() {
    HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    IMMDeviceEnumerator* enumerator = nullptr;
    IMMDevice* device = nullptr;
    IAudioClient* client = nullptr;
    IAudioCaptureClient* capture = nullptr;
    WAVEFORMATEX* format = nullptr;
    const SherpaOnnxLinearResampler* resampler = nullptr;
    bool floatingPoint = false;
    const char* step = "COM";
    HRESULT hr = com;
    auto initialize = [&]() -> HRESULT {
        if (FAILED(com)) return com;
        step = "enumerator";
        HRESULT result = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
        if (FAILED(result)) return result;
        if (deviceId_.empty()) {
            step = "default microphone";
            result = enumerator->GetDefaultAudioEndpoint(eCapture, eCommunications, &device);
            if (FAILED(result)) result = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
        } else {
            // Explicit selection must never silently switch to a different microphone.
            step = "selected microphone";
            result = enumerator->GetDevice(deviceId_.c_str(), &device);
            if (SUCCEEDED(result)) {
                DWORD state = 0;
                result = device->GetState(&state);
                if (SUCCEEDED(result) && !(state & DEVICE_STATE_ACTIVE))
                    return AUDCLNT_E_DEVICE_INVALIDATED;
            }
        }
        if (FAILED(result)) return result;
        step = "activate";
        result = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client));
        if (FAILED(result)) return result;
        step = "mix format";
        result = client->GetMixFormat(&format);
        if (FAILED(result)) return result;
        WORD tag = format->wFormatTag;
        if (tag == WAVE_FORMAT_EXTENSIBLE && format->cbSize >= 22) {
            const auto* extended = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(format);
            const GUID pcm = {WAVE_FORMAT_PCM, 0, 0x0010, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}};
            const GUID ieee = {WAVE_FORMAT_IEEE_FLOAT, 0, 0x0010, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}};
            tag = IsEqualGUID(extended->SubFormat, pcm) ? WAVE_FORMAT_PCM
                : IsEqualGUID(extended->SubFormat, ieee) ? WAVE_FORMAT_IEEE_FLOAT : 0;
        }
        floatingPoint = tag == WAVE_FORMAT_IEEE_FLOAT;
        bool validBits = floatingPoint ? (format->wBitsPerSample == 32 || format->wBitsPerSample == 64)
            : (tag == WAVE_FORMAT_PCM && (format->wBitsPerSample == 8 || format->wBitsPerSample == 16 || format->wBitsPerSample == 24 || format->wBitsPerSample == 32));
        if (!validBits || !format->nChannels || !format->nSamplesPerSec
            || format->nBlockAlign < format->nChannels * (format->wBitsPerSample / 8)) return AUDCLNT_E_UNSUPPORTED_FORMAT;
        if (format->nSamplesPerSec != static_cast<DWORD>(sampleRate_)) {
            step = "resampler";
            resampler = SherpaOnnxCreateLinearResampler(format->nSamplesPerSec, sampleRate_, 0, 0);
            if (!resampler) return E_FAIL;
        }
        step = "initialize";
        result = client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 0, 0, format, nullptr);
        if (FAILED(result)) return result;
        step = "capture service";
        result = client->GetService(IID_PPV_ARGS(&capture));
        if (FAILED(result)) return result;
        step = "start";
        return client->Start();
    };
    try { hr = initialize(); }
    catch (...) { hr = E_OUTOFMEMORY; }
    if (FAILED(hr)) { SetError(step, hr); running_ = false; }
    {
        std::lock_guard<std::mutex> lock(startupMx_);
        startupOk_ = SUCCEEDED(hr); startupReady_ = true;
    }
    startupCv_.notify_one();
    DWORD taskIndex = 0;
    HANDLE task = SUCCEEDED(hr) ? AvSetMmThreadCharacteristicsW(L"Audio", &taskIndex) : nullptr;
    auto append = [&](const float* samples, int count) {
        if (samples && count > 0) {
            std::lock_guard<std::mutex> lock(poolMx_);
            pool_.insert(pool_.end(), samples, samples + count);
        }
    };
    try {
        while (running_) {
            UINT32 packets = 0;
            hr = capture->GetNextPacketSize(&packets);
            if (FAILED(hr)) { SetError("packet", hr); break; }
            while (packets && running_) {
                BYTE* data = nullptr; UINT32 frames = 0; DWORD flags = 0;
                hr = capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr);
                if (FAILED(hr)) { SetError("buffer", hr); running_ = false; break; }
                std::vector<float> mono(frames, 0.0f);
                if (data && !(flags & AUDCLNT_BUFFERFLAGS_SILENT)) {
                    const int bytes = format->wBitsPerSample / 8;
                    for (UINT32 i = 0; i < frames; ++i) {
                        double sum = 0;
                        for (WORD ch = 0; ch < format->nChannels; ++ch)
                            sum += CaptureSample(data + i * format->nBlockAlign + ch * bytes, format->wBitsPerSample, floatingPoint);
                        mono[i] = static_cast<float>(sum / format->nChannels);
                    }
                }
                capture->ReleaseBuffer(frames);
                if (resampler) {
                    const auto* output = SherpaOnnxLinearResamplerResample(resampler, mono.data(), static_cast<int>(mono.size()), 0);
                    if (output) { append(output->samples, output->n); SherpaOnnxLinearResamplerResampleFree(output); }
                } else append(mono.data(), static_cast<int>(mono.size()));
                hr = capture->GetNextPacketSize(&packets);
                if (FAILED(hr)) { SetError("packet", hr); running_ = false; break; }
            }
            Sleep(10);
        }
        if (resampler) {
            const auto* output = SherpaOnnxLinearResamplerResample(resampler, nullptr, 0, 1);
            if (output) { append(output->samples, output->n); SherpaOnnxLinearResamplerResampleFree(output); }
        }
    } catch (...) { SetError("capture", E_OUTOFMEMORY); }
    running_ = false;
    // All COM audio objects are started, used and released on this same thread.
    if (capture) capture->Release();
    if (client) { client->Stop(); client->Release(); }
    if (device) device->Release();
    if (enumerator) enumerator->Release();
    if (format) CoTaskMemFree(format);
    if (resampler) SherpaOnnxDestroyLinearResampler(resampler);
    if (task) AvRevertMmThreadCharacteristics(task);
    if (SUCCEEDED(com)) CoUninitialize();
}

int WasapiCapture::PullSamples(std::vector<float>& out) {
    std::lock_guard<std::mutex> lock(poolMx_);
    if (pool_.empty()) return 0;
    out.swap(pool_);
    return static_cast<int>(out.size());
}


// ---------------------------------------------------------------------
// 全局引擎状态
// ---------------------------------------------------------------------
static TriggerQueue g_queue;
static std::mutex g_engineMx;
static const SherpaOnnxKeywordSpotter* g_spotter = nullptr;
static const SherpaOnnxOnlineStream* g_stream = nullptr;
static std::string g_lastError;
static std::atomic<bool> g_enabled{false};
static std::atomic<bool> g_needResetStream{false};
static WasapiCapture g_capture;
static std::thread g_workThread;
static std::atomic<bool> g_workRunning{false};

static std::string g_encoder, g_decoder, g_joiner, g_tokens;
static std::string g_kwSet;   // "|" 分隔的关键词原始集

// 注意：SetErr 必须在调用者已持有 g_engineMx 时调用（非递归锁）。
// 不要在这里内部再加锁，否则同线程重复 lock 一个 std::mutex 会未定义/崩溃。
static void SetErr(const std::string& s) {
    g_lastError = s;
}

// 解码 UTF-8 串开头的一个字符，返回其 Unicode 码点并推进 pos。
// 失败(非法/越界)返回 0。
static unsigned int DecodeUtf8(const std::string& s, size_t& pos) {
    if (pos >= s.size()) return 0;
    unsigned char c = (unsigned char)s[pos];
    unsigned int cp = 0; size_t n = 0;
    if (c < 0x80) { cp = c; n = 1; }
    else if ((c >> 5) == 0x6) { cp = c & 0x1F; n = 2; }
    else if ((c >> 4) == 0xE) { cp = c & 0x0F; n = 3; }
    else if ((c >> 3) == 0x1E) { cp = c & 0x07; n = 4; }
    else return 0;
    if (pos + n > s.size()) return 0;
    for (size_t k = 1; k < n; ++k) {
        unsigned char cc = (unsigned char)s[pos + k];
        if ((cc >> 6) != 0x2) return 0;
        cp = (cp << 6) | (cc & 0x3F);
    }
    pos += n;
    return cp;
}

// 把单个关键词（UTF-8 汉字串）转成 KWS 音素格式 "音素 @词"。
// 若关键词已含 '@'（用户已给 "n ǚ ér @女儿" 音素格式），原样返回。
// 中文逐字查 G2P 内置表；无法编码返回 ""。
static std::string KeywordToPhones(const std::string& kw) {
    if (kw.find('@') != std::string::npos) return kw;   // 已是完整音素格式
    std::string phones;
    size_t pos = 0;
    while (pos < kw.size()) {
        unsigned int cp = DecodeUtf8(kw, pos);
        if (cp == 0) return std::string();
        const char* ph = G2pLookup(cp);
        if (!ph) return std::string();
        if (!phones.empty()) phones += ' ';
        phones += ph;
    }
    if (phones.empty()) return std::string();
    // 格式：音素1 音素2 ... @词 （@ 前必须有空格，sherpa KWS 按空格切 token）
    return phones + " @" + kw;
}

// 把 "关键词列表"（| 分隔，如 "女儿|法国"）转成 KWS 音素格式
// "n ǚ ér @女儿|f ǎ g uó @法国"；sherpa KWS 只需音素空格串，@ 后为命中回显文本。
static std::string BuildKeywordText(const std::string& combined) {
    std::string out;
    size_t start = 0;
    bool first = true;
    while (true) {
        size_t pos = combined.find('|', start);
        std::string kw = combined.substr(start, pos == std::string::npos ? std::string::npos : pos - start);
        // 去首尾空白
        while (!kw.empty() && (kw.front()==' '||kw.front()=='\t'||kw.front()=='\r'||kw.front()=='\n')) kw.erase(0,1);
        while (!kw.empty() && (kw.back()==' '||kw.back()=='\t'||kw.back()=='\r'||kw.back()=='\n')) kw.pop_back();
        if (!kw.empty()) {
            std::string entry = KeywordToPhones(kw);
            if (entry.empty()) {   // 有词编码失败 -> 整体构建失败
                SetErr("关键词含无法识别的字符: " + kw);
                return std::string();
            }
            if (!first) out += '|';
            out += entry;
            first = false;
        }
        if (pos == std::string::npos) break;
        start = pos + 1;
    }
    return out;
}

// 重建 stream（改关键词或首次）
static bool RebuildStreamLocked() {
    if (!g_spotter) return false;
    if (g_stream) {
        SherpaOnnxDestroyOnlineStream(g_stream);
        g_stream = nullptr;
    }
    // WithKeywords 用 "/" 分隔多个关键词
    std::string sep;
    sep.reserve(g_kwSet.size());
    for (char ch : g_kwSet) sep += (ch == '|') ? '/' : ch;
    g_stream = SherpaOnnxCreateKeywordStreamWithKeywords(g_spotter, sep.c_str());
    if (!g_stream) {
        SetErr("创建 KWS 关键词流失败");
        return false;
    }
    // 清空采集缓冲，跳过旧音频
    std::vector<float> dummy;
    g_capture.PullSamples(dummy);
    return true;
}

// 工作线程：采集 + 喂 KWS + 检测
static void WorkLoop() {
    while (g_workRunning) {
        {
            std::lock_guard<std::mutex> lk(g_engineMx);
            // 关键词已变更：在采集线程侧重建 stream（不阻塞调用方，且与解码天然串行）
            if (g_needResetStream.exchange(false)) {
                if (!RebuildStreamLocked()) {
                    // SetErr 已在 RebuildStreamLocked 内设置
                }
            }
            if (g_enabled && g_spotter && g_stream) {
                std::vector<float> samples;
                int n = g_capture.PullSamples(samples);
                if (n > 0) {
                    SherpaOnnxOnlineStreamAcceptWaveform(g_stream, 16000, samples.data(), n);
                }
                // 一次喂完所有可解码的块
                while (SherpaOnnxIsKeywordStreamReady(g_spotter, g_stream)) {
                    SherpaOnnxDecodeKeywordStream(g_spotter, g_stream);
                    const SherpaOnnxKeywordResult* r = SherpaOnnxGetKeywordResult(g_spotter, g_stream);
                    if (r && r->keyword && strlen(r->keyword) > 0) {
                        g_queue.Push(r->keyword);
                        SherpaOnnxResetKeywordStream(g_spotter, g_stream);
                        // 丢弃 reset 后残留的音频缓冲
                        std::vector<float> discard;
                        g_capture.PullSamples(discard);
                    }
                    SherpaOnnxDestroyKeywordResult(r);
                }
            }
        }
        // 锁外 Sleep：缩短持锁窗口，降低与 SetKeywords/Stop 等调用的锁竞争
        std::this_thread::sleep_for(std::chrono::milliseconds(8));
    }
}

// ---------------------------------------------------------------------
// TTS 播放：WASAPI 共享模式渲染
//
// 合成线程只产出 float 采样，重采样成设备速率后塞进队列；本类负责把队列
// 搬进声卡，并在同一线程算播放电平（口型用它开合）。队列里始终是设备速率的
// 单声道采样，所以 Stop 整段丢弃即可，不会留半截重采样状态。
// ---------------------------------------------------------------------
class WasapiRender {
public:
    bool Start(int srcRate);
    void Stop();
    void Push(const float* samples, int count);
    void Clear();
    bool Idle();
    float Level() const { return level_.load(); }
    std::string LastError() { std::lock_guard<std::mutex> lk(mx_); return error_; }
private:
    void Loop();
    void Fail(const char* step, HRESULT hr) {
        char text[160];
        snprintf(text, sizeof(text), "WASAPI %s (0x%08lX)", step, static_cast<unsigned long>(hr));
        std::lock_guard<std::mutex> lk(mx_);
        error_ = text;
    }
    std::atomic<bool> running_{false};
    std::thread thread_;
    std::mutex mx_;
    std::deque<float> queue_;
    const SherpaOnnxLinearResampler* resampler_ = nullptr;
    int srcRate_ = 22050;
    int devRate_ = 0;
    std::atomic<float> level_{0.0f};
    std::atomic<bool> playing_{false};
    std::mutex startupMx_;
    std::condition_variable startupCv_;
    bool startupReady_ = false, startupOk_ = false;
    std::string error_;
};

bool WasapiRender::Start(int srcRate) {
    Stop();
    {
        std::lock_guard<std::mutex> lk(mx_);
        queue_.clear();
        error_.clear();
    }
    level_ = 0.0f;
    playing_ = false;
    srcRate_ = srcRate > 0 ? srcRate : 22050;
    startupReady_ = startupOk_ = false;
    running_ = true;
    try { thread_ = std::thread(&WasapiRender::Loop, this); }
    catch (...) { running_ = false; Fail("thread", E_OUTOFMEMORY); return false; }
    std::unique_lock<std::mutex> lk(startupMx_);
    startupCv_.wait(lk, [this] { return startupReady_; });
    bool ok = startupOk_;
    lk.unlock();
    if (!ok && thread_.joinable()) thread_.join();
    return ok;
}

void WasapiRender::Stop() {
    running_ = false;
    if (thread_.joinable()) thread_.join();
    {
        std::lock_guard<std::mutex> lk(mx_);
        queue_.clear();
    }
    level_ = 0.0f;
    playing_ = false;
}

void WasapiRender::Push(const float* samples, int count) {
    if (!samples || count <= 0) return;
    std::lock_guard<std::mutex> lk(mx_);
    if (!running_) return;
    if (resampler_) {
        // 流式重采样：每块输出长度不定，直接接队尾，块与块之间不会留缝
        const auto* out = SherpaOnnxLinearResamplerResample(resampler_, samples, count, 0);
        if (out) {
            queue_.insert(queue_.end(), out->samples, out->samples + out->n);
            SherpaOnnxLinearResamplerResampleFree(out);
        }
    } else {
        queue_.insert(queue_.end(), samples, samples + count);
    }
    // 上限 30 秒：异常长的文本也不至于把内存吃光
    size_t cap = static_cast<size_t>(devRate_ > 0 ? devRate_ : srcRate_) * 30;
    while (queue_.size() > cap) queue_.pop_front();
}

void WasapiRender::Clear() {
    std::lock_guard<std::mutex> lk(mx_);
    queue_.clear();
    if (resampler_) {
        // 冲掉重采样器内部残留，否则下一句开头会带上一句的尾巴
        const auto* out = SherpaOnnxLinearResamplerResample(resampler_, nullptr, 0, 1);
        if (out) SherpaOnnxLinearResamplerResampleFree(out);
    }
    level_ = 0.0f;
    playing_ = false;
}

bool WasapiRender::Idle() {
    std::lock_guard<std::mutex> lk(mx_);
    return queue_.empty() && !playing_.load();
}

void WasapiRender::Loop() {
    HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    IMMDeviceEnumerator* enumerator = nullptr;
    IMMDevice* device = nullptr;
    IAudioClient* client = nullptr;
    IAudioRenderClient* render = nullptr;
    WAVEFORMATEX* format = nullptr;
    UINT32 bufferFrames = 0;
    bool f32 = false, i16 = false;
    WORD channels = 1;
    const char* step = "COM";
    HRESULT hr = com;
    auto initialize = [&]() -> HRESULT {
        if (FAILED(com)) return com;
        step = "enumerator";
        HRESULT r = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
        if (FAILED(r)) return r;
        step = "default speaker";
        r = enumerator->GetDefaultAudioEndpoint(eRender, eMultimedia, &device);
        if (FAILED(r)) return r;
        step = "activate";
        r = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, reinterpret_cast<void**>(&client));
        if (FAILED(r)) return r;
        step = "mix format";
        r = client->GetMixFormat(&format);
        if (FAILED(r)) return r;
        WORD tag = format->wFormatTag;
        if (tag == WAVE_FORMAT_EXTENSIBLE && format->cbSize >= 22) {
            const auto* extended = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(format);
            const GUID pcm = {WAVE_FORMAT_PCM, 0, 0x0010, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}};
            const GUID ieee = {WAVE_FORMAT_IEEE_FLOAT, 0, 0x0010, {0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71}};
            tag = IsEqualGUID(extended->SubFormat, pcm) ? WAVE_FORMAT_PCM
                : IsEqualGUID(extended->SubFormat, ieee) ? WAVE_FORMAT_IEEE_FLOAT : 0;
        }
        f32 = tag == WAVE_FORMAT_IEEE_FLOAT && format->wBitsPerSample == 32;
        i16 = tag == WAVE_FORMAT_PCM && format->wBitsPerSample == 16;
        if (!format->nChannels || !format->nSamplesPerSec || (!f32 && !i16))
            return AUDCLNT_E_UNSUPPORTED_FORMAT;
        channels = format->nChannels;
        devRate_ = static_cast<int>(format->nSamplesPerSec);
        if (devRate_ != srcRate_) {
            step = "resampler";
            std::lock_guard<std::mutex> lk(mx_);
            resampler_ = SherpaOnnxCreateLinearResampler(srcRate_, devRate_, 0, 0);
            if (!resampler_) return E_FAIL;
        }
        step = "initialize";
        r = client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 0, 0, format, nullptr);
        if (FAILED(r)) return r;
        step = "buffer";
        r = client->GetBufferSize(&bufferFrames);
        if (FAILED(r)) return r;
        step = "render service";
        r = client->GetService(IID_PPV_ARGS(&render));
        if (FAILED(r)) return r;
        step = "start";
        return client->Start();
    };
    try { hr = initialize(); }
    catch (...) { hr = E_OUTOFMEMORY; }
    if (FAILED(hr)) Fail(step, hr);
    {
        std::lock_guard<std::mutex> lk(startupMx_);
        startupOk_ = SUCCEEDED(hr);
        startupReady_ = true;
    }
    startupCv_.notify_one();
    DWORD taskIndex = 0;
    HANDLE task = SUCCEEDED(hr) ? AvSetMmThreadCharacteristicsW(L"Audio", &taskIndex) : nullptr;

    std::vector<float> chunk;
    while (running_ && SUCCEEDED(hr)) {
        UINT32 padding = 0;
        if (FAILED(client->GetCurrentPadding(&padding))) break;
        UINT32 want = bufferFrames - padding;
        if (!want) { Sleep(6); continue; }
        BYTE* buf = nullptr;
        if (FAILED(render->GetBuffer(want, &buf))) { Sleep(6); continue; }
        // 队列不够就补静音：宁可播一段静音，也别让设备断流产生爆音
        chunk.assign(want, 0.0f);
        size_t got = 0;
        {
            std::lock_guard<std::mutex> lk(mx_);
            while (got < want && !queue_.empty()) {
                chunk[got++] = queue_.front();
                queue_.pop_front();
            }
        }
        double sum = 0;
        for (size_t i = 0; i < got; ++i) sum += static_cast<double>(chunk[i]) * chunk[i];
        float rms = got ? static_cast<float>(std::sqrt(sum / got)) : 0.0f;
        level_ = rms * 0.6f + level_.load() * 0.4f;   // 轻平滑，避免口型抖
        playing_ = got > 0;

        if (f32) {
            float* dst = reinterpret_cast<float*>(buf);
            for (UINT32 i = 0; i < want; ++i) {
                float v = chunk[i];
                for (WORD ch = 0; ch < channels; ++ch) dst[i * channels + ch] = v;
            }
        } else {
            int16_t* dst = reinterpret_cast<int16_t*>(buf);
            for (UINT32 i = 0; i < want; ++i) {
                float v = std::max(-1.0f, std::min(1.0f, chunk[i]));
                int16_t s = static_cast<int16_t>(v * 32767.0f);
                for (WORD ch = 0; ch < channels; ++ch) dst[i * channels + ch] = s;
            }
        }
        if (SUCCEEDED(render->ReleaseBuffer(want, 0)))
            g_barge.Render(chunk, devRate_);
        Sleep(8);
    }
    level_ = 0.0f;
    playing_ = false;
    if (render) render->Release();
    if (client) { client->Stop(); client->Release(); }
    if (device) device->Release();
    if (enumerator) enumerator->Release();
    if (format) CoTaskMemFree(format);
    {
        std::lock_guard<std::mutex> lk(mx_);
        if (resampler_) { SherpaOnnxDestroyLinearResampler(resampler_); resampler_ = nullptr; }
    }
    if (task) AvRevertMmThreadCharacteristics(task);
    if (SUCCEEDED(com)) CoUninitialize();
    running_ = false;
}

// ---------------------------------------------------------------------
// TTS 引擎状态：一句话合成一次，按队列顺序播
// ---------------------------------------------------------------------
struct TtsTask {
    std::string text;
    int sid = 0;
    float speed = 1.0f;
};

static const SherpaOnnxOfflineTts* g_tts = nullptr;
static std::mutex g_ttsMx;
static std::mutex g_ttsQMx;
static std::condition_variable g_ttsCv;
static std::deque<TtsTask> g_ttsTasks;
static std::thread g_ttsThread;
static std::atomic<bool> g_ttsRunning{false};
static std::atomic<int> g_ttsBusy{0};          // 合成线程正在跑一段
static std::atomic<int> g_ttsInit{0};          // 0 未开始 1 加载中 2 成功 3 失败
static std::atomic<int> g_ttsRate{0};
static std::atomic<int> g_ttsSpeakers{1};
static std::atomic<unsigned> g_ttsGen{0};      // Stop 时自增，用来丢弃过期的合成结果
static std::string g_ttsError;
static std::mutex g_ttsErrMx;
static WasapiRender g_render;
static std::thread g_ttsInitThread;
static std::atomic<bool> g_ttsInitRunning{false};

static void TtsSetErr(const std::string& s) {
    std::lock_guard<std::mutex> lk(g_ttsErrMx);
    g_ttsError = s;
}

// 去掉首尾空白：空白文本不该走一遍合成（VITS 会产出 0 长度音频，白占队列）。
// 必须留在 extern "C" 之外——返回值是 std::string，按 C 链接要报警告 C4190。
static std::string TrimUtf8(const std::string& s) {
    size_t begin = 0, end = s.size();
    auto blank = [](unsigned char ch) { return ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n'; };
    while (begin < end && blank(static_cast<unsigned char>(s[begin]))) ++begin;
    while (end > begin && blank(static_cast<unsigned char>(s[end - 1]))) --end;
    return s.substr(begin, end - begin);
}

// 增量回调：每合成出一块就塞进播放队列，于是第一块出声不用等整句合成完。
// gen 是本次合成的凭据：期间被 Stop 过（g_ttsGen 变了）就返回 0 让合成提前收尾，
// 已排队的块也由 Tts_Stop 清掉了。
static int32_t TtsProgress(const float* samples, int32_t n, float, void* arg) {
    unsigned gen = *reinterpret_cast<unsigned*>(arg);
    if (gen != g_ttsGen.load()) return 0;
    if (samples && n > 0) g_render.Push(samples, n);
    return 1;
}

static void TtsSynthLoop() {
    while (g_ttsRunning) {
        TtsTask task;
        {
            std::unique_lock<std::mutex> lk(g_ttsQMx);
            if (g_ttsTasks.empty())
                g_ttsCv.wait_for(lk, std::chrono::milliseconds(100),
                                 [] { return !g_ttsTasks.empty() || !g_ttsRunning; });
            if (!g_ttsRunning) break;
            if (g_ttsTasks.empty()) continue;
            task = std::move(g_ttsTasks.front());
            g_ttsTasks.pop_front();
        }
        g_ttsBusy = 1;
        unsigned gen = g_ttsGen.load();
        SherpaOnnxGenerationConfig cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.sid = task.sid;
        cfg.speed = task.speed;
        cfg.silence_scale = 0.2f;   // 句间停顿收短，连着说话才像对话
        const SherpaOnnxGeneratedAudio* audio = nullptr;
        {
            std::lock_guard<std::mutex> lk(g_ttsMx);
            if (g_tts)
                audio = SherpaOnnxOfflineTtsGenerateWithConfig(g_tts, task.text.c_str(), &cfg,
                                                               TtsProgress, &gen);
        }
        if (audio) SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio);
        else TtsSetErr("synthesize failed");
        g_ttsBusy = 0;
    }
}

// 停合成线程 + 停播放 + 释放模型。不碰初始化线程（避免自 join）。
static void TtsShutdown() {
    ++g_ttsGen;              // 先作废进行中的合成，回调会返回 0 让它提前收尾
    g_ttsRunning = false;
    g_ttsCv.notify_all();
    if (g_ttsThread.joinable()) g_ttsThread.join();
    {
        std::lock_guard<std::mutex> lk(g_ttsQMx);
        g_ttsTasks.clear();
    }
    g_ttsBusy = 0;
    g_render.Stop();
    {
        std::lock_guard<std::mutex> lk(g_ttsMx);
        if (g_tts) { SherpaOnnxDestroyOfflineTts(g_tts); g_tts = nullptr; }
    }
    g_ttsRate = 0;
    g_ttsSpeakers = 1;
}

// 加载模型并起线程；失败时把 initState 置 3。调用前必须已 TtsShutdown。
static int TtsStart(const std::string& model, const std::string& tokens, const std::string& lexicon,
                    const std::string& dataDir, const std::string& dictDir, const std::string& ruleFsts,
                    int numThreads) {
    if (model.empty() || tokens.empty()) { g_ttsInit = 3; TtsSetErr("model path empty"); return 0; }
    SherpaOnnxOfflineTtsConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.model.vits.model = model.c_str();
    cfg.model.vits.tokens = tokens.c_str();
    cfg.model.vits.lexicon = lexicon.empty() ? nullptr : lexicon.c_str();
    cfg.model.vits.data_dir = dataDir.empty() ? nullptr : dataDir.c_str();
    cfg.model.vits.dict_dir = dictDir.empty() ? nullptr : dictDir.c_str();
    cfg.model.num_threads = numThreads > 0 ? numThreads : 2;
    cfg.model.provider = "cpu";
    cfg.rule_fsts = ruleFsts.empty() ? nullptr : ruleFsts.c_str();
    cfg.max_num_sentences = 2;
    cfg.silence_scale = 0.2f;

    const SherpaOnnxOfflineTts* tts = nullptr;
    try { tts = SherpaOnnxCreateOfflineTts(&cfg); }
    catch (...) { tts = nullptr; }
    if (!tts) { g_ttsInit = 3; TtsSetErr("SherpaOnnxCreateOfflineTts failed"); return 0; }

    int rate = SherpaOnnxOfflineTtsSampleRate(tts);
    int speakers = SherpaOnnxOfflineTtsNumSpeakers(tts);
    if (!g_render.Start(rate)) {
        SherpaOnnxDestroyOfflineTts(tts);
        g_ttsInit = 3;
        TtsSetErr("audio device: " + g_render.LastError());
        return 0;
    }
    {
        std::lock_guard<std::mutex> lk(g_ttsMx);
        g_tts = tts;
    }
    g_ttsRate = rate;
    g_ttsSpeakers = speakers > 0 ? speakers : 1;
    ++g_ttsGen;
    g_ttsRunning = true;
    try { g_ttsThread = std::thread(TtsSynthLoop); }
    catch (...) {
        g_ttsRunning = false;
        g_render.Stop();
        std::lock_guard<std::mutex> lk(g_ttsMx);
        SherpaOnnxDestroyOfflineTts(g_tts);
        g_tts = nullptr;
        g_ttsInit = 3;
        TtsSetErr("synth thread");
        return 0;
    }
    g_ttsInit = 2;
    TtsSetErr("");
    return 1;
}

// ---------------------------------------------------------------------
// 导出接口
// ---------------------------------------------------------------------
extern "C" {

// ABI 版本。宿主启动时校验：取不到（更旧的 DLL）或数值不符，说明语音组件与本
// 头文件不是一次编译出来的，宁可提示更新，也别让它带着错的假设跑下去。
__declspec(dllexport) int Voice_ApiVersion(void) {
    return VOICE_API_VERSION;
}

__declspec(dllexport) int Voice_Init(const wchar_t* encoder, const wchar_t* decoder,
                                     const wchar_t* joiner, const wchar_t* tokens) {
    std::lock_guard<std::mutex> lk(g_engineMx);
    if (g_spotter) {
        SherpaOnnxDestroyKeywordSpotter(g_spotter);
        g_spotter = nullptr;
    }
    g_encoder = WToUtf8(encoder);
    g_decoder = WToUtf8(decoder);
    g_joiner  = WToUtf8(joiner);
    g_tokens  = WToUtf8(tokens);

    if (g_encoder.empty() || g_decoder.empty() || g_joiner.empty() || g_tokens.empty()) {
        SetErr("模型路径不完整");
        return 0;
    }

    SherpaOnnxKeywordSpotterConfig c;
    memset(&c, 0, sizeof(c));
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    c.model_config.transducer.encoder = g_encoder.c_str();
    c.model_config.transducer.decoder = g_decoder.c_str();
    c.model_config.transducer.joiner  = g_joiner.c_str();
    c.model_config.tokens = g_tokens.c_str();
    c.model_config.provider = "cpu";
    // 唤醒模型常驻监听，单线程避免三个子模型的工作线程在解码间隔空转。
    c.model_config.num_threads = 1;
    c.model_config.modeling_unit = "cjkchar";
    // 短唤醒词首音容易在窄束搜索中被提前淘汰。保留候选，不降低命中阈值。
    c.max_active_paths = 24;
    c.num_trailing_blanks = 1;
    c.keywords_score = 1.0f;        // 与官方默认一致
    c.keywords_threshold = 0.25f;
    // Config 层必须提供非空 keywords_buf 占位（否则 Validate 失败）;
    // 真正的关键词由 CreateKeywordStreamWithKeywords 在每条流上提供。
    static const char placeholder[] = "b ei j ing @beijing";
    c.keywords_buf = placeholder;
    c.keywords_buf_size = (int32_t)(sizeof(placeholder) - 1);

    g_spotter = SherpaOnnxCreateKeywordSpotter(&c);
    fprintf(stderr, "[Voice] CreateKeywordSpotter => %p\n", (void*)g_spotter);
    if (!g_spotter) {
        SetErr("创建 KeywordSpotter 失败（模型加载失败）");
        return 0;
    }
    g_enabled = false;
    g_needResetStream = false;   // 全新初始化，清除挂起的重建标志
    SetErr("");
    fprintf(stderr, "[Voice] Voice_Init OK\n");
    return 1;
}

__declspec(dllexport) int Voice_SetKeywords(const wchar_t* keywords) {
    std::lock_guard<std::mutex> lk(g_engineMx);
    g_kwSet = WToUtf8(keywords);
    if (!g_spotter) return 0;
    if (g_kwSet.empty()) {
        g_enabled = false;
        if (g_stream) { SherpaOnnxDestroyOnlineStream(g_stream); g_stream = nullptr; }
        return 1;
    }
    // 转成 KWS 拼音音素分词格式（内部对纯汉字做 G2P）；Return 以 | 分隔，WithKeywords 用 /
    std::string spaced = BuildKeywordText(g_kwSet);
    if (spaced.empty()) return 0;   // 编码失败（BuildKeywordText 已 SetErr）
    g_kwSet = spaced;
    g_enabled = true;
    // 异步重建：只置标志立即返回（毫秒级重建交给 WorkLoop 在锁内执行），
    // 避免 AHK 主线程 DllCall 期间阻塞 GUI（G2P 转换本身极快，重建 stream 才耗时）。
    g_needResetStream = true;
    return 1;
}

// Voice_SetKeywordsZh：纯汉字语义接口（与 SetKeywords 同实现，BuildKeywordText 内置 G2P）。
// AHK 端用 WStr 传 UTF-16 汉字，DLL 内转 UTF-8 -> 查 G2P 表 -> 拼音音素。
__declspec(dllexport) int Voice_SetKeywordsZh(const wchar_t* keywords) {
    return Voice_SetKeywords(keywords);
}

__declspec(dllexport) int Voice_Start() { return Voice_StartDevice(nullptr); }

__declspec(dllexport) int Voice_StartDevice(const wchar_t* deviceId) {
    std::lock_guard<std::mutex> lk(g_engineMx);
    if (!g_spotter || !g_enabled) return 0;
    if (!g_capture.Start(16000, deviceId)) {
        SetErr(g_capture.LastError());
        return 0;
    }
    if (!g_workRunning) {
        g_workRunning = true;
        g_workThread = std::thread(WorkLoop);
    }
    return 1;
}

__declspec(dllexport) int Voice_IsListening() {
    std::lock_guard<std::mutex> lk(g_engineMx);
    return g_capture.Running() && g_workRunning && g_enabled && (g_stream || g_needResetStream);
}

__declspec(dllexport) int Voice_Stop() {
    {
        std::lock_guard<std::mutex> lk(g_engineMx);
        g_enabled = false;
    }
    if (g_workRunning) {
        g_workRunning = false;
        if (g_workThread.joinable()) g_workThread.join();
    }
    g_capture.Stop();
    return 1;
}

__declspec(dllexport) int Voice_GetTriggered(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    std::string s = g_queue.Pop();
    if (s.empty()) {
        buf[0] = '\0';
        return 0;
    }
    int n = std::min((int)s.size(), bufSize - 1);
    memcpy(buf, s.c_str(), n);
    buf[n] = '\0';
    return 1;
}

__declspec(dllexport) int Voice_GetLastError(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    std::lock_guard<std::mutex> lk(g_engineMx);
    int n = std::min((int)g_lastError.size(), bufSize - 1);
    memcpy(buf, g_lastError.c_str(), n);
    buf[n] = '\0';
    return g_lastError.empty() ? 0 : (int)g_lastError.size();
}

__declspec(dllexport) void Voice_Close() {
    Voice_Stop();
    std::lock_guard<std::mutex> lk(g_engineMx);
    if (g_stream) { SherpaOnnxDestroyOnlineStream(g_stream); g_stream = nullptr; }
    if (g_spotter) { SherpaOnnxDestroyKeywordSpotter(g_spotter); g_spotter = nullptr; }
}

// 离线测试：读取一个 wav 文件，喂给当前关键词语料判断是否命中。
// 供自动化验证使用（不依赖麦克风）。返回 0=无命中, 1=命中;
// 命中时把关键词拷贝到 out（编辑 256 字节）。
__declspec(dllexport) int Voice_TestWav(const wchar_t* wavPath, char* out, int outSize) {
    if (!wavPath || !out || outSize <= 0) return 0;
    out[0] = '\0';
    std::string wp = WToUtf8(wavPath);
    std::lock_guard<std::mutex> lk(g_engineMx);
    if (!g_spotter || g_kwSet.empty()) return 0;

    const SherpaOnnxWave* wave = SherpaOnnxReadWave(wp.c_str());
    if (!wave) return 0;

    // 建一个独立 stream 用于本次测试（用当前关键词语料）
    std::string sep;
    for (char ch : g_kwSet) sep += (ch == '|') ? '/' : ch;
    const SherpaOnnxOnlineStream* s = SherpaOnnxCreateKeywordStreamWithKeywords(g_spotter, sep.c_str());

    int hit = 0;
    if (s) {
        // 按官方 keyword-spotter 循环：分块喂入，每块后解码到 ready 耗尽
        const int kChunk = 4000;   // 0.25 s @16k，与官方示例一致
        int readyCount = 0;
        size_t pos = 0;
        while (pos < (size_t)wave->num_samples) {
            int n = (int)std::min<size_t>((size_t)kChunk, (size_t)(wave->num_samples - pos));
            SherpaOnnxOnlineStreamAcceptWaveform(s, wave->sample_rate, wave->samples + pos, n);
            pos += n;
            while (SherpaOnnxIsKeywordStreamReady(g_spotter, s)) {
                ++readyCount;
                SherpaOnnxDecodeKeywordStream(g_spotter, s);
                const SherpaOnnxKeywordResult* r = SherpaOnnxGetKeywordResult(g_spotter, s);
                if (r && r->keyword && strlen(r->keyword) > 0) {
                    int len = std::min((int)strlen(r->keyword), outSize - 1);
                    memcpy(out, r->keyword, len);
                    out[len] = '\0';
                    hit = 1;
                }
                SherpaOnnxDestroyKeywordResult(r);
                if (hit) break;
            }
            if (hit) break;
        }
        fprintf(stderr, "[TestWav] fed=%d readyCount=%d hit=%d\n", wave->num_samples, readyCount, hit);
        SherpaOnnxDestroyOnlineStream(s);
    }
    SherpaOnnxFreeWave(wave);
    return hit;
}

// ---------------------------------------------------------------------
// STT（离线语音转文字）—— sherpa-onnx OfflineRecognizer + paraformer
// 独立于 KWS：单独的识别器 / 采集实例 / 错误串，状态机 0空闲→1录音→2解码→3完成/4错误。
// 解码在独立线程执行（Stt_End 立即返回），AHK 轮询 Stt_GetState 取结果。
// 注意：解码线程内绝不获取 g_sttMx（Stt_Init/Close 持锁 join 才不会死锁）。
// ---------------------------------------------------------------------
static std::mutex g_sttMx;
static const SherpaOnnxOfflineRecognizer* g_sttRec = nullptr;
static std::string g_sttModel, g_sttTokens;
static std::string g_sttError;
static std::string g_sttResult;
static WasapiCapture g_sttCapture;              // 独立采集实例（WASAPI 共享模式，与 KWS 并存）
static std::thread g_sttThread;
static std::atomic<int> g_sttState{0};          // 0空闲 1录音中 2解码中 3完成 4错误

static void SttSetErr(const std::string& s) { g_sttError = s; }

// 解码线程主体：一次性喂入全部采样并解码（不持锁；结果写回后再置状态保证可见性）
static void SttDecodeThread(const SherpaOnnxOfflineRecognizer* rec, std::vector<float> samples) {
    const SherpaOnnxOfflineStream* s = SherpaOnnxCreateOfflineStream(rec);
    if (!s) {
        SttSetErr("创建离线识别流失败");
        g_sttState = 4;
        return;
    }
    int32_t n = (int32_t)samples.size();
    if (n > 0)
        SherpaOnnxAcceptWaveformOffline(s, 16000, samples.data(), n);
    SherpaOnnxDecodeOfflineStream(rec, s);
    const SherpaOnnxOfflineRecognizerResult* r = SherpaOnnxGetOfflineStreamResult(s);
    if (!r) {
        SherpaOnnxDestroyOfflineStream(s);
        SttSetErr("离线解码失败");
        g_sttState = 4;
        return;
    }
    g_sttResult = (r->text ? r->text : "");
    SttSetErr("");
    SherpaOnnxDestroyOfflineRecognizerResult(r);
    SherpaOnnxDestroyOfflineStream(s);
    g_sttState = 3;
}

// 加载 paraformer 离线模型（model.int8.onnx + tokens.txt）
__declspec(dllexport) int Stt_Init(const wchar_t* model, const wchar_t* tokens) {
    std::lock_guard<std::mutex> lk(g_sttMx);
    g_sttModel  = WToUtf8(model);
    g_sttTokens = WToUtf8(tokens);
    if (g_sttModel.empty() || g_sttTokens.empty()) {
        SttSetErr("模型路径不完整");
        return 0;
    }
    // 若上一段还在解码，先等它落地（避免使用中的识别器被销毁）
    if (g_sttThread.joinable()) g_sttThread.join();
    if (g_sttRec) { SherpaOnnxDestroyOfflineRecognizer(g_sttRec); g_sttRec = nullptr; }
    SherpaOnnxOfflineRecognizerConfig c;
    memset(&c, 0, sizeof(c));
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    c.model_config.paraformer.model = g_sttModel.c_str();
    c.model_config.tokens = g_sttTokens.c_str();
    c.model_config.num_threads = 2;
    c.model_config.provider = "cpu";
    c.decoding_method = "greedy_search";   // paraformer 仅支持 greedy_search
    g_sttRec = SherpaOnnxCreateOfflineRecognizer(&c);
    fprintf(stderr, "[Stt] CreateOfflineRecognizer => %p\n", (void*)g_sttRec);
    if (!g_sttRec) {
        SttSetErr("创建离线识别器失败（模型加载失败）");
        return 0;
    }
    g_sttResult.clear();
    g_sttState = 0;
    SttSetErr("");
    return 1;
}

// 开始录音（丢弃采集缓冲中上一段的残留）
__declspec(dllexport) int Stt_Begin() {
    std::lock_guard<std::mutex> lk(g_sttMx);
    if (!g_sttRec) { SttSetErr("模型未加载"); return 0; }
    if (g_sttState == 1) return 1;
    if (g_sttState == 2) { SttSetErr("正在识别上一段录音，请稍候"); return 0; }
    std::vector<float> discard;
    g_sttCapture.PullSamples(discard);
    g_sttResult.clear();
    if (!g_sttCapture.Start(16000)) {
        SttSetErr(g_sttCapture.LastError());
        return 0;
    }
    g_sttState = 1;
    return 1;
}

// 停止录音并异步开始解码（立即返回；轮询 Stt_GetState）
__declspec(dllexport) int Stt_End() {
    std::lock_guard<std::mutex> lk(g_sttMx);
    if (g_sttState != 1) return 0;
    g_sttCapture.Stop();
    std::vector<float> samples;
    g_sttCapture.PullSamples(samples);
    if (samples.empty()) {
        SttSetErr("未采集到音频");
        g_sttState = 0;
        return 0;
    }
    if (g_sttThread.joinable()) g_sttThread.join();
    g_sttState = 2;
    g_sttThread = std::thread(SttDecodeThread, g_sttRec, std::move(samples));
    return 1;
}

// 停止录音并丢弃（不解码）。解码中则不处理（返回 0，等它自然结束）。
__declspec(dllexport) int Stt_Cancel() {
    std::lock_guard<std::mutex> lk(g_sttMx);
    if (g_sttState != 1) return 0;
    g_sttCapture.Stop();
    std::vector<float> discard;
    g_sttCapture.PullSamples(discard);
    g_sttState = 0;
    return 1;
}

__declspec(dllexport) int Stt_GetState() {
    return g_sttState.load();
}

__declspec(dllexport) int Stt_GetResult(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    if (g_sttState != 3) { buf[0] = '\0'; return 0; }
    int n = std::min((int)g_sttResult.size(), bufSize - 1);
    memcpy(buf, g_sttResult.c_str(), n);
    buf[n] = '\0';
    return 1;
}

__declspec(dllexport) int Stt_GetLastError(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    int n = std::min((int)g_sttError.size(), bufSize - 1);
    memcpy(buf, g_sttError.c_str(), n);
    buf[n] = '\0';
    return g_sttError.empty() ? 0 : (int)g_sttError.size();
}

__declspec(dllexport) void Stt_Close() {
    std::lock_guard<std::mutex> lk(g_sttMx);
    if (g_sttState == 1) {
        g_sttCapture.Stop();
        std::vector<float> discard;
        g_sttCapture.PullSamples(discard);
        g_sttState = 0;
    }
    if (g_sttThread.joinable()) g_sttThread.join();
    if (g_sttRec) { SherpaOnnxDestroyOfflineRecognizer(g_sttRec); g_sttRec = nullptr; }
    g_sttResult.clear();
    SttSetErr("");
}

// 离线测试：读取一个 wav 文件做整段转写（自动化验证用，不依赖麦克风）
__declspec(dllexport) int Stt_TestWav(const wchar_t* wavPath, char* out, int outSize) {
    if (!wavPath || !out || outSize <= 0) return 0;
    out[0] = '\0';
    std::string wp = WToUtf8(wavPath);
    std::lock_guard<std::mutex> lk(g_sttMx);
    if (!g_sttRec) return 0;
    if (g_sttThread.joinable()) g_sttThread.join();
    const SherpaOnnxWave* wave = SherpaOnnxReadWave(wp.c_str());
    if (!wave) return 0;
    const SherpaOnnxOfflineStream* s = SherpaOnnxCreateOfflineStream(g_sttRec);
    int ok = 0;
    if (s) {
        SherpaOnnxAcceptWaveformOffline(s, wave->sample_rate, wave->samples, wave->num_samples);
        SherpaOnnxDecodeOfflineStream(g_sttRec, s);
        const SherpaOnnxOfflineRecognizerResult* r = SherpaOnnxGetOfflineStreamResult(s);
        if (r && r->text) {
            int len = std::min((int)strlen(r->text), outSize - 1);
            memcpy(out, r->text, len);
            out[len] = '\0';
            ok = 1;
        }
        if (r) SherpaOnnxDestroyOfflineRecognizerResult(r);
        SherpaOnnxDestroyOfflineStream(s);
    }
    SherpaOnnxFreeWave(wave);
    return ok;
}

// ---------------------------------------------------------------------
// STT 流式（本地在线识别）—— sherpa-onnx OnlineRecognizer + zipformer2 CTC
// 全程本地推理，不联网。与上面的离线 Stt_* 完全独立：独立识别器/采集实例/状态机。
// 流程：Begin 建流 + 起采集 → AHK 每 ~150ms 调 Poll（喂音频、增量解码、取当前文本）
//      → End 收尾解码；refine!=0 时把整段音频再交给离线 paraformer 精修（two-pass）
// 状态：0空闲 1录音中 2精修中 3完成 4错误
// 注意：精修线程内绝不获取 g_ssMx / g_sttMx，Init/Close 才 join。
// ---------------------------------------------------------------------
static std::mutex g_ssMx;
static const SherpaOnnxOnlineRecognizer* g_ssRec = nullptr;
static const SherpaOnnxOnlineStream* g_ssStream = nullptr;
static std::string g_ssModel, g_ssDec, g_ssJoin, g_ssTokens, g_ssBpe;
static std::string g_ssError;
static std::string g_ssResult;
static std::vector<float> g_ssSamples;      // 整段音频，供精修使用
static WasapiCapture g_ssCapture;           // 独立采集实例（与 KWS / 离线 STT 三者并存）
static std::thread g_ssThread;
static std::atomic<int> g_ssState{0};       // 0空闲 1录音中 2精修中 3完成 4错误
static std::thread g_ssInitThread;          // 后台加载流式模型（SttStream_InitAsync）
static std::atomic<int> g_ssInitState{0};   // 0未开始 1加载中 2成功 3失败

// 解码头程：把「拉采集 → 喂流 → 增量解码 → 取文本」从 AHK 主线程剥离。
// 原先 SttStream_Poll 由 AHK 每 150ms 调用一次，解码（5~15ms）就压在主线程上；
// 现在 Poll 只是一次内存拷贝（微秒级），解码按节拍在 DLL 内完成。
static std::mutex g_ssDecMx;                            // 解码串行：Accept/Drain/TakeText 必须互斥
static std::mutex g_ssResMx;                            // g_ssResult 读写
static std::mutex g_ssDecCvMx;
static std::condition_variable g_ssDecCv;
static std::thread g_ssDecThread;
static std::atomic<bool> g_ssDecRunning{false};
// 收尾前给采集留的时间：设备缓冲 20ms + 采集线程 10ms 拉取间隔，取 40ms 留余量。
// 这段等待放在 End 里，调用方松手就能直接收尾，不用自己掐表等尾音。
static const int SsTailDrainMs = 40;
static std::atomic<int> g_ssDecTickMs{25};              // 解码节拍（毫秒）
// 上一拍已算出的文本。只在变化时才写 g_ssResult：Poll 拿到的内容与本拍一致时
// 调用方本来也不会重绘，省下的是每拍一次 O(文本长度) 的字符串拷贝与结果对象构造。
static std::string g_ssLastText;

static void SsSetErr(const std::string& s) { g_ssError = s; }

static void DirOfUtf8(const std::string& p, std::string& outDir) {
    size_t pos = p.find_last_of("\\/");
    outDir = (pos == std::string::npos) ? std::string() : p.substr(0, pos);
}

static bool FileExistsUtf8(const std::string& p) {
    if (p.empty()) return false;
    DWORD a = GetFileAttributesA(p.c_str());
    return (a != INVALID_FILE_ATTRIBUTES && !(a & FILE_ATTRIBUTE_DIRECTORY));
}

// 自动识别 BPE 词表：tokens.txt 同目录下的 bpe.model / bbpe.model
// （x-asr transducer 用 bpe.model；部分 zipformer2 CTC 用 bbpe.model）
static bool SsDetectBpe(const std::string& tokensPath, std::string& outVocab) {
    std::string dir;
    DirOfUtf8(tokensPath, dir);
    if (dir.empty()) return false;
    for (const char* name : {"bpe.model", "bbpe.model"}) {
        std::string cand = dir + "\\" + name;
        if (FileExistsUtf8(cand)) { outVocab = cand; return true; }
    }
    return false;
}

// 取当前累积文本（结果对象用完即释放）。用出参避免 extern "C" 返回 std::string（C4190）
static void SsTakeText(std::string& outText) {
    outText.clear();
    if (!g_ssRec || !g_ssStream) return;
    const SherpaOnnxOnlineRecognizerResult* r = SherpaOnnxGetOnlineStreamResult(g_ssRec, g_ssStream);
    if (!r) return;
    outText = (r->text ? r->text : "");
    SherpaOnnxDestroyOnlineRecognizerResult(r);
}

// 把就绪的 chunk 全部解码
static void SsDrain() {
    if (!g_ssRec || !g_ssStream) return;
    while (SherpaOnnxIsOnlineStreamReady(g_ssRec, g_ssStream))
        SherpaOnnxDecodeOnlineStream(g_ssRec, g_ssStream);
}

// 精修线程：用离线识别器重识别整段（two-pass 的第二遍）
static void SsRefineThread(std::vector<float> samples) {
    // 直接读 g_sttRec（离线识别器），不持任何锁，避免与 Init/Close 死锁
    if (g_sttRec) {
        const SherpaOnnxOfflineStream* s = SherpaOnnxCreateOfflineStream(g_sttRec);
        if (s) {
            if (!samples.empty())
                SherpaOnnxAcceptWaveformOffline(s, 16000, samples.data(), (int32_t)samples.size());
            SherpaOnnxDecodeOfflineStream(g_sttRec, s);
            const SherpaOnnxOfflineRecognizerResult* r = SherpaOnnxGetOfflineStreamResult(s);
            if (r && r->text && strlen(r->text) > 0) {
                // 与 Poll/GetResult 的读取互斥（AHK 可能同时在取文本）
                std::lock_guard<std::mutex> rk(g_ssResMx);
                g_ssResult = r->text;
            }
            if (r) SherpaOnnxDestroyOfflineRecognizerResult(r);
            SherpaOnnxDestroyOfflineStream(s);
        }
    }
    g_ssState = 3;
}

// 解码线程主循环：按节拍拉采集 → 喂流 → 解码就绪 chunk → 取当前文本。
// 只持有 g_ssDecMx（解码串行）与 g_ssResMx（结果），**绝不拿 g_ssMx**，
// 因此 Begin/End 在持 g_ssMx 时 join 本线程不会死锁。
static void SsDecodeLoop() {
    while (g_ssDecRunning) {
        {
            std::unique_lock<std::mutex> lk(g_ssDecCvMx);
            g_ssDecCv.wait_for(lk, std::chrono::milliseconds(g_ssDecTickMs.load()),
                               [] { return !g_ssDecRunning.load(); });
        }
        if (!g_ssDecRunning) break;
        std::lock_guard<std::mutex> dk(g_ssDecMx);
        if (!g_ssRec || !g_ssStream) continue;
        std::vector<float> chunk;
        g_ssCapture.PullSamples(chunk);
        g_barge.Filter(chunk);
        if (!chunk.empty()) {
            SherpaOnnxOnlineStreamAcceptWaveform(g_ssStream, 16000, chunk.data(), (int32_t)chunk.size());
            g_ssSamples.insert(g_ssSamples.end(), chunk.begin(), chunk.end());
        }
        SsDrain();
        std::string text;
        SsTakeText(text);
        // 节拍缩短到 25ms 后，多数拍其实没有新字（模型 480ms 才吐一次），
        // 比对一下再写：省掉每拍的拷贝与加锁，Poll 侧也只会读到真正的新文本。
        if (text != g_ssLastText) {
            g_ssLastText = text;
            std::lock_guard<std::mutex> rk(g_ssResMx);
            g_ssResult.swap(text);
        }
    }
}

static void SsStartDecode() {
    if (g_ssDecThread.joinable()) g_ssDecThread.join();
    g_ssDecRunning = true;
    g_ssDecThread = std::thread(SsDecodeLoop);
}

// 停解码并等它退出。调用方不得持有 g_ssDecMx（本函数要等它释放）；
// 持 g_ssMx 调用是安全的——解码头程不拿该锁。
static void SsStopDecode() {
    if (!g_ssDecRunning.exchange(false)) {
        if (g_ssDecThread.joinable()) g_ssDecThread.join();
        return;
    }
    { std::lock_guard<std::mutex> lk(g_ssDecCvMx); }
    g_ssDecCv.notify_all();
    if (g_ssDecThread.joinable()) g_ssDecThread.join();
}

// 加载流式模型。两种形态按参数自动判定：
//   · transducer：encoder + decoder + joiner 均非空（如 x-asr zipformer2 transducer）
//   · zipformer2 CTC：decoder/joiner 为空，encoder 即单个 onnx 模型路径
__declspec(dllexport) int SttStream_Init(const wchar_t* encoder, const wchar_t* decoder,
                                        const wchar_t* joiner, const wchar_t* tokens) {
    std::lock_guard<std::mutex> lk(g_ssMx);
    g_ssInitState = 1;
    g_ssModel  = WToUtf8(encoder);
    g_ssDec    = WToUtf8(decoder ? decoder : L"");
    g_ssJoin   = WToUtf8(joiner  ? joiner  : L"");
    g_ssTokens = WToUtf8(tokens);
    if (g_ssModel.empty() || g_ssTokens.empty()) {
        SsSetErr("流式模型路径不完整");
        g_ssInitState = 3;
        return 0;
    }
    bool isTransducer = (!g_ssDec.empty() && !g_ssJoin.empty());
    // 重建识别器/流之前必须停解码线程，否则它会持有即将销毁的指针
    SsStopDecode();
    g_barge.End();
    if (g_ssThread.joinable()) g_ssThread.join();
    if (g_ssStream) { SherpaOnnxDestroyOnlineStream(g_ssStream); g_ssStream = nullptr; }
    if (g_ssRec)    { SherpaOnnxDestroyOnlineRecognizer(g_ssRec); g_ssRec = nullptr; }
    SherpaOnnxOnlineRecognizerConfig c;
    memset(&c, 0, sizeof(c));
    c.feat_config.sample_rate = 16000;
    c.feat_config.feature_dim = 80;
    if (isTransducer) {
        c.model_config.transducer.encoder = g_ssModel.c_str();
        c.model_config.transducer.decoder = g_ssDec.c_str();
        c.model_config.transducer.joiner  = g_ssJoin.c_str();
    } else {
        c.model_config.zipformer2_ctc.model = g_ssModel.c_str();
    }
    c.model_config.tokens   = g_ssTokens.c_str();
    // 解码线程数影响「一个 chunk 从凑满到出字」的那段纯计算时间（实测 2 线程约 35ms）。
    // 按核心数自适应：2~4 线程，取一半核留给界面和其它程序。
    {
        unsigned hw = std::thread::hardware_concurrency();
        int nt = (int)(hw / 2);
        if (nt < 2) nt = 2;
        if (nt > 4) nt = 4;
        c.model_config.num_threads = nt;
    }
    c.model_config.provider = "cpu";
    // 检测到 BPE 词表就显式启用（否则会按 cjkchar 解 tokens，输出乱码）；
    // model_type 留空 → 由 sherpa 依据模型元数据自动判定
    if (SsDetectBpe(g_ssTokens, g_ssBpe)) {
        c.model_config.modeling_unit = "bpe";
        c.model_config.bpe_vocab = g_ssBpe.c_str();
        fprintf(stderr, "[SttStream] modeling_unit=bpe, bpe_vocab=%s\n", g_ssBpe.c_str());
    }
    c.decoding_method  = "greedy_search";
    c.max_active_paths = 4;
    c.enable_endpoint  = 0;                 // 由 AHK 手动控制起止，不做自动断句
    g_ssRec = SherpaOnnxCreateOnlineRecognizer(&c);
    fprintf(stderr, "[SttStream] CreateOnlineRecognizer(%s) => %p\n",
            isTransducer ? "transducer" : "zipformer2_ctc", (void*)g_ssRec);
    if (!g_ssRec) {
        SsSetErr("创建流式识别器失败（模型加载失败）");
        g_ssInitState = 3;
        return 0;
    }
    {
        std::lock_guard<std::mutex> rk(g_ssResMx);
        g_ssResult.clear();
    }
    g_ssSamples.clear();
    g_ssState = 0;
    SsSetErr("");
    g_ssInitState = 2;
    return 1;
}

// 异步加载：起后台线程跑 SttStream_Init，立刻返回；调用方轮询 SttStream_InitState。
// 这样 AHK 单线程不会被模型加载阻塞（首次读 onnx + 建 session 要 1~3 秒）。
// 返回 1：已排队 / 正在加载 / 已就绪；0：参数不完整
__declspec(dllexport) int SttStream_InitAsync(const wchar_t* encoder, const wchar_t* decoder,
                                              const wchar_t* joiner, const wchar_t* tokens) {
    if (!encoder || !tokens) return 0;
    if (encoder[0] == L'\0' || tokens[0] == L'\0') return 0;
    int st = g_ssInitState.load();
    if (st == 1 || st == 2) return 1;   // 已在加载 / 已就绪，不重复排队

    // 线程里要用的路径先拷出来（入参指针在调用返回后不保证有效）
    std::wstring* args = new std::wstring[4];
    args[0] = encoder;
    args[1] = decoder ? decoder : L"";
    args[2] = joiner ? joiner : L"";
    args[3] = tokens;

    if (g_ssInitThread.joinable()) g_ssInitThread.join();
    g_ssInitState = 1;
    g_ssInitThread = std::thread([args]() {
        int r = SttStream_Init(args[0].c_str(), args[1].c_str(), args[2].c_str(), args[3].c_str());
        g_ssInitState = r ? 2 : 3;
        delete[] args;
    });
    return 1;
}

// 后台加载状态：0未开始 1加载中 2成功 3失败
__declspec(dllexport) int SttStream_InitState() {
    return g_ssInitState.load();
}

// 建流 + 起采集；采集就绪后拉起解码线程
static int SsBegin(const wchar_t* vadModel, const wchar_t* deviceId = nullptr) {
    std::lock_guard<std::mutex> lk(g_ssMx);
    if (!g_ssRec) { SsSetErr("流式模型未加载"); return 0; }
    if (g_ssState == 1) return (vadModel || deviceId) ? 0 : 1;
    if (g_ssState == 2) { SsSetErr("正在精修上一段，请稍候"); return 0; }
    // 先停解码线程：下面要换 g_ssStream，不能让它在旧流上继续喂数据
    SsStopDecode();
    g_barge.End();
    if (g_ssThread.joinable()) g_ssThread.join();
    {
        std::lock_guard<std::mutex> dk(g_ssDecMx);
        if (g_ssStream) { SherpaOnnxDestroyOnlineStream(g_ssStream); g_ssStream = nullptr; }
        g_ssStream = SherpaOnnxCreateOnlineStream(g_ssRec);
        if (!g_ssStream) { SsSetErr("创建流式识别流失败"); return 0; }
    }
    std::vector<float> discard;
    g_ssCapture.PullSamples(discard);
    g_ssSamples.clear();
    g_ssLastText.clear();          // 本轮从零开始，别让上一轮的文本挡住首拍写入
    {
        std::lock_guard<std::mutex> rk(g_ssResMx);
        g_ssResult.clear();
    }
    if (vadModel) {
        bool ok = false;
        try { ok = g_barge.Begin(WToUtf8(vadModel)); } catch (...) {}
        if (!ok) {
            g_barge.End();
            SherpaOnnxDestroyOnlineStream(g_ssStream);
            g_ssStream = nullptr;
            SsSetErr("语音打断模型加载失败");
            return 0;
        }
    }
    if (!g_ssCapture.Start(16000, deviceId)) {
        g_barge.End();
        // 起流失败时 client_/dev_ 可能已创建：不 Stop 会一直占着麦克风
        g_ssCapture.Stop();
        std::lock_guard<std::mutex> dk(g_ssDecMx);
        SherpaOnnxDestroyOnlineStream(g_ssStream);
        g_ssStream = nullptr;
        SsSetErr(g_ssCapture.LastError());
        return 0;
    }
    g_ssState = 1;
    SsSetErr("");
    SsStartDecode();
    return 1;
}

__declspec(dllexport) int SttStream_BeginDevice(const wchar_t* deviceId, const wchar_t* vadModel) {
    return SsBegin(vadModel && *vadModel ? vadModel : nullptr, deviceId);
}
__declspec(dllexport) int SttStream_Begin() { return SsBegin(nullptr); }
__declspec(dllexport) int SttStream_BeginBarge(const wchar_t* model) {
    return model && *model ? SsBegin(model) : 0;
}
__declspec(dllexport) int SttStream_BargeState() { return g_barge.State(); }

// 录音中轮询：只回传解码线程已经算好的文本（内存拷贝，微秒级）。
// 解码本身在 SsDecodeLoop 里做——放到 AHK 主线程上会每 150ms 压 5~15ms。
__declspec(dllexport) int SttStream_Poll(char* out, int outSize) {
    if (!out || outSize <= 0) return 0;
    if (g_ssState != 1) { out[0] = '\0'; return 0; }
    std::lock_guard<std::mutex> lk(g_ssResMx);
    int n = std::min((int)g_ssResult.size(), outSize - 1);
    if (n > 0) memcpy(out, g_ssResult.c_str(), n);
    out[n] = '\0';
    return 1;
}

// 停止录音并收尾；refine!=0 且离线模型已加载时，异步精修。
// 返回时本轮文本已经落定（state=3），调用方取 GetResult 直接用即可。
__declspec(dllexport) int SttStream_End(int refine) {
    std::lock_guard<std::mutex> lk(g_ssMx);
    if (g_ssState != 1 || !g_ssRec || !g_ssStream) return 0;
    // 先停解码头程：收尾要独占流，否则它会抢先拉走 tail，并与 InputFinished 竞争
    SsStopDecode();
    g_ssCapture.Stop(SsTailDrainMs);
    std::lock_guard<std::mutex> dk(g_ssDecMx);
    std::vector<float> tail;
    g_ssCapture.PullSamples(tail);
    g_barge.Filter(tail);
    g_barge.End();
    if (!tail.empty()) {
        SherpaOnnxOnlineStreamAcceptWaveform(g_ssStream, 16000, tail.data(), (int32_t)tail.size());
        g_ssSamples.insert(g_ssSamples.end(), tail.begin(), tail.end());
    }
    SherpaOnnxOnlineStreamInputFinished(g_ssStream);
    SsDrain();
    std::string finalText;
    SsTakeText(finalText);
    {
        std::lock_guard<std::mutex> rk(g_ssResMx);
        // 收尾解码偶尔比实时文本短（尾部 chunk 没解全），此时保留更完整的那份
        if (finalText.size() >= g_ssResult.size())
            g_ssResult = finalText;
    }
    if (g_ssSamples.empty()) {
        SsSetErr("未采集到音频");
        g_ssState = 0;
        return 0;
    }
    if (refine && g_sttRec) {
        if (g_ssThread.joinable()) g_ssThread.join();
        g_ssState = 2;
        g_ssThread = std::thread(SsRefineThread, g_ssSamples);
    } else {
        g_ssState = 3;
    }
    return 1;
}

// 停止并丢弃
__declspec(dllexport) int SttStream_Cancel() {
    std::lock_guard<std::mutex> lk(g_ssMx);
    if (g_ssState != 1) return 0;
    SsStopDecode();
    g_barge.End();
    g_ssCapture.Stop();
    std::vector<float> discard;
    g_ssCapture.PullSamples(discard);
    g_ssSamples.clear();
    g_ssLastText.clear();          // 本轮从零开始，别让上一轮的文本挡住首拍写入
    {
        std::lock_guard<std::mutex> rk(g_ssResMx);
        g_ssResult.clear();
    }
    g_ssState = 0;
    return 1;
}

__declspec(dllexport) int SttStream_GetState() {
    return g_ssState.load();
}

__declspec(dllexport) int SttStream_GetResult(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    if (g_ssState != 3 && g_ssState != 1) { buf[0] = '\0'; return 0; }
    std::lock_guard<std::mutex> lk(g_ssResMx);
    int n = std::min((int)g_ssResult.size(), bufSize - 1);
    if (n > 0) memcpy(buf, g_ssResult.c_str(), n);
    buf[n] = '\0';
    return 1;
}

__declspec(dllexport) int SttStream_GetLastError(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    int n = std::min((int)g_ssError.size(), bufSize - 1);
    memcpy(buf, g_ssError.c_str(), n);
    buf[n] = '\0';
    return g_ssError.empty() ? 0 : (int)g_ssError.size();
}

__declspec(dllexport) void SttStream_Close() {
    // 后台加载线程要拿 g_ssMx，必须在加锁前 join，否则死锁
    if (g_ssInitThread.joinable()) g_ssInitThread.join();
    g_ssInitState = 0;
    // 解码线程不拿 g_ssMx，可在锁内 join；必须先停，否则会用到已销毁的流
    SsStopDecode();
    g_barge.End();
    std::lock_guard<std::mutex> lk(g_ssMx);
    if (g_ssState == 1) {
        g_ssCapture.Stop();
        std::vector<float> discard;
        g_ssCapture.PullSamples(discard);
        g_ssState = 0;
    }
    if (g_ssThread.joinable()) g_ssThread.join();
    if (g_ssStream) { SherpaOnnxDestroyOnlineStream(g_ssStream); g_ssStream = nullptr; }
    if (g_ssRec)    { SherpaOnnxDestroyOnlineRecognizer(g_ssRec); g_ssRec = nullptr; }
    {
        std::lock_guard<std::mutex> rk(g_ssResMx);
        g_ssResult.clear();
    }
    g_ssSamples.clear();
    SsSetErr("");
}

// 离线验证：按 100ms 分片喂 wav，模拟实时上屏，最终返回全文（不依赖麦克风）
__declspec(dllexport) int SttStream_TestWav(const wchar_t* wavPath, char* out, int outSize) {
    if (!wavPath || !out || outSize <= 0) return 0;
    out[0] = '\0';
    std::string wp = WToUtf8(wavPath);
    std::lock_guard<std::mutex> lk(g_ssMx);
    if (!g_ssRec) return 0;
    const SherpaOnnxWave* wave = SherpaOnnxReadWave(wp.c_str());
    if (!wave || !wave->samples || wave->num_samples <= 0) {
        if (wave) SherpaOnnxFreeWave(wave);
        return 0;
    }
    const SherpaOnnxOnlineStream* s = SherpaOnnxCreateOnlineStream(g_ssRec);
    if (!s) { SherpaOnnxFreeWave(wave); return 0; }

    const int32_t chunk = (wave->sample_rate > 0 ? wave->sample_rate : 16000) / 10; // 100ms
    int32_t pos = 0;
    while (pos < wave->num_samples) {
        int32_t n = std::min(chunk, wave->num_samples - pos);
        SherpaOnnxOnlineStreamAcceptWaveform(s, wave->sample_rate, wave->samples + pos, n);
        pos += n;
        while (SherpaOnnxIsOnlineStreamReady(g_ssRec, s))
            SherpaOnnxDecodeOnlineStream(g_ssRec, s);
        const SherpaOnnxOnlineRecognizerResult* r = SherpaOnnxGetOnlineStreamResult(g_ssRec, s);
        if (r) {
            fprintf(stderr, "[SttStream] %.2fs => %s\n",
                    (double)pos / (double)wave->sample_rate, r->text ? r->text : "");
            SherpaOnnxDestroyOnlineRecognizerResult(r);
        }
    }
    SherpaOnnxOnlineStreamInputFinished(s);
    while (SherpaOnnxIsOnlineStreamReady(g_ssRec, s))
        SherpaOnnxDecodeOnlineStream(g_ssRec, s);

    int ok = 0;
    const SherpaOnnxOnlineRecognizerResult* r = SherpaOnnxGetOnlineStreamResult(g_ssRec, s);
    if (r && r->text) {
        int len = std::min((int)strlen(r->text), outSize - 1);
        memcpy(out, r->text, len);
        out[len] = '\0';
        ok = 1;
    }
    if (r) SherpaOnnxDestroyOnlineRecognizerResult(r);
    SherpaOnnxDestroyOnlineStream(s);
    SherpaOnnxFreeWave(wave);
    return ok;
}

// ---------------------------------------------------------------------
// TTS 导出
// ---------------------------------------------------------------------

// 去掉首尾空白：空白文本不该走一遍合成（VITS 会产出 0 长度音频，白占队列）
__declspec(dllexport) int Tts_Init(const wchar_t* model, const wchar_t* tokens, const wchar_t* lexicon,
                                   const wchar_t* dataDir, const wchar_t* dictDir, const wchar_t* ruleFsts,
                                   int numThreads) {
    if (g_ttsInitRunning.exchange(true)) return 0;   // 已有一次初始化在跑
    if (g_ttsInitThread.joinable()) g_ttsInitThread.join();
    g_ttsInit = 1;
    TtsShutdown();
    int ok = TtsStart(WToUtf8(model), WToUtf8(tokens), WToUtf8(lexicon),
                      WToUtf8(dataDir), WToUtf8(dictDir), WToUtf8(ruleFsts), numThreads);
    g_ttsInitRunning = false;
    return ok;
}

__declspec(dllexport) int Tts_InitAsync(const wchar_t* model, const wchar_t* tokens, const wchar_t* lexicon,
                                        const wchar_t* dataDir, const wchar_t* dictDir, const wchar_t* ruleFsts,
                                        int numThreads) {
    if (g_ttsInitRunning.exchange(true)) return 0;
    if (g_ttsInitThread.joinable()) g_ttsInitThread.join();   // 上一轮已跑完，回收句柄
    std::string m = WToUtf8(model), tk = WToUtf8(tokens), lx = WToUtf8(lexicon);
    std::string dd = WToUtf8(dataDir), dict = WToUtf8(dictDir), fsts = WToUtf8(ruleFsts);
    g_ttsInit = 1;
    try {
        g_ttsInitThread = std::thread([m, tk, lx, dd, dict, fsts, numThreads] {
            TtsShutdown();
            TtsStart(m, tk, lx, dd, dict, fsts, numThreads);
            g_ttsInitRunning = false;
        });
    } catch (...) {
        g_ttsInitRunning = false;
        g_ttsInit = 3;
        TtsSetErr("init thread");
        return 0;
    }
    return 1;
}

__declspec(dllexport) int Tts_InitState(void) {
    return g_ttsInit.load();
}

__declspec(dllexport) int Tts_Speak(const wchar_t* text, int speakerId, float speed) {
    if (!text) return 0;
    if (g_ttsInit != 2) return 0;
    std::string body = TrimUtf8(WToUtf8(text));
    if (body.empty()) return 0;
    int sid = speakerId > 0 ? speakerId : 0;
    int maxSid = g_ttsSpeakers.load() - 1;
    if (sid > maxSid) sid = maxSid < 0 ? 0 : maxSid;
    float rate = speed > 0 ? speed : 1.0f;
    {
        std::lock_guard<std::mutex> lk(g_ttsQMx);
        // 上限 32 句：连续 Speak 堆积时丢最旧的，宁可少说一句也不让延迟无限涨
        while (g_ttsTasks.size() >= 32) g_ttsTasks.pop_front();
        TtsTask t;
        t.text = std::move(body);
        t.sid = sid;
        t.speed = rate;
        g_ttsTasks.push_back(std::move(t));
    }
    g_ttsCv.notify_all();
    return 1;
}

__declspec(dllexport) void Tts_Stop(void) {
    {
        std::lock_guard<std::mutex> lk(g_ttsQMx);
        g_ttsTasks.clear();
    }
    ++g_ttsGen;              // 让正在合成的那一段跑完后丢弃结果
    g_render.Clear();
    g_ttsCv.notify_all();
}

__declspec(dllexport) int Tts_GetState(void) {
    if (g_ttsInit == 3) return TTS_ERROR;
    if (g_ttsInit != 2) return TTS_IDLE;
    bool queued;
    {
        std::lock_guard<std::mutex> lk(g_ttsQMx);
        queued = !g_ttsTasks.empty();
    }
    if (queued || g_ttsBusy.load() != 0 || !g_render.Idle()) return TTS_SPEAKING;
    return TTS_IDLE;
}

__declspec(dllexport) float Tts_GetLevel(void) {
    return g_render.Level();
}

__declspec(dllexport) int Tts_GetSampleRate(void) {
    return g_ttsRate.load();
}

__declspec(dllexport) int Tts_GetSpeakerCount(void) {
    return g_ttsSpeakers.load();
}

__declspec(dllexport) int Tts_GetLastError(char* buf, int bufSize) {
    if (!buf || bufSize <= 0) return 0;
    buf[0] = '\0';
    std::lock_guard<std::mutex> lk(g_ttsErrMx);
    if (g_ttsError.empty()) return 0;
    int n = std::min(static_cast<int>(g_ttsError.size()), bufSize - 1);
    memcpy(buf, g_ttsError.c_str(), n);
    buf[n] = '\0';
    return static_cast<int>(g_ttsError.size());
}

__declspec(dllexport) int Tts_TestWav(const wchar_t* text, int speakerId, float speed,
                                      const wchar_t* wavPath) {
    if (!text || !wavPath) return 0;
    if (g_ttsInit != 2) return 0;
    std::string body = TrimUtf8(WToUtf8(text));
    std::string path = WToUtf8(wavPath);
    if (body.empty() || path.empty()) return 0;
    int sid = speakerId > 0 ? speakerId : 0;
    int maxSid = g_ttsSpeakers.load() - 1;
    if (sid > maxSid) sid = maxSid < 0 ? 0 : maxSid;
    const SherpaOnnxGeneratedAudio* audio = nullptr;
    {
        SherpaOnnxGenerationConfig cfg;
        memset(&cfg, 0, sizeof(cfg));
        cfg.sid = sid;
        cfg.speed = speed > 0 ? speed : 1.0f;
        cfg.silence_scale = 0.2f;
        std::lock_guard<std::mutex> lk(g_ttsMx);
        if (!g_tts) return 0;
        audio = SherpaOnnxOfflineTtsGenerateWithConfig(g_tts, body.c_str(), &cfg, nullptr, nullptr);
    }
    if (!audio) { TtsSetErr("synthesize failed"); return 0; }
    int ok = SherpaOnnxWriteWave(audio->samples, audio->n, audio->sample_rate, path.c_str()) ? 1 : 0;
    SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio);
    return ok;
}

__declspec(dllexport) void Tts_Close(void) {
    if (g_ttsInitThread.joinable()) g_ttsInitThread.join();
    g_ttsInitRunning = false;
    TtsShutdown();
    g_ttsInit = 0;
    TtsSetErr("");
}

} // extern "C"
