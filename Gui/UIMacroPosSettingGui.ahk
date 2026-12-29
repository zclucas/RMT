#Requires AutoHotkey v2.0

; 设置浮窗宏模块的位置。
; 相对坐标：浮窗锚点与目标区域的对应点重合，再加偏移。无目标窗口时目标区域是屏幕。
; 绝对坐标：浮窗左上角的屏幕坐标。
; 标题栏定位按钮与 F1 相同：进入选点后在屏幕上单击，写入当前模式的坐标。
class UIMacroPosSettingGui {
    static instances := Map()
    static Anchors := ["左上", "左中", "左下", "中上", "中心", "中下", "右上", "右中", "右下"]

    __new() {
        this.ui := ""
        this.closed := true
        this.tableItem := ""
        this.foldIndex := 0
        this.OwnerHwnd := ""
        this._hotkeysOn := false
        this._picking := false
        this._f1Action := ObjBindMethod(this, "OnPickPoint")
        this._pickClick := ObjBindMethod(this, "OnPickClick")
        this._pickCancel := ObjBindMethod(this, "OnPickCancel")
    }

    static ShowGui(tableItem, foldIndex) {
        key := "pos"
        if (UIMacroPosSettingGui.instances.Has(key)) {
            old := UIMacroPosSettingGui.instances[key]
            try {
                if (!old.closed && IsObject(old.ui))
                    old.Close()
            }
            UIMacroPosSettingGui.instances.Delete(key)
        }
        inst := UIMacroPosSettingGui()
        inst.tableItem := tableItem
        inst.foldIndex := foldIndex
        if (IsSet(MyMainWin) && IsObject(MyMainWin) && IsObject(MyMainWin.ui) && MyMainWin.ui.HasProp("wpfHwnd"))
            inst.OwnerHwnd := MyMainWin.ui.wpfHwnd
        UIMacroPosSettingGui.instances[key] := inst
        inst._BuildAndShow()
    }

    _EscapeXml(s) => EscapeXamlXml(s)

    _BuildAndShow() {
        this.closed := false
        title := GetLang("浮窗位置")
        titleHeight := "30"
        okStyle := FrontInfoGui._OkBtnHoverStyle()

        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
        main.Rows(titleHeight, "*")
        chrome := XAMLHost.AddTitleBarChrome(main, title)
        f1Tip := "F1：选取坐标"
        try {
            t := GetLang("F1：选取坐标")
            if (t != "")
                f1Tip := t
        }
        f1Btn := XAMLHost.AddTitleChromeBtn(chrome.Btns, "BtnCmdF1", titleHeight, Chr(0xECAF), "Visible")
        f1Btn.ToolTip(f1Tip)
        XAMLHost.AddTitleCloseBtn(chrome.CloseHost, "BtnClosePanel", titleHeight)

        body := main.Add("Grid").Grid_Row(1).Margin("16,12,16,14")
        body.Cols("*", "16", "*").Rows("Auto", "Auto", "Auto")
        labelW := CmdEditorForm.LabelWidth()

        modeRow := this._AddField(body, GetLang("位置模式"), labelW).Grid_Row(0).Grid_Column(0)
        mode := modeRow.Add("ComboBox").Name("PosModeCon").Grid_Column(1).Height(30).MinHeight(30)
            .HorizontalAlignment("Stretch")
        mode.Add("ComboBoxItem").Content(GetLang("相对坐标"))
        mode.Add("ComboBoxItem").Content(GetLang("绝对坐标"))

        anchorBox := this._AddField(body, GetLang("锚点"), labelW).Name("AnchorBox").Grid_Row(0).Grid_Column(2)
        anchor := anchorBox.Add("ComboBox").Name("AnchorCon").Grid_Column(1).Height(30).MinHeight(30)
            .HorizontalAlignment("Stretch")
        for index, label in UIMacroPosSettingGui.Anchors
            this._AddAnchorItem(anchor, index, label)

        this._AddCoordRow(body, "OffsetRow", GetLang("坐标偏移"), "OffXCon", "OffYCon", labelW)
        this._AddCoordRow(body, "AbsRow", GetLang("目标点"), "PosXCon", "PosYCon", labelW)

        btnRow := body.Add("StackPanel").Grid_Row(2).Grid_ColumnSpan(3).Orientation("Horizontal")
            .HorizontalAlignment("Center").Margin("0,14,0,0")
        okBtn := btnRow.Add("Button").Name("BtnOk").Content(GetLang("确定")).Width(88).Height(30).MinHeight(30).Cursor("Hand")
            .Background("{DynamicResource ActionBg}").Foreground("{DynamicResource ActionText}")
            .BorderBrush("{DynamicResource ActionStroke}").BorderThickness("1").FontSize(XAMLHost.FontSize()).FontWeight("Bold")
        okBtn.InjectResources(okStyle)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' this._EscapeXml(title) '" Width="' CmdEditorForm.Width '" Height="190"')
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", ObjBindMethod(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", ObjBindMethod(this, "OnCancelClick"))
        this.ui.OnEvent("BtnCmdF1", "Click", this._f1Action)
        this.ui.OnEvent("PosModeCon", "SelectionChanged", ObjBindMethod(this, "OnModeChanged"))
        this.ui.OnEvent("BtnOk", "Click", ObjBindMethod(this, "OnSureBtnClick"))

        this._LoadFold()
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("+Disabled")
        }
        if (!XamlWin.Open(this.ui, "", XamlWin.Owner(this)))
            this.closed := true
        else
            this._BindHotkeys(true)
    }

    _AddField(parent, label, labelW) {
        field := parent.Add("Grid").VerticalAlignment("Center")
        field.Cols(String(labelW), "*")
        CmdEditorForm.Label(field, label).Grid_Column(0).TextAlignment("Right")
            .VerticalAlignment("Center").Margin("0")
        return field
    }

    _AddCoordRow(body, rowName, rowLabel, xName, yName, labelW) {
        row := body.Add("Grid").Name(rowName).Grid_Row(1).Grid_ColumnSpan(3).Margin("0,10,0,0")
        row.Cols("*", "16", "*")
        xField := this._AddField(row, rowLabel "X", labelW).Grid_Column(0)
        yField := this._AddField(row, rowLabel "Y", labelW).Grid_Column(2)
        this._AddNumBox(xField, xName)
        this._AddNumBox(yField, yName)
    }

    _AddNumBox(parent, name) {
        parent.Add("TextBox").Name(name).Grid_Column(1).Height(30).MinHeight(30)
            .Style("{StaticResource RmtSingleLineTextBox}").HorizontalAlignment("Stretch").TextAlignment("Center")
    }

    _AddAnchorItem(parent, index, label) {
        item := parent.Add("ComboBoxItem").Content(GetLang(label)).HorizontalContentAlignment("Stretch")
        template := item.Add("ComboBoxItem.Template").Add("ControlTemplate").TargetType("ComboBoxItem")
        plate := template.Add("Border").Name("AnchorItemBg").Padding("6,4").CornerRadius(3).Background("Transparent")
        grid := plate.Add("Grid").Cols("*", "Auto")
        grid.Add("ContentPresenter").VerticalAlignment("Center")
        icon := grid.Add("TextBlock").Grid_Column(1).Margin("12,0,0,0").VerticalAlignment("Center")
            .Text(Chr(index == 5 ? 0xE81D : 0xE74A)).FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets")
            .Foreground("{DynamicResource TextSub}").RenderTransformOrigin("0.5,0.5")
        angles := [-45, -90, -135, 0, 0, 180, 45, 90, 135]
        icon.Add("TextBlock.RenderTransform").Add("RotateTransform").Angle(angles[index])
        triggers := template.Add("ControlTemplate.Triggers")
        for property in ["IsHighlighted", "IsSelected"]
            triggers.Add("Trigger").Property(property).Value("True")
                .Add("Setter").TargetName("AnchorItemBg").Property("Background").Value("{DynamicResource EditHoverBg}")
    }

    _LoadFold() {
        fold := this._Fold()
        mode := 0
        anchor := 6
        offX := -50
        offY := 50
        posX := 0
        posY := 0
        if (fold) {
            mode := fold.HasProp("PosMode") && Integer(fold.PosMode) == 1 ? 1 : 0
            anchor := fold.HasProp("Anchor") ? Integer(fold.Anchor) : 6
            if (anchor < 0 || anchor > 8)
                anchor := 6
            offX := fold.HasProp("OffsetX") ? Integer(fold.OffsetX) : -50
            offY := fold.HasProp("OffsetY") ? Integer(fold.OffsetY) : 50
            posX := fold.HasProp("PosX") ? Integer(fold.PosX) : 0
            posY := fold.HasProp("PosY") ? Integer(fold.PosY) : 0
        }
        this.ui.Update("PosModeCon", "SelectedIndex", String(mode))
        this.ui.Update("AnchorCon", "SelectedIndex", String(anchor))
        this.ui.Update("OffXCon", "Text", String(offX))
        this.ui.Update("OffYCon", "Text", String(offY))
        this.ui.Update("PosXCon", "Text", String(posX))
        this.ui.Update("PosYCon", "Text", String(posY))
        this._SyncModeUi(mode)
    }

    _Fold() {
        ; 序号基准 = 本表内浮窗模块的顺序（合并前与 UI 表 Folds 下标等价）
        return GetKindFoldAt(this.tableItem, "Panel", this.foldIndex)
    }

    _SelIndex(name) {
        v := IsObject(this.ui) ? this.ui.Query(name ">SelectedIndex") : ""
        return IsNumber(v) ? Integer(v) : 0
    }

    OnModeChanged(*) {
        this._SyncModeUi(this._SelIndex("PosModeCon"))
    }

    _BindHotkeys(on) {
        if (on) {
            if (this._hotkeysOn)
                return
            try Hotkey("F1", this._f1Action, "On")
            this._hotkeysOn := true
        } else {
            this._EndPick()
            if (this._hotkeysOn) {
                try Hotkey("F1", this._f1Action, "Off")
                this._hotkeysOn := false
            }
        }
    }

    OnPickPoint(*) {
        if (this.closed || !IsObject(this.ui) || this._picking
            || MainSoftData.SelectAreaAction != "" || MainSoftData.GetAreaAction != "")
            return
        this._picking := true
        MainSoftData.SelectAreaAction := this._pickClick
        try {
            ToolTipContent(GetLang("请点击选取坐标，右键或 Esc 取消"))
            try MySoftData.ToolTipEndTime := A_TickCount + 600000
            SetSystemCursor("CROSS")
            Hotkey("*LButton", this._pickClick, "On")
            Hotkey("*RButton", this._pickCancel, "On")
            Hotkey("Escape", this._pickCancel, "On")
        } catch as e {
            try RMTLogDiag("界面宏", "注册位置拾取热键失败: " e.Message)
            this._EndPick()
        }
    }

    OnPickClick(*) {
        if (!this._picking)
            return
        ui := this.ui
        try {
            UIMacroScreen.Cursor(&x, &y)
            win := UIMacroScreen.WindowAt(x, y)
            ours := this.Hwnd()
            if (ours && win && (win = ours || DllCall("GetAncestor", "Ptr", win, "UInt", 2, "Ptr") = ours))
                return
        } finally {
            this._EndPick()
        }
        if (this.ui == ui)
            this._ApplyPickedPoint(x, y)
    }

    OnPickCancel(*) {
        this._EndPick()
    }

    _EndPick() {
        if (!this._picking)
            return
        this._picking := false
        if (MainSoftData.SelectAreaAction != this._pickClick)
            return
        MainSoftData.SelectAreaAction := ""
        try Hotkey("*LButton", this._pickClick, "Off")
        try Hotkey("*RButton", this._pickCancel, "Off")
        try Hotkey("Escape", this._pickCancel, "Off")
        try SetSystemCursor()
        try {
            MySoftData.ToolTipEndTime := 0
            SetTimer(ToolTipTimer, 0)
            ToolTip()
        }
    }

    ; 绝对模式写入左上角屏幕坐标。相对模式把点击处换算成当前锚点的偏移。
    _ApplyPickedPoint(x, y) {
        if (this.closed || !IsObject(this.ui))
            return
        ui := this.ui
        field := "Pos"
        if (this._SelIndex("PosModeCon") != 1) {
            field := "Off"
            this._ContainerAnchor(&ax, &ay, &baseL, &baseT)
            x -= baseL + ax
            y -= baseT + ay
        }
        if (this.ui == ui)
            ui.BatchUpdate([
                {ControlName: field "XCon", PropertyName: "Text", Value: String(x)},
                {ControlName: field "YCon", PropertyName: "Text", Value: String(y)}])
    }

    _ContainerAnchor(&ax, &ay, &baseL, &baseT) {
        baseL := 0
        baseT := 0
        UIMacroScreen.PrimarySize(&contW, &contH)
        fold := this._Fold()
        hwnd := 0
        if (IsObject(fold) && fold.HasProp("FrontInfo") && fold.FrontInfo != ""
            && IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui)) {
            try hwnd := MyUIMacroGui.ResolveTargetHwnd(fold.FrontInfo)
        }
        if (hwnd) {
            rect := ""
            try rect := UIMacroScreen.Rect(hwnd)
            if (IsObject(rect)) {
                l := rect["left"], t := rect["top"]
                r := rect["right"], b := rect["bottom"]
                if (r > l && b > t && l > -30000 && t > -30000) {
                    baseL := l
                    baseT := t
                    contW := r - l
                    contH := b - t
                }
            }
        }
        anchor := this._SelIndex("AnchorCon")
        if (anchor < 0 || anchor > 8)
            anchor := 6
        this._AnchorPoint(anchor, contW, contH, &ax, &ay)
    }

    _AnchorPoint(anchor, w, h, &x, &y) {
        col := 2
        row := 0
        switch anchor {
            case 0: col := 0, row := 0
            case 1: col := 0, row := 1
            case 2: col := 0, row := 2
            case 3: col := 1, row := 0
            case 4: col := 1, row := 1
            case 5: col := 1, row := 2
            case 6: col := 2, row := 0
            case 7: col := 2, row := 1
            case 8: col := 2, row := 2
        }
        x := col == 0 ? 0 : (col == 1 ? w // 2 : w)
        y := row == 0 ? 0 : (row == 1 ? h // 2 : h)
    }

    _SyncModeUi(mode) {
        if (!IsObject(this.ui))
            return
        relative := mode == 1 ? "Collapsed" : "Visible"
        absolute := mode == 1 ? "Visible" : "Collapsed"
        this.ui.Update("AnchorBox", "Visibility", relative)
        this.ui.Update("OffsetRow", "Visibility", relative)
        this.ui.Update("AbsRow", "Visibility", absolute)
    }

    _ReadInt(name, &out) {
        v := Trim(this.ui.Query(name))
        if (v == "") {
            out := 0
            return true
        }
        if (!RegExMatch(v, "^-?\d+$"))
            return false
        out := Integer(v)
        return true
    }

    OnSureBtnClick(*) {
        fold := this._Fold()
        if (!fold) {
            this.Close()
            return
        }
        offX := 0, offY := 0, posX := 0, posY := 0
        if (!this._ReadInt("OffXCon", &offX) || !this._ReadInt("OffYCon", &offY)
            || !this._ReadInt("PosXCon", &posX) || !this._ReadInt("PosYCon", &posY)) {
            RmtDialog.Info(GetLang("请输入整数"), GetLang("浮窗位置"), "Owner" this.Hwnd())
            return
        }
        anchor := this._SelIndex("AnchorCon")
        if (anchor < 0 || anchor > 8)
            anchor := 6
        fold.PosMode := this._SelIndex("PosModeCon") == 1 ? 1 : 0
        fold.Anchor := anchor
        fold.OffsetX := offX
        fold.OffsetY := offY
        fold.PosX := posX
        fold.PosY := posY
        try SaveTableItemInfo(this.tableItem)
        if (IsSet(MyUIMacroGui) && IsObject(MyUIMacroGui)) {
            panel := UIMacroGui.ForTable(this.tableItem)
            if (panel)
                panel.ApplyFoldPosition(this.foldIndex)
        }
        this.Close()
    }

    OnWindowLoad(*) {
        XamlWin.OnLoadTheme(this.ui)
    }

    OnWindowClosing(*) {
        this._BindHotkeys(false)
        this._ReleaseOwner()
        this.closed := true
        this.ui := ""
        if (UIMacroPosSettingGui.instances.Has("pos") && UIMacroPosSettingGui.instances["pos"] == this)
            UIMacroPosSettingGui.instances.Delete("pos")
    }

    OnCancelClick(*) {
        this.Close()
    }

    Close() {
        this._BindHotkeys(false)
        this._ReleaseOwner()
        if (IsObject(this.ui)) {
            try this.ui.Update("Window", "Close", "")
        }
        this.ui := ""
        this.closed := true
        if (UIMacroPosSettingGui.instances.Has("pos") && UIMacroPosSettingGui.instances["pos"] == this)
            UIMacroPosSettingGui.instances.Delete("pos")
    }

    _ReleaseOwner() {
        if (this.OwnerHwnd != "" && MainSoftData.IsModalSubGui) {
            try SafeGuiFromHwnd(this.OwnerHwnd).Opt("-Disabled")
            this.OwnerHwnd := ""
        }
    }

    Hwnd() {
        return (IsObject(this.ui) && this.ui.HasProp("wpfHwnd")) ? this.ui.wpfHwnd : 0
    }
}

OnFoldPosSetting(tableItem, foldIndex, *) {
    if (!IsObject(tableItem) || foldIndex < 1 || foldIndex > tableItem.Folds.Length)
        return
    UIMacroPosSettingGui.ShowGui(tableItem, foldIndex)
}
