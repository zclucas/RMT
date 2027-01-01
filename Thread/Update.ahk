#Requires AutoHotkey v2.0
#Include ..\Main\Shared\Paths.ahk
#Include ..\Main\Shared\StandaloneXaml.ahk
#SingleInstance Off
#NoTrayIcon
#Warn All, Off
#Include ..\Main\Util\JsonUtil.ahk
#Include ..\Main\Util\RmtProgress.ahk
#Include ..\Main\Util\RmtRelease.ahk
#Include ..\Main\Util\RmtReleaseScan.ahk

#Include SupportHistory.ahk

; 旧版替换期间，用户仍可能通过 RMTv1.2.2.exe 等旧快捷方式启动。
; 交给暂存目录中的独立进程恢复，当前进程退出后旧文件才能被还原。
if (A_IsCompiled && RegExMatch(A_ScriptName, "i)^RMTv[\d.F]+\.exe$")) {
    if (!RmtUpdateIsRunning() && !RmtUpdateRecoverAtStartup() && FileExist(RmtPaths.Script("RMT.exe")))
        Run('"' RmtPaths.Script("RMT.exe") '"', RmtPaths.Script())
    ExitApp()
}

if (A_Args.Length && A_Args[1] == "--support-history") {
    try SupportHistory().Run(A_Args)
    catch
        ExitApp(2)
    ExitApp()
}

if (A_Args.Length && A_Args[1] == "--check") {
    if (A_Args.Length != 3)
        ExitApp(2)
    CheckReleases(A_Args[2], A_Args[3])
    ExitApp()
}

SetWorkingDir(RmtPaths.Script())
stage := RmtPaths.Script()
script := RmtPaths.Join(stage, "UpdateFiles.ps1")
parent := 0
engine := 0
mutex := 0
progress := ""
job := ""
closedParent := false
cleanup := false
replacing := false
recovering := A_Args.Length && A_Args[1] == "--recover"
try {
    if (recovering) {
        SplitPath(stage, &folder, &root)
        if (!RegExMatch(folder, "i)^\.rmt-update-[a-f0-9]{32}$"))
            throw ValueError("Invalid recovery directory.")
        job := JSON.parse(FileRead(RmtPaths.Join(stage, "pending.json"), "UTF-8"), , false)
        if (!RegExMatch(job.Original, "i)^RMT(?:v[\d.F]+)?\.exe$"))
            throw ValueError("Invalid RMT installation path")
        job.root := root
        job.original := RmtPaths.Join(root, job.Original)
        job.mode := "recover"
    } else {
        job := JSON.parse(FileRead(RmtPaths.Join(stage, "job.json"), "UTF-8"), , false)
        if (job.mode == "rollback") {
            if !RegExMatch(job.previous, "^\.rmt-update-[a-f0-9]{32}$") || !RegExMatch(job.launcher, "i)^RMT(?:v[\d.F]+)?\.exe$")
                throw ValueError("Invalid rollback request")
        } else {
            package := RmtRelease.Asset(job.name, job.url)
            if (!IsObject(package) || package.arch != job.arch || !(job.mode == "replace" || job.mode == "download"))
                throw ValueError("Invalid update request")
        }
        replacing := job.mode != "download"
        SplitPath(job.original, &exe, &dir)
        if (replacing && (dir != job.root || !RegExMatch(exe, "i)^RMT(?:v[\d.F]+)?\.exe$")))
            throw ValueError("Invalid RMT installation path")
    }
    if (A_IsCompiled) {
        FileInstall "UpdateFiles.ps1", script, true
        FileInstall "..\Main\Util\RmtParallelDownload.ps1", RmtPaths.Join(stage, "RmtParallelDownload.ps1"), true
    }
    cleanup := A_IsCompiled
    ps := RmtPaths.Windows("System32\WindowsPowerShell\v1.0\powershell.exe")
    command := '"' ps '" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' script '"'
    if (job.mode != "download") {
        mutex := RmtUpdateMutex()
        if (!mutex)
            throw Error("Another update is already running.")
    }
    if (replacing || (job.HasProp("portable") && job.portable)) {
        parent := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", job.parent, "Ptr")
        if (!parent && (replacing || ProcessExist(job.parent)))
            throw OSError()
        if (job.engine)
            engine := DllCall("OpenProcess", "UInt", 0x100000, "Int", false, "UInt", job.engine, "Ptr")
    }
    StandaloneXaml.Labels := [UpdateText(job, "是"), UpdateText(job, "否"), UpdateText(job, "确定")]
    StandaloneXaml.Icon := RmtPaths.Join(job.root, "Images\Soft\rabbit.ico")
    title := UpdateText(job, "软件更新")
    phase := recovering ? "正在恢复原程序…" : replacing ? "等待 RMT 退出…" : "正在下载更新包…"
    progress := RmtProgress(title, UpdateText(job, phase), , , true)
    progress.Show()
    if (!recovering) {
        if (FileExist(RmtPaths.Join(stage, "cancel")))
            throw Error("Update canceled.")
        FileAppend("", RmtPaths.Join(stage, "ready"))
    }
    if (parent && replacing) {
        UpdateWait(parent, stage)
        closedParent := true
        if (engine)
            UpdateWait(engine, stage)
    }
    Run(command (recovering ? " -Recover" : ""), stage, "Hide", &transfer)
    previous := ""
    while (ProcessExist(transfer)) {
        current := ""
        try current := FileRead(RmtPaths.Join(stage, "progress.txt"), "UTF-8")
        if (current != "" && current != previous) {
            parts := StrSplit(Trim(current, "`r`n"), "|")
            if (parts.Length >= 2) {
                progress.Report(UpdateText(job, parts[2]), IsNumber(parts[1]) ? Number(parts[1]) : "")
                previous := current
            }
        }
        Sleep(100)
    }
    progress.Close()
    if (!FileExist(RmtPaths.Join(stage, "success")))
        throw Error(FileExist(RmtPaths.Join(stage, "error.txt")) ? FileRead(RmtPaths.Join(stage, "error.txt"), "UTF-8") : "Update process stopped.")
    if (mutex) {
        DllCall("CloseHandle", "Ptr", mutex)
        mutex := 0
    }
    if (job.mode != "download") {
        closedParent := false
        launcher := recovering ? job.original : RmtPaths.Join(job.root, job.mode == "rollback" ? job.launcher : "RMT.exe")
        try UpdateStartRmt(launcher, job.root)
        catch as err
            StandaloneXaml.Message(UpdateText(job, "更新已完成，无法自动启动 RMT。") "`n" err.Message, title, 48)
    } else if (job.HasProp("portable") && job.portable) {
        installed := FileRead(RmtPaths.Join(stage, "installed-path.txt"), "UTF-8")
        if (StandaloneXaml.Message(UpdateText(job, "下载完成，是否启动新版本？选择是将关闭当前软件并打开新版本。") "`n" installed, title, "YesNo Icon? Default1") == "Yes") {
            try UpdateLaunchPortable(stage, installed, parent, engine)
            catch as err
                StandaloneXaml.Message(UpdateText(job, "更新已完成，无法自动启动 RMT。") "`n" err.Message, title, 48)
        }
    } else
        StandaloneXaml.Message(UpdateText(job, "更新包已保存。") "`n" job.path, title, 64)
} catch as err {
    if (IsObject(progress))
        progress.Close()
    if (mutex) {
        DllCall("CloseHandle", "Ptr", mutex)
        mutex := 0
    }
    StandaloneXaml.Message(UpdateText(job, "更新失败。") "`n" err.Message, UpdateText(job, "软件更新"), 16)
    if (closedParent && !FileExist(RmtPaths.Join(stage, "rollback-failed")) && FileExist(job.original))
        try UpdateStartRmt(job.original, job.root)
} finally {
    for handle in [parent, engine, mutex]
        if (handle)
            DllCall("CloseHandle", "Ptr", handle)
    if (cleanup)
        try Run(command " -CleanupPid " ProcessExist(), stage, "Hide")
}
ExitApp()

; 只让自动接续的主进程继承标记，手动启动不受影响。
UpdateStartRmt(path, root) {
    EnvSet("RMT_UPDATE_RESTART", "1")
    try Run('"' path '"', root)
    finally EnvSet("RMT_UPDATE_RESTART", "")
}

; 只有完成弹窗选择“是”才调用；等待结束后启动，避免与旧实例争抢单实例锁。
UpdateLaunchPortable(stage, installed, parent, engine) {
    if (!FileExist(RmtPaths.Join(installed, "RMT.exe")))
        throw Error("The new RMT executable is missing.")
    FileAppend("", RmtPaths.Join(stage, "launch-request"))
    if (parent)
        UpdateWait(parent, stage)
    if (engine)
        UpdateWait(engine, stage)
    UpdateStartRmt(RmtPaths.Join(installed, "RMT.exe"), installed)
}

UpdateText(job, phrase) {
    if (IsObject(job) && job.HasProp("texts") && job.texts.HasProp(phrase))
        return job.texts.%phrase%
    return phrase
}

CheckReleases(stage, version) {
    SplitPath(stage, &folder, &parentDir)
    SplitPath(RmtPaths.Script(), , &appDir)
    if (parentDir != RmtPaths.Join(appDir, "Cache") || !RegExMatch(folder, "^RMT-Update-\d+-\d+-\d+$"))
        return
    response := {assets: [], error: ""}
    try {
        current := RmtRelease.Version(version)
        if (!IsObject(current))
            throw ValueError("Invalid RMT version.")
        response.assets := RmtReleaseScan.FetchReleases(current)
    } catch as err
        response.error := err.Message
    try FileAppend(JSON.stringify(response, 0), RmtPaths.Join(stage, "result.json"), "UTF-8")
}

UpdateWait(handle, stage) {
    deadline := A_TickCount + 45000
    loop {
        status := DllCall("WaitForSingleObject", "Ptr", handle, "UInt", 0, "UInt")
        if (status == 0)
            return
        if (status != 258 || A_TickCount >= deadline || FileExist(RmtPaths.Join(stage, "cancel")))
            throw Error("RMT did not exit. Close RMT and try again.")
        Sleep(80)
    }
}
