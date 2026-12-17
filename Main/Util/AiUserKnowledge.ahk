#Requires AutoHotkey v2.0

; 由设置页显式导入，或由用户直接维护目录。模型只读取已生成的正文。
class AiUserKnowledge {
    static Root := RmtPaths.Script("Docs\MyKnowledge")
    static IndexPath => RmtPaths.Join(this.Root, "知识库索引.md")
    static Extensions := "md|txt|csv|tsv|png|jpg|jpeg|doc|docx|docm|xls|xlsx|xlsm|ppt|pptx|pptm"
    static Watch := 0
    static Process := 0
    static Pending := false
    static Failed := false
    static Rebuild := false
    static OpenWhenReady := false
    static Importing := false

    static Start() {
        OnExit(ObjBindMethod(this, "Stop"))
        SetTimer(ObjBindMethod(this, "Poll"), 1000)
    }

    static Stop(*) {
        if (this.Watch)
            DllCall("FindCloseChangeNotification", "Ptr", this.Watch)
        if (this.Process)
            DllCall("CloseHandle", "Ptr", this.Process)
        this.Watch := this.Process := 0
    }

    static Status() {
        if (this.Failed)
            return GetLang("索引更新失败")
        if (this.Process || this.Pending)
            return GetLang("正在更新索引")
        try date := FormatTime(FileGetTime(this.IndexPath, "M"), "yyyy-MM-dd HH:mm")
        catch
            date := GetLang("无")
        return GetLang("更新日期") "`n" date
    }

    static RefreshStatus() {
        global MyMainWin
        if (!IsSet(MyMainWin))
            return
        try MyMainWin.ui.Update("AiKnowledgeDate", "Text", this.Status())
    }

    static UpdateIndex(rebuild := false) {
        this.Pending := true
        this.Rebuild := this.Rebuild || rebuild
        this.Failed := false
        this.RefreshStatus()
        this.Poll()
    }

    static Poll(*) {
        if (this.Importing)
            return
        try {
            if (!DirExist(this.Root) && this.Watch) {
                DllCall("FindCloseChangeNotification", "Ptr", this.Watch)
                this.Watch := 0
            }
            if (!this.Watch) {
                DirCreate(this.Root)
                handle := DllCall("FindFirstChangeNotificationW", "Str", this.Root, "Int", 1, "UInt", 0x1B, "Ptr")
                if (handle == -1 || handle == 0xFFFFFFFF)
                    throw OSError()
                this.Watch := handle
                this.Pending := true
            }
            if (DllCall("WaitForSingleObject", "Ptr", this.Watch, "UInt", 0) == 0) {
                if (!DllCall("FindNextChangeNotification", "Ptr", this.Watch))
                    throw OSError()
                this.Pending := true
            }
            if (this.Process) {
                if (DllCall("WaitForSingleObject", "Ptr", this.Process, "UInt", 0) == 258)
                    return
                DllCall("GetExitCodeProcess", "Ptr", this.Process, "UInt*", &code := 0)
                DllCall("CloseHandle", "Ptr", this.Process)
                this.Process := 0
                if (code)
                    throw Error("KnowledgeIndex.ps1 (" code ")")
                this.RefreshStatus()
            }
            if (!this.Pending) {
                if (this.OpenWhenReady) {
                    this.OpenWhenReady := false
                    Run('notepad.exe "' this.IndexPath '"')
                }
                return
            }
            this.Pending := this.Failed := false
            script := RmtPaths.Script("Main\Util\KnowledgeIndex.ps1")
            if (A_IsCompiled) {
                DirCreate(RmtPaths.Script("Cache\AI"))
                script := RmtPaths.Script("Cache\AI\KnowledgeIndex.ps1")
                FileInstall "Main\Util\KnowledgeIndex.ps1", script, true
            }
            mode := this.Rebuild ? " -Rebuild" : ""
            Run('"' RmtPaths.Windows("System32\WindowsPowerShell\v1.0\powershell.exe") '" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "' script '" -IndexPath "' this.IndexPath '"' mode, , "Hide", &pid)
            this.Rebuild := false
            this.Process := DllCall("OpenProcess", "UInt", 0x101000, "Int", 0, "UInt", pid, "Ptr")
            if (!this.Process)
                throw OSError()
            this.RefreshStatus()
        } catch as e {
            if (!this.Failed)
                RMTLogDiag("自定义知识库", e.Message, RMT_LV_WARN)
            this.Failed := true
            this.OpenWhenReady := false
            this.RefreshStatus()
        }
    }

    static Files() {
        result := Map()
        try index := FileRead(this.IndexPath, "UTF-8")
        catch
            return result
        loop parse index, "`n", "`r" {
            if (!RegExMatch(A_LoopField, "^- \[(.+)\]\(\.rmt-index/([A-F0-9]{64})\.md\) ", &m))
                continue
            if (RegExMatch(m[1], "(^|\\)\.\.(\\|$)|^\\|:") || !FileExist(RmtPaths.Join(this.Root, m[1])))
                continue
            result[RmtPaths.Join(this.Root, ".rmt-index\" m[2] ".md")] := RmtPaths.Join(this.Root, m[1])
        }
        return result
    }

    static Action(action, *) {
        try {
            DirCreate(this.Root)
            switch action {
                case "refresh":
                    this.UpdateIndex(true)
                case "folder":
                    Run('"' this.Root '"')
                case "index":
                    ; 导入后立即点击时，等本轮清单写完再打开。
                    this.OpenWhenReady := true
                    if (!FileExist(this.IndexPath) || this.Failed)
                        this.UpdateIndex()
                    else
                        this.Poll()
                case "directory":
                    path := FileSelect("D", , GetLang("添加目录"))
                    if (path != "")
                        this.AddSources([path], true)
                case "file":
                    filter := "*." StrReplace(this.Extensions, "|", ";*.")
                    selected := FileSelect("M3", , GetLang("添加文件"), GetLang("自定义知识库") " (" filter ")")
                    if (selected.Length)
                        this.AddSources(selected)
            }
        } catch as e {
            RmtDialog.Info(e.Message)
        }
    }

    ; 先把原件复制到个人知识库，批量复制结束后统一重建文件列表。
    static AddSources(paths, directory := false) {
        count := 0
        this.Importing := true
        try {
            for path in paths {
                if (directory) {
                    path := RmtPaths.Clean(path)
                    if (path == "" || RmtPaths.IsRoot(path) || RmtPaths.Contains(path, this.Root) || RmtPaths.Contains(this.Root, path))
                        throw Error(GetLang("请选择知识库以外的目录"))
                    SplitPath(path, &name)
                    dest := this.FreePath(RmtPaths.Join(this.Root, name), true)
                    count += this.ImportDirectory(path, dest)
                } else
                    count += this.ImportFile(path, this.Root)
            }
        } finally {
            this.Importing := false
            ; 部分文件复制失败时，已成功复制的文件仍需入库。
            this.UpdateIndex()
        }
        if (!count && !directory)
            RmtDialog.Info(GetLang("没有可导入的知识库文件"))
        return count
    }

    static FreePath(path, directory := false) {
        SplitPath(path, &name, &dir, &ext, &stem)
        if (directory)
            stem := name, ext := ""
        candidate := path
        while FileExist(candidate)
            candidate := RmtPaths.Join(dir, stem " (" A_Index ")" (ext == "" ? "" : "." ext))
        return candidate
    }

    static ImportDirectory(source, dest) {
        ; 保留所选目录及空子目录。仅索引器负责筛选可检索格式。
        DirCreate(dest)
        count := 0
        loop files RmtPaths.Join(source, "*"), "FD" {
            if ((DllCall("GetFileAttributesW", "Str", A_LoopFileFullPath, "UInt") & 0x400) || RmtPaths.Contains(this.Root, A_LoopFileFullPath) || A_LoopFileName == ".rmt-index")
                continue
            if (InStr(A_LoopFileAttrib, "D"))
                count += this.ImportDirectory(A_LoopFileFullPath, RmtPaths.Join(dest, A_LoopFileName))
            else
                count += this.ImportFile(A_LoopFileFullPath, dest)
        }
        return count
    }

    static ImportFile(source, dest) {
        source := RmtPaths.Clean(source)
        SplitPath(source, &name)
        if (SubStr(name, 1, 2) == "~$" || RmtPaths.Contains(this.Root, source))
            return 0
        DirCreate(dest)
        target := RmtPaths.Join(dest, name)
        if (target = this.IndexPath && !FileExist(target))
            target := RmtPaths.Join(dest, "知识库索引 (1).md")
        FileCopy(source, this.FreePath(target))
        return 1
    }
}
