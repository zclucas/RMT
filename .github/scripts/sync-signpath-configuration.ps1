# API contract: https://app.signpath.io/Api/swagger (EditXml / GetXml / Projects_Get).
param(
    [Parameter(Mandatory)][guid]$OrganizationId,
    [Parameter(Mandatory)][string]$ProjectSlug,
    [string]$ArtifactConfigurationSlug = '',
    [string]$Manifest = (Join-Path $PSScriptRoot '../signpath-artifact.xml')
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$token = $env:SIGNPATH_CONFIGURATION_API_TOKEN
if ([string]::IsNullOrWhiteSpace($token)) { $token = $env:SIGNPATH_API_TOKEN }
if ([string]::IsNullOrWhiteSpace($token)) {
    throw 'Missing SIGNPATH_CONFIGURATION_API_TOKEN or SIGNPATH_API_TOKEN.'
}

function Read-ConfigurationXml([string]$Text) {
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.IgnoreWhitespace = $true
    $reader = [Xml.XmlReader]::Create([IO.StringReader]::new($Text), $settings)
    try { $document = [Xml.Linq.XDocument]::Load($reader) }
    finally { $reader.Dispose() }
    if ($document.Root.Name.LocalName -ne 'artifact-configuration' -or
        $document.Root.Name.NamespaceName -ne 'http://signpath.io/artifact-configuration/v1') {
        throw 'Expected a SignPath artifact-configuration XML document.'
    }
    return ,$document.Root
}

function Invoke-ConfigurationApi([string]$Method, [string]$Uri, [string]$Body = '') {
    $arguments = @{
        Method = $Method
        Uri = $Uri
        Headers = @{ Authorization = "Bearer $token" }
        TimeoutSec = 60
        MaximumRedirection = 0
        ErrorAction = 'Stop'
    }
    if ($Method -eq 'Post') {
        $arguments.ContentType = 'application/json; charset=utf-8'
        $arguments.Body = [Text.Encoding]::UTF8.GetBytes($Body)
    }
    try {
        if ($Uri.EndsWith('/Xml')) {
            return (Invoke-WebRequest @arguments).Content
        }
        return Invoke-RestMethod @arguments
    } catch {
        # Do not echo request headers, tokens or arbitrary server response bodies.
        $status = if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) {
            [int]$_.Exception.Response.StatusCode
        } else { 'transport error' }
        throw "SignPath configuration API failed ($Method, $status). Check the configuration slug, token and RMT project Configurator permission. Signing stopped."
    }
}

$localText = Get-Content -LiteralPath $Manifest -Raw -Encoding utf8
$localXml = Read-ConfigurationXml $localText
$projectUrl = 'https://app.signpath.io/Api/v1/{0}/Projects/{1}' -f $OrganizationId, [Uri]::EscapeDataString($ProjectSlug)
if ([string]::IsNullOrWhiteSpace($ArtifactConfigurationSlug)) {
    $project = Invoke-ConfigurationApi Get $projectUrl
    $defaults = @($project.artifactConfigurations | Where-Object { $_.isDefault })
    if ($defaults.Count -ne 1) { throw 'Expected exactly one default SignPath artifact configuration.' }
    $ArtifactConfigurationSlug = $defaults[0].slug
}
if ($ArtifactConfigurationSlug -notmatch '^[A-Za-z0-9._-]{1,100}$') {
    throw 'Invalid SignPath artifact configuration slug.'
}
$configurationUrl = $projectUrl + '/ArtifactConfigurations/' + [Uri]::EscapeDataString($ArtifactConfigurationSlug)
$remoteXml = Read-ConfigurationXml (Invoke-ConfigurationApi Get "$configurationUrl/Xml")
$changed = ![Xml.Linq.XNode]::DeepEquals($localXml, $remoteXml)
if ($changed) {
    $body = @{ artifactConfigurationXml = $localText } | ConvertTo-Json -Compress
    $null = Invoke-ConfigurationApi Post "$configurationUrl/EditXml" $body
    $remoteXml = Read-ConfigurationXml (Invoke-ConfigurationApi Get "$configurationUrl/Xml")
    if (![Xml.Linq.XNode]::DeepEquals($localXml, $remoteXml)) {
        throw 'SignPath configuration read-back differs from the repository XML. Signing stopped.'
    }
}
$result = if ($changed) { 'updated and verified' } else { 'already matches' }
Write-Host "SignPath configuration $ArtifactConfigurationSlug`: $result."
if ($env:GITHUB_OUTPUT) {
    "artifact-configuration-slug=$ArtifactConfigurationSlug" | Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8
}
if ($env:GITHUB_STEP_SUMMARY) {
    "SignPath configuration ``$ArtifactConfigurationSlug``: $result." | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding utf8
}
