#Requires AutoHotkey v2.0

; =====================================================================
; 翻译指令编辑器。
;
; 独立实现，不继承任何窗口类：开窗、模态、关闭这些窗口生命周期在本类里各写一份，
; 只与其它指令编辑器共用 CmdEditorForm 的行 / 控件工厂。
;
; 标题栏执行钮 / Alt+L 试译：按当前界面配置跑一次翻译，译文与耗时弹独立窗口。
; 模型、设备和术语表统一读取设置中的翻译模块。
; =====================================================================

class TranslateGui {
    static TextFields := ["Text", "ResultVar", "TargetCustom"]
    static Choices := Map("Target", TranslateCommand.Targets)

    __new() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this.SerialStr := ""
        this.Data := ""
        this._title := ""
        this._glossary := []   ; 结构化术语
        this._glossSeq := 0
        this._glossBound := Map()  ; 已登记过 Click 回调的标签按钮 id（OnEvent 是 Push 会叠）
        this._textEditor := ""
    }

    ; 打开编辑器。Init 里的多次控件更新先攒着，一次性批投递，避免几十次 IPC。
    ShowGui(cmd) {
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._BuildAndShow()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._batching := true
        try this.Init(cmd)
        finally {
            this._flushBatch()
        }
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this))) {
            this._CloseWindow()
            return
        }
        if (!this._closed)
            this.ToggleFunc(true)
        ; 延迟查缺组件与模型：建窗消息里不能弹对话框，SetTimer(-50) 等窗口稳了再问
        SetTimer(ObjBindMethod(this, "_EnsureReady"), -50)
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        if (IsObject(this.ui) && this._batch.Length > 0) {
            this.ui.BatchUpdate(this._batch)
            this._batch := []
        }
    }

    _BuildAndShow() {
        this._closed := false
        title := this.ParentTile GetLang("翻译编辑器")
        this._title := title
        height := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(height, "Auto")
        XAMLHost.AddCmdTitleBar(main, title, height)
        body := main.Add("StackPanel").Grid_Row(1).Margin("16,8,16,12").Grid_IsSharedSizeScope("True")

        head := body.Add("Grid").Margin("0,4").Cols("*", 16, "*")
        this._Choice(this._Row(head, "目标语言", "Target"), "Target", TranslateGui.Choices["Target"])
        this._TextBox(this._Row(head, "备注", "Remark").Grid_Column(2), "Remark").Grid_Column(1)

        ; 目标语言选「自定义」时展开，填任意语言名（模型支持 150 种语言）
        tcRow := this._Row(body, "自定义语言", "TargetCustom", GetLang("填语言名称，模型支持 150 种语言。"))
        tcRow.Visibility("Collapsed")
        this._TextBox(tcRow, "TargetCustom").Grid_Column(1)

        content := this._Row(body, "内容", "Text", GetLang("填写原文，支持文本构造和 {变量}。"), "Top")
            .Add("Border").Grid_Column(1).Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).CornerRadius(3).Add("Grid")
        this._TextBox(content, "Text", 64).BorderThickness(0).Background("Transparent").Padding("1.5,0,30,3")
        CmdEditorForm.IconButton(content, "BtnEditText", 0xE70F, "文本构造")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,3,3,0")
        ; 术语表：存量渲染成标签流（WrapPanel，标签尾部带 ✕ 删除），增删用
        ; AddXamlItem 整片重建；添加区固定在标签流最下面，一框原文一框译文点 + 添加，
        ; 用户不用考虑 原文:译文 格式。
        results := body.Add("Grid").Margin("0,4").Cols("*", 16, "*")
        this._Variable(results, "结果变量", "ResultVar", 0, GetLang("译文写入该变量。"))
        CommandTimeoutFields.Add(body, false, , , CmdEditorForm.LabelWidth())

        CmdEditorForm.Footer(body)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", height)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' CmdEditorForm.Width '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("Target", "SelectionChanged", XamlWin.BindCurrent(this, "OnTargetChanged"))
        this.ui.OnEvent("BtnEditText", "Click", ObjBindMethod(this, "OnEditText"))
        BindCmdEditorChrome(this.ui, "#指令手册/翻译", ObjBindMethod(this, "RunTest"))
    }

    _Row(body, label, name := "", tip := "", alignment := "Center") {
        rowName := name != "" ? name "Row" : ""
        labelName := name != "" ? name "Label" : ""
        return CmdEditorForm.Row(body, label, rowName, "CommandLabel", alignment, labelName, tip)
    }

    _TextBox(parent, name, height := 28) {
        box := parent.Add("TextBox").Name(name).Height(height).MinHeight(height)
            .Padding("2,2").Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        if (height > 30) {
            box.AcceptsReturn("True").TextWrapping("Wrap").VerticalContentAlignment("Top")
                .ScrollViewer_VerticalScrollBarVisibility("Auto")
                .Style("{StaticResource RmtMultiLineTextBox}")
        } else {
            box.VerticalContentAlignment("Center").Style("{StaticResource RmtSingleLineTextBox}")
        }
        return box
    }

    _Choice(parent, name, values) {
        box := parent.Add("ComboBox").Name(name).Height(28).MinHeight(28).Padding("7,0,23,0").SelectedIndex(0)
        for value in values
            box.Add("ComboBoxItem").Content(GetLang(value)).Tag(value)
        return box.Grid_Column(1)
    }

    _Variable(grid, label, name, column := 0, tip := "") {
        row := this._Row(grid, label, name, tip).Grid_Column(column)
        combo := row.Add("ComboBox").Name(name).Height(28).MinHeight(28).IsEditable("True").Padding("5,0,21,0")
        return combo.Grid_Column(1)
    }

    Init(cmd) {
        parts := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := parts.Length ? parts[1] : AllocateCommandSerial("翻译")
        this.Data := GetMacroCMDData(this.SerialStr)
        this._ComboPush("Remark", "Text", parts.Length >= 2 ? parts[2] : "")

        for varName in GetGuiVarArr() {
            if (varName == "")
                continue
            for name in ["ResultVar"]
                this._ComboPush(name, "AddItem", varName)
        }
        for name in TranslateGui.TextFields
            this._ComboPush(name, "Text", String(this.Data.%name%))
        this._ComboPush("Text", "Text", TranslateCommand.EditorText(this.Data))
        for name, values in TranslateGui.Choices {
            value := CurrentCommandChoice(this.Data.%name%, values)
            this._ComboPush(name, "SelectedIndex", CurrentCommandChoiceIndex(value, values))
        }
        ; Init 阶段批量更新尚未提交，Query 取不到刚设的下拉值，按存储值直接算初始显隐
        this._ComboPush("TargetCustomRow", "Visibility",
            CurrentCommandChoice(this.Data.Target, TranslateCommand.Targets) == "自定义" ? "Visible" : "Collapsed")
        CommandTimeoutFields.Init(this.ui, this.Data.RemoteTimeout ? this.Data.TimeoutMs : TranslateCommand.TimeoutMs(),
            this.Data.TimeoutAction, this.Data.TimeoutStatusVar)
        this._UpdateEngineFields(TranslateCommand.IsLocal(TranslateCommand.Settings().Engine))
    }

    _ReadData() {
        data := TranslateData()
        data.SerialStr := this.Data.SerialStr
        for name in TranslateGui.TextFields
            data.%name% := this.ui.Query(name)
        for name in ["Target"]
            data.%name% := TranslateGui._ChoiceValue(this.ui.Query(name), TranslateGui.Choices[name])
        data := TranslateCommand.WithSettings(data)
        data.Source := "内容"
        data.ErrorVar := this.Data.ErrorVar
        data.RemoteTimeout := true
        if (!TranslateCommand.IsLocal(data.Engine))
            CommandTimeoutFields.Read(this.ui, data)
        else {
            data.TimeoutMs := this.Data.RemoteTimeout ? this.Data.TimeoutMs : TranslateCommand.TimeoutMs()
            data.TimeoutAction := this.Data.TimeoutAction
            data.TimeoutStatusVar := this.Data.TimeoutStatusVar
        }
        data.ResultVar := GetVarName(Trim(data.ResultVar))
        data.ErrorVar := GetVarName(Trim(data.ErrorVar))
        return data
    }

    static _ChoiceValue(text, values) {
        for value in values
            if (GetLang(value) == text)
                return value
        return values[1]
    }

    CheckIfValid() {
        data := this._ReadData()
        if (TranslateCommand.UsesTimeout(data)) {
            if (!TimeoutPolicy.ValidMs(data.TimeoutMs)) {
                RmtDialog.Info(GetLang("超时时间应为 1～3600000 毫秒。"), GetLang("翻译"), this.Hwnd())
                return false
            }
            if (!CommandTimeoutFields.ValidateStatus(data, data.ResultVar, data.ErrorVar))
                return false
        }
        if (data.Target == "自定义" && Trim(data.TargetCustom) == "") {
            RmtDialog.Info(GetLang("自定义目标语言不能为空"), GetLang("翻译"), this.Hwnd())
            return false
        }
        if (data.ResultVar != "" && data.ResultVar = data.ErrorVar) {
            RmtDialog.Info(GetLang("结果变量和错误变量不能相同。"), GetLang("翻译"), this.Hwnd())
            return false
        }
        for name in [data.ResultVar, data.ErrorVar]
            if (name != "" && !CheckVarNameIfValid(name))
                return false
        return true
    }

    SaveData() {
        this.Data := this._ReadData()
        RegisterTranslateVars(this.Data)
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return CorrectRemark(GetLang("翻译") RegExReplace(this.Data.SerialStr, "\D+"), this.ui.Query("Remark"))
    }

    ; ---------- 执行：按当前配置试译一次 ----------

    ; 标题栏执行钮 / Alt+L 同一动作。本地引擎同步推理约一秒，AI 通道走一次同步请求。
    RunTest() {
        if (!IsObject(this.ui) || this._closed)
            return
        if (!this.CheckIfValid())
            return
        data := this._ReadData()
        text := TranslateCommand.ReadSource(data, (value) => TranslateGui.ResolvePreviewText(value))
        text := Trim(text)
        if (text == "") {
            RmtDialog.Info(GetLang("翻译内容为空"), GetLang("翻译"), this.Hwnd())
            return
        }
        timedOut := false
        elapsedMs := 0
        try {
            target := TranslateCommand.ResolveTarget(data)
            promptTarget := TranslateCommand.TargetPrompt.Has(target) ? TranslateCommand.TargetPrompt[target] : target
            if (TranslateCommand.IsLocal(data.Engine))
                result := TranslateCommand.ExecuteLocal(text, promptTarget, data.GlossaryItems, data, () => false, &timedOut, &elapsedMs)
            else
            {
                if (TranslateCommand.UsesTimeout(data))
                    data.TimeoutMs := TimeoutPolicy.ResolveMs(data.TimeoutMs, (value) => TranslateGui.ResolvePreviewText(value))
                result := TranslateCommand.ExecuteRemote(text, promptTarget, data.GlossaryItems, data, () => false, &timedOut, &elapsedMs)
                if (timedOut)
                    throw TranslateCommand.UserError(GetLang("请求超时"))
            }
        } catch as e {
            message := e.Message
            if (SubStr(message, 1, StrLen(TranslateCommand.MissingModelPrefix)) == TranslateCommand.MissingModelPrefix) {
                modelName := SubStr(message, StrLen(TranslateCommand.MissingModelPrefix) + 1)
                TranslateGui._PromptModelDownload(modelName)
                return
            }
            if (SubStr(message, 1, StrLen(TranslateCommand.FriendlyErrorPrefix)) == TranslateCommand.FriendlyErrorPrefix)
                message := SubStr(message, StrLen(TranslateCommand.FriendlyErrorPrefix) + 1)
            RmtDialog.Info(message, GetLang("翻译"), this.Hwnd())
            return
        }
        ; 结果独立弹窗：耗时一行 + 译文（长文本走 RmtDialog 的只读框，可复制）
        hint := timedOut ? GetLang("结果可能不完整") "`n`n" : ""
        RmtDialog.Info(Format(GetLang("试译耗时 {} 毫秒"), elapsedMs) "`n`n" hint result, GetLang("试译结果"), this.Hwnd())
    }

    ; Alt+L 与标题栏执行钮同一动作；关窗必须摘掉，否则编辑器关了热键还在。
    ; 重开时必须显式传 "On"：Hotkey(k, "Off") 只留禁用变体，不传 "On" 会挂在禁用变体上。
    ToggleFunc(state) {
        if (state)
            Hotkey("!l", XamlWin.BindCurrent(this, "RunTest"), "On")
        else
            try Hotkey("!l", "Off")
    }

    ; 目标语言切到/切离「自定义」时显隐自定义语言行
    OnTargetChanged(state, ctrl, event) {
        if (!IsObject(this.ui))
            return
        value := TranslateGui._ChoiceValue(this.ui.Query("Target"), TranslateGui.Choices["Target"])
        this.ui.Update("TargetCustomRow", "Visibility", value == "自定义" ? "Visible" : "Collapsed")
    }

    static ResolvePreviewText(text) => GetReplaceVarText({Items:[{VariableMap:Map()}]}, 1, text, false)

    OnEditText(*) {
        ui := this.ui
        SetTimer((*) => this._OpenTextEditor(ui), -1)
    }

    _OpenTextEditor(ui) {
        if (this.ui != ui || !IsObject(ui))
            return
        if (!IsObject(this._textEditor))
            this._textEditor := CharVarEditGui()
        this._textEditor.OwnerHwnd := this.Hwnd()
        this._textEditor.ParentTile := this.ParentTile
        this._textEditor.SureBtnAction := (text) => this.ui == ui ? ui.Update("Text", "Text", text) : ""
        this._textEditor.ShowGui(ui.Query("Text"))
    }

    ; ---------- 术语表标签流（非标准控件：AddXamlItem 动态标签，尾部 ✕ 删除） ----------
    ;
    ; WrapPanel 不支持按条删除（RemoveItem 只认 ItemsControl），所以增删一律
    ; ClearItems + 逐条 AddXamlItem 整片重建；重建后的按钮是新实例，必须
    ; BindEventBatched 重新挂一次（引擎按实例去重）。回调登记走 host.OnEvent，
    ; 它是 Push 会叠回调——每个 id 只登记一次（_glossBound 去重），id 不复用。

    _GlossChipXaml(id, text) {
        esc := this._EscapeXml(text)
        return '<Border xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
            . ' Tag="' esc '" CornerRadius="6" Background="{DynamicResource InputBg}"'
            . ' BorderBrush="{DynamicResource InputStroke}" BorderThickness="1" Margin="0,2,6,2" Padding="8,2">'
            . '<StackPanel Orientation="Horizontal">'
            . '<TextBlock Text="' esc '" Foreground="{DynamicResource InputText}" VerticalAlignment="Center" Margin="0,0,4,0"/>'
            . '<Button Name="BtnGlossDel_' id '" Content="✕" FontSize="15" Padding="3,1" Margin="0,-2,-3,0"'
            . ' Background="Transparent" BorderThickness="1" Foreground="{DynamicResource InputText}"'
            . ' VerticalAlignment="Center" Cursor="Hand"/>'
            . '</StackPanel></Border>'
    }

    _RebuildGlossaryChips() {
        if (!IsObject(this.ui))
            return
        updates := [{ControlName: "GlossaryTags", PropertyName: "ClearItems", Value: ""}]
        for item in this._glossary {
            text := item.source " → " item.target
            updates.Push({ControlName: "GlossaryTags", PropertyName: "AddXamlItem", Value: this._GlossChipXaml(item.id, text)})
        }
        this.ui.BatchUpdate(updates)
        for item in this._glossary {
            if (!this._glossBound.Has(item.id)) {
                this._glossBound[item.id] := true
                this.ui.OnEvent("BtnGlossDel_" item.id, "Click", this._GlossDelHandler(item.id))
            }
            ; 重建后是新实例，强制引擎重挂一次（OnEvent 已登记过回调，不再 Push）
            this.ui.BindEventBatched("BtnGlossDel_" item.id, "Click")
        }
    }

    ; 每个条目一个独立闭包，id 是本次调用的局部量，不受后续循环影响
    _GlossDelHandler(id) {
        return (state, ctrl, event) => this.OnGlossDelId(id)
    }

    OnGlossAdd(state, ctrl, event) {
        if (!IsObject(this.ui))
            return
        src := this.ui.Query("GlossarySrc")
        dst := this.ui.Query("GlossaryDst")
        if (Trim(src) == "" || Trim(dst) == "") {
            RmtDialog.Info(GetLang("原文和译文都要填，才能添加一条术语对照。"), GetLang("翻译"), this.Hwnd())
            return
        }
        for item in this._glossary {
            if (item.source == src && item.target == dst) {
                RmtDialog.Info(GetLang("这条术语对照已经在列表里。"), GetLang("翻译"), this.Hwnd())
                return
            }
            if (item.source == src) {
                RmtDialog.Info(GetLang("原文已存在，请先删除旧术语对照。"), GetLang("翻译"), this.Hwnd())
                return
            }
        }
        this._glossSeq++
        this._glossary.Push({id: this._glossSeq, source: src, target: dst})
        this._RebuildGlossaryChips()
        this.ui.BatchUpdate([
            {ControlName: "GlossarySrc", PropertyName: "Text", Value: ""},
            {ControlName: "GlossaryDst", PropertyName: "Text", Value: ""}
        ])
    }

    OnGlossDelId(id) {
        if (!IsObject(this.ui))
            return
        for idx, item in this._glossary {
            if (item.id == id) {
                this._glossary.RemoveAt(idx)
                break
            }
        }
        this._RebuildGlossaryChips()
    }

    ; ---------- 组件与模型按需下载 ----------

    ; Translate.zip 覆盖的全部运行库文件；与 SelfCheck.ahk 的翻译 optionalFiles
    ; 同一份清单，增删要两处同步。模型 GGUF 不在包里，走下面的模型下载。
    static MissingRuntimeFiles(missingOnly := true) {
        if (A_PtrSize == 4)
            return []
        dir := A_WorkingDir "\Plugins\Translate\x64\"
        files := ["TranslateDll.dll", "llama.dll", "ggml.dll", "ggml-base.dll", "ggml-vulkan.dll"
            , "ggml-cpu-x64.dll", "ggml-cpu-sse42.dll", "ggml-cpu-sandybridge.dll", "ggml-cpu-haswell.dll"
            , "ggml-cpu-skylakex.dll", "ggml-cpu-cannonlake.dll", "ggml-cpu-cascadelake.dll"
            , "ggml-cpu-icelake.dll", "ggml-cpu-alderlake.dll"]
        missing := []
        for file in files
            if (!missingOnly || RmtAssetMissing(dir file))
                missing.Push({fullPath: dir file, entry: file})
        return missing
    }

    ; 大模型直接使用上游地址，不经 RMTAssets 中转。
    static _ModelUrls(modelName) {
        repo := InStr(modelName, "-9B") ? "IndexTeam/Index-Translate-9B-GGUF" : "IndexTeam/Index-Translate-2B-GGUF"
        return ["https://modelscope.cn/models/" repo "/resolve/master/" modelName,
                "https://huggingface.co/" repo "/resolve/main/" modelName]
    }

    ; 模型下载由通用下载管理器执行；翻译模块只提供来源、目标和完成提示。
    static BeginModelDownload(modelName, urls := 0) {
        if (TranslateEngine.HasModel(modelName))
            return
        if (!IsObject(urls)) {
            sourceUrl := RmtDownloadSource.Choose(Format(GetLang("请选择“{}”的下载源。"), modelName), GetLang("翻译模型"), TranslateGui._ModelUrls(modelName))
            if (sourceUrl == "")
                return
            urls := [sourceUrl]
        }
        savePath := A_WorkingDir "\Plugins\Translate\models\" modelName
        minBytes := InStr(modelName, "-9B") ? 5000 * 1024 * 1024 : 1200 * 1024 * 1024
        try {
            RmtDownloadManager.Enqueue(Format(GetLang("翻译模型：{}"), modelName),
                IsObject(urls) ? urls : TranslateGui._ModelUrls(modelName), savePath, minBytes, 7200,
                (job) => TranslateGui._OnModelDownloadComplete(job),
                modelName == TranslateEngine.DefaultModel ? "Common" : "")
        } catch as error {
            RMTErrorShow("翻译模型下载任务创建失败：" error.Message, RMT_LV_ERROR, "TranslateGui")
            Toast.Error(GetLang("翻译模型下载失败，请在下载管理中重试。"))
        }
    }

    static _OnModelDownloadComplete(job) {
        if (job.status == "failed")
            Toast.Error(GetLang("翻译模型下载失败，请在下载管理中重试。"))
    }

    static _PromptModelDownload(modelName) {
        if (TranslateEngine.HasModel(modelName))
            return
        sizeHint := InStr(modelName, "-9B") ? "5.9 GB" : "1.3 GB"
        prompt := Format(GetLang("本地翻译模型未下载（{}，约 {}），是否加入后台下载？"), modelName, sizeHint)
        url := RmtDownloadSource.Choose(prompt, GetLang("翻译"), TranslateGui._ModelUrls(modelName))
        if (url != "")
            TranslateGui.BeginModelDownload(modelName, [url])
    }

    static RequestInternalDownload(assetId) {
        if (assetId == "viiper") {
            RmtViiperSetup.RequestDownload()
            return
        }
        prefix := "translate-model:"
        if (SubStr(assetId, 1, StrLen(prefix)) != prefix)
            return
        modelName := SubStr(assetId, StrLen(prefix) + 1)
        validModel := false
        for _, name in TranslateCommand.EngineModels
            if (name == modelName) {
                validModel := true
                break
            }
        if (!validModel)
            return
        SetTimer((*) => TranslateGui._PromptModelDownload(modelName), -10)
    }

    static _DownloadRuntimeFiles(sourceUrl := "") {
        missing := TranslateGui.MissingRuntimeFiles()
        if (!missing.Length)
            return
        target := RmtCacheDir() "\Downloads\" RmtAssetsReleaseTag() "\Translate.zip"
        url := sourceUrl != "" ? sourceUrl : RmtDownloadSource.Choose(GetLang("请选择翻译组件的下载源。"), GetLang("翻译"),
            RmtAssetsBaseUrl(RmtAssetsReleaseTag()) "Translate.zip")
        if (url == "")
            return
        try {
            RmtDownloadManager.Enqueue(GetLang("翻译组件"), [url], target, 10 * 1024 * 1024, 120,
                (job) => TranslateGui._OnRuntimeDownloadComplete(job, missing))
        } catch as error {
            RMTErrorShow("翻译组件下载任务创建失败：" error.Message, RMT_LV_ERROR, "TranslateGui")
            Toast.Error(GetLang("翻译组件下载失败，请在下载管理中重试。"))
        }
    }

    static _OnRuntimeDownloadComplete(job, files) {
        if (job.status != "completed") {
            if (job.status == "failed")
                Toast.Error(GetLang("翻译组件下载失败，请在下载管理中重试。"))
            return
        }
        SetTimer((*) => TranslateGui._ExtractRuntimeBundle(job.targetPath, files), -10)
    }

    static _ExtractRuntimeBundle(zipPath, files) {
        progress := RmtProgress(GetLang("安装翻译组件"), GetLang("正在解压"),
            XamlWin.ActiveOwner())
        result := ""
        try {
            progress.Show()
            result := RmtExtractAssetBundle(zipPath, files, progress)
        } finally progress.Close()
        if (result != "ok")
            Toast.Error(GetLang("翻译组件下载完成，但解压失败。"))
    }

    _EnsureReady() {
        if (this._closed || !IsObject(this.ui))
            return
        ; 组件查缺优先：模型下载依赖 DLL 就位，别让两件事一起弹
        missing := TranslateGui.MissingRuntimeFiles()
        if (missing.Length) {
            list := ""
            for file in missing
                list .= "`n  · " file.entry
            prompt := Format(GetLang("翻译组件缺少 {} 个文件：{}`n`n是否立即下载补齐？"), missing.Length, list)
            url := RmtDownloadSource.Choose(prompt, GetLang("翻译"), RmtAssetsBaseUrl(RmtAssetsReleaseTag()) "Translate.zip", this.Hwnd())
            if (url != "")
                TranslateGui._DownloadRuntimeFiles(url)
            return
        }
        engine := TranslateCommand.Settings().Engine
        if (!TranslateCommand.IsLocal(engine))
            return
        modelName := TranslateCommand.EngineModels[engine]
        if (TranslateEngine.HasModel(modelName))
            return
        TranslateGui._PromptModelDownload(modelName)
    }

    _UpdateEngineFields(isLocal) {
        this._ComboPush("CommandTimeoutRow", "Visibility", isLocal ? "Collapsed" : "Visible")
    }

    ; ---------- 窗口生命周期 ----------

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveData()
        action := this.SureBtnAction
        action(this.GetCommandStr())
        this._CloseWindow()
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
        this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    _CloseWindow() {
        this.ToggleFunc(false)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }
}

class TranslateGlossaryGui extends TranslateGui {
    ShowItems(items, onSave, owner := "") {
        this.OwnerHwnd := owner, this._onSaveGlossary := onSave
        this._glossary := [], this._glossSeq := 0, this._glossBound := Map()
        this._glossMode := 0
        for item in items
            this._glossary.Push({id:++this._glossSeq, source:item.source, target:item.target})
        this._BuildAndShow()
        if (owner != "" && MainSoftData.IsModalSubGui)
            try SafeGuiFromHwnd(owner).Opt("+Disabled")
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this._CloseWindow()
    }

    _BuildAndShow() {
        this._closed := false
        height := XAMLHost.CmdTitleBarHeight(), title := GetLang("术语表")
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize()).Rows(height, "Auto")
        XAMLHost.AddCmdTitleBar(main, title, height)
        body := main.Add("StackPanel").Grid_Row(1).Margin("12,8,12,12")
        modes := body.Add("StackPanel").Orientation("Horizontal").Margin("0,0,0,8")
            .InjectResources(StrReplace(XamlTabOptionStyle(false), "ToggleButton", "RadioButton"))
        for index, label in ["映射编辑", "文本编辑"]
            modes.Add("RadioButton").Name("GlossaryMode" (index - 1)).Content(GetLang(label)).GroupName("GlossaryMode")
                .Style("{StaticResource SetTabButton}").Margin("0,0,8,0")
                .IsChecked(index == 1 ? "True" : "False")
        editorHeight := 280
        ; Hidden 保留文本编辑区的测量高度，两种模式共用同一块编辑空间。
        editor := body.Add("Grid")
        mapping := editor.Add("Grid").Name("GlossaryMappingPanel").Rows("*", "Auto")
            .Height("{Binding ActualHeight, ElementName=GlossaryTextPanel}")
        mapping.Add("ScrollViewer").Name("GlossaryMappingScroll").Grid_Row(0)
            .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled")
            .Add("WrapPanel").Name("GlossaryTags")
        add := mapping.Add("Grid").Grid_Row(1).Margin("0,8,0,0").Cols("*", 8, "*", 8, "Auto")
        for index, field in ["GlossarySrc", "GlossaryDst"] {
            input := add.Add("Grid").Grid_Column((index - 1) * 2)
            this._TextBox(input, field)
            hint := input.Add("TextBlock").Text(GetLang(index == 1 ? "原文" : "译文"))
                .Margin("6,0").VerticalAlignment("Center").Foreground("{DynamicResource TextSub}")
                .Opacity("0.65").IsHitTestVisible("False")
            style := hint.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
            style.Add("Setter").Property("Visibility").Value("Collapsed")
            style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" field "}").Value("")
                .Add("Setter").Property("Visibility").Value("Visible")
        }
        addBtn := CmdEditorForm.IconButton(add, "BtnGlossAdd", 0xE710, "添加术语对照").Grid_Column(4)
        addBtn.InjectResources(XamlFluentButtonStyle())
        textPanel := editor.Add("StackPanel").Name("GlossaryTextPanel").Visibility("Hidden")
        textPanel.Add("TextBlock").Text(GetLang("每行一条 key=value；支持复制、粘贴和批量修改。"))
            .TextWrapping("Wrap").Foreground("{DynamicResource TextSub}").Margin("0,0,0,6")
        textPanel.Add("TextBox").Name("GlossaryText").Style("{StaticResource RmtMultiLineTextBox}")
            .Height(editorHeight).AcceptsReturn("True").AcceptsTab("True").TextWrapping("NoWrap")
            .VerticalContentAlignment("Top").ScrollViewer_VerticalScrollBarVisibility("Auto")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto")
            .ToolTip(GetLang("字段中的等号写成\=，换行写成\n，反斜杠写成\\。译文可直接包含等号。"))
        glossFoot := body.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,8,0,0")
        AddCmdOkBtn(glossFoot).InjectResources(XamlFluentPrimaryButtonStyle())
        xaml := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", height)
        this.ui := XAMLHost(StrReplace(xaml, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '" Width="' CmdEditorForm.Width '" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnGlossAdd", "Click", XamlWin.BindCurrent(this, "OnGlossAdd"))
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnSaveGlossary"))
        for index in [0, 1]
            this.ui.OnEvent("GlossaryMode" index, "Click", ObjBindMethod(this, "OnGlossaryModeChanged", index))
    }

    OnWindowLoad(*) {
        XamlWin.OnLoadTheme(this.ui)
        this._RebuildGlossaryChips()
    }

    OnSaveGlossary(*) {
        if (this._glossMode == 1 && !this._ImportGlossaryText())
            return
        items := []
        for item in this._glossary
            items.Push({source:item.source, target:item.target})
        this._onSaveGlossary.Call(items)
        this._CloseWindow()
    }

    ToggleFunc(*) => 0

    OnGlossaryModeChanged(index, *) {
        if (!IsObject(this.ui))
            return
        if (index != 0 && index != 1)
            return
        if (index != this._glossMode) {
            if (index == 1) {
                this.ui.Update("GlossaryText", "Text", TranslateGlossaryText.Format(this._glossary))
                this._glossMode := 1
            } else if (this._ImportGlossaryText()) {
                this._glossMode := 0
                this._RebuildGlossaryChips()
            }
        }
        this.ui.BatchUpdate([
            {ControlName: "GlossaryMode0", PropertyName: "IsChecked", Value: this._glossMode == 0 ? "True" : "False"},
            {ControlName: "GlossaryMode1", PropertyName: "IsChecked", Value: this._glossMode == 1 ? "True" : "False"},
            {ControlName: "GlossaryMappingPanel", PropertyName: "Visibility", Value: this._glossMode == 0 ? "Visible" : "Hidden"},
            {ControlName: "GlossaryTextPanel", PropertyName: "Visibility", Value: this._glossMode == 1 ? "Visible" : "Hidden"}
        ])
    }

    _ImportGlossaryText() {
        try items := TranslateGlossaryText.Parse(this.ui.Query("GlossaryText"))
        catch as err {
            RmtDialog.Info(err.Message, GetLang("术语表"), this.Hwnd())
            return false
        }
        previous := Map(), updated := []
        previous.CaseSense := "On"
        for item in this._glossary
            previous[item.source] := item.id
        for item in items
            updated.Push({id:previous.Has(item.source) ? previous[item.source] : ++this._glossSeq, source:item.source, target:item.target})
        this._glossary := updated
        return true
    }
}

class TranslateGlossaryText {
    static Format(items) {
        text := ""
        for index, item in items
            text .= (index == 1 ? "" : "`r`n") this.Escape(item.source, true) "=" this.Escape(item.target)
        return text
    }

    static Escape(text, key := false) {
        text := StrReplace(StrReplace(StrReplace(text, "\", "\\"), "`r", "\r"), "`n", "\n")
        return key ? StrReplace(text, "=", "\=") : text
    }

    static Unescape(text) {
        result := "", index := 1
        while (index <= StrLen(text)) {
            char := SubStr(text, index++, 1)
            if (char == "\" && index <= StrLen(text)) {
                next := SubStr(text, index++, 1)
                char := next == "n" ? "`n" : next == "r" ? "`r" : (next == "\" || next == "=") ? next : "\" next
            }
            result .= char
        }
        return result
    }

    static Parse(text) {
        items := [], seen := Map()
        seen.CaseSense := "On"
        text := StrReplace(StrReplace(text, "`r`n", "`n"), "`r", "`n")
        for lineNumber, line in StrSplit(text, "`n") {
            if (Trim(line) == "")
                continue
            separator := 0, index := 1
            while (index <= StrLen(line)) {
                char := SubStr(line, index, 1)
                if (char == "\")
                    index += 2
                else if (char == "=") {
                    separator := index
                    break
                } else
                    index++
            }
            if (!separator)
                throw ValueError(Format(GetLang("术语表第 {} 行格式错误，请填写 key=value。"), lineNumber))
            source := this.Unescape(SubStr(line, 1, separator-1)), target := this.Unescape(SubStr(line, separator+1))
            if (Trim(source) == "" || Trim(target) == "")
                throw ValueError(Format(GetLang("术语表第 {} 行的字段和译文不能为空。"), lineNumber))
            if (seen.Has(source))
                throw ValueError(Format(GetLang("术语表第 {} 行字段重复：{}"), lineNumber, source))
            seen[source] := true
            items.Push({source:source, target:target})
        }
        return items
    }
}

RmtRequestInternalDownload(assetId) => TranslateGui.RequestInternalDownload(assetId)
