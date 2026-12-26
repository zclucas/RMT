#Requires AutoHotkey v2.0
#Include SearchAllUtil.ahk

SearchOnTrigger(tableItem, cmdStr, index) {
    cmdName := StrSplit(cmdStr, "_")[1]
    Data := GetMacroCMDData(cmdName)
    SearchDebugLog(Format("搜索命令触发 cmd={} type={} count={}", cmdStr, Data.SearchType, Data.SearchCount))
    res := SearchExecute(tableItem, Data, index)
    return (res == false && res != "") ? [cmdStr] : ""
}

; 新指令仅解析完整路径引用，旧配置保留裸变量名查找。
ResolveSearchImagePath(tableItem, index, pathText, data := 0) {
    pathText := Trim(String(pathText))
    if (pathText == "")
        return ""

    if (IsVariableReference(pathText, &name)) {
        if (TryGetUserDefinedVarValue(&resolved, tableItem, index, name))
            pathText := Trim(String(resolved))
    } else if (!UsesExplicitVarRefs(data, "SearchImagePath") && TryGetUserDefinedVarValue(&resolved, tableItem, index, pathText))
        pathText := Trim(String(resolved))
    return RmtPaths.Native(pathText)
}

; 仅查用户定义变量（局部/全局），不含数字、内置变量等特殊解析
TryGetUserDefinedVarValue(&Value, tableItem, index, varName) {
    varName := Trim(String(varName))
    if (varName == "")
        return false
    if (IsObject(tableItem) && tableItem.Items.Has(index)) {
        item := tableItem.Items[index]
        if (item && item.VariableMap.Has(varName)) {
            Value := item.VariableMap[varName]
            return true
        }
    }
    static missing := {}
    resolved := MySoftData.VariableMap.Get(varName, missing)
    if (resolved != missing) {
        Value := resolved
        return true
    }
    return false
}

; 新搜索显式保存模式；旧指令按原名称及多目标数据推断，切换后不再受旧名称限制。
SearchModeValue(data, legacyKind := "") {
    has(field) => data is Map ? data.Has(field) : data.HasOwnProp(field)
    value(field) => data is Map ? data[field] : data.%field%
    if (has("SearchMode") && IsNumber(value("SearchMode")) && value("SearchMode") == Integer(value("SearchMode")) && value("SearchMode") >= 0 && value("SearchMode") <= 2)
        return Integer(value("SearchMode"))
    key := has("SerialStr") ? GetCommandKey(RegExReplace(value("SerialStr"), "\d+$")) : legacyKind
    if (key == "")
        key := legacyKind
    if (key == "搜索All" || Type(data) == "SearchAllData")
        return 1
    if (key == "搜索Combo" || Type(data) == "SearchComboData"
        || (has("SearchTargetArr") && value("SearchTargetArr") is Array && value("SearchTargetArr").Length > 0))
        return 2
    return 0
}

SearchModeNames() => ["单目标匹配一个", "单目标匹配全部", "多目标匹配"]

; 组合搜索用目标数组，单目标搜索使用指令自身的目标字段。
GetSearchTargetArr(Data) {
    if (SearchModeValue(Data) == 2) {
        if (!(Data.SearchTargetArr is Array) || !Data.SearchTargetArr.Length)
            throw ValueError(GetLang("组合搜索目标不能为空"))
        return Data.SearchTargetArr
    }
    return [SearchTargetCopy(Data)]
}

; 目标只复制目标条件，避免把指令类或嵌套目标数组写进目标。
SearchTargetCopy(Data) {
    t := {
        SearchType:   ObjHasOwnProp(Data, "SearchType") ? CmdEnumSearch(Data.SearchType) : "屏幕图片",
        WinInfo:      ObjHasOwnProp(Data, "WinInfo") ? Data.WinInfo : "",
        SearchColor:  ObjHasOwnProp(Data, "SearchColor") ? Data.SearchColor : "FFFFFF",
        SearchText:   ObjHasOwnProp(Data, "SearchText") ? Data.SearchText : "",
        SearchImagePath: ObjHasOwnProp(Data, "SearchImagePath") ? Data.SearchImagePath : "",
        Similar:      ObjHasOwnProp(Data, "Similar") ? Data.Similar : 90,
        MultiPointData: ObjHasOwnProp(Data, "MultiPointData") && IsObject(Data.MultiPointData) ? Data.MultiPointData : [],
        MultiPointSeedData: ObjHasOwnProp(Data, "MultiPointSeedData") && IsObject(Data.MultiPointSeedData) ? Data.MultiPointSeedData : [],
        SuperMultiPointSeedData: ObjHasOwnProp(Data, "SuperMultiPointSeedData") && IsObject(Data.SuperMultiPointSeedData) ? Data.SuperMultiPointSeedData : [],
        SuperMultiPointIgnoreData: SearchSuperMultiPointIgnoreData(Data),
        MultiPointTolerance: ObjHasOwnProp(Data, "MultiPointTolerance") ? Data.MultiPointTolerance : 8,
        SuperMultiPointTolerance: ObjHasOwnProp(Data, "SuperMultiPointTolerance") ? Data.SuperMultiPointTolerance : 8,
        MultiPointMode: ObjHasOwnProp(Data, "MultiPointMode") ? Data.MultiPointMode : "",
        OCRType:      ObjHasOwnProp(Data, "OCRType") ? Data.OCRType : 1,
        OcrEngine:    OcrEngineValue(Data),
        SearchImageType: ObjHasOwnProp(Data, "SearchImageType") ? Data.SearchImageType : SearchImageDefaultType(),
        ColorMatch:   SearchColorMatchOn(Data) ? 1 : 0,
        Adaptive:     ObjHasOwnProp(Data, "Adaptive") ? Data.Adaptive : 0,
        StartPosX:    ObjHasOwnProp(Data, "StartPosX") ? Data.StartPosX : 0,
        StartPosY:    ObjHasOwnProp(Data, "StartPosY") ? Data.StartPosY : 0,
        EndPosX:      ObjHasOwnProp(Data, "EndPosX") ? Data.EndPosX : A_ScreenWidth,
        EndPosY:      ObjHasOwnProp(Data, "EndPosY") ? Data.EndPosY : A_ScreenHeight
    }
    if (Data.HasOwnProp("ExplicitVarRefs"))
        t.ExplicitVarRefs := Data.ExplicitVarRefs
    return t
}

; 满足个数归一：-1/非法 → 所有目标
GetSatisfyCount(Data, targets) {
    n := ObjHasOwnProp(Data, "SatisfyCount") ? Data.SatisfyCount : -1
    if (!IsNumber(n) || Integer(n) < 1)
        return targets.Length
    return Min(Integer(n), targets.Length)
}

SearchExecute(tableItem, Data, index) {
    searchMode := SearchModeValue(Data)
    if (searchMode == 1)
        return SearchAllExecute(tableItem, Data, index)
    if (searchMode == 2 && Data.HasOwnProp("AllSaveName") && Data.AllSaveName != "")
        MySetGlobalArray(Data.AllSaveName, [])
    targets := GetSearchTargetArr(Data)
    satisfyCount := GetSatisfyCount(Data, targets)

    if (Data.SearchCount == -1) {
        WaitIfPaused(tableItem, index)
        item := tableItem.Items[index]
        if (item && item.Killed)
            return
        isLoopFound := SearchRoundOnce(tableItem, Data, index, targets, satisfyCount, searchMode)
        if (item && item.Killed)
            return
        if (isLoopFound)
            SearchTimingMarkSucceeded(tableItem, Data)
        if (!isLoopFound) {
            FloatInterval := RandomizeDurationByPercent(Data.SearchInterval, MainSoftData.PreIntervalFloat)
            InterruptibleSleep(tableItem, index, FloatInterval)
        }
        return isLoopFound
    }
    else {
        loop Data.SearchCount {
            WaitIfPaused(tableItem, index)

            item := tableItem.Items[index]
            if (item && item.Killed)
                return

            isFound := SearchRoundOnce(tableItem, Data, index, targets, satisfyCount, searchMode)
            if (isFound) {
                SearchTimingMarkSucceeded(tableItem, Data)
                return
            }

            if (Data.SearchCount > A_Index) {
                FloatInterval := RandomizeDurationByPercent(Data.SearchInterval, MainSoftData.PreIntervalFloat)
                InterruptibleSleep(tableItem, index, FloatInterval)
            }
        }

        if (Data.ResultToggle) {
            MySetGlobalVariable([Data.ResultSaveName], [Data.FalseValue], false)
        }

        if (Data.FalseMacro == "")
            return
        ; 调试步入拦截：假分支（非空）仅判定不执行体；返回 "" 阻断 Search(-1) 重插
        if (TryInterceptDebugBranch("Search", "FalseMacro", "", -1))
            return ""
        RunMacroBodyOnce(tableItem, Data.FalseMacro, index)
    }
}

SearchTimingMarkSucceeded(tableItem, Data) {
    if (!IsObject(tableItem) || !ObjHasOwnProp(tableItem, "ImageSearchTestTiming"))
        return
    timing := tableItem.ImageSearchTestTiming
    if (IsObject(timing) && timing.SerialStr == Data.SerialStr)
        timing.Succeeded := true
}

; §15.1 一轮搜索：遍历所有目标，统计满足个数；满足时执行动作（含 TrueMacro 一次）并返回 true
SearchRoundOnce(tableItem, Data, index, targets, satisfyCount, searchMode := -1) {
    if (searchMode < 0)
        searchMode := SearchModeValue(Data)
    foundCount := 0
    allResX := [], allResY := [], allResHwnd := [], allImagePath := [], allIsWin := []
    for ti, target in targets {
        ResXList := [], ResYList := [], ResHwndList := []
        found := SearchOnceTarget(tableItem, Data, target, index, &ResXList, &ResYList, &ResHwndList, &imagePath)
        if (found) {
            foundCount++
            searchType := CmdEnumSearch(target.SearchType)
            isWin := searchType == "窗口图片" || searchType == "窗口颜色" || searchType == "窗口文本"
            imgPath := searchType == "屏幕图片" ? imagePath : ""
            for j, rx in ResXList {
                allResX.Push(rx)
                allResY.Push(ResYList[j])
                allResHwnd.Push(ResHwndList.Length >= j ? ResHwndList[j] : 0)
                allImagePath.Push(imgPath)
                allIsWin.Push(isWin)
            }
        }
        if (foundCount >= satisfyCount)
            break
    }

    if (foundCount < satisfyCount) {
        SearchDebugLog(Format("搜索轮次未满足 found={} need={} targets={}", foundCount, satisfyCount, targets.Length))
        return false
    }

    SearchDebugLog(Format("搜索轮次满足 found={} need={} positions={}", foundCount, satisfyCount, allResX.Length))
    if (searchMode == 2 && Data.HasOwnProp("AllSaveName") && Data.AllSaveName != "") {
        points := []
        for i, x in allResX
            points.Push([x, allResY[i]])
        MySetGlobalArray(Data.AllSaveName, SearchAllSort(points, Data.AllSort))
    }
    ApplySearchActions(tableItem, Data, index, allResX, allResY, allResHwnd, allImagePath, allIsWin)
    return true
}

; 兼容手填坐标的首尾空格，先保留可能含空格的旧变量名。
TryGetSearchCoordinate(&value, tableItem, index, input) {
    name := Trim(input)
    if (name != input && TryGetTabVarValue(&value, tableItem, index, input, false))
        return true
    if (IsVariableReference(name, &key))
        return TryGetTabVarValue(&value, tableItem, index, Trim(key), true, false)
    return TryGetTabVarValue(&value, tableItem, index, name)
}

; 单目标搜索（§15.1 拆分：只搜索收集，不执行动作/TrueMacro）
SearchOnceTarget(tableItem, Data, target, index, &ResXList, &ResYList, &ResHwndList, &imagePath) {
    ; 获取坐标变量（目标各自独立）
    HasX1 := TryGetSearchCoordinate(&X1, tableItem, index, target.StartPosX)
    HasY1 := TryGetSearchCoordinate(&Y1, tableItem, index, target.StartPosY)
    HasX2 := TryGetSearchCoordinate(&X2, tableItem, index, target.EndPosX)
    HasY2 := TryGetSearchCoordinate(&Y2, tableItem, index, target.EndPosY)
    if (!HasX1 || !HasX2 || !HasY1 || !HasY2) {
        SearchDebugLog(Format("搜索坐标解析失败 startX={} startY={} endX={} endY={}"
            , target.StartPosX, target.StartPosY, target.EndPosX, target.EndPosY))
        return
    }

    Text := ResolveInputText(target, "SearchText", tableItem, index)
    ImagePath := ResolveSearchImagePath(tableItem, index, target.SearchImagePath, target)
    SearchDebugLog(Format("搜索单次 type={} 范围=({},{})-({},{}) 图片={} 文本={}"
        , target.SearchType, X1, Y1, X2, Y2, ImagePath, Text))

    ResX := 0, ResY := 0
    ResXList := [], ResYList := [], ResHwndList := []
    ; 只累计搜索Pro当前测试指令的搜索耗时，不包含间隔、鼠标动作及后续指令。
    timing := ObjHasOwnProp(tableItem, "ImageSearchTestTiming") ? tableItem.ImageSearchTestTiming : ""
    if (!IsObject(timing) || timing.SerialStr != Data.SerialStr)
        timing := ""
    if (IsObject(timing)) {
        started := 0
        DllCall("QueryPerformanceCounter", "Int64*", &started)
    }
    try {
        try {
            found := DoSearch(target, X1, Y1, X2, Y2, Text, ImagePath, &ResX, &ResY, &ResXList, &ResYList, &ResHwndList, tableItem, index)
        } finally {
            if (IsObject(timing)) {
                ended := 0
                DllCall("QueryPerformanceCounter", "Int64*", &ended)
                timing.Ticks += ended - started
                timing.Count += 1
            }
        }
    } catch as e {
        SearchDebugLog(Format("搜索异常 Message={} Extra={} What={} File={} Line={}"
            , e.Message, e.Extra, e.What, e.File, e.Line))
        return false
    }

    SearchDebugLog(Format("搜索单次结果 found={} positions={}", found, ResXList.Length))
    return found
}

DoSearch(Data, X1, Y1, X2, Y2, Text, ImagePath, &ResX, &ResY, &ResXList, &ResYList, &ResHwndList, tableItem := "", index := 0) {
    CoordMode("Pixel", "Screen")
    ResX := 0, ResY := 0, found := false
    ResXList := [], ResYList := [], ResHwndList := []
    searchType := CmdEnumSearch(Data.SearchType)
    isWin := searchType == "窗口图片" || searchType == "窗口颜色" || searchType == "窗口文本"

    if (isWin) {
        variables := IsObject(tableItem) && tableItem.Items.Has(index) ? tableItem.Items[index].VariableMap : Map()
        hwndList := GetHwndList(ResolveBindWindow(tableItem, index, Data.WinInfo), true, variables)   ; §22 绑定窗口替换
    }

    if (searchType == "屏幕图片") {
        found := SearchImage(Data, X1, Y1, X2, Y2, ImagePath, &ResX, &ResY)
    }
    else if (searchType == "屏幕颜色") {
        found := SearchColor(Data, X1, Y1, X2, Y2, &ResX, &ResY, tableItem, index)
    }
    else if (searchType == "屏幕文本") {
        found := SearchText(Data, X1, Y1, X2, Y2, &ResX, &ResY, Text)
    }
    else if (searchType == "窗口图片") {
        found := SearchWinImage(Data, hwndList, X1, Y1, X2, Y2, ImagePath, &ResXList, &ResYList, &ResHwndList)
    }
    else if (searchType == "窗口颜色") {
        found := SearchWinColor(Data, hwndList, X1, Y1, X2, Y2, &ResXList, &ResYList, &ResHwndList, tableItem, index)
    }
    else if (searchType == "窗口文本") {
        found := SearchWinText(Data, hwndList, X1, Y1, X2, Y2, Text, &ResXList, &ResYList, &ResHwndList)
    }

    if (!isWin) {
        ResXList := [ResX]
        ResYList := [ResY]
    }

    return found
}

; 设置中的全局图片识别自适应开关（跨分辨率找图）
SearchMultiPointOn(Data) {
    if (SearchMatchMode(Data) != "multi")
        return false
    return ObjHasOwnProp(Data, "MultiPointData") && IsObject(Data.MultiPointData)
        && Data.MultiPointData.Length >= 1
}

SearchMultiPointSuperOn(Data) {
    if (SearchMatchMode(Data) != "super")
        return false
    return SearchSuperMultiPointSeedData(Data).Length >= 1
}

SearchSuperMultiPointSeedData(Data) {
    if (ObjHasOwnProp(Data, "SuperMultiPointSeedData") && IsObject(Data.SuperMultiPointSeedData))
        return Data.SuperMultiPointSeedData
    return []
}

SearchSuperMultiPointIgnoreData(Data) {
    return ObjHasOwnProp(Data, "SuperMultiPointIgnoreData")
        ? String(Data.SuperMultiPointIgnoreData) : ""
}


SearchMatchMode(Data) {
    points := ObjHasOwnProp(Data, "MultiPointData") && IsObject(Data.MultiPointData)
        ? Data.MultiPointData : []
    seeds := SearchSuperMultiPointSeedData(Data)
    mode := ObjHasOwnProp(Data, "MultiPointMode") ? Data.MultiPointMode : ""
    if (mode == "super")
        return seeds.Length > 0 ? "super" : ""
    if (mode == "multi")
        return points.Length > 0 ? "multi" : ""
    return ""
}

SearchMultiPointColorTolerance(Data) {
    similar := IsNumber(Data.Similar) ? Number(Data.Similar) : 90
    return Max(0, Min(255, Integer(255 * (100 - similar) / 100)))
}

BuildMultiPointText(points) {
    if (!IsObject(points) || points.Length < 1)
        return ""
    text := ""
    for point in points {
        if (!IsObject(point) || !ObjHasOwnProp(point, "X") || !ObjHasOwnProp(point, "Y")
            || !ObjHasOwnProp(point, "Color"))
            return ""
        raw := String(point.Color)
        first := SubStr(raw, 1, 1)
        if (first == "#")
            raw := SubStr(raw, 2)
        else if (first == "0" && (SubStr(raw, 2, 1) == "x" || SubStr(raw, 2, 1) == "X"))
            raw := SubStr(raw, 3)
        color := StrUpper(raw)
        if (StrLen(color) != 6 || !RegExMatch(color, "^[0-9A-F]{6}$") || !IsNumber(point.X) || !IsNumber(point.Y))
            return ""
        text .= (text == "" ? "" : ";") Integer(point.X) "," Integer(point.Y) "," color
    }
    return text
}


SearchColorMatchOn(Data) {
    return ObjHasOwnProp(Data, "ColorMatch") && (Data.ColorMatch == 1 || Data.ColorMatch == "true")
}

SearchAdaptiveOn(Data) {
    ; 所有搜索目标统一使用全局设置，忽略旧指令中的 Adaptive 字段。
    if (!IsSet(MainSoftData) || !MainSoftData.HasProp("SearchImageAdaptive"))
        return false
    v := MainSoftData.SearchImageAdaptive
    if (IsNumber(v))
        return Integer(v) != 0
    return (v == true || v == "true" || v == 1)
}

SearchImage(Data, X1, Y1, X2, Y2, ImagePath, &ResX, &ResY) {
    if (SearchMultiPointSuperOn(Data)) {
        if (!MultiPointSuperApiReady()) {
            SearchDebugLog("超多点匹配不可用：OpenCV 插件不支持超多点接口")
            return false
        }
        seeds := BuildMultiPointText(SearchSuperMultiPointSeedData(Data))
        tolerance := ObjHasOwnProp(Data, "SuperMultiPointTolerance")
            ? Data.SuperMultiPointTolerance : SearchMultiPointColorTolerance(Data)
        ignoreData := SearchSuperMultiPointIgnoreData(Data)
        ret := seeds != "" ? FindScreenImageMultiPointSuper(&ResX, &ResY, ImagePath, X1, Y1, X2, Y2
            , Data.Similar, seeds, tolerance, ignoreData) : -4
        if (ret != 1)
            SearchDebugLog(Format("超多点匹配未命中 区域=({},{})-({},{}) 基准点数={} 返回={} 详情={}"
                , X1, Y1, X2, Y2, SearchSuperMultiPointSeedData(Data).Length, ret, GetImageLastErrorText()))
        return ret == 1
    }
    if (SearchMultiPointOn(Data)) {
        if (!MultiPointApiReady()) {
            SearchDebugLog("多点找图不可用：OpenCV 插件不支持多点接口")
            return false
        }
        points := BuildMultiPointText(Data.MultiPointData)
        ret := points != "" ? FindScreenImageMultiPoint(&ResX, &ResY, ImagePath, X1, Y1, X2, Y2
            , 100, points, SearchMultiPointColorTolerance(Data)) : -4
        if (ret != 1)
            SearchDebugLog(Format("多点找图未命中 区域=({},{})-({},{}) 点数={} 返回={} 详情={}"
                , X1, Y1, X2, Y2, Data.MultiPointData.Length, ret, GetImageLastErrorText()))
        return ret == 1
    }

    if (RuntimeChoice.Key("SearchImageType", SearchImageDefaultType()) == "OpenCV") {
        ocvReason := OpenCvEnsure()
        if (ocvReason != "") {
            ; 失败原因已由 OpenCvEnsure 写进日志；主进程首次加载失败时另行提示
            SearchDebugLog(Format("找图失败：OpenCV 不可用（{}）", ocvReason), "opencv")
            return false
        }
        return FindScreenImage(&ResX, &ResY, ImagePath, X1, Y1, X2, Y2, Data.Similar, SearchAdaptiveOn(Data), SearchColorMatchOn(Data))
    }
    else {
        Similar := Integer(-2.55 * Data.Similar + 255)
        SearchInfo := Format("*{} *w0 *h0 {}", Similar, ImagePath)
        return ImageSearch(&ResX, &ResY, X1, Y1, X2, Y2, SearchInfo)
    }
}

ResolveSearchColorHex(value, tableItem, index, data := 0) {
    ; 先处理颜色字面值，避免变量解析把 0xRRGGBB 当成数值转成十进制。
    if (RegExMatch(Trim(String(value)), "i)^(?:#|0x)?[0-9a-f]{6}$"))
        return SearchColorHex(value)
    variables := IsObject(tableItem) && tableItem.Items.Has(index) ? tableItem.Items[index].VariableMap : Map()
    if (UsesExplicitVarRefs(data, "SearchColor") && !IsVariableReference(value, &name))
        return SearchColorHex(value)
    return SearchColorHex(TryGetVarValue(&resolved, value, false, variables) ? resolved : value)
}

SearchColor(Data, X1, Y1, X2, Y2, &ResX, &ResY, tableItem := "", index := 0) {
    hex := ResolveSearchColorHex(Data.SearchColor, tableItem, index, Data)
    if (!RegExMatch(hex, "i)^[0-9a-f]{1,6}$"))
        return false
    color := Integer("0x" hex)
    Similar := Integer(-2.55 * Data.Similar + 255)
    return PixelSearch(&ResX, &ResY, X1, Y1, X2, Y2, color, Similar)
}

SearchText(Data, X1, Y1, X2, Y2, &ResX, &ResY, Text) {
    return FindScreenText(&ResX, &ResY, X1, Y1, X2, Y2, Text, Data.OCRType, OcrEngineValue(Data))
}

SearchWinImage(Data, hwndList, X1, Y1, X2, Y2, ImagePath, &ResXList, &ResYList, &ResHwndList) {
    useSuperMultiPoint := SearchMultiPointSuperOn(Data)
    useMultiPoint := !useSuperMultiPoint && SearchMultiPointOn(Data)
    if (useSuperMultiPoint && !MultiPointSuperApiReady()) {
        SearchDebugLog("超多点匹配不可用：OpenCV 插件不支持超多点接口")
        return false
    }
    if (useMultiPoint && !MultiPointApiReady()) {
        SearchDebugLog("多点找图不可用：OpenCV 插件不支持多点接口")
        return false
    }
    superSeedText := useSuperMultiPoint ? BuildMultiPointText(SearchSuperMultiPointSeedData(Data)) : ""
    superTol := ObjHasOwnProp(Data, "SuperMultiPointTolerance")
        ? Data.SuperMultiPointTolerance : SearchMultiPointColorTolerance(Data)
    superIgnoreData := useSuperMultiPoint ? SearchSuperMultiPointIgnoreData(Data) : ""
    multiPointText := useMultiPoint ? BuildMultiPointText(Data.MultiPointData) : ""
    multiPointTol := useMultiPoint ? SearchMultiPointColorTolerance(Data) : 0
    adaptive := SearchAdaptiveOn(Data)
    colorMatch := SearchColorMatchOn(Data)

    found := false
    ResXList := [], ResYList := [], ResHwndList := []
    for i, hwnd in hwndList {
        ResX := 0, ResY := 0
        if (useSuperMultiPoint)
            isFound := superSeedText != "" ? FindWinImageMultiPointSuper(&ResX, &ResY, ImagePath, hwnd
                , X1, Y1, X2, Y2, Data.Similar, superSeedText, superTol, superIgnoreData) == 1 : false
        else if (useMultiPoint)
            isFound := multiPointText != "" ? FindWinImageMultiPoint(&ResX, &ResY, ImagePath, hwnd
                , X1, Y1, X2, Y2, 100, multiPointText, multiPointTol) == 1 : false
        else
            isFound := FindWinImage(&ResX, &ResY, ImagePath, hwnd, X1, Y1, X2, Y2, Data.Similar, adaptive, colorMatch)
        if (isFound) {
            found := true
            ResHwndList.Push(hwnd)
            ResXList.Push(ResX)
            ResYList.Push(ResY)
        }
    }
    return found
}

SearchWinColor(Data, hwndList, X1, Y1, X2, Y2, &ResXList, &ResYList, &ResHwndList, tableItem := "", index := 0) {
    found := false
    ColorStr := ResolveSearchColorHex(Data.SearchColor, tableItem, index, Data)
    ResXList := [], ResYList := [], ResHwndList := []
    for i, hwnd in hwndList {
        ResX := 0, ResY := 0
        isFound := FindWinColor(&ResX, &ResY, ColorStr, hwnd, X1, Y1, X2, Y2, Data.Similar)
        if (isFound) {
            found := true
            ResHwndList.Push(hwnd)
            ResXList.Push(ResX)
            ResYList.Push(ResY)
        }
    }
    return found
}

SearchWinText(Data, hwndList, X1, Y1, X2, Y2, searchText, &ResXList, &ResYList, &ResHwndList) {
    found := false
    ocrEngine := OcrEngineValue(Data)
    ResXList := [], ResYList := [], ResHwndList := []
    for i, hwnd in hwndList {
        ResX := 0, ResY := 0
        isFound := FindWinText(&ResX, &ResY, hwnd, X1, Y1, X2, Y2, searchText, Data.OCRType, ocrEngine)
        if (isFound) {
            found := true
            ResHwndList.Push(hwnd)
            ResXList.Push(ResX)
            ResYList.Push(ResY)
        }
    }
    return found
}

; §15.1 整体满足后的动作：对所有找到位置执行鼠标动作 + 结果/坐标变量，TrueMacro 只执行一次
ApplySearchActions(tableItem, Data, index, ResXList, ResYList, ResHwndList, ImagePathList, IsWinList) {
    CoordMode("Mouse", "Screen")
    SendMode("Event")
    ; 界面速度 0~100（越大越快），由 MouseMoveUtil 按按键类型换算
    Speed := Data.Speed

    loop ResXList.Length {
        WaitIfPaused(tableItem, index)
        if (tableItem.Items[index].Killed)
            return ""
        ResX := ResXList[A_Index]
        ResY := ResYList[A_Index]
        Pos := [ResX, ResY]
        hwnd := ResHwndList.Length >= A_Index ? ResHwndList[A_Index] : 0
        isWin := IsWinList.Length >= A_Index ? IsWinList[A_Index] : false

        ; 计算图片中心点（屏幕图片搜索）
        if (ImagePathList.Length >= A_Index && ImagePathList[A_Index] != "") {
            imageSize := GetImageSize(ImagePathList[A_Index])
            Pos := [ResX + imageSize[1] / 2, ResY + imageSize[2] / 2]
        }

        ; 保存结果变量
        if (Data.ResultToggle) {
            MySetGlobalVariable([Data.ResultSaveName], [Data.TrueValue], false)
        }

        ; 保存坐标变量
        if (Data.CoordToogle) {
            MySetGlobalVariable([Data.CoordXName], [Pos[1]], false)
            MySetGlobalVariable([Data.CoordYName], [Pos[2]], false)
        }

        ; 坐标浮点处理
        Pos[1] := RandomizeValueByOffset(Pos[1], MainSoftData.CoordXFloat)
        Pos[2] := RandomizeValueByOffset(Pos[2], MainSoftData.CoordYFloat)

        ; 执行鼠标动作
        DoMouseAction(tableItem, Data, index, Pos, hwnd, Speed, isWin)
    }

    ; 执行成功宏
    if (Data.TrueMacro == "")
        return true

    ; 调试步入拦截：真分支（非空）仅判定不执行体；返回 true 伪装「已找到」阻断 Search(-1) 重插
    if (TryInterceptDebugBranch("Search", "TrueMacro", "", -1))
        return true
    RunMacroBodyOnce(tableItem, Data.TrueMacro, index)
    return true
}

DoMouseAction(tableItem, Data, index, Pos, hwnd, Speed, isWin) {
    keyMode := GetMacroInputBackend(tableItem, index)

    mouseAct := CmdEnumMouseAct(Data.MouseActionType)
    if (!isWin && (mouseAct == "移动至目标" || mouseAct == "移动至目标点击1次" || mouseAct == "移动至目标点击2次" || mouseAct == "仅移动" || mouseAct == "移动并左击" || mouseAct == "移动至目标右键点击1次")) {
        SearchMouseActionByStrategy(keyMode, mouseAct, Pos[1], Pos[2], Speed, Data.ClickCount)
        return
    }

    if (!isWin)
        return
    targetWin := "ahk_id " hwnd
    lParam := (Pos[2] << 16) | (Pos[1] & 0xFFFF)

    if (mouseAct == "仅移动") {
        PostMessage 0x200, 0, lParam, , targetWin
        return
    }
    if (mouseAct == "移动并左击" || mouseAct == "移动至目标右键点击1次") {
        right := mouseAct == "移动至目标右键点击1次"
        loop Max(1, Integer(Data.ClickCount)) {
            PostMessage right ? 0x204 : 0x201, right ? 2 : 1, lParam, , targetWin
            Sleep 30
            PostMessage right ? 0x205 : 0x202, 0, lParam, , targetWin
            Sleep 30
        }
        return
    }

    if (mouseAct == "移动至目标点击2次") {
        ; 窗口后台双击：down / up / dblclk / up，缺 WM_LBUTTONDBLCLK 只会被当成两次单击
        PostMessage 0x201, 1, lParam, , targetWin
        Sleep 20
        PostMessage 0x202, 0, lParam, , targetWin
        Sleep 40
        PostMessage 0x203, 1, lParam, , targetWin
        Sleep 20
        PostMessage 0x202, 0, lParam, , targetWin
    }
    else if (mouseAct == "移动至目标点击1次") {
        PostMessage 0x203, 1, lParam, , targetWin
        Sleep 50
        PostMessage 0x202, 0, lParam, , targetWin
    }
    else if (mouseAct == "移动至目标") {
        PostMessage 0x201, 1, lParam, , targetWin
        Sleep 50
        PostMessage 0x202, 0, lParam, , targetWin
    }
}
