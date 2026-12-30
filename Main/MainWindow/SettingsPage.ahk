
    ; 主题选项展示主色、浅主色、背景、输入背景与文字，保持各方案可直接比较。
    _ThemePreviewKeys() {
        return ["Theme_Color01", "Theme_Color03", "Theme_Color06", "Theme_Color07", "Theme_Color10"]
    }

    ; 同一设置页的所有主题共用 XAML 名称范围，按列表序号区分各套色块。
    _ThemePreviewName(themeIndex, slot) => "ThemeCustomPreview_" themeIndex "_" slot

    _ThemeOptionXaml(label, colors, userThemeIndex := 0) {
        label := this._XmlEsc(label)
        swatches := ""
        for i, key in this._ThemePreviewKeys() {
            color := AppThemeUtil.ResolveColor(colors, key)
            nameAttr := userThemeIndex ? ' Name="' this._ThemePreviewName(userThemeIndex, i) '"' : ""
            swatches .= '<Border' nameAttr ' Width="11" Height="14" Margin="2,0,0,0" CornerRadius="2" Background="' this._XmlEsc(color) '" BorderBrush="#80808080" BorderThickness="0.5"/>'
        }
        return '<ComboBoxItem Tag="' label '" TextSearch.Text="' label '"><Grid Width="142"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="' label '" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>'
            . '<StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,0,0">' swatches '</StackPanel></Grid></ComboBoxItem>'
    }

    _LabelRow(label, controlXaml) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        if (label == "")
            return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,16,4">' controlXaml '</StackPanel>'
        return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,16,4">'
            . '<TextBlock Text="' this._XmlEsc(label) '" Margin="0,0,6,0" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}" FontSize="12"/>'
            . controlXaml
            . '</StackPanel>'
    }

    ; 两列行：label1+TextBox1 | label2+TextBox2，复刻旧布局「一行两列」
    _TwoColRow(ns, label1, name1, val1, label2, name2, val2) {
        return '<StackPanel ' ns ' Orientation="Horizontal" Margin="0,4,0,4">'
            . '<TextBlock Text="' this._XmlEsc(label1) '" Width="120" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}" FontSize="12"/>'
            . '<TextBox Name="' name1 '" Text="' this._XmlEsc(val1) '" Width="220" MinHeight="24" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="11" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '<TextBlock Text="' this._XmlEsc(label2) '" Width="120" Margin="16,0,0,0" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}" FontSize="12"/>'
            . '<TextBox Name="' name2 '" Text="' this._XmlEsc(val2) '" Width="220" MinHeight="24" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="11" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '</StackPanel>'
    }

    static SettingSliders := [
        ["PetScale", "PetScaleCon", "EditPetScale", 40, 150],
        ["PetAnimationFrequency", "PetAnimationFrequencyCon", "EditPetAnimationFrequency", 0, 10],
        ["PetTtsSpeed", "PetTtsSpeedCon", "EditPetTtsSpeed", 50, 200],
        ["PeripheralScale", "PeripheralScaleCon", "PeripheralScaleVal", 40, 150],
        ["YoloMaxDet", "YoloMaxDetCon", "YoloMaxDetVal", 1, 100],
        ["CMDWidth", "CmdTipWidthCon", "CmdTipWidthVal", 320, 800],
        ["CMDHeight", "CmdTipHeightCon", "CmdTipHeightVal", 320, 600],
        ["CMDTransparency", "CmdTipAlphaCon", "CmdTipAlphaVal", 0, 100],
        ["VarListenWidth", "VarMonitorWidthCon", "VarMonitorWidthVal", 320, 1200],
        ["VarListenHeight", "VarMonitorHeightCon", "VarMonitorHeightVal", 320, 1200],
        ["VarListenTransparency", "VarMonitorAlphaCon", "VarMonitorAlphaVal", 0, 100],
        ["MenuWheelScale", "WheelScaleCon", "WheelScaleVal", 50, 200],
        ["MenuWheelAlpha", "WheelAlphaCon", "WheelAlphaVal", 0, 100],
        ["UIPanelBtnWidth", "UIPanelBtnWidthCon", "UIPanelBtnWidthVal", 40, 250],
        ["UIPanelBtnHeight", "UIPanelBtnHeightCon", "UIPanelBtnHeightVal", 20, 60],
        ["UIPanelCols", "UIPanelColsCon", "UIPanelColsVal", 1, 6],
        ["CountDownFontSize", "CountDownFontCon", "CountDownFontVal", 8, 72],
        ["CountDownBackgroundAlpha", "CountDownBackgroundAlphaCon", "CountDownBackgroundAlphaVal", 0, 100]
    ]

    _SettingRowGlyph(name) {
        ; 优先匹配具体功能，避免日志、尺寸等行被同一个分类图标覆盖。
        static glyphs := Map(
            "ChkMacroGroups", "E8B7", "ChkSplitBranch", "E8A1", "ChkBootStart", "E7E8", "ChkAdminStart", "E7EF", "ChkDataReport", "E774",
            "CmbLang", "E775", "CmbPreferredEditor", "EF60", "ChkModalSubGui", "E7C4",
            "CmbScreenShot", "E722", "CmbExcelBackend", "E80A",
            "CmbSearchImage", "E8B9", "ChkSearchImageAdaptive", "E9A6", "EditMutiThreadNum", "E9F5",
            "EditTranslateTimeout", "E916", "EditNetPort", "E839",
            "CmbRemarkAuto", "E70B", "ChkForeground", "E7F4", "ChkBGMouseCursor", "E962",
            "ChkContinuous", "E8EE", "CmbMacroStop", "E71A", "CmbKeyDownDown", "E765", "CmbTimingTimezone", "E916",
            "ChkNoVariable", "E7BA", "EditHoldFloat", "E916", "EditPreIntervalFloat", "E917",
            "EditIntervalFloat", "E917",
            "StartTipAudioCon", "E8D6", "EndTipAudioCon", "E8D6", "StopTipAudioCon", "E8D6",
            "ShowBorderCon", "E9A6", "ShowToolbarCon", "E7C8", "HoldMutiCon", "E8EE",
            "KeyboardTogCon", "E765",
            "MouseTogCon", "E962", "MouseTrailModeCon", "E7C9", "MouseTrailSpeedCon", "EC4A",
            "WheelFixedPosCon", "E718", "WheelShowTooltipCon", "E8F2", "WheelSelectModeCon", "E7C9",
            "WheelScaleCon", "E71E", "CountDownStyleCon", "E916",
            "CountDownShowNameCon", "E8AC", "CountDownShowBackgroundCon", "E790",
            "UIPanelColsCon", "F0E2", "UIPanelShowOnActiveCon", "E890", "UIPanelCustomFoldCon", "E8B7",
            "BtnEditUIPanelCustom", "EF60", "ThemePresetCon", "E790", "ThemeUiScaleCon", "E71E",
            "AiProviderCon", "E753", "AiBaseUrlCon", "E774", "AiApiKeyCon", "E72E",
            "AiModelCon", "E99A", "AiAccessCon", "E8D7",
            "TranslateEngineCon", "E99A", "TranslateGlossarySummary", "E8F1",
            "VarMonitorInteractCon", "E7C9",
            "CmbPeripheralMode", "E7FC", "CmbPeripheralKeyType", "E765", "PeripheralScaleCon", "E71E",
            "LogChannel_system", "E9D9", "CmbLogWarnMode", "E7BA", "LogDirCon", "E8B7",
            "CmbLogErrorMode", "EA39", "BtnLogCenter", "E8FD")
        if glyphs.Has(name)
            return "&#x" glyphs[name] ";"
        switch {
            case RegExMatch(name, "i)FontSize|CountDownFontCon"): return "&#xE8E9;"
            case RegExMatch(name, "i)Font"): return "&#xE8D2;"
            case RegExMatch(name, "i)Alpha|Transparency"): return "&#xE7A1;"
            case RegExMatch(name, "i)JoyInterval"): return "&#xE916;"
            case RegExMatch(name, "i)Joy|LtRt"): return "&#xE7FC;"
            default: return "&#xE713;"
        }
    }

    _SettingRowIcon(name, iconFont, fallback := "", label := "") {
        if (this._setSearchPage == "pet" || name == "ChkPeripheralShowPet" || name == "CmbOCRType" || name == "CmbOCRModel" || name == "CmbOcrLayout" || name == "AiKnowledgeDate" || name == "CmbLiveSubtitleAudioSource" || name == "CmbLiveSubtitleLanguage" || RegExMatch(name, "^(Val_|Translate|EditTranslate|Yolo|BtnYolo)")) {
            parent := XAML_Generator("Grid")
            RmtFormLabel._AddGlyph(parent, RmtFormLabel.GlyphFor(label), 18)
            return parent.ToString()
        }
        if (name == "BackgroundWinCon") {
            parent := XAML_Generator("Grid")
            RmtFormLabel._AddGlyph(parent, RmtFormLabel.GlyphFor("目标窗口"), 18)
            return parent.ToString()
        }
        path := ""
        switch {
            case RegExMatch(name, "i)Width"):
                path := "M2,4 V16 M18,4 V16 M3,10 H17 M6,7 L3,10 6,13 M14,7 L17,10 14,13"
            case RegExMatch(name, "i)Height"):
                path := "M4,2 H16 M4,18 H16 M10,3 V17 M7,6 L10,3 13,6 M7,14 L10,17 13,14"
            case RegExMatch(name, "i)CoordX|PosX|VarMonitorX"):
                path := "M2,10 H18 M6,6 L2,10 6,14 M14,6 L18,10 14,14"
            case RegExMatch(name, "i)CoordY|PosY|VarMonitorY"):
                path := "M10,2 V18 M6,6 L10,2 14,6 M6,14 L10,18 14,14"
            case name == "TranslateDeviceCon":
                path := "M5,5 H15 V15 H5 Z M8,8 H12 V12 H8 Z M7,2 V5 M13,2 V5 M7,15 V18 M13,15 V18 M2,7 H5 M2,13 H5 M15,7 H18 M15,13 H18"
            case name == "ChkAutoLoosen" || name == "AutoLoosenCon":
                path := "M2,7 H13 V16 H2 Z M4,10 H6 M8,10 H10 M4,13 H10 M16,10 V2 M13,5 L16,2 19,5"
            case name == "BackgroundTogCon":
                path := "M1,13 V2 H14 M4,5 H18 V18 H4 Z M8,11 A3,3 0 1 0 14,11 A3,3 0 1 0 8,11"
            case name == "CountDownPadCon":
                return '<TextBlock Text="00" FontFamily="Consolas" FontSize="14" FontWeight="Bold" Foreground="{DynamicResource TextMain}" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            case name == "Val_ToolTextFilterHotKey":
                return '<Grid Width="18" Height="18"><Path Data="M1,6 V1 H6 M12,1 H17 V6 M17,12 V17 H12 M6,17 H1 V12" Stroke="{DynamicResource TextMain}" StrokeThickness="1.3"/><TextBlock Text="A" FontFamily="Segoe UI" FontSize="11" FontWeight="SemiBold" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}"/></Grid>'
            case name == "Val_FreePasteHotKey":
                return '<Grid Width="20" Height="20"><TextBlock Text="&#xE8B9;" FontFamily="' iconFont '" FontSize="14" Margin="0,4,4,0" Foreground="{DynamicResource TextMain}"/><TextBlock Text="&#xE718;" FontFamily="' iconFont '" FontSize="9" HorizontalAlignment="Right" VerticalAlignment="Top" Foreground="{DynamicResource TextMain}"/></Grid>'
        }
        if (path != "")
            return '<Path Data="' path '" Width="18" Height="18" Stretch="Uniform" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeLineJoin="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
        if (fallback != "")
            return fallback
        return '<TextBlock Text="' this._SettingRowGlyph(name) '" FontFamily="' iconFont '" FontSize="14" FontWeight="Normal" Foreground="{DynamicResource TextMain}" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
    }

    _SettingRowSummary(name, text) {
        summaries := Map(
            "ChkAdminStart", "后台操作可能需要提权",
            "ChkDataReport", "更新、若小兔与扩展下载",
            "ChkModalSubGui", "子窗口打开时禁用主窗口",
            "ChkSearchImageAdaptive", "适配分辨率与 DPI 变化",
            "EditMutiThreadNum", "-1 动态；0 单线程",
            "EditTranslateTimeout", "本地模型的翻译时限；AI翻译使用指令中的超时设置。",
            "EditNetPort", "仅监听本机；默认 16888",
            "CmbFont", "保存后生效",
            "ChkForeground", "窗口不匹配时终止宏",
            "ChkBGMouseCursor", "后台鼠标操作时在目标位置显示虚拟光标",
            "ChkAutoLoosen", "触发前松开修饰键",
            "ChkContinuous", "按住触发键可连续触发",
            "ChkNoVariable", "变量为空时提示",
            "EditHoldFloat", "按住时长浮动（%）",
            "EditPreIntervalFloat", "重复操作间隔浮动（%）",
            "EditIntervalFloat", "等待时长浮动（%）",
            "EditCoordXFloat", "水平偏移（像素）",
            "EditCoordYFloat", "垂直偏移（像素）",
            "BackgroundTogCon", "将录制操作转为后台指令",
            "BackgroundWinCon", "按标题、类名等匹配窗口",
            "LogDirCon", "日志文件保存目录",
            "CmbLogWarnMode", "警告的提示方式",
            "CmbLogErrorMode", "错误的提示方式",
            "LogChannel_macro", "宏执行日志级别")
        optionSummaries := Map(
            "调用 Windows 自带截图工具。", "Windows 自带截图",
            "内置框选截图，支持边缘吸附。", "内置框选与边缘吸附",
            "支持标注、马赛克和贴图。", "标注、马赛克与贴图",
            "默认引擎，使用 PP-OCRv6 识别中英文。", "PP-OCRv6 中英文识别",
            "使用 Tesseract 语言包识别中英文。", "Tesseract 中英文识别",
            "默认方式，优先连接已打开的工作簿。", "优先连接已打开的工作簿",
            "使用原有 AHK 读写方式。", "兼容原有 AHK 方式",
            "默认灰度匹配，支持颜色匹配和缩放自适应。", "灰度、颜色与缩放匹配",
            "使用 AHK 内置的图片搜索。", "AHK 内置图片搜索",
            "只能读取文件和配置。", "仅可读取文件和配置",
            "写入仅限软件目录。", "仅可写入软件目录",
            "读写不限路径，可执行命令和脚本。", "任意路径，可执行命令")
        for full, short in optionSummaries
            if (text == GetLang(full))
                return GetLang(short)
        if (summaries.Has(name))
            return GetLang(summaries[name])
        ; 选项旁只放简短概述，完整限制保留在右侧问号中。
        return StrSplit(StrReplace(text, "`r", ""), ["`n", "。", "；"])[1]
    }

    ; 问号实际显示的完整说明（部分项由 OnClick*HelpBtn 生成多段文本）。
    ; 搜索索引把它也算进去，这样输入说明里的词也能命中该行。
    _SettingRowHelpText(helpText, title := "") {
        if (helpText == "")
            return ""
        fn := this._settingHelpFns
        if (IsObject(fn) && fn.Has(title)) {
            try {
                text := fn[title].Call()
                if (text != "")
                    return text
            }
        }
        return helpText
    }

    ; ============ 全局页：系统 / 宏 / 界面 / AI 助手 ============
    ; 设置页的唯一清单：导航按钮、页签切换、搜索过滤、事件绑定都从这里取。
    ; 各处各写一份，漏一项就是整页空白（桌宠页就这么白过）。
    _SettingPageDefs() {
        return [["behavior", "&#xE713;", "系统"], ["pet", "桌宠", "桌宠"]
            , ["macro", "&#xE768;", "宏"], ["record", "&#xE7C8;", "指令录制"]
            , ["trigger", "&#xE7F4;", "界面"], ["hotkey", "&#xEDA7;", "快捷键"]
            , ["appearance", "&#xE790;", "主题"], ["extensions", "&#xEA86;", "扩展"]
            , ["diagnostic", "&#xE81C;", "日志"]]
    }
    _SettingPageLabels() {
        labels := Map()
        for def in this._SettingPageDefs()
            labels[def[1]] := def[3]
        return labels
    }
    _SettingPageIds() {
        ids := []
        for def in this._SettingPageDefs()
            ids.Push(def[1])
        return ids
    }

    BuildSettingTab() {
        ; §23 Panel_ 编号 = TableInfo 位置：表集合新增「网络宏」后 Setting 起顺延 +1，改按 Symbol 动态取位
        p := "Panel_" GetTableIndexByID("Setting")
        Add := (x) => this.ui.Update(p, "AddXamlItem", x)
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

        ; ============ 设置中心 ============
        this._setSearchRows := []
        this._setSearchSeq := 0
        this._setCardSeq := 0
        this._setSwitchRows := Map()
        this._setSearchPage := "behavior"
        this._settingPageId := "behavior"
        this._settingSearchActive := false
        ; 左侧 8 页导航 + 右侧卡片页，全部设置内联；控件沿用既有 Name 与 MainSoftData 字段；
        ; 落盘仍由主界面「应用并保存」统一处理（OnSaveSetting 的 CheckAndAddDirty 已覆盖这些键）。
        iconFont := 'Segoe Fluent Icons, Segoe MDL2 Assets'
        ; 导航项：透明底 + ControlBorder 按钮框；选中 Accent 条与描边，悬停抬起。
        navStyle := '<Style x:Key="SetNavItem" TargetType="RadioButton">'
            . '<Setter Property="Height" Value="36"/><Setter Property="Margin" Value="4,2,4,2"/><Setter Property="Padding" Value="0"/><Setter Property="BorderThickness" Value="1"/><Setter Property="HorizontalAlignment" Value="Stretch"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">'
            . '<Border x:Name="Bd" Background="Transparent" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" CornerRadius="{DynamicResource ControlRadius}" SnapsToDevicePixels="True"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="3"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<Rectangle x:Name="Bar" Grid.Column="0" Width="3" RadiusX="1.5" RadiusY="1.5" Fill="{DynamicResource Accent}" Visibility="Collapsed" Margin="0,6,0,6"/>'
            . '<ContentPresenter Grid.Column="1" Margin="8,0,8,0" VerticalAlignment="Center"/></Grid></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter TargetName="Bar" Property="Visibility" Value="Visible"/><Setter Property="FontWeight" Value="SemiBold"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="IsChecked" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainNavSelectedHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; ---- 级别按钮组：关闭 / 调试 / 信息 / 警告 / 错误 ----
        ; 使用圆角、细边框和居中文字。
        ; 背景与边框用 TemplateBinding：选中项和「它右侧的各项」都由
        ; OnLogLevelSegmentClick 运行时上色，单选本身靠 GroupName 保证。
        segStyle := '<Style x:Key="SetLevelBtn" TargetType="RadioButton">'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="12"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="{DynamicResource InputBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="MinWidth" Value="44"/><Setter Property="Height" Value="30"/><Setter Property="Padding" Value="8,0"/>'
            . '<Setter Property="Margin" Value="0,0,6,0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">'
            . '<Border x:Name="Bd" CornerRadius="{DynamicResource CardRadius}" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; ---- 提示方式：单选项，横向排列 ----
        radioStyle := '<Style x:Key="SetRadioItem" TargetType="RadioButton">'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,18,0"/><Setter Property="VerticalAlignment" Value="Center"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">'
            . '<StackPanel Orientation="Horizontal" Background="Transparent">'
            . '<Grid Width="16" Height="16" VerticalAlignment="Center" Margin="0,0,6,0">'
            . '<Ellipse x:Name="Ring" Fill="{DynamicResource InputBg}" Stroke="{DynamicResource InputStroke}" StrokeThickness="1"/>'
            . '<Ellipse x:Name="Dot" Width="8" Height="8" Fill="{DynamicResource Accent}" Visibility="Collapsed"/>'
            . '</Grid>'
            . '<ContentPresenter VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>'
            . '</StackPanel>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource Accent}"/><Setter TargetName="Dot" Property="Visibility" Value="Visible"/></Trigger>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="Stroke" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        switchStyle := '<Style x:Key="SetSwitch" TargetType="CheckBox"><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="50"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Border x:Name="Track" Width="42" Height="24" CornerRadius="{DynamicResource PillRadius}" Background="{DynamicResource ControlBorder}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><Grid><TextBlock x:Name="OffGlyph" Text="×" FontSize="13" FontWeight="Bold" Foreground="{DynamicResource TextSub}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,7,1"/><Ellipse x:Name="Thumb" Width="18" Height="18" Fill="{DynamicResource ControlBg}" HorizontalAlignment="Left" Margin="2"/></Grid></Border><ContentPresenter Grid.Column="1" VerticalAlignment="Center"/></Grid><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/><Setter TargetName="OffGlyph" Property="Visibility" Value="Collapsed"/></Trigger><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchHoverBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchPressBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionPressBg}"/></MultiTrigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'

        ; 卡片头重置等图标按钮：透明底 + 悬停抬起，键盘焦点用主色描边。
        iconBtnStyle := '<Style x:Key="SetIconBtn" TargetType="Button">'
            . '<Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextSub}"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="Transparent" BorderThickness="1" CornerRadius="{DynamicResource ControlRadius}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter Property="Foreground" Value="{DynamicResource TextMain}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '<Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; 对齐翻译超时的文字起点（距左框 6 DIP）。边框占 1 DIP，可编辑下拉框的文本宿主另占 2 DIP。
        fieldStyles := '<Style TargetType="ComboBox" BasedOn="{StaticResource {x:Type ComboBox}}">'
            . '<Setter Property="Padding" Value="5,0,18,0"/>'
            . '<Style.Triggers><Trigger Property="IsEditable" Value="True"><Setter Property="Padding" Value="3,0,18,0"/></Trigger></Style.Triggers></Style>'
            . '<Style TargetType="PasswordBox" BasedOn="{StaticResource {x:Type PasswordBox}}"><Setter Property="Padding" Value="1.5,0"/></Style>'
            . '<Style TargetType="Button" BasedOn="{StaticResource {x:Type Button}}"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="MinHeight" Value="32"/></Style>'
            . XamlTabOptionStyle()

        ; ---------- 行/卡片构建 ----------
        ; 中文标签列预留 6 个 13 DIP 全角字及右侧留白。
        labelWidth := (MainSoftData.Lang == "简中" || MainSoftData.Lang == "繁體中文") ? 84 : 112
        rowLabelWidth := Round(Float(XAMLHost.ScaleFontSize(13)) * 8) + 8
        optionWidth := 220
        apiFieldWidth := 350
        ; 一列要容下标签、最宽控件和紧跟其后的问号，再加上卡片左右内边距。
        ; 列宽一小于这个值就减一列。只剩一列时才允许内容被挡住。
        cardChrome := 36
        helpReserve := 28
        wideControl := Max(optionWidth + 96, 400)
        colMinW := rowLabelWidth + 26 + wideControl + helpReserve + cardChrome
        this._adaptiveSeq := 0
        this._setSwitchGridSeq := 0
        this._setHotkeyGridSeq := 0
        this._setHelpSeq := 0
        helpFnByLabel := Map()
        helpFnByLabel[GetLang("多线程数")] := OnClickMutiThreadHelpBtn
        helpFnByLabel[GetLang("模态子窗口")] := OnClickModalSubGuiHelpBtn
        helpFnByLabel[GetLang("仅前台运行宏")] := OnClickCheckForegroundHelpBtn
        helpFnByLabel[GetLang("管理员启动")] := OnClickAdminStartHelpBtn
        helpFnByLabel[GetLang("重复按下行为")] := OnClickKeyDownDownHelpBtn
        helpFnByLabel[GetLang("宏终止方式")] := OnClickMacroStopHelpBtn
        helpFnByLabel[GetLang("自动松开修饰键")] := OnClickAutoLoosenModifierHelpBtn
        helpFnByLabel[GetLang("连续触发")] := OnClickContinuousTriggerHelpBtn
        helpFnByLabel[GetLang("宏手柄类型")] := OnClickMacroJoyTypeHelpBtn
        helpFnByLabel[GetLang("手柄映射")] := OnClickTriggerJoyTypeHelpBtn
        ; 存到实例上，供 _SettingRowHelpText 取完整说明（搜索索引要用）。
        this._settingHelpFns := helpFnByLabel
        dot(tip, title := "", fixedName := "") {
            if (tip == "")
                return ""
            ; 问号只做悬停提示，不可点击（用 Border 而非 Button，避免点击把提示关掉）。
            ; 文本优先用 helpFnByLabel 的多段说明；没有对应函数时用行内 tip。
            text := helpFnByLabel.Has(title) ? helpFnByLabel[title].Call() : tip
            if (text == "")
                text := tip
            this._setHelpSeq += 1
            name := fixedName != "" ? fixedName : "BtnSetHelp_" this._setHelpSeq
            return CmdEditorForm.HelpXaml(name, title != "" ? title : GetLang("说明"), text, 3)
        }

        restartBadge(name) {
            return '<Border DockPanel.Dock="Left" Name="RestartBadge_' name '" Visibility="Collapsed" Background="{DynamicResource WarnBadgeBg}" BorderBrush="{DynamicResource WarnColor}" BorderThickness="1" CornerRadius="{DynamicResource BadgeRadius}" Padding="6,1" Margin="0,0,8,0" VerticalAlignment="Center"><TextBlock Text="' GetLang("需重启") '" Foreground="{DynamicResource WarnColor}" FontSize="10" FontWeight="SemiBold"/></Border>'
        }
        row(label, ctrl, tip := "", lblName := "", help := "", icon := "", helpName := "", isSwitch := false, compact := false) {
            if (IsObject(ctrl))
                ctrl := ctrl.control
            name := RegExMatch(ctrl, 'Name="([^"]+)"', &match) ? match[1] : ""
            if (name == "") {
                this._setSearchSeq += 1
                name := "anon" this._setSearchSeq
            }
            rowName := "SetRow_" name
            if (tip != "" && help == "")
                help := tip
            helpBtn := dot(help, label, helpName)
            if (isSwitch && helpBtn == "")
                helpBtn := '<Border Grid.Column="3" Width="24" Margin="4,0,0,0"/>'
            icon := this._SettingRowIcon(name, iconFont, icon, label)
            ; 图标容器按字号给尺寸：14 号图标字形宽度略大于 16，写死 16×16 会把左边缘裁掉
            ; （缩放后更明显）。这里给 20×20 并允许字形完整绘制。
            labelXaml := '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="26"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . '<Grid Width="20" Height="20" HorizontalAlignment="Left" VerticalAlignment="Center" IsHitTestVisible="False">' icon '</Grid>'
                . '<TextBlock Grid.Column="1"' (lblName == "" ? "" : ' Name="' lblName '"') ' Text="' this._XmlEsc(label) '" Margin="0,0,8,0" TextWrapping="Wrap" VerticalAlignment="Center" FontWeight="Normal" Foreground="{DynamicResource TextMain}" FontSize="13"/></Grid>'
            labelWidth := rowLabelWidth + 26
            if (compact) {
                labelWidth := Round(Float(XAMLHost.ScaleFontSize(13)) * 5) + Max(13, CmdEditorForm.FontSize()) + 7
                labelXaml := CmdEditorForm.LabelXaml(label, Map("FontSize", 13))
            }
            badge := name == "CmbFont" ? restartBadge("CmbFont") : ""
            ; 搜索同时匹配标签、行内提示与问号里的完整说明，输入说明中的词也能找到该行。
            this._setSearchRows.Push({row: rowName, card: "", page: this._setSearchPage, label: label
                , extra: Trim(tip " " help " " this._SettingRowHelpText(help, label))})
            visibility := (name == "CmbOcrLayout" && !ToolOcrLayout.Supported())
                || (name == "CmbOCRModel" && !OcrLanguages.IsRapid()) ? ' Visibility="Collapsed"' : ""
            rowXaml := '<Border Name="' rowName '"' visibility (isSwitch ? ' Tag="SetSwitchRow"' : '') ' MinHeight="48" Padding="0,5" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="' (isSwitch || compact ? '0' : '0,0,0,0.5') '"><Grid><Grid.ColumnDefinitions>'
                . '<ColumnDefinition Width="' labelWidth '"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . labelXaml
                . '<Grid Grid.Column="1" VerticalAlignment="Center">' ctrl '</Grid>'
                . '<DockPanel Grid.Column="2" VerticalAlignment="Center">' badge '</DockPanel>'
                . helpBtn '</Grid></Border>'
            if (isSwitch) {
                ; 暂存完整行，卡片组装时统一置顶、两两配对，不重建控件或解析 XAML。
                switchId := this._setSwitchRows.Count + 1
                this._setSwitchRows[switchId] := rowXaml
                return "@@SET_SWITCH_" switchId "@@"
            }
            return rowXaml
        }
        tog(label, name, val, tip := "") {
            return row(label, '<CheckBox Name="' name '" IsChecked="' (val ? "True" : "False") '" Style="{StaticResource SetSwitch}"/>', tip, , , , , true)
        }
        cmb(label, name, items, sel, zero := false, tip := "", descriptions := [], width := 0, editable := false, suffix := "") {
            if (RuntimeChoice.Controls.Has(name))
                sel := GetLang(RuntimeChoice.Key(RuntimeChoice.Controls[name], sel))
            selIdx := ""
            itemsXaml := ""
            for k, it in items {
                isSel := IsInteger(sel) ? (k == Integer(sel) + (zero ? 1 : 0)) : (it == sel)
                if (isSel)
                    selIdx := k - 1
                ; 查询选中项会优先取 Tag。取字方式的说明仅放在行尾问号中。
                descAttr := descriptions.Length && name != "CmbOcrLayout" ? ' ToolTip="' this._XmlEsc(this._SettingRowSummary(name, GetLang(descriptions[k]))) '"' : ""
                if (name == "CmbOCRType") {
                    this._ocrDescriptions[it] := descriptions[k]
                    itemsXaml .= this._OcrEngineItem(it)
                } else if (name == "CmbLang") {
                    official := OfficialLanguages()
                    itemsXaml .= LanguageOptionXaml(it, it, official.Has(it) ? official[it].flag : "")
                } else if (name == "TranslateTargetCon") {
                    itemsXaml .= TranslateTargetOptionXaml(TranslateCommand.Targets[k])
                } else if (name == "ThemePresetCon") {
                    themeList := AppThemeUtil.GetThemeList()
                    themeObj := (k >= 1 && k <= themeList.Length) ? themeList[k] : ""
                    userThemeIndex := IsObject(themeObj) && AppThemeUtil.IsUserThemeKey(themeObj.Key) ? k : 0
                    colors := IsObject(themeObj) ? AppThemeUtil.NewColorMapFromPreset(themeObj) : MainSoftData.ThemeColors
                    itemsXaml .= this._ThemeOptionXaml(it, colors, userThemeIndex)
                } else
                    itemsXaml .= '<ComboBoxItem Content="' this._XmlEsc(it) '"' descAttr '/>'
            }
            selAttr := (selIdx == "") ? "" : ' SelectedIndex="' selIdx '"'
            if (editable)
                selAttr := ' IsEditable="True" IsTextSearchEnabled="False" Text="' this._XmlEsc(String(sel)) '"'
            widthAttr := ' Width="' (name == "YoloDeviceCon" ? apiFieldWidth : optionWidth) '" HorizontalAlignment="Left"'
            ctrl := '<ComboBox Name="' name '" Height="32" MinHeight="32" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"' selAttr widthAttr '>' itemsXaml '</ComboBox>'
            if (suffix != "")
                ctrl := '<StackPanel Orientation="Horizontal">' ctrl suffix '</StackPanel>'
            if (descriptions.Length) {
                descriptionsHelp := ""
                for k, description in descriptions
                    descriptionsHelp .= (k == 1 ? "" : "`n") items[k] "：" GetLang(description)
                ; 原来靠 afterHint 把「当前选中项说明」显示成行内小字；小字已移除，
                ; 这里把全部选项说明并入问号提示，信息不再丢失。
                if (tip != "")
                    descriptionsHelp := tip "`n`n" descriptionsHelp
                return row(label, ctrl, descriptionsHelp)
            }
            return row(label, ctrl, tip)
        }
        ; 级别按钮组：一排独立按钮，靠 GroupName 保证单选。
        ; 控件名固定为 <name>_0..<name>_4（0=关闭 … 4=错误），事件在 BuildSettingTab 里统一绑定。
        seg(label, name, sel, tip := "") {
            levels := RMTLogLevelChoices()
            cells := ""
            for i, text in levels {
                cells .= '<RadioButton Name="' name "_" (i - 1) '" GroupName="' name '" Content="' this._XmlEsc(GetLang(text)) '"'
                    . ' IsChecked="' (Integer(sel) == (i - 1) ? "True" : "False") '"'
                    . ' Style="{StaticResource SetLevelBtn}" ToolTip="' this._XmlEsc(label) "：" this._XmlEsc(GetLang(text)) '"/>'
            }
            return row(label, '<StackPanel Orientation="Horizontal">' cells '</StackPanel>', tip)
        }

        ; 提示方式：横向单选（不提示 / 气泡 / 弹窗）
        radio(label, name, sel, tip := "") {
            items := RMTNotifyModeNames()
            body := ""
            for i, text in items {
                radioName := name "_" (i - 1)
                body .= '<RadioButton Name="' radioName '" GroupName="' name '" Content="' this._XmlEsc(GetLang(text)) '"'
                    . ' IsChecked="' (Integer(sel) == (i - 1) ? "True" : "False") '"'
                    . ' Style="{StaticResource SetRadioItem}"/>'
            }
            return row(label, '<StackPanel Orientation="Horizontal">' body '</StackPanel>', tip)
        }

        txtRow(label, name, val, tip := "", maxLength := 0) {
            limit := maxLength ? ' MaxLength="' maxLength '"' : ""
            escaped := this._XmlEsc(String(val))
            if (SubStr(escaped, 1, 1) == "{")
                escaped := "{}" escaped
            return row(label, '<TextBox Name="' name '"' limit ' Text="' escaped '" Width="' optionWidth '" HorizontalAlignment="Left" Height="32" MinHeight="32" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>', tip)
        }
        num(label, name, val, tip := "", help := "", singleLineStyle := false) {
            return row(label, '<TextBox Name="' name '" Text="' this._XmlEsc(String(val)) '" Width="' optionWidth '" HorizontalAlignment="Left" Height="32" MinHeight="32" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>', tip, , help)
        }
        sld(label, name, valName, val, mn, mx, tk, tip := "") {
            return row(label, '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="' optionWidth '"/><ColumnDefinition Width="9"/><ColumnDefinition Width="80"/></Grid.ColumnDefinitions><Slider Name="' name '" Width="' optionWidth '" Height="28" Minimum="' mn '" Maximum="' mx '" Value="' val '" TickFrequency="' tk '" IsSnapToTickEnabled="True" VerticalAlignment="Center" Cursor="Hand"/>'
                . '<TextBox Grid.Column="2" Name="' valName '" Text="' val '" Width="80" Style="{StaticResource RmtSingleLineTextBox}"/></Grid>', tip)
        }
        settingGlyph(key, color, gap) {
            g := XAML_Generator("Grid").Margin("0,0," gap ",0").VerticalAlignment("Center")
                .TextElement_Foreground("{DynamicResource " color "}")
            RmtFormLabel._AddGlyph(g, RmtFormLabel.GlyphFor(key), 17)
            return g.ToStringAndRelease()
        }
        card(title, glyph, body, margin := "0", headerRight := "", modId := "") {
            ; 同一模块的开关按原顺序置顶；列数交给 AdaptiveUniform，宽屏两列、窄屏一列。
            switches := []
            while (RegExMatch(body, "@@SET_SWITCH_(\d+)@@", &switchMatch)) {
                switches.Push(this._setSwitchRows[Integer(switchMatch[1])])
                body := StrReplace(body, switchMatch[0], "")
            }
            ; 每张卡的最后一行不画下分隔线；前面的行保留，用于所有类别的统一布局。
            if (!InStr(body, 'Tag="SetHotkeyGroup"'))
                body := RegExReplace(body, 's)(.*)<Border([^>]*?)BorderThickness="0,0,0,0\.5"', '$1<Border$2BorderThickness="0"')
            if switches.Length {
                this._setSwitchGridSeq += 1
                switchGridName := "SetSwitchGrid_" this._setSwitchGridSeq
                ; 组内按实际列数隐藏末行各单元的底线，组外框负责与下一项之间的整行分隔线。
                cells := ""
                for i, switchRow in switches {
                    if i == switches.Length {
                        cells .= switchRow
                        continue
                    }
                    triggers := ""
                    for cols in [2, 3] {
                        if (i - 1) // cols == (switches.Length - 1) // cols
                            triggers .= '<DataTrigger Binding="{Binding Columns, RelativeSource={RelativeSource AncestorType=UniformGrid}}" Value="' cols '"><Setter Property="BorderThickness" Value="0"/></DataTrigger>'
                    }
                    cells .= '<Border BorderBrush="{DynamicResource ControlBorder}" SnapsToDevicePixels="True">'
                        . '<Border.Style><Style TargetType="Border"><Setter Property="BorderThickness" Value="0,0,0,0.5"/>'
                        . '<Style.Triggers>' triggers '</Style.Triggers></Style></Border.Style>' switchRow '</Border>'
                }
                groupLine := body == "" ? "0" : "0,0,0,0.5"
                body := '<Border BorderBrush="{DynamicResource ControlBorder}" BorderThickness="' groupLine '">'
                    . '<UniformGrid Name="' switchGridName '" Tag="SetSwitchGroup" Columns="2">' cells '</UniformGrid></Border>' body
            }
            this._setCardSeq += 1
            cardId := "SetCard_" this._setCardSeq
            ; 登记卡片与模块的对应关系，「还原本页」按页反查模块时要用。
            if (!this.HasOwnProp("_setCardMods") || !IsObject(this._setCardMods))
                this._setCardMods := Map()
            this._setCardMods[cardId] := modId
            for item in this._setSearchRows
                if (item.card == "" && InStr(body, 'Name="' item.row '"')) {
                    item.card := cardId
                    item.cardTitle := title
                }
            ; 卡片头用内容面弱底 + 主文字，不用 L1 标题栏色（见 Gui/UI_LAYERS.md）。
            g := glyph == "" ? "" : '<TextBlock Text="' glyph '" FontFamily="' iconFont '" Foreground="{DynamicResource TextLink}" FontSize="13" Margin="0,0,8,0" VerticalAlignment="Center"/>'
            if (this._setSearchPage == "pet")
                g := settingGlyph(glyph, "TextLink", 8)
            else if (glyph == "VariableMonitor" || glyph == "MacroMonitor")
                g := '<Grid Margin="0,0,8,0">' RmtMonitorIcons.Xaml(glyph == "VariableMonitor" ? "variable" : "macro", "{Binding (TextElement.FontSize), RelativeSource={RelativeSource AncestorType=Grid}}", "{DynamicResource TextLink}") '</Grid>'
            if (modId != "")
                headerRight := '<Button Name="BtnSetReset_' modId '" Style="{StaticResource SetIconBtn}" Content="&#xE72C;" FontFamily="' iconFont '" FontSize="12" Width="24" Height="24" MinHeight="24" Padding="0" Margin="0,0,2,0" VerticalAlignment="Center" ToolTip="' this._XmlEsc(GetLang("重置")) '" Visibility="Visible"/>' headerRight
            ; 卡片间距：左右保留调用方值，上下恒 0，底边统一 12（4 的倍数密度阶梯）。
            parts := StrSplit(margin == "" ? "0" : margin, ",")
            mLeft := parts.Length >= 1 ? Trim(parts[1]) : "0"
            mRight := parts.Length >= 3 ? Trim(parts[3]) : "0"
            cardGap := mLeft ",0," mRight ",12"
            return '<Border Name="' cardId '" Margin="' cardGap '" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" CornerRadius="{DynamicResource CardRadius}" Padding="0">'
                . '<Grid><Grid.RowDefinitions><RowDefinition Height="36"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
                . '<Border Background="{DynamicResource FoldHeaderBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="0,0,0,1" CornerRadius="{DynamicResource CardHeaderRadius}" Padding="12,0"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><StackPanel Orientation="Horizontal" VerticalAlignment="Center">' g '<TextBlock Text="' this._XmlEsc(title) '" FontWeight="SemiBold" FontSize="13" Foreground="{DynamicResource TextMain}" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">' headerRight '</StackPanel></Grid></Border>'
                . '<StackPanel Grid.Row="1" Margin="12,8,12,8">' body '</StackPanel></Grid></Border>'
        }
        twoCol(l, r := "") {
            ; AHK 只把卡片按原顺序拼进去，不做任何布局计算。
            ; 分几列、每张卡进哪列，全部由引擎按实际渲染高度决定
            ; （见引擎的 AdaptiveColumns）。这样避免在 AHK 里切字符串、算高度。
            ; 只传一组时也走同一个容器：单张卡不会再被写死占左半列。
            ; 不要再写 MinWidth=colMinW：可视区比它窄时，横向滚动又是 Disabled，
            ; 整卡右侧会被裁掉；单列时开关组尤其明显。列宽下限只传给 AdaptiveColumns。
            return '<Grid Name="SetAdaptive_' (this._adaptiveSeq += 1) '" VerticalAlignment="Top" HorizontalAlignment="Stretch">'
                . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . l . r '</Grid>'
        }

        navItem(id, glyph, text, checked := false) {
            ; 不再用 Viewbox 缩字号：列宽已随内容自适应，长文案改为省略号 + 悬停看全称。
            navIcon := id == "pet" ? settingGlyph(glyph, "TextMain", 9)
                : '<TextBlock DockPanel.Dock="Left" Text="' glyph '" FontFamily="' iconFont '" FontSize="14" Foreground="{DynamicResource TextMain}" Margin="0,0,9,0" VerticalAlignment="Center"/>'
            return '<RadioButton Name="SetNav_' id '" GroupName="SetNav" Style="{StaticResource SetNavItem}"' (checked ? ' IsChecked="True"' : '') '><DockPanel Margin="12,0,8,0">' navIcon '<TextBlock Name="SetNavText_' id '" Text="' this._XmlEsc(text) '" FontSize="13" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" ToolTip="' this._XmlEsc(text) '"/></DockPanel></RadioButton>'
        }
        pending(body) {
            return '<Expander Header="' GetLang("待确认的原有功能") '" IsExpanded="False" Margin="0,20,0,0" Foreground="{DynamicResource TextSub}"><StackPanel Margin="12">' body '</StackPanel></Expander>'
        }
        ; 首屏只解析系统页。其他页保留容器，以便搜索和导航沿用同一套名称与顺序。
        pendingPages := Map()
        styles := switchStyle . segStyle . radioStyle . iconBtnStyle . fieldStyles
        page(id, body, visible := false) {
            if (visible)
                return '<StackPanel Name="SetPage_' id '"><StackPanel Margin="12,8,12,12">' body '</StackPanel></StackPanel>'
            pendingPages[id] := '<StackPanel ' ns ' Margin="12,8,12,12"><StackPanel.Resources>' styles '</StackPanel.Resources>' body '</StackPanel>'
            return '<StackPanel Name="SetPage_' id '" Visibility="Collapsed"/>'
        }

        ; ---------- 公共片段 ----------
        this._setSearchPage := "appearance"
        appearanceBody := cmb(GetLang("软件字体"), "CmbFont", MainSoftData.FontList, MainSoftData.FontType, false, GetLang("软件界面使用的字体，应用后重启生效。"), , 160)
            . row(GetLang("界面缩放"), UiScaleSelectorXaml("ThemeUiScaleCon", MainSoftData.UiScale))
        this._setSearchPage := "behavior"

        ; ---------- 页：系统（按参考稿逐行排列） ----------
        ltRtSwitch := '<CheckBox Name="ChkJoyLtRtAsButton" IsChecked="' (MainSoftData.JoyLtRtAsButton ? "True" : "False") '" Style="{StaticResource SetSwitch}"/>'
        ; 系统页固定分组顺序；两列各自纵向紧排，避免共享行高留下空白。
        systemSoftware := card(GetLang("软件"), "&#xECAA;", tog(GetLang("开机自启"), "ChkBootStart", MainSoftData.IsBootStart)
            . tog(GetLang("管理员启动"), "ChkAdminStart", MainSoftData.IsAdminStart, GetLang("后台功能与部分按键类型需要管理员权限"))
            . cmb(GetLang("语言"), "CmbLang", MainSoftData.LangArr, MainSoftData.Lang)
            . cmb(GetLang("首选编辑器"), "CmbPreferredEditor", GetLangArr(["逻辑树", "图形节点"]), MainSoftData.PreferredMacroEditor)
            . tog(GetLang("模态子窗口"), "ChkModalSubGui", MainSoftData.IsModalSubGui, GetLang("打开指令编辑等子窗口时禁用主窗口"))
            . tog(GetLang("在线功能"), "ChkDataReport", MainSoftData.IsDataReport, GetLang("获取版本更新、若小兔、扩展下载"))
            . tog(GetLang("匿名统计"), "ChkEnableStatusReport", MainSoftData.EnableStatusReport, GetLang("启动时上报哈希后的设备标识、版本与语言"))
            . tog(GetLang("命令列指令"), "ChkRegisterCliCommand", MainSoftData.RegisterCliCommand, GetLang("将 rmt 加入当前用户环境变量 PATH")), "0", "", "soft")
        joyOptions := RmtJoyOutputOptions()
        joyChoice := RmtJoyOutputLabel(MainSoftData.JoyType)
        this._joyOptionsSignature := this._JoyOptionsKey(joyChoice, joyOptions)
        systemJoy := card(GetLang("手柄"), "&#xE7FC;", cmb(GetLang("手柄映射"), "CmbTriggerJoyType", ["Xbox", "PS5"], MainSoftData.TriggerJoyType)
            . cmb(GetLang("宏手柄类型"), "CmbJoyType", joyOptions, joyChoice, false, RmtJoyDriverHelp())
            . row(this._JoyLtRtAsButtonLabel(), ltRtSwitch, this._JoyLtRtAsButtonDesc(), "LblJoyLtRtAsButton", "", "", "BtnSetHelp_JoyLtRt", true), "0,10,0,0", "", "joy")
        systemGeneral := card(GetLang("通用"), "&#xE713;", tog(GetLang("共享复制"), "ChkSharedCopy", MainSoftData.SharedCopy, GetLang("共享复制会原样复制指令文本（不重新分配内部序列号）"))
            . tog(GetLang("后台鼠标光标"), "ChkBGMouseCursor", MainSoftData.BGMouseCursor, GetLang("后台鼠标操作时在目标位置显示虚拟光标"))
            . tog(GetLang("分组管理"), "ChkMacroGroups", MainSoftData.ShowMacroGroups, GetLang("在宏页左侧显示扩展按钮；各分组配置同时生效"))
            . tog(GetLang("并排显示"), "ChkSplitBranch", MainSoftData.SplitBranch, GetLang("关闭后如果指令与搜索指令都不会并排显示"))
            . cmb(GetLang("截图工具"), "CmbScreenShot", GetLangArr(["微软截图", "RMT截图", "SC截图"]), MainSoftData.ScreenShotType, false, ""
                , ["调用 Windows 自带截图工具。", "内置框选截图，支持边缘吸附。", "支持标注、马赛克和贴图。"], 132)
            . cmb(GetLang("多线程数"), "EditMutiThreadNum", ["-1", "0"], MainSoftData.MutiThreadNum, false
                , GetLang("-1：动态多线程；0：单线程；n：固定线程数（推荐 3~5）"), , , true)
            . num(GetLang("网络宏端口"), "EditNetPort", MainSoftData.NetworkPort, GetLang("网络宏端口 1-65535，默认 16888；仅监听本机回环地址。"))
            . cmb(GetLang("指令备注"), "CmbRemarkAuto", GetLangArr(["不生成", "自动生成", "覆盖生成"]), MainSoftData.RemarkAutoType), "0", "", "general")
        this._ocrDescriptions := Map()
        ocrState := this._ProbeOcrSettings()
        ocrLanguageItems := ""
        for choice in this._ocrLanguageChoices
            ocrLanguageItems .= this._OcrLanguageItem(choice)
        ocrSelected := this._ocrLanguageIndex
        ocrLanguageSuffix := '<Grid Margin="12,0,0,0"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . CmdEditorForm.LabelXaml(GetLang("识别语言"), Map("FontSize", 13, "MinWidth", Round(Float(XAMLHost.ScaleFontSize(13)) * 5) + Max(13, CmdEditorForm.FontSize()) + 19, "Margin", "0,0,8,0", "VerticalAlignment", "Center"))
            . '<ComboBox Grid.Column="1" Name="CmbOCRLanguage" ToolTipService.ShowOnDisabled="True" Width="132" Height="32" MinHeight="32" VerticalContentAlignment="Center" FontSize="12" SelectedIndex="' ocrSelected '" IsEnabled="' (ocrState.reason == "" ? "True" : "False") '" ToolTip="' this._XmlEsc(this._OcrTip(ocrState)) '">' ocrLanguageItems '</ComboBox>'
            . '<Button Grid.Column="2" Name="BtnRefreshOcr" Content="&#xE72C;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Padding="0" Margin="6,0,0,0" ToolTip="' this._XmlEsc(GetLang("刷新 OCR 引擎和识别语言")) '"/></Grid>'
        systemSearch := card(GetLang("搜索模块"), "&#xE721;", tog(GetLang("图片搜索自适应"), "ChkSearchImageAdaptive", MainSoftData.SearchImageAdaptive, GetLang("仅 OpenCV 生效，匹配分辨率或 DPI 缩放变化后的图片"))
            . cmb(GetLang("图片搜索模块"), "CmbSearchImage", GetLangArr(["OpenCV", "RMT搜图"]), MainSoftData.SearchImageType, false, ""
                , ["默认灰度匹配，支持颜色匹配和缩放自适应。", "使用 AHK 内置的图片搜索。"], 132)
            . cmb(GetLang("OCR类别"), "CmbOCRType", OcrLanguages.Engines, MainSoftData.OCRTypeValue, false, GetLang("Tesseract OCR 可以在插件处下载。")
                , ["基于通用推理框架（ONNX Runtime 等）的 OCR 调度器，支持 PP-OCRv4/v5/v6 多语言模型。", "基于 C++ 的轻量级 PP-OCRv6 引擎，不依赖 ONNX Runtime、OpenCV 等外部推理框架。", "使用本地已下载的 .traineddata 语言包进行识别，需先在插件中心获取对应语言文件。", "调用 Windows 内置 Windows.Media.Ocr 引擎，需事先安装系统 OCR 语言包（可通过 PowerShell 或“设置 → 语言”添加）。"], 132, false, ocrLanguageSuffix)
            . cmb("PP-OCRv6", "CmbOCRModel", OcrLanguages.RapidLabels(), OcrLanguages.RapidIndex(MainSoftData.RapidOcrModel))
            . cmb(GetLang("取字方式"), "CmbOcrLayout", GetLangArr(RuntimeChoice.Definitions["OcrLayout"].names), MainSoftData.OcrLayout, false, ""
                , ["每识别出一块文字，就换一行。", "同一行的文字放在一起，原来换行的地方仍然换行。", "把上下连续的文字拼在一起，间隔较大的文字仍然分开。"]), "0,10,0,0", "", "searchModules")
        yoloButtons := '<StackPanel Orientation="Horizontal">'
        trainIcon := '<TextBlock FontFamily="' iconFont '" FontSize="15" Text="&#xF7DB;" VerticalAlignment="Center"/>'
        for spec in [["BtnYoloTrain", "模型训练", trainIcon], ["BtnYoloExport", "导出", RmtTransferIcons.ExportXaml(15)],
            ["BtnYoloImport", "导入", RmtTransferIcons.ImportXaml(15)]] {
            yoloButtons .= '<Button Name="' spec[1] '" Height="32" Margin="0,0,8,0" Padding="10,0"><StackPanel Orientation="Horizontal">'
                . '<Grid Margin="0,0,6,0">' spec[3] '</Grid>'
                . '<TextBlock Text="' this._XmlEsc(GetLang(spec[2])) '" VerticalAlignment="Center"/></StackPanel></Button>'
        }
        ; 预加载时保留已选设备，进入系统页后再枚举显卡。
        this._yoloChoices := ["自动", "CPU"]
        if (MainSoftData.YoloDevice != "自动" && MainSoftData.YoloDevice != "CPU")
            this._yoloChoices.InsertAt(2, MainSoftData.YoloDevice)
        yoloCard := card(GetLang("YOLO"), "&#xE722;",
            row(GetLang("模型"), yoloButtons '</StackPanel>')
            . cmb(GetLang("设备"), "YoloDeviceCon", GetLangArr(this._yoloChoices), CurrentCommandChoiceIndex(MainSoftData.YoloDevice, this._yoloChoices), true)
            . sld(GetLang("最多目标数"), "YoloMaxDetCon", "YoloMaxDetVal", MainSoftData.YoloMaxDet, 1, 100, 1,
                GetLang("每次检测最多保留的目标数，范围 1~100，默认 10。")), "0,10,0,0", "", "yolo")
        ; 系统页卡片也走 AdaptiveColumns：宽屏瀑布流分栏，窄屏自动单列。
        behaviorPage := page("behavior", twoCol(systemSoftware . systemGeneral . systemSearch . yoloCard . systemJoy), true)

        ; ---------- 页：桌宠 ----------
        ; 参数全部落在 MainSoftData，改动即时生效：开关类当场生效，数值类下一次用就生效。
        this._setSearchPage := "pet"
        petDuration(label, name, value, tip) {
            box := '<StackPanel Orientation="Horizontal"><TextBox Name="' name '" Text="' value '" Width="' optionWidth '" Style="{StaticResource RmtSingleLineTextBox}" Height="32" FontSize="12"/>'
                . '<TextBlock Text="ms" Margin="8,0,0,0" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/></StackPanel>'
            return row(label, box, tip)
        }
        petModes := GetLangArr(["不显示", "Q版"])
        if PetHost.AnimeVisible
            petModes.Push(GetLang("动漫"))
        petCore := card(GetLang("桌宠"), "桌宠"
            , cmb(GetLang("显示桌宠"), "CmbPetMode", petModes, PetHost.DisplayMode, true)
            . sld(GetLang("桌宠大小"), "PetScaleCon", "EditPetScale", MainSoftData.PetScale, 40, 150, 1, GetLang("百分比，40~150；改完立即按新尺寸重开桌宠。"))
            . sld(GetLang("动画频率"), "PetAnimationFrequencyCon", "EditPetAnimationFrequency", MainSoftData.PetAnimationFrequency, 0, 10, 1
                , GetLang("0 只播放待机动画。默认 1，数值越大，空闲时播放动作越频繁，10 连续播放。"))
            . txtRow(GetLang("天气城市"), "EditPetWeatherCity", MainSoftData.PetWeatherCity
                , GetLang("留空关闭。查询天气需开启“在线功能”。填写的城市名（2～100 个字符）会发送至 Open-Meteo，不会自动定位。"), 100)
            . tog(GetLang("全屏隐藏"), "ChkPetFullscreen", MainSoftData.PetHideFullscreen, GetLang("其他应用全屏时隐藏桌宠，退出全屏后自动恢复。"))
            . tog(GetLang("显示按钮条"), "ChkPetButtons", MainSoftData.PetShowButtons, GetLang("右键点击桌宠展开或收起侧边按钮"))
            . tog(GetLang("宏起止说话"), "ChkPetSayKind", MainSoftData.PetSayKind, GetLang("宏开始与结束时让她说一句话"))
            , "0", "", "pet")
        petWake := card(GetLang("唤醒"), "语音唤醒"
            , tog(GetLang("语音唤醒"), "ChkPetWake", MainSoftData.PetWake, GetLang("说出唤醒词即可开始语音对话"))
            . txtRow(GetLang("唤醒词"), "EditPetWakeWords", MainSoftData.PetWakeWords
                , GetLang("多个唤醒词用逗号分隔，用纯中文，避免生僻字"))
            , "0,10,0,0", "", "petWake")
        this._petMics := PetMicrophones.Choices()
        micItems := ""
        for micName in this._petMics.names
            micItems .= this._PetMicItem(micName)
        micControl := '<StackPanel Orientation="Horizontal"><ComboBox Name="CmbPetMic" Width="' apiFieldWidth '" Height="32" VerticalContentAlignment="Center" FontSize="12" SelectedIndex="' (this._petMics.selected - 1) '" ToolTip="' this._XmlEsc(this._petMics.names[this._petMics.selected]) '">' micItems '</ComboBox>'
            . '<Button Name="BtnPetMicRefresh" Width="32" Height="32" MinWidth="32" MinHeight="32" Padding="0" Margin="6,0,0,0" VerticalAlignment="Center" FontFamily="' iconFont '" FontSize="15" Content="&#xE72C;" ToolTip="' this._XmlEsc(GetLang("刷新")) '"/></StackPanel>'
        petChat := card(GetLang("语音输入"), "麦克风"
            , row(GetLang("麦克风"), micControl, GetLang("用于桌宠唤醒、对话、语音打断和语音宏。跟随系统时优先使用默认通信设备，切换后下次开麦生效。"))
            . petDuration(GetLang("断句静音"), "EditPetSilentMs", MainSoftData.PetSilentMs
                , GetLang("说话停住这么久就当作一句说完，单位毫秒（300~3000）"))
            . petDuration(GetLang("最长听音"), "EditPetListenMs", MainSoftData.PetListenMs
                , GetLang("单句话最长采集时长，单位毫秒（3000~60000）"))
            , "0,10,0,0", "", "petChat")
        petVoice := card(GetLang("语音播报"), "说话"
            , tog(GetLang("说话"), "ChkPetTts", MainSoftData.PetTtsEnabled, GetLang("用本地语音把回复念出来；关掉只显示气泡"))
            . tog(GetLang("语音打断"), "ChkPetBarge", MainSoftData.PetBarge, GetLang("播报时开启麦克风，直接说话即可打断；周围人声也可能触发"))
            . sld(GetLang("语速"), "PetTtsSpeedCon", "EditPetTtsSpeed", MainSoftData.PetTtsSpeed, 50, 200, 1
                , GetLang("百分比，100 为原速（50~200）"))
            , "0,10,0,0", "", "petVoice")
        petPage := page("pet", twoCol(petCore . petWake . petChat . petVoice))

        ; ---------- 页：宏 ----------
        this._setSearchPage := "macro"
        floatOff := "`n`n" GetLang("填 0 时不浮动。")
        ; 路径类输入框宽度固定，长路径显示不全；悬停显示完整内容。
        ; ToolTip 绑定到 TextBox 自身的 Text，用户改路径后提示也跟着变。
        selfTip := ' ToolTip="{Binding Text, RelativeSource={RelativeSource Self}}"'
        ; 路径框统一用单行样式；宽度固定，长路径靠上面的 selfTip 悬停看全。
        pathBoxAttr := ' Style="{StaticResource RmtSingleLineTextBox}" Width="' optionWidth '" HorizontalAlignment="Left"'
        ; 音效路径填满选项区，右侧保留编辑按钮的位置。
        audioPathAttr := ' Style="{StaticResource RmtSingleLineTextBox}" HorizontalAlignment="Stretch" Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}" BorderBrush="{DynamicResource InputStroke}"'
        audioRows := row(GetLang("开始音效"), '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="350"/><ColumnDefinition Width="40"/></Grid.ColumnDefinitions><TextBox Name="StartTipAudioCon"' selfTip audioPathAttr ' Text="' this._XmlEsc(MainSoftData.StartTipAudio) '"/><Button Grid.Column="1" Name="BtnStartTipBrowse" Content="&#xE70F;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="8,0,0,0" Padding="0" ToolTip="' GetLang("编辑") '"/></Grid>')
            . row(GetLang("结束音效"), '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="350"/><ColumnDefinition Width="40"/></Grid.ColumnDefinitions><TextBox Name="EndTipAudioCon"' selfTip audioPathAttr ' Text="' this._XmlEsc(MainSoftData.EndTipAudio) '"/><Button Grid.Column="1" Name="BtnEndTipBrowse" Content="&#xE70F;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="8,0,0,0" Padding="0" ToolTip="' GetLang("编辑") '"/></Grid>')
            . row(GetLang("终止音效"), '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="350"/><ColumnDefinition Width="40"/></Grid.ColumnDefinitions><TextBox Name="StopTipAudioCon"' selfTip audioPathAttr ' Text="' this._XmlEsc(MainSoftData.StopTipAudio) '"/><Button Grid.Column="1" Name="BtnStopTipBrowse" Content="&#xE70F;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="8,0,0,0" Padding="0" ToolTip="' GetLang("编辑") '"/></Grid>')
        tzItems := [GetLang("当前时区")]
        Loop 15
            tzItems.Push("UTC+" (A_Index - 1))
        Loop 12
            tzItems.Push("UTC-" A_Index)
        tzIdx := 1
        if (MainSoftData.TimingTimezone != "local" && IsInteger(MainSoftData.TimingTimezone)) {
            tzOff := Integer(MainSoftData.TimingTimezone)
            if (tzOff >= 0 && tzOff <= 14)
                tzIdx := tzOff + 2
            else if (tzOff >= -12 && tzOff <= -1)
                tzIdx := 16 + Abs(tzOff)
        }
        kbdSlotRows := '<Border CornerRadius="6" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" Background="{DynamicResource CardBg}"><StackPanel Name="KbdSlotList">'
            . this._BuildKeyboardSlotItemsXaml(iconFont)
            . '</StackPanel></Border><StackPanel Orientation="Horizontal" Margin="0,8,0,0"><Button Name="BtnAddKbdSlot" Content="' GetLang("添加键盘") '" Padding="12,4"/></StackPanel>'
        keyboardSlotsCard := card(GetLang("多键盘"), "&#xE765;", kbdSlotRows, "0", "", "keyboardSlots")
        macroPage := page("macro", twoCol(
                keyboardSlotsCard
                . card(GetLang("通用"), "&#xE8D4;", tog(GetLang("仅前台运行宏"), "ChkForeground", MainSoftData.CheckForeground, GetLang("窗口不匹配则终止运行的宏"))
                    . tog(GetLang("自动松开修饰键"), "ChkAutoLoosen", MainSoftData.AutoLoosenModifier, GetLang("组合键触发前先松开修饰键"))
                    . tog(GetLang("连续触发"), "ChkContinuous", MainSoftData.ContinuousTrigger, GetLang("按住触发键期间允许连续触发"))
                    . cmb(GetLang("宏终止方式"), "CmbMacroStop", GetLangArr(["智能终止", "强制终止"]), MainSoftData.MacroStopType)
                    . cmb(GetLang("重复按下行为"), "CmbKeyDownDown", GetLangArr(["自动松开", "忽略重复按下", "允许重复按下"]), MainSoftData.KeyDownDownType)
                    . cmb(GetLang("定时时区"), "CmbTimingTimezone", tzItems, tzIdx)
                    . tog(GetLang("无变量提醒"), "ChkNoVariable", MainSoftData.NoVariableTip, GetLang("变量为空时提示")), "0", "", "trig")
                , card(GetLang("随机浮动"), "&#xE823;", num(GetLang("点击时间(%)"), "EditHoldFloat", MainSoftData.HoldFloat
                        , GetLang("按键指令点击时的按住时长（%）")
                        , GetLang("按键指令点击时长为 100 ms。填 10，按住约 90～110 ms；填 -10，按住约 90～100 ms。") floatOff)
                    . num(GetLang("每次间隔浮动"), "EditPreIntervalFloat", MainSoftData.PreIntervalFloat
                        , GetLang("多次点击、搜索等操作的重复间隔（%）")
                        , GetLang("搜索重试间隔为 500 ms。填 10，下次重试前约等 450～550 ms；填 -10，约等 450～500 ms。") floatOff)
                    . num(GetLang("间隔指令浮动"), "EditIntervalFloat", MainSoftData.IntervalFloat
                        , GetLang("间隔指令的等待时长（%）")
                        , GetLang("间隔指令设为 1000 ms。填 10，约等 900～1100 ms；填 -10，约等 900～1000 ms。") floatOff)
                    . num(GetLang("坐标X(px)"), "EditCoordXFloat", MainSoftData.CoordXFloat
                        , GetLang("鼠标目标坐标的水平偏移（像素）")
                        , GetLang("鼠标绝对移动的目标 X 为 400。填 10，X 在 390～410 间随机；填 -10，只向左浮动，X 为 390～400。") floatOff)
                    . num(GetLang("坐标Y浮动"), "EditCoordYFloat", MainSoftData.CoordYFloat
                        , GetLang("鼠标目标坐标的垂直偏移（像素）")
                        , GetLang("鼠标绝对移动的目标 Y 为 300。填 10，Y 在 290～310 间随机；填 -10，只向上浮动，Y 为 290～300。") floatOff), "0", "", "float")
                    . card(GetLang("音频"), "&#xE8D6;", audioRows, "0,10,0,0", "", "audio")))

        ; ---------- 页：指令录制 ----------
        this._setSearchPage := "record"
        recordCommon := card(GetLang("通用"), "&#xE7C8;", tog(GetLang("录制显示边框"), "ShowBorderCon", MainSoftData.RecordShowBorder, GetLang("录制时显示范围边框"))
                . tog(GetLang("录制浮窗"), "ShowToolbarCon", MainSoftData.RecordShowToolbar, GetLang("录制时显示暂停、继续和停止按钮"))
                . tog(GetLang("长按多次录制"), "HoldMutiCon", MainSoftData.RecordHoldMuti, GetLang("按住时连续录制"))
                . tog(GetLang("结束自动添加按键松开"), "AutoLoosenCon", MainSoftData.RecordAutoLoosen, GetLang("录制结束后补充松开指令"))
                . tog(GetLang("键盘录制"), "KeyboardTogCon", MainSoftData.RecordKeyboard, GetLang("记录键盘操作"))
                . tog(GetLang("鼠标录制"), "MouseTogCon", MainSoftData.RecordMouse, GetLang("记录鼠标操作"))
                . tog(GetLang("手柄录制"), "JoyTogCon", MainSoftData.RecordJoy, GetLang("记录手柄操作"))
                . tog(GetLang("后台化"), "BackgroundTogCon", MainSoftData.RecordBackground, GetLang("目标窗口不支持后台时指令无效")), "0", "", "recCommon")
        recordOptions := card(GetLang("选项"), "&#xE713;", cmb(GetLang("鼠标轨迹"), "MouseTrailModeCon", GetLangArr(["不录制", "关键点位", "关键点相对位移", "全量"]), MainSoftData.RecordMouseTrail, true)
                . num(GetLang("速度 (0~100)"), "MouseTrailSpeedCon", MainSoftData.RecordMouseTrailSpeed)
                . num(GetLang("手柄间隔(ms)"), "JoyIntervalCon", MainSoftData.RecordJoyInterval)
                . row(GetLang("目标窗口"), '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="' optionWidth '"/><ColumnDefinition Width="40"/></Grid.ColumnDefinitions><TextBox Name="BackgroundWinCon" IsReadOnly="True"' selfTip pathBoxAttr ' Text="' (SubStr(this._XmlEsc(String(MainSoftData.RecordBackgroundWin)), 1, 1) == "{" ? "{}" : "") this._XmlEsc(String(MainSoftData.RecordBackgroundWin)) '"/><Button Grid.Column="1" Name="BtnBgWinEdit" Content="&#xE70F;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="8,0,0,0" Padding="0" ToolTip="' GetLang("编辑目标窗口") '" AutomationProperties.Name="' GetLang("编辑目标窗口") '"/></Grid>'), "0", "", "recOptions")

        ; 录制页同样交给 AdaptiveColumns，不再写死左右列。
        recordPage := page("record", twoCol(recordCommon, recordOptions))

        ; ---------- 页：快捷键 ----------
        hotkeyGroups := [
            {title: "全局", glyph: "&#xEDA7;", defs: [
                {f: "GlobalSearchHotkey", l: "全局搜索", t: true, glyph: "&#xE721;"},
                {f: "SuspendHotkey", l: "软件休眠", t: true, glyph: "&#xE708;"},
                {f: "PauseHotkey", l: "暂停宏", t: false, glyph: "&#xE769;"},
                {f: "KillMacroHotkey", l: "终止宏", t: false, glyph: "&#xE71A;"},
                {f: "ToolRecordMacroHotKey", l: "指令录制", t: false, glyph: "&#xE7C8;"},
                {f: "ToolCheckHotkey", l: "鼠标信息", t: false, glyph: "&#xE962;"},
                {f: "VoiceInputHotkey", l: "按住说话", t: true, glyph: "&#xE720;"},
                {f: "PetHotkey", l: "桌宠", t: true}]},
            {title: "工具", glyph: "&#xE90F;", defs: ToolShortcutDefs()},
            {title: "调试", glyph: "&#xEBE8;", defs: [
                {f: "DebugRunHotkey", l: "播放/继续", t: true, glyph: "&#xE768;"},
                {f: "DebugStepOverHotkey", l: "步进", t: true, glyph: "&#xE76C;"},
                {f: "DebugStepHotkey", l: "步入", t: true, glyph: "&#xE70D;"},
                {f: "DebugStepOutHotkey", l: "步出", t: true, glyph: "&#xE70E;"},
                {f: "DebugRunToCursorHotkey", l: "运行到光标", t: true, path: "M 1,4 L 7,8 L 1,12 Z M 9,2 L 15,9 L 12,9 L 10.5,12 Z"},
                {f: "DebugToggleSkipHotkey", l: "跳过指令", t: true, glyph: "&#xE893;"},
                {f: "DebugRunAllHotkey", l: "运行", t: true, glyph: "&#xE768;"},
                {f: "DebugRestartHotkey", l: "重新执行", t: true, glyph: "&#xE777;"}]}
        ]
        this._setSearchPage := "hotkey"
        hotkeyCards := []
        hotkeyWidth := 160
        for hi, hg in hotkeyGroups {
            hb := ""
            for hdi, hd in hg.defs {
                hv := MainSoftData.HasProp(hd.f) ? String(MainSoftData.%hd.f%) : ""
                hdisp := hv == "" ? GetLang("无") : FormatHotkeyDisplay(hv)
                hotkeyRow := row(GetLang(hd.l), '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBox Name="Val_' hd.f '" Text="' this._XmlEsc(hdisp) '" Width="' hotkeyWidth '" Style="{StaticResource RmtSingleLineTextBox}" IsReadOnly="True" Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}" BorderBrush="{DynamicResource InputStroke}"/><Button Grid.Column="1" Name="BtnEdit_' hd.f '" Content="&#xE70F;" FontFamily="' iconFont '" ToolTip="' GetLang("录入快捷键") '" Width="32" MinWidth="32" Height="32" MinHeight="32" Margin="2,0,0,0" Padding="0"/></Grid>', , , , , , false, true)
                ; 行底分割线；搜索折叠该行时整格一起隐藏，避免留空线。
                hb .= '<Border BorderBrush="{DynamicResource ControlBorder}" BorderThickness="0,0,0,0.5"><Border.Style><Style TargetType="Border"><Style.Triggers><DataTrigger Binding="{Binding Visibility, ElementName=SetRow_Val_' hd.f '}" Value="Collapsed"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger></Style.Triggers></Style></Border.Style>' hotkeyRow '</Border>'
            }
            ; 宽屏两项一行，窄屏由 AdaptiveUniform 改单列；保留控件名与搜索索引。
            this._setHotkeyGridSeq += 1
            hb := '<UniformGrid Name="SetHotkeyGrid_' this._setHotkeyGridSeq '" Tag="SetHotkeyGroup" Columns="2">' hb '</UniformGrid>'
            if (hi == 3) {
                presetBar := '<StackPanel Orientation="Horizontal" Margin="0,0,0,8">'
                    . '<Button Name="BtnDebugPresetVSCode" Content="VS Code" Height="28" MinWidth="72" Margin="0,0,8,0" Padding="10,0"/>'
                    . '<Button Name="BtnDebugPresetJetBrains" Content="JetBrains" Height="28" MinWidth="80" Padding="10,0"/>'
                    . '</StackPanel>'
                hb := presetBar hb
            }
            mg := (hi == 3) ? "0,10,0,0" : "0"
            hotkeyCards.Push(card(GetLang(hg.title), hg.glyph, hb, mg, "", "hk" hi))
        }
        hotkeyPage := page("hotkey", twoCol(hotkeyCards[1] . hotkeyCards[2] . hotkeyCards[3]))

        ; ---------- 页：日志 ----------
        ; 通道只有两类；其余事件按级别并入「软件」。
        this._setSearchPage := "diagnostic"
        logChannelHelp := GetLang("软件自身的日志记在「软件」，宏运行过程记在「宏执行」。")
            . "`n" GetLang("级别表示写入该级别及以上的日志；选「关闭」则该通道不写。")
            . "`n" GetLang("单个文件超过 1 MB 会自动滚动，上一份保留为 .1.log。")
        logChannelRows := ""
        for def in RMTLogChannelDefs() {
            sel := RMTLogLevelsChoice(RMTLogChannelSelected(def.key))
            tip := def.key == "system" ? logChannelHelp : GetLang("宏运行过程、网络触发以及宏监视器里显示的内容。")
            logChannelRows .= seg(GetLang(def.label), "LogChannel_" def.key, sel, tip)
        }
        ; 一张卡：级别决定「记不记」，提示方式决定「提不提醒」，目录与查看入口一并放这里。
        logRows := logChannelRows
        logRows .= radio(GetLang("警告提示"), "LogWarnMode", MainSoftData.LogWarnMode
            , GetLang("警告的提示方式。") "`n" GetLang("不提示：只写日志。") "`n" GetLang("气泡：托盘提示，2 秒自动消失。") "`n" GetLang("弹窗：需要手动关闭。"))
        logRows .= radio(GetLang("错误提示"), "LogErrorMode", MainSoftData.LogErrorMode
            , GetLang("错误的提示方式。") "`n" GetLang("不提示：只写日志。") "`n" GetLang("气泡：托盘提示，2 秒自动消失。") "`n" GetLang("弹窗：带现场信息与反馈入口。"))
        logRows .= row(GetLang("日志目录"), '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="' optionWidth '"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><TextBox Name="LogDirCon"' selfTip pathBoxAttr ' Text="' this._XmlEsc(CMDLogPathDisplay(MainSoftData.LogDir)) '"/><Button Name="BtnLogDirBrowse" Grid.Column="1" Content="' GetLang("浏览") ' ↗" Width="76" Height="32" Margin="8,0,0,0" Padding="6,0"/></Grid>'
            , GetLang("日志文件保存位置。") "`n" GetLang("默认是软件所在目录下的 Log。把整个 RMT 文件夹换个位置后，会自动改到新目录，不用重新选择。"))
        logRows .= row(GetLang("查看日志"), '<Button Name="BtnLogCenter" Content="' GetLang("打开日志中心") ' ↗" HorizontalAlignment="Left" Padding="10,0"/>')
        logPage := page("diagnostic", twoCol(card(GetLang("日志"), "&#xE81C;", logRows, "0", "", "logChannels")))

        ; ---------- 页：界面 ----------
        ; 自定义界面：面板下拉的数据源（浮窗宏模块）
        uiFoldNames := []
        try {
            uiTable := UIMacroGui.DefaultTable()
            if (uiTable) {
                ; 下拉序号与设计器/位置设置一致：按本表浮窗模块顺序
                for i, f in GetKindFolds(uiTable, "Panel") {
                    nm := Trim(String(f.Remark))
                    uiFoldNames.Push(nm == "" ? (GetLang("面板") " " i) : (i ". " nm))
                }
            }
        }
        if (uiFoldNames.Length == 0)
            uiFoldNames.Push(GetLang("面板") " 1")
        this._setSearchPage := "trigger"
        wheelCard := card(GetLang("轮盘宏-轮盘"), "&#xEB05;", tog(GetLang("固定位置"), "WheelFixedPosCon", MainSoftData.FixedMenuWheel, GetLang("固定在屏幕中下方"))
                    . tog(GetLang("显示扇区名称"), "WheelShowTooltipCon", MainSoftData.MenuWheelShowTooltip, GetLang("悬停显示扇区名称"))
                    . cmb(GetLang("选择模式"), "WheelSelectModeCon", GetLangArr(["点击选择", "划线选择"]), MainSoftData.MenuWheelSelectMode)
                    . sld(GetLang("轮盘大小"), "WheelScaleCon", "WheelScaleVal", MainSoftData.MenuWheelScale, 50, 200, 10)
                    . sld(GetLang("背景可见度"), "WheelAlphaCon", "WheelAlphaVal", MainSoftData.MenuWheelAlpha, 0, 100, 1, GetLang("0 为完全透明，100 为完全不透明。")), "0", "", "wheel")
        uiPanelCard := card(GetLang("宏浮窗"), "&#xE737;", tog(GetLang("界面激活时显示"), "UIPanelShowOnActiveCon", MainSoftData.UIPanelShowOnActive)
                    . sld(GetLang("按钮宽度"), "UIPanelBtnWidthCon", "UIPanelBtnWidthVal", MainSoftData.UIPanelBtnWidth, 40, 250, 5)
                    . sld(GetLang("按钮高度"), "UIPanelBtnHeightCon", "UIPanelBtnHeightVal", MainSoftData.UIPanelBtnHeight, 20, 60, 2)
                    . sld(GetLang("每行个数"), "UIPanelColsCon", "UIPanelColsVal", MainSoftData.UIPanelCols, 1, 6, 1)
                    . cmb(GetLang("自定义面板"), "UIPanelCustomFoldCon", uiFoldNames, 1)
                    . row(GetLang("自定义界面"), '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Button Name="BtnEditUIPanelCustom" Content="' GetLang("界面编辑") '" HorizontalAlignment="Left" Padding="10,0"/><Button Grid.Column="1" Name="BtnResetUIPanelCustom" Content="' GetLang("恢复自动") '" HorizontalAlignment="Left" Padding="10,0" Margin="8,0,0,0"/></Grid>'), "0", "", "uipanel")
        varMonitorPos := GetVariableMonitorPosition()
        varMonitorCard := card(GetLang("变量监视器"), "VariableMonitor", tog(GetLang("交互"), "VarMonitorInteractCon", MainSoftData.VarListenInteractive, GetLang("开启后可双击修改变量值；关闭时内容穿透，标题栏仍可操作。"))
                . num(GetLang("位置 X"), "VarMonitorXCon", varMonitorPos.x)
                . num(GetLang("位置 Y"), "VarMonitorYCon", varMonitorPos.y)
                . sld(GetLang("窗口宽度"), "VarMonitorWidthCon", "VarMonitorWidthVal", MainSoftData.VarListenWidth, 320, 1200, 10)
                . sld(GetLang("窗口高度"), "VarMonitorHeightCon", "VarMonitorHeightVal", MainSoftData.VarListenHeight, 320, 1200, 10)
                . sld(GetLang("背景可见度"), "VarMonitorAlphaCon", "VarMonitorAlphaVal", this._ConvertSettingSliderValue("VarListenTransparency", MainSoftData.VarListenTransparency), 0, 100, 1, GetLang("0 为完全透明，100 为完全不透明。")), "0", "", "varMonitor")
        macroMonitorCard := card(GetLang("宏监视器"), "MacroMonitor", tog(GetLang("显示按键"), "CmdTipShowKeysCon", MainSoftData.CMDShowKeys)
                . tog(GetLang("远程隐藏"), "MonitorHideRemoteCon", MainSoftData.MonitorHideFromRemote, GetLang("开启后宏监视器和状态球不会出现在远程桌面、录屏中，搜图也不会截到它们。关闭时远程可见，但搜图可能被监视器遮挡。"))
                . num(GetLang("显示位置 X"), "CmdTipPosXCon", MainSoftData.CMDPosX)
                . num(GetLang("显示位置 Y"), "CmdTipPosYCon", MainSoftData.CMDPosY)
                . sld(GetLang("显示宽度"), "CmdTipWidthCon", "CmdTipWidthVal", MainSoftData.CMDWidth, 320, 800, 5)
                . sld(GetLang("显示高度"), "CmdTipHeightCon", "CmdTipHeightVal", MainSoftData.CMDHeight, 320, 600, 5)
                . sld(GetLang("背景可见度"), "CmdTipAlphaCon", "CmdTipAlphaVal", this._ConvertSettingSliderValue("CMDTransparency", MainSoftData.CMDTransparency), 0, 100, 1, GetLang("0 为完全透明，100 为完全不透明。")), "0", "", "cmdTip")
        countdownCard := card(GetLang("时间-倒计时"), "&#xE916;", cmb(GetLang("样式"), "CountDownStyleCon", GetLangArr(["时分秒", "智能", "秒"]), MainSoftData.CountDownStyle)
                        . tog(GetLang("显示名称"), "CountDownShowNameCon", MainSoftData.CountDownShowName)
                        . tog(GetLang("显示背景"), "CountDownShowBackgroundCon", MainSoftData.CountDownShowBackground)
                        . tog(GetLang("补零"), "CountDownPadCon", MainSoftData.CountDownPadZero, GetLang("如 1:30:9 显示为 01:30:09；仅秒不补"))
                        . sld(GetLang("背景可见度"), "CountDownBackgroundAlphaCon", "CountDownBackgroundAlphaVal", MainSoftData.CountDownBackgroundAlpha, 0, 100, 1, GetLang("0 为完全透明，100 为完全不透明。"))
                        . sld(GetLang("字体大小"), "CountDownFontCon", "CountDownFontVal", MainSoftData.CountDownFontSize, 8, 72, 1), "0,18,0,0", "", "countdown")
        ; 宏监视器与倒计时作为一组参与分栏，保持同列上下顺序。
        monitorCountdownGroup := '<StackPanel VerticalAlignment="Top">' macroMonitorCard countdownCard '</StackPanel>'
        peripheralCard := card(GetLang("外设"), "&#xE7FC;"
            , cmb(GetLang("显示类型"), "CmbPeripheralMode", GetLangArr(["不显示", "键盘", "键鼠", "键鼠游戏", "手柄"]), PeripheralHost.DisplayIndex(), false, GetLang("实时显示按键和鼠标操作，输入密码前请关闭。"))
            . cmb(GetLang("按键类型"), "CmbPeripheralKeyType", GetLangArr(["物理+宏按键", "物理按键", "宏按键"]), MainSoftData.PeripheralKeyType)
            . tog(GetLang("显示桌宠"), "ChkPeripheralShowPet", MainSoftData.PeripheralShowPet)
            . sld(GetLang("显示大小"), "PeripheralScaleCon", "PeripheralScaleVal", MainSoftData.PeripheralScale, 40, 150, 1, "40% – 150%")
            , "0", "", "peripheral")
        triggerPage := page("trigger", twoCol(wheelCard . uiPanelCard . varMonitorCard . monitorCountdownGroup . peripheralCard))

        ; ---------- 页：主题 ----------
        tcMap := (MainSoftData.HasProp("ThemeColors") && IsObject(MainSoftData.ThemeColors)) ? MainSoftData.ThemeColors : AppThemeUtil.NewColorMapFromPreset(AppThemeUtil.GetDefaultPreset())
        themeList := AppThemeUtil.GetThemeList()
        themeNames := []
        themeIdx := 0
        for ti, tp in themeList {
            themeNames.Push(AppThemeUtil.ThemeDisplayName(tp))
            if (tp.Key == MainSoftData.AppTheme)
                themeIdx := ti - 1
        }
        ; 主题颜色格子：按用途分组显示（背景 / 文字 / 控件 / 状态），
        ; 每组前一行小标题，组内用 UniformGrid 等分格子。
        ; 列数交给引擎按可用宽度调（AdaptiveUniform），宽屏 3 列、窄屏 2 或 1 列。
        ; 槽位按 Group 分组渲染，颜色项增删只需改 ColorDefs，这里不用动。
        ; 所有分组放进同一个共享尺寸作用域：标签列（SharedSizeGroup="PaletteLabel"）
        ; 跨组取统一宽度，各组的色值框与色块才会左右对齐。
        ; 之前每组各自是一个作用域，标签长度不同的组之间就错开了。
        paletteBody := '<StackPanel Grid.IsSharedSizeScope="True">'
        paletteGroups := []
        paletteByGroup := Map()
        for slot, cd in AppThemeUtil.ColorDefs {
            grp := cd.HasProp("Group") && cd.Group != "" ? cd.Group : GetLang("其他")
            if (!paletteByGroup.Has(grp)) {
                paletteByGroup[grp] := []
                paletteGroups.Push(grp)
            }
            paletteByGroup[grp].Push({slot: slot, def: cd})
        }
        paletteIdx := 0
        for grp in paletteGroups {
            paletteIdx += 1
            ; 组标题：第一组不加上间距，后续组留 12；标题用次要色小字，不抢内容
            topMargin := paletteIdx == 1 ? "0" : "14"
            paletteBody .= '<TextBlock Text="' this._XmlEsc(grp) '" FontSize="12" FontWeight="SemiBold"'
                . ' Foreground="{DynamicResource TextSub}" Margin="0,' topMargin ',0,2"/>'
            paletteBody .= '<UniformGrid Name="SetPaletteGrid_' paletteIdx '" Columns="3">'
            for item in paletteByGroup[grp] {
                cd := item.def
                slot := item.slot
                col := tcMap.Has(cd.Key) ? tcMap[cd.Key] : "#FF000000"
                slotName := GetLang(cd.Label)
                usesTip := ""
                if (cd.HasProp("Uses") && cd.Uses.Length) {
                    useList := ""
                    for i, use in cd.Uses
                        useList .= (i == 1 ? "" : GetLang("、")) GetLang(use)
                    usesTip := GetLang("用途：") useList
                }
                tipAttr := usesTip == "" ? "" : ' ToolTip="' this._XmlEsc(usesTip) '"'
                paletteBody .= '<Grid Margin="0,4,12,4" HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto" SharedSizeGroup="PaletteLabel"/><ColumnDefinition Width="' optionWidth '"/><ColumnDefinition Width="35"/></Grid.ColumnDefinitions><Grid VerticalAlignment="Center"' tipAttr '><Grid.ColumnDefinitions><ColumnDefinition Width="24"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><Grid Width="16" Height="16" HorizontalAlignment="Left" VerticalAlignment="Center" IsHitTestVisible="False"><TextBlock Text="&#xE790;" FontFamily="' iconFont '" FontSize="14" FontWeight="Normal" Foreground="{DynamicResource TextMain}" HorizontalAlignment="Center" VerticalAlignment="Center"/></Grid><TextBlock Grid.Column="1" Text="' this._XmlEsc(slotName) '" VerticalAlignment="Center" FontSize="13" FontWeight="Normal" Foreground="{DynamicResource TextMain}"/></Grid><TextBox Grid.Column="1" Name="PaletteText_' slot '" Style="{StaticResource RmtSingleLineTextBox}" Width="' optionWidth '" Text="' this._XmlEsc(col) '" IsReadOnly="True"/><Border Grid.Column="2" Name="PalettePreview_' slot '" Width="28" Height="28" CornerRadius="{DynamicResource ControlRadius}" HorizontalAlignment="Right" Background="' this._XmlEsc(col) '" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" Cursor="Arrow"/></Grid>'
            }
            paletteBody .= '</UniformGrid>'
        }
        paletteBody .= '</StackPanel>'
        themeUser := AppThemeUtil.IsUserThemeKey(MainSoftData.AppTheme)
        themeUserAttr := themeUser ? "True" : "False"
        ; 新建=从默认主题复制；重命名/删除仅用户主题（图标按钮，避免文字挤出可视区）
        themeManageBtns := '<Button Name="BtnSettingThemeNew" Content="&#xE710;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="4,0,0,0" Padding="0" Cursor="Hand" ToolTip="' this._XmlEsc(GetLang("新建主题")) '" AutomationProperties.Name="' this._XmlEsc(GetLang("新建主题")) '" Background="{DynamicResource ControlBg}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<Button Name="BtnSettingThemeRename" Content="&#xE8AC;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="4,0,0,0" Padding="0" Cursor="Hand" ToolTip="' this._XmlEsc(GetLang("重命名")) '" AutomationProperties.Name="' this._XmlEsc(GetLang("重命名")) '" IsEnabled="' themeUserAttr '" Background="{DynamicResource ControlBg}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
            . '<Button Name="BtnSettingThemeDelete" Content="&#xE74D;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Margin="4,0,0,0" Padding="0" Cursor="Hand" ToolTip="' this._XmlEsc(GetLang("删除")) '" AutomationProperties.Name="' this._XmlEsc(GetLang("删除")) '" IsEnabled="' themeUserAttr '" Background="{DynamicResource ControlBg}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1"/>'
        this._setSearchPage := "appearance"
        themePage := page("appearance"
            , twoCol(
                card(GetLang("主题方案"), "&#xE790;", cmb(GetLang("选择主题"), "ThemePresetCon", themeNames, themeIdx, true
                    , GetLang("点 + 从默认新建用户主题；用户主题可重命名或删除。"), , , , themeManageBtns), "0", "", "theme")
                , card(GetLang("字体"), "&#xE8D2;", appearanceBody, "0", "", "font")
            )
            . card(GetLang("主题颜色"), "&#xE790;", paletteBody, "0,10,0,0", "", "palette")
        )

        ; ---------- 页：AI 助手 ----------
        aiProviderNames := []
        for ap in AiAssist.Providers
            aiProviderNames.Push(GetLang(ap["name"]))
        aiAccessNames := []
        for al in AiAssist.AccessLabels
            aiAccessNames.Push(GetLang(al))
        aiModelXaml := ""
        for mi in AiAssist.ModelListArr() {
            chosen := MainSoftData.AiProvider == "local" && mi == MainSoftData.AiModel
            aiModelXaml .= '<ComboBoxItem Content="' this._XmlEsc(String(mi)) '"' (chosen ? ' IsSelected="True"' : '') '/>'
        }
        this._setSearchPage := "extensions"
        knowledgeRow := '<StackPanel Orientation="Horizontal"><TextBlock Name="AiKnowledgeDate" Text="' this._XmlEsc(AiUserKnowledge.Status()) '" Width="' optionWidth '" TextWrapping="Wrap" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/>'
        for entry in [["Refresh", "E72C", GetLang("刷新")], ["File", "E8A5", GetLang("添加文件")], ["Directory", "E8F4", GetLang("添加目录")],
            ["Index", "E8FD", GetLang("打开索引清单")], ["Folder", "E8DA", GetLang("打开目录")]] {
            tip := this._XmlEsc(entry[3])
            glyph := '<TextBlock Text="&#x' entry[2] ';" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            if (entry[1] == "File")
                glyph := '<Grid Width="20" Height="20">' glyph '<Border Background="{DynamicResource InputBg}" CornerRadius="5" Width="10" Height="10" HorizontalAlignment="Right" VerticalAlignment="Bottom"><TextBlock Text="&#xE710;" FontSize="9" HorizontalAlignment="Center" VerticalAlignment="Center"/></Border></Grid>'
            gap := entry[1] == "Refresh" ? 8 : 6
            knowledgeRow .= '<Button Name="BtnKnowledge' entry[1] '" FontFamily="' iconFont '" FontSize="15" Width="32" Height="32" MinWidth="32" MinHeight="32" Padding="0" Margin="' gap ',0,0,0" ToolTip="' tip '" AutomationProperties.Name="' tip '">' glyph '</Button>'
        }
        knowledgeRow .= '</StackPanel>'
        aiCard := card(GetLang("若小兔"), "&#xE99A;", cmb(GetLang("模型商"), "AiProviderCon", aiProviderNames, AiAssist.ProviderIndex(MainSoftData.AiProvider) - 1, true)
                    . '<StackPanel Name="AiRemoteFields" IsEnabled="' (MainSoftData.AiProvider == "local" ? "False" : "True") '" Opacity="' (MainSoftData.AiProvider == "local" ? "0.5" : "1") '">'
                    . row(GetLang("API URL"), '<TextBox Name="AiBaseUrlCon" Width="' apiFieldWidth '" HorizontalAlignment="Left" Text="' this._XmlEsc(MainSoftData.AiApiBaseUrl) '" Height="32" MinHeight="32" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>')
                    . row(GetLang("API Key"), '<PasswordBox Name="AiApiKeyCon" Width="' apiFieldWidth '" HorizontalAlignment="Left" Password="' this._XmlEsc(MainSoftData.AiApiKey) '" Height="32" MinHeight="32" VerticalContentAlignment="Center" FontSize="12" Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>')
                    . '</StackPanel><TextBlock Name="AiLocalHint" Text="' this._XmlEsc(GetLang("Ollama 支持局域网地址，API Key 可留空，自动补全 /v1 并获取模型。")) '" TextWrapping="Wrap" Margin="0,6,0,8" Foreground="{DynamicResource TextSub}" Visibility="' (MainSoftData.AiProvider == "ollama" ? "Visible" : "Collapsed") '"/>'
                    . row(GetLang("模型列表"), '<Grid HorizontalAlignment="Left"><Grid.ColumnDefinitions><ColumnDefinition Width="' optionWidth '"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><ComboBox Name="AiModelCon" IsEditable="True" Text="' this._XmlEsc(MainSoftData.AiModel) '" Height="32" MinHeight="32" VerticalContentAlignment="Center" FontSize="12" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1">' aiModelXaml '</ComboBox><Button Grid.Column="1" Name="BtnAiRefreshModels" Content="&#xE72C;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Padding="0" Margin="8,0,0,0" ToolTip="' this._XmlEsc(GetLang("刷新")) '"/></Grid>')
                    . cmb(GetLang("写入权限"), "AiAccessCon", aiAccessNames, MainSoftData.AiAccessMode, false, ""
                        , ["只能读取文件和配置。", "写入仅限软件目录。", "读写不限路径，可执行命令和脚本。"], 132)
                    . row(GetLang("自定义知识库"), knowledgeRow), "0", "", "aiAssist")

        this._setSearchPage := "extensions"
        ; 自定义目标紧跟下拉框；空值占位由 WPF 绑定控制，输入时不修改实际文本。
        targetCustom := '<Grid Name="TranslateTargetCustomHost" Width="200" Margin="8,0,0,0" Visibility="' (MainSoftData.TranslateTarget == "自定义" ? "Visible" : "Collapsed") '">'
            . '<TextBox Name="TranslateTargetCustomCon" Style="{StaticResource RmtSingleLineTextBox}" Text="' this._XmlEsc(MainSoftData.TranslateTargetCustom) '" Width="200" Height="32" MinHeight="32" VerticalContentAlignment="Center" FontSize="12" Background="{DynamicResource InputBg}" Foreground="{DynamicResource InputText}" CaretBrush="{DynamicResource InputText}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '<TextBlock Text="' this._XmlEsc(GetLang("请输入目标语言")) '" Margin="6,0,6,0" VerticalAlignment="Center" FontSize="12" Foreground="{DynamicResource TextSub}" IsHitTestVisible="False"><TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=TranslateTargetCustomCon}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers></Style></TextBlock.Style></TextBlock></Grid>'
        translateCard := card(GetLang("翻译模块"), "&#xE8F2;",
            cmb(GetLang("模型"), "TranslateEngineCon", GetLangArr(TranslateCommand.Engines), CurrentCommandChoiceIndex(MainSoftData.TranslateEngine, TranslateCommand.Engines), true)
            . cmb(GetLang("设备"), "TranslateDeviceCon", GetLangArr(TranslateCommand.Devices), CurrentCommandChoiceIndex(MainSoftData.TranslateDevice, TranslateCommand.Devices), true)
            . cmb(GetLang("目标语言"), "TranslateTargetCon", GetLangArr(TranslateCommand.Targets), CurrentCommandChoiceIndex(MainSoftData.TranslateTarget, TranslateCommand.Targets), true, , , , , targetCustom)
            . row(GetLang("术语表"), '<StackPanel Orientation="Horizontal"><TextBlock Name="TranslateGlossarySummary" Text="' this._XmlEsc(Format(GetLang("已配置 {} 条术语"), TranslateCommand.ParseGlossary(MainSoftData.TranslateGlossary).Length)) '" Foreground="{DynamicResource TextSub}" VerticalAlignment="Center" Margin="0,0,10,0"/><Button Name="BtnTranslateGlossary" Content="&#xE70F;" FontFamily="' iconFont '" FontSize="14" Width="32" Height="32" MinWidth="32" MinHeight="32" Padding="0" ToolTip="' GetLang("编辑") '" AutomationProperties.Name="' GetLang("编辑") '"/></StackPanel>')
            . num(GetLang("翻译超时(ms)"), "EditTranslateTimeout", MainSoftData.TranslateTimeoutMs, GetLang("本地模型的翻译时限；AI翻译使用指令中的超时设置。")), "0", "", "translate")
        LoadLiveSubtitleSettings()
        tcAudioIdx := (_tcAudioSource == "mic" ? 2 : (_tcAudioSource == "both" ? 3 : 1))
        tcLanguages := [], tcLanguageIdx := 1, tcLanguage := SubtitleLanguage()
        for index, code in SubtitleLanguages() {
            tcLanguages.Push(code == "whisper" ? "Whisper Base" : (code == "zh-en" ? GetLang("中英混合") : SttEngine.LanguageModels[code].label))
            if (code == tcLanguage)
                tcLanguageIdx := index
        }
        liveSubtitleCard := card(GetLang("实时字幕"), "&#xE7F4;",
            '<TextBlock Text="' this._XmlEsc(GetLang("字幕使用「翻译」中的模型、设备、目标语言和术语表。选择 AI 通道时，识别出的文字会发送到配置的 AI 服务。")) '" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}" Margin="0,0,0,8"/>'
            . cmb(GetLang("声音来源"), "CmbLiveSubtitleAudioSource", GetLangArr(["电脑声音", "麦克风", "全部接收"]), tcAudioIdx)
            . cmb(GetLang("识别语言"), "CmbLiveSubtitleLanguage", tcLanguages, tcLanguageIdx)
            . num(GetLang("字幕字号"), "EditLiveSubtitleFontSize", _tcFontSize, GetLang("实时字幕悬浮窗字体大小 (10-36)。")), "0,10,0,0", "", "live_subtitle")
        moduleCard := card(GetLang("模块设置"), "&#xEA86;", cmb(GetLang("Excel打开方式"), "CmbExcelBackend", GetLangArr(["C# DLL", "AHK（兼容）"]), MainSoftData.ExcelBackend, false, ""
                        , ["默认方式，优先连接已打开的工作簿。", "使用原有 AHK 读写方式。"], 132), "0,10,0,0", "", "modules")
        extensionPage := page("extensions", twoCol(aiCard, translateCard . liveSubtitleCard . moduleCard))

        ; 设置页的唯一清单见 _SettingPageDefs：导航、页签切换、搜索、绑定都从那里取，
        ; 各处各写一份，漏一项就是整页空白（桌宠页就这么白过）。
        ; ---------- 组装：左侧导航 + 右侧页面 ----------
        navDefs := this._SettingPageDefs()
        ; 脏状态现在按「项」记录（控件名 → 页），页签是否带星号需反查该页有没有被改过。
        dirtyPages := Map()
        if (this.HasOwnProp("_settingDirty") && IsObject(this._settingDirty)) {
            for _, pid in this._settingDirty
                dirtyPages[pid] := true
        }
        navAll := ""
        for ni, nd in navDefs
            navAll .= navItem(nd[1], nd[2], GetLang(nd[3]) (dirtyPages.Has(nd[1]) ? " *" : ""), ni == 1)
        pagesAll := behaviorPage . petPage . macroPage . recordPage . triggerPage . hotkeyPage . themePage . extensionPage . logPage
        ; 左侧导航底部「还原本页」：把当前设置页的字段恢复默认值。
        ; 搜索时隐藏（那时所有页混在一起，没有「当前页」的概念）。
        resetNavBtn := '<Button Name="BtnSetPageReset" Content="' this._XmlEsc(GetLang("还原本页")) '" Margin="8,8,8,8" Height="32" MinHeight="32" HorizontalAlignment="Stretch" Cursor="Hand" Visibility="Visible" Background="Transparent" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<Button.Template><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>'
            . '<Button.ToolTip><ToolTip Placement="Mouse" HorizontalOffset="12" VerticalOffset="-8" Padding="11,9" Background="{DynamicResource DropdownBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1">'
            . '<TextBlock MaxWidth="320" TextWrapping="Wrap" FontSize="12" Foreground="{DynamicResource TextMain}" Text="' this._XmlEsc(GetLang("把当前设置页的所有项恢复为默认值，不影响其它页。")) '"/>'
            . '</ToolTip></Button.ToolTip></Button>'
        settingsXaml := '<Grid ' ns '><Grid.Resources>' navStyle . styles '</Grid.Resources>'
            ; 导航列宽改为 Auto + 下限：写死 153 时其它语言的长文案只能靠 Viewbox 缩字号，
            ; 缩到小得看不清。Auto 让列按最长项撑开，MinWidth 保证短语言时不塌陷。
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="Auto" MinWidth="120" MaxWidth="220"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            ; 左侧导航做成 L2 内嵌卡片，与右栏内容同底，不再整列刷 SidebarColor。
            . '<Border Margin="8,6,4,10" Padding="0,4,0,0" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" CornerRadius="{DynamicResource CardRadius}" SnapsToDevicePixels="True"><Grid><Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>'
            . '<ScrollViewer Grid.Row="0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel>' navAll . '</StackPanel></ScrollViewer>'
            . '<StackPanel Grid.Row="1">' resetNavBtn '</StackPanel></Grid></Border>'
            . '<Grid Grid.Column="1"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            ; 搜索框与内容区左右对齐：内容区左缘 = ScrollViewer 的 5 + page() 的 12 = 17。
            ; 右侧要让出滚动条的宽度（约 17），否则搜索框会比内容区右缘多出一截。
            ; 占位提示与输入文字起点对齐。
            ; 与其它输入框一致，显式绑定主题色：RmtSingleLineTextBox 只定义内边距，
            ; 不改色，不写这些属性就会用引擎内置的默认配色，不跟随主题。
            . '<Grid Margin="17,8,29,4"><TextBox Name="SetSearch" Style="{StaticResource RmtSingleLineTextBox}" VerticalContentAlignment="Center" FontSize="12" Height="32" MinHeight="32" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/>'
            . '<TextBlock Name="SetSearchHint" Text="' this._XmlEsc(GetLang("搜索设置")) '" IsHitTestVisible="False" Margin="6,0,8,0" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/></Grid>'
            . '<TextBlock Grid.Row="1" Name="SetSearchEmpty" Visibility="Collapsed" Text="' this._XmlEsc(GetLang("没有匹配的设置")) '" Margin="21,4,29,0" Foreground="{DynamicResource TextSub}"/>'
            . '<ScrollViewer Grid.Row="2" Margin="5,0,0,0" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"><StackPanel>' pagesAll . '</StackPanel></ScrollViewer>'
            . '</Grid></Grid>'
        this._pendingSettings := pendingPages
        this._settingLayouts := Map()
        Add(settingsXaml)

        ; 两列布局交给引擎自适应：宽度够就并排，窄了自动改单列。
        ; 上限传 0 表示不限制，内容区横向铺满。
        loop this._adaptiveSeq
            ; 参数：最小列宽|列间距|最多列数|未用。列数上限放到 3，
            ; 宽屏可以排三列，窄屏（掌机）自动降到 2 列或 1 列。
            layout("SetAdaptive_" A_Index, "AdaptiveColumns", colMinW "|18|3|0")
        ; 主题颜色格子的列数同样按宽度自适应：每格至少 340，容纳标签、默认宽度色值框和色块，
        ; 宽屏最多 3 列。窄屏（掌机）会降到 2 列或 1 列。
        ; 主题颜色每组一个 UniformGrid，按宽度自适应列数（宽屏 3 列、窄屏减少）。
        ; 组数由 ColorDefs 的 Group 决定，这里按 paletteIdx 逐个启用。
        loop paletteIdx
            layout("SetPaletteGrid_" A_Index, "AdaptiveUniform", "340|3")
        ; 卡片内开关组：CellMin 作下限，引擎还会按子项实测宽度取更大值再决定列数。
        ; 这样外层只剩一列、卡片被拉宽时，也不会在格子不够宽时硬排两列裁掉右侧。
        switchCellMin := rowLabelWidth + 26 + 80 + helpReserve + 24
        loop this._setSwitchGridSeq
            layout("SetSwitchGrid_" A_Index, "AdaptiveUniform", switchCellMin "|2")
        ; 快捷键组同样按宽度在 1～2 列间切换。
        hotkeyCellMin := rowLabelWidth + 26 + hotkeyWidth + 40 + helpReserve + 24
        loop this._setHotkeyGridSeq
            layout("SetHotkeyGrid_" A_Index, "AdaptiveUniform", hotkeyCellMin "|2")

        layout(name, prop, value) {
            this._settingLayouts[name] := {ControlName:name, PropertyName:prop, Value:value}
        }
        this._ApplySettingLayout(behaviorPage)

        ; ---- 事件 ----
        this._Bind("BtnSetPageReset", "Click", ObjBindMethod(this, "OnSettingPageReset"))
        this._Bind("CmbLiveSubtitleLanguage", "SelectionChanged", (*) => SetSubtitleLanguage(Integer(this.ui.Query("CmbLiveSubtitleLanguage>SelectedIndex")) + 1))
        this._Bind("CmbLiveSubtitleAudioSource", "SelectionChanged", (*) => ApplyLiveSubtitleSettings(, ["system", "mic", "both"][Integer(this.ui.Query("CmbLiveSubtitleAudioSource>SelectedIndex")) + 1]))
        this._Bind("EditLiveSubtitleFontSize", "LostFocus", (*) => ApplyLiveSubtitleSettings(this.ui.Query("EditLiveSubtitleFontSize")))
        this._Bind("EditHoldFloat", "LostFocus", ObjBindMethod(this, "OnIntEdit", "HoldFloat"))
        this._Bind("EditPreIntervalFloat", "LostFocus", ObjBindMethod(this, "OnIntEdit", "PreIntervalFloat"))
        this._Bind("EditIntervalFloat", "LostFocus", ObjBindMethod(this, "OnIntEdit", "IntervalFloat"))
        this._Bind("EditCoordXFloat", "LostFocus", ObjBindMethod(this, "OnIntEdit", "CoordXFloat"))
        this._Bind("EditCoordYFloat", "LostFocus", ObjBindMethod(this, "OnIntEdit", "CoordYFloat"))
        this._Bind("EditMutiThreadNum", "LostFocus", ObjBindMethod(this, "OnIntEdit", "MutiThreadNum"))
        this._Bind("EditMutiThreadNum", "SelectionChanged", ObjBindMethod(this, "OnIntEdit", "MutiThreadNum"))
        this._Bind("EditTranslateTimeout", "LostFocus", ObjBindMethod(this, "OnSettingBoundedIntText", "TranslateTimeoutMs", 1000, 3600000))
        ; 网络宏端口原先没有任何绑定，改了既不落盘也不生效。按 1-65535 校验并回填。
        this._Bind("EditNetPort", "LostFocus", ObjBindMethod(this, "OnSettingBoundedIntText", "NetworkPort", 1, 65535))
        this._Bind("CmbFont", "SelectionChanged", ObjBindMethod(this, "OnComboText", "FontType"))
        this._Bind("ChkBootStart", "Click", OnBootStartChanged)
        this._Bind("ChkAdminStart", "Click", OnAdminStartChanged)
        this._Bind("ChkForeground", "Click", ObjBindMethod(this, "OnCheckEdit", "CheckForeground"))
        this._Bind("ChkBGMouseCursor", "Click", ObjBindMethod(this, "OnCheckEdit", "BGMouseCursor"))
        this._Bind("ChkAutoLoosen", "Click", ObjBindMethod(this, "OnCheckEdit", "AutoLoosenModifier"))
        this._Bind("ChkContinuous", "Click", ObjBindMethod(this, "OnCheckEdit", "ContinuousTrigger"))
        this._Bind("ChkNoVariable", "Click", ObjBindMethod(this, "OnCheckEdit", "NoVariableTip"))
        this._Bind("ChkMacroGroups", "Click", ObjBindMethod(this, "OnCheckEdit", "ShowMacroGroups"))
        this._Bind("ChkSplitBranch", "Click", ObjBindMethod(this, "OnCheckEdit", "SplitBranch"))
        this._Bind("ChkModalSubGui", "Click", ObjBindMethod(this, "OnCheckEdit", "IsModalSubGui"))
        this._Bind("ChkDataReport", "Click", ObjBindMethod(this, "OnCheckEdit", "IsDataReport"))
        this._Bind("ChkEnableStatusReport", "Click", ObjBindMethod(this, "OnCheckEdit", "EnableStatusReport"))
        this._Bind("ChkRegisterCliCommand", "Click", ObjBindMethod(this, "OnCheckEdit", "RegisterCliCommand"))
        this._Bind("CmbLang", "SelectionChanged", ObjBindMethod(this, "OnLangChanged"))
        this._Bind("CmbPreferredEditor", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "PreferredMacroEditor"))
        this._Bind("CmbScreenShot", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "ScreenShotType"))
        this._Bind("CmbOCRModel", "SelectionChanged", ObjBindMethod(this, "OnOcrModel"))
        this._Bind("CmbOCRLanguage", "SelectionChanged", ObjBindMethod(this, "OnOcrLanguage"))
        this._Bind("CmbOcrLayout", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "OcrLayout"))
        this._Bind("BtnRefreshOcr", "Click", ObjBindMethod(this, "_RefreshOcrLanguage", true))
        this._Bind("CmbOCRType", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "OCRTypeValue"))
        this._Bind("CmbExcelBackend", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "ExcelBackend"))
        this._Bind("CmbSearchImage", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "SearchImageType"))
        this._Bind("ChkSearchImageAdaptive", "Click", ObjBindMethod(this, "OnCheckEdit", "SearchImageAdaptive"))
        this._Bind("CmbTriggerJoyType", "SelectionChanged", ObjBindMethod(this, "OnTriggerJoyTypeChanged"))
        this._Bind("CmbJoyType", "SelectionChanged", ObjBindMethod(this, "OnComboText", "JoyType"))
        this._Bind("ChkJoyLtRtAsButton", "Click", ObjBindMethod(this, "OnCheckEdit", "JoyLtRtAsButton"))
        this._Bind("CmbKeyDownDown", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "KeyDownDownType"))
        this._Bind("CmbRemarkAuto", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "RemarkAutoType"))
        this._Bind("CmbMacroStop", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "MacroStopType"))
        this._Bind("CmbTimingTimezone", "SelectionChanged", ObjBindMethod(this, "OnTimingTimezoneChanged"))
        this._Bind("BtnStartTipBrowse", "Click", ObjBindMethod(this, "OnSettingAudioBrowse", "StartTipAudio"))
        this._Bind("BtnEndTipBrowse", "Click", ObjBindMethod(this, "OnSettingAudioBrowse", "EndTipAudio"))
        this._Bind("BtnStopTipBrowse", "Click", ObjBindMethod(this, "OnSettingAudioBrowse", "StopTipAudio"))
        this._Bind("StartTipAudioCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "StartTipAudio"))
        this._Bind("EndTipAudioCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "EndTipAudio"))
        this._Bind("StopTipAudioCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "StopTipAudio"))
        ; ---- 设置中心：左侧导航 ----
        for pid in this._SettingPageIds()
            this._Bind("SetNav_" pid, "Click", ObjBindMethod(this, "OnSettingNavClick", pid))
        this._Bind("SetSearch", "TextChanged", ObjBindMethod(this, "OnSettingSearch"))

        ; ---- 设置中心：仅「日志中心」仍为独立查看窗口（非设置项）----
        this._Bind("BtnLogCenter", "Click", (*) => LogCenterGui.ShowGui())
        this._Bind("BtnEditUIPanelCustom", "Click", (*) => OpenUIPanelCustomDesigner(this))
        this._Bind("KbdSlotList", "PreviewMouseMove", ObjBindMethod(this, "OnKeyboardSlotDragMove"))
        this._Bind("KbdSlotList", "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnKeyboardSlotDragEnd"))
        for slot in KeyboardSlotManager.Instance().GetSlots() {
            this._Bind("KbdSlotAlias_" slot, "LostFocus", ObjBindMethod(this, "OnKeyboardSlotAliasLostFocus", slot))
            this._Bind("KbdSlotDrag_" slot, "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnKeyboardSlotDragStart", slot))
            this._Bind("BtnBindKbdSlot_" slot, "Click", ObjBindMethod(this, "OnBindKeyboardSlotClick", slot))
            this._Bind("BtnClearKbdSlot_" slot, "Click", ObjBindMethod(this, "OnClearKeyboardSlotClick", slot))
            this._Bind("BtnRemoveKbdSlot_" slot, "Click", ObjBindMethod(this, "OnRemoveKeyboardSlotClick", slot))
        }
        this._Bind("BtnAddKbdSlot", "Click", ObjBindMethod(this, "OnAddKeyboardSlotClick"))
        this._Bind("BtnResetUIPanelCustom", "Click", (*) => ResetUIPanelCustomSchema(this))

        ; ---- 设置中心：指令录制 ----
        this._Bind("ShowBorderCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordShowBorder"))
        this._Bind("ShowToolbarCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordShowToolbar"))
        this._Bind("HoldMutiCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordHoldMuti"))
        this._Bind("AutoLoosenCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordAutoLoosen"))
        this._Bind("BackgroundTogCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordBackground"))
        this._Bind("BackgroundWinCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "RecordBackgroundWin"))
        this._Bind("BtnBgWinEdit", "Click", (*) => MyFrontInfoGui.ShowGui(XamlValueBridge(this.ui, "BackgroundWinCon")))
        this._Bind("KeyboardTogCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordKeyboard"))
        this._Bind("MouseTogCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordMouse"))
        this._Bind("MouseTrailModeCon", "SelectionChanged", ObjBindMethod(this, "OnComboIndex0", "RecordMouseTrail"))
        this._Bind("MouseTrailSpeedCon", "LostFocus", ObjBindMethod(this, "OnIntEdit", "RecordMouseTrailSpeed"))
        this._Bind("JoyTogCon", "Click", ObjBindMethod(this, "OnCheckEdit", "RecordJoy"))
        this._Bind("JoyIntervalCon", "LostFocus", ObjBindMethod(this, "OnIntEdit", "RecordJoyInterval"))

        ; ---- 设置中心：快捷键（录入经既有 MyEditHotkeyGui 链路）----
        for hg in hotkeyGroups
            for hd in hg.defs
                this._Bind("BtnEdit_" hd.f, "Click", ObjBindMethod(this, "OnSettingEditHotkey", hd.f, hd.t))
        this._Bind("BtnDebugPresetVSCode", "Click", ObjBindMethod(this, "OnApplyDebugHotkeyPreset", "vscode"))
        this._Bind("BtnDebugPresetJetBrains", "Click", ObjBindMethod(this, "OnApplyDebugHotkeyPreset", "jetbrains"))

        ; ---- 设置中心：日志通道 ----
        for def in RMTLogChannelDefs() {
            for i in RMTLogLevelChoices() {
                idx := A_Index - 1
                this._Bind("LogChannel_" def.key "_" idx, "Click", ObjBindMethod(this, "OnLogLevelSegmentClick", def.key, idx))
            }
        }
        for i in RMTNotifyModeNames() {
            idx := A_Index - 1
            this._Bind("LogWarnMode_" idx, "Click", ObjBindMethod(this, "OnLogNotifyModeClick", "LogWarnMode", idx))
            this._Bind("LogErrorMode_" idx, "Click", ObjBindMethod(this, "OnLogNotifyModeClick", "LogErrorMode", idx))
        }
        this._Bind("BtnLogDirBrowse", "Click", ObjBindMethod(this, "OnSettingLogDirBrowse"))
        this._Bind("LogDirCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "LogDir"))

        ; ---- 设置中心：宏监视器 ----
        this._Bind("CmdTipPosXCon", "LostFocus", ObjBindMethod(this, "OnIntEdit", "CMDPosX"))
        this._Bind("CmdTipPosYCon", "LostFocus", ObjBindMethod(this, "OnIntEdit", "CMDPosY"))
        this._Bind("CmdTipShowKeysCon", "Click", ObjBindMethod(this, "OnCheckEdit", "CMDShowKeys"))
        this._Bind("MonitorHideRemoteCon", "Click", ObjBindMethod(this, "OnCheckEdit", "MonitorHideFromRemote"))

        this._Bind("VarMonitorInteractCon", "Click", ObjBindMethod(this, "OnCheckEdit", "VarListenInteractive"))
        for axis in ["X", "Y"]
            this._Bind("VarMonitor" axis "Con", "LostFocus", ObjBindMethod(this, "OnVariableMonitorPosition"))

        ; ---- 设置中心：界面 ----
        this._Bind("WheelFixedPosCon", "Click", ObjBindMethod(this, "OnCheckEdit", "FixedMenuWheel"))
        this._Bind("WheelShowTooltipCon", "Click", ObjBindMethod(this, "OnCheckEdit", "MenuWheelShowTooltip"))
        this._Bind("WheelSelectModeCon", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "MenuWheelSelectMode"))
        this._Bind("UIPanelShowOnActiveCon", "Click", ObjBindMethod(this, "OnCheckEdit", "UIPanelShowOnActive"))
        this._Bind("CountDownStyleCon", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "CountDownStyle"))
        this._Bind("CountDownPadCon", "Click", ObjBindMethod(this, "OnCheckEdit", "CountDownPadZero"))
        this._Bind("CountDownShowNameCon", "Click", ObjBindMethod(this, "OnCheckEdit", "CountDownShowName"))
        this._Bind("CountDownShowBackgroundCon", "Click", ObjBindMethod(this, "OnCheckEdit", "CountDownShowBackground"))
        this._Bind("CmbPetMode", "SelectionChanged", ObjBindMethod(this, "OnComboIndex0", "ShowPet"))
        this._Bind("ChkPeripheralShowPet", "Click", ObjBindMethod(this, "OnCheckEdit", "PeripheralShowPet"))
        this._Bind("CmbPeripheralKeyType", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "PeripheralKeyType"))
        this._Bind("CmbPeripheralMode", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "PeripheralDisplayType"))
        this._Bind("EditPetWeatherCity", "LostFocus", ObjBindMethod(this, "_CommitPetWeatherCity"))
        this._Bind("ChkPetFullscreen", "Click", ObjBindMethod(this, "OnCheckEdit", "PetHideFullscreen"))
        this._Bind("ChkPetButtons", "Click", ObjBindMethod(this, "OnCheckEdit", "PetShowButtons"))
        this._Bind("ChkPetSayKind", "Click", ObjBindMethod(this, "OnCheckEdit", "PetSayKind"))
        this._Bind("ChkPetWake", "Click", ObjBindMethod(this, "OnCheckEdit", "PetWake"))
        this._Bind("EditPetWakeWords", "LostFocus", ObjBindMethod(this, "OnTextEdit", "PetWakeWords"))
        this._Bind("EditPetSilentMs", "LostFocus", ObjBindMethod(this, "OnPetIntEdit", "PetSilentMs", 300, 3000))
        this._Bind("EditPetListenMs", "LostFocus", ObjBindMethod(this, "OnPetIntEdit", "PetListenMs", 3000, 60000))
        this._Bind("CmbPetMic", "SelectionChanged", ObjBindMethod(this, "OnPetMicSelected"))
        this._Bind("BtnPetMicRefresh", "Click", ObjBindMethod(this, "RefreshPetMics", true))
        this._Bind("ChkPetBarge", "Click", ObjBindMethod(this, "OnCheckEdit", "PetBarge"))
        this._Bind("ChkPetTts", "Click", ObjBindMethod(this, "OnCheckEdit", "PetTtsEnabled"))
        this._Bind("ChkSharedCopy", "Click", ObjBindMethod(this, "OnCheckEdit", "SharedCopy"))

        for spec in MainWin.SettingSliders {
            this._Bind(spec[2], "ValueChanged", ObjBindMethod(this, "OnSettingSlider", spec[1], spec[3], spec[4], spec[5]))
            this._Bind(spec[3], "LostFocus", ObjBindMethod(this, "OnSettingNumText", spec[1], spec[2], spec[4], spec[5]))
        }

        ; ---- 设置中心：界面缩放 / AI 助手 ----
        for percent in RMT_UiScalePresets
            this._Bind("ThemeUiScaleCon_" percent, "Click", ObjBindMethod(this, "OnSettingUiScale", percent))
        this._Bind("AiProviderCon", "SelectionChanged", ObjBindMethod(this, "OnAiProviderChanged"))
        this._Bind("BtnYoloTrain", "Click", (*) => YoloTraining.Open(this.ui.wpfHwnd))
        this._Bind("BtnYoloExport", "Click", (*) => YoloModelTransfer.Run(true, this.ui.wpfHwnd))
        this._Bind("BtnYoloImport", "Click", (*) => YoloModelTransfer.Run(false, this.ui.wpfHwnd))
        this._Bind("YoloDeviceCon", "SelectionChanged", ObjBindMethod(this, "OnYoloSettingChoice"))
        this._Bind("TranslateEngineCon", "SelectionChanged", ObjBindMethod(this, "OnTranslateSettingChoice", "TranslateEngine", TranslateCommand.Engines))
        this._Bind("TranslateDeviceCon", "SelectionChanged", ObjBindMethod(this, "OnTranslateSettingChoice", "TranslateDevice", TranslateCommand.Devices))
        this._Bind("TranslateTargetCon", "SelectionChanged", ObjBindMethod(this, "OnTranslateSettingChoice", "TranslateTarget", TranslateCommand.Targets))
        this._Bind("TranslateTargetCustomCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "TranslateTargetCustom"))
        this._Bind("BtnTranslateGlossary", "Click", ObjBindMethod(this, "OnTranslateGlossary"))
        this._Bind("AiBaseUrlCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "AiApiBaseUrl"))
        this._Bind("AiApiKeyCon", "LostFocus", ObjBindMethod(this, "OnTextEdit", "AiApiKey"))
        this._Bind("AiModelCon", "LostFocus", ObjBindMethod(this, "OnAiModelChanged"))
        this._Bind("AiAccessCon", "SelectionChanged", ObjBindMethod(this, "OnComboIndex", "AiAccessMode"))
        for action in ["Refresh", "File", "Directory", "Index", "Folder"]
            this._Bind("BtnKnowledge" action, "Click", ObjBindMethod(AiUserKnowledge, "Action", StrLower(action)))
        this._Bind("BtnAiRefreshModels", "Click", ObjBindMethod(this, "OnAiRefreshModels"))

        ; ---- 设置中心：主题（预设 + 颜色 1~14）----
        this._Bind("ThemePresetCon", "SelectionChanged", ObjBindMethod(this, "OnSettingThemeChanged"))
        this._Bind("BtnSettingThemeNew", "Click", ObjBindMethod(this, "OnSettingThemeNew"))
        this._Bind("BtnSettingThemeRename", "Click", ObjBindMethod(this, "OnSettingThemeRename"))
        this._Bind("BtnSettingThemeDelete", "Click", ObjBindMethod(this, "OnSettingThemeDelete"))
        loop AppThemeUtil.ColorDefs.Length
            this._Bind("PalettePreview_" A_Index, "MouseLeftButtonDown", ObjBindMethod(this, "OnSettingPickColor", A_Index))
        this._InitSettingModuleSpecs()
        this._BindSettingModuleResets()
        this._RefreshAllSettingModules(behaviorPage)
        this._RefreshSettingDirtyState()
    }

    _PreloadSettingPage() {
        for id in this._SettingPageIds() {
            if (this._pendingSettings.Has(id)) {
                this._EnsureSettingPage(id)
                return
            }
        }
    }

    _ApplySettingLayout(xaml) {
        updates := []
        for name, item in this._settingLayouts
            if InStr(xaml, ' Name="' name '"')
                updates.Push(item)
        if (updates.Length)
            this.ui.BatchUpdate(updates)
    }

    _EnsureSettingPage(id) {
        if (!this._pendingSettings.Has(id))
            return
        xaml := this._pendingSettings.Delete(id)
        this.ui.Update("SetPage_" id, "AddXamlItem", xaml)
        this._ApplySettingLayout(xaml)
        switch id {
            case "appearance":
                this._RenderSettingPalette()
                this._UpdateSettingThemeManageButtons()
            case "extensions":
                this._RefreshAiSettingsUi()
                this._RefreshTranslateSettingsUi()
            case "diagnostic":
                this._PaintAllLevelSegments()
        }
        this._RefreshAllSettingModules(xaml)
        ; 首次绑定时延迟页还没有控件，只给新插入的具名控件补挂已有事件。
        pos := 1
        while (pos := RegExMatch(xaml, ' Name="(\w+)"', &match, pos)) {
            pos += match.Len
            if (this.ui.events.Has(match[1]))
                for evt in this.ui.events[match[1]]
                    this.ui.BindEventBatched(match[1], evt)
        }
    }
