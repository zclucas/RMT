#Include ..\..\Main\Shared\Paths.ahk
#Requires AutoHotkey v2.0
#Include OCR.ahk

; 将 Windows OCR 结果适配为 RMT 的行文本与四角坐标，不附带模型或 DLL。
class WindowsOcr {
    __New(root, lang, languages) {
        this.root := root
        ; 在创建时验证语言，允许调用方处理 WinRT 初始化失败。
        if lang == "" {
            try {
                RmtWindowsOCRLibrary.LoadLanguage()
                this.lang := "FirstFromAvailableLanguages"
                return
            } catch {
                lang := languages[1]
            }
        }
        RmtWindowsOCRLibrary.LoadLanguage(lang)
        this.lang := lang
    }

    static InstalledLanguages() {
        languages := []
        if VerCompare(A_OSVersion, "10.0.10240") < 0
            return languages
        try {
            RmtWindowsOCRLibrary.Initialize()
            for tag in StrSplit(RmtWindowsOCRLibrary.GetAvailableLanguages(), "`n", "`r")
                if tag != ""
                    languages.Push(tag)
        }
        return languages
    }

    Options() => {lang: this.lang, decoder: ""}

    Destroy() {
        ; WinRT 工厂与引擎由封装库持有，不持有截图或 RMT 原生模型资源。
    }

    Convert(source, allresult) {
        result := []
        result.text := source.Text
        for line in source.Lines {
            result.Push({text: line.Text, boxPoint: [{x: line.x, y: line.y},
                {x: line.x + line.w, y: line.y}, {x: line.x + line.w, y: line.y + line.h},
                {x: line.x, y: line.y + line.h}], boxScore: 1, charScores: []})
        }
        return allresult ? result : result.text
    }

    ocr_from_file(path, param := 0, allresult := false) {
        return this.Convert(RmtWindowsOCRLibrary.FromFile(path, this.Options()), allresult)
    }

    ocr_from_binary(data, size, param := 0, allresult := false) {
        streamPtr := DllCall("shlwapi\SHCreateMemStream", "ptr", data, "uint", size, "ptr")
        if !streamPtr
            throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 无法读取图像。")
        stream := ComValue(13, streamPtr)
        iid := RmtWindowsOCRLibrary.CLSIDFromString(RmtWindowsOCRLibrary.IID_IRandomAccessStream)
        hr := DllCall("shcore\CreateRandomAccessStreamOverStream", "ptr", stream, "uint", 0,
            "ptr", iid, "ptr*", randomStream := ComValue(13, 0), "int")
        if hr < 0
            throw OSError(hr)
        return this.Convert(RmtWindowsOCRLibrary(randomStream, this.Options()), allresult)
    }

    ocr_from_bitmapdata(data, param := 0, allresult := false) {
        bits := NumGet(data, 0, "ptr")
        stride := NumGet(data, A_PtrSize, "int")
        width := NumGet(data, A_PtrSize + 4, "int")
        height := NumGet(data, A_PtrSize + 8, "int")
        if (!bits || width <= 0 || height <= 0 || NumGet(data, A_PtrSize + 12, "int") != 4)
            throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 位图数据无效。")
        bitmap := 0
        status := DllCall("gdiplus\GdipCreateBitmapFromScan0", "int", width, "int", height,
            "int", stride, "int", 0x26200A, "ptr", bits, "ptr*", &bitmap)
        if status || !bitmap
            throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 无法读取图像。")
        ; 在 finally 中释放截图转换产生的 GDI 句柄。
        try {
            hBitmap := 0
            if DllCall("gdiplus\GdipCreateHBITMAPFromBitmap", "ptr", bitmap, "ptr*", &hBitmap, "uint", 0xFFFFFFFF) || !hBitmap
                throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 无法读取图像。")
            try return this.Convert(RmtWindowsOCRLibrary(RmtWindowsOCRLibrary.HBitmapToRandomAccessStream(hBitmap), this.Options()), allresult)
            finally DllCall("DeleteObject", "ptr", hBitmap)
        } finally DllCall("gdiplus\GdipDisposeImage", "ptr", bitmap)
    }
    NativePath(path) {
        ; 此 Windows 构建以 ANSI 打开模型/Mat 文件；优先短路径，再验证本机编码。
        shortPath := Buffer(32768 * 2)
        if DllCall("GetShortPathName", "str", path, "ptr", shortPath, "uint", 32768)
            path := StrGet(shortPath)
        encoded := Buffer(StrPut(path, "CP0"))
        StrPut(path, encoded, "CP0")
        if StrGet(encoded, "CP0") != path
            throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 无法访问截图缓存路径。")
        return path
    }

    ocr_from_mat(mat, param := 0, allresult := false) {
        if !mat
            throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 窗口截图失败。")
        ; 复用 OpenCV 的导出接口，不依赖 cv::Mat 的内部布局。
        name := Buffer(520, 0)
        ; 临时 bmp 放软件目录 Cache\，不用 %TEMP%（部分用户账户无写权限）
        cacheDir := RmtPaths.Join(this.root, "Cache")
        try if (!DirExist(cacheDir))
            DirCreate(cacheDir)
        if !DllCall("GetTempFileName", "str", cacheDir, "str", "rmt", "uint", 0, "ptr", name)
            throw OSError()
        temp := StrGet(name)
        path := temp ".bmp"
        try {
            ; OpenCV 此接口使用 ANSI 路径；短路径保证中文用户目录可用。
            SplitPath(path, &fileName)
            path := this.NativePath(cacheDir) "\" fileName
            if !DllCall("RMT_OpenCV.dll\SaveMatToFile", "ptr", mat, "astr", path, "cdecl int")
                throw Error(GetLang("Windows OCR 不可用，请检查系统 OCR 语言组件。"), , "Windows OCR 无法转换窗口截图。")
            return this.ocr_from_file(path, param, allresult)
        } finally {
            try FileDelete(path)
            try FileDelete(temp)
        }
    }

}
