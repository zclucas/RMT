#Requires AutoHotkey v2.0

class CommandTimeoutFields {
    static Add(parent, allowUnlimited := false, labelGroup := "CommandLabel", rightLabelGroup := "CommandRightLabel", labelWidth := 0) {
        panel := parent.Add("Grid").Name("CommandTimeoutRow")
        panel.Rows("Auto", "Auto")
        panel.Cols("*", 16, "*")
        time := this._Row(panel, "超时(ms)", labelGroup, "", GetLang("本次操作最多等待的毫秒数。"), labelWidth)
        status := this._Row(panel, "超时状态", rightLabelGroup, "TimeoutStatusLabel"
            , GetLang("超时写 1、不超时写 0，可在宏里用 {OverState} 取值。"), labelWidth).Grid_Column(2)
        action := this._Row(panel, "超时处理", labelGroup, "TimeoutActionLabel", "", labelWidth).Grid_Row(1)
        times := ["5000"]
        if (allowUnlimited)
            times.Push("不限时")
        this.Combo(time, "TimeoutMs", times, true)
        this.Combo(action, "TimeoutAction", TimeoutPolicy.Actions)
        ; 下拉显示「超时状态（OverState）」而不是裸的 OverState：内部标识符和同屏中文并列，
        ; 会被当成要填的值。变量名留在括号里，宏里引用时照抄即可。
        ; 这一项已是本地化后的显示名，不能再交给 Combo 走一次 GetLang。
        this.Combo(status, "TimeoutStatusVar", [this._StatusLabel(TimeoutPolicy.DefaultStatusVar)], true, true)
        this._StatusTip(status.Find("TimeoutStatusLabel"))
        return panel
    }

    ; 超时状态变量的界面显示名：默认变量换成中文名，用户自建变量原样显示。
    static _StatusLabel(varName) {
        if (varName == TimeoutPolicy.DefaultStatusVar)
            return GetLang("超时状态") "（" varName "）"
        return varName
    }

    ; 把界面显示名还原成变量名，供 Read 落盘（宏里仍按 OverState 存取）。
    ; 语言切换后下拉里可能还留着旧语种的显示名，所以括号里的变量名优先。
    static _StatusVarFromLabel(label) {
        label := Trim(String(label))
        if (label == "")
            return TimeoutPolicy.DefaultStatusVar
        if (label == this._StatusLabel(TimeoutPolicy.DefaultStatusVar))
            return TimeoutPolicy.DefaultStatusVar
        ; 「任意文字（OverState）」一律还原成括号里的变量名：
        ; 换语言后前缀会变，不能只认当前语种的那一种写法。
        if (RegExMatch(label, "（" TimeoutPolicy.DefaultStatusVar "）$"))
            return TimeoutPolicy.DefaultStatusVar
        if (RegExMatch(label, "（([^{}（）]+)）$", &m) && m[1] != "")
            return m[1]
        return label
    }

    static _StatusTip(control) {
        style := control.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("ToolTip").Value(GetLang("超时：1，不超时：0"))
        trigger := style.Add("Style.Triggers").Add("DataTrigger")
            .Binding("{Binding SelectedIndex, ElementName=TimeoutAction}").Value(CmdEnumIndex("无限重试", TimeoutPolicy.Actions))
        trigger.Add("Setter").Property("ToolTip").Value(GetLang("无限重试不可能超时，值为0"))
    }

    static _Row(parent, label, group, labelName, tip, labelWidth) {
        if (!labelWidth)
            return CmdEditorForm.Row(parent, label, , group, , labelName, tip)
        row := parent.Add("Grid").Margin("0,4").Cols(labelWidth, CmdEditorForm.FieldWidth)
        caption := CmdEditorForm.Label(row, label).Margin("0")
        if (labelName != "")
            caption.Name(labelName)
        if (tip != "")
            caption.ToolTip(tip)
        return row
    }

    static Combo(row, name, items, editable := false, prelocalized := false) {
        box := CmdEditorForm.Combo(row, name, editable).Grid_Column(1)
        for value in items
            box.Add("ComboBoxItem").Content(prelocalized ? value : GetLang(value))
        return box
    }

    static Init(ui, ms, action, statusVar, allowUnlimited := false) {
        batch := [{ControlName: "TimeoutMs", PropertyName: "ClearItems", Value: ""},
            {ControlName: "TimeoutMs", PropertyName: "AddItem", Value: "5000"}]
        if (allowUnlimited)
            batch.Push({ControlName: "TimeoutMs", PropertyName: "AddItem", Value: GetLang("不限时")})
        for reference in GetGuiVarReferences("scalar")
            batch.Push(CmdEditorForm.ComboItemUpdate("TimeoutMs", reference))
        for name in GetGuiVarArr() {
            if (name != "" && name != TimeoutPolicy.DefaultStatusVar)
                batch.Push({ControlName: "TimeoutStatusVar", PropertyName: "AddItem", Value: name})
        }
        batch.Push(
            {ControlName: "TimeoutMs", PropertyName: "Text", Value: ms == 0 ? GetLang("不限时") : String(ms)},
            {ControlName: "TimeoutAction", PropertyName: "SelectedIndex",
                Value: action == "" ? -1 : CmdEnumIndex(action, TimeoutPolicy.Actions)},
            {ControlName: "TimeoutStatusVar", PropertyName: "Text", Value: this._StatusLabel(GetVarName(statusVar))})
        if (action == "")
            batch.Push({ControlName: "TimeoutActionLabel", PropertyName: "ToolTip", Value: GetLang("留空时沿用旧版超时处理。")})
        ui.BatchUpdate(batch)
    }

    static Read(ui, data, allowUnlimited := false) {
        state := ui.Query("TimeoutMs", "TimeoutAction", "TimeoutStatusVar")
        ms := Trim(state["TimeoutMs"])
        if (allowUnlimited && (ms == "" || ms == GetLang("不限时")))
            ms := 0
        data.TimeoutMs := IsInteger(ms) ? Integer(ms) : ms
        data.TimeoutAction := GetLangKey(state["TimeoutAction"])
        data.TimeoutStatusVar := GetVarName(Trim(this._StatusVarFromLabel(state["TimeoutStatusVar"])))
    }

    static ValidateStatus(data, otherResults*) {
        name := TimeoutPolicy.StatusVar(data)
        if (name == "")
            return true
        if (!CheckVarNameIfValid(name))
            return false
        for other in otherResults {
            if (name = other) {
                RmtDialog.Info(GetLang("超时状态变量不能与其他结果变量同名。"))
                return false
            }
        }
        return true
    }
}
