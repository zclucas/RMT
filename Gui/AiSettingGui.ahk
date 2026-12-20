#Requires AutoHotkey v2.0

; =====================================================================
; AI 助手设置：模型商 / API URL / API Key / 模型 / 写入权限
; 入口：侧栏 AI 工具栏「设置」；确定后即时 CfgWrite
;
; 布局约定：
; - 内容内边距统一 ContentPadL=6（与全局 TextBox/对话输入一致）
; - ComboBox 显式 Padding，覆盖主题默认
; - 每行 Grid(Auto|*)，字段列 Stretch，避免固定 fieldW 造成右侧留白
; =====================================================================

class AiSettingGui {
    static instances := Map()
    static _opening := false
    ; 统一内容左缘（与「写入权限」下拉一致）；下拉右侧留箭头
    static ContentPadL := 6
    static ComboPad := "6,0,18,0"
    static CtrlH := 28

    __New() {
        this.ui := ""
        this.closed := true
        this._refreshing := false
        this._providerGuard := false
        this._revealed := false
        this._applying := false
        this._modelIds := []
        this._selectedProvider := ""
    }

    ; 下载在后台完成时，保留弹窗中尚未保存的修改。
    static CanAutoSelectLocal() {
        global MainSoftData
        for _, inst in this.instances {
            if (inst.closed || !IsObject(inst.ui))
                continue
            inst._ReadForm(&key, &url, &model, &access, &provider)
            if (key != "" || access != MainSoftData.AiAccessMode)
                return false
            if (provider != "local" && (provider != MainSoftData.AiProvider
                || url != MainSoftData.AiApiBaseUrl || model != MainSoftData.AiModel))
                return false
            if (provider == "local" && model != "")
                return false
        }
        return true
    }

    static RefreshLocalModels() {
        for _, inst in this.instances {
            if (!inst.closed && IsObject(inst.ui) && inst._selectedProvider == "local")
                inst._ApplyAiModels(AiLocalModels.AvailableModels())
        }
    }

    static SyncCurrent() {
        for _, inst in AiSettingGui.instances {
            if (!inst.closed && IsObject(inst.ui))
                inst._ApplyCurrent()
        }
    }

    static ShowGui() {
        ; 与扩展页共用当前表单值，未失焦的输入也先提交。
        MyMainWin._CommitAiSettingsForm()
        key := "main"
        if (AiSettingGui.instances.Has(key)) {
            oldInst := AiSettingGui.instances[key]
            try {
                if (!oldInst.closed && IsObject(oldInst.ui)) {
                    try WinActivate("ahk_id " oldInst.ui.wpfHwnd)
                    return
                }
            }
            AiSettingGui.instances.Delete(key)
        }

        try XAMLHost.EnsureDaemonHealthy()
        if (AiSettingGui._opening)
            return
        AiSettingGui._opening := true
        try {
            inst := AiSettingGui()
            inst._BuildAndShow()
            AiSettingGui.instances[key] := inst
        } finally {
            AiSettingGui._opening := false
        }
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _StyleCombo(ctrl) {
        h := AiSettingGui.CtrlH
        ctrl.Height(h).MinHeight(h).MaxHeight(h).Padding(AiSettingGui.ComboPad)
            .VerticalContentAlignment("Center")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        return ctrl
    }

    ; TextBox 主题模板对 Padding 表现与 Combo 不一致：外层 Border 承担边框+内边距，内层 TextBox 无边框
    ; 父级须为 Grid 且字段在 Column 1（*），本控件 Stretch 填满，不再写死 Width。
    _AddFieldTextBox(parent, name, gap, password := false) {
        h := AiSettingGui.CtrlH
        padL := AiSettingGui.ContentPadL
        host := parent.Add("Border").Name(name "_Host").Grid_Column(1)
            .Height(h).MinHeight(h).MaxHeight(h)
            .Margin(gap ",0,0,0").Padding(padL ",0," padL ",0").CornerRadius("3")
            .HorizontalAlignment("Stretch")
            .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .SnapsToDevicePixels("True")
        tb := host.Add(password ? "PasswordBox" : "TextBox").Name(name)
            .Height(h - 2).MinHeight(h - 2).VerticalContentAlignment("Center")
            .Padding("0").Margin("0").BorderThickness("0")
            .Foreground("{DynamicResource InputText}").Background("Transparent")
        if (!password)
            tb.VerticalScrollBarVisibility("Disabled").HorizontalScrollBarVisibility("Disabled")
        return tb
    }

    _StyleActionBtn(ctrl) {
        h := AiSettingGui.CtrlH
        ctrl.Height(h).MinHeight(h).MaxHeight(h).Padding("8,0").VerticalAlignment("Center")
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .Cursor("Hand").SnapsToDevicePixels("True")
        ctrl.InjectResources(XamlFluentButtonStyle())
        return ctrl
    }

    _BuildAndShow() {
        AiAssist.EnsureDefaults()
        this.closed := false
        title := GetLang("AI 设置")
        titleHeight := "30"
        h := AiSettingGui.CtrlH

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")

        chrome := XAMLHost.AddTitleBar(main, title, titleHeight)

        ; 右缘留白根因：StackPanel+固定 fieldW 不拉伸；内容宽≈386，窗宽460→右侧空约 30px。
        ; 改为每行 Grid(Auto|*)，字段列 HorizontalAlignment=Stretch 吃满 body。
        body := main.Add("Grid").Grid_Row(1).Margin("16,14,17,14")
        body.Rows("Auto", "Auto", "Auto", "Auto", "Auto", "Auto", "44")
        labelW := CmdEditorForm.LabelWidth()
        gap := 2

        ; 行0：模型商
        row0 := body.Add("Grid").Grid_Row(0).Height(36).VerticalAlignment("Center")
        row0.Cols(String(labelW), "*")
        CmdEditorForm.Label(row0, "模型商").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize("12")
        cmbProv := this._StyleCombo(row0.Add("ComboBox").Name("CmbAiProvider").Grid_Column(1).Margin(gap ",0,0,0").HorizontalAlignment("Stretch"))
        for p in AiAssist.Providers
            cmbProv.Add("ComboBoxItem").Content(GetLang(p["name"]))

        ; 行1：API URL
        row1 := body.Add("Grid").Grid_Row(1).Height(36).VerticalAlignment("Center").Name("AiRemoteUrlRow")
        row1.Cols(String(labelW), "*")
        CmdEditorForm.Label(row1, "API URL").Name("AiBaseUrlLabel").ToolTip(GetLang("OpenAI 兼容接口，例如 https://api.openai.com/v1")).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize("12")
        this._AddFieldTextBox(row1, "TxtAiBaseUrl", gap)

        ; 行2：API Key
        row2 := body.Add("Grid").Grid_Row(2).Height(36).VerticalAlignment("Center").Name("AiRemoteKeyRow")
        row2.Cols(String(labelW), "*")
        CmdEditorForm.Label(row2, "API Key").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize("12")
        this._AddFieldTextBox(row2, "TxtAiApiKey", gap, true)

        ; 行3：模型列表 + 刷新
        row3 := body.Add("Grid").Grid_Row(3).Height(36).VerticalAlignment("Center")
        row3.Cols(String(labelW), "*")
        CmdEditorForm.Label(row3, "模型列表").Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize("12")
        modelHost := row3.Add("Grid").Grid_Column(1).Height(h).Margin(gap ",0,0,0").HorizontalAlignment("Stretch")
        modelHost.Cols("*", "Auto")
        this._StyleCombo(modelHost.Add("ComboBox").Name("CmbAiModel").Grid_Column(0).Margin("0,0," gap ",0").HorizontalAlignment("Stretch").IsEditable("True"))
        this._StyleActionBtn(modelHost.Add("Button").Name("BtnRefreshModels").Grid_Column(1).Content(GetLang("刷新")))

        ; 行4：写入权限
        row4 := body.Add("Grid").Grid_Row(4).Height(36).VerticalAlignment("Center")
        row4.Cols(String(labelW), "*")
        CmdEditorForm.Label(row4, "写入权限").Name("AiAccessLabel").ToolTip(GetLang("只读：只能读取任意文件内容") "`n" GetLang("工作区：可以读取任意文件，写入仅限软件目录") "`n" GetLang("完全访问") "：" GetLang("读写不限路径，可执行命令和脚本。")).Grid_Column(0).VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize("12")
        permHost := row4.Add("Grid").Grid_Column(1).Height(h).Margin(gap ",0,0,0").HorizontalAlignment("Stretch")
        permHost.Cols("*")
        cmbAccess := this._StyleCombo(permHost.Add("ComboBox").Name("CmbAiAccess").Grid_Column(0)
            .HorizontalAlignment("Stretch"))
        for lab in AiAssist.AccessLabels
            cmbAccess.Add("ComboBoxItem").Content(GetLang(lab))

        body.Add("TextBlock").Name("AiLocalHint").Grid_Row(5).Text(GetLang("Ollama 支持局域网地址，API Key 可留空，自动补全 /v1 并获取模型。"))
            .TextWrapping("Wrap").Foreground("{DynamicResource TextSub}").Margin("0,6,0,8").Visibility("Collapsed")
        btnRow := body.Add("StackPanel").Grid_Row(6).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        okBtn := btnRow.Add("Button").Name("BtnOk").Content(GetLang("确定")).Height(28).MinHeight(28).Padding("18,0")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").FontWeight("Bold")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").Cursor("Hand")
        okBtn.InjectResources(XamlFluentPrimaryButtonStyle())

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", 0)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="493" SizeToContent="Height"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCloseClick"))
        this.ui.OnEvent("CmbAiProvider", "SelectionChanged", ObjBindMethod(this, "OnProviderChanged"))
        for name in ["TxtAiBaseUrl", "TxtAiApiKey"]
            this.ui.OnEvent(name, "LostFocus", ObjBindMethod(this, "_OnAiEndpointEdited"))
        this.ui.OnEvent("BtnRefreshModels", "Click", ObjBindMethod(this, "OnRefreshClick"))
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnOkClick"))

        ; 主题界面同款：Show 前入队主题+表单值，LoadedHwnd 一次刷入再揭盖，避免空壳/多次刷新闪烁
        this._applying := true
        this._revealed := false
        XamlWin.OnLoadTheme(this.ui)
        this._ApplyCurrent()

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.closed := true
        SetTimer(ObjBindMethod(this, "_ReleaseApplyingGuard"), -200)
    }

    _TryReveal() {
        if (this._revealed || this.closed || !IsObject(this.ui))
            return
        if (!this.ui.HasProp("wpfHwnd") || !this.ui.wpfHwnd)
            return
        this._revealed := true
        try this.ui.Update("Window", "Opacity", "1")
    }

    _ReleaseApplyingGuard(*) {
        this._applying := false
        this._providerGuard := false
        this._QueueOllamaModels()
    }

    _ApplyCurrent() {
        AiAssist.EnsureDefaults()
        this._providerGuard := true
        try {
            pIdx := AiAssist.ProviderIndex(MainSoftData.AiProvider) - 1
            this._selectedProvider := MainSoftData.AiProvider
            this.ui.Update("CmbAiProvider", "SelectedIndex", String(pIdx))
            this.ui.Update("TxtAiBaseUrl", "Text", MainSoftData.AiApiBaseUrl)
            this._ApplyUrlEditable(AiAssist.UrlEditable(MainSoftData.AiProvider))
            this.ui.Update("TxtAiApiKey", "Password", MainSoftData.AiApiKey)
            this._ApplyLocalUi(MainSoftData.AiProvider)
            this._FillModelCombo(AiAssist.ModelListArr(), MainSoftData.AiModel)
            this.ui.Update("CmbAiAccess", "SelectedIndex", String(MainSoftData.AiAccessMode - 1))
        } catch as e {
            try RMTLogDiag("AI设置", "回填模型下拉失败: " e.Message)
        }
        ; 打开流程：守卫延后到 _ReleaseApplyingGuard，避免 LoadedHwnd 刷入时 SelectionChanged 误改 URL
        if (!this._applying) {
            this._providerGuard := false
            this._QueueOllamaModels()
        }
    }

    _ApplyUrlEditable(editable) {
        ; 外层 Host 一并禁用，避免只读态边框与内层不一致
        try this.ui.Update("TxtAiBaseUrl_Host", "IsEnabled", editable ? "True" : "False")
        try this.ui.Update("TxtAiBaseUrl", "IsEnabled", editable ? "True" : "False")
        try this.ui.Update("TxtAiBaseUrl", "IsReadOnly", editable ? "False" : "True")
    }

    _ApplyLocalUi(providerId) {
        localModel := providerId == "local"
        this.ui.Update("AiRemoteUrlRow", "IsEnabled", localModel ? "False" : "True")
        this.ui.Update("AiRemoteUrlRow", "Opacity", localModel ? "0.5" : "1")
        this.ui.Update("AiRemoteKeyRow", "IsEnabled", localModel ? "False" : "True")
        this.ui.Update("AiRemoteKeyRow", "Opacity", localModel ? "0.5" : "1")
        AiAssist.UpdateProviderHint(this.ui, providerId)
        this.ui.Update("CmbAiModel", "IsEditable", localModel ? "False" : "True")
    }

    _QueueOllamaModels(*) {
        OllamaModels.Schedule(this, this._selectedProvider, "TxtAiBaseUrl", "TxtAiApiKey")
    }

    _OnAiEndpointEdited(*) {
        if (this._selectedProvider != "ollama" || !IsObject(this.ui) || this._providerGuard)
            return
        url := AiRequestPolicy.OllamaUrl(this.ui.Query("TxtAiBaseUrl"))
        this.ui.Update("TxtAiBaseUrl", "Text", url)
        this._QueueOllamaModels()
    }

    _FillModelCombo(ids, selected := "") {
        if (!IsObject(this.ui))
            return
        this._modelIds := ids.Clone()
        if (selected == "" && ids.Length)
            selected := ids[1]
        AiAssist.FillModelList(this.ui, "CmbAiModel", ids, selected, this._selectedProvider == "local")
    }

    _ReadForm(&apiKey, &baseUrl, &model, &accessMode, &providerId) {
        apiKey := Trim(this.ui.Query("TxtAiApiKey"))
        baseUrl := Trim(this.ui.Query("TxtAiBaseUrl"))
        model := Trim(this.ui.Query("CmbAiModel"))
        pIdx := this.ui.Query("CmbAiProvider>SelectedIndex")
        prov := AiAssist.ProviderByIndex(IsNumber(pIdx) ? Integer(pIdx) + 1 : AiAssist.Providers.Length)
        providerId := prov["id"]
        baseUrl := AiAssist.UrlEditable(providerId) ? AiAssist.NormalizeBaseUrl(baseUrl, providerId) : prov["url"]
        accessMode := RuntimeChoice.Code("AiAccessMode", this.ui.Query("CmbAiAccess"))
        if (accessMode < 1 || accessMode > 3)
            accessMode := 2
    }

    _CollectModelListText(curModel) {
        list := []
        seen := Map()
        if (Trim(curModel) != "") {
            list.Push(curModel)
            seen[curModel] := true
        }
        for id in this._modelIds {
            if (seen.Has(id))
                continue
            seen[id] := true
            list.Push(id)
        }
        out := ""
        for id in list
            out .= (out == "" ? "" : ",") id
        return out
    }

    OnProviderChanged(state, ctrl, event) {
        if (this._providerGuard || !IsObject(this.ui))
            return
        pIdx := this.ui.Query("CmbAiProvider>SelectedIndex")
        if (!IsNumber(pIdx))
            return
        prov := AiAssist.ProviderByIndex(Integer(pIdx) + 1)
        if (this._selectedProvider = prov["id"])
            return
        this._selectedProvider := prov["id"]
        ; 不把上一家的凭据与模型带到新平台；取消时不改已保存的配置。
        this.ui.Update("TxtAiApiKey", "Password", "")
        this._ApplyLocalUi(prov["id"])
        this._FillModelCombo(prov["id"] == "local" ? AiLocalModels.AvailableModels() : [])
        this._ApplyUrlEditable(AiAssist.UrlEditable(prov["id"]))
        this.ui.Update("TxtAiBaseUrl", "Text", prov["url"])
        this._QueueOllamaModels()
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(state, ctrl, event) {
        OllamaModels.Cancel(this)
        this._revealed := true
        this.ui := ""
        this.closed := true
        if (AiSettingGui.instances.Has("main"))
            AiSettingGui.instances.Delete("main")
    }

    OnCloseClick(state, ctrl, event) {
        try this.ui.Update("Window", "Close", "")
    }

    OnRefreshClick(state, ctrl, event) {
        if (this._refreshing || !IsObject(this.ui))
            return
        apiKey := "", baseUrl := "", model := "", accessMode := 2, providerId := "custom"
        this._ReadForm(&apiKey, &baseUrl, &model, &accessMode, &providerId)
        apiKey := AiAssist.ResolveApiKey(baseUrl, apiKey, providerId)
        if (apiKey == "" || baseUrl == "") {
            Toast.Warning(GetLang("请先填写 API Key 与 API URL"))
            return
        }
        OllamaModels.Cancel(this)
        this._refreshing := true
        try this.ui.Update("BtnRefreshModels", "IsEnabled", "False")
        try this.ui.Update("BtnRefreshModels", "Content", GetLang("刷新中…"))
        try {
            this._ApplyAiModels(AiAssist.FetchModels(baseUrl, apiKey, providerId))
            Toast.Success(GetLang("已刷新模型列表"))
        } catch as e {
            Toast.Error(e.Message)
        } finally {
            this._refreshing := false
            try this.ui.Update("BtnRefreshModels", "IsEnabled", "True")
            try this.ui.Update("BtnRefreshModels", "Content", GetLang("刷新"))
        }
    }

    _ApplyAiModels(ids) {
        selected := Trim(this.ui.Query("CmbAiModel"))
        this._FillModelCombo(ids, AiAssist.SelectModel(ids, selected))
    }

    OnOkClick(state, ctrl, event) {
        apiKey := "", baseUrl := "", model := "", accessMode := 2, providerId := "custom"
        this._ReadForm(&apiKey, &baseUrl, &model, &accessMode, &providerId)
        if (AiAssist.ResolveApiKey(baseUrl, apiKey, providerId) == "" || baseUrl == "") {
            Toast.Warning(GetLang("请填写 API Key 与 API URL"))
            return
        }
        if (model == "") {
            Toast.Warning(GetLang("请选择或填写模型"))
            return
        }
        if (providerId == "local") {
            apiKey := ""
            try AiLocalModels.RequireModel(model)
            catch as e {
                Toast.Warning(e.Message)
                return
            }
        }
        try AiAssist.ValidateEndpoint(baseUrl)
        catch as e {
            Toast.Warning(e.Message)
            return
        }
        if (MainSoftData.AiProvider != providerId || MainSoftData.AiModel != model)
            AiAssist.StopLocal()
        MainSoftData.AiProvider := providerId
        MainSoftData.AiApiKey := apiKey
        MainSoftData.AiApiBaseUrl := AiAssist.NormalizeBaseUrl(baseUrl)
        MainSoftData.AiModel := model
        MainSoftData.AiModelList := this._CollectModelListText(model)
        MainSoftData.AiAccessMode := accessMode
        AiAssist.SaveToToml()
        MyMainWin._RefreshAiSettingsUi()
        try MyMainWin._AiRefreshAccess()
        Toast.Success(GetLang("AI 设置已保存"))
        try this.ui.Update("Window", "Close", "")
    }
}
