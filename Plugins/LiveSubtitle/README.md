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

RMT 預設使用 Plugins/Voice 的 sherpa-onnx 原生串流識別。字幕設定的「識別語言」決定模型，預設跟隨介面語言，無對應模型時使用中英混合。系統聲音、麥克風與混音都以 16 kHz 單聲道連續送入識別器。原文隨中間結果更新，本機可預譯，遠端只送定稿。分句依近期文字增速、標點與停頓調整，慢段短詞延後收句，快段優先在子句或詞間切分。翻譯忙碌時最多保留三句待譯定稿。需要其他語言時可選 Whisper Base。

原文和譯文分區更新，原文不等待翻譯。兩行譯文依句子交替使用，同句的預覽與定稿留在同一行，下一句譯文開始輸出時才切換到另一行。深色為目前譯文，淺色保留上一句。譯文直接追加新詞，改寫時等當次結果完整再替換。長句離開後，視窗會在內容穩定約 2.2 秒後收回多餘留白。滾輪向上回看定稿，向下回到即時字幕。

啟動時本機翻譯先執行短句暖機，已有請求時直接處理。流式原文達兩個 UTF-16 單元即可預譯，新內容取代過期預覽時會在生成回呼中取消。啟用系統日誌的資訊級別後，可按 LiveSubtitle 查看載入、暖機及抽樣耗時。解碼只計單次模型推理，排隊從識別結果產生算到翻譯進程取件，首字從取件算到首個輸出，無串流時使用完成耗時。統計不含字幕內容。

編譯 LiveSubtitle 時指定 `-DSHERPA_INCLUDE_DIR=<sherpa-onnx v1.13.6 SDK 的 include 目錄>`。執行時按架構載入 Voice 目錄的 DLL。

選用 Whisper Base 時，若使用本機翻譯，會加上 `--stream`。連續語音約 1.1 秒後，Whisper 每段最多提前辨識一次。短於四個 UTF-16 單元的預覽會略過，語音結束後仍辨識整段。Index-Translate 透過 `Translate_SetProgress` 回傳已生成的完整前綴，視窗就地更新，只將定稿寫入歷史。預覽可能隨語境改變，也會增加本機推理負擔。遠端 AI 只送定稿，切換回本機後請重新開啟字幕以啟用預覽。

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

在 RMT 的「設定 → 翻譯」選好模型、裝置、目標語言與術語表。即時字幕使用同一組設定，每段重新讀取。選擇 AI 通道時，辨識出的文字會傳給已配置的 AI 服務。字幕本身只設定聲音來源和字級。

RMT 透過內部參數 `--rmt` 傳入匿名共享記憶體和父程序控制代碼。LiveSubtitle.exe 負責採音、Whisper 辨識和顯示，Work.exe 的字幕程序呼叫翻譯模組。兩者分開載入各自的 ggml 函式庫，啟動參數不含金鑰。採音時同步預載本機翻譯模型，遠端 AI 僅在有原文時才發送請求。一般停頓 220 毫秒斷句，短句等待 330 毫秒，連續語音最長每 2.6 秒送辨識。辨識落後時只保留最近兩段待辨識音訊，翻譯落後時保留正在翻譯的一句和最新待譯原文。以下獨立測試方式不讀取 RMT 設定。


- **獨立執行檔**：直接啟動 `Plugins/LiveSubtitle/build/Release/LiveSubtitle.exe`。
- **AutoHotkey v2 示範**：使用 AutoHotkey v2 執行 `Plugins/LiveSubtitle/LiveSubtitleDemo.ahk`，可在控制面板中切換 `Mock`、`Local (llama.cpp)` 或 `Cloud (OpenAI)` 引擎並顯示懸浮字幕。

## 第三方授權

<!-- RMT-LIVE-NOTICES -->
```text
whisper.cpp 1.9.6-dev / ggml 1.2.0
whisper.dll, ggml.dll, ggml-base.dll, ggml-cpu.dll (x86, x64)
https://github.com/ggml-org/whisper.cpp/tree/c331e9ca30b539cb5104150cabd654b6d6cd011c

MIT License

Copyright (c) 2023-2026 The ggml authors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
