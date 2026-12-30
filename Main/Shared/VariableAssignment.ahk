; 主进程和 Worker 共用提交路径。共享内存的比较与写入由 DLL 在同一次调用内完成。
class VariableCommit {
    static Apply(names, values, ignoreExisting, expected := 0, deletes := 0) {
        variables := MySoftData.VariableMap
        if (variables is ShmVariableMap)
            return variables.Commit(names, values, ignoreExisting, expected, deletes)

        ; 插件不可用时只剩进程内 Map，防止脚本线程在检查与写入之间切换。
        previous := A_IsCritical
        Critical("On")
        try {
            if (expected) {
                for key, before in expected {
                    if (variables.Has(key) != before.Length)
                        return false
                    if (before.Length && (Type(variables[key]) != Type(before[1]) || !(variables[key] == before[1])))
                        return false
                }
            }
            if (deletes) {
                for key in deletes
                    if (variables.Has(key))
                        variables.Delete(key)
            }
            for i, key in names {
                if (key != "" && (!ignoreExisting || !variables.Has(key)))
                    variables[key] := values[i]
            }
            return true
        } finally Critical(previous)
    }

    ; 仅重算无外部副作用的变量变换。分支、文件、网络、输入等动作不在重试范围内。
    static Update(calculate, data, tableItem, index) {
        context := {Items: tableItem.Items}
        loop {
            context.VariableReads := Map()
            changes := calculate(data, context, index)
            if (!IsObject(changes))
                return
            if (MySetGlobalVariable(changes.names, changes.values, changes.HasOwnProp("ignore") && changes.ignore,
                context.VariableReads, changes.HasOwnProp("deletes") ? changes.deletes : 0))
                return changes
            if (Mod(A_Index, 8) == 0) {
                Sleep(1)
                item := context.Items[index]
                if (item.HasOwnProp("Killed") && item.Killed)
                    return
            }
        }
    }
}

; 新赋值：裸内容按原值保存，完整引用保留变量值类型，混合文本执行变量替换。
; 支持可选 valueType（"" 自动 / "str" / "int" / "float" / "arr"），与命令行 --set 规则一致。
TryGetAssignmentValue(&value, tableItem, index, source, valueType := "") {
    if (valueType == "" && RegExMatch(source, "^\{([^{}\r\n]+)\}$", &reference))
        return TryGetTabVarValue(&value, tableItem, index, GetBuiltinVarName(reference[1]), true, false)
    raw := source
    if (InStr(source, "{") || InStr(source, "}"))
        GetSmartReplaceVarText(tableItem, index, &raw)
    if (valueType == "str") {
        value := String(raw)
        return true
    }
    trimmed := Trim(String(raw))
    if (valueType == "int") {
        if (!RegExMatch(trimmed, "^[+-]?\d+$"))
            return false
        value := Integer(trimmed)
        return true
    }
    if (valueType == "float") {
        if (!RegExMatch(trimmed, "^[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?$"))
            return false
        value := Float(trimmed)
        return true
    }
    if (valueType == "arr") {
        try {
            value := RmtCmdParseArray(trimmed)
            return true
        } catch {
            return false
        }
    }
    ; 自动模式：方括号数组 -> arr，整数 -> int，浮点数 -> float，其余 -> str
    if (StrLen(trimmed) >= 2) {
        if (SubStr(trimmed, 1, 1) = "[" && SubStr(trimmed, -1) = "]" && FindMatchingArrayBracket(trimmed, 0) == StrLen(trimmed)) {
            try {
                value := RmtCmdParseArray(trimmed)
                return true
            }
        }
    }
    value := raw
    if (value is String) {
        if (RegExMatch(trimmed, "^[+-]?\d+$"))
            value := Integer(trimmed)
        else if (RegExMatch(trimmed, "^[+-]?(\d+\.\d*|\.\d+)([eE][+-]?\d+)?$") || RegExMatch(trimmed, "^[+-]?\d+[eE][+-]?\d+$"))
            value := Float(trimmed)
    }
    return true
}

; 旧类别仅作兼容读取；转换不能把旧字符里的花括号变成变量引用。
NormalizeVariableAssignmentRows(data) {
    if (!data.HasOwnProp("OperaTypeArr") || !data.HasOwnProp("CopyVariableArr"))
        return false
    changed := false
    for i, type in data.OperaTypeArr {
        if (!data.CopyVariableArr.Has(i))
            continue
        type := CmdEnumOpera(type)
        if (type != "数值" && type != "字符")
            continue
        source := data.CopyVariableArr[i]
        if (type == "字符") {
            source := StrReplace(StrReplace(source, "{", "/{"), "}", "/}")
        } else if (RegExMatch(source, "^[0-9A-Fa-f]{6}$")) {
            ; 旧读取逻辑优先按六位颜色值处理。
        } else if (IsNumber(source)) {
            source := Number(source)
        } else {
            source := "{" GetBuiltinVarName(source) "}"
        }
        data.CopyVariableArr[i] := source
        data.OperaTypeArr[i] := "赋值"
        changed := true
    }
    return changed
}
