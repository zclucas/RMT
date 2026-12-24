#Include ..\..\Main\Shared\Paths.ahk
class AutoHotInterception {
	_contextManagers := Map()
	_sendContext := 0
	_sendModule := 0

	__New() {
		bitness := A_PtrSize == 8 ? "x64" : "x86"
		baseDir := IsSet(AHIDllDir) ? AHIDllDir : RmtPaths.Join(A_LineFile, "..")

		interceptionDllName := "interception.dll"
		interceptionDllFile := RmtPaths.Join(baseDir, bitness "\" interceptionDllName)
		this._interceptionDllFile := interceptionDllFile

		if (!FileExist(interceptionDllFile)) {
			throw Error("Unable to find " interceptionDllFile "`n`nExpected path:`n" interceptionDllFile "`n`nPlease ensure the file exists.")
		}

		hModule := DllCall("LoadLibrary", "Str", interceptionDllFile, "Ptr")
		if (hModule == 0) {
			this_bitness := A_PtrSize == 8 ? "64-bit" : "32-bit"
			other_bitness := A_PtrSize == 4 ? "64-bit" : "32-bit"
			throw Error("Bitness of " interceptionDllName " does not match bitness of AHK.`nAHK is " this_bitness ", but " interceptionDllName " is " other_bitness ".")
		}
		DllCall("FreeLibrary", "Ptr", hModule)

		ahiDllName := "AutoHotInterception.dll"
		ahiDllFile := RmtPaths.Join(baseDir, ahiDllName)

		if (!FileExist(ahiDllFile)) {
			throw Error("Unable to find " ahiDllFile "`n`nExpected path:`n" ahiDllFile "`n`nPlease ensure the file exists.")
		}

		hintMessage := "Try right-clicking " ahiDllFile ", select Properties, and if there is an 'Unblock' checkbox, tick it."

		asm := CLR_LoadLibrary(RmtPaths.Assembly(ahiDllFile, bitness "\" interceptionDllName))
		try {
			this.Instance := asm.CreateInstance("AutoHotInterception.Manager")
		}
		catch {
			throw Error(ahiDllName " failed to load`n`n" hintMessage)
		}
		if (this.Instance.OkCheck() != "OK") {
			throw Error(ahiDllName " loaded but check failed!`n`n" hintMessage)
		}
	}

	__Delete() {
		if (this._sendContext)
			DllCall(this._interceptionDllFile "\interception_destroy_context", "Ptr", this._sendContext, "CDecl")
		if (this._sendModule)
			DllCall("FreeLibrary", "Ptr", this._sendModule)
	}

	GetInstance() {
		return this.Instance
	}

	; --------------- Input Synthesis ----------------
	static SendTag := 0xFFC3D44D

	SendKeyEvent(id, code, state) {
		; 与随包 ScanCodeHelper.TranslateAhkCode 的双段键、扩展键转换保持一致。
		; 原托管接口不能设置 information，原生发送沿用 AHK v2 的 SendLevel 0。
		static extended := Map(0x11D,1, 0x135,1, 0x138,1, 0x15B,1, 0x15C,1, 0x15D,1)
		static wrapped := Map(0x137,1, 0x147,1, 0x148,1, 0x149,1, 0x14B,1,
			0x14D,1, 0x14F,1, 0x150,1, 0x151,1, 0x152,1, 0x153,1)
		if (id < 1 || id > 10 || code <= 0 || !this._EnsureSendContext())
			throw Error("AHI: invalid keyboard or context")
		flags := state ? 0 : 1
		sc := code & 0xFF
		if (code == 0x45) {
			flags |= 4
			codes := [0x1D, sc]
		} else if wrapped.Has(code) {
			flags |= 2
			codes := state ? [0x2A, sc] : [sc, 0x2A]
		} else {
			if extended.Has(code)
				flags |= 2
			else if (code > 0xFF && code != 0x11C && code != 0x136 && code != 0x145)
				throw Error("AHI: unsupported scan code " code)
			codes := [sc]
		}
		strokes := Buffer(8 * codes.Length)
		for i, scan in codes
			NumPut("UShort", scan, "UShort", flags, "UInt", AutoHotInterception.SendTag, strokes, 8 * (i - 1))
		if (DllCall(this._interceptionDllFile "\interception_send", "Ptr", this._sendContext,
			"Int", id, "Ptr", strokes, "UInt", codes.Length, "CDecl Int") != codes.Length)
			throw Error("AHI: interception_send failed")
	}

	DeviceHandle(id) {
		if !this._EnsureSendContext()
			return ""
		buf := Buffer(4096, 0)
		n := DllCall(this._interceptionDllFile "\interception_get_hardware_id", "Ptr", this._sendContext,
			"Int", id, "Ptr", buf, "UInt", buf.Size, "CDecl UInt")
		return n ? StrGet(buf, Min(n, buf.Size) // 2, "UTF-16") : ""
	}

	SendMouseButtonEvent(id, btn, state, x := 0, y := 0, flags := 0) {
		if (btn < 0 || btn > 6)
			throw ValueError("AHI: invalid mouse button")
		if (btn >= 5)
			return this._SendMouse(id, btn == 5 ? 0x400 : 0x800, state * 120, x, y, flags)
		return this._SendMouse(id, (state ? 1 : 2) << (btn * 2), 0, x, y, flags)
	}

	_SendMouse(id, buttons := 0, wheel := 0, x := 0, y := 0, flags := 0) {
		if (id < 11 || id > 20 || !this._EnsureSendContext())
			throw Error("AHI: invalid mouse or context")
		stroke := Buffer(20, 0)
		NumPut("UShort", buttons, "UShort", flags, "Short", wheel, stroke)
		NumPut("Int", x, "Int", y, "UInt", AutoHotInterception.SendTag, stroke, 8)
		if (DllCall(this._interceptionDllFile "\interception_send", "Ptr", this._sendContext,
			"Int", id, "Ptr", stroke, "UInt", 1, "CDecl Int") != 1)
			throw Error("AHI: interception_send failed")
		return true
	}

	SendMouseButtonEventAbsolute(id, btn, state, x, y) {
		return this.SendMouseButtonEvent(id, btn, state, x, y, 1)
	}

	SendMouseMove(id, x, y) {
		return this.SendMouseMoveRelative(id, x, y)
	}

	SendMouseMoveRelative(id, x, y) {
		return this._SendMouse(id, 0, 0, x, y)
	}

	SendMouseMoveAbsolute(id, x, y) {
		return this._SendMouse(id, 0, 0, x, y, 1)
	}

	_EnsureSendContext() {
		lib := this._interceptionDllFile
		if (!this._sendContext) {
			if (!this._sendModule)
				this._sendModule := DllCall("LoadLibraryW", "Str", lib, "Ptr")
			if (!this._sendModule)
				return false
			this._sendContext := DllCall(lib "\interception_create_context", "CDecl Ptr")
			if (!this._sendContext)
				return false
		}
		return true
	}

	SendMouseMoveVirtualDesktop(id, x, y) {
		return this._SendMouse(id, 0, 0, x, y, 0x3)
	}

	SetState(state) {
		this.Instance.SetState(state)
	}

	MoveCursor(x, y, cm := "Screen", mouseId := -1) {
		if (mouseId == -1)
			mouseId := 11 ; Use 1st found mouse
		oldMode := A_CoordModeMouse
		CoordMode("Mouse", cm)
		Loop {
			MouseGetPos(&cx, &cy)
			dx := this.GetDirection(cx, x)
			dy := this.GetDirection(cy, y)
			if (dx == 0 && dy == 0)
				break
			this.SendMouseMove(mouseId, dx, dy)
		}
		CoordMode("Mouse", oldMode)
	}

	GetDirection(cp, dp) {
		d := dp - cp
		if (d > 0)
			return 1
		if (d < 0)
			return -1
		return 0
	}

	; --------------- Querying ------------------------
	GetDeviceId(IsMouse, VID, PID, instance := 1) {
		static devType := Map(0, "Keyboard", 1, "Mouse")
		dev := this.Instance.GetDeviceId(IsMouse, VID, PID, instance)
		if (dev == 0) {
			RmtDialog.Info("Could not get " devType[isMouse] " with VID " VID ", PID " PID ", Instance " instance)
			ExitApp
		}
		return dev
	}

	GetDeviceIdFromHandle(isMouse, handle, instance := 1) {
		static devType := Map(0, "Keyboard", 1, "Mouse")
		dev := this.Instance.GetDeviceIdFromHandle(isMouse, handle, instance)
		if (dev == 0) {
			RmtDialog.Info("Could not get " devType[isMouse] " with Handle " handle ", Instance " instance)
			ExitApp
		}
		return dev
	}

	GetKeyboardId(VID, PID, instance := 1) {
		return this.GetDeviceId(false, VID, PID, instance)
	}

	GetMouseId(VID, PID, instance := 1) {
		return this.GetDeviceId(true, VID, PID, instance)
	}

	GetKeyboardIdFromHandle(handle, instance := 1) {
		return this.GetDeviceIdFromHandle(false, handle, instance)
	}

	GetMouseIdFromHandle(handle, instance := 1) {
		return this.GetDeviceIdFromHandle(true, handle, instance)
	}

	GetDeviceList() {
		DeviceList := Map()
		arr := this.Instance.GetDeviceList()
		for v in arr {
			DeviceList[v.id] := { ID: v.id, VID: v.vid, PID: v.pid, IsMouse: v.IsMouse, Handle: v.Handle }
		}
		return DeviceList
	}

	; ---------------------- Subscription Mode ----------------------
	SubscribeKey(id, code, block, callback, concurrent := false) {
		this.Instance.SubscribeKey(id, code, block, callback, concurrent)
	}

	UnsubscribeKey(id, code) {
		this.Instance.UnsubscribeKey(id, code)
	}

	SubscribeKeyboard(id, block, callback, concurrent := false) {
		this.Instance.SubscribeKeyboard(id, block, callback, concurrent)
	}

	UnsubscribeKeyboard(id) {
		this.Instance.UnsubscribeKeyboard(id)
	}

	SubscribeMouseButton(id, btn, block, callback, concurrent := false) {
		this.Instance.SubscribeMouseButton(id, btn, block, callback, concurrent)
	}

	UnsubscribeMouseButton(id, btn) {
		this.Instance.UnsubscribeMouseButton(id, btn)
	}

	SubscribeMouseButtons(id, block, callback, concurrent := false) {
		this.Instance.SubscribeMouseButtons(id, block, callback, concurrent)
	}

	UnsubscribeMouseButtons(id) {
		this.Instance.UnsubscribeMouseButtons(id)
	}

	SubscribeMouseMove(id, block, callback, concurrent := false) {
		this.Instance.SubscribeMouseMove(id, block, callback, concurrent)
	}

	UnsubscribeMouseMove(id) {
		this.Instance.UnsubscribeMouseMove(id)
	}

	SubscribeMouseMoveRelative(id, block, callback, concurrent := false) {
		this.Instance.SubscribeMouseMoveRelative(id, block, callback, concurrent)
	}

	UnsubscribeMouseMoveRelative(id) {
		this.Instance.UnsubscribeMouseMoveRelative(id)
	}

	SubscribeMouseMoveAbsolute(id, block, callback, concurrent := false) {
		this.Instance.SubscribeMouseMoveAbsolute(id, block, callback, concurrent)
	}

	UnsubscribeMouseMoveAbsolute(id) {
		this.Instance.UnsubscribeMouseMoveAbsolute(id)
	}

	; ------------- Context Mode ----------------
	CreateContextManager(id) {
		if (this._contextManagers.Has(id)) {
			Msgbox("ID " id " already has a Context Manager")
			ExitApp
		}
		cm := AutoHotInterception.ContextManager(this, id)
		this._contextManagers[id] := cm
		return cm
	}

	RemoveContextManager(id) {
		if (!this._contextManagers.Has(id)) {
			Msgbox("ID " id " does not have a Context Manager")
			ExitApp
		}
		this._contextManagers[id].Remove()
		this._contextManagers.Delete(id)
	}

	class ContextManager {
		IsActive := 0
		__New(parent, id) {
			this.parent := parent
			this.id := id
			result := this.parent.Instance.SetContextCallback(id, this.OnContextCallback.Bind(this))
		}

		OnContextCallback(state) {
			Sleep 0
			this.IsActive := state
		}

		Remove() {
			this.parent.Instance.RemoveContextCallback(this.id)
		}
	}
}
