$ErrorActionPreference = "Stop"

$pluginDir = $PSScriptRoot
$srcFile = Join-Path $pluginDir "src\KeyboardCore.cpp"

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (-not (Test-Path $vswhere)) {
    throw "vswhere.exe not found at $vswhere"
}

$vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (-not $vsPath) {
    throw "Visual Studio with VC.Tools.x86.x64 not found"
}

$targets = @(
    @{ Arch = "x64"; Vcvars = "vcvars64.bat" },
    @{ Arch = "x86"; Vcvars = "vcvars32.bat" }
)

foreach ($target in $targets) {
    $arch = $target.Arch
    $outDir = Join-Path $pluginDir $arch
    $outDll = Join-Path $outDir "KeyboardCore.dll"

    if (-not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    $vcvars = Join-Path $vsPath ("VC\Auxiliary\Build\" + $target.Vcvars)
    if (-not (Test-Path $vcvars)) {
        throw "$($target.Vcvars) not found at $vcvars"
    }

    $tempObjDir = Join-Path $env:TEMP "KeyboardCore_build\$arch"
    if (-not (Test-Path $tempObjDir)) {
        New-Item -ItemType Directory -Path $tempObjDir -Force | Out-Null
    }

    $cmd = "`"$vcvars`" && cl /nologo /std:c++latest /O2 /LD /EHsc /DKEYBOARDCORE_EXPORTS /Fo`"$tempObjDir\\`" `"$srcFile`" /Fe`"$outDll`" /link user32.lib setupapi.lib cfgmgr32.lib hid.lib /IMPLIB:`"$tempObjDir\KeyboardCore.lib`""
    cmd.exe /c $cmd
    if ($LASTEXITCODE -ne 0) {
        throw "MSVC $arch build failed with exit code $LASTEXITCODE"
    }

    Write-Host "Built $outDll"
}
