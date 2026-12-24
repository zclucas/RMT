#Requires AutoHotkey v2.0

; VIIPER localhost TCP API. 键鼠总线由主进程独占，Worker 只提交输入请求。
; 协议参考：https://github.com/Alia5/VIIPER/tree/main/docs/api
class ViiperInputSource {
    ; 热键钩子先于 WM_INPUT 执行，保留松开后仍在途的事件。
    static Until := Map()

    static MouseCode(name) {
        static codes := Map("lbutton",-1,"rbutton",-2,"mbutton",-4,"xbutton1",-8,"xbutton2",-16,
            "wheelup",-32,"wheeldown",-33,"wheelleft",-34,"wheelright",-35)
        return codes.Get(StrLower(name), 0)
    }

    static Active(id) {
        if (id is Integer && id < 0 && id > -32 && (ViiperInput.Buttons & -id))
            return true
        if (ViiperInput.MouseMarker && id == ViiperInput.MouseMarker)
            return true
        return ViiperInput.Keys.Has(id) || (ViiperInput.DeviceMarker && id == ViiperInput.DeviceMarker)
            || this.Until.Get(id, 0) > DllCall("GetTickCount64", "UInt64")
    }

    static Retire(id) {
        if id
            this.Until[id] := DllCall("GetTickCount64", "UInt64") + 35
    }

    ; 只认本次挂载新增的键鼠，避免把同型号的已有设备当成自己的输出。
    static Devices(kind) {
        keyboard := kind == "keyboard"
        hardware := keyboard ? "VID_2E8A&PID_0010" : "VID_2E8A&PID_0011"
        result := Map(), count := 0, stride := A_PtrSize * 2
        if DllCall("GetRawInputDeviceList", "Ptr", 0, "UInt*", &count, "UInt", stride, "Int") < 0
            return result
        list := Buffer(stride * count)
        n := DllCall("GetRawInputDeviceList", "Ptr", list, "UInt*", &count, "UInt", stride, "Int")
        if (n <= 0)
            return result
        loop n {
            offset := stride * (A_Index - 1)
            if NumGet(list, offset + A_PtrSize, "UInt") != keyboard
                continue
            dev := NumGet(list, offset, "Ptr"), size := 1024, path := Buffer(size * 2)
            if (DllCall("GetRawInputDeviceInfoW", "Ptr", dev, "UInt", 0x20000007,
                "Ptr", path, "UInt*", &size, "Int") > 0 && InStr(StrGet(path), hardware))
                result[dev] := true
        }
        return result
    }
}

class ViiperInput {
    static Forward := 0
    static Owners := Map()
    static DeviceMarker := 0
    static MouseMarker := 0
    static KeyboardFailure := ""
    static Bus := 0
    static Streams := Map()
    static Keys := Map()
    static Buttons := 0
    static Started := false

    static Connect(requestDownload := true) {
        if (!this.Started) {
            if DllCall("Ws2_32\WSAStartup", "UShort", 0x202, "Ptr", Buffer(512), "Int")
                throw Error("VIIPER: Winsock 初始化失败")
            this.Started := true
            OnExit((*) => this.Close())
        }
        s := DllCall("Ws2_32\socket", "Int", 2, "Int", 1, "Int", 6, "Ptr")
        if (s == -1)
            throw Error("VIIPER: 无法创建连接")
        try {
            ; 只连接环回地址；非阻塞 connect + select 限制连接等待。
            flag := Buffer(4, 0), NumPut("UInt", 1, flag)
            DllCall("Ws2_32\ioctlsocket", "Ptr", s, "UInt", 0x8004667E, "Ptr", flag)
            addr := Buffer(16, 0)
            NumPut("UShort", 2, addr)
            NumPut("UShort", DllCall("Ws2_32\htons", "UShort", 3242, "UShort"), addr, 2)
            NumPut("UInt", 0x0100007F, addr, 4)
            rc := DllCall("Ws2_32\connect", "Ptr", s, "Ptr", addr, "Int", 16, "Int")
            if (rc && DllCall("Ws2_32\WSAGetLastError") != 10035)
                throw Error("VIIPER: 连接失败")
            if (!this.WaitSocket(s, true, A_TickCount + 1000))
                throw Error("VIIPER: 本机服务未启动（127.0.0.1:3242）")
            opt := Buffer(4, 0), len := Buffer(4, 0), NumPut("Int", 4, len)
            if DllCall("Ws2_32\getsockopt", "Ptr", s, "Int", 0xFFFF, "Int", 0x1007, "Ptr", opt, "Ptr", len)
                throw Error("VIIPER: 读取连接状态失败")
            if NumGet(opt, 0, "Int")
                throw Error("VIIPER: 连接被拒绝")
            NumPut("UInt", 0, flag)
            DllCall("Ws2_32\ioctlsocket", "Ptr", s, "UInt", 0x8004667E, "Ptr", flag)
            NumPut("Int", 1500, opt)
            for option in [0x1005, 0x1006]
                DllCall("Ws2_32\setsockopt", "Ptr", s, "Int", 0xFFFF, "Int", option, "Ptr", opt, "Int", 4)
            NumPut("Int", 1, opt)
            DllCall("Ws2_32\setsockopt", "Ptr", s, "Int", 6, "Int", 1, "Ptr", opt, "Int", 4)
            return s
        } catch as err {
            DllCall("Ws2_32\closesocket", "Ptr", s)
            ; Worker 仅请求主进程提示；来源选择与下载都在主进程执行。
            if (requestDownload)
                try RmtRequestInternalDownload("viiper")
            throw Error(err.Message "`n请安装 usbip-win2，并运行 viiper server；参见 Plugins\VIIPER\README.md。")
        }
    }

    ; 驱动挂载可能等待数秒；短轮询期间处理 AHK 消息，避免丢失界面引擎的就绪通知。
    static WaitSocket(s, writable, deadline) {
        fd := Buffer(A_PtrSize * 2, 0), tv := Buffer(8, 0)
        loop {
            remaining := deadline - A_TickCount
            if (remaining <= 0)
                return false
            NumPut("UInt", 1, fd), NumPut("Ptr", s, fd, A_PtrSize)
            NumPut("Int", 0, tv), NumPut("Int", Min(20, remaining) * 1000, tv, 4)
            ready := DllCall("Ws2_32\select", "Int", 0, "Ptr", writable ? 0 : fd,
                "Ptr", writable ? fd : 0, "Ptr", 0, "Ptr", tv, "Int")
            ; 即使套接字持续就绪，也要放行排队的窗口通知和定时器。
            Sleep(-1)
            if (ready == -1)
                return false
            if (ready == 1)
                return true
        }
    }

    static Write(s, data) {
        pos := 0
        while (pos < data.Size) {
            n := DllCall("Ws2_32\send", "Ptr", s, "Ptr", data.Ptr + pos, "Int", data.Size - pos, "Int", 0, "Int")
            if (n <= 0)
                throw Error("VIIPER: 发送失败，请检查本机服务并重新运行宏")
            pos += n
        }
    }

    static Text(s, command) {
        data := Buffer(StrPut(command, "UTF-8"), 0)
        StrPut(command, data, "UTF-8")
        this.Write(s, data)
    }

    static Request(command, requestDownload := true) {
        s := this.Connect(requestDownload)
        try {
            ; add 会同步等待 USBIP 挂载，首次枚举可能超过普通输入的超时。
            timeout := Buffer(4, 0)
            NumPut("UInt", InStr(command, "/add ") ? 15000 : 1500, timeout)
            DllCall("Ws2_32\setsockopt", "Ptr", s, "Int", 0xFFFF, "Int", 0x1006, "Ptr", timeout, "Int", 4)
            this.Text(s, command)
            data := Buffer(65536, 0), pos := 0
            deadline := A_TickCount + NumGet(timeout, 0, "UInt")
            ; 按字节收取管理应答，避免吞掉分隔符之后的数据。
            loop 65535 {
                if (!this.WaitSocket(s, false, deadline))
                    throw Error("VIIPER: 服务未返回有效应答")
                n := DllCall("Ws2_32\recv", "Ptr", s, "Ptr", data.Ptr + pos, "Int", 1, "Int", 0, "Int")
                if (n < 0 || (n == 0 && pos == 0))
                    throw Error("VIIPER: 服务未返回有效应答")
                ; 官方服务的请求以 NUL 结尾，应答是 JSON + LF 后关闭连接。
                ; 同时接受 NUL/EOF，兼容旧测试服务和不同版本。
                if (n == 0 || NumGet(data, pos, "UChar") == 0 || NumGet(data, pos, "UChar") == 10) {
                    reply := JSON.parse(StrGet(data, pos, "UTF-8"))
                    if (reply.Has("status"))
                        throw Error("VIIPER: " (reply.Has("detail") ? reply["detail"] : reply["status"]))
                    return reply
                }
                pos += 1
            }
            throw Error("VIIPER: 应答过长")
        } finally DllCall("Ws2_32\closesocket", "Ptr", s)
    }

    static Stream(kind) {
        if this.Forward
            throw Error("VIIPER: Worker cannot mount devices")
        previous := A_IsCritical
        Critical("On")
        try return this._Stream(kind)
        finally Critical(previous)
    }

    static _Stream(kind) {
        if this.Streams.Has(kind)
            return this.Streams[kind]
        if (kind == "keyboard" && this.KeyboardFailure != "")
            throw Error(this.KeyboardFailure)
        try {
            if (!this.Bus)
                this.Bus := this.Request("bus/create")["busId"]
            if (kind == "mouse" && IsSet(KeyboardSlotManager) && !KeyboardSlotManager.Instance().ListenMouse())
                throw Error("VIIPER: RegisterRawInputDevices failed")
            before := ViiperInputSource.Devices(kind)
            dev := this.Request('bus/' this.Bus '/add {"type":"' kind '"}')
            s := this.Connect()
            this.Text(s, "bus/" this.Bus "/" dev["devId"])
            ; 首次创建要留出 Windows 枚举虚拟 USB 设备的时间。
            Sleep(1000)
            loop 21 {
                for devHandle in ViiperInputSource.Devices(kind) {
                    if before.Has(devHandle)
                        continue
                    if (kind == "keyboard")
                        this.DeviceMarker := "dev" devHandle
                    else
                        this.MouseMarker := "dev" devHandle
                    this.Streams[kind] := s
                    return s
                }
                if (A_Index < 21)
                    Sleep(100)
            }
            if (kind == "mouse")
                throw Error("VIIPER: mouse not ready")
            this.KeyboardFailure := GetLang("VIIPER 键盘未就绪。若已安装 Interception 且多次挂载设备，请重启电脑后重试。")
            throw Error(this.KeyboardFailure)
        } catch as err {
            ; 补挂一种设备失败时不拆除另一种正在使用的设备。
            if IsSet(s)
                DllCall("Ws2_32\closesocket", "Ptr", s)
            if !this.Streams.Count
                this.Close()
            throw err
        }
    }

    static SendReport(kind, data) {
        try {
            s := this.Stream(kind)
            pending := Buffer(4, 0)
            if DllCall("Ws2_32\ioctlsocket", "Ptr", s, "UInt", 0x4004667F, "Ptr", pending)
                throw Error("VIIPER: 读取设备连接状态失败")
            count := NumGet(pending, 0, "UInt")
            if (count) {
                feedback := Buffer(Min(count, 65536), 0)
                n := DllCall("Ws2_32\recv", "Ptr", s, "Ptr", feedback, "Int", feedback.Size, "Int", 0, "Int")
                ; 正常键盘回传仅有 LED 位（0..31）；鼠标无反馈。
                if (n <= 0 || kind != "keyboard")
                    throw Error("VIIPER: 设备流不可用，请重新运行宏")
                loop n {
                    if (NumGet(feedback, A_Index - 1, "UChar") > 31)
                        throw Error("VIIPER: 设备流握手失败，请重新运行宏")
                }
            }
            this.Write(s, data)
        } catch as err {
            this.Close()
            throw err
        }
    }

    static Close(*) {
        for kind, s in this.Streams {
            try this.Write(s, Buffer(kind == "keyboard" ? 2 : 9, 0))
            DllCall("Ws2_32\closesocket", "Ptr", s)
        }
        this.Owners.Clear()
        for usage in this.Keys
            ViiperInputSource.Retire(usage)
        ViiperInputSource.Retire(this.DeviceMarker)
        ViiperInputSource.Retire(this.MouseMarker)
        loop 5 {
            if (this.Buttons & (1 << (A_Index - 1)))
                ViiperInputSource.Retire(-(1 << (A_Index - 1)))
        }
        this.DeviceMarker := 0, this.MouseMarker := 0
        this.Streams.Clear(), this.Keys.Clear(), this.Buttons := 0
        bus := this.Bus, this.Bus := 0
        if (bus)
            try this.Request("bus/remove " bus)
    }

    static Usage(key) {
        ; 扫描码映射保留主键盘/小键盘及左右修饰键的区别。
        static scan := Map(
            0x01,0x29, 0x0C,0x2D, 0x0D,0x2E, 0x0E,0x2A, 0x0F,0x2B,
            0x1A,0x2F, 0x1B,0x30, 0x1C,0x28, 0x1D,0xE0, 0x27,0x33,
            0x28,0x34, 0x29,0x35, 0x2A,0xE1, 0x2B,0x31, 0x33,0x36,
            0x34,0x37, 0x35,0x38, 0x36,0xE5, 0x37,0x55, 0x38,0xE2,
            0x39,0x2C, 0x3A,0x39, 0x45,0x53, 0x46,0x47, 0x47,0x5F,
            0x48,0x60, 0x49,0x61, 0x4A,0x56, 0x4B,0x5C, 0x4C,0x5D,
            0x4D,0x5E, 0x4E,0x57, 0x4F,0x59, 0x50,0x5A, 0x51,0x5B,
            0x52,0x62, 0x53,0x63, 0x56,0x64, 0x57,0x44, 0x58,0x45,
            0x136,0xE5, 0x11C,0x58, 0x11D,0xE4, 0x135,0x54, 0x137,0x46, 0x138,0xE6,
            0x145,0x53, 0x147,0x4A, 0x148,0x52, 0x149,0x4B, 0x14B,0x50,
            0x14D,0x4F, 0x14F,0x4D, 0x150,0x51, 0x151,0x4E, 0x152,0x49,
            0x153,0x4C, 0x15B,0xE3, 0x15C,0xE7, 0x15D,0x65)
        vk := GetKeyVK(key), sc := GetKeySC(key)
        if (vk == 0x13)
            return 0x48
        ; 消费者页按键并非标准键盘页；由调用者明确回退到 AHK。
        if (vk >= 0xA6 && vk <= 0xB7)
            return 0
        if scan.Has(sc)
            return scan[sc]
        if (sc >= 2 && sc <= 11)
            return 0x1E + sc - 2
        if (sc >= 0x3B && sc <= 0x44)
            return 0x3A + sc - 0x3B
        if (vk >= 0x7C && vk <= 0x87)
            return 0x68 + vk - 0x7C
        static letters := Map(0x10,"Q",0x11,"W",0x12,"E",0x13,"R",0x14,"T",0x15,"Y",0x16,"U",0x17,"I",0x18,"O",0x19,"P",0x1E,"A",0x1F,"S",0x20,"D",0x21,"F",0x22,"G",0x23,"H",0x24,"J",0x25,"K",0x26,"L",0x2C,"Z",0x2D,"X",0x2E,"C",0x2F,"V",0x30,"B",0x31,"N",0x32,"M")
        return letters.Has(sc) ? Ord(letters[sc]) - Ord("A") + 4 : 0
    }

    static Owner(tableID, itemID) => tableID ":" RegExReplace(itemID, "_hook$")

    ; 一份 HID 状态由多个宏持有。首次按下和最后一次松开才改变设备报告。
    static Key(key, down, owner := "") {
        code := ViiperInputSource.MouseCode(key)
        if (code <= -32) {
            static wheels := Map(-32,[1,0],-33,[-1,0],-34,[0,-1],-35,[0,1])
            return !down || this.Mouse(0, 0, wheels[code][1], wheels[code][2])
        }
        if !code
            code := this.Usage(key)
        if !code
            return false
        if this.Forward
            return this.Forward.Call(owner == "" ? "click" : "key", key, down)
        previous := A_IsCritical
        Critical("On")
        try {
            if down {
                this.Stream(code < 0 ? "mouse" : "keyboard")
                if this.Owners.Has(code) {
                    this.Owners[code][owner] := key
                    return true
                }
                this.Owners[code] := Map(owner, key)
            } else {
                if !this.Owners.Has(code) || !this.Owners[code].Has(owner)
                    return true
                this.Owners[code].Delete(owner)
                if this.Owners[code].Count
                    return true
                this.Owners.Delete(code)
            }
            if (code < 0) {
                if !down
                    ViiperInputSource.Retire(code)
                mask := -code
                this.Buttons := down ? this.Buttons | mask : this.Buttons & ~mask
                return this.Mouse()
            }
            if down
                this.Keys[code] := true
            else {
                this.Keys.Delete(code)
                ViiperInputSource.Retire(code)
            }
            this.KeyboardReport()
            return true
        } finally Critical(previous)
    }

    static ReleaseOwner(owner := unset) {
        previous := A_IsCritical
        Critical("On")
        try {
            for code, holders in this.Owners.Clone() {
                if IsSet(owner) {
                    if holders.Has(owner)
                        this.Key(holders[owner], false, owner)
                } else {
                    for id, key in holders.Clone()
                        this.Key(key, false, id)
                }
            }
        } finally Critical(previous)
    }

    static KeyboardReport() {
        mods := 0, codes := []
        for u in this.Keys {
            if (u >= 0xE0 && u <= 0xE7)
                mods |= 1 << (u - 0xE0)
            else
                codes.Push(u)
        }
        data := Buffer(2 + codes.Length, 0)
        NumPut("UChar", mods, "UChar", codes.Length, data)
        for i, u in codes
            NumPut("UChar", u, data, i + 1)
        this.SendReport("keyboard", data)
    }

    static Mouse(x := 0, y := 0, wheel := 0, pan := 0) {
        if this.Forward
            return this.Forward.Call("mouse", x, y, wheel, pan)
        previous := A_IsCritical
        Critical("On")
        try {
            this.Stream("mouse")
            data := Buffer(9, 0)
            NumPut("UChar", this.Buttons, "Short", x, "Short", y, "Short", wheel, "Short", pan, data)
            if wheel
                ViiperInputSource.Retire(wheel > 0 ? -32 : -33)
            if pan
                ViiperInputSource.Retire(pan > 0 ? -35 : -34)
            this.SendReport("mouse", data)
            return true
        } finally Critical(previous)
    }

    static Move(x, y, speed := 90, item := "") {
        if (item && item.Killed)
            return false
        ahkSpeed := UiSpeedToAhkSpeed(speed)
        minX := Max(1, Round(A_ScreenWidth / 2048))
        minY := Max(1, Round(A_ScreenHeight / 2048))
        ; 保留虚拟 HID 的原始相对位移总量，单个报告的轴为有符号 16 位。
        while (x != 0 || y != 0) {
            if (item && item.Killed)
                return false
            stepX := MouseMoveAxisStep(x, ahkSpeed, minX, 32767)
            stepY := MouseMoveAxisStep(y, ahkSpeed, minY, 32767)
            this.Mouse(stepX, stepY)
            x -= stepX
            y -= stepY
            if (ahkSpeed != 0)
                Sleep(A_MouseDelay)
        }
        return !item || !item.Killed
    }
}

SendViiperKey(key, state, tableItem, index) {
    item := GetItemByIndex(tableItem, index)
    owner := item ? ViiperInput.Owner(tableItem.ID, item.ID) : "local"
    if !ViiperInput.Key(key, state, owner)
        return SendNormalKey(key, state, tableItem, index)
    bucket := GetHoldBucket(tableItem, index)
    if state
        TrackDown(bucket, key, "VIIPER", tableItem, index)
    else
        TrackUp(bucket, key, tableItem, index)
}

; 旧配置的 Xbox / DS4 / PS5 保留兼容，ViGEm 的 PS5 旧选项实际输出 DS4。
RmtJoyOutputLabel(value) {
    switch value {
        case "Xbox": return "ViGEm-Xbox"
        case "DS4", "PS5": return "ViGEm-DS4"
    }
    return value
}

RmtJoyOutputIsPS(value := "") {
    value := RmtJoyOutputLabel(value == "" ? MainSoftData.JoyType : value)
    return InStr(value, "-DS4") || InStr(value, "-PS5")
}

RmtJoyOutputOptions() {
    options := []
    if (RmtViiperSetup.IsInstalled())
        options.Push("VIIPER-Xbox", "VIIPER-DS4", "VIIPER-PS5")
    if (IsViGEmInstalled())
        options.Push("ViGEm-Xbox", "ViGEm-DS4")
    return options
}

; 保留仍可用的选择；首次配置或原驱动不可用时，默认使用已装驱动的 Xbox。
RmtJoyOutputSelection(value, options := unset) {
    if (!IsSet(options))
        options := RmtJoyOutputOptions()
    selected := RmtJoyOutputLabel(value)
    for option in options
        if (option == selected)
            return selected
    return options.Length ? options[1] : selected
}

RmtJoyOutputReady() {
    selected := RmtJoyOutputLabel(MainSoftData.JoyType)
    for option in RmtJoyOutputOptions()
        if (option == selected)
            return true
    return false
}

RmtJoyDriverHelp() {
    return GetLang("请在“扩展 → 驱动”页下载并安装 ViGEm 或 VIIPER，即可使用手柄功能。")
}

; 手柄使用独立总线，切换输出或退出时只移除自己的设备，不干扰 VIIPER 键鼠。
class ViiperGamepad {
    static XInputSlot := -1
    static Bus := 0
    static Socket := -1
    static Kind := ""
    static Report := Buffer(0)
    static ExitBound := false

    static Ensure(selection) {
        static kinds := Map("VIIPER-Xbox", "xbox360", "VIIPER-DS4", "dualshock4", "VIIPER-PS5", "dualsense")
        kind := kinds[selection]
        if (this.Socket != -1 && this.Kind == kind)
            return
        this.Close()
        if (!this.ExitBound) {
            OnExit((*) => this.Close())
            this.ExitBound := true
        }
        occupied := Map()
        if (kind == "xbox360") {
            XInput_Init()
            loop 4
                if IsObject(XInput_GetState(A_Index - 1))
                    occupied[A_Index - 1] := true
        }
        try {
            this.Bus := ViiperInput.Request("bus/create")["busId"]
            dev := ViiperInput.Request('bus/' this.Bus '/add {"type":"' kind '"}')
            this.Kind := kind
            this.Report := Buffer(kind == "xbox360" ? 20 : kind == "dualshock4" ? 31 : 33, 0)
            if (kind != "xbox360")
                NumPut("Short", -8192, this.Report, this.Report.Size - 2)
            this.Socket := ViiperInput.Connect()
            ViiperInput.Text(this.Socket, "bus/" this.Bus "/" dev["devId"])
            this.Send()
            if (kind == "xbox360") {
                deadline := A_TickCount + 5000, ready := false
                while (!ready && A_TickCount < deadline) {
                    loop 4 {
                        slot := A_Index - 1
                        if (!occupied.Has(slot) && IsObject(XInput_GetState(slot))) {
                            this.XInputSlot := slot
                            ready := true
                            break
                        }
                    }
                    if (!ready)
                        Sleep(20)
                }
                if (!ready)
                    throw Error("VIIPER: Xbox 手柄未就绪，请检查 USBIP 驱动与 XInput 插槽。")
            } else
                Sleep(1000)
            this.Send()
        } catch as err {
            this.Close()
            throw err
        }
    }

    static SetState(type, key, value) {
        this.Ensure(MainSoftData.JoyType)
        xbox := this.Kind == "xbox360", ds4 := this.Kind == "dualshock4"
        static xbButtons := Map("A",0x1000,"B",0x2000,"X",0x4000,"Y",0x8000,"LB",0x100,"RB",0x200,
            "LS",0x40,"RS",0x80,"Back",0x20,"Start",0x10,"Guide",0x400,"Xbox",0x400)
        static psButtons := Map("Cross",0x20,"Circle",0x40,"Square",0x10,"Triangle",0x80,"L1",0x100,"R1",0x200,
            "LS",0x4000,"RS",0x8000,"Share",0x1000,"Options",0x2000)
        static directions := Map("None",0,"Up",1,"Down",2,"Left",4,"Right",8,"UpRight",9,"DownRight",10,"DownLeft",6,"UpLeft",5)
        offset := xbox ? 0 : 4
        sizeType := ds4 ? "UShort" : "UInt"
        buttons := NumGet(this.Report, offset, sizeType)
        if (type == "Btn") {
            if (xbox)
                mask := xbButtons[key]
            else if (key == "Ps")
                mask := ds4 ? 1 : 0x10000
            else if (key == "TouchPad")
                mask := ds4 ? 2 : 0x20000
            else
                mask := psButtons[key]
            buttons := value ? buttons | mask : buttons & ~mask
            NumPut(sizeType, buttons, this.Report, offset)
        } else if (type == "Dpad") {
            if (xbox)
                NumPut("UInt", (buttons & ~15) | directions[key], this.Report)
            else
                NumPut("UChar", directions[key], this.Report, ds4 ? 6 : 8)
        } else if (type == "Axis") {
            if (key == "LT" || key == "RT") {
                trigger := Round(Max(0, Min(255, value)))
                NumPut("UChar", trigger, this.Report, (xbox ? 4 : ds4 ? 7 : 9) + (key == "RT"))
                if (!xbox) {
                    mask := key == "LT" ? 0x400 : 0x800
                    NumPut(sizeType, trigger ? buttons | mask : buttons & ~mask, this.Report, offset)
                }
            } else {
                static axes := Map("LX",0,"LY",1,"RX",2,"RY",3)
                position := Max(0, Min(100, value))
                axis := xbox ? Min(32767, Round(position * 655.36 - 32768)) : Min(127, Round(position * 2.56 - 128))
                NumPut(xbox ? "Short" : "Char", axis, this.Report, xbox ? 6 + axes[key] * 2 : axes[key])
            }
        } else
            throw ValueError("VIIPER: 未知手柄输出类型", , type)
        try this.Send()
        catch as err {
            this.Close()
            throw err
        }
    }

    static Send() {
        ; 震动与灯光是合法反馈，持续排空，避免服务发送缓冲积压。
        pending := Buffer(4, 0)
        if DllCall("Ws2_32\ioctlsocket", "Ptr", this.Socket, "UInt", 0x4004667F, "Ptr", pending)
            throw Error("VIIPER: 读取手柄连接状态失败")
        count := NumGet(pending, 0, "UInt")
        readable := Buffer(A_PtrSize * 2, 0), timeout := Buffer(8, 0)
        NumPut("UInt", 1, readable), NumPut("Ptr", this.Socket, readable, A_PtrSize)
        if (!count && DllCall("Ws2_32\select", "Int", 0, "Ptr", readable, "Ptr", 0, "Ptr", 0, "Ptr", timeout, "Int") == 1)
            throw Error("VIIPER: 手柄设备流已断开")
        if (count) {
            feedback := Buffer(Min(count, 65536), 0)
            if (DllCall("Ws2_32\recv", "Ptr", this.Socket, "Ptr", feedback, "Int", feedback.Size, "Int", 0, "Int") <= 0)
                throw Error("VIIPER: 手柄设备流已断开")
        }
        ViiperInput.Write(this.Socket, this.Report)
    }

    static Close(*) {
        this.XInputSlot := -1
        if (this.Socket != -1) {
            ; 中性报告保留 PS 手柄的静止重力，所有按键、扳机与摇杆清零。
            neutral := Buffer(this.Report.Size, 0)
            if (this.Kind != "xbox360")
                NumPut("Short", -8192, neutral, neutral.Size - 2)
            try {
                ViiperInput.Write(this.Socket, neutral)
                ; 先关闭发送方向并读完反馈，避免 Windows 因未读反馈发送 RST，丢掉最后的松开报告。
                DllCall("Ws2_32\shutdown", "Ptr", this.Socket, "Int", 1)
                timeout := Buffer(4, 0), feedback := Buffer(1024, 0)
                NumPut("UInt", 100, timeout)
                DllCall("Ws2_32\setsockopt", "Ptr", this.Socket, "Int", 0xFFFF, "Int", 0x1006, "Ptr", timeout, "Int", 4)
                deadline := A_TickCount + 200
                while (A_TickCount < deadline && DllCall("Ws2_32\recv", "Ptr", this.Socket, "Ptr", feedback, "Int", feedback.Size, "Int", 0, "Int") > 0) {
                }
            }
            DllCall("Ws2_32\closesocket", "Ptr", this.Socket)
        }
        bus := this.Bus
        this.Socket := -1, this.Bus := 0, this.Kind := "", this.Report := Buffer(0)
        if (bus)
            try ViiperInput.Request("bus/remove " bus)
    }
}
