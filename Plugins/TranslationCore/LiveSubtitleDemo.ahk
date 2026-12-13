#Requires AutoHotkey v2.0
#SingleInstance Force

#Include TranslationCore.ahk
#Include SubtitleOverlay.ahk

; ============================================================================
; LiveSubtitleDemo.ahk - Standalone demo for TranslationCore + SubtitleOverlay
; ============================================================================

WM_TC_RESULT := 0x0465 ; WM_USER + 101

tc := TranslationCoreClient()
initStatus := tc.Initialize()
if (initStatus != TranslationCoreClient.STATUS_OK && initStatus != TranslationCoreClient.STATUS_ALREADY_INITIALIZED) {
    MsgBox("TranslationCore 初始化失敗: " TranslationCoreClient.StatusText(initStatus))
    ExitApp()
}

overlay := SubtitleOverlay(700, 136, 16)
overlay.Show()

; Track source text by requestId for display
pendingSources := Map()
streamTimerRunning := false
streamIndex := 0
streamSamples := [
    {text: "こんにちは、今日の配信へようこそ！", lang: "ja", prio: TranslationCoreClient.PRIORITY_P1},
    {text: "まずは設定を確認しましょう。", lang: "ja", prio: TranslationCoreClient.PRIORITY_P3},
    {text: "次のステージに進みます。", lang: "ja", prio: TranslationCoreClient.PRIORITY_P3},
    {text: "Wait a second, let's check the audio levels.", lang: "en", prio: TranslationCoreClient.PRIORITY_P1},
    {text: "ここはとても大切なポイントです。", lang: "ja", prio: TranslationCoreClient.PRIORITY_P3}
]

; Build Control Panel GUI
ctrlGui := Gui("+Resize", "TranslationCore 即時字幕示範")
ctrlGui.SetFont("s10", "Microsoft YaHei UI")
ctrlGui.MarginX := 14
ctrlGui.MarginY := 12

; Engine Configuration Section
ctrlGui.AddGroupBox("w520 h148", "引擎設定 (Mock / llama.cpp / OpenAI)")
ctrlGui.AddText("xp+12 yp+26 w70", "引擎類型")
ddlEngine := ctrlGui.AddDropDownList("x+6 yp-3 w150 Choose1", ["Mock (模擬)", "Local (llama.cpp)", "Cloud (OpenAI)"])
ctrlGui.AddText("x+14 yp+3 w50", "模型")
edtModel := ctrlGui.AddEdit("x+6 yp-3 w180", "")

ctrlGui.AddText("x26 yp+34 w70", "Endpoint")
edtEndpoint := ctrlGui.AddEdit("x+6 yp-3 w400", "http://127.0.0.1:8080/v1/chat/completions")

ctrlGui.AddText("x26 yp+34 w70", "API Key")
edtApiKey := ctrlGui.AddEdit("x+6 yp-3 w290 Password", "")
btnApplyEngine := ctrlGui.AddButton("x+10 yp-1 w100 h26", "套用引擎")

; Manual Submit (P0)
ctrlGui.AddGroupBox("x14 y+20 w520 h78", "手動輸入句子 (P0 最高優先級)")
edtManual := ctrlGui.AddEdit("xp+12 yp+28 w390", "おはようございます！今日もよろしくお願いします。")
btnSubmitP0 := ctrlGui.AddButton("x+10 yp-1 w96 h26 Default", "送出 (P0)")

; Streaming & Overlay Controls
ctrlGui.AddGroupBox("x14 y+22 w520 h74", "模擬串流與懸浮字幕控制")
btnStream := ctrlGui.AddButton("xp+12 yp+28 w110 h28", "開始模擬串流")
btnToggleOverlay := ctrlGui.AddButton("x+8 yp w96 h28", "隱藏字幕")
btnClickThrough := ctrlGui.AddButton("x+8 yp w108 h28", "切換穿透 (F8)")
btnFontDown := ctrlGui.AddButton("x+8 yp w42 h28", "A-")
btnFontUp := ctrlGui.AddButton("x+4 yp w42 h28", "A+")
btnClear := ctrlGui.AddButton("x+8 yp w64 h28", "清空")

; Status Log
txtStatus := ctrlGui.AddText("x14 y+14 w520 h22 c4B5563", "就緒：已註冊 Hybrid 通知 (HWND=" ctrlGui.Hwnd ")")

; Register Hybrid Notifier
tc.RegisterNotifier(ctrlGui.Hwnd, WM_TC_RESULT, OnTranslationResult)

; Wire Events
ddlEngine.OnEvent("Change", OnEngineTypeChanged)
btnApplyEngine.OnEvent("Click", ApplyEngineConfig)
btnSubmitP0.OnEvent("Click", SubmitManualP0)
btnStream.OnEvent("Click", ToggleStream)
btnToggleOverlay.OnEvent("Click", ToggleOverlayVisible)
btnClickThrough.OnEvent("Click", (*) => ToggleClickThrough())
btnFontDown.OnEvent("Click", (*) => overlay.DecreaseFontSize(2))
btnFontUp.OnEvent("Click", (*) => overlay.IncreaseFontSize(2))
btnClear.OnEvent("Click", (*) => overlay.Clear())
ctrlGui.OnEvent("Close", (*) => CleanupAndExit())

F8::ToggleClickThrough()

ctrlGui.Show("w548")
return

; ============================================================================
; Event Handlers
; ============================================================================

OnEngineTypeChanged(*) {
    switch ddlEngine.Value {
        case 1:
            edtEndpoint.Value := ""
            edtModel.Value := ""
        case 2:
            edtEndpoint.Value := "http://127.0.0.1:8080/v1/chat/completions"
            if (edtModel.Value = "") {
                edtModel.Value := "qwen2.5-0.5b-instruct"
            }
        case 3:
            edtEndpoint.Value := "https://api.openai.com/v1/chat/completions"
            if (edtModel.Value = "") {
                edtModel.Value := "gpt-4o-mini"
            }
    }
}

ApplyEngineConfig(*) {
    engineType := ddlEngine.Value - 1
    status := tc.ConfigureEngine(engineType, Trim(edtEndpoint.Value), Trim(edtApiKey.Value), Trim(edtModel.Value), 30000)
    txtStatus.Value := "引擎設定結果: " TranslationCoreClient.StatusText(status)
}

SubmitManualP0(*) {
    text := Trim(edtManual.Value)
    if (text = "") {
        return
    }
    res := tc.Submit(text, TranslationCoreClient.PRIORITY_P0, "demo-manual", "ja", "zh-TW", TranslationCoreClient.FLAG_HIGH_URGENCY)
    if (res.status = TranslationCoreClient.STATUS_OK) {
        pendingSources[res.requestId] := text
        txtStatus.Value := "已送出 P0 請求 #" res.requestId
    } else {
        txtStatus.Value := "送出失敗: " TranslationCoreClient.StatusText(res.status)
    }
}

ToggleStream(*) {
    global streamTimerRunning
    streamTimerRunning := !streamTimerRunning
    if (streamTimerRunning) {
        btnStream.Text := "停止模擬串流"
        SetTimer(PushStreamSample, 1800)
        PushStreamSample()
    } else {
        btnStream.Text := "開始模擬串流"
        SetTimer(PushStreamSample, 0)
    }
}

PushStreamSample() {
    global streamIndex, streamSamples, pendingSources
    streamIndex := Mod(streamIndex, streamSamples.Length) + 1
    sample := streamSamples[streamIndex]
    res := tc.Submit(sample.text, sample.prio, "demo-stream", sample.lang, "zh-TW")
    if (res.status = TranslationCoreClient.STATUS_OK) {
        pendingSources[res.requestId] := sample.text
        txtStatus.Value := "串流送出 P" sample.prio " #" res.requestId
    } else {
        txtStatus.Value := "串流送出略過: " TranslationCoreClient.StatusText(res.status)
    }
}

OnTranslationResult(result) {
    global pendingSources
    srcText := pendingSources.Has(result.requestId) ? pendingSources[result.requestId] : ""
    if (pendingSources.Has(result.requestId)) {
        pendingSources.Delete(result.requestId)
    }

    if (result.status = TranslationCoreClient.STATUS_OK) {
        overlay.AddSubtitle(result.translatedText, srcText)
        txtStatus.Value := "收到翻譯 #" result.requestId " (ctx=" result.contextCount ")"
    } else {
        txtStatus.Value := "翻譯失敗 #" result.requestId ": " TranslationCoreClient.StatusText(result.status)
    }
}

ToggleOverlayVisible(*) {
    static visible := true
    visible := !visible
    if (visible) {
        overlay.Show()
        btnToggleOverlay.Text := "隱藏字幕"
    } else {
        overlay.Hide()
        btnToggleOverlay.Text := "顯示字幕"
    }
}

ToggleClickThrough() {
    isThrough := overlay.ToggleClickThrough()
    txtStatus.Value := "滑鼠穿透: " (isThrough ? "開啟" : "關閉")
}

CleanupAndExit() {
    SetTimer(PushStreamSample, 0)
    overlay.Destroy()
    tc.Shutdown()
    ExitApp()
}
