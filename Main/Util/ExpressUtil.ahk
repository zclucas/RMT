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

; 结果处理只作用于整个表达式，-1 用来显式取消旧坐标表达式默认的两位小数。
OperationResultParts(&expression) {
    if (!RegExMatch(expression, "i)^[\s　]*(?:fixed|distance)[\s　]*[(（]"))
        return -1
    text := Trim(NormalizeOperationSymbols(expression), " `t`r`n　")
    if (RegExMatch(text, "is)^fixed[\s　]*\((.*),[\s　]*(-1|[0-9]{1,2})[\s　]*\)$", &m)) {
        if (IsOperationExpressionBlank(m[1]))
            throw OperationExpressionSyntaxError("表达式缺少操作数")
        if (Integer(m[2]) > 17)
            throw ValueError("小数位数应为 0 至 17 的整数")
        expression := Trim(m[1], " `t`r`n　")
        return Integer(m[2])
    }
    ; 只给独立的 distance 调用设置默认精度。跳过变量名中的括号，允许参数嵌套。
    if (!RegExMatch(text, "i)^distance[\s　]*\("))
        return -1
    text := RegExReplace(text, "\{[^{}]*\}", "x")
    depth := 0
    loop parse text {
        if (A_LoopField == "(")
            depth++
        else if (A_LoopField == ")" && --depth == 0)
            return A_Index == StrLen(text) ? 2 : -1
    }
    return -1
}

OperationFixedResult(value, places) {
    rounded := RoundOperationNumber(value, places)
    if (rounded == 0)
        return places ? "0." SubStr("00000000000000000", 1, places) : 0
    OperationDecimalParts(rounded, &digits, &point)
    sign := rounded < 0 ? "-" : ""
    if (point <= 0) {
        digits := SubStr("00000000000000000", 1, -point) digits
        point := 0
    }
    while (StrLen(digits) < point + places)
        digits .= "0"
    whole := point ? SubStr(digits, 1, point) : "0"
    return places ? sign whole "." SubStr(digits, point + 1, places) : ReadOperationNumber(sign whole)
}

; 保存时用未知值校验变量引用，仍计算其中可以确定的常量部分。
EvaluateExpression(expression, resolveValue := "", validateOnly := false, &variableCount := 0) {
    places := OperationResultParts(&expression)
    tokens := Tokenize(expression, resolveValue, validateOnly, &variableCount)
    if (tokens.Length == 0)
        return 0

    pos := 1
    result := ParseLogicalOr(tokens, &pos)
    if (pos <= tokens.Length)
        throw OperationExpressionSyntaxError("表达式包含多余内容")
    if (result != "" && places >= 0)
        return OperationFixedResult(result, places)
    return result is Float ? OperationFloatText(result) : result
}

; 输出可被下一条运算无损读回的数字，常用数值不补多余尾数。
OperationFloatText(value) {
    if (value == 0)
        return "0"
    for precision in [15, 16, 17] {
        text := Format("{:." precision "g}", value)
        if (Float(text) == value)
            return text
    }
    return text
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
        if (char == "π" || char == "√") {
            tokens.Push(char == "π" ? "pi" : "sqrt")
            pos++
            continue
        }
        if (RegExMatch(expression, "\G[a-zA-Z_]+", &name, pos)) {
            tokens.Push(StrLower(name[0]))
            pos += name.Len
            continue
        }

        twoChar := SubStr(expression, pos, 2)
        if (twoChar == "==" || twoChar == "!=" || twoChar == ">=" || twoChar == "<=" || twoChar == "&&" || twoChar == "||") {
            tokens.Push(twoChar)
            pos += 2
            continue
        }
        if (InStr("+-*/%^()⌊⌋,><!", char)) {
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
    ; 纯整数带 .0 时也按整数读取，避免先转浮点丢失低位。
    if (value is String && InStr(value, ".") && RegExMatch(value, "^([+-]?\d+)\.0*$", &whole))
        value := whole[1]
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

OperationIsTruthy(value) {
    if (value is Integer || value is Float)
        return value != 0
    return value != "" && value != "0"
}

ParseLogicalOr(tokens, &pos, skipEval := false) {
    value := ParseLogicalAnd(tokens, &pos, skipEval)
    while (pos <= tokens.Length && tokens[pos] == "||") {
        pos++
        if (skipEval) {
            ParseLogicalAnd(tokens, &pos, true)
            continue
        }
        if (value == "") {
            next := ParseLogicalAnd(tokens, &pos, false)
            if (next != "" && OperationIsTruthy(next))
                value := 1
            continue
        }
        if (OperationIsTruthy(value)) {
            ParseLogicalAnd(tokens, &pos, true)
            value := 1
            continue
        }
        next := ParseLogicalAnd(tokens, &pos, false)
        value := (next == "") ? "" : (OperationIsTruthy(next) ? 1 : 0)
    }
    return value
}

ParseLogicalAnd(tokens, &pos, skipEval := false) {
    value := ParseComparison(tokens, &pos, skipEval)
    while (pos <= tokens.Length && tokens[pos] == "&&") {
        pos++
        if (skipEval) {
            ParseComparison(tokens, &pos, true)
            continue
        }
        if (value == "") {
            next := ParseComparison(tokens, &pos, false)
            if (next != "" && !OperationIsTruthy(next))
                value := 0
            continue
        }
        if (!OperationIsTruthy(value)) {
            ParseComparison(tokens, &pos, true)
            value := 0
            continue
        }
        next := ParseComparison(tokens, &pos, false)
        value := (next == "") ? "" : (OperationIsTruthy(next) ? 1 : 0)
    }
    return value
}

ParseComparison(tokens, &pos, skipEval := false) {
    value := ParseAddSub(tokens, &pos, skipEval)
    while (pos <= tokens.Length) {
        op := tokens[pos]
        if (op != ">" && op != "<" && op != ">=" && op != "<=" && op != "==" && op != "!=")
            break
        pos++
        next := ParseAddSub(tokens, &pos, skipEval)
        if (skipEval || value == "" || next == "") {
            value := ""
            continue
        }
        leftNum := IsNumber(value)
        rightNum := IsNumber(next)
        if (leftNum && rightNum) {
            a := Number(value), b := Number(next)
            switch op {
                case ">": value := (a > b) ? 1 : 0
                case "<": value := (a < b) ? 1 : 0
                case ">=": value := (a >= b) ? 1 : 0
                case "<=": value := (a <= b) ? 1 : 0
                case "==": value := (a == b) ? 1 : 0
                case "!=": value := (a != b) ? 1 : 0
            }
        } else if (op == "==") {
            value := (!leftNum && !rightNum && value == next) ? 1 : 0
        } else if (op == "!=") {
            value := (!leftNum && !rightNum && value == next) ? 0 : 1
        } else {
            cmp := StrCompare(String(value), String(next))
            switch op {
                case ">": value := (cmp > 0) ? 1 : 0
                case "<": value := (cmp < 0) ? 1 : 0
                case ">=": value := (cmp >= 0) ? 1 : 0
                case "<=": value := (cmp <= 0) ? 1 : 0
            }
        }
    }
    return value
}

ParseAddSub(tokens, &pos, skipEval := false) {
    value := ParseMulDiv(tokens, &pos, skipEval)
    while (pos <= tokens.Length && InStr("+-", tokens[pos])) {
        op := tokens[pos++]
        next := ParseMulDiv(tokens, &pos, skipEval)
        if (skipEval || value == "" || next == "") {
            value := ""
            continue
        }
        if ((value is Float || next is Float) && TryOperationDecimal(value, next, op, &result)) {
            value := result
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

ParseMulDiv(tokens, &pos, skipEval := false) {
    value := ParseUnary(tokens, &pos, skipEval)
    while (pos <= tokens.Length && InStr("*/%", tokens[pos])) {
        op := tokens[pos++]
        next := ParseUnary(tokens, &pos, skipEval)
        if (skipEval) {
            value := ""
            continue
        }
        if (next == 0 && op != "*")
            throw ValueError("表达式错误：除数不能为零")
        if (value == "" || next == "") {
            value := ""
            continue
        }
        if ((value is Float || next is Float) && TryOperationDecimal(value, next, op, &result)) {
            value := result
            continue
        }
        switch op {
            case "*":
                result := value * next
                ; 整数乘积溢出时用浮点计算，避免回绕成无关数值。
                if (result is Integer && next != 0 && (next == -1 ? value != 0 && result == value : result // next != value))
                    result := Float(value) * next
                value := result
            case "/":
                ; 整除时不经过双精度，保留超过 2^53 的整数商。
                if (value is Integer && next is Integer && !(value == -9223372036854775808 && next == -1)
                    && Mod(value, next) == 0)
                    value := value // next
                else
                    value /= next
            case "%":
                ; Int64 最小值除以 -1 的商溢出，不能交给原生整数取余。
                value := (value is Integer && next == -1) ? 0 : Mod(value, next)
        }
        CheckOperationNumberRange(value)
    }
    return value
}

ParseUnary(tokens, &pos, skipEval := false) {
    if (pos <= tokens.Length && InStr("+-!", tokens[pos])) {
        sign := tokens[pos++]
        value := ParseUnary(tokens, &pos, skipEval)
        if (skipEval || value == "")
            return ""
        if (sign == "!")
            return OperationIsTruthy(value) ? 0 : 1
        if (sign == "+")
            return value
        if (value is Float && value == 9223372036854775808.0)
            return Integer(-value)
        negated := -value
        return (value < 0 && negated < 0) ? -Float(value) : negated
    }
    return ParsePower(tokens, &pos, skipEval)
}

ParsePower(tokens, &pos, skipEval := false) {
    value := ParseAtom(tokens, &pos, skipEval)
    if (pos <= tokens.Length && tokens[pos] == "^") {
        pos++
        exponent := ParseUnary(tokens, &pos, skipEval)
        if (skipEval || value == "" || exponent == "")
            return ""
        if (exponent == 1)
            return value
        if (exponent == 2 && value is Float && TryOperationDecimal(value, value, "*", &square))
            return square
        approximate := CheckOperationNumberRange(Float(value) ** exponent)
        if (value is Integer && exponent is Integer && exponent >= 0
            && approximate >= -9223372036854775808.0 && approximate < 9223372036854775808.0)
            return value ** exponent
        return approximate
    }
    return value
}

ParseAtom(tokens, &pos, skipEval := false) {
    if (pos > tokens.Length)
        throw OperationExpressionSyntaxError("表达式缺少操作数")
    token := tokens[pos++]

    if (IsNumber(token))
        return ReadOperationNumber(token)
    if (token == "{}")
        return ""
    if (token == "true")
        return 1
    if (token == "false")
        return 0

    if (token == "pi")
        return 4 * ATan(1)
    if (OperationFunctionArity().Has(token))
        return ParseFuncCall(tokens, &pos, token, skipEval)

    if (token == "(" || token == "⌊") {
        value := ParseLogicalOr(tokens, &pos, skipEval)
        closing := (token == "(") ? ")" : "⌋"
        if (pos > tokens.Length || tokens[pos] != closing)
            throw OperationExpressionSyntaxError("表达式缺少右括号", , closing)
        pos++
        return (skipEval || value == "") ? "" : ((token == "⌊") ? RoundOperationNumber(value) : value)
    }

    throw OperationExpressionSyntaxError("表达式包含无效操作数", , token)
}

; 最少、最多参数个数，最大值为 0 表示不限。
OperationFunctionArity() {
    static arity := Map("abs", [1, 1], "max", [1, 0], "min", [1, 0], "round", [1, 2],
        "ceil", [1, 1], "floor", [1, 1], "distance", [4, 4],
        "clock", [3, 3], "timestamp", [1, 1], "sqrt", [1, 1],
        "circumference", [1, 1], "circlearea", [1, 1],
        "angle", [6, 6], "anglerad", [6, 6], "rad", [1, 1], "deg", [1, 1],
        "sin", [1, 1], "cos", [1, 1], "tan", [1, 1], "asin", [1, 1], "acos", [1, 1], "atan", [1, 1],
        "sind", [1, 1], "cosd", [1, 1], "tand", [1, 1], "asind", [1, 1], "acosd", [1, 1], "atand", [1, 1])
    return arity
}

ParseFuncCall(tokens, &pos, name, skipEval := false) {
    firstCall := pos == 2
    if (pos > tokens.Length || tokens[pos] != "(")
        throw OperationExpressionSyntaxError("函数缺少左括号", , name)
    pos++

    args := [ParseLogicalOr(tokens, &pos, skipEval)]
    while (pos <= tokens.Length && tokens[pos] == ",") {
        pos++
        args.Push(ParseLogicalOr(tokens, &pos, skipEval))
    }
    if (pos > tokens.Length || tokens[pos] != ")")
        throw OperationExpressionSyntaxError("函数缺少右括号", , name)
    pos++

    limits := OperationFunctionArity()[name]
    if (args.Length < limits[1] || (limits[2] && args.Length > limits[2]))
        throw OperationExpressionSyntaxError("表达式错误：函数参数数量不正确", , name)
    if (skipEval)
        return ""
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
            CheckOperationNumberRange(distance)
            ; 旧复合表达式仍以两位小数参与后续运算。
            return (firstCall && pos > tokens.Length) ? distance : RoundOperationNumber(distance, 2)
        case "sqrt":
            if (args[1] < 0)
                throw ValueError("平方根的输入不能为负数")
            return Sqrt(args[1])
        case "circumference", "circlearea":
            radius := args[1]
            if (radius < 0)
                throw ValueError("半径不能为负数")
            return CheckOperationNumberRange(4 * ATan(1) * radius * (name == "circumference" ? 2 : radius))
        case "angle", "anglerad":
            return OperationPointAngle(name, args*)
        case "sin", "cos", "tan", "asin", "acos", "atan", "sind", "cosd", "tand", "asind", "acosd", "atand", "rad", "deg":
            return OperationTrig(name, args[1])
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

; 用 BA、BC 的叉积与点积求非定向夹角。分别缩放两条向量，避免乘积溢出。
OperationPointAngle(name, ax, ay, bx, by, cx, cy) {
    x := OperationCoordinateDelta(bx, ax), y := OperationCoordinateDelta(by, ay)
    u := OperationCoordinateDelta(bx, cx), v := OperationCoordinateDelta(by, cy)
    ab := Max(Abs(Float(x)), Abs(Float(y))), cb := Max(Abs(Float(u)), Abs(Float(v)))
    if (!ab || !cb)
        throw ValueError("顶点不能与起始点或终止点重合")
    x /= ab, y /= ab, u /= cb, v /= cb
    radians := DllCall("msvcrt\atan2", "Double", Abs(x*v - y*u), "Double", x*u + y*v, "Cdecl Double")
    return name == "angle" ? OperationTrig("deg", radians) : radians
}

OperationTrig(name, value) {
    static pi := 4 * ATan(1)
    if (name == "rad")
        return value * (pi / 180)
    if (name == "deg")
        return CheckOperationNumberRange(value * (180 / pi))

    degrees := SubStr(name, -1) == "d"
    fn := degrees ? SubStr(name, 1, -1) : name
    if (SubStr(fn, 1, 1) == "a") {
        if (fn != "atan" && (value < -1 || value > 1))
            throw ValueError("反正弦和反余弦的输入范围为 -1 至 1")
        if (degrees && Abs(Float(value)) == 0.5 && fn != "atan")
            return fn == "asin" ? 60 * value : 90 - 60 * value
        radians := fn == "asin" ? ASin(value) : fn == "acos" ? ACos(value) : ATan(value)
        return degrees ? radians * (180 / pi) : radians
    }
    ; 只对确切的直角倍数使用精确值，保留接近奇点的合法输入。
    phase := Mod(value, degrees ? 360 : 2*pi)
    quarter := degrees ? 90 : pi/2
    if (Mod(phase, quarter) == 0) {
        quadrant := Mod(Integer(phase / quarter) + 4, 4)
        if (fn == "tan" && Mod(quadrant, 2))
            throw ValueError("该角度的正切无定义")
        return fn == "sin" ? [0, 1, 0, -1][quadrant+1] : fn == "cos" ? [1, 0, -1, 0][quadrant+1] : 0
    }
    ; 常见特殊角的有理数结果直接返回，避免例如 sin(30°) 向下取整时出现尾差。
    magnitude := Abs(phase)
    sign := phase < 0 ? -1 : 1
    if (fn == "sin" && (magnitude == quarter / 3 || magnitude == 5 * quarter / 3))
        return sign * 0.5
    if (fn == "sin" && (magnitude == 7 * quarter / 3 || magnitude == 11 * quarter / 3))
        return -sign * 0.5
    if (fn == "cos" && (magnitude == 2 * quarter / 3 || magnitude == 10 * quarter / 3))
        return 0.5
    if (fn == "cos" && (magnitude == 4 * quarter / 3 || magnitude == 8 * quarter / 3))
        return -0.5
    if (fn == "tan" && Mod(magnitude, quarter) == quarter / 2)
        return Mod(magnitude, 2 * quarter) < quarter ? sign : -sign
    radians := degrees ? phase * (pi / 180) : value
    return fn == "sin" ? Sin(radians) : fn == "cos" ? Cos(radians) : Tan(radians)
}

; 将可回读的十进制表示拆成有效数字和小数点位置，供算术和舍入共用。
OperationDecimalParts(value, &digits, &point) {
    text := value is Integer ? String(value) : OperationFloatText(value)
    parts := StrSplit(LTrim(text, "-"), "e")
    dot := InStr(parts[1], ".")
    point := (dot ? dot - 1 : StrLen(parts[1])) + (parts.Length > 1 ? Integer(parts[2]) : 0)
    raw := StrReplace(parts[1], ".", "")
    digits := LTrim(raw, "0")
    point -= StrLen(raw) - StrLen(digits)
    digits := RTrim(digits, "0")
}

; 用十进制整数对齐小数点，避免 0.1 + 0.2 的尾差进入取整或取余。
; 对齐后每项至多 18 位，和差仍在 Int64 内；超出范围交回浮点运算。
TryOperationDecimal(a, b, op, &result) {
    if (a == 0 || b == 0)
        return false
    OperationDecimalParts(a, &x, &xp)
    OperationDecimalParts(b, &y, &yp)
    xe := xp - StrLen(x), ye := yp - StrLen(y)
    if (op == "*") {
        if (StrLen(x) + StrLen(y) > 18)
            return false
        n := Integer(x) * Integer(y)
        if ((a < 0) != (b < 0))
            n := -n
        scale := xe + ye
    } else {
        scale := Min(xe, ye)
        if (Max(xp, yp) - scale > 18)
            return false
        left := (a < 0 ? -1 : 1) * Integer(x) * (10 ** (xe - scale))
        right := (b < 0 ? -1 : 1) * Integer(y) * (10 ** (ye - scale))
        switch op {
            case "+": n := left + right
            case "-": n := left - right
            case "%": n := Mod(left, right)
            case "/":
                if (Mod(left, right) == 0)
                    result := left // right
                else if (Max(Abs(left), Abs(right)) < 9007199254740992)
                    result := left / right
                else
                    return false
                return true
        }
    }
    ; 循环小数的末位来自浮点近似，不能当作精确十进制继续放大（如 1/3*3）。
    if (scale < 0 && Abs(n) >= 1e15 && (StrLen(x) > 15 || StrLen(y) > 15))
        return false
    result := scale == 0 || n == 0 ? n : ReadOperationNumber(n "e" scale)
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

    OperationDecimalParts(value, &digits, &point)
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
