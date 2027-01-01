#Requires AutoHotkey v2.0
#Include BrowserKeyPickerGui.ahk
#Include ..\Main\Util\BrowserPageInfo.ahk

; ==============================================================================
; 浏览器编辑器 (BrowserGui)
; ==============================================================================

class BrowserGui {
    __New() {
        this.ParentTile := ""
        this.ui := ""
        this.Gui := ""
        this.SureBtnAction := ""
        this.OwnerHwnd := ""
        this._closed := true
        this._batch := []
        this._batching := false
        this._remounting := false
        this._features := Map()
        this._builtRows := Map()
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    ; batching 中入队，_flushBatch 一次性 BatchUpdate（合并 Init 的多次 Update 为一次 IPC）
    _ComboPush(comboName, propertyName, value) {
        CmdEditorForm.NormalizeComboItem(&propertyName, &value)
        if (this._batching)
            this._batch.Push({ControlName: comboName, PropertyName: propertyName, Value: value})
        else if (IsObject(this.ui))
            this.ui.Update(comboName, propertyName, value)
    }

    _flushBatch() {
        this._batching := false
        if (IsObject(this.ui) && this._batch.Length > 0) {
            this.ui.BatchUpdate(this._batch)
            this._batch := []
        }
    }

    ShowGui(cmd) {
        if (IsObject(this.ui) && !this._closed)
            this._CloseWindow()
        ; Excel 只有十余控件；浏览器原先一次铺开全部操作面板（~95KB XAML），
        ; 引擎解析占开窗大半。按当前操作只建需要的面板，打开网址接近 Excel 体量。
        action := this._PeekAction(cmd)
        this._BuildAndShow(action)
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        this._batching := true
        try this.Init(cmd)
        finally {
            this._flushBatch()
        }
        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    _PeekAction(cmd) {
        parts := cmd != "" ? StrSplit(cmd, "_") : []
        if (!parts.Length)
            return "打开网址"
        try {
            data := GetMacroCMDData(parts[1])
            action := BrowserActions.Action(data.ActionType)
            if (action == "按键输入")
                action := "按键点击"
            if (action == "鼠标点击")
                action := "鼠标拖拽"
            if (BrowserActions.IsElementClick(action) || action == "悬停" || action == "滚动至元素")
                action := "点击"
            if (action == "输入" || action == "清空" || action == "选择下拉" || action == "勾选")
                action := "修改元素值"
            return action
        } catch
            return "打开网址"
    }

    _FeatureSet(action) {
        return Map("open", 1, "page", 1, "tab", 1, "selector", 1, "elementClick", 1, "elementRead", 1, "elementWrite", 1, "wait", 1, "input", 1, "tool", 1)
    }

    _HasFeature(name) => this._features is Map && this._features.Has(name)

    _CoversAction(action) {
        need := this._FeatureSet(action)
        if (!(this._features is Map))
            return false
        for key, _ in need
            if (!this._features.Has(key))
                return false
        return true
    }

    _RemountForAction(action) {
        if (this._remounting || !IsObject(this.ui))
            return
        this._remountAction := action
        SetTimer(ObjBindMethod(this, "_DoRemount"), -1)
    }

    _DoRemount() {
        if (this._remounting || !IsObject(this.ui))
            return
        this._remounting := true
        try {
            try this.SaveData()
            cmd := this.SerialStr
            try {
                remark := this.ui.Query("Remark")
                if (remark != "")
                    cmd .= "_" remark
            }
            ; SaveData 仍读旧类别；跨组重建前写入目标 ActionType。
            if (IsObject(this.Data) && this.HasOwnProp("_remountAction") && this._remountAction != "") {
                this.Data.ActionType := this._remountAction
                SaveMacroCMDData(this.Data)
            }
            this.ShowGui(cmd)
        } finally this._remounting := false
    }

    OnCancelClick(state, ctrl, event) {
        this._CloseWindow()
    }

    OnClickSureBtn(state, ctrl, event) {
        if (!this.CheckIfValid())
            return
        this.SaveData()
        CommandStr := this.GetCommandStr()
        action := this.SureBtnAction
        action(CommandStr)
        this._CloseWindow()
    }

    static SelectorTypes := ["CSS", "XPath"]
    static WaitTypes := BrowserWait.Types
    _waitConditionCount := 1
    _waitLeftKinds := []
    _rebuildingWaitConditions := false
    _conditionKind := "text"
    _conditionAllowsHalf := false
    _conditionOperatorsKind := ""
    static Conditions := ["出现", "消失", "可见"]
    static LoadStates := ["完全加载", "DOM加载", "网络空闲"]
    static MouseButtons := ["左键", "右键", "中键"]
    static StorageTypes := ["Local", "Session"]

    _textEditor := ""
    _writeChoiceKind := ""
    _elementProfile := ""
    _picking := false
    _updatingActions := false
    _updatingFields := false
    _activeActionGroup := -1
    _playHotkeys := []
    _pickHotkeys := []
    _testRunning := false
    _pointModes := BrowserActions.PointModes.Clone()
    _dragPreviewContext := ""
    _dragPointMode := ""
    _wheelPickAction := ""
    _keyWindowCoords := false
    _keyCoordinateAction := false
    _toolBehaviorAction := ""
    _toolDefaultVar := ""
    WindowBindingContext := ""

    _BuildAndShow(action := "打开网址") {
        this._closed := false
        this._features := this._FeatureSet(action)
        this._builtRows := Map()
        title := this.ParentTile GetLang("浏览器")
        this._title := title
        height := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(height, "*")
        chrome := XAMLHost.AddCmdTitleBar(main, title, height, "BtnClosePanel", "", "", "", Chr(0xE707))

        body := chrome.Body.Add("StackPanel").Margin("16,8,16,12").Grid_IsSharedSizeScope("True")
        this._Field(body, "备注", "Remark", false)

        actions := body.Add("Grid")
        actions.Cols("*", 16, "*")
        category := this._Row(actions, "类别")
        operation := this._Row(actions, "类型", "ActionTypeRow").Grid_Column(2)
        groupNames := []
        for group in BrowserActions.Groups
            groupNames.Push(group.name)
        this._Choice(category, "ActionGroup", groupNames).Grid_Column(1)
        this._Choice(operation, "ActionType", BrowserActions.Groups[1].actions).Grid_Column(1)

        if (this._HasFeature("open")) {
            browserGrid := body.Add("Grid").Cols("*", 16, "*")
            this._Choice(this._Row(browserGrid, "浏览器", "BrowserRow", , GetLang("未勾选 CDP 时复用普通浏览器；勾选后打开可供浏览器指令操作的 CDP 窗口。")), "BrowserType", []).Grid_Column(1)
            openModeRow := this._Row(browserGrid, "打开模式", "OpenModeRow", , GetLang("默认复用对应窗口；新窗口始终另开窗口；无痕模式复用对应无痕窗口。")).Grid_Column(2)
            this._Choice(openModeRow, "OpenMode", BrowserActions.OpenModes).Grid_Column(1)
            this._Field(body, "浏览器路径", "BrowserPath", false, 26, "BrowserPathRow")
            cdpRow := CmdEditorForm.StretchRow(this._Row(body, "调试连接", "CdpOptionRow", "CdpOptionLabel",
                GetLang("开发者工具协议（CDP）：勾选后，浏览器指令才可以选取操作网页控件、执行脚本等")))
            cdpChecks := cdpRow.Add("WrapPanel").Grid_Column(1).Orientation("Horizontal").VerticalAlignment("Center")
            cdpChecks.Add("CheckBox").Name("UseDebugProtocol").Content(GetLang("调试协议（CDP / BiDi）")).IsChecked("True").VerticalAlignment("Center")
                .Foreground("{DynamicResource TextMain}").Margin("0,0,16,0")
            cdpChecks.Add("CheckBox").Name("PersistProfile").Content(GetLang("持久化目录")).VerticalAlignment("Center")
                .Foreground("{DynamicResource TextMain}").ToolTip(GetLang("勾选后使用固定 CDP/BiDi 数据目录保存登录态、Cookie 与站点数据，下次运行继续保持登录"))
        }
        if (this._HasFeature("open") || this._HasFeature("page")) {
            urlRow := CmdEditorForm.StretchRow(this._Row(body, "网址", "UrlRow", "UrlLabel"))
            urlInput := urlRow.Add("Grid").Grid_Column(1).Cols("*", 6, "Auto")
            CmdEditorForm.Combo(urlInput, "Url", true)
            CmdEditorForm.IconButton(urlInput, "BtnEditUrl", 0xE70F, "文本构造").Grid_Column(2)
        }

        if (this._HasFeature("page")) {
            pageSourceGrid := body.Add("Grid").Name("PageSourceRow").Cols("*", 16, "*")
            this._MarkBuilt("PageSourceRow")
            this._Choice(this._Row(pageSourceGrid, "匹配方式", , , GetLang("网址和标题精确匹配；元素匹配按CSS或XPath检查元素是否存在，需要CDP。查找时短暂切换标签页，结束后恢复。")), "PageSource", BrowserPageInfo.Sources).Grid_Column(1)
            outputsGrid := body.Add("Grid").Name("PageOutputs").Cols("*", 16, "*").Rows("Auto", "Auto")
            this._MarkBuilt("PageOutputs")
            for index, field in BrowserPageInfo.Fields {
                name := BrowserPageInfo.Outputs[field]
                tip := field == "加载状态" ? "返回不可访问、加载中、可交互、加载完成；需要 CDP，留空不获取。"
                    : field == "标签页ID" ? "填写变量以保存标签页ID；需要 CDP，留空不获取。" : "填写变量以保存信息，留空不获取。"
                outputRow := this._Row(outputsGrid, field, name "Row", , GetLang(tip))
                    .Grid_Row((index - 1) // 2).Grid_Column(Mod(index - 1, 2) * 2)
                CmdEditorForm.Combo(outputRow, name, true).Grid_Column(1)
                if (field != "标签页ID")
                    CmdEditorForm.OutputVariablePlaceholder(outputRow, name,
                        field == "网址" ? "Url" : field == "标题" ? "Title" : "State", 1)
            }
        }

        if (this._HasFeature("tab")) {
            currentRow := body.Add("Grid").Name("CurrentTabActionRow").Cols("*", 16, "*")
            this._MarkBuilt("CurrentTabActionRow")
            tabAction := this._Choice(this._Row(currentRow, "标签操作", , , GetLang("刷新、后退、前进与关闭无需 CDP；清空缓存需要 CDP，清理后刷新当前标签页。")), "CurrentTabAction", BrowserActions.CurrentTabActions).Grid_Column(1)
            this._CurrentTabActionStyle(tabAction)
            matchGrid := body.Add("Grid").Name("TabMatchOptions").Cols("*", 16, "*")
            this._MarkBuilt("TabMatchOptions")
            this._Choice(this._Row(matchGrid, "匹配方式"), "TabMatchMode", BrowserActions.TabMatchModes).Grid_Column(1)
            matchValueRow := this._Row(matchGrid, "匹配值", "TabMatchValueRow", , GetLang("ID、网址与标题精确匹配，支持正则表达式和变量 {变量名}。" )).Grid_Column(2)
            CmdEditorForm.Combo(matchValueRow, "TabMatchValue", true).Grid_Column(1)
            closeOptions := body.Add("Grid").Name("TabCloseModeRow").Cols("*", 16, "*")
            this._MarkBuilt("TabCloseModeRow")
            this._Choice(this._Row(closeOptions, "关闭方式"), "TabCloseMode", BrowserActions.TabCloseModes).Grid_Column(1)
            targetRefRow := this._Row(body, "目标标签页", "TargetRefRow", , GetLang("支持直接输入索引(1开始)、TargetID、标题/URL关键词，或选择变量 {变量名}"))
            CmdEditorForm.Combo(targetRefRow, "TargetRef", true).Grid_Column(1)
        }

        if (this._HasFeature("selector")) {
            selector := CmdEditorForm.StretchRow(this._Row(body, "网页元素", "SelectorRow", "SelectorLabel",
                GetLang("左侧选择CSS或XPath，右侧填写选择器。元素匹配查找当前CDP连接中包含该元素的标签页。"))).Add("Grid").Grid_Column(1)
            selector.Cols("Auto", 6, "*", 6, "Auto", 6, "Auto")
            this._Choice(selector, "SelectorType", BrowserGui.SelectorTypes).Grid_Column(0).Width(77)
            CmdEditorForm.Combo(selector, "Selector", true).Grid_Column(2)
            CmdEditorForm.IconButton(selector, "BtnPickSelector", 0xE707, "F1：拾取网页元素").Grid_Column(4)
            CmdEditorForm.IconButton(selector, "BtnSelectorDetails", 0xE946, "选择器详情").Grid_Column(6)
                .Background("{DynamicResource ControlBg}").BorderBrush("{DynamicResource ControlBorder}").BorderThickness(1)
            CmdEditorForm.StretchRow(this._Row(body, "元素说明", "ElementDescriptionRow", , , "Top")).Add("TextBlock")
                .Name("ElementDescription").Grid_Column(1).TextWrapping("Wrap").Foreground("{DynamicResource TextSub}")
        }

        if (this._HasFeature("elementClick")) {
            clicks := body.Add("Grid").Name("ElementClickRow").Cols("*", 16, "*")
            this._MarkBuilt("ElementClickRow")
            this._Choice(this._Row(clicks, "操作方式"), "ClickType", WindowControl.InteractionTypes).Grid_Column(1)
            hold := this._Row(clicks, "长按时间", "ClickHoldMsRow", , GetLang("毫秒，支持自定义数值或 {变量}。")).Grid_Column(2)
            CmdEditorForm.Combo(hold, "ClickHoldMs", true).Grid_Column(1)
        }

        if (this._HasFeature("elementRead")) {
            for readAction in ["元素信息", "元素位置/宽高"] {
                if (readAction == "元素位置/宽高") {
                    positions := body.Add("StackPanel").Name("ElementPositionOutputs")
                    this._MarkBuilt("ElementPositionOutputs")
                    for spec in [["屏幕坐标", "ElementXVar", "ElementYVar", "ElementScreenRow", "ElementScreenLabel"], ["窗口坐标", "ElementPageXVar", "ElementPageYVar", "ElementWindowRow", "ElementWindowLabel"]] {
                        row := this._Row(positions, spec[1], spec[4], spec[5], GetLang("从左到右填写X、Y坐标变量；窗口坐标以浏览器客户区左上角为原点。"))
                        pair := row.Add("Grid").Grid_Column(1).Cols("*", 8, "*")
                        CmdEditorForm.Combo(pair, spec[2], true).Grid_Column(0)
                        CmdEditorForm.Combo(pair, spec[3], true).Grid_Column(2)
                    }
                    size := positions.Add("Grid").Cols("*", 16, "*")
                    CmdEditorForm.Combo(this._Row(size, "宽度变量"), "ElementWidthVar", true).Grid_Column(1)
                    CmdEditorForm.Combo(this._Row(size, "高度变量").Grid_Column(2), "ElementHeightVar", true).Grid_Column(1)
                    continue
                }
                elementOutputs := body.Add("Grid").Name("ElementInfoOutputs").Cols("*", 16, "*")
                this._MarkBuilt("ElementInfoOutputs")
                fields := BrowserElementInfo.Outputs(readAction), index := 0, rows := []
                loop (fields.Count + 1) // 2
                    rows.Push("Auto")
                elementOutputs.Rows(rows*)
                for label in ["存在变量", "元素值变量", "元素变量", "标签页ID", "元素状态", "HTML变量"] {
                    name := fields[label]
                    tip := name == "ElementExistsVar" ? "1存在，0不存在；检测时不等待元素出现。"
                        : name == "ElementValueVar" ? "按类型取值：勾选0/1（半选0.5），下拉选项序号（未选0，多选为序号JSON数组），范围比例0～1，展开或选中0/1，文本读取当前内容；支持ARIA控件。"
                        : name == "ElementRefVar" ? "保存元素选择器，后续网页元素可填写 {变量名}，元素匹配引用时自动锁定CSS或XPath类型；不存在时清空。"
                        : name == "ElementTabIdVar" ? "保存匹配元素所在标签页ID；未找到时清空，留空不获取。"
                        : name == "ElementHtmlVar" ? "保存完整元素HTML，包含标签与属性；留空不获取。"
                        : name == "ElementStateVar" ? "返回交互-可见状态，如可交互-可见；未找到为不可见。"
                        : "元素边界框尺寸，包含内边距与边框，单位为CSS像素。"
                    row := this._Row(elementOutputs, label, , , GetLang(tip)).Grid_Row(index // 2).Grid_Column(Mod(index, 2) * 2)
                    CmdEditorForm.Combo(row, name, true).Grid_Column(1)
                    if (name == "ElementTabIdVar" || name == "ElementStateVar" || name == "ElementHtmlVar")
                        CmdEditorForm.OutputVariablePlaceholder(row, name, name == "ElementTabIdVar" ? "TabId" : name == "ElementHtmlVar" ? "ElHtml" : "ElState", 1)
                    index++
                }
            }
        }

        if (this._HasFeature("elementWrite")) {
            this._Choice(CmdEditorForm.StretchRow(this._Row(body, "写入对象", "ElementWriteKindRow")), "ElementWriteKind", ["文本", "状态", "值"]).Grid_Column(1)
            writeText := CmdEditorForm.StretchRow(this._Row(body, "写入文本", "ElementWriteTextRow", "ElementWriteTextLabel", , "Top")).Add("Border").Grid_Column(1)
                .Background("{DynamicResource InputBg}").BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).CornerRadius(3)
                .Add("Grid").Cols("*", "Auto")
            writeText.Add("TextBox").Name("ElementWriteText").Style("{StaticResource RmtMultiLineTextBox}")
                .Height(66).MinHeight(66).AcceptsReturn("True").TextWrapping("Wrap")
                .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}").BorderThickness(0)
                .ScrollViewer_VerticalScrollBarVisibility("Auto").Padding("1.5,0,1.5,3")
            CmdEditorForm.IconButton(writeText, "BtnEditElementWriteText", 0xE70F, "文本构造")
                .Grid_Column(1).HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,3,3,0")
            writeValue := CmdEditorForm.StretchRow(this._Row(body, "写入状态", "ElementWriteValueRow", "ElementWriteValueLabel"))
            CmdEditorForm.Combo(writeValue, "ElementWriteValue", true).Grid_Column(1)
            for option in [["ClearBefore", "清空输入框"], ["Checked", "勾选(取消则不勾)"]] {
                row := this._Row(body, "打开模式", option[1] "Row")
                row.Add("CheckBox").Name(option[1]).Grid_Column(1).Content(GetLang(option[2])).VerticalAlignment("Center")
                    .Foreground("{DynamicResource TextMain}")
            }
        }

        if (this._HasFeature("wait")) {
            waits := body.Add("Grid").Name("WaitTypeRow").Cols("*", 16, "*")
            this._MarkBuilt("WaitTypeRow")
            this._Choice(this._Row(waits, "等待模式"), "WaitType", BrowserGui.WaitTypes).Grid_Column(1)
            this._Choice(this._Row(waits, "条件关系", "WaitLogicRow").Grid_Column(2), "WaitLogic", ["且", "或"]).Grid_Column(1)
            CmdEditorForm.ConditionPanel(body, "WaitConditionPanel", "WaitConditionScroll", "WaitConditions", "BtnAddWaitCondition")
            this._Choice(this._Row(body, "等待状态", "ConditionRow"), "Condition", BrowserGui.Conditions).Grid_Column(1)
            this._Choice(this._Row(body, "加载状态", "LoadStateRow"), "LoadState", BrowserGui.LoadStates).Grid_Column(1)
        }

        if (this._HasFeature("input")) {
            textRow := body.Add("Grid").Name("TextRow").Cols("*", 16, "*")
            this._MarkBuilt("TextRow")
            keyRow := this._Row(textRow, "", "KeyInputRow", "TextLabel")
            keyInput := keyRow.Add("Grid").Grid_Column(1).Cols("*", "Auto")
            this._TextBox(keyInput, "Text").Grid_Column(0)
            CmdEditorForm.IconButton(keyInput, "BtnPickKey", 0xE92E, "打开按键选择器挑选键位")
                .Grid_Column(1).Margin("6,0,0,0")
            keyHold := this._Row(textRow, "点击时长", "KeyHoldMsRow", , GetLang("毫秒，必须为大于0的数值。")).Grid_Column(2)
            holdInput := keyHold.Add("StackPanel").Grid_Column(1).Orientation("Horizontal")
            CmdEditorForm.Combo(holdInput, "KeyHoldMs", true).Width(CmdEditorForm.FieldWidth)
            coordRow := body.Add("Grid").Name("CoordRow").Cols("*", 16, "*")
            this._MarkBuilt("CoordRow")
            this._TextBox(this._Row(coordRow, "坐标X", , "CoordLabel"), "CoordX").Grid_Column(1)
            this._TextBox(this._Row(coordRow, "坐标Y", , "CoordYLabel").Grid_Column(2), "CoordY").Grid_Column(1)
            dragOptions := body.Add("Grid").Name("DragOptionsRow").Cols("*", 16, "*")
            this._MarkBuilt("DragOptionsRow")
            this._Choice(this._Row(dragOptions, "终点方式", "PointModeRow", "PointModeLabel"), "PointMode", this._pointModes).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            this._Choice(this._Row(dragOptions, "鼠标按键", "MouseBtnRow").Grid_Column(2), "MouseBtn", BrowserGui.MouseButtons).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            endRow := body.Add("Grid").Name("EndCoordRow").Cols("*", 16, "*")
            this._MarkBuilt("EndCoordRow")
            CmdEditorForm.Combo(this._Row(endRow, "终点坐标X", , "EndCoordLabel"), "EndX", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            CmdEditorForm.Combo(this._Row(endRow, "终点坐标Y", , "EndCoordYLabel").Grid_Column(2), "EndY", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            wheelPosition := body.Add("Grid").Name("WheelPositionRow").Cols("*", 16, "*")
            this._MarkBuilt("WheelPositionRow")
            CmdEditorForm.Combo(this._Row(wheelPosition, "窗口坐标X", , , GetLang("以浏览器客户区左上角为原点，单位为物理像素。")), "WheelPosX", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            CmdEditorForm.Combo(this._Row(wheelPosition, "窗口坐标Y").Grid_Column(2), "WheelPosY", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            wheelRow := body.Add("Grid").Name("WheelRow").Cols("*", 16, "*")
            this._MarkBuilt("WheelRow")
            CmdEditorForm.Combo(this._Row(wheelRow, "滚轮偏移X", , , GetLang("水平滚动偏移，可用负数和 {变量}。")), "WheelX", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            CmdEditorForm.Combo(this._Row(wheelRow, "滚轮偏移Y", , , GetLang("垂直滚动偏移，可用负数和 {变量}。")).Grid_Column(2), "WheelY", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            endSelector := this._Row(body, "目标元素", "EndSelectorRow", "EndSelectorLabel").Add("Grid").Grid_Column(1).Cols("Auto", 6, "*", 6, "Auto")
            this._Choice(endSelector, "EndSelectorType", BrowserGui.SelectorTypes).Grid_Column(0).Width(77)
            CmdEditorForm.Combo(endSelector, "EndSelector", true).Grid_Column(2)
            CmdEditorForm.IconButton(endSelector, "BtnPickEndSelector", 0xE707, "拾取网页元素").Grid_Column(4)
        }

        if (this._HasFeature("tool")) {
            toolOptions := body.Add("Grid").Name("ToolBehaviorRow").Cols("*", 16, "*")
            this._MarkBuilt("ToolBehaviorRow")
            this._Choice(this._Row(toolOptions, "行为"), "ToolBehavior", ["读取", "读取所有", "设置", "设置所有", "清空"]).Grid_Column(1)
            this._Choice(this._Row(toolOptions, "存储区域", "StorageTypeRow", , GetLang("Local按网站长期保存并在同源标签页共享；Session仅在当前标签页会话中保存，刷新保留，关闭标签页后清除。")).Grid_Column(2), "StorageType", BrowserGui.StorageTypes).Grid_Column(1)
            CmdEditorForm.Combo(this._Row(body, "字段", "AttrNameRow", "AttrNameLabel"), "AttrName", true).Grid_Column(1)
                .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
            this._ConstructField(body, "JS 脚本", "JsCode", 78, "JsCodeRow")
            this._Field(body, "截图路径", "SavePath", false, 26, "SavePathRow")
            row := this._Row(body, "打开模式", "FullPageRow")
            row.Add("CheckBox").Name("FullPage").Grid_Column(1).Content(GetLang("全页完整截图")).VerticalAlignment("Center")
                .Foreground("{DynamicResource TextMain}")
        }

        saveRow := this._Row(body, "结果变量", "SaveVarRow", , GetLang("留空时不保存结果"))
        CmdEditorForm.Combo(saveRow, "SaveVar", true).Grid_Column(1)
            .Width("{Binding ActualWidth, ElementName=ActionGroup}").HorizontalAlignment("Left")
        CommandTimeoutFields.Add(body, false, , , CmdEditorForm.LabelWidth())
        this._MarkBuilt("CommandTimeoutRow")
        notice := body.Add("StackPanel").Name("CdpNotice").Orientation("Horizontal").HorizontalAlignment("Center").Margin("0,6,0,0").Visibility("Collapsed")
        notice.Add("TextBlock").Text(GetLang("该指令需要 ")).Foreground("#D32F2F").VerticalAlignment("Center")
        link := notice.Add("Button").Name("BtnCdpHelp").Padding(0).MinWidth(0).MinHeight(0)
            .BorderThickness(1).Background("Transparent").Foreground("#D32F2F").Cursor("Hand").ToolTip(GetLang("查看 CDP / BiDi 说明"))
        link.Add("Button.Template").Add("ControlTemplate").TargetType("Button").Add("ContentPresenter")
        link.Add("TextBlock").Text("CDP / BiDi").TextDecorations("Underline").Foreground("#D32F2F").VerticalAlignment("Center")
        notice.Add("TextBlock").Text(GetLang(" 支持")).Foreground("#D32F2F").VerticalAlignment("Center")
        CmdEditorForm.Footer(body)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", height)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        winWidth := this._HasFeature("elementWrite") ? CmdEditorForm.Width + 60 : CmdEditorForm.Width
        CmdEditorForm.ApplyWindowSize(this.ui, title, winWidth, this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))
        this.ui.OnEvent("ActionGroup", "SelectionChanged", XamlWin.BindCurrent(this, "OnActionGroupChanged"))
        this.ui.OnEvent("ActionType", "SelectionChanged", XamlWin.BindCurrent(this, "OnActionTypeChanged"))
        this.ui.OnEvent("BtnCdpHelp", "Click", XamlWin.BindCurrent(this, "ShowCDPHelp"))
        this.ui.OnEvent("BtnCmdF1", "Click", XamlWin.BindCurrent(this, "OnPickF1"))
        this.ui.Update("BtnCmdF1", "ToolTip", GetLang("F1：拾取网页元素"))
        if (this._HasFeature("open") || this._HasFeature("page"))
            this.ui.OnEvent("BtnEditUrl", "Click", ObjBindMethod(this, "_QueueTextEditor", "Url"))
        if (this._HasFeature("open"))
            this.ui.OnEvent("BrowserType", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
        if (this._HasFeature("page")) {
            this.ui.OnEvent("PageSource", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            for name in ["PageIdVar", "PageStateVar"] {
                this.ui.OnEvent(name, "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
                this.ui.OnEvent(name, "TextChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            }
        }
        if (this._HasFeature("tab")) {
            for name in ["CurrentTabAction", "TabMatchMode", "TabCloseMode"]
                this.ui.OnEvent(name, "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
        }
        if (this._HasFeature("selector")) {
            this.ui.OnEvent("SelectorType", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("Selector", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("Selector", "TextChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("BtnPickSelector", "Click", XamlWin.BindCurrent(this, "OnPickSelector"))
            this.ui.OnEvent("BtnSelectorDetails", "Click", XamlWin.BindCurrent(this, "OnSelectorDetails"))
        }
        if (this._HasFeature("elementClick"))
            this.ui.OnEvent("ClickType", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
        if (this._HasFeature("elementWrite")) {
            this.ui.OnEvent("BtnEditElementWriteText", "Click", ObjBindMethod(this, "_QueueTextEditor", "ElementWriteText"))
            this.ui.OnEvent("ElementWriteKind", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
        }
        if (this._HasFeature("wait")) {
            this.ui.OnEvent("WaitType", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("BtnAddWaitCondition", "Click", XamlWin.BindCurrent(this, "OnAddWaitCondition"))
        }
        if (this._HasFeature("input")) {
            for name in ["PointMode", "EndSelectorType", "EndSelector"]
                this.ui.OnEvent(name, "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("EndSelector", "TextChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
            this.ui.OnEvent("BtnPickEndSelector", "Click", XamlWin.BindCurrent(this, "OnPickEndSelector"))
            this.ui.OnEvent("BtnPickKey", "Click", (*) => SetTimer(this._OpenKeyPicker.Bind(this), -1))
            this.ui.BrowserPreviewRead := this.ReadDragPreview.Bind(this)
            this.ui.BrowserPreviewWrite := this.WriteDragPreview.Bind(this)
            this.ui.OnEvent("BtnCmdPreview", "Click", XamlWin.BindCurrent(this, "OnDragPreview"))
        }
        if (this._HasFeature("tool")) {
            this.ui.OnEvent("BtnEditJsCode", "Click", ObjBindMethod(this, "_QueueTextEditor", "JsCode"))
            this.ui.OnEvent("ToolBehavior", "SelectionChanged", XamlWin.BindCurrent(this, "OnFieldsChanged"))
        }
        BindCmdEditorChrome(this.ui, 10006, "#指令手册/浏览器", XamlWin.BindCurrent(this, "TriggerMacro"), "!l", XamlWin.BindCurrent(this, "OnPickWheelPoint"))
    }

    OnWindowLoad(state, ctrl, event) {
        ui := this.ui
        XamlWin.OnLoadTheme(ui)
        if (this.ui != ui)
            return
        SetTimer(XamlWin.BindCurrent(this, "_UpdateDragPreviewButton"), -1)
        ; 初始条件行由批量更新动态插入，控件就绪后补挂选择事件。
        loop (this._HasFeature("wait") ? this._waitConditionCount : 0) {
            ui.BindEventBatched(this._WaitField("WaitLeft", A_Index), "SelectionChanged")
            ui.BindEventBatched(this._WaitField("WaitLeft", A_Index), "LostKeyboardFocus")
            ui.BindEventBatched(this._WaitField("WaitOperator", A_Index), "SelectionChanged")
            ui.BindEventBatched("BtnDeleteWaitCondition_" A_Index, "Click")
        }
        if (this.ui != ui)
            return
        if (!this._playHotkeys.Length)
            this._playHotkeys := WinHotkey.Register(["!l"], XamlWin.BindCurrent(this, "TriggerMacro"), this.Hwnd(), true)
        if (!this._pickHotkeys.Length)
            this._pickHotkeys := WinHotkey.Register(["F1"], XamlWin.BindCurrent(this, "OnPickF1"), this.Hwnd(), true)
    }

    _UpdateDragPreviewButton() {
        ui := this.ui
        if (!IsObject(ui) || ui._closeRequested)
            return
        if (ui.HasOwnProp("_queryWaiting") && ui._queryWaiting) {
            SetTimer(XamlWin.BindCurrent(this, "_UpdateDragPreviewButton"), -16)
            return
        }
        try action := this._Action(ui)
        catch as err {
            if (this.ui != ui || ui._closeRequested)
                return
            throw
        }
        if (this.ui != ui || ui._closeRequested)
            return
        ui.BatchUpdate([{ControlName: "BtnCmdPreview", PropertyName: "Visibility", Value: action == "鼠标拖拽" ? "Visible" : "Collapsed"},
            {ControlName: "BtnCmdPreview", PropertyName: "ToolTip", Value: GetLang("预览目标点")}])
    }

    OnDragPreview(*) {
        if (this._Action(this.ui) != "鼠标拖拽")
            return
        if (MouseMovePreview.Editor != this.ui)
            this._dragPreviewContext := ""
        try MouseMovePreview.Toggle(this.ui, "browser")
        catch as err {
            MouseMovePreview.Clear(this.ui)
            RmtDialog.Info(err.Message, GetLang("预览目标点"), this.Hwnd())
        }
    }

    _ResolveDragPreview(value) {
        loop 16 {
            if (!RegExMatch(String(value), "^\{([^{}\r\n]+)\}$", &reference))
                return value
            if (!TryGetVarValue(&value, reference[1], false, Map(), false))
                throw ValueError(GetLang("变量尚未赋值：") reference[1])
        }
        throw ValueError(GetLang("元素变量引用循环。"))
    }

    ReadDragPreview(notify := false) {
        try {
            data := this._ReadData()
            if (data.ActionType != "鼠标拖拽")
                return ""
            resolve := this._ResolveDragPreview.Bind(this)
            if (!IsObject(this._dragPreviewContext)) {
                BrowserInput.Validate(data)
                BrowserUtil.EnsureConnection(data.BrowserPort)
                matches := BrowserElementInfo.MatchTabs(resolve(data.Selector), data.SelectorType)
                if (matches.Length != 1)
                    throw TargetError(GetLang(matches.Length ? "匹配到多个标签页，请缩小匹配范围。" : "未找到匹配的网页元素。"))
                BrowserUtil.SwitchTab(matches[1])
                geometry := BrowserGeometry.ForActive()
                points := BrowserInput.DragPoints(data, resolve, geometry)
                this._dragPreviewContext := {geometry:geometry, start:BrowserGeometry.ToScreen(geometry, points.start), finish:BrowserGeometry.ToScreen(geometry, points.finish), mode:data.PointMode}
            }
            ctx := this._dragPreviewContext
            if (data.PointMode != "元素匹配") {
                x := BrowserInput.Number(resolve(data.EndX)), y := BrowserInput.Number(resolve(data.EndY))
                ctx.finish := data.PointMode == "相对移动" ? Map("x", ctx.start["x"] + x, "y", ctx.start["y"] + y)
                    : data.PointMode == "绝对移动-窗口" ? Map("x", ctx.geometry.clientX + x, "y", ctx.geometry.clientY + y)
                    : data.PointMode == "绝对移动" ? BrowserGeometry.ToScreen(ctx.geometry, Map("x",x,"y",y)) : Map("x",x,"y",y)
            }
            return {X1:ctx.start["x"], Y1:ctx.start["y"], X2:ctx.finish["x"], Y2:ctx.finish["y"], Human:false, Speed:90, CanEditTarget:data.PointMode != "元素匹配"}
        } catch as err {
            if (notify)
                throw err
            return ""
        }
    }

    WriteDragPreview(point) {
        ctx := this._dragPreviewContext
        if (!IsObject(ctx) || ctx.mode == "元素匹配")
            return
        value := ctx.mode == "相对移动" ? Map("x", point["x"] - ctx.start["x"], "y", point["y"] - ctx.start["y"])
            : ctx.mode == "绝对移动-窗口" ? BrowserGeometry.ToWindow(ctx.geometry, point)
            : ctx.mode == "绝对移动" ? BrowserGeometry.ToViewport(ctx.geometry, point) : point
        this.ui.BatchUpdate([{ControlName:"EndX",PropertyName:"Text",Value:String(Round(value["x"]))}, {ControlName:"EndY",PropertyName:"Text",Value:String(Round(value["y"]))}])
        ctx.finish := point
    }

    OnPickWheelPoint(*) {
        if (!IsObject(this.ui))
            return
        action := this._Action(this.ui)
        if ((action == "鼠标滚轮" || BrowserActions.IsKey(action))
            && BrowserActions.MatchMode(this.ui.Query("TabMatchMode"), action) != "元素匹配")
            SetTimer(this._PickWheelPoint.Bind(this, this.ui), -1)
    }

    OnPickF1(*) {
        ui := this.ui
        if (!IsObject(ui) || this._wheelPickAction != "")
            return
        if (this._picking) {
            this._FinishPicker()
            return
        }
        action := this._Action(ui)
        point := (action == "鼠标滚轮" || BrowserActions.IsKey(action))
            && BrowserActions.MatchMode(ui.Query("TabMatchMode"), action) != "元素匹配"
        if (this.ui != ui)
            return
        if (point)
            SetTimer(this._PickWheelPoint.Bind(this, ui), -1)
        else
            this.OnPickSelector()
    }

    _PickWheelPoint(ui) {
        if (this.ui != ui || this._wheelPickAction != "" || this._picking
            || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        ; 标题栏点击可能尚未松开，按键状态异常时放弃本次拾取。
        if !KeyWait("LButton", "T0.5")
            return
        if (this.ui != ui || this._wheelPickAction != "" || this._picking || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        result := [], keys := [], failure := "", title := "ahk_id " this.Hwnd()
        hoverTimer := this._PollWheelPoint.Bind(this, ui)
        action := (x1, y1, x2, y2) => result.Push(Map("x", x1, "y", y1))
        this._wheelPickAction := action
        try {
            data := this._ReadData()
            if ((data.ActionType != "鼠标滚轮" && !BrowserActions.IsKey(data.ActionType))
                || BrowserActions.MatchMode(data.TabMatchMode, data.ActionType) == "元素匹配")
                return
            keys := WinHotkey.Register(["Escape"], this._CancelWheelPick.Bind(this))
            if (keys.Length != 1)
                throw Error(GetLang("无法注册拾取确认热键。"))
            WinHide(title)
            SetTimer(hoverTimer, 100)
            this._SelectWheelPoint(action)
            if (this.ui == ui && result.Length) {
                point := this._ReadWheelPoint(data, result[1])
                if (this.ui == ui) {
                    isKey := BrowserActions.IsKey(data.ActionType)
                    if (isKey)
                        this._keyWindowCoords := true
                    ui.BatchUpdate([{ControlName:isKey ? "CoordX" : "WheelPosX", PropertyName:"Text", Value:String(point[1])},
                        {ControlName:isKey ? "CoordY" : "WheelPosY", PropertyName:"Text", Value:String(point[2])}])
                    this.OnFieldsChanged()
                }
            }
        } catch as err {
            failure := err.Message
        } finally {
            SetTimer(hoverTimer, 0)
            this._CancelWheelPick()
            WinHotkey.UnregisterAll(keys)
            this._wheelPickAction := ""
            if (this.ui == ui) {
                wasDetectingHidden := A_DetectHiddenWindows
                DetectHiddenWindows(true)
                try WinShow(title)
                finally DetectHiddenWindows(wasDetectingHidden)
                try WinActivate(title)
            }
        }
        if (failure != "" && this.ui == ui)
            this._ShowWheelPickError(failure)
    }

    _SelectWheelPoint(action) => TogSelectArea(true, action, true, true)

    _PollWheelPoint(ui) {
        if (this.ui != ui || this._wheelPickAction == "" || MainSoftData.SelectAreaAction != this._wheelPickAction)
            return
        hwnd := this._WheelHoverWindow()
        message := this._WheelWindowError(hwnd)
        ToolTipContent(message != "" ? message : GetLang("请点击选取坐标，右键或 Esc 取消"))
    }

    _WheelHoverWindow() {
        CoordMode("Mouse", "Screen")
        MouseGetPos(, , &hwnd)
        return hwnd ? DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") : 0
    }

    _WheelWindowError(hwnd) {
        try {
            if (hwnd && BrowserPageInfo.IsBrowser(hwnd) && BrowserPageInfo.DebugPorts(hwnd).Length)
                return ""
        }
        return GetLang("当前窗口不支持CDP，无法选取坐标。")
    }

    _CancelWheelPick(*) {
        if (this._wheelPickAction != "" && MainSoftData.SelectAreaAction == this._wheelPickAction)
            TogSelectArea(false)
    }

    _ShowWheelPickError(message) => RmtDialog.Info(message, GetLang("选取窗口坐标"), this.Hwnd())

    _ReadWheelPoint(data, point) {
        hwnd := DllCall("WindowFromPoint", "Int64", (Round(point["y"]) << 32) | (Round(point["x"]) & 0xFFFFFFFF), "Ptr")
        hwnd := hwnd ? DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") : 0
        return this._WheelPointForWindow(data, hwnd, point)
    }

    _WheelPointForWindow(data, hwnd, point) {
        mismatch := GetLang("当前窗口不符合匹配条件，请在目标浏览器窗口内选取坐标。")
        if ((unsupported := this._WheelWindowError(hwnd)) != "")
            throw TargetError(unsupported)
        BrowserUtil.EnsureConnection(data.BrowserPort)
        port := BrowserUtil.ConnectionPort()
        if (!BrowserPageInfo.OwnsDebugPort(hwnd, port))
            throw TargetError(mismatch)
        previous := BrowserUtil.GetActiveTabId(), selected := BrowserElementInfo.SelectedTabs()
        try {
            target := BrowserMatchedTarget({Items:[{Killed:false}]}, 1, data, this._ResolveDragPreview.Bind(this))
            actual := BrowserPageInfo.TargetId(BrowserPageInfo.ReadWindow(hwnd), port)
            if (actual != target)
                throw TargetError(mismatch)
            return ScreenPointToWindowClient(point["x"], point["y"], hwnd)
        } finally {
            BrowserElementInfo.RestoreTabs(previous, selected)
        }
    }

    TriggerMacro(*) {
        if (this._testRunning || !this.CheckIfValid())
            return
        this._testRunning := true
        try {
            this.SaveData()
            RunEditorMacroPreview(this.GetCommandStr(), false, this.WindowBindingContext)
        } finally {
            this._testRunning := false
        }
    }

    _UnregisterPlayHotkeys() {
        WinHotkey.UnregisterAll(this._playHotkeys)
        this._playHotkeys := []
        WinHotkey.UnregisterAll(this._pickHotkeys)
        this._pickHotkeys := []
    }

    _FillTabMatchModes(action, selected := "") {
        modes := BrowserActions.MatchModes(action)
        if (selected == "") {
            selected := GetConfigKey(this.ui.Query("TabMatchMode"), modes)
            ; 切换操作时，关闭专用的“当前标签页”不能沿用到切换标签页。
            if (this.HasOwnProp("_tabMatchAction") && this._tabMatchAction != action
                && selected == "当前标签页" && modes[1] != "当前标签页")
                selected := modes[1]
        }
        this._tabMatchAction := action
        ownBatch := !this._batching
        if (ownBatch)
            this._batching := true
        this._updatingMatchModes := true
        try {
            this._ComboPush("TabMatchMode", "ClearItems", "")
            for mode in modes
                this._ComboPush("TabMatchMode", "AddItem", GetLang(mode))
            this._ComboPush("TabMatchMode", "SelectedIndex", BrowserActions.ChoiceIndex(selected, modes))
        } finally {
            try {
                if (ownBatch)
                    this._flushBatch()
            } finally this._updatingMatchModes := false
        }
    }

    _CurrentTabActionStyle(combo) {
        template := '<DataTemplate><Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>'
            . '<TextBlock Text="{Binding}" VerticalAlignment="Center"/>'
            . '<TextBlock x:Name="TabActionGlyph" Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Center" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="16" Foreground="{DynamicResource TextSub}"/>'
            . '</Grid><DataTemplate.Triggers>'
        icons := ["E72C", "E72B", "E72A", "E711", "E74D"]
        for index, action in BrowserActions.CurrentTabActions
            template .= '<DataTrigger Binding="{Binding}" Value="' EscapeXamlXml(GetLang(action)) '"><Setter TargetName="TabActionGlyph" Property="Text" Value="&#x' icons[index] ';"/></DataTrigger>'
        template .= '</DataTemplate.Triggers></DataTemplate>'
        combo.InjectResources('<Style x:Key="BrowserTabActionItem" TargetType="ComboBoxItem" BasedOn="{StaticResource {x:Type ComboBoxItem}}"><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="ContentTemplate"><Setter.Value>' template '</Setter.Value></Setter></Style>')
        combo.SetProp("ItemContainerStyle", "{DynamicResource BrowserTabActionItem}")
    }

    _MarkBuilt(name) {
        if (name != "" && this._builtRows is Map)
            this._builtRows[name] := 1
    }

    _SetRowVis(name, visible) {
        if (this._builtRows is Map && this._builtRows.Has(name))
            this._ComboPush(name, "Visibility", visible ? "Visible" : "Collapsed")
    }

    _Row(body, label, rowName := "", labelName := "", labelTip := "", labelAlignment := "Center") {
        row := CmdEditorForm.Row(body, label, rowName, "CommandLabel", labelAlignment, labelName, labelTip)
        if (rowName != "")
            this._MarkBuilt(rowName)
        return row
    }

    _Field(body, label, name, multiline, height := 26, rowName := "") {
        row := this._Row(body, label, rowName, name "Label")
        if (multiline || name == "BrowserPath")
            CmdEditorForm.StretchRow(row)
        if (!multiline) {
            this._TextBox(row, name, height).Grid_Column(1)
            return
        }
        host := row.Add("Grid").Grid_Column(1)
        host.Cols("*", 6, "Auto")
        this._TextBox(host, name, height)
        CmdEditorForm.IconButton(host, "BtnEdit" name, 0xE70F, "编辑").Grid_Column(2).VerticalAlignment("Top")
    }

    _TextBox(parent, name, height := 26) => CmdEditorForm.TextBox(parent, name, height)

    _ConstructField(body, label, name, height, rowName) {
        host := CmdEditorForm.StretchRow(this._Row(body, label, rowName, name "Label", , height > 26 ? "Top" : "Center"))
            .Add("Border").Grid_Column(1).Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1).CornerRadius(3).Add("Grid")
        box := host.Add("TextBox").Name(name).Height(height)
            .Style(height > 26 ? "{StaticResource RmtMultiLineTextBox}" : "{StaticResource RmtSingleLineTextBox}")
            .BorderThickness(0).Background("Transparent").Foreground("{DynamicResource InputText}")
        if (height > 26)
            box.AcceptsReturn("True").TextWrapping("Wrap").VerticalContentAlignment("Top")
                .ScrollViewer_VerticalScrollBarVisibility("Auto").Padding("1.5,0,30,3")
        else
            box.Padding("4,0,30,0")
        CmdEditorForm.IconButton(host, "BtnEdit" name, 0xE70F, "文本构造")
            .HorizontalAlignment("Right").VerticalAlignment("Top").Margin("0,3,3,0")
    }

    _Choice(parent, name, values) {
        box := CmdEditorForm.Combo(parent, name).SelectedIndex(0)
        for value in values
            box.Add("ComboBoxItem").Content(GetLang(value)).Tag(value)
        return box
    }

    _QueueTextEditor(name, *) {
        SetTimer(ObjBindMethod(this, "_OpenTextEditor", this.ui, name), -1)
    }

    _OpenTextEditor(ui, name) {
        if (this.ui != ui)
            return
        if (!IsObject(this._textEditor))
            this._textEditor := CharVarEditGui()
        this._textEditor.OwnerHwnd := this.Hwnd()
        this._textEditor.ParentTile := this.ParentTile
        this._textEditor.SureBtnAction := (text) => this.ui == ui ? ui.Update(name, "Text", text) : ""
        this._textEditor.ShowGui(ui.Query(name))
    }

    OnActionGroupChanged(*) {
        if (this._batching || this._updatingActions || this._remounting)
            return
        index := this.ui.Query("ActionGroup>SelectedIndex")
        if (!IsInteger(index) || index < 0 || index >= BrowserActions.Groups.Length)
            return
        actions := BrowserActions.Groups[index + 1].actions
        if (index == this._activeActionGroup)
            return
        this._activeActionGroup := index
        this._activeActions := actions
        if (!this._CoversAction(actions[1])) {
            if (IsObject(this.Data))
                this.Data.ActionType := actions[1]
            this._RemountForAction(actions[1])
            return
        }
        batch := [{ControlName: "ActionType", PropertyName: "ClearItems", Value: ""}]
        for action in actions
            batch.Push({ControlName: "ActionType", PropertyName: "AddItem", Value: this._ActionLabel(action)})
        batch.Push({ControlName: "ActionType", PropertyName: "SelectedIndex", Value: 0})
        this._updatingActions := true
        try this.ui.BatchUpdate(batch)
        finally this._updatingActions := false
        this.OnFieldsChanged()
    }

    OnActionTypeChanged(*) {
        if (!this._updatingActions && !this._remounting)
            this.OnFieldsChanged()
    }

    _Action(ui) {
        index := ui.Query("ActionType>SelectedIndex")
        return IsInteger(index) && index >= 0 && index < this._activeActions.Length
            ? this._activeActions[index + 1] : this._activeActions[1]
    }

    _MatchedElementProfile(selector, selectorType) {
        profile := this._elementProfile
        return profile is Map && profile.Get("selector", "") == selector && profile.Get("selectorType", "") == selectorType ? profile : ""
    }

    _ElementDescription(profile, kind) {
        hints := Map("text", "文本或 {变量}，可用文本构造。", "state", "0/1 或 {变量}。", "value", "下拉填写选项序号，范围填写0～1比例，支持 {变量}。")
        hint := GetLang(hints.Get(kind, hints["text"]))
        if (!(profile is Map))
            return GetLang("拾取元素后显示类型及可写说明。") " " hint
        label := profile.Get("tag", "")
        if (profile.Get("type", "") != "")
            label .= " (" profile["type"] ")"
        if (profile.Get("name", "") != "")
            label .= " · " profile["name"]
        if (kind == "")
            return label
        if (profile.Get("kind", "") == "")
            return label " · " GetLang("此元素不支持写入值。")
        if (profile.Get("disabled", false))
            return label " · " GetLang("此元素已禁用，无法写入。")
        if (profile.Get("readonly", false))
            return label " · " GetLang("此元素为只读，无法写入。")
        limits := Map("toggle", "0未勾 / 1勾选，支持 {变量}。", "switch", "0关闭 / 1开启，支持 {变量}。", "expand", "0折叠 / 1展开，支持 {变量}。", "selection", "0未选 / 1选中，支持 {变量}。", "index", "1～n 或 {变量}。", "ratio", "0～1 或 {变量}。")
        if (kind == profile.Get("kind", ""))
            hint := GetLang(limits.Get(profile.Get("subtype", ""), hints.Get(kind, hints["text"])))
        return label " · " hint
    }

    _WriteKind() {
        index := this.ui.Query("ElementWriteKind>SelectedIndex")
        return index == 1 ? "state" : index == 2 ? "value" : "text"
    }

    _ActionLabel(action) => BrowserActions.IsPageTool(action) ? (action == "执行JS" ? "JS" : action == "Cookie操作" ? "Cookie" : "Storage")
        : GetLang(action == "元素信息" ? "基础信息" : action == "元素位置/宽高" ? "位置/宽高" : action)

    OnFieldsChanged(*) {
        if (this._batching || this._updatingFields || this._updatingActions || this._remounting
            || (this.HasOwnProp("_updatingMatchModes") && this._updatingMatchModes))
            return
        ui := this.ui
        if (!IsObject(ui) || ui._closeRequested)
            return
        action := this._Action(ui)
        if (this.ui != ui || ui._closeRequested)
            return
        if (!this._CoversAction(action)) {
            if (IsObject(this.Data))
                this.Data.ActionType := action
            this._RemountForAction(action)
            return
        }
        this._updatingFields := true
        try {
            MouseMovePreview.Clear(ui)
            this._dragPreviewContext := ""
            browser := this._HasFeature("open")
                ? BrowserActions._Choice(ui.Query("BrowserType"), this._browserNames) : "默认浏览器"
            if (this.ui != ui || ui._closeRequested)
                return
            if ((BrowserActions.MatchesTab(action) && action != "鼠标拖拽")
                && this._HasFeature("tab")
                && (!this.HasOwnProp("_tabMatchAction") || this._tabMatchAction != action))
                this._FillTabMatchModes(action)
            if (this.ui != ui || ui._closeRequested)
                return
            this._batching := true
            try this._UpdateFieldVisibilities(action, browser)
            finally this._flushBatch()
        } finally this._updatingFields := false
    }

    _UpdateFieldVisibilities(action, browser, pageSource := "", pageField := "", initialData := "") {
        ui := this.ui
        if (!IsObject(ui))
            return
        action := BrowserActions.Action(action)
        textLabels := Map(
            "输入", GetLang("输入内容"),
            "等待文字", GetLang("匹配文字"),
            "选择下拉", GetLang("选项值"),
            "按键输入", GetLang("按键"),
            "按键点击", GetLang("按键"), "按键按下", GetLang("按键"), "按键松开", GetLang("按键")
        )
        attrLabels := Map(
            "Cookie操作", GetLang("字段"),
            "Storage操作", GetLang("字段")
        )
        isOpen := action == "打开网址"
        isTab := BrowserActions.IsTabAction(action)
        isInfo := action == "标签页信息"
        isInput := BrowserActions.IsInput(action)
        isKey := BrowserActions.IsKey(action)
        isTool := BrowserActions.IsPageTool(action)
        behavior := isTool ? this._UpdateToolFields(action, initialData) : ""
        if (IsObject(initialData))
            this._keyWindowCoords := initialData.KeyWindowCoords
        else if (isKey && !this._keyCoordinateAction)
            this._keyWindowCoords := true
        this._keyCoordinateAction := isKey
        isMatching := BrowserActions.MatchesTab(action) && action != "鼠标拖拽"
        if (isMatching && this._HasFeature("tab") && (!this.HasOwnProp("_tabMatchAction") || this._tabMatchAction != action))
            this._FillTabMatchModes(action)
        ; Init 的更新尚在批次中；首次布局读取配置，不能查询尚未回填的控件。
        matchMode := isMatching ? BrowserActions._Choice(IsObject(initialData) ? initialData.TabMatchMode
            : ui.Query("TabMatchMode"), BrowserActions.MatchModes(action)) : ""
        if (isMatching && this._HasFeature("tab") && (IsObject(initialData) || !this.HasOwnProp("_tabValueMode") || this._tabValueMode != matchMode)) {
            value := IsObject(initialData) ? initialData.TargetRef : ui.Query("TabMatchValue")
            this._tabValueMode := matchMode
            this._ComboPush("TabMatchValue", "ClearItems", "")
            for reference in GetGuiVarReferences(matchMode == "标签页ID" ? "tabId" : "customText")
                this._ComboPush("TabMatchValue", "AddItem", reference)
            this._ComboPush("TabMatchValue", "Text", value)
        }
        source := isInfo ? (pageSource != "" ? pageSource : BrowserActions._Choice(ui.Query("PageSource"), BrowserPageInfo.Sources)) : ""
        isMouseCoord := action == "鼠标移动" || action == "鼠标点击" || action == "鼠标滚轮" || isInput
        elementMatch := action == "等待条件" || action == "鼠标拖拽" || (isInfo && source == "元素匹配") || (isMatching && matchMode == "元素匹配")
        hasSelector := BrowserActions.UsesSelector(action) || elementMatch
        pointMode := IsObject(initialData) ? initialData.PointMode : isInput ? BrowserActions.PointMode(ui.Query("PointMode")) : "绝对移动"
        hasPoint := action == "鼠标移动" || action == "鼠标拖拽"
        dragPointMode := action == "鼠标拖拽" ? pointMode : ""
        initializeOffset := !IsObject(initialData) && dragPointMode == "相对移动" && this._dragPointMode != dragPointMode
        this._dragPointMode := dragPointMode
        if (initializeOffset) {
            x := Trim(ui.Query("EndX")), y := Trim(ui.Query("EndY"))
            ; 首次进入相对拖拽时填充偏移，保留已保存或已填写的坐标。
            if ((x == "" || x == "0") && (y == "" || y == "0")) {
                this._ComboPush("EndX", "Text", "200")
                this._ComboPush("EndY", "Text", "0")
            }
        }
        rows := Map(
            "ActionTypeRow", !BrowserActions.IsElementClick(action) && action != "修改元素值" && action != "等待条件",
            "ElementClickRow", BrowserActions.IsElementClick(action),
            "ClickHoldMsRow", BrowserActions.IsElementClick(action) && InStr(IsObject(initialData) ? BrowserActions.ClickType(initialData) : BrowserActions._Choice(ui.Query("ClickType"), WindowControl.InteractionTypes), "长按"),
            "BrowserRow", isOpen,
            "BrowserPathRow", isOpen && browser == "自定义路径",
            "CdpOptionRow", isOpen, "PageSourceRow", isInfo, "PageOutputs", isInfo,
            "CurrentTabActionRow", action == "当前标签页", "TabMatchOptions", isMatching,
            "ElementInfoOutputs", action == "元素信息", "ElementPositionOutputs", action == "元素位置/宽高",
            "TabMatchValueRow", isMatching && matchMode != "当前标签页" && !elementMatch, "TabCloseModeRow", action == "关闭标签页",
            "UrlRow", isOpen || (isInfo && BrowserPageInfo.UsesMatchValue(source)),
            "TargetRefRow", BrowserActions.UsesTarget(action) && !isTool,
            "WaitTypeRow", action == "等待条件",
            "SelectorRow", hasSelector, "ConditionRow", action == "等待元素",
            "LoadStateRow", action == "等待加载", "TextRow", textLabels.Has(action),
            "ClearBeforeRow", action == "输入", "CheckedRow", action == "勾选",
            "FullPageRow", action == "网页截图",
            "OpenModeRow", isOpen,
            "CoordRow", isMouseCoord && !elementMatch && action != "鼠标移动" && action != "鼠标滚轮",
            "WheelPositionRow", action == "鼠标滚轮" && !elementMatch,
            "DragOptionsRow", hasPoint || action == "鼠标点击",
            "PointModeRow", hasPoint,
            "EndCoordRow", hasPoint && pointMode != "元素匹配",
            "EndSelectorRow", hasPoint && pointMode == "元素匹配",
            "WheelRow", action == "鼠标滚轮",
            "KeyHoldMsRow", action == "按键点击",
            "MouseBtnRow", action == "鼠标点击" || action == "鼠标拖拽",
            "StorageTypeRow", action == "Storage操作",
            "ToolBehaviorRow", action == "Cookie操作" || action == "Storage操作",
            "JsCodeRow", action == "执行JS" || (isTool && (behavior == "set" || behavior == "setAll")),
            "AttrNameRow", attrLabels.Has(action) && (behavior == "get" || behavior == "set"),
            "SavePathRow", action == "网页截图", "CommandTimeoutRow", !isTab && BrowserActions.UsesTimeout(action),
            "SaveVarRow", !isTab && !BrowserElementInfo.IsRead(action) && !BrowserActions.IsElementClick(action) && action != "修改元素值" && !isInput && (!isTool || action == "执行JS" || BrowserActions.ToolReads(behavior)))
        this._ComboPush("BtnCmdPreview", "Visibility", action == "鼠标拖拽" ? "Visible" : "Collapsed")
        this._ComboPush("BtnCmdPreview", "ToolTip", GetLang("预览目标点"))
        writing := action == "修改元素值"
        kind := !writing ? "text" : IsObject(initialData) ? initialData.WriteKind : this._WriteKind()
        selector := IsObject(initialData) ? initialData.Selector : hasSelector && (writing || elementMatch || this._elementProfile is Map) ? ui.Query("Selector") : ""
        selectorType := IsObject(initialData) ? initialData.SelectorType : hasSelector && (writing || elementMatch || this._elementProfile is Map) ? BrowserActions._Choice(ui.Query("SelectorType"), BrowserGui.SelectorTypes) : "CSS"
        referenceType := elementMatch ? BrowserElementInfo.ReferenceType(selector) : ""
        if (hasSelector && this._HasFeature("selector")) {
            if (referenceType != "") {
                selectorType := referenceType
                this._ComboPush("SelectorType", "SelectedIndex", BrowserActions.ChoiceIndex(selectorType, BrowserGui.SelectorTypes))
            }
            this._ComboPush("SelectorType", "IsEnabled", referenceType == "" ? "True" : "False")
        }
        profile := this._MatchedElementProfile(selector, selectorType)
        if (writing && IsObject(profile) && profile.Get("kind", "") != "") {
            kind := profile["kind"]
            this._ComboPush("ElementWriteKind", "SelectedIndex", kind == "state" ? 1 : kind == "value" ? 2 : 0)
        }
        rows["ElementDescriptionRow"] := hasSelector && (writing || IsObject(profile))
        if (rows["ElementDescriptionRow"])
            this._ComboPush("ElementDescription", "Text", this._ElementDescription(profile, writing ? kind : ""))
        rows["ElementWriteKindRow"] := writing && (!IsObject(profile) || profile.Get("kind", "") == "")
        rows["ElementWriteTextRow"] := writing && kind == "text"
        rows["ElementWriteValueRow"] := writing && kind != "text"
        if (writing) {
            subtype := IsObject(profile) && kind == profile["kind"] ? profile["subtype"] : ""
            labels := Map("toggle", "勾选状态", "switch", "开关状态", "expand", "展开状态", "selection", "选中状态", "index", "选项序号", "ratio", "写入比例")
            this._ComboPush("ElementWriteValueLabel", "Text", GetLang(labels.Get(subtype, kind == "state" ? "写入状态" : "写入值")))
            this._ComboPush("ElementWriteValueLabel", "ToolTip", GetLang(kind == "state" ? "0/1 或 {变量}。" : "下拉填写选项序号，范围填写0～1比例，支持 {变量}。"))
            choiceKind := kind ":" subtype
            if (this._writeChoiceKind != choiceKind) {
                value := IsObject(initialData) ? initialData.Text : ui.Query("ElementWriteValue")
                if (subtype == "expand" && value == "")
                    value := "1"
                this._ComboPush("ElementWriteValue", "ClearItems", "")
                if (kind == "state") {
                    for state in [0, 1]
                        this._ComboPush("ElementWriteValue", subtype == "expand" ? "AddXamlItem" : "AddItem",
                            subtype == "expand" ? CmdEditorForm.StateValueItem(state, state ? "展开" : "折叠") : String(state))
                }
                for reference in GetGuiVarReferences(kind == "state" ? "state" : "scalar")
                    this._ComboPush("ElementWriteValue", "AddItem", reference)
                this._ComboPush("ElementWriteValue", "Text", value)
                this._writeChoiceKind := choiceKind
            }
        }
        this._RefreshBrowserWait(action, initialData, profile)
        for field, name in BrowserPageInfo.Outputs
            rows[name "Row"] := isInfo
        for name, visible in rows
            this._SetRowVis(name, visible)
        keyPoint := isKey && matchMode != "元素匹配"
        this._ComboPush("BtnCmdF1", "Visibility", hasSelector || keyPoint ? "Visible" : "Collapsed")
        this._ComboPush("BtnCmdF1Glyph", "Text", Chr(keyPoint ? 0xECAF : 0xE707))
        this._ComboPush("BtnCmdF1", "ToolTip", keyPoint ? "F1：" GetLang("选取窗口坐标") : GetLang("F1：拾取网页元素"))
        this._ComboPush("BtnCmdTargeter", "Visibility", action == "鼠标滚轮" && matchMode != "元素匹配" ? "Visible" : "Collapsed")
        this._ComboPush("BtnCmdTargeter", "ToolTip", GetLang("选取窗口坐标"))
        if (!hasSelector && !(hasPoint && pointMode == "元素匹配") && this._picking)
            this._FinishPicker()
        field := pageField
        if (isInfo && field == "") {
            hasCdpOutput := IsObject(initialData) ? (initialData.PageIdVar != "" || initialData.PageStateVar != "")
                : (ui.Query("PageIdVar") != "" || ui.Query("PageStateVar") != "")
            field := hasCdpOutput ? "标签页ID" : ""
        } else if (action == "当前标签页")
            field := BrowserActions._Choice(IsObject(initialData) ? initialData.CurrentTabAction
                : ui.Query("CurrentTabAction"), BrowserActions.CurrentTabActions)
        closeMode := action == "关闭标签页" ? BrowserActions._Choice(IsObject(initialData) ? initialData.TabCloseMode
            : ui.Query("TabCloseMode"), BrowserActions.TabCloseModes) : "匹配标签页"
        this._ComboPush("CdpNotice", "Visibility", BrowserActions.RequiresCDP(action, field, isInfo ? source : matchMode, closeMode) ? "Visible" : "Collapsed")
        if (this._HasFeature("open") || this._HasFeature("page"))
            this._ComboPush("UrlLabel", "Text", GetLang(isInfo && BrowserPageInfo.MatchesTitle(source) ? "标题" : "网址"))
        if (this._HasFeature("tool")) {
            if (attrLabels.Has(action))
                this._ComboPush("AttrNameLabel", "Text", attrLabels[action])
            this._ComboPush("JsCodeLabel", "Text", action == "执行JS" ? GetLang("JS 脚本") : GetLang("值"))
            this._ComboPush("JsCodeLabel", "ToolTip", behavior == "setAll" ? GetLang(action == "Cookie操作" ? "填写Cookie的JSON数组，可直接使用读取所有的结果；批量写入，不删除其他Cookie。" : "填写键值JSON对象，值为文本；可直接使用读取所有的结果，未提供的键保留。") : "")
        }
        if (this._HasFeature("input")) {
            if (textLabels.Has(action))
                this._ComboPush("TextLabel", "Text", textLabels[action])
            this._ComboPush("TextLabel", "ToolTip", "")
            this._ComboPush("BtnPickKey", "Visibility", action == "按键输入" || BrowserActions.IsKey(action) ? "Visible" : "Collapsed")
            this._ComboPush("KeyInputRow", "Grid.ColumnSpan", BrowserActions.IsKey(action) || action == "按键输入" ? 1 : 3)
            this._ComboPush("PointModeLabel", "Text", GetLang(action == "鼠标拖拽" ? "终点方式" : "目标点"))
            endLabel := pointMode == "相对移动" ? "偏移值" : pointMode == "绝对移动-屏幕" ? "屏幕坐标" : pointMode == "绝对移动-窗口" ? "窗口坐标" : "终点坐标"
            this._ComboPush("EndCoordLabel", "Text", GetLang(endLabel "X"))
            this._ComboPush("EndCoordYLabel", "Text", GetLang(endLabel "Y"))
            this._ComboPush("EndSelectorLabel", "Text", GetLang(action == "鼠标拖拽" ? "终点元素" : "目标元素"))
            if (hasPoint && pointMode == "元素匹配") {
                endSelector := IsObject(initialData) ? initialData.EndSelector : ui.Query("EndSelector")
                endType := BrowserElementInfo.ReferenceType(endSelector)
                if (endType != "")
                    this._ComboPush("EndSelectorType", "SelectedIndex", BrowserActions.ChoiceIndex(endType, BrowserGui.SelectorTypes))
                this._ComboPush("EndSelectorType", "IsEnabled", endType == "" ? "True" : "False")
            }
            if (isMouseCoord) {
                coordLabel := action == "鼠标拖拽" ? "起点坐标" : keyPoint && this._keyWindowCoords ? "窗口坐标" : "坐标"
                this._ComboPush("CoordLabel", "Text", GetLang(coordLabel "X"))
                this._ComboPush("CoordYLabel", "Text", GetLang(coordLabel "Y"))
                this._ComboPush("CoordLabel", "ToolTip", GetLang(keyPoint && this._keyWindowCoords ? "以浏览器客户区左上角为原点，单位为物理像素。" : "从左到右填写网页视口坐标 X、Y。"))
                this._ComboPush("CoordYLabel", "ToolTip", GetLang(keyPoint && this._keyWindowCoords ? "以浏览器客户区左上角为原点，单位为物理像素。" : "从左到右填写网页视口坐标 X、Y。"))
            }
        }
        if (this._HasFeature("selector"))
            this._ComboPush("SelectorLabel", "Text", GetLang(action == "鼠标拖拽" ? "起点元素" : "网页元素"))
    }

    _WaitField(name, index) => index == 1 ? name : name "_" index

    _UpdateToolFields(action, initialData := "") {
        defaultVar := BrowserActions.ToolResultVar(action)
        if (IsObject(initialData)) {
            if (initialData.SaveVar == "")
                this._ComboPush("SaveVar", "Text", defaultVar)
        } else if (this._toolDefaultVar != defaultVar) {
            current := Trim(this.ui.Query("SaveVar"))
            if (current == "" || current == this._toolDefaultVar)
                this._ComboPush("SaveVar", "Text", defaultVar)
        }
        this._toolDefaultVar := defaultVar
        if (action == "执行JS")
            return ""
        choices := BrowserActions.ToolBehaviors(action)
        if (IsObject(initialData) || this._toolBehaviorAction != action) {
            selected := IsObject(initialData) ? BrowserActions.ToolBehavior(initialData.Text, action)
                : this._toolBehaviorAction == "" ? "get" : this._ReadToolBehavior(this._toolBehaviorAction)
            selected := BrowserActions.ToolBehavior(selected, action)
            this._ComboPush("ToolBehavior", "ClearItems", "")
            for choice in choices
                this._ComboPush("ToolBehavior", "AddItem", BrowserActions.ToolBehaviorLabel(choice))
            this._ComboPush("ToolBehavior", "SelectedIndex", BrowserActions.ChoiceIndex(selected, choices))
            this._toolBehaviorAction := action
            return selected
        }
        return this._ReadToolBehavior(action)
    }

    _ReadToolBehavior(action) {
        choices := BrowserActions.ToolBehaviors(action), index := this.ui.Query("ToolBehavior>SelectedIndex")
        return IsInteger(index) && index >= 0 && index < choices.Length ? choices[index+1] : "get"
    }

    _WaitConditionRow(index, canDelete) {
        row := XAML_Generator("Grid").Margin("0,2")
        row.SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation")
        row.SetProp("xmlns:x", "http://schemas.microsoft.com/winfx/2006/xaml")
        row.Cols("*", 8, "*", 8, "*", 6, 28)
        ; 比较符两侧各让出 20px 给变量框，保留整行宽度与控件间距。
        CmdEditorForm.Combo(row, this._WaitField("WaitLeft", index), true).Margin("0,0,-20,0")
        CmdEditorForm.Combo(row, this._WaitField("WaitOperator", index)).Grid_Column(2).Margin("20,0,20,0")
        CmdEditorForm.Combo(row, this._WaitField("WaitValue", index), true).Grid_Column(4).Margin("-20,0,0,0")
        CmdEditorForm.DangerIconButton(row, "BtnDeleteWaitCondition_" index, 0xE74D, "删除").Grid_Column(6)
            .IsEnabled(canDelete ? "True" : "False")
        return row.ToStringAndRelease()
    }

    _BindWaitConditionEvent(name, event, method, index) {
        if (this.ui.events.Has(name) && this.ui.events[name].Has(event))
            this.ui.events[name][event] := []
        this.ui.OnEvent(name, event, XamlWin.BindCurrent(this, method, index))
    }

    _RebuildWaitConditions(conditions, kind, allowHalf) {
        this._rebuildingWaitConditions := true
        try {
            this._waitConditionCount := conditions.Length
            this._ComboPush("WaitConditions", "ClearItems", "")
            for index, condition in conditions {
                this._ComboPush("WaitConditions", "AddXamlItem", this._WaitConditionRow(index, conditions.Length > 1))
                this._BindWaitConditionEvent(this._WaitField("WaitLeft", index), "SelectionChanged", "OnWaitConditionLeft", index)
                this._BindWaitConditionEvent(this._WaitField("WaitLeft", index), "LostKeyboardFocus", "OnWaitConditionLeft", index)
                this._BindWaitConditionEvent(this._WaitField("WaitOperator", index), "SelectionChanged", "OnWaitConditionOperator", index)
                this._BindWaitConditionEvent("BtnDeleteWaitCondition_" index, "Click", "OnDeleteWaitCondition", index)
            }
            this._FillConditionOptions(kind, allowHalf, conditions)
        } finally {
            this._rebuildingWaitConditions := false
        }
    }

    _ReadWaitConditions() {
        conditions := []
        loop this._waitConditionCount {
            index := A_Index
            left := this._WaitLeftValue(index)
            operator := GetLangKey(this.ui.Query(this._WaitField("WaitOperator", index)))
            value := this.ui.Query(this._WaitField("WaitValue", index))
            conditions.Push([operator, value, left])
        }
        return conditions
    }

    OnAddWaitCondition(*) {
        conditions := this._ReadWaitConditions()
        conditions.Push(["等于", "", "{运行时元素值}"])
        this._RebuildWaitConditions(conditions, this._conditionKind, this._conditionAllowsHalf)
        this.ui.Update("WaitConditionScroll", "ScrollToEnd", "")
    }

    OnDeleteWaitCondition(index, *) {
        if (this._waitConditionCount <= 1)
            return
        conditions := this._ReadWaitConditions()
        conditions.RemoveAt(index)
        this._RebuildWaitConditions(conditions, this._conditionKind, this._conditionAllowsHalf)
    }

    _WaitLeftValue(index) {
        left := this.ui.Query(this._WaitField("WaitLeft", index))
        runtime := GetLang("运行时元素值")
        return left == runtime || left == "❖" runtime || left == "{" runtime "}" || left == "{❖" runtime "}"
            ? "{运行时元素值}" : left
    }

    OnWaitConditionLeft(index, *) {
        if (this._batching || this._rebuildingWaitConditions || index > this._waitConditionCount || index > this._waitLeftKinds.Length)
            return
        left := this._WaitLeftValue(index)
        signature := WindowControl.IsRuntimeControlValue(left) ? "control" : "variable"
        if (this._waitLeftKinds[index] == signature)
            return
        this._FillConditionOptions(this._conditionKind, this._conditionAllowsHalf, this._ReadWaitConditions())
    }

    OnWaitConditionOperator(index, *) {
        if (!this._batching && !this._rebuildingWaitConditions && index <= this._waitConditionCount)
            this._RefreshWaitConditionValue(index)
    }

    _RefreshWaitConditionValue(index) {
        operator := GetLangKey(this.ui.Query(this._WaitField("WaitOperator", index)))
        this._SetWaitConditionValueVisibility(index, operator)
        if (index <= this._waitLeftKinds.Length && this._waitLeftKinds[index] == "variable") {
            field := this._WaitField("WaitValue", index)
            value := this.ui.Query(field)
            updates := [{ControlName: field, PropertyName: "ClearItems", Value: ""}]
            for reference in GuiWaitValueReferences(false, "", operator)
                updates.Push(CmdEditorForm.ComboItemUpdate(field, reference))
            updates.Push({ControlName: field, PropertyName: "Text", Value: value})
            this.ui.BatchUpdate(updates)
        }
    }

    _SetWaitConditionValueVisibility(index, operator) {
        needsValue := operator != "为空" && operator != "不为空"
        this._ComboPush(this._WaitField("WaitValue", index), "Visibility", needsValue ? "Visible" : "Collapsed")
    }

    _FillConditionOptions(kind, allowHalf, conditions) {
        this._conditionKind := kind, this._conditionOperatorsKind := kind "|" allowHalf
        this._conditionAllowsHalf := allowHalf
        this._waitLeftKinds := []
        for index, condition in conditions {
            left := condition.Length >= 3 ? condition[3] : "{运行时元素值}"
            current := WindowControl.IsRuntimeControlValue(left)
            this._waitLeftKinds.Push(current ? "control" : "variable")
            operators := WindowControl.WaitConditionOperators(kind, left)
            leftField := this._WaitField("WaitLeft", index)
            this._ComboPush(leftField, "ClearItems", "")
            for reference in GetGuiVarReferences()
                this._ComboPush(leftField, "AddItem", reference)
            this._ComboPush(leftField, "AddItem", "{" GetLang("运行时元素值") "}")
            this._ComboPush(leftField, "Text", current ? "{" GetLang("运行时元素值") "}" : left)
            operatorField := this._WaitField("WaitOperator", index)
            valueField := this._WaitField("WaitValue", index)
            this._ComboPush(operatorField, "ClearItems", "")
            for choice in operators
                this._ComboPush(operatorField, "AddItem", GetLang(choice))
            operatorIndex := WindowControl.ChoiceIndex("等于", operators)
            for choiceIndex, choice in operators {
                if (choice == GetLangKey(condition[1])) {
                    operatorIndex := choiceIndex - 1
                    break
                }
            }
            this._ComboPush(operatorField, "SelectedIndex", operatorIndex)
            this._ComboPush(valueField, "ClearItems", "")
            if (current && kind == "state") {
                for state in ["0", "1"]
                    this._ComboPush(valueField, "AddItem", state)
                if (allowHalf)
                    this._ComboPush(valueField, "AddItem", "0.5")
            }
            for reference in GuiWaitValueReferences(current, kind, operators[operatorIndex + 1])
                this._ComboPush(valueField, "AddItem", reference)
            this._ComboPush(valueField, "IsReadOnly", current && kind == "state" ? "True" : "False")
            this._ComboPush(valueField, "Text", condition[2])
            this._SetWaitConditionValueVisibility(index, operators[operatorIndex + 1])
        }
    }

    _RefreshBrowserWait(action, initialData, profile) {
        if (!this._HasFeature("wait"))
            return
        ui := this.ui
        if (!IsObject(ui))
            return
        waitType := action != "等待条件" ? "" : IsObject(initialData) ? initialData.WaitType : GetLangKey(ui.Query("WaitType"))
        if (this.ui != ui)
            return
        visible := action == "等待条件" && (waitType == "值满足条件" || waitType == "值不满足条件")
        this._ComboPush("WaitLogicRow", "Visibility", visible ? "Visible" : "Collapsed")
        this._ComboPush("WaitConditionPanel", "Visibility", visible ? "Visible" : "Collapsed")
        if (!visible || this._rebuildingWaitConditions)
            return
        kind := IsObject(initialData) ? initialData.WaitValueKind : this._conditionKind
        if (profile is Map)
            kind := BrowserWait.ValueKind(profile)
        if (this._conditionOperatorsKind != kind "|1")
            this._FillConditionOptions(kind, true, IsObject(initialData) ? initialData.WaitConditions : this._ReadWaitConditions())
    }

    _ValidateWaitCondition(kind, value) {
        if (kind != "text" && !TimeoutPolicy.IsVariable(value)) {
            if (!IsNumber(value))
                throw Error(GetLang("条件值必须为数字。"))
            if (kind == "state" && value != 0 && value != 1
                && !(this._conditionAllowsHalf && value == 0.5))
                throw Error(GetLang("状态条件值无效。"))
            if (kind == "ratio" && (value < 0 || value > 1))
                throw Error(GetLang("比例条件值应为 0～1。"))
            if (kind == "index" && (!IsInteger(value) || value < 0))
                throw Error(GetLang("序号条件值应为非负整数。"))
        }
    }

    OnSelectorDetails(*) {
        selector := this.ui.Query("Selector")
        if (RegExMatch(Trim(selector), "^\{([^{}\r\n]+)\}$", &reference)) {
            if (!TryGetVarValue(&value, reference[1], false, Map(), false)) {
                RmtDialog.Info(GetLang("元素变量尚未赋值：") reference[1], GetLang("选择器详情"), this.Hwnd())
                return
            }
            selector := String(value)
        }
        RmtDialog.Info(Trim(selector) != "" ? selector : GetLang("未拾取元素"), GetLang("选择器详情"), this.Hwnd())
    }

    OnPickSelector(*) => this._StartPicker(this.ui.Query("SelectorRow>Visibility") == "Visible" ? "Selector" : "EndSelector")
    OnPickEndSelector(*) => this._StartPicker("EndSelector")
    _StartPicker(field) {
        this._pickerField := field
        if (IsObject(this.ui) && (this._picking || this.ui.Query(field == "EndSelector" ? "EndSelectorRow>Visibility" : "SelectorRow>Visibility") == "Visible"))
            SetTimer(this._PickSelector.Bind(this, this.ui), -1)
    }

    _HasPickerBrowser() {
        for cls in ["Chrome_WidgetWin_1", "MozillaWindowClass"]
            for hwnd in WinGetList("ahk_class " cls)
                if (BrowserPageInfo.IsBrowser(hwnd) && IsObject(BrowserUtil.ManagedSessionForWindow(hwnd)))
                    return true
        return false
    }

    _PickerSourceWindow() {
        ; 按窗口前后顺序选择最近使用的浏览器，读取其当前标签页。
        for cls in ["Chrome_WidgetWin_1", "MozillaWindowClass"]
            for hwnd in WinGetList("ahk_class " cls)
                if (BrowserPageInfo.IsBrowser(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd))
                    return hwnd
        return 0
    }

    _EnsurePickerBrowser() {
        if (this._HasPickerBrowser())
            return true
        sourceWindow := this._PickerSourceWindow()
        prompt := sourceWindow ? "只能拾取CDP / BiDi窗口元素`n当前标签页用打开受控浏览器窗口"
            : "只能拾取CDP / BiDi窗口元素，打开受控浏览器窗口"
        if (!RmtDialog.Confirm(GetLang(prompt), GetLang("拾取网页元素"), this.Hwnd()))
            return false
        url := sourceWindow ? BrowserPageInfo.ReadWindow(sourceWindow).url : "about:blank"
        browserType := sourceWindow ? "自定义路径" : "默认浏览器"
        browserPath := sourceWindow ? WinGetProcessPath(sourceWindow) : ""
        BrowserUtil.OpenUrl(url, browserType, browserPath, false, 0, "", 9222, 10000, true, true)
        return true
    }

    _PickSelector(ui) {
        if (this.ui != ui || (!this._picking && ui.Query("SelectorRow>Visibility") != "Visible"))
            return
        if (this._picking) {
            this._FinishPicker()
            return
        }
        if (MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        this._picking := true
        try {
            if (!this._EnsurePickerBrowser() || this.ui != ui || !this._picking)
                return
            this._pickerSelectorType := BrowserActions._Choice(ui.Query(this._pickerField == "EndSelector" ? "EndSelectorType" : "SelectorType"), BrowserGui.SelectorTypes)
            this._pickerKeys := WinHotkey.Register(["Enter", "Escape"], this._PickerKey.Bind(this, ui))
            if (this._pickerKeys.Length != 2)
                throw Error(GetLang("无法注册拾取确认热键。"))
            this._pickerWindow := 0
            this._pickerTab := ""
            this._pickerLastProbe := 0
            WinHide("ahk_id " this.Hwnd())
            this._pickerHidden := true
            SetSystemCursor("CROSS")
            CursorOutputTip.Show("", 0x7FFFFFFF, false, false, true, "移动鼠标拾取元素")
            this._pickTimer := this._PollPicker.Bind(this, ui)
            SetTimer(this._pickTimer, 100)
            ui.Update("BtnPickSelector", "Content", Chr(0xE711))
            ui.Update("BtnPickSelector", "ToolTip", GetLang("F1：取消拾取"))
            ui.Update("BtnCmdF1", "ToolTip", GetLang("F1：取消拾取"))
        } catch as e {
            this._FinishPicker()
            if (this.ui == ui)
                RmtDialog.Info(GetLang(e.Message), GetLang("拾取网页元素"), this.Hwnd())
        } finally {
            if (!this.HasOwnProp("_pickTimer") && this._picking)
                this._FinishPicker()
        }
    }

    _PickerKey(ui, key, *) {
        Critical("On")
        if (!this._picking || this.ui != ui)
            return
        if (key == "Escape") {
            this._FinishPicker()
            return
        }
        failure := ""
        try {
            if (!this._UpdatePickerTarget(true))
                throw Error(GetLang("非CDP窗口无法拾取元素"))
            result := BrowserUtil.Evaluate("window." this._pickerToken "?.confirm() ?? ''")
            if (SubStr(result, 1, 7) != "picked:")
                throw Error(GetLang("请将鼠标移到可拾取的网页元素上。"))
            selector := SubStr(result, 8)
            if (this._pickerField == "Selector") {
                this._elementProfile := ""
                try this._elementProfile := BrowserElementValue.Describe(selector, this._pickerSelectorType)
            }
            ui.Update(this._pickerField == "EndSelector" ? "EndSelectorType" : "SelectorType", "SelectedIndex", BrowserActions.ChoiceIndex(this._pickerSelectorType, BrowserGui.SelectorTypes))
            ui.Update(this._pickerField, "Text", selector)
            this.OnFieldsChanged()
        } catch as e {
            failure := e.Message
        } finally {
            this._FinishPicker()
        }
        Critical("Off")
        if (failure != "" && this.ui == ui)
            RmtDialog.Info(failure, GetLang("拾取网页元素"), this.Hwnd())
    }

    _PickerMouseWindow() {
        CoordMode("Mouse", "Screen")
        MouseGetPos(, , &hwnd)
        return hwnd ? DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr") : 0
    }

    _UpdatePickerTarget(force := false) {
        hwnd := this._PickerMouseWindow()
        session := hwnd && BrowserPageInfo.IsBrowser(hwnd) ? BrowserUtil.ManagedSessionForWindow(hwnd) : ""
        if (!IsObject(session)) {
            this._StopPickerPage()
            this._pickerWindow := 0
            return false
        }
        if (!force && hwnd == this._pickerWindow && A_TickCount - this._pickerLastProbe < 400)
            return true
        if (hwnd != this._pickerWindow)
            this._StopPickerPage()
        info := BrowserPageInfo.Snapshot(hwnd)
        tab := BrowserPageInfo.TargetId(info, session["port"])
        this._pickerLastProbe := A_TickCount
        if (hwnd == this._pickerWindow && tab == this._pickerTab && this.HasOwnProp("_pickerToken"))
            return true
        this._StopPickerPage()
        BrowserUtil.SwitchTab(tab)
        this._pickerWindow := hwnd
        this._pickerTab := tab
        this._pickerToken := "__rmtPick_" DllCall("GetCurrentProcessId", "UInt") "_" A_TickCount
        action := this._Action(this.ui)
        preferControl := action == "点击" || action == "输入" || action == "清空"
            || action == "选择下拉" || action == "勾选"
        BrowserUtil.StartElementPicker(this._pickerToken, this._pickerSelectorType, preferControl)
        return true
    }

    _StopPickerPage() {
        if (this.HasOwnProp("_pickerToken")) {
            try BrowserUtil.Evaluate("window." this._pickerToken "?.stop()")
            this.DeleteProp("_pickerToken")
        }
    }

    ShowCDPHelp(*) {
        text := GetLang("CDP（Chrome / Edge）与 WebDriver BiDi（Firefox）是浏览器调试协议，RMT 通过它们读取标签页ID、定位网页元素、执行 JavaScript 等。")
            . "`n`n" GetLang("该指令仅对通过「浏览器指令 → 网页 → 打开网址」勾选「调试协议（CDP / BiDi）」后打开的窗口网页有效。")
            . "`n`n" GetLang("未勾选调试协议时按普通浏览器方式打开，不能用于需要调试协议的操作。")
        RmtDialog.Info(text, GetLang("CDP / BiDi 说明"), this.Hwnd())
    }

    _PollPicker(ui) {
        Critical("On")
        if (this.ui != ui || !this._picking)
            return
        try {
            if (!this._UpdatePickerTarget())
                return
            state := BrowserUtil.Evaluate("window." this._pickerToken "?.result ?? 'missing'")
            if (state == "missing") {
                this._StopPickerPage()
                this._pickerWindow := 0
            } else if (state != "pending")
                this._FinishPicker()
        } catch as e {
            ; 浏览器切页、加载时重新注入，保留全局确认和取消热键。
            try RMTLogDiag("浏览器", "轮询取点状态失败: " e.Message)
            this._StopPickerPage()
            this._pickerWindow := 0
        }
    }

    _OpenKeyPicker(*) {
        if (!IsObject(this.ui))
            return
        picker := BrowserKeyPickerGui()
        text := this.ui.Query("Text")
        keyArr := BrowserInput.ParseKeys(text)
        picker.OwnerHwnd := this.Hwnd()
        id := this.ui.id
        picker.SureBtnAction := (keys) => (IsObject(this.ui) && this.ui.id == id && this._AcceptPickedKeys(keys))
        this._keyPicker := picker
        picker.ShowGui(keyArr)
    }

    _AcceptPickedKeys(keyArr) {
        if (!IsObject(this.ui))
            return
        keys := ""
        for key in keyArr
            keys .= (keys == "" ? "" : "⎖") key
        this.ui.Update("Text", "Text", BrowserInput.DisplayKeys(keys))
    }

    _FinishPicker() {
        if (this.HasOwnProp("_pickTimer")) {
            SetTimer(this._pickTimer, 0)
            this.DeleteProp("_pickTimer")
        }
        if (this.HasOwnProp("_pickerKeys")) {
            WinHotkey.UnregisterAll(this._pickerKeys)
            this.DeleteProp("_pickerKeys")
        }
        if (this.HasOwnProp("_pickerHidden") && this._pickerHidden) {
            this._pickerHidden := false
            CursorOutputTip.Show("")
            SetSystemCursor()
            if (IsObject(this.ui)) {
                wasDetectingHidden := A_DetectHiddenWindows
                DetectHiddenWindows(true)
                try WinShow("ahk_id " this.Hwnd())
                finally DetectHiddenWindows(wasDetectingHidden)
                try WinActivate("ahk_id " this.Hwnd())
            }
        }
        ; 浏览器可能响应较慢，先恢复窗口和指针再清除页面标记。
        this._StopPickerPage()
        this._picking := false
        if (IsObject(this.ui)) {
            this.ui.Update("BtnPickSelector", "Content", Chr(0xE707))
            this.ui.Update("BtnPickSelector", "ToolTip", GetLang("F1：拾取网页元素"))
            this.ui.Update("BtnCmdF1", "ToolTip", GetLang("F1：拾取网页元素"))
        }
    }

    OnWindowClosing(state, ctrl, event) {
        this._CancelWheelPick()
        MouseMovePreview.Clear(this.ui)
        this._UnregisterPlayHotkeys()
        if (this._picking)
            this._FinishPicker()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        this.ui := ""
        this._closed := true
    }

    _CloseWindow() {
        this._CancelWheelPick()
        MouseMovePreview.Clear(this.ui)
        this._UnregisterPlayHotkeys()
        if (this._picking)
            this._FinishPicker()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
        }
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this._closed := true
    }

    Init(cmd) {
        parts := cmd != "" ? StrSplit(cmd, "_") : []
        this.SerialStr := parts.Length ? parts[1] : AllocateCommandSerial("浏览器")
        this.Data := GetMacroCMDData(this.SerialStr).Clone()
        this._ComboPush("Remark", "Text", parts.Length >= 2 ? parts[2] : "")

        if (this._HasFeature("wait")) {
            this._ComboPush("WaitType", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.WaitType, BrowserGui.WaitTypes))
            this._ComboPush("WaitLogic", "SelectedIndex", this.Data.WaitLogic == "或" ? 1 : 0)
            this._RebuildWaitConditions(this.Data.WaitConditions, this.Data.WaitValueKind, true)
        }
        this._elementProfile := ""
        if (this.Data.ElementProfile != "")
            try this._elementProfile := JSON.parse(this.Data.ElementProfile)
        actionType := BrowserActions.Action(this.Data.ActionType)
        if (this._HasFeature("input"))
            this._ComboPush("KeyHoldMs", "Text", String(this.Data.KeyHoldMs))
        if (actionType == "按键输入")
            this.Data.ActionType := actionType := "按键点击"
        if (actionType == "鼠标点击") {
            this.Data.ActionType := actionType := "鼠标拖拽"
            this.Data.EndX := this.Data.CoordX, this.Data.EndY := this.Data.CoordY
        }
        if (BrowserActions.IsInput(actionType) && !this.Data.InputMatch) {
            this.Data.TabMatchMode := Trim(this.Data.TargetRef) == "" ? "当前标签页" : "标签页ID"
            if (actionType == "鼠标移动")
                this.Data.EndX := this.Data.CoordX, this.Data.EndY := this.Data.CoordY
            if (actionType == "鼠标滚轮")
                this.Data.WheelX := this.Data.CoordX, this.Data.WheelY := this.Data.CoordY
        }
        if (this.Data.PointMode == "绝对移动" && actionType != "鼠标移动" && actionType != "鼠标拖拽")
            this.Data.PointMode := "相对移动"
        this._pointModes := BrowserActions.PointModes.Clone()
        if (this.Data.PointMode == "绝对移动")
            this._pointModes.Push("绝对移动")
        if (this._HasFeature("input")) {
            this._ComboPush("PointMode", "ClearItems", "")
            for pointMode in this._pointModes
                this._ComboPush("PointMode", "AddItem", GetLang(pointMode))
            this._ComboPush("PointMode", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.PointMode, this._pointModes))
            this._ComboPush("EndSelectorType", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.EndSelectorType, BrowserGui.SelectorTypes))
            for axis in ["X", "Y"] {
                for reference in GetGuiVarReferences(StrLower(axis)) {
                    this._ComboPush("End" axis, "AddItem", reference)
                    this._ComboPush("WheelPos" axis, "AddItem", reference)
                }
                for reference in GetGuiVarReferences("scalar")
                    this._ComboPush("Wheel" axis, "AddItem", reference)
            }
            this._ComboPush("WheelPosX", "Text", String(this.Data.CoordX))
            this._ComboPush("WheelPosY", "Text", String(this.Data.CoordY))
            for name in ["EndX", "EndY", "EndSelector", "WheelX", "WheelY"]
                this._ComboPush(name, "Text", String(this.Data.%name%))
        }
        if (BrowserActions.IsElementClick(actionType) || actionType == "悬停" || actionType == "滚动至元素") {
            this.Data.ClickType := actionType == "悬停" ? "悬停" : actionType == "滚动至元素" ? "滚动到目标" : BrowserActions.ClickType(this.Data)
            this.Data.ActionType := actionType := "点击"
        }
        if (actionType == "输入" || actionType == "清空" || actionType == "选择下拉" || actionType == "勾选") {
            this.Data.WriteKind := actionType == "勾选" ? "state" : actionType == "选择下拉" ? "value" : "text"
            this.Data.Text := actionType == "清空" ? "" : actionType == "勾选" ? String(this.Data.Checked ? 1 : 0) : this.Data.Text
            this.Data.LegacyWriteAction := actionType == "选择下拉" ? "选择下拉" : actionType == "输入" && !this.Data.ClearBefore ? "追加文本" : ""
            this.Data.ActionType := actionType := "修改元素值"
        }
        if (this._HasFeature("elementWrite")) {
            this._ComboPush("ElementWriteKind", "SelectedIndex", this.Data.WriteKind == "state" ? 1 : this.Data.WriteKind == "value" ? 2 : 0)
            this._ComboPush("ElementWriteText", "Text", String(this.Data.Text))
            this._ComboPush("ElementWriteValue", "Text", String(this.Data.Text))
        }
        if (this._HasFeature("elementClick")) {
            this._ComboPush("ClickType", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.ClickType, WindowControl.InteractionTypes))
            this._ComboPush("ClickHoldMs", "Text", String(this.Data.ClickHoldMs))
        }
        this._browserNames := BrowserActions.BrowserTypes.Clone()
        this._browserNames.Pop() ; 自定义路径保留在列表末尾。
        seen := Map()
        for name in this._browserNames
            seen[name] := true
        if (this._HasFeature("open")) {
            for browser in BrowserUtil.GetInstalledBrowsers() {
                if (!seen.Has(browser.name))
                    this._browserNames.Push(browser.name)
                seen[browser.name] := true
            }
        }
        browserType := BrowserActions.BrowserType(this.Data.BrowserType)
        if (parts.Length && browserType != "" && browserType != "自定义路径" && !seen.Has(browserType))
            this._browserNames.Push(browserType)
        this._browserNames.Push("自定义路径")
        if (this._HasFeature("open")) {
            for name in this._browserNames
                this._ComboPush("BrowserType", "AddItem", GetLang(name))
        }

        for varName in GetGuiVarArr() {
            if (varName != "") {
                this._ComboPush("SaveVar", "AddItem", varName)
                if (this._HasFeature("page")) {
                    for field, name in BrowserPageInfo.Outputs
                        this._ComboPush(name, "AddItem", varName)
                }
                kind := GetCustomVariableKind(varName)
                isText := GuiVariableMatches(kind, ["customText"])
                if (this._HasFeature("tab") && (isText || kind == "tabId" || kind == "number"))
                    this._ComboPush("TargetRef", "AddItem", "{" varName "}")
                if (isText && this._HasFeature("tool"))
                    this._ComboPush("AttrName", "AddItem", "{" varName "}")
                if (isText && (this._HasFeature("open") || this._HasFeature("page")))
                    this._ComboPush("Url", "AddItem", "{" varName "}")
                if (isText || kind == "element") {
                    if (this._HasFeature("selector"))
                        this._ComboPush("Selector", "AddItem", "{" varName "}")
                    if (this._HasFeature("input"))
                        this._ComboPush("EndSelector", "AddItem", "{" varName "}")
                }
            }
        }
        if (this._HasFeature("open") || this._HasFeature("page"))
            this._ComboPush("Url", "Text", String(this.Data.Url))
        if (this._HasFeature("tab"))
            this._ComboPush("TargetRef", "Text", String(this.Data.TargetRef))
        if (this._HasFeature("selector"))
            this._ComboPush("Selector", "Text", String(this.Data.Selector))
        if (this._HasFeature("tool")) {
            this._ComboPush("JsCode", "Text", String(this.Data.JsCode))
            this._ComboPush("AttrName", "Text", String(this.Data.AttrName))
        }
        if (this._HasFeature("open"))
            this._ComboPush("BrowserPath", "Text", String(this.Data.BrowserPath))
        if (this._HasFeature("input")) {
            this._ComboPush("CoordX", "Text", String(this.Data.CoordX))
            this._ComboPush("CoordY", "Text", String(this.Data.CoordY))
        }
        this._ComboPush("SaveVar", "Text", GetLang(this.Data.SaveVar))
        if (BrowserActions.IsPageTool(actionType) && !this.Data.PageToolMatch && Trim(this.Data.TargetRef) == "")
            this.Data.TabMatchMode := "当前标签页"
        if (this._HasFeature("tab")) {
            this._FillTabMatchModes(actionType, this.Data.TabMatchMode)
            this._ComboPush("TabCloseMode", "SelectedIndex", BrowserActions.ChoiceIndex(BrowserActions.TabCloseMode(this.Data.TabCloseMode), BrowserActions.TabCloseModes))
            this._ComboPush("CurrentTabAction", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.CurrentTabAction, BrowserActions.CurrentTabActions))
        }
        if (this._HasFeature("page")) {
            for field, name in BrowserPageInfo.Outputs
                this._ComboPush(name, "Text", this.Data.%name%)
            this._ComboPush("PageSource", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.PageSource, BrowserPageInfo.Sources))
        }
        if (this._HasFeature("elementRead")) {
            for action in ["元素信息", "元素位置/宽高"]
                for label, name in BrowserElementInfo.Outputs(action)
                    this._ComboPush(name, "Text", this.Data.%name%)
        }
        if (this._HasFeature("tool") && actionType == "网页截图")
            this._ComboPush("SavePath", "Text", String(this.Data.Text))
        else if (this._HasFeature("input"))
            this._ComboPush("Text", "Text", BrowserActions.IsKey(actionType) ? BrowserInput.DisplayKeys(this.Data.Text) : String(this.Data.Text))
        if (this._HasFeature("elementWrite")) {
            this._ComboPush("ClearBefore", "IsChecked", this.Data.ClearBefore ? "True" : "False")
            this._ComboPush("Checked", "IsChecked", this.Data.Checked ? "True" : "False")
        }
        if (this._HasFeature("open")) {
            this._ComboPush("UseDebugProtocol", "IsChecked", (!this.Data.HasProp("UseDebugProtocol") || this.Data.UseDebugProtocol) ? "True" : "False")
            this._ComboPush("PersistProfile", "IsChecked", (this.Data.HasProp("PersistProfile") && this.Data.PersistProfile) ? "True" : "False")
            this._ComboPush("OpenMode", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.OpenMode, BrowserActions.OpenModes))
        }
        if (this._HasFeature("tool"))
            this._ComboPush("FullPage", "IsChecked", this.Data.FullPage ? "True" : "False")

        actionFound := false
        for groupIndex, group in BrowserActions.Groups {
            actions := group.actions
            if (group.name == "等待条件" && (actionType == "等待元素" || actionType == "等待文字" || actionType == "等待加载")) {
                actions := group.actions.Clone()
                actions.Push(actionType)
            }
            ; 仅编辑旧移动指令时保留该项，新建及切换类别不再提供。
            if (group.name == "键鼠模拟" && actionType == "鼠标移动") {
                actions := group.actions.Clone()
                actions.InsertAt(1, "鼠标移动")
            }
            if (group.name == "页面工具" && actionType == "网页截图") {
                actions := group.actions.Clone()
                actions.InsertAt(1, "网页截图")
            }
            for actionIndex, action in actions {
                if (action == actionType) {
                    actionFound := true
                    this._activeActionGroup := groupIndex - 1
                    this._activeActions := actions
                    this._ComboPush("ActionGroup", "SelectedIndex", groupIndex - 1)
                    this._ComboPush("ActionType", "ClearItems", "")
                    for name in actions
                        this._ComboPush("ActionType", "AddItem", this._ActionLabel(name))
                    this._ComboPush("ActionType", "SelectedIndex", actionIndex - 1)
                    break 2
                }
            }
        }
        if (!actionFound)
            throw ValueError(GetLang("不支持的浏览器操作：") actionType)
        if (this._HasFeature("selector"))
            this._ComboPush("SelectorType", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.SelectorType, BrowserGui.SelectorTypes))
        if (this._HasFeature("wait")) {
            this._ComboPush("Condition", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.Condition, BrowserGui.Conditions))
            this._ComboPush("LoadState", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.LoadState, BrowserGui.LoadStates))
        }
        if (this._HasFeature("open"))
            this._ComboPush("BrowserType", "SelectedIndex", BrowserActions.ChoiceIndex(browserType, this._browserNames))
        if (this._HasFeature("input"))
            this._ComboPush("MouseBtn", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.MouseBtn, BrowserGui.MouseButtons))
        if (this._HasFeature("tool"))
            this._ComboPush("StorageType", "SelectedIndex", BrowserActions.ChoiceIndex(this.Data.StorageType, BrowserGui.StorageTypes))
        CommandTimeoutFields.Init(this.ui, this.Data.TimeoutMs, this.Data.TimeoutAction, this.Data.TimeoutStatusVar)
        this._UpdateFieldVisibilities(actionType, browserType, this.Data.PageSource,
            this.Data.PageIdVar != "" || this.Data.PageStateVar != "" ? "标签页ID" : "", this.Data)
    }

    _ReadData() {
        ; 按需建面板后缺控件；以已存 Data 为底，只覆盖当前 feature 对应字段。
        data := this.Data.Clone()
        data.ActionType := this._Action(this.ui)
        names := ["SaveVar"]
        if (this._HasFeature("open"))
            names.Push("BrowserType", "BrowserPath", "OpenMode", "UseDebugProtocol", "PersistProfile")
        if (this._HasFeature("open") || this._HasFeature("page"))
            names.Push("Url")
        if (this._HasFeature("page"))
            names.Push("PageSource", "PageIdVar", "PageUrlVar", "PageTitleVar", "PageStateVar")
        if (this._HasFeature("tab"))
            names.Push("TargetRef", "TabMatchMode", "TabMatchValue", "CurrentTabAction", "TabCloseMode")
        if (this._HasFeature("selector"))
            names.Push("SelectorType", "Selector")
        if (this._HasFeature("wait"))
            names.Push("Condition", "LoadState", "WaitType", "WaitLogic")
        if (this._HasFeature("elementClick"))
            names.Push("ClickType", "ClickHoldMs")
        if (this._HasFeature("elementWrite"))
            names.Push("ClearBefore", "Checked", "ElementWriteText", "ElementWriteValue", "ElementWriteKind")
        if (this._HasFeature("input")) {
            names.Push("CoordX", "CoordY", "MouseBtn", "PointMode", "EndX", "EndY", "EndSelector", "EndSelectorType", "WheelPosX", "WheelPosY", "WheelX", "WheelY", "KeyHoldMs")
            if (BrowserActions.IsKey(data.ActionType))
                names.Push("Text")
        }
        if (this._HasFeature("tool"))
            names.Push("JsCode", "AttrName", "SavePath", "FullPage", "StorageType")
        state := this.ui.Query(names*)
        if (this._HasFeature("wait")) {
            data.WaitType := BrowserActions._Choice(state["WaitType"], BrowserGui.WaitTypes)
            data.WaitLogic := GetLangKey(state["WaitLogic"])
            data.WaitValueKind := this._conditionKind
            data.WaitConditions := this._ReadWaitConditions()
            data.Condition := BrowserActions._Choice(state["Condition"], BrowserGui.Conditions)
            data.LoadState := BrowserActions._Choice(state["LoadState"], BrowserGui.LoadStates)
        }
        if (this._HasFeature("elementClick")) {
            data.ClickType := BrowserActions._Choice(state["ClickType"], WindowControl.InteractionTypes)
            data.ClickHoldMs := Trim(state["ClickHoldMs"])
        }
        if (this._HasFeature("elementRead")) {
            for action in ["元素信息", "元素位置/宽高"]
                for label, name in BrowserElementInfo.Outputs(action)
                    data.%name% := data.ActionType == action ? GetVarName(Trim(this.ui.Query(name))) : ""
        } else if (!BrowserElementInfo.IsRead(data.ActionType)) {
            for action in ["元素信息", "元素位置/宽高"]
                for label, name in BrowserElementInfo.Outputs(action)
                    data.%name% := ""
        }
        if (this._HasFeature("tab")) {
            data.CurrentTabAction := BrowserActions._Choice(state["CurrentTabAction"], BrowserActions.CurrentTabActions)
            data.TabMatchMode := BrowserActions.MatchesTab(data.ActionType)
                ? BrowserActions._Choice(state["TabMatchMode"], BrowserActions.MatchModes(data.ActionType)) : BrowserActions.TabMatchModes[1]
            data.TabCloseMode := BrowserActions._Choice(state["TabCloseMode"], BrowserActions.TabCloseModes)
            data.TargetRef := state["TargetRef"]
            if (BrowserActions.MatchesTab(data.ActionType))
                data.TargetRef := Trim(state["TabMatchValue"])
        } else if (!BrowserActions.MatchesTab(data.ActionType))
            data.TabMatchMode := BrowserActions.TabMatchModes[1]
        if (this._HasFeature("open")) {
            data.OpenMode := BrowserActions._Choice(state["OpenMode"], BrowserActions.OpenModes)
            data.UseDebugProtocol := state["UseDebugProtocol"] == "True"
            data.PersistProfile := state["PersistProfile"] == "True"
            data.BrowserType := BrowserActions._Choice(state["BrowserType"], this._browserNames)
            data.BrowserPath := state["BrowserPath"]
        }
        if (this._HasFeature("page")) {
            data.PageSource := BrowserActions._Choice(state["PageSource"], BrowserPageInfo.Sources)
            for field, name in BrowserPageInfo.Outputs
                data.%name% := data.ActionType == "标签页信息" ? GetVarName(Trim(state[name])) : ""
        } else if (data.ActionType != "标签页信息") {
            for field, name in BrowserPageInfo.Outputs
                data.%name% := ""
        }
        if (this._HasFeature("open") || this._HasFeature("page"))
            data.Url := state["Url"]
        if (this._HasFeature("selector")) {
            data.SelectorType := BrowserActions._Choice(state["SelectorType"], BrowserGui.SelectorTypes)
            data.Selector := state["Selector"]
        }
        isTab := BrowserActions.IsTabAction(data.ActionType)
        if (isTab || !BrowserActions.UsesTimeout(data.ActionType)) {
            ; 不读取隐藏的超时参数，避免切换操作后沿用变量超时或重试设置。
            data.TimeoutMs := TimeoutPolicy.DefaultMs
            data.TimeoutAction := isTab ? TimeoutPolicy.DefaultAction : "停止"
            data.TimeoutStatusVar := ""
        } else if (BrowserActions.UsesTimeout(data.ActionType))
            CommandTimeoutFields.Read(this.ui, data)
        if (BrowserElementInfo.IsRead(data.ActionType) || BrowserActions.IsElementClick(data.ActionType) || data.ActionType == "修改元素值" || data.ActionType == "等待条件")
            data.TargetRef := ""
        profile := this._MatchedElementProfile(data.Selector, data.SelectorType)
        data.ElementProfile := IsObject(profile) ? JSON.stringify(profile, 0) : ""
        if (this._HasFeature("tool")) {
            data.JsCode := state["JsCode"]
            data.AttrName := state["AttrName"]
            data.StorageType := BrowserActions._Choice(state["StorageType"], BrowserGui.StorageTypes)
            data.FullPage := state["FullPage"] == "True"
            if (data.ActionType == "网页截图")
                data.Text := state["SavePath"]
            else if (data.ActionType == "Cookie操作" || data.ActionType == "Storage操作")
                data.Text := this._ReadToolBehavior(data.ActionType)
        }
        data.PageToolMatch := BrowserActions.IsPageTool(data.ActionType)
        if (this._HasFeature("input")) {
            if (BrowserActions.IsKey(data.ActionType))
                data.Text := BrowserInput.DisplayKeys(state["Text"])
            data.KeyHoldMs := data.ActionType == "按键点击" ? Trim(state["KeyHoldMs"]) : 100
            data.CoordX := state["CoordX"]
            data.CoordY := state["CoordY"]
            data.MouseBtn := BrowserActions._Choice(state["MouseBtn"], BrowserGui.MouseButtons)
            data.PointMode := BrowserActions.PointMode(state["PointMode"])
            data.EndSelectorType := BrowserActions._Choice(state["EndSelectorType"], BrowserGui.SelectorTypes)
            for name in ["EndX", "EndY", "EndSelector", "WheelX", "WheelY"]
                data.%name% := state[name]
            if (data.ActionType == "鼠标滚轮") {
                data.CoordX := state["WheelPosX"]
                data.CoordY := state["WheelPosY"]
            }
        } else
            data.KeyHoldMs := 100
        data.KeyWindowCoords := BrowserActions.IsKey(data.ActionType) && this._keyWindowCoords && data.TabMatchMode != "元素匹配"
        if (this._HasFeature("elementWrite") && data.ActionType == "修改元素值") {
            data.WriteKind := this._WriteKind()
            data.Text := state[data.WriteKind == "text" ? "ElementWriteText" : "ElementWriteValue"]
            if (data.WriteKind != this.Data.WriteKind || !(data.Text == this.Data.Text))
                data.LegacyWriteAction := ""
            data.ClearBefore := state["ClearBefore"] == "True"
            data.Checked := state["Checked"] == "True"
        }
        data.WheelWindowCoords := data.ActionType == "鼠标滚轮" && data.TabMatchMode != "元素匹配"
        data.ElementScreenCoords := data.ActionType == "元素位置/宽高"
        data.InputMatch := BrowserActions.IsInput(data.ActionType)
        data.DragElementStart := data.ActionType == "鼠标拖拽"
        if (data.DragElementStart)
            data.TabMatchMode := "元素匹配"
        if ((data.InputMatch || data.PageToolMatch) && (data.TabMatchMode == "当前标签页" || data.TabMatchMode == "元素匹配"))
            data.TargetRef := ""
        data.SaveVar := isTab || BrowserElementInfo.IsRead(data.ActionType) || BrowserActions.IsElementClick(data.ActionType) || data.ActionType == "修改元素值" || BrowserActions.IsInput(data.ActionType) ? "" : GetVarName(Trim(state["SaveVar"]))
        if (!BrowserActions.SavesResult(data.ActionType, data.Text))
            data.SaveVar := ""
        return data
    }

    CheckIfValid() {
        data := this._ReadData()
        message := ""
        if (data.ActionType == "标签页信息") {
            if (data.PageSource == "元素匹配" && Trim(data.Selector) == "")
                message := GetLang("元素选择器不能为空。")
            else if (BrowserPageInfo.UsesMatchValue(data.PageSource) && Trim(data.Url) == "")
                message := GetLang("请填写标签页匹配值。")
            else {
                selected := false, names := Map()
                for field, name in BrowserPageInfo.Outputs {
                    value := data.%name%
                    if (value == "")
                        continue
                    if (!CheckVarNameIfValid(value))
                        return false
                    if (names.Has(value))
                        message := GetLang("各信息请使用不同的变量名。")
                    names[value] := true
                    selected := true
                }
                if (!selected)
                    message := GetLang("请至少填写一个信息变量。")
                if (BrowserPageInfo.IsRegex(data.PageSource)) {
                    try RegExMatch("", data.Url)
                    catch
                        message := GetLang("正则表达式无效。")
                }
            }
        } else if (BrowserActions.MatchesTab(data.ActionType)) {
            if (data.TabMatchMode == "元素匹配" && Trim(data.Selector) == "")
                message := GetLang("元素选择器不能为空。")
            else if (data.TabMatchMode != "当前标签页" && data.TabMatchMode != "元素匹配" && data.TargetRef == "")
                message := GetLang("请填写标签页匹配值。")
            else if (data.TabMatchMode == "序号" && !InStr(data.TargetRef, "{") && (!IsInteger(data.TargetRef) || data.TargetRef < 1))
                message := GetLang("标签页序号必须为正整数。")
            else if (BrowserPageInfo.IsRegex(data.TabMatchMode)) {
                try RegExMatch("", data.TargetRef)
                catch
                    message := GetLang("正则表达式无效。")
            }
        } else if (BrowserActions.UsesTimeout(data.ActionType)
            && !TimeoutPolicy.ValidMs(data.TimeoutMs, 2147483647))
            message := GetLang("超时必须是正整数。")
        else if (data.ActionType == "打开网址" && Trim(data.Url) == "")
            message := GetLang("网址不能为空。")
        else if (data.ActionType == "打开网址" && data.BrowserType == "自定义路径" && Trim(data.BrowserPath) == "")
            message := GetLang("浏览器路径不能为空。")
        else if (BrowserActions.UsesSelector(data.ActionType) && data.ActionType != "等待文字" && Trim(data.Selector) == "")
            message := GetLang("元素选择器不能为空。")
        if (message == "" && data.ActionType == "执行JS" && Trim(data.JsCode) == "")
            message := GetLang("JavaScript 脚本不能为空。")
        if (message == "" && BrowserActions.UsesTimeout(data.ActionType) && !TimeoutPolicy.ValidMs(data.TimeoutMs, 2147483647))
            message := GetLang("超时必须是正整数。")
        if (BrowserActions.IsElementClick(data.ActionType) && InStr(data.ClickType, "长按") && !TimeoutPolicy.IsVariable(data.ClickHoldMs)) {
            try WindowControl.ResolveClickHoldMs(data.ClickHoldMs)
            catch as err
                message := err.Message
        }
        if (data.ActionType == "等待条件" && (data.WaitType == "值满足条件" || data.WaitType == "值不满足条件")) {
            try {
                for condition in WindowControl.GetWaitConditions(data) {
                    if (WindowControl.IsRuntimeControlValue(condition[3])) {
                        if (condition[1] != "为空" && condition[1] != "不为空")
                            this._ValidateWaitCondition(data.WaitValueKind, condition[2])
                    } else if (!TimeoutPolicy.IsVariable(condition[2]) && !TimeoutPolicy.IsVariable(condition[3]))
                        WindowControl.CompareValue(condition[3], condition[2], condition[1], WindowControl.WaitOperandKind(condition[1], condition[3], condition[2]))
                }
            } catch as err
                message := err.Message
        }
        if (BrowserActions.IsInput(data.ActionType)) {
            try BrowserInput.Validate(data)
            catch as err
                message := err.Message
        }
        if (data.ActionType == "修改元素值" && !RegExMatch(data.Text, "\{[^{}]+\}")) {
            if (data.WriteKind == "state" && !RegExMatch(Trim(data.Text), "^[01]$"))
                message := GetLang("状态应为0或1。")
            else if (data.WriteKind == "value" && data.LegacyWriteAction != "选择下拉" && !IsNumber(Trim(data.Text)))
                message := GetLang("值应为数值或 {变量}。")
        }
        if (message != "") {
            RmtDialog.Info(message, GetLang("浏览器"), this.Hwnd())
            return false
        }
        if (BrowserElementInfo.IsRead(data.ActionType)) {
            selected := false, names := Map()
            for label, name in BrowserElementInfo.Outputs(data.ActionType) {
                value := data.%name%
                if (value == "")
                    continue
                selected := true
                if (!CheckVarNameIfValid(value))
                    return false
                if (names.Has(value)) {
                    RmtDialog.Info(GetLang("各信息请使用不同的变量名。"), GetLang("浏览器"), this.Hwnd())
                    return false
                }
                names[value] := true
            }
            if (!selected) {
                RmtDialog.Info(GetLang("请至少填写一个信息变量。"), GetLang("浏览器"), this.Hwnd())
                return false
            }
        }
        if (data.SaveVar != "" && !CheckVarNameIfValid(data.SaveVar))
            return false
        if (!BrowserActions.UsesTimeout(data.ActionType))
            return true
        results := []
        if (BrowserElementInfo.IsRead(data.ActionType))
            for label, name in BrowserElementInfo.Outputs(data.ActionType)
                if (data.%name% != "")
                    results.Push(data.%name%)
        if (data.SaveVar != "")
            for suffix in ["", "_Success", "_Error", "_ElapsedMs"]
                results.Push(data.SaveVar suffix)
        return CommandTimeoutFields.ValidateStatus(data, results*)
    }

    SaveData() {
        this.Data := this._ReadData()
        if (BrowserActions.UsesTimeout(this.Data.ActionType))
            TimeoutPolicy.RegisterStatus(this.Data)
        if (this.Data.SaveVar != "") {
            for suffix in ["", "_Success", "_Error", "_ElapsedMs"]
                MySoftData.GlobalVariMap[this.Data.SaveVar suffix] := true
        }
        if (this.Data.ActionType == "标签页信息")
            for field, name in BrowserPageInfo.Outputs
                if (this.Data.%name% != "")
                    MySoftData.GlobalVariMap[this.Data.%name%] := true
        if (BrowserElementInfo.IsRead(this.Data.ActionType))
            for label, name in BrowserElementInfo.Outputs(this.Data.ActionType)
                if (this.Data.%name% != "")
                    MySoftData.GlobalVariMap[this.Data.%name%] := true
        SaveMacroCMDData(this.Data)
    }

    GetCommandStr() {
        return CorrectRemark(GetLang("浏览器") RegExReplace(this.Data.SerialStr, "\D+"), this.ui.Query("Remark"))
    }
}
