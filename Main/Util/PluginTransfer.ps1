param([Parameter(Mandatory = $true)][string]$JobPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$work = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($JobPath))
$maxBytes = 64GB
$maxFiles = 50000

function Get-SafePath([string]$Root, [string]$Relative) {
    if (!$Relative -or [IO.Path]::IsPathRooted($Relative)) { throw "Invalid extension path: $Relative" }
    foreach ($part in $Relative.Replace('/', '\').Split('\')) {
        if (!$part -or $part -match '(^\.{1,2}$|[ .]$|[:*?"<>|\x00-\x1f]|^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$))') {
            throw "Invalid extension path: $Relative"
        }
    }
    $full = [IO.Path]::GetFullPath((Join-Path $Root $Relative))
    if (!$full.StartsWith($Root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Path escapes extension directory.' }
    $cursor = $full
    while ($cursor) {
        if ((Test-Path -LiteralPath $cursor) -and ((Get-Item -LiteralPath $cursor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Reparse points are not allowed: $cursor"
        }
        $cursor = [IO.Path]::GetDirectoryName($cursor)
    }
    return $full
}

function Assert-AllowedPath([string]$Path) {
    if ($script:exact.ContainsKey($Path)) { return }
    foreach ($tree in $job.rules.trees) {
        if ($Path.StartsWith($tree + '\', [StringComparison]::OrdinalIgnoreCase) -and
            $Path -match '(?i)\.(onnx|traineddata|gguf|bin|model|txt|md|json|yaml|yml|tokens|vocab)$') { return }
    }
    $parent = [IO.Path]::GetDirectoryName($Path)
    if ($script:licenseDirs.ContainsKey($parent) -and [IO.Path]::GetFileName($Path) -match '(?i)^.*(LICENSE|COPYING|NOTICE|README).*\.(txt|md)$') { return }
    throw "File is not an extension resource: $Path"
}

function Get-Hash([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($Path)
    try { return ([BitConverter]::ToString($sha.ComputeHash($stream))).Replace('-', '').ToLowerInvariant() }
    finally { $stream.Dispose(); $sha.Dispose() }
}

function Write-ZipFile($Zip, [string]$Source, [string]$Name) {
    $entry = $Zip.CreateEntry($Name.Replace('\', '/'), [IO.Compression.CompressionLevel]::Fastest)
    $inputStream = [IO.File]::OpenRead($Source)
    try {
        $outputStream = $entry.Open()
        try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
    } finally { $inputStream.Dispose() }
}

function Export-Plugins {
    $rows = @()
    $seen = @{}
    $total = 0L
    foreach ($file in $job.files) {
        $path = $file.path.Replace('/', '\')
        $source = Get-SafePath $root $path
        if ($source -ine [IO.Path]::GetFullPath($file.source)) { throw 'Unexpected resource source path.' }
        Assert-AllowedPath $path
        if ($seen.ContainsKey($path)) { throw "Duplicate extension: $path" }
        $seen[$path] = $true
        $info = Get-Item -LiteralPath $source -Force
        if ($info.PSIsContainer -or !$info.Length) { throw "Missing extension file: $path" }
        $total += $info.Length
        if ($total -gt $maxBytes -or $rows.Count -ge $maxFiles) { throw 'Extension package is too large.' }
        $rows += @{path = $path; size = $info.Length; sha256 = (Get-Hash $source)}
    }
    if (!$rows.Count) { throw 'No local extensions found.' }
    $manifest = @{format = 'RMT-Plugins'; schema = 1; arch = $job.arch; appVersion = $job.version; files = @($rows)}
    $archive = [IO.Path]::GetFullPath($job.archive)
    $partial = Join-Path $work 'RMT-Plugins.partial.zip'
    $zip = [IO.Compression.ZipFile]::Open($partial, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($row in $rows) {
            $source = Get-SafePath $root $row.path
            Write-ZipFile $zip $source ('files/' + $row.path)
            # 打包期间若资源被修改，整包作废，不能导出自相矛盾的清单。
            if ((Get-Hash $source) -cne $row.sha256) { throw "Extension changed during export: $($row.path)" }
        }
        $entry = $zip.CreateEntry('RMT-Plugins.json')
        $writer = New-Object IO.StreamWriter($entry.Open(), (New-Object Text.UTF8Encoding($false)))
        try { $writer.Write(($manifest | ConvertTo-Json -Depth 8 -Compress)) } finally { $writer.Dispose() }
    } finally { $zip.Dispose() }
    # File.Copy/Move 的提交文件必须与输出在同一卷，支持另存到 U 盘。
    $commit = $archive + '.' + [Guid]::NewGuid().ToString('N') + '.partial'
    try {
        [IO.File]::Copy($partial, $commit, $false)
        if ([IO.File]::Exists($archive) -and $job.overwrite) {
            $previous = $archive + '.' + [Guid]::NewGuid().ToString('N') + '.previous'
            [IO.File]::Replace($commit, $archive, $previous)
            [IO.File]::Delete($previous)
        }
        else { [IO.File]::Move($commit, $archive) }
    } finally { if ([IO.File]::Exists($commit)) { [IO.File]::Delete($commit) } }
    [IO.File]::Delete($partial)
}

function Import-Plugins {
    $zip = [IO.Compression.ZipFile]::OpenRead($job.archive)
    $staged = Join-Path $work 'staged'
    $backup = Join-Path $work 'backup'
    $plan = @()
    try {
        if ($zip.Entries.Count -gt $maxFiles + 1) { throw 'Too many extension files.' }
        $entries = @{}
        foreach ($entry in $zip.Entries) {
            if ($entries.ContainsKey($entry.FullName) -or (($entry.ExternalAttributes -shr 16 -band 0xF000) -eq 0xA000)) { throw 'Duplicate entry or symbolic link in package.' }
            $entries[$entry.FullName] = $entry
        }
        $manifestEntry = $entries['RMT-Plugins.json']
        if (!$manifestEntry -or $manifestEntry.Length -gt 16MB) { throw 'Missing or invalid RMT-Plugins manifest.' }
        $reader = New-Object IO.StreamReader($manifestEntry.Open(), [Text.Encoding]::UTF8)
        try { $manifest = $reader.ReadToEnd() | ConvertFrom-Json } finally { $reader.Dispose() }
        if ($manifest.format -cne 'RMT-Plugins' -or $manifest.schema -ne 1 -or $manifest.arch -cne $job.arch -or !$manifest.files.Count) {
            throw 'Invalid extension package or incompatible architecture.'
        }
        if ($manifest.files.Count -ne $entries.Count - 1) { throw 'Unlisted files in extension package.' }
        $seen = @{}
        $total = 0L
        foreach ($row in $manifest.files) {
            # 使用原始路径核对 ZIP，目标路径先归一化再核对白名单和重复项。
            $original = $row.path.Replace('/', '\')
            $path = $original -replace '^Images\\Soft\\(?=Pet\\Extensions\\)', ''
            $target = Get-SafePath $root $path
            Assert-AllowedPath $path
            if ($seen.ContainsKey($path)) { throw "Duplicate resource path: $path" }
            $seen[$path] = $true
            if ($row.size -le 0 -or $row.sha256 -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid extension checksum or size.' }
            $total += $row.size
            if ($total -gt $maxBytes) { throw 'Extension package is too large.' }
            $entry = $entries['files/' + $original.Replace('\', '/')]
            if (!$entry -or $entry.Length -ne $row.size) { throw "Incomplete extension: $path" }
            $prepared = Get-SafePath $staged $path
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($prepared))
            $inputStream = $entry.Open()
            try {
                $outputStream = [IO.File]::Create($prepared)
                try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
            } finally { $inputStream.Dispose() }
            if ((Get-Hash $prepared) -cne $row.sha256) { throw "Checksum mismatch: $path" }
            # 旧包中的主程序组件及其附带说明只校验，不覆盖当前版本或探测占用。
            if ($script:legacyFiles.ContainsKey($path) -or $script:legacyDirs.ContainsKey([IO.Path]::GetDirectoryName($path))) { continue }
            if ($path -match '^(?i:Plugins\\(?:AhiDriver|ViGEm)\\installer\\|Cache\\Downloads\\VIIPER\\).+\.(?i:exe)$') {
                $script:hasDrivers = $true
            }
            $exists = [IO.File]::Exists($target)
            # 已加载但内容相同的 DLL 不改动，便于直接导入相同版本的扩展。
            if ($exists -and (Get-Item -LiteralPath $target).Length -eq $row.size -and (Get-Hash $target) -ceq $row.sha256) { continue }
            # 旧包只有部分动作时保留完整帧表，避免新增图集在导入后失去索引。
            if ($exists -and $path -match '^Pet\\Extensions\\(?:ChibiTouch|ChibiLife|ChibiSport|ChibiQuest|ChibiHunt|ChibiHuntTouch|Mini)\\actions\.tsv$') {
                $localRows = [Collections.Generic.HashSet[string]]::new([IO.File]::ReadAllLines($target), [StringComparer]::Ordinal)
                $incomingRows = [IO.File]::ReadAllLines($prepared)
                if ($incomingRows.Length -gt 0 -and $localRows.IsSupersetOf($incomingRows)) { continue }
            }
            if ($exists -and $original -ine $path) { throw "Conflicting local pet extension: $path" }
            if (Test-Path -LiteralPath $target -PathType Container) { throw "Target is a directory: $path" }
            if ($exists) {
                $probe = [IO.File]::Open($target, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
                $probe.Dispose()
            }
            $plan += @{target = $target; source = $prepared; backup = (Get-SafePath $backup $path); existed = $exists}
        }
    } finally { $zip.Dispose() }
    # 所有内容与占用检查通过后才写入；任何失败都恢复已替换的文件。
    $done = New-Object Collections.Generic.List[object]
    try {
        foreach ($row in $plan) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($row.target))
            if ($row.existed) {
                [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($row.backup))
                [IO.File]::Replace($row.source, $row.target, $row.backup)
            } else { [IO.File]::Move($row.source, $row.target) }
            $done.Add($row)
        }
    } catch {
        $problem = $_
        $restoreErrors = @()
        for ($i = $done.Count - 1; $i -ge 0; $i--) {
            $row = $done[$i]
            try {
                if ($row.existed) { [IO.File]::Replace($row.backup, $row.target, ($row.backup + '.failed')) }
                else { [IO.File]::Delete($row.target) }
            } catch { $restoreErrors += $_.Exception.Message }
        }
        if ($restoreErrors.Count) { throw "$problem`nRestore failed. Backup: $backup`n$($restoreErrors -join '; ')" }
        throw $problem
    }
    # 清理范围固定为本次工作目录中的暂存与回滚目录，绝不清理目标安装目录。
    foreach ($dir in @($staged, $backup)) {
        $resolved = [IO.Path]::GetFullPath($dir)
        if ([IO.Path]::GetDirectoryName($resolved) -ine $work) { throw 'Invalid cleanup directory.' }
        if ([IO.Directory]::Exists($resolved)) { [IO.Directory]::Delete($resolved, $true) }
    }
}

try {
    $job = Get-Content -LiteralPath $JobPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($job.mode -notin @('export', 'import') -or $job.arch -notin @('x64', 'x86') -or [IO.Path]::GetFileName($job.archive) -ine 'RMT-Plugins.zip') {
        throw 'Invalid extension transfer request.'
    }
    $root = [IO.Path]::GetFullPath($job.root).TrimEnd('\')
    $script:exact = @{}
    $script:licenseDirs = @{}
    foreach ($path in $job.rules.exact) {
        $script:exact[$path] = $true
        $script:licenseDirs[[IO.Path]::GetDirectoryName($path)] = $true
    }
    $script:legacyFiles = @{}
    $script:legacyDirs = @{}
    if ($job.mode -eq 'import') {
        foreach ($path in $job.rules.legacy) {
            $script:exact[$path] = $true
            $dir = [IO.Path]::GetDirectoryName($path)
            $script:licenseDirs[$dir] = $true
            # 模型和桌宠可能与旧资源同目录，按文件排除。
            if ($job.rules.trees -contains $dir -or $dir -like 'Pet\Extensions\*') {
                $script:legacyFiles[$path] = $true
            } else {
                $script:legacyDirs[$dir] = $true
            }
        }
    }
    $script:hasDrivers = $false
    if ($job.mode -eq 'export') { Export-Plugins } else { Import-Plugins }
    $result = @{ drivers = $script:hasDrivers } | ConvertTo-Json -Compress
    [IO.File]::WriteAllText((Join-Path $work 'success'), $result, [Text.Encoding]::UTF8)
} catch {
    [IO.File]::WriteAllText((Join-Path $work 'error.txt'), $_.Exception.Message, [Text.Encoding]::UTF8)
    exit 1
}
