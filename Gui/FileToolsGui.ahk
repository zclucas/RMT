#Requires AutoHotkey v2.0

class ToolFileGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false
    entries := []
    plan := []
    snapshot := ""
    search := ""
    searchTimer := 0

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        this.instance := inst := ToolFileGui()
        inst.Show()
    }

    Show() {
        this.closed := false
        this.ui := XamlWin.Create(GetLang("文件管理"), this.BuildContent(), 1000, 880)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        for spec in [["FileFolder", "Folder"], ["FileBrowse", "Browse"], ["FileLoad", "Load"],
            ["FileDelete", "Delete"], ["FilePreview", "Preview"], ["FileRename", "Rename"],
            ["FileSearch", "StartSearch"], ["FileSearchStop", "StopSearch"]]
            this.ui.OnEvent(spec[1], "Click", ObjBindMethod(this, spec[2]))
        this.ui.OnEvent("FileItems", "SelectionChanged", ObjBindMethod(this, "SelectItem"))
        this.ui.OnEvent("FileMode", "SelectionChanged", ObjBindMethod(this, "ModeChanged"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin(14).Rows("Auto", "Auto", "Auto", "Auto", "*", "Auto", "Auto", "Auto", "Auto", "Auto", "*", "Auto")
        row := CmdEditorForm.Row(body, "目录").Grid_Row(0)
        CmdEditorForm.TextBox(row, "FileDir").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
        searchForm := body.Add("Grid").Grid_Row(1).Cols("*", 12, "*").Rows("Auto", "Auto")
        row := CmdEditorForm.Row(searchForm, "关键词").Grid_Row(0)
        CmdEditorForm.TextBox(row, "FileSearchQuery").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("模糊匹配不区分大小写，空格分隔多个关键词；留空匹配全部。正则可用 i) 忽略大小写。"))
        row := CmdEditorForm.Row(searchForm, "匹配方式").Grid_Row(0).Grid_Column(2)
        combo := CmdEditorForm.Combo(row, "FileSearchMode").Grid_Column(1).SelectedIndex(0)
        for text in GetLangArr(["模糊匹配", "正则匹配"])
            combo.Add("ComboBoxItem").Content(text)
        row := CmdEditorForm.Row(searchForm, "后缀筛选").Grid_Row(1)
        CmdEditorForm.TextBox(row, "FileSearchExt").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("例如 txt;pdf;png，也支持 .txt、*.txt；留空不限后缀。"))
        row := CmdEditorForm.Row(searchForm, "查找范围").Grid_Row(1).Grid_Column(2)
        combo := CmdEditorForm.Combo(row, "FileSearchScope").Grid_Column(1).SelectedIndex(0)
        for text in GetLangArr(["文件名", "完整路径", "文件内容"])
            combo.Add("ComboBoxItem").Content(text)
        combo.ToolTip(GetLang("文件内容支持 UTF-8、带 BOM 的 UTF-16 文本；跳过二进制及超过 8 MB 的文件。"))
        searchBar := body.Add("StackPanel").Grid_Row(2)
        buttons := searchBar.Add("WrapPanel").Margin("0,6")
        buttons.Add("Button").Name("FileSearch").Content(GetLang("查找文件")).MinWidth(100).Height(30).Margin("0,0,8,0")
        buttons.Add("Button").Name("FileSearchStop").Content(GetLang("停止")).IsEnabled("False").MinWidth(80).Height(30).Margin("0,0,16,0")
        buttons.Add("CheckBox").Name("FileSearchRecursive").Content(GetLang("包含子目录")).IsChecked("True").VerticalAlignment("Center").Margin("0,0,16,0")
        buttons.Add("CheckBox").Name("FileSearchFolders").Content(GetLang("包含文件夹")).VerticalAlignment("Center")
        searchBar.Add("TextBlock").Name("FileSearchStatus").TextWrapping("Wrap").Margin("0,0,0,4")
        bar := body.Add("WrapPanel").Grid_Row(3).Margin("0,6")
        for spec in [["FileFolder", "选择目录"], ["FileLoad", "读取目录"], ["FileBrowse", "选择文件"]]
            bar.Add("Button").Name(spec[1]).Content(GetLang(spec[2])).MinWidth(100).Height(30).Margin("0,0,8,0")
        body.Add("ListBox").Grid_Row(4).Name("FileItems").MinHeight(90)
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
            .ScrollViewer_HorizontalScrollBarVisibility("Auto")
        row := CmdEditorForm.Row(body, "路径").Grid_Row(5)
        CmdEditorForm.TextBox(row, "FileTarget").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("可粘贴长路径、保留名称及末尾带点或空格的路径。"))
        body.Add("Button").Grid_Row(6).Name("FileDelete").Content(GetLang("永久删除")).HorizontalAlignment("Right").MinWidth(110).Height(30).Margin("0,4")
        settings := body.Add("Grid").Grid_Row(7).Cols("*", 12, "*").Rows("Auto", "Auto", "Auto")
        row := CmdEditorForm.Row(settings, "方式").Grid_Row(0)
        combo := CmdEditorForm.Combo(row, "FileMode").Grid_Column(1).SelectedIndex(0)
        for key in ["文本替换", "正则替换", "自增编号"]
            combo.Add("ComboBoxItem").Content(GetLang(key))
        row := CmdEditorForm.Row(settings, "文件筛选").Grid_Row(0).Grid_Column(2)
        CmdEditorForm.TextBox(row, "FileFilter").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("正则匹配完整文件名，留空选择全部文件。"))
        row := CmdEditorForm.Row(settings, "查找").Grid_Row(1)
        CmdEditorForm.TextBox(row, "FileFind").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
        row := CmdEditorForm.Row(settings, "替换").Grid_Row(1).Grid_Column(2)
        CmdEditorForm.TextBox(row, "FileReplace").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}")
            .ToolTip(GetLang("替换后的文本；自增编号时作为名称前缀。保留扩展名。"))
        row := CmdEditorForm.Row(settings, "起始序号").Grid_Row(2)
        CmdEditorForm.TextBox(row, "FileStart").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text("1").IsEnabled("False")
        row := CmdEditorForm.Row(settings, "序号位数").Grid_Row(2).Grid_Column(2)
        CmdEditorForm.TextBox(row, "FileDigits").Grid_Column(1).Style("{StaticResource RmtSingleLineTextBox}").Text("3").IsEnabled("False")
        body.Add("CheckBox").Grid_Row(8).Name("FileRecursive").Content(GetLang("包含子目录")).Margin("0,6")
        body.Add("Button").Grid_Row(9).Name("FilePreview").Content(GetLang("预览重命名")).HorizontalAlignment("Right").MinWidth(120).Height(30).Margin("0,4")
        body.Add("TextBox").Grid_Row(10).Name("FileResult").IsReadOnly("True").AcceptsReturn("True").MinHeight(90)
            .Style("{StaticResource RmtMultiLineTextBox}").ScrollViewer_VerticalScrollBarVisibility("Auto")
            .ScrollViewer_HorizontalScrollBarVisibility("Auto").TextWrapping("NoWrap")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        body.Add("Button").Grid_Row(11).Name("FileRename").Content(GetLang("执行重命名")).HorizontalAlignment("Right").MinWidth(120).Height(32).Margin("0,8,0,0")
        body.InjectResources(XamlFluentButtonStyle())
        return body
    }

    Folder(*) {
        if (this.busy)
            return
        path := DirSelect(, 0, GetLang("选择目录"))
        if (path != "") {
            this.ui.Update("FileDir", "Text", path)
            this.ui.Update("FileTarget", "Text", path)
            this.Load()
        }
    }

    Browse(*) {
        if (this.busy)
            return
        path := FileSelect(1, , GetLang("选择文件"))
        if (path != "")
            this.ui.Update("FileTarget", "Text", path)
    }

    Load(*) {
        if (this.busy)
            return
        try {
            dir := RmtFileTools.Path(this.ui.Query("FileDir"))
            this.plan := [], this.snapshot := ""
            this.entries := []
            this.ui.Update("FileItems", "ClearItems", "")
            for entry in RmtFileTools.Entries(dir) {
                this.entries.Push(entry)
                item := XAML_Generator("ListBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation").Content((entry.attr & 16 ? "[D] " : "[F] ") entry.name)
                this.ui.Update("FileItems", "AddXamlItem", item.ToString())
            }
        } catch as error
            this.Error(error)
    }

    StartSearch(*) {
        if (this.busy || this.closed)
            return
        try {
            checked(name) => this.ui.Query(name ">IsChecked") == "True" || this.ui.Query(name ">IsChecked") == "1"
            scan := RmtFileSearch(RmtFileTools.Path(this.ui.Query("FileDir")), this.ui.Query("FileSearchQuery"),
                this.ui.Query("FileSearchExt"), Integer(this.ui.Query("FileSearchMode>SelectedIndex")),
                Integer(this.ui.Query("FileSearchScope>SelectedIndex")), checked("FileSearchRecursive"), checked("FileSearchFolders"))
            this.search := scan, this.busy := true
            this.plan := [], this.snapshot := "", this.entries := []
            this.ui.Update("FileItems", "ClearItems", "")
            this.ui.Update("FileResult", "Text", "")
            this.ui.Update("FileTarget", "Text", "")
            this.ui.Update("FileSearch", "IsEnabled", "False")
            this.ui.Update("FileSearchStop", "IsEnabled", "True")
            this.ui.Update("FileSearchStatus", "Text", GetLang("正在查找…"))
            this.searchTimer := ObjBindMethod(this, "SearchTick")
            SetTimer(this.searchTimer, 20)
        } catch as error {
            this.StopSearch()
            this.Error(error)
        }
    }

    SearchTick(*) {
        if (this.closed || !IsObject(this.search)) {
            this.StopSearch()
            return
        }
        try {
            scan := this.search
            updates := []
            for entry in scan.Step(64) {
                this.entries.Push(entry)
                item := XAML_Generator("ListBoxItem").SetProp("xmlns", "http://schemas.microsoft.com/winfx/2006/xaml/presentation").Content((entry.attr & 16 ? "[D] " : "[F] ") RmtFileTools.Display(entry.path))
                updates.Push({ControlName:"FileItems", PropertyName:"AddXamlItem", Value:item.ToString()})
            }
            if (updates.Length)
                this.ui.BatchUpdate(updates)
            this.ui.Update("FileSearchStatus", "Text", Format(GetLang("已扫描 {} 项，匹配 {} 项，跳过 {} 项。"), scan.scanned, scan.matched, scan.skipped))
            if (scan.done) {
                suffix := scan.limited ? GetLang("结果已达 10000 项，请缩小范围后重查。") : GetLang("查找完成")
                this.ui.Update("FileSearchStatus", "Text", Format(GetLang("已扫描 {} 项，匹配 {} 项，跳过 {} 项。"), scan.scanned, scan.matched, scan.skipped) " " suffix)
                this.EndSearch()
            }
        } catch as error {
            this.EndSearch()
            this.Error(error)
        }
    }

    EndSearch() {
        if (this.searchTimer)
            SetTimer(this.searchTimer, 0)
        this.searchTimer := 0
        if (IsObject(this.search))
            this.search.Close()
        this.search := "", this.busy := false
        if (!this.closed) {
            this.ui.Update("FileSearch", "IsEnabled", "True")
            this.ui.Update("FileSearchStop", "IsEnabled", "False")
        }
    }

    StopSearch(*) {
        if (!IsObject(this.search))
            return
        if (!this.closed)
            this.ui.Update("FileSearchStatus", "Text", GetLang("已取消"))
        this.EndSearch()
    }

    SelectItem(*) {
        if (this.closed || (this.busy && !IsObject(this.search)))
            return
        index := Integer(this.ui.Query("FileItems>SelectedIndex")) + 1
        if (index >= 1 && index <= this.entries.Length)
            this.ui.Update("FileTarget", "Text", RmtFileTools.Display(this.entries[index].path))
    }

    ModeChanged(*) {
        if (this.closed || this.busy)
            return
        sequence := this.ui.Query("FileMode>SelectedIndex") == "2"
        this.ui.Update("FileFind", "IsEnabled", sequence ? "False" : "True")
        for name in ["FileStart", "FileDigits"]
            this.ui.Update(name, "IsEnabled", sequence ? "True" : "False")
        this.plan := [], this.snapshot := ""
    }

    AskClose(path, processes) {
        text := RmtFileTools.Display(path) "`n"
        for process in processes {
            text .= "`n" process.name " (PID " process.pid ")"
            if (process.pid == DllCall("GetCurrentProcessId") || process.pid <= 4 || process.type > 2)
                throw Error(GetLang("不能关闭系统服务、资源管理器或当前程序") "`n" text)
        }
        return !this.closed && RmtDialog.Confirm(GetLang("文件被以下进程占用，是否结束进程后删除？未保存内容会丢失。") "`n" text,
            GetLang("文件管理"), this.ui.wpfHwnd)
    }

    Delete(*) {
        if (this.busy)
            return
        try {
            path := RmtFileTools.Path(this.ui.Query("FileTarget"))
            RmtFileTools.Guard(path)
            if (!RmtDialog.Confirm(GetLang("永久删除此路径及其全部内容？不会移入回收站。") "`n" RmtFileTools.Display(path), GetLang("文件管理"), this.ui.wpfHwnd))
                return
            this.busy := true
            RmtFileTools.Remove(path, ObjBindMethod(this, "AskClose"))
            if (!this.closed)
                this.ui.Update("FileResult", "Text", GetLang("删除完成"))
            this.plan := [], this.snapshot := ""
        } catch as error
            this.Error(error)
        finally this.busy := false
    }

    Options() {
        values := []
        for key in ["FileDir", "FileFilter", "FileMode>SelectedIndex", "FileFind", "FileReplace", "FileStart", "FileDigits", "FileRecursive>IsChecked"]
            values.Push(this.ui.Query(key))
        return values
    }

    Signature(values) {
        result := ""
        for value in values
            result .= StrLen(value) ":" value
        return result
    }

    Preview(*) {
        if (this.busy)
            return
        this.plan := [], this.snapshot := ""
        try {
            values := this.Options(), mode := Integer(values[3])
            if (mode == 2 && (!RegExMatch(values[6], "^\d{1,9}$") || !RegExMatch(values[7], "^[1-9]$")))
                throw Error(GetLang("起始序号为0至999999999，序号位数为1至9"))
            this.busy := true
            plan := RmtFileTools.Plan(RmtFileTools.Path(values[1]), values[8] == "1" || values[8] == "True",
                values[2], mode, values[4], values[5], mode == 2 ? Integer(values[6]) : 1, mode == 2 ? Integer(values[7]) : 3)
            text := Format(GetLang("共 {} 个文件"), plan.Length) "`n"
            for item in plan
                text .= RmtFileTools.Display(item.source) " → " RmtFileTools.Display(item.target) "`n"
            this.plan := plan, this.snapshot := this.Signature(values)
            this.ui.Update("FileResult", "Text", text)
        } catch as error
            this.Error(error)
        finally this.busy := false
    }

    Rename(*) {
        if (this.busy)
            return
        try {
            if (!this.plan.Length || this.Signature(this.Options()) != this.snapshot)
                throw Error(GetLang("请先按当前设置预览重命名"))
            if (!RmtDialog.Confirm(Format(GetLang("确认重命名 {} 个文件？"), this.plan.Length), GetLang("文件管理"), this.ui.wpfHwnd))
                return
            this.busy := true
            RmtFileTools.Rename(this.plan)
            this.plan := [], this.snapshot := ""
            if (!this.closed)
                this.ui.Update("FileResult", "Text", GetLang("重命名完成"))
        } catch as error {
            this.plan := [], this.snapshot := ""
            this.Error(error)
        } finally this.busy := false
    }

    Error(error) {
        if (this.closed)
            return
        RMTLogSys(RMT_LV_WARN, "文件管理", error.Message)
        this.ui.Update("FileResult", "Text", error.Message)
        RmtDialog.Info(error.Message, GetLang("文件管理"), this.ui.wpfHwnd)
    }

    OnWindowClosing(*) {
        this.closed := true
        this.StopSearch()
        if (!this.busy)
            this.ui := ""
    }
}

class ToolDiskGui {
    static instance := ""
    ui := ""
    closed := true
    busy := false
    scan := ""

    static ShowGui() {
        old := this.instance
        if (IsObject(old) && !old.closed) {
            try WinActivate("ahk_id " old.ui.wpfHwnd)
            return
        }
        this.instance := inst := ToolDiskGui()
        inst.Show()
    }

    Show() {
        this.closed := false
        this.ui := XamlWin.Create(GetLang("磁盘清理"), this.BuildContent(), 850, 580)
        this.ui.OnEvent("Window", "Closing", ObjBindMethod(this, "OnWindowClosing"))
        this.ui.OnEvent("DiskScan", "Click", ObjBindMethod(this, "ScanDisk"))
        this.ui.OnEvent("DiskClean", "Click", ObjBindMethod(this, "Clean"))
        this.ui.OnEvent("DiskSystem", "Click", ObjBindMethod(this, "SystemClean"))
        if (!XamlWin.Open(this.ui))
            this.OnWindowClosing()
    }

    BuildContent() {
        body := XAML_Generator("Grid").Margin(14).Rows("Auto", "Auto", "Auto", "*", "Auto")
        row := CmdEditorForm.Row(body, "磁盘").Grid_Row(0)
        combo := CmdEditorForm.Combo(row, "DiskDrive").Grid_Column(1).SelectedIndex(0)
        loop parse DriveGetList("FIXED")
            combo.Add("ComboBoxItem").Content(A_LoopField ":")
        body.Add("TextBlock").Grid_Row(1).Text(GetLang("扫描所选磁盘的临时文件和缓存（7天前），包括RMT缓存；跳过占用和变化的文件。"))
            .TextWrapping("Wrap").Margin("0,10")
        checks := body.Add("WrapPanel").Grid_Row(2).Margin("0,0,0,10")
        checks.Add("CheckBox").Name("DiskTemp").Content(GetLang("临时文件和缓存")).IsChecked("True").Margin("0,0,20,0")
        checks.Add("CheckBox").Name("DiskBin").Content(GetLang("回收站")).IsChecked("False")
        body.Add("TextBox").Grid_Row(3).Name("DiskResult").IsReadOnly("True").AcceptsReturn("True")
            .Style("{StaticResource RmtMultiLineTextBox}").TextWrapping("NoWrap")
            .ScrollViewer_VerticalScrollBarVisibility("Auto").ScrollViewer_HorizontalScrollBarVisibility("Auto")
            .Background("{DynamicResource InputBg}").Foreground("{DynamicResource InputText}")
            .BorderBrush("{DynamicResource InputStroke}").BorderThickness(1)
        bar := body.Add("WrapPanel").Grid_Row(4).HorizontalAlignment("Right").Margin("0,10,0,0")
        for spec in [["DiskSystem", "系统磁盘清理"], ["DiskScan", "扫描磁盘"], ["DiskClean", "清理所选项"]]
            bar.Add("Button").Name(spec[1]).Content(GetLang(spec[2])).MinWidth(120).Height(32).Margin("8,0,0,0")
        return body
    }

    Drive() {
        drive := this.ui.Query("DiskDrive")
        if (!RegExMatch(drive, "i)^[A-Z]:$") || DriveGetType(drive "\") != "Fixed")
            throw Error(GetLang("请选择本地磁盘"))
        return drive
    }

    ScanDisk(*) {
        if (this.busy)
            return
        this.scan := ""
        try {
            this.busy := true
            this.ui.Update("DiskResult", "Text", GetLang("正在扫描…"))
            scan := RmtDiskTools.Scan(this.Drive(), () => this.closed)
            text := Format(GetLang("临时文件：{} 个，{} MB；回收站：{} 项，{} MB；无法扫描：{} 个目录。"),
                scan.files.Length, Round(scan.size / 1048576, 2), scan.binCount, Round(scan.binSize / 1048576, 2), scan.skipped) "`n"
            if (scan.binError != 0)
                text .= "`n" Format(GetLang("无法读取回收站：{}"), scan.binError)
            for root in RmtDiskTools.Roots(scan.drive)
                text .= "`n" RmtFileTools.Display(root)
            text .= "`n`n" GetLang("系统更新、缩略图等更多项目，请使用系统磁盘清理。") "`n"
            for item in scan.files
                text .= "`n" RmtFileTools.Display(item.path)
            this.scan := scan
            this.ui.Update("DiskResult", "Text", text)
        } catch as error
            this.Error(error)
        finally this.busy := false
    }

    Clean(*) {
        if (this.busy)
            return
        try {
            if (!IsObject(this.scan) || this.scan.drive != this.Drive())
                throw Error(GetLang("请先扫描当前磁盘"))
            temp := this.ui.Query("DiskTemp>IsChecked"), bin := this.ui.Query("DiskBin>IsChecked")
            temp := temp == "1" || temp == "True", bin := bin == "1" || bin == "True"
            if (!temp && !bin)
                return
            if (!RmtDialog.Confirm(this.scan.drive "`n" (temp ? GetLang("临时文件和缓存") "`n" : "")
                (bin ? GetLang("回收站") "`n" : "") GetLang("永久清理所选项？清空回收站会包括扫描后新增的内容。"), GetLang("磁盘清理"), this.ui.wpfHwnd))
                return
            this.busy := true, done := 0, skipped := 0
            if (temp) {
                for item in this.scan.files {
                    Sleep(-1)
                    if (this.closed)
                        return
                    try {
                        data := Buffer(36)
                        if (!RmtDiskTools.SafeParents(item.path, item.root)
                            || !DllCall("GetFileAttributesExW", "Str", item.path, "Int", 0, "Ptr", data)
                            || (NumGet(data, 0, "UInt") & 0x410) || NumGet(data, 20, "Int64") != item.stamp
                            || ((NumGet(data, 28, "UInt") << 32) | NumGet(data, 32, "UInt")) != item.size)
                            throw Error(GetLang("文件已变化，请重新预览"))
                        if (!DllCall("DeleteFileW", "Str", item.path))
                            throw OSError()
                        done += 1
                    } catch
                        skipped += 1
                }
            }
            if (bin) {
                hr := DllCall("Shell32\SHEmptyRecycleBinW", "Ptr", this.ui.wpfHwnd, "Str", this.scan.drive "\", "UInt", 7, "Int")
                if (hr != 0)
                    throw Error(Format(GetLang("回收站清理失败：{}"), hr))
            }
            this.scan := ""
            this.ui.Update("DiskResult", "Text", Format(GetLang("清理完成：删除 {} 个临时文件，跳过 {} 个文件。"), done, skipped))
        } catch as error {
            this.scan := ""
            this.Error(error)
        } finally this.busy := false
    }

    SystemClean(*) {
        if (this.busy)
            return
        try Run('"' A_WinDir '\System32\cleanmgr.exe" /d ' SubStr(this.Drive(), 1, 1))
        catch as error
            this.Error(error)
    }

    Error(error) {
        if (this.closed)
            return
        RMTLogSys(RMT_LV_WARN, "磁盘清理", error.Message)
        this.ui.Update("DiskResult", "Text", error.Message)
        RmtDialog.Info(error.Message, GetLang("磁盘清理"), this.ui.wpfHwnd)
    }

    OnWindowClosing(*) {
        this.closed := true
        if (!this.busy)
            this.ui := ""
    }
}
