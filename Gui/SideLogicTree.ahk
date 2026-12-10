#Requires AutoHotkey v2.0

; 主窗口侧栏「逻辑树」宿主：每页签一个 MacroEditGui(reuseShared) 实例
; 依赖：由 GlobalUtil 在 MacroEditGui 之后 Include 本文件
class SideLogicTree {
    static CtxMenuBound := false
    static HotkeyBound := false

    __New(mainWin) {
        this.mainWin := mainWin
        this.editors := Map()
        this._allExpanded := true   ; 默认树节点展开；工具钮切换全部展开/收起
    }

    Ensure(t) {
        if (this.editors.Has(t))
            return this.editors[t]
        if (!IsObject(this.mainWin) || !IsObject(this.mainWin.ui))
            return ""
        ed := MacroEditGui(true)
        ed._undoBtnName := "SideToolUndo_" t
        ed._redoBtnName := "SideToolRedo_" t
        names := {
            treeName: "SideTreeList_" t,
            insertLineName: "SideDragInsertLine_" t,
            dragGhostName: "SideDragGhost_" t,
            dragGhostTxtName: "SideDragGhostTxt_" t,
            dragGhostImgName: "SideDragGhostImg_" t,
            ctxMenuName: "SideTreeCtxMenu",
            branchCtxMenuName: "SideBranchCtxMenu",
            blankCtxMenuName: "SideTreeBlankCtxMenu",
            menuEditName: "SideMenuEditCmd",
            menuSkipName: "SideMenuSkipCmd",
            menuDebugName: "SideMenuDebugCmd",
            menuBpName: "SideMenuBpCmd",
            menuCopyName: "SideMenuCopyCmd",
            menuSharedCopyName: "SideMenuSharedCopyCmd",
            menuPasteName: "SideMenuPasteCmd",
            menuDeleteName: "SideMenuDeleteCmd",
            menuBranchDeleteName: "SideMenuBranchDelete",
            menuBlankPasteName: "SideMenuBlankPasteCmd",
            menuInsertNextPrefix: "SideMenuInsertNext_",
            menuInsertFavName: "SideMenuInsertFavCmd",
            menuInsertFavEmptyName: "SideMenuInsertFavEmpty",
            menuInsertFavPrefix: "SideMenuInsertFav_",
            menuBlankInsertPrefix: "SideMenuBlankInsert_",
            menuBlankInsertFavEmptyName: "SideMenuBlankInsertFavEmpty",
            menuBlankInsertFavPrefix: "SideMenuBlankInsertFav_",
            menuBranchAddPrefix: "SideMenuBranchAdd_"
        }
        bindCtx := !SideLogicTree.CtxMenuBound
        bindHk := !SideLogicTree.HotkeyBound
        onChanged := ObjBindMethod(this, "_OnMacroChanged", t)
        onBpChanged := ObjBindMethod(this, "_OnBpChanged", t)
        ed.AttachSidePanel(this.mainWin.ui, names, onChanged, bindCtx, bindHk, onBpChanged)
        if (bindCtx)
            SideLogicTree.CtxMenuBound := true
        if (bindHk)
            SideLogicTree.HotkeyBound := true
        this.editors[t] := ed
        return ed
    }

    Activate(t) {
        for tab, ed in this.editors
            ed.SetSideActive(tab == t)
        this.Ensure(t)
        if (this.editors.Has(t))
            this.editors[t].SetSideActive(true)
    }

    Load(t, macroStr, bpStr, windowBindingContext) {
        ed := this.Ensure(t)
        if (!IsObject(ed))
            return
        this.Activate(t)
        ed.WindowBindingContext := windowBindingContext
        ed.LoadSideMacro(macroStr, bpStr)
    }

    Get(t) {
        return this.editors.Has(t) ? this.editors[t] : ""
    }

    ActiveEditor() {
        t := MainSoftData.TableIndex
        return this.Get(t)
    }

    _OnMacroChanged(t, macroStr) {
        if (!IsObject(this.mainWin))
            return
        this.mainWin._WriteSideTreeMacroStr(t, macroStr)
    }

    _OnBpChanged(t, bpStr) {
        if (!IsObject(this.mainWin))
            return
        this.mainWin._WriteSideTreeBreakpoints(t, bpStr)
    }

    SyncToolToggles(t) {
        if (!IsObject(this.mainWin) || !IsObject(this.mainWin.ui))
            return
        recordOn := false
        try recordOn := !!UIControls.ToolCheckRecord.Value
        this.mainWin.SyncSideToolToggle(t, "Record", recordOn)

    }

    RefreshBranchLayout() {
        for tab, ed in this.editors {
            if (IsObject(ed) && IsObject(ed.MacroTreeViewCon))
                ed.MacroTreeViewCon.Render()
        }
    }
}
