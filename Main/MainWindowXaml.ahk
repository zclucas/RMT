#Requires AutoHotkey v2.0
#Include MainWindow\ControlAdapters.ahk

; ============================================================================
; MainWin — 主窗口生命周期与事件入口。
; MainWindow 下的类内 #Include 按页签和功能组织方法，共用同一个 MainWin 实例。
; ============================================================================
class MainWin {
    __New() {
        this.ui := ""
        this.closed := false
        this._startupPending := false
        this._shareLoginTick := ""  ; 非空 = 正在等浏览器授权回调（SetTimer 的 bound method）
        this._shareVerifyTick := "" ; 非空 = 正在用 key 校验 /session/current.json
        this._linkCounter := 0
        this._linkQueue := []
        this._thankReady := false
        this._thankSponsorShown := false
        this._thankSponsorKey := ""
        ; 每页已渲染的宏条目索引（供 RefreshItemColorUI 判断是否需更新色点）
        this.RenderedItems := Map()
        ; Epic5 虚拟列表：宏/模块显示区全走 _vl 渲染（模板已支持全部表类型：
        ; Normal/String/Menu/UI/Timing/SubMacro/Replace 的标志行 + IsEnabled 绑定），
        ; 结构操作（增删/折叠/上下移）只发 VL_INIT/VL_FOLD/VL_MOVE 增量命令，不再整表重建，
        ; 宏页走虚拟列表；非宏页（Tool/Setting/Help/Reward/Thank）走 Panel_ 不受影响
        this._vl := ""
        ; 注意：TableInfo 在 LoadCurMacroSetting 之后才填充（本类在 include 阶段实例化），
        ; _useVirtual 由 BuildAndShow 调用 _InitUseVirtual() 惰性构建
        this._useVirtual := Map()
        this._useVirtualBuilt := false
        this.aiAssistOpen := true
        this.sidePanelMode := "AI助手"
        this.aiPanelW := this._AiPanelDefaultW()
        this._aiDrag := false
        this._aiDragStartW := 0
        this._aiDragStartX := ""
        this._aiDragMaxW := 0
        this._aiAnim := false
        this._aiAnimTo := 0
        ; 一次性定时器：动画时长跑完后收尾。缓存成成员是为了让重复 SetTimer 命中同一对象（覆盖而非叠加）。
        this.aiFinishTick := ObjBindMethod(this, "_FinishAiPanelAnim")
        this._aiRowH := Map()
        this._aiFitTab := 0
        this._aiPendingCaret := Map()
        this.aiFitTick := ObjBindMethod(this, "_FitAiInputCur")
        this.aiSeeded := false
        this._aiSeededTabs := Map()
        this._aiHist := Map()       ; 页签 → [{role, content}, ...]
        this._aiSessionId := Map()  ; 页签 → 当前会话 id
        this._aiBusy := Map()       ; 页签 → 正在请求
        this._aiCancel := Map()     ; 页签 → 用户点了暂停取消
        this._aiToolRound := Map()
        this._aiThinkPhase := Map()
        this._aiThinkMode := Map()  ; 页签 → think | edit
        this._aiThinkDetail := Map()
        this._aiToolNotes := Map()
        this._aiChatTab := 0
        this.aiChatTick := ObjBindMethod(this, "_AiPollChat")
        this.aiStartTick := ObjBindMethod(this, "_AiStartChat")
        this._aiStream := Map()
        this._aiHistoryJobs := Map()
        this._aiWindows := Map()
        this._aiPagesByName := Map()
        this.aiHistoryTick := ObjBindMethod(this, "_AiRenderHistoryBatch")
        this._aiPersistDirty := Map()
        this.aiPersistTick := ObjBindMethod(this, "_AiSaveDirtySessions")
        this._aiPlaceholderVis := Map()
        this._aiAttach := Map()      ; 页签 → [{id, kind, path, name}]
        this._aiAttachSeq := 0
        this._aiSttTab := 0          ; 正在录音的页签（同一时刻只有一路录音）
        this._aiVoiceRec := false    ; 录音中标志（占位符显隐要用）
        this._aiSttBase := ""        ; 开录时该页签框内原文
        this._aiSttLive := ""        ; 本轮识别文本
        ; AI 输入框的语音：开录 / 取字 / 收尾全在 VoiceInput 里，本处只把结果贴进框
        this._aiVoice := VoiceInput()
        this._aiVoice.OnText := ObjBindMethod(this, "_AiOnVoiceText")
        this._aiVoice.OnState := ObjBindMethod(this, "_AiOnVoiceState")
        this._aiVoice.OnNotify := ObjBindMethod(this, "_AiOnVoiceNotify")
        this._sideTreeSel := Map()
        this._sideTreeCmds := Map()
        this._sideTreeBound := Map()
        this._sideDebugTools := Map()
        this._sideTree := ""
        this._sideCtxBuilt := false
        this._rowSelIdx := Map()
        this._sideToolsExpanded := true
        this._suppressSideTreeRefresh := false
        this._aiLinkSeq := 0
        this._aiPendingLinks := []
        this._aiPendingFileActs := []
        this._aiPendingCopyAll := []
        this._aiPendingUserCards := []
        this._aiUserExpanded := Map()
        this._aiCopyAllText := Map()
        this._aiMsgFilePaths := []
        this._aiStickBottom := Map()
        this.aiScrollTick := ObjBindMethod(this, "_AiScrollPending")
        this._aiScrollTab := 0
        this._pendingMacroNav := ""
        this._globalSearchHits := []
        this._globalSearchSel := 0
        this._globalSearchHk := ""
        this._globalSearchLive := false
        this._globalSearchOpen := false
        this._searchPulse := ""
        this._macroGroupsOpen := false
        this._macroGroupsAnim := false
        this._macroGroupsFinishTick := ObjBindMethod(this, "_FinishMacroGroupsAnim")
        this._macroGroupID := ""
        this._macroGroupContextID := ""
        this._macroGroupKeys := Map()
        this._settingDirty := Map()
    }
#Include MainWindow\SidePanelMetrics.ahk

    ; 惰性构建虚拟表集合（须在 LoadCurMacroSetting 之后调用）
    _InitUseVirtual() {
        if (this._useVirtualBuilt)
            return
        this._useVirtual := Map()
        for t in MySoftData.TableInfo {
            if (IsMacroTable(t.Index))
                this._useVirtual[t.Index] := true
        }
        this._useVirtualBuilt := true
    }

    ; 按钮 hover/按下交互片段（hover=MainButtonHoverBg，按下=MainButtonPressBg）
    _RmtBtnInteractionTriggers(bd := "Bd", line := "", activeTag := "") {
        if (activeTag != "") {
            result := ""
            for state, resource in Map("IsMouseOver", "MainActionHoverBg", "IsPressed", "MainActionPressBg") {
                result .= '<MultiTrigger><MultiTrigger.Conditions><Condition Property="Tag" Value="' activeTag '"/><Condition Property="' state '" Value="True"/></MultiTrigger.Conditions>'
                    . '<Setter TargetName="' bd '" Property="Background" Value="{DynamicResource ' resource '}"/>'
                    . '<Setter Property="Foreground" Value="{DynamicResource ActionText}"/></MultiTrigger>'
            }
            return result
        }
        hoverLine := line != "" ? '<Setter TargetName="' line '" Property="Fill" Value="{DynamicResource Accent}"/>' : ""
        return '<Trigger Property="IsMouseOver" Value="True">'
            . '<Setter TargetName="' bd '" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="' bd '" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . hoverLine
            . '</Trigger>'
            . '<Trigger Property="IsPressed" Value="True">'
            . '<Setter TargetName="' bd '" Property="Background" Value="{DynamicResource MainButtonPressBg}"/>'
            . '<Setter TargetName="' bd '" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . hoverLine
            . '</Trigger>'
    }

    QueueWindowRecovery() {
        if (this.HasOwnProp("_windowRecoveryPending") && this._windowRecoveryPending)
            return
        this._windowRecoveryPending := true
        SetTimer(ObjBindMethod(this, "_RecoverWindow"), -1)
    }

    _RecoverWindow() {
        ; 等本轮就绪回调退出，否则新窗的等待会并入已超时的旧队列。
        if (RmtWinReadyTimerOn) {
            SetTimer(ObjBindMethod(this, "_RecoverWindow"), -100)
            return
        }
        try {
            ; 只重建失效窗口；健康/繁忙窗口保留原样，绝不强杀共享引擎。
            if (IsObject(this.ui) && this.ui.wpfHwnd && DllCall("user32\IsWindow", "Ptr", this.ui.wpfHwnd, "Int")) {
                if (!this._revealDone)
                    this._AfterReveal(this.ui)
                this._FinishWindowRecovery(this.ui)
                return
            }
            RmtLogMainWindow("开始重建主窗")
            this._windowRecoveryFailed := false
            ; 重建跳过旧窗口的 Closing，先释放所有按旧句柄注册的快捷键。
            this._UnbindWindowHotkeys()
            this._StopStatusBar()
            if (IsObject(this.ui)) {
                oldUi := this.ui
                CancelMainWindowShow(oldUi)
                try oldUi._StopCrashCheck()
                try oldUi._ReleaseAsyncUpdSlot()
                try oldUi._ReleaseCreateMap()
                ; 丢弃旧窗口的迟到事件，避免其 Closing 清空新窗口。
                oldUi.events := Map()
                if (!oldUi.wpfHwnd)
                    oldUi.Update("Window", "Close", "")
                else if (XAMLHost._instances.Has(oldUi.id))
                    XAMLHost._instances.Delete(oldUi.id)
            }
            ; 保留宏数据、设置标记及 AI 会话；只清除依赖旧视觉树的缓存。
            this._sideTreeBound := Map()
            this._sideCtxBuilt := false
            if (IsObject(this._sideTree)) {
                for tab, ed in this._sideTree.editors
                    MacroDebugHotkeys.Detach(ed)
            }
            this._sideTree := ""
            this._aiSeededTabs := Map()
            this._aiPendingCaret := Map()
            this._aiStream := Map()
            this._aiHistoryJobs := Map()
            this._aiWindows := Map()
            this._aiPagesByName := Map()
            this._aiCopyAllText.Clear()
            this._aiUserExpanded.Clear()
            this._aiPlaceholderVis := Map()
            SetTimer(this.aiHistoryTick, 0)
            for property in ["_statusCounterSig", "_statusRunSig", "_statusTotalSig", "_statusRunTooltipSig", "_statusLabelSig", "_statusFooterSig"]
                if (this.HasOwnProp(property))
                    this.DeleteProp(property)
            this._aiAnim := false
            this._macroGroupsAnim := false
            SetTimer(this._macroGroupsFinishTick, 0)
            this._aiDrag := false
            this.BuildAndShow(,, MainSoftData.TableIndex)
            WaitMainWinReady(ObjBindMethod(this, "_FinishWindowRecovery", this.ui))
        } catch as e {
            this._windowRecoveryPending := false
            this._windowRecoveryFailed := true
            RmtLogMainWindow("主窗恢复失败 " e.Message " @ " e.File ":" e.Line, RMT_LV_ERROR)
            throw e
        }
    }

    _FinishWindowRecovery(ui) {
        this._windowRecoveryPending := false
        if (this.ui != ui || !MainWinHwndReady()) {
            this._windowRecoveryFailed := true
            RmtLogMainWindow("主窗恢复超时", RMT_LV_WARN)
            return
        }
        FinishMainWindowInitialization(this._startupPending)
        this._windowRecoveryFailed := false
        this._RefreshSettingDirtyState()
        if (this._settingDirty.Count)
            try RmtNotifications.Add(GetLang("主界面已恢复，请检查未应用的设置。"), "warning")
        RmtLogMainWindow("主窗恢复完成")
    }

    BuildAndShow(windowPos := unset, maximized := false, initialTab := 0) {
        this._EnsureRestartBaseline()
        this._InitUseVirtual()
        this._RestoreSidePanelState()
        if (IsSet(MainSoftData) && MainSoftData.HasProp("AiPanelWidth")) {
            savedW := Integer(MainSoftData.AiPanelWidth)
            if (savedW > 0)
                this.aiPanelW := this._ClampAiPanelW(savedW)
        }
        this._PauseTabPreload()
        this._pendingFluentPicker := false
        this._preloadBusy := false
        this._pendingSettings := Map()
        this._thankReady := false
        this._thankSponsorKey := ""
        this.closed := false
        this._revealDone := false
        this._macroGroupSignatures := Map()
        title := "RMTv" RMT_VERSION
        titleHeight := XAMLHost.GetTitleBarHeight()

        ; 根内容铺满窗口。窗口大小由打开尺寸、拉伸和最大化决定；界面缩放只改字号和控件。
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}")
        main.Rows(titleHeight, "*", "36")
        ; 左列随操作栏的缩放宽度布局。
        main.Cols("Auto", "*")

        ; §11 主界面背景图（全局配置；铺满窗口最底层，内容面板未覆盖处可见）
        _bgImg := RmtPaths.Native(Trim(MainSoftData.BackImagePath))
        if (_bgImg != "" && FileExist(_bgImg)) {
            try {
                main.Add("Image").Name("WinBgImage").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2)
                    .Source(RmtPaths.ImageSource(_bgImg)).Stretch("Fill").Opacity("0.9").IsHitTestVisible("False")
            } catch as e {
            }
        }

        ; ---- 标题栏（铬钮不放进 DragArea，与 RMT错误 弹窗一致，避免拖动区补丁把图标顶偏）----
        tb := main.Add("DockPanel").LastChildFill("True").Grid_Row(0).Grid_ColumnSpan(2).Background("{DynamicResource TitleBarColor}")
        closeHost := tb.Add("Border").DockPanel_Dock("Right")
        btnGroup := tb.Add("StackPanel").DockPanel_Dock("Right").Orientation("Horizontal").VerticalAlignment("Stretch").ClipToBounds("True")
        drag := tb.Add("Border").ClipToBounds("True").Background("{DynamicResource TitleBarColor}").Name("DragArea")
        dragInner := drag.Add("Grid")
        ; 图标在 Grid 内左对齐，随宏状态切换。
        dragInner.Add("Image").Name("TitleIcon").RenderOptions_BitmapScalingMode("HighQuality").SnapsToDevicePixels("True")
            .Width(20).Height(20).Margin("14,0,10,0").HorizontalAlignment("Left").VerticalAlignment("Center").Source(RmtPaths.ImageSource(GetMacroUiIconPath()))
        titleInfo := dragInner.Add("StackPanel").Orientation("Horizontal").HorizontalAlignment("Left").VerticalAlignment("Center").Margin("44,0,0,0")
        titleInfo.Add("TextBlock").Text(title).Foreground("{DynamicResource TitleBarForeground}").FontSize(XAMLHost.TitleFontSize()).FontWeight("Bold").VerticalAlignment("Center").Padding("0")
        this._BuildGlobalStateBadge(titleInfo)
        chromeFlat := '<Style x:Key="TitleBarChromeButton" TargetType="Button"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="VerticalAlignment" Value="Stretch"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="border" Background="{TemplateBinding Background}" CornerRadius="0" HorizontalAlignment="Stretch" VerticalAlignment="Stretch" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="border" Property="Background" Value="{DynamicResource MainChromeHoverBg}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="border" Property="Background" Value="{DynamicResource MainChromePressBg}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        chromeClose := StrReplace(StrReplace(chromeFlat, "TitleBarChromeButton", "TitleBarCloseButton"), 'CornerRadius="0"', 'CornerRadius="{DynamicResource CloseBtnRadius}"')
        pin := btnGroup.Add("CheckBox").Name("BtnPin").WindowChrome_IsHitTestVisibleInChrome("True")
            .Width(46).Height(titleHeight).MinHeight(titleHeight).Padding("0").BorderThickness(0).VerticalAlignment("Stretch")
            .Style("{StaticResource MainPinStateButton}").Foreground("{DynamicResource TitleBarForeground}").ToolTip(GetLang("窗口置顶"))
        btnGroup.InjectResources(StrReplace(StrReplace(StrReplace(XamlStateButtonStyle("MainPinStateButton", "CheckBox"), "MainButtonHoverBg", "MainChromeHoverBg"), "MainButtonPressBg", "MainChromePressBg"), "MainNavSelectedHoverBg", "MainChromeHoverBg"))
        pin.Add("TextBlock").Text(Chr(0xE718)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(XAMLHost.TitleFontSize())
        UIControls.AlwaysOnTop := CtrlAdapter("BtnPin", this.ui, "IsChecked")
        minBtn := btnGroup.Add("Button").Name("BtnMinimize").Style("{StaticResource TitleBarCloseButton}").WindowChrome_IsHitTestVisibleInChrome("True").Width(46).Height(titleHeight).MinHeight(titleHeight).Padding("0").VerticalAlignment("Stretch").Background("Transparent").Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
        minBtn.Add("TextBlock").Text(Chr(0xE921)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(XAMLHost.TitleFontSize()).VerticalAlignment("Center").HorizontalAlignment("Center")
        maxBtn := btnGroup.Add("Button").Name("BtnMaximize").Style("{StaticResource TitleBarCloseButton}").WindowChrome_IsHitTestVisibleInChrome("True").Width(46).Height(titleHeight).MinHeight(titleHeight).Padding("0").VerticalAlignment("Stretch").Background("Transparent").Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
        maxBtn.Add("TextBlock").Text(Chr(0xE922)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(XAMLHost.TitleFontSize()).VerticalAlignment("Center").HorizontalAlignment("Center")
        closeBtn := closeHost.Add("Button").Name("BtnWinClose").Style("{StaticResource TitleBarCloseButton}").WindowChrome_IsHitTestVisibleInChrome("True").Width(46).Height(titleHeight).MinHeight(titleHeight).Padding("0").VerticalAlignment("Stretch").Background("Transparent").Foreground("{DynamicResource TitleBarForeground}").BorderThickness(0)
        XAMLHost._AddTitleChromeGlyph(closeBtn, "BtnWinCloseGlyph", Chr(0xE8BB), XAMLHost.TitleFontSize())

        this._BuildStatusBar(main)

        ; ---- 左操作栏：一整块 L2 卡片包裹搜索/配置/全局操作/底栏。----
        leftChrome := main.Add("Grid").Grid_Row(1).Grid_Column(0).Width(160)
            .Background("{DynamicResource BgColor}")
        leftShell := leftChrome.Add("Border").Margin("8,8,4,8").Padding("8")
            .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}")
            .BorderThickness("1").CornerRadius("{DynamicResource CardRadius}")
        left := leftShell.Add("Grid")
        left.Rows("*", "Auto")
        leftTop := left.Add("StackPanel").Grid_Row(0)
        ; 全局搜索在配置名上方：输入即列出位置，点一下跳过去。
        this._BuildGlobalSearch(leftTop, main, titleHeight)
        leftTop.Add("TextBlock").Name("TxtCurSetting").Margin("0,0,0,8").Text(MySoftData.CurSettingName)
            .FontSize(12).FontWeight("SemiBold").Foreground("{DynamicResource TextMain}")
            .TextAlignment("Center").HorizontalAlignment("Stretch").VerticalAlignment("Center")
            .TextWrapping("NoWrap").TextTrimming("CharacterEllipsis")
        sidebarButton := leftTop.Add("Button").Name("BtnConfig").Height(32).MinHeight(32).Margin("0,0,0,8").Style("{StaticResource RmtSidebarBtn}").ToolTip(GetLang("配置管理"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("配置管理"), 0xE8B7)

        ; 全局操作分区头（控制快捷键提示显隐）。
        opsHead := leftTop.Add("Border").Background("{DynamicResource FoldHeaderBg}")
            .BorderBrush("{DynamicResource ControlBorder}").BorderThickness("0,0,0,1")
            .CornerRadius("{DynamicResource ControlRadius}").Padding("8,0").Height(32).Margin("0,0,0,8")
        globalOps := opsHead.Add("Grid")
        globalOps.Cols("*", "28")
        globalOps.Add("TextBlock").Text(GetLang("全局操作")).FontWeight("SemiBold").FontSize(12)
            .Foreground("{DynamicResource TextMain}")
            .VerticalAlignment("Center").HorizontalAlignment("Stretch")
            .TextWrapping("NoWrap").TextTrimming("CharacterEllipsis").ToolTip(GetLang("全局操作"))
        globalOps.Add("Button").Grid_Column(1).Name("BtnToggleHotkeyHint").Content(Chr(0xE70D)).Width(28).Height(28).MinHeight(28).HorizontalAlignment("Right").VerticalAlignment("Center").FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(10).Style("{StaticResource RmtIconBtn}").ToolTip(GetLang("显示或隐藏快捷键提示")).SetProp("AutomationProperties.Name", GetLang("显示或隐藏快捷键提示"))
        ; 唤醒以亮黄色实底呼应太阳图标。
        suspendGrid := leftTop.Add("Grid").Height(32)
        sidebarButton := suspendGrid.Add("Button").Name("BtnSuspend").Height(32).MinHeight(32).Style("{StaticResource RmtSidebarBtn}").ToolTip(GetLang("休眠：终止运行中的宏并停止触发"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("休眠"), 0xE708)
        susGridAct := suspendGrid.Add("Grid").Name("SuspendActiveGrid").Visibility("Collapsed")
        sidebarButton := susGridAct.Add("Button").Name("BtnSuspendActive").Height(32).MinHeight(32).Style("{StaticResource WakeBtnActive}").ToolTip(GetLang("唤醒软件，恢复宏触发"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("唤醒"), 0xE706)
        susGridAct.Add("Ellipse").Name("SuspendDot").Width(8).Height(8).Fill("{DynamicResource WarnColor}").HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").IsHitTestVisible("False")
        leftTop.Add("TextBlock").Name("TxtSuspendKey").Text(FormatHotkeyDisplay(MainSoftData.SuspendHotkey))
            .FontSize(11).Foreground("{DynamicResource TextSub}").HorizontalAlignment("Right").TextAlignment("Right")
        ; 暂停后显示亮绿色实底的继续入口；上边距保证快捷键提示收起时按钮间距仍在。
        pauseGrid := leftTop.Add("Grid").Height(32).Margin("0,4,0,0")
        sidebarButton := pauseGrid.Add("Button").Name("BtnPause").Height(32).MinHeight(32).Style("{StaticResource RmtSidebarBtn}").ToolTip(GetLang("暂停所有宏"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("暂停"), 0xE769)
        pauGridAct := pauseGrid.Add("Grid").Name("PauseActiveGrid").Visibility("Collapsed")
        sidebarButton := pauGridAct.Add("Button").Name("BtnPauseActive").Height(32).MinHeight(32).Style("{StaticResource StateBtnActive}").ToolTip(GetLang("继续运行所有已暂停的宏"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("继续"), 0xE768)
        pauGridAct.Add("Ellipse").Name("PauseDot").Width(8).Height(8).Fill("{DynamicResource SuccessColor}").HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0").IsHitTestVisible("False")
        leftTop.Add("TextBlock").Name("TxtPauseKey").Text(FormatHotkeyDisplay(MainSoftData.PauseHotkey))
            .FontSize(11).Foreground("{DynamicResource TextSub}").HorizontalAlignment("Right").TextAlignment("Right")
        sidebarButton := leftTop.Add("Button").Name("BtnKill").Height(32).MinHeight(32).Margin("0,4,0,0").Style("{StaticResource RmtDangerBtn}").ToolTip(GetLang("只终止正在运行的宏，触发保持有效"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("终止"), 0xE71A)
        leftTop.Add("TextBlock").Name("TxtKillKey").Text(FormatHotkeyDisplay(MainSoftData.KillMacroHotkey))
            .FontSize(11).Foreground("{DynamicResource TextSub}").HorizontalAlignment("Right").TextAlignment("Right")

        ; 重启、文档与保存：低频入口沉底，保存用主操作描边。
        leftBottom := left.Add("StackPanel").Grid_Row(1).VerticalAlignment("Bottom")
        leftBottom.Add("Rectangle").Height(1).Margin("0,8,0,8").Fill("{DynamicResource ControlBorder}").Stretch("Fill")
        ; 需重启提示：用主题警告色，随主题变化。
        leftBottom.Add("TextBlock").Name("TxtRestartState").Text("").Visibility("Collapsed")
            .FontSize(10).FontWeight("SemiBold").Foreground("{DynamicResource WarnColor}").Margin("0,0,0,4")
            .HorizontalAlignment("Center").TextAlignment("Center")
        restartGrid := leftBottom.Add("Grid").Height(32).Margin("0,0,0,4")
        sidebarButton := restartGrid.Add("Button").Name("BtnReload").Height(32).MinHeight(32).Style("{StaticResource RmtSidebarBtn}").ToolTip(GetLang("重启"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("重启"), 0xE777)
        restartReadyGrid := restartGrid.Add("Grid").Name("RestartReadyGrid").Visibility("Collapsed")
        sidebarButton := restartReadyGrid.Add("Button").Name("BtnReloadReady").Height(32).MinHeight(32).Style("{StaticResource RmtRestartReadyBtn}").ToolTip(GetLang("重启"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("重启"), 0xE777)
        sidebarButton := leftBottom.Add("Button").Name("BtnHelp").Height(32).MinHeight(32).Margin("0,0,0,8").Style("{StaticResource RmtSidebarBtn}").ToolTip(GetLang("打开 RMT 使用文档"))
        this._AddSidebarButtonContent(sidebarButton, GetLang("文档"), 0xE8A5)
        ; 待应用提示：用主题次级文字色，避免暗色主题下 Accent 压底发暗。
        leftBottom.Add("TextBlock").Name("TxtSaveState").Text("").Visibility("Collapsed")
            .FontSize(10).Foreground("{DynamicResource TextSub}").Margin("0,0,0,4")
            .HorizontalAlignment("Center").TextAlignment("Center")
        saveGrid := leftBottom.Add("Grid").Height(36)
        sidebarButton := saveGrid.Add("Button").Name("BtnSave").Height(36).MinHeight(36).Margin("0")
            .FontWeight("SemiBold").Style("{StaticResource RmtPrimaryActionBtn}").ToolTip(GetLang("所有修改应用并保存后才生效") " (Ctrl+S)")
        this._AddSidebarButtonContent(sidebarButton, GetLang("应用并保存"), 0xE74E)
        saveGrid.Add("Ellipse").Name("SaveDirtyDot").Width(8).Height(8).Fill("{DynamicResource Accent}")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,4,4,0")
            .Visibility("Collapsed").IsHitTestVisible("False")

        ; ---- 右侧 TabControl ----
        right := main.Add("Grid").Grid_Row(1).Grid_Column(1).Margin("0,2,2,4")
        ; §10 显示页签：先按可见性过滤生成 _tabOrder（TableInfo 下标数组），页签位置 ↔ 表下标经 TabAdapter/OnTabChanged 映射
        this._tabOrder := []
        this._aiPanels := Map()    ; 已建出 AI 侧栏的页签（其余按需构建）
        ; 启动时选中可见的「宏」页签，缺失或隐藏时选中首个可见页签。
        initSel := 0
        for i, tableItem in MySoftData.TableInfo {
            if (IsTabVisible(tableItem))
                this._tabOrder.Push(i)
        }
        for pos, idx in this._tabOrder {
            if ((initialTab && idx == initialTab) || (!initialTab && MySoftData.TableInfo[idx].Symbol == "Normal")) {
                initSel := pos - 1
                break
            }
        }
        if (this._tabOrder.Length)
            MainSoftData.TableIndex := this._tabOrder[initSel + 1]
        tab := right.Add("TabControl").Name("TabControl").Style("{StaticResource RmtMainTabCtrl}").Background("{DynamicResource BgColor}").SelectedIndex(String(initSel))
        loop this._tabOrder.Length {
            pos := A_Index
            idx := this._tabOrder[pos]
            tableItem := MySoftData.TableInfo[idx]
            ; 静态页标题不受旧配置中保存的历史名称影响。
            ; Reward 曾保存为「赞助」，此处固定显示新名称「支持我们」。
            switch tableItem.Symbol {
                case "Normal": tabTitle := GetLang("宏")
                case "Setting": tabTitle := GetLang("设置")
                case "Reward": tabTitle := GetLang("支持我们")
                default: tabTitle := GetLang(tableItem.Name)
            }
            ; ToolTip 不能挂在 TabItem 上：WPF 会把整页内容区也当成提示热区，空白处悬停也会弹出「宏」。
            tabItem := tab.Add("TabItem").Header(tabTitle)
            this._AddTabIconTemplate(tabItem, "TabItem.Header", this._MainTabGlyph(tableItem.Symbol), tabTitle)
            ; 首个/末个页签打 Tag，模板按 Tag 适配圆角（首个左圆角、末个右圆角），末个同时隐藏分割线
            if (pos == 1)
                tabItem.Tag("first")
            else if (pos == this._tabOrder.Length)
                tabItem.Tag("last")
            ; 页签内容壳：轻描边圆角；内边距交给各页自己控，避免工具页等再叠一层变宽。
            bd := tabItem.Add("Border").BorderThickness("1").BorderBrush("{DynamicResource ControlBorder}")
                .CornerRadius("{DynamicResource CardRadius}").Margin("4,4,4,4").Padding("0")
                .Background("{DynamicResource BgColor}")
            bd.Apply({SnapsToDevicePixels: "True", UseLayoutRounding: "True", ClipToBounds: "False"})
            if (this._useVirtual.Has(idx)) {
                ; 宏/模块显示区：自适应剩余空间
                ; 分组面板位于列表左侧，搜索整合在面板内。
                vgOuter := bd.Add("Grid").Name("TabOuter_" idx)
                vgOuter.Cols("Auto", "*")
                this._BuildMacroGroupPanel(vgOuter, idx)
                vg := vgOuter.Add("Grid").Name("TabGrid_" idx).Grid_Column(1)
                vg.Margin(MainSoftData.ShowMacroGroups ? "14,0,0,0" : "0")
                vgOuter.Add("Button").Name("BtnMacroGroups_" idx).Grid_Column(1)
                    .HorizontalAlignment("Left").VerticalAlignment("Center").Panel_ZIndex(10)
                    .Style("{StaticResource RmtGroupRailBtn}").Margin("-2,0,0,0")
                    .Visibility(MainSoftData.ShowMacroGroups ? "Visible" : "Collapsed")
                    .Content(Chr(this._macroGroupsOpen ? 0xE76B : 0xE76C))
                    .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12).ToolTip(GetLang("分组管理"))
                vg.Cols("*", "Auto")
                ; UseLayoutRounding=False：整棵列表关闭布局取整，改由各卡片 SnapsToDevicePixels 画边。
                ; 取整会让行 Margin(2)/24px 控件在 125% DPI 下按累计偏移不同而 ±1px（展开/折叠/拖拽后
                ; 行距忽大忽小、侧边框断点、备注底边被吞）。关闭后位置为稳定小数，边框仍清晰。
                vg.Add("ListBox").Name("FoldList_" idx).Grid_Column(0).SelectionMode("Single").BorderThickness("0").Background("Transparent")
                    .ScrollViewer_HorizontalScrollBarVisibility("Disabled").HorizontalContentAlignment("Stretch")
                    .Tag(tableItem.Symbol)
                    .Margin("0").UseLayoutRounding("False").SnapsToDevicePixels("True").Panel_ZIndex(1)
                    .VirtualizingPanel_IsVirtualizing("True").VirtualizingPanel_VirtualizationMode("Standard")
                    .SetProp("VirtualizingPanel.ScrollUnit", "Pixel").SetProp("ScrollViewer.CanContentScroll", "True")
                    .VirtualizingPanel_CacheLength("0.25,0.5").VirtualizingPanel_CacheLengthUnit("Page")
                ; 吸顶折叠头 overlay（sticky header）：滚动时当前模块头钉在列表顶部。
                ; Stretch 与 ListBoxItem 一致；右侧 Margin 由 VirtualList 按滚动条可见性同步（避免比视口宽一截导致整行右偏）。
                sticky := vg.Add("ContentControl").Name("VLSticky_" idx).Grid_Column(0).VerticalAlignment("Top").HorizontalAlignment("Stretch")
                    .HorizontalContentAlignment("Stretch").VerticalContentAlignment("Stretch")
                    .Visibility("Collapsed").Margin("0").UseLayoutRounding("False").SnapsToDevicePixels("True").Panel_ZIndex(1)
                ; 模块头的上边距和圆角也要遮住下方滚动的行，右侧仍让出滚动条。
                sticky.Add("ContentControl.Template").Add("ControlTemplate").TargetType("ContentControl")
                    .Add("Border").Background("{DynamicResource BgColor}").SnapsToDevicePixels("True")
                    .Add("ContentPresenter").SetProp("ContentSource", "Content").HorizontalAlignment("Stretch")
                ; 收起时只保留展开按钮，首次展开按当前模式创建侧栏。
                if (this.aiAssistOpen && idx == MainSoftData.TableIndex) {
                    this._BuildAiAssistPanel(vg, idx)
                    this._aiPanels[idx] := true
                }
                vg.Add("Border").Name("AiDragShield_" idx).Grid_Column(0).Grid_ColumnSpan(2)
                    .Background("Transparent").Cursor("SizeWE").Visibility("Collapsed").Panel_ZIndex(20)
                ; 扩展钮叠在滚动条和扩展内容之上（表现 + 点击同一层）
                vg.Add("Button").Name("BtnAiPanel_" idx).Grid_Column(0).Grid_ColumnSpan(2)
                    .HorizontalAlignment("Right").VerticalAlignment("Center")
                    .Panel_ZIndex(10)
                    .Style("{StaticResource RmtAiRailBtn}").Margin(this._AiRailMargin())
                    .Content(Chr(this.aiAssistOpen ? 0xE76C : 0xE76B)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets").FontSize(12)
                    .ToolTip(GetLang("若小兔"))
            } else {
                ; 工具页内容已按固定工作台尺寸排版；保留滚轮滚动能力但不显示无意义的细窄滚动条。
                ; 设置页做成固定「设置中心」工作台：外层必须 Disabled（Disabled 才会把视口高度交给内容，
                ; Hidden 仍按无限高度测量），由内容区自带的 ScrollViewer 负责滚动，左侧导航因此保持固定。
                ; 其它说明类页签仍保持 Auto，避免长帮助内容无法发现滚动位置。
                isToolTab := tableItem.ID == "Tool"
                isSettingTab := tableItem.ID == "Setting"
                ; 工具页改用 Auto：Hidden 状态下 WPF 不把滚轮转成滚动，
                ; 内容是 Grid/Border/StackPanel 时只有 TextBox 能滚。
                ; 设置页仍用 Disabled —— 它由内容区自带的 ScrollViewer 负责滚动。
                sv := bd.Add("ScrollViewer").VerticalScrollBarVisibility(isSettingTab ? "Disabled" : "Auto").HorizontalScrollBarVisibility("Disabled")
                if (isSettingTab) {
                    ; 设置页由内容区自带 ScrollViewer 滚动，外层不再留上下边距，
                    ; 左侧导航的竖分割线因此能贴着页签内容框上下拉满。
                    bd.Padding("0,0,0,0")
                    sv.Add("Grid").Name("Panel_" idx).Margin("0,0,4,0")
                } else
                    ; 工具/帮助/支持我们/特别感谢共用这一套内容边距。
                    sv.Add("StackPanel").Name("Panel_" idx).Margin("8,6,8,10")
            }
        }

        ; ---- 组装窗口 ----
        ; 页签按窗口宽度自动换行。
        tabStyle := '<Style x:Key="RmtMainTabCtrl" TargetType="TabControl">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderThickness" Value="0"/>'
            . '<Setter Property="Padding" Value="0"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabControl"><Grid>'
            . '<Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>'
            ; 页签条整条声明为「可命中」，不当作窗口标题栏拖动区。
            ; 外层 Grid 是给引擎的行横线留位置：换行后每行补一条通栏线。
            . '<Border Grid.Row="0" Margin="4,0,2,0" CornerRadius="{DynamicResource ControlRadius}" BorderThickness="1" BorderBrush="{DynamicResource ControlBorder}" Padding="0" SnapsToDevicePixels="True" WindowChrome.IsHitTestVisibleInChrome="True">'
            . '<Grid><WrapPanel Orientation="Horizontal" IsItemsHost="True"/></Grid></Border>'
            . '<Border Grid.Row="1" Background="Transparent"><ContentPresenter ContentSource="SelectedContent"/></Border>'
            . '</Grid></ControlTemplate></Setter.Value></Setter></Style>'
        ; 继续=成功色，唤醒=警告色；底/边/悬停均走主题派生资源。
        stateBtnStyle := '<Style x:Key="StateBtnActive" TargetType="Button">'
            . '<Setter Property="Foreground" Value="{DynamicResource SuccessColor}"/>'
            . '<Setter Property="Background" Value="{DynamicResource SuccessBadgeBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource SuccessColor}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="10,0"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Border" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0"/>'
            . '</Border></ControlTemplate></Setter.Value></Setter>'
            . '<Style.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource SuccessHoverBg}"/><Setter Property="BorderBrush" Value="{DynamicResource SuccessColor}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{DynamicResource SuccessPressBg}"/><Setter Property="BorderBrush" Value="{DynamicResource SuccessColor}"/></Trigger>'
            . '</Style.Triggers></Style>'
            . '<Style x:Key="WakeBtnActive" TargetType="Button" BasedOn="{StaticResource StateBtnActive}"><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource WarnColor}"/>'
            . '<Setter Property="Background" Value="{DynamicResource WarnBadgeBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource WarnColor}"/>'
            . '<Style.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="{DynamicResource WarnHoverBg}"/><Setter Property="BorderBrush" Value="{DynamicResource WarnColor}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter Property="Background" Value="{DynamicResource WarnPressBg}"/><Setter Property="BorderBrush" Value="{DynamicResource WarnColor}"/></Trigger>'
            . '</Style.Triggers></Style>'
        ; 主窗口默认按钮：hover=MainButtonHoverBg，按下=MainButtonPressBg
        defaultBtnStyle := '<Style TargetType="Button">'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="{DynamicResource ControlBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="10,0"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>' this._RmtBtnInteractionTriggers("Bd") '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter>'
            . '</Style>'
        primaryActionBtnStyle := StrReplace(defaultBtnStyle, '<Style TargetType="Button">', '<Style x:Key="RmtPrimaryActionBtn" TargetType="Button">')
        primaryActionBtnStyle := StrReplace(primaryActionBtnStyle, "MainButtonHoverBg", "MainActionHoverBg")
        primaryActionBtnStyle := StrReplace(primaryActionBtnStyle, "MainButtonPressBg", "MainActionPressBg")
        ; 静态主操作描边：静止态也用 Accent，和侧栏普通按钮区分。
        primaryActionBtnStyle := StrReplace(primaryActionBtnStyle, 'BorderBrush" Value="{DynamicResource ControlBorder}"', 'BorderBrush" Value="{DynamicResource Accent}"')
        ; 侧栏操作按钮：透明底 + ControlBorder 描边成按钮框，悬停抬起并改 Accent 描边。
        sidebarBtnStyle := '<Style x:Key="RmtSidebarBtn" TargetType="Button">'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="8,0"/>'
            . '<Setter Property="HorizontalContentAlignment" Value="Center"/>'
            . '<Setter Property="VerticalContentAlignment" Value="Center"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}"' this._BorderSnap() '>'
            . '<ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" Margin="0"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>' this._RmtBtnInteractionTriggers("Bd") '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter>'
            . '</Style>'
        ; 终止按钮使用与删除按钮相同的淡红背景，文字沿用普通颜色。
        ; 悬停/按下由主题错误色与窗口底色混合，保持明显反馈。
        dangerBtnStyle := '<Style x:Key="RmtDangerBtn" TargetType="Button">'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/><Setter Property="Background" Value="{DynamicResource MainDeleteButtonBg}"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="10,0"/><Setter Property="HorizontalContentAlignment" Value="Center"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource ErrorColor}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainDangerPressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; 已应用但仍需重启：用警告色描边强调重启入口，不使用危险操作的错误色语义。
        restartReadyBtnStyle := '<Style x:Key="RmtRestartReadyBtn" TargetType="Button">'
            . '<Setter Property="Foreground" Value="{DynamicResource WarnBadgeText}"/><Setter Property="Background" Value="#18000000"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource WarnColor}"/><Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="10,0"/><Setter Property="HorizontalContentAlignment" Value="Center"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainWarnHoverBg}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainWarnPressBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
        ; 图标按钮：透明底 + 主题派生悬停色 / 按下色
        iconBtnStyle := '<Style x:Key="RmtIconBtn" TargetType="Button">'
            . '<Setter Property="Background" Value="Transparent"/>'
            . '<Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/>'
            . '<Setter Property="BorderThickness" Value="1"/>'
            . '<Setter Property="Padding" Value="0"/>'
            . '<Setter Property="MinWidth" Value="28"/>'
            . '<Setter Property="MinHeight" Value="28"/>'
            . '<Setter Property="Cursor" Value="Hand"/>'
            . '<Setter Property="FocusVisualStyle" Value="{DynamicResource GlobalFocusVisual}"/>'
            . '<Setter Property="Foreground" Value="{DynamicResource TextMain}"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">'
            . '<Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="{DynamicResource ControlRadius}" Padding="{TemplateBinding Padding}">'
            . '<ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>'
            . '</Border>'
            . '<ControlTemplate.Triggers>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '<Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonPressBg}"/><Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/></Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter>'
            . '</Style>'
        this._foldRowResources := iconBtnStyle . this._BuildFoldRowStyles()
        ; 主窗口页签样式（隐式 Style，只作用于本窗口）：
        ; - 高 34、字号 14，宽度随标题；放不下整行时才省略，页签间用垂直线分割
        ; - 每行底部横线由引擎按实际行宽补上，最后一行用页签条外框收口
        ; - 选中态：整块主题强调色低透明度背景（TabSelBg，各主题自动适配）+ 右上角 Accent 小圆点
        ; - 悬停：EditHoverBg，与按钮一致（TabItem 无 IsPressed，按下态无法用 Storyboard+DynamicResource，故仅做 hover）
        ; - 页签本身不切圆角，外框圆角由页签条承担；换行后首尾圆角会落在行中间
        tabItemStyle := '<Style TargetType="TabItem">'
            . '<Setter Property="Width" Value="Auto"/>'
            . '<Setter Property="MinWidth" Value="94"/>'
            . '<Setter Property="MinHeight" Value="34"/>'
            . '<Setter Property="HorizontalAlignment" Value="Left"/>'
            . '<Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabItem">'
            . '<Grid ClipToBounds="True">'
            . '<Border x:Name="Bd" Background="Transparent" BorderThickness="0" BorderBrush="Transparent" Padding="6,4" Cursor="Hand" CornerRadius="0">'
            . '<Grid>'
            . '<ContentPresenter ContentSource="Header" HorizontalAlignment="Stretch" VerticalAlignment="Center" TextElement.Foreground="{DynamicResource TextMain}" TextElement.FontSize="14" TextElement.FontWeight="SemiBold"/>'
            . '<Ellipse x:Name="SelDot" Width="6" Height="6" Fill="{DynamicResource Accent}" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-3,-1,-3" Visibility="Collapsed" IsHitTestVisible="False"/>'
            . '</Grid>'
            . '</Border>'
            . '<Rectangle x:Name="Divider" Width="1" Fill="{DynamicResource ControlBorder}" HorizontalAlignment="Right" VerticalAlignment="Stretch" Margin="0,4,0,4" IsHitTestVisible="False" SnapsToDevicePixels="True" RenderOptions.EdgeMode="Aliased"/>'
            . '</Grid>'
            . '<ControlTemplate.Triggers>'
            . '<MultiTrigger><MultiTrigger.Conditions>'
            . '<Condition Property="IsMouseOver" Value="True"/>'
            . '<Condition Property="IsSelected" Value="False"/>'
            . '</MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource MainButtonHoverBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</MultiTrigger>'
            . '<Trigger Property="IsSelected" Value="True">'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/>'
            . '<Setter TargetName="SelDot" Property="Visibility" Value="Visible"/>'
            . '</Trigger>'
            . '<MultiTrigger><MultiTrigger.Conditions>'
            . '<Condition Property="IsMouseOver" Value="True"/>'
            . '<Condition Property="IsSelected" Value="True"/>'
            . '</MultiTrigger.Conditions>'
            . '<Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/>'
            . '<Setter TargetName="Bd" Property="BorderBrush" Value="{DynamicResource Accent}"/>'
            . '</MultiTrigger>'
            . '<Trigger Property="Tag" Value="last">'
            . '<Setter TargetName="Divider" Property="Visibility" Value="Collapsed"/>'
            . '</Trigger>'
            . '</ControlTemplate.Triggers>'
            . '</ControlTemplate></Setter.Value></Setter>'
            . '</Style>'
        ; 页签选中背景默认占位（主题应用时由 ApplyWinThemeToXaml 用 Accent 低透明度覆盖）
        tabSelBgRes := '<SolidColorBrush x:Key="MainChromeHoverBg" Color="#FFCED8E5"/><SolidColorBrush x:Key="MainChromePressBg" Color="#FFB5C7DC"/>'
            . '<SolidColorBrush x:Key="TabSelBg" Color="#80FFFFFF"/>'
            . '<SolidColorBrush x:Key="BtnPressBg" Color="#400078D7"/>'
            . '<SolidColorBrush x:Key="ActionPressBg" Color="#FF106EBE"/>'
            . '<SolidColorBrush x:Key="ListAltBg" Color="#40000000"/>'
            . '<SolidColorBrush x:Key="ListRowAltBg" Color="#FF2A2A2A"/>'
            . '<SolidColorBrush x:Key="ListRowForbidBg" Color="#FFF0E6DC"/>'
            . '<SolidColorBrush x:Key="FoldHeaderBg" Color="#FF333333"/>'
            . '<SolidColorBrush x:Key="FoldAltBg" Color="#FF3A3A3A"/>'
            ; 主界面主要轮廓描边（按钮/页签/模块）：比 InputStroke 更深，随主题由 ApplyWinThemeToXaml 覆盖
            . '<SolidColorBrush x:Key="OutlineStroke" Color="#FF999999"/>'
            . '<sys:Double x:Key="AiChatFontSize">' XAMLHost.ChatBodyFontSize() '</sys:Double>'
            . '<sys:Double x:Key="AiChatFontSizeSmall">' XAMLHost.ChatSmallFontSize() '</sys:Double>'
        this._foldFieldW := 200
        this._foldFrontW := this._foldFieldW + 80
        this._foldKindW := 130     ; 模块头「类型」下拉宽度
        resStr := chromeFlat . chromeClose . tabStyle . tabItemStyle . tabSelBgRes . stateBtnStyle . defaultBtnStyle . primaryActionBtnStyle . sidebarBtnStyle . dangerBtnStyle . restartReadyBtnStyle . this._foldRowResources . this._BuildVListTemplates()
        ; 按需注入 AI 侧栏时作为解析上下文的资源副本（见 _EnsureAiPanel）。
        ; 剔除画刷/字号标量：这些键在 Window.Resources 里已被主题与字体设置覆盖，
        ; 包装 Grid 若带着这里的静态默认值，会遮蔽主题值（注入面板配色退回未主题化的旧色）
        this._resInjectStr := RegExReplace(resStr, '<SolidColorBrush\b[^>]*/>', "")
        this._resInjectStr := RegExReplace(this._resInjectStr, '<sys:Double x:Key="[^"]+">[^<]*</sys:Double>', "")
        ; 菜单属于附加功能：构建失败只记日志，绝不能让主窗建不出来
        try this._BuildMacroListContextMenus(main)
        catch as e
            XamlUiDiag("build macro ctx menus failed: " e.Message " @" e.Line, "MainWin", RMT_LV_ERROR)
        appStr := main.ToString()
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        if (!this.aiAssistOpen)
            tmp := StrReplace(tmp, "<Window ", '<Window Tag="SidePanelClosed" ', , , 1)
        tmp := StrReplace(tmp, "%resources%", resStr . RmtTaskbarIdentity.Resources()
            . '<sys:Boolean x:Key="RmtMainFirstFrame">True</sys:Boolean>')
        this.ui := XAMLHost(StrReplace(tmp, "%app%", appStr), "", "")
        ; 设置页稍后注入，建窗时先登记滑块，确保 ValueChanged 已带数值。
        for spec in MainWin.SettingSliders {
            this.ui.Track(spec[2])
            this.ui.Track(spec[3])
        }
        for name in ["EditNetPort", "EditTranslateTimeout"]
            this.ui.Track(name)
        ; 首次填充含数百条属性，同步提交需等引擎逐条设完（实测 344ms），
        ; 期间主线程阻塞、窗口无法绘制。改为批量异步投递，不等回执。
        this.ui.asyncUpdate := true
        ; 首帧即定死保存位置：模板 CenterScreen 会让 WPF 强制居中并覆盖后续 WinMove → 先默认位置闪一帧。
        ; 改 Manual + 注入 Left/Top/Width/Height（AHK 逻辑坐标 = WPF DIP，125% DPI 下物理 132,126 已实测吻合，无单位错位）。
        ; LastWinPos 无效时用居中默认。最大化不写进首帧 XAML：
        ; 与点击最大化同一条引擎路径（PrepareMaximizedLayoutConstraints），见 OnWindowLoad。
        if (!IsSet(windowPos))
            windowPos := GetLastWinPos()
        if (!maximized)
            maximized := WasLastWinMaximized()
        this._restoreMaximized := maximized
        startLoc := 'WindowStartupLocation="CenterScreen"'
        ; 主界面默认尺寸按屏幕等比缩放：1920×1080 参考 1400×787。
        ; 更宽的屏幕（横向富余）按高度缩放、更高的屏幕（纵向富余）按宽度缩放，
        ; 即缩放系数 = min(屏幕宽/1920, 屏幕高/1080)；用 DIP 屏幕尺寸计算，物理像素随 DPI 正确。
        dpiScale := A_ScreenDPI / 96.0
        size := GetMainWindowDefaultSize()
        wh := 'Width="' Round(size[1] / dpiScale) '" Height="' Round(size[2] / dpiScale) '"'
        if (windowPos.Length) {
            ; AHK 进程 DPI aware，WinGetPos/LastWinPos 是物理像素；XAML 注入按 DIP 解释，须换算（实测 125% 屏偏右下 26px）
            ; ponytail: 用 A_ScreenDPI 单值；跨屏不同 DPI 时可能偏差，待真机多屏再按 per-monitor 换算
            scale := A_ScreenDPI / 96.0
            x := Round(windowPos[1] / scale), y := Round(windowPos[2] / scale), w := Round(windowPos[3] / scale), h := Round(windowPos[4] / scale)
            startLoc := 'WindowStartupLocation="Manual" Left="' x '" Top="' y '"'
            wh := 'Width="' w '" Height="' h '"'
        }
        ; 在 XAML 创建 HWND 前加载图标，任务栏首次登记时即使用 RMT 图标。
        iconAttr := RmtTaskbarIdentity.IconAttribute()
        ; 先填内容再显示：引擎等待初始化和首帧绘制完成，避免主题/列表刷入时抖动
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' title '"' iconAttr ' ' wh '')
        ; 注意：这里故意不写 WindowState="Maximized"。首帧 Maximized 会绕开引擎的
        ; PrepareMaximizedLayoutConstraints，表现为铺满但底边白边/图标仍是□，拖一下才变回小窗。
        this.ui.xaml := StrReplace(this.ui.xaml, 'WindowStartupLocation="CenterScreen"', startLoc)
        ; Viewbox 或窗口非客户区露出的边缘也使用主题底色，避免透明背景呈黑色。
        winEnd := InStr(this.ui.xaml, ">")
        head := StrReplace(SubStr(this.ui.xaml, 1, winEnd), 'Background="Transparent"', 'Background="{DynamicResource BgColor}"')
        this.ui.xaml := head SubStr(this.ui.xaml, winEnd + 1)
        ; 关掉 chrome 的缩放带：那 4 DIP 是非客户区，贴边控件会收不到鼠标。
        ; 四角，以及左、右、底边由引擎在 WM_NCHITTEST 里直接回缩放码。上边仍是标题栏。
        this.ui.xaml := StrReplace(this.ui.xaml, 'ResizeBorderThickness="4"', 'ResizeBorderThickness="0"')

        ; ---- 壳级事件（初始 XAML 内，经 eventBindings 绑定） ----
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("Window", "MainWindowReady", ObjBindMethod(this, "_AfterReveal", this.ui))
        ; 拖动/缩放后防抖写入 LastWinPos，避免只依赖退出路径（崩溃/强杀时也能留下最近几何）
        if (!this.HasOwnProp("_saveWinPosTimer"))
            this._saveWinPosTimer := ObjBindMethod(this, "_SaveWinPosDebounced")
        this.ui.OnEvent("Window", "SizeChanged", ObjBindMethod(this, "OnWindowGeometryChanged"))
        this.ui.OnEvent("Window", "LocationChanged", ObjBindMethod(this, "OnWindowGeometryChanged"))
        this.ui.OnEvent("Window", "PreviewMouseMove", ObjBindMethod(this, "OnAiSplitMove"))
        this.ui.OnEvent("Window", "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnAiSplitEnd"))
        this.ui.OnEvent("BtnWinClose", "Click", ObjBindMethod(this, "OnCloseClick"))
        this.ui.OnEvent("BtnPin", "Click", OnToolAlwaysOnTop)
        this.ui.OnEvent("BtnMinimize", "Click", ObjBindMethod(this, "OnMinimizeClick"))
        ; 最大化交给引擎 ToggleMaximized / HTMAXBUTTON（与恢复最大化同路径），不再 AHK 双绑。
        this.ui.OnEvent("TabControl", "SelectionChanged", ObjBindMethod(this, "OnTabChanged"))
        this.ui.OnEvent("BtnConfig", "Click", (*) => SettingMgrGui.ShowGui())
        this.ui.OnEvent("BtnSuspend", "Click", OnSuspendHotkey)
        this.ui.OnEvent("BtnSuspendActive", "Click", OnSuspendHotkey)
        this.ui.OnEvent("BtnPause", "Click", OnPauseHotKey)
        this.ui.OnEvent("BtnPauseActive", "Click", OnPauseHotKey)
        this.ui.OnEvent("BtnToggleHotkeyHint", "Click", ObjBindMethod(this, "OnToggleHotkeyHint"))
        for t in this._useVirtual {
            ; 这两个控件不属于侧栏，页签骨架里一直在：扩展开关与拖拽遮罩
            this.ui.OnEvent("BtnAiPanel_" t, "Click", ObjBindMethod(this, "OnToggleAiPanel"))
            this.ui.OnEvent("AiDragShield_" t, "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnAiSplitEnd"))
            this._BindMacroGroupPanel(t)
            ; 宏列表筛选框：输入即筛，Esc 由 KeyDown 单独处理
            this.ui.OnEvent("MacroSearch_" t, "TextChanged", ObjBindMethod(this, "OnMacroSearchChanged", t))
            this.ui.OnEvent("MacroSearch_" t, "PreviewKeyDown:Escape", ObjBindMethod(this, "OnMacroSearchClear", t))
            this.ui.OnEvent("MacroSearchClear_" t, "Click", ObjBindMethod(this, "OnMacroSearchClear", t))
            ; 侧栏内的控件只有建出来的页签才有，绑定跟着建（见 _EnsureAiPanel）
            if (this._aiPanels.Has(t))
                this._BindAiPanel(t)
        }
        this.ui.OnEvent("GlobalSearchBar", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnGlobalSearchBarDown"))
        this.ui.OnEvent("GlobalSearch", "TextChanged", ObjBindMethod(this, "OnGlobalSearchChanged"))
        this.ui.OnEvent("GlobalSearch", "GotKeyboardFocus", ObjBindMethod(this, "OnGlobalSearchFocus"))
        this.ui.OnEvent("GlobalSearch", "GotFocus", ObjBindMethod(this, "OnGlobalSearchFocus"))
        this.ui.OnEvent("GlobalSearch", "LostKeyboardFocus", ObjBindMethod(this, "OnGlobalSearchBlur"))
        this.ui.OnEvent("GlobalSearch", "LostFocus", ObjBindMethod(this, "OnGlobalSearchBlur"))
        this.ui.OnEvent("Window", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnGlobalSearchPointerDown"))
        this.ui.OnEvent("Window", "PreviewMouseLeftButtonUp", ObjBindMethod(this, "OnGlobalSearchPointerUp"))
        this.ui.OnEvent("GlobalSearch", "PreviewKeyDown:Escape", ObjBindMethod(this, "OnGlobalSearchKey", "Escape"))
        this.ui.OnEvent("GlobalSearch", "PreviewKeyDown:Return", ObjBindMethod(this, "OnGlobalSearchKey", "Return"))
        this.ui.OnEvent("GlobalSearch", "PreviewKeyDown:Down", ObjBindMethod(this, "OnGlobalSearchKey", "Down"))
        this.ui.OnEvent("GlobalSearch", "PreviewKeyDown:Up", ObjBindMethod(this, "OnGlobalSearchKey", "Up"))
        this.ui.OnEvent("GlobalSearchClear", "Click", ObjBindMethod(this, "OnGlobalSearchClear"))
        this.ui.OnEvent("GlobalSearchList", "PreviewMouseLeftButtonDown", ObjBindMethod(this, "OnGlobalSearchPick"))
        this.ui.OnEvent("Window", "Deactivated", ObjBindMethod(this, "OnGlobalSearchDeactivated"))
        this.ui.OnEvent("BtnKill", "Click", OnKillAllMacro)
        ; 未保存的改动用 BtnReload（会被置灰）；拦住误触并说明原因，而不是直接重启。
        this.ui.OnEvent("BtnReload", "Click", ObjBindMethod(this, "_OnReloadClick"))
        this.ui.OnEvent("BtnReloadReady", "Click", MenuReload)
        this.ui.OnEvent("BtnHelp", "Click", (*) => OnOpenRmtDoc())
        this.ui.OnEvent("BtnSave", "Click", OnSaveSetting.Bind(true))
        try this._BindMacroListContextMenus()
        catch as e
            XamlUiDiag("bind macro ctx menus failed: " e.Message " @" e.Line, "MainWin", RMT_LV_ERROR)
        for name in ["StatusPeripheral", "StatusPet"]
            this.ui.OnEvent(name, "Click", OnOverlayClick)
        for name in ["StatusYoloMonitor", "StatusVariableMonitor", "StatusMacroMonitor"] {
            this.ui.OnEvent(name, "Checked", OnMonitorCheckChanged)
            this.ui.OnEvent(name, "Unchecked", OnMonitorCheckChanged)
        }
        this.ui.OnEvent("StatusDownloads", "Click", ObjBindMethod(this, "_OpenStatusDownloads"))
        this.ui.OnEvent("StatusNotifications", "Click", ObjBindMethod(this, "_OpenStatusNotifications"))
        this.ui.OnEvent("StatusPopMask", "MouseLeftButtonUp", ObjBindMethod(this, "_CloseStatusPop"))
        this.ui.OnEvent("StatusPopClose", "Click", ObjBindMethod(this, "_CloseStatusPop"))
        this.ui.OnEvent("StatusPopAction", "Click", ObjBindMethod(this, "_StatusPopAction"))
        ; 底栏指标上的悬停与点击不在这里绑：引擎自己接管容器事件（StatusBarHost.cs），
        ; 省掉「事件回 AHK → SetTimer 转回引擎」这一圈

        ; 拖动分割条或逻辑树时再按需开启窗口级鼠标回传。
        this.ui.SetWindowMouseMove(false)
        this._vl := this.HasOwnProp("listFactory") ? this.listFactory.Call(this.ui) : VirtualListHost(this.ui)
        this.LoadLeftBarValues()
        this._startHidden := MainSoftData.HasProp("IsMinStart") && MainSoftData.IsMinStart
        this.ui._startHidden := this._startHidden
        ; ===== 先填充内容（Show 前入队，LoadedHwnd 时一次刷入），填充完再显示，避免空壳闪烁 =====
        try {
            this.PopulateAll()
        } catch as e {
            XamlUiDiag("PopulateAll 异常: " e.Message " @ " e.File ":" e.Line "`n" e.Stack, "MainWin", RMT_LV_ERROR)
        }
        ; 主题资源在 Show 之前入队（与弹窗同一套做法）：首帧就能拿到 BgColor/TextMain，
        ; 不必等 Loaded 之后再刷，避免窗口先露一帧无背景色。
        try ApplyXamlTheme(this.ui, MainSoftData.Theme)
        ; 建窗同样异步：XAML 114KB，同步 SendMessage 需等 daemon 出队处理（实测 244ms）。
        ; 改走共享内存 + PostMessage 后立即返回，句柄等待不变，主线程不再被占用。
        ; 失败时自动回退同步路径。
        this.ui.asyncCreate := true
        this.ui.Show()

    }

    ; 首帧显示后再启动依赖句柄的服务。
    _AfterHwndReady() {
        SetTimer(ObjBindMethod(this, "_StartStatusBar"), -1000)
        XamlUiDiag("MainWin hwnd=" this.ui.wpfHwnd, "MainWin")
        this._BindGlobalSearchHotkey()
        if (this.ui.wpfHwnd)
            this._saveHotkeys := WinHotkey.Register(["$^s"], ObjBindMethod(MacroEditGui, "SaveHotkey", this), this.ui.wpfHwnd)
        ; AI 输入框的 OLE 拖放目标需多个页签各两次同步 IPC（实测 350ms）。
        ; 此时首屏已可见，不必阻塞主线程，推迟到窗口出现后执行。
        try SetTimer(ObjBindMethod(this, "_EnableAiInputFileDrop"), -120)
        if (this.aiAssistOpen && this.sidePanelMode == "AI助手")
            SetTimer(ObjBindMethod(this, "_EnsureAiSeeded", MainSoftData.TableIndex), -1)
    }

    ; AI 输入框：启用文件拖放（EnableDropTarget 含 DragOver，OnEvent Drop  alone 不够）
    _EnableAiInputFileDrop() {
        if (!IsObject(this.ui))
            return
        ; 每次 EnableDropTarget 都要在引擎侧建立 OLE 拖放目标，多个页签累计 350ms。
        ; 合并为一批异步投递，主线程不再等待；拖放目标延迟数十毫秒生效，无感知。
        batch := []
        for t in this._aiPanels {
            batch.Push({ ControlName: "AiWrap_" t, PropertyName: "FitChatInput", Value: String(t) })
            batch.Push({ ControlName: "AiInput_" t, PropertyName: "EnableDropTarget", Value: "RmtAiFile" })
            batch.Push({ ControlName: "AiInputHost_" t, PropertyName: "EnableDropTarget", Value: "RmtAiFile" })
        }
        if (!batch.Length)
            return
        if (this.ui.HasProp("asyncUpdate") && this.ui.asyncUpdate && this.ui.BatchUpdateAsync(batch))
            return
        for item in batch
            try this.ui.Update(item.ControlName, item.PropertyName, item.Value)
    }

    PopulateAll() {
        this._tabBuilders := Map(
            GetTableIndexByID("Tool"), "BuildToolTab",
            GetTableIndexByID("Setting"), "BuildSettingTab",
            GetTableIndexByID("Help"), "BuildHelpTab",
            GetTableIndexByID("Reward"), "BuildRewardTab",
            GetTableIndexByID("Thank"), "BuildThankTab")
        this._builtTabs := Map()
        ; 鼠标采集依赖工具页控件，其他可见页等首帧显示后逐个创建。
        if (MainSoftData.IsToolCheck)
            this._EnsureTabBuilt(GetTableIndexByID("Tool"))
        this._renderedTabs := Map()
        cur := MainSoftData.TableIndex
        this._EnsureTabBuilt(cur)
        this._RenderTabOnce(cur)
        if (cur == GetTableIndexByID("Setting"))
            this._QueueSettingOptions(this._settingPageId, true)
        ; 启动不默认选中第一条宏，等用户点选
        ; AI 预置对话改为首次打开侧栏/切到 AI 时惰性注入，避免启动与首展卡顿
    }

    _RenderTabOnce(idx) {
        if (this._renderedTabs.Has(idx))
            return
        this._renderedTabs[idx] := true
        try this.ui.RunEditorRefresh(ObjBindMethod(this, "RenderTab"), MySoftData.TableInfo[idx])
        catch as e {
            this._renderedTabs.Delete(idx)
            throw e
        }
    }

    _PauseTabPreload() {
        if (this.HasOwnProp("_tabPreload"))
            SetTimer(this.DeleteProp("_tabPreload"), 0)
    }

    _QueueTabPreload(delay := 80) {
        if (this.closed || !this._revealDone || this.HasOwnProp("_tabPreload"))
            return
        this._tabPreload := ObjBindMethod(this, "_PreloadNextTab", this.ui)
        SetTimer(this._tabPreload, -delay)
    }

    ; 主菜单和设置子页共用一个定时器。只填充内容，不改变选中项或触发切页操作。
    _PreloadNextTab(ui) {
        if (this.closed || this.ui != ui)
            return
        this.DeleteProp("_tabPreload")
        ; 切页、分组拖放等前台更新尚未落地时，延后建页，避免同步查询阻塞。
        if (this._preloadBusy || ui.Collecting() || ui.HasPendingAsyncUpdates()) {
            this._QueueTabPreload()
            return
        }
        this._preloadBusy := true
        try {
            settings := this._pendingSettings.Count && !this._settingSearchActive
            if (settings && MainSoftData.TableIndex == GetTableIndexByID("Setting"))
                this._PreloadSettingPage()
            else if (!this._builtTabs.Has(GetTableIndexByID("Tool")))
                this._EnsureTabBuilt(GetTableIndexByID("Tool"))
            else if (this._pendingFluentPicker && MainSoftData.TableIndex == GetTableIndexByID("Tool"))
                this._LoadToolPicker()
            else {
                for idx in this._tabOrder {
                    if (this._renderedTabs.Has(idx))
                        continue
                    ; Ollama 探测只在用户主动进入设置时启动。
                    if (MySoftData.TableInfo[idx].Symbol == "Setting" && MainSoftData.AiProvider == "ollama")
                        continue
                    this._EnsureTabBuilt(idx)
                    if (this.closed || this.ui != ui)
                        return
                    this._RenderTabOnce(idx)
                    this._QueueTabPreload(48)
                    return
                }
                if (settings)
                    this._PreloadSettingPage()
                else if (this._pendingFluentPicker)
                    this._LoadToolPicker()
                else
                    return
            }
            this._QueueTabPreload(48)
        } catch as e {
            XamlUiDiag("主菜单预加载异常: " e.Message " @ " e.Line, "MainWin", RMT_LV_ERROR)
        } finally {
            if (this.ui == ui)
                this._preloadBusy := false
        }
    }

    ; 按需构建页签内容（幂等）。未登记构建函数的页签（普通宏表）直接跳过。
    _EnsureTabBuilt(idx) {
        if (!this.HasOwnProp("_builtTabs") || !IsObject(this._builtTabs))
            this._builtTabs := Map()
        if (this._builtTabs.Has(idx))
            return
        this._builtTabs[idx] := true
        if (!this.HasOwnProp("_tabBuilders") || !IsObject(this._tabBuilders) || !this._tabBuilders.Has(idx))
            return
        fn := this._tabBuilders[idx]
        ; 动态建页时把控件、布局和初始状态合并投递，避免逐条刷新露出中间布局。
        try this.ui.RunEditorRefresh(ObjBindMethod(this, fn))
        catch as e
            XamlUiDiag(fn " 异常: " e.Message " @ " e.File ":" e.Line, "MainWin", RMT_LV_ERROR)
    }

    ; 主题字号预览及 VL_INIT 重建虚拟行后补刷字号
    RefreshWindowFonts(change := 0) {
        if (!IsObject(this.ui) || this.ui.IsFontScaleSkipped())
            return
        try {
            fs := XAMLHost.GetThemeFontSize()
            this.ui.Update("Window", "ApplyFonts", XAMLHost.BuildApplyFontsPayload(change, fs))
            XAMLHost.SyncChatFontResources(this.ui)
            ; 字号变了行高也跟着变，输入框的最大高度要按新行高重算
            this._aiRowH := Map()
            for t in this._useVirtual
                this._FitAiInput(t)
        } catch as e {
            try RMTLogDiag("主界面", "刷新字体后适配 AI 输入框失败: " e.Message)
        }
    }

    OnWindowLoad(state, ctrl, event) {
        RevealStartupTray()
        RmtLogMainWindow("收到主窗句柄")
        ; 引擎要等本回调（以及其它 LoadedHwnd 回调）全部返回后才发 InitialUpdateComplete 揭盖。
        ; 最大化必须在揭盖前、且走与点击最大化相同的 Update("WindowState","Maximized")，
        ; 才能进 PrepareMaximizedLayoutConstraints / WM_GETMINMAXINFO。
        this._winPosReadyAt := A_TickCount + 1200  ; 首帧布局抖动期内不写 LastWinPos
        ; 揭盖前同步套几何：异步 Update 可能晚于 InitialUpdateComplete，会再现白边。
        wasAsync := this.ui.asyncUpdate
        this.ui.asyncUpdate := false
        try {
            if (this.HasOwnProp("_restoreMaximized") && this._restoreMaximized)
                this.ui.Update("Window", "WindowState", "Maximized")
            else if (this.ui.wpfHwnd)
                ApplyLastWinPos(this.ui.wpfHwnd)
        }
        this.ui.asyncUpdate := wasAsync
        ; 兼容未回传 MainWindowReady 的旧引擎。
        if (!this._revealDone)
            SetTimer(ObjBindMethod(this, "_AfterReveal", this.ui), -1500)
    }

    _AfterReveal(ui, args*) {
        if (this.closed || this.ui != ui || this._revealDone || !ui.wpfHwnd)
            return
        ; 定时兜底时补发初值完成通知。已揭盖的引擎会忽略重复通知。
        if (!args.Length)
            try ui.Update("Window", "InitialUpdateComplete", "")
        if (this.closed || this.ui != ui || this._revealDone)
            return
        this._revealDone := true
        RmtLogMainWindow(args.Length ? "首帧就绪" : "补发首帧完成通知")
        this._QueueTabPreload(300)
        try {
            this._AfterHwndReady()
            ; 几何已在 LoadedHwnd（揭盖前）套好；这里只按最终视口重测列表。
            t := MainSoftData.TableIndex
            if (t >= 1 && IsObject(this._vl))
                this._vl.Relayout(t)
        } catch as e {
            XamlUiDiag("MainWin OnWindowLoad err: " e.Message, "MainWin", RMT_LV_ERROR)
        }
    }

    OnWindowGeometryChanged(*) {
        if (this.closed || !IsObject(this.ui) || !this.ui.wpfHwnd)
            return
        if (this.HasOwnProp("_winPosReadyAt") && A_TickCount < this._winPosReadyAt)
            return
        SetTimer(this._saveWinPosTimer, -250)
    }

    _SaveWinPosDebounced(*) {
        if (this.closed)
            return
        if (this.HasOwnProp("_winPosReadyAt") && A_TickCount < this._winPosReadyAt)
            return
        try SaveCurWinPos()
    }

    _UnbindWindowHotkeys() {
        this._UnbindGlobalSearchHotkey()
        if this.HasOwnProp("_saveHotkeys")
            WinHotkey.UnregisterAll(this.DeleteProp("_saveHotkeys"))
    }

    OnWindowClosing(state, ctrl, event) {
        this._PauseTabPreload()
        try SaveCurWinPos(true)
        this._UnbindWindowHotkeys()
        this._StopStatusBar()
        this.HideSideDebugTools()
        this._AiVoiceClose()
        this._AiPersistAllTabs()
        SetTimer(this.aiHistoryTick, 0)
        this._aiHistoryJobs.Clear()
        this._aiWindows.Clear()
        this._aiPagesByName.Clear()
        this._aiCopyAllText.Clear()
        this._aiUserExpanded.Clear()
        this.closed := true
        OnGuiClose()
        this.ui := ""
    }

    OnCloseClick(state, ctrl, event) {
        ; 关闭 = 隐藏到托盘，不销毁窗口。有未应用的设置时先问一句，
        ; 否则用户以为改动静默生效、或以为已经退出程序。
        if (this.HasOwnProp("_settingDirty") && IsObject(this._settingDirty) && this._settingDirty.Count > 0) {
            pending := this._settingDirty.Count
            choice := RmtDialog.Choose(
                Format(GetLang("还有 {1} 项设置未应用，关闭窗口后仍会保留。"), pending)
                , GetLang("关闭到托盘")
                , [GetLang("应用并保存后关闭"), GetLang("最小化到托盘"), GetLang("取消")]
                , this.ui.wpfHwnd, 0, 2)
            if (choice == 0 || choice == 3)
                return
            if (choice == 1 && !OnSaveSetting(true))
                return
        }
        ; 首次关闭给一次提示，之后不再打扰（记在配置里）。
        ; 用软件自己的 Toast，不用 TrayTip——后者会弹 Windows 通知横幅，与界面风格割裂。
        ; 必须在 WinHide 之前发起：Toast 会把自己挂到「当前前台窗口」下，
        ; 若等窗口藏完再弹，owner 指向一个已隐藏的窗口，提示就跟着看不见了。
        if (!MainSoftData.HasOwnProp("TrayTipShown") || !MainSoftData.TrayTipShown) {
            try Toast.Show(GetLang("已最小化到托盘，双击图标可恢复窗口。"))
            try MainSoftData.TrayTipShown := true
            try CfgWrite("1", SettingFile, SettingSection, "TrayTipShown")
        }
        ; 先藏窗再做清理：_AiPersistAllTabs 每个页签都要整库读 + 整库写，历史多时是几百毫秒级，
        ; 放在 WinHide 之前就等于让窗口挂在那儿等。
        CancelMainWindowShow(this.ui)
        try WinHide(this.ui.wpfHwnd)
        RmtLogMainWindow("关闭到托盘")
        this._AiVoiceStop()
        this._AiPersistAllTabs()
        ; 收到托盘仍可用浮窗调试，真正销毁窗口时由 OnWindowClosing 清理。
        OnGuiClose()
    }

    OnMinimizeClick(state, ctrl, event) {
        CancelMainWindowShow(this.ui)
        try this.ui.Update("Window", "WindowState", "Minimized")
    }

    ; §11 页签底部 + 按钮：新增模块到列表末尾
    OnTabAddFoldBtnClick(tableItem, state, ctrl, event) {
        OnItemAddFoldBtnClick(tableItem, tableItem.Folds.Length, "")
    }

    OnTabChanged(state, ctrl, event) {
        ; 页签索引随事件快照发送，不能在回调中再次同步 Query：
        ; 展开模块/生成下拉项时事件可能打断尚未返回的查询。
        if (!(state is Map) || !state.Has("TabControl") || !IsInteger(state["TabControl"]))
            return
        sel := Integer(state["TabControl"]) + 1
        if (sel < 1 || !this.HasOwnProp("_tabOrder") || sel > this._tabOrder.Length)
            return
        ; §10 页签位置 → TableInfo 下标（隐藏页签后位置与下标不再 1:1）
        idx := (this.HasOwnProp("_tabOrder") && IsObject(this._tabOrder) && sel >= 1 && sel <= this._tabOrder.Length)
            ? this._tabOrder[sel] : sel
        ; TabControl 初始选择与子控件 SelectionChanged 可能在 PopulateAll 尚未创建惰性渲染状态时冒泡。
        ; 此时不应切换页签；待 PopulateAll 完成并建立 _renderedTabs 后再响应后续事件。
        if (!this.HasOwnProp("_renderedTabs") || !IsObject(this._renderedTabs))
            return
        ; ComboBox.SelectionChanged 会冒泡到 TabControl；同页再入不重渲，避免切页/生成行时抖动
        if (idx == MainSoftData.TableIndex && this.HasOwnProp("_renderedTabs") && this._renderedTabs.Has(idx))
            return
        FeedbackDiagnostics.Record("切换主界面-" FeedbackDiagnostics.TableLabel(MySoftData.TableInfo[idx]) "页签")
        this.HideSideDebugTools()
        MainSoftData.TableIndex := idx
        ; 用户主动切页优先于尚未执行的预加载。
        this._PauseTabPreload()
        this._EnsureTabBuilt(idx)
        if (this.aiAssistOpen && this._useVirtual.Has(idx))
            this._EnsureAiPanel(idx)
        try MainSoftData.TabCtrl._value := idx
        OnTabValueChanged()
        firstRender := !this._renderedTabs.Has(idx)
        this._RenderTabOnce(idx)
        if (idx == GetTableIndexByID("Setting"))
            this._QueueSettingOptions(this._settingPageId, true)
        if (MySoftData.TableInfo[idx].Symbol == "Thank")
            this.ApplyThankSponsors()
        this._QueueTabPreload(150)
        nav := this._pendingMacroNav
        this._pendingMacroNav := ""
        if (IsObject(nav) && nav.tab == idx && nav.idx >= 1) {
            this.SelectSideTreeItem(idx, nav.idx)
        } else if (!firstRender) {
            ; 首次渲染已由 VirtualListHost.Init 同步侧栏。
            this.RefreshSideTree(idx)
        }
        if (this.aiAssistOpen) {
            this._EnsureAiSeeded(idx)
        }
    }

    _MainTabGlyph(symbol) {
        static glyphs := Map("Normal", 0xE768, "String", 0xE8D2, "Gesture", 0xE7C9,
            "Menu", 0xEB05, "UI", 0xE8A7, "Voice", 0xE720, "Timing", 0xE917,
            "SubMacro", 0xE768, "Replace", 0xE8AB, "Network", 0xE774,
            "Tool", 0xE90F, "Setting", 0xE713, "Help", 0xE736,
            "Reward", 0xE8D4, "Thank", 0xE734)
        return glyphs.Get(symbol, 0xE8A5)
    }

    ; 保留 Header/Content 的原始文字，图标只负责显示，不影响页签读取和事件。
    ; 短标题整组居中；超长时图标靠左，文字在右端省略。
    ; tip 只挂在标题文字上，避免 TabItem 整页内容区空白悬停也弹出提示。
    _AddTabIconTemplate(control, property, glyph, tip := "") {
        label := control.Add(property "Template").Add("DataTemplate").Add("DockPanel")
            .LastChildFill("True").HorizontalAlignment("Center")
        label.Add("TextBlock").DockPanel_Dock("Left").Text(Chr(glyph))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(14).FontWeight("Normal").Margin("0,0,5,0").VerticalAlignment("Center")
        title := label.Add("TextBlock").SetMarkup("Text", "{Binding}")
            .FontSize(14).FontWeight("SemiBold").VerticalAlignment("Center")
            .TextWrapping("NoWrap").TextTrimming("CharacterEllipsis")
        if (tip != "")
            title.ToolTip(tip)
    }

    ; ============================================================
    ; 宏列表触发键列右键菜单
    ; 跟随软件主题的 WPF ContextMenu，不用系统原生菜单（原生菜单配色割裂）。
    ; 宿主 Border 零尺寸且折叠，只作为 ContextMenu 的挂载点。
    ; ============================================================
    _BuildMacroListContextMenus(host) {
        menuFs := String(XAMLHost.PopupFontSizeDeclared())
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"

        tkHost := host.Add("Border").Name("TriggerKeyCMHost").Grid_Row(1).Grid_Column(0)
            .Width("0").Height("0").Visibility("Collapsed")
        tkCm := tkHost.Add("Border.ContextMenu").Add("ContextMenu").Name("TriggerKeyCM")
            .MinWidth("150").Placement("MousePoint").FontSize(menuFs).FontFamily(ff)
            .Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
        tkCm.Add("MenuItem").Name("TriggerKeyMIVoice").Header(GetLang("语音触发"))
        tkCm.Add("MenuItem").Name("TriggerKeyMICustom").Header(GetLang("自定义触发串"))
    }

    _BindMacroListContextMenus() {
        this._Bind("TriggerKeyMIVoice", "Click", this._OnTriggerKeyPicked.Bind(this, "Voice"))
        this._Bind("TriggerKeyMICustom", "Click", this._OnTriggerKeyPicked.Bind(this, "Custom"))
    }

    ; 打开触发键列右键菜单。按条目情况隐藏无关项，避免弹出空菜单。
    OpenTriggerKeyMenu(tableItem, index) {
        if (!IsObject(this.ui) || this.closed)
            return
        item := tableItem.Items[index]
        if (!item)
            return
        showVoice := !IsLegacyTriggerSymbol(tableItem.Symbol)
        showCustom := GetMacroTriggerSymbol(tableItem, item) == "Normal"
        if (!showVoice && !showCustom)
            return
        this._triggerKeyCtx := {tableItem: tableItem, index: index}
        this.ui.Update("TriggerKeyMIVoice", "Visibility", showVoice ? "Visible" : "Collapsed")
        this.ui.Update("TriggerKeyMICustom", "Visibility", showCustom ? "Visible" : "Collapsed")
        this._SyncMainCtxMenuFont("TriggerKeyCM")
        try this.ui.Update("TriggerKeyCM", "IsOpen", "True")
    }

    _OnTriggerKeyPicked(which, *) {
        ctx := this.HasOwnProp("_triggerKeyCtx") ? this._triggerKeyCtx : ""
        this._triggerKeyCtx := ""
        if (!IsObject(ctx))
            return
        ; 菜单回调仍压在引擎事件里，弹编辑窗口必须离开回调
        if (which == "Voice")
            SetTimer(OnItemVoiceTriggerSetting.Bind(ctx.tableItem, ctx.index), -50)
        else
            SetTimer(OnItemCustomEditTriggerStrInput.Bind(ctx.tableItem, ctx.index), -50)
    }

    ; 弹层跑在 Viewbox 之外，字号要按 PopupFontSize 单独同步
    _SyncMainCtxMenuFont(menuName) {
        fs := XAMLHost.PopupFontSize()
        ff := (MainSoftData.HasProp("FontType") && MainSoftData.FontType != "") ? MainSoftData.FontType : "微软雅黑"
        oldSkip := this.ui.HasProp("skipFontScale") ? this.ui.skipFontScale : false
        this.ui.skipFontScale := true
        try {
            try this.ui.Update(menuName, "FontSize", String(fs))
            try this.ui.Update(menuName, "FontFamily", ff)
        } finally {
            this.ui.skipFontScale := oldSkip
        }
    }

    _BuildGlobalStateBadge(parent) {
        badge := parent.Add("Border").Name("GlobalStateBadge").Visibility("Collapsed")
            .WindowChrome_IsHitTestVisibleInChrome("True")
            .Background("{DynamicResource WarnBadgeBg}").BorderBrush("{DynamicResource WarnColor}")
            .BorderThickness("1").CornerRadius("4").Padding("7,2").Margin("10,0,0,0").VerticalAlignment("Center")
        content := badge.Add("StackPanel").Orientation("Horizontal")
        content.Add("TextBlock").Name("GlobalStateGlyph").Tag("RmtTitleStatus").FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource WarnBadgeText}").FontSize(12).Margin("0,0,5,0").VerticalAlignment("Center")
        content.Add("TextBlock").Name("TxtGlobalState").Tag("RmtTitleStatus").Foreground("{DynamicResource WarnBadgeText}")
            .FontSize(12).VerticalAlignment("Center")
    }

    RefreshGlobalState() {
        if (!IsObject(this.ui) || this.closed)
            return
        state := GetMacroUiState()
        sleeping := state == "sleep"
        paused := state == "pause"
        label := sleeping ? GetLang("休眠中") : (paused ? GetLang("暂停中") : "")
        tip := sleeping ? GetLang("点击左侧唤醒")
            : (paused ? GetLang("点击左侧继续执行宏") : "")
        titleIcon := RmtPaths.ImageSource(GetMacroUiIconPath(state))
        try this.ui.BatchUpdate([
            {ControlName: "TitleIcon", PropertyName: "Source", Value: titleIcon},
            {ControlName: "BtnKill", PropertyName: "IsEnabled", Value: sleeping ? "False" : "True"},
            {ControlName: "BtnKill", PropertyName: "Opacity", Value: sleeping ? "0.35" : "1"},
            {ControlName: "TxtKillKey", PropertyName: "Opacity", Value: sleeping ? "0.35" : "0.6"},
            {ControlName: "BtnKill", PropertyName: "Cursor", Value: sleeping ? "Arrow" : "Hand"},
            {ControlName: "BtnPause", PropertyName: "IsEnabled", Value: sleeping ? "False" : "True"},
            {ControlName: "BtnPause", PropertyName: "Opacity", Value: sleeping ? "0.35" : "1"},
            {ControlName: "TxtPauseKey", PropertyName: "Opacity", Value: sleeping ? "0.35" : "0.6"},
            {ControlName: "BtnPause", PropertyName: "Cursor", Value: sleeping ? "Arrow" : "Hand"},
            {ControlName: "BtnPauseActive", PropertyName: "IsEnabled", Value: sleeping ? "False" : "True"},
            {ControlName: "BtnPauseActive", PropertyName: "Opacity", Value: sleeping ? "0.35" : "1"},
            {ControlName: "BtnPauseActive", PropertyName: "Cursor", Value: sleeping ? "Arrow" : "Hand"},
            {ControlName: "GlobalStateBadge", PropertyName: "Visibility", Value: (sleeping || paused) ? "Visible" : "Collapsed"},
            {ControlName: "GlobalStateBadge", PropertyName: "ToolTip", Value: tip},
            {ControlName: "GlobalStateBadge", PropertyName: "BorderBrush", Value: sleeping ? "#FF8A8A8A" : "{DynamicResource WarnColor}"},
            {ControlName: "GlobalStateBadge", PropertyName: "Background", Value: sleeping ? "#18808080" : "{DynamicResource WarnBadgeBg}"},
            {ControlName: "GlobalStateGlyph", PropertyName: "Foreground", Value: sleeping ? "{DynamicResource TextSub}" : "{DynamicResource WarnBadgeText}"},
            {ControlName: "TxtGlobalState", PropertyName: "Foreground", Value: sleeping ? "{DynamicResource TextSub}" : "{DynamicResource WarnBadgeText}"},
            {ControlName: "GlobalStateGlyph", PropertyName: "Text", Value: Chr(sleeping ? 0xE708 : 0xE769)},
            {ControlName: "TxtGlobalState", PropertyName: "Text", Value: label}
        ])
    }

    _AddSidebarButtonContent(button, label, glyph) {
        ; 短标签整组居中；长标签在按钮宽度内省略，图标不再跟着缩小。
        row := button.Add("DockPanel").LastChildFill("True")
        row.Add("TextBlock").DockPanel_Dock("Left").Text(Chr(glyph))
            .FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(14).Margin("0,0,8,0").VerticalAlignment("Center")
        row.Add("TextBlock").Text(label).VerticalAlignment("Center")
            .TextWrapping("NoWrap").TextTrimming("CharacterEllipsis")
    }

    LoadLeftBarValues() {
        curName := MySoftData.CurSettingName == "RMT默认配置" ? GetLang("RMT默认配置") : MySoftData.CurSettingName
        this.ui.Update("TxtCurSetting", "Text", curName)
        this.ui.Update("TxtCurSetting", "ToolTip", curName)
        ; 休眠/暂停按钮按状态切换恢复入口；BindUtil 通过 UIControls.*Toggle.Value 写入状态。
        UIControls.SuspendToggle := StateBtnAdapter("BtnSuspend", "SuspendActiveGrid", this.ui)
        UIControls.PauseToggle := StateBtnAdapter("BtnPause", "PauseActiveGrid", this.ui)
        UIControls.SuspendToggle.Value := MainSoftData.IsSuspend
        UIControls.PauseToggle.Value := MainSoftData.IsPause
        this.RefreshGlobalState()
        this._RefreshRestartRequiredState()
    }

    ; 全局操作右侧展开按钮：切换休眠/暂停/终止所有宏的快捷键提示显隐（默认显示）
    OnToggleHotkeyHint(state, ctrl, event) {
        if (!this.HasOwnProp("_showHotkeyHint"))
            this._showHotkeyHint := true
        this._showHotkeyHint := !this._showHotkeyHint
        vis := this._showHotkeyHint ? "Visible" : "Collapsed"
        this.ui.BatchUpdate([
            {ControlName: "TxtSuspendKey", PropertyName: "Visibility", Value: vis},
            {ControlName: "TxtPauseKey", PropertyName: "Visibility", Value: vis},
            {ControlName: "TxtKillKey", PropertyName: "Visibility", Value: vis},
            {ControlName: "BtnToggleHotkeyHint", PropertyName: "Content", Value: this._showHotkeyHint ? Chr(0xE70D) : Chr(0xE76C)}
        ])
    }
#Include MainWindow\StatusBar.ahk
#Include MainWindow\SidePanelLayout.ahk
#Include MainWindow\SideMacroEditor.ahk
#Include MainWindow\AiConversationView.ahk
#Include MainWindow\AiMessageMarkup.ahk
#Include MainWindow\AiInput.ahk
#Include MainWindow\AiRequests.ahk
#Include MainWindow\AiSessions.ahk
#Include MainWindow\MacroListLayout.ahk
#Include MainWindow\MacroSearch.ahk
#Include MainWindow\GlobalSearch.ahk
#Include MainWindow\MacroGroups.ahk
#Include MainWindow\MacroListRows.ahk
#Include MainWindow\MacroListTemplates.ahk
#Include MainWindow\ToolsPage.ahk
#Include MainWindow\FluentPicker.ahk
#Include MainWindow\SettingsPage.ahk
#Include MainWindow\SettingsActions.ahk
#Include MainWindow\HelpPage.ahk
#Include MainWindow\SupportPage.ahk
#Include MainWindow\ThanksPage.ahk
}

global MyMainWin := MainWin()
#Include *i ..\Gui\GettingStartedGui.ahk
#Include MainWindow\CustomPanelActions.ahk
