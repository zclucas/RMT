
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

    ; 独立窗口打开和文本切回时按模板生成普通大宏。先验证全部命令，再公布模型，复杂结构沿用原建树流程。
    _OpenPlainTree(raw, fromText := false) {
        tree := this.MacroTreeViewCon
        if this._sideMode || this.EditModeCon.Value!=1 || this._bpStr!="" || StrLen(raw)<50000
            || (!fromText && tree._seq) || !tree.compactRows || tree.treeName!="MacroTree" || !(this.ui is XAMLHost)
            return false
        idBase := tree._seq
        commands := fromText ? SplitMacro(raw) : StrSplit(raw,",")
        if commands.Length<10000
            return false
        templates := Map(), table := "", codes := ""
        roots := [], nodes := Map()
        roots.Capacity := nodes.Capacity := commands.Length
        for i,cmd in commands {
            key := cmd, digits := ""
            if !templates.Has(key) && templates.Count>=128 && RegExMatch(cmd,"^(间隔_|按键_[A-Za-z0-9]+_点击_)([0-9]+)\z",&duration)
                key := duration[1], digits := duration[2]
            if templates.Has(key)
                row := templates[key]
            else {
                if templates.Count>=2048 || !RegExMatch(cmd,"^(间隔_[0-9]+|按键_[A-Za-z0-9]+_(点击_[0-9]+|按下|松开))\z")
                    return false
                translated := fromText ? cmd : GetLangCmd(cmd,1)
                icon := tree._ResolveIcon(Trim(this.GetCmdIconStr(translated)))
                row := MacroEditNode("n0",MySoftData.FormatCmdJoyDisplay(translated),icon)
                row.evenCode := Chr(256+2*templates.Count)
                row.oddCode := Chr(257+2*templates.Count)
                templates[key] := row
                if digits!="" {
                    if !(SubStr(row.text,-StrLen(digits))==digits)
                        return false
                    row.stem := SubStr(row.text,1,-StrLen(digits))
                }
                loop 2 {
                    data := tree._BuildCardXml(row,0,A_Index-1,true)
                    if SubStr(data,1,3)!="n0|" || InStr(data,Chr(30))
                        return false
                    if digits!="" {
                        if !(SubStr(data,-StrLen(digits))==digits)
                            return false
                        data := SubStr(data,1,-StrLen(digits))
                    }
                    table .= Chr(30) SubStr(data,4)
                }
            }
            if digits=="" && row.HasOwnProp("stem")
                return false
            ; 仅继承初始标量值，可变子节点和位置必须独立。
            id := "n" (idBase+i)
            node := {base:row,id:id,siblingIndex:i,children:[]}
            if digits!=""
                node.text := row.stem digits
            nodes[id] := node
            roots.Push(node)
            ; 每个模板用一个 >=256 的字符表示，后面可跟十进制时长。
            codes .= ((i&1) ? row.evenCode : row.oddCode) digits
        }
        if (!this.HasOwnProp("_inCallFrameSwitch") || !this._inCallFrameSwitch)
            this.ResetDebugState()
        this.ClearMultiSelection()
        ; 先换入完整模型，再清空界面。跨进程调用等待期间不能暴露已拆除分支的旧树。
        if fromText
            tree._ReleaseBranches()
        tree.nodes := nodes, tree.roots := roots, tree._seq := idBase+roots.Length
        tree._hasDebugMarks := false
        this.LastItemID := roots[-1].id
        if fromText
            this.ui.Update(tree.treeName,"ClearItems","")
        if !tree.Visible
            tree.Visible := true
        this.ui.Update(tree.treeName,"MacroRowSeries",(idBase ? idBase ":" : "") codes table)
        return true
    }

    InitTreeView(MacroStr, collapseBranches := false, view := "") {
        this._treeExport := ""
        ; 树替换前先作废待执行的解析。否则发送新卡片时旧定时器可能抢先提交整份旧投影。
        if this.HasOwnProp("_tlTick")
            this._StopTimeline(false)
        if (!this.HasOwnProp("_inCallFrameSwitch") || !this._inCallFrameSwitch)
            this.ResetDebugState()
        this.ClearMultiSelection()
        this.MacroTreeViewCon.Visible := this.EditModeCon.Value == 1
        cmdArr := SplitMacro(MacroStr)
        this.MacroTreeViewCon.Opt("-Redraw")
        this.MacroTreeViewCon.Delete()
        this.LastItemID := 0
        leaves := Map(), tree := this.MacroTreeViewCon
        for cmdStr in cmdArr {
            if leaves.Has(cmdStr) {
                cached := leaves[cmdStr]
                root := tree.AddRootLeaf(cached.text,cached.icon)
                this.LastItemID := root
                if collapseBranches
                    this.TreeCollapse(root)
                continue
            }
            sourceText := cmdStr
            ; 幂等迁移：历史版本曾把当前位置标记 → 写进宏串，这里统一清除让老配置自愈
            cmdStr := CmdStripCurPos(cmdStr)
            if (GetCommandKey(GetCmdOnlyText(StrSplit(cmdStr, "_", , 2)[1])) == "区块注释")
                cmdStr := GetLangCmd(cmdStr, 1)
            iconStr := this.GetCmdIconStr(cmdStr)
            displayStr := MySoftData.FormatCmdJoyDisplay(cmdStr)
            root := this.MacroTreeViewCon.Add(displayStr, 0, iconStr)
            this.LastItemID := root
            this.TreeAddBranch(root, cmdStr)
            if (cmdArr.Length>=512 && leaves.Count<2048 && !tree.nodes[root].children.Length
                && RegExMatch(cmdStr,"^(按键|间隔|手柄|移动|增量移动)_"))
                leaves[sourceText] := tree.nodes[root]
            if (collapseBranches)
                this.TreeCollapse(root)
        }
        if (IsObject(view))
            this._SyncBranchView(this.MacroTreeViewCon.roots, view, true)
        ; 树重建后按缓存断点串重放标记（Render 前设字段，Render 读字段渲染 Brk_）
        this._ApplyBreakpoints(this._bpStr)
        this.MacroTreeViewCon.Opt("+Redraw")
        ; 独立窗口首次显示后由引擎通知绘制缩略图。已打开的窗口和侧栏照常刷新。
        if (this._sideMode || this.ui.wpfHwnd) {
            this._UpdateCodeMinimap()
            this._ScheduleTimeline()
        }
    }

    RefreshTree(itemID) {
        this.ClearMultiSelection()
        tree := this.MacroTreeViewCon
        CommandStr := tree.GetText(itemID)
        tree.Opt("-Redraw")
        try {
            owner := tree.nodes[itemID]
            for child in owner.children
                tree._RemoveRecursive(child)
            owner.children := []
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
        return cmd == "如果" || cmd == "搜索"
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
        leaves := Map(), tree := this.MacroTreeViewCon
        for cmdStr in cmdArr {
            if leaves.Has(cmdStr) {
                cached := leaves[cmdStr]
                tree.Add(cached.text, root, cached.icon)
                continue
            }
            sourceText := cmdStr
            ; 幂等迁移：清除历史遗留在分支数据里的当前位置标记 →
            cmdStr := CmdStripCurPos(cmdStr)
            iconStr := this.GetCmdIconStr(cmdStr)
            displayStr := MySoftData.FormatCmdJoyDisplay(cmdStr)
            subRoot := this.MacroTreeViewCon.Add(displayStr, root, iconStr)
            this.TreeAddBranch(subRoot, cmdStr)
            if (cmdArr.Length >= 512 && leaves.Count < 2048 && !tree.nodes[subRoot].children.Length
                && RegExMatch(cmdStr,"^(按键|间隔|手柄|移动|增量移动)_"))
                leaves[sourceText] := tree.nodes[subRoot]
        }
    }
