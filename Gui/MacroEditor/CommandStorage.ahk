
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
                    if (Data.HasOwnProp("ControlTypeArr") && Data.ControlTypeArr is Array && Data.ControlTypeArr.Length >= ItemNumber)
                        Data.ControlTypeArr.RemoveAt(ItemNumber)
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

    ; 文本模式直接修改 JSON 中的「指令配置」时，按 SerialStr 逐条比对并增量落盘。
    ; 仅在用户实际保存/确认时调用；未变更的条目严格跳过 SaveMacroCMDData / CfgWrite。
    _ApplyTextModeCommandConfigs(rawText := "") {
        if (!IsObject(this.MacroEditTextCon) || !this.MacroEditTextCon.Visible)
            return true
        if (rawText == "")
            rawText := this.MacroEditTextCon.Value
        trimmed := Trim(rawText, " `t`r`n")
        if (SubStr(trimmed, 1, 1) != "{")
            return true
        try {
            parsed := JSON.parse(trimmed, , false)
        } catch as err {
            RMTLog(RMT_LV_ERROR, "config", "MacroEditGui", "文本模式解析宏JSON失败: " err.Message)
            return false
        }
        if (!IsObject(parsed))
            return true
        cmdConfigMap := ObjAccess(parsed, ["指令配置", "CommandConfig", "commandConfig"])
        if (!IsObject(cmdConfigMap))
            return true

        written := 0
        skipped := 0
        failed := 0
        enum := EnumerateObject(cmdConfigMap)
        for _, pair in enum.Keys {
            serialKey := Trim(String(pair["key"]))
            entry := pair["value"]
            if (serialKey == "" || !IsObject(entry)) {
                failed++
                RMTLog(RMT_LV_ERROR, "config", "MacroEditGui", "文本模式指令配置条目无效: " serialKey)
                continue
            }
            SplitSerialTextAndNumbers(serialKey, &textOnly, &numbersOnly)
            cmdKey := GetCommandKey(textOnly)
            if (numbersOnly == "" || !MySoftData.DataFileMap.Has(cmdKey)) {
                failed++
                RMTLog(RMT_LV_ERROR, "config", "MacroEditGui", "文本模式未知指令序列号: " serialKey)
                continue
            }
            normalizedSerial := cmdKey numbersOnly
            configRaw := ObjAccess(entry, ["配置", "Config", "config"])
            try {
                if (Type(configRaw) == "String")
                    newData := JSON.parse(configRaw, , false)
                else if (IsObject(configRaw))
                    newData := configRaw
                else
                    throw ValueError("配置字段不是JSON字符串或对象")
                if (!IsObject(newData))
                    throw ValueError("配置JSON解析结果不是对象")
                newData.SerialStr := normalizedSerial
                NormalizeCommandData(cmdKey, newData)
                newStr := SerializeCommandData(newData, cmdKey)

                oldData := GetMacroCMDData(normalizedSerial)
                oldStr := SerializeCommandData(oldData, cmdKey)
                if (oldStr == newStr) {
                    skipped++
                    continue
                }
                SaveMacroCMDData(newData)
                written++
            } catch as err {
                failed++
                RMTLog(RMT_LV_ERROR, "config", "MacroEditGui", "文本模式保存指令配置失败 (" normalizedSerial "): " err.Message)
            }
        }
        if (written > 0 || failed > 0)
            RMTLog(failed > 0 ? RMT_LV_WARN : RMT_LV_INFO, "config", "MacroEditGui", "文本模式指令配置增量保存: 写入=" written " 跳过=" skipped " 失败=" failed)
        return failed == 0
    }
