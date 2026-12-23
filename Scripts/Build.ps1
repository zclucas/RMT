# RMT 编译脚本（开发用，只编译，不打包）
# 编译主程序 RMT.exe 时同时生成本地 XAML 引擎，支持单独编译 Worker 和更新程序。
# 完整的发行包打包见 PackRMT.ps1。
#
# 没有位置参数时：x64，编译主程序 + Worker，不清理。
# 更新程序只编译所选架构，直接输出到 Thread\Update.exe；本脚本不碰发行目录，
# ReleaseX64 / ReleaseX86 全部由 PackRMT.ps1 生成。
# 带参数时按参数执行，参数之间没有顺序要求：
#
#   .\Scripts\Build.ps1              主程序 + Worker（x64）
#   .\Scripts\Build.ps1 x86          主程序 + Worker（32 位）
#   .\Scripts\Build.ps1 rmt          编译主程序和更新程序
#   .\Scripts\Build.ps1 work         编译 Worker 和更新程序
#   .\Scripts\Build.ps1 update       只编译更新程序（Thread 默认使用 x64）
#   .\Scripts\Build.ps1 clean        只清理 Log + Setting，不编译
#   .\Scripts\Build.ps1 clean log    只清理 Log
#   .\Scripts\Build.ps1 clean xaml   只清理 XAML 引擎 dll（下次启动自动重编）
#   .\Scripts\Build.ps1 clean xaml log   清理范围可叠加（这里是 XAML dll + Log）
#   .\Scripts\Build.ps1 clean work   先清理再编译 Worker
#   .\Scripts\Build.ps1 x64 clean    先清理再编译（与上一个等价）
#
# 注意：clean xaml 删的是 lib\dep 下 ahk-xaml*.dll 与 Cache\AhkWpf 的同名副本，
# 会先结束本项目目录内正在运行的引擎进程（XAML 界面会随之关闭）。
#
# 版本号自动读 RMT.ahk 的 RMT_VERSION；图标固定用 Images\Soft\rabbit.ico；
# 主程序输出到项目根目录，Worker 输出到 Thread。
# 编译/清理前如果文件被本项目目录内正在运行的实例占用，会自动结束该实例。

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host "== $Text ==" -ForegroundColor Cyan
}

function Write-Ok([string]$Text) {
    Write-Host "  [OK] $Text" -ForegroundColor Green
}

function Write-Warn([string]$Text) {
    Write-Host "  [WARN] $Text" -ForegroundColor Yellow
}

function Write-Err([string]$Text) {
    Write-Host "  [ERROR] $Text" -ForegroundColor Red
}

function Show-Usage {
    Write-Host "  可用参数：x64  x86  rmt  work  update  clean [log|setting|xaml|all]" -ForegroundColor Gray
    Write-Host "  例：.\Scripts\Build.ps1    .\Scripts\Build.ps1 work    .\Scripts\Build.ps1 clean log    .\Scripts\Build.ps1 clean xaml    .\Scripts\Build.ps1 x86 clean" -ForegroundColor Gray
}

# ---------- 解析参数 ----------
$tokens = @()
foreach ($t in $args) {
    foreach ($piece in ("$t".Trim().ToLowerInvariant() -split "\s+")) {
        if ($piece -ne "") { $tokens += $piece }
    }
}

$unknown = @($tokens | Where-Object { $_ -notin @("x64", "x86", "rmt", "work", "update", "clean", "log", "setting", "xaml", "all") })
if ($unknown.Count -gt 0) {
    Write-Err "不认识的参数：$($unknown -join ' ')"
    Show-Usage
    exit 1
}

$Arch = if ($tokens -contains "x86") { "x86" } else { "x64" }

# 清理范围：可叠加。单写 clean（不带范围）= Log + Setting；xaml 独立，不并入 all。
$CleanLog = $false
$CleanSetting = $false
$CleanXaml = $false
$scopeTokens = @("log", "setting", "xaml", "all")
$hasScope = @($tokens | Where-Object { $_ -in $scopeTokens }).Count -gt 0
$hasClean = ($tokens -contains "clean") -or $hasScope
if ($hasClean) {
    if (-not $hasScope -or ($tokens -contains "all")) {
        $CleanLog = $true
        $CleanSetting = $true
    }
    if ($tokens -contains "log") { $CleanLog = $true }
    if ($tokens -contains "setting") { $CleanSetting = $true }
    if ($tokens -contains "xaml") { $CleanXaml = $true }
}

$selectedBuild = @($tokens | Where-Object { $_ -in @("rmt", "work", "update", "x64", "x86") }).Count -gt 0
$WantRmt = $false
$WantWork = $false
$WantUpdate = $tokens -contains "update"
if ($tokens.Count -eq 0) {
    $WantRmt = $true
    $WantWork = $true
} elseif ($selectedBuild) {
    $WantRmt = $tokens -contains "rmt"
    $WantWork = $tokens -contains "work"
    if (-not ($WantRmt -or $WantWork -or $WantUpdate)) {   # 只给了架构：两个都编
        $WantRmt = $true
        $WantWork = $true
    }
}
$WantUpdate = $WantUpdate -or $WantRmt -or $WantWork

# ---------- 编译器 ----------
$Ahk2Exe = "C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe"
$BaseX64 = "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
$BaseX86 = "C:\Program Files\AutoHotkey\v2\AutoHotkey32.exe"
$Bases = [ordered]@{ x64 = $BaseX64; x86 = $BaseX86 }
$BaseExe = $Bases[$Arch]

if ($WantUpdate) {
    foreach ($p in @($Ahk2Exe, $BaseX64, $BaseX86)) {
        if (-not (Test-Path -LiteralPath $p)) {
            Write-Err "找不到编译器：$p"
            Write-Host "  请安装 AutoHotkey v2（含编译器），或修改本脚本顶部的默认路径。" -ForegroundColor Yellow
            exit 1
        }
    }
}

# ---------- 版本号 ----------
$Version = ""
$rmtAhk = Join-Path $Root "RMT.ahk"
if (($WantRmt -or $WantWork) -and (Test-Path -LiteralPath $rmtAhk)) {
    $content = Get-Content -LiteralPath $rmtAhk -Raw
    if ($content -match 'global RMT_VERSION\s*:=\s*"([^"]+)"') { $Version = $matches[1] }
}
if (($WantRmt -or $WantWork) -and -not $Version) {
    Write-Err "无法从 RMT.ahk 读取 RMT_VERSION"
    exit 1
}

$OutDir = $Root
$IconPath = Join-Path $Root "Images\Soft\rabbit.ico"
if (-not (Test-Path -LiteralPath $IconPath)) {
    Write-Warn "未找到图标 $IconPath，改为不写图标"
    $IconPath = ""
}

# Ahk2Exe 先在 %TEMP% 里生成临时文件，再 FileMove 到目标路径。
# 系统 TEMP（尤其 C:\Windows\TEMP）可能无权限移出 exe，Ahk2Exe 仍会假报成功。
# 编译前把进程 TEMP/TMP 指到项目内 Cache\Build\Ahk2ExeTemp，不依赖用户或 CI 机器的 TEMP。
function Repair-Ahk2ExeTemp {
    $ahkTemp = Join-Path $Root "Cache\Build\Ahk2ExeTemp"
    if (-not (Test-Path -LiteralPath $ahkTemp)) {
        New-Item -ItemType Directory -Path $ahkTemp -Force | Out-Null
    }
    $slash = [char]0x5C
    $cur = $env:TEMP
    $same = $cur -and ([string]::Equals(
        [IO.Path]::GetFullPath($cur).TrimEnd($slash),
        [IO.Path]::GetFullPath($ahkTemp).TrimEnd($slash),
        [StringComparison]::OrdinalIgnoreCase))
    if ($same) { return }

    $env:TEMP = $ahkTemp
    $env:TMP = $ahkTemp
    if ($cur) {
        Write-Warn "Ahk2Exe 临时目录改用项目内 $ahkTemp（原 TEMP=$cur）"
    }
}

if ($WantUpdate -or $WantRmt -or $WantWork) {
    Repair-Ahk2ExeTemp
}

# ---------- 结束本项目目录内的实例 ----------
function Stop-ProjectProcess {
    param([string[]]$Names)
    $killed = 0
    foreach ($n in $Names) {
        Get-Process -Name $n -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and $_.Path.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase) } |
            ForEach-Object {
                try { $_.Kill(); $killed++; Write-Host "  已结束: $($_.Path)" -ForegroundColor Gray } catch { }
            }
    }
    if ($killed -gt 0) { Start-Sleep -Milliseconds 400 }
    return $killed
}

# ---------- 清理 ----------
# 引擎是独立 daemon 进程（映像名 ahk-xaml*.dll），可能从项目 dep 或 Cache\AhkWpf 启动，
# 只结束这些路径下的，避免误杀其它项目的同名引擎（%TEMP%\AhkWpf 是旧版遗留，一并清理）。
function Stop-XamlEngine {
    $prefixes = @($Root, (Join-Path $Root "Cache\AhkWpf"))
    if ($env:TEMP) { $prefixes += (Join-Path $env:TEMP "AhkWpf") }
    $killed = 0
    Get-Process -Name "ahk-xaml*" -ErrorAction SilentlyContinue | ForEach-Object {
        $proc = $_
        $procPath = $null
        try { $procPath = $proc.Path } catch { }
        if (-not $procPath) { return }
        foreach ($prefix in $prefixes) {
            if ($procPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                try { $proc.Kill(); $killed++; Write-Host "  已结束: $procPath" -ForegroundColor Gray } catch { }
                break
            }
        }
    }
    if ($killed -gt 0) { Start-Sleep -Milliseconds 400 }
    return $killed
}

if ($hasClean) {
    $scopeName = @()
    if ($CleanLog) { $scopeName += "Log" }
    if ($CleanSetting) { $scopeName += "Setting" }
    if ($CleanXaml) { $scopeName += "XAML dll" }
    Write-Step ("清理（" + ($scopeName -join " + ") + "）")

    $cleanDirs = @()
    if ($CleanLog) { $cleanDirs += (Join-Path $Root "Log") }
    if ($CleanSetting) { $cleanDirs += (Join-Path $Root "Setting") }

    foreach ($dir in $cleanDirs) {
        if (-not (Test-Path -LiteralPath $dir)) {
            Write-Host "  跳过（不存在）：$dir" -ForegroundColor Gray
            continue
        }
        $errMsg = ""
        try {
            Remove-Item -LiteralPath $dir -Recurse -Force
        } catch {
            $errMsg = $_.Exception.Message
        }
        if ($errMsg -ne "") {
            # 多半是正在运行的实例占着 Log\System.log，结束后占用进程再试一次
            Write-Warn "删除被占用，结束本项目目录内的实例后重试"
            $null = Stop-ProjectProcess -Names @("RMT", "RMTv*", "Work", "Update")
            Start-Sleep -Milliseconds 200
            try {
                Remove-Item -LiteralPath $dir -Recurse -Force
                $errMsg = ""
            } catch {
                Write-Err "删除失败：$dir（$($_.Exception.Message)）"
                Write-Host "  可能还有其它进程占用，或需要管理员权限。" -ForegroundColor Yellow
                exit 1
            }
        }
        Write-Ok "已删除 $dir"
    }

    if ($CleanXaml) {
        $xamlDlls = @(
            (Join-Path $Root "Plugins\AHK-XAML\lib\dep\ahk-xaml.dll"),
            (Join-Path $Root "Plugins\AHK-XAML\lib\dep\ahk-xaml-wv2.dll")
        )
        # 开发模式（XAML_ENGINE_BUILD_LOCATION = "both"）还会往 Cache\AhkWpf 放一份，
        # 那份不清掉的话引擎仍会跑旧代码；%TEMP%\AhkWpf 是旧版遗留位置，一并清掉。
        $xamlDlls += (Join-Path $Root "Cache\AhkWpf\ahk-xaml.dll")
        $xamlDlls += (Join-Path $Root "Cache\AhkWpf\ahk-xaml-wv2.dll")
        if ($env:TEMP) {
            $xamlDlls += (Join-Path $env:TEMP "AhkWpf\ahk-xaml.dll")
            $xamlDlls += (Join-Path $env:TEMP "AhkWpf\ahk-xaml-wv2.dll")
        }

        foreach ($file in $xamlDlls) {
            if (-not (Test-Path -LiteralPath $file)) {
                Write-Host "  跳过（不存在）：$file" -ForegroundColor Gray
                continue
            }
            $errMsg = ""
            try {
                Remove-Item -LiteralPath $file -Force
            } catch {
                $errMsg = $_.Exception.Message
            }
            if ($errMsg -ne "") {
                Write-Warn "删除被占用，结束引擎进程后重试"
                $null = Stop-XamlEngine
                Start-Sleep -Milliseconds 200
                try {
                    Remove-Item -LiteralPath $file -Force
                    $errMsg = ""
                } catch {
                    Write-Err "删除失败：$file（$($_.Exception.Message)）"
                    Write-Host "  引擎可能仍在使用（先退出 RMT 再试），或需要管理员权限。" -ForegroundColor Yellow
                    exit 1
                }
            }
            Write-Ok "已删除 $file"
        }
        Write-Host "  提示：运行 RMT.ahk 或构建主程序会重编本地引擎，发行打包单独编译。" -ForegroundColor DarkGray
    }

    if ($CleanSetting) {
        Write-Host "  提示：clean 会连 Setting（配置方案/宏/变量）一起删；只删日志用 clean log" -ForegroundColor DarkGray
    }
}

# ---------- 编译 ----------
function Stop-OwnerIfLocked([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $full = [IO.Path]::GetFullPath($Path)
    try {
        $fs = [IO.File]::Open($full, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $fs.Close()
        return   # 没被占用
    } catch { }
    $name = [IO.Path]::GetFileNameWithoutExtension($full)
    $n = Stop-ProjectProcess -Names @($name)
    if ($n -eq 0) { Write-Warn "$full 被占用，但没有找到本项目目录内的进程" }
}

function Compile([string]$AhkFile, [string]$OutputExe, [string]$Name, [string]$Base = $BaseExe) {
    if (-not (Test-Path -LiteralPath $AhkFile)) {
        Write-Err "找不到脚本：$AhkFile"
        return $false
    }
    Stop-OwnerIfLocked $OutputExe
    if (Test-Path -LiteralPath $OutputExe) {
        Remove-Item -LiteralPath $OutputExe -Force
    }

    $exeArgs = @("/in", "`"$AhkFile`"", "/base", "`"$Base`"", "/out", "`"$OutputExe`"", "/silent")
    if ($IconPath) {
        $exeArgs = @("/in", "`"$AhkFile`"", "/icon", "`"$IconPath`"", "/base", "`"$Base`"", "/out", "`"$OutputExe`"", "/silent")
    }

    # 用 cmd 而不是 Start-Process：本机环境变量里若同时存在 HTTPS_PROXY / https_proxy
    # 这类只差大小写的键，Start-Process 会因字典冲突直接抛异常。
    $cmdLine = "`"$Ahk2Exe`" $($exeArgs -join ' ')"
    # 编译输出只在内存里收，不落日志文件；Ahk2Exe 的错误走 stderr，
    # 脚本顶部是 Stop，这里临时放宽，否则 stderr 会被当成终止错误。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $compileOutput = @(& $env:ComSpec /c $cmdLine 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }

    $missing = -not (Test-Path -LiteralPath $OutputExe -PathType Leaf) -or (Get-Item -LiteralPath $OutputExe).Length -eq 0
    if ($code -ne 0 -or $missing) {
        if ($code -eq 0 -and $missing) {
            Write-Err "$Name 编译失败：Ahk2Exe 声称成功但未生成 $OutputExe"
            Write-Host "  常见原因：Ahk2Exe 临时目录不可写或无法移出 exe（脚本会改用 Cache\Build\Ahk2ExeTemp）。" -ForegroundColor Yellow
        } else {
            Write-Err "$Name 编译失败（退出码 $code）"
        }
        $compileOutput | Select-Object -First 20 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkYellow }
        return $false
    }

    $size = [math]::Round((Get-Item -LiteralPath $OutputExe).Length / 1MB, 2)
    Write-Ok "$Name -> $OutputExe ($size MB)"
    return $true
}

$failed = $false
$stamp = Get-Date -Format "HH:mm:ss"

if ($WantUpdate) {
    Write-Step "编译更新程序 Update.exe ($Arch)"
    $updateAhk = Join-Path $Root "Thread\Update.ahk"
    $localUpdate = Join-Path $Root "Thread\Update.exe"
    # 只编所选架构，直接写到实际使用的位置；发行目录一律由 PackRMT.ps1 生成。
    if (-not (Compile -AhkFile $updateAhk -OutputExe $localUpdate -Name "更新程序" -Base $Bases[$Arch])) {
        exit 1
    }
}

if ($WantRmt) {
    . (Join-Path $PSScriptRoot "XamlEngine.ps1")
    Write-Step "编译本地 XAML 引擎"
    $depDir = Join-Path $Root "Plugins\AHK-XAML\lib\dep"
    $engine = Join-Path $depDir "ahk-xaml-wv2.dll"
    # 与源码启动时的 AnyCPU 引擎共用同一文件，发行包按目标架构单独构建。
    Stop-OwnerIfLocked $engine
    Build-XamlEngine -SourceDir $depDir -Destination $engine -Arch anycpu
    Write-Ok "XAML -> $engine"

    Write-Step "编译主程序 RMT.exe (v$Version, $Arch)"
    if (-not (Compile -AhkFile $rmtAhk -OutputExe (Join-Path $OutDir "RMT.exe") -Name "主程序")) {
        $failed = $true
    }
}

if ($WantWork) {
    Write-Step "编译 Worker Work.exe ($Arch)"
    $threadDir = Join-Path $OutDir "Thread"
    if (-not (Test-Path -LiteralPath $threadDir)) {
        New-Item -ItemType Directory -Path $threadDir -Force | Out-Null
    }
    if (-not (Compile -AhkFile (Join-Path $Root "Thread\Work.ahk") -OutputExe (Join-Path $threadDir "Work.exe") -Name "Worker")) {
        $failed = $true
    }
}

# ---------- 结果 ----------
Write-Host ""
if ($failed) {
    Write-Host "[$stamp] 编译未全部成功" -ForegroundColor Red
} elseif (-not $WantUpdate) {
    Write-Host "[$stamp] 清理完成（未编译）" -ForegroundColor Green
} else {
    Write-Host "[$stamp] 编译完成：$OutDir" -ForegroundColor Green
}

exit $(if ($failed) { 1 } else { 0 })
