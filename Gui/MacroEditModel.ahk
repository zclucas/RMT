#Requires AutoHotkey v2.0
#Include ..\Main\Util\XamlText.ahk

; =====================================================================
; MacroEditGui 的 XAML 迁移基础：节点模型 + 原生 TreeView 兼容适配器
;
; 思路：MacroEditGui 约 1800 行逻辑直接调用原生 AHK TreeView API
; （Add/Delete/Modify/GetText/GetParent/GetChild/GetNext/GetPrev），
; 用 MacroTreeAdapter 把这些调用翻译到内存节点树（MacroEditNode），
; 视图用 WPF TreeView 全量重建 + SelectByTag 恢复选中，从而让现有
; 逻辑层基本原样保留。
;
; ponytail: 全量重建（宏体量千条内无感），后续若超大宏卡顿再改增量。
; =====================================================================

class MacroEditNode {
    __New(id, text, icon, parent := "") {
        this.id := id
        this.text := text          ; 显示文本（含 ⭐/🚫/→/⎖ 前缀）
        this.icon := icon          ; 图标文件绝对路径（/ 分隔）
        this.parent := parent
        this.siblingIndex := 0
        this.children := []
        this.readOnlyHint := ""     ; 仅用于显示，保留分支名称供配对
        this.checked := false      ; 多选标记
        this.expanded := true      ; 展开状态
        this.splitView := "both"   ; 真假分栏：both / true / false
        this.dropTarget := false   ; 拖拽临时分支保持树形，避免拖动中切换分栏布局
        this.debugCur := false     ; 调试当前位置（→）标记：纯瞬态内存字段，绝不写入 node.text
        this.debugBp := false      ; 断点标记：纯瞬态内存字段，绝不写入 node.text（独立 Brk_ 图标通道）
    }
}

class MacroTreeAdapter {
    __New(ui, treeName, splitLevels := 3) {
        this.splitLevels := splitLevels
        this.compactRows := false
        this._renderPairs := ""
        this._renderBlocks := ""
        this.ui := ui
        this.treeName := treeName
        this.nodes := Map()        ; id → MacroEditNode
        this.roots := []           ; 根节点数组
        this._seq := 0
        this._redrawSuspended := false
        this._visible := false
        this._iconMap := Map()     ; "IconN" → 文件路径（兼容旧调用）
        this._events := Map()      ; 事件名 → 回调（右键/双击，P5 接线）
        this._suppressRender := false  ; 拖拽期间禁止全量重建
        this._splitRenderPending := false
        this._rendering := false
        this.rootSlot := 20            ; 根节点与分支箭头统一使用 20 像素方形区域
        this.cardPad := "2,0,6,0"      ; 卡片左右内边距
    }

    Hwnd {
        get => (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    Visible {
        get => this._visible
        set {
            this._visible := value
            if (IsObject(this.ui))
                this.ui.Update(this.treeName, "Visibility", value ? "Visible" : "Collapsed")
        }
    }

    SetImageList(id) {
        ; 图标嵌入节点 Header，图片列表无用
    }

    SetIconMap(iconMap) {
        this._iconMap := iconMap
        if (!this.compactRows)
            return
        ; 每个窗口只发送一次字体和图标表。路径中允许空格，Windows 文件名不含竖线。
        this._rowIcons := Map()
        assets := this._JoyListFont(false)
        for key, rel in iconMap {
            path := RmtPaths.AppImage(rel)
            if (this._rowIcons.Has(path))
                continue
            this._rowIcons[path] := key
            assets .= "|" key "|" path
        }
        this.ui.Update(this.treeName, "MacroRowAssets", StrReplace(assets, "&", "&amp;"))
    }

    Opt(options) {
        if (InStr(options, "-Redraw"))
            this._redrawSuspended := true
        else if (InStr(options, "+Redraw")) {
            this._redrawSuspended := false
            this.Render()
        }
    }

    Focus() {
        if (IsObject(this.ui))
            this.ui.Update(this.treeName, "Focus", "True")
    }

    OnEvent(event, callback) {
        this._events[event] := callback
    }

    ; ---------------- 遍历（id 为节点 id 字符串；0 表示根） ----------------

    GetParent(id) {
        if (id == 0)
            return 0
        node := this.nodes.Has(id) ? this.nodes[id] : ""
        return (node && node.parent) ? node.parent.id : 0
    }

    GetChild(id) {
        if (id == 0)
            return this.roots.Length ? this.roots[1].id : 0
        node := this.nodes.Has(id) ? this.nodes[id] : ""
        return (node && node.children.Length) ? node.children[1].id : 0
    }

    GetNext(id) {
        if (id == 0)
            return this.roots.Length ? this.roots[1].id : 0
        node := this.nodes.Has(id) ? this.nodes[id] : ""
        if (!node)
            return 0
        siblings := node.parent ? node.parent.children : this.roots
        i := node.siblingIndex
        return (i > 0 && i < siblings.Length) ? siblings[i + 1].id : 0
    }

    GetPrev(id) {
        if (id == 0)
            return 0
        node := this.nodes.Has(id) ? this.nodes[id] : ""
        if (!node)
            return 0
        siblings := node.parent ? node.parent.children : this.roots
        i := node.siblingIndex
        return i > 1 ? siblings[i - 1].id : 0
    }

    GetText(id) {
        if (id == 0)
            return ""
        node := this.nodes.Has(id) ? this.nodes[id] : ""
        return node ? node.text : ""
    }

    GetCount() {
        return this.nodes.Count
    }

    IsExpanded(id) {
        if (id == 0 || !this.nodes.Has(id))
            return false
        return this.nodes[id].expanded
    }

    ; ---------------- 修改 ----------------

    Modify(id, options := "", newText := "") {
        if (id == 0 || !this.nodes.Has(id))
            return
        node := this.nodes[id]
        if (newText != "") {
            node.text := newText
            ; 增量更新文本块，不整树重建
            if (IsObject(this.ui)) {
                this.ui.Update("Txt_" id, "Text", this._DisplayText(newText, node))
                try this.ui.Update("Dbg_" id, "Visibility", CmdIsDebug(newText) ? "Visible" : "Collapsed")
            }
            this._UpdateCheckMark(id)
        }
        ; 勾选只更新 ✓ 标记，不触发全量重渲染（避免点击闪烁/覆盖折叠）
        if (InStr(options, "Check") && !InStr(options, "-Check") && !node.checked) {
            node.checked := true
            this._UpdateCheckMark(id)
        } else if (InStr(options, "-Check") && node.checked) {
            node.checked := false
            this._UpdateCheckMark(id)
        }
        if (InStr(options, "Expand") && !node.expanded || InStr(options, "Collapse") && node.expanded)
            this._SetBranchView(node, !node.expanded, node.splitView)
        if (InStr(options, "Select"))
            this._Select(id)
    }

    ; 清空列表会重置滚动位置。只替换当前子树，分栏内的节点随最外层分栏一起更新。
    _SetBranchView(node, expanded, splitView) {
        if (this._redrawSuspended || this._suppressRender || !IsObject(this.ui) || !this._IsVisible(node)) {
            node.expanded := expanded, node.splitView := splitView
            return
        }
        ; 长树逐项移除会反复搜索、移动后续行，统一更新后定位原分支。
        if (this.nodes.Count > MacroTreeAdapter.SplitCommandLimit && node.children.Length && !this._rendering && !this._splitRenderPending) {
            node.expanded := expanded, node.splitView := splitView
            this.Render()
            this.ui.Update("CardBd_" node.id, "BringIntoView", "")
            return
        }
        if (this._rendering || this._splitRenderPending) {
            node.expanded := expanded, node.splitView := splitView
            this._ScheduleSplitRender()
            return
        }
        this._rendering := true
        try {
            owner := node
            while (IsObject(branch := this._SplitBranchForNode(owner)))
                owner := branch.parent
            start := this._FlatIndexOf(owner.id)
            oldRows := []
            this._CollectSplitRows(owner, &oldRows)
            ; 分栏 Tag 含显示模式，先记录旧值再切换。
            for i, row in oldRows
                oldRows[i] := row.HasOwnProp("true") ? this._SplitTag(row) : row.id
            node.expanded := expanded, node.splitView := splitView
            cards := []
            this._AppendVisibleCards(owner, this._Depth(owner), &cards, start)
            updates := []
            for tag in oldRows {
                updates.Push({ControlName: this.treeName, PropertyName: "RemoveItem", Value: tag})
                if (updates.Length >= 128) {
                    this.ui.BatchUpdate(updates)
                    updates := []
                }
            }
            ; 移除与首批插入一起提交，避免两次布局之间出现空行。
            this._BatchPushCards(cards, start, updates)
            if (Mod(cards.Length - oldRows.Length, 2))
                this._RefreshRowStripes(start + cards.Length)
        } finally {
            this._rendering := false
            if (this._splitRenderPending)
                SetTimer(ObjBindMethod(this, "_FlushSplitRender"), -1)
        }
    }

    ; 行数奇偶改变时只校正后续普通行的交替底色。
    _RefreshRowStripes(start) {
        rows := [], updates := []
        for root in this.roots
            this._CollectSplitRows(root, &rows)
        for i, row in rows {
            if (i <= start || row.HasOwnProp("true") || row.checked || this._NodeIsSkip(row) || IsObject(this._BlockCommentAncestor(row)))
                continue
            updates.Push({ControlName: "CardBd_" row.id, PropertyName: "Background", Value: this._CardBgXml(row, i - 1)})
            if (updates.Length >= 128) {
                this.ui.BatchUpdate(updates)
                updates := []
            }
        }
        if (updates.Length)
            this.ui.BatchUpdate(updates)
    }

    ; 调试当前位置（→）标记：只改节点字段并增量刷新 Cur_ 图标，绝不修改 node.text。
    ; 这样 → 不会经 GetTreeMacroStr / 快照 / 侧栏写回链路进入真实宏串（解 G1）。
    SetCurrentPos(id, on) {
        if (id == 0 || !this.nodes.Has(id))
            return
        node := this.nodes[id]
        node.debugCur := on ? true : false
        if (IsObject(this.ui))
            try this.ui.Update("Cur_" id, "Visibility", node.debugCur ? "Visible" : "Collapsed")
    }

    ; 断点标记：只改节点字段并增量刷新 Brk_ 图标，绝不修改 node.text。
    ; 与 SetCurrentPos / Dbg_ 一样走独立图标通道，零文本污染（解 G1 同类约束）。
    SetBreakPoint(id, on) {
        if (id == 0 || !this.nodes.Has(id))
            return
        node := this.nodes[id]
        if on
            this._hasDebugMarks := true
        node.debugBp := on ? true : false
        if (!this._redrawSuspended && IsObject(this.ui))
            try this.ui.Update("Brk_" id, "Visibility", node.debugBp ? "Visible" : "Collapsed")
    }

    ; 读取节点断点标记（字段，非文本）；不存在返回 false
    IsBreakPoint(id) {
        if (id == 0 || !this.nodes.Has(id))
            return false
        node := this.nodes[id]
        return (node.HasProp("debugBp") && node.debugBp) ? true : false
    }

    ; 范围选择只改变背景。一次取得可见行序号，避免逐项从树首搜索或重置滚动位置。
    RefreshChecks(ids) {
        if (!IsObject(this.ui) || this._redrawSuspended || !ids.Count)
            return
        rows := [], updates := []
        for root in this.roots
            this._CollectSplitRows(root, &rows)
        for i, row in rows {
            if row.HasOwnProp("true") {
                ; 同一分栏卡片内的子节点使用相同的交替底色。
                for branch in [row.true, row.false]
                    this._QueueBranchChecks(branch, ids, i - 1, &updates)
            } else if ids.Has(row.id)
                this._QueueCheck(row, i - 1, &updates)
        }
        if updates.Length
            this.ui.BatchUpdate(updates)
    }

    _QueueBranchChecks(node, ids, index, &updates) {
        if ids.Has(node.id)
            this._QueueCheck(node, index, &updates)
        if node.expanded
            for child in node.children
                this._QueueBranchChecks(child, ids, index, &updates)
    }

    _QueueCheck(node, index, &updates) {
        bg := this._CardBgXml(node, index, this._BlockCommentMeta(node))
        updates.Push({ControlName:"CardBd_" node.id, PropertyName:"Background", Value:bg})
        if (updates.Length >= 256) {
            this.ui.BatchUpdate(updates)
            updates := []
        }
    }

    _UpdateCheckMark(id) {
        if (!IsObject(this.ui) || !this.nodes.Has(id))
            return
        node := this.nodes[id]
        this.ui.Update("CardBd_" id, "Background", this._CardBgXml(node, this._FlatIndexOf(id), this._BlockCommentMeta(node)))
        try this.ui.Update("CardInner_" id, "Opacity", this._NodeIsSkip(node) ? "0.42" : "1")
    }

    Unselect() {
        if (IsObject(this.ui))
            try this.ui.Update(this.treeName, "SelectedIndex", "-1")
    }

    _NodeIsSkip(node) {
        return IsObject(node) && InStr(node.text, "🚫")
    }

    _CardBgXml(node, flatIdx := 0, blk := "") {
        if (IsObject(blk))
            return node.checked ? "#48" SubStr(blk.border, 2) : blk.bg
        if (node.checked)
            return "{DynamicResource TabSelBg}"
        if (this._NodeIsSkip(node))
            return "{DynamicResource ListRowForbidBg}"
        return ((flatIdx >= 0 && Mod(flatIdx, 2) == 0) ? "{DynamicResource DropdownBg}" : "{DynamicResource ListRowAltBg}")
    }

    _Select(id) {
        if (IsObject(this.ui))
            this.ui.Update(this.treeName, "SelectByTag", id)
    }

    ; 等插入与分栏重绘完成后，再定位两张相邻指令卡片。
    EnsureInsertedPairVisible(anchorID, insertedID) {
        SetTimer(ObjBindMethod(this, "_ShowInsertedPair", anchorID, insertedID), -1)
    }

    _ShowInsertedPair(anchorID, insertedID) {
        if (!IsObject(this.ui) || !this.ui.wpfHwnd
            || !this.nodes.Has(anchorID) || !this.nodes.Has(insertedID))
            return
        this.ui.BatchUpdate([
            {ControlName: "CardBd_" anchorID, PropertyName: "BringIntoView", Value: ""},
            {ControlName: "CardBd_" insertedID, PropertyName: "BringIntoView", Value: ""}
        ])
    }

    ; ---------------- 添加 ----------------

    Add(text, parentID := 0, options := "", dropTarget := false) {
        ; 插入位置是可选首项，剩下的图标绝对路径可能含空格。
        opts := RegExMatch(options, "^(First|n\d+) ") ? StrSplit(options, A_Space, , 2) : [Trim(options)]
        insertBefore := false
        insertAfterId := ""
        icon := ""
        for token in opts {
            if (token == "First")
                insertBefore := true
            else if (token != "" && this.nodes.Has(token))
                insertAfterId := token
            else if (token != "")
                icon := this._ResolveIcon(token)
        }
        this._seq += 1
        id := "n" this._seq
        node := MacroEditNode(id, text, icon)
        node.dropTarget := dropTarget
        this.nodes[id] := node
        ; 父节点由叶变父（0→1 子）需补展开箭头，整树重建一次；其余增量插入
        parentWasLeaf := (parentID != 0 && this.nodes.Has(parentID) && this.nodes[parentID].children.Length == 0)
        if (parentID != 0 && this.nodes.Has(parentID)) {
            node.parent := this.nodes[parentID]
            this._InsertInto(node.parent.children, node, insertBefore, insertAfterId)
        } else {
            this._InsertInto(this.roots, node, insertBefore, insertAfterId)
        }
        if (!this._redrawSuspended) {
            if (this._NeedsGroupRender(node)) {
                this._ScheduleSplitRender()
                return id
            }
            if (parentWasLeaf)
                this._UpdateArrow(parentID)
            if (this._IsVisible(node)) {
                idx := this._FlatIndexOf(id)
                branch := node.dropTarget ? this._SplitBranchForNode(node) : ""
                if (IsObject(branch))
                    this._InsertSplitDropCards(branch, node)
                else if (idx >= 0)
                    this.ui.Update(this.treeName, "InsertXamlItem", idx "|" this._BuildCardXml(node, this._Depth(node), idx))
                    if (this.treeName == "MacroTree")
                        this._UpdateJumpArrows()
                else
                    this.Render()
            }
        }
        return id
    }

    ; 初次建树已暂停绘制。仅复用已解析叶子的文字和图标，独立分配节点和视图状态。
    AddRootLeaf(text, icon) {
        id := "n" (++this._seq)
        node := MacroEditNode(id,text,icon)
        this.nodes[id] := node
        this.roots.Push(node)
        node.siblingIndex := this.roots.Length
        return id
    }

    ; 批量建出根节点及分支，再一次定位并插入新增卡片。
    InsertRootCommands(cmds, anchorID, buildBranch, getIcon) {
        oldCount := this.roots.Length
        insertAt := anchorID ? this.nodes[anchorID].siblingIndex + 1 : oldCount + 1
        wasSuspended := this._redrawSuspended
        this._redrawSuspended := true
        try {
            for cmd in cmds {
                id := this.Add(MySoftData.FormatCmdJoyDisplay(cmd), 0, getIcon.Call(cmd))
                buildBranch.Call(id, cmd)
            }
        } finally {
            this._redrawSuspended := wasSuspended
            if (this.roots.Length > oldCount) {
                this._MoveAppendedRoots(insertAt, oldCount)
                if (!wasSuspended)
                    this._RenderInsertedRoots(insertAt, this.roots.Length - oldCount)
            }
        }
        return this.roots[insertAt].id
    }

    _MoveAppendedRoots(insertAt, oldCount) {
        if (insertAt > oldCount)
            return
        oldRoots := this.roots
        this.roots := []
        loop insertAt - 1
            this.roots.Push(oldRoots[A_Index])
        loop oldRoots.Length - oldCount
            this.roots.Push(oldRoots[oldCount + A_Index])
        loop oldCount - insertAt + 1
            this.roots.Push(oldRoots[insertAt + A_Index - 1])
        this._ReindexFrom(this.roots, insertAt)
    }

    _RenderInsertedRoots(insertAt, count) {
        ; 大批插入不逐条搬移 WPF 列表余下的行。调用方随后定位到首条新增指令。
        if (count >= 512 && (insertAt + count <= this.roots.Length || count >= this.roots.Length // 2)) {
            this.Render()
            return
        }
        start := this._FlatIndexOf(this.roots[insertAt].id)
        cards := []
        loop count
            this._AppendVisibleCards(this.roots[insertAt + A_Index - 1], 0, &cards, start)
        this._BatchPushCards(cards, start)
    }

    _InsertInto(arr, node, insertBefore, insertAfterId) {
        index := arr.Length + 1
        if (insertBefore)
            index := 1
        else if (insertAfterId != "") {
            after := this.nodes[insertAfterId]
            if (node.parent == after.parent)
                index := after.siblingIndex + 1
        }
        arr.InsertAt(index, node)
        this._ReindexFrom(arr, index)
    }

    ; 直接移动原子树，保留折叠状态、断点和节点 ID。
    MoveNode(id, parentID, targetID, mode) {
        node := this.nodes[id]
        old := node.parent ? node.parent.children : this.roots
        old.RemoveAt(node.siblingIndex)
        this._ReindexFrom(old, node.siblingIndex)
        node.parent := parentID ? this.nodes[parentID] : ""
        dest := node.parent ? node.parent.children : this.roots
        index := mode == 5 ? 1 : mode == 1 ? dest.Length + 1
            : this.nodes[targetID].siblingIndex + (mode == 4 ? 1 : 0)
        dest.InsertAt(index, node)
        this._ReindexFrom(dest, index)
        if (node.parent)
            node.parent.expanded := true
        this.Render()
    }

    _ReindexFrom(arr, index) {
        Loop arr.Length - index + 1
            arr[index + A_Index - 1].siblingIndex := index + A_Index - 1
    }

    _ResolveIcon(token) {
        return this._iconMap.Has(token) ? this._iconMap[token] : token
    }

    ; ---------------- 删除 ----------------

    ; 同层批量删除只压缩一次数组，保留未删除节点及其断点、展开状态。
    DeleteSiblings(ids) {
        if (ids.Length < 32) {
            loop ids.Length
                this.Delete(ids[ids.Length - A_Index + 1])
            return
        }
        parent := this.nodes[ids[1]].parent
        siblings := parent ? parent.children : this.roots
        removed := Map()
        for id in ids
            removed[id] := true
        kept := []
        for node in siblings {
            if removed.Has(node.id)
                this._RemoveRecursive(node)
            else {
                kept.Push(node)
                node.siblingIndex := kept.Length
            }
        }
        if parent
            parent.children := kept
        else
            this.roots := kept
        ; 子层在写回配置后由 RefreshTree 统一刷新。
        if !parent
            this.Render()
    }

    __Delete() {
        this._ReleaseBranches()
    }

    ; AHK 引用计数无法自动回收父子环。整树替换前断开子数组。
    _ReleaseBranches() {
        if (this.nodes.Count > this.roots.Length)
            for id, node in this.nodes
                if node.children.Length
                    node.children := []
    }

    Delete(id := "") {
        ; 原生 Delete() 无参 = 清空整棵
        if (id == "") {
            this._ReleaseBranches()
            this.nodes := Map()
            this.roots := []
            if (!this._redrawSuspended)
                this.Render()
            return
        }
        if (!this.nodes.Has(id))
            return
        node := this.nodes[id]
        splitBranch := node.dropTarget ? this._SplitBranchForNode(node) : ""
        ; 在断开子树前判断是否需整组刷新，避免逐项移除超长分支。
        grouped := !this._redrawSuspended && (this._NeedsGroupRender(node)
            || (node.children.Length && this.nodes.Count > MacroTreeAdapter.SplitCommandLimit && !node.dropTarget))
        visibleIds := []
        if (!this._redrawSuspended && !grouped && this._IsVisible(node))
            this._CollectVisibleIds(node, &visibleIds)
        ; 父节点由父变叶（1→0 子）需去箭头，整树重建一次
        parentBecomesLeaf := (node.parent && node.parent.children.Length == 1)
        siblings := node.parent ? node.parent.children : this.roots
        siblings.RemoveAt(node.siblingIndex)
        this._ReindexFrom(siblings, node.siblingIndex)
        this._RemoveRecursive(node)
        if (!this._redrawSuspended) {
            if grouped {
                this._ScheduleSplitRender()
                return
            }
            if (parentBecomesLeaf && node.parent)
                this._UpdateArrow(node.parent.id)
            for vid in visibleIds
                this.ui.Update(IsObject(splitBranch) ? "SplitItems_" splitBranch.id : this.treeName, "RemoveItem", vid)
        }
    }

    _RemoveRecursive(node) {
        for child in node.children
            this._RemoveRecursive(child)
        if node.children.Length
            node.children := []
        this.nodes.Delete(node.id)
    }

    ; ---------------- 渲染 ----------------

    Render() {
        if (!IsObject(this.ui) || this._redrawSuspended || this._suppressRender)
            return
        if (this._rendering) {
            this._splitRenderPending := true
            return
        }
        this._rendering := true
        this._splitRenderPending := false
        try {
            ; 清空与后续分块推送之间不能插入另一次重绘，否则两批卡片会叠加。
            cards := []
            ; 祖先的真假分支和区块归属只在本次遍历中复用，增删、移动后重新计算。
            this._renderPairs := Map()
            this._renderBlocks := Map()
            try {
                cache := Map()
                for root in this.roots {
                    if (this.compactRows && this.roots.Length>=512 && !root.children.Length
                        && !root.debugBp && !root.debugCur && !root.dropTarget && root.readOnlyHint==""
                        && RegExMatch(root.text,"^(?:🚫)?(按键|间隔|手柄|移动|增量移动)_")) {
                        key := root.checked "|" Mod(cards.Length,2) "|" root.icon "|" root.text
                        if cache.Has(key) {
                            cards.Push(root.id cache[key])
                            continue
                        }
                        card := this._BuildCardXml(root,0,cards.Length,true)
                        if cache.Count<4096 && SubStr(card,1,1)!="<"
                            cache[key] := SubStr(card,StrLen(root.id)+1)
                        cards.Push(card)
                    } else
                        this._AppendVisibleCards(root, 0, &cards)
                }
            } finally {
                this._renderPairs := ""
                this._renderBlocks := ""
            }
            this.ui.Update(this.treeName, "ClearItems", "")
            ; 重建长树时各分包只填充数据，全部到齐后再让 WPF 测量一次。
            stage := this.compactRows && this.treeName == "MacroTree" && cards.Length >= 2000
            if stage
                this.ui.Update(this.treeName, "BeginMacroRows", cards.Length)
            this._BatchPushCards(cards)
            if stage
                this.ui.Update(this.treeName, "EndMacroRows", cards.Length)
            if (this.treeName == "MacroTree")
                this._UpdateJumpArrows()
        } finally {
            this._rendering := false
            if (this._splitRenderPending)
                SetTimer(ObjBindMethod(this, "_FlushSplitRender"), -1)
        }
    }

    _CollectVisibleForArrows(node, depth, flat) {
        flat.Push({node: node, depth: depth})
        if (node.expanded && node.children.Length) {
            for child in node.children
                this._CollectVisibleForArrows(child, depth + 1, flat)
        }
    }

    _UpdateJumpArrows() {
        if !(this.ui is XAMLHost)
            return
        flat := []
        for root in this.roots
            this._CollectVisibleForArrows(root, 0, flat)
        pairs := []
        for idx, item in flat {
            node := item.node
            arr := StrSplit(node.text, "_")
            cmdKey := GetLangKey(arr[1])
            if (cmdKey == "")
                cmdKey := arr[1]
            if (cmdKey != "流程控制")
                continue
            if (arr.Length < 2)
                continue
            action := GetLangKey(arr[2])
            if (action == "")
                action := arr[2]
            levels := (arr.Length >= 3 && IsInteger(arr[3]) && Integer(arr[3]) >= 1) ? Integer(arr[3]) : 1

            targetNode := this._FindJumpTargetNode(node, action, levels)
            if !IsObject(targetNode)
                continue
            toIdx := -1
            toDepth := 0
            if (action == "循环-跳过本轮") {
                for j, it2 in flat {
                    if (it2.node == targetNode) {
                        toIdx := j - 1
                        toDepth := it2.depth
                        break
                    }
                }
            } else {
                ; 跳出：定位到目标结构最后一个可见子节点之后（若无则指向目标本身）
                lastSub := -1
                targetDepth := -1
                for j, it2 in flat {
                    if (it2.node == targetNode) {
                        lastSub := j - 1
                        targetDepth := it2.depth
                        continue
                    }
                    if (lastSub >= 0) {
                        if (it2.depth > targetDepth)
                            lastSub := j - 1
                        else
                            break
                    }
                }
                if (lastSub >= 0) {
                    toIdx := (lastSub + 1 < flat.Length) ? (lastSub + 1) : lastSub
                    toDepth := flat[toIdx + 1].depth
                }
            }
            if (toIdx >= 0)
                pairs.Push((idx - 1) ":" toIdx ":" item.depth ":" toDepth)
        }
        payload := ""
        for k, p in pairs
            payload .= (k > 1 ? ";" : "") p
        try this.ui.Update(this.treeName, "JumpArrows", payload)
    }

    _FindJumpTargetNode(node, action, levels) {
        cur := node.parent
        rem := levels
        while IsObject(cur) {
            key := GetCommandKey(GetCmdOnlyText(cur.text))
            matched := false
            if (action == "循环-跳过本轮" || action == "循环-跳出")
                matched := (key == "循环")
            else if (action == "分支-跳出")
                matched := (key == "如果" || key == "如果Pro" || key == "搜索" || key == "搜索Pro" || key == "搜索All" || key == "搜索Combo" || key == "YOLO")
            else if (action == "区块-跳出")
                matched := (key == "区块注释")
            if (matched) {
                rem -= 1
                if (rem <= 0)
                    return cur
            }
            cur := cur.parent
        }
        return ""
    }

    ; 批量推送时以约 36 KB 为目标分包，避免单次更新长时间占用界面线程。
    _BatchPushCards(cards, insertAt := -1, chunk := unset) {
        if (!IsSet(chunk))
            chunk := []
        chunkBytes := 0
        maxBytes := 36000
        ; 大批追加时用记录分隔符合并，重复行只传本包模板序号。插入、分栏仍走原协议。
        pack := this.treeName=="MacroTree" && insertAt<0 && cards.Length>=512
        rows := "", templates := Map(), sep := Chr(30)
        for xml in cards {
            if (xml == "")
                continue
            if pack && SubStr(xml,1,1)!="<" && !InStr(xml,sep) {
                cut := InStr(xml,"|"), data := SubStr(xml,cut+1)
                if templates.Has(data)
                    xml := SubStr(xml,1,cut) templates[data]
                else
                    templates[data] := templates.Count+1
                rows .= (rows=="" ? "" : sep) xml
                chunkBytes += StrPut(xml,"UTF-8")
                if chunkBytes<maxBytes
                    continue
            }
            if rows!="" {
                chunk.Push({ControlName:this.treeName,PropertyName:"MacroRows",Value:rows})
                rows := "", templates := Map()
                if chunkBytes>=maxBytes {
                    this.ui.BatchUpdate(chunk)
                    chunk := [], chunkBytes := 0
                    continue
                }
            }
            if (SubStr(xml, 1, 1) != "<") {
                chunk.Push({ControlName: this.treeName, PropertyName: "MacroRow", Value: insertAt "|" xml})
                if (insertAt >= 0)
                    insertAt += 1
            } else if (insertAt >= 0) {
                chunk.Push({ControlName: this.treeName, PropertyName: "InsertXamlItem", Value: insertAt "|" xml})
                insertAt += 1
            } else {
                chunk.Push({ControlName: this.treeName, PropertyName: "AddXamlItem", Value: xml})
            }
            chunkBytes += StrPut(xml, "UTF-8") - 1
            if (chunkBytes >= maxBytes) {
                if (chunk.Length > 0)
                    this.ui.BatchUpdate(chunk)
                chunk := []
                chunkBytes := 0
            }
        }
        if rows!=""
            chunk.Push({ControlName:this.treeName,PropertyName:"MacroRows",Value:rows})
        if (chunk.Length > 0)
            this.ui.BatchUpdate(chunk)
    }

    ; 分栏中的临时落点直接插入列内，避免重建包含拖拽源的分栏卡片。
    _SplitBranchForNode(node) {
        p := node
        while (IsObject(p.parent)) {
            owner := p.parent
            if (this._ShouldUseSplit(owner)) {
                pair := this._FindTrueFalsePair(owner)
                if (p == pair.true || p == pair.false)
                    return p
            }
            p := owner
        }
        return ""
    }

    _InsertSplitDropCards(branch, node, includeDescendants := false) {
        rows := this._BranchColumnRows(branch)
        for idx, row in rows {
            if (row != node)
                continue
            inserted := [node]
            if (includeDescendants) {
                inserted := []
                this._CollectSplitRows(node, &inserted)
                inserted.RemoveAt(1)
                idx += 1
            }
            for offset, item in inserted {
                xml := this._BuildSplitRowXml(item, branch)
                tag := item.HasOwnProp("true") ? item.true.id : item.id
                xml := '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Tag="' tag '">' xml '</Grid>'
                this.ui.Update("SplitItems_" branch.id, "InsertXamlItem", (idx + offset - 2) "|" xml)
            }
            return
        }
    }

    ; 拖拽悬停展开：只插入后代，保留正在捕获鼠标的源行和既有字号。
    ExpandDropTarget(id) {
        if (!this.nodes.Has(id) || this.nodes[id].expanded)
            return
        node := this.nodes[id]
        node.expanded := true
        this._UpdateArrow(id)
        idx := this._FlatIndexOf(id)
        if (idx < 0)
            return
        branch := this._SplitBranchForNode(node)
        if (IsObject(branch)) {
            this._InsertSplitDropCards(branch, node, true)
            return
        }
        cards := []
        this._AppendVisibleCards(node, this._Depth(node), &cards, idx)
        cards.RemoveAt(1)
        this._BatchPushCards(cards, idx + 1)
    }

    ; 增删会改变分栏布局或区块末行的圆角、封边。
    _NeedsGroupRender(node) {
        if (node.dropTarget)
            return false
        p := IsObject(node) ? node : ""
        while (IsObject(p)) {
            t := this._CleanNodeText(p)
            if ((t == GetLang("真") || t == GetLang("假")) && !p.dropTarget
                && IsObject(p.parent))
                return true
            if (this._IsBlockCommentNode(p) || this._ShouldUseSplit(p))
                return true
            p := p.parent
        }
        return false
    }

    ToggleSplitView(searchId, which) {
        if (!IsObject(this.nodes) || !this.nodes.Has(searchId))
            return
        node := this.nodes[searchId]
        if (which != "T" && which != "F")
            return
        view := which == "T" ? "true" : "false"
        this._SetBranchView(node, node.expanded, node.splitView == view ? "both" : view)
    }

    _ScheduleSplitRender() {
        if (this._splitRenderPending)
            return
        this._splitRenderPending := true
        if (!this._rendering)
            SetTimer(ObjBindMethod(this, "_FlushSplitRender"), -1)
    }

    _FlushSplitRender() {
        if (!this._splitRenderPending || this._rendering)
            return
        this._splitRenderPending := false
        this.Render()
    }

    _FindTrueFalsePair(node) {
        if (!IsObject(node) || node.children.Length < 2)
            return ""
        pairs := this._renderPairs
        if (IsObject(pairs) && pairs.Has(node.id))
            return pairs[node.id]
        ; 分支体直接包含的是指令，不可能再直接包含一对真假标题。
        if (node.children.Length > 2 && this._IsBranchContainer(node))
            return ""
        trueN := "", falseN := ""
        yes := GetLang("真"), no := GetLang("假")
        for child in node.children {
            t := this._CleanNodeText(child)
            if (t == yes)
                trueN := child
            else if (t == no)
                falseN := child
        }
        pair := IsObject(trueN) && IsObject(falseN) ? {true: trueN, false: falseN} : ""
        if (IsObject(pairs))
            pairs[node.id] := pair
        return pair
    }

    static SplitCommandLimit := 2000

    ; 分栏在 WPF 中是一张卡片。按两侧实际指令数决定是否拆成可虚拟化的纵向行。
    ; 统计包含折叠的后代，不计标题、配置和拖动占位，切换展开状态不会改变布局。
    _FitsSplit(node, &remaining) {
        for child in node.children {
            if child.dropTarget || SubStr(child.text, 1, 1) == "⎖"
                continue
            if (!this._IsBranchContainer(child) && --remaining < 0)
                return false
            if (child.children.Length && !this._FitsSplit(child, &remaining))
                return false
        }
        return true
    }

    ; 按真假分支嵌套层数计数，循环体和注释等容器不额外占一层。
    _ShouldUseSplit(node) {
        pair := this._FindTrueFalsePair(node)
        if (!IsObject(pair) || pair.true.dropTarget || pair.false.dropTarget)
            return false
        if (this.nodes.Count > MacroTreeAdapter.SplitCommandLimit) {
            if !pair.HasOwnProp("fits") {
                remaining := MacroTreeAdapter.SplitCommandLimit
                pair.fits := this._FitsSplit(pair.true, &remaining) && this._FitsSplit(pair.false, &remaining)
            }
            if !pair.fits
                return false
        }
        level := 1
        branch := node
        while (IsObject(branch.parent)) {
            owner := branch.parent
            enclosing := this._FindTrueFalsePair(owner)
            if (IsObject(enclosing) && (branch == enclosing.true || branch == enclosing.false)) {
                level += 1
                if (level > this.splitLevels)
                    return false
            }
            branch := owner
        }
        return level <= this.splitLevels
    }

    ; 递归收集可见节点卡片（塌陷分支不进入）
    _AppendVisibleCards(node, depth, &cards, start := 0) {
        cards.Push(this._BuildCardXml(node, depth, start + cards.Length, true))
        if (!node.expanded)
            return
        pair := this._FindTrueFalsePair(node)
        if (IsObject(pair) && this._ShouldUseSplit(node)) {
            cards.Push(this._BuildSplitPairXml(pair, start + cards.Length))
            for child in node.children {
                if (child != pair.true && child != pair.false)
                    this._AppendVisibleCards(child, depth + 1, &cards, start)
            }
            return
        }
        for child in node.children
            this._AppendVisibleCards(child, depth + 1, &cards, start)
    }

    _SplitViewMode(pair) {
        parent := (IsObject(pair) && IsObject(pair.true)) ? pair.true.parent : ""
        if (IsObject(parent) && parent.HasProp("splitView") && parent.splitView != "")
            return parent.splitView
        return "both"
    }

    _SplitRailW() {
        return 16
    }

    _SplitTag(pair) {
        return pair.true.id "+" pair.false.id "+" this._SplitPairLeftInset(pair) "+" this._SplitViewMode(pair)
    }

    ; 分栏左缘对齐搜索/如果图标，右侧保留 8 像素留白。
    _BuildSplitPairXml(pair, flatIdx := 0) {
        inset := this._SplitPairLeftInset(pair)
        view := this._SplitViewMode(pair)
        tag := this._SplitTag(pair)
        owner := pair.true.parent
        content := '<Grid HorizontalAlignment="Stretch" Margin="' inset ',0,8,0">'
            . this._BuildSplitPairBodyXml(pair, view, flatIdx) '</Grid>'
        return '<ListBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
            . ' Tag="' tag '" Background="Transparent" BorderThickness="0" Padding="0" Margin="0" HorizontalContentAlignment="Stretch">'
            . this._WrapOuterBlockBorders(owner, owner, content, 0, false, true) '</ListBoxItem>'
    }

    _BuildSplitPairBodyXml(pair, view, flatIdx := 0) {
        leftXml := this._BuildBranchColumnItems(pair.true, flatIdx)
        rightXml := this._BuildBranchColumnItems(pair.false, flatIdx)
        rowH := 26
        railW := this._SplitRailW()
        stroke := "{DynamicResource ControlBorder}"
        searchId := ""
        if (IsObject(pair.true) && IsObject(pair.true.parent))
            searchId := pair.true.parent.id
        rail := this._SplitRailXml(searchId, view)
        leftCol := this._SplitColumnXml(pair.true, leftXml, true, rowH, searchId, view)
        rightCol := this._SplitColumnXml(pair.false, rightXml, false, rowH, searchId, view)
        cols := ""
        body := ""
        if (view == "true") {
            cols := '<ColumnDefinition Width="*"/><ColumnDefinition Width="' railW '"/>'
            body := '<Grid Grid.Column="0">' leftCol '</Grid>'
                . '<Grid Grid.Column="1">' rail '</Grid>'
        } else if (view == "false") {
            cols := '<ColumnDefinition Width="' railW '"/><ColumnDefinition Width="*"/>'
            body := '<Grid Grid.Column="0">' rail '</Grid>'
                . '<Grid Grid.Column="1">' rightCol '</Grid>'
        } else {
            cols := '<ColumnDefinition Width="*"/><ColumnDefinition Width="' railW '"/><ColumnDefinition Width="*"/>'
            body := '<Grid Grid.Column="0">' leftCol '</Grid>'
                . '<Grid Grid.Column="1">' rail '</Grid>'
                . '<Grid Grid.Column="2">' rightCol '</Grid>'
        }
        return '<Border BorderBrush="' stroke '" BorderThickness="1" Background="Transparent" HorizontalAlignment="Stretch" SnapsToDevicePixels="True">'
            . '<Grid MinHeight="' rowH '" HorizontalAlignment="Stretch">'
            . '<Grid.ColumnDefinitions>' cols '</Grid.ColumnDefinitions>'
            . body
            . '</Grid></Border>'
    }

    _SplitColumnXml(branchNode, itemsXml, isTrue, rowH, searchId := "", view := "both") {
        bid := IsObject(branchNode) ? branchNode.id : ""
        lockAttr := branchNode.readOnlyHint != "" ? ' Uid="RmtReadOnlyBranch"' : ""
        return '<Grid Name="SplitCol_' bid '" Tag="' bid '"' lockAttr ' MinHeight="' rowH '" HorizontalAlignment="Stretch" Background="Transparent" ClipToBounds="True">'
            . '<ItemsControl Name="SplitItems_' bid '" VerticalAlignment="Top" HorizontalAlignment="Stretch">' itemsXml '</ItemsControl>'
            . this._SplitBranchBadgeXml(branchNode, isTrue, searchId, view)
            . '</Grid>'
    }

    _SplitRailXml(searchId, view) {
        stroke := "{DynamicResource ControlBorder}"
        return '<Grid HorizontalAlignment="Stretch" VerticalAlignment="Stretch" IsHitTestVisible="False">'
            . '<Rectangle Width="1" HorizontalAlignment="Center" VerticalAlignment="Stretch" Fill="' stroke '" SnapsToDevicePixels="True"/>'
            . '</Grid>'
    }

    _SplitRailBtnXml(name, src, opacity, tip) {
        src := RmtPaths.ImageSource(src)
        if (this.compactRows)
            return '<Button Name="' name '" Style="{DynamicResource RmtSplitBadge}" ToolTip="' this._EscapeXml(tip) '">'
                . '<Image Source="' this._EscapeXml(src) '" Width="12" Height="12" Opacity="' opacity '"/></Button>'
        return '<Button Name="' name '" Width="16" Height="16" Margin="0,2,3,0" Padding="0" Cursor="Hand"'
            . ' HorizontalAlignment="Right" VerticalAlignment="Top"'
            . ' Focusable="False" Background="Transparent" BorderThickness="0" ToolTip="' this._EscapeXml(tip) '">'
            . '<Button.Template><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="Transparent" CornerRadius="2" Width="16" Height="16" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<Image Source="' this._EscapeXml(src) '" Width="12" Height="12" Opacity="' opacity '"'
            . ' HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '</Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Button.Template></Button>'
    }

    _BranchColumnRows(branch) {
        rows := []
        if (IsObject(branch) && branch.expanded)
            for child in branch.children
                this._CollectSplitRows(child, &rows)
        return rows
    }

    _CollectSplitRows(node, &rows) {
        rows.Push(node)
        if (!node.expanded)
            return
        pair := this._ShouldUseSplit(node) ? this._FindTrueFalsePair(node) : ""
        if (IsObject(pair))
            rows.Push(pair)
        for child in node.children {
            if (!IsObject(pair) || (child != pair.true && child != pair.false))
                this._CollectSplitRows(child, &rows)
        }
    }

    _BuildBranchColumnItems(branch, flatIdx := 0) {
        if (branch.readOnlyHint != "")
            return '<TextBlock Margin="6,4,22,4" TextWrapping="Wrap" Foreground="{DynamicResource TextSub}" Text="' this._EscapeXml(branch.readOnlyHint) '"/>'
        xml := ""
        for row in this._BranchColumnRows(branch)
            xml .= this._BuildSplitRowXml(row, branch, flatIdx)
        return xml != "" ? xml : this._BuildSplitEmptyXml(branch.id)
    }

    _BuildSplitRowXml(row, branch, flatIdx := 0) {
        if (!row.HasOwnProp("true")) {
            depth := this._Depth(row) - this._Depth(branch) - 1
            return this._BuildCardInnerXml(row, depth, flatIdx, true)
        }
        ownerDepth := this._Depth(row.true.parent) - this._Depth(branch) - 1
        inset := this._SlotW() * ownerDepth + this._SlotW()
        content := '<Grid Tag="' row.true.id '" Margin="' inset ',0,0,0">'
            . this._BuildSplitPairBodyXml(row, this._SplitViewMode(row), flatIdx) '</Grid>'
        return this._WrapOuterBlockBorders(row.true.parent, row.true.parent, content, ownerDepth, true, true)
    }

    ; 分栏左缘一律对齐【所属父容器】的图标左边：
    ;   - 顶层：父容器即一级搜索/如果 → 左缘对齐一级图标左边（原行为不变）
    ;   - 嵌套：父容器即该嵌套容器自身 → 左缘随父级缩进，不再被拉回最左侧
    ; （2026-09-10 用户反馈：多重嵌套下分栏框贴最左侧，与父级缩进脱节）
    ; 上限保护（T5）：_WidthBeforeIcon 随嵌套深度每层 +20px 线性增长，深度 ≳15 时
    ; inset 会吃掉整块面板宽度、把真/假两栏压成 0 宽。故取 Min(计算值, _SplitInsetCap())：
    ; 浅嵌套（≤ 约 8 层，计算值 ≤ 约 180）远低于上限 → Min 不生效，顶层与浅嵌套行为零变化。
    _SplitPairLeftInset(pair) {
        owner := (IsObject(pair) && IsObject(pair.true)) ? pair.true.parent : ""
        prefix := IsObject(owner) ? this._WidthBeforeIcon(owner) : this._SlotW()
        return Min(2 + prefix, this._SplitInsetCap())
    }

    ; 分栏 inset 上限（像素）：inset + rail(_SplitRailW()=16) 之后须为真/假两栏各留最小可读
    ; 宽度（行高 26、图标约 20px）。180 对常见面板宽度可保证两栏 > 0 宽，且高于所有浅嵌套值。
    _SplitInsetCap() {
        return 180
    }

    _SplitBranchBadgeXml(branchNode, isTrue, searchId := "", view := "both") {
        src := ""
        if (IsObject(branchNode) && branchNode.HasProp("icon") && branchNode.icon != "")
            src := branchNode.icon
        if (src == "")
            src := "Images/Soft/" (isTrue ? "True.png" : "False.png")
        src := RmtPaths.ImageSource(src)
        which := isTrue ? "true" : "false"
        name := (isTrue ? "SplitViewT_" : "SplitViewF_") searchId
        op := (view == which) ? "1" : "0.72"
        tip := (view == which) ? GetLang("显示全部") : (isTrue ? GetLang("只显示真") : GetLang("只显示假"))
        return this._SplitRailBtnXml(name, src, op, tip)
    }

    _BuildSplitEmptyXml(fallbackId) {
        return '<Border Tag="' fallbackId '" Background="Transparent" MinHeight="26" HorizontalAlignment="Stretch"/>'
    }

    _IsLastChild(node) {
        if (!IsObject(node) || !IsObject(node.parent))
            return true
        kids := node.parent.children
        return kids.Length > 0 && kids[kids.Length] == node
    }

    ; 清理节点显示前缀（调试/跳过等标记），便于识别真/假容器
    _CleanNodeText(node) {
        t := node.text
        ; 仅剥行首 →（调试位置标记）；→ 亦是手柄 D-pad「右」显示名，不可全局剥离
        t := CmdStripCurPos(t)
        while (t != "") {
            ch := SubStr(t, 1, 1)
            if (ch == Chr(0x25B6) || ch == Chr(0x2B50) || ch == "🚫" || ch == "→" || ch == "⎖" || ch == " ")
                t := SubStr(t, 2)
            else
                break
        }
        return t
    }

    ; 真 / 假 / 循环体 / 条件*：分支容器（自身不接上级连线）
    _IsBranchContainer(node) {
        if (!IsObject(node))
            return false
        t := this._CleanNodeText(node)
        if (t == GetLang("真") || t == GetLang("假") || t == GetLang("循环体"))
            return true
        cond := GetLang("条件")
        return (cond != "" && SubStr(t, 1, StrLen(cond)) == cond)
    }

    _FindBranchAncestor(node) {
        p := node.parent
        while (IsObject(p)) {
            if (this._IsBranchContainer(p) || this._IsBlockCommentNode(p))
                return p
            p := p.parent
        }
        return ""
    }

    ; 该行「指令图标」左侧已占用宽度（用于对齐下级展开符/连线）
    _SlotW() {
        return (this.HasProp("rootSlot") && Integer(this.rootSlot) > 0) ? Integer(this.rootSlot) : 20
    }

    _CardPad() {
        return (this.HasProp("cardPad") && this.cardPad != "") ? this.cardPad : "2,0,6,0"
    }

    _WidthBeforeIcon(node) {
        if (!IsObject(node))
            return 0
        d := this._Depth(node)
        if (d == 0)
            return this._SlotW()
        if (this._IsBranchContainer(node))
            return this._WidthBeforeIcon(node.parent) + 20
        branchAnc := this._FindBranchAncestor(node)
        if (IsObject(branchAnc)) {
            levels := this._Depth(node) - this._Depth(branchAnc)
            if (levels < 1)
                levels := 1
            return this._WidthBeforeIcon(branchAnc) + 20 * levels
        }
        return 20 * (d + 1)
    }

    _PadSlotXml(w := 20) {
        return '<Border Width="' w '" Height="20" Background="Transparent"/>'
    }

    ; 展开/收缩按钮（加大加粗）；overlay=true 时叠在引导列中心
    _BuildArrowBtnXml(node, glyph, overlay := false, w := 0) {
        if (w <= 0)
            w := 20
        fontSz := (w < 18) ? 12 : 16
        ; 子行的连线对齐 16 DIP 图标中心，整列 20 DIP 均可点击。
        glyphMargin := overlay ? "0,0,4,0" : "0"
        return '<Button Name="Arrow_' node.id '" Width="' w '" Margin="0" Padding="0"'
            . ' Cursor="Hand" Focusable="False" VerticalAlignment="Stretch"'
            . ' Background="Transparent" BorderThickness="0" Panel.ZIndex="1"'
            . ' HorizontalContentAlignment="Center" VerticalContentAlignment="Center">'
            . '<Button.Template><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="3" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">'
            . '<TextBlock Name="Arrow_' node.id '_Txt" Margin="' glyphMargin '" Text="' glyph '"'
            . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="' fontSz '" FontWeight="Bold"'
            . ' Foreground="{DynamicResource TextMain}" HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '</Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Button.Template></Button>'
    }

    ; 图标列引导：竖线在图标中心(8)；有子时展开符叠在该列
    _BuildIconColGuideXml(node, hasMore, hasChild, glyph := "") {
        colW := 20
        lineX := 8
        line := "{DynamicResource ControlBorder}"
        if (hasChild)
            return this._BuildArrowBtnXml(node, glyph, true)
        arrowXml := '<Border Name="Arrow_' node.id '" Width="0" Height="0">'
            . '<TextBlock Name="Arrow_' node.id '_Txt" Text=""/></Border>'
        if (hasMore) {
            return '<Grid Width="' colW '" VerticalAlignment="Stretch">'
                . '<Rectangle Width="1" Margin="' lineX ',0,0,0" HorizontalAlignment="Left" VerticalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
                . '<Rectangle Height="1" VerticalAlignment="Center" Margin="' lineX ',0,0,0" HorizontalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
                . arrowXml
                . '</Grid>'
        }
        return '<Grid Width="' colW '" VerticalAlignment="Stretch">'
            . '<Grid.RowDefinitions><RowDefinition Height="*"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            . '<Rectangle Grid.Row="0" Width="1" Margin="' lineX ',0,0,0" HorizontalAlignment="Left" VerticalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
            . '<Rectangle Grid.Row="0" Grid.RowSpan="2" Height="1" VerticalAlignment="Center" Margin="' lineX ',0,0,0" HorizontalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
            . arrowXml
            . '</Grid>'
    }

    _BuildCardPrefixXml(node, depth, colMode := false, skipLeft := 0) {
        hasChild := node.children.Length > 0
        isBranch := this._IsBranchContainer(node)
        glyph := hasChild ? (node.expanded ? Chr(0xE70D) : Chr(0xE76C)) : ""
        prefix := ""
        if (colMode) {
            ; 分栏内：不画真/假列头，列内指令从 depth=0 起画连线
            if (depth == 0)
                return hasChild ? this._BuildArrowBtnXml(node, glyph, false, this._SlotW()) : this._PadSlotXml(this._SlotW())
            line := "{DynamicResource ControlBorder}"
            ; 首列留给展开箭头，子行连线从父图标的中心开始。
            slot := this._SlotW()
            localDepth := Max(0, depth - skipLeft // slot)
            if (localDepth > 0)
                prefix .= this._PadSlotXml(slot)
            loop Max(0, localDepth - 1) {
                prefix .= '<Grid Width="' slot '" VerticalAlignment="Stretch">'
                    . '<Rectangle Width="1" Margin="8,0,0,0" HorizontalAlignment="Left" VerticalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
                    . '</Grid>'
            }
            prefix .= this._BuildIconColGuideXml(node, !this._IsLastChild(node), hasChild, glyph)
            return prefix
        }
        if (depth == 0) {
            prefix := hasChild ? this._BuildArrowBtnXml(node, glyph, false, this._SlotW()) : this._PadSlotXml(this._SlotW())
        } else if (isBranch) {
            pad := Max(0, this._WidthBeforeIcon(node.parent) - skipLeft)
            if (pad > 0)
                prefix .= this._PadSlotXml(pad)
            prefix .= hasChild ? this._BuildArrowBtnXml(node, glyph, false) : this._PadSlotXml(20)
        } else {
            branchAnc := this._FindBranchAncestor(node)
            if (IsObject(branchAnc)) {
                pad := this._WidthBeforeIcon(branchAnc)
                gap := this._Depth(node) - this._Depth(branchAnc) - 1
                if (skipLeft > 0) {
                    if (pad >= skipLeft) {
                        pad -= skipLeft
                    } else {
                        rem := skipLeft - pad
                        pad := 0
                        skipGaps := Min(gap, Integer(rem // 20))
                        gap -= skipGaps
                    }
                }
                if (pad > 0)
                    prefix .= this._PadSlotXml(pad)
                line := "{DynamicResource ControlBorder}"
                loop gap {
                    prefix .= '<Grid Width="20" VerticalAlignment="Stretch">'
                        . '<Rectangle Width="1" Margin="8,0,0,0" HorizontalAlignment="Left" VerticalAlignment="Stretch" Fill="' line '" SnapsToDevicePixels="True"/>'
                        . '</Grid>'
                }
                prefix .= this._BuildIconColGuideXml(node, !this._IsLastChild(node), hasChild, glyph)
            } else {
                pad := Max(0, this._WidthBeforeIcon(node.parent) - skipLeft)
                if (pad > 0)
                    prefix .= this._PadSlotXml(pad)
                if (hasChild)
                    prefix .= this._BuildArrowBtnXml(node, glyph, false)
                else
                    prefix .= '<Border Name="Arrow_' node.id '" Width="0" Height="0"><TextBlock Name="Arrow_' node.id '_Txt" Text=""/></Border>'
            }
        }
        return prefix
    }

    _BuildCardInnerXml(node, depth, flatIdx := 0, colMode := false, direct := false) {
        blk := this._BlockCommentMeta(node)
        cardBg := this._CardBgXml(node, flatIdx, blk)
        skip := this._NodeIsSkip(node)
        flags := (CmdIsDebug(node.text) ? 1 : 0) | (node.debugCur ? 2 : 0) | (node.debugBp ? 4 : 0)
        display := this._DisplayText(node.text, node)
        ; 纵向分支的普通子指令复用轻量行，保留标题和区块的独立布局。
        bodyRow := direct && depth > 0 && !colMode && this.compactRows
            && !node.children.Length && this._IsBranchContainer(node.parent)
        if (this.compactRows && node.readOnlyHint == "" && !IsObject(blk) && (colMode || depth == 0 || bodyRow)) {
            state := node.children.Length ? (node.expanded ? 1 : 2) : 0
            if bodyRow
                state |= 16
            if (depth > 0 && this._IsLastChild(node))
                state |= 4
            if (skip)
                state |= 8
            bg := SubStr(cardBg, 18, -1)
            row := depth "|" state "|" bg "|" flags "|" this._rowIcons.Get(node.icon, node.icon) "|" display
            if (direct)
                return node.id "|" StrReplace(row, "&", "&amp;")
            data := StrReplace(StrReplace(this._EscapeXml(row), "`r", "&#13;"), "`n", "&#10;")
            return '<Border Name="CardBd_' node.id '" Tag="RmtRow|' data '"/>'
        }
        blkMarginLeft := 0
        if (IsObject(blk)) {
            if (colMode) {
                blkRelDepth := depth - (this._Depth(node) - this._Depth(blk.blkNode))
                if (blkRelDepth > 0)
                    blkMarginLeft := blkRelDepth * this._SlotW()
            } else if (IsObject(blk.blkNode.parent)) {
                blkMarginLeft := this._WidthBeforeIcon(blk.blkNode.parent)
            }
        }
        prefix := this._BuildCardPrefixXml(node, depth, colMode, blkMarginLeft)
        skipOp := skip ? "0.42" : "1"
        dispText := this._EscapeXml(display)
        dispText := StrReplace(StrReplace(dispText, "`r", "&#13;"), "`n", "&#10;")
        bdAttr := 'CornerRadius="0" BorderThickness="0" Background="' cardBg '"'
        bdMargin := "0"
        if (IsObject(blk)) {
            bdAttr := 'CornerRadius="' blk.radius '" BorderThickness="' blk.thickness '" BorderBrush="' blk.border '" Background="' cardBg '"'
            if (blkMarginLeft > 0)
                bdMargin := blkMarginLeft ',0,0,0'
        }
        if (node.readOnlyHint != "")
            bdAttr .= ' Uid="RmtReadOnlyBranch"'
        xml := '<Border Name="CardBd_' node.id '" Tag="' node.id '" ' bdAttr ' Margin="' bdMargin '" Padding="' this._CardPad() '" HorizontalAlignment="Stretch">'
            . '<StackPanel Name="CardInner_' node.id '" Orientation="Horizontal" VerticalAlignment="Stretch" MinHeight="28" Opacity="' skipOp '"'
            . ' Tag="RmtCard|' flags '|' this._EscapeXml(RmtPaths.AppImage(node.icon)) '|' this._JoyListFont() '|' dispText '">'
            . prefix '</StackPanel></Border>'
        if (IsObject(blk))
            xml := this._WrapOuterBlockBorders(node, blk.blkNode, xml, depth, colMode)
        return xml
    }

    _WrapOuterBlockBorders(node, innerBlkNode, innerXml, depth, colMode, splitRow := false) {
        ; 从内向外逐层留出右侧和底部间距，避免嵌套末行覆盖父区块边框。
        child := innerBlkNode
        p := child.parent
        rowEnd := splitRow ? this._LastVisibleDescendant(node) : node
        while (IsObject(p)) {
            if (this._IsBlockCommentNode(p)) {
                if (colMode) {
                    relD := depth - (this._Depth(node) - this._Depth(p))
                    if (relD < 0)
                        break
                    left := relD * this._SlotW()
                } else
                    left := IsObject(p.parent) ? this._WidthBeforeIcon(p.parent) : 0
                hex := this._BlockCommentColor(p)
                last := rowEnd == this._LastVisibleDescendant(p)
                border := '<Border BorderBrush="' hex '" BorderThickness="1,0,1,' (last ? 1 : 0) '" CornerRadius="' (last ? "0,0,4,4" : "0") '"'
                    . ' Background="#21' SubStr(hex, 2) '" Margin="' left ',0,0,0" IsHitTestVisible="False"/>'
                ; 下方还有同级指令时，沿父级图标中心贯穿嵌套内容，避开箭头本身。
                guide := ""
                if (child != node && !this._IsLastChild(child)) {
                    x := left + 1 + Number(StrSplit(this._CardPad(), ",")[1]) + this._SlotW() + 8
                    guide := '<Rectangle Width="1" Margin="' x ',0,0,0" HorizontalAlignment="Left" Fill="{DynamicResource ControlBorder}" IsHitTestVisible="False" SnapsToDevicePixels="True"/>'
                }
                innerXml := '<Grid>' border '<Grid Margin="0,0,4,' (last ? 4 : 0) '">' innerXml '</Grid>' guide '</Grid>'
            }
            child := p
            p := p.parent
        }
        return innerXml
    }

    _BuildCardXml(node, depth, flatIdx := 0, direct := false) {
        inner := this._BuildCardInnerXml(node, depth, flatIdx, false, direct)
        if (SubStr(inner, 1, 1) != "<")
            return inner
        return '<ListBoxItem xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
            . ' Tag="' node.id '" Background="Transparent" BorderThickness="0" Padding="0" Margin="0" HorizontalContentAlignment="Stretch">'
            . inner
            . '</ListBoxItem>'
    }

    ; 注释正文以配置 Content 为准；区块注释显示标题与折叠指令数；只替换视图文字，保留节点原始指令。
    _DisplayText(text, node := "") {
        if (IsObject(node) && node.readOnlyHint != "")
            return text "  " node.readOnlyHint
        displayText := CmdStripDebug(text)
        head := StrSplit(displayText, "_", , 2)[1]
        serial := GetCmdStr(CmdStripCurPos(head))
        cmdOnly := GetCmdOnlyText(serial)
        if (cmdOnly == GetLang("区块注释") && RegExMatch(serial, "\d+$")) {
            try {
                data := GetMacroCMDData(serial)
                if (IsObject(data)) {
                    title := BlockCommentData.DisplayTitle(data)
                    label := title == GetLang("区块注释") ? head : head "_" title
                    if (IsObject(node) && !node.expanded) {
                        cnt := node.children.Length
                        return label " (" cnt " " GetLang("条指令") ")"
                    }
                    if (data.HasOwnProp("Description") && data.Description != "")
                        return label " — " StrReplace(data.Description, "`n", " ")
                    return label
                }
            }
            return displayText
        }
        if (cmdOnly != GetLang("注释") || !RegExMatch(serial, "\d+$"))
            return displayText
        try {
            data := GetMacroCMDData(serial)
            if (IsObject(data) && data.HasOwnProp("Content"))
                return head "_" data.Content
        }
        ; 缺失或损坏的配置不妨碍显示原指令。
        return displayText
    }

    _IsBlockCommentNode(node) {
        if (!IsObject(node))
            return false
        head := StrSplit(CmdStripDebug(node.text), "_", , 2)[1]
        serial := GetCmdStr(CmdStripCurPos(head))
        return GetCmdOnlyText(serial) == GetLang("区块注释") && RegExMatch(serial, "\d+$")
    }

    _BlockCommentColor(node) {
        head := StrSplit(CmdStripDebug(node.text), "_", , 2)[1]
        serial := GetCmdStr(CmdStripCurPos(head))
        try {
            data := GetMacroCMDData(serial)
            if (IsObject(data) && data.HasOwnProp("Color") && RegExMatch(data.Color, "^#[0-9A-Fa-f]{6}$"))
                return data.Color
        }
        return "#3B82F6"
    }

    _LastVisibleDescendant(node) {
        cur := node
        while (cur.expanded && cur.children.Length > 0) {
            cur := cur.children[cur.children.Length]
        }
        return cur
    }

    ; 行交替背景只需判断区块归属，避免为每条子指令读取颜色并计算圆角。
    _BlockCommentAncestor(node) {
        blocks := this._renderBlocks
        blkNode := ""
        p := node
        while (IsObject(p)) {
            if (IsObject(blocks) && blocks.Has(p.id)) {
                blkNode := blocks[p.id]
                break
            }
            if (this._IsBlockCommentNode(p)) {
                blkNode := p
                break
            }
            p := p.parent
        }
        if (IsObject(blocks) && node.children.Length)
            blocks[node.id] := blkNode
        return blkNode
    }

    _BlockCommentMeta(node) {
        blkNode := this._BlockCommentAncestor(node)
        if (!IsObject(blkNode))
            return ""
        hex := this._BlockCommentColor(blkNode)
        ; 列内普通指令透出整行底色，避免左右两列重复绘制外层区块。
        branch := this._SplitBranchForNode(node)
        if (IsObject(branch) && this._Depth(blkNode) < this._Depth(branch))
            return {blkNode: blkNode, border: hex, bg: "Transparent", thickness: "0", radius: "0"}
        bg := "#21" SubStr(hex, 2)
        isHeader := (node == blkNode)
        isEmptyOrCollapsed := (!blkNode.expanded || blkNode.children.Length == 0)
        isLast := (isHeader && isEmptyOrCollapsed) || (!isHeader && node == this._LastVisibleDescendant(blkNode))
        if (isHeader && isEmptyOrCollapsed) {
            return {blkNode: blkNode, border: hex, bg: bg, thickness: "1,1,1,1", radius: "4"}
        } else if (isHeader) {
            return {blkNode: blkNode, border: hex, bg: bg, thickness: "1,1,1,0", radius: "4,4,0,0"}
        } else if (isLast) {
            return {blkNode: blkNode, border: hex, bg: bg, thickness: "1,0,1,1", radius: "0,0,4,4"}
        }
        return {blkNode: blkNode, border: hex, bg: bg, thickness: "1,0,1,0", radius: "0"}
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _JoyListFont(escape := true) {
        global MainSoftData
        base := (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "Microsoft YaHei UI"
        font := base ", Segoe Fluent Icons, Segoe MDL2 Assets"
        return escape ? this._EscapeXml(font) : font
    }

    ; ---------------- 增量渲染辅助 ----------------

    ; 节点是否可见（所有祖先均展开；根节点恒可见）
    _IsVisible(node) {
        p := node.parent
        while (p) {
            if (!p.expanded)
                return false
            p := p.parent
        }
        return true
    }

    ; 节点深度（根=0），决定卡片左缩进
    _Depth(node) {
        d := 0
        p := node.parent
        while (p) {
            d += 1
            p := p.parent
        }
        return d
    }

    ; 节点在扁平可见列表中的索引（与 Render 展平顺序一致），不可见/不存在返回 -1
    _FlatIndexOf(id) {
        if (!this.nodes.Has(id))
            return -1
        ; 分栏内的子节点共用分栏卡片的索引。
        node := this.nodes[id]
        while (node.parent) {
            if (!node.parent.expanded)
                return -1
            owner := node.parent
            pair := this._FindTrueFalsePair(owner)
            if (IsObject(pair) && (node == pair.true || node == pair.false) && this._ShouldUseSplit(owner))
                id := pair.true.id
            node := owner
        }
        idx := 0
        found := -1
        for node in this.roots {
            this._WalkFlatIndex(node, &idx, id, &found)
            if (found >= 0)
                break
        }
        return found
    }

    _WalkFlatIndex(node, &idx, targetId, &found) {
        if (found >= 0)
            return
        if (node.id == targetId) {
            found := idx
            return
        }
        idx += 1
        if (!node.expanded)
            return
        pair := this._FindTrueFalsePair(node)
        if (IsObject(pair) && this._ShouldUseSplit(node)) {
            if (targetId == pair.true.id) {
                found := idx
                return
            }
            idx += 1
            for child in node.children {
                if (child != pair.true && child != pair.false)
                    this._WalkFlatIndex(child, &idx, targetId, &found)
            }
        } else {
            for child in node.children
                this._WalkFlatIndex(child, &idx, targetId, &found)
        }
    }

    ; 收集节点及其可见后代的 id（展平顺序，用于增量移除）
    _CollectVisibleIds(node, &arr) {
        arr.Push(node.id)
        if (node.expanded)
            for child in node.children
                this._CollectVisibleIds(child, &arr)
    }

    ; 更新节点展开箭头文字（叶↔父转换时增量改，不重建）
    _UpdateArrow(id) {
        if (!IsObject(this.ui) || !this.nodes.Has(id))
            return
        node := this.nodes[id]
        hasChild := node.children.Length > 0
        glyph := hasChild ? (node.expanded ? Chr(0xE70D) : Chr(0xE76C)) : ""
        this.ui.Update("Arrow_" id "_Txt", "Text", glyph)
    }
}

; ---------------- 其它控件兼容适配器 ----------------

class MacroTextBox {
    __New(ui, name) {
        this.ui := ui
        this.name := name
        this._visible := false
    }

    Hwnd {
        get => (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    Visible {
        get => this._visible
        set {
            this._visible := value
            if (IsObject(this.ui))
                this.ui.Update(this.name, "Visibility", value ? "Visible" : "Collapsed")
        }
    }

    Value {
        get {
            if !IsObject(this.ui)
                return ""
            text := this.ui.Query(this.name)
            return this.name == "MacroText" ? StrReplace(text, "&#x26;", "&", true) : text
        }
        set {
            ; 桥接用 &#x0A; 和 &#x0D; 表示换行。原文中的同名字面量先保护 &。
            if (IsObject(this.ui))
                this.ui.Update(this.name, "Text", this.name == "MacroText" ? StrReplace(value, "&", "&#x26;") : value)
        }
    }

    ScrollToEnd() {
        if (IsObject(this.ui))
            this.ui.Update(this.name, "ScrollToEnd", "")
    }
}

class MacroCombo {
    __New(ui, name) {
        this.ui := ui
        this.name := name
        this._value := 1
    }

    Value {
        get => this._value
        set {
            this._value := value
            if (IsObject(this.ui))
                this.ui.Update(this.name, "SelectedIndex", String(value - 1))
        }
    }
}

class MacroCheckBox {
    __New(ui, name) {
        this.ui := ui
        this.name := name
    }

    Value {
        get => (IsObject(this.ui) && this.ui.Query(this.name) == "True")
        set {
            if (IsObject(this.ui))
                this.ui.Update(this.name, "IsChecked", value ? "True" : "False")
        }
    }
}

class MacroButton {
    __New(ui, name) {
        this.ui := ui
        this.name := name
        this._visible := true
    }

    Visible {
        get => this._visible
        set {
            this._visible := value
            if (IsObject(this.ui))
                this.ui.Update(this.name, "Visibility", value ? "Visible" : "Collapsed")
        }
    }
}

; 菜单适配：MenuHandler 仍调用 ToolMenu.Check/Uncheck/ToggleCheck，
; 映射到 WPF MenuItem.IsChecked。IsChecked 状态在 AHK 侧维护，避免回调内 Query。
class MacroMenuAdapter {
    __New(ui) {
        this.ui := ui
        this._checked := Map()
        this._nameMap := Map(
            GetLang("变量监视"), "MenuVarListen",
            GetLang("宏监视器"), "MenuCmdTip",
            GetLang("窗口置顶"), "MenuTopMost"
        )
    }

    _Name(name) => this._nameMap.Has(name) ? this._nameMap[name] : ""

    Check(name) {
        this._checked[name] := true
        if (IsObject(this.ui) && this._Name(name) != "")
            this.ui.Update(this._Name(name), "IsChecked", "True")
    }

    Uncheck(name) {
        this._checked[name] := false
        if (IsObject(this.ui) && this._Name(name) != "")
            this.ui.Update(this._Name(name), "IsChecked", "False")
    }

    ToggleCheck(name) {
        cur := this._checked.Has(name) ? this._checked[name] : false
        cur ? this.Uncheck(name) : this.Check(name)
    }

    IsChecked(name) {
        return this._checked.Has(name) && this._checked[name]
    }
}

; 值桥接：把 XAML 控件包装成带 .Value 读写的对象，供原生 GUI（如 FrontInfoGui）读写
class XamlValueBridge {
    __New(ui, ctrlName) {
        this.ui := ui
        this.ctrlName := ctrlName
    }

    Value {
        get => IsObject(this.ui) ? this.ui.Query(this.ctrlName) : ""
        set {
            if (IsObject(this.ui))
                this.ui.Update(this.ctrlName, "Text", value)
        }
    }
}

; 兼容外部对 .Gui.Hwnd / .Gui.Title / .Gui.Hide 的调用
class MacroEditGuiFacade {
    __New(owner) {
        this._owner := owner
    }

    Hwnd {
        get => (IsObject(this._owner.ui) && this._owner.ui.HasProp("wpfHwnd")) ? this._owner.ui.wpfHwnd : 0
    }

    Title {
        get => this._owner._title
    }

    Hide() {
        this._owner._HideWindow()
    }
}
