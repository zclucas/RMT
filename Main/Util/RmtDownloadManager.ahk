#Requires AutoHotkey v2.0

class RmtDownloadManager {
    static PollIntervalMs := 500
    static ExitGraceMs := 5000 ; 给下载子进程收尾时间，单位毫秒。
    static StillActiveExitCode := 259 ; Win32 STILL_ACTIVE，不能当作下载结果。
    static jobs := Map()
    static queue := []
    static MaxConcurrent := 4
    static active := Map()
    static timer := ""

    ; 仅由用户下载操作调用；底层队列仍保留在线状态校验。
    static ConfirmOnline(owner := 0) {
        global SettingFile, SettingSection, MyMainWin
        if (MainSoftData.HasProp("IsDataReport") && MainSoftData.IsDataReport)
            return true
        if (!RmtDialog.Confirm(GetLang("在线功能未开启，是否开启在线功能并下载？"), GetLang("下载"), owner))
            return false
        MainSoftData.IsDataReport := true
        CfgWrite(1, SettingFile, SettingSection, "IsDataReport")
        Cfg_FlushFile(SettingFile)
        if (IsSet(MyMainWin) && IsObject(MyMainWin))
            try MyMainWin.ui.Update("ChkDataReport", "IsChecked", "True")
        RmtUpdate.SyncHelp()
        ReportRMTStatus("online-enabled")
        return true
    }

    static RequireOnline() {
        if (!MainSoftData.HasProp("IsDataReport") || !MainSoftData.IsDataReport)
            throw Error(GetLang("请在“设置”中勾选“在线功能”后使用扩展下载。"))
    }

    static Enqueue(name, urls, targetPath, minBytes := 0, timeoutSec := 7200, onComplete := 0, resourceCatalog := "") {
        this.RequireOnline()
        if (!IsObject(urls))
            urls := [String(urls)]
        if (urls.Length > 1) {
            selected := RmtDownloadSource.Choose(Format(GetLang("请选择“{}”的下载源。"), name), GetLang("下载"), urls)
            if (selected == "")
                return ""
            urls := [selected]
        }
        previousCritical := A_IsCritical
        Critical("On")
        try return this.Enqueue_Locked(name, urls, targetPath, minBytes, timeoutSec, onComplete, resourceCatalog)
        finally Critical(previousCritical)
    }

    static Enqueue_Locked(name, urls, targetPath, minBytes := 0, timeoutSec := 7200, onComplete := 0, resourceCatalog := "") {
        this.RequireOnline()
        if (!IsObject(urls))
            urls := [String(urls)]
        if (urls.Length != 1 || targetPath == "")
            throw Error("Download requires one selected URL and a target path")

        SplitPath(targetPath, , &targetDir)
        if (targetDir != "")
            DirCreate(targetDir)
        id := StrLower(targetPath)
        resumeIndex := this.jobs.Has(id) && FileExist(targetPath ".part")
            && this.jobs[id].HasOwnProp("urlIndex")
            ? this.jobs[id].urlIndex : 1
        if (this.jobs.Has(id)) {
            job := this.jobs[id]
            if (job.status == "queued" || job.status == "downloading")
                return id
            if (job.status == "completed" && this._FileReady(targetPath, minBytes)) {
                job.onComplete := onComplete
                this._Notify(job)
                return id
            }
            ; 用户改选下载来源后从所选站点开始，不能沿用旧来源的索引及断点。
            if (job.urls.Length && job.urls[1] != urls[1]) {
                for path in [job.partPath, job.partPath ".unpacked", job.partPath ".volume", job.partPath ".progress", job.headersPath]
                    if (FileExist(path))
                        FileDelete(path)
                resumeIndex := 1
            }
        } else {
            job := {id: id, createdAt: A_TickCount}
        }

        job.name := name
        job.urls := urls.Clone()
        job.targetPath := targetPath
        job.partPath := targetPath ".part"
        job.headersPath := targetPath ".headers"
        job.minBytes := Max(0, Integer(minBytes))
        job.timeoutSec := Max(1, Integer(timeoutSec))
        job.onComplete := onComplete
        job.resourceCatalog := resourceCatalog
        job.urlIndex := Min(Max(1, resumeIndex), job.urls.Length)
        job.pid := 0
        job.processHandle := 0
        job.receivedBytes := 0
        job.expectedBytes := 0
        job.error := ""
        job.status := "queued"
        this.jobs[id] := job

        if (this._FileReady(targetPath, job.minBytes)) {
            job.status := "completed"
            job.receivedBytes := FileGetSize(targetPath)
            job.expectedBytes := job.receivedBytes
            this._Notify(job)
            return id
        }

        this.queue.Push(id)
        this._StartNext()
        return id
    }

    static Retry(id, sourceUrl := "") {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!this.jobs.Has(id))
                return false
            job := this.jobs[id]
            if (job.status != "completed" && job.status != "failed" && job.status != "cancelled")
                return false
            this.RequireOnline()
            this._DeleteJobFiles(job)
            this.Enqueue(job.name, sourceUrl == "" ? job.urls : [sourceUrl], job.targetPath, job.minBytes, job.timeoutSec, job.onComplete, job.resourceCatalog)
            return true
        } finally Critical(previousCritical)
    }

    static Delete(id) {
        previousCritical := A_IsCritical
        Critical("On")
        try {
            if (!this.jobs.Has(id))
                return false
            job := this.jobs[id]
            if (job.status != "completed" && job.status != "failed" && job.status != "cancelled")
                return false
            this._DeleteJobFiles(job)
            this.jobs.Delete(id)
            return true
        } finally Critical(previousCritical)
    }

    static _DeleteJobFiles(job) {
        paths := [job.headersPath, job.partPath, job.partPath ".unpacked", job.partPath ".volume", job.partPath ".progress", job.targetPath]
        try {
            ; 先确认全部文件可删除，避免目标正在使用时先丢掉断点文件。
            for path in paths {
                if (InStr(path, "*") || InStr(path, "?") || InStr(FileExist(path), "D"))
                    throw Error(GetLang("下载目标不是文件，无法删除"))
                if (!FileExist(path))
                    continue
                handle := DllCall("CreateFileW", "Str", path, "UInt", 0x10000, "UInt", 0,
                    "Ptr", 0, "UInt", 3, "UInt", 0x80, "Ptr", 0, "Ptr")
                if (handle == -1)
                    throw OSError(A_LastError)
                DllCall("CloseHandle", "Ptr", handle)
            }
            for path in paths
                if (FileExist(path))
                    FileDelete(path)
        } catch OSError as problem {
            if (problem.Number == 32 || problem.Number == 33 || problem.Number == 1224)
                throw Error(GetLang("正在使用，无法删除"))
            throw Error(GetLang("删除失败") "：" problem.Message)
        }
    }

    static Cancel(id) {
        previousCritical := A_IsCritical
        Critical("On")
        try return this.Cancel_Locked(id)
        finally Critical(previousCritical)
    }

    static Cancel_Locked(id) {
        if (!this.jobs.Has(id))
            return false
        job := this.jobs[id]
        if (job.status == "queued") {
            job.status := "cancelled"
            this._Notify(job)
            return true
        }
        if (job.status != "downloading")
            return false
        if (job.pid && ProcessExist(job.pid))
            try ProcessClose(job.pid)
        this._CloseProcessHandle(job)
        try FileDelete(job.partPath ".progress")
        try FileDelete(job.partPath ".volume")
        try FileDelete(job.headersPath)
        job.status := "cancelled"
        this.active.Delete(job.id)
        this._Notify(job)
        this._StartNext()
        return true
    }

    static Snapshot() {
        result := []
        for id, job in this.jobs
            result.Push(job)
        return result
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

    static _FileReady(path, minBytes) {
        if (RmtAssetMissing(path))
            return false
        try return FileGetSize(path) >= minBytes
        return false
    }

    static _StartNext() {
        previousCritical := A_IsCritical
        Critical("On")
        try return this._StartNext_Locked()
        finally Critical(previousCritical)
    }

    static _StartNext_Locked() {
        while (this.queue.Length && this.active.Count < this.MaxConcurrent) {
            id := this.queue.RemoveAt(1)
            if (!this.jobs.Has(id))
                continue
            job := this.jobs[id]
            if (job.status != "queued")
                continue
            if (this._FileReady(job.targetPath, job.minBytes)) {
                job.status := "completed"
                job.receivedBytes := FileGetSize(job.targetPath)
                job.expectedBytes := job.receivedBytes
                this._Notify(job)
                continue
            }
            this.active[id] := job
            if (!this._StartUrl(job))
                this._FailJob(job, GetLang("无法启动下载进程"))
        }
        if (this.active.Count > 0 && this.timer == "") {
            this.timer := ObjBindMethod(this, "_Poll")
            SetTimer(this.timer, this.PollIntervalMs)
        } else if (this.active.Count == 0 && this.timer != "") {
            SetTimer(this.timer, 0)
            this.timer := ""
        }
    }

    static _StartUrl(job) {
        if (job.urlIndex > job.urls.Length)
            return false
        try FileDelete(job.partPath ".progress")
        try FileDelete(job.partPath ".volume")
        try FileDelete(job.headersPath)
        job.receivedBytes := 0
        job.expectedBytes := 0
        try {
            cmd := RmtAssetDownloadCommand(job.urls[job.urlIndex], job.partPath, job.headersPath, job.timeoutSec, job.resourceCatalog)
            Run(cmd, A_WorkingDir, "Hide", &pid)
            job.pid := pid
            job.processHandle := DllCall("OpenProcess", "UInt", 0x1000, "Int", false, "UInt", pid, "Ptr")
            job.startedAt := A_TickCount
            job.status := "downloading"
            return true
        } catch as error {
            job.error := error.Message
            return false
        }
    }

    static _Poll() {
        previousCritical := A_IsCritical
        Critical("On")
        try return this._Poll_Locked()
        finally Critical(previousCritical)
    }

    static _Poll_Locked() {
        ; Snapshot before callbacks can complete/cancel/enqueue other jobs.
        running := []
        for id, job in this.active
            running.Push(job)
        for job in running {
            if (this.active.Has(job.id) && job.status == "downloading")
                this._PollJob(job)
        }
        this._StartNext()
    }

    static _PollJob(job) {
        try job.receivedBytes := RmtDownloadReceivedBytes(job.partPath)
        if (!job.expectedBytes)
            job.expectedBytes := RmtDownloadContentLength(job.headersPath)

        if (A_TickCount - job.startedAt > job.timeoutSec * 1000 + this.ExitGraceMs) {
            if (job.pid && ProcessExist(job.pid))
                try ProcessClose(job.pid)
            this._CloseProcessHandle(job)
            this._FailJob(job, GetLang("下载超时"))
            return
        }

        exitCode := this.StillActiveExitCode
        hasExitCode := job.processHandle
            ? DllCall("GetExitCodeProcess", "Ptr", job.processHandle, "UInt*", &exitCode, "Int")
            : false
        if (hasExitCode && exitCode == this.StillActiveExitCode)
            return
        if (!hasExitCode && job.pid && ProcessExist(job.pid))
            return

        this._CloseProcessHandle(job)
        if ((hasExitCode && exitCode == 0)
            && this._FileReady(job.partPath, job.minBytes)) {
            try {
                FileMove(job.partPath, job.targetPath, true)
                job.receivedBytes := FileGetSize(job.targetPath)
                job.expectedBytes := job.receivedBytes
                job.status := "completed"
                job.error := ""
                this._FinishActive(job)
                return
            } catch as error {
                this._FailJob(job, error.Message)
                return
            }
        }
        this._FailJob(job, hasExitCode
            ? Format(GetLang("下载失败，错误码 {}"), exitCode) : GetLang("下载文件无效"))
    }

    static _FailJob(job, error) {
        this._CloseProcessHandle(job)
        job.error := error
        try FileDelete(job.partPath ".progress")
        try FileDelete(job.partPath ".volume")
        try FileDelete(job.headersPath)
        try FileDelete(job.partPath ".unpacked")
        job.status := "failed"
        this._FinishActive(job)
    }

    static _FinishActive(job) {
        this.active.Delete(job.id)
        this._Notify(job)
        this._StartNext()
    }

    static _Notify(job) {
        ; 完成状态由下载列表展示；回调仅处理校验、解压或加载及错误。
        if (IsObject(job.onComplete)) {
            try job.onComplete.Call(job)
            catch as error
                RMTErrorShow("下载完成回调失败：" error.Message, RMT_LV_WARN, "RmtDownloadManager")
        }
    }

    static _CloseProcessHandle(job) {
        if (job.processHandle) {
            DllCall("CloseHandle", "Ptr", job.processHandle)
            job.processHandle := 0
        }
    }
}

; 主程序内嵌脚本，发行版不依赖源码目录；独立进程可被下载取消直接终止。
RmtAssetDownloadCommand(url, path, headers, timeoutSec, resourceCatalog := "") {
    global RMT_VERSION
    resourceTag := resourceCatalog != "" ? resourceCatalog : "v" RMT_VERSION "_" (A_PtrSize == 8 ? "x64" : "x86")
    static script := ""
    if (script == "" || !FileExist(script)) {
        dir := A_Temp "\RMT-AssetDownload-" DllCall("GetCurrentProcessId")
        DirCreate(dir)
        script := dir "\Download.ps1"
        FileInstall("Main\Util\RmtDownloadFile.ps1", script, true)
        FileInstall("Main\Util\RmtParallelDownload.ps1", dir "\RmtParallelDownload.ps1", true)
    }
    powershell := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
    return '"' powershell '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' script
        . '" -Url "' url '" -Path "' path '" -Headers "' headers '" -TimeoutSec ' timeoutSec
        . ' -ResourceTag "' resourceTag '"'
}
