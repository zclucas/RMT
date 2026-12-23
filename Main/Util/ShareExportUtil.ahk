#Requires AutoHotkey v2.0
#Include UIMacroPanelTransfer.ahk

; 选择性导出：将勾选的宏和模块写为现行配置目录。
; 依赖闭包复用 MergeUtil.CollectSourceConfigs（指令配置/变量都是 DataFileMap 序列码条目，含嵌套分支）
; 导入时由配置升级入口按目标目录校正图片路径。
class ShareExportUtil {

    ; 必要依赖不完整时中止打包。
    static ExportChecked(checkedItems, sourceDir, outDir, report := "") {
        if (checkedItems.Length == 0)
            throw Error(GetLang("没有可导出的宏"))

        Compat_FlushProfile(sourceDir)
        if FileExist(outDir)
            throw Error(GetLang("配置导入临时目录已存在，请重试"))
        DirCreate(outDir)

        ; 1) 指令配置依赖闭包（含嵌套分支与变量）
        serials := MergeUtil.CollectAllResourceSerials(checkedItems)
        collected := Map()
        if (serials.Count)
            collected := MergeUtil.CollectSourceConfigs(sourceDir, serials, true)

        refs := RmtPaths.PathMap()
        targets := Map()
        tableCounts := Map()
        for item in checkedItems {
            if item.HasOwnProp("Options") && item.Options.HasOwnProp("IcoPath")
                MergeUtil.AddImage(refs, sourceDir, item.Options.IcoPath)
            if (RegExMatch(item.Serial, "^([\w-]+)\.[\w-]+\.[\w-]+$", &path)) {
                tableID := path[1]
                tableCounts[tableID] := tableCounts.Get(tableID, 0) + 1
                targets[item.Serial] := tableCounts[tableID]
            }
        }
        for serial, info in collected {
            if (!IsObject(info))
                continue
            cmdType := info["类型"]
            if (!MySoftData.DataFileMap.Has(cmdType))
                continue
            dataFile := MySoftData.DataFileMap[cmdType]
            SplitPath dataFile, &baseName
            raw := info["配置"]
            MergeUtil.CollectImages(refs, sourceDir, JSON.parse(raw, , false))
            if (cmdType == "宏操作") {
                data := TryParseCommandData(raw)
                if (IsObject(data) && data.HasOwnProp("MacroType") && data.MacroType != "当前宏") {
                    target := data.HasOwnProp("MacroSerial") ? data.MacroSerial : ""
                    data.Index := targets.Get(target, 0)
                    data.MacroSerial := data.Index ? target : ""
                    raw := SerializeCommandData(data, cmdType)
                }
            }
            CfgWrite(raw, RmtPaths.Join(outDir, baseName), SettingSection, serial)
        }
        if refs.Count && report
            report(GetLang("正在复制配置文件"))
        bytes := 0
        for source in refs
            bytes += FileGetSize(source)
        Cfg_RequireSpace(outDir, bytes)
        for source in refs {
            dest := RmtPaths.Join(outDir, RmtPaths.RelativeTo(source, sourceDir))
            DirCreate(RmtPaths.Parent(dest))
            FileCopy(source, dest)
        }

        this._WriteMacroFile(checkedItems, outDir, sourceDir)
        CfgFlushDir(outDir)
        Compat_WriteVersion(outDir, Compat_CurrentVersion())
        return ""
    }

    static _WriteMacroFile(checkedItems, outDir, sourceDir := "") {
        tables := Map()
        foldsByTable := Map()
        panelMacros := Map()
        order := []
        reserved := Map()
        for source in checkedItems
            reserved[source.Serial] := true

        for source in checkedItems {
            if (source.TabIndex < 1 || !MySoftData.TableInfo.Has(source.TabIndex))
                continue
            symbol := GetTableSymbol(source.TabIndex)
            if (!IsItemSymbol(symbol))
                continue
            ; 保留源宏身份，宏操作引用可直接指向分享包中的对应宏。
            hasID := RegExMatch(source.Serial, "^(" symbol "(?:_\d+)?)\.[\w-]+\.[\w-]+$", &path)
            tableID := hasID ? path[1] : symbol
            ; 已合表的旧路径仍是跨宏引用的身份，不能改成新的 Normal 序号。
            if (!hasID && symbol == "Normal" && RegExMatch(source.Serial, "^([A-Za-z]+)\.[\w-]+\.[\w-]+$", &legacy))
                hasID := IsItemSymbol(legacy[1])
            if (!tables.Has(tableID)) {
                table := TableItem()
                table.ID := tableID
                table.Symbol := symbol
                table.Name := MySoftData.TableInfo[source.TabIndex].Name
                tables[tableID] := table
                foldsByTable[tableID] := Map()
                order.Push(tableID)
            }
            table := tables[tableID]
            folds := foldsByTable[tableID]
            key := MergeTreeNode.FoldKey(source)
            if (!folds.Has(key)) {
                fold := MergeTreeNode.MakeFold(source)
                fold.ID := tableID ".Module" (table.Folds.Length + 1)
                table.Folds.Push(fold)
                folds[key] := fold
                if (IsObject(key) && GetFoldKind(fold, table) == "Panel")
                    panelMacros[fold] := {Source: key, IDs: Map()}
            }
            fold := folds[key]
            item := MergeTreeNode.MakeMacro(source)
            item.FoldID := fold.ID
            if (hasID)
                item.ID := source.Serial
            else {
                loop {
                    item.ID := NewMacroPath(table, fold.ID)
                    if (!reserved.Has(item.ID))
                        break
                }
            }
            if (panelMacros.Has(fold))
                panelMacros[fold].IDs[source.Serial] := item.ID
            table.Items.Push(item)
            table.RememberPath(item.ID)
        }

        if (sourceDir != "") {
            for fold, panel in panelMacros
                CopySelectedUIMacroPanel(sourceDir, panel.Source, outDir, fold, panel.IDs, Map())
        }
        tableList := []
        root := Map("table", tableList)
        for index, tableID in order {
            table := tables[tableID]
            table.RebuildIndex()
            tableList.Push(Map("id", tableID, "symbol", table.Symbol, "name", table.Name, "order", index))
            ; 分享宏只保留运行配置，模块折叠和逻辑树断点留在本地。
            SaveTableItemInfoTomlCore(root, table, false)
        }
        ; 表序列化默认写当前配置分组，导出外部勾选项时改用实际来源及顺序。
        if checkedItems.Length && checkedItems[1].HasOwnProp("GroupData") {
            data := checkedItems[1].GroupData
            included := Map()
            for source in checkedItems
                included[source.SourceGroupID] := true
            subset := {MacroGroups: Map(), MacroGroupOrder: [], MacroGroupSerial: data.MacroGroupSerial}
            for id in data.MacroGroupOrder {
                if included.Has(id) {
                    subset.MacroGroups[id] := data.MacroGroups[id]
                    subset.MacroGroupOrder.Push(id)
                }
            }
            SaveMacroGroupsToRoot(root, subset)
        }
        TomlUtil_Write(root, RmtPaths.Join(outDir, "MacroFile.toml"))
    }

    ; 由勾选内容给出默认分享名：单个宏用宏名，多个用来源配置名
    static SuggestName(checkedItems, sourceName) {
        if (checkedItems.Length == 1 && checkedItems[1].Remark != "")
            return this.SanitizeName(checkedItems[1].Remark)
        return this.SanitizeName(sourceName)
    }

    static SanitizeName(name) {
        name := RegExReplace(String(name), '[\\/:\*\?"<>\|]', "_")
        name := Trim(name)
        return (name == "") ? "分享" : SubStr(name, 1, 60)
    }

    ; ===== 一键分享入口：宏行 / 模块头按钮 → 导出打包 → 直接打开上传窗口 =====

    ; 单个宏 → 上传窗口（级别=宏）
    static ShareMacro(tableItem, i) {
        item := tableItem.Items[i]
        if (!IsObject(item))
            throw Error(GetLang("宏不存在"))
        arr := [MergeTreeNode.FromMacro(item, tableItem.Index)]
        defaultName := this.SuggestName(arr, MySoftData.CurSettingName)
        this._ExportAndOpen(arr, defaultName, GetLang("宏"))
    }

    ; 整个模块（模块）下的全部宏 → 上传窗口（级别=模块）
    static ShareFold(tableItem, f) {
        fold := tableItem.Folds[f]
        if (!IsObject(fold))
            throw Error(GetLang("模块不存在"))
        arr := []
        for item in tableItem.Items {
            if (item.FoldID != fold.ID)
                continue
            arr.Push(MergeTreeNode.FromMacro(item, tableItem.Index, fold.Remark, fold))
        }
        if (arr.Length == 0)
            throw Error(GetLang("该模块下没有宏"))
        defaultName := this.SuggestName(arr, fold.Remark != "" ? fold.Remark : MySoftData.CurSettingName)
        this._ExportAndOpen(arr, defaultName, GetLang("模块"))
    }

    ; 导出勾选项 → 打包 .rmt → 打开上传窗口（分享包/名称预填）
    static _ExportAndOpen(checkedItems, defaultName, level) {
        sourceDir := RmtPaths.Profile(MySoftData.CurSettingName)
        if (sourceDir == "" || !DirExist(sourceDir))
            throw Error(GetLang("当前配置目录不存在"))

        package := this.BuildPackage(checkedItems, sourceDir, defaultName, XamlWin.ActiveOwner())

        ShareUploadGui.ShowGui(package.Path, defaultName, level)
    }

    static BuildPackage(checkedItems, sourceDir, name, owner) {
        ; 导出会按磁盘上的配置文件打包，而写配置现在是「改内存 + 延迟落盘」，
        ; 不先刷出去，刚改过的宏会以旧内容进包。
        Compat_FlushProfile(sourceDir)
        return RmtProgress.Run(GetLang("导出配置"), GetLang("正在检查配置文件")
            , (progress) => this._BuildPackage(checkedItems, sourceDir, name, ObjBindMethod(progress, "Report")), owner)
    }

    static _BuildPackage(checkedItems, sourceDir, name, report) {
        cache := RmtPaths.Cache()
        Compat_RejectReparseAncestors(cache)
        outDir := Compat_StagePaths(cache).Stage
        try {
            this.ExportChecked(checkedItems, sourceDir, outDir, report)
            exportDir := RmtPaths.Cache("RMT_Export")
            DirCreate(exportDir)
            rmtPath := FolderPackager.AvailableOutput(RmtPaths.Join(exportDir, name ".rmt"))
            report(GetLang("正在打包文件"))
            Compat_ValidateProfile(outDir)
            FolderPackager.PackFolder(outDir, rmtPath, report, false, false, false)
            return {Path: rmtPath}
        } finally {
            Compat_ClearStage(outDir)
        }
    }
}

; ===== 主窗口行/模块按钮的全局入口 =====

OnItemShareMacroBtnClick(tableItem, i, *) {
    try {
        ShareExportUtil.ShareMacro(tableItem, i)
    } catch as e {
        RmtDialog.Info(GetLang("分享失败: ") e.Message, GetLang("错误"))
    }
}

OnFoldShareBtnClick(tableItem, f, *) {
    try {
        ShareExportUtil.ShareFold(tableItem, f)
    } catch as e {
        RmtDialog.Info(GetLang("分享失败: ") e.Message, GetLang("错误"))
    }
}
