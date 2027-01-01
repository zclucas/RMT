
    ; 取得 parent 的第 N 個直接子節點（1-based）。
    GetNthChildItem(parentID, wantedIndex) {
        if (!parentID || wantedIndex < 1)
            return 0

        childID := this.MacroTreeViewCon.GetChild(parentID)
        index := 1
        while (childID) {
            if (index == wantedIndex)
                return childID
            index += 1
            childID := this.MacroTreeViewCon.GetNext(childID)
        }
        return 0
    }

    ; 取得 branch 下第 N 條真正宏指令，忽略 ⎖ 控制項。
    GetNthCommandChild(parentID, wantedIndex) {
        if (!parentID || wantedIndex < 1)
            return 0

        childID := this.MacroTreeViewCon.GetChild(parentID)
        index := 1
        while (childID) {
            text := this.MacroTreeViewCon.GetText(childID)
            if (text != "" && SubStr(text, 1, 1) != "⎖") {
                if (index == wantedIndex)
                    return childID
                index += 1
            }
            childID := this.MacroTreeViewCon.GetNext(childID)
        }
        return 0
    }

    OnSubNodeAddCmd(CommandStr) {
        if (this._IsReadOnlyBranch(this.CurItemID))
            return
        this._PushUndo()
        displayStr := MySoftData.FormatCmdJoyDisplay(CommandStr)
        iconStr := this.GetCmdIconStr(CommandStr)
        newItemID := this.MacroTreeViewCon.Add(displayStr, this.CurItemID, iconStr)
        this.TreeAddBranch(newItemID, CommandStr)
        macroStr := this.GetTreeMacroStr(this.CurItemID)

        RealItemID := this._BodyOwner(this.CurItemID)
        this.MacroTreeViewCon.Modify(this.CurItemID, "Expand")
        RealCommandStr := this.MacroTreeViewCon.GetText(RealItemID)
        this.SaveCommandData(RealCommandStr, macroStr, this.CurItemID)
        this._NotifyMacroChanged()
    }

    OnSubNodeEdit(nodeItemID, macroStr) {
        if (!this.MacroTreeViewCon.nodes.Has(nodeItemID) || this._IsReadOnlyBranch(nodeItemID))
            return false
        this._PushUndo()
        RealItemID := this._BodyOwner(nodeItemID)
        RealCommandStr := this.MacroTreeViewCon.GetText(RealItemID)
        macroStr := macroStr == "" ? " " : macroStr
        this.SaveCommandData(RealCommandStr, macroStr, nodeItemID)
        this.RefreshTree(RealItemID)
        this._NotifyMacroChanged()
        return true
    }

    ; F3：分支体子编辑器回写入口 —— 先回写分支体宏文本（同 OnSubNodeEdit），
    ; 再把该子编辑器本次新增的断点并入父树（父树已 RefreshTree，新节点就位，标记可命中）。
    _OnSubEditorSure(parentID, owner, branchIndex, label, macroStr, srcEd) {
        ; 每次应用都会重建子节点。校验父节点身份，避免旧窗口写到同 ID 的新指令。
        tree := this.MacroTreeViewCon
        if !IsObject(tree) || tree.nodes.Get(parentID, "") != owner
            || !(nodeID := this.GetNthChildItem(parentID, branchIndex))
            || tree.GetText(nodeID) != label || !this.OnSubNodeEdit(nodeID, macroStr)
            throw Error(GetLang("宏不存在"))
        if IsObject(srcEd)
            this._IngestChildBreakpoints(srcEd.GetTreeBreakpoints())
    }

    ; F3：把「子编辑器（分支体）」新增的断点并入本编辑器树并落盘/上报。
    ; 采用「并集」语义：只新增命中签名的标记，绝不覆盖其他分支已有签名（呼应扁平签名模型）。
    _IngestChildBreakpoints(bpStr) {
        if (bpStr == "")
            return
        this._ApplyBreakpoints(bpStr)
        this._bpStr := this.GetTreeBreakpoints()
        if (IsObject(this.OnBpChanged))
            try this.OnBpChanged.Call(this._bpStr)
    }

    ExpandAll() {
        this.MacroTreeViewCon.Opt("-Redraw")
        rootItemID := this.MacroTreeViewCon.GetNext(0)
        while (rootItemID) {
            this.MacroTreeViewCon.Modify(rootItemID, "Expand")
            this.TreeExpandRecursive(rootItemID)
            rootItemID := this.MacroTreeViewCon.GetNext(rootItemID)
        }
        this.MacroTreeViewCon.Opt("+Redraw")
    }

    TreeExpandRecursive(ItemID) {
        childID := this.MacroTreeViewCon.GetChild(ItemID)
        while (childID) {
            this.MacroTreeViewCon.Modify(childID, "Expand")
            this.TreeExpandRecursive(childID)
            childID := this.MacroTreeViewCon.GetNext(childID)
        }
    }

    CollapseAll() {
        this.MacroTreeViewCon.Opt("-Redraw")
        itemID := this.MacroTreeViewCon.GetNext(0)
        while (itemID) {
            this.TreeCollapse(itemID)
            itemID := this.MacroTreeViewCon.GetNext(itemID)
        }
        this.MacroTreeViewCon.Opt("+Redraw")
    }

    TreeCollapse(ItemID) {
        childID := this.MacroTreeViewCon.GetChild(ItemID)
        while (childID) {
            this.TreeCollapse(childID)
            childID := this.MacroTreeViewCon.GetNext(childID)
        }
        ; 分栏没有独立的真/假展开箭头，只折叠它们的父指令。
        tree := this.MacroTreeViewCon
        node := tree.nodes[ItemID]
        if (tree.GetChild(ItemID) && tree._SplitBranchForNode(node) != node)
            tree.Modify(ItemID, "Collapse")
    }

    GetTreeMacroStr(ItemID) {
        tree := this.MacroTreeViewCon
        if (ItemID && !tree.nodes.Has(ItemID))
            return ""
        siblings := ItemID ? tree.nodes[ItemID].children : tree.roots
        ; 同一批次内复用手柄显示名的逆转换，快照仍按当前节点顺序生成。
        cache := Map(), macroStr := ""
        for node in siblings {
            text := node.text
            if (text == "" || SubStr(text, 1, 1) == "⎖")
                continue
            if cache.Has(text)
                cmd := cache[text]
            else {
                cmd := MySoftData.ParseCmdJoyDisplay(CmdStripCurPos(text))
                if (siblings.Length >= 512 && cache.Count < 2048)
                    cache[text] := cmd
            }
            macroStr .= cmd ","
        }
        return Trim(macroStr, ",")
    }

    ; ==================== 多選複製 ====================

    SetSingleMultiSelection(itemID) {
        this.ClearMultiSelection()
        if (!itemID)
            return
        this.SetMultiSelected(itemID, true)
        this.MultiSelectAnchor := itemID
    }

    SetMultiSelected(itemID, isSelected) {
        if (!itemID || this._IsReadOnlyBranch(itemID))
            return

        if (isSelected) {
            try this.MacroTreeViewCon.Modify(itemID, "Check")
            catch
                return
            this.MultiSelectItems[itemID] := true
        } else {
            try this.MacroTreeViewCon.Modify(itemID, "-Check")
            this.MultiSelectItems.Delete(itemID)
        }
        TreeTargetPreview.SelectNode(this, isSelected ? itemID : 0)
    }

    ClearMultiSelection() {
        TreeTargetPreview.Stop(this)
        if (!IsObject(this.MultiSelectItems))
            this.MultiSelectItems := Map()
        if (this.MultiSelectItems.Count == 0) {
            this.MultiSelectAnchor := 0
            return
        }

        tree := this.MacroTreeViewCon
        if (this.MultiSelectItems.Count >= 32) {
            for id in this.MultiSelectItems
                if tree.nodes.Has(id)
                    tree.nodes[id].checked := false
            tree.RefreshChecks(this.MultiSelectItems)
        } else {
            for id in this.MultiSelectItems
                tree.Modify(id, "-Check")
        }
        this.MultiSelectItems.Clear()
        this.MultiSelectAnchor := 0
    }

    ToggleMultiSelection(itemID) {
        if (!itemID)
            return

        ; 多選必須維持在同一層級。
        ; 不同 Parent 的 Ctrl+Click 直接改成單選，避免刪除時 RefreshTree 讓其他 ItemID 失效。
        if (!this.MultiSelectItems.Has(itemID)
            && this.MultiSelectAnchor
            && this.MacroTreeViewCon.GetParent(this.MultiSelectAnchor) != this.MacroTreeViewCon.GetParent(itemID)) {
            this.SetSingleMultiSelection(itemID)
            return
        }

        if (this.MultiSelectItems.Has(itemID))
            this.SetMultiSelected(itemID, false)
        else
            this.SetMultiSelected(itemID, true)
        this.MultiSelectAnchor := itemID
    }

    SelectMultiRange(anchorID, itemID) {
        if (!anchorID || !itemID) {
            this.SetSingleMultiSelection(itemID)
            return
        }

        if (this.MacroTreeViewCon.GetParent(anchorID) != this.MacroTreeViewCon.GetParent(itemID)) {
            this.SetSingleMultiSelection(itemID)
            return
        }

        tree := this.MacroTreeViewCon
        if (!tree.nodes.Has(anchorID) || !tree.nodes.Has(itemID))
            return
        anchor := tree.nodes[anchorID], target := tree.nodes[itemID]
        siblings := anchor.parent ? anchor.parent.children : tree.roots
        first := Min(anchor.siblingIndex, target.siblingIndex)
        count := Abs(anchor.siblingIndex - target.siblingIndex) + 1
        this.ClearMultiSelection()
        loop count {
            node := siblings[first + A_Index - 1]
            if (node.readOnlyHint != "")
                continue
            if (count < 32)
                this.SetMultiSelected(node.id, true)
            else {
                node.checked := true
                this.MultiSelectItems[node.id] := true
            }
        }
        if (count >= 32)
            tree.RefreshChecks(this.MultiSelectItems)
        this.MultiSelectAnchor := anchorID
    }

    GetMultiSelectedItems() {
        result := []
        if this.MultiSelectItems.Count
            this._CollectCheckedItems(0, &result)
        return result
    }

    _CollectCheckedItems(parentID, &result) {
        itemID := parentID == 0 ? this.MacroTreeViewCon.GetNext(0) : this.MacroTreeViewCon.GetChild(parentID)
        while (itemID) {
            if (this.MultiSelectItems.Has(itemID))
                result.Push(itemID)
            this._CollectCheckedItems(itemID, &result)
            itemID := this.MacroTreeViewCon.GetNext(itemID)
        }
    }

    GetCmdIconStr(cmdStr) {
        paramArr := StrSplit(cmdStr, "_", , 2)
        paramArr[1] := GetCmdStr(paramArr[1])

        textOnly := RegExReplace(paramArr[1], "\d+")
        ; 主窗口预览直接接收存档指令名，树节点通常已转换为本地显示名。
        if (!this.CmdIconFileMap.Has(textOnly))
            textOnly := GetLang(GetCommandKey(textOnly))
        if (this.CmdIconFileMap.Has(textOnly)) {
            rel := this.CmdIconFileMap[textOnly]
            if (!this.HasOwnProp("_cmdIconPaths"))
                this._cmdIconPaths := Map()
            if (!this._cmdIconPaths.Has(rel)) {
                full := RmtPaths.App(rel)
                this._cmdIconPaths[rel] := FileExist(full) ? RmtPaths.ImageSource(full) : ""
            }
            return this._cmdIconPaths[rel]
        }
        return ""
    }
