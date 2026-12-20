#Requires AutoHotkey v2.0

; 流程控制指令编辑器
; 选项：循环-跳过本轮 / 循环-跳出 / 分支-跳出 / 区块-跳出

class FlowControlGui {
    static Options := ["循环-跳过本轮", "循环-跳出", "分支-跳出", "区块-跳出"]

    __New() {
        this.ui := ""
        this.OwnerHwnd := ""
        this.SureBtnAction := ""
        this.Cmd := ""
        this.ParentTile := ""
        this.WindowBindingContext := ""
    }

    ShowGui(cmd := "", isNew := false, parentTile := "", bindingContext := "") {
        this.Cmd := cmd
        this.ParentTile := parentTile != "" ? parentTile " - " : ""
        this.WindowBindingContext := bindingContext

        if (this.ui != "" && IsObject(this.ui)) {
            this._CloseWindow()
        }

        title := this.ParentTile GetLang("流程控制")
        titleHeight := XAMLHost.CmdTitleBarHeight()
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(CmdEditorForm.FontSize())
        main.Rows(titleHeight, "*")
        XAMLHost.AddCmdTitleBar(main, title, titleHeight, , , , , , false)
        body := main.Add("Grid").Grid_Row(1).Margin("16,12,16,12")
        body.Rows("36", "8", "36", "12", "40")
        body.Cols(CmdEditorForm.LabelWidth(), "*")

        tip := GetLang("循环-跳过本轮：跳过本轮循环，即立即结束本轮循环`n循环-跳出：跳出上层循环`n分支-跳出：跳出上层分支`n区块-跳出：跳出上层区块")
        CmdEditorForm.Label(body, "流程控制").Grid_Row(0).Grid_Column(0).ToolTip(tip)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())

        cb := body.Add("ComboBox").Grid_Row(0).Grid_Column(1).Name("ActionCon").Height(26).MinHeight(26)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        cb.ToolTip(tip)
        for opt in FlowControlGui.Options
            cb.Add("ComboBoxItem").Content(GetLang(opt))

        levelTip := GetLang("跳出或跳过几层上层结构，默认 1。")
        CmdEditorForm.Label(body, "层数").Grid_Row(2).Grid_Column(0).ToolTip(levelTip)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        body.Add("TextBox").Grid_Row(2).Grid_Column(1).Name("LevelCon").Height(26).MinHeight(26)
            .Style("{StaticResource RmtSingleLineTextBox}")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ToolTip(levelTip)

        btnRow := body.Add("StackPanel").Grid_Row(4).Grid_ColumnSpan(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 420, this.OwnerHwnd, Map(
            "SizeToContent", "Height",
            "MinHeight", titleHeight + 112
        ))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, "#指令手册/流程控制")
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

        this.ui.Show()
    }

    _PopulateActionCombo() {
        action := "循环-跳过本轮"
        levels := "1"
        if (this.Cmd != "") {
            arr := StrSplit(this.Cmd, "_")
            if (arr.Length >= 2) {
                key := GetLangKey(arr[2])
                if (key != "")
                    action := key
            }
            if (arr.Length >= 3 && IsInteger(arr[3]) && Integer(arr[3]) >= 1)
                levels := String(Integer(arr[3]))
        }

        selIdx := 0
        for idx, opt in FlowControlGui.Options {
            if (opt == action) {
                selIdx := idx - 1
                break
            }
        }
        this.ui.Update("ActionCon", "SelectedIndex", String(selIdx))
        this.ui.Update("LevelCon", "Text", levels)
    }

    Hwnd() {
        return IsObject(this.ui) ? this.ui.hwnd : 0
    }

    GetCommandStr() {
        selText := this.ui.Query("ActionCon")
        action := GetLangKey(selText)
        if (action == "")
            action := FlowControlGui.Options[1]
        lvlText := Trim(this.ui.Query("LevelCon"))
        levels := (IsInteger(lvlText) && Integer(lvlText) >= 1) ? Integer(lvlText) : 1
        return GetLang("流程控制") "_" GetLang(action) "_" levels
    }

    OnClickSureBtn(*) {
        cmd := this.GetCommandStr()
        if (this.SureBtnAction != "")
            this.SureBtnAction.Call(cmd)
        this._CloseWindow()
    }

    OnCancelClick(*) {
        this._CloseWindow()
    }

    OnWindowLoad(state, ctrl, event) {
        this._PopulateActionCombo()
    }

    OnWindowClosing(state, ctrl, event) {
        this.ui := ""
    }

    _CloseWindow() {
        if (IsObject(this.ui)) {
            ui := this.ui
            this.ui := ""
            try ui.Update("Window", "Close", "")
        }
    }
}
