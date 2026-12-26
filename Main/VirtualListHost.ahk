#Requires AutoHotkey v2.0

; VL 协议分隔符：字段 \x1F(US)、行 \x1E(RS)（用户文本几乎不可能含的控制字符）
global US := Chr(0x1F), RS := Chr(0x1E)

; ============================================================================
; 主窗口宏列表虚拟化宿主（Epic5）
; 桥接命令见 XAML_AHK_Bridge.cs 的 VirtualListHost 类：
;   VL_INIT  (1 IPC 全量) / VL_ROW (单行) / VL_FOLD / VL_MOVE / VL_COMMIT_ALL
; 事件回传经 XAMLHost.OnEvent(listName, "VL_CLICK"/"VL_CHANGE"/"VL_COMMIT_ALL")。
; 字段分隔 \x1F(US)、行分隔 \x1E(RS)；ID 约定 行 R<t>_<i>、折叠头 F<t>_<f>。
; 模型 SSOT：VL_CHANGE/COMMIT_ALL 写回模型数组，视图是可丢弃投影。
; ============================================================================

class VirtualListHost {
    __New(ui) {
        this._ui := ui
        this._registered := Map()
        this._vlFonts := Map()
        ; 所有延迟弹窗统一经宿主包装回调执行，BoundFunc 生命周期由 this 持有。
        this._dlgFn := ""
        this._dlgTag := ""
        this._dlgDispatch := ObjBindMethod(this, "_RunDeferredDialog")
    }

    EnsureEvents(t) {
        if (this._registered.Has(t))
            return
        this._registered[t] := true
        listName := "FoldList_" t
        this._ui.OnEvent(listName, "VL_CLICK", ObjBindMethod(this, "_OnVLClick", t))
        this._ui.OnEvent(listName, "VL_CHANGE", ObjBindMethod(this, "_OnVLChange", t))
        this._ui.OnEvent(listName, "VL_COMMIT_ALL", ObjBindMethod(this, "_OnVLCommitAll", t))
        this._ui.OnEvent(listName, "VL_DROP", ObjBindMethod(this, "_OnVLDrop", t))
    }

    ; 离开 VL_CLICK 后再弹窗；fn 必须是 BoundFunc 且保存在 this，否则 AHK 可能丢掉定时器
    _DeferDialog(tag, fn) {
        if (IsSet(RmtDialog))
            try RmtDialog._Trace("VL defer " tag)
        this._dlgTag := tag
        this._dlgFn := fn
        SetTimer(this._dlgDispatch, -50)
    }

    ; 定时器只调用宿主方法，再由宿主安全执行真正的弹窗回调。
    ; 这样异常不会从 VL 事件线程继续向上传播，也不会因临时 BoundFunc 被回收而丢失。
    _RunDeferredDialog(*) {
        fn := this._dlgFn
        tag := this._dlgTag
        this._dlgFn := ""
        this._dlgTag := ""
        this._RunDialog(tag, fn)
    }

    _RunDialog(tag, fn) {
        if (!IsObject(fn) || !HasMethod(fn, "Call"))
            return
        try {
            if (IsSet(RmtDialog))
                try RmtDialog._Trace("VL run " tag)
            fn.Call()
            if (IsSet(RmtDialog))
                try RmtDialog._Trace("VL done " tag)
        } catch as err {
            if (IsSet(RmtDialog))
                try RmtDialog._Trace("VL dialog failed " tag ": " err.Message)
        }
    }

    ; filter：可选筛选串。非空时只保留命中行；模块头保留（保证分组不散），
    ; 但空模块不带行、不显示，避免搜索结果里挂一堆空分组。
    Init(t, tableItem, refreshFonts := "", filter := "") {
        this.EnsureEvents(t)
        MyMainWin._RefreshMacroGroupPanel(t)
        this._ui.Update("FoldList_" t, "VL_INIT", this._BuildRecords(t, tableItem, filter))
        ; 只在本窗第一次 VL 填充时刷字号。每个页签首切都 ApplyFonts 会整窗重测，切页偶发抖动
        doFonts := refreshFonts == "" ? !this._vlFonts.Has(0) : refreshFonts
        if (doFonts) {
            this._vlFonts[0] := true
            this._vlFonts[t] := true
            ; 首帧的 LoadedHwnd 已统一应用字号。展开侧栏时仍要计算输入框高度。
            if (this._ui.wpfHwnd || MyMainWin.aiAssistOpen)
                try MyMainWin.RefreshWindowFonts()
        }
        try MyMainWin.RefreshSideTree(t)
    }

    Relayout(t) {
        this.EnsureEvents(t)
        this._ui.Update("FoldList_" t, "VL_RELAYOUT", "")
    }

    SetRowSel(t, i) {
        this.EnsureEvents(t)
        this._ui.Update("FoldList_" t, "VL_SEL", (i >= 1) ? ("R" t "_" i) : "")
    }

    ; 仅刷新模块禁用态，避免 VL_INIT 全量重建导致字号回落
    UpdateFoldForbid(t, f, forbidState) {
        this.EnsureEvents(t)
        this._ui.Update("FoldList_" t, "VL_FF", "F" t "_" f US (forbidState ? "1" : "0"))
    }

    ; 单行刷新：增量更新 VM（含折叠行），滚动/折叠态天然保留
    ; 续行须行首 `.`（操作符），变量 US 行首不触发 AHK 续行
    RefreshRow(t, i) {
        tableItem := MySoftData.TableInfo[t]
        item := tableItem.Items[i]
        symbol := GetMacroTriggerSymbol(tableItem, item)
        kind := GetItemFoldData(tableItem, i).kind
        isImageConfig := FoldKindUsesModuleKey(kind)
        configImagePath := isImageConfig ? this._ConfigImagePath(t, item, kind) : ""
        val := "R" t "_" i
            . US . this._Esc(item.Remark)
            . US . this._Esc(this._TKStr(tableItem, i, t))
            . US . this._TKType(tableItem, i, t)
            . US . this._Esc(this._Loop(tableItem, i))
            . US . (item.Forbid ? "1" : "0")
            . US . this._Color(tableItem, i)
            . US . (BuildMacroGroupSequenceNumbers(tableItem)[i] ".")
            . US . String(GetMacroEditKind(ItemMacroEditors.Text(item)))
            . US . (symbol == "Network" ? "1" : "0")   ;§23 网络宏标志（说明按钮/触发类型隐藏）
            . US . (isImageConfig ? "1" : "0")                    ; 轮盘/浮窗模块：图片配置按钮 + 隐藏触发类型
            . US . (configImagePath != "" ? "1" : "0")           ; 图片是否已配置且可读取
            . US . this._Esc(RmtPaths.ImageSource(configImagePath))
            . US . (symbol == "Timing" ? "1" : "0")      ; 定时宏：时钟/秒表配置按钮
            . US . (HasTimingConfig(item) ? "1" : "0")
            . US . ((symbol == "Voice" || symbol == "Gesture") ? "1" : "0")
            . this._GestureFields(tableItem, item)
            . this._MacroPreviewFields(ItemMacroEditors.Text(item))
            . US MacroTriggerSourceIndex(tableItem, item)
            . US FoldKindCode(kind)
        this._ui.Update("FoldList_" t, "VL_ROW", val)
    }

    UpdateColor(t, i) {
        this.RefreshRow(t, i)   ; 全行刷新（1 IPC），含颜色点；旧版仅刷色点，虚拟化下合并更省
    }

    FoldToggle(t, f, folded) {
        this._ui.Update("FoldList_" t, "VL_FOLD", "F" t "_" f US (folded ? "1" : "0"))
    }

    MoveRow(t, iA, iB) {
        this._ui.Update("FoldList_" t, "VL_MOVE", "R" t "_" iA US "R" t "_" iB)
    }

    ; 保存兜底：实体化行全字段提交（覆盖纯键盘后未失焦路径）
    CommitAll(t) {
        this._ui.Update("FoldList_" t, "VL_COMMIT_ALL", "")
    }

    ; ============ VL_INIT 数据构建 ============
    _BuildRecords(t, tableItem, filter := "") {
        rows := NormalizeFoldItemOrder(tableItem)   ; 修复历史「新增模块插错位」导致的行号乱序（按模块稳定归位）
        sequenceNumbers := BuildMacroGroupSequenceNumbers(tableItem)
        q := Trim(String(filter))
        isSearch := (q != "")
        ql := StrLower(q)
        ; 表级标志行只作为旧协议兜底；合并后由每行的种类码（FoldKindCode）决定
        records := "T" t "_0"
            . US . "1"
            . US . "0"
            . US . "1"
            . US . "1"
            . RS
        for f, fold in tableItem.Folds {
            if (IsSet(MyMainWin) && IsObject(MyMainWin) && !MyMainWin._MacroGroupMatches(t, fold))
                continue
            foldKind := GetFoldKind(fold, tableItem)
            foldIsImage := FoldKindUsesModuleKey(foldKind)
            foldShowTK := foldIsImage
            foldShowFront := true
            ; 先算出本模块下命中的行，再决定要不要输出模块头。
            hitRows := ""
            for i in rows[fold.ID] {
                item := tableItem.Items[i]
                if (isSearch && !this._RowMatchesFilter(tableItem, i, t, ql, fold))
                    continue
                symbol := GetMacroTriggerSymbol(tableItem, item)
                configImagePath := foldIsImage ? this._ConfigImagePath(t, item, foldKind) : ""
                hitRows .= "R" t "_" i
                    . US . this._Esc(item.Remark)
                    . US . this._Esc(this._TKStr(tableItem, i, t))
                    . US . this._TKType(tableItem, i, t)
                    . US . this._Esc(this._Loop(tableItem, i))
                    . US . (item.Forbid ? "1" : "0")
                    . US . this._Color(tableItem, i)
                    . US . (sequenceNumbers[i] ".")
                    . US . String(GetMacroEditKind(ItemMacroEditors.Text(item)))
                    . US . (symbol == "Network" ? "1" : "0")   ;§23 网络宏标志
                    . US . (foldIsImage ? "1" : "0")                    ; 轮盘/浮窗模块图片配置标志
                    . US . (configImagePath != "" ? "1" : "0")           ; 图片是否已配置且可读取
                    . US . this._Esc(RmtPaths.ImageSource(configImagePath))
                    . US . (symbol == "Timing" ? "1" : "0")                         ; 定时宏：时钟/秒表配置按钮
                    . US . (HasTimingConfig(item) ? "1" : "0")
                    . US . ((symbol == "Voice" || symbol == "Gesture") ? "1" : "0")  ; 单次事件触发
                    . this._GestureFields(tableItem, item)
                    . this._MacroPreviewFields(ItemMacroEditors.Text(item))
                    . US MacroTriggerSourceIndex(tableItem, item)
                    . US FoldKindCode(foldKind)
                    . RS
            }
            ; 搜索时空模块整块隐藏，避免结果里出现一串空分组。
            if (isSearch && hitRows == "")
                continue
            records .= "F" t "_" f
                . US . this._Esc(fold.Remark)
                . US . this._Esc(fold.FrontInfo)
                . US . (fold.ForbidState ? "1" : "0")
                . US . (fold.TKType - 1)
                . US . this._Esc(fold.TK)
                . US . (fold.FoldState ? "1" : "0")
                . US . (foldShowTK ? "1" : "0")
                . US . this._Esc(FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(fold.TK)))
                . US . (foldShowFront ? "1" : "0")
                . US . FoldTriggerSourceIndex(fold)
                . US . this._Esc(FoldTriggerDisplay(fold))
                . US . FoldKindCode(foldKind)
                . US . this._Esc(GetLang(FoldKindLabel(foldKind)))
                . US . FoldKindGlyph(foldKind)
                . US . (CanChangeFoldKind(tableItem, fold) ? "1" : "0")
                . RS
            records .= hitRows
        }
        records .= "A" t "_0" . RS
        return records
    }

    ; 行筛选：备注、触发键、指令内容三处任一命中即可。
    ; 只在搜索时逐行扫描；平时零开销。
    _RowMatchesFilter(tableItem, i, t, ql, fold) {
        item := tableItem.Items[i]
        if (InStr(StrLower(item.Remark), ql))
            return true
        tkStr := this._TKStr(tableItem, i, t)
        if (InStr(StrLower(tkStr), ql))
            return true
        if (InStr(StrLower(this._Esc(ItemMacroEditors.Text(item))), ql))
            return true
        ; 模块名也参与匹配，方便「搜一个模块把整组带出来」。
        if (IsObject(fold) && InStr(StrLower(fold.Remark), ql))
            return true
        return false
    }

    _TKStr(tableItem, i, t) {
        item := tableItem.Items[i]
        symbol := GetMacroTriggerSymbol(tableItem, item)
        isTiming := symbol == "Timing"
        if (symbol == "Voice") {
            ; 语音宏：触发键列显示唤醒词
            tkStr := item.VoiceKeywords
            return tkStr
        }
        if (symbol == "Network") {
            ; §23 网络宏：触发键列显示「复制链接」，点击/右键=直接复制单次 URL
            return item.ID == "" ? GetLang("编辑") : GetLang("复制链接")
        }
        if (symbol == "Gesture")
            return GestureDisplay(item.TK)
        if (isTiming)
            return ""
        tkStr := FormatHotkeyDisplay(MySoftData.FormatJoyTriggerKey(item.TK))
        ; 空键在「触发宏/按键替换」行显示为空（由键盘/手柄两个子入口承载），其余行显示「编辑」
        kind := GetItemFoldData(tableItem, i).kind
        if (tkStr == "" && (kind == "Trigger" || kind == "Replace"))
            return ""
        return tkStr == "" ? GetLang("编辑") : tkStr
    }

    _GestureFields(tableItem, item) {
        if (GetMacroTriggerSymbol(tableItem, item) != "Gesture")
            return US US US US US
        display := GestureCardDisplay(item.TK)
        return US display.MouseStart US display.MousePath US this._Esc(display.TouchText)
            . US display.MouseVis US display.TouchVis
    }

    _MacroPreviewFields(macroStr) {
        paths := GetMacroPreviewIconPaths(macroStr)
        fields := ""
        loop 5
            fields .= US this._Esc(paths.Length >= A_Index ? paths[A_Index] : "")
        return fields
    }

    _ConfigImagePath(t, item, kind) {
        path := item.IcoPath
        if (path == "" || path == "0")
            return ""
        if (FileExist(path))
            return path
        ; 图标目录按模块种类分流；旧配置两种目录都试一遍，避免合并后找不到图
        dirName := kind == "Panel" ? "UIIcon" : "MenuIcon"
        fullPath := RmtPaths.Profile(MySoftData.CurSettingName, "Images\" dirName "\" path)
        if (FileExist(fullPath))
            return fullPath
        otherDir := dirName == "UIIcon" ? "MenuIcon" : "UIIcon"
        altPath := RmtPaths.Profile(MySoftData.CurSettingName, "Images\" otherDir "\" path)
        return FileExist(altPath) ? altPath : ""
    }

    _TKType(tableItem, i, t) {
        ; 手势双入口仅属于触发模块，图片模块不能继承条目来源的布局。
        kind := GetItemFoldData(tableItem, i).kind
        if (kind == "Trigger" && GetMacroTriggerSymbol(tableItem, tableItem.Items[i]) == "Gesture")
            return "-1"
        item := tableItem.Items[i]
        ; 浮窗按钮固定「开关」语义，按所属模块种类判定
        return kind == "Panel" ? "3" : (item.TriggerType - 1)
    }

    _Loop(tableItem, i) {
        item := tableItem.Items[i]
        return (item.LoopCount == "-1" || this._IsLoopLocked(tableItem, item)) ? GetLang("无限") : item.LoopCount
    }

    _IsLoopLocked(tableItem, item) {
        fold := tableItem.GetFold(item.FoldID)
        return GetFoldKind(fold, tableItem) == "Trigger" && GetMacroTriggerSymbol(tableItem, item) == "Normal" && RuntimeChoice.Key("TriggerType", item.TriggerType) == "松止"
    }

    _Color(tableItem, i) {
        cs := tableItem.Items[i].ColorState
        return cs == 1 ? "#2E7D32" : cs == 2 ? "#F9A825" : cs == 3 ? "#C62828" : "Transparent"
    }

    ; 分隔符 US/RS 是控制字符，用户文本几乎不可能含；仅剔除以防极端损坏配置错位
    _Esc(s) {
        return StrReplace(StrReplace(s, US, ""), RS, "")
    }

    ; ============ 事件分发 ============
    _OnVLClick(t, state, ctrl, event) {
        payload := state["VL_CLICK"]
        if (payload == "")
            return
        p := StrSplit(payload, US)
        if (p.Length < 2)
            return
        id := p[1], action := p[2]
        try RmtDialog._Trace("VL_CLICK id=" id " action=" action)
        tableItem := MySoftData.TableInfo[t]
        FeedbackDiagnostics.ListAction(tableItem, action)
        if (SubStr(id, 1, 1) == "A") {
            OnItemAddFoldBtnClick(tableItem, tableItem.Folds.Length, event)
            return
        }
        idx := Integer(SubStr(id, InStr(id, "_", , 2) + 1))
        if (SubStr(id, 1, 1) == "R") {
            ; 双击宏：展开右侧逻辑树；单击只切换当前宏。
            if (IsObject(MyMainWin)) {
                if (action == "SelectDbl")
                    MyMainWin.OpenMacroTree(t, idx)
                else if (action != "Setting")
                    MyMainWin.SelectSideTreeItem(t, idx, false)
            }
            switch action {
                ; 触发键/触发编辑器要弹 XAML 窗；弹窗必须离开 VL_CLICK（WM_COPYDATA 回调）后再做，
                ; 否则窗口建不出来，表现就是"点了没反应"。同 Copy/Del 的处理。
                case "TKBtnKeyboard": this._DeferDialog("TKBtnKeyboard", OnTriggerEntry.Bind(tableItem, idx, false, "keyboard"))
                case "TKBtnJoy": this._DeferDialog("TKBtnJoy", OnTriggerEntry.Bind(tableItem, idx, false, "joy"))
                case "FoldTKEditKeyboard": this._DeferDialog("FoldTKEditKeyboard", OnTriggerEntry.Bind(tableItem, idx, true, "keyboard"))
                case "FoldTKEditJoy": this._DeferDialog("FoldTKEditJoy", OnTriggerEntry.Bind(tableItem, idx, true, "joy"))
                case "GestureMouse": OnItemEditGesture(tableItem, idx, "Mouse")
                case "GestureTouch": OnItemEditGesture(tableItem, idx, "Touch")
                case "TKBtn": this._DeferDialog("TKBtn", this._EditTK.Bind(this, tableItem, idx, event))
                case "TKBtnR":
                    ; §23 网络宏：右键触发键列 = 直接复制单次 URL；其余表保持自定义触发串
                    if (FoldKindUsesModuleKey(GetItemFoldData(tableItem, idx).kind))
                        this._DeferDialog("ImageConfig", this._EditTK.Bind(this, tableItem, idx, event))
                    else if (GetMacroTriggerSymbol(tableItem, tableItem.Items[idx]) == "Network")
                        OnItemNetworkCopyUrl(tableItem, idx, "", event)
                    else if (IsLegacyTriggerSymbol(tableItem.Symbol) && GetMacroTriggerSymbol(tableItem, tableItem.Items[idx]) != "Normal")
                        this._DeferDialog("TriggerSourceEdit", this._EditTK.Bind(this, tableItem, idx, event))
                    else
                        OnItemCustomEditTriggerStr(tableItem, idx, event)
                case "NetHelp":
                    ; §23 网络宏：说明弹窗含可复制 URL，保留点击；须离开 VL_CLICK 后再开
                    this._DeferDialog("NetHelp", OnItemNetworkHelp.Bind(tableItem, idx))
                ; 宏设置 / 编辑都会弹 XAML 窗；须离开 VL_CLICK 后再开，否则宿主会直接退出。
                case "Setting": this._DeferDialog("Setting", this._OpenItemSetting.Bind(this, tableItem, t, idx))
                case "Edit":
                    ; 不同宏的编辑请求各自保留，不能由后一次点击覆盖前一次。
                    item := GetItemByIndex(tableItem, idx)
                    if (!item)
                        return
                    edit := this._OpenItemEdit.Bind(this, tableItem, item.ID)
                    SetTimer(ObjBindMethod(this, "_RunDialog", "Edit", edit), -1)
                case "Forbid": OnItemForbidToggle(tableItem, idx, event)
                ; 复制/删除会弹 XAML 窗；必须离开 VL_CLICK/WM_COPYDATA 后再弹。
                ; BoundFunc 挂在 this 上，避免匿名闭包被回收导致定时器不触发（点了没反应、也没日志）。
                case "Copy": this._DeferDialog("Copy", OnItemCopyMacroBtnClick.Bind(tableItem, idx))
                case "Del": this._DeferDialog("Del", OnItemDelMacroBtnClick.Bind(tableItem, idx))
            }
        }
        else {
            switch action {
                case "FoldBtn": OnFoldBtnClick(tableItem, idx, event)
                ; 触发编辑器要弹窗，同上必须离开 VL_CLICK
                case "FoldFrontBtn": this._DeferDialog("FoldFrontBtn", OnFoldFrontInfoEdit.Bind(tableItem, idx))
                case "FoldTriggerEdit": this._DeferDialog("FoldTriggerEdit", OnFoldTriggerEdit.Bind(tableItem, idx))
                case "FoldTKEdit": this._DeferDialog("FoldTKEdit", OnFlodTKEditClick.Bind(tableItem, idx))
                case "FoldGestureMouse": OnFoldEditGesture(tableItem, idx, "Mouse")
                case "FoldGestureTouch": OnFoldEditGesture(tableItem, idx, "Touch")
                ; 模块头（F 前缀）上的按键/手柄子按钮：tag 是 FoldTKEditKeyboard / FoldTKEditJoy，
                ; 原先只在 R 分支有 case，F 分支没有 → 点了静默无响应。
                case "FoldTKEditKeyboard": this._DeferDialog("FoldTKEditKeyboard", OnTriggerEntry.Bind(tableItem, idx, true, "keyboard"))
                case "FoldTKEditJoy": this._DeferDialog("FoldTKEditJoy", OnTriggerEntry.Bind(tableItem, idx, true, "joy"))
                case "FoldPos": this._DeferDialog("FoldPos", OnFoldPosSetting.Bind(tableItem, idx))
                case "FoldAddMacro": OnItemAddMacroBtnClick(tableItem, idx, event)
                case "FoldPasteMacro": OnItemPasteMacroBtnClick(tableItem, idx, event)
                case "FoldForbidBtn": OnFoldForbidToggleClick(tableItem, idx, event)
                case "FoldDel": this._DeferDialog("FoldDel", OnItemDelFoldBtnClick.Bind(tableItem, idx))
            }
        }
    }

    _OpenItemSetting(tableItem, t, idx) {
        if (IsObject(MyMainWin))
            MyMainWin.SelectSideTreeItem(t, idx, false, true)
        OnItemEditMacroSetting(tableItem, idx)
    }

    _OpenItemEdit(tableItem, itemID) {
        idx := GetItemIndexInTable(tableItem, itemID)
        if (!idx)
            return
        isReplace := GetItemFoldData(tableItem, idx).kind == "Replace"
        FeedbackDiagnostics.ExpectOpen(isReplace ? "按键替换" : ["宏指令编辑", "宏流程图"])
        (isReplace ? OnItemEditReplaceKey : OnItemEditMacro)(tableItem, idx)
    }

    ; 图片配置按模块种类分流；其余条目按触发来源打开编辑器。
    _EditTK(tableItem, i, event) {
        source := GetMacroTriggerSource(tableItem, tableItem.Items[i])
        symbol := GetMacroTriggerSymbol(tableItem, tableItem.Items[i])
        kind := GetItemFoldData(tableItem, i).kind
        if (kind == "Wheel")
            OnItemMenuMacroSettingClick(tableItem, i, event)
        else if (kind == "Panel")
            OnUIMacroSettingClick(tableItem, i, event)
        else if (symbol == "String")
            OnItemEditTriggerStr(tableItem, i, event)
        else if (symbol == "Timing")
            OnItemEditTiming(tableItem, i, event)
        else if (symbol == "Voice")
            ; 虚拟列表事件来自 XAML IPC；延后到当前 VL_CLICK 返回后再创建 XAML 子窗，
            ; 避免在桥接事件回调中同步创建第二个引擎窗口导致宿主直接退出。
            this._DeferDialog("VoiceTrigger", OnItemVoiceTriggerSetting.Bind(tableItem, i))
        else if (symbol == "Network")
            OnItemNetworkCopyUrl(tableItem, i, "", event)   ; §23 网络宏：触发键列点击 = 直接复制单次 URL
        else if (symbol == "Gesture")
            OnItemEditGesture(tableItem, i, source)
        else
            OnItemEditTriggerKey(tableItem, i, source == "Joy" ? "joy" : (source == "Keyboard" ? "keyboard" : ""))
    }

    _OnVLChange(t, state, ctrl, event) {
        payload := state["VL_CHANGE"]
        if (payload == "")
            return
        p := StrSplit(payload, US)
        if (p.Length < 3)
            return
        FeedbackDiagnostics.ListAction(MySoftData.TableInfo[t], p[2], true)
        if (this._ApplyChange(MySoftData.TableInfo[t], p[1], p[2], p[3]))
            HotReloadPublish(t, 0)
    }

    _OnVLCommitAll(t, state, ctrl, event) {
        tableItem := MySoftData.TableInfo[t]
        ; 保存设置时引擎回传整张列表，包括未改动和只用于显示的字段。
        changed := false
        for k, v in state {
            if (k == "VL_COMMIT_ALL" || !(k ~= "^\d+$") || v == "")
                continue
            p := StrSplit(v, US)
            if (p.Length >= 3 && this._ApplyChange(tableItem, p[1], p[2], p[3]))
                changed := true
        }
        if (changed || tableItem.HasOwnProp("_pendingMacroSave"))
            HotReloadPublish(t, 0)
    }

    ; §11 拖拽落点：srcId\x1FtgtId\x1F0前|1后
    ; 决策：宏可跨模块迁移；模块只能模块间迁移。模型变更后整表 VL_INIT 重建（低频，O(1) IPC）
    _OnVLDrop(t, state, ctrl, event) {
        payload := state["VL_DROP"]
        if (payload == "")
            return
        p := StrSplit(payload, US)
        if (p.Length < 3)
            return
        srcId := p[1], tgtId := p[2], before := p[3] == "0"
        tableItem := MySoftData.TableInfo[t]
        srcIsFold := SubStr(srcId, 1, 1) == "F"
        tgtIsFold := SubStr(tgtId, 1, 1) == "F"
        tgtIsAdd := SubStr(tgtId, 1, 1) == "A"
        srcIdx := Integer(SubStr(srcId, InStr(srcId, "_", , 2) + 1))
        tgtIdx := tgtIsAdd ? tableItem.Folds.Length : Integer(SubStr(tgtId, InStr(tgtId, "_", , 2) + 1))
        try {
            if (tgtIsAdd) {
                if (srcIsFold)
                    this.MoveFoldInTable(tableItem, srcIdx, 0, false)  ; 0=移到末尾
                else if (tableItem.Folds.Length >= 1)
                    this.MoveItemToFold(tableItem, srcIdx, tableItem.Folds[tableItem.Folds.Length].ID, "tail")
            } else if (srcIsFold && tgtIsFold) {
                ; 模块间迁移
                this.MoveFoldInTable(tableItem, srcIdx, tgtIdx, before)
            } else if (srcIsFold && !tgtIsFold) {
                ; 模块拖到宏行：移到目标宏所在模块前/后
                if (!tableItem.Items.Has(tgtIdx))
                    return
                tgtFoldIdx := GetFoldIndexInTable(tableItem, tableItem.Items[tgtIdx].FoldID)
                if (tgtFoldIdx >= 1)
                    this.MoveFoldInTable(tableItem, srcIdx, tgtFoldIdx, before)
            } else if (!srcIsFold && tgtIsFold) {
                ; 宏移入目标模块（模块首/尾）
                if (!tableItem.Folds.Has(tgtIdx))
                    return
                this.MoveItemToFold(tableItem, srcIdx, tableItem.Folds[tgtIdx].ID, before ? "head" : "tail")
            } else {
                ; 宏行 → 宏行：同模块排序或跨模块迁移
                this.MoveItemTo(tableItem, srcIdx, tgtIdx, before)
            }
            tableItem.RebuildIndex()
            RebuildTableLocator()
            this.Init(t, tableItem, false)
            ; §17 热重载：拖拽移动宏/模块改变索引 → 重绑触发键（防热键闭包数字索引错位误触发）
            HotReloadPublish(t, 0)
        } catch as e {
            try RMTLogSys(RMT_LV_ERROR, "VL_DROP", Format("拖拽失败 src={1} tgt={2}: {3}", srcId, tgtId, e.Message))
        }
    }

    ; 模块移动（Folds 数组移动，宏 FoldID 引用不变；toFoldIdx 为移动前下标，0=移到末尾）
    ; 先取出再插入：InsertAt 下标必须落在 1..Length+1，越界会抛错并丢掉已 Remove 的模块
    MoveFoldInTable(tableItem, fromFoldIdx, toFoldIdx, before) {
        if (!tableItem.Folds.Has(fromFoldIdx))
            return
        fold := tableItem.Folds.RemoveAt(fromFoldIdx)
        len := tableItem.Folds.Length
        if (toFoldIdx == 0) {
            tableItem.Folds.Push(fold)
            return
        }
        if (toFoldIdx > fromFoldIdx)
            toFoldIdx--
        if (toFoldIdx < 1)
            toFoldIdx := 1
        else if (toFoldIdx > len)
            toFoldIdx := len
        pos := before ? toFoldIdx : (toFoldIdx + 1)
        if (pos < 1)
            pos := 1
        else if (pos > len + 1)
            pos := len + 1
        tableItem.Folds.InsertAt(pos, fold)
    }

    ; 替换映射与指令流不能互移；轮盘仍保留最多八项的限制。
    _CanMoveItemToFold(tableItem, item, toFoldID) {
        if (item.FoldID == toFoldID)
            return true
        sourceFold := tableItem.GetFold(item.FoldID)
        targetFold := tableItem.GetFold(toFoldID)
        if (!sourceFold || !targetFold)
            return false
        sourceKind := GetFoldKind(sourceFold, tableItem)
        targetKind := GetFoldKind(targetFold, tableItem)
        if ((sourceKind == "Replace") != (targetKind == "Replace"))
            return false
        return targetKind != "Wheel" || GetFoldItemCount(tableItem, targetFold) < 8
    }

    ; 宏移动：Items[fromIdx] 移到 Items[tgtIdx] 前/后（目标宏的模块；跨模块时改 FoldID）
    MoveItemTo(tableItem, fromIdx, tgtIdx, before) {
        if (fromIdx == tgtIdx)
            return
        dest := before ? tgtIdx : (tgtIdx + 1)
        adjDest := dest
        if (fromIdx < dest)
            adjDest--
        if (adjDest == fromIdx)
            before := !before
        item := tableItem.Items[fromIdx]
        tgtItem := tableItem.Items[tgtIdx]
        targetFoldID := tgtItem.FoldID
        if (!this._CanMoveItemToFold(tableItem, item, targetFoldID))
            return
        tableItem.Items.RemoveAt(fromIdx)
        if (tgtIdx > fromIdx)
            tgtIdx--
        item.FoldID := targetFoldID
        pos := before ? tgtIdx : (tgtIdx + 1)
        if (pos < 1)
            pos := 1
        else if (pos > tableItem.Items.Length + 1)
            pos := tableItem.Items.Length + 1
        tableItem.Items.InsertAt(pos, item)
    }

    ; 宏移入指定模块（posMode: head=模块首 tail=模块尾）
    MoveItemToFold(tableItem, fromIdx, toFoldID, posMode) {
        item := tableItem.Items[fromIdx]
        if (!this._CanMoveItemToFold(tableItem, item, toFoldID))
            return
        tableItem.Items.RemoveAt(fromIdx)
        item.FoldID := toFoldID
        if (posMode == "tail") {
            ; 尾部：目标模块最后一个条目后；模块空则按 Folds 顺序定位
            pos := tableItem.Items.Length + 1
            foldIdx := GetFoldIndexInTable(tableItem, toFoldID)
            for i, it in tableItem.Items {
                itFoldIdx := GetFoldIndexInTable(tableItem, it.FoldID)
                if (it.FoldID == toFoldID)
                    pos := i + 1
                else if (itFoldIdx >= 1 && itFoldIdx > foldIdx)
                    break   ; 遇后续模块第一条目：停在其前（即目标模块尾）
            }
        } else {
            ; head：目标模块第一个条目前；模块空则插到该模块位置（Folds 顺序）
            pos := tableItem.Items.Length + 1
            foldIdx := GetFoldIndexInTable(tableItem, toFoldID)
            for i, it in tableItem.Items {
                itFoldIdx := GetFoldIndexInTable(tableItem, it.FoldID)
                if (it.FoldID == toFoldID) {
                    pos := i
                    break
                }
                if (itFoldIdx >= 1 && itFoldIdx > foldIdx) {
                    pos := i
                    break
                }
            }
        }
        tableItem.Items.InsertAt(pos, item)
    }

    ; 返回是否需要由调用方保存。切换来源等专用操作自行发布。
    _ApplyChange(tableItem, id, field, value) {
        idx := Integer(SubStr(id, InStr(id, "_", , 2) + 1))
        if (SubStr(id, 1, 1) == "R") {
            item := tableItem.Items[idx]
            if (!item)
                return false
            switch field {
                case "Source":
                    if (GetItemFoldData(tableItem, idx).kind != "Trigger")
                        return false
                    sourceIndex := Integer(value) + 1
                    if (sourceIndex < 1 || sourceIndex > MacroTriggerSources().Length)
                        return false
                    if (SetMacroTriggerSource(tableItem, item, MacroTriggerSources()[sourceIndex])) {
                        this.RefreshRow(tableItem.Index, idx)
                        HotReloadPublish(tableItem.Index, idx)
                    }
                    return false
                case "Remark":
                    if (this._Esc(item.Remark) == value)
                        return false
                    item.Remark := value
                case "TKType":
                    ; 手势行用 -1 占位，浮窗行显示固定类型，不能写回触发类型。
                    triggerType := Integer(value) + 1
                    if (triggerType < 1 || triggerType == item.TriggerType
                        || FoldKindUsesModuleKey(GetItemFoldData(tableItem, idx).kind))
                        return false
                    if (this._IsLoopLocked(tableItem, item))
                        item.LoopCount := "-1"
                    item.TriggerType := triggerType
                case "Loop":
                    count := (value == GetLang("无限")) ? "-1" : value
                    if (this._Esc(item.LoopCount) == count || this._IsLoopLocked(tableItem, item))
                        return false
                    item.LoopCount := count
                case "Forbid":
                    if (item.Forbid == (value == "1"))
                        return false
                    item.Forbid := (value == "1")
                default:
                    return false
            }
            if (field == "TKType" && this._IsLoopLocked(tableItem, item))
                item.LoopCount := "-1"
            if (field == "TKType" || field == "Loop")
                this.RefreshRow(tableItem.Index, idx)
        }
        else {
            fold := tableItem.Folds[idx]
            if (!fold)
                return false
            switch field {
                case "FoldKind":
                    kindIndex := Integer(value) + 1
                    if (kindIndex >= 1 && kindIndex <= FoldKinds().Length)
                        SetTimer(SetEmptyFoldKind.Bind(tableItem, fold, FoldKinds()[kindIndex]), -1)
                    return false
                case "FoldSource":
                    sourceIndex := Integer(value) + 1
                    if (sourceIndex < 1 || sourceIndex > FoldTriggerSources().Length)
                        return false
                    if (SetFoldTriggerSource(fold, FoldTriggerSources()[sourceIndex])) {
                        MyMainWin.RenderTab(tableItem)
                        HotReloadPublish(tableItem.Index, 0)
                    }
                    return false
                case "FoldRemark":
                    if (this._Esc(fold.Remark) == value)
                        return false
                    fold.Remark := value
                case "FoldTKType":
                    if (Integer(value) + 1 == fold.TKType || GetFoldKind(fold, tableItem) == "Panel")
                        return false
                    fold.TKType := Integer(value) + 1
                case "FoldTK":
                    if (this._Esc(fold.TK) == value)
                        return false
                    fold.TK := value
                default:
                    return false
            }
        }
        return true
    }
}
