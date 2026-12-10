param(
    [Parameter(Mandatory = $true)][string]$JobPath,
    [ValidateSet('Audit', 'Execute')][string]$Mode = 'Audit'
)
$ErrorActionPreference = 'Stop'
$script:PendingReboot = $false
$script:DeferredPaths = @()
$script:UsbipKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{199505b0-b93d-4521-a8c7-897818e0205a}_is1'
$script:UserSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value

function Get-RegistryBases {
    foreach ($view in @([Microsoft.Win32.RegistryView]::Registry64, [Microsoft.Win32.RegistryView]::Registry32)) {
        [pscustomobject]@{ Hive=[Microsoft.Win32.RegistryHive]::Users; View=$view; Prefix=$script:UserSid + '\' }
        [pscustomobject]@{ Hive=[Microsoft.Win32.RegistryHive]::LocalMachine; View=$view; Prefix='' }
    }
}

function Get-FullPath([string]$Path) {
    if (!$Path -or ![IO.Path]::IsPathRooted($Path)) { throw "Expected absolute path: $Path" }
    return [IO.Path]::GetFullPath($Path).TrimEnd('\')
}

function Get-OwnedDirectory([string]$Path, [string]$Leaf) {
    $full = Get-FullPath $Path
    if ([IO.Path]::GetFileName($full) -ine $Leaf -or $full -eq [IO.Path]::GetPathRoot($full).TrimEnd('\')) {
        throw "Refusing cleanup outside the named $Leaf directory: $full"
    }
    # A junction in any ancestor must not redirect cleanup to unrelated files.
    $current = $full
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            if ((Get-Item -LiteralPath $current -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Refusing cleanup through a reparse point: $current"
            }
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    return $full
}

function Get-UninstallRecords {
    $records = @()
    foreach ($source in Get-RegistryBases) {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($source.Hive, $source.View)
            try {
                foreach ($name in @('VIIPER', 'VIIPER_is1', '{199505b0-b93d-4521-a8c7-897818e0205a}_is1')) {
                    $sub = $source.Prefix + "Software\Microsoft\Windows\CurrentVersion\Uninstall\$name"
                    $key = $base.OpenSubKey($sub)
                    if (!$key) { continue }
                    try {
                        $records += [pscustomobject]@{ Hive=$source.Hive; View=$source.View; Key=$sub; Name=$name
                            Location=[string]$key.GetValue('InstallLocation', '')
                            Command=[string]$key.GetValue('UninstallString', '') }
                    } finally { $key.Dispose() }
                }
            } finally { $base.Dispose() }
    }
    return $records
}

function Get-UsbipDrivers {
    # DISM supplies the original INF identity independently of the display language.
    @(Get-WindowsDriver -Online -All | Where-Object {
        [IO.Path]::GetFileName($_.OriginalFileName) -imatch '^usbip2_(ude|filter)\.inf$'
    })
}

function Invoke-Native([string]$File, [string[]]$Arguments) {
    # Native output is returned to the parent result, never written to a separate runtime log.
    $output = & $File @Arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    if ($code -in @(3010, 1641)) { $script:PendingReboot = $true }
    elseif ($code -ne 0) { throw "$File exited with $code`: $output" }
}

function Remove-OwnedDirectory([string]$Path, [string]$Leaf) {
    $full = Get-OwnedDirectory $Path $Leaf
    if (!(Test-Path -LiteralPath $full)) { return }
    $scan = New-Object 'Collections.Generic.Stack[string]'
    $scan.Push($full)
    while ($scan.Count) {
        foreach ($child in [IO.Directory]::GetFileSystemEntries($scan.Pop())) {
            $attributes = [IO.File]::GetAttributes($child)
            if ($attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing cleanup of a reparse point: $child" }
            if ($attributes -band [IO.FileAttributes]::Directory) { $scan.Push($child) }
        }
    }
    try { Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Stop }
    catch {
        # Locked driver files must be removed by Windows after reboot, in child-first order.
        $items = @(Get-ChildItem -LiteralPath $full -Force -Recurse -ErrorAction Stop | Sort-Object { $_.FullName.Length } -Descending)
        foreach ($item in @($items) + @(Get-Item -LiteralPath $full -Force)) {
            $target = Get-FullPath $item.FullName
            if ($target -ne $full -and !$target.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase)) {
                throw "Cleanup escaped its directory: $target"
            }
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Refusing deferred cleanup of a reparse point: $target" }
            if (![RmtViiperCleanup.Native]::MoveFileEx($target, $null, 4)) { throw "Cannot remove or schedule removal: $target" }
            $script:DeferredPaths += $target
        }
        $script:PendingReboot = $true
    }
}

function Remove-Registration($Records) {
    foreach ($record in $Records) {
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($record.Hive, $record.View)
        try { $base.DeleteSubKeyTree($record.Key, $false) } finally { $base.Dispose() }
    }
    foreach ($source in Get-RegistryBases) {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($source.Hive, $source.View)
            try {
                $run = $base.OpenSubKey($source.Prefix + 'Software\Microsoft\Windows\CurrentVersion\Run', $true)
                if ($run) { try { $run.DeleteValue('VIIPER', $false) } finally { $run.Dispose() } }
                foreach ($key in @('Software\VIIPER', 'Software\Alia5\VIIPER')) { $base.DeleteSubKeyTree($source.Prefix + $key, $false) }
            } finally { $base.Dispose() }
    }
}

function Get-CleanupPlan($Job) {
    $exe = Get-FullPath $Job.exe
    if ([IO.Path]::GetFileName($exe) -inotmatch '^viiper(?:-windows-(amd64|arm64))?\.exe$') { throw 'Invalid VIIPER executable name' }
    $directories = @(
        (Get-OwnedDirectory (Join-Path $Job.localAppData 'VIIPER') 'VIIPER'),
        (Get-OwnedDirectory (Join-Path $Job.appData 'VIIPER') 'VIIPER'),
        (Get-OwnedDirectory (Join-Path $Job.cache 'Downloads\VIIPER') 'VIIPER')
    )
    $installDir = [IO.Path]::GetDirectoryName($exe)
    if ([IO.Path]::GetFileName($installDir) -ieq 'VIIPER') { $directories += Get-OwnedDirectory $installDir 'VIIPER' }
    # A portable executable in a shared directory authorizes deleting that file only.
    $files = @($exe)
    foreach ($folder in @($Job.desktop, $Job.programs, $Job.startup)) {
        if ($folder) { $files += Join-Path (Get-FullPath $folder) 'VIIPER.lnk' }
    }
    $records = @(Get-UninstallRecords)
    $usbipDirs = @()
    foreach ($record in $records) {
        if ($record.Name -eq '{199505b0-b93d-4521-a8c7-897818e0205a}_is1' -and $record.Location) {
            $usbipDirs += Get-OwnedDirectory $record.Location 'USBip'
        }
    }
    foreach ($folder in @($env:ProgramW6432, $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if ($folder) { $usbipDirs += Get-OwnedDirectory (Join-Path $folder 'USBip') 'USBip' }
    }
    [pscustomobject]@{ Exe=$exe; Directories=@($directories | Select-Object -Unique); Files=@($files | Select-Object -Unique)
        UsbipDirectories=@($usbipDirs | Select-Object -Unique); Records=$records }
}

function Invoke-Cleanup($Plan) {
    $null = Get-UsbipDrivers # Fail before mutation if driver inventory is unavailable.
    foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='viiper.exe'")) {
        if ($process.ExecutablePath -and (Get-FullPath $process.ExecutablePath) -ieq $Plan.Exe) {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
            Wait-Process -Id $process.ProcessId -Timeout 10 -ErrorAction SilentlyContinue
        }
    }
    foreach ($directory in $Plan.UsbipDirectories) {
        $uninstaller = Join-Path $directory 'unins000.exe'
        if (Test-Path -LiteralPath $uninstaller) {
            # Call the official uninstaller, which removes the host controller and detach task.
            $process = Start-Process -FilePath $uninstaller -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -WindowStyle Hidden -PassThru -Wait
            if ($process.ExitCode -notin @(0, 3010, 1641)) { throw "USBIP uninstall exited with $($process.ExitCode)" }
            $script:PendingReboot = $true # The USBIP uninstaller explicitly requires a restart.
        } else {
            $devnode = Join-Path $directory 'devnode.exe'
            if (Test-Path -LiteralPath $devnode) { Invoke-Native $devnode @('remove', 'ROOT\USBIP_WIN2\UDE', 'root') }
        }
    }
    $task = Get-ScheduledTask -TaskName 'USBip Detach All On Reboot Or Shutdown' -ErrorAction SilentlyContinue
    if ($task) { $task | Unregister-ScheduledTask -Confirm:$false -ErrorAction Stop }
    foreach ($driver in @(Get-UsbipDrivers)) {
        if ($driver.Driver -notmatch '^oem\d+\.inf$') { throw 'Unexpected USBIP driver package identity' }
        Invoke-Native "$env:WINDIR\System32\pnputil.exe" @('/delete-driver', $driver.Driver, '/uninstall', '/force')
    }
    # The official uninstall normally removes these; also cover an incomplete installation.
    foreach ($service in @('usbip2_ude', 'usbip2_filter')) {
        if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$service") {
            $serviceOutput = & "$env:WINDIR\System32\sc.exe" delete $service 2>&1 | Out-String
            $serviceCode = $LASTEXITCODE
            if ($serviceCode -notin @(0, 1060, 1072)) { throw "Cannot unregister $service`: $serviceOutput" }
            $script:PendingReboot = $true
        }
    }
    foreach ($file in $Plan.Files) {
        $insideOwned = @($Plan.Directories | Where-Object { $file.StartsWith($_ + '\', [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
        if (!$insideOwned -and (Test-Path -LiteralPath $file)) { Remove-Item -LiteralPath $file -Force -ErrorAction Stop }
    }
    foreach ($directory in $Plan.Directories) { Remove-OwnedDirectory $directory 'VIIPER' }
    foreach ($directory in $Plan.UsbipDirectories) { Remove-OwnedDirectory $directory 'USBip' }
    Remove-Registration $Plan.Records
    foreach ($scope in @('User', 'Machine')) {
        $userEnvironment = "Registry::HKEY_USERS\$script:UserSid\Environment"
        $old = if ($scope -eq 'User') { (Get-ItemProperty -LiteralPath $userEnvironment -Name Path -ErrorAction SilentlyContinue).Path } else { [Environment]::GetEnvironmentVariable('Path', 'Machine') }
        if ($old) {
            $remove = @($Plan.UsbipDirectories) + @([IO.Path]::GetDirectoryName($Plan.Exe))
            $parts = @($old.Split(';') | Where-Object { $_.Trim().Trim('"').TrimEnd('\') -notin $remove })
            $updated = $parts -join ';'
            if ($updated -cne $old) {
                if ($scope -eq 'User') { Set-ItemProperty -LiteralPath $userEnvironment -Name Path -Value $updated }
                else { [Environment]::SetEnvironmentVariable('Path', $updated, 'Machine') }
            }
        }
    }
    # Verify actual state. Never claim success just because an uninstaller returned zero.
    $remaining = @()
    foreach ($path in @($Plan.Files) + @($Plan.Directories) + @($Plan.UsbipDirectories)) {
        if ((Test-Path -LiteralPath $path) -and $path -notin $script:DeferredPaths) { $remaining += $path }
    }
    if (@(Get-UninstallRecords).Count) { $remaining += 'Uninstall registry entries' }
    if (@(Get-UsbipDrivers).Count -and !$script:PendingReboot) { $remaining += 'USBIP driver packages' }
    if (Get-ScheduledTask -TaskName 'USBip Detach All On Reboot Or Shutdown' -ErrorAction SilentlyContinue) { $remaining += 'USBIP detach task' }
    foreach ($process in @(Get-CimInstance Win32_Process -Filter "Name='viiper.exe'")) {
        if ($process.ExecutablePath -and (Get-FullPath $process.ExecutablePath) -ieq $Plan.Exe) { $remaining += 'VIIPER process' }
    }
    foreach ($service in @('usbip2_ude', 'usbip2_filter')) {
        if (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$service") { $script:PendingReboot = $true }
    }
    if ($remaining.Count) { throw ('Uninstall incomplete: ' + ($remaining -join '; ')) }
    [pscustomobject]@{ complete=$true; restart=$script:PendingReboot; deferred=@($script:DeferredPaths) }
}

if ($MyInvocation.InvocationName -ne '.') {
    $work = [IO.Path]::GetDirectoryName((Get-FullPath $JobPath))
    try {
        $job = Get-Content -LiteralPath $JobPath -Raw -Encoding UTF8 | ConvertFrom-Json
        # UAC may use another administrator account; clean the initiating user's registration.
        $account = New-Object Security.Principal.NTAccount($job.userDomain, $job.userName)
        $script:UserSid = $account.Translate([Security.Principal.SecurityIdentifier]).Value
        $plan = Get-CleanupPlan $job
        if ($Mode -eq 'Audit') { $plan | ConvertTo-Json -Depth 5; exit 0 }
        if (!([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Administrator privileges required' }
        Add-Type 'namespace RmtViiperCleanup { public static class Native { [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)] public static extern bool MoveFileEx(string existing, string replacement, int flags); } }'
        $result = Invoke-Cleanup $plan
        $result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $work 'success.json') -Encoding UTF8
        exit 0
    } catch {
        $_.Exception.Message | Set-Content -LiteralPath (Join-Path $work 'error.txt') -Encoding UTF8
        exit 1
    }
}
