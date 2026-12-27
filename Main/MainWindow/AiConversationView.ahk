
    _BuildAiAssistPanel(vg, idx) {
        isTree := this.sidePanelMode == "逻辑树"
        treeVis := isTree ? "Visible" : "Collapsed"
        aiVis := isTree ? "Collapsed" : "Visible"
        ; 外框只占列宽；内层做成 L2 卡片块（Fluent 2 画布上的内容面），靠圆角/描边与中间区分。
        wrap := vg.Add("Grid").Name("AiWrap_" idx).Grid_Column(1)
            .Width(this.aiPanelW).MinWidth(this._AiPanelMinW()).MaxWidth(this._AiPanelMaxW())
            .Visibility(this.aiAssistOpen ? "Visible" : "Collapsed").Margin("0").Panel_ZIndex(1).ClipToBounds("True")
        panel := wrap.Add("Border").Name("AiInner_" idx).Margin("4,4,4,4").Padding("0")
            .HorizontalAlignment("Stretch").VerticalAlignment("Stretch")
            .Background("{DynamicResource ControlBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("1")
            .CornerRadius("{DynamicResource CardRadius}").ClipToBounds("True")
        ; 拖宽热区在卡片左侧空隙，不画列间粗线。
        wrap.Add("Border").Name("AiSplit_" idx)
            .HorizontalAlignment("Left").Width(this._AiPanelSplitW())
            .Background("Transparent").Cursor("SizeWE")
            .BorderThickness("0").BorderBrush("Transparent")
            .ToolTip(GetLang("拖拽调整宽度"))
        g := panel.Add("Grid")
        g.Rows("Auto", "*", "Auto")
        ; 页签+工具条收进弱标题条，与设置/左栏卡片头一致。
        headBd := g.Add("Border").Name("AiHeader_" idx).Grid_Row(0).Background("{DynamicResource FoldHeaderBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0,1")
            .CornerRadius("{DynamicResource CardHeaderRadius}")
        head := headBd.Add("Grid")
        head.Rows("32", "Auto")
        tabW := this._AiTabW()
        opt := head.Add("Grid").Grid_Row(0).Height(32).MinHeight(32)
        opt.Cols(tabW, "Auto", tabW, "*", "Auto")
        opt.Add("Button").Name("BtnSideModeAi_" idx).Grid_Column(0).Content(GetLang("若小兔"))
            .Style("{StaticResource RmtSideModeTab}").Width(tabW).Tag(isTree ? "first" : "sel-first")
        opt.Add("Rectangle").Grid_Column(1).Width(1).Fill("{DynamicResource ControlBorder}")
            .VerticalAlignment("Stretch").Margin("0,4,0,4").IsHitTestVisible("False")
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

        toolBar := head.Add("StackPanel").Name("SideToolBar_" idx).Grid_Row(1)
            .Orientation("Horizontal").Height(32).Margin("8,0,8,4").VerticalAlignment("Center")
            .Visibility(treeVis)
        this._AddSideToolBtn(toolBar, idx, "Record", Chr(0xE7C8), GetLang("指令录制"), true)
        this._AddSideToolSep(toolBar)
        this._AddSideToolBtn(toolBar, idx, "Debug", Chr(0xEBE8), GetLang("调试"), true)
        this._AddSideToolSep(toolBar)
        this._AddSideToolBtn(toolBar, idx, "Expand", Chr(0xE740), GetLang("全部展开"), false)
        this._AddSideToolBtn(toolBar, idx, "Collapse", Chr(0xE73F), GetLang("全部收起"), false)
        this._AddSideToolBtn(toolBar, idx, "Clear", Chr(0xE74D), GetLang("清空"), false)

        aiToolBar := head.Add("StackPanel").Name("SideAiToolBar_" idx).Grid_Row(1)
            .Orientation("Horizontal").Height(32).Margin("8,0,8,4").VerticalAlignment("Center")
            .Visibility(aiVis)
        this._AddSideToolBtn(aiToolBar, idx, "NewChat", Chr(0xE710), GetLang("新建对话"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "History", Chr(0xE81C), GetLang("对话记录"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "Validate", Chr(0xE9D9), GetLang("运行前校验"), false, "SideAiTool")
        this._AddSideToolBtn(aiToolBar, idx, "Settings", Chr(0xE713), GetLang("设置"), false, "SideAiTool")

        ; 兼容旧显隐逻辑：原先底部分割线控件名保留，默认折叠（标题条底边已承担分隔）。
        head.Add("Rectangle").Name("SideToolSplit_" idx).Height(0).Visibility("Collapsed")
        head.Add("Rectangle").Name("SideAiToolSplit_" idx).Height(0).Visibility("Collapsed")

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

        ; 滚动模板不绘制 Background；外层 Border 承接显隐，底色透到右侧内嵌卡片面。
        aiSurface := body.Add("Border").Name("SideAiSurface_" idx)
            .Background("Transparent")
            .SetProp("Visibility", "{Binding Visibility, ElementName=SideAiPane_" idx "}")
        aiSv := aiSurface.Add("ScrollViewer").Name("SideAiPane_" idx).Visibility(aiVis)
            .Background("Transparent")
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        history := aiSv.Add("StackPanel").Margin("12,12,12,8")
        history.Add("Button").Name("AiMore_" idx).Content(GetLang("加载更多消息"))
            .Visibility("Collapsed").HorizontalAlignment("Center").Margin("0,0,0,8").Padding("12,3")
        history.Add("ItemsControl").Name("SideAiMsgs_" idx).HorizontalContentAlignment("Stretch")
        lineH := this._AiInputLineH()
        textH := lineH - 12 + this._AiInputExtraLineH()
        maxH := lineH - 10 + (this._AiInputMaxLines() - 1) * this._AiInputExtraLineH()
        sendW := this._AiInputSendW()
        padL := AiSettingGui.ContentPadL
        r := this._AiInputRadius()
        foot := g.Add("Border").Name("SideAiFoot_" idx).Grid_Row(2).Padding("8,4,8,8").BorderThickness("0")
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
        attachments := box.Add("ScrollViewer").Name("AiAttachScroll_" idx).Grid_Row(0)
            .HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Disabled").Visibility("Collapsed")
        attachments.Add("StackPanel").Name("AiAttachBar_" idx).Orientation("Horizontal").Margin("0,6,4,4")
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
        if (isUser || StrLen(text) > 2048) {
            name := "AiCopyAll_" this._AiNextLinkId()
            if (!this.HasProp("_aiPendingCopyAll") || Type(this._aiPendingCopyAll) != "Array")
                this._aiPendingCopyAll := []
            if (!this.HasProp("_aiCopyAllText") || Type(this._aiCopyAllText) != "Map")
                this._aiCopyAllText := Map()
            this._aiPendingCopyAll.Push(name)
            extra := (isUser ? "" : extra) '<MenuItem Name="' name '" Header="' this._XmlEsc(GetLang("全部复制")) '"/>'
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
        ; Cursor 风格：单条助手欢迎，不做 A/B 对聊演示
        welcome := GetLang("我是 **若小兔**，可以解读、修改宏配置；完全访问时，也能直接操作电脑并核对结果。`n`n")
            . GetLang("试试：`n")
            . GetLang("- 描述你想做的操作，我给出可落地的改法`n")
            . GetLang("- 粘贴或拖入文件路径，一起分析配置`n")
        row := this._AiAddRow(t, Map())
        this._AiAppendMsg(t, false, welcome, row.host, true, 0, 0, row)
    }

    _AiNeedsPaging(text) {
        if (StrLen(text) > 6000)
            return true
        if (RegExMatch(text, "[`r\x{85}\x{2028}\x{2029}]"))
            text := this._AiNormalizeNewlines(text, false)
        StrReplace(text, "`n", "", , &breaks)
        StrReplace(text, "](", "", , &linkCount)
        return breaks >= 96 || linkCount > 24
    }

    ; 页分隔只用于显示，历史、复制全文和发送内容始终保留原文。
    _AiPages(text, isUser) {
        if (!this._AiNeedsPaging(text))
            return []
        ; 纯文本可连续阅读万字。表格、链接等富文本仍限制单页控件开销。
        limit := RegExMatch(text, "i)https?://|[\[|*\x60~_]") ? 6000 : 16000
        pages := [], page := "", fence := "", lines := 0, links := 0
        raw := this._AiNormalizeNewlines(text, false)
        tick := Chr(96) Chr(96) Chr(96)
        for line in StrSplit(raw, "`n") {
            marker := SubStr(Trim(line), 1, 3)
            count := 0
            StrReplace(line, "](", "", , &count)
            if (page != "" && (StrLen(page) + StrLen(line) > limit || lines >= 96 || links + count > 24)) {
                pages.Push(page)
                page := fence != "" ? fence "`n" : ""
                lines := 0, links := 0
            }
            if (!isUser && (marker == tick || marker == "~~~")) {
                if (fence == "")
                    fence := marker
                else if (fence == marker)
                    fence := ""
            }
            ; 单行长文本不切开代理对或本地附件链接。
            pos := 1
            while (StrLen(line) - pos + 1 > limit || count > 24) {
                end := Min(pos + limit, StrLen(line) + 1)
                if (end <= StrLen(line) && Ord(SubStr(line, end - 1, 2)) > 0xFFFF)
                    end--
                part := SubStr(line, pos, end - pos)
                ; 用户可在同一行连续粘贴多张图片，单页也只创建有限数量的卡片。
                if (count > 24) {
                    cursor := 1
                    loop 25 {
                        if (!RegExMatch(part, "!?\[[^\[\]]*\]\(", &link, cursor))
                            break
                        if (A_Index == 25) {
                            part := SubStr(part, 1, link.Pos - 1)
                            end := pos + StrLen(part)
                            break
                        }
                        cursor := link.Pos + link.Len
                    }
                }
                if (end > StrLen(line))
                    break
                open := InStr(part, "[", , -1)
                if (open && RegExMatch(SubStr(part, open), "^\[[^\]]*(?:\]\([^)]*)?$")) {
                    if (open > 1 && SubStr(part, open - 1, 1) == "!")
                        open--
                    if (open > 1)
                        end := pos + open - 1
                } else if (SubStr(line, end - 1, 2) == "![")
                    end--
                piece := SubStr(line, pos, end - pos)
                StrReplace(piece, "](", "", , &used)
                count -= used
                pages.Push(page piece)
                page := fence != "" ? fence "`n" : ""
                pos := end
            }
            page .= SubStr(line, pos) "`n"
            lines++, links += count
        }
        ; 最后一行恰好填满一页时，结尾的换行不能单独产生空白页。
        if (page != "" && page != "`n")
            pages.Push(SubStr(page, 1, -1))
        return pages.Length > 1 ? pages : []
    }

    _AiStartPages(t, isUser, text, host, pages, row, historyJob) {
        id := "AiStream_Pages_" this._AiNextLinkId()
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
        xaml := '<StackPanel ' ns '><StackPanel Orientation="Horizontal" Margin="0,4,0,6">'
            . '<Button Name="' id '_Prev" Content="‹" ToolTip="' this._XmlEsc(GetLang("上一页")) '" MinWidth="28" Padding="4,0"/>'
            . '<TextBlock Name="' id '_Count" VerticalAlignment="Center" Margin="8,0" Foreground="{DynamicResource TextSub}"/>'
            . '<Button Name="' id '_Next" Content="›" ToolTip="' this._XmlEsc(GetLang("下一页")) '" MinWidth="28" Padding="4,0"/>'
            . '<Button Name="' id '_Copy" Content="' this._XmlEsc(GetLang("全部复制")) '" Margin="8,0,0,0" Padding="8,0"/>'
            . '</StackPanel><Border Name="' id '"/></StackPanel>'
        this.ui.Update(host, "AddXamlItem", xaml)
        this._aiPagesByName[id] := {tab:t, pages:pages, user:isUser, index:0, original:text, bindings:[]}
        this._Bind(id "_Prev", "Click", ObjBindMethod(this, "OnAiPage", id, -1))
        this._Bind(id "_Next", "Click", ObjBindMethod(this, "OnAiPage", id, 1))
        this._Bind(id "_Copy", "Click", ObjBindMethod(this, "OnAiPage", id, 0))
        this._AiShowPage(id, 1, row, historyJob)
        return id
    }

    OnAiPage(id, delta, *) {
        this._AiShowPage(id, delta)
    }

    _AiShowPage(id, delta, row := 0, historyJob := 0) {
        if (!this._aiPagesByName.Has(id))
            return
        state := this._aiPagesByName[id]
        if (delta == 0) {
            A_Clipboard := state.user ? this._AiPlainAttachLabel(state.original) : state.original
            Toast.Success(GetLang("已复制"))
            return
        }
        index := state.index + delta
        if (index < 1 || index > state.pages.Length)
            return
        this._AiReleaseBindings(state.bindings)
        state.index := index
        this.ui.Update(id "_Prev", "IsEnabled", index > 1 ? "True" : "False")
        this.ui.Update(id "_Next", "IsEnabled", index < state.pages.Length ? "True" : "False")
        this.ui.Update(id "_Count", "Text", index " / " state.pages.Length)
        this._AiAppendMsg(state.tab, state.user, state.pages[index], id, false, state, 0, row, historyJob)
    }

    _AiReleaseBindings(names) {
        for name in names {
            if (this.ui.events.Has(name))
                this.ui.events.Delete(name)
            if (this.HasProp("_aiCopyAllText") && this._aiCopyAllText.Has(name))
                this._aiCopyAllText.Delete(name)
            if (this.HasProp("_aiUserExpanded") && this._aiUserExpanded.Has(name))
                this._aiUserExpanded.Delete(name)
        }
        names.Length := 0
    }

    _AiAppendMsg(t, isUser, text, host := "", follow := true, pageState := 0, streamState := 0, row := 0, historyJob := 0) {
        stick := false
        if (follow)
            try stick := this._AiIsStickBottom(t)
        ; 查询期间可能已切换会话，不能再对已移除的占位行写入或报错。
        if (IsObject(row) && !row.active)
            return
        if (host == "") {
            row := this._AiAddRow(t, Map("role", isUser ? "user" : "assistant", "content", text))
            host := row.host
        }
        if (!IsObject(pageState) && !IsObject(streamState)) {
            pages := this._AiPages(text, isUser)
            if (pages.Length) {
                row.page := this._AiStartPages(t, isUser, text, host, pages, row, historyJob)
                if (stick)
                    this._AiScrollToEndSoon(t)
                return
            }
        }
        this._aiPendingLinks := []
        this._aiPendingFileActs := []
        this._aiPendingCopyAll := []
        this._aiPendingUserCards := []
        rendered := false
        try {
            xaml := this._AiMsgXaml(isUser, text, pageState)
            rootName := this._aiRenderedMsgName
            this.ui.Update(host, "AddXamlItem", xaml)
            if (IsObject(historyJob)) {
                ; 密集附件会产生大量图片和菜单，让下一条留到下次调度。
                historyJob.heavy := this._aiPendingFileActs.Length >= 16
                historyJob.checks[rootName ">Tag"] := {row:row, page:pageState, host:host, text:text}
                rendered := true
            } else
                rendered := this.ui.Query(rootName ">Tag") == "AiMessageReady"
        }
        if (IsObject(row) && !row.active)
            return
        if (!rendered) {
            this._AiPlainFallback(host, text, row)
            return
        }
        bindings := IsObject(pageState) ? pageState.bindings
            : IsObject(streamState) ? streamState.bindings : row.bindings
        for names in [this._aiPendingLinks, this._aiPendingCopyAll, this._aiPendingUserCards]
            for name in names
                bindings.Push(name)
        for act in this._aiPendingFileActs
            bindings.Push(act.name)
        for name in this._aiPendingLinks
            this._Bind(name, "Click", ObjBindMethod(this, "OnAiNavClick", name))
        for act in this._aiPendingFileActs
            this._Bind(act.name, "Click", ObjBindMethod(this, "OnAiFileMenu", act))
        for name in this._aiPendingCopyAll {
            original := IsObject(pageState) ? pageState.original : text
            this._aiCopyAllText[name] := isUser ? this._AiPlainAttachLabel(original) : original
            this._Bind(name, "Click", ObjBindMethod(this, "OnAiCopyAll", name))
        }
        for name in this._aiPendingUserCards
            this._Bind(name, "MouseLeftButtonUp", ObjBindMethod(this, "OnAiUserMsgClick", name))
        if (stick)
            this._AiScrollToEndSoon(t)
    }

    _AiPlainFallback(host, text, row := 0) {
        rootName := "AiPlainMsg_" this._AiNextLinkId()
        plain := '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' rootName '" Tag="AiMessageReady" Margin="0,2,0,13" Padding="2">'
            . '<TextBlock Text="' this._AiXamlLiteral(text) '" TextWrapping="Wrap" Foreground="{DynamicResource TextMain}" FontSize="' this._AiChatBodyFontSize() '"/></Border>'
        rendered := false
        try {
            this.ui.Update(host, "AddXamlItem", plain)
            rendered := this.ui.Query(rootName ">Tag") == "AiMessageReady"
        }
        if (IsObject(row) && !row.active)
            return
        try RMTLogSys(RMT_LV_WARN, "AI", rendered ? "回复富文本显示失败，已使用纯文本显示。" : "回复显示失败，请从对话记录读取结果。")
        if (!rendered)
            Toast.Warning(GetLang("回复显示失败，请打开对话记录查看。"))
    }

    ; 已结束的段落只渲染一次；末尾纯文本持续追加，媒体不会在收尾时重建。
    _AiStreamBoundary(text, start := 1) {
        pos := start, fence := "", tick := Chr(96) Chr(96) Chr(96)
        while (end := InStr(text, "`n", , pos)) {
            line := SubStr(text, pos, end - pos)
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
                    && RegExMatch(line, "!?\[[^\[\]\r\n]*\]\(([^)\r\n]+)\)", &m) && this._AiLocalMediaPath(m[1]) != "")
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
        if (IsObject(stream) && stream.text == partial && !stream.backlog)
            return
        stick := this._AiIsStickBottom(t)
        if (this.closed || !this._AiIsBusy(t) || this._AiCancelRequested(t))
            return
        if (!IsObject(stream)) {
            name := "AiStream_" this._AiNextLinkId()
            stream := {host: name, panel: name "_Parts", text: "", committed: 0, tailText: "", backlog: false, paged: false, parts: 0, bindings: []}
            stream.row := this._AiAddRow(t, Map("role", "assistant"))
            this.ui.Update(stream.row.host, "AddXamlItem", '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Name="' name '"><StackPanel Name="' stream.panel '"/></Border>')
            this._aiStream[t] := stream
            this._AiNewStreamTail(stream)
        }
        if (SubStr(partial, 1, stream.committed) != SubStr(stream.text, 1, stream.committed)) {
            ; 模型回退已定稿部分时重置整条；正常追加不会进入这里。
            this._AiReleaseBindings(stream.bindings)
            this.ui.Update(stream.panel, "ClearItems", "")
            stream.committed := 0, stream.parts := 0, stream.paged := false
            this._AiNewStreamTail(stream)
        }
        ; 超长流只更新尾部预览，不让 TextBox 随每个 token 重排数万字。
        if (stream.paged || stream.parts >= 24 || this._AiNeedsPaging(partial)) {
            stream.paged := true, stream.backlog := false, stream.text := partial
            ; 控制长流重排频率，最终回复由 _AiCommitReply 无损覆盖。
            if (stream.HasOwnProp("previewAt") && A_TickCount - stream.previewAt < 120) {
                stream.backlog := true
                return
            }
            stream.previewAt := A_TickCount
            start := Max(stream.committed + 1, StrLen(partial) - 1599)
            if (start > stream.committed + 1 && Ord(SubStr(partial, start - 1, 2)) > 0xFFFF)
                start++
            this.ui.Update(stream.body, "Text", (start > stream.committed + 1 ? "…" : "") SubStr(partial, start))
            if (stick)
                this._AiScrollToEndSoon(t)
            return
        }
        started := A_TickCount
        loop 2 {
            boundary := this._AiStreamBoundary(partial, stream.committed + 1)
            stream.backlog := !!boundary
            if (!boundary)
                break
            piece := SubStr(partial, stream.committed + 1, boundary - stream.committed)
            if (Trim(piece) != "")
                this._AiAppendMsg(t, false, piece, stream.tail, false, 0, stream)
            else
                this.ui.Update(stream.tail, "Visibility", "Collapsed")
            if (!this._aiStream.Has(t) || this._aiStream[t] != stream)
                return
            stream.committed := boundary, stream.parts++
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
        if (IsObject(stream))
            stream.row.msg["content"] := text
        replace := IsObject(stream) && (stream.paged || this._AiNeedsPaging(text)
            || SubStr(text, 1, stream.committed) != SubStr(stream.text, 1, stream.committed))
        ; 回退或合并回复时，旧的图片菜单和导航链接已经离开可视树。
        if (replace)
            this._AiReleaseBindings(stream.bindings)
        else if (IsObject(stream)) {
            for name in stream.bindings
                stream.row.bindings.Push(name)
        }
        if (replace) {
            ; 收尾时把分散的长回复合并为完整页面，翻页和复制均覆盖全文。
            this._AiAppendMsg(t, false, text, stream.host, true, 0, 0, stream.row)
        } else if (IsObject(stream) && text == Trim(stream.text) && Trim(SubStr(stream.text, stream.committed + 1)) == "") {
            ; 接口收尾会 Trim 正文，末尾空行被移除不应重建已定稿媒体。
            this.ui.Update(stream.tail, "Visibility", "Collapsed")
        } else if (IsObject(stream)) {
            tail := SubStr(text, stream.committed + 1)
            if (Trim(tail) != "")
                this._AiAppendMsg(t, false, tail, stream.tail, true, 0, 0, stream.row)
            else
                this.ui.Update(stream.tail, "Visibility", "Collapsed")
        } else
            this._AiAppendMsg(t, false, text)
        if (this.HasProp("_aiStream") && Type(this._aiStream) == "Map" && this._aiStream.Has(t))
            this._aiStream.Delete(t)
    }

    ; Cursor 风格回合：用户有边框卡片；助手正文铺开。不再标「你 / 助手」。
    _AiMsgXaml(isUser, text, pageState := 0) {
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
            clip := !IsObject(pageState) && !this._aiMsgFilePaths.Length && this._AiUserNeedsClip(text)
            if (clip) {
                rtbHit := ' IsHitTestVisible="False"'
                if (!this.HasProp("_aiPendingUserCards") || Type(this._aiPendingUserCards) != "Array")
                    this._aiPendingUserCards := []
                this._aiPendingUserCards.Push(card)
            }
        }
        ; 动态 XAML 在部分 WPF 环境无法解析 RichTextBox 的 IsReadOnly 特性。
        rtb := '<RichTextBox' rtbName ' Style="{DynamicResource RmtAiMsgBox}"'
            . rtbHit
            . ' FontSize="' fs '" FontFamily="' ff '" Foreground="' fg '">'
            . this._AiMsgContextMenuXaml(isUser, IsObject(pageState) ? pageState.original : text)
            . '<FlowDocument PagePadding="0" TextAlignment="Left" FontSize="' fs '" FontFamily="' ff '">'
            . body
            . '</FlowDocument></RichTextBox>'
        if (isUser) {
            pad := AiSettingGui.ContentPadL
            r := this._AiInputRadius()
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
        try this.ui.Update(name, "MaxHeight", "Infinity")
        try this.ui.Update(name, "Cursor", "Arrow")
        try this.ui.Update(name, "ToolTip", "")
        try this.ui.Update(name "_Body", "IsHitTestVisible", "True")
    }
