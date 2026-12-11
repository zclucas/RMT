param([string]$Commit = $env:GITHUB_SHA)
$ErrorActionPreference = 'Stop'
# 标签不保存创建它的分支。以标签提交是否属于 master 历史判断，master 优先。
if ($Commit -notmatch '^[0-9a-fA-F]{40}$') { throw 'Expected an immutable commit SHA.' }
& git fetch --no-tags origin '+refs/heads/master:refs/remotes/origin/master'
if ($LASTEXITCODE -ne 0) { throw 'Cannot fetch master; refusing to guess the signing policy.' }
& git merge-base --is-ancestor $Commit refs/remotes/origin/master
$code = $LASTEXITCODE
if ($code -notin 0, 1) { throw 'Cannot determine whether the tag commit belongs to master.' }
$policy = if ($code -eq 0) { 'release-signing' } else { 'test-signing' }
if ($env:GITHUB_OUTPUT) { "signing-policy=$policy" | Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8 }
if ($env:GITHUB_ENV) { "RMT_SIGNING_POLICY=$policy" | Add-Content -LiteralPath $env:GITHUB_ENV -Encoding utf8 }
Write-Host "Tag commit $Commit uses $policy (master ancestry check)."
exit 0
