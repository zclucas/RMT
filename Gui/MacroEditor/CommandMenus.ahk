
    _BindTreeUiEvent(ctrlName, eventName, callback) {
        if (!IsObject(this.ui) || ctrlName == "")
            return
        this.ui.OnEvent(ctrlName, eventName, callback)
        ; 主窗口侧栏在 CREATE_WINDOW 之后才 Attach：必须补 BindEvent，否则引擎不挂 WPF 事件
        try this.ui.BindEventBatched(ctrlName, eventName)
    }

    _BindTreeInteractionEvents() {
        if (!IsObject(this.ui))
            return
        this._BindTreeUiEvent(this.treeName, "PreviewMouseLeftButtonDown", ObjBindMethod(this, "_OnTreePreviewLeftDown"))
        this._BindTreeUiEvent(this.treeName, "PreviewMouseRightButtonDown", ObjBindMethod(this, "_OnTreePreviewRightDown"))
        this._BindTreeUiEvent(this.treeName, "PreviewKeyDown", ObjBindMethod(this, "_OnTreePreviewKeyDown"))
        ; 拖拽（树内排序、左侧指令拖入）整段在引擎里跑：命中测试、插入线、跟手幽灵都不跨进程。
        ; 这里只把三件套控件名交给引擎，并登记它在松手/取消时回报的结果事件。
        this.ui.OnEvent(this.treeName, "TreeDrop", ObjBindMethod(this, "_OnTreeDropCommitted"))
        this.ui.OnEvent(this.treeName, "TreeDropExternal", ObjBindMethod(this, "_OnTreeDropExternal"))
        this.ui.OnEvent(this.treeName, "TreeDragStart", ObjBindMethod(this, "_OnTreeDragStartNative"))
        this.ui.OnEvent(this.treeName, "TreeDragCancel", ObjBindMethod(this, "_OnTreeDragCancelNative"))
        try this.ui.Update(this.treeName, "TreeDrag"
            , this.insertLineName "|" this.dragGhostName "|" this.dragGhostTxtName "|" this.dragGhostImgName)
    }

    _BindTreeContextMenuEvents() {
        if (!IsObject(this.ui))
            return
        this._BindTreeUiEvent(this.menuEditName, "Click", (*) => this.ContentMenuHandler(GetLang("编辑")))
        this._BindTreeUiEvent(this.menuSkipName, "Click", (*) => this.ContentMenuHandler("Skip"))
        this._BindTreeUiEvent(this._sideMode ? "SideMenuPackBlockCommentCmd" : "MenuPackBlockCommentCmd", "Click", (*) => this.ContentMenuHandler("PackBlockComment"))
        if (this._sideMode)
            this._BindTreeUiEvent("SideMenuUnpackBlockCommentCmd", "Click", (*) => this.ContentMenuHandler("UnpackBlockComment"))
        this._BindTreeUiEvent(this.menuDebugName, "Click", (*) => this.ContentMenuHandler("Debug"))
        this._BindTreeUiEvent(this.menuBpName, "Click", (*) => this.ContentMenuHandler("Bp"))
        if (!this._sideMode)
            this._BindTreeUiEvent("MenuBpCondCmd", "Click", (*) => this.ContentMenuHandler("BpCond"))
        this._BindTreeUiEvent(this.menuCopyName, "Click", (*) => this.ContentMenuHandler(GetLang("复制")))
        this._BindTreeUiEvent(this._sideMode ? "SideMenuCutCmd" : "MenuCutCmd", "Click", (*) => this.ContentMenuHandler(GetLang("剪切")))
        this._BindTreeUiEvent(this.menuSharedCopyName, "Click", (*) => this.ContentMenuHandler("SharedCopy"))
        this._BindTreeUiEvent(this.menuPasteName, "Click", (*) => this.ContentMenuHandler(GetLang("粘贴")))
        this._BindTreeUiEvent(this.menuDeleteName, "Click", (*) => this.ContentMenuHandler(GetLang("删除")))
        this._BindTreeUiEvent(this.menuBranchDeleteName, "Click", (*) => this.ContentMenuHandler(GetLang("删除")))
        this._BindTreeUiEvent(this.menuBlankPasteName, "Click", (*) => this.ContentMenuHandler(GetLang("粘贴")))
        if (!this._sideMode) {
            this._BindTreeUiEvent("MenuBlockEditCmd", "Click", (*) => this.ContentMenuHandler(GetLang("编辑")))
            this._BindTreeUiEvent("MenuBlockSharedCopyCmd", "Click", (*) => this.ContentMenuHandler("SharedCopy"))
            this._BindTreeUiEvent("MenuBlockCopyCmd", "Click", (*) => this.ContentMenuHandler(GetLang("复制")))
            this._BindTreeUiEvent("MenuBlockCutCmd", "Click", (*) => this.ContentMenuHandler(GetLang("剪切")))
            this._BindTreeUiEvent("MenuBlockPasteCmd", "Click", (*) => this.ContentMenuHandler(GetLang("粘贴")))
            this._BindTreeUiEvent("MenuBlockDeleteCmd", "Click", (*) => this.ContentMenuHandler(GetLang("删除")))
            this._BindTreeUiEvent("MenuBlockSkipCmd", "Click", (*) => this.ContentMenuHandler("Skip"))
            this._BindTreeUiEvent("MenuBlockDebugCmd", "Click", (*) => this.ContentMenuHandler("Debug"))
            this._BindTreeUiEvent("MenuBlockBpCmd", "Click", (*) => this.ContentMenuHandler("Bp"))
            this._BindTreeUiEvent("MenuBlockBpCondCmd", "Click", (*) => this.ContentMenuHandler("BpCond"))
            this._BindTreeUiEvent("MenuBlockUnpackCmd", "Click", (*) => this.ContentMenuHandler("UnpackBlockComment"))
            this.ui.OnEvent("Window", "MacroCommand", ObjBindMethod(this, "_OnMacroCommand"))
            return
        }
        for index, value in this.CMDStrArr {
            this._BindTreeUiEvent(this.menuInsertNextPrefix index, "Click", this.ContentMenuHandler.Bind(this, "Next_" value))
            this._BindTreeUiEvent(this.menuInsertFavPrefix index, "Click", this.ContentMenuHandler.Bind(this, "Next_" value))
            this._BindTreeUiEvent(this.menuBlankInsertPrefix index, "Click", this.ContentMenuHandler.Bind(this, "Root_" value))
            if (this.HasProp("menuBlankInsertFavPrefix") && this.menuBlankInsertFavPrefix != "")
                this._BindTreeUiEvent(this.menuBlankInsertFavPrefix index, "Click", this.ContentMenuHandler.Bind(this, "Root_" value))
            this._BindTreeUiEvent(this.menuBranchAddPrefix index, "Click", this.ContentMenuHandler.Bind(this, "Add_" value))
        }
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; 支持子菜单的 MenuItem 模板（全局主题模板缺子菜单支持，与 MacroGraph 共用方案）
    ; 不写死 FontSize：继承 ContextMenu；打开前 _SyncCtxMenuFont 写入 PopupFontSize（主题×Viewbox）
    _MenuItemSubmenuStyle(compact := false, commandIcons := false) {
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? this._EscapeXml(MainSoftData.FontType) : "微软雅黑"
        return ''
            . '<Style TargetType="MenuItem">'
            .   '<Setter Property="Background" Value="Transparent"/>'
            .   '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            .   '<Setter Property="FontFamily" Value="' ff '"/>'
            .   '<Setter Property="Padding" Value="' (compact ? "6,3" : "8,5") '"/>'
            .   '<Setter Property="Template"><Setter.Value>'
            .     '<ControlTemplate TargetType="MenuItem">'
            .       '<Border x:Name="Bd" Background="Transparent" Padding="{TemplateBinding Padding}" Margin="2,1" CornerRadius="6">'
            .         '<Grid>'
            .           '<Grid.ColumnDefinitions>'
            .             '<ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/>'
            .           '</Grid.ColumnDefinitions>'
            .           (commandIcons
                ? '<Image Source="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" MaxWidth="16" MaxHeight="16" Margin="0,0,8,0" VerticalAlignment="Center" RenderOptions.BitmapScalingMode="HighQuality" SnapsToDevicePixels="True"/>'
                : '<ContentPresenter ContentSource="Icon" Margin="0,0,8,0" VerticalAlignment="Center"/>')
            .           '<ContentPresenter Grid.Column="1" ContentSource="Header" RecognizesAccessKey="True" VerticalAlignment="Center"'
            .             ' TextElement.FontSize="{TemplateBinding FontSize}"'
            .             ' TextElement.FontFamily="{TemplateBinding FontFamily}"/>'
            .           '<TextBlock Grid.Column="2" x:Name="GestureText" Text="{TemplateBinding InputGestureText}" Foreground="{DynamicResource TextSub}" Margin="' (compact ? "8,0,0,0" : "18,0,0,0") '" VerticalAlignment="Center"'
            .             ' FontSize="{TemplateBinding FontSize}" FontFamily="{TemplateBinding FontFamily}"/>'
            .           '<Path Grid.Column="3" x:Name="ArrowPath" Data="M0.5,0.5 L4,4 L0.5,7.5" Stroke="{DynamicResource TextSub}" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Margin="10,0,2,0" VerticalAlignment="Center" Visibility="Collapsed"/>'
            .           '<Popup x:Name="PART_Popup" AllowsTransparency="True" Placement="Right" HorizontalOffset="-8" VerticalOffset="-8" PlacementTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}" IsOpen="{Binding IsSubmenuOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}" Focusable="False">'
            .             '<Border FlowDirection="LeftToRight" Background="{DynamicResource DropdownBg}" BorderBrush="{DynamicResource ControlBorder}" BorderThickness="1" CornerRadius="8" Padding="4,4,0,4" Margin="8" MinWidth="180">'
            .               '<Border.Effect><DropShadowEffect Color="Black" BlurRadius="14" ShadowDepth="4" Opacity="0.35"/></Border.Effect>'
            .               '<ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" CanContentScroll="False" MaxHeight="400" Margin="0" Padding="0"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained" Margin="0,0,4,0"/></ScrollViewer>'
            .             '</Border>'
            .           '</Popup>'
            .         '</Grid>'
            .       '</Border>'
            .       '<ControlTemplate.Triggers>'
            .         '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="White"/><Setter TargetName="GestureText" Property="Foreground" Value="#E6FFFFFF"/><Setter TargetName="ArrowPath" Property="Stroke" Value="White"/></Trigger>'
            .         '<Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="White"/><Setter TargetName="GestureText" Property="Foreground" Value="#E6FFFFFF"/><Setter TargetName="ArrowPath" Property="Stroke" Value="White"/></Trigger>'
            .         '<Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{DynamicResource TextSub}"/><Setter TargetName="GestureText" Property="Opacity" Value="0.6"/></Trigger>'
            .         '<Trigger Property="HasItems" Value="True"><Setter TargetName="ArrowPath" Property="Visibility" Value="Visible"/></Trigger>'
            .         '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsHighlighted" Value="True"/><Condition Property="HasItems" Value="True"/></MultiTrigger.Conditions><Setter Property="IsSubmenuOpen" Value="True"/></MultiTrigger>'
            .       '</ControlTemplate.Triggers>'
            .     '</ControlTemplate>'
            .   '</Setter.Value></Setter>'
            . '</Style>'
    }

    ; 支持滚轮滑动的 ContextMenu 模板
    _ContextMenuScrollStyle(padding := "4") {
        return ''
            . '<Style x:Key="{x:Static MenuItem.SeparatorStyleKey}" TargetType="Separator">'
            .   '<Setter Property="Margin" Value="8,3"/>'
            .   '<Setter Property="Height" Value="1"/>'
            .   '<Setter Property="HorizontalAlignment" Value="Stretch"/>'
            .   '<Setter Property="Template"><Setter.Value>'
            .     '<ControlTemplate TargetType="Separator">'
            .       '<Border Height="1" VerticalAlignment="Center" Background="{DynamicResource ControlBorder}" Opacity="0.6" SnapsToDevicePixels="True"/>'
            .     '</ControlTemplate>'
            .   '</Setter.Value></Setter>'
            . '</Style>'
            . '<Style TargetType="ContextMenu">'
            .   '<Setter Property="HasDropShadow" Value="False"/>'
            .   '<Setter Property="Template"><Setter.Value>'
            .     '<ControlTemplate TargetType="ContextMenu">'
            .       '<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="' padding '" Margin="8">'
            .         '<Border.Effect><DropShadowEffect Color="Black" BlurRadius="14" ShadowDepth="4" Opacity="0.35"/></Border.Effect>'
            .         '<ScrollViewer VerticalScrollBarVisibility="Auto" CanContentScroll="False">'
            .           '<ItemsPresenter/>'
            .         '</ScrollViewer>'
            .       '</Border>'
            .     '</ControlTemplate>'
            .   '</Setter.Value></Setter>'
            . '</Style>'
    }

    _ApplyCtxMenuTheme(cm) {
        if (!IsObject(cm))
            return
        ; 字体族走主题；字号在打开菜单时用 PopupFontSize（主题×Viewbox，脱离 Viewbox 的 Popup 才能跟正文一致）
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"
        cm.SetProp("Uid", "RmtTreeMenu").FontFamily(ff)
            .Background("{DynamicResource DropdownBg}")
            .BorderBrush("{DynamicResource InputStroke}")
            .BorderThickness("1")
            .Foreground("{DynamicResource TextMain}")
    }

        ; 打开右键菜单前同步字号（与 RmtDialog 同理：按主题字号，再乘主窗 Viewbox）
    _SyncCtxMenuFont(menuName := "") {
        if (!IsObject(this.ui))
            return
        names := []
        if (menuName != "")
            names.Push(menuName)
        else {
            names.Push(this.ctxMenuName)
            names.Push(this.branchCtxMenuName)
            names.Push(this.blankCtxMenuName)
        }
        scale := (IsObject(MainSoftData) && MainSoftData.HasProp("UiScale") && IsNumber(MainSoftData.UiScale) && Number(MainSoftData.UiScale) > 0)
            ? Number(MainSoftData.UiScale) / 100
            : 1
        fs := XAMLHost.FormatFontSize(XAMLHost.GetDesignFontSize() * scale)
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"
        for name in names {
            if (name == "")
                continue
            try this.ui.Update(name, "FontSize", String(fs))
            try this.ui.Update(name, "FontFamily", ff)
        }
    }

    ; 构建期写入：声明字号经 ApplyFontSizeDelta 后等于 PopupFontSize
    _CtxMenuFontSizeAttr() {
        return XAMLHost.PopupFontSizeDeclared()
    }

    ; 独立编辑器只构建当前右键菜单。三处共用分类数据，收藏每次按最新状态生成。
    _PrepareCmdMenu(menuName) {
        if (menuName == this.ctxMenuName)
            all := "MenuInsertNextCmd", fav := "MenuInsertFavCmd", action := "Next"
        else if (menuName == this.branchCtxMenuName)
            all := "MenuBranchAddCmd", fav := "MenuBranchInsertFavCmd", action := "Add"
        else if (menuName == this.blankCtxMenuName)
            all := "MenuBlankInsertCmd", fav := "MenuBlankInsertFavCmd", action := "Root"
        else if (menuName == "BlockCtxMenu") {
            if (this._cmdMenuRows == "")
                this._cmdMenuRows := this._BuildCmdMenuRows()
            for pair in [["MenuBlockInsertCmd", "Add"], ["MenuBlockInsertNextCmd", "Next"]] {
                if (!this._loadedCmdMenus.Has(pair[1])) {
                    this.ui.Update(pair[1], "MacroCommands", pair[2] this._cmdMenuRows)
                    this._loadedCmdMenus[pair[1]] := true
                }
            }
            rows := ""
            for index, label in this.CMDStrArr {
                if (this._favSet.Has(GetCommandKey(label)))
                    rows .= this._CmdMenuRow(index, label, "")
            }
            if (rows == "")
                rows := "`n0|||" GetLang("暂无收藏指令")
            this.ui.Update("MenuBlockInsertFavCmd", "MacroCommands", "Add" rows)
            this.ui.Update("MenuBlockInsertNextFavCmd", "MacroCommands", "Next" rows)
            return
        }
        else
            return
        if (!this._loadedCmdMenus.Has(all)) {
            if (this._cmdMenuRows == "")
                this._cmdMenuRows := this._BuildCmdMenuRows()
            this.ui.Update(all, "MacroCommands", action this._cmdMenuRows)
            this._loadedCmdMenus[all] := true
        }
        rows := ""
        for index, label in this.CMDStrArr {
            if (this._favSet.Has(GetCommandKey(label)))
                rows .= this._CmdMenuRow(index, label, "")
        }
        if (rows == "")
            rows := "`n0|||" GetLang("暂无收藏指令")
        this.ui.Update(fav, "MacroCommands", action rows)
    }

    _BuildCmdMenuRows() {
        byName := Map(), byKey := Map(), rows := ""
        for index, label in this.CMDStrArr {
            byName[label] := index
            byKey[GetCommandKey(label)] := index
        }
        for cat in this.CmdCategory {
            category := GetLang(cat.name)
            for key in cat.cmds {
                cfg := this._CmdConfigOf(key)
                index := IsObject(cfg) ? byName.Get(cfg.name, 0) : 0
                if (!index)
                    index := byKey.Get(key, 0)
                if (index)
                    rows .= this._CmdMenuRow(index, this.CMDStrArr[index], category)
            }
        }
        if (rows == "") {
            for index, label in this.CMDStrArr
                rows .= this._CmdMenuRow(index, label, "")
        }
        return rows
    }

    _CmdMenuRow(index, label, category) {
        rel := this.CmdIconFileMap.Get(label, "")
        icon := rel != "" && FileExist(RmtPaths.App(rel)) ? RmtPaths.AppImage(rel) : ""
        return "`n" index "|" category "|" icon "|" label
    }

    _OnMacroCommand(state, *) {
        if (this._closed || !RegExMatch(state.Get("MacroCommand", ""), "^(Next|Add|Root)_([0-9]+)$", &m))
            return
        index := Integer(m[2])
        if (this.CMDStrArr.Has(index))
            this.ContentMenuHandler(m[1] "_" this.CMDStrArr[index])
    }
