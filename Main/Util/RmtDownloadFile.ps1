# Runs in its own process so cancellation also stops network and merge work.
param([string]$Url, [string]$Path, [string]$Headers, [int]$TimeoutSec = 7200, [string]$ResourceTag = '', [string]$ExtractList = '')
$ErrorActionPreference = 'Stop'

# Legacy Windows without tar.exe. Only exact selections and the bundled
# knowledge index may name files. Never expand a directory or overwrite files.
if ($ExtractList) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $root = [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($ExtractList))
    $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $wanted = @{}
        foreach ($name in [IO.File]::ReadAllLines($ExtractList)) { $wanted[$name] = $true }
        $index = 'Docs/Knowledge/files.txt'
        if ($wanted.ContainsKey($index)) {
            $reader = New-Object IO.StreamReader($zip.GetEntry($index).Open())
            try {
                while ($null -ne ($name = $reader.ReadLine())) {
                    if (!$name) { continue }
                    if ($name -notmatch '\.md$') { throw 'Invalid knowledge index.' }
                    $wanted['Docs/Knowledge/' + $name] = $true
                }
            } finally { $reader.Dispose() }
        }
        $seen = @{}
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName.Replace('\', '/')
            if (!$wanted.ContainsKey($name)) { continue }
            if ($seen.ContainsKey($name)) { throw 'Duplicate asset entry.' }
            $seen[$name] = $true
            $file = $root
            foreach ($part in $name.Split('/')) {
                if (!$part -or $part -match '([ .]$|[<>:"\\|?*\x00-\x1f]|^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$))') {
                    throw 'Invalid asset path.'
                }
                $file = [IO.Path]::Combine($file, $part)
                if ([IO.Directory]::Exists($file) -and ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint)) {
                    throw 'Invalid asset directory.'
                }
            }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $file, $false)
            if ((Get-Item -LiteralPath $file -Force).Length -ne $entry.Length) { throw 'Incomplete asset.' }
        }
        if ($seen.Count -ne $wanted.Count) { throw 'Missing asset entry.' }
    } finally { $zip.Dispose() }
    exit 0
}
. (Join-Path $PSScriptRoot 'RmtParallelDownload.ps1')
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
$buffer = New-Object byte[] (1MB)
$petBatch = $null

function Open-Response([string]$Address, [int]$Limit = 30, $ExtraHeaders = $null) {
    $remaining = ($deadline - [DateTime]::UtcNow).TotalMilliseconds
    if ($remaining -le 0) { throw 'Download timed out.' }
    $request = [Net.HttpWebRequest]::Create($Address)
    $request.Timeout = [int][Math]::Min($Limit * 1000, $remaining)
    $request.ReadWriteTimeout = $request.Timeout
    $request.UserAgent = 'RMT-AssetDownloader/1'
    $request.AllowAutoRedirect = $true
    if ($ExtraHeaders) {
        foreach ($header in $ExtraHeaders.PSObject.Properties) {
            if ($header.Name -notmatch '^[A-Za-z0-9-]+$' -or $header.Value -isnot [string] -or $header.Value -match '[\r\n]') {
                throw 'Invalid LFS download header.'
            }
            $request.Headers[$header.Name] = $header.Value
        }
    }
    return $request.GetResponse()
}
function Get-WebException($Record) {
    $errorObject = $Record.Exception
    while ($errorObject -and !($errorObject -is [Net.WebException])) { $errorObject = $errorObject.InnerException }
    return $errorObject
}
function Write-Length([long]$Length) {
    [IO.File]::WriteAllText($Headers, "HTTP/1.1 200 OK`r`nContent-Length: $Length`r`n`r`n")
}
function Receive-File([string]$Address, [long]$Expected = -1, $ExtraHeaders = $null,
    [string]$Destination = $Path, [long]$Offset = 0, [long]$Overall = 0) {
    Receive-RmtHttpFile $Address $Destination $deadline $Expected $ExtraHeaders {
        param($done, $total)
        if ($petBatch) {
            [IO.File]::WriteAllText($petBatch.Progress, [string]($petBatch.Done + $Offset + $done))
            return
        }
        if ($Overall -gt 0) { $total = $Overall } else { Write-Length $total }
        [IO.File]::WriteAllText($Path + '.progress', [string]($Offset + $done))
    }
}
function Segment-Hash($InputFile, [long]$Offset, [long]$Length) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $InputFile.Position = $Offset
        while ($Length -gt 0) {
            $read = $InputFile.Read($buffer, 0, [int][Math]::Min($buffer.Length, $Length))
            if (!$read) { throw 'Incomplete volume.' }
            $null = $sha.TransformBlock($buffer, 0, $read, $buffer, 0)
            $Length -= $read
        }
        $null = $sha.TransformFinalBlock($buffer, 0, 0)
        return ([BitConverter]::ToString($sha.Hash)).Replace('-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Expand-VerifiedArchive($Manifest) {
    $entry = $Manifest.unpacked
    $name = [Uri]::UnescapeDataString(([Uri]$Url).AbsolutePath.Split('/')[-1])
    if ($Manifest.version -ne 1 -or $Manifest.name -cne $name -or $Manifest.size -le 0 -or
        $Manifest.sha256 -cnotmatch '^[0-9a-f]{64}$' -or !$entry -or
        $entry.name -cne ($name -creplace '\.zip$', '') -or $entry.name -match '[/\\]' -or
        $entry.size -le 0 -or $entry.sha256 -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid ZIP descriptor.' }
    Write-Length $entry.size
    Receive-File $Url $Manifest.size
    $inputFile = [IO.File]::OpenRead($Path)
    try {
        if ((Segment-Hash $inputFile 0 $Manifest.size) -cne $Manifest.sha256) { throw 'Archive checksum mismatch.' }
    } finally { $inputFile.Dispose() }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $stage = $Path + '.unpacked'
    try {
        $archive = [IO.Compression.ZipFile]::OpenRead($Path)
        try {
            if ($archive.Entries.Count -ne 1 -or $archive.Entries[0].FullName -cne $entry.name -or
                $archive.Entries[0].Length -ne $entry.size) { throw 'Unexpected model archive entry.' }
            $source = $archive.Entries[0].Open()
            $target = [IO.File]::Create($stage)
            try {
                $copied = 0L
                while (($read = $source.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    if ([DateTime]::UtcNow -gt $deadline) { throw 'Download timed out.' }
                    $copied += $read
                    if ($copied -gt $entry.size) { throw 'Unexpected unpacked model length.' }
                    $target.Write($buffer, 0, $read)
                }
                if ($copied -ne $entry.size) { throw 'Truncated model archive.' }
            } finally { $source.Dispose(); $target.Dispose() }
        } finally { $archive.Dispose() }
        $inputFile = [IO.File]::OpenRead($stage)
        try {
            if ((Segment-Hash $inputFile 0 $entry.size) -cne $entry.sha256) { throw 'Model checksum mismatch.' }
        } finally { $inputFile.Dispose() }
        [IO.File]::Delete($Path)
        [IO.File]::Move($stage, $Path)
    } finally { if ([IO.File]::Exists($stage)) { [IO.File]::Delete($stage) } }
}

function Receive-LfsModel($Manifest) {
    $name = [Uri]::UnescapeDataString(([Uri]$Url).AbsolutePath.Split('/')[-1])
    if ($Manifest.version -ne 1 -or $Manifest.name -cne $name -or $Manifest.size -le 0 -or
        $Manifest.sha256 -cnotmatch '^[0-9a-f]{64}$' -or
        $Manifest.lfs_endpoint -cne 'https://gitcode.com/ruomengtu/RMTAssets.git/info/lfs/objects/batch') {
        throw 'Invalid LFS descriptor.'
    }
    $remaining = ($deadline - [DateTime]::UtcNow).TotalMilliseconds
    if ($remaining -le 0) { throw 'Download timed out.' }
    $request = [Net.HttpWebRequest]::Create($Manifest.lfs_endpoint)
    $request.Method = 'POST'
    $request.ContentType = 'application/vnd.git-lfs+json'
    $request.Accept = 'application/vnd.git-lfs+json'
    $request.UserAgent = 'git-lfs/3.7.1 (RMT)'
    $request.Timeout = [int][Math]::Min(60000, $remaining)
    $request.ReadWriteTimeout = $request.Timeout
    $payload = @{operation='download'; transfers=@('basic'); objects=@(@{oid=$Manifest.sha256; size=$Manifest.size})} | ConvertTo-Json -Depth 6 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($payload)
    $request.ContentLength = $bytes.Length
    $outgoing = $request.GetRequestStream()
    try { $outgoing.Write($bytes, 0, $bytes.Length) } finally { $outgoing.Dispose() }
    $response = $request.GetResponse()
    $reader = New-Object IO.StreamReader($response.GetResponseStream())
    try {
        $json = $reader.ReadToEnd()
        if ($json.Length -gt 4MB) { throw 'LFS response too large.' }
        $batch = $json | ConvertFrom-Json
    } finally { $reader.Dispose(); $response.Dispose() }
    if ($batch.objects.Count -ne 1) { throw 'Unexpected LFS object count.' }
    $object = $batch.objects[0]
    $action = $object.actions.download
    if ($object.oid -cne $Manifest.sha256 -or $object.size -ne $Manifest.size -or !$action -or
        ([Uri]$action.href).Scheme -cne 'https') { throw 'No valid anonymous LFS download action.' }
    Write-Length $Manifest.size
    Receive-File $action.href $Manifest.size $action.header
    $inputFile = [IO.File]::OpenRead($Path)
    try {
        if ((Segment-Hash $inputFile 0 $Manifest.size) -cne $Manifest.sha256) { throw 'LFS model checksum mismatch.' }
    } finally { $inputFile.Dispose() }
}

function Receive-Asset {
    # The GitHub source always downloads the original, even when volumes are published there.
    $manifest = $null
    $address = [Uri]$Url
    if ($address.Host -eq 'gitcode.com' -and $address.AbsolutePath -like '*/releases/download/*') {
        try {
            $response = Open-Response ($Url + '.parts.json') 15
            $reader = New-Object IO.StreamReader($response.GetResponseStream())
            try {
                $json = $reader.ReadToEnd()
                if ($json.Length -gt 4MB) { throw 'Manifest too large.' }
                $manifest = $json | ConvertFrom-Json
            } finally { $reader.Dispose(); $response.Dispose() }
            if (!$manifest) { throw 'Empty manifest.' }
        } catch {
            $webError = Get-WebException $_
            if (!$webError -or !$webError.Response -or [int]$webError.Response.StatusCode -ne 404) { throw }
            $webError.Response.Dispose()
        }
    }
    if ($manifest -and $manifest.format -ceq 'lfs') {
        Receive-LfsModel $manifest
    } elseif ($manifest -and $manifest.format -ceq 'zip') {
        Expand-VerifiedArchive $manifest
    } elseif (!$manifest) {
        Receive-File $Url
    } else {
        $name = [Uri]::UnescapeDataString(($Url -split '/')[-1])
        if ($manifest.version -ne 1 -or $manifest.name -cne $name -or $manifest.size -le 0 -or
            $manifest.sha256 -cnotmatch '^[0-9a-f]{64}$' -or !$manifest.parts.Count -or $manifest.parts.Count -gt 10000) {
            throw 'Invalid volume manifest.'
        }
        $total = 0L
        $index = 0
        foreach ($part in $manifest.parts) {
            $index++
            if ($part.name -cne ('{0}.part{1:D4}' -f $name, $index) -or $part.size -le 0 -or
                $part.size -gt 195000000 -or $part.sha256 -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid volume.' }
            $total += $part.size
        }
        if ($total -ne $manifest.size) { throw 'Invalid total length.' }
        Write-Length $total
        $output = [IO.File]::Open($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
        try {
            $offset = 0L
            $baseUrl = $Url.Substring(0, $Url.LastIndexOf('/') + 1)
            foreach ($part in $manifest.parts) {
                if ($output.Length -ge $offset + $part.size -and (Segment-Hash $output $offset $part.size) -ceq $part.sha256) {
                    $offset += $part.size
                    continue
                }
                # Resume only verified whole volumes. Discard the interrupted/corrupt tail.
                $output.SetLength($offset)
                $output.Position = $offset
                $volume = $Path + '.volume'
                try {
                    Receive-File ($baseUrl + $part.name) $part.size $null $volume $offset $total
                    $inputVolume = [IO.File]::OpenRead($volume)
                    try { $inputVolume.CopyTo($output) } finally { $inputVolume.Dispose() }
                } finally { if ([IO.File]::Exists($volume)) { [IO.File]::Delete($volume) } }
                $output.Flush()
                if ((Segment-Hash $output $offset $part.size) -cne $part.sha256) {
                    $output.SetLength($offset)
                    throw 'Volume checksum mismatch.'
                }
                $offset += $part.size
            }
            $output.SetLength($total)
            if ((Segment-Hash $output 0 $total) -cne $manifest.sha256) {
                $output.SetLength(0)
                throw 'Asset checksum mismatch.'
            }
        } finally { $output.Dispose() }
    }
}

function Get-ResourceCatalog {
    param([switch]$Refresh)
    if ($ResourceTag -cne 'Common' -and $ResourceTag -cnotmatch '^TesseractOCR-[0-9]{8}$' -and $ResourceTag -cnotmatch '^VIIPER-v[0-9]+(\.[0-9]+){2}$' -and $ResourceTag -cnotmatch '^v[0-9]+(\.[0-9]+)+(F[0-9]+)?_x(64|86)$') { throw 'Invalid resource version.' }
    $cache = Join-Path $PSScriptRoot ("A-Assets-$ResourceTag.json")
    if ($Refresh -and [IO.File]::Exists($cache)) { [IO.File]::Delete($cache) }
    if ([IO.File]::Exists($cache)) {
        try {
            $catalog = [IO.File]::ReadAllText($cache) | ConvertFrom-Json
            if ($catalog.schema -eq 1 -and $catalog.tag -ceq $ResourceTag -and $catalog.assets) { return $catalog }
        } catch { }
        [IO.File]::Delete($cache)
    }
    $lastError = $null
    foreach ($catalogName in @('A-Assets.json', 'resources.json')) {
        $missing = 0
        foreach ($base in @('https://gitcode.com/ruomengtu/RMTAssets/releases/download/', 'https://github.com/zclucas/RMTAssets/releases/download/')) {
            try {
                $response = Open-Response ($base + $ResourceTag + '/' + $catalogName) 20
                $reader = New-Object IO.StreamReader($response.GetResponseStream())
                try {
                    $text = New-Object Text.StringBuilder
                    $buffer = New-Object char[] 4096
                    while (($count = $reader.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        if ($text.Length + $count -gt 4MB) { throw 'Resource catalog too large.' }
                        [void]$text.Append($buffer, 0, $count)
                    }
                    $json = $text.ToString()
                } finally { $reader.Dispose(); $response.Dispose() }
                $catalog = $json | ConvertFrom-Json
                if ($catalog.schema -ne 1 -or $catalog.tag -cne $ResourceTag -or !$catalog.assets) { throw 'Invalid resource catalog.' }
                [IO.File]::WriteAllText($cache, $json)
                return $catalog
            } catch {
                $lastError = $_
                $webError = Get-WebException $_
                if ($webError -and $webError.Response) {
                    if ([int]$webError.Response.StatusCode -eq 404) { $missing++ }
                    $webError.Response.Dispose()
                }
            }
        }
        # Accept the legacy filename only after both sites confirm the new name is absent.
        if ($missing -ne 2) { break }
    }
    throw "Version resource catalog unavailable: $lastError"
}

function Receive-CatalogResource {
    param([switch]$RefreshCatalog)
    $requestedUrl = $Url
    $integrityFailed = $false
    $name = [Uri]::UnescapeDataString(([Uri]$Url).AbsolutePath.Split('/')[-1])
    # Manual classroom updates must revalidate the live Common index even in the same session.
    if ($ResourceTag -ceq 'Common' -and $name -ceq 'VideoCatalog.json') { $RefreshCatalog = $true }
    $catalog = Get-ResourceCatalog -Refresh:$RefreshCatalog
    $property = $catalog.assets.PSObject.Properties | Where-Object { $_.Name -ceq $name }
    if (!$property -and $name -ceq 'Index-Translate-2B.Q4_K_M.gguf.zip') {
        $name = $name.Substring(0, $name.Length - 4)
        $property = $catalog.assets.PSObject.Properties | Where-Object { $_.Name -ceq $name }
    }
    # A running client may have cached Common before a new dependency was published.
    if (!$property -and $ResourceTag -ceq 'Common' -and !$RefreshCatalog) {
        Receive-CatalogResource -RefreshCatalog
        return
    }
    if (!$property) { throw 'Resource is not pinned by this version.' }
    $entry = $property.Value
    if ($entry.scope -cnotin @('Common', 'Patch', $ResourceTag) -or $entry.name -cnotmatch '^[A-Za-z0-9_][A-Za-z0-9._-]*$' -or
        $entry.size -le 0 -or $entry.sha256 -cnotmatch '^[0-9a-f]{64}$') { throw 'Invalid pinned resource.' }
    $bases = @('https://gitcode.com/ruomengtu/RMTAssets/releases/download/', 'https://github.com/zclucas/RMTAssets/releases/download/')
    if (([Uri]$Url).Host -ceq 'github.com') { [array]::Reverse($bases) }
    $scopes = @(@{ Tag = $ResourceTag; Name = $name })
    if ($entry.scope -cne $ResourceTag) { $scopes += @{ Tag = $entry.scope; Name = $entry.name } }
    foreach ($scope in $scopes) {
        $failed = $null
        foreach ($base in $bases) {
            $script:Url = $base + $scope.Tag + '/' + $scope.Name
            try {
                Receive-Asset
                $file = [IO.File]::OpenRead($Path)
                try {
                    if ($file.Length -ne $entry.size -or (Segment-Hash $file 0 $entry.size) -cne $entry.sha256) {
                        throw 'Pinned resource checksum mismatch.'
                    }
                } finally { $file.Dispose() }
                return
            } catch {
                if ($_.Exception.Message -eq 'Pinned resource checksum mismatch.') { $integrityFailed = $true }
                $webError = Get-WebException $_
                $notFound = $webError -and $webError.Response -and [int]$webError.Response.StatusCode -eq 404
                if (!$notFound) { $failed = $_ }
                if ($webError -and $webError.Response) { $webError.Response.Dispose() }
                if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) }
            }
        }
        # Only two confirmed 404s permit moving from the version to its shared scope.
        # Transport and integrity errors may try the other mirror, never newer content.
        if ($failed) {
            if ($integrityFailed -and !$RefreshCatalog) {
                # Explicit historical cleanup can retire files and repin its ZIP.
                # Refresh once; unchanged or invalid pins still fail closed.
                $script:Url = $requestedUrl
                Receive-CatalogResource -RefreshCatalog
                return
            }
            throw $failed
        }
    }
    throw 'Pinned resource is missing from both providers.'
}

# A logical pet extension can span several independent release ZIPs. Verify each
# through the normal version catalog and expose one download, cache and install.
function Receive-PetBundle([string]$Prefix, [int]$Count) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $catalog = Get-ResourceCatalog
    $names = @(1..$Count | ForEach-Object { "{0}_{1}of{2}.zip" -f $Prefix, $_, $Count })
    # A running instance can predate the publication of a new set of volumes.
    if ($ResourceTag -ceq 'Common' -and ($names | Where-Object { !$catalog.assets.$_ })) {
        $catalog = Get-ResourceCatalog -Refresh
    }
    $total = 0L
    foreach ($name in $names) {
        $asset = $catalog.assets.$name
        if (!$asset -or $asset.size -le 0 -or $asset.size -gt 200000000) { throw 'Invalid pet bundle part.' }
        $total += [long]$asset.size
    }
    Write-Length $total
    $petBatch = @{ Progress = $Path + '.progress'; Done = 0L }
    $base = $Url.Substring(0, $Url.LastIndexOf('/') + 1)
    $destination = $Path
    # The local scope redirects Receive-CatalogResource to the existing volume
    # scratch path. Cancellation and extension cleanup already remove this file.
    $Path = $destination + '.volume'
    $seen = @{}
    $complete = $false
    $stream = [IO.File]::Create($destination)
    try {
        $combined = [IO.Compression.ZipArchive]::new($stream, [IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($name in $names) {
                $script:Url = $base + $name
                Receive-CatalogResource
                $source = [IO.Compression.ZipFile]::OpenRead($Path)
                try {
                    $size = 0L
                    foreach ($item in $source.Entries) {
                        $key = $item.FullName
                        $size += $item.Length
                        if ($key -cnotmatch '^(?:RMT_[a-zA-Z0-9_-]{1,64}\.webp|actions\.tsv)$' -or
                            $seen.ContainsKey($key) -or $item.Length -le 0 -or $item.Length -gt 16MB -or
                            $size -gt 200000000) { throw 'Invalid pet bundle entry.' }
                        $seen[$key] = $true
                        $entry = $combined.CreateEntry($key, [IO.Compression.CompressionLevel]::NoCompression)
                        $reader = $item.Open()
                        try {
                            $writer = $entry.Open()
                            try { $reader.CopyTo($writer) } finally { $writer.Dispose() }
                        } finally { $reader.Dispose() }
                    }
                } finally { $source.Dispose() }
                $petBatch.Done += [long]$catalog.assets.$name.size
            }
            if (!$seen.ContainsKey('actions.tsv')) { throw 'Missing pet animation manifest.' }
        } finally { $combined.Dispose() }
        $complete = $true
    } finally {
        $stream.Dispose()
        if (!$complete) { [IO.File]::Delete($destination) }
        if ([IO.File]::Exists($Path)) { [IO.File]::Delete($Path) }
    }
}

try {
    if ($ResourceTag -and $Url -match '^https://(?:gitcode\.com/ruomengtu|github\.com/zclucas)/RMTAssets/releases/download/') {
        if ($Url -cmatch '/(Pet(?:Chibi(?:Touch|Life|Sport|Quest|[12])|Anime[12]|Mini))_1of([2-9])\.zip$') {
            Receive-PetBundle $Matches[1] ([int]$Matches[2])
        } else {
            Receive-CatalogResource
        }
    } else {
        Receive-Asset
    }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    # Return only the network status via the existing progress headers, never URLs or tokens.
    $network = Get-WebException $_
    if ($Headers -and $network) {
        $reason = if ($network.Response) { "HTTP " + [int]$network.Response.StatusCode } else { [string]$network.Status }
        try { [IO.File]::WriteAllText($Headers, "RMT-Download-Error: $reason", [Text.Encoding]::UTF8) } catch {}
    }
    exit 1
} finally {
    if ([IO.File]::Exists($Path + '.progress')) { [IO.File]::Delete($Path + '.progress') }
}
