
    ; 节点 ID 在重建时变化，用层级位置和指令文本匹配原分支。
    _CaptureTreeView() {
        view := Map()
        this._SyncBranchView(this.MacroTreeViewCon.roots, view, false)
        return view
    }

    _SyncBranchView(nodes, view, restore, path := "") {
        for index, node in nodes {
            if (!node.children.Length)
                continue
            key := path "/" index
            if (restore) {
                if (!view.Has(key) || view[key].text != node.text)
                    continue
                node.expanded := view[key].expanded
                node.splitView := view[key].splitView
            } else {
                view[key] := {text: node.text, expanded: node.expanded, splitView: node.splitView}
            }
            this._SyncBranchView(node.children, view, restore, key)
        }
    }

    InitTreeView(MacroStr, collapseBranches := false, view := "") {
        this.ResetDebugState()
        this.ClearMultiSelection()
        this.MacroTreeViewCon.Visible := this.EditModeCon.Value == 1
        cmdArr := SplitMacro(MacroStr)
        this.MacroTreeViewCon.Opt("-Redraw")
        this.MacroTreeViewCon.Delete()
        this.LastItemID := 0
        for cmdStr in cmdArr {
            ; 幂等迁移：历史版本曾把当前位置标记 → 写进宏串，这里统一清除让老配置自愈
            cmdStr := CmdStripCurPos(cmdStr)
            if (GetCommandKey(GetCmdOnlyText(StrSplit(cmdStr, "_", , 2)[1])) == "区块注释")
                cmdStr := GetLangCmd(cmdStr, 1)
            iconStr := this.GetCmdIconStr(cmdStr)
            displayStr := MySoftData.FormatCmdJoyDisplay(cmdStr)
            root := this.MacroTreeViewCon.Add(displayStr, 0, iconStr)
            this.LastItemID := root
            this.TreeAddBranch(root, cmdStr)
            if (collapseBranches)
                this.TreeCollapse(root)
        }
        if (IsObject(view))
            this._SyncBranchView(this.MacroTreeViewCon.roots, view, true)
        ; 树重建后按缓存断点串重放标记（Render 前设字段，Render 读字段渲染 Brk_）
        this._ApplyBreakpoints(this._bpStr)
        this.MacroTreeViewCon.Opt("+Redraw")
        ; 独立窗口首次显示后由引擎通知绘制缩略图。已打开的窗口和侧栏照常刷新。
        if (this._sideMode || this.ui.wpfHwnd)
            this._UpdateCodeMinimap()
    }

    RefreshTree(itemID) {
        this.ClearMultiSelection()
        tree := this.MacroTreeViewCon
        CommandStr := tree.GetText(itemID)
        tree.Opt("-Redraw")
        try {
            subItem := tree.GetChild(itemID)
            while (subItem) {
                tree.Delete(subItem)
                subItem := tree.GetChild(itemID)
            }
            this.TreeAddBranch(itemID, CommandStr)
            ; 先恢复断点标记，再用更新后的分支生成卡片。
            this._ApplyBreakpoints(this._bpStr)
            ; 编辑后展开当前指令及其分支，便于继续编辑。
            tree.Modify(itemID, "Expand")
            this.TreeExpandRecursive(itemID)
        } finally {
            tree.Opt("+Redraw")
        }
    }

    _IsTrueFalseCommand(cmd) {
        return cmd == "如果" || cmd == "搜索" || cmd == "搜索Pro" || cmd == "搜索All"
            || cmd == "搜索Combo" || cmd == "YOLO"
    }

    TreeAddBranch(root, cmdStr) {
        cmdText := StrSplit(cmdStr, "_", , 2)[1]

        Cmd := GetCommandKey(GetCmdOnlyText(cmdText))
        if (SubStr(cmdText, 1, 2) == "🚫" && Cmd != "区块注释")
            return

        hasTrueFalse := this._IsTrueFalseCommand(Cmd)
        IsIf := Cmd == "如果"
        IsIfPro := Cmd == "如果Pro"
        IsLoop := Cmd == "循环"
        IsBlockComment := Cmd == "区块注释"

        if (!hasTrueFalse && !IsIfPro && !IsLoop && !IsBlockComment)
            return

        ; 避免重複建立相同命令的分支
        ParentID := this.MacroTreeViewCon.GetParent(root)
        while (ParentID) {
            if (StrSplit(this.MacroTreeViewCon.GetText(ParentID), "_", , 2)[1] == cmdText)
                return
            ParentID := this.MacroTreeViewCon.GetParent(ParentID)
        }

        Data := GetMacroCMDData(GetCmdStr(cmdText))


        if (hasTrueFalse) {
            ; 保留分栏配对。无限搜索不展开假分支，原指令留在配置中。
            TrueRoot := this.MacroTreeViewCon.Add(
                GetLang("真"), root, this.GetCmdIconStr(GetLang("真")))
            this.TreeAddSubTree(TrueRoot, GetLangMacro(Data.TrueMacro, 1))
            this.TreeAddControl(TrueRoot, IsIf ? Data.TrueControlType : "无")
            FalseRoot := this.MacroTreeViewCon.Add(
                GetLang("假"), root, this.GetCmdIconStr(GetLang("假")))
            if (!IsIf && Data.SearchCount == -1) {
                this.MacroTreeViewCon.nodes[FalseRoot].readOnlyHint := GetLang("无限搜索时不会执行假分支。将搜索次数改为数字即可编辑。")
                return
            }
            this.TreeAddSubTree(FalseRoot, GetLangMacro(Data.FalseMacro, 1))
            this.TreeAddControl(FalseRoot, IsIf ? Data.FalseControlType : "无")
        }
        else if (IsLoop) {
            iconStr := this.GetCmdIconStr(GetLang("循环次数"))
            countStr := Data.LoopCount == -1 ? GetLang("无限") : Data.LoopCount

            this.MacroTreeViewCon.Add(
                Format("{}:{}", GetLang("⎖循环次数"), countStr), root, iconStr)

            CondiType := CmdEnumZh(Data.CondiType, CmdEnumCondiNames())
            if (CondiType != "无") {
                CondiStr := CondiType == "继续条件"
                    ? GetLang("⎖继续条件：")
                    : GetLang("⎖退出条件：")
                ItemStr := CondiStr . LoopData.GetCondiStr(Data)

                this.MacroTreeViewCon.Add(ItemStr, root, this.GetCmdIconStr(GetLang("条件")))
            }

            BodyRoot := this.MacroTreeViewCon.Add(
                GetLang("循环体"), root, this.GetCmdIconStr(GetLang("循环体")))

            this.TreeAddSubTree(BodyRoot, GetLangMacro(Data.LoopBody, 1))
        }
        else if (IsBlockComment) {
            this.TreeAddSubTree(root, GetLangMacro(Data.BodyMacro, 1))
        }
        else if (IsIfPro) {
            iconStr := this.GetCmdIconStr(GetLang("条件"))

            loop Data.VariNameArr.Length {
                CondiStr := GetLang("条件") . CompareProData.GetCondiStr(Data, A_Index)
                CondiRoot := this.MacroTreeViewCon.Add(CondiStr, root, iconStr)

                this.TreeAddSubTree(CondiRoot, GetLangMacro(Data.MacroArr[A_Index], 1))
                this.TreeAddControl(CondiRoot, Data.ControlTypeArr[A_Index])
            }

            if (Data.DefaultMacro != "") {
                CondiRoot := this.MacroTreeViewCon.Add(
                    GetLang("条件：以上都不是"), root, iconStr)

                this.TreeAddSubTree(CondiRoot, GetLangMacro(Data.DefaultMacro, 1))
                this.TreeAddControl(CondiRoot, Data.DefaultControlType)
            }
        }
    }

    TreeAddControl(root, ControlType) {
        if (ControlType == "无")
            return

        iconStr := this.GetCmdIconStr(GetLang("流程控制"))
        ItemStr := GetLang("⎖流程控制：") . GetLang(ControlType)
        this.MacroTreeViewCon.Add(ItemStr, root, iconStr)
    }

    TreeAddSubTree(root, CommandStr) {
        if (CommandStr == "")
            return

        cmdArr := SplitMacro(CommandStr)
        for cmdStr in cmdArr {
            ; 幂等迁移：清除历史遗留在分支数据里的当前位置标记 →
            cmdStr := CmdStripCurPos(cmdStr)
            iconStr := this.GetCmdIconStr(cmdStr)
            displayStr := MySoftData.FormatCmdJoyDisplay(cmdStr)
            subRoot := this.MacroTreeViewCon.Add(displayStr, root, iconStr)
            this.TreeAddBranch(subRoot, cmdStr)
        }
    }
