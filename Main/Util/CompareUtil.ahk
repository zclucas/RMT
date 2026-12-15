#Requires AutoHotkey v2.0

ExtractTemplatePlaceholders(str) {
    sequence := Map()
    counter := 1
    needle := "&[xc]"  ; 正则表达式匹配 &x 或 &c

    foundPos := 1
    while (foundPos := RegExMatch(str, needle, &match, foundPos)) {
        sequence[counter] := match[0]  ; 按顺序编号存储
        counter += 1
        foundPos += match.Len  ; 移动到匹配后的位置继续搜索
    }

    return sequence
}

; 编辑器试运行与工作线程使用相同的 OCR 行拼接、换行和匹配规则。
ExtractTextValues(objects, pattern, data) {
    multiline := data.HasOwnProp("AllowLineBreaks") && data.AllowLineBreaks
    source := ""
    for item in objects
        source .= (A_Index == 1 ? "" : "`n") item.Text
    source := StrReplace(StrReplace(source, "`r`n", "`n"), "`r", "`n")
    if (source == "")
        return ""
    if (pattern == "")
        return [multiline ? source : StrReplace(source, "`n", "")]
    pattern := StrReplace(StrReplace(pattern, "`r`n", "`n"), "`r", "`n")
    needed := GetLastEnabledExtractRow(data.ToggleArr)
    for part in (multiline ? [source] : StrSplit(source, "`n")) {
        values := ExtractVariable(part, pattern, multiline)
        if (IsObject(values) && values.Length >= needed)
            return values
    }
    return ""
}

ExtractVariable(Text, Pattern, multiline := false) {
    ; 去除空格
    Text := StrReplace(Text, " ", "")
    Pattern := StrReplace(Pattern, " ", "")
    
    ; 转义Pattern中的特殊字符
    Pattern := RegExReplace(Pattern, "[.*+?()\[\]{}|^$\\]", "\$0")
    ; 将 pattern 中的中英文冒号统一替换为正则通配 [:：]
    Pattern := RegExReplace(Pattern, "[:：]", "[:：]")
    Pattern := RegExReplace(Pattern, "[,，]", "[,，]")
    SymbolMap := ExtractTemplatePlaceholders(Pattern)

    ; 优化数字匹配模式，区分千分位和普通数字
    Pattern := RegExReplace(Pattern, "&x", BuildNumberPattern())
    Pattern := RegExReplace(Pattern, "&c", multiline ? "(?s:(.*))" : "(.*)")

    if (RegExMatch(Text, Pattern, &Match)) {
        Result := []
        for i, Value in Match {
            if (i == 0)
                continue

            if (SymbolMap[i] == "&x") {
                ; 智能处理千分位和普通数字
                tempValue := ProcessNumberValue(Value)
            } else {
                tempValue := Value
            }
            Result.Push(tempValue)
        }
        return Result
    }
    return ""
}

BuildNumberPattern() {
    ; 千分位模式：必须包含逗号且格式正确
    ThousandFormat := "\d{1,3}(?:[,，]\d{3})+(?:\.\d+)?"
    ; 普通数字模式：不包含逗号或仅含小数点
    NormalFormat := "[+-]?\d+(?:\.\d+)?"
    ; 小数模式：以小数点开头
    DecimalFormat := "[+-]?\.\d+"

    return "(" ThousandFormat "|" NormalFormat "|" DecimalFormat ")"
}

ProcessNumberValue(Value) {
    Cleaned := StrReplace(Value, ",")
    Cleaned := StrReplace(Cleaned, "，", "")
    Cleaned := StrReplace(Cleaned, "＋", "+")
    Cleaned := StrReplace(Cleaned, "－", "-")

    if (IsFloat(Cleaned)) {
        ; 处理整数部分前导零
        Cleaned := RegExReplace(Cleaned, "^([+-])?0+(\d)", "$1$2")

        ; 处理小数部分末尾零
        return RegExReplace(Cleaned, "(\.\d*?[1-9])0+$|(\.)0+$", "$1$2")
    }

    ; 处理整数前导零
    return Integer(RegExReplace(Cleaned, "^0+(\d)", "$1"))
}

; 条件比较：下拉显示顺序（等于后面是不等于）。存储为中文，旧数字由 CmdEnumCompare 收成中文。
GetCompareTypeLangArr() {
    return GetLangArr(CmdEnumCompareShowNames())
}

GetCompareTypeName(ct) {
    return GetLang(CmdEnumCompare(ct))
}

GetCompareTypeStrMap() {
    m := Map()
    for name in CmdEnumCompareShowNames()
        m[GetLang(name)] := name
    return m
}

IsCompareExistVar(ct) {
    return CmdEnumCompare(ct) == "变量存在" || CmdEnumCompare(ct) == "变量不存在"
}

ComboIndexToCompareType(idx) {
    return CmdEnumFromIndex(idx, CmdEnumCompareShowNames())
}

CompareTypeToComboIndex(ct) {
    return CmdEnumIndex(CmdEnumCompare(ct), CmdEnumCompareShowNames())
}

; 公共比较符图标，供静态条件行和动态下拉项使用。
GetCompareOperatorIcon(value) {
    switch GetLangKey(value) {
        case "大于": return Chr(0xE76C)
        case "大于等于": return Chr(0xE76C) Chr(0xE94E)
        case "等于", "不等于": return Chr(0xE94E)
        case "小于等于": return Chr(0xE76B) Chr(0xE94E)
        case "小于": return Chr(0xE76B)
        ; 使用包含关系和空集符号，避免放大镜、复选框造成语义混淆。
        case "字符包含", "包含": return "⊇"
        case "不包含": return "⊉"
        case "开头是": return Chr(0xE8E4)
        case "结尾是": return Chr(0xE8E2)
        case "为空": return "∅"
        case "不为空": return "∀"
        case "正则匹配": return Chr(0xE943)
        case "变量存在": return Chr(0xE73E)
        case "变量不存在": return Chr(0xE711)
    }
    return ""
}
