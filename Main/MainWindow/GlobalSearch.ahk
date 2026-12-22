#Requires AutoHotkey v2.0
; ==============================================================================
; 主界面全局搜索（配置名上方）。
; 像系统设置的搜索：输入即列出名称和位置，点一下跳过去。
; 匹配宏的备注、触发键、指令内容、分组和模块名，以及设置项的名称和说明。
; ==============================================================================

    _BuildGlobalSearch(parent, root, titleHeight) {
        disp := FormatHotkeyDisplay(this._GlobalSearchHotkey())
        tip := GetLang("搜索宏和设置")
        if (disp != "")
            tip .= " (" disp ")"
        ; 与侧栏按钮同高。放大镜和快捷键都在框里，焦点色直接画在这个外框上。
        host := parent.Add("Grid").Margin("0,0,0,8")
        bar := host.Add("Border").Name("GlobalSearchBar").Height("32").MinHeight("32")
            .Padding("8,0,4,0").SnapsToDevicePixels("True").ToolTip(tip)
        barStyle := bar.Add("Border.Style").Add("Style").TargetType("Border")
        barStyle.Add("Setter").Property("Background").Value("{DynamicResource InputBg}")
        barStyle.Add("Setter").Property("BorderBrush").Value("{DynamicResource InputStroke}")
        barStyle.Add("Setter").Property("BorderThickness").Value("1")
        barStyle.Add("Setter").Property("CornerRadius").Value("{DynamicResource ControlRadius}")
        focus := barStyle.Add("Style.Triggers").Add("Trigger").Property("IsKeyboardFocusWithin").Value("True")
        focus.Add("Setter").Property("BorderBrush").Value("{DynamicResource FocusVisualBrush}")
        focus.Add("Setter").Property("BorderThickness").Value("2")
        grid := bar.Add("Grid")
        box := grid.Add("TextBox").Name("GlobalSearch").Style("{StaticResource RmtSingleLineTextBox}")
            .MinWidth(0).MinHeight(0).BorderThickness("0").Background("Transparent")
            .FocusVisualStyle("{x:Null}").VerticalContentAlignment("Center").Padding("22,0,32,0")
            .SetProp("AutomationProperties.Name", GetLang("搜索宏和设置"))
        ; 整行可输入，外层 GlobalSearchBar 统一画边框和焦点状态。
        box.Add("TextBox.Template").Add("ControlTemplate").TargetType("TextBox")
            .Add("Border").Background("{TemplateBinding Background}")
            .Add("ScrollViewer").Name("PART_ContentHost")
        grid.Add("TextBlock").Text(Chr(0xE721)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(14).Foreground("{DynamicResource TextSub}").VerticalAlignment("Center").HorizontalAlignment("Left")
            .IsHitTestVisible("False")
        side := grid.Add("Grid").HorizontalAlignment("Right").VerticalAlignment("Center")
        side.Add("TextBlock").Name("GlobalSearchKey").Text(disp).IsHitTestVisible("False")
            .FontSize(11).Opacity("0.6").VerticalAlignment("Center").Margin("0,0,2,0")
            .Foreground("{DynamicResource TextMain}").TextTrimming("CharacterEllipsis").MaxWidth("72")
            .Visibility(disp == "" ? "Collapsed" : "Visible")
        side.Add("Button").Name("GlobalSearchClear").Style("{StaticResource RmtIconBtn}")
            .Width(28).Height(28).MinHeight(28).Padding("0").BorderThickness(0).Background("Transparent")
            .Visibility("Collapsed").Content(Chr(0xE711)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .FontSize(12).ToolTip(GetLang("清空")).SetProp("AutomationProperties.Name", GetLang("清空"))
        ; 结果放在主窗口里。弹出层是另一扇窗口，按下时的命中到不了列表，点了也不会跳。
        ; 56 = 外壳顶边距 8 + 卡片内边距 8 + 框高 32；左 16 = 外壳左边距 8 + 内边距 8。
        top := titleHeight + 56
        layer := root.Add("Grid").Grid_Row(0).Grid_RowSpan(3).Grid_Column(0).Grid_ColumnSpan(2).Panel_ZIndex(45)
        drop := layer.Add("Border").Name("GlobalSearchDrop").Width("320").MaxHeight("380").Padding("2")
            .HorizontalAlignment("Left").VerticalAlignment("Top").Margin("16," top ",0,0").Visibility("Collapsed")
            .Background("{DynamicResource DropdownBg}").BorderBrush("{DynamicResource InputStroke}")
            .BorderThickness("1").CornerRadius("{DynamicResource ControlRadius}")
        drop.Add("ListBox").Name("GlobalSearchList").BorderThickness("0").Background("Transparent")
            .Foreground("{DynamicResource TextMain}").MaxHeight("368")
            .ScrollViewer_HorizontalScrollBarVisibility("Disabled").HorizontalContentAlignment("Stretch")
    }

    _GlobalSearchHotkey() {
        hk := MainSoftData.HasProp("GlobalSearchHotkey") ? Trim(String(MainSoftData.GlobalSearchHotkey)) : "^f"
        ; Ctrl+S 固定用于应用并保存，旧配置冲突时不再显示或注册搜索提示。
        return LTrim(hk, "$~") = "^s" ? "" : hk
    }

    _GlobalSearchHotkeyChord() {
        hk := this._GlobalSearchHotkey()
        if (hk == "" || SubStr(hk, 1, 1) == ":")
            return ""
        return SubStr(hk, 1, 1) == "$" ? hk : "$" hk
    }

    _GlobalSearchKeyVisibility(typing := false) {
        return (typing || this._GlobalSearchHotkey() == "") ? "Collapsed" : "Visible"
    }

    _BindGlobalSearchHotkey(force := false) {
        chord := this._GlobalSearchHotkeyChord()
        bound := this.HasOwnProp("_globalSearchHk") && IsObject(this._globalSearchHk) && this._globalSearchHk.Length
        same := this.HasOwnProp("_globalSearchChord") && this._globalSearchChord == chord
        if (!force && bound && same)
            return
        if (this.HasOwnProp("_globalSearchHk") && IsObject(this._globalSearchHk))
            WinHotkey.UnregisterAll(this._globalSearchHk)
        this._globalSearchHk := ""
        this._globalSearchChord := chord
        hwnd := (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
        if (!hwnd || chord == "")
            return
        this._globalSearchHk := WinHotkey.Register([chord], ObjBindMethod(this, "OnGlobalSearchHotkey"), hwnd)
    }

    _ApplyGlobalSearchHotkey() {
        this._BindGlobalSearchHotkey(true)
        if (!IsObject(this.ui))
            return
        disp := FormatHotkeyDisplay(this._GlobalSearchHotkey())
        typing := false
        try typing := Trim(String(this.ui.Query("GlobalSearch"))) != ""
        tip := GetLang("搜索宏和设置")
        if (disp != "")
            tip .= " (" disp ")"
        u := []
        u.Push({ControlName: "GlobalSearchKey", PropertyName: "Text", Value: disp})
        u.Push({ControlName: "GlobalSearchKey", PropertyName: "Visibility", Value: this._GlobalSearchKeyVisibility(typing)})
        u.Push({ControlName: "GlobalSearchBar", PropertyName: "ToolTip", Value: tip})
        try this.ui.BatchUpdate(u)
    }

    _UnbindGlobalSearchHotkey() {
        if (this.HasOwnProp("_globalSearchHk") && IsObject(this._globalSearchHk))
            WinHotkey.UnregisterAll(this._globalSearchHk)
        this._globalSearchHk := ""
        this._globalSearchChord := ""
        if (this.HasOwnProp("_pulseTickFn") && this._pulseTickFn)
            SetTimer(this._pulseTickFn, 0)
        if (this.HasOwnProp("_pulseArmFn") && this._pulseArmFn)
            SetTimer(this._pulseArmFn, 0)
        this._searchPulse := ""
    }

    OnGlobalSearchHotkey(*) {
        if (!IsObject(this.ui) || this.closed)
            return
        this._globalSearchLive := true
        this._FocusGlobalSearchBox(true)
        text := ""
        try text := Trim(String(this.ui.Query("GlobalSearch")))
        if (text != "")
            this._ApplyGlobalSearch(text)
    }

    _FocusGlobalSearchBox(select := false) {
        try this.ui.Update("GlobalSearch", "Focus", "True")
        if (!select)
            return
        try this.ui.Update("GlobalSearch", "SelectionStart", "0")
        try this.ui.Update("GlobalSearch", "SelectionLength", "100000")
    }

    ; 点击外框留白时，也把焦点交给搜索框；点在清空按钮上时不抢焦点。
    OnGlobalSearchBarDown(*) {
        overClear := ""
        try overClear := this.ui.Query("GlobalSearchClear>IsMouseOver")
        if (overClear == "True")
            return
        this._globalSearchLive := true
        this._FocusGlobalSearchBox()
    }

    OnGlobalSearchFocus(*) {
        this._globalSearchLive := true
    }

    OnGlobalSearchBlur(*) {
        text := ""
        try text := Trim(String(this.ui.Query("GlobalSearch")))
        if (text == "")
            this._globalSearchLive := false
    }

    ; 空白处点不到可聚焦控件，焦点会留在搜索框里。点到框外就收起并清掉文字。
    ; 点在结果上时先记下序号，等鼠标抬起再跳。
    OnGlobalSearchPointerDown(state, *) {
        if (!this.HasOwnProp("_globalSearchLive") || !this._globalSearchLive)
            return
        if (this.OnGlobalSearchPick(state))
            return
        if (this._PointerInGlobalSearch(state)) {
            this._globalSearchPress := 0
            return
        }
        ; 点在结果层里时先留着序号。窗口这次未必带得上条目，列表的按下会补上。
        if (this._PointerInSearchDrop(state))
            return
        this._globalSearchPress := 0
        this._DismissGlobalSearch()
    }

    ; 抬起时再跳。按下就跳的话，界面先换掉，松开会点到新页面上。
    OnGlobalSearchPointerUp(*) {
        n := this.HasOwnProp("_globalSearchPress") ? this._globalSearchPress : 0
        this._globalSearchPress := 0
        if (n >= 1)
            this._OpenGlobalSearchHit(n)
    }

    _PointerInGlobalSearch(state) {
        return this._PointerInBox(state, "GlobalSearchBar", true)
    }

    _PointerInSearchDrop(state) {
        return this._PointerInBox(state, "GlobalSearchDrop", false)
    }

    _PointerInBox(state, name, ifMissing) {
        if (!(state is Map) || !state.Has("DragCoords"))
            return ifMissing
        parts := StrSplit(state["DragCoords"], ",")
        if (parts.Length < 2)
            return ifMissing
        pos := "", w := "", h := ""
        try pos := this.ui.Query(name ">Position")
        try w := this.ui.Query(name ">ActualWidth")
        try h := this.ui.Query(name ">ActualHeight")
        if (pos == "" || w == "" || h == "")
            return ifMissing
        if (Float(w) < 1 || Float(h) < 1)
            return false
        pp := StrSplit(pos, ",")
        if (pp.Length < 2)
            return ifMissing
        x := Float(parts[1]), y := Float(parts[2])
        left := Float(pp[1]), top := Float(pp[2])
        return x >= left - 4 && y >= top - 4 && x <= left + Float(w) + 4 && y <= top + Float(h) + 4
    }

    _DismissGlobalSearch() {
        if (this.HasOwnProp("_globalSearchClosing") && this._globalSearchClosing)
            return
        this._globalSearchClosing := true
        this._globalSearchPress := 0
        this._globalSearchLive := false
        this._globalSearchOpen := false
        this._globalSearchHits := []
        focused := ""
        try focused := this.ui.Query("GlobalSearchBar>IsKeyboardFocusWithin")
        u := []
        u.Push({ControlName: "GlobalSearchDrop", PropertyName: "Visibility", Value: "Collapsed"})
        u.Push({ControlName: "GlobalSearch", PropertyName: "Text", Value: ""})
        u.Push({ControlName: "GlobalSearchKey", PropertyName: "Visibility", Value: this._GlobalSearchKeyVisibility(false)})
        u.Push({ControlName: "GlobalSearchClear", PropertyName: "Visibility", Value: "Collapsed"})
        if (focused == "True")
            u.Push({ControlName: "GlobalSearch", PropertyName: "Focus", Value: "False"})
        try this.ui.BatchUpdate(u)
        this._globalSearchClosing := false
    }

    OnGlobalSearchChanged(*) {
        text := ""
        try text := Trim(String(this.ui.Query("GlobalSearch")))
        this._ApplyGlobalSearch(text)
    }

    OnGlobalSearchClear(*) {
        try this.ui.Update("GlobalSearch", "Text", "")
        this._ApplyGlobalSearch("")
        this._FocusGlobalSearchBox()
    }

    OnGlobalSearchKey(key, *) {
        if (key == "Escape") {
            try this.ui.Update("GlobalSearch", "Text", "")
            return
        }
        n := this.HasOwnProp("_globalSearchHits") && IsObject(this._globalSearchHits) ? this._globalSearchHits.Length : 0
        if (n < 1)
            return
        if (key == "Down")
            this._globalSearchSel := Min(this._globalSearchSel + 1, n)
        else if (key == "Up")
            this._globalSearchSel := Max(this._globalSearchSel - 1, 1)
        else if (key == "Return") {
            this._OpenGlobalSearchHit(this._globalSearchSel < 1 ? 1 : this._globalSearchSel)
            return
        } else
            return
        if (this._globalSearchSel < 1)
            this._globalSearchSel := 1
        try this.ui.Update("GlobalSearchList", "SelectedIndex", String(this._globalSearchSel - 1))
    }

    OnGlobalSearchPick(state, *) {
        n := this._GlobalSearchHitIndex(state)
        if (n < 1)
            return false
        if (!this.HasOwnProp("_globalSearchHits") || !IsObject(this._globalSearchHits) || n > this._globalSearchHits.Length)
            return false
        this._globalSearchPress := n
        return true
    }

    _GlobalSearchHitIndex(state) {
        if (!(state is Map) || !state.Has("HitTag"))
            return 0
        tag := Trim(String(state["HitTag"]))
        if (!RegExMatch(tag, "^gs:(\d+)$", &m))
            return 0
        return Integer(m[1])
    }

    OnGlobalSearchDeactivated(*) {
        if (this.HasOwnProp("_globalSearchLive") && this._globalSearchLive)
            this._DismissGlobalSearch()
    }

    _ApplyGlobalSearch(text) {
        q := this._SettingSearchNorm(text)
        typing := (q != "")
        this._globalSearchOpen := typing
        if (typing)
            this._globalSearchLive := true
        this._globalSearchHits := typing ? this._CollectGlobalSearch(q) : []
        this._globalSearchSel := this._globalSearchHits.Length ? 1 : 0
        u := []
        u.Push({ControlName: "GlobalSearchKey", PropertyName: "Visibility", Value: this._GlobalSearchKeyVisibility(typing)})
        u.Push({ControlName: "GlobalSearchClear", PropertyName: "Visibility", Value: typing ? "Visible" : "Collapsed"})
        u.Push({ControlName: "GlobalSearchList", PropertyName: "ClearItems", Value: ""})
        if (typing && this._globalSearchHits.Length == 0) {
            u.Push({ControlName: "GlobalSearchList", PropertyName: "AddXamlItem", Value: this._GlobalSearchEmptyXaml()})
        } else {
            for n, hit in this._globalSearchHits
                u.Push({ControlName: "GlobalSearchList", PropertyName: "AddXamlItem", Value: this._GlobalSearchItemXaml(n, hit)})
        }
        if (this._globalSearchSel >= 1)
            u.Push({ControlName: "GlobalSearchList", PropertyName: "SelectedIndex", Value: "0"})
        u.Push({ControlName: "GlobalSearchDrop", PropertyName: "Visibility", Value: typing ? "Visible" : "Collapsed"})
        try this.ui.BatchUpdate(u)
    }

    _CollectGlobalSearch(q) {
        buckets := [[], [], [], []]
        order := []
        seen := Map()
        if (this.HasOwnProp("_tabOrder") && IsObject(this._tabOrder)) {
            for _, t in this._tabOrder {
                if (IsMacroTable(t) && !seen.Has(t)) {
                    order.Push(t)
                    seen[t] := true
                }
            }
        }
        for tableItem in MySoftData.TableInfo {
            t := tableItem.Index
            if (IsMacroTable(t) && !seen.Has(t)) {
                order.Push(t)
                seen[t] := true
            }
        }
        for _, t in order {
            tableItem := MySoftData.TableInfo[t]
            folds := Map()
            for f, fold in tableItem.Folds
                folds[fold.ID] := fold
            tabTitle := this._GlobalSearchTabTitle(tableItem)
            for i, item in tableItem.Items {
                fold := (item.HasProp("FoldID") && folds.Has(item.FoldID)) ? folds[item.FoldID] : ""
                gname := ""
                gid := ""
                if (IsObject(fold) && fold.HasProp("GroupID")) {
                    gid := fold.GroupID
                    if (MySoftData.MacroGroups.Has(gid))
                        gname := MySoftData.MacroGroups[gid]
                }
                tk := IsObject(this._vl) ? this._vl._TKStr(tableItem, i, t) : String(item.TK)
                remark := Trim(String(item.Remark))
                foldName := IsObject(fold) ? Trim(String(fold.Remark)) : ""
                score := 0
                if (InStr(this._SettingSearchNorm(remark), q))
                    score := 1
                else if (InStr(this._SettingSearchNorm(tk), q))
                    score := 2
                else if (InStr(this._SettingSearchNorm(gname), q) || InStr(this._SettingSearchNorm(foldName), q))
                    score := 3
                else if (item.HasProp("Macro") && InStr(this._SettingSearchNorm(item.Macro), q))
                    score := 4
                if (!score)
                    continue
                title := remark != "" ? remark : (Trim(tk) != "" ? Trim(tk) : GetLang("宏"))
                path := tabTitle
                if (gname != "")
                    path .= " > " gname
                if (foldName != "" && foldName != gname)
                    path .= " > " foldName
                buckets[score].Push({kind: "macro", tab: t, index: i, group: gid, title: title, path: path})
            }
        }
        if (!this.HasOwnProp("_setSearchRows") || !IsObject(this._setSearchRows)) {
            setIdx := GetTableIndexByID("Setting")
            if (setIdx)
                this._EnsureTabBuilt(setIdx)
        }
        if (this.HasOwnProp("_setSearchRows") && IsObject(this._setSearchRows)) {
            pageNames := Map("behavior", "系统", "pet", "桌宠", "macro", "宏", "record", "指令录制", "trigger", "界面", "hotkey", "快捷键", "appearance", "主题", "extensions", "扩展", "diagnostic", "日志")
            for item in this._setSearchRows {
                label := item.HasProp("label") ? Trim(String(item.label)) : ""
                if (label == "" || !item.HasProp("row"))
                    continue
                extra := item.HasProp("extra") ? item.extra : ""
                score := 0
                if (InStr(this._SettingSearchNorm(label), q))
                    score := 1
                else if (InStr(this._SettingSearchNorm(extra), q))
                    score := 4
                if (!score)
                    continue
                page := item.HasProp("page") ? item.page : ""
                pageLabel := pageNames.Has(page) ? GetLang(pageNames[page]) : page
                buckets[score].Push({kind: "setting", page: page, row: item.row, title: label, path: GetLang("设置") " > " pageLabel})
            }
        }
        hits := []
        for bucket in buckets {
            for hit in bucket {
                hits.Push(hit)
                if (hits.Length >= 30)
                    return hits
            }
        }
        return hits
    }

    _GlobalSearchTabTitle(tableItem) {
        switch tableItem.Symbol {
            case "Normal": return GetLang("宏")
            case "Setting": return GetLang("设置")
            case "Reward": return GetLang("支持我们")
            default: return GetLang(tableItem.Name)
        }
    }

    _GlobalSearchXml(s) {
        s := this._XmlEsc(s)
        if (SubStr(s, 1, 1) == "{")
            s := "{}" s
        return s
    }

    _GlobalSearchItemXaml(n, hit) {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'
        ; 鼠标移进列表后，高亮跟着当前项走；键盘选中的那条在鼠标离开后仍保留。
        return '<ListBoxItem ' ns ' Tag="gs:' n '" Cursor="Hand" HorizontalContentAlignment="Stretch">'
            . '<ListBoxItem.Template><ControlTemplate TargetType="ListBoxItem">'
            . '<Border x:Name="Bd" Background="Transparent" CornerRadius="3" Padding="8,5">'
            . '<StackPanel><TextBlock Text="' this._GlobalSearchXml(hit.title) '" TextTrimming="CharacterEllipsis"/>'
            . '<TextBlock Text="' this._GlobalSearchXml(hit.path) '" FontSize="11" Margin="0,1,0,0" TextTrimming="CharacterEllipsis" Foreground="{DynamicResource TextSub}"/>'
            . '</StackPanel></Border><ControlTemplate.Triggers>'
            . '<Trigger Property="IsSelected" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/></Trigger>'
            . '<DataTrigger Binding="{Binding IsMouseOver, RelativeSource={RelativeSource AncestorType=ListBox}}" Value="True"><Setter TargetName="Bd" Property="Background" Value="Transparent"/></DataTrigger>'
            . '<Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="{DynamicResource TabSelBg}"/></Trigger>'
            . '</ControlTemplate.Triggers></ControlTemplate></ListBoxItem.Template></ListBoxItem>'
    }

    _GlobalSearchEmptyXaml() {
        ns := 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"'
        return '<ListBoxItem ' ns ' Tag="0" Padding="8,6" IsEnabled="False" HorizontalContentAlignment="Stretch">'
            . '<TextBlock Text="' this._GlobalSearchXml(GetLang("没有匹配的内容")) '" Foreground="{DynamicResource TextSub}"/>'
            . '</ListBoxItem>'
    }

    _OpenGlobalSearchHit(n) {
        if (!this.HasOwnProp("_globalSearchHits") || !IsObject(this._globalSearchHits))
            return
        if (n < 1 || n > this._globalSearchHits.Length)
            return
        hit := this._globalSearchHits[n]
        this._DismissGlobalSearch()
        if (hit.kind == "setting")
            this._JumpToSetting(hit)
        else
            this._JumpToMacro(hit)
    }

    _JumpToMacro(hit) {
        t := hit.tab
        if (t < 1 || t > MySoftData.TableInfo.Length)
            return
        tableItem := MySoftData.TableInfo[t]
        if (hit.index < 1 || hit.index > tableItem.Items.Length)
            return
        item := tableItem.Items[hit.index]
        foldIndex := 0
        for f, fold in tableItem.Folds {
            if (fold.ID != item.FoldID)
                continue
            foldIndex := f
            if (fold.FoldState)
                fold.FoldState := false
            break
        }
        refreshed := false
        if (MainSoftData.ShowMacroGroups && hit.group != "" && MySoftData.MacroGroups.Has(hit.group) && hit.group != this._SelectedMacroGroup()) {
            this._macroGroupID := hit.group
            this._RefreshMacroGroupViews()
            refreshed := true
        }
        if (this._MacroSearchText(t) != "") {
            if (!this.HasOwnProp("_macroSearch") || !IsObject(this._macroSearch))
                this._macroSearch := Map()
            this._macroSearch[t] := ""
            this._revealMacro := {tab: t, index: hit.index}
            try this.ui.Update("MacroSearch_" t, "Text", "")
        } else if (!refreshed && foldIndex && IsObject(this._vl) && this.HasOwnProp("_renderedTabs") && this._renderedTabs.Has(t)) {
            this._vl.FoldToggle(t, foldIndex, false)
        }
        this.NavigateToMacro(t, hit.index)
        this._ArmSearchPulse({kind: "macro", tab: t, index: hit.index, row: ""})
    }

    _JumpToSetting(hit) {
        setIdx := GetTableIndexByID("Setting")
        if (setIdx)
            this._EnsureTabBuilt(setIdx)
        if (setIdx && IsObject(MainSoftData.TabCtrl))
            MainSoftData.TabCtrl.Value := setIdx
        if (hit.page != "")
            this.OnSettingNavClick(hit.page, "", "", "")
        if (hit.row != "")
            try this.ui.Update(hit.row, "BringIntoView", "")
        this._ArmSearchPulse({kind: "setting", tab: 0, index: 0, row: hit.row})
    }

    ; 跳过去之后把目标亮两次，每次约 400 毫秒，方便在长列表里找到刚选中的那一行。
    _ArmSearchPulse(target) {
        this._searchPulse := target
        this._searchPulseTries := 0
        this._searchPulseStep := 0
        if (this.HasOwnProp("_pulseTickFn") && this._pulseTickFn)
            SetTimer(this._pulseTickFn, 0)
        if (!this.HasOwnProp("_pulseArmFn") || !this._pulseArmFn)
            this._pulseArmFn := ObjBindMethod(this, "_SearchPulseArm")
        SetTimer(this._pulseArmFn, -180)
    }

    _SearchPulseArm() {
        p := this._searchPulse
        if (!IsObject(p))
            return
        this._searchPulseTries += 1
        if (!this._SearchPulseReady(p) && this._searchPulseTries < 8) {
            SetTimer(this._pulseArmFn, -80)
            return
        }
        this._searchPulseStep := 0
        this._SearchPulseTick()
    }

    _SearchPulseReady(p) {
        if (p.kind == "macro")
            return MainSoftData.TableIndex == p.tab && IsObject(this._vl)
        if (p.row == "")
            return true
        vis := ""
        try vis := this.ui.Query(p.row ">IsVisible")
        return vis == "True"
    }

    _SearchPulseTick() {
        p := this._searchPulse
        if (!IsObject(p)) {
            if (this.HasOwnProp("_pulseTickFn") && this._pulseTickFn)
                SetTimer(this._pulseTickFn, 0)
            return
        }
        step := this._searchPulseStep
        this._searchPulseStep += 1
        if (step >= 4) {
            if (this.HasOwnProp("_pulseTickFn") && this._pulseTickFn)
                SetTimer(this._pulseTickFn, 0)
            this._searchPulse := ""
            this._ApplySearchPulse(p, p.kind == "macro")
            return
        }
        ; 先灭一下，再亮两次。每次亮 400 毫秒，中间留 200 毫秒。
        on := (step == 1 || step == 3)
        this._ApplySearchPulse(p, on)
        if (!this.HasOwnProp("_pulseTickFn") || !this._pulseTickFn)
            this._pulseTickFn := ObjBindMethod(this, "_SearchPulseTick")
        SetTimer(this._pulseTickFn, on ? -400 : -200)
    }

    _ApplySearchPulse(p, on) {
        if (p.kind == "macro") {
            if (IsObject(this._vl))
                this._vl.SetRowSel(p.tab, on ? p.index : 0)
            return
        }
        if (p.row != "")
            try this.ui.Update(p.row, "Background", on ? "{DynamicResource TabSelBg}" : "Transparent")
    }
