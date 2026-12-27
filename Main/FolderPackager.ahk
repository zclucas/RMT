#Requires AutoHotkey v2.0

class FolderPackager {
    ; ── 解包安全限制（解包来源不可信的包时生效，P0）──
    static MAX_FILE_COUNT := 10000                       ; 条目数上限
    static MAX_FILE_SIZE := 200 * 1024 * 1024            ; 单文件上限 200MB
    static MAX_TOTAL_SIZE := 1024 * 1024 * 1024          ; 解压总大小上限 1GB（条目数 × 单文件上限可达 TB 级，必须有总量帽子）
    static ALLOWED_EXT := "ini,toml,json,txt,md,png,jpg,jpeg,gif,bmp,webp,ico,wav,mp3,onnx"

    ; 打包文件夹为二进制文件
    static PackFolder(folderPath, outputFile, report := "", prepare := true, configOnly := false, replace := true) {
        folderPath := RmtPaths.Full(folderPath)
        outputFile := RmtPaths.Native(outputFile)
        if !DirExist(folderPath)
            throw Error(GetLang("文件夹不存在:") folderPath)

        ; 导出只升级副本，反馈和模型包仍按原始字节打包。
        if prepare {
            Compat_FlushProfile(folderPath)
            Compat_RejectReparseAncestors(folderPath)
            stamp := Compat_SourceStamp(folderPath)
            cache := RmtPaths.Cache()
            Compat_RejectReparseAncestors(cache)
            stage := Compat_StagePaths(cache).Stage
            try {
                sources := this._GetAllFiles(folderPath)
                bytes := 0
                for source in sources
                    bytes += FileGetSize(source)
                Cfg_RequireSpace(stage, bytes)
                DirCreate(stage)
                for source in sources {
                    copy := RmtPaths.Join(stage, RmtPaths.RelativeTo(source, folderPath))
                    DirCreate(RmtPaths.Parent(copy))
                    FileCopy(source, copy)
                }
                Compat_FlushProfile(folderPath)
                if !(Compat_SourceStamp(folderPath) == stamp)
                    throw Error(GetLang("来源配置已变化，请重新选择。"))
                Compat_ValidateProfile(stage)
                Compat_UpgradeDir(stage)
                Compat_CleanProfileDir(stage)
                Compat_WriteVersion(stage, Compat_CurrentVersion())
                Compat_ValidateProfile(stage)
                return this.PackFolder(stage, outputFile, report, false, configOnly, false)
            } finally Compat_ClearStage(stage)
        }
        CfgFlushDir(folderPath)

        ; 获取所有文件列表
        files := this._GetAllFiles(folderPath, configOnly)

        ; 导出与导入使用相同限制，避免保存无法回读的配置或模型包。
        if (!files.Length)
            throw Error(GetLang("无效的打包文件格式"))
        if (files.Length > this.MAX_FILE_COUNT)
            throw Error(GetLang("打包文件条目数超过上限，已中止解包"))
        payloadSize := 0
        ; 预计算总大小
        totalSize := 16 ; 头部大小
        for filePath in files {
            relativePath := RmtPaths.RelativeTo(filePath, folderPath)
            fileNameLen := StrPut(relativePath, "utf-8")
            fileSize := FileGetSize(filePath)
            payloadSize += fileSize
            if (fileSize > this.MAX_FILE_SIZE || payloadSize > this.MAX_TOTAL_SIZE)
                throw Error(GetLang("打包文件解压后总大小超过上限，已中止解包"))
            totalSize += 4 + fileNameLen + 8 + fileSize ; 文件名长度 + 文件名 + 文件大小 + 文件数据
        }

        if (totalSize > this.MAX_TOTAL_SIZE + 16 * 1024 * 1024)
            throw Error(GetLang("打包文件解压后总大小超过上限，已中止解包"))
        if !configOnly
            Cfg_RequireSpace(RmtPaths.Parent(outputFile), totalSize)
        ; 创建主缓冲区
        mainBuffer := Buffer(totalSize)
        pos := 0

        ; 写入文件头
        header := this._CreateHeader(files.Length)
        DllCall("RtlMoveMemory", "ptr", mainBuffer.ptr + pos, "ptr", header.ptr, "uint", header.Size)
        pos += header.Size

        ; 遍历文件夹并添加文件
        for filePath in files {
            relativePath := RmtPaths.RelativeTo(filePath, folderPath)
            fileChunk := this._AddFile(relativePath, filePath)

            ; 将文件块复制到主缓冲区
            if (fileChunk.Size > mainBuffer.Size - pos)
                throw Error(GetLang("文件写入失败:") " " filePath)
            DllCall("RtlMoveMemory", "ptr", mainBuffer.ptr + pos, "ptr", fileChunk.ptr, "uptr", fileChunk.Size)
            pos += fileChunk.Size

            if (report)
                report(GetLang("正在打包文件"), Floor(100 * pos / totalSize))
        }

        ; 保存到文件
        if (report)
            report(GetLang("正在保存配置包"))
        if (pos < mainBuffer.Size)
            mainBuffer.Size := pos
        tmp := outputFile "." DllCall("GetCurrentProcessId", "UInt") "." A_TickCount "." Random(1000, 9999) ".tmp"
        try {
            file := FileOpen(tmp, "w", "CP0")
            try {
                if (file.RawWrite(mainBuffer) != mainBuffer.Size)
                    throw Error(GetLang("文件写入失败:") " " outputFile)
            } finally file.Close()
            FileMove(tmp, outputFile, replace)
        } finally {
            if (FileExist(tmp))
                try FileDelete(tmp)
        }
        return true
    }

    static AvailableOutput(path) {
        SplitPath(path, , &parent, &ext, &stem)
        loop {
            if !FileExist(path)
                return path
            path := RmtPaths.Join(parent, stem " (" A_Index ")." ext)
        }
    }

    ; 解包二进制文件为文件夹
    static UnpackFile(packedFile, outputFolder, callback := "", &unpackedNames := unset, profile := false) {
        packedFile := RmtPaths.Native(packedFile)
        outputFolder := RmtPaths.Full(outputFolder)
        if !FileExist(packedFile)
            throw Error(GetLang("打包文件不存在:") packedFile)

        if callback
            callback(GetLang("正在检查配置文件"))

        file := FileOpen(packedFile, "r", "CP0")
        fileSize := file.Length
        if (fileSize > this.MAX_TOTAL_SIZE + 16 * 1024 * 1024) {
            file.Close()
            throw Error(GetLang("打包文件解压后总大小超过上限，已中止解包"))
        }
        data := Buffer(fileSize)
        bytesRead := file.RawRead(data, fileSize)  ; 读取指定字节数
        file.Close()

        if bytesRead != fileSize
            throw Error(GetLang("文件读取不完整，期望") fileSize GetLang("字节，实际读取") bytesRead GetLang("字节"))

        if (data.Size >= 4 && StrGet(data, 4, "cp0") == "RMTC")
            throw Error(GetLang("不支持加密配置包，请选择未加密的 .rmt 文件。"))

        ; 解析文件头
        headerInfo := this._ParseHeader(data)
        if !headerInfo
            throw Error(GetLang("无效的打包文件格式"))

        pos := headerInfo.endPos
        totalSize := data.Size
        ; 整包校验通过前不创建目录、不删除版本标记、不覆盖原文件。
        entries := []
        parsed := 0
        fileNames := Map()
        fileNames.CaseSense := false
        extractedSize := 0
        this._RejectReparsePoint(outputFolder)
        while pos < totalSize {
            if (++parsed > this.MAX_FILE_COUNT)
                throw Error(GetLang("打包文件条目数超过上限，已中止解包"))
            entry := this._ParseFile(data, pos)
            if !entry
                throw Error(GetLang("无效的打包文件格式"))
            originalPath := entry.path
            ; 旧包仅对截图目录直属、无扩展名的 PNG 补后缀，仍按最终路径查重和校验。
            if (entry.dir = "Images\ScreenShot" && RegExMatch(entry.name, "^[^.\\]+(?<! )$")
                && IsScreenshotPng(data.Ptr + entry.offset, entry.size)) {
                entry.name .= ".png"
                entry.path .= ".png"
            }
            pos := entry.nextPos
            extractedSize += entry.size
            if (extractedSize > this.MAX_TOTAL_SIZE)
                throw Error(GetLang("打包文件解压后总大小超过上限，已中止解包"))
            ; 旧配置可能混有缓存或其他附件。仍检查路径和计数，禁止写出非白名单文件。
            if !this._ValidateEntry(entry.path, profile)
                continue
            if fileNames.Has(entry.path)
                throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " entry.path)
            fileNames[entry.path] := originalPath
            entries.Push(entry)
        }
        if (!entries.Length || (headerInfo.count != -1 && parsed != headerInfo.count))
            throw Error(GetLang("无效的打包文件格式"))
        required := 0
        for entry in entries {
            required += entry.size
            path := outputFolder
            relative := ""
            parts := StrSplit(entry.path, "\")
            for i, segment in parts {
                path .= "\" segment
                relative .= (relative = "" ? "" : "\") segment
                this._RejectReparsePoint(path)
                attr := FileExist(path)
                isFolder := i < parts.Length
                if ((isFolder && fileNames.Has(relative)) || (attr && !!InStr(attr, "D") != isFolder))
                    throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " entry.path)
            }
        }

        if profile
            Cfg_RequireSpace(outputFolder, required)
        ; 先提交目标方案尚在队列的旧值，避免延迟写盘覆盖解包结果。
        Compat_FlushProfile(outputFolder)
        DirCreate(outputFolder)
        ; 覆盖解包无版本旧包时，不继承目标目录残留的新版本标记。
        versionPath := Compat_VersionFile(outputFolder)
        this._RejectReparsePoint(versionPath)
        if (FileExist(versionPath))
            FileDelete(versionPath)
        CfgInvalidate(versionPath)

        ; 包含宏表的配置包以包内宏操作为准，避免复用目标方案的同号指令。
        if (fileNames.Has("MacroFile.toml") || fileNames.Has("MacroFile.ini")) {
            for name in ["MacroFile.toml", "MacroFile.ini", "SubMacroFile.toml", "SubMacroFile.ini"] {
                path := RmtPaths.Join(outputFolder, name)
                if (!fileNames.Has(name) && FileExist(path)) {
                    this._RejectReparsePoint(path)
                    FileDelete(path)
                    CfgInvalidate(path)
                    TomlUtil_Invalidate(path)
                }
            }
        }

        for fileInfo in entries {
            ; 创建子目录（如果需要）
            fileDir := RmtPaths.Join(outputFolder, fileInfo.dir)
            if (fileInfo.dir != "")
                DirCreate(fileDir)

            ; 写入文件
            outputPath := RmtPaths.Join(outputFolder, fileInfo.path)
            out := FileOpen(outputPath, "w")
            try {
                if (fileInfo.size && out.RawWrite(data.Ptr + fileInfo.offset, fileInfo.size) != fileInfo.size)
                    throw Error(GetLang("文件写入失败:") " " fileInfo.path)
            } finally out.Close()
            if (RegExMatch(fileInfo.path, "i)\.toml$")) {
                CfgInvalidate(outputPath)
                TomlUtil_Invalidate(outputPath)
            }

            if callback {
                progress := Round((fileInfo.nextPos / totalSize) * 100)
                callback(GetLang("正在解包文件"), progress)
            }
        }

        unpackedNames := fileNames
        return true
    }

    static _RejectReparsePoint(path) {
        attrs := DllCall("GetFileAttributesW", "str", path, "uint")
        if (attrs != 0xFFFFFFFF && attrs & 0x400)
            throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " path)
    }

    ; 私有方法
    ; 旧版只读标识和版本，跳过中间的 8 字节运行计时。用标记区分旧包与带条目数的新包。
    static COUNT_MARKER := 0x524D434E
    static _CreateHeader(count) {
        header := Buffer(16)
        ; 文件标识符 (4字节)
        StrPut("RMPK", header, 4, "cp0")
        NumPut("uint", count, "uint", this.COUNT_MARKER, header, 4)
        ; 容器格式版本 (4字节)，配置版本存放在包内 RmtVersion.toml
        NumPut("uint", 1, header, 12)
        return header
    }

    static _ParseHeader(data) {
        ; 检查文件标识符
        if data.Size < 4 || StrGet(data, 4, "cp0") != "RMPK"
            return false

        ; 校验版本号
        if data.Size < 16 || NumGet(data, 12, "uint") != 1
            return false

        count := NumGet(data, 8, "uint") == this.COUNT_MARKER ? NumGet(data, 4, "uint") : -1
        return { endPos: 16, count: count }
    }

    ; 校验条目路径与扩展名（防路径穿越 / 危险文件，P0）
    static _ValidateEntry(name, skipUnsupported := false) {
        static RESERVED := "CON,PRN,AUX,NUL,COM1,COM2,COM3,COM4,COM5,COM6,COM7,COM8,COM9,LPT1,LPT2,LPT3,LPT4,LPT5,LPT6,LPT7,LPT8,LPT9"

        if (name = "")
            throw Error(GetLang("打包文件包含空路径，已中止解包"))
        if RegExMatch(name, '[<>:"/|?*]')
            throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " name)
        ; 拒绝控制字符
        loop parse name
            if (Ord(A_LoopField) < 32)
                throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " name)
        ; 拒绝 Windows 保留设备名
        for seg in StrSplit(name, "\") {
            if (!StrLen(seg) || RegExMatch(seg, "[ .]$"))
                throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " name)
            base := seg
            dot := InStr(base, ".", , 1)
            if dot
                base := SubStr(base, 1, dot - 1)
            if (InStr("," RESERVED ",", "," RTrim(base) ",") || RegExMatch(base, "i)^(COM|LPT)[¹²³]$"))
                throw Error(GetLang("打包文件包含非法路径，已中止解包:") " " name)
        }
        ; 扩展名白名单
        ; 旧版导出会打包手动停用的定时文件，按原文件名保留备份。
        if (name = "TimingFile.bak")
            return true
        dot := InStr(name, ".", , -1)
        if dot && InStr("," this.ALLOWED_EXT ",", "," SubStr(name, dot + 1) ",")
            return true
        if skipUnsupported
            return false
        throw Error(GetLang("打包文件包含不允许的文件类型，已中止解包:") " " name)
    }

    static _GetAllFiles(folderPath, configOnly := false) {
        files := []
        ; 反馈只取根层配置，资源目录中的图片、文件及同扩展名附件都不打包。
        extensions := configOnly ? "ini,toml,json" : this.ALLOWED_EXT
        loop files RmtPaths.Join(folderPath, "*"), configOnly ? "F" : "R" {
            ; 迁移备份等非配置文件留在本地，避免生成解包器会拒收的配置包。
            if (InStr("," extensions ",", "," StrLower(A_LoopFileExt) ","))
                files.Push(A_LoopFileFullPath)
        }
        return files
    }

    static _AddFile(relativePath, filePath) {
        ; 文件头格式: [文件名长度(4字节)][文件名][文件大小(8字节)][文件数据]
        fileNameLen := StrPut(relativePath, "utf-8")
        nameBuffer := Buffer(fileNameLen)
        StrPut(relativePath, nameBuffer, "utf-8")

        fileData := FileRead(filePath, "RAW")

        chunk := Buffer(4 + fileNameLen + 8 + fileData.Size)
        NumPut("uint", fileNameLen, chunk, 0)           ; 文件名长度
        DllCall("RtlMoveMemory", "ptr", chunk.ptr + 4, "ptr", nameBuffer.ptr, "uint", fileNameLen) ; 文件名
        NumPut("uint64", fileData.Size, chunk, 4 + fileNameLen) ; 文件大小
        DllCall("RtlMoveMemory", "ptr", chunk.ptr + 4 + fileNameLen + 8, "ptr", fileData.ptr, "uint", fileData.Size) ; 文件数据

        return chunk
    }

    static _ParseFile(data, startPos) {
        if startPos + 12 > data.Size ; 至少需要文件名长度(4) + 文件大小(8)
            return false

        ; 读取文件名长度
        nameLen := NumGet(data, startPos, "uint")
        if (nameLen < 2 || nameLen > 131072 || startPos + 4 + nameLen + 8 > data.Size)
            return false

        nameOffset := startPos + 4
        if NumGet(data, nameOffset + nameLen - 1, "uchar") != 0
            return false
        fileName := StrGet(data.Ptr + nameOffset, nameLen - 1, "UTF-8")
        if StrPut(fileName, "UTF-8") != nameLen
            return false

        ; 读取文件大小
        fileSize := NumGet(data, startPos + 4 + nameLen, "int64")

        ; 单文件大小上限（防止异常大文件直接分配内存）
        if (fileSize < 0 || fileSize > this.MAX_FILE_SIZE)
            throw Error(GetLang("打包文件包含超过大小上限的条目，已中止解包"))

        ; 计算数据位置
        dataStart := startPos + 4 + nameLen + 8
        dataEnd := dataStart + fileSize

        if dataEnd > data.Size
            return false

        ; 分离目录和文件名
        splitPos := InStr(fileName, "\", , -1)
        if splitPos {
            fileDir := SubStr(fileName, 1, splitPos - 1)
            fileNameOnly := SubStr(fileName, splitPos + 1)
        } else {
            fileDir := ""
            fileNameOnly := fileName
        }

        return {
            path: fileName,
            dir: fileDir,
            name: fileNameOnly,
            offset: dataStart,
            size: fileSize,
            nextPos: dataEnd
        }
    }
}
