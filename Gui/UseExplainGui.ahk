#Requires AutoHotkey v2.0

; 使用说明按打开的配置独立读取，编辑时保留图片草稿，保存后才更新配置目录。
class UseExplainGui {
    ui := ""
    _closeKeys := []
    CheckClipboardAction := ObjBindMethod(this, "CheckClipboard")

    Hwnd() => IsObject(this.ui) ? this.ui.wpfHwnd : 0

    ShowGui(SettingPath) {
        if IsObject(this.ui) {
            if (SettingPath = this.SettingPath) {
                try WinActivate("ahk_id " this.Hwnd())
                return
            }
            if !this._CanDiscard()
                return
            this._CloseWindow()
        }
        this.SettingPath := SettingPath
        this.imageDir := RmtPaths.Join(SettingPath, "Images\UseExplain")
        this.file := RmtPaths.Join(SettingPath, "使用说明&署名.txt")
        this.editing := false
        this.expanded := false
        this._imgBound := Map()
        this.tempImages := []
        this._BuildAndShow()
        this._ReadData()
        if !XamlWin.Open(this.ui, "", XamlWin.Owner(this))
            this._CloseWindow()
    }

    _BuildAndShow() {
        title := GetLang("使用说明")
        main := XAML_Generator("Grid").Background("{DynamicResource BgColor}").TextElement_FontSize(XAMLHost.FontSize())
            .TextElement_FontFamily(MainSoftData.FontType)
        main.Rows(30, "*", "Auto")
        XAMLHost.AddTitleBar(main, title)
        body := main.Add("Grid").Grid_Row(1).Margin("22,16,22,10")
        body.Rows("Auto", "*", "Auto")
        meta := body.Add("StackPanel").Name("GuideMeta")
        card := meta.Add("Border").CornerRadius("{DynamicResource CardRadius}").Padding("14,10")
            .Background("{DynamicResource IconBadgeBg}").Margin("0,0,0,10").Add("Grid")
        card.Cols("Auto", "*", "Auto")
        SettingMgrGui.Glyph(card, "layer", 26, "TextLink").Margin("0,0,12,0")
        profile := card.Add("StackPanel").Grid_Column(1)
        profile.Add("TextBlock").Text(GetLang("配置名称")).FontSize(12).Foreground("{DynamicResource TextSub}")
        SplitPath(this.SettingPath, &name)
        profile.Add("TextBlock").Text(name).FontWeight("SemiBold").FontSize(17).TextTrimming("CharacterEllipsis")
            .ToolTip(SubStr(name, 1, 1) == "{" ? "{}" name : name)
        SettingMgrGui.DialogButton(card, "BtnEdit", "编辑说明", "edit").Grid_Column(2).VerticalAlignment("Center")
        card.Add("TextBlock").Grid_Column(2).Name("EditStatus").Text(GetLang("正在编辑"))
            .Visibility("Collapsed").VerticalAlignment("Center").Foreground("{DynamicResource TextLink}")
        for key, label in Map("Author", "作者", "Effect", "配置作用") {
            row := meta.Add("Grid").Margin("0,0,0,8")
            row.Cols(CmdEditorForm.LabelWidth(), "*")
            CmdEditorForm.Label(row, label).Grid_Column(0).VerticalAlignment("Top").Margin("0,5,0,0")
            field := row.Add("Grid").Grid_Column(1)
            this._Field(field, key, key == "Author" ? "请填写作者名称" : "请简要说明配置用途")
                .Height(key == "Author" ? 30 : 62)
        }
        op := body.Add("Border").Grid_Row(1).BorderBrush("{DynamicResource EditStroke}").BorderThickness(1)
            .CornerRadius("{DynamicResource CardRadius}").Background("{DynamicResource ControlBg}").Add("Grid")
        op.Rows("Auto", "*")
        tools := op.Add("Grid").Margin("12,6,6,6")
        tools.Cols("*", "Auto")
        CmdEditorForm.Label(tools, "操作说明").Width("Auto").HorizontalAlignment("Left")
        SettingMgrGui.DialogButton(tools, "BtnExpand", "展开", "arrow_up_right").Grid_Column(1)
        SettingMgrGui.DialogButton(tools, "BtnCollapse", "收起", "arrow_left").Grid_Column(1).Visibility("Collapsed")
        this._Field(op.Add("Grid").Grid_Row(1).Margin("6,0,6,6"), "Oper", "请填写操作步骤或注意事项")
            .SetProp("TextBlock.LineHeight", XAMLHost.FontSize(10)).IsUndoEnabled("True")
        media := body.Add("Grid").Grid_Row(2).Name("ImageHost").Margin("0,10,0,0")
        media.Cols(CmdEditorForm.LabelWidth(), "*", "Auto")
        CmdEditorForm.Label(media, "图片")
        media.Add("ScrollViewer").Grid_Column(1).HorizontalScrollBarVisibility("Auto").VerticalScrollBarVisibility("Disabled")
            .Add("StackPanel").Name("ImageStrip").Orientation("Horizontal")
        actions := media.Add("StackPanel").Grid_Column(2).Name("ImageActions").VerticalAlignment("Center")
        SettingMgrGui.DialogButton(actions, "BtnSelectImage", "选择图片", "image_add")
        SettingMgrGui.DialogButton(actions, "BtnScreenShot", "截图", "screenshot").Margin("4,6,4,0")
        foot := main.Add("Border").Grid_Row(2).BorderThickness("0,1,0,0").BorderBrush("{DynamicResource EditStroke}")
            .Background("{DynamicResource ControlBg}").Padding("18,12").Add("Grid")
        foot.Cols("*", "Auto", "Auto")
        foot.Add("TextBlock").Name("GuideHint").Text(GetLang("点击图片可放大查看。")).VerticalAlignment("Center")
            .FontSize(13).Foreground("{DynamicResource TextSub}").TextTrimming("CharacterEllipsis")
        SettingMgrGui.DialogButton(foot, "BtnCancel", "取消").Grid_Column(1)
        SettingMgrGui.DialogButton(foot, "BtnSure", "保存说明", "save", true).Grid_Column(2)
        SettingMgrGui.DialogButton(foot, "BtnClose", "关闭", "", true).Grid_Column(2)
        tmp := StrReplace(XAML_TEMPLATE, "%CaptionHeight%", "30")
        this.ui := XAMLHost(StrReplace(tmp, "%app%", main.ToString()))
        this.ui.xaml := StrReplace(this.ui.xaml, 'Width="940" Height="700"', 'Title="' EscapeXamlXml(title) '" Width="760" Height="680" MinWidth="560" MinHeight="530"')
        this.ui.xaml := StrReplace(this.ui.xaml, "%resources%", "")
        this.ui.OnEvent("Window", "Closing", XamlWin.BindCurrent(this, "OnWindowClosing"))
        this.ui.OnEvent("Window", "LoadedHwnd", XamlWin.BindCurrent(this, "OnWindowLoad"))
        for button, method in Map("BtnClosePanel", "OnCancelClick", "BtnClose", "OnCancelClick",
            "BtnSelectImage", "OnSelectImage", "BtnScreenShot", "OnScreenShot", "BtnSure", "OnClickSureBtn",
            "BtnExpand", "_Expand", "BtnCollapse", "_Expand", "BtnEdit", "_Edit", "BtnCancel", "_CancelEdit")
            this.ui.OnEvent(button, "Click", XamlWin.BindCurrent(this, method))
    }

    _Field(host, key, placeholder) {
        multi := key != "Author"
        box := host.Add("TextBox").Name(key "Con").IsReadOnly("True").SetProp("AutomationProperties.Name", GetLang(
            key == "Author" ? "作者" : key == "Effect" ? "配置作用" : "操作说明"))
        if multi
            box.Style("{StaticResource RmtMultiLineTextBox}").AcceptsReturn("True").TextWrapping("Wrap")
                .VerticalScrollBarVisibility("Auto").HorizontalScrollBarVisibility("Disabled").Padding("5,3")
        else
            box.Style("{StaticResource RmtSingleLineTextBox}").VerticalContentAlignment("Center")
        label := host.Add("TextBlock").Name(key "Hint").Text(GetLang(placeholder)).IsHitTestVisible("False")
            .Margin(multi ? "10,6,8,0" : "5,0").VerticalAlignment(multi ? "Top" : "Center")
            .Foreground("{DynamicResource TextSub}").Opacity("0.75").TextTrimming("CharacterEllipsis")
        style := label.Add("TextBlock.Style").Add("Style").TargetType("TextBlock")
        style.Add("Setter").Property("Visibility").Value("Collapsed")
        style.Add("Style.Triggers").Add("DataTrigger").Binding("{Binding Text, ElementName=" key "Con}").Value("")
            .Add("Setter").Property("Visibility").Value("Visible")
        return box
    }

    _ReadData() {
        this.fileStamp := FileStamp(this.file)
        this.original := RmtPaths.PathMap()
        this.ImagePathArr := []
        loop files RmtPaths.Join(this.imageDir, "*.*") {
            if !RegExMatch(A_LoopFileExt, "i)^(png|jpe?g|bmp|gif|webp)$") || InStr(A_LoopFileAttrib, "L")
                continue
            this.original[A_LoopFileFullPath] := FileStamp(A_LoopFileFullPath)
            this.ImagePathArr.Push(A_LoopFileFullPath)
        }
        for field, key in Map("AuthorCon", "Author", "EffectCon", "Effect", "OperCon", "Operation")
            this.ui.Update(field, "Text", this._ReadExplain(key))
        this._SetMode(false)
    }

    _SetMode(edit) {
        this.editing := edit
        for key, hint in Map("Author", "请填写作者名称", "Effect", "请简要说明配置用途", "Oper", "请填写操作步骤或注意事项") {
            this.ui.Update(key "Con", "IsReadOnly", edit ? "False" : "True")
            this.ui.Update(key "Con", "Background", edit ? "{DynamicResource InputBg}" : "Transparent")
            this.ui.Update(key "Con", "Foreground", edit ? "{DynamicResource InputText}" : "{DynamicResource TextMain}")
            this.ui.Update(key "Con", "BorderBrush", edit ? "{DynamicResource InputStroke}" : "Transparent")
            this.ui.Update(key "Hint", "Text", GetLang(edit ? hint : "未填写"))
        }
        this.RefreshImages()
    }

    _Layout() {
        changes := []
        for key, visible in Map("BtnEdit", !this.editing, "EditStatus", this.editing, "BtnClose", !this.editing,
            "BtnCancel", this.editing, "BtnSure", this.editing, "ImageActions", this.editing,
            "BtnExpand", !this.expanded, "BtnCollapse", this.expanded, "GuideMeta", !this.expanded,
            "ImageHost", !this.expanded && (this.editing || this.ImagePathArr.Length),
            "GuideHint", !this.expanded && !this.editing && this.ImagePathArr.Length)
            changes.Push({ControlName: key, PropertyName: "Visibility", Value: visible ? "Visible" : "Collapsed"})
        this.ui.BatchUpdate(changes)
    }

    _Expand(*) {
        ; 不重建文本框，保留滚动位置、选区及撤销记录。
        this.expanded := !this.expanded
        this._Layout()
    }

    _Edit(*) {
        this._baseline := this.ui.Query("AuthorCon", "EffectCon", "OperCon")
        this._SetMode(true)
    }

    _CanDiscard() {
        if !this.editing
            return true
        changed := this.original.Count != this.ImagePathArr.Length
        for path in this.ImagePathArr
            changed := changed || !this.original.Has(path)
        for field, value in this.ui.Query("AuthorCon", "EffectCon", "OperCon")
            changed := changed || this._ExplainSave(value) !== this._ExplainSave(this._baseline[field])
        return !changed || RmtDialog.Confirm(GetLang("放弃未保存的修改？"), GetLang("使用说明"), this.Hwnd())
    }

    _CancelEdit(*) {
        if this._CanDiscard()
            this._ResetEditor()
    }

    _ResetEditor(*) {
        this.expanded := false
        this._ClearDraft()
        this._ReadData()
    }

    _ExplainLoad(text) {
        text := StrReplace(String(text), "⫶", "`n")
        return StrReplace(StrReplace(text, "`r`n", "`n"), "`r", "`n")
    }

    _ExplainSave(text) {
        return StrReplace(StrReplace(String(text), "`r`n", "`n"), "`r", "`n")
    }

    _ImageCardXml(index, path) {
        src := EscapeXamlXml(RmtPaths.AppImage(path))
        markup := '<Grid xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Margin="0,0,8,0">'
            . '<Button Name="BtnPreview_' index '" Width="126" Height="76" Padding="3" ToolTip="' EscapeXamlXml(GetLang("预览")) '">'
            . XamlFluentButtonStyleElement()
            . '<Image Stretch="Uniform"><Image.Source><BitmapImage UriSource="' src '" CacheOption="OnLoad" CreateOptions="IgnoreImageCache"/></Image.Source></Image></Button>'
        if this.editing
            markup .= '<Button Name="BtnImgClose_' index '" Width="22" Height="22" MinHeight="0" Padding="0" HorizontalAlignment="Right" VerticalAlignment="Top"'
                . ' FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11" Content="' Chr(0xE711) '" ToolTip="' EscapeXamlXml(GetLang("删除")) '">'
                . XamlFluentButtonStyleElement() '</Button>'
        return markup '</Grid>'
    }

    RefreshImages() {
        this._Layout()
        updates := [{ControlName: "ImageStrip", PropertyName: "ClearItems", Value: ""}]
        for i, path in this.ImagePathArr
            updates.Push({ControlName: "ImageStrip", PropertyName: "AddXamlItem", Value: this._ImageCardXml(i, path)})
        this.ui.BatchUpdate(updates)
        for i, path in this.ImagePathArr {
            this._BindImage("BtnPreview_" i, "_Preview", i)
            if this.editing
                this._BindImage("BtnImgClose_" i, "RemoveImage", i)
        }
    }

    _BindImage(name, method, index) {
        if this._imgBound.Has(name)
            this.ui.BindEventBatched(name, "Click")
        else {
            this._imgBound[name] := true
            this.ui.OnEvent(name, "Click", XamlWin.BindCurrent(this, method, index))
        }
    }

    _Preview(index, *) {
        if !this.ImagePathArr.Has(index)
            return
        image := XAML_Generator("Image").Stretch("Uniform").Margin(12)
        image.Add("Image.Source").Add("BitmapImage").UriSource(RmtPaths.AppImage(this.ImagePathArr[index]))
            .CacheOption("OnLoad").CreateOptions("IgnoreImageCache")
        preview := XamlWin.Create(GetLang("预览"), image, 860, 620)
        XamlWin.Open(preview, "", this.Hwnd())
    }

    RemoveImage(index, *) {
        if this.editing && this.ImagePathArr.Has(index) {
            this.ImagePathArr.RemoveAt(index)
            this.RefreshImages()
        }
    }

    _AddImage(path) {
        if !this.editing || !FileExist(path)
            return
        SplitPath(path, &name)
        for current in this.ImagePathArr {
            SplitPath(current, &other)
            if (name = other) {
                RmtDialog.Info(GetLang("该图片已添加，请勿重复添加！！！"), GetLang("提示"), this.Hwnd())
                return
            }
        }
        this.ImagePathArr.Push(path)
        this.RefreshImages()
    }

    OnSelectImage(*) {
        path := FileSelect(1, , GetLang("选择图片"), "Image Files (*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.webp)")
        if (path != "")
            this._AddImage(path)
    }

    OnScreenShot(*) {
        if !RunScreenCapture(this.CheckClipboardAction)
            TogSelectArea(true, XamlWin.BindCurrent(this, "OnScreenShotGetArea"))
    }

    _TempPath() {
        loop {
            path := RmtPaths.Cache("UseExplain-" A_Now "-" A_TickCount "-" Random(100000, 999999) ".png")
            if !FileExist(path)
                return path
        }
    }

    _CapturePath() {
        path := this._TempPath()
        this.tempImages.Push(path)
        return path
    }

    CheckClipboard() {
        if !this.editing || !IsObject(this.ui) {
            SetTimer(this.CheckClipboardAction, 0)
            return
        }
        if DllCall("IsClipboardFormatAvailable", "uint", 8) {
            SetTimer(this.CheckClipboardAction, 0)
            path := this._CapturePath()
            SaveClipToBitmap(path)
            this._AddImage(path)
        }
    }

    OnScreenShotGetArea(x1, y1, x2, y2) {
        if !this.editing
            return
        path := this._CapturePath()
        ScreenShot(x1, y1, x1 == x2 ? x2 + 1 : x2, y1 == y2 ? y2 + 1 : y2, path)
        this._AddImage(path)
    }

    _ClearDraft() {
        SetTimer(this.CheckClipboardAction, 0)
        for path in this.tempImages
            try FileDelete(path)
        this.tempImages := []
        this.editing := false
    }

    _ReadExplain(key) {
        path := this.file
        section := "Instructions for Use & Attribution"
        val := CfgRead(path, section, key, "")
        if (val != "")
            return this._ExplainLoad(val)
        try val := IniRead(path, section, key, "")
        catch
            val := ""
        if (val == "" || val == "ERROR")
            return ""
        if (SubStr(val, 1, 1) == '"' && SubStr(val, -1) == '"')
            val := SubStr(val, 2, StrLen(val) - 2)
        return this._ExplainLoad(val)
    }

    _CheckDraft() {
        if !DirExist(this.SettingPath)
            throw Error(GetLang("目录不存在") " " this.SettingPath)
        Compat_RejectReparseAncestors(this.imageDir)
        FolderPackager._RejectReparsePoint(this.file)
        FolderPackager._RejectReparsePoint(this.file ".tmp")
        if FileStamp(this.file) != this.fileStamp
            throw Error(GetLang("说明文件已变化，请重新打开使用说明。"))
    }

    _SaveData() {
        values := this.ui.Query("AuthorCon", "EffectCon", "OperCon")
        section := "Instructions for Use & Attribution"
        this._CheckDraft()
        root := Cfg_Load(this.file, true).Clone()
        fields := Cfg_Seg(root, section).Clone()
        for field, key in Map("AuthorCon", "Author", "EffectCon", "Effect", "OperCon", "Operation")
            fields[key] := this._ExplainSave(values[field])
        root[section] := fields

        ; 只替换本次编辑涉及的图片。先移开旧图，写入失败则回滚，不触碰外部原图。
        removed := this.original.Clone()
        added := []
        for path in this.ImagePathArr {
            if removed.Has(path)
                removed.Delete(path)
            else
                added.Push(path)
        }
        moved := Map()
        copied := []
        try {
            if added.Length && !DirExist(this.imageDir)
                DirCreate(this.imageDir)
            for path, stamp in removed {
                if (FileStamp(path) != stamp)
                    throw Error(GetLang("图片已变化，请重新打开使用说明。"))
                temp := this._TempPath()
                FileMove(path, temp)
                moved[path] := temp
            }
            for path in added {
                SplitPath(path, &name)
                dest := RmtPaths.Join(this.imageDir, name)
                FileCopy(path, dest, false)
                copied.Push(dest)
            }
            this._CheckDraft()
            Cfg_WriteRoot(root, this.file)
        } catch as err {
            for path in copied
                try FileDelete(path)
            for path, temp in moved {
                try FileMove(temp, path)
                catch as restoreErr
                    RMTLogConfig("使用说明", restoreErr.Message " " temp, RMT_LV_ERROR)
            }
            throw err
        }
        for path, temp in moved
            try FileDelete(temp)
    }

    OnClickSureBtn(*) {
        if !this.editing
            return
        try this._SaveData()
        catch as err {
            RmtDialog.Info(err.Message, GetLang("错误"), this.Hwnd())
            return
        }
        this._ResetEditor()
    }

    OnWindowLoad(*) {
        XamlWin.OnLoadTheme(this.ui)
        this._closeKeys := WinHotkey.Register(["$!F4"], ObjBindMethod(this, "OnCancelClick"), this.Hwnd())
    }

    OnWindowClosing(*) {
        WinHotkey.UnregisterAll(this._closeKeys)
        this._closeKeys := []
        this._ClearDraft()
        this.ui := ""
    }

    OnCancelClick(*) {
        if !this._CanDiscard()
            return
        this._CloseWindow()
    }

    _CloseWindow() {
        if IsObject(this.ui)
            try this.ui.Update("Window", "Close", "")
        this.OnWindowClosing()
    }
}
