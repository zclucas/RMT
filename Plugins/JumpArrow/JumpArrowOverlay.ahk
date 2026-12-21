#Requires AutoHotkey v2.0

class JumpArrowOverlay {
    ; 只传节点关系。实际行高、分栏和滚动偏移由 WPF 布局完成后测量。
    static Update(tree) {
        state := {fixed:"", dynamic:[], last:""}
        ; 顶层指令没有可跳出的祖先，长按键序列无需逐条解析。
        for root in tree.roots {
            if (root.expanded && root.children.Length) {
                for child in root.children
                    this._Collect(tree, child, state)
            }
        }
        tree._jumpState := state
        if (tree.HasOwnProp("_jumpDebug") && state.dynamic.Length) {
            this.Debug(tree, true)
            return
        }
        this._StopTimer(tree)
        tree.ui.Update("JumpArrowCanvas", "JumpLinks", state.fixed)
    }

    static _Collect(tree, node, state) {
        if (InStr(node.text, "_")) {
            parts := StrSplit(tree._CleanNodeText(node), "_", , 3)
            if (parts.Length >= 2 && GetCommandKey(Trim(parts[1])) == "流程控制") {
                action := GetConfigKey(parts[2], FlowControlActions())
                value := parts.Length >= 3 ? Trim(parts[3]) : ""
                if (value != "" && !IsNumber(value))
                    state.dynamic.Push({id:node.id, action:action, variable:value})
                else
                    state.fixed .= this._Link(tree, node, action, ResolveFlowControlLevels(value, "", 1))
            }
        }
        if node.expanded {
            for child in node.children
                this._Collect(tree, child, state)
        }
    }

    static _Link(tree, node, action, levels) {
        scope := this._FindTargetNode(node, action, levels)
        if !IsObject(scope)
            return ""
        ; 跳出只落到该结构的下一个同级指令。末尾没有同级时标出结构下边界。
        nextId := action == "循环-跳过本轮" ? scope.id : tree.GetNext(scope.id)
        dest := nextId ? nextId : tree._LastVisibleDescendant(scope).id
        return node.id ":" dest ":" (nextId ? "row" : "end") ";"
    }

    ; 单步落位立即刷新。断点暂停期间只检查可见的变量跳转，不重建逻辑树。
    static Debug(tree, force := false) {
        if !tree.HasOwnProp("_jumpState")
            return
        tree._jumpDebug := true
        if !tree._jumpState.dynamic.Length
            return
        if !tree.HasOwnProp("_jumpTimer") {
            tree._jumpTimer := ObjBindMethod(this, "_Refresh", tree)
            SetTimer(tree._jumpTimer, 150)
        }
        this._Refresh(tree, force)
    }

    static _Refresh(tree, force := false) {
        if !tree.HasOwnProp("_jumpDebug")
            return
        state := tree._jumpState
        table := MySoftData.SpecialTableItem
        links := ""
        if (IsObject(table) && table.Items.Length) {
            for entry in state.dynamic {
                if !tree.nodes.Has(entry.id)
                    continue
                levels := ResolveFlowControlLevels(entry.variable, table, 1)
                if (!entry.HasOwnProp("levels") || entry.levels != levels) {
                    entry.link := this._Link(tree, tree.nodes[entry.id], entry.action, levels)
                    entry.levels := levels
                }
                links .= entry.link
            }
        }
        if (tree.HasOwnProp("_jumpDebug") && tree._jumpState == state && (force || links != state.last)) {
            tree.ui.Update("JumpArrowCanvas", "JumpLinks", state.fixed links)
            state.last := links
        }
    }

    static _StopTimer(tree) {
        if tree.HasOwnProp("_jumpTimer")
            SetTimer(tree.DeleteProp("_jumpTimer"), 0)
    }

    static Stop(tree) {
        if !tree.HasOwnProp("_jumpDebug")
            return
        tree.DeleteProp("_jumpDebug")
        this._StopTimer(tree)
        state := tree._jumpState
        if (state.last != "") {
            state.last := ""
            try tree.ui.Update("JumpArrowCanvas", "JumpLinks", state.fixed)
        }
    }

    static _FindTargetNode(node, action, levels) {
        cur := node.parent
        rem := levels
        while IsObject(cur) {
            key := GetCommandKey(GetCmdOnlyText(StrSplit(CmdStripCurPos(cur.text), "_", , 2)[1]))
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
}
