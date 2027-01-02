#Requires AutoHotkey v2.0

; 一键反馈：软件内直接向论坛提交 Bug / 建议（bug反馈 cat 42、功能建议 cat 44）
; 鉴权复用共享那套：设置页「登录论坛」授权写入 TOML 的 ShareApiKey；管理员 Key 模式另走 ShareApiUser
; 正文支持 Discourse Markdown。粘贴的图片和拖入的文件都放入附件列表，提交时统一上传。
class FeedbackGui {
    static instances := Map()
    static _opening := false
    static MaxImgs := 9          ; 站点 newuser_max_images=20，留点余量

    __New() {
        this.ui := 0
        this.closed := false
        this._btnStyle := ""
        this._kind := "bug"          ; bug | idea
        this._uploads := []          ; 正文图片与独立附件共用上传队列
        this._attachmentProgress := ""
        this._attachments := []
        this._includeCurrentConfig := true
        this._configAttachmentPath := ""
        this._errorSent := ""
        this._disc := ""
        this._upIdx := 0             ; 正在上传第几张（1 起）
        this._pending := ""          ; preview | prepare | upload | post
        this._pendingSince := 0
        this._pollFn := 0
        this._loginTick := ""
        this._relogin := false       ; 凭据被站点判失效后，才把按钮恢复成可点的「重新登录」
        this._resumeSubmit := false  ; 授权完成后自动继续提交
        this._openUrl := ""
        this._baseUrl := ""
        this._titleSent := ""
        this._versionTagSent := ""
        this._bodySent := ""
        this._prefillError := ""
        this._drafts := Map("bug", {title: "", body: "", files: [], config: true}
            , "idea", {title: "", body: "", files: [], config: false})
        this._removeSlots := 0
        this._done := false          ; 显示提交结果时锁定表单
        this._diagnostics := {environment: FeedbackDiagnostics.Environment(), steps: ""}
    }

    static ShowGui(kind := "bug", prefillError := "", diagnostics := unset) {
        key := "global"
        if (FeedbackGui.instances.Has(key)) {
            oldInst := FeedbackGui.instances[key]
            hwnd := (IsObject(oldInst.ui) && oldInst.ui.HasProp("wpfHwnd")) ? oldInst.ui.wpfHwnd : 0
            if (!oldInst.closed && !oldInst._done && IsObject(oldInst.ui)
                    && hwnd && XAMLHost.IsHwndResponsive(hwnd, 300)) {
                try oldInst.ui.Update("Window", "Visibility", "Visible")
                try WinActivate("ahk_id " hwnd)
                if (oldInst._pending != "")
                    return false
                if (kind = "bug") {
                    oldInst._resumeSubmit := false
                    oldInst._prefillError := prefillError
                    oldInst._diagnostics := IsSet(diagnostics) ? diagnostics : {environment: FeedbackDiagnostics.Environment(), steps: ""}
                    oldInst.ui.Update("FeedbackEnvironmentTitle", "Text", oldInst._EnvPreview())
                    oldInst.ui.Update("Window", "Title", GetLang("提交反馈") "  " oldInst._EnvPreview())
                    oldInst.ui.Update("DiagnosticsPanel", "IsExpanded", "True")
                }
                if (kind != "")
                    oldInst._SetKind(kind)
                return true
            }
            try {
                if (!oldInst.closed && IsObject(oldInst.ui))
                    oldInst.Close()
            }
            if (FeedbackGui.instances.Has(key))
                FeedbackGui.instances.Delete(key)
        }

        XAMLHost.EnsureDaemonHealthy()
        if (FeedbackGui._opening)
            return false
        FeedbackGui._opening := true
        try {
            inst := FeedbackGui()
            inst._kind := (kind = "idea") ? "idea" : "bug"
            inst._prefillError := prefillError
            inst._includeCurrentConfig := inst._kind = "bug"
            if (IsSet(diagnostics))
                inst._diagnostics := diagnostics
            inst._BuildAndShow()
            if (inst.closed)
                return false
            FeedbackGui.instances[key] := inst
            return true
        } finally {
            FeedbackGui._opening := false
        }
    }

    _BuildAndShow() {
        global MainSoftData
        this.closed := false
        title := GetLang("提交反馈")
        titleHeight := "30"
        ; 次要/主操作按钮：与主界面 Fluent 2 悬停态一致
        this._btnStyle := XamlFluentButtonStyle()
        this._btnPrimaryStyle := XamlFluentPrimaryButtonStyle()

        main := XAML_Generator("Grid").Name("FeedbackDropTarget")
            .Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        chrome := XAMLHost.AddTitleBar(main, title, titleHeight, "BtnClosePanel", "", GetMacroUiIconPath("idle"))
        ; 环境信息放入拖动区，保留通用标题栏右侧按钮。
        titleContent := chrome.Drag._Children.RemoveAt(1)
        titleRow := chrome.Drag.Add("Grid").Cols("Auto", "*")
        titleContent._Parent := titleRow
        titleRow._Children.Push(titleContent)
        titleRow.Add("TextBlock").Name("FeedbackEnvironmentTitle").Grid_Column(1).Text(this._EnvPreview())
            .HorizontalAlignment("Right").VerticalAlignment("Center").Margin("18,0,10,0")
            .Foreground("{DynamicResource TextSub}").FontSize(11).FontWeight("Normal")
            .TextTrimming("CharacterEllipsis").IsHitTestVisible("False")

        body := main.Add("Border").Grid_Row(1).Background("{DynamicResource BgColor}")
        root := body.Add("Grid").Margin("22,0,22,0")
        root.Rows("Auto", "Auto", "Auto", "Auto", "*", "Auto", "Auto", "Auto")
        nav := root.Add("Grid").Cols("Auto", "Auto", "*").Margin("0,0,0,12")
        nav.Add("Border").Grid_ColumnSpan(3).BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0,1")
        for i, spec in [["KindBug", "Bug 反馈"], ["KindIdea", "需求建议"]] {
            tab := nav.Add("Grid").Grid_Column(i-1).Margin("0,0,18,0")
            row := tab.Add("Button").Name(spec[1]).Height(46).Padding("4,0").Cursor("Hand")
                .Background("Transparent").BorderThickness("0").Add("StackPanel").Orientation("Horizontal")
            this._Icon(row, spec[2], 21)
            row.Add("TextBlock").Text(GetLang(spec[2])).FontWeight("SemiBold").VerticalAlignment("Center")
            tab.Add("Border").Name(spec[1] "Line").Height(3).VerticalAlignment("Bottom")
                .Background("{DynamicResource Accent}").IsHitTestVisible("False")
        }
        login := nav.Add("Button").Name("LoginBtn").Grid_Column(2).HorizontalAlignment("Right").Height(30)
            .Background("Transparent").BorderThickness("0").Cursor("Hand").FontSize(13)

        state := login.Add("StackPanel").Orientation("Horizontal")
        state.Add("Ellipse").Name("LoginDot").Width(7).Height(7).VerticalAlignment("Center").Margin("0,0,7,0")
        state.Add("TextBlock").Name("LoginLabel").VerticalAlignment("Center")

        head := root.Add("Grid").Grid_Row(1).Margin("0,0,0,6")
        CmdEditorForm.Label(head, "标题").Width("Auto").HorizontalAlignment("Left").FontWeight("SemiBold")
            .ToolTip(GetLang("一句话说清问题，至少 4 个字；不要和已有帖子重名"))
        this._Hint(head, Format(GetLang("至少 {1} 个字"), 4))
        titleBox := root.Add("Grid").Grid_Row(2).Margin("0,0,0,13")
        titleBox.Add("TextBox").Name("TitleInput").Height(36).Style("{StaticResource RmtSingleLineTextBox}")
        this._Placeholder(titleBox, "Title", "10,0,10,0").VerticalAlignment("Center")

        head := root.Add("Grid").Grid_Row(3).Margin("0,0,0,6")
        for spec in [["BugLabel", "问题描述"], ["IdeaLabel", "需求描述"]]
            CmdEditorForm.Label(head, spec[2]).Name(spec[1]).Width("Auto").HorizontalAlignment("Left").FontWeight("SemiBold")
        this._Hint(head, Format(GetLang("至少 {1} 个字"), 10)).Name("CountHint")
        editor := root.Add("Grid").Grid_Row(4)
        editor.Add("TextBox").Name("BodyInput").Style("{StaticResource RmtMultiLineTextBox}")
        this._Placeholder(editor, "Body", "11,8,12,0").VerticalAlignment("Top")
        tools := root.Add("Grid").Grid_Row(5).Margin("0,2,0,8").Cols("Auto", "*")
        insert := tools.Add("Button").Name("InsertTemplate").HorizontalAlignment("Left")
            .Height(28).Cursor("Hand").Foreground("{DynamicResource TextLink}").Background("Transparent").BorderThickness("0")
        row := insert.Add("StackPanel").Orientation("Horizontal")
        this._Icon(row, "插入模板", 16)
        row.Add("TextBlock").Text(GetLang("插入模板")).VerticalAlignment("Center")
        this._Hint(tools, GetLang("支持 Markdown")).Grid_Column(1).TextWrapping("Wrap").TextAlignment("Right")

        details := root.Add("StackPanel").Grid_Row(6)
        head := details.Add("Grid").Margin("0,0,0,5")
        CmdEditorForm.Label(head, "附件").Width("Auto").HorizontalAlignment("Left").FontWeight("SemiBold")
        this._Hint(head, GetLang("可选"))
        drop := details.Add("Button").Name("AddAttachments").Height(54).Cursor("Hand")
            .BorderBrush("{DynamicResource Accent}").Background("{DynamicResource InputBg}")
            .SetProp("AutomationProperties.Name", GetLang("选择附件")).Add("StackPanel").Orientation("Horizontal")
        this._Icon(drop, "选择附件", 26).TextElement_Foreground("{DynamicResource TextLink}")
        captions := drop.Add("StackPanel")
        captions.Add("TextBlock").Text(GetLang("选择文件，或拖到此处")).Foreground("{DynamicResource TextLink}")
        this._Hint(captions, GetLang("可添加截图、.rmt 配置等文件")).HorizontalAlignment("Left")
        details.Add("ScrollViewer").Name("FileScroll").MaxHeight(54).VerticalScrollBarVisibility("Auto")
            .Visibility("Collapsed").Add("WrapPanel").Name("AttachmentList")
        group := details.Add("Border").Margin("0,12,0,0").CornerRadius(7).BorderThickness("1")
            .BorderBrush("{DynamicResource ControlBorder}").Background("{DynamicResource ControlBg}").Add("StackPanel")
        ; 诊断与配置共用外框，展开时只在配置行上方保留分隔线。
        group.InjectResources('
        (
            <ControlTemplate x:Key="FeedbackDiagnosticsTemplate" TargetType="Expander">
                <StackPanel>
                    <ToggleButton Content="{TemplateBinding Header}" Cursor="Hand"
                        IsChecked="{Binding IsExpanded, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                        <ToggleButton.Template>
                            <ControlTemplate TargetType="ToggleButton">
                                <Grid Background="Transparent">
                                    <ContentPresenter VerticalAlignment="Center"/>
                                    <Path x:Name="Chevron" Data="M0,0 L5,5 L10,0" Stroke="{DynamicResource TextSub}"
                                        StrokeThickness="1.5" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,16,0"/>
                                </Grid>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsChecked" Value="True">
                                        <Setter TargetName="Chevron" Property="Data" Value="M0,5 L5,0 L10,5"/>
                                    </Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </ToggleButton.Template>
                    </ToggleButton>
                    <ContentPresenter x:Name="Report" Visibility="Collapsed" Margin="12,0,12,8"/>
                    <Border Height="1" Background="{DynamicResource ControlBorder}"/>
                </StackPanel>
                <ControlTemplate.Triggers>
                    <Trigger Property="IsExpanded" Value="True">
                        <Setter TargetName="Report" Property="Visibility" Value="Visible"/>
                    </Trigger>
                </ControlTemplate.Triggers>
            </ControlTemplate>
            <ControlTemplate x:Key="FeedbackReportTemplate" TargetType="TextBox">
                <ScrollViewer x:Name="PART_ContentHost" Background="Transparent"/>
            </ControlTemplate>
        )')
        panel := group.Add("Expander").Name("DiagnosticsPanel").IsExpanded("True")
            .Visibility("Collapsed").Template("{StaticResource FeedbackDiagnosticsTemplate}")
        header := panel.Add("Expander.Header").Add("StackPanel").Orientation("Horizontal").Margin("12,8,36,8")
        CmdEditorForm.Label(header, "报错与诊断").Width("Auto").FontWeight("SemiBold")
        this._Hint(header, GetLang("已自动附带，只读")).Margin("12,0,0,0")
        panel.Add("TextBox").Name("DiagnosticText").Style("{StaticResource RmtMultiLineTextBox}")
            .Template("{StaticResource FeedbackReportTemplate}").Padding("0").IsReadOnly("True").MaxHeight(96).FontSize(13)
        config := group.Add("Grid").Cols("Auto","*","Auto").Margin("12,9")
        CmdEditorForm.Label(config, "附上当前配置").Width("Auto")
        this._Hint(config, GetLang("请先检查是否包含敏感信息")).Grid_Column(1).Margin("8,0")
            .HorizontalAlignment("Left").TextWrapping("Wrap")
        config.Add("CheckBox").Name("AttachCurrentConfig").Grid_Column(2).Style("{StaticResource ToggleSwitch}")
            .SetProp("AutomationProperties.Name", GetLang("附上当前配置")).IsChecked(this._includeCurrentConfig ? "True" : "False")

        bar := root.Add("Grid").Grid_Row(7).Margin("0,12,0,13").Cols("*", "Auto", "Auto")
        this._Hint(bar, GetLang("反馈将公开发布到 RMT 论坛")).Name("StatusText").HorizontalAlignment("Left")
            .TextWrapping("Wrap").MaxHeight(42).Margin("0,0,8,0")
        this._AddBtn(bar, "CancelBtn", GetLang("取消"), 86).Grid_Column(1).Margin("0,0,8,0")
        this._AddBtn(bar, "SubmitBtn", GetLang("提交反馈"), 122, true).Grid_Column(2)

        refWin := XamlWin.ActiveOwner()
        posAttr := XamlWin.PosAttr(704, 700, refWin)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", "")
        ; 固定高度：引擎按 SizeToContent 算高会少一截，底部按钮会被裁掉
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(title "  " this._EnvPreview()) '" ShowInTaskbar="True"' posAttr ' Width="704" Height="700" MinWidth="600" MinHeight="650"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'CornerRadius="{DynamicResource WindowRadius}"', 'CornerRadius="{DynamicResource PanelRadius}"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '<CornerRadius x:Key="PanelRadius">8</CornerRadius>')

        ; BodyInput 已绑定 TextChanged，另外两项随点击事件一起取回。
        this.ui.Track("TitleInput")
        this.ui.Track("AttachCurrentConfig")
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("KindBug", "Click", ObjBindMethod(this, "OnKindClick", "bug"))
        this.ui.OnEvent("KindIdea", "Click", ObjBindMethod(this, "OnKindClick", "idea"))
        this.ui.OnEvent("AddAttachments", "Click", ObjBindMethod(this, "OnAddAttachments"))
        this.ui.OnEvent("InsertTemplate", "Click", ObjBindMethod(this, "_InsertTemplate"))
        this.ui.OnEvent("BodyInput", "TextChanged", ObjBindMethod(this, "_UpdateCount"))
        this.ui.OnEvent("FeedbackDropTarget", "PreviewKeyDown:V", ObjBindMethod(this, "OnBodyPasteKey"))
        this.ui.OnEvent("FeedbackDropTarget", "FileDrop", ObjBindMethod(this, "OnAttachmentDrop"))
        this.ui.OnEvent("SubmitBtn", "Click", ObjBindMethod(this, "OnSubmit"))
        this.ui.OnEvent("LoginBtn", "Click", ObjBindMethod(this, "OnLoginClick"))
        this.ui.OnEvent("CancelBtn", "Click", ObjBindMethod(this, "OnCancelClick"))

        this._pollFn := ObjBindMethod(this, "_Poll")
        this._SyncKind()
        this._SyncLoginBtn()

        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.closed := true
        else
            XamlWin.NudgeIfOff(this.ui, refWin)
    }

    _Icon(parent, label, size) {
        return RmtFormLabel._AddGlyph(parent, RmtFormLabel.GlyphFor(label), size)
            .VerticalAlignment("Center").Margin("0,0,7,0")
    }

    _Hint(parent, text) {
        return parent.Add("TextBlock").Text(text).FontSize(12).Foreground("{DynamicResource TextSub}")
            .HorizontalAlignment("Right").VerticalAlignment("Center")
    }

    _Placeholder(parent, field, margin) {
        hint := parent.Add("TextBlock").Name(field "Hint").Margin(margin).IsHitTestVisible("False")
            .TextWrapping("Wrap").Foreground("{DynamicResource TextSub}").Opacity(0.8)
        style := hint.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" field "Input}").Value("")
            .Add("Setter").Property("Visibility").Value("Visible")
        return hint
    }

    _AddBtn(parent, name, content, width, primary := false) {
        btn := parent.Add("Button").Name(name)
            .FontSize(13).Cursor("Hand").MinWidth(width).Height(34)
            .BorderThickness("1")
        if (primary) {
            row := btn.Add("StackPanel").Orientation("Horizontal")
            this._Icon(row, "提交反馈", 18)
            row.Add("TextBlock").Name("SubmitLabel").Text(content).VerticalAlignment("Center")
            btn.Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
                .BorderBrush("{DynamicResource ActionStroke}").FontWeight("Bold")
            btn.InjectResources(this._btnPrimaryStyle)
        } else {
            btn.Content(content).Background("{DynamicResource EditBg}").Foreground("{DynamicResource EditText}")
                .BorderBrush("{DynamicResource EditStroke}")
            btn.InjectResources(this._btnStyle)
        }
        return btn
    }

    OnWindowLoad(state := unset, ctrl := unset, event := unset) {
        ; 拖放目标要等控件树起来再开，太早下发会被丢掉
        try this.ui.Update("FeedbackDropTarget", "EnableDropTarget", "RMTFeedbackFile")
        try {
            XamlWin.OnLoadTheme(this.ui)
        }
        try this.ui.Update("Window", "Opacity", "1")
    }

    OnWindowClosing(state, ctrl, event) {
        this._ClearConfigAttachment()
        this.closed := true
        this._StopPoll()
        this._CloseAttachmentProgress()
        this._StopLoginTimer()
        FeedbackGui._opening := false
        if (FeedbackGui.instances.Has("global") && FeedbackGui.instances["global"] == this)
            FeedbackGui.instances.Delete("global")
        this.ui := ""
        try {
            if (!XAMLHost.IsDaemonAlive())
                XAMLHost.ResetDaemon()
        }
    }

    OnCancelClick(state := unset, ctrl := unset, event := unset) {
        if (this._done) {
            this.Close()
            return
        }
        if (this._pending != "") {
            this._SetStatus(GetLang("正在提交，等结果出来再关窗口"))
            return
        }
        ; 写了东西还没发，别一个误点就丢
        if (!this._SaveDraft(state?))
            return
        if (this._HasDraft("bug") || this._HasDraft("idea")) {
            owner := 0
            try owner := this.ui.wpfHwnd
            if (!RmtDialog.Confirm(GetLang("内容还没提交，如果不提交问题将一直存在`n确定关闭？"), GetLang("关闭反馈"), owner))
                return
        }
        this.Close()
    }

    _HasDraft(kind) {
        draft := this._drafts[kind]
        return (kind = "bug" && this._prefillError != "") || Trim(draft.title) != ""
            || draft.files.Length || this._BodyLength(draft.body, kind)
    }

    Close() {
        this._ClearConfigAttachment()
        this.closed := true
        this._StopPoll()
        this._CloseAttachmentProgress()
        this._StopLoginTimer()
        if IsObject(this.ui) {
            try this.ui.Update("Window", "Close", "")
            this.ui := ""
        }
    }

    ; ===== 反馈类型 =====

    OnKindClick(kind, state := unset, ctrl := unset, event := unset) {
        this._SetKind(kind, state?)
    }

    _ReadForm(state := unset) {
        ; 登录后续提等程序调用没有点击快照，合并读取。缺字段时不猜测是否附带配置。
        try {
            if !IsSet(state)
                state := this.ui.Query("TitleInput", "BodyInput", "AttachCurrentConfig")
            checked := state["AttachCurrentConfig"]
            if (checked = "True" || checked = "False")
                return {title: String(state["TitleInput"]), body: String(state["BodyInput"]), config: checked = "True"}
        }
        this._SetStatus(GetLang("请求超时，请重试"), "err")
        return false
    }

    _SaveDraft(state := unset) {
        draft := this._ReadForm(state?)
        if (!draft)
            return false
        draft.files := this._attachments
        this._drafts[this._kind] := draft
        return true
    }

    _SetKind(kind, state := unset) {
        if (this._done || this._pending != "")
            return
        if (kind != this._kind) {
            if (!this._SaveDraft(state?))
                return
            this._LoadDraft(kind)
        } else
            this._SyncKind()
    }

    _LoadDraft(kind) {
        this._resumeSubmit := false
        this._kind := kind
        if (this._loginTick = "")
            this._SetStatus(GetLang("反馈将公开发布到 RMT 论坛"))
        draft := this._drafts[kind]
        this.ui.Update("TitleInput", "Text", draft.title)
        this.ui.Update("BodyInput", "Text", draft.body)
        this.ui.Update("AttachCurrentConfig", "IsChecked", draft.config ? "True" : "False")
        this._attachments := draft.files
        this._SyncAttachments()
        this._ShowCount(draft.body)
        this._SyncKind()
    }

    _DiagnosticText() {
        if (this._kind != "bug" || this._prefillError = "")
            return ""
        details := FeedbackDiagnostics.Details(this._diagnostics)
        return RTrim(GetLang("报错信息") "　" this._prefillError "`n`n" details, "`r`n")
    }

    _SyncKind() {
        isBug := this._kind = "bug"
        report := this._DiagnosticText()
        this.ui.Update("DiagnosticText", "Text", report)
        this.ui.Update("DiagnosticsPanel", "Visibility", report != "" ? "Visible" : "Collapsed")
        for name in ["Bug", "Idea"] {
            active := name = "Bug" ? isBug : !isBug
            this.ui.Update(name "Label", "Visibility", active ? "Visible" : "Collapsed")
            this.ui.Update("Kind" name "Line", "Visibility", active ? "Visible" : "Collapsed")
            this.ui.Update("Kind" name, "Foreground", active ? "{DynamicResource TextLink}" : "{DynamicResource TextSub}")
        }
        this.ui.Update("TitleHint", "Text", isBug ? GetLang("例如，切换配置后宏快捷键失效") : GetLang("例如，希望能批量修改宏的快捷键"))
        this.ui.Update("BodyHint", "Text", !isBug ? GetLang("在哪个场景下遇到了不便？希望如何改进？")
            : report != "" ? GetLang("报错信息已自动附带，请补充报错前的操作步骤和预期结果。")
            : GetLang("做了哪些操作？实际发生了什么？预期结果是什么？"))
    }

    static _Sections(kind) {
        return kind = "idea" ? [GetLang("使用场景"), GetLang("期望能力"), GetLang("为什么需要（可选）")]
            : [GetLang("复现步骤"), GetLang("实际结果"), GetLang("预期结果")]
    }

    _InsertTemplate(state, *) {
        if (this._pending != "" || this._done)
            return
        form := this._ReadForm(state)
        if (!form)
            return
        body := form.body
        for i, label in FeedbackGui._Sections(this._kind) {
            heading := "**" label "**"
            if (!InStr(body, heading))
                body .= (body != "" ? "`n`n" : "") heading "`n" (i = 1 && this._kind = "bug" ? "1. `n2. " : "")
        }
        this.ui.Update("BodyInput", "Text", body)
        this._ShowCount(body)
    }

    _BodyLength(body, kind) {
        for label in FeedbackGui._Sections(kind)
            body := StrReplace(body, "**" label "**", "")
        return StrLen(Trim(RegExReplace(body, "m)^\d+[.、]\h*", ""), " `t`r`n"))
    }

    _UpdateCount(state, *) {
        if (IsObject(this.ui) && !this.closed && state.Has("BodyInput"))
            this._ShowCount(state["BodyInput"])
    }

    _ShowCount(body) {
        n := this._BodyLength(body, this._kind)
        this.ui.Update("CountHint", "Text", n >= 10 ? String(n) : (n ? n " / " : "") Format(GetLang("至少 {1} 个字"), 10))
    }

    ; 三态：未登录=可点「登录论坛」；已登录=灰掉「已登录」（不要重复弹授权）；凭据失效=可点「重新登录」
    _SyncLoginBtn() {
        if (!IsObject(this.ui) || this._done)
            return
        hasKey := (GetShareApiKey() != "")
        logged := (hasKey && !this._relogin)
        if (!hasKey)
            label := GetLang("登录论坛")
        else if (this._relogin)
            label := GetLang("重新登录")
        else
            label := GetLang("已登录论坛")
        try this.ui.Update("LoginLabel", "Text", label)
        try this.ui.Update("LoginDot", "Fill", logged ? "#159665" : "{DynamicResource TextSub}")
        try this.ui.Update("LoginBtn", "IsEnabled", logged ? "False" : "True")
        try this.ui.Update("LoginBtn", "ToolTip", logged
            ? GetLang("已登录，可直接提交；要换账号请到 设置 → 共享 退出后重新登录")
            : (this._relogin
                ? GetLang("凭据失效了，点这里重新授权")
                : GetLang("在浏览器里登录论坛并点授权，以后提交就不用再填账号")))
    }

    OnAddAttachments(*) {
        if (this._done || this._pending != "")
            return
        this._AddAttachmentPaths(FileSelect("M3", , GetLang("选择附件")))
    }

    OnAttachmentDrop(state, *) {
        if (IsObject(state) && state.Has("FileDrop"))
            this._AddAttachmentPaths(StrSplit(String(state["FileDrop"]), "|"))
    }

    _AddAttachmentPaths(paths) {
        if (!paths.Length || !IsObject(this.ui) || this.closed || this._done || this._pending != "")
            return
        known := Map()
        known.CaseSense := "Off"
        for item in this._attachments
            known[item.path] := true
        for path in paths {
            if (known.Has(path))
                continue
            attrs := FileExist(path)
            if (!attrs || InStr(attrs, "D"))
                continue
            SplitPath path, &name
            this._attachments.Push({path: path, name: name})
            known[path] := true
        }
        this._SyncAttachments()
    }

    OnRemoveAttachment(index, *) {
        if (this._done || this._pending != "" || index > this._attachments.Length)
            return
        this._attachments.RemoveAt(index)
        this._SyncAttachments()
    }

    _SyncAttachments() {
        this.ui.Update("AttachmentList", "ClearItems", "")
        this.ui.Update("FileScroll", "Visibility", this._attachments.Length ? "Visible" : "Collapsed")
        for i, item in this._attachments {
            name := "RemoveFile" i
            thumb := ""
            if (RegExMatch(item.path, "i)\.(png|jpe?g|bmp|gif)$"))
                thumb := '<Image xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="30" Height="30" Stretch="UniformToFill" Margin="0,0,6,0"><Image.Source>'
                    . '<BitmapImage DecodePixelWidth="64" CacheOption="OnLoad" UriSource="{}' EscapeXamlXml(RmtPaths.ImageSource(item.path)) '"/></Image.Source></Image>'
            this.ui.Update("AttachmentList", "AddXamlItem",
                '<StackPanel xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Orientation="Horizontal" Margin="0,6,12,0">'
                . '<Border Name="FileThumb' i '"/><TextBlock MaxWidth="210" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Text="{}'
                . EscapeXamlXml(item.name) '" ToolTip="{}' EscapeXamlXml(item.path) '"/>'
                . '<Button Name="' name '" Margin="6,0,0,0" Content="×" Width="26" Height="26" Padding="0" ToolTip="'
                . EscapeXamlXml(GetLang("移除")) '"/></StackPanel>')
            ; 缩略图单独加载，损坏的图片也能显示文件名并移除。
            if (thumb != "")
                this.ui.Update("FileThumb" i, "AddXamlItem", thumb)
            if (i > this._removeSlots) {
                this.ui.OnEvent(name, "Click", ObjBindMethod(this, "OnRemoveAttachment", i))
                this._removeSlots := i
            } else
                this.ui.BindEventBatched(name, "Click")
        }
    }

    ; ===== 正文图片 =====

    ; Ctrl+V 粘贴的图片进入附件列表，普通文本由输入框处理。
    OnBodyPasteKey(state := unset, ctrl := unset, event := unset) {
        if (this._done || this._pending != "")
            return
        mods := ""
        if (IsObject(state) && state.Has("KeyModifiers"))
            mods := String(state["KeyModifiers"])
        if (!InStr(mods, "Ctrl") || InStr(mods, "Shift") || InStr(mods, "Alt"))
            return
        if (!DllCall("IsClipboardFormatAvailable", "uint", 2) && !DllCall("IsClipboardFormatAvailable", "uint", 8))
            return
        path := this._SaveClipImage()
        if (path != "")
            this._AddAttachmentPaths([path])
    }

    static _IsImg(path) {
        return !!RegExMatch(path, "i)\.(png|jpe?g|bmp|gif|webp)$")
    }

    ; 正文里指向本地文件的 ![alt](路径)，提交前扫出来逐张上传
    _ScanBodyImgs(body) {
        imgs := [], seen := Map()
        pos := 1
        while (pos := RegExMatch(body, "!\[([^\]\r\n]*)\]\(\s*(?:<([^>\r\n]+)>|([^)\r\n]+))\s*\)", &m, pos)) {
            alt := m[1]
            p := Trim((m[2] != "") ? m[2] : m[3], " `t")
            raw := m[0]
            pos += StrLen(raw)
            ; 已经是论坛地址/协议头的跳过，只处理指向本地文件的图
            if (RegExMatch(p, "i)^(https?:|//|data:|mailto:|upload:)"))
                continue
            if (!FeedbackGui._IsImg(p) || seen.Has(raw))
                continue
            seen[raw] := true
            if (!FileExist(p))
                continue
            imgs.Push({ path: p, alt: alt, raw: raw, url: "" })
        }
        return imgs
    }

    ; 静默存剪贴板位图：SaveClipToBitmap 会弹 RMTErrorShow，这里自己用 GDI+ 存到临时目录
    _SaveClipImage() {
        dir := RmtPaths.Cache("RMTFeedback")
        if (!DirExist(dir))
            try DirCreate(dir)
        if (!DirExist(dir))
            return ""
        path := RmtPaths.Join(dir, FormatTime(A_Now, "yyyyMMdd-HHmmss") "-" A_MSec ".png")
        pBitmap := 0
        try pBitmap := Gdip_CreateBitmapFromClipboard()
        if (!pBitmap)
            return ""
        ok := 0
        try {
            Gdip_SaveBitmapToFile(pBitmap, path)
            ok := FileExist(path) ? 1 : 0
        }
        Gdip_DisposeImage(pBitmap)
        return ok ? path : ""
    }

    ; ===== 提交 =====

    OnSubmit(state := unset, ctrl := unset, event := unset) {
        if (!IsObject(this.ui) || this._done)
            return
        if (this._pending != "") {
            this._SetStatus(GetLang("正在提交，请稍候"))
            return
        }
        form := this._ReadForm(state?)
        if (!form)
            return
        title := Trim(form.title)
        body := Trim(form.body)
        validationMessage := ""
        if (StrLen(title) < 4)
            validationMessage := GetLang("标题太短：一句话说清是什么问题（至少 4 个字）")
        else if (this._BodyLength(body, this._kind) < 10)
            validationMessage := GetLang("描述太短，请把复现步骤或使用场景写清楚一点")
        if (validationMessage != "") {
            RmtDialog.Info(validationMessage, GetLang("提交反馈"), this.ui.wpfHwnd)
            return
        }
        apiKey := GetShareApiKey()
        if (this._loginTick != "")
            return
        if (apiKey == "" || this._relogin) {
            this._resumeSubmit := true
            this._BeginLogin()
            return
        }
        this._includeCurrentConfig := form.config
        errorText := this._DiagnosticText()
        this._uploads := this._ScanBodyImgs(body)
        if (this._uploads.Length > FeedbackGui.MaxImgs) {
            this._SetStatus(Format(GetLang("正文里有 {1} 张本地图，一次最多 {2} 张，先删掉几张再提交"), this._uploads.Length, FeedbackGui.MaxImgs), "err")
            return
        }
        this._configName := this._includeCurrentConfig ? MySoftData.CurSettingName : ""
        if (this._includeCurrentConfig && !Compat_IsSettingName(this._configName)) {
            this._SetStatus(GetLang("当前配置名称无效"), "err")
            return
        }
        preview := GetLang(this._kind = "bug" ? "Bug 反馈" : "需求建议") " · " title "`n`n" body
        if (errorText != "")
            preview .= "`n`n" GetLang("报错与诊断") "`n" errorText
        if (this._attachments.Length || this._includeCurrentConfig)
            preview .= "`n`n" GetLang("附件")
        for item in this._attachments {
            if (!FileExist(item.path)) {
                this._SetStatus(GetLang("文件不存在") " · " item.name, "err")
                return
            }
            preview .= "`n" item.name
            this._uploads.Push({path: item.path, alt: item.name, raw: "", url: ""})
        }
        if (this._includeCurrentConfig)
            preview .= "`n" this._configName ".rmt"
        preview .= "`n`n" GetLang("环境信息") "`n" this._EnvPreview()
        this._pending := "preview"
        try confirmed := RmtDialog.Confirm(preview, GetLang("发布前确认"), this.ui.wpfHwnd)
        finally this._pending := ""
        if (!confirmed || this.closed)
            return
        versionTag := this._kind = "bug" ? this._VersionTag() : ""
        this._DoSubmit(title, body, apiKey, errorText, versionTag)
    }

    _DoSubmit(title, body, apiKey, errorText, versionTag) {
        global RMT_ASM
        this._pending := "prepare"
        this._SetStatus("")
        this._SetBusy(true)
        try {
            GetDiscourse()
            ; 独立请求状态，避免与共享仓库上传争用同一个结果槽。
            this._disc := RMT_ASM.CreateInstance("RMT.Discourse")
            this._disc.SetAuth(GetShareApiUser(), apiKey)
        } catch as e {
            this._SetBusy(false)
            this._SetStatus(e.Message, "err")
            return
        }
        this._baseUrl := GetShareServerUrl()
        this._titleSent := title
        this._versionTagSent := versionTag
        this._bodySent := body
        this._errorSent := errorText
        try this._AppendCurrentConfig()
        catch as e {
            this._SetBusy(false)
            this._SetStatus(GetLang("当前配置打包失败：") e.Message, "err")
            return
        }
        this._UploadNext()
    }

    _AppendCurrentConfig() {
        this._ClearConfigAttachment()
        if (!this._includeCurrentConfig)
            return
        name := this._configName
        folder := RmtPaths.Profile(name)
        this._SetStatus(GetLang("正在打包当前配置…"))
        cache := RmtPaths.App("Cache\Feedback")
        DirCreate(cache)
        this._configAttachmentPath := RmtPaths.Join(cache, "RMT-feedback-" DllCall("GetCurrentProcessId", "UInt") "-" A_TickCount "-" Random(1000,9999) ".rmt")
        FolderPackager.PackFolder(folder, this._configAttachmentPath, "", false, true)
        this._uploads.Push({path: this._configAttachmentPath, alt: name ".rmt", raw: "", url: ""})
    }

    _ClearConfigAttachment() {
        if (this._configAttachmentPath != "") {
            try FileDelete(this._configAttachmentPath)
            this._configAttachmentPath := ""
        }
    }

    ; 逐张上传：每张成功后在 _Poll 里写 url 并回来接着传下一张
    _UploadNext() {
        idx := 0
        for i, it in this._uploads {
            if (it.url == "") {
                idx := i
                break
            }
        }
        if (idx = 0) {
            this._BeginPost()
            return
        }
        this._upIdx := idx
        this._pending := "upload"
        this._pendingSince := 0
        message := Format(GetLang("正在上传第 {1}/{2} 个文件…"), idx, this._uploads.Length)
        this._SetStatus(message)
        try this._disc.BeginUploadFile(this._baseUrl "/uploads.json", this._uploads[idx].path)
        catch as e {
            this._pending := ""
            this._OnUploadFailed(idx, e.Message)
            return
        }
        firstProgress := !IsObject(this._attachmentProgress)
        if (firstProgress)
            this._attachmentProgress := RmtProgress(GetLang("提交反馈"), message, this.ui.wpfHwnd)
        this._attachmentProgress.Report(message, 100 * (idx - 1) / this._uploads.Length)
        if (firstProgress)
            this._attachmentProgress.Show()
        this._StartPoll()
    }

    _OnUploadFailed(idx, errorText) {
        item := this._uploads[idx]
        try RMTLogNetwork("反馈附件", "上传失败 " errorText, RMT_LV_WARN)
        if (FeedbackGui._IsAuthError(errorText)) {
            this._relogin := true
            this._resumeSubmit := true
        }
        this._SetBusy(false)
        SplitPath item.path, &filename
        msg := item.raw != "" ? GetLang("图片上传失败：") filename : Format(GetLang("附件上传失败：{1}"), item.alt)
        if (errorText != "") {
            ; 底栏只有两行，优先显示最内层网络错误，完整信息保留在悬停提示中。
            detail := FeedbackGui._ErrText(errorText)
            cause := InStr(detail, " <- ", true, -1)
            msg := cause ? SubStr(detail, cause + 4) "`n" msg " · " detail : msg " · " detail
        }
        if (this._relogin)
            msg .= "`n" GetLang("凭据失效了，点这里重新授权")
        this._SetStatus(msg, "err")
    }

    _BeginPost() {
        raw := this._BuildRaw()
        catId := GetFeedbackCategoryId(this._kind)
        this._pending := "post"
        this._pendingSince := 0
        this._SetStatus(GetLang("正在提交..."))
        if (IsObject(this._attachmentProgress))
            this._attachmentProgress.Report(GetLang("正在提交..."))
        try this._disc.BeginCreatePost(this._baseUrl "/posts.json", this._titleSent, raw, catId, this._versionTagSent)
        catch as e {
            this._pending := ""
            this._SetBusy(false)
            this._SetStatus(e.Message, "err")
            return
        }
        this._StartPoll()
    }

    _BuildRaw() {
        raw := this._bodySent "`n`n"
        if (this._errorSent != "") {
            errorText := StrReplace(StrReplace(this._errorSent, "`r`n", "`n"), "`r", "`n")
            raw .= "**" GetLang("报错与诊断") "**`n`n    " StrReplace(errorText, "`n", "`n    ") "`n`n"
        }
        links := ""
        for item in this._uploads {
            if (item.raw != "" || item.url == "")
                continue
            name := StrReplace(StrReplace(item.alt, "[", "\["), "]", "\]")
            links .= "- [" name "](<" item.url ">)`n"
        }
        if (links != "")
            raw .= "**" GetLang("附件") "**`n`n" links "`n"
        return raw "---`n`n**" GetLang("环境信息") "**`n`n" this._EnvPreview()
    }

    _VersionTag() {
        version := RmtRelease.Version(RMT_VERSION)
        return IsObject(version) && version.preview ? "测试版" : "正式版"
    }

    _EnvPreview() {
        return this._diagnostics.environment
    }

    ; ===== 登录（与设置页同一套 UserApiKey 授权） =====

    OnLoginClick(state := unset, ctrl := unset, event := unset) {
        ; 已登录且凭据没被判失效：不重复走授权流程
        if (this._loginTick == "" && GetShareApiKey() != "" && !this._relogin) {
            this._SetStatus(GetLang("已登录论坛，无需重复授权"), "ok")
            return
        }
        this._BeginLogin()
    }

    _BeginLogin() {
        if (this._loginTick != "") {              ; 等待中再点 = 取消
            this._StopLoginTimer()
            this._resumeSubmit := false
            try GetDiscourse().CancelUserAuth()
            this._SetStatus(GetLang("已取消登录"))
            return
        }
        try GetDiscourse().BeginUserAuth(GetShareServerUrl())
        catch as e {
            this._resumeSubmit := false
            this._SetStatus(GetLang("无法开始授权") e.Message, "err")
            return
        }
        this._SetStatus(GetLang("已打开浏览器，请登录论坛并点「授权」…（再点「登录论坛」可取消）"))
        this._loginTick := ObjBindMethod(this, "PollLogin")
        this.ui.Update("SubmitBtn", "IsEnabled", "False")
        SetTimer(this._loginTick, 300)
    }

    _StopLoginTimer() {
        if (this._loginTick != "") {
            try SetTimer(this._loginTick, 0)
            this._loginTick := ""
            if (!this.closed)
                try this.ui.Update("SubmitBtn", "IsEnabled", "True")
        }
    }

    PollLogin() {
        st := 0
        try st := Integer(GetDiscourse().GetAuthState())
        catch {
            this._StopLoginTimer()
            this._resumeSubmit := false
            this._SetStatus(GetLang("授权失败，请重试"), "err")
            return
        }
        if (st = 1)
            return
        this._StopLoginTimer()
        resume := this._resumeSubmit
        this._resumeSubmit := false
        if (st != 2) {
            this._SetStatus(GetLang("已取消授权"))
            return
        }
        raw := "", err := ""
        try raw := GetDiscourse().TakeAuthResult()
        try err := GetDiscourse().GetAuthError()
        key := ""
        if (raw != "" && RegExMatch(raw, '"key"\s*:\s*"([^"]+)"', &m))
            key := m[1]
        if (key == "") {
            reason := (err != "") ? err : GetLang("授权页未返回凭据")
            this._SetStatus(GetLang("授权失败：") reason, "err")
            return
        }
        ; 用户密钥模式：用户名留空，C# 侧据此发 User-Api-Key
        SetShareAuth("", key)
        this._relogin := false
        this._SyncLoginBtn()
        this._SetStatus(GetLang("已登录论坛"), "ok")
        if (resume)
            this.OnSubmit()
    }

    ; ===== 轮询 =====

    _StartPoll() {
        if (IsObject(this._pollFn))
            SetTimer(this._pollFn, 150)
    }

    _StopPoll() {
        if (IsObject(this._pollFn))
            try SetTimer(this._pollFn, 0)
    }

    _Poll(*) {
        if (this.closed || !IsObject(this.ui) || this._pending == "") {
            this._StopPoll()
            return
        }
        if (!IsObject(this._disc)) {
            this._pending := ""
            this._StopPoll()
            this._SetBusy(false)
            return
        }
        if (this._pendingSince == 0)
            this._pendingSince := A_TickCount
        elapsedMs := A_TickCount - this._pendingSince
        if (elapsedMs > 120000) {
            this._pending := ""
            this._pendingSince := 0
            this._StopPoll()
            this._SetBusy(false)
            this._SetStatus(GetLang("等太久了，请求超时。检查网络后再试一次"), "err")
            return
        }
        elapsedSec := elapsedMs // 1000

        if (this._pending == "upload") {
            st := 0
            try st := Integer(this._disc.GetUploadState())
            if (st == 1) {
                if (Mod(elapsedSec, 2) == 0)
                    this._SetStatus(Format(GetLang("正在上传第 {1}/{2} 个文件…"), this._upIdx, this._uploads.Length) " (" elapsedSec "s)")
                return
            }
            this._pending := ""
            this._pendingSince := 0
            this._StopPoll()
            idx := this._upIdx
            body := ""
            try body := this._disc.TakeUploadResult()
            if (body == "") {
                err := ""
                try err := this._disc.GetUploadError()
                this._OnUploadFailed(idx, err)
                return
            }
            ; 图片地址必须用 upload://（short_url）或完整 url。
            ; short_path（/uploads/short-url/xxx.png）只有浏览器靠 302 能打开，
            ; Discourse 后台 cook 时按 upload 记录查不到，会把图替换成「此图片已损坏」。
            url := ""
            try {
                obj := JSON.parse(body)
                su := obj.Has("short_url") ? String(obj["short_url"]) : ""
                if (SubStr(su, 1, 9) == "upload://")
                    url := su
                else if (obj.Has("url") && obj["url"] != "")
                    url := obj["url"]
                else if (su != "")
                    url := su
                else if (obj.Has("short_path") && obj["short_path"] != "")
                    url := obj["short_path"]
            }
            if (url == "") {
                this._OnUploadFailed(idx, GetLang("上传响应未包含附件地址"))
                return
            }
            item := this._uploads[idx]
            item.url := url
            if (item.raw != "")
                this._bodySent := StrReplace(this._bodySent, item.raw, "![" item.alt "](" url ")", true)
            this._UploadNext()
            return
        }

        if (this._pending == "post") {
            st := 0
            try st := Integer(this._disc.GetPostState())
            if (st == 1) {
                if (Mod(elapsedSec, 2) == 0)
                    this._SetStatus(GetLang("正在提交...") " (" elapsedSec "s)")
                return
            }
            this._pending := ""
            this._pendingSince := 0
            this._StopPoll()
            body := ""
            try body := this._disc.TakePostResult()
            if (body == "") {
                err := ""
                try err := this._disc.GetPostError()
                ; 凭据失效 / 无权发帖：恢复「重新登录」，授权成功后接着提交
                if (FeedbackGui._IsAuthError(err)) {
                    this._relogin := true
                    this._resumeSubmit := true
                    this._SyncLoginBtn()
                    this._SetBusy(false)
                    this._SetStatus(GetLang("登录已失效或没有发帖权限，请点「重新登录」授权：") FeedbackGui._ErrText(err), "err")
                    return
                }
                this._SetBusy(false)
                this._SetStatus(GetLang("提交失败：") FeedbackGui._ErrText(err), "err")
                return
            }
            topicId := "", topicSlug := ""
            try {
                obj := JSON.parse(body)
                topicId := obj.Has("topic_id") ? String(obj["topic_id"]) : ""
                topicSlug := obj.Has("topic_slug") ? String(obj["topic_slug"]) : ""
            }
            url := this._baseUrl
            if (topicSlug != "" && topicId != "")
                url .= "/t/" topicSlug "/" topicId
            else if (topicId != "")
                url .= "/t/" topicId
            if (topicId == "") {
                this._SetDone(GetLang("已提交，只是没取到帖子地址。可以到论坛「反馈」分类里看新帖。"), "")
                return
            }
            this._SetDone(GetLang("提交成功！新用户的首帖可能需要版主审核后才会公开显示。"), url)
        }
    }

    ; ===== 状态区 =====

    _SetStatus(text, kind := "") {
        if (!IsObject(this.ui))
            return
        prefix := (kind == "ok") ? "✓ " : (kind == "err") ? "✗ " : ""
        fg := (kind == "") ? "{DynamicResource TextSub}" : "{DynamicResource TextMain}"
        try this.ui.Update("StatusText", "Foreground", fg)
        try this.ui.Update("StatusText", "Text", prefix text)
        ; 状态区高度有限，长错误会被截断，悬停看全文
        try this.ui.Update("StatusText", "ToolTip", prefix text)
    }

    ; 提交中锁住按钮，避免重复点
    _SetBusy(on) {
        if (!on) {
            this._pending := ""
            this._CloseAttachmentProgress()
            this._ClearConfigAttachment()
        }
        if (!IsObject(this.ui))
            return
        try this.ui.Update("SubmitLabel", "Text", on ? GetLang("提交中…") : GetLang("提交反馈"))
        try this.ui.Update("SubmitBtn", "IsEnabled", on || this._loginTick != "" ? "False" : "True")
        enabled := !on && !this._done
        for name in ["KindBug", "KindIdea", "InsertTemplate", "AddAttachments", "AttachmentList", "AttachCurrentConfig"]
            try this.ui.Update(name, "IsEnabled", enabled ? "True" : "False")
        for name in ["TitleInput", "BodyInput"]
            try this.ui.Update(name, "IsReadOnly", enabled ? "False" : "True")
        if (on) {
            try this.ui.Update("LoginBtn", "IsEnabled", "False")
        } else {
            this._SyncLoginBtn()
        }
    }

    _CloseAttachmentProgress() {
        if (IsObject(this._attachmentProgress)) {
            this._attachmentProgress.Close()
            this._attachmentProgress := ""
        }
    }

    _SetDone(text, url) {
        this._done := true
        this._openUrl := url
        this._CloseAttachmentProgress()
        this._SetStatus("")
        title := GetLang("提交反馈")
        openTopic := false
        if (url == "")
            RmtDialog.Info(text, title, this.ui.wpfHwnd)
        else
            openTopic := RmtDialog.Choose(text, title, [GetLang("打开帖子")], this.ui.wpfHwnd) == 1
        other := this._kind = "bug" ? "idea" : "bug"
        if (this._HasDraft(other)) {
            ; 发送成功后保留另一页尚未提交的草稿。
            this._done := false
            this._pending := ""
            this._SetBusy(false)
            this._drafts[this._kind] := {title: "", body: "", files: [], config: this._kind = "bug"}
            if (this._kind = "bug")
                this._prefillError := ""
            this._LoadDraft(other)
            this._SetStatus(GetLang("反馈将公开发布到 RMT 论坛"))
        } else
            this.Close()
        if (openTopic)
            try Run(this._openUrl)
    }

    ; 去掉 C# 侧的步骤标记（[D3]/[D4]…）再给用户看
    static _ErrText(raw) {
        s := String(raw)
        s := RegExReplace(s, "^\[D\d\]\s*", "")
        return Trim(s)
    }

    ; 判断是不是「凭据失效 / 无发帖权限」这类需要重新授权的情况
    static _IsAuthError(raw) {
        s := String(raw)
        if (s == "")
            return false
        if (InStr(s, "401") || InStr(s, "403"))
            return true
        for w in ["未登录", "没有权限", "无权", "需要登录", "invalid_access", "not permitted", "revoked"]
            if (InStr(s, w))
                return true
        return false
    }
}
