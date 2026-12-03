; 运行诊断入口：全部写入「运行诊断 / 插件与引擎」通道，不再各写独立日志文件。
; 说明：这里只保留按用途分好的封装，落盘、分级、清理、日志中心展示统一由 LogUtil 负责。

; 手柄按键输出诊断（排查：宏内 Joy 按键不生效）
JoyDebugLog(msg, tag := "joy") {
    RMTLogDiag("手柄/" tag, msg, RMT_LV_DEBUG)
}

; 手柄检测自动勾选（排查：闪退前的最后一步）
JoyPickerLog(msg) {
    RMTLogDiag("手柄检测", msg, RMT_LV_INFO)
}

JoyPickerLogReset() {
    JoyPickerLog("==== session start pid=" DllCall("GetCurrentProcessId") " ====")
}

; 抓图指令诊断（排查：Images\TempShot 下没有生成 Shot.png）
ShotDebugLog(msg, tag := "shot") {
    RMTLogDiag("抓图/" tag, msg, RMT_LV_DEBUG)
}

; 搜索指令诊断（排查：搜索无结果、真/假分支都不执行）
SearchDebugLog(msg, tag := "search") {
    RMTLogDiag("搜索/" tag, msg, RMT_LV_DEBUG)
}
