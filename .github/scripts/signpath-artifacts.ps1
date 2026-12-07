param(
    [ValidateSet('Check', 'CheckFiles', 'Prepare', 'Verify', 'Export')][string]$Mode = 'Prepare',
    [string]$Directory = '',
    [string]$Manifest = '',
    [ValidateSet('all','x64','x86')][string]$Architecture = 'all',
    [string]$ExportDirectory = ''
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
if (!$Directory) { $Directory = Join-Path $project ('Test/output/signpath/' + $(if ($Mode -eq 'Prepare') { 'unsigned' } else { 'signed' })) }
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
    if ($PackagePath -eq 'Plugins/ShmVar/ShmVar.dll') { return "Plugins/ShmVar/bin/$Arch/ShmVar.dll" }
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

if ($Mode -eq 'Verify') {
    Assert-FileSet
    $records = foreach ($relative in $paths) {
        $file = Join-Path $Directory $relative
        $signature = Get-AuthenticodeSignature -LiteralPath $file
        # Self-signed test roots may be untrusted. Missing signatures and hash mismatches fail.
        if ($null -eq $signature.SignerCertificate -or
            $signature.Status -notin @('Valid', 'NotTrusted', 'UnknownError')) {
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

# Use the same engine compiler as release packaging, without executing PackRMT's entry point.
$parseErrors = $null
$parseTokens = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $project 'Scripts/PackRMT.ps1'), [ref]$parseTokens, [ref]$parseErrors)
if ($parseErrors.Count) { throw 'Cannot parse release packaging script.' }
$builder = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Build-XamlReleaseEngine' }, $false)
if (!$builder) { throw 'Release packaging engine compiler not found.' }
Invoke-Expression $builder.Extent.Text

foreach ($relative in $paths) {
    $parts = $relative -split '/', 3
    $arch = $parts[1]
    $packagePath = $parts[2]
    $target = Join-Path $Directory $relative
    New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null

    if ($packagePath -in 'RMT.exe', 'Thread/Work.exe', 'Thread/Update.exe') {
        $source = Join-Path $project ([IO.Path]::ChangeExtension($packagePath, '.ahk'))
        $icon = Join-Path $project 'Images/Soft/rabit.ico'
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
        Build-XamlReleaseEngine -SourceDir (Join-Path $project 'Plugins/AHK-XAML/lib/dep') -Destination $target -Arch $arch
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
