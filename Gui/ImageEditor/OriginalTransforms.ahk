    ; ------------------------------------------------------------------
    ; 原图页扩展处理：缩放 / 旋转 / 翻转 / 颜色替换
    ; ------------------------------------------------------------------
    OnOriginalPanelToggle(targetName, *) {
        if (!IsObject(this.ui) || this.EditorMode != "original")
            return
        cur := this.ui.Query(targetName ">Visibility") == "Visible"
        if (!cur && (this.OriginalTool != "" || this.EraseOps.Length > 0)) {
            this._ExitOriginalTool()
            this._SyncOriginalToolUi()
            this._Render()
        }
        for name in ["ResizePopCon", "RotatePopCon", "FlipPopCon", "ReplacePopCon"]
            try this.ui.Update(name, "Visibility", (name == targetName && !cur) ? "Visible" : "Collapsed")
        for btnName, popName in Map(
            "BtnResizePop", "ResizePopCon",
            "BtnRotatePop", "RotatePopCon",
            "BtnFlipPop", "FlipPopCon",
            "BtnReplacePop", "ReplacePopCon") {
            active := (popName == targetName && !cur)
            try this.ui.Update(btnName, "Background", active ? "{DynamicResource ActionBg}" : "{DynamicResource ControlBg}")
            try this.ui.Update(btnName, "BorderBrush", active ? "{DynamicResource ActionStroke}" : "{DynamicResource ControlBorder}")
            try this.ui.Update(btnName, "Foreground", active ? "{DynamicResource ActionText}" : "{DynamicResource TextMain}")
        }
    }

    _ApplyTransformedBitmap(srcBitmap, dstW, dstH, drawFn) {
        outBitmap := Gdip_CreateBitmap(dstW, dstH, 0x26200A)
        if (!outBitmap)
            return false
        graphics := Gdip_GraphicsFromImage(outBitmap)
        if (!graphics) {
            Gdip_DisposeImage(outBitmap)
            return false
        }
        Gdip_SetInterpolationMode(graphics, 7)
        Gdip_SetSmoothingMode(graphics, 4)
        drawFn.Call(graphics, outBitmap)
        Gdip_DeleteGraphics(graphics)

        tempPath := RmtPaths.Cache("RMT_tx_" A_TickCount ".png")
        ok := (Gdip_SaveBitmapToFile(outBitmap, tempPath) == 0)
        Gdip_DisposeImage(outBitmap)
        if (!ok || !FileExist(tempPath)) {
            try FileDelete(tempPath)
            return false
        }
        this._ReleaseFile()
        if (!this._MoveWithRetry(tempPath, this.TemplatePath)) {
            try FileDelete(tempPath)
            return false
        }
        this.OrigW := 0, this.OrigH := 0
        this.Zoom := 0
        this._Render()
        this._SyncImageInfo()
        return true
    }

    OnApplyResize(*) {
        if (!IsObject(this.ui) || this.EditorMode != "original" || this.TemplatePath == "")
            return
        wText := Trim(String(this.ui.Query("ResizeWCon>Text")))
        hText := Trim(String(this.ui.Query("ResizeHCon>Text")))
        if (!RegExMatch(wText, "^\d+$") || !RegExMatch(hText, "^\d+$"))
            return
        newW := Integer(wText), newH := Integer(hText)
        if (newW < 1 || newH < 1 || newW > 8192 || newH > 8192)
            return
        srcBitmap := Gdip_CreateBitmapFromFile(this.TemplatePath)
        if (!srcBitmap)
            return
        srcW := Gdip_GetImageWidth(srcBitmap), srcH := Gdip_GetImageHeight(srcBitmap)
        try this._ApplyTransformedBitmap(srcBitmap, newW, newH, (g, *) => Gdip_DrawImage(g, srcBitmap, 0, 0, newW, newH, 0, 0, srcW, srcH))
        finally Gdip_DisposeImage(srcBitmap)
    }

    OnRotateImage(angle, *) {
        if (!IsObject(this.ui) || this.EditorMode != "original" || this.TemplatePath == "")
            return
        ; Gdiplus RotateFlipType: 90=1, 180=2, 270=3
        rfType := angle == 90 ? 1 : (angle == 180 ? 2 : 3)
        this._ApplyRotateFlip(rfType)
    }

    OnFlipImage(axis, *) {
        if (!IsObject(this.ui) || this.EditorMode != "original" || this.TemplatePath == "")
            return
        ; Gdiplus RotateFlipType: FlipX=4, FlipY=6
        rfType := axis == "H" ? 4 : 6
        this._ApplyRotateFlip(rfType)
    }

    _ApplyRotateFlip(rfType) {
        srcBitmap := Gdip_CreateBitmapFromFile(this.TemplatePath)
        if (!srcBitmap)
            return
        DllCall("gdiplus\GdipImageRotateFlip", "Ptr", srcBitmap, "Int", rfType)
        tempPath := RmtPaths.Cache("RMT_rf_" A_TickCount ".png")
        ok := (Gdip_SaveBitmapToFile(srcBitmap, tempPath) == 0)
        Gdip_DisposeImage(srcBitmap)
        if (!ok || !FileExist(tempPath)) {
            try FileDelete(tempPath)
            return
        }
        this._ReleaseFile()
        if (!this._MoveWithRetry(tempPath, this.TemplatePath)) {
            try FileDelete(tempPath)
            return
        }
        this.OrigW := 0, this.OrigH := 0
        this.Zoom := 0
        this._Render()
        this._SyncImageInfo()
    }

    OnApplyColorReplace(*) {
        if (!IsObject(this.ui) || this.EditorMode != "original" || this.TemplatePath == "")
            return
        srcHex := RegExReplace(Trim(String(this.ui.Query("ReplaceSrcCon>Text"))), "^#|0x", "")
        dstHex := RegExReplace(Trim(String(this.ui.Query("ReplaceDstCon>Text"))), "^#|0x", "")
        tolText := Trim(String(this.ui.Query("ReplaceTolCon>Text")))
        if (!RegExMatch(srcHex, "^[0-9A-Fa-f]{6}$"))
            return
        isTransparent := (StrLower(dstHex) == "transparent" || dstHex == "")
        if (!isTransparent && !RegExMatch(dstHex, "^[0-9A-Fa-f]{6}$"))
            return
        tol := RegExMatch(tolText, "^\d+$") ? Max(0, Min(255, Integer(tolText))) : 15

        sr := Integer("0x" SubStr(srcHex, 1, 2))
        sg := Integer("0x" SubStr(srcHex, 3, 2))
        sb := Integer("0x" SubStr(srcHex, 5, 2))
        dstArgb := isTransparent ? 0x00000000 : (0xFF000000 | Integer("0x" dstHex))

        srcBitmap := Gdip_CreateBitmapFromFile(this.TemplatePath)
        if (!srcBitmap)
            return
        w := Gdip_GetImageWidth(srcBitmap), h := Gdip_GetImageHeight(srcBitmap)
        if (w <= 0 || h <= 0) {
            Gdip_DisposeImage(srcBitmap)
            return
        }
        loop h {
            y := A_Index - 1
            loop w {
                x := A_Index - 1
                px := Gdip_GetPixel(srcBitmap, x, y)
                a := (px >> 24) & 0xFF
                if (a == 0)
                    continue
                r := (px >> 16) & 0xFF
                g := (px >> 8) & 0xFF
                b := px & 0xFF
                if (Abs(r - sr) <= tol && Abs(g - sg) <= tol && Abs(b - sb) <= tol)
                    Gdip_SetPixel(srcBitmap, x, y, dstArgb)
            }
        }
        tempPath := RmtPaths.Cache("RMT_cr_" A_TickCount ".png")
        ok := (Gdip_SaveBitmapToFile(srcBitmap, tempPath) == 0)
        Gdip_DisposeImage(srcBitmap)
        if (!ok || !FileExist(tempPath)) {
            try FileDelete(tempPath)
            return
        }
        this._ReleaseFile()
        if (!this._MoveWithRetry(tempPath, this.TemplatePath)) {
            try FileDelete(tempPath)
            return
        }
        this.OrigW := 0, this.OrigH := 0
        this.Zoom := 0
        this._Render()
        this._SyncImageInfo()
    }
