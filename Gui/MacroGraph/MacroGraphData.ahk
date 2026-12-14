#Requires AutoHotkey v2.0

; ============================================================================
; MacroGraphGui 职能拆分 —— 数据 / 持久化 / 解析
;
; 节点克隆（移动Pro/搜索/分支子图深拷贝）、图结构保存与复原、CurCMD 解析与重建。
; 方法体保持原样，this 仍为 MacroGraphGui 实例，通过 _GraftMacroGraphMixin
; 嫁接到 MacroGraphGui.Prototype。
; ============================================================================

; 解析结果对象基类：让普通对象同时支持 d.fixedProp（点）与 d["dynKey" i]（中括号）访问。
; AHK v2 的对象字面量默认不支持中括号取值（无 __Item），会抛 "no property named __Item"，
; 导致 _CopyCommandDataToNodeFields 里 d["toggle" i]:=... 静默失败（被 _ParseNodeCommand 的 try 吞掉），
; 进而变量/运算等节点解析恒为默认值。设此基类后中括号读写统一映射到自身属性。
class MGParseObjBase {
    __Item[key] {
        get => this.HasOwnProp(key) ? this.%key% : ""
        set => this.%key% := value
    }
}

class MacroGraphDataMixin {
    ; 克隆一个移动Pro序列：新建序列码并把源数据各字段复制过去，返回新的 CurCMD(序列码)
    _CloneMMPro(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("鼠标")
        newData := MMProData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                for field, value in src.OwnProps() {
                    if (field != "SerialStr")
                        newData.%field% := value
                }
            }
        }
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 克隆一个搜索/搜索Pro序列：新建序列码并把源数据各字段复制过去，返回新的 CurCMD(序列码)
    _CloneSearch(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("搜索")
        newData := SearchData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                newData.SearchMode := SearchModeValue(src)
                ; 逐属性复制（SerialStr 保持新序列码）
                for prop in src.OwnProps() {
                    if (prop == "SerialStr")
                        continue
                    newData.%prop% := src.%prop%
                }
            }
        }
        ; 真/假分支子图需深拷贝出独立序列码，避免粘贴后两个搜索共享同一分支子图
        newData.TrueMacro := this._CloneBranchContent(newData.HasOwnProp("TrueMacro") ? newData.TrueMacro : "")
        newData.FalseMacro := this._CloneBranchContent(newData.HasOwnProp("FalseMacro") ? newData.FalseMacro : "")
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 深拷贝分支内容：图形开始节点走图克隆；线性宏则逐条克隆指令（嵌套如果/搜索等）
    _CloneBranchContent(macroStr) {
        if (macroStr == "")
            return ""
        branch := SplitCompareBranchTail(macroStr)
        SplitSerialTextAndNumbers(branch.Body, &t0, &n0)
        if (t0 == GetLangKey("图形开始节点") && RegExMatch(n0, "^\d+$")) {
            graph := this._CloneBranchGraph(branch.Body)
            return AppendCompareBranchTail(graph, this._CloneNodeCurCMD(branch.Tail))
        }
        cmdArr := SplitMacro(macroStr)
        newArr := []
        for cmd in cmdArr {
            if (cmd != "")
                newArr.Push(this._CloneNodeCurCMD(cmd))
        }
        return GetMacroStrByCmdArr(newArr)
    }

    ; 深拷贝单个指令的 CurCMD（按键等内联指令原样；INI 指令新建独立序列码）
    _CloneNodeCurCMD(srcCmd) {
        if (srcCmd == "")
            return ""
        head := SplitCommand(srcCmd)
        if (head.Length < 1)
            return srcCmd
        name := head[1]
        if (IsMoveCmd(name))
            return ExpandNumberedMoveCommand(srcCmd)
        if (this._IsMMProName(name))
            return this._CloneMMPro(srcCmd)
        if (this._IsSearchFamilyName(name))
            return this._CloneSearch(srcCmd)
        if (this._IsCompareName(name))
            return this._CloneIf(srcCmd)
        if (this._IsCompareProName(name))
            return this._CloneComparePro(srcCmd)
        if (this._IsInputName(name))
            return this._CloneInput(srcCmd)
        if (this._IsOutputName(name))
            return this._CloneOutput(srcCmd)
        iniKey := this._FormalIniKeyFromName(name)
        if (iniKey != "")
            return this._CloneFormalIni(srcCmd, iniKey)
        return srcCmd
    }

    ; 深拷贝一个分支子图（图形开始节点 + 其所有图形节点），返回新的开始节点序列码。
    ; 图内节点的 CurCMD（如嵌套「如果」）一并深拷贝，避免内外层共享同一份 CompareData。
    _CloneBranchGraph(startSerial) {
        if (startSerial == "")
            return ""
        SplitSerialTextAndNumbers(startSerial, &t0, &n0)
        if (t0 != GetLangKey("图形开始节点") || n0 == "")
            return this._CloneBranchContent(startSerial)
        startData := GetMacroCMDData(startSerial)
        if (!IsObject(startData))
            return ""
        nodeArr := (startData.HasOwnProp("NodeArr") && IsObject(startData.NodeArr)) ? startData.NodeArr : []
        emptyArr := (startData.HasOwnProp("EmptyNode") && IsObject(startData.EmptyNode)) ? startData.EmptyNode : []

        ; 1) 沿 NodeArr/EmptyNode + NextNodeArr 广度遍历，为每个旧序列码生成新序列码
        serialMap := Map()
        queue := []
        for s in nodeArr
            queue.Push(s)
        for s in emptyArr
            queue.Push(s)
        while (queue.Length > 0) {
            s := queue.RemoveAt(1)
            if (s == "" || serialMap.Has(s))
                continue
            SplitSerialTextAndNumbers(s, &st, &sn)
            serialMap[s] := AllocateCommandSerial(st)
            nd := GetMacroCMDData(s)
            if (IsObject(nd) && nd.HasOwnProp("NextNodeArr") && IsObject(nd.NextNodeArr)) {
                for ns in nd.NextNodeArr
                    queue.Push(ns)
            }
        }

        ; 2) 复制每个图形节点，重映射 NextNodeArr，并深拷贝 CurCMD
        for oldS, newS in serialMap {
            nd := GetMacroCMDData(oldS)
            cp := MacroGraphNode()
            cp.SerialStr := newS
            if (IsObject(nd)) {
                curCmd := nd.HasOwnProp("CurCMD") ? nd.CurCMD : ""
                cp.CurCMD := this._CloneNodeCurCMD(curCmd)
                cp.X := nd.HasOwnProp("X") ? nd.X : 0
                cp.Y := nd.HasOwnProp("Y") ? nd.Y : 0
                cp.Folded := nd.HasOwnProp("Folded") ? nd.Folded : 0
                ; 展开态布局信息一并深拷贝，保持分支位置稳定
                for layoutProp in ["TrueBranchDX", "TrueBranchDY", "FalseBranchDX", "FalseBranchDY", "ExpandShift", "SuccDX", "SuccDY", "FoldSuccDX", "FoldSuccDY", "ProBranchOff", "LoopBodyDX", "LoopBodyDY"] {
                    if (nd.HasOwnProp(layoutProp))
                        cp.%layoutProp% := nd.%layoutProp%
                }
                newNexts := []
                if (nd.HasOwnProp("NextNodeArr") && IsObject(nd.NextNodeArr)) {
                    for ns in nd.NextNodeArr
                        newNexts.Push(serialMap.Has(ns) ? serialMap[ns] : ns)
                }
                cp.NextNodeArr := newNexts
            }
            SaveMacroCMDData(cp)
        }

        ; 3) 复制开始节点，重映射 NodeArr/EmptyNode
        newStart := AllocateCommandSerial("图形开始节点")
        sn := MacroGraphStartNode()
        sn.SerialStr := newStart
        newNodeArr := []
        for s in nodeArr
            newNodeArr.Push(serialMap.Has(s) ? serialMap[s] : s)
        newEmptyArr := []
        for s in emptyArr
            newEmptyArr.Push(serialMap.Has(s) ? serialMap[s] : s)
        sn.NodeArr := newNodeArr
        sn.EmptyNode := newEmptyArr
        sn.X := startData.HasOwnProp("X") ? startData.X : 60
        sn.Y := startData.HasOwnProp("Y") ? startData.Y : 220
        SaveMacroCMDData(sn)
        return newStart
    }

    ; 克隆一个输入序列：新建序列码并把源数据各字段复制过去，返回新的 CurCMD(序列码)
    _CloneInput(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("输入")
        newData := InputData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                for prop in src.OwnProps() {
                    if (prop == "SerialStr")
                        continue
                    newData.%prop% := src.%prop%
                }
            }
        }
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 克隆一个输出序列：新建序列码并把源数据各字段复制过去，返回新的 CurCMD(序列码)
    _CloneOutput(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("输出")
        newData := OutputData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                for prop in src.OwnProps() {
                    if (prop == "SerialStr")
                        continue
                    newData.%prop% := src.%prop%
                }
            }
        }
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 形式化 INI 指令的 cmdKey 列表。普通移动为内联，不在此列。
    _FormalIniCmdKeys() {
        return ["宏操作", "变量", "变量提取", "如果", "如果Pro", "运算", "运行", "运行Pro", "文件读写", "Excel", "网络请求", "浏览器", "控件信息", "控件操作", "AI判断", "YOLO检测", "进程管理", "文本处理", "数组",
            "后台鼠标", "后台按键", "窗口管理", "窗口信息", "窗口操作", "按键检测", "手柄检测", "注释", "抓图", "循环",
            "间隔", "按键", "增量移动", "RMT指令", "等待", "等待确定", "倒计时", "时间", "提示"]
    }

    _FormalIniKeyFromName(name) {
        if (name == "")
            return ""
        base := RegExReplace(name, "\d+$", "")
        cmdKey := GetCommandKey(base)
        for key in this._FormalIniCmdKeys() {
            if (cmdKey == key || base == GetLang(key))
                return key
        }
        return ""
    }

    _FormalIniDataClass(cmdKey) {
        static m := ""
        if (m == "") {
            m := Map(
                "宏操作", SubMacroData,
                "变量", VariableData,
                "变量提取", ExVariableData,
                "如果", CompareData,
                "如果Pro", CompareProData,
                "运算", OperationData,
                "运行", RunData,
                "运行Pro", RunData,
                "网络请求", HttpRequestData,
                "浏览器", BrowserData,
                "控件信息", ControlInfoData, "控件操作", WindowControlData,
                "AI判断", AiDecisionData,
                "YOLO检测", YoloData,
                "翻译", TranslateData,
                "进程管理", ProcessManageData,
                "文件读写", FileIOData,
                "Excel", FileIOData,
                "文本处理", TextOpsData,
                "数组", ArrayData,
                "后台鼠标", BGMouseData,
                "后台按键", BGKeyData,
                "窗口信息", WindowInfoData, "窗口操作", WindowManageData, "窗口管理", WindowManageData,
                "按键检测", KeyCheckData,
                "手柄检测", KeyCheckData,
                "抓图", ScreenShotData,
                "循环", LoopData,
                "注释", CommentData,
                "间隔", IntervalData,
                "按键", KeyDataConfig,
                "增量移动", DeltaMoveData,
                "RMT指令", RMTCMDData,
                "等待", WaitData,
                "等待确定", WaitConfirmData,
                "倒计时", CountDownData,
                "提示", PromptData,
                "时间", TimeData
            )
        }
        return m.Has(cmdKey) ? m[cmdKey] : ""
    }

    ; 克隆形式化 INI 指令：新建序列码并复制源 INI 数据
    _CloneFormalIni(srcCmd, cmdKey) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        cls := this._FormalIniDataClass(cmdKey)
        if (cls == "")
            return srcCmd
        newSerial := AllocateCommandSerial(cmdKey)
        ; 用 .Clone() 整体复制源数据（应用通用机制，最可靠），再对数组逐个深拷贝，
        ; 避免新旧节点共享同一份配置；克隆失败再回退默认对象。
        newData := ""
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                newData := src.Clone()
                for prop in newData.OwnProps() {
                    val := newData.%prop%
                    if (val is Array)
                        newData.%prop% := val.Clone()
                }
            }
        }
        if (!IsObject(newData))
            newData := cls()
        newData.SerialStr := newSerial
        if (cmdKey == "如果") {
            newData.TrueMacro := this._CloneBranchContent(newData.HasOwnProp("TrueMacro") ? newData.TrueMacro : "")
            newData.FalseMacro := this._CloneBranchContent(newData.HasOwnProp("FalseMacro") ? newData.FalseMacro : "")
        }
        if (cmdKey == "如果Pro") {
            if (newData.HasOwnProp("MacroArr") && IsObject(newData.MacroArr)) {
                loop newData.MacroArr.Length
                    newData.MacroArr[A_Index] := this._CloneBranchContent(newData.MacroArr[A_Index])
            }
            if (newData.HasOwnProp("DefaultMacro"))
                newData.DefaultMacro := this._CloneBranchContent(newData.DefaultMacro)
        }
        if (cmdKey == "循环" && newData.HasOwnProp("LoopBody"))
            newData.LoopBody := this._CloneBranchContent(newData.LoopBody)
        SaveMacroCMDData(newData)
        if (cmdKey == "注释")
            return this._CommentCmdFromData(newData)
        return newSerial
    }

    ; 克隆一个如果序列：新建序列码并把源数据各字段复制过去，真/假分支子图深拷贝
    _CloneIf(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("如果")
        newData := CompareData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                for prop in src.OwnProps() {
                    if (prop == "SerialStr")
                        continue
                    newData.%prop% := src.%prop%
                }
            }
        }
        newData.TrueMacro := this._CloneBranchContent(newData.HasOwnProp("TrueMacro") ? newData.TrueMacro : "")
        newData.FalseMacro := this._CloneBranchContent(newData.HasOwnProp("FalseMacro") ? newData.FalseMacro : "")
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 克隆一个如果Pro序列：新建序列码并深拷贝各分支子图
    _CloneComparePro(srcCmd) {
        srcArr := SplitCommand(srcCmd)
        srcSerial := srcArr.Length >= 1 ? srcArr[1] : srcCmd
        newSerial := AllocateCommandSerial("如果Pro")
        newData := CompareProData()
        newData.SerialStr := newSerial
        try {
            src := GetMacroCMDData(srcSerial)
            if (IsObject(src)) {
                for prop in src.OwnProps() {
                    if (prop == "SerialStr")
                        continue
                    val := src.%prop%
                    if (val is Array) {
                        cp := []
                        for item in val {
                            if (item is Array)
                                cp.Push(item.Clone())
                            else
                                cp.Push(item)
                        }
                        newData.%prop% := cp
                    } else
                        newData.%prop% := val
                }
            }
        }
        if (newData.HasOwnProp("MacroArr") && IsObject(newData.MacroArr)) {
            loop newData.MacroArr.Length
                newData.MacroArr[A_Index] := this._CloneBranchContent(newData.MacroArr[A_Index])
        }
        if (newData.HasOwnProp("DefaultMacro"))
            newData.DefaultMacro := this._CloneBranchContent(newData.DefaultMacro)
        SaveMacroCMDData(newData)
        return newSerial
    }

    ; 将 INI 数据对象的属性复制到解析结果 d（camelCase 字段名）
    ; 将持久化指令配置映射为图形节点字段，保留配置对象原有的数据结构。
    _CopyCommandDataToNodeFields(d, data, cmdKey) {
        if (!IsObject(data))
            return
        if (cmdKey == "宏操作") {
            d.macroType := data.MacroType
            d.callType := data.CallType
            d.insertCount := data.InsertCount
            d.macroSerial := data.MacroSerial
        } else if (cmdKey == "变量") {
            d.isIgnoreExist := data.IsIgnoreExist
            loop 4 {
                i := A_Index
                d["toggle" i] := data.ToggleArr[i]
                d["operaType" i] := data.OperaTypeArr[i]
                d["variable" i] := data.VariableArr[i]
                d["copyVar" i] := data.CopyVariableArr[i]
                d["minVar" i] := data.MinVariableArr[i]
                d["maxVar" i] := data.MaxVariableArr[i]
            }
        } else if (cmdKey == "变量提取") {
            d.isIgnoreExist := data.IsIgnoreExist
            d.extractType := data.ExtractType
            d.extractStr := data.ExtractStr
            d.winInfo := data.WinInfo
            d.ocrType := data.OCRType
            d.ocrEngine := OcrEngineValue(data)
            d.startPosX := data.StartPosX
            d.startPosY := data.StartPosY
            d.endPosX := data.EndPosX
            d.endPosY := data.EndPosY
            d.searchCount := data.SearchCount
            d.searchInterval := data.SearchInterval
            loop 6 {
                i := A_Index
                d["exToggle" i] := data.ToggleArr[i]
                d["exVariable" i] := data.VariableArr[i]
            }
        } else if (cmdKey == "如果") {
            d.logicType := data.LogicalType
            d.trueControlType := data.TrueControlType
            d.falseControlType := data.FalseControlType
            d.trueMacro := data.TrueMacro
            d.falseMacro := data.FalseMacro
            d.saveToggle := data.SaveToggle
            d.saveName := data.SaveName
            d.trueValue := data.TrueValue
            d.falseValue := data.FalseValue
            loop data.ToggleArr.Length {
                i := A_Index
                d["ifTog" i] := data.ToggleArr[i]
                d["ifName" i] := data.NameArr[i]
                d["ifCmp" i] := data.CompareTypeArr[i]
                d["ifVar" i] := data.VariableArr[i]
            }
        } else if (cmdKey == "如果Pro") {
            d.proCaseCount := data.VariNameArr.Length
            d.proDefaultMacro := data.DefaultMacro
            d.proDefaultControl := data.DefaultControlType
            loop data.VariNameArr.Length {
                ci := A_Index
                d["proLogic" ci] := data.LogicTypeArr[ci]
                d["proMacro" ci] := data.MacroArr[ci]
                d["proControl" ci] := data.ControlTypeArr[ci]
                loop data.VariNameArr[ci].Length {
                    si := A_Index
                    d["proVar" ci "_" si] := data.VariNameArr[ci][si]
                    d["proCmp" ci "_" si] := data.CompareTypeArr[ci][si]
                    d["proVal" ci "_" si] := data.VariableArr[ci][si]
                }
                d["proCondiCount" ci] := data.VariNameArr[ci].Length
            }
        } else if (cmdKey == "运算") {
            loop 4 {
                i := A_Index
                d["opToggle" i] := (data.ToggleArr.Length >= i) ? data.ToggleArr[i] : 0
                d["updateName" i] := (data.UpdateNameArr.Length >= i) ? data.UpdateNameArr[i] : ("Result" i)
                d["expression" i] := (data.ExpressionArr.Length >= i) ? data.ExpressionArr[i] : ""
            }
        } else if (cmdKey == "运行" || cmdKey == "运行Pro") {
            d.runTarget := data.Target
            d.runMode := data.Mode
            d.option := ObjHasOwnProp(data, "Option") ? data.Option : 1
            d.stdin := ObjHasOwnProp(data, "StdIn") ? data.StdIn : ""
            d.encIn  := (ObjHasOwnProp(data, "Encoding") && ObjHasOwnProp(data.Encoding, "In"))  ? data.Encoding.In  : "UTF-8"
            d.encOut := (ObjHasOwnProp(data, "Encoding") && ObjHasOwnProp(data.Encoding, "Out")) ? data.Encoding.Out : "UTF-8"
            d.encErr := (ObjHasOwnProp(data, "Encoding") && ObjHasOwnProp(data.Encoding, "Err")) ? data.Encoding.Err : "UTF-8"
            loop 3 {
                if (ObjHasOwnProp(data, "SaveNameArr") && data.SaveNameArr.Length >= A_Index)
                    d["runSave" A_Index] := data.SaveNameArr[A_Index]
                else
                    d["runSave" A_Index] := (A_Index == 1 ? "ExitCode" : (A_Index == 2 ? "StdOut" : "StdErr"))
            }
        } else if (cmdKey == "网络请求") {
            d.httpMethod := data.Method
            d.httpStatusVar := data.StatusVar
            d.httpResponseVar := data.ResponseVar
        } else if (cmdKey == "文件读写" || cmdKey == "Excel") {
            d.operType := data.OperType
            d.operMode := data.OperMode
            d.encoding := data.Encoding
            d.filePath := data.FilePath
            d.nameOrSerial := data.NameOrSerial
            d.rowVar := data.RowVar
            d.colVar := data.ColVar
            d.rowEndVar := data.RowEndVar
            d.colEndVar := data.ColEndVar
            d.textRowVar := data.TextRowVar
            d.content := data.Content
            d.arrName := data.ArrName
            d.saveType := data.SaveType
            d.saveName := data.SaveName
        } else if (cmdKey == "文本处理") {
            d.textOpsType := data.Type
            d.textName := data.Name
            d.argsType := data.ArgsType
            d.argsName := data.ArgsName
            d.search := data.Search
            d.replace := data.Replace
            d.matchType := data.MatchType
            d.saveType := data.SaveType
            d.saveName := data.SaveName
        } else if (cmdKey == "数组") {
            d.isIgnoreExist := data.IsIgnoreExist
            d.arrayType := data.Type
            d.arrayName := data.Name
            d.initArr := CloneNestedArray(data.InitArr)
            d.mainIndex := data.MainIndex
            d.argsIndex := data.ArgsIndex
            d.argsType := data.ArgsType
            d.argsName := data.ArgsName
            d.saveType := data.SaveType
            d.saveName := data.SaveName
        } else if (cmdKey == "后台鼠标") {
            d.unifiedMouse := data.HasOwnProp("UnifiedMouse") && data.UnifiedMouse
            if (d.unifiedMouse)
                d.mouseSummary := GenerateCommandAutoRemark(data)
            d.targetTitle := data.TargetTitle
            d.bgOperateType := data.OperateType
            d.bgMouseType := data.MouseType
            d.bgPosVarX := data.PosVarX
            d.bgPosVarY := data.PosVarY
            d.bgEndPosVarX := data.EndPosVarX
            d.bgEndPosVarY := data.EndPosVarY
            d.bgMoveMode := data.MouseMoveMode
            d.bgSpeed := data.Speed
            d.scrollV := data.ScrollV
            d.scrollH := data.ScrollH
            d.clickTime := data.ClickTime
        } else if (cmdKey == "后台按键" || (cmdKey == "按键" && KeyUsesTargetWindow(data))) {
            ; 目标窗口模式继续使用窗口按键的内联控件。
            d.type := GetLang("后台按键")
            d.bgKeyType := data.Type
            d.frontStr := data.FrontStr
            d.clickTime := data.ClickTime
            d.clickCount := data.ClickCount
            d.clickInterval := data.ClickInterval
            d.bgKeyCount := data.KeyArr.Length
            keyStr := ""
            for k in data.KeyArr
                keyStr .= k "⎖"
            d.bgKeyStr := RTrim(keyStr, "⎖")
        } else if ((cmdKey == "窗口管理" || cmdKey == "窗口信息" || cmdKey == "窗口操作")) {
            WindowEnsureResults(data)
            Loop 7 {
                prop := "ResultVar" A_Index
                dest := "wmResultVar" A_Index
                d.%dest% := data.%prop%
            }
            d.wmCloseProcess := data.CloseProcess
            d.wmActionType := data.ActionType
            d.wmSearchValue := data.SearchValue
            d.wmPosX := data.PosX
            d.wmPosY := data.PosY
            d.wmWidth := data.Width
            d.wmHeight := data.Height
            d.wmNewTitle := data.NewTitle
            d.wmTransparency := data.Transparency
        } else if (cmdKey == "按键检测" || cmdKey == "手柄检测") {
            d.kcCheckType := data.CheckType
            d.kcStateType := data.StateType
            d.kcVarName := data.VarName
            d.kcKeyCount := data.KeyArr.Length
            keyStr := ""
            for k in data.KeyArr
                keyStr .= k "⎖"
            d.kcKeyStr := RTrim(keyStr, "⎖")
        } else if (cmdKey == "抓图") {
            d.ssType := data.ScreenShotType
            d.ssWinInfo := data.WinInfo
            d.ssStartX := data.StartPosX
            d.ssStartY := data.StartPosY
            d.ssEndX := data.EndPosX
            d.ssEndY := data.EndPosY
            d.ssNameType := data.NameType
            d.ssToClipboard := data.ToClipboard
            d.ssResultSaveName := data.ResultSaveName
        } else if (cmdKey == "循环") {
            d.loopCount := data.LoopCount
            d.condiType := data.CondiType
            d.logicType := data.LogicType
            d.loopBody := data.LoopBody
            loop data.ToggleArr.Length {
                i := A_Index
                d["loopTog" i] := data.ToggleArr[i]
                d["loopName" i] := data.NameArr[i]
                d["loopCmp" i] := data.CompareTypeArr[i]
                d["loopVar" i] := data.VariableArr[i]
            }
        } else if (cmdKey == "注释") {
            d.commentContent := data.Content
        } else if (cmdKey == "间隔") {
            d.itype := GetLang(CmdEnumZh(data.Type, CmdEnumIntervalNames()))
            d.time := data.Time1
            d.time2 := data.Time2
        } else if (cmdKey == "按键") {
            d.key := data.KeyName
            d.ktype := GetLang(CmdEnumKeyAct(data.KeyType))
            d.hold := data.HoldTime
            d.count := data.Count
            d.inter := data.IntervalTime
        } else if (cmdKey == "移动" || cmdKey == "鼠标移动") {
            d.posx := data.PosX
            d.posy := data.PosY
            d.speed := data.Speed
            d.mode := data.MoveMode
        } else if (cmdKey == "增量移动") {
            ; §20 增量移动（游戏视角拆分）：相对位移
            d.posx := data.DeltaX
            d.posy := data.DeltaY
            d.count := ObjHasOwnProp(data, "Count") ? data.Count : 1
            d.interval := ObjHasOwnProp(data, "Interval") ? data.Interval : 0
        } else if (cmdKey == "RMT指令") {
            d.rmtCategory := data.Category
            d.rmtOp := data.CmdStr
            d.rmtMenuIdx := data.HasOwnProp("MenuIndex") ? data.MenuIndex : 1
        } else if (cmdKey == "等待确定") {
            d.wcType := data.Type
            d.wcPrompt := ObjHasOwnProp(data, "Prompt") ? data.Prompt : ""
            d.wcPause := ObjHasOwnProp(data, "PauseType") ? data.PauseType : "暂停当前宏"
            d.wcTimeout := ObjHasOwnProp(data, "TimeoutMs") ? data.TimeoutMs : 0
            d.wcTimeoutAct := ObjHasOwnProp(data, "TimeoutAction") ? data.TimeoutAction : "无"
            d.wcTerm := ObjHasOwnProp(data, "TerminateType") ? data.TerminateType : "终止当前宏"
            d.wcPauseBtn := ObjHasOwnProp(data, "PauseBtnType") ? data.PauseBtnType : "暂停当前宏"
        } else if (cmdKey == "倒计时") {
            d.cdSec := ObjHasOwnProp(data, "Seconds") ? data.Seconds : 10
            d.cdWait := ObjHasOwnProp(data, "WaitEnd") ? data.WaitEnd : "不等待"
            d.cdKind := ObjHasOwnProp(data, "Param2") ? data.Param2 : "时长"
            d.timeParam1 := ObjHasOwnProp(data, "Param1") ? data.Param1 : ""
            d.timeParam2 := ObjHasOwnProp(data, "Param2") ? data.Param2 : "时长"
            d.cdHour := ObjHasOwnProp(data, "Hour") ? data.Hour : 0
            d.cdMin := ObjHasOwnProp(data, "Min") ? data.Min : 0
            d.cdSecPart := ObjHasOwnProp(data, "Sec") ? data.Sec : 10
            d.cdPosX := ObjHasOwnProp(data, "PosX") ? data.PosX : 200
            d.cdPosY := ObjHasOwnProp(data, "PosY") ? data.PosY : 200
        } else if (cmdKey == "时间") {
            d.timeSub := ObjHasOwnProp(data, "SubMode") ? data.SubMode : "等待"
            d.timeParam1 := ObjHasOwnProp(data, "Param1") ? data.Param1 : ""
            d.timeParam2 := ObjHasOwnProp(data, "Param2") ? data.Param2 : ""
            d.timeParam4 := ObjHasOwnProp(data, "Param4") ? data.Param4 : ""
            d.timeParam5 := ObjHasOwnProp(data, "Param5") ? data.Param5 : ""
            d.timeTimeout := ObjHasOwnProp(data, "Timeout") ? data.Timeout : 0
            d.timeInterval := ObjHasOwnProp(data, "CheckInterval") ? data.CheckInterval : 500
            d.cdSec := ObjHasOwnProp(data, "Seconds") ? data.Seconds : 10
            d.cdWait := ObjHasOwnProp(data, "WaitEnd") ? data.WaitEnd : "不等待"
            d.cdKind := ObjHasOwnProp(data, "Param2") ? data.Param2 : "时长"
            d.cdHour := ObjHasOwnProp(data, "Hour") ? data.Hour : 0
            d.cdMin := ObjHasOwnProp(data, "Min") ? data.Min : 0
            d.cdSecPart := ObjHasOwnProp(data, "Sec") ? data.Sec : 10
            d.cdPosX := ObjHasOwnProp(data, "PosX") ? data.PosX : 200
            d.cdPosY := ObjHasOwnProp(data, "PosY") ? data.PosY : 200
        } else if (cmdKey == "等待") {
            d.waitType := ObjHasOwnProp(data, "WaitType") ? data.WaitType : 1
            d.waitTimeout := InputField(data, "TimeoutMs", 0)
            d.waitParam1 := ObjHasOwnProp(data, "Param1") ? data.Param1 : ""
            d.waitParam2 := ObjHasOwnProp(data, "Param2") ? data.Param2 : ""
            d.waitStartX := ObjHasOwnProp(data, "StartPosX") ? data.StartPosX : 0
            d.waitStartY := ObjHasOwnProp(data, "StartPosY") ? data.StartPosY : 0
            d.waitEndX := ObjHasOwnProp(data, "EndPosX") ? data.EndPosX : A_ScreenWidth
            d.waitEndY := ObjHasOwnProp(data, "EndPosY") ? data.EndPosY : A_ScreenHeight
        }
    }

    ; ----------------------------------------------------------------- 图结构持久化

    ; 保存图结构（全部走项目标准 SaveMacroCMDData，无额外索引）：
    ;   - 每个 MacroGraphNode（CurCMD、后继 NextNodeArr 的 SerialStr、坐标）存入 GraphNodeFile.toml；
    ;   - 开始节点 MacroGraphStartNode（NodeArr=开始连向的节点、EmptyNode=无前置的自由节点、坐标）存入 GraphStartNodeFile.toml。
    ;   - MacroArr 仅记录开始节点的 SerialStr，复原时由它即可取得全部信息。
    _SaveGraph() {
        if (this.graph == "")
            return
        if (this.startSerial == "")
            this.startSerial := AllocateCommandSerial("图形开始节点")
        ; 保存前：把画布内联控件当前值写回各节点数据（标签拖拽等平时不即时落盘）
        this._FlushInlineFieldsFromUI()
        this._CaptureTopLevelSuccessorLinks()
        this._SyncPositionsFromGraph()

        ; 先用画布 ID 建后继表和入度，再写成持久化序列号。保存的连线不依赖本次打开时分配的画布 ID。
        nextMap := Map()
        inDeg := Map()
        for id in this.order
            inDeg[id] := 0
        startNexts := []
        startSeen := Map()
        for link in this.links {
            if (link.from == this.startId) {
                if (this.cmdNodes.Has(link.to) && !startSeen.Has(link.to)) {
                    startSeen[link.to] := true
                    startNexts.Push(link.to)
                }
                continue
            }
            if (!this.cmdNodes.Has(link.from))
                continue
            if (!nextMap.Has(link.from))
                nextMap[link.from] := []
            ; 后继去重，避免异常重复边把同一链路存两遍
            already := false
            for existTo in nextMap[link.from] {
                if (existTo == link.to) {
                    already := true
                    break
                }
            }
            if (already)
                continue
            nextMap[link.from].Push(link.to)
            if (this.cmdNodes.Has(link.to))
                inDeg[link.to] := inDeg[link.to] + 1
        }

        ; NodeArr = 开始节点连向的节点 SerialStr
        nodeArr := []
        startedSet := Map()
        for toE in startNexts {
            nodeArr.Push(this.cmdNodes[toE].SerialStr)
            startedSet[toE] := true
        }

        ; 逐指令节点保存本体
        for id in this.order {
            node := this.cmdNodes[id]
            nexts := []
            if (nextMap.Has(id)) {
                for toE in nextMap[id] {
                    if (this.cmdNodes.Has(toE))
                        nexts.Push(this.cmdNodes[toE].SerialStr)
                }
            }
            node.NextNodeArr := nexts
            p := this.pos.Has(id) ? this.pos[id] : { x: 0, y: 0 }
            node.X := p.x
            node.Y := p.y
            ; 展开的搜索节点：持久化真/假分支相对偏移 + 展开位移，重载/收展时布局稳定
            this._StoreBranchLayout(id, node, p)
            ; 展开的循环节点：持久化外置循环体相对偏移，重载/收展时布局稳定
            this._StoreLoopBodyLayout(id, node, p)
            SaveMacroCMDData(node)          ; 存入 GraphNodeFile.toml（key=node.SerialStr）
        }

        ; EmptyNode = 既不被开始节点连接、也无任何前置指令节点的自由节点
        emptyNode := []
        for id in this.order {
            if (startedSet.Has(id) || inDeg[id] > 0)
                continue
            emptyNode.Push(this.cmdNodes[id].SerialStr)
        }

        ; 保存开始节点 MacroGraphStartNode
        sp := this.pos.Has(this.startId) ? this.pos[this.startId] : { x: 60, y: 220 }
        startNode := MacroGraphStartNode()
        startNode.SerialStr := this.startSerial
        startNode.NodeArr := nodeArr
        startNode.EmptyNode := emptyNode
        startNode.X := sp.x
        startNode.Y := sp.y
        SaveMacroCMDData(startNode)         ; 存入 GraphStartNodeFile.toml（key=startSerial）
    }

    ; 把可折叠父节点布局写入 MacroGraphNode（搜索/如果/如果Pro/循环）：
    ;   · 展开态：分支/循环体偏移 + SuccDX/DY；保留 FoldSuccDX/DY 勿覆盖
    ;   · 折叠态：FoldSuccDX/DY；保留 SuccDX/DY 与分支偏移勿覆盖
    _StoreBranchLayout(searchId, node, searchPos) {
        if (this._IsExpandedIfPro(searchId)) {
            this._StoreProBranchLayout(searchId, node, searchPos)
            node.ExpandShift := ""
            this._StoreSuccOffset(node, searchId, searchPos)
        } else if (this._HasVisibleBranches(searchId) && !this._IsIfProNodeId(searchId)) {
            ; 展开的搜索 / 如果：真假分支 + 后继相对位置
            for isTrue in [true, false] {
                brId := this._BranchId(searchId, isTrue)
                if (!this.pos.Has(brId))
                    continue
                bp := this.pos[brId]
                if (isTrue) {
                    node.TrueBranchDX := bp.x - searchPos.x
                    node.TrueBranchDY := bp.y - searchPos.y
                } else {
                    node.FalseBranchDX := bp.x - searchPos.x
                    node.FalseBranchDY := bp.y - searchPos.y
                }
            }
            node.ExpandShift := ""
            this._StoreSuccOffset(node, searchId, searchPos)
        } else if (this._IsExpandedLoop(searchId)) {
            ; 展开循环：后继相对位置（外置循环体由 _StoreLoopBodyLayout 另存）
            node.ExpandShift := ""
            this._StoreSuccOffset(node, searchId, searchPos)
        } else if (this._IsFoldableLayoutParent(searchId) && this._NodeFolded(searchId)) {
            ; 折叠态：记录收起时后继相对位置；保留 SuccDX/DY 与分支/循环体偏移
            node.ExpandShift := ""
            succId := this._NearestSuccessorId(searchId)
            if (succId != "" && this.pos.Has(succId)) {
                sp := this.pos[succId]
                node.FoldSuccDX := sp.x - searchPos.x
                node.FoldSuccDY := sp.y - searchPos.y
            }
        } else {
            node.ExpandShift := ""
        }
    }

    ; 写入展开态最近后继相对偏移 SuccDX/DY（无后继则清空）
    _StoreSuccOffset(node, parentId, parentPos) {
        succId := this._NearestSuccessorId(parentId)
        if (succId != "" && this.pos.Has(succId)) {
            sp := this.pos[succId]
            node.SuccDX := sp.x - parentPos.x
            node.SuccDY := sp.y - parentPos.y
        } else {
            node.SuccDX := ""
            node.SuccDY := ""
        }
    }

    ; 把展开循环节点的外置循环体相对位置写入其 MacroGraphNode（供重载/收展时还原）。
    ; 折叠态：外置体不存在，保留既有 LoopBodyDX/DY（勿覆盖）。
    _StoreLoopBodyLayout(loopId, node, loopPos) {
        if (!this._IsExpandedLoop(loopId))
            return
        bid := this._LoopBodyId(loopId)
        if (!this.pos.Has(bid))
            return
        bp := this.pos[bid]
        node.LoopBodyDX := bp.x - loopPos.x
        node.LoopBodyDY := bp.y - loopPos.y
    }

    ; 从开始节点 SerialStr 复原整张图；成功返回 true（cmdNodes/pos/links/order 均已重建）。
    ; 读 MacroGraphStartNode 拿到 NodeArr/EmptyNode 作为种子，沿各节点 NextNodeArr 广度遍历取回全部节点。
    _LoadGraph(startSerial) {
        if (startSerial == "")
            return false
        SplitSerialTextAndNumbers(startSerial, &t, &n)
        if (t != GetLangKey("图形开始节点") || n == "")    ; 非「图形开始节点」序列码 → 按线性宏处理
            return false
        startData := GetMacroCMDData(startSerial)
        if (!IsObject(startData))
            return false
        nodeArr := (startData.HasOwnProp("NodeArr") && IsObject(startData.NodeArr)) ? startData.NodeArr : []
        emptyArr := (startData.HasOwnProp("EmptyNode") && IsObject(startData.EmptyNode)) ? startData.EmptyNode : []
        if (nodeArr.Length == 0 && emptyArr.Length == 0)
            return false      ; 无内容（未保存过/空图）→ 走线性铺开

        this.startSerial := startSerial

        ; 广度遍历收集所有节点（种子 = NodeArr ∪ EmptyNode；沿 NextNodeArr 展开）
        serialToEngine := Map()
        nextSerialsMap := Map()
        loadedSerials := []
        queue := []
        for s in nodeArr
            queue.Push(s)
        for s in emptyArr
            queue.Push(s)
        while (queue.Length > 0) {
            serial := queue.RemoveAt(1)
            if (serial == "" || serialToEngine.Has(serial))
                continue
            nodeData := GetMacroCMDData(serial)
            eid := this._NewId()
            node := MacroGraphNode()
            node.SerialStr := serial
            node.CurCMD := (IsObject(nodeData) && nodeData.HasOwnProp("CurCMD")) ? nodeData.CurCMD : ""
            node.Folded := (IsObject(nodeData) && nodeData.HasOwnProp("Folded")) ? nodeData.Folded : 0
            ; 还原展开态布局信息（分支相对偏移 + 展开位移 + 后继相对位置）；缺失则保持默认 ""
            for layoutProp in ["TrueBranchDX", "TrueBranchDY", "FalseBranchDX", "FalseBranchDY", "ExpandShift", "SuccDX", "SuccDY", "FoldSuccDX", "FoldSuccDY", "ProBranchOff"] {
                if (IsObject(nodeData) && nodeData.HasOwnProp(layoutProp))
                    node.%layoutProp% := nodeData.%layoutProp%
            }
            this.cmdNodes[eid] := node
            this.order.Push(eid)
            x := (IsObject(nodeData) && nodeData.HasOwnProp("X")) ? nodeData.X : 0
            y := (IsObject(nodeData) && nodeData.HasOwnProp("Y")) ? nodeData.Y : 0
            this.pos[eid] := { x: x, y: y }
            serialToEngine[serial] := eid
            nexts := (IsObject(nodeData) && nodeData.HasOwnProp("NextNodeArr") && IsObject(nodeData.NextNodeArr)) ? nodeData.NextNodeArr : []
            nextSerialsMap[serial] := nexts
            for ns in nexts
                queue.Push(ns)
            loadedSerials.Push(serial)
        }

        ; 重建指令节点之间的连线（NextNodeArr 里是后继的 SerialStr）
        for serial, eid in serialToEngine {
            for nextSerial in nextSerialsMap[serial] {
                if (serialToEngine.Has(nextSerial))
                    this.links.Push({ from: eid, to: serialToEngine[nextSerial] })
            }
        }
        ; 开始节点坐标 + Start->NodeArr 连线
        this.pos[this.startId] := { x: (startData.HasOwnProp("X") ? startData.X : 60), y: (startData.HasOwnProp("Y") ? startData.Y : 220) }
        for s in nodeArr {
            if (serialToEngine.Has(s))
                this.links.Push({ from: this.startId, to: serialToEngine[s] })
        }
        ; 登记已用序号（含开始节点），避免后续 AllocateCommandSerial 生成重复
        loadedSerials.Push(startSerial)
        RegisterCommandSerials(loadedSerials)
        return true
    }

    ; ----------------------------------------------------------------- 指令解析/重建

    ; 判断 RMT CMD 分段是否为「类别」名（用于区分新格式 RMT指令_类别_指令 与旧格式 RMT指令_指令_序号）
    _IsRmtCategoryName(name) {
        name := RmtCommandCategoryKey(name)
        for cat in ["全部", "图文", "输入控制", "宏控制", "调试", "软件自身"] {
            if (name == cat)
                return true
        }
        return false
    }

    ; 创建节点：MacroGraphNode（来自 DataClass），持有 CurCMD，SerialStr 由 AllocateCommandSerial("图形节点") 生成
    _MakeNode(cmd) {
        node := MacroGraphNode()
        node.CurCMD := cmd
        node.SerialStr := AllocateCommandSerial("图形节点")
        return node
    }

    ; 节点标题栏是否不显示备注（旧纯文本格式：这些指令的 `_` 后段是参数而非备注）
    ; 阶段5 配置化后（首段带数字序列码，如 间隔123_500），备注应显示
    _NodeTitleOmitRemark(type) {
        return type == GetLang("间隔") || type == GetLang("按键") || type == GetLang("手柄") || IsMoveCmd(type)
            || type == GetLang("变量") || type == GetLang("RMT指令") || type == GetLang("注释")
    }

    ; 节点标题栏文本：类型名，可附带备注
    ; 例：搜索1_检索怪物 → 搜索_检索怪物；搜索1 → 搜索
    ; 间隔/按键/移动/变量/RMT指令：旧纯文本格式只显示类型名（`_` 后段是参数）；
    ;   配置化格式（间隔123_500）显示备注
    _NodeTitleText(d) {
        type := this._IsSearchFamilyName(d.type) ? GetLang(d.HasOwnProp("searchMode") && d.searchMode == 2 ? "搜索Combo" : "搜索") : d.type
        if (type == GetLang("后台按键"))
            type := GetLang("按键")
        raw := d.HasOwnProp("raw") ? d.raw : ""
        if (raw == "")
            return type
        paramArr := SplitCommand(raw)
        head := paramArr.Length >= 1 ? paramArr[1] : ""
        ; 首段带数字 = 配置化格式（序列码+备注）→ 显示备注；否则旧格式省略
        SplitSerialTextAndNumbers(head, &headText, &headNum)
        isConfig := headNum != ""
        if (this._NodeTitleOmitRemark(type) && !isConfig)
            return type
        remark := paramArr.Length >= 2 ? paramArr[2] : ""
        if (remark == "")
            return type
        return type "_" remark
    }

    ; 解析 CurCMD，返回包含各字段的明细对象（节点信息全部由此而来，不单独存储）
    _ParseNodeCommand(cmd) {
        paramArr := SplitCommand(cmd)
        name := paramArr.Length >= 1 ? paramArr[1] : cmd
        d := { type: name, raw: cmd, temp: false, time: "", time2: "", itype: "", key: "", ktype: "", hold: "", count: "", inter: "", posx: "", posy: "", speed: "", mode: "" }
        ObjSetBase(d, MGParseObjBase.Prototype)   ; 启用 d["dynKey"] 中括号读写（见 MGParseObjBase）
        if (PromptUsesEditor(cmd)) {
            d.type := GetLang("提示")
            d.serialStr := name
            d.promptType := GetMacroCMDData(name).Type
            return d
        }

        key := GetCommandKey(name)
        if (key == "间隔") {
            d.type := GetLang(key)
            raw := paramArr.Length >= 2 ? paramArr[2] : "500"
            timeArr := StrSplit(raw, "~")
            if (timeArr.Length >= 2) {
                d.itype := GetLang("随机")
                d.time := timeArr[1]
                d.time2 := timeArr[2]
            }
            else {
                d.itype := GetLang("固定")
                d.time := raw
                d.time2 := "1000"
            }
            if (paramArr.Length >= 3) {
                remark := paramArr[3]
                loop paramArr.Length - 3
                    remark .= "_" paramArr[A_Index + 3]
                d.remark := remark
            }
        }
        else if (key == "按键" || key == "手柄") {
            d.type := GetLang(key)
            d.key := paramArr.Length >= 2 ? paramArr[2] : ""
            d.ktype := paramArr.Length >= 3 ? paramArr[3] : GetLang("点击")
            d.hold := paramArr.Length >= 4 ? paramArr[4] : "100"
            d.count := paramArr.Length >= 5 ? paramArr[5] : "1"
            d.inter := paramArr.Length >= 6 ? paramArr[6] : "200"
        }
        else if (IsMoveCmd(name)) {
            d.type := GetLang("移动")
            SplitSerialTextAndNumbers(name, &moveText, &moveNum)
            if (moveNum != "") {
                d.posx := "0", d.posy := "0", d.speed := "90", d.mode := "0"
                try {
                    data := GetMacroCMDData(name)
                    if (IsObject(data)) {
                        d.posx := data.PosX
                        d.posy := data.PosY
                        d.speed := data.Speed
                        d.mode := data.MoveMode
                    }
                }
            } else {
                d.posx := paramArr.Length >= 2 ? paramArr[2] : "0"
                d.posy := paramArr.Length >= 3 ? paramArr[3] : "0"
                d.speed := paramArr.Length >= 4 ? paramArr[4] : "90"
                d.mode := paramArr.Length >= 5 ? paramArr[5] : "0"
            }
        }
        else if (this._IsMMProName(name)) {
            ; 移动Pro 参数存储在 MMProFile.toml 中，CurCMD 即其 SerialStr（如 "移动Pro3" / "鼠标移动Pro3"）
            prefix := RegExReplace(name, "\d+$", "")
            d.type := GetLang(GetLangKey(prefix))
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                if (IsObject(data)) {
                    d.posVarX := data.PosVarX
                    d.posVarY := data.PosVarY
                    d.endPosVarX := data.HasOwnProp("EndPosVarX") ? data.EndPosVarX : 200
                    d.endPosVarY := data.HasOwnProp("EndPosVarY") ? data.EndPosVarY : 200
                    d.speed := data.Speed
                    d.mouseObject := data.HasOwnProp("MouseObject") ? data.MouseObject : ""
                    d.clickCount := MMProClickCount(data)
                    d.scrollCount := data.HasOwnProp("ScrollCount") ? data.ScrollCount : 1
                    d.actionType := data.ActionType
                    d.mmmode := data.MouseMoveMode
                    d.isHuman := ObjHasOwnProp(data, "IsHumanMouse") ? data.IsHumanMouse : 0
                    d.count := ObjHasOwnProp(data, "Count") ? data.Count : 1
                    d.interval := ObjHasOwnProp(data, "Interval") ? data.Interval : 1000
                    d.operationType := MouseOperationType(data)
                    d.refMode := ObjHasOwnProp(data, "RefMode") ? data.RefMode : 0
                    d.winInfo := ObjHasOwnProp(data, "WinInfo") ? data.WinInfo : ""
                }
            }
        }
        else if (IsDeltaMoveCmd(name)) {
            ; §20 增量移动：参数存 DeltaMoveFile.toml，CurCMD 即其 SerialStr（如 "增量移动3"）
            d.type := GetLang("增量移动")
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                if (IsObject(data)) {
                    d.posx := data.DeltaX
                    d.posy := data.DeltaY
                    d.count := ObjHasOwnProp(data, "Count") ? data.Count : 1
                    d.interval := ObjHasOwnProp(data, "Interval") ? data.Interval : 0
                }
            }
        }
        else if (this._IsSearchFamilyName(name)) {
            ; 搜索/搜索Pro/搜索Combo 参数存储在 Search*.toml 中，CurCMD 即其 SerialStr
            d.type := this._IsSearchAllName(name) ? GetLang("搜索All") : this._IsSearchComboName(name) ? GetLang("搜索Combo") : (this._IsSearchProName(name) ? GetLang("搜索Pro") : GetLang("搜索"))
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                if (IsObject(data)) {
                    d.searchMode := SearchModeValue(data)
                    ; 旧序列按实际模式分流到单目标或多目标编辑器。
                    d.type := GetLang(d.searchMode == 1 ? "搜索All" : d.searchMode == 2 ? "搜索Combo" : "搜索Pro")
                    d.satisfyCount := data.SatisfyCount
                    d.searchType := data.SearchType
                    d.searchColor := data.SearchColor
                    d.searchText := data.SearchText
                    d.searchImagePath := data.SearchImagePath
                    d.similar := data.Similar
                    d.mouseAction := data.MouseActionType
                    d.startPosX := data.StartPosX
                    d.startPosY := data.StartPosY
                    d.endPosX := data.EndPosX
                    d.endPosY := data.EndPosY
                    d.trueMacro := ObjHasOwnProp(data, "TrueMacro") ? data.TrueMacro : ""
                    d.falseMacro := ObjHasOwnProp(data, "FalseMacro") ? data.FalseMacro : ""
                    ; 搜索Pro 专属字段（搜索节点忽略不用）
                    d.winInfo := ObjHasOwnProp(data, "WinInfo") ? data.WinInfo : ""
                    d.searchCount := ObjHasOwnProp(data, "SearchCount") ? data.SearchCount : 1
                    d.searchInterval := ObjHasOwnProp(data, "SearchInterval") ? data.SearchInterval : 1000
                    d.clickCount := ObjHasOwnProp(data, "ClickCount") ? data.ClickCount : 1
                    d.speed := ObjHasOwnProp(data, "Speed") ? data.Speed : 90
                    d.resultToggle := ObjHasOwnProp(data, "ResultToggle") ? data.ResultToggle : 0
                    d.resultSaveName := ObjHasOwnProp(data, "ResultSaveName") ? data.ResultSaveName : ""
                    d.trueValue := ObjHasOwnProp(data, "TrueValue") ? data.TrueValue : 1
                    d.falseValue := ObjHasOwnProp(data, "FalseValue") ? data.FalseValue : 0
                    d.coordToggle := ObjHasOwnProp(data, "CoordToogle") ? data.CoordToogle : 0
                    d.coordXName := ObjHasOwnProp(data, "CoordXName") ? data.CoordXName : ""
                    d.coordYName := ObjHasOwnProp(data, "CoordYName") ? data.CoordYName : ""
                }
            }
        }
        else if (this._IsInputName(name)) {
            ; 输入参数存储在 InputFile.toml 中，CurCMD 即其 SerialStr（如 "输入1"）
            d.type := GetLang("输入")
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                if (IsObject(data)) {
                    d.inputType := data.Type
                    d.pauseType := data.PauseType
                    d.cancelType := data.CancelType
                    d.saveName := data.SaveName
                }
            }
        }
        else if (this._IsOutputName(name)) {
            ; 输出参数存储在 OutputFile.toml 中，CurCMD 即其 SerialStr（如 "输出1"）
            d.type := GetLang("输出")
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                if (IsObject(data)) {
                    d.outputType := data.OutputType
                    d.text := data.Text
                    d.variableName := (data.VariableName != "") ? data.VariableName : "Data"
                }
            }
        }
        else if (key == "RMT指令") {
            d.type := GetLang("RMT指令")
            ; CMD格式: RMT指令_类别_指令_序号（新）或 RMT指令_指令_序号（旧兼容）
            if (paramArr.Length >= 4) {
                d.rmtCategory := paramArr[2]
                d.rmtOp := paramArr[3]
                d.rmtMenuIdx := paramArr[4]
            } else if (paramArr.Length >= 3) {
                if (this._IsRmtCategoryName(paramArr[2])) {
                    ; 新格式（无菜单序号）：RMT指令_类别_指令
                    d.rmtCategory := paramArr[2]
                    d.rmtOp := paramArr[3]
                    d.rmtMenuIdx := "1"
                } else {
                    ; 旧格式：RMT指令_指令_序号
                    d.rmtCategory := GetLang("全部")
                    d.rmtOp := paramArr[2]
                    d.rmtMenuIdx := IsNumber(paramArr[3]) ? paramArr[3] : "1"
                }
            } else if (paramArr.Length >= 2) {
                d.rmtCategory := GetLang("全部")
                d.rmtOp := paramArr[2]
                d.rmtMenuIdx := "1"
            } else {
                d.rmtCategory := GetLang("全部")
                d.rmtOp := GetLang("截图")
                d.rmtMenuIdx := "1"
            }
            d.rmtCategory := RmtCommandCategoryKey(d.rmtCategory)
            d.rmtOp := RmtCommandActionKey(d.rmtOp)
        }
        else if (iniKey := this._FormalIniKeyFromName(name)) {
            d.type := GetLang(iniKey)
            d.serialStr := name
            try {
                data := GetMacroCMDData(name)
                this._CopyCommandDataToNodeFields(d, data, iniKey)
            }
            if (iniKey == "间隔" && paramArr.Length >= 2)
                d.remark := paramArr[2]
        }
        else {
            d.temp := true
        }
        return d
    }

    _SerializeNodeCommand(d) {
        if (d.HasOwnProp("promptType"))
            return d.raw
        if (d.type == GetLang("间隔")) {
            timePart := (d.itype == GetLang("随机")) ? d.time "~" d.time2 : d.time
            remark := d.HasOwnProp("remark") ? d.remark : ""
            if (d.HasOwnProp("serialStr") && d.serialStr != "") {
                try {
                    data := GetMacroCMDData(d.serialStr)
                    if (IsObject(data)) {
                        data.Type := (d.itype == GetLang("随机")) ? 2 : 1
                        data.Time1 := d.time
                        data.Time2 := d.time2
                        SaveMacroCMDData(data)
                        return CorrectRemark(d.serialStr, remark)
                    }
                }
            }
            return CorrectRemark(GetLang("间隔") "_" timePart, remark)
        }
        ; 阶段5：配置化节点（有 serialStr）→ 更新 Data 并保存，返回序列码+备注
        if (d.HasOwnProp("serialStr") && d.serialStr != "") {
            if (d.type == GetLang("按键") || IsDeltaMoveCmd(d.type) || d.type == GetLang("RMT指令")) {
                try {
                    data := GetMacroCMDData(d.serialStr)
                    if (IsObject(data)) {
                        if (d.type == GetLang("按键")) {
                            data.KeyName := d.key
                            ; 保存规范动作名，旧数字编号仍由兼容层解析。
                            data.KeyType := CmdEnumKeyAct(d.ktype)
                            data.HoldTime := d.hold
                            data.Count := d.count
                            data.IntervalTime := d.inter
                            remark := data.KeyName "_" d.ktype
                        } else if (IsDeltaMoveCmd(d.type)) {
                            data.DeltaX := d.posx
                            data.DeltaY := d.posy
                            data.Count := d.HasOwnProp("count") && d.count != "" ? d.count : 1
                            data.Interval := d.HasOwnProp("interval") && d.interval != "" ? d.interval : 0
                            remark := data.DeltaX " " data.DeltaY
                        } else if (d.type == GetLang("RMT指令")) {
                            data.Category := d.HasOwnProp("rmtCategory") ? RmtCommandCategoryKey(d.rmtCategory) : "全部"
                            data.CmdStr := d.HasOwnProp("rmtOp") ? RmtCommandActionKey(d.rmtOp) : "截图"
                            data.MenuIndex := d.HasOwnProp("rmtMenuIdx") ? d.rmtMenuIdx : 1
                            remark := data.CmdStr
                        }
                        SaveMacroCMDData(data)
                        return CorrectRemark(d.serialStr, remark)
                    }
                }
            }
            return d.serialStr
        }

        if (d.type == GetLang("按键")) {
            isClick := d.ktype == GetLang("点击")
            hasHold := isClick
            hasCount := hasHold && (d.count != "1" && d.count != 1)
            hasInter := hasCount && (d.inter != "0" && d.inter != 0)
            cmd := GetLang("按键") "_" d.key "_" d.ktype
            if (hasHold)
                cmd .= "_" d.hold
            if (hasCount)
                cmd .= "_" d.count
            if (hasInter)
                cmd .= "_" d.inter
            return cmd
        }
        if (d.type == GetLang("手柄")) {
            if (InStr(d.raw, ":") || InStr(d.key, ":"))
                return d.raw != "" ? d.raw : (GetLang("手柄") "_" d.key)
            isClick := d.ktype == GetLang("点击")
            hasHold := isClick
            hasCount := hasHold && (d.count != "1" && d.count != 1)
            hasInter := hasCount && (d.inter != "0" && d.inter != 0)
            cmd := GetLang("手柄") "_" d.key "_" d.ktype
            if (hasHold)
                cmd .= "_" d.hold
            if (hasCount)
                cmd .= "_" d.count
            if (hasInter)
                cmd .= "_" d.inter
            return cmd
        }

        if (IsMoveCmd(d.type)) {
            return FormatMoveInlineCmd(d.posx, d.posy, d.speed, d.mode, GetLang("移动"))
        }
        if (d.type == GetLang("RMT指令")) {
            ; CMD格式: RMT指令_类别_指令_序号
            category := d.HasOwnProp("rmtCategory") ? RmtCommandCategoryKey(d.rmtCategory) : "全部"
            op := d.HasOwnProp("rmtOp") ? RmtCommandActionKey(d.rmtOp) : "截图"
            cmd := "RMT指令_" category "_" op
            if (op == "显示菜单" && d.HasOwnProp("rmtMenuIdx") && d.rmtMenuIdx != "")
                cmd .= "_" d.rmtMenuIdx
            return cmd
        }
        return d.raw
    }
}

_GraftMacroGraphMixin(MacroGraphDataMixin)
