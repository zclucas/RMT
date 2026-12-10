    _BuildCodeMinimap(view) {
        wrap := view.Add("Border").Name("CodeMinimapWrap").Grid_Column(1)
            .Width("148").BorderBrush("{DynamicResource OutlineStroke}").BorderThickness("1,0,0,0")
            .Background("{DynamicResource BgColor}")
            .Visibility(this._minimapVisible ? "Visible" : "Collapsed")
        grid := wrap.Add("Grid")

        lbStyle := '<Style TargetType="ListBoxItem">'
            . '<Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/>'
            . '<Setter Property="BorderThickness" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">'
            . '<Border x:Name="Bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="2,0,0,0" Padding="3,1" Cursor="Hand" SnapsToDevicePixels="True">'
            . '<ContentPresenter/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/></Trigger>'
            . '<Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter></Style>'

        miniFs := Round(XAMLHost.MacroBodyFontSize() / 4, 1)
        grid.Add("ListBox").Name("MinimapList")
            .Background("Transparent").Foreground("{DynamicResource TextMain}")
            .FontSize(miniFs)
            .BorderThickness("0").Padding("2,4")
            .VirtualizingPanel_IsVirtualizing("False")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")
            .ScrollViewer_VerticalScrollBarVisibility("Hidden")
            .InjectResources(lbStyle)
    }

    _OnToggleMinimap(*) {
        this._minimapVisible := !this._minimapVisible
        this._SyncFoldToggle("BtnMinimap", this._minimapVisible)
        if (IsObject(this.ui)) {
            show := this._minimapVisible && (!IsObject(this.EditModeCon) || this.EditModeCon.Value == 1)
            try this.ui.Update("CodeMinimapWrap", "Visibility", show ? "Visible" : "Collapsed")
        }
        if (this._minimapVisible)
            this._UpdateCodeMinimap()
    }

    _ScheduleMinimapRefresh() {
        if (!this._minimapVisible || this._closed)
            return
        if (!this.HasProp("_minimapTick"))
            this._minimapTick := ObjBindMethod(this, "_UpdateCodeMinimap")
        SetTimer(this._minimapTick, -30)
    }

    _UpdateCodeMinimap() {
        if (!this._minimapVisible || this._closed || !IsObject(this.ui) || !IsObject(this.MacroTreeViewCon))
            return
        if (IsObject(this.EditModeCon) && this.EditModeCon.Value != 1)
            return

        items := []
        this._minimapIds := []
        this._CollectMinimapItems(0, 0, items)

        try this.ui.Update("MinimapList", "ClearItems", "")
        maxItems := 400
        count := Min(items.Length, maxItems)
        selId := 0
        try selId := this.MacroTreeViewCon.GetSelection()
        selIdx := -1

        miniFs := Round(XAMLHost.MacroBodyFontSize() / 4, 1)
        miniIcon := Max(6, Round(XAMLHost.MacroBodyFontSize() * 0.45))
        Loop count {
            it := items[A_Index]
            this._minimapIds.Push(it.id)
            if (it.id == selId)
                selIdx := A_Index - 1
            indent := it.depth * 6
            color := it.isBlockHeader ? it.blockHex : this._MinimapColorForCmd(it.text)
            shortTxt := this._EscapeXmlAttr(it.text)
            iconXml := ""
            if (it.icon != "") {
                iconSrc := StrReplace(it.icon, "\", "/")
                if (!InStr(iconSrc, ":"))
                    iconSrc := StrReplace(A_WorkingDir "\" it.icon, "\", "/")
                iconXml := '<Image Grid.Column="1" Source="' this._EscapeXmlAttr(iconSrc) '" Width="' miniIcon '" Height="' miniIcon '" VerticalAlignment="Center" Margin="0,0,2,0"/>'
            }
            wrapOpen := ""
            wrapClose := ""
            outerBars := ""
            if (it.blockStack.Length > 0) {
                topBlk := it.blockStack[it.blockStack.Length]
                bgHex := "#1A" SubStr(topBlk.hex, 2)
                blkIndent := topBlk.depth * 6
                indent := Max(0, indent - blkIndent)
                wrapOpen := '<Border Margin="' blkIndent ',0,0,0" Background="' bgHex '" BorderBrush="' topBlk.hex '" BorderThickness="2,0,0,0" Padding="1,0,0,0">'
                wrapClose := '</Border>'
                Loop it.blockStack.Length - 1 {
                    ob := it.blockStack[A_Index]
                    obIndent := ob.depth * 6
                    outerBars .= '<Border Width="2" HorizontalAlignment="Left" VerticalAlignment="Stretch" Background="' ob.hex '" Margin="' obIndent ',0,0,0" IsHitTestVisible="False"/>'
                }
            }
            innerGrid := '<Grid Margin="' indent ',0,0,0">'
                . '<Grid.ColumnDefinitions><ColumnDefinition Width="2"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>'
                . '<Border Grid.Column="0" Height="' miniIcon '" CornerRadius="1" Background="' color '" VerticalAlignment="Center" Margin="0,0,2,0"/>'
                . iconXml
                . '<TextBlock Grid.Column="2" Text="' shortTxt '" FontSize="' XAMLHost.MacroBodyFontSize() '" FontFamily="Consolas, Microsoft YaHei" Foreground="' color '" Opacity="0.9" TextTrimming="CharacterEllipsis" VerticalAlignment="Center">'
                . '<TextBlock.LayoutTransform><ScaleTransform ScaleX="0.25" ScaleY="0.25"/></TextBlock.LayoutTransform>'
                . '</TextBlock>'
                . '</Grid>'
            bodyXml := wrapOpen . innerGrid . wrapClose
            if (outerBars != "")
                bodyXml := '<Grid HorizontalAlignment="Stretch">' outerBars bodyXml '</Grid>'
            tipTxt := it.HasProp("tipText") && it.tipText != "" ? this._EscapeXmlAttr(it.tipText) : shortTxt
            tipTxt := StrReplace(StrReplace(tipTxt, "`r", "&#13;"), "`n", "&#10;")
            xaml := '<ListBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Tag="' it.id '" ToolTip="' tipTxt '">'
                . bodyXml
                . '</ListBoxItem>'
            try this.ui.Update("MinimapList", "AddXamlItem", xaml)
        }
        if (selIdx >= 0)
            try this.ui.Update("MinimapList", "SelectedIndex", String(selIdx))
    }

    _CollectMinimapItems(parentId, depth, outArr, blockStack := "") {
        if (!IsObject(blockStack))
            blockStack := []
        if (outArr.Length >= 400)
            return
        child := this.MacroTreeViewCon.GetChild(parentId)
        while (child) {
            txt := ""
            icon := ""
            try txt := this.MacroTreeViewCon.GetText(child)
            try icon := this.GetCmdIconStr(txt)
            curStack := blockStack.Clone()
            curHex := curStack.Length > 0 ? curStack[curStack.Length].hex : ""
            isHeader := false
            head := StrSplit(CmdStripDebug(txt), "_", , 2)[1]
            serial := GetCmdStr(CmdStripCurPos(head))
            if (GetCmdOnlyText(serial) == GetLang("区块注释") && RegExMatch(serial, "\d+$")) {
                isHeader := true
                curHex := "#3B82F6"
                blkTip := ""
                try {
                    data := GetMacroCMDData(serial)
                    if (IsObject(data)) {
                        if (data.HasOwnProp("Color") && RegExMatch(data.Color, "^#[0-9A-Fa-f]{6}$"))
                            curHex := data.Color
                        t := data.HasOwnProp("Title") && data.Title != "" ? data.Title : GetLang("区块注释")
                        d := data.HasOwnProp("Description") ? Trim(data.Description) : ""
                        blkTip := d != "" ? (t "`n" d) : t
                    }
                }
                curStack.Push({hex: curHex, depth: depth, tip: blkTip})
            }
            tipParts := []
            for idx, b in curStack {
                if (b.tip != "")
                    tipParts.Push((idx > 1 ? "↳ " : "") . b.tip)
            }
            if (!isHeader)
                tipParts.Push(txt)
            tipText := ""
            for idx, part in tipParts {
                tipText .= (idx > 1 ? "`n──────────`n" : "") . part
            }
            outArr.Push({id: child, depth: depth, text: txt, icon: icon, blockHex: curHex, blockStack: curStack, isBlockHeader: isHeader, tipText: tipText})
            if (outArr.Length >= 400)
                return
            if (this.MacroTreeViewCon.GetChild(child))
                this._CollectMinimapItems(child, depth + 1, outArr, curStack)
            child := this.MacroTreeViewCon.GetNext(child)
        }
    }

    _MinimapColorForCmd(text) {
        if (InStr(text, "注释") || SubStr(Trim(text), 1, 2) = "//" || SubStr(Trim(text), 1, 1) = ";")
            return "#6A9955"
        if (InStr(text, "如果") || InStr(text, "否则") || InStr(text, "循环") || InStr(text, "跳出")
            || InStr(text, "继续") || InStr(text, "等待") || InStr(text, "子程序") || InStr(text, "返回"))
            return "#C586C0"
        if (InStr(text, "变量") || InStr(text, "数组") || InStr(text, "文本") || InStr(text, "比较"))
            return "#4EC9B0"
        if (InStr(text, "按键") || InStr(text, "鼠标") || InStr(text, "移动") || InStr(text, "后台"))
            return "#CE9178"
        return "{DynamicResource TextSub}"
    }

    _EscapeXmlAttr(str) {
        str := StrReplace(str, "&", "&amp;")
        str := StrReplace(str, '"', "&quot;")
        str := StrReplace(str, "<", "&lt;")
        str := StrReplace(str, ">", "&gt;")
        return str
    }

    _OnMinimapSelectionChanged(ctrlName, value, *) {
        if (this._closed || !IsObject(this.MacroTreeViewCon) || !this.HasProp("_minimapIds"))
            return
        idx := -1
        try idx := Integer(this.ui.Query("MinimapList>SelectedIndex"))
        if (idx < 0 || idx >= this._minimapIds.Length)
            return
        id := this._minimapIds[idx + 1]
        if (id != "" && id != 0) {
            try this.MacroTreeViewCon.Modify(id, "Select")
            try this.MacroTreeViewCon.Modify(id, "Vis")
        }
    }
