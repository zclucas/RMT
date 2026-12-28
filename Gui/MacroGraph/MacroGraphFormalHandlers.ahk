#Requires AutoHotkey v2.0

; 形式化节点：内联变更处理、显隐刷新、摘要（与 MacroGraphFormal.ahk 配套）

class MacroGraphFormalHandlersMixin {

    _FormalChecked(state, key) {
        return state.Has(key) && (state[key] == "True" || state[key] == true || state[key] == 1 || state[key] == "1")
    }

    ; CheckBox 事件 state 往往只有「刚点击的那一个」；读其它勾选前必须从界面补齐，否则会被当成未勾选写回。
    _FormalEnsureCheckInState(state, key) {
        if (!IsObject(state))
            return
        if (state.Has(key))
            return
        if (this.ui == "")
            return
        q := this.ui.Query(key)
        if (q != "")
            state[key] := q
    }

    ; 读勾选写回：补读 UI 后取 0/1；若仍无键则保留原值（避免轻量事件/Flush 空 Map 误清）
    _FormalReadToggle(state, key, current := 0) {
        this._FormalEnsureCheckInState(state, key)
        if (IsObject(state) && state.Has(key))
            return this._FormalChecked(state, key) ? 1 : 0
        return (current == 1 || current == "1" || current == true || current == "True") ? 1 : 0
    }

    _FormalSetVis(id, rowName, visible) {
        if (this.ui != "")
            this.ui.Update(rowName, "Visibility", visible ? "Visible" : "Collapsed")
    }

    _FormalLangKeyFromCombo(items, stateVal) {
        idx := this._IndexInLangArr(items, stateVal)
        return idx >= 0 ? GetLangKey(items[idx + 1]) : GetLangKey(stateVal)
    }

    _FormalParseListIndex(text) {
        if (RegExMatch(String(text), "^(\d+)", &m))
            return Integer(m[1])
        return 1
    }

    _FormalParseInitArr(text) {
        parts := StrSplit(text, ",")
        arr := []
        for p in parts {
            v := Trim(p)
            if (v != "")
                arr.Push(IsNumber(v) ? Number(v) : v)
        }
        return arr.Length ? arr : [1, 2, 3]
    }

    _FormalDFromId(id) {
        if (!this.cmdNodes.Has(id))
            return { type: "" }
        return this._ParseNodeCommand(this.cmdNodes[id].CurCMD)
    }

    _PullEditKeys(state, id, prefixes*) {
        for p in prefixes
            this._PullEditTextIntoState(state, p "_" id)
    }

    _ComboLangKey(state, key, items) {
        this._EnsureComboInState(state, key, items)
        return (state.Has(key) && state[key] != "") ? GetLangKey(state[key]) : ""
    }

    ; ----------------------------------------------------------------- 内联变更处理

    _OnFormalSubMacro(id, field, state, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        originalType := SubMacroGui.CanonicalMacroType(data.MacroType, data.CallType)
        macroType := originalType
        targets := this._subMacroTargets.Get(id, "")
        switch field {
            case "Group":
                idx := this._ComboSelectedIndex("SubGroupCmb_" id) + 1
                if (!targets || macroType == "当前宏" || !targets.Groups.Has(idx) || targets.Groups[idx] == targets.GroupID)
                    return
                targets.GroupID := targets.Groups[idx]
                targetID := SubMacroGui.TargetID(data)
                tableID := data.HasOwnProp("TableSymbol") ? data.TableSymbol : ""
                if (targets.GroupID == "*" || targetID == "" || SubMacroGui.TargetGroup(macroType, targetID, tableID) == targets.GroupID) {
                    this._RefreshSubMacroInline(id, this._FormalDFromId(id), targets.GroupID)
                    return
                }
                data.Serial := data.TableSymbol := data.FoldID := ""
                data.Index := 0
            case "Call":
                callKey := SubMacroGui.CallKey(this._ComboSelectedIndex("SubCallCmb_" id), data.CallType)
                if (callKey == "" || data.CallType == callKey)
                    return
                macroType := SubMacroGui.PreferredType(callKey, data.CallType, macroType, targets ? targets.ExternalType : "触发宏")
                data.CallType := callKey
            case "Type":
                types := SubMacroGui.MacroTypes(data.CallType, originalType)
                idx := this._ComboSelectedIndex("SubTypeCmb_" id) + 1
                if (!types.Has(idx) || types[idx] == macroType)
                    return
                macroType := types[idx]
            case "Target":
                idx := this._ComboSelectedIndex("SubIdxCmb_" id) + 1
                if (!targets || targets.Type != macroType || !targets.IDs.Has(idx))
                    return
                targetID := targets.IDs[idx]
                if (macroType == "模块" || macroType == "宏") {
                    choice := SubMacroGui.ToggleTarget(macroType, targets.GroupID, targets.Tables[idx], targetID)
                    if (!choice || (SubMacroGui.TargetID(data) == targetID && data.HasOwnProp("TableSymbol") && data.TableSymbol == choice.TableSymbol))
                        return
                    SubMacroGui.SetToggleTarget(data, macroType, choice)
                } else {
                    tableItem := GetMacroTypeTargetTable(macroType, targetID)
                    if (!tableItem || (targets.GroupID != "*" && SubMacroGui.TargetGroup(macroType, targetID) != targets.GroupID))
                        return
                    actualIndex := GetItemIndexInTable(tableItem, targetID)
                    if (!actualIndex || (data.Serial == targetID && data.Index == actualIndex))
                        return
                    data.Serial := targetID
                    data.Index := actualIndex
                }
            case "Count":
                if (data.CallType != "插入到当前宏")
                    return
                count := SubMacroGui.CountValue(this._ComboText("SubIns_" id, state))
                if (!SubMacroData.ValidCount(count, true)) {
                    this.ui.Update("SubIns_" id, "Text", data.InsertCount)
                    if (!this.HasProp("_flushSilent") || !this._flushSilent)
                        RmtDialog.Info(GetLang("调用次数应为非负整数或变量"))
                    return
                }
                if (count == data.InsertCount)
                    return
                data.InsertCount := count
        }
        data.MacroType := macroType
        if (macroType != originalType) {
            data.Serial := data.TableSymbol := data.FoldID := ""
            data.Index := 0
        }
        SaveMacroCMDData(data)
        if (field == "Type" || field == "Call" || field == "Group")
            this._RefreshSubMacroInline(id, this._FormalDFromId(id), targets ? targets.GroupID : "")
        else
            this._RefreshFormalSubMacroVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    _FormalVarSlotState(id, slot, d, state := unset) {
        p := "VarS" slot
        opTypes := this._FormalVarOpTypes()
        ot := CmdEnumOpera(d.HasOwnProp("operaType" slot) ? d["operaType" slot] : "赋值")
        ; 默认值须与内联构建(_FillVariableSlot)一致：缺省时变量1为开，其余为关，否则会出现勾选了却收起字段
        on := this._FormalVarSlotOn(d.HasOwnProp("toggle" slot) ? d["toggle" slot] : (slot == 1 ? 1 : 0))
        if (IsSet(state) && IsObject(state)) {
            if (state.Has(p "Tog_" id))
                on := this._FormalChecked(state, p "Tog_" id)
            this._EnsureComboInState(state, p "OpCmb_" id, opTypes)
            if (state.Has(p "OpCmb_" id) && state[p "OpCmb_" id] != "")
                ot := GetLangKey(state[p "OpCmb_" id])
        } else {
            opTxt := this._ComboText(p "OpCmb_" id, unset, opTypes)
            if (opTxt != "")
                ot := GetLangKey(opTxt)
        }
        return { on: on, ot: CmdEnumOpera(ot) }
    }

    _OnFormalVariable(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        opTypes := this._FormalVarOpTypes()
        data.IsIgnoreExist := this._FormalReadToggle(state, "VarIgn_" id, data.IsIgnoreExist)
        for arr in [data.ToggleArr, data.OperaTypeArr, data.VariableArr, data.CopyVariableArr, data.MinVariableArr, data.MaxVariableArr] {
            def := (arr == data.ToggleArr) ? 0 : ""
            while (arr.Length < 4)
                arr.Push(def)
        }
        loop 4 {
            slot := A_Index, p := "VarS" slot
            if ((v := this._ComboLangKey(state, p "OpCmb_" id, opTypes)) != "")
                data.OperaTypeArr[slot] := v
            this._PullEditKeys(state, id, p "Name", p "Copy", p "Min", p "Max")
            if (state.Has(p "Name_" id) && state[p "Name_" id] != "")
                data.VariableArr[slot] := GetVarName(state[p "Name_" id])
            ot := CmdEnumOpera(data.OperaTypeArr[slot])
            if (ot == "系统" || ot == "时间") {
                items := (ot == "系统") ? BuiltinInputItems(GetSystemVarArr()) : BuiltinInputItems(GetTimeCategoryVarArr())
                if ((v := this._ComboLangKey(state, p (ot == "系统" ? "SysCmb_" : "TimeCmb_") id, items)) != "")
                    data.CopyVariableArr[slot] := GetBuiltinVarName(VariableSelectionName(v))
            } else if (ot == "赋值" && state.Has(p "Copy_" id)) {
                data.CopyVariableArr[slot] := TranslateBuiltinVarReferences(state[p "Copy_" id])
            }
            if (state.Has(p "Min_" id) && state[p "Min_" id] != "")
                data.MinVariableArr[slot] := VariableInputText(state[p "Min_" id])
            if (state.Has(p "Max_" id) && state[p "Max_" id] != "")
                data.MaxVariableArr[slot] := VariableInputText(state[p "Max_" id])
        }
        SaveMacroCMDData(data)
        this._RefreshFormalVariableVisibility(id, state)
        this._RefreshVariableSummary(id)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalExVariable(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        extTypes := GetLangArr(["屏幕", "剪切板", "窗口"])
        this._EnsureComboInState(state, "ExTypeCmb_" id, extTypes)
        if (state.Has("ExTypeCmb_" id) && state["ExTypeCmb_" id] != "")
            data.ExtractType := GetConfigKey(state["ExTypeCmb_" id], CmdEnumExtractNames())
        data.AllowLineBreaks := this._FormalReadToggle(state, "ExLines_" id, data.AllowLineBreaks)
        if (state.Has("ExWin_" id))
            data.WinInfo := state["ExWin_" id]
        if (state.Has("ExSX_" id) && state["ExSX_" id] != "")
            data.StartPosX := VariableInputText(state["ExSX_" id])
        if (state.Has("ExSY_" id) && state["ExSY_" id] != "")
            data.StartPosY := VariableInputText(state["ExSY_" id])
        if (state.Has("ExEX_" id) && state["ExEX_" id] != "")
            data.EndPosX := VariableInputText(state["ExEX_" id])
        if (state.Has("ExEY_" id) && state["ExEY_" id] != "")
            data.EndPosY := VariableInputText(state["ExEY_" id])
        if (state.Has("ExCnt_" id) && state["ExCnt_" id] != "")
            data.SearchCount := state["ExCnt_" id] == GetLang("无限") ? -1 : state["ExCnt_" id]
        if (state.Has("ExInt_" id))
            data.SearchInterval := state["ExInt_" id]
        loop 6 {
            slot := A_Index
            p := "ExV" slot
            data.ToggleArr[slot] := this._FormalReadToggle(state, p "Tog_" id, data.ToggleArr[slot])
            if (state.Has(p "Name_" id) && state[p "Name_" id] != "")
                data.VariableArr[slot] := GetVarName(state[p "Name_" id])
        }
        SaveMacroCMDData(data)
        this._RefreshFormalExVariableVisibility(id)
        if (ctrl == "ExTypeCmb_" id) {
            isScreen := data.ExtractType == "屏幕"
            for name in ["ExSX", "ExSY", "ExEX", "ExEY"] {
                items := VariableInputItems(GuiCoordinateCategory(name, isScreen))
                this._SetVariableComboItems(name "_" id, items)
            }
        }
        this._SaveGraphAndNotifyParent()
    }

    ; 变量提取「模板」编辑按钮：复用提取模板编辑器(ExVariableEditGui)，确定后回写模板与输出数量。
    _OnFormalExTemplateEdit(id, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        editor := this.ExVariableGui.MyEditGui
        editor.OwnerHwnd := ""
        editor.SureAction := this._OnFormalExTemplateSure.Bind(this, id)
        editor.ShowGui(data.HasOwnProp("ExtractStr") ? data.ExtractStr : "")
    }

    ; 模板编辑器确定回调：(ExtractStr, VariNum)。回写模板文本、按数量显示输出变量并就地刷新内联。
    _OnFormalExTemplateSure(id, extractStr, variNum, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (data.ExtractStr !== extractStr)
            data.ToggleArr := ExVariableData.Outputs(extractStr)
        data.ExtractStr := extractStr
        SaveMacroCMDData(data)
        if (this.ui != "")
            this.ui.Update("ExStr_" id, "Text", extractStr)
        this._RefreshFormalExVariableVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalOperation(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        ; 图形节点仍按 4 槽展开；指令窗改为动态行后需在此补齐数组长度
        while (data.ToggleArr.Length < 4)
            data.ToggleArr.Push(0)
        while (data.UpdateNameArr.Length < 4)
            data.UpdateNameArr.Push("Result" (data.UpdateNameArr.Length + 1))
        while (data.ExpressionArr.Length < 4)
            data.ExpressionArr.Push("")
        missingExprControls := []
        loop 4 {
            exprControl := "OpS" A_Index "Expr_" id
            if (!state.Has(exprControl))
                missingExprControls.Push(exprControl)
        }
        if (this.ui != "" && missingExprControls.Length > 0) {
            if (missingExprControls.Length == 1)
                state[missingExprControls[1]] := this.ui.Query(missingExprControls[1])
            else
                for name, value in this.ui.Query(missingExprControls*)
                    state[name] := value
        }
        loop 4 {
            slot := A_Index
            p := "OpS" slot
            ; 补读全部勾选：只点「运算2」时 state 常无「运算1」，勿把运算1误写成关
            data.ToggleArr[slot] := this._FormalReadToggle(state, p "Tog_" id, data.ToggleArr[slot])
            if (state.Has(p "Target_" id) && state[p "Target_" id] != "")
                data.UpdateNameArr[slot] := GetVarName(state[p "Target_" id])
            exprControl := p "Expr_" id
            if (!state.Has(exprControl))
                continue
            expression := TranslateOperationExpression(state[exprControl], false)
            if (expression == data.ExpressionArr[slot])
                continue
            try {
                EvaluateExpression(expression, , true)
                data.ExpressionArr[slot] := expression
            } catch Error as e {
                if (this.ui != "")
                    this.ui.Update(exprControl, "Text", TranslateOperationExpression(data.ExpressionArr[slot], true))
                message := (e is OperationExpressionSyntaxError) ? "第 {} 行表达式语法错误：{}" : "第 {} 行表达式计算失败：{}"
                RmtDialog.Info(Format(GetLang(message), slot, GetLang(e.Message)))
            }
        }
        SaveMacroCMDData(data)
        this._RefreshFormalOperationVisibility(id)
        ; 折叠态：刷新摘要显示
        if (this._NodeFolded(id))
            this._RefreshOperationSummary(id)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalRun(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        d := this._FormalDFromId(id)
        if (IsObject(d) && d.type == GetLang("运行")) {
            this._PullEditTextIntoState(state, "RunTarget_" id)
            if (state.Has("RunTarget_" id))
                data.Target := state["RunTarget_" id]
            data.Mode := 1, data.Option := 1
            this._DelProps(data, "StdIn", "SaveNameArr", "Encoding")
            SaveMacroCMDData(data), this._SaveGraphAndNotifyParent()
            return
        }
        encArr := GetLangArr(["UTF-8", "UTF-16", "CP0"])
        if ((v := this._ComboLangKey(state, "RunOptionCmb_" id, GetLangArr(["后台", "默认", "最小化", "最大化"]))) != "")
            data.Option := v
        if ((v := this._ComboLangKey(state, "RunModeCmb_" id, this._FormalRunModeArr())) != "")
            data.Mode := v
        this._PullEditKeys(state, id, "RunTarget", "RunStdIn")
        if (state.Has("RunTarget_" id))
            data.Target := state["RunTarget_" id]
        for k in ["In", "Out", "Err"]
            this._EnsureComboInState(state, "RunEnc" k "Cmb_" id, encArr)
        modeZh := CmdEnumZh(data.Mode, CmdEnumRunModeNames())
        if (modeZh == "不等待") {
            this._DelProps(data, "StdIn", "SaveNameArr", "Encoding")
        } else if (modeZh == "等待+返回值") {
            this._DelProps(data, "StdIn", "Encoding")
            data.SaveNameArr := [(state.Has("RunSave1_" id) && state["RunSave1_" id] != "") ? GetVarName(state["RunSave1_" id]) : "ExitCode"]
        } else if (modeZh == "不等待+输入") {
            data.StdIn := state.Has("RunStdIn_" id) ? state["RunStdIn_" id] : ""
            this._DelProps(data, "SaveNameArr")
            data.Encoding := { In: (state.Has("RunEncInCmb_" id) && state["RunEncInCmb_" id] != "") ? state["RunEncInCmb_" id] : "UTF-8" }
        } else if (modeZh == "等待+输入输出") {
            data.StdIn := state.Has("RunStdIn_" id) ? state["RunStdIn_" id] : ""
            arr := [], defs := ["ExitCode", "StdOut", "StdErr"]
            loop 3
                arr.Push((state.Has("RunSave" A_Index "_" id) && state["RunSave" A_Index "_" id] != "") ? GetVarName(state["RunSave" A_Index "_" id]) : defs[A_Index])
            data.SaveNameArr := arr
            enc := {}
            for k in ["In", "Out", "Err"]
                enc.%k% := (state.Has("RunEnc" k "Cmb_" id) && state["RunEnc" k "Cmb_" id] != "") ? state["RunEnc" k "Cmb_" id] : "UTF-8"
            data.Encoding := enc
        }
        SaveMacroCMDData(data)
        this._RefreshFormalRunVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    ; 文件读写：结果是否仅能为「变量」（其余皆为「数组」），与编辑器 RefreshConVisable 一致。
    _FIOResOnlyVar(operType, operMode) {
        return FileIOResultType(FileIONormType(operType), operMode) == "变量"
    }

    ; 在模式列表中查找某模式键的索引（0 基），未找到返回 -1。
    _FIOModeIdx(modeItems, modeKey) {
        target := GetLang(modeKey)
        loop modeItems.Length {
            if (modeItems[A_Index] == target)
                return A_Index - 1
        }
        return -1
    }

    ; 实时读取文件读写节点当前界面上「类型/模式/保存名」的真实值（直接向 WPF 进程查询，不用事件快照、不读数据缓存）。
    _FIOReadLive(id) {
        d := this._FormalDFromId(id)
        operTypes := this._FIOOperTypes(d)
        otTxt := this._ComboText("FIOTypeCmb_" id, unset, operTypes)
        ot := otTxt != "" ? FileIONormType(otTxt) : ""
        modeItems := ot != "" ? this._FormalFileIOOperModes(ot) : []
        omTxt := this._ComboText("FIOModeCmb_" id, unset, modeItems)
        if (FileManagerCommand.Actions.Has(ot))
            om := GetConfigKey(omTxt, FileManagerCommand.Actions[ot])
        else
            om := ot == "目标标记" ? GetConfigKey(omTxt, ExcelMark.Ranges) : GetLangKey(omTxt)
        sn := ""
        if (this.ui != "") {
            sn := this.ui.Query("FIOSave_" id ">Text")
            if (sn == "")
                sn := this.ui.Query("FIOSave_" id)
        }
        return { ot: ot, om: om, sn: sn }
    }

    _SaveFIOTarget(id, ot, om, saveName) {
        data := this._FormalCommandData(id)
        if (data != "") {
            if (ot == "目标标记") {
                if (data.OperType != ot)
                    data.OperMode := FileIODefaultMode(ot)
                data.MarkRange := om
            } else
                data.OperMode := om
            data.OperType := ot
            if (resultType := FileIOResultType(ot, om)) {
                saveName := FileIOSwitchResultName(saveName, data.SaveType, resultType)
                if (saveName != "")
                    data.SaveName := GetVarName(saveName)
                data.SaveType := resultType
            }
            SaveMacroCMDData(data)
        }
        this._RefreshFileIOOptions(id, ot, om, saveName)
        this._SaveGraphAndNotifyParent()
    }

    ; 操作类型切换：重置下方所有选项——模式列表重建并定位到「第一个」模式，再按 (类型, 第一个模式) 实时刷新下方内容。
    ; 类型实时取自界面控件，模式固定为新类型的第一项，不依赖任何快照/缓存。
    _OnFIOType(id, state, ctrl, event) {
        live := this._FIOReadLive(id)
        ot := live.ot
        if (ot == "")
            return
        ; 完整编辑器回填类别也会触发 SelectionChanged，保留已保存的操作。
        if (FileManagerCommand.Actions.Has(ot)) {
            saved := this._FormalCommandData(id)
            if (IsObject(saved) && saved.OperType == ot)
                return
        }
        modeItems := this._FormalFileIOOperModes(ot)
        om := ot == "目标标记" ? ExcelMark.Ranges[1] : FileIODefaultMode(ot)   ; 切类型 → 模式回到第一个
        if (this.ui != "") {
            this.ui.Update("FIOModeCmb_" id, "ClearItems", "")
            for it in modeItems
                this.ui.Update("FIOModeCmb_" id, "AddItem", it)
            this.ui.Update("FIOModeCmb_" id, "SelectedIndex", 0)
        }
        ; 按 (类型, 第一个模式) 实时刷新下方所有选项
        this._SaveFIOTarget(id, ot, om, live.sn)
    }

    ; 模式切换：类型与模式都【实时】取自界面控件，按 (类型, 模式) 一级一级刷新下方内容，不用快照、不读缓存。
    _OnFIOMode(id, state, ctrl, event) {
        live := this._FIOReadLive(id)
        ot := live.ot, om := live.om
        if (ot == "" || om == "")
            return
        ; 过滤不属于当前类型的模式（类型切换时清空/重建产生的瞬时回显）
        if (this._FIOModeIdx(this._FormalFileIOOperModes(ot), om) < 0)
            return
        ; 按 (类型, 模式) 实时刷新下方所有选项
        this._SaveFIOTarget(id, ot, om, live.sn)
    }

    ; 实时读取 RMT 指令节点当前界面上「类别/指令」的真实值（直接向 WPF 进程查询，不用事件快照、不读数据缓存）。
    _RmtReadLive(id) {
        categories := this._RmtCategories()
        catTxt := this._ComboText("RmtCatCmb_" id, unset, categories)
        cat := RmtCommandCategoryKey(catTxt)
        d := this._FormalDFromId(id)
        ops := this._RmtCategoryOps(catTxt != "" ? catTxt : GetLang("全部"), d.HasOwnProp("rmtOp") ? d.rmtOp : "")
        opTxt := this._ComboText("RmtOpCmb_" id, unset, ops)
        op := RmtCommandActionKey(opTxt)
        return { cat: cat, op: op }
    }

    ; RMT 指令类别
    _RmtCategories() => this.RMTCMDGui.CategoriesArr

    _RmtCategoryOps(category, currentOp := "") {
        lists := this.RMTCMDGui.CategoriesMap
        category := GetLang(RmtCommandCategoryKey(category))
        ops := []
        ; 内联编辑没有模块选择器，只回显已经指定目标的模块操作。
        current := RmtCommandActionKey(currentOp)
        for label in lists.Get(category, lists[GetLang("全部")]) {
            if (label == GetLang(current) || (label != GetLang("禁用模块") && label != GetLang("启用模块")))
                ops.Push(label)
        }
        if ((category == GetLang("全部") || category == GetLang("宏控制")) && current == "暂停所有宏")
            ops.Push(GetLang("暂停所有宏"))
        return ops
    }

    ; 在指令列表中查找某指令键的索引（0 基），未找到返回 -1。
    _RmtOpIdx(ops, opKey) {
        target := GetLang(opKey)
        loop ops.Length {
            if (ops[A_Index] == target)
                return A_Index - 1
        }
        return -1
    }

    ; RMT 指令编辑后重新序列化 CurCMD，保持节点和编辑器内容一致。
    _RmtSyncCurCMD(id, d) {
        if (!this.cmdNodes.Has(id) || d.type != GetLang("RMT指令"))
            return
        this.cmdNodes[id].CurCMD := this._SerializeNodeCommand(d)
    }

    ; 类别切换：重置下方所有选项——指令列表重建并定位到「第一个」指令，再按 (类别, 第一个指令) 实时刷新下方内容。
    _OnRmtCategory(id, state, ctrl, event) {
        live := this._RmtReadLive(id)
        cat := live.cat
        d := this._FormalDFromId(id)
        if (cat == "" || (d.HasOwnProp("rmtCategory") && RmtCommandCategoryKey(d.rmtCategory) == cat))
            return
        ops := this._RmtCategoryOps(cat)
        op := ops.Length > 0 ? RmtCommandActionKey(ops[1]) : "截图"
        if (this.ui != "" && HasMethod(this.ui, "Update")) {
            this.ui.Update("RmtOpCmb_" id, "ClearItems", "")
            for it in ops
                this.ui.Update("RmtOpCmb_" id, "AddXamlItem", this.RMTCMDGui._ChoiceItemXml(it))
            this.ui.Update("RmtOpCmb_" id, "SelectedIndex", 0)
        }
        this._RefreshRmtOptions(id, cat, op)
        d.rmtCategory := cat
        d.rmtOp := op
        if (op != "显示轮盘")
            d.rmtMenuIdx := "1"
        this._RmtSyncCurCMD(id, d)
        this._SaveGraphAndNotifyParent()
    }

    ; 指令切换：类别与指令都【实时】取自界面控件，按 (类别, 指令) 一级一级刷新下方内容
    _OnRmtOp(id, state, ctrl, event) {
        live := this._RmtReadLive(id)
        cat := live.cat, op := live.op
        if (cat == "" || op == "")
            return
        ops := this._RmtCategoryOps(cat, op)
        if (this._RmtOpIdx(ops, op) < 0)
            return
        this._RefreshRmtOptions(id, cat, op)
        d := this._FormalDFromId(id)
        d.rmtCategory := cat
        d.rmtOp := op
        if (op != "显示轮盘")
            d.rmtMenuIdx := "1"
        this._RmtSyncCurCMD(id, d)
        this._SaveGraphAndNotifyParent()
    }

    ; 刷新 RMT 指令节点下方选项（菜单序号的显示/隐藏）
    _RefreshRmtOptions(id, cat, op) {
        showMenu := op == "显示轮盘"
        if (this.ui == "")
            return
        ; 设置行可见性
        this._FormalSetVis(id, "RmtMenuRow_" id, showMenu)
        ; 菜单序号显示时，确保下拉框启用并有数据
        if (showMenu) {
            ; 启用下拉框（因为初始创建时可能被禁用）
            this.ui.Update("RmtMenuCmb_" id, "IsEnabled", "True")
            ; 加载菜单选项
            menuItems := this._FormalMenuIndexItems()
            if (menuItems.Length > 0) {
                this.ui.Update("RmtMenuCmb_" id, "ClearItems", "")
                for item in menuItems {
                    this.ui.Update("RmtMenuCmb_" id, "AddItem", item)
                }
                ; 设置默认选中第一个
                this.ui.Update("RmtMenuCmb_" id, "SelectedIndex", 0)
            }
        }
    }

    ; 普通字段变更（RMT 菜单序号）
    _OnRmtField(id, state, ctrl, event) {
        d := this._FormalDFromId(id)
        if (!IsObject(state))
            state := Map()
        midx := this._ComboSelectedIndex("RmtMenuCmb_" id)
        if (midx >= 0)
            d.rmtMenuIdx := midx + 1
        else if (state.Has("RmtMenuCmb_" id) && state["RmtMenuCmb_" id] != "")
            d.rmtMenuIdx := this._FormalParseListIndex(state["RmtMenuCmb_" id])
        live := this._RmtReadLive(id)
        if (live.cat != "")
            d.rmtCategory := live.cat
        if (live.op != "")
            d.rmtOp := live.op
        this._RmtSyncCurCMD(id, d)
        this._SaveGraphAndNotifyParent()
    }

    ; 文件读写普通字段变更（RMT 菜单序号）
    ; 注：FIO 相关普通字段移到 _OnFIOField 处理
    _OnFIOField(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        encodings := GetLangArr(["UTF-8", "UTF-16", "GBK", "ANSI"])
        this._EnsureComboInState(state, "FIOEncCmb_" id, encodings)
        if (state.Has("FIOPath_" id))
            data.FilePath := state["FIOPath_" id]
        if (state.Has("FIOSheet_" id) && state["FIOSheet_" id] != "")
            data.NameOrSerial := state["FIOSheet_" id]
        if (state.Has("FIOEncCmb_" id) && state["FIOEncCmb_" id] != "")
            data.Encoding := GetLangKey(state["FIOEncCmb_" id])
        if (state.Has("FIORow_" id) && state["FIORow_" id] != "")
            data.RowVar := VariableInputText(state["FIORow_" id])
        if (state.Has("FIOCol_" id) && state["FIOCol_" id] != "")
            data.ColVar := VariableInputText(state["FIOCol_" id])
        if (state.Has("FIORowEnd_" id) && state["FIORowEnd_" id] != "")
            data.RowEndVar := VariableInputText(state["FIORowEnd_" id])
        if (state.Has("FIOColEnd_" id))
            data.ColEndVar := VariableInputText(state["FIOColEnd_" id])
        if (state.Has("FIOTxtRow_" id) && state["FIOTxtRow_" id] != "")
            data.TextRowVar := VariableInputText(state["FIOTxtRow_" id])
        if (state.Has("FIOContent_" id))
            data.Content := state["FIOContent_" id]
        if (state.Has("FIOArr_" id) && state["FIOArr_" id] != "")
            data.ArrName := GetVarName(state["FIOArr_" id])
        if (state.Has("FIOSave_" id) && state["FIOSave_" id] != "")
            data.SaveName := GetVarName(state["FIOSave_" id])
        SaveMacroCMDData(data)
        this._SaveGraphAndNotifyParent()
    }

    ; 下方所有选项的刷新：完全由 (类型, 模式) 决定，不读数据表。
    ; 一级一级判断：保存类型文本 → 保存名列表（变量/数组）→ 各字段行显隐。saveName 仅用于回填下拉文本。
    _RefreshFileIOOptions(id, ot, om, saveName := "") {
        if (this.ui == "")
            return
        isResOnlyVar := this._FIOResOnlyVar(ot, om)
        saveNameList := isResOnlyVar ? GetGuiVarArr() : GetArrayVariableNames()
        this.ui.Update("FIOSave_" id, "ClearItems", "")
        for name in saveNameList
            this.ui.Update("FIOSave_" id, "AddItem", name)
        if (saveName != "")
            this.ui.Update("FIOSave_" id, "Text", saveName)
        this._RefreshFormalFileIOVisibility(id, ot, om)
    }

    ; 切换参数类型下拉显隐（各类型预置独立 ComboBox，不重建列表）
    _RefreshFormalTextOpsArgsTypeSlot(id, tt, at := "") {
        if (this.ui == "")
            return
        ti := this._FormalTextOpsTypeIdx(tt)
        loop this._FormalTextOpsTypeNames().Length
            this.ui.Update("TxtArgsTypeCmb_" A_Index "_" id, "Visibility", A_Index == ti ? "Visible" : "Collapsed")
        if (ti >= 1) {
            items := this._FormalTextOpsArgsTypes(tt)
            sel := (at != "" && items.Length) ? this._IndexInLangArr(items, at) : 0
            if (sel < 0)
                sel := 0
            this.ui.Update("TxtArgsTypeCmb_" ti "_" id, "SelectedIndex", sel)
        }
    }

    ; 文本处理节点下方选项刷新：完全由类型决定，不读数据表。
    ; 参数：tt=类型, at=参数类型(可选), saveName=保存名(可选)
    _RefreshTextOpsOptions(id, tt, at := "", saveName := "") {
        if (this.ui == "")
            return
        autoSaveType := TextOpsResultType(tt, at)
        this.ui.Update("TxtSaveTypeTxt_" id, "Text", GetLang(autoSaveType))
        saveNameList := autoSaveType == "数组" ? GetArrayVariableNames() : GetGuiVarArr()
        this.ui.Update("TxtSave_" id, "ClearItems", "")
        for name in saveNameList
            this.ui.Update("TxtSave_" id, "AddItem", name)
        this.ui.Update("TxtSave_" id, "Text", saveName)
        this._RefreshFormalTextOpsVisibility(id, tt, at)
        if (at == "" && this._FormalTextOpsArgsTypes(tt).Length > 0)
            at := this._FormalTextOpsArgsTypes(tt)[1]
        this._RefreshFormalTextOpsArgsTypeSlot(id, tt, at)
    }

    _OnFormalTextOps(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()

        ; 必须用 ctrl 区分触发源：state 快照含全部已追踪控件，不能靠 Has 判断
        if (ctrl == "TxtTypeCmb_" id || RegExMatch(ctrl, "^TxtArgsTypeCmb_\d+_" id "$")) {
            if (ctrl == "TxtTypeCmb_" id) {
                ttTxt := this._ComboText(ctrl, state, this._FormalTextOpsTypeNames())
                if (ttTxt == "" || data.Type == (tt := GetConfigKey(ttTxt, TextOpsTypeNames())))
                    return
                data.Type := tt, mode := TextOpsDefaultMode(tt)
                data.ArgsType := (tt == "文本拼接") ? "拼接文本" : mode
                data.Name := TextOpsDefaultSource(tt)
                data.ArgsName := TextOpsDefaultArgs(tt, mode)
                if (tt == "文本替换")
                    data.MatchType := mode
            } else {
                tt := data.HasOwnProp("Type") ? data.Type : "文本分割"
                if (ctrl != "TxtArgsTypeCmb_" this._FormalTextOpsTypeIdx(tt) "_" id)
                    return
                atTxt := this._ComboText(ctrl, state, this._FormalTextOpsArgsTypes(tt))
                if (atTxt == "")
                    return
                newMode := GetConfigKey(atTxt, TextOpsModes(tt))
                if (tt == "文本拼接" && newMode == "自定义")
                    newMode := "拼接文本"
                if (data.ArgsType == newMode)
                    return
                data.ArgsType := newMode, data.ArgsName := TextOpsDefaultArgs(tt, newMode)
                if (tt == "文本拼接" || tt == "JSON")
                    data.Name := TextOpsDefaultSource(tt, newMode)
                if (tt == "文本替换")
                    data.MatchType := newMode
                if (tt == "时间戳处理" && newMode == "提取时间量")
                    this.ui.Update("TxtTimestampComponent_" id, "SelectedIndex", TextOpsTimestampComponentIndex(data.ArgsName))
            }
            data.SaveType := TextOpsResultType(tt, data.ArgsType)
            this._RefreshTextOpsFields(id, tt, data.ArgsType, data.Name, data.ArgsName)
            this._RefreshTextOpsOptions(id, tt, data.ArgsType, data.HasOwnProp("SaveName") ? data.SaveName : "")
            SaveMacroCMDData(data)
            this._SaveGraphAndNotifyParent()
            return
        }

        hasChange := false
        if (ctrl == "TxtTimestampComponent_" id && data.Type == "时间戳处理" && data.ArgsType == "提取时间量") {
            labels := TextOpsTimestampComponentLabels(), componentText := this._ComboText(ctrl, state, labels)
            for i, label in labels {
                if (label == componentText) {
                    newComp := TextOpsTimestampComponents()[i][1]
                    if (data.ArgsName != newComp)
                        data.ArgsName := newComp, hasChange := true
                    break
                }
            }
        } else if (state.Has(ctrl)) {
            val := state[ctrl]
            if (ctrl == "TxtName_" id && (val != "" || data.Type == "文本拼接")) {
                newVal := TextOpsUsesArraySource(data.Type, data.ArgsType) ? Trim(val) : VariableInputText(val)
                if (data.Name != newVal)
                    StoreVariableInput(data, "Name", newVal), hasChange := true
            } else if (ctrl == "TxtArgsName_" id && (val != "" || data.Type == "文本拼接")) {
                newVal := this._FormalTextOpsArgsText(data.Type, data.ArgsType, val)
                if (data.ArgsName != newVal)
                    StoreVariableInput(data, "ArgsName", newVal), hasChange := true
            } else if (ctrl == "TxtSearch_" id && data.Search != val) {
                StoreVariableInput(data, "Search", val), hasChange := true
            } else if (ctrl == "TxtReplace_" id && data.Replace != val) {
                StoreVariableInput(data, "Replace", val), hasChange := true
            } else if (ctrl == "TxtSave_" id && val != "" && data.SaveName != (newVal := GetVarName(val))) {
                data.SaveName := newVal, hasChange := true
            }
        }

        if (hasChange) {
            SaveMacroCMDData(data)
            this._SaveGraphAndNotifyParent()
        }
    }

    ; 数组：根据操作类型计算各类显隐/逻辑标志，节点与刷新共用，保证表现一致。
    _ArrFlags(at) {
        IsCreate := at == "创建"
        IsClone := at == "克隆"
        IsDelete := at == "删除"
        IsContain := at == "包含"
        IsGet := at == "取值"
        IsSetValue := at == "赋值"
        IsInsert := at == "插入"
        IsAdd := at == "追加"
        IsRemove := at == "移除"
        IsRemoveLast := at == "移除最后"
        IsReverse := at == "反转"
        IsLength := at == "长度"
        OnlyArgsIndex := IsGet || IsRemove                ; 取值/移除：只要 索引，不要 参数类型/参数值
        OnlyArgsData := IsAdd || IsContain                ; 追加/包含：只要 参数类型/参数值，不要 索引
        IsShowResult := IsGet || IsLength || IsClone || IsRemove || IsRemoveLast || IsContain || IsReverse
        IsShowMainIndex := !IsCreate && !IsDelete
        IsShowArgs := IsGet || IsSetValue || IsInsert || IsAdd || IsRemove || IsContain
        ShowIgn := IsCreate                               ; 仅 创建 显示「忽略已存在」
        return { IsCreate: IsCreate, IsClone: IsClone, IsDelete: IsDelete, IsContain: IsContain
            , IsGet: IsGet, IsSetValue: IsSetValue, IsInsert: IsInsert, IsAdd: IsAdd
            , IsRemove: IsRemove, IsRemoveLast: IsRemoveLast, IsReverse: IsReverse, IsLength: IsLength
            , OnlyArgsIndex: OnlyArgsIndex, OnlyArgsData: OnlyArgsData, IsShowResult: IsShowResult
            , IsShowMainIndex: IsShowMainIndex, IsShowArgs: IsShowArgs, ShowIgn: ShowIgn }
    }

    ; 数组：某些操作类型的「保存类型」固定，返回固定值（"变量"/"数组"），无固定返回 ""。
    _ArrFixedSaveType(at) {
        if (at == "长度" || at == "包含")
            return "变量"
        if (at == "克隆" || at == "反转")
            return "数组"
        return ""
    }

    ; 实时读取数组节点当前界面上「操作类型/参数类型/保存类型」的真实值（直接向 WPF 查询，不用快照/缓存）。
    _ArrReadLive(id) {
        typeNames := GetLangArr(["创建", "克隆", "删除", "包含", "取值", "赋值", "插入", "追加", "移除", "移除最后", "反转", "长度"])
        argsTypes := GetLangArr(["变量或值", "数组"])
        saveTypes := GetLangArr(["变量", "数组"])
        atTxt := this._ComboText("ArrTypeCmb_" id, unset, typeNames)
        agtTxt := this._ComboText("ArrArgsTypeCmb_" id, unset, argsTypes)
        stTxt := this._ComboText("ArrSaveTypeCmb_" id, unset, saveTypes)
        at := atTxt != "" ? GetConfigKey(atTxt, ArrayGui.ActionKeys) : ""
        agt := agtTxt != "" ? GetConfigKey(agtTxt, ["变量或值", "数组"]) : ""
        st := stTxt != "" ? GetConfigKey(stTxt, ["变量", "数组"]) : ""
        return { at: at, agt: agt, st: st }
    }

    ; 操作类型/参数类型/保存类型 任一变更：三者都【实时】取自界面控件，按其值一级一级刷新下方内容，不用快照/缓存。
    _OnFormalArray(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        live := this._ArrReadLive(id)
        at := live.at != "" ? live.at : (data.HasOwnProp("Type") ? data.Type : "创建")
        agt := live.agt != "" ? live.agt : (data.HasOwnProp("ArgsType") ? data.ArgsType : "变量或值")
        fixedSt := this._ArrFixedSaveType(at)
        st := fixedSt != "" ? fixedSt : (live.st != "" ? live.st : (data.HasOwnProp("SaveType") ? data.SaveType : "变量"))
        ; 持久化布局相关字段
        data.Type := at
        if (agt == "数组" && data.HasOwnProp("ArgsName"))
            data.ArgsName := VariableSelectionName(data.ArgsName)
        data.ArgsType := agt
        data.SaveType := st
        f := this._ArrFlags(at)
        if (!f.ShowIgn)
            data.IsIgnoreExist := 0
        SaveMacroCMDData(data)
        ; 实时刷新下方所有选项（含保存类型固定、参数值/保存名列表、各行显隐）
        this._RefreshArrayOptions(id, at, agt, st
            , data.HasOwnProp("ArgsName") ? data.ArgsName : ""
            , data.HasOwnProp("SaveName") ? data.SaveName : "")
        this._SaveGraphAndNotifyParent()
    }

    ; 普通字段变更：只写入对应字段，不触碰类型/派生显隐（这些字段不影响布局）。
    _OnArrField(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (state.Has("ArrName_" id) && state["ArrName_" id] != "")
            data.Name := GetVarName(state["ArrName_" id])
        if (state.Has("ArrInit_" id))
            data.InitArr := this._FormalParseInitArr(state["ArrInit_" id])
        if (!this._FormalReadToggle(state, "ArrUseSub_" id, data.MainIndex != 0))
            data.MainIndex := 0
        else if (state.Has("ArrMain_" id) || ctrl == "ArrUseSub_" id) {
            ; 点击勾选框时事件可能只携带勾选状态。
            mi := state.Has("ArrMain_" id) ? state["ArrMain_" id] : this.ui.Query("ArrMain_" id)
            data.MainIndex := mi == "" ? 1 : VariableInputText(mi)
        }
        if (state.Has("ArrArgsIdx_" id) && state["ArrArgsIdx_" id] != "")
            data.ArgsIndex := VariableInputText(state["ArrArgsIdx_" id])
        if (state.Has("ArrArgsName_" id) && state["ArrArgsName_" id] != "") {
            if (data.ArgsType == "数组")
                data.ArgsName := VariableSelectionName(state["ArrArgsName_" id])
            else
                StoreVariableInput(data, "ArgsName", state["ArrArgsName_" id])
        }
        if (state.Has("ArrSave_" id) && state["ArrSave_" id] != "")
            data.SaveName := GetVarName(state["ArrSave_" id])
        ; 忽略已存在：仅 创建 生效，其余强制 false
        ShowIgn := (data.Type == "创建")
        if (!IsObject(state))
            state := Map()
        data.IsIgnoreExist := (ShowIgn && this._FormalReadToggle(state, "ArrIgn_" id, data.IsIgnoreExist)) ? 1 : 0
        SaveMacroCMDData(data)
        this._SaveGraphAndNotifyParent()
    }

    ; 下方所有选项的刷新：完全由 (操作类型, 参数类型, 保存类型) 决定。
    ; 一级一级：行显隐 → 保存类型固定/释放 → 参数值列表(变量/数组) → 保存名列表(变量/数组)。
    _RefreshArrayOptions(id, at, argsType, saveType, argsName := "", saveName := "") {
        if (this.ui == "")
            return
        f := this._ArrFlags(at)
        fixedSt := this._ArrFixedSaveType(at)
        effSt := fixedSt != "" ? fixedSt : saveType
        showIdx := f.IsShowArgs && !f.OnlyArgsData
        showData := f.IsShowArgs && !f.OnlyArgsIndex
        this._FormalSetVis(id, "ArrIgnRow_" id, f.ShowIgn)
        this._FormalSetVis(id, "ArrInitRow_" id, f.IsCreate)
        this._FormalSetVis(id, "ArrMainRow_" id, f.IsShowMainIndex)
        this._FormalSetVis(id, "ArrArgsIdxRow_" id, showIdx)
        this._FormalSetVis(id, "ArrArgsTypeRow_" id, showData)
        this._FormalSetVis(id, "ArrArgsNameRow_" id, showData)
        this._FormalSetVis(id, "ArrSaveTypeRow_" id, f.IsShowResult)
        this._FormalSetVis(id, "ArrSaveRow_" id, f.IsShowResult)
        ; 保存类型固定/释放
        saveTypes := GetLangArr(["变量", "数组"])
        this.ui.Update("ArrSaveTypeCmb_" id, "SelectedIndex", this._IndexInLangArr(saveTypes, GetLang(effSt)))
        this.ui.Update("ArrSaveTypeCmb_" id, "IsEnabled", fixedSt != "" ? "False" : "True")
        ; 参数值列表（变量或值→变量列表；数组→数组列表）
        argsNameList := (argsType == "数组") ? GetArrayVariableNames() : GetGuiVarReferences("all")
        this.ui.Update("ArrArgsName_" id, "ClearItems", "")
        for n in argsNameList
            this.ui.Update("ArrArgsName_" id, "AddItem", n)
        if (argsName != "")
            this.ui.Update("ArrArgsName_" id, "Text", GetVariableComboText(argsNameList, argsName))
        ; 保存名列表（变量→变量列表；数组→数组列表）
        saveNameList := (effSt == "数组") ? GetArrayVariableNames() : GetGuiVarArr()
        this.ui.Update("ArrSave_" id, "ClearItems", "")
        for n in saveNameList
            this.ui.Update("ArrSave_" id, "AddItem", n)
        if (saveName != "")
            this.ui.Update("ArrSave_" id, "Text", saveName)
    }

    _OnFormalBGMouse(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "" || (data.HasOwnProp("UnifiedMouse") && data.UnifiedMouse))
            return
        if (!IsObject(state))
            state := Map()
        opTypes := GetLangArr(CmdEnumBgOperNames())
        mouseTypes := GetLangArr(CmdEnumBGMouseNames())
        this._EnsureComboInState(state, "BgmOpCmb_" id, opTypes)
        this._EnsureComboInState(state, "BgmMouseCmb_" id, mouseTypes)
        if (state.Has("BgmTitle_" id))
            data.TargetTitle := state["BgmTitle_" id]
        if (state.Has("BgmOpCmb_" id) && state["BgmOpCmb_" id] != "")
            data.OperateType := GetConfigKey(state["BgmOpCmb_" id], CmdEnumBgOperNames())
        if (state.Has("BgmMouseCmb_" id) && state["BgmMouseCmb_" id] != "")
            data.MouseType := GetConfigKey(state["BgmMouseCmb_" id], CmdEnumBGMouseNames())
        this._PullEditTextIntoState(state, "BgmTime_" id)
        if (state.Has("BgmTime_" id) && state["BgmTime_" id] != "")
            data.ClickTime := state["BgmTime_" id]
        if (state.Has("BgmX_" id) && state["BgmX_" id] != "")
            data.PosVarX := VariableInputText(state["BgmX_" id])
        if (state.Has("BgmY_" id) && state["BgmY_" id] != "")
            data.PosVarY := VariableInputText(state["BgmY_" id])
        if (state.Has("BgmSV_" id))
            data.ScrollV := state["BgmSV_" id]
        if (state.Has("BgmSH_" id))
            data.ScrollH := state["BgmSH_" id]
        this._EnsureComboInState(state, "BgmMode_" id, GetLangArr(["绝对移动", "相对移动"]))
        if (state.Has("BgmMode_" id) && state["BgmMode_" id] != "")
            data.MouseMoveMode := GetConfigKey(state["BgmMode_" id], ["绝对移动", "相对移动"])
        for prefix, field in Map("BgmSpeed_", "Speed", "BgmEndX_", "EndPosVarX", "BgmEndY_", "EndPosVarY") {
            this._PullEditTextIntoState(state, prefix id)
            if (state.Has(prefix id) && state[prefix id] != "")
                data.%field% := VariableInputText(state[prefix id])
        }
        if (data.MouseType == "光标")
            data.OperateType := "移动"
        SaveMacroCMDData(data)
        this._RefreshFormalBGMouseVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    ; 后台鼠标「编辑」按钮：打开窗口信息编辑器，确定后回写目标窗口标题。
    _OnFormalBGMouseTitleEdit(id, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        adapter := { Value: data.TargetTitle }
        MyFrontInfoGui.OwnerHwnd := ""
        MyFrontInfoGui.HideAction := ""
        MyFrontInfoGui.SureAction := this._OnFormalBGMouseTitleEditSure.Bind(this, id, adapter)
        MyFrontInfoGui.ShowGui(adapter)
    }

    _OnFormalBGMouseTitleEditSure(id, adapter, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        data.TargetTitle := adapter.Value
        SaveMacroCMDData(data)
        if (this.ui != "")
            this.ui.Update("BgmTitle_" id, "Text", adapter.Value)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalBGKey(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        types := GetLangArr(this._KeyActionNames())
        this._EnsureComboInState(state, "BgkTypeCmb_" id, types)
        if (state.Has("BgkTypeCmb_" id) && state["BgkTypeCmb_" id] != "")
            data.Type := GetLangKey(state["BgkTypeCmb_" id])
        if (state.Has("BgkFront_" id))
            data.FrontStr := state["BgkFront_" id]
        if (state.Has("BgkTime_" id))
            data.ClickTime := state["BgkTime_" id]
        if (state.Has("BgkCount_" id))
            data.ClickCount := state["BgkCount_" id]
        if (state.Has("BgkInter_" id))
            data.ClickInterval := state["BgkInter_" id]
        SaveMacroCMDData(data)
        this._RefreshFormalBGKeyVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    ; 后台按键「编辑」按钮：打开窗口信息编辑器，确定后回写前台信息。
    _OnFormalBGKeyFrontEdit(id, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        adapter := { Value: data.FrontStr }
        MyFrontInfoGui.OwnerHwnd := ""
        MyFrontInfoGui.HideAction := ""
        MyFrontInfoGui.SureAction := this._OnFormalBGKeyFrontEditSure.Bind(this, id, adapter)
        MyFrontInfoGui.ShowGui(adapter)
    }

    _OnFormalBGKeyFrontEditSure(id, adapter, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        data.FrontStr := adapter.Value
        SaveMacroCMDData(data)
        if (this.ui != "")
            this.ui.Update("BgkFront_" id, "Text", adapter.Value)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalWindowManage(id, state, ctrl, event) {
        if (this.HasOwnProp("_wmModeUpdating") && this._wmModeUpdating)
            return
        actions := this._FormalWindowManageActions(id)
        if (!IsObject(state))
            state := Map()
        if (ctrl == "WmActCmb_" id) {
            atTxt := this._ComboText(ctrl, state, actions)
            if (atTxt == "")
                return
            at := GetConfigKey(atTxt, WindowCommandActionKeys("窗口管理"))
            data := this._FormalCommandData(id)
            if (data == "")
                return
            if (WindowActionGroup(data.ActionType) != at) {
                nextAction := WindowGroupActions(at)[1]
                WindowEnsureResults(data)
                Loop 7 {
                    prop := "ResultVar" A_Index
                    value := WindowNextResultName(data.%prop%, data.ActionType, nextAction, A_Index)
                    if (value != data.%prop%) {
                        data.%prop% := value
                        this.ui.Update("WmResult" A_Index "_" id, "Text", value)
                    }
                }
                data.ActionType := nextAction
            }
            SaveMacroCMDData(data)
            this._RefreshWmModes(id, data.ActionType)
            this._RefreshFormalWindowManageVisibility(id, data.ActionType)
            this._SaveGraphAndNotifyParent()
            return
        }
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (ctrl == "WmModeCmb_" id) {
            group := WindowActionGroup(data.ActionType)
            mode := this._ComboText(ctrl, state, WindowGroupModes(group))
            if (mode == "")
                return
            data.ActionType := WindowActionFromMode(group, mode)
            SaveMacroCMDData(data)
            this._RefreshFormalWindowManageVisibility(id, data.ActionType)
            this._SaveGraphAndNotifyParent()
            return
        }
        if (state.Has("WmWin_" id))
            data.SearchValue := state["WmWin_" id]
        if (state.Has("WmX_" id) && state["WmX_" id] != "")
            data.PosX := VariableInputText(state["WmX_" id])
        if (state.Has("WmY_" id) && state["WmY_" id] != "")
            data.PosY := VariableInputText(state["WmY_" id])
        if (state.Has("WmW_" id) && state["WmW_" id] != "")
            data.Width := VariableInputText(state["WmW_" id])
        if (state.Has("WmH_" id) && state["WmH_" id] != "")
            data.Height := VariableInputText(state["WmH_" id])
        if (state.Has("WmTitle_" id) && state["WmTitle_" id] != "")
            data.NewTitle := TranslateBuiltinVarReferences(state["WmTitle_" id])
        if (state.Has("WmTrans_" id) && state["WmTrans_" id] != "")
            data.Transparency := VariableInputText(state["WmTrans_" id])
        WindowEnsureResults(data)
        data.CloseProcess := this._FormalReadToggle(state, "WmCloseProcess_" id, data.CloseProcess)
        Loop 7 {
            prop := "ResultVar" A_Index
            key := "WmResult" A_Index "_" id
            if (state.Has(key))
                data.%prop% := GetVarName(state[key])
        }
        WindowRegisterResults(data)
        SaveMacroCMDData(data)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalWmWinEdit(id, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        adapter := { Value: data.SearchValue }
        MyFrontInfoGui.OwnerHwnd := ""
        MyFrontInfoGui.HideAction := ""
        MyFrontInfoGui.SureAction := this._OnFormalWmWinEditSure.Bind(this, id, adapter)
        MyFrontInfoGui.ShowGui(adapter)
    }

    _OnFormalWmWinEditSure(id, adapter, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        data.SearchValue := adapter.Value
        SaveMacroCMDData(data)
        if (this.ui != "")
            this.ui.Update("WmWin_" id, "Text", adapter.Value)
        this._SaveGraphAndNotifyParent()
    }

    _WmReadLiveAction(id) {
        data := this._FormalCommandData(id)
        return IsObject(data) ? data.ActionType : "激活窗口"
    }

    _RefreshWmModes(id, action) {
        this._wmModeUpdating := true
        try {
            modes := WindowGroupModes(WindowActionGroup(action))
            this.ui.Update("WmModeCmb_" id, "ClearItems", "")
            for mode in modes
                this.ui.Update("WmModeCmb_" id, "AddItem", mode)
            this.ui.Update("WmModeCmb_" id, "SelectedIndex", WindowModeIndex(action))
            this._FormalSetVis(id, "WmModeRow_" id, modes.Length > 0)
        } finally {
            this._wmModeUpdating := false
        }
    }

    _OnFormalKeyCheck(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        checkTypes := this._KeyCheckTypeArr(this._FormalDFromId(id))
        stateTypes := GetLangArr(["物理状态", "逻辑状态"])
        this._EnsureComboInState(state, "KcCheckCmb_" id, checkTypes)
        this._EnsureComboInState(state, "KcStateCmb_" id, stateTypes)
        if (state.Has("KcCheckCmb_" id) && state["KcCheckCmb_" id] != "")
            data.CheckType := GetLangKey(state["KcCheckCmb_" id])
        if (state.Has("KcStateCmb_" id) && state["KcStateCmb_" id] != "")
            data.StateType := GetLangKey(state["KcStateCmb_" id])
        if (state.Has("KcVar_" id) && state["KcVar_" id] != "")
            data.VarName := GetVarName(state["KcVar_" id])
        SaveMacroCMDData(data)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalScreenShot(id, state, ctrl, event) {
        if (ctrl == "SsClipTog_" id) {
            data := this._FormalCommandData(id)
            if (data == "")
                return
            data.ToClipboard := this._FormalReadToggle(state, ctrl, data.ToClipboard)
            SaveMacroCMDData(data)
            this._SaveGraphAndNotifyParent()
            return
        }
        typeNames := GetLangArr(CmdEnumShotNames())
        if (!IsObject(state))
            state := Map()
        if (ctrl == "SsTypeCmb_" id) {
            ttTxt := this._ComboText(ctrl, state, typeNames)
            if (ttTxt == "")
                return
            data := this._FormalCommandData(id)
            if (data == "")
                return
            data.ScreenShotType := CmdEnumZh(ttTxt, CmdEnumShotNames())
            SaveMacroCMDData(data)
            this._RefreshFormalScreenShotVisibility(id, data.ScreenShotType)
            this._SaveGraphAndNotifyParent()
            return
        }
        if (ctrl == "SsNameCmb_" id) {
            choice := this._ComboText(ctrl, state, GetLangArr(["固定", "序号自增"]))
            if (choice == "")
                return
            data := this._FormalCommandData(id)
            if (data == "")
                return
            data.NameType := choice == GetLang("固定") ? "固定名称" : "默认"
            SaveMacroCMDData(data)
            this._SaveGraphAndNotifyParent()
            return
        }
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (state.Has("SsWin_" id))
            data.WinInfo := state["SsWin_" id]
        if (state.Has("SsSX_" id) && state["SsSX_" id] != "")
            data.StartPosX := TranslateBuiltinVarReferences(state["SsSX_" id])
        if (state.Has("SsSY_" id) && state["SsSY_" id] != "")
            data.StartPosY := TranslateBuiltinVarReferences(state["SsSY_" id])
        if (state.Has("SsEX_" id) && state["SsEX_" id] != "")
            data.EndPosX := TranslateBuiltinVarReferences(state["SsEX_" id])
        if (state.Has("SsEY_" id) && state["SsEY_" id] != "")
            data.EndPosY := TranslateBuiltinVarReferences(state["SsEY_" id])
        if (state.Has("SsResName_" id))
            data.ResultSaveName := GetVarName(Trim(state["SsResName_" id]))
        SaveMacroCMDData(data)
        this._SaveGraphAndNotifyParent()
    }

    _OnFormalSsWinEdit(id, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        adapter := { Value: data.WinInfo }
        MyFrontInfoGui.OwnerHwnd := ""
        MyFrontInfoGui.HideAction := ""
        MyFrontInfoGui.SureAction := this._OnFormalSsWinEditSure.Bind(this, id, adapter)
        MyFrontInfoGui.ShowGui(adapter)
    }

    _OnFormalSsWinEditSure(id, adapter, *) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        data.WinInfo := adapter.Value
        SaveMacroCMDData(data)
        if (this.ui != "")
            this.ui.Update("SsWin_" id, "Text", adapter.Value)
        this._SaveGraphAndNotifyParent()
    }

    ; ----------------------------------------------------------------- 显隐刷新

    _RefreshFormalSubMacroVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        ct := d.HasOwnProp("callType") ? d.callType : SubMacroData.DefaultCallType
        mt := SubMacroGui.CanonicalMacroType(d.HasOwnProp("macroType") ? d.macroType : "触发宏", ct)
        showTarget := !SubMacroGui.IsJump(ct)
        this._FormalSetVis(id, "SubTypeRow_" id, showTarget)
        for row in ["SubGroupRow_", "SubIdxRow_"] {
            this._FormalSetVis(id, row id, showTarget)
            this.ui.Update(row id, "IsEnabled", mt == "当前宏" ? "False" : "True")
            this.ui.Update(row id, "Opacity", mt == "当前宏" ? "0.5" : "1")
        }
        this._FormalSetVis(id, "SubInsRow_" id, ct == "插入到当前宏")
    }

    _RefreshFormalVariableVisibility(id, state := unset) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        prevOn := true
        loop 4 {
            slot := A_Index
            p := "VarS" slot
            st := IsSet(state) ? this._FormalVarSlotState(id, slot, d, state) : this._FormalVarSlotState(id, slot, d)
            on := st.on
            ot := st.ot
            slotVis := (slot == 1) ? true : prevOn   ; 逐级展开：仅上一个变量勾选后才显示本卡片
            showNum := on && ot == "赋值"
            showSys := on && ot == "系统"
            showMinMax := on && ot == "随机数值"
            fieldW := ot == "随机数值" ? this._FormalCW() : Max(Number(this._FormalCW()), 180)
            for name in ["Name_", "Copy_", "SysCmb_", "TimeCmb_"]
                this.ui.Update(p name id, "Width", fieldW)
            this._FormalSetVis(id, p "Card_" id, slotVis)
            this._FormalSetVis(id, p "TogRow_" id, true)
            this._FormalSetVis(id, p "OpRow_" id, on)
            this._FormalSetVis(id, p "NameRow_" id, on)
            this._FormalSetVis(id, p "CopyRow_" id, showNum)
            this._FormalSetVis(id, p "SysRow_" id, showSys)
            this._FormalSetVis(id, p "TimeRow_" id, on && ot == "时间")
            this._FormalSetVis(id, p "MinRow_" id, showMinMax)
            this._FormalSetVis(id, p "MaxRow_" id, showMinMax)
            prevOn := slotVis && on
        }
    }

    _RefreshFormalExVariableVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        et := CmdEnumZh(d.HasOwnProp("extractType") ? d.extractType : "屏幕", CmdEnumExtractNames())
        isOcr := et == "屏幕" || et == "窗口"
        isWin := et == "窗口"
        this._FormalSetVis(id, "ExStrRow_" id, true)   ; 模板：屏幕/剪切板/窗口 都需要
        this._FormalSetVis(id, "ExWinRow_" id, isWin)
        for nm in ["ExSXRow_", "ExSYRow_", "ExEXRow_", "ExEYRow_", "ExCntRow_", "ExIntRow_"]
            this._FormalSetVis(id, nm id, isOcr)
        loop 6 {
            slot := A_Index
            on := d.HasOwnProp("exToggle" slot) ? d["exToggle" slot] : slot == 1
            this._FormalSetVis(id, "ExV" slot "OutputRow_" id, on)
        }
    }

    _RefreshFormalOperationVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        prevOn := true
        loop 4 {
            slot := A_Index
            p := "OpS" slot
            toggled := d.HasOwnProp("opToggle" slot) ? d["opToggle" slot] : (slot == 1 ? 1 : 0)
            on := toggled == 1 || toggled == "1"
            slotVis := (slot == 1) ? true : prevOn   ; 逐级展开：仅上一个运算勾选后才显示本组
            this._FormalSetVis(id, p "TogRow_" id, slotVis)
            this._FormalSetVis(id, p "TargetRow_" id, slotVis && on)
            this._FormalSetVis(id, p "ExprRow_" id, slotVis && on)
            prevOn := slotVis && on
        }
    }

    _RefreshFormalRunVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        ; 运行节点字段是 runMode；基类 Parse 自带空串 mode，不可拿来做数值比较
        rm := CmdEnumZh(d.HasOwnProp("runMode") ? d.runMode : "不等待", CmdEnumRunModeNames())
        ; 与 RunGui.OnModeChange / _FillRunBody 对齐
        showStdIn := (rm == "不等待+输入" || rm == "等待+输入输出")
        showEncIn := showStdIn
        showEncOut := (rm == "等待+输入输出")
        showSave1 := (rm == "等待+返回值" || rm == "等待+输入输出")
        showSave23 := (rm == "等待+输入输出")
        this._FormalSetVis(id, "RunStdInRow_" id, showStdIn)
        this._FormalSetVis(id, "RunEncInRow_" id, showEncIn)
        this._FormalSetVis(id, "RunEncOutRow_" id, showEncOut)
        this._FormalSetVis(id, "RunEncErrRow_" id, showEncOut)
        this._FormalSetVis(id, "RunSave1Row_" id, showSave1)
        this._FormalSetVis(id, "RunSave2Row_" id, showSave23)
        this._FormalSetVis(id, "RunSave3Row_" id, showSave23)
    }

    ; ot/om 可显式传入（来自权威 data，确定且无需反解）；省略时回退到反解 CurCMD。
    _RefreshFormalFileIOVisibility(id, ot := "", om := "") {
        if (this.ui == "")
            return
        if (ot == "" || om == "") {
            d := this._FormalDFromId(id)
            ot := FileIONormType(d.HasOwnProp("operType") ? d.operType : "读取文件")
            om := this._FIOTarget(d, ot)
        }
        ot := FileIONormType(ot)
        managed := FileManagerCommand.Actions.Has(ot)
        IsRead := FileIOIsReadType(ot) || ot == "文件信息" || FileManagerCommand.IsList(ot, om)
        isMark := ot == "目标标记"
        IsWrite := !managed && !IsRead && !isMark
        IsExcel := FileIOIsExcelType(ot)
        IsText := FileIOIsTextType(ot)
        IsExcelRange := IsExcel && (om == "指定行" || om == "指定列" || om == "指定区域-行" || om == "指定区域-列")
        HasTextRow := IsText && (om == "指定行" || om == "逐行读取" || om == "行号自增")
        HasRegion := IsRead && (om == "指定区域-行" || om == "指定区域-列")
        HasWriteContent := IsWrite && !IsExcelRange
        HasWriteArr := IsWrite && IsExcelRange
        this._FormalSetVis(id, "FIOManageEdit_" id, managed)
        this._FormalSetVis(id, "FIOMarkEdit_" id, isMark)
        this._FormalSetVis(id, "FIOSheetRow_" id, IsExcel)
        this._FormalSetVis(id, "FIOEncRow_" id, IsText)
        this._FormalSetVis(id, "FIORowRow_" id, IsExcel)
        this._FormalSetVis(id, "FIOColRow_" id, IsExcel)
        this._FormalSetVis(id, "FIORowEndRow_" id, isMark ? ExcelMark.HasEndRow(om) : HasRegion)
        this._FormalSetVis(id, "FIOColEndRow_" id, isMark ? ExcelMark.HasEndCol(om) : HasRegion)
        this._FormalSetVis(id, "FIOTxtRowRow_" id, HasTextRow)
        position := FileIOPositionLabels(om)
        if (HasTextRow)
            this.ui.Update("FIOTxtRowLabel_" id, "Text", GetLang(position.row))
        if (IsExcel) {
            this.ui.Update("FIORowLabel_" id, "Text", GetLang(position.row))
            this.ui.Update("FIOColLabel_" id, "Text", GetLang(position.col))
        }
        this._FormalSetVis(id, "FIOContentBlock_" id, HasWriteContent)
        this._FormalSetVis(id, "FIOArrRow_" id, HasWriteArr)
        if (IsRead)
            this.ui.Update("FIOSaveLabel_" id, "Text", GetLang(this._FIOResOnlyVar(ot, om) ? "结果变量" : "结果数组"))
        this._FormalSetVis(id, "FIOSaveRow_" id, IsRead)
    }

    _RefreshFormalTextOpsVisibility(id, tt := "", at := "") {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        if (tt == "")
            tt := d.HasOwnProp("textOpsType") ? d.textOpsType : "文本分割"
        if (at == "")
            at := d.HasOwnProp("argsType") ? d.argsType : ","
        IsReplace := tt == "文本替换"
        IsTimestamp := tt == "时间戳处理"
        this._FormalSetVis(id, "TxtArgsTypeRow_" id, this._FormalTextOpsArgsTypes(tt).Length > 0)
        this._FormalSetVis(id, "TxtArgsNameRow_" id, this._FormalTextOpsShowArgsName(tt, at))
        this._FormalSetVis(id, "TxtTimestampComponentRow_" id, IsTimestamp && at == "提取时间量")
        this._FormalSetVis(id, "TxtTimestampEditRow_" id, IsTimestamp && at == "自定义格式")
        this._FormalSetVis(id, "TxtSearchRow_" id, IsReplace)
        this._FormalSetVis(id, "TxtReplaceRow_" id, IsReplace)
    }

    _FormalTextOpsSourceOptions(type, mode) {
        if (TextOpsUsesArraySource(type, mode))
            return GetArrayVariableNames()
        return type == "时间戳处理" ? GetGuiVarReferences("timeVars", "timestamp") : GetGuiVarReferences("text")
    }

    _FormalTextOpsArgsOptions(type, mode) {
        if (type == "文本拼接" && mode == "数组")
            return TextOpsSeparatorChoices()
        items := GetGuiVarReferences(mode == "定长分割" ? "scalar" : "clipboard")
        if (type == "文本分割" && mode == "内容分割") {
            for i, option in TextOpsSeparatorOptions()
                items.InsertAt(i, GetLang(option[1]))
        }
        return items
    }

    _FormalTextOpsArgsText(type, mode, value, toDisplay := false) {
        if (type == "文本拼接")
            return mode == "数组" ? TextOpsSeparatorText(value, toDisplay) : value
        if (type == "文本分割" && mode == "内容分割")
            value := TextOpsSeparatorText(value, toDisplay)
        return VariableInputText(value, toDisplay)
    }

    _FormalTextOpsArgsLabel(type, mode) {
        if (type == "文本拼接")
            return GetLang(mode == "数组" ? "拼接符号" : "拼接内容")
        return GetLang("参数值")
    }

    _RefreshTextOpsFields(id, type, mode, source, args) {
        isArraySource := TextOpsUsesArraySource(type, mode)
        this.ui.Update("TxtArgsTypeLabel_" id, "Text", GetLang(type == "文本拼接" ? "文本来源" : "处理方式"))
        this.ui.Update("TxtNameLabel_" id, "Text", GetLang(isArraySource ? "数组名" : (type == "JSON" ? "文本来源" : "文本变量")))
        this.ui.Update("TxtArgsNameLabel_" id, "Text", this._FormalTextOpsArgsLabel(type, mode))
        nameControl := "TxtName_" id
        argsControl := "TxtArgsName_" id
        this.ui.Update(nameControl, "ClearItems", "")
        sourceItems := this._FormalTextOpsSourceOptions(type, mode)
        for option in sourceItems
            this.ui.Update(nameControl, "AddItem", option)
        this.ui.Update(nameControl, "Text", isArraySource ? source : GetVariableComboText(sourceItems, source))
        this.ui.Update(argsControl, "ClearItems", "")
        argsItems := this._FormalTextOpsArgsOptions(type, mode)
        for option in argsItems
            this.ui.Update(argsControl, "AddItem", option)
        this.ui.Update(argsControl, "Text", GetVariableComboText(argsItems, this._FormalTextOpsArgsText(type, mode, args, true)))
    }

    ; 文本处理节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshTextOpsInline(id, d) {
        typeNames := this._FormalTextOpsTypeNames()
        tt := d.HasOwnProp("textOpsType") ? d.textOpsType : "文本分割"
        tn := d.HasOwnProp("textName") ? d.textName : "TextVar"
        at := d.HasOwnProp("argsType") ? d.argsType : ","
        an := d.HasOwnProp("argsName") ? d.argsName : ","
        sr := d.HasOwnProp("search") ? d.search : ""
        rp := d.HasOwnProp("replace") ? d.replace : ""
        sn := d.HasOwnProp("saveName") ? d.saveName : "Data"
        this.ui.Update("TxtTypeCmb_" id, "SelectedIndex", this._IndexInLangArr(typeNames, tt))
        this._RefreshTextOpsFields(id, tt, at, tn, an)
        this.ui.Update("TxtSearch_" id, "Text", sr)
        this.ui.Update("TxtReplace_" id, "Text", rp)
        this.ui.Update("TxtTimestampComponent_" id, "SelectedIndex", TextOpsTimestampComponentIndex(an))

        this._RefreshTextOpsOptions(id, tt, at, sn)
    }

    _RefreshFormalArrayVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        at := d.HasOwnProp("arrayType") ? d.arrayType : "创建"
        agt := d.HasOwnProp("argsType") ? d.argsType : "变量或值"
        st := d.HasOwnProp("saveType") ? d.saveType : "变量"
        agn := d.HasOwnProp("argsName") ? d.argsName : ""
        sn := d.HasOwnProp("saveName") ? d.saveName : ""
        this._RefreshArrayOptions(id, at, agt, st, agn, sn)
    }

    ; 如果Pro：各情况条件/逻辑关系 内联变更
    _OnFormalIfPro(id, state, ctrl, event) {
        data := this._IfProData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        logicTypes := this._IfProLogicTypes()
        cmpTypes := this._IfProCmpTypes()
        cc := this._IfProCaseCountFromData(data)
        loop cc {
            ci := A_Index
            p := "IfProC" ci
            this._EnsureComboInState(state, p "LogicCmb_" id, logicTypes)
            if (state.Has(p "LogicCmb_" id) && state[p "LogicCmb_" id] != "")
                data.LogicTypeArr[ci] := GetLangKey(state[p "LogicCmb_" id])
            names := []
            cmps := []
            vals := []
            loop 4 {
                slot := A_Index
                ps := p "S" slot
                this._EnsureComboInState(state, ps "Cmp_" id, cmpTypes)
                ; IfPro 以数组长度表达启用数：未勾选则跳过；读不到时按原条件数保留
                on := this._FormalReadToggle(state, ps "Tog_" id, slot <= data.VariNameArr[ci].Length ? 1 : 0)
                if (!on)
                    continue
                nm := state.Has(ps "Name_" id) ? TranslateBuiltinVarReferences(state[ps "Name_" id]) : ("{Value" slot "}")
                cmp := 3
                if (state.Has(ps "Cmp_" id) && state[ps "Cmp_" id] != "")
                    cmp := ComboIndexToCompareType(this._IndexInLangArr(cmpTypes, state[ps "Cmp_" id]))
                vr := state.Has(ps "Var_" id) ? TranslateBuiltinVarReferences(state[ps "Var_" id]) : ("{Target" slot "}")
                names.Push(nm)
                cmps.Push(cmp)
                vals.Push(vr)
                if (ctrl == ps "Cmp_" id) {
                    items := GetCompareGuiVarArr(cmp)
                    this._SetVariableComboItems(ps "Name_" id, items, GetLang(nm))
                    this._SetVariableComboItems(ps "Var_" id, items, GetLang(vr))
                }
            }
            if (names.Length == 0) {
                names.Push("{Value1}")
                cmps.Push(3)
                vals.Push("{Target1}")
            }
            data.VariNameArr[ci] := names
            data.CompareTypeArr[ci] := cmps
            data.VariableArr[ci] := vals
        }
        SaveMacroCMDData(data)
        this._RefreshFormalIfProVisibility(id)
        this._RefreshIfProSummary(id)
        this._RefreshIfProPortPositions(id)
        this._SaveGraphAndNotifyParent()
    }

    _RefreshFormalIfProVisibility(id) {
        if (this.ui == "")
            return
        data := this._IfProData(id)
        if (data == "")
            return
        cc := this._IfProCaseCountFromData(data)
        loop cc {
            ci := A_Index
            p := "IfProC" ci
            condiN := data.VariNameArr[ci].Length
            this._FormalSetVis(id, p "LogicRow_" id, condiN > 1)
            prevOn := true
            loop 4 {
                slot := A_Index
                ps := p "S" slot
                on := slot <= condiN
                chainVis := (slot == 1) ? true : prevOn
                cmp := (slot <= data.CompareTypeArr[ci].Length) ? data.CompareTypeArr[ci][slot] : 3
                this._FormalSetVis(id, ps "Row_" id, chainVis)
                this._FormalSetVis(id, ps "NameRow_" id, chainVis && on)
                this._FormalSetVis(id, ps "CmpRow_" id, chainVis && on)
                this._FormalSetVis(id, ps "VarRow_" id, chainVis && on && !IsCompareExistVar(cmp))
                prevOn := chainVis && on
            }
        }
    }

    _RefreshIfProInline(id, d) {
        data := this._IfProData(id)
        if (data == "" || this.ui == "")
            return false
        cc := this._IfProCaseCountFromData(data)
        oldCc := this._ifProUiCaseCount.Has(id) ? this._ifProUiCaseCount[id] : cc
        if (cc != oldCc)
            return false
        logicTypes := this._IfProLogicTypes()
        cmpTypes := this._IfProCmpTypes()
        loop cc {
            ci := A_Index
            p := "IfProC" ci
            lt := data.LogicTypeArr[ci]
            this.ui.Update(p "LogicCmb_" id, "SelectedIndex", CmdEnumIndex(lt, CmdEnumLogicNames()))
            condiN := data.VariNameArr[ci].Length
            loop 4 {
                slot := A_Index
                ps := p "S" slot
                on := slot <= condiN
                nm := on ? data.VariNameArr[ci][slot] : ("{Value" slot "}")
                cmp := on ? data.CompareTypeArr[ci][slot] : 3
                vr := on ? data.VariableArr[ci][slot] : ("{Target" slot "}")
                this.ui.Update(ps "Tog_" id, "IsChecked", on ? "True" : "False")
                items := GetCompareGuiVarArr(cmp)
                this._SetVariableComboItems(ps "Name_" id, items, GetLang(nm))
                this.ui.Update(ps "Cmp_" id, "SelectedIndex", CompareTypeToComboIndex(cmp))
                this._SetVariableComboItems(ps "Var_" id, items, GetLang(vr))
            }
        }
        this._RefreshIfProSummary(id)
        this._RefreshFormalIfProVisibility(id)
        this._RefreshIfProPortPositions(id)
        this._RebuildIfProBranches(id)
        return true
    }

    ; 如果节点：逻辑关系/条件行/结果保存 变更
    _OnFormalIf(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        logicTypes := this._IfLogicTypes()
        cmpTypes := this._IfCmpTypes()
        this._EnsureComboInState(state, "IfLogicCmb_" id, logicTypes)
        if (state.Has("IfLogicCmb_" id) && state["IfLogicCmb_" id] != "")
            data.LogicalType := GetLangKey(state["IfLogicCmb_" id])
        data.SaveToggle := this._FormalReadToggle(state, "IfSaveTog_" id, data.SaveToggle)
        if (state.Has("IfSaveName_" id) && state["IfSaveName_" id] != "")
            data.SaveName := GetVarName(state["IfSaveName_" id])
        if (state.Has("IfTrueVal_" id))
            data.TrueValue := state["IfTrueVal_" id]
        if (state.Has("IfFalseVal_" id))
            data.FalseValue := state["IfFalseVal_" id]
        while (data.ToggleArr.Length < 4) {
            n := data.ToggleArr.Length + 1
            data.ToggleArr.Push(0)
            data.NameArr.Push("{Value" n "}")
            data.CompareTypeArr.Push(1)
            data.VariableArr.Push("{Target" n "}")
        }
        loop 4 {
            slot := A_Index
            p := "IfC" slot
            this._EnsureComboInState(state, p "Cmp_" id, cmpTypes)
            data.ToggleArr[slot] := this._FormalReadToggle(state, p "Tog_" id, data.ToggleArr[slot])
            if (state.Has(p "Name_" id) && state[p "Name_" id] != "")
                data.NameArr[slot] := TranslateBuiltinVarReferences(state[p "Name_" id])
            if (state.Has(p "Cmp_" id) && state[p "Cmp_" id] != "")
                data.CompareTypeArr[slot] := ComboIndexToCompareType(this._IndexInLangArr(cmpTypes, state[p "Cmp_" id]))
            if (state.Has(p "Var_" id) && state[p "Var_" id] != "")
                data.VariableArr[slot] := TranslateBuiltinVarReferences(state[p "Var_" id])
            if (ctrl == p "Cmp_" id) {
                items := GetCompareGuiVarArr(data.CompareTypeArr[slot])
                this._SetVariableComboItems(p "Name_" id, items, GetLang(data.NameArr[slot]))
                this._SetVariableComboItems(p "Var_" id, items, GetLang(data.VariableArr[slot]))
            }
        }
        SaveMacroCMDData(data)
        this._RefreshFormalIfVisibility(id)
        if (this._NodeFolded(id))
            this._RefreshIfSummary(id)
        this._SaveGraphAndNotifyParent()
    }

    _RefreshFormalIfVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        folded := this._NodeFolded(id)
        saveOn := d.HasOwnProp("saveToggle") && (d.saveToggle == 1 || d.saveToggle == "1")
        this._FormalSetVis(id, "IfSaveNameRow_" id, !folded && saveOn)
        this._FormalSetVis(id, "IfTrueValRow_" id, !folded && saveOn)
        this._FormalSetVis(id, "IfFalseValRow_" id, !folded && saveOn)
        prevOn := true
        loop 4 {
            slot := A_Index
            p := "IfC" slot
            tog := (slot == 1) ? true : (d.HasOwnProp("ifTog" slot) && (d["ifTog" slot] == 1 || d["ifTog" slot] == "1"))
            if (slot == 1 && d.HasOwnProp("ifTog1"))
                tog := d["ifTog1"] == 1 || d["ifTog1"] == "1"
            chainVis := (slot == 1) ? true : prevOn
            cmp := d.HasOwnProp("ifCmp" slot) ? d["ifCmp" slot] : 1
            cardVis := !folded && chainVis
            this._FormalSetVis(id, p "TogRow_" id, cardVis)
            this._FormalSetVis(id, p "NameRow_" id, cardVis && tog)
            this._FormalSetVis(id, p "CmpRow_" id, cardVis && tog)
            this._FormalSetVis(id, p "VarRow_" id, cardVis && tog && !IsCompareExistVar(cmp))
            prevOn := chainVis && tog
        }
    }


    ; 循环节点：循环次数/条件类型/逻辑关系/条件行 变更。条件行不重建下拉，标准 mega-handler + reparse 显隐即可。
    _OnFormalLoop(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        condiTypes := this._LoopCondiTypes()
        logicTypes := this._LoopLogicTypes()
        cmpTypes := this._LoopCmpTypes()
        this._EnsureComboInState(state, "LoopCondiCmb_" id, condiTypes)
        this._EnsureComboInState(state, "LoopLogicCmb_" id, logicTypes)
        ; 循环次数：可编辑下拉，优先 Text
        if (this.ui != "") {
            cntTxt := this.ui.Query("LoopCount_" id ">Text")
            if (cntTxt == "")
                cntTxt := this.ui.Query("LoopCount_" id)
            if (cntTxt != "")
                state["LoopCount_" id] := cntTxt
        }
        if (state.Has("LoopCount_" id) && state["LoopCount_" id] != "")
            data.LoopCount := (state["LoopCount_" id] == GetLang("无限")) ? -1 : VariableInputText(state["LoopCount_" id])
        if (state.Has("LoopCondiCmb_" id) && state["LoopCondiCmb_" id] != "")
            data.CondiType := GetLangKey(state["LoopCondiCmb_" id])
        if (state.Has("LoopLogicCmb_" id) && state["LoopLogicCmb_" id] != "")
            data.LogicType := GetLangKey(state["LoopLogicCmb_" id])
        while (data.ToggleArr.Length < 4) {
            n := data.ToggleArr.Length + 1
            data.ToggleArr.Push(0)
            data.NameArr.Push("{Value" n "}")
            data.CompareTypeArr.Push(1)
            data.VariableArr.Push("{Target" n "}")
        }
        loop 4 {
            slot := A_Index
            p := "LoopC" slot
            this._EnsureComboInState(state, p "Cmp_" id, cmpTypes)
            data.ToggleArr[slot] := this._FormalReadToggle(state, p "Tog_" id, data.ToggleArr[slot])
            if (state.Has(p "Name_" id) && state[p "Name_" id] != "")
                data.NameArr[slot] := TranslateBuiltinVarReferences(state[p "Name_" id])
            if (state.Has(p "Cmp_" id) && state[p "Cmp_" id] != "")
                data.CompareTypeArr[slot] := ComboIndexToCompareType(this._IndexInLangArr(cmpTypes, state[p "Cmp_" id]))
            if (state.Has(p "Var_" id) && state[p "Var_" id] != "")
                data.VariableArr[slot] := TranslateBuiltinVarReferences(state[p "Var_" id])
            if (ctrl == p "Cmp_" id) {
                items := GetCompareGuiVarArr(data.CompareTypeArr[slot])
                this._SetVariableComboItems(p "Name_" id, items, GetLang(data.NameArr[slot]))
                this._SetVariableComboItems(p "Var_" id, items, GetLang(data.VariableArr[slot]))
            }
        }
        SaveMacroCMDData(data)
        this._RefreshFormalLoopVisibility(id)
        this._RefreshLoopSummary(id)
        this._SaveGraphAndNotifyParent()
    }

    _RefreshFormalLoopVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        condiType := d.HasOwnProp("condiType") ? d.condiType : 1
        showCondi := CmdEnumZh(condiType, CmdEnumCondiNames()) != "无"
        folded := this._NodeFolded(id)
        this._FormalSetVis(id, "LoopLogicRow_" id, showCondi && !folded)
        this._FormalSetVis(id, "LoopCondiSumBox_" id, showCondi && folded)
        ; 展开且无条件时垫高以容纳回环下端口；有条件/收起态不垫
        this._FormalSetVis(id, "LoopPortPad_" id, !showCondi && !folded)
        prevOn := true
        loop 4 {
            slot := A_Index
            p := "LoopC" slot
            tog := d.HasOwnProp("loopTog" slot) && (d["loopTog" slot] == 1 || d["loopTog" slot] == "1")
            chainVis := (slot == 1) ? true : prevOn   ; 逐级展开：仅勾选上一条件后才显示本条件块
            cardVis := showCondi && !folded && chainVis
            cmp := d.HasOwnProp("loopCmp" slot) ? d["loopCmp" slot] : 1
            this._FormalSetVis(id, p "TogRow_" id, cardVis)   ; 整块条件（含分隔线）随条件类型 + 逐级展开显隐
            this._FormalSetVis(id, p "NameRow_" id, cardVis && tog)
            this._FormalSetVis(id, p "CmpRow_" id, cardVis && tog)
            this._FormalSetVis(id, p "VarRow_" id, cardVis && tog && !IsCompareExistVar(cmp))
            prevOn := chainVis && tog
        }
    }

    ; 循环体「编辑」按钮：打开嵌套图形编辑器编辑循环体子图（与外置循环体节点双击一致），
    ; 确定后就地刷新内置/外置循环体卡片，不整窗重建。
    _OnFormalLoopBodyEdit(id, *) {
        this._OpenLoopBodyEditor(id)
    }

    _RefreshFormalRmtVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        op := d.HasOwnProp("rmtOp") ? d.rmtOp : GetLang("截图")
        menuItems := this._FormalMenuIndexItems()
        showMenu := RmtCommandActionKey(op) == "显示轮盘" && menuItems.Length > 0
        this._FormalSetVis(id, "RmtMenuRow_" id, showMenu)
    }

    _RefreshFormalBGMouseVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        if (d.HasOwnProp("unifiedMouse") && d.unifiedMouse)
            return
        mt := CmdEnumZh(d.HasOwnProp("bgMouseType") ? d.bgMouseType : "左键", CmdEnumBGMouseNames())
        ot := CmdEnumZh(d.HasOwnProp("bgOperateType") ? d.bgOperateType : "点击", CmdEnumBgOperNames())
        this.ui.Update("BgmOpCmb_" id, "IsEnabled", mt == "光标" ? "False" : "True")
        if (mt == "光标" && this.ui.Query("BgmOpCmb_" id ">SelectedIndex") != CmdEnumIndex("移动", CmdEnumBgOperNames()))
            this.ui.Update("BgmOpCmb_" id, "SelectedIndex", CmdEnumIndex("移动", CmdEnumBgOperNames()))
        isScroll := mt == "滚轮"
        isDrag := !isScroll && mt != "光标" && ot == "A到B拖拽"
        showSpeed := !isScroll && (mt == "光标" || ot == "移动" || ot == "拖拽" || isDrag)
        showClickTime := !isScroll && mt != "光标" && (ot == "点击" || ot == "双击")
        this._FormalSetVis(id, "BgmOpRow_" id, !isScroll)
        this._FormalSetVis(id, "BgmTimeRow_" id, showClickTime)
        this._FormalSetVis(id, "BgmSVRow_" id, isScroll)
        this._FormalSetVis(id, "BgmSHRow_" id, isScroll)
        this._FormalSetVis(id, "BgmModeRow_" id, !isDrag)
        this._FormalSetVis(id, "BgmSpeedRow_" id, showSpeed)
        this._FormalSetVis(id, "BgmEndXRow_" id, isDrag)
        this._FormalSetVis(id, "BgmEndYRow_" id, isDrag)
    }

    ; 后台鼠标节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshBGMouseInline(id, d) {
        if (d.HasOwnProp("unifiedMouse") && d.unifiedMouse) {
            this._Render()
            return
        }
        opTypes := GetLangArr(CmdEnumBgOperNames())
        mouseTypes := GetLangArr(CmdEnumBGMouseNames())
        tt := d.HasOwnProp("targetTitle") ? d.targetTitle : ""
        ot := CmdEnumZh(d.HasOwnProp("bgOperateType") ? d.bgOperateType : "点击", CmdEnumBgOperNames())
        mt := CmdEnumZh(d.HasOwnProp("bgMouseType") ? d.bgMouseType : "左键", CmdEnumBGMouseNames())
        px := d.HasOwnProp("bgPosVarX") ? d.bgPosVarX : 100
        py := d.HasOwnProp("bgPosVarY") ? d.bgPosVarY : 100
        ctm := d.HasOwnProp("clickTime") ? d.clickTime : 50
        sv := d.HasOwnProp("scrollV") ? d.scrollV : 1
        sh := d.HasOwnProp("scrollH") ? d.scrollH : 0

        this.ui.Update("BgmTitle_" id, "Text", tt)
        this.ui.Update("BgmMouseCmb_" id, "SelectedIndex", CmdEnumIndex(mt, CmdEnumBGMouseNames()))
        this.ui.Update("BgmOpCmb_" id, "SelectedIndex", CmdEnumIndex(ot, CmdEnumBgOperNames()))
        this.ui.Update("BgmTime_" id, "Text", ctm)
        this._SetVariableComboItems("BgmX_" id, VariableInputItems("customX"), VariableNumberText(px))
        this._SetVariableComboItems("BgmY_" id, VariableInputItems("customY"), VariableNumberText(py))
        this.ui.Update("BgmSV_" id, "Text", sv)
        this.ui.Update("BgmSH_" id, "Text", sh)
        this.ui.Update("BgmMode_" id, "SelectedIndex", CmdEnumIndex(d.bgMoveMode, ["绝对移动", "相对移动"]))
        for prefix, field in Map("BgmSpeed_", "bgSpeed", "BgmEndX_", "bgEndPosVarX", "BgmEndY_", "bgEndPosVarY")
            this.ui.Update(prefix id, "Text", VariableNumberText(d.%field%))
        this._RefreshFormalBGMouseVisibility(id)
    }

    _RefreshFormalBGKeyVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        tt := CmdEnumKeyAct(d.HasOwnProp("bgKeyType") ? d.bgKeyType : "按下")
        isClick := tt == "点击"
        this._FormalSetVis(id, "BgkTimeRow_" id, isClick)
        this._FormalSetVis(id, "BgkCountRow_" id, isClick)
        this._FormalSetVis(id, "BgkInterRow_" id, isClick)
    }

    ; 后台按键节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshBGKeyInline(id, d) {
        typeNames := GetLangArr(this._KeyActionNames())
        tt := CmdEnumKeyAct(d.HasOwnProp("bgKeyType") ? d.bgKeyType : "按下")
        fs := d.HasOwnProp("frontStr") ? d.frontStr : ""
        keyStr := d.HasOwnProp("bgKeyStr") ? d.bgKeyStr : ""
        ctm := d.HasOwnProp("clickTime") ? d.clickTime : 100
        cc := d.HasOwnProp("clickCount") ? d.clickCount : 1
        ci := d.HasOwnProp("clickInterval") ? d.clickInterval : 100
        this.ui.Update("BgkKeys_" id, "Text", keyStr)
        this.ui.Update("BgkFront_" id, "Text", fs)
        this.ui.Update("BgkTypeCmb_" id, "SelectedIndex", this._KeyActionIndex(tt))
        this.ui.Update("BgkTime_" id, "Text", ctm)
        this.ui.Update("BgkCount_" id, "Text", cc)
        this.ui.Update("BgkInter_" id, "Text", ci)
        this._RefreshFormalBGKeyVisibility(id)
    }

    _RefreshFormalWindowManageVisibility(id, at := "") {
        if (this.ui == "")
            return
        if (at == "")
            at := this._WmReadLiveAction(id)
        at := GetLangKey(at)
        this._FormalSetVis(id, "WmCloseProcessRow_" id, at == "关闭窗口")
        this.ui.Update("WmXLabel_" id, "Text", GetLang(at == "相对移动" ? "偏移X" : "坐标X"))
        this.ui.Update("WmYLabel_" id, "Text", GetLang(at == "相对移动" ? "偏移Y" : "坐标Y"))
        if (at == "移动窗口" || at == "相对移动" || at == "位置和宽高") {
            for axis in ["X", "Y"]
                this._SetVariableComboItems("Wm" axis "_" id, at == "相对移动" ? VariableInputItems("scalar") : VariableInputItems(StrLower(axis)))
        }
        this.ui.Update("WmHint_" id, "Text", GetLang(WindowEditorHint(at)))
        if (!this.HasOwnProp("_wmResultArrayMode"))
            this._wmResultArrayMode := Map()
        isArray := at == "匹配窗口列表"
        if (!this._wmResultArrayMode.Has(id) || this._wmResultArrayMode[id] != isArray) {
            this._wmResultArrayMode[id] := isArray
            name := "WmResult1_" id
            data := this._FormalCommandData(id)
            value := IsObject(data) ? data.ResultVar1 : ""
            this.ui.Update(name, "ClearItems", "")
            for item in (isArray ? GetArrayVariableNames() : GetGuiVarArr())
                this.ui.Update(name, "AddItem", item)
            this.ui.Update(name, "Text", value)
        }
        fields := WindowInfoFields(at)
        Loop 7 {
            this._FormalSetVis(id, "WmResultRow" A_Index "_" id, A_Index <= fields.Length)
            if (A_Index <= fields.Length) {
                this.ui.Update("WmResultLabel" A_Index "_" id, "Text", GetLang(fields[A_Index]))
                this.ui.Update("WmResultLabel" A_Index "_" id, "ToolTip", GetLang(WindowInfoFieldTip(at, A_Index)))
            }
        }
        this._FormalSetVis(id, "WmXRow_" id, (at == "移动窗口" || at == "相对移动" || at == "位置和宽高"))
        this._FormalSetVis(id, "WmYRow_" id, (at == "移动窗口" || at == "相对移动" || at == "位置和宽高"))
        this._FormalSetVis(id, "WmWRow_" id, (at == "调整宽高" || at == "位置和宽高"))
        this._FormalSetVis(id, "WmHRow_" id, (at == "调整宽高" || at == "位置和宽高"))
        this._FormalSetVis(id, "WmTitleRow_" id, at == "修改标题")
        this._FormalSetVis(id, "WmTransRow_" id, at == "修改透明度")
    }

    ; 窗口管理节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshWindowManageInline(id, d) {
        actions := this._FormalWindowManageActions(id)
        at := d.HasOwnProp("wmActionType") ? d.wmActionType : "激活窗口"
        sv := d.HasOwnProp("wmSearchValue") ? d.wmSearchValue : ""
        varList := VariableInputItems("scalar")
        actIdx := this._IndexInLangArr(actions, GetLang(WindowActionGroup(GetLangKey(at))))
        if (actIdx < 0)
            actIdx := this._IndexInLangArr(actions, WindowActionGroup(GetLangKey(at)))
        this.ui.Update("WmActCmb_" id, "SelectedIndex", Max(0, actIdx))
        this.ui.Update("WmWin_" id, "Text", sv)
        this.ui.Update("WmCloseProcess_" id, "IsChecked", d.HasOwnProp("wmCloseProcess") && d.wmCloseProcess ? "True" : "False")
        for nm, val in Map("WmX", d.HasOwnProp("wmPosX") ? d.wmPosX : 0, "WmY", d.HasOwnProp("wmPosY") ? d.wmPosY : 0,
            "WmW", d.HasOwnProp("wmWidth") ? d.wmWidth : 0, "WmH", d.HasOwnProp("wmHeight") ? d.wmHeight : 0,
            "WmTitle", d.HasOwnProp("wmNewTitle") ? d.wmNewTitle : "", "WmTrans", d.HasOwnProp("wmTransparency") ? d.wmTransparency : "80") {
            this._SetVariableComboItems(nm "_" id, nm == "WmTitle" ? GetGuiVarReferences("text") : varList,
                nm == "WmTitle" ? TranslateBuiltinVarReferences(val, true) : GetLang(val))
        }
        Loop 7 {
            prop := "wmResultVar" A_Index
            this.ui.Update("WmResult" A_Index "_" id, "Text", d.HasOwnProp(prop) ? d.%prop% : WindowResultDefaultName(d.HasOwnProp("wmActionType") ? d.wmActionType : "激活窗口", A_Index))
        }
        this._RefreshWmModes(id, GetLangKey(at))
        this._RefreshFormalWindowManageVisibility(id, at)
    }

    ; 按键检测节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshKeyCheckInline(id, d) {
        ct := d.HasOwnProp("kcCheckType") ? d.kcCheckType : "同时按下"
        st := d.HasOwnProp("kcStateType") ? d.kcStateType : "物理状态"
        vn := d.HasOwnProp("kcVarName") ? d.kcVarName : ""
        keyStr := d.HasOwnProp("kcKeyStr") ? d.kcKeyStr : ""
        varList := GetGuiVarArr()
        this.ui.Update("KcKeys_" id, "Text", keyStr)
        checkTypes := this._KeyCheckTypeArr(d)
        this.ui.Update("KcCheckCmb_" id, "ClearItems", "")
        for it in checkTypes
            this.ui.Update("KcCheckCmb_" id, "AddItem", it)
        this.ui.Update("KcCheckCmb_" id, "SelectedIndex", CmdEnumIndex(ct, this._KeyCheckIsAnalog(d) ? CmdEnumJoyAnalogNames() : CmdEnumKeyCheckNames()))
        this.ui.Update("KcStateCmb_" id, "SelectedIndex", CmdEnumIndex(st, CmdEnumStateNames()))
        this.ui.Update("KcVar_" id, "ClearItems", "")
        for item in varList
            this.ui.Update("KcVar_" id, "AddItem", item)
        this.ui.Update("KcVar_" id, "Text", GetLang(vn))
    }

    _RefreshFormalScreenShotVisibility(id, st := unset) {
        if (this.ui == "" || !this.cmdNodes.Has(id))
            return
        d := this._FormalDFromId(id)
        if (!IsSet(st))
            st := CmdEnumZh(d.HasOwnProp("ssType") ? d.ssType : "屏幕抓图", CmdEnumShotNames())
        else
            st := CmdEnumZh(st, CmdEnumShotNames())
        isWin := st == "窗口抓图"
        this.ui.Update("SsTypeLabel_" id, "ToolTip", st == "自定义截图" ? GetLang("该类型只进入截图状态，需要运行时手动框选范围。") : "")
        for name in ["SsSXRow", "SsSYRow", "SsEXRow", "SsEYRow"]
            this._FormalSetVis(id, name "_" id, st != "自定义截图")
        for name in ["SsSX", "SsSY", "SsEX", "SsEY"]
            this._SetVariableComboItems(name "_" id, GetGuiVarReferences(GuiCoordinateCategory(name, !isWin)))
        this._FormalSetVis(id, "SsWinRow_" id, isWin)
    }

    ; 抓图节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshScreenShotInline(id, d) {
        varList := GetGuiVarArr()
        st := CmdEnumZh(d.HasOwnProp("ssType") ? d.ssType : "屏幕抓图", CmdEnumShotNames())
        nt := CmdEnumNameType(d.HasOwnProp("ssNameType") ? d.ssNameType : "固定名称")
        wi := d.HasOwnProp("ssWinInfo") ? d.ssWinInfo : ""
        rn := d.HasOwnProp("ssResultSaveName") ? d.ssResultSaveName : "ImgPath"
        this.ui.Update("SsTypeCmb_" id, "SelectedIndex", CmdEnumIndex(st, CmdEnumShotNames()))
        this.ui.Update("SsWin_" id, "Text", wi)
        this.ui.Update("SsNameCmb_" id, "SelectedIndex", nt == "固定名称" ? 0 : 1)
        this.ui.Update("SsClipTog_" id, "IsChecked", d.HasOwnProp("ssToClipboard") && d.ssToClipboard ? "True" : "False")
        for nm, val in Map("SsSX", d.HasOwnProp("ssStartX") ? d.ssStartX : 0, "SsSY", d.HasOwnProp("ssStartY") ? d.ssStartY : 0,
            "SsEX", d.HasOwnProp("ssEndX") ? d.ssEndX : A_ScreenWidth, "SsEY", d.HasOwnProp("ssEndY") ? d.ssEndY : A_ScreenHeight) {
            this.ui.Update(nm "_" id, "Text", TranslateBuiltinVarReferences(val, true))
        }
        this.ui.Update("SsResName_" id, "ClearItems", "")
        for item in varList
            this.ui.Update("SsResName_" id, "AddItem", item)
        this.ui.Update("SsResName_" id, "Text", GetLang(rn))
        this._RefreshFormalScreenShotVisibility(id, st)
    }

    ; 仅用于初始注册/显隐刷新：更新标题与各类型显隐。
    ; 内联控件取值同步统一走整体重建（_Render，见 OnEditorSure），不在此逐控件打补丁。
    _RefreshFormalNode(id, d) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        this.ui.Update("Title_" id, "Text", this._NodeTitleText(d))
        if (d.type == GetLang("宏操作"))
            this._RefreshFormalSubMacroVisibility(id)
        else if (d.type == GetLang("变量"))
            this._RefreshFormalVariableVisibility(id)
        else if (d.type == GetLang("变量提取"))
            this._RefreshFormalExVariableVisibility(id)
        else if (d.type == GetLang("运算"))
            this._RefreshFormalOperationVisibility(id)
        else if (d.type == GetLang("运行"))
            this._RefreshFormalRunVisibility(id)
        else if (this._IsFileIOType(d.type))
            this._RefreshFormalFileIOVisibility(id)
        else if (d.type == GetLang("文本处理"))
            this._RefreshFormalTextOpsVisibility(id)
        else if (d.type == GetLang("数组"))
            this._RefreshFormalArrayVisibility(id)
        else if (d.type == GetLang("循环"))
            this._RefreshFormalLoopVisibility(id)
        else if (d.type == GetLang("如果"))
            this._RefreshFormalIfVisibility(id)
        else if (d.type == GetLang("如果Pro"))
            this._RefreshFormalIfProVisibility(id)
        else if (d.type == GetLang("RMT指令"))
            this._RefreshFormalRmtVisibility(id)
        else if (d.type == GetLang("后台鼠标"))
            this._RefreshFormalBGMouseVisibility(id)
        else if (d.type == GetLang("后台按键"))
            this._RefreshFormalBGKeyVisibility(id)
        else if ((d.type == GetLang("窗口管理") || d.type == GetLang("窗口信息") || d.type == GetLang("窗口操作")))
            this._RefreshFormalWindowManageVisibility(id)
        else if (d.type == GetLang("抓图"))
            this._RefreshFormalScreenShotVisibility(id)
        else if (d.type == GetLang("注释"))
            this._RefreshCommentInline(id, d)
        else if (d.type == GetLang("等待"))
            this._RefreshWaitSummary(id)
        else if (d.type == GetLang("等待确定"))
            this._RefreshWaitConfirmVisibility(id)
        else if (d.type == GetLang("时间") || d.type == GetLang("倒计时"))
            this._RefreshTimeVisibility(id)
    }

    ; 编辑器确定后：就地把数据写回内联控件值（不整窗 _Render，避免闪烁）。
    ; 已支持的类型返回 true；未覆盖的类型返回 false，由调用方回退到 _Render。
    ; 只设置已有控件的值（SelectedIndex/Text/IsChecked）+ 显隐刷新，不重建命名元素，
    ; 因此不会触发 NameScope 名称冲突或选中漂移。
    _RefreshFormalInline(id, d) {
        static m := Map(
            "等待", "_RefreshWaitSummary", "宏操作", "_RefreshSubMacroInline", "变量", "_RefreshVariableInline",
            "数组", "_RefreshArrayInline", "文本处理", "_RefreshTextOpsInline", "循环", "_RefreshLoopInline",
            "如果", "_RefreshIfInline", "如果Pro", "_RefreshIfProInline", "RMT指令", "_RefreshRmtInline",
            "后台鼠标", "_RefreshBGMouseInline", "后台按键", "_RefreshBGKeyInline",
            "窗口管理", "_RefreshWindowManageInline", "窗口信息", "_RefreshWindowManageInline", "窗口操作", "_RefreshWindowManageInline",
            "按键检测", "_RefreshKeyCheckInline", "手柄检测", "_RefreshKeyCheckInline",
            "抓图", "_RefreshScreenShotInline", "注释", "_RefreshCommentInline"
        )
        if (this.ui == "")
            return false
        if (this._IsFileIOType(d.type)) {
            this._RefreshFileIOInline(id, d)
            return true
        }
        k := GetLangKey(d.type)
        if (!m.Has(k))
            return false
        fn := m[k]
        (k == "等待") ? this.%fn%(id) : this.%fn%(id, d)
        return true
    }

    ; 等待节点只显示摘要，条件统一在等待编辑器中保存。
    _RefreshWaitSummary(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        type := CmdEnumWait(InputField(d, "waitType", "等待时间"))
        this.ui.Update("WaitTypeSummary_" id, "Text", GetLang(type))
        this.ui.Update("WaitTimeoutSummary_" id, "Text", this._WaitTimeoutSummary(d))
        this._FormalSetVis(id, "WaitTimeoutSummary_" id, type != "等待时间")
    }

    _OnFormalWaitConfirm(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        typeItems := GetLangArr(["继续", "继续&终止&暂停"])
        pauseItems := GetLangArr(["暂停当前宏", "暂停所有宏"])
        timeoutItems := GetLangArr(["无", "自动继续", "自动终止", "自动暂停"])
        termItems := GetLangArr(["终止当前宏", "终止所有宏"])
        this._EnsureComboInState(state, "WcTypeCmb_" id, typeItems)
        this._EnsureComboInState(state, "WcPauseCmb_" id, pauseItems)
        this._EnsureComboInState(state, "WcToActCmb_" id, timeoutItems)
        this._EnsureComboInState(state, "WcTermCmb_" id, termItems)
        this._EnsureComboInState(state, "WcPauseBtnCmb_" id, pauseItems)
        if (state.Has("WcTypeCmb_" id) && state["WcTypeCmb_" id] != "")
            data.Type := GetConfigKey(state["WcTypeCmb_" id], WaitGui.ConfirmModes)
        if (state.Has("WcPauseCmb_" id) && state["WcPauseCmb_" id] != "")
            data.PauseType := GetConfigKey(state["WcPauseCmb_" id], ["暂停当前宏", "暂停所有宏"])
        if (state.Has("WcPrompt_" id))
            data.Prompt := state["WcPrompt_" id]
        if (state.Has("WcTimeout_" id))
            data.TimeoutMs := state["WcTimeout_" id]
        if (state.Has("WcToActCmb_" id) && state["WcToActCmb_" id] != "")
            data.TimeoutAction := GetConfigKey(state["WcToActCmb_" id], ["无", "自动继续", "自动终止", "自动暂停"])
        if (state.Has("WcTermCmb_" id) && state["WcTermCmb_" id] != "")
            data.TerminateType := GetConfigKey(state["WcTermCmb_" id], ["终止当前宏", "终止所有宏"])
        if (state.Has("WcPauseBtnCmb_" id) && state["WcPauseBtnCmb_" id] != "")
            data.PauseBtnType := GetConfigKey(state["WcPauseBtnCmb_" id], ["暂停当前宏", "暂停所有宏"])
        SaveMacroCMDData(data)
        this._RefreshWaitConfirmVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    _RefreshWaitConfirmVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        isTriple := GetLangKey(d.HasOwnProp("wcType") ? d.wcType : "继续") == "继续&终止&暂停"
        this._FormalSetVis(id, "WcTermRow_" id, isTriple)
        this._FormalSetVis(id, "WcPauseBtnRow_" id, isTriple)
    }

    _OnFormalTime(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        d := this._FormalDFromId(id)
        isCdCmd := (d.type == GetLang("倒计时"))
        modeItems := GetLangArr(["等待", "区间判断"])
        unitItems := GetLangArr(TimeGui.WaitUnitKeys)
        winKinds := GetLangArr(TimeGui.WindowKindKeys)
        acts := GetLangArr(TimeGui.MismatchActionKeys)
        this._EnsureComboInState(state, "TimeModeCmb_" id, modeItems)
        this._EnsureComboInState(state, "TimeUnitCmb_" id, unitItems)
        this._EnsureComboInState(state, "TimeWinKindCmb_" id, winKinds)
        this._EnsureComboInState(state, "TimeActCmb_" id, acts)
        this._EnsureComboInState(state, "CdKindCmb_" id, unitItems)
        sub := isCdCmd ? "倒计时" : TimeGraphNormSubMode(d)
        if (!isCdCmd && state.Has("TimeModeCmb_" id) && state["TimeModeCmb_" id] != "") {
            sub := GetLangKey(state["TimeModeCmb_" id])
            data.SubMode := sub
        }
        if (sub == "等待") {
            if (state.Has("TimeUnitCmb_" id) && state["TimeUnitCmb_" id] != "")
                data.Param2 := TimeNormWaitType(state["TimeUnitCmb_" id])
            if (state.Has("TimeTarget_" id))
                data.Param1 := state["TimeTarget_" id]
            if (state.Has("TimeTimeout_" id))
                data.Timeout := state["TimeTimeout_" id]
            if (state.Has("TimeInterval_" id))
                data.CheckInterval := state["TimeInterval_" id]
        } else if (sub == "区间判断") {
            if (state.Has("TimeWinKindCmb_" id) && state["TimeWinKindCmb_" id] != "")
                data.Param5 := TimeNormWindowType(state["TimeWinKindCmb_" id])
            if (state.Has("TimeStart_" id))
                data.Param1 := state["TimeStart_" id]
            if (state.Has("TimeEnd_" id))
                data.Param2 := state["TimeEnd_" id]
            if (state.Has("TimeActCmb_" id) && state["TimeActCmb_" id] != "")
                data.Param4 := GetLangKey(state["TimeActCmb_" id])
        } else {
            if (state.Has("CdKindCmb_" id) && state["CdKindCmb_" id] != "")
                data.Param2 := TimeNormWaitType(state["CdKindCmb_" id])
            kind := TimeNormWaitType(ObjHasOwnProp(data, "Param2") ? data.Param2 : "时长")
            if (kind == "时间戳") {
                if (state.Has("CdVar_" id))
                    data.Param1 := VariableInputText(state["CdVar_" id])
            } else {
                if (state.Has("CdHour_" id))
                    data.Hour := state["CdHour_" id]
                if (state.Has("CdMin_" id))
                    data.Min := state["CdMin_" id]
                if (state.Has("CdSec_" id))
                    data.Sec := state["CdSec_" id]
                if (IsNumber(data.Hour) && IsNumber(data.Min) && IsNumber(data.Sec))
                    data.Seconds := Integer(data.Hour) * 3600 + Integer(data.Min) * 60 + Integer(data.Sec)
            }
            if (state.Has("CdPosX_" id))
                data.PosX := VariableInputText(state["CdPosX_" id])
            if (state.Has("CdPosY_" id))
                data.PosY := VariableInputText(state["CdPosY_" id])
            if (ObjHasOwnProp(data, "WaitEnd"))
                data.WaitEnd := "不等待"
        }
        SaveMacroCMDData(data)
        this._RefreshTimeVisibility(id)
        this._SaveGraphAndNotifyParent()
    }

    _RefreshTimeVisibility(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        isCdCmd := (d.type == GetLang("倒计时"))
        sub := TimeGraphNormSubMode(d)
        showWait := !isCdCmd && sub == "等待"
        showWin := !isCdCmd && sub == "区间判断"
        showCd := isCdCmd || sub == "倒计时"
        kind := showCd ? TimeNormWaitType(d.HasOwnProp("cdKind") ? d.cdKind : (d.HasOwnProp("timeParam2") ? d.timeParam2 : "时长")) : "时长"
        if (!isCdCmd) {
            if (showWait)
                this.ui.Update("TimeTargetRow_" id "Label", "ToolTip", CmdEditorForm.TimeValueTip(TimeNormWaitType(InputField(d, "timeParam2", ""))))
            if (showWin) {
                tip := CmdEditorForm.TimeValueTip(TimeNormWindowType(InputField(d, "timeParam5", "")))
                for prefix in ["TimeStartRow_", "TimeEndRow_"]
                    this.ui.Update(prefix id "Label", "ToolTip", tip)
            }
            this._FormalSetVis(id, "TimeUnitRow_" id, showWait)
            this._FormalSetVis(id, "TimeTargetRow_" id, showWait)
            this._FormalSetVis(id, "TimeTimeoutRow_" id, showWait)
            this._FormalSetVis(id, "TimeIntervalRow_" id, showWait)
            this._FormalSetVis(id, "TimeWinKindRow_" id, showWin)
            this._FormalSetVis(id, "TimeStartRow_" id, showWin)
            this._FormalSetVis(id, "TimeEndRow_" id, showWin)
            this._FormalSetVis(id, "TimeActRow_" id, showWin)
        }
        this._FormalSetVis(id, "CdKindRow_" id, showCd)
        this._FormalSetVis(id, "CdHourRow_" id, showCd && kind != "时间戳")
        this._FormalSetVis(id, "CdMinRow_" id, showCd && kind != "时间戳")
        this._FormalSetVis(id, "CdSecRow_" id, showCd && kind != "时间戳")
        this._FormalSetVis(id, "CdVarRow_" id, showCd && kind == "时间戳")
        this._FormalSetVis(id, "CdPosXRow_" id, showCd)
        this._FormalSetVis(id, "CdPosYRow_" id, showCd)
    }

    ; 注释节点：正文写回 Content，并同步 CurCMD 备注后缀（与 CommentGui.GetCommandStr 一致）
    _OnFormalComment(id, state, ctrl, event) {
        data := this._FormalCommandData(id)
        if (data == "")
            return
        if (!IsObject(state))
            state := Map()
        key := "CommentText_" id
        if (!state.Has(key) && this.ui != "")
            state[key] := this.ui.Query(key)
        if (!state.Has(key))
            return
        content := Trim(state[key])
        if (content == "")
            content := GetLang("请输入注释内容")
        data.Content := content
        SaveMacroCMDData(data)
        this.cmdNodes[id].CurCMD := this._CommentCmdFromData(data)
        if (this.ui != "") {
            h := this._CommentTextHeight(content)
            this.ui.Update(key, "Text", content)
            this.ui.Update(key, "Height", String(h))
            this.ui.Update("Title_" id, "Text", GetLang("注释"))
        }
        this._SaveGraphAndNotifyParent()
    }

    ; 由 CommentData 生成带备注后缀的 CurCMD（备注取内容前 20 字）
    _CommentCmdFromData(data) {
        SplitSerialTextAndNumbers(data.SerialStr, &textOnly, &numbersOnly)
        cmd := Format("{}{}", GetLang(textOnly), numbersOnly)
        remark := data.Content
        if (StrLen(remark) > 20)
            remark := SubStr(remark, 1, 20) "..."
        return CorrectRemark(cmd, remark)
    }

    _RefreshCommentInline(id, d) {
        if (this.ui == "")
            return
        content := d.HasOwnProp("commentContent") ? d.commentContent : GetLang("请输入注释内容")
        h := this._CommentTextHeight(content)
        this.ui.Update("CommentText_" id, "Text", content)
        this.ui.Update("CommentText_" id, "Height", String(h))
        this.ui.Update("Title_" id, "Text", GetLang("注释"))
    }

    ; RMT指令节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshRmtInline(id, d) {
        categories := this._RmtCategories()
        currentCategory := d.HasOwnProp("rmtCategory") ? d.rmtCategory : GetLang("全部")
        currentOp := d.HasOwnProp("rmtOp") ? d.rmtOp : GetLang("截图")
        ops := this._RmtCategoryOps(currentCategory, currentOp)
        if (!this._ArrayContains(ops, GetLang(currentOp)) && !this._ArrayContains(ops, currentOp)) {
            currentCategory := GetLang("全部")
            ops := this._RmtCategoryOps(currentCategory, currentOp)
        }
        catIdx := this._IndexInLangArr(categories, GetLang(currentCategory))
        if (catIdx < 0)
            catIdx := this._IndexInLangArr(categories, currentCategory)
        this.ui.Update("RmtCatCmb_" id, "SelectedIndex", Max(0, catIdx))
        this.ui.Update("RmtOpCmb_" id, "ClearItems", "")
        for op in ops
            this.ui.Update("RmtOpCmb_" id, "AddXamlItem", this.RMTCMDGui._ChoiceItemXml(op))
        opIdx := this._RmtOpIdx(ops, currentOp)
        if (opIdx < 0)
            opIdx := this._RmtOpIdx(ops, GetLang(currentOp))
        this.ui.Update("RmtOpCmb_" id, "SelectedIndex", Max(0, opIdx))
        showMenu := (currentOp == GetLang("显示轮盘") || GetLang(currentOp) == GetLang("显示轮盘"))
        this._FormalSetVis(id, "RmtMenuRow_" id, showMenu)
        if (showMenu) {
            this.ui.Update("RmtMenuCmb_" id, "IsEnabled", "True")
            menuItems := this._FormalMenuIndexItems()
            if (menuItems.Length > 0) {
                this.ui.Update("RmtMenuCmb_" id, "ClearItems", "")
                for item in menuItems
                    this.ui.Update("RmtMenuCmb_" id, "AddItem", item)
                menuIdx := (d.HasOwnProp("rmtMenuIdx") && IsNumber(d.rmtMenuIdx)) ? Integer(d.rmtMenuIdx) - 1 : 0
                this.ui.Update("RmtMenuCmb_" id, "SelectedIndex", Max(0, menuIdx))
            }
        }
    }

    ; 循环节点：编辑器确定后就地刷新内联控件值与循环体卡片（避免整窗 _Render 闪烁）。
    _RefreshLoopInline(id, d) {
        condiTypes := this._LoopCondiTypes()
        logicTypes := this._LoopLogicTypes()
        cmpTypes := this._LoopCmpTypes()
        condiType := d.HasOwnProp("condiType") ? d.condiType : 1
        logicType := d.HasOwnProp("logicType") ? d.logicType : 1
        this.ui.Update("LoopCount_" id, "Text", GetVariableComboText(VariableInputItems("count"), this._LoopCountText(d)))
        this.ui.Update("LoopCondiCmb_" id, "SelectedIndex", CmdEnumIndex(condiType, CmdEnumCondiNames()))
        this.ui.Update("LoopLogicCmb_" id, "SelectedIndex", CmdEnumIndex(logicType, CmdEnumLogicNames()))
        loop 4 {
            slot := A_Index
            p := "LoopC" slot
            on := d.HasOwnProp("loopTog" slot) && (d["loopTog" slot] == 1 || d["loopTog" slot] == "1")
            nm := d.HasOwnProp("loopName" slot) ? d["loopName" slot] : "Value" slot
            cmp := d.HasOwnProp("loopCmp" slot) ? d["loopCmp" slot] : 1
            vr := d.HasOwnProp("loopVar" slot) ? d["loopVar" slot] : "Target" slot
            this.ui.Update(p "Tog_" id, "IsChecked", on ? "True" : "False")
            items := GetCompareGuiVarArr(cmp)
            this._SetVariableComboItems(p "Name_" id, items, GetLang(nm))
            this.ui.Update(p "Cmp_" id, "SelectedIndex", CompareTypeToComboIndex(cmp))
            this._SetVariableComboItems(p "Var_" id, items, GetLang(vr))
        }
        this._RefreshLoopChips(id)
        this._RefreshLoopSummary(id)
        this._RefreshLoopBodyNode(id)
        this._RefreshFormalLoopVisibility(id)
    }

    ; 如果节点：编辑器确定后就地刷新内联控件值与分支节点内容（避免整窗 _Render 闪烁）。
    _RefreshIfInline(id, d) {
        logicTypes := this._IfLogicTypes()
        cmpTypes := this._IfCmpTypes()
        logicType := d.HasOwnProp("logicType") ? d.logicType : 1
        saveOn := d.HasOwnProp("saveToggle") && (d.saveToggle == 1 || d.saveToggle == "1")
        saveName := d.HasOwnProp("saveName") ? d.saveName : GetLang("结果")
        trueVal := d.HasOwnProp("trueValue") ? d.trueValue : 1
        falseVal := d.HasOwnProp("falseValue") ? d.falseValue : 0
        this.ui.Update("IfLogicCmb_" id, "SelectedIndex", CmdEnumIndex(logicType, CmdEnumLogicNames()))
        loop 4 {
            slot := A_Index
            p := "IfC" slot
            on := (slot == 1) ? true : (d.HasOwnProp("ifTog" slot) && (d["ifTog" slot] == 1 || d["ifTog" slot] == "1"))
            if (slot == 1 && d.HasOwnProp("ifTog1"))
                on := d["ifTog1"] == 1 || d["ifTog1"] == "1"
            nm := d.HasOwnProp("ifName" slot) ? d["ifName" slot] : "Value" slot
            cmp := d.HasOwnProp("ifCmp" slot) ? d["ifCmp" slot] : 1
            vr := d.HasOwnProp("ifVar" slot) ? d["ifVar" slot] : "Target" slot
            this.ui.Update(p "Tog_" id, "IsChecked", on ? "True" : "False")
            items := GetCompareGuiVarArr(cmp)
            this._SetVariableComboItems(p "Name_" id, items, GetLang(nm))
            this.ui.Update(p "Cmp_" id, "SelectedIndex", CompareTypeToComboIndex(cmp))
            this._SetVariableComboItems(p "Var_" id, items, GetLang(vr))
        }
        this.ui.Update("IfSaveTog_" id, "IsChecked", saveOn ? "True" : "False")
        this.ui.Update("IfSaveName_" id, "Text", GetLang(saveName))
        this.ui.Update("IfTrueVal_" id, "Text", trueVal)
        this.ui.Update("IfFalseVal_" id, "Text", falseVal)
        this._RefreshFormalIfVisibility(id)
        if (this._branchInjected.Has(id)) {
            this._RefreshBranchBody(id, true)
            this._RefreshBranchBody(id, false)
        }
    }

    ; 数组节点：编辑器确定后就地刷新内联控件值（避免整窗 _Render 闪烁）。
    _RefreshArrayInline(id, d) {
        typeNames := GetLangArr(["创建", "克隆", "删除", "包含", "取值", "赋值", "插入", "追加", "移除", "移除最后", "反转", "长度"])
        argsTypes := GetLangArr(["变量或值", "数组"])
        at := d.HasOwnProp("arrayType") ? d.arrayType : "创建"
        an := d.HasOwnProp("arrayName") ? d.arrayName : "Arr"
        ign := d.HasOwnProp("isIgnoreExist") ? d.isIgnoreExist : 0
        initTxt := d.HasOwnProp("initArr") ? this._FormalInitArrText(d.initArr) : "1,2,3,4,5"
        mi := d.HasOwnProp("mainIndex") ? d.mainIndex : 0
        ai := d.HasOwnProp("argsIndex") ? d.argsIndex : 1
        agt := d.HasOwnProp("argsType") ? d.argsType : "变量或值"
        agn := d.HasOwnProp("argsName") ? d.argsName : "Item"
        st := d.HasOwnProp("saveType") ? d.saveType : "变量"
        sn := d.HasOwnProp("saveName") ? d.saveName : "Data"
        f := this._ArrFlags(at)
        this.ui.Update("ArrTypeCmb_" id, "SelectedIndex", this._IndexInLangArr(typeNames, GetLang(at)))
        this.ui.Update("ArrName_" id, "Text", an)
        this.ui.Update("ArrIgn_" id, "IsChecked", ((ign == 1 || ign == "1") && f.ShowIgn) ? "True" : "False")
        this.ui.Update("ArrInit_" id, "Text", initTxt)
        useSubArray := mi != 0 && mi != ""
        this.ui.Update("ArrUseSub_" id, "IsChecked", useSubArray ? "True" : "False")
        this.ui.Update("ArrMain_" id, "Text", useSubArray ? VariableNumberText(mi) : "1")
        this.ui.Update("ArrArgsIdx_" id, "Text", VariableNumberText(ai))
        this.ui.Update("ArrArgsTypeCmb_" id, "SelectedIndex", this._IndexInLangArr(argsTypes, GetLang(agt)))
        ; 余下（保存类型固定/释放、参数值/保存名列表回填、各行显隐）统一交给 options 刷新
        this._RefreshArrayOptions(id, at, agt, st, agn, sn)
    }

    _RefreshFileIOInline(id, d) {
        encodings := GetLangArr(["UTF-8", "UTF-16", "GBK", "ANSI"])
        operTypes := this._FIOOperTypes(d)
        enc := d.HasOwnProp("encoding") ? d.encoding : "UTF-8"
        ot := FileIONormType(d.HasOwnProp("operType") ? d.operType : "读取文件")
        om := this._FIOTarget(d, ot)
        modeItems := this._FormalFileIOOperModes(ot)
        ; 更新控件值
        this.ui.Update("FIOTypeCmb_" id, "SelectedIndex", this._IndexInLangArr(operTypes, GetLang(ot)))
        this.ui.Update("FIOModeCmb_" id, "ClearItems", "")
        for it in modeItems
            this.ui.Update("FIOModeCmb_" id, "AddItem", it)
        this.ui.Update("FIOModeCmb_" id, "SelectedIndex", this._IndexInLangArr(modeItems, GetLang(om)))
        this.ui.Update("FIOPath_" id, "Text", d.HasOwnProp("filePath") ? d.filePath : "")
        this.ui.Update("FIOSheet_" id, "Text", d.HasOwnProp("NameOrSerial") ? d.NameOrSerial : 1)
        this.ui.Update("FIOEncCmb_" id, "SelectedIndex", this._IndexInLangArr(encodings, GetLang(enc)))
        ; 保存类型自动固定：读取Excel+单元格/读取文本+全部/指定行 → 变量；其他 → 数组
        IsResOnlyVar := this._FIOResOnlyVar(ot, om)
        ; 更新保存名选项列表
        saveNameList := IsResOnlyVar ? GetGuiVarArr() : GetArrayVariableNames()
        this.ui.Update("FIOSave_" id, "ClearItems", "")
        for name in saveNameList
            this.ui.Update("FIOSave_" id, "AddItem", name)
        this.ui.Update("FIOSave_" id, "Text", d.HasOwnProp("saveName") ? d.saveName : "Data")
        ; 刷新显隐
        this._RefreshFormalFileIOVisibility(id)
    }

    _RefreshSubMacroInline(id, d, groupID := "") {
        this.ui.RunEditorRefresh(this._UpdateSubMacroFields.Bind(this), id, d, groupID)
    }

    _UpdateSubMacroFields(id, d, groupID) {
        ct := d.HasOwnProp("callType") ? d.callType : SubMacroData.DefaultCallType
        mt := SubMacroGui.CanonicalMacroType(d.HasOwnProp("macroType") ? d.macroType : "触发宏", ct)
        ins := d.HasOwnProp("insertCount") ? d.insertCount : "1"
        macroTypes := SubMacroGui.MacroTypes(ct, mt)
        this.ui.Update("SubCallCmb_" id, "ClearItems", "")
        for key in SubMacroGui.CallKeys(ct)
            this.ui.Update("SubCallCmb_" id, "AddXamlItem", SubMacroGui.ChoiceItem(key).ToString())
        this.ui.Update("SubCallCmb_" id, "SelectedIndex", SubMacroGui.CallIndex(ct))
        this.ui.Update("SubTypeCmb_" id, "ClearItems", "")
        for macroType in macroTypes
            this.ui.Update("SubTypeCmb_" id, "AddXamlItem", SubMacroGui.ChoiceItem(macroType).ToString())
        this.ui.Update("SubTypeCmb_" id, "SelectedIndex", SubMacroGui.OptionIndex(macroTypes, mt))
        this.ui.Update("SubIns_" id, "Text", GetVariableComboText(VariableInputItems("count"), ins))
        target := this._FormalSubMacroTargets(id, mt, d.HasOwnProp("macroSerial") ? d.macroSerial : "", groupID, d.HasOwnProp("targetTable") ? d.targetTable : "")
        this.ui.Update("SubGroupCmb_" id, "ClearItems", "")
        for gid in target.Groups
            this.ui.Update("SubGroupCmb_" id, "AddXamlItem", SubMacroGui.ChoiceItem(gid, "", true).ToString())
        this.ui.Update("SubGroupCmb_" id, "SelectedIndex", SubMacroGui.OptionIndex(target.Groups, target.GroupID))
        this.ui.Update("SubIdxCmb_" id, "SearchItems", SubMacroGui.TargetPayload(target.Items, target.Selected))
        this._RefreshFormalSubMacroVisibility(id)
    }

    _RefreshVariableInline(id, d) {
        ign := d.HasOwnProp("isIgnoreExist") ? d.isIgnoreExist : 0
        this.ui.Update("VarIgn_" id, "IsChecked", (ign == 1 || ign == "1") ? "True" : "False")
        sysItems := BuiltinInputItems(GetSystemVarArr())
        loop 4 {
            slot := A_Index
            p := "VarS" slot
            toggled := d.HasOwnProp("toggle" slot) ? d["toggle" slot] : (slot == 1 ? 1 : 0)
            on := this._FormalVarSlotOn(toggled)
            ot := d.HasOwnProp("operaType" slot) ? d["operaType" slot] : 1
            vn := d.HasOwnProp("variable" slot) ? d["variable" slot] : "Data" slot
            cv := d.HasOwnProp("copyVar" slot) ? d["copyVar" slot] : "0"
            minv := d.HasOwnProp("minVar" slot) ? d["minVar" slot] : "0"
            maxv := d.HasOwnProp("maxVar" slot) ? d["maxVar" slot] : "10"
            this.ui.Update(p "Tog_" id, "IsChecked", on ? "True" : "False")
            this.ui.Update(p "OpCmb_" id, "SelectedIndex", CmdEnumIndex(CmdEnumOpera(ot), CmdEnumVariableNames()))
            this.ui.Update(p "Name_" id, "Text", GetLang(vn))
            this.ui.Update(p "Copy_" id, "Text", TranslateBuiltinVarReferences(cv, true))
            this.ui.Update(p "Min_" id, "Text", VariableNumberText(minv))
            this.ui.Update(p "Max_" id, "Text", VariableNumberText(maxv))
            this.ui.Update(p "SysCmb_" id, "SelectedIndex", this._IndexInLangArr(sysItems, GetLang(cv)))
            this.ui.Update(p "TimeCmb_" id, "SelectedIndex", this._IndexInLangArr(BuiltinInputItems(GetTimeCategoryVarArr()), GetLang(cv)))
        }
        this._RefreshFormalVariableVisibility(id)
        this._RefreshVariableSummary(id)
    }

    _Prop(d, k, def := "") => d.HasOwnProp(k) ? d.%k% : def

    _DelProps(obj, props*) {
        for p in props
            if (ObjHasOwnProp(obj, p))
                obj.DeleteProp(p)
    }

    _FormalSummary(d) {
        t := GetLangKey(d.type)
        switch t {
            case "宏操作":
                mt := this._Prop(d, "macroType", "按键宏")
                s := GetLang(mt) " / " SubMacroGui.CallLabel(this._Prop(d, "callType", SubMacroData.DefaultCallType))
                return (d.HasOwnProp("index") && GetLangKey(mt) != "当前宏") ? s " #" d.index : s
            case "变量":
                parts := []
                loop 4 {
                    i := A_Index
                    if (this._Prop(d, "toggle" i, 0) == 1 || this._Prop(d, "toggle" i, 0) == "1") {
                        vn := this._Prop(d, "variable" i, "Data" i), ot := this._Prop(d, "operaType" i, 1), cv := this._Prop(d, "copyVar" i)
                        parts.Push(CmdEnumOpera(ot) == "随机数值" ? vn "=" this._Prop(d, "minVar" i) "~" this._Prop(d, "maxVar" i) : (cv != "" ? vn "=" cv : vn))
                    }
                }
                result := ""
                for idx, part in parts
                    result .= (idx > 1 ? ", " : "") part
                return parts.Length ? result : GetLang("未配置")
            case "变量提取":
                extKeys := GetLangArr(["屏幕", "剪切板", "窗口"])
                s := this._Prop(d, "extractStr")
                return s != "" ? SubStr(s, 1, 16) : extKeys[this._Prop(d, "extractType", 1)]
            case "运算":
                loop 4 {
                    if (this._Prop(d, "opToggle" A_Index, 0) == 1 || this._Prop(d, "opToggle" A_Index, 0) == "1")
                        return this._Prop(d, "updateName" A_Index, "Result" A_Index) " = " SubStr(this._Prop(d, "expression" A_Index), 1, 20)
                }
                return GetLang("运算")
            case "运行":
                p := this._Prop(d, "target")
                return StrLen(p) > 28 ? SubStr(p, 1, 28) "..." : p
            case "文本处理":
                return GetLang(this._Prop(d, "textOpsType", "文本分割"))
            case "数组":
                return GetLang(this._Prop(d, "arrayType", "创建")) " / " this._Prop(d, "arrayName", "Arr")
            case "RMT指令":
                return GetLang(d.HasOwnProp("rmtOp") ? RmtCommandActionKey(d.rmtOp) : "截图")
            case "后台鼠标":
                mt := CmdEnumZh(this._Prop(d, "bgMouseType", "左键"), CmdEnumBGMouseNames())
                return mt == "滚轮" ? GetLang("滚轮") : GetLang(CmdEnumZh(this._Prop(d, "bgOperateType", "点击"), CmdEnumBgOperNames()))
            case "后台按键":
                return (s := this._Prop(d, "bgKeyStr")) != "" ? s : GetLang(CmdEnumKeyAct(this._Prop(d, "bgKeyType", "按下")))
            case "窗口管理", "窗口信息", "窗口操作":
                return GetLang(this._Prop(d, "wmActionType", "激活窗口"))
            case "按键检测", "手柄检测":
                if ((s := this._Prop(d, "kcKeyStr")) != "")
                    return s
                return (vn := this._Prop(d, "kcVarName")) != "" ? vn : GetLang(t)
            case "抓图":
                return GetLang(CmdEnumZh(this._Prop(d, "ssType", "屏幕抓图"), CmdEnumShotNames()))
            case "等待":
                return GetLang(SubStr(CmdEnumWait(InputField(d, "waitType", "等待时间")), 3))
            case "等待确定":
                return GetLang(this._Prop(d, "wcType", "继续"))
            case "时间":
                return TimeGraphNormSubMode(d) == "倒计时" ? CountDownFormatText(this._Prop(d, "cdSec", 10)) : GetLang(TimeGraphNormSubMode(d))
            case "注释":
                c := this._Prop(d, "commentContent")
                c := StrLen(c) > 28 ? SubStr(c, 1, 28) "..." : c
                return c != "" ? c : GetLang("注释")
            case "循环":
                lc := this._Prop(d, "loopCount", 10)
                return ((lc == -1 || lc == "-1") ? GetLang("无限") : GetLang("循环") " " lc) " · " this._LoopBodyCmds(d).Length
        }
        if (this._IsFileIOType(d.type)) {
            ot := this._Prop(d, "operType", "读取文件")
            return GetLang(FileIONormType(ot)) " / " GetLang(this._Prop(d, "operMode", FileIODefaultMode(ot)))
        }
        return d.raw
    }
}

_GraftMacroGraphMixin(MacroGraphFormalHandlersMixin)
