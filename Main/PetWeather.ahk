#Requires AutoHotkey v2.0

; 只使用 Windows 已授权的位置报告，不请求权限，不保存坐标。
; https://open-meteo.com/en/docs
class PetWeather {
    static _cache := {due: 0, tag: "", sent: "", sentAt: 0, notified: false}
    static _job := 0
    static _timer := 0

    static _Allowed() {
        key := "\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location"
        return RegRead("HKLM" key, "Value", "") = "Allow"
            && RegRead("HKCU" key, "Value", "") = "Allow"
            && RegRead("HKCU" key "\NonPackaged", "Value", "Allow") = "Allow"
    }

    static _Locate(job) {
        static iid := "{7FED806D-0EF8-4F07-80AC-36A0BEAE3134}"
        id := Buffer(16)
        DllCall("ole32\CLSIDFromString", "WStr", iid, "Ptr", id, "HRESULT")
        if !job.location {
            job.location := ComObject("{E5B8E079-EE6D-4E33-A438-C87F2E959254}", "{AB2ECE69-56D9-4F28-B525-DE1B0EE44237}")
            job.started := DllCall("GetTickCount64", "UInt64")
        }
        ; ILocation.GetReportStatus，初始化期间让出主线程。
        ComCall(6, job.location, "Ptr", id, "Int*", &status := 0)
        if status == 3 && DllCall("GetTickCount64", "UInt64") - job.started < 15000
            return ""
        if status != 4
            throw Error()
        ComCall(5, job.location, "Ptr", id, "Ptr*", &ptr := 0)
        report := ComValue(13, ptr, 1)
        point := ComObjQuery(report, iid)
        ComCall(6, point, "Double*", &lat := 0)
        ComCall(7, point, "Double*", &lon := 0)
        if Abs(lat) > 90 || Abs(lon) > 180
            throw ValueError()
        return Format("latitude={:.1f}&longitude={:.1f}", lat, lon)
    }

    static _Online() => MainSoftData.HasProp("IsDataReport") && MainSoftData.IsDataReport

    static _Enabled() => this._Online() && PetHost.Enabled && !PetHost.Hidden && MainSoftData.PetAnimationFrequency > 0

    ; 检查帧表及天气图集是否已安装。只读取文件大小，哈希由安装器校验。
    static _AssetsReady() {
        root := RmtExtensionCatalog.PetRoot()
        for folder, files in Map(
            "ChibiTouch", ["Rain", "Snow", "Sunny", "Cold", "Hot"],
            "ChibiHuntTouch", ["RangerWeather1", "RangerWeather2", "RangerComfort1", "RangerComfort2"]) {
            hunt := folder == "ChibiHuntTouch"
            if PetHost.DisplayMode != 3 && hunt != (PetHost.DisplayMode == 2)
                continue
            try {
                dir := root "\" folder "\"
                if !FileGetSize(dir "actions.tsv")
                    continue
                for stem in files
                    if !FileGetSize(dir "RMT_" stem ".webp")
                        throw Error()
                return true
            }
        }
        return false
    }

    static _Clear() {
        cache := this._cache
        if cache.notified
            try PetHost.Send(Map("cmd", "context", "context", "ClearWeather"))
        cache.notified := false, cache.tag := "", cache.due := 0
    }

    static Sync() {
        if !this._Enabled()
            return this.Stop()
        if this._job
            return
        this._job := {request: 0, location: 0}
        this._timer := ObjBindMethod(this, "_Tick", this._job)
        SetTimer(this._timer, -750)
    }

    static Stop() {
        this._Clear()
        job := this._job
        if !job
            return
        this._job := 0
        SetTimer(this._timer, 0)
        this._timer := 0
        if job.request
            try job.request.Abort()
    }

    static _NewRequest() => ComObject("WinHttp.WinHttpRequest.5.1")

    static _Start(job) {
        coords := this._Locate(job)
        if !coords
            return
        job.location := 0
        url := "https://api.open-meteo.com/v1/forecast?" coords "&current=weather_code,temperature_2m,is_day&temperature_unit=celsius"
        req := this._NewRequest()
        req.SetTimeouts(3000, 3000, 3000, 5000)
        req.Open("GET", url, true)
        req.Option[6] := false
        req.SetAutoLogonPolicy(2)
        if this._job != job || !this._Enabled() || !PetHost.IsVisible() || !this._Allowed()
            return
        job.request := req
        job.started := DllCall("GetTickCount64", "UInt64")
        req.Send()
    }

    ; 每次只处理一小步。网络请求用异步 Send，定时器只轮询已完成的响应。
    static _Tick(job) {
        if this._job != job
            return
        cache := this._cache
        if !this._Enabled()
            return this.Sync()
        now := DllCall("GetTickCount64", "UInt64")
        delay := 150
        try {
            visible := PetHost.IsVisible()
            if !visible || !this._AssetsReady() || !this._Allowed() {
                ; 隐藏、缺包或定位关闭后，丢弃待播的自动提示。
                if job.request
                    try job.request.Abort()
                job.request := 0
                job.location := 0
                this._Clear()
                delay := visible ? 60000 : 30000
            } else if job.request {
                req := job.request
                if now - job.started >= 12000
                    throw TimeoutError()
                if req.WaitForResponse(0) {
                    if req.Status != 200 || StrLen(text := req.ResponseText) > 65536
                        throw Error()
                    data := JSON.parse(text, true)
                    if this._job != job
                        return
                    job.request := 0
                    cache.tag := this._Tag(data["current"])
                    if cache.tag == ""
                        cache.sent := ""
                    cache.due := now + 45 * 60000
                }
            } else if now >= cache.due {
                this._Start(job)
            } else {
                delay := Min(cache.due - now, 60000)
                if cache.tag != "" && (cache.tag != cache.sent || now - cache.sentAt >= 3 * 3600000) {
                    if PetHost.Send(Map("cmd", "weather", "context", cache.tag))
                        cache.sent := cache.tag, cache.sentAt := now, cache.notified := true
                    else
                        delay := Min(delay, 30000)
                }
            }
        } catch {
            ; 不记录 URL、响应或 COM 错误原文，失败时也不沿用上次的天气。
            if this._job != job
                return
            if job.request
                try job.request.Abort()
            job.request := 0
            job.location := 0
            this._Clear()
            delay := 30 * 60000
            cache.due := now + delay
            cache.tag := ""
        }
        if this._job == job
            SetTimer(this._timer, -delay)
    }

    static _Tag(current) {
        code := current["weather_code"], temp := current["temperature_2m"], day := current["is_day"]
        if !(code is Integer) || !(temp is Number) || !(day is Integer) || (day != 0 && day != 1)
            throw ValueError()
        switch code {
            case 71, 73, 75, 77, 85, 86:
                return "Snow"
            case 51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82, 95, 96, 97, 99:
                return "Rain"
            case 0, 1, 2, 3, 45, 48:
                if temp <= 5
                    return "Cold"
                if temp >= 30
                    return "Hot"
                return day && code <= 1 ? "Sunny" : ""
            default:
                throw ValueError()
        }
    }
}
