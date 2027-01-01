
    InitMacroText(MacroStr) {
        this.MacroEditTextCon.Visible := this.EditModeCon.Value == 2

        exportData := Map()
        exportData["版本"] := "RMTv" RMT_VERSION
        exportData["指令列表"] := MacroStr
        exportData["指令配置"] := BuildMacroExportConfigMap(MacroStr)
        try content := JSON.stringify(exportData, , "  ")
        catch
            content := StrReplace(StrReplace(StrReplace(MacroStr, ",", "`n"), "，", "`n"), "⫶", "`n")
        ; 先更新干净基线再写值：写值会同步触发 TextChanged，顺序反了的话
        ; 回调里比对到的还是上一个宏的快照，会被误判成「有未保存修改」。
        this._cleanSnapshot := content
        this.MacroEditTextCon.Value := content
    }


    _OnHotkey(key) {
         rawKey := key
         key := LTrim(key, "~$")

         ; ---- 頂層全域熱鍵 ----
         if (!this._sideMode) {
             if (key = "^s") {
                 MacroEditGui.SaveHotkey(this)
                 return
             }
             lowerKey := StrLower(key)
             if (lowerKey == "!f4") {
                 ; Alt+F4 和標題欄關閉按鈕共用清理邏輯
                 this.OnCancelClick("", "", "")
                 return
             }
         }

         ; 編輯鍵集合：時間軸聚焦判斷與後續樹編輯共用同一份清單
         isEditKey := false
         switch key {
             case "Delete", "+Delete", "^c", "^+c", "^x", "^+x", "^v", "^z", "^+z", "^y":
                 isEditKey := true
         }

         ; 窗口熱鍵會攔截編輯鍵，輸入框聚焦時將按鍵交還給 WPF
         if (this._tlVisible && !this._sideMode && IsObject(this.ui)
             && isEditKey && this.ui.Query("Window>FocusTimeline") == "1") {
             ; Ctrl+Shift+Z 僅供樹和文本模式使用，時間軸由控件處理 Ctrl+Y
             if (key != "^+z")
                 this.ui.Update("MacroTimeline", "TL_KEY", key)
             return
         }

         ; 时轴专用组合键不接管文本框的 Shift+Delete（剪切）等原生操作。
         if (key="+Delete" || key="^+x") {
             Send(key="+Delete" ? "+{Delete}" : key)
             return
         }
         if (this._PassEditKeyToTextInput(key)) {
             Send(key == "Delete" ? "{Delete}" : key)
             return
         }

         ; ---- sideMode 分支 ----
         if (this._sideMode) {
             hasMain := IsSet(MyMainWin) && IsObject(MyMainWin)

             if (!this._sideActive) {
                 if (hasMain && (!MyMainWin.aiAssistOpen || MyMainWin.sidePanelMode != "逻辑树"))
                     return
                 if (hasMain && IsObject(MyMainWin._sideTree)) {
                     ed := MyMainWin._sideTree.ActiveEditor()
                     if (IsObject(ed) && ed != this) {
                         ed._OnHotkey(rawKey)
                         return
                     }
                 }
                 return
             }
             if (hasMain && (!MyMainWin.aiAssistOpen || MyMainWin.sidePanelMode != "逻辑树"))
                 return
         }

         ; ---- 調試綁定 ----
         for binding, method in this._DebugBindings() {
             if (key = LTrim(binding, "~$")) {
                 this.MenuHandler(this.%method%())
                 return
             }
         }

         if (this._tlVisible && this.DebugItemID)
             return

         ; ---- Delete 優先 ----
         if (key == "Delete") {
             this.OnDeleteCmd()
             return
         }
         if (!isEditKey)
             return

         ; ---- 非邏輯樹：透傳原生編輯框 ----
         if (!this.MacroTreeViewCon.Visible) {
             Send(key)
             return
         }

         ; ---- 邏輯樹：走自訂命令 ----
         switch key {
             case "^+c":
                 if (MainSoftData.SharedCopy && this.CurItemID)
                     this.ContentMenuHandler("SharedCopy")
             case "^c":
                 ; 邏輯樹模式：複製選中指令；非透傳（無 ~）會吞掉按鍵，避免樹控件響鈴
                 if (this.CurItemID)
                     this.ContentMenuHandler(GetLang("复制"))
             case "^x":
                 if (this.CurItemID)
                     this.ContentMenuHandler(GetLang("剪切"))
             case "^v":
                 ; 空樹/無選中時也允許貼上到根層
                 this.ContentMenuHandler(GetLang("粘贴"))
             case "^+z", "^y":
                 this.Redo()
             case "^z":
                 this.Undo()
         }
     }

    _PassEditKeyToTextInput(key) {
        if (key != "^c" && key != "^+c" && key != "^x" && key != "^v" && key != "^z" && key != "^+z" && key != "^y" && key != "Delete")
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
        if (key == "delete" && !(this._tlVisible && this.DebugItemID)) {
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

    ; 每次按下分别保存命中快照，延迟处理时不能复用下一次点击的坐标。
    _OnTreePreviewLeftDown(state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        coord := this._EventCoord(state, this.treeName)
        tagSlot := state.Get("HitInfo", state.Get("HitTag", ""))
        count := state.Get("ClickCount", 1)
        mods := state.Get("MouseModifiers", "")
        shift := mods != "" ? InStr(mods, "Shift") : GetKeyState("Shift")
        ctrlDown := mods != "" ? InStr(mods, "Control") : GetKeyState("Ctrl")
        SetTimer(ObjBindMethod(this, "_ProcessTreeLeftClick", coord, tagSlot, count, shift, ctrlDown), -1)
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
        if (IsObject(this.MacroTreeViewCon))
            this.MacroTreeViewCon._suppressRender := false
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
        scale := XAMLHost.WindowDpi(hwnd) / 96.0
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
                    if (Cmd == "循环" || Cmd == "如果Pro" || this._IsTrueFalseCommand(Cmd))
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
        ; 真/假节点由建树入口成对创建，拖拽只展开现有节点。
        if (this._IsTrueFalseCommand(Cmd) || Cmd == "循环") {
            this.MacroTreeViewCon.ExpandDropTarget(condId)
            return
        }
        if (Cmd != "如果Pro")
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
        if (Data.DefaultMacro == "" && !branches.Has(GetLang("条件：以上都不是"))) {
            id := this.MacroTreeViewCon.Add(GetLang("条件：以上都不是"), condId, this.GetCmdIconStr(GetLang("条件")), true)
            if (id) {
                this._activeGhostCondId := condId
                this._ghostBranchIds := [id]
            }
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
        if (!IsObject(gui) || this._IsReadOnlyBranch(target))
            return
        this.CurItemID := target
        if (target == "") {
            this.OnOpenSubGui(gui, 1)
            return
        }
        text := this.MacroTreeViewCon.GetText(target)
        if (SubStr(CmdStripCurPos(text), 1, 1) == "⎖")
            return
        if (this.IsContainerNode(text) || (slot != "top" && this._IsBlockItem(target))) {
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
        if (!tree.nodes.Has(target) || this._IsReadOnlyBranch(target) || this.IsDescendantOrSelf(tree, source, target))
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
        if (this.IsContainerNode(text) || (slot != "top" && this._IsBlockItem(target))) {
            this.MoveTreeViewItem(source, target, target, 5)
        } else {
            destParent := this.MacroTreeViewCon.GetParent(target)
            this.MoveTreeViewItem(source, destParent, target, slot == "top" ? 3 : 4)
        }
    }

    _ProcessTreeLeftClick(coord, tagSlot, count, shift, ctrlDown) {
        if (!IsObject(this.ui) || this.EditModeCon.Value != 1 || coord == "")
            return
        ; 优先使用按下时的完整快照；兼容旧引擎只回传裸 Tag 的情况。
        if (!InStr(tagSlot, "|"))
            tagSlot := this._HitTest(this.treeName, coord)
        if (tagSlot == "") {
            this._ClearTreeSelection()
            return
        }
        hit := this._ResolveHit(tagSlot, coord)
        if (hit.splitBtn != "") {
            this._OnSplitViewClick(hit.splitBtn)
            return
        }
        itemID := hit.id
        if (itemID == "" || this._IsReadOnlyBranch(itemID)) {
            this._ClearTreeSelection()
            return
        }
        tree := this.MacroTreeViewCon
        if (!tree.nodes.Has(itemID))
            return
        ; 连续按箭头时 WPF 的 ClickCount 也会递增，逐次切换，不进入双击编辑。
        if (hit.expander && tree.GetChild(itemID)) {
            if (tree._suppressRender)
                this._DragEndReset()
            tree.Modify(itemID, tree.IsExpanded(itemID) ? "Collapse" : "Expand")
            return
        }
        if (count >= 2 && !shift && !ctrlDown) {
            if (count == 2)
                this.OnDoubleClick(this.MacroTreeViewCon, itemID)
            return
        }
        if (shift)
            this.SelectMultiRange(this.MultiSelectAnchor, itemID)
        else if (ctrlDown)
            this.ToggleMultiSelection(itemID)
        else if (!this.MultiSelectItems.Has(itemID) || this.MultiSelectItems.Count > 1)
            this.SetSingleMultiSelection(itemID)
        else
            TreeTargetPreview.SelectNode(this, itemID)
        this.CurItemID := this.MultiSelectItems.Has(itemID) ? itemID : 0
        this.MacroTreeViewCon.Modify(itemID, "Select")
        this._TimelineSelect(this.CurItemID)
        try this.MacroTreeViewCon.Focus()
    }

    _ClearTreeSelection() {
        this._TimelineSelect(0)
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
        hasShift := InStr(mods, "Shift")
        if (key == "Delete" && !hasCtrl)
            this.OnDeleteCmd()
        else if (hasCtrl && hasShift && (key == "C" || key == "c")) {
            if (MainSoftData.SharedCopy)
                this.ContentMenuHandler("SharedCopy")
        }
        else if (hasCtrl && (key == "C" || key == "c"))
            this.ContentMenuHandler(GetLang("复制"))
        else if (hasCtrl && (key == "X" || key == "x"))
            this.ContentMenuHandler(GetLang("剪切"))
        else if (hasCtrl && (key == "V" || key == "v"))
            this.ContentMenuHandler(GetLang("粘贴"))
        else if (hasCtrl && ((hasShift && (key == "Z" || key == "z")) || key == "Y" || key == "y"))
            this.Redo()
        else if (hasCtrl && (key == "Z" || key == "z"))
            this.Undo()
    }

    ; WPF 树右键按下：记录命中坐标，延迟弹右键菜单（命中不到节点不弹，不误改多选）
    _OnTreePreviewRightDown(state, ctrl, event) {
        if (this.EditModeCon.Value != 1 || !IsObject(this.ui))
            return
        this._rightClickCoord := this._EventCoord(state, this.treeName)
        this._rightDownHit := (IsObject(state) && state.Has("HitInfo")) ? String(state["HitInfo"])
            : (IsObject(state) && state.Has("HitTag")) ? String(state["HitTag"]) : ""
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
        ; 优先使用按下时的完整快照；兼容旧引擎只回传裸 Tag 的情况。
        if (!InStr(tagSlot, "|"))
            tagSlot := this._HitTest(this.treeName, coord)
        if (tagSlot == "") {
            this._ClearTreeSelection()
            this._OpenCtxMenu(this.blankCtxMenuName)
            return
        }
        itemID := this._ResolveHit(tagSlot, coord).id
        if (this._IsReadOnlyBranch(itemID)) {
            this._ClearTreeSelection()
            return
        }
        if (itemID == "") {
            this._ClearTreeSelection()
            this._OpenCtxMenu(this.blankCtxMenuName)
            return
        }
        if (!this.MultiSelectItems.Has(itemID))
            this.SetSingleMultiSelection(itemID)
        else
            TreeTargetPreview.SelectNode(this, itemID)
        this.CurItemID := itemID
        this.MacroTreeViewCon.Modify(itemID, "Select")
        this._TimelineSelect(itemID)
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
        if (!this._sideMode && this._IsBlockItem(itemID)) {
            this._OpenCtxMenu("BlockCtxMenu")
            return
        }
        this._OpenCtxMenu(this.ctxMenuName)
    }

    _OpenCtxMenu(menuName) {
        if (!IsObject(this.ui) || menuName == "")
            return
        if (menuName == this.ctxMenuName) {
            ids := this._BlockSelection()
            prefix := this._sideMode ? "SideMenu" : "Menu"
            tree := this.MacroTreeViewCon
            cmd := CmdStripCurPos(tree.GetText(this.CurItemID))
            blockVis := ids.Length ? "Visible" : "Collapsed"
            updates := [
                {ControlName: this.menuSkipName, PropertyName: "Header", Value: GetLang(SubStr(cmd, 1, 2) == "🚫" ? "取消跳过" : "跳过指令")},
                {ControlName: this.menuDebugName, PropertyName: "Header", Value: GetLang(CmdIsDebug(cmd) ? "删除调试起点" : "调试起点")},
                {ControlName: prefix "InsertNextCmd", PropertyName: "Header", Value: GetLang(this._IsBlockItem(this.CurItemID) ? "添加指令" : "下插指令")},
                {ControlName: prefix "BlockSeparator", PropertyName: "Visibility", Value: blockVis},
                {ControlName: prefix "PackBlockCommentCmd", PropertyName: "Visibility", Value: blockVis},
                {ControlName: this.menuSharedCopyName, PropertyName: "Visibility", Value: MainSoftData.SharedCopy ? "Visible" : "Collapsed"}
            ]
            if (this._sideMode)
                updates.Push({ControlName: "SideMenuUnpackBlockCommentCmd", PropertyName: "Visibility", Value: this._CanUnpackBlock(ids) ? "Visible" : "Collapsed"})
            if (this._bpAllowed)
                updates.Push({ControlName: this.menuBpName, PropertyName: "Header", Value: GetLang(tree.IsBreakPoint(this.CurItemID) ? "删除断点" : "断点")})
            this.ui.BatchUpdate(updates)
            if (this._sideMode)
                this._RefreshFavInsertMenu()
        } else if (menuName == "BlockCtxMenu") {
            ids := this._BlockSelection()
            tree := this.MacroTreeViewCon
            cmd := CmdStripCurPos(tree.GetText(this.CurItemID))
            updates := [
                {ControlName: "MenuBlockSkipCmd", PropertyName: "Header", Value: GetLang(SubStr(cmd, 1, 2) == "🚫" ? "取消跳过" : "跳过指令")},
                {ControlName: "MenuBlockDebugCmd", PropertyName: "Header", Value: GetLang(CmdIsDebug(cmd) ? "删除调试起点" : "调试起点")},
                {ControlName: "MenuBlockUnpackCmd", PropertyName: "Visibility", Value: this._CanUnpackBlock(ids) ? "Visible" : "Collapsed"},
                {ControlName: "MenuBlockSharedCopyCmd", PropertyName: "Visibility", Value: MainSoftData.SharedCopy ? "Visible" : "Collapsed"}
            ]
            if (this._bpAllowed)
                updates.Push({ControlName: "MenuBlockBpCmd", PropertyName: "Header", Value: GetLang(tree.IsBreakPoint(this.CurItemID) ? "删除断点" : "断点")})
            this.ui.BatchUpdate(updates)
        }
        if (!this._sideMode)
            this._PrepareCmdMenu(menuName)
        this._SyncCtxMenuFont(menuName)
        try this.ui.Update(menuName, "IsOpen", "True")
    }

    _GetFavCmdSet() {
        if (!this._sideMode && IsObject(this._favSet))
            return this._favSet
        favSet := Map()
        favStr := CfgRead(SettingFile, SettingSection, "CmdFav", "间隔,按键,搜索,移动")
        if (favStr != "") {
            for _, name in StrSplit(favStr, ",") {
                name := Trim(name)
                if (name == "鼠标移动" || name == "鼠标移动Pro")
                    name := StrReplace(name, "鼠标", "")
                name := GetCommandKey(name)
                if (name == "搜索Pro" || name == "搜索All")
                    name := "搜索"
                if (name != "")
                    favSet[name] := true
            }
        }
        return favSet
    }

    _RefreshFavInsertMenu() {
        if (!IsObject(this.ui) || !this.HasProp("menuInsertFavPrefix"))
            return
        updates := []
        favSet := this._GetFavCmdSet()
        hasAny := false
        hasBlankFav := this.HasProp("menuBlankInsertFavPrefix") && this.menuBlankInsertFavPrefix != ""
        for index, value in this.CMDStrArr {
            isFav := favSet.Has(GetCommandKey(value))
            if (isFav)
                hasAny := true
            vis := isFav ? "Visible" : "Collapsed"
            updates.Push({ControlName: this.menuInsertFavPrefix index, PropertyName: "Visibility", Value: vis})
            if (hasBlankFav)
                updates.Push({ControlName: this.menuBlankInsertFavPrefix index, PropertyName: "Visibility", Value: vis})
        }
        emptyVis := hasAny ? "Collapsed" : "Visible"
        if (this.HasProp("menuInsertFavEmptyName"))
            updates.Push({ControlName: this.menuInsertFavEmptyName, PropertyName: "Visibility", Value: emptyVis})
        if (this.HasProp("menuBlankInsertFavEmptyName") && this.menuBlankInsertFavEmptyName != "")
            updates.Push({ControlName: this.menuBlankInsertFavEmptyName, PropertyName: "Visibility", Value: emptyVis})
        this.ui.BatchUpdate(updates)
    }

    OnDoubleClick(ctrl, item) {
        if (item == 0 || this._IsReadOnlyBranch(item))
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
            parentID := this.MacroTreeViewCon.GetParent(item)
            owner := this.MacroTreeViewCon.nodes[parentID]
            branchIndex := this.GetItemNumber(item)
            this.SubMacroEditGui._bpAllowed := true
            this.SubMacroEditGui._bpStr := ""
            this.SubMacroEditGui.SureBtnAction := (m) => this._OnSubEditorSure(parentID, owner, branchIndex, itemText, m, this.SubMacroEditGui)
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
        if (PromptUsesEditor(itemCmd))
            cmd := GetLang("提示")
        if (!this.SubGuiMap.Has(cmd))
            return
        subGui := this.SubGuiMap[cmd]
        this.OnOpenSubGui(subGui, 2)
    }

    ; 按显式模式及旧数据推断多目标，保留旧序列与全部目标。
    _SearchNeedsMultiEditor(cmdStr) {
        paramArr := StrSplit(GetCmdStr(cmdStr), "_")
        if (paramArr.Length < 1)
            return false
        try data := GetMacroCMDData(paramArr[1])
        catch
            return false
        return IsObject(data) && SearchModeValue(data) == 2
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
        tree := this.MacroTreeViewCon
        if !tree.nodes.Has(itemId) || tree.GetParent(itemId)
            return
        cmds := SplitMacro(displayLinear)
        this.CurItemID := itemId
        this.SetSingleMultiSelection(itemId)
        if (!cmds.Length) {
            this.OnDeleteCmd()
            return
        }

        ; 整段紧跟原节点插入，再移除图形入口。首条也要建分支，逐条推进会越过原有后续指令。
        this._PushUndo(true, true)
        this.ResetDebugState()
        this.ClearMultiSelection()
        tree.Opt("-Redraw")
        try {
            first := tree.InsertRootCommands(cmds, itemId,
                this.TreeAddBranch.Bind(this), this.GetCmdIconStr.Bind(this))
            tree.Delete(itemId)
            this._ApplyBreakpoints(this._bpStr)
            this.LastItemID := tree.roots[-1].id
            this.CurItemID := tree.roots[tree.nodes[first].siblingIndex + cmds.Length - 1].id
        } finally tree.Opt("+Redraw")
        this.SetSingleMultiSelection(this.CurItemID)
        tree.Modify(this.CurItemID, "Select")
        this._NotifyMacroChanged()
        if this._bpAllowed
            this._NotifyBpChanged()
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
        RealItemID := this._BodyOwner(ParentID)
        if (RealItemID == 0)
            return
        try this.MacroTreeViewCon.GetText(RealItemID)
        catch
            return
        this.OnSubNodeEdit(ParentID, macroStr)
    }