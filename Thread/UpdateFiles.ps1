param([int]$CleanupPid = 0, [switch]$Recover)
$ErrorActionPreference = 'Stop'

function Write-RmtUpdateProgress([string]$Phase, [string]$Percent = '') {
    $progress = "$Percent|$Phase"
    try { [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'progress.txt'), $progress, [Text.Encoding]::UTF8) } catch { }
}

function Receive-RmtPackage($Job, [string]$Path) {
    Write-RmtUpdateProgress '正在下载更新包…'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Receive-RmtPackageFromUrl $Job $Path $Job.url
}

function Receive-RmtPackageFromUrl($Job, [string]$Path, [string]$url) {
    $helper = Join-Path $PSScriptRoot 'RmtParallelDownload.ps1'
    if (!(Test-Path -LiteralPath $helper)) { $helper = Join-Path $PSScriptRoot '../Main/Util/RmtParallelDownload.ps1' }
    . $helper
    Receive-RmtHttpFile $url $Path ([DateTime]::UtcNow.AddMinutes(30)) ([long]$Job.bytes) $null {
        param($done, $total)
        if ($total -gt 0) {
            $percent = [int][Math]::Floor(65 * $done / $total)
            Write-RmtUpdateProgress '正在下载更新包…' $percent
        }
    }
    if ((Get-Item -LiteralPath $Path).Length -le 0) { throw 'Incomplete package.' }
}

function Get-RmtPackageHash([string]$Path) {
    # PowerShell 3 没有 Get-FileHash，使用系统 SHA-256 流式校验完整文件。
    $hash = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($Path)
        try { return [BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-', '') }
        finally { $stream.Dispose() }
    } finally { $hash.Dispose() }
}

function Get-RmtPeMachine([string]$Path) {
    $reader = New-Object IO.BinaryReader([IO.File]::OpenRead($Path))
    try {
        if ($reader.ReadUInt16() -ne 0x5A4D) { throw "Invalid executable: $Path" }
        $reader.BaseStream.Position = 0x3C
        $offset = $reader.ReadInt32()
        if ($offset -lt 64 -or $offset -gt ($reader.BaseStream.Length - 6)) { throw "Invalid executable: $Path" }
        $reader.BaseStream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550) { throw "Invalid executable: $Path" }
        return $reader.ReadUInt16()
    } finally { $reader.Dispose() }
}

function Assert-RmtRelativePath([string]$Relative) {
    foreach ($part in $Relative.Split('\')) {
        if (!$part -or $part -match '(^\.{1,2}$|[ .]$|[<>:"/\\|?*\x00-\x1f]|^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$))') {
            throw "Unsafe package path: $Relative"
        }
    }
}

function Get-RmtInstallPath([string]$Root, [string]$Relative) {
    Assert-RmtRelativePath $Relative
    $target = $Root
    foreach ($part in $Relative.Split('\')) {
        $target = Join-Path $target $part
        $item = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Package path points outside the installation: $target"
        }
    }
    return $target
}

# 与发行包相同，根目录 Pet 只接收内置待机和外设图集。
function Test-RmtPetImage([string]$Relative) {
    return $Relative -match '^Pet\\(?:Idle|Mini\\(?:Idle|Sit|WalkLeft))\\RMT_[a-z0-9_-]+\.webp$' -and
        $Relative -ine 'Pet\Idle\RMT_Dizzy.webp'
}

function Expand-RmtPackage([string]$Zip, [string]$Destination, [string]$Arch, [string]$PackageName, [switch]$FullPackage) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    if ($PackageName -notmatch '^RMTv([0-9.]+(?:F\d+)?)_(x64|x86|x32)\.zip$') { throw 'Invalid package name.' }
    $legacyExe = 'RMTv' + $Matches[1] + '.exe'
    $archive = [IO.Compression.ZipFile]::OpenRead($Zip)
    $files = New-Object 'Collections.Generic.Dictionary[string,string]' -ArgumentList ([StringComparer]::OrdinalIgnoreCase)
    try {
        $wrapper = [IO.Path]::GetFileNameWithoutExtension($PackageName) + '\'
        $index = 0
        $lastPercent = -1
        foreach ($entry in $archive.Entries) {
            $index++
            $relative = $entry.FullName.Replace('/', '\')
            if ($relative.StartsWith($wrapper, [StringComparison]::OrdinalIgnoreCase)) {
                $relative = $relative.Substring($wrapper.Length)
            }
            if ($relative -eq '') { continue }
            # 目录条目的末尾分隔符不是路径段；只移除一个，仍拒绝重复分隔符。
            if ($relative.EndsWith('\')) {
                Assert-RmtRelativePath ($relative.Substring(0, $relative.Length - 1))
                continue
            }
            Assert-RmtRelativePath $relative
            # 完整包、增量更新和旧版中转目录都不能替换个人知识库。
            if ($relative -match '^(Docs|Thread\\UpgradeDocs)\\MyKnowledge(\\|$)') { continue }
            # 完整包和增量更新均不替换用户下载的扩展。
            if ($relative -match '^Images\\Soft\\Pet\\Extensions\\') { continue }
            if ($relative -match '^Pet\\' -and !(Test-RmtPetImage $relative)) { continue }
            if ($relative -ieq $legacyExe) {
                $relative = 'RMT.exe'
            } elseif (!$FullPackage -and $relative -inotin @('RMT.exe', 'index.html', 'LICENSE', 'DISCLAIMER.md', 'README.md', 'README.en.md') -and
                    $relative -notmatch '^(Audio|Docs|Images|Joy|Lang|MinTool|Pet|Plugins|Thread)\\' -and
                    $relative -notmatch '^Themes\\builtin\\') {
                continue
            }
            if (!$FullPackage -and $relative -match '^Images\\(?:ScreenShot|FreePaste)(?:\\|$)') { continue }
            $file = Join-Path $Destination $relative
            if ($files.ContainsKey($relative)) { throw "Duplicate ZIP entry: $relative" }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $file, $false)
            $files.Add($relative, $file)
            $percent = 70 + [int][Math]::Floor(15 * $index / $archive.Entries.Count)
            if ($percent -ne $lastPercent) {
                Write-RmtUpdateProgress '正在解压更新包…' $percent
                $lastPercent = $percent
            }
        }
    } finally { $archive.Dispose() }
    $expected = if ($Arch -eq 'x64') { 0x8664 } else { 0x14C }
    foreach ($exe in @('RMT.exe', 'Thread\Work.exe')) {
        if (!$files.ContainsKey($exe) -or (Get-RmtPeMachine $files[$exe]) -ne $expected) {
            throw "Missing or incompatible package executable: $exe"
        }
    }
    return $files
}

function Write-RmtPendingPlan($Plan, [string]$Stage, [string]$UpdaterExe) {
    [IO.File]::Copy($UpdaterExe, (Join-Path $Stage 'Update.exe'))
    $temp = Join-Path $Stage 'pending.tmp'
    $data = [Text.Encoding]::UTF8.GetBytes(($Plan | ConvertTo-Json -Depth 4 -Compress))
    $stream = New-Object IO.FileStream -ArgumentList @($temp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write,
        [IO.FileShare]::None, 4096, [IO.FileOptions]::WriteThrough)
    try {
        $stream.Write($data, 0, $data.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
    [IO.File]::Move($temp, (Join-Path $Stage 'pending.json'))
}

# 只复制已验证的普通目录，不跟随配置中的链接或联接。
function Copy-RmtSettingsTree([string]$Source, [string]$Destination) {
    [void][IO.Directory]::CreateDirectory($Destination)
    foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Invalid settings path: $item" }
        $dest = Join-Path $Destination $item.Name
        if ($item.PSIsContainer) { Copy-RmtSettingsTree $item.FullName $dest }
        else { [IO.File]::Copy($item.FullName, $dest) }
    }
}

function Invoke-RmtRollback($Job) {
    $root = [IO.Path]::GetFullPath($Job.root)
    if ($Job.previous -notmatch '^\.rmt-update-[a-f0-9]{32}$') { throw 'Invalid rollback directory.' }
    $stage = Get-RmtInstallPath $root $Job.previous
    $record = Get-RmtInstallPath $stage 'previous.json'
    $plan = Get-Content -LiteralPath $record -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($plan.To -ne $Job.version -or $plan.Original -ine $Job.launcher -or
        $plan.Original -notmatch '^RMT(?:v[\d.F]+)?\.exe$' -or $plan.Config -notmatch '^Update-[\d.F-]+$' -or
        $plan.Installed -ne (Get-RmtPackageHash (Get-RmtInstallPath $root 'RMT.exe'))) {
        throw 'Rollback does not match the installed version.'
    }
    $source = Get-RmtInstallPath $root ('SettingOld\' + $plan.Config)
    if (![IO.File]::Exists((Get-RmtInstallPath $source 'MainSettings.toml'))) { throw 'Missing settings backup.' }
    $backup = Get-RmtInstallPath $stage 'backup'
    $hasOriginal = $false
    foreach ($row in $plan.Files) {
        $target = Get-RmtInstallPath $root $row.Relative
        if (($row.Relative -notmatch '^(RMT(?:v[\d.F]+)?\.exe|index\.html|LICENSE|DISCLAIMER\.md|README(?:\.en)?\.md)$|^(Audio|Docs|Images|Joy|Lang|MinTool|Plugins|Thread|Themes\\builtin)\\' -and
                !(Test-RmtPetImage $row.Relative)) -or
            $row.Relative -match '^(Docs\\MyKnowledge|Images\\(?:ScreenShot|FreePaste|Soft\\Pet\\Extensions))\\') { throw 'Invalid rollback target.' }
        if ($row.HadFile) {
            $saved = Get-RmtInstallPath $backup $row.Relative
            if (![IO.File]::Exists($saved) -or (Get-RmtPackageHash $saved) -ne $row.SavedHash) {
                throw "Invalid or missing original: $saved"
            }
            if ($row.Relative -ieq $plan.Original) { $hasOriginal = $true }
        }
    }
    if (!$hasOriginal) { throw 'Missing original program.' }
    # 必须在提交回退意图前准备好完整配置。中断后由同一份 pending.json 继续恢复。
    $copy = Join-Path $stage ('settings-' + [Guid]::NewGuid().ToString('N'))
    try { Copy-RmtSettingsTree $source $copy }
    catch {
        if ([IO.Directory]::Exists($copy)) { [IO.Directory]::Delete($copy, $true) }
        throw
    }
    $plan | Add-Member -NotePropertyName RollbackSettings -NotePropertyValue ([IO.Path]::GetFileName($copy))
    $temp = Join-Path $stage 'rollback.tmp'
    [IO.File]::WriteAllText($temp, ($plan | ConvertTo-Json -Depth 5 -Compress), [Text.Encoding]::UTF8)
    [IO.File]::Move($temp, (Join-Path $stage 'pending.json'))
    try {
        Restore-RmtPackage $root $stage $plan
    } catch {
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'rollback-failed'), $stage)
        throw
    }
    try { [IO.Directory]::Delete($stage, $true) } catch { }
}

# 临时共享冲突只重试当前文件，避免重新执行已经提交的配置切换。
function Replace-RmtInstallFile([string]$Source, [string]$Target, [string]$BackupFile) {
    for ($attempt = 0; ; $attempt++) {
        try {
            [IO.File]::Replace($Source, $Target, $BackupFile)
            return
        } catch {
            $code = $_.Exception.GetBaseException().HResult -band 0xffff
            if ($code -notin 32,33 -or $attempt -ge 5 -or [IO.File]::Exists($BackupFile)) { throw }
            Start-Sleep -Milliseconds (100 * ($attempt + 1))
        }
    }
}

function Restore-RmtPackage([string]$Root, [string]$Stage, $Plan) {
    Write-RmtUpdateProgress '正在恢复原程序…'
    $backup = Join-Path $Stage 'backup'
    $staged = Join-Path $Stage 'files'
    if ($Plan.RollbackSettings) {
        if ($Plan.RollbackSettings -notmatch '^settings-[a-f0-9]{32}$') { throw 'Invalid settings snapshot.' }
        $copy = Get-RmtInstallPath $Stage $Plan.RollbackSettings
        $current = Get-RmtInstallPath $Root 'Setting'
        $old = Get-RmtInstallPath $Root ('SettingOld\Rollback-' + $Plan.RollbackSettings.Substring(9))
        if ([IO.Directory]::Exists($copy)) {
            if ([IO.Directory]::Exists($current)) {
                [IO.Directory]::Move($current, $old)
                [IO.Directory]::SetCreationTimeUtc($old, [DateTime]::UtcNow)
            }
            [IO.Directory]::Move($copy, $current)
        }
        if (![IO.Directory]::Exists($current)) { throw 'Missing restored settings.' }
    }
    $failed = New-Object 'Collections.Generic.List[string]'
    for ($i = $Plan.Files.Count - 1; $i -ge 0; $i--) {
        $row = $Plan.Files[$i]
        # 旧入口排在第一项，逆序恢复时必须等其他文件全部就绪才能还原它。
        if ($failed.Count -and $i -eq 0 -and $row.Relative -ieq $Plan.Original -and $Plan.Original -ine 'RMT.exe') {
            break
        }
        try {
            $target = Get-RmtInstallPath $Root $row.Relative
            $saved = Get-RmtInstallPath $backup $row.Relative
            if ([IO.File]::Exists($saved)) {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
                if ([IO.File]::Exists($target)) {
                    $discard = Join-Path $Stage ('discard-' + [Guid]::NewGuid().ToString('N'))
                    Replace-RmtInstallFile $saved $target $discard
                } else {
                    [IO.File]::Move($saved, $target)
                }
            } elseif (!$row.HadFile -and ![IO.File]::Exists((Get-RmtInstallPath $staged $row.Relative))) {
                # 已消耗的暂存文件才由这次更新创建。
                [IO.File]::Delete($target)
            }
        } catch { $failed.Add("$($row.Relative) ($($_.Exception.GetBaseException().Message))") }
    }
    if ($failed.Count) { throw "Restore failed: $($failed -join ', ')`nBackup: $backup" }
    [IO.File]::Delete((Join-Path $Stage 'pending.json'))
}

function Install-RmtPackage($Job, [string]$Zip, [string]$UpdaterExe) {
    $root = [IO.Path]::GetFullPath($Job.root)
    $rootItem = Get-Item -LiteralPath $root -Force
    if (!$rootItem.PSIsContainer -or ($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Invalid installation directory: $root"
    }
    $originalName = [IO.Path]::GetFileName($Job.original)
    if ($originalName -notmatch '^RMT(?:v[\d.F]+)?\.exe$' -or
        [IO.Path]::GetFullPath($Job.original) -ine (Join-Path $root $originalName) -or
        !(Test-Path -LiteralPath $Job.original -PathType Leaf)) { throw 'RMT executable is missing.' }

    $stage = Join-Path $root ('.rmt-update-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    $staged = Join-Path $stage 'files'
    $backup = Join-Path $stage 'backup'
    $record = $null
    $pendingFile = Join-Path $stage 'pending.json'
    try {
        Write-RmtUpdateProgress '正在解压更新包…' 70
        $files = Expand-RmtPackage $Zip $staged $Job.arch $Job.name
        # 主程序已在二次确认后备份整个 Setting 并告知路径，此处不重复备份。
        $pending = @($files.Keys | Where-Object { $_ -ine 'RMT.exe' } | Sort-Object) + @('RMT.exe')
        # DLL 包升级时将旧宿主纳入替换事务，失败可随其它文件一起恢复。
        if ($files.ContainsKey('Plugins\RMTMcps\RMTMcps.Core.dll')) {
            foreach ($legacy in @('Plugins\RMTMcps\RMTMcps.exe', 'Plugins\RMTMcps\mcp.example.json')) {
                if (!$files.ContainsKey($legacy) -and [IO.File]::Exists((Get-RmtInstallPath $root $legacy))) {
                    $pending += $legacy
                }
            }
        }
        $legacyEntry = $originalName -ine 'RMT.exe'
        if ($legacyEntry) {
            # 旧版主程序不会检查 pending.json。以原子替换暂时接管旧快捷方式，
            # 直到更新提交或回滚完成。原文件仍由同一份清单、同一套备份管理。
            $bridge = Join-Path $staged $originalName
            [IO.File]::Copy($UpdaterExe, $bridge)
            $files.Add($originalName, $bridge)
            $pending = @($originalName) + $pending
        }
        $plan = @{ Original = $originalName; Texts = $Job.texts; Files = @(foreach ($relative in $pending) {
            $target = Get-RmtInstallPath $root $relative
            @{ Relative = $relative; HadFile = [IO.File]::Exists($target) }
        }) }
        # 先落盘替换清单和恢复程序，再写入安装目录。
        Write-RmtPendingPlan $plan $stage $UpdaterExe

        $done = 0
        $lastPercent = -1
        foreach ($row in $plan.Files) {
            $relative = $row.Relative
            $target = Get-RmtInstallPath $root $relative
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
            $saved = Join-Path $backup $relative
            if ($row.HadFile) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($saved)) }
            if (!$files.ContainsKey($relative)) {
                [IO.File]::Move($target, $saved)
            } elseif ($row.HadFile) {
                Replace-RmtInstallFile $files[$relative] $target $saved
            } else {
                [IO.File]::Move($files[$relative], $target)
            }
            $done++
            $percent = 85 + [int][Math]::Floor(15 * $done / $pending.Count)
            if ($percent -ne $lastPercent) {
                Write-RmtUpdateProgress '正在替换程序文件…' $percent
                $lastPercent = $percent
            }
        }
        if ($Job.config -match '^Update-[\d.F-]+$' -and $Job.target -and $Job.version) {
            # pending 仍由中断恢复流程持有。完成标记发布之后才允许清理上一份程序快照。
            foreach ($row in $plan.Files) {
                if ($row.HadFile) { $row.SavedHash = Get-RmtPackageHash (Join-Path $backup $row.Relative) }
            }
            $plan.From = $Job.version
            $plan.To = $Job.target
            $plan.Config = $Job.config
            $plan.Installed = Get-RmtPackageHash (Join-Path $root 'RMT.exe')
            $plan.UpdatedAt = [DateTime]::Now.ToString('yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
            $record = Join-Path $stage 'previous.json'
            [IO.File]::WriteAllText($record, ($plan | ConvertTo-Json -Depth 5 -Compress), [Text.Encoding]::UTF8)
        }
        [IO.File]::Delete($pendingFile)
        if ($record) {
            try {
                foreach ($old in Get-ChildItem -LiteralPath $root -Directory -Force -Filter '.rmt-update-*') {
                    if ($old.FullName -eq $stage -or $old.Name -notmatch '^\.rmt-update-[a-f0-9]{32}$' -or
                        ($old.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                        [IO.File]::Exists((Join-Path $old.FullName 'pending.json')) -or
                        ![IO.File]::Exists((Join-Path $old.FullName 'previous.json'))) { continue }
                    [IO.Directory]::Delete($old.FullName, $true)
                }
            } catch { }
        }
        if ($legacyEntry) {
            # 提交之后才移除临时入口。若清理时仍被占用，它会转到已安装的新主程序。
            try { [IO.File]::Delete($Job.original) } catch { }
        }
    } catch {
        $problem = $_
        if ([IO.File]::Exists($pendingFile)) {
            if ($record) { try { [IO.File]::Delete($record) } catch { } }
            try { Restore-RmtPackage $root $stage $plan } catch {
                [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'rollback-failed'), $stage)
                throw "$problem`n$($_.Exception.Message)"
            }
        }
        throw $problem
    } finally {
        if (![IO.File]::Exists($pendingFile) -and ![IO.File]::Exists((Join-Path $stage 'previous.json'))) {
            try { [IO.Directory]::Delete($stage, $true) } catch { }
        }
    }
}

function Save-RmtPackage([string]$Zip, [string]$Path, [bool]$Overwrite) {
    $part = $Path + '.rmt-part-' + [Guid]::NewGuid().ToString('N')
    try {
        [IO.File]::Copy($Zip, $part)
        if ($Overwrite -and [IO.File]::Exists($Path)) {
            [IO.File]::Replace($part, $Path, $part + '.backup')
        } else {
            [IO.File]::Move($part, $Path)
        }
    } finally {
        if ([IO.File]::Exists($part)) { [IO.File]::Delete($part) }
        if ([IO.File]::Exists($part + '.backup')) { [IO.File]::Delete($part + '.backup') }
    }
}


# 下载整包：先在独立目录完成解压和配置复制，最后原子改名为并列的版本目录。
function Install-RmtPortablePackage($Job, [string]$Zip) {
    if ($Job.name -notmatch '^RMTv([0-9.]+(?:F\d+)?)_(x64|x86|x32)\.zip$') { throw 'Invalid package name.' }
    $version = $Matches[1]
    $root = [IO.Path]::GetFullPath($Job.root).TrimEnd('\')
    $parent = [IO.Path]::GetDirectoryName($root)
    $destination = Get-RmtInstallPath $parent ('RMTv' + $version)
    if (Test-Path -LiteralPath $destination) { throw "Version directory already exists: $destination" }
    $stage = Get-RmtInstallPath $parent ('.rmt-download-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        $null = Expand-RmtPackage $Zip $stage $Job.arch $Job.name -FullPackage
        Write-RmtUpdateProgress '正在复制配置文件' 90
        $source = Join-Path $PSScriptRoot 'Setting'
        if ([IO.Path]::GetFullPath($Job.settings) -ine $source) { throw 'Invalid configuration snapshot.' }
        if (Test-Path -LiteralPath $source) {
            # 禁止配置中的目录联接/符号链接，避免复制到快照外。
            foreach ($item in @(Get-Item -LiteralPath $source -Force) + @(Get-ChildItem -LiteralPath $source -Recurse -Force)) {
                if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Configuration contains a link.' }
            }
            $settings = Join-Path $stage 'Setting'
            # 新目录独占本次解压结果；删除包内默认设置，再复制完整用户快照。
            if (Test-Path -LiteralPath $settings) { [IO.Directory]::Delete($settings, $true) }
            Copy-Item -LiteralPath $source -Destination $settings -Recurse
        }
        [IO.Directory]::Move($stage, $destination)
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'installed-path.txt'), $destination, [Text.Encoding]::UTF8)
        return $destination
    } finally {
        # stage 来自固定父目录下本次生成的 GUID，且没有用户已有文件。
        if ([IO.Directory]::Exists($stage)) { [IO.Directory]::Delete($stage, $true) }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    # 仅更新子进程使用当前引擎自带模块，避免继承 PowerShell 7 的同名模块。
    $env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
    $stageDir = Get-Item -LiteralPath $PSScriptRoot -Force
    if ($CleanupPid -gt 0) {
        $parentDir = $stageDir.Parent.FullName
        if ($stageDir.Name -match '^\.rmt-update-[a-f0-9]{32}$') {
            $managed = [IO.File]::Exists((Join-Path $PSScriptRoot 'success')) -and
                ![IO.File]::Exists((Join-Path $PSScriptRoot 'pending.json'))
        } else {
            $job = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'job.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            $cache = Join-Path ([IO.Path]::GetFullPath($job.root)) 'Cache'
            $managed = $parentDir -ieq $cache -and $stageDir.Name -match '^RMT-Update-\d+-\d+-\d+$'
        }
        if ($managed -and !($stageDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $process = Get-Process -Id $CleanupPid -ErrorAction SilentlyContinue
            if (!$process -or $process.WaitForExit(60000)) {
                Set-Location -LiteralPath $parentDir
                [Environment]::CurrentDirectory = $parentDir
                [IO.Directory]::Delete($stageDir.FullName, $true)
            }
        }
        exit
    }
    $guard = $null
    $ownsGuard = $false
    try {
        if ($Recover) {
            $guard = [Threading.Mutex]::OpenExisting('Local\RMT_AppUpdate', [Security.AccessControl.MutexRights]::Synchronize)
            if ($stageDir.Name -notmatch '^\.rmt-update-[a-f0-9]{32}$' -or
                ($stageDir.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Invalid recovery directory.' }
            $plan = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'pending.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            Restore-RmtPackage $stageDir.Parent.FullName $PSScriptRoot $plan
        } else {
            $job = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'job.json') -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($job.mode -in @('replace', 'rollback')) {
                # 即使进度窗口进程意外退出，实际替换进程仍持有启动保护。
                $guard = [Threading.Mutex]::OpenExisting('Local\RMT_AppUpdate', [Security.AccessControl.MutexRights]::Synchronize)
            }
            if ($job.mode -eq 'rollback') {
                Invoke-RmtRollback $job
                [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'success'), '')
                return
            }
            if ($job.mode -eq 'download' -and $job.portable) {
                $guard = New-Object Threading.Mutex -ArgumentList @($false, 'Local\RMT_PortableDownloads')
                try { $ownsGuard = $guard.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsGuard = $true }
                if (!$ownsGuard) { throw 'Another full-package download is already running.' }
            }
            $zip = Join-Path $PSScriptRoot 'download.zip'
            if ($job.mode -eq 'download' -and $job.portable) {
                $downloadRoot = Join-Path ([IO.Path]::GetFullPath($job.root)) 'Cache\Downloads'
                $zip = Get-RmtInstallPath $downloadRoot $job.name
                if ([IO.Path]::GetFullPath($job.path) -ine $zip) { throw 'Invalid download path.' }
                [void][IO.Directory]::CreateDirectory($downloadRoot)
            }
            Receive-RmtPackage $job $zip
            Write-RmtUpdateProgress '正在验证更新包…' 65
            if ($job.digest -and (Get-RmtPackageHash $zip) -ine $job.digest) {
                throw 'SHA-256 mismatch.'
            }
            if ($job.mode -eq 'replace') {
                Install-RmtPackage $job $zip (Join-Path $PSScriptRoot 'Update.exe')
            } elseif ($job.portable) {
                $null = Install-RmtPortablePackage $job $zip
            } else {
                Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
                $archive = [IO.Compression.ZipFile]::OpenRead($zip)
                try {
                    if (!$archive.Entries.Count) { throw 'Empty package.' }
                } finally { $archive.Dispose() }
                Save-RmtPackage $zip $job.path ([bool]$job.overwrite)
            }
        }
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'success'), '')
    } catch {
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'error.txt'), $_.Exception.Message, [Text.Encoding]::UTF8)
        exit 1
    } finally {
        if ($guard) {
            if ($ownsGuard) { $guard.ReleaseMutex() }
            $guard.Dispose()
        }
    }
}
