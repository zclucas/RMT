#Requires AutoHotkey v2.0

; 数组配置与运行数据、克隆结果之间不能共享内层数组。
CloneNestedArray(DataArray) {
    Result := DataArray.Clone()
    loop DataArray.Length {
        if (DataArray.Has(A_Index) && DataArray[A_Index] is Array)
            Result[A_Index] := CloneNestedArray(DataArray[A_Index])
    }
    return Result
}

FormatArrayText(DataArray) {
    ResText := ""
    for Index, Value in DataArray {
        if (Index > 1)
            ResText .= ","
        if (Value is Array)
            ResText .= "[" FormatArrayText(Value) "]"
        else if (Value == "" && DataArray.Length == 1)
            ; 区分空数组与仅有一个空字符串的数组；字面量 \e 的反斜杠会先转义。
            ResText .= "\e"
        else {
            curText := StrReplace(Value, "\", "\\")
            for Char in [",", "，", "[", "]", "【", "】"]
                curText := StrReplace(curText, Char, "\" Char)
            ResText .= curText
        }
    }
    return ResText
}

ParseArrayText(Text) {
    ResArr := []
    if (Text == "")
        return ResArr
    Pos := 1
    Length := StrLen(Text)
    while (Pos <= Length) {
        Char := SubStr(Text, Pos, 1)
        if (Char == "[" || Char == "【") {
            EndPos := FindMatchingArrayBracket(Text, Pos - 1)
            if (!EndPos)
                throw ValueError("数组括号未闭合或不匹配",, Text)
            ResArr.Push(ParseArrayText(SubStr(Text, Pos + 1, EndPos - Pos - 1)))
            Pos := EndPos + 1
            if (Pos <= Length && !InStr(",，", SubStr(Text, Pos, 1)))
                throw ValueError("子数组后缺少分隔符",, Text)
        } else {
            EndPos := FindNextArraySeparator(Text, Pos - 1)
            if (!EndPos)
                EndPos := Length + 1
            ResArr.Push(UnescapeArrayElement(SubStr(Text, Pos, EndPos - Pos)))
            Pos := EndPos
        }
        ; 每次处理一个完整元素；末尾分隔符保留一个空元素。
        if (Pos == Length)
            ResArr.Push("")
        Pos++
    }
    return ResArr
}

IsArrayEscapeChar(Char) {
    return Char != "" && InStr("\,，[]【】e", Char, true) != 0
}

FindNextArraySeparator(Text, StartPos) {
    Pos := StartPos + 1
    while (Pos <= StrLen(Text)) {
        Char := SubStr(Text, Pos, 1)
        if (Char == "\" && IsArrayEscapeChar(SubStr(Text, Pos + 1, 1)))
            Pos += 2
        else if (Char == "," || Char == "，")
            return Pos
        else
            Pos++
    }
    return 0
}

FindMatchingArrayBracket(Text, StartPos) {
    Closers := []
    Pos := StartPos + 1
    while (Pos <= StrLen(Text)) {
        Char := SubStr(Text, Pos, 1)
        if (Char == "\" && IsArrayEscapeChar(SubStr(Text, Pos + 1, 1))) {
            Pos += 2
            continue
        }
        if (Char == "[" || Char == "【")
            Closers.Push(Char == "[" ? "]" : "】")
        else if (Char == "]" || Char == "】") {
            if (!Closers.Length || Closers.Pop() != Char)
                return 0
            if (!Closers.Length)
                return Pos
        }
        Pos++
    }
    return 0
}

; 一次扫描完成反转义，不用占位符，避免真实文本 ⎖ 或二次替换损坏数据。
UnescapeArrayElement(Value) {
    if (Value == "\e")
        return ""
    Result := ""
    Pos := 1
    while (Pos <= StrLen(Value)) {
        Char := SubStr(Value, Pos, 1)
        NextChar := SubStr(Value, Pos + 1, 1)
        if (Char == "\" && NextChar != "e" && IsArrayEscapeChar(NextChar)) {
            Result .= NextChar
            Pos += 2
        } else {
            Result .= Char
            Pos++
        }
    }
    return Result
}

GetArrayVariableNames() {
    ResultArr := []
    for Key in MySoftData.GlobalArrMap {
        ResultArr.Push(Key)
    }
    return ResultArr
}

TryGetArrValue(&ResArr, ArrName, variTip := true) {
    if (!MySoftData.ArrayMap.Has(ArrName)) {
        if (variTip && MainSoftData.NoVariableTip)
            RMTErrorShow(GetLang("当前环境不存在数组") " " ArrName, RMT_LV_WARN, "宏")
        return false
    }

    ResArr := MySoftData.ArrayMap[ArrName]
    return true
}

ResolveCommandArray(Data, tableItem, index, variTip := true) {
    ResArr := MySoftData.ArrayMap.Get(Data.Name, "")
    if (ResArr == "") {
        if (variTip && MainSoftData.NoVariableTip)
            RMTErrorShow(GetLang("当前环境不存在数组") " " Data.Name, RMT_LV_WARN, "宏")
        return ""
    }

    if (Data.MainIndex != 0) {
        isHas := TryGetTabVarValue(&Value, tableItem, index, Data.MainIndex, variTip)
        if (!isHas)
            return ""

        if (IsInteger(Value) && Value == 0)
            return ResArr
        if (!ArrayIndexInRange(Value, ResArr.Length)) {
            if (variTip && MainSoftData.NoVariableTip) {
                str1 := Format(GetLang("数组：{}  长度：{}"), Data.Name, ResArr.Length)
                str2 := Format(GetLang("无法获取第{}的值"), Value)
                RmtDialog.Info(str1 "`n" str2)
            }
            return ""
        }
        ResArr := ResArr[Value]
    }

    if (Data.MainIndex != 0 && !IsObject(ResArr)) {
        if (variTip && MainSoftData.NoVariableTip) {
            str1 := Format(GetLang("数组：{}  第{}个值不是数组"), Data.Name, Value)
            RmtDialog.Info(str1)
        }
        return ""
    }
    return ResArr
}

ArrayIndexInRange(index, length, allowEnd := false) {
    return IsInteger(index) && index != 0 && index >= -length && index <= length + (allowEnd ? 1 : 0)
}

RegisterArrayOutputName(Data) {
    NewArrName := ""
    if (Data.Type == "创建")
        NewArrName := Data.Name
    else if (Data.Type == "克隆") {
        NewArrName := Data.SaveName
    }
    else if (Data.Type == "取值" || Data.Type == "移除" || Data.Type == "移除最后") {
        if (Data.SaveType == "数组")
            NewArrName := Data.SaveName
    }

    if (NewArrName != "")
        MySoftData.GlobalArrMap[NewArrName] := true
}

RegisterArrayOutputVariable(Data) {
    NewVarName := ""
    if (Data.Type == "包含" || Data.Type == "长度")
        NewVarName := Data.SaveName
    else if (Data.Type == "取值" || Data.Type == "移除" || Data.Type == "移除最后") {
        if (Data.SaveType == "变量")
            NewVarName := Data.SaveName
    }

    if (NewVarName != "")
        MySoftData.GlobalVariMap[NewVarName] := true
}

TryGetArrayArgument(&value, data, tableItem, index) {
    if (UsesExplicitVarRefs(data, "ArgsName") && !IsVariableReference(data.ArgsName, &name)) {
        value := IsNumber(data.ArgsName) ? Number(data.ArgsName) : data.ArgsName
        return true
    }
    return TryGetTabVarValue(&value, tableItem, index, data.ArgsName)
}

ArrayContainsValue(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    if (Data.ArgsType == "变量或值") {
        isHas := TryGetArrayArgument(&Value, Data, tableItem, index)
        if (!isHas)
            return

        Res := 0
        loop SourceArr.Length {
            if (SourceArr[A_Index] == Value) {
                Res := 1
                break
            }
        }
    }
    else if (Data.ArgsType == "数组") {
        if (!MySoftData.ArrayMap.Has(Data.ArgsName)) {
            if (MainSoftData.NoVariableTip)
                RMTErrorShow(GetLang("当前环境不存在数组") " " Data.Name, RMT_LV_WARN, "宏")
            return
        }

        Res := 0
        ArgsStr := FormatArrayText(MySoftData.ArrayMap[Data.ArgsName])
        loop SourceArr.Length {
            if (IsObject(SourceArr[A_Index])) {
                if (FormatArrayText(SourceArr[A_Index]) == ArgsStr) {
                    Res := 1
                    break
                }
            }
        }
    }
    return {names: [Data.SaveName], values: [Res]}
}

ArrayGetElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    isHas := TryGetTabVarValue(&GetIndex, tableItem, index, Data.ArgsIndex, true)
    if (!isHas)
        return

    if (!ArrayIndexInRange(GetIndex, SourceArr.Length)) {
        if (MainSoftData.NoVariableTip) {
            tip1 := Format(GetLang("数组：{} 长度：{}"), Data.Name, SourceArr.Length)
            tip2 := Format(GetLang("数组：{}  子数组{}  长度：{}"), Data.Name, subArrayIndex, SourceArr.Length)
            str1 := subArrayIndex == 0 ? tip1 : tip2
            str2 := Format(GetLang("无法获取第{}的值"), GetIndex)
            RmtDialog.Info(str1 "`n" str2)
        }
        return ""
    }
    Value := SourceArr[GetIndex]

    if (Data.SaveType == "变量")
        return {names: [Data.SaveName], values: [Value]}
    else if (Data.SaveType == "数组")
        MySetGlobalArray(Data.SaveName, Value)
}

ArraySetElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    isHas := TryGetTabVarValue(&SetIndex, tableItem, index, Data.ArgsIndex, true)
    if (!isHas)
        return

    if (!ArrayIndexInRange(SetIndex, SourceArr.Length)) {
        if (MainSoftData.NoVariableTip) {
            tip1 := Format(GetLang("数组：{} 长度：{}"), Data.Name, SourceArr.Length)
            tip2 := Format(GetLang("数组：{}  子数组{}  长度：{}"), Data.Name, subArrayIndex, SourceArr.Length)
            str1 := subArrayIndex == 0 ? tip1 : tip2
            str2 := Format(GetLang("无法修改第{}的值"), SetIndex)
            RmtDialog.Info(str1 "`n" str2)
        }
        return ""
    }

    if (Data.ArgsType == "变量或值") {
        isHas := TryGetArrayArgument(&Value, Data, tableItem, index)
        if (!isHas)
            return
        MyModifyGlobalArray(Data.Name, subArrayIndex, SetIndex, 0, Value)
    }
    else if (Data.ArgsType == "数组") {
        if (!MySoftData.ArrayMap.Has(Data.ArgsName)) {
            if (MainSoftData.NoVariableTip)
                RMTErrorShow(GetLang("当前环境不存在数组") " " Data.Name, RMT_LV_WARN, "宏")
            return
        }
        Value := MySoftData.ArrayMap[Data.ArgsName]
        MyModifyGlobalArray(Data.Name, subArrayIndex, SetIndex, 1, Value)
    }
}

ArrayInsertElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    isHas := TryGetTabVarValue(&InsertIndex, tableItem, index, Data.ArgsIndex, true)
    if (!isHas)
        return

    if (!ArrayIndexInRange(InsertIndex, SourceArr.Length, true)) {
        if (MainSoftData.NoVariableTip) {
            tip1 := Format(GetLang("数组：{} 长度：{}"), Data.Name, SourceArr.Length)
            tip2 := Format(GetLang("数组：{}  子数组{}  长度：{}"), Data.Name, subArrayIndex, SourceArr.Length)
            str1 := subArrayIndex == 0 ? tip1 : tip2
            str2 := Format(GetLang("无法在第{}位置插入数据"), InsertIndex)
            RmtDialog.Info(str1 "`n" str2)
        }
        return ""
    }

    if (Data.ArgsType == "变量或值") {
        isHas := TryGetArrayArgument(&Value, Data, tableItem, index)
        if (!isHas)
            return
        MyInsertGlobalArray(Data.Name, subArrayIndex, InsertIndex, 0, Value)
    }
    else if (Data.ArgsType == "数组") {
        if (!MySoftData.ArrayMap.Has(Data.ArgsName)) {
            if (MainSoftData.NoVariableTip)
                RMTErrorShow(GetLang("当前环境不存在数组") " " Data.Name, RMT_LV_WARN, "宏")
            return
        }
        Value := MySoftData.ArrayMap[Data.ArgsName]
        MyInsertGlobalArray(Data.Name, subArrayIndex, InsertIndex, 1, Value)
    }
}

ArrayAppendElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    PushIndex := 0  ; 由主进程按提交时的长度追加
    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    if (Data.ArgsType == "变量或值") {
        isHas := TryGetArrayArgument(&Value, Data, tableItem, index)
        if (!isHas)
            return
        MyInsertGlobalArray(Data.Name, subArrayIndex, PushIndex, 0, Value)
    }
    else if (Data.ArgsType == "数组") {
        if (!MySoftData.ArrayMap.Has(Data.ArgsName)) {
            if (MainSoftData.NoVariableTip)
                RMTErrorShow(GetLang("当前环境不存在数组") " " Data.Name, RMT_LV_WARN, "宏")
            return
        }
        Value := MySoftData.ArrayMap[Data.ArgsName]
        MyInsertGlobalArray(Data.Name, subArrayIndex, PushIndex, 1, Value)
    }
}

ArrayRemoveElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    isHas := TryGetTabVarValue(&RemoveIndex, tableItem, index, Data.ArgsIndex, true)
    if (!isHas)
        return

    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    if (!ArrayIndexInRange(RemoveIndex, SourceArr.Length)) {
        if (MainSoftData.NoVariableTip) {
            tip1 := Format(GetLang("数组：{} 长度：{}"), Data.Name, SourceArr.Length)
            tip2 := Format(GetLang("数组：{}  子数组{}  长度：{}"), Data.Name, subArrayIndex, SourceArr.Length)
            str1 := subArrayIndex == 0 ? tip1 : tip2
            str2 := Format(GetLang("无法移除第{}位置的数据"), RemoveIndex)
            RmtDialog.Info(str1 "`n" str2)
        }
        return
    }
    MyRemoveAtGlobalArray(Data.Name, subArrayIndex, RemoveIndex, Data.SaveType, Data.SaveName)
}

ArrayRemoveLastElement(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return
    TryGetTabVarValue(&subArrayIndex, tableItem, index, Data.MainIndex, false)
    if (SourceArr.Length == 0) {
        if (MainSoftData.NoVariableTip) {
            tip1 := Format(GetLang("数组：{} 长度：{}"), Data.Name, SourceArr.Length)
            tip2 := Format(GetLang("数组：{}  子数组{}  长度：{}"), Data.Name, subArrayIndex, SourceArr.Length)
            str1 := subArrayIndex == 0 ? tip1 : tip2
            str2 := GetLang("无法移除末尾的数据")
            RmtDialog.Info(str1 "`n" str2)
        }
        return
    }

    MyRemoveAtGlobalArray(Data.Name, subArrayIndex, -1, Data.SaveType, Data.SaveName)
}

ArrayReverse(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    ResArr := []
    loop SourceArr.Length {
        Value := SourceArr[SourceArr.Length - A_Index + 1]
        ResArr.Push(Value)
    }

    MySetGlobalArray(Data.SaveName, ResArr)
}

ArrayGetLength(Data, tableItem, index) {
    SourceArr := ResolveCommandArray(Data, tableItem, index, true)
    if (SourceArr == "")
        return

    return {names: [Data.SaveName], values: [SourceArr.Length]}
}

ArrayTrimRightNull(Arr) {
    if (!IsObject(Arr))
        return
    loop {
        if (Arr.Length == 0 || Arr[Arr.Length] != "")
            return

        Arr.Pop()
    }
}
