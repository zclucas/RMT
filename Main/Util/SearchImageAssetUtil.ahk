#Requires AutoHotkey v2.0

; 选择的图片归配置所有，避免依赖下载目录、临时目录或另一份配置。
; 已在配置 Images 内的文件保持原路径；同名文件另存，绝不覆盖其他指令的图片。
StoreSearchImage(path, settingDir := "", skipUnknown := false) {
    if (settingDir == "")
        settingDir := A_WorkingDir "\Setting\" MySoftData.CurSettingName
    source := SearchImageFullPath(path)
    imagesDir := SearchImageFullPath(settingDir "\Images")
    SplitPath source, &name, , &ext, &stem
    if (ext == "") {
        ; 旧版“选择图片”可能保留无扩展名的原文件名，导出时会被过滤。
        if (!IsExtensionlessPngFile(source)) {
            ; 自动升级不改动未知格式，也不能因一条旧引用中止整个配置的加载。
            if (skipUnknown)
                return source
            throw Error(GetLang("图片处理失败") " " source)
        }
        ext := "png"
        name .= ".png"
    } else if (InStr(source, imagesDir "\", false) == 1)
        return source
    destDir := imagesDir "\ScreenShot"
    DirCreate(destDir)
    dest := destDir "\" name
    suffix := 1
    while (FileExist(dest)) {
        dest := destDir "\" stem "_" suffix "." ext
        suffix += 1
    }
    FileCopy(source, dest)
    return dest
}

IsExtensionlessPngFile(path) {
    if (FileGetSize(path) > 200 * 1024 * 1024)
        return false
    data := FileRead(path, "RAW")
    return IsScreenshotPng(data.Ptr, data.Size)
}

; 仅为旧截图补扩展名。检查 PNG 签名、首尾块、图像数据及每块长度与 CRC。
IsScreenshotPng(ptr, size) {
    if (size < 57 || NumGet(ptr, "Int64") != 0x0A1A0A0D474E5089
        || NumGet(ptr, 8, "UInt") != 0x0D000000 || NumGet(ptr, 12, "UInt") != 0x52444849
        || !NumGet(ptr, 16, "UInt") || !NumGet(ptr, 20, "UInt"))
        return false
    pos := 8
    hasData := false
    while (pos <= size - 12) {
        len := ReadPngUInt(ptr + pos)
        if (len > size - pos - 12)
            return false
        crc := DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Ptr", ptr + pos + 4, "UInt", len + 4, "UInt")
        if (crc != ReadPngUInt(ptr + pos + len + 8))
            return false
        kind := NumGet(ptr, pos + 4, "UInt")
        pos += len + 12
        if (kind == 0x54414449 && len) ; IDAT
            hasData := true
        if (kind == 0x444E4549) ; IEND
            return hasData && !len && pos == size
    }
    return false
}

ReadPngUInt(ptr) {
    return (NumGet(ptr, "UChar") << 24) | (NumGet(ptr, 1, "UChar") << 16)
        | (NumGet(ptr, 2, "UChar") << 8) | NumGet(ptr, 3, "UChar")
}

SearchImageFullPath(path) {
    size := DllCall("GetFullPathNameW", "str", path, "uint", 0, "ptr", 0, "ptr", 0, "uint")
    if (!size)
        throw OSError()
    buf := Buffer(size * 2)
    if (!DllCall("GetFullPathNameW", "str", path, "uint", size, "ptr", buf, "ptr", 0, "uint"))
        throw OSError()
    return StrGet(buf)
}
