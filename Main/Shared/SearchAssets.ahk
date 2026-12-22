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
        baseDir := RmtPaths.Profile(MySoftData.CurSettingName, "Images\ScreenShot")

    maxSerial := 0
    loop files, RmtPaths.Join(baseDir, "*.png") {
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
    global MainSoftData
    static warned := Map()
    follow := engine == ""
    if follow
        engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
    state := OcrLanguages.Probe(engine)
    notice := state.notice
    try ocr := OpenOcrEngine(state)
    catch as failure {
        if (!follow || engine == "RapidOCR")
            throw failure
        backup := OcrLanguages.Probe("RapidOCR")
        try ocr := OpenOcrEngine(backup)
        catch as second
            throw Error(engine " · " failure.Message "`nRapidOCR · " second.Message)
        notice := Format(GetLang("{} 不可用，临时使用 {}。"), engine, "RapidOCR") " " failure.Message
        if backup.notice != ""
            notice .= " " backup.notice
    }
    if (notice != "" && warned.Get(engine, "") != notice)
        RMTLog(RMT_LV_WARN, "system", "OCR", notice)
    warned[engine] := notice
    return ocr
}

OpenOcrEngine(state) {
    global MyChineseOcr, MyEnglishOcr, LastChineseOcrUseTime, LastEnglishOcrUseTime
    if state.reason != ""
        throw Error(state.reason)
    engine := state.engine
    if (engine == "Windows OCR")
        return WindowsOcr(RmtPaths.App(), state.language, state.languages)
    if (engine == "RapidOCR" || engine == "RapidOCRLite") {
        model := state.model
        wantClass := engine == "RapidOCRLite" ? "RapidOcrLite" : "RapidOcr"
        if (MyChineseOcr && (Type(MyChineseOcr) != wantClass || MyChineseOcr.model != model))
            UnloadChineseOcr()
        if (!MyChineseOcr) {
            MyChineseOcr := engine == "RapidOCRLite" ? RapidOcrLite(RmtPaths.App(), 1, model) : RapidOcr(RmtPaths.App(), 1, model)
            SetTimer(CheckOcrIdle, 60000)
        }
        LastChineseOcrUseTime := A_TickCount
        return MyChineseOcr
    }
    if (engine == "Tesseract OCR") {
        language := state.language
        if (MyEnglishOcr && MyEnglishOcr.language != language)
            UnloadEnglishOcr()
        if (!MyEnglishOcr) {
            MyEnglishOcr := TesseractOcr(RmtPaths.App(), language)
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

; 主进程和 Worker 共用同一套取字排版。
class ToolOcrLayout {
    ; 取字排版需要引擎同时返回文字和 boxPoint。设置页只查能力，不初始化引擎。
    static Supported(engine := "") {
        if (engine == "")
            engine := RuntimeChoice.Key("OCRTypeValue", MainSoftData.OCRTypeValue)
        switch engine {
            case "RapidOCR", "RapidOCRLite", "Tesseract OCR", "Windows OCR":
                return true
            default:
                return false
        }
    }

    static Format(blocks) {
        if (!(blocks is Array))
            return IsObject(blocks) ? blocks.text : blocks
        if (!this.Supported())
            return blocks.text
        output := ""
        for group in this.Groups(blocks)
            output .= (output == "" ? "" : "`n") group.text
        if (output != "" || !blocks.HasOwnProp("text"))
            return output
        return this.Mode() == "合并多行" ? this.JoinLines(blocks.text) : blocks.text
    }

    static Mode() => RuntimeChoice.Key("OcrLayout", MainSoftData.OcrLayout)

    ; 每个窗口独立排版，防止同一坐标的不同窗口混在一起。
    static AppendExtract(target, blocks) {
        text := this.Format(blocks)
        if (text != "")
            target.Push({Text:text})
    }

    static Groups(blocks) {
        mode := this.Mode()
        items := [], order := ""
        for block in blocks {
            text := Trim(block.text, " `t`r`n")
            if (text == "" || !block.boxPoint.Length)
                continue
            left := right := block.boxPoint[1].x
            top := bottom := block.boxPoint[1].y
            for pt in block.boxPoint {
                left := Min(left, pt.x), right := Max(right, pt.x)
                top := Min(top, pt.y), bottom := Max(bottom, pt.y)
            }
            center := (top + bottom) / 2
            height := Max(1, bottom - top)
            items.Push({text:text, left:left, right:right, top:top, bottom:bottom, center:center, height:height})
            order .= center "|" items.Length "`n"
        }
        if (!items.Length)
            return []

        ; 先按纵向中心排序，容许同行不同字号和轻微倾斜，再按横坐标插入。
        rows := []
        for entry in StrSplit(Sort(RTrim(order, "`n"), "N"), "`n") {
            item := items[Integer(StrSplit(entry, "|")[2])]
            if (!rows.Length || item.center - anchor.center > Min(item.height, anchor.height) * 0.5) {
                anchor := item, row := []
                rows.Push(row)
            }
            pos := row.Length + 1
            while (pos > 1 && row[pos - 1].left > item.left)
                pos--
            row.InsertAt(pos, item)
        }
        if (mode == "合并多行")
            return this.JoinContinuousBlocks(rows)
        groups := []
        for row in rows {
            for index, item in row {
                if (index == 1 || mode == "按块换行") {
                    group := {text:"", parts:[]}
                    groups.Push(group)
                } else
                    group.text .= " "
                this.AppendPart(group, item, item.text)
            }
        }
        return groups
    }

    static AppendPart(group, item, text) {
        item.start := StrLen(group.text)
        item.length := StrLen(text)
        group.parts.Push(item)
        group.text .= text
    }

    ; 用命中字符所在的原始框定位，避免跨列或换行后坐标落在空白处。
    static MatchPoint(group, start, length, x, y) {
        middle := start + (length - 1) // 2
        for candidate in group.parts {
            part := candidate
            if (middle < part.start + part.length)
                break
        }
        first := Max(start, part.start)
        last := Min(start + length, part.start + part.length)
        fraction := Max(0, (first + last) / 2 - part.start) / Max(1, part.length)
        return [Round(x + part.left + fraction * (part.right - part.left)), Round(y + part.center)]
    }

    ; 引擎直接返回多行文本时，空行仍表示段落边界。
    static JoinLines(text) {
        result := "", blank := false
        for line in StrSplit(StrReplace(text, "`r`n", "`n"), ["`r", "`n"]) {
            line := Trim(line)
            if (line == "") {
                blank := true
                continue
            }
            result .= (blank && result != "" ? "`n" : "") line
            blank := false
        }
        return result
    }

    static JoinContinuousBlocks(rows) {
        groups := [], previous := []
        for row in rows {
            for item in row {
                ; 只接续上一行同一列的文字。空白超过一行或跨列时另起一块。
                best := 0, match := ""
                for above in previous {
                    if (above.used || item.top - above.bottom >= Min(item.height, above.height))
                        continue
                    overlap := Min(item.right, above.right) - Max(item.left, above.left)
                    width := Min(item.right - item.left, above.right - above.left)
                    if (overlap <= best || overlap < width * 0.5)
                        continue
                    best := overlap, match := above
                }
                if (IsObject(match)) {
                    match.used := true
                    group := groups[match.groupIndex]
                    item.groupIndex := match.groupIndex
                } else {
                    group := {text:"", parts:[]}
                    groups.Push(group)
                    item.groupIndex := groups.Length
                }
                item.used := false
                this.AppendPart(group, item, this.JoinLines(item.text))
            }
            previous := row
        }
        return groups
    }
}
