
    _BuildItemCardOpen(ns := "", t := 0, i := 0, forbid := false, rowSel := false, colorHex := "Transparent") {
        nsAttr := ns != "" ? " " ns : ""
        nameAttr := t > 0 ? ' Name="ItemCard_' t '_' i '"' : ""
        defBg := rowSel ? "{DynamicResource TabSelBg}" : ((t > 0 && forbid) ? "{DynamicResource ListRowForbidBg}" : "{DynamicResource ControlBg}")
        layout := this._ItemLayoutWide()
        statusWidth := this._ItemDragColW() + layout["color"] + layout["seq"]
        statusAttrs := t == 0 ? ' Background="{Binding ColorHex}"' : ' Name="Color_' t '_' i '" Background="' colorHex '"'
        ; 宏行最小高度 30；内容随主题字号加高，外层必须同步扩展以免裁掉控件底边。
        ; 左右边框延续模块卡轮廓，描边改用较软的 InputStroke；行间靠底部分隔，选中用淡底。
        return '<Border' nsAttr nameAttr ' BorderBrush="{DynamicResource ControlBorder}" ClipToBounds="False"' this._BorderSnap() '>'
            . '<Border.Style><Style TargetType="Border">'
            . '<Setter Property="CornerRadius" Value="0"/>'
            . '<Setter Property="BorderThickness" Value="1,0,1,0"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="Margin" Value="8,0,8,0"/>'
            . '<Setter Property="Padding" Value="4,4,4,4"/>'
            . '<Setter Property="Background" Value="' defBg '"/>'
            . '<Setter Property="MinHeight" Value="' (this._CtrlH() + 8) '"/>'
            . '<Style.Triggers>'
            . '<DataTrigger Binding="{Binding IsLastInFold}" Value="True"><Setter Property="BorderThickness" Value="1,0,1,1"/><Setter Property="CornerRadius" Value="0,0,8,8"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding Forbid}" Value="True"><Setter Property="Background" Value="{DynamicResource ListRowForbidBg}"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding FoldForbid}" Value="True"><Setter Property="Background" Value="{DynamicResource ListRowForbidBg}"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding RowSel}" Value="True"><Setter Property="Background" Value="{DynamicResource TabSelBg}"/></DataTrigger>'
            . '</Style.Triggers></Style></Border.Style>'
            . '<Grid MinHeight="' this._CtrlH() '" VerticalAlignment="Center"' this._ItemForbidOpacityAttrs(t == 0, t, i, forbid) '>'
            . this._ItemForbidOpacityStyle(t == 0)
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="' this._ItemDragColW() '"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<Border Grid.ColumnSpan="2" HorizontalAlignment="Left" VerticalAlignment="Stretch" Width="' statusWidth '"'
            . ' Margin="0" Opacity="0.55" IsHitTestVisible="False"' statusAttrs '/>'
            . '<Grid Grid.Column="0" VerticalAlignment="Stretch" HorizontalAlignment="Stretch" ClipToBounds="False">'
            . this._BuildRowSelDotXaml(t == 0, t, i, rowSel)
            . '<Grid VerticalAlignment="Center" HorizontalAlignment="Left" Margin="0">' this._BuildDragHandleXaml() '</Grid>'
            . '</Grid>'
            . '<Grid Grid.Column="1" Uid="RmtMacroRowLayout" Tag="' this._FoldCenterOffset() '" MinHeight="' this._CtrlH() '">'
    }

    _ItemCardClose() {
        return '</Grid></Grid></Border>'
    }

    ; 禁用时内容整体变淡（边框/文字一起暗淡），不靠深色底
    _ItemForbidOpacityAttrs(vlMode, t := 0, i := 0, forbid := false) {
        if (vlMode)
            return ""
        return ' Name="ItemCardInner_' t '_' i '" Opacity="' (forbid ? this._ForbidContentOpacity() : "1") '"'
    }

    _ForbidContentOpacity() {
        return "0.42"
    }

    _ItemForbidOpacityStyle(vlMode) {
        if (!vlMode)
            return ""
        op := this._ForbidContentOpacity()
        return '<Grid.Style><Style TargetType="Grid"><Setter Property="Opacity" Value="1"/>'
            . '<Style.Triggers>'
            . '<DataTrigger Binding="{Binding Forbid}" Value="True"><Setter Property="Opacity" Value="' op '"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding FoldForbid}" Value="True"><Setter Property="Opacity" Value="' op '"/></DataTrigger>'
            . '</Style.Triggers></Style></Grid.Style>'
    }

    _BuildRowSelDotXaml(vlMode, t := 0, i := 0, rowSel := false) {
        ; 选中：左侧 3px Accent 条 + 右上角圆点，避免只靠淡底辨认。
        bar := '<Border Width="3" HorizontalAlignment="Left" VerticalAlignment="Stretch" Background="{DynamicResource Accent}" Margin="-4,0,0,0" CornerRadius="1.5" IsHitTestVisible="False"/>'
        if (vlMode) {
            return '<Grid HorizontalAlignment="Stretch" VerticalAlignment="Stretch" IsHitTestVisible="False">'
                . '<Grid.Style><Style TargetType="Grid"><Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding RowSel}" Value="True"><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
                . '</Style></Grid.Style>' bar
                . '<Ellipse Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="-3,-3,0,0"/>'
                . '</Grid>'
        }
        vis := rowSel ? "Visible" : "Collapsed"
        return '<Grid Name="RowSelDot_' t '_' i '" Visibility="' vis '" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" IsHitTestVisible="False">'
            . bar
            . '<Ellipse Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="-3,-3,0,0"/>'
            . '</Grid>'
    }

    _BuildSeqNoXaml(vlMode, t := 0, i := 0, rowSel := false) {
        seqText := vlMode ? "{Binding SeqNo}" : (BuildMacroGroupSequenceNumbers(MySoftData.TableInfo[t])[i] ".")
        nameBtn := vlMode ? ' Tag="Seq"' : ' Name="SeqBtn_' t '_' i '" Tag="Seq"'
        btn := '<Button' nameBtn ' Cursor="Hand" Focusable="False" HorizontalAlignment="Left" VerticalAlignment="Center" Background="Transparent" BorderThickness="0" Padding="0" HorizontalContentAlignment="Left">'
            . '<Button.Template><ControlTemplate TargetType="Button"><Border Background="Transparent" Padding="0"><ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center"/></Border></ControlTemplate></Button.Template>'
            . '<TextBlock Text="' seqText '" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}"/>'
            . '</Button>'
        return '<Grid Grid.Column="1" VerticalAlignment="Center" HorizontalAlignment="Stretch" Margin="0">'
            . btn
            . '</Grid>'
    }

    ; 模块 = 一张卡片：头行是卡片上半部（圆角在上），条目行补左右边线，
    ; 最后一行收底边与下圆角。折叠或无条目时，模块头自己就是整张卡片。
    _BuildFoldCardBorderOpen() {
        return '<Border BorderBrush="{DynamicResource ControlBorder}" ClipToBounds="False"' this._BorderSnap() '>'
            . '<Border.Style><Style TargetType="Border">'
            . '<Setter Property="Background" Value="{DynamicResource FoldHeaderBg}"/>'
            . '<Setter Property="CornerRadius" Value="8,8,0,0"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Margin" Value="8,4,8,0"/>'
            . '<Setter Property="Padding" Value="0"/>'
            . '<Style.Triggers>'
            . '<DataTrigger Binding="{Binding IsFirstFold}" Value="True"><Setter Property="Margin" Value="8,6,8,0"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding IsLastInFold}" Value="True"><Setter Property="CornerRadius" Value="8,8,8,8"/></DataTrigger>'
            . '<DataTrigger Binding="{Binding FoldForbid}" Value="True"><Setter Property="Background" Value="{DynamicResource ListRowForbidBg}"/></DataTrigger>'
            . '</Style.Triggers></Style></Border.Style>'
    }

    _TriggerEntries(field, virtual, id, text := "") {
        field := RegExReplace(field, '<TextBlock Text="&#xE92E;"[^>]*/>', "")
        visibility := virtual ? (id == "TKBtn" ? "{Binding LegacyEntriesVis}" : "{Binding TKGlyphVis}") : (text == "" ? "Visible" : "Collapsed")
        ; 空键位只显示两个入口，隐藏整宽按钮，间隙也不会响应点击。
        if (virtual)
            field := '<Grid SnapsToDevicePixels="True" UseLayoutRounding="True"><Grid.Style><Style TargetType="Grid"><Style.Triggers>'
                . '<DataTrigger Binding="' visibility '" Value="Visible"><Setter Property="Visibility" Value="Collapsed"/></DataTrigger>'
                . '</Style.Triggers></Style></Grid.Style>' field '</Grid>'
        else
            field := '<Grid Name="' id '_Field" SnapsToDevicePixels="True" UseLayoutRounding="True" Visibility="' (text == "" ? "Collapsed" : "Visible") '">' field '</Grid>'
        result := '<Grid HorizontalAlignment="Stretch" SnapsToDevicePixels="True" UseLayoutRounding="True">' field '<UniformGrid ' (virtual ? '' : 'Name="' id '_Entries" ') 'Rows="1" Columns="2" Width="206" Visibility="' visibility '">'
        for entry in [["Keyboard", "&#xE92E;", "按键触发键"], ["Joy", "&#xE7FC;", "手柄触发键"]] {
            attr := virtual ? 'Tag="' id entry[1] '"' : 'Name="' id '_' entry[1] '"'
            result .= '<Button ' attr ' Style="{StaticResource RmtItemFieldBtn}" HorizontalAlignment="Stretch" Margin="0,0,4,0" ToolTip="' GetLang(entry[3]) '">'
                . '<TextBlock Text="' entry[2] '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center"/></Button>'
        }
        return result '</UniformGrid></Grid>'
    }

    _GestureEntries(virtual, id := "", value := "", isFold := false) {
        if (!virtual && !isFold)
            display := GestureCardDisplay(value)
        xaml := '<UniformGrid Rows="1" Width="202">'
        for entry in [["Mouse", "鼠标手势", "E962", 18], ["Touch", "触控板手势", "EFA5", 22]] {
            source := entry[1]
            mouse := source == "Mouse"
            attr := virtual ? 'Tag="' (isFold ? "Fold" : "") 'Gesture' source '"' : 'Name="' id source '"'
            label := this._XmlEsc(GetLang(entry[2]))
            icon := ' Text="&#x' entry[3] ';" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' entry[4] '"'
                . ' HorizontalAlignment="Center" VerticalAlignment="Center"'
            xaml .= '<Button ' attr ' Style="{StaticResource RmtItemFieldBtn}" Margin="0,0,4,0" AutomationProperties.Name="' label '"'
            if (isFold) {
                xaml .= ' ToolTip="' label '"><TextBlock' icon '/></Button>'
                continue
            }
            tooltip := virtual ? "{Binding TKStr}" : this._XmlEsc(GestureDisplay(value))
            visibility := virtual ? "{Binding " source "EntryVis}" : display.%source "Vis"%
            iconVis := virtual ? "{Binding Gesture." source "IconVis}" : this._GestureIconVis(display, source)
            iconName := virtual ? "" : ' Name="' id source 'Icon"'
            xaml .= ' Visibility="' visibility '" ToolTip="' tooltip '" HorizontalContentAlignment="Stretch"><Grid>'
                . '<TextBlock' iconName icon ' Visibility="' iconVis '"/>'
            if (mouse) {
                pathName := virtual ? "" : ' Name="' id 'MousePath"'
                startName := virtual ? "" : ' Name="' id 'MouseStart"'
                geometry := virtual ? "{Binding Gesture.MousePath}" : display.MousePath
                start := virtual ? "{Binding Gesture.MouseStart}" : display.MouseStart
                xaml .= '<Canvas Width="28" Height="22" HorizontalAlignment="Center" VerticalAlignment="Center">'
                    . '<Path' pathName ' Data="' geometry '" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6"'
                    . ' StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                    . '<Path' startName ' Data="' start '" Fill="{DynamicResource TextMain}"/></Canvas>'
            } else {
                caption := virtual ? "{Binding Gesture.TouchText}" : this._XmlEsc(display.TouchText)
                textName := virtual ? "" : ' Name="' id 'TouchText"'
                xaml .= '<TextBlock' textName ' Text="' caption '" TextAlignment="Center" TextTrimming="CharacterEllipsis"'
                    . ' VerticalAlignment="Center" FontSize="' this._ListFs() '"/>'
            }
            xaml .= '</Grid></Button>'
        }
        return xaml '</UniformGrid>'
    }

    _GestureIconVis(display, source) {
        empty := source == "Mouse" ? display.MouseStart == "M0,0" : display.TouchText == ""
        return empty ? "Visible" : "Collapsed"
    }

    _BuildTKBtnInnerXaml(tkStr, vlMode, bindingName := "TKStr", glyph := "") {
        kb := glyph != "" ? glyph : '&#xE92E;'
        if (vlMode) {
            ; 可见性由数据侧直接给 TKTextVis / TKGlyphVis（VListRow / VListFold 均有），
            ; 内联 DataTrigger 在注入模板中不生效，不能靠它切换
            binding := "{Binding " bindingName "}"
            return '<Grid>'
                . '<TextBlock Text="' binding '" TextWrapping="NoWrap" TextAlignment="Center" HorizontalAlignment="Stretch" FontSize="14" TextTrimming="CharacterEllipsis" ToolTip="{Binding ' bindingName '}" Visibility="{Binding TKTextVis}"/>'
                . '<TextBlock Text="' kb '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="{Binding TKGlyphVis}"/>'
                . '</Grid>'
        }
        if (tkStr == "")
            return '<TextBlock Text="' kb '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
        esc := this._XmlEsc(tkStr)
        return '<TextBlock Text="' esc '" ToolTip="' esc '" TextWrapping="NoWrap" TextAlignment="Center" HorizontalAlignment="Stretch" FontSize="14" TextTrimming="CharacterEllipsis"/>'
    }

    ; 定时宏「宏配置」：未编辑=时钟 E121；已保存=秒表 E916
    _BuildTimingConfigBtnInnerXaml(vlMode, t := 0, i := 0, configured := false) {
        clock := '&#xE121;'
        timer := '&#xE916;'
        font := ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextMain}"'
        if (vlMode) {
            return '<Grid ClipToBounds="False" IsHitTestVisible="False">'
                . '<TextBlock Text="' clock '" Visibility="{Binding ClockVis}"' font '/>'
                . '<TextBlock Text="' timer '" Visibility="{Binding TimerVis}"' font '/>'
                . '</Grid>'
        }
        emptyVis := configured ? "Collapsed" : "Visible"
        setVis := configured ? "Visible" : "Collapsed"
        return '<Grid ClipToBounds="False" IsHitTestVisible="False">'
            . '<TextBlock Name="TimingCfgEmpty_' t '_' i '" Text="' clock '" Visibility="' emptyVis '"' font '/>'
            . '<TextBlock Name="TimingCfgSet_' t '_' i '" Text="' timer '" Visibility="' setVis '"' font '/>'
            . '</Grid>'
    }

    ; 轮盘宏/浮窗宏的“触发键”位置实际用于图片配置：未配置显示通用图片图标，
    ; 已配置则直接显示对应图片的缩略图。
    _BuildImageConfigBtnInnerXaml(vlMode, t := 0, i := 0, imagePath := "") {
        photo := '&#xE91B;'
        font := ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" Foreground="{DynamicResource TextMain}"'
        if (vlMode) {
            return '<Grid Width="24" Height="20" IsHitTestVisible="False">'
                . '<TextBlock Text="' photo '" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="{Binding PhotoVis}"' font '/>'
                . '<Image Source="{Binding ConfigImagePath}" Width="20" Height="20" Stretch="UniformToFill" Visibility="{Binding TKThumbVis}"/>'
                . '</Grid>'
        }
        configured := imagePath != ""
        iconVis := configured ? "Collapsed" : "Visible"
        imageVis := configured ? "Visible" : "Collapsed"
        src := this._XmlEsc(RmtPaths.ImageSource(imagePath))
        return '<Grid Width="24" Height="20" IsHitTestVisible="False">'
            . '<TextBlock Name="ImageCfgGlyph_' t '_' i '" Text="' photo '" Visibility="' iconVis '" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center"' font '/>'
            . '<Image Name="ImageCfgThumb_' t '_' i '" Source="' src '" Visibility="' imageVis '" Width="20" Height="20" Stretch="UniformToFill"/>'
            . '</Grid>'
    }

    _BuildVirtualItemConfigBtnInnerXaml() {
        return '<Grid>'
            . '<Grid Visibility="{Binding KeyInputVis}"><TextBlock Text="{Binding SourceGlyph}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="{Binding TKGlyphVis}"/><TextBlock Text="{Binding TKStr}" HorizontalAlignment="Stretch" VerticalAlignment="Center" TextAlignment="Center" TextTrimming="CharacterEllipsis" ToolTip="{Binding TKStr}" Visibility="{Binding TKTextVis}"/></Grid>'
            . '<Grid Visibility="{Binding ImageConfigVis}">' this._BuildImageConfigBtnInnerXaml(true) '</Grid>'
            . '<Grid Visibility="{Binding TimingConfigVis}">' this._BuildTimingConfigBtnInnerXaml(true) '</Grid>'
            . '</Grid>'
    }

    _GetItemConfigImagePath(t, item, kind) {
        path := item.IcoPath
        if (path == "" || path == "0")
            return ""
        if (FileExist(path))
            return path
        dirName := kind == "Panel" ? "UIIcon" : "MenuIcon"
        fullPath := RmtPaths.Profile(MySoftData.CurSettingName, "Images\" dirName "\" path)
        return FileExist(fullPath) ? fullPath : ""
    }

    ; 空模块可切换类型；配置条目或类型专用配置后锁定。
    _BuildFoldKindXaml(t, f, fold, vlMode) {
        fs := this._ListFs()
        lineH := fs + 5
        attrs := vlMode ? 'Tag="FoldKind" SelectedIndex="{Binding FoldKind, Mode=OneWay}" IsEnabled="{Binding FoldKindEnabled}"'
            : 'Name="FoldKind_' t '_' f '" SelectedIndex="' FoldKindCode(GetFoldKind(fold, MySoftData.TableInfo[t])) '" IsEnabled="' (CanChangeFoldKind(MySoftData.TableInfo[t], fold) ? "True" : "False") '"'
        xaml := '<ComboBox ' attrs ' Width="' this._foldKindW '" Height="' this._CtrlH() '" Margin="0,0,4,0" ToolTipService.ShowOnDisabled="True">'
            . '<ComboBox.Style><Style TargetType="ComboBox" BasedOn="{StaticResource RmtItemCombo}"><Setter Property="Padding" Value="8,0,20,0"/><Setter Property="HorizontalContentAlignment" Value="Left"/><Setter Property="ToolTip" Value="' GetLang("空模块可切换类型，已有配置后锁定") '"/><Style.Triggers>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/><Setter Property="Cursor" Value="Arrow"/><Setter Property="ToolTip" Value="' GetLang("已有配置，不能切换类型") '"/></Trigger>'
            . '</Style.Triggers></Style></ComboBox.Style>'
        for kind in FoldKinds() {
            label := this._XmlEsc(GetLang(FoldKindLabel(kind)))
            ; 使用内容模板直接呈现图标，避免选中项被克隆为 VisualBrush 后裁掉字形边缘。
            xaml .= '<ComboBoxItem Content="' label '" AutomationProperties.Name="' label '"><ComboBoxItem.ContentTemplate><DataTemplate><StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">'
                . '<TextBlock Text="' this._XmlEsc(FoldKindGlyph(kind)) '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' (fs + 1) '" Width="' (fs + 5) '" TextAlignment="Center" Height="' lineH '" LineHeight="' lineH '" LineStackingStrategy="BlockLineHeight" Padding="0" Margin="0,0,2,0" VerticalAlignment="Center"/>'
                . '<TextBlock Text="{Binding}" FontSize="' fs '" Height="' lineH '" LineHeight="' lineH '" LineStackingStrategy="BlockLineHeight" Padding="0" VerticalAlignment="Center"/></StackPanel></DataTemplate></ComboBoxItem.ContentTemplate></ComboBoxItem>'
        }
        return xaml '</ComboBox>'
    }

    _BuildFoldRemarkFieldXaml(t, f, remark, vlMode) {
        foldFs := this._ListFs()
        ph := this._XmlEsc(GetLang("请输入备注信息"))
        fw := this._foldFieldW
        box := this._FoldFieldBoxAttrs()
        if (vlMode) {
            ; 占位符绑 TextBox.Text（模板内局部名），按键即隐；不绑 FoldRemark（LostFocus 才回写）
            return '<Grid MaxWidth="' fw '" MinWidth="32" MinHeight="' this._CtrlH() '">'
                . '<TextBox Name="FoldRemarkBox" Tag="FoldRemark" Text="{Binding FoldRemark}"' box '/>'
                . '<TextBlock Text="' ph '" IsHitTestVisible="False" VerticalAlignment="Center" Margin="5,0,1,0" HorizontalAlignment="Left" Foreground="{DynamicResource TextSub}" Opacity="0.55" FontSize="' foldFs '">'
                . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=FoldRemarkBox}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
                . '</Style></TextBlock.Style></TextBlock></Grid>'
        }
        return '<Grid MaxWidth="' fw '" MinWidth="32" MinHeight="' this._CtrlH() '">'
            . '<TextBox Name="FoldRemark_' t '_' f '" Text="' this._XmlEsc(remark) '"' box '/>'
            . '<TextBlock Text="' ph '" IsHitTestVisible="False" VerticalAlignment="Center" Margin="5,0,1,0" HorizontalAlignment="Left" Foreground="{DynamicResource TextSub}" Opacity="0.55" FontSize="' foldFs '">'
            . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
            . '<Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=FoldRemark_' t '_' f '}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
            . '</Style></TextBlock.Style></TextBlock></Grid>'
    }

    _BuildItemRemarkFieldXaml(t, i, remark, vlMode) {
        foldFs := this._ListFs()
        ph := this._XmlEsc(GetLang("请输入备注信息"))
        box := this._FoldFieldBoxAttrs(' ToolTip="' GetLang("备注") '" Padding="4,0,1,0"')
        if (vlMode) {
            ; 占位符绑 TextBox.Text（模板内局部名），按键即隐；不绑 Remark（LostFocus 才回写）
            return '<Grid Grid.Column="2" MinHeight="' this._CtrlH() '" Margin="-5,0,0,0">'
                . '<TextBox Name="RemarkBox" Tag="Remark" Text="{Binding Remark}"' box '/>'
                . '<TextBlock Text="' ph '" IsHitTestVisible="False" VerticalAlignment="Center" Margin="5,0,1,0" HorizontalAlignment="Left" Foreground="{DynamicResource TextSub}" Opacity="0.55" FontSize="' foldFs '">'
                . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=RemarkBox}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
                . '</Style></TextBlock.Style></TextBlock></Grid>'
        }
        return '<Grid Grid.Column="2" MinHeight="' this._CtrlH() '" Margin="-5,0,0,0">'
            . '<TextBox Name="Remark_' t '_' i '" Text="' this._XmlEsc(remark) '"' box '/>'
            . '<TextBlock Text="' ph '" IsHitTestVisible="False" VerticalAlignment="Center" Margin="5,0,1,0" HorizontalAlignment="Left" Foreground="{DynamicResource TextSub}" Opacity="0.55" FontSize="' foldFs '">'
            . '<TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/>'
            . '<Style.Triggers><DataTrigger Binding="{Binding Text, ElementName=Remark_' t '_' i '}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
            . '</Style></TextBlock.Style></TextBlock></Grid>'
    }

    ; 宏页签不展示模块前台；虚拟列表用绑定，实体行按模块种类折叠
    _FoldFrontVisAttr(t, vlMode) {
        if (vlMode)
            return ' Visibility="{Binding ShowFrontVisibility}"'
        return ""
    }

    _BuildFoldFrontCenterXaml(t, f, frontInfo, vlMode) {
        fw := this._foldFrontW
        box := this._FoldFieldBoxAttrs(' IsReadOnly="True" HorizontalScrollBarVisibility="Hidden" VerticalScrollBarVisibility="Disabled"')
        iconFont := ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14"'
        frontIconGrid := XAML_Generator("Grid").Width(26).MinWidth(26).VerticalAlignment("Center")
            .TextElement_Foreground("{DynamicResource TextMain}").Margin("0,0,6,0").ToolTip(GetLang("目标窗口"))
        RmtFormLabel._AddGlyph(frontIconGrid, RmtFormLabel.GlyphFor("目标窗口"), 24)
        frontIcon := frontIconGrid.ToString()
        if (vlMode) {
            return frontIcon
                . '<TextBox Tag="FoldFront" Text="{Binding FoldFront}" Width="' fw '"' box '/>'
                . '<Button Tag="FoldFrontBtn" Style="{StaticResource RmtFoldToolBtn}" Content="&#xE70F;" ToolTip="' GetLang("编辑") '"' iconFont ' Margin="4,0,0,0"/>'
                . '<Border Tag="FoldFrontHelp" Cursor="Help" Focusable="False" ToolTipService.InitialShowDelay="0" ToolTipService.ShowDuration="600000" ToolTip="' this._XmlEsc(FoldFrontHelpTip()) '" Margin="4,0,0,0" Width="' this._CtrlH() '" Height="' this._CtrlH() '" Background="Transparent" VerticalAlignment="Center"><TextBlock Text="?" FontSize="14" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}" IsHitTestVisible="False"/></Border>'
        }
        return frontIcon
            . '<TextBox Name="FoldFront_' t '_' f '" Text="' this._XmlEsc(frontInfo) '" Width="' fw '"' box '/>'
            . '<Button Name="FoldFrontBtn_' t '_' f '" Style="{StaticResource RmtFoldToolBtn}" Content="&#xE70F;" ToolTip="' GetLang("编辑") '"' iconFont ' Margin="4,0,0,0"/>'
            . '<Border Name="FoldFrontHelp_' t '_' f '" Cursor="Help" Focusable="False" ToolTipService.InitialShowDelay="0" ToolTipService.ShowDuration="600000" ToolTip="' this._XmlEsc(FoldFrontHelpTip()) '" Margin="4,0,0,0" Width="' this._CtrlH() '" Height="' this._CtrlH() '" Background="Transparent"><TextBlock Text="?" FontSize="14" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center" Foreground="{DynamicResource TextSub}" IsHitTestVisible="False"/></Border>'
    }

    _BuildItemRow(t, i) {
        tableItem := MySoftData.TableInfo[t]
        item := tableItem.Items[i]
        ; 行类型由所属模块种类决定；触发通道由条目自身的 TriggerSource 决定。
        ; 合并后所有宏同表混排，都不能再按表 Symbol 判定。
        kind := GetItemFoldData(tableItem, i).kind
        triggerSymbol := GetMacroTriggerSymbol(tableItem, item)
        isMenu := kind == "Wheel"
        isUI := kind == "Panel"
        isImageConfig := isMenu || isUI
        isTiming := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Timing"
        isVoice := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Voice"
        isNetwork := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Network"
        isGesture := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Gesture"
        isMacroLib := !FoldKindUsesModuleKey(kind) && triggerSymbol == "SubMacro"   ; 触发方式=宏：不绑触发，供宏操作调用
        canEditTKType := kind == "Trigger" && triggerSymbol == "Normal"
        hasTriggerEntries := kind == "Trigger" || kind == "Replace"

        if (isVoice) {
            ; 语音宏：触发键列显示唤醒词
            tkStr := item.VoiceKeywords
            tkStr := tkStr == "" ? GetLang("编辑") : tkStr
        } else if (isNetwork) {
            ; §23 网络宏：触发键列显示「复制链接」，点击/右键=直接复制单次 URL
            tkStr := item.ID == "" ? GetLang("编辑") : GetLang("复制链接")
        } else if (isTiming || isGesture || isMacroLib) {
            tkStr := ""
        } else {
            tkStr := FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(item.TK))
            tkStr := tkStr == "" ? GetLang("编辑") : tkStr
        }
        loopStr := item.LoopCount == "-1" ? GetLang("无限") : item.LoopCount
        colorState := item.ColorState
        colorHex := colorState == 1 ? "#2E7D32" : colorState == 2 ? "#F9A825" : colorState == 3 ? "#C62828" : "Transparent"
        tkTypeIdx := item.TriggerType - 1
        if (isUI)
            tkTypeIdx := 3

        if (hasTriggerEntries && tkStr == GetLang("编辑"))
            tkStr := ""
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        rowSel := this._sideTreeSel.Has(t) && this._sideTreeSel[t] == item.ID
        triggerField := '<Button Name="TKBtn_' t '_' i '" Style="{StaticResource RmtItemFieldBtn}" HorizontalContentAlignment="Stretch" Width="202" Margin="0,0,4,0" ToolTip="' GetLang(isImageConfig ? "编辑" : (isTiming ? "定时" : "触发键")) '" IsEnabled="' (isMacroLib ? "False" : "True") '">' (isImageConfig ? this._BuildImageConfigBtnInnerXaml(false, t, i, this._GetItemConfigImagePath(t, item, kind)) : (isTiming ? this._BuildTimingConfigBtnInnerXaml(false, t, i, HasTimingConfig(item)) : this._BuildTKBtnInnerXaml(tkStr, false, "TKStr", isMacroLib ? '&#xE768;' : ""))) '</Button>'
        if (isGesture)
            triggerField := this._GestureEntries(false, "Gesture_" t "_" i "_", item.TK)
        xaml := this._BuildItemCardOpen(ns, t, i, item.Forbid || GetItemFoldForbidState(tableItem, i), rowSel, colorHex)
            . '<Grid.ColumnDefinitions>' this._ItemInnerColDefs() '</Grid.ColumnDefinitions>'
            . this._BuildSeqNoXaml(false, t, i, rowSel)
            . this._BuildItemRemarkFieldXaml(t, i, item.Remark, false)
            . '<DockPanel Grid.Column="4" LastChildFill="True" HorizontalAlignment="Stretch" SnapsToDevicePixels="True" UseLayoutRounding="True" Visibility="' (kind == "Replace" ? "Visible" : "Visible") '" Margin="0">'
            . (kind == "Trigger" ? this._BuildTriggerSourceCombo(false, t, i) : '<Border DockPanel.Dock="Left" Width="56"/>')
            . (hasTriggerEntries ? this._TriggerEntries(triggerField, false, "TKBtn_" t "_" i, tkStr) : triggerField)
            . '</DockPanel>'
            . (isNetwork ? '<Button Grid.Column="5" Name="NetHelp_' t '_' i '" Style="{StaticResource RmtItemFieldBtn}" Width="' this._CtrlH() '" HorizontalAlignment="Left" Margin="0,0,4,0" Content="&#xE946;" ToolTip="' GetLang("网络触发说明") '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14"/>' : '')
            . '<ComboBox Grid.Column="5" Name="TKType_' t '_' i '" Width="52" Style="{StaticResource RmtItemSourceCombo}" Margin="0" SelectedIndex="' tkTypeIdx '" IsEnabled="' (canEditTKType ? "True" : "False") '" Visibility="' ((GetMacroTriggerSymbol(tableItem, item) == "String" || isMacroLib || isNetwork || isMenu || isUI || isVoice || isTiming || isGesture || kind == "Replace") ? "Collapsed" : "Visible") '" ToolTip="' GetLang("触发类型") '">'
            . this._BuildTriggerTypeComboItems()
            . '</ComboBox>'
            . this._BuildItemEditGroupWrap(false, t
                , this._BuildItemEditBtnXaml(t, i, item, false)
                . '<ComboBox Grid.Column="1" Name="Loop_' t '_' i '" Style="{StaticResource RmtItemCombo}" Margin="0,0,4,0" IsEditable="True" IsEnabled="' (kind == "Replace" ? "False" : "True") '" ToolTip="' GetLang("循环次数") '">'
                . '<ComboBoxItem Content="' GetLang("无限") '"/>'
                . '</ComboBox>'
                . '<Button Grid.Column="2" Name="Setting_' t '_' i '" Style="{StaticResource RmtItemPrimaryBtn}" Margin="0" ToolTip="' GetLang("设置") '">' RmtWindowTitleFluentXaml("flash-settings", 20, "{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}") '</Button>')
            . '<StackPanel Grid.Column="11" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">'
            . '<Button Name="Copy_' t '_' i '" Style="{StaticResource RmtFoldToolBtn}" Content="&#xE8C8;" ToolTip="' GetLang("复制") '" AutomationProperties.Name="' GetLang("复制") '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14"/>'
            . this._BuildItemForbidBtnXaml(t, i, item.Forbid, false)
            . '<Button Name="Del_' t '_' i '" Style="{StaticResource RmtFoldDangerBtn}" Content="&#xE74D;" ToolTip="' GetLang("删除") '" AutomationProperties.Name="' GetLang("删除") '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14" Margin="0"/>'
            . '</StackPanel>'
            . this._ItemCardClose()
        return xaml
    }

    _BuildItemEditBtnInnerXaml(macroStr := "", vlMode := false) {
        empty := vlMode ? "{Binding EditPreview.EmptyVis}" : (SplitMacro(macroStr).Length ? "Collapsed" : "Visible")
        x := '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" VerticalAlignment="Center">'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="&#xE70F;" Visibility="' empty '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14" MinWidth="18" TextAlignment="Center" Margin="0,0,6,0" VerticalAlignment="Center"/>'
            . '<Grid Grid.Column="1"><TextBlock Text="' this._XmlEsc(GetLang("编辑宏")) '" Visibility="' empty '" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
        if (vlMode) {
            x .= '<ItemsControl ItemsSource="{Binding EditPreview.Icons}" Visibility="{Binding EditPreview.IconsVis}" HorizontalAlignment="Center">'
                . '<ItemsControl.ItemsPanel><ItemsPanelTemplate><StackPanel Orientation="Horizontal"/></ItemsPanelTemplate></ItemsControl.ItemsPanel>'
                . '<ItemsControl.ItemTemplate><DataTemplate><Grid Width="20" Height="20" Margin="0,0,4,0">'
                . '<Image Source="{Binding Bitmap}" Visibility="{Binding ImageVis}"/>'
                . '<TextBlock Text="&#xE713;" Visibility="{Binding FallbackVis}" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" VerticalAlignment="Center"/>'
                . '</Grid></DataTemplate></ItemsControl.ItemTemplate></ItemsControl>'
        } else {
            x .= '<StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">'
            for path in GetMacroPreviewIconPaths(macroStr) {
                if (path != "-")
                    x .= '<Image Source="' this._XmlEsc(path) '" Width="20" Height="20" Margin="0,0,4,0"/>'
                else
                    x .= '<TextBlock Text="&#xE713;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" Width="20" Margin="0,0,4,0" VerticalAlignment="Center"/>'
            }
            x .= '</StackPanel>'
        }
        return x '</Grid></Grid>'
    }

    _BuildItemEditBtnXaml(t, i, item, vlMode) {
        tip := this._XmlEsc(GetLang("编辑宏"))
        col := ' Grid.Column="0"'
        if (vlMode)
            return '<Button' col ' Tag="Edit" Width="Auto" HorizontalAlignment="Stretch" Style="{StaticResource RmtItemEditBtn}" ToolTip="' tip '">' this._BuildItemEditBtnInnerXaml("", true) '</Button>'
        return '<Button' col ' Name="Edit_' t '_' i '" Width="Auto" HorizontalAlignment="Stretch" Style="{StaticResource RmtItemEditBtn}" ToolTip="' tip '">' this._BuildItemEditBtnInnerXaml(ItemMacroEditors.Text(item)) '</Button>'
    }

    ; 所有模块与触发来源共用同一组宏操作列，不按触发状态切换覆盖层。
    _BuildItemEditGroupWrap(vlMode, t, inner) {
        return '<Grid Grid.Column="7" Grid.ColumnSpan="3" HorizontalAlignment="Left" VerticalAlignment="Stretch">'
            . this._BuildItemEditGroupBody(inner)
            . '</Grid>'
    }

    _BuildItemEditGroupBody(inner) {
        L := this._ItemLayoutWide()
        return '<Grid HorizontalAlignment="Left" VerticalAlignment="Stretch">'
            . '<Grid.ColumnDefinitions>'
            . '<ColumnDefinition Width="' L["edit"] '"/>'
            . '<ColumnDefinition Width="' L["loop"] '"/>'
            . '<ColumnDefinition Width="' L["setting"] '"/>'
            . '</Grid.ColumnDefinitions>'
            . inner
            . '</Grid>'
    }

    _BuildItemForbidBtnXaml(t, i, forbidState, vlMode) {
        if (vlMode) {
            return '<Grid VerticalAlignment="Center" ClipToBounds="False">'
                . '<Button Tag="Forbid" Content="&#xE25B;" ToolTip="' GetLang("禁用") '" Style="{StaticResource RmtItemForbidBtn}"/>'
                . '<Ellipse Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,2,6,0" IsHitTestVisible="False">'
                . '<Ellipse.Style><Style TargetType="Ellipse"><Setter Property="Visibility" Value="Collapsed"/>'
                . '<Style.Triggers><DataTrigger Binding="{Binding Forbid}" Value="True"><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers>'
                . '</Style></Ellipse.Style></Ellipse></Grid>'
        }
        actBg := forbidState ? "{DynamicResource ActionBg}" : "{DynamicResource ControlBg}"
        actBr := forbidState ? "{DynamicResource ActionStroke}" : "{DynamicResource ControlBorder}"
        actFg := forbidState ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}"
        dotVis := forbidState ? "Visible" : "Collapsed"
        return '<Grid VerticalAlignment="Center" ClipToBounds="False">'
            . '<Button Name="Forbid_' t '_' i '" Tag="Forbid" Content="&#xE25B;" ToolTip="' GetLang("禁用") '" Style="{StaticResource RmtFoldToolBtn}"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="14"'
            . ' Background="' actBg '" BorderBrush="' actBr '" Foreground="' actFg '"/>'
            . '<Grid Name="ForbidDot_' t '_' i '" Visibility="' dotVis '"><Ellipse Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,2,2,0" IsHitTestVisible="False"/></Grid>'
            . '</Grid>'
    }

    _BindItemRow(t, i) {
        tableItem := MySoftData.TableInfo[t]
        ; 行类型按所属模块种类（合并后同表可混排）
        kind := GetItemFoldData(tableItem, i).kind
        triggerSymbol := GetMacroTriggerSymbol(tableItem, tableItem.Items[i])
        isTriggerStr := triggerSymbol == "String"
        isTiming := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Timing"
        isGesture := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Gesture"
        isMenu := kind == "Wheel"
        isUI := kind == "Panel"
        isNetwork := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Network"

        editTK := isTriggerStr ? OnItemEditTriggerStr : OnItemEditTriggerKey
        editTK := isTiming ? OnItemEditTiming : editTK
        editTK := isMenu ? OnItemMenuMacroSettingClick : editTK
        editMacro := kind == "Replace" ? OnItemEditReplaceKey : OnItemEditMacro
        if (isUI)
            editTK := OnUIMacroSettingClick
        else if (isNetwork)
            editTK := (*) => OnItemNetworkCopyUrl(tableItem, i)   ; §23 网络宏：触发键列点击 → 直接复制单次 URL
        else if (kind == "Trigger" && triggerSymbol == "Voice")
            ; 与虚拟列表路径一致：离开 XAML 点击回调后再创建语音编辑窗口。
            editTK := ObjBindMethod(this, "_DeferVoiceTrigger")

        loopStr := tableItem.Items[i].LoopCount == "-1" ? GetLang("无限") : tableItem.Items[i].LoopCount
        this.ui.Update("Loop_" t "_" i, "Text", loopStr)

        this._Bind("SeqBtn_" t "_" i, "Click", ObjBindMethod(this, "SelectSideTreeItem", t, i))
        if (isGesture) {
            for source in ["Mouse", "Touch"]
                this._Bind("Gesture_" t "_" i "_" source, "Click", OnItemEditGesture.Bind(tableItem, i, source))
        } else {
            this._Bind("TKBtn_" t "_" i, "Click", editTK.Bind(tableItem, i))
        }
        if (kind == "Trigger" || kind == "Replace") {
            this._Bind("TKBtn_" t "_" i "_Keyboard", "Click", OnTriggerEntry.Bind(tableItem, i, false, "keyboard"))
            this._Bind("TKBtn_" t "_" i "_Joy", "Click", OnTriggerEntry.Bind(tableItem, i, false, "joy"))
        }
        ; §23 网络宏：右键同为直接复制单次 URL；其余表保持自定义触发串
        if (isMenu || isUI)
            this._Bind("TKBtn_" t "_" i, "MouseRightButtonUp", editTK.Bind(tableItem, i))
        else if (!isGesture)
            this._Bind("TKBtn_" t "_" i, "MouseRightButtonUp", isNetwork ? ((*) => OnItemNetworkCopyUrl(tableItem, i)) : OnItemCustomEditTriggerStr.Bind(tableItem, i))
        ; §23 网络宏：触发键左侧说明按钮 → 可复制 URL 的网络触发说明弹窗
        if (isNetwork)
            this._Bind("NetHelp_" t "_" i, "Click", OnItemNetworkHelp.Bind(tableItem, i))
        this._Bind("Setting_" t "_" i, "Click", OnItemEditMacroSetting.Bind(tableItem, i))
        this._Bind("Edit_" t "_" i, "Click", editMacro.Bind(tableItem, i))
        this._Bind("Forbid_" t "_" i, "Click", OnItemForbidToggle.Bind(tableItem, i))
        this._Bind("Copy_" t "_" i, "Click", OnItemCopyMacroBtnClick.Bind(tableItem, i))
        this._Bind("Del_" t "_" i, "Click", OnItemDelMacroBtnClick.Bind(tableItem, i))
    }

    ; 旧的实体行路径也复用虚拟列表宿主的安全调度，避免在 XAML 点击回调中重入开窗。
    _DeferVoiceTrigger(tableItem, index, *) {
        if (IsObject(this._vl)) {
            this._vl._DeferDialog("VoiceTrigger", OnItemVoiceTriggerSetting.Bind(tableItem, index))
            return
        }
        ; 仅作为初始化早期兜底；正常主窗口生命周期总会先建立 _vl。
        this._voiceDlgFn := OnItemVoiceTriggerSetting.Bind(tableItem, index)
        SetTimer(this._voiceDlgFn, -50)
    }

    ; 从引擎事件回调里弹 XAML 窗会起不来（回调还压在 WM_COPYDATA 里），统一延到独立伪线程。
    ; 只包需要弹窗的回调；纯改属性/展开折叠这类直接调即可。
    _DeferClick(fn) {
        return (*) => SetTimer(fn, -50)
    }

    _BindFoldRows(t) {
        tableItem := MySoftData.TableInfo[t]
        for f, fold in tableItem.Folds {
            ; 会弹 XAML 窗的按钮必须延迟：这些回调正运行在引擎发来的消息里，
            ; 在里面建窗会起不来（表现就是点了没反应）。
            this._Bind("FoldFrontBtn_" t "_" f, "Click", this._DeferClick(OnFoldFrontInfoEdit.Bind(tableItem, f)))
            this._Bind("FoldBtn_" t "_" f, "Click", OnFoldBtnClick.Bind(tableItem, f))
            this._Bind("FoldKind_" t "_" f, "SelectionChanged", this._DeferClick(OnFoldKindChange.Bind(tableItem, f)))
            foldKind := GetFoldKind(tableItem.Folds[f], tableItem)
            if (foldKind == "Panel")
                this._Bind("FoldPosBtn_" t "_" f, "Click", this._DeferClick(OnFoldPosSetting.Bind(tableItem, f)))
            if (FoldKindUsesModuleKey(foldKind)) {
                this._Bind("FoldTriggerEdit_" t "_" f, "Click", this._DeferClick(OnFoldTriggerEdit.Bind(tableItem, f)))
                this._Bind("FoldSource_" t "_" f, "SelectionChanged", this._DeferClick(OnFoldTriggerSourceChange.Bind(tableItem, f)))
            }
            this._Bind("FoldAddMacro_" t "_" f, "Click", OnItemAddMacroBtnClick.Bind(tableItem, f))
            this._Bind("FoldPasteMacro_" t "_" f, "Click", OnItemPasteMacroBtnClick.Bind(tableItem, f))
            this._Bind("FoldForbidBtn_" t "_" f, "Click", OnFoldForbidToggleClick.Bind(tableItem, f))
            this._Bind("FoldDel_" t "_" f, "Click", OnItemDelFoldBtnClick.Bind(tableItem, f))
        }
    }

    ; 本地登记回调 + 让引擎挂上真实 WPF 事件（动态注入控件必须在 AddXamlItem 之后调用）
    ; 重建前先清同名旧回调，避免重复触发（同 ConfigMergeGui.PopulateListView 做法）
    _Bind(name, evt, cb) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(evt))
            this.ui.events[name][evt] := []
        this.ui.OnEvent(name, evt, cb)
        this.ui.BindEventBatched(name, evt)
    }

    ; 表身份 = tableItem 对象；t 仅作控件命名显示顺序槽位（内部解析）
    UpdateItemColor(tableItem, i) {
        if (!IsObject(tableItem))
            tableItem := GetTableByID(String(tableItem))
        if (!tableItem)
            return
        t := tableItem.Index
        if (this._useVirtual.Has(t)) {
            this._vl.UpdateColor(t, i)
            return
        }
        if (!this._IsRendered(t, i))
            return
        item := tableItem.Items[i]
        state := item ? item.ColorState : 0
        colorHex := state == 1 ? "#2E7D32" : state == 2 ? "#F9A825" : state == 3 ? "#C62828" : "Transparent"
        this.ui.Update("Color_" t "_" i, "Background", colorHex)
    }

    ; 增量刷新单行显示值：结构操作（上/下移）后只刷被交换两行，不整列表重建（滚动位置自然保留）。
    ; 槽位不变、事件绑 (tableItem, index) 闭包不重建，故仅更新各控件值即可。
    RefreshItemRow(t, i) {
        if (this._useVirtual.Has(t)) {
            this._vl.RefreshRow(t, i)
            this._RefreshSideTreeIfItem(t, i)
            return
        }
        if (!this._IsRendered(t, i))
            return
        tableItem := MySoftData.TableInfo[t]
        item := tableItem.Items[i]
        if (!item)
            return
        kind := GetItemFoldData(tableItem, i).kind
        ; 触发通道由条目自身的 TriggerSource 决定，与表身份无关
        triggerSymbol := GetMacroTriggerSymbol(tableItem, item)
        isTiming := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Timing"
        isGesture := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Gesture"
        isMacroLib := !FoldKindUsesModuleKey(kind) && triggerSymbol == "SubMacro"
        isMenu := kind == "Wheel"
        isUI := kind == "Panel"
        isVoice := !FoldKindUsesModuleKey(kind) && triggerSymbol == "Voice"
        hasTriggerEntries := kind == "Trigger" || kind == "Replace"
        if (isVoice) {
            ; 语音宏：触发键列显示唤醒词（无按键）
            tkStr := item.VoiceKeywords
            tkStr := tkStr == "" ? GetLang("编辑") : tkStr
        } else if (isTiming || isGesture || isMacroLib) {
            tkStr := ""
        } else {
            tkStr := FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(item.TK))
            tkStr := tkStr == "" ? GetLang("编辑") : tkStr
        }
        loopStr := item.LoopCount == "-1" ? GetLang("无限") : item.LoopCount
        tkTypeIdx := item.TriggerType - 1
        if (isUI)
            tkTypeIdx := 3
        this.ui.Update("Remark_" t "_" i, "Text", item.Remark)
        if (hasTriggerEntries && tkStr == GetLang("编辑"))
            tkStr := ""
        if (isMenu || isUI) {
            imagePath := this._GetItemConfigImagePath(t, item, kind)
            configured := imagePath != ""
            this.ui.Update("ImageCfgGlyph_" t "_" i, "Visibility", configured ? "Collapsed" : "Visible")
            this.ui.Update("ImageCfgThumb_" t "_" i, "Source", RmtPaths.ImageSource(imagePath))
            this.ui.Update("ImageCfgThumb_" t "_" i, "Visibility", configured ? "Visible" : "Collapsed")
        } else if (isTiming) {
            configured := HasTimingConfig(item)
            this.ui.Update("TimingCfgEmpty_" t "_" i, "Visibility", configured ? "Collapsed" : "Visible")
            this.ui.Update("TimingCfgSet_" t "_" i, "Visibility", configured ? "Visible" : "Collapsed")
        } else if (isGesture) {
            display := GestureCardDisplay(item.TK)
            tooltip := GestureDisplay(item.TK)
            id := "Gesture_" t "_" i "_"
            for source in ["Mouse", "Touch"] {
                this.ui.Update(id source, "Visibility", display.%source "Vis"%)
                this.ui.Update(id source, "ToolTip", tooltip)
                this.ui.Update(id source "Icon", "Visibility", this._GestureIconVis(display, source))
            }
            this.ui.Update(id "TouchText", "Text", display.TouchText)
            this.ui.Update(id "MousePath", "Data", display.MousePath)
            this.ui.Update(id "MouseStart", "Data", display.MouseStart)
        } else if (tkStr == "") {
            this.ui.Update("TKBtn_" t "_" i, "Content", Chr(0xE92E))
            this.ui.Update("TKBtn_" t "_" i, "FontFamily", "Segoe Fluent Icons, Segoe MDL2 Assets")
        } else {
            this.ui.Update("TKBtn_" t "_" i, "Content", tkStr)
        }
        if (hasTriggerEntries) {
            this.ui.Update("TKBtn_" t "_" i "_Entries", "Visibility", tkStr == "" ? "Visible" : "Collapsed")
            this.ui.Update("TKBtn_" t "_" i "_Field", "Visibility", tkStr == "" ? "Collapsed" : "Visible")
            this.ui.Update("TKBtn_" t "_" i, "FontFamily", MainSoftData.FontType)
        }
        this.ui.Update("TKType_" t "_" i, "SelectedIndex", String(tkTypeIdx))
        this.ui.Update("Loop_" t "_" i, "Text", loopStr)
        this.SyncItemForbidBtnUI(t, i, item.Forbid)
        rowSel := this._sideTreeSel.Has(t) && this._sideTreeSel[t] == item.ID
        cardBg := rowSel ? "{DynamicResource TabSelBg}" : ((item.Forbid || GetItemFoldForbidState(tableItem, i)) ? "{DynamicResource ListRowForbidBg}" : "{DynamicResource ControlBg}")
        this.ui.Update("ItemCard_" t "_" i, "Background", cardBg)
        try this.ui.Update("ItemCardInner_" t "_" i, "Opacity", (item.Forbid || GetItemFoldForbidState(tableItem, i)) ? this._ForbidContentOpacity() : "1")
        this.ui.Update("RowSelDot_" t "_" i, "Visibility", rowSel ? "Visible" : "Collapsed")
        this.UpdateItemColor(t, i)
        this.ui.Update("Edit_" t "_" i, "AddXamlItem", this._BuildItemEditBtnInnerXaml(ItemMacroEditors.Text(item)))
        this._RefreshSideTreeIfItem(t, i)
    }

    _RefreshSideTreeIfItem(t, i) {
        if (this._suppressSideTreeRefresh)
            return
        if (!this._sideTreeSel.Has(t))
            return
        tableItem := MySoftData.TableInfo[t]
        if (i < 1 || i > tableItem.Items.Length)
            return
        item := tableItem.Items[i]
        if (item && item.ID == this._sideTreeSel[t])
            this.RefreshSideTree(t)
    }

    _XmlEsc(s) {
        s := EscapeXamlXml(s)
        s := StrReplace(s, "`r`n", "&#10;")
        s := StrReplace(s, "`n", "&#10;")
        s := StrReplace(s, "`r", "&#10;")
        return s
    }

    _BuildTriggerSourceCombo(virtual, t := 0, i := 0, isFold := false) {
        static customIcons := Map(
            1, ["KM", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Rectangle Canvas.Left="1" Canvas.Top="3.5" Width="13.5" Height="9.5" RadiusX="2" RadiusY="2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
                . '<Path Data="M 3.8,6.8 L 6.2,6.8 M 8.5,6.8 L 11,6.8 M 3.8,10 L 11,10" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
                . '<Rectangle Canvas.Left="12.5" Canvas.Top="7.5" Width="6.5" Height="10.5" RadiusX="3.25" RadiusY="3.25" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" Fill="{DynamicResource ControlBg}"/>'
                . '<Path Data="M 15.75,8.2 L 15.75,11.2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
                . '</Canvas></Viewbox>'],
            2, ["SRC_GP", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 5.5,5 L 14.5,5 C 16.8,5 18.2,6.5 18.5,9 L 19,13.5 C 19.2,15.5 17.6,16.5 16.1,15.8 L 13.8,14 L 6.2,14 L 3.9,15.8 C 2.4,16.5 0.8,15.5 1,13.5 L 1.5,9 C 1.8,6.5 3.2,5 5.5,5 Z" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" StrokeLineJoin="Round"/>'
                . '<Path Data="M 6,7.5 L 6,12 M 3.8,9.75 L 8.2,9.75" Stroke="{DynamicResource TextMain}" StrokeThickness="1.4" StrokeStartLineCap="Round"/>'
                . '<Ellipse Canvas.Left="11.8" Canvas.Top="7.8" Width="2.4" Height="2.4" Fill="{DynamicResource TextMain}"/>'
                . '<Ellipse Canvas.Left="14.2" Canvas.Top="10" Width="2.4" Height="2.4" Fill="{DynamicResource TextMain}"/>'
                . '</Canvas></Viewbox>'],
            3, ["SRC_STR", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 5.5,3 L 2.5,3 L 2.5,17 L 5.5,17 M 14.5,3 L 17.5,3 L 17.5,17 L 14.5,17 M 7.5,6 L 12.5,6 M 10,6 L 10,14 M 7.5,14 L 12.5,14" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '</Canvas></Viewbox>'],
            4, ["SRC_MG", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 2,6.5 Q 4,2.5 8.5,3" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round"/>'
                . '<Path Data="M 6,1 L 9,3 L 6,5.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '<Path Data="M 12.75,6 L 12.75,9.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round"/>'
                . '<Path Data="M 8.5,9 L 8.5,13.5 A 4.25,4.25 0 0 0 17,13.5 L 17,10.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                . '</Canvas></Viewbox>'],
            5, ["SRC_TP", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Rectangle Canvas.Left="1.5" Canvas.Top="3.5" Width="17" Height="13" RadiusX="2.5" RadiusY="2.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6"/>'
                . '<Path Data="M 1.5,12 L 18.5,12 M 10,12 L 10,16.5 M 6.5,8.5 L 9,6 M 8.5,10.5 L 13,6" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>'
                . '</Canvas></Viewbox>'],
            9, ["SRC_MAC", '<Viewbox Width="18" Height="18" Margin="1,0,3,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 3,4 L 3,16" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round"/>'
                . '<Path Data="M 7,4 L 17,10 L 7,16 Z" Stroke="{DynamicResource TextMain}" StrokeThickness="1.6" StrokeLineJoin="Round"/>'
                . '</Canvas></Viewbox>']
        )
        index := virtual ? (isFold ? "{Binding FoldSource}" : "{Binding Source}") : (isFold ? FoldTriggerSourceIndex(MySoftData.TableInfo[t].Folds[i]) : MacroTriggerSourceIndex(MySoftData.TableInfo[t], MySoftData.TableInfo[t].Items[i]))
        attr := virtual ? (isFold ? 'Tag="FoldSource"' : 'Tag="Source" Visibility="{Binding SourceVis}"') : 'Name="' (isFold ? "FoldSource_" : "Source_") t '_' i '"'
        xaml := '<ComboBox DockPanel.Dock="Left" ' attr ' SelectedIndex="' index '" Style="{StaticResource RmtItemSourceCombo}" Width="52" Margin="0,0,4,0" ToolTip="' GetLang("触发来源") '">'
        glyphs := ["E92E", "E7FC", "E8D2", "E962", "EFA5", "E720", "E823", "E774", "E768"]
        for n, label in MacroTriggerLabels() {
            if (isFold && n > FoldTriggerSources().Length)
                break
            text := this._XmlEsc(GetLang(label))
            if (customIcons.Has(n)) {
                ci := customIcons[n]
                xaml .= '<ComboBoxItem Content="' text '" Tag="' ci[1] '" AutomationProperties.Name="' text '"><ComboBoxItem.ContentTemplate><DataTemplate><StackPanel Orientation="Horizontal" VerticalAlignment="Center">'
                    . ci[2]
                    . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/></StackPanel></DataTemplate></ComboBoxItem.ContentTemplate></ComboBoxItem>'
                continue
            }
            xaml .= '<ComboBoxItem Content="' text '" Tag="&#x' glyphs[n] ';" AutomationProperties.Name="' text '"><ComboBoxItem.ContentTemplate><DataTemplate><StackPanel Orientation="Horizontal" VerticalAlignment="Center">'
                . '<TextBlock Text="&#x' glyphs[n] ';" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="17" Width="20" Margin="0,0,2,0" TextAlignment="Center" VerticalAlignment="Center"/>'
                . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/></StackPanel></DataTemplate></ComboBoxItem.ContentTemplate></ComboBoxItem>'
        }
        return xaml '</ComboBox>'
    }

    _BuildTriggerTypeComboItems() {
        static items := [
            ["按下", "TT_DN", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 10,3.5 L 10,16 M 5,11 L 10,16 L 15,11" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '</Canvas></Viewbox>'],
            ["松开", "TT_UP", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 10,16.5 L 10,4 M 5,9 L 10,4 L 15,9" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '</Canvas></Viewbox>'],
            ["松止", "TT_RS", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 6,13 L 6,3.5 M 2.5,7 L 6,3.5 L 9.5,7" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '<Rectangle Canvas.Left="11.5" Canvas.Top="11" Width="6" Height="6" RadiusX="1" RadiusY="1" Fill="{DynamicResource TextMain}"/>'
                . '</Canvas></Viewbox>'],
            ["开关", "TT_SW", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Rectangle Canvas.Left="1" Canvas.Top="4.5" Width="18" Height="11" RadiusX="5.5" RadiusY="5.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.7"/>'
                . '<Ellipse Canvas.Left="10.5" Canvas.Top="7" Width="6" Height="6" Fill="{DynamicResource TextMain}"/>'
                . '</Canvas></Viewbox>'],
            ["长按", "TT_LP", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Path Data="M 10,2 L 10,9.5 M 6.5,6 L 10,9.5 L 13.5,6" Stroke="{DynamicResource TextMain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>'
                . '<Rectangle Canvas.Left="2" Canvas.Top="12" Width="16" Height="5.5" RadiusX="2" RadiusY="2" Stroke="{DynamicResource TextMain}" StrokeThickness="1.7"/>'
                . '</Canvas></Viewbox>'],
            ["双击", "TT_DC", '<Viewbox Width="18" Height="18" Margin="1,0,4,0" VerticalAlignment="Center" HorizontalAlignment="Center"><Canvas Width="20" Height="20">'
                . '<Ellipse Canvas.Left="1" Canvas.Top="5.5" Width="8.5" Height="8.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
                . '<Ellipse Canvas.Left="4.1" Canvas.Top="8.6" Width="2.3" Height="2.3" Fill="{DynamicResource TextMain}"/>'
                . '<Ellipse Canvas.Left="10.5" Canvas.Top="5.5" Width="8.5" Height="8.5" Stroke="{DynamicResource TextMain}" StrokeThickness="1.5"/>'
                . '<Ellipse Canvas.Left="13.6" Canvas.Top="8.6" Width="2.3" Height="2.3" Fill="{DynamicResource TextMain}"/>'
                . '</Canvas></Viewbox>']
        ]
        xaml := ""
        for entry in items {
            text := this._XmlEsc(GetLang(entry[1]))
            icon := entry[3] != "" ? entry[3]
                : '<TextBlock Text="' entry[2] '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" Width="20" Margin="0,0,4,0" TextAlignment="Center" VerticalAlignment="Center"/>'
            xaml .= '<ComboBoxItem Content="' text '" Tag="' entry[2] '" AutomationProperties.Name="' text '"><ComboBoxItem.ContentTemplate><DataTemplate><StackPanel Orientation="Horizontal" VerticalAlignment="Center">'
                . icon
                . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/></StackPanel></DataTemplate></ComboBoxItem.ContentTemplate></ComboBoxItem>'
        }
        return xaml
    }

    _BuildFoldTriggerEditor(virtual, t := 0, f := 0) {
        fold := virtual ? "" : MySoftData.TableInfo[t].Folds[f]
        rawText := virtual ? "" : FoldTriggerDisplay(fold)
        text := virtual ? "{Binding FoldTriggerText}" : this._XmlEsc(rawText)
        glyphs := ["E92E", "E7FC", "E8D2", "E962", "EFA5", "E720"]
        glyph := virtual ? "{Binding FoldTriggerGlyph}" : "&#x" glyphs[FoldTriggerSourceIndex(fold) + 1] ";"
        glyphVis := virtual ? "Visible" : (rawText != "" ? "Collapsed" : "Visible")
        textVis := virtual ? "Visible" : (rawText != "" ? "Visible" : "Collapsed")
        attr := virtual ? 'Tag="FoldTriggerEdit"' : 'Name="FoldTriggerEdit_' t '_' f '"'
        glyphElem := virtual
            ? '<TextBlock Text="' glyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" Margin="2,0,4,0" VerticalAlignment="Center"><TextBlock.Style><Style TargetType="TextBlock"><Setter Property="Visibility" Value="Collapsed"/><Style.Triggers><DataTrigger Binding="{Binding FoldTriggerText}" Value=""><Setter Property="Visibility" Value="Visible"/></DataTrigger><DataTrigger Binding="{Binding FoldTriggerText}" Value="{x:Null}"><Setter Property="Visibility" Value="Visible"/></DataTrigger></Style.Triggers></Style></TextBlock.Style></TextBlock>'
            : '<TextBlock Text="' glyph '" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18" Margin="2,0,4,0" VerticalAlignment="Center" Visibility="' glyphVis '"/>'
        xaml := this._BuildTriggerSourceCombo(virtual, t, f, true)
            . '<Button ' attr ' Style="{StaticResource RmtItemFieldBtn}" Width="202" Margin="0,0,4,0" ToolTip="' GetLang("编辑") '"><Grid>'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
            . glyphElem
            . '<TextBlock Grid.Column="1" Text="' text '" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Visibility="' textVis '"/>'
            . '</Grid></Button>'
        visibility := virtual ? "{Binding FoldKeyVis}" : (FoldTriggerSourceIndex(fold) < 2 ? "Visible" : "Collapsed")
        typeAttr := virtual ? 'Tag="FoldTKType" SelectedIndex="{Binding FoldTKType}" IsEnabled="{Binding FoldTKTypeEnabled}"' : 'Name="FoldTKType_' t '_' f '" SelectedIndex="' (fold.TKType - 1) '" IsEnabled="' (GetFoldKind(fold, MySoftData.TableInfo[t]) == "Panel" ? "False" : "True") '"'
        xaml .= '<ComboBox ' typeAttr ' Visibility="' visibility '" Style="{StaticResource RmtItemSourceCombo}" Width="52" Margin="0" ToolTip="' GetLang("触发类型") '">'
            . this._BuildTriggerTypeComboItems()
        return xaml '</ComboBox>' this._BuildFoldPosBtnXaml(t, f, virtual)
    }
