#Requires AutoHotkey v2.0
#Include ..\Shared\StandaloneXaml.ahk

; 文本读写保留原来的 OperType。其余类别以 OperType 存类别、OperMode 存操作。
class FileManagerCommand {
    static ReadWriteModes := Map(
        "读取文件", ["读取全部内容", "逐行读取", "指定行"],
        "写入文件", ["覆盖写入", "追加写入", "追加写入-行", "指定行", "行号自增"],
        "读取Excel", ["单元格", "指定行", "指定列", "指定区域-行", "指定区域-列"],
        "写入Excel", ["单元格", "行号自增", "列号自增", "指定区域-行", "指定区域-列"])
    static Categories := ["文件操作", "文件夹操作", "文件信息", "文件压缩"]
    static Actions := Map(
        "文件操作", ["打开", "创建", "复制", "移动", "重命名", "移至回收站"],
        "文件夹操作", ["打开", "创建", "复制", "移动", "重命名", "移至回收站", "获取文件列表", "获取文件夹列表", "获取所有文件列表"],
        "文件信息", ["是否存在", "文件名", "文件主名", "扩展名", "所在目录", "文件大小", "创建时间", "修改时间", "访问时间"],
        "文件压缩", ["压缩文件", "压缩文件夹", "解压文件"])

    static ConflictModes := ["默认", "弹窗", "覆盖", "跳过", "自动重命名"]
    static HasConflict(kind, action) => this.HasTarget(kind, action) || action == "创建"
    static CreateExtensions := ["txt", "csv", "md", "log", "ini", "json", "xml", "html", "xlsx", "xls", "docx", "doc", "pptx", "ppt"]
    static IsFileCreate(kind, action) => kind == "文件操作" && action == "创建"

    static IsList(kind, action) => kind == "文件夹操作" && (action == "获取文件列表" || action == "获取文件夹列表" || action == "获取所有文件列表")
    static HasTarget(kind, action) => kind == "文件压缩" || action == "复制" || action == "移动" || action == "重命名"
    static IsFolder(kind, action) => kind == "文件夹操作" || action == "压缩文件夹"

    static Run(d, tableItem, index) {
        source := ResolveCmdFilePath(tableItem, index, d.FilePath)
        target := this.HasTarget(d.OperType, d.OperMode) ? GetReplaceVarText(tableItem, index, d.TargetPath) : ""
        result := this.Execute(d.OperType, d.OperMode, source, target, d.IncludeSubdirs,
            d.HasOwnProp("FileExtension") ? d.FileExtension : "", d.HasOwnProp("ConflictMode") ? d.ConflictMode : "默认",
            GetItemByIndex(tableItem, index))
        if (this.IsList(d.OperType, d.OperMode))
            MySetGlobalArray(d.SaveName, result)
        else if (d.OperType == "文件信息")
            MySetGlobalVariable([d.SaveName], [result], false)
    }

    static Path(value) {
        path := RmtPaths.Managed(value)
        if (path == "")
            throw ValueError(GetLang("请输入完整的文件或目录路径"))
        return path
    }

    static Execute(kind, action, source, target := "", recursive := false, extension := "", conflict := "默认", item := "") {
        action := CurrentCommandChoice(action, this.Actions[kind])
        if (this.IsFileCreate(kind, action) && RegExMatch(source, '[\\/]"?$'))
            throw ValueError(GetLang("请输入完整的文件或目录路径"))
        source := this.Path(source)
        if (this.IsFileCreate(kind, action))
            source := this.CreatePath(source, extension)
        attr := FileExist(source)
        if (kind == "文件信息" && action == "是否存在")
            return attr != ""
        folder := this.IsFolder(kind, action)
        if (action == "创建") {
            target := source
            source := ""
        } else {
            if (attr == "")
                throw OSError(2, , source)
            if (kind == "文件信息")
                return this.Info(source, action)
            if (!!InStr(attr, "D") != folder)
                throw OSError(267, , source)
            if (this.IsList(kind, action))
                return this.List(source, action, recursive)
            if (action == "打开") {
                Run(source)
                return ""
            }
            RmtFileTools.Guard(source)
            if (action == "移至回收站") {
                FileRecycle(source)
                return ""
            }
            if (action == "重命名") {
                RmtFileTools.ValidName(target)
                parent := RmtPaths.Parent(source)
                target := RmtPaths.Join(parent, target)
            }
            target := this.Path(target)
        }
        RmtFileTools.Guard(target)
        SplitPath(target, &name)
        RmtFileTools.ValidName(name)
        destFolder := kind == "文件夹操作" || action == "解压文件"
        overwrite := false
        if (existing := FileExist(target)) {
            if (conflict == "默认" || conflict == "弹窗" || conflict == "")
                conflict := this.AskConflict(kind, action, source, target, conflict == "弹窗", item)
            if (IsObject(item) && item.Killed)
                return ""
            switch conflict {
                case "自动重命名":
                    target := this.AvailablePath(target, destFolder)
                case "覆盖":
                    if (source = target)
                        return ""
                    if (!!InStr(existing, "D") != destFolder || (RmtFileTools.Attr(target) & 0x400))
                        throw OSError(183, , target)
                    overwrite := true
                default:
                    return ""
            }
        }
        if (source != "" && ((folder && RmtPaths.Contains(source, target, false))
            || (destFolder && RmtPaths.Contains(target, source, false))))
            throw OSError(87, , target)
        if (action == "创建" && folder) {
            if (!overwrite)
                DirCreate(target)
        } else if (action == "创建" || kind == "文件压缩") {
            if (overwrite)
                this.ReplaceGenerated(source, target, action)
            else if (action == "创建")
                this.CreateFile(target)
            else
                this.Archive(source, target, action)
        } else if (folder) {
            if (overwrite)
                this.MergeFolder(source, target, action != "复制")
            else if (action == "复制")
                DirCopy(source, target)
            else
                DirMove(source, target)
        } else
            this.TransferFile(source, target, action != "复制", overwrite)
        return ""
    }

    static AvailablePath(target, folder) {
        SplitPath(target, &name, &parent, &ext, &stem)
        suffix := !folder && ext != "" && stem != "" ? "." ext : ""
        prefix := suffix == "" ? name : stem
        loop {
            path := RmtPaths.Join(parent, prefix " (" A_Index ")" suffix)
            if (!FileExist(path))
                return path
        }
    }

    static TransferFile(source, target, move, overwrite) {
        if (move) {
            ; MOVEFILE_COPY_ALLOWED 跨卷移动，只有明确覆盖时允许替换。
            if (!DllCall("MoveFileExW", "Str", source, "Str", target, "UInt", 2 | overwrite))
                throw OSError(, , target)
        } else
            FileCopy(source, target, overwrite)
    }

    ; 目录覆盖只替换冲突项，保留其余文件，不跟随目录链接。
    static MergeFolder(source, target, move) {
        if ((RmtFileTools.Attr(source) | RmtFileTools.Attr(target)) & 0x400)
            throw OSError(5, , target)
        for item in RmtFileTools.Entries(source) {
            dest := RmtPaths.Join(target, item.name)
            dir := !!(item.attr & 16)
            prior := FileExist(dest)
            if ((item.attr & 0x400) || (prior && ((RmtFileTools.Attr(dest) & 0x400) || !!InStr(prior, "D") != dir)))
                throw OSError(183, , dest)
            if (dir) {
                if (!prior)
                    DirCreate(dest)
                this.MergeFolder(item.path, dest, move)
            } else
                this.TransferFile(item.path, dest, move, prior != "")
        }
        if (move)
            DirDelete(source)
    }

    ; 先完成生成或解压，再替换已有目标。失败时不提前清空原文件。
    static ReplaceGenerated(source, target, action) {
        SplitPath(target, , &parent, &ext)
        staging := this.StageDirectory(parent)
        temp := RmtPaths.Join(staging, "output" (ext == "" ? "" : "." ext))
        try {
            if (action == "创建")
                this.CreateFile(temp)
            else
                this.Archive(source, temp, action)
            if (action == "解压文件")
                this.MergeFolder(temp, target, true)
            else
                this.TransferFile(temp, target, true, true)
        } finally {
            try DirDelete(staging, true)
        }
    }

    static StageDirectory(parent) {
        staging := RmtPaths.Join(parent, "RMT-" A_TickCount "-" Random(100000, 999999))
        if (!DllCall("CreateDirectoryW", "Str", staging, "Ptr", 0))
            throw OSError()
        return staging
    }

    static DisplaySize(bytes) {
        if (bytes < 1024)
            return bytes " B"
        units := ["KB", "MB", "GB"]
        for i, unit in units {
            bytes /= 1024
            if (Round(bytes, 2) < 1024 || i == units.Length)
                return RTrim(RTrim(Format("{:.2f}", bytes), "0"), ".") " " unit
        }
    }

    static ConflictDetails(path) {
        info := {path: path, folder: !!DirExist(path), size: "", modified: ""}
        if (!info.folder)
            try info.size := this.DisplaySize(FileGetSize(path))
        try info.modified := FormatTime(FileGetTime(path), "yyyy-MM-dd HH:mm:ss")
        return info
    }

    static AskConflict(kind, action, source, target, custom, item) {
        details := {operation: GetLang(kind) " · " GetLang(action), entries: [], note: ""}
        if (source != "")
            details.entries.Push(this.ConflictDetails(source))
        details.entries.Push(this.ConflictDetails(target))
        if (details.entries[-1].folder)
            details.note := GetLang("覆盖会保留目录内其他文件，只替换同名文件。")
        if (!custom) {
            msg := details.operation
            for i, info in details.entries {
                msg .= "`n`n" GetLang(i == details.entries.Length ? "目标路径" : "来源路径") "  " info.path
                if (info.size != "")
                    msg .= "`n" GetLang("文件大小") "  " info.size
                if (info.modified != "")
                    msg .= "`n" GetLang("修改时间") "  " info.modified
            }
            return this.SystemConflict(msg (details.note == "" ? "" : "`n`n" details.note))
        }
        answer := DispatchInputRequest("IB", item, "7", JSON.stringify(details, 0), "", "")
        if (!IsObject(answer) || !answer.Length)
            return "跳过"
        return answer[1] == "sel:1" ? "覆盖" : answer[1] == "sel:3" ? "自动重命名" : "跳过"
    }

    ; Windows 原生任务对话框。TASKDIALOGCONFIG 和 TASKDIALOG_BUTTON 按 1 字节对齐。
    static SystemConflict(msg) {
        title := GetLang("重名处理"), heading := GetLang("目标已存在")
        replace := GetLang("覆盖"), skip := GetLang("跳过")
        p := A_PtrSize, cfg := Buffer(32 + 16*p, 0), buttons := Buffer(2*(4+p), 0)
        NumPut("Int", 101, "Ptr", StrPtr(replace), "Int", 102, "Ptr", StrPtr(skip), buttons)
        NumPut("UInt", cfg.Size, cfg)
        NumPut("UInt", 8, "UInt", 0, "Ptr", StrPtr(title), "Ptr", 0xFFFF, "Ptr", StrPtr(heading),
            "Ptr", StrPtr(msg), "UInt", 2, "Ptr", buttons.Ptr, "Int", 102, cfg, 4 + 2*p)
        try {
            if (!DllCall("Comctl32\TaskDialogIndirect", "Ptr", cfg, "Int*", &button := 0, "Ptr", 0, "Ptr", 0, "Int"))
                return button == 101 ? "覆盖" : "跳过"
        }
        return StandaloneXaml.Message(msg "`n`n" GetLang("文件已存在，是否覆盖？"), title, "YesNo Icon! Default2") == "Yes" ? "覆盖" : "跳过"
    }

    ; 变量展开后只处理文件名，不修改父目录。空选项保留完整路径。
    static CreatePath(path, extension) {
        SplitPath(path, &name, &parent, &ext, &stem)
        RmtFileTools.ValidName(name)
        if (extension == "")
            return path
        valid := false
        for supported in this.CreateExtensions {
            if (supported = extension) {
                valid := true
                break
            }
        }
        if (!valid)
            throw ValueError(GetLang("文件后缀"), , extension)
        if (ext = extension)
            return path
        name := (ext == "" || stem == "" ? name : stem) "." extension
        RmtFileTools.ValidName(name)
        return RmtPaths.Join(parent, name)
    }

    static CreateFile(path) {
        SplitPath(path, , &parent, &ext)
        ext := StrLower(ext)
        static office := Map("xlsx", ["Excel", 51], "xls", ["Excel", 56],
            "docx", ["Word", 12], "doc", ["Word", 0], "pptx", ["PowerPoint", 24], "ppt", ["PowerPoint", 1])
        if (office.Has(ext)) {
            ; 先在同卷独立目录保存，再以禁止覆盖的方式移到目标，避免 Office 覆盖已有文件。
            staging := this.StageDirectory(parent)
            temp := RmtPaths.Join(staging, "blank." ext)
            try {
                this.SaveOfficeFile(temp, office[ext]*)
                FileMove(temp, path, 0)
            } finally {
                try FileDelete(temp)
                try DirDelete(staging)
            }
            return
        }
        static templates := Map("json", "{}", "xml", '<?xml version="1.0" encoding="UTF-8"?><root/>',
            "html", '<!doctype html><html><head><meta charset="utf-8"><title></title></head><body></body></html>')
        h := DllCall("CreateFileW", "Str", path, "UInt", 0x40000000, "UInt", 0, "Ptr", 0, "UInt", 1, "UInt", 0, "Ptr", 0, "Ptr")
        if (h == -1)
            throw OSError()
        try {
            if (templates.Has(ext)) {
                content := templates[ext]
                if (!DllCall("WriteFile", "Ptr", h, "AStr", content, "UInt", StrLen(content), "UInt*", &written := 0, "Ptr", 0) || written != StrLen(content))
                    throw OSError()
            }
        } finally
            DllCall("CloseHandle", "Ptr", h)
    }

    static SaveOfficeFile(path, program, formatId) {
        try app := ComObject(program ".Application")
        catch as err
            throw Error(Format(GetLang("无法启动 {}，请确认已安装。"), program), , err.Message)
        try {
            switch program {
                case "Excel":
                    book := app.Workbooks.Add(-4167) ; xlWBATWorksheet
                    try book.SaveAs(path, formatId)
                    finally book.Close(false)
                case "Word":
                    doc := app.Documents.Add()
                    try doc.SaveAs(path, formatId)
                    finally doc.Close(0)
                case "PowerPoint":
                    deck := app.Presentations.Add(0)
                    try {
                        deck.Slides.Add(1, 12) ; ppLayoutBlank
                        deck.SaveAs(path, formatId)
                    } finally
                        deck.Close()
            }
        } finally {
            ; PowerPoint 可能复用用户窗口，只关闭本次创建的演示文稿。
            if (program != "PowerPoint")
                try app.Quit()
        }
    }

    static List(source, action, recursive) {
        result := [], pending := [RmtPaths.Extended(source)]
        while (pending.Length) {
            for entry in RmtFileTools.Entries(pending.Pop()) {
                folder := entry.attr & 16
                if (folder && recursive && !(entry.attr & 0x400))
                    pending.Push(entry.path)
                if (folder ? action != "获取文件列表" : action != "获取文件夹列表")
                    result.Push(RmtPaths.Plain(entry.path))
            }
        }
        return result
    }

    static Info(source, action) {
        SplitPath(source, &name, &parent, &ext, &stem)
        switch action {
            case "文件名": return name
            case "文件主名": return stem
            case "扩展名": return ext
            case "所在目录": return parent
            case "文件大小": return FileGetSize(source)
            case "创建时间": return FileGetTime(source, "C")
            case "修改时间": return FileGetTime(source, "M")
            case "访问时间": return FileGetTime(source, "A")
        }
    }

    ; 以 UTF-16 十六进制传递路径，避免 PowerShell 解释引号、变量和通配符。
    static Archive(source, target, action) {
        encode(s) {
            hex := ""
            loop StrLen(s)
                hex .= Format("{:04X}", NumGet(StrPtr(s), 2 * (A_Index - 1), "UShort"))
            return hex
        }
        script := "$ErrorActionPreference='Stop'; Add-Type -AssemblyName System.IO.Compression.FileSystem; "
            . "function Decode($v){-join ($v -split '(.{4})' | Where-Object {$_} | ForEach-Object {[char][Convert]::ToInt32($_,16)})}; "
            . "$s=Decode '" encode(source) "'; $t=Decode '" encode(target) "'; "
        switch action {
            case "压缩文件夹": script .= "[IO.Compression.ZipFile]::CreateFromDirectory($s,$t)"
            case "解压文件": script .= "[IO.Compression.ZipFile]::ExtractToDirectory($s,$t)"
            case "压缩文件":
                script .= "$z=[IO.Compression.ZipFile]::Open($t,'Create'); try { [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,$s,[IO.Path]::GetFileName($s)) } finally { $z.Dispose() }"
        }
        if (RunWait('"' RmtPaths.Windows("System32\WindowsPowerShell\v1.0\powershell.exe") '" -NoProfile -NonInteractive -Command "' script '"', , "Hide"))
            throw Error(GetLang("ZIP 操作失败"), , target)
    }
}

FileIONormType(t) {
    static legacy := Map("1", "读取Excel", "2", "写入Excel", "3", "读取文件", "4", "写入文件")
    if (legacy.Has(String(t)))
        return legacy[String(t)]
    t := GetConfigKey(t, ["读取Excel", "写入Excel", "目标标记", "读取文件", "写入文件", "读取文本文件", "写入文本文件", FileManagerCommand.Categories*])
    if (t == "读取文本文件")
        return "读取文件"
    if (t == "写入文本文件")
        return "写入文件"
    return t
}

FileIOIsExcelType(t) {
    t := FileIONormType(t)
    return t == "读取Excel" || t == "写入Excel" || t == "目标标记"
}

FileIOIsTextType(t) {
    t := FileIONormType(t)
    return t == "读取文件" || t == "写入文件"
}

FileIOIsReadType(t) {
    t := FileIONormType(t)
    return t == "读取Excel" || t == "读取文件"
}

FileIOTypeInList(t, arr) {
    t := FileIONormType(t)
    for x in arr {
        if (FileIONormType(x) == t)
            return true
    }
    return false
}

FileIOOperTypes(kind, extraType := "") {
    types := kind == "excel" ? ["读取Excel", "写入Excel", "目标标记"] : ["读取文件", "写入文件"]
    if (kind == "file")
        types.Push(FileManagerCommand.Categories*)
    extra := FileIONormType(extraType)
    if (extra != "" && !FileIOTypeInList(extra, types))
        types := ["读取Excel", "写入Excel", "目标标记", "读取文件", "写入文件"]
    return GetLangArr(types)
}

FileIODefaultMode(operType) {
    if (FileManagerCommand.Actions.Has(operType))
        return FileManagerCommand.Actions[operType][1]
    switch FileIONormType(operType) {
        case "目标标记":
            return "数值条件"
        case "读取Excel", "写入Excel":
            return "单元格"
        case "读取文件":
            return "读取全部内容"
        case "写入文件":
            return "覆盖写入"
        default:
            return "单元格"
    }
}

FileIODefaultResultName(resultType) => resultType == "数组" ? "ResArr" : "Content"

; 仅当结果类型发生变化，且仍使用原类型的默认名称时联动。
FileIOSwitchResultName(name, previous, current) {
    if (current != "" && previous != "" && previous != current && name == FileIODefaultResultName(previous))
        return FileIODefaultResultName(current)
    return name
}

FileIOPositionLabels(mode) {
    switch mode {
        case "指定行", "列号自增":
            return {row: "指定行号", col: "起始列号"}
        case "逐行读取", "行号自增", "指定列":
            return {row: "起始行号", col: "指定列号"}
        case "指定区域", "指定区域-行", "指定区域-列":
            return {row: "起始行号", col: "起始列号"}
        default:
            return {row: "表格行号", col: "表格列号"}
    }
}

FileIOResultType(kind, mode) {
    if (kind == "读取文件")
        return mode == "逐行读取" ? "数组" : "变量"
    if (kind == "读取Excel")
        return mode == "单元格" ? "变量" : "数组"
    if (kind == "文件信息")
        return "变量"
    return FileManagerCommand.IsList(kind, mode) ? "数组" : ""
}

SetFileIOGlobalData(Data) {
    if (Data.SaveName == "")
        return
    result := FileIOResultType(FileIONormType(Data.OperType), Data.OperMode)
    if (result == "变量")
        MySoftData.GlobalVariMap[Data.SaveName] := true
    else if (result == "数组")
        MySoftData.GlobalArrMap[Data.SaveName] := true
}

class ExcelMark {
    static Modes := ["数值条件", "正则匹配"]
    static Ranges := ["单元格", "指定行", "指定列", "指定区域"]
    static HasEndRow(range) => range == "指定列" || range == "指定区域"
    static HasEndCol(range) => range == "指定行" || range == "指定区域"
    static Categories := ["符合条件", "不符合条件"]
    static Scopes := ["单元格", "整行"]
    static Operators := WindowControl.ConditionOperators("number")

    ; 旧文本规则转换为区分大小写的字面量正则，保留原标记方向。
    static UpgradeTextRule(d) {
        literal := "\Q" StrReplace(d.MarkValue, "\E", "\E\\E\Q") "\E"
        switch d.MarkOperator {
            case "等于", "不等于": pattern := "\A" literal "\z"
            case "包含", "不包含": pattern := literal
            case "开头是": pattern := "\A" literal
            case "结尾是": pattern := literal "\z"
            case "为空", "不为空": pattern := "\A\z"
            default: return
        }
        if (d.MarkOperator == "不等于" || d.MarkOperator == "不包含" || d.MarkOperator == "不为空")
            d.MarkWhen := d.MarkWhen == "符合条件" ? "不符合条件" : "符合条件"
        d.MarkValue := pattern
        d.MarkOperator := "等于"
        d.OperMode := "正则匹配"
    }

    static BoundsError(r, c, lastR, lastC, runtime := false) {
        for i, v in [r, c, lastR, lastC] {
            if (!runtime && Trim(v) != "" && !IsNumber(v))
                continue
            if (!IsInteger(v) || v < 1 || v > (Mod(i, 2) ? 1048576 : 16384))
                return "Excel 标记区域无效。"
        }
        if (IsInteger(r) && IsInteger(lastR) && Integer(lastR) < Integer(r))
            return "终止行号必须大于或等于起始行号"
        if (IsInteger(c) && IsInteger(lastC) && Integer(lastC) < Integer(c))
            return "终止列号必须大于或等于起始列号"
        return ""
    }

    static RuleError(d) {
        if (d.MarkRange != "单元格" && !this.HasEndRow(d.MarkRange) && !this.HasEndCol(d.MarkRange))
            return "Excel 标记区域无效。"
        if (!RegExMatch(d.MarkColor, "^#[a-fA-F0-9]{6}$"))
            return "背景色应为 #RRGGBB。"
        if ((d.MarkScope != "单元格" && d.MarkScope != "整行")
            || (d.MarkWhen != "符合条件" && d.MarkWhen != "不符合条件"))
            return "条件运算符无效。"
        if (d.OperMode == "正则匹配") {
            if (d.MarkValue == "")
                return "正则表达式不能为空"
            try RegExMatch("", d.MarkValue)
            catch
                return "正则表达式无效。"
            return ""
        }
        if (d.OperMode != "数值条件" || (d.MarkLogic != "且" && d.MarkLogic != "或"))
            return "条件运算符无效。"
        if (!(d.MarkConditions is Array) || !d.MarkConditions.Length)
            return "至少保留一个条件"
        for entry in d.MarkConditions {
            if (!IsObject(entry) || !entry.HasOwnProp("Op") || !entry.HasOwnProp("Value"))
                return "条件运算符无效。"
            valid := false
            for op in this.Operators {
                if (op == entry.Op) {
                    valid := true
                    break
                }
            }
            if (!valid)
                return "条件运算符无效。"
            if (!IsNumber(entry.Value) && !RegExMatch(entry.Value, "^\{[^{}]+\}$"))
                return "值应为数值或 {变量}。"
        }
        return ""
    }

    static Matches(cell, d) {
        if (d.OperMode == "正则匹配")
            return RegExMatch(cell.Text, d.MarkValue) != 0
        value := cell.Value2
        if (!IsNumber(value))
            return false
        all := d.MarkLogic == "且"
        for entry in d.MarkConditions {
            if (WindowControl.CompareValue(value, entry.Value, entry.Op, "number") != all)
                return !all
        }
        return all
    }

    ; 先完成判断，防止后面的公式或显示文本受到本次着色影响。
    static Targets(sheet, d, item, r, c, lastR, lastC) {
        rows := d.MarkScope == "整行", wanted := d.MarkWhen == "符合条件"
        targets := []
        loop lastR - r + 1 {
            row := r + A_Index - 1
            loop lastC - c + 1 {
                if (item.Killed)
                    return []
                col := c + A_Index - 1
                cell := sheet.Cells(row, col)
                endRow := row, endCol := col
                ; 合并区域只判断一次。部分落在范围外的合并区域不参与标记。
                if (cell.MergeCells) {
                    area := cell.MergeArea
                    if (area.Row != row || area.Column != col)
                        continue
                    endRow += area.Rows.Count - 1
                    endCol += area.Columns.Count - 1
                    if (endRow > lastR || endCol > lastC)
                        continue
                }
                if (this.Matches(cell, d) != wanted)
                    continue
                if (rows) {
                    targets.Push(row)
                    break
                }
                ; 同一行连续命中的单元格合并写入，减少 Excel 调用。
                if (targets.Length && targets[-1].row == row && targets[-1].endRow == endRow
                    && targets[-1].endCol == col - 1)
                    targets[-1].endCol := endCol
                else
                    targets.Push({row: row, col: col, endRow: endRow, endCol: endCol})
            }
        }
        return targets
    }

    static Run(d, tableItem, index) {
        item := tableItem.Items[index]
        coords := []
        for field in ["RowVar", "ColVar", "RowEndVar", "ColEndVar"] {
            if ((field == "RowEndVar" && !this.HasEndRow(d.MarkRange))
                || (field == "ColEndVar" && !this.HasEndCol(d.MarkRange))) {
                coords.Push(coords[A_Index - 2])
                continue
            }
            if (!TryGetTabVarValue(&v, tableItem, index, d.%field%, true))
                return false
            coords.Push(v)
        }
        try {
            err := this.BoundsError(coords[1], coords[2], coords[3], coords[4], true)
            if (err == "")
                err := this.RuleError(d)
            if (err == "" && d.OperMode == "数值条件") {
                ; 每次执行只解析一次阈值，不改写宏中保存的变量引用。
                resolved := []
                for entry in d.MarkConditions {
                    threshold := GetReplaceVarText(tableItem, index, entry.Value)
                    if (!IsNumber(threshold))
                        throw Error(GetLang("条件值必须为数字。"))
                    resolved.Push({Op: entry.Op, Value: Number(threshold)})
                }
                d := d.Clone()
                d.MarkConditions := resolved
            }
            if (err != "")
                throw Error(GetLang(err))
            path := ResolveCmdFilePath(tableItem, index, d.FilePath)
            sheetId := GetReplaceVarText(tableItem, index, d.NameOrSerial, false)
            lock := ExcelWorkbookLock(path, item)
            if (!lock.handle)
                return false
            if (RuntimeChoice.Key("ExcelBackend", MainSoftData.ExcelBackend) == "AHK（兼容）")
                ExcelOpenWorkbook(lock.path, true, &app, &closeBackground, &book)
            else {
                editor := GetRmtExcelEditor()
                book := editor.OpenMarkWorkbook(lock.path)
            }
            sheet := book.Sheets(IsInteger(sheetId) ? Integer(sheetId) : sheetId)
            sheet.Calculate()
            targets := this.Targets(sheet, d, item, coords*)
            if (item.Killed)
                return false
            rgb := d.MarkColor
            color := Integer("0x" SubStr(rgb, 6, 2) SubStr(rgb, 4, 2) SubStr(rgb, 2, 2))
            for t in targets {
                target := d.MarkScope == "整行" ? sheet.Rows(t)
                    : sheet.Range(sheet.Cells(t.row, t.col), sheet.Cells(t.endRow, t.endCol))
                target.Interior.Color := color
            }
            if (targets.Length)
                book.Save()
            return true
        } catch as e {
            failure := e is ExcelElevationRequired
                ? GetLang("若目标工作簿在管理员权限的 Excel 中打开，请以管理员身份运行 RMT 后重试。") : e.Message
        } finally {
            try {
                if (IsSet(editor))
                    editor.CloseMarkWorkbook()
                else if (IsSet(closeBackground) && closeBackground)
                    ExcelCloseBackgroundWorkbook(book ?? "", app)
            } finally {
                if (IsSet(lock))
                    lock.Close()
            }
        }
        RmtDialog.Info(GetLang("写入失败：") failure)
        return false
    }
}

ReadExcel(Data, tableItem, index) {
    FilePath := ResolveCmdFilePath(tableItem, index, Data.FilePath)
    sheet := GetReplaceVarText(tableItem, index, Data.NameOrSerial, false)
    item := IsObject(tableItem) ? tableItem.Items[index] : ""
    HasRow := TryGetTabVarValue(&Row, tableItem, index, Data.RowVar, true)
    HasCol := TryGetTabVarValue(&Col, tableItem, index, Data.ColVar, true)
    if (!HasRow || !HasCol)
        return
    Row := Integer(Row), Col := Integer(Col)

    switch Data.OperMode {
        case "单元格":
            IsOk := ExcelCellToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalVariable([Data.SaveName], [ResArr], false)
        case "指定行":
            IsOk := ExcelRowToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定列":
            IsOk := ExcelColToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定区域-行":
            HasRowEnd := TryGetTabVarValue(&RowEnd, tableItem, index, Data.RowEndVar, true)
            HasColEnd := TryGetTabVarValue(&ColEnd, tableItem, index, Data.ColEndVar, true)
            if (!HasRowEnd || !HasColEnd)
                return
            RowEnd := Integer(RowEnd), ColEnd := Integer(ColEnd)
            err := CheckExcelRegionBounds(Row, Col, RowEnd, ColEnd)
            if (err != "") {
                RMTErrorShow(err, RMT_LV_WARN, "宏")
                return
            }
            IsOk := ExcelRangeRowToRead(FilePath, sheet, Row, Col, RowEnd, ColEnd, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定区域-列":
            HasRowEnd := TryGetTabVarValue(&RowEnd, tableItem, index, Data.RowEndVar, true)
            HasColEnd := TryGetTabVarValue(&ColEnd, tableItem, index, Data.ColEndVar, true)
            if (!HasRowEnd || !HasColEnd)
                return
            RowEnd := Integer(RowEnd), ColEnd := Integer(ColEnd)
            err := CheckExcelRegionBounds(Row, Col, RowEnd, ColEnd)
            if (err != "") {
                RMTErrorShow(err, RMT_LV_WARN, "宏")
                return
            }
            IsOk := ExcelRangeColToRead(FilePath, sheet, Row, Col, RowEnd, ColEnd, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
    }
}

; 指定区域：终止行/列 >= 起始；且行或列至少有一侧终止 > 起始（禁止单单元格）
; 字面量才校验；变量名则跳过（运行时再判）
CheckExcelRegionBounds(rowStart, colStart, rowEnd, colEnd) {
    hasRow := IsInteger(rowStart) && IsInteger(rowEnd)
    hasCol := IsInteger(colStart) && IsInteger(colEnd)
    if (hasRow) {
        r1 := Integer(rowStart), r2 := Integer(rowEnd)
        if (r2 < r1)
            return GetLang("终止行号必须大于或等于起始行号")
    }
    if (hasCol) {
        c1 := Integer(colStart), c2 := Integer(colEnd)
        if (c2 < c1)
            return GetLang("终止列号必须大于或等于起始列号")
    }
    if (hasRow && hasCol) {
        r1 := Integer(rowStart), r2 := Integer(rowEnd)
        c1 := Integer(colStart), c2 := Integer(colEnd)
        if (r2 == r1 && c2 == c1)
            return GetLang("指定区域无效：终止行与终止列不能同时等于起始（至少一侧终止大于起始）")
    }
    return ""
}

WriteExcel(Data, tableItem, index) {
    FilePath := ResolveCmdFilePath(tableItem, index, Data.FilePath)
    sheet := GetReplaceVarText(tableItem, index, Data.NameOrSerial, false)
    item := IsObject(tableItem) ? tableItem.Items[index] : ""
    range := Data.OperMode == "指定区域-行" || Data.OperMode == "指定区域-列"
    Content := range ? "" : GetReplaceVarText(tableItem, index, Data.Content)
    hasRowValue := TryGetTabVarValue(&RowValue, tableItem, index, Data.RowVar)
    hasColValue := TryGetTabVarValue(&ColValue, tableItem, index, Data.ColVar)
    if (!hasRowValue || !hasColValue)
        return
    RowValue := Integer(RowValue), ColValue := Integer(ColValue)

    switch Data.OperMode {
        case "单元格":
            ExcelCellToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "行号自增":
            ExcelRowToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "列号自增":
            ExcelColToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "指定区域-行":
            hasArray := TryGetArrValue(&Arr, Data.ArrName)
            if (hasArray) {
                ExcelRangeRowToWrite(FilePath, sheet, RowValue, ColValue, Arr, item)
            }
        case "指定区域-列":
            hasArray := TryGetArrValue(&Arr, Data.ArrName)
            if (hasArray) {
                ExcelRangeColToWrite(FilePath, sheet, RowValue, ColValue, Arr, item)
            }
    }
}

ReadTextFile(Data, tableItem, index) {
    FilePath := ResolveCmdFilePath(tableItem, index, Data.FilePath)
    switch Data.OperMode {
        case "读取全部内容":
            Content := FileRead(FilePath, Data.Encoding)
            MySetGlobalVariable([Data.SaveName], [Content], false)
        case "逐行读取", "指定行":
            if (!TryGetTabVarValue(&row, tableItem, index, Data.TextRowVar) || !IsInteger(row) || row < 1)
                return
            multiple := Data.OperMode == "逐行读取"
            result := multiple ? [] : ""
            ; Loop Read 使用线程编码。退出时还原，避免影响同一宏后续指令。
            previous := A_FileEncoding
            try {
                FileEncoding(Data.Encoding)
                loop read, FilePath {
                    if (A_Index < row)
                        continue
                    if (!multiple) {
                        result := A_LoopReadLine
                        break
                    }
                    result.Push(A_LoopReadLine)
                }
            } finally FileEncoding(previous)
            if (multiple)
                MySetGlobalArray(Data.SaveName, result)
            else
                MySetGlobalVariable([Data.SaveName], [result], false)
    }
}

WriteTextFile(Data, tableItem, index) {
    FilePath := ResolveCmdFilePath(tableItem, index, Data.FilePath)
    Content := GetReplaceVarText(tableItem, index, Data.Content)

    switch Data.OperMode {
        case "覆盖写入":
            FileObj := FileOpen(FilePath, "w", Data.Encoding)
            if !FileObj
                RMTErrorShow("文件打开失败: " FilePath, RMT_LV_ERROR, "宏")

            FileObj.Write(Content)
            FileObj.Close()
        case "追加写入":
            FileObj := FileOpen(FilePath, "a", Data.Encoding)
            FileObj.Write(Content)
            FileObj.Close()
        case "追加写入-行":
            FileObj := FileOpen(FilePath, "a", Data.Encoding)
            FileObj.Write("`r`n")
            FileObj.Write(Content)
            FileObj.Close()
        case "指定行", "行号自增":
            if (!TryGetTabVarValue(&row, tableItem, index, Data.TextRowVar) || !IsInteger(row) || row < 1)
                return
            lines := FileExist(FilePath) ? StrSplit(FileRead(FilePath, Data.Encoding), "`n", "`r") : []
            if (Data.OperMode == "行号自增") {
                while (row <= lines.Length && lines[row] != "")
                    row++
            }
            while (lines.Length < row)
                lines.Push("")
            lines[row] := Content
            file := FileOpen(FilePath, "w", Data.Encoding)
            try {
                for i, line in lines {
                    if (i < lines.Length)
                        file.WriteLine(line)
                    else
                        file.Write(line)
                }
            } finally {
                file.Close()
            }
    }
}
