#Requires AutoHotkey v2.0

; 用户主动填写城市后才查询 Open-Meteo。城市坐标和天气只缓存在本进程内。
; https://open-meteo.com/en/docs/geocoding-api
; https://open-meteo.com/en/docs
class PetWeather {
    static _cache := {city: "", notified: false}
    static _job := 0
    static _timer := 0

    static NormalizeCity(raw) {
        if !(raw is String)
            return ""
        city := Trim(raw, " `t　")
        return StrLen(city) >= 2 && StrLen(city) <= 100 && !RegExMatch(city, "[[:cntrl:]]") ? city : ""
    }

    static _Online() => MainSoftData.HasProp("IsDataReport") && MainSoftData.IsDataReport

    static _Enabled() => this._Online() && PetHost.Enabled && !PetHost.Hidden && MainSoftData.PetAnimationFrequency > 0

    ; 检查帧表及天气图集是否已安装。只读取文件大小，哈希由安装器校验。
    static _AssetsReady() {
        try {
            root := RmtExtensionCatalog.PetRoot() "\ChibiTouch\"
            for name in ["actions.tsv", "RMT_Rain.webp", "RMT_Snow.webp", "RMT_Sunny.webp", "RMT_Cold.webp", "RMT_Hot.webp"]
                if !FileGetSize(root name)
                    return false
            return true
        } catch
            return false
    }

    static Sync() {
        city := this.NormalizeCity(MainSoftData.PetWeatherCity)
        cache := this._cache
        if cache.notified && (city != cache.city || !this._Online()) {
            cache.notified := false
            try PetHost.Send(Map("cmd", "context", "context", "ClearWeather"))
        }
        if city != cache.city {
            this.Stop()
            this._cache := {city: city, coords: "", due: 0, tag: "", sent: "", sentAt: 0, notified: false}
        }
        if city == "" || !this._Enabled()
            return this.Stop()
        if this._job
            return
        this._job := {request: 0, alternate: false}
        this._timer := ObjBindMethod(this, "_Tick", this._job)
        SetTimer(this._timer, -750)
    }

    static Stop() {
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

    ; 两字地名需要按中文查找。部分地名只收录了带「市」或不带「市」的一种写法。
    static _PlaceQuery(city, alternate) {
        if !RegExMatch(city, "^[一-鿿]{2,100}$")
            return "name=" HttpRequestUrlEncode(city)
        n := StrLen(city) + 1
        buf := Buffer(n * 2)
        if DllCall("Kernel32\LCMapStringEx", "WStr", "zh-CN", "UInt", 0x02000000, "WStr", city, "Int", -1,
            "Ptr", buf, "Int", n, "Ptr", 0, "Ptr", 0, "Ptr", 0, "Int") == n
            city := StrGet(buf, "UTF-16")
        city := StrReplace(city, "臺", "台")
        if alternate
            city := SubStr(city, -1) == "市" ? SubStr(city, 1, -1) : city "市"
        return "language=zh&name=" HttpRequestUrlEncode(city)
    }

    static _Start(job, cache) {
        url := cache.coords == ""
            ? "https://geocoding-api.open-meteo.com/v1/search?count=1&" this._PlaceQuery(cache.city, job.alternate)
            : "https://api.open-meteo.com/v1/forecast?" cache.coords "&current=weather_code,temperature_2m,is_day&temperature_unit=celsius"
        req := this._NewRequest()
        req.SetTimeouts(3000, 3000, 3000, 5000)
        req.Open("GET", url, true)
        req.Option[6] := false
        req.SetAutoLogonPolicy(2)
        if this._job != job || !this._Enabled() || !PetHost.IsVisible()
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
        if !this._Enabled() || this.NormalizeCity(MainSoftData.PetWeatherCity) != cache.city
            return this.Sync()
        now := DllCall("GetTickCount64", "UInt64")
        delay := 150
        try {
            visible := PetHost.IsVisible()
            if !visible || !this._AssetsReady() {
                ; 全屏避让和缺包期间不联网。补装后可重发仍有效的天气。
                if job.request
                    try job.request.Abort()
                job.request := 0
                if visible
                    cache.sent := "", cache.notified := false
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
                    if cache.coords == "" {
                        if !data.Has("results") && !job.alternate && RegExMatch(cache.city, "^[一-鿿]{2,99}$")
                            job.alternate := true
                        else
                            cache.coords := this._Coordinates(data["results"][1])
                    } else {
                        cache.tag := this._Tag(data["current"])
                        if cache.tag == ""
                            cache.sent := ""
                        cache.due := now + 45 * 60000
                    }
                }
            } else if now >= cache.due {
                this._Start(job, cache)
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
            job.alternate := false
            delay := 30 * 60000
            cache.due := now + delay
            cache.tag := ""
        }
        if this._job == job
            SetTimer(this._timer, -delay)
    }

    static _Coordinates(place) {
        lat := place["latitude"], lon := place["longitude"]
        if !(lat is Number) || !(lon is Number) || Abs(lat) > 90 || Abs(lon) > 180
            throw ValueError()
        return Format("latitude={:.5f}&longitude={:.5f}", lat, lon)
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
