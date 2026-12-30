
    ; ==================== §1 撤销/重做 ====================

    ; 保存根宏串。会改动指令参数的操作同时保存 Data，以便还原分支内容。
    _CaptureUndoSnapshot(captureData := true, captureBp := false) {
        snap := {root: "", data: Map(), captureData: captureData}
        if (this.EditModeCon.Value == 1) {
            snap.root := this.GetTreeMacroStr(0)
            if this._tlVisible && !this._sideMode {
                triples := this._TLCaptureClickTriples()
                if triples.Length
                    snap.clickTriples := triples
            }
            snap.view := this._CaptureTreeView()
            if (captureBp && this._bpAllowed)
                snap.bp := this.GetTreeBreakpoints()
        }
        else {
            raw := this.MacroEditTextCon.Value
            snap.textMode := true
            ; 连续追加或删尾时让快照共享不变的正文，只为每步保留独立尾段。
            if StrLen(raw) >= 50000 {
                head := this.HasOwnProp("_textHistoryHead") ? this._textHistoryHead : ""
                if (!IsObject(head) || !(SubStr(raw, 1, head.length) == head.text)) {
                    n := StrLen(raw) - 4096
                    head := {text: SubStr(raw, 1, n), length: n}
                    this._textHistoryHead := head
                }
                snap.head := head
                snap.tail := SubStr(raw, head.length + 1)
                snap.DefineProp("root", {Get: (self) => self.head.text self.tail})
            } else
                snap.root := raw
        }
        if (captureData)
            this._CollectSnapshotData(0, snap.data)
        return snap
    }

    ; 递归收集树上全部命令节点的 Data JSON（含嵌套分支内的命令）
    ; 注意：dataMap 不能声明为 ByRef——调用处传的是 snap.data（对象属性，非变量引用），
    ; Map 本身是引用类型，去 ByRef 后对 Map 的写入依旧原地生效。
    _CollectSnapshotData(itemID, dataMap) {
        childID := this.MacroTreeViewCon.GetChild(itemID)
        while (childID) {
            text := this.MacroTreeViewCon.GetText(childID)
            if (text != "" && SubStr(text, 1, 1) != "⎖") {
                ; 排除内联指令，去掉备注和错误处理后缀，按规范序号保存一次。
                serial := ExtractCmdSerial(CmdStripCurPos(text))
                if (serial != "" && !dataMap.Has(serial)) {
                    try dataMap[serial] := JSON.stringify(GetMacroCMDData(serial), 0)
                }
                this._CollectSnapshotData(childID, dataMap)
            }
            childID := this.MacroTreeViewCon.GetNext(childID)
        }
    }

    ; 入栈前状态快照（上限 100 条，超出丢最旧）；批量组合操作期间静默
    _PushUndo(captureData := true, captureBp := false) {
        if (this._undoBatch > 0)
            return
        FeedbackDiagnostics.RecordTreeEdit(Error().Stack)
        snap := this._CaptureUndoSnapshot(captureData, captureBp)
        this._undoStack.Push(snap)
        if (this._undoStack.Length > 100)
            this._undoStack.RemoveAt(1)
        this._redoStack := []
        this._SyncUndoBtns()
        ; 只有真正会改内容的操作才走到这里，脏标记挂在这里最省事。
        this._SetDirty(true)
        return snap
    }

    _TLInverse(snap,cursor:=-1) {
        current := this._CaptureUndoSnapshot(snap.captureData,snap.HasOwnProp("bp"))
        if snap.HasOwnProp("targets")
            current.targets := this._TLReverseTargets(snap.targets)
        ; 时间轴按修改过的序号取反向快照，包含被折叠分支中的共享引用。
        if !snap.captureData {
            for serial in snap.data
                current.data[serial] := JSON.stringify(GetMacroCMDData(serial),0)
        }
        if (snap.HasOwnProp("timeline") && this.EditModeCon.Value==1)
            this._TLHistory(current,cursor>=0 ? cursor : snap.timeline.cursor)
        return current
    }

    Undo(cursor:=-1) {
        if (this._undoStack.Length == 0)
            return
        FeedbackDiagnostics.Edit("撤销指令编辑")
        return this._ApplyHistory(this._undoStack, this._redoStack,cursor)
    }

    Redo(cursor:=-1) {
        if (this._redoStack.Length == 0)
            return
        FeedbackDiagnostics.Edit("重做指令编辑")
        return this._ApplyHistory(this._redoStack, this._undoStack,cursor)
    }

    ; 确认恢复成功后才移动历史。树重建中途失败时用操作前的快照恢复。
    _ApplyHistory(source, target,cursor:=-1) {
        if this.HasOwnProp("_restoringHistory") && this._restoringHistory
            return false
        this._restoringHistory := true
        try {
            snap := source[-1]
            if snap.HasOwnProp("targets") {
                try this._TLCheckTargets(snap.targets)
                catch ValueError as err {
                    RmtDialog.Info(err.Message,GetLang("时间轴"),this.Hwnd())
                    return false
                }
            }
            inverse := this._TLSpanInverse(snap,cursor)
            localSpan := IsObject(inverse)
            if !localSpan
                inverse := this._TLInverse(snap,cursor)
            try {
                if localSpan {
                    plan := snap.span.Clone()
                    plan.job := this._tlModel
                    this._TLCommitSpan(plan,snap.timeline.cursor,inverse,snap)
                } else
                    this._RestoreSnapshot(snap)
            }
            catch as err {
                try this._RestoreSnapshot(inverse)
                catch as rollback {
                    try RMTLogUi("宏编辑器", rollback.Message, RMT_LV_ERROR)
                    throw rollback
                }
                try RMTLogUi("宏编辑器", err.Message, RMT_LV_WARN)
                return false
            }
            target.Push(inverse)
            source.Pop()
            this._SyncUndoBtns()
            return true
        } finally this._restoringHistory := false
    }

    ; 撤销/重做可用性同步到按钮（简单起见仅刷新 IsEnabled）
    _SyncUndoBtns() {
        if (!IsObject(this.ui))
            return
        try this.ui.Update(this.HasOwnProp("_undoBtnName") ? this._undoBtnName : "BtnUndo", "IsEnabled", this._undoStack.Length > 0 ? "True" : "False")
        try this.ui.Update(this.HasOwnProp("_redoBtnName") ? this._redoBtnName : "BtnRedo", "IsEnabled", this._redoStack.Length > 0 ? "True" : "False")
    }

    ; 恢复快照：先写回各命令 Data（缓存+文件），再重建树/文本
    _RestoreSnapshot(snap) {
        for serial, json in snap.data {
            this._RestoreCmdData(serial, json)
        }
        if (this.EditModeCon.Value == 1) {
            if (snap.HasOwnProp("bp"))
                this._bpStr := snap.bp
            root := snap.root
            view := snap.HasOwnProp("view") ? snap.view : ""
            ; 跨修订恢复无法复用旧 ID。无分支视图的普通大宏仍可复用模板建树。
            rebuilt := false
            if StrLen(root)>=50000 && (!IsObject(view) || !view.Count) && !snap.data.Count && this._bpStr=="" {
                this._treeExport := ""
                this._StopTimeline(false)
                rebuilt := this._OpenPlainTree(root,true)
                if rebuilt
                    this._tlFirst := true
            }
            if !rebuilt
                this.InitTreeView(root, false, view)
            if (snap.HasOwnProp("bp"))
                this._NotifyBpChanged()
            this.ClearMultiSelection()
            this.CurItemID := 0
            if (IsObject(this.MacroTreeViewCon) && this.MacroTreeViewCon.HasMethod("Unselect"))
                this.MacroTreeViewCon.Unselect()
            if snap.HasOwnProp("timeline")
                this._TLRestore(snap.timeline)
            if snap.HasOwnProp("clickTriples")
                this._TLApplyClickTriples(snap.clickTriples)
        }
        else {
            this._treeExport := ""
            if snap.HasOwnProp("textMode") {
                ; 还原用户原文，包括逗号、空行、缩进及原有换行符。
                this._cleanSnapshot := snap.root
                this.MacroEditTextCon.Value := this._cleanSnapshot
            } else
                this.InitMacroText(snap.root)
        }
        if snap.HasOwnProp("targets")
            this._TLWriteTargets(snap.targets)
        this._NotifyMacroChanged()
    }

    ; 把某命令的 Data 快照写回数据文件并清缓存（与 SaveMacroCMDData 同链路）
    ; 注意：快照 serial 来自显示文本（英文模式可能是 "Key004"），
    ; 但数据文件键恒为中文序列码（"按键004"，AllocateCommandSerial 内部 GetLangKey 转回），
    ; 落盘与清缓存都必须用规范化键 cmdKey+序号。
    _RestoreCmdData(serial, json) {
        dummy := ""
        SplitSerialTextAndNumbers(serial, &textOnly, &dummy)
        cmdKey := GetCommandKey(textOnly)
        if (!MySoftData.DataFileMap.Has(cmdKey))
            return
        file := MySoftData.DataFileMap[cmdKey]
        normalized := cmdKey . dummy
        CfgWrite(json, file, SettingSection, normalized)
        if (MySoftData.DataCacheMap.Has(normalized))
            MySoftData.DataCacheMap.Delete(normalized)
        if (serial != normalized && MySoftData.DataCacheMap.Has(serial))
            MySoftData.DataCacheMap.Delete(serial)
    }

    ; 一组用户操作只记一次撤销（如整段粘贴、图形转线性）
    _BeginUndoBatch() {
        this._undoBatch += 1
    }

    _EndUndoBatch() {
        if (this._undoBatch > 0)
            this._undoBatch -= 1
        if (this._undoBatch == 0 && this._sideMode && this._pendingSideNotify)
            this._NotifyMacroChanged()
    }
