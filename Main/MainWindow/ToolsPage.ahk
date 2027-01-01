
    ; ============ 工具页 ============
    BuildToolTab() {
        ; §23 Panel_ 编号 = TableInfo 位置：表集合新增「网络宏」后 Tool 起顺延 +1，改按 Symbol 动态取位
        p := "Panel_" GetTableIndexByID("Tool")
        Add := (x) => this.ui.Update(p, "AddXamlItem", x)

        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        iconFont := 'Segoe Fluent Icons, Segoe MDL2 Assets'
        field(label, name, value) {
            return '<Grid Margin="0,0,8,8" HorizontalAlignment="Stretch"><Grid.ColumnDefinitions><ColumnDefinition Width="' CmdEditorForm.LabelWidth() '"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . CmdEditorForm.LabelXaml(label)
                . '<TextBox Grid.Column="1" Name="' name '" Text="' this._XmlEsc(value) '" Style="{StaticResource RmtSingleLineTextBox}" Height="26" MinHeight="26" VerticalContentAlignment="Center" Foreground="{DynamicResource InputText}" Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1"/></Grid>'
        }
        processField(key, label) {
            return field(RTrim(label, " ：:"), "TxtTool" key, MouseProcessMonitor.Text(key))
        }
        card(title, glyph, body, margin := "0", headerRight := "") {
            ; 与设置页同一套卡片层次：L2 面 + 轻描边 + 弱标题条，不用 L1 铬色。
            glyphXaml := glyph == "" ? "" : '<TextBlock Text="' glyph '" FontFamily="' iconFont '" Foreground="{DynamicResource TextLink}" FontSize="13" Margin="0,0,8,0" VerticalAlignment="Center"/>'
            parts := StrSplit(margin == "" ? "0" : margin, ",")
            mLeft := parts.Length >= 1 ? Trim(parts[1]) : "0"
            mRight := parts.Length >= 3 ? Trim(parts[3]) : "0"
            cardGap := mLeft ",0," mRight ",12"
            return '<Border ' ns ' Margin="' cardGap '" Background="{DynamicResource ControlBg}" BorderBrush="{DynamicResource ControlBorder}" TextElement.Foreground="{DynamicResource TextMain}" BorderThickness="1" CornerRadius="{DynamicResource CardRadius}" Padding="0">'
                . '<Grid><Grid.RowDefinitions><RowDefinition Height="36"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
                . '<Border Background="{DynamicResource FoldHeaderBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="0,0,0,1" CornerRadius="{DynamicResource CardHeaderRadius}" Padding="12,0"><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><StackPanel Orientation="Horizontal" VerticalAlignment="Center">' glyphXaml '<TextBlock Text="' this._XmlEsc(title) '" FontWeight="SemiBold" FontSize="13" Foreground="{DynamicResource TextMain}" VerticalAlignment="Center"/></StackPanel><StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">' headerRight '</StackPanel></Grid></Border>'
                . '<Grid Grid.Row="1" Margin="12,8,12,8">' body '</Grid></Grid></Border>'
        }
        ; 卡片内容网格：按钮与监视字段各用一份 UniformGrid，列数交给引擎 AdaptiveUniform。
        this._toolUniformSeq := 0
        this._toolUniformSpecs := []
        uniformBody(cells, cellMin, maxCols) {
            this._toolUniformSeq += 1
            this._toolUniformSpecs.Push(cellMin "|" maxCols)
            return '<UniformGrid Name="ToolUniform_' this._toolUniformSeq '" Columns="' maxCols '">' cells '</UniformGrid>'
        }
        toggles := Map("BtnStt", true, "BtnTextShot", true, "BtnTranslateShot", true, "BtnLiveSubtitle", true)
        toolBtn(name, glyph, text, tip := "", minWidth := 120) {
            kind := toggles.Has(name) ? "ToggleButton" : "Button"
            style := toggles.Has(name) ? "ToolTileToggle" : "ToolTileBtn"
            tipXaml := tip == "" ? "" : ' ToolTip="' this._XmlEsc(tip) '"'
            ; 固定宽度改为最小宽度：格子变宽时按钮跟着铺满，窄屏由 AdaptiveUniform 减列。
            return '<' kind ' Name="' name '" Style="{DynamicResource ' style '}"' tipXaml ' MinWidth="' minWidth '" Height="80" MinHeight="80" Padding="10,8" Margin="4" HorizontalAlignment="Stretch" Cursor="Hand">'
                . '<StackPanel HorizontalAlignment="Center" VerticalAlignment="Center"><TextBlock Text="' glyph '" FontFamily="' iconFont '" FontSize="32" HorizontalAlignment="Center" Margin="0,0,0,6"/><TextBlock Text="' this._XmlEsc(text) '" TextWrapping="Wrap" TextAlignment="Center"/></StackPanel></' kind '>'
        }

        monitorBody := '<Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            . '<StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,12" VerticalAlignment="Center"><TextBlock Text="&#xE962;" FontFamily="' iconFont '" Foreground="{DynamicResource TextLink}" Margin="0,0,7,0" VerticalAlignment="Center"/><TextBlock Text="' GetLang("鼠标信息：") '" FontWeight="Bold" VerticalAlignment="Center"/><TextBlock Name="TxtToolCheckKey" Text="' FormatHotkeyDisplay(MainSoftData.ToolCheckHotkey) '" Opacity="0.65" Margin="9,0,8,0" VerticalAlignment="Center"/><CheckBox Name="ChkToolCheck" Style="{StaticResource ToolSwitch}"/> </StackPanel>'
            . '<Grid Grid.Row="1">' uniformBody(
                field("屏幕坐标", "TxtMousePos", MainSoftData.PosStr)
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
                . processField("GpuVar", "GPU 占用："), 280, 4) '</Grid></Grid>'

        previous := RmtUpdate.Previous()
        rollbackTile := previous ? toolBtn("BtnToolRollback", "&#xE7A7;", GetLang("版本回退"), "RMTv" previous.Version, 100) : ""
        softwareBody := uniformBody(toolBtn("BtnFileCheck", "&#xE8B7;", GetLang("文件校验"), OnClickFileCheckHelpBtn(), 100)
            . toolBtn("BtnToolUpdate", "&#xE895;", GetLang("检查更新"), GetLang("检查新版本并按提示下载更新。"), 100)
            . rollbackTile
            . toolBtn("BtnClassroom", "&#xE714;", GetLang("若梦课堂"), "", 100)
            . toolBtn("BtnToolShareRepo", "&#xE753;", GetLang("共享仓库"), GetLang("浏览和下载社区分享的宏配置。"), 100)
            . toolBtn("BtnToolBugFeedback", "&#xE7BA;", GetLang("Bug 反馈"), GetLang("提交软件问题，支持附带截图和日志。"), 100)
            . toolBtn("BtnToolFeatureRequest", "&#xE8F2;", GetLang("需求建议"), GetLang("提交功能需求和改进建议。"), 100), 108, 3)
        textBody := uniformBody(toolBtn("BtnStt", "&#xE720;", GetLang("语音输入"))
            . toolBtn("BtnTextShot", "&#xE7A8;", GetLang("截图取字"))
            . toolBtn("BtnTextImage", "&#xE8B9;", GetLang("图片取字"))
            . toolBtn("BtnTranslateShot", "&#xF2B7;", GetLang("截图翻译"))
            . toolBtn("BtnTranslateImage", "&#xF2B7;", GetLang("图片翻译"))
            . toolBtn("BtnTextTranslate", "&#xF2B7;", GetLang("文本翻译"))
            . toolBtn("BtnLiveSubtitle", "&#xE7F4;", GetLang("实时字幕"))
            . toolBtn("BtnTextDiff", "&#xE8F1;", GetLang("文本对比")), 140, 6)
        imageBody := uniformBody(toolBtn("BtnToolScreenshot", "&#xE8B9;", GetLang("截图"))
            . toolBtn("BtnImageEditor", "&#xE8B9;", GetLang("图片编辑"))
            . toolBtn("BtnImageCompress", "&#xE8B3;", GetLang("压缩")), 140, 6)
        generalBody := uniformBody(toolBtn("BtnToolFreePaste", "&#xE70B;", GetLang("自由贴"))
            . toolBtn("BtnFileManage", "&#xE8B7;", GetLang("文件管理"))
            . toolBtn("BtnDiskClean", "&#xE7F1;", GetLang("磁盘清理"))
            . toolBtn("BtnQrDecode", "&#xED14;", GetLang("二维码识别"))
            . toolBtn("BtnQrGenerate", "&#xED14;", GetLang("二维码生成")), 140, 6)

        ; 卡片本身也走引擎 AdaptiveColumns：宽屏多列瀑布流，窄屏自动单列。
        toolCards := card(GetLang("监视"), "&#xE7B3;", monitorBody)
            . card(GetLang("软件"), "&#xE8A5;", softwareBody)
            . card(GetLang("文本"), "&#xEF60;", textBody)
            . card(GetLang("图片"), "&#xE8B9;", imageBody)
            . card(GetLang("通用"), "&#xE713;", generalBody)
        ; 与外框贴齐：不再额外垫边；卡片间距仍由 cardGap 负责。
        toolXaml := '<StackPanel ' ns ' Margin="0" TextElement.Foreground="{DynamicResource TextMain}"><StackPanel.Resources>'
            . '<Style x:Key="ToolTileBtn" TargetType="ButtonBase">'
            . '<Setter Property="FocusVisualStyle" Value="{x:Null}"/>'
            . '<Setter Property="Background" Value="{DynamicResource BgColor}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ButtonBase">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '</ControlTemplate></Setter.Value></Setter><Style.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '</Style.Triggers></Style>'
            . '<Style x:Key="ToolTileToggle" TargetType="ToggleButton" BasedOn="{StaticResource ToolTileBtn}"><Style.Triggers>'
            . '<Trigger Property="IsChecked" Value="True"><Setter Property="Background" Value="{DynamicResource ActionBg}"/><Setter Property="Foreground" Value="{DynamicResource ActionText}"/><Setter Property="BorderBrush" Value="{DynamicResource ActionBg}"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger>'
            . '</Style.Triggers></Style>'
            . '<Style x:Key="ToolSwitch" TargetType="CheckBox"><Setter Property="Margin" Value="0"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox"><StackPanel Orientation="Horizontal"><Border x:Name="Track" Width="34" Height="18" CornerRadius="9" Background="{DynamicResource ControlBorder}" BorderBrush="{DynamicResource OutlineStroke}" BorderThickness="1"><Ellipse x:Name="Thumb" Width="12" Height="12" Fill="{DynamicResource ControlBg}" HorizontalAlignment="Left" Margin="2"/></Border><ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/></StackPanel><ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource ActionBg}"/><Setter TargetName="Thumb" Property="HorizontalAlignment" Value="Right"/></Trigger><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchHoverBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionHoverBg}"/></MultiTrigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainSwitchPressBg}"/><Setter TargetName="Track" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger><MultiTrigger><MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Track" Property="Background" Value="{DynamicResource MainActionPressBg}"/></MultiTrigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
            . '</StackPanel.Resources>'
            . '<Grid Name="ToolAdaptive_1" VerticalAlignment="Top" HorizontalAlignment="Stretch" Margin="0">' toolCards '</Grid></StackPanel>'
        Add(toolXaml)
        this.ui.Update("ToolAdaptive_1", "AdaptiveColumns", "360|18|3|0")
        for i, spec in this._toolUniformSpecs
            this.ui.Update("ToolUniform_" i, "AdaptiveUniform", spec)
        this._Bind("ChkToolCheck", "Click", OnToolCheckHotkey)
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
        this._Bind("BtnFileCheck", "Click", (*) => SelfCheckMissingFiles())
        this._Bind("BtnToolUpdate", "Click", (*) => RmtUpdate.Check(false, this.ui.wpfHwnd))
        if previous
            this._Bind("BtnToolRollback", "Click", (*) => RmtUpdate.Rollback(previous, this.ui.wpfHwnd))
        this._Bind("BtnToolBugFeedback", "Click", (*) => FeedbackGui.ShowGui("bug"))
        this._Bind("BtnToolFeatureRequest", "Click", (*) => FeedbackGui.ShowGui("idea"))
        this._Bind("BtnClassroom", "Click", (*) => ClassroomGui.ShowGui())
        this._Bind("BtnToolShareRepo", "Click", (*) => Run("https://forum.ruomengtu.com/c/share/61"))
        this._Bind("BtnTextShot", "Click", OnToolTextFilterScreenShot)
        this._Bind("BtnTextImage", "Click", OnToolTextFilterSelectImage)
        this._Bind("BtnTranslateShot", "Click", (*) => StartToolTextCapture(true))
        this._Bind("BtnTranslateImage", "Click", (*) => ReadToolImageText(true))
        this._Bind("BtnTextTranslate", "Click", (*) => ToolTextTranslateGui.ShowGui())
        this._Bind("BtnLiveSubtitle", "Click", (*) => ToggleSubtitleOverlay())
        this._Bind("BtnTextDiff", "Click", (*) => ToolTextDiffGui.ShowGui())
        this._Bind("BtnImageCompress", "Click", (*) => ToolImageGui.ShowGui("compress"))
        this._Bind("BtnImageEditor", "Click", (*) => ToolImageGui.ShowGui("editor"))
        this._Bind("BtnToolScreenshot", "Click", OnToolScreenShot)
        this._Bind("BtnToolFreePaste", "Click", OnToolFreePaste)
        this._Bind("BtnFileManage", "Click", (*) => ToolFileGui.ShowGui())
        this._Bind("BtnDiskClean", "Click", (*) => ToolDiskGui.ShowGui())
        this._Bind("BtnQrDecode", "Click", (*) => ToolQrGui.ShowGui("decode"))
        this._Bind("BtnQrGenerate", "Click", (*) => ToolQrGui.ShowGui("generate"))
        this._Bind("BtnStt", "Click", (*) => SttGui.Toggle())
        SyncToolStates()
        this._pendingFluentPicker := !A_IsCompiled
    }

    _LoadToolPicker() {
        this._pendingFluentPicker := false
        this.ui.Update("Panel_" GetTableIndexByID("Tool"), "AddXamlItem", this._FluentPickerXaml())
        this._InitFluentPicker()
    }
