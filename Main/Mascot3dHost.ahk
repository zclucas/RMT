#Requires AutoHotkey v2.0
; 3D 预览放在独立进程，避免渲染故障影响宏。
class Mascot3dHost {
    static Pid := 0
    static StartingAt := 0
    static PreviewPids := Map()

    static ShowPreview(walk, *) {
        pid := this.PreviewPids.Get(walk, 0)
        if (pid && ProcessExist(pid) == pid
            && ProcessGetName(pid) == "Mascot3dHost.exe") {
            if (hwnd := WinExist("ahk_pid " pid))
                WinActivate("ahk_id " hwnd)
            return
        }
        try {
            this.PreviewPids[walk] := this.Launch(walk ? " --walk-left" : " --inspect 0")
        } catch as e {
            this.PreviewPids[walk] := 0
            RMTLogSys(RMT_LV_WARN, "Mascot3dHost", e.Message)
            Toast.Warning(GetLang("3D看板娘启动失败，请检查模型与运行文件"), 3500)
        }
    }

    static Launch(args := "") {
        dir := A_ScriptDir "\Plugins\Mascot3dHost"
        if (!FileExist(dir "\RuoMengTu.glb"))
            throw Error("Missing RuoMengTu.glb")
        Run('"' dir '\Mascot3dHost.exe" ' ProcessExist() args, dir, "Hide", &pid)
        return pid
    }

    static StartIfEnabled() {
        if (MainSoftData.Show3dMascot)
            Mascot3dHost.ApplyEnabled(true)
    }

    static ApplyEnabled(enabled) {
        if (!enabled) {
            Mascot3dHost.Stop()
            return
        }
        if (Mascot3dHost.Pid && ProcessExist(Mascot3dHost.Pid))
            return
        try {
            Mascot3dHost.Pid := this.Launch()
            Mascot3dHost.StartingAt := A_TickCount
            SetTimer(Mascot3dHostPoll, 250)
        } catch as e {
            RMTLogSys(RMT_LV_WARN, "Mascot3dHost", e.Message)
            Mascot3dHost.Fail()
        }
    }

    static Poll() {
        pid := Mascot3dHost.Pid
        if (!pid || !ProcessExist(pid)) {
            if (Mascot3dHost.StartingAt)
                Mascot3dHost.Fail()
            else {
                Mascot3dHost.Stop()
                Mascot3dHost.SetUnchecked()
            }
        } else if (Mascot3dHost.StartingAt) {
            if (WinExist("RMT 3D Mascot ahk_pid " pid))
                Mascot3dHost.StartingAt := 0
            else if (A_TickCount - Mascot3dHost.StartingAt > 15000)
                Mascot3dHost.Fail()
        }
    }

    static Stop() {
        SetTimer(Mascot3dHostPoll, 0)
        pid := Mascot3dHost.Pid
        Mascot3dHost.Pid := 0
        Mascot3dHost.StartingAt := 0
        if (pid && ProcessExist(pid)) {
            try WinClose("ahk_pid " pid)
            ; 关闭失败时仅终止自己启动的渲染进程。
            ; WaitClose 返回仍存活的 PID；返回 0 才表示已经退出。
            if (ProcessWaitClose(pid, 0.5)) {
                try {
                    ProcessClose(pid)
                    ProcessWaitClose(pid, 1)
                }
            }
        }
    }

    static SetUnchecked() {
        MainSoftData.Show3dMascot := false
        try {
            if (IsSet(MyMainWin) && IsObject(MyMainWin)) {
                MyMainWin.ui.Update("Chk3dMascot", "IsChecked", "False")
                MyMainWin.MarkSettingDirty("Chk3dMascot")
            }
        }
    }

    static Fail() {
        Mascot3dHost.Stop()
        Mascot3dHost.SetUnchecked()
        Toast.Warning(GetLang("3D看板娘启动失败，请检查模型与运行文件"), 3500)
    }
}

Mascot3dHostPoll(*) {
    Mascot3dHost.Poll()
}
