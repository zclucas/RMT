#Requires AutoHotkey v2.0
; §3 命令行：单实例由 EnsureSingleInstance() 自管理（命名互斥+文件命令队列 IPC），
; 二次启动携带参数时转发给运行实例执行，不再用 #SingleInstance Force 的替换语义（会终止运行中的宏）
#SingleInstance Off
; MacroEditGui 会间接加载 MainGlobalUtil，须在调度器等订阅者构造前创建总线。
#Include Util\HotReloadBus.ahk
global MyHotReloadBus := HotReloadBus()
; 主题、编辑器预览及实时字幕只由主进程使用。
#Include Util\ThemeUtil.ahk
#Include Util\TranslationUtil.ahk
#Include Util\MouseMovePreview.ahk
#Include Shared\ThemeSettings.ahk
#Include Util\RmtCmdUtil.ahk
#Include JoyMacro.ahk
#Include RecordJoyUtil.ahk
#Include RecordUtil.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_Host.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_Generator.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_GUI.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_Components.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_Adv_Components.ahk
#Include ..\Plugins\AHK-XAML\lib\XAML_Dialog.ahk
#Include ..\Plugins\AHK-XAML\lib\AXML.ahk
#Include Util\XamlWin.ahk
#Include Util\FeedbackDiagnostics.ahk
#Include Util\HelpDocWin.ahk
#Include Util\ToastUtil.ahk
#Include Util\NotificationCenter.ahk
#Include Util\CursorOutputTip.ahk
#Include Util\RmtDialog.ahk
#Include Util\RmtDownloadSource.ahk
#Include Util\RmtProgress.ahk
#Include Util\RmtDownloadFlight.ahk
#Include Util\RmtDownloadManager.ahk
#Include Util\ViiperSetup.ahk
#Include Util\ExtensionCatalog.ahk
#Include Util\ExtensionCleanup.ahk
#Include Util\DriverCatalog.ahk
#Include Util\RmtUpdate.ahk
#Include Util\RmtSettingsHistory.ahk
#Include RMTUtil.ahk
#Include PetHost.ahk
#Include PetWeather.ahk
#Include PetButtons.ahk
#Include PetChat.ahk
#Include WorkPool.ahk
#Include ..\Gui\InputFileDialog.ahk
#Include MainWindowXaml.ahk
#Include VirtualListHost.ahk
#Include UIUtil.ahk
#Include TimingScheduler.ahk
#Include NetworkUtil.ahk
#Include WindowHotkeyManager.ahk
#Include BindUtil.ahk
#Include GestureUtil.ahk
#Include GestureTouchpad.ahk
#Include ..\Gui\GestureGui.ahk
#Include VariableUtil.ahk
#Include TriggerKeyData.ahk
#Include FolderPackager.ahk
#Include Util\MacroClipboardUtil.ahk
#Include Util\LogUtil.ahk
#Include Util\ErrorHandler.ahk
#Include Util\FixCompatUtil.ahk
#Include Util\IniImportUtil.ahk
#Include Util\VoiceUtil.ahk
#Include Util\SttUtil.ahk
#Include Util\TtsUtil.ahk
#Include Util\AiAssistUtil.ahk
#Include ..\Plugins\ViGEm\AHK-ViGEm-Bus-v2.ahk

#Include ..\Gui\TriggerKeyGui.ahk
#Include ..\Gui\TriggerStrGui.ahk
#Include ..\Gui\TimingGui.ahk
#Include ..\Gui\MacroSettingGui.ahk
#Include ..\Gui\SettingMgrGui.ahk
#Include ..\Gui\EditHotkeyGui.ahk
#Include ..\Gui\YoloTrainingGui.ahk
#Include Util\YoloModelTransfer.ahk
#Include ..\Gui\FreePasteGui.ahk
#Include ..\Gui\MacroEditGui.ahk
#Warn VarUnset, MsgBox
#Include ..\Gui\SideLogicTree.ahk
#Include ..\Gui\CharVarEditGui.ahk
#Include ..\Gui\MenuWheelGlobalSettingGui.ahk
#Include ..\Gui\MacroGraph\MacroGraphGui.ahk
#Include ..\Gui\MenuWheelGui.ahk
#Include ..\Gui\MenuMacroSettingGui.ahk
#Include ..\Gui\UIMacroGui.ahk
#Include ..\Gui\UIMacroSettingGui.ahk
#Include Util\UIMacroStepBinding.ahk
#Include Util\UIMacroRenderer.ahk
#Include ..\Gui\UIMacroDesignerGui.ahk
#Include ..\Gui\UIMacroFieldPicker.ahk
#Include ..\Gui\UIMacroLayerGui.ahk
#Include ..\Gui\UIMacroPosSettingGui.ahk
#Include ..\Gui\ThemeSettingGui.ahk
#Include ..\Gui\HotkeySettingGui.ahk
#Include ..\Gui\RightClickMenuSettingGui.ahk
#Include ..\Gui\ReplaceKeyGui.ahk
#Include ..\Gui\UseExplainGui.ahk
#Include ..\Gui\TargetGui.ahk
#Include ..\Gui\ColorPanelGui.ahk
#Include ..\Gui\ToolRecordSettingGui.ahk
#Include ..\Gui\VarListenGui.ahk
#Include ..\Gui\CMDTipGui.ahk
#Include ..\Gui\FrontInfoGui.ahk
#Include ..\Gui\HudGui.ahk
#Include ..\Gui\MacroStatusGui.ahk
#Include ..\Gui\CustomMsgBoxGui.ahk
#Include ..\Gui\AgreementGui.ahk
#Include ..\Gui\SupportReminder.ahk
#Include ..\Gui\ErrorMsgBoxGui.ahk
#Include ..\Gui\LogCenterGui.ahk
#Include ..\Gui\AiSettingGui.ahk
#Include ..\Gui\AiHistoryGui.ahk
#Include ..\Gui\CustomInputGui.ahk
#Include ..\Gui\InputBtnXamlGui.ahk
#Include ..\Gui\ConfigMergeGui.ahk
#Include ..\Gui\ShareCenterGui.ahk
#Include ..\Gui\ShareUploadGui.ahk
#Include ..\Gui\FeedbackGui.ahk
#Include ..\Gui\ShareDetailGui.ahk
#Include Util\ShareExportUtil.ahk
#Include ..\Gui\VoiceGui.ahk
#Include ..\Gui\SttGui.ahk
#Include ..\Gui\TextToolsGui.ahk
#Include ..\Gui\ClassroomGui.ahk
#Include ..\Gui\QrToolsGui.ahk
#Include ..\Gui\FileToolsGui.ahk
#Include ..\Gui\ImageToolsGui.ahk
#Include ..\Gui\DownloadManagerGui.ahk
#Include Util\PluginTransfer.ahk
#Include Util\TransferIcons.ahk
#Include ..\Gui\CommandTimeoutFields.ahk
#Include ..\Gui\WaitGui.ahk
#Include ..\Gui\TimeGui.ahk
#Include ..\Gui\CountDownOverlay.ahk
#Include ..\Gui\PromptOverlay.ahk
#Include ..\Gui\DeltaMoveGui.ahk
#Include ..\Gui\TableMgrGui.ahk
#Include ..\Gui\TabItemUIUtil.ahk


RMTLogStartup("初始化工作目录与错误处理")
SetWorkingDir RmtPaths.App()
DetectHiddenWindows true
Persistent
A_MaxHotkeysPerInterval := 400

; ===== 临时文件/日志目录 =====
; 不再使用系统 %TEMP%：临时文件统一放软件目录 Cache\（RmtPaths.Cache，见 Shared\Paths.ahk），
; 日志统一放 Log\（RMTLogDir，见 LogUtil）。主进程与 Worker 共用。

; ===== GuiFromHwnd 安全包装 =====
; 原生子编辑器会 GuiFromHwnd(OwnerHwnd).Opt("+Disabled/-Disabled") 实现模态；
; 当 Owner 是 XAML/WPF 窗口时 GuiFromHwnd 返回 ""，直接 .Opt() 会崩。
; 这里兜底：WPF 窗口改用 WinSetEnabled 禁用/启用，保留模态行为。
class SafeGuiOwnerNoop {
    __New(hwnd) {
        this.hwnd := hwnd
    }
    Opt(options) {
        if (options == "+Disabled")
            WinSetEnabled(0, "ahk_id " this.hwnd)
        else if (options == "-Disabled")
            WinSetEnabled(1, "ahk_id " this.hwnd)
    }
    __Get(name, args*) {
        return ""
    }
    __Call(method, args*) {
        return ""
    }
}
SafeGuiFromHwnd(hwnd) {
    g := GuiFromHwnd(hwnd)
    return IsObject(g) ? g : SafeGuiOwnerNoop(hwnd)
}


OnError(ErrHandler)             ;注册全局错误处理器
UnblockZoneIdentifier()         ;异步移除文件的Zone.Identifier标记 防止文件被锁定
RMTLogStartup("构造配置对象")
global MySoftData := SoftData()
global MainSoftData := MainConfig()
global SettingFile := RmtPaths.App("Setting\MainSettings.toml")
global LangDir := RmtPaths.App("Lang")
; 必须在任何旧配置写入、迁移或默认值补齐之前确认。
RMTLogStartup("检查配置升级")
Compat_ConfirmStartupUpgrade(RmtPaths.App())
; 已安装的全局设置在首次读取前升级。
if (FileExist(SettingFile) || FileExist(RmtPaths.App("Setting\MainSettings.ini"))) {
    Compat_UpgradeDir(RmtPaths.App("Setting"), true)
}
; 首次安装补齐默认主题文件：写盘动作只放主进程。Worker 无界面、不读主题文件，
; 也不该在这里落下任何文件。
RMTLogStartup("还原内置资源")
if (A_IsCompiled)
    RmtUpdate.RestoreBundledDocs(RmtPaths.Script()) ; 必须先归位，再读取内置主题。
RMTLogStartup("加载主题")
EnsureXAMLThemesToml()
try AppThemeUtil.EnsureThemesLoaded()  ; 装载 Themes\builtin 与 Themes\user；失败回退默认
catch as e {
    try AppThemeUtil.FallBackToDefault("启动装载主题: " e.Message, false)
}
RMTLogStartup("迁移桌宠配置")
MigratePetSettings(SettingFile)
RMTLogStartup("读取主配置")
LoadMainSetting()               ;加载通用设置（纯读，Worker 共用同一份）
RMTLogStartup("加载窗口主题与 AI 配置")
LoadMainWindowTheme()
AiAssist.LoadFromToml()          ;AI 助手仅供主进程使用，Worker 不加载此类
RMTLogStartup("写入主配置与版本")
EnsureMainSettingPersisted()    ;主进程：把校正结果与兜底默认值写回设置文件
Compat_WriteVersion(RmtPaths.App("Setting"), Compat_CurrentVersion())
CfgFlushDir(RmtPaths.App("Setting"))
RMTLogStartup("同步开机启动设置")
SyncBootStartRegistry()         ;主进程：开机自启选项与注册表对账（Worker 勿调用）

RMTLogStartup("初始化手柄与编辑器")
global MyJoyMacro := JoyMacro()
global MyMouseInfo := MouseWinData()
global MyTriggerKeyGui := TriggerKeyGui()
global MyTriggerStrGui := TriggerStrGui()
global MyEditHotkeyGui := EditHotkeyGui()
global MyMacroSettingGui := MacroSettingGui()
global MyVarListenGui := VarListenGui()
global MyMacroGui := MacroEditGui()
global MyMacroGraphGui := MacroGraphGui()
global MyMenuWheel := MenuWheelGui()
global MyMenuMacroSettingGui := MenuMacroSettingGui()
global MyUIMacroGui := UIMacroGui()
global MyUIMacroSettingGui := UIMacroSettingGui()
global MyReplaceKeyGui := ReplaceKeyGui()
global MyFreePasteGui := FreePasteGui()
global MySettingMgrGui := SettingMgrGui()
global MyFrontInfoGui := FrontInfoGui()
global MyCMDTipGui := CMDTipGui()
global MyTimingGui := TimingGui()
global MyTargetGui := TargetGui()
global MyColorPanel := ColorPanelGui()
global MyMsgboxGui := CustomMsgBoxGui()
global MyErrorMsgBoxGui := ErrorMsgBoxGui()
global MyToolRecordSettingGui := ToolRecordSettingGui()
global MyUseExplainGui := UseExplainGui()
global MyConfigMergeGui := ConfigMergeGui()
global MyVoiceGui := VoiceGui()
global MyStopMacro := StopMacro
global SelectAreaHo := HighlightOutlineSelectArea("Red", 150)
global SelectAreaState := {breakFlag: false, winPos: "", firstPos: false, sx: 0, sy: 0}
global MyTriggerSubMacro := TriggerMacroHandler
global MySetGlobalVariable := SetGlobalVariable
global MyDelGlobalVariable := DelGlobalVariable
global CommandReportHandler := CMDReport
global MyCMDTipForceAction := CmdTipForceShow
global MyExecuteRmtCommand := ExecuteRmtCommand
global MySetTableItemState := SetTableItemState
global MySetItemPauseState := SetItemPauseState
global MyCountDownStart := (token, total, x, y, detached, name, options) => StartXamlCountDown(token, total, x, y, CountDownComplete.Bind(token), 0, name, options)
global MyCountDownStop := CloseXamlCountDown
global MyCountDownClose := CloseXamlCountDowns
global MyShowPrompt := QueuePromptDisplay
global MyMsgBoxContent := MsgBoxContent
global MyToolTipContent := ToolTipContent
global MyOutputTipContent := OutputTipContent
global MyHudOutput := HudOutputShow
; 悬浮显示指令序号 → 所属 Worker 的 RMT_HUD 槽基址，供 HudGui 登记引擎窗口句柄
global MyHudSlotMap := Map()
global MyJoyOutput := ApplyJoyOutput
;宏运行状态颜色（0默认 1运行中 2暂停 3停止）
global MacroStateColors := Map(1, "#FF4CAF50", 2, "#FFFFC107", 3, "#FFF44336")
;数组相关
global MySetGlobalArray := SetGlobalArray
global MyCloneGlobalArray := CloneGlobalArray
global MyDeleteGlobalArray := DeleteGlobalArray
global MyModifyGlobalArray := ModifyGlobalArray
global MyInsertGlobalArray := InsertGlobalArray
global MyRemoveAtGlobalArray := RemoveAtGlobalArray
