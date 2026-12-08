
    ; 拖动只清空分支内容；显式删除容器时才删除如果Pro的条件。
    SaveCommandData(RealCommandStr, macroStr, nodeItemID, preserveBranch := false) {
        paramArr := StrSplit(RealCommandStr, "_")
        cmd := GetCommandKey(GetCmdOnlyText(paramArr[1]))
        static branchCommands := Map("搜索", true,
            "抓图", true, "如果", true, "如果Pro", true, "循环", true, "区块注释", true)
        if (!branchCommands.Has(cmd))
            return

        ItemNumber := this.GetItemNumber(nodeItemID)
        Data := GetMacroCMDData(paramArr[1])
        macroStr := GetLangMacro(macroStr, 2)
        if (cmd == "循环") {
            Data.LoopBody := macroStr
        }
        else if (cmd == "区块注释") {
            Data.BodyMacro := macroStr
        }
        else if (cmd == "如果Pro") {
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
            ; 空真分支可能未显示；按分支名称写回，不能按当前行序号判断。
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
