
    MenuHandler(cmdNextStr, *) {
        if this._tlVisible && this.DebugItemID && cmdNextStr!=GetLang("终止")
            && (this._debugDriving || cmdNextStr==this._DebugRunLabel() || cmdNextStr==this._ToggleSkipLabel())
            return
        switch cmdNextStr {
            case GetLang("变量监视"):
            {
                ToggleVariableMonitor()
                if (MainSoftData.IsOpenListenVar)
                    this.ToolMenu.Check(GetLang("变量监视"))
                else
                    this.ToolMenu.Uncheck(GetLang("变量监视"))
            }
            case GetLang("宏监视器"):
            {
                SetMacroMonitorEnabled(!MySoftData.CMDTip)
                if (MySoftData.CMDTip)
                    this.ToolMenu.Check(GetLang("宏监视器"))
                else
                    this.ToolMenu.Uncheck(GetLang("宏监视器"))
            }
            case GetLang("窗口置顶"):
            {
                this._topOn := !this._topOn
                if (IsObject(this.ui))
                    this.ui.Update("Window", "Topmost", this._topOn ? "True" : "False")
                this.ToolMenu.ToggleCheck(GetLang("窗口置顶"))
            }
            case this._DebugRunLabel():
            {
                item := this._SpecialItem()
                if (item && item.ColorState != 0)
                    return
                FeedbackDiagnostics.Edit("运行调试")
                this.ResetDebugState()
                MacroStr := this.GetMacroStr()
                MacroStr := GetLangMacro(macroStr, 2)
                if (InStr(MacroStr, CmdDebugMark()))
                    MacroStr := StrSplit(MacroStr, CmdDebugMark(), 2)[2]
                else if (InStr(MacroStr, Chr(0x2B50)))
                    MacroStr := StrSplit(MacroStr, Chr(0x2B50), 2)[2]
                MyCMDTipGui.Hide()
                if (RunEditorMacroPreview(MacroStr, false, this.WindowBindingContext))
                    Toast.Show(GetLang("调试运行结束"))
            }
            case this._ContinueLabel():
            {
                FeedbackDiagnostics.Edit("继续调试")
                this.ContinueRun()
            }
            case this._StepOverLabel():
            {
                FeedbackDiagnostics.Edit("逐过程调试")
                this.StepOver()
            }
            case this._StepIntoLabel():
            {
                FeedbackDiagnostics.Edit("逐语句调试")
                this.StepInto()
            }
            case this._StepOutLabel():
            {
                FeedbackDiagnostics.Edit("跳出调试")
                this.StepOut()
            }
            case this._RunToCursorLabel():
            {
                FeedbackDiagnostics.Edit("运行到光标")
                this.RunToCursor()
            }
            case this._ToggleSkipLabel():
            {
                this.ToggleSkipSelected()
            }
            case this._RestartLabel():
            {
                FeedbackDiagnostics.Edit("重新执行调试")
                this.RestartDebug()
            }
            case GetLang("终止"):
            {
                FeedbackDiagnostics.Edit("终止调试")
                KillSingleTableMacro(MySoftData.SpecialTableItem)
                this.ResetDebugState()
                if (MyCMDTipGui._IsVisible())
                    MyCMDTipGui.AddCMD(GetLang("终止"))
            }
        }
        this._SyncToolToggleDots()
    }

    ContentMenuHandler(cmdStr, *) {
        if (this._sideMode && !this._sideActive) {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin._sideTree)) {
                ed := MyMainWin._sideTree.ActiveEditor()
                if (IsObject(ed) && ed != this) {
                    ed.ContentMenuHandler(cmdStr)
                    return
                }
            }
            return
        }
        itemText := ""
        if (this.CurItemID)
            try itemText := this.MacroTreeViewCon.GetText(this.CurItemID)
        ; 清理→前缀用于状态判断
        cleanItemText := CmdStripCurPos(itemText)
        paramsArr := StrSplit(cmdStr, "_")
        if (paramsArr.Length == 2) {
            modeType := 5
            if (paramsArr[1] == "Next")
                modeType := 4
            else if (paramsArr[1] == "Root")
                modeType := 1
            else if (paramsArr[1] == "Add")
                modeType := 5
            this.CmdEditType := modeType
            if (!this.SubGuiMap.Has(paramsArr[2]))
                return
            subGui := this.SubGuiMap[paramsArr[2]]
            this.OnOpenSubGui(subGui, modeType)
            return
        }

        switch cmdStr {
            case GetLang("编辑"):
            {
                paramsArr := StrSplit(cleanItemText, "_")
                cmd := GetCmdOnlyText(paramsArr[1])
                if (this._IsGraphStartCmd(cmd)) {
                    this._OpenGraphNodeEditor(GetCmdStr(paramsArr[1]), GetCmdSymbol(paramsArr[1]))
                    return
                }
                if (PromptUsesEditor(GetCmdStr(cleanItemText)))
                    cmd := GetLang("提示")
                if (!this.SubGuiMap.Has(cmd))
                    return
                subGui := this.SubGuiMap[cmd]
                this.OnOpenSubGui(subGui, 2)
            }
            case "Skip":
            {
                ; 薄封装：与 Ctrl+/ 同源（单条走 ids=[CurItemID]，语义完全一致）
                this.ToggleSkipSelected()
            }
            case "PackBlockComment":
            {
                this.PackSelectedToBlockComment()
            }
            case "UnpackBlockComment":
            {
                this.UnpackBlockComment()
            }
            case "Debug":
                if (SubStr(cleanItemText, 1, 2) == "🚫") {
                    RmtDialog.Info(GetLang("跳过指令不可设置为调试起点"), "", "Owner" this.Gui.Hwnd)
                    return
                }
                this._ToggleDebugStart(cleanItemText)
            case "Bp":
            {
                ; F3：未接线持久化的实例不响应（与菜单隐藏双保险，杜绝误设静默丢失）
                if (!this._bpAllowed)
                    return
                if (!this.CurItemID)
                    return
                curOn := this.MacroTreeViewCon.IsBreakPoint(this.CurItemID)
                ; 跳过的指令不能新增断点，但仍可删除已有断点。
                if (!curOn && SubStr(cleanItemText, 1, 2) == "🚫") {
                    RmtDialog.Info(GetLang("跳过指令不可设置断点"), "", "Owner" this.Gui.Hwnd)
                    return
                }
                if (SubStr(cleanItemText, 1, 1) == "⎖") {
                    RmtDialog.Info(GetLang("该行不可设置断点"), "", "Owner" this.Gui.Hwnd)
                    return
                }
                this.MacroTreeViewCon.SetBreakPoint(this.CurItemID, !curOn)
                this._NotifyBpChanged()
            }
            case "BpCond":
            {
                if (!this._bpAllowed || !this.CurItemID)
                    return
                curOn := this.MacroTreeViewCon.IsBreakPoint(this.CurItemID)
                if (!curOn && SubStr(cleanItemText, 1, 2) == "🚫") {
                    RmtDialog.Info(GetLang("跳过指令不可设置断点"), "", "Owner" this.Gui.Hwnd)
                    return
                }
                if (SubStr(cleanItemText, 1, 1) == "⎖") {
                    RmtDialog.Info(GetLang("该行不可设置断点"), "", "Owner" this.Gui.Hwnd)
                    return
                }
                curCond := this.GetBreakpointCondition(this.CurItemID)
                if (curCond == "" && curOn)
                    curCond := "true"
                this._ShowBpCondDialog(this.CurItemID, curCond)
            }
            case GetLang("复制"):
            {
                FeedbackDiagnostics.Edit("复制指令")
                selectedItems := this.GetMultiSelectedItems()
                if (selectedItems.Length <= 1) {
                    newCmd := FullCopyCmd(cleanItemText)
                    SetClipboard(newCmd)
                    Toast.Show(GetLang("已复制"))
                    return
                }

                ; 多選複製：依 TreeView 中的原始順序輸出，以逗號組成可再次 SplitMacro() 的宏字串。
                copyStr := ""
                for itemID in selectedItems {
                    try {
                        text := this.MacroTreeViewCon.GetText(itemID)
                    } catch as e {
                            try RMTLogDiag("宏编辑器", "读取节点文本失败: " e.Message)
                        continue
                    }
                    text := CmdStripCurPos(CmdStripDebug(text))
                    if (text == "" || SubStr(text, 1, 1) == "⎖")
                        continue
                    cmd := FullCopyCmd(text)
                    if (cmd != "")
                        copyStr .= (copyStr == "" ? "" : ",") cmd
                }
                if (copyStr != "") {
                    SetClipboard(copyStr)
                    Toast.Show(GetLang("已复制"))
                }
            }
            case GetLang("剪切"):
            {
                FeedbackDiagnostics.Edit("剪切指令")
                selectedItems := this.GetMultiSelectedItems()
                if (selectedItems.Length <= 1) {
                    newCmd := FullCopyCmd(cleanItemText)
                    if (newCmd != "") {
                        SetClipboard(newCmd)
                        this.OnDeleteCmd()
                        Toast.Show(GetLang("已复制"))
                    }
                    return
                }
                copyStr := ""
                for itemID in selectedItems {
                    try {
                        text := this.MacroTreeViewCon.GetText(itemID)
                    } catch as e {
                        try RMTLogDiag("宏编辑器", "读取节点文本失败: " e.Message)
                        continue
                    }
                    text := CmdStripCurPos(CmdStripDebug(text))
                    if (text == "" || SubStr(text, 1, 1) == "⎖")
                        continue
                    cmd := FullCopyCmd(text)
                    if (cmd != "")
                        copyStr .= (copyStr == "" ? "" : ",") cmd
                }
                if (copyStr != "") {
                    SetClipboard(copyStr)
                    this.OnDeleteCmd()
                    Toast.Show(GetLang("已复制"))
                }
            }
            case GetLang("粘贴"):
            {
                res := this.PasteClipboardCommands(A_Clipboard)
                if (!res.ok)
                    Toast.Warning(res.reason)
                else if (res.count > 1)
                    Toast.Show(Format(GetLang("已粘贴 {1} 条指令"), res.count))
                else
                    Toast.Show(GetLang("已粘贴"))
            }
            case "SharedCopy":
            {
                if (!MainSoftData.SharedCopy)
                    return
                FeedbackDiagnostics.Edit("共享复制指令")
                ; 保留原指令及内部序列号，粘贴后仍引用同一份指令配置。
                selectedItems := this.GetMultiSelectedItems()
                if (selectedItems.Length <= 1) {
                    SetClipboard(CmdStripDebug(cleanItemText))
                    Toast.Show(GetLang("已复制"))
                    return
                }

                copyStr := ""
                for itemID in selectedItems {
                    try {
                        text := this.MacroTreeViewCon.GetText(itemID)
                    } catch as e {
                            try RMTLogDiag("宏编辑器", "读取节点文本失败: " e.Message)
                        continue
                    }
                    text := CmdStripCurPos(CmdStripDebug(text))
                    if (text == "" || SubStr(text, 1, 1) == "⎖")
                        continue
                    if (text != "")
                        copyStr .= (copyStr == "" ? "" : ",") text
                }
                if (copyStr != "")
                    SetClipboard(copyStr)
                Toast.Show(GetLang("已复制"))
            }
            case "BranchCopy":
                FeedbackDiagnostics.Edit("复制分支指令")
            {
                ; 分支／循环体容器不是实际指令，复制时应复制其内部宏内容。
                if (!this.IsContainerNode(cleanItemText))
                    return

                branchMacroStr := this.GetTreeMacroStr(this.CurItemID)
                if (branchMacroStr == "") {
                    SetClipboard("")
                } else {
                    cmds := SplitMacro(branchMacroStr)
                    copyStr := ""
                    for _, text in cmds {
                        text := Trim(text, " `t`r`n")
                        if (text == "")
                            continue
                        text := CmdStripCurPos(CmdStripDebug(text))
                        cmd := FullCopyCmd(text)
                        if (cmd != "")
                            copyStr .= (copyStr == "" ? "" : ",") cmd
                    }
                    SetClipboard(copyStr)
                }
                Toast.Show(GetLang("已复制"))
            }
            case "BranchSharedCopy":
                FeedbackDiagnostics.Edit("共享复制分支指令")
            {
                ; 共享复制保留分支內部的原始宏文字，不重新分配内部序列号。
                if (!this.IsContainerNode(cleanItemText))
                    return

                branchMacroStr := this.GetTreeMacroStr(this.CurItemID)
                SetClipboard(branchMacroStr)
                Toast.Show(GetLang("已复制"))
                return
            }
            case GetLang("删除"):
            {
                this.OnDeleteCmd()
            }
        }
    }

    _BlockSelection() {
        tree := this.MacroTreeViewCon
        ids := this.MultiSelectItems.Count == 1 && this.MultiSelectItems.Has(this.CurItemID)
            ? [this.CurItemID] : this.GetMultiSelectedItems()
        if (!ids.Length && this.CurItemID)
            ids.Push(this.CurItemID)
        for i, id in ids {
            if (this._IsImmovableNode(tree.GetText(id)))
                return []
            ; 仅允许连续同级指令，打包不改变执行顺序。
            if (i > 1 && tree.GetNext(ids[i - 1]) != id)
                return []
        }
        return ids
    }

    _CanUnpackBlock(ids) {
        if (ids.Length != 1)
            return false
        tree := this.MacroTreeViewCon
        ; 拆掉已跳过的外层会意外启用内部指令。
        head := StrSplit(tree.GetText(ids[1]), "_", , 2)[1]
        return this._IsBlockItem(ids[1]) && tree.GetChild(ids[1]) && !InStr(head, "🚫")
    }

    ; 同级优先轮换，邻近区块和外层区块按颜色距离避让。
    _SuggestBlockColor(parent, anchor := 0) {
        tree := this.MacroTreeViewCon
        siblings := parent ? tree.nodes[parent].children : tree.roots
        pos := anchor ? tree.nodes[anchor].siblingIndex : siblings.Length + 1
        usage := Map(), nearby := []
        for i, node in siblings {
            if (!tree._IsBlockCommentNode(node))
                continue
            hex := StrUpper(tree._BlockCommentColor(node))
            usage[hex] := usage.Get(hex, 0) + 1
            if (Abs(i - pos) <= 2)
                nearby.Push(hex)
        }
        while (parent) {
            if (this._IsBlockItem(parent))
                nearby.Push(tree._BlockCommentColor(tree.nodes[parent]))
            parent := tree.GetParent(parent)
        }
        best := "", bestScore := -1
        for hex in BlockCommentGui.Palette {
            distance := 65536
            for other in nearby {
                sum := 0
                for start in [2, 4, 6] {
                    delta := Integer("0x" SubStr(hex, start, 2)) - Integer("0x" SubStr(other, start, 2))
                    sum += delta * delta
                }
                distance := Min(distance, sum)
            }
            score := distance / (1 + usage.Get(hex, 0)) ** 2
            if (score > bestScore)
                best := hex, bestScore := score
        }
        return best
    }

    PackSelectedToBlockComment() {
        ids := this._BlockSelection()
        if (!ids.Length)
            return
        data := BlockCommentData()
        data.Color := this._SuggestBlockColor(this.MacroTreeViewCon.GetParent(ids[1]), ids[1])
        data.SerialStr := AllocateCommandSerial("区块注释")
        for i, id in ids {
            cmd := CmdStripCurPos(this.MacroTreeViewCon.GetText(id))
            data.BodyMacro .= (i == 1 ? "" : ",") MySoftData.ParseCmdJoyDisplay(cmd)
        }
        data.BodyMacro := GetLangMacro(data.BodyMacro, 2)
        SaveMacroCMDData(data)
        this._ReplaceBlockSelection(ids, [GetLangCmd(data.SerialStr, 1) "_" data.Title])
    }

    UnpackBlockComment() {
        ids := this._BlockSelection()
        if (!this._CanUnpackBlock(ids))
            return
        cmds := SplitMacro(this.GetTreeMacroStr(ids[1]))
        if (cmds.Length)
            this._ReplaceBlockSelection(ids, cmds)
    }

    _ReplaceBlockSelection(ids, commands) {
        tree := this.MacroTreeViewCon
        parent := tree.GetParent(ids[1])
        anchor := tree.GetPrev(ids[1])
        if (!anchor)
            anchor := "First"
        this._PushUndo()
        this.ResetDebugState()
        this.ClearMultiSelection()
        tree.Opt("-Redraw")
        try {
            for i, cmd in commands {
                anchor := tree.Add(MySoftData.FormatCmdJoyDisplay(cmd), parent, anchor " " this.GetCmdIconStr(cmd))
                if (i == 1)
                    first := anchor
                this.TreeAddBranch(anchor, cmd)
            }
            for id in ids
                tree.Delete(id)
            if (parent) {
                owner := this._BodyOwner(parent)
                this.SaveCommandData(tree.GetText(owner), this.GetTreeMacroStr(parent), parent)
            } else
                this.LastItemID := tree.roots[-1].id
            this._ApplyBreakpoints(this._bpStr)
        } finally {
            tree.Opt("+Redraw")
        }
        this.CurItemID := first
        this.SetSingleMultiSelection(first)
        tree.Modify(first, "Select")
        this._NotifyMacroChanged()
    }
