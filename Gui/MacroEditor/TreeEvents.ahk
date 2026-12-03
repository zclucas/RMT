
    InitMacroText(MacroStr) {
        this.MacroEditTextCon.Visible := this.EditModeCon.Value == 2

        content := RegExReplace(MacroStr, "[,，⫶]", "`n")
        ; 先更新干净基线再写值：写值会同步触发 TextChanged，顺序反了的话
        ; 回调里比对到的还是上一个宏的快照，会被误判成「有未保存修改」。
        this._cleanSnapshot := content
        this.MacroEditTextCon.Value := content
    }

    ShowContextMenu(ctrl, item, isRightClick, x, y) {
        if (item == 0)
            return

        ; 检查配置是否变化，若变化则废弃缓存重建
        genCfg := MainSoftData.HasProp("GeneralContextMenu") ? MainSoftData.GeneralContextMenu : ""
        if (this._lastGenCfg != genCfg)
            this.ContextMenu := ""

        if (this.ContextMenu == "") {
            this._lastGenCfg := genCfg
            this.ContextMenu := Menu()
            this.ContextMenu.IsSkip := true
            this.ContextMenu.IsDebug := true

            ; 构建插入指令子菜单（固定）
            insertSubMenu := Menu()
            for index, value in this.CMDStrArr {
                insertSubMenu.Add(value, this.ContentMenuHandler.Bind(this, "Next_" value))
                insertSubMenu.SetIcon(value, this.CMDIconFileArr[index])
            }

            ; 从配置加载顺序，若无则使用默认顺序
            genKeys := (genCfg != "") ? StrSplit(genCfg, ",") : ["Edit", "Skip", "Debug", "Separator", "Insert", "Separator", "Copy", "SharedCopy", "Paste", "Separator", "Delete"]

            for k in genKeys {
                switch k {
                    case "Separator":
                        this.ContextMenu.Add()
                    case "Edit":
                        this.ContextMenu.Add(GetLang("编辑"), (*) => this.ContentMenuHandler(GetLang("编辑")))
                    case "Skip":
                        this.ContextMenu.Add(GetLang("跳过指令"), (*) => this.ContentMenuHandler("Skip"))
                    case "Debug":
                        this.ContextMenu.Add(GetLang("调试起点"), (*) => this.ContentMenuHandler("Debug"))
                    case "Insert":
                        this.ContextMenu.Add(GetLang("插入指令"), insertSubMenu)
                    case "Copy":
                        this.ContextMenu.Add(GetLang("复制"), (*) => this.ContentMenuHandler(GetLang("复制")))
                    case "SharedCopy":
                        this.ContextMenu.Add(GetLang("共享复制"), (*) => this.ContentMenuHandler("SharedCopy"))
                    case "Paste":
                        this.ContextMenu.Add(GetLang("粘贴"), (*) => this.ContentMenuHandler(GetLang("粘贴")))
                    case "Delete":
                        this.ContextMenu.Add(GetLang("删除"), (*) => this.ContentMenuHandler(GetLang("删除")))
                }
            }
        }

        ; 检查分支菜单配置是否变化
        branchCfg := MainSoftData.HasProp("BranchContextMenu") ? MainSoftData.BranchContextMenu : ""
        if (this._lastBranchCfg != branchCfg)
            this.BranchContextMenu := ""

        if (this.BranchContextMenu == "") {
            this._lastBranchCfg := branchCfg
            this.BranchContextMenu := Menu()

            ; 构建添加指令子菜单（固定）
            addSubMenu := Menu()
            for index, value in this.CMDStrArr {
                addSubMenu.Add(value, this.ContentMenuHandler.Bind(this, "Add_" value))
                addSubMenu.SetIcon(value, this.CMDIconFileArr[index])
            }

            ; 从配置加载顺序
            branchKeys := (branchCfg != "") ? StrSplit(branchCfg, ",") : ["Add", "Separator", "BranchCopy", "BranchSharedCopy", "Paste", "Separator", "Delete"]

            for k in branchKeys {
                switch k {
                    case "Separator":
                        this.BranchContextMenu.Add()
                    case "Add":
                        this.BranchContextMenu.Add(GetLang("添加指令"), addSubMenu)
                    case "BranchCopy":
                        this.BranchContextMenu.Add(GetLang("复制"), (*) => this.ContentMenuHandler("BranchCopy"))
                    case "BranchSharedCopy":
                        this.BranchContextMenu.Add(GetLang("共享复制"), (*) => this.ContentMenuHandler("BranchSharedCopy"))
                    case "Paste":
                        this.BranchContextMenu.Add(GetLang("粘贴"), (*) => this.ContentMenuHandler(GetLang("粘贴")))
                    case "Delete":
                        this.BranchContextMenu.Add(GetLang("删除"), (*) => this.ContentMenuHandler(GetLang("删除")))
                }
            }
        }

        ; 右鍵只設定「右鍵操作目標」，絕對不改變目前多選狀態。
        ; MultiSelectItems / TreeView Select 狀態都保持原樣。
        this.CurItemID := item
        itemText := this.MacroTreeViewCon.GetText(this.CurItemID)
        cleanItemText := CmdStripCurPos(itemText)
        isCondi := SubStr(cleanItemText, 1, StrLen(GetLang("条件"))) == GetLang("条件")
        ; 清理→前缀用于菜单状态判断（→是运行时临时标记，不影响逻辑状态）
        if (cleanItemText == "" || SubStr(cleanItemText, 1, 1) == "⎖")
            return
        else if (itemText == GetLang("真") || itemText == GetLang("假") || itemText == GetLang("循环体") || isCondi) {
            this.BranchContextMenu.Show(x, y)
        }
        else {
            CurSkipMenuText := this.ContextMenu.IsSkip ? GetLang("跳过指令") : GetLang("取消跳过")
            SkipMenuText := SubStr(cleanItemText, 1, 2) == "🚫" ? GetLang("取消跳过") : GetLang("跳过指令")
            if (CurSkipMenuText != SkipMenuText) {
                this.ContextMenu.Rename(CurSkipMenuText, SkipMenuText)
                this.ContextMenu.IsSkip := !this.ContextMenu.IsSkip
            }

            CurDebugMenuText := this.ContextMenu.IsDebug ? GetLang("调试起点") : GetLang("取消调试起点")
            DebugMenuText := CmdIsDebug(cleanItemText) ? GetLang("取消调试起点") : GetLang("调试起点")
            if (CurDebugMenuText != DebugMenuText) {
                this.ContextMenu.Rename(CurDebugMenuText, DebugMenuText)
                this.ContextMenu.IsDebug := !this.ContextMenu.IsDebug
            }

            this.ContextMenu.Show(x, y)
        }
    }

    _OnHotkey(key) {
        ; 去掉 ~ / $ 前缀后再比较（$ 用于防止 Send 再次触发自身热键）
        rawKey := key
        key := LTrim(key, "~$")
        ; Alt+F4：引擎的 Closing 是 C# 侧异步上报、AHK 无法取消，必须在这里先拦下，
        ; 统一走与标题栏 X 相同的未保存确认。
        if (StrLower(key) == "!f4") {
            this.OnCancelClick("", "", "")
            return
        }
        ; 窗口热键会拦截编辑键，输入框聚焦时将按键交还给 WPF。
        if (this._PassEditKeyToTextInput(key)) {
            Send(key == "Delete" ? "{Delete}" : key)
            return
        }
        if (this._sideMode && !this._sideActive) {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && (!MyMainWin.aiAssistOpen || MyMainWin.sidePanelMode != "逻辑树"))
                return
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin._sideTree)) {
                ed := MyMainWin._sideTree.ActiveEditor()
                if (IsObject(ed) && ed != this) {
                    ed._OnHotkey(rawKey)
                    return
                }
            }
            return
        }
        if (this._sideMode && IsSet(MyMainWin) && IsObject(MyMainWin) && (!MyMainWin.aiAssistOpen || MyMainWin.sidePanelMode != "逻辑树"))
            return
        if (StrLower(key) == StrLower(this._GetContinueHotkey()))
            this.MenuHandler(this._ContinueLabel())
        else if (StrLower(key) == StrLower(this._GetStepOverHotkey()))
            this.MenuHandler(this._StepOverLabel())
        else if (StrLower(key) == StrLower(this._GetStepIntoHotkey()))
            this.MenuHandler(this._StepIntoLabel())
        else if (StrLower(key) == StrLower(this._GetStepOutHotkey()))
            this.MenuHandler(this._StepOutLabel())
        else if (StrLower(key) == StrLower(this._GetRunToCursorHotkey()))
            this.MenuHandler(this._RunToCursorLabel())
        else if (StrLower(key) == StrLower(this._GetToggleSkipHotkey()))
            this.MenuHandler(this._ToggleSkipLabel())
        else if (StrLower(key) == StrLower(this._GetRunAllHotkey()))
            this.MenuHandler(this._DebugRunLabel())
        else if (key == "Delete") {
            this.OnDeleteCmd()
        }
        else if (key == "^c") {
            ; 逻辑树模式：复制选中指令；文本模式：交还编辑框原生复制
            ; 非透传（无 ~）会吞掉按键，避免树控件收到 Ctrl+C 后响铃
            if (!this.MacroTreeViewCon.Visible)
                Send("^c")
            else if (this.CurItemID)
                this.ContentMenuHandler(GetLang("复制"))
        }
        else if (key == "^v") {
            if (!this.MacroTreeViewCon.Visible)
                Send("^v")
            else
                ; 空树/无选中时也允许粘贴到根层
                this.ContentMenuHandler(GetLang("粘贴"))
        }
        else if (key == "^z") {
            ; 文本模式：交还编辑框原生撤销；逻辑树模式：走快照撤销栈
            if (!this.MacroTreeViewCon.Visible)
                Send("^z")
            else
                this.Undo()
        }
        else if (key == "^y") {
            if (!this.MacroTreeViewCon.Visible)
                Send("^y")
            else
                this.Redo()
        }
    }

    _PassEditKeyToTextInput(key) {
        if (key != "^c" && key != "^v" && key != "^z" && key != "^y" && key != "Delete")
            return false
        return IsObject(this.ui) && this.ui.Query("Window>FocusEditable") == "1"
    }

    OnSoftKey(key, isDown) {
        if (!isDown)
            return

        if (StrLower(key) == StrLower(this._GetContinueHotkey()))
            this.MenuHandler(this._ContinueLabel())
        if (StrLower(key) == StrLower(this._GetStepIntoHotkey()))
            this.MenuHandler(this._StepIntoLabel())
        if (key == "delete") {
            try {
                focusedHwnd := DllCall("GetFocus", "Ptr")
                if (focusedHwnd = this.MacroTreeViewCon.hwnd)
                    this.OnDeleteCmd()
            }
        }
    }

    ; 从事件 state 读坐标。优先用绑定控件本地 DIP（控件名键），DragCoords 是窗口坐标，侧栏树偏移后不能拿来做 HitTest。
    _EventCoord(state, ctrlName) {
        coord := ""
        if (IsObject(state) && ctrlName != "" && state.Has(ctrlName)) {
            coord := state[ctrlName]
            if (ctrlName == this.treeName && state.Has("DragCoords")) {
                lp := StrSplit(coord, ",")
                wp := StrSplit(state["DragCoords"], ",")
                if (lp.Length == 2 && wp.Length == 2 && IsNumber(Trim(lp[1])) && IsNumber(Trim(lp[2])) && IsNumber(Trim(wp[1])) && IsNumber(Trim(wp[2])))
                    this._treeOffset := {x: Number(Trim(wp[1])) - Number(Trim(lp[1])), y: Number(Trim(wp[2])) - Number(Trim(lp[2]))}
            }
        } else if (IsObject(state) && state.Has("DragCoords"))
            coord := state["DragCoords"]
        if (coord == "")
            return ""
        parts := StrSplit(coord, ",")
        if (parts.Length != 2)
            return ""
        return Trim(parts[1]) ";" Trim(parts[2])
    }

    ; 命中测试（坐标相对 ctrlName），返回 "tag|top/bottom" 或 ""
    _HitTest(ctrlName, coord) {
        if (!IsObject(this.ui) || coord == "")
            return ""
        return this.ui.Query(ctrlName ">HitTest:" coord)
    }

    _ApplyTreeDoubleClick() {
        state := this._dblState
        this._dblState := ""
        if (!IsObject(state))
            return
        this._OnTreeDoubleClick(state, "", "")
    }

    ; WPF 树双击：命中测试定位节点打开编辑器；WPF 默认双击展开/折叠，定向还原到双击前状态（不整树重渲染）
    _OnTreeDoubleClick(state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        coord := this._EventCoord(state, this.treeName)
        if (coord == "")
            return
        ; 只有完整命中结果才能区分箭头、普通行与分栏内节点。
        tagSlot := (IsObject(state) && state.Has("HitTag")) ? String(state["HitTag"]) : ""
        ; 原生事件的裸 Tag 不含箭头/分栏信息，延迟回调中补取完整命中结果。
        if (!InStr(tagSlot, "|"))
            tagSlot := this._HitTest(this.treeName, coord)
        if (tagSlot == "")
            return
        hit := this._ResolveHit(tagSlot, coord)
        itemID := hit.id
        if (itemID == "")
            return
        ; 点在展开箭头上：只折叠，不打开编辑器；叶子无子节点则正常打开编辑器
        if (hit.expander && this.MacroTreeViewCon.GetChild(itemID) != 0)
            return
        this.OnDoubleClick(this.MacroTreeViewCon, itemID)
    }

    ; WPF 树左键按下：只负责双击与点选，拖拽已交给引擎（见 _BindTreeInteractionEvents 的 TreeDrag）
    _OnTreePreviewLeftDown(state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        ; 双击：打开编辑器（C# 已对树条目双击置 Handled，阻止展开/折叠切换）
        clickCount := 1
        if (IsObject(state) && state.Has("ClickCount")) {
            cc := state["ClickCount"]
            if (IsNumber(cc))
                clickCount := Integer(cc)
        }
        if (clickCount >= 2) {
            ; 命中测试要查引擎，不能在事件回调里同步做，转伪线程
            this._dblState := state
            SetTimer(this._dblTick, -1)
            return
        }
        ; 点选：延后一拍，等 ListBox 完成原生选中后再做多选/分栏按钮处理
        this._treeClickCoord := this._EventCoord(state, this.treeName)
        ; 保存事件携带的命中结果，在延迟回调中按需补齐箭头及分栏信息。
        this._treeDownHit := (IsObject(state) && state.Has("HitTag")) ? String(state["HitTag"]) : ""
        SetTimer(ObjBindMethod(this, "_ProcessTreeLeftClick"), -20)
    }

    ; 左面板按钮按下：把"拖的是哪条指令"交给引擎，由引擎在窗口内跟手并在松手时回报落点
    _OnPanelDragStart(guiInstance, displayName, iconPath, state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        this._extDragGui := guiInstance
        this._isDragging := true
        this._StartDragHoverTimer()
        ; value = 目标树名|幽灵文本|图标路径|插入线名|幽灵名|幽灵文本名|幽灵图标名
        try this.ui.Update("Window", "TreeDragExternal"
            , this.treeName "|" displayName "|" iconPath "|" this.insertLineName "|" this.dragGhostName "|" this.dragGhostTxtName "|" this.dragGhostImgName)
    }

    ; ==== 拖拽结果（命中/插入线/幽灵都在引擎内跑完，这里只落模型）====

    _OnTreeDragStartNative(state, ctrl, event) {
        this._isDragging := true
        this._StartDragHoverTimer()
        ; 拖拽期间禁整棵重建：树一重建，源行和落点就都对不上了
        if (IsObject(this.MacroTreeViewCon))
            this.MacroTreeViewCon._suppressRender := true
    }

    _OnTreeDragCancelNative(state, ctrl, event) {
        this._isDragging := false
        this._StopDragHoverTimer()
        this._ClearGhostBranches()
        if (IsObject(this.MacroTreeViewCon))
            this.MacroTreeViewCon._suppressRender := false
    }

    ; 复位拖拽态：窗口关闭/重建等路径会调。引擎侧由它自己的 Up/Cancel 收尾，
    ; 这里只把可能遗留的插入线和幽灵收掉，免得下次开窗看到残影。
    _DragEndReset() {
        this._isDragging := false
        this._StopDragHoverTimer()
        this._ClearGhostBranches()
        if (IsObject(this.ui)) {
            try this.ui.Update(this.insertLineName, "Visibility", "Collapsed")
            try this.ui.Update(this.dragGhostName, "IsOpen", "False")
        }
    }

    _StartDragHoverTimer() {
        if (!this.HasOwnProp("_dragHoverTimer") || !IsObject(this._dragHoverTimer))
            this._dragHoverTimer := ObjBindMethod(this, "_OnDragHoverTick")
        SetTimer(this._dragHoverTimer, 60)
    }

    _StopDragHoverTimer() {
        if (this.HasOwnProp("_dragHoverTimer") && IsObject(this._dragHoverTimer))
            SetTimer(this._dragHoverTimer, 0)
    }

    _OnDragHoverTick() {
        if (!this.HasOwnProp("_isDragging") || !this._isDragging || !IsObject(this.MacroTreeViewCon) || !IsObject(this.ui)) {
            this._StopDragHoverTimer()
            return
        }
        if (!GetKeyState("LButton", "P")) {
            this._StopDragHoverTimer()
            return
        }
        pt := Buffer(8, 0)
        DllCall("GetCursorPos", "Ptr", pt)
        hwnd := this.Hwnd()
        if (!hwnd)
            return
        DllCall("ScreenToClient", "Ptr", hwnd, "Ptr", pt)
        dpi := DllCall("GetDpiForWindow", "Ptr", hwnd, "UInt")
        scale := dpi > 0 ? dpi / 96.0 : 1.0
        winX := NumGet(pt, 0, "Int") / scale
        winY := NumGet(pt, 4, "Int") / scale
        offX := this.HasOwnProp("_treeOffset") ? this._treeOffset.x : 0
        offY := this.HasOwnProp("_treeOffset") ? this._treeOffset.y : 0
        coord := Format("{:.1f};{:.1f}", winX - offX, winY - offY)
        tagSlot := this._HitTest(this.treeName, coord)
        hit := this._ResolveHit(tagSlot)
        hitId := hit.id
        activeCondId := this.HasOwnProp("_activeGhostCondId") ? this._activeGhostCondId : ""
        resolvedCondId := hitId != "" ? this._FindEnclosingConditionNode(hitId) : ""

        if (activeCondId != "") {
            if (resolvedCondId == activeCondId || (hitId != "" && this._IsGhostBranchId(hitId))) {
                this._ghostMissTicks := 0
                this._hoverCandCondId := ""
                return
            }
            this._ghostMissTicks := (this.HasOwnProp("_ghostMissTicks") ? this._ghostMissTicks : 0) + 1
            if (this._ghostMissTicks < 3)
                return
            this._ClearGhostBranches()
        }

        if (resolvedCondId == "") {
            this._hoverCandCondId := ""
            return
        }

        ; 候选条件节点：150ms 悬停防抖，避免快速划过时频繁增删闪烁
        if (!this.HasOwnProp("_hoverCandCondId") || this._hoverCandCondId != resolvedCondId) {
            this._hoverCandCondId := resolvedCondId
            this._hoverCandAt := A_TickCount
            return
        }
        if (A_TickCount - this._hoverCandAt < 150)
            return

        this._ShowGhostBranchesForCondition(resolvedCondId)
    }

    _FindEnclosingConditionNode(itemId) {
        cur := itemId
        while (cur) {
            cmdStr := ""
            try cmdStr := this.MacroTreeViewCon.GetText(cur)
            if (cmdStr != "") {
                cmdText := StrSplit(cmdStr, "_")[1]
                if (SubStr(cmdText, 1, 2) != "🚫") {
                    Cmd := GetCommandKey(GetCmdOnlyText(cmdText))
                    if (Cmd == "循环" || Cmd == "如果" || Cmd == "如果Pro" || Cmd == "搜索" || Cmd == "搜索Pro" || Cmd == "搜索All" || Cmd == "搜索Combo")
                        return cur
                }
            }
            cur := this.MacroTreeViewCon.GetParent(cur)
        }
        return ""
    }

    _IsGhostBranchId(itemId) {
        if (itemId == "" || !this.HasOwnProp("_ghostBranchIds") || !IsObject(this._ghostBranchIds))
            return false
        for _, id in this._ghostBranchIds {
            if (id == itemId)
                return true
        }
        return false
    }

    _PromoteGhostBranch(itemId) {
        if (itemId == "" || !this.HasOwnProp("_ghostBranchIds") || !IsObject(this._ghostBranchIds))
            return
        for idx, id in this._ghostBranchIds {
            if (id == itemId) {
                if (this.MacroTreeViewCon.nodes.Has(itemId))
                    this.MacroTreeViewCon.nodes[itemId].dropTarget := false
                this._ghostBranchIds.RemoveAt(idx)
                return
            }
        }
    }

    _ClearGhostBranches() {
        if (this.HasOwnProp("_ghostBranchIds") && IsObject(this._ghostBranchIds)) {
            for _, id in this._ghostBranchIds {
                try this.MacroTreeViewCon.Delete(id)
            }
        }
        this._ghostBranchIds := []
        this._activeGhostCondId := ""
        this._ghostMissTicks := 0
        this._hoverCandCondId := ""
        this._hoverCandAt := 0
    }

    _ShowGhostBranchesForCondition(condId) {
        cmdStr := ""
        try cmdStr := this.MacroTreeViewCon.GetText(condId)
        if (cmdStr == "")
            return
        cmdText := StrSplit(cmdStr, "_")[1]
        if (SubStr(cmdText, 1, 2) == "🚫")
            return
        Cmd := GetCommandKey(GetCmdOnlyText(cmdText))
        IsSearch := Cmd == "搜索" || Cmd == "搜索Pro"
            || Cmd == "搜索All" || Cmd == "搜索Combo"
        IsIf := Cmd == "如果"
        IsIfPro := Cmd == "如果Pro"
        IsLoop := Cmd == "循环"
        if (!IsSearch && !IsIf && !IsIfPro && !IsLoop)
            return

        Data := GetMacroCMDData(GetCmdStr(cmdText))
        if (!IsObject(Data))
            return

        ; 移出最后一条指令后，空容器仍在树中，复用它而不再追加临时分支。
        branches := Map()
        child := this.MacroTreeViewCon.GetChild(condId)
        while (child) {
            branches[this.MacroTreeViewCon.GetText(child)] := child
            child := this.MacroTreeViewCon.GetNext(child)
        }
        added := []
        if (IsIf || IsSearch) {
            if (Data.TrueMacro == "" && !branches.Has(GetLang("真"))) {
                TrueRoot := this.MacroTreeViewCon.Add(
                    GetLang("真"), condId, "First " this.GetCmdIconStr(GetLang("真")), true)
                if (TrueRoot)
                    added.Push(TrueRoot)
            }
            if (Data.FalseMacro == "" && !branches.Has(GetLang("假"))) {
                FalseRoot := this.MacroTreeViewCon.Add(
                    GetLang("假"), condId, this.GetCmdIconStr(GetLang("假")), true)
                if (FalseRoot)
                    added.Push(FalseRoot)
            }
        } else if (IsIfPro) {
            if (Data.DefaultMacro == "" && !branches.Has(GetLang("条件：以上都不是"))) {
                CondiRoot := this.MacroTreeViewCon.Add(
                    GetLang("条件：以上都不是"), condId, this.GetCmdIconStr(GetLang("条件")), true)
                if (CondiRoot)
                    added.Push(CondiRoot)
            }
        }

        if (added.Length > 0) {
            this._activeGhostCondId := condId
            this._ghostBranchIds := added
        }
        this.MacroTreeViewCon.ExpandDropTarget(condId)
    }

    ; 树内拖拽：payload = "source|target|slot"
    _OnTreeDropCommitted(state, ctrl, event) {
        raw := IsObject(state) && state.Has("TreeDrop") ? state["TreeDrop"] : ""
        parts := raw == "" ? [] : StrSplit(raw, "|")
        target := parts.Length >= 2 ? parts[2] : ""
        ; 先校验再保留临时分支，拖进自身或后代时应完整撤掉落点。
        canMove := parts.Length >= 2 && this._CanMoveTreeNodeTo(parts[1], target)
        if (canMove)
            this._PromoteGhostBranch(target)
        this._OnTreeDragCancelNative(state, ctrl, event)
        if (canMove)
            this._MoveTreeNodeTo(parts[1], target, parts.Length >= 3 ? parts[3] : "")
    }

    ; 左侧指令拖进树：payload = "|target|slot"（source 为空），落点决定插入方式
    _OnTreeDropExternal(state, ctrl, event) {
        raw := IsObject(state) && state.Has("TreeDropExternal") ? state["TreeDropExternal"] : ""
        ; 拖拽已落定，吞掉紧随其后的那次 Click，否则会再开一次「新增指令」
        this._dragCancelledAt := A_TickCount
        parts := raw == "" ? [] : StrSplit(raw, "|")
        target := parts.Length >= 2 ? parts[2] : ""
        slot := parts.Length >= 3 ? parts[3] : ""
        this._PromoteGhostBranch(target)
        this._OnTreeDragCancelNative(state, ctrl, event)
        gui := this._extDragGui
        this._extDragGui := ""
        if (!IsObject(gui))
            return
        this.CurItemID := target
        if (target == "") {
            this.OnOpenSubGui(gui, 1)
            return
        }
        text := this.MacroTreeViewCon.GetText(target)
        if (SubStr(CmdStripCurPos(text), 1, 1) == "⎖")
            return
        if (this.IsContainerNode(text)) {
            this.OnOpenSubGui(gui, 5)
        } else {
            this.OnOpenSubGui(gui, slot == "top" ? 3 : 4)
        }
    }

    ; 松手前统一校验，避免无效目标或自身后代落点留下临时分支。
    _CanMoveTreeNodeTo(source, target) {
        tree := this.MacroTreeViewCon
        if (source == "" || !tree.nodes.Has(source) || this._IsImmovableNode(tree.GetText(source)))
            return false
        if (target == "")
            return true
        if (!tree.nodes.Has(target) || this.IsDescendantOrSelf(tree, source, target))
            return false
        text := tree.GetText(target)
        return !this._IsImmovableNode(text) || this.IsContainerNode(text)
    }

    ; 树内移动：target 为空 = 移到根部末尾；容器 = 放进去；普通行 = 插到上/下。
    _MoveTreeNodeTo(source, target, slot) {
        if (!this._CanMoveTreeNodeTo(source, target))
            return
        if (target == "") {
            this.MoveTreeViewItem(source, 0, 0, 1)
            return
        }
        text := this.MacroTreeViewCon.GetText(target)
        if (this.IsContainerNode(text)) {
            this.MoveTreeViewItem(source, target, target, 5)
        } else {
            destParent := this.MacroTreeViewCon.GetParent(target)
            this.MoveTreeViewItem(source, destParent, target, slot == "top" ? 3 : 4)
        }
    }

    _ProcessTreeLeftClick() {
        if (!IsObject(this.ui))
            return
        coord := this._treeClickCoord
        if (coord == "")
            return
        tagSlot := this._treeDownHit
        this._treeDownHit := ""
        ; 原生事件的裸 Tag 不含箭头/分栏信息，延迟回调中补取完整命中结果。
        if (!InStr(tagSlot, "|"))
            tagSlot := this._HitTest(this.treeName, coord)
        if (tagSlot == "") {
            this._ClearTreeSelection()
            return
        }
        hit := this._ResolveHit(tagSlot, coord)
        itemID := hit.id
        if (itemID == "") {
            this._ClearTreeSelection()
            return
        }
        ; 点在展开箭头上：切换展开/折叠（扁平列表无 WPF 原生箭头）；叶子无子节点则落到下方正常选择
        if (hit.expander) {
            if (this.MacroTreeViewCon.GetChild(itemID) != 0) {
                this.MacroTreeViewCon.Modify(itemID, this.MacroTreeViewCon.IsExpanded(itemID) ? "Collapse" : "Expand")
                return
            }
        }
        if (GetKeyState("Shift", "P"))
            this.SelectMultiRange(this.MultiSelectAnchor, itemID)
        else if (GetKeyState("Ctrl", "P"))
            this.ToggleMultiSelection(itemID)
        else
            this.SetSingleMultiSelection(itemID)
        this.CurItemID := itemID
        this.MacroTreeViewCon.Modify(itemID, "Select")
        try this.MacroTreeViewCon.Focus()
    }

    _ClearTreeSelection() {
        this.ClearMultiSelection()
        this.CurItemID := 0
        if (IsObject(this.MacroTreeViewCon) && this.MacroTreeViewCon.HasMethod("Unselect"))
            this.MacroTreeViewCon.Unselect()
        else if (IsObject(this.ui))
            try this.ui.Update(this.treeName, "SelectedIndex", "-1")
    }

    _OnTreePreviewKeyDown(state, ctrl, event) {
        if (this.EditModeCon.Value != 1)
            return
        if (this._sideMode && !this._sideActive) {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin._sideTree)) {
                ed := MyMainWin._sideTree.ActiveEditor()
                if (IsObject(ed) && ed != this) {
                    ed._OnTreePreviewKeyDown(state, ctrl, event)
                    return
                }
            }
            return
        }
        key := ""
        if (IsObject(event)) {
            if (event.HasProp("Key"))
                key := String(event.Key)
        } else if (event != "") {
            key := String(event)
            if (InStr(key, ":"))
                key := StrSplit(key, ":")[2]
        }
        mods := ""
        if (IsObject(state) && state.Has("KeyModifiers"))
            mods := state["KeyModifiers"]
        hasCtrl := InStr(mods, "Ctrl")
        if (key == "Delete" && !hasCtrl)
            this.OnDeleteCmd()
        else if (hasCtrl && (key == "C" || key == "c"))
            this.ContentMenuHandler(GetLang("复制"))
        else if (hasCtrl && (key == "V" || key == "v"))
            this.ContentMenuHandler(GetLang("粘贴"))
        else if (hasCtrl && (key == "Z" || key == "z"))
            this.Undo()
        else if (hasCtrl && (key == "Y" || key == "y"))
            this.Redo()
    }

    ; WPF 树右键按下：记录命中坐标，延迟弹右键菜单（命中不到节点不弹，不误改多选）
    _OnTreePreviewRightDown(state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        this._rightClickCoord := this._EventCoord(state, this.treeName)
        this._rightDownHit := (IsObject(state) && state.Has("HitTag")) ? String(state["HitTag"]) : ""
        SetTimer(ObjBindMethod(this, "_ProcessTreeRightClick"), -20)
    }

    _ProcessTreeRightClick() {
        if (!IsObject(this.ui))
            return
        if (this._sideMode && !this._sideActive) {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin._sideTree)) {
                ed := MyMainWin._sideTree.ActiveEditor()
                if (IsObject(ed) && ed != this) {
                    ed._rightClickCoord := this._rightClickCoord
                    ed._rightDownHit := this._rightDownHit
                    this._rightClickCoord := ""
                    this._rightDownHit := ""
                    ed._ProcessTreeRightClick()
                    return
                }
            }
        }
        coord := this._rightClickCoord
        this._rightClickCoord := ""
        if (coord == "")
            return
        tagSlot := this._rightDownHit
        this._rightDownHit := ""
        ; 原生事件的裸 Tag 不含箭头/分栏信息，延迟回调中补取完整命中结果。
        if (!InStr(tagSlot, "|"))
            tagSlot := this._HitTest(this.treeName, coord)
        if (tagSlot == "") {
            this._ClearTreeSelection()
            this._OpenCtxMenu(this.blankCtxMenuName)
            return
        }
        itemID := this._ResolveHit(tagSlot, coord).id
        if (itemID == "") {
            this._ClearTreeSelection()
            this._OpenCtxMenu(this.blankCtxMenuName)
            return
        }
        this.SetSingleMultiSelection(itemID)
        this.CurItemID := itemID
        this.MacroTreeViewCon.Modify(itemID, "Select")
        try this.MacroTreeViewCon.Focus()
        itemText := this.MacroTreeViewCon.GetText(itemID)
        cleanItemText := CmdStripCurPos(itemText)
        if (cleanItemText == "" || SubStr(cleanItemText, 1, 1) == "⎖") {
            this.CurItemID := 0
            this._OpenCtxMenu(this.blankCtxMenuName)
            return
        }
        if (this.IsContainerNode(itemText)) {
            this._OpenCtxMenu(this.branchCtxMenuName)
            return
        }
        SkipMenuText := SubStr(cleanItemText, 1, 2) == "🚫" ? GetLang("取消跳过") : GetLang("跳过指令")
        DebugMenuText := CmdIsDebug(cleanItemText) ? GetLang("取消调试起点") : GetLang("调试起点")
        this.ui.Update(this.menuSkipName, "Header", SkipMenuText)
        this.ui.Update(this.menuDebugName, "Header", DebugMenuText)
        this._OpenCtxMenu(this.ctxMenuName)
    }

    _OpenCtxMenu(menuName) {
        if (!IsObject(this.ui) || menuName == "")
            return
        this._SyncCtxMenuFont(menuName)
        try this.ui.Update(menuName, "IsOpen", "True")
    }

    OnDoubleClick(ctrl, item) {
        if (item == 0)
            return
        this._DragEndReset()

        itemText := this.MacroTreeViewCon.GetText(item)
        if (itemText == "" || SubStr(itemText, 1, 1) == "⎖")
            return

        this.CurItemID := item
        if (itemText == GetLang("真") || itemText == GetLang("假") || itemText == GetLang("循环体")) {
            if (this.SubMacroEditGui == "")
                this.SubMacroEditGui := MacroEditGui()

            macroStr := this.GetTreeMacroStr(this.CurItemID)
            ; F3：分支体子编辑器接入断点 —— 显示「断点」菜单；清空起始断点串避免重开串味；
            ; 保存时经 _OnSubEditorSure 把本次新增断点并入父树（见 _IngestChildBreakpoints）
            nodeID := this.CurItemID
            this.SubMacroEditGui._bpAllowed := true
            this.SubMacroEditGui._bpStr := ""
            this.SubMacroEditGui.SureBtnAction := (m) => this._OnSubEditorSure(nodeID, m, this.SubMacroEditGui)
            this.SubMacroEditGui.SureFocusCon := this.MacroTreeViewCon
            ParentTile := StrReplace(this.Gui.Title, GetLang("编辑器"), "")
            this.SubMacroEditGui.ParentTile := ParentTile "-"

            if (MainSoftData.IsModalSubGui && this.Gui != "") {
                this.SubMacroEditGui.OwnerHwnd := this.Gui.Hwnd
            }
            else {
                this.SubMacroEditGui.OwnerHwnd := ""
            }

            this.SubMacroEditGui.ShowGui(macroStr, false, this.WindowBindingContext)
            return
        }
        else if (SubStr(itemText, 1, StrLen(GetLang("条件"))) == GetLang("条件")) {
            if (this.CompareProEditItemGui == "")
                this.CompareProEditItemGui := CompareProEditItemGui()
            this.CompareProEditItemGui.IsSubMacroEdit := true
            this.CompareProEditItemGui.WindowBindingContext := this.WindowBindingContext
            this.CompareProEditItemGui.SureBtnAction := this.OnSubNodeEdit.Bind(this, this.CurItemID)

            if (MainSoftData.IsModalSubGui && this.Gui != "") {
                this.CompareProEditItemGui.OwnerHwnd := this.Gui.Hwnd
            }
            else {
                this.CompareProEditItemGui.OwnerHwnd := ""
            }

            ParentID := this.MacroTreeViewCon.GetParent(this.CurItemID)
            CommndStr := this.MacroTreeViewCon.GetText(ParentID)
            ItemNumber := this.GetItemNumber(this.CurItemID)
            this.CompareProEditItemGui.MacroEditShowGui(CommndStr, ItemNumber)
            return
        }

        ; 清理→前缀（⭐/🚫 由 GetCmdOnlyText / GetCmdStr 处理）
        cleanText := CmdStripCurPos(itemText)
        paramsArr := StrSplit(cleanText, "_")
        cmd := GetCmdOnlyText(paramsArr[1])
        ; 图形开始节点：用节点编辑器打开，不走普通指令 SubGui
        if (this._IsGraphStartCmd(cmd)) {
            this._OpenGraphNodeEditor(GetCmdStr(paramsArr[1]), GetCmdSymbol(paramsArr[1]))
            return
        }
        itemCmd := MySoftData.ParseCmdJoyDisplay(GetCmdStr(cleanText))
        itemCmd := MySoftData.CmdJoyNToJoyFriendly(itemCmd)
        if (cmd == GetLang("按键") && IsJoyLegacyKeyCmd(itemCmd))
            cmd := GetLang("手柄")
        if (cmd == GetLang("运行") && this._RunNeedsProEditor(GetCmdStr(cleanText)))
            cmd := GetLang("运行Pro")
        if (cmd == GetLang("搜索Pro") && this._SearchNeedsMultiEditor(GetCmdStr(cleanText)))
            cmd := GetLang("搜索Combo")
        if (PromptUsesEditor(itemCmd))
            cmd := GetLang("提示")
        if (!this.SubGuiMap.Has(cmd))
            return
        subGui := this.SubGuiMap[cmd]
        this.OnOpenSubGui(subGui, 2)
    }

    ; 旧多目标「搜索Pro」打开搜索Combo，避免单目标编辑器丢掉其余目标
    _SearchNeedsMultiEditor(cmdStr) {
        paramArr := StrSplit(GetCmdStr(cmdStr), "_")
        if (paramArr.Length < 1)
            return false
        try data := GetMacroCMDData(paramArr[1])
        catch
            return false
        if (!IsObject(data) || !ObjHasOwnProp(data, "SearchTargetArr") || !IsObject(data.SearchTargetArr))
            return false
        return data.SearchTargetArr.Length > 1
    }

    ; 旧「运行」若带 Pro 字段（模式/窗口/管道），编辑时打开运行Pro，避免保存时丢掉参数
    _RunNeedsProEditor(cmdStr) {
        paramArr := StrSplit(GetCmdStr(cmdStr), "_")
        if (paramArr.Length < 1)
            return false
        try data := GetMacroCMDData(paramArr[1])
        catch
            return false
        if (!IsObject(data))
            return false
        if (ObjHasOwnProp(data, "Mode") && IsNumber(data.Mode) && Integer(data.Mode) > 1)
            return true
        if (ObjHasOwnProp(data, "Option") && IsNumber(data.Option) && Integer(data.Option) != 1)
            return true
        return ObjHasOwnProp(data, "StdIn") || ObjHasOwnProp(data, "SaveNameArr") || ObjHasOwnProp(data, "Encoding")
    }

    ; 是否为「图形开始节点」序列码（逻辑树中的图入口指令）
    _IsGraphStartCmd(cmd) {
        return GetCommandKey(cmd) == "图形开始节点"
    }

    ; 双击/编辑：打开嵌套节点编辑器，编辑该图形开始节点子图
    _OpenGraphNodeEditor(cmdStr, symbol := "") {
        itemId := this.CurItemID
        parentId := this.MacroTreeViewCon.GetParent(itemId)
        serial := GetLangMacro(cmdStr, 2)
        if (this.SubMacroGraphGui == "")
            this.SubMacroGraphGui := MacroGraphGui()
        this.SubMacroGraphGui.OwnerHwnd := (MainSoftData.IsModalSubGui && this.Gui != "") ? this.Gui.Hwnd : ""
        this.SubMacroGraphGui.ShowToTreeBtn := true
        this.SubMacroGraphGui.OnClosedAction := ""
        this.SubMacroGraphGui.SureBtnAction := (startSerial) => this._OnGraphNodeEditorSure(itemId, startSerial, symbol)
        ; 「逻辑树」：把该子图转成线性宏写回当前逻辑树（循环体等），不打开顶层编辑器
        this.SubMacroGraphGui.OnSwitchToTreeAction := (linear) => this._OnGraphNodeSwitchToTree(parentId, itemId, linear)
        this.SubMacroGraphGui.ShowGui(serial, this.WindowBindingContext)
    }

    ; 嵌套节点编辑器点「逻辑树」：子图转线性后写回所属分支并刷新树
    _OnGraphNodeSwitchToTree(parentId, itemId, linear) {
        displayLinear := GetLangMacro(linear, 1)
        if (displayLinear == "")
            displayLinear := " "
        if (parentId != 0) {
            try this.MacroTreeViewCon.GetText(parentId)
            catch
                return
            this.OnSubNodeEdit(parentId, displayLinear)
            return
        }
        ; 根级图形开始节点：用线性宏替换该节点（整段转线性记一次撤销）
        try this.MacroTreeViewCon.GetText(itemId)
        catch
            return
        this._PushUndo()
        this._BeginUndoBatch()
        this.CurItemID := itemId
        cmds := SplitMacro(displayLinear)
        if (cmds.Length == 0) {
            this.OnDeleteCmd()
            this._EndUndoBatch()
            return
        }
        this.OnModifyCmd(cmds[1])
        loop cmds.Length - 1 {
            this.OnNextInsertCmd(cmds[A_Index + 1])
            ; OnNextInsertCmd 后 CurItemID 仍指向原节点；插在其后需推进选中
            nextId := this.MacroTreeViewCon.GetNext(this.CurItemID)
            if (nextId)
                this.CurItemID := nextId
        }
        this._EndUndoBatch()
    }

    _OnGraphNodeEditorSure(itemId, startSerial, symbol := "") {
        ; 先清空回调，避免图形窗口关闭时再次保存并重复改树。
        if (this.SubMacroGraphGui != "")
            this.SubMacroGraphGui.SureBtnAction := ""
        if (itemId == "" || itemId == 0)
            return
        displayStr := symbol . GetLangMacro(startSerial, 1)
        ; 节点可能已被上次回写 RefreshTree 重建；失效则跳过
        try curText := this.MacroTreeViewCon.GetText(itemId)
        catch
            return
        ; 图内容已由 _SaveGraph 落盘；显示序列码未变则不必改树
        if (GetCmdStr(curText) == GetCmdStr(displayStr))
            return
        this.CurItemID := itemId
        ParentID := this.MacroTreeViewCon.GetParent(itemId)
        if (ParentID == 0) {
            this.OnModifyCmd(displayStr)
            return
        }
        ; 位于真/假/循环体/条件下：改子节点后按分支宏整体回写
        this.MacroTreeViewCon.Modify(itemId, , displayStr)
        macroStr := this.GetTreeMacroStr(ParentID)
        RealItemID := this.MacroTreeViewCon.GetParent(ParentID)
        if (RealItemID == 0)
            return
        try this.MacroTreeViewCon.GetText(RealItemID)
        catch
            return
        this.OnSubNodeEdit(ParentID, macroStr)
    }
