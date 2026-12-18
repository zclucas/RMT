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
    ; 时间单独取本地墙钟的秒边界，避免用 UnixNow 自证。MCP 快照另行比对。
    profiles := Map()
    languages := Map("简中","")
    loop files "Lang\*.txt"
        languages[StrReplace(A_LoopFileName,".txt")] := A_LoopFileFullPath
    for lang, path in languages {
        MainSoftData.Lang := lang
        LangKeyMap := path == "" ? Map() : ReadLanguageFile(path)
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
