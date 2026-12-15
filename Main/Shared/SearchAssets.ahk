SaveClipToBitmap(filePath) {
    ; 保存位图到文件; 检查剪切板中是否有位图
    if (!DllCall("IsClipboardFormatAvailable", "uint", 2)  ; 2 是 CF_BITMAP
        && !DllCall("IsClipboardFormatAvailable", "uint", 8))  ; 8 是 CF_DIB
    {
        RMTErrorShow(GetLang("剪切板中没有位图"), RMT_LV_WARN, "宏")
        return false
    }

    ; 截图工具刚写入剪贴板时数据可能尚未就绪，转换失败时短暂重试。
    pBitmap := 0
    reason := ""
    loop 5 {
        pBitmap := ClipboardToGdipBitmap(&reason)
        if (pBitmap)
            break
        if (A_Index < 5)
            Sleep(40)
    }
    if (!pBitmap) {
        RMTErrorShow(GetLang(reason), RMT_LV_WARN, "宏")
        return false
    }

    status := Gdip_SaveBitmapToFile(pBitmap, filePath)
    Gdip_DisposeImage(pBitmap)
    return (status = 0 && FileExist(filePath)) ? true : false
}

ClipboardToGdipBitmap(&reason) {
    reason := ""
    ; 剪贴板可能正被复制来源或其他应用短暂占用。
    opened := false
    loop 6 {
        opened := DllCall("OpenClipboard", "ptr", 0)
        if opened
            break
        if (A_Index < 6)
            Sleep(20)
    }
    if !opened {
        reason := "无法打开剪切板"
        return 0
    }

    ; 在剪贴板仍打开时复制位图，防止来源变更导致句柄失效。
    hBitmap := 0
    pBitmap := 0
    try {
        hBitmap := DllCall("GetClipboardData", "uint", 2, "ptr")  ; 2 是 CF_BITMAP
        if hBitmap
            pBitmap := Gdip_CreateBitmapFromHBITMAP(hBitmap)
    } finally DllCall("CloseClipboard")

    ; 剪贴板合成的 CF_BITMAP 偶尔无法被 GDI+ 转换，改用 CF_DIB 像素直接构造。
    if (!pBitmap)
        pBitmap := ClipboardDibToGdip()
    if (!pBitmap)
        reason := hBitmap ? "无法创建 GDI+ 位图对象" : "无法获取位图句柄"
    return pBitmap
}

ClipboardDibToGdip() {
    if !DllCall("IsClipboardFormatAvailable", "uint", 8)  ; 8 是 CF_DIB
        return 0
    opened := false
    loop 6 {
        opened := DllCall("OpenClipboard", "ptr", 0)
        if opened
            break
        if (A_Index < 6)
            Sleep(20)
    }
    if !opened
        return 0

    pBitmap := 0
    hMem := 0
    pData := 0
    try {
        hMem := DllCall("GetClipboardData", "uint", 8, "ptr")
        pData := hMem ? DllCall("GlobalLock", "ptr", hMem, "ptr") : 0
        if (!pData)
            return 0
        biSize := NumGet(pData, 0, "uint")
        width := NumGet(pData, 4, "int")
        height := NumGet(pData, 8, "int")
        planes := NumGet(pData, 12, "ushort")
        bpp := NumGet(pData, 14, "ushort")
        compression := NumGet(pData, 16, "uint")
        if (biSize < 40 || width <= 0 || height == 0 || planes != 1
            || compression != 0 || (bpp != 24 && bpp != 32))
            return 0
        topDown := height < 0
        height := Abs(height)
        stride := ((width * bpp + 31) // 32) * 4
        src := pData + biSize
        fmt := bpp == 32 ? 0x22009 : 0x21808  ; Format32bppRGB / Format24bppRGB
        pBitmap := Gdip_CreateBitmap(width, height, fmt)
        if (!pBitmap)
            return 0
        lockStride := 0, scan0 := 0, bitmapData := ""
        lockErr := Gdip_LockBits(pBitmap, 0, 0, width, height, &lockStride, &scan0, &bitmapData, 3, fmt)
        if (lockErr || !scan0) {
            Gdip_DisposeImage(pBitmap)
            return 0
        }
        try {
            copyBytes := Min(stride, Abs(lockStride))
            loop height {
                row := A_Index - 1
                srcRow := topDown ? row : height - 1 - row
                DllCall("RtlMoveMemory", "ptr", scan0 + row * Abs(lockStride)
                    , "ptr", src + srcRow * stride, "uptr", copyBytes)
            }
        } finally Gdip_UnlockBits(pBitmap, &bitmapData)
    } finally {
        if (pData)
            DllCall("GlobalUnlock", "ptr", hMem)
        DllCall("CloseClipboard")
    }
    return pBitmap
}

GetImageSize(imageFile) {
    pBm := Gdip_CreateBitmapFromFile(imageFile)
    width := Gdip_GetImageWidth(pBm)
    height := Gdip_GetImageHeight(pBm)

    Gdip_DisposeImage(pBm)
    return [width, height]
}

GetNextImageSerial(baseDir := "") {
    if (baseDir == "")
        baseDir := A_WorkingDir "\Setting\" MySoftData.CurSettingName "\Images\ScreenShot"

    maxSerial := 0
    loop files, baseDir "\*.png" {
        if (RegExMatch(A_LoopFileName, "^(\d+)\.png$", &match)) {
            serial := Integer(match[1])
            if (serial > maxSerial)
                maxSerial := serial
        }
    }

    nextSerial := maxSerial + 1
    return Format("{:03d}", nextSerial)
}

; 返回第一个正则匹配的 1 基位置，未命中时返回 0。
FindRegexMatchPosition(source, pattern) {
    return RegExMatch(source, pattern)
}

; 计算命中文本在识别框中的坐标：按命中文本在识别文本中的位置比例定位到框内水平位置，
; 不再简单取整个识别框的中心（否则长段落/长行里鼠标会落在段落中间而不是目标文本上）。
; searchText 与 FindRegexMatchPosition 使用同一正则匹配规则。
GetOcrMatchScreenPosition(screenTextObj, x1, y1, searchText := "") {
    value := screenTextObj
    p1 := value.boxPoint[1]
    p2 := value.boxPoint[2]
    p3 := value.boxPoint[3]
    p4 := value.boxPoint[4]

    ; 文本框中心（垂直方向始终取中心；水平方向无命中文本时也退回中心）
    centerX := (p1.x + p2.x + p3.x + p4.x) / 4
    centerY := (p1.y + p2.y + p3.y + p4.y) / 4
    posX := centerX

    if (searchText != "") {
        textLen := StrLen(value.text)
        if (textLen > 0 && RegExMatch(value.text, searchText, &m)) {
            ; 命中文本中心在识别文本中的比例（0~1），按该比例在文本框左右边界间定位
            frac := (m.Pos - 1 + m.Len / 2) / textLen
            frac := Max(0, Min(1, frac))
            xs := [p1.x, p2.x, p3.x, p4.x]
            posX := Min(xs*) + frac * (Max(xs*) - Min(xs*))
        }
    }

    return [x1 + posX, y1 + centerY]
}
global LastChineseOcrUseTime := 0
global LastEnglishOcrUseTime := 0
global OCR_IDLE_TIMEOUT := 300000

OcrEngineValue(data) {
    return IsObject(data) && data.HasOwnProp("OcrEngine") ? String(data.OcrEngine) : ""
}

OcrEngineIndex(engine) {
    switch engine {
        case "": return 0
        case "RapidOCR": return 1
        case "RapidOCRLite": return 2
        case "Tesseract OCR": return 3
        case "Windows OCR": return 4
        default: throw Error("不支持的 OCR 引擎：" engine)
    }
}

OcrEngineFromIndex(index) {
    if (!IsInteger(index) || index < 0 || index > 4)
        throw Error("无效的 OCR 引擎选项：" index)
    return ["", "RapidOCR", "RapidOCRLite", "Tesseract OCR", "Windows OCR"][Integer(index) + 1]
}

GetChineseOcr(engine := "") {
    global MyChineseOcr, MyEnglishOcr, LastChineseOcrUseTime, LastEnglishOcrUseTime, MainSoftData
    if (engine == "")
        engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
    if (engine == "Windows OCR")
        return WindowsOcr(GetProjectRoot())
    if (engine == "RapidOCR" || engine == "RapidOCRLite") {
        model := MainSoftData.RapidOcrModel
        wantClass := engine == "RapidOCRLite" ? "RapidOcrLite" : "RapidOcr"
        if (MyChineseOcr && (Type(MyChineseOcr) != wantClass || MyChineseOcr.model != model))
            UnloadChineseOcr()
        if (!MyChineseOcr) {
            MyChineseOcr := engine == "RapidOCRLite" ? RapidOcrLite(GetProjectRoot(), 1, model) : RapidOcr(GetProjectRoot(), 1, model)
            SetTimer(CheckOcrIdle, 60000)
        }
        LastChineseOcrUseTime := A_TickCount
        return MyChineseOcr
    }
    if (engine == "Tesseract OCR") {
        language := OcrLanguages.TesseractSelection()
        if (MyEnglishOcr && MyEnglishOcr.language != language)
            UnloadEnglishOcr()
        if (!MyEnglishOcr) {
            MyEnglishOcr := TesseractOcr(GetProjectRoot(), language)
            SetTimer(CheckOcrIdle, 60000)
        }
        LastEnglishOcrUseTime := A_TickCount
        return MyEnglishOcr
    }
    throw Error("不支持的 OCR 引擎：" engine)
}

; 旧调用仍使用全局设置。
GetEnglishOcr() {
    return GetChineseOcr()
}

UnloadChineseOcr() {
    global MyChineseOcr
    if (MyChineseOcr) {
        MyChineseOcr.Destroy()
        MyChineseOcr := ""
    }
}

UnloadEnglishOcr() {
    global MyEnglishOcr
    if (MyEnglishOcr) {
        MyEnglishOcr.Destroy()
        MyEnglishOcr := ""
    }
}
