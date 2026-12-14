# LiveSubtitle (TranslationCore)

Windows 平台的即時語音辨識（ASR）與字幕翻譯系統，包含 C++23 核心函式庫（`TranslationCore.dll`）、獨立 Win32 應用程式（`LiveSubtitle.exe`），以及 AutoHotkey v2 懸浮字幕與控制面板前端。

## 目錄結構

- `include/`：對外 C/C++ API 標頭檔。
- `src/`：核心實作，包含：
  - `api/`：DLL 匯出介面（`Exports.cpp`）。
  - `app/`：獨立 Win32 應用程式進入點（`LiveSubtitleMain.cpp`）。
  - `asr/`：基於 `whisper.cpp` 的語音辨識引擎（`WhisperDllAsrEngine.cpp`）。
  - `audio/`：WASAPI 音訊擷取、雙源混音與串流線性重採樣（`WasapiCapture.cpp`、`LinearResampler.h`）。
  - `core/`：翻譯引擎核心調度與生命週期管理（`TranslationEngineCore.cpp`）。
  - `engine/`：翻譯後端實作（`OpenAICompatEngine.cpp` 支援本地 llama.cpp / 雲端 OpenAI 相容介面、`MockTranslationEngine.cpp`）。
  - `pipeline/`：輸入佇列、四優先級分桶翻譯佇列與結果佇列。
  - `notification/`：Win32 視窗訊息通知（`Win32Notifier.cpp`）。
- `tests/`：單元測試與微基準測試（`QueueTests`、`SchedulerTests`、`CancellationTests`、`NotificationTests`、`EngineConfigTests`、`AudioCaptureTests`、`AudioDspTests`、`PerformanceBenchmarks`）。
- `LiveSubtitleDemo.ahk`、`SubtitleOverlay.ahk`、`TranslationCore.ahk`：AutoHotkey v2 即時字幕示範與懸浮視窗模組。
- `OPTIMIZATION_REPORT.md`：效能優化詳細報告與基準測試數據。

## 近期優化重點

1. **WinHTTP 傳輸層重用**：端點解析一次並重用 WinHTTP Session 與 Connection（支援 keep-alive / TLS），同時為每個翻譯請求建立獨立 Request Handle 維持並發能力。
2. **四優先級分桶佇列調度**：以四個 FIFO 分桶取代全佇列掃描，配合讀取索引減少 `vector` 前端刪除開銷，並保留老化（aging）與序號排序語意。
3. **串流音訊重採樣與低複製混音**：跨 WASAPI 封包保留相位與最後取樣點，整數倍率（如 48 kHz → 16 kHz）直接取樣，16 kHz 輸入直接略過重採樣；雙源混音改用讀取索引批次壓縮。
4. **Whisper CPU 並行度調校**：依硬體核心數自動設定 ASR 執行緒數（保留 1 個邏輯處理器，上限 8 執行緒）。
5. **預設模擬引擎重用**：未設定翻譯引擎時重用程序級別的 `MockTranslationEngine`，避免重複配置。

## 建置指南

### 前置需求

- Windows 10 / 11（x64）
- Visual Studio 2022（MSVC，支援 C++23）
- CMake 3.20 或以上
- 外部依賴：`whisper.cpp` 原始碼與編譯產物需位於 `../../Test/whisper_src`（相對於 `Plugins/LiveSubtitle`，即專案根目錄的 `Test/whisper_src/build/src/Release/whisper.lib`）。

### 編譯步驟

在專案根目錄執行：

```powershell
cmake -S Plugins/LiveSubtitle -B Plugins/LiveSubtitle/build -G "Visual Studio 17 2022" -A x64
cmake --build Plugins/LiveSubtitle/build --config Release
```

編譯完成後，主要產物位於 `Plugins/LiveSubtitle/build/Release/`：
- `TranslationCore.dll`
- `LiveSubtitle.exe`
- 各測試與基準測試執行檔

## 測試與基準測試

執行 CTest 測試套件：

```powershell
ctest --test-dir Plugins/LiveSubtitle/build -C Release --output-on-failure
```

> [!NOTE]
> 部分依賴 `TranslationCore.dll` 或外部 `whisper.dll` / `ggml.dll` 的測試執行檔，執行時需確保相關 DLL 位於 `PATH` 或 `build/Release/` 目錄下。

單獨執行平台無關的 DSP 測試與調度器微基準測試：

```powershell
.\Plugins\LiveSubtitle\build\Release\AudioDspTests.exe
.\Plugins\LiveSubtitle\build\Release\PerformanceBenchmarks.exe
```

## 使用方式

- **獨立執行檔**：直接啟動 `Plugins/LiveSubtitle/build/Release/LiveSubtitle.exe`。
- **AutoHotkey v2 示範**：使用 AutoHotkey v2 執行 `Plugins/LiveSubtitle/LiveSubtitleDemo.ahk`，可在控制面板中切換 `Mock`、`Local (llama.cpp)` 或 `Cloud (OpenAI)` 引擎並顯示懸浮字幕。
