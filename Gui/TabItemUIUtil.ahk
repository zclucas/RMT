#Requires AutoHotkey v2.0
#Include ..\Main\Util\JsonUtil.ahk

; §17/§18 热重载广播封装：调用方须已更新内存模型；总线空闲时统一派发各订阅者
; （触发键重绑 / Worker CF / 语音重建 / 定时重建 / UI宏刷新），与折叠头 FoldTK 同生效链路
; §18 宏表即时持久化：宏表（非静态表）编辑 → 立即落盘（SaveTableItemInfo 整文件读-改-原子写），
; 不再依赖「应用并保存」；「应用并保存」只处理全局非热重载数据
HotReloadPublish(tableIndex, itemIndex := 0, persist := true) {
    global MyHotReloadBus, MySoftData
    if (persist && tableIndex >= 1 && IsObject(MySoftData) && MySoftData.HasProp("TableInfo")
        && tableIndex <= MySoftData.TableInfo.Length) {
        tableItem := MySoftData.TableInfo[tableIndex]
        if (IsObject(tableItem) && !IsStaticTable(tableItem)) {
            try {
                saved := SaveTableItemInfo(tableItem)
                if (saved && tableItem.HasOwnProp("_pendingMacroSave"))
                    tableItem.DeleteProp("_pendingMacroSave")
            } catch as e {
                ; 下次应用设置仍需重试，即使界面值与内存已一致。
                tableItem._pendingMacroSave := true
                RMTLogSys(RMT_LV_ERROR, "HotReloadPublish", Format("宏表落盘失败: tab={1} err={2}", tableIndex, e.Message))
            }
        }
    }
    if (IsSet(MyHotReloadBus) && IsObject(MyHotReloadBus))
        MyHotReloadBus.Publish(tableIndex, itemIndex)
}

; 宏列表数据操作层（XAML 版）
; 渲染由 MainWin.RenderTab 完成；本文件只做数据变更 + 触发重渲染。
; 编辑值回读统一走 MyMainWin.ReadTabValues（对应原生 RecycleTabItem）。

RecycleTabItem(tableItem) {
    MyMainWin.ReadTabValues(tableItem)
}

;增加宏配置
OnItemAddMacroBtnClick(tableItem, foldIndex, *) {
    ; VL/吸顶头偶发带回过期 foldIndex；AHK v2 越界直接抛错，先归一到现存模块
    if (!tableItem.Folds.Has(foldIndex)) {
        EnsureTableHasFold(tableItem)
        if (!tableItem.Folds.Has(foldIndex))
            foldIndex := tableItem.Folds.Length
        if (foldIndex < 1)
            return
    }
    fold := tableItem.Folds[foldIndex]
    if (GetFoldKind(fold, tableItem) == "Wheel") {
        Count := GetFoldItemCount(tableItem, fold)
        if (Count >= 8) {
            RmtDialog.Info(GetLang("轮盘最多只能添加8个"), GetLang("提示"))
            return
        }
    }
    MyMainWin.ReadTabValues(tableItem)
    AddIndex := GetFoldAddItemIndex(tableItem, foldIndex)
    fold.FoldState := false  ;没开打的话，自动打开

    item := MacroItem()
    item.FoldID := fold.ID
    ; 路径身份：新宏 = foldSeg.Macro{max+1}（父模块路径）
    item.ID := NewMacroPath(tableItem, item.FoldID)
    item.TimingSerial := AllocateCommandSerial("Timing")
    tableItem.Items.InsertAt(AddIndex, item)

    tableItem.RebuildIndex()
    RebuildTableLocator()
    MyMainWin.RenderTab(tableItem)
    ; §17 热重载：新增宏 live 广播（触发键重绑/语音/定时订阅者空闲重建）
    HotReloadPublish(tableItem.Index, 0)
}

;删除宏配置
OnItemDelMacroBtnClick(tableItem, index, *) {
    item := GetItemByIndex(tableItem, index)
    if (!item)
        return
    MyMainWin.ReadTabValues(tableItem)
    name := FormatMacroDeleteTarget(index, item.Remark)
    if (!RmtDialog.Confirm(Format(GetLang("确定删除宏「{1}」吗？"), name), GetLang("提示")))
        return

    index := GetItemIndexInTable(tableItem, item.ID)
    if (GetItemByIndex(tableItem, index) != item)
        return
    OnItemDelMacro(tableItem, index)
    MyMainWin.RenderTab(tableItem)
    ; §17 热重载：删除宏 live 广播 → 立即解除旧热键（防索引错位误触发错误宏）
    HotReloadPublish(tableItem.Index, 0)
}

OnItemDelMacro(tableItem, itemIndex) {
    ; 先松开仍按住的替换键，再删行。热键重绑是空闲定时器，删除和重绑之间的键抬起不能再去读已空的数组。
    try ReleaseTableItemHoldKeys(tableItem, itemIndex)
    tableItem.Items.RemoveAt(itemIndex)
    tableItem.RebuildIndex()
    RebuildTableLocator()
    try RebindAllTriggerKeys()
}

; 新增空模块，类型可在标题下拉框中选择。
OnItemAddFoldBtnClick(tableItem, foldIndex, *) {
    MyMainWin.ReadTabValues(tableItem)
    NormalizeFoldItemOrder(tableItem)
    fold := MacroFold()
    fold.ID := NewModulePath(tableItem)
    fold.Kind := "Trigger"
    groupID := MyMainWin._SelectedMacroGroup(tableItem.Index)
    fold.GroupID := MySoftData.MacroGroups.Has(groupID) ? groupID : "g1"
    tableItem.Folds.InsertAt(foldIndex + 1, fold)
    tableItem.RebuildIndex()
    MyMainWin.RenderTab(tableItem)
    HotReloadPublish(tableItem.Index, 0)
}

OnFoldKindChange(tableItem, foldIndex, *) {
    if (!tableItem.Folds.Has(foldIndex))
        return
    index := Integer(MyMainWin.ui.Query("FoldKind_" tableItem.Index "_" foldIndex ">SelectedIndex")) + 1
    if (index < 1 || index > FoldKinds().Length)
        return
    SetEmptyFoldKind(tableItem, tableItem.Folds[foldIndex], FoldKinds()[index])
}

; UI 禁用之外再次检查实时模型，防止延迟事件或旧界面绕过锁定。
SetEmptyFoldKind(tableItem, fold, kind) {
    if (!IsFoldKind(kind) || !GetFoldIndexInTable(tableItem, fold.ID))
        return false
    MyMainWin.ReadTabValues(tableItem)
    if (GetFoldKind(fold, tableItem) == kind)
        return false
    if (!CanChangeFoldKind(tableItem, fold)) {
        MyMainWin.RenderTab(tableItem)
        return false
    }
    defaults := MacroFold()
    for field in ["TKType", "TK", "GestureTK", "TriggerSource", "TriggerBindings", "StringTK", "VoiceKeywords",
        "HoldTime", "UnorderedTrigger", "PosMode", "Anchor", "OffsetX", "OffsetY", "PosX", "PosY"]
        fold.%field% := defaults.%field%
    fold.Kind := kind
    MyMainWin.RenderTab(tableItem)
    HotReloadPublish(tableItem.Index, 0)
    return true
}

;删除模块
OnItemDelFoldBtnClick(tableItem, foldIndex, *) {
    if (!tableItem.Folds.Has(foldIndex))
        return
    if (tableItem.Folds.Length == 1) {
        RmtDialog.Info(GetLang("最后一个模块，不可删除！！！"), GetLang("提示"))
        return
    }

    MyMainWin.ReadTabValues(tableItem)
    fold := tableItem.Folds[foldIndex]
    name := FormatMacroDeleteTarget(foldIndex, fold.Remark)
    count := GetFoldItems(tableItem, fold).Length
    if (!RmtDialog.Confirm(Format(GetLang("确定删除模块「{1}」及其中的 {2} 条宏吗？"), name, count), GetLang("提示")))
        return

    foldIndex := GetFoldIndexInTable(tableItem, fold.ID)
    if (!foldIndex || tableItem.Folds[foldIndex] != fold || tableItem.Folds.Length == 1)
        return
    ; 先松开按住的键，避免删空后键抬起打到空数组。
    keep := []
    for index, item in tableItem.Items {
        if (item.FoldID == fold.ID) {
            try ReleaseTableItemHoldKeys(tableItem, index)
        } else {
            keep.Push(item)
        }
    }
    tableItem.Items := keep
    tableItem.Folds.RemoveAt(foldIndex)
    tableItem.RebuildIndex()
    RebuildTableLocator()
    try RebindAllTriggerKeys()
    MyMainWin.RenderTab(tableItem)
    ; §17 热重载：删除模块 live 广播 → 立即解除旧模块开关热键（防 foldIndex 错位切换错误模块）
    HotReloadPublish(tableItem.Index, 0)
}

FormatMacroDeleteTarget(index, remark) {
    remark := Trim(remark, " `t`r`n")
    return "#" index (remark == "" ? "" : " " remark)
}

;编辑字串宏触发键
OnItemEditTriggerStr(tableItem, index, *) {
    MyMainWin.ReadTabValues(tableItem)
    item := tableItem.Items[index]
    triggerStr := item.TK

    SureAction(sureTriggerKey) {
        item.TK := sureTriggerKey
        MyMainWin.RenderTab(tableItem)
        ; §17 热重载：字串宏触发键 live 广播 → 立即重绑热键/热串（与折叠头 FoldTK 同链路，不必等保存）
        HotReloadPublish(tableItem.Index, index)
    }

    MyTriggerStrGui.SaveBtnAction := OnSaveSetting
    MyTriggerStrGui.SureBtnAction := SureAction
    MyTriggerStrGui.ShowGui(triggerStr, 0, false)
}

;自定义编辑触发按键（触发键按钮右键）
;菜单在主窗的 WPF ContextMenu 里：语音触发设置 / 自定义触发串
OnItemCustomEditTriggerStr(tableItem, index, *) {
    MyMainWin.ReadTabValues(tableItem)
    ; 列表点击回调里不直接开弹层，延后一帧再弹
    SetTimer(ObjBindMethod(MyMainWin, "OpenTriggerKeyMenu", tableItem, index), -50)
}

; 原「自定义触发串」InputBox 逻辑（保留，走菜单项）
OnItemCustomEditTriggerStrInput(tableItem, index, *) {
    item := tableItem.Items[index]
    CustomTK := RmtDialog.Input(GetLang("请输入自定义触发按键："), "修改", item.TK)
    if CustomTK.Result = "Cancel"
        return
    item.TK := CustomTK.Value
    MyMainWin.RenderTab(tableItem)
    ; §17 热重载：自定义触发串 live 广播 → 立即重绑热键/热串
    HotReloadPublish(tableItem.Index, index)
}

; 语音触发设置（语音关键词配置窗口入口）
OnItemVoiceTriggerSetting(tableItem, index, *) {
    ; 入口可能来自 VL 的延迟回调，也可能来自右键菜单；统一兜底，
    ; 避免窗口已被引擎回收时异常沿事件线程冒泡到主界面。
    try {
        if (!IsSet(MyVoiceGui) || !IsObject(MyVoiceGui))
            return
        MyVoiceGui.ShowGui(tableItem, index)
    } catch as err {
        if (IsSet(RmtDialog))
            try RmtDialog._Trace("VoiceTrigger failed idx=" index ": " err.Message)
    }
}

;编辑宏条目的触发键
OnItemEditTriggerKey(tableItem, index, mode := "", *) {
    mode := mode == "joy" || mode == "keyboard" ? mode : ""
    item := tableItem.Items[index]
    triggerKey := item.TK

    SureAction(sureTriggerKey, timeValue, unorderedTrigger) {
        MyMainWin.ReadTabValues(tableItem)
        item.TK := sureTriggerKey
        item.HoldTime := timeValue
        item.UnorderedTrigger := unorderedTrigger
        MyMainWin.RenderTab(tableItem)
        ; §17 热重载：广播条目触发键变更 → 立即重绑热键（含顺序/反向组合键）
        HotReloadPublish(tableItem.Index, index)
    }

    MyTriggerKeyGui.SaveBtnAction := OnSaveSetting
    MyTriggerKeyGui.SureBtnAction := SureAction
    MyTriggerKeyGui.UnorderedTrigger := item.UnorderedTrigger
    MyTriggerKeyGui.ShowGui(triggerKey, item.HoldTime, false, mode)
}

;编辑定时器
OnItemEditTiming(tableItem, index, *) {
    item := tableItem.Items[index]
    SerialStr := item.TimingSerial
    if (!RegExMatch(SerialStr, "^Timing\d+$")) {
        SerialStr := AllocateCommandSerial("Timing")
        item.TimingSerial := SerialStr
    }
    MyTimingGui.ShowGui(SerialStr, tableItem, index)
}

OnItemEditMacroSetting(tableItem, index, *) {
    MyMacroSettingGui.OwnerHwnd := MainSoftData.MyGui.Hwnd
    MyMacroSettingGui.ShowGui(tableItem, index)
}

OnItemMenuMacroSettingClick(tableItem, index, *) {
    MyMenuMacroSettingGui.ShowGui(tableItem, index)
}

; F3：主编辑器断点落盘（与 SureAction 同一落盘链路：写 item 字段 + 热重载广播到 Worker）
PersistItemBreakpoints(item, tableItem, bpStr) {
    if (!IsObject(item))
        return
    item.Breakpoints := bpStr
    HotReloadPublish(tableItem.Index, 0)
}

; 仅登记从宏列表打开的顶层编辑器，嵌套分支可以独立打开。
class ItemMacroEditors {
    static windows := Map()
    ; 草稿只供编辑界面读取。列表其他字段随时可能触发整表写盘，不能提前改运行模型。
    static drafts := Map()

    static Text(item) {
        return this.drafts.Has(item) ? this.drafts[item].text : item.Macro
    }

    ; 一张宏表只写一次。同一编辑器修改的目标正文随主宏落盘，失败时一起回退。
    static SaveItem(tableItem,item,sureMacro) {
        current := GetItemIndexInTable(tableItem,item.ID)
        if !current || tableItem.Items[current] != item || !MySoftData.TableInfo.Has(tableItem.Index)
            || MySoftData.TableInfo[tableItem.Index] != tableItem
            throw Error(GetLang("宏不存在"))
        editor := this.windows.Get(tableItem.ID "|" item.ID,"")
        draft := this.drafts.Get(item,"")
        if IsObject(draft) && draft.HasOwnProp("inlineBase") && !(item.Macro==draft.inlineBase)
            throw Error(GetLang("无法安全转换"))
        targets := IsObject(editor) && editor.HasOwnProp("_tlTargetEdits") ? editor._tlTargetEdits
            : IsObject(draft) && draft.HasOwnProp("targets") ? draft.targets : Map()
        pending := Map()
        for target,table in targets {
            entry := this.drafts.Get(target,"")
            if !IsObject(entry) || !entry.HasOwnProp("inlineBase")
                continue
            if table!=tableItem || GetItemTableGlobal(target.ID)!=table || !(i := GetItemIndexInTable(table,target.ID))
                || table.Items[i]!=target || !(target.Macro==entry.inlineBase)
                throw Error(GetLang("无法安全转换"))
            pending[target] := entry
        }
        previous := item.Macro, criticalState := A_IsCritical
        Critical("On")
        try {
            item.Macro := sureMacro
            for target,entry in pending
                target.Macro := entry.text
            if !IsStaticTable(tableItem) && !SaveTableItemInfo(tableItem)
                throw Error(GetLang("宏保存失败，请检查配置文件后重试。"))
        } catch as err {
            item.Macro := previous
            for target,entry in pending
                target.Macro := entry.inlineBase
            throw err
        } finally Critical(criticalState)
        if tableItem.HasOwnProp("_pendingMacroSave")
            tableItem.DeleteProp("_pendingMacroSave")
        targets.Clear()
        this.Applied(item)
        for target,entry in pending {
            ; 目标原来已有独立编辑器草稿时，保留它的钩子和视图，由原保存流程处理。
            if entry.HasOwnProp("inlineOnly")
                this.Applied(target)
            else
                entry.DeleteProp("inlineBase")
            try MyMainWin.RefreshItemRow(tableItem.Index,GetItemIndexInTable(tableItem,target.ID))
        }
        try this.RefreshReferences(item)
        HotReloadPublish(tableItem.Index, 0, false)
        MyMainWin.RefreshItemRow(tableItem.Index, current)
    }

    ; 目标正文由临时轨道、条目编辑器和列表共用。仅更新草稿，整表保存前不改运行数据。
    static StageTarget(table,item,text) {
        draft := this.drafts.Get(item,"")
        if !IsObject(draft)
            draft := {hooks:"",view:"",tableID:table.ID,action:ObjBindMethod(this,"SaveItem",table,item),inlineOnly:true}
        else
            draft := draft.Clone()
        if !draft.HasOwnProp("inlineBase")
            draft.inlineBase := item.Macro
        draft.text := text
        if draft.HasOwnProp("inlineOnly") && text==item.Macro {
            this.Applied(item)
        } else {
            this.drafts[item] := draft
            try MyMainWin.MarkSettingDirty("宏指令编辑器")
        }
        try MyMainWin.RefreshItemRow(table.Index,GetItemIndexInTable(table,item.ID))
    }

    static RefreshReferences(item,source:="") {
        for key,editor in this.windows.Clone() {
            if !(editor is MacroEditGui) || editor==source || !editor.HasOwnProp("_tlScopes")
                continue
            for path,child in editor._tlScopes {
                if child.HasOwnProp("targetItem") && child.targetItem==item {
                    editor._ScheduleTimeline()
                    break
                }
            }
        }
    }

    static Stage(editor) {
        item := editor._tlOwner
        this.drafts[item] := {text:GetLangMacro(editor.GetMacroStr(), 2), hooks:editor._tlHooks,
            tableID:editor.WindowBindingContext.TableID, action:editor.SureBtnAction, view:editor._TLCaptureView(),targets:editor._tlTargetEdits}
        this.RefreshReferences(item,editor)
        MyMainWin.MarkSettingDirty("宏指令编辑器")
        t := GetTableIndexByID(editor.WindowBindingContext.TableID)
        if t && (i := GetItemIndexInTable(MySoftData.TableInfo[t], item.ID))
            MyMainWin.RefreshItemRow(t,i)
    }

    static Applied(item) {
        if !this.drafts.Has(item)
            return
        this.drafts.Delete(item)
        if !this.drafts.Count && MyMainWin.HasOwnProp("_settingDirty") && MyMainWin._settingDirty.Has("宏指令编辑器") {
            MyMainWin._settingDirty.Delete("宏指令编辑器")
            pendingMacro := false
            for ctrl,page in MyMainWin._settingDirty
                if page=="macro"
                    pendingMacro := true
            if !pendingMacro
                try MyMainWin.ui.Update("SetNavText_macro", "Text", GetLang("宏"))
            MyMainWin._RefreshSettingDirtyState()
        }
    }

    static ApplyPending() {
        for key,editor in this.windows.Clone() {
            if (editor is MacroEditGui && !editor._itemOpening && !editor._closed && editor._HasMacroChanges()
                && !editor.ApplyMacro())
                return false
        }
        ; 先保存引用方，确保关闭窗口后点全局保存仍然能一起写回目标和主宏。
        queue := [], remaining := []
        for item,draft in this.drafts
            (draft.HasOwnProp("targets") && draft.targets.Count ? queue : remaining).Push([item,draft])
        return this.ApplyDrafts(queue) && this.ApplyDrafts(remaining)
    }

    static ApplyDrafts(queue) {
        for pair in queue {
            item := pair[1], draft := pair[2]
            if this.drafts.Get(item,"")!=draft
                continue
            ; 删除、替换条目后，不得把旧草稿写入同位置的新宏。
            t := GetTableIndexByID(draft.tableID)
            if !t || !(i := GetItemIndexInTable(MySoftData.TableInfo[t],item.ID))
                || MySoftData.TableInfo[t].Items[i] != item {
                this.Applied(item)
                continue
            }
            if !MacroEditGui.Prototype._TLApplyHooks(draft.action,draft.text,draft.hooks,item,0)
                return false
            MacroEditGui.Prototype._TLStoreView(draft.view)
        }
        return true
    }

    static Activate(key) {
        if (!this.windows.Has(key))
            return false
        editor := this.windows[key]
        ; Show 内部会让出消息循环，句柄就绪前也要拦住重入。
        if (editor._itemOpening || (editor is MacroGraphGui && IsObject(editor.ui)
            && !editor.ui.wpfHwnd && !editor.ui.HasOwnProp("_loadedOnce")))
            return true
        hwnd := IsObject(editor.ui) ? editor.ui.wpfHwnd : 0
        if (!hwnd || !DllCall("IsWindow", "Ptr", hwnd)) {
            this.Release(editor)
            return false
        }
        target := "ahk_id " hwnd
        try {
            if (WinGetMinMax(target) == -1)
                WinRestore(target)
            if (!WinActive(target) && !DllCall("user32\SetForegroundWindow", "Ptr", hwnd))
                WinActivate(target)
        }
        return true
    }

    static Release(editor) {
        if (!editor.HasOwnProp("_itemKey"))
            return
        key := editor._itemKey
        if (this.windows.Get(key, "") == editor)
            this.windows.Delete(key)
        editor.DeleteProp("_itemKey")
    }

    static Open(context, macro, sureAction, useGraph, tableItem := "", item := "") {
        key := context.TableID "|" context.ItemID
        if (this.Activate(key))
            return
        if (useGraph)
            editor := MacroGraphGui()
        else {
            ; 从图形节点切回时只传入绑定上下文，恢复条目才能正确暂存。
            if !IsObject(item) && (t := GetTableIndexByID(context.TableID)) {
                tableItem := MySoftData.TableInfo[t]
                if (i := GetItemIndexInTable(tableItem,context.ItemID))
                    item := tableItem.Items[i]
            }
            editor := MyMacroGui._closed && !MyMacroGui.HasOwnProp("_itemKey") ? MyMacroGui : MacroEditGui()
            editor._tlOwner := item
            editor._bpAllowed := IsObject(item)
            editor._bpStr := IsObject(item) && item.HasProp("Breakpoints") ? item.Breakpoints : ""
            editor.OnBpChanged := IsObject(item) ? PersistItemBreakpoints.Bind(item, tableItem) : ""
            editor.SureFocusCon := MainSoftData.BtnSave
            editor.SaveBtnAction := OnSaveSetting
        }
        editor.SureBtnAction := sureAction
        editor._itemKey := key
        editor._itemOpening := true
        this.windows[key] := editor
        try {
            if (useGraph)
                editor.ShowGui(macro, context)
            else
                editor.ShowGui(macro, true, context)
        } catch {
            this.Release(editor)
            throw
        } finally {
            editor._itemOpening := false
            if (!IsObject(editor.ui) || (!useGraph && (!editor.ui.wpfHwnd || editor._closed)))
                this.Release(editor)
        }
    }
}

; 编辑按钮：空宏按「首选编辑器」；已有配置则看首条是否图形开始节点
OnItemEditMacro(tableItem, index, *) {
    item := tableItem.Items[index]
    if (ItemMacroEditors.Activate(tableItem.ID "|" item.ID))
        return
    macro := ItemMacroEditors.Text(item)

    SureAction := ObjBindMethod(ItemMacroEditors,"SaveItem",tableItem,item)

    useGraph := false
    if (IsEmptyMacroStr(macro))
        useGraph := (RuntimeChoice.Key("PreferredMacroEditor", MainSoftData.PreferredMacroEditor) == "图形节点")
    else
        useGraph := IsMacroFirstCmdGraphStart(macro)

    if (!useGraph)
        MySoftData.SpecialTableItem.Items[1].Mode := item.Mode
    ItemMacroEditors.Open({TableID: tableItem.ID, ItemID: item.ID}, macro, SureAction, useGraph && !ItemMacroEditors.drafts.Has(item), tableItem, item)
}

OnItemEditReplaceKey(tableItem, index, *) {
    item := tableItem.Items[index]
    replaceKey := item.Macro

    SureAction(sureMacro) {
        item.Macro := sureMacro
        ; §18 替换宏内容即时持久化 + Worker 热重载
        HotReloadPublish(tableItem.Index, 0)
        MyMainWin.RefreshItemRow(tableItem.Index, index)
    }

    MyReplaceKeyGui.SureBtnAction := SureAction
    MyReplaceKeyGui.ShowGui(replaceKey)
}

OnItemForbidToggle(tableItem, index, *) {
    item := tableItem.Items[index]
    if (!item)
        return
    MyMainWin.ReadTabValues(tableItem)
    item.Forbid := !item.Forbid
    if (MyMainWin._useVirtual.Has(tableItem.Index))
        MyMainWin._vl.RefreshRow(tableItem.Index, index)
    else
        MyMainWin.RefreshItemRow(tableItem.Index, index)
    HotReloadPublish(tableItem.Index, 0)
}

OnItemMoveUp(tableItem, index, *) {
    if (index == 1) {
        RmtDialog.Info(GetLang("上面没有元素，无法上移！！！"))
        return
    }
    MyMainWin.ReadTabValues(tableItem)
    SwapTableContent(tableItem, index, index - 1)
    ; Epic5 虚拟化：先换集合顺序再刷两行（VM 槽位数据随模型更新）
    if (MyMainWin._useVirtual.Has(tableItem.Index))
        MyMainWin._vl.MoveRow(tableItem.Index, index, index - 1)
    ; 增量：只刷新被交换两行，不整列表重建（滚动位置不复位）
    MyMainWin.RefreshItemRow(tableItem.Index, index - 1)
    MyMainWin.RefreshItemRow(tableItem.Index, index)
    ; §17 热重载：上移改变索引 → 重绑触发键（防热键闭包数字索引错位）
    HotReloadPublish(tableItem.Index, 0)
}

OnItemMoveDown(tableItem, index, *) {
    lastIndex := tableItem.Items.Length
    if (lastIndex == index) {
        RmtDialog.Info(GetLang("下面没有元素，无法下移！！！"))
        return
    }
    MyMainWin.ReadTabValues(tableItem)
    SwapTableContent(tableItem, index, index + 1)
    if (MyMainWin._useVirtual.Has(tableItem.Index))
        MyMainWin._vl.MoveRow(tableItem.Index, index, index + 1)
    ; 增量：只刷新被交换两行，不整列表重建（滚动位置不复位）
    MyMainWin.RefreshItemRow(tableItem.Index, index + 1)
    MyMainWin.RefreshItemRow(tableItem.Index, index)
    ; §17 热重载：下移改变索引 → 重绑触发键（防热键闭包数字索引错位）
    HotReloadPublish(tableItem.Index, 0)
}

FoldFrontHelpTip() {
    str1 := GetLang("目标窗口用于指定本模块操作的窗口。")
    str2 := GetLang("选择「所有窗口」时不限制窗口；选择「句柄」或「窗口信息」时，模块触发键只在匹配窗口处于前台时生效。")
    str3 := GetLang("勾选「设置 - 仅前台运行宏」后，前台窗口不匹配则终止正在运行的宏。")
    str4 := GetLang("浮窗宏的面板会附着到匹配的窗口。宏设置和宏指令可以引用父级目标窗口，修改父级后自动跟随。")
    return Format("{}`n{}`n{}`n{}", str1, str2, str3, str4)
}

OnFoldFrontHelp(tableItem, foldIndex, *) {
    ; 兼容旧调用：现已改为悬停提示
}

OnFoldFrontInfoEdit(tableItem, foldIndex, *) {
    fold := tableItem.Folds[foldIndex]
    if (MyMainWin._useVirtual.Has(tableItem.Index)) {
        ; Epic5：fold 头 TextBox 在 DataTemplate 内无命名控件，读模型（点按钮前 LostFocus 已 VL_CHANGE 写回）
        frontCtrl := { Value: fold.FrontInfo }
    } else {
        frontCtrl := CtrlAdapter("FoldFront_" tableItem.Index "_" foldIndex, MyMainWin.ui, "Text")
    }
    SureAction() {
        newInfo := frontCtrl.Value
        oldInfo := fold.FrontInfo
        fold.FrontInfo := newInfo
        if (oldInfo != newInfo && IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui))
            MyUIMacroGui.DestroyFoldPanels(fold.ID)
        try {
            if (MyMainWin._useVirtual.Has(tableItem.Index))
                MyMainWin._vl.Init(tableItem.Index, tableItem)
            else
                MyMainWin.ui.Update("FoldFront_" tableItem.Index "_" foldIndex, "Text", newInfo)
        }
        ; §17 热重载：窗口条件（FrontInfo）live 广播 → 重绑热键（HotIfWinActive 新条件即时生效）
        HotReloadPublish(tableItem.Index, 0)
    }
    MyFrontInfoGui.SureAction := SureAction
    MyFrontInfoGui.ShowGui(frontCtrl, true)
}

OnFoldBtnClick(tableItem, foldIndex, *) {
    fold := tableItem.Folds[foldIndex]
    MyMainWin.ReadTabValues(tableItem)
    fold.FoldState := !fold.FoldState
    ; §18 折叠状态持久化改防抖：点击只改内存，停手 1s 后统一写盘（原同步写 111KB 整文件，单次 200~400ms 卡手）
    FoldStateSaveDebounce(tableItem)
    t := tableItem.Index
    if (MyMainWin._useVirtual.Has(t)) {
        ; 折叠只切换模块可见性，保留虚拟列表结构
        MyMainWin._vl.FoldToggle(t, foldIndex, fold.FoldState)
        return
    }
    ; A: 折叠只切整组容器 Visibility + 图标文字，不重建整表（千条级展开/折叠瞬间完成，滚动位置保留）
    ;    Update 路径不解 XAML 实体（仅解 &#x0A;/&#x0D;），须传实际字符非实体串，否则图标变字面 &#xE76C;
    MyMainWin.ui.Update("FoldItems_" t "_" foldIndex, "Visibility", fold.FoldState ? "Collapsed" : "Visible")
    MyMainWin.ui.Update("FoldGlyph_" t "_" foldIndex, "Text", fold.FoldState ? Chr(0xE76C) : Chr(0xE70D))
    ; 展开折叠：补绑组内行事件（渲染时折叠态行跳过了 BindEvent，_Bind 清旧再挂幂等）
    if (!fold.FoldState) {
        for i, item in tableItem.Items {
            if (item.FoldID == fold.ID)
                MyMainWin._BindItemRow(t, i)
        }
    }
}

; 折叠状态防抖落盘：连续点击只写最后一次（SetTimer 负周期单发，每次点击重置）
global FoldSavePending := Map()

FoldStateSaveDebounce(tableItem) {
    global FoldSavePending
    if (IsStaticTable(tableItem))
        return
    FoldSavePending[tableItem.Index] := tableItem
    SetTimer(FoldSaveDebounceFlush, -1000)
}

FoldSaveDebounceFlush() {
    global FoldSavePending
    for _, tableItem in FoldSavePending {
        try SaveTableItemInfo(tableItem)
        catch as e
            RMTLogSys(RMT_LV_ERROR, "FoldSaveDebounce", Format("折叠状态落盘失败: {1}", e.Message))
    }
    FoldSavePending := Map()
}

OnFoldTriggerSourceChange(tableItem, foldIndex, *) {
    index := Integer(MyMainWin.ui.Query("FoldSource_" tableItem.Index "_" foldIndex ">SelectedIndex")) + 1
    if (index < 1 || index > FoldTriggerSources().Length)
        return
    MyMainWin.ReadTabValues(tableItem)
    if (SetFoldTriggerSource(tableItem.Folds[foldIndex], FoldTriggerSources()[index])) {
        MyMainWin.RenderTab(tableItem)
        HotReloadPublish(tableItem.Index, 0)
    }
}

OnFoldTriggerEdit(tableItem, foldIndex, *) {
    if (!tableItem.Folds.Has(foldIndex))
        return
    fold := tableItem.Folds[foldIndex]
    switch source := GetFoldTriggerSource(fold) {
        case "Keyboard", "Joy": OnFlodTKEditClick(tableItem, foldIndex, source == "Joy" ? "joy" : "keyboard")
        case "Mouse", "Touch": OnFoldEditGesture(tableItem, foldIndex, source)
        case "Voice": MyVoiceGui.ShowGui(tableItem, foldIndex, false, true)
        case "String":
            MyMainWin.ReadTabValues(tableItem)
            SureAction(value) {
                fold.StringTK := value
                MyMainWin.RenderTab(tableItem)
                HotReloadPublish(tableItem.Index, 0)
            }
            MyTriggerStrGui.SaveBtnAction := OnSaveSetting
            MyTriggerStrGui.SureBtnAction := SureAction
            MyTriggerStrGui.ShowGui(fold.StringTK, 0, false)
    }
}

OnFlodTKEditClick(tableItem, foldIndex, mode := "", *) {
    mode := mode == "joy" || mode == "keyboard" ? mode : ""
    fold := tableItem.Folds[foldIndex]
    SureAction(sureTriggerKey, timeValue, unorderedTrigger) {
        MyMainWin.ReadTabValues(tableItem)
        fold.TK := sureTriggerKey
        fold.HoldTime := timeValue
        fold.UnorderedTrigger := unorderedTrigger
        MyMainWin.RenderTab(tableItem)
        ; §18 折叠头触发键即时持久化 + 重绑（与 _ApplyChange FoldTK 同链路）
        HotReloadPublish(tableItem.Index, 0)
    }

    MyTriggerKeyGui.SaveBtnAction := OnSaveSetting
    MyTriggerKeyGui.SureBtnAction := SureAction
    MyTriggerKeyGui.UnorderedTrigger := fold.UnorderedTrigger
    MyTriggerKeyGui.ShowGui(fold.TK, fold.HoldTime, false, mode)
}

; §2 模块禁用切换：按钮态（非勾选框）；复用开关热键同链路
OnFoldForbidToggleClick(tableItem, foldIndex, *) {
    MyMainWin.ReadTabValues(tableItem)
    OnFoldSwitchHotkey(tableItem.Index, foldIndex)
}

; §2 模块启用/禁用开关快捷键：弹触发键编辑窗，仅取按键值（切换模块启用状态用，无需长按/顺序语义）
OnFoldForbidHKEditClick(tableItem, foldIndex, *) {
    fold := tableItem.Folds[foldIndex]
    MyMainWin.ReadTabValues(tableItem)
    SureAction(sureTriggerKey, timeValue, unorderedTrigger) {
        fold.ForbidHotkey := sureTriggerKey
        MyMainWin.RenderTab(tableItem)
        ; §18 模块开关热键即时持久化 + 重绑（BindFoldSwitchHotkey 生效）
        HotReloadPublish(tableItem.Index, 0)
    }

    MyTriggerKeyGui.SaveBtnAction := OnSaveSetting
    MyTriggerKeyGui.SureBtnAction := SureAction
    MyTriggerKeyGui.UnorderedTrigger := false
    MyTriggerKeyGui.ShowGui(fold.ForbidHotkey, 500, false)
}

; 模块内条目数（用于轮盘宏 8 上限校验）
GetFoldItemCount(tableItem, fold) {
    count := 0
    for item in tableItem.Items {
        if (item.FoldID == fold.ID)
            count++
    }
    return count
}

; 在模块内新增条目的插入下标（表内顺序）：
; 归属该模块的条目之后；无归属条目时取该模块之前的最后条目之后（保持模块区块顺序）
GetFoldAddItemIndex(tableItem, FoldIndex) {
    ; AHK v2：Folds[越界] 抛 Invalid index，不能再靠空值回落
    if (!tableItem.Folds.Has(FoldIndex))
        return tableItem.Items.Length + 1
    fold := tableItem.Folds[FoldIndex]
    if (!fold)
        return tableItem.Items.Length + 1
    lastIdx := 0
    for i, item in tableItem.Items {
        if (item.FoldID == fold.ID) {
            lastIdx := i
        } else if (lastIdx != 0) {
            break   ; 已越过本折叠的条目区
        }
    }
    if (lastIdx != 0)
        return lastIdx + 1

    ; 模块无条目：插到前一个「有条目」模块区块的末尾（保持模块条目连续）。
    ; 注意必须找 prevFold 的【最后】一个条目；取第一个会把新模块条目插进上一模块中间，
    ; Items 数组顺序与模块顺序错开，行号就乱了。
    loop FoldIndex - 1 {
        f := FoldIndex - A_Index
        prevFold := tableItem.Folds[f]
        if (!prevFold)
            continue
        lastIdx := 0
        for i, item in tableItem.Items {
            if (item.FoldID == prevFold.ID)
                lastIdx := i
            else if (lastIdx != 0)
                break   ; 已越过本折叠的条目区
        }
        if (lastIdx != 0)
            return lastIdx + 1
    }
    return 1
}

; 按模块顺序稳定重排 Items（模块内保持原有相对顺序；FoldID 悬空的条目排在最后，不丢数据）。
; 用于修复历史版本「新增模块插错位」造成的 Items 顺序与模块顺序错开（行号乱序）。
NormalizeFoldItemOrder(tableItem) {
    ; 一次分组并保留组内原序，返回归位后的行号供虚拟列表复用。
    groups := Map(), rows := Map(), orphaned := []
    for fold in tableItem.Folds
        groups[fold.ID] := []
    for item in tableItem.Items
        groups.Get(item.FoldID, orphaned).Push(item)
    ordered := []
    for fold in tableItem.Folds {
        indices := []
        for item in groups[fold.ID] {
            ordered.Push(item)
            indices.Push(ordered.Length)
        }
        rows[fold.ID] := indices
    }
    for item in orphaned
        ordered.Push(item)
    if (ordered.Length == tableItem.Items.Length)
        tableItem.Items := ordered
    else {
        ; 兼容重复模块 ID 的异常配置，未重排时使用原行号。
        for id in groups
            rows[id] := []
        for i, item in tableItem.Items
            if (rows.Has(item.FoldID))
                rows[item.FoldID].Push(i)
    }
    return rows
}

OnUIMacroSettingClick(tableItem, macroIndex, *) {
    MyUIMacroSettingGui.ShowGui(tableItem, macroIndex)
}

; ============================================================
; §23 网络触发：条目触发 URL 辅助 + 说明弹窗
; 触发码=条目 ID，动作由 path 决定：
;   单次 http://127.0.0.1:{端口}/macro/{ID}
;   循环 http://127.0.0.1:{端口}/macro/{ID}/on
;   终止 http://127.0.0.1:{端口}/macro/{ID}/off
; ============================================================

NetworkGetPort() {
    global MainSoftData
    return MainSoftData.HasProp("NetworkPort") ? Integer(MainSoftData.NetworkPort) : 16888
}

; 拼接条目触发 URL（action 空=单次；"on"/"off"=循环/终止；127.0.0.1 固定回环）
NetworkGetTriggerUrl(macroID, action := "") {
    url := "http://127.0.0.1:" NetworkGetPort() "/macro/" macroID
    if (action != "")
        url .= "/" action
    return url
}

; 复制条目触发 URL 到剪贴板（默认单次，不带 /on）
OnItemNetworkCopyUrl(tableItem, index, action := "", *) {
    item := tableItem.Items[index]
    if (!item || item.ID == "")
        return
    url := NetworkGetTriggerUrl(item.ID, action)
    OnItemNetworkCopyClipboard(url, GetLang("已复制：") url)
}

; 网络宏条目触发键列点击/右键：不弹菜单，直接复制单次 URL（循环/终止等在「?」说明弹窗里可复制）

; 网络触发说明弹窗（触发键左侧「?」按钮）：五条触发示例，各带复制
OnItemNetworkHelp(tableItem, index, *) {
    item := tableItem.Items[index]
    if (!item || item.ID == "")
        return
    try NetworkShowHelpDialog(item.ID)
    catch as err {
        try RmtDialog._Trace("NetworkHelp failed: " err.Message)
        try RmtDialog.Info(GetLang("无法打开网络触发说明") "`n" err.Message)
    }
}

; 主窗口 HWND 可能在引擎重启后失效；失效句柄不能当 Owner，否则 CreateWindowEx 会崩引擎。
NetworkResolveOwnerHwnd() {
    hwnd := 0
    try {
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui) && MyMainWin.ui.wpfHwnd)
            hwnd := Integer(MyMainWin.ui.wpfHwnd)
    }
    if (hwnd && !DllCall("user32\IsWindow", "Ptr", hwnd, "Int"))
        hwnd := 0
    if (IsSet(XamlWin))
        hwnd := XamlWin.ModalOwner(hwnd)
    return hwnd
}

; 网络触发说明弹窗。macroID 为空 = 通用模式（设置页入口，URL 用 {条目ID} 占位）；
; 传入条目 ID = 条目模式（网络表「?」按钮，URL 行为该条目的真实链接，可复制）
NetworkShowHelpDialog(macroID := "") {
    port := NetworkGetPort()
    isItem := (macroID != "")
    idPart := isItem ? macroID : "{" GetLang("条目ID") "}"
    urlBase := "http://127.0.0.1:" port "/macro/" idPart
    owner := NetworkResolveOwnerHwnd()
    try XAMLHost.EnsureDaemonHealthy()

    titleHeight := XAMLHost.GetTitleBarHeight()
    fs := XAMLHost.FontSize()
    display := XAMLHost.EditorDisplay(owner)
    maxH := Floor(display.WorkHeight - 24)
    ; 矮屏优先增加示例宽度，减少链接换行。
    scale := XAMLHost.GetUiScale()
    preferredW := Round(580 * Max(1, scale) * (maxH < 500 * scale ? 1.25 : 1))
    winW := Min(Floor(display.WorkWidth - 24), preferredW)
    fontFamily := ""
    try {
        if (IsSet(MainSoftData) && MainSoftData.HasProp("FontType") && MainSoftData.FontType != "")
            fontFamily := MainSoftData.FontType
    }

    main := XAML_Generator("Grid").Background("{DynamicResource BgColor}")
    if (fontFamily != "")
        main.TextElement_FontFamily(fontFamily)
    main.TextElement_FontSize(fs)
    main.Rows(titleHeight, "*", "Auto")

    ; 标题栏（与 RmtDialog 同壳：拖拽区 + 统一关闭钮）
    XAMLHost.AddTitleBar(main, GetLang("网络触发说明"), titleHeight, "BtnClose", , "Images\Soft\HttpRequest.png")

    ; 按示例实际高度撑开，超出工作区才等比收小正文，五组示例始终完整可见。
    body := main.Add("Viewbox").Grid_Row(1).Stretch("Uniform").StretchDirection("DownOnly").Margin("16,12,16,0")
    layoutW := Min(preferredW, Round(winW * Max(1, 450 * scale / maxH)))
    panel := body.Add("StackPanel").Width(layoutW - 32)

    titleVar := GetLang("窗口标题")
    countVar := GetLang("次数")
    exArr := [
        { title: GetLang("触发：单次触发宏"), text: urlBase },
        { title: GetLang("循环触发：循环执行宏"), text: urlBase "/on" },
        { title: GetLang("终止宏：终止执行宏"), text: urlBase "/off" },
        { title: GetLang("变量触发：设置窗口标题、次数全局变量然后触发宏"), text: urlBase "/on?" titleVar "=文档1&" countVar "=3" },
        { title: GetLang("变量触发：通过POST+JSON设置全局变量值后触发宏"), text: 'curl -X POST -H "Content-Type: application/json" -d "{\"' titleVar '\":\"文档1\"}" ' urlBase }
    ]
    exIdx := 0
    for , ex in exArr {
        exIdx++
        panel.Add("TextBlock").Text(ex.title).Foreground("{DynamicResource TextMain}")
            .TextWrapping("Wrap").Margin(exIdx == 1 ? "0,0,0,2" : "0,10,0,2")
        exRow := panel.Add("Grid").Margin("0,0,0,0")
        exRow.Cols("*", "Auto")
        exRow.Add("TextBlock").Name("NetworkUrl" exIdx).Grid_Column(0).Text(ex.text).Foreground("{DynamicResource Accent}")
            .FontSize(XAMLHost.FontSize(-2)).VerticalAlignment("Center").TextWrapping("Wrap")
        exRow.Add("Button").Grid_Column(1).Name("BtnEx" exIdx).Content(GetLang("复制"))
            .MinWidth(56).Padding("8,2").MinHeight(24).VerticalAlignment("Center").Margin("8,0,0,0").Cursor("Hand")
    }

    ; —— 底部确定按钮 ——
    btnRow := main.Add("StackPanel").Grid_Row(2).Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,14,0,16")
    okBtn := btnRow.Add("Button").Name("BtnOk").Tag("RmtDialogChoice").Content(GetLang("确定"))
        .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
        .FontWeight("Bold").BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1")
        .FontSize(fs).Cursor("Hand").Width(80).Height(32)
    PrimaryBtnStyle := '<Style TargetType="Button"><Setter Property="Background" Value="{DynamicResource BgColor}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{DynamicResource ControlBorder}"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="3"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource ActionHoverBg}"/><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{DynamicResource ActionPressBg}"/><Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource ActionHoverStroke}"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>'
    okBtn.InjectResources(PrimaryBtnStyle)

    tmp := RmtDialog.WindowTemplate(titleHeight, false, '<CornerRadius x:Key="PanelRadius">8</CornerRadius>')
    ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", owner)
    safeTitle := RmtDialog._XmlEsc(GetLang("网络触发说明"))
    ui.xaml := StrReplace(ui.xaml, 'Width="940" Height="700"', 'Title="' safeTitle '" ShowInTaskbar="False" Width="' winW '" SizeToContent="Height" MaxHeight="' maxH '"')
    if (fontFamily != "")
        ui.xaml := StrReplace(ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' fontFamily '"')

    resultObj := { Button: "", Instance: ui, Options: 0 }
    closeDlg := (btnText) => RmtDialog._OnPick(ui, resultObj, btnText, owner)
    ui.OnEvent("Window", "Closing", (state, ctrl, event) => RmtDialog._OnClosing(resultObj, owner))
    ui.OnEvent("Window", "LoadedHwnd", (state, ctrl, event) => NetworkApplyHelpUrlFontSize(ui))
    ui.OnEvent("BtnOk", "Click", (state, ctrl, event) => closeDlg(GetLang("确定")))
    for n, ex in exArr
        ui.OnEvent("BtnEx" n, "Click", OnItemNetworkCopyClipboardEx.Bind(ex.text))

    ui._holdZOrder := true
    if (!XamlWin.OpenDialog(ui, owner)) {
        try ui.Update("Window", "Close", "")
        throw Error(GetLang("网络触发说明弹窗打开失败"))
    }
    ownerDisabled := false
    while (resultObj.Button == "" && DllCall("user32\IsWindow", "Ptr", ui.wpfHwnd, "Int")) {
        if (ui.wpfHwnd && owner && !ownerDisabled) {
            try WinSetEnabled(0, "ahk_id " owner)
            ownerDisabled := true
        }
        Sleep(50)
    }
    if (owner)
        try WinSetEnabled(1, "ahk_id " owner)
}

; 默认字体缩放会把声明字号抬到主题字号，导致网络链接的 -2 看起来没有生效。
; 窗口加载后以“相对主题字号”写入，保留主题字号联动且始终比正文小 2。
NetworkApplyHelpUrlFontSize(ui) {
    if (!IsObject(ui))
        return
    helpFs := XAMLHost.FormatFontSize(XAMLHost.ScaleFontSizeRelative(XAMLHost.GetDesignFontSize() - 2))
    prevSkip := ui.HasProp("skipFontScale") ? ui.skipFontScale : false
    ui.skipFontScale := true
    loop 5 {
        try ui.Update("NetworkUrl" A_Index, "FontSize", String(helpFs))
    }
    ui.skipFontScale := prevSkip
}

; 不能在 XAML Click 里同步开 Toast：会对引擎 SendMessage 嵌套死锁，
; _SendToEngine 超时后 KillDaemon，表现为点复制闪退。必须先离开回调。
_NetworkCopyPending := ""

OnItemNetworkCopyClipboard(text, tip) {
    global _NetworkCopyPending
    _NetworkCopyPending := { text: text, tip: tip }
    SetTimer(_NetworkCopyClipboardDo, -1)
}

_NetworkCopyClipboardDo(*) {
    global _NetworkCopyPending
    job := _NetworkCopyPending
    _NetworkCopyPending := ""
    if (!IsObject(job))
        return
    try {
        if (SetClipboard(job.text))
            Toast.Success(job.tip)
    }
}

; 弹窗示例行复制按钮用（OnEvent 会附带事件参数，须可变参接收）
OnItemNetworkCopyClipboardEx(text, *) {
    OnItemNetworkCopyClipboard(text, GetLang("已复制"))
}

; 显式入口统一路由，避免将 XAML 事件参数误作编辑模式。
OnTriggerEntry(tableItem, index, isFold, mode, *) {
    if (isFold)
        OnFlodTKEditClick(tableItem, index, mode)
    else
        OnItemEditTriggerKey(tableItem, index, mode)
}
