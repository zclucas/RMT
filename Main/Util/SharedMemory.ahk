#Requires AutoHotkey v2.0

; 与 LiveSubtitleMain.cpp 的 SubtitleChannel 对齐，时间戳使用 GetTickCount 的低 32 位。
class SubtitleTranslationSlot {
    static Cancel := 16388
    static ReadyAt := 16392
    static DecodeMs := 16396
    static Size := 16400
}

class SharedMemory {
    __New(size, inheritedHandle := 0) {
        this.size := size
        this.ptr := 0
        this.hMap := inheritedHandle
        if (!this.hMap)
            this.hMap := DllCall("CreateFileMappingW"
            , "ptr", -1
            , "ptr", 0
            , "uint", 0x04 ; PAGE_READWRITE
            , "uint", 0
            , "uint", size
            , "ptr", 0
            , "ptr")
        if (!this.hMap)
            throw Error("Failed to create Worker shared memory (Error: " A_LastError ")")
            
        this.ptr := DllCall("MapViewOfFile"
            , "ptr", this.hMap
            , "uint", 0x0006 ; FILE_MAP_READ | FILE_MAP_WRITE
            , "uint", 0
            , "uint", 0
            , "ptr", size
            , "ptr")
        if (!this.ptr)
            throw Error("Failed to map Worker shared memory (Error: " A_LastError ")")
    }

    Close() {
        if (this.ptr) {
            DllCall("UnmapViewOfFile", "ptr", this.ptr)
            this.ptr := 0
        }
        if (this.hMap) {
            DllCall("CloseHandle", "ptr", this.hMap)
            this.hMap := 0
        }
    }

    __Delete() {
        this.Close()
    }
}

; 预览独占通道。请求和结果轮流使用同一文本区，截图紧随其后。
class PreviewOcrChannel extends SharedMemory {
    static Settings := ["Lang", "OCRTypeValue", "OcrLayout", "RapidOcrModel", "WindowsOcrLanguage", "TesseractOcrLanguage"]
    static Capacity := 1024 * 1024
    static Request := 1, Ready := 2, Failed := 3

    __New(bytes, mapping := 0) {
        if (bytes < 0 || bytes > 0xFFFFFFFF - 8 - 2 * PreviewOcrChannel.Capacity)
            throw OSError(8)
        super.__New(8 + 2 * PreviewOcrChannel.Capacity + bytes, mapping)
        this.bytes := bytes
        this.pixels := this.ptr + 8 + 2 * PreviewOcrChannel.Capacity
    }

    State => NumGet(this.ptr, "Int")

    Send(state, text) {
        if (StrLen(text) >= PreviewOcrChannel.Capacity)
            throw OSError(122)
        StrPut(text, this.ptr + 8, PreviewOcrChannel.Capacity, "UTF-16")
        NumPut("Int", state, this.ptr)
    }

    Read() => StrGet(this.ptr + 8, PreviewOcrChannel.Capacity, "UTF-16")
}
