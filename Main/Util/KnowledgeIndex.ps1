# Windows PowerShell 5.1. Input files stay local. No network or model calls.
param([Parameter(Mandatory)][string]$IndexPath, [switch]$Rebuild)
$ErrorActionPreference = 'Stop'
$IndexPath = [IO.Path]::GetFullPath($IndexPath)
$root = Split-Path -LiteralPath $IndexPath
$cache = Join-Path $root '.rmt-index'
$utf8 = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Write-IndexText($Path, $Text) {
    if ([IO.File]::Exists($Path) -and [IO.File]::ReadAllText($Path) -ceq $Text) { return }
    $tempPath = "$Path.$PID.tmp"
    [IO.File]::WriteAllText($tempPath, $Text, $utf8)
    if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tempPath, $Path, [NullString]::Value) }
    else { [IO.File]::Move($tempPath, $Path) }
}

function Get-SourceFiles($Directory) {
    foreach ($item in Get-ChildItem -LiteralPath $Directory -Force) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($item.FullName -eq $cache -or $item.FullName -eq $IndexPath -or $item.Name -like '~$*') { continue }
        if ($item.PSIsContainer) { Get-SourceFiles $item.FullName }
        elseif ($item.Extension -match '^\.(md|txt|csv|tsv|png|jpe?g|docx?|xlsx?|pptx?|xlsm|docm|pptm)$') { $item }
    }
}

function Read-OfficePart($Entry) {
    if (!$Entry -or $Entry.Length -gt 64MB) { throw 'Missing or oversized Office XML part' }
    $settings = [Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = 'Prohibit'
    $settings.XmlResolver = $null
    $settings.CloseInput = $true
    $reader = [Xml.XmlReader]::Create($Entry.Open(), $settings)
    try {
        $doc = [Xml.XmlDocument]::new()
        $doc.XmlResolver = $null
        $doc.Load($reader)
        return $doc
    } finally { $reader.Dispose() }
}

function Read-OfficeText($File) {
    $zip = [IO.Compression.ZipFile]::OpenRead($File.FullName)
    try {
        if ($File.Extension -like '.xls*') {
            $strings = @()
            $part = $zip.GetEntry('xl/sharedStrings.xml')
            if ($part) {
                $shared = Read-OfficePart $part
                $strings = @(foreach ($si in $shared.SelectNodes("//*[local-name()='si']")) { $si.InnerText })
            }
            $book = Read-OfficePart $zip.GetEntry('xl/workbook.xml')
            $rels = Read-OfficePart $zip.GetEntry('xl/_rels/workbook.xml.rels')
            foreach ($sheet in $book.SelectNodes("//*[local-name()='sheet']")) {
                $id = $sheet.SelectSingleNode("@*[local-name()='id']").Value
                $rel = $rels.DocumentElement.ChildNodes | Where-Object { $_.Id -eq $id } | Select-Object -First 1
                if (!$rel -or $rel.TargetMode -eq 'External' -or $rel.Target -notmatch 'worksheets/') { continue }
                $target = ([Uri]::new([Uri]'file:///xl/workbook.xml', [string]$rel.Target)).AbsolutePath.TrimStart('/')
                $xml = Read-OfficePart $zip.GetEntry($target)
                "## $($sheet.name)"
                foreach ($row in $xml.SelectNodes("//*[local-name()='row']")) {
                    $values = foreach ($cell in $row.SelectNodes("*[local-name()='c']")) {
                        $v = $cell.SelectSingleNode("*[local-name()='v']").InnerText
                        if ($cell.t -eq 's') { $v = $strings[[int]$v] }
                        elseif ($cell.t -eq 'inlineStr') { $v = $cell.is.InnerText }
                        elseif ($null -eq $v -and $cell.f) { $v = '=' + $cell.f }
                        if ($null -ne $v) { "$($cell.r)=$v" }
                    }
                    $values -join ' | '
                }
            }
        } else {
            $parts = $zip.Entries | Where-Object {
                $_.FullName -match '^(word/(document|header\d+|footer\d+|footnotes)|ppt/(slides/slide|notesSlides/notesSlide)\d+)\.xml$'
            } | Sort-Object { [int]([regex]::Match($_.Name,'\d+').Value) }
            foreach ($part in $parts) {
                $xml = Read-OfficePart $part
                "## $($part.Name)"
                foreach ($para in $xml.SelectNodes("//*[local-name()='p']")) {
                    ($para.SelectNodes(".//*[local-name()='t']") | ForEach-Object { $_.InnerText }) -join ''
                }
            }
        }
    } finally { $zip.Dispose() }
}

# Binary Office formats require the corresponding installed desktop application.
function Read-LegacyOffice($File) {
    $kind = @{'.doc'='Word';'.xls'='Excel';'.ppt'='PowerPoint'}[$File.Extension]
    $app = New-Object -ComObject "$kind.Application"
    $document = $null
    try {
        $previousSecurity = $app.AutomationSecurity
        $app.AutomationSecurity = 3
        switch ($kind) {
            Word {
                $app.DisplayAlerts = 0
                $previousLinks = $app.Options.UpdateLinksAtOpen
                $app.Options.UpdateLinksAtOpen = $false
                $document = $app.Documents.Open($File.FullName, $false, $true, $false)
                $document.Content.Text
            }
            Excel {
                $app.DisplayAlerts = $false
                $document = $app.Workbooks.Open($File.FullName, 0, $true)
                foreach ($sheet in $document.Worksheets) {
                    "## $($sheet.Name)"
                    foreach ($row in $sheet.UsedRange.Rows) {
                        ($row.Cells | ForEach-Object { $_.Text }) -join ' | '
                    }
                }
            }
            PowerPoint {
                $document = $app.Presentations.Open($File.FullName, -1, 0, 0)
                foreach ($slide in $document.Slides) {
                    "## $($slide.SlideIndex)"
                    foreach ($shape in $slide.Shapes) {
                        if ($shape.HasTextFrame) { $shape.TextFrame.TextRange.Text }
                    }
                }
            }
        }
    } finally {
        if ($document) {
            if ($kind -eq 'PowerPoint') { $document.Close() } else { $document.Close($false) }
        }
        if ($kind -eq 'Word' -and $null -ne $previousLinks) { $app.Options.UpdateLinksAtOpen = $previousLinks }
        if ($null -ne $previousSecurity) { $app.AutomationSecurity = $previousSecurity }
        if ($kind -ne 'PowerPoint') { $app.Quit() }
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($app)
    }
}

function Wait-WindowsOperation($Operation, [Type]$ResultType) {
    $method = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    } | Select-Object -First 1
    $task = $method.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    if (!$task.Wait(30000)) { throw 'OCR timed out' }
    $task.Result
}

function Read-Picture($File) {
    Add-Type -AssemblyName System.Drawing
    $source = [Drawing.Image]::FromFile($File.FullName)
    try {
        $sample = [Drawing.Bitmap]::new($source, 32, 32)
        try {
            $colors = foreach ($x in 0..31) {
                foreach ($y in 0..31) {
                    $pixel = $sample.GetPixel($x,$y)
                    if ($pixel.A -gt 128) { '#{0:X2}{1:X2}{2:X2}' -f $pixel.R,$pixel.G,$pixel.B }
                }
            }
            'Palette: ' + (($colors | Group-Object | Sort-Object Count -Descending | Select-Object -First 4 -ExpandProperty Name) -join ', ')
        } finally { $sample.Dispose() }
    } finally { $source.Dispose() }
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
    $null = [Windows.Storage.Streams.IRandomAccessStreamWithContentType,Windows.Storage.Streams,ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
    $null = [Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
    $null = [Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
    $null = [Windows.Media.Ocr.OcrResult,Windows.Foundation,ContentType=WindowsRuntime]
    $image = Wait-WindowsOperation ([Windows.Storage.StorageFile]::GetFileFromPathAsync($File.FullName)) ([Windows.Storage.StorageFile])
    $stream = Wait-WindowsOperation ($image.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
    $bitmap = $null
    try {
        $decoder = Wait-WindowsOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        "$($decoder.PixelWidth) x $($decoder.PixelHeight) px"
        $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
        if (!$engine) { throw 'Windows OCR language unavailable' }
        $scale = [Windows.Media.Ocr.OcrEngine]::MaxImageDimension / [Math]::Max($decoder.PixelWidth, $decoder.PixelHeight)
        if ($scale -lt 1) {
            $transform = [Windows.Graphics.Imaging.BitmapTransform,Windows.Graphics.Imaging,ContentType=WindowsRuntime]::new()
            $transform.ScaledWidth = [Math]::Max(1, [int]($decoder.PixelWidth * $scale))
            $transform.ScaledHeight = [Math]::Max(1, [int]($decoder.PixelHeight * $scale))
            $decode = $decoder.GetSoftwareBitmapAsync([Windows.Graphics.Imaging.BitmapPixelFormat]::Bgra8,
                [Windows.Graphics.Imaging.BitmapAlphaMode]::Premultiplied, $transform,
                [Windows.Graphics.Imaging.ExifOrientationMode]::RespectExifOrientation,
                [Windows.Graphics.Imaging.ColorManagementMode]::ColorManageToSRgb)
        } else { $decode = $decoder.GetSoftwareBitmapAsync() }
        $bitmap = Wait-WindowsOperation $decode ([Windows.Graphics.Imaging.SoftwareBitmap])
        $result = Wait-WindowsOperation ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
        "## OCR ($($engine.RecognizerLanguage.LanguageTag))"
        foreach ($line in $result.Lines) { $line.Text }
        if (!$result.Lines.Count) { 'No text recognized' }
    } finally {
        if ($bitmap) { $bitmap.Dispose() }
        $stream.Dispose()
    }
}

function Get-DocumentText($File) {
    switch -Regex ($File.Extension) {
        '^\.(xlsx|xlsm|pptx|pptm|docx|docm)$' { Read-OfficeText $File }
        '^\.(xls|ppt|doc)$' { Read-LegacyOffice $File }
        '^\.(png|jpe?g)$' { Read-Picture $File }
        default {
            try { [IO.File]::ReadAllText($File.FullName, [Text.UTF8Encoding]::new($false,$true)) }
            catch { [IO.File]::ReadAllText($File.FullName, [Text.Encoding]::Default) }
        }
    }
}

if ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Invalid root' }
[void][IO.Directory]::CreateDirectory($cache)
if ((Get-Item -LiteralPath $cache -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Invalid cache' }
$sha = [Security.Cryptography.SHA256]::Create()
$index = [Collections.Generic.List[string]]::new()
$title = '# ' + [IO.Path]::GetFileNameWithoutExtension($IndexPath)
$live = @{}
foreach ($file in Get-SourceFiles $root | Sort-Object FullName) {
    $relative = $file.FullName.Substring($root.Length + 1)
    $key = 'v3|' + $relative + '|' + $file.Length + '|' + $file.LastWriteTimeUtc.Ticks
    $hash = [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($key))).Replace('-','')
    $outFile = Join-Path $cache "$hash.md"
    try {
        if ($Rebuild -or ![IO.File]::Exists($outFile)) {
            $body = (Get-DocumentText $file) -join "`n"
            if ([string]::IsNullOrWhiteSpace($body)) { throw 'No readable text' }
            Write-IndexText $outFile "# $relative`n`n$body"
        }
        $live[$hash] = $true
        $index.Add("- [$relative](.rmt-index/$hash.md) $($file.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))")
    } catch {
        $index.Add("- $relative | ERROR | $($_.Exception.Message -replace '[\r\n]+',' ')")
    }
}
# Rebuild the visible list on demand. A notification caused by our own write must settle.
$body = ($index -join "`n") + "`n"
$existing = if ([IO.File]::Exists($IndexPath)) { [IO.File]::ReadAllText($IndexPath) } else { '' }
$previous = $existing -split "`n`n", 2
if ($Rebuild -or $previous.Count -ne 2 -or !$previous[0].StartsWith("$title  ") -or $previous[1] -cne $body) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Write-IndexText $IndexPath "$title  $stamp`n`n$body"
    if ($Rebuild) { [IO.File]::SetLastWriteTimeUtc($IndexPath, [DateTime]::UtcNow) }
}
foreach ($old in Get-ChildItem -LiteralPath $cache -File -Filter '*.md') {
    if ($old.BaseName -match '^[A-F0-9]{64}$' -and !$live.ContainsKey($old.BaseName)) {
        Remove-Item -LiteralPath $old.FullName
    }
}
