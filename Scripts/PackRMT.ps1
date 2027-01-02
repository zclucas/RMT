# RMT 自动打包脚本
# 使用 Ahk2Exe.exe 编译主程序、Worker 和更新程序
# 此脚本需要编码格式为UTF-8 BOM 或者 UTF-16才能正常运行
# 若运行直接闪退，请在powershell执行：Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
param(
    [switch]$NoPause,
    [switch]$StopRunningOnly,
    # 发行版类型：none=只编译开发环境的 Worker 和更新程序（含帮助文档）/ x64=测试版 / both=正式版
    # 留空 = 交互式询问（本地双击运行的默认行为不受影响）
    [ValidateSet("none", "x64", "both")]
    [string]$Release = "",
    # 发行包输出目录，留空 = 桌面\RMTRelease
    [string]$OutDir = "",
    # 严格模式：帮助文档 / 发行版任一步失败都以退出码 1 结束，供 CI 判定
    [switch]$Strict,
    # 跳过“关闭正在运行的 RMT/Work.exe”（CI 环境无进程占用，也不需要可能的提权）
    [switch]$SkipProcessCheck,
    # 覆盖编译器路径（CI 用自完备的 AHK 安装目录）
    [string]$Ahk2ExePath = "",
    [string]$Base64Path = "",
    [string]$Base32Path = "",
    # 跳过多语言翻译完整性检查
    [switch]$SkipLangCheck
)

try { $Host.UI.RawUI.WindowTitle = "RMT 打包工具" } catch { }
$ErrorActionPreference = "Stop"
# 脚本位于 Scripts，资源与输出始终相对于项目根目录。
$ProjectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "XamlEngine.ps1")

# ============================================================
# 配置路径
# ============================================================

# Ahk2Exe 编译器路径
$Ahk2ExePaths = @(
    "C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe"
)

# 64位 Base 编译器路径
$Base64Paths = @(
    "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
)

# 32位 Base 编译器路径
$Base32Paths = @(
    "C:\Program Files\AutoHotkey\v2\AutoHotkey32.exe"
)

# 命令行显式指定的路径优先
if ($Ahk2ExePath) { $Ahk2ExePaths = @($Ahk2ExePath) + $Ahk2ExePaths }
if ($Base64Path)  { $Base64Paths  = @($Base64Path)  + $Base64Paths }
if ($Base32Path)  { $Base32Paths  = @($Base32Path)  + $Base32Paths }

# ============================================================
# 通用函数
# ============================================================

function Write-Log {
    param([string]$Message, [string]$Color = "White")
    $timestamp = Get-Date -Format "HH:mm:ss"
    Write-Host "[$timestamp] $Message" -ForegroundColor $Color
}

function Write-Step {
    param([int]$Num, [string]$Message, [string]$Color = "Cyan")
    Write-Host "`n[$Num] $Message" -ForegroundColor $Color
}

function Write-Section {
    param([string]$Title)
    Write-Host "`n========================================" -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor Cyan
    Write-Host "========================================" -ForegroundColor Cyan
}

# 读取单个按键；宿主不支持 ReadKey 时返回 $null，由调用方回退到 Read-Host
function Read-SingleKey {
    try {
        if ([Console]::IsInputRedirected) { return $null }
        return $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown").Character
    }
    catch { return $null }
}

function Wait-KeyPress {
    param([string]$Message = "按任意键退出...")
    Write-Host "`n$Message" -ForegroundColor Yellow
    if ($null -ne (Read-SingleKey)) { return }
    try { $null = Read-Host } catch { }
}

function Ask-Choice {
    param([string]$Title, [string[]]$Options, [int]$Default = 0)
    Write-Host "`n$Title" -ForegroundColor Cyan
    for ($i = 0; $i -lt $Options.Length; $i++) {
        $flag = if ($i -eq $Default) { "[*]" } else { "[ ]" }
        Write-Host "  $flag $($i+1). $($Options[$i])" -ForegroundColor White
    }
    Write-Host ""
    while ($true) {
        $key = Read-SingleKey
        if ($null -eq $key) {
            $input = Read-Host "请输入序号 (1-$($Options.Length))"
            if ($input -match '^\d+$' -and [int]$input -ge 1 -and [int]$input -le $Options.Length) {
                return [int]$input
            }
            continue
        }
        if ([int]$key -ge 49 -and [int]$key -le 48 + $Options.Length) {
            return [int]$key - 48
        }
    }
}

function Show-ErrorDetail {
    param([System.Management.Automation.ErrorRecord]$ErrorRecord)

    Write-Host "`n========================================" -ForegroundColor Red
    Write-Host "  打包中断：发生错误" -ForegroundColor Red
    Write-Host "========================================" -ForegroundColor Red
    Write-Host "消息: $($ErrorRecord.Exception.Message)" -ForegroundColor Red
    Write-Host "类型: $($ErrorRecord.Exception.GetType().FullName)" -ForegroundColor Gray
    Write-Host "分类: $($ErrorRecord.CategoryInfo.Category)" -ForegroundColor Gray

    if ($ErrorRecord.InvocationInfo) {
        Write-Host "位置: 第 $($ErrorRecord.InvocationInfo.ScriptLineNumber) 行" -ForegroundColor Gray
        if ($ErrorRecord.InvocationInfo.Line) {
            Write-Host "代码: $($ErrorRecord.InvocationInfo.Line.Trim())" -ForegroundColor Gray
        }
    }

    $inner = $ErrorRecord.Exception.InnerException
    while ($inner) {
        Write-Host "内部异常: $($inner.Message)" -ForegroundColor DarkYellow
        $inner = $inner.InnerException
    }

    if ($ErrorRecord.ScriptStackTrace) {
        Write-Host "`n调用堆栈:" -ForegroundColor Gray
        Write-Host $ErrorRecord.ScriptStackTrace -ForegroundColor DarkGray
    }
}

# 资源管理器右键运行时不会附带 -ExecutionPolicy，用的是持久化策略
function Get-PersistedPolicy {
    try {
        $list = Get-ExecutionPolicy -List
        foreach ($scope in @("MachinePolicy", "UserPolicy", "CurrentUser", "LocalMachine")) {
            $policy = ($list | Where-Object { $_.Scope -eq $scope }).ExecutionPolicy
            if ($policy -and $policy -ne "Undefined") { return $policy }
        }
        return "Restricted"
    }
    catch { return $null }
}

# ============================================================
# 工具函数
# ============================================================

function Find-Exe {
    param([string]$Name, [string[]]$Paths)
    foreach ($path in $Paths) {
        if (Test-Path $path) { Write-Log "  [OK] 找到 $Name" "Green"; return $path }
    }
    Write-Log "  [ERROR] 未找到 $Name" "Red"
    return $null
}

function Remove-OldFiles {
    param([string]$Dir, [string]$Filter)
    if (-not (Test-Path $Dir)) { Write-Log "  目录不存在: $Dir" "Gray"; return }
    $files = Get-ChildItem $Dir -Filter $Filter -ErrorAction SilentlyContinue
    if (-not $files) { Write-Log "  无旧文件" "Gray"; return }
    Write-Log "  找到 $($files.Count) 个旧文件" "Gray"
    $files | ForEach-Object {
        try { Remove-Item $_.FullName -Force -ErrorAction Stop; Write-Log "    已删除: $($_.Name)" "Yellow" }
        catch { Write-Log "    删除失败: $($_.Name)" "Red" }
    }
}

function Copy-IfExist {
    param([string]$Source, [string]$DestDir)
    if (Test-Path $Source) {
        $dest = Join-Path $DestDir (Split-Path $Source -Leaf)
        Copy-Item $Source -Destination $dest -Force -ErrorAction SilentlyContinue
        if ($?) { Write-Log "  已复制: $(Split-Path $Source -Leaf)" "Gray" }
    }
}

function Get-RmtPetImages {
    $layout = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ResourceLayout.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $images = @($layout.pet_builtins)
    if (@($images | Sort-Object -Unique).Count -ne 10 -or $images.Count -ne 10 -or
        ($images -cnotmatch '^Pet/(Idle|Mini/(Idle|Sit|WalkLeft))/RMT_[A-Za-z0-9_-]+\.webp$')) {
        throw 'ResourceLayout.json 的内置桌宠清单无效'
    }
    return $images
}

function Copy-RmtReleaseImages([string]$ReleaseDir) {
    # 仅重建两个发行暂存目录中的图片，避免重复打包带入旧目录或已安装的桌宠扩展。
    $stage = Get-Item -LiteralPath $ReleaseDir -Force
    if ($stage.Parent.FullName -ne $ProjectRoot -or $stage.Name -notin @('ReleaseX64', 'ReleaseX86') -or
        ($stage.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "发行图片目录不符: $ReleaseDir"
    }
    foreach ($name in 'Images', 'Pet') {
        $path = Join-Path $stage.FullName $name
        if (Test-Path -LiteralPath $path) {
            if ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "发行图片目录不能为链接: $path"
            }
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
        }
    }
    # 截图和自由贴目录由程序首次运行时创建，不分发其中的用户图片。
    $target = Join-Path $ReleaseDir 'Images'
    [void][IO.Directory]::CreateDirectory($target)
    Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'Images') -Force -ErrorAction Stop |
        Where-Object { $_.Name -notin @('ScreenShot', 'FreePaste') } |
        ForEach-Object {
            if ($_.Name -ne 'Soft') {
                Copy-Item -LiteralPath $_.FullName -Destination $target -Force -Recurse -ErrorAction Stop
                return
            }
            # 旧版安装可能还保留 Images/Soft/Pet 下的扩展或原稿。
            $soft = Join-Path $target 'Soft'
            [void][IO.Directory]::CreateDirectory($soft)
            Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction Stop |
                Where-Object { $_.Name -ne 'Pet' } |
                Copy-Item -Destination $soft -Recurse -Force -ErrorAction Stop
        }
    # 仅带主桌宠待机和外设的待机、坐姿、走动。扩展、原稿和网页均留在源码目录。
    foreach ($relative in Get-RmtPetImages) {
        $dest = Join-Path $stage.FullName $relative
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
        Copy-Item -LiteralPath (Join-Path $ProjectRoot $relative) -Destination $dest -Force -ErrorAction Stop
    }
}

function Get-Version {
    $rmtAhk = Join-Path $ProjectRoot "RMT.ahk"
    if (-not (Test-Path $rmtAhk)) {
        Write-Log "  [ERROR] 未找到 RMT.ahk，无法获取版本号" "Red"
        return $null
    }
    $content = Get-Content $rmtAhk -Raw
    # 匹配 global RMT_VERSION := "1.2F7" 格式
    if ($content -match 'global RMT_VERSION\s*:=\s*"([^"]+)"') {
        $version = $matches[1]
        Write-Log "  版本号: v$version" "Gray"
        return $version
    }
    Write-Log "  [ERROR] 无法从 RMT.ahk 解析版本号" "Red"
    return $null
}

# ============================================================
# 进程检查函数
# ============================================================

function Stop-RunningRMT {
    Write-Log "检查当前项目的 RMT 和 Work.exe..." "Gray"
    $filter = "Name LIKE 'AutoHotkey%.exe' OR Name = 'Work.exe' OR Name = 'Update.exe' OR Name = 'RMT.exe' OR Name LIKE 'RMTv%.exe'"
    $processes = @(Get-CimInstance Win32_Process -Filter $filter)
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    # 高权限进程的 CommandLine / ExecutablePath 对普通用户可能均为空。
    # 只给清理子流程提权，避免因检测漏报而继续删除仍被占用的 Work.exe。
    $unreadable = @($processes | Where-Object { -not $_.ExecutablePath -or ($_.Name -like 'AutoHotkey*' -and -not $_.CommandLine) })
    if ($unreadable.Count -gt 0 -and -not $isAdmin) {
        if ($StopRunningOnly) { throw "进程清理需要管理员权限，请以管理员身份运行打包脚本。" }
        Write-Log "检测到无法读取的高权限进程，正在请求管理员权限清理..." "Yellow"
        $cleanupArgs = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -NoPause -StopRunningOnly' -f (Join-Path $PSScriptRoot 'PackRMT.ps1')
        $cleanup = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -WindowStyle Hidden -ArgumentList $cleanupArgs -Wait -PassThru
        if ($cleanup.ExitCode -ne 0) { throw "管理员进程清理失败（退出码 $($cleanup.ExitCode)），请查看 Log\PackRMT_*.log。" }
        return
    }

    $targets = @(Get-RMTBuildProcesses -Processes $processes -Root $ProjectRoot)
    # 先停止主进程，防止线程池在清理期间重新创建 Worker。
    foreach ($target in @($targets | Sort-Object { $_.Name -eq 'Work.exe' })) {
        $live = Get-Process -Id $target.ProcessId -ErrorAction SilentlyContinue
        if (-not $live) { continue }
        Write-Log "关闭 $($target.Name) (PID $($target.ProcessId))..." "Yellow"
        try {
            Stop-Process -InputObject $live -Force -ErrorAction Stop
            if (-not $live.WaitForExit(10000)) { throw "等待进程退出超时" }
        } catch {
            if (Get-Process -Id $target.ProcessId -ErrorAction SilentlyContinue) {
                throw "无法关闭 $($target.Name) (PID $($target.ProcessId))：$($_.Exception.Message)。请以管理员身份运行打包脚本。"
            }
        }
    }
    # 再次枚举，发现残留时中止，不带着占用继续编译。
    $remaining = @(Get-RMTBuildProcesses -Processes @(Get-CimInstance Win32_Process -Filter $filter) -Root $ProjectRoot)
    if ($remaining.Count) { throw "RMT 工作进程仍在运行：$($remaining.ProcessId -join ', ')，已取消打包。" }
    Write-Log "[OK] 当前项目的 RMT 和 Worker 已退出，可开始打包" "Green"
}

function Get-RMTBuildProcesses {
    param([object[]]$Processes, [string]$Root)
    $rootPath = [IO.Path]::GetFullPath($Root).TrimEnd('\')
    $mainScript = Join-Path $rootPath 'RMT.ahk'
    $workerScript = Join-Path $rootPath 'Thread\Work.ahk'
    $workerPaths = @('Thread\Work.exe', 'ReleaseX64\Thread\Work.exe', 'ReleaseX86\Thread\Work.exe') | ForEach-Object { Join-Path $rootPath $_ }
    $updatePaths = $workerPaths | ForEach-Object { Join-Path (Split-Path $_ -Parent) 'Update.exe' }
    foreach ($proc in $Processes) {
        $exe = $proc.ExecutablePath
        if ($exe) {
            $exe = [IO.Path]::GetFullPath($exe)
            if ($proc.Name -eq 'Work.exe' -and $workerPaths -contains $exe) { $proc; continue }
            if ($proc.Name -eq 'Update.exe' -and $updatePaths -contains $exe) { $proc; continue }
            if (($proc.Name -eq 'RMT.exe' -or $proc.Name -like 'RMTv*.exe') -and (Split-Path $exe -Parent) -in @($rootPath, (Join-Path $rootPath 'ReleaseX64'), (Join-Path $rootPath 'ReleaseX86'))) { $proc; continue }
        }
        if ($proc.Name -notlike 'AutoHotkey*' -or -not $proc.CommandLine) { continue }
        # 匹配完整脚本参数，避免误关其它项目或 RMT.ahk.bak 等相似名称。
        foreach ($scriptPath in @($mainScript, $workerScript)) {
            $pattern = '(?i)(?:^|\s)(?:"' + [regex]::Escape($scriptPath).Replace('\\', '[\\/]') + '"|' + [regex]::Escape($scriptPath).Replace('\\', '[\\/]') + ')(?=\s|$)'
            if ($proc.CommandLine -match $pattern) { $proc; break }
        }
    }
}

# ============================================================
# 编译函数
# ============================================================

# Ahk2Exe 在 %TEMP% 生成临时文件再 FileMove；系统 TEMP 可能无权限移出 exe，
# 但仍可能报 Successfully compiled / 退出码 0。统一改用项目内临时目录。
function Repair-Ahk2ExeTemp {
    $ahkTemp = Join-Path $ProjectRoot "Cache\Build\Ahk2ExeTemp"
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
        Write-Log "Ahk2Exe 临时目录改用项目内 $ahkTemp（原 TEMP=$cur）" "Yellow"
    }
}

function Compile {
    param(
        [string]$AhkFile,
        [string]$BaseExe,
        [string]$OutputExe,
        [string]$IconPath,
        [string]$Name = "编译"
    )

    Repair-Ahk2ExeTemp

    # /silent：禁用所有消息框（编译失败不再弹窗），错误写入 stderr、成功信息写入 stdout。
    # 日志重定向到文件后统一打印/清理。详见官方文档 Scripts.htm#ahk2exe。
    $logDir = Join-Path $ProjectRoot "Cache\Build"
    if (-not (Test-Path $logDir)) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    }
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss_fff"
    $stdoutLog = Join-Path $logDir "Ahk2Exe_${Name}_${stamp}.out.log"
    $stderrLog = Join-Path $logDir "Ahk2Exe_${Name}_${stamp}.err.log"

    $arguments = @(
        "/in", "`"$AhkFile`"",
        "/icon", "`"$IconPath`"",
        "/base", "`"$BaseExe`"",
        "/out", "`"$OutputExe`"",
        "/silent"
    )

    Write-Log "  执行: Ahk2Exe /in ... /icon ... /base ... /out ... /silent" "Gray"
    $process = Start-Process -FilePath $script:Ahk2exe `
        -ArgumentList $arguments `
        -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $stdoutLog `
        -RedirectStandardError $stderrLog

    # 退出码：0 表示成功，非 0 表示错误类型（见 Ahk2Exe 的 ErrorCodes.md）
    if ($null -ne $process.ExitCode -and $process.ExitCode -ne 0) {
        Write-Log "  [ERROR] $Name 编译失败，退出码: $($process.ExitCode)" "Red"
        Show-CompileOutput -StderrLog $stderrLog -StdoutLog $stdoutLog
        return $false
    }

    Start-Sleep -Milliseconds 500

    # 个别环境下重定向后取不到退出码，此时以输出文件是否生成为准
    if (-not (Test-Path -LiteralPath $OutputExe -PathType Leaf) -or (Get-Item -LiteralPath $OutputExe).Length -eq 0) {
        Write-Log "  [ERROR] $Name 编译失败（未生成输出文件）" "Red"
        Show-CompileOutput -StderrLog $stderrLog -StdoutLog $stdoutLog
        return $false
    }

    # 编译成功，清理临时日志
    Remove-Item $stdoutLog, $stderrLog -Force -ErrorAction SilentlyContinue

    $size = [math]::Round((Get-Item $OutputExe).Length / 1MB, 2)
    Write-Log "  [OK] $Name 成功 (${size} MB)" "Green"
    return $true
}

# 打印 Ahk2Exe 编译输出（优先 stderr，为空时用 stdout 兜底）
function Show-CompileOutput {
    param(
        [string]$StderrLog,
        [string]$StdoutLog
    )

    $lines = @()
    if (Test-Path $StderrLog) { $lines += Get-Content $StderrLog }
    if (-not $lines -and (Test-Path $StdoutLog)) { $lines += Get-Content $StdoutLog }
    if (-not $lines) { return }

    Write-Host "  -------- Ahk2Exe 输出 --------" -ForegroundColor Yellow
    $lines | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    Write-Host "  ------------------------------" -ForegroundColor Yellow
    Write-Log "  编译日志已保留: $StderrLog" "Gray"
}

function Pack-HelpDoc {
    $WebDir = Join-Path $ProjectRoot "Docs/Web/JS"

    if (-not (Test-Path (Join-Path $WebDir "SingleHtml.js"))) {
        Write-Log "未找到 SingleHtml.js，跳过" "Yellow"
        return $true
    }
    if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
        Write-Log "未找到 Node.js，跳过" "Yellow"
        return $true
    }

    Write-Log "Node.js $(node -v) 打包中..." "Gray"
    Push-Location $WebDir
    try {
        $proc = Start-Process -FilePath "node" -ArgumentList "SingleHtml.js" -NoNewWindow -Wait -PassThru
        if ($null -eq $proc.ExitCode -or $proc.ExitCode -ne 0) {
            Write-Log "  [ERROR] SingleHtml.js 退出码: $($proc.ExitCode)" "Red"
            return $false
        }
    }
    finally { Pop-Location }

    $indexHtml = Join-Path $ProjectRoot "Docs\Web\index.html"
    if (-not (Test-Path $indexHtml)) {
        Write-Log "帮助文档打包失败：未生成 Docs\Web\index.html" "Red"
        return $false
    }

    $size = [math]::Round((Get-Item $indexHtml).Length / 1MB, 2)
    Write-Log "[OK] 帮助文档打包成功 (${size} MB)：Docs\Web\index.html" "Green"
    return $true
}

# ============================================================
# 发行版函数
# ============================================================

function Compile-Updater {
    param([string]$BaseExe, [string]$OutputExe, [string]$IconPath)

    # 先移除旧文件；即使编译器未返回退出码，也不能把旧文件当作本次产物。
    if (Test-Path -LiteralPath $OutputExe) {
        Remove-Item -LiteralPath $OutputExe -Force
    }
    return (Compile -AhkFile $script:UpdateAhk -BaseExe $BaseExe -OutputExe $OutputExe -IconPath $IconPath -Name "Update.exe")
}

function New-Release {
    param([string]$Type) # "x64" or "x86" or "both"

    Write-Section "创建发行版"
    Write-Log "模式: $Type" "Cyan"

    # 获取版本号
    $version = Get-Version
    if (-not $version) {
        Write-Log "无法获取版本号，取消发行版创建" "Red"
        return $false
    }

    # 先编 RMT.dll，后面拷进 Release 和资源清单的才是这一版
    $rmtBuild = Join-Path $ProjectRoot "Plugins\RMT\buildDll.ps1"
    if (Test-Path -LiteralPath $rmtBuild) {
        Write-Log "编译 Plugins\RMT\RMT.dll ..." "Gray"
        & powershell -NoProfile -ExecutionPolicy Bypass -File $rmtBuild -NoPause
        if ($LASTEXITCODE -ne 0) {
            throw "RMT.dll 编译失败，请检查 $ProjectRoot\Cache\Build\RMT-dll-build.log"
        }
    }

    $RmtAhk = Join-Path $ProjectRoot "RMT.ahk"
    $IconPath = Join-Path $ProjectRoot "Images\Soft\rabbit.ico"

    if ($Type -eq "x64" -or $Type -eq "both") {
        Write-Step 1 "生成 ReleaseX64"
        $releaseDir = Join-Path $ProjectRoot "ReleaseX64"
        $releaseThread = Join-Path $releaseDir "Thread"

        # 创建目录
        New-Item -ItemType Directory -Path $releaseThread -Force | Out-Null

        # 复制 Lang 目录
        Write-Log "复制 Lang 目录..." "Gray"
        if (Test-Path "$releaseDir\Lang") {
            Remove-Item "$releaseDir\Lang" -Recurse -Force
        }
        Copy-Item -Path "$ProjectRoot\Lang" -Destination "$releaseDir\Lang" -Force -Recurse -ErrorAction SilentlyContinue

        Write-Log "复制 Images 和内置桌宠图片..." "Gray"
        Copy-RmtReleaseImages $releaseDir

        # 只复制 Themes\builtin；Themes\user 是本机用户主题，不进包、不被更新覆盖
        Write-Log "复制 Themes\builtin ..." "Gray"
        $themesBuiltinSrc = Join-Path $ProjectRoot "Themes\builtin"
        $themesBuiltinDst = Join-Path $releaseDir "Themes\builtin"
        if (Test-Path $themesBuiltinDst) {
            Remove-Item $themesBuiltinDst -Recurse -Force
        }
        New-Item -ItemType Directory -Path (Join-Path $releaseDir "Themes") -Force | Out-Null
        if (Test-Path $themesBuiltinSrc) {
            Copy-Item -Path $themesBuiltinSrc -Destination $themesBuiltinDst -Force -Recurse -ErrorAction SilentlyContinue
        }

        # 复制帮助文档
        Copy-HelpDocs -ReleaseDir $releaseDir

        # 复制许可证与附加声明（AGPL-3.0 分发义务）
        Copy-LegalDocs -ReleaseDir $releaseDir

        # 删除旧 Work.exe
        Remove-OldFiles -Dir $releaseThread -Filter "Work.exe"

        # 编译 Work.exe
        if (-not (Compile -AhkFile $script:WorkAhk -BaseExe $script:Base64Exe -OutputExe "$releaseThread\Work.exe" -IconPath $IconPath -Name "Work.exe")) {
            return $false
        }

        Remove-OldFiles -Dir $releaseDir -Filter "RMTv*.exe"
        Copy-Item -LiteralPath (Join-Path $ProjectRoot "Thread\Update.exe") -Destination "$releaseThread\Update.exe" -Force
        if (-not (Compile -AhkFile $RmtAhk -BaseExe $script:Base64Exe -OutputExe "$releaseDir\RMT.exe" -IconPath $IconPath -Name "RMT.exe")) {
            return $false
        }

        # 复制 OpenCV DLL (x64)
        Write-Log "复制 OpenCV DLL (x64)..." "Gray"
        Copy-OpenCV -ReleaseDir $releaseDir -Arch "x64"

        # 复制文字识别插件 RapidOcr (x64)
        Write-Log "复制 RapidOcr 插件 (x64)..." "Gray"
        Copy-RapidOcr -ReleaseDir $releaseDir -Arch "x64"
        # Tesseract 改为扩展下载；清理重复打包时上次留下的运行库与模型。
        $tesseractDir = [IO.Path]::GetFullPath((Join-Path $releaseDir "Plugins\TesseractOcr"))
        $expectedDir = [IO.Path]::GetFullPath((Join-Path $ProjectRoot "ReleaseX64\Plugins\TesseractOcr"))
        if ($tesseractDir -ne $expectedDir) { throw "Tesseract 清理目录不符: $tesseractDir" }
        if (Test-Path -LiteralPath $tesseractDir) {
            Remove-Item -LiteralPath $tesseractDir -Recurse -Force
        }

        # 复制 AHK-XAML DLL
        Write-Log "复制 AHK-XAML DLL..." "Gray"
        Copy-XamlDlls -ReleaseDir $releaseDir -Arch "x64"

        # 复制 AhiDriver（DLL + Interception 安装包）
        Write-Log "复制 AhiDriver (x64)..." "Gray"
        Copy-AhiDriver -ReleaseDir $releaseDir -Arch "x64"

        # 复制 VIIPER 使用说明
        Write-Log "复制 VIIPER 使用说明..." "Gray"
        Copy-ViiperDocs -ReleaseDir $releaseDir

        # 复制语音触发插件 Voice (x64)
        Write-Log "复制 Voice 插件 (x64)..." "Gray"
        Copy-Voice -ReleaseDir $releaseDir -Arch "x64"

        # 复制本地翻译插件 Translate（x64 专用：1.3 GB 模型放不进 32 位地址空间）
        Write-Log "复制 Translate 插件 (x64)..." "Gray"
        Copy-Translate -ReleaseDir $releaseDir

        # 复制实时字幕插件 LiveSubtitle
        Write-Log "复制 LiveSubtitle 插件..." "Gray"
        Copy-LiveSubtitle -ReleaseDir $releaseDir -Arch x64

        Copy-RuntimePlugins -ReleaseDir $releaseDir -Arch "x64"

        Write-Log "复制 PetHost ..." "Gray"
        Copy-PetHost -ReleaseDir $releaseDir
    }

    if ($Type -eq "x86" -or $Type -eq "both") {
        Write-Step 2 "生成 ReleaseX86"
        $releaseDir = Join-Path $ProjectRoot "ReleaseX86"
        $releaseThread = Join-Path $releaseDir "Thread"

        # 创建目录
        New-Item -ItemType Directory -Path $releaseThread -Force | Out-Null

        # 复制 Lang 目录
        Write-Log "复制 Lang 目录..." "Gray"
        if (Test-Path "$releaseDir\Lang") {
            Remove-Item "$releaseDir\Lang" -Recurse -Force
        }
        Copy-Item -Path "$ProjectRoot\Lang" -Destination "$releaseDir\Lang" -Force -Recurse -ErrorAction SilentlyContinue

        Write-Log "复制 Images 和内置桌宠图片..." "Gray"
        Copy-RmtReleaseImages $releaseDir

        # 只复制 Themes\builtin；Themes\user 是本机用户主题，不进包、不被更新覆盖
        Write-Log "复制 Themes\builtin ..." "Gray"
        $themesBuiltinSrc = Join-Path $ProjectRoot "Themes\builtin"
        $themesBuiltinDst = Join-Path $releaseDir "Themes\builtin"
        if (Test-Path $themesBuiltinDst) {
            Remove-Item $themesBuiltinDst -Recurse -Force
        }
        New-Item -ItemType Directory -Path (Join-Path $releaseDir "Themes") -Force | Out-Null
        if (Test-Path $themesBuiltinSrc) {
            Copy-Item -Path $themesBuiltinSrc -Destination $themesBuiltinDst -Force -Recurse -ErrorAction SilentlyContinue
        }

        # 复制帮助文档
        Copy-HelpDocs -ReleaseDir $releaseDir

        # 复制许可证与附加声明（AGPL-3.0 分发义务）
        Copy-LegalDocs -ReleaseDir $releaseDir

        # 删除旧 Work.exe
        Remove-OldFiles -Dir $releaseThread -Filter "Work.exe"

        # 编译 Work.exe (32位)
        if (-not (Compile -AhkFile $script:WorkAhk -BaseExe $script:Base32Exe -OutputExe "$releaseThread\Work.exe" -IconPath $IconPath -Name "Work.exe")) {
            return $false
        }

        Remove-OldFiles -Dir $releaseDir -Filter "RMTv*.exe"
        if (-not (Compile-Updater -BaseExe $script:Base32Exe -OutputExe "$releaseThread\Update.exe" -IconPath $IconPath)) {
            return $false
        }
        if (-not (Compile -AhkFile $RmtAhk -BaseExe $script:Base32Exe -OutputExe "$releaseDir\RMT.exe" -IconPath $IconPath -Name "RMT.exe")) {
            return $false
        }

        # 复制 OpenCV DLL (x86)
        Write-Log "复制 OpenCV DLL (x86)..." "Gray"
        Copy-OpenCV -ReleaseDir $releaseDir -Arch "x86"

        # 复制文字识别插件 RapidOcr (x86)
        Write-Log "复制 RapidOcr 插件 (x86)..." "Gray"
        Copy-RapidOcr -ReleaseDir $releaseDir -Arch "x86"
        Copy-TesseractOcr -ReleaseDir $releaseDir -Arch "x86"

        # 复制 AHK-XAML DLL
        Write-Log "复制 AHK-XAML DLL..." "Gray"
        Copy-XamlDlls -ReleaseDir $releaseDir -Arch "x86"

        # 复制 AhiDriver（DLL + Interception 安装包）
        Write-Log "复制 AhiDriver (x86)..." "Gray"
        Copy-AhiDriver -ReleaseDir $releaseDir -Arch "x86"

        # 复制 VIIPER 使用说明
        Write-Log "复制 VIIPER 使用说明..." "Gray"
        Copy-ViiperDocs -ReleaseDir $releaseDir

        # 复制语音触发插件 Voice (x86)
        Write-Log "复制 Voice 插件 (x86)..." "Gray"
        Copy-Voice -ReleaseDir $releaseDir -Arch "x86"

        # 复制实时字幕插件 LiveSubtitle
        Write-Log "复制 LiveSubtitle 插件..." "Gray"
        Copy-LiveSubtitle -ReleaseDir $releaseDir -Arch x86

        Copy-RuntimePlugins -ReleaseDir $releaseDir -Arch "x86"

        Write-Log "复制 PetHost ..." "Gray"
        Copy-PetHost -ReleaseDir $releaseDir
    }

    # 输出目录：命令行 -OutDir 优先，默认桌面\RMTRelease
    $rmtReleaseDir = if ($OutDir) {
        [IO.Path]::GetFullPath($OutDir)
    } else {
        Join-Path ([Environment]::GetFolderPath("Desktop")) "RMTRelease"
    }
    Write-Section "创建发行包到 $rmtReleaseDir"

    # 删除旧的 RMTRelease 目录
    if (Test-Path $rmtReleaseDir) {
        Write-Log "删除旧 RMTRelease 目录..." "Yellow"
        Remove-Item $rmtReleaseDir -Recurse -Force
    }

    $versionDir = Join-Path $rmtReleaseDir "RMTv$version"
    New-Item -ItemType Directory -Path $versionDir -Force | Out-Null
    Write-Log "创建 $versionDir" "Gray"

    if ($Type -eq "x64" -or $Type -eq "both") {
        $destX64 = Join-Path $versionDir "RMTv${version}_x64"
        New-Item -ItemType Directory -Path $destX64 -Force | Out-Null
        Write-Log "复制 ReleaseX64 to $destX64 ..." "Gray"
        Copy-Item -Path "$ProjectRoot\ReleaseX64\*" -Destination $destX64 -Recurse -Force
    }

    if ($Type -eq "x86" -or $Type -eq "both") {
        $destX86 = Join-Path $versionDir "RMTv${version}_x86"
        New-Item -ItemType Directory -Path $destX86 -Force | Out-Null
        Write-Log "复制 ReleaseX86 to $destX86 ..." "Gray"
        Copy-Item -Path "$ProjectRoot\ReleaseX86\*" -Destination $destX86 -Recurse -Force
    }

    # 生成资源清单目录（对应 Main\SelfCheck.ahk 的文件校验清单）
    # Lang.zip 跟随版本进架构目录（预览版与正式版语言包互不覆盖）；
    # 企业赞助 logo 使用 Common/Sponsor.zip；默认 RMT 图由 FileInstall 内嵌，不另打包生成。
    Write-Section "生成资源清单 (RMTAssets)"
    if ($Type -eq "x64" -or $Type -eq "both") {
        New-RMTAssets -Arch "x64" -ReleaseDir $rmtReleaseDir -PackageDir $destX64
    }
    if ($Type -eq "x86" -or $Type -eq "both") {
        New-RMTAssets -Arch "x86" -ReleaseDir $rmtReleaseDir -PackageDir $destX86
    }

    Write-Section "压缩发行包"
    if ($Type -eq "x64" -or $Type -eq "both") {
        Compress-ReleaseZip -SourceDir (Join-Path $versionDir "RMTv${version}_x64") -ZipPath (Join-Path $rmtReleaseDir "RMTv${version}_x64.zip")
    }
    if ($Type -eq "x86" -or $Type -eq "both") {
        Compress-ReleaseZip -SourceDir (Join-Path $versionDir "RMTv${version}_x86") -ZipPath (Join-Path $rmtReleaseDir "RMTv${version}_x86.zip")
    }

    # 删除 ReleaseX64/ReleaseX86 下的 RMT*.exe
    Write-Section "清理临时文件"
    if ($Type -eq "x64" -or $Type -eq "both") {
        Write-Log "删除 ReleaseX64 下的 RMT*.exe..." "Gray"
        Get-ChildItem (Join-Path $ProjectRoot "ReleaseX64") -Filter "RMT*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item $_.FullName -Force
            Write-Log "  已删除: $($_.Name)" "Yellow"
        }
    }
    if ($Type -eq "x86" -or $Type -eq "both") {
        Write-Log "删除 ReleaseX86 下的 RMT*.exe..." "Gray"
        Get-ChildItem (Join-Path $ProjectRoot "ReleaseX86") -Filter "RMT*.exe" -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item $_.FullName -Force
            Write-Log "  已删除: $($_.Name)" "Yellow"
        }
    }

    Write-Section "发行版创建完成"
    Write-Log "to $versionDir\RMTv${version}_x64" "White"
    if ($Type -eq "both") {
        Write-Log "to $versionDir\RMTv${version}_x86" "White"
    }
    Write-Log "to $rmtReleaseDir\RMTv${version}_x64.zip" "White"
    if ($Type -eq "both") {
        Write-Log "to $rmtReleaseDir\RMTv${version}_x86.zip" "White"
    }
    Write-Log "to $rmtReleaseDir\RMTAssets_x64" "White"
    if ($Type -eq "both") {
        Write-Log "to $rmtReleaseDir\RMTAssets_x86" "White"
    }
    return $true
}

function Copy-HelpDocs {
    param([string]$ReleaseDir)

    # 源码帮助页在 Docs\Web，知识库在 Docs\Knowledge；每次打包同步到发行版 Docs。
    $indexSrc = Join-Path $ProjectRoot "Docs\Web\index.html"
    $indexDst = Join-Path $ReleaseDir "Docs\index.html"
    $docsDir = Join-Path $ReleaseDir "Docs"
    New-Item -ItemType Directory -Path $docsDir -Force | Out-Null
    # 清理上次同步的知识库，防止已删除的文档残留在新包。
    $knowledgeDst = Join-Path $docsDir "Knowledge"
    if (Test-Path -LiteralPath $knowledgeDst) {
        Remove-Item -LiteralPath $knowledgeDst -Recurse -Force
    }
    # 内置知识库只发行 Markdown，不复制自定义资料、生成的检索缓存或本机文件。
    $sourceKnowledge = Join-Path $ProjectRoot 'Docs\Knowledge'
    $articles = @(Get-ChildItem -LiteralPath $sourceKnowledge -Recurse -Filter '*.md' -File -ErrorAction Stop)
    if (!$articles.Count) { throw '内置知识库为空' }
    foreach ($article in $articles) {
        $dest = Join-Path $knowledgeDst $article.FullName.Substring($sourceKnowledge.Length + 1)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
        Copy-Item -LiteralPath $article.FullName -Destination $dest -Force
    }
    $manualDst = Join-Path $knowledgeDst "Manual"
    New-Item -ItemType Directory -Path $manualDst -Force | Out-Null
    Get-ChildItem -LiteralPath (Join-Path $ProjectRoot "Docs\Web") -Filter '*.md' -File |
        Where-Object { $_.Name -ne '图片资源.md' } |
        Copy-Item -Destination $manualDst -Force
    Copy-Item -LiteralPath (Join-Path $ProjectRoot "README.md") -Destination $manualDst -Force
    $knowledgeRoot = [IO.Path]::GetFullPath($knowledgeDst)
    $knowledgeFiles = @(Get-ChildItem -LiteralPath $knowledgeDst -Recurse -Filter '*.md' -File |
        ForEach-Object { $_.FullName.Substring($knowledgeRoot.Length + 1).Replace('\', '/') } | Sort-Object)
    [IO.File]::WriteAllLines((Join-Path $knowledgeDst 'files.txt'), $knowledgeFiles, [Text.UTF8Encoding]::new($false))
    # 删除旧布局的生成文件；发行版只保留 Docs 下的帮助入口。
    $legacyIndex = Join-Path $ReleaseDir "index.html"
    if (Test-Path -LiteralPath $legacyIndex) { Remove-Item -LiteralPath $legacyIndex -Force }
    if (Test-Path -LiteralPath $indexSrc) {
        Copy-IntoRelease -Source $indexSrc -Destination $indexDst
        Write-Log "  已复制: Docs\index.html 和 Docs\Knowledge" "Gray"
    } else {
        Write-Log "  [WARN] 未找到帮助文档: index.html（先确认 Docs\Web\JS\SingleHtml.js 已生成）" "Yellow"
    }
}

# AGPL-3.0 要求随目标代码附带许可文本，发行包根放一份 LICENSE 与附加声明。
# YOLO 内核依赖的 ultralytics-inference 同为 AGPL-3.0，靠这份许可与公开源码满足义务。
function Copy-LegalDocs {
    param([string]$ReleaseDir)

    # 本地 AI 模型与官方运行组件按需下载；双架构只附带说明和许可文本。
    $aiLegalDir = Join-Path $ReleaseDir "Plugins\AI"
    New-Item -ItemType Directory -Path $aiLegalDir -Force | Out-Null
    foreach ($name in @("README.md", "LICENSE-llama.cpp.txt", "LICENSE-Qwen.txt")) {
        Copy-Item -LiteralPath (Join-Path $ProjectRoot ("Plugins\AI\" + $name)) -Destination $aiLegalDir -Force
    }

    # Windows OCR 封装已编译进程序，双架构发行包均附带其 MIT 许可证。
    $ocrLegalDir = Join-Path $ReleaseDir "Plugins\WindowsOcr"
    New-Item -ItemType Directory -Path $ocrLegalDir -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $ProjectRoot "Plugins\WindowsOcr\LICENSE") -Destination $ocrLegalDir -Force

    foreach ($name in @("LICENSE", "DISCLAIMER.md")) {
        $src = Join-Path $ProjectRoot $name
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $ReleaseDir $name) -Force
            Write-Log "  已复制: $name" "Gray"
        } else {
            Write-Log "  [WARN] 未找到许可文件: $name" "Yellow"
        }
    }
}

# 覆盖复制。目标若是已加载的 dll/exe，直接 Copy-Item -Force 会报「用户映射区域」。
# 先读到旁边的临时文件，再把旧文件改名换上。正在运行的映像允许改名，不允许原地截断。
function Copy-IntoRelease {
    param([string]$Source, [string]$Destination)

    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    $tmp = "$Destination.copying"
    $bak = "$Destination.old"
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }

    $in = [IO.File]::Open($Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $out = [IO.File]::Open($tmp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try { $in.CopyTo($out) } finally { $out.Dispose() }
    } finally { $in.Dispose() }

    $renamed = $false
    if (Test-Path -LiteralPath $Destination) {
        if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
        Move-Item -LiteralPath $Destination -Destination $bak -Force
        $renamed = $true
    }
    try {
        Move-Item -LiteralPath $tmp -Destination $Destination -Force
    } catch {
        if ($renamed -and -not (Test-Path -LiteralPath $Destination) -and (Test-Path -LiteralPath $bak)) {
            Move-Item -LiteralPath $bak -Destination $Destination -Force
        }
        throw
    }
    if ($renamed) {
        Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue
    }
}


function Copy-OpenCV {
    param([string]$ReleaseDir, [string]$Arch)

    $srcDir = Join-Path $ProjectRoot "Plugins\OpenCV\$Arch"
    $dstDir = Join-Path $ReleaseDir "Plugins\OpenCV\$Arch"

    if (-not (Test-Path $srcDir)) {
        Write-Log "  [ERROR] OpenCV 源目录不存在: $srcDir" "Yellow"
        return
    }

    New-Item -ItemType Directory -Path $dstDir -Force | Out-Null

    Get-ChildItem $srcDir -File | ForEach-Object {
        Copy-Item $_.FullName -Destination $dstDir -Force
        Write-Log "  已复制: OpenCV/$Arch/$($_.Name)" "Gray"
    }

    $featureModel = Join-Path $ProjectRoot "Plugins\OpenCV\models\feat_s8.onnx"
    if (Test-Path -LiteralPath $featureModel) {
        $dstModels = Join-Path $ReleaseDir "Plugins\OpenCV\models"
        New-Item -ItemType Directory -Path $dstModels -Force | Out-Null
        Copy-Item -LiteralPath $featureModel -Destination $dstModels -Force
        Write-Log "  已复制: OpenCV/models/feat_s8.onnx" "Gray"
    }
}

function Copy-XamlDlls {
    param([string]$ReleaseDir, [string]$Arch = "x64")

    $srcDepDir = Join-Path $ProjectRoot "Plugins\AHK-XAML\lib\dep"
    $dstDepDir = Join-Path $ReleaseDir "Plugins\AHK-XAML\lib\dep"
    New-Item -ItemType Directory -Path $dstDepDir -Force | Out-Null
    # 不借用开发机上可能已经过时的 AnyCPU 引擎；确保与当前消息协议和原生 Loader 位数一致。
    Build-XamlEngine -SourceDir $srcDepDir -Destination (Join-Path $dstDepDir "ahk-xaml.dll") -Arch $Arch
    Write-Log "  已编译: AHK-XAML/lib/dep/ahk-xaml.dll ($Arch)" "Gray"

    # WebView2 依赖三件套（Microsoft.Web.WebView2.Core/Wpf + WebView2Loader），
    # 首次跑软件时会由 RestoreWebView2Dlls 自动从 NuGet 下载到 lib/dep/WebView2/
    $wvDepSrc = Join-Path $srcDepDir "WebView2"
    if (Test-Path $wvDepSrc) {
        $wvFiles = @("Microsoft.Web.WebView2.Core.dll", "Microsoft.Web.WebView2.Wpf.dll")
        $missing = @()
        foreach ($f in $wvFiles) {
            $s = Join-Path $wvDepSrc $f
            if (Test-Path $s) {
                Copy-Item $s -Destination $dstDepDir -Force
            } else {
                $missing += $f
            }
        }
        # WebView2Loader 是原生 DLL。开发机默认只下到 x64；x86 放在 WebView2\x86\
        $loaderSrc = if ($Arch -eq "x86") {
            Join-Path $wvDepSrc "x86\WebView2Loader.dll"
        } else {
            Join-Path $wvDepSrc "WebView2Loader.dll"
        }
        if (Test-Path $loaderSrc) {
            Copy-Item $loaderSrc -Destination (Join-Path $dstDepDir "WebView2Loader.dll") -Force
        } else {
            $missing += "WebView2Loader.dll ($Arch)"
        }
        if ($missing.Count -eq 0) {
            Write-Log "  已复制: AHK-XAML/lib/dep/WebView2 三件套 ($Arch)" "Gray"
        } else {
            Write-Log ("  [WARN] WebView2 依赖不全，缺: " + ($missing -join ", ")) "Yellow"
        }
    } else {
        Write-Log "  [WARN] 未找到 lib/dep/WebView2（先跑一次软件让其自动下载），Release 将缺少 WebView2 依赖" "Yellow"
    }

    # WpfAnimatedGif.dll 在 dep/WpfAnimatedGif 子目录
    $gifSrc = Join-Path $srcDepDir "WpfAnimatedGif\WpfAnimatedGif.dll"
    $gifDstDir = Join-Path $dstDepDir "WpfAnimatedGif"
    if (Test-Path $gifSrc) {
        New-Item -ItemType Directory -Path $gifDstDir -Force | Out-Null
        Copy-Item $gifSrc -Destination $gifDstDir -Force
        Write-Log "  已复制: AHK-XAML/lib/dep/WpfAnimatedGif/WpfAnimatedGif.dll" "Gray"
    } else {
        Write-Log "  [WARN] 未找到: AHK-XAML/lib/dep/WpfAnimatedGif/WpfAnimatedGif.dll" "Yellow"
    }
}

function Copy-AhiDriver {
    param([string]$ReleaseDir, [string]$Arch) # Arch: "x64" / "x86"

    $srcDir = Join-Path $ProjectRoot "Plugins\AhiDriver"
    $dstDir = Join-Path $ReleaseDir "Plugins\AhiDriver"

    # 清理旧版 Plugins\AHI 目录（安装包已并入 AhiDriver\installer）
    $legacyAhiDir = Join-Path $ReleaseDir "Plugins\AHI"
    if (Test-Path $legacyAhiDir) {
        Remove-Item $legacyAhiDir -Recurse -Force
        Write-Log "  已清理旧目录: Plugins/AHI" "Yellow"
    }

    if (-not (Test-Path $srcDir)) {
        Write-Log "  [WARN] AhiDriver 源目录不存在: $srcDir" "Yellow"
        return
    }

    if (Test-Path $dstDir) {
        Remove-Item $dstDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $dstDir -Force | Out-Null

    # 运行时只需对应架构的 DLL；ahk 源文件已编译进主程序/Worker
    $files = @(
        "AutoHotInterception.dll",
        "$Arch\interception.dll"
    )
    foreach ($rel in $files) {
        $src = Join-Path $srcDir $rel
        $dst = Join-Path $dstDir $rel
        if (Test-Path $src) {
            $parent = Split-Path $dst -Parent
            if (-not (Test-Path $parent)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            Copy-Item $src -Destination $dst -Force
            Write-Log "  已复制: AhiDriver/$rel" "Gray"
        } else {
            Write-Log "  [WARN] 未找到: AhiDriver/$rel" "Yellow"
        }
    }

    # Interception 安装包（installer 子目录：install.ps1 / 安装卸载.bat / install-interception.exe）
    $installerSrc = Join-Path $srcDir "installer"
    $installerDst = Join-Path $dstDir "installer"
    if (Test-Path $installerSrc) {
        if (Test-Path $installerDst) {
            Remove-Item $installerDst -Recurse -Force
        }
        Copy-Item -Path $installerSrc -Destination $installerDst -Recurse -Force
        # 不把本机安装日志打进发行包
        $logFile = Join-Path $installerDst "install-log.txt"
        if (Test-Path $logFile) {
            Remove-Item $logFile -Force -ErrorAction SilentlyContinue
        }
        Write-Log "  已复制: AhiDriver/installer" "Gray"
    } else {
        Write-Log "  [WARN] 未找到: AhiDriver/installer" "Yellow"
    }
}

# VIIPER 发行说明
function Copy-ViiperDocs {
    param([string]$ReleaseDir)

    $dstDir = Join-Path $ReleaseDir "Plugins"
    New-Item -ItemType Directory -Path $dstDir -Force | Out-Null

    # VIIPER 客户端已编译进程序；发行包带上驱动与服务准备说明。
    $viiperDocDir = Join-Path $dstDir "VIIPER"
    New-Item -ItemType Directory -Path $viiperDocDir -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $ProjectRoot "Plugins\VIIPER\README.md") -Destination $viiperDocDir -Force

}

# 语音触发插件（Voice）：按架构复制运行时 DLL + 关键词模型。
# 流式识别模型 stt_stream 约 160MB，缺文件时由语音转文字窗口按需下载，不进发行包。
function Copy-Voice {
    param([string]$ReleaseDir, [string]$Arch) # Arch: "x64" / "x86"

    $srcDir = Join-Path $ProjectRoot "Plugins\Voice\$Arch"
    $dstDir = Join-Path $ReleaseDir "Plugins\Voice\$Arch"

    if (-not (Test-Path $srcDir)) {
        Write-Log "  [WARN] Voice 源目录不存在: $srcDir" "Yellow"
        return
    }

    New-Item -ItemType Directory -Path $dstDir -Force | Out-Null

    # 架构相关的运行时 DLL（VoiceDll + sherpa c-api + onnxruntime）
    Get-ChildItem $srcDir -File | ForEach-Object {
        Copy-Item $_.FullName -Destination $dstDir -Force
        Write-Log "  已复制: Voice/$Arch/$($_.Name)" "Gray"
    }

    $voiceRoot = Join-Path $ReleaseDir "Plugins\Voice"
    foreach ($scriptName in 'GetTtsModel.ps1', 'DownloadDependency.ps1') {
        Copy-Item (Join-Path $ProjectRoot "Plugins\Voice\$scriptName") $voiceRoot -Force -ErrorAction Stop
    }
    $vadDir = Join-Path $voiceRoot "models\vad"
    New-Item -ItemType Directory -Path $vadDir -Force | Out-Null
    Copy-Item (Join-Path $ProjectRoot "Plugins\Voice\models\vad\silero_vad.onnx") $vadDir -Force -ErrorAction Stop
    Copy-Item (Join-Path $ProjectRoot "Plugins\Voice\THIRD_PARTY_NOTICES.txt") $voiceRoot -Force -ErrorAction Stop

    # 关键词模型。每次覆盖，避免发行目录留着旧模型
    $modelSrc = Join-Path $ProjectRoot "Plugins\Voice\models\kws"
    $modelDst = Join-Path $ReleaseDir "Plugins\Voice\models\kws"
    if (Test-Path $modelSrc) {
        New-Item -ItemType Directory -Path $modelDst -Force | Out-Null
        Get-ChildItem $modelSrc -File | ForEach-Object {
            Copy-Item $_.FullName -Destination (Join-Path $modelDst $_.Name) -Force
            Write-Log "  已复制: Voice/models/kws/$($_.Name)" "Gray"
        }
    } else {
        Write-Log "  [WARN] Voice 模型目录不存在: $modelSrc" "Yellow"
    }

    # 上次打包可能已经复制过。发行目录里留着会再次打进 zip。
    $sttDst = Join-Path $ReleaseDir "Plugins\Voice\models\stt_stream"
    if (Test-Path $sttDst) {
        Remove-Item $sttDst -Recurse -Force
        Write-Log "  已移除按需下载模型: Voice/models/stt_stream" "Yellow"
    }
}

# 本地翻译插件（Translate）：x64 专用。llama.cpp 以共享库分发（llama.dll + ggml*.dll），
# CPU 计算后端拆成 ggml-cpu-<variant>.dll（按机器指令集自动挑），GPU 后端是官方 b12540
# 的预编译件 ggml-vulkan.dll（43 MB，着色器已内嵌），随 x64 目录一起进包。
# 翻译模型 GGUF 约 1.3 GB，超 GitHub 单文件限制且体积过大，缺文件时走按需下载，不进发行包。
function Copy-Translate {
    param([string]$ReleaseDir)

    $srcDir = Join-Path $ProjectRoot "Plugins\Translate\x64"
    $dstDir = Join-Path $ReleaseDir "Plugins\Translate\x64"

    if (-not (Test-Path $srcDir)) {
        Write-Log "  [WARN] Translate 源目录不存在: $srcDir" "Yellow"
        return
    }

    New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
    Get-ChildItem $srcDir -File | ForEach-Object {
        Copy-Item $_.FullName -Destination $dstDir -Force
        Write-Log "  已复制: Translate/x64/$($_.Name)" "Gray"
    }

    # 与 Voice 的按需模型同理：上次打包可能复制过，发行目录里留着会再次打进 zip
    $modelDst = Join-Path $ReleaseDir "Plugins\Translate\models"
    if (Test-Path $modelDst) {
        Remove-Item $modelDst -Recurse -Force
        Write-Log "  已移除按需下载模型: Translate/models" "Yellow"
    }
}

function Copy-LiveSubtitle {
    param([string]$ReleaseDir, [ValidateSet("x64","x86")][string]$Arch)
    $srcDir = Join-Path $ProjectRoot "Plugins\LiveSubtitle\bin"
    if ($Arch -eq "x86") { $srcDir = Join-Path $srcDir "x86" }
    $dstDir = Join-Path $ReleaseDir "Plugins\LiveSubtitle\bin"
    $machine = if ($Arch -eq "x86") { 0x14c } else { 0x8664 }
    foreach ($name in "LiveSubtitle.exe","TranslationCore.dll","whisper.dll","ggml.dll","ggml-base.dll","ggml-cpu.dll") {
        $src = Join-Path $srcDir $name
        $bytes = [IO.File]::ReadAllBytes($src)
        $offset = [BitConverter]::ToInt32($bytes, 60)
        if ([BitConverter]::ToUInt32($bytes, $offset) -ne 0x4550 -or [BitConverter]::ToUInt16($bytes, $offset + 4) -ne $machine) {
            throw "LiveSubtitle 架构错误 ($Arch): $src"
        }
        Copy-IntoRelease -Source $src -Destination (Join-Path $dstDir $name)
    }
    $readme = [IO.File]::ReadAllText((Join-Path $ProjectRoot "Plugins\LiveSubtitle\README.md"))
    if ($readme -notmatch '(?s)<!-- RMT-LIVE-NOTICES -->\s*```text\r?\n(.+?)\r?\n```') {
        throw "LiveSubtitle 缺少第三方许可"
    }
    $notice = Join-Path $ReleaseDir "Plugins\LiveSubtitle\THIRD_PARTY_NOTICES.txt"
    [IO.File]::WriteAllText($notice, $Matches[1] + "`n", [Text.UTF8Encoding]::new($false))
}

# 桌宠是可选的独立进程，不进运行时插件清单，也不进资源修复包。
# 缺文件只警告：主程序启动时会自己关掉桌宠。
function Copy-PetHost {
    param([string]$ReleaseDir)

    $names = @("PetHost.exe", "libwebp-LICENSE.txt")
    $srcDir = Join-Path $ProjectRoot "Plugins\PetHost"
    $dstDir = Join-Path $ReleaseDir "Plugins\PetHost"
    foreach ($name in $names) {
        $src = Join-Path $srcDir $name
        if (-not (Test-Path -LiteralPath $src)) {
            Write-Log "  [WARN] 未找到: PetHost/$name" "Yellow"
            continue
        }
        Copy-IntoRelease -Source $src -Destination (Join-Path $dstDir $name)
        Write-Log "  已复制: PetHost/$name" "Gray"
    }
}

# VC++ 2015-2022 运行库不随包分发：客户端检测到系统未安装时，下载官方
# vc_redist.{arch}.exe 静默安装。官方安装包自己知道该装什么，
# 不需要我们维护一份"完整依赖清单"，也不会出现清单漏项导致干净机器起不来。

# 发行目录运行时要靠磁盘加载、以前打包漏掉的插件
function Copy-RuntimePlugins {
    param([string]$ReleaseDir, [string]$Arch)

    # DLL 本地集成不再发行 Python 单文件程序或外部宿主启动配置。
    foreach ($legacyName in @("RMTMcps.exe", "mcp.example.json")) {
        $legacyMcp = Join-Path $ReleaseDir ("Plugins\RMTMcps\" + $legacyName)
        if (Test-Path -LiteralPath $legacyMcp) { Remove-Item -LiteralPath $legacyMcp -Force }
    }
    foreach ($mcpName in @("RMTMcps.Core.dll", "Newtonsoft.Json.dll", "Tomlyn.dll", "THIRD-PARTY-NOTICES.txt", "README.md")) {
        if (-not (Test-Path -LiteralPath (Join-Path $ProjectRoot ("Plugins\RMTMcps\" + $mcpName)))) {
            throw "MCP 发行文件缺失: $mcpName，请先在 RMTMcps 项目执行 build.ps1 -RmtRoot。"
        }
    }

    $browserDll = if ($Arch -eq "x86") { "Plugins\Browser\x86\RMT_Browser.dll" } else { "Plugins\Browser\RMT_Browser.dll" }
    $bundles = @(
        @{ Name = "TimingScheduler"; Src = "Plugins\TimingScheduler\$Arch\TimingScheduler.dll"; Dst = "Plugins\TimingScheduler\$Arch\TimingScheduler.dll" },
        @{ Name = "KeyboardCore"; Src = "Plugins\KeyboardCore\$Arch\KeyboardCore.dll"; Dst = "Plugins\KeyboardCore\$Arch\KeyboardCore.dll" },
        @{
            Name = "Audio/Start.wav"
            Src  = "Audio\Start.wav"
            Dst  = "Audio\Start.wav"
        },
        @{
            Name = "Audio/End.wav"
            Src  = "Audio\End.wav"
            Dst  = "Audio\End.wav"
        },
        @{
            Name = "Audio/Stop.wav"
            Src  = "Audio\Stop.wav"
            Dst  = "Audio\Stop.wav"
        },
        @{
            Name = "ScreenCapture/ScreenCapture.exe"
            Src  = "Plugins\ScreenCapture\ScreenCapture.exe"
            Dst  = "Plugins\ScreenCapture\ScreenCapture.exe"
        },
        @{
            Name = "ViGEm/ViGEmWrapper.dll"
            Src  = "Plugins\ViGEm\ViGEmWrapper.dll"
            Dst  = "Plugins\ViGEm\ViGEmWrapper.dll"
        },
        @{
            Name = "ViGEm/installer/ViGEmBus.exe"
            Src  = "Plugins\ViGEm\installer\ViGEmBus.exe"
            Dst  = "Plugins\ViGEm\installer\ViGEmBus.exe"
        },
        @{
            Name = "Browser/RMT_Browser.dll"
            Src  = $browserDll
            Dst  = "Plugins\Browser\RMT_Browser.dll"
        },
        @{
            Name = "Browser/LICENSE.txt"
            Src  = "Plugins\Browser\LICENSE.txt"
            Dst  = "Plugins\Browser\LICENSE.txt"
        },
        @{
            Name = "RMT/RMT.dll"
            Src  = "Plugins\RMT\RMT.dll"
            Dst  = "Plugins\RMT\RMT.dll"
        },
        @{
            Name = "RMT/RMT.ExcelHelper.exe"
            Src  = "Plugins\RMT\RMT.ExcelHelper.exe"
            Dst  = "Plugins\RMT\RMT.ExcelHelper.exe"
        },
        @{
            Name = "RMTMcps/RMTMcps.Core.dll"
            Src  = "Plugins\RMTMcps\RMTMcps.Core.dll"
            Dst  = "Plugins\RMTMcps\RMTMcps.Core.dll"
        },
        @{
            Name = "RMTMcps/Newtonsoft.Json.dll"
            Src  = "Plugins\RMTMcps\Newtonsoft.Json.dll"
            Dst  = "Plugins\RMTMcps\Newtonsoft.Json.dll"
        },
        @{
            Name = "RMTMcps/Tomlyn.dll"
            Src  = "Plugins\RMTMcps\Tomlyn.dll"
            Dst  = "Plugins\RMTMcps\Tomlyn.dll"
        },
        @{
            Name = "RMTMcps/THIRD-PARTY-NOTICES.txt"
            Src  = "Plugins\RMTMcps\THIRD-PARTY-NOTICES.txt"
            Dst  = "Plugins\RMTMcps\THIRD-PARTY-NOTICES.txt"
        },
        @{
            Name = "RMTMcps/README.md"
            Src  = "Plugins\RMTMcps\README.md"
            Dst  = "Plugins\RMTMcps\README.md"
        },
        @{
            Name = "RMTMcps/Linux-Mono.md"
            Src  = "Plugins\RMTMcps\Linux-Mono.md"
            Dst  = "Plugins\RMTMcps\Linux-Mono.md"
        },
        @{
            Name = "GameInput/GameInputWrapper.cs"
            Src  = "Plugins\GameInput\GameInputWrapper.cs"
            Dst  = "Plugins\GameInput\GameInputWrapper.cs"
        },
        @{
            Name = "GameInput/GameInputRedist.msi"
            Src  = "Plugins\GameInput\GameInputRedist.msi"
            Dst  = "Plugins\GameInput\GameInputRedist.msi"
        },
        @{
            Name = "SupportQr/QrDecode.exe"
            Src  = "Plugins\SupportQr\QrDecode.exe"
            Dst  = "Plugins\SupportQr\QrDecode.exe"
        },
        @{
            Name = "SupportQr/zxing.dll"
            Src  = "Plugins\SupportQr\zxing.dll"
            Dst  = "Plugins\SupportQr\zxing.dll"
        },
        @{
            Name = "ShmVar/ShmVar.dll"
            Src  = "Plugins\ShmVar\bin\$Arch\ShmVar.dll"
            Dst  = "Plugins\ShmVar\ShmVar.dll"
        }
    )
    foreach ($item in $bundles) {
        $src = Join-Path $ProjectRoot $item.Src
        $dst = Join-Path $ReleaseDir $item.Dst
        if (Test-Path -LiteralPath $src) {
            $parent = Split-Path $dst -Parent
            if (-not (Test-Path $parent)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            Copy-IntoRelease -Source $src -Destination $dst
            Write-Log "  已复制: $($item.Name)" "Gray"
        } elseif ($Strict) {
            throw "发行组件缺失: $($item.Name)"
        } else {
            Write-Log "  [WARN] 未找到: $($item.Name)" "Yellow"
        }
    }

    Copy-YoloKernel -ReleaseDir $ReleaseDir -Arch $Arch
}

# YOLO 推理内核：产物在 Plugins\YOLO\<架构>\，onnxruntime.dll 必须与主库同目录
# （内核用 load-dynamic 加载运行库，见 Plugins\YOLO\dll\README.md）。
# 仅复制内置模型和指定架构的依赖，避免包含本机训练的模型。
function Copy-YoloKernel {
    param([string]$ReleaseDir, [string]$Arch)
    $root = "Plugins\YOLO"
    foreach ($name in @("RMT_YOLO.dll", "DirectML.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll")) {
        $path = "$root\$Arch\$name"
        Copy-IntoRelease -Source (Join-Path $ProjectRoot $path) -Destination (Join-Path $ReleaseDir $path)
    }
    $manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'OptionalModelResources.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $model = $manifest.packages | Where-Object name -eq 'YoloModel_yolo26n_ultralytics.zip'
    if ($model.files.Count -ne 2) { throw "YOLO 内置模型清单异常" }
    foreach ($file in $model.files) {
        $path = "$root\models\$($file.entry)"
        $source = Join-Path $ProjectRoot $path
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $file.sha256) {
            throw "YOLO 内置文件校验失败：$path"
        }
        Copy-IntoRelease -Source $source -Destination (Join-Path $ReleaseDir $path)
    }
}

# 文字识别插件（RapidOcr）：按架构复制 DLL + PP-OCRv6 ch_models（v6 统一多语言模型，无 en_models）
function Copy-TesseractOcr {
    param([string]$ReleaseDir, [string]$Arch)
    $source = Join-Path $ProjectRoot "Plugins\TesseractOcr"
    $dest = Join-Path $ReleaseDir "Plugins\TesseractOcr"
    foreach ($relative in @("$Arch\tesseract50.dll", "$Arch\leptonica-1.82.0.dll", "tessdata\chi_sim.traineddata", "tessdata\eng.traineddata", "LICENSE", "Leptonica-LICENSE.txt", "NOTICE.txt")) {
        $file = Join-Path $source $relative
        if (-not (Test-Path -LiteralPath $file)) { throw "Tesseract OCR 文件缺失: $file" }
        $target = Join-Path $dest $relative
        New-Item -ItemType Directory -Path (Split-Path $target -Parent) -Force | Out-Null
        Copy-Item -LiteralPath $file -Destination $target -Force
    }
    Write-Log "  已复制: TesseractOcr/$Arch + tessdata" "Gray"
}

function Copy-RapidOcr {
    param([string]$ReleaseDir, [string]$Arch) # Arch: "x64" / "x86"

    $bitArch = if ($Arch -eq "x64") { "64bit" } else { "32bit" }
    # 两个引擎共享 PP-OCRv6 模型；Lite 内核必须与主内核一并交付和补全。
    $liteSrc = Join-Path $ProjectRoot "Plugins\RapidOcrLite\$bitArch\rapidocrlite.dll"
    if (!(Test-Path -LiteralPath $liteSrc -PathType Leaf)) { throw "RapidOCRLite 文件缺失: $liteSrc" }
    $liteDst = Join-Path $ReleaseDir "Plugins\RapidOcrLite\$bitArch\rapidocrlite.dll"
    New-Item -ItemType Directory -Force -Path (Split-Path $liteDst -Parent) | Out-Null
    Copy-Item -LiteralPath $liteSrc -Destination $liteDst -Force
    $srcDll = Join-Path $ProjectRoot "Plugins\RapidOcr\$bitArch\RapidOcrOnnx.dll"
    $dstDll = Join-Path $ReleaseDir "Plugins\RapidOcr\$bitArch\RapidOcrOnnx.dll"

    if (Test-Path $srcDll) {
        New-Item -ItemType Directory -Path (Split-Path $dstDll -Parent) -Force | Out-Null
        Copy-Item $srcDll -Destination $dstDll -Force
        Write-Log "  已复制: RapidOcr/$bitArch/RapidOcrOnnx.dll" "Gray"
    } else {
        Write-Log "  [WARN] 未找到: RapidOcr/$bitArch/RapidOcrOnnx.dll" "Yellow"
    }

    # PP-OCRv6 ch_models。覆盖同步，并删掉源目录里已经没有的旧模型，避免加载时先扫到 v4
    $modelSrc = Join-Path $ProjectRoot "Plugins\RapidOcr\ch_models"
    $modelDst = Join-Path $ReleaseDir "Plugins\RapidOcr\ch_models"
    if (Test-Path $modelSrc) {
        New-Item -ItemType Directory -Path $modelDst -Force | Out-Null
        $keep = @{}
        Get-ChildItem $modelSrc -File | ForEach-Object {
            Copy-Item $_.FullName -Destination (Join-Path $modelDst $_.Name) -Force
            $keep[$_.Name] = $true
            Write-Log "  已复制: RapidOcr/ch_models/$($_.Name)" "Gray"
        }
        Get-ChildItem $modelDst -File -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $keep.ContainsKey($_.Name)) {
                Remove-Item $_.FullName -Force
                Write-Log "  已移除过期模型: RapidOcr/ch_models/$($_.Name)" "Yellow"
            }
        }
    } else {
        Write-Log "  [WARN] RapidOcr 模型目录不存在: $modelSrc" "Yellow"
    }

    $enDst = Join-Path $ReleaseDir "Plugins\RapidOcr\en_models"
    if (Test-Path $enDst) {
        Remove-Item $enDst -Recurse -Force
        Write-Log "  已移除过期目录: RapidOcr/en_models" "Yellow"
    }
}

function Compress-ReleaseZip {
    param([string]$SourceDir, [string]$ZipPath)

    $petImages = Get-RmtPetImages
    $zipName = Split-Path $ZipPath -Leaf
    Write-Log "  压缩 $zipName ..." "Gray"
    if (Test-Path $ZipPath) {
        Remove-Item $ZipPath -Force
    }
    # 只写入文件条目，兼容 1.3F3 等旧更新器对目录末尾分隔符的校验。
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $sourceRoot = (Get-Item -LiteralPath $SourceDir).FullName.TrimEnd('\') + '\'
    $archive = [IO.Compression.ZipFile]::Open($ZipPath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in Get-ChildItem -LiteralPath $SourceDir -Recurse -File) {
            $relative = $file.FullName.Substring($sourceRoot.Length).Replace('\', '/')
            if ($relative -match '^(Docs|Thread/UpgradeDocs)/MyKnowledge/' -or $relative -match '^(Cache/AI|Images/(ScreenShot|FreePaste))/') { continue }
            if ($relative -match '^Images/Soft/Pet/' -or
                ($relative -match '^Pet/' -and $relative -cnotin $petImages)) { continue }
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $file.FullName, $relative, [IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
            # F4 更新器不接收 Docs / Themes；经其支持的 Thread 路径携带，F5 首启归位。
            $transport = if ($relative.StartsWith('Docs/', [StringComparison]::OrdinalIgnoreCase)) {
                'Thread/UpgradeDocs/' + $relative.Substring(5)
            } elseif ($relative.StartsWith('Themes/builtin/', [StringComparison]::OrdinalIgnoreCase)) {
                'Thread/UpgradeThemes/' + $relative.Substring(15)
            } else { $null }
            if ($transport) {
                [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                    $archive, $file.FullName, $transport, [IO.Compression.CompressionLevel]::Optimal
                ) | Out-Null
            }
        }
    } finally {
        $archive.Dispose()
    }
    $size = [math]::Round((Get-Item $ZipPath).Length / 1MB, 2)
    Write-Log "  [OK] $zipName ($size MB)" "Green"
}

# ZIP 条目名对应客户端的下载清单，允许与本地路径不同。
function New-RMTAssetZip {
    param([string]$ZipPath, [object[]]$Files)

    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::Open($ZipPath, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $Files) {
            $source = if ([IO.Path]::IsPathRooted($file.Src)) { $file.Src } else { Join-Path $ProjectRoot $file.Src }
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $source, $file.Dest, [IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
        }
    } finally {
        $archive.Dispose()
    }
    Write-Log "  已生成: $(Split-Path $ZipPath -Leaf) ($($Files.Count) 个文件)" "Gray"
}

function Get-RmtDocumentAssets {
    param([string]$PackageDir)

    # 与完整包使用相同的成品和相对路径。只按发行清单收录内置知识库。
    $manifest = Join-Path $PackageDir 'Docs\Knowledge\files.txt'
    $names = @('Docs/index.html', 'Docs/Knowledge/files.txt')
    foreach ($name in Get-Content -LiteralPath $manifest -Encoding UTF8 -ErrorAction Stop) {
        if ($name -notmatch '^(?:[^/\\:]+/)*[^/\\:]+\.md$' -or $name -match '(^|/)\.{1,2}/') {
            throw "知识库清单中的路径无效：$name"
        }
        $names += "Docs/Knowledge/$name"
    }
    foreach ($name in 'RMTMcps.Core.dll','Newtonsoft.Json.dll','Tomlyn.dll','THIRD-PARTY-NOTICES.txt','README.md','Linux-Mono.md') {
        $names += "Plugins/RMTMcps/$name"
    }
    foreach ($name in $names) {
        $path = Join-Path $PackageDir $name
        if (!(Test-Path -LiteralPath $path -PathType Leaf) -or !(Get-Item -LiteralPath $path).Length) {
            throw "发行资源缺失或为空：$name"
        }
        @{ Dest = $name; Src = $path }
    }
}

# 生成按架构发布的资源，供文件校验和插件按需下载。
function New-RMTAssets {
    param([string]$Arch, [string]$ReleaseDir, [string]$PackageDir)

    $bitArch = if ($Arch -eq "x64") { "64bit" } else { "32bit" }
    $kwsDir = "Plugins\Voice\models\kws"
    $assetsDir = Join-Path $ReleaseDir "RMTAssets_$Arch"
    New-Item -ItemType Directory -Path $assetsDir -Force | Out-Null
    Write-Log "生成 $assetsDir ..." "Gray"

    # Windows tar 在部分系统代码页下无法按名称提取带重音的条目。
    $langArchiveNames = @{ "Español.txt" = "Spanish.txt"; "Français.txt" = "French.txt"; "繁體中文.txt" = "TraditionalChinese.txt"; "Türkçe.txt" = "Turkish.txt" }
    $bundles = [ordered]@{
        "Lang.zip" = @(

            # 动态打包 Lang\ 下所有语言包
            @(Get-ChildItem -Path (Join-Path $ProjectRoot "Lang") -Filter "*.txt" -ErrorAction SilentlyContinue |
                Where-Object { $_.BaseName -ne "简中" -and $_.BaseName -ne "中文" } |
                ForEach-Object {
                    $entry = if ($langArchiveNames.ContainsKey($_.Name)) { $langArchiveNames[$_.Name] } else { $_.Name }
                    @{ Dest = $entry; Src = "Lang\$($_.Name)" }
                })
            @(Get-ChildItem -Path (Join-Path $ProjectRoot "Lang\Flags") -Filter "*.png" -File |
                ForEach-Object { @{ Dest = "Flags/$($_.Name)"; Src = "Lang\Flags\$($_.Name)" } })
        )
        "RMT.zip" = @(
            @{ Dest = "RMT_Browser.dll"; Src = "Release$Arch\Plugins\Browser\RMT_Browser.dll" },
            @{ Dest = "Browser-LICENSE.txt"; Src = "Plugins\Browser\LICENSE.txt" },
            @{ Dest = "RMT.dll"; Src = "Plugins\RMT\RMT.dll" },
            @{ Dest = "RMT.ExcelHelper.exe"; Src = "Plugins\RMT\RMT.ExcelHelper.exe" },
            @{ Dest = "ShmVar.dll"; Src = "Plugins\ShmVar\bin\$Arch\ShmVar.dll" },
            @{ Dest = "Work.exe"; Src = "Release$Arch\Thread\Work.exe" },
            # 使用整包中的成品，确保文件校验下载到的更新程序与发行版一致。
            @{ Dest = "Update.exe"; Src = (Join-Path $PackageDir "Thread\Update.exe") }
            @(Get-RmtDocumentAssets -PackageDir $PackageDir)
        )
        "Audio.zip" = @(
            @{ Dest = "Start.wav"; Src = "Audio\Start.wav" },
            @{ Dest = "End.wav"; Src = "Audio\End.wav" },
            @{ Dest = "Stop.wav"; Src = "Audio\Stop.wav" }
        )
        "ViGEm.zip" = @(
            @{ Dest = "ViGEmWrapper.dll"; Src = "Plugins\ViGEm\ViGEmWrapper.dll" },
            @{ Dest = "ViGEmBus.exe"; Src = "Plugins\ViGEm\installer\ViGEmBus.exe" }
        )
        "Xaml.zip" = @(
            @{ Dest = "ahk-xaml.dll"; Src = (Join-Path $PackageDir "Plugins\AHK-XAML\lib\dep\ahk-xaml.dll") },
            @{ Dest = "WpfAnimatedGif.dll"; Src = "Plugins\AHK-XAML\lib\dep\WpfAnimatedGif\WpfAnimatedGif.dll" }
        )
        "OpenCV.zip" = @(
            @{ Dest = "RMT_OpenCV.dll"; Src = "Plugins\OpenCV\$Arch\RMT_OpenCV.dll" },
            @{ Dest = "opencv_world481.dll"; Src = "Plugins\OpenCV\$Arch\opencv_world481.dll" },
            @{ Dest = "feat_s8.onnx"; Src = "Plugins\OpenCV\models\feat_s8.onnx" },
            @{ Dest = "ScreenCapture.exe"; Src = "Plugins\ScreenCapture\ScreenCapture.exe" }
        )
        # 只带系统拿不到的私有组件。VC++ 运行库由客户端检测后装进系统，不重复随包，
        # 否则这份清单会引用不存在的源文件，New-RMTAssetZip 会直接抛异常中断打包。
        "Voice.zip" = @(
            @{ Dest = "silero_vad.onnx"; Src = "Plugins\Voice\models\vad\silero_vad.onnx" },
            @{ Dest = "THIRD_PARTY_NOTICES.txt"; Src = "Plugins\Voice\THIRD_PARTY_NOTICES.txt" },
            @{ Dest = "VoiceDll.dll"; Src = "Plugins\Voice\$Arch\VoiceDll.dll" },
            @{ Dest = "sherpa-onnx-c-api.dll"; Src = "Plugins\Voice\$Arch\sherpa-onnx-c-api.dll" },
            @{ Dest = "onnxruntime.dll"; Src = "Plugins\Voice\$Arch\onnxruntime.dll" },
            @{ Dest = "onnxruntime_providers_shared.dll"; Src = "Plugins\Voice\$Arch\onnxruntime_providers_shared.dll" },
            @{ Dest = "decoder-epoch-13-avg-2-chunk-16-left-64.onnx"; Src = "$kwsDir\decoder-epoch-13-avg-2-chunk-16-left-64.onnx" },
            @{ Dest = "encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx"; Src = "$kwsDir\encoder-epoch-13-avg-2-chunk-16-left-64.int8.onnx" },
            @{ Dest = "joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx"; Src = "$kwsDir\joiner-epoch-13-avg-2-chunk-16-left-64.int8.onnx" },
            @{ Dest = "tokens.txt"; Src = "$kwsDir\tokens.txt" }
        )
        "RapidOcr.zip" = @(
            @{ Dest = "rapidocrlite.dll"; Src = "Plugins\RapidOcrLite\$bitArch\rapidocrlite.dll" },
            @{ Dest = "RapidOcrOnnx.dll"; Src = "Plugins\RapidOcr\$bitArch\RapidOcrOnnx.dll" },
            @{ Dest = "ch_PP-OCRv6_det.onnx"; Src = "Plugins\RapidOcr\ch_models\ch_PP-OCRv6_det.onnx" },
            @{ Dest = "ch_PP-OCRv6_rec.onnx"; Src = "Plugins\RapidOcr\ch_models\ch_PP-OCRv6_rec.onnx" },
            @{ Dest = "ppocrv6_tiny_dict.txt"; Src = "Plugins\RapidOcr\ch_models\ppocrv6_tiny_dict.txt" }
        )
        "TesseractOcr.zip" = @(
            @{ Dest = "tesseract50.dll"; Src = "Plugins\TesseractOcr\$Arch\tesseract50.dll" },
            @{ Dest = "leptonica-1.82.0.dll"; Src = "Plugins\TesseractOcr\$Arch\leptonica-1.82.0.dll" },
            @{ Dest = "chi_sim.traineddata"; Src = "Plugins\TesseractOcr\tessdata\chi_sim.traineddata" },
            @{ Dest = "eng.traineddata"; Src = "Plugins\TesseractOcr\tessdata\eng.traineddata" },
            @{ Dest = "LICENSE"; Src = "Plugins\TesseractOcr\LICENSE" },
            @{ Dest = "Leptonica-LICENSE.txt"; Src = "Plugins\TesseractOcr\Leptonica-LICENSE.txt" },
            @{ Dest = "NOTICE.txt"; Src = "Plugins\TesseractOcr\NOTICE.txt" }
        )
        "AhiDriver.zip" = @(
            @{ Dest = "AutoHotInterception.dll"; Src = "Plugins\AhiDriver\AutoHotInterception.dll" },
            @{ Dest = "interception_$Arch.dll"; Src = "Plugins\AhiDriver\$Arch\interception.dll" },
            @{ Dest = "install.ps1"; Src = "Plugins\AhiDriver\installer\install.ps1" },
            @{ Dest = "InstallUninstall.bat"; Src = "Plugins\AhiDriver\installer\安装卸载.bat" },
            @{ Dest = "install-interception.exe"; Src = "Plugins\AhiDriver\installer\install-interception.exe" },
            @{ Dest = "InstallReadme.txt"; Src = "Plugins\AhiDriver\installer\使用说明.txt" }
        )
    }

    # 图标文件名以文件校验清单为唯一来源，避免新版图标漏进修复资源包。
    $selfCheck = [IO.File]::ReadAllText((Join-Path $ProjectRoot 'Main\SelfCheck.ahk'), [Text.Encoding]::UTF8)
    $iconBlock = [regex]::Match($selfCheck, '(?s)icoFileList\s*:=\s*\[(?<items>.*?)\]')
    if (!$iconBlock.Success) { throw '无法读取文件校验图标清单。' }
    $icoList = @([regex]::Matches($iconBlock.Groups['items'].Value, '"([^"\r\n]+)"') | ForEach-Object { $_.Groups[1].Value })
    if (!$icoList.Count -or @($icoList | Select-Object -Unique).Count -ne $icoList.Count) {
        throw '文件校验图标清单为空或含重复项。'
    }

    $bundles["ico.zip"] = @($icoList | ForEach-Object {
        @{ Dest = $_; Src = "Images\Soft\$_" }
    })

    # 桌宠扩展包在两个架构中共用。先核对宿主播放清单和下载摘要，再生成 ZIP。
    & python -B -X utf8 (Join-Path $PSScriptRoot 'SyncPetActions.py') --check --output $assetsDir
    if ($LASTEXITCODE -ne 0) { throw "桌宠扩展包校验失败：$Arch" }

    # 为「文件校验」生成 YOLO 修复包。
    $yoloDir = Join-Path $ProjectRoot "Plugins\YOLO\$Arch"
    $yoloFiles = @("RMT_YOLO.dll", "DirectML.dll", "onnxruntime.dll", "onnxruntime_providers_shared.dll")
    $yoloMissing = @($yoloFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $yoloDir $_)) })
    if ($yoloMissing.Count -eq 0) {
        & python (Join-Path $PSScriptRoot 'PrepareYoloResources.py') --arch $Arch --components $yoloDir --output (Join-Path $assetsDir 'Yolo.zip')
        if ($LASTEXITCODE -ne 0) { throw "YOLO 模型与组件合包失败：$Arch" }
    } else {
        Write-Log "  [WARN] 跳过 Yolo.zip：$yoloDir 缺少 $($yoloMissing -join ', ')" "Yellow"
    }

    # 翻译内核（x64 专用）：TranslateDll.dll + llama/ggml 共享库 + CPU 变体后端 +
    # ggml-vulkan 预编译件，条目为扁平文件名，与 SelfCheck.ahk 的 optionalFiles 一致。
    # 清单升级 llama.cpp 若增删变体要同步 SelfCheck；模型 GGUF 不进包，按需下载。
    if ($Arch -eq "x64") {
        $transDir = "Plugins\Translate\x64"
        $transFiles = @("TranslateDll.dll", "llama.dll", "ggml.dll", "ggml-base.dll", "ggml-vulkan.dll") +
            @("x64", "sse42", "sandybridge", "haswell", "skylakex", "cannonlake", "cascadelake", "icelake", "alderlake" |
                ForEach-Object { "ggml-cpu-$_.dll" })
        $transMissing = @($transFiles | Where-Object { -not (Test-Path -LiteralPath (Join-Path $ProjectRoot "$transDir\$_")) })
        if ($transMissing.Count -eq 0) {
            $bundles["Translate.zip"] = @($transFiles | ForEach-Object {
                @{ Dest = $_; Src = "$transDir\$_" }
            })
        } else {
            Write-Log "  [WARN] 跳过 Translate.zip：$transDir 缺少 $($transMissing -join ', ')" "Yellow"
        }
    }

    foreach ($bundle in $bundles.GetEnumerator()) {
        New-RMTAssetZip -ZipPath (Join-Path $assetsDir $bundle.Key) -Files $bundle.Value
    }
    if ($Strict) {
        $layout = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'ResourceLayout.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $expected = @($layout.required_by_arch.$Arch)
        $actual = @(Get-ChildItem -LiteralPath $assetsDir -Filter '*.zip' -File | Select-Object -ExpandProperty Name)
        if (!$expected.Count -or @(Compare-Object $expected $actual).Count) {
            throw "发行资源不完整或含过时包（$Arch），请核对 ResourceLayout.json 与 $assetsDir"
        }
    }
    Write-Log "  [OK] RMTAssets_$Arch 生成完成" "Green"
}

# ============================================================
# 主流程
# ============================================================

function Main {
    Write-Section "RMT 打包工具"
    Write-Log "PowerShell $($PSVersionTable.PSVersion)" "Gray"
    Write-Log "工作目录: $ProjectRoot" "Gray"

    if (-not $ProjectRoot) {
        throw "无法确定脚本目录（PSScriptRoot 为空），请直接运行 Scripts\PackRMT.ps1"
    }

    $persisted = Get-PersistedPolicy
    if ($persisted -eq "Restricted" -or $persisted -eq "AllSigned") {
        Write-Log "提示: 系统执行策略为 $persisted，右键 [使用 PowerShell 运行] 本 ps1 会被拒绝并闪退" "Yellow"
        Write-Log "      请用 powershell -ExecutionPolicy Bypass -File .\Scripts\PackRMT.ps1 启动，或执行: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" "Yellow"
    }

    # 步骤 1: 检查文件
    Write-Step 1 "检查源文件与多语言完整性"
    $script:WorkAhk = Join-Path $ProjectRoot "Thread\Work.ahk"
    $script:UpdateAhk = Join-Path $ProjectRoot "Thread\Update.ahk"
    $WorkDir = Join-Path $ProjectRoot "Thread"
    if (-not (Test-Path $script:WorkAhk)) {
        throw "找不到源文件: $($script:WorkAhk)"
    }
    Write-Log "[OK] Work.ahk 存在" "Green"

    # RMT.ahk 通过 FileInstall 嵌入当前源码中的视频清单，两种架构使用同一份。
    & python -B -X utf8 (Join-Path $PSScriptRoot 'CheckVideoCatalog.py')
    if ($LASTEXITCODE -ne 0) { throw '若梦课堂视频清单校验失败。' }

    if (-not $SkipLangCheck) {
        $checkScript = Join-Path $PSScriptRoot "CheckTranslations.ps1"
        if (Test-Path $checkScript) {
            Write-Log "正在校验多语言翻译完整性（检查漏翻与多翻）..." "Gray"
            & $checkScript -Strict
            if ($LASTEXITCODE -ne 0) {
                throw "多语言翻译检查未通过，打包已被即时中断！请先运行 .\Scripts\CheckTranslations.ps1 修复漏翻和多翻。"
            }
            Write-Log "[OK] 多语言翻译完整性校验通过" "Green"
        }
    } else {
        Write-Log "  已跳过多语言翻译完整性检查（-SkipLangCheck）" "Yellow"
    }

    # 步骤 2: 查找编译工具
    Write-Step 2 "查找编译工具"
    $script:Ahk2exe = Find-Exe "Ahk2Exe" $Ahk2ExePaths
    if (-not $script:Ahk2exe) {
        throw "未找到 Ahk2Exe.exe，请确认已安装 AutoHotkey 编译器: $($Ahk2ExePaths -join ' | ')"
    }

    $script:Base64Exe = Find-Exe "64Base (AutoHotkey64.exe)" $Base64Paths
    if (-not $script:Base64Exe) {
        throw "未找到 AutoHotkey64.exe: $($Base64Paths -join ' | ')"
    }

    $script:Base32Exe = Find-Exe "32Base (AutoHotkey32.exe)" $Base32Paths

    # 步骤 3: 先关闭主进程与 Worker，释放 Work.exe 后才能清理和编译
    Write-Step 3 "关闭正在运行的 RMT 和 Work.exe"
    if ($SkipProcessCheck) {
        Write-Log "  已跳过（-SkipProcessCheck）" "Gray"
    } else {
        Stop-RunningRMT
    }

    # 步骤 4: 清理旧文件
    Write-Step 4 "清理旧文件"
    Remove-OldFiles -Dir $WorkDir -Filter "Work.exe"

    # 步骤 5: 编译开发环境的 Worker 和更新程序
    Write-Step 5 "编译 Work.exe 和 Update.exe"
    $IconPath = Join-Path $ProjectRoot "Images\Soft\rabbit.ico"
    if (-not (Compile-Updater -BaseExe $script:Base64Exe -OutputExe "$WorkDir\Update.exe" -IconPath $IconPath)) {
        throw "编译 Update.exe 失败，详见上方 Ahk2Exe 输出"
    }
    if (-not (Compile -AhkFile $script:WorkAhk -BaseExe $script:Base64Exe -OutputExe "$WorkDir\Work.exe" -IconPath $IconPath -Name "Work.exe")) {
        throw "编译 Work.exe 失败，详见上方 Ahk2Exe 输出"
    }

    # 步骤 6: 打包帮助文档
    Write-Step 6 "打包帮助文档"
    if (-not (Pack-HelpDoc)) {
        if ($Strict) { throw "帮助文档打包失败（-Strict 模式下视为错误）" }
        Write-Log "警告: 帮助文档打包失败" "Yellow"
    }
    Write-Log "运行环境work编译完成" "Green"

    # 步骤 7: 生成发行版
    Write-Step 7 "生成发行版"

    # 命令行给了 -Release 就不再询问；没给则保持原来的交互式选择
    if ($Release) {
        $choice = switch ($Release) { "x64" { 2 } "both" { 3 } default { 1 } }
        Write-Log "发行版类型: $Release（命令行指定）" "Cyan"
    } else {
        $choice = Ask-Choice "请选择发行版类型:" @("不生成", "测试版 (仅 X64)", "正式版 (X64 + X86)")
    }

    if ($choice -eq 2) {
        if (-not (New-Release -Type "x64")) {
            if ($Strict) { throw "发行版创建失败（x64）" }
            Write-Log "发行版创建失败" "Red"
        }
    }
    elseif ($choice -eq 3) {
        if ($script:Base32Exe) {
            if (-not (New-Release -Type "both")) {
                if ($Strict) { throw "发行版创建失败（x64 + x86）" }
                Write-Log "发行版创建失败" "Red"
            }
        }
        else {
            # 要求 32/64 都打包时，缺 32 位编译器算错误（CI 用），不能悄悄降级成只出 x64
            if ($Strict) { throw "未找到 32 位编译器（AutoHotkey32.exe），无法生成 X86 发行版" }
            Write-Log "未找到 32 位编译器，生成 X64 测试版" "Yellow"
            if (-not (New-Release -Type "x64")) {
                if ($Strict) { throw "发行版创建失败（x64）" }
                Write-Log "发行版创建失败" "Red"
            }
        }
    }
    else {
        Write-Log "跳过发行版生成" "Gray"
    }

    Write-Section "打包完成"
}

# ============================================================
# 入口：任何异常都打印完整信息，且必须等待手动按键才退出
# ============================================================

$script:ExitCode = 0
$script:Transcript = $null

try {
    if ($ProjectRoot) {
        $logDir = Join-Path $ProjectRoot "Cache\Build"
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $script:Transcript = Join-Path $logDir "PackRMT_$(Get-Date -Format 'yyyyMMdd_HHmmss_fff')_$PID.log"
        Start-Transcript -Path $script:Transcript -Force | Out-Null
    }
}
catch { $script:Transcript = $null }

try {
    if ($StopRunningOnly) { Stop-RunningRMT } else { Main }
}
catch {
    Show-ErrorDetail $_
    $script:ExitCode = 1
}
finally {
    # 写在 Stop-Transcript 之前，保证 CI 日志里能直接搜到结论行
    if ($script:ExitCode -eq 0) {
        Write-Host "`n[RESULT] BUILD OK" -ForegroundColor Green
    } else {
        Write-Host "`n[RESULT] BUILD FAILED (exit $script:ExitCode)" -ForegroundColor Red
    }
    if ($script:Transcript) {
        try { Stop-Transcript | Out-Null } catch { }
        Write-Host "`n日志: $($script:Transcript)" -ForegroundColor DarkGray
    }
    if (-not $NoPause) {
        if ($script:ExitCode -eq 0) {
            Wait-KeyPress "==== 全部完成，按任意键关闭窗口 ===="
        }
        else {
            Wait-KeyPress "==== 执行失败（退出码 $($script:ExitCode)），请查看上方错误信息，按任意键关闭窗口 ===="
        }
    }
}

exit $script:ExitCode
