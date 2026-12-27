#Requires AutoHotkey v2.0

; ============================================================================
; MacroGraphGui —— 蓝图式（节点化）宏指令编辑器
;
; 说明：节点数据对象 MacroGraphNode 已在 Main\DataClass.Ahk 中定义
;       （字段 SerialStr / CurCMD / NextNodeArr）。本编辑器中每个节点仅持有
;       完整指令字符串 CurCMD，其余信息（类型/时间/按键/点击时长…）全部通过
;       解析 CurCMD 实时获得（见 _ParseNodeCommand）。
;
; 交互：
;   - 表格行"编辑"：空宏按首选编辑器；首条为图形开始节点时进入本编辑器。
;   - 右上角「逻辑树」：保存后切换到逻辑树编辑器（多链路需确认强行切换）。
;   - 关闭窗口时持久化图结构并回写 MacroArr（内存）；真正落盘需主界面「应用并保存」。
;   - 画布空白处右键：弹出若梦兔全部指令菜单，点击生成对应节点。
;   - 节点参数可直接在节点面板上内联编辑，字段与对应指令编辑器对齐。
;   - 双击节点：打开对应完整编辑器。
;   - 关闭窗口或任何内联修改时，按连线顺序重建宏并实时回写。
;
; 架构：维护数据模型 cmdNodes(数据) + order(存在列表) + pos(各节点位置) + links(连线)。
;       新增节点时重建窗口(_Render)，但保留各节点位置与连线、窗口始终最大化，
;       从而避免窗口大小被重置；新节点放在右键位置且不自动连线。
; ============================================================================

class MacroGraphGui {
    ; 已打开的节点编辑器实例（主题变更时同步刷新）
    static openInstances := Map()

    __New() {
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this.ui := ""
        this.graph := ""
        this.cmdNodes := Map()        ; nodeId -> MacroGraphNode 实例（仅持有 CurCMD）
        this.order := []              ; 指令节点 id 列表（存在性，不决定连线）
        this.pos := Map()             ; nodeId(含Start) -> { x, y } 逻辑坐标(不含画布偏移)
        this.links := []              ; 连线 [{ from, to }]，跨重建保留
        this.seq := 0
        this.startId := "Start"
        this._readyTimer := this._EnableWhenReady.Bind(this)
        this._lastClickId := ""
        this._lastClickTime := 0
        this._oldUi := ""             ; 双缓冲：重建时暂存旧窗口，待新窗口就绪后再关闭
        this.injected := Map()        ; 运行时注入(简要)的节点 id；这类节点编辑后需重建为完整内联节点
        this.startSerial := ""        ; 本图开始节点(MacroGraphStartNode)的 SerialStr；保存后回写 MacroArr 即此值
        this._sessionId := 0          ; 所有图形窗口共用递增序号，忽略旧会话迟到的关闭事件

        ; 增量移动暂时隐藏新增入口，保留旧节点的加载与编辑。
        this.CmdList := GetLangArr(["间隔", "按键", "手柄", "搜索", "搜索Combo", "移动", "鼠标移动", "鼠标", "鼠标移动Pro", "输入", "输出", "提示", "循环", "宏操作",
            "变量", "变量提取", "如果", "如果Pro", "运算", "运行", "文件读写", "Excel", "网络请求", "浏览器", "文本处理", "数组", "RMT指令",
            "窗口信息", "窗口操作", "按键检测", "手柄检测", "等待", "注释", "抓图", "控件信息", "控件操作", "AI判断", "YOLO", "翻译", "进程管理"])

        ; 各指令对应图标（顺序与 CmdList 一一对应，复用 MacroEditGui 的图标资源）
        this.CmdIconArr := ["Images\Soft\Time.png", "Images\Soft\Key.png", "Images\Soft\Joy.png",
            "Images\Soft\Search.png", "Images\Soft\SearchCombo.png",
            "Images\Soft\Move.png", "Images\Soft\Move.png", "Images\Soft\MouseCommandBright32.png", "Images\Soft\MouseCommandBright32.png",
            "Images\Soft\Input.png", "Images\Soft\Output.png", "Images\Soft\Prompt.png",
            "Images\Soft\Loop.png", "Images\Soft\MacroAction.png",
            "Images\Soft\Var.png", "Images\Soft\Extract.png",
            "Images\Soft\If.png", "Images\Soft\IfPro.png",
            "Images\Soft\Operation.png", "Images\Soft\Run.png",
            "Images\Soft\FileIO.png", "Images\Soft\Excel.png", "Images\Soft\HttpRequest.png", "Images\Soft\Browser.png", "Images\Soft\TextOps.png",
            "Images\Soft\Arr.png", "Images\Soft\RmtCommand.png",
            "Images\Soft\WindowManage.png", "Images\Soft\WindowAdjustGear32.png", "Images\Soft\KeyListen.png", "Images\Soft\JoyListen.png",
            "Images\Soft\Wait.png",
            "Images\Soft\Comment.png", "Images\Soft\ScreenShot.png", "Images\Soft\ControlInfo.png", "Images\Soft\ControlOperation.png", "Images\Soft\AiDecision.png", "Images\Soft\Yolo.png", "Images\Soft\TextOps.png", "Images\Soft\ProcessManage.png"]

        ; 复用现有子编辑器（双击节点时打开）
        this.IntervalGui := IntervalGui()
        this.KeyGui := KeyGui()
        this.JoyGui := JoyGui()
        this.MouseGui := MouseMoveGui()
        this.SearchGui := SearchProGui()
        this.SearchProGui := this.SearchGui
        this.SearchAllGui := this.SearchGui
        this.SearchComboGui := SearchComboGui()
        this.MMProGui := MMProGui()
        this.DeltaMoveGui := DeltaMoveGui()
        this.InputGui := InputGui()
        this.OutputGui := OutputGui()
        this.SubMacroGui := SubMacroGui()
        this._subMacroTargets := Map()
        this.VariableGui := VariableGui()
        this.ExVariableGui := ExVariableGui()
        this.OperationGui := OperationGui()
        this.RunGui := RunGui()
        this.HttpRequestGui := HttpRequestGui()
        this.BrowserGui := BrowserGui()
        this.ControlInfoGui := ControlInfoGui()
        this.ControlOperationGui := ControlOperationGui()
        this.AiDecisionGui := AiDecisionGui()
        this.YoloGui := YoloGui()
        this.TranslateGui := TranslateGui()
        this.ProcessManageGui := ProcessManageGui()
        this.FileIOGui := FileIOGui()
        this.TextOpsGui := TextOpsGui()
        this.ArrayGui := ArrayGui()
        this.RMTCMDGui := RMTCMDGui()
        this.BGMouseGui := MMProGui()
        this.WindowManageGui := WindowManageGui()
        this.WindowInfoGui := WindowManageGui()
        this.WindowInfoGui.CmdKey := "窗口信息"
        this.WindowAdjustGui := WindowManageGui()
        this.WindowAdjustGui.CmdKey := "窗口操作"
        this.KeyCheckGui := KeyCheckGui()
        this.JoyCheckGui := JoyCheckGui()
        this.WaitGui := WaitGui()
        this.TimeGui := TimeGui()
        this.PromptGui := PromptGui()
        this.ScreenShotGui := ScreenShotGui()
        this.CommentGui := CommentGui()
        this.LoopGui := LoopGui()
        this.CompareGui := CompareGui()
        this.CompareProGui := CompareProGui()
        this.BranchGraphGui := ""     ; 搜索/如果/如果Pro 分支的「嵌套节点编辑器」（懒加载）
        this._branchExpanded := Map() ; 分支节点是否展开显示全部指令（key=分支合成ID）
        this._loopChipsExpanded := Map() ; 循环体指令卡片是否展开（key=内联用循环ID/外置用循环体合成ID）
        this._branchInjected := Map() ; 本窗口生命周期内已注入过分支节点的搜索ID（折叠/展开时只显隐不重建）
        ; 如果分支「内联展开」状态（会话级）：见 MacroGraphInline.ahk
        this._ilExpanded := Map()     ; brId -> true 是否内联展开
        this._ilSubs := Map()         ; brId -> [内联子节点id...]
        this._ilOwner := Map()        ; 内联子节点id -> 所属 brId
        this._ilSerial := Map()       ; 内联子节点id -> 其分支子图序列码（就地复用，无则空）
        this._ilStartSerial := Map()  ; brId -> 分支开始节点序列码（复用，无则空）
        this._ilSeq := 0              ; 内联子节点id 自增序号
        this._loopBodyInjected := Map() ; 本窗口生命周期内已注入过外置循环体节点的循环ID（折叠/展开时只显隐不重建）
        this._ifProUiCaseCount := Map() ; 如果Pro 节点当前 UI 已渲染的情况数（用于编辑器增删后判断是否需要重建）
        this._ifProPortMargin := Map()  ; 如果Pro 各情况出点 Margin.Top（与连线路径对齐）
        this._nodeShellGrid := ""       ; _NewNodeShell 最近构建的 Grid（IfPro 出点挂载用）
        this.OnClosedAction := ""     ; 窗口关闭后回调（嵌套分支编辑器用于通知父图刷新）
        this.ShowToTreeBtn := true    ; 右上角「逻辑树」按钮；分支子图编辑器置 false
        this.OnSwitchToTreeAction := "" ; 自定义「切换逻辑树」；空则走顶层 MyMacroGui 流程
        this._shotNodeId := ""        ; 正在执行截图取色的搜索节点ID（截图剪贴板回调用）
        this._searchClipAction := ObjBindMethod(this, "_SearchCheckClipboard") ; 截图剪贴板轮询回调（稳定引用，便于 SetTimer 开关）
        this._suppressCloseApply := false ; 切换到逻辑树时跳过关闭时的 _SaveGraphAndNotifyParent，避免覆盖已写回的线性宏
        this._closeHandled := false       ; 防止 Window.Closed 重复触发导致分支列表被刷新叠加
    }

    ; 指令图标的绝对路径（正斜杠，供 WPF Image.Source 使用）；不存在则返回空
    _IconUri(idx) {
        if (idx < 1 || idx > this.CmdIconArr.Length)
            return ""
        full := RmtPaths.App(this.CmdIconArr[idx])
        if (!FileExist(full))
            return ""
        return RmtPaths.ImageSource(full)
    }

    ; ----------------------------------------------------------------- 入口

    ShowGui(macroStr, windowBindingContext := "") {
        FeedbackDiagnostics.Edit("切换流程图模式")
        static nextSession := 0
        this._CloseUI()
        this._sessionId := ++nextSession
        this._closeHandled := false
        this.WindowBindingContext := windowBindingContext
        this.startSerial := ""
        this.cmdNodes := Map()
        this._subMacroTargets.Clear()
        this.order := []
        this.pos := Map()
        this.links := []
        this.seq := 0
        ; 实例会被分支/循环体嵌套编辑器复用：清掉上一会话内联态，避免 _Render 误串行化脏数据
        this._ilExpanded := Map()
        this._ilSubs := Map()
        this._ilOwner := Map()
        this._ilSerial := Map()
        this._ilStartSerial := Map()
        this._ilSeq := 0

        ; 优先从已保存的图结构复原：macroStr 此时即开始节点(MacroGraphStartNode)的 SerialStr。
        ; 复原成功直接显示；否则按线性宏铺开（首次打开或旧的线性宏）。
        if (this._LoadGraph(macroStr)) {
            this._Render()
            return
        }

        ; 线性铺开（首次/旧数据）：开始节点 + 各指令节点依次串联，无结束节点
        this.startSerial := AllocateCommandSerial("图形开始节点")
        baseY := 220, step := 240, x := 60
        this.pos[this.startId] := { x: x, y: baseY }
        prevId := this.startId
        x += step
        ; macroStr 若本身是「图形开始节点」序列码（_LoadGraph 因内容为空才返回 false），
        ; 说明这是一张空图，绝不能当线性宏 SplitMacro——否则会把序列码本身当成一条指令，
        ; 生成一个无法识别的「临时节点」（如双击编辑空的真/假分支时出现的多余节点）。
        SplitSerialTextAndNumbers(macroStr, &mgT, &mgN)
        isEmptyGraphSerial := (mgT == GetLangKey("图形开始节点") && mgN != "")
        if (!isEmptyGraphSerial) {
            for cmd in SplitMacro(macroStr) {
                id := this._NewId()
                this.cmdNodes[id] := this._MakeNode(cmd)
                this.order.Push(id)
                this.pos[id] := { x: x, y: baseY }
                this.links.Push({ from: prevId, to: id })
                prevId := id
                x += step
            }
        }
        this._Render()
    }

    ; 根据数据模型构建并显示窗口（始终最大化；节点用保存的坐标，连线用 links）
    _Render() {
        ; 整窗重建前：把内联展开的分支回写并摘除其子节点，避免污染重建后的顶层图（重建后默认折叠）
        this._DetachAllInlineForRebuild()
        ; 双缓冲：先创建并显示新窗口，待其就绪后再关闭旧窗口，避免新增节点时窗口闪缩
        oldUi := this.ui
        this.graph := ""
        this.injected := Map()        ; 重建后所有节点均为完整内联节点
        this._branchInjected := Map() ; 新窗口：分支节点注入记录清零（NameScope 全新）
        this._loopBodyInjected := Map() ; 新窗口：外置循环体节点注入记录清零（NameScope 全新）
        this._loopChipsExpanded := Map() ; 新窗口：循环体指令卡片展开态清零
        this._ifProUiCaseCount := Map() ; 新窗口：如果Pro 情况数 UI 缓存清零
        this._ifProPortMargin := Map()  ; 新窗口：如果Pro 出点位置缓存清零
        this._nodeShellGrid := ""

        win := XAML_Generator("Window")
        win.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
        win.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
        ; 窗口背景交给主题资源；否则浅色主题会出现深色外框 + 浅色节点的断层。
        win.Title(GetLang("节点编辑器")).Width(1100).Height(700).WindowStartupLocation("CenterScreen").WindowState("Maximized").Background("{DynamicResource BgColor}")
        iconPath := RmtPaths.Image("Soft\rabbit.ico")
        if (FileExist(iconPath))
            win.Icon(RmtPaths.ImageSource(iconPath))

        root := win.Add("Grid")
        this.graph := root.NodeGraph("RMTGraph")
        ; 画布底使用主题窗口色，网格/连线仍由 GraphLine/GraphConn 资源区分。
        this.graph.bdr.Name("MG_GraphChrome").Background("{DynamicResource BgColor}").BorderBrush("{DynamicResource ControlBorder}")
        this._HookGraphIfProPaths()

        ; 右上角：逻辑树（分支子图可不显示）；内容链接存储，关闭时自动保存，无需保存按钮
        if (this.ShowToTreeBtn) {
            toTreeBtn := root.Add("Button").Name("MG_BtnToTree").Content(GetLang("逻辑树")).HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,12,16,0").Width("90").Height("32").Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}").BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize("14").Cursor("Hand")
            this._ApplyActionBtnStyle(toTreeBtn)
        }

        ; 渲染前：为展开的搜索节点预留分支空间（仅在后继过近时右移逻辑坐标），避免首次进入分支与后继重叠
        this._StaticSpreadExpandedSearches()

        ; 节点（使用各自保存的坐标）
        this._BuildBaseNode(this.startId, GetLang("开始"), "Input")
        for id in this.order
            this._BuildCmdNode(id, this.cmdNodes[id])

        ; 搜索/如果节点（展开态）：构建强制绑定的真/假分支节点。
        ; 后继位置由保存的坐标直接决定（收/展为位置式对齐，无需累加位移记录）。
        for id in this.order {
            if (this._HasVisibleBranches(id)) {
                this._BuildBranches(id)
                this._branchInjected[id] := true
            }
        }

        ; 循环节点（展开态）：构建外置循环体节点 + 两条回环连线（循环→体、体→循环）
        for id in this.order {
            if (this._IsExpandedLoop(id)) {
                this._BuildLoopBodyNode(id)
                this._loopBodyInjected[id] := true
            }
        }

        ; 连线（来自 links，跨重建保留）。展开/收起均由主节点直连后续；
        ; 展开时另有「主→分支」强制边（由 _BuildBranches 添加），分支无出点。
        for link in this.links {
            if (!this._NodeExists(link.from) || !this._NodeExists(link.to))
                continue
            this.graph.AddConnection(link.from, link.to)
        }

        ; 右键菜单挂在画布内 MG_CM（RMTGraph 已禁用外层 Border 演示菜单，避免滑出边界露底误弹）
        this._BuildContextMenu()

        ; ---- 宿主 ----
        ownerHwnd := this.OwnerHwnd != "" ? this.OwnerHwnd : 0
        this.ui := XAMLHost(win.ToStringAndRelease(), "", ownerHwnd)
        this.ui.disposeOnClose := true
        this.ui.skipFontScale := true
        this.graph.Bind(this.ui)
        this._HookGraphIfProPaths()
        for id in this.order {
            if (this._IsExpandedIfPro(id)) {
                this._RefreshIfProPortPositions(id)
                this._UpdateIfProBranchPaths(id)
            } else if (this._IsExpandedSearch(id) || this._IsExpandedIf(id)) {
                this._ApplyPairBranchPortVisibility(id)
                this._UpdatePairBranchPaths(id)
            }
        }
        this._RegisterNodeEvents()
        ; 为所有连线补绑点击事件（XNodeGraph 仅给运行时新增连线绑定，构建期连线需手动补）
        for conn in this.graph.connections
            this.ui.OnEvent(conn.PathId, "MouseLeftButtonDown", ObjBindMethod(this.graph, "OnPathClicked", conn.PathId))
        ; 用户新建连线后，对新连线加粗并补绑点击（便于单击选中）
        this.ui.OnEvent(this.graph.id, "ConnectPorts", (*) => this._OnConnectionsChanged())
        ; 出点拖拽连线到空白处松开：记录源端口和位置，弹出指令菜单
        this.ui.OnEvent(this.graph.id, "ConnectionDropped", this._OnConnectionDropped.Bind(this))
        ; Start 跟踪拖动位置
        this.ui.OnEvent("Node_" this.startId, "DragMove", this._OnNodeDrag.Bind(this, this.startId))
        for i, name in this.CmdList
            this.ui.OnEvent("MG_Add_" i, "Click", this.OnAddCmd.Bind(this, name))
        ; 出点连线到空白处：直接弹出指令菜单项事件（共用 OnAddCmd，内部已有 _pendingConnectionFrom 检测）
        for i, name in this.CmdList
            this.ui.OnEvent("MG_Drop_" i, "Click", this.OnAddCmd.Bind(this, name))
        this.ui.OnEvent("MG_Copy", "Click", (*) => this._CopySelected())
        this.ui.OnEvent("MG_Paste", "Click", (*) => this._PasteNodes(true))
        this.ui.OnEvent("MG_Delete", "Click", (*) => this._DeleteSelected())
        this.ui.OnEvent("MG_Edit", "Click", (*) => this._EditSelected())
        ; 右键（未拖动画布）时：更新菜单项状态后手动弹出右键菜单（含连线命中）
        this.ui.OnEvent(this.graph.id, "ContextMenuOpened", this._OnGraphContextMenu.Bind(this))
        ; Ctrl+V：引擎用 Mouse.GetPosition(canvas)（与拖线同源）发 PasteAt，不走右键锚点
        this.ui.OnEvent(this.graph.id, "PasteAt", this._OnPasteAt.Bind(this))
        if (this.ShowToTreeBtn)
            this.ui.OnEvent("MG_BtnToTree", "Click", (*) => this._OnSwitchToTree())
        this.ui.OnEvent("Window", "PreviewKeyDown", this._OnKeyDown.Bind(this))
        sid := this._sessionId
        this.ui.OnEvent("Window", "Closed", XamlWin.BindCurrent(this, "OnWindowClosed", sid))

        ; 为所有内联编辑 TextBox 绑定回车事件（输入完成后刷新节点数据）
        this._BindTextBoxEnterEvents()

        ; 在首批更新中启用画布交互。逐节点跨进程发送会拖慢开窗，且关闭后计时器可能访问旧图。
        this.graph.EnableDrag(this.ui, true)
        this._ThickenConnections()
        this.ui.Update(this.graph.id, "SetCanvasMode", "Select")
        ; 首次打开异步投递。已有窗口重建仍等待新窗口就绪，避免双缓冲期间产生第三个窗口。
        this._openingTick := A_TickCount
        if !(IsObject(oldUi) ? XamlWin.Open(this.ui) : XamlWin.OpenNoWait(this.ui))
            return
        MacroGraphGui.openInstances[this._sessionId] := this
        this._oldUi := oldUi
        SetTimer(this._readyTimer, 50)
    }

    ; 套用 AppTheme：窗口、画布、节点、网格、连线和按钮统一跟随当前主题。
    _ApplyTheme() {
        if (!IsObject(this.ui))
            return
        themeName := MainSoftData.HasProp("Theme") ? MainSoftData.Theme : "RMT_Light"
        try ApplyXamlTheme(this.ui, themeName)
        ; ApplyXamlTheme 已把 BgColor 与图形节点资源写入宿主；这里仅刷新画布引用，
        ; 避免旧版本宿主缓存固定背景值。
        try this.ui.Update("Window", "Background", "{DynamicResource BgColor}")
        try this.ui.Update("MG_GraphChrome", "Background", "{DynamicResource BgColor}")
        ; 网格/连线走主题「图形节点」组(GraphLine/GraphConn)；节点体走 DropdownBg、TitleBar*、Input* 等
    }

    static RefreshOpenThemes() {
        for , inst in MacroGraphGui.openInstances {
            try {
                if (IsObject(inst) && IsObject(inst.ui))
                    inst._ApplyTheme()
            }
        }
    }

    _NodeExists(id) {
        return id == this.startId || this.cmdNodes.Has(id)
    }

    _EnableWhenReady() {
        if (!IsObject(this.ui) || !this.ui.wpfHwnd) {
            if (A_TickCount - this._openingTick > 10000) {
                this._CloseUI()
                try RMTLogUi("图形编辑", "等待节点编辑器窗口超时", RMT_LV_WARN)
            }
            return
        }
        SetTimer(this._readyTimer, 0)
        ui := this.ui
        for id in this.order {
            if (this.ui != ui)
                return
            if (this._IsExpandedIfPro(id))
                this._UpdateIfProBranchPaths(id)
        }
        if (this.ui != ui || !ui.wpfHwnd)
            return
        ; 将窗口激活置前（避免显示在主界面下方）
        try {
            WinShow("ahk_id " ui.wpfHwnd)
            if (this.ui == ui && ui.wpfHwnd)
                WinActivate("ahk_id " ui.wpfHwnd)
        }
        ; 新窗口就绪后再关闭旧窗口（双缓冲，消除闪缩）
        if (this.ui == ui && IsObject(this._oldUi)) {
            old := this._oldUi
            this._oldUi := ""
            try old.Update("Window", "Close", "")
            try old.Dispose()
        }
    }

    ; 切换到逻辑树：单链路直接切换；多链路（不含搜索/如果真假分支）需确认强行切换
    ; ConvertGraphToLinearMacroInPlace 会递归把循环/搜索/如果等分支内的嵌套图形开始节点一并转为线性宏
    _OnSwitchToTree() {
        FeedbackDiagnostics.Edit("切换逻辑树模式", true)
        this._SaveGraph()
        if (GraphHasParallelOrDisconnectedNodes(this.startSerial)) {
            tip := GetLang("多链路指令无法切换到逻辑树编辑器") "`n"
                . GetLang("强行切换非第一链路的配置将丢失")
            choice := CustomMsgBox(tip, GetLang("提示"), GetLang("取消") "|" GetLang("强行切换"))
            if (choice != 2)
                return
        }

        linear := ConvertGraphToLinearMacroInPlace(this.startSerial)
        ; 关闭时跳过 _SaveGraphAndNotifyParent，避免把已写回的线性宏再次覆盖成图形开始节点
        isItem := this.HasOwnProp("_itemKey")
        this._suppressCloseApply := true
        treeAction := this.OnSwitchToTreeAction
        this.OnSwitchToTreeAction := ""
        sureAction := this.SureBtnAction
        this.SureBtnAction := ""
        this._CloseUI()

        ; 嵌套场景（如逻辑树里双击循环体内图形开始节点）：由调用方回写并刷新，不打开顶层编辑器
        if (treeAction != "") {
            treeAction(linear)
            return
        }

        if (sureAction != "")
            sureAction(linear)
        if (isItem)
            return ItemMacroEditors.Open(this.WindowBindingContext, linear, sureAction, false)
        ; F3：图示切回逻辑树时清空可能「过期」的断点落盘接线（此处无 item 上下文，
        ; 若继续沿用 MyMacroGui 上一次的 OnBpChanged 会把断点误写到别的条目）。
        ; 置为 fail-safe：隐藏断点菜单、清空断点串与回调，直至经 ItemMacroEditors 重新正确接线。
        MyMacroGui._bpAllowed := false
        MyMacroGui._bpStr := ""
        MyMacroGui.OnBpChanged := ""
        MyMacroGui.SureFocusCon := MainSoftData.BtnSave
        MyMacroGui.SureBtnAction := sureAction
        MyMacroGui.SaveBtnAction := OnSaveSetting
        MyMacroGui.ShowGui(linear, true, this.WindowBindingContext)
    }

    OnWindowClosed(sid := -1, *) {
        if (MacroGraphGui.openInstances.Has(sid))
            MacroGraphGui.openInstances.Delete(sid)
        ; 仅处理当前会话窗口的关闭；旧窗口迟到的异步关闭事件直接忽略，避免覆盖写空
        if (sid != this._sessionId)
            return
        ; WPF Closed 可能连发：二次进入会让 OnClosedAction 再刷一次分支芯片，列表叠成双份
        if (this._closeHandled)
            return
        ItemMacroEditors.Release(this)
        this._closeHandled := true
        SetTimer(this._readyTimer, 0)
        skipApply := this._suppressCloseApply
        this._suppressCloseApply := false
        closedCb := this.OnClosedAction
        sureAction := this.SureBtnAction
        ; 先摘掉回调再落盘/回写，避免 Closed 连发时二次进入（_closeHandled）或二次刷新叠列表
        this.OnClosedAction := ""
        this.SureBtnAction := ""
        ; Closed 到达时宿主已清除窗口句柄。保留图模型用于落盘，
        ; 先解除界面引用，避免保存时再次 Query 已关闭的控件。
        this.ui := ""
        if (!skipApply) {
            this._SerializeAllInlineBranches()
            if (this.graph != "")
                this._SaveGraph()
            ; 关闭时务必把 startSerial 写回父级（TrueMacro/LoopBody 等），不能依赖后续再触发 _SaveGraphAndNotifyParent
            if (sureAction != "" && this.startSerial != "")
                sureAction(this.startSerial)
        }
        this.ui := ""
        this.graph := ""
        this._ilExpanded := Map()
        this._ilSubs := Map()
        this._ilOwner := Map()
        this._ilSerial := Map()
        this._ilStartSerial := Map()
        if (closedCb != "")
            closedCb()
    }

    _CloseUI() {
        if (MacroGraphGui.openInstances.Has(this._sessionId))
            MacroGraphGui.openInstances.Delete(this._sessionId)
        if (this.ui != "")
            ItemMacroEditors.Release(this)
        SetTimer(this._readyTimer, 0)
        if (this._oldUi != "") {
            try this._oldUi.Dispose()
            this._oldUi := ""
        }
        if (this.ui != "") {
            try this.ui.Update("Window", "Close", "")
            try this.ui.Dispose()
            this.ui := ""
        }
        this.graph := ""
    }





    _CreateDefaultCommandNode(cmdName) {
        if (cmdName == GetLang("间隔")) {
            return this._MakeNode(GetLang("间隔") "_500")
        }
        if (cmdName == GetLang("按键")) {
            return this._MakeNode(GetLang("按键") "_a_" GetLang("点击"))
        }
        if (cmdName == GetLang("手柄")) {
            return this._MakeNode(GetLang("手柄") "_A_" GetLang("点击"))
        }
        if (IsMoveCmd(cmdName)) {
            return this._MakeNode(FormatMoveInlineCmd(0, 0, 90, "绝对移动", GetLang("移动")))
        }
        if (IsMoveProCmd(cmdName)) {
            ; 移动Pro 走 TOML 持久化（参数存 MMProFile.toml，CurCMD 仅为序列码引用，与执行引擎一致）
            serial := AllocateCommandSerial(GetLangKey(cmdName))
            data := MMProData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(serial)
        }
        if (IsDeltaMoveCmd(cmdName)) {
            ; §20 增量移动：配置化（参数存 DeltaMoveFile.toml）
            serial := AllocateCommandSerial(GetLangKey(cmdName))
            data := DeltaMoveData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(CorrectRemark(serial, "0 0"))
        }
        if (cmdName == GetLang("搜索All") || cmdName == GetLang("搜索") || cmdName == GetLang("搜索Pro") || cmdName == GetLang("搜索Combo")) {
            ; 搜索、搜索Pro 和搜索Combo 的参数保存在对应的 TOML 文件中，CurCMD 只引用序列码。
            serial := cmdName == GetLang("搜索All") ? AllocateCommandSerial("搜索All") : AllocateCommandSerial((cmdName == GetLang("搜索Combo")) ? "搜索Combo" : (cmdName == GetLang("搜索Pro") ? "搜索Pro" : "搜索"))
            data := cmdName == GetLang("搜索All") ? SearchAllData() : cmdName == GetLang("搜索Combo") ? SearchComboData() : SearchData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(serial)
        }
        if (cmdName == GetLang("输入")) {
            serial := AllocateCommandSerial("输入")
            data := InputData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(serial)
        }
        if (cmdName == GetLang("输出")) {
            serial := AllocateCommandSerial("输出")
            data := OutputData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(serial)
        }
        if (cmdName == GetLang("RMT指令")) {
            ; 配置化（RMT指令<serial>_截图，参数存 RMTCMDFile.toml）
            serial := AllocateCommandSerial("RMT指令")
            data := RMTCMDData()
            data.SerialStr := serial
            SaveMacroCMDData(data)
            return this._MakeNode(CorrectRemark(serial, data.CmdStr))
        }
        for key in this._FormalCommandKeys() {
            if (cmdName == GetLang(key)) {
                serial := AllocateCommandSerial(key)
                cls := this._FormalCommandDataClass(key)
                if (cls == "")
                    break
                data := cls()
                data.SerialStr := serial
                ; 图形节点创建后立即保存，默认选项必须同时写入稳定 ID 和表内序号。
                if (key == "宏操作") {
                    targets := SubMacroGui.Targets(data.MacroType, "*")
                    data.Serial := targets.Length ? targets[1].ID : ""
                    data.Index := targets.Length ? targets[1].Number : 0
                }
                if (key == "Excel" || key == "文件读写")
                    data.InitRead(key == "Excel")
                SaveMacroCMDData(data)
                cmd := (key == "注释") ? this._CommentCmdFromData(data) : serial
                return this._MakeNode(cmd)
            }
        }
        ; 其它指令：临时节点占位（仍只存 CurCMD，类型由解析判定）
        return this._MakeNode(cmdName)
    }

    _OnField(id, field, state, ctrl, event) {
        if (!this.cmdNodes.Has(id))
            return
        ; KeyDown 只处理回车（Enter/Return）；其它按键忽略
        if (IsObject(event) && event.HasProp("Key")) {
            k := event.Key
            if (k != "Return" && k != "Enter")
                return
        }
        nameMap := Map("time", "Time_", "time2", "Time2_", "hold", "Hold_", "count", "Count_", "inter", "Inter_", "posx", "PosX_", "posy", "PosY_", "speed", "Speed_")
        ; §20 增量移动：控件前缀为 DPosX_/DPosY_/DCount_/DInterval_
        try {
            dType := this._ParseNodeCommand(this.cmdNodes[id].CurCMD).type
            if (IsDeltaMoveCmd(dType))
                nameMap := Map("posx", "DPosX_", "posy", "DPosY_", "count", "DCount_", "interval", "DInterval_")
        }
        key := nameMap[field] id
        ; 优先 state；缺字段时用 Query 读当前控件（回车/失焦时 state 偶发不含该键）
        val := ""
        hasVal := false
        if (IsObject(state) && state.Has(key)) {
            val := state[key]
            hasVal := true
        }
        else if (this.ui != "") {
            q := this.ui.Query(key)
            if (q != "") {
                val := q
                hasVal := true
            }
        }
        ; 无有效值时不要回写/刷新，否则会把输入框强制刷回模型旧值（如次数 2→1）
        if (!hasVal)
            return
        ; 时间为可编辑下拉，忽略下拉初始化阶段的空值，避免覆盖已有时间
        if ((field == "time" || field == "time2") && val == "")
            return
        ; 数值字段：忽略空串（输入中）；最小为 1
        if (field == "hold" || field == "count" || field == "inter" || field == "speed") {
            if (val == "")
                return
            if (IsNumber(val) && val + 0 < 1)
                val := "1"
        }
        ; 增量移动每次间隔：允许 0，忽略空串，禁止负数
        if (field == "interval") {
            if (val == "")
                return
            if (IsNumber(val) && val + 0 < 0)
                val := "0"
        }
        d := this._ParseNodeCommand(this.cmdNodes[id].CurCMD)
        d.%field% := (field == "time" || field == "time2" || IsDeltaMoveCmd(d.type)) ? VariableInputText(val) : val
        this.cmdNodes[id].CurCMD := this._SerializeNodeCommand(d)
        if (field == "count")
            this._RefreshKeyVisibility(id)
        ; 防抖：200ms 内只执行一次 _CaptureTopLevelSuccessorLinks + _SaveGraphAndNotifyParent
        if (this.HasOwnProp("_fieldDebounceTimer"))
            SetTimer(this._fieldDebounceTimer, 0)
        this._fieldDebounceTimer := this._DoFieldApply.Bind(this)
        SetTimer(this._fieldDebounceTimer, -200)
    }

    _DoFieldApply() {
        this._CaptureTopLevelSuccessorLinks()
        this._SaveGraphAndNotifyParent()
    }

    ; 为所有内联编辑 TextBox 绑定回车写回（失焦由 _BindCommandNodeEvents 的 LostFocus 处理）
    ; 不绑 TextChanged：输入过程不必每次写回；标签拖拽改值在打开编辑器/点保存时 Flush
    ; 注：须绑 "KeyDown"（引擎按 KeyEventArgs 追加 :Return）；绑 "KeyDown:Return" 无法挂上 WPF 事件
    _BindTextBoxEnterEvents() {
        fields := ["hold", "count", "inter", "posx", "posy", "speed"]
        nameMap := Map("hold", "Hold_", "count", "Count_", "inter", "Inter_", "posx", "PosX_", "posy", "PosY_", "speed", "Speed_")
        for id in this.cmdNodes {
            for field in fields {
                boxName := nameMap[field] id
                this.ui.OnEvent(boxName, "KeyDown", ObjBindMethod(this, "_OnField", id, field))
            }
        }
    }

    ; 重算按键节点 点击时长/次数/间隔 行的显隐；同时同步控件值，避免切换后显示旧值
    _RefreshKeyVisibility(id) {
        d := this._ParseNodeCommand(this.cmdNodes[id].CurCMD)
        if ((d.type != GetLang("按键") && d.type != GetLang("手柄")) || this.ui == "")
            return
        isAnalog := d.type == GetLang("手柄") && (InStr(d.key, ":") || InStr(d.HasOwnProp("raw") ? d.raw : "", ":"))
        ; 显隐以当前下拉 SelectedIndex 为准，避免 CurCMD 尚未跟上时行仍残留显示
        ktype := this._KeyTypeFromState("TypeCmb_" id, Map(), d.ktype)
        isClick := ktype == GetLang("点击")
        showInter := isClick && IsNumber(d.count) && (d.count + 0) > 1
        ; 同步控件值，确保切换类型后控件内容与数据模型一致
        try this.ui.Update("Hold_" id, "Text", d.hold)
        try this.ui.Update("Count_" id, "Text", d.count)
        try this.ui.Update("Inter_" id, "Text", d.inter)
        this.ui.Update("TypeRow_" id, "Visibility", isAnalog ? "Collapsed" : "Visible")
        this.ui.Update("HoldRow_" id, "Visibility", (!isAnalog && isClick) ? "Visible" : "Collapsed")
        this.ui.Update("CountRow_" id, "Visibility", (!isAnalog && isClick) ? "Visible" : "Collapsed")
        this.ui.Update("InterRow_" id, "Visibility", (!isAnalog && showInter) ? "Visible" : "Collapsed")
    }

    ; ----------------------------------------------------------------- 双击打开编辑器

    _OnNodeClick(id, *) {
        now := A_TickCount
        if (this._lastClickId == id && now - this._lastClickTime < 400) {
            this._lastClickId := ""
            this._lastClickTime := 0
            this.OpenNodeEditor(id)
        }
        else {
            this._lastClickId := id
            this._lastClickTime := now
        }
    }

    OpenNodeEditor(id) {
        if (!this.cmdNodes.Has(id))
            return
        if (PromptUsesEditor(this.cmdNodes[id].CurCMD)) {
            this.PromptGui.OwnerHwnd := this.ui.wpfHwnd
            this.PromptGui.SureBtnAction := (cmd) => this.OnEditorSure(id, cmd)
            this.PromptGui.ShowGui(this.cmdNodes[id].CurCMD)
            return
        }
        ; 打开完整编辑器前：把节点内联控件（含标签拖拽改过的值）写回数据模型
        this._FlushInlineFieldsFromUI(id)
        d := this._ParseNodeCommand(this.cmdNodes[id].CurCMD)
        editor := ""
        if (d.type == GetLang("间隔"))
            editor := this.IntervalGui
        else if (d.type == GetLang("按键")) {
            if (IsJoyLegacyKeyCmd(this.cmdNodes[id].CurCMD))
                editor := this.JoyGui
            else
                editor := this.KeyGui
        }
        else if (d.type == GetLang("手柄"))
            editor := this.JoyGui
        else if (IsMoveCmd(d.type))
            editor := this.MouseGui
        else if (IsDeltaMoveCmd(d.type))
            editor := this.DeltaMoveGui
        else if (IsMoveProCmd(d.type))
            editor := this.MMProGui
        else if (d.type == GetLang("搜索Combo"))
            editor := this.SearchComboGui
        else if (d.type == GetLang("搜索All"))
            editor := this.SearchAllGui
        else if (d.type == GetLang("搜索Pro"))
            editor := this.SearchProGui
        else if (d.type == GetLang("搜索"))
            editor := this.SearchGui
        else if (d.type == GetLang("输入"))
            editor := this.InputGui
        else if (d.type == GetLang("输出"))
            editor := this.OutputGui
        else {
            editors := this._FormalEditorMap()
            if (editors.Has(d.type))
                editor := editors[d.type]
        }
        if (editor == "")
            return

        editor.OwnerHwnd := (this.ui != "" && this.ui.wpfHwnd) ? this.ui.wpfHwnd : ""
        editor.SureBtnAction := (cmd) => this.OnEditorSure(id, cmd, d.HasOwnProp("searchMode") ? d.searchMode : -1)
        if (editor.HasOwnProp("WindowBindingContext"))
            editor.WindowBindingContext := this.WindowBindingContext
        ; RMT 指令参数存于 CurCMD 本身，打开编辑器时用规范化后的 CMD，与节点内联显示一致
        if (d.type == GetLang("RMT指令"))
            FeedbackDiagnostics.ShowEditor(editor, this._SerializeNodeCommand(d), this.WindowBindingContext)
        else
            FeedbackDiagnostics.ShowEditor(editor, this.cmdNodes[id].CurCMD, this.WindowBindingContext)
    }

    ; 完整编辑器确定后：回写数据并刷新节点显示
    OnEditorSure(id, cmd, previousSearchMode := -1) {
        if (!this.cmdNodes.Has(id))
            return
        FeedbackDiagnostics.Edit("修改指令节点", true)
        oldType := this._ParseNodeCommand(this.cmdNodes[id].CurCMD).type
        this.cmdNodes[id].CurCMD := cmd
        dEdit := this._ParseNodeCommand(cmd)
        if (oldType != dEdit.type || (previousSearchMode >= 0 && dEdit.HasOwnProp("searchMode") && previousSearchMode != dEdit.searchMode)) {
            this._CaptureTopLevelSuccessorLinks()
            this._Render()
            return
        }
        if (dEdit.HasOwnProp("promptType")) {
            this.ui.Update("Title_" id, "Text", this._NodeTitleText(dEdit))
            this.ui.Update("PromptKind_" id, "Text", GetLang(dEdit.promptType))
            this._SaveGraphAndNotifyParent()
            return
        }
        ; 搜索/搜索Pro：就地刷新内联字段与分支节点内容，避免整窗重建（闪烁/窗口被销毁）
        if (dEdit.type == GetLang("搜索All") || dEdit.type == GetLang("搜索") || dEdit.type == GetLang("搜索Pro") || dEdit.type == GetLang("搜索Combo")) {
            this._RefreshSearchNode(id, dEdit)
            this._SaveGraphAndNotifyParent()
            return
        }
        if (dEdit.type == GetLang("输入")) {
            this._RefreshInputNode(id, dEdit)
            this._SaveGraphAndNotifyParent()
            return
        }
        if (dEdit.type == GetLang("输出")) {
            this._RefreshOutputNode(id, dEdit)
            this._SaveGraphAndNotifyParent()
            return
        }
        if (this._IsFormalNodeType(dEdit.type)) {
            ; 形式化节点：优先就地刷新内联控件值（避免整窗 _Render 闪烁）；
            ; 未覆盖的类型回退到整体重建（从指令配置读取，保证字段/显隐完全同步）。
            if (this._RefreshFormalInline(id, dEdit)) {
                this._SaveGraphAndNotifyParent()
                return
            }
            this._CaptureTopLevelSuccessorLinks()
            this._Render()
            return
        }
        ; 注入的简要节点无法就地刷新 → 重建为完整内联节点
        if (this.injected.Has(id)) {
            this._CaptureTopLevelSuccessorLinks()
            this._Render()
            return
        }
        if (this.ui != "") {
            d := this._ParseNodeCommand(cmd)
            this.ui.Update("Title_" id, "Text", this._NodeTitleText(d))
            if (d.type == GetLang("间隔")) {
                this.ui.Update("ITypeCmb_" id, "SelectedIndex", this._IntervalTypeIndex(d.itype))
                this.ui.Update("Time_" id, "Text", VariableNumberText(d.time))
                this.ui.Update("Time2_" id, "Text", VariableNumberText(d.time2))
                this._RefreshIntervalVisibility(id)
            }
            else if (d.type == GetLang("按键")) {
                this.ui.Update("KeyName_" id, "Text", d.key)
                this.ui.Update("TypeCmb_" id, "Text", d.ktype)
                this.ui.Update("Hold_" id, "Text", d.hold)
                this.ui.Update("Count_" id, "Text", d.count)
                this.ui.Update("Inter_" id, "Text", d.inter)
                this._RefreshKeyVisibility(id)
            }
            else if (d.type == GetLang("手柄")) {
                this.ui.Update("JoySum_" id, "Text", this._JoyCmdSummary(d))
                try this.ui.Update("TypeCmb_" id, "Text", d.ktype)
                try this.ui.Update("Hold_" id, "Text", d.hold)
                try this.ui.Update("Count_" id, "Text", d.count)
                try this.ui.Update("Inter_" id, "Text", d.inter)
                this._RefreshKeyVisibility(id)
            }
            else if (IsMoveCmd(d.type)) {
                this.ui.Update("PosX_" id, "Text", d.posx)
                this.ui.Update("PosY_" id, "Text", d.posy)
                this.ui.Update("Speed_" id, "Text", d.speed)
                this.ui.Update("ModeCmb_" id, "SelectedIndex", this._MoveModeIndex(d.mode))
                this._RefreshMoveVisibility(id)
            }
            else if (IsDeltaMoveCmd(d.type)) {
                this.ui.Update("DPosX_" id, "Text", VariableNumberText(d.posx))
                this.ui.Update("DPosY_" id, "Text", VariableNumberText(d.posy))
                this.ui.Update("DCount_" id, "Text", VariableNumberText(d.HasOwnProp("count") && d.count != "" ? d.count : "1"))
                this.ui.Update("DInterval_" id, "Text", VariableNumberText(d.HasOwnProp("interval") && d.interval != "" ? d.interval : "0"))
            }
            else if (IsMoveProCmd(d.type)) {
                data := this._MMProData(id)
                if (data != "") {
                    this.ui.Update("MPPosX_" id, "Text", VariableNumberText(data.PosVarX))
                    this.ui.Update("MPPosY_" id, "Text", VariableNumberText(data.PosVarY))
                    this.ui.Update("MPSpeed_" id, "Text", data.Speed)
                    this.ui.Update("MPActionCmb_" id, "SelectedIndex", this._MMProActionIndex(data.ActionType, data.MouseMoveMode))
                    this.ui.Update("MPModeCmb_" id, "SelectedIndex", this._MoveModeIndex(data.MouseMoveMode))
                    this.ui.Update("MPHuman_" id, "IsChecked", (ObjHasOwnProp(data, "IsHumanMouse") && (data.IsHumanMouse == 1 || data.IsHumanMouse == "1")) ? "True" : "False")
                    this.ui.Update("MPCount_" id, "Text", ObjHasOwnProp(data, "Count") ? data.Count : 1)
                    this.ui.Update("MPInterval_" id, "Text", ObjHasOwnProp(data, "Interval") ? data.Interval : 1000)
                    this._RefreshMMProVisibility(id)
                }
            }
        }
        this._SaveGraphAndNotifyParent()
    }

    ; 搜索/搜索Pro 完整编辑器确定后：就地刷新内联字段、显隐与真/假分支节点内容（不重建窗口）
    _RefreshSearchNode(id, d) {
        if (this.ui == "")
            return
        if (d.type == GetLang("搜索All")) {
            this.ui.Update("Title_" id, "Text", this._NodeTitleText(d))
            this._RefreshBranchBody(id, true)
            this._RefreshBranchBody(id, false)
            return
        }
        if (d.type == GetLang("搜索Combo")) {
            this.ui.Update("Title_" id, "Text", this._NodeTitleText(d))
            sat := d.HasOwnProp("satisfyCount") ? d.satisfyCount : -1
            this.ui.Update("SSat_" id, "Text", (sat == -1 || sat == "-1") ? GetLang("全部") : "" sat)
            cnt := d.HasOwnProp("searchCount") ? d.searchCount : 1
            this.ui.Update("SCount_" id, "Text", (cnt == -1 || cnt == "-1") ? GetLang("无限") : "" cnt)
            ma := CmdEnumMouseAct(d.HasOwnProp("mouseAction") ? d.mouseAction : "移动至目标")
            maIdx := ma == "无动作" ? 0 : (ma == "移动至目标" ? 1 : 2)
            this.ui.Update("SActCmb_" id, "SelectedIndex", maIdx)
            this._RefreshBranchBody(id, true)
            this._RefreshBranchBody(id, false)
            return
        }
        isPro := (d.type == GetLang("搜索Pro"))
        maxType := isPro ? 6 : 3
        st := CmdEnumSearch(d.HasOwnProp("searchType") ? d.searchType : "屏幕图片")
        this.ui.Update("Title_" id, "Text", this._NodeTitleText(d))
        this.ui.Update("STypeCmb_" id, "SelectedIndex", CmdEnumIndex(st, isPro ? CmdEnumSearchNames() : ["屏幕图片", "屏幕颜色", "屏幕文本"]))
        this.ui.Update("SColor_" id, "Text", d.HasOwnProp("searchColor") ? d.searchColor : "FFFFFF")
        this.ui.Update("SText_" id, "Text", d.HasOwnProp("searchText") ? d.searchText : "")
        imgPath := d.HasOwnProp("searchImagePath") ? d.searchImagePath : ""
        ; 搜索Pro：完整路径（过长左侧 ...）；普通搜索仍只显示文件名
        if (isPro)
            this._SetSearchImgDisplay(id, imgPath)
        else
            this.ui.Update("SImg_" id, "Text", imgPath != "" ? RegExReplace(imgPath, ".*\\", "") : GetLang("未设置"))
        this.ui.Update("SStartX_" id, "Text", VariableNumberText(d.HasOwnProp("startPosX") ? d.startPosX : 0))
        this.ui.Update("SStartY_" id, "Text", VariableNumberText(d.HasOwnProp("startPosY") ? d.startPosY : 0))
        this.ui.Update("SEndX_" id, "Text", VariableNumberText(d.HasOwnProp("endPosX") ? d.endPosX : A_ScreenWidth))
        this.ui.Update("SEndY_" id, "Text", VariableNumberText(d.HasOwnProp("endPosY") ? d.endPosY : A_ScreenHeight))
        ma := CmdEnumMouseAct(d.HasOwnProp("mouseAction") ? d.mouseAction : "移动至目标")
        maIdx := isPro ? (ma == "无动作" ? 0 : (ma == "移动至目标" ? 1 : 2)) : CmdEnumIndex(ma, CmdEnumMouseActNames())
        this.ui.Update("SActCmb_" id, "SelectedIndex", maIdx)
        ; 搜索Pro 专属字段同步
        if (isPro) {
            this.ui.Update("SWin_" id, "Text", d.HasOwnProp("winInfo") ? d.winInfo : "")
            cnt := d.HasOwnProp("searchCount") ? d.searchCount : 1
            this.ui.Update("SCount_" id, "Text", (cnt == -1 || cnt == "-1") ? GetLang("无限") : "" cnt)
            this.ui.Update("SInterval_" id, "Text", d.HasOwnProp("searchInterval") ? d.searchInterval : 1000)
            this.ui.Update("SSpeed_" id, "Text", d.HasOwnProp("speed") ? d.speed : 90)
            this.ui.Update("SClick_" id, "Text", d.HasOwnProp("clickCount") ? d.clickCount : 1)
            this.ui.Update("SResTog_" id, "IsChecked", (d.HasOwnProp("resultToggle") && (d.resultToggle == 1 || d.resultToggle == "1")) ? "True" : "False")
            this.ui.Update("SResName_" id, "Text", d.HasOwnProp("resultSaveName") ? d.resultSaveName : "")
            this.ui.Update("SResTrue_" id, "Text", d.HasOwnProp("trueValue") ? d.trueValue : 1)
            this.ui.Update("SResFalse_" id, "Text", d.HasOwnProp("falseValue") ? d.falseValue : 0)
            this.ui.Update("SCoordTog_" id, "IsChecked", (d.HasOwnProp("coordToggle") && (d.coordToggle == 1 || d.coordToggle == "1")) ? "True" : "False")
            this.ui.Update("SCoordX_" id, "Text", d.HasOwnProp("coordXName") ? d.coordXName : "")
            this.ui.Update("SCoordY_" id, "Text", d.HasOwnProp("coordYName") ? d.coordYName : "")
        }
        this._RefreshSearchVisibility(id)
        ; TrueMacro/FalseMacro 可能在搜索编辑器中被修改，刷新分支节点内容
        this._RefreshBranchBody(id, true)
        this._RefreshBranchBody(id, false)
    }

    ; ----------------------------------------------------------------- 生成/回写

    ; 回写：图形宏以「开始节点(MacroGraphStartNode) 的 SerialStr」作为入口引用写回 MacroArr
    ; _flushSilent：打开编辑器前 Flush Formal 时跳过，避免批量回写主宏
    _SaveGraphAndNotifyParent() {
        if (this.HasOwnProp("_flushSilent") && this._flushSilent)
            return
        this._SerializeAllInlineBranches()   ; 内联展开的分支：把当前编辑就地回写 TrueMacro/FalseMacro
        ; 先落盘图结构再通知父级：否则父级刷新会读到空/旧分支
        if (this.graph != "")
            this._SaveGraph()
        else
            this._CaptureTopLevelSuccessorLinks()
        if (this.SureBtnAction == "")
            return
        action := this.SureBtnAction
        action(this.startSerial)
    }


    ; ----------------------------------------------------------------- 辅助

    _KeyActionNames() => CmdEnumKeyActDisplayNames()

    _KeyActionIndex(ktype) {
        return CmdEnumKeyActDisplayIndex(ktype)
    }

    _NewId() {
        this.seq += 1
        return "Cmd" this.seq
    }
}

; ============================================================================
; 职能拆分：MacroGraphGui 体量过大，按职责把方法分拆到 MacroGraph\ 子文件中。
; 每个子文件用一个 *Mixin 类「装」对应方法（方法体保持原样、this 仍为 MacroGraphGui 实例），
; 再通过 _GraftMacroGraphMixin 把这些方法嫁接到 MacroGraphGui.Prototype 上。
; mixin 类本身从不实例化，仅作方法容器。
; ============================================================================

; 把 mixin 类原型上的方法（跳过 __Class/__Init/__New 等元属性）逐个嫁接到 MacroGraphGui.Prototype。
_GraftMacroGraphMixin(mixinClass) {
    proto := MacroGraphGui.Prototype
    src := mixinClass.Prototype
    for name in src.OwnProps() {
        if (SubStr(name, 1, 2) == "__")
            continue
        proto.DefineProp(name, src.GetOwnPropDesc(name))
    }
}

#Include MacroGraphData.ahk
#Include MacroGraphHandlers.ahk
#Include MacroGraphBranch.ahk
#Include MacroGraphNodeUI.ahk
#Include MacroGraphFormal.ahk
#Include MacroGraphFormalHandlers.ahk
#Include MacroGraphIfPro.ahk
#Include MacroGraphEvents.ahk
#Include MacroGraphEdit.ahk
#Include MacroGraphMenu.ahk
#Include MacroGraphConnections.ahk
#Include MacroGraphInline.ahk
