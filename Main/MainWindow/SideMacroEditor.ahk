
    _BuildSideTreeContextMenus(host) {
        scrollStyle := IsObject(MyMacroGui) ? MyMacroGui._ContextMenuScrollStyle() : ""
        subStyle := IsObject(MyMacroGui) ? MyMacroGui._MenuItemSubmenuStyle() : ""
        treeCtxHost := host.Add("Border").Name("SideTreeCtxHost").Width("0").Height("0").Visibility("Collapsed")
        treeCtx := treeCtxHost.Add("Border.ContextMenu").Add("ContextMenu").Name("SideTreeCtxMenu")
            .MinWidth("180").Placement("MousePoint")
        if (scrollStyle != "")
            treeCtx.InjectResources(scrollStyle)
        if (subStyle != "")
            treeCtx.InjectResources(subStyle)
        if (IsObject(MyMacroGui))
            MyMacroGui._ApplyCtxMenuTheme(treeCtx)
        else
            treeCtx.Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
                .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        treeCtx.FontSize(String(XAMLHost.PopupFontSizeDeclared()))
            .FontFamily((MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑")
        ; 编辑 | 复制、粘贴 | 插入指令、插入收藏指令 | 跳过、调试起点 | 删除
        treeCtx.Add("MenuItem").Name("SideMenuEditCmd").Header(GetLang("编辑"))
        treeCtx.Add("Separator")
        treeCtx.Add("MenuItem").Name("SideMenuSharedCopyCmd").Header(GetLang("共享复制")).Visibility("Collapsed")
        treeCtx.Add("MenuItem").Name("SideMenuCopyCmd").Header(GetLang("复制"))
        treeCtx.Add("MenuItem").Name("SideMenuPasteCmd").Header(GetLang("粘贴"))
        treeCtx.Add("Separator")
        miNext := treeCtx.Add("MenuItem").Name("SideMenuInsertNextCmd").Header(GetLang("下插指令"))
        this._AddSideCmdMenuItems(miNext, "SideMenuInsertNext_", true)
        miFav := treeCtx.Add("MenuItem").Name("SideMenuInsertFavCmd").Header(GetLang("下插收藏指令"))
        miFav.Add("MenuItem").Name("SideMenuInsertFavEmpty").Header(GetLang("暂无收藏指令")).IsEnabled("False").Visibility("Collapsed")
        this._AddSideCmdMenuItems(miFav, "SideMenuInsertFav_")
        treeCtx.Add("Separator")
        treeCtx.Add("MenuItem").Name("SideMenuSkipCmd").Header(GetLang("跳过指令"))
        treeCtx.Add("MenuItem").Name("SideMenuDebugCmd").Header(GetLang("调试起点"))
        treeCtx.Add("MenuItem").Name("SideMenuBpCmd").Header(GetLang("断点"))
        treeCtx.Add("Separator")
        treeCtx.Add("MenuItem").Name("SideMenuDeleteCmd").Header(GetLang("删除"))
        treeCtx.Add("Separator").Name("SideMenuBlockSeparator")
        treeCtx.Add("MenuItem").Name("SideMenuPackBlockCommentCmd").Header(GetLang("打包为区块"))
        treeCtx.Add("MenuItem").Name("SideMenuUnpackBlockCommentCmd").Header(GetLang("移除区块"))

        branchCtxHost := host.Add("Border").Name("SideBranchCtxHost").Width("0").Height("0").Visibility("Collapsed")
        branchCtx := branchCtxHost.Add("Border.ContextMenu").Add("ContextMenu").Name("SideBranchCtxMenu")
            .MinWidth("180").Placement("MousePoint")
        if (scrollStyle != "")
            branchCtx.InjectResources(scrollStyle)
        if (subStyle != "")
            branchCtx.InjectResources(subStyle)
        if (IsObject(MyMacroGui))
            MyMacroGui._ApplyCtxMenuTheme(branchCtx)
        else
            branchCtx.Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
                .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        branchCtx.FontSize(String(XAMLHost.PopupFontSizeDeclared()))
            .FontFamily((MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑")
        miAdd := branchCtx.Add("MenuItem").Name("SideMenuBranchAddCmd").Header(GetLang("添加指令"))
        this._AddSideCmdMenuItems(miAdd, "SideMenuBranchAdd_", true)
        branchCtx.Add("Separator")
        branchCtx.Add("MenuItem").Name("SideMenuBranchDelete").Header(GetLang("删除"))

        blankCtxHost := host.Add("Border").Name("SideTreeBlankCtxHost").Width("0").Height("0").Visibility("Collapsed")
        blankCtx := blankCtxHost.Add("Border.ContextMenu").Add("ContextMenu").Name("SideTreeBlankCtxMenu")
            .MinWidth("180").Placement("MousePoint")
        if (scrollStyle != "")
            blankCtx.InjectResources(scrollStyle)
        if (subStyle != "")
            blankCtx.InjectResources(subStyle)
        if (IsObject(MyMacroGui))
            MyMacroGui._ApplyCtxMenuTheme(blankCtx)
        else
            blankCtx.Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
                .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        blankCtx.FontSize(String(XAMLHost.PopupFontSizeDeclared()))
            .FontFamily((MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑")
        miBlankFav := blankCtx.Add("MenuItem").Name("SideMenuBlankInsertFavCmd").Header(GetLang("插入收藏指令"))
        miBlankFav.Add("MenuItem").Name("SideMenuBlankInsertFavEmpty").Header(GetLang("暂无收藏指令")).IsEnabled("False").Visibility("Collapsed")
        this._AddSideCmdMenuItems(miBlankFav, "SideMenuBlankInsertFav_")
        miBlank := blankCtx.Add("MenuItem").Name("SideMenuBlankInsertCmd").Header(GetLang("插入指令"))
        this._AddSideCmdMenuItems(miBlank, "SideMenuBlankInsert_", true)
        blankCtx.Add("MenuItem").Name("SideMenuBlankPasteCmd").Header(GetLang("粘贴"))

        blockCtxHost := host.Add("Border").Name("SideBlockCtxHost").Width("0").Height("0").Visibility("Collapsed")
        blockCtx := blockCtxHost.Add("Border.ContextMenu").Add("ContextMenu").Name("SideBlockCtxMenu")
            .MinWidth("180").Placement("MousePoint")
        if (scrollStyle != "")
            blockCtx.InjectResources(scrollStyle)
        if (subStyle != "")
            blockCtx.InjectResources(subStyle)
        if (IsObject(MyMacroGui))
            MyMacroGui._ApplyCtxMenuTheme(blockCtx)
        else
            blockCtx.Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
                .BorderThickness("1").Foreground("{DynamicResource TextMain}")
        blockCtx.FontSize(String(XAMLHost.PopupFontSizeDeclared()))
            .FontFamily((MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑")
        miBlockFav := blockCtx.Add("MenuItem").Name("SideMenuBlockInsertFavCmd").Header(GetLang("插入收藏指令"))
        miBlockFav.Add("MenuItem").Name("SideMenuBlockInsertFavEmpty").Header(GetLang("暂无收藏指令")).IsEnabled("False").Visibility("Collapsed")
        this._AddSideCmdMenuItems(miBlockFav, "SideMenuBlockInsertFav_")
        miBlock := blockCtx.Add("MenuItem").Name("SideMenuBlockInsertCmd").Header(GetLang("插入指令"))
        this._AddSideCmdMenuItems(miBlock, "SideMenuBlockInsert_", true)
        miBlockNextFav := blockCtx.Add("MenuItem").Name("SideMenuBlockInsertNextFavCmd").Header(GetLang("下插收藏指令"))
        miBlockNextFav.Add("MenuItem").Name("SideMenuBlockInsertNextFavEmpty").Header(GetLang("暂无收藏指令")).IsEnabled("False").Visibility("Collapsed")
        this._AddSideCmdMenuItems(miBlockNextFav, "SideMenuBlockInsertNextFav_")
        miBlockNext := blockCtx.Add("MenuItem").Name("SideMenuBlockInsertNextCmd").Header(GetLang("下插指令"))
        this._AddSideCmdMenuItems(miBlockNext, "SideMenuBlockInsertNext_", true)
        blockCtx.Add("Separator")
        blockCtx.Add("MenuItem").Name("SideMenuBlockEditCmd").Header(GetLang("编辑"))
        blockCtx.Add("Separator")
        blockCtx.Add("MenuItem").Name("SideMenuBlockSharedCopyCmd").Header(GetLang("共享复制")).Visibility("Collapsed")
        blockCtx.Add("MenuItem").Name("SideMenuBlockCopyCmd").Header(GetLang("复制"))
        blockCtx.Add("MenuItem").Name("SideMenuBlockPasteCmd").Header(GetLang("粘贴"))
        blockCtx.Add("Separator")
        blockCtx.Add("MenuItem").Name("SideMenuBlockSkipCmd").Header(GetLang("跳过指令"))
        blockCtx.Add("MenuItem").Name("SideMenuBlockDebugCmd").Header(GetLang("调试起点"))
        blockCtx.Add("MenuItem").Name("SideMenuBlockBpCmd").Header(GetLang("断点"))
        blockCtx.Add("Separator")
        blockCtx.Add("MenuItem").Name("SideMenuBlockDeleteCmd").Header(GetLang("删除"))
        blockCtx.Add("Separator")
        blockCtx.Add("MenuItem").Name("SideMenuBlockUnpackCmd").Header(GetLang("移除区块"))
    }

    _AddSideCmdMenuItems(parentMi, namePrefix, useCategories := false) {
        cmdArr := IsObject(MyMacroGui) ? MyMacroGui.CMDStrArr : []
        iconMap := IsObject(MyMacroGui) ? MyMacroGui.CmdIconFileMap : Map()
        cats := (IsObject(MyMacroGui) && MyMacroGui.HasProp("CmdCategory")) ? MyMacroGui.CmdCategory : []
        if (!useCategories || !IsObject(cats) || cats.Length == 0) {
            for index, value in cmdArr {
                this._AppendSideCmdMenuItem(parentMi, namePrefix, index, value, iconMap)
            }
            return
        }
        keyToIdx := Map()
        nameToIdx := Map()
        for index, value in cmdArr {
            nameToIdx[value] := {idx: index, val: value}
            keyToIdx[GetCommandKey(value)] := {idx: index, val: value}
        }
        placed := Map()
        for _, cat in cats {
            catItems := []
            for _, cmdKey in cat.cmds {
                matched := ""
                if (IsObject(MyMacroGui) && MyMacroGui.HasMethod("_CmdConfigOf")) {
                    cfg := MyMacroGui._CmdConfigOf(cmdKey)
                    if (IsObject(cfg) && nameToIdx.Has(cfg.name))
                        matched := nameToIdx[cfg.name]
                }
                if (!IsObject(matched) && keyToIdx.Has(cmdKey))
                    matched := keyToIdx[cmdKey]
                if (IsObject(matched)) {
                    catItems.Push(matched)
                    placed[matched.idx] := true
                }
            }
            if (catItems.Length == 0)
                continue
            catMi := parentMi.Add("MenuItem").Header(GetLang(cat.name))
            for _, item in catItems {
                this._AppendSideCmdMenuItem(catMi, namePrefix, item.idx, item.val, iconMap)
            }
        }
    }

    _AppendSideCmdMenuItem(parentMi, namePrefix, index, value, iconMap) {
        mi := parentMi.Add("MenuItem").Name(namePrefix index).Header(value)
        iconRel := iconMap.Has(value) ? iconMap[value] : ""
        if (iconRel != "") {
            full := RmtPaths.App(iconRel)
            if (FileExist(full))
                mi.Add("MenuItem.Icon").Add("Image").SetProp("Source", RmtPaths.ImageSource(full)).Width("16").Height("16")
        }
    }

    _ApplySidePanelMode() {
        this.ui.RunEditorRefresh(ObjBindMethod(this, "_ApplySidePanelModeCore"))
    }

    _ApplySidePanelModeCore() {
        isTree := this.sidePanelMode == "逻辑树"
        treeVis := isTree ? "Visible" : "Collapsed"
        aiVis := isTree ? "Collapsed" : "Visible"
        for t in this._useVirtual {
            try this.ui.Update("SideTreePane_" t, "Visibility", treeVis)
            try this.ui.Update("SideAiPane_" t, "Visibility", aiVis)
            try this.ui.Update("SideAiFoot_" t, "Visibility", aiVis)
            this._SyncSideModeBtn(t, isTree)
        }
        this._ApplySideToolsVisibility()
    }

    _BindSideTree(t) {
        if (this._sideTreeBound.Has(t))
            return
        this._sideTreeBound[t] := true
        if (!IsObject(this._sideTree))
            this._sideTree := SideLogicTree(this)
        this._BindLive("SideToolExpand_" t, "Click", ObjBindMethod(this, "OnSideToolExpand", t, true))
        this._BindLive("SideToolCollapse_" t, "Click", ObjBindMethod(this, "OnSideToolExpand", t, false))
        this._BindLive("SideToolUndo_" t, "Click", ObjBindMethod(this, "OnSideToolUndo", t))
        this._BindLive("SideToolRedo_" t, "Click", ObjBindMethod(this, "OnSideToolRedo", t))
        this._BindLive("SideToolClear_" t, "Click", ObjBindMethod(this, "OnSideToolClear", t))
        this._BindLive("SideToolRecord_" t, "Click", ObjBindMethod(this, "OnSideToolRecord", t))
        this._sideDebugTools[t] := MacroDebugToolbar(this.ui, "SideToolDebug_" t, "SideToolDebugDot_" t
            , "SideTreeList_" t, MyMacroGui, ObjBindMethod(this, "OnSideDebugAction", t), true)
    }

    RefreshSideTree(t) {
        if (!IsObject(this.ui) || !this._useVirtual.Has(t))
            return
        if (!IsObject(this._sideTree))
            this._sideTree := SideLogicTree(this)
        emptyName := "SideTreeEmpty_" t
        item := this._ResolveSideTreeItem(t)
        selIdx := item ? GetItemIndexInTable(MySoftData.TableInfo[t], item.ID) : 0
        this._ApplyRowSel(t, selIdx)
        macroStr := ""
        bpStr := ""
        if (item && Trim(ItemMacroEditors.Text(item)) != "") {
            macroStr := GetLangMacro(ItemMacroEditors.Text(item), 1)
            bpStr := item.HasProp("Breakpoints") ? item.Breakpoints : ""
        }
        context := item ? {TableID: MySoftData.TableInfo[t].ID, ItemID: item.ID} : ""
        this._sideTree.Load(t, macroStr, bpStr, context)
        this._sideTree.SyncToolToggles(t)
        hasCmd := Trim(macroStr) != ""
        try this.ui.Update(emptyName, "Visibility", hasCmd ? "Collapsed" : "Visible")
    }

    _WriteSideTreeMacroStr(t, macroStr) {
        item := this._ResolveSideTreeItem(t)
        if (!item)
            return
        if ItemMacroEditors.drafts.Has(item)
            ItemMacroEditors.drafts[item].text := GetLangMacro(macroStr, 2)
        else {
            item.Macro := GetLangMacro(macroStr, 2)
            HotReloadPublish(t, 0)
        }
        idx := GetItemIndexInTable(MySoftData.TableInfo[t], item.ID)
        if (idx >= 1) {
            ; 避免 RefreshItemRow → RefreshSideTree 递归重建当前树
            this._suppressSideTreeRefresh := true
            try {
                if (this._useVirtual.Has(t) && IsObject(this._vl))
                    this._vl.RefreshRow(t, idx)
                else
                    this.RefreshItemRow(t, idx)
            } finally {
                this._suppressSideTreeRefresh := false
            }
        }
        emptyName := "SideTreeEmpty_" t
        try this.ui.Update(emptyName, "Visibility", Trim(macroStr) == "" ? "Visible" : "Collapsed")
    }

    ; 断点写回：更新条目字段 + 热重载广播（断点为独立字段，不动 Macro 文本，也不重建树）
    ; 树标记已由 MacroEditGui.SetBreakPoint 就地更新；此处仅落字段并广播到 Worker
    _WriteSideTreeBreakpoints(t, bpStr) {
        item := this._ResolveSideTreeItem(t)
        if (!item)
            return
        item.Breakpoints := bpStr
        HotReloadPublish(t, 0)
    }

    OnSideToolExpand(t, expandAll, *) {
        ed := IsObject(this._sideTree) ? this._sideTree.Ensure(t) : ""
        if (!IsObject(ed))
            return
        this._sideTree.Activate(t)
        if (expandAll)
            ed.ExpandAll()
        else
            ed.CollapseAll()
        this._sideTree._allExpanded := expandAll
    }

    OnSideToolUndo(t, *) {
        ed := IsObject(this._sideTree) ? this._sideTree.Ensure(t) : ""
        if (!IsObject(ed))
            return
        this._sideTree.Activate(t)
        ed.Undo()
    }

    OnSideToolRedo(t, *) {
        ed := IsObject(this._sideTree) ? this._sideTree.Ensure(t) : ""
        if (!IsObject(ed))
            return
        this._sideTree.Activate(t)
        ed.Redo()
    }

    OnSideToolClear(t, *) {
        ed := IsObject(this._sideTree) ? this._sideTree.Ensure(t) : ""
        if (!IsObject(ed))
            return
        this._sideTree.Activate(t)
        ed.ClearStr()
    }

    OnSideToolRecord(t, *) {
        if (!this._ResolveSideTreeItem(t))
            return
        OnClickToolRecordMacro(true)
        if (IsObject(this._sideTree))
            this._sideTree.SyncToolToggles(t)
    }

    HideSideDebugTools() {
        for , toolbar in this._sideDebugTools
            toolbar.Hide()
    }

    OnSideDebugAction(t, method, *) {
        ed := IsObject(this._sideTree) ? this._sideTree.Ensure(t) : ""
        if (!IsObject(ed))
            return
        this._sideTree.Activate(t)
        MacroDebugToolbar.Run(ed, method)
    }

    ; ⚠️ 当前无调用方（侧栏「运行到下一断点」工具钮已随 F7 退休删除，
    ;    语义并入「继续」F5）；保留以备回退——勿当活代码引用。
    OnSideToolRunToBp(t, *) {
        if (!IsObject(this._sideTree))
            return
        this._sideTree.Activate(t)
        ed := this._sideTree.ActiveEditor()
        if (!IsObject(ed))
            ed := this._sideTree.Ensure(t)
        if (!IsObject(ed))
            return
        ed.ContinueRun()
    }

    _FirstSideTreeItem(tableItem) {
        if (!IsObject(tableItem))
            return ""
        if (tableItem.Folds.Length >= 1) {
            fold := tableItem.Folds[1]
            for item in tableItem.Items {
                if (item.FoldID == fold.ID)
                    return item
            }
        }
        return tableItem.Items.Length >= 1 ? tableItem.Items[1] : ""
    }

    _SelectFirstSideTreeItem(t) {
        if (t < 1 || t > MySoftData.TableInfo.Length)
            return
        item := this._FirstSideTreeItem(MySoftData.TableInfo[t])
        if (!item)
            return
        this._sideTreeSel[t] := item.ID
        this._ApplyRowSel(t, GetItemIndexInTable(MySoftData.TableInfo[t], item.ID))
    }

    _ResolveSideTreeItem(t) {
        if (t < 1 || t > MySoftData.TableInfo.Length)
            return ""
        tableItem := MySoftData.TableInfo[t]
        id := this._sideTreeSel.Has(t) ? this._sideTreeSel[t] : ""
        if (id == "")
            return ""
        item := tableItem.GetItem(id)
        if (item && GetItemFoldData(tableItem, GetItemIndexInTable(tableItem, item.ID)).kind == "Replace")
            return ""
        return item
    }

    SelectSideTreeItem(t, index, openPanel := true, deferTree := false, *) {
        if (t < 1 || t > MySoftData.TableInfo.Length)
            return
        tableItem := MySoftData.TableInfo[t]
        if (index < 1 || index > tableItem.Items.Length)
            return
        item := tableItem.Items[index]
        if (!item)
            return
        if (GetItemFoldData(tableItem, index).kind == "Replace") {
            this._sideTreeSel[t] := item.ID
            this._ApplyRowSel(t, index)
            if (this._IsAiPanelOpen() && this.sidePanelMode == "逻辑树")
                SetTimer(ObjBindMethod(this, "RefreshSideTree", t), -1)
            return
        }
        ; 事件回调会把 state 传到 openPanel；只有显式 false 才不展开
        doOpen := (openPanel != false && openPanel != 0)
        opened := false
        if (doOpen && (!this._IsAiPanelOpen() || this.sidePanelMode != "逻辑树")) {
            wasOpen := this._IsAiPanelOpen()
            this.aiAssistOpen := true
            this._SetSidePanelMode("逻辑树")
            if (!wasOpen)
                this._ApplyAiPanelUi()
            this._ApplySidePanelMode()
            opened := true
        }
        same := this._sideTreeSel.Has(t) && this._sideTreeSel[t] == item.ID
        this._sideTreeSel[t] := item.ID
        this._ApplyRowSel(t, index)
        if (this._IsAiPanelOpen() && this.sidePanelMode == "逻辑树" && (!same || opened)) {
            if (deferTree == true)
                SetTimer(ObjBindMethod(this, "RefreshSideTree", t), -1)
            else
                this.RefreshSideTree(t)
        }
    }

    ; 双击宏始终展开右侧逻辑树，并显示该宏。
    OpenMacroTree(t, index) {
        tableItem := MySoftData.TableInfo[t]
        if (GetItemFoldData(tableItem, index).kind == "Replace") {
            SetTimer(OnItemEditReplaceKey.Bind(tableItem, index), -1)
            return
        }
        this.SelectSideTreeItem(t, index, true)
    }

    _ApplyRowSel(t, index) {
        if (t < 1)
            return
        if (this._useVirtual.Has(t) && IsObject(this._vl)) {
            this._vl.SetRowSel(t, index)
            return
        }
        if (this._rowSelIdx.Has(t)) {
            old := this._rowSelIdx[t]
            if (old != index && old >= 1)
                this._SetItemRowSelChrome(t, old, false)
        }
        if (index >= 1) {
            this._SetItemRowSelChrome(t, index, true)
            this._rowSelIdx[t] := index
        } else {
            this._rowSelIdx[t] := 0
        }
    }

    _SetItemRowSelChrome(t, i, on) {
        if (!this._IsRendered(t, i))
            return
        tableItem := MySoftData.TableInfo[t]
        item := (i >= 1 && i <= tableItem.Items.Length) ? tableItem.Items[i] : ""
        if (on) {
            this.ui.Update("ItemCard_" t "_" i, "Background", "{DynamicResource TabSelBg}")
            this.ui.Update("RowSelDot_" t "_" i, "Visibility", "Visible")
        } else {
            bg := (item && (item.Forbid || GetItemFoldForbidState(tableItem, i))) ? "{DynamicResource ListRowForbidBg}" : "{DynamicResource ControlBg}"
            this.ui.Update("ItemCard_" t "_" i, "Background", bg)
            this.ui.Update("RowSelDot_" t "_" i, "Visibility", "Collapsed")
        }
    }

    _SyncSideModeBtn(t, isTree) {
        this._PaintSideModeBtn("BtnSideModeAi_" t, !isTree, "first")
        this._PaintSideModeBtn("BtnSideModeTree_" t, isTree, "last")
    }

    _PaintSideModeBtn(name, on, which) {
        tag := (which == "last") ? (on ? "sel-last" : "last") : (on ? "sel-first" : "first")
        try this.ui.Update(name, "Tag", tag)
    }
