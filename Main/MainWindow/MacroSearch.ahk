#Requires AutoHotkey v2.0
; ============================================================================
; 宏列表筛选（按备注 / 触发键 / 指令内容）
; 每个宏页签一个输入框；筛选串保存在 _macroSearch（页签位置号 → 文本）。
; 不做输入防抖：VL_INIT 是单次 IPC 全量重建，千条级也在一帧量级。
; ============================================================================

    _MacroSearchText(t) {
        if (!this.HasOwnProp("_macroSearch") || !IsObject(this._macroSearch))
            return ""
        return this._macroSearch.Has(t) ? this._macroSearch[t] : ""
    }

    OnMacroSearchChanged(t, state, ctrl, event) {
        text := Trim(String(this.ui.Query("MacroSearch_" t)))
        if (!this.HasOwnProp("_macroSearch") || !IsObject(this._macroSearch))
            this._macroSearch := Map()
        this._macroSearch[t] := text
        this._ApplyMacroSearch(t)
        if (this.HasOwnProp("_revealMacro") && IsObject(this._revealMacro) && this._revealMacro.tab == t) {
            idx := this._revealMacro.index
            this._revealMacro := ""
            this.SelectSideTreeItem(t, idx)
        }
    }

    OnMacroSearchClear(t, state, ctrl, event) {
        try this.ui.Update("MacroSearch_" t, "Text", "")
        if (!this.HasOwnProp("_macroSearch") || !IsObject(this._macroSearch))
            this._macroSearch := Map()
        this._macroSearch[t] := ""
        this._ApplyMacroSearch(t)
    }

    _ApplyMacroSearch(t) {
        qi := this._TabIndexOf(t)
        if (qi == 0)
            return
        tableItem := MySoftData.TableInfo[qi]
        this._vl.Init(t, tableItem, "", this._MacroSearchText(t))
        this._UpdateMacroSearchInfo(t, tableItem)
    }

    ; 命中提示：搜索时显示「命中 N 条」，无结果显示空状态文案。
    _UpdateMacroSearchInfo(t, tableItem) {
        q := this._MacroSearchText(t)
        if (q == "") {
            try this.ui.Update("MacroSearchInfo_" t, "Visibility", "Collapsed")
            return
        }
        ql := StrLower(q)
        hits := 0
        for i, item in tableItem.Items {
            fold := 0
            for f, fd in tableItem.Folds {
                if (fd.ID == item.FoldID) {
                    fold := fd
                    break
                }
            }
            if (IsObject(fold) && this._MacroGroupMatches(t, fold) && this._vl._RowMatchesFilter(tableItem, i, t, ql, fold))
                hits += 1
        }
        text := hits ? Format(GetLang("命中 {1} 条"), hits) : GetLang("没有匹配的宏，Esc 清空筛选")
        try {
            this.ui.Update("MacroSearchInfo_" t, "Text", text)
            this.ui.Update("MacroSearchInfo_" t, "Visibility", "Visible")
        }
    }

    ; 页签位置号(1 起) → TableInfo 下标；找不到返回 0。
    ; 注意：_useVirtual 与 _tabOrder 都以「TableInfo 下标」为键（见 BuildAndShow 里的
    ; _tabOrder.Push(i)），所以这里的页签号就是表下标，不能再用页签位置去查表。
    _TabIndexOf(t) {
        return t
    }
