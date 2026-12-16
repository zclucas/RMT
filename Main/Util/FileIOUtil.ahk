#Requires AutoHotkey v2.0

FileIONormType(t) {
    t := GetConfigKey(t, ["读取Excel", "写入Excel", "目标标记", "读取文件", "写入文件", "读取文本文件", "写入文本文件"])
    if (t == "读取文本文件")
        return "读取文件"
    if (t == "写入文本文件")
        return "写入文件"
    return t
}

FileIOIsExcelType(t) {
    t := FileIONormType(t)
    return t == "读取Excel" || t == "写入Excel" || t == "目标标记"
}

FileIOIsTextType(t) {
    t := FileIONormType(t)
    return t == "读取文件" || t == "写入文件"
}

FileIOIsReadType(t) {
    t := FileIONormType(t)
    return t == "读取Excel" || t == "读取文件"
}

FileIOTypeInList(t, arr) {
    t := FileIONormType(t)
    for x in arr {
        if (FileIONormType(x) == t)
            return true
    }
    return false
}

FileIOOperTypes(kind, extraType := "") {
    types := kind == "excel" ? ["读取Excel", "写入Excel", "目标标记"] : ["读取文件", "写入文件"]
    extra := FileIONormType(extraType)
    if (extra != "" && !FileIOTypeInList(extra, types))
        types := ["读取Excel", "写入Excel", "目标标记", "读取文件", "写入文件"]
    return GetLangArr(types)
}

FileIODefaultMode(operType) {
    switch FileIONormType(operType) {
        case "目标标记":
            return "数值条件"
        case "读取Excel", "写入Excel":
            return "单元格"
        case "读取文件":
            return "读取全部内容"
        case "写入文件":
            return "覆盖写入"
        default:
            return "单元格"
    }
}

SetFileIOGlobalData(Data) {
    CurType := FileIONormType(Data.OperType)
    CurMode := Data.OperMode
    IsRead := FileIOIsReadType(CurType)
    IsExcelRange := CurMode == "指定区域-行" || CurMode == "指定区域-列"
    IsVar := IsRead && !IsExcelRange
    IsArr := IsRead && IsExcelRange

    if (IsVar && Data.SaveName != "")
        MySoftData.GlobalVariMap[Data.SaveName] := true

    if (IsArr && Data.SaveName != "")
        MySoftData.GlobalArrMap[Data.SaveName] := true
}

class ExcelMark {
    static Modes := ["数值条件", "正则匹配"]
    static Ranges := ["单元格", "指定行", "指定列", "指定区域"]
    static HasEndRow(range) => range == "指定列" || range == "指定区域"
    static HasEndCol(range) => range == "指定行" || range == "指定区域"
    static Categories := ["符合条件", "不符合条件"]
    static Scopes := ["单元格", "整行"]
    static Operators := WindowControl.ConditionOperators("number")

    ; 旧文本规则转换为区分大小写的字面量正则，保留原标记方向。
    static UpgradeTextRule(d) {
        literal := "\Q" StrReplace(d.MarkValue, "\E", "\E\\E\Q") "\E"
        switch d.MarkOperator {
            case "等于", "不等于": pattern := "\A" literal "\z"
            case "包含", "不包含": pattern := literal
            case "开头是": pattern := "\A" literal
            case "结尾是": pattern := literal "\z"
            case "为空", "不为空": pattern := "\A\z"
            default: return
        }
        if (d.MarkOperator == "不等于" || d.MarkOperator == "不包含" || d.MarkOperator == "不为空")
            d.MarkWhen := d.MarkWhen == "符合条件" ? "不符合条件" : "符合条件"
        d.MarkValue := pattern
        d.MarkOperator := "等于"
        d.OperMode := "正则匹配"
    }

    static BoundsError(r, c, lastR, lastC, runtime := false) {
        for i, v in [r, c, lastR, lastC] {
            if (!runtime && Trim(v) != "" && !IsNumber(v))
                continue
            if (!IsInteger(v) || v < 1 || v > (Mod(i, 2) ? 1048576 : 16384))
                return "Excel 标记区域无效。"
        }
        if (IsInteger(r) && IsInteger(lastR) && Integer(lastR) < Integer(r))
            return "终止行号必须大于或等于起始行号"
        if (IsInteger(c) && IsInteger(lastC) && Integer(lastC) < Integer(c))
            return "终止列号必须大于或等于起始列号"
        return ""
    }

    static RuleError(d) {
        if (d.MarkRange != "单元格" && !this.HasEndRow(d.MarkRange) && !this.HasEndCol(d.MarkRange))
            return "Excel 标记区域无效。"
        if (!RegExMatch(d.MarkColor, "^#[a-fA-F0-9]{6}$"))
            return "背景色应为 #RRGGBB。"
        if ((d.MarkScope != "单元格" && d.MarkScope != "整行")
            || (d.MarkWhen != "符合条件" && d.MarkWhen != "不符合条件"))
            return "条件运算符无效。"
        if (d.OperMode == "正则匹配") {
            if (d.MarkValue == "")
                return "正则表达式不能为空"
            try RegExMatch("", d.MarkValue)
            catch
                return "正则表达式无效。"
            return ""
        }
        if (d.OperMode != "数值条件" || (d.MarkLogic != "且" && d.MarkLogic != "或"))
            return "条件运算符无效。"
        if (!(d.MarkConditions is Array) || !d.MarkConditions.Length)
            return "至少保留一个条件"
        for entry in d.MarkConditions {
            if (!IsObject(entry) || !entry.HasOwnProp("Op") || !entry.HasOwnProp("Value"))
                return "条件运算符无效。"
            valid := false
            for op in this.Operators {
                if (op == entry.Op) {
                    valid := true
                    break
                }
            }
            if (!valid)
                return "条件运算符无效。"
            if (!IsNumber(entry.Value) && !RegExMatch(entry.Value, "^\{[^{}]+\}$"))
                return "值应为数值或 {变量}。"
        }
        return ""
    }

    static Matches(cell, d) {
        if (d.OperMode == "正则匹配")
            return RegExMatch(cell.Text, d.MarkValue) != 0
        value := cell.Value2
        if (!IsNumber(value))
            return false
        all := d.MarkLogic == "且"
        for entry in d.MarkConditions {
            if (WindowControl.CompareValue(value, entry.Value, entry.Op, "number") != all)
                return !all
        }
        return all
    }

    ; 先完成判断，防止后面的公式或显示文本受到本次着色影响。
    static Targets(sheet, d, item, r, c, lastR, lastC) {
        rows := d.MarkScope == "整行", wanted := d.MarkWhen == "符合条件"
        targets := []
        loop lastR - r + 1 {
            row := r + A_Index - 1
            loop lastC - c + 1 {
                if (item.Killed)
                    return []
                col := c + A_Index - 1
                cell := sheet.Cells(row, col)
                endRow := row, endCol := col
                ; 合并区域只判断一次。部分落在范围外的合并区域不参与标记。
                if (cell.MergeCells) {
                    area := cell.MergeArea
                    if (area.Row != row || area.Column != col)
                        continue
                    endRow += area.Rows.Count - 1
                    endCol += area.Columns.Count - 1
                    if (endRow > lastR || endCol > lastC)
                        continue
                }
                if (this.Matches(cell, d) != wanted)
                    continue
                if (rows) {
                    targets.Push(row)
                    break
                }
                ; 同一行连续命中的单元格合并写入，减少 Excel 调用。
                if (targets.Length && targets[-1].row == row && targets[-1].endRow == endRow
                    && targets[-1].endCol == col - 1)
                    targets[-1].endCol := endCol
                else
                    targets.Push({row: row, col: col, endRow: endRow, endCol: endCol})
            }
        }
        return targets
    }

    static Run(d, tableItem, index) {
        item := tableItem.Items[index]
        coords := []
        for field in ["RowVar", "ColVar", "RowEndVar", "ColEndVar"] {
            if ((field == "RowEndVar" && !this.HasEndRow(d.MarkRange))
                || (field == "ColEndVar" && !this.HasEndCol(d.MarkRange))) {
                coords.Push(coords[A_Index - 2])
                continue
            }
            if (!TryGetTabVarValue(&v, tableItem, index, d.%field%, true))
                return false
            coords.Push(v)
        }
        try {
            err := this.BoundsError(coords[1], coords[2], coords[3], coords[4], true)
            if (err == "")
                err := this.RuleError(d)
            if (err == "" && d.OperMode == "数值条件") {
                ; 每次执行只解析一次阈值，不改写宏中保存的变量引用。
                resolved := []
                for entry in d.MarkConditions {
                    threshold := GetReplaceVarText(tableItem, index, entry.Value)
                    if (!IsNumber(threshold))
                        throw Error(GetLang("条件值必须为数字。"))
                    resolved.Push({Op: entry.Op, Value: Number(threshold)})
                }
                d := d.Clone()
                d.MarkConditions := resolved
            }
            if (err != "")
                throw Error(GetLang(err))
            path := GetReplaceVarText(tableItem, index, d.FilePath)
            sheetId := GetReplaceVarText(tableItem, index, d.NameOrSerial, false)
            lock := ExcelWorkbookLock(path, item)
            if (!lock.handle)
                return false
            if (RuntimeChoice.Key("ExcelBackend", MainSoftData.ExcelBackend) == "AHK（兼容）")
                ExcelOpenWorkbook(lock.path, true, &app, &closeBackground, &book)
            else {
                editor := GetRmtExcelEditor()
                book := editor.OpenMarkWorkbook(lock.path)
            }
            sheet := book.Sheets(IsInteger(sheetId) ? Integer(sheetId) : sheetId)
            sheet.Calculate()
            targets := this.Targets(sheet, d, item, coords*)
            if (item.Killed)
                return false
            rgb := d.MarkColor
            color := Integer("0x" SubStr(rgb, 6, 2) SubStr(rgb, 4, 2) SubStr(rgb, 2, 2))
            for t in targets {
                target := d.MarkScope == "整行" ? sheet.Rows(t)
                    : sheet.Range(sheet.Cells(t.row, t.col), sheet.Cells(t.endRow, t.endCol))
                target.Interior.Color := color
            }
            if (targets.Length)
                book.Save()
            return true
        } catch as e {
            failure := e is ExcelElevationRequired
                ? GetLang("若目标工作簿在管理员权限的 Excel 中打开，请以管理员身份运行 RMT 后重试。") : e.Message
        } finally {
            try {
                if (IsSet(editor))
                    editor.CloseMarkWorkbook()
                else if (IsSet(closeBackground) && closeBackground)
                    ExcelCloseBackgroundWorkbook(book ?? "", app)
            } finally {
                if (IsSet(lock))
                    lock.Close()
            }
        }
        RmtDialog.Info(GetLang("写入失败：") failure)
        return false
    }
}

ReadExcel(Data, tableItem, index) {
    FilePath := GetReplaceVarText(tableItem, index, Data.FilePath)
    sheet := GetReplaceVarText(tableItem, index, Data.NameOrSerial, false)
    item := IsObject(tableItem) ? tableItem.Items[index] : ""
    HasRow := TryGetTabVarValue(&Row, tableItem, index, Data.RowVar, true)
    HasCol := TryGetTabVarValue(&Col, tableItem, index, Data.ColVar, true)
    if (!HasRow || !HasCol)
        return
    Row := Integer(Row), Col := Integer(Col)

    switch Data.OperMode {
        case "单元格":
            IsOk := ExcelCellToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalVariable([Data.SaveName], [ResArr], false)
        case "指定行":
            IsOk := ExcelRowToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定列":
            IsOk := ExcelColToRead(FilePath, sheet, Row, Col, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定区域-行":
            HasRowEnd := TryGetTabVarValue(&RowEnd, tableItem, index, Data.RowEndVar, true)
            HasColEnd := TryGetTabVarValue(&ColEnd, tableItem, index, Data.ColEndVar, true)
            if (!HasRowEnd || !HasColEnd)
                return
            RowEnd := Integer(RowEnd), ColEnd := Integer(ColEnd)
            err := CheckExcelRegionBounds(Row, Col, RowEnd, ColEnd)
            if (err != "") {
                RMTErrorShow(err, RMT_LV_WARN, "宏")
                return
            }
            IsOk := ExcelRangeRowToRead(FilePath, sheet, Row, Col, RowEnd, ColEnd, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
        case "指定区域-列":
            HasRowEnd := TryGetTabVarValue(&RowEnd, tableItem, index, Data.RowEndVar, true)
            HasColEnd := TryGetTabVarValue(&ColEnd, tableItem, index, Data.ColEndVar, true)
            if (!HasRowEnd || !HasColEnd)
                return
            RowEnd := Integer(RowEnd), ColEnd := Integer(ColEnd)
            err := CheckExcelRegionBounds(Row, Col, RowEnd, ColEnd)
            if (err != "") {
                RMTErrorShow(err, RMT_LV_WARN, "宏")
                return
            }
            IsOk := ExcelRangeColToRead(FilePath, sheet, Row, Col, RowEnd, ColEnd, &ResArr, item)
            if (IsOk)
                MySetGlobalArray(Data.SaveName, ResArr)
    }
}

; 指定区域：终止行/列 >= 起始；且行或列至少有一侧终止 > 起始（禁止单单元格）
; 字面量才校验；变量名则跳过（运行时再判）
CheckExcelRegionBounds(rowStart, colStart, rowEnd, colEnd) {
    hasRow := IsInteger(rowStart) && IsInteger(rowEnd)
    hasCol := IsInteger(colStart) && IsInteger(colEnd)
    if (hasRow) {
        r1 := Integer(rowStart), r2 := Integer(rowEnd)
        if (r2 < r1)
            return GetLang("终止行号必须大于或等于起始行号")
    }
    if (hasCol) {
        c1 := Integer(colStart), c2 := Integer(colEnd)
        if (c2 < c1)
            return GetLang("终止列号必须大于或等于起始列号")
    }
    if (hasRow && hasCol) {
        r1 := Integer(rowStart), r2 := Integer(rowEnd)
        c1 := Integer(colStart), c2 := Integer(colEnd)
        if (r2 == r1 && c2 == c1)
            return GetLang("指定区域无效：终止行与终止列不能同时等于起始（至少一侧终止大于起始）")
    }
    return ""
}

WriteExcel(Data, tableItem, index) {
    FilePath := GetReplaceVarText(tableItem, index, Data.FilePath)
    sheet := GetReplaceVarText(tableItem, index, Data.NameOrSerial, false)
    item := IsObject(tableItem) ? tableItem.Items[index] : ""
    range := Data.OperMode == "指定区域-行" || Data.OperMode == "指定区域-列"
    Content := range ? "" : GetReplaceVarText(tableItem, index, Data.Content)
    hasRowValue := TryGetTabVarValue(&RowValue, tableItem, index, Data.RowVar)
    hasColValue := TryGetTabVarValue(&ColValue, tableItem, index, Data.ColVar)
    if (!hasRowValue || !hasColValue)
        return
    RowValue := Integer(RowValue), ColValue := Integer(ColValue)

    switch Data.OperMode {
        case "单元格":
            ExcelCellToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "行号自增":
            ExcelRowToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "列号自增":
            ExcelColToWrite(FilePath, sheet, RowValue, ColValue, Content, item)
        case "指定区域-行":
            hasArray := TryGetArrValue(&Arr, Data.ArrName)
            if (hasArray) {
                ExcelRangeRowToWrite(FilePath, sheet, RowValue, ColValue, Arr, item)
            }
        case "指定区域-列":
            hasArray := TryGetArrValue(&Arr, Data.ArrName)
            if (hasArray) {
                ExcelRangeColToWrite(FilePath, sheet, RowValue, ColValue, Arr, item)
            }
    }
}

ReadTextFile(Data, tableItem, index) {
    FilePath := GetReplaceVarText(tableItem, index, Data.FilePath)
    switch Data.OperMode {
        case "读取全部内容":
            Content := FileRead(FilePath, Data.Encoding)
            MySetGlobalVariable([Data.SaveName], [Content], false)
        case "逐行读取":
            ResArr := []
            hasRowValue := TryGetTabVarValue(&RowValue, tableItem, index, Data.TextRowVar)
            if (hasRowValue) {
                FileEncoding(Data.Encoding)
                loop read, FilePath {
                    if (A_Index < RowValue)
                        continue
                    ResArr.Push(A_LoopReadLine)
                }
                MySetGlobalArray(Data.SaveName, ResArr)
            }
        case "指定行":
            Content := ""
            hasRowValue := TryGetTabVarValue(&RowValue, tableItem, index, Data.TextRowVar)
            if (hasRowValue) {
                FileEncoding(Data.Encoding)
                loop read, FilePath {
                    if (A_Index = RowValue) {
                        Content := A_LoopReadLine
                        break
                    }
                }
                MySetGlobalVariable([Data.SaveName], [Content], false)
            }
    }
}

WriteTextFile(Data, tableItem, index) {
    FilePath := GetReplaceVarText(tableItem, index, Data.FilePath)
    Content := GetReplaceVarText(tableItem, index, Data.Content)

    switch Data.OperMode {
        case "覆盖写入":
            FileObj := FileOpen(FilePath, "w", Data.Encoding)
            if !FileObj
                RMTErrorShow("文件打开失败: " FilePath, RMT_LV_ERROR, "宏")

            FileObj.Write(Content)
            FileObj.Close()
        case "追加写入":
            FileObj := FileOpen(FilePath, "a", Data.Encoding)
            FileObj.Write(Content)
            FileObj.Close()
        case "追加写入-行":
            FileObj := FileOpen(FilePath, "a", Data.Encoding)
            FileObj.WriteLine("")
            FileObj.Write(Content)
            FileObj.Close()
        case "指定行", "行号自增":
            if (!TryGetTabVarValue(&row, tableItem, index, Data.TextRowVar) || !IsInteger(row) || row < 1)
                return
            lines := FileExist(FilePath) ? StrSplit(FileRead(FilePath, Data.Encoding), "`n", "`r") : []
            if (Data.OperMode == "行号自增") {
                while (row <= lines.Length && lines[row] != "")
                    row++
            }
            while (lines.Length < row)
                lines.Push("")
            lines[row] := Content
            file := FileOpen(FilePath, "w", Data.Encoding)
            try {
                for i, line in lines {
                    if (i < lines.Length)
                        file.WriteLine(line)
                    else
                        file.Write(line)
                }
            } finally {
                file.Close()
            }
    }
}
