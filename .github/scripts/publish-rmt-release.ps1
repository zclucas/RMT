param(
    [Parameter(Mandatory)][ValidateSet('Create','Upload','Publish')][string]$Phase,
    [Parameter(Mandatory)][string]$Directory,
    [ValidateSet('x64','x86')][string]$Architecture = ''
)
$ErrorActionPreference = 'Stop'
& (Join-Path $PSScriptRoot 'check-release-package.ps1') -Directory $Directory -MetadataOnly
$info = Get-Content -LiteralPath (Join-Path $Directory 'release-info.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($info.sha -cne $env:GITHUB_SHA -or $info.tag -cne $env:GITHUB_REF_NAME) {
    throw 'Release metadata does not match the triggering tag and commit.'
}
$endpoint = "repos/$env:GITHUB_REPOSITORY/releases/tags/$($info.tag)"
function Assert-ReleaseTag {
    $sha = & gh api "repos/$env:GITHUB_REPOSITORY/commits/$($info.tag)" --jq '.sha'
    if ($LASTEXITCODE -ne 0 -or "$sha".Trim() -cne $env:GITHUB_SHA) {
        throw 'Release tag was deleted or moved; refusing to publish stale artifacts.'
    }
}
function Get-Release([switch]$AllowMissing) {
    $raw = & gh api $endpoint
    $code = $LASTEXITCODE
    $result = ($raw -join "`n") | ConvertFrom-Json
    if ($code -ne 0) {
        if ($AllowMissing -and $result.status -eq '404') { return $null }
        throw 'Cannot inspect the target GitHub Release.'
    }
    return $result
}
Assert-ReleaseTag
if ($Phase -eq 'Create') {
    $release = Get-Release -AllowMissing
    if (!$release) {
        $flags = @('--draft')
        if ($info.channel -eq 'test') { $flags += '--prerelease' }
        & gh release create $info.tag --repo $env:GITHUB_REPOSITORY --verify-tag --target $env:GITHUB_SHA `
            --title "RMT$($info.tag)" --notes-file (Join-Path $Directory 'release-notes.md') @flags
        if ($LASTEXITCODE -ne 0) { throw 'Failed to create the draft Release.' }
    }
    Write-Host 'Draft Release is ready for architecture-specific uploads.'
    exit 0
}
$release = Get-Release
if ($Phase -eq 'Upload') {
    if (!$Architecture) { throw 'Upload requires an architecture.' }
    & (Join-Path $PSScriptRoot 'check-release-package.ps1') -Directory $Directory -Architecture $Architecture
    $package = @($info.packages | Where-Object name -CEQ "RMTv$($info.version)_$Architecture.zip")[0]
    $existing = @($release.assets | Where-Object name -CEQ $package.name)
    if ($info.channel -eq 'stable' -and $existing.Count) {
        if ($existing.Count -ne 1 -or $existing[0].size -ne $package.bytes -or $existing[0].digest -cne ('sha256:' + $package.sha256)) {
            throw "Stable release is append-only; cannot replace $($package.name)."
        }
        Write-Host "Verified existing stable attachment: $($package.name)"
        exit 0
    }
    $flags = if ($info.channel -eq 'test') { @('--clobber') } else { @() }
    Assert-ReleaseTag
    & gh release upload $info.tag (Join-Path $Directory $package.name) --repo $env:GITHUB_REPOSITORY @flags
    if ($LASTEXITCODE -ne 0) { throw "Failed to upload $($package.name)." }
    exit 0
}
foreach ($package in $info.packages) {
    $asset = @($release.assets | Where-Object name -CEQ $package.name)
    if ($asset.Count -ne 1 -or $asset[0].size -ne $package.bytes -or $asset[0].digest -cne ('sha256:' + $package.sha256)) {
        throw "Cannot publish an incomplete Release: $($package.name)."
    }
}
Assert-ReleaseTag
$flags = @('--draft=false', ('--prerelease=' + $(if ($info.channel -eq 'test') { 'true' } else { 'false' })))
if ($release.draft -and $info.channel -eq 'stable') { $flags += '--latest' }
& gh release edit $info.tag --repo $env:GITHUB_REPOSITORY --title "RMT$($info.tag)" `
    --notes-file (Join-Path $Directory 'release-notes.md') @flags
if ($LASTEXITCODE -ne 0) { throw 'Failed to publish the complete Release.' }
