function Build-XamlEngine {
    param([string]$SourceDir, [string]$Destination, [ValidateSet("x86", "x64", "anycpu")][string]$Arch)

    $framework = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319"
    if (!(Test-Path -LiteralPath (Join-Path $framework "csc.exe"))) {
        $framework = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319"
    }
    $compiler = Join-Path $framework "csc.exe"
    if (!(Test-Path -LiteralPath $compiler)) { throw "Missing .NET Framework C# compiler: $compiler" }
    $sources = @(Get-ChildItem -LiteralPath (Join-Path $SourceDir "src") -Filter "*.cs" -File)
    $jumpArrowDir = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $SourceDir))) "JumpArrow"
    if (Test-Path -LiteralPath $jumpArrowDir) {
        $sources += @(Get-ChildItem -LiteralPath $jumpArrowDir -Filter "*.cs" -File)
    }
    if (!$sources.Count) { throw "Missing AHK-XAML engine sources" }
    $options = @("/nologo", "/target:winexe", "/platform:$Arch", "/out:$Destination", "/lib:$framework\WPF")
    $options += @("System", "System.Core", "System.Xml", "PresentationFramework", "PresentationCore",
                  "WindowsBase", "System.Xaml", "UIAutomationProvider", "UIAutomationTypes") | ForEach-Object { "/reference:$_.dll" }
    $webview = Join-Path $SourceDir "WebView2"
    $core = Join-Path $webview "Microsoft.Web.WebView2.Core.dll"
    $wpf = Join-Path $webview "Microsoft.Web.WebView2.Wpf.dll"
    if ((Test-Path -LiteralPath $core) -and (Test-Path -LiteralPath $wpf)) {
        $options += @("/define:ENABLE_WEBVIEW", "/reference:$core", "/reference:$wpf")
    }
    $gif = Join-Path $SourceDir "WpfAnimatedGif\WpfAnimatedGif.dll"
    if (Test-Path -LiteralPath $gif) { $options += "/reference:$gif" }
    $resources = Join-Path $SourceDir "xaml.components.baml"
    if (!(Test-Path -LiteralPath $resources)) { $resources = Join-Path $SourceDir "xaml.components.xaml" }
    if (!(Test-Path -LiteralPath $resources)) { throw "Missing AHK-XAML component resources" }
    $options += "/resource:$resources"
    & $compiler @options @($sources.FullName)
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $Destination)) { throw "AHK-XAML engine compilation failed ($Arch)" }
}
