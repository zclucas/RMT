#Requires AutoHotkey v2.0

; =====================================================================
; RMT.dll 自编译：Plugins\RMT\*.cs → RMT.dll（csc，对齐 AHK-XAML BridgeUtil）
; =====================================================================

global RMT_Ai := ""          ; RMT.AiAssist CLR 实例
global RMT_ASM := ""         ; 已加载程序集（可选复用）

GetRmtAssembly() {
    global RMT_ASM
    if (!IsObject(RMT_ASM))
        RMT_ASM := CLR_LoadLibrary(EnsureRmtDll())
    return RMT_ASM
}

; 若源码比 DLL 新（或 DLL 缺失），用 csc 重编。打包 exe 不现场编译。
EnsureRmtDll(force := false) {
    return RmtPaths.Assembly(EnsureRmtDllSource(force), "RMT.ExcelHelper.exe")
}

EnsureRmtDllSource(force := false) {
    rmtDir := RmtPaths.App("Plugins\RMT")
    dllPath := RmtPaths.Join(rmtDir, "RMT.dll")
    if (A_IsCompiled) {
        if (!FileExist(dllPath))
            throw Error("缺少 Plugins\RMT\RMT.dll")
        return dllPath
    }
    need := force || !FileExist(dllPath) || !FileExist(RmtPaths.Join(rmtDir, "RMT.ExcelHelper.exe"))
    if (!need) {
        dllTime := FileGetTime(dllPath, "M")
        loop files RmtPaths.Join(rmtDir, "*.cs") {
            if (FileGetTime(A_LoopFilePath, "M") > dllTime) {
                need := true
                break
            }
        }
    }
    if (!need)
        return dllPath
    if (!BuildRmtDll(rmtDir, dllPath))
        throw Error("RMT.dll 编译失败，详见 " RmtPaths.Join(RMTLogBuildDir(), "RMT-dll-build.log"))
    return dllPath
}

BuildRmtDll(rmtDir := "", dllPath := "") {
    if (rmtDir == "")
        rmtDir := RmtPaths.App("Plugins\RMT")
    if (dllPath == "")
        dllPath := RmtPaths.Join(rmtDir, "RMT.dll")
    csc := FindRmtCsc()
    if (csc == "")
        return false
    fwLib := RmtPaths.Windows("Microsoft.NET\Framework64\v4.0.30319")
    if (!DirExist(fwLib))
        fwLib := RmtPaths.Windows("Microsoft.NET\Framework\v4.0.30319")

    srcArgs := ""
    excelSrcArgs := ""
    srcCount := 0
    loop files RmtPaths.Join(rmtDir, "*.cs") {
        srcArgs .= ' "' A_LoopFilePath '"'
        if (SubStr(A_LoopFileName, 1, 5) == "Excel")
            excelSrcArgs .= ' "' A_LoopFilePath '"'
        srcCount++
    }
    if (srcCount < 1)
        return false

    try FileDelete(dllPath)
    catch {
        ; 仍被占用则失败
        if (FileExist(dllPath))
            return false
    }

    refs := ""
    for name in ["System.dll", "System.Core.dll", "System.Net.Http.dll", "System.Management.dll", "System.Runtime.Serialization.dll", "System.Xaml.dll"] {
        p := RmtPaths.Join(fwLib, name)
        if (FileExist(p))
            refs .= ' /reference:"' p '"'
    }

    ; 编译日志不进「日志中心」：它是构建产物，放 Cache 目录；失败原因另行写入插件通道。
    errLog := RmtPaths.Join(RMTLogBuildDir(), "RMT-dll-build.log")
    try if (!DirExist(RMTLogBuildDir()))
        DirCreate(RMTLogBuildDir())
    try FileDelete(errLog)
    wpfRefs := ' /reference:"' RmtPaths.Join(fwLib, "WPF\PresentationCore.dll") '" /reference:"' RmtPaths.Join(fwLib, "WPF\WindowsBase.dll") '"'
    cmd := Format('"{}" /nologo /target:library /optimize+ /out:"{}" /lib:"{}"{}{}{}'
        , csc, dllPath, fwLib, refs, wpfRefs, srcArgs)
    if (RunWait(A_ComSpec ' /c "' cmd ' > "' errLog '" 2>&1"', , "Hide") != 0 || !FileExist(dllPath)) {
        RMTLogPlugin("RMT.dll", "编译失败（csc），输出见 " errLog, RMT_LV_ERROR)
        return false
    }
    helperPath := RmtPaths.Join(rmtDir, "RMT.ExcelHelper.exe")
    cmd := Format('"{}" /nologo /target:winexe /main:RMT.ExcelElevation /optimize+ /out:"{}" /lib:"{}"{}{}'
        , csc, helperPath, fwLib, refs, excelSrcArgs)
    return RunWait(A_ComSpec ' /c "' cmd ' >> "' errLog '" 2>&1"', , "Hide") == 0 && FileExist(helperPath)
}

FindRmtCsc() {
    roots := []
    try roots.Push(RmtPaths.ProgramFiles)
    try roots.Push(RmtPaths.ProgramFilesX86)
    years := ["2022", "2019", "2017"]
    editions := ["Enterprise", "Professional", "Community", "BuildTools"]
    for root in roots {
        if (root == "")
            continue
        for y in years {
            for e in editions {
                p := RmtPaths.Join(root, "Microsoft Visual Studio\" y "\" e "\MSBuild\Current\Bin\Roslyn\csc.exe")
                if (FileExist(p))
                    return p
            }
        }
    }
    p64 := RmtPaths.Windows("Microsoft.NET\Framework64\v4.0.30319\csc.exe")
    if (FileExist(p64))
        return p64
    p32 := RmtPaths.Windows("Microsoft.NET\Framework\v4.0.30319\csc.exe")
    if (FileExist(p32))
        return p32
    return ""
}
