#Requires AutoHotkey v2.0
#Include BrowserPageInfo.ahk

class BrowserGeometry {
    static ForActive() {
        loop 8 {
            try return this.ReadActive()
            catch TargetError as err {
                if (A_Index == 8)
                    throw err
                Sleep(100)
            }
        }
    }

    static ReadActive() {
        url := BrowserUtil.GetUrl(), title := BrowserUtil.GetTitle(), port := BrowserUtil.ConnectionPort()
        metrics := JSON.parse(BrowserUtil.Evaluate("JSON.stringify({width:innerWidth,height:innerHeight,scale:devicePixelRatio})"))
        for hwnd in WinGetList("ahk_class Chrome_WidgetWin_1") {
            if (!BrowserPageInfo.IsBrowser(hwnd) || !DllCall("IsWindowVisible", "Ptr", hwnd) || WinGetMinMax(hwnd) == -1
                || !BrowserPageInfo.OwnsDebugPort(hwnd, port))
                continue
            snapshot := BrowserPageInfo.Snapshot(hwnd)
            for document in snapshot.documents {
                if (!BrowserPageInfo.SameUrl(document.url, url) || (document.title != "" && document.title != title))
                    continue
                bounds := document.bounds
                if (bounds.right <= bounds.left || bounds.bottom <= bounds.top)
                    continue
                origin := Buffer(8, 0)
                if (!DllCall("ClientToScreen", "Ptr", hwnd, "Ptr", origin))
                    throw OSError()
                return {hwnd:hwnd, left:bounds.left, top:bounds.top, scale:metrics["scale"], width:metrics["width"], height:metrics["height"],
                    clientX:NumGet(origin,0,"Int"), clientY:NumGet(origin,4,"Int")}
            }
        }
        throw TargetError(GetLang("未找到目标网页的可见窗口，无法换算屏幕坐标。"))
    }

    static ToScreen(geometry, point) => Map("x", geometry.left + point["x"] * geometry.scale, "y", geometry.top + point["y"] * geometry.scale)
    static ToViewport(geometry, point) => Map("x", (point["x"] - geometry.left) / geometry.scale, "y", (point["y"] - geometry.top) / geometry.scale)
    static ToWindow(geometry, point) => Map("x", point["x"] - geometry.clientX, "y", point["y"] - geometry.clientY)
}
