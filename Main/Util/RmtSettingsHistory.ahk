#Requires AutoHotkey v2.0

class RmtSettingsHistory {
    static TreeReplaced := false
    static Registry => RmtPaths.Join(A_MyDocuments, "RMT\Installations")

    ; 每个安装目录独立记录，避免多个版本启动时覆盖彼此。索引只提供候选路径。
    static Register(root := RmtPaths.App(), registry := this.Registry) {
        try {
            key := StrLower(root)
            id := Format("{:08X}", DllCall("ntdll\RtlComputeCrc32", "UInt", 0, "Str", key, "UInt", StrLen(key)*2, "UInt"))
            DirCreate(registry)
            file := RmtPaths.Join(registry, id ".json")
            data := JSON.stringify({root: root, version: RMT_VERSION}, 0)
            if FileExist(file) && FileRead(file, "UTF-8") == data
                return
            temp := file "." ProcessExist() "." A_TickCount ".tmp"
            try {
                FileAppend(data, temp, "UTF-8-RAW")
                FileMove(temp, file, true)
            } finally {
                if FileExist(temp)
                    try FileDelete(temp)
            }
        } catch as err {
            RMTLogConfig("配置管理", err.Message, RMT_LV_WARN)
        }
    }

    static _Directory(dir) {
        dir := RmtPaths.Managed(dir, true)
        if !RmtPaths.IsDrivePath(dir) || RmtPaths.IsRoot(dir)
            return ""
        dir := RmtPaths.Full(dir)
        ; 展开短文件名，避免同一目录通过短名、长名或不同大小写重复出现。
        loop files, dir, "D"
            return A_LoopFileFullPath
        return dir
    }

    static _RemoveRecord(entry) {
        ; 扫描期间另一个实例可能已经刷新记录。只清理本次读取的索引，不碰安装目录。
        try {
            if !InStr(FileGetAttrib(entry.File), "L") && FileRead(entry.File, "UTF-8") == entry.Data
                FileDelete(entry.File)
        }
    }

    static Sources(root := RmtPaths.App(), registry := this.Registry) {
        root := this._Directory(root)
        if !root
            return []
        roots := Map()
        roots.CaseSense := "Off"
        loop files, RmtPaths.Join(registry, "*.json"), "F" {
            try {
                if InStr(A_LoopFileAttrib, "L") || A_LoopFileSize > 262144
                    continue
                entry := {File: A_LoopFileFullPath, Data: FileRead(A_LoopFileFullPath, "UTF-8"), Time: A_LoopFileTimeModified}
                record := JSON.parse(entry.Data, , false)
                if ObjOwnPropCount(record) != 2 || !RmtRelease.Version(record.version)
                    continue
                dir := this._Directory(record.root)
                if !dir
                    continue
                entry.Version := record.version
                if roots.Has(dir) {
                    if (roots[dir].Time > entry.Time) {
                        this._RemoveRecord(entry)
                        continue
                    }
                    this._RemoveRecord(roots[dir])
                }
                roots[dir] := entry
            }
        }
        loop files, RmtPaths.Join(RmtPaths.Parent(root), "*"), "D" {
            if !roots.Has(A_LoopFileFullPath) && !InStr(A_LoopFileAttrib, "L")
                roots[A_LoopFileFullPath] := {Version: ""}
        }
        rows := []
        for dir, entry in roots {
            if (dir = root)
                continue
            try {
                row := this.Source(dir, entry.Version, &absent)
                if row
                    rows.Push(row)
                else if absent && entry.HasOwnProp("File") && DriveGetType(SubStr(dir, 1, 3)) == "Fixed"
                    && DriveGetStatus(SubStr(dir, 1, 3)) == "Ready"
                    this._RemoveRecord(entry)
            }
        }
        return rows
    }

    ; 区分确实缺失与暂时不可访问。权限错误、离线磁盘和不兼容版本都不清除登记。
    static _HasFile(path) {
        attrs := DllCall("GetFileAttributesW", "Str", path, "UInt")
        if (attrs == 0xFFFFFFFF) {
            if (A_LastError == 2 || A_LastError == 3)
                return false
            throw OSError()
        }
        return !(attrs & 0x410) && FileGetSize(path) > 0
    }

    static HasProfile(path) {
        loop files, RmtPaths.Join(path, "*"), "D" {
            if InStr(A_LoopFileAttrib, "L")
                continue
            for file in ["MacroFile.toml", "MacroFile.ini", "MainSettings.toml", "MainSettings.ini"] {
                if this._HasFile(RmtPaths.Join(A_LoopFileFullPath, file))
                    return true
            }
        }
        return false
    }

    static Source(dir, version, &absent) {
        absent := false
        path := RmtPaths.Join(dir, "Setting")
        Compat_RejectReparseAncestors(path)
        legacy := this._HasFile(RmtPaths.Join(path, "MainSettings.ini"))
        if !this.HasProfile(path) || (!legacy && !this._HasFile(RmtPaths.Join(path, "MainSettings.toml"))) {
            absent := true
            return false
        }
        if !this._HasFile(RmtPaths.Join(dir, "RMT.exe")) && !this._HasFile(RmtPaths.Join(dir, "RMT.ahk")) {
            version := ""
            loop files, RmtPaths.Join(dir, "RMTv*.exe"), "F" {
                if RegExMatch(A_LoopFileName, "i)^RMTv([\d.F]+)\.exe$", &match) && this._HasFile(A_LoopFileFullPath) {
                    version := match[1]
                    break
                }
            }
            if (version == "") {
                absent := true
                return false
            }
        }
        if (version == "" && RegExMatch(dir, "i)\\RMTv([\d.F]+)$", &match))
            version := match[1]
        ; INI 格式号只能说明迁移阶段，已知安装版本时需额外检查实际版本。
        ; 同版本的其他安装目录也可迁移，当前目录已由 Sources 排除。
        if (version != "" && !Compat_SupportedVersion(version))
            return false
        info := this.Inspect(path, version)
        if (!info || info.Marker == "")
            return false
        label := legacy && version != "" ? version : info.Marker
        return {Path: path, Label: "RMTv" label, Version: version, Count: info.Profiles.Length}
    }

    static Inspect(path, version := "") {
        Compat_RejectReparseAncestors(path)
        if !FileExist(RmtPaths.Join(path, "MainSettings.toml")) && !FileExist(RmtPaths.Join(path, "MainSettings.ini"))
            return false
        for file in ["MainSettings.toml", "MainSettings.ini", "RmtVersion.toml"]
            FolderPackager._RejectReparsePoint(RmtPaths.Join(path, file))
        info := Compat_CheckVersion(path, true, version)
        if !info
            return false
        try info.Profiles := Compat_TreeProfiles(path, false, &selected)
        catch
            return false
        info.Selected := selected
        return info
    }

    ; 仅在切换成功后检查刚移出的原配置。已有备份（包括命名备份）始终只读。
    static ReuseBackup(backup, updateOnly := false) {
        SplitPath(backup, &backupName, &root)
        fs := ComObject("Scripting.FileSystemObject")
        original := false
        loop files, RmtPaths.Join(root, updateOnly ? "Update-*" : "*"), "D" {
            candidate := A_LoopFileFullPath
            if (A_LoopFileName = backupName || !this._IsBackupDir(A_LoopFileName, A_LoopFileAttrib))
                continue
            if (updateOnly && !RegExMatch(A_LoopFileName, "^Update-[\d.F]+-\d{14}-\d+-\d+$"))
                continue
            if !original
                original := this._Entries(fs.GetFolder(backup))
            ; 无法读取的记录跳过，无法确认相同时保留新备份。
            try {
                if !this._Matches(original, this._Entries(fs.GetFolder(candidate))) || !this.Inspect(candidate)
                    continue
            } catch {
                continue
            }
            DirDelete(backup, true)
            return candidate
        }
        return backup
    }

    static _Entries(folder) {
        entries := Map()
        entries.CaseSense := "On"
        prefix := StrLen(folder.Path) + 2
        pending := [folder]
        while pending.Length {
            dir := pending.Pop()
            FolderPackager._RejectReparsePoint(dir.Path)
            for child in dir.SubFolders {
                entries[SubStr(child.Path, prefix)] := {Size: -1}
                pending.Push(child)
            }
            for item in dir.Files {
                path := item.Path
                FolderPackager._RejectReparsePoint(path)
                entries[SubStr(path, prefix)] := {Size: FileGetSize(path), Path: path}
            }
        }
        return entries
    }

    static _Matches(original, other) {
        if (original.Count != other.Count)
            return false
        for name, entry in original {
            if !other.Has(name) || entry.Size != other[name].Size
                return false
        }
        ; 同名同大小仍可能内容不同，原配置的每个文件最多计算一次摘要。
        for name, entry in original {
            if (entry.Size <= 0)
                continue
            if !entry.HasOwnProp("Digest")
                entry.Digest := RmtPaths.FileSha256(entry.Path)
            if !(entry.Digest == RmtPaths.FileSha256(other[name].Path))
                return false
        }
        return true
    }

    static _IsBackupDir(name, attrs) => !RegExMatch(name, "i)^(\.|Profile-|Rename-|Single-)") && !InStr(attrs, "L")

    ; 旧备份只写了月日和时分秒。移动目录会保留原创建时间，用最接近修改时间的年份补齐。
    static _LegacyTime(part, modified) {
        nearest := modified, distance := 0x7FFFFFFFFFFFFFFF
        for offset in [0, -1, 1] {
            candidate := (Integer(SubStr(modified, 1, 4)) + offset) part
            try {
                delta := Abs(DateDiff(candidate, modified, "Seconds"))
                if delta < distance {
                    distance := delta
                    nearest := candidate
                }
            }
        }
        return nearest
    }

    ; 外部改名可能留下非法日期，不能让单条记录中断整个列表。
    static _BackupStamp(stamp, path) {
        try {
            DateDiff(stamp, "20000101", "Seconds")
            return stamp
        } catch {
            return FileGetTime(path, "M")
        }
    }

    static _BackupIdentity(path, name) {
        stamp := FileGetTime(path, "C")
        kind := "Backup"
        if RegExMatch(name, "^Manual-(\d{14})-\d+-(.+)$", &m)
            return {Stamp:this._BackupStamp(m[1], path), Kind:"Manual", Name:m[2]}
        if RegExMatch(name, "^(Upgrade|Migration|Switch)-(\d{14})-\d+-\d+$", &m)
            kind := m[1], stamp := m[2]
        else if RegExMatch(name, "^(Upgrade-|Setting-?)(\d\d)月(\d\d)日(\d\d)-(\d\d)-(\d\d)(?:-\d+)*$", &m) {
            kind := m[1] == "Upgrade-" ? "Upgrade" : "Backup"
            stamp := this._LegacyTime(m[2] m[3] m[4] m[5] m[6], FileGetTime(path, "M"))
        } else if RegExMatch(name, "^Update-[\d.F]+-(\d{14})-\d+-\d+$", &m)
            kind := "Update", stamp := m[1]
        else if InStr(name, "Rollback-") == 1
            kind := "Rollback"
        return {Stamp:this._BackupStamp(stamp, path), Kind:kind, Name:""}
    }

    static _BackupTitle(kind, number) {
        switch kind {
            case "Upgrade": return Format(GetLang("配置升级{}"), number)
            case "Update": return Format(GetLang("软件更新{}"), number)
            case "Rollback": return Format(GetLang("版本回退{}"), number)
            case "Migration": return Format(GetLang("配置迁移{}"), number)
            case "Switch": return Format(GetLang("备份切换{}"), number)
            default: return Format(GetLang("配置备份{}"), number)
        }
    }

    static Backups() {
        rows := []
        Compat_RejectReparseAncestors(RmtPaths.App("SettingOld"))
        loop files, RmtPaths.App("SettingOld\*"), "D" {
            name := A_LoopFileName
            path := A_LoopFileFullPath
            if !this._IsBackupDir(name, A_LoopFileAttrib)
                continue
            try {
                info := this.Inspect(path)
                if !info
                    continue
                identity := this._BackupIdentity(path, name)
                stamp := identity.Stamp
                row := {Path:path, Stamp:stamp, Kind:identity.Kind, Name:identity.Name, Manual:identity.Kind == "Manual",
                    Version:info.Marker, Count:info.Profiles.Length, Selected:info.Selected}
                idx := 1
                while idx <= rows.Length && (rows[idx].Stamp > stamp
                    || (rows[idx].Stamp == stamp && StrCompare(rows[idx].Path, path) > 0))
                    idx++
                rows.InsertAt(idx, row)
            }
        }
        ; 同类记录按时间顺序编号，列表仍最新在前。编号只用于显示，切换始终使用原路径。
        counters := Map()
        loop rows.Length {
            row := rows[rows.Length - A_Index + 1]
            if !row.Manual {
                counters[row.Kind] := counters.Get(row.Kind, 0) + 1
                row.Name := this._BackupTitle(row.Kind, counters[row.Kind])
            }
            row.Label := row.Name "    ·    " FormatTime(row.Stamp, "yyyy-MM-dd HH:mm:ss")
                . (row.Version == "" ? "" : "    ·    RMT v" row.Version)
        }
        return rows
    }

    ; 备份列表停留期间，目录可能被外部替换。先核对界面摘要，再让确认框锁定这份内容。
    static ReviewBackup(row) {
        signature := Compat_SourceStamp(row.Path)
        latest := this.Inspect(row.Path)
        if !latest || latest.Marker != row.Version || latest.Profiles.Length != row.Count || latest.Selected !== row.Selected
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        return {Signature:signature}
    }

    static DeleteBackup(row, signature) {
        SplitPath(row.Path, &name, &parent)
        attrs := DirExist(row.Path)
        if (parent != RmtPaths.App("SettingOld") || !attrs || !this._IsBackupDir(name, attrs)
            || !(this.ReviewBackup(row).Signature == signature))
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        DirDelete(row.Path, true)
    }

    static _List() {
        global Cfg_BatchDepth
        if Cfg_BatchDepth
            throw Error(GetLang("配置尚未保存，请稍后重试。"))
        Compat_RejectReparseAncestors(SettingFile)
        Compat_RequireReadableToml(SettingFile)
        Cfg_FlushFile(SettingFile)
        list := MainSoftData.SettingArrStr
        if !FileExist(SettingFile) || !(CfgRead(SettingFile, SettingSection, "SettingArrStr", list) == list)
            || CfgRead(SettingFile, SettingSection, "CurSettingName", MySoftData.CurSettingName) != MySoftData.CurSettingName
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        return list
    }

    ; 列表、当前项和重载标记只写一次。落盘成功后再更新内存。
    static CommitProfiles(previous, list, selected := "", rebase := unset) {
        if !(this._List() == previous)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        root := Cfg_Load(SettingFile, true).Clone()
        settings := Cfg_Seg(root, SettingSection).Clone()
        if IsSet(rebase) {
            for key, value in settings {
                if Type(value) == "String"
                    settings[key] := rebase.Call(value)
            }
        }
        settings["SettingArrStr"] := list
        if selected != "" {
            settings["CurSettingName"] := selected
            settings["IsReload"] := "1"
        }
        root[SettingSection] := settings
        Cfg_WriteRoot(root, SettingFile)
        MainSoftData.SettingArrStr := list
        if selected != ""
            MySoftData.CurSettingName := selected
    }

    static RequireProfileDirectory(name) {
        if Compat_IsSettingName(name) {
            dir := RmtPaths.Profile(name)
            Compat_RejectReparseAncestors(dir)
            ; 短文件名别名不能绕过当前配置保护或覆盖其他方案。
            loop files, dir, "D" {
                if A_LoopFileName = name
                    return dir
            }
        }
        throw Error(GetLang("源配置目录不存在"))
    }

    static TargetStamp(name) {
        dir := this.RequireProfileDirectory(name)
        Compat_CheckPlainTree(dir)
        Compat_FlushProfile(dir)
        return Compat_SourceStamp(dir)
    }

    ; 只读已登记配置的路径字段。指令通常是 TOML/INI 中嵌套的 JSON。
    static _FindReferences(data, dir, hits, field := "") {
        if data is Map || data is Array || data is ArrayList {
            for key, value in data
                this._FindReferences(value, dir, hits, data is Map ? TomlUtil_StripKey(key) : field)
            return
        }
        if Type(data) != "String" || data == ""
            return
        if RegExMatch(data, "^\s*[\[{]") {
            try this._FindReferences(JSON.parse(data, true), dir, hits, field)
            return
        }
        if !RegExMatch(field, "i)(Path|File|Icon|Image|Sound)(Arr)?$")
            return
        for value in StrSplit(data, "π") {
            path := RmtPaths.Separators(Trim(value, ' "'))
            if !InStr(path, "\") || RegExMatch(path, '[{}*?|"<>]')
                continue
            if RegExMatch(path, "i)^\.\.\\Setting\\")
                path := SubStr(path, 4)
            path := RmtPaths.Clean(RmtPaths.Resolve(RmtPaths.Root, path))
            if RmtPaths.Contains(dir, path, false) && FileExist(path) && !DirExist(path)
                hits[path] := true
        }
    }

    static ProfileReferences(name) {
        dir := this.RequireProfileDirectory(name)
        references := RmtPaths.PathMap()
        for other in StrSplit(MainSoftData.SettingArrStr, "π") {
            if other = name || !Compat_IsSettingName(other)
                continue
            hits := RmtPaths.PathMap()
            try {
                source := this.RequireProfileDirectory(other)
                loop files, RmtPaths.Join(source, "*") {
                    path := A_LoopFileFullPath
                    if InStr(A_LoopFileAttrib, "L") || !RegExMatch(A_LoopFileExt, "i)^(toml|ini|json)$")
                        continue
                    ; 未落盘的表在下方统一检查，不能把已被编辑掉的旧路径也算进去。
                    if Cfg_Dirty.Has(path) || Cfg_BatchDirty.Has(path)
                        continue
                    ; 无关附件无法解析时仍继续检查其余文件。
                    try {
                        switch StrLower(A_LoopFileExt) {
                            case "toml":
                                data := Toml().read(FileRead(path, "UTF-8")).tomap()
                            case "ini":
                                data := IniImport_ParseIni(path)
                            case "json":
                                if !RegExMatch(A_LoopFileName, "i)^UIPanelCustom_")
                                    continue
                                data := JSON.parse(FileRead(path, "UTF-8"), true)
                        }
                        this._FindReferences(data, dir, hits)
                    }
                }
                ; 新建的指令库可能还没有对应磁盘文件，检查内存副本且不主动写盘。
                for pending in [Cfg_Dirty, Cfg_BatchDirty] {
                    for path in pending.Clone() {
                        if RmtPaths.Parent(path) = source
                            this._FindReferences(Cfg_Load(path), dir, hits)
                    }
                }
            }
            if hits.Count
                references[other] := hits.Count
        }
        return references
    }

    static DeleteProfile(name, expected := "") {
        if !Compat_IsSettingName(name) || name = MySoftData.CurSettingName
            throw Error(GetLang("不可删除当前配置"))
        previous := this._List()
        list := "", found := false
        for item in StrSplit(previous, "π") {
            if item == name
                found := true
            else
                list .= (list == "" ? "" : "π") item
        }
        dir := this.RequireProfileDirectory(name)
        if !found || list == ""
            throw Error(GetLang("源配置目录不存在"))
        stamp := this.TargetStamp(name)
        if expected != "" && !(stamp == expected)
            throw Error(GetLang("来源配置已变化，请重新选择。"))
        Compat_CheckVersion(dir)
        archive := Compat_ProfileArchive(RmtPaths.App("SettingOld"), "Deleted", name)
        previousMode := A_IsCritical
        Critical("On")
        try {
            DirMove(dir, archive)
            try this.CommitProfiles(previous, list)
            catch as err {
                try DirMove(archive, dir)
                catch as restoreError
                    throw Error(err.Message Chr(10) GetLang("恢复原配置失败，备份位于：") archive Chr(10) restoreError.Message)
                throw err
            }
            return RmtPaths.Parent(archive)
        } finally {
            if !DirExist(archive)
                try DirDelete(RmtPaths.Parent(archive))
            Critical(previousMode)
        }
    }
}
