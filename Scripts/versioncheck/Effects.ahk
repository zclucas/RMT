#Requires AutoHotkey v2.0
#SingleInstance Off
#NoTrayIcon
#Warn All, Off
; 由主脚本在源码快照中调用。只在全新的子目录操作样本。
if (A_Args.Length < 1 || !RegExMatch(A_Args[1], "^(files|excel|yolo)$"))
    ExitApp(2)
SetWorkingDir(A_ScriptDir "\..\..")
global tmpRoot := A_WorkingDir "\Test\" A_Args[1] "-" (A_PtrSize * 8)
if FileExist(tmpRoot)
    ExitApp(2)
DirCreate(tmpRoot "\Setting")
global SettingFile := tmpRoot "\Setting\settings.toml", SettingSection := "UserSettings"
global AppRootDir := A_WorkingDir, ProjectRootDir := A_WorkingDir
global RMT_LV_DEBUG := "debug", RMT_LV_INFO := "info", RMT_LV_WARN := "warn", RMT_LV_ERROR := "error"
global RMTLogSysMinLevel := "", RMTLogChannelLevels := Map(), RMTLogBusinessEnabled := false
global MyMainWin := {ui:""}
global MainSoftData := {Lang:"简中", SearchImageType:1}
global MySoftData := SoftData()
global LangKeyMap := Map(), LangValueMap := Map(), LangDir := A_WorkingDir "\Lang"
global Cfg_Cache := Map(), Cfg_BatchDepth := 0, Cfg_BatchDirty := Map(), Cfg_Dirty := Map()
global Cfg_LastWriteAt := 0, Cfg_FirstDirtyAt := 0, Cfg_PumpOn := false, Cfg_PumpFn := 0
global CfgDebounceMs := 400, CfgMaxDelayMs := 3000
try {
    MainSoftData := MainConfig()
    MainSoftData.Lang := "简中"
    RmtPaths.Root := tmpRoot
    RmtPaths.DefineProp("Cache",{Call:(cls,name:="")=>RmtPaths.Join(tmpRoot "\Cache",name)})
    YoloModelStore.DefineProp("File",{Call:(*)=>tmpRoot "\Setting\YoloModels.toml"})
    MySoftData.DataClassMap := Map("文件读写",FileIOData,"Excel",FileIOData,"YOLO",YoloData)
    token := Gdip_Startup()
    MainSoftData.AiAccessMode := "完全访问"
    global MySetGlobalVariable := SetGlobalVariable, MySetGlobalArray := SetGlobalArray
    MySoftData.VariableMap := Map(), MySoftData.ArrayMap := Map()
    item := MacroItem()
    item.ID := "adapt"
    table := {ID:item.ID, Index:0, Items:[item], Folds:[]}
    switch A_Args[1] {
        case "files":
            agent := AiAgentTools()
            tools := agent.Definitions()
            if (JSON.parse(tools).Length != 4 || InStr(tools, "draw_image"))
                throw Error("initial tools")
            agent.Discover("search_tools",Map("query","draw_image"))
            if (!InStr(agent.Definitions(), "draw_image"))
                throw Error("tool discovery")
            matches := agent.Discover("search_tools",Map("query","宏 查询 列表"))
            if (!InStr(matches,"list_macros"))
                throw Error("multi-term tool search")
            agent.Discover("search_tools", Map("query","rmt_wait"))
            raw := '{"condition":"duration","ms":100}'
            ; 查到工具不代表它已经出现在上次请求中。
            for phase in ["pending","available","malformed","wrongType","revoked"] {
                if (phase == "available")
                    agent.Definitions()
                if (phase == "revoked")
                    MainSoftData.AiAccessMode := "只读"
                name := "rmt_wait"
                args := phase == "malformed" ? '{"condition":' : phase == "wrongType" ? '{"condition":"duration","ms":"100"}' : raw
                rejected := false
                try parsed := agent.Resolve(&name, &args)
                catch
                    rejected := true
                if (rejected != (phase != "available"))
                    throw Error("tool availability " phase)
                if (!rejected && (name != "execute_instruction" || parsed["command"] != "等待" || parsed["parameters"]["ms"] != 100))
                    throw Error("tool argument mapping")
            }
            if (JSON.parse(agent.Definitions()).Length != 4)
                throw Error("stale tools")
            guard := AiToolLoopGuard()
            missing := Map("tab",1,"index",1)
            loop 2
                guard.Record("read_macro_step",missing,'{"ok":false}')
            if (guard.Check("read_macro_step", missing).execute
                || !guard.Check("read_macro_step",Map("tab",1,"index",1,"command_index",1)).execute)
                throw Error("corrected arguments blocked")
            loop 2
                guard.Record("read_macro",missing,'{"ok":true}')
            if (guard.Check("read_macro",missing).execute || !guard.Check("read_macro",Map("tab",1,"index",2)).execute)
                throw Error("repeated read")
            loop 4
                if (guard.Invalid("bad","{") != (A_Index == 4))
                    throw Error("invalid tool loop")
            MainSoftData.AiAccessMode := "完全访问"
            if (!InStr(agent.Discover("search_skills",Map("query","宏编辑")),"macro-editor")
                || !InStr(agent.Discover("read_skill",Map("name","macro-editor")),"read_macro_step"))
                throw Error("skill discovery")
            img := tmpRoot "\sample.png"
            bmp := Gdip_CreateBitmap(1200,600)
            Gdip_SaveBitmapToFile(bmp,img)
            Gdip_DisposeImage(bmp)
            msg := Map("role","user","content","test","localImages",[img,img])
            if InStr(AiAssist._BuildMessagesJson([msg]),"base64")
                throw Error("history contains image data")
            ; 同样的输入更换连接和任意模型名后，消息内容、图片顺序和工具契约应保持一致。
            expected := ""
            for url in [AiLocalModels.Endpoint, "https://example.invalid/v1"] {
                adapter := AiModelAdapter("test-model-" A_Index, url)
                packet := JSON.parse(adapter.ChatPayload([msg,msg], tools))
                payload := packet["messages"]
                if (payload[1]["content"] != "test" || payload[2]["content"].Length != 3
                    || !InStr(payload[2]["content"][3]["image_url"]["url"], "data:image/png;base64,"))
                    throw Error("images")
                input := "不要执行，解释等待3秒"
                draw := JSON.parse(adapter.ChatPayload([Map("role","user","content",input)],tools))
                if (draw["messages"][1]["content"] !== input || draw["tool_choice"] != "auto")
                    throw Error("model driven chat")
                actual := JSON.stringify([payload,draw["tools"]],0)
                if (expected != "" && expected != actual)
                    throw Error("inconsistent model request")
                expected := actual
            }
            for op in ["创建","复制","获取文件列表","是否存在"] {
                kind := op=="获取文件列表" ? "文件夹操作" : op=="是否存在" ? "文件信息" : "文件操作"
                v := Map("FilePath",op=="获取文件列表" ? tmpRoot : tmpRoot "\input.txt","OperType",kind,"OperMode",op,"ConflictMode","跳过")
                if op=="复制"
                    v["TargetPath"] := tmpRoot "\output.txt"
                AiDirectNative.Execute("文件读写",Map("data",v),table,item)
            }
            listed := Map()
            for path in MySoftData.ArrayMap["ResArr"]
                listed[path] := true
            if !listed.Has(tmpRoot "\input.txt") || !listed.Has(tmpRoot "\output.txt") || !MySoftData.VariableMap["Content"]
                throw Error("file result")
            CheckRunEffects(tmpRoot, table, item)
        case "excel":
            MainSoftData.ExcelBackend := "AHK（兼容）"
            xl := ComObject("Excel.Application")
            ; 创建和回读使用独立后台实例，避免复用已经关闭的工作簿对象。
            try {
                xl.DisplayAlerts := false, xl.EnableEvents := false
                workbook := xl.Workbooks.Add()
                sheet := workbook.Sheets(1)
                sheet.Cells(1,1).Value := 30
                sheet.Cells(2,1).Value := 5
                bookPath := tmpRoot "\mark.xlsx"
                workbook.SaveAs(bookPath,51)
                workbook.Close(false)
                sheet := "", workbook := ""
            } finally {
                xl.Quit()
            }
            v := Map("FilePath",bookPath,"OperType","目标标记","MarkRange","指定列","RowEndVar",2,"MarkConditions",[Map("Op","大于","Value",10)],"MarkColor","#FF0000")
            AiDirectNative.Execute("Excel",Map("data",v),table,item)
            xl := ComObject("Excel.Application")
            try {
                xl.DisplayAlerts := false, xl.EnableEvents := false
                workbook := xl.Workbooks.Open(bookPath,0,true)
                sheet := workbook.Sheets(1)
                if sheet.Cells(1,1).Interior.Color != 255 || sheet.Cells(2,1).Interior.Color == 255
                    throw Error("Excel mark")
                workbook.Close(false)
            } finally {
                xl.Quit()
            }
        case "yolo":
            Yolo.DefineProp("Dir",{Call:(*)=>A_WorkingDir "\Plugins\YOLO\" (A_PtrSize == 8 ? "x64" : "x86")})
            YoloModelStore.Set("SampleDetector",A_Args[2])
            MainSoftData.YoloDevice := "CPU"
            v := Map("Source","图片文件","ModelName","SampleDetector","ImagePath",A_Args[3],"CountVar","Found")
            result := AiDirectNative.Execute("YOLO",Map("data",v),table,item)
            if !MySoftData.VariableMap.Has("Found") || MySoftData.VariableMap["Found"] < 1
                throw Error("YOLO " JSON.stringify(result,0))
            FileAppend("Detections " MySoftData.VariableMap["Found"] " ","*")
    }
    FileAppend("PASS","*")
    ExitApp(0)
} catch as err {
    FileAppend(err.Message " " err.Extra " " err.Stack,"*","UTF-8")
    ExitApp(1)
}
CheckRunEffects(root, table, item) {
    dir := root "\运行 样本"
    DirCreate(dir)
    inputPath := dir "\输入.txt"
    FileAppend("F8-file", inputPath, "UTF-8-RAW")
    options := {In:"UTF-8",Out:"UTF-8",Err:"UTF-8"}
    env := [{Key:"RMT_F8_CHECK",Value:"first",Mode:"overwrite",Mask:1},
            {Key:"RMT_F8_CHECK",Value:"ignored",Mode:"inherit",Mask:1},
            {Key:"RMT_F8_CHECK",Value:"last",Mode:"append",Mask:1}]
    code := _RunCommand('"' A_ComSpec '" /d /c findstr F8', 0, options, "", &out, &err, item, env, inputPath, dir)
    if (code || Trim(out, " `r`n") != "F8-file" || err != "")
        throw Error("file stdin " code " " out " " err)
    rejected := false
    try _RunCommand('"' A_ComSpec '" /d /c exit 0', 0, options, "", &out, &err, item, env, inputPath ".missing", dir)
    catch as failure
        rejected := InStr(failure.Message, GetLang("文件不存在"))
    if (!rejected)
        throw Error("missing stdin file accepted")
    for mode in ["不等待", "等待+返回值"] {
        file := "output" A_Index ".txt"
        cfg := RunData()
        cfg.Mode := mode
        cfg.Option := "后台"
        cfg.WorkingDir := dir
        cfg.EnvVars := env
        cfg.SaveNameArr := ["ExitCode"]
        cfg.Target := '"' A_ComSpec '" /d /c echo %RMT_F8_CHECK%>' file
        DirectCommandScope({token:"运行1",data:cfg})
        try OnRunFile(table, "运行1", 1)
        finally DirectCommandScope("")
        text := ""
        loop 100 {
            try text := Trim(FileRead(dir "\" file, "UTF-8"), " `r`n")
            if (text != "")
                break
            Sleep(25)
        }
        if (text != "first;last")
            throw Error("child environment " mode)
    }
    FileAppend("PASS file stdin, missing file, working dir and environment" Chr(10), "*")
}
#Include ..\..\RMT.ahk
