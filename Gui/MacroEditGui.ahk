#Requires AutoHotkey v2.0
; 本文件由主程序引入。单独打开时先加载同一套依赖，避免编辑器里的全局名被当成未赋值局部变量。
global RMT_VERSION := "1.3F11"
#Include ..\Main\Shared\Paths.ahk
#Include ..\Main\AssetUtil.ahk
#Include ..\Main\GlobalUtil.ahk
#Include ..\Main\MainGlobalUtil.ahk
#Include ..\Main\SelfCheck.ahk
#Include ..\Main\Keyboard\KeyboardRawInput.ahk
#Include ..\Main\Keyboard\KeyboardSlotManager.ahk
#Include IntervalGui.ahk
#Include KeyGui.ahk
#Include JoyPickerHook.ahk
#Include JoyGui.ahk
#Include MouseMoveGui.ahk
#Include SearchProGui.ahk
#Include SearchComboGui.ahk
#Include ScreenShotGui.ahk
#Include RunGui.ahk
#Include CompareGui.ahk
#Include MMProGui.ahk
#Include OutputGui.ahk
#Include PromptGui.ahk
#Include VariableGui.ahk
#Include SubMacroGui.ahk
#Include OperationGui.ahk
#Include ExVariableGui.ahk
#Include RMTCMDGui.ahk
#Include LoopGui.ahk
#Include CompareProGui.ahk
#Include CompareProEditItemGui.ahk
#Include TextOpsGui.ahk
#Include ArrayGui.ahk
#Include InputGui.ahk
#Include FileIOGui.ahk
#Include WindowManageGui.ahk
#include KeyCheckGui.ahk
#Include JoyCheckGui.ahk
#Include CommentGui.ahk
#Include BlockCommentGui.ahk
#Include FlowControlGui.ahk
#Include ..\Plugins\JumpArrow\JumpArrowOverlay.ahk
#Include HttpRequestGui.ahk
#Include BrowserGui.ahk
#Include ClassifierCommandGui.ahk
#Include YoloGui.ahk
#Include TranslateGui.ahk
#Include ProcessManageGui.ahk
#Include MacroEditModel.ahk

class MacroEditGui {
    ; MacroEditor 下的类内 #Include 共用编辑器实例及树状态。
    static Hotkeys := ["f5", "f6", "delete"]
#Include MacroEditor\DebugShortcuts.ahk
#Include MacroEditor\CodeMinimap.ahk
#Include MacroEditor\Timeline\TimelineHost.ahk
#Include MacroEditor\Timeline\TimelineParser.ahk
#Include MacroEditor\Timeline\TimelineScopes.ahk
#Include MacroEditor\Timeline\TimelineTransfer.ahk
#Include MacroEditor\Timeline\TimelineBatch.ahk
#Include MacroEditor\Timeline\TimelineClipboard.ahk
#Include MacroEditor\Timeline\TimelineActions.ahk
#Include MacroEditor\Timeline\TimelineSignals.ahk
#Include MacroEditor\Timeline\TimelineSignalEdit.ahk
#Include MacroEditor\Timeline\TimelineTools.ahk
#Include MacroEditor\Timeline\TimelinePlan.ahk
#Include MacroEditor\Timeline\TimelineCommit.ahk

    __new(reuseShared := false) {
        this.ParentTile := ""
        this.ui := ""                     ; XAMLHost 实例
        this._debugToolbar := ""
        this._minimapVisible := true
        this._tlVisible := false
        this._tlRevision := 0
        this._tlJob := ""
        this._tlEarly := ""
        this._tlModel := ""
        this._tlBusy := false
        this._debugDriving := false
        this._tlAuto := Map()
        this._closed := true
        this._dragEnabled := false        ; 原生 OnMessage 拖拽保持禁用（拖拽由引擎内实现）
        ; 命中测试/坐标换算都要查引擎，而鼠标事件回调本身运行在「引擎发给 AHK 的 send 消息」里，
        ; 在里面同步发 MQUERY 拿不到应答。所以凡是需要查引擎的动作都转伪线程（-1 / -20）。
        this._extDragGui := ""            ; 左侧指令拖进树：被拖的 gui 实例
        this._rightClickCoord := ""
        this._rightDownHit := ""          ; 右键按下时引擎带回的命中行 Tag
        this._hkIds := []
        this._topOn := false
        this._title := ""
        this._suppressModeChange := false      ; 构建/初始化时忽略编辑模式 SelectionChanged，避免空树先刷再重载闪烁
        this.Gui := ""                         ; 打开时置为 facade（兼容外部 .Gui.Hwnd / .Title / .Hide），关闭时复位为空
        this.GuiMenu := ""
        this.DebugItemID := 0
        this.CurrentItemID := 0
        this.DebugStack := []                  ; 调试步入调用栈（纯瞬态，不落盘、不入快照）
        this._bpStr := ""                      ; 当前断点串缓存（InitTreeView 重建后按此重放标记）
        this.OnBpChanged := ""                 ; 断点写回回调（宿主设置；无持久化宿主时为空）
        ; F3：断点菜单门控。默认 false = 隐藏「断点」右键项（fail-safe，宁可无入口也不要静默丢失）。
        ; 仅当宿主已接线持久化落盘时才置 true：主编辑器（ItemMacroEditors）设置；
        ; 侧栏逻辑树的断点菜单独立建在 MainWindowXaml，不受此开关影响。
        this._bpAllowed := false
        this.ShowSaveBtn := false
        this.SureFocusCon := ""
        this.isContextEdit := false
        this.RecordToggleCon := ""
        this.EditModeCon := ""
        this._feedbackEditMode := 1
        this._appliedEditMode := 1              ; 已受理的模式，拦截下拉框延迟事件重复切换
        this.SubMacroEditGui := ""
        this.SubMacroGraphGui := ""
        this.CompareProEditItemGui := ""
        this.OwnerHwnd := ""
        this.WindowBindingContext := ""
        ; 侧栏宿主：控件名可覆盖；_sideMode 时不建独立窗口，变更经 OnMacroChanged 写回
        this.treeName := "MacroTree"
        this.insertLineName := "DragInsertLine"
        this.dragGhostName := "DragGhost"
        this.dragGhostTxtName := "DragGhostTxt"
        this.dragGhostImgName := "DragGhostImg"
        this.ctxMenuName := "TreeCtxMenu"
        this.branchCtxMenuName := "BranchCtxMenu"
        this.blankCtxMenuName := "TreeBlankCtxMenu"
        this.menuEditName := "MenuEditCmd"
        this.menuSkipName := "MenuSkipCmd"
        this.menuDebugName := "MenuDebugCmd"
        this.menuBpName := "MenuBpCmd"
        this.menuCopyName := "MenuCopyCmd"
        this.menuSharedCopyName := "MenuSharedCopyCmd"
        this.menuPasteName := "MenuPasteCmd"
        this.menuDeleteName := "MenuDeleteCmd"
        this.menuBranchDeleteName := "MenuBranchDelete"
        this.menuBlankPasteName := "MenuBlankPasteCmd"
        this.menuInsertNextPrefix := "MenuInsertNext_"
        this.menuInsertFavName := "MenuInsertFavCmd"
        this.menuInsertFavEmptyName := "MenuInsertFavEmpty"
        this.menuInsertFavPrefix := "MenuInsertFav_"
        this.menuBlankInsertPrefix := "MenuBlankInsert_"
        this.menuBlankInsertFavEmptyName := "MenuBlankInsertFavEmpty"
        this.menuBlankInsertFavPrefix := "MenuBlankInsertFav_"
        this.menuInsertPrefix := "MenuInsert_"  ; 兼容旧绑定
        this.menuBranchAddPrefix := "MenuBranchAdd_"
        this._sideMode := false
        this._sideBound := false
        this.OnMacroChanged := ""
        this._sideActive := true           ; 侧栏实例：当前页签是否前台（热键门控）
        this._pendingSideNotify := false
        ; _dirty 用于标题栏的未保存提示。
        this._dirty := false
        this._cleanSnapshot := ""          ; 最近一次「干净」的文本模式内容，用于判脏
        ; 调试启动确认：未开始调试时 F5 会真实执行宏，首次需确认一次
        this._debugStartConfirmed := false
        this._pendingDebugStart := ""
        this._debugStartTimer := ObjBindMethod(this, "_ConfirmDebugStart")
        ; 清空确认：稳定绑定对象 + 排队标志（SetTimer 关闭要靠同一引用）
        this._pendingClear := false
        this._clearConfirmTimer := ObjBindMethod(this, "_RunClearConfirm")

        this.SureBtnAction := ""
        this.SaveBtnAction := ""
        this.SubGuiMap := map()
        this.MacroTreeViewCon := ""
        this.MacroEditTextCon := ""
        this.CmdEditType := 1  ;1添加指令 2修改当前指令 3向上插入指令 4 向下插入指令
        this.CurItemID := ""  ;当前操作itemID
        this.LastItemID := "" ;最后的itemID
        this.OpenedSubGuis := []        ; 多开时额外创建的子指令编辑器实例
        this.RecordMacroCon := ""
        this.DefaultFocusCon := ""
        ; §1 撤销/重做：快照栈（根宏串 + 树上全部命令 Data 深快照）
        this._textHistoryHead := ""
        this._undoStack := []
        this._redoStack := []
        this._undoBatch := 0             ; >0 时 _PushUndo 静默（内部批量组合操作只记一次）
        ; §13 左侧指令面板：按类型分类 + 收藏星标 + 分类展开状态（持久化到 TOML）
        this.CmdCategory := [
            {name: "键鼠/手柄", icon: Chr(0xE765), cmds: ["按键", "手柄", "移动", "鼠标", "按键检测", "手柄检测"]},
            {name: "图像/搜索", icon: Chr(0xE721), cmds: ["搜索", "搜索Combo", "YOLO", "抓图"]},
            {name: "输入/输出", icon: Chr(0xE8A1), cmds: ["输入", "输出", "提示"]},
            {name: "变量/数据", icon: Chr(0xE8EF), cmds: ["变量", "变量提取", "运算", "数组", "文本处理"]},
            {name: "流程", icon: Chr(0xE8FD), cmds: ["间隔", "等待", "循环", "如果", "如果Pro", "流程控制"]},
            {name: "进程/窗口", icon: Chr(0xE737), cmds: ["进程管理", "窗口信息", "窗口操作", "控件信息", "控件操作"]},
            {name: "调控", icon: Chr(0xE713), cmds: ["宏操作", "RMT指令", "运行"]},
            {name: "标注", icon: Chr(0xE712), cmds: ["注释", "区块注释"]},
            {name: "扩展", icon: Chr(0xEA86), cmds: ["Excel", "浏览器", "文件读写", "AI判断", "网络请求", "翻译"]}
        ]
        this._favSet := Map()            ; 收藏指令名（中文）→ true
        this._catExpand := Map()         ; 分类名（中文）→ true（展开）
        this._favOpen := true            ; 收藏分组展开
        this._allExpanded := true        ; 工具栏「缩放」：全部展开 / 全部折叠
        this._ctxFavProp := ""           ; 指令行右键收藏的当前 propName
        this.SubMacroLastIndex := 0
        this.DragSourceMap := Map()
        this._dragCancelledAt := 0     ; 拖拽结束时刻：用它吞掉随后补发的那次 Click
        ; 多選複製：使用 TreeView Check 狀態作為多選標記
        this.MultiSelectItems := Map()
        this.MultiSelectAnchor := 0
        this._lbtnHandler := ObjBindMethod(this, "_OnLButtonDown")
        this._notifyHandler := ObjBindMethod(this, "_OnNotify")

        this.InitCommandConfigs()
        this.InitSubGuiConfigs()
        if (reuseShared && IsSet(MyMacroGui) && IsObject(MyMacroGui) && MyMacroGui != this) {
            this.SubGuiMap := MyMacroGui.SubGuiMap
            for config in this.SubGuiConfig {
                if (ObjHasOwnProp(MyMacroGui, config.propName))
                    this.%config.propName% := MyMacroGui.%config.propName%
            }
        } else
            this.InitSubGui()
    }
#Include MacroEditor\CommandCatalog.ahk

    ShowGui(CommandStr, ShowSaveBtn, windowBindingContext := "") {
        global MySoftData
        ; XAML 窗口不支持隐藏复用：已打开的实例先关掉再重建
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        this._TLResetPaths()
        this.WindowBindingContext := windowBindingContext
        ; 主题/快捷键同款：内容在 _BuildAndShow 里 Show 前填充（入队），LoadedHwnd 时一次刷入
        this._topOn := false
        this._BuildAndShow(CommandStr, ShowSaveBtn)
        if (this._closed || !IsObject(this.ui))
            return

        ; 注册快捷键热键（仅编辑器前台时拦截，失焦时按键透传给其他程序；关闭时注销）
        MacroDebugHotkeys.Attach(this)

        ; 注册拖拽消息监听（先注销再注册，避免重复打开时叠多个处理器）
        OnMessage(0x0201, this._lbtnHandler, 0)
        OnMessage(0x0201, this._lbtnHandler)
        OnMessage(0x004E, this._notifyHandler)  ; WM_NOTIFY：TreeView 多選高亮

        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try {
                SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
            }
        }

        this._BindRecordToggle()
        ; 初始菜单和按钮已随首包发送。仅真实窗口被系统置顶时需要修正。
        if this.Hwnd() && (DllCall("user32\GetWindowLongW", "Ptr", this.Hwnd(), "Int", -20, "UInt") & 0x8) {
            this._topOn := true
            try this.ToolMenu.Check(GetLang("窗口置顶"))
            this._SyncFoldToggle("BtnTopMost", true)
        }
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }
#Include MacroEditor\SidePanel.ahk
#Include MacroEditor\CommandMenus.ahk
#Include MacroEditor\CommandPalette.ahk
#Include MacroEditor\WindowLayout.ahk

    ; §8 帮助按钮：打开指令手册（后续可精确跳转到对应指令章节）
    OnCmdHelpClick(state, ctrl, event) {
        OnOpenRmtDoc("#指令手册")
    }

    ; 独立窗口每次重新建树。关闭后保留适配器给收尾回调，释放它引用的大宏和历史。
    _ReleaseEditorData() {
        TreeTargetPreview.Stop(this)
        if this._sideMode || !IsObject(this.MacroTreeViewCon)
            return
        tree := this.MacroTreeViewCon
        tree._ReleaseBranches()
        tree.nodes := Map(), tree.roots := []
        this._undoStack := [], this._redoStack := []
        this._treeExport := "", this._cleanSnapshot := "", this._textHistoryHead := ""
    }

    _CloseEditorWindow(id,state,ctrl,event) {
        ; 主动关窗已由 _CloseWindow 负责清理。释放长树期间可能收到异步 Closing，
        ; 此时不能再次清空正在析构的节点数组。
        if !this._closed && IsObject(this.ui) && this.ui.id==id
            this.OnWindowClosing(state,ctrl,event)
    }

    OnWindowClosing(state, ctrl, event) {
        this._closed := true
        this._StopTimeline()
        ItemMacroEditors.Release(this)
        MacroDebugHotkeys.Detach(this)
        OnMessage(0x0201, this._lbtnHandler, 0)
        OnMessage(0x004E, this._notifyHandler, 0)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this._DragEndReset()
        if (IsObject(this.MacroTreeViewCon))
            this.MacroTreeViewCon._suppressRender := false
        ToolTip()
        if (IsObject(this._debugToolbar))
            this._debugToolbar.Hide()
        this._debugToolbar := ""
        this._minimapJob := ""
        this._ReleaseEditorData()
        this.ui := ""
        this.Gui := ""
    }

    _HasMacroChanges() {
        ; 快速关闭时，文本框的最后一次 TextChanged 可能仍在队列中。
        return this._dirty || (this.EditModeCon.Value == 2 && this.MacroEditTextCon.Value != this._cleanSnapshot)
    }

    OnCancelClick(state, ctrl, event) {
        if !this._sideMode && this._HasMacroChanges() {
            if this.HasOwnProp("_itemKey") && IsObject(this._tlOwner)
                ItemMacroEditors.Stage(this)
            else if IsObject(this.SureBtnAction) && !this.ApplyMacro()
                return
        }
        this._CloseWindow()
    }

    ; 文本模式打字记脏。这里用「与上次干净快照比对」而不是抑制标志：
    ; InitMacroText / 模式切换 / 撤销重放都会程序化写值，抑制标志要靠定时器消抖才能覆盖，
    ; 比对快照则天然正确——写回的内容等于快照就不算改动。
    _OnMacroTextChanged(state, ctrl, event) {
        if (this._dirty || this.EditModeCon.Value != 2 || !IsObject(this.MacroEditTextCon))
            return
        if (this.MacroEditTextCon.Value == this._cleanSnapshot)
            return
        this._SetDirty(true)
    }

    ; 脏标记 + 标题徽标。标题文字模板在 _BuildAndShow 里存进 _title。
    _SetDirty(dirty) {
        d := !!dirty
        if (this.HasOwnProp("_dirty") && this._dirty == d)
            return
        this._dirty := d
        if (!IsObject(this.ui) || this._sideMode)
            return
        title := this.HasOwnProp("_title") ? this._title : ""
        if (title == "")
            return
        dispTitle := title
        try dispTitle := CmdEditorDisplayTitle(title)
        if (d)
            dispTitle := GetLang("未保存") " (Ctrl+S) · " dispTitle
        try this.ui.Update("MacroEditorTitle", "Text", dispTitle)
    }

    _CloseWindow() {
        ItemMacroEditors.Release(this)
        this._StopTimeline()
        this._minimapJob := ""
        this._closed := true
        if (IsObject(this._debugToolbar))
            this._debugToolbar.Hide()
        this._debugToolbar := ""
        this._DragEndReset()
        MacroDebugHotkeys.Detach(this)
        OnMessage(0x0201, this._lbtnHandler, 0)
        OnMessage(0x004E, this._notifyHandler, 0)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        if (IsObject(this.MacroTreeViewCon))
            this.MacroTreeViewCon._suppressRender := false
        ; V4：调试进行中关窗 = 终止调试。只清 hook.active 不够——ContinueRun/StepOut 的
        ; 同步循环仍在逐条真实执行指令（键鼠仍在动）。Kill 停真实执行 + 复位全部调试态。
        KillSingleTableMacro(MySoftData.SpecialTableItem)
        this.ResetDebugState()
        ; 关窗时清全局调试钩子 active 标志：DebugHook 是全局对象、不随窗口销毁清零；
        ; 若在 DoDebugStep 激活(active:=true) 与复位之间进程被杀/异常退出，会残留 active=true →
        ; 之后真实触发宏时 TryInterceptDebugBranch 误拦截、静默跳过分支体。_CloseDebugHook 仅清标志，安全。
        this._CloseDebugHook()
        this._dirty := false
        ToolTip()
        this._debugToolbar := ""
        this._ReleaseEditorData()
        this.ui := ""
        this.Gui := ""
    }

    _HideWindow() {
        this._StopTimeline()
        if (IsObject(this._debugToolbar))
            this._debugToolbar.Hide()
        if (IsObject(this.ui))
            this.ui.Update("Window", "Close", "")
    }

    InitGuiMenu() {
        ; 菜单已在 _BuildAndShow 中以 XAML 构建；这里只按窗口可见状态同步初始勾选
        if (this.ToolMenu == "")
            return
        try {
            if (MyVarListenGui.Gui != "" && MyVarListenGui.Gui.Hwnd) {
                style := WinGetStyle("ahk_id " MyVarListenGui.Gui.Hwnd)
                if (style & 0x10000000)  ; 0x10000000 = WS_VISIBLE
                    this.ToolMenu.Check(GetLang("变量监视"))
            }
        }
        try {
            if (MyCMDTipGui.Gui != "" && MyCMDTipGui.Gui.Hwnd) {
                style := WinGetStyle("ahk_id " MyCMDTipGui.Gui.Hwnd)
                if (style & 0x10000000)  ; 0x10000000 = WS_VISIBLE
                    this.ToolMenu.Check(GetLang("宏监视器"))
            }
        }
        this._SyncFoldToggle("BtnTopMost", this._topOn)
    }

    Init(MacroStr, ShowSaveBtn) {
        this.ShowSaveBtn := ShowSaveBtn
        this.SubMacroLastIndex := 0
        this._treeExport := ""
        ; 打开新宏：清空上一份宏的撤销/重做栈
        this._textHistoryHead := ""
        this._undoStack := []
        this._redoStack := []
        this._undoBatch := 0
        ; 新节点默认展开，首帧直接渲染最终状态，避免先折叠再重建整棵树。
        this._allExpanded := true
        if !this._OpenPlainTree(MacroStr) {
            MacroStr := GetLangMacro(MacroStr, 1)
            this.InitTreeView(MacroStr)
        }
        draft := this.HasOwnProp("_itemKey") && IsObject(this._tlOwner) ? ItemMacroEditors.drafts.Get(this._tlOwner,"") : ""
        if IsObject(draft) {
            this._tlHooks := draft.hooks
            if draft.HasOwnProp("targets")
                this._tlTargetEdits := draft.targets
        }
        this._TLRestoreSplits(IsObject(draft) ? draft.view : "")
        ; 首次打开默认显示逻辑树。进入文本模式时再按当前树生成正文，避免首包重复发送整份宏。
        if this.EditModeCon.Value==2
            this.InitMacroText(MacroStr)
        else
            this._cleanSnapshot := ""

        this.ClearMultiSelection()
        this.CurItemID := 0
        this._SetDirty(IsObject(draft))
        this.MacroTreeViewCon.Focus()
        if (IsObject(this.MacroTreeViewCon) && this.MacroTreeViewCon.HasMethod("Unselect"))
            this.MacroTreeViewCon.Unselect()
    }

    _LastRootItem() {
        last := 0
        if (!IsObject(this.MacroTreeViewCon))
            return 0
        cur := this.MacroTreeViewCon.GetNext(0)
        while (cur) {
            last := cur
            cur := this.MacroTreeViewCon.GetNext(cur)
        }
        return last
    }

    Backspace() {
        if (this.EditModeCon.Value == 1) {
            last := this._LastRootItem()
            if (!last)
                return
            this._PushUndo(true, true)
            this.ResetDebugState()
            this._DeleteSingleCmd(last)
            return
        }
        snap := this._PushUndo(false)
        MacroStr := IsObject(snap) ? snap.root : this.GetMacroStr()
        cmdArr := SplitMacro(MacroStr)
        if (cmdArr.Length > 0)
            cmdArr.Pop()
        MacroStr := GetMacroStrByCmdArr(cmdArr)

        ; 保留滚动位置（#3）：改前抓首行，改后滚回
        firstVisible := IsObject(this.ui) ? this.ui.Query("MacroText>FirstVisibleLine") : ""
        this.InitMacroText(MacroStr)
        if (firstVisible != "" && IsObject(this.ui))
            this.ui.Update("MacroText", "ScrollToLine", firstVisible)
        else
            this.MacroEditTextCon.ScrollToEnd()
    }

    ClearStr() {
        ; 清空是整条宏的破坏性操作，且按钮紧邻「删除末尾」，必须先确认。
        ; 确认框不能在 Click 回调里同步开（会嵌套死锁），延后一拍再弹。
        this._pendingClear := true
        SetTimer(this._clearConfirmTimer, -1)
    }

    _RunClearConfirm() {
        if (!this._pendingClear)
            return
        this._pendingClear := false
        if (this._closed || !IsObject(this.ui))
            return
        ; 空树不再问，避免无意义打扰。
        hasContent := false
        if (this.EditModeCon.Value == 1)
            hasContent := this.MacroTreeViewCon.GetNext(0) != 0
        else
            hasContent := Trim(this.MacroEditTextCon.Value) != ""
        if (hasContent) {
            if (!RmtDialog.Confirm(GetLang("确定清空整条宏吗？清空后可用 Ctrl+Z 撤销。"), GetLang("清空指令")))
                return
        }
        if (!hasContent)
            return
        this._PushUndo(true, true)
        this.ResetDebugState()
        this.ClearMultiSelection()
        this.CurItemID := this.LastItemID := 0
        this._treeExport := ""
        this.MacroTreeViewCon.Delete()
        if (IsObject(this.MacroEditTextCon))
            this.MacroEditTextCon.Value := ""
        this._NotifyMacroChanged()
        ; T4：清空全部命令后树上已无任何标记 → 重采集(得 "") 剪掉所有残留断点签名
        if (this._bpAllowed)
            this._NotifyBpChanged()
    }

    OnChangeEditMode(state, ctrl, event) {
        ; 打开构建期：SelectedIndex 初值会触发本事件，此时树尚未 Init，跳过避免空刷新闪烁
        if (this._suppressModeChange)
            return
        ; ComboBoxItem 的 Tag 即模式值（"1"=逻辑树 "2"=文本）
        if (IsObject(state) && state.Has("EditModeCombo") && state["EditModeCombo"] != "")
            this.EditModeCon._value := Integer(state["EditModeCombo"])
        else
            this.EditModeCon._value := 1
        mode := this.EditModeCon.Value
        ; 模式按钮会手动切换，SelectedIndex 还会排入延迟回调。
        ; 读取文本/重建树前先登记，避免回调重入时重复清空、追加节点。
        if (this._appliedEditMode == mode)
            return
        if (mode == 2 && (this.DebugItemID || (this.HasOwnProp("_callStack") && IsObject(this._callStack) && this._callStack.Length > 0))) {
            this.EditModeCon.Value := 1
            this._SyncModeSeg(1)
            return
        }
        ; 长文本查询失败时保留当前视图和正文，允许再次切换。
        previous := this._appliedEditMode
        this._appliedEditMode := mode
        TreeTargetPreview.Stop(this)
        try MacroStr := this.GetMacroStr()
        catch as err {
            this._appliedEditMode := previous
            this.EditModeCon.Value := previous
            this._SyncModeSeg(previous)
            if (previous == 2 && mode == 1) {
                if (this.HasOwnProp("_cleanSnapshot") && IsObject(this.MacroEditTextCon)) {
                    this.MacroEditTextCon.Value := this._cleanSnapshot
                    this._dirty := false
                }
                Toast.Show(GetLang("文本解析失败，已自动撤销编辑"), "error")
                return
            }
            throw err
        }
        ; 切回树时由 InitTreeView 在新树就绪后调度，避免读取长文本期间先解析旧树。
        this._SyncTimelineMode(false)
        if (!this.HasOwnProp("_feedbackEditMode") || this._feedbackEditMode != mode) {
            FeedbackDiagnostics.Edit("切换" (mode == 1 ? "逻辑树" : "文本") "模式")
            this._feedbackEditMode := mode
        }
        this.MacroTreeViewCon.Visible := this.EditModeCon.Value == 1
        this.MacroEditTextCon.Visible := this.EditModeCon.Value == 2

        if (this.EditModeCon.Value == 1) {
            ; 仅复用本次从树导出的原文。文本模式的撤销、清空也会改变 _cleanSnapshot。
            try {
                if (this.HasOwnProp("_treeExport") && this._treeExport != "" && MacroStr == this._treeExport)
                    || this._OpenPlainTree(MacroStr,true) {
                    this._UpdateCodeMinimap()
                    this._ScheduleTimeline()
                } else
                    this.InitTreeView(MacroStr)
            } catch as err {
                if (previous == 2) {
                    this._appliedEditMode := previous
                    this.EditModeCon.Value := previous
                    this._SyncModeSeg(previous)
                    this.MacroTreeViewCon.Visible := false
                    this.MacroEditTextCon.Visible := true
                    if (this.HasOwnProp("_cleanSnapshot") && IsObject(this.MacroEditTextCon)) {
                        this.MacroEditTextCon.Value := this._cleanSnapshot
                        this._dirty := false
                    }
                    Toast.Show(GetLang("文本解析失败，已自动撤销编辑"), "error")
                    return
                }
                throw err
            }
            this._treeExport := ""
        }
        else if (this.EditModeCon.Value == 2) {
            if (IsObject(this._debugToolbar))
                this._debugToolbar.Hide()
            this.ResetDebugState()                  ; V6：树已隐藏，悬挂的调试态会继续驱动不可见树 → 切换即终止调试
            this.InitMacroText(MacroStr)
            this._treeExport := StrLen(MacroStr) >= 50000 ? this._cleanSnapshot : ""
        }
        this.ui.Update("BtnDebugToolbar", "IsEnabled", this.EditModeCon.Value == 1 ? "True" : "False")
        this._SyncModeSeg(this.EditModeCon.Value)
    }

    _BindRecordToggle() {
        UIControls.RecordToggle := this.RecordMacroCon
        MainSoftData.MacroEditGui := this
        ; 从托盘或快捷键启动后再打开编辑器，录制和暂停都要保持时间轴保护。
        active := UIControls.ToolCheckRecord.Value
        this.RecordMacroCon.Value := active
        this._SyncFoldToggle("BtnRecord", active)
    }

    OnClickRecordTog(*) {
        if (this._tlVisible && IsObject(this.ui))
            this.ui.Update("MacroTimeline","TL_CANCEL","1")
        UIControls.RecordToggle := this.RecordMacroCon
        MainSoftData.MacroEditGui := this
        OnClickToolRecordMacro(true)
    }

    ; 切换到图形节点编辑器（先回写当前宏内容）
    OnSwitchToGraphEditor(*) {
        macroStr := this.GetMacroStr()
        macroStr := GetLangMacro(macroStr, 2)
        sureAction := this.SureBtnAction
        if (sureAction != "") {
            this._ApplyTextModeCommandConfigs()
            if (!this._TLSaveWithHooks(sureAction,macroStr))
                return
        }
        this.SureBtnAction := ""
        isItem := this.HasOwnProp("_itemKey")
        this.OnGuiClose()

        if (isItem)
            return ItemMacroEditors.Open(this.WindowBindingContext, macroStr, sureAction, true)
        MyMacroGraphGui.OwnerHwnd := ""
        MyMacroGraphGui.SureBtnAction := sureAction
        MyMacroGraphGui.ShowGui(macroStr, this.WindowBindingContext)
    }

    ApplyMacro() {
        action := this.SureBtnAction
        if !IsObject(action)
            return false
        if (this.EditModeCon.Value == 2)
            this._ApplyTextModeCommandConfigs()
        text := this.GetMacroStr()
        if !this._TLSaveWithHooks(action, GetLangMacro(text, 2))
            return false
        if (this.EditModeCon.Value == 2)
            this._cleanSnapshot := text
        this._SetDirty(false)
        return true
    }

    OnGuiClose() {
        this._CloseWindow()
    }

    GetMacroStr() {
        MacroStr := ""
        if (this.MacroTreeViewCon.Visible) {
            MacroStr := this._tlVisible && !this._sideMode ? this._TLExportRoots() : this.GetTreeMacroStr(0)
        }
        else if (this.MacroEditTextCon.Visible) {
            raw := this.MacroEditTextCon.Value
            trimmed := Trim(raw, " `t`r`n")
            if (SubStr(trimmed, 1, 1) == "{") {
                parsed := JSON.parse(trimmed, , false)
                if (!IsObject(parsed))
                    throw ValueError("Invalid JSON object")
                for _, k in ["指令列表", "CommandList", "commandList", "MacroList"] {
                    if (parsed is Map && parsed.Has(k))
                        return parsed[k]
                    if (parsed.HasOwnProp(k))
                        return parsed.%k%
                }
                throw ValueError("Missing command list field")
            }
            MacroStr := raw
        }
        return MacroStr
    }
#Include MacroEditor\UndoHistory.ahk
#Include MacroEditor\TreeEvents.ahk
#Include MacroEditor\TreeMenuActions.ahk
#Include MacroEditor\Debugger.ahk
#Include MacroEditor\TreeRendering.ahk
#Include MacroEditor\CommandDialogs.ahk
#Include MacroEditor\TreeEditing.ahk
#Include MacroEditor\TreeSelection.ahk
#Include MacroEditor\CommandStorage.ahk
#Include MacroEditor\TreeDrag.ahk
}

; 只复用穿透式绘图层，独立持有窗口，不接管指令编辑器的拖动手柄和写回逻辑。
class TreeTargetPreview extends MouseMovePreview {
    static Overlay := ""
    static Active := ""
    static Tick := ObjBindMethod(TreeTargetPreview, "_Update")

    static Stop(editor) {
        if (!IsObject(this.Active) || this.Active.Editor != editor)
            return
        SetTimer(this.Tick, 0)
        this.Active := ""
        this.HideOverlay()
    }

    static SelectNode(editor, id) {
        this.Stop(editor)
        if (!id || editor.MultiSelectItems.Count != 1 || !editor.MultiSelectItems.Has(id)
            || editor._closed || editor._appliedEditMode != 1 || !editor._sideActive)
            return
        node := editor.MacroTreeViewCon.nodes[id]
        args := StrSplit(GetCmdStr(CmdStripCurPos(node.text)), "_", , 6)
        if (!args.Length)
            return
        SplitSerialTextAndNumbers(args[1], &name, &number)
        cmd := GetCommandKey(name)
        switch cmd {
            case "移动", "增量移动":
                if (number == "" && args.Length < 3)
                    return
            case "鼠标", "后台鼠标", "搜索", "搜索Combo", "搜索All", "搜索Pro", "抓图", "变量提取", "YOLO", "AI判断", "等待", "提示":
                if (number == "")
                    return
            default:
                return
        }
        if IsObject(this.Active)
            this.Stop(this.Active.Editor)
        CoordMode("Mouse", "Screen")
        MouseGetPos(&cx, &cy)
        this.Active := {Editor:editor, Id:id, Node:node, Text:node.text, Cmd:cmd, Args:args,
            Serial:number == "" ? "" : args[1], X:cx, Y:cy, Frame:"", Follow:false}
        ; 合并连续选中，避免 Shift 框选中途绘制首项。
        SetTimer(this.Tick, -35)
    }

    static _Update() {
        s := this.Active
        if !IsObject(s)
            return
        ed := s.Editor
        try {
            if (ed._closed || ed._appliedEditMode != 1 || !ed._sideActive
                || !ed.Hwnd() || !WinActive("ahk_id " ed.Hwnd())
                || (ed._sideMode && (!MyMainWin.aiAssistOpen || MyMainWin.sidePanelMode != "逻辑树"))
                || ed.MultiSelectItems.Count != 1 || !ed.MultiSelectItems.Has(s.Id)
                || ed.MacroTreeViewCon.nodes.Get(s.Id, "") != s.Node || s.Node.text != s.Text
                || !ed.MacroTreeViewCon._IsVisible(s.Node))
                return this.Stop(ed)
            if (s.Frame != "" && !s.Follow)
                return
            if !s.HasOwnProp("Data") {
                s.Data := s.Serial == "" ? "" : GetMacroCMDData(s.Serial)
                if (s.Cmd == "后台鼠标")
                    s.Data := MouseFromLegacyBG(s.Data)
            }
            p := this._Target(s)
            if (this.Active != s)
                return
            if !IsObject(p)
                return this.Stop(ed)
            frame := ""
            if p.HasOwnProp("Areas") {
                for r in p.Areas
                    frame .= r[1] "," r[2] "," r[3] "," r[4] "|"
            } else
                frame := p.X1 "," p.Y1 "," p.X2 "," p.Y2
            if (frame == s.Frame)
                return
            Critical("On")
            if (this.Active != s)
                return
            this.Show(p)
            s.Frame := frame
            SetTimer(this.Tick, 120)
        } catch {
            ; 缺失的窗口、未解析变量或不完整配置不弹窗，也不保留旧位置。
            if (this.Active == s)
                this.Stop(ed)
        }
    }

    static _Origin(s, data, client := true) {
        s.Follow := true
        info := ResolveEditorBindWindow(s.Editor.WindowBindingContext, data.WinInfo)
        hwnd := GetHwndList(info, false)[1]
        if (WinGetMinMax(hwnd) == -1)
            throw TargetError()
        if client
            WinGetClientPos(&x, &y, &w, &h, hwnd)
        else
            WinGetPos(&x, &y, &w, &h, hwnd)
        return {X:x, Y:y, W:w, H:h}
    }

    static _Target(s) {
        d := s.Data, a := s.Args, origin := {X:0, Y:0}
        action := "移动", endX := endY := 0
        switch s.Cmd {
            case "移动":
                x := d ? d.PosX : a[2], y := d ? d.PosY : a[3]
                mode := CmdEnumMoveMode(d ? d.MoveMode : a.Length >= 5 ? a[5] : "绝对移动")
            case "增量移动":
                count := d ? d.Count : a.Length >= 4 ? a[4] : 1
                count := Max(1, Integer(count))
                x := Integer(d ? d.DeltaX : a[2]) * count
                y := Integer(d ? d.DeltaY : a[3]) * count
                mode := "相对移动"
            case "提示":
                if (d.Type == "区域高亮" && d.RegionMode == "显示") {
                    x := PromptRangeAxis(d.PosX, d.EndPosX, v => v)
                    y := PromptRangeAxis(d.PosY, d.EndPosY, v => v)
                    return {Areas:[[x[1], y[1], x[2], y[2]]]}
                }
                if (!(d.Type == "倒计时" && CountDownShows(d.CountDownMode))
                    && !(d.Type == "自由贴" && (d.PasteMode == "文本" || d.PasteMode == "图片") && d.PastePosition == "固定位置"))
                    return ""
                x := d.PosX, y := d.PosY, mode := "绝对移动"
            case "鼠标", "后台鼠标":
                mode := CmdEnumMoveMode(d.MouseMoveMode)
                operation := MouseOperationType(d)
                if (mode == "不移动" || (operation == "后台窗口" && mode == "相对移动"))
                    return ""
                action := MMProExecuteAction(d)
                x := d.PosVarX, y := d.PosVarY
                if (mode == "绝对移动") {
                    if (operation != "屏幕")
                        origin := this._Origin(s, d, operation == "后台窗口" || MouseUsesClient(d))
                    if (action == "A到B拖拽")
                        endX := d.EndPosVarX, endY := d.EndPosVarY
                }
            default:
                return this._Areas(s)
        }
        if (mode != "绝对移动" && mode != "相对移动")
            return ""
        for value in [x, y, endX, endY]
            if !IsNumber(value)
                return ""
        p := MousePreviewPoints("pro", x, y, s.X, s.Y, mode, action, endX, endY, 1, origin.X, origin.Y)
        ; 固定落点不从逻辑树连线，仅位移和拖拽显示方向。
        if (mode == "绝对移动" && action != "A到B拖拽" && action != "拖拽")
            p.X1 := p.X2, p.Y1 := p.Y2
        return p
    }

    static _Areas(s) {
        data := s.Data, areas := []
        targets := data.HasOwnProp("SearchTargetArr") ? GetSearchTargetArr(data) : [data]
        for d in targets {
            switch s.Cmd {
                case "等待":
                    if (CmdEnumWait(d.WaitType) != "等待屏幕变化")
                        return ""
                    source := "屏幕"
                case "AI判断":
                    source := AiDecision.SourceName(d.Source)
                    if !AiDecision.UsesRegion(source)
                        return ""
                case "抓图":
                    source := CmdEnumZh(d.ScreenShotType, CmdEnumShotNames())
                    if (source == "自定义截图")
                        return ""
                case "变量提取":
                    source := CmdEnumZh(d.ExtractType, CmdEnumExtractNames())
                    if (source == "剪切板")
                        return ""
                case "YOLO":
                    source := CurrentCommandChoice(d.Source, Yolo.Sources)
                    if (source == "图片文件")
                        return ""
                default:
                    source := CmdEnumSearch(d.SearchType)
            }
            window := InStr(source, "窗口") == 1
            origin := window ? this._Origin(s, d) : {X:0, Y:0}
            if (s.Cmd == "AI判断") {
                r := AiDecision.ParseRegion(window ? d.WindowRegion : d.Region, window)
                if window
                    AiDecision.CheckWindowRegion(r, origin.W, origin.H)
            } else if (s.Cmd == "YOLO")
                r := window ? Yolo.ParseRegion(d.Region, origin.W, origin.H) : Yolo.ParseRegion(d.Region)
            else
                r := [d.StartPosX, d.StartPosY, d.EndPosX, d.EndPosY]
            for v in r
                if !IsNumber(v)
                    return ""
            w := Abs(r[3]-r[1]), h := Abs(r[4]-r[2])
            if (w && h)
                areas.Push([Min(r[1],r[3])+origin.X, Min(r[2],r[4])+origin.Y, w, h])
        }
        return areas.Length ? {Areas:areas} : ""
    }
}

#Include MacroEditor\DebugToolbar.ahk
#Include MacroEditor\SidePanelAdapters.ahk
; 单独打开本文件时，后面的主窗代码仍可能引用尚未加载的名字。主程序引入后会重新打开警告。
#Warn VarUnset, Off
if (A_ScriptName = "MacroEditGui.ahk")
    ExitApp()
