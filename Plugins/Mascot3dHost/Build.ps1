$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319'
$wpf = Join-Path $framework 'WPF'
$hostSource = Join-Path $PSScriptRoot 'Mascot3dHost.cs'
$hostOutput = Join-Path $PSScriptRoot 'Mascot3dHost.exe'
& (Join-Path $framework 'csc.exe') /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 `
    "/out:$hostOutput" `
    "/r:$wpf\PresentationCore.dll" "/r:$wpf\PresentationFramework.dll" `
    "/r:$wpf\WindowsBase.dll" /r:System.Web.Extensions.dll /r:System.Xaml.dll $hostSource (Join-Path $PSScriptRoot 'VrmPose.cs')
if ($LASTEXITCODE -ne 0) { throw '3D 看板娘编译失败' }

