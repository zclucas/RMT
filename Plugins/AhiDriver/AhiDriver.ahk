#Include ..\..\Main\Shared\Paths.ahk
; AHI Driver Wrapper
; Description: 封装 AutoHotInterception 为通用输入驱动
; Version: 1.4 (支持键盘+鼠标智能识别)
; 基于 evilC/AutoHotInterception 库

#Requires AutoHotkey v2.0
#Include AutoHotInterception.ahk

global AHI_Driver := ""
global AHI_Devices := [{id: 0, handle: ""}, {id: 0, handle: ""}]

; 诊断日志：统一走「运行诊断」通道（debug 级），与 MouseMoveUtil 汇流，不另建文件。
_AHI_Log(tag, msg) {
    RMTLogDiag("AHI/" tag, msg, RMT_LV_DEBUG)
}

; 鼠标键映射表（名称 → AHI 按钮编号）
; 基于 Interception API: interception.h
; BUTTON_1=左键(0), BUTTON_2=右键(1), BUTTON_3=中键(2), BUTTON_4=X1(3), BUTTON_5=X2(4)
; 参考: https://github.com/oblitum/Interception/blob/master/library/interception.h
global AHI_MouseBtnMap := Map(
    "LButton", 0,    ; 左键 → BUTTON_1 (INTERCEPTION_MOUSE_LEFT_BUTTON_DOWN = 0x001)
    "RButton", 1,    ; 右键 → BUTTON_2 (INTERCEPTION_MOUSE_RIGHT_BUTTON_DOWN = 0x004)
    "MButton", 2,    ; 中键 → BUTTON_3 (INTERCEPTION_MOUSE_MIDDLE_BUTTON_DOWN = 0x010)
    "XButton1", 3,   ; 侧键1 → BUTTON_4 (INTERCEPTION_MOUSE_BUTTON_4_DOWN = 0x040)
    "XButton2", 4    ; 侧键2 → BUTTON_5 (INTERCEPTION_MOUSE_BUTTON_5_DOWN = 0x100)
)

; 滚轮映射表（名称 → [AHI 按钮编号, state]）
; AHI 的滚轮不是"移动"，而是通过按钮事件发送：
;   button 5 = 垂直滚轮，6 = 横向滚轮
;   state 1 = 上/右，-1 = 下/左
; 参考: https://github.com/evilC/AutoHotInterception
global AHI_WheelMap := Map(
    "WheelUp",    [5, 1],
    "WheelDown",  [5, -1],
    "WheelRight", [6, 1],
    "WheelLeft",  [6, -1]
)

; AHI 安装目录（含 install.ps1 / 安装卸载.bat）
GetAHIPluginDir() {
    if (IsSet(AHIPluginDir) && DirExist(AHIPluginDir))
        return AHIPluginDir
    cand := RmtPaths.Working("Plugins\AhiDriver\installer")
    if DirExist(cand)
        return cand
    cand := RmtPaths.Working("..\Plugins\AhiDriver\installer")
    if DirExist(cand)
        return cand
    return RmtPaths.Working("Plugins\AhiDriver\installer")
}

; 读取文件 ProductName（用于判断 keyboard.sys / mouse.sys 是否为 Interception）
GetFileProductName(path) {
    if !FileExist(path)
        return ""
    size := DllCall("version\GetFileVersionInfoSizeW", "wstr", path, "ptr", 0)
    if !size
        return ""
    buf := Buffer(size)
    if !DllCall("version\GetFileVersionInfoW", "wstr", path, "uint", 0, "uint", size, "ptr", buf)
        return ""
    if !DllCall("version\VerQueryValueW", "ptr", buf, "wstr", "\VarFileInfo\Translation", "ptr*", &pTrans := 0, "uint*", &len := 0) || !pTrans
        return ""
    lang := Format("{:04X}{:04X}", NumGet(pTrans, 0, "UShort"), NumGet(pTrans, 2, "UShort"))
    if !DllCall("version\VerQueryValueW", "ptr", buf, "wstr", "\StringFileInfo\" lang "\ProductName", "ptr*", &pName := 0, "uint*", &nLen := 0) || !pName
        return ""
    return StrGet(pName, "UTF-16")
}

; 是否已安装完整 Interception 驱动（文件 + UpperFilters 钩子）
IsInterceptionInstalled() {
    systemDir := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative" : "System32"))
    kbdSys := RmtPaths.Join(systemDir, "drivers\keyboard.sys")
    mouSys := RmtPaths.Join(systemDir, "drivers\mouse.sys")
    if (GetFileProductName(kbdSys) != "Interception" || GetFileProductName(mouSys) != "Interception")
        return false

    kbdClass := "{4D36E96B-E325-11CE-BFC1-08002BE10318}"
    mouClass := "{4D36E96F-E325-11CE-BFC1-08002BE10318}"
    try {
        kbdFilters := RegRead("HKLM\SYSTEM\CurrentControlSet\Control\Class\" kbdClass, "UpperFilters")
        mouFilters := RegRead("HKLM\SYSTEM\CurrentControlSet\Control\Class\" mouClass, "UpperFilters")
    } catch {
        return false
    }
    ; REG_MULTI_SZ 读出为换行分隔
    hasKbd := false, hasMou := false
    for part in StrSplit(kbdFilters, "`n", "`r") {
        if (Trim(part) = "keyboard") {
            hasKbd := true
            break
        }
    }
    for part in StrSplit(mouFilters, "`n", "`r") {
        if (Trim(part) = "mouse") {
            hasMou := true
            break
        }
    }
    return hasKbd && hasMou
}

; 未安装 Interception 时提示。
; 返回 "reboot" 表示安装成功且用户确认立即重启；true 表示已尝试安装；false 表示取消或未找到脚本。
ShowInterceptionInstallTip() {
    tipText := GetLang("使用AHI需要安装interception") "`n`n"
        . GetLang("（Plugins/AhiDriver/installer/安装卸载bat 可以手动操作）")

    if (RmtDialog.Choose(tipText, GetLang("提示"), [GetLang("自动安装"), GetLang("取消")]) != 1)
        return false

    ahiDir := GetAHIPluginDir()
    installPs1 := RmtPaths.Join(ahiDir, "install.ps1")
    if !FileExist(installPs1) {
        RmtDialog.Info(GetLang("未找到 Interception 安装脚本") "`n" installPs1, GetLang("提示"), 48)
        return false
    }

    ps := RmtPaths.Windows((A_Is64bitOS && A_PtrSize == 4 ? "Sysnative" : "System32") "\WindowsPowerShell\v1.0\powershell.exe")
    if !FileExist(ps)
        ps := "powershell.exe"
    cmd := Format('"{1}" -NoProfile -ExecutionPolicy Bypass -File "{2}" -Action install -NoPause', ps, installPs1)
    exitCode := RunWait(cmd, ahiDir)
    if (exitCode = 0) {
        RmtDriverReboot.Mark("ahi")
        if (RmtDialog.Confirm(GetLang("Interception 安装完成，需重启电脑后才能生效。是否立即重启？"), GetLang("提示")))
            return "reboot"
    } else {
        RmtDialog.Info(GetLang("Interception 安装失败，可手动运行 Plugins/AhiDriver/installer/安装卸载.bat"), GetLang("提示"), 48)
    }
    return true
}

; 延迟初始化函数（首次使用时调用）
InitAHI() {
    static hasTipNoInterception := false

    if (IsObject(AHI_Driver)) {
        return true
    }

    if (!IsInterceptionInstalled()) {
        if (!hasTipNoInterception) {
            hasTipNoInterception := true
            if (ShowInterceptionInstallTip() = "reboot")
                Shutdown(2)
        }
        return false
    }

    try {
        driver := AutoHotInterception()
        driver.SetState(false)
        keyboard := AhiResolveDevice(driver, false)
        mouse := AhiResolveDevice(driver, true)
        if (!keyboard && !mouse)
            throw Error("未检测到可用的 Interception 键盘或鼠标设备。")
        global AHI_Driver := driver
        return true
    } catch as err {
        throw Error("AHI 驱动加载失败：" err.Message
            . "`n" (RmtDriverReboot.Pending("ahi") ? GetLang("驱动已安装，重启电脑后生效") : "请检查 Interception 驱动、插件文件及设备连接。"))
    }
}

AhiResolveDevice(driver, isMouse) {
    ; 每个 Worker 独立校验当前槽位。仅在设备消失或编号复用时扫描同类设备。
    cached := AHI_Devices[isMouse ? 2 : 1]
    if (cached.id && driver.DeviceHandle(cached.id) == cached.handle)
        return cached.id
    selected := {id: 0, handle: ""}
    loop 10 {
        id := (isMouse ? 10 : 0) + A_Index
        handle := driver.DeviceHandle(id)
        if (!handle || RegExMatch(handle, "i)VID_2E8A&PID_001[01](?![0-9A-F])"))
            continue
        if (!selected.id || handle == cached.handle)
            selected := {id: id, handle: handle}
        if (handle == cached.handle)
            break
    }
    AHI_Devices[isMouse ? 2 : 1] := selected
    return selected.id
}

AhiDeviceId(isMouse) {
    id := AhiResolveDevice(AHI_Driver, isMouse)
    if (!id)
        throw Error("AHI 未检测到可用的" (isMouse ? "鼠标" : "键盘") "设备，请检查连接和 Interception 驱动。")
    return id
}

AhiDestroy() {
    global AHI_Driver
    if (IsObject(AHI_Driver)) {
        try {
            AHI_Driver.SetState(false)
        }
    }
}

AhiSetState(state) {
    if (!InitAHI())
        return
    
    global AHI_Driver
    AHI_Driver.SetState(state)
}

; 发送单个按键（自动识别键盘/鼠标）
AhiSendKey(key, state := 1) {
    if (!InitAHI())
        return false

    global AHI_Driver, AHI_MouseBtnMap, AHI_WheelMap

    ; 检查是否为鼠标按键
    if (AHI_MouseBtnMap.Has(key)) {
        btnNum := AHI_MouseBtnMap[key]

        if (state == 1) {
            AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 1)
        } else {
            AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 0)
        }
        return true
    }

    ; 滚轮：一次性事件，只在 state==1 时发送（旧的 SendMouseMoveRelative 会把光标当 Y 轴移动，且方向相反）
    if (AHI_WheelMap.Has(key)) {
        if (state == 1) {
            wheel := AHI_WheelMap[key]
            AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), wheel[1], wheel[2])
            _AHI_Log("AHI_Wheel", Format("key={} btn={} state={}", key, wheel[1], wheel[2]))
        }
        return true
    }

    ; 键盘按键
    ; 注意：AHI 只认 <=256 的扫描码，以及 256+ 白名单内的扩展键（方向键/Insert/Delete/Win/RCtrl/RAlt/RShift/
    ; NumLock/NumpadEnter/NumpadDiv/PrtScr/AppsKey）。多媒体键（Volume_*/Media_*/Browser_*/Launch_*）的
    ; AHK 扫描码都 >256 且不在白名单内，AHI 会直接抛异常，必须拦下来，否则整个宏会被打断
    scanCode := GetKeySC(key)
    if (scanCode != 0) {
        deviceId := AhiDeviceId(false)
        try
            AHI_Driver.SendKeyEvent(deviceId, scanCode, state)
        catch as err {
            _AHI_Log("AHI_KeyErr", Format("key={} sc=0x{:X} state={} err={}", key, scanCode, state, err.Message))
            return false
        }
        return true
    }
    
    return false
}

; 发送按键字符串（支持组合键，自动识别键盘/鼠标）
; 注意：此函数用于独立发送完整按键序列（按下+释放），与 SendAHIKey 不同
AhiSend(keys) {
    if (!InitAHI())
        return false

    global AHI_Driver, AHI_MouseBtnMap, AHI_WheelMap
    keys := Trim(keys)
    if (keys == "")
        return false

    ; 预处理：提取大括号内的内容（如 {LButton}, {Ctrl}）
    pos := 1
    while (pos <= StrLen(keys)) {
        char := SubStr(keys, pos, 1)

        if (char == "{") {
            ; 查找匹配的 }
            endPos := InStr(keys, "}", , pos + 1)
            if (endPos == 0)
                endPos := StrLen(keys) + 1

            ; 提取括号内的键名
            keyName := SubStr(keys, pos + 1, endPos - pos - 1)

            ; 处理特殊键
            if (AHI_MouseBtnMap.Has(keyName)) {
                btnNum := AHI_MouseBtnMap[keyName]
                AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 1)
                AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 0)
            } else if (AHI_WheelMap.Has(keyName)) {
                wheel := AHI_WheelMap[keyName]
                AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), wheel[1], wheel[2])
            } else {
                ; 键盘按键
                scanCode := GetKeySC(keyName)
                if (scanCode != 0) {
                    AHI_Driver.SendKeyEvent(AhiDeviceId(false), scanCode, 1)
                    AHI_Driver.SendKeyEvent(AhiDeviceId(false), scanCode, 0)
                }
            }

            pos := endPos + 1
        } else if (char != " ") {
            ; 单个字符键盘按键
            scanCode := GetKeySC(char)
            if (scanCode != 0) {
                AHI_Driver.SendKeyEvent(AhiDeviceId(false), scanCode, 1)
                AHI_Driver.SendKeyEvent(AhiDeviceId(false), scanCode, 0)
            }

            pos++
        } else {
            ; 空格，跳过
            pos++
        }
    }

    return true
}

; 发送修饰键 + 普通键组合（辅助函数，一般不直接用于宏系统）
AhiSendCombo(key, modifiers*) {
    if (!InitAHI())
        return false

    global AHI_Driver

    for mod in modifiers {
        modScanCode := GetKeySC(mod)
        if (modScanCode != 0)
            AHI_Driver.SendKeyEvent(AhiDeviceId(false), modScanCode, 1)
    }

    keyScanCode := GetKeySC(key)
    if (keyScanCode != 0) {
        AHI_Driver.SendKeyEvent(AhiDeviceId(false), keyScanCode, 1)
        AHI_Driver.SendKeyEvent(AhiDeviceId(false), keyScanCode, 0)
    }

    Loop (modifiers.Length) {
        mod := modifiers[modifiers.Length - A_Index + 1]
        modScanCode := GetKeySC(mod)
        if (modScanCode != 0)
            AHI_Driver.SendKeyEvent(AhiDeviceId(false), modScanCode, 0)
    }

    return true
}

; 规范化鼠标键名（支持 L/R/M 缩写与 LButton 等完整名）
AhiNormalizeMouseBtn(whichButton := "L") {
    btnName := whichButton
    if (btnName == "L")
        return "LButton"
    if (btnName == "R")
        return "RButton"
    if (btnName == "M")
        return "MButton"
    return btnName
}

; 鼠标点击（Interception）；clickCount 为点击次数
AhiClick(whichButton := "L", clickCount := 1) {
    if (!InitAHI()) {
        ; AHK v2 的 Click 最多 3 个参数（X, Y, Options），次数要拼进 Options 字符串
        static fallbackBtn := Map("LButton", "Left", "RButton", "Right", "MButton", "Middle"
            , "XButton1", "X1", "XButton2", "X2")
        btnName := AhiNormalizeMouseBtn(whichButton)
        btnOpt := fallbackBtn.Has(btnName) ? fallbackBtn[btnName] : "Left"
        cnt := Max(1, Integer(clickCount))
        Loop cnt {
            Click(btnOpt)
            if (A_Index < cnt)
                Sleep(50)
        }
        return false
    }

    global AHI_Driver, AHI_MouseBtnMap
    btnName := AhiNormalizeMouseBtn(whichButton)
    btnNum := AHI_MouseBtnMap.Has(btnName) ? AHI_MouseBtnMap[btnName] : 0
    clickCount := Max(1, Integer(clickCount))

    loop clickCount {
        AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 1)
        AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 0)
        if (A_Index < clickCount)
            Sleep(50)
    }
    return true
}

; 鼠标按下/释放（用于拖拽等）
AhiMouseDown(whichButton := "L") {
    if (!InitAHI())
        return false

    global AHI_Driver, AHI_MouseBtnMap
    btnName := AhiNormalizeMouseBtn(whichButton)
    btnNum := AHI_MouseBtnMap.Has(btnName) ? AHI_MouseBtnMap[btnName] : 0
    AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 1)
    return true
}

AhiMouseUp(whichButton := "L") {
    if (!InitAHI())
        return false

    global AHI_Driver, AHI_MouseBtnMap
    btnName := AhiNormalizeMouseBtn(whichButton)
    btnNum := AHI_MouseBtnMap.Has(btnName) ? AHI_MouseBtnMap[btnName] : 0
    AHI_Driver.SendMouseButtonEvent(AhiDeviceId(true), btnNum, 0)
    return true
}

; ========== 鼠标移动（Interception，正式接口） ==========

; 相对移动
AhiMoveR(x, y) {
    if (!InitAHI())
        return false
    global AHI_Driver
    AHI_Driver.SendMouseMoveRelative(AhiDeviceId(true), Integer(x), Integer(y))
    return true
}

; 绝对移动到屏幕坐标。
AhiMoveAbs(targetX, targetY) => AhiMoveAbsSmooth(targetX, targetY, 100)

AhiMoveAbsSmooth(targetX, targetY, speed := 0, item := "") {
    if (!InitAHI())
        return false
    return MoveDriverCursorAbs(targetX, targetY, speed, AhiSendAbsolutePoint, item)
}

AhiSendAbsolutePoint(x, y, left, top, width, height) {
    ; 映射到像素中心，避免归一化时落到相邻像素。
    absX := Floor((x - left + 0.5) * 65536 / width)
    absY := Floor((y - top + 0.5) * 65536 / height)
    return AHI_Driver.SendMouseMoveVirtualDesktop(AhiDeviceId(true), absX, absY)
}

AhiMoveRSmooth(relX, relY, speed := 0, item := "") {
    if (!InitAHI())
        return false
    return MoveDriverCursorRel(relX, relY, speed, AhiMoveR, item)
}
