#Requires AutoHotkey v2.0

; 软件目录由入口确定，不跟随 SetWorkingDir。主程序与更新器默认使用脚本目录，
; Worker 在启动时显式选择上级目录。宏传入的相对路径保留原工作目录语义。
class RmtPaths {
    static Root := A_ScriptDir
    static ScriptFile => A_ScriptFullPath
    static Interpreter => A_AhkPath

    static App(relative := "") => this.Join(this.Root, relative)
    static Script(relative := "") => this.Join(A_ScriptDir, relative)
    static Working(relative := "") => this.Join(A_WorkingDir, relative)
    static Windows(relative := "") => this.Join(A_WinDir, relative)
    ; 仅用于系统原生工具。进程内加载的 DLL 仍走当前进程的系统目录。
    static NativeSystem(relative := "") => this.Join(this.Windows(A_PtrSize == 4 && A_Is64bitOS ? "Sysnative" : "System32"), relative)

    static Desktop(relative := "") => this.Join(A_Desktop, relative)
    static Temp(relative := "") => this.Join(A_Temp, relative)
    static AppData(relative := "") => this.Join(A_AppData, relative)
    static Programs => A_Programs
    static Startup => A_Startup
    static ProgramFiles => A_ProgramFiles
    static ProgramFilesX86 => EnvGet("ProgramFiles(x86)")
    static ProgramFilesX64 => EnvGet("ProgramW6432")
    static ProgramData => EnvGet("ProgramData")
    static TempDirs => [EnvGet("TEMP"), EnvGet("TMP")]
    static LocalAppData => EnvGet("LOCALAPPDATA")

    static Image(relative := "") => this.App(this.Join("Images", relative))
    static Sponsor(name := "") => this.Image(this.Join("Sponsor", name))
    static Avatar(relative) => this.Image(this.Join("Avatars", relative))

    static Profile(name, relative := "") => this.Join(this.App("Setting\" name), relative)

    static Cache(relative := "") {
        dir := this.App("Cache")
        try if (!DirExist(dir))
            DirCreate(dir)
        return this.Join(dir, relative)
    }

    ; 部分 .NET 工具无法从网络共享加载依赖。只在共享运行时暂存程序，
    ; 用户数据仍留在原目录，独立进程目录避免并发覆盖。
    static ToolDir(name) {
        if (!this.IsUnc(this.Plain(this.Root)))
            return this.Cache(name)
        localDir := this.LocalAppData
        if (!this.IsDrivePath(localDir))
            throw Error("LOCALAPPDATA")
        base := this.Join(localDir, "RMT\Cache")
        DirCreate(base)
        dir := this.Join(base, name "-" DllCall("GetCurrentProcessId") "-" A_TickCount "-" Random(1, 2147483647))
        if (!DllCall("CreateDirectoryW", "Str", dir, "Ptr", 0))
            throw OSError()
        OnExit((*) => this._RemoveToolDir(dir))
        return dir
    }

    static _RemoveToolDir(dir) {
        try DirDelete(dir, true)
    }

    ; CLR LoadFrom 可能拒绝 UNC 程序集。按内容隔离版本，保留依赖的相对布局。
    ; 程序集加载后会锁定到进程退出，多个 Worker 共用同一份只读副本。
    static Assembly(path, dependencies*) {
        if (!this.IsUnc(this.Plain(path)))
            return path
        SplitPath(path, &name, &base)
        files := Map(name, this.FileSha256(path))
        key := files[name]
        for relative in dependencies {
            source := this.Join(base, relative)
            if (FileExist(source)) {
                files[relative] := this.FileSha256(source)
                key .= "-" SubStr(files[relative], 1, 16)
            }
        }
        if (!this.IsDrivePath(this.LocalAppData))
            throw Error("LOCALAPPDATA")
        dir := this.Join(this.LocalAppData, "RMT\Cache\CLR\" key)
        for relative, digest in files {
            dest := this.Join(dir, relative)
            if (FileExist(dest) && this.FileSha256(dest) == digest)
                continue
            DirCreate(this.Parent(dest))
            temp := dest "." ProcessExist() "." A_TickCount
            try {
                FileCopy(this.Join(base, relative), temp)
                if (this.FileSha256(temp) != digest)
                    throw Error("SHA256", , relative)
                try FileMove(temp, dest, 1)
                catch as e {
                    if (!FileExist(dest) || this.FileSha256(dest) != digest)
                        throw e
                }
            } finally {
                try FileDelete(temp)
            }
        }
        return this.Join(dir, name)
    }

    static FileSha256(path) {
        provider := 0, hash := 0
        if (!DllCall("advapi32\CryptAcquireContextW", "Ptr*", &provider, "Ptr", 0, "Ptr", 0, "UInt", 24, "UInt", 0xF0000000))
            throw OSError()
        try {
            if (!DllCall("advapi32\CryptCreateHash", "Ptr", provider, "UInt", 0x800C, "Ptr", 0, "UInt", 0, "Ptr*", &hash))
                throw OSError()
            stream := FileOpen(path, "r", "CP0")
            data := Buffer(1048576)
            try {
                while (bytes := stream.RawRead(data))
                    if !DllCall("advapi32\CryptHashData", "Ptr", hash, "Ptr", data, "UInt", bytes, "UInt", 0)
                        throw OSError()
            } finally stream.Close()
            digest := Buffer(32), size := 32
            if (!DllCall("advapi32\CryptGetHashParam", "Ptr", hash, "UInt", 2, "Ptr", digest, "UInt*", &size, "UInt", 0))
                throw OSError()
            text := ""
            loop size
                text .= Format("{:02x}", NumGet(digest, A_Index - 1, "UChar"))
            return text
        } finally {
            if (hash)
                DllCall("advapi32\CryptDestroyHash", "Ptr", hash)
            DllCall("advapi32\CryptReleaseContext", "Ptr", provider, "UInt", 0)
        }
    }

    ; 选择不存在的目标时向上查找，按实际挂载点和当前用户的磁盘配额计算。
    static AvailableBytes(dir) {
        dir := this.Full(dir)
        while !DirExist(dir) {
            if this.IsRoot(dir)
                return
            parent := this.Parent(dir)
            if parent == "" || parent = dir
                return
            dir := parent
        }
        free := 0
        if !DllCall("Kernel32\GetDiskFreeSpaceExW", "Str", RTrim(dir, "\") "\", "Int64*", &free, "Ptr", 0, "Ptr", 0)
            return
        return free
    }

    static PathMap() {
        paths := Map()
        paths.CaseSense := "Off"
        return paths
    }

    static Separators(path) => StrReplace(path, "/", "\")

    ; Join 只拼接子路径，不允许后一个参数替换根目录。可接受绝对路径的字段用 Resolve。
    static Join(base, relative) {
        base := this.Separators(base)
        if (relative == "")
            return base
        return RTrim(base, "\") "\" LTrim(this.Separators(relative), "\")
    }

    static Resolve(base, path) {
        path := this.Native(path)
        return (path == "" || this.IsAbsolute(path)) ? path : this.Join(base, path)
    }

    ; 目录比较按完整分段进行。保留扩展前缀作为树节点键，比较时兼容两种写法。
    static Key(path) => RTrim(this.Directory(path), "\")

    static IsRoot(path) {
        p := this.Plain(this.Key(path))
        return this.IsDriveRoot(p) || this.IsShareRoot(p)
    }

    static Contains(base, path, includeSelf := true) {
        root := this.Plain(this.Key(base))
        child := this.Plain(this.Key(path))
        return root != "" && ((includeSelf && child = root) || InStr(child, root "\", false) == 1)
    }

    ; 仅从已经枚举到的文件中截取相对名，不允许目录外的路径进入导出清单。
    static RelativeTo(path, base) {
        root := this.Plain(this.Key(base))
        child := this.Plain(this.Key(path))
        if (!this.Contains(root, child, false) || RegExMatch(child, "(?:^|\\)\.{1,2}(?:\\|$)"))
            throw ValueError("RelativeTo", , path)
        return SubStr(child, StrLen(root) + 2)
    }

    static Parent(path) {
        SplitPath(this.Native(path), , &dir)
        return dir
    }

    ; 文件管理只接受完整、无通配符的路径。先识别扩展前缀，再检查共享根和各段。
    static Managed(value, allowBraces := false) {
        path := this.Plain(this.Native(value))
        if (!this.IsAbsolute(path) || InStr(path, "/") || InStr(SubStr(path, 3), ":")
            || RegExMatch(path, '[\x00-\x1F*?"<>|]') || RegExMatch(path, "(?:^|\\)\.{1,2}(?:\\|$)")
            || (!allowBraces && RegExMatch(path, "\{[^{}]*\}")))
            return ""
        return this.Directory(path)
    }

    static ValidName(name) {
        return name != "" && StrLen(name) <= 255 && !RegExMatch(name, '[<>:"/\\|?*\x00-\x1F]')
            && !RegExMatch(name, "[. ]$") && !RegExMatch(name, "i)^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)")
    }

    ; FileInstall 找不到资源时会留下 0 字节文件，FileExist 仍为真，不能据此认为提取成功。
    static HasData(path) {
        if (path == "" || !FileExist(path))
            return false
        try
            return FileGetSize(path) > 0
        return false
    }

    static Bundled(dest, rel) {
        if (this.HasData(dest))
            return dest
        src := this.App(rel)
        if (!this.HasData(src))
            src := this.Script(rel)
        if (!this.HasData(src))
            return ""
        try {
            parent := this.Parent(dest)
            if (parent != "")
                DirCreate(parent)
            if (FileExist(dest))
                FileDelete(dest)
            FileCopy(src, dest, 1)
        }
        if (this.HasData(dest))
            return dest
        return src
    }

    static Full(path) {
        path := this.Native(path)
        buf := Buffer(32768 * 2)
        n := DllCall("GetFullPathNameW", "Str", path, "UInt", 32768, "Ptr", buf, "Ptr", 0, "UInt")
        if (!n)
            throw OSError()
        if (n >= 32768)
            throw OSError(206)
        return StrGet(buf, n, "UTF-16")
    }

    static Directory(path) {
        p := this.Separators(path)
        ; 保留 UNC 开头的两个反斜杠和盘符根目录。
        p := RegExReplace(p, "(?<!^)\\{2,}", "\")
        return this.IsDriveRoot(p) ? p : RTrim(p, "\")
    }

    static Clean(path) {
        p := this.Directory(path)
        if (RegExMatch(p, "(?:^|\\)\.{1,2}(?:\\|$)"))
            try return this.Full(p)
        return p
    }

    ; WPF 的 Source 也接受相对资源及已有 URI，不能重复编码。
    static AppImage(path) {
        if (path != "" && !InStr(path, ":") && !RegExMatch(path, "^[\\/]"))
            path := this.App(path)
        return this.ImageSource(path)
    }

    static ImageSource(path) {
        path := this.Native(path)
        if (this.IsUnc(path) || (this.IsDrivePath(path) && (InStr(path, "#") || InStr(path, "%"))))
            return this.FileUri(path)
        return StrReplace(path, "\", "/")
    }

    ; 聊天附件使用独立协议，固定前缀之后的两个斜杠属于 UNC 地址。
    static ChatLink(path) {
        p := StrReplace(String(path), "\", "/")
        p := StrReplace(p, "%", "%25")
        p := StrReplace(p, ")", "%29")
        p := StrReplace(p, "(", "%28")
        p := StrReplace(p, " ", "%20")
        return "rmtfile:///" p
    }

    static ChatPath(url) {
        p := String(url)
        p := RegExReplace(p, "i)^rmtfile:/{0,3}", "")
        p := StrReplace(p, "%20", " ")
        p := StrReplace(p, "%28", "(")
        p := StrReplace(p, "%29", ")")
        p := StrReplace(p, "%25", "%")
        p := StrReplace(p, "/", "\")
        return p
    }

    static FileUri(path) {
        p := StrReplace(this.Plain(this.Native(path)), "\", "/")
        if (this.IsUnc(p)) {
            slash := InStr(p, "/",, 3)
            if (slash > 3)
                return "file:" SubStr(p, 1, slash - 1) this.Encode(SubStr(p, slash))
        }
        return this.IsDrivePath(p) ? "file:///" this.Encode(p) : ""
    }

    ; UTF-8 百分号编码，保留路径分隔符与盘符。
    static Encode(s) {
        buf := Buffer(StrPut(s, "UTF-8"))
        StrPut(s, buf, "UTF-8")
        out := "", i := 0
        while (i < buf.Size - 1) {
            b := NumGet(buf, i, "UChar")
            if ((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
                || b = 0x2F || b = 0x3A || b = 0x2D || b = 0x5F || b = 0x2E || b = 0x7E)
                out .= Chr(b)
            else
                out .= Format("%{:02X}", b)
            i++
        }
        return out
    }

    static IsUnc(path) => RegExMatch(path, "^[\\/]{2}") != 0
    static IsDrivePath(path) => RegExMatch(path, "i)^[a-z]:[\\/]") != 0
    static IsDriveRoot(path) => RegExMatch(path, "i)^[a-z]:[\\/]?$") != 0
    static IsShareRoot(path) => RegExMatch(path, "^[\\/]{2}[^\\/]+[\\/][^\\/]+[\\/]?$") != 0

    ; 仅限接受扩展路径的 Windows API 使用，界面和配置始终使用普通路径。
    static Plain(path) {
        if (SubStr(path, 1, 8) = "\\?\UNC\")
            return "\\" SubStr(path, 9)
        return SubStr(path, 1, 4) == "\\?\" ? SubStr(path, 5) : path
    }

    static Extended(path) {
        return SubStr(path, 1, 2) == "\\" ? "\\?\UNC\" SubStr(path, 3) : "\\?\" path
    }

    static IsAbsolute(path) => this.IsDrivePath(path) || RegExMatch(path, "^[\\/]{2}[^\\/]+[\\/][^\\/]+(?:[\\/]|$)") != 0

    static Native(path) {
        candidate := path
        if (SubStr(path, 1, 1) == '"' && SubStr(path, -1) == '"')
            candidate := SubStr(path, 2, -1)
        return this.IsAbsolute(candidate) ? StrReplace(candidate, "/", "\") : path
    }

    ; 运行指令还接受网址、Shell 动词和命令行。只转换首个文件参数。
    static RunTarget(command) {
        if (!RegExMatch(command, 'i)^(\s*(?:(?:\*\S+|find|explore|open|edit|print|properties)\s+)?)("([^"]+)"|(\S+))', &m))
            return command
        file := m[3] != "" ? m[3] : m[4]
        if (!this.IsAbsolute(file) || !InStr(file, "/"))
            return command
        file := this.Native(file)
        return m[1] (m[3] != "" ? '"' file '"' : file) SubStr(command, m.Len + 1)
    }
}
