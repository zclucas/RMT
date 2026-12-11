#Requires AutoHotkey v2.0

class ToolFileGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false
    treeNodes := Map()
    treePaths := Map()
    treeSeq := 0
    treeRoot := ""
    treeFiltered := false
    plan := []
    snapshot := ""
    search := ""
    searchTimer := 0
    searchFiles := []
    searchSignature := ""
    searchReady := false
    independentAuto := false

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        this.instance := inst := ToolFileGui()
        inst.Show()
    }

    Show() {
        this.closed := false
        MonitorGetWorkArea(, &waL, &waT, &waR, &waB)
        dpiScale := A_ScreenDPI / 96
        maxWidth := Max(1, Min(1400, Floor((waR - waL) / dpiScale - 40)))
        maxHeight := Max(1, Floor((waB - waT) / dpiScale - 20))
        winWidth := Min(1000, maxWidth), winHeight := Min(620, maxHeight)
        this.ui := XamlWin.Create(GetLang("文件管理"), this.BuildContent(), winWidth, winHeight)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="' winWidth '" Height="' winHeight '"',
            'Width="' winWidth '" Height="' winHeight '" MinWidth="' Min(720, maxWidth) '" MaxWidth="' maxWidth
            . '" MinHeight="' Min(480, maxHeight) '" MaxHeight="' maxHeight '"')
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        for spec in [["FileFolder", "Folder"], ["FileLoad", "Load"],
            ["FileDelete", "Delete"], ["FilePreview", "Preview"], ["FileRename", "Rename"],
            ["FileSearch", "StartSearch"], ["FileSearchStop", "StopSearch"],
            ["FileRenameToggle", "ToggleRename"], ["FileSearchMode", "ToggleRegex"],
            ["FileIndependent", "ToggleIndependent"]]
            this.ui.OnEvent(spec[1], "Click", ObjBindMethod(this, spec[2]))
        this.ui.OnEvent("FileItems", "SelectedItemChanged", ObjBindMethod(this, "SelectItem"))
        this.ui.OnEvent("FileMode", "SelectionChanged", ObjBindMethod(this, "ModeChanged"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        outer := XAML_Generator("Grid").Margin(14)
        scroll := outer.Add("ScrollViewer").Name("FileScroll").VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
        body := scroll.Add("Grid").MinHeight("{Binding ViewportHeight, ElementName=FileScroll}")
        rows := body.Add("Grid.RowDefinitions")
        for i in [1, 2, 3, 4, 5, 6] {
            rowDef := rows.Add("RowDefinition").Height(i == 3 ? "1.5*" : i == 5 ? "*" : "Auto")
            if (i == 3)
                rowDef.MaxHeight(408)
            else if (i == 5) {
                style := rowDef.Add("RowDefinition.Style").Add("Style").TargetType("RowDefinition")
                style.Add("Setter").Property("MaxHeight").Value(248)
                style.Add("Style.Triggers").Add("DataTrigger")
                    .SetMarkup("Binding", "{Binding Visibility, ElementName=FileRenameFields}").Value("Collapsed")
                    .Add("Setter").Property("MaxHeight").Value(0)
            }
        }
        row := CmdEditorForm.Row(body, "加载路径").Grid_Row(0)
        directory := row.Add("Grid").Grid_Column(1).Cols("*", "Auto", "Auto")
        CmdEditorForm.TextBox(directory, "FileDir").Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("可粘贴长路径、保留名称及末尾带点或空格的路径。"))
        CmdEditorForm.IconButton(directory, "FileLoad", 0xE72C, "刷新目录").Grid_Column(1)
            .Height(28).MinHeight(28).Margin("4,0,0,0").SetProp("AutomationProperties.Name", GetLang("刷新目录"))
        directory.Add("Button").Grid_Column(2).Name("FileFolder").Content(GetLang("选择目录"))
            .MinWidth(100).Height(28).Margin("8,0,0,0")
        searchGroup := body.Add("Grid").Grid_Row(1).Rows("Auto", "Auto", "Auto")
        searchBar := searchGroup.Add("Grid")
        row := CmdEditorForm.Row(searchBar, "关键词")
        searchBorder := row.Add("Border").Grid_Column(1).Height(28).Padding("1.5,0,1,0").SnapsToDevicePixels("True")
        searchStyle := searchBorder.Add("Border.Style").Add("Style").TargetType("Border")
        searchStyle.Add("Setter").Property("Background").Value("{DynamicResource InputBg}")
        searchStyle.Add("Setter").Property("BorderBrush").Value("{DynamicResource InputStroke}")
        searchStyle.Add("Setter").Property("BorderThickness").Value(1)
        searchStyle.Add("Setter").Property("CornerRadius").Value("{DynamicResource ControlRadius}")
        focus := searchStyle.Add("Style.Triggers").Add("Trigger").Property("IsKeyboardFocusWithin").Value("True")
        focus.Add("Setter").Property("BorderBrush").Value("{DynamicResource FocusVisualBrush}")
        focus.Add("Setter").Property("BorderThickness").Value(2)
        input := searchBorder.Add("Grid").Cols("*", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "Auto")
        input.InjectResources(XamlStateButtonStyle("FileSearchSwitch", "ToggleButton"))
        CmdEditorForm.TextBox(input, "FileSearchQuery", 26).Style("{StaticResource RmtSingleLineTextBox}")
            .BorderThickness(0).Background("Transparent").Padding(0).FocusVisualStyle("{x:Null}")
            .SetProp("AutomationProperties.Name", GetLang("关键词"))
            .ToolTip(GetLang("模糊匹配不区分大小写，空格分隔多个关键词；留空匹配全部。正则可用 i) 忽略大小写。"))
        input.Add("ToggleButton").Grid_Column(1).Name("FileSearchMode").IsChecked("False")
            .Content(".*").FontFamily("Consolas").FontSize(14).FontWeight("Bold")
            .Width(24).Height(24).MinHeight(24).Padding(0).BorderThickness(0).Cursor("Hand").VerticalAlignment("Center")
            .Style("{StaticResource FileSearchSwitch}").ToolTip(GetLang("正则匹配"))
            .SetProp("AutomationProperties.Name", GetLang("正则匹配"))
        extHost := input.Add("Grid").Grid_Column(2).Width(24).Height(24)
        extHost.Add("ToggleButton").Name("FileExtToggle").IsChecked("False").Content(Chr(0xE71C))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(24).Height(24).MinHeight(24).Padding(0).BorderThickness(0).Cursor("Hand")
            .Style("{StaticResource FileSearchSwitch}").ToolTip(GetLang("后缀筛选"))
            .SetProp("AutomationProperties.Name", GetLang("后缀筛选"))
        marker := extHost.Add("Ellipse").Width(5).Height(5).HorizontalAlignment("Right").VerticalAlignment("Bottom")
            .Fill("{DynamicResource Accent}").IsHitTestVisible("False")
        markerStyle := marker.Add("Ellipse.Style").Add("Style").TargetType("Ellipse")
        markerStyle.Add("Style.Triggers").Add("DataTrigger")
            .SetMarkup("Binding", "{Binding Text, ElementName=FileSearchExt}").Value("")
            .Add("Setter").Property("Visibility").Value("Collapsed")
        popup := extHost.Add("Popup").Placement("Bottom").StaysOpen("False").AllowsTransparency("True")
            .SetMarkup("PlacementTarget", "{Binding ElementName=FileExtToggle}")
            .SetMarkup("IsOpen", "{Binding IsChecked, ElementName=FileExtToggle, Mode=TwoWay}")
        popupBody := popup.Add("Border").Padding(8).Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).CornerRadius(4)
        row := CmdEditorForm.Row(popupBody, "后缀筛选").MinWidth(320)
        CmdEditorForm.TextBox(row, "FileSearchExt").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("例如 txt;pdf;png，也支持 .txt、*.txt；留空不限后缀。"))
        input.Add("ToggleButton").Grid_Column(3).Name("FileSearchRecursive").IsChecked("True").Content(Chr(0xED41))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12).Width(24).Height(24).MinHeight(24)
            .Padding(0).BorderThickness(0).Cursor("Hand").Style("{StaticResource FileSearchSwitch}")
            .ToolTip(GetLang("包含子目录")).SetProp("AutomationProperties.Name", GetLang("包含子目录"))
        input.Add("ToggleButton").Grid_Column(4).Name("FileSearchFolders").IsChecked("False").Content(Chr(0xE8B7))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12).Width(24).Height(24).MinHeight(24)
            .Padding(0).BorderThickness(0).Cursor("Hand").Style("{StaticResource FileSearchSwitch}")
            .ToolTip(GetLang("包含文件夹")).SetProp("AutomationProperties.Name", GetLang("包含文件夹"))
        combo := CmdEditorForm.Combo(input, "FileSearchScope").Grid_Column(5).SelectedIndex(0)
            .MinWidth(110).Height(24).MinHeight(24).ToolTip(GetLang("查找范围"))
            .SetProp("AutomationProperties.Name", GetLang("查找范围"))
        for text in GetLangArr(["文件名", "完整路径", "文件内容"])
            combo.Add("ComboBoxItem").Content(text)
        combo.ToolTip(GetLang("文件内容支持 UTF-8、带 BOM 的 UTF-16 文本；跳过二进制及超过 8 MB 的文件。"))
        searchAction := input.Add("Grid").Grid_Column(6)
        CmdEditorForm.IconButton(searchAction, "FileSearch", 0xE721, "查找文件").Width(24).Height(24).MinHeight(24)
            .BorderThickness(0).Background("Transparent")
            .SetProp("AutomationProperties.Name", GetLang("查找文件"))
        CmdEditorForm.IconButton(searchAction, "FileSearchStop", 0xE71A, "停止").Width(24).Height(24).MinHeight(24)
            .BorderThickness(0).Background("Transparent")
            .Visibility("Collapsed").SetProp("AutomationProperties.Name", GetLang("停止"))
        renameToggle := input.Add("ToggleButton").Grid_Column(7).Name("FileRenameToggle").IsChecked("False")
            .Content(Chr(0xE76C)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .Width(24).Height(24).MinHeight(24).Padding(0).BorderThickness(0).Background("Transparent").Cursor("Hand").VerticalAlignment("Center")
            .ToolTip(GetLang("批量重命名")).SetProp("AutomationProperties.Name", GetLang("批量重命名"))
        renameToggle.InjectResources(StrReplace(XamlFluentButtonStyle(), 'TargetType="Button"', 'TargetType="ToggleButton"'))
        settings := searchGroup.Add("Grid").Grid_Row(1).Name("FileRenameFields").Visibility("Collapsed")
        row := CmdEditorForm.Row(settings, "替换")
        replaceBorder := row.Add("Border").Grid_Column(1).Height(28).Padding("1.5,0,1,0")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .CornerRadius("{DynamicResource ControlRadius}")
        replaceInput := replaceBorder.Add("Grid").Cols("Auto", "*", "Auto", "Auto", "Auto")
        replaceInput.InjectResources(XamlStateButtonStyle("FileReplaceSwitch", "ToggleButton"))
        findHost := replaceInput.Add("Grid").Name("FileFindRow").Visibility("Collapsed").MinWidth(140).Width(180).Margin("0,0,4,0")
        CmdEditorForm.TextBox(findHost, "FileFind", 26).Style("{StaticResource RmtSingleLineTextBox}")
            .SetProp("AutomationProperties.Name", GetLang("文件名查找"))
            .ToolTip(GetLang("仅匹配文件名，不含扩展名。"))
        CmdEditorForm.TextBox(replaceInput, "FileReplace", 26).Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .BorderThickness(0).Background("Transparent").Padding(0)
            .SetProp("AutomationProperties.Name", GetLang("替换"))
            .ToolTip(GetLang("替换后的文本；自增编号时作为名称前缀。保留扩展名。"))
        independent := replaceInput.Add("ToggleButton").Grid_Column(2).Name("FileIndependent")
            .Width(24).Height(24).MinHeight(24)
            .Padding(0).BorderThickness(0).Style("{StaticResource FileReplaceSwitch}")
            .ToolTip(GetLang("使用独立的文件名查找条件。")).SetProp("AutomationProperties.Name", GetLang("独立查找"))
        independentIcon := independent.Add("Grid").Width(14).Height(14).IsHitTestVisible("False")
        independentIcon.Add("TextBlock").Text(Chr(0xE71B)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(12).HorizontalAlignment("Center").VerticalAlignment("Center")
        independentIcon.Add("Path").Data("M 2,2 L 12,12").StrokeThickness(1.3)
            .SetMarkup("Stroke", "{Binding Foreground, RelativeSource={RelativeSource AncestorType=ToggleButton}}")
        combo := CmdEditorForm.Combo(replaceInput, "FileMode").Grid_Column(3).SelectedIndex(0).Width(58).Height(24).MinHeight(24)
            .ToolTip(GetLang("方式")).SetProp("AutomationProperties.Name", GetLang("方式"))
        for index, key in ["文本替换", "正则替换", "自增编号"]
            combo.Add("ComboBoxItem").Content(["Aa", ".*", "#"][index]).ToolTip(GetLang(key))
                .SetProp("AutomationProperties.Name", GetLang(key))
        seqHost := replaceInput.Add("Grid").Grid_Column(4).Name("FileStartRow").Visibility("Collapsed").Width(24).Height(24)
        seqHost.Add("ToggleButton").Name("FileSequenceToggle").Content("#").Width(24).Height(24).MinHeight(24)
            .Padding(0).BorderThickness(0).Style("{StaticResource FileReplaceSwitch}")
            .ToolTip(GetLang("起始序号")).SetProp("AutomationProperties.Name", GetLang("起始序号"))
        popup := seqHost.Add("Popup").Placement("Bottom").StaysOpen("False").AllowsTransparency("True")
            .SetMarkup("PlacementTarget", "{Binding ElementName=FileSequenceToggle}")
            .SetMarkup("IsOpen", "{Binding IsChecked, ElementName=FileSequenceToggle, Mode=TwoWay}")
        seqPanel := popup.Add("Border").Padding(8).Background("{DynamicResource BgColor}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).CornerRadius(4)
            .Add("StackPanel").MinWidth(260)
        row := CmdEditorForm.Row(seqPanel, "起始序号")
        CmdEditorForm.TextBox(row, "FileStart").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text("1")
        row := CmdEditorForm.Row(seqPanel, "序号位数")
        CmdEditorForm.TextBox(row, "FileDigits").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text("3")
        searchGroup.Add("TextBlock").Grid_Row(2).Name("FileSearchStatus").Visibility("Collapsed")
            .TextWrapping("Wrap").Margin("0,4,0,0").Foreground("{DynamicResource TextSub}")
        body.Add("TreeView").Grid_Row(2).Name("FileItems").MinHeight(140).MaxHeight(400).Margin("0,4")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .ScrollViewer_VerticalScrollBarVisibility("Auto")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto")
        row := CmdEditorForm.Row(body, "选中路径").Grid_Row(3)
        target := row.Add("Grid").Grid_Column(1).Cols("*", "Auto")
        CmdEditorForm.TextBox(target, "FileTarget").Style("{StaticResource RmtSingleLineTextBox}").IsReadOnly("True")
        deleteBtn := target.Add("Button").Grid_Column(1).Name("FileDelete").Content(GetLang("永久删除"))
            .MinWidth(110).Height(28).Margin("8,0,0,0").Foreground("{DynamicResource ErrorColor}")
            .ToolTip(GetLang("永久删除此路径及其全部内容？不会移入回收站。"))
        dangerStyle := StrReplace(XamlFluentButtonStyle(), "{DynamicResource MainButtonHoverBg}", "{DynamicResource MainDangerHoverBg}")
        dangerStyle := StrReplace(dangerStyle, "{DynamicResource MainButtonPressBg}", "{DynamicResource MainDangerPressBg}")
        deleteBtn.InjectResources(StrReplace(dangerStyle, "{DynamicResource Accent}", "{DynamicResource ErrorColor}"))
        body.Add("TextBox").Grid_Row(4).Name("FileResult").IsReadOnly("True").AcceptsReturn("True").MinHeight(90).MaxHeight(240).Margin("0,4")
            .Style("{StaticResource RmtMultiLineTextBox}").ScrollViewer_VerticalScrollBarVisibility("Auto")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto").TextWrapping("NoWrap")
            .SetMarkup("Visibility", "{Binding Visibility, ElementName=FileRenameFields}")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        actions := body.Add("Grid").Grid_Row(5).Cols("*", "Auto", "Auto").Margin("0,4")
            .SetMarkup("Visibility", "{Binding Visibility, ElementName=FileRenameFields}")
        actions.Add("TextBlock").Text(GetLang("默认使用搜索词，仅处理搜索结果中的文件。"))
            .Foreground("{DynamicResource TextSub}").TextWrapping("Wrap").VerticalAlignment("Center").Margin("0,0,8,0")
        actions.Add("Button").Grid_Column(1).Name("FilePreview").Content(GetLang("预览重命名")).MinWidth(120).Height(28).Margin("0,0,8,0")
        actions.Add("Button").Grid_Column(2).Name("FileRename").Content(GetLang("执行重命名")).MinWidth(120).Height(28)
        body.InjectResources(XamlFluentButtonStyle())
        return outer
    }

    Folder(*) {
        if (this.busy)
            return
        path := DirSelect(, 0, GetLang("选择目录"))
        if (path != "") {
            this.ui.Update("FileDir", "Text", path)
            this.Load()
        }
    }

    Load(*) {
        if (this.busy)
            return
        try {
            dir := RmtFileTools.Path(this.ui.Query("FileDir"))
            attr := RmtFileTools.Attr(dir)
            if (attr == 0xFFFFFFFF || !(attr & 16) || (attr & 0x400))
                throw Error(GetLang("目录不可访问或为链接目录"))
            entries := RmtFileTools.Entries(dir)
            this.plan := [], this.snapshot := ""
            this.ui.Update("FileSearchStatus", "Text", "")
            this.ui.Update("FileSearchStatus", "Visibility", "Collapsed")
            this.ui.Update("FileResult", "Text", "")
            this.ResetTree(dir, false)
            this.PopulateTree(this.treePaths[RTrim(dir, "\")], entries)
        } catch as err
            this.Error(err)
    }

    ResetTree(dir, filtered) {
        this.InvalidateSearch()
        for id in this.treeNodes {
            if (this.ui.events.Has(id))
                this.ui.events.Delete(id)
        }
        this.treeNodes := Map(), this.treePaths := Map()
        this.treePaths.CaseSense := "Off"
        this.treeRoot := dir, this.treeFiltered := filtered
        this.ui.Update("FileItems", "ClearItems", "")
        this.ui.Update("FileTarget", "Text", "")
        root := this.NewTreeNode("FileItems", {name:RmtFileTools.Display(dir), path:dir, attr:16}, true)
        root.loaded := true
        this.ui.Update(root.parent, "AddXamlItem", root.xml)
    }

    NewTreeNode(parent, entry, expanded := false) {
        this.treeSeq += 1
        id := "FileTreeNode_" this.treeSeq
        isDir := !!(entry.attr & 16)
        canExpand := isDir && !(entry.attr & 0x400) && !this.treeFiltered && !expanded
        item := XAML_Generator("TreeViewItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
            .Name(id).Tag(RmtFileTools.Display(entry.path)).IsExpanded(expanded ? "True" : "False")
        header := item.Add("TreeViewItem.Header").Add("StackPanel").Orientation("Horizontal")
        header.Add("TextBlock").Text(Chr(isDir ? 0xE8B7 : 0xE8A5))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Margin("0,0,6,0").VerticalAlignment("Center")
        header.Add("TextBlock").Text(entry.name).VerticalAlignment("Center")
        if (canExpand)
            item.Add("TreeViewItem").IsEnabled("False")
        node := {id:id, parent:parent, path:entry.path, loaded:!canExpand, watch:canExpand, xml:item.ToString()}
        this.treeNodes[id] := node
        this.treePaths[RTrim(entry.path, "\")] := node
        return node
    }

    SendTreeNodes(nodes) {
        updates := [], watched := [], bytes := 0
        for node in nodes {
            size := StrPut(node.xml, "UTF-8") + StrPut(node.parent, "UTF-8") + 32
            if (updates.Length && (updates.Length >= 48 || bytes + size > 36000)) {
                this.CommitTreeNodes(updates, watched)
                updates := [], watched := [], bytes := 0
            }
            updates.Push({ControlName:node.parent, PropertyName:"AddXamlItem", Value:node.xml})
            bytes += size
            if (node.watch)
                watched.Push(node.id)
        }
        if (updates.Length)
            this.CommitTreeNodes(updates, watched)
    }

    CommitTreeNodes(updates, watched) {
        this.ui.BatchUpdate(updates)
        for id in watched
            this.ui.OnEvent(id, "Expanded", ObjBindMethod(this, "ExpandTreeNode", id))
    }

    PopulateTree(parent, entries) {
        nodes := []
        for entry in entries
            nodes.Push(this.NewTreeNode(parent.id, entry))
        this.ui.Update(parent.id, "ClearItems", "")
        this.SendTreeNodes(nodes)
        parent.loaded := true
    }

    ExpandTreeNode(id, *) {
        if (this.closed || this.busy || this.treeFiltered || !this.treeNodes.Has(id))
            return
        node := this.treeNodes[id]
        if (node.loaded || this.ui.Query(id ">IsExpanded") != "True")
            return
        try {
            attr := RmtFileTools.Attr(node.path)
            if (attr == 0xFFFFFFFF || !(attr & 16) || (attr & 0x400))
                throw Error(GetLang("目录不可访问或为链接目录"))
            this.PopulateTree(node, RmtFileTools.Entries(node.path))
        } catch as err
            this.Error(err)
    }

    AddSearchTreeEntry(entry, nodes) {
        root := RTrim(this.treeRoot, "\")
        prefix := root "\"
        if (InStr(entry.path, prefix, false) != 1)
            throw Error(GetLang("目录不可访问或为链接目录"))
        parts := StrSplit(SubStr(entry.path, StrLen(prefix) + 1), "\")
        parent := this.treePaths[root], path := root
        for index, name in parts {
            path .= "\" name
            if (this.treePaths.Has(path)) {
                parent := this.treePaths[path]
                continue
            }
            attr := index == parts.Length ? entry.attr : 16
            node := this.NewTreeNode(parent.id, {name:name, path:path, attr:attr}, !!(attr & 16))
            nodes.Push(node)
            parent := node
        }
    }

    ToggleRename(*) {
        if (this.closed)
            return
        open := this.ui.Query("FileRenameToggle>IsChecked")
        open := open == "True" || open == "1"
        this.ui.Update("FileRenameFields", "Visibility", open ? "Visible" : "Collapsed")
        this.ui.Update("FileRenameToggle", "Content", Chr(open ? 0xE70D : 0xE76C))
    }

    Checked(name) {
        value := this.ui.Query(name ">IsChecked")
        return value == "True" || value == "1"
    }

    ToggleRegex(*) {
        if (this.closed)
            return
        if (!this.Checked("FileIndependent") && this.ui.Query("FileMode>SelectedIndex") != "2")
            this.ui.Update("FileMode", "SelectedIndex", this.Checked("FileSearchMode") ? "1" : "0")
    }

    ToggleIndependent(*) {
        if (this.closed)
            return
        this.independentAuto := false
        independent := this.Checked("FileIndependent")
        sequence := this.ui.Query("FileMode>SelectedIndex") == "2"
        this.ui.Update("FileFindRow", "Visibility", independent && !sequence ? "Visible" : "Collapsed")
        if (!independent && !sequence)
            this.ui.Update("FileMode", "SelectedIndex", this.Checked("FileSearchMode") ? "1" : "0")
        this.plan := [], this.snapshot := ""
    }

    StartSearch(*) {
        if (this.busy || this.closed)
            return
        try {
            values := this.SearchOptions(), dir := RmtFileTools.Path(values[1])
            regex := values[4] == "True" || values[4] == "1"
            scan := RmtFileSearch(dir, values[2], values[3], regex ? 1 : 0, Integer(values[5]),
                values[6] == "True" || values[6] == "1", values[7] == "True" || values[7] == "1")
            this.ResetTree(dir, true)
            if (!this.CanReuseSearch(values) && !this.Checked("FileIndependent")) {
                this.ui.Update("FileIndependent", "IsChecked", "True")
                if (this.ui.Query("FileMode>SelectedIndex") != "2")
                    this.ui.Update("FileFindRow", "Visibility", "Visible")
                this.independentAuto := true
            } else if (this.CanReuseSearch(values) && this.independentAuto && this.ui.Query("FileFind") == "") {
                this.ui.Update("FileIndependent", "IsChecked", "False")
                this.ui.Update("FileFindRow", "Visibility", "Collapsed")
                if (this.ui.Query("FileMode>SelectedIndex") != "2")
                    this.ui.Update("FileMode", "SelectedIndex", regex ? "1" : "0")
                this.independentAuto := false
            }
            this.searchSignature := this.Signature(values)
            this.search := scan, this.busy := true
            this.plan := [], this.snapshot := ""
            this.ui.Update("FileResult", "Text", "")
            this.ui.Update("FileSearch", "Visibility", "Collapsed")
            this.ui.Update("FileSearchStop", "Visibility", "Visible")
            this.ui.Update("FileSearchStatus", "Text", GetLang("正在查找…"))
            this.ui.Update("FileSearchStatus", "Visibility", "Visible")
            this.searchTimer := ObjBindMethod(this, "SearchTick")
            SetTimer(this.searchTimer, 20)
        } catch as error {
            this.StopSearch()
            this.Error(error)
        }
    }

    SearchTick(*) {
        if (this.closed || !IsObject(this.search)) {
            this.StopSearch()
            return
        }
        try {
            scan := this.search
            nodes := []
            for entry in scan.Step(64) {
                this.AddSearchTreeEntry(entry, nodes)
                if (!(entry.attr & 16))
                    this.searchFiles.Push(entry)
            }
            this.SendTreeNodes(nodes)
            this.ui.Update("FileSearchStatus", "Text", Format(GetLang("已扫描 {} 项，匹配 {} 项，跳过 {} 项。"), scan.scanned, scan.matched, scan.skipped))
            if (scan.done) {
                this.searchReady := !scan.limited
                suffix := scan.limited ? GetLang("结果已达 10000 项，请缩小范围后重查。") : GetLang("查找完成")
                this.ui.Update("FileSearchStatus", "Text", Format(GetLang("已扫描 {} 项，匹配 {} 项，跳过 {} 项。"), scan.scanned, scan.matched, scan.skipped) " " suffix)
                this.EndSearch()
            }
        } catch as error {
            this.InvalidateSearch()
            this.EndSearch()
            this.Error(error)
        }
    }

    EndSearch() {
        if (this.searchTimer)
            SetTimer(this.searchTimer, 0)
        this.searchTimer := 0
        if (IsObject(this.search))
            this.search.Close()
        this.search := "", this.busy := false
        if (!this.closed) {
            this.ui.Update("FileSearchStop", "Visibility", "Collapsed")
            this.ui.Update("FileSearch", "Visibility", "Visible")
        }
    }

    StopSearch(*) {
        if (!IsObject(this.search))
            return
        if (!this.closed)
            this.ui.Update("FileSearchStatus", "Text", GetLang("已取消"))
        this.InvalidateSearch()
        this.EndSearch()
    }

    SelectItem(*) {
        if (this.closed || (this.busy && !IsObject(this.search)))
            return
        this.ui.Update("FileTarget", "Text", this.ui.Query("FileItems"))
    }

    ModeChanged(*) {
        if (this.closed)
            return
        sequence := this.ui.Query("FileMode>SelectedIndex") == "2"
        this.ui.Update("FileIndependent", "Visibility", sequence ? "Collapsed" : "Visible")
        this.ui.Update("FileFindRow", "Visibility", !sequence && this.Checked("FileIndependent") ? "Visible" : "Collapsed")
        this.ui.Update("FileStartRow", "Visibility", sequence ? "Visible" : "Collapsed")
        this.plan := [], this.snapshot := ""
    }

    AskClose(path, processes) {
        text := RmtFileTools.Display(path) "`n"
        for process in processes {
            text .= "`n" process.name " (PID " process.pid ")"
            if (process.pid == DllCall("GetCurrentProcessId") || process.pid <= 4 || process.type > 2)
                throw Error(GetLang("不能关闭系统服务、资源管理器或当前程序") "`n" text)
        }
        return !this.closed && RmtDialog.Confirm(GetLang("文件被以下进程占用，是否结束进程后删除？未保存内容会丢失。") "`n" text,
            GetLang("文件管理"), this.ui.wpfHwnd)
    }

    Delete(*) {
        if (this.busy)
            return
        this.busy := true
        try {
            path := RmtFileTools.Path(this.ui.Query("FileItems"))
            RmtFileTools.Guard(path)
            if (!this.treePaths.Has(RTrim(path, "\")))
                throw Error(GetLang("所选项目已失效，请刷新目录。"))
            if (!RmtDialog.Confirm(GetLang("永久删除此路径及其全部内容？不会移入回收站。") "`n" RmtFileTools.Display(path), GetLang("文件管理"), this.ui.wpfHwnd))
                return
            this.plan := [], this.snapshot := ""
            this.ui.Update("FileResult", "Text", "")
            this.InvalidateSearch()
            RmtFileTools.Remove(path, ObjBindMethod(this, "AskClose"))
            if (!this.closed) {
                this.RemoveTreePath(path)
                RmtDialog.Info(GetLang("删除完成"), GetLang("文件管理"), this.ui.wpfHwnd)
            }
        } catch as err
            this.Error(err)
        finally this.busy := false
    }

    RemoveTreePath(path) {
        key := RTrim(path, "\")
        if (!this.treePaths.Has(key))
            throw Error(GetLang("所选项目已失效，请刷新目录。"))
        node := this.treePaths[key]
        this.ui.Update(node.parent, "RemoveItem", RmtFileTools.Display(node.path))
        this.ui.Update("FileTarget", "Text", "")
        removed := []
        for id, item in this.treeNodes {
            itemKey := RTrim(item.path, "\")
            if (StrCompare(itemKey, key, false) == 0 || InStr(itemKey, key "\", false) == 1)
                removed.Push(id)
        }
        for id in removed {
            item := this.treeNodes[id]
            this.treePaths.Delete(RTrim(item.path, "\"))
            this.treeNodes.Delete(id)
            if (this.ui.events.Has(id))
                this.ui.events.Delete(id)
        }
        if (StrCompare(key, RTrim(this.treeRoot, "\"), false) == 0) {
            this.treeRoot := ""
            this.ui.Update("FileDir", "Text", "")
        }
    }

    InvalidateSearch() {
        this.searchFiles := [], this.searchSignature := "", this.searchReady := false
        this.plan := [], this.snapshot := ""
    }

    SearchOptions() {
        values := []
        for key in ["FileDir", "FileSearchQuery", "FileSearchExt", "FileSearchMode>IsChecked",
            "FileSearchScope>SelectedIndex", "FileSearchRecursive>IsChecked", "FileSearchFolders>IsChecked"]
            values.Push(this.ui.Query(key))
        return values
    }

    Options() {
        values := []
        for key in ["FileMode>SelectedIndex", "FileFind", "FileReplace", "FileStart", "FileDigits", "FileIndependent>IsChecked"]
            values.Push(this.ui.Query(key))
        return values
    }

    CanReuseSearch(values) {
        if (values[5] != "0")
            return false
        regex := values[4] == "True" || values[4] == "1"
        if (regex)
            return values[2] != ""
        query := Trim(RegExReplace(values[2], "\s+", " "))
        return query != "" && !InStr(query, " ")
    }

    Signature(values) {
        result := ""
        for value in values
            result .= StrLen(value) ":" value
        return result
    }

    Preview(*) {
        if (this.busy)
            return
        this.plan := [], this.snapshot := ""
        this.ui.Update("FileResult", "Text", "")
        try {
            searchValues := this.SearchOptions()
            if (!this.searchReady || this.Signature(searchValues) != this.searchSignature)
                throw Error(GetLang("请先完成搜索，条件变更或结果截断后需重新搜索。"))
            values := this.Options(), mode := Integer(values[1])
            if (mode == 2 && (!RegExMatch(values[4], "^\d{1,9}$") || !RegExMatch(values[5], "^[1-9]$")))
                throw Error(GetLang("起始序号为0至999999999，序号位数为1至9"))
            independent := values[6] == "True" || values[6] == "1"
            if (mode != 2 && !independent && !this.CanReuseSearch(searchValues)) {
                this.ui.Update("FileIndependent", "IsChecked", "True")
                this.ui.Update("FileFindRow", "Visibility", "Visible")
                this.independentAuto := true
                throw Error(GetLang("当前搜索条件不适用于文件名替换，请填写独立查找。"))
            }
            regex := searchValues[4] == "True" || searchValues[4] == "1"
            find := independent ? values[2] : regex ? searchValues[2] : Trim(RegExReplace(searchValues[2], "\s+", " "))
            this.busy := true
            plan := RmtFileTools.Plan(this.searchFiles, mode, find, values[3],
                mode == 2 ? Integer(values[4]) : 1, mode == 2 ? Integer(values[5]) : 3,
                !independent && !regex && mode == 0)
            text := Format(GetLang("共 {} 个文件"), plan.Length) "`n"
            for item in plan
                text .= RmtFileTools.Display(item.source) " → " RmtFileTools.Display(item.target) "`n"
            this.plan := plan, this.snapshot := this.Signature(values)
            this.ui.Update("FileResult", "Text", text)
        } catch as err
            this.Error(err)
        finally this.busy := false
    }

    Rename(*) {
        if (this.busy)
            return
        try {
            if (!this.searchReady || this.Signature(this.SearchOptions()) != this.searchSignature
                || !this.plan.Length || this.Signature(this.Options()) != this.snapshot)
                throw Error(GetLang("请先按当前设置预览重命名"))
            if (!RmtDialog.Confirm(Format(GetLang("确认重命名 {} 个文件？"), this.plan.Length), GetLang("文件管理"), this.ui.wpfHwnd))
                return
            this.busy := true
            RmtFileTools.Rename(this.plan)
            this.InvalidateSearch()
            if (!this.closed) {
                this.busy := false
                this.Load()
                this.ui.Update("FileResult", "Text", GetLang("重命名完成"))
            }
        } catch as err {
            this.InvalidateSearch()
            this.ui.Update("FileResult", "Text", "")
            this.Error(err)
        } finally this.busy := false
    }

    Error(error) {
        if (this.closed)
            return
        RMTLogSys(RMT_LV_WARN, "文件管理", error.Message)
        RmtDialog.Info(error.Message, GetLang("文件管理"), this.ui.wpfHwnd)
    }

    OnWindowClosing(*) {
        this.closed := true
        this.StopSearch()
        if (!this.busy)
            this.ui := ""
    }
}

class ToolDiskGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false
    scan := ""

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        this.instance := inst := ToolDiskGui()
        inst.Show()
    }

    Show() {
        this.closed := false
        this.ui := XamlWin.Create(GetLang("磁盘清理"), this.BuildContent(), 850, 580)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("DiskScan", "Click", ObjBindMethod(this, "ScanDisk"))
        this.ui.OnEvent("DiskClean", "Click", ObjBindMethod(this, "Clean"))
        this.ui.OnEvent("DiskSystem", "Click", ObjBindMethod(this, "SystemClean"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin(14).Rows("Auto", "Auto", "Auto", "*", "Auto")
        row := CmdEditorForm.Row(body, "磁盘").Grid_Row(0)
        combo := CmdEditorForm.Combo(row, "DiskDrive").Grid_Column(1).SelectedIndex(0)
        loop parse DriveGetList("FIXED")
            combo.Add("ComboBoxItem").Content(A_LoopField ":")
        body.Add("TextBlock").Grid_Row(1).Text(GetLang("扫描所选磁盘的临时文件和缓存（7天前），包括RMT缓存；跳过占用和变化的文件。"))
            .TextWrapping("Wrap").Margin("0,10")
        checks := body.Add("WrapPanel").Grid_Row(2).Margin("0,0,0,10")
        checks.Add("CheckBox").Name("DiskTemp").Content(GetLang("临时文件和缓存")).IsChecked("True").Margin("0,0,20,0")
        checks.Add("CheckBox").Name("DiskBin").Content(GetLang("回收站")).IsChecked("False")
        body.Add("TextBox").Grid_Row(3).Name("DiskResult").IsReadOnly("True").AcceptsReturn("True")
            .Style("{StaticResource RmtMultiLineTextBox}").TextWrapping("NoWrap")
            .ScrollViewer_VerticalScrollBarVisibility("Auto").ScrollViewer_HorizontalScrollBarVisibility("Auto")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        bar := body.Add("WrapPanel").Grid_Row(4).HorizontalAlignment("Right").Margin("0,10,0,0")
        for spec in [["DiskSystem", "系统磁盘清理"], ["DiskScan", "扫描磁盘"], ["DiskClean", "清理所选项"]]
            bar.Add("Button").Name(spec[1]).Content(GetLang(spec[2])).MinWidth(120).Height(32).Margin("8,0,0,0")
        return body
    }

    Drive() {
        drive := this.ui.Query("DiskDrive")
        if (!RegExMatch(drive, "i)^[A-Z]:$") || DriveGetType(drive "\") != "Fixed")
            throw Error(GetLang("请选择本地磁盘"))
        return drive
    }

    ScanDisk(*) {
        if (this.busy)
            return
        this.scan := ""
        try {
            this.busy := true
            this.ui.Update("DiskResult", "Text", GetLang("正在扫描…"))
            scan := RmtDiskTools.Scan(this.Drive(), () => this.closed)
            text := Format(GetLang("临时文件：{} 个，{} MB；回收站：{} 项，{} MB；无法扫描：{} 个目录。"),
                scan.files.Length, Round(scan.size / 1048576, 2), scan.binCount, Round(scan.binSize / 1048576, 2), scan.skipped) "`n"
            if (scan.binError != 0)
                text .= "`n" Format(GetLang("无法读取回收站：{}"), scan.binError)
            for root in RmtDiskTools.Roots(scan.drive)
                text .= "`n" RmtFileTools.Display(root)
            text .= "`n`n" GetLang("系统更新、缩略图等更多项目，请使用系统磁盘清理。") "`n"
            for item in scan.files
                text .= "`n" RmtFileTools.Display(item.path)
            this.scan := scan
            this.ui.Update("DiskResult", "Text", text)
        } catch as error
            this.Error(error)
        finally this.busy := false
    }

    Clean(*) {
        if (this.busy)
            return
        try {
            if (!IsObject(this.scan) || this.scan.drive != this.Drive())
                throw Error(GetLang("请先扫描当前磁盘"))
            temp := this.ui.Query("DiskTemp>IsChecked"), bin := this.ui.Query("DiskBin>IsChecked")
            temp := temp == "1" || temp == "True", bin := bin == "1" || bin == "True"
            if (!temp && !bin)
                return
            if (!RmtDialog.Confirm(this.scan.drive "`n" (temp ? GetLang("临时文件和缓存") "`n" : "")
                (bin ? GetLang("回收站") "`n" : "") GetLang("永久清理所选项？清空回收站会包括扫描后新增的内容。"), GetLang("磁盘清理"), this.ui.wpfHwnd))
                return
            this.busy := true, done := 0, skipped := 0
            if (temp) {
                for item in this.scan.files {
                    Sleep(-1)
                    if (this.closed)
                        return
                    try {
                        data := Buffer(36)
                        if (!RmtDiskTools.SafeParents(item.path, item.root)
                            || !DllCall("GetFileAttributesExW", "Str", item.path, "Int", 0, "Ptr", data)
                            || (NumGet(data, 0, "UInt") & 0x410) || NumGet(data, 20, "Int64") != item.stamp
                            || ((NumGet(data, 28, "UInt") << 32) | NumGet(data, 32, "UInt")) != item.size)
                            throw Error(GetLang("文件已变化，请重新预览"))
                        if (!DllCall("DeleteFileW", "Str", item.path))
                            throw OSError()
                        done += 1
                    } catch
                        skipped += 1
                }
            }
            if (bin) {
                hr := DllCall("Shell32\SHEmptyRecycleBinW", "Ptr", this.ui.wpfHwnd, "Str", this.scan.drive "\", "UInt", 7, "Int")
                if (hr != 0)
                    throw Error(Format(GetLang("回收站清理失败：{}"), hr))
            }
            this.scan := ""
            this.ui.Update("DiskResult", "Text", Format(GetLang("清理完成：删除 {} 个临时文件，跳过 {} 个文件。"), done, skipped))
        } catch as error {
            this.scan := ""
            this.Error(error)
        } finally this.busy := false
    }

    SystemClean(*) {
        if (this.busy)
            return
        try Run('"' A_WinDir '\System32\cleanmgr.exe" /d ' SubStr(this.Drive(), 1, 1))
        catch as error
            this.Error(error)
    }

    Error(error) {
        if (this.closed)
            return
        RMTLogSys(RMT_LV_WARN, "磁盘清理", error.Message)
        this.ui.Update("DiskResult", "Text", error.Message)
        RmtDialog.Info(error.Message, GetLang("磁盘清理"), this.ui.wpfHwnd)
    }

    OnWindowClosing(*) {
        this.closed := true
        if (!this.busy)
            this.ui := ""
    }
}
