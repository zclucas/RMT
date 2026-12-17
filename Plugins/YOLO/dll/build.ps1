<#
构建 RMT_YOLO.dll。

用法：
    .\build.ps1            构建 x64
    .\build.ps1 x86        构建 x86（需要先 rustup target add i686-pc-windows-msvc）

产物落在 ..\x64\ 或 ..\x86\（即 Plugins\YOLO\x64\，与 OpenCV 插件同一约定），
运行库来自 Microsoft.ML.OnnxRuntime.DirectML 与 Microsoft.AI.DirectML，保留上游签名。
#>
param([ValidateSet("x64", "x86")][string]$Arch = "x64")

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    Write-Host "未找到 cargo。" -ForegroundColor Red
    Write-Host "请先安装 Rust 工具链（要求 1.92+）：https://rustup.rs" -ForegroundColor Yellow
    Exit 1
}

$isX86 = $Arch -ieq "x86"
$target = if ($isX86) { "i686-pc-windows-msvc" } else { "x86_64-pc-windows-msvc" }
$outDir = Join-Path (Split-Path $PSScriptRoot -Parent) $(if ($isX86) { "x86" } else { "x64" })

$installed = & rustup target list --installed 2>$null
if ($installed -notcontains $target) {
    Write-Host "缺少目标平台 $target，请先执行：" -ForegroundColor Yellow
    Write-Host "    rustup target add $target" -ForegroundColor Yellow
    Exit 1
}

Write-Host "构建 $target ..." -ForegroundColor Cyan
# 在构建缓存内适配锁定版本，不修改 Cargo 注册表。DirectML 不支持内存模式，
# x86 的 ORT 1.22 也不接受 ORT_ENABLE_LAYOUT，两个架构统一使用 Extended。
$metadata = & cargo metadata --locked --format-version 1 --filter-platform $target | ConvertFrom-Json -AsHashtable
if ($LASTEXITCODE -ne 0) { throw "cargo metadata failed" }
$pkg = $metadata.packages | Where-Object { $_.name -eq "ultralytics-inference" -and $_.version -eq "0.0.60" }
$source = Split-Path $pkg.manifest_path -Parent
$patched = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot "..\..\..\Cache\Build\YoloRuntime\ultralytics-$Arch"))
New-Item -ItemType Directory -Force -Path $patched | Out-Null
Copy-Item "$source\*" $patched -Recurse -Force
$model = Join-Path $patched "src\model.rs"
$text = [IO.File]::ReadAllText($model)
if (!$text.Contains('.with_memory_pattern(true)') -or !$text.Contains('GraphOptimizationLevel::Level3')) {
    throw "Unexpected ultralytics-inference session options"
}
$text = $text.Replace('.with_memory_pattern(true)', '.with_memory_pattern(provider_name != "DirectMLExecutionProvider")')
$text = $text.Replace('GraphOptimizationLevel::Level3', 'GraphOptimizationLevel::Level2')
[IO.File]::WriteAllText($model, $text, [Text.UTF8Encoding]::new($false))
$override = "paths = ['" + $patched.Replace('\', '/') + "']"
& cargo --config $override build --locked --release --target $target
if ($LASTEXITCODE -ne 0) {
    Write-Host "构建失败。" -ForegroundColor Red
    Exit $LASTEXITCODE
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$targetDir = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { "target" }
$cache = Join-Path $PSScriptRoot "..\..\..\Cache\Build\YoloRuntime"
function Install-YoloRuntime($Package, $Version, $Hash, $Entries) {
    $name = "$Package.$Version.nupkg"
    $file = Join-Path $cache $name
    New-Item -ItemType Directory -Force -Path $cache | Out-Null
    if (!(Test-Path -LiteralPath $file) -or (Get-FileHash $file).Hash -ne $Hash) {
        Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$Package/$Version/$name" -OutFile $file
        if ((Get-FileHash $file).Hash -ne $Hash) { throw "SHA256 mismatch: $name" }
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($file)
    try {
        foreach ($entry in $Entries) {
            $source = $zip.GetEntry($entry)
            $dest = Join-Path $outDir $source.Name
            $temp = Join-Path $cache "$Arch-$($source.Name)"
            [IO.Compression.ZipFileExtensions]::ExtractToFile($source, $temp, $true)
            if (!(Test-Path $dest) -or (Get-FileHash $dest).Hash -ne (Get-FileHash $temp).Hash) {
                Copy-Item $temp $dest -Force
            }
        }
    } finally { $zip.Dispose() }
}

$version = if ($isX86) { "1.22.1" } else { "1.24.4" }
$sha = if ($isX86) { "210823F9932F81F222E2D05D04531D948A4D75DBF527DFB94195AD61371AB728" }
       else { "57E9F11B73437BEF7A309496135D4C1F96B1A8E9DDBA60013FA27BFC1D788681" }
Install-YoloRuntime "microsoft.ml.onnxruntime.directml" $version $sha @(
    "runtimes/win-$Arch/native/onnxruntime.dll", "runtimes/win-$Arch/native/onnxruntime_providers_shared.dll"
)
Install-YoloRuntime "microsoft.ai.directml" "1.15.4" "4E7CB7DDCE8CF837A7A75DC029209B520CA0101470FCDF275C1F49736A3615B9" @("bin/$Arch-win/DirectML.dll")
Copy-Item (Join-Path $targetDir "$target\release\RMT_YOLO.dll") $outDir -Force

Write-Host "完成：$outDir" -ForegroundColor Green
Get-ChildItem $outDir | Select-Object Name, @{N = "MB"; E = { [math]::Round($_.Length / 1MB, 2) } }
