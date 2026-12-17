#Requires AutoHotkey v2.0
#Include ..\..\..\..\Main\Shared\Paths.ahk

; Minimal AHK v2 integration demo for TranslationCore.dll
global WM_TC_RESULT := 0x8000 + 101
global hDll := DllCall("LoadLibrary", "Str", RmtPaths.Full(RmtPaths.Script("..\..\bin\TranslationCore.dll")), "Ptr")
if !hDll {
    MsgBox("Failed to load TranslationCore.dll")
    ExitApp()
}

demoGui := Gui("+Resize", "TranslationCore AHK v2 Demo")
logEdit := demoGui.AddEdit("w480 h260 ReadOnly")
demoGui.Show()

OnMessage(WM_TC_RESULT, OnTranslationResult)

; Initialize with default config (nullptr)
rc := DllCall("TranslationCore\TC_Initialize", "Ptr", 0, "Int")
AppendLog("TC_Initialize -> " rc)

; Register HWND notifier
rc := DllCall("TranslationCore\TC_RegisterNotifier", "Ptr", demoGui.Hwnd, "UInt", WM_TC_RESULT, "Int")
AppendLog("TC_RegisterNotifier -> " rc)

; Build TC_Request (x64 layout: 4+4+8+4+4 + 4*8 = 56 bytes on 64-bit)
req := Buffer(56, 0)
srcId := "ahk_demo"
srcText := "こんにちは世界"
srcLang := "ja"
tgtLang := "zh-TW"

NumPut("UInt", 56, req, 0)                  ; struct_size
NumPut("UInt", 1, req, 4)                   ; abi_version
NumPut("UInt64", 0, req, 8)                 ; request_id (auto)
NumPut("UInt", 0, req, 16)                  ; priority (P0)
NumPut("UInt", 0, req, 20)                  ; flags
NumPut("Ptr", StrPtr(srcId), req, 24)       ; source_id
NumPut("Ptr", StrPtr(srcText), req, 32)     ; source_text
NumPut("Ptr", StrPtr(srcLang), req, 40)     ; source_lang
NumPut("Ptr", StrPtr(tgtLang), req, 48)     ; target_lang

reqId := 0
rc := DllCall("TranslationCore\TC_Submit", "Ptr", req.Ptr, "UInt64*", &reqId, "Int")
AppendLog("TC_Submit -> " rc " (id=" reqId ")")

demoGui.OnEvent("Close", (*) => CleanupAndExit())

OnTranslationResult(wParam, lParam, msg, hwnd) {
    static maxBatch := 8
    static resSize := 4128 ; 4+4+8+4+4 + (2048*2) + 4 + 4(pad)
    results := Buffer(resSize * maxBatch, 0)
    outCount := 0

    rc := DllCall("TranslationCore\TC_PollResult", "Ptr", results.Ptr, "UInt", maxBatch, "UInt*", &outCount, "Int")
    if (rc = 0 && outCount > 0) {
        Loop outCount {
            offset := (A_Index - 1) * resSize
            id := NumGet(results, offset + 8, "UInt64")
            status := NumGet(results, offset + 16, "Int")
            text := StrGet(results.Ptr + offset + 24, 2048, "UTF-16")
            AppendLog("Result id=" id " status=" status " -> " text)
        }
    }
}

AppendLog(line) {
    logEdit.Value .= line "`r`n"
}

CleanupAndExit() {
    DllCall("TranslationCore\TC_UnregisterNotifier", "Int")
    DllCall("TranslationCore\TC_Shutdown", "Int")
    ExitApp()
}
