#Requires AutoHotkey v2.0

class ShmMapAccess {
    ; 类型、长度和内容取自同一次读取。缓冲区不够时重新获取整个值。
    _Read(key, defaultValue := unset) {
        kBuf := ShmVariableMap._ToUtf8(String(key))
        buf := Buffer(128)
        size := 0
        loop {
            kind := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Read", "Ptr", kBuf, "Ptr", buf,
                "UPtr", buf.Size, "UPtr*", &size, "Cdecl Int")
            switch kind {
                case 1: return NumGet(buf, 0, "Int64")
                case 2: return NumGet(buf, 0, "Double")
                case 3: return StrGet(buf, "UTF-8")
                case 4:
                    buf.Size := size
                    return buf
                case -4:
                    if (IsSet(defaultValue))
                        return defaultValue
                    throw UnsetError("键不存在: " key)
                case -6: buf := Buffer(size)
                default: throw Error("ShmVar_Read: " kind)
            }
        }
    }
}

/**
 * ShmVariableMap: 基于 Plugins\ShmVar\ShmVar.dll 的纯共享内存全局变量映射
 * 遵循 AHK v2 Map 语法接口：
 *   - map[key] := val
 *   - val := map[key] / map.Get(key, default)
 *   - map.Has(key)
 *   - map.Delete(key)
 *   - map.Clear()
 *   - map.Count
 *   - for k, v in map
 */
class ShmVariableMap extends ShmMapAccess {
    static DLL_PATH := ""
    static H_DLL := 0
    static ARRAY_PREFIX := Chr(1) "arr:"

    __New(mapName := "RMT_Shared_Variables", initialSize := 16777216) {
        this.mapName := mapName
        this.initialSize := initialSize
        ShmVariableMap._EnsureDll()
        if (!DllCall("GetProcAddress", "Ptr", ShmVariableMap.H_DLL, "AStr", "ShmVar_Commit", "Ptr"))
            throw Error("ShmVar.dll 缺少 ShmVar_Commit")

        nameBuf := Buffer(StrPut(mapName, "UTF-8"))
        StrPut(mapName, nameBuf, "UTF-8")
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Init", "Ptr", nameBuf.Ptr, "UPtr", initialSize, "Cdecl Int")
        if (rc < 0) {
            throw Error("ShmVar_Init 失败，错误码: " rc)
        }
    }

    static _EnsureDll() {
        global AppRootDir, ProjectRootDir
        if (ShmVariableMap.H_DLL)
            return true

        dllName := "ShmVar.dll"
        hModule := DllCall("GetModuleHandleW", "Str", dllName, "Ptr")
        if (hModule) {
            modulePath := Buffer(32768 * 2, 0)
            length := DllCall("GetModuleFileNameW", "Ptr", hModule, "Ptr", modulePath, "UInt", 32768, "UInt")
            if (!length || length >= 32768)
                throw Error("获取 ShmVar.dll 路径失败，LastError: " A_LastError)
            ShmVariableMap.DLL_PATH := StrGet(modulePath, length)
            ShmVariableMap.H_DLL := hModule
            return true
        }

        ; 优先使用入口确定的根目录，并保留独立脚本与 Worker 的路径备援。
        candidates := []
        if (IsSet(AppRootDir) && AppRootDir != "")
            candidates.Push(AppRootDir "\Plugins\ShmVar\" dllName)
        if (IsSet(ProjectRootDir) && ProjectRootDir != "")
            candidates.Push(ProjectRootDir "\Plugins\ShmVar\" dllName)
        candidates.Push(A_ScriptDir "\Plugins\ShmVar\" dllName,
            A_ScriptDir "\..\Plugins\ShmVar\" dllName,
            A_ScriptDir "\..\..\Plugins\ShmVar\" dllName,
            A_WorkingDir "\Plugins\ShmVar\" dllName,
            A_WorkingDir "\..\Plugins\ShmVar\" dllName)
        dllPath := ""
        for p in candidates {
            if FileExist(p) {
                dllPath := p
                break
            }
        }
        if (dllPath == "")
            throw Error("未找到 " dllName "，请确认 Plugins\ShmVar\" dllName " 文件完整")

        ; 規整為標準絕對路徑
        buf := Buffer(65536 * 2, 0)
        n := DllCall("GetFullPathNameW", "Str", dllPath, "UInt", 65536, "Ptr", buf, "Ptr", 0, "UInt")
        dllPath := (n > 0 && n < 65536) ? StrGet(buf, n) : dllPath

        ; 按外掛目錄解析相依性（0x8 = LOAD_WITH_ALTERED_SEARCH_PATH）
        hMod := DllCall("LoadLibraryExW", "Str", dllPath, "Ptr", 0, "UInt", 0x8, "Ptr")
        if (!hMod) {
            hMod := DllCall("LoadLibraryW", "Str", dllPath, "Ptr")
        }
        if (!hMod) {
            throw Error("加载 ShmVar.dll 失败，LastError: " A_LastError " 路径: " dllPath)
        }

        ShmVariableMap.DLL_PATH := dllPath
        ShmVariableMap.H_DLL := hMod
        return true
    }

    static _ToUtf8(str) {
        buf := Buffer(StrPut(str, "UTF-8"))
        StrPut(str, buf, "UTF-8")
        return buf
    }

    __Item[key] {
        get => this.Get(key)
        set => this._Set(key, value)
    }

    Get(key, defaultValue := unset) => this._Read(key, defaultValue?)

    ; ShmVarEntry 在 x86/x64 均为 24 字节。所有指针指向的缓冲区保留到调用返回。
    Commit(names, values, ignoreExisting, expected := 0, deletes := 0) {
        checks := expected ? expected.Count : 0
        ; 单值直接调用原生接口，避免高频累加时构造两条描述符。
        if (!ignoreExisting && names.Length == 1 && names[1] != "" && (!deletes || !deletes.Length)) {
            key := names[1]
            if (!checks) {
                this._Set(key, values[1])
                return true
            }
            before := checks == 1 ? expected.Get(key, 0) : 0
            if (before && before.Length && Type(before[1]) == Type(values[1])) {
                if (before[1] is Integer)
                    return this._NumericCas(key, 1, before[1], values[1])
                if (before[1] is Float) {
                    bits := Buffer(16)
                    NumPut("Double", before[1], "Double", values[1], bits)
                    return this._NumericCas(key, 2, NumGet(bits, 0, "Int64"), NumGet(bits, 8, "Int64"))
                }
            }
        }
        capacity := checks + names.Length + (deletes ? deletes.Length : 0)
        if (!capacity)
            return true
        entries := Buffer(24 * capacity, 0)
        buffers := []
        offset := 0
        if (expected) {
            for key, before in expected
                Pack(key, before*)
        }
        if (deletes) {
            for key in deletes
                Pack(key)
        }
        for i, key in names {
            if (key != "")
                Pack(key, values[i])
        }
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Commit", "Ptr", entries, "UInt", checks,
            "UInt", offset // 24 - checks, "Int", ignoreExisting, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_Commit: " rc)
        return rc == 0

        Pack(name, value := unset) {
            keyBuf := ShmVariableMap._ToUtf8(String(name))
            buffers.Push(keyBuf)
            NumPut("Ptr", keyBuf.Ptr, entries, offset + 16)
            if (IsSet(value)) {
                if (value is Integer)
                    NumPut("UInt", 1, "UInt", 8, "Int64", value, entries, offset)
                else if (value is Float)
                    NumPut("UInt", 2, "UInt", 8, "Double", value, entries, offset)
                else {
                    data := value is Buffer ? value : ShmVariableMap._ToUtf8(String(value))
                    buffers.Push(data)
                    NumPut("UInt", value is Buffer ? 4 : 3, "UInt", data.Size, "Ptr", data.Ptr, entries, offset)
                }
            }
            offset += 24
        }
    }

    _NumericCas(key, kind, expected, desired) {
        keyBuf := ShmVariableMap._ToUtf8(String(key))
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_CompareExchange", "Ptr", keyBuf,
            "UInt", kind, "Int64", expected, "Int64", desired, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_CompareExchange: " rc)
        return rc == 0
    }

    Set(key, value) {
        this._Set(key, value)
        return this
    }

    _Set(key, val) {
        kBuf := ShmVariableMap._ToUtf8(String(key))
        rc := 0

        ; 按实际类型保存，防止数字文本被截断或在比较时丢失前导零。
        if (val is Integer) {
            rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_SetInt", "Ptr", kBuf.Ptr, "Int64", val, "Cdecl Int")
        } else if (val is Float) {
            rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_SetDouble", "Ptr", kBuf.Ptr, "Double", val, "Cdecl Int")
        } else {
            ; 字符串或对象序列化为 UTF-8 字符串
            sVal := String(val)
            vBuf := ShmVariableMap._ToUtf8(sVal)
            rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_SetStr", "Ptr", kBuf.Ptr, "Ptr", vBuf.Ptr, "Cdecl Int")
        }

        if (rc < 0) {
            throw Error("ShmVar_Set 失败，key=" key " 错误码=" rc)
        }
    }

    Has(key) {
        kBuf := ShmVariableMap._ToUtf8(String(key))
        vType := 0
        vSize := 0
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_GetType", "Ptr", kBuf.Ptr, "Int*", &vType, "UPtr*", &vSize, "Cdecl Int")
        if (rc < 0 && rc != -4)
            throw Error("ShmVar_GetType: " rc)
        return rc == 0
    }

    Delete(key) {
        kBuf := ShmVariableMap._ToUtf8(String(key))
        prevVal := ""
        if (this.Has(key)) {
            try prevVal := this.Get(key)
        }
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Delete", "Ptr", kBuf.Ptr, "Cdecl Int")
        if (rc < 0 && rc != -4) { ; -4 is SHMVAR_ERR_NOT_FOUND
            throw Error("ShmVar_Delete 失败，key=" key " 错误码=" rc)
        }
        return prevVal
    }

    Clear() {
        for k in this._Keys() {
            try this.Delete(k)
        }
    }

    Count {
        get => this._Keys().Length
    }

    _Keys() {
        ; ShmVar_GetKeysPtr：DLL 在同一把結構鎖內完成大小計算與填充，
        ; 以內部 static std::string 為緩衝，回傳指標。
        ; AHK 側只需一次 DllCall，無二次調用窗口，保證原子性，且無需自行分配緩衝區。
        pKeys := 0, required := 0
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_GetKeysPtr", "Ptr*", &pKeys, "UPtr*", &required, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_GetKeysPtr 失败，错误码=" rc)
        if (required == 0 || pKeys == 0)
            return []
        keys := [], offset := 0
        prefixLen := StrLen(ShmVariableMap.ARRAY_PREFIX)
        while (offset < required) {
            key := StrGet(pKeys + offset, "UTF-8")
            if (key == "")
                break
            if (SubStr(key, 1, prefixLen) != ShmVariableMap.ARRAY_PREFIX)
                keys.Push(key)
            offset += StrPut(key, "UTF-8")
        }
        return keys
    }

    __Enum(numParams) {
        ; 过滤并收集当前实际存在的键值
        items := []
        for k in this._Keys() {
            if (this.Has(k)) {
                try items.Push([k, this[k]])
            }
        }

        idx := 0
        total := items.Length
        return Enumerator

        Enumerator(&k, &v := unset) {
            if (++idx > total)
                return false
            k := items[idx][1]
            if (numParams > 1)
                v := items[idx][2]
            return true
        }
    }

    Close() {
        if (ShmVariableMap.H_DLL) {
            DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Close", "Cdecl Int")
        }
    }
}

/**
 * ShmArrayMap: 基于 ShmVar.dll 的纯共享内存多维数组映射
 * 与 ShmVariableMap 共享同一命名共享内存区，通过前缀隔离键空间。
 */
class ShmArrayMap extends ShmMapAccess {
    __New(mapName := "RMT_Shared_Variables", initialSize := 16777216) {
        this.mapName := mapName
        this.initialSize := initialSize
        ShmVariableMap._EnsureDll()

        nameBuf := ShmVariableMap._ToUtf8(mapName)
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Init", "Ptr", nameBuf.Ptr, "UPtr", initialSize, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_Init 失败，错误码: " rc)
    }

    _Key(key) => ShmVariableMap.ARRAY_PREFIX String(key)

    __Item[key] {
        get => this.Get(key)
        set => this._Set(key, value)
    }

    Get(key, defaultValue := unset) {
        static missing := {}
        raw := this._Read(this._Key(key), missing)
        if (raw != missing)
            return JSON.parse(raw)[1]
        if (IsSet(defaultValue))
            return defaultValue
        throw UnsetError("键不存在: " key)
    }

    Set(key, value) {
        this._Set(key, value)
        return this
    }

    _Set(key, val) {
        kBuf := ShmVariableMap._ToUtf8(this._Key(key))
        vBuf := ShmVariableMap._ToUtf8(JSON.stringify([val]))
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_SetStr", "Ptr", kBuf.Ptr, "Ptr", vBuf.Ptr, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_SetStr 失败，key=" key " 错误码=" rc)
    }

    Has(key) {
        kBuf := ShmVariableMap._ToUtf8(this._Key(key))
        vType := 0
        vSize := 0
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_GetType", "Ptr", kBuf.Ptr, "Int*", &vType, "UPtr*", &vSize, "Cdecl Int")
        if (rc < 0 && rc != -4)
            throw Error("ShmVar_GetType: " rc)
        return rc == 0
    }

    Delete(key) {
        kBuf := ShmVariableMap._ToUtf8(this._Key(key))
        prevVal := ""
        if (this.Has(key)) {
            try prevVal := this.Get(key)
        }
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_Delete", "Ptr", kBuf.Ptr, "Cdecl Int")
        if (rc < 0 && rc != -4)
            throw Error("ShmVar_Delete 失败，key=" key " 错误码=" rc)
        return prevVal
    }

    Clear() {
        for k in this._Keys() {
            try this.Delete(k)
        }
    }

    Count {
        get => this._Keys().Length
    }

    _Keys() {
        pKeys := 0, required := 0
        rc := DllCall(ShmVariableMap.DLL_PATH "\ShmVar_GetKeysPtr", "Ptr*", &pKeys, "UPtr*", &required, "Cdecl Int")
        if (rc < 0)
            throw Error("ShmVar_GetKeysPtr 失败，错误码=" rc)
        if (required == 0 || pKeys == 0)
            return []
        keys := [], offset := 0
        prefixLen := StrLen(ShmVariableMap.ARRAY_PREFIX)
        while (offset < required) {
            key := StrGet(pKeys + offset, "UTF-8")
            if (key == "")
                break
            if (SubStr(key, 1, prefixLen) == ShmVariableMap.ARRAY_PREFIX)
                keys.Push(SubStr(key, prefixLen + 1))
            offset += StrPut(key, "UTF-8")
        }
        return keys
    }

    __Enum(numParams) {
        items := []
        for k in this._Keys() {
            if (this.Has(k)) {
                try items.Push([k, this[k]])
            }
        }

        idx := 0
        total := items.Length
        return Enumerator

        Enumerator(&k, &v := unset) {
            if (++idx > total)
                return false
            k := items[idx][1]
            if (numParams > 1)
                v := items[idx][2]
            return true
        }
    }
}
