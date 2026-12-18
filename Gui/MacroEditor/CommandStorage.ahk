
    ; 区块同时是指令和内容容器，其他分支的配置属于上一级指令。
    _IsBlockItem(id) {
        tree := this.MacroTreeViewCon
        return id && tree.nodes.Has(id) && tree._IsBlockCommentNode(tree.nodes[id])
    }

    _IsReadOnlyBranch(id) {
        nodes := this.MacroTreeViewCon.nodes
        return nodes.Has(id) && nodes[id].readOnlyHint != ""
    }

    _BodyOwner(id) {
        return this._IsBlockItem(id) ? id : this.MacroTreeViewCon.GetParent(id)
    }

    ; 拖动只清空分支内容；显式删除容器时才删除如果Pro的条件。
    SaveCommandData(RealCommandStr, macroStr, nodeItemID, preserveBranch := false) {
        if (this._IsReadOnlyBranch(nodeItemID))
            return
        serial := GetCmdStr(CmdStripCurPos(StrSplit(RealCommandStr, "_", , 2)[1]))
        cmd := GetCommandKey(GetCmdOnlyText(serial))
        if (!this._IsTrueFalseCommand(cmd) && cmd != "如果Pro" && cmd != "循环" && cmd != "区块注释")
            return

        Data := GetMacroCMDData(serial)
        macroStr := GetLangMacro(macroStr, 2)
        if (cmd == "循环") {
            Data.LoopBody := macroStr
        }
        else if (cmd == "区块注释") {
            Data.BodyMacro := macroStr
        }
        else if (cmd == "如果Pro") {
            ItemNumber := this.GetItemNumber(nodeItemID)
            if (ItemNumber > Data.VariNameArr.Length) {
                if (macroStr == "" && !preserveBranch)
                    RmtDialog.Info("最后的分支不能删除，已清空分支指令")
                Data.DefaultMacro := Trim(macroStr)
            }
            else {
                if (macroStr == "空条件" || (preserveBranch && macroStr == "")) {
                    Data.MacroArr[ItemNumber] := ""
                }
                else if (macroStr == "") {
                    Data.VariNameArr.RemoveAt(ItemNumber)
                    Data.CompareTypeArr.RemoveAt(ItemNumber)
                    Data.VariableArr.RemoveAt(ItemNumber)
                    Data.LogicTypeArr.RemoveAt(ItemNumber)
                    Data.MacroArr.RemoveAt(ItemNumber)
                }
                else {
                    Data.MacroArr[ItemNumber] := Trim(macroStr)
                }
            }
        }
        else {
            ; 分栏与上下排列共用按分支名称写回的逻辑。
            if (this.MacroTreeViewCon.GetText(nodeItemID) == GetLang("真"))
                Data.TrueMacro := macroStr
            else
                Data.FalseMacro := macroStr
        }

        SaveMacroCMDData(Data)
    }

    GetItemNumber(nodeItemID) {
        ItemNumber := 1
        PreItemID := this.MacroTreeViewCon.GetPrev(nodeItemID)
        while (PreItemID != 0) {
            ItemNumber += 1
            PreItemID := this.MacroTreeViewCon.GetPrev(PreItemID)
        }
        return ItemNumber
    }
