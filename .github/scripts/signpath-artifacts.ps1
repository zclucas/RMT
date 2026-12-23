param(
    [ValidateSet('Check', 'CheckFiles', 'Prepare', 'Verify', 'Export', 'StageRelease', 'ApplyRelease')][string]$Mode = 'Prepare',
    [string]$Directory = '',
    [string]$Manifest = '',
    [ValidateSet('all','x64','x86')][string]$Architecture = 'all',
    [string]$ExportDirectory = '',
    [ValidateSet('test-signing', 'release-signing')][string]$SigningPolicy = 'test-signing',
    [string]$ReleaseDirectory = '',
    [string]$ReleaseVersion = ''
)

$ErrorActionPreference = 'Stop'
$project = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
if (!$Manifest) { $Manifest = Join-Path $project '.github/signpath-artifact.xml' }
if ($Mode -eq 'Export') {
    if ($Architecture -ne 'all') { throw 'Desktop export requires both x64 and x86.' }
    $exportName = 'RMT-signpath-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff')
    if (!$ExportDirectory) { $ExportDirectory = Join-Path ([Environment]::GetFolderPath('Desktop')) $exportName }
    $ExportDirectory = [IO.Path]::GetFullPath($ExportDirectory)
    if (Test-Path -LiteralPath $ExportDirectory) { throw "Export directory already exists: $ExportDirectory" }
    if (!$Directory) { $Directory = Join-Path $project "Test/output/signpath/$exportName" }
}
if (!$Directory) { $Directory = Join-Path $project ('Test/output/signpath/' + $(if ($Mode -in 'Prepare', 'StageRelease') { 'unsigned' } else { 'signed' })) }
$Directory = [IO.Path]::GetFullPath($Directory)
if ($Mode -eq 'Export') {
    $stagePrefix = $Directory.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $exportPrefix = $ExportDirectory.TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if ($stagePrefix.StartsWith($exportPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        $exportPrefix.StartsWith($stagePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Staging and export directories must not overlap.'
    }
}
[xml]$configuration = Get-Content -LiteralPath $Manifest -Raw -Encoding UTF8
$paths = [Collections.Generic.List[string]]::new()

function Read-ArtifactPaths($Node, [string]$Prefix = '') {
    switch ($Node.LocalName) {
        'directory' { $Prefix += [string]$Node.GetAttribute('path') + '/' }
        'pe-file' {
            $paths.Add($Prefix + $Node.GetAttribute('path'))
            return
        }
        'pe-file-set' {
            foreach ($child in $Node.ChildNodes) {
                if ($child.LocalName -eq 'include') { $paths.Add($Prefix + $child.GetAttribute('path')) }
            }
            return
        }
    }
    foreach ($child in $Node.ChildNodes) { Read-ArtifactPaths $child $Prefix }
}
Read-ArtifactPaths $configuration.DocumentElement
if (!$paths.Count -or @($paths | Select-Object -Unique).Count -ne $paths.Count) {
    throw 'Artifact manifest is empty or contains duplicate file paths.'
}
foreach ($relative in $paths) {
    if ($relative -notmatch '^RMT/(x64|x86)/[A-Za-z0-9_./-]+\.(exe|dll)$' -or
        ($relative -split '/') -contains '..') {
        throw "Unsupported artifact path: $relative. Use explicit EXE/DLL paths under RMT/x64 or RMT/x86."
    }
}
if ($Architecture -ne 'all') {
    $selectedPaths = @($paths | Where-Object { $_.StartsWith("RMT/$Architecture/") })
    if (!$selectedPaths.Count) { throw "No manifest files for architecture $Architecture." }
    $paths.Clear()
    $paths.AddRange([string[]]$selectedPaths)
}

function Get-ArtifactSource([string]$Arch, [string]$PackagePath) {
    if ($PackagePath -in 'RMT.exe', 'Thread/Work.exe', 'Thread/Update.exe') {
        return [IO.Path]::ChangeExtension($PackagePath, '.ahk')
    }
    if ($PackagePath -eq 'Plugins/Browser/RMT_Browser.dll' -and $Arch -eq 'x86') {
        return 'Plugins/Browser/x86/RMT_Browser.dll'
    }
    if ($PackagePath -match '^Plugins/LiveSubtitle/bin/([^/]+)$' -and $Arch -eq 'x86') {
        return "Plugins/LiveSubtitle/bin/x86/" + $Matches[1]
    }
    if ($PackagePath -match '^Plugins/(TimingScheduler|KeyboardCore)/(x64|x86)/\1\.dll$' -and $Matches[2] -cne $Arch) {
        throw "Plugin architecture mismatch: $PackagePath ($Arch)"
    }
    if ($PackagePath -eq 'Plugins/ShmVar/ShmVar.dll') { return "Plugins/ShmVar/bin/$Arch/ShmVar.dll" }
    # YOLO 仅签自建内核，ORT 与 DirectML 保留微软签名。
    if ($PackagePath -match '^Plugins/YOLO/(x64|x86)/(RMT_YOLO\.dll)$') {
        if ($Matches[1] -cne $Arch) { throw "YOLO source architecture mismatch: $PackagePath ($Arch)" }
        return "Plugins/YOLO/$Arch/" + $Matches[2]
    }
    return $PackagePath
}

if ($Mode -eq 'Check') {
    foreach ($relative in $paths) {
        $parts = $relative -split '/', 3
        if ($parts[2] -eq 'Plugins/AHK-XAML/lib/dep/ahk-xaml.dll') {
            $source = Join-Path $project 'Plugins/AHK-XAML/lib/dep/src'
            if (!@(Get-ChildItem -LiteralPath $source -Filter '*.cs' -File).Count) { throw 'XAML engine sources are missing.' }
        } else {
            $source = Join-Path $project (Get-ArtifactSource $parts[1] $parts[2])
            if (!(Test-Path -LiteralPath $source -PathType Leaf)) { throw "Manifest source missing: $relative" }
        }
    }
    Write-Host "Checked $($paths.Count) manifest paths and their source files."
    exit 0
}

function Assert-FileSet {
    $actual = @(Get-ChildItem -LiteralPath $Directory -Recurse -File | ForEach-Object {
        [IO.Path]::GetRelativePath($Directory, $_.FullName).Replace('\', '/')
    })
    $differences = @(Compare-Object @($paths.ToArray()) $actual)
    if ($differences.Count) { throw ('Artifact paths differ from XML manifest: ' + ($differences | Out-String)) }
}
if ($Mode -eq 'CheckFiles') {
    Assert-FileSet
    Write-Host "Checked exactly $($paths.Count) staged manifest files."
    exit 0
}

# 标签发布使用已构建 ZIP 中的同一批二进制，避免签名后重新编译。
if ($Mode -in 'StageRelease', 'ApplyRelease') {
    if (!$ReleaseDirectory -or $ReleaseVersion -notmatch '^\d+\.\d+(?:\.\d+)*(?:F\d+)?$') {
        throw 'ReleaseDirectory and a valid ReleaseVersion are required.'
    }
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    if ($Mode -eq 'StageRelease') {
        if ((Test-Path -LiteralPath $Directory) -and @(Get-ChildItem -LiteralPath $Directory -Force).Count) {
            throw 'Signing staging directory must be empty.'
        }
        foreach ($arch in 'x64', 'x86') {
            $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $ReleaseDirectory "RMTv${ReleaseVersion}_$arch.zip"))
            try {
                foreach ($relative in $paths | Where-Object { $_.StartsWith("RMT/$arch/") }) {
                    $entryPath = ($relative -split '/', 3)[2]
                    $entries = @($zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ceq $entryPath })
                    if ($entries.Count -ne 1 -or !$entries[0].Length) { throw "Missing or duplicate release entry: $relative" }
                    $target = Join-Path $Directory $relative
                    $null = New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent)
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], $target)
                    if ((Get-AuthenticodeSignature -LiteralPath $target).SignerCertificate) {
                        throw "Already signed upstream file must not be re-signed: $relative"
                    }
                }
            } finally { $zip.Dispose() }
        }
        Assert-FileSet
        Write-Host "Staged $($paths.Count) release binaries for signing."
        exit 0
    }
    # 调用 Verify 必须在写回之前成功；此处再次核对文件集合。
    Assert-FileSet
    $unsignedDirectory = Join-Path (Split-Path $Directory -Parent) 'unsigned'
    $replacements = @{ x64 = @{}; x86 = @{} }
    $signedByOriginalHash = @{}
    foreach ($relative in $paths) {
        $original = Join-Path $unsignedDirectory $relative
        $signed = Join-Path $Directory $relative
        $hash = (Get-FileHash -LiteralPath $original -Algorithm SHA256).Hash
        $arch = ($relative -split '/', 3)[1]
        $signature = Get-AuthenticodeSignature -LiteralPath $signed
        $allowedStatuses = if ($SigningPolicy -eq 'release-signing') { @('Valid') } else { @('Valid', 'NotTrusted', 'UnknownError') }
        if (!$signature.SignerCertificate -or $signature.Status -notin $allowedStatuses) {
            throw "Refusing to apply an invalid signature: $relative"
        }
        # 同一份原始二进制可被 SignPath 生成不同的时间戳签名；跨架构复用已验证的首份签名。
        # 仅按完整原文件 SHA256 合并，架构不同或内容不同的文件仍使用各自签名。
        if (!$signedByOriginalHash.ContainsKey($hash)) { $signedByOriginalHash[$hash] = $signed }
        $replacements[$arch][$hash] = $signedByOriginalHash[$hash]
    }
    # 资源 ZIP 可能使用扁平名或重命名，通过原文件摘要替换，保持资源与整包一致。
    foreach ($file in Get-ChildItem -LiteralPath $ReleaseDirectory -Filter '*.zip' -Recurse -File) {
        $arch = if ($file.Name -match "^RMTv$([regex]::Escape($ReleaseVersion))_(x64|x86)\.zip$") {
            $Matches[1]
        } elseif ($file.Directory.Name -match '^RMTAssets_(x64|x86)$') {
            $Matches[1]
        } else { continue }
        $fullPackage = $file.Name -ceq "RMTv${ReleaseVersion}_$arch.zip"
        $zip = [IO.Compression.ZipFile]::Open($file.FullName, [IO.Compression.ZipArchiveMode]::Update)
        try {
            foreach ($entry in @($zip.Entries)) {
                if (!$entry.Length -or [IO.Path]::GetExtension($entry.FullName) -notin '.exe', '.dll') { continue }
                $stream = $entry.Open()
                $sha = [Security.Cryptography.SHA256]::Create()
                try { $hash = [Convert]::ToHexString($sha.ComputeHash($stream)) }
                finally { $sha.Dispose(); $stream.Dispose() }
                $replacement = $null
                if ($fullPackage) {
                    $relative = "RMT/$arch/" + $entry.FullName.Replace('\', '/')
                    if ($paths.Contains($relative)) { $replacement = $replacements[$arch][$hash] }
                } elseif ($replacements[$arch].ContainsKey($hash)) {
                    $replacement = $replacements[$arch][$hash]
                }
                if ($replacement) {
                    $name = $entry.FullName
                    $entry.Delete()
                    $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $replacement, $name)
                }
            }
        } finally { $zip.Dispose() }
    }
    # 跨架构可能复用签名，公开摘要必须取自最终 ZIP，不能直接使用签名前后的中间报告。
    $checksums = [Collections.Generic.List[string]]::new()
    # 每个清单文件必须已经进入两架构整包，不能只签独立附件。
    foreach ($arch in 'x64', 'x86') {
        $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $ReleaseDirectory "RMTv${ReleaseVersion}_$arch.zip"))
        try {
            foreach ($relative in $paths | Where-Object { $_.StartsWith("RMT/$arch/") }) {
                $entryPath = ($relative -split '/', 3)[2]
                $entries = @($zip.Entries | Where-Object { $_.FullName.Replace('\', '/') -ceq $entryPath })
                if ($entries.Count -ne 1) { throw "Signed package entry missing or duplicated: $relative" }
                $stream = $entries[0].Open()
                $sha = [Security.Cryptography.SHA256]::Create()
                try { $actual = [Convert]::ToHexString($sha.ComputeHash($stream)) }
                finally { $sha.Dispose(); $stream.Dispose() }
                $originalHash = (Get-FileHash -LiteralPath (Join-Path $unsignedDirectory $relative) -Algorithm SHA256).Hash
                $expected = $signedByOriginalHash[$originalHash]
                if ($actual -cne (Get-FileHash -LiteralPath $expected -Algorithm SHA256).Hash) {
                    throw "Signed file was not applied to release ZIP: $relative"
                }
                $checksums.Add("$actual  $arch/$entryPath")
            }
        } finally { $zip.Dispose() }
    }
    $policyNote = if ($SigningPolicy -eq 'release-signing') {
        '正式签名，构建时已通过 Windows 信任校验。Release signatures passed Windows trust verification at build time.'
    } else {
        '测试签名，系统可能不信任该证书。Test signatures may be untrusted by Windows.'
    }
    @(
        ''
        '<details>'
        '<summary>签名文件核对 / Signed file checksums (SHA-256)</summary>'
        ''
        "$SigningPolicy — $policyNote"
        ''
        '仅列出整包中纳入签名清单的文件。哈希一致只能确认文件内容相同，遇到告警请暂停运行并联系 IT。'
        'Only files in the signing manifest are listed. Matching hashes confirm identical content only. If flagged, stop and contact IT.'
        ''
        '```text'
        $checksums
        '```'
        ''
        '</details>'
    ) | Set-Content -LiteralPath (Join-Path $ReleaseDirectory 'signed-checksums.md') -Encoding utf8
    Write-Host 'Applied signed binaries to release and resource ZIP files.'
    exit 0
}

if ($Mode -eq 'Verify') {
    Assert-FileSet
    $records = foreach ($relative in $paths) {
        $file = Join-Path $Directory $relative
        $signature = Get-AuthenticodeSignature -LiteralPath $file
        # 正式签名必须通过系统信任校验；测试证书仍允许自签名根。
        $allowedStatuses = if ($SigningPolicy -eq 'release-signing') { @('Valid') } else { @('Valid', 'NotTrusted', 'UnknownError') }
        if ($null -eq $signature.SignerCertificate -or
            $signature.Status -notin $allowedStatuses) {
            throw "Signature verification failed: $relative - $($signature.Status): $($signature.StatusMessage)"
        }
        [pscustomobject]@{
            Path = $relative
            SHA256 = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
            SignatureStatus = [string]$signature.Status
            Signer = $signature.SignerCertificate.Subject
        }
    }
    $report = Join-Path (Split-Path $Directory -Parent) 'signed-files.json'
    $records | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $report -Encoding utf8
    Write-Host "Verified $($paths.Count) signed files. Report: $report"
    if ($env:GITHUB_STEP_SUMMARY) {
        "Verified $($paths.Count) signed EXE/DLL files (x64 + x86)." | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY
    }
    exit 0
}

if ((Test-Path -LiteralPath $Directory) -and @(Get-ChildItem -LiteralPath $Directory -Force).Count) {
    throw "Artifact output directory must be empty: $Directory"
}
New-Item -ItemType Directory -Force -Path $Directory | Out-Null
$compiler = if ($env:A2X) { $env:A2X } else { 'C:\Program Files\AutoHotkey\Compiler\Ahk2Exe.exe' }
$bases = @{
    x64 = $(if ($env:AHK64) { $env:AHK64 } else { 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe' })
    x86 = $(if ($env:AHK32) { $env:AHK32 } else { 'C:\Program Files\AutoHotkey\v2\AutoHotkey32.exe' })
}
foreach ($tool in @($compiler, $bases.x64, $bases.x86)) {
    if (!(Test-Path -LiteralPath $tool -PathType Leaf)) { throw "Missing compiler: $tool" }
}

# Build the same engine as release packaging without running the packaging entry point.
. (Join-Path $project 'Scripts/XamlEngine.ps1')

foreach ($relative in $paths) {
    $parts = $relative -split '/', 3
    $arch = $parts[1]
    $packagePath = $parts[2]
    $target = Join-Path $Directory $relative
    New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null

    if ($packagePath -in 'RMT.exe', 'Thread/Work.exe', 'Thread/Update.exe') {
        $source = Join-Path $project ([IO.Path]::ChangeExtension($packagePath, '.ahk'))
        $icon = Join-Path $project 'Images/Soft/rabbit.ico'
        $command = '"{0}" /in "{1}" /base "{2}" /icon "{3}" /out "{4}" /silent' -f $compiler, $source, $bases[$arch], $icon, $target
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { $compilerOutput = @(& $env:ComSpec /c $command 2>&1); $code = $LASTEXITCODE }
        finally { $ErrorActionPreference = $previous }
        if ($code -ne 0 -or !(Test-Path -LiteralPath $target)) {
            $logDir = Join-Path $project 'Cache/Build'
            New-Item -ItemType Directory -Force -Path $logDir | Out-Null
            $log = Join-Path $logDir ("signpath-$arch-" + [IO.Path]::GetFileNameWithoutExtension($target) + '.log')
            $compilerOutput | Set-Content -LiteralPath $log -Encoding utf8
            throw "Compilation failed: $relative (exit $code). See $log"
        }
    } elseif ($packagePath -eq 'Plugins/AHK-XAML/lib/dep/ahk-xaml.dll') {
        Build-XamlEngine -SourceDir (Join-Path $project 'Plugins/AHK-XAML/lib/dep') -Destination $target -Arch $arch
    } else {
        $sourcePath = Get-ArtifactSource $arch $packagePath
        $source = Join-Path $project $sourcePath
        if (!(Test-Path -LiteralPath $source -PathType Leaf)) { throw "Manifest source missing: $relative <- $sourcePath" }
        # Preserve existing signatures: do not send a signed upstream file for replacement signing.
        $existing = Get-AuthenticodeSignature -LiteralPath $source
        if ($null -ne $existing.SignerCertificate) {
            throw "Already signed file is still listed in the manifest: $relative ($($existing.Status)). Remove it from both manifests."
        }
        Copy-Item -LiteralPath $source -Destination $target
    }
    Write-Host "Prepared: $relative"
}
Assert-FileSet
Write-Host "Prepared exactly $($paths.Count) EXE/DLL files from the artifact manifest."

if ($Mode -eq 'Export') {
    # Keep XML and the readable list outside RMT and its ZIP: the signing file set is exact.
    New-Item -ItemType Directory -Path $ExportDirectory -ErrorAction Stop | Out-Null
    Copy-Item -LiteralPath (Join-Path $Directory 'RMT') -Destination $ExportDirectory -Recurse
    Copy-Item -LiteralPath $Manifest -Destination (Join-Path $ExportDirectory 'signpath-artifact.xml')
    [IO.File]::WriteAllLines((Join-Path $ExportDirectory 'signpath-files.txt'), [string[]]$paths.ToArray(), [Text.UTF8Encoding]::new($false))
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = Join-Path $ExportDirectory 'RMT.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($Directory, $zip)
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entries = @($archive.Entries | Where-Object { $_.Name } | ForEach-Object { $_.FullName.Replace('\', '/') })
        if (@(Compare-Object @($paths.ToArray()) $entries).Count) { throw 'Exported ZIP differs from the artifact manifest.' }
    } finally { $archive.Dispose() }
    Write-Host "Exported $($paths.Count) signing files, ZIP and XML: $ExportDirectory"
}
