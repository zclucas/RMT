
    _EditLayoutStyles() {
        bodyFs := XAMLHost.MacroBodyFontSize()
        fold := '<Style x:Key="RmtFoldToolBtn" TargetType="Button">'
            . '<Setter Property="Width" Value="31"/><Setter Property="Height" Value="31"/><Setter Property="MinHeight" Value="31"/>'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Grid>'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="4" SnapsToDevicePixels="True" UseLayoutRounding="True">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border><Rectangle x:Name="BottomLine" Height="1.5" VerticalAlignment="Bottom" Margin="3,0,3,0" Fill="Transparent" IsHitTestVisible="False"/>'
            . '</Grid><ControlTemplate.Triggers>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsEnabled" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsEnabled" Value="True"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . MacroDebugToolbar.ActiveTrigger()
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="MinimapActive"/><Condition Property="IsEnabled" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="BottomLine" Property="Fill" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="MinimapActive"/><Condition Property="IsEnabled" Value="True"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="BottomLine" Property="Fill" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.35"/><Setter Property="Cursor" Value="Arrow"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; 录制选中后使用操作色，悬停与按下保留深色底，避免白色图标落在浅底上。
        recordBtn := StrReplace(fold, 'x:Key="RmtFoldToolBtn"', 'x:Key="RmtEditRecordBtn"')
        recordBtn := StrReplace(recordBtn, MacroDebugToolbar.ActiveTrigger()
            , '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="RecordActive"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="BottomLine" Property="Fill" Value="{DynamicResource Accent}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="RecordActive"/><Condition Property="IsPressed" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter TargetName="BottomLine" Property="Fill" Value="{DynamicResource Accent}"/></MultiTrigger>')
        okBtn := '<Style x:Key="RmtEditOkBtn" TargetType="Button">'
            . '<Setter Property="Height" Value="31"/><Setter Property="MinHeight" Value="31"/><Setter Property="MinWidth" Value="72"/>'
            . '<Setter Property="Padding" Value="12,0"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="{DynamicResource Accent}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '<Setter Property="BorderThickness" Value="1.5"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource ActionText}"/>'
            . '<Setter Property="FontSize" Value="' bodyFs '"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True" UseLayoutRounding="True">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainActionPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        modeTab := '<Style x:Key="RmtEditModeTab" TargetType="Button"><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="MinHeight" Value="0"/>'
            . '<Setter Property="Padding" Value="12,0"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Grid ClipToBounds="False">'
            . '<Border x:Name="Bd" Background="Transparent" BorderThickness="{TemplateBinding BorderThickness}" Padding="{TemplateBinding Padding}" Cursor="Hand" BorderBrush="{TemplateBinding BorderBrush}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="{DynamicResource TextMain}" TextElement.FontSize="' bodyFs '" TextElement.FontWeight="SemiBold"/>'
            . '</Border>'
            . '<Ellipse x:Name="SelDot" Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,3,3,0" Visibility="Collapsed" IsHitTestVisible="False"/>'
            . '</Grid>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/></Trigger>'
            . '<Trigger Property="Tag" Value="first"><Setter TargetName="Bd" Property="CornerRadius" Value="2,0,0,2"/></Trigger>'
            . '<Trigger Property="Tag" Value="last"><Setter TargetName="Bd" Property="CornerRadius" Value="0,2,2,0"/></Trigger>'
            . '<Trigger Property="Tag" Value="sel-first"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="CornerRadius" Value="2,0,0,2"/><Setter TargetName="SelDot" Property="Visibility" Value="Visible"/></Trigger>'
            . '<Trigger Property="Tag" Value="sel-last"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="CornerRadius" Value="0,2,2,0"/><Setter TargetName="SelDot" Property="Visibility" Value="Visible"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="sel-first"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainSelectedHoverBg}"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="Tag" Value="sel-last"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainSelectedHoverBg}"/></MultiTrigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        graphFloat := '<Style x:Key="RmtEditGraphFloat" TargetType="Button">'
            . '<Setter Property="Height" Value="31"/><Setter Property="MinHeight" Value="31"/><Setter Property="MinWidth" Value="72"/>'
            . '<Setter Property="Padding" Value="12,0"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Opacity" Value="0.94"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1.5"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3" Padding="{TemplateBinding Padding}" SnapsToDevicePixels="True" UseLayoutRounding="True">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="{DynamicResource TextMain}" TextElement.FontSize="' bodyFs '"/>'
            . '</Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/><Setter Property="Opacity" Value="1"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        sbThumb := '<ControlTemplate x:Key="RmtSbThumb" TargetType="Thumb">'
            . '<Border x:Name="bd" Background="{DynamicResource ControlBorder}" CornerRadius="3" Opacity="0.9" Margin="1"/>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource Accent}"/><Setter TargetName="bd" Property="Opacity" Value="1"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate>'
        sbV := '<Style x:Key="RmtSbVertical" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Width" Value="6"/><Setter Property="MinWidth" Value="0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="true">'
            . '<Track.Thumb><Thumb Template="{StaticResource RmtSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
        sbH := '<Style x:Key="RmtSbHorizontal" TargetType="ScrollBar">'
            . '<Setter Property="OverridesDefaultStyle" Value="True"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Height" Value="6"/><Setter Property="MinHeight" Value="0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">'
            . '<Grid Background="Transparent"><Track x:Name="PART_Track" IsDirectionReversed="false">'
            . '<Track.Thumb><Thumb Template="{StaticResource RmtSbThumb}"/></Track.Thumb>'
            . '</Track></Grid></ControlTemplate></Setter.Value></Setter></Style>'
        svStyle := '<Style x:Key="RmtThemedScrollViewer" TargetType="ScrollViewer">'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollViewer"><Grid>'
            . '<Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>'
            . '<ScrollContentPresenter x:Name="PART_ScrollContentPresenter" Grid.Column="0" Grid.Row="0" Margin="{TemplateBinding Padding}" Content="{TemplateBinding Content}" ContentTemplate="{TemplateBinding ContentTemplate}" CanContentScroll="{TemplateBinding CanContentScroll}"/>'
            . '<ScrollBar x:Name="PART_VerticalScrollBar" Width="6" MinWidth="0" Grid.Column="1" Grid.Row="0" Value="{TemplateBinding VerticalOffset}" Maximum="{TemplateBinding ScrollableHeight}" ViewportSize="{TemplateBinding ViewportHeight}" Visibility="{TemplateBinding ComputedVerticalScrollBarVisibility}" Style="{StaticResource RmtSbVertical}"/>'
            . '<ScrollBar x:Name="PART_HorizontalScrollBar" Height="6" MinHeight="0" Orientation="Horizontal" Grid.Column="0" Grid.Row="1" Value="{TemplateBinding HorizontalOffset}" Maximum="{TemplateBinding ScrollableWidth}" ViewportSize="{TemplateBinding ViewportWidth}" Visibility="{TemplateBinding ComputedHorizontalScrollBarVisibility}" Style="{StaticResource RmtSbHorizontal}"/>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
        svImplicit := StrReplace(svStyle, 'x:Key="RmtThemedScrollViewer" ', '')
        col := this._CmdListCol()
        cmdRow := '<Style x:Key="RmtCmdRowBtn" TargetType="Button"><Setter Property="BorderBrush" Value="Transparent"/>'
            . '<Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Height" Value="28"/><Setter Property="MinHeight" Value="28"/><Setter Property="Margin" Value="0,1"/>'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="' this._CmdRowPadLeft() ',0,6,0"/>'
            . '<Setter Property="HorizontalAlignment" Value="Stretch"/><Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Left"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" CornerRadius="4" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<StackPanel Orientation="Horizontal" VerticalAlignment="Center">'
            . '<Image x:Name="RmtCmdIcon" Width="' col.rowIcon '" Height="' col.rowIcon '" Margin="0,0,' col.gap ',0" RenderOptions.BitmapScalingMode="HighQuality" SnapsToDevicePixels="True"/>'
            . '<TextBlock Text="{TemplateBinding Content}" FontSize="' XAMLHost.MacroBodyFontSize() '" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{DynamicResource TextMain}"/>'
            . '</StackPanel>'
            . '</Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        catHead := '<Style x:Key="RmtCatHeadBtn" TargetType="Button"><Setter Property="BorderBrush" Value="Transparent"/>'
            . '<Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Stretch"/>'
            . '<Setter Property="Padding" Value="6,0,4,0"/>'
            . '<Setter Property="ClipToBounds" Value="False"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Grid Background="Transparent" ClipToBounds="False">'
            . '<Border Background="{TemplateBinding Background}" CornerRadius="3" Opacity="0.13" IsHitTestVisible="False"/>'
            . '<Border x:Name="Hover" BorderThickness="0" CornerRadius="3" IsHitTestVisible="False" BorderBrush="{TemplateBinding BorderBrush}"/>'
            . '<ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Stretch" VerticalAlignment="Center" ClipToBounds="False"/>'
            . '</Grid><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Hover" Property="BorderBrush" Value="{DynamicResource OutlineStroke}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        arrow := '<ControlTemplate x:Key="RmtCardArrow" TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger></ControlTemplate.Triggers>'
            . '</ControlTemplate>'
        badge := '<Style x:Key="RmtSplitBadge" TargetType="Button">'
            . '<Setter Property="Width" Value="16"/><Setter Property="Height" Value="16"/>'
            . '<Setter Property="Margin" Value="0,2,3,0"/><Setter Property="Padding" Value="0"/>'
            . '<Setter Property="HorizontalAlignment" Value="Right"/><Setter Property="VerticalAlignment" Value="Top"/>'
            . '<Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="Transparent" CornerRadius="2"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger></ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        scopeMenu := '<ControlTemplate x:Key="RmtTimelineMenu" TargetType="ContextMenu">'
            . '<Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="4" Padding="4">'
            . '<ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="360"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer></Border></ControlTemplate>'
            . '<ControlTemplate x:Key="RmtTimelineMenuItem" TargetType="MenuItem">'
            . '<Border x:Name="Item" CornerRadius="3" Background="Transparent" Padding="6,5">'
            . '<DockPanel><TextBlock x:Name="Check" Width="18" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="12" VerticalAlignment="Center"/>'
            . '<ContentPresenter ContentSource="Header" VerticalAlignment="Center" Margin="0,0,6,0"/></DockPanel></Border>'
            . '<ControlTemplate.Triggers><Trigger Property="IsChecked" Value="True"><Setter TargetName="Check" Property="Text" Value="&#xE73E;"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsHighlighted" Value="True"/><Condition Property="IsEnabled" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Item" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="White"/></MultiTrigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{DynamicResource TextSub}"/><Setter TargetName="Item" Property="Opacity" Value="0.55"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate>'
            . '<Style x:Key="RmtTimelineMenuItemStyle" TargetType="MenuItem">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Padding" Value="10,6"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">'
            . '<Border x:Name="Item" CornerRadius="3" Background="Transparent" Padding="{TemplateBinding Padding}">'
            . '<Grid><Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock x:Name="Check" Width="14" Margin="0,0,6,0" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" VerticalAlignment="Center" Visibility="Collapsed"/>'
            . '<ContentPresenter Grid.Column="1" ContentSource="Header" RecognizesAccessKey="True" VerticalAlignment="Center" TextElement.FontSize="{TemplateBinding FontSize}" TextElement.FontFamily="{TemplateBinding FontFamily}"/>'
            . '<Path Grid.Column="2" x:Name="ArrowPath" Data="M0,0 L4,4 L0,8 Z" Fill="{DynamicResource TextMain}" Margin="12,0,2,0" VerticalAlignment="Center" Visibility="Collapsed"/>'
            . '<Popup x:Name="PART_Popup" AllowsTransparency="True" Placement="Right" HorizontalOffset="-3" PlacementTarget="{Binding RelativeSource={RelativeSource TemplatedParent}}" IsOpen="{Binding IsSubmenuOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}" Focusable="False">'
            . '<Border FlowDirection="LeftToRight" Background="{DynamicResource DropdownBg}" BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" CornerRadius="4" Padding="4" MinWidth="132">'
            . '<ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" MaxHeight="360"><ItemsPresenter KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer></Border></Popup>'
            . '</Grid></Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsChecked" Value="True"><Setter TargetName="Check" Property="Visibility" Value="Visible"/><Setter TargetName="Check" Property="Text" Value="&#xE73E;"/></Trigger>'
            . '<Trigger Property="HasItems" Value="True"><Setter TargetName="ArrowPath" Property="Visibility" Value="Visible"/></Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="IsEnabled" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Item" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="White"/><Setter TargetName="ArrowPath" Property="Fill" Value="White"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsHighlighted" Value="True"/><Condition Property="IsEnabled" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter TargetName="Item" Property="Background" Value="{DynamicResource Accent}"/><Setter Property="Foreground" Value="White"/><Setter TargetName="ArrowPath" Property="Fill" Value="White"/></MultiTrigger>'
            . '<MultiTrigger><MultiTrigger.Conditions><Condition Property="IsMouseOver" Value="True"/><Condition Property="HasItems" Value="True"/><Condition Property="IsEnabled" Value="True"/></MultiTrigger.Conditions>'
            . '<Setter Property="IsSubmenuOpen" Value="True"/></MultiTrigger>'
            . '<Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="{DynamicResource TextSub}"/><Setter TargetName="Item" Property="Opacity" Value="0.55"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
            . '<Style x:Key="RmtTimelineMenuSepStyle" TargetType="Separator">'
            . '<Setter Property="Margin" Value="6,3"/><Setter Property="Height" Value="1"/><Setter Property="HorizontalAlignment" Value="Stretch"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator">'
            . '<Border Height="1" Background="{DynamicResource ControlBorder}" SnapsToDevicePixels="True"/>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'
        return scopeMenu fold recordBtn okBtn modeTab graphFloat sbThumb sbV sbH svStyle svImplicit cmdRow catHead arrow badge
    }

    _AddEditFoldBtn(bar, name, glyph, tip, isToggle := false, danger := false) {
        host := bar.Add("Grid").Margin("0,0,7,0").ClipToBounds("False")
        btn := host.Add("Button").Name(name).Style(name == "BtnRecord" ? "{StaticResource RmtEditRecordBtn}" : "{StaticResource RmtFoldToolBtn}")
            .Width(name == "BtnRecord" ? 96 : 31).Height(31).MinHeight(31)
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(14)
            .ToolTip(tip)
            .Background("Transparent")
            .BorderBrush("{DynamicResource ControlBorder}")
            .BorderThickness("1")
            ; 清空/删除这类按钮用错误色前景，与其它编辑工具区分。
            .Foreground(danger ? "{DynamicResource ErrorColor}" : "{DynamicResource TextMain}")
        if (name == "BtnRecord") {
            content := btn.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
            content.Add("TextBlock").Text(glyph).VerticalAlignment("Center")
            content.Add("TextBlock").Name("BtnRecordText").Text(GetLang("录制"))
                .FontFamily(MainSoftData.FontType).FontSize(14).Margin("6,0,0,0").VerticalAlignment("Center")
        } else if (name == "BtnTimeline") {
            btn.Add("Path").Data("M0,0 H16 V2 H0 Z M1,5 H8 V8 H1 Z M6,10 H15 V13 H6 Z M10,3 H11 V15 H10 Z")
                .Width(16).Height(15).Stretch("Uniform").Fill("{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}")
        } else if (glyph != "")
            btn.Content(glyph)
        if (isToggle) {
            dotHost := host.Add("Grid").Name(name "Dot").Visibility("Collapsed").IsHitTestVisible("False")
            dotHost.Add("Ellipse").Width(7).Height(7)
                .Fill(name == "BtnRecord" ? "{DynamicResource ActionText}" : "{DynamicResource Accent}")
                .HorizontalAlignment("Right").VerticalAlignment("Top")
                .Margin("0,1,1,0").IsHitTestVisible("False")
        }
        return btn
    }

    _AddEditVSplit(bar) {
        bar.Add("Rectangle").Width(1).Height(20).Fill("{DynamicResource ControlBorder}")
            .VerticalAlignment("Center").Margin("8,0,12,0").IsHitTestVisible("False")
            .SnapsToDevicePixels("True")
    }

    _AddEditModeSeg(bar) {
        seg := bar.Add("Border").Height(32).MinHeight(32).Margin("0,0,8,0").VerticalAlignment("Center")
            .Background("Transparent")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1").CornerRadius("3")
            .SnapsToDevicePixels("True")
        inner := seg.Add("Grid")
        inner.Cols("Auto", "Auto", "Auto")
        this._AddEditModeBtn(inner, "BtnModeTree", GetLang("逻辑树"), 88, "sel-first").Grid_Column(0)
        inner.Add("Rectangle").Grid_Column(1).Width(1).Fill("{DynamicResource ControlBorder}")
            .VerticalAlignment("Stretch").Margin("0,5,0,5").IsHitTestVisible("False")
        this._AddEditModeBtn(inner, "BtnModeText", GetLang("文本"), 68, "last").Grid_Column(2)
        return seg
    }

    _AddEditModeBtn(parent, name, text, w, tag) {
        return parent.Add("Button").Name(name).Style("{StaticResource RmtEditModeTab}")
            .Content(text).Width(w).MinWidth(w).MaxWidth(w).Height(30).MinHeight(30).MaxHeight(30).Tag(tag)
            .BorderThickness("0").Foreground("{DynamicResource TextMain}")
    }

    _SyncModeSeg(mode) {
        if (!IsObject(this.ui))
            return
        try this.ui.Update("BtnModeTree", "Tag", Integer(mode) == 1 ? "sel-first" : "first")
        try this.ui.Update("BtnModeText", "Tag", Integer(mode) == 2 ? "sel-last" : "last")
    }

    _SyncFoldToggle(btn, on) {
        if (!IsObject(this.ui) || btn == "")
            return
        if (btn == "BtnTopMost") {
            try this.ui.Update(btn, "Background", on ? "{DynamicResource MainButtonHoverBg}" : "Transparent")
            try this.ui.Update(btn, "ToolTip", GetLang(on ? "取消置顶" : "窗口置顶"))
            return
        }
        if (btn == "BtnRecord") {
            try this.ui.Update(btn, "Tag", on ? "RecordActive" : "")
            try this.ui.Update("BtnRecordText", "Text", GetLang(on ? "录制中" : "录制"))
        }
        if (btn == "BtnMinimap" || btn == "BtnTimeline")
            try this.ui.Update(btn, "Tag", on ? "MinimapActive" : "")
        if (on) {
            try this.ui.Update(btn, "Background", "{DynamicResource ActionBg}")
            try this.ui.Update(btn, "BorderBrush", "{DynamicResource ActionStroke}")
            try this.ui.Update(btn, "Foreground", "{DynamicResource ActionText}")
            try this.ui.Update(btn "Dot", "Visibility", "Visible")
        } else {
            try this.ui.Update(btn, "Background", "Transparent")
            try this.ui.Update(btn, "BorderBrush", "{DynamicResource ControlBorder}")
            try this.ui.Update(btn, "Foreground", "{DynamicResource TextMain}")
            try this.ui.Update(btn "Dot", "Visibility", "Collapsed")
        }
    }

    _SyncToolToggleDots() {
        if (!IsObject(this.ui) || this._sideMode)
            return
        rec := false
        try rec := this.RecordMacroCon.Value
        this._SyncFoldToggle("BtnRecord", rec)
        this._SyncFoldToggle("BtnTopMost", this._topOn)
    }

    _OnModeTreeClick(*) {
        this._SetEditMode(1)
    }

    _OnModeTextClick(*) {
        this._SetEditMode(2)
    }

    _SetEditMode(mode) {
        if (IsObject(this.EditModeCon) && this.EditModeCon.Value == mode) {
            this._SyncModeSeg(mode)
            return
        }
        this._suppressModeChange := true
        try this.EditModeCon.Value := mode
        this._suppressModeChange := false
        this.OnChangeEditMode(Map("EditModeCombo", String(mode)), "", "")
    }

    _OnClickRecordBtn(*) {
        if (IsObject(this.RecordMacroCon))
            this.RecordMacroCon.Value := !this.RecordMacroCon.Value
        this._SyncFoldToggle("BtnRecord", IsObject(this.RecordMacroCon) && this.RecordMacroCon.Value)
        this.OnClickRecordTog()
    }

    _OnSetTreeExpanded(expanded, *) {
        if (expanded)
            this.ExpandAll()
        else
            this.CollapseAll()
        this._allExpanded := expanded
    }

    _BuildAndShow(CommandStr, ShowSaveBtn) {
        global MySoftData
        this._closed := false
        this._cmdMenuRows := ""
        this._loadedCmdMenus := Map()
        this.Gui := MacroEditGuiFacade(this)
        title := this.ParentTile GetLang("宏指令编辑器")
        this._title := title
        titleHeight := XAMLHost.MacroTitleBarHeight()

        designWidth := 1400, designHeight := 867
        ; 根内容铺满窗口。打开尺寸仍是 1400×867，拉伸和最大化只改变能放下的内容。
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.MacroBodyFontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddMacroTitleBar(main, title, , , , , , true)

        ; === 主体：左指令列表贯穿全高，右为工具栏 + 树 ===
        body := main.Add("Grid").Grid_Row(1)

        ; 隐藏菜单宿主（调试/工具/树右键/指令收藏）
        menuHost := body.Add("Grid").Name("EditMenuHost").Width("0").Height("0").Visibility("Collapsed")
        combo := menuHost.Add("ComboBox").Name("EditModeCombo").SelectedIndex("0").Visibility("Collapsed")
        combo.Add("ComboBoxItem").Content(GetLang("逻辑树")).Tag("1")
        combo.Add("ComboBoxItem").Content(GetLang("文本")).Tag("2")
        menuHost.Add("CheckBox").Name("RecordTog").Visibility("Collapsed")
        menuHost.Add("Button").Name("SaveBtn").Visibility("Collapsed")
        dbgHost := menuHost.Add("Border").Name("MenuDebugHost")
        dbgCM := dbgHost.Add("Border.ContextMenu").Add("ContextMenu").Name("MenuDebugCM").MinWidth("160").Placement("MousePoint").Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Foreground("{DynamicResource TextMain}").InjectResources(this._ContextMenuScrollStyle()).InjectResources(this._MenuItemSubmenuStyle())
        dbgCM.Add("MenuItem").Name("MenuContinue").Header(this._ContinueLabel())
        dbgCM.Add("MenuItem").Name("MenuStepOver").Header(this._StepOverLabel())
        dbgCM.Add("MenuItem").Name("MenuStepInto").Header(this._StepIntoLabel())
        dbgCM.Add("MenuItem").Name("MenuStepOut").Header(this._StepOutLabel())
        dbgCM.Add("MenuItem").Name("MenuRunToCursor").Header(this._RunToCursorLabel())
        dbgCM.Add("Separator")
        dbgCM.Add("MenuItem").Name("MenuToggleSkip").Header(this._ToggleSkipLabel())
        dbgCM.Add("MenuItem").Name("MenuDebugRun").Header(this._DebugRunLabel())
        dbgCM.Add("Separator")
        dbgCM.Add("MenuItem").Name("MenuKill").Header(GetLang("终止"))
        toolHost := menuHost.Add("Border").Name("MenuToolHost")
        toolCM := toolHost.Add("Border.ContextMenu").Add("ContextMenu").Name("MenuToolCM").MinWidth("160").Placement("MousePoint").Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1").Foreground("{DynamicResource TextMain}").InjectResources(this._ContextMenuScrollStyle()).InjectResources(this._MenuItemSubmenuStyle())
        toolCM.Add("MenuItem").Name("MenuVarListen").Header(GetLang("变量监视")).IsCheckable("True")
        toolCM.Add("MenuItem").Name("MenuCmdTip").Header(GetLang("宏监视器")).IsCheckable("True")
        toolCM.Add("MenuItem").Name("MenuTopMost").Header(GetLang("窗口置顶")).IsCheckable("True")
        favCtxHost := menuHost.Add("Border").Name("CmdFavHost")
        favCM := favCtxHost.Add("Border.ContextMenu").Add("ContextMenu").Name("CmdFavCM").Placement("MousePoint")
            .InjectResources(this._ContextMenuScrollStyle("2")).InjectResources(this._MenuItemSubmenuStyle(true))
        this._ApplyCtxMenuTheme(favCM)
        favItem := favCM.Add("MenuItem").Name("MenuFavToggle").Header(GetLang("收藏"))
        favItem.Add("MenuItem.Icon").Add("TextBlock").Name("MenuFavIcon").Text(Chr(0xE734))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").VerticalAlignment("Center")

        ; 树右键菜单（普通指令 / 分支容器 / 空白区 / 区块），挂在 0 尺寸隐藏 Border 上，Placement=MousePoint
        this._BuildCtxMenu(menuHost, "TreeCtxHost", "TreeCtxMenu", [
            {name: "MenuInsertFavCmd", lang: "下插收藏指令"},
            {name: "MenuInsertNextCmd", lang: "下插指令"},
            "-",
            {name: "MenuDebugGroupCmd", lang: "调试", items: [
                {name: "MenuSkipCmd", lang: "跳过指令"},
                {name: "MenuDebugCmd", lang: "调试起点"},
                ; F3：仅在宿主已接线断点持久化时才显示（子集子编辑器默认隐藏，避免误设后静默丢失）
                {name: "MenuBpCmd", lang: "断点", vis: this._bpAllowed ? "Visible" : "Collapsed"}
            ]},
            {name: "MenuEditCmd", lang: "编辑"},
            {name: "MenuSharedCopyCmd", lang: "共享复制", vis: "Collapsed"},
            {name: "MenuCopyCmd", lang: "复制", gesture: "Ctrl+C"},
            {name: "MenuPasteCmd", lang: "粘贴", gesture: "Ctrl+V"},
            {name: "MenuDeleteCmd", lang: "删除", gesture: "Delete"},
            {sep: "MenuBlockSeparator"},
            {name: "MenuPackBlockCommentCmd", lang: "打包为区块"}
        ])

        this._BuildCtxMenu(menuHost, "BranchCtxHost", "BranchCtxMenu", [
            {name: "MenuBranchInsertFavCmd", lang: "插入收藏指令"},
            {name: "MenuBranchAddCmd", lang: "插入指令"},
            "-",
            {name: "MenuBranchDelete", lang: "删除", gesture: "Delete"}
        ])

        this._BuildCtxMenu(menuHost, "TreeBlankCtxHost", "TreeBlankCtxMenu", [
            {name: "MenuBlankInsertFavCmd", lang: "插入收藏指令"},
            {name: "MenuBlankInsertCmd", lang: "插入指令"},
            {name: "MenuBlankPasteCmd", lang: "粘贴", gesture: "Ctrl+V"}
        ])

        this._BuildCtxMenu(menuHost, "BlockCtxHost", "BlockCtxMenu", [
            {name: "MenuBlockInsertFavCmd", lang: "插入收藏指令"},
            {name: "MenuBlockInsertCmd", lang: "插入指令"},
            {name: "MenuBlockInsertNextFavCmd", lang: "下插收藏指令"},
            {name: "MenuBlockInsertNextCmd", lang: "下插指令"},
            "-",
            {name: "MenuBlockDebugGroupCmd", lang: "调试", items: [
                {name: "MenuBlockSkipCmd", lang: "跳过指令"},
                {name: "MenuBlockDebugCmd", lang: "调试起点"},
                {name: "MenuBlockBpCmd", lang: "断点", vis: this._bpAllowed ? "Visible" : "Collapsed"}
            ]},
            {name: "MenuBlockEditCmd", lang: "编辑"},
            {name: "MenuBlockSharedCopyCmd", lang: "共享复制", vis: "Collapsed"},
            {name: "MenuBlockCopyCmd", lang: "复制", gesture: "Ctrl+C"},
            {name: "MenuBlockPasteCmd", lang: "粘贴", gesture: "Ctrl+V"},
            {name: "MenuBlockDeleteCmd", lang: "删除", gesture: "Delete"},
            "-",
            {name: "MenuBlockUnpackCmd", lang: "移除区块"}
        ])

        ; 引擎支持分阶段显示时才启用占位层。旧引擎仍直接显示正文。
        shell := body.Add("Grid").Name("RmtOpeningShell").Visibility("Collapsed").Background("{DynamicResource BgColor}")
        shell.Cols("228", "*")
        shell.Rows("56", "*")
        rail := shell.Add("Border").Grid_RowSpan(2).BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("0,0,1.5,0")
        rows := rail.Add("StackPanel").Margin("14,16,14,0")
        for w in [194, 118, 150, 94, 126, 108, 138]
            rows.Add("Border").HorizontalAlignment("Left").Width(w).Height(14).Margin("0,0,0,18").CornerRadius(5).Background("{DynamicResource TextMain}").Opacity("0.08")
        bar := shell.Add("Border").Grid_Column(1).BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("0,0,0,1.5")
        bar.Add("Border").HorizontalAlignment("Left").Margin("16,0,0,0").Width(240).Height(24).CornerRadius(6).Background("{DynamicResource TextMain}").Opacity("0.08")

        content := body.Add("Grid").Name("RmtDeferredContent")
        content.Cols("228", "*")
        content.Rows("56", "*")

        ; 左侧指令面板（无左边框，右边框作分割线）
        left := content.Add("Border").Name("MacroCommandPanel").Grid_Column(0).Grid_RowSpan(2)
            .BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("0,0,1.5,0")
            .Padding("4,4,0,0").Background("Transparent")
        this._BuildCmdPanel(left)

        ; 顶部工具条（仅覆盖树区域）
        toolWrap := content.Add("Border").Grid_Column(1).Grid_Row(0)
            .BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("0,0,0,1.5")
        toolRow := toolWrap.Add("Grid")
        toolRow.Cols("*", "Auto")
        recTip := GetLang("指令录制")
        try recTip := recTip "  " FormatHotkeyDisplay(MainSoftData.ToolRecordMacroHotKey)

        leftTools := toolRow.Add("StackPanel").Grid_Column(0).Orientation("Horizontal").VerticalAlignment("Center").Margin("8,0,0,0")
        this._AddEditModeSeg(leftTools)
        this._AddEditVSplit(leftTools)

        this._AddEditFoldBtn(leftTools, "BtnRecord", Chr(0xE7C8), recTip, true)
        this._AddEditVSplit(leftTools)
        this._AddEditFoldBtn(leftTools, "BtnDebugToolbar", Chr(0xEBE8), GetLang("调试"), true)
        this._AddEditVSplit(leftTools)
        this._AddEditFoldBtn(leftTools, "BtnExpand", Chr(0xE740), GetLang("全部展开"))
        this._AddEditFoldBtn(leftTools, "BtnCollapse", Chr(0xE73F), GetLang("全部收起"))
        this._AddEditVSplit(leftTools)
        this._AddEditFoldBtn(leftTools, "BtnMinimap", Chr(0xE8A9), GetLang("代码预览"), true)
        this._AddEditFoldBtn(leftTools, "BtnTimeline", "", GetLang("时间轴（功能尚不完善）"), true)
        this._AddEditFoldBtn(leftTools, "BtnUndo", Chr(0xE72B), GetLang("后退（撤销）")).IsEnabled("False")
        this._AddEditFoldBtn(leftTools, "BtnRedo", Chr(0xE72A), GetLang("前向（重做）")).IsEnabled("False")
        this._AddEditFoldBtn(leftTools, "BtnClear", Chr(0xE74D), GetLang("清空"), false, true)

        rightTools := toolRow.Add("StackPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center").Margin("0,0,8,0")
        rightTools.Add("Button").Name("BtnOk").Content(GetLang("确定")).ToolTip(GetLang("确定") " (Ctrl+S)").Style("{StaticResource RmtEditOkBtn}")
            .Height(31).MinHeight(31).Padding("12,0")

        view := content.Add("Grid").Grid_Column(1).Grid_Row(1)
        view.Cols("*", "Auto")
        view.Rows("*", "Auto")
        this._tlAuto := Map(), this._tlPicks := "", this._tlSeek := -1
        this._tlVisible := CfgRead(SettingFile, SettingSection, "MacroTimelineVisible", "0") == "1"
        view.Add("Border").Name("MacroTimeline").Grid_Row(1).Grid_ColumnSpan(2)
            .Background("{DynamicResource BgColor}").ClipToBounds("True")
            .Visibility(this._tlVisible ? "Visible" : "Collapsed")
        ; 分栏高度不一，按像素滚动。普通行由虚拟化面板按需生成列表容器。
        lbStyle := '<Style TargetType="ListBoxItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="BorderThickness" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border x:Name="Bd" Background="Transparent" SnapsToDevicePixels="True"><ContentPresenter/></Border></ControlTemplate></Setter.Value></Setter></Style>'
        view.Add("ListBox").Name("MacroTree").Background("{DynamicResource BgColor}").Foreground("{DynamicResource TextMain}")
            .FontSize(XAMLHost.MacroBodyFontSize())
            .BorderThickness("0").Padding("0")
            .SetProp("VirtualizingPanel.CacheLength", "0")
            .VirtualizingPanel_IsVirtualizing("True").VirtualizingPanel_ScrollUnit("Pixel").ScrollViewer_CanContentScroll("True")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto").ScrollViewer_VerticalScrollBarVisibility("Auto")
            .InjectResources(lbStyle)
        view.Add("Border").Name("JumpArrowCanvas").IsHitTestVisible("False").ClipToBounds("True")
            .SetProp("Panel.ZIndex", "9")
        ; 拖拽插入指示线（覆盖在树上，拖拽时定位，不重建树）
        view.Add("Border").Name("DragInsertLine").Height(2).HorizontalAlignment("Stretch").VerticalAlignment("Top")
            .Background("{DynamicResource Accent}").BorderThickness(0)
            .SetProp("Panel.ZIndex", "10").Visibility("Collapsed").IsHitTestVisible("False")
        ; 拖拽幽灵（跟鼠标，显示图标+指令文本，风格对齐宏配置 VL 拖拽）
        ghostPop := view.Add("Popup").Name("DragGhost").Placement("Absolute").AllowsTransparency("True")
            .IsHitTestVisible("False").IsOpen("False")
        ghostBd := ghostPop.Add("Border").CornerRadius("3").BorderThickness("1").Padding("8,5")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource Accent}").Opacity("0.94")
        ghostRow := ghostBd.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        ghostRow.Add("Image").Name("DragGhostImg").Width(16).Height(16).Margin("0,0,6,0").VerticalAlignment("Center")
        ghostRow.Add("TextBlock").Name("DragGhostTxt").MaxWidth("280").TextTrimming("CharacterEllipsis")
            .Foreground("{DynamicResource TextMain}").FontSize(XAMLHost.MacroBodyFontSize()).VerticalAlignment("Center")
        ; 固定纵向滚动条让 WPF 分批排版，避免超长文本在 Auto 模式下同步测量全部行。
        view.Add("TextBox").Name("MacroText").AcceptsReturn("True").FontSize(XAMLHost.MacroBodyFontSize()).Visibility("Collapsed")
            .VerticalContentAlignment("Top")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("0")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto").ScrollViewer_VerticalScrollBarVisibility("Visible").TextWrapping("NoWrap")
        view.Add("Button").Name("BtnGraphNode").Content(GetLang("图形节点"))
            .Style("{StaticResource RmtEditGraphFloat}")
            .Height(31).MinHeight(31)
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,8,8,0")
            .SetProp("Panel.ZIndex", "20")
        this._BuildCodeMinimap(view)

        ; === 创建 XAMLHost ===
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        ; 取完窗口正文立即断开 XAML 构建树的父子环。每次打开都会单独构建。
        try this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        finally main.ReleaseTree()
        display := XAMLHost.EditorDisplay(this.OwnerHwnd)
        ; 只按显示器工作区收缩，不随界面缩放放大整窗。
        scale := Min(1, (display.WorkWidth - 16) / designWidth, (display.WorkHeight - 16) / designHeight)
        wh := 'Width="' Round(designWidth * scale) '" Height="' Round(designHeight * scale) '"'
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" ' wh)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', this._EditLayoutStyles()
            . '<sys:Boolean x:Key="RmtMacroEditor">True</sys:Boolean>')

        ; === 控件适配器 ===
        this.MacroTreeViewCon := MacroTreeAdapter(this.ui, this.treeName)
        this.MacroTreeViewCon.compactRows := true
        this.MacroTreeViewCon.cardPad := "0,0,4,0"
        this.MacroTreeViewCon.SetIconMap(this.IconFileByNumber)
        this.MacroEditTextCon := MacroTextBox(this.ui, "MacroText")
        this.EditModeCon := MacroCombo(this.ui, "EditModeCombo")
        this.RecordMacroCon := MacroCheckBox(this.ui, "RecordTog")
        this.SaveBtnCtrl := MacroButton(this.ui, "SaveBtn")
        this.ToolMenu := MacroMenuAdapter(this.ui)

        ; === 事件 ===
        ; 独立窗口不复用。按窗口编号隔离旧窗口异步送达的关闭事件。
        this.ui.disposeOnClose := true
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this,"_CloseEditorWindow",this.ui.id))
        this.ui.Update("Window", "Icon", RmtPaths.ImageSource(RmtPaths.Image("Soft\rabit.ico")))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        ; §8 帮助/视频占位
        this.ui.OnEvent("BtnCmdHelp", "Click", ObjBindMethod(this, "OnCmdHelpClick"))
        this.ui.OnEvent("BtnCmdVideo", "Click", ObjBindMethod(this, "OnCmdVideoClick"))
        this.ui.OnEvent("EditModeCombo", "SelectionChanged", ObjBindMethod(this, "OnChangeEditMode"))
        this.ui.OnEvent("RecordTog", "Click", ObjBindMethod(this, "OnClickRecordTog"))
        this.ui.OnEvent("BtnModeTree", "Click", ObjBindMethod(this, "_OnModeTreeClick"))
        this.ui.OnEvent("BtnModeText", "Click", ObjBindMethod(this, "_OnModeTextClick"))
        this.ui.OnEvent("BtnGraphNode", "Click", ObjBindMethod(this, "OnSwitchToGraphEditor"))
        this.ui.OnEvent("BtnRecord", "Click", ObjBindMethod(this, "_OnClickRecordBtn"))
        this.ui.OnEvent("BtnClear", "Click", (*) => this.ClearStr())
        this.ui.OnEvent("BtnUndo", "Click", (*) => this.Undo())
        this.ui.OnEvent("BtnRedo", "Click", (*) => this.Redo())
        this.ui.OnEvent("BtnOk", "Click", (*) => this.OnSureBtnClick())
        this.ui.OnEvent("SaveBtn", "Click", (*) => this.OnSaveBtnClick())
        this.ui.OnEvent("BtnExpand", "Click", ObjBindMethod(this, "_OnSetTreeExpanded", true))
        this.ui.OnEvent("BtnCollapse", "Click", ObjBindMethod(this, "_OnSetTreeExpanded", false))
        this.ui.OnEvent("BtnTimeline", "Click", ObjBindMethod(this, "_ToggleTimeline"))
        this.ui.OnEvent("MacroTimeline", "TimelinePick", ObjBindMethod(this, "_OnTimelinePick"))
        this._SyncFoldToggle("BtnTimeline", this._tlVisible)
        this.ui.OnEvent("BtnMinimap", "Click", ObjBindMethod(this, "_OnToggleMinimap"))
        this.ui.OnEvent("MinimapList", "SelectionChanged", ObjBindMethod(this, "_OnMinimapSelectionChanged"))
        this._SyncFoldToggle("BtnMinimap", this._minimapVisible)
        this._debugToolbar := MacroDebugToolbar(this.ui, "BtnDebugToolbar", "BtnDebugToolbarDot"
            , this.treeName, this, ObjBindMethod(MacroDebugToolbar, "Run", this))
        this.ui.OnEvent("BtnTopMost", "Click", (*) => this.MenuHandler(GetLang("窗口置顶")))
        this.ui.OnEvent("MenuContinue", "Click", (*) => this.MenuHandler(this._ContinueLabel()))
        this.ui.OnEvent("MenuStepOver", "Click", (*) => this.MenuHandler(this._StepOverLabel()))
        this.ui.OnEvent("MenuStepInto", "Click", (*) => this.MenuHandler(this._StepIntoLabel()))
        this.ui.OnEvent("MenuStepOut", "Click", (*) => this.MenuHandler(this._StepOutLabel()))
        this.ui.OnEvent("MenuRunToCursor", "Click", (*) => this.MenuHandler(this._RunToCursorLabel()))
        this.ui.OnEvent("MenuToggleSkip", "Click", (*) => this.MenuHandler(this._ToggleSkipLabel()))
        this.ui.OnEvent("MenuDebugRun", "Click", (*) => this.MenuHandler(this._DebugRunLabel()))
        this.ui.OnEvent("MenuKill", "Click", (*) => this.MenuHandler(GetLang("终止")))
        this.ui.OnEvent("MenuVarListen", "Click", (*) => this.MenuHandler(GetLang("变量监视")))
        this.ui.OnEvent("MenuCmdTip", "Click", (*) => this.MenuHandler(GetLang("宏监视器")))
        this.ui.OnEvent("MenuTopMost", "Click", (*) => this.MenuHandler(GetLang("窗口置顶")))

        this._BindTreeInteractionEvents()
        this._BindTreeContextMenuEvents()
        this.ui.OnEvent("Window", "MacroEditorReady", ObjBindMethod(this,"_TLWindowReady",this.ui.id))

        ; 只绑定实际生成的分类和收藏按钮，避免引擎为缺失的控件遍历整棵树。
        for btnName, config in this._cmdButtons {
            guiInstance := this.%config.propName%
            target := FeedbackDiagnostics.WindowNames.Get(Type(guiInstance), "")
            FeedbackDiagnostics.NameControl(this.ui, btnName, config.name, target)
            this.ui.OnEvent(btnName, "Click", CreateSubGuiClickHandler(this, guiInstance))
            this.ui.OnEvent(btnName, "PreviewMouseLeftButtonDown", this._OnPanelDragStart.Bind(this, guiInstance, GetLang(config.name), RmtPaths.ImageSource(RmtPaths.App(config.icon))))
            this.ui.OnEvent(btnName, "PreviewMouseRightButtonDown", this._OnCmdRowRightClick.Bind(this, config.propName))
        }
        for idx, cat in this.CmdCategory {
            this.ui.OnEvent("CatToggle_" idx, "Click", this._OnToggleCat.Bind(this, idx))
        }
        this.ui.OnEvent("FavToggle", "Click", ObjBindMethod(this, "_OnToggleFavSection"))
        this.ui.OnEvent("MenuFavToggle", "Click", ObjBindMethod(this, "_OnMenuFavToggle"))
        this.ui.OnEvent("CmdFilter", "TextChanged", ObjBindMethod(this, "_OnCmdFilterChanged"))
        this.ui.OnEvent("BtnClearCmdFilter", "Click", ObjBindMethod(this, "_OnClearCmdFilter"))
        ; 文本模式没有 _PushUndo 钩子，打字只能靠 TextChanged 记脏。
        ; 程序化写入（InitMacroText / 模式切换 / 撤销重放）靠与 _cleanSnapshot 比对自动排除。
        this.ui.OnEvent("MacroText", "TextChanged", ObjBindMethod(this, "_OnMacroTextChanged"))

        this.ui.Track("EditModeCombo")
        ; 文本正文由 MacroTextBox.Value 按需查询，避免其他控件事件携带整份宏。
        this.ui.Track("CmdFilter")
        this.ui.Track(this.treeName)

        ; WPF ComboBox 默认 SelectedIndex=-1（不自动选第一项），强制选中「逻辑树」
        ; 构建期抑制 SelectionChanged：否则会先 InitTreeView(空) 再被灌树刷第二次 → 闪一下
        this._suppressModeChange := true
        ; 先入队主题，再填充指令树，避免主题更新反复遍历新建的卡片。
        fill := ObjBindMethod(this, "_FillEditor", CommandStr, ShowSaveBtn)
        this.ui.asyncCreate := true
        if this._tlVisible && StrLen(CommandStr)>=50000
            this.ui._prepareOpening := ObjBindMethod(this,"_TLPrepareOpening")
        if (!XamlWin.Open(this.ui, fill, XamlWin.Owner(this), 0, true))
            this._closed := true
        this._suppressModeChange := false
    }

    _BuildCtxMenu(menuHost, hostName, menuName, items) {
        host := menuHost.Add("Border").Name(hostName)
        ctx := host.Add("Border.ContextMenu").Add("ContextMenu").Name(menuName).MinWidth("180").Placement("MousePoint")
            .InjectResources(this._ContextMenuScrollStyle()).InjectResources(this._MenuItemSubmenuStyle(false, true))
        this._ApplyCtxMenuTheme(ctx)
        for item in items {
            if (item == "-") {
                ctx.Add("Separator")
                continue
            }
            if (item.HasProp("sep")) {
                ctx.Add("Separator").Name(item.sep)
                continue
            }
            header := GetLang(item.lang) . (item.HasProp("suffix") ? item.suffix : "")
            mi := ctx.Add("MenuItem").Name(item.name).Header(header)
            if (item.HasProp("gesture"))
                mi.InputGestureText(item.gesture)
            if (item.HasProp("vis"))
                mi.Visibility(item.vis)
            if (item.HasProp("items")) {
                for sub in item.items {
                    subHeader := GetLang(sub.lang) . (sub.HasProp("suffix") ? sub.suffix : "")
                    subMi := mi.Add("MenuItem").Name(sub.name).Header(subHeader)
                    if (sub.HasProp("gesture"))
                        subMi.InputGestureText(sub.gesture)
                    if (sub.HasProp("vis"))
                        subMi.Visibility(sub.vis)
                }
            }
        }
        return ctx
    }

    _FillEditor(CommandStr, ShowSaveBtn) {
        try {
            this.Init(CommandStr, ShowSaveBtn)
            this.InitGuiMenu()
            ; 先把已闭合的短前缀放入首包。未通过安全检查时仍显示加载占位。
            tree := this.MacroTreeViewCon
            if this._tlVisible && tree.roots.Length>=1000 {
                if tree.HasOwnProp("_hasDebugMarks") && this.ui.HasOwnProp("_deferredLoad") && this._tlFirst {
                    this._StopTimeline(false)
                    this._TLFirstRows(tree.roots,true)
                }
                if !IsObject(this._tlEarly)
                    this.ui.Update("MacroTimeline","TL_LOADING",this._tlRevision "|" this._TimelineField(GetLang("时间轴")) " …")
            }
        } catch as e {
            ; 初始化失败会让编辑器空白，属于要能排查的问题
            try RMTLogUi("宏编辑器", "初始化内容失败: " e.Message, RMT_LV_WARN)
        }
        this.ui.Update("EditModeCombo", "SelectedIndex", "0")
        try this.EditModeCon._value := 1
        this._feedbackEditMode := 1
        this._appliedEditMode := 1
        this._SyncModeSeg(1)
    }
