
    _BuildAiAssistPanel(vg, idx) {
        isTree := this.sidePanelMode == "逻辑树"
        treeVis := isTree ? "Visible" : "Collapsed"
        aiVis := isTree ? "Collapsed" : "Visible"
        wrap := vg.Add("Grid").Name("AiWrap_" idx).Grid_Column(1)
            .Width(this.aiPanelW).MinWidth(this._AiPanelMinW()).MaxWidth(this._AiPanelMaxW())
            .Visibility(this.aiAssistOpen ? "Visible" : "Collapsed").Margin("0").Panel_ZIndex(1).ClipToBounds("True")
        panel := wrap.Add("Border").Name("AiInner_" idx).Margin("0").Padding("0")
            .Width(this.aiPanelW).HorizontalAlignment("Right")
            .Background("{DynamicResource SidebarColor}")
        wrap.Add("Border").Name("AiSplit_" idx)
            .HorizontalAlignment("Left").Width(this._AiPanelSplitW())
            .Background("Transparent").Cursor("SizeWE")
            .BorderThickness("1.5,0,0,0").BorderBrush("{DynamicResource OutlineStroke}")
            .ToolTip(GetLang("拖拽调整宽度"))
        g := panel.Add("Grid")
        g.Rows("Auto", "*", "Auto")
        head := g.Add("Grid").Grid_Row(0)
        head.Rows("32", "1.5", "Auto", "1.5")
        tabW := this._AiTabW()
        opt := head.Add("Grid").Grid_Row(0).Height(32).MinHeight(32)
        opt.Cols(tabW, "Auto", tabW, "*", "Auto")
        opt.Add("Button").Name("BtnSideModeAi_" idx).Grid_Column(0).Content(GetLang("若小兔"))
            .Style("{StaticResource RmtSideModeTab}").Width(tabW).Tag(isTree ? "first" : "sel-first")
        opt.Add("Rectangle").Grid_Column(1).Width(2).Fill("{DynamicResource ControlBorder}")
            .VerticalAlignment("Stretch").Margin("0,3,0,3").IsHitTestVisible("False")
            .SnapsToDevicePixels("True")
        opt.Add("Button").Name("BtnSideModeTree_" idx).Grid_Column(2).Content(GetLang("逻辑树"))
            .Style("{StaticResource RmtSideModeTab}").Width(tabW).Tag(isTree ? "sel-last" : "last")
        opt.Add("Button").Name("BtnSideToolsToggle_" idx).Grid_Column(4)
            .Style("{StaticResource RmtFoldToolBtn}").Width(26).Height(26).MinHeight(26)
            .Margin("0,0,6,0").VerticalAlignment("Center").HorizontalAlignment("Right")
            .Content(Chr(0xE70E)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .ToolTip(GetLang("收起操作"))
            .Background("Transparent").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
            .Foreground("{DynamicResource TextMain}")
        head.Add("Rectangle").Grid_Row(1).Height(1.5).Fill("{DynamicResource OutlineStroke}")
            .HorizontalAlignment("Stretch").IsHitTestVisible("False")
            .SnapsToDevicePixels("True")

        toolBar := head.Add("StackPanel").Name("SideToolBar_" idx).Grid_Row(2)
            .Orientation("Horizontal").Height(32).Margin("6,3,6,3").VerticalAlignment("Center")
            .Visibility(treeVis)
        this._AddSideToolBtn(toolBar, idx, "Record", Chr(0xE7C8), GetLang("指令录制"), true)
        this._AddSideToolSep(toolBar)
        this._AddSideToolBtn(toolBar, idx, "Debug", Chr(0xEBE8), GetLang("调试"), true)
        this._AddSideToolSep(toolBar)
        this._AddSideToolBtn(toolBar, idx, "Expand", Chr(0xE740), GetLang("全部展开"), false)
        this._AddSideToolBtn(toolBar, idx, "Collapse", Chr(0xE73F), GetLang("全部收起"), false)
        this._AddSideToolBtn(toolBar, idx, "Undo", Chr(0xE72B), GetLang("后退（撤销）"), false)
        this._AddSideToolBtn(toolBar, idx, "Redo", Chr(0xE72A), GetLang("前向（重做）"), false)
        this._AddSideToolBtn(toolBar, idx, "Back", Chr(0xE750), GetLang("删除末尾"), false)
        this._AddSideToolBtn(toolBar, idx, "Clear", Chr(0xE74D), GetLang("清空"), false)

        aiToolBar := head.Add("StackPanel").Name("SideAiToolBar_" idx).Grid_Row(2)
            .Orientation("Horizontal").Height(32).Margin("6,3,6,3").VerticalAlignment("Center")
            .Visibility(aiVis)
        this._AddSideToolBtn(aiToolBar, idx, "NewChat", Chr(0xE710), GetLang("新建对话"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "History", Chr(0xE81C), GetLang("对话记录"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "Validate", Chr(0xE9D9), GetLang("运行前校验"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "Settings", Chr(0xE713), GetLang("设置"), false, "SideAiTool")

        head.Add("Rectangle").Name("SideToolSplit_" idx).Grid_Row(3).Height(1.5)
            .Fill("{DynamicResource OutlineStroke}")
            .HorizontalAlignment("Stretch").IsHitTestVisible("False")
            .SnapsToDevicePixels("True").Visibility(treeVis)
        head.Add("Rectangle").Name("SideAiToolSplit_" idx).Grid_Row(3).Height(1.5)
            .Fill("{DynamicResource OutlineStroke}")
            .HorizontalAlignment("Stretch").IsHitTestVisible("False")
            .SnapsToDevicePixels("True").Visibility(aiVis)

        body := g.Add("Grid").Grid_Row(1)
        treeHost := body.Add("Grid").Name("SideTreePane_" idx).Visibility(treeVis)
        lbStyle := '<Style TargetType="ListBoxItem"><Setter Property="Padding" Value="0"/><Setter Property="Margin" Value="0"/><Setter Property="BorderThickness" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem"><Border x:Name="Bd" Background="Transparent" SnapsToDevicePixels="True"><ContentPresenter/></Border></ControlTemplate></Setter.Value></Setter></Style>'
        treeLb := treeHost.Add("ListBox").Name("SideTreeList_" idx)
            .BorderThickness("0").Background("Transparent").Padding("4,4,4,4")
            .HorizontalContentAlignment("Stretch")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled")
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
            .VirtualizingPanel_IsVirtualizing("False")
            .InjectResources(lbStyle)
        treeHost.Add("Border").Name("SideDragInsertLine_" idx).Height(2)
            .HorizontalAlignment("Stretch").VerticalAlignment("Top")
            .Background("{DynamicResource Accent}").BorderThickness(0)
            .SetProp("Panel.ZIndex", "10").Visibility("Collapsed").IsHitTestVisible("False")
        ghostPop := treeHost.Add("Popup").Name("SideDragGhost_" idx).Placement("Absolute")
            .AllowsTransparency("True").IsHitTestVisible("False").IsOpen("False")
        ghostBd := ghostPop.Add("Border").CornerRadius("3").BorderThickness("1").Padding("8,5")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource Accent}").Opacity("0.94")
        ghostRow := ghostBd.Add("StackPanel").Orientation("Horizontal").VerticalAlignment("Center")
        ghostRow.Add("Image").Name("SideDragGhostImg_" idx).Width(16).Height(16).Margin("0,0,6,0").VerticalAlignment("Center")
        ghostRow.Add("TextBlock").Name("SideDragGhostTxt_" idx).MaxWidth("280").TextTrimming("CharacterEllipsis")
            .Foreground("{DynamicResource TextMain}").FontSize("12").VerticalAlignment("Center")
        emptyBox := treeHost.Add("StackPanel").Name("SideTreeEmpty_" idx).Orientation("Vertical")
            .HorizontalAlignment("Center").VerticalAlignment("Center").IsHitTestVisible("False")
        emptyBox.Add("TextBlock").Text(Chr(0xE8FD)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(22).Foreground("{DynamicResource TextSub}").Opacity("0.55")
            .HorizontalAlignment("Center").Margin("0,0,0,6")
        emptyBox.Add("TextBlock").Text(GetLang("暂无指令"))
            .Foreground("{DynamicResource TextSub}").FontSize(12)
            .HorizontalAlignment("Center")

        if (!this._sideCtxBuilt) {
            this._sideCtxBuilt := true
            this._BuildSideTreeContextMenus(head)
        }

        ; 滚动模板不绘制 Background，由外层 Border 承载聊天底色并跟随页签显隐。
        aiSurface := body.Add("Border").Name("SideAiSurface_" idx)
            .Background("{DynamicResource BgColor}")
            .SetProp("Visibility", "{Binding Visibility, ElementName=SideAiPane_" idx "}")
        aiSv := aiSurface.Add("ScrollViewer").Name("SideAiPane_" idx).Visibility(aiVis)
            .Background("{DynamicResource BgColor}")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        msgs := aiSv.Add("StackPanel").Name("SideAiMsgs_" idx).Margin("12,12,12,8")
        lineH := this._AiInputLineH()
        textH := lineH - 12 + this._AiInputExtraLineH()
        maxH := lineH - 10 + (this._AiInputMaxLines() - 1) * this._AiInputExtraLineH()
        sendW := this._AiInputSendW()
        padL := AiSettingGui.ContentPadL
        r := this._AiInputRadius()
        foot := g.Add("Border").Name("SideAiFoot_" idx).Grid_Row(2).Padding("10,4,10,3").BorderThickness("0")
            .Visibility(aiVis)
        footCol := foot.Add("StackPanel")
        ; 「正在思考」放在输入区上方（不进消息列表），避免第二次请求复用旧节点导致位置错乱
        footCol.Add("TextBlock").Name("AiThinkTxt_" idx).Text(GetLang("正在思考") "…")
            .FontSize(this._AiChatBodyFontSize()).FontStyle("Italic").Foreground("{DynamicResource TextSub}")
            .Margin("2,0,0,6").Visibility("Collapsed").IsHitTestVisible("False")
            .TextWrapping("Wrap")
        ; 文字区默认两行，底栏独占框内一行；输入增高时底栏始终贴底
        chrome := footCol.Add("Border").Name("AiInputHost_" idx).MinHeight(lineH)
            .Padding(padL ",0," padL ",0")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}")
            .BorderThickness("1").CornerRadius(String(r)).AllowDrop("True")
        chrome.Apply({SnapsToDevicePixels: "True", UseLayoutRounding: "True"})
        box := chrome.Add("Grid")
        box.Rows("Auto", "Auto", "Auto")
        att := box.Add("StackPanel").Name("AiAttachBar_" idx).Grid_Row(0).Orientation("Horizontal")
            .Margin("0,6,4,4").Visibility("Collapsed").ClipToBounds("False")
        inner := box.Add("Grid").Name("AiInputInner_" idx).Grid_Row(1).MinHeight(textH).MaxHeight(maxH-2).Margin("0,5,0,0")
        tb := inner.Add("TextBox").Name("AiInput_" idx).Style("{StaticResource RmtAiChatBox}")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
            .MinHeight(textH).MaxHeight(maxH-2)
            .AcceptsReturn("True").TextWrapping("Wrap").AllowDrop("False")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .VerticalContentAlignment("Top").Padding("0").Margin("0")
            .FontSize(this._AiChatBodyFontSize())
            .Foreground("{DynamicResource InputText}")
            .Background("Transparent").BorderThickness("0")
        this._AttachTextEditContextMenu(tb, true)
        ph := inner.Add("TextBlock").Name("AiInputPh_" idx).Text(GetLang("描述要完成的操作或宏问题…")).IsHitTestVisible("False")
            .VerticalAlignment("Top").HorizontalAlignment("Left").Margin("0")
            .Foreground("{DynamicResource TextSub}").Opacity("0.55")
            .FontSize(this._AiChatBodyFontSize())
        toolbar := box.Add("Grid").Name("AiInputToolbar_" idx).Grid_Row(2).Height(sendW+4).Margin("0,2,0,2")
        toolbar.Cols("Auto", "*", "Auto")
        toolbar.Add("Button").Name("AiAttach_" idx).Grid_Column(0).Width(sendW).Height(sendW).MinHeight(sendW)
            .Style("{StaticResource RmtAiIconBtn}").Margin("0,0,4,0")
            .Content(Chr(0xE723)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(11)
            .ToolTip(GetLang("选择附件"))
        access := toolbar.Add("ComboBox").Name("AiAccess_" idx).Grid_Column(1).Height(sendW).MinHeight(sendW)
            .Width(Float(XAMLHost.ChatSmallFontSize()) * 5).HorizontalAlignment("Left")
            .FontSize(this._AiChatSmallFontSize()).Padding("0").Margin("0,0,4,0")
            .Background("Transparent").BorderThickness("0").Cursor("Hand")
            .Foreground(this._AiAccessColor()).ToolTip(GetLang("更改权限"))
            .SelectedIndex(MainSoftData.AiAccessMode - 1)
        toolbar.InjectResources(this._AiAccessStyle())
        access.Style("{StaticResource RmtAiAccessCombo}")
        for label in AiAssist.AccessLabels
            access.Add("ComboBoxItem").Content(GetLang(label)).Foreground("{DynamicResource TextMain}")
        btns := toolbar.Add("StackPanel").Name("AiInputBtns_" idx).Grid_Column(2).Orientation("Horizontal")
            .VerticalAlignment("Center")
        btns.Add("Button").Name("AiMic_" idx).Width(sendW).Height(sendW).MinHeight(sendW)
            .Style("{StaticResource RmtAiIconBtn}").Margin("0,0,2,0")
            .Content(Chr(0xE720)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(11)
            .ToolTip("Space：" GetLang("语音输入"))
        btns.Add("Button").Name("AiSend_" idx).Width(sendW).Height(sendW).MinHeight(sendW)
            .Style("{StaticResource RmtAiIconBtn}").Margin("0")
            .Content(Chr(0xE724)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(11)
            .ToolTip("Enter：" GetLang("发送"))
    }

    ; 文本框 / 只读富文本：用 XAML ContextMenu 替换系统旧菜单
    ; AI 菜单在 Viewbox 外：只用主题字号（与输入框观感一致），不再乘 Viewbox（窗口化时会过大）
    _AttachTextEditContextMenu(el, editable) {
        if (!IsObject(el))
            return
        fs := XAMLHost.FontSize()
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"
        cm := el.Add("FrameworkElement.ContextMenu").Add("ContextMenu")
            .MinWidth("140").Placement("MousePoint")
            .FontSize(String(fs)).FontFamily(ff)
        scrollStyle := IsObject(MyMacroGui) ? MyMacroGui._ContextMenuScrollStyle() : ""
        if (scrollStyle != "")
            cm.InjectResources(scrollStyle)
        if (IsObject(MyMacroGui)) {
            cm.InjectResources(MyMacroGui._MenuItemSubmenuStyle())
            MyMacroGui._ApplyCtxMenuTheme(cm)
        } else
            cm.Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
                .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        cm.FontSize(String(fs)).FontFamily(ff)
        if (editable) {
            cm.Add("MenuItem").Header(GetLang("剪切")).SetMarkup("Command", "Cut")
            cm.Add("MenuItem").Header(GetLang("复制")).SetMarkup("Command", "Copy")
            cm.Add("MenuItem").Header(GetLang("粘贴")).SetMarkup("Command", "Paste")
            cm.Add("Separator")
            cm.Add("MenuItem").Header(GetLang("全选")).SetMarkup("Command", "SelectAll")
        } else {
            cm.Add("MenuItem").Header(GetLang("复制")).SetMarkup("Command", "Copy")
            cm.Add("Separator")
            cm.Add("MenuItem").Header(GetLang("全选")).SetMarkup("Command", "SelectAll")
        }
    }

    _AiMsgContextMenuXaml(isUser := false, text := "") {
        fs := XAMLHost.FontSize()
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? this._XmlEsc(MainSoftData.FontType) : "微软雅黑"
        extra := '<MenuItem Header="' this._XmlEsc(GetLang("全选")) '" Command="SelectAll"/>'
        if (isUser) {
            name := "AiCopyAll_" this._AiNextLinkId()
            if (!this.HasProp("_aiPendingCopyAll") || Type(this._aiPendingCopyAll) != "Array")
                this._aiPendingCopyAll := []
            if (!this.HasProp("_aiCopyAllText") || Type(this._aiCopyAllText) != "Map")
                this._aiCopyAllText := Map()
            this._aiPendingCopyAll.Push(name)
            this._aiCopyAllText[name] := this._AiPlainAttachLabel(text)
            extra := '<MenuItem Name="' name '" Header="' this._XmlEsc(GetLang("全部复制")) '"/>'
        }
        return '<RichTextBox.ContextMenu>'
            . '<ContextMenu MinWidth="140" Placement="MousePoint"'
            . ' FontSize="' fs '" FontFamily="' ff '"'
            . ' Background="{DynamicResource DropdownBg}" BorderBrush="{DynamicResource InputStroke}"'
            . ' BorderThickness="1" Foreground="{DynamicResource TextMain}">'
            . '<MenuItem Header="' this._XmlEsc(GetLang("复制")) '" Command="Copy"/>'
            . '<Separator/>'
            . extra
            . '</ContextMenu></RichTextBox.ContextMenu>'
    }

    OnAiCopyAll(name, *) {
        txt := ""
        if (this.HasProp("_aiCopyAllText") && Type(this._aiCopyAllText) = "Map" && this._aiCopyAllText.Has(name))
            txt := this._aiCopyAllText[name]
        if (txt == "")
            return
        A_Clipboard := txt
        Toast.Success(GetLang("已复制"))
    }

    _AiInputSendW() {
        return 24
    }

    _AiAttachBarH() {
        return 52
    }

    _SeedAiMsgs() {
        if (this.aiSeeded)
            return
        this.aiSeeded := true
        t := MainSoftData.TableIndex
        if (t < 1 || !this._useVirtual.Has(t)) {
            for tab in this._useVirtual {
                t := tab
                break
            }
        }
        if (t < 1)
            return
        this._EnsureAiSeeded(t)
    }

    _EnsureAiSeeded(t := 0) {
        if (!this.HasProp("_aiSeededTabs") || Type(this._aiSeededTabs) != "Map")
            this._aiSeededTabs := Map()
        if (t < 1)
            t := MainSoftData.TableIndex
        if (t < 1 || !this._useVirtual.Has(t) || this._aiSeededTabs.Has(t))
            return
        this._aiSeededTabs[t] := true
        this.aiSeeded := true
        ; 界面进程退出后重建窗口，从主进程内存恢复已有对话。
        if (this.HasProp("_aiHist") && Type(this._aiHist) = "Map" && this._aiHist.Has(t) && this._aiHist[t].Length) {
            this._AiQueueHistory(t, this._aiHist[t])
            return
        }
        fence := Chr(96) Chr(96) Chr(96)
        tick := Chr(96)
        ; Cursor 风格：单条助手欢迎，不做 A/B 对聊演示
        welcome := GetLang("我是 **若小兔**，可以解读、修改宏配置；完全访问时，也能直接操作电脑并核对结果。`n`n")
            . GetLang("试试：`n")
            . GetLang("- 描述你想做的操作，我给出可落地的改法`n")
            . GetLang("- 粘贴或拖入文件路径，一起分析配置`n")
            . Format(GetLang("- 用链接跳转宏项，例如 [当前页第 1 个宏](rmt:{1}:1)`n`n"), t)
            . Format(GetLang("支持 Markdown（标题、列表、**加粗**、{1}代码{1}、表格等）。"), tick)
        this._AiAppendMsg(t, false, welcome)
    }

    _AiAppendMsg(t, isUser, text, host := "", follow := true) {
        stick := false
        if (follow)
            try stick := this._AiIsStickBottom(t)
        if (host == "")
            host := "SideAiMsgs_" t
        this._aiPendingLinks := []
        this._aiPendingFileActs := []
        this._aiPendingCopyAll := []
        this._aiPendingUserCards := []
        rendered := false
        try {
            xaml := this._AiMsgXaml(isUser, text)
            rootName := this._aiRenderedMsgName
            this.ui.Update(host, "AddXamlItem", xaml)
            rendered := this.ui.Query(rootName ">Tag") == "AiMessageReady"
        }
        if (!rendered) {
            this._aiPendingLinks := [], this._aiPendingFileActs := [], this._aiPendingCopyAll := [], this._aiPendingUserCards := []
            rootName := "AiPlainMsg_" this._AiNextLinkId()
            plain := '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' rootName '" Tag="AiMessageReady" Margin="0,2,0,13" Padding="2">'
                . '<TextBlock Text="' this._AiXamlLiteral(text) '" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}" FontSize="' this._AiChatBodyFontSize() '"/></Border>'
            try {
                this.ui.Update(host, "AddXamlItem", plain)
                rendered := this.ui.Query(rootName ">Tag") == "AiMessageReady"
            }
            try RMTLogSys(RMT_LV_WARN, "AI", rendered ? "回复富文本显示失败，已使用纯文本显示。" : "回复显示失败，请从对话记录读取结果。")
            if (!rendered)
                Toast.Warning(GetLang("回复显示失败，请打开对话记录查看。"))
        }
        for name in this._aiPendingLinks
            this._Bind(name, "Click", ObjBindMethod(this, "OnAiNavClick", name))
        for act in this._aiPendingFileActs
            this._Bind(act.name, "Click", ObjBindMethod(this, "OnAiFileMenu", act))
        for name in this._aiPendingCopyAll
            this._Bind(name, "Click", ObjBindMethod(this, "OnAiCopyAll", name))
        for name in this._aiPendingUserCards
            this._Bind(name, "MouseLeftButtonUp", ObjBindMethod(this, "OnAiUserMsgClick", name))
        if (stick)
            this._AiScrollToEndSoon(t)
    }

    ; 已结束的段落只渲染一次；末尾纯文本持续追加，媒体不会在收尾时重建。
    _AiStreamBoundary(text, start := 1) {
        pos := start, fence := "", tick := Chr(96) Chr(96) Chr(96)
        for line in StrSplit(SubStr(text, start), "`n") {
            end := pos + StrLen(line)
            if (end > StrLen(text))
                break ; 最后一行尚未结束。
            trimmed := Trim(line, " `t`r")
            if (SubStr(trimmed, 1, 3) == tick || SubStr(trimmed, 1, 3) == "~~~") {
                marker := SubStr(trimmed, 1, 3)
                if (fence == "")
                    fence := marker
                else if (fence == marker)
                    return end
            } else if (fence == "") {
                if (trimmed == "")
                    return end
                ; 完整的本地附件链接所在行可即时定稿，夹带的前后文字保留顺序。
                if (!RegExMatch(trimmed, "^(\||>|[-*+]\s|\d+[.)]\s)")
                    && RegExMatch(line, "!?\[[^\]]*\]\(([^)]+)\)", &m) && this._AiLocalMediaPath(m[1]) != "")
                    return end
            }
            pos := end + 1
        }
        return 0
    }

    _AiNewStreamTail(stream) {
        name := stream.host "_Part_" this._AiNextLinkId()
        stream.tail := name, stream.body := name "_Body", stream.tailText := ""
        xaml := '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' name '">'
            . '<TextBox Name="' stream.body '" Style="{StaticResource RmtMultiLineTextBox}"'
            . ' IsReadOnly="True" IsUndoEnabled="False" AcceptsReturn="True" TextWrapping="Wrap"'
            . ' VerticalScrollBarVisibility="Disabled" HorizontalScrollBarVisibility="Disabled"'
            . ' BorderThickness="0" Background="Transparent" Padding="2,0,0,0" Margin="0"'
            . ' MinHeight="0" FontSize="' this._AiChatBodyFontSize() '"'
            . ' FontFamily="' this._XmlEsc(this._AiChatFontFamily()) '" Foreground="{DynamicResource TextMain}"/>'
            . '</Border>'
        this.ui.Update(stream.panel, "AddXamlItem", xaml)
    }

    _AiUpdateStream(t) {
        partial := AiAssist.PeekChat()
        if (partial == "")
            return
        if (!this.HasProp("_aiStream") || Type(this._aiStream) != "Map")
            this._aiStream := Map()
        stream := this._aiStream.Has(t) ? this._aiStream[t] : ""
        ; 同一份正文也可能还有未处理的完整段落，继续按批处理。
        if (IsObject(stream) && stream.text == partial && !this._AiStreamBoundary(partial, stream.committed + 1))
            return
        stick := this._AiIsStickBottom(t)
        if (this.closed || !this._AiIsBusy(t) || this._AiCancelRequested(t))
            return
        if (!IsObject(stream)) {
            name := "AiStream_" this._AiNextLinkId()
            stream := {host: name, panel: name "_Parts", text: "", committed: 0, tailText: ""}
            this.ui.Update("SideAiMsgs_" t, "AddXamlItem", '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' name '"><StackPanel Name="' stream.panel '"/></Border>')
            this._aiStream[t] := stream
            this._AiNewStreamTail(stream)
        }
        if (SubStr(partial, 1, stream.committed) != SubStr(stream.text, 1, stream.committed)) {
            ; 模型回退已定稿部分时重置整条；正常追加不会进入这里。
            this.ui.Update(stream.panel, "ClearItems", "")
            stream.committed := 0
            this._AiNewStreamTail(stream)
        }
        started := A_TickCount
        loop 2 {
            boundary := this._AiStreamBoundary(partial, stream.committed + 1)
            if (!boundary)
                break
            piece := SubStr(partial, stream.committed + 1, boundary - stream.committed)
            if (Trim(piece) != "")
                this._AiAppendMsg(t, false, piece, stream.tail, false)
            else
                this.ui.Update(stream.tail, "Visibility", "Collapsed")
            if (!this._aiStream.Has(t) || this._aiStream[t] != stream)
                return
            stream.committed := boundary
            this._AiNewStreamTail(stream)
            if (A_TickCount - started >= 12)
                break
        }
        tail := SubStr(partial, stream.committed + 1)
        if (SubStr(tail, 1, StrLen(stream.tailText)) == stream.tailText)
            this.ui.Update(stream.body, "AppendText", SubStr(tail, StrLen(stream.tailText) + 1))
        else
            this.ui.Update(stream.body, "Text", tail)
        stream.tailText := tail, stream.text := partial
        if (stick)
            this._AiScrollToEndSoon(t)
    }

    _AiCommitReply(t, text) {
        stream := (this.HasProp("_aiStream") && Type(this._aiStream) == "Map" && this._aiStream.Has(t)) ? this._aiStream[t] : ""
        if (IsObject(stream) && text == Trim(stream.text) && Trim(SubStr(stream.text, stream.committed + 1)) == "") {
            ; 接口收尾会 Trim 正文，末尾空行被移除不应重建已定稿媒体。
            this.ui.Update(stream.tail, "Visibility", "Collapsed")
        } else if (IsObject(stream) && SubStr(text, 1, stream.committed) == SubStr(stream.text, 1, stream.committed)) {
            tail := SubStr(text, stream.committed + 1)
            if (Trim(tail) != "")
                this._AiAppendMsg(t, false, tail, stream.tail)
            else
                this.ui.Update(stream.tail, "Visibility", "Collapsed")
        } else
            this._AiAppendMsg(t, false, text, IsObject(stream) ? stream.host : "")
        if (this.HasProp("_aiStream") && Type(this._aiStream) == "Map" && this._aiStream.Has(t))
            this._aiStream.Delete(t)
    }

    ; Cursor 风格回合：用户有边框卡片；助手正文铺开。不再标「你 / 助手」。
    _AiMsgXaml(isUser, text) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        fg := "{DynamicResource TextMain}"
        this._aiMsgFilePaths := this._AiExtractFilePaths(text)
        body := this._AiMdBodyXaml(text, fg, isUser)
        fs := this._AiChatBodyFontSize()
        ff := this._XmlEsc(this._AiChatFontFamily())
        rtbHit := ""
        rtbName := ""
        if (isUser) {
            card := "AiUserMsg_" this._AiNextLinkId()
            this._aiRenderedMsgName := card
            rtbName := ' Name="' card '_Body"'
            if (this._AiUserNeedsClip(text)) {
                rtbHit := ' IsHitTestVisible="False"'
                if (!this.HasProp("_aiPendingUserCards") || Type(this._aiPendingUserCards) != "Array")
                    this._aiPendingUserCards := []
                this._aiPendingUserCards.Push(card)
            }
        }
        rtb := '<RichTextBox' rtbName ' IsReadOnly="True" IsDocumentEnabled="True" BorderThickness="0"'
            . ' Background="Transparent" Padding="0" Margin="0"'
            . ' VerticalScrollBarVisibility="Disabled" HorizontalScrollBarVisibility="Disabled"'
            . ' IsUndoEnabled="False" CaretBrush="Transparent" Cursor="IBeam" Tag="PassScroll"'
            . rtbHit
            . ' FontSize="' fs '" FontFamily="' ff '" Foreground="' fg '">'
            . this._AiMsgContextMenuXaml(isUser, text)
            . '<FlowDocument PagePadding="0" TextAlignment="Left" FontSize="' fs '" FontFamily="' ff '">'
            . body
            . '</FlowDocument></RichTextBox>'
        if (isUser) {
            pad := AiSettingGui.ContentPadL
            r := this._AiInputRadius()
            clip := this._AiUserNeedsClip(text)
            extra := clip
                ? ' MaxHeight="' this._AiUserPreviewH() '" ClipToBounds="True" Cursor="Hand" ToolTip="' this._XmlEsc(GetLang("点击展开")) '"'
                : ""
            return '<Border ' ns ' Name="' card '" Tag="AiMessageReady" Margin="0,2,0,9" Padding="' pad ',' pad '" HorizontalAlignment="Stretch"'
                . ' Background="{DynamicResource InputBg}" BorderBrush="{DynamicResource InputStroke}"'
                . ' BorderThickness="1" CornerRadius="' r '"' extra '>'
                . rtb
                . '</Border>'
        }
        this._aiRenderedMsgName := "AiReplyMsg_" this._AiNextLinkId()
        return '<Border ' ns ' Name="' this._aiRenderedMsgName '" Tag="AiMessageReady" Margin="0,0,0,13" Padding="2,0,0,0" Background="Transparent" HorizontalAlignment="Stretch">'
            . rtb
            . '</Border>'
    }

    OnAiUserMsgClick(name, *) {
        if (!this.HasProp("_aiUserExpanded") || Type(this._aiUserExpanded) != "Map")
            this._aiUserExpanded := Map()
        if (this._aiUserExpanded.Has(name) && this._aiUserExpanded[name])
            return
        this._aiUserExpanded[name] := true
        try this.ui.Update(name, "MaxHeight", "10000")
        try this.ui.Update(name, "Cursor", "Arrow")
        try this.ui.Update(name, "ToolTip", "")
        try this.ui.Update(name "_Body", "IsHitTestVisible", "True")
    }
