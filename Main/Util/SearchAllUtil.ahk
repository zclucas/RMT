#Requires AutoHotkey v2.0

; One instruction produces an actual nested array for the existing array/loop commands.
SearchAllExecute(tableItem, Data, index) {
    MySetGlobalArray(Data.AllSaveName, [])
    attempts := Data.SearchCount == -1 ? 1 : Max(1, Integer(Data.SearchCount))
    loop attempts {
        WaitIfPaused(tableItem, index)
        if (tableItem.Items[index].Killed)
            return ""
        coordinates := SearchAllOnce(tableItem, Data, index)
        if (tableItem.Items[index].Killed)
            return ""
        MySetGlobalArray(Data.AllSaveName, coordinates)
        if (coordinates.Length) {
            WaitIfPaused(tableItem, index)
            if (tableItem.Items[index].Killed)
                return ""
            if (Data.ResultToggle)
                MySetGlobalVariable([Data.ResultSaveName], [Data.TrueValue], false)
            if (Data.TrueMacro != "" && !TryInterceptDebugBranch("Search", "TrueMacro", "", -1))
                RunMacroBodyOnce(tableItem, Data.TrueMacro, index)
            return true
        }
        if (A_Index < attempts || Data.SearchCount == -1)
            InterruptibleSleep(tableItem, index, RandomizeDurationByPercent(Data.SearchInterval, MainSoftData.PreIntervalFloat))
    }
    if (Data.SearchCount == -1)
        return false
    if (Data.ResultToggle)
        MySetGlobalVariable([Data.ResultSaveName], [Data.FalseValue], false)
    if (Data.FalseMacro != "" && !TryInterceptDebugBranch("Search", "FalseMacro", "", -1))
        RunMacroBodyOnce(tableItem, Data.FalseMacro, index)
    return ""
}

SearchAllOnce(tableItem, Data, index) {
    if (!TryGetSearchCoordinate(&x1, tableItem, index, Data.StartPosX)
        || !TryGetSearchCoordinate(&y1, tableItem, index, Data.StartPosY)
        || !TryGetSearchCoordinate(&x2, tableItem, index, Data.EndPosX)
        || !TryGetSearchCoordinate(&y2, tableItem, index, Data.EndPosY))
        throw Error("搜索：无法解析搜索范围")
    if (x2 <= x1 || y2 <= y1)
        throw Error("搜索：搜索范围必须大于零")
    kind := CmdEnumSearch(Data.SearchType)
    isWin := InStr(kind, "窗口") == 1
    hwnds := isWin ? GetHwndList(ResolveBindWindow(tableItem, index, Data.WinInfo), true, tableItem.Items[index].VariableMap) : [0]
    prepared := SearchAllPrepare(tableItem, Data, index, kind)
    allPoints := []
    for hwnd in hwnds {
        WaitIfPaused(tableItem, index)
        if (tableItem.Items[index].Killed)
            return []
        points := SearchAllInRegion(tableItem, Data, index, x1, y1, x2, y2, prepared, hwnd)
        for point in points
            allPoints.Push(point)
    }
    return SearchAllSort(allPoints, Data.AllSort)
}

SearchAllPrepare(tableItem, Data, index, kind) {
    if (kind == "屏幕文本" || kind == "窗口文本") {
        text := ResolveInputText(Data, "SearchText", tableItem, index)
        if (text == "")
            throw Error("搜索：搜索文本不能为空")
        return { IsText: true, Text: text, OcrEngine: OcrEngineValue(Data) }
    }
    if (kind == "屏幕图片" || kind == "屏幕颜色" || kind == "窗口图片" || kind == "窗口颜色") {
        if (OpenCvEnsure() != "")
            throw Error("搜索：OpenCV 插件不可用")
        if (DllCall("RMT_OpenCV.dll\GetApiVersion", "Cdecl Int") < 13)
            throw Error("搜索：请更新 OpenCV 插件并重启软件")
        isColor := InStr(kind, "颜色") != 0
        path := !isColor ? ResolveSearchImagePath(tableItem, index, Data.SearchImagePath, Data) : ""
        color := 0
        if (isColor) {
            value := ResolveSearchColorHex(Data.SearchColor, tableItem, index, Data)
            if (!RegExMatch(value, "i)^[0-9a-f]{6}$"))
                throw Error("搜索：颜色应为六位十六进制值")
            color := Integer("0x" value)
        }
        return {
            IsText: false,
            IsColor: isColor,
            Path: path,
            Color: color,
            ColorMatch: SearchColorMatchOn(Data),
            Adaptive: SearchAdaptiveOn(Data)
        }
    }
    throw Error("搜索：不支持的搜索类型")
}

SearchAllInRegion(tableItem, Data, index, x1, y1, x2, y2, prepared, hwnd) {
    if (prepared.IsText) {
        result := hwnd ? GetWinTextObjArr(hwnd, x1, y1, x2, y2, Data.OCRType, prepared.OcrEngine) : GetScreenTextObjArr(x1, y1, x2, y2, Data.OCRType, prepared.OcrEngine)
        return SearchAllTextPoints(result, prepared.Text, x1, y1)
    }
    handle := DllCall("RMT_OpenCV.dll\SearchAllCapture", "Str", prepared.Path, "Int", x1, "Int", y1,
        "Int", x2 - x1, "Int", y2 - y1, "Int", Data.Similar,
        "Int", prepared.ColorMatch, "Int", prepared.Adaptive,
        "Int", prepared.IsColor, "UInt", prepared.Color, "Int", hwnd, "Cdecl Ptr")
    if (!handle)
        throw Error("搜索：截图或图片匹配失败，请检查图片及搜索范围")
    points := []
    try {
        count := DllCall("RMT_OpenCV.dll\SearchAllCount", "Ptr", handle, "Cdecl Int")
        if (count > 0) {
            buffer := DllCall("RMT_OpenCV.dll\SearchAllPoints", "Ptr", handle, "Cdecl Ptr")
            points.Capacity := count
            offset := 0
            loop count {
                if ((A_Index & 4095) == 0) {
                    WaitIfPaused(tableItem, index)
                    if (tableItem.Items[index].Killed)
                        return []
                }
                points.Push([NumGet(buffer, offset, "Int"), NumGet(buffer, offset + 4, "Int")])
                offset += 8
            }
        }
    } finally DllCall("RMT_OpenCV.dll\SearchAllRelease", "Ptr", handle, "Cdecl")
    return points
}

SearchAllTextPoints(result, pattern, x1, y1) {
    points := []
    if (!IsObject(result))
        return points
    for value in ToolOcrLayout.Groups(result) {
        start := 1
        while (start <= StrLen(value.text) + 1 && RegExMatch(value.text, pattern, &match, start)) {
            if (match.Len > 0)
                points.Push(ToolOcrLayout.MatchPoint(value, match.Pos - 1, match.Len, x1, y1))
            start := match.Pos + Max(1, match.Len)
        }
    }
    return points
}

; Bottom-up merge sort with ping-pong pre-allocated buffers avoids reallocations on large result sets.
SearchAllSort(points, order) {
    order := CurrentCommandChoice(order, ["上下左右", "上下右左", "下上左右", "下上右左"])
    len := points.Length
    if (len < 2)
        return points
    axis := 2
    other := 3 - axis
    primaryDirection := order == "下上左右" || order == "下上右左" ? -1 : 1
    secondaryDirection := order == "上下右左" || order == "下上右左" ? -1 : 1
    src := points
    dst := []
    dst.Length := len
    width := 1
    limit := len + 1
    while (width < len) {
        start := 1
        out := 1
        while (start <= len) {
            left := start, mid := Min(start + width, limit)
            right := mid, finish := Min(start + width * 2, limit)
            while (left < mid || right < finish) {
                takeLeft := right >= finish
                if (!takeLeft && left < mid) {
                    pLeft := src[left], pRight := src[right]
                    primary := pLeft[axis] - pRight[axis]
                    takeLeft := primary * primaryDirection < 0
                        || (primary == 0 && (pLeft[other] - pRight[other]) * secondaryDirection <= 0)
                }
                dst[out++] := src[takeLeft ? left++ : right++]
            }
            start := finish
        }
        tmp := src, src := dst, dst := tmp
        width *= 2
    }
    return src
}
