#Requires AutoHotkey v2.0

; 所有操作使用 Unicode 扩展路径；不经过 cmd、通配符或 Shell 路径归一化。
class RmtFileTools {
    static Path(path) {
        if (SubStr(path, 1, 1) == '"' && SubStr(path, -1) == '"')
            path := SubStr(path, 2, -1)
        if (SubStr(path, 1, 8) == "\\?\UNC\")
            path := "\\" SubStr(path, 9)
        else if (SubStr(path, 1, 4) == "\\?\")
            path := SubStr(path, 5)
        if (!RegExMatch(path, "i)^(?:[A-Z]:\\|\\\\[^\\]+\\[^\\]+(?:\\|$))") || InStr(path, "/")
            || RegExMatch(path, '[\x00-\x1F*?"<>|]') || InStr(SubStr(path, 3), ":")
            || RegExMatch(path, "(?:^|\\)\.{1,2}(?:\\|$)"))
            throw ValueError(GetLang("请输入完整的文件或目录路径"))
        path := RegExMatch(path, "i)^[A-Z]:\\$") ? path : RTrim(path, "\")
        return SubStr(path, 1, 2) == "\\" ? "\\?\UNC\" SubStr(path, 3) : "\\?\" path
    }

    static Display(path) => SubStr(path, 1, 8) == "\\?\UNC\" ? "\\" SubStr(path, 9) : SubStr(path, 5)
    static Attr(path) => DllCall("GetFileAttributesW", "Str", path, "UInt")

    static Guard(path) {
        plain := this.Display(path)
        if (RegExMatch(plain, "i)^[A-Z]:\\?$") || RegExMatch(plain, "^\\\\[^\\]+\\[^\\]+$"))
            throw Error(GetLang("不能操作磁盘或共享根目录"))
    }

    static Entries(dir) {
        result := [], data := Buffer(592, 0)
        h := DllCall("FindFirstFileW", "Str", dir "\*", "Ptr", data, "Ptr")
        if (h == -1) {
            if (A_LastError != 2)
                throw OSError()
            return result
        }
        try {
            loop {
                name := StrGet(data.Ptr + 44, 260, "UTF-16")
                if (name != "." && name != "..")
                    result.Push({name:name, path:dir "\" name, attr:NumGet(data, 0, "UInt"),
                        size:(NumGet(data, 28, "UInt") << 32) | NumGet(data, 32, "UInt"),
                        stamp:NumGet(data, 20, "Int64")})
                if (!DllCall("FindNextFileW", "Ptr", h, "Ptr", data)) {
                    if (A_LastError != 18)
                        throw OSError()
                    break
                }
            }
        } finally DllCall("FindClose", "Ptr", h)
        return result
    }

    static Walk(dir, recursive := false) {
        if (this.Attr(dir) == 0xFFFFFFFF || !(this.Attr(dir) & 16) || (this.Attr(dir) & 0x400))
            throw Error(GetLang("目录不可访问或为链接目录"))
        items := [], pending := [dir]
        while pending.Length {
            current := pending.Pop()
            if (this.Attr(current) & 0x400)
                throw Error(GetLang("目录不可访问或为链接目录"))
            for item in this.Entries(current) {
                if (item.attr & 0x400)
                    continue
                if (item.attr & 16) {
                    if (recursive)
                        pending.Push(item.path)
                } else
                    items.Push(item)
            }
        }
        return items
    }

    static Remove(path, askClose := 0) {
        this.Guard(path)
        attr := this.Attr(path)
        if (attr == 0xFFFFFFFF)
            throw OSError()
        if ((attr & 16) && !(attr & 0x400)) {
            for item in this.Entries(path)
                this.Remove(item.path, askClose)
        }
        fn := attr & 16 ? "RemoveDirectoryW" : "DeleteFileW"
        if (DllCall(fn, "Str", path))
            return
        code := A_LastError
        if (!(attr & 16) && (code == 32 || code == 33 || code == 5) && IsObject(askClose)) {
            processes := this.Owners(path)
            if (processes.Length && askClose.Call(path, processes)) {
                for process in processes
                    this.CloseOwner(process)
                Sleep(200)
                if (DllCall(fn, "Str", path))
                    return
                code := A_LastError
            }
        }
        ; 只读属性可使 DeleteFile 返回拒绝访问；失败时恢复属性。
        if (code == 5 && (attr & 1)) {
            DllCall("SetFileAttributesW", "Str", path, "UInt", attr & ~1)
            if (DllCall(fn, "Str", path))
                return
            code := A_LastError
            DllCall("SetFileAttributesW", "Str", path, "UInt", attr)
        }
        throw OSError(code, , this.Display(path))
    }

    static Owners(path) {
        ; 保持 DLL 已加载，否则独立 DllCall 之间会丢失会话表。
        static library := DllCall("LoadLibraryW", "Str", "Rstrtmgr.dll", "Ptr")
        session := 0, key := Buffer(66, 0), owners := []
        code := DllCall("Rstrtmgr\RmStartSession", "UInt*", &session, "UInt", 0, "Ptr", key, "UInt")
        if (code)
            throw OSError(code)
        try {
            ptrs := Buffer(A_PtrSize), name := Buffer(StrPut(path, "UTF-16") * 2)
            StrPut(path, name, "UTF-16"), NumPut("Ptr", name.Ptr, ptrs)
            code := DllCall("Rstrtmgr\RmRegisterResources", "UInt", session, "UInt", 1, "Ptr", ptrs,
                "UInt", 0, "Ptr", 0, "UInt", 0, "Ptr", 0, "UInt")
            if (code)
                throw OSError(code)
            needed := 0, count := 0, reasons := 0
            loop 5 {
                list := Buffer(Max(1, count) * 668, 0)
                code := DllCall("Rstrtmgr\RmGetList", "UInt", session, "UInt*", &needed, "UInt*", &count,
                    "Ptr", list, "UInt*", &reasons, "UInt")
                if (code != 234)
                    break
                count := needed
            }
            if (code)
                throw OSError(code)
            loop count {
                offset := (A_Index - 1) * 668
                owners.Push({pid:NumGet(list, offset, "UInt"), start:NumGet(list, offset + 4, "Int64"),
                    name:StrGet(list.Ptr + offset + 12, 256, "UTF-16"), type:NumGet(list, offset + 652, "UInt")})
            }
        } finally DllCall("Rstrtmgr\RmEndSession", "UInt", session)
        return owners
    }

    static CloseOwner(process) {
        if (process.pid == DllCall("GetCurrentProcessId") || process.pid <= 4 || process.type > 2)
            throw Error(GetLang("不能关闭系统服务、资源管理器或当前程序"))
        h := DllCall("OpenProcess", "UInt", 0x101001, "Int", false, "UInt", process.pid, "Ptr")
        if (!h)
            throw OSError()
        try {
            times := Buffer(32)
            if (!DllCall("GetProcessTimes", "Ptr", h, "Ptr", times, "Ptr", times.Ptr + 8,
                "Ptr", times.Ptr + 16, "Ptr", times.Ptr + 24))
                throw OSError()
            if (NumGet(times, 0, "Int64") != process.start)
                throw Error(GetLang("占用进程已变化，请重新操作"))
            if (!DllCall("TerminateProcess", "Ptr", h, "UInt", 1))
                throw OSError()
            DllCall("WaitForSingleObject", "Ptr", h, "UInt", 2000)
        } finally DllCall("CloseHandle", "Ptr", h)
    }

    static ValidName(name) {
        if (name == "" || StrLen(name) > 255 || RegExMatch(name, '[<>:"/\\|?*\x00-\x1F]')
            || RegExMatch(name, "[. ]$") || RegExMatch(name, "i)^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)"))
            throw Error(Format(GetLang("无效文件名：{}"), name))
    }

    static Plan(dir, recursive, filter, mode, find, replacement, start, digits) {
        items := this.Walk(dir, recursive), sources := Map(), targets := Map(), plan := []
        sources.CaseSense := "Off", targets.CaseSense := "Off"
        ; 按完整路径排序，编号结果可重复预览。
        paths := "", byPath := Map()
        for item in items {
            if (filter != "" && !RegExMatch(item.name, filter))
                continue
            paths .= item.path "`n", byPath[item.path] := item
        }
        index := start
        loop parse Sort(RTrim(paths, "`n")), "`n" {
            if (A_LoopField == "")
                continue
            item := byPath[A_LoopField]
            SplitPath item.path, , &parent, &ext, &stem
            if (mode == 2) {
                name := replacement Format("{:0" digits "d}", index), index += 1
            } else {
                if (find == "")
                    throw Error(GetLang("查找内容不能为空"))
                name := mode == 1 ? RegExReplace(stem, find, replacement) : StrReplace(stem, find, replacement, true)
            }
            name .= ext == "" ? "" : "." ext
            this.ValidName(name)
            target := parent "\" name
            if (item.path == target)
                continue
            if (targets.Has(target))
                throw Error(Format(GetLang("重命名目标冲突：{}"), this.Display(target)))
            targets[target] := true, sources[item.path] := true
            plan.Push({source:item.path, target:target, stamp:item.stamp, size:item.size, stage:0, temp:""})
        }
        for item in plan {
            if (this.Attr(item.target) != 0xFFFFFFFF && !sources.Has(item.target))
                throw Error(Format(GetLang("重命名目标冲突：{}"), this.Display(item.target)))
        }
        return plan
    }

    static Move(source, target) {
        if (!DllCall("MoveFileExW", "Str", source, "Str", target, "UInt", 0))
            throw OSError(, , this.Display(source) " → " this.Display(target))
    }

    static Rename(plan) {
        ; 分两阶段移动，支持交换文件名，绝不覆盖已有目标；异常时尽量回滚。
        try {
            for item in plan {
                data := Buffer(36)
                if (!DllCall("GetFileAttributesExW", "Str", item.source, "Int", 0, "Ptr", data)
                    || NumGet(data, 20, "Int64") != item.stamp
                    || ((NumGet(data, 28, "UInt") << 32) | NumGet(data, 32, "UInt")) != item.size)
                    throw Error(GetLang("文件已变化，请重新预览"))
                SplitPath item.source, , &parent
                loop {
                    item.temp := parent "\.rmt-rename-" DllCall("GetCurrentProcessId") "-" A_TickCount "-" Random(1, 0x7FFFFFFF)
                    if (this.Attr(item.temp) == 0xFFFFFFFF)
                        break
                }
                this.Move(item.source, item.temp), item.stage := 1
            }
            for item in plan
                this.Move(item.temp, item.target), item.stage := 2
        } catch as error {
            failures := ""
            for item in plan {
                if (item.stage == 2) {
                    try this.Move(item.target, item.temp), item.stage := 1
                    catch as rollbackError
                        failures .= "`n" rollbackError.Message
                }
            }
            for item in plan {
                if (item.stage == 1) {
                    try this.Move(item.temp, item.source), item.stage := 0
                    catch as rollbackError
                        failures .= "`n" rollbackError.Message
                }
            }
            throw Error(error.Message (failures == "" ? "" : "`n" GetLang("部分文件无法还原，请核对以下路径") failures))
        }
    }
}

class RmtDiskTools {
    static SafeParents(path, root) {
        SplitPath path, , &parent
        while StrLen(parent) >= StrLen(root) {
            attr := RmtFileTools.Attr(parent)
            if (attr == 0xFFFFFFFF || !(attr & 16) || (attr & 0x400))
                return false
            if (StrLower(parent) == StrLower(root))
                return true
            SplitPath parent, , &parent
        }
        return false
    }

    static Roots(drive) {
        roots := [], seen := Map()
        seen.CaseSense := "Off"
        for path in [EnvGet("TEMP"), EnvGet("TMP"), A_WinDir "\Temp", RmtCacheDir(),
            EnvGet("LOCALAPPDATA") "\D3DSCache", EnvGet("LOCALAPPDATA") "\Microsoft\Windows\INetCache"] {
            if (path == "" || !DirExist(path))
                continue
            path := RmtFileTools.Path(path)
            RmtFileTools.Guard(path)
            if (StrUpper(SubStr(RmtFileTools.Display(path), 1, 2)) != StrUpper(drive))
                continue
            overlap := false
            for root in roots {
                if (InStr(path "\", root "\", false) == 1)
                    overlap := true
            }
            if (!overlap && !seen.Has(path))
            {
                index := roots.Length
                while (index >= 1) {
                    if (InStr(roots[index] "\", path "\", false) == 1)
                        roots.RemoveAt(index)
                    index -= 1
                }
                roots.Push(path), seen[path] := true
            }
        }
        return roots
    }

    static Scan(drive, cancel := 0) {
        files := [], size := 0, skipped := 0
        cutoff := Buffer(8)
        DllCall("GetSystemTimeAsFileTime", "Ptr", cutoff)
        before := NumGet(cutoff, 0, "Int64") - 7 * 86400 * 10000000
        for root in this.Roots(drive) {
            pending := [root]
            while pending.Length {
                dir := pending.Pop()
                Sleep(-1)
                if (IsObject(cancel) && cancel.Call())
                    throw Error(GetLang("已取消"))
                if (!this.SafeParents(dir "\placeholder", root)) {
                    skipped += 1
                    continue
                }
                try entries := RmtFileTools.Entries(dir)
                catch {
                    skipped += 1
                    continue
                }
                for item in entries {
                    if (item.attr & 0x400)
                        continue
                    if (item.attr & 16)
                        pending.Push(item.path)
                    else if (item.stamp < before) {
                        item.root := root
                        files.Push(item), size += item.size
                    }
                }
            }
        }
        ; shellapi.h 仅在 x86 使用 1 字节对齐；x64 的首个 Int64 从偏移 8 开始。
        bin := Buffer(16 + A_PtrSize, 0), NumPut("UInt", bin.Size, bin)
        hr := DllCall("Shell32\SHQueryRecycleBinW", "Str", drive "\", "Ptr", bin, "Int")
        return {drive:drive, files:files, size:size, skipped:skipped,
            binSize:hr == 0 ? NumGet(bin, A_PtrSize, "Int64") : 0, binCount:hr == 0 ? NumGet(bin, A_PtrSize + 8, "Int64") : 0, binError:hr}
    }
}
