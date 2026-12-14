<#
.SYNOPSIS
    单独下载 RMT 桌宠「本地语音合成」所需的 MeloTTS 中英混合模型。

.DESCRIPTION
    模型包约 160MB，超 GitHub 单文件 100MB 限制，不进仓库，按需下载。
    落地到 Plugins\Voice\models\tts\vits-melo-tts-zh_en\，RMT 启动时自动探测；
    目录缺失时桌宠不出声，其余功能不受影响。

    中英混合：一句里中英混排（宏名、术语）也能读顺，不需要分段切语言。

.PARAMETER Force
    目标已存在时也强制重新下载。

.PARAMETER Mirror
    走 ghfile 镜像下载（默认直连 GitHub）。

.EXAMPLE
    .\GetTtsModel.ps1
    .\GetTtsModel.ps1 -Mirror
#>
param(
    [switch]$Force,
    [switch]$Mirror
)

$ErrorActionPreference = 'Stop'

$VoiceDir  = $PSScriptRoot
$DepDir    = Join-Path $VoiceDir 'third_party'
$DlDir     = Join-Path $DepDir 'downloads'
$TargetDir = Join-Path $VoiceDir 'models\tts\vits-melo-tts-zh_en'

$PkgName = 'vits-melo-tts-zh_en'
$Url     = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/$PkgName.tar.bz2"
if ($Mirror) { $Url = "https://ghfile.geekertao.top/$Url" }
$Tar     = Join-Path $DlDir "$PkgName.tar.bz2"
$SrcDir  = Join-Path $DepDir $PkgName

. "$PSScriptRoot/DownloadDependency.ps1"
$ExpectedHash = 'E58351ED7149F290A54534538BADD4077CDBE6FDDC964B24D0BEE870415D1514'

Write-Host '========================================' -ForegroundColor Cyan
Write-Host '  RMT 桌宠语音模型下载（MeloTTS 中英混合）' -ForegroundColor Cyan
Write-Host '========================================' -ForegroundColor Cyan
Write-Host ''

New-Item -ItemType Directory -Force -Path $DlDir, $TargetDir | Out-Null

$required = @('model.onnx', 'tokens.txt', 'lexicon.txt')
$missing = @($required | Where-Object { -not (Test-Path (Join-Path $TargetDir $_) -PathType Leaf) })
if (-not $Force -and !$missing.Count) {
    $bytes = (Get-ChildItem $TargetDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
    Write-Host "[OK] 模型已就位：$TargetDir（$([math]::Round($bytes/1MB,1)) MB，跳过下载）" -ForegroundColor Green
    exit 0
}

if ($Force -or !(Test-Path $Tar) -or (Get-FileHash $Tar -Algorithm SHA256).Hash -ne $ExpectedHash) {
    Write-Host '[下载] MeloTTS 中英混合模型（约 160MB）' -ForegroundColor Yellow
    Receive-VoiceDependency $Url $Tar
    if ((Get-FileHash $Tar -Algorithm SHA256).Hash -ne $ExpectedHash) {
        throw 'MeloTTS 模型包 SHA256 校验失败，已停止安装。'
    }
}
Write-Host "[解压] $PkgName.tar.bz2 ..." -ForegroundColor Yellow
& tar.exe -xjf $Tar -C $DepDir
if ($LASTEXITCODE -ne 0) { throw '解压失败，请检查 tar 和磁盘空间。' }
foreach ($file in $required) {
    if (!(Test-Path (Join-Path $SrcDir $file) -PathType Leaf)) {
        throw "模型包缺少 $file"
    }
}

# 整个目录照搬：包里除了 model.onnx 还有 tokens / lexicon（可能还有 dict），
# 逐个枚举迟早漏，目录里多出来的文件也不该被丢掉。
Write-Host '[部署] 复制模型文件 ...' -ForegroundColor Yellow
& robocopy $SrcDir $TargetDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) {
    Write-Host "[错误] 复制失败（robocopy exit=$LASTEXITCODE）。若文件被占用，请先关闭 RMT。" -ForegroundColor Red
    exit 1
}

$bytes = (Get-ChildItem $TargetDir -Recurse -File | Measure-Object -Property Length -Sum).Sum
Write-Host ''
Write-Host "[OK] 模型已就位: $TargetDir（$([math]::Round($bytes/1MB,1)) MB）" -ForegroundColor Green
Write-Host '     重启 RMT 后桌宠即可说话（设置 → 桌宠 → 语音）。' -ForegroundColor DarkGray
exit 0
