#Requires AutoHotkey v2.0
#Include ..\..\TranslationCore.ahk

; Minimal AHK v2 integration demo for TranslationCore.dll
global WM_TC_RESULT := 0x8000 + 101
global tc := TranslationCoreClient()

demoGui := Gui("+Resize", "TranslationCore AHK v2 Demo")
logEdit := demoGui.AddEdit("w480 h260 ReadOnly")
demoGui.Show()

rc := tc.Initialize()
AppendLog("TC_Initialize -> " rc)
rc := tc.RegisterNotifier(demoGui.Hwnd, WM_TC_RESULT, OnTranslationResult)
AppendLog("TC_RegisterNotifier -> " rc)

request := tc.Submit("こんにちは世界", TranslationCoreClient.PRIORITY_P0, "ahk_demo", "ja", "zh-TW")
AppendLog("TC_Submit -> " request.status " (id=" request.requestId ")")
demoGui.OnEvent("Close", (*) => CleanupAndExit())

OnTranslationResult(item) {
    AppendLog("Result id=" item.requestId " status=" item.status " -> " item.translatedText)
}

AppendLog(line) {
    logEdit.Value .= line "`r`n"
}

CleanupAndExit() {
    tc.Shutdown()
    ExitApp()
}
