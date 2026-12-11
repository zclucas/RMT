param(
    [Parameter(Mandatory)][string]$Directory,
    [string]$ExpectedSha = $env:GITHUB_SHA,
    [string]$ExpectedTag = $env:GITHUB_REF_NAME,
    [switch]$ExportEnvironment,
    [ValidateSet('x64','x86')][string]$Architecture = '',
    [switch]$MetadataOnly
)

$ErrorActionPreference = 'Stop'
$info = Get-Content -LiteralPath (Join-Path $Directory 'release-info.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if (!$ExpectedSha -or !$ExpectedTag -or $info.sha -cne $ExpectedSha -or $info.tag -cne $ExpectedTag) {
    throw 'Release artifact does not match the triggering commit and tag.'
}
if ($info.version -cnotmatch '^\d+\.\d+(?:\.\d+)*(?:F\d+)?$' -or $info.tag -cne "v$($info.version)") {
    throw 'Invalid version in release metadata.'
}
$channel = if ($info.version -cmatch 'F\d+$') { 'test' } else { 'stable' }
if ($info.channel -cne $channel -or $info.asset_tag -cne $info.version) {
    throw 'Release channel or resource tag does not match the version.'
}
if ($info.signing -cnotin @('unsigned', 'test-signing', 'release-signing')) {
    throw 'Unknown release signing policy.'
}
if ($env:GITHUB_EVENT_NAME -eq 'push' -and $info.signing -ceq 'unsigned') {
    throw 'Tag releases require successful SignPath signing.'
}
$expectedNames = @('x64','x86' | ForEach-Object { "RMTv$($info.version)_$_.zip" })
$packages = @($info.packages)
if ($packages.Count -ne 2 -or @(Compare-Object $expectedNames @($packages.name)).Count) {
    throw 'Release metadata must describe exactly the x64 and x86 packages.'
}
$selected = @($packages | Where-Object { !$Architecture -or $_.name -ceq "RMTv$($info.version)_$Architecture.zip" })
if ($Architecture) { $expectedNames = @($selected.name) }
if (!$MetadataOnly) {
    $actualNames = @(Get-ChildItem -LiteralPath $Directory -Filter 'RMTv*.zip' -File | Select-Object -ExpandProperty Name)
    if (@(Compare-Object $expectedNames $actualNames).Count) {
        throw 'Unexpected or missing release ZIP files.'
    }
    foreach ($package in $selected) {
        $file = Get-Item -LiteralPath (Join-Path $Directory $package.name)
        if ($file.Length -ne $package.bytes -or
            (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -cne $package.sha256) {
            throw "Release ZIP size or SHA-256 mismatch: $($package.name)"
        }
    }
}
if (!(Test-Path -LiteralPath (Join-Path $Directory 'release-notes.md') -PathType Leaf)) {
    throw 'Release notes are missing from the build artifact.'
}
if ($ExportEnvironment) {
    if (!$env:GITHUB_ENV) { throw 'GITHUB_ENV is required to export release metadata.' }
    @("RMT_TAG_VERSION=$($info.version)", "RMT_TAG_CHANNEL=$($info.channel)", "RMT_TAG_ASSET=$($info.asset_tag)") |
        Add-Content -LiteralPath $env:GITHUB_ENV -Encoding utf8
}
$checked = if ($MetadataOnly) { 'metadata' } elseif ($Architecture) { "$Architecture package hash" } else { 'both package hashes' }
Write-Host "Verified release $($info.tag), commit $($info.sha), $checked; signing=$($info.signing)."
