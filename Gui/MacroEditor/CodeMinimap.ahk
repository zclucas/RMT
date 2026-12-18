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
            .VirtualizingPanel_IsVirtualizing("True").ScrollViewer_CanContentScroll("True")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")
            .ScrollViewer_VerticalScrollBarVisibility("Hidden")
            .InjectResources(lbStyle)
    }

    _OnToggleMinimap(*) {
        this._minimapJob := ""
        this._minimapVisible := !this._minimapVisible
        this._SyncFoldToggle("BtnMinimap", this._minimapVisible)
        if (IsObject(this.ui)) {
            show := this._minimapVisible && (!IsObject(this.EditModeCon) || this.EditModeCon.Value == 1)
            try this.ui.Update("CodeMinimapWrap", "Visibility", show ? "Visible" : "Collapsed")
        }
        if (this._minimapVisible)
            this._UpdateCodeMinimap()
    }

    _ScheduleMinimapRefresh(refreshTimeline := true) {
        if refreshTimeline
            this._ScheduleTimeline()
        if (!this._minimapVisible || this._closed)
            return
        this._minimapJob := ""
        if (!this.HasProp("_minimapTick"))
            this._minimapTick := ObjBindMethod(this, "_UpdateCodeMinimap")
        SetTimer(this._minimapTick, -30)
    }

    _UpdateCodeMinimap() {
        if (!this._minimapVisible || this._closed || !IsObject(this.ui) || !IsObject(this.MacroTreeViewCon))
            return
        if (IsObject(this.EditModeCon) && this.EditModeCon.Value != 1)
            return

        ; 分批深度优先遍历。新任务替换旧任务，直到整批完成才同步替换点击索引和预览。
        bodyFs := XAMLHost.MacroBodyFontSize()
        first := this.MacroTreeViewCon.GetChild(0)
        job := {tree: this.MacroTreeViewCon, ui: this.ui, ids: [], rows: "", bodyFs: bodyFs,
            miniIcon: Max(6, Round(bodyFs * 0.45)), stack: []}
        if (first)
            job.stack.Push({id: first, depth: 0, blocks: []})
        this._minimapJob := job
        this._BuildMinimapBatch(job)
    }

    _BuildMinimapBatch(job) {
        if (this._minimapJob != job || this._closed || !this._minimapVisible
            || this.ui != job.ui || this.MacroTreeViewCon != job.tree)
            return
        rows := ""
        Loop 48 {
            if (!job.stack.Length || job.ids.Length >= 400)
                break
            frame := job.stack.Pop()
            child := frame.id
            depth := frame.depth
            blockStack := frame.blocks
            if (!job.tree.nodes.Has(child))
                return this._ScheduleMinimapRefresh()
            txt := ""
            icon := ""
            try txt := job.tree.GetText(child)
            try icon := RmtPaths.AppImage(job.tree.nodes[child].icon)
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
                        t := BlockCommentData.DisplayTitle(data)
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
            job.ids.Push(child)
            color := isHeader ? curHex : this._MinimapColorForCmd(txt)
            bands := ""
            for block in curStack
                bands .= (bands == "" ? "" : ",") block.depth block.hex
            ; 名称与提示可含竖线、换行和实体，先转义再按字段发送。
            label := StrReplace(EscapeXamlXml(txt), "|", "&#124;")
            tip := tipText != txt ? EscapeXamlXml(tipText) : ""
            rows .= "`n" child "|" depth "|" job.miniIcon "|" job.bodyFs "|" color "|" icon "|" bands "|"
                . StrReplace(label, "`n", "&#10;") "|" StrReplace(tip, "`n", "&#10;")
            sibling := job.tree.GetNext(child)
            if (sibling)
                job.stack.Push({id: sibling, depth: depth, blocks: blockStack})
            sub := job.tree.GetChild(child)
            if (sub)
                job.stack.Push({id: sub, depth: depth + 1, blocks: curStack})
        }
        if (this._minimapJob != job || this._closed)
            return
        job.rows .= rows
        if (job.stack.Length && job.ids.Length < 400) {
            SetTimer(ObjBindMethod(this, "_BuildMinimapBatch", job), -1)
            return
        }
        this._minimapJob := ""
        if (IsObject(this.EditModeCon) && this.EditModeCon.Value != 1)
            return
        ; 仅用户点击预览才定位正文，后台刷新不能把刚滚动的列表拉回旧选区。
        this._minimapIds := job.ids
        try job.ui.Update("MinimapList", "MacroPreview", "-1" job.rows)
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

    _OnMinimapSelectionChanged(ctrlName, value, *) {
        if (this._closed || !IsObject(this.MacroTreeViewCon) || !this.HasProp("_minimapIds"))
            return
        idx := -1
        try idx := Integer(this.ui.Query("MinimapList>SelectedIndex"))
        if (idx < 0 || idx >= this._minimapIds.Length)
            return
        id := this._minimapIds[idx + 1]
        if (id != "" && id != 0) {
            this._TimelineSelect(id)
            try this.MacroTreeViewCon.Modify(id, "Select")
            try this.MacroTreeViewCon.Modify(id, "Vis")
        }
    }
