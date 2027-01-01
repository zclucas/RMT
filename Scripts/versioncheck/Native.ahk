#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn All, Off
; 只初始化校验所需对象，任何分支都在 RMT 主程序入口前退出。
if (A_Args.Length != 1)
    ExitApp(2)
SetWorkingDir(A_ScriptDir "\..\..")
global MainSoftData := {Lang:"简中", SearchImageType:1}
global LangKeyMap := Map(), LangValueMap := Map()
global MySoftData := SoftData()
global MyMainWin := {ui:""}
global RMTLogSysMinLevel := "", RMTLogChannelLevels := Map(), RMTLogBusinessEnabled := false
global RMT_UiScalePresets := [80,90,100,110,120,130]
try {
    MainSoftData := MainConfig()
    MainSoftData.Lang := "简中"
    global AppRootDir := A_WorkingDir, ProjectRootDir := A_WorkingDir
    RmtPaths.Root := A_WorkingDir
    ; 注册表来自运行时源码，由入口脚本提取，不另维护指令名单。
    names := JSON.parse(FileRead(A_Args[1] "\classes.json", "UTF-8"))
    choices := Map(), modes := []
    for kind in names
        choices[kind] := AiInstructionBuilder.Choices(kind)
    ; 用内存控件代替真实窗口，调用编辑器的 Init 和宏图解析器。
    graph := MacroGraphDataMixin()
    for base in ["按键_a_点击_100_10","手柄_A_点击_100_10"] {
        for suffix in ["","_0","_200"] {
            cmd := base suffix
            expected := suffix == "_200" ? 200 : 0
            d := graph._ParseNodeCommand(cmd)
            if d.inter != expected || d.hold != 100 || d.count != 10 || graph._SerializeNodeCommand(d) != (expected ? cmd : base)
                throw Error("graph " cmd " " d.inter)
            ui := Map()
            ui.DefineProp("Update",{Call:(obj,k,prop,v)=>obj[k]:=v})
            mock := {ui:ui}
            for method in ["_SetKeyType","Refresh","SetOperationType","RefreshCheckCon","_ApplyLtRtMode","_RefreshPadHighlight"]
                mock.DefineProp(method,{Call:(*)=>0})
            cls := InStr(cmd,"手柄") ? JoyGui : KeyGui
            cls.Prototype.Init.Call(mock,cmd)
            if ui["PerIntervalCon"] != expected || ui["HoldTimeCon"] != 100 || ui["KeyCountCon"] != 10
                throw Error("editor " cmd)
            FileAppend(cmd " => " graph._SerializeNodeCommand(d) " PASS" Chr(10),"*","UTF-8")
        }
    }
    bad := [Map("ConfLevel",0),Map("ConfLevel",101),Map("Iou",80),Map("SearchInterval",1000000),
        Map("CoordXName","X"),Map("MatchMode","匹配所有","CoordXName","X","CoordYName","Y"),
        Map("AllSaveName","Points"),Map("Region","0，0，20，20"),Map("Region","5,0,2,10"),
        Map("MouseActionType","仅移动","Speed",101),Map("MouseActionType","移动并左击","ClickCount",0)]
    for test in bad {
        try {
            d := YoloData()
            AiDirectNative.Apply(d,test)
            AiDirectNative.ContextDefaults("YOLO",d,test)
            AiInstructionBuilder.Validate("YOLO",d)
        } catch as exc {
            FileAppend("Rejected " exc.Message Chr(10),"*","UTF-8")
            continue
        }
        throw Error("Accepted invalid " JSON.stringify(test,0))
    }
    for conf in [40,0.4,"{相似度}"] {
        d := YoloData()
        d.ConfLevel := conf
        d.Region := "{左},0,100,100"
        d.SearchInterval := 999999
        d.Iou := 0
        d.CoordXName := "X",d.CoordYName := "Y"
        AiDirectNative.ContextDefaults("YOLO",d,Map())
        AiInstructionBuilder.Validate("YOLO",d)
        if d.ConfLevel != (IsNumber(conf) ? "0.4" : conf)
            throw Error(d.ConfLevel)
    }
    for invalid in [Map("RowVar",1048577),Map("ColVar",16385),Map("OperMode","指定区域-行","RowEndVar",1048577),
        Map("OperType","目标标记","ColEndVar",16385,"MarkConditions",[Map("Op","大于","Value",1)]), Map("OperMode","指定区域-列"),
        Map("NameOrSerial",0),Map("OperType","读取文件")] {
        invalid["FilePath"] := "C:\sample.xlsx"
        d := FileIOData()
        AiDirectNative.Apply(d,invalid)
        try {
            AiDirectNative.ContextDefaults("Excel",d,invalid)
            AiInstructionBuilder.Validate("Excel",d)
        } catch as exc {
            FileAppend("Rejected " exc.Message Chr(10),"*","UTF-8")
            continue
        }
        throw Error("Accepted invalid " JSON.stringify(invalid,0))
    }
    for name in ["Excel","文件读写"] {
        for op in AiDirectNative.Choices(name)["OperType"] {
            for mode in AiDirectNative.FileModes(op) {
                d := FileIOData()
                v := Map("FilePath","C:\sample.txt","OperType",op,"OperMode",mode,"TargetPath",mode=="重命名" ? "new.txt" : "C:\target.txt")
                if InStr(mode,"指定区域")
                    v["RowEndVar"] := 3,v["ColEndVar"] := 3
                if (op == "目标标记")
                    v["MarkConditions"] := [Map("Op","大于","Value",10)], v["MarkValue"] := "a+"
                AiDirectNative.Apply(d,v)
                AiDirectNative.ContextDefaults(name,d,v)
                d := JSON.parse(JSON.stringify(d,0),,false)
                NormalizeCommandData(name,d)
                AiInstructionBuilder.Validate(name,d)
                modes.Push([name, op, mode, d.SaveName, d.SaveType])
            }
        }
    }
    FileAppend(JSON.stringify(Map("choices",choices,"modes",modes),0), A_Args[1] "\native-" (A_PtrSize * 8) ".json","UTF-8-RAW")
    CheckF8Compatibility()
    for old, current in Map("打开浮窗界面","打开浮窗","Close UI Window","关闭浮窗","Screenshot","截图","截图提取文本","截图提取文本")
        if (RmtCommandActionKey(old) != current)
            throw Error("RMT action alias " old)
    if (RMTCMDData().CmdStr != "启用鼠标")
        throw Error("new RMT command default")
    CheckCommandLineTargets()
    CheckToggleTargets()
    CheckReleaseSelection()
    ; 时间单独取本地墙钟的秒边界，避免用 UnixNow 自证。MCP 快照另行比对。
    profiles := Map()
    languages := Map("简中","")
    loop files "Lang\*.txt"
        languages[StrReplace(A_LoopFileName,".txt")] := A_LoopFileFullPath
    for lang, path in languages {
        MainSoftData.Lang := lang
        LangKeyMap := path == "" ? Map() : ReadLanguageFile(path)
        CommandLanguageIndex(true)
        for key in ["变量提取", "循环", "按键检测", "数组", "文本处理", "注释", "等待", "网络请求", "输入"] {
            if (GetCommandKey(GetLang(key)) != key)
                throw Error("指令名称回读失败 " lang " " key)
        }
        inputEditor := InputGui()
        inputEditor.Data := InputData()
        for key in InputTypeKeys() {
            if (inputEditor._TypeKey(GetLang(key)) != key)
                throw Error("输入类型回读失败 " lang " " key)
        }
        for options in [ArrayGui.ActionKeys, OutputGui.OutputKeys, TextOpsTypeNames(), WaitGui.ConfirmModes, WindowCommandActionKeys("窗口管理"),
            ["暂停当前宏", "暂停所有宏"], ["终止当前宏", "终止所有宏"]] {
            for key in options {
                if (GetConfigKey(GetLang(key), options) != key)
                    throw Error("选项回读失败 " lang " " key)
            }
        }
        for engine in [1,2] {
            MainSoftData.SearchImageType := engine
            start := DateDiff(A_Now, "19700101000000", "Seconds") * 1000
            values := Map()
            for cls in [SearchData, SearchComboData, SearchAllData, ExVariableData, ScreenShotData,
                WaitData, TimingData, BlockCommentData, OutputData, CompareData, WindowInfoData,
                WindowManageData, AiDecisionData, BrowserData, ControlInfoData, HttpRequestData,
                TranslateData, WindowControlData, PromptData] {
                instance := cls()
                values[instance.__Class] := ExportVersionDefaults(instance)
            }
            finish := DateDiff(A_Now, "19700101000000", "Seconds") * 1000 + 999
            block := BlockCommentData()
            block.Title := "区块注释"
            if BlockCommentData.DisplayTitle(block) !== GetLang("区块注释")
                throw Error("BlockCommentData.DisplayTitle " lang)
            profiles[lang "/" engine] := Map("values",values,"start",start,"finish",finish,
                "width",A_ScreenWidth,"height",A_ScreenHeight)
        }
    }
    FileAppend(JSON.stringify(profiles,0), A_Args[1] "\defaults-" (A_PtrSize * 8) ".json","UTF-8-RAW")
    FileAppend("PASS","*")
    ExitApp(0)
} catch as err {
    FileAppend(err.Message " " err.Extra " " err.Stack,"*","UTF-8")
    ExitApp(1)
}
; JSON 库不直接序列化自定义类，只保留构造器写入的属性。
CheckReleaseSelection() {
    ; 异常和空结果必须分开，重试成功后清除失败状态。
    RmtUpdate.SetCheckResult()
    if (RmtUpdate.CheckResult != "error" || IsObject(RmtUpdate.Available))
        throw Error("更新检查失败状态不正确")
    RmtUpdate.SetCheckResult("", "")
    if (RmtUpdate.CheckResult != "current")
        throw Error("更新检查成功后未恢复状态")
    gh := '[{"published_at":"2026-12-31T00:00:00Z","assets":[{"name":"RMTv1.3F10_x64.zip","browser_download_url":"https://github.com/zclucas/RMT/releases/download/v1.3F10/RMTv1.3F10_x64.zip"}]}]'
    gc := StrReplace(StrReplace(StrReplace(gh, "github.com/zclucas", "gitcode.com/ruomengtu"), "published_at", "created_at"), "00:00:00Z", "08:45:00+08:00")
    pair := [RmtReleaseScan.ParseApi(gh)[1], RmtReleaseScan.ParseApi(gc, true)[1]]
    if (pair[2].publishedUtc != "20261231004500" || RmtReleaseScan.ParseApi(gc)[1].publishedUtc != ""
        || RmtReleaseScan.PublishedUtc("2026-13-31T00:00:00Z") != "")
        throw Error("release date parsing")
    for time in ["20261231010001", "20261231015959", "20261231020000"] {
        if RmtRelease.Ready(pair, time).Length
            throw Error("release delay boundary")
    }
    for first in [1, 2] {
        pair[first].publishedUtc := "20261231000000"
        pair[3-first].publishedUtc := "20261231004500"
        if (RmtRelease.Ready(pair, "20261231020001").Length != 2
            || RmtRelease.Ready([pair[first]], "20261231020001").Length != 1)
            throw Error("either source can unlock the release")
    }
    pair[1].publishedUtc := ""
    pair[2].publishedUtc := "20270101000000"
    if RmtRelease.Ready(pair, "20261231020001").Length
        throw Error("unknown or future release time")
    RmtUpdate.SetCheckResult("", "", true)
    if (RmtUpdate.CheckResult != "pending" || IsObject(RmtUpdate.Available))
        throw Error("pending release notification")
    builds := []
    for version in ["1.3F10", "1.3F9"] {
        for arch in ["x86", "x64"] {
            name := "RMTv" version "_" arch ".zip"
            builds.Push(RmtRelease.Asset(name, "https://github.com/zclucas/RMT/releases/download/v" version "/" name))
        }
    }
    stable := RmtRelease.Version("1.2.2")
    preview := RmtRelease.Version("1.3F8")
    if (RmtRelease.Select(builds, stable, "x64", true, true) != "")
        throw Error("stable auto update exposed preview")
    for arch in ["x64","x86"] {
        for current in [stable, preview] {
            best := RmtRelease.Select(builds, current, arch, true, current.preview)
            if (best.version.label != "1.3F10" || best.arch != arch)
                throw Error("preview selection " arch)
        }
    }
    if (RmtRelease.Select(builds, preview, "x86", false, true, "", "1.3F10") != "")
        throw Error("skipped preview")
    builds.Push(RmtRelease.Asset("RMTv1.3_x86.zip", "https://gitcode.com/ruomengtu/RMT/releases/download/v1.3/RMTv1.3_x86.zip"))
    if (RmtRelease.Select(builds, preview, "x86", false, true).version.label != "1.3"
        || RmtRelease.Select(builds, RmtRelease.Version("1.3"), "x86", false, false) != "")
        throw Error("release order")
    FileAppend("PASS release channel, architecture, F9/F10/stable and skip" Chr(10), "*")
}

CheckToggleTargets() {
    previous := MySoftData.TableInfo
    groups := MySoftData.MacroGroups
    order := MySoftData.MacroGroupOrder
    try {
        MySoftData.MacroGroups := Map("a","A","b","B")
        MySoftData.MacroGroupOrder := ["a","b"]
        tables := []
        for id in ["a","b"] {
            table := {ID:id, Symbol:"Normal", Folds:[{ID:"f", GroupID:id, Remark:"same"}],
                Items:[{ID:"row" id, FoldID:"f", Remark:"same"}]}
            table.DefineProp("GetFold", {Call:(t,key)=>t.Folds[1]})
            tables.Push(table)
        }
        MySoftData.TableInfo := tables
        graph := MacroGraphFormalMixin()
        graph._subMacroTargets := Map()
        for kind in ["模块","宏"] {
            targetID := kind == "模块" ? "f" : "rowb"
            list := graph._FormalSubMacroTargets("node", kind, targetID, "*", "b")
            if (list.Selected != 1 || SubMacroGui.TargetGroup(kind,targetID,"b") != "b")
                throw Error("toggle selection " kind)
            ids := graph._subMacroTargets["node"]
            MySoftData.TableInfo := [tables[2],tables[1]]
            choice := SubMacroGui.ToggleTarget(kind, "*", ids.Tables[2], ids.IDs[2])
            data := SubMacroData()
            data.CallType := "禁用", data.MacroType := kind
            SubMacroGui.SetToggleTarget(data,kind,choice)
            d := {}
            MacroGraphDataMixin()._CopyCommandDataToNodeFields(d,data,"宏操作")
            if (d.targetTable != "b" || d.macroSerial != targetID || (kind == "模块" ? data.Serial : data.FoldID) != "")
                throw Error("toggle roundtrip " kind)
            MySoftData.TableInfo := [tables[1]]
            if (SubMacroGui.ToggleTarget(kind, "*", ids.Tables[2], ids.IDs[2]))
                throw Error("deleted toggle target " kind)
            MySoftData.TableInfo := tables
        }
        FileAppend("PASS macro graph module and macro targets, reorder and removal" Chr(10), "*")
    } finally {
        MySoftData.TableInfo := previous
        MySoftData.MacroGroups := groups
        MySoftData.MacroGroupOrder := order
    }
}

CheckCommandLineTargets() {
    global RMT_ShowEvent, RMT_ShowEventName
    previous := MySoftData.TableInfo
    groups := MySoftData.MacroGroups
    order := MySoftData.MacroGroupOrder
    try {
        MySoftData.MacroGroups := Map("a","A","b","B")
        MySoftData.MacroGroupOrder := ["b","a"]
        items := []
        for id in ["f1","f2","f3","f2"]
            items.Push({FoldID:id, Forbid:0, ColorState:0, Pause:0})
        MySoftData.TableInfo := [{Symbol:"Normal", Items:items, Folds:[
            {ID:"f1",GroupID:"a"}, {ID:"f2",GroupID:"b"}, {ID:"f3",GroupID:"b"}]}, {Symbol:"Settings"}]
        for location, expected in Map("1-1-1",2,"1-1-2",4,"1-2-1",3,"2-1-1",1) {
            if (RmtCmdMacroDispatch(["macro","disable",location]).code)
                throw Error("failed to resolve " location)
            for i, row in items
                if (row.Forbid != (i == expected))
                    throw Error("wrong macro " location " expected " expected " index " i)
            if (RmtCmdMacroDispatch(["macro","enable",location]).code || items[expected].Forbid)
                throw Error("failed to enable " location)
        }
        for invalid in ["0-1-1","1-0-1","1-1-0","1-1-3","1-2-2","2-2-1","3-1-1","1-1","1-a-2"]
            if (!RmtCmdMacroDispatch(["macro","disable",invalid]).code)
                throw Error("accepted invalid location " invalid)
        for flag in ["--min","--admin"]
            if (RmtCmdHasAction([flag]) || !RmtCmdHasAction([flag,"macro","status","1-1-1"]))
                throw Error("launch flag " flag)
        for flag in ["--show"] {
            showArgs := RmtCmdClientArgs([flag])
            if (showArgs.Length != 1 || showArgs[1] != "--show" || RmtCmdClientArgs(["var", "set", "v", flag])[4] != flag)
                throw Error("show compatibility " flag)
        }
        ; 使用进程专属事件，避免唤醒用户正在运行的实例。
        RMT_ShowEventName := "Local\RMT_TestShow_" ProcessExist()
        RMT_ShowEvent := DllCall("CreateEventW", "Ptr", 0, "Int", false, "Int", false, "Str", RMT_ShowEventName, "Ptr")
        try {
            if (!RMT_ShowEvent || RmtCmdConsumeShow() || !RmtCmdSignalShow() || !RmtCmdConsumeShow() || RmtCmdConsumeShow())
                throw Error("show request must be consumed exactly once")
            if (RmtCmdClientArgs(["--min"])[1] != "--min" || !RmtCmdHasMutuallyExclusiveWindowFlags(["--min","--show"]))
                throw Error("background launch and explicit show")
        } finally {
            if RMT_ShowEvent
                DllCall("CloseHandle", "Ptr", RMT_ShowEvent)
            RMT_ShowEvent := 0
        }
        args := RmtCmdClientArgs(["--min","var","set","v","--min"])
        if (args.Length != 5 || args[5] != "--min" || args[1] != "--min")
            throw Error("lost value after var set")
        FileAppend("PASS command line groups, modules, macro positions and flags" Chr(10), "*")
    } finally {
        MySoftData.TableInfo := previous
        MySoftData.MacroGroups := groups
        MySoftData.MacroGroupOrder := order
    }
}

CheckF8Compatibility() {
    previous := MySoftData.DataClassMap
    MySoftData.DataClassMap := Map("如果", CompareData, "浏览器", BrowserData, "宏操作", SubMacroData)
    try {
        condition := RestoreCommandDefaults("如果", {TrueValue: 42})
        if (condition.SaveToggle || condition.SaveName != GetLang("结果") || condition.TrueValue != 42 || condition.FalseValue != 0)
            throw Error("CompareData defaults")
        old := {MacroSerial: "Item17", CallType: "触发"}
        saved := CompactCommandData("宏操作", old)
        if (saved.Serial != "Item17" || saved.HasOwnProp("MacroSerial") || !old.HasOwnProp("MacroSerial"))
            throw Error("MacroSerial export")
        target := RestoreCommandDefaults("宏操作", old)
        if (target.Serial != "Item17" || target.HasOwnProp("MacroSerial"))
            throw Error("MacroSerial restore")
        for name in ["所有宏", "其他宏", 12, 13] {
            data := {MacroType: name, CallType: "暂停"}
            CmdEnumNorm("宏操作", data)
            if (data.MacroType != "其他宏")
                throw Error("MacroType " name)
        }
        if (SubMacroGui.CallKeys().Length != 7 || SubMacroGui.CanonicalMacroType("宏", "触发") != "宏"
            || (SubMacroGui.MacroTypes("触发").Length != 2 || SubMacroGui.MacroTypes("触发")[2] != "模块")
            || (SubMacroGui.MacroTypes("插入到当前宏").Length != 2 || SubMacroGui.MacroTypes("插入到当前宏")[2] != "宏"))
            throw Error("new actions or legacy table")
        for action in ["启用", "禁用"] {
            if (SubMacroGui.CanonicalMacroType("宏", action) != "宏" || SubMacroGui.CanonicalMacroType("模块", action) != "模块")
                throw Error("toggle target " action)
        }
        for action in ["循环-跳过本轮", "循环-下一轮", "循环-跳出", "分支-跳出"] {
            jump := {MacroType: "当前宏", CallType: action}
            CmdEnumNorm("宏操作", jump)
            selected := SubMacroGui.CallIndex(jump.CallType)
            if (selected != 7 || SubMacroGui.CallKey(selected, jump.CallType) != jump.CallType || SubMacroGui.CallKey(selected) != "")
                throw Error("legacy jump editor " action)
            entry := {VariableMap: Map()}
            DirectCommandScope({token: "宏操作1", data: {MacroType: "当前宏", CallType: action}})
            OnSubMacro({Items: [entry]}, "宏操作1", 1)
            expected := action == "循环-跳过本轮" ? "循环-下一轮" : action
            if (entry.VariableMap.Count != 1 || entry.VariableMap[expected] != 1)
                throw Error("legacy flow " action)
        }
        ; 替换打开入口，只截取参数，禁止启动浏览器。
        calls := []
        original := BrowserUtil.GetOwnPropDesc("OpenUrl")
        BrowserUtil.DefineProp("OpenUrl", {Call: (cls, args*) => calls.Push(args)})
        try {
            for flags in [{UseCDP: 0}, {UseCDP: 1}, {UseDebugProtocol: 0, UseCDP: 1}, {}] {
                browser := BrowserData()
                browser.DeleteProp("UseDebugProtocol")
                for key, value in flags.OwnProps()
                    browser.%key% := value
                RestoreCommandDefaults("浏览器", browser)
                browser.Url := "https://example.invalid/"
                _ExecuteBrowserAction({}, 1, browser, "打开网址", (text) => text, "")
                if (browser.HasOwnProp("UseCDP") || calls.Length != A_Index || calls[-1][10] != Mod(A_Index + 1, 2))
                    throw Error("browser debug protocol " A_Index)
            }
        } finally {
            BrowserUtil.DefineProp("OpenUrl", original)
        }
        FileAppend("PASS F8 defaults, target IDs, legacy flow, browser flags" Chr(10), "*")
    } finally {
        DirectCommandScope("")
        MySoftData.DataClassMap := previous
    }
}

ExportVersionDefaults(value) {
    if !IsObject(value)
        return value
    if value is Array {
        items := []
        for item in value
            items.Push(ExportVersionDefaults(item))
        return items
    }
    fields := Map()
    for key, item in value is Map ? value : value.OwnProps()
        fields[key] := ExportVersionDefaults(item)
    return fields
}
#Include ..\..\RMT.ahk
#Include ..\..\Main\Util\RmtReleaseScan.ahk
