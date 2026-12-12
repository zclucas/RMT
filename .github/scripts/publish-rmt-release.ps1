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
        if ($result.status -ne '404') { throw 'Cannot inspect the target GitHub Release.' }
        # GitHub's tag endpoint can return 404 for a draft. The authenticated list includes drafts.
        $pages = & gh api "repos/$env:GITHUB_REPOSITORY/releases?per_page=100" --paginate --slurp
        if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect draft GitHub Releases.' }
        $matches = @((($pages -join "`n") | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object tag_name -CEQ $info.tag)
        if ($matches.Count -gt 1) { throw 'Multiple Releases use the target tag.' }
        if ($matches.Count -eq 1) { return $matches[0] }
        if ($AllowMissing) { return $null }
        throw 'The target GitHub Release does not exist.'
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
    if ($existing.Count -eq 1 -and $existing[0].size -eq $package.bytes -and $existing[0].digest -ceq ('sha256:' + $package.sha256)) {
        Write-Host "Verified existing attachment: $($package.name)"
        exit 0
    }
    if ($info.channel -eq 'stable' -and $existing.Count) {
        throw "Stable release is append-only; cannot replace $($package.name)."
    }
    Assert-ReleaseTag
    foreach ($asset in $existing) {
        & gh api "repos/$env:GITHUB_REPOSITORY/releases/assets/$($asset.id)" --method DELETE
        if ($LASTEXITCODE -ne 0) { throw "Cannot replace $($package.name)." }
    }
    $uploadBase = ([string]$release.upload_url).Split('{')[0]
    if ($uploadBase -cne "https://uploads.github.com/repos/$env:GITHUB_REPOSITORY/releases/$($release.id)/assets") {
        throw 'Unexpected GitHub asset upload URL.'
    }
    $headers = @{ Authorization = "Bearer $env:GH_TOKEN"; Accept = 'application/vnd.github+json' }
    $uploaded = Invoke-RestMethod -Method Post -Uri ($uploadBase + '?name=' + [Uri]::EscapeDataString($package.name)) `
        -Headers $headers -ContentType 'application/zip' -InFile (Join-Path $Directory $package.name) -TimeoutSec 900
    if ($uploaded.name -cne $package.name -or $uploaded.size -ne $package.bytes -or $uploaded.digest -cne ('sha256:' + $package.sha256)) {
        throw "Uploaded attachment verification failed: $($package.name)."
    }
    exit 0
}
foreach ($package in $info.packages) {
    $asset = @($release.assets | Where-Object name -CEQ $package.name)
    if ($asset.Count -ne 1 -or $asset[0].size -ne $package.bytes -or $asset[0].digest -cne ('sha256:' + $package.sha256)) {
        throw "Cannot publish an incomplete Release: $($package.name)."
    }
}
Assert-ReleaseTag
$payload = @{
    draft = $false
    prerelease = ($info.channel -eq 'test')
    name = "RMT$($info.tag)"
    body = Get-Content -LiteralPath (Join-Path $Directory 'release-notes.md') -Raw -Encoding UTF8
    target_commitish = $info.sha
}
if ($release.draft -and $info.channel -eq 'stable') { $payload.make_latest = 'true' }
if ($info.channel -eq 'test') { $payload.make_latest = 'false' }
$headers = @{ Authorization = "Bearer $env:GH_TOKEN"; Accept = 'application/vnd.github+json' }
$published = Invoke-RestMethod -Method Patch -Uri "https://api.github.com/repos/$env:GITHUB_REPOSITORY/releases/$($release.id)" `
    -Headers $headers -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes(($payload | ConvertTo-Json)))
if ($published.draft -or $published.tag_name -cne $info.tag) { throw 'Failed to publish the complete Release.' }
