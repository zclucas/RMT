#Requires AutoHotkey v2.0

; Only for a capability absent from the instruction catalog, not an instruction failure.
class AiCapabilityFallback {
    static runner := ""
    static active := false
    static cancelled := false
    static catalogReadAt := 0

    static Cancel() {
        this.cancelled := true
        if (IsObject(this.runner))
            try this.runner.Cancel()
    }

    static Execute(args) {
        if (this.active)
            throw Error("上一条补充实现仍在运行或清理。")
        this.active := true, this.cancelled := false
        try return this._Execute(args)
        finally this.active := false
    }

    static _Execute(args) {
        if (!AiAssist.CanRun())
            throw Error("补充实现需要完全访问。")
        if (!this.catalogReadAt || A_TickCount - this.catalogReadAt > 300000)
            throw Error("先用list_instructions查询已有能力，已有指令优先执行。")
        capability := Trim(String(args.Get("capability", "")))
        reason := Trim(String(args.Get("reason", "")))
        checked := args.Get("checked_commands", [])
        catalog := AiDirectControl.Catalog()
        if (capability == "" || reason == "" || catalog.Has(capability))
            throw Error("仅限现有指令缺少的能力；说明缺少什么，已有指令或参数错误不能用补充实现绕过。")
        if (!(checked is Array) || !checked.Length)
            throw Error("checked_commands必须列出已查询且不足以完成任务的指令。")
        for name in checked {
            if (!catalog.Has(name))
                throw Error("checked_commands包含未知指令，请重新list_instructions：" name)
        }
        lang := StrLower(Trim(String(args.Get("lang", ""))))
        content := String(args.Get("content", ""))
        outputs := args.Get("output_paths", [])
        timeout := Integer(args.Get("timeout_ms", 60000))
        if (!(outputs is Array) || timeout < 1000 || timeout > 300000 || content == "" || StrLen(content) > 100000)
            throw Error("需提供脚本正文、output_paths数组和1000..300000毫秒超时。")
        switch lang {
            case "powershell": ext := "ps1", executable := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
            case "python": ext := "py", executable := "python.exe"
            case "autohotkey": ext := "ahk", executable := A_AhkPath
            default: throw Error("lang仅支持powershell、python、autohotkey。")
        }
        paths := []
        for path in outputs
            paths.Push(AiAssist._ResolveOutputPath(String(path), true))
        if (!AiAssist._NeedApproval(GetLang("补充实现") "：" capability "`n" GetLang("缺少能力") "：" reason "`n" GetLang("文件路径") "：" JSON.stringify(paths,0) "`n" GetLang("脚本正文") "：`n" content))
            throw Error("用户拒绝审批。")
        if (!AiAssist.CanRun() || this.cancelled)
            throw Error("补充实现已取消或执行权限已撤销。")
        dir := AiAssist.AiWorkspaceRoot() "\Scripts"
        DirCreate(dir)
        path := dir "\" FormatTime(A_Now, "yyyyMMddHHmmss") "_" Random(100000, 999999) "." ext
        if (lang == "powershell")
            content := "$ErrorActionPreference = 'Stop'`r`n[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)`r`n" content
        content := StrReplace(StrReplace(content, "`r`n", "`n"), "`n", "`r`n")
        FileOpen(path, "w", lang == "powershell" ? "UTF-8" : "UTF-8-RAW").Write(content)
        arguments := (lang == "powershell" ? "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File " : lang == "autohotkey" ? "/ErrorStdOut=UTF-8 " : "-X utf8 ") '"' path '"'
        if (IsObject(this.runner) && this.runner.State == 1)
            throw Error("上一条补充实现仍在执行。")
        this.runner := RMT_ASM.CreateInstance("RMT.AiCapabilityRunner")
        try {
            if (this.cancelled)
                throw Error("补充实现已取消。")
            this.runner.BeginWithOutputs(executable, arguments, AiAssist.AiWorkspaceRoot(), timeout, JSON.stringify(paths,0))
            while (this.runner.State == 1) {
                if (!AiAssist.CanRun() || this.cancelled)
                    this.runner.Cancel()
                Sleep(30)
            }
            result := JSON.parse(this.runner.TakeResult(),true)
            files := []
            for output in paths {
                exists := FileExist(output) && !DirExist(output)
                files.Push(Map("path", output, "exists", exists ? JSON.true : JSON.false, "size", exists ? FileGetSize(output) : 0))
                if (!exists)
                    result["ok"] := JSON.false
            }
            result["files"] := files
            result["capability"] := capability
            result["guidance"] := "按stdout、stderr和实际输出文件核验；进程退出不等于业务成功。已有指令继续通过execute_instruction执行。"
            RMTLogDiag("AI补充实现", capability "：exit=" result["exit_code"])
            return JSON.stringify(result, 0)
        } finally {
            try this.runner.Dispose()
            this.runner := ""
        }
    }
}
