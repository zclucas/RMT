#Requires AutoHotkey v2.0

; 流程控制指令编辑器
; 选项：循环-下一轮 / 循环-跳出 / 分支-跳出 / 区块-跳出

class FlowControlGui {
    static Options := FlowControlActions()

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
        body.Rows("36", "Auto", "12", "40")
        body.Cols(CmdEditorForm.LabelWidth(), "*")

        tip := GetLang("循环-下一轮：直接进入上层循环的下一轮`n循环-跳出：跳出上层循环`n分支-跳出：跳出上层分支`n区块-跳出：跳出上层区块")
        CmdEditorForm.Label(body, "类型").Grid_Row(0).Grid_Column(0).ToolTip(tip)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())

        cb := body.Add("ComboBox").Grid_Row(0).Grid_Column(1).Name("ActionCon").Height(26).MinHeight(26)
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
        cb.ToolTip(tip)
        for opt in FlowControlGui.Options
            cb.Add("ComboBoxItem").Content(GetLang(opt))

        levelRow := body.Add("Grid").Grid_Row(1).Grid_ColumnSpan(2).Name("LevelRow")
            .Height(36).Margin("0,8,0,0").Visibility("Visible")
        levelRow.Cols(CmdEditorForm.LabelWidth(), "*")
        levelTip := GetLang("输入大于0的整数或选择变量。")
        CmdEditorForm.Label(levelRow, "层数").Grid_Column(0).ToolTip(levelTip)
            .VerticalAlignment("Center").Foreground("{DynamicResource TextMain}").FontSize(CmdEditorForm.FontSize())
        levelRow.Add("ComboBox").Grid_Column(1).Name("LevelCon").Height(26).MinHeight(26)
            .IsEditable("True")
            .VerticalAlignment("Center").VerticalContentAlignment("Center").FontSize(CmdEditorForm.FontSize())
            .Foreground("{DynamicResource InputText}").Background("{DynamicResource InputBg}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness("1")
            .ToolTip(levelTip)

        btnRow := body.Add("StackPanel").Grid_Row(3).Grid_ColumnSpan(2).Orientation("Horizontal").HorizontalAlignment("Center").VerticalAlignment("Center")
        AddCmdOkBtn(btnRow)

        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", titleHeight)
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToStringAndRelease()), "", this.OwnerHwnd)
        CmdEditorForm.ApplyWindowSize(this.ui, title, 420, this.OwnerHwnd, Map(
            "SizeToContent", "Height",
            "MinHeight", titleHeight + 112
        ))
        this.ui.xaml := StrReplace(this.ui.xaml, 'FontFamily="Segoe UI Variable Display, Segoe UI, sans-serif"', 'FontFamily="' MainSoftData.FontType '"')
        this.ui.xaml := StrReplace(this.ui.xaml, '%resources%', '')

        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        this.ui.OnEvent("BtnClosePanel", "Click", XamlWin.BindCurrent(this, "OnCancelClick"))
        BindCmdEditorChrome(this.ui, 10015, "#指令手册/流程控制")
        this.ui.OnEvent("ActionCon", "SelectionChanged", XamlWin.BindCurrent(this, "OnActionChanged"))
        this.ui.OnEvent("BtnOk", "Click", XamlWin.BindCurrent(this, "OnClickSureBtn"))

        XamlWin.OpenNoWait(this.ui, "", XamlWin.Owner(this))
    }

    _PopulateActionCombo() {
        action := "循环-下一轮"
        levels := "1"
        if (this.Cmd != "") {
            arr := StrSplit(this.Cmd, "_", , 3)
            if (arr.Length >= 2) {
                key := GetConfigKey(arr[2], FlowControlGui.Options)
                if (key != "")
                    action := key
            }
            if (arr.Length >= 3 && Trim(arr[3]) != "")
                levels := Trim(arr[3])
        }

        selIdx := 0
        for idx, opt in FlowControlGui.Options {
            if (opt == action) {
                selIdx := idx - 1
                break
            }
        }
        items := VariableInputItems("count")
        batch := [{ControlName:"ActionCon", PropertyName:"SelectedIndex", Value:String(selIdx)},
            {ControlName:"LevelCon", PropertyName:"ClearItems", Value:""}]
        for name in items
            batch.Push(CmdEditorForm.ComboItemUpdate("LevelCon", name))
        batch.Push({ControlName:"LevelCon", PropertyName:"Text", Value:GetVariableComboText(items, levels)})
        batch.Push({ControlName:"LevelRow", PropertyName:"Visibility", Value:this._LevelVisibility(action)})
        this.ui.BatchUpdate(batch)
    }

    _LevelVisibility(action) {
        return "Visible"
    }

    OnActionChanged(*) {
        this.ui.Update("LevelRow", "Visibility", this._LevelVisibility(this._SelectedAction()))
    }

    Hwnd() {
        return IsObject(this.ui) ? this.ui.hwnd : 0
    }

    _SelectedAction() {
        index := this.ui.Query("ActionCon>SelectedIndex")
        return FlowControlGui.Options[IsInteger(index) && FlowControlGui.Options.Has(index + 1) ? index + 1 : 1]
    }

    GetCommandStr() {
        action := this._SelectedAction()
        cmd := Trim(GetLang("流程控制")) "_" Trim(GetLang(action))
        levels := VariableInputText(Trim(this.ui.Query("LevelCon")))
        if (levels == "" || IsNumber(levels))
            levels := IsInteger(levels) && Integer(levels) > 0 ? Integer(levels) : 1
        return cmd "_" levels
    }

    OnClickSureBtn(*) {
        levels := VariableInputText(Trim(this.ui.Query("LevelCon")))
        if (levels == "" || (IsNumber(levels) && (!IsInteger(levels) || Integer(levels) <= 0))) {
            RmtDialog.Info(GetLang("请输入大于0的整数"))
            return
        }
        cmd := this.GetCommandStr()
        if (this.SureBtnAction != "")
            this.SureBtnAction.Call(cmd)
        this._CloseWindow()
    }

    OnCancelClick(*) {
        this._CloseWindow()
    }

    OnWindowLoad(state, ctrl, event) {
        XamlWin.OnLoadTheme(this.ui)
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
