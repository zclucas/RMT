#Requires AutoHotkey v2.0

class MacroGraphFormalMixin {
    _FormalNodeTypes() {
        types := []
        for key in this._FormalCommandKeys()
            types.Push(GetLang(key))
        return types
    }

    _IsFormalNodeType(typeStr) {
        for t in this._FormalNodeTypes() {
            if (t == typeStr)
                return true
        }
        return false
    }

    _FormalCommandData(id) {
        if (!this.cmdNodes.Has(id))
            return ""
        arr := SplitCommand(this.cmdNodes[id].CurCMD)
        serial := arr.Length >= 1 ? arr[1] : this.cmdNodes[id].CurCMD
        try {
            data := GetMacroCMDData(serial)
            return IsObject(data) ? data : ""
        }
        return ""
    }

    _FormalEditorMap() {
        return Map(
            GetLang("宏操作"), this.SubMacroGui,
            GetLang("变量"), this.VariableGui,
            GetLang("变量提取"), this.ExVariableGui,
            GetLang("运算"), this.OperationGui,
            GetLang("运行"), this.RunGui,
            GetLang("网络请求"), this.HttpRequestGui,
            GetLang("浏览器"), this.BrowserGui,
            GetLang("控件信息"), this.ControlInfoGui,
            GetLang("控件操作"), this.ControlOperationGui,
            GetLang("AI判断"), this.AiDecisionGui,
            GetLang("YOLO"), this.YoloGui,
            GetLang("翻译"), this.TranslateGui,
            GetLang("进程管理"), this.ProcessManageGui,
            GetLang("文件读写"), this.FileIOGui,
            GetLang("Excel"), this.FileIOGui,
            GetLang("文本处理"), this.TextOpsGui,
            GetLang("数组"), this.ArrayGui,
            GetLang("RMT指令"), this.RMTCMDGui,
            GetLang("后台鼠标"), this.BGMouseGui,
            GetLang("后台按键"), this.KeyGui,
            GetLang("窗口管理"), this.WindowManageGui,
            GetLang("窗口信息"), this.WindowInfoGui,
            GetLang("窗口操作"), this.WindowAdjustGui,
            GetLang("按键检测"), this.KeyCheckGui,
            GetLang("手柄检测"), this.JoyCheckGui,
            GetLang("抓图"), this.ScreenShotGui,
            GetLang("注释"), this.CommentGui,
            GetLang("循环"), this.LoopGui,
            GetLang("如果"), this.CompareGui,
            GetLang("如果Pro"), this.CompareProGui,
            GetLang("等待"), this.WaitGui,
            GetLang("等待确定"), this.WaitGui,
            GetLang("时间"), this.TimeGui,
            GetLang("倒计时"), this.PromptGui
        )
    }

    _AddRmtChoice(body, rowName, label, name, items, selected, lw, cw) {
        row := this._AddComboRow(body, rowName, label, name, [], -1, true, true, lw, cw)
        combo := row.Find(name)
        for text in items
            this.RMTCMDGui._DecorateChoice(combo.Add("ComboBoxItem").Content(text), text)
        combo.SelectedIndex(selected)
        return row
    }

    _FormalNodeWidth(type) {
        ; 变量提取参数较多：与搜索Pro同宽(380)，内部两列布局
        if (type == GetLang("变量提取"))
            return 444
        ; 如果Pro / 等待族：下拉项较长，略宽于普通 Formal 节点
        if (type == GetLang("如果Pro") || type == GetLang("等待") || type == GetLang("等待确定")
            || type == GetLang("时间") || type == GetLang("倒计时"))
            return 292
        return 232
    }

    _FormalLW() {
        return "80"
    }

    _FormalCW() {
        return "96"
    }

    ; 检查数组是否包含指定值
    _ArrayContains(arr, val) {
        for item in arr {
            if (item == val)
                return true
        }
        return false
    }

    _FormalContentW() {
        return "188"
    }

    _FormalVarSlotOn(v) {
        return v == 1 || v == "1" || v == true || v == "True"
    }

    _FormalVarOpTypes() {
        return GetLangArr(CmdEnumVariableNames())
    }

    _FormalSubMacroTargets(id, macroType, targetID, groupID := "", tableID := "") {
        groups := SubMacroGui.GroupIDs()
        if (groupID == "" || SubMacroGui.OptionIndex(groups, groupID) < 0)
            groupID := SubMacroGui.TargetGroup(macroType, targetID, tableID)
        items := SubMacroGui.Targets(macroType, groupID)
        ids := [], tables := [], selected := -1
        for i, item in items {
            ids.Push(item.ID)
            tables.Push(item.HasOwnProp("TableSymbol") ? item.TableSymbol : "")
            if (item.ID == targetID && (tableID == "" || tables[i] == "" || tables[i] == tableID))
                selected := i - 1
        }
        previous := this._subMacroTargets.Get(id, "")
        externalType := macroType != "当前宏" ? macroType : (previous ? previous.ExternalType : "触发宏")
        ; 节点只缓存回查所需的 ID，候选项详情在构建下拉框后释放。
        this._subMacroTargets[id] := {Type: macroType, IDs: ids, Tables: tables, Groups: groups, GroupID: groupID, ExternalType: externalType}
        return {Items: items, Selected: selected, Groups: groups, GroupID: groupID}
    }

    _AddSubMacroChoice(body, rowName, label, name, keys, selected, lw, cw, group := false) {
        row := this._AddComboRow(body, rowName, label, name, [], -1, true, true, lw, cw)
        combo := row.Find(name)
        for key in keys
            SubMacroGui.ChoiceItem(key, combo, group)
        combo.SelectedIndex(selected)
        return row
    }

    _FormalMenuIndexItems() {
        items := []
        try {
            for tbl in MySoftData.TableInfo {
                if (IsStaticTable(tbl))
                    continue
                for f, fold in GetKindFolds(tbl, "Wheel")
                    items.Push(f ". " fold.Remark)
            }
        }
        return items
    }

    _IsFileIOType(t) {
        return t == GetLang("文件读写") || t == GetLang("Excel")
    }

    _FIOOperTypes(d) {
        kind := (IsObject(d) && d.HasOwnProp("type") && d.type == GetLang("Excel")) ? "excel" : "file"
        extra := (IsObject(d) && d.HasOwnProp("operType")) ? d.operType : ""
        return FileIOOperTypes(kind, extra)
    }

    _FIOTarget(d, ot) {
        if (ot == "目标标记")
            return this._Prop(d, "markRange", "指定区域")
        return this._Prop(d, "operMode", FileIODefaultMode(ot))
    }

    _FormalFileIOOperModes(operType) {
        if (FileManagerCommand.Actions.Has(operType))
            return GetLangArr(FileManagerCommand.Actions[operType])
        textModes := GetLangArr(["读取全部内容", "逐行读取", "指定行"])
        writeModes := GetLangArr(["覆盖写入", "追加写入", "追加写入-行", "指定行", "行号自增"])
        m := Map(
            GetLang("读取Excel"), GetLangArr(["单元格", "指定行", "指定列", "指定区域-行", "指定区域-列"]),
            GetLang("写入Excel"), GetLangArr(["单元格", "行号自增", "列号自增", "指定区域-行", "指定区域-列"]),
            GetLang("目标标记"), GetLangArr(ExcelMark.Ranges),
            GetLang("读取文件"), textModes,
            GetLang("写入文件"), writeModes,
            GetLang("读取文本文件"), textModes,
            GetLang("写入文本文件"), writeModes
        )
        ot := GetLang(FileIONormType(operType))
        return m.Has(ot) ? m[ot] : GetLangArr(["单元格"])
    }

    _FormalTextOpsArgsTypes(typeName) {
        return GetLangArr(TextOpsModes(GetLangKey(typeName)))
    }

    ; 类型顺序需与 TextOpsGui.ahk 保持一致
    _FormalTextOpsTypeNames() {
        return GetLangArr(TextOpsTypeNames())
    }

    _FormalTextOpsTypeIdx(typeName) {
        idx := this._IndexInLangArr(this._FormalTextOpsTypeNames(), typeName)
        return idx >= 0 ? idx + 1 : 1
    }

    ; 是否显示「参数值」行（与 TextOpsGui 一致：文本提取仅正则匹配时显示）
    _FormalTextOpsShowArgsName(tt, at) {
        return tt == "文本分割" || tt == "文本拼接" || (tt == "文本提取" && at == "正则匹配")
    }

    ; 每种处理类型预置独立参数类型下拉，切换类型时只改显隐，避免 ClearItems 闪烁
    _AddTextOpsArgsTypeRow(body, id, tt, at, visible, lw, cw) {
        row := body.Add("StackPanel").Name("TxtArgsTypeRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        if (!visible)
            row.Visibility("Collapsed")
        CmdEditorForm.Label(row, tt == "文本拼接" ? "文本来源" : "处理方式").Name("TxtArgsTypeLabel_" id)
            .Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12)).Width(this._MGLabelWidth(lw)).VerticalAlignment("Center")
        slot := row.Add("StackPanel").Name("TxtArgsTypeSlot_" id)
        activeTi := this._FormalTextOpsTypeIdx(tt)
        for tidx, tn in this._FormalTextOpsTypeNames() {
            items := this._FormalTextOpsArgsTypes(tn)
            sel := (tidx == activeTi) ? this._IndexInLangArr(items, at) : 0
            if (sel < 0)
                sel := 0
            cmb := slot.Add("ComboBox").Name("TxtArgsTypeCmb_" tidx "_" id).Width(cw).Height("22").MinHeight("0").FontSize(this._MGFontSize(12)).Padding("4,0,22,0").MaxDropDownHeight("200")
                .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            cmb.Visibility(tidx == activeTi ? "Visible" : "Collapsed")
            for it in items
                cmb.Add("ComboBoxItem").Content(it)
            cmb.SelectedIndex(sel)
        }
        return row
    }

    ; 注意：控件命名统一为 "<prefix>_<id>"，故此处必须用 name "_" id（缺下划线会绑定到不存在的控件，导致内联事件永不触发）。
    ; SelectionChanged 偶发 state 文本为空；DropDownClosed 补一次，配合 handler 内 SelectedIndex 优先读值。
    _FormalTrackCombo(id, name, handler, runtime) {
        this._TrackCtrl(name "_" id, runtime)
        this._BindCtrl(name "_" id, "SelectionChanged", handler, runtime)
        this._BindCtrl(name "_" id, "DropDownClosed", handler, runtime)
    }

    _FormalTrackField(id, name, handler, runtime) {
        this._TrackCtrl(name "_" id, runtime)
        this._BindCtrl(name "_" id, "LostFocus", handler, runtime)
    }

    _FormalTrackEditCombo(id, name, handler, runtime) {
        this._TrackCtrl(name "_" id, runtime)
        this._BindCtrl(name "_" id, "LostFocus", handler, runtime)
        this._BindCtrl(name "_" id, "SelectionChanged", handler, runtime)
        ; 可编辑 ComboBox 从下拉里选变量时，SelectionChanged 偶发不提交（编辑态文本滞后），
        ; 补绑 DropDownClosed：下拉关闭时 SelectedItem/Text 已确定，确保选择能落库（否则只能手输）。
        this._BindCtrl(name "_" id, "DropDownClosed", handler, runtime)
    }

    _FormalTrackCheck(id, name, handler, runtime) {
        this._TrackCtrl(name "_" id, runtime)
        this._BindCtrl(name "_" id, "Click", handler, runtime)
    }

    _FormalInitArrText(initArr) {
        if (!IsObject(initArr) || initArr.Length == 0)
            return "1,2,3,4,5"
        result := ""
        for index, v in initArr {
            if (index > 1)
                result .= ","
            result .= String(v)
        }
        return result
    }

    _FillFormalNodeBody(id, d, body) {
        if (d.type == GetLang("宏操作"))
            this._FillSubMacroBody(id, d, body)
        else if (d.type == GetLang("变量"))
            this._FillVariableBody(id, d, body)
        else if (d.type == GetLang("变量提取"))
            this._FillExVariableBody(id, d, body)
        else if (d.type == GetLang("运算"))
            this._FillOperationBody(id, d, body)
        else if (d.type == GetLang("运行"))
            this._FillRunBody(id, d, body)
        else if (d.type == GetLang("运行"))
            this._FillRunSimpleBody(id, d, body)
        else if (d.type == GetLang("网络请求"))
            this._FillHttpRequestBody(id, d, body)
        else if (this._IsFullEditorCommand(d.type))
            body.Add("Button").Name("FullCommandEdit_" id).Content(GetLang("编辑")).Height(26).Margin("0,8,0,0")
        else if (this._IsFileIOType(d.type))
            this._FillFileIOBody(id, d, body)
        else if (d.type == GetLang("文本处理"))
            this._FillTextOpsBody(id, d, body)
        else if (d.type == GetLang("数组"))
            this._FillArrayBody(id, d, body)
        else if (d.type == GetLang("RMT指令"))
            this._FillRmtBody(id, d, body)
        else if (d.type == GetLang("后台鼠标"))
            this._FillBGMouseBody(id, d, body)
        else if (d.type == GetLang("后台按键"))
            this._FillBGKeyBody(id, d, body)
        else if ((d.type == GetLang("窗口管理") || d.type == GetLang("窗口信息") || d.type == GetLang("窗口操作")))
            this._FillWindowManageBody(id, d, body)
        else if (d.type == GetLang("按键检测") || d.type == GetLang("手柄检测"))
            this._FillKeyCheckBody(id, d, body)
        else if (d.type == GetLang("抓图"))
            this._FillScreenShotBody(id, d, body)
        else if (d.type == GetLang("注释"))
            this._FillCommentBody(id, d, body)
        else if (d.type == GetLang("循环"))
            this._FillLoopBody(id, d, body)
        else if (d.type == GetLang("如果"))
            this._FillIfBody(id, d, body)
        else if (d.type == GetLang("如果Pro"))
            this._FillIfProBody(id, d, body)
        else if (d.type == GetLang("等待确定"))
            this._FillWaitConfirmBody(id, d, body)
        else if (d.type == GetLang("等待"))
            this._FillWaitBody(id, d, body)
        else if (d.type == GetLang("倒计时"))
            this._FillCountDownBody(id, d, body)
        else if (d.type == GetLang("时间"))
            this._FillTimeBody(id, d, body)
    }

    _IsFullEditorCommand(type) {
        return type == GetLang("浏览器") || type == GetLang("控件信息") || type == GetLang("控件操作") || type == GetLang("AI判断") || type == GetLang("YOLO")
            || type == GetLang("翻译") || type == GetLang("进程管理")
    }

    _FillHttpRequestBody(id, d, body) {
        method := d.HasOwnProp("httpMethod") ? d.httpMethod : "GET"
        body.Add("TextBlock").Text(method " · HTTP").Foreground("{DynamicResource TextMain}").Margin("0,5,0,0")
        body.Add("TextBlock").Text(GetLang("状态码 + 响应体 → 变量")).Foreground("{DynamicResource TextMain}").Margin("0,5,0,0")
        body.Add("Button").Name("HttpEdit_" id).Content(GetLang("编辑网络请求")).Height(26).Margin("0,8,0,0")
    }

    _FillWaitConfirmBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        typeItems := GetLangArr(["继续", "继续&终止&暂停"])
        pauseItems := GetLangArr(["暂停当前宏", "暂停所有宏"])
        timeoutItems := GetLangArr(["无", "自动继续", "自动终止", "自动暂停"])
        termItems := GetLangArr(["终止当前宏", "终止所有宏"])
        typeKey := d.HasOwnProp("wcType") ? d.wcType : "继续"
        pauseKey := d.HasOwnProp("wcPause") ? d.wcPause : "暂停当前宏"
        prompt := d.HasOwnProp("wcPrompt") ? d.wcPrompt : ""
        timeout := d.HasOwnProp("wcTimeout") ? d.wcTimeout : 0
        toAct := d.HasOwnProp("wcTimeoutAct") ? d.wcTimeoutAct : "无"
        termKey := d.HasOwnProp("wcTerm") ? d.wcTerm : "终止当前宏"
        pauseBtn := d.HasOwnProp("wcPauseBtn") ? d.wcPauseBtn : "暂停当前宏"
        isTriple := (GetLangKey(typeKey) == "继续&终止&暂停")
        this._AddComboRow(body, "WcTypeRow_" id, GetLang("确认模式"), "WcTypeCmb_" id, typeItems, this._IndexInLangArr(typeItems, GetLang(typeKey)), true, true, lw, cw)
        this._AddComboRow(body, "WcPauseRow_" id, GetLang("交互时"), "WcPauseCmb_" id, pauseItems, this._IndexInLangArr(pauseItems, GetLang(pauseKey)), true, true, lw, cw)
        this._AddFieldRow(body, "WcPromptRow_" id, GetLang("提示"), "WcPrompt_" id, prompt, true, true, "", "", "", lw, "156")
        this._AddFieldRow(body, "WcTimeoutRow_" id, GetLang("超时(ms)"), "WcTimeout_" id, timeout, true, true, "", "", "", lw, cw, , GetLang("本次操作最多等待的毫秒数。"))
        this._AddComboRow(body, "WcToActRow_" id, GetLang("超时后"), "WcToActCmb_" id, timeoutItems, this._IndexInLangArr(timeoutItems, GetLang(toAct)), true, true, lw, cw)
        this._AddComboRow(body, "WcTermRow_" id, GetLang("终止时"), "WcTermCmb_" id, termItems, this._IndexInLangArr(termItems, GetLang(termKey)), isTriple, true, lw, cw)
        this._AddComboRow(body, "WcPauseBtnRow_" id, GetLang("暂停时"), "WcPauseBtnCmb_" id, pauseItems, this._IndexInLangArr(pauseItems, GetLang(pauseBtn)), isTriple, true, lw, cw)
    }

    _FillWaitBody(id, d, body) {
        type := CmdEnumWait(InputField(d, "waitType", "等待时间"))
        body.Add("TextBlock").Name("WaitTypeSummary_" id).Text(GetLang(type)).TextWrapping("Wrap").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12))
        body.Add("TextBlock").Name("WaitTimeoutSummary_" id).Text(this._WaitTimeoutSummary(d))
            .Visibility(type == "等待时间" ? "Collapsed" : "Visible")
            .Margin("0,5,0,0").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12))
        body.Add("Button").Name("WaitEdit_" id).Content(GetLang("编辑等待条件")).Height(26).Margin("0,8,0,0")
    }

    _WaitTimeoutSummary(d) {
        ms := InputField(d, "waitTimeout", TimeoutPolicy.DefaultMs)
        return GetLang("超时(ms)") (ms > 0 ? ms : GetLang("不限时"))
    }

    _FillCountDownBody(id, d, body, visible := true) {
        lw := this._FormalLW(), cw := this._FormalCW()
        kindItems := GetLangArr(TimeGui.WaitUnitKeys)
        kind := d.HasOwnProp("cdKind") ? d.cdKind : (d.HasOwnProp("timeParam2") ? d.timeParam2 : "时长")
        kindKey := visible ? TimeNormWaitType(GetLangKey(kind)) : "时长"
        hour := d.HasOwnProp("cdHour") ? d.cdHour : 0
        minv := d.HasOwnProp("cdMin") ? d.cdMin : 0
        sec := d.HasOwnProp("cdSecPart") ? d.cdSecPart : (d.HasOwnProp("cdSec") ? d.cdSec : 10)
        p1 := d.HasOwnProp("timeParam1") ? d.timeParam1 : ""
        posx := d.HasOwnProp("cdPosX") ? d.cdPosX : 200
        posy := d.HasOwnProp("cdPosY") ? d.cdPosY : 200
        showHms := visible && kindKey != "时间戳"
        showVar := visible && kindKey == "时间戳"
        this._AddComboRow(body, "CdKindRow_" id, GetLang("模式"), "CdKindCmb_" id, kindItems, this._IndexInLangArr(kindItems, GetLang(kindKey)), visible, true, lw, cw)
        this._AddFieldRow(body, "CdHourRow_" id, GetLang("时"), "CdHour_" id, hour, showHms, true, "", "", "", lw, cw)
        this._AddFieldRow(body, "CdMinRow_" id, GetLang("分"), "CdMin_" id, minv, showHms, true, "", "", "", lw, cw)
        this._AddFieldRow(body, "CdSecRow_" id, GetLang("秒"), "CdSec_" id, sec, showHms, true, "", "", "", lw, cw)
        this._AddEditableComboRow(body, "CdVarRow_" id, GetLang("时间戳"), "CdVar_" id, VariableInputItems("timeVars", "timestamp"), GetLang(p1), showVar, lw, cw, , GetLang("填写毫秒时间戳或选择时间变量。"))
        this._AddEditableComboRow(body, "CdPosXRow_" id, GetLang("显示位置"), "CdPosX_" id, VariableInputItems("x"), GetLang(posx), visible, lw, cw)
        this._AddEditableComboRow(body, "CdPosYRow_" id, GetLang(""), "CdPosY_" id, VariableInputItems("y"), GetLang(posy), visible, lw, cw)
    }

    _FillTimeBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        sub := TimeGraphNormSubMode(d)
        isCdCmd := (d.type == GetLang("倒计时"))
        modeItems := GetLangArr(["等待", "区间判断"])
        if (!isCdCmd)
            this._AddComboRow(body, "TimeModeRow_" id, GetLang("时间操作"), "TimeModeCmb_" id, modeItems, this._IndexInLangArr(modeItems, GetLang(sub)), true, true, lw, cw)
        showWait := !isCdCmd && sub == "等待"
        showWin := !isCdCmd && sub == "区间判断"
        showCd := isCdCmd || sub == "倒计时"
        p1 := d.HasOwnProp("timeParam1") ? d.timeParam1 : ""
        p2 := d.HasOwnProp("timeParam2") ? d.timeParam2 : ""
        p4 := d.HasOwnProp("timeParam4") ? d.timeParam4 : ""
        p5 := d.HasOwnProp("timeParam5") ? d.timeParam5 : ""
        timeout := d.HasOwnProp("timeTimeout") ? d.timeTimeout : 0
        interval := d.HasOwnProp("timeInterval") ? d.timeInterval : 500
        unitItems := GetLangArr(TimeGui.WaitUnitKeys)
        unitKey := showWait ? TimeNormWaitType(p2) : "时刻"
        this._AddComboRow(body, "TimeUnitRow_" id, GetLang("计时模式"), "TimeUnitCmb_" id, unitItems, this._IndexInLangArr(unitItems, GetLang(unitKey)), showWait, true, lw, cw)
        this._AddFieldRow(body, "TimeTargetRow_" id, GetLang(unitKey == "时长" ? "时长" : (unitKey == "时间戳" ? "时间戳" : "目标时间")), "TimeTarget_" id, p1, showWait, true, "", "", "", lw, cw, , CmdEditorForm.TimeValueTip(unitKey))
        this._AddFieldRow(body, "TimeTimeoutRow_" id, GetLang("超时(ms)"), "TimeTimeout_" id, timeout, showWait, true, "", "", "", lw, cw, , GetLang("本次操作最多等待的毫秒数。"))
        this._AddFieldRow(body, "TimeIntervalRow_" id, GetLang("轮询间隔(ms)"), "TimeInterval_" id, interval, showWait, true, "", "", "", lw, cw, , GetLang("两次操作之间等待的毫秒数。"))
        winKinds := GetLangArr(TimeGui.WindowKindKeys)
        acts := GetLangArr(TimeGui.MismatchActionKeys)
        winKind := showWin ? TimeNormWindowType(p5) : "时刻"
        this._AddComboRow(body, "TimeWinKindRow_" id, GetLang("计时模式"), "TimeWinKindCmb_" id, winKinds, this._IndexInLangArr(winKinds, GetLang(winKind)), showWin, true, lw, cw)
        this._AddFieldRow(body, "TimeStartRow_" id, GetLang("开始时间"), "TimeStart_" id, p1, showWin, true, "", "", "", lw, cw, , CmdEditorForm.TimeValueTip(winKind))
        this._AddFieldRow(body, "TimeEndRow_" id, GetLang("结束时间"), "TimeEnd_" id, p2, showWin, true, "", "", "", lw, cw, , CmdEditorForm.TimeValueTip(winKind))
        this._AddComboRow(body, "TimeActRow_" id, GetLang("动作"), "TimeActCmb_" id, acts, this._IndexInLangArr(acts, GetLang(p4)), showWin, true, lw, cw)
        this._FillCountDownBody(id, d, body, showCd)
    }

    ; 配置行高度（标签行 Margin5 + 控件高22）；注释正文 2~5 行配置高度
    _FormalConfigRowH() {
        return 27
    }

    ; 按文本估算注释框高度（介于 2~5 行配置高度）
    _CommentTextHeight(text) {
        rowH := this._FormalConfigRowH()
        minH := rowH * 2
        maxH := rowH * 5
        lineH := 18
        pad := 8
        lines := 0
        for part in StrSplit(text, "`n") {
            chars := StrLen(part)
            ; 宽约 188、字号 12：约 16 字换行
            lines += Max(1, Integer((chars + 15) / 16))
        }
        if (lines < 1)
            lines := 1
        return Min(maxH, Max(minH, lines * lineH + pad))
    }

    ; 注释正文宽度：节点宽 200，body 左右各 10 → 可用 180；再减 2 避免右边框被裁切
    _CommentContentW() {
        return "178"
    }

    ; 注释节点：标题仅「注释」；正文显示注释内容（即备注），高度 2~5 行配置，超出滚动
    _FillCommentBody(id, d, body) {
        content := d.HasOwnProp("commentContent") ? d.commentContent : GetLang("请输入注释内容")
        h := this._CommentTextHeight(content)
        maxH := this._FormalConfigRowH() * 5
        block := body.Add("StackPanel").Name("CommentBlock_" id).Margin("0,5,0,0")
        tb := block.Add("TextBox").Name("CommentText_" id).Text(content)
            .Width(this._CommentContentW()).Height(String(h)).MinHeight(String(this._FormalConfigRowH() * 2))
            .MaxHeight(String(maxH)).FontSize(this._MGFontSize(12)).Padding("4,4").Margin("0,0,0,0")
            .HorizontalAlignment("Left")
            .Foreground("{DynamicResource InputText}").CaretBrush("{DynamicResource InputText}")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        tb.SetProp("TextWrapping", "Wrap")
        tb.SetProp("AcceptsReturn", "True")
        tb.SetProp("VerticalScrollBarVisibility", "Auto")
        tb.SetProp("VerticalContentAlignment", "Top")
        tb.SetProp("HorizontalContentAlignment", "Left")
        tb.SetProp("TextAlignment", "Left")
        ; 禁用裁剪，避免右边框/滚动条被父级裁掉
        tb.SetProp("ClipToBounds", "False")
        block.SetProp("ClipToBounds", "False")
    }

    _FillSubMacroBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        ct := d.HasOwnProp("callType") ? d.callType : SubMacroData.DefaultCallType
        mt := SubMacroGui.CanonicalMacroType(d.HasOwnProp("macroType") ? d.macroType : "触发宏", ct)
        ins := d.HasOwnProp("insertCount") ? d.insertCount : "1"
        target := this._FormalSubMacroTargets(id, mt, d.HasOwnProp("macroSerial") ? d.macroSerial : "", "", d.HasOwnProp("targetTable") ? d.targetTable : "")
        macroTypes := SubMacroGui.MacroTypes(ct, mt)
        currentMacro := mt == "当前宏"
        showTarget := !SubMacroGui.IsJump(ct)
        showIns := ct == "插入到当前宏"
        this._AddSubMacroChoice(body, "SubCallRow_" id, "操作方式", "SubCallCmb_" id, SubMacroGui.CallKeys(ct), SubMacroGui.CallIndex(ct), lw, cw)
        this._AddSubMacroChoice(body, "SubGroupRow_" id, "组别", "SubGroupCmb_" id, target.Groups, SubMacroGui.OptionIndex(target.Groups, target.GroupID), lw, cw, true)
            .Visibility(showTarget ? "Visible" : "Collapsed").IsEnabled(currentMacro ? "False" : "True").Opacity(currentMacro ? "0.5" : "1")
        this._AddSubMacroChoice(body, "SubTypeRow_" id, "模块类型", "SubTypeCmb_" id, macroTypes, SubMacroGui.OptionIndex(macroTypes, mt), lw, cw)
            .Visibility(showTarget ? "Visible" : "Collapsed")
        targetRow := this._AddComboRow(body, "SubIdxRow_" id, "序号", "SubIdxCmb_" id, [], -1, true, true, lw, cw)
            .Visibility(showTarget ? "Visible" : "Collapsed").IsEnabled(currentMacro ? "False" : "True").Opacity(currentMacro ? "0.5" : "1")
        targetRow.Find("SubIdxCmb_" id).Tag("SearchCombo:" SubMacroGui.TargetPayload(target.Items, target.Selected))
        counts := VariableInputItems("count")
        this._AddEditableComboRow(body, "SubInsRow_" id, GetLang("调用次数"), "SubIns_" id, counts, GetVariableComboText(counts, ins), showIns, lw, cw)
    }

    ; 变量槽（对齐「变量编辑器」：开关 + 变量名 + 变量类型 + 选择/输入 / 最小 / 最大）。
    ; 变量类型：赋值、随机数值、系统、时间、删除。
    ;   - 赋值：显示字面内容或变量引用输入行（CopyRow）
    ;   - 系统：显示系统变量下拉（SysRow）
    ;   - 随机数值：显示「最小/最大」两行
    ;   - 删除：仅变量名
    _FillVariableSlot(body, id, slot, d, visible := true) {
        ; 与间隔节点一致：标准 Formal 宽(80/96)；用分隔线代替组框
        lw := this._FormalLW(), cw := this._FormalCW()
        p := "VarS" slot
        toggled := d.HasOwnProp("toggle" slot) ? d["toggle" slot] : (slot == 1 ? 1 : 0)
        on := this._FormalVarSlotOn(toggled)
        ot := CmdEnumOpera(d.HasOwnProp("operaType" slot) ? d["operaType" slot] : "赋值")
        vn := d.HasOwnProp("variable" slot) ? d["variable" slot] : "Data" slot
        cv := d.HasOwnProp("copyVar" slot) ? d["copyVar" slot] : "0"
        minv := d.HasOwnProp("minVar" slot) ? d["minVar" slot] : "0"
        maxv := d.HasOwnProp("maxVar" slot) ? d["maxVar" slot] : "10"
        opTypes := this._FormalVarOpTypes()
        showNum := on && ot == "赋值"
        showSys := on && ot == "系统"
        showMinMax := on && ot == "随机数值"
        ; 逐级展开：仅勾选上一变量后才显示本槽；分割线分隔，不挤占左右区域
        block := body.Add("StackPanel").Name(p "Card_" id).Margin("0,2,0,0")
        if (!visible)
            block.Visibility("Collapsed")
        block.Add("Border").Height("1").Margin("0,6,0,4").BorderThickness("0").Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        this._AddCheckRow(block, p "TogRow_" id, p "Tog_" id, GetLang("变量") slot, on, true)
        fieldW := ot == "随机数值" ? cw : Max(Number(cw), 180)
        this._AddEditableComboRow(block, p "NameRow_" id, GetLang("变量名"), p "Name_" id, GetGuiVarArr(), vn, on, lw, fieldW)
        this._AddComboRow(block, p "OpRow_" id, GetLang("类型"), p "OpCmb_" id, opTypes, CmdEnumIndex(ot, CmdEnumVariableNames()), on, true, lw, cw)
        ; 赋值统一支持字面内容与 {变量} 引用，非随机类型扩展名称和值输入框。
        this._AddEditableComboRow(block, p "CopyRow_" id, GetLang("值"), p "Copy_" id, GetGuiVarReferences("all"), TranslateBuiltinVarReferences(cv, true), showNum, lw, fieldW)
        sysItems := BuiltinInputItems(GetSystemVarArr())
        sysIdx := this._IndexInLangArr(sysItems, GetLang(cv))
        this._AddComboRow(block, p "SysRow_" id, GetLang("系统"), p "SysCmb_" id, sysItems, sysIdx, showSys, true, lw, fieldW)
        timeItems := BuiltinInputItems(GetTimeCategoryVarArr())
        timeIdx := this._IndexInLangArr(timeItems, GetLang(cv))
        this._AddComboRow(block, p "TimeRow_" id, GetLang("时间"), p "TimeCmb_" id, timeItems, timeIdx, on && ot == "时间", true, lw, fieldW)
        this._AddEditableComboRow(block, p "MinRow_" id, GetLang("最小值"), p "Min_" id, VariableInputItems("number"), GetLang(minv), showMinMax, lw, cw)
        this._AddEditableComboRow(block, p "MaxRow_" id, GetLang("最大值"), p "Max_" id, VariableInputItems("number"), GetLang(maxv), showMinMax, lw, cw)
    }

    _FillVariableBody(id, d, body) {
        ; 同时构建「摘要」与「完整」两套容器，靠显隐切换，避免折叠时整窗重建导致闪烁
        folded := this._NodeFolded(id)
        ; 「如果变量存在则不改变数值」选项：折叠/展开都显示，可随时切换
        ign := d.HasOwnProp("isIgnoreExist") ? d.isIgnoreExist : 0
        this._AddCheckRow(body, "VarIgnRow_" id, "VarIgn_" id, GetLang("如果变量存在则不改变数值"), ign == 1 || ign == "1", true)

        sumBox := body.Add("StackPanel").Name("VarSumBox_" id)
        if (!folded)
            sumBox.Visibility("Collapsed")
        this._FillVariableSummary(id, d, sumBox)

        fullBox := body.Add("StackPanel").Name("VarFullBox_" id)
        if (folded)
            fullBox.Visibility("Collapsed")
        prevOn := true
        loop 4 {
            slot := A_Index
            vis := (slot == 1) ? true : prevOn
            this._FillVariableSlot(fullBox, id, slot, d, vis)
            toggled := d.HasOwnProp("toggle" slot) ? d["toggle" slot] : (slot == 1 ? 1 : 0)
            prevOn := vis && this._FormalVarSlotOn(toggled)
        }
    }

    ; 收起态摘要：4 个固定命名行（按启用与否显隐），逐个显示「变量名 = 值/描述」（颜色跟主题）
    _FillVariableSummary(id, d, box) {
        anyOn := false
        fg := "{DynamicResource TextMain}"
        loop 4 {
            slot := A_Index
            info := this._VarSummaryRowInfo(d, slot)
            if (info.on)
                anyOn := true
            row := box.Add("StackPanel").Name("VarSumRow_" slot "_" id).Orientation("Horizontal").Margin("0,5,0,0")
            if (!info.on)
                row.Visibility("Collapsed")
            row.Add("Ellipse").Width("7").Height("7").Fill("{DynamicResource GraphConnSel}").Margin("0,0,6,0").VerticalAlignment("Center")
            row.Add("TextBlock").Name("VarSumTxt_" slot "_" id).Text(info.text).Foreground(fg).FontSize(this._MGFontSize(12)).VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        }
        emptyTb := box.Add("TextBlock").Name("VarSumEmpty_" id).Text(GetLang("未启用任何变量")).Foreground(fg).FontSize(this._MGFontSize(11)).Margin("0,5,0,0")
        if (anyOn)
            emptyTb.Visibility("Collapsed")
    }

    ; 单个变量的摘要信息（开关 + 「变量名 = 值/描述」文本）
    _VarSummaryRowInfo(d, slot) {
        toggled := d.HasOwnProp("toggle" slot) ? d["toggle" slot] : (slot == 1 ? 1 : 0)
        on := this._FormalVarSlotOn(toggled)
        ot := CmdEnumOpera(d.HasOwnProp("operaType" slot) ? d["operaType" slot] : "赋值")
        vn := d.HasOwnProp("variable" slot) ? d["variable" slot] : "Data" slot
        cv := d.HasOwnProp("copyVar" slot) ? d["copyVar" slot] : "0"
        minv := d.HasOwnProp("minVar" slot) ? d["minVar" slot] : "0"
        maxv := d.HasOwnProp("maxVar" slot) ? d["maxVar" slot] : "10"
        return { on: on, text: vn " = " this._VarSlotSummaryValue(ot, cv, minv, maxv) }
    }

    _VarSlotSummaryValue(ot, cv, minv, maxv) {
        ot := CmdEnumOpera(ot)
        if (ot == "随机数值")
            return GetLang("随机") "[" minv "~" maxv "]"
        if (ot == "字符")
            return '"' cv '"'
        if (ot == "系统")
            return GetLang("系统") "：" GetLang(cv)
        if (ot == "时间")
            return GetLang("时间") "：" GetLang(cv)
        if (ot == "删除")
            return GetLang("删除")
        return cv
    }

    ; 变量提取节点（380 宽，双列布局）：提取类型/忽略、模板(带编辑按钮)、窗口信息、
    ; 起止坐标、次数/间隔，最后 6 个提取变量两两并排。
    _FillExVariableBody(id, d, body) {
        LW := "70", CW := "96"   ; 与搜索Pro一致：两列(标签70+控件96)并排恰好放进 380 宽节点
        varList := GetGuiVarArr()
        extTypes := GetLangArr(["屏幕", "剪切板", "窗口"])
        et := CmdEnumZh(d.HasOwnProp("extractType") ? d.extractType : "屏幕", CmdEnumExtractNames())
        es := d.HasOwnProp("extractStr") ? d.extractStr : ""
        wi := d.HasOwnProp("winInfo") ? d.winInfo : ""
        isOcr := et == "屏幕" || et == "窗口"
        isWin := et == "窗口"

        r := body.Add("StackPanel").Orientation("Horizontal").Margin("0,5,0,0")
        this._ProCellCombo(r, "ExTypeRow_" id, GetLang("提取类型"), "ExTypeCmb_" id, extTypes, CmdEnumIndex(et, CmdEnumExtractNames()), true, LW, CW, false)

        ; 模板（屏幕/剪切板/窗口 都需要），含「编辑」按钮打开提取模板编辑器
        exStrRow := body.Add("StackPanel").Name("ExStrRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        CmdEditorForm.Label(exStrRow, "模板").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12)).Width(this._MGLabelWidth(LW)).VerticalAlignment("Center")
        this._MakeTextBox(exStrRow, "ExStr_" id, es, "188").IsReadOnly("True")
        exStrRow.Add("Button").Name("ExStrEdit_" id).Content(GetLang("编辑")).FontSize(this._MGFontSize(11)).Height("20").Margin("4,0,0,0").Padding("8,0").Cursor("Hand")

        this._ProCellCheck(body, "ExLinesRow_" id, "ExLines_" id, GetLang("支持换行"),
            d.HasOwnProp("allowLineBreaks") && d.allowLineBreaks, true, false)

        ; 窗口信息（窗口类型才显示）
        winRow := body.Add("StackPanel").Name("ExWinRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
            .Visibility(isWin ? "Visible" : "Collapsed")
        CmdEditorForm.Label(winRow, "目标窗口").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12)).Width(this._MGLabelWidth(LW)).VerticalAlignment("Center")
        this._MakeWindowBindingCombo(winRow, "ExWin_" id, wi, "226")

        ; 起始X | 起始Y
        r := body.Add("StackPanel").Orientation("Horizontal").Margin("0,5,0,0")
        this._ProCellEdit(r, "ExSXRow_" id, GetLang("起始X"), "ExSX_" id, VariableInputItems(isWin ? "customX" : "x"), GetLang(d.HasOwnProp("startPosX") ? d.startPosX : 0), isOcr, LW, CW, false)
        this._ProCellEdit(r, "ExSYRow_" id, GetLang("起始Y"), "ExSY_" id, VariableInputItems(isWin ? "customY" : "y"), GetLang(d.HasOwnProp("startPosY") ? d.startPosY : 0), isOcr, LW, CW, true)

        ; 终止X | 终止Y
        r := body.Add("StackPanel").Orientation("Horizontal").Margin("0,5,0,0")
        this._ProCellEdit(r, "ExEXRow_" id, GetLang("终止X"), "ExEX_" id, VariableInputItems(isWin ? "customX" : "x"), GetLang(d.HasOwnProp("endPosX") ? d.endPosX : A_ScreenWidth), isOcr, LW, CW, false)
        this._ProCellEdit(r, "ExEYRow_" id, GetLang("终止Y"), "ExEY_" id, VariableInputItems(isWin ? "customY" : "y"), GetLang(d.HasOwnProp("endPosY") ? d.endPosY : A_ScreenHeight), isOcr, LW, CW, true)

        ; 次数 | 间隔（次数在前）
        sc := d.HasOwnProp("searchCount") ? d.searchCount : 1
        scText := (sc == -1 || sc == "-1" || sc == GetLang("无限")) ? GetLang("无限") : String(sc)
        r := body.Add("StackPanel").Orientation("Horizontal").Margin("0,5,0,0")
        this._ProCellEdit(r, "ExCntRow_" id, GetLang("次数"), "ExCnt_" id, [GetLang("无限")], scText, isOcr, LW, CW, false)
        this._ProCellField(r, "ExIntRow_" id, GetLang("间隔"), "ExInt_" id, d.HasOwnProp("searchInterval") ? d.searchInterval : 1000, isOcr, "", LW, CW, true, , GetLang("两次操作之间等待的毫秒数。"))

        ; 按模板显示保存变量，每行两项。
        loop 3 {
            r := body.Add("StackPanel").Orientation("Horizontal").Margin("0,5,0,0")
            this._FillExVarSlotCell(r, id, A_Index * 2 - 1, d, varList, false)
            this._FillExVarSlotCell(r, id, A_Index * 2, d, varList, true)
        }
    }

    _FillOperationSlot(body, id, slot, d, visible := true) {
        lw := this._FormalLW(), cw := this._FormalCW()
        p := "OpS" slot
        toggled := d.HasOwnProp("opToggle" slot) ? d["opToggle" slot] : (slot == 1 ? 1 : 0)
        on := toggled == 1 || toggled == "1"
        un := d.HasOwnProp("updateName" slot) ? d["updateName" slot] : "Result" slot
        ex := d.HasOwnProp("expression" slot) ? TranslateOperationExpression(d["expression" slot], true) : ""
        ; 逐级展开：仅勾选上一个运算后才显示下一个（visible 控制整组行显隐，降低展开高度）
        this._AddCheckRow(body, p "TogRow_" id, p "Tog_" id, GetLang("运算") slot, on, visible)
        ; 表达式行：文本框 + 编辑按钮（输入框宽度140px）
        ; 注意：表达式中可能包含 { } 变量语法，需要 XAML 转义
        exprRow := body.Add("StackPanel").Name(p "ExprRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        if (!(visible && on))
            exprRow.Visibility("Collapsed")
        exprRow.Add("TextBox").Name(p "Expr_" id).Text(ex).Width("140").Height("20").MinHeight("0").FontSize("11").Padding("4,0").VerticalContentAlignment("Center").TextAlignment("Center").CaretBrush("{DynamicResource InputText}")
        editBtn := exprRow.Add("Button").Name(p "ExprEdit_" id).Content(Chr(0xE70F)).ToolTip(GetLang("编辑"))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").Width("32").Height("20").FontSize(this._MGFontSize(12)).Padding("0").Margin("4,0,0,0").VerticalAlignment("Center").Cursor("Hand").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderThickness("1").BorderBrush("{DynamicResource ActionStroke}")
        this._ApplyActionBtnStyle(editBtn)
        ; 结果变量下拉
        this._AddEditableComboRow(body, p "TargetRow_" id, GetLang("结果变量"), p "Target_" id, GetGuiVarArr(), un, visible && on, lw, cw)
    }

    ; 运算表达式编辑按钮：打开表达式编辑器，确定后回写表达式
    _OnOperationExprEdit(id, slot, *) {
        ; 先从 UI 输入框获取当前表达式（这是最新的值）
        ex := ""
        if (this.ui != "") {
            ex := this.ui.Query("OpS" slot "Expr_" id)
        } else {
            data := this._FormalCommandData(id)
            if (data != "") {
                ; 优先从 ExpressionArr 数组获取（Data 类实例）
                if (data.HasOwnProp("ExpressionArr") && data.ExpressionArr.Length >= slot) {
                    ex := TranslateOperationExpression(data.ExpressionArr[slot], true)
                }
                ; 其次从 expression1/expression2... 获取（动态对象）
                else if (data.HasOwnProp("expression" slot)) {
                    ex := TranslateOperationExpression(data["expression" slot], true)
                }
            }
        }
        ; 确保 OperationSubGui 已初始化并创建 GUI
        opGui := this.OperationGui
        if (opGui.OperationSubGui == "") {
            opGui.OperationSubGui := OperationSubGui()
        }
        exGui := opGui.OperationSubGui
        exGui.ParentTile := ""
        exGui.OwnerHwnd := ""
        ; OperationSubGui.OnClickSureBtn 调用 action(this.Index, expression)
        exGui.SureBtnAction := (idx, expr) => this._OnOperationExprEditSure(id, slot, idx, expr)
        ; 显示编辑器
        exGui.ShowGui(slot, ex)
    }

    ; 表达式编辑器确定回调
    _OnOperationExprEditSure(id, slot, idx, expr, *) {
        ; 直接更新输入框文本
        if (this.ui != "") {
            this.ui.Update("OpS" slot "Expr_" id, "Text", expr)
        }
        ; 同时保存数据
        data := this._FormalCommandData(id)
        if (data != "") {
            while (data.ToggleArr.Length < slot)
                data.ToggleArr.Push(0)
            while (data.UpdateNameArr.Length < slot)
                data.UpdateNameArr.Push("Result" (data.UpdateNameArr.Length + 1))
            while (data.ExpressionArr.Length < slot)
                data.ExpressionArr.Push("")
            data.ToggleArr[slot] := 1
            data.ExpressionArr[slot] := TranslateOperationExpression(expr, false)
            SaveMacroCMDData(data)
        }
        ; 折叠态刷新摘要
        if (this._NodeFolded(id))
            this._RefreshOperationSummary(id)
        this._SaveGraphAndNotifyParent()
    }

    _FillOperationBody(id, d, body) {
        ; 同时构建「摘要」与「完整」两套容器，靠显隐切换，避免折叠时整窗重建导致闪烁
        folded := this._NodeFolded(id)

        sumBox := body.Add("StackPanel").Name("OpSumBox_" id)
        if (!folded)
            sumBox.Visibility("Collapsed")
        this._FillOperationSummary(id, d, sumBox)

        fullBox := body.Add("StackPanel").Name("OpFullBox_" id)
        if (folded)
            fullBox.Visibility("Collapsed")
        prevOn := true
        loop 4 {
            slot := A_Index
            vis := (slot == 1) ? true : prevOn
            this._FillOperationSlot(fullBox, id, slot, d, vis)
            toggled := d.HasOwnProp("opToggle" slot) ? d["opToggle" slot] : (slot == 1 ? 1 : 0)
            prevOn := vis && (toggled == 1 || toggled == "1")
        }
    }

    ; 收起态摘要：4 个固定命名行（按启用与否显隐），逐个显示「目标 = 表达式」（颜色跟主题）
    _FillOperationSummary(id, d, box) {
        anyOn := false
        fg := "{DynamicResource TextMain}"
        loop 4 {
            slot := A_Index
            info := this._OpSummaryRowInfo(d, slot)
            if (info.on)
                anyOn := true
            row := box.Add("StackPanel").Name("OpSumRow_" slot "_" id).Orientation("Horizontal").Margin("0,5,0,0")
            if (!info.on)
                row.Visibility("Collapsed")
            row.Add("Ellipse").Width("7").Height("7").Fill("{DynamicResource GraphConnSel}").Margin("0,0,6,0").VerticalAlignment("Center")
            row.Add("TextBlock").Name("OpSumTxt_" slot "_" id).Text(info.text).Foreground(fg).FontSize(this._MGFontSize(12)).VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        }
        emptyTb := box.Add("TextBlock").Name("OpSumEmpty_" id).Text(GetLang("未启用任何运算")).Foreground(fg).FontSize(this._MGFontSize(11)).Margin("0,5,0,0")
        if (anyOn)
            emptyTb.Visibility("Collapsed")
    }

    ; 单个运算槽的摘要信息
    _OpSummaryRowInfo(d, slot) {
        toggled := d.HasOwnProp("opToggle" slot) ? d["opToggle" slot] : (slot == 1 ? 1 : 0)
        on := toggled == 1 || toggled == "1" || toggled == true || toggled == "True"
        un := d.HasOwnProp("updateName" slot) ? d["updateName" slot] : "Result" slot
        ex := d.HasOwnProp("expression" slot) ? d["expression" slot] : ""
        return { on: on, text: un " = " (ex != "" ? ex : "...") }
    }

    ; 就地刷新运算节点摘要（收起态显示）
    _RefreshOperationSummary(id) {
        if (this.ui == "")
            return
        d := this._FormalDFromId(id)
        anyOn := false
        loop 4 {
            slot := A_Index
            info := this._OpSummaryRowInfo(d, slot)
            if (info.on)
                anyOn := true
            this.ui.Update("OpSumRow_" slot "_" id, "Visibility", info.on ? "Visible" : "Collapsed")
            this.ui.Update("OpSumTxt_" slot "_" id, "Text", info.text)
        }
        this.ui.Update("OpSumEmpty_" id, "Visibility", anyOn ? "Collapsed" : "Visible")
    }

    ; 与运行编辑器一致：1不等待 2等待+返回值 3不等待+输入 4等待+输入输出
    _FormalRunModeArr() {
        return GetLangArr(["不等待", "等待+返回值", "不等待+输入", "等待+输入输出"])
    }

    _FillRunSimpleBody(id, d, body) {
        cw := this._FormalCW()
        rp := d.HasOwnProp("runTarget") ? d.runTarget : ""
        RunTargetRow := body.Add("StackPanel").Name("RunTargetRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        RunTargetRow.Add("TextBox").Name("RunTarget_" id).Text(rp).Width(cw + 25).Height("22").MinHeight("0").FontSize("12").Padding("4,0").VerticalContentAlignment("Center")
        this._ApplyActionBtnStyle(RunTargetRow.Add("Button").Name("RunTargetBrowse_" id).Content(GetLang("文件")).Width("50").Height("22").FontSize(this._MGFontSize(10)).Padding("0").Margin("4,0,0,0").VerticalAlignment("Center").Cursor("Hand").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderThickness("1").BorderBrush("{DynamicResource ActionStroke}"))
    }

    _FillRunBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        modes := this._FormalRunModeArr()
        saveLabels := [GetLang("返回值"), GetLang("输出"), GetLang("错误")]
        rm := CmdEnumZh(d.HasOwnProp("runMode") ? d.runMode : "不等待", CmdEnumRunModeNames())
        rp := d.HasOwnProp("runTarget") ? d.runTarget : ""
        optionVal := CmdEnumIndex(d.HasOwnProp("option") ? d.option : "默认", CmdEnumRunOptionNames(), 0)
        stdinVal := d.HasOwnProp("stdin") ? d.stdin : ""
        ; 显隐：与 RunGui.OnModeChange 对齐
        showStdIn := (rm == "不等待+输入" || rm == "等待+输入输出")
        showEncIn := showStdIn
        showEncOut := (rm == "等待+输入输出")
        showSave1 := (rm == "等待+返回值" || rm == "等待+输入输出")
        showSave23 := (rm == "等待+输入输出")
        ; 路径行：输入框 + 文件按钮（无标签，输入框宽度+30px）
        RunTargetRow := body.Add("StackPanel").Name("RunTargetRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        RunTargetRow.Add("TextBox").Name("RunTarget_" id).Text(rp).Width(cw + 25).Height("22").MinHeight("0").FontSize("12").Padding("4,0").VerticalContentAlignment("Center")
        this._ApplyActionBtnStyle(RunTargetRow.Add("Button").Name("RunTargetBrowse_" id).Content(GetLang("文件")).Width("50").Height("22").FontSize(this._MGFontSize(10)).Padding("0").Margin("4,0,0,0").VerticalAlignment("Center").Cursor("Hand").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderThickness("1").BorderBrush("{DynamicResource ActionStroke}"))
        this._AddComboRow(body, "RunModeRow_" id, GetLang("运行方式"), "RunModeCmb_" id, modes, CmdEnumIndex(rm, CmdEnumRunModeNames()), true, true, lw, cw)

        options := GetLangArr(["后台", "默认", "最小化", "最大化"])
        this._AddComboRow(body, "RunHideRow_" id, GetLang("窗口模式"), "RunOptionCmb_" id, options, optionVal, true, true, lw, cw)

        encArr := GetLangArr(["UTF-8", "UTF-16", "CP0"])
        encInVal  := d.HasOwnProp("encIn")  ? d.encIn  : "UTF-8"
        encOutVal := d.HasOwnProp("encOut") ? d.encOut : "UTF-8"
        encErrVal := d.HasOwnProp("encErr") ? d.encErr : "UTF-8"
        this._AddComboRow(body, "RunEncInRow_" id,  GetLang("stdin编码"), "RunEncInCmb_"  id, encArr, this._IndexInLangArr(encArr, encInVal),  showEncIn, true, lw, cw)
        this._AddComboRow(body, "RunEncOutRow_" id, GetLang("stdout编码"), "RunEncOutCmb_" id, encArr, this._IndexInLangArr(encArr, encOutVal), showEncOut, true, lw, cw)
        this._AddComboRow(body, "RunEncErrRow_" id, GetLang("stderr编码"), "RunEncErrCmb_" id, encArr, this._IndexInLangArr(encArr, encErrVal), showEncOut, true, lw, cw)

        stdinRow := body.Add("StackPanel").Name("RunStdInRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        if (!showStdIn)
            stdinRow.Visibility("Collapsed")
        stdinRow.Add("Label").Content(GetLang("stdin")).Width(lw).Height("22").FontSize("11").Foreground("{DynamicResource InputText}").VerticalContentAlignment("Center").Padding("0")
        stdinRow.Add("TextBox").Name("RunStdIn_" id).Text(stdinVal).Width(cw).Height("22").MinHeight("0").FontSize("11").Padding("4,0").VerticalContentAlignment("Center")

        loop 3 {
            i := A_Index
            sn := d.HasOwnProp("runSave" i) ? d["runSave" i] : (i == 1 ? "ExitCode" : (i == 2 ? "StdOut" : "StdErr"))
            showSave := (i == 1) ? showSave1 : showSave23
            this._AddEditableComboRow(body, "RunSave" i "Row_" id, saveLabels[i], "RunSave" i "_" id, GetGuiVarArr(), sn, showSave, lw, cw)
        }
    }

    ; 选择文件按钮：打开文件选择对话框，选择后填入路径输入框
    _OnRunTargetBrowse(id, *) {
        try {
            ; 尝试获取当前路径作为初始目录
            curPath := ""
            if (this.ui != "") {
                try {
                    curPath := this.ui.Get("RunTarget_" id, "Text")
                }
            }
            ; 打开文件选择对话框（支持所有文件类型）
            selectedPath := FileSelect(1, curPath, GetLang("选择运行程序"), "All files (*.*)")
            if (selectedPath != "") {
                if (this.ui != "") {
                    this.ui.Update("RunTarget_" id, "Text", selectedPath)
                }
            }
        }
    }

    ; 文件路径选择按钮：打开文件选择对话框
    _OnFIOPathBrowse(id, *) {
        try {
            curPath := ""
            if (this.ui != "") {
                try {
                    curPath := this.ui.Get("FIOPath_" id, "Text")
                }
            }
            live := this._FIOReadLive(id)
            if (FileManagerCommand.IsFolder(live.ot, live.om))
                selectedPath := DirSelect(, 1, GetLang("选择目录"))
            else
                selectedPath := FileSelect(live.om == "创建" ? "S" : 1, curPath, GetLang("选择文件"), "All files (*.*)")
            if (selectedPath != "") {
                if (this.ui != "") {
                    this.ui.Update("FIOPath_" id, "Text", selectedPath)
                }
            }
        }
    }

    _FillFileIOBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        operTypes := this._FIOOperTypes(d)
        encodings := GetLangArr(["UTF-8", "UTF-16", "GBK", "ANSI"])
        saveTypes := GetLangArr(["变量", "数组"])
        ot := FileIONormType(d.HasOwnProp("operType") ? d.operType : ((d.HasOwnProp("type") && d.type == GetLang("Excel")) ? "读取Excel" : "读取文件"))
        om := this._FIOTarget(d, ot)
        modeItems := this._FormalFileIOOperModes(ot)
        fp := d.HasOwnProp("filePath") ? d.filePath : ""
        enc := d.HasOwnProp("encoding") ? d.encoding : "UTF-8"
        st := d.HasOwnProp("saveType") ? d.saveType : "变量"
        sn := d.HasOwnProp("saveName") ? d.saveName : "Data"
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
        this._AddComboRow(body, "FIOTypeRow_" id, GetLang(IsExcel ? "操作类型" : "类别"), "FIOTypeCmb_" id, operTypes, this._IndexInLangArr(operTypes, GetLang(ot)), true, true, lw, cw)
        this._AddComboRow(body, "FIOModeRow_" id, GetLang(IsExcel ? "目标范围" : "操作"), "FIOModeCmb_" id, modeItems, this._IndexInLangArr(modeItems, GetLang(om)), true, true, lw, cw)
        ; 文件目标路径、名称和递归范围通过完整编辑器设置。
        this._ApplyActionBtnStyle(body.Add("Button").Name("FIOManageEdit_" id).Content(GetLang("编辑") " · " GetLang("文件读写"))
            .Height(24).Margin("0,5,0,0").Visibility(managed ? "Visible" : "Collapsed"))
        ; 条件与颜色通过完整编辑器一起校验，避免切换模式后保留无效的运算符。
        this._ApplyActionBtnStyle(body.Add("Button").Name("FIOMarkEdit_" id).Content(GetLang("编辑") " · " GetLang("目标标记"))
            .Height(24).Margin("0,5,0,0").Visibility(isMark ? "Visible" : "Collapsed"))
        ; 路径行：输入框 + 文件按钮（无标签，与运行节点一致）
        fioPathRow := body.Add("StackPanel").Name("FIOPathRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        fioPathRow.Add("TextBox").Name("FIOPath_" id).Text(fp).Width(cw + 25).Height("22").MinHeight("0").FontSize("12").Padding("4,0").VerticalContentAlignment("Center")
        this._ApplyActionBtnStyle(fioPathRow.Add("Button").Name("FIOPathBrowse_" id).Content(GetLang("路径")).Width("50").Height("22").FontSize(this._MGFontSize(10)).Padding("0").Margin("4,0,0,0").VerticalAlignment("Center").Cursor("Hand").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderThickness("1").BorderBrush("{DynamicResource ActionStroke}"))
        ; 表名/序号（仅Excel时显示，默认值1）
        nameOrSerial := d.HasOwnProp("NameOrSerial") ? d.NameOrSerial : 1
        this._AddFieldRow(body, "FIOSheetRow_" id, GetLang("表名"), "FIOSheet_" id, nameOrSerial, IsExcel, true, "", "", "", lw, cw)
        this._AddComboRow(body, "FIOEncRow_" id, GetLang("编码"), "FIOEncCmb_" id, encodings, this._IndexInLangArr(encodings, GetLang(enc)), IsText, true, lw, cw)
        position := FileIOPositionLabels(om)
        this._AddEditableComboRow(body, "FIORowRow_" id, position.row, "FIORow_" id, VariableInputItems("count"), GetLang(d.HasOwnProp("rowVar") ? d.rowVar : 1), IsExcel, lw, cw, "FIORowLabel_" id)
        this._AddEditableComboRow(body, "FIOColRow_" id, position.col, "FIOCol_" id, VariableInputItems("count"), GetLang(d.HasOwnProp("colVar") ? d.colVar : 1), IsExcel, lw, cw, "FIOColLabel_" id)
        this._AddEditableComboRow(body, "FIORowEndRow_" id, GetLang("终止行"), "FIORowEnd_" id, VariableInputItems("count"), GetLang(d.HasOwnProp("rowEndVar") ? d.rowEndVar : 1), isMark ? ExcelMark.HasEndRow(om) : HasRegion, lw, cw)
        this._AddEditableComboRow(body, "FIOColEndRow_" id, GetLang("终止列"), "FIOColEnd_" id, VariableInputItems("count"), GetLang(d.HasOwnProp("colEndVar") ? d.colEndVar : 1), isMark ? ExcelMark.HasEndCol(om) : HasRegion, lw, cw)
        this._AddEditableComboRow(body, "FIOTxtRowRow_" id, position.row, "FIOTxtRow_" id, VariableInputItems("count"), GetLang(d.HasOwnProp("textRowVar") ? d.textRowVar : 1), HasTextRow, lw, cw, "FIOTxtRowLabel_" id)
        this._AddMultilineFieldBlock(body, "FIOContentBlock_" id, GetLang("写入内容"), "FIOContent_" id, d.HasOwnProp("content") ? d.content : GetLang("写入的内容"), HasWriteContent, this._FormalContentW())
        this._AddEditableComboRow(body, "FIOArrRow_" id, GetLang("数组名"), "FIOArr_" id, GetArrayVariableNames(), d.HasOwnProp("arrName") ? d.arrName : "Arr", HasWriteArr, lw, cw)
        IsResOnlyVar := this._FIOResOnlyVar(ot, om)
        saveNameList := IsResOnlyVar ? GetGuiVarArr() : GetArrayVariableNames()
        label := IsResOnlyVar ? "结果变量" : "结果数组"
        this._AddEditableComboRow(body, "FIOSaveRow_" id, label, "FIOSave_" id, saveNameList, sn, IsRead, lw, cw, "FIOSaveLabel_" id)
    }

    _FillTextOpsBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        typeNames := this._FormalTextOpsTypeNames()
        tt := d.HasOwnProp("textOpsType") ? d.textOpsType : "文本分割"
        tn := d.HasOwnProp("textName") ? d.textName : "TextVar"
        at := d.HasOwnProp("argsType") ? d.argsType : ","
        an := d.HasOwnProp("argsName") ? d.argsName : ","
        sr := d.HasOwnProp("search") ? d.search : ""
        rp := d.HasOwnProp("replace") ? d.replace : ""
        sn := d.HasOwnProp("saveName") ? d.saveName : "Data"
        IsReplace := tt == "文本替换"
        IsTimestamp := tt == "时间戳处理"
        ShowArgsName := this._FormalTextOpsShowArgsName(tt, at)
        fixedSt := TextOpsResultType(tt, at)
        isArraySource := TextOpsUsesArraySource(tt, at)
        sourceOptions := this._FormalTextOpsSourceOptions(tt, at)
        argsOptions := this._FormalTextOpsArgsOptions(tt, at)
        saveOptions := fixedSt == "数组" ? GetArrayVariableNames() : GetGuiVarArr()
        componentIndex := TextOpsTimestampComponentIndex(an)
        this._AddComboRow(body, "TxtTypeRow_" id, GetLang("文本操作"), "TxtTypeCmb_" id, typeNames, this._IndexInLangArr(typeNames, tt), true, true, lw, cw)
        this._AddTextOpsArgsTypeRow(body, id, tt, at, this._FormalTextOpsArgsTypes(tt).Length > 0, lw, cw)
        this._AddEditableComboRow(body, "TxtNameRow_" id, isArraySource ? "数组名" : (tt == "JSON" ? "文本来源" : "文本变量"),
            "TxtName_" id, sourceOptions, isArraySource ? tn : VariableInputText(tn, true), true, lw, cw, "TxtNameLabel_" id)
        this._AddEditableComboRow(body, "TxtArgsNameRow_" id, this._FormalTextOpsArgsLabel(tt, at),
            "TxtArgsName_" id, argsOptions, this._FormalTextOpsArgsText(tt, at, an, true), ShowArgsName, lw, cw, "TxtArgsNameLabel_" id)
        this._AddComboRow(body, "TxtTimestampComponentRow_" id, GetLang("时间量"), "TxtTimestampComponent_" id,
            TextOpsTimestampComponentLabels(), componentIndex, IsTimestamp && at == "提取时间量", true, lw, cw)
        editRow := body.Add("StackPanel").Name("TxtTimestampEditRow_" id).Margin("0,5,0,0")
            .Visibility(IsTimestamp && at == "自定义格式" ? "Visible" : "Collapsed")
        this._ApplyActionBtnStyle(editRow.Add("Button").Name("TxtTimestampEdit_" id).Content(GetLang("自定义格式"))
            .HorizontalAlignment("Left").Padding("6,0").Height("22").FontSize(this._MGFontSize(12)))
        this._AddFieldRow(body, "TxtSearchRow_" id, GetLang("查找"), "TxtSearch_" id, sr, IsReplace, true, "", "", "", lw, cw)
        this._AddFieldRow(body, "TxtReplaceRow_" id, GetLang("替换"), "TxtReplace_" id, rp, IsReplace, true, "", "", "", lw, cw)
        ; 保存类型固定为文本框（参考文件读写节点），避免切换类型时闪烁
        this._AddFieldRow(body, "TxtSaveTypeRow_" id, GetLang("结果"), "TxtSaveTypeTxt_" id, GetLang(fixedSt), true, false, "", "", "", lw, cw)
        this._AddEditableComboRow(body, "TxtSaveRow_" id, GetLang("保存名"), "TxtSave_" id, saveOptions, sn, true, lw, cw)
    }

    _FillArrayBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        typeNames := GetLangArr(["创建", "克隆", "删除", "包含", "取值", "赋值", "插入", "追加", "移除", "移除最后", "反转", "长度"])
        saveTypes := GetLangArr(["变量", "数组"])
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
        fixedSt := this._ArrFixedSaveType(at)
        effSt := fixedSt != "" ? fixedSt : st
        showIdx := f.IsShowArgs && !f.OnlyArgsData
        showData := f.IsShowArgs && !f.OnlyArgsIndex
        argsNameList := (agt == "数组") ? GetArrayVariableNames() : GetGuiVarReferences("all")
        saveNameList := (effSt == "数组") ? GetArrayVariableNames() : GetGuiVarArr()
        this._AddComboRow(body, "ArrTypeRow_" id, "数组操作", "ArrTypeCmb_" id, typeNames, this._IndexInLangArr(typeNames, GetLang(at)), true, true, lw, cw)
        this._AddEditableComboRow(body, "ArrNameRow_" id, "数组", "ArrName_" id, GetArrayVariableNames(), an, true, lw, cw)
        this._AddCheckRow(body, "ArrIgnRow_" id, "ArrIgn_" id, GetLang("如果数组存在则不改变数据"), (ign == 1 || ign == "1") && f.ShowIgn, f.ShowIgn)
        this._AddFieldRow(body, "ArrInitRow_" id, "初始数据", "ArrInit_" id, initTxt, f.IsCreate, true, "", "", "", lw, cw)
        useSubArray := mi != 0 && mi != ""
        row := body.Add("Grid").Name("ArrMainRow_" id).Margin("0,5,0,0")
            .Visibility(f.IsShowMainIndex ? "Visible" : "Collapsed")
        cmb := CmdEditorForm.SubArrayField(row, "ArrUseSub_" id, "ArrMain_" id, this._MGFontSize(12), useSubArray)
            .Width(cw).HorizontalAlignment("Left").Height(22).MinHeight(0).Padding(this._MGComboPadding())
            .MaxDropDownHeight(200).Foreground("{DynamicResource InputText}").IsTextSearchEnabled("False")
        items := VariableInputItems("count")
        for it in items
            CmdEditorForm.ComboItem(cmb, it)
        cmb.SetProp("Text", useSubArray ? GetVariableComboText(items, GetLang(mi)) : "1")
        this._AddEditableComboRow(body, "ArrArgsIdxRow_" id, "索引", "ArrArgsIdx_" id, VariableInputItems("count"), GetLang(ai), showIdx, lw, cw)
        this._AddComboRow(body, "ArrArgsTypeRow_" id, "数据", "ArrArgsTypeCmb_" id, argsTypes, this._IndexInLangArr(argsTypes, GetLang(agt)), showData, true, lw, cw)
        this._AddEditableComboRow(body, "ArrArgsNameRow_" id, "参数值", "ArrArgsName_" id, argsNameList, agn, showData, lw, cw)
        this._AddComboRow(body, "ArrSaveTypeRow_" id, "结果", "ArrSaveTypeCmb_" id, saveTypes, this._IndexInLangArr(saveTypes, GetLang(effSt)), f.IsShowResult, fixedSt == "", lw, cw)
        this._AddEditableComboRow(body, "ArrSaveRow_" id, "保存名", "ArrSave_" id, saveNameList, sn, f.IsShowResult, lw, cw)
    }

    _FillRmtBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        categories := this._RmtCategories()
        ; 获取当前指令和类别
        currentOp := GetLang(d.HasOwnProp("rmtOp") ? RmtCommandActionKey(d.rmtOp) : "启用鼠标")
        currentCategory := GetLang(d.HasOwnProp("rmtCategory") ? RmtCommandCategoryKey(d.rmtCategory) : "全部")
        ; 根据类别获取指令列表，如果当前指令不在列表中则使用全部
        ops := this._RmtCategoryOps(currentCategory, currentOp)
        if (!this._ArrayContains(ops, currentOp)) {
            ops := this._RmtCategoryOps(GetLang("全部"), currentOp)
            currentCategory := GetLang("全部")
        }
        ; 安全获取菜单索引（确保是有效数字）
        menuIdx := 1
        if (d.HasOwnProp("rmtMenuIdx") && d.rmtMenuIdx != "" && IsNumber(d.rmtMenuIdx)) {
            parsed := Integer(d.rmtMenuIdx)
            if (parsed > 0)
                menuIdx := parsed
        }
        menuItems := this._FormalMenuIndexItems()
        showMenu := currentOp == GetLang("显示轮盘")
        ; 类别下拉框
        this._AddRmtChoice(body, "RmtCatRow_" id, "指令类别", "RmtCatCmb_" id, categories, this._IndexInLangArr(categories, currentCategory), lw, cw)
        ; 指令下拉框
        this._AddRmtChoice(body, "RmtOpRow_" id, "操作方式", "RmtOpCmb_" id, ops, this._IndexInLangArr(ops, currentOp), lw, cw)
        ; 轮盘序号（仅显示轮盘时显示）
        this._AddComboRow(body, "RmtMenuRow_" id, "轮盘序号", "RmtMenuCmb_" id, menuItems, Max(0, menuIdx - 1), showMenu && menuItems.Length > 0, showMenu, lw, cw)
    }

    _FillBGMouseBody(id, d, body) {
        if (d.HasOwnProp("unifiedMouse") && d.unifiedMouse) {
            body.Add("TextBlock").Text(d.mouseSummary).TextWrapping("Wrap").Foreground("{DynamicResource TextMain}")
            return
        }
        lw := this._FormalLW(), cw := this._FormalCW()
        opTypes := GetLangArr(CmdEnumBgOperNames())
        mouseTypes := GetLangArr(CmdEnumBGMouseNames())
        ot := CmdEnumZh(d.HasOwnProp("bgOperateType") ? d.bgOperateType : "点击", CmdEnumBgOperNames())
        mt := CmdEnumZh(d.HasOwnProp("bgMouseType") ? d.bgMouseType : "左键", CmdEnumBGMouseNames())
        if (mt == "光标")
            ot := "移动"
        isScroll := mt == "滚轮"
        isDrag := !isScroll && mt != "光标" && ot == "A到B拖拽"
        showSpeed := !isScroll && (mt == "光标" || ot == "移动" || ot == "拖拽" || isDrag)
        showClickTime := !isScroll && mt != "光标" && (ot == "点击" || ot == "双击")
        tt := d.HasOwnProp("targetTitle") ? d.targetTitle : ""
        px := d.HasOwnProp("bgPosVarX") ? d.bgPosVarX : 100
        py := d.HasOwnProp("bgPosVarY") ? d.bgPosVarY : 100
        ctm := d.HasOwnProp("clickTime") ? d.clickTime : 50
        sv := d.HasOwnProp("scrollV") ? d.scrollV : 1
        sh := d.HasOwnProp("scrollH") ? d.scrollH : 0
        titleRow := body.Add("StackPanel").Name("BgmTitleRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        this._MakeWindowBindingCombo(titleRow, "BgmTitle_" id, tt, "130")
        titleRow.Add("Button").Name("BgmTitleEdit_" id).Content(GetLang("编辑")).FontSize(this._MGFontSize(11)).Height("20").Margin("4,0,0,0").Padding("8,0").Cursor("Hand")
        this._AddComboRow(body, "BgmMouseRow_" id, GetLang("鼠标对象"), "BgmMouseCmb_" id, mouseTypes, CmdEnumIndex(mt, CmdEnumBGMouseNames()), true, true, lw, cw)
        this._AddComboRow(body, "BgmOpRow_" id, GetLang("执行操作"), "BgmOpCmb_" id, opTypes, CmdEnumIndex(ot, CmdEnumBgOperNames()), !isScroll, !isScroll && mt != "光标", lw, cw)
        this._AddComboRow(body, "BgmModeRow_" id, GetLang("移动方式"), "BgmMode_" id, GetLangArr(["绝对移动", "相对移动"]), CmdEnumIndex(d.bgMoveMode, ["绝对移动", "相对移动"]), !isDrag, true, lw, cw)
        this._AddEditableComboRow(body, "BgmSpeedRow_" id, GetLang("移动速度"), "BgmSpeed_" id, VariableInputItems("scalar"), d.bgSpeed, showSpeed, lw, cw)
        this._AddFieldRow(body, "BgmTimeRow_" id, GetLang("点击时间"), "BgmTime_" id, ctm, showClickTime, true, "", "", "", lw, cw, , GetLang("从按下到松开的毫秒数。"))
        this._AddEditableComboRow(body, "BgmXRow_" id, GetLang("坐标X"), "BgmX_" id, VariableInputItems("customX"), px, true, lw, cw)
        this._AddEditableComboRow(body, "BgmYRow_" id, GetLang("坐标Y"), "BgmY_" id, VariableInputItems("customY"), py, true, lw, cw)
        this._AddEditableComboRow(body, "BgmEndXRow_" id, GetLang("终点坐标X"), "BgmEndX_" id, VariableInputItems("customX"), d.bgEndPosVarX, isDrag, lw, cw)
        this._AddEditableComboRow(body, "BgmEndYRow_" id, GetLang("终点坐标Y"), "BgmEndY_" id, VariableInputItems("customY"), d.bgEndPosVarY, isDrag, lw, cw)
        this._AddFieldRow(body, "BgmSVRow_" id, GetLang("垂直滚动"), "BgmSV_" id, sv, isScroll, true, "", "", "", lw, cw)
        this._AddFieldRow(body, "BgmSHRow_" id, GetLang("水平滚动"), "BgmSH_" id, sh, isScroll, true, "", "", "", lw, cw)
    }

    _FillBGKeyBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        typeNames := GetLangArr(this._KeyActionNames())
        tt := CmdEnumKeyAct(d.HasOwnProp("bgKeyType") ? d.bgKeyType : "按下")
        fs := d.HasOwnProp("frontStr") ? d.frontStr : ""
        keyStr := d.HasOwnProp("bgKeyStr") ? d.bgKeyStr : ""
        ctm := d.HasOwnProp("clickTime") ? d.clickTime : 100
        cc := d.HasOwnProp("clickCount") ? d.clickCount : 1
        ci := d.HasOwnProp("clickInterval") ? d.clickInterval : 100
        isClick := tt == "点击"
        body.Add("TextBlock").Name("BgkKeys_" id).Text(keyStr).Foreground("{DynamicResource EditText}").FontWeight("Bold").FontSize(this._MGFontSize(13)).TextWrapping("Wrap")
        frontRow := body.Add("DockPanel").Name("BgkFrontRow_" id).Margin("0,5,0,0")
        CmdEditorForm.Label(frontRow, "目标窗口").DockPanel_Dock("Left").Width(lw)
        frontRow.Add("Button").Name("BgkFrontEdit_" id).Content(GetLang("编辑")).DockPanel_Dock("Right")
            .FontSize(this._MGFontSize(11)).Height("20").Margin("4,0,0,0").Padding("8,0").Cursor("Hand")
        this._MakeWindowBindingCombo(frontRow, "BgkFront_" id, fs, "Auto")
        this._AddComboRow(body, "BgkTypeRow_" id, GetLang("按键操作"), "BgkTypeCmb_" id, typeNames, this._KeyActionIndex(tt), true, true, lw, cw)
        this._AddFieldRow(body, "BgkTimeRow_" id, GetLang("点击时长"), "BgkTime_" id, ctm, isClick, true, "", "", "", lw, cw, , GetLang("从按下到松开的毫秒数。"))
        this._AddFieldRow(body, "BgkCountRow_" id, GetLang("点击次数"), "BgkCount_" id, cc, isClick, true, "", "", "", lw, cw)
        this._AddFieldRow(body, "BgkInterRow_" id, GetLang("每次间隔"), "BgkInter_" id, ci, isClick, true, "", "", "", lw, cw, , GetLang("两次操作之间等待的毫秒数。"))
    }

    ; 与 WindowManageGui.ActionTypeArr 一致
    _FormalWindowManageActions(id) {
        return WindowCommandActions(GetLangKey(this._FormalDFromId(id).type))
    }

    _FillWindowManageBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        varList := GetGuiVarArr()
        actions := this._FormalWindowManageActions(id)
        at := d.HasOwnProp("wmActionType") ? d.wmActionType : "激活窗口"
        sv := d.HasOwnProp("wmSearchValue") ? d.wmSearchValue : ""
        atKey := GetLangKey(at)
        isMove := atKey == "移动窗口" || atKey == "相对移动" || atKey == "位置和宽高"
        isSize := atKey == "调整宽高" || atKey == "位置和宽高"
        isTitle := atKey == "修改标题"
        isTrans := atKey == "修改透明度"
        this._AddComboRow(body, "WmActRow_" id, GetLang("操作"), "WmActCmb_" id, actions, this._IndexInLangArr(actions, GetLang(WindowActionGroup(atKey))), true, true, lw, cw)
        modes := WindowGroupModes(WindowActionGroup(atKey))
        this._AddComboRow(body, "WmModeRow_" id, GetLang("模式"), "WmModeCmb_" id, modes, WindowModeIndex(atKey), modes.Length > 0, true, lw, cw)
        winRow := body.Add("StackPanel").Name("WmWinRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        this._MakeWindowBindingCombo(winRow, "WmWin_" id, sv, "130")
        this._ApplyActionBtnStyle(winRow.Add("Button").Name("WmWinEdit_" id).Content(GetLang("编辑")).Width("40").Height("20").FontSize(this._MGFontSize(11)).Padding("0").Margin("4,0,0,0").VerticalAlignment("Center").Cursor("Hand").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderThickness("1").BorderBrush("{DynamicResource ActionStroke}"))
        this._AddCheckRow(body, "WmCloseProcessRow_" id, "WmCloseProcess_" id, GetLang("关闭进程"), d.HasOwnProp("wmCloseProcess") ? d.wmCloseProcess : 0, atKey == "关闭窗口")
        this._AddEditableComboRow(body, "WmXRow_" id, GetLang(atKey == "相对移动" ? "偏移X" : "坐标X"), "WmX_" id, atKey == "相对移动" ? VariableInputItems("scalar") : VariableInputItems("x"), GetLang(d.HasOwnProp("wmPosX") ? d.wmPosX : 0), isMove, lw, cw, "WmXLabel_" id)
        this._AddEditableComboRow(body, "WmYRow_" id, GetLang(atKey == "相对移动" ? "偏移Y" : "坐标Y"), "WmY_" id, atKey == "相对移动" ? VariableInputItems("scalar") : VariableInputItems("y"), GetLang(d.HasOwnProp("wmPosY") ? d.wmPosY : 0), isMove, lw, cw, "WmYLabel_" id)
        this._AddEditableComboRow(body, "WmWRow_" id, GetLang("宽度"), "WmW_" id, VariableInputItems("scalar"), d.HasOwnProp("wmWidth") ? d.wmWidth : 0, isSize, lw, cw)
        this._AddEditableComboRow(body, "WmHRow_" id, GetLang("高度"), "WmH_" id, VariableInputItems("scalar"), d.HasOwnProp("wmHeight") ? d.wmHeight : 0, isSize, lw, cw)
        body.Add("TextBlock").Name("WmHint_" id).Text(GetLang(WindowEditorHint(atKey))).TextWrapping("Wrap").Margin("0,6,0,4").Opacity(0.75).FontSize(this._MGFontSize(11))
        fields := WindowInfoFields(atKey)
        Loop 7 {
            prop := "wmResultVar" A_Index
            label := A_Index <= fields.Length ? GetLang(fields[A_Index]) : (A_Index == 6 ? GetLang("可见度") : "")
            this._AddEditableComboRow(body, "WmResultRow" A_Index "_" id, label, "WmResult" A_Index "_" id, atKey == "匹配窗口列表" ? GetArrayVariableNames() : varList,
                d.HasOwnProp(prop) ? d.%prop% : WindowResultDefaultName(d.HasOwnProp("wmActionType") ? d.wmActionType : "激活窗口", A_Index), A_Index <= fields.Length, lw, cw, "WmResultLabel" A_Index "_" id, GetLang(WindowInfoFieldTip(atKey, A_Index)))
        }
        this._AddEditableComboRow(body, "WmTitleRow_" id, GetLang("新标题"), "WmTitle_" id, GetGuiVarReferences("text"), TranslateBuiltinVarReferences(d.HasOwnProp("wmNewTitle") ? d.wmNewTitle : "", true), isTitle, lw, cw)
        this._AddEditableComboRow(body, "WmTransRow_" id, GetLang("可见度"), "WmTrans_" id, VariableInputItems("scalar"), d.HasOwnProp("wmTransparency") ? d.wmTransparency : "80", isTrans, lw, cw)
    }

    _FillKeyCheckBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        checkTypes := this._KeyCheckTypeArr(d)
        stateTypes := GetLangArr(["物理状态", "逻辑状态"])
        ct := d.HasOwnProp("kcCheckType") ? d.kcCheckType : "同时按下"
        st := d.HasOwnProp("kcStateType") ? d.kcStateType : "物理状态"
        vn := d.HasOwnProp("kcVarName") ? d.kcVarName : ""
        keyStr := d.HasOwnProp("kcKeyStr") ? d.kcKeyStr : ""
        body.Add("TextBlock").Name("KcKeys_" id).Text(keyStr).Foreground("{DynamicResource EditText}").FontWeight("Bold").FontSize(this._MGFontSize(13)).TextWrapping("Wrap")
        this._AddComboRow(body, "KcCheckRow_" id, GetLang("检测方式"), "KcCheckCmb_" id, checkTypes, CmdEnumIndex(ct, this._KeyCheckIsAnalog(d) ? CmdEnumJoyAnalogNames() : CmdEnumKeyCheckNames()), true, true, lw, cw)
        this._AddComboRow(body, "KcStateRow_" id, GetLang("状态模式"), "KcStateCmb_" id, stateTypes, CmdEnumIndex(st, CmdEnumStateNames()), true, true, lw, cw)
        this._AddEditableComboRow(body, "KcVarRow_" id, GetLang("变量"), "KcVar_" id, GetGuiVarArr(), vn, true, lw, cw)
    }

    _KeyCheckIsAnalog(d) {
        if (d.type != GetLang("手柄检测"))
            return false
        ks := d.HasOwnProp("kcKeyStr") ? d.kcKeyStr : ""
        return InStr(ks, "JoyAxis") || RegExMatch(ks, "(LX|LY|RX|RY|LT|RT):-?[0-9]+")
    }

    _KeyCheckTypeArr(d) {
        if (this._KeyCheckIsAnalog(d))
            return GetLangArr(["大于设定值", "大于等于", "等于设定值", "小于等于", "小于设定值"])
        return GetLangArr(["同时按下", "有一个按下"])
    }

    _FillScreenShotBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        varList := GetGuiVarArr()
        varList.InsertAt(1, GetLang("运行时剪切板"))
        typeNames := GetLangArr(CmdEnumShotNames())
        st := CmdEnumZh(d.HasOwnProp("ssType") ? d.ssType : "屏幕抓图", CmdEnumShotNames())
        isWin := st == "窗口抓图"
        nt := CmdEnumNameType(d.HasOwnProp("ssNameType") ? d.ssNameType : "固定名称")
        wi := d.HasOwnProp("ssWinInfo") ? d.ssWinInfo : ""
        rn := d.HasOwnProp("ssResultSaveName") ? d.ssResultSaveName : "ImgPath"
        if (GetBuiltinVarName(rn) == "运行时剪切板")
            rn := GetLang("运行时剪切板")
        this._AddComboRow(body, "SsTypeRow_" id, GetLang("类型"), "SsTypeCmb_" id, typeNames, CmdEnumIndex(st, CmdEnumShotNames()), true, true, lw, cw, "SsTypeLabel_" id, st == "自定义截图" ? GetLang("该类型只进入截图状态，需要运行时手动框选范围。") : "")
        winRow := body.Add("StackPanel").Name("SsWinRow_" id).Orientation("Horizontal").Margin("0,5,0,0")
        if (!isWin)
            winRow.Visibility("Collapsed")
        this._MakeWindowBindingCombo(winRow, "SsWin_" id, wi, "130")
        winRow.Add("Button").Name("SsWinEdit_" id).Content(GetLang("编辑")).FontSize(this._MGFontSize(11)).Height("20").Margin("4,0,0,0").Padding("8,0").Cursor("Hand")
        this._AddEditableComboRow(body, "SsSXRow_" id, GetLang("起始X"), "SsSX_" id, GetGuiVarReferences(isWin ? "customX" : "x"), TranslateBuiltinVarReferences(d.HasOwnProp("ssStartX") ? d.ssStartX : 0, true), st != "自定义截图", lw, cw)
        this._AddEditableComboRow(body, "SsSYRow_" id, GetLang("起始Y"), "SsSY_" id, GetGuiVarReferences(isWin ? "customY" : "y"), TranslateBuiltinVarReferences(d.HasOwnProp("ssStartY") ? d.ssStartY : 0, true), st != "自定义截图", lw, cw)
        this._AddEditableComboRow(body, "SsEXRow_" id, GetLang("终止X"), "SsEX_" id, GetGuiVarReferences(isWin ? "customX" : "x"), TranslateBuiltinVarReferences(d.HasOwnProp("ssEndX") ? d.ssEndX : A_ScreenWidth, true), st != "自定义截图", lw, cw)
        this._AddEditableComboRow(body, "SsEYRow_" id, GetLang("终止Y"), "SsEY_" id, GetGuiVarReferences(isWin ? "customY" : "y"), TranslateBuiltinVarReferences(d.HasOwnProp("ssEndY") ? d.ssEndY : A_ScreenHeight, true), st != "自定义截图", lw, cw)
        this._AddComboRow(body, "SsNameRow_" id, GetLang("命名方式"), "SsNameCmb_" id, GetLangArr(["固定", "序号自增"]), nt == "固定名称" ? 0 : 1, true, true, lw, cw)
        this._AddEditableComboRow(body, "SsResNameRow_" id, GetLang("结果变量"), "SsResName_" id, varList, rn, true, lw, cw, "SsResultLabel_" id, GetLang("填写变量名保存图片路径，选择运行时剪切板复制图片，留空只保存文件。"))
    }

    _LoopCondiTypes() {
        return GetLangArr(["无", "继续条件", "退出条件"])
    }

    _LoopLogicTypes() {
        return GetLangArr(["且", "或"])
    }

    _LoopCmpTypes() {
        return GetCompareTypeLangArr()
    }

    _IfLogicTypes() {
        return this._LoopLogicTypes()
    }

    _IfCmpTypes() {
        return this._LoopCmpTypes()
    }

    ; 如果节点：逻辑关系 + 条件1~4（分割线分隔、标准宽）+ 结果保存；收起态为条件摘要 + 内嵌真/假分支
    _FillIfCondiCard(body, id, slot, d, showCard) {
        lw := this._FormalLW(), cw := this._FormalCW()
        p := "IfC" slot
        on := (slot == 1) ? true : (d.HasOwnProp("ifTog" slot) && (d["ifTog" slot] == 1 || d["ifTog" slot] == "1"))
        if (slot == 1 && d.HasOwnProp("ifTog1"))
            on := d["ifTog1"] == 1 || d["ifTog1"] == "1"
        nm := d.HasOwnProp("ifName" slot) ? d["ifName" slot] : "{Value" slot "}"
        cmp := d.HasOwnProp("ifCmp" slot) ? d["ifCmp" slot] : 1
        vr := d.HasOwnProp("ifVar" slot) ? d["ifVar" slot] : "{Target" slot "}"
        cmpTypes := this._IfCmpTypes()
        showRow := showCard && on
        showVal := showRow && !IsCompareExistVar(cmp)
        block := body.Add("StackPanel").Name(p "TogRow_" id).Margin("0,2,0,0")
        if (!showCard)
            block.Visibility("Collapsed")
        block.Add("Border").Name(p "Sep_" id).Height("1").Margin("0,6,0,4").BorderThickness("0").Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        this._AddCheckRow(block, p "TogChkRow_" id, p "Tog_" id, GetLang("条件") slot, on, true)
        this._AddEditableComboRow(block, p "NameRow_" id, GetLang("变量"), p "Name_" id, GetCompareGuiVarArr(cmp), TranslateBuiltinVarReferences(nm, true), showRow, lw, cw)
        this._AddComboRow(block, p "CmpRow_" id, GetLang("比较"), p "Cmp_" id, cmpTypes, CompareTypeToComboIndex(cmp), showRow, true, lw, cw)
        this._AddEditableComboRow(block, p "VarRow_" id, GetLang("值"), p "Var_" id, GetCompareGuiVarArr(cmp), TranslateBuiltinVarReferences(vr, true), showVal, lw, cw)
    }

    ; 如果条件收起态简要：{on, text}
    _IfCondiSummaryRow(data, slot) {
        res := {on: false, text: ""}
        if (data == "" || slot > data.ToggleArr.Length)
            return res
        tog := data.ToggleArr[slot]
        if (!tog)
            return res
        res.on := true
        ct := data.CompareTypeArr[slot]
        cmpStr := GetCompareTypeName(ct)
        nm := GetLang(data.NameArr[slot])
        res.text := (!IsCompareExistVar(ct)) ? nm " " cmpStr " " GetLang(data.VariableArr[slot]) : nm " " cmpStr
        return res
    }

    _FillIfCondiSummary(id, box) {
        fg := "{DynamicResource TextMain}"
        data := this._SearchData(id)
        anyOn := false
        loop 4 {
            slot := A_Index
            ci := this._IfCondiSummaryRow(data, slot)
            if (ci.on)
                anyOn := true
            row := box.Add("StackPanel").Name("IfSumCondiRow_" slot "_" id).Orientation("Horizontal").Margin("0,3,0,0")
            if (!ci.on)
                row.Visibility("Collapsed")
            row.Add("Ellipse").Width("7").Height("7").Fill("{DynamicResource GraphConnSel}").Margin("0,0,6,0").VerticalAlignment("Center")
            row.Add("TextBlock").Name("IfSumCondiTxt_" slot "_" id).Text(ci.text).Foreground(fg).FontSize(this._MGFontSize(11)).VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        }
        emptyTb := box.Add("TextBlock").Name("IfSumEmpty_" id).Text(GetLang("未启用任何条件")).Foreground(fg).FontSize(this._MGFontSize(11)).Margin("0,3,0,0")
        if (anyOn)
            emptyTb.Visibility("Collapsed")
    }

    ; 收起态：内嵌真/假分支指令列表
    _FillIfInlineBranches(parent, id, folded) {
        fg := "{DynamicResource TextMain}"
        box := parent.Add("StackPanel").Name("IfInlineBranch_" id).Margin("0,2,0,0")
        box.Visibility(folded ? "Visible" : "Collapsed")
        for isTrue in [true, false] {
            tag := isTrue ? "T" : "F"
            box.Add("Border").Height("1").Margin("0,6,0,4").BorderThickness("0").Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
            head := box.Add("StackPanel").Orientation("Horizontal")
            head.Add("Ellipse").Width("8").Height("8").Fill(isTrue ? "#4CAF50" : "#E53935").Margin("0,0,6,0").VerticalAlignment("Center")
            head.Add("TextBlock").Text(this._BranchTitleFor(id, isTrue)).Foreground(fg).FontSize(this._MGFontSize(12)).FontWeight("Bold")
            cmds := this._BranchGraphCmds(this._BranchStartSerial(id, isTrue))
            this._FillLoopChips(box, "IfInline" tag "Chips_" id, "IfInline" tag "Expand_" id, "IfInline" tag "_" id, cmds)
        }
    }

    ; 展开/收起如果节点内嵌分支指令列表
    _OnIfInlineChipsToggle(id, isTrue, *) {
        if (this.ui == "")
            return
        tag := isTrue ? "T" : "F"
        key := "IfInline" tag "_" id
        panelName := "IfInline" tag "Chips_" id
        btnName := "IfInline" tag "Expand_" id
        nv := !(this._loopChipsExpanded.Has(key) && this._loopChipsExpanded[key])
        this._loopChipsExpanded[key] := nv
        cmds := this._BranchGraphCmds(this._BranchStartSerial(id, isTrue))
        this._RebuildLoopChips(panelName, cmds, nv)
        this.ui.Update(btnName, "Content", nv ? GetLang("收起") : (GetLang("展开") " (" cmds.Length ")"))
    }

    ; 运行时刷新如果节点收起态条件摘要
    _RefreshIfSummary(id) {
        if (this.ui == "")
            return
        data := this._SearchData(id)
        anyOn := false
        loop 4 {
            slot := A_Index
            ci := this._IfCondiSummaryRow(data, slot)
            if (ci.on)
                anyOn := true
            this.ui.Update("IfSumCondiRow_" slot "_" id, "Visibility", ci.on ? "Visible" : "Collapsed")
            this.ui.Update("IfSumCondiTxt_" slot "_" id, "Text", ci.text)
        }
        this.ui.Update("IfSumEmpty_" id, "Visibility", anyOn ? "Collapsed" : "Visible")
    }

    ; 运行时刷新如果节点收起态内嵌真/假分支
    _RefreshIfInlineBranches(id) {
        if (this.ui == "")
            return
        for isTrue in [true, false] {
            tag := isTrue ? "T" : "F"
            key := "IfInline" tag "_" id
            cmds := this._BranchGraphCmds(this._BranchStartSerial(id, isTrue))
            expanded := this._loopChipsExpanded.Has(key) && this._loopChipsExpanded[key]
            this._RebuildLoopChips("IfInline" tag "Chips_" id, cmds, expanded)
            this.ui.Update("IfInline" tag "Expand_" id, "Visibility", cmds.Length > this._LoopPreviewCount() ? "Visible" : "Collapsed")
            this.ui.Update("IfInline" tag "Expand_" id, "Content", expanded ? GetLang("收起") : (GetLang("展开") " (" cmds.Length ")"))
        }
    }

    _FillIfBody(id, d, body) {
        lw := this._FormalLW(), cw := this._FormalCW()
        folded := this._NodeFolded(id)
        logicTypes := this._IfLogicTypes()
        logicType := d.HasOwnProp("logicType") ? d.logicType : 1
        saveOn := d.HasOwnProp("saveToggle") && (d.saveToggle == 1 || d.saveToggle == "1")
        saveName := d.HasOwnProp("saveName") ? d.saveName : GetLang("结果")
        trueVal := d.HasOwnProp("trueValue") ? d.trueValue : 1
        falseVal := d.HasOwnProp("falseValue") ? d.falseValue : 0
        ; 逻辑关系始终可编辑（与循环次数类似）
        this._AddComboRow(body, "IfLogicRow_" id, GetLang("逻辑关系"), "IfLogicCmb_" id, logicTypes, CmdEnumIndex(logicType, CmdEnumLogicNames()), true, true, lw, cw)

        ; ---- 展开：完整条件 + 结果保存 ----
        fullBox := body.Add("StackPanel").Name("IfFullBox_" id)
        fullBox.Visibility(folded ? "Collapsed" : "Visible")
        prevOn := true
        loop 4 {
            slot := A_Index
            chainVis := (slot == 1) ? true : prevOn
            this._FillIfCondiCard(fullBox, id, slot, d, chainVis)
            on := (slot == 1) ? true : (d.HasOwnProp("ifTog" slot) && (d["ifTog" slot] == 1 || d["ifTog" slot] == "1"))
            if (slot == 1 && d.HasOwnProp("ifTog1"))
                on := d["ifTog1"] == 1 || d["ifTog1"] == "1"
            prevOn := chainVis && on
        }
        this._AddCheckRow(fullBox, "IfSaveTogRow_" id, "IfSaveTog_" id, GetLang("结果保存"), saveOn, true)
        this._AddEditableComboRow(fullBox, "IfSaveNameRow_" id, GetLang("变量名"), "IfSaveName_" id, GetGuiVarArr(), GetLang(saveName), saveOn, lw, cw)
        this._AddFieldRow(fullBox, "IfTrueValRow_" id, GetLang("真值"), "IfTrueVal_" id, trueVal, saveOn, true, "", "", "", lw, cw)
        this._AddFieldRow(fullBox, "IfFalseValRow_" id, GetLang("假值"), "IfFalseVal_" id, falseVal, saveOn, true, "", "", "", lw, cw)

        ; ---- 收起：条件圆点摘要 ----
        sumBox := body.Add("StackPanel").Name("IfSumBox_" id)
        sumBox.Visibility(folded ? "Visible" : "Collapsed")
        this._FillIfCondiSummary(id, sumBox)

        ; ---- 收起：内嵌真/假分支 ----
        this._FillIfInlineBranches(body, id, folded)
    }

    ; 循环体命令显示串数组（用于内联小卡片展示）。
    ; 循环体可能保存两种形式：①图形开始节点序列码（嵌套图，复用 _BranchGraphCmds 遍历）②线性宏串。
    _LoopBodyCmds(d) {
        body := d.HasOwnProp("loopBody") ? d.loopBody : ""
        if (body == "")
            return []
        SplitSerialTextAndNumbers(body, &t, &n)
        if (t == GetLangKey("图形开始节点") && n != "")
            return this._BranchGraphCmds(body)
        result := []
        for cmd in SplitMacro(GetLangMacro(body, 1)) {
            if (cmd != "")
                result.Push(cmd)
        }
        return result
    }

    ; 循环体卡片预览的最大条数（超出则提供展开/收起按钮，与搜索分支节点一致）。
    _LoopPreviewCount() {
        return 5
    }

    ; 循环体指令行 XAML（与分支共用斑马纹样式）。
    _LoopChipXaml(text, idx := 1) {
        return this._CmdChipXaml(text, idx)
    }

    ; 构建循环体指令列表 + 展开/收起按钮（内联体与外置体共用；样式与分支统一）。
    ;   parent：承载容器；panelName：列表命名；btnName：按钮命名；key：展开态键；cmds：指令串数组。
    ;   panelMargin：默认 -10 抵消节点 body 左边距；组框内嵌时传 "0" 以免顶破左右内边距。
    _FillLoopChips(parent, panelName, btnName, key, cmds, panelMargin := "-10,0,0,0") {
        expanded := this._loopChipsExpanded.Has(key) && this._loopChipsExpanded[key]
        panel := parent.Add("StackPanel").Name(panelName).Margin(panelMargin)
        if (cmds.Length == 0) {
            emptyMg := (panelMargin = "-10,0,0,0") ? "10,0,0,0" : "0"
            panel.Add("TextBlock").Text("（" GetLang("空") "）").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(11)).Margin(emptyMg)
        } else {
            shown := expanded ? cmds.Length : Min(cmds.Length, this._LoopPreviewCount())
            Loop shown
                this._AddCmdChip(panel, "· " cmds[A_Index], A_Index)
        }
        btn := parent.Add("Button").Name(btnName).Content(expanded ? GetLang("收起") : (GetLang("展开") " (" cmds.Length ")")).FontSize(this._MGFontSize(10)).Height("20").Margin("0,4,0,0").Padding("6,0").HorizontalAlignment("Left")
        if (cmds.Length <= this._LoopPreviewCount())
            btn.Visibility("Collapsed")
    }

    ; 运行时按展开态重建循环体指令列表（清空后重注入）。
    _RebuildLoopChips(panelName, cmds, expanded) {
        this.ui.Update(panelName, "ClearItems", "")
        if (cmds.Length == 0) {
            this.ui.Update(panelName, "AddXamlItem", this._CmdChipEmptyXaml())
            return
        }
        shown := expanded ? cmds.Length : Min(cmds.Length, this._LoopPreviewCount())
        Loop shown
            this.ui.Update(panelName, "AddXamlItem", this._CmdChipXaml("· " cmds[A_Index], A_Index))
    }

    ; 展开/收起循环体指令卡片（内联体与外置体共用按钮回调）。loopId 用于取最新循环体指令。
    _OnLoopChipsToggle(key, panelName, btnName, loopId, *) {
        if (this.ui == "")
            return
        nv := !(this._loopChipsExpanded.Has(key) && this._loopChipsExpanded[key])
        this._loopChipsExpanded[key] := nv
        cmds := this._LoopBodyCmds(this._FormalDFromId(loopId))
        this._RebuildLoopChips(panelName, cmds, nv)
        this.ui.Update(btnName, "Content", nv ? GetLang("收起") : (GetLang("展开") " (" cmds.Length ")"))
    }

    ; 运行时刷新内联循环体卡片 + 展开按钮 + 计数徽标。
    _RefreshLoopChips(id) {
        if (this.ui == "")
            return
        cmds := this._LoopBodyCmds(this._FormalDFromId(id))
        expanded := this._loopChipsExpanded.Has(id) && this._loopChipsExpanded[id]
        this._RebuildLoopChips("LoopChipsPanel_" id, cmds, expanded)
        this.ui.Update("LoopChipsExpand_" id, "Visibility", cmds.Length > this._LoopPreviewCount() ? "Visible" : "Collapsed")
        this.ui.Update("LoopChipsExpand_" id, "Content", expanded ? GetLang("收起") : (GetLang("展开") " (" cmds.Length ")"))
        this.ui.Update("LoopBodyCount_" id, "Text", this._LoopBodyBadge(cmds.Length))
    }

    ; 循环体徽标文本（数量已由下方展开按钮提示，此处不再显示计数）。
    _LoopBodyBadge(count) {
        return GetLang("循环体")
    }

    ; 循环次数行文本（无限时友好显示）。
    _LoopCountText(d) {
        lc := d.HasOwnProp("loopCount") ? d.loopCount : 10
        return (lc == -1 || lc == "-1") ? GetLang("无限") : lc
    }

    ; 单个条件行卡片：开关 + 变量名 + 比较类型 + 比较值（变量存在时隐藏值）。
    _FillLoopCondiCard(body, id, slot, d, showCard) {
        ; 条件内下拉与间隔/循环主行一致：标准 Formal 宽(80/96)；用分隔线代替组框，不挤占左右区域
        lw := this._FormalLW(), cw := this._FormalCW()
        p := "LoopC" slot
        on := d.HasOwnProp("loopTog" slot) && (d["loopTog" slot] == 1 || d["loopTog" slot] == "1")
        nm := d.HasOwnProp("loopName" slot) ? d["loopName" slot] : "{Value" slot "}"
        cmp := d.HasOwnProp("loopCmp" slot) ? d["loopCmp" slot] : 1
        vr := d.HasOwnProp("loopVar" slot) ? d["loopVar" slot] : "{Target" slot "}"
        cmpTypes := this._LoopCmpTypes()
        showRow := showCard && on
        showVal := showRow && !IsCompareExistVar(cmp)
        block := body.Add("StackPanel").Name(p "TogRow_" id).Margin("0,2,0,0")
        if (!showCard)
            block.Visibility("Collapsed")
        ; 顶部分隔线：与上方字段 / 上一条件分割
        block.Add("Border").Name(p "Sep_" id).Height("1").Margin("0,6,0,4").BorderThickness("0").Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        this._AddCheckRow(block, p "TogChkRow_" id, p "Tog_" id, GetLang("条件") slot, on, true)
        this._AddEditableComboRow(block, p "NameRow_" id, GetLang("变量"), p "Name_" id, GetCompareGuiVarArr(cmp), TranslateBuiltinVarReferences(nm, true), showRow, lw, cw)
        this._AddComboRow(block, p "CmpRow_" id, GetLang("比较"), p "Cmp_" id, cmpTypes, CompareTypeToComboIndex(cmp), showRow, true, lw, cw)
        this._AddEditableComboRow(block, p "VarRow_" id, GetLang("值"), p "Var_" id, GetCompareGuiVarArr(cmp), TranslateBuiltinVarReferences(vr, true), showVal, lw, cw)
    }

    ; 循环节点收起态摘要信息：循环次数 / 循环条件类型 / 逻辑关系。
    _LoopSummaryInfo(id) {
        info := {count: "", condiName: "", logicName: "", showLogic: false}
        data := this._SearchData(id)
        if (data == "")
            return info
        info.count := (data.LoopCount == -1 || data.LoopCount == "-1") ? GetLang("无限") : data.LoopCount
        ct := CmdEnumZh(data.CondiType, CmdEnumCondiNames())
        info.condiName := GetLang(ct)
        if (ct != "无") {
            n := 0
            loop data.ToggleArr.Length
                if (data.ToggleArr[A_Index])
                    n++
            info.logicName := GetLang(CmdEnumLogic(data.LogicType))
            info.showLogic := n >= 2
        }
        return info
    }

    ; 单个条件的收起态简要：{on, text}。on=条件类型非「无」且该条件已启用。
    _LoopCondiSummaryRow(data, slot) {
        res := {on: false, text: ""}
        if (data == "" || CmdEnumZh(data.CondiType, CmdEnumCondiNames()) == "无" || slot > data.ToggleArr.Length || !data.ToggleArr[slot])
            return res
        res.on := true
        ct := data.CompareTypeArr[slot]
        cmpStr := GetCompareTypeName(ct)
        nm := GetLang(data.NameArr[slot])
        res.text := (!IsCompareExistVar(ct)) ? nm " " cmpStr " " GetLang(data.VariableArr[slot]) : nm " " cmpStr
        return res
    }

    ; 收起态条件摘要：逻辑关系(多条件时) + 条件1~4 圆点行（次数/循环条件下拉仍保留在上方）。
    _FillLoopCondiSumRows(id, box) {
        info := this._LoopSummaryInfo(id)
        fg := "{DynamicResource TextMain}", fs := this._MGFontSize(12)
        lRow := box.Add("TextBlock").Name("LoopSumLogic_" id).Text(GetLang("逻辑关系") "：" info.logicName).Foreground(fg).FontSize(fs).Margin("0,3,0,0").TextWrapping("Wrap")
        if (!info.showLogic)
            lRow.Visibility("Collapsed")
        data := this._SearchData(id)
        loop 4 {
            slot := A_Index
            ci := this._LoopCondiSummaryRow(data, slot)
            row := box.Add("StackPanel").Name("LoopSumCondiRow_" slot "_" id).Orientation("Horizontal").Margin("0,3,0,0")
            if (!ci.on)
                row.Visibility("Collapsed")
            row.Add("Ellipse").Width("7").Height("7").Fill("{DynamicResource GraphConnSel}").Margin("0,0,6,0").VerticalAlignment("Center")
            row.Add("TextBlock").Name("LoopSumCondiTxt_" slot "_" id).Text(ci.text).Foreground(fg).FontSize(this._MGFontSize(11)).VerticalAlignment("Center").TextTrimming("CharacterEllipsis")
        }
    }

    ; 循环节点主体：
    ;   展开：次数/条件/逻辑/条件卡 + 外置循环体；
    ;   收起：次数/条件下拉保留，条件简化为圆点摘要 + 内置循环体列表。
    _FillLoopBody(id, d, body) {
        ; 与间隔节点一致：标准 Formal 标签/下拉宽(80/96)
        lw := this._FormalLW(), cw := this._FormalCW()
        folded := this._NodeFolded(id)          ; 收起态
        condiTypes := this._LoopCondiTypes()
        logicTypes := this._LoopLogicTypes()
        condiType := d.HasOwnProp("condiType") ? d.condiType : 1
        logicType := d.HasOwnProp("logicType") ? d.logicType : 1
        showCondi := CmdEnumZh(condiType, CmdEnumCondiNames()) != "无"
        cmds := this._LoopBodyCmds(d)

        countItems := VariableInputItems("count")
        countItems.Push(GetLang("无限"))
        this._AddEditableComboRow(body, "LoopCountRow_" id, GetLang("循环次数"), "LoopCount_" id, countItems, GetLang(this._LoopCountText(d)), true, lw, cw)
        this._AddComboRow(body, "LoopCondiRow_" id, GetLang("循环条件"), "LoopCondiCmb_" id, condiTypes, CmdEnumIndex(condiType, CmdEnumCondiNames()), true, true, lw, cw)
        ; 展开态完整条件；收起时隐藏，改用下方摘要
        this._AddComboRow(body, "LoopLogicRow_" id, GetLang("逻辑关系"), "LoopLogicCmb_" id, logicTypes, CmdEnumIndex(logicType, CmdEnumLogicNames()), showCondi && !folded, true, lw, cw)
        prevOn := true
        loop 4 {
            slot := A_Index
            chainVis := (slot == 1) ? true : prevOn
            this._FillLoopCondiCard(body, id, slot, d, showCondi && !folded && chainVis)
            on := d.HasOwnProp("loopTog" slot) && (d["loopTog" slot] == 1 || d["loopTog" slot] == "1")
            prevOn := chainVis && on
        }
        ; ---- 收起态：条件圆点摘要 ----
        sumBox := body.Add("StackPanel").Name("LoopCondiSumBox_" id).Margin("0,2,0,0")
        sumBox.Visibility((folded && showCondi) ? "Visible" : "Collapsed")
        this._FillLoopCondiSumRows(id, sumBox)
        ; ---- 收起态：内置循环体（分割线分隔）----
        inlineBox := body.Add("StackPanel").Name("LoopInlineBody_" id).Margin("0,2,0,0")
        inlineBox.Visibility(folded ? "Visible" : "Collapsed")
        inlineBox.Add("Border").Height("1").Margin("0,6,0,6").BorderThickness("0").Background("{DynamicResource ControlBorder}").IsHitTestVisible("False")
        head := inlineBox.Add("StackPanel").Orientation("Horizontal")
        head.Add("TextBlock").Text("↻ ").Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(14))
        head.Add("TextBlock").Name("LoopBodyCount_" id).Text(this._LoopBodyBadge(cmds.Length)).Foreground("{DynamicResource TextMain}").FontSize(this._MGFontSize(12))
        this._FillLoopChips(inlineBox, "LoopChipsPanel_" id, "LoopChipsExpand_" id, id, cmds)
        ; 垫高：回环下端口(Y=146)落在节点内；始终创建以便条件切换时显隐
        pad := body.Add("Border").Name("LoopPortPad_" id).Height("48").BorderThickness("0").Background("Transparent").IsHitTestVisible("False")
        if (showCondi || folded)
            pad.Visibility("Collapsed")
    }

    _IndexInLangArr(arr, target) {
        target := GetVariableComboText(arr, target)
        loop arr.Length {
            if (arr[A_Index] == target)
                return A_Index - 1
        }
        return 0
    }

    _RegisterFormalNodeEvents(id, d, runtime := false) {
        t := d.type
        if (t == GetLang("宏操作")) {
            this._FormalTrackCombo(id, "SubGroupCmb", this._OnFormalSubMacro.Bind(this, id, "Group"), runtime)
            this._FormalTrackCombo(id, "SubTypeCmb", this._OnFormalSubMacro.Bind(this, id, "Type"), runtime)
            this._FormalTrackCombo(id, "SubCallCmb", this._OnFormalSubMacro.Bind(this, id, "Call"), runtime)
            this._FormalTrackCombo(id, "SubIdxCmb", this._OnFormalSubMacro.Bind(this, id, "Target"), runtime)
            this._FormalTrackEditCombo(id, "SubIns", this._OnFormalSubMacro.Bind(this, id, "Count"), runtime)
        } else if (t == GetLang("变量")) {
            h := this._OnFormalVariable.Bind(this, id)
            this._FormalTrackCheck(id, "VarIgn", h, runtime)
            loop 4 {
                p := "VarS" A_Index
                this._FormalTrackCheck(id, p "Tog", h, runtime)
                this._FormalTrackCombo(id, p "OpCmb", h, runtime)
                this._FormalTrackEditCombo(id, p "Name", h, runtime)
                this._FormalTrackEditCombo(id, p "Copy", h, runtime)
                this._FormalTrackField(id, p "CopyTxt", h, runtime)
                this._FormalTrackCombo(id, p "SysCmb", h, runtime)
                this._FormalTrackEditCombo(id, p "Min", h, runtime)
                this._FormalTrackEditCombo(id, p "Max", h, runtime)
            }
        } else if (t == GetLang("变量提取")) {
            h := this._OnFormalExVariable.Bind(this, id)
            this._FormalTrackCheck(id, "ExLines", h, runtime)
            this._FormalTrackCombo(id, "ExTypeCmb", h, runtime)
            this._BindCtrl("ExStrEdit_" id, "Click", this._OnFormalExTemplateEdit.Bind(this, id), runtime)
            this._FormalTrackEditCombo(id, "ExWin", h, runtime)
            for nm in ["ExSX", "ExSY", "ExEX", "ExEY", "ExCnt"]
                this._FormalTrackEditCombo(id, nm, h, runtime)
            this._FormalTrackField(id, "ExInt", h, runtime)
            loop 6 {
                p := "ExV" A_Index
                this._FormalTrackEditCombo(id, p "Name", h, runtime)
            }
        } else if (t == GetLang("运算")) {
            h := this._OnFormalOperation.Bind(this, id)
            loop 4 {
                p := "OpS" A_Index
                this._FormalTrackCheck(id, p "Tog", h, runtime)
                this._FormalTrackEditCombo(id, p "Target", h, runtime)
                this._FormalTrackField(id, p "Expr", h, runtime)
                this._BindCtrl(p "ExprEdit_" id, "Click", this._OnOperationExprEdit.Bind(this, id, A_Index), runtime)
            }
        } else if (t == GetLang("运行")) {
            h := this._OnFormalRun.Bind(this, id)
            this._FormalTrackField(id, "runTarget", h, runtime)
            this._BindCtrl("RunTargetBrowse_" id, "Click", this._OnRunTargetBrowse.Bind(this, id), runtime)
                this._FormalTrackCombo(id, "RunModeCmb", h, runtime)
                this._FormalTrackCombo(id, "RunOptionCmb", h, runtime)
                this._FormalTrackField(id, "RunStdIn", h, runtime)
                this._FormalTrackCombo(id, "RunEncInCmb", h, runtime)
                this._FormalTrackCombo(id, "RunEncOutCmb", h, runtime)
                this._FormalTrackCombo(id, "RunEncErrCmb", h, runtime)
                loop 3
                    this._FormalTrackEditCombo(id, "RunSave" A_Index, h, runtime)
        } else if (this._IsFileIOType(t)) {
            ; 类型/模式各自独立处理（含派生选项刷新），普通字段统一走 _OnFIOField，互不干扰
            hType := this._OnFIOType.Bind(this, id)
            hMode := this._OnFIOMode.Bind(this, id)
            hField := this._OnFIOField.Bind(this, id)
            this._FormalTrackCombo(id, "FIOTypeCmb", hType, runtime)
            this._FormalTrackCombo(id, "FIOModeCmb", hMode, runtime)
            this._BindCtrl("FIOManageEdit_" id, "Click", (*) => this.OpenNodeEditor(id), runtime)
            this._BindCtrl("FIOMarkEdit_" id, "Click", (*) => this.OpenNodeEditor(id), runtime)
            this._BindCtrl("FIOPathBrowse_" id, "Click", this._OnFIOPathBrowse.Bind(this, id), runtime)
            this._FormalTrackField(id, "FIOPath", hField, runtime)
            this._FormalTrackField(id, "FIOSheet", hField, runtime)
            this._FormalTrackCombo(id, "FIOEncCmb", hField, runtime)
            for nm in ["FIORow", "FIOCol", "FIORowEnd", "FIOColEnd", "FIOTxtRow", "FIOArr", "FIOSave"]
                this._FormalTrackEditCombo(id, nm, hField, runtime)
            this._FormalTrackField(id, "FIOContent", hField, runtime)
        } else if (t == GetLang("文本处理")) {
            h := this._OnFormalTextOps.Bind(this, id)
            this._FormalTrackCombo(id, "TxtTypeCmb", h, runtime)
            this._FormalTrackEditCombo(id, "TxtName", h, runtime)
            loop this._FormalTextOpsTypeNames().Length
                this._FormalTrackCombo(id, "TxtArgsTypeCmb_" A_Index, h, runtime)
            this._FormalTrackEditCombo(id, "TxtArgsName", h, runtime)
            this._FormalTrackCombo(id, "TxtTimestampComponent", h, runtime)
            this._BindCtrl("TxtTimestampEdit_" id, "Click", (*) => this.OpenNodeEditor(id), runtime)
            this._FormalTrackField(id, "TxtSearch", h, runtime)
            this._FormalTrackField(id, "TxtReplace", h, runtime)
            ; 保存类型是固定的文本框，不需要追踪
            this._FormalTrackEditCombo(id, "TxtSave", h, runtime)
        } else if (t == GetLang("数组")) {
            hType := this._OnFormalArray.Bind(this, id)
            hField := this._OnArrField.Bind(this, id)
            this._FormalTrackCombo(id, "ArrTypeCmb", hType, runtime)
            this._FormalTrackCombo(id, "ArrArgsTypeCmb", hType, runtime)
            this._FormalTrackCombo(id, "ArrSaveTypeCmb", hType, runtime)
            this._FormalTrackEditCombo(id, "ArrName", hField, runtime)
            this._FormalTrackCheck(id, "ArrIgn", hField, runtime)
            this._FormalTrackCheck(id, "ArrUseSub", hField, runtime)
            this._FormalTrackField(id, "ArrInit", hField, runtime)
            this._FormalTrackEditCombo(id, "ArrMain", hField, runtime)
            this._FormalTrackEditCombo(id, "ArrArgsIdx", hField, runtime)
            this._FormalTrackEditCombo(id, "ArrArgsName", hField, runtime)
            this._FormalTrackEditCombo(id, "ArrSave", hField, runtime)
        } else if (t == GetLang("RMT指令")) {
            hCat := this._OnRmtCategory.Bind(this, id)
            hOp := this._OnRmtOp.Bind(this, id)
            hField := this._OnRmtField.Bind(this, id)
            this._FormalTrackCombo(id, "RmtCatCmb", hCat, runtime)
            this._FormalTrackCombo(id, "RmtOpCmb", hOp, runtime)
            this._FormalTrackCombo(id, "RmtMenuCmb", hField, runtime)
        } else if (t == GetLang("后台鼠标")) {
            if (d.HasOwnProp("unifiedMouse") && d.unifiedMouse)
                return
            h := this._OnFormalBGMouse.Bind(this, id)
            this._FormalTrackEditCombo(id, "BgmTitle", h, runtime)
            this._BindCtrl("BgmTitleEdit_" id, "Click", this._OnFormalBGMouseTitleEdit.Bind(this, id), runtime)
            this._FormalTrackCombo(id, "BgmOpCmb", h, runtime)
            this._FormalTrackCombo(id, "BgmMouseCmb", h, runtime)
            this._FormalTrackField(id, "BgmTime", h, runtime)
            this._FormalTrackCombo(id, "BgmMode", h, runtime)
            for prefix in ["BgmSpeed", "BgmEndX", "BgmEndY"]
                this._FormalTrackEditCombo(id, prefix, h, runtime)
            this._FormalTrackEditCombo(id, "BgmX", h, runtime)
            this._FormalTrackEditCombo(id, "BgmY", h, runtime)
            this._FormalTrackField(id, "BgmSV", h, runtime)
            this._FormalTrackField(id, "BgmSH", h, runtime)
        } else if (t == GetLang("后台按键")) {
            h := this._OnFormalBGKey.Bind(this, id)
            this._FormalTrackEditCombo(id, "BgkFront", h, runtime)
            this._BindCtrl("BgkFrontEdit_" id, "Click", this._OnFormalBGKeyFrontEdit.Bind(this, id), runtime)
            this._FormalTrackCombo(id, "BgkTypeCmb", h, runtime)
            this._FormalTrackField(id, "BgkTime", h, runtime)
            this._FormalTrackField(id, "BgkCount", h, runtime)
            this._FormalTrackField(id, "BgkInter", h, runtime)
        } else if ((t == GetLang("窗口管理") || t == GetLang("窗口信息") || t == GetLang("窗口操作"))) {
            h := this._OnFormalWindowManage.Bind(this, id)
            this._FormalTrackCombo(id, "WmActCmb", h, runtime)
            this._FormalTrackCombo(id, "WmModeCmb", h, runtime)
            this._FormalTrackCheck(id, "WmCloseProcess", h, runtime)
            this._FormalTrackEditCombo(id, "WmWin", h, runtime)
            this._BindCtrl("WmWinEdit_" id, "Click", this._OnFormalWmWinEdit.Bind(this, id), runtime)
            Loop 7
                this._FormalTrackEditCombo(id, "WmResult" A_Index, h, runtime)
            for nm in ["WmX", "WmY", "WmW", "WmH", "WmTitle", "WmTrans"]
                this._FormalTrackEditCombo(id, nm, h, runtime)
        } else if (t == GetLang("按键检测") || t == GetLang("手柄检测")) {
            h := this._OnFormalKeyCheck.Bind(this, id)
            this._FormalTrackCombo(id, "KcCheckCmb", h, runtime)
            this._FormalTrackCombo(id, "KcStateCmb", h, runtime)
            this._FormalTrackEditCombo(id, "KcVar", h, runtime)
        } else if (t == GetLang("抓图")) {
            h := this._OnFormalScreenShot.Bind(this, id)
            this._FormalTrackCombo(id, "SsTypeCmb", h, runtime)
            this._FormalTrackEditCombo(id, "SsWin", h, runtime)
            this._BindCtrl("SsWinEdit_" id, "Click", this._OnFormalSsWinEdit.Bind(this, id), runtime)
            for nm in ["SsSX", "SsSY", "SsEX", "SsEY"]
                this._FormalTrackEditCombo(id, nm, h, runtime)
            this._FormalTrackCombo(id, "SsNameCmb", h, runtime)
            this._FormalTrackCheck(id, "SsClipTog", h, runtime)
            this._FormalTrackEditCombo(id, "SsResName", h, runtime)
        } else if (t == GetLang("注释")) {
            h := this._OnFormalComment.Bind(this, id)
            this._FormalTrackField(id, "CommentText", h, runtime)
        } else if (t == GetLang("循环")) {
            h := this._OnFormalLoop.Bind(this, id)
            this._FormalTrackEditCombo(id, "LoopCount", h, runtime)
            this._FormalTrackCombo(id, "LoopCondiCmb", h, runtime)
            this._FormalTrackCombo(id, "LoopLogicCmb", h, runtime)
            loop 4 {
                p := "LoopC" A_Index
                this._FormalTrackCheck(id, p "Tog", h, runtime)
                this._FormalTrackEditCombo(id, p "Name", h, runtime)
                this._FormalTrackCombo(id, p "Cmp", h, runtime)
                this._FormalTrackEditCombo(id, p "Var", h, runtime)
            }
            this._BindCtrl("LoopChipsExpand_" id, "Click", this._OnLoopChipsToggle.Bind(this, id, "LoopChipsPanel_" id, "LoopChipsExpand_" id, id), runtime)
            this._BindCtrl("SFold_" id, "Click", this._OnToggleLoopFold.Bind(this, id), runtime)
        } else if (t == GetLang("如果")) {
            h := this._OnFormalIf.Bind(this, id)
            this._FormalTrackCombo(id, "IfLogicCmb", h, runtime)
            loop 4 {
                p := "IfC" A_Index
                this._FormalTrackCheck(id, p "Tog", h, runtime)
                this._FormalTrackEditCombo(id, p "Name", h, runtime)
                this._FormalTrackCombo(id, p "Cmp", h, runtime)
                this._FormalTrackEditCombo(id, p "Var", h, runtime)
            }
            this._FormalTrackCheck(id, "IfSaveTog", h, runtime)
            this._FormalTrackEditCombo(id, "IfSaveName", h, runtime)
            this._FormalTrackField(id, "IfTrueVal", h, runtime)
            this._FormalTrackField(id, "IfFalseVal", h, runtime)
            this._BindCtrl("IfInlineTExpand_" id, "Click", this._OnIfInlineChipsToggle.Bind(this, id, true), runtime)
            this._BindCtrl("IfInlineFExpand_" id, "Click", this._OnIfInlineChipsToggle.Bind(this, id, false), runtime)
            ; 折叠真/假分支（与搜索共用 _OnToggleFold，会记忆展开/收起后继相对位置）
            this._BindCtrl("SFold_" id, "Click", this._OnToggleFold.Bind(this, id), runtime)
        } else if (t == GetLang("如果Pro")) {
            h := this._OnFormalIfPro.Bind(this, id)
            data := this._IfProData(id)
            if (data != "") {
                cc := this._IfProCaseCountFromData(data)
                loop cc {
                    ci := A_Index
                    p := "IfProC" ci
                    this._FormalTrackCombo(id, p "LogicCmb", h, runtime)
                    loop 4 {
                        slot := A_Index
                        ps := p "S" slot
                        this._FormalTrackCheck(id, ps "Tog", h, runtime)
                        this._FormalTrackEditCombo(id, ps "Name", h, runtime)
                        this._FormalTrackCombo(id, ps "Cmp", h, runtime)
                        this._FormalTrackEditCombo(id, ps "Var", h, runtime)
                    }
                }
                count := this._IfProBranchCountFromData(data)
                loop count {
                    idx := A_Index - 1
                    this._BindCtrl("IfProInline" idx "Expand_" id, "Click", this._OnIfProInlineChipsToggle.Bind(this, id, idx), runtime)
                }
            }
            this._BindCtrl("SFold_" id, "Click", this._OnToggleIfProFold.Bind(this, id), runtime)
        } else if (this._IsFullEditorCommand(t)) {
            this._BindCtrl("FullCommandEdit_" id, "Click", (*) => SetTimer((*) => this.OpenNodeEditor(id), -1), runtime)
        } else if (t == GetLang("网络请求")) {
            this._BindCtrl("HttpEdit_" id, "Click", (*) => SetTimer((*) => this.OpenNodeEditor(id), -1), runtime)
        } else if (t == GetLang("等待")) {
            this._BindCtrl("WaitEdit_" id, "Click", (*) => SetTimer((*) => this.OpenNodeEditor(id), -1), runtime)
        } else if (t == GetLang("等待确定")) {
            h := this._OnFormalWaitConfirm.Bind(this, id)
            this._FormalTrackCombo(id, "WcTypeCmb", h, runtime)
            this._FormalTrackCombo(id, "WcPauseCmb", h, runtime)
            this._FormalTrackField(id, "WcPrompt", h, runtime)
            this._FormalTrackField(id, "WcTimeout", h, runtime)
            this._FormalTrackCombo(id, "WcToActCmb", h, runtime)
            this._FormalTrackCombo(id, "WcTermCmb", h, runtime)
            this._FormalTrackCombo(id, "WcPauseBtnCmb", h, runtime)
        } else if (t == GetLang("时间") || t == GetLang("倒计时")) {
            h := this._OnFormalTime.Bind(this, id)
            this._FormalTrackCombo(id, "TimeModeCmb", h, runtime)
            this._FormalTrackCombo(id, "TimeUnitCmb", h, runtime)
            this._FormalTrackCombo(id, "TimeWinKindCmb", h, runtime)
            this._FormalTrackCombo(id, "TimeActCmb", h, runtime)
            this._FormalTrackField(id, "TimeTarget", h, runtime)
            this._FormalTrackField(id, "TimeStart", h, runtime)
            this._FormalTrackField(id, "TimeEnd", h, runtime)
            this._FormalTrackField(id, "TimeTimeout", h, runtime)
            this._FormalTrackField(id, "TimeInterval", h, runtime)
            this._FormalTrackCombo(id, "CdKindCmb", h, runtime)
            this._FormalTrackField(id, "CdHour", h, runtime)
            this._FormalTrackField(id, "CdMin", h, runtime)
            this._FormalTrackField(id, "CdSec", h, runtime)
            this._FormalTrackEditCombo(id, "CdVar", h, runtime)
            this._FormalTrackEditCombo(id, "CdPosX", h, runtime)
            this._FormalTrackEditCombo(id, "CdPosY", h, runtime)
        }
    }
}

_GraftMacroGraphMixin(MacroGraphFormalMixin)
