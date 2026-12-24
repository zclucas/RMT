#Requires AutoHotkey v2.0

    ; 一套组列表统领当前配置的全部宏页签。
    _BuildMacroGroupPanel(parent, t) {
        panel := parent.Add("Border").Name("MacroGroups_" t).Grid_Column(0).Width(260)
            .Visibility(MainSoftData.ShowMacroGroups && this._macroGroupsOpen ? "Visible" : "Collapsed")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,1,0").Padding("6")
        panel.ClipToBounds("True")
        root := panel.Add("Grid").Width(247).HorizontalAlignment("Left")
        root.Rows("Auto", "Auto", "Auto", "*")
        root.Add("TextBlock").Text(GetLang("分组管理")).FontWeight("SemiBold").Margin("4,4,4,6")
        search := root.Add("Grid").Grid_Row(1)
        search.Rows("Auto", "Auto")
        this._BuildMacroGroupSearch(search, t)
        heading := root.Add("Grid").Grid_Row(2).Margin("4,4,4,6")
        heading.Cols("*", "Auto")
        heading.Add("TextBlock").Text(GetLang("组列表")).VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
        heading.Add("Button").Name("MacroGroupAdd_" t).Grid_Column(1).Style("{StaticResource RmtIconBtn}")
            .Content(Chr(0xE710)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Width(28).Height(28).MinHeight(28)
            .ToolTip(GetLang("新增分组"))
        list := root.Add("ListBox").Name("MacroGroupSelect_" t).Grid_Row(3).Margin("4,0,4,4")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled").HorizontalContentAlignment("Stretch")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource InputStroke}")
            .ToolTip(GetLang("点击切换分组，拖拽调整顺序；各组宏同时生效"))
        menu := list.Add("ListBox.ContextMenu").Add("ContextMenu").Name("MacroGroupContext_" t)
            .Background("{DynamicResource DropdownBg}").Foreground("{DynamicResource TextMain}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        menu.Add("MenuItem").Name("MacroGroupRename_" t).Header(GetLang("重命名"))
        menu.Add("MenuItem").Name("MacroGroupDelete_" t).Header(GetLang("删除")).IsEnabled("False")
    }

    _BuildMacroGroupSearch(groupBody, t) {
        searchBar := groupBody.Add("Border").Name("MacroSearchBar_" t).Grid_Row(0)
            .Margin("4,4,4,2").Padding("6,3,6,3")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}")
            .BorderThickness("1").CornerRadius("3")
        searchGrid := searchBar.Add("Grid")
        searchGrid.Cols("Auto", "*", "Auto")
        searchGrid.Add("TextBlock").Grid_Column(0).Text(Chr(0xE721)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(13).Foreground("{DynamicResource TextSub}").VerticalAlignment("Center").Margin("0,0,6,0")
        searchGrid.Add("TextBox").Name("MacroSearch_" t).Grid_Column(1)
            .Style("{StaticResource RmtSingleLineTextBox}").Height(26).MinHeight(26)
            .BorderThickness("0").Background("Transparent")
            .ToolTip(GetLang("按备注、触发键或指令内容筛选；Esc 清空"))
        searchGrid.Add("Button").Name("MacroSearchClear_" t).Grid_Column(2)
            .Style("{StaticResource RmtIconBtn}").Width(28).Height(28).MinHeight(28)
            .Margin("4,0,0,0").Padding("0").BorderThickness(1).Background("Transparent")
            .Content(Chr(0xE711)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
            .ToolTip(GetLang("清空"))
        ; 命中提示与空状态：搜索时才显示，避免平时占位。
        groupBody.Add("TextBlock").Name("MacroSearchInfo_" t).Grid_Row(1)
            .Margin("6,0,6,4").FontSize(11).Foreground("{DynamicResource TextSub}")
            .Visibility("Collapsed").HorizontalAlignment("Left")
    }

    _BindMacroGroupPanel(t) {
        this.ui.OnEvent("BtnMacroGroups_" t, "Click", ObjBindMethod(this, "OnToggleMacroGroups"))
        this.ui.Track("MacroGroupSelect_" t)
        ; 鼠标快照携带行 Tag；键盘选择使用选中索引。重填列表不触发业务切组。
        this.ui.OnEvent("MacroGroupSelect_" t, "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnMacroGroupSelected", t))
        for key in ["Up", "Down", "Home", "End", "PageUp", "PageDown", "Return", "Space"]
            this.ui.OnEvent("MacroGroupSelect_" t, "KeyUp:" key, ObjBindMethod(this, "OnMacroGroupSelected", t))
        this.ui.OnEvent("MacroGroupSelect_" t, "PreviewMouseRightButtonDown", ObjBindMethod(this, "OnMacroGroupContext", t))
        this.ui.OnEvent("MacroGroupSelect_" t, "ItemReordered", ObjBindMethod(this, "OnMacroGroupReordered", t))
        this.ui.OnEvent("MacroGroupSelect_" t, "ItemDropped", ObjBindMethod(this, "OnMacroGroupModuleDropped"))
        this.ui.OnEvent("MacroGroupAdd_" t, "Click", ObjBindMethod(this, "OnMacroGroupAdd"))
        this.ui.OnEvent("MacroGroupRename_" t, "Click", ObjBindMethod(this, "OnMacroGroupRename"))
        this.ui.OnEvent("MacroGroupDelete_" t, "Click", ObjBindMethod(this, "OnMacroGroupDelete"))
    }

    _SelectedMacroGroup(t := 0) {
        if (!MainSoftData.ShowMacroGroups)
            return "*"
        return MySoftData.MacroGroups.Has(this._macroGroupID) ? this._macroGroupID : "g1"
    }

    _MacroGroupMatches(t, fold) {
        id := this._SelectedMacroGroup()
        return id == "*" || fold.GroupID == id
    }

    OnToggleMacroGroups(*) {
        if (!MainSoftData.ShowMacroGroups)
            return
        this._macroGroupsOpen := !this._macroGroupsOpen
        if (this._macroGroupsOpen && this.aiAssistOpen) {
            this.aiAssistOpen := false
            this._ApplyAiPanelUi()
            ; 左侧展开前完成右侧收起，避免动画期间两侧同时占宽。
            this._FinishAiPanelAnim()
        }
        this._ApplyMacroGroupsVisibility(true)
    }

    _CloseMacroGroupsForRightPanel() {
        if (!this._macroGroupsOpen && !this._macroGroupsAnim)
            return
        this._macroGroupsOpen := false
        this._ApplyMacroGroupsVisibility()
    }

    _ApplyMacroGroupsVisibility(animate := false) {
        enabled := MainSoftData.ShowMacroGroups
        if (!enabled)
            this._macroGroupsOpen := false
        opening := enabled && this._macroGroupsOpen
        wasAnimating := this._macroGroupsAnim
        SetTimer(this._macroGroupsFinishTick, 0)
        this._macroGroupsAnim := animate && enabled
        updates := []
        for t in this._useVirtual {
            if (this._macroGroupsAnim) {
                if (!wasAnimating)
                    updates.Push({ControlName: "MacroGroups_" t, PropertyName: "AnimWidth", Value: (opening ? 0 : 260) ",0"})
                updates.Push({ControlName: "MacroGroups_" t, PropertyName: "Visibility", Value: "Visible"})
            } else {
                updates.Push({ControlName: "MacroGroups_" t, PropertyName: "AnimWidth", Value: (opening ? 260 : 0) ",0"})
                updates.Push({ControlName: "MacroGroups_" t, PropertyName: "Visibility", Value: opening ? "Visible" : "Collapsed"})
            }
            updates.Push({ControlName: "BtnMacroGroups_" t, PropertyName: "Visibility", Value: enabled ? "Visible" : "Collapsed"})
            updates.Push({ControlName: "BtnMacroGroups_" t, PropertyName: "Content", Value: Chr(this._macroGroupsOpen ? 0xE76B : 0xE76C)})
            updates.Push({ControlName: "TabGrid_" t, PropertyName: "Margin", Value: enabled ? "14,0,0,0" : "0"})
            if (!enabled) {
                if (this.HasOwnProp("_macroSearch"))
                    this._macroSearch[t] := ""
                updates.Push({ControlName: "MacroSearch_" t, PropertyName: "Text", Value: ""})
            }
        }
        if (this._macroGroupsAnim) {
            for t in this._useVirtual
                updates.Push({ControlName: "MacroGroups_" t, PropertyName: "AnimWidth", Value: (opening ? 260 : 0) "," this._AiPanelAnimMs()})
        }
        this.ui.BatchUpdate(updates)
        if (this._macroGroupsAnim)
            SetTimer(this._macroGroupsFinishTick, -(this._AiPanelAnimMs() + 40))
        if (!enabled && IsObject(this._vl)) {
            for t in this._useVirtual
                this.RenderTab(MySoftData.TableInfo[t])
        }
    }

    _FinishMacroGroupsAnim() {
        if (!this._macroGroupsAnim)
            return
        this._macroGroupsAnim := false
        updates := []
        opening := MainSoftData.ShowMacroGroups && this._macroGroupsOpen
        for t in this._useVirtual {
            updates.Push({ControlName: "MacroGroups_" t, PropertyName: "AnimWidth", Value: (opening ? 260 : 0) ",0"})
            updates.Push({ControlName: "MacroGroups_" t, PropertyName: "Visibility", Value: opening ? "Visible" : "Collapsed"})
        }
        this.ui.BatchUpdate(updates)
    }

    _RefreshMacroGroupPanel(t) {
        keys := MySoftData.MacroGroupOrder.Clone()
        selected := this._SelectedMacroGroup()
        selectedIndex := 0
        for i, id in keys {
            if (id == selected)
                selectedIndex := i - 1
        }
        signature := JSON.stringify([keys, MySoftData.MacroGroups], 0)
        if (!this.HasOwnProp("_macroGroupSignatures"))
            this._macroGroupSignatures := Map()
        updates := []
        if (this._macroGroupSignatures.Get(t, "") != signature) {
            this._macroGroupSignatures[t] := signature
            this._macroGroupKeys[t] := keys
            updates.Push({ControlName: "MacroGroupSelect_" t, PropertyName: "ClearItems", Value: ""})
            for id in keys {
                name := MySoftData.MacroGroups[id]
                item := XAML_Generator("ListBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
                    .Tag(id).Padding("6,7").HorizontalContentAlignment("Stretch")
                item.Add("TextBlock").Text(name).TextTrimming("CharacterEllipsis").ToolTip(name)
                updates.Push({ControlName: "MacroGroupSelect_" t, PropertyName: "AddXamlItem", Value: item.ToString()})
            }
        }
        updates.Push({ControlName: "MacroGroupSelect_" t, PropertyName: "SelectedIndex", Value: String(selectedIndex)})
        updates.Push({ControlName: "MacroGroupSelect_" t, PropertyName: "EnableListBoxDragDrop", Value: ""})
        this.ui.BatchUpdate(updates)
    }

    OnMacroGroupSelected(t, state, *) {
        if (!(state is Map))
            return
        if (state.Has("HitTag"))
            id := state["HitTag"]
        else {
            name := "MacroGroupSelect_" t
            if (!state.Has(name))
                return
            ; 原生 ListBox 快照优先返回选中项的 Tag（组 ID）。
            id := state[name]
        }
        if (!MySoftData.MacroGroups.Has(id) || id == this._SelectedMacroGroup())
            return
        this._CommitMacroGroupEdits()
        this._macroGroupID := id
        this._RefreshMacroGroupViews()
    }

    _CommitMacroGroupEdits() {
        if (!IsObject(this._vl))
            return
        for t in this._useVirtual
            this._vl.CommitAll(t)
        Sleep(-1)
    }

    _RefreshMacroGroupViews() {
        for t in this._useVirtual {
            ; 已渲染页由 VirtualListHost.Init 同步分组面板。
            if (t == MainSoftData.TableIndex || (this.HasOwnProp("_renderedTabs") && this._renderedTabs.Has(t)))
                this.RenderTab(MySoftData.TableInfo[t])
            else
                this._RefreshMacroGroupPanel(t)
        }
    }

    OnMacroGroupAdd(*) {
        this._CommitMacroGroupEdits()
        id := AddMacroGroup()
        for table in MySoftData.TableInfo {
            if (IsStaticTable(table))
                continue
            fold := MacroFold()
            fold.ID := NewModulePath(table)
            fold.GroupID := id
            fold.Remark := GetLang("默认模块")
            table.Folds.Push(fold)
            table.RebuildIndex()
        }
        RebuildTableLocator()
        this._macroGroupID := id
        if (this._SaveMacroGroups(true)) {
            for table in MySoftData.TableInfo {
                if (!IsStaticTable(table))
                    HotReloadPublish(table.Index, 0, false)
            }
        }
        this._RefreshMacroGroupViews()
    }

    OnMacroGroupContext(t, state, *) {
        this._macroGroupContextID := (state is Map) && state.Has("HitTag") ? state["HitTag"] : ""
        valid := MySoftData.MacroGroups.Has(this._macroGroupContextID)
        this.ui.Update("MacroGroupRename_" t, "IsEnabled", valid ? "True" : "False")
        this.ui.Update("MacroGroupDelete_" t, "IsEnabled", valid && this._macroGroupContextID != "g1" ? "True" : "False")
    }

    _ValidateMacroGroupName(id, name) {
        name := Trim(name)
        if (name == "")
            return GetLang("分组名称不能为空")
        for otherID, otherName in MySoftData.MacroGroups {
            if (otherID != id && otherName == name)
                return GetLang("分组名称已存在")
        }
        return ""
    }

    OnMacroGroupRename(*) {
        id := this._macroGroupContextID
        if (!MySoftData.MacroGroups.Has(id))
            return
        result := RmtDialog.Input(GetLang("请输入分组名称"), GetLang("重命名"), MySoftData.MacroGroups[id],,
            (value) => this._ValidateMacroGroupName(id, value))
        if (result.Result != "OK" || this._ValidateMacroGroupName(id, result.Value) != "")
            return
        MySoftData.MacroGroups[id] := Trim(result.Value)
        this._SaveMacroGroups()
        this._RefreshMacroGroupViews()
    }

    OnMacroGroupDelete(*) {
        id := this._macroGroupContextID
        groups := MySoftData.MacroGroups
        if (id == "g1" || !groups.Has(id) || !groups.Has("g1"))
            return
        name := groups[id], target := groups["g1"]
        msg := Format(GetLang("删除分组「{1}」？所有页签中该组的模块和宏将移至「{2}」。"), name, target)
        if (!RmtDialog.Confirm(msg, GetLang("删除确认"), this.ui.wpfHwnd))
            return
        this._CommitMacroGroupEdits()
        ; 确认期间可能切换配置。只变更模块归属，保留模块、宏及其引用和执行顺序。
        if (groups != MySoftData.MacroGroups || groups.Get(id, "") != name || groups.Get("g1", "") != target)
            return
        order := MySoftData.MacroGroupOrder.Clone(), moved := []
        for index, key in order {
            if (key == id) {
                order.RemoveAt(index)
                break
            }
        }
        for table in MySoftData.TableInfo {
            if IsStaticTable(table)
                continue
            for fold in table.Folds {
                if (fold.GroupID == id)
                    moved.Push(fold)
            }
        }
        oldOrder := MySoftData.MacroGroupOrder
        MySoftData.MacroGroupOrder := order
        groups.Delete(id)
        for fold in moved
            fold.GroupID := "g1"
        if (!this._SaveMacroGroups(true)) {
            groups[id] := name
            MySoftData.MacroGroupOrder := oldOrder
            for fold in moved
                fold.GroupID := id
            return
        }
        this._macroGroupContextID := ""
        if (this._macroGroupID == id)
            this._macroGroupID := "g1"
        this._RefreshMacroGroupViews()
        for table in MySoftData.TableInfo {
            if (!IsStaticTable(table))
                HotReloadPublish(table.Index, 0, false)
        }
    }

    OnMacroGroupModuleDropped(state, *) {
        if (!(state is Map) || !state.Has("ItemDropped"))
            return
        parts := StrSplit(state["ItemDropped"], "|")
        if (parts.Length != 2 || !RegExMatch(parts[1], "^F(\d+)_(\d+)$", &match))
            return
        t := Integer(match[1]), index := Integer(match[2]), groupID := parts[2]
        if (t < 1 || t > MySoftData.TableInfo.Length || !MySoftData.MacroGroups.Has(groupID))
            return
        tableItem := MySoftData.TableInfo[t]
        if (!tableItem.Folds.Has(index))
            return
        fold := tableItem.Folds[index]
        if (t != MainSoftData.TableIndex || fold.GroupID != this._SelectedMacroGroup() || fold.GroupID == groupID)
            return
        ; 拖动开始时失焦编辑已走 VL_CHANGE。此处发整表提交会让旧行号在重排后写回。
        this._PauseTabPreload()
        try {
            if (!MoveMacroFoldToGroup(tableItem, fold, groupID))
                return
            tableItem.RebuildIndex()
            RebuildTableLocator()
            this._macroGroupID := groupID
            HotReloadPublish(t, 0)
            this._RefreshMacroGroupViews()
        } finally {
            this._QueueTabPreload(150)
        }
    }

    OnMacroGroupReordered(t, state, *) {
        if (!(state is Map) || !state.Has("ItemReordered"))
            return
        parts := StrSplit(state["ItemReordered"], "|")
        if (parts.Length != 2 || !IsInteger(parts[1]) || !IsInteger(parts[2]))
            return
        from := Integer(parts[1]) + 1, insert := Integer(parts[2]) + 1
        order := MySoftData.MacroGroupOrder
        if (from < 1 || from > order.Length || insert < 1 || insert > order.Length + 1 || insert == from || insert == from + 1)
            return
        id := order.RemoveAt(from)
        if (insert > from)
            insert -= 1
        order.InsertAt(insert, id)
        this._SaveMacroGroups()
        this._RefreshMacroGroupViews()
    }

    _SaveMacroGroups(withModules := false) {
        try {
            if (withModules) {
                if (!SaveAllTableItemInfo(MySoftData.TableInfo))
                    throw Error("宏配置受保护，无法保存分组")
            } else {
                root := TomlUtil_RootMap()
                SaveMacroGroupsToRoot(root)
                TomlUtil_Write(root)
            }
            return true
        } catch as e {
            RMTLogConfig("分组管理", "保存分组失败: " e.Message, RMT_LV_ERROR)
            RmtNotifications.Add(GetLang("分组保存失败，请重试"), "error")
            return false
        }
    }
