#Requires AutoHotkey v2.0
#Include Main\Shared\Paths.ahk
#NoTrayIcon
global RMT_VERSION := "1.3F11"
; 当前版本统计起点为 v1.3F7 最后一次提交（4898b4b0）后一秒，使用 UTC。
global RMT_VERSION_START_UTC := "20261220094410"
#Include Main\Util\LogUtil.ahk
#Include Main\Shared\StandaloneXaml.ahk
StandaloneXaml.OnError := RuntimeXamlFailure
StandaloneXaml.Fallback := RuntimeAhkPrompt
RMTLogStartup("检查目录与更新状态", RMT_VERSION)
if (RmtUpdateIsRunning() || !CheckStartupDirectory(RmtPaths.Script()) || RmtUpdateRecoverAtStartup()) {
    RMTLogStartup("目录或更新检查要求退出")
    ExitApp()
}

RMTLogStartup("初始化共享组件")
#Include Main\AssetUtil.ahk
RMTLogStartup("初始化主进程组件")
#Include Main\GlobalUtil.ahk
#Include Main\MainGlobalUtil.ahk
#Include Main\Keyboard\KeyboardRawInput.ahk
#Include Main\Keyboard\KeyboardSlotManager.ahk
#Include Main\SelfCheck.ahk   ; 必须排在 AssetUtil/GlobalUtil 之后：
                               ; 它用到 RmtAssetsBaseUrl、OfficialLanguages、RmtDialog 等，
                               ; 排在前面时 AHK 编译期会把这些当「未赋值局部变量」报 #Warn。
#SingleInstance Off ; 命令行客户端先走应用互斥，不能由界面库的 Force 规则替换常驻进程。

; §3 单实例：已有实例时转发命令或显示窗口；只有明确的提权切换才接管。
RMTLogStartup("检查单实例")
if (!EnsureSingleInstance()) {
    RMTLogStartup("单实例检查后退出")
    ExitApp()
}

; 启动前环境预检：KB4474419 / .NET，使用独立弹窗，必须先于引擎加载
RMTLogStartup("检查运行环境与 .NET")
if (!RuntimePrecheck()) {
    RMTLogStartup("环境预检未通过，退出")
    ExitApp()
}
RMTLogStartup("检查图标字体")
IconFontStartupCheck()      ;缺失时先补齐字体，再启动 WPF，避免首次启动缓存缺字结果
StandaloneXaml.Fallback := 0
FeedbackDiagnostics.Init()
RMTLogStartup("预热 WPF 引擎")
XAMLHost.Prewarm()

; 不再在启动时静默写入 %APPDATA%\RMT\rmt.cmd 或修改环境变量 rmt / PATH。
RMTLogStartup("注册配置历史与知识库监听")
RmtSettingsHistory.Register()
AiUserKnowledge.Start()     ; 仅由通过单实例和环境检查的主程序启动索引监听
RMTLogStartup("初始化配置目录")
InitFilePath()              ;初始化文件路径.
RMTLogStartup("加载宏配置")
LoadCurMacroSetting()       ;加载当前宏配置
RmtDataReportSession.Init() ;先消费内部重启标记，避免传给随后创建的 Worker
SupportReminder.updateRestart := EnvGet("RMT_UPDATE_RESTART") == "1"
EnvSet("RMT_UPDATE_RESTART", "")
HandleOpenArg()             ;处理打开软件的参数
RegisterNativeComboWheelGuard()
RMTLogStartup("初始化宏数据")
InitData()                  ;初始化软件数据，加载所有的宏指令
OnExit(HideMainWindowOnExit, -1)  ; 托盘可用前先登记，隐藏界面优先于资源回收
RMTLogStartup("创建主窗口")
InitUI()                    ;初始化主界面UI
RMTLogStartup("初始化编辑器与输入设备")
SetEditData()               ;缓存编辑器数据，设置下拉框变量，检测是否有手柄按键
OnExit(OnExitSoft)          ;自动启动服务前先登记退出清理
RmtViiperSetup.RefreshInput()

;放后面初始化，因为这初始化时间比较长
;注意：PluginInit 里会创建 WorkPool，随即拉起 Worker 进程。Worker 只读配置，所以必须排在 LoadCurMacroSetting之后
RMTLogStartup("初始化插件与工作进程")
PluginInit()
RMTLogStartup("启动定时组件")
MyTimingScheduler.Start()
if (!MyTimingScheduler._ts)
    Toast.Warning(GetLang("定时组件不可用，定时任务已停用。请重新解压发行包后重启。"))
RMTLogStartup("启动网络服务")
MyNetworkServer.Start()     ;§23 网络触发：启动 HTTP 监听（默认 127.0.0.1:16888，bind 失败仅告警不阻塞）
RMTLogStartup("启动语音引擎")
InitVoiceEngine().Start()    ;启动语音触发监听（引擎 DLL 缺失时安全降级，不影响其余功能）
RMTLogStartup("绑定热键与键盘设备")
BindKey()           ;绑定快捷键
KeyboardSlotManager.Init()

; §3 命令行收尾：启动命令队列监听 + 执行首次启动携带的命令（如 rmt -run 1-2 在无实例时直接启动执行）
StartCmdQueueListener()
; 启动命令会读主窗适配器（界面状态），排到 UI 收尾之后；两者共用同一个就绪回调
RMTLogStartup("等待主窗口就绪")
WaitMainWinReady(RunStartupCommandsAfterUI)

RunStartupCommandsAfterUI() {
    RMTLogStartup("主窗口已就绪")
    SetTimer(RmtUpdate.Check.Bind(RmtUpdate, true), -3000)
    RmtRunStartupCommands()
    ; 首屏就绪后再检查上报开关，离线时不初始化 HTTP 客户端。
    SetTimer(ReportRMTStatus, -500)
    SetTimer(() => PetHost.StartIfEnabled(), -1500)
    ; 桌宠语音预热：模型在后台线程加载（约 1~3 秒），第一次说话不用等；
    ; 没装模型时 PetVoiceWarmup 自己跳过，不占启动时间。
    SetTimer(PetVoiceWarmup, -3500)
    ; VC++ 运行库自检：结合 OpenCV 的实际加载结果，排在开窗高峰之后。
    SetTimer(VcRuntimeStartupCheck, -2500)
    ; 手柄组件自检：排在运行库之后，避免两个询问框叠在一起
    SetTimer(DirectXStartupCheck, -6000)
}
