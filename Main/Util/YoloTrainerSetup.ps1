# Bootstrap a private 64-bit Python when the training environment is missing.
$ErrorActionPreference = 'Stop'
$job = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'job.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$cache = $job.cache
$private = Join-Path $cache 'python-3.14.6'
$cancel = Join-Path $PSScriptRoot 'cancel'
$state = Join-Path $PSScriptRoot 'progress.json'

function Write-SetupState($stage, $message = '') {
    $data = @{stage=$stage; percent=1; at='python'; error=$message} | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($state, $data, [Text.UTF8Encoding]::new($false))
}

function Test-Interpreter($path) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf) -or $path -match '\\WindowsApps\\') { return $false }
    try {
        $result = & $path -I -c 'import sys,venv,ensurepip; print(int(sys.maxsize>2**32 and (3,12)<=sys.version_info[:2]<=(3,14)))' 2>$null
        return ($LASTEXITCODE -eq 0 -and $result -eq '1')
    } catch {
        return $false
    }
}

function Install-Interpreter {
    $url = 'https://api.nuget.org/v3-flatcontainer/python/3.14.6/python.3.14.6.nupkg'
    $sha = '77271B5958F88608884998C27DF6F8DD2FA59FAF72614BC1E2FFD1D72A3336C3'
    $archive = Join-Path $PSScriptRoot 'python.nupkg'
    $unpack = Join-Path $PSScriptRoot 'unpack'
    Write-SetupState 'python'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $client = [Net.WebClient]::new()
    try {
        $download = $client.DownloadFileTaskAsync([Uri]$url, $archive)
        $deadline = [DateTime]::UtcNow.AddMinutes(5)
        while (!$download.IsCompleted) {
            if (Test-Path -LiteralPath $cancel) { $client.CancelAsync(); exit 0 }
            if ([DateTime]::UtcNow -gt $deadline) { $client.CancelAsync(); throw [TimeoutException]::new() }
            Start-Sleep -Milliseconds 200
        }
        $download.GetAwaiter().GetResult() | Out-Null
    } finally {
        $client.Dispose()
    }
    $hasher = [Security.Cryptography.SHA256]::Create()
    $stream = [IO.File]::OpenRead($archive)
    try {
        $actual = [BitConverter]::ToString($hasher.ComputeHash($stream)).Replace('-', '')
    } finally {
        $stream.Dispose()
        $hasher.Dispose()
    }
    if ($actual -ne $sha) {
        throw 'Python SHA-256 mismatch'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, $unpack)
    $tools = Join-Path $unpack 'tools'
    if (!(Test-Interpreter (Join-Path $tools 'python.exe'))) { throw 'Python 3.14.6 x64' }
    [IO.Directory]::CreateDirectory($cache) | Out-Null
    if (Test-Path -LiteralPath $private) {
        [IO.Directory]::Move($private, "$private.old-$([guid]::NewGuid())")
    }
    [IO.Directory]::Move($tools, $private)
    return (Join-Path $private 'python.exe')
}

try {
    $python = $null
    $candidates = @((Join-Path $cache 'venv\Scripts\python.exe'), (Join-Path $private 'python.exe'))
    $candidates += @(Get-Command python.exe -CommandType Application -All -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source)
    foreach ($candidate in $candidates) {
        if (Test-Interpreter $candidate) { $python = $candidate; break }
    }
    if (!$python) { $python = Install-Interpreter }
    if (Test-Path -LiteralPath $cancel) { exit 0 }
    & $python -I -X utf8 (Join-Path $PSScriptRoot 'YoloTrainer.py')
    if ($LASTEXITCODE -ne 0) { throw "Python exit $LASTEXITCODE" }
} catch {
    Write-SetupState 'error' $_.Exception.Message
    exit 1
}
