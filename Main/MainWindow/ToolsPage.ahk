
    ; ============ 工具页 ============
    BuildToolTab() {
        ; §23 Panel_ 编号 = TableInfo 位置：表集合新增「网络宏」后 Tool 起顺延 +1，改按 Symbol 动态取位
        p := "Panel_" GetTableIndexByID("Tool")
        Add := (x) => this.ui.Update(p, "AddXamlItem", x)

        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        iconFont := 'Segoe Fluent Icons, Segoe MDL2 Assets'
        field(label, name, value) {
            return '<Grid Margin="0,0,32,10"><Grid.ColumnDefinitions><ColumnDefinition Width="' CmdEditorForm.LabelWidth() '"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . CmdEditorForm.LabelXaml(label)
                . '<TextBox Grid.Column="1" Name="' name '" Text="' this._XmlEsc(value) '" Style="{StaticResource RmtSingleLineTextBox}" Height="26" MinHeight="26" VerticalContentAlignment="Center" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/></Grid>'
        }
        processField(key, label) {
            return field(RTrim(label, " ：:"), "TxtTool" key, MouseProcessMonitor.Text(key))
        }
        card(title, glyph, body, margin := "0", headerRight := "") {
            glyphXaml := glyph == "" ? "" : '<TextBlock Text="' glyph '" FontFamily="' iconFont '" Foreground="{DynamicResource TitleBarForeground}" FontSize="13" Margin="0,0,7,0" VerticalAlignment="Center"/>'
            ; 与设置页卡片一致：外边距只保留左右，上下恒为 0、底边固定 10，
            ; 这样同一列里的卡片上下之间总有 10 的间隔。
            parts := StrSplit(margin == "" ? "0" : margin, ",")
            mLeft := parts.Length >= 1 ? Trim(parts[1]) : "0"
            mRight := parts.Length >= 3 ? Trim(parts[3]) : "0"
            cardGap := mLeft ",0," mRight ",10"
            return '<Border Margin="' cardGap '" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource OutlineStroke}" TextElement.Foreground="{DynamicResource TextMain}" BorderThickness="1" CornerRadius="{DynamicResource CardRadius}" Padding="0">'
                . '<Grid><Grid.RowDefinitions><RowDefinition Height="30"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
                . '<Border Background="{DynamicResource TitleBarColor}" CornerRadius="{DynamicResource CardHeaderRadius}" Padding="12,0"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><StackPanel Orientation="Horizontal" VerticalAlignment="Center">' glyphXaml '<TextBlock Text="' this._XmlEsc(title) '" FontWeight="Bold" Foreground="{DynamicResource TitleBarForeground}" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">' headerRight '</StackPanel></Grid></Border>'
                . '<Grid Grid.Row="1" Margin="14,12,14,4">' body '</Grid></Grid></Border>'
        }
        toolBtn(name, glyph, text, tip := "") {
            measure := name "IconMeasure"
            tipXaml := tip == "" ? "" : ' ToolTip="' this._XmlEsc(tip) '"'
            return '<Button Name="' name '"' tipXaml ' Width="140" Height="80" MinHeight="80" Padding="10,6" Margin="0,0,12,8" Background="{DynamicResource ControlBg}" Foreground="{DynamicResource TextMain}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" Cursor="Hand">'
                ; 用同字号的两行文本测量图标区，卡片固定 140×80。
                . '<StackPanel HorizontalAlignment="Center" VerticalAlignment="Center"><Grid HorizontalAlignment="Center" Margin="0,0,0,6"><TextBlock Name="' measure '" Text="&#x200B;&#xA;&#x200B;" Visibility="Hidden"/><Viewbox Width="{Binding ActualHeight, ElementName=' measure '}" Height="{Binding ActualHeight, ElementName=' measure '}"><TextBlock Text="' glyph '" FontFamily="' iconFont '"/></Viewbox></Grid><TextBlock Text="' this._XmlEsc(text) '" TextWrapping="Wrap" TextAlignment="Center"/></StackPanel></Button>'
        }

        monitorBody := '<Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            . '<StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,12" VerticalAlignment="Center"><TextBlock Text="&#xE962;" FontFamily="' iconFont '" Foreground="{DynamicResource TextLink}" Margin="0,0,7,0" VerticalAlignment="Center"/><TextBlock Text="' GetLang("鼠标信息：") '" FontWeight="Bold" VerticalAlignment="Center"/><TextBlock Name="TxtToolCheckKey" Text="' FormatHotkeyDisplay(MainSoftData.ToolCheckHotkey) '" Opacity="0.65" Margin="9,0,8,0" VerticalAlignment="Center"/><CheckBox Name="ChkToolCheck" Style="{StaticResource ToolSwitch}"/> </StackPanel>'
            . '<UniformGrid Grid.Row="1" Columns="4">'
            . field("屏幕坐标", "TxtMousePos", MainSoftData.PosStr)
            . field("客户区坐标", "TxtWinPos", MainSoftData.WinPosStr)
            . field("窗口位置", "TxtWinOrigin", MainSoftData.WinOriginStr)
            . field("窗口宽高", "TxtWinSize", MainSoftData.WinSizeStr)
            . field("窗口标题", "TxtProcessTile", MainSoftData.ProcessTile)
            . field("进程名", "TxtProcessName", MainSoftData.ProcessName)
            . field("窗口类", "TxtProcessClass", MainSoftData.ProcessClass)
            . field("进程 PID", "TxtProcessPid", MainSoftData.ProcessPid)
            . field("句柄 Id", "TxtProcessId", MainSoftData.ProcessId)
            . field("位置颜色", "TxtColor", MainSoftData.Color)
            . processField("StartTimeVar", "启动时间：")
            . processField("UptimeVar", "运行时长：")
            . processField("CpuVar", "CPU 占用：")
            . processField("GpuVar", "GPU 占用：") '</UniformGrid></Grid>'

        softwareBody := '<WrapPanel>' toolBtn("BtnFileCheck", "&#xE8B7;", GetLang("文件校验"), OnClickFileCheckHelpBtn())
            . toolBtn("BtnToolShareRepo", "&#xE753;", GetLang("共享仓库"), GetLang("浏览和下载社区分享的宏配置。"))
            . toolBtn("BtnToolUpdate", "&#xE895;", GetLang("检查更新"), GetLang("检查新版本并按提示下载更新。"))
            . toolBtn("BtnToolBugFeedback", "&#xE7BA;", GetLang("Bug 反馈"), GetLang("提交软件问题，支持附带截图和日志。"))
            . toolBtn("BtnToolFeatureRequest", "&#xE8F2;", GetLang("需求建议"), GetLang("提交功能需求和改进建议。"))
            . '</WrapPanel>'
        textBody := '<WrapPanel>' toolBtn("BtnStt", "&#xE720;", GetLang("语音输入"))
            . toolBtn("BtnTextShot", "&#xE7A8;", GetLang("截图取字"))
            . toolBtn("BtnTextImage", "&#xE8B9;", GetLang("图片取字"))
            . toolBtn("BtnTranslateShot", "&#xF2B7;", GetLang("截图翻译"))
            . toolBtn("BtnTranslateImage", "&#xF2B7;", GetLang("图片翻译"))
            . toolBtn("BtnTextTranslate", "&#xF2B7;", GetLang("文本翻译"))
            . toolBtn("BtnTextDiff", "&#xE8F1;", GetLang("文本对比")) '</WrapPanel>'
        imageBody := '<WrapPanel>' toolBtn("BtnToolScreenshot", "&#xE722;", GetLang("截图"))
            . toolBtn("BtnImageCompress", "&#xE8B3;", GetLang("压缩"))
            . toolBtn("BtnImageEditor", "&#xE790;", GetLang("图片编辑")) '</WrapPanel>'
        generalBody := '<WrapPanel>' toolBtn("BtnToolFreePaste", "&#xE70B;", GetLang("自由贴"))
            . toolBtn("BtnFileManage", "&#xE8B7;", GetLang("文件管理"))
            . toolBtn("BtnDiskClean", "&#xE7F1;", GetLang("磁盘清理"))
            . toolBtn("BtnQrDecode", "&#xED14;", GetLang("二维码识别"))
            . toolBtn("BtnQrGenerate", "&#xED14;", GetLang("二维码生成")) '</WrapPanel>'

        toolXaml := '<StackPanel ' ns ' Margin="2,2,3,10" TextElement.Foreground="{DynamicResource TextMain}"><StackPanel.Resources>'
            . '<Style x:Key="ToolSwitch" TargetType="CheckBox"><Setter Property="Margin" Value="0"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><StackPanel Orientation="Horizontal"><Border x:Name="Track" Width="34" Height="18" CornerRadius="9" Background="{DynamicResource ControlBorder}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><Ellipse x:Name="Thumb" Width="12" Height="12" Fill="{DynamicResource ControlBg}" HorizontalAlignment="Left" Margin="2"/></Border><ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/></StackPanel><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/></Trigger><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchHoverBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchPressBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionPressBg}"/></MultiTrigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
            . '</StackPanel.Resources>'
            . card(GetLang("监视"), "&#xE7B3;", monitorBody)
            . card(GetLang("软件"), "&#xE8A5;", softwareBody)
            . card(GetLang("文本"), "&#xEF60;", textBody)
            . card(GetLang("图片"), "&#xE8B9;", imageBody)
            . card(GetLang("通用"), "&#xE713;", generalBody) '</StackPanel>'
        Add(toolXaml)
        if (!A_IsCompiled) {
            Add(this._FluentPickerXaml())
            this._InitFluentPicker()
        }
        this._Bind("BtnFileCheck", "Click", (*) => SelfCheckMissingFiles())
        this._Bind("BtnToolUpdate", "Click", (*) => RmtUpdate.Check(false, this.ui.wpfHwnd))
        this._Bind("BtnToolBugFeedback", "Click", (*) => FeedbackGui.ShowGui("bug"))
        this._Bind("BtnToolFeatureRequest", "Click", (*) => FeedbackGui.ShowGui("idea"))
        this._Bind("BtnToolShareRepo", "Click", (*) => Run("https://forum.ruomengtu.com/c/share/61"))
        this._Bind("ChkToolCheck", "Click", OnToolCheckHotkey)
        this._Bind("BtnTextShot", "Click", OnToolTextFilterScreenShot)
        this._Bind("BtnTextImage", "Click", OnToolTextFilterSelectImage)
        this._Bind("BtnTranslateShot", "Click", (*) => StartToolTextCapture(ToolTranslateText))
        this._Bind("BtnTranslateImage", "Click", (*) => ReadToolImageText(ToolTranslateText))
        this._Bind("BtnTextTranslate", "Click", (*) => ToolTextTranslateGui.ShowGui())
        this._Bind("BtnTextDiff", "Click", (*) => ToolTextDiffGui.ShowGui())
        this._Bind("BtnImageCompress", "Click", (*) => ToolImageGui.ShowGui("compress"))
        this._Bind("BtnImageEditor", "Click", (*) => ToolImageGui.ShowGui("editor"))
        this._Bind("BtnToolScreenshot", "Click", OnToolScreenShot)
        this._Bind("BtnToolFreePaste", "Click", OnToolFreePaste)
        this._Bind("BtnFileManage", "Click", (*) => ToolFileGui.ShowGui())
        this._Bind("BtnDiskClean", "Click", (*) => ToolDiskGui.ShowGui())
        this._Bind("BtnQrDecode", "Click", (*) => ToolQrGui.ShowGui("decode"))
        this._Bind("BtnQrGenerate", "Click", (*) => ToolQrGui.ShowGui("generate"))
        this._Bind("BtnStt", "Click", (*) => SttGui.ShowGui())

        UIControls.ToolCheck := CtrlAdapter("ChkToolCheck", this.ui, "IsChecked")
        MainSoftData.ToolMousePosCtrl := CtrlAdapter("TxtMousePos", this.ui, "Text")
        MainSoftData.ToolMouseWinPosCtrl := CtrlAdapter("TxtWinPos", this.ui, "Text")
        MainSoftData.ToolWinOriginCtrl := CtrlAdapter("TxtWinOrigin", this.ui, "Text")
        MainSoftData.ToolProcessTileCtrl := CtrlAdapter("TxtProcessTile", this.ui, "Text")
        MainSoftData.ToolProcessNameCtrl := CtrlAdapter("TxtProcessName", this.ui, "Text")
        MainSoftData.ToolProcessClassCtrl := CtrlAdapter("TxtProcessClass", this.ui, "Text")
        MainSoftData.ToolProcessPidCtrl := CtrlAdapter("TxtProcessPid", this.ui, "Text")
        MainSoftData.ToolProcessIdCtrl := CtrlAdapter("TxtProcessId", this.ui, "Text")
        MainSoftData.ToolWinSizeCtrl := CtrlAdapter("TxtWinSize", this.ui, "Text")
        MainSoftData.ToolColorCtrl := CtrlAdapter("TxtColor", this.ui, "Text")
        MainSoftData.ToolProcessMetricsCtrls := Map()
        for fieldName in ProcessInfo.MouseMetrics
            MainSoftData.ToolProcessMetricsCtrls[fieldName] := CtrlAdapter("TxtTool" fieldName, this.ui, "Text")

        this.ui.Update("ChkToolCheck", "IsChecked", MainSoftData.IsToolCheck ? "True" : "False")
        ; 配置恢复为开启时也启动采集，不能只恢复开关外观。
        SetTimer(SetToolCheckInfo, MainSoftData.IsToolCheck ? 100 : 0)
    }
