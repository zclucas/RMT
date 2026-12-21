#Requires AutoHotkey v2.0

; 保存明确的本地图片路径。组合目标共用同一张图片时只复制一次。
CollectSavedSearchImages(data, dir) {
    targets := SearchModeValue(data) == 2 && data.HasOwnProp("SearchTargetArr") ? data.SearchTargetArr : [data]
    if !(targets is Array)
        return
    paths := RmtPaths.PathMap()
    updates := []
    for target in targets {
        if !IsObject(target) || !target.HasOwnProp("SearchImagePath")
            || (target.HasOwnProp("SearchType") && !InStr(target.SearchType, "图片"))
            continue
        value := target.SearchImagePath
        if Type(value) != "String" || RegExMatch(value, "[{}%*?]") || !RegExMatch(value, "i)\.(png|jpe?g|bmp|gif|webp|ico)$")
            continue
        path := RmtPaths.Separators(value)
        if RegExMatch(path, "i)^(?:\.(?:\.)?\\)?Setting\\")
            path := RmtPaths.Resolve(RmtPaths.Root, RegExReplace(path, "^\.\.\\", ""))
        ; 不解析裸变量、表达式、网络地址或其他相对路径。
        if !RmtPaths.IsDrivePath(path)
            continue
        path := RmtPaths.Full(path)
        if RmtPaths.Contains(RmtPaths.Join(dir, "Images"), path, false) || !RmtPaths.HasData(path)
            continue
        if !paths.Has(path)
            paths[path] := StoreSearchImage(path, dir, false, true)
        updates.Push({Target:target, Path:paths[path]})
    }
    for update in updates
        update.Target.SearchImagePath := update.Path
}

; 选择的图片归配置所有，避免依赖下载目录、临时目录或另一份配置。
; 已在配置 Images 内的文件保持原路径；同名文件另存，绝不覆盖其他指令的图片。
StoreSearchImage(path, settingDir := "", skipUnknown := false, reuse := false) {
    if (settingDir == "")
        settingDir := RmtPaths.Profile(MySoftData.CurSettingName)
    source := RmtPaths.Full(path)
    imagesDir := RmtPaths.Full(RmtPaths.Join(settingDir, "Images"))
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
    } else if (RmtPaths.Contains(imagesDir, source, false))
        return source
    destDir := RmtPaths.Join(imagesDir, "ScreenShot")
    dest := RmtPaths.Join(destDir, name)
    suffix := 1
    while (FileExist(dest)) {
        ; 编辑器连续试运行可能再次提交同一外部路径。同名且内容相同才复用。
        if reuse && !DirExist(dest) && !InStr(FileExist(dest), "L") && FileGetSize(dest) == FileGetSize(source) {
            if !IsSet(digest)
                digest := RmtPaths.FileSha256(source)
            if digest == RmtPaths.FileSha256(dest)
                return dest
        }
        dest := RmtPaths.Join(destDir, stem "_" suffix "." ext)
        suffix += 1
    }
    Cfg_RequireSpace(destDir, FileGetSize(source))
    DirCreate(destDir)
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
