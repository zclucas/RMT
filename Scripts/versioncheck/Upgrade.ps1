#Requires -Version 7.2
param(
    [Parameter(Mandatory)][string]$PlanPath,
    [Parameter(Mandatory)][ValidateSet('x64','x86')][string]$Arch
)
$ErrorActionPreference = 'Stop'
$packages = Get-Content -LiteralPath $PlanPath -Raw -Encoding utf8 | ConvertFrom-Json
$run = Split-Path -Parent (Resolve-Path -LiteralPath $PlanPath).Path
$root = Join-Path $run "install-$Arch"
if (Test-Path -LiteralPath $root) { throw "拒绝复用已有目录 $root" }
[IO.Compression.ZipFile]::ExtractToDirectory($packages[0].path, $root)
$exe = Join-Path $root 'RMT.exe'
$helper = Join-Path $run "helper-$Arch.exe"
$probes = @('Setting','Docs/MyKnowledge','Images/FreePaste','Images/ScreenShot','YoloTraining','Themes/user')
foreach ($folder in $probes) {
    [void][IO.Directory]::CreateDirectory("$root/$folder")
    [IO.File]::WriteAllText("$root/$folder/probe.txt", 'keep')
}

function Get-InstallFingerprint {
    Get-ChildItem -LiteralPath $root -File -Recurse -Force | Sort-Object FullName | ForEach-Object {
        $_.FullName + (Get-FileHash -LiteralPath $_.FullName).Hash
    }
}

function Confirm-InstalledFiles($Path) {
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($file in 'RMT.exe','Thread/Work.exe','Thread/Update.exe','Plugins/RMTMcps/RMTMcps.Core.dll') {
            $entry = $zip.GetEntry($file)
            if (!$entry -and $file.EndsWith('.dll')) { continue } # 旧包使用独立宿主
            $stream = $entry.Open()
            try {
                if ((Get-FileHash -InputStream $stream).Hash -ne (Get-FileHash -LiteralPath "$root/$file").Hash) {
                    throw "替换后文件不一致 $file"
                }
            } finally { $stream.Dispose() }
        }
    } finally { $zip.Dispose() }
    foreach ($folder in $probes) {
        if ([IO.File]::ReadAllText("$root/$folder/probe.txt") -cne 'keep') { throw "用户文件变化 $folder" }
    }
}

for ($i = 1; $i -lt $packages.Count; $i++) {
    $source = $packages[$i-1]
    $target = $packages[$i]
    Write-Output "$Arch $($source.version) -> $($target.version)"
    Copy-Item -LiteralPath "$root/Thread/Update.exe" -Destination $helper -Force
    $job = @{root=$root; original=$exe; arch=$Arch; name=[IO.Path]::GetFileName($target.path); texts=@{}}
    # 在独立作用域内载入每个旧版，避免沿用上一段的同名函数。
    & {
        . $source.script
        if ($i -eq $packages.Count - 1) {
            $before = Get-InstallFingerprint
            $lock = [IO.File]::Open($exe, 'Open', 'Read', 'Read')
            $locked = $false
            try { Install-RmtPackage $job $target.path $helper }
            catch {
                $locked = ($_.Exception.GetBaseException().HResult -band 0xffff) -in 32,33
                if (!$locked) { throw }
            } finally { $lock.Dispose() }
            if (!$locked -or (Compare-Object $before (Get-InstallFingerprint))) { throw '占用回滚校验失败' }
            Write-Output '锁定失败后文件清单与 SHA-256 一致'
        }
        Install-RmtPackage $job $target.path $helper
        Confirm-InstalledFiles $target.path
    }
    Write-Output '关键文件和用户数据校验通过'
}
