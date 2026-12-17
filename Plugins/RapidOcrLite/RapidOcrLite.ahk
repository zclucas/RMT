#Include ..\..\Main\Shared\Paths.ahk
/************************************************************************
 * @description [RapidOCRLite](https://github.com/RapidAI/RapidOCRLite)
 * Lightweight in-process OCR library with C ABI (PP-OCRv6 / ONNX)
 * @license Apache-2.0
 ***********************************************************************/

class RapidOcrLite {
    ptr := 0
    _rgbBuf := 0
    _imgBuf := 0
    _resBuf := 0
    static dllModule := 0
    static instanceCount := 0
    static _bgra2rgbPtr := 0

    __New(path, mode := 1, model := "tiny") {
        this.root := path
        this.model := model
        if (model != "tiny" && model != "small" && model != "medium")
            throw ValueError("Invalid RapidOCR model: " model)
        modelDire := model == "tiny" ? "ch_models" : "models\" model
        modelsDir := RmtPaths.Join(path, "Plugins\RapidOcr\" modelDire "\")
        dllpath := RmtPaths.Join(path, "Plugins\RapidOcrLite\" (A_PtrSize * 8) "bit\rapidocrlite.dll")

        if (!RapidOcrLite.dllModule) {
            RapidOcrLite.dllModule := DllCall('LoadLibraryEx', 'str', dllpath, 'ptr', 0, 'uint', 8, 'ptr')
            if (!RapidOcrLite.dllModule)
                throw Error(Format("RapidOCRLite 插件加载失败（{} 位，错误码 {}）：{}", A_PtrSize * 8, A_LastError, dllpath))
        }

        if !FileExist(modelsDir)
            throw TargetError('Model directory does not exist: "' modelsDir '"')

        det_model := rec_model := keys_dict := ''
        loop files modelsDir '*.txt' {
            if A_LoopFileName ~= 'i)_(keys|dict)[_.]' {
                keys_dict := A_LoopFileFullPath
                break
            }
        }
        loop files modelsDir '*.onnx' {
            if RegExMatch(A_LoopFileName, 'i)_(det|rec)[_.]', &m) && !%m[1]%_model
                %m[1]%_model := A_LoopFileFullPath
        } until det_model && rec_model

        for k in ['keys_dict', 'det_model', 'rec_model'] {
            if !%k%
                throw ValueError('No value is specified: ' k)
            if !FileExist(%k%)
                throw TargetError('File "' k '" does not exist')
        }

        opts := Buffer(A_PtrSize == 8 ? 168 : 160, 0)
        DllCall('rapidocrlite\rpocr_options_init_ex', 'ptr', opts, 'uptr', opts.Size, 'Cdecl')
        NumPut('int', 1, opts, 124) ; rec_fast_mode = 1
        NumPut('int', 0, opts, 132) ; use_cls = 0

        this.ptr := DllCall('rapidocrlite\rpocr_create',
            'ptr', RapidOcrLite._ToUtf8(det_model),
            'ptr', RapidOcrLite._ToUtf8(rec_model),
            'ptr', RapidOcrLite._ToUtf8(keys_dict),
            'ptr', opts, 'Cdecl Ptr')
        if (!this.ptr) {
            err := RapidOcrLite._GetLastError()
            throw Error("RapidOCRLite 模型初始化失败：" (err != "" ? err : "请检查模型文件和可用内存。"))
        }
        RapidOcrLite.instanceCount++
    }

    __Delete() {
        try this.Destroy()
    }

    Destroy() {
        if (this.ptr) {
            ptr := this.ptr
            this.ptr := 0
            try DllCall('rapidocrlite\rpocr_destroy', 'ptr', ptr, 'Cdecl')
            finally {
                RapidOcrLite.instanceCount--
                if (RapidOcrLite.instanceCount <= 0 && RapidOcrLite.dllModule) {
                    DllCall('FreeLibrary', 'ptr', RapidOcrLite.dllModule)
                    RapidOcrLite.dllModule := 0
                    RapidOcrLite.instanceCount := 0
                }
            }
        }
    }

    static _ToUtf8(str) {
        buf := Buffer(StrPut(str, 'utf-8'))
        StrPut(str, buf, 'utf-8')
        return buf
    }

    static _GetLastError() {
        p := DllCall('rapidocrlite\rpocr_last_error', 'Cdecl Ptr')
        return p ? StrGet(p, 'utf-8') : ''
    }

    static _GetBgra2Rgb() {
        if (RapidOcrLite._bgra2rgbPtr)
            return RapidOcrLite._bgra2rgbPtr
        b64 := A_PtrSize == 8
            ? "V1ZTRYXJSInTRInCfiaLdCRASWPARTHbTI0EhQAAAABOjRQBhdJ/GEGDwwFJAfJFOdl18FteX8MPH4QAAAAAAI1C/0iNfEADDx+EAAAAAABMidBIidpMKcBmDx9EAABmZi4PH4QAAAAAAGZmLg8fhAAAAAAAZmYuDx+EAAAAAAAPtghIg8AESIPCA4hK/Q+2SP2ISv4Ptkj+iEr/TDnQdd9Bg8MBSAH7SQHyRTnZdaBbXl/DkJCQkJCQkJCQkJCQ"
            : "g+wUiXwkDIt8JCSLRCQci1QkIIX/fiWJdCQIi3QkGIlcJAQx24XSfx+DwwEDdCQoOd918YtcJASLdCQIi3wkDIPEFMONdCYAiWwkEI0sUpCNDCiJ8okcJC6NtCYAAAAAD7Yag8ADg8IEiFj9D7Za/YhY/g+2Wv6IWP85yHXiixwkA3QkKIPDATn7dcSLXCQEi3QkCItsJBCLfCQMg8QUww=="
        size := 0
        DllCall('crypt32\CryptStringToBinaryW', 'wstr', b64, 'uint', 0, 'uint', 1, 'ptr', 0, 'uint*', &size, 'ptr', 0, 'ptr', 0)
        ptr := DllCall('VirtualAlloc', 'ptr', 0, 'uptr', size, 'uint', 0x3000, 'uint', 0x40, 'ptr')
        if (!ptr)
            throw Error("VirtualAlloc failed for bgra_to_rgb MCode")
        DllCall('crypt32\CryptStringToBinaryW', 'wstr', b64, 'uint', 0, 'uint', 1, 'ptr', ptr, 'uint*', &size, 'ptr', 0, 'ptr', 0)
        RapidOcrLite._bgra2rgbPtr := ptr
        return ptr
    }

    ; `struct BITMAP_DATA { void *bits; uint pitch; int width, height, bytespixel; };`
    ocr_from_bitmapdata(data, param := 0, allresult := false) {
        bits := NumGet(data, 0, 'ptr')
        pitch := NumGet(data, A_PtrSize, 'uint')
        width := NumGet(data, A_PtrSize + 4, 'int')
        height := NumGet(data, A_PtrSize + 8, 'int')
        bytespixel := NumGet(data, A_PtrSize + 12, 'int')

        if (width <= 0 || height <= 0 || !bits)
            throw ValueError("Invalid BITMAP_DATA")

        rgbPtr := bits
        if (bytespixel != 3 || pitch != width * 3) {
            needed := width * height * 3
            if (!this._rgbBuf || this._rgbBuf.Size < needed)
                this._rgbBuf := Buffer(needed)
            rgbPtr := this._rgbBuf.Ptr
            if (bytespixel == 3) {
                dst := rgbPtr
                rowBytes := width * 3
                loop height {
                    DllCall('ntdll\RtlMoveMemory', 'ptr', dst, 'ptr', bits + (A_Index - 1) * pitch, 'uptr', rowBytes)
                    dst += rowBytes
                }
            } else if (bytespixel == 4) {
                DllCall(RapidOcrLite._GetBgra2Rgb(), 'ptr', bits, 'ptr', rgbPtr, 'int', width, 'int', height, 'uint', pitch, 'Cdecl')
            } else {
                throw ValueError("Unsupported bytespixel: " bytespixel)
            }
        }

        if (!this._imgBuf)
            this._imgBuf := Buffer(8 + A_PtrSize, 0)
        NumPut('int', width, 'int', height, this._imgBuf, 0)
        NumPut('ptr', rgbPtr, this._imgBuf, 8)
        return this._RecognizeImage(this._imgBuf, allresult)
    }

    ocr_from_file(path, param := 0, allresult := false) {
        bitmap := Gdip_CreateBitmapFromFile(path)
        if (!bitmap)
            throw Error("RapidOCRLite 无法读取截图文件。")
        locked := false
        try {
            width := Gdip_GetImageWidth(bitmap), height := Gdip_GetImageHeight(bitmap)
            if (Gdip_LockBits(bitmap, 0, 0, width, height, &stride, &bits, &bitmapData))
                throw Error("RapidOCRLite 无法锁定截图位图。")
            locked := true
            data := Buffer(A_PtrSize + 16, 0)
            NumPut('ptr', bits, data, 0)
            NumPut('uint', stride, 'int', width, 'int', height, 'int', 4, data, A_PtrSize)
            return this.ocr_from_bitmapdata(data, param, allresult)
        } finally {
            if (locked)
                Gdip_UnlockBits(bitmap, &bitmapData)
            Gdip_DisposeImage(bitmap)
        }
    }

    ocr_from_mat(mat, param := 0, allresult := false) {
        if (!mat)
            throw ValueError("RapidOCRLite 窗口截图为空。")
        ; OpenCV 返回 cv::Mat，不能直接传给布局不同的 rpocr_image。
        ; 通过现有导出转换，避免依赖原生 Mat 的内部结构和指针宽度。
        cacheDir := RmtPaths.Join(this.root, "Cache\RapidOcrLite")
        DirCreate(cacheDir)
        name := Buffer(32768 * 2, 0)
        if (!DllCall("GetTempFileNameW", "str", cacheDir, "str", "rmt", "uint", 0, "ptr", name))
            throw OSError()
        temp := StrGet(name), path := temp ".bmp"
        try {
            shortDir := Buffer(32768 * 2, 0)
            nativeDir := DllCall("GetShortPathNameW", "str", cacheDir, "ptr", shortDir, "uint", 32768) ? StrGet(shortDir) : cacheDir
            encoded := Buffer(StrPut(nativeDir, "CP0"))
            StrPut(nativeDir, encoded, "CP0")
            if (StrGet(encoded, "CP0") != nativeDir)
                throw Error("RapidOCRLite 无法访问截图缓存路径。")
            SplitPath(path, &fileName)
            path := RmtPaths.Join(nativeDir, fileName)
            if (!DllCall("RMT_OpenCV.dll\SaveMatToFile", "ptr", mat, "astr", path, "cdecl int"))
                throw Error("RapidOCRLite 无法转换窗口截图。")
            return this.ocr_from_file(path, param, allresult)
        } finally {
            try FileDelete(path)
            try FileDelete(temp)
        }
    }

    _RecognizeImage(img, allresult := false) {
        if (!this._resBuf)
            this._resBuf := Buffer(A_PtrSize * 2, 0)
        resBuf := this._resBuf
        rc := DllCall('rapidocrlite\rpocr_recognize', 'ptr', this.ptr, 'ptr', img, 'ptr', resBuf, 'Cdecl Int')
        if (rc != 0) {
            err := RapidOcrLite._GetLastError()
            DllCall('rapidocrlite\rpocr_result_free', 'ptr', resBuf, 'Cdecl')
            throw Error("RapidOCRLite 识别失败（错误码 " rc "）：" err)
        }
        try {
            result := RapidOcrLite.OcrResult(resBuf)
            return allresult ? result : result.text
        } finally {
            DllCall('rapidocrlite\rpocr_result_free', 'ptr', resBuf, 'Cdecl')
        }
    }

    class OcrResult extends Array {
        __New(resPtr) {
            items := NumGet(resPtr, 0, 'ptr')
            count := NumGet(resPtr, A_PtrSize, 'uptr')
            ; sizeof(rpocr_text_box):
            ; x64: char* text (8) + float confidence (4) + 4*int bbox (16) + 4*rpocr_point (32) = 60 -> aligned 64
            ; x86: char* text (4) + float confidence (4) + 4*int bbox (16) + 4*rpocr_point (32) = 56
            static boxSize := A_PtrSize == 8 ? 64 : 56
            static offConf := A_PtrSize
            static offBbox := A_PtrSize + 4
            static offPts := A_PtrSize + 20

            this.Capacity := count
            texts := ""
            loop count {
                p := items + (A_Index - 1) * boxSize
                pText := NumGet(p, 0, 'ptr')
                txt := pText ? StrGet(pText, 'utf-8') : ""
                conf := NumGet(p, offConf, 'float')
                bx := NumGet(p, offBbox, 'int')
                by := NumGet(p, offBbox + 4, 'int')
                bw := NumGet(p, offBbox + 8, 'int')
                bh := NumGet(p, offBbox + 12, 'int')
                pts := []
                loop 4 {
                    ptOff := offPts + (A_Index - 1) * 8
                    pts.Push({ x: NumGet(p, ptOff, 'float'), y: NumGet(p, ptOff + 4, 'float') })
                }
                this.Push({
                    text: txt,
                    boxScore: conf,
                    bbox_x: bx,
                    bbox_y: by,
                    bbox_w: bw,
                    bbox_h: bh,
                    boxPoint: pts
                })
                if (txt != "")
                    texts .= (texts == "" ? "" : "`n") txt
            }
            this.text := texts
        }
    }
}
