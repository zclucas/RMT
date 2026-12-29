
    ; ============ 宏列表渲染 ============
    ReadTabValues(tableItem) {
        t := tableItem.Index
        if (this._useVirtual.Has(t))
            return  ; Epic5：VL_CHANGE 已逐字段写回模型，此处 no-op
        ; 收集所有需读取的控件名，单次批量 Query（一次 daemon 往返），替代逐项轮询
        names := []
        for f, fold in tableItem.Folds {
            for i, item in tableItem.Items {
                if (item.FoldID != fold.ID)
                    continue
                if (!this._IsRendered(t, i))
                    continue
                names.Push("Remark_" t "_" i)
                names.Push("TKType_" t "_" i ">SelectedIndex")
                names.Push("Loop_" t "_" i)
            }
            names.Push("FoldRemark_" t "_" f)
            names.Push("FoldFront_" t "_" f)
            names.Push("FoldTKType_" t "_" f ">SelectedIndex")
        }
        if (names.Length == 0)
            return
        state := this.ui.Query(names*)

        for f, fold in tableItem.Folds {
            for i, item in tableItem.Items {
                if (item.FoldID != fold.ID)
                    continue
                if (!this._IsRendered(t, i))
                    continue
                if (state.Has("Remark_" t "_" i))
                    try item.Remark := state["Remark_" t "_" i]
                if (state.Has("TKType_" t "_" i ">SelectedIndex"))
                    try item.TriggerType := Integer(state["TKType_" t "_" i ">SelectedIndex"]) + 1
                if (state.Has("Loop_" t "_" i))
                    try item.LoopCount := (state["Loop_" t "_" i] == GetLang("无限")) ? "-1" : state["Loop_" t "_" i]
            }
            if (state.Has("FoldRemark_" t "_" f))
                try fold.Remark := state["FoldRemark_" t "_" f]
            if (state.Has("FoldFront_" t "_" f))
                try fold.FrontInfo := state["FoldFront_" t "_" f]
            if (state.Has("FoldTKType_" t "_" f ">SelectedIndex"))
                try fold.TKType := Integer(state["FoldTKType_" t "_" f ">SelectedIndex"]) + 1
        }
    }

    _IsRendered(t, i) {
        return this.RenderedItems.Has(t) && this.RenderedItems[t].Has(i)
    }

    RenderTab(tableItem) {
        t := tableItem.Index
        ; 非宏表（Tool/Setting/Help/Reward/Thank）用专用 Panel_ 构建，不走 FoldList 渲染
        if (!this._useVirtual.Has(t) && !IsMacroTable(t))
            return
        if (this._useVirtual.Has(t)) {
            ; Epic5：1 次 VL_INIT 填充虚拟列表（模型已由 VL_CHANGE 保持，视图全量重建成本 O(1) IPC）
            ; 有筛选串时按筛选重建；筛选状态由 _macroSearch 持有。
            this._vl.Init(t, tableItem, "", this._MacroSearchText(t))
            this._UpdateMacroSearchInfo(t, tableItem)
            return
        }
        this.RenderedItems[t] := Map()
        listName := "FoldList_" t
        this.ui.Update(listName, "ClearItems", "")
        ; B: 每模块 1 次 AddXamlItem 批量渲染（整组一个根 StackPanel），不再逐行 N 次桥接往返。
        ;    注意不能增量逐批加子项：StackPanel 每加一个子项就全量重测量（增量 = O(n²)），整组一次加 = O(n)。
        ; A: 折叠行也全渲染进 FoldItems_<t>_<f> 子容器，折叠切换只切容器 Visibility 不重建（千条级折叠/展开瞬间，滚动位置保留）
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        for f, fold in tableItem.Folds {
            vis := fold.FoldState ? ' Visibility="Collapsed"' : ""
            ; AddXamlItem 独立解析，列表片段需自带行模板引用的静态样式。
            xaml := '<StackPanel ' ns '>'
                . '<StackPanel.Resources>' this._foldRowResources '</StackPanel.Resources>'
                . this._BuildFoldTitleRow(t, f, f == 1)
                . '<StackPanel Name="FoldItems_' t '_' f '"' vis '>'
            for i, item in tableItem.Items {
                if (item.FoldID != fold.ID)
                    continue
                xaml .= this._BuildItemRow(t, i)
                this.RenderedItems[t][i] := true
            }
            xaml .= '</StackPanel></StackPanel>'
            this.ui.Update(listName, "AddXamlItem", xaml)
        }
        ; 绑定须在 AddXamlItem 之后（控件已存在）
        ; 折叠态行隐藏且事件不可达：跳过 BindEvent（千条级折叠组省 ~9×N 次桥接往返），
        ; 展开折叠时由 OnFoldBtnClick 补绑（_Bind 清旧再挂，幂等）
        for f, fold in tableItem.Folds {
            if (fold.FoldState)
                continue
            for i, item in tableItem.Items {
                if (item.FoldID != fold.ID)
                    continue
                this._BindItemRow(t, i)
            }
        }
        this._BindFoldRows(t)
    }

    ; 浮窗宏触发类型右侧的浮窗位置。虚拟列表里轮盘宏触发类型可编辑，用该状态把按钮收起。
    _BuildFoldPosBtnXaml(t, f, vlMode) {
        tip := GetLang("浮窗位置")
        icon := ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14" Margin="4,0,0,0" Content="&#xE713;" ToolTip="' tip '"'
        if (vlMode) {
            return '<Button Tag="FoldPos"' icon '>'
                . '<Button.Style><Style TargetType="Button" BasedOn="{StaticResource RmtFoldToolBtn}"><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
                . '<Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding FoldTKTypeEnabled}" Value="False">'
                . '<Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
                . '</Style></Button.Style></Button>'
        }
        fold := MySoftData.TableInfo[t].Folds[f]
        if (!fold || GetFoldKind(fold, MySoftData.TableInfo[t]) != "Panel")
            return ""
        return '<Button Name="FoldPosBtn_' t '_' f '" Style="{StaticResource RmtFoldToolBtn}"' icon '/>'
    }

    _BuildFoldTitleRow(t, f, isFirst := false) {
        tableItem := MySoftData.TableInfo[t]
        fold := tableItem.Folds[f]
        if (!fold)
            return ""
        ; 模块种类取代页签 Symbol：同一张表里可同时有轮盘与浮窗模块
        usesModuleKey := FoldIsModuleKeyKind(fold, tableItem)
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        foldBg := fold.ForbidState ? "{DynamicResource ListRowForbidBg}" : "{DynamicResource FoldHeaderBg}"
        ; 模块头是卡片的头：圆角在上，跟下面的条目行共用左右边线
        ; 圆角与设置/工具卡片一致：展开时仅上头圆，收合时整卡圆。
        ; 与支持我们/特别感谢的 Panel_ 边距 8,6,8,10 对齐。
        margin := isFirst ? "8,6,8,0" : "8,4,8,0"
        radius := fold.FoldState ? "8,8,8,8" : "8,8,0,0"
        xaml := '<Border ' ns ' Name="FoldCard_' t '_' f '" CornerRadius="' radius '" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" Background="' foldBg '" Margin="' margin '" Padding="0" SnapsToDevicePixels="True" UseLayoutRounding="False">'
            . '<StackPanel Name="FoldCardInner_' t '_' f '" Margin="8,6,8,6" Opacity="' (fold.ForbidState ? this._ForbidContentOpacity() : "1") '" VerticalAlignment="Center" TextElement.FontSize="' this._ListFs() '">'
            . this._BuildFoldHeaderRowXaml(t, f, fold, false)
        if (usesModuleKey) {
            xaml .= '<Grid Margin="0,4,0,0" Visibility="' (fold.FoldState ? "Collapsed" : "Visible") '">'
                . '<Grid.ColumnDefinitions>' this._BuildFoldLayoutColDefs() '</Grid.ColumnDefinitions>'
                . '<StackPanel Grid.Column="1" Grid.ColumnSpan="3" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">'
                . this._BuildFoldTriggerEditor(false, t, f) '</StackPanel></Grid>'
        }
        xaml .= '</StackPanel></Border>'
        return xaml
    }

    _BuildFoldLayoutColDefs() {
        ; 两侧保留等宽列，目标窗口与触发编辑器以列表可用区域为中心。
        lastCol := '<ColumnDefinition Width="0"/>'
        h := this._CtrlH()
        frontGroupW := 20 + 6 + this._foldFrontW + 4 + h + 4 + h
        ; 三个带右间距的按钮 + 最右侧删除按钮，防止删除被列宽裁掉。
        toolbarW := 3 * (h + 4) + h
        sideCol := '<ColumnDefinition Width="*" MinWidth="' toolbarW '"/>'
        gapCol := '<ColumnDefinition Width="' this._AiPanelGapMin() '"/>'
        return sideCol gapCol
            . '<ColumnDefinition Width="Auto" MinWidth="' frontGroupW '"/>' gapCol
            . sideCol lastCol
    }

    ; 宏行中轴与列表中心重合，不受左右侧栏展开状态影响。
    _FoldCenterOffset() {
        return 0
    }

    ; 模块头主行：备注 | 间距 | 前台 | 同距 | 操作按钮 | 剩余
    _BuildFoldHeaderRowXaml(t, f, fold, vlMode) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        folded := vlMode ? false : fold.FoldState
        remark := vlMode ? "" : fold.Remark
        frontInfo := vlMode ? "" : fold.FrontInfo
        forbidState := vlMode ? false : fold.ForbidState
        return '<Grid ' ns ' VerticalAlignment="Center">'
            . '<Grid.ColumnDefinitions>' this._BuildFoldLayoutColDefs() '</Grid.ColumnDefinitions>'
            . '<Grid Grid.Column="0" VerticalAlignment="Center"><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*" MaxWidth="' this._foldFieldW '"/></Grid.ColumnDefinitions>'
            . '<StackPanel Orientation="Horizontal">' this._BuildFoldCollapseBtnXaml(t, f, folded, vlMode) this._BuildFoldKindXaml(t, f, fold, vlMode) '</StackPanel>'
            . '<Grid Grid.Column="1">' this._BuildFoldRemarkFieldXaml(t, f, remark, vlMode) '</Grid></Grid>'
            . '<StackPanel Grid.Column="2" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center"' this._FoldFrontVisAttr(t, vlMode) '>' this._BuildFoldFrontCenterXaml(t, f, frontInfo, vlMode) '</StackPanel>'
            . '<StackPanel Grid.Column="4" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">' this._BuildFoldToolbarXaml(t, f, forbidState, vlMode) '</StackPanel>'
            . '</Grid>'
    }

    _BuildFoldCollapseBtnXaml(t, f, folded, vlMode) {
        iconStyle := ' Style="{StaticResource RmtIconBtn}"'
        if (vlMode) {
            return '<Button Tag="FoldBtn" Width="' this._CtrlH() '" MinHeight="' this._CtrlH() '" Margin="0,0,6,0" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14">'
                . '<Button.Style><Style TargetType="Button" BasedOn="{StaticResource RmtIconBtn}"><Setter Property="BorderThickness" Value="0"/>'
                . '<Setter Property="Content" Value="&#xE70D;"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding Folded}" Value="True"><Setter Property="Content" Value="&#xE76C;"/></DataTrigger></Style.Triggers>'
                . '</Style></Button.Style></Button>'
        }
        foldGlyph := folded ? "&#xE76C;" : "&#xE70D;"
        return '<Button Name="FoldBtn_' t '_' f '" Width="' this._CtrlH() '" MinHeight="' this._CtrlH() '" Margin="0,0,6,0"' iconStyle ' BorderThickness="0">'
            . '<TextBlock Name="FoldGlyph_' t '_' f '" Text="' foldGlyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Button>'
    }

    ; 模块头专用样式：输入框左内边距与占位符对齐；工具按钮悬停跟主题色
    _BuildFoldRowStyles() {
        foldFs := this._ListFs()
        h := this._CtrlH()
        fieldBox := '<Style x:Key="RmtFoldFieldBox" TargetType="TextBox">'
            . '<Setter Property="FontSize" Value="' foldFs '"/>'
            . '<Setter Property="MinHeight" Value="' h '"/>'
            . '<Setter Property="Height" Value="' h '"/>'
            . '<Setter Property="Padding" Value="1,0,1,0"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="TextAlignment" Value="Left"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource InputText}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource InputStroke}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox"><Grid UseLayoutRounding="False" ClipToBounds="False">'
            . '<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,0,1"' this._BorderSnap() '>'
            . '<ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Stretch" HorizontalScrollBarVisibility="{TemplateBinding HorizontalScrollBarVisibility}" VerticalScrollBarVisibility="{TemplateBinding VerticalScrollBarVisibility}"/>'
            . '</Border></Grid></ControlTemplate></Setter.Value></Setter>'
            . '<Style.Triggers>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="1"/><Setter Property="FontSize" Value="' foldFs '"/></Trigger>'
            . '<Trigger Property="IsReadOnly" Value="True"><Setter Property="FontSize" Value="' foldFs '"/></Trigger>'
            . '</Style.Triggers></Style>'
        chatBox := '<Style x:Key="RmtAiChatBox" TargetType="TextBox">'
            . '<Setter Property="FontSize" Value="' this._AiChatBodyFontSize() '"/>'
            . '<Setter Property="MinHeight" Value="' (this._AiInputLineH() - 2) '"/>'
            . '<Setter Property="Padding" Value="0"/>'
            . '<Setter Property="TextWrapping" Value="Wrap"/>'
            . '<Setter Property="AcceptsReturn" Value="True"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="TextAlignment" Value="Left"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource InputText}"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="Transparent"/>'
            . '<Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="VerticalScrollBarVisibility" Value="Hidden"/>'
            . '<Setter Property="HorizontalScrollBarVisibility" Value="Disabled"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">'
            . '<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="' this._AiInputRadius() '"' this._BorderSnap() '>'
            . '<ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="Stretch" HorizontalScrollBarVisibility="{TemplateBinding HorizontalScrollBarVisibility}" VerticalScrollBarVisibility="{TemplateBinding VerticalScrollBarVisibility}"/>'
            . '</Border></ControlTemplate></Setter.Value></Setter></Style>'
        aiIconBtn := '<Style x:Key="RmtAiIconBtn" TargetType="Button">'
            . '<Setter Property="Width" Value="22"/><Setter Property="Height" Value="22"/><Setter Property="MinHeight" Value="22"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextSub}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="4" Width="22" Height="22" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '</Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        aiMsgBox := '<Style x:Key="RmtAiMsgBox" TargetType="RichTextBox">'
            . '<Setter Property="FontSize" Value="' this._AiChatBodyFontSize() '"/>'
            . '<Setter Property="IsReadOnly" Value="True"/>'
            . '<Setter Property="IsDocumentEnabled" Value="True"/>'
            . '<Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Padding" Value="0"/>'
            . '<Setter Property="Margin" Value="0"/>'
            . '<Setter Property="VerticalScrollBarVisibility" Value="Disabled"/>'
            . '<Setter Property="HorizontalScrollBarVisibility" Value="Disabled"/>'
            . '<Setter Property="IsUndoEnabled" Value="False"/>'
            . '<Setter Property="CaretBrush" Value="Transparent"/>'
            . '<Setter Property="Cursor" Value="IBeam"/>'
            . '<Setter Property="Tag" Value="PassScroll"/>'
            . '</Style>'
        activeTriggers := StrReplace(MacroDebugToolbar.ActiveTrigger(), "</Trigger>", '<Setter Property="Foreground" Value="{DynamicResource ActionText}"/></Trigger>')
            . this._RmtBtnInteractionTriggers("Bd", "", "DebugToolbarOpen")
            . this._RmtBtnInteractionTriggers("Bd", "", "RmtActionActive")
        toolBtn := '<Style x:Key="RmtFoldToolBtn" TargetType="Button">'
            . '<Setter Property="Width" Value="' h '"/><Setter Property="Height" Value="' h '"/><Setter Property="MinHeight" Value="' h '"/>'
            . '<Setter Property="FontSize" Value="14"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0,0,4,0"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid UseLayoutRounding="False" ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,0,1"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border></Grid>'
            . '<ControlTemplate.Triggers>' this._RmtBtnInteractionTriggers("Bd") activeTriggers '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        toolInteraction := this._RmtBtnInteractionTriggers("Bd")
        enabledInteraction := StrReplace(toolInteraction, '<Trigger Property=', '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsEnabled" Value="True"/><Condition Property=')
        enabledInteraction := StrReplace(enabledInteraction, 'Value="True">', 'Value="True"/></MultiTrigger.Conditions>')
        enabledInteraction := StrReplace(enabledInteraction, '</Trigger>', '</MultiTrigger>')
        toolBtn := StrReplace(toolBtn, toolInteraction, enabledInteraction)
        toolBtn := StrReplace(toolBtn, '</ControlTemplate.Triggers>', '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/><Setter Property="Cursor" Value="Arrow"/></Trigger></ControlTemplate.Triggers>')
        primaryBtn := StrReplace(toolBtn, 'x:Key="RmtFoldToolBtn"', 'x:Key="RmtItemPrimaryBtn"')
        primaryBtn := StrReplace(primaryBtn, 'Width" Value="' h '"', 'Width" Value="48"')
        primaryBtn := StrReplace(primaryBtn, '<Setter Property="Background" Value="Transparent"/>', '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>')
        primaryBtn := StrReplace(primaryBtn, 'Margin="0,0,0,1"', 'Margin="0,0,2,1"')
        editBtn := StrReplace(toolBtn, 'x:Key="RmtFoldToolBtn"', 'x:Key="RmtItemEditBtn"')
        editBtn := StrReplace(editBtn, '<Setter Property="Background" Value="Transparent"/>', '<Setter Property="Background" Value="{DynamicResource MainEditButtonBg}"/>')
        editBtn := StrReplace(editBtn, 'Width" Value="' h '"', 'Width" Value="116"')
        editBtn := StrReplace(editBtn, '<ContentPresenter HorizontalAlignment="Center"', '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"')
        editBtn := StrReplace(editBtn, '<Setter Property="Padding" Value="0"/>', '<Setter Property="Padding" Value="10,0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>')
        editBtn := StrReplace(editBtn, 'CornerRadius="4" Margin=', 'Padding="{TemplateBinding Padding}" CornerRadius="4" Margin=')
        ; 删除按钮用柔和红底提示危险操作，图标沿用普通文字色。
        dangerBtn := StrReplace(toolBtn, 'x:Key="RmtFoldToolBtn"', 'x:Key="RmtFoldDangerBtn"')
        dangerBtn := StrReplace(dangerBtn, '<Setter Property="Background" Value="Transparent"/>', '<Setter Property="Background" Value="{DynamicResource MainDeleteButtonBg}"/>')
        dangerBtn := StrReplace(dangerBtn, enabledInteraction activeTriggers
            , '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ErrorColor}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerPressBg}"/></Trigger>')
        forbidBtn := '<Style x:Key="RmtFoldForbidBtn" TargetType="Button">'
            . '<Setter Property="Width" Value="' h '"/><Setter Property="Height" Value="' h '"/><Setter Property="MinHeight" Value="' h '"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0,0,4,0"/>'
            . '<Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>'
            . '<Setter Property="FontSize" Value="14"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid UseLayoutRounding="False" ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,0,1"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border></Grid>'
            . '<ControlTemplate.Triggers>'
            . '<MultiDataTrigger><MultiDataTrigger.Conditions>'
            . '<Condition Binding="{Binding FoldForbid}" Value="False"/>'
            . '<Condition Binding="{Binding RelativeSource={RelativeSource Self}, Path=IsMouseOver}" Value="True"/>'
            . '</MultiDataTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</MultiDataTrigger>'
            . '<MultiDataTrigger><MultiDataTrigger.Conditions>'
            . '<Condition Binding="{Binding FoldForbid}" Value="False"/>'
            . '<Condition Binding="{Binding RelativeSource={RelativeSource Self}, Path=IsPressed}" Value="True"/>'
            . '</MultiDataTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</MultiDataTrigger>'
            . '<DataTrigger Binding="{Binding FoldForbid}" Value="True">'
            . '<Setter Property="Foreground" Value="{DynamicResource ActionText}"/>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource ActionBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ActionStroke}"/>'
            . '</DataTrigger>'
            . '<MultiDataTrigger><MultiDataTrigger.Conditions>'
            . '<Condition Binding="{Binding FoldForbid}" Value="True"/>'
            . '<Condition Binding="{Binding RelativeSource={RelativeSource Self}, Path=IsMouseOver}" Value="True"/>'
            . '</MultiDataTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/>'
            . '</MultiDataTrigger>'
            . '<MultiDataTrigger><MultiDataTrigger.Conditions>'
            . '<Condition Binding="{Binding FoldForbid}" Value="True"/>'
            . '<Condition Binding="{Binding RelativeSource={RelativeSource Self}, Path=IsPressed}" Value="True"/>'
            . '</MultiDataTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/>'
            . '</MultiDataTrigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        itemForbid := StrReplace(forbidBtn, 'x:Key="RmtFoldForbidBtn"', 'x:Key="RmtItemForbidBtn"')
        itemForbid := StrReplace(itemForbid, 'Binding="{Binding FoldForbid}"', 'Binding="{Binding Forbid}"')
        itemFieldBtn := '<Style x:Key="RmtItemFieldBtn" TargetType="Button">'
            . '<Setter Property="Height" Value="' h '"/><Setter Property="MinHeight" Value="' h '"/>'
            . '<Setter Property="Padding" Value="4,0"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource InputStroke}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="SnapsToDevicePixels" Value="True"/>'
            . '<Setter Property="UseLayoutRounding" Value="True"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid UseLayoutRounding="True" ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,2,1" Padding="{TemplateBinding Padding}"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>'
            . '</Border></Grid>'
            . '<ControlTemplate.Triggers>' this._RmtBtnInteractionTriggers("Bd") '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        itemCombo := '<Style x:Key="RmtItemCombo" TargetType="ComboBox">'
            . '<Style.Resources><Style TargetType="TextBox">'
            . '<Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/>'
            . '<Setter Property="MinHeight" Value="0"/><Setter Property="MinWidth" Value="0"/>'
            . '<Setter Property="VerticalAlignment" Value="Center"/><Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">'
            . '<ScrollViewer x:Name="PART_ContentHost" Background="Transparent" VerticalAlignment="Center" Margin="0"/>'
            . '</ControlTemplate></Setter.Value></Setter></Style></Style.Resources>'
            . '<Setter Property="Foreground" Value="{DynamicResource InputText}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource InputStroke}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="MinHeight" Value="' h '"/><Setter Property="Height" Value="' h '"/>'
            . '<Setter Property="FontSize" Value="' foldFs '"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Padding" Value="4,0,20,0"/>'
            . '<Setter Property="SnapsToDevicePixels" Value="False"/>'
            . '<Setter Property="UseLayoutRounding" Value="False"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">'
            . '<Grid UseLayoutRounding="False" ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,0,1"' this._BorderSnap() '/>'
            . '<ToggleButton Background="Transparent" BorderThickness="0" Focusable="False" ClickMode="Press" IsChecked="{Binding Path=IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">'
            . '<ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent">'
            . '<Path Fill="{DynamicResource TextMain}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,8,0" Data="M 0 0 L 4 4 L 8 0 Z"/>'
            . '</Border></ControlTemplate></ToggleButton.Template></ToggleButton>'
            . '<ContentPresenter x:Name="ContentSite" IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" Margin="{TemplateBinding Padding}" VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>'
            . '<TextBox x:Name="PART_EditableTextBox" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" Margin="{TemplateBinding Padding}" Focusable="True" Background="Transparent" Foreground="{TemplateBinding Foreground}" BorderThickness="0" Visibility="Hidden" IsReadOnly="{TemplateBinding IsReadOnly}"/>'
            . '<Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Slide">'
            . '<Border x:Name="DropDownBorder" Background="{DynamicResource DropdownBg}" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" CornerRadius="4" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}" HorizontalAlignment="Left" MaxHeight="350">'
            . '<ScrollViewer Margin="0" HorizontalScrollBarVisibility="Disabled" VerticalScrollBarVisibility="Auto" SnapsToDevicePixels="True" Tag="ContainScroll"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>'
            . '</Border></Popup></Grid>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsEditable" Value="True"><Setter TargetName="PART_EditableTextBox" Property="Visibility" Value="Visible"/><Setter TargetName="ContentSite" Property="Visibility" Value="Hidden"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        kmIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Rectangle Canvas.Left="1" Canvas.Top="3.5" Width="13.5" Height="9.5" RadiusX="2" RadiusY="2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
            . '<Path Data="M 3.8,6.8 L 6.2,6.8 M 8.5,6.8 L 11,6.8 M 3.8,10 L 11,10" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
            . '<Rectangle Canvas.Left="12.5" Canvas.Top="7.5" Width="6.5" Height="10.5" RadiusX="3.25" RadiusY="3.25" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" Fill="{DynamicResource ControlBg}"/>'
            . '<Path Data="M 15.75,8.2 L 15.75,11.2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
            . '</Canvas></Viewbox>'
        srcGpIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 5.5,5 L 14.5,5 C 16.8,5 18.2,6.5 18.5,9 L 19,13.5 C 19.2,15.5 17.6,16.5 16.1,15.8 L 13.8,14 L 6.2,14 L 3.9,15.8 C 2.4,16.5 0.8,15.5 1,13.5 L 1.5,9 C 1.8,6.5 3.2,5 5.5,5 Z" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" StrokeLineJoin="Round"/>'
            . '<Path Data="M 6,7.5 L 6,12 M 3.8,9.75 L 8.2,9.75" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
            . '<Ellipse Canvas.Left="11.8" Canvas.Top="7.8" Width="2.4" Height="2.4" Fill="{DynamicResource TextMain}"/>'
            . '<Ellipse Canvas.Left="14.2" Canvas.Top="10" Width="2.4" Height="2.4" Fill="{DynamicResource TextMain}"/>'
            . '</Canvas></Viewbox>'
        srcStrIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 5.5,3 L 2.5,3 L 2.5,17 L 5.5,17 M 14.5,3 L 17.5,3 L 17.5,17 L 14.5,17 M 7.5,6 L 12.5,6 M 10,6 L 10,14 M 7.5,14 L 12.5,14" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '</Canvas></Viewbox>'
        srcMgIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 2,6.5 Q 4,2.5 8.5,3" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round"/>'
            . '<Path Data="M 6,1 L 9,3 L 6,5.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '<Path Data="M 12.75,6 L 12.75,9.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round"/>'
            . '<Path Data="M 8.5,9 L 8.5,13.5 A 4.25,4.25 0 0 0 17,13.5 L 17,10.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
            . '</Canvas></Viewbox>'
        srcTpIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Rectangle Canvas.Left="1.5" Canvas.Top="3.5" Width="17" Height="13" RadiusX="2.5" RadiusY="2.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6"/>'
            . '<Path Data="M 1.5,12 L 18.5,12 M 10,12 L 10,16.5 M 6.5,8.5 L 9,6 M 8.5,10.5 L 13,6" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
            . '</Canvas></Viewbox>'
        srcMacIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 3,4 L 3,16" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round"/>'
            . '<Path Data="M 7,4 L 17,10 L 7,16 Z" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeLineJoin="Round"/>'
            . '</Canvas></Viewbox>'
        ttDownIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 10,3.5 L 10,16 M 5,11 L 10,16 L 15,11" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '</Canvas></Viewbox>'
        ttUpIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 10,16.5 L 10,4 M 5,9 L 10,4 L 15,9" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '</Canvas></Viewbox>'
        ttReleaseStopIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 6,13 L 6,3.5 M 2.5,7 L 6,3.5 L 9.5,7" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '<Rectangle Canvas.Left="11.5" Canvas.Top="11" Width="6" Height="6" RadiusX="1" RadiusY="1" Fill="{DynamicResource TextMain}"/>'
            . '</Canvas></Viewbox>'
        ttSwitchIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Rectangle Canvas.Left="1" Canvas.Top="4.5" Width="18" Height="11" RadiusX="5.5" RadiusY="5.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.7"/>'
            . '<Ellipse Canvas.Left="10.5" Canvas.Top="7" Width="6" Height="6" Fill="{DynamicResource TextMain}"/>'
            . '</Canvas></Viewbox>'
        ttLongPressIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Path Data="M 10,2 L 10,9.5 M 6.5,6 L 10,9.5 L 13.5,6" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
            . '<Rectangle Canvas.Left="2" Canvas.Top="12" Width="16" Height="5.5" RadiusX="2" RadiusY="2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.7"/>'
            . '</Canvas></Viewbox>'
        ttDoubleClickIcon := '<Viewbox Width="18" Height="18" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
            . '<Ellipse Canvas.Left="1" Canvas.Top="5.5" Width="8.5" Height="8.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
            . '<Ellipse Canvas.Left="4.1" Canvas.Top="8.6" Width="2.3" Height="2.3" Fill="{DynamicResource TextMain}"/>'
            . '<Ellipse Canvas.Left="10.5" Canvas.Top="5.5" Width="8.5" Height="8.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
            . '<Ellipse Canvas.Left="13.6" Canvas.Top="8.6" Width="2.3" Height="2.3" Fill="{DynamicResource TextMain}"/>'
            . '</Canvas></Viewbox>'
        sourceCombo := '<Style x:Key="RmtItemSourceCombo" TargetType="ComboBox" BasedOn="{StaticResource RmtItemCombo}">'
            . '<Setter Property="Padding" Value="4,0,18,0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">'
            . '<Grid UseLayoutRounding="False" ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" Margin="0,0,0,1"' this._BorderSnap() '/>'
            . '<ToggleButton Background="Transparent" BorderThickness="0" Focusable="False" ClickMode="Press" IsChecked="{Binding Path=IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">'
            . '<ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent">'
            . '<Path Fill="{DynamicResource TextMain}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,6,0" Data="M 0 0 L 4 4 L 8 0 Z"/>'
            . '</Border></ControlTemplate></ToggleButton.Template></ToggleButton>'
            . '<Grid x:Name="ContentSite" IsHitTestVisible="False" Margin="4,0,16,0" VerticalAlignment="Center" HorizontalAlignment="Center">'
            . '<TextBlock x:Name="GlyphSite" Text="{Binding SelectedItem.Tag, RelativeSource={RelativeSource TemplatedParent}}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" Foreground="{TemplateBinding Foreground}" VerticalAlignment="Center" HorizontalAlignment="Center"/>'
            . '<ContentControl x:Name="KmSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' kmIcon '</ContentControl>'
            . '<ContentControl x:Name="SrcGpSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' srcGpIcon '</ContentControl>'
            . '<ContentControl x:Name="SrcStrSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' srcStrIcon '</ContentControl>'
            . '<ContentControl x:Name="SrcMgSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' srcMgIcon '</ContentControl>'
            . '<ContentControl x:Name="SrcTpSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' srcTpIcon '</ContentControl>'
            . '<ContentControl x:Name="SrcMacSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' srcMacIcon '</ContentControl>'
            . '<ContentControl x:Name="TtRsSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttReleaseStopIcon '</ContentControl>'
            . '<ContentControl x:Name="TtDnSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttDownIcon '</ContentControl>'
            . '<ContentControl x:Name="TtUpSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttUpIcon '</ContentControl>'
            . '<ContentControl x:Name="TtSwSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttSwitchIcon '</ContentControl>'
            . '<ContentControl x:Name="TtLpSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttLongPressIcon '</ContentControl>'
            . '<ContentControl x:Name="TtDcSite" Visibility="Collapsed" HorizontalAlignment="Center" VerticalAlignment="Center">' ttDoubleClickIcon '</ContentControl>'
            . '</Grid>'
            . '<Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Slide">'
            . '<Border x:Name="DropDownBorder" Background="{DynamicResource DropdownBg}" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" CornerRadius="4" Margin="0,4,0,0" MinWidth="128" HorizontalAlignment="Left" MaxHeight="350">'
            . '<ScrollViewer Margin="0" HorizontalScrollBarVisibility="Disabled" VerticalScrollBarVisibility="Auto" SnapsToDevicePixels="True" Tag="ContainScroll"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>'
            . '</Border></Popup></Grid>'
            . '<ControlTemplate.Triggers>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="KM">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="KmSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="SRC_GP">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="SrcGpSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="SRC_STR">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="SrcStrSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="SRC_MG">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="SrcMgSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="SRC_TP">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="SrcTpSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="SRC_MAC">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="SrcMacSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_RS">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtRsSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_DN">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtDnSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_UP">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtUpSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_SW">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtSwSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_LP">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtLpSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '<DataTrigger Binding="{Binding SelectedItem.Tag, RelativeSource={RelativeSource Self}}" Value="TT_DC">'
            . '<Setter TargetName="GlyphSite" Property="Visibility" Value="Collapsed"/>'
            . '<Setter TargetName="TtDcSite" Property="Visibility" Value="Visible"/>'
            . '</DataTrigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; 右缘弹出拉手：圆角卡片舌片（贴窗边一侧直角），轻 ControlBorder；不用粗 OutlineStroke 梯形。
        railHoverW := this._AiRailHoverW()
        railH := 120
        tabW := this._AiTabW()
        aiRail := '<Style x:Key="RmtAiRailBtn" TargetType="Button">'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="Width" Value="' railHoverW '"/><Setter Property="MinWidth" Value="' railHoverW '"/>'
            . '<Setter Property="MaxWidth" Value="' railHoverW '"/>'
            . '<Setter Property="Height" Value="' railH '"/>'
            . '<Setter Property="MinHeight" Value="' railH '"/><Setter Property="MaxHeight" Value="' railH '"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"'
            . ' BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8,0,0,8"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</Trigger>'
            . '<Trigger Property="IsPressed" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        groupRail := StrReplace(aiRail, "RmtAiRailBtn", "RmtGroupRailBtn")
        groupRail := StrReplace(groupRail, 'CornerRadius="8,0,0,8"', 'CornerRadius="0,8,8,0"')
        sideModeTab := '<Style x:Key="RmtSideModeTab" TargetType="Button"><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="5,0"/>'
            . '<Setter Property="Width" Value="' tabW '"/>'
            . '<Setter Property="MinWidth" Value="' tabW '"/>'
            . '<Setter Property="MaxWidth" Value="' tabW '"/>'
            . '<Setter Property="Height" Value="32"/>'
            . '<Setter Property="MinHeight" Value="32"/>'
            . '<Setter Property="MaxHeight" Value="32"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Grid ClipToBounds="False" UseLayoutRounding="True">'
            . '<Border x:Name="Bd" Background="Transparent" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}" Cursor="Hand" CornerRadius="0" BorderBrush="{TemplateBinding BorderBrush}">'
            . '<Grid>'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="{DynamicResource TextMain}" TextElement.FontSize="13" TextElement.FontWeight="SemiBold"/>'
            . '<Ellipse x:Name="SelDot" Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-3,-1,-3" Visibility="Collapsed" IsHitTestVisible="False"/>'
            . '</Grid></Border></Grid>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="Tag" Value="first"><Setter TargetName="Bd" Property="CornerRadius" Value="4,0,0,4"/></Trigger>'
            . '<Trigger Property="Tag" Value="last"><Setter TargetName="Bd" Property="CornerRadius" Value="0,4,4,0"/></Trigger>'
            . '<Trigger Property="Tag" Value="sel-first"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="CornerRadius" Value="4,0,0,4"/><Setter TargetName="SelDot" Property="Visibility" Value="Visible"/></Trigger>'
            . '<Trigger Property="Tag" Value="sel-last"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="CornerRadius" Value="0,4,4,0"/><Setter TargetName="SelDot" Property="Visibility" Value="Visible"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions>'
            . '<Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="sel-first"/>'
            . '</MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainSelectedHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="CornerRadius" Value="4,0,0,4"/>'
            . '</MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions>'
            . '<Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="sel-last"/>'
            . '</MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainSelectedHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="CornerRadius" Value="0,4,4,0"/>'
            . '</MultiTrigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        sideTreeItem := '<Style x:Key="RmtSideTreeItem" TargetType="ListBoxItem">'
            . '<Setter Property="Height" Value="28"/><Setter Property="MinHeight" Value="28"/>'
            . '<Setter Property="Padding" Value="8,0"/>'
            . '<Setter Property="Margin" Value="0"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Stretch"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" Height="28">'
            . '<TextBlock Text="{Binding}" VerticalAlignment="Center" FontSize="12" TextTrimming="CharacterEllipsis" Foreground="{TemplateBinding Foreground}"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="ItemsControl.AlternationIndex" Value="1"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource ListRowAltBg}"/></Trigger>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        return fieldBox . chatBox . aiIconBtn . aiMsgBox . toolBtn . primaryBtn . editBtn . dangerBtn . forbidBtn . itemForbid . itemFieldBtn . itemCombo . sourceCombo . aiRail . groupRail . sideModeTab . sideTreeItem
    }

    ; 模块头输入框：RmtFoldFieldBox 覆盖全局 TextBox Padding=12，保证与占位符左对齐
    _FoldFieldBoxAttrs(extra := "") {
        return ' Style="{StaticResource RmtFoldFieldBox}"' extra
    }

    _BuildDragHandleXaml() {
        dots := ""
        for y in [1, 5, 9]
            for x in [1, 5]
                dots .= '<Ellipse Canvas.Left="' x '" Canvas.Top="' y '" Width="2" Height="2" Fill="{DynamicResource TextSub}"/>'
        return '<Button Tag="DragHandle" Style="{StaticResource RmtIconBtn}" BorderThickness="0" Padding="0" Width="10" MinWidth="10" MinHeight="' this._CtrlH() '" ToolTip="' GetLang("拖拽调整顺序") '" VerticalAlignment="Center" HorizontalAlignment="Left" Cursor="Arrow" Opacity="0.28">'
            . '<Button.Template><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="Transparent"><ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Opacity" Value="0.7"/></Trigger></ControlTemplate.Triggers>'
            . '</ControlTemplate></Button.Template>'
            . '<Canvas Width="8" Height="12" IsHitTestVisible="False">' dots '</Canvas></Button>'
    }

    _ItemDragColW() {
        ; 六点图形宽 10 DIP，右侧到序号留 4 DIP。
        return 14
    }

    ; 32 DIP 在 100%、125%、150%、200% DPI 下均为整数物理像素。
    _CtrlH() {
        return 32
    }

    _ListFs() {
        return XAMLHost.FormatFontSize(XAMLHost.ScaleFontSize(13))
    }

    _BorderSnap() {
        return ' SnapsToDevicePixels="True" UseLayoutRounding="True"'
    }

    _IsAiPanelOpen() {
        return this.HasOwnProp("aiAssistOpen") && this.aiAssistOpen
    }

    ; 宏行列宽：备注右缘对齐模块备注；触发键对齐「语音宏」左分割线；组间距统一用备注→触发键间距
    _ItemLayoutWide() {
        tabW := 80
        toTab := 2
        inner0 := 4 + this._ItemDragColW()
        colorW := 0
        seqW := Ceil(XAMLHost.ScaleFontSize(13) * 3) + 4
        remarkW := (8 + this._CtrlH() + 6 + this._foldKindW + 4 + this._foldFieldW) - inner0 - colorW - seqW
        tkW := 266  ; 来源下拉框 52 + 间距 4 + 触发键 202 + 间距 4 + 右边缓冲 4
        typeW := 52
        editCol := 120
        loopCol := 86
        settingCol := 48
        tkLeft := tabW * 4 - toTab - inner0
        spacerTK := tkLeft - (colorW + seqW + remarkW)
        if (spacerTK < 0)
            spacerTK := 0
        spacerTK += 35
        return Map("color", colorW, "seq", seqW, "remark", remarkW
            , "spacerTK", spacerTK, "tk", tkW, "type", typeW
            , "spacerEdit", spacerTK, "edit", editCol, "loop", loopCol, "setting", settingCol
            , "spacerCopy", spacerTK)
    }

    _ItemInnerColDefs() {
        L := this._ItemLayoutWide()
        minG := this._AiPanelGapMin()
        ; 展开、拖动和收起始终等分组间空白，中间控件对齐模块绑定中轴。
        sp := '<ColumnDefinition Width="*" MinWidth="' minG '"/>'
        closedBinding := '{Binding Tag, RelativeSource={RelativeSource AncestorType=Window}}'
        ; 侧栏只改变统一组间距，任何触发来源都保留同一组列宽。
        innerGap := '<ColumnDefinition Width="Auto"><ColumnDefinition.Style><Style TargetType="ColumnDefinition">'
            . '<Setter Property="MinWidth" Value="8"/><Style.Triggers><DataTrigger Binding="' closedBinding '" Value="SidePanelClosed">'
            . '<Setter Property="MinWidth" Value="32"/></DataTrigger></Style.Triggers></Style></ColumnDefinition.Style></ColumnDefinition>'
        centeredToolbarW := L["color"] + L["seq"] + L["remark"] + this._ItemDragColW() + 4 - 6 - this._FoldCenterOffset()
        ; 初值供首帧排版；共用布局组件随后按实际列宽与内边距镜像右侧预留。
        toolbarCol := '<ColumnDefinition Width="' centeredToolbarW '"/>'
        return '<ColumnDefinition Width="' L["color"] '"/><ColumnDefinition Width="' L["seq"] '"/><ColumnDefinition Width="' L["remark"] '"/>'
            . sp . '<ColumnDefinition Width="' L["tk"] '"/><ColumnDefinition Width="' L["type"] '"/>'
            . innerGap . '<ColumnDefinition Width="' L["edit"] '"/><ColumnDefinition Width="' L["loop"] '"/><ColumnDefinition Width="' L["setting"] '"/>'
            . sp . toolbarCol . '<ColumnDefinition Width="0"/>'
    }
