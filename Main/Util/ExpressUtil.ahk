#Requires AutoHotkey v2.0

GetExpressionResult(expression, tableItem, tableIndex, &result) {
    if (IsOperationExpressionBlank(expression))
        return false

    try {
        result := EvaluateExpression(expression, (name) => ResolveOperationExpressionValue(tableItem, tableIndex, name))
        return true
    } catch as e {
        if (IsObject(DirectCommandScope()))
            throw e
        return false
    }
}

ResolveOperationExpressionValue(tableItem, tableIndex, name) {
    if (SubStr(name, 1, 1) == "ε" && MySoftData.ArrayMap.Has(SubStr(name, 2)))
        return MySoftData.ArrayMap[SubStr(name, 2)]
    if (TryGetTabVarValue(&value, tableItem, tableIndex, name, true, false))
        return value
    throw ValueError("表达式引用的变量不存在", , name)
}

IsOperationExpressionBlank(expression) {
    return !RegExMatch(expression, "[^\s　]")
}

TranslateOperationExpression(expression, toDisplay) {
    names := Map()
    for displayName in GetSpecialVarArr() {
        key := GetLangKey(displayName)
        if (key != displayName) {
            if (toDisplay)
                names[key] := displayName
            else
                names[displayName] := key
        }
    }
    if (names.Count == 0)
        return expression

    translated := ""
    pos := 1
    while (matchPos := RegExMatch(expression, "\{([^{}]+)\}", &ref, pos)) {
        translated .= SubStr(expression, pos, matchPos - pos) "{" names.Get(ref[1], ref[1]) "}"
        pos := matchPos + ref.Len
    }
    return translated SubStr(expression, pos)
}

class OperationExpressionSyntaxError extends ValueError {
}

; 保存时用未知值校验变量引用，仍计算其中可以确定的常量部分。
EvaluateExpression(expression, resolveValue := "", validateOnly := false, &variableCount := 0) {
    tokens := Tokenize(expression, resolveValue, validateOnly, &variableCount)
    if (tokens.Length == 0)
        return 0

    pos := 1
    result := ParseAddSub(tokens, &pos)
    if (pos <= tokens.Length)
        throw OperationExpressionSyntaxError("表达式包含多余内容")
    ; 坐标页的独立结果固定显示两位，复合表达式继续按数值计算。
    if (result != "" && tokens[1] == "distance" && RegExMatch(expression, "^distance\((?:[^(){}]|\{[^{}]+\})*\)$"))
        return Format("{:.2f}", result)
    ; 计算过程中保留浮点精度，输出时去除浮点表示的尾差。
    if (result is Float)
        return (Abs(result) > 1.79769313486231e308) ? Format("{:.17g}", result) : Format("{:.15g}", result)
    return result
}

NormalizeOperationSymbols(expression) {
    static symbols := Map("×", "*", "÷", "/", "−", "-")
    normalized := ""
    pos := 1
    while (found := RegExMatch(expression, "\{[^{}]*\}|[０-９＋－＊／％＾（），．×÷−]", &m, pos)) {
        symbol := m[0]
        normalized .= SubStr(expression, pos, found - pos)
        if (SubStr(symbol, 1, 1) == "{")
            normalized .= symbol
        else
            normalized .= symbols.Has(symbol) ? symbols[symbol] : Chr(Ord(symbol) - 0xFEE0)
        pos := found + m.Len
    }
    return normalized SubStr(expression, pos)
}

Tokenize(expression, resolveValue, validateOnly, &variableCount) {
    ; 仅规范表达式中的符号，变量名中的全角字符、空格和运算符保持原样。
    if (RegExMatch(expression, "[！-～×÷−]"))
        expression := NormalizeOperationSymbols(expression)
    tokens := []
    variableCount := 0
    pos := 1
    length := StrLen(expression)

    while (pos <= length) {
        char := SubStr(expression, pos, 1)
        if (RegExMatch(expression, "\G[\s　]+", &spaces, pos)) {
            pos += spaces.Len
            continue
        }
        if (char == "{") {
            if (!RegExMatch(expression, "\G\{([^{}]+)\}", &ref, pos) || IsOperationExpressionBlank(ref[1]))
                throw OperationExpressionSyntaxError("表达式错误：变量引用格式不正确")
            variableCount++
            pos += ref.Len
            if (validateOnly) {
                tokens.Push("{}") ; 词法分析器保留的未知操作数
                continue
            }
            value := IsObject(resolveValue) ? resolveValue(ref[1]) : 10
            if (value is Array) {
                if (value.Length == 0)
                    throw ValueError("表达式需要数值", , ref[1])
                ; 多元素数组只能作为完整参数展开，不能让前后运算符只作用于首尾元素。
                if (value.Length > 1 && (!tokens.Length || (tokens[-1] != "(" && tokens[-1] != ",")
                    || !RegExMatch(expression, "\G[\s　]*[,)]", , pos)))
                    throw ValueError("表达式需要数值", , ref[1])
                for index, item in value {
                    if (index > 1)
                        tokens.Push(",")
                    tokens.Push(OperationExpressionNumber(item, ref[1]))
                }
            } else {
                tokens.Push(OperationExpressionNumber(value, ref[1]))
            }
            continue
        }

        if (RegExMatch(expression, "i)\G(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?", &num, pos)) {
            tokens.Push(num[0])
            pos += num.Len
            continue
        }
        if (RegExMatch(expression, "\G[a-zA-Z_]+", &name, pos)) {
            tokens.Push(StrLower(name[0]))
            pos += name.Len
            continue
        }

        if (InStr("+-*/%^()⌊⌋,", char)) {
            tokens.Push(char)
            pos++
            continue
        }
        throw OperationExpressionSyntaxError("表达式包含无效字符", , char)
    }

    return tokens
}

OperationExpressionNumber(value, name) {
    if (!IsNumber(value))
        throw ValueError("表达式需要数值", , name)
    return ReadOperationNumber(value)
}

ReadOperationNumber(value) {
    if (value is String && RegExMatch(Trim(value), "^([+-]?)0*([1-9]\d{18,})$", &integerText)) {
        limit := (integerText[1] == "-") ? "9223372036854775808" : "9223372036854775807"
        if (integerText.Len(2) > StrLen(limit) || StrCompare(integerText[2], limit) > 0)
            return CheckOperationNumberRange(Float(value))
    }
    return CheckOperationNumberRange(Number(value))
}

CheckOperationNumberRange(value) {
    if (value is Float && !(Abs(value) <= 1.7976931348623157e308))
        throw ValueError("表达式结果超出数值范围")
    return value
}

ParseAddSub(tokens, &pos) {
    value := ParseMulDiv(tokens, &pos)
    while (pos <= tokens.Length && InStr("+-", tokens[pos])) {
        op := tokens[pos++]
        next := ParseMulDiv(tokens, &pos)
        if (value == "" || next == "") {
            value := ""
            continue
        }
        result := (op == "+") ? value + next : value - next
        decreases := (op == "+") ? next < 0 : next > 0
        if (result is Integer && next != 0 && (result < value) != decreases)
            result := (op == "+") ? Float(value) + next : Float(value) - next
        value := CheckOperationNumberRange(result)
    }
    return value
}

ParseMulDiv(tokens, &pos) {
    value := ParseUnary(tokens, &pos)
    while (pos <= tokens.Length && InStr("*/%", tokens[pos])) {
        op := tokens[pos++]
        next := ParseUnary(tokens, &pos)
        if (next == 0 && op != "*")
            throw ValueError("表达式错误：除数不能为零")
        if (value == "" || next == "") {
            value := ""
            continue
        }
        switch op {
            case "*":
                result := value * next
                ; 整数乘积溢出时用浮点计算，避免回绕成无关数值。
                if (result is Integer && next != 0 && (next == -1 ? value != 0 && result == value : result // next != value))
                    result := Float(value) * next
                if (result is Float && TryOperationDecimalProduct(value, next, &product))
                    result := product
                value := result
            case "/", "%":
                if (op == "%" && value is Integer && next is Integer) {
                    value := Mod(value, next)
                    continue
                }
                quotient := value / next
                ; 浮点商接近整数时，用十进制乘积反验，避免把真实的小数差抹掉。
                if (Abs(quotient) >= 0.5 && Abs(quotient) < 1e15
                    && Abs(quotient - (nearest := Round(quotient))) <= Abs(quotient) * 4.45e-16
                    && TryOperationDecimalProduct(nearest, next, &product) && product == value)
                    value := op == "/" ? nearest : 0
                else
                    value := op == "/" ? quotient : Mod(value, next)
        }
        CheckOperationNumberRange(value)
    }
    return value
}

ParseUnary(tokens, &pos) {
    if (pos <= tokens.Length && InStr("+-", tokens[pos])) {
        sign := tokens[pos++]
        value := ParseUnary(tokens, &pos)
        if (value == "" || sign == "+")
            return value
        if (value is Float && value == 9223372036854775808.0)
            return Integer(-value)
        negated := -value
        return (value < 0 && negated < 0) ? -Float(value) : negated
    }
    return ParsePower(tokens, &pos)
}

ParsePower(tokens, &pos) {
    value := ParseAtom(tokens, &pos)
    if (pos <= tokens.Length && tokens[pos] == "^") {
        pos++
        exponent := ParseUnary(tokens, &pos)
        if (value == "" || exponent == "")
            return ""
        if (exponent == 1)
            return value
        approximate := CheckOperationNumberRange(Float(value) ** exponent)
        if (value is Integer && exponent is Integer && exponent >= 0
            && approximate >= -9223372036854775808.0 && approximate < 9223372036854775808.0)
            return value ** exponent
        return approximate
    }
    return value
}

ParseAtom(tokens, &pos) {
    if (pos > tokens.Length)
        throw OperationExpressionSyntaxError("表达式缺少操作数")
    token := tokens[pos++]

    if (IsNumber(token))
        return ReadOperationNumber(token)
    if (token == "{}")
        return ""

    if (OperationFunctionArity().Has(token))
        return ParseFuncCall(tokens, &pos, token)

    if (token == "(" || token == "⌊") {
        value := ParseAddSub(tokens, &pos)
        closing := (token == "(") ? ")" : "⌋"
        if (pos > tokens.Length || tokens[pos] != closing)
            throw OperationExpressionSyntaxError("表达式缺少右括号", , closing)
        pos++
        return (value != "" && token == "⌊") ? RoundOperationNumber(value) : value
    }

    throw OperationExpressionSyntaxError("表达式包含无效操作数", , token)
}

; 最少、最多参数个数，最大值为 0 表示不限。
OperationFunctionArity() {
    static arity := Map("abs", [1, 1], "max", [1, 0], "min", [1, 0], "round", [1, 2],
        "ceil", [1, 1], "floor", [1, 1], "distance", [4, 4],
        "clock", [3, 3], "timestamp", [1, 1])
    return arity
}

ParseFuncCall(tokens, &pos, name) {
    if (pos > tokens.Length || tokens[pos] != "(")
        throw OperationExpressionSyntaxError("函数缺少左括号", , name)
    pos++

    args := [ParseAddSub(tokens, &pos)]
    while (pos <= tokens.Length && tokens[pos] == ",") {
        pos++
        args.Push(ParseAddSub(tokens, &pos))
    }
    if (pos > tokens.Length || tokens[pos] != ")")
        throw OperationExpressionSyntaxError("函数缺少右括号", , name)
    pos++

    limits := OperationFunctionArity()[name]
    if (args.Length < limits[1] || (limits[2] && args.Length > limits[2]))
        throw OperationExpressionSyntaxError("表达式错误：函数参数数量不正确", , name)
    if (name == "clock") {
        for i, part in args {
            if (part == "")
                continue
            if (part < 0 || part > (i == 1 ? 23 : 59) || part != Integer(part))
                throw ValueError("时刻格式应为 00:00:00 至 23:59:59")
            args[i] := Integer(part)
        }
    }
    for value in args {
        if (value == "")
            return ""
    }

    switch name {
        case "distance":
            dx := OperationCoordinateDelta(args[1], args[3]), dy := OperationCoordinateDelta(args[2], args[4])
            distance := DllCall("msvcrt\_hypot", "Double", dx, "Double", dy, "Cdecl Double")
            return RoundOperationNumber(CheckOperationNumberRange(distance), 2)
        case "clock":
            return TimeStrToStamp(SubStr(A_Now, 1, 8) Format("{:02}{:02}{:02}", args*))
        case "timestamp":
            return args[1]
        case "abs":
            return args[1] == -9223372036854775808 ? Abs(Float(args[1])) : Abs(args[1])
        case "round":
            return RoundOperationNumber(args*)
        case "ceil", "floor":
            value := args[1]
            ; 双精度数从 2^52 起已无小数位，强转整数可能溢出。
            if (value is Integer || Abs(value) >= 4503599627370496)
                return value
            return name == "ceil" ? Ceil(value) : Floor(value)
        case "max":
            return Max(args*)
        case "min":
            return Min(args*)
    }
}

; 仅在两个操作数都能无损回读、有效数字乘积不超过 15 位时用十进制乘法。
; 例如 0.1 * 3 得到 0.3，但高精度输入乘 1 必须保持原值。
TryOperationDecimalProduct(a, b, &product) {
    digits := 1, exponent := 0
    for number in [a, b] {
        if (number == 0 || (number is Integer && Abs(Float(number)) >= 1e15))
            return false
        text := Format("{:.14e}", Abs(number))
        if (Float(text) != Abs(number))
            return false
        parts := StrSplit(text, "e")
        factor := RTrim(StrReplace(parts[1], ".", ""), "0")
        if (StrLen(factor) + StrLen(digits) > 16)
            return false
        digits *= Integer(factor)
        if (digits >= 1e15)
            return false
        exponent += Integer(parts[2]) - StrLen(factor) + 1
    }
    product := Float(((a < 0) != (b < 0) ? "-" : "") digits "e" exponent)
    return true
}

; 同号整数先求差，保留大坐标之间的小间距；异号时避免整数减法溢出。
OperationCoordinateDelta(start, finish) {
    return (start < 0) == (finish < 0) ? finish - start : Float(finish) - start
}

RoundOperationNumber(value, decimals := 0) {
    if (Abs(Float(decimals)) < 4503599627370496 && decimals != Integer(decimals))
        throw ValueError("表达式错误：小数位数必须为整数")
    if (value == 0 || (value is Integer && decimals >= 0))
        return value

    ; 先还原能回读原值的十进制数字，避免 1.005 * 100 略小于 100.5 或二次舍入。
    if (value is Integer) {
        digits := LTrim(String(value), "-")
        point := StrLen(digits)
    } else {
        for places in [14, 15, 16] {
            decimalText := Format("{:." places "e}", Abs(value))
            if (Float(decimalText) == Abs(value))
                break
        }
        parts := StrSplit(decimalText, "e")
        digits := StrReplace(parts[1], ".", "")
        point := Integer(parts[2]) + 1
    }
    if (decimals >= StrLen(digits) - point)
        return value
    if (decimals < -point)
        return 0
    keep := point + Integer(decimals)
    rounded := keep ? Integer(SubStr(digits, 1, keep)) : 0
    if (SubStr(digits, keep + 1, 1) >= 5)
        rounded++
    sign := value < 0 ? "-" : ""
    if (decimals <= 0 && point <= 19) {
        loop -Integer(decimals)
            rounded .= "0"
        return ReadOperationNumber(sign rounded)
    }
    return ReadOperationNumber(sign rounded "e" (-Integer(decimals)))
}

; 1.0.x 运算规则按操作符顺序计算，字符串拼接也可以出现在任意位置。
RunLegacyOperation(data, tableItem, index) {
    legacy := data.LegacyOperation
    names := [], values := []
    for row, enabled in data.ToggleArr {
        if (!enabled || !legacy.Names.Has(row) || !data.UpdateNameArr.Has(row))
            continue
        if (!TryGetTabVarValue(&result, tableItem, index, legacy.Names[row]))
            continue
        complete := true
        if (legacy.Symbols.Has(row) && legacy.Values.Has(row)) {
            for column, symbol in legacy.Symbols[row] {
                if (!legacy.Values[row].Has(column)
                    || !TryGetTabVarValue(&operand, tableItem, index, legacy.Values[row][column])) {
                    complete := false
                    break
                }
                switch symbol {
                    case "+": result += operand
                    case "-": result -= operand
                    case "*": result *= operand
                    case "/": result /= operand
                    case "^": result := result ** operand
                    case "..": result .= operand
                }
            }
        }
        if (complete) {
            names.Push(data.UpdateNameArr[row])
            values.Push(result)
        }
    }
    if (names.Length)
        return {names: names, values: values, ignore: legacy.IgnoreExisting}
}
