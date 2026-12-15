#Requires AutoHotkey v2.0
#Include LegacyTextProcess.ahk

TextOpsResolveSource(Data, tableItem, index) {
    IsHas := TryGetTabVarValue(&SourceText, tableItem, index, Data.Name, false)
    SourceText := IsHas ? SourceText : Data.Name
    return SourceText
}

TextOpsSplit(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)
    IsHas := TryGetTabVarValue(&SplitArgs, tableItem, index, Data.ArgsName, false)
    SplitArgs := IsHas ? SplitArgs : Data.ArgsName

    if (Data.ArgsType == "内容分割")
        ResArr := StrSplit(SourceText, SplitArgs)
    else if (Data.ArgsType == "定长分割") {
        if (!IsInteger(SplitArgs) || SplitArgs <= 0) {
            tip1 := GetLang("定长分割时参数必须是整数且大于0")
            tip2 := Format(GetLang("变量：{}   值：{}"), Data.ArgsName, SplitArgs)
            RMTErrorShow(tip1 "`n" tip2, RMT_LV_WARN, "宏")
            return
        }

        ResArr := TextSplitByLength(SourceText, SplitArgs)
    }
    else if (Data.ArgsType == "正则匹配") {
        try {
            ResArr := TextSplitByRegex(SourceText, SplitArgs)
        } catch as e {
            tip1 := GetLang("正则分割出错")
            tip2 := Format(GetLang("错误信息：{}"), e.Message)
            RMTErrorShow(tip1 "`n" tip2, RMT_LV_WARN, "宏")
            return
        }
    }
    MySetGlobalArray(Data.SaveName, ResArr)
}

TextOpsReplace(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)
    IsHas := TryGetTabVarValue(&SearchText, tableItem, index, Data.Search, false)
    SearchText := IsHas ? SearchText : Data.Search
    IsHas := TryGetTabVarValue(&ReplaceText, tableItem, index, Data.Replace, false)
    ReplaceText := IsHas ? ReplaceText : Data.Replace

    if (Data.MatchType == "正则匹配") {
        try {
            Res := RegExReplace(SourceText, SearchText, ReplaceText)
        } catch as e {
            tip1 := GetLang("正则替换出错")
            tip2 := Format(GetLang("错误信息：{}"), e.Message)
            RMTErrorShow(tip1 "`n" tip2, RMT_LV_WARN, "宏")
            return
        }
    } else {
        Res := StrReplace(SourceText, SearchText, ReplaceText)
    }
    return {names: [Data.SaveName], values: [Res]}
}

TextOpsExtract(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)

    if (Data.ArgsType == "数字提取") {
        ResArr := TextGetNumbers(SourceText)
    }
    else if (Data.ArgsType == "字母提取") {
        ResArr := TextGetWords(SourceText)
    }
    else if (Data.ArgsType == "中文提取") {
        ResArr := TextGetChineseBlocks(SourceText)
    }
    else if (Data.ArgsType == "正则匹配") {
        IsHas := TryGetTabVarValue(&Pattern, tableItem, index, Data.ArgsName, false)
        Pattern := IsHas ? Pattern : Data.ArgsName
        try {
            ResArr := TextGetByRegex(SourceText, Pattern)
        } catch as e {
            tip1 := GetLang("正则提取出错")
            tip2 := Format(GetLang("错误信息：{}"), e.Message)
            RMTErrorShow(tip1 "`n" tip2, RMT_LV_WARN, "宏")
            return
        }
    }
    MySetGlobalArray(Data.SaveName, ResArr)
}

TextOpsTypeNames() {
    return ["文本拼接", "文本分割", "文本提取", "文本替换", "JSON", "时间戳处理", "去除空格", "大小写转换", "文本统计"]
}

TextOpsModes(type) {
    switch type {
        case "文本拼接": return ["自定义", "数组"]
        case "文本分割": return ["内容分割", "定长分割", "正则匹配"]
        case "文本提取": return ["数字提取", "字母提取", "中文提取", "正则匹配"]
        case "文本替换": return ["普通文本", "正则匹配"]
        case "JSON": return ["数组转JSON", "JSON转数组"]
        case "时间戳处理": return TextOpsTimestampModes()
        case "去除空格": return ["去除前空白字符", "去除后空白字符", "去除前后空白字符", "去除所有空白字符"]
        case "大小写转换": return ["全部大写", "全部小写", "首字母大写"]
        case "文本统计": return ["字符数", "单词数", "行数"]
    }
    return []
}

TextOpsDefaultMode(type) => type == "去除空格" ? "去除前后空白字符" : TextOpsModes(type)[1]

TextOpsUsesArraySource(type, mode) => (type == "文本拼接" && mode == "数组") || (type == "JSON" && mode == "数组转JSON")

TextOpsDefaultSource(type, mode := "") {
    switch type {
        case "文本拼接": return ""
        case "JSON": return mode == "JSON转数组" ? "运行时剪切板" : "Arr"
        case "时间戳处理": return "运行时时间戳"
        default: return "运行时剪切板"
    }
}

TextOpsDefaultArgs(type, mode) {
    switch type {
        case "文本拼接": return mode == "数组" ? "-" : "{运行时年}{运行时月}{运行时日}"
        case "文本分割":
            switch mode {
                case "内容分割": return ","
                case "定长分割": return "1"
                case "正则匹配": return "\s+"
            }
        case "文本提取": return mode == "正则匹配" ? "\d+" : ""
        case "时间戳处理": return mode == "提取时间量" ? TextOpsTimestampComponents()[1][1] : ""
    }
    return ""
}

TextOpsSeparatorOptions() {
    return [["制表符", "`t"], ["回车", "`r"], ["换行", "`n"], ["回车换行", "`r`n"]]
}

TextOpsSeparatorChoices() {
    items := []
    for option in TextOpsSeparatorOptions()
        items.Push(GetLang(option[1]))
    items.Push(GetBuiltinVarName("运行时剪切板", true))
    return items
}

TextOpsSeparatorText(value, toDisplay := false) {
    for option in TextOpsSeparatorOptions() {
        label := GetLang(option[1])
        if (value == option[2] || value == label)
            return toDisplay ? label : option[2]
    }
    clipboard := GetBuiltinVarName("运行时剪切板", true)
    if (GetBuiltinVarName(value) == "运行时剪切板")
        return toDisplay ? clipboard : "运行时剪切板"
    return value
}

TextOpsTimestampModes() {
    return ["自定义格式", "提取时间量", "提取所有时间量", "日期时间", "日期", "时刻"]
}

TextOpsTimestampPresetFormat(mode) {
    switch mode {
        case "日期时间": return "yyyy-MM-dd HH:mm:ss"
        case "日期": return "yyyy-MM-dd"
        case "时刻": return "HH:mm:ss"
    }
    return ""
}

TextOpsTimestampComponents() {
    return [
        ["年", "YYYY", "年份", 1, 4, "-"],
        ["月", "MM", "月份", 5, 2, "-"],
        ["日", "DD", "日号", 7, 2, " "],
        ["时", "HH", "小时", 9, 2, ":"],
        ["分", "mm", "分钟", 11, 2, ":"],
        ["秒", "ss", "秒钟", 13, 2, ""],
        ["毫秒", "fff", "毫秒", 0, 3, ""]
    ]
}

TextOpsTimestampComponentIndex(componentName) {
    for i, component in TextOpsTimestampComponents() {
        if (component[1] == componentName)
            return i - 1
    }
    return 0
}

TextOpsTimestampComponentLabels() {
    labels := []
    for component in TextOpsTimestampComponents() {
        label := GetLang(component[3])
        labels.Push(label == component[3] ? component[1] : label)
    }
    return labels
}

TextOpsTimestampFormatParts(data) {
    components := TextOpsTimestampComponents()
    parts := []
    seen := Map()
    if (data.HasOwnProp("TimestampFormatParts") && data.TimestampFormatParts is Array) {
        for part in data.TimestampFormatParts {
            if (!IsObject(part) || !part.HasOwnProp("Index") || !part.HasOwnProp("Enabled") || !part.HasOwnProp("Suffix"))
                continue
            if (!IsInteger(part.Index) || part.Index < 1 || part.Index > components.Length || seen.Has(part.Index))
                continue
            parts.Push({Index: part.Index, Enabled: part.Enabled, Suffix: components[part.Index][1] == "毫秒" ? "" : part.Suffix})
            seen[part.Index] := true
        }
    }
    for i, component in components {
        if (!seen.Has(i))
            parts.Push({Index: i, Enabled: component[1] != "毫秒", Suffix: component[6]})
    }
    return parts
}

TextOpsResultType(type, mode) {
    return (type == "文本分割" || type == "文本提取" || (type == "JSON" && mode == "JSON转数组")
        || (type == "时间戳处理" && mode == "提取所有时间量"))
        ? "数组" : "变量"
}

TextOpsArrayToJson(data, tableItem, index) {
    if (!TryGetArrValue(&source, data.Name))
        return
    return {names: [data.SaveName], values: [JSON.stringify(source, 0)]}
}

TextOpsJsonToArray(data, tableItem, index) {
    source := TextOpsResolveSource(data, tableItem, index)
    try result := TextOpsParseJsonArray(source)
    catch {
        RMTErrorShow(GetLang("请输入有效的 JSON 数组，元素不能是对象。"), RMT_LV_WARN, "宏")
        return
    }
    MySetGlobalArray(data.SaveName, result)
}

; RMT 数组只能存放标量和子数组。逐项检查括号、逗号和字面量，避免宽松解析覆盖已有数组。
TextOpsParseJsonArray(text) {
    ; 字符串复用 JSON.parse 解码。AHK 文本无法保存内嵌 NUL，拒绝该转义以免截断。
    static token := '\G[ \t\r\n]*(\[|\]|,|"(?:[^"\\\x00-\x1f]++|\\(?:["\\/bfnrt]|u(?!0000)[0-9a-fA-F]{4}))*+"|true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)'
    text := Trim(text, " `t`r`n")
    if (SubStr(text, 1, 1) != "[")
        throw ValueError()
    stack := [[]], pos := 2, needValue := true
    while (RegExMatch(text, token, &match, pos)) {
        pos += match.Len()
        item := match[1], current := stack[-1]
        if (item == "]") {
            if (needValue && current.Length)
                throw ValueError()
            stack.Pop()
            if (!stack.Length) {
                if (pos <= StrLen(text))
                    throw ValueError()
                return current
            }
            needValue := false
        } else if (!needValue) {
            if (item != ",")
                throw ValueError()
            needValue := true
        } else if (item == "[") {
            child := []
            current.Push(child)
            stack.Push(child)
        } else {
            switch item {
                case ",": throw ValueError()
                case "true": value := 1
                case "false": value := 0
                case "null": value := ""
                default:
                    if (SubStr(item, 1, 1) == '"')
                        value := InStr(item, "\") ? JSON.parse("[" item "]")[1] : SubStr(item, 2, -1)
                    else
                        value := Number(item)
            }
            current.Push(value)
            needValue := false
        }
    }
    throw ValueError()
}

TextOpsTimestampFields(epochMs, stamp) {
    components := TextOpsTimestampComponents()
    fields := []
    for component in components
        fields.Push(component[4] ? SubStr(stamp, component[4], component[5]) : Format("{:03}", Mod(epochMs, 1000)))
    return fields
}

TextOpsFormatTimestampParts(parts, fields) {
    result := ""
    for part in parts {
        if (part.Enabled)
            result .= fields[part.Index] part.Suffix
    }
    return result
}

TextOpsTimestamp(data, tableItem, index) {
    source := Trim(data.Name)
    if (RegExMatch(source, "^\{([^{}]+)\}$", &reference) && GetLangKey(reference[1]) == "运行时时间戳")
        source := "运行时时间戳"
    epochMs := TimeEpochMilliseconds(TimeResolveValue(tableItem, index, source))
    if (epochMs == "") {
        RMTErrorShow(GetLang("无效的时间戳"), RMT_LV_WARN, "宏")
        return
    }
    stamp := StampToTimeStr(epochMs)
    fields := TextOpsTimestampFields(epochMs, stamp)

    switch data.ArgsType {
        case "提取时间量":
            result := Integer(fields[TextOpsTimestampComponentIndex(data.ArgsName) + 1])
        case "提取所有时间量":
            values := []
            for field in fields
                values.Push(Integer(field))
            MySetGlobalArray(data.SaveName, values)
            return
        case "自定义格式":
            result := TextOpsFormatTimestampParts(TextOpsTimestampFormatParts(data), fields)
        default:
            preset := TextOpsTimestampPresetFormat(data.ArgsType)
            result := FormatTime(stamp, preset != "" ? preset : TextOpsTimestampPresetFormat("日期时间"))
    }
    return {names: [Data.SaveName], values: [result]}
}

TextOpsTrimSpace(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)

    if (Data.ArgsType == "去除前空白字符") {
        Res := RegExReplace(SourceText, "^\s+", "")
    }
    else if (Data.ArgsType == "去除后空白字符") {
        Res := RegExReplace(SourceText, "\s+$", "")
    }
    else if (Data.ArgsType == "去除前后空白字符") {
        Res := RegExReplace(SourceText, "^\s+|\s+$", "")
    }
    else if (Data.ArgsType == "去除所有空白字符") {
        Res := RegExReplace(SourceText, "\s+", "")
    }
    return {names: [Data.SaveName], values: [Res]}
}

TextOpsConvertCase(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)

    if (Data.ArgsType == "全部大写") {
        Res := StrUpper(SourceText)
    }
    else if (Data.ArgsType == "全部小写") {
        Res := StrLower(SourceText)
    }
    else if (Data.ArgsType == "首字母大写") {
        Res := StrTitle(SourceText)
    }
    return {names: [Data.SaveName], values: [Res]}
}

TextOpsStatistics(Data, tableItem, index) {
    SourceText := TextOpsResolveSource(Data, tableItem, index)

    if (Data.ArgsType == "字符数") {
        Res := StrLen(SourceText)
    }
    else if (Data.ArgsType == "单词数") {
        ResArr := TextGetWords(SourceText)
        Res := ResArr.Length
    }
    else if (Data.ArgsType == "行数") {
        Lines := StrSplit(SourceText, ["`r`n", "`r", "`n"])
        Res := Lines.Length
    }
    else
        throw ValueError("文本统计ArgsType必须为字符数、单词数或行数。")
    return {names: [Data.SaveName], values: [Res]}
}

TextOpsConcat(Data, tableItem, index) {
    if (Data.ArgsType == "数组") {
        if (!TryGetArrValue(&source, Data.Name))
            return
        separator := Data.ArgsName
        if (separator == "运行时剪切板")
            TryGetVarValue(&separator, "运行时剪切板", false)
        result := ""
        loop source.Length {
            if (A_Index > 1)
                result .= separator
            value := source.Has(A_Index) ? source[A_Index] : ""
            result .= value is Array ? "[" FormatArrayText(value) "]" : value
        }
        return {names: [Data.SaveName], values: [result]}
    }

    IsHas := TryGetTabVarValue(&ConcatArgs, tableItem, index, Data.ArgsName, false)
    ConcatArgs := IsHas ? ConcatArgs : Data.ArgsName

    ResultStr := ConcatArgs
    GetSmartReplaceVarText(tableItem, index, &ResultStr)
    
    if (Data.Name != "") {
        SourceText := TextOpsResolveSource(Data, tableItem, index)
        ResultStr := SourceText ResultStr
    }
    return {names: [Data.SaveName], values: [ResultStr]}
}

;辅助函数
TextSplitByLength(Text, Length) {
    if (!IsInteger(Length) || Length <= 0)
        throw ValueError("定长分割时参数必须是整数且大于0")
    ResArr := []
    CurPos := 1
    TextLen := StrLen(Text)
    while (CurPos + Length - 1 <= TextLen) {
        part := SubStr(text, CurPos, Length)
        ResArr.Push(part)
        CurPos += Length
    }
    if (CurPos <= TextLen) {
        part := SubStr(text, CurPos, TextLen - CurPos + 1)
        ResArr.Push(part)
    }
    return ResArr
}

TextGetNumbers(text) {
    result := []
    pos := 1
    while pos := RegExMatch(text, "-?\d+(?:\.\d+)?", &m, pos) {
        result.Push(m[0])
        pos += StrLen(m[0])
    }
    return result
}

TextGetWords(text) {
    result := []
    pos := 1
    while pos := RegExMatch(text, "[A-Za-z]+", &m, pos) {
        result.Push(m[0])
        pos += StrLen(m[0])
    }
    return result
}

TextGetChineseBlocks(text) {
    result := []
    pos := 1
    while pos := RegExMatch(text, "[\x{4E00}-\x{9FFF}]+", &m, pos) {
        result.Push(m[0])
        pos += StrLen(m[0])
    }
    return result
}

TextSplitByRegex(text, pattern) {
    result := []
    pos := 1
    lastEnd := 1
    while pos <= StrLen(text) && pos := RegExMatch(text, pattern, &m, pos) {
        matchPos := m.Pos[0]
        matchLen := StrLen(m[0])
        if (matchPos > lastEnd)
            result.Push(SubStr(text, lastEnd, matchPos - lastEnd))
        lastEnd := matchPos + matchLen
        pos := matchLen > 0 ? lastEnd : lastEnd + 1
    }
    if (lastEnd <= StrLen(text))
        result.Push(SubStr(text, lastEnd))
    return result
}

TextGetByRegex(text, pattern) {
    result := []
    pos := 1
    while pos <= StrLen(text) + 1 && pos := RegExMatch(text, pattern, &m, pos) {
        result.Push(m[0])
        matchLen := StrLen(m[0])
        pos += matchLen > 0 ? matchLen : 1
    }
    return result
}
