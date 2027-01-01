# ==============================================================================
# RMT 多语言翻译检查与自动同步工具 (CheckTranslations.ps1)
# 
# 核心机制:
#   1. 以 AHK 源码中的实际引用 (codeKeys) 作为唯一基准 (Source of Truth)
#   2. 检查各语言包是否存在「漏翻 (Missing)」: 代码中已使用，但语言包缺失或为空
#   3. 检查各语言包是否存在「多翻 (Redundant)」: 语言包中残留，但代码中已废弃删除
#   4. 检查各语言包是否存在「重复 (Duplicate)」: 语言包内部同名 key 重复定义
#   5. 支持安全清理、末尾换行自适应补齐、Fix 后二次复验，并提供打包即时中断
#
# 参数说明:
#   .\Scripts\CheckTranslations.ps1                    # 默认检查 Lang\ 下所有语言包
#   .\Scripts\CheckTranslations.ps1 -Lang English      # 仅检查指定语言包 (Lang\English.txt)
#   .\Scripts\CheckTranslations.ps1 -Strict            # 严格模式：发现任何缺陷均退出码 1（供 PackRMT 打包调用）
#   .\Scripts\CheckTranslations.ps1 -Clean             # 自动清理废弃冗余词条与内部重复项
#   .\Scripts\CheckTranslations.ps1 -AppendMissing     # 使用 RMT 内置翻译模型自动翻译并追加漏翻词条
#   .\Scripts\CheckTranslations.ps1 -Fix               # 一键修复：清理废弃项 + 内置模型翻译补全缺漏项 + 二次复验
#   .\Scripts\CheckTranslations.ps1 -Model path.gguf   # 指定本地翻译模型路径
#   .\Scripts\CheckTranslations.ps1 -ExportMissing dir # 将各语言包的漏翻词条独立导出到指定目录
# ==============================================================================

[CmdletBinding()]
param (
    [string]$Lang = "",
    [switch]$Strict = $false,
    [switch]$Clean = $false,
    [switch]$AppendMissing = $false,
    [switch]$Fix = $false,
    [string]$Model = "",
    [string]$ExportMissing = ""
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$LangDir = Join-Path $Root "Lang"

if (-not (Test-Path $LangDir)) {
    Write-Error "未找到 Lang 目录: $LangDir"
    exit 1
}

if ($Fix) {
    $Clean = $true
    $AppendMissing = $true
}

$utf8Bom = [System.Text.UTF8Encoding]::new($true)

# ==============================================================================
# 1. 扫描 AHK 源码，构建 codeKeys（Source of Truth）
# ==============================================================================
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host " 正在提取 RMT 源码中的多语言键 (GetLang / 指令集 / 类别) " -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan

$ahkFiles = Get-ChildItem -Path $Root -Filter "*.ahk" -Recurse | Where-Object {
    $relative = $_.FullName.Substring($Root.Length)
    $relative -notmatch '[\\/](?:Test|\.git)[\\/]' -and $relative -notmatch '^[\\/]*Cache[\\/]'
}

$codeKeys = [System.Collections.Generic.HashSet[string]]::new()
$codeOrigins = @{}
$fullCodeBuilder = [System.Text.StringBuilder]::new()
$graphLabelHelpers = [System.Collections.Generic.List[object]]::new()

$getLangRegex = [regex]'GetLang(?:Key)?\s*\(\s*(["''])(.*?)\1\s*\)'
$getLangChoiceRegex = [regex]'\bGetLang\(\s*[^()\r\n]+?\?\s*(["''])([^"''\r\n]*)\1\s*:\s*(["''])([^"''\r\n]*)\3\s*\)'
# 支持跨行匹配的 GetLangArr / GetLangKeyArr
$getLangArrRegex = [regex]::new('GetLang(?:Key)?Arr\s*\(\s*\[(.*?)\]\s*\)', [System.Text.RegularExpressions.RegexOptions]::Singleline)
$itemRegex = [regex]'["''](.*?)["'']'

foreach ($file in $ahkFiles) {
    $rel = $file.FullName.Substring($Root.Length + 1)
    $content = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    [void]$fullCodeBuilder.AppendLine($content)

    # 过滤整行注释，减少无效内容干扰
    $lines = $content -split "`r?`n"
    $cleanLines = [System.Collections.Generic.List[string]]::new()
    foreach ($l in $lines) {
        $t = $l.TrimStart()
        if ($t.StartsWith(";") -or $t.StartsWith("#") -or $t -eq "") {
            continue
        }
        $cleanLines.Add($l)
    }
    $cleanContent = [string]::Join("`n", $cleanLines)

    # 共用表单组件在查翻译前移除标签末尾的冒号与空格。
    $formLabelPatterns = @(
        'CmdEditorForm\.(?:Label|Row)\([^,\r\n]+,\s*"([^"\r\n]+)"',
        'CmdEditorForm\.LabelXaml\("([^"\r\n]+)"',
        'CmdEditorForm\.Label\([^,\r\n]+,\s*[^?\r\n]+\?\s*"([^"\r\n]+)"\s*:\s*"([^"\r\n]+)"'
    )
    foreach ($pattern in $formLabelPatterns) {
        foreach ($match in [regex]::Matches($cleanContent, $pattern)) {
            foreach ($group in ($match.Groups | Select-Object -Skip 1)) {
                $val = $group.Value.TrimEnd([char[]]' ：:')
                if ($val -ne "") {
                    [void]$codeKeys.Add($val)
                    if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
                }
            }
        }
    }

    # 跟踪当前文件里传入共用表单组件的标签辅助方法。
    $helperMethods = [regex]::Matches($cleanContent, '(?ms)^    (\w+)\(([^\r\n]*)\)[^\r\n]*\{\n(.*?)^    }')
    foreach ($method in $helperMethods) {
        $labelUse = [regex]::Match($method.Groups[3].Value, 'CmdEditorForm\.(?:Label|Row)\([^,]+,\s*(label|text)\b')
        if (-not $labelUse.Success) { continue }
        $parameters = @($method.Groups[2].Value -split ',' | ForEach-Object { ($_.Trim() -split '\s+')[0] })
        $labelIndex = [Array]::IndexOf($parameters, $labelUse.Groups[1].Value)
        if ($labelIndex -lt 0) { continue }
        $pattern = '\bthis\.' + [regex]::Escape($method.Groups[1].Value) + '\((?:[^,\r\n]*,){' + $labelIndex + '}\s*"([^"\r\n]+)"'
        # 图形编辑器的辅助方法定义与调用分散在多个包含文件中。
        if ($rel -like 'Gui\MacroGraph\*') {
            $graphLabelHelpers.Add(@{ Pattern = $pattern; Origin = $rel })
            continue
        }
        $calls = $cleanContent
        foreach ($match in [regex]::Matches($calls, $pattern)) {
            $val = $match.Groups[1].Value.TrimEnd([char[]]' ：:')
            [void]$codeKeys.Add($val)
            if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
        }
    }

    # 提取 GetLang("...") / GetLangKey("...")
    foreach ($m in $getLangRegex.Matches($cleanContent)) {
        $val = $m.Groups[2].Value
        if ($val -ne "" -and $val -notmatch '^\$') {
            [void]$codeKeys.Add($val)
            if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
        }
    }

    # 提取 GetLang(条件 ? "..." : "...") 的两个显示值。
    foreach ($m in $getLangChoiceRegex.Matches($cleanContent)) {
        foreach ($group in 2, 4) {
            $val = $m.Groups[$group].Value
            if ($val -ne "") {
                [void]$codeKeys.Add($val)
                if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
            }
        }
    }

    # 提取 GetLangArr([...]) / GetLangKeyArr([...])（支持多行数组）
    foreach ($m in $getLangArrRegex.Matches($cleanContent)) {
        $arrContent = $m.Groups[1].Value
        foreach ($item in $itemRegex.Matches($arrContent)) {
            $val = $item.Groups[1].Value
            if ($val -ne "") {
                [void]$codeKeys.Add($val)
                if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
            }
        }
    }
}

# 等全部包含文件读完后，检查分散在图形编辑器其他文件中的调用。
foreach ($helper in $graphLabelHelpers) {
    foreach ($match in [regex]::Matches($fullCodeBuilder.ToString(), $helper.Pattern)) {
        $val = $match.Groups[1].Value.TrimEnd([char[]]' ：:')
        [void]$codeKeys.Add($val)
        if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $helper.Origin }
    }
}

# 提取 LangCmdKeyArr（支持多行）
$langUtilPath = Join-Path $Root "Main\Util\LangUtil.ahk"
if (Test-Path $langUtilPath) {
    $langUtilContent = [System.IO.File]::ReadAllText($langUtilPath, [System.Text.Encoding]::UTF8)
    $cmdArrRegex = [regex]::new('LangCmdKeyArr\s*:=\s*\[(.*?)\]', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if ($cmdArrRegex.IsMatch($langUtilContent)) {
        $arrStr = $cmdArrRegex.Match($langUtilContent).Groups[1].Value
        foreach ($item in $itemRegex.Matches($arrStr)) {
            $val = $item.Groups[1].Value
            if ($val -ne "") {
                [void]$codeKeys.Add($val)
                if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = "Main\Util\LangUtil.ahk" }
            }
        }
    }
}

# 提取宏类别与默认页签定义
$storagePath = Join-Path $Root "Main\Shared\MacroTableStorage.ahk"
if (Test-Path $storagePath) {
    $storageContent = [System.IO.File]::ReadAllText($storagePath, [System.Text.Encoding]::UTF8)
    $tabCatRegex = [regex]'\["[A-Za-z]+",\s*"([^"]*\p{IsCJKUnifiedIdeographs}[^"]*)"\s*[,\]]'
    foreach ($m in $tabCatRegex.Matches($storageContent)) {
        $val = $m.Groups[1].Value
        if ($val -ne "") {
            [void]$codeKeys.Add($val)
            if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = "Main\Shared\MacroTableStorage.ahk" }
        }
    }
}

# 这些界面先把文案存入映射/字段定义，再调用 GetLang(变量)。
# 按已知的显示文案定义提取，避免把控件名、配置字段也当成翻译键。
$dynamicSources = @{
    'Main\MainWindow\SettingsPage.ahk' = @(
        '(?ms)^\s*(?:summaries|optionSummaries)\s*:=\s*Map\((.*?)\)\s*$',
        '\b(?:title|l):\s*"([^"]*\p{IsCJKUnifiedIdeographs}[^"]*)"'
    )
    'Gui\MacroSettingGui.ahk' = @(
        '\btitle:\s*"([^"\r\n]+)"',
        '(?m)^\s*static CueNames := \[(.*?)\]'
    )
    'Gui\BrowserGui.ahk' = @(
        '(?ms)^\s*(?:hints|limits|labels)\s*:=\s*Map\((.*?)\)\s*$',
        '\._(?:Row|Field)\(\s*\w+\s*,\s*"([^"]+)"',
        '(?ms)^\s*tip := (?:field|name)\b(.*?)(?=^\s*(?:outputRow|row) :=)',
        'kind == "state" \? "([^"]+)" : "([^"]+)"',
        'action == "元素位置/宽高" \? "([^"]+)"',
        'state \? "([^"]+)" : "([^"]+)"',
        '(?ms)^\s*prompt := sourceWindow(.*?)(?=^\s*if \(!RmtDialog)',
        'CursorOutputTip\.Show\([^\r\n]*,\s*"([^"]+)"\)'
    )
    'Gui\ClassifierCommandGui.ahk' = @(
        '(?ms)^\s*(?:stateLabels|kinds)\s*:=\s*Map\((.*?)\)\s*$',
        '\._(?:Row|Field|Variable)\(\s*\w+\s*,\s*"([^"]+)"',
        'state \? "([^"]+)" : "([^"]+)"'
    )
    'Main\Util\BrowserActions.ahk' = @(
        '(?m)^\s*static (?:PointModes|OpenModes|BrowserTypes|CurrentTabActions|TabMatchModes|CloseTabMatchModes|TabCloseModes) := \[(.*?)\]',
        '(?ms)^\s*static Groups := \[(.*?)^\s*\]'
    )
    'Main\Util\BrowserPageInfo.ahk' = @(
        '(?m)^\s*static (?:Sources|Fields) := \[(.*?)\]'
    )
}
foreach ($rel in $dynamicSources.Keys) {
    $path = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $content = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    foreach ($pattern in $dynamicSources[$rel]) {
        foreach ($match in [regex]::Matches($content, $pattern)) {
            $block = $match.Groups[1].Value
            $values = if ($pattern.Contains('Map\(') -or $pattern.Contains('tip :=') -or $pattern.Contains('prompt :=') -or $pattern.Contains('static ')) {
                @($itemRegex.Matches($block) | ForEach-Object { $_.Groups[1].Value })
            } else { @($match.Groups | Select-Object -Skip 1 | ForEach-Object { $_.Value }) }
            foreach ($val in $values) {
                if ($val -match '\p{IsCJKUnifiedIdeographs}') {
                    [void]$codeKeys.Add($val)
                    if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
                }
            }
        }
    }
    if ($rel -eq 'Gui\BrowserGui.ahk') {
        # 输出行直接传给共用标签组件，使用不带冒号的键。
        $labelPatterns = @(
            '(?m)^\s*labels := action == "元素信息" \? (.*)$',
            '(?m)^\s*for field in (\[.*\]) \{'
        )
        foreach ($pattern in $labelPatterns) {
            foreach ($match in [regex]::Matches($content, $pattern)) {
                foreach ($item in $itemRegex.Matches($match.Groups[1].Value)) {
                    $val = $item.Groups[1].Value.TrimEnd([char[]]' ：:')
                    [void]$codeKeys.Add($val)
                    if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
                }
            }
        }
    }
}

# 标签图标组件列出了运行时会切换到的完整标签。
$uiUtilPath = Join-Path $Root 'Main\UIUtil.ahk'
if (Test-Path $uiUtilPath) {
    $uiContent = [System.IO.File]::ReadAllText($uiUtilPath, [System.Text.Encoding]::UTF8)
    $variantStart = $uiContent.IndexOf('    _IconVariants(name)')
    if ($variantStart -ge 0) {
        $variants = $uiContent.Substring($variantStart)
        foreach ($match in [regex]::Matches($variants, 'return \[(.*?)\]')) {
            foreach ($item in $itemRegex.Matches($match.Groups[1].Value)) {
                [void]$codeKeys.Add($item.Groups[1].Value)
            }
        }
        foreach ($match in [regex]::Matches($variants, 'for field in \[(.*?)\]')) {
            foreach ($item in $itemRegex.Matches($match.Groups[1].Value)) {
                foreach ($suffix in '', '变量') {
                    [void]$codeKeys.Add($item.Groups[1].Value + $suffix)
                }
            }
        }
    }
}

# Excel DLL 异常通过 ExcelUtil.ahk 的 GetLang(line) 和 GetLang(accessError) 翻译。
$excelSources = "ExcelEditor.cs", "ExcelElevation.cs", "ExcelWorkbookLookup.cs"
foreach ($name in $excelSources) {
    $rel = "Plugins\RMT\$name"
    $path = Join-Path $Root $rel
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $content = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
    $errorRegex = [regex]'(?:throw\s+new\s+\w+Exception\s*\(\s*|\bconst\s+string\s+AccessDenied\s*=\s*)"([^"\r\n]*\p{IsCJKUnifiedIdeographs}[^"\r\n]*)"'
    foreach ($m in $errorRegex.Matches($content)) {
        $val = $m.Groups[1].Value
        [void]$codeKeys.Add($val)
        if (-not $codeOrigins.ContainsKey($val)) { $codeOrigins[$val] = $rel }
    }
}

$fullCodeString = $fullCodeBuilder.ToString()
Write-Host "扫描完成: 共在 $($ahkFiles.Count) 个源码文件中提取出 $($codeKeys.Count) 个有效多语言词条`n" -ForegroundColor Gray

# ==============================================================================
# 2. 解析语言包辅助函数
# ==============================================================================
function Analyze-LangFile([string]$filePath) {
    $rawLines = Get-Content $filePath -Encoding UTF8
    $langDict = [ordered]@{}
    $langKeys = [System.Collections.Generic.List[string]]::new()
    $duplicateKeys = [System.Collections.Generic.List[string]]::new()
    $seenKeys = [System.Collections.Generic.HashSet[string]]::new()

    foreach ($line in $rawLines) {
        $trimmed = $line.Trim()
        if ($trimmed -eq "") { continue }

        $k = $null
        $v = $null

        # 与 LangKeysInit 一致：首个未转义的等号分隔键和值。
        $eq = [regex]::Match($line, '(?<!\\)=')
        if ($eq.Success -and $eq.Index -gt 0) {
            $k = $line.Substring(0, $eq.Index).Replace('\=', '=')
            $v = $line.Substring($eq.Index + 1).Trim()
        }

        if ($k -ne $null -and $k -ne "") {
            $lookupKey = if ($codeKeys.Contains($k)) { $k } else { $k.Trim() }

            if ($seenKeys.Contains($lookupKey)) {
                $duplicateKeys.Add($lookupKey)
            } else {
                [void]$seenKeys.Add($lookupKey)
                $langDict[$lookupKey] = $v
                $langKeys.Add($lookupKey)
            }
        }
    }

    # 漏翻检查
    $missingList = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $codeKeys) {
        $lookupKey = if ($langDict.Contains($k)) { $k } elseif ($langDict.Contains($k.Trim())) { $k.Trim() } else { $null }
        if ($null -eq $lookupKey -or [string]::IsNullOrWhiteSpace($langDict[$lookupKey])) {
            $missingList.Add($k)
        }
    }

    # 多翻检查：既不在 codeKeys 中，且在全文源码中也无任何直接出现
    $redundantList = [System.Collections.Generic.List[string]]::new()
    foreach ($k in $langKeys) {
        if (-not $codeKeys.Contains($k) -and -not $codeKeys.Contains($k.Trim()) -and -not $fullCodeString.Contains($k)) {
            $redundantList.Add($k)
        }
    }

    # 唯有 漏翻=0、多翻=0 且 重复=0 视为完全通过
    $isPass = ($missingList.Count -eq 0 -and $redundantList.Count -eq 0 -and $duplicateKeys.Count -eq 0)

    return [pscustomobject]@{
        RawLines = $rawLines
        LangDict = $langDict
        LangKeys = $langKeys
        Duplicates = $duplicateKeys
        Missing = $missingList
        Redundant = $redundantList
        Pass = $isPass
    }
}

# ==============================================================================
# 3. 收集待检查的语言包
# ==============================================================================
$targetFiles = @()
if ($Lang -ne "") {
    $langFileName = if ($Lang.EndsWith(".txt")) { $Lang } else { "$Lang.txt" }
    $langFilePath = Join-Path $LangDir $langFileName
    if (-not (Test-Path $langFilePath)) {
        Write-Error "找不到语言文件: $langFilePath"
        exit 1
    }
    $targetFiles = @(Get-Item $langFilePath)
} else {
    $targetFiles = @(Get-ChildItem -Path $LangDir -Filter "*.txt" |
        Where-Object { $_.BaseName -ne "简中" -and $_.BaseName -ne "中文" } |
        Sort-Object Name)
}

if ($targetFiles.Count -eq 0) {
    Write-Host "Lang\ 目录下未找到任何外语语言包文件（仅内置简中）。`n" -ForegroundColor Yellow
    exit 0
}

Write-Host "待检查语言包列表: $(($targetFiles | ForEach-Object { $_.Name }) -join ', ')`n" -ForegroundColor DarkCyan

$summaryList = [System.Collections.Generic.List[object]]::new()

# ==============================================================================
# 3.5 RMT 内置翻译模型（Plugins\Translate\x64\TranslateDll.dll）封装
# ==============================================================================
$script:TranslatorReady = $false
$script:TranslatorInitTried = $false

function Initialize-RmtTranslator {
    if ($script:TranslatorInitTried) {
        return $script:TranslatorReady
    }
    $script:TranslatorInitTried = $true

    if (-not [Environment]::Is64BitProcess) {
        Write-Host "  [失败] 内置翻译组件仅支持 64 位进程，无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    $pluginDir = Join-Path $Root "Plugins\Translate"
    $dllPath = Join-Path $pluginDir "x64\TranslateDll.dll"
    if (-not (Test-Path -LiteralPath $dllPath)) {
        Write-Host "  [失败] 未找到内置翻译组件: $dllPath，无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    $modelPath = $Model
    if ([string]::IsNullOrWhiteSpace($modelPath)) {
        $modelDir = Join-Path $pluginDir "models"
        $defaultModel = Join-Path $modelDir "Index-Translate-2B.Q4_K_M.gguf"
        if (Test-Path -LiteralPath $defaultModel) {
            $modelPath = $defaultModel
        } elseif (Test-Path -LiteralPath $modelDir) {
            $found = Get-ChildItem -LiteralPath $modelDir -Filter "*.gguf" -File | Sort-Object Length | Select-Object -First 1
            if ($found) { $modelPath = $found.FullName }
        }
    }

    if ([string]::IsNullOrWhiteSpace($modelPath) -or -not (Test-Path -LiteralPath $modelPath)) {
        Write-Host "  [失败] 未找到本地翻译模型（Plugins\Translate\models\*.gguf），无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    if (-not ("RmtTranslateNative" -as [type])) {
        $cs = @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class RmtTranslateNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct TranslateOptions {
        public int structSize;
        public int nCtx;
        public int nThreads;
        public int maxTokens;
        public int nBatch;
        public int nGpuLayers;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct TranslateStats {
        public int promptTokens;
        public int outputTokens;
        public int elapsedMs;
        public int truncated;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadLibraryExW(string lpLibFileName, IntPtr hFile, uint dwFlags);

    [DllImport("TranslateDll.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern int Translate_ApiVersion();

    [DllImport("TranslateDll.dll", CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode)]
    public static extern int Translate_Load(string ggufPath, ref TranslateOptions opt);

    [DllImport("TranslateDll.dll", CallingConvention = CallingConvention.Cdecl)]
    public static extern void Translate_Unload();

    [DllImport("TranslateDll.dll", CallingConvention = CallingConvention.Cdecl, CharSet = CharSet.Unicode)]
    public static extern int Translate_Run(
        string text,
        string target,
        IntPtr glossaryItems,
        int glossaryCount,
        int timeoutMs,
        [Out] StringBuilder outBuf,
        int outChars,
        ref TranslateStats stats);

    [DllImport("TranslateDll.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int Translate_LastError(byte[] buf, int bufSize);

    public static bool LoadDll(string dllPath) {
        return LoadLibraryExW(dllPath, IntPtr.Zero, 0x8) != IntPtr.Zero;
    }

    public static string LastError() {
        byte[] buf = new byte[1024];
        int n = Translate_LastError(buf, buf.Length);
        return n > 0 ? Encoding.UTF8.GetString(buf, 0, n) : "";
    }
}
'@
        Add-Type -TypeDefinition $cs -Language CSharp
    }

    if (-not [RmtTranslateNative]::LoadDll($dllPath)) {
        Write-Host "  [失败] 加载内置翻译组件失败: $dllPath，无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    $apiVer = [RmtTranslateNative]::Translate_ApiVersion()
    if ($apiVer -ne 3) {
        Write-Host "  [失败] 内置翻译组件 ABI 版本不匹配 (实际: $apiVer, 期望: 3)，无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    Write-Host "  正在加载 RMT 内置翻译模型: $(Split-Path -Leaf $modelPath) ..." -ForegroundColor Cyan
    $opt = New-Object RmtTranslateNative+TranslateOptions
    $opt.structSize = 24
    $opt.nCtx = 2048
    $opt.nThreads = 0
    $opt.maxTokens = 512
    $opt.nBatch = 512
    $opt.nGpuLayers = -1

    if ([RmtTranslateNative]::Translate_Load($modelPath, [ref]$opt) -ne 1) {
        $err = [RmtTranslateNative]::LastError()
        Write-Host "  [失败] 加载翻译模型失败: $err，无法翻译漏翻词条。" -ForegroundColor Red
        return $false
    }

    $script:TranslatorReady = $true
    Write-Host "  [OK] 内置翻译模型已就绪。" -ForegroundColor Green
    return $true
}

function Invoke-RmtTranslate([string]$text, [string]$target) {
    $outChars = 8192
    $outBuf = [System.Text.StringBuilder]::new($outChars)
    $stats = New-Object RmtTranslateNative+TranslateStats
    $r = [RmtTranslateNative]::Translate_Run($text, $target, [IntPtr]::Zero, 0, 30000, $outBuf, $outChars, [ref]$stats)
    if ($r -eq 1) {
        $translated = $outBuf.ToString() -replace '\r?\n', ' '
        $translated = $translated.Trim()
        if ($translated -ne "") {
            return $translated
        }
    }
    return $null
}

# ==============================================================================
# 4. 逐个语言包检查并执行修复（若启用）
# ==============================================================================
try {
foreach ($file in $targetFiles) {
    Write-Host "--------------------------------------------------------" -ForegroundColor DarkCyan
    Write-Host "正在检查语言包: $($file.Name)" -ForegroundColor Cyan
    Write-Host "--------------------------------------------------------" -ForegroundColor DarkCyan

    $result = Analyze-LangFile $file.FullName

    Write-Host "  词条数: $($result.LangKeys.Count)" -ForegroundColor Gray
    
    if ($result.Missing.Count -eq 0) {
        Write-Host "  [OK] 漏翻: 0 项" -ForegroundColor Green
    } else {
        Write-Host "  [FAIL] 漏翻: $($result.Missing.Count) 项 (代码中有使用，但语言包缺少翻译)" -ForegroundColor Red
    }

    if ($result.Redundant.Count -eq 0) {
        Write-Host "  [OK] 废弃: 0 项" -ForegroundColor Green
    } else {
        Write-Host "  [FAIL] 废弃: $($result.Redundant.Count) 项 (语言包中残留，但在代码中已完全废弃)" -ForegroundColor Yellow
    }

    if ($result.Duplicates.Count -eq 0) {
        Write-Host "  [OK] 重复: 0 项" -ForegroundColor Green
    } else {
        Write-Host "  [FAIL] 重复: $($result.Duplicates.Count) 项 (同名 key 重复定义)" -ForegroundColor Yellow
    }

    # 导出漏翻词条（每个语言独立命名，避免相互覆盖）
    if ($ExportMissing -ne "" -and $result.Missing.Count -gt 0) {
        $exportDir = $ExportMissing
        if (-not (Test-Path $exportDir)) {
            New-Item -ItemType Directory -Path $exportDir -Force | Out-Null
        }
        $exportFileName = "Missing_$($file.BaseName).txt"
        $exportPath = Join-Path $exportDir $exportFileName
        $missingLines = $result.Missing | ForEach-Object { "$_=$($codeOrigins[$_])" }
        [System.IO.File]::WriteAllLines($exportPath, $missingLines, $utf8Bom)
        Write-Host "  已导出漏翻词条至: $exportPath" -ForegroundColor Cyan
    }

    # 打印前 10 项漏翻样例
    if ($result.Missing.Count -gt 0) {
        Write-Host "`n  [漏翻样例 (前 10 项)]:" -ForegroundColor Red
        for ($i = 0; $i -lt [Math]::Min(10, $result.Missing.Count); $i++) {
            $k = $result.Missing[$i]
            Write-Host "    $($i + 1). '$k'  (位置: $($codeOrigins[$k]))" -ForegroundColor DarkRed
        }
        if ($result.Missing.Count -gt 10) {
            Write-Host "    ... 还有 $($result.Missing.Count - 10) 项未列出" -ForegroundColor DarkGray
        }
    }

    # 打印前 10 项多翻样例
    if ($result.Redundant.Count -gt 0) {
        Write-Host "`n  [多翻/废弃样例 (前 10 项)]:" -ForegroundColor Yellow
        for ($i = 0; $i -lt [Math]::Min(10, $result.Redundant.Count); $i++) {
            $k = $result.Redundant[$i]
            Write-Host "    $($i + 1). '$k' = '$($result.LangDict[$k])'" -ForegroundColor DarkYellow
        }
        if ($result.Redundant.Count -gt 10) {
            Write-Host "    ... 还有 $($result.Redundant.Count - 10) 项未列出" -ForegroundColor DarkGray
        }
    }

    # ==============================================================================
    # 5. 执行自动修复逻辑（Clean / AppendMissing / Fix）
    # ==============================================================================
    $fileModified = $false

    if ($Clean -and ($result.Redundant.Count -gt 0 -or $result.Duplicates.Count -gt 0)) {
        Write-Host "`n  正在清理 $($file.Name) 中的废弃项 ($($result.Redundant.Count)) 与重复项 ($($result.Duplicates.Count))..." -ForegroundColor Cyan
        $redundantSet = [System.Collections.Generic.HashSet[string]]::new($result.Redundant)
        $cleanedKeys = [System.Collections.Generic.HashSet[string]]::new()
        $newLines = [System.Collections.Generic.List[string]]::new()

        foreach ($line in $result.RawLines) {
            $trimmed = $line.Trim()
            $eq = [regex]::Match($trimmed, '(?<!\\)=')
            $eqPos = if ($eq.Success) { $eq.Index } else { -1 }
            if ($eqPos -gt 0) {
                $k = $trimmed.Substring(0, $eqPos).Replace('\=', '=').Trim()
                # 剔除废弃项
                if ($redundantSet.Contains($k)) {
                    continue
                }
                # 剔除重复定义（保留首见项）
                if ($cleanedKeys.Contains($k)) {
                    continue
                }
                [void]$cleanedKeys.Add($k)
            }
            $newLines.Add($line)
        }

        # 安全写入：先写临时文件再原子替换
        $tempFile = "$($file.FullName).tmp"
        [System.IO.File]::WriteAllLines($tempFile, $newLines, $utf8Bom)
        Move-Item -Path $tempFile -Destination $file.FullName -Force
        $fileModified = $true
        Write-Host "  [OK] $($file.Name) 废弃词条与重复项清理完毕！" -ForegroundColor Green
    }

    if ($AppendMissing -and $result.Missing.Count -gt 0) {
        if (-not (Initialize-RmtTranslator)) {
            Write-Host "`n  [跳过] 内置翻译模型不可用，未向 $($file.Name) 追加原文占位词条。" -ForegroundColor Yellow
        } else {
            $targetLang = $file.BaseName
            Write-Host "`n  正在使用 RMT 内置翻译模型为 $($file.Name) ($targetLang) 翻译 $($result.Missing.Count) 个漏翻词条..." -ForegroundColor Cyan

            $appendLines = [System.Collections.Generic.List[string]]::new()
            $translatedCount = 0
            $failedTranslateCount = 0
            for ($idx = 0; $idx -lt $result.Missing.Count; $idx++) {
                $k = $result.Missing[$idx]
                $translated = Invoke-RmtTranslate $k $targetLang
                if ($null -ne $translated) {
                    $escapedKey = $k.Replace('=', '\=')
                    $appendLines.Add("$escapedKey=$translated")
                    $translatedCount++
                } else {
                    $failedTranslateCount++
                    Write-Host "    [跳过] 翻译失败，未写入原文: '$k'" -ForegroundColor DarkYellow
                }
                if (($idx + 1) % 20 -eq 0 -or ($idx + 1) -eq $result.Missing.Count) {
                    Write-Host "    进度: $($idx + 1)/$($result.Missing.Count) (成功 $translatedCount, 失败 $failedTranslateCount)" -ForegroundColor DarkGray
                }
            }

            if ($appendLines.Count -gt 0) {
                # 检查现有文件末尾是否已有换行，若无则先追加换行避免粘连
                $currentBytes = [System.IO.File]::ReadAllBytes($file.FullName)
                if ($currentBytes.Length -gt 0) {
                    $lastByte = $currentBytes[$currentBytes.Length - 1]
                    if ($lastByte -ne 10 -and $lastByte -ne 13) {
                        [System.IO.File]::AppendAllText($file.FullName, "`r`n", $utf8Bom)
                    }
                }
                [System.IO.File]::AppendAllLines($file.FullName, $appendLines, $utf8Bom)
                $fileModified = $true
                Write-Host "  [OK] $($file.Name) 已追加 $translatedCount 个翻译词条。" -ForegroundColor Green
            }
            if ($failedTranslateCount -gt 0) {
                Write-Host "  [警告] $($file.Name) 有 $failedTranslateCount 个词条翻译失败，已保留为漏翻状态。" -ForegroundColor Yellow
            }
        }
    }

    # 若执行过修改，重新读取并二次验证，确保报告反映真实最终状态
    if ($fileModified) {
        Write-Host "  正在对 $($file.Name) 重新进行复检确认..." -ForegroundColor Gray
        $result = Analyze-LangFile $file.FullName
        Write-Host "  [复检结果] 词条数: $($result.LangKeys.Count) | 漏翻: $($result.Missing.Count) | 多翻: $($result.Redundant.Count) | 重复: $($result.Duplicates.Count)" -ForegroundColor $(if ($result.Pass) { "Green" } else { "Yellow" })
    }

    $summaryList.Add([pscustomobject]@{
        File = $file.Name
        TotalKeys = $result.LangKeys.Count
        Missing = $result.Missing.Count
        Redundant = $result.Redundant.Count
        Duplicates = $result.Duplicates.Count
        Pass = $result.Pass
    })

    Write-Host ""
}
} finally {
    if ($script:TranslatorReady) {
        [RmtTranslateNative]::Translate_Unload()
        $script:TranslatorReady = $false
    }
}

# ==============================================================================
# 6. 最终汇总报告与退出状态
# ==============================================================================
Write-Host "========================================================" -ForegroundColor DarkCyan
Write-Host " 多语言翻译检查汇总报告 " -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor DarkCyan

$failedCount = 0
foreach ($item in $summaryList) {
    if (-not $item.Pass) { $failedCount++ }
    $statusColor = if ($item.Pass) { "Green" } else { "Red" }
    $statusText = if ($item.Pass) { "[通过]" } else { "[未通过]" }
    Write-Host "  $statusText $($item.File.PadRight(18)) 词条数: $($item.TotalKeys.ToString().PadRight(6)) 漏翻: $($item.Missing.ToString().PadRight(5)) 多翻: $($item.Redundant.ToString().PadRight(5)) 重复: $($item.Duplicates)" -ForegroundColor $statusColor
}
Write-Host ""

if ($failedCount -gt 0) {
    if ($Strict) {
        Write-Host "--------------------------------------------------------" -ForegroundColor Red
        Write-Host " [打包错误] 有 $failedCount 个语言包未通过完整性检查，打包已被即时中断！" -ForegroundColor Red
        Write-Host " 提示: 请先运行 .\Scripts\CheckTranslations.ps1 查看详细未翻译词条，" -ForegroundColor Red
        Write-Host "       或运行 .\Scripts\CheckTranslations.ps1 -Fix 清理废弃/重复项，并调用 RMT 内置翻译模型补全漏翻词条。" -ForegroundColor Red
        Write-Host "--------------------------------------------------------`n" -ForegroundColor Red
        $global:LASTEXITCODE = 1
        exit 1
    } else {
        Write-Host "提示: 存在语言包未通过检查。运行 .\Scripts\CheckTranslations.ps1 -Fix 可清理废弃/重复项，并调用 RMT 内置翻译模型补全漏翻词条。`n" -ForegroundColor Yellow
        $global:LASTEXITCODE = 1
        exit 1
    }
} else {
    Write-Host "恭喜！所有 $($targetFiles.Count) 个语言包均已通过完整性校验（无漏翻、无多翻、无重复）。`n" -ForegroundColor Green
    $global:LASTEXITCODE = 0
    exit 0
}
