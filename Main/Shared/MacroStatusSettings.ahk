#Requires AutoHotkey v2.0

; 主进程与 Worker 共用的状态浮窗配置，不依赖界面。
class MacroStatusSettings {
    static Defaults() => Map("MacroMonitorCollapsed", false, "StatusFloatMode", 1,
        "StatusFloatAnchor", 7, "StatusFloatX", -24, "StatusFloatY", 80, "StatusFloatSize", 56)

    static Normalize(key, value) {
        fallback := this.Defaults()[key]
        if (!IsInteger(value))
            return fallback
        value := Integer(value)
        switch key {
            case "MacroMonitorCollapsed": return value ? 1 : 0
            case "StatusFloatMode": return Max(1, Min(2, value))
            case "StatusFloatAnchor": return Max(1, Min(9, value))
            case "StatusFloatSize": return Max(24, Min(160, value))
            default: return Max(-100000, Min(100000, value))
        }
    }

}
