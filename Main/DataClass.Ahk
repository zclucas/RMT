#Include Shared\MacroStatusSettings.ahk

; ============================================================
; 条目对象（MacroItem）—— 替代原 TableItem 内 20+ 平行数组
; 每条宏配置一个对象，字段即属性，跨表引用一律引用 ItemID
; ============================================================
class MacroItem {
    __New() {
        this.ID := ""           ;条目唯一 ID（复用 AllocateCommandSerial("Item") 机制，全局唯一）
        this.TriggerSource := "" ;触发来源；空值由旧页签推断
        this.TriggerBindings := Map() ;各来源分别保留触发串
        this.TK := ""           ;触发键
        this.Macro := ""        ;宏内容
        this.PreMacro := ""     ;执行前钩子（宏串，空=不启用）
        this.PostMacro := ""    ;正常结束后执行的宏
        this.StopMacro := ""    ;被终止时执行的宏
        this.TipSoundRules := "" ;空串兼容旧提示音配置；JSON 对象按时机保存音效
        this.HoldTime := 500    ;时间参数（长按=长按时间，双击=双击间隔）
        this.UnorderedTrigger := false  ;顺序触发（勾选时只按顺序注册，不勾选则正反向都注册）
        this.Forbid := 0        ;禁止
        this.LoopCount := "1"   ;循环次数
        this.Remark := ""       ;备注
        this.TriggerType := 1   ;触发类型
        this.TimingSerial := "" ;定时配置序列码
        this.Mode := 1          ;按键模式   1.AHK Send 2.keybd_event 3.罗技 4.AHI 5.VIIPER
        this.StartTipSound := 1 ;开始提示音 1.无   2.触发提示  3.循环首次提示
        this.EndTipSound := 1   ;结束提示音 1.无   2.结束提示  3.循环结束提示
        this.StopTipSound := 1  ;终止提示音 1.无   2.终止提示
        this.IcoPath := ""      ;菜单宏ICO路径
        this.VoiceKeywords := "" ;语音触发关键词（多个用英文逗号 , 分隔）
        this.BindWindow := "{模块窗口绑定}"   ;新宏默认继承所属模块；运行时解析，父级修改自动生效
        this.FoldID := ""       ;所属折叠框 ID（FoldInfo 的 ID 引用，替代 IndexSpanArr 范围）
        this.Breakpoints := ""  ;断点集合：命令签名串，规范化 ",sig1,sig2,"（首尾逗号便于无歧义包含判定）

        ; ===== 运行时状态（原平行数组） =====
        this.ColorState := 0            ;颜色状态
        this.IsWorkIndex := 0           ;work正在执行中（Worker 索引）
        this.GraphBranchCount := 0      ;图形宏并行分支 Worker 引用计数
        this.Killed := false            ;标记结束状态
        this.Pause := false             ;暂停
        this.StopHookFired := false     ;终止宏已派发（纯运行时）
        this.PostHookFired := false     ;后置钩子已派发（纯运行时，不落盘）
        this.ActionCount := 0           ;记录执行次数，用于循环次数判断
        this.HoldKey := Map()           ;记录当前按下的按键，以便结束时松开
        this.ToggleState := false       ;触发键开关状态
        this.ToggleAction := ""         ;触发键开关Action
        this.VariableMap := Map()       ;每条宏对应的变量映射:内置变量
    }
}

; ============================================================
; 折叠框对象（MacroFold）—— 替代 ItemFoldInfo 平行数组 + IndexSpanArr
; 每个折叠框一个对象，ID 全局唯一；条目通过 MacroItem.FoldID 归属
; ============================================================
class MacroFold {
    __New() {
        this.ID := ""               ;折叠框唯一 ID
        ; 模块种类：Trigger/Wheel/Panel/Replace；空值由所属表推断（旧配置兼容）。
        ; 模块级触发键的含义、条目渲染、浮窗位置是否落盘都以它为准，不再依赖表 Symbol。
        this.Kind := ""
        this.GroupID := "g1"        ;管理分组；仅影响列表筛选，不参与触发与启用判断
        this.Remark := ""           ;折叠框备注
        this.FrontInfo := ""        ;折叠框前台信息
        this.ForbidState := false   ;禁用状态
        this.FoldState := false     ;折叠状态
        ;§2 模块独立开关：按下该快捷键切换本模块启用/禁用（实时经热键重绑 + HotReloadBus 生效）
        this.ForbidHotkey := ""     ;模块启用/禁用开关快捷键（自定义，空=不启用）
        ;菜单栏功能
        this.TKType := 4            ;触发类型
        this.TK := ""               ;触发按键，菜单栏功能
        this.GestureTK := ""        ;打开菜单轮盘或界面浮窗的手势
        this.TriggerSource := ""    ;空值兼容旧版同时配置按键与手势
        this.TriggerBindings := Map()
        this.StringTK := ""
        this.VoiceKeywords := ""
        this.HoldTime := 500        ;时间参数（长按=长按时间，双击=双击间隔）
        this.UnorderedTrigger := false  ;顺序触发
        ; 界面宏浮窗位置（仅 UI 表使用并落盘）
        this.PosMode := 0           ; 0 相对坐标  1 绝对坐标（屏幕坐标）
        this.Anchor := 6            ; 0左上 1左中 2左下 3中上 4中心 5中下 6右上 7右中 8右下
        this.OffsetX := -50         ; 相对坐标偏移 X
        this.OffsetY := 50          ; 相对坐标偏移 Y
        this.PosX := 0              ; 绝对坐标 X
        this.PosY := 0              ; 绝对坐标 Y
    }
}

; ============================================================
; 表对象（TableItem）—— 替代原表级平行数组 + MainSoftData.TabNameArr/TabSymbolArr
; 表集合动态化：ID 稳定唯一，Name 可改，Symbol 决定语义分派
; ============================================================
class TableItem {
    __New() {
        this.ID := ""           ;表身份：恒定等于 Symbol（Normal/String/...），不再用动态 t_xxx，彻底消除启动漂移
        this.Name := ""         ;表显示名（动态可改）
        this.Symbol := ""       ;表类型符号 Normal/String/Menu/UI/Voice/Timing/SubMacro/Replace/Tool/Setting/Help/Reward/Thank
        this.Order := 0         ;显示顺序（TabControl 排序用）
        this.PersistSeg := ""   ;存储段名：新格式段名=固定 Symbol(空=用 ID)；旧 t_xxx 数据迁移期的临时段名（迁移后清空）

        this.Items := []        ;MacroItem 对象数组（仅顺序）
        this.ItemMap := Map()   ;ItemID -> MacroItem 快速索引
        this.Folds := []        ;MacroFold 对象数组
        this.FoldMap := Map()   ;FoldID -> MacroFold 快速索引
        this.LegacyGroups := Map() ;兼容旧版逐页分组，加载时迁移到配置级分组
        this.LegacyTableIDs := [] ;合并前的表身份，保留旧宏引用
        this.PathCounters := Map()  ;父路径 → 已分配的最大序号，删除后保留

        ; ===== UI 运行时状态 =====
        this.UnderPosY := 0         ; table的最大PosY
        this.SliderValue := 0       ;   滑动值
        this.OffSetPosY := 0        ;   偏移值
        this.AllConArr := []        ;   table中所有的con
        this.AllGroup := []         ; table中所有的group
        this.FoldBtnArr := []       ;折叠筐按钮
        this.ConIndexMap := Map()
    }

    ; 便捷：按 ItemID 取条目（无则返回 ""）
    GetItem(itemID) {
        return this.ItemMap.Has(itemID) ? this.ItemMap[itemID] : ""
    }

    ; 便捷：按 FoldID 取折叠框（无则返回 ""）
    GetFold(foldID) {
        return this.FoldMap.Has(foldID) ? this.FoldMap[foldID] : ""
    }

    ; 显示顺序下标（1 基）：按 TableID 在 TableInfo 数组中的位置。
    ; 新体系表身份是 ID；Index 仅代表 UI 渲染顺序 / 跨进程索引（主进程与 Worker 加载同一配置，顺序一致）。
    Index => GetTableIndexByID(this.ID)

    ; 重建 ItemMap/FoldMap 索引（条目数组增删后调用）
    RebuildIndex() {
        this.ItemMap := Map()
        for item in this.Items {
            if (item.ID != "") {
                this.ItemMap[item.ID] := item
                this.RememberPath(item.ID)
            }
        }
        this.FoldMap := Map()
        for fold in this.Folds {
            if (fold.ID != "") {
                this.FoldMap[fold.ID] := fold
                this.RememberPath(fold.ID)
            }
        }
    }

    RememberPath(id) {
        if (!RegExMatch(id, "^(.*)\.(Module|Macro)(\d+)$", &m))
            return
        parent := m[1]
        this.PathCounters[parent] := Max(this.PathCounters.Get(parent, 0), Integer(m[3]))
        if (m[2] == "Macro")
            this.RememberPath(parent)
    }
}

; ============================================================
; MainSoftData — Master 进程专用数据
; 包含 GUI 配置、UI 面板、热键绑定、工具检测、录制、OCR 等
; Worker 线程不需要这些数据
; ============================================================
class MainConfig {
    __New() {
        ; ========== 全局对象引用（GUI 控件 / 函数绑定） ==========
        this.MyGui := {}                ; 软件主界面 GUI 句柄
        this.TabCtrl := {}              ; Tab3 页签控件
        this.BtnSave := ""              ; "应用并保存"按钮（供其他 GUI 获取焦点）
        this.MacroEditGui := ""         ; 当前活动的宏编辑器 GUI

        ; ========== 配置管理 ==========
        this.CurSettingName := ""       ; 当前配置方案名称
        this.SettingArrStr := ""        ; 所有配置方案名称列表（"π" 分隔字符串）
        this.HasSaved := false          ; 是否已执行保存
        this.IsReload := false          ; 是否正在重载软件
        this.AgreeAgreement := false    ; 是否已同意免责协议

        ; ========== 启动与窗口设置 ==========
        this.IsBootStart := false       ; 是否开机自启
        this.IsAdminStart := false      ; 是否以管理员权限启动
        this.IsDataReport := true       ; 打开软件时是否访问 getstatus 上报
        this.IsMinStart := false        ; 是否最小化启动（常驻托盘）
        this.SoftBGColor := "f0f0f0"    ; 软件背景颜色 (6位HEX)
        this.BackImagePath := ""        ; §11 主界面背景图（全局配置，空=不启用；保存重启生效）
        this.Theme := "RMT_Light"       ; XAML 界面主题名称
        this.ShowSplitLine := false     ; 表格是否显示分割线
        this.ShowMacroGroups := false   ;默认隐藏宏列表左侧分组管理入口
        this.IsModalSubGui := true      ; 子窗口是否模态（阻止主窗口操作）
        this.TrayTipShown := false      ; 关闭到托盘的提示是否已显示过（只提示首次）

        ; ========== Tab 页签 ==========
        ; 表集合动态化：表定义（ID/Symbol/Name/Order）存于 MySoftData.TableInfo + 配置文件 [Tables] 段，
        ; 不再使用固定 TabNameArr/TabSymbolArr 平行数组
        this.TableIndex := 1            ; 当前显示的 Tab 页索引（1 基，UI 槽位，运行时同步）
        this.TabPosX := 0               ; Tab 组件左上角 X 坐标
        this.TabPosY := 0               ; Tab 组件左上角 Y 坐标
        ; §10 显示页签选项：symbol → 是否显示（隐藏仅显示效果，不影响触发）；非配置表恒显示
        this.TabVisibleMap := Map()

        ; ========== 热键绑定 ==========
        this.IsSuspend := false         ; 软件休眠状态
        this.SuspendHotkey := "!p"      ; 休眠快捷键（Alt+P）
        this.IsPause := false           ; 暂停所有宏状态
        this.PauseHotkey := "!i"        ; 暂停快捷键（Alt+I）
        this.KillMacroHotkey := "!k"    ; 终止所有宏快捷键（Alt+K）
        ; 输入弹窗「按住说话」：只在弹窗获得焦点时生效，不是全局热键。
        ; 值取单键（AHK 键名，如 LAlt / RAlt / F2），默认左 Alt。
        this.VoiceInputHotkey := ""

        ; ========== 数值浮动选项 ==========
        this.HoldFloat := 0             ; 点击持续时间浮动 (%)
        this.PreIntervalFloat := 0      ; 每次执行前间隔浮动 (%)
        this.IntervalFloat := 0         ; 指令间隔浮动 (%)
        this.CoordXFloat := 0           ; 坐标 X 浮动 (px)
        this.CoordYFloat := 0           ; 坐标 Y 浮动 (px)

        ; ========== 多线程设置 ==========
        this.MutiThreadNum := -1        ; 多线程数 (-1 = 动态调整)
        this.DynamicCorePoolSize := 3   ; 动态模式核心池大小
        this.ElasticTimeout := 30       ; 弹性 Worker 超时 (秒)
        this.MacroStopType := 1         ; 宏终止方式 (1=智能终止, 2=强制终止)
        this.TranslateTimeoutMs := 30000 ; 翻译请求全局超时（毫秒）
        this.TranslateEngine := "Index-Translate 2B"
        this.TranslateDevice := "自动"
        this.TranslateTarget := "简体中文"
        this.TranslateTargetCustom := ""
        this.TranslateGlossary := "[]"

        ; ========== 按键选项 ==========
        this.KeyDownDownType := 1       ; 按下时按下处理 (1=自动松开, 2=忽略重复按下, 3=允许重复按下)
        this.AutoLoosenModifier := true ; 组合键触发前自动松开修饰键
        this.ContinuousTrigger := true  ; 按住触发键可连续触发（关则需松开后再触发）

        ; ========== 屏幕截图 ==========
        this.ScreenShotType := 3        ; 截图方式 (1=微软截图, 2=RMT截图, 3=SC截图)
        this.SearchImageAdaptive := false ; 图片识别自适应（仅 OpenCV）
        this.SearchImageType := 1       ; 图片识别模型 (1=OpenCV, 2=RMT搜图)，搜图指令统一使用该值
        this.CheckForeground := false   ; 是否仅前台窗口运行宏
        this.BGMouseCursor := false     ; 后台鼠标操作时显示虚拟光标

        ; ========== 字体/语言 ==========
        this.FontType := "微软雅黑"     ; 软件字体名称
        this.FontSize := 15             ; 固定设计字号，保留内部字体接口
        this.UiScale := 110             ; 界面整体缩放百分比
        this.FontList := []             ; 系统可用字体列表
        this.Lang := "简中"             ; 当前语言
        this.LangArr := []              ; 可用语言列表

        ; ========== 手柄 ==========
        this.JoyType := "ViGEm-Xbox"    ; 宏手柄输出驱动及设备类型；兼容旧 Xbox/DS4 配置
        this.TriggerJoyType := "Xbox"   ; 手柄映射 (Xbox/PS5)，触发键、按键指令、按键检测、手柄检测等所有手柄按键名称显示统一使用此设置
        this.JoyLtRtAsButton := true    ; LT/RT 按键化：编辑器当按键处理；关闭则当扳机轴处理

        ; ========== 宏编辑器 ==========
        ; 新建空宏时的首选编辑器：1=逻辑树，2=图形节点
        this.PreferredMacroEditor := 1
        this.SharedCopy := false        ; 逻辑树编辑器右键菜单显示「共享复制」（原样复制，不重新分配序列号）
        this.RemarkAutoType := 2        ; 指令备注自动生成 (1=不生成, 2=自动生成, 3=覆盖生成)
        ; §14.5 / IDE 式调试：逻辑树调试热键（可在 设置→快捷键 中修改，不再固定 F5/F6）
        this.DebugRunHotkey := "f5"     ; 继续
        this.DebugStepHotkey := "f11"   ; 步入

        ; ========== 提示选项 ==========
        this.NoVariableTip := false     ; 未找到变量时是否弹窗提醒
        this.BusinessLog := true        ; 宏执行通道开关（Log\Macro：宏运行流水）

        ; ========== 日志与错误（C 项阶段5）==========
        this.SysLogMinLevel := "warn,error" ; 系统日志写入级别（软件通道），逗号分隔
        this.LogChannelLevels := ""     ; 各日志通道级别（channel=levels;…，空=用默认）
        this.LogWarnMode := 1           ; 警告提示方式 0=不提示 1=气泡 2=弹窗
        this.LogErrorMode := 2          ; 错误提示方式 0=不提示 1=气泡 2=弹窗

        ; ========== §23 网络触发（HTTP/Webhook）==========
        this.NetworkPort := 16888       ; HTTP 监听端口（默认 16888；仅绑定 127.0.0.1，不自动换端口）

        ; ========== AI 助手（OpenAI 兼容）==========
        this.AiApiKey := ""
        this.AiApiBaseUrl := "https://api.openai.com/v1"
        this.AiProvider := "openai"     ; openai/deepseek/.../custom
        this.AiModel := ""
        this.AiModelList := ""          ; 逗号分隔的候选模型 id
        this.AiAccessMode := 2          ; 1=只读 2=工作区 3=完全访问
        this.AiMcpEnabled := false      ; 旧MCP暂停期间默认停用，修复后可启用
        this.AiMcpServerPath := ""      ; 空=软件自带RMTMcps.exe
        this.AiApprovalMode := 3        ; 指令审批固定为完全访问。
        this.AiPanelWidth := 380        ; 扩展面板宽度（应用保存后记住）
        this.LogicTreeBranchSplit := false  ; 逻辑树真假分支左右分栏

        ; ========== 菜单轮盘 ==========
        this.FixedMenuWheel := false    ; 是否固定菜单轮盘位置
        this.MenuWheelSelectMode := 2   ; 轮盘选择模式 (1=点击选择, 2=划线选择)
        this.MenuWheelShowTooltip := false  ; 是否显示扇区名称
        this.MenuWheelScale := 100      ; 轮盘大小 (百分比, 50~200)
        this.CurMenuWheelIndex := -1    ; 当前显示的菜单轮盘索引

        ; ========== 统一主题颜色（轮盘/浮窗/指令显示） ==========
        ; 扩展与缺键回退见 AppThemeUtil 文件头约定；DefaultThemeKey=Default
        this.AppTheme := "Default"
        this.ThemeColors := Map()       ; Key→#ARGB，加载后应含 ColorDefs 全部项

        ; ========== 界面浮窗 ==========
        for key, value in MacroStatusSettings.Defaults()
            this.%key% := value
        this.UIPanelShowOnActive := true    ; 界面激活时默认显示浮窗
        this.UIPanelTitleBg := "#FF8B4513"   ; 标题背景 (由主题同步)
        this.UIPanelTitleText := "#FFFFFFFF" ; 标题文本 (由主题同步)
        this.UIPanelBtnColor := "#FFDAA520"  ; 按钮背景 (由主题同步)
        this.UIPanelBtnText := "#FF5C3317"  ; 按钮文本 (由主题同步)
        this.UIPanelFontColor := "#FF5C3317" ; 兼容旧字段，等同按钮文本
        this.UIPanelBgColor := "#C0FFE4B5"   ; 内容背景 (由主题同步)
        this.UIPanelBtnHeight := 34          ; 按钮高度
        this.UIPanelFontSize := 12           ; 按钮字体大小
        this.UIPanelBtnWidth := 80           ; 按钮宽度
        this.UIPanelCols := 3                ; 每行按钮个数
        this.UIPanelBall := ""               ; 处于「悬浮球」收起态的面板（逗号分隔的 fold 键）
        this.UIPanelBallPos := ""            ; 各悬浮球位置（key=x,y;key2=x,y）
        this.UIPanelPos := ""                ; 各展开面板的位置（key=x,y;key2=x,y），手动拖过才记

        ; ========== 倒计时浮层 ==========
        this.CountDownFontSize := 15        ; 倒计时字体大小
        this.CountDownAlpha := 70           ; 倒计时透明度 (0=全透明，100=不透明)
        this.CountDownStyle := 2            ; 1时分秒 2智能 3秒
        this.CountDownPadZero := true       ; 补零（仅秒不补）

        ; ========== CMD 指令提示窗口 ==========
        this.CMDTip := false            ; 是否显示指令提示
        this.CMDWidth := GetDefaultCMDTipWidth()  ; 宏监视器窗口宽度（物理像素）
        this.CMDHeight := 420           ; CMD 窗口高度
        this.CMDPosX := GetDefaultCMDTipX(this.CMDWidth)  ; 默认主屏右上角
        this.CMDPosY := GetDefaultCMDTipY()               ; CMD 窗口 Y 坐标
        this.CMDBGColor := "FFF8DC"     ; CMD 窗口背景色 (6位RGB，由主题同步)
        this.CMDRunBGColor := "90CAF9"  ; CMD 运行中背景色 (由主题同步)
        this.CMDShowKeys := true        ; 宏监视器显示当前按键
        this.CMDTransparency := 50      ; CMD 背景透明度 (0=不透明，100=完全透明)
        this.CMDFontSize := "12"        ; CMD 字体大小
        this.CMDFontColor := "5C3317"   ; CMD 字体颜色 (由主题同步)
        this.LogDir := ""               ; 日志目录（空=软件所在目录\Log，相对路径，换文件夹后自动跟着走）
        this.ShowL2dMascot := false     ; 独立进程看板娘（不进 RMT.dll / XAML 守护进程）
        this.L2dMascotHotkey := ""      ; 显示/隐藏看板娘快捷键（空=不绑定）
        ; ========== 宏提示音文件 ==========
        this.StartTipAudio := ""        ; 开始提示音文件路径（空=内置 Audio\\Start.wav）
        this.EndTipAudio := ""          ; 结束提示音文件路径（空=内置 Audio\\End.wav）
        this.StopTipAudio := ""         ; 终止提示音文件路径（空=内置 Audio\\Stop.wav）

        ; ========== 变量监视器 ==========
        this.IsOpenListenVar := false
        this.ListenVarPos := ""
        this.VarMonitorCollapsed := false
        this.VarFloatPos := ""
        this.VarListenTop := true       ; 变量监视器窗口是否置顶（默认置顶）
        this.VarListenInteractive := false ; 默认鼠标穿透，启用后支持双击修改变量。
        this.VarListenWidth := 400      ; 监视器窗口宽度
        this.VarListenHeight := 420     ; 监视器窗口高度
        this.VarListenTransparency := 50 ; 背景透明度，文字保持不透明

        ; ========== 框选相关 ==========
        this.SelectAreaAction := ""     ; 框选完成回调（显示框选范围）
        this.GetAreaAction := ""        ; 获取区域回调（不显示框选范围，用于系统截图）
        this.StartAreaPosX := ""        ; 框选起点 X 坐标
        this.StartAreaPosY := ""        ; 框选起点 Y 坐标

        ; ============================================================
        ; 以下为原 ToolCheckInfo 字段 — 工具检测 / 录制 / OCR
        ; ============================================================

        ; ---------- 工具检测：热键 ----------
        this.ToolCheckHotKey := "!o"        ; 鼠标信息检测快捷键（Alt+O）
        this.ToolRecordMacroHotKey := "!r"  ; 指令录制快捷键（Alt+R）
        for def in ToolShortcutDefs()
            this.%def.f% := ""

        ; ---------- 工具检测：实时信息 ----------
        this.IsToolCheck := false       ; 鼠标信息检测开关
        this.PosStr := ""               ; 当前鼠标坐标字符串
        this.WinPosStr := ""            ; 当前窗口坐标字符串
        this.WinOriginStr := ""         ; 鼠标所在窗口外框左上角的屏幕坐标
        this.WinSizeStr := ""           ; 鼠标所在窗口完整尺寸（含标题栏和边框）
        this.ProcessName := ""          ; 鼠标所在窗口进程名
        this.ProcessTile := ""          ; 鼠标所在窗口标题
        this.ProcessPid := ""           ; 鼠标所在窗口 PID
        this.ProcessClass := ""         ; 鼠标所在窗口类名
        this.ProcessId := ""            ; 鼠标所在窗口 ID (HWND)
        this.Color := ""                ; 鼠标所在像素颜色 (HEX)

        ; ---------- 录制 ----------
        this.IsToolRecord := false      ; 指令录制开关
        this.IsTogStartRecord := false  ; 是否正在触发开始录制 (区分快捷键触发)
        this.IsTogEndRecord := false    ; 是否正在触发结束录制
        this.RecordLastTime := ""       ; 上一条录制指令的时间戳
        this.RecordMacroStr := ""       ; 录制结果的宏指令字符串
        this.RecordHoldKeyMap := Map()  ; 录制中按住的按键映射
        this.RecordInitialHoldMap := Map()  ; 录制开始时即已按住的按键（预采样基线）
        this.RecordHoldMuti := true     ; 录制时是否合并按住的多键
        this.RecordAutoLoosen := true   ; 录制时是否自动松开按键
        this.RecordKeyboard := true     ; 是否录制键盘
        this.RecordMouse := true        ; 是否录制鼠标
        this.RecordMouseTrail := true   ; 鼠标轨迹录制 (0=不录制, 1=关键点位, 2=关键点相对位移, 3=全量)
        this.RecordMouseTrailSpeed := 1 ; 鼠标轨迹录制速度
        this.RecordJoy := false         ; 是否录制手柄
        this.RecordJoyInterval := 100   ; 手柄录制间隔 (ms)
        this.RecordShowBorder := true   ; 录制时是否显示边框 (0=关闭, 1=开启)
        this.RecordBackground := false  ; 是否启用背景录制（录制操作转为后台指令）
        this.RecordBackgroundWin := "{宏设置窗口绑定}" ; 背景录制绑定的窗口联系方式

        ; ---------- OCR ----------
        this.OCRTypeValue := 1          ; OCR 引擎类型 (1=RapidOCR, 2=Tesseract OCR, 3=Windows OCR)
        this.RapidOcrModel := "tiny"
        this.TesseractOcrLanguage := ""
        this.WindowsOcrLanguage := "" ; 空值按 Windows 用户语言选择
    }
}

class SoftData {
    __New() {
        ; ========== 运行状态 ==========
        this.MacroRunningCount := 0     ;运行中的宏数量
        this.IsMacroWorking := false    ;宏正在运行

        ; ========== 外部库初始化状态 ==========
        this.IsLogitechInit := false    ;罗技按键初始化
        this.IsMouseControlInit := false ;MouseControl.dll 初始化

        ; ========== 临时提示 ==========
        this.ToolTipText := ""          ;临时提示文本
        this.ToolTipEndTime := ""       ;临时提示结束时间

        ; ========== 宏表格数据 ==========
        this.TableInfo := []            ;TableItem 表对象数组（顺序即显示顺序，元素为 TableItem）
        this.MacroGroups := Map("g1", "组1") ;跨所有宏表共用的管理分组
        this.MacroGroupOrder := ["g1"]
        this.MacroGroupSerial := 1
        this.MacroGroupsLoaded := false
        this.TableMap := Map()          ;TableID -> TableItem 快速索引（RebuildTableLocator 构建）
        this.GlobalItemMap := Map()     ;ItemID -> {TableID, Item} 全局条目索引（RebuildTableLocator 构建）

        ; ========== 按键映射 ==========
        ;特殊的按键，因为含有下划线，所有要特殊处理
        this.SpecialKeyMap := Map("Browser_Back", 0, "Browser_Forward", 0, "Browser_Refresh", 0, "Browser_Stop", 0,
            "Browser_Search", 0, "Browser_Favorites", 0, "Browser_Home", 0, "Volume_Mute", 0, "Volume_Down", 0,
            "Volume_Up", 0, "Media_Next", 0, "Media_Prev", 0, "Media_Stop", 0, "Media_Play_Pause", 0, "Launch_Mail", 0,
            "Launch_Media", 0, "Launch_App1", 0, "Launch_App2", 0, "Bright_Down", 0, "Bright_Up", 0)
        this.OnlyDownKeyMap := Map("WheelDown", 0, "WheelUp", 0, "Bright_Down", 0, "Bright_Up", 0, "None", 0)
        this.SpecialTableItem := TableItem()    ;特别的TableItem，用于编辑器模式测试指令

        ; ========== 连续触发按键 ==========
        ;这些按键不会重复触发按下的按键宏，特别标记特殊处理
        this.ContinueKeyMap := Map("LButton", "LButton", "~LButton", "LButton", "RButton", "RButton", "~RButton",
            "RButton", "MButton", "MButton", "~MButton", "MButton", "XButton1", "XButton1", "~XButton1", "XButton1",
            "XButton2", "XButton2", "~XButton2", "XButton2")
        this.ContinueIntervale := 50    ;连续触发间隔

        ; ========== 文件编码 ==========
        this.FileEncodingArr := ["ANSI", "GB2312", "GB18030", "BIG5", "UTF-8", "UTF-16"]

        ; ========== 数据缓存与变量 ==========
        this.DataCacheMap := Map()      ;指令缓存，减少读取文件的次数
        this.GlobalArrMap := Map()      ;UI下拉显示数组
        this.GlobalVariMap := Map()     ;UI下拉显示变量
        ; 共享内存组件缺失或初始化失败时退回本进程 Map：主界面仍能起来，
        ; 全局变量与数组在补齐 Plugins\ShmVar\ShmVar.dll 并重启前不与 Worker 共享。
        try {
            this.VariableMap := ShmVariableMap("RMT_Shared_Variables")
            this.ArrayMap := ShmArrayMap("RMT_Shared_Variables")
        } catch as e {
            this.VariableMap := Map()
            this.ArrayMap := Map()
            try RMTLogSys(RMT_LV_ERROR, "Startup", "ShmVariableMap | " e.Message "。全局变量与数组仅在本进程有效，主界面继续启动")
            try FlushRMTLogAsync()
        }
        this.TimeVarMap := Map()        ;记录时间变量
        this.HandleVarMap := Map()      ;窗口信息指令生成的句柄变量
        this.ControlVarMap := Map()     ;检测控件指令生成的控件变量
        this.DataFileMap := Map()       ;配置命令对应的文件路径
        this.DataClassMap := Map()      ;配置对应的数据类型

        ; ========== 指令提示（主进程与 Worker 共享） ==========
        this.CMDTip := false

        ; ========== 配置名称（Worker 用于文件路径解析） ==========
        this.CurSettingName := ""       ;当前配置名称

        ; ========== 热键绑定 ==========
        this.TriggerKeyMap := Map()     ;所有的按键宏，包括软件自身的快捷键

        ; ========== 手柄宏 ==========
        this.HasJoyMacro := false       ;含有手柄宏，手柄宏启动时需要初始化手柄（操作系统会提示，有点嘈）
        this.MacroTotalCount := 0       ;宏运行次数

        ; ========== 手柄映射 ==========
        this.JoyXboxToAhkMap := Map(
            "JoyA", "Joy1",
            "JoyB", "Joy2",
            "JoyX", "Joy3",
            "JoyY", "Joy4",
            "JoyLB", "Joy5",
            "JoyRB", "Joy6",
            "JoyLT", "JoyZMin",
            "JoyRT", "JoyZMax",
            "JoyLS", "Joy9",
            "JoyRS", "Joy10",
            "JoyBack", "Joy7",
            "JoyStart", "Joy8",
            "JoyPad", "Joy14",
            "JoyHome", "Joy13",
            "JoyDpadUp", "JoyPOV_0",
            "JoyDpadRight", "JoyPOV_9000",
            "JoyDpadDown", "JoyPOV_18000",
            "JoyDpadLeft", "JoyPOV_27000",
            "JoyAxisLXMin", "JoyXMin",
            "JoyAxisLXMax", "JoyXMax",
            "JoyAxisLYMin", "JoyYMin",
            "JoyAxisLYMax", "JoyYMax",
            "JoyAxisRXMin", "JoyUMin",
            "JoyAxisRXMax", "JoyUMax",
            "JoyAxisRYMin", "JoyRMin",
            "JoyAxisRYMax", "JoyRMax"
        )
        this.JoyPS5ToAhkMap := Map(
            "JoyA", "Joy1",      ; □ Square
            "JoyB", "Joy2",      ; × Cross
            "JoyX", "Joy3",      ; ○ Circle
            "JoyY", "Joy4",      ; △ Triangle
            "JoyLB", "Joy5",     ; L1
            "JoyRB", "Joy6",     ; R1
            "JoyLT", "JoyVMax",  ; PS5蓝牙L2在V轴     ; L2（数字按钮）
            "JoyRT", "JoyUMax",  ; PS5蓝牙R2在U轴     ; R2（数字按钮）
            "JoyLS", "Joy11",     ; 左摇杆按下（L3）
            "JoyRS", "Joy12",    ; 右摇杆按下（R3）
            "JoyBack", "Joy9",    ; Create
            "JoyStart", "Joy10",  ; Options
            "JoyPad", "Joy14",    ; 触摸板按压
            "JoyHome", "Joy13",   ; PS键
            "JoyDpadUp", "JoyPOV_0",
            "JoyDpadRight", "JoyPOV_9000",
            "JoyDpadDown", "JoyPOV_18000",
            "JoyDpadLeft", "JoyPOV_27000",
            "JoyAxisLXMin", "JoyXMin",
            "JoyAxisLXMax", "JoyXMax",
            "JoyAxisLYMin", "JoyYMin",
            "JoyAxisLYMax", "JoyYMax",
            "JoyAxisRXMin", "JoyUMin",
            "JoyAxisRXMax", "JoyUMax",
            "JoyAxisRYMin", "JoyRMin",
            "JoyAxisRYMax", "JoyRMax"
        )
        ; ========== 通用键名映射（与设备无关） ==========
        ; JoyN = 按物理位置编号的通用键名（与设备无关）
        ; Joy1=下, Joy2=右, Joy3=左, Joy4=上
        this.JoyToDispMap := Map(
            "Joy1", Map("Xbox", "A", "PS5", Chr(0xE711)),
            "Joy2", Map("Xbox", "B", "PS5", Chr(0xECCA)),
            "Joy3", Map("Xbox", "X", "PS5", Chr(0xE739)),
            "Joy4", Map("Xbox", "Y", "PS5", "△"),
            "Joy5", Map("Xbox", "LB", "PS5", "L1"),
            "Joy6", Map("Xbox", "RB", "PS5", "R1"),
            "Joy7", Map("Xbox", "LT", "PS5", "L2"),
            "Joy8", Map("Xbox", "RT", "PS5", "R2"),
            "Joy9", Map("Xbox", "LS", "PS5", "L3"),
            "Joy10", Map("Xbox", "RS", "PS5", "R3"),
            "Joy11", Map("Xbox", "Back", "PS5", "Crt"),
            "Joy12", Map("Xbox", "Start", "PS5", "Opt"),
            "Joy13", Map("Xbox", "XBOX", "PS5", "PS"),
            "Joy14", Map("Xbox", "Map", "PS5", "白板"),
            "AxisLXMin", Map("Xbox", "L←", "PS5", "L←"),
            "AxisLXMax", Map("Xbox", "L→", "PS5", "L→"),
            "AxisLYMin", Map("Xbox", "L↑", "PS5", "L↑"),
            "AxisLYMax", Map("Xbox", "L↓", "PS5", "L↓"),
            "AxisRXMin", Map("Xbox", "R←", "PS5", "R←"),
            "AxisRXMax", Map("Xbox", "R→", "PS5", "R→"),
            "AxisRYMin", Map("Xbox", "R↑", "PS5", "R↑"),
            "AxisRYMax", Map("Xbox", "R↓", "PS5", "R↓"),
            "AxisLT", Map("Xbox", "LT", "PS5", "L2"),
            "AxisRT", Map("Xbox", "RT", "PS5", "R2"),
            "DpadUp", Map("Xbox", "↑", "PS5", "↑"),
            "DpadDown", Map("Xbox", "↓", "PS5", "↓"),
            "DpadLeft", Map("Xbox", "←", "PS5", "←"),
            "DpadRight", Map("Xbox", "→", "PS5", "→")
        )
        ; 物理原始键名 → 通用键名（Xbox）
        this.PhysToXboxJoyMap := Map(
            "Joy1", "Joy1",
            "Joy2", "Joy2",
            "Joy3", "Joy3",
            "Joy4", "Joy4",
            "Joy5", "Joy5",
            "Joy6", "Joy6",
            "Joy7", "Joy11",
            "Joy8", "Joy12",
            "Joy9", "Joy9",
            "Joy10", "Joy10",
            "Joy13", "Joy13",
            "Joy14", "Joy14",
            "JoyZMin", "AxisLT",
            "JoyZMax", "AxisRT",
            "JoyPOV_0", "DpadUp",
            "JoyPOV_9000", "DpadRight",
            "JoyPOV_18000", "DpadDown",
            "JoyPOV_27000", "DpadLeft",
            "JoyXMin", "AxisLXMin",
            "JoyXMax", "AxisLXMax",
            "JoyYMin", "AxisLYMin",
            "JoyYMax", "AxisLYMax",
            "JoyUMin", "AxisRXMin",
            "JoyUMax", "AxisRXMax",
            "JoyRMin", "AxisRYMin",
            "JoyRMax", "AxisRYMax"
        )
        ; 物理原始键名 → 通用键名（PS5 蓝牙/DI）
        ; 按物理位置映射：Joy1=下, Joy2=右, Joy3=左, Joy4=上
        this.PhysToPS5JoyMap := Map(
            "Joy1", "Joy3",   ; □(左) → 左位置
            "Joy2", "Joy1",   ; ×(下) → 下位置
            "Joy3", "Joy2",   ; ○(右) → 右位置
            "Joy4", "Joy4",   ; △(上) → 上位置
            "Joy5", "Joy5",
            "Joy6", "Joy6",
            "Joy7", "Joy7",
            "Joy8", "Joy8",
            "Joy9", "Joy11",
            "Joy10", "Joy12",
            "Joy11", "Joy9",
            "Joy12", "Joy10",
            "Joy13", "Joy13",
            "Joy14", "Joy14",
            "JoyPOV_0", "DpadUp",
            "JoyPOV_9000", "DpadRight",
            "JoyPOV_18000", "DpadDown",
            "JoyPOV_27000", "DpadLeft",
            "JoyXMin", "AxisLXMin",
            "JoyXMax", "AxisLXMax",
            "JoyYMin", "AxisLYMin",
            "JoyYMax", "AxisLYMax",
            "JoyZMin", "AxisRXMin",
            "JoyZMax", "AxisRXMax",
            "JoyRMin", "AxisRYMin",
            "JoyRMax", "AxisRYMax",
            "JoyUMin", "AxisRT",
            "JoyUMax", "AxisRT",
            "JoyVMin", "AxisLT",
            "JoyVMax", "AxisLT"
        )
        ; 通用键名 → 物理原始键名（Xbox，用于执行/绑定）
        this.JoyToXboxPhysMap := Map(
            "Joy1", "Joy1",   "Joy2", "Joy2",   "Joy3", "Joy3",   "Joy4", "Joy4",
            "Joy5", "Joy5",   "Joy6", "Joy6",   "Joy7", "JoyZMin", "Joy8", "JoyZMax",
            "Joy9", "Joy9",   "Joy10", "Joy10",  "Joy11", "Joy7",  "Joy12", "Joy8",
            "Joy13", "Joy13", "Joy14", "Joy14",
            "AxisLT", "JoyZMin", "AxisRT", "JoyZMax",
            "AxisLXMin", "JoyXMin", "AxisLXMax", "JoyXMax",
            "AxisLYMin", "JoyYMin", "AxisLYMax", "JoyYMax",
            "AxisRXMin", "JoyUMin", "AxisRXMax", "JoyUMax",
            "AxisRYMin", "JoyRMin", "AxisRYMax", "JoyRMax",
            "DpadUp", "JoyPOV_0", "DpadDown", "JoyPOV_18000",
            "DpadLeft", "JoyPOV_27000", "DpadRight", "JoyPOV_9000"
        )
        ; 通用键名 → 物理原始键名（PS5，用于执行/绑定）
        this.JoyToPS5PhysMap := Map(
            "Joy1", "Joy2",   "Joy2", "Joy3",   "Joy3", "Joy1",   "Joy4", "Joy4",
            "Joy5", "Joy5",   "Joy6", "Joy6",   "Joy7", "Joy7",   "Joy8", "Joy8",
            "Joy9", "Joy11",  "Joy10", "Joy12", "Joy11", "Joy9",  "Joy12", "Joy10",
            "Joy13", "Joy13", "Joy14", "Joy14",
            "AxisLT", "JoyVMin", "AxisRT", "JoyUMin",
            "AxisLXMin", "JoyXMin", "AxisLXMax", "JoyXMax",
            "AxisLYMin", "JoyYMin", "AxisLYMax", "JoyYMax",
            "AxisRXMin", "JoyZMin", "AxisRXMax", "JoyZMax",
            "AxisRYMin", "JoyRMin", "AxisRYMax", "JoyRMax",
            "DpadUp", "JoyPOV_0", "DpadDown", "JoyPOV_18000",
            "DpadLeft", "JoyPOV_27000", "DpadRight", "JoyPOV_9000"
        )

        ; 手柄按键统一按 Xbox 友好键名存盘；显示时按当前类型（宏手柄类型/手柄类型）映射显示名
        this.JoyBtnDisplayMap := Map(
            "JoyA", Map("Xbox", "A", "PS5", Chr(0xE711)),
            "JoyB", Map("Xbox", "B", "PS5", Chr(0xECCA)),
            "JoyX", Map("Xbox", "X", "PS5", Chr(0xE739)),
            "JoyY", Map("Xbox", "Y", "PS5", "△"),
            "JoyLB", Map("Xbox", "LB", "PS5", "L1"),
            "JoyRB", Map("Xbox", "RB", "PS5", "R1"),
            "JoyLT", Map("Xbox", "LT", "PS5", "L2"),
            "JoyRT", Map("Xbox", "RT", "PS5", "R2"),
            "JoyLS", Map("Xbox", "LS", "PS5", "L3"),
            "JoyRS", Map("Xbox", "RS", "PS5", "R3"),
            "JoyBack", Map("Xbox", "Back", "PS5", "Crt"),
            "JoyStart", Map("Xbox", "Start", "PS5", "Opt"),
            "JoyPad", Map("Xbox", "Map", "PS5", "白板"),
            "JoyHome", Map("Xbox", "XBOX", "PS5", "PS"),
            "JoyDpadUp", Map("Xbox", "上", "PS5", "上"),
            "JoyDpadDown", Map("Xbox", "下", "PS5", "下"),
            "JoyDpadLeft", Map("Xbox", "左", "PS5", "左"),
            "JoyDpadRight", Map("Xbox", "右", "PS5", "右")
        )
        ; 手柄按钮统一存盘的 Xbox 友好键名列表（显示时按类型映射；无 Xbox 对应项时直接存原名）
        this.JoyBtnKeys := ["JoyA", "JoyB", "JoyX", "JoyY", "JoyLB", "JoyRB", "JoyLT", "JoyRT",
            "JoyLS", "JoyRS", "JoyBack", "JoyStart", "JoyHome", "JoyPad"]
        this.JoyAhkToXboxMap := Map(
            "Joy1", "JoyA",
            "Joy2", "JoyB",
            "Joy3", "JoyX",
            "Joy4", "JoyY",
            "Joy5", "JoyLB",
            "Joy6", "JoyRB",
            "JoyZMin", "JoyLT",
            "JoyZMax", "JoyRT",
            "Joy9", "JoyLS",
            "Joy10", "JoyRS",
            "Joy7", "JoyBack",
            "Joy8", "JoyStart",
            "JoyPOV_0", "JoyDpadUp",
            "JoyPOV_9000", "JoyDpadRight",
            "JoyPOV_18000", "JoyDpadDown",
            "JoyPOV_27000", "JoyDpadLeft",
            "JoyXMin", "JoyAxisLXMin",
            "JoyXMax", "JoyAxisLXMax",
            "JoyYMin", "JoyAxisLYMin",
            "JoyYMax", "JoyAxisLYMax",
            "JoyUMin", "JoyAxisRXMin",
            "JoyUMax", "JoyAxisRXMax",
            "JoyRMin", "JoyAxisRYMin",
            "JoyRMax", "JoyAxisRYMax"
        )
        ; PS5 原生 DI（蓝牙/有线）：和 Xbox 映射不同
        ; JoyZ/R=右摇杆, JoyU=R2扳机, JoyV=L2扳机
        this.JoyAhkToPS5Map := Map(
            "Joy1", "JoyX",
            "Joy2", "JoyA",
            "Joy3", "JoyB",
            "Joy4", "JoyY",
            "Joy5", "JoyLB",
            "Joy6", "JoyRB",
            "Joy7", "JoyLT",
            "Joy8", "JoyRT",
            "Joy9", "JoyBack",
            "Joy10", "JoyStart",
            "Joy11", "JoyLS",
            "Joy12", "JoyRS",
            "Joy13", "JoyHome",
            "Joy14", "JoyPad",
            "JoyPOV_0", "JoyDpadUp",
            "JoyPOV_9000", "JoyDpadRight",
            "JoyPOV_18000", "JoyDpadDown",
            "JoyPOV_27000", "JoyDpadLeft",
            "JoyXMin", "JoyAxisLXMin",
            "JoyXMax", "JoyAxisLXMax",
            "JoyYMin", "JoyAxisLYMin",
            "JoyYMax", "JoyAxisLYMax",
            "JoyZMin", "JoyAxisRXMin",
            "JoyZMax", "JoyAxisRXMax",
            "JoyRMin", "JoyAxisRYMin",
            "JoyRMax", "JoyAxisRYMax",
            "JoyUMin", "JoyRT",
            "JoyUMax", "JoyRT",
            "JoyVMin", "JoyLT",
            "JoyVMax", "JoyLT"
        )
    }

    ; 物理原始键名 → 通用键名
    GetPhysToJoyMap() {
        joyType := MainSoftData.JoyType
        if (RmtJoyOutputIsPS(joyType))
            return this.PhysToPS5JoyMap
        return this.PhysToXboxJoyMap
    }

    ; 通用键名 → 物理原始键名（用于执行/绑定）
    GetJoyToPhysMap() {
        joyType := MainSoftData.JoyType
        if (RmtJoyOutputIsPS(joyType))
            return this.JoyToPS5PhysMap
        return this.JoyToXboxPhysMap
    }

    ; 通用键名 → 显示名
    GetJoyNDisplayName(btnKey) {
        joyType := MainSoftData.TriggerJoyType
        if (this.JoyToDispMap.Has(btnKey)) {
            labelMap := this.JoyToDispMap[btnKey]
            return labelMap.Has(joyType) ? labelMap[joyType] : labelMap["Xbox"]
        }
        return btnKey
    }

    ; 旧映射保留兼容
    GetJoyToAhkMap() {
        joyType := MainSoftData.JoyType
        if (RmtJoyOutputIsPS(joyType))
            return this.JoyPS5ToAhkMap
        return this.JoyXboxToAhkMap
    }

    ; 通用键名 → 友好键名（宏指令按键段统一转换：按钮/摇杆/方向键/扳机）
    GetJoyFriendlyKey(keyName) {
        static genericToFriendly := Map(
            "Joy1", "JoyA", "Joy2", "JoyB", "Joy3", "JoyX", "Joy4", "JoyY",
            "Joy5", "JoyLB", "Joy6", "JoyRB", "Joy7", "JoyLT", "Joy8", "JoyRT",
            "Joy9", "JoyLS", "Joy10", "JoyRS", "Joy11", "JoyBack", "Joy12", "JoyStart",
            "Joy13", "JoyHome", "Joy14", "JoyPad",
            "AxisLXMin", "JoyAxisLXMin", "AxisLXMax", "JoyAxisLXMax",
            "AxisLYMin", "JoyAxisLYMin", "AxisLYMax", "JoyAxisLYMax",
            "AxisRXMin", "JoyAxisRXMin", "AxisRXMax", "JoyAxisRXMax",
            "AxisRYMin", "JoyAxisRYMin", "AxisRYMax", "JoyAxisRYMax",
            "AxisLT", "JoyLT", "AxisRT", "JoyRT",
            "DpadUp", "JoyDpadUp", "DpadDown", "JoyDpadDown",
            "DpadLeft", "JoyDpadLeft", "DpadRight", "JoyDpadRight")
        return genericToFriendly.Has(keyName) ? genericToFriendly[keyName] : keyName
    }

    ; 指令字符串中的通用键名 → 友好键名（兼容旧 GUI）
    CmdJoyNToJoyFriendly(cmdStr) {
        if (cmdStr == "")
            return cmdStr
        paramArr := StrSplit(cmdStr, "_")
        if (paramArr.Length >= 2)
            paramArr[2] := this.GetJoyFriendlyKey(paramArr[2])
        result := ""
        for i, p in paramArr {
            if (i > 1)
                result .= "_"
            result .= p
        }
        return result
    }

    ; 旧：录制时 AHK 原始键名 → 友好名
    GetAhkToJoyMap() {
        joyType := MainSoftData.JoyType
        if (RmtJoyOutputIsPS(joyType))
            return this.JoyAhkToPS5Map
        return this.JoyAhkToXboxMap
    }

    GetJoyDisplayName(joyKey, joyType := "") {
        if (joyType == "")
            joyType := MainSoftData.TriggerJoyType
        displayMap := this.JoyBtnDisplayMap
        if (displayMap.Has(joyKey)) {
            labelMap := displayMap[joyKey]
            name := labelMap.Has(joyType) ? labelMap[joyType] : labelMap["Xbox"]
            if (name != "")
                return name
        }
        return joyKey
    }

    GetJoyBtnFontFamily(joyKey) {
        static face := Map("JoyA", true, "JoyB", true, "JoyX", true, "JoyY", true)
        if (face.Has(joyKey))
            return "Segoe Fluent Icons, Segoe MDL2 Assets, Segoe UI Symbol"
        return ""
    }

    ; 触发键显示/解析所需的手柄键名列表（按钮键 + 方向键/摇杆固定键名）
    GetJoyTriggerKeyList() {
        keys := ["JoyDpadUp", "JoyDpadDown", "JoyDpadLeft", "JoyDpadRight",
            "JoyAxisLXMin", "JoyAxisLXMax", "JoyAxisLYMin", "JoyAxisLYMax",
            "JoyAxisRXMin", "JoyAxisRXMax", "JoyAxisRYMin", "JoyAxisRYMax"]
        for k in this.JoyBtnKeys
            keys.Push(k)
        return keys
    }

    ; 将触发键字符串中的Joy键名转换为显示名（跟随手柄类型 TriggerJoyType）
    FormatJoyTriggerKey(triggerKey) {
        if (triggerKey == "")
            return ""
        result := triggerKey
        joyType := (MainSoftData.TriggerJoyType == "PS5" || MainSoftData.TriggerJoyType == "Xbox")
            ? MainSoftData.TriggerJoyType : "Xbox"
        ; 按键名称按词边界替换，避免 JoyA 命中 JoyAxisLXMin
        for key in this.GetJoyTriggerKeyList() {
            displayName := this.GetJoyDisplayName(key, joyType)
            if (displayName == key)
                continue
            needle := "(?<![A-Za-z0-9_])" RegExReplace(key, "([\\.^$|?*+()\[\]{}])", "\$1") "(?![A-Za-z0-9_])"
            result := RegExReplace(result, needle, displayName)
        }
        return result
    }

    ; 将显示名还原为内部Joy键名（反向映射，跟随手柄类型 TriggerJoyType）
    ParseJoyTriggerKey(displayStr) {
        if (displayStr == "")
            return ""
        result := displayStr
        joyType := (MainSoftData.TriggerJoyType == "PS5" || MainSoftData.TriggerJoyType == "Xbox")
            ? MainSoftData.TriggerJoyType : "Xbox"
        for key in this.GetJoyTriggerKeyList() {
            displayName := this.GetJoyDisplayName(key, joyType)
            if (displayName == key || displayName == "")
                continue
            result := StrReplace(result, displayName, key, , , 1)
        }
        return result
    }

    ; 手柄指令列表显示：按键组合用 ⎆，摇杆保持 LX:n；不加重手柄图标
    ; 按键指令中的 Joy 键名仍为 🎮显示名（只替换第二个 _ 段）
    FormatCmdJoyDisplay(cmdStr) {
        if (cmdStr == "")
            return cmdStr
        paramArr := StrSplit(cmdStr, "_")
        if (paramArr.Length >= 2) {
            cmdHead := GetCmdOnlyText(paramArr[1])
            if (cmdHead == GetLang("手柄") || cmdHead == GetLang("手柄检测")) {
                loop paramArr.Length - 1 {
                    idx := A_Index + 1
                    paramArr[idx] := this._FormatJoyShortToken(paramArr[idx])
                }
            } else {
                if InStr(cmdStr, "🎮")
                    return cmdStr
                keyPart := paramArr[2]
                ; 通用 JoyN / 轴名
                if (RegExMatch(keyPart, "^(Joy\d+|JoyAxisL?[XYZ]M(in|ax)|JoyAxisR[XYZ]M(in|ax)|JoyDpad(Up|Down|Left|Right|None)|AxisLT|AxisRT|AxisL?[XYZ]M(in|ax)|AxisR[XYZ]M(in|ax)|Dpad(Up|Down|Left|Right))$")) {
                    displayName := this.GetJoyNDisplayName(keyPart)
                    if (displayName != "" && displayName != keyPart)
                        keyPart := "🎮" displayName
                }
                ; 友好键名 JoyA / JoyO / JoyL1 等（宏按键指令）
                else if (InStr(keyPart, "Joy") == 1) {
                    keys := StrSplit(keyPart, "⎖")
                    newPart := ""
                    for i, k in keys {
                        if (i > 1)
                            newPart .= "⎖"
                        label := this.GetJoyDisplayName(k)
                        if (label != "" && label != k)
                            newPart .= "🎮" label
                        else
                            newPart .= k
                    }
                    keyPart := newPart
                }
                paramArr[2] := keyPart
            }
        }
        result := ""
        for i, p in paramArr {
            if (i > 1)
                result .= "_"
            result .= p
        }
        return result
    }

    _FormatJoyShortToken(token) {
        token := StrReplace(token, "🎮", "")
        typeWords := Map(GetLang("按下"), true, GetLang("松开"), true, GetLang("点击"), true)
        if (typeWords.Has(token) || IsNumber(token))
            return token
        if (RegExMatch(token, "^(LX|LY|RX|RY|LT|RT):(-?[0-9]+)$", &m)) {
            name := m[1]
            inn := JoyShortToInternal(name)
            if (inn != "") {
                label := this.GetJoyDisplayName(inn)
                if (label != "" && label != inn && label != name)
                    name := label
            }
            return name ":" m[2]
        }
        parts := StrSplit(StrReplace(token, "+", "⎖"), "⎖")
        out := ""
        for i, short in parts {
            if (i > 1)
                out .= "⎖"
            inn := JoyShortToInternal(short)
            if (inn != "") {
                label := this.GetJoyDisplayName(inn)
                out .= (label != "" && label != inn) ? label : short
            } else
                out .= short
        }
        return out
    }

    ; 从列表显示名还原为内部键名（手柄指令去图标、⎖→+；按键指令还原 🎮）
    ParseCmdJoyDisplay(displayStr) {
        if (displayStr == "")
            return displayStr
        paramArr := StrSplit(displayStr, "_")
        cmdHead := paramArr.Length >= 1 ? GetCmdOnlyText(paramArr[1]) : ""
        if (cmdHead == GetLang("手柄")) {
            loop paramArr.Length - 1 {
                idx := A_Index + 1
                paramArr[idx] := this._ParseJoyShortToken(paramArr[idx])
            }
        } else if (paramArr.Length >= 2 && InStr(paramArr[2], "🎮")) {
            keyPart := paramArr[2]
            global MainSoftData
            joyType := MainSoftData.TriggerJoyType
            ; 优先：按钮友好键名（JoyA 等，按当前 JoyType 显示）
            for btnKey in this.JoyBtnKeys {
                disp := this.GetJoyDisplayName(btnKey, joyType)
                if (disp == "")
                    continue
                ; 词边界匹配，避免 "B" 命中 "Back"、"X" 命中 "XBOX" 等前缀误匹配
                needle := "🎮" RegExReplace(disp, "([\\.^$|?*+()\[\]{}])", "\$1") "(?![A-Za-z0-9])"
                if (RegExMatch(keyPart, needle)) {
                    keyPart := btnKey
                    break
                }
            }
            ; 回退：通用 JoyN 显示名
            if (InStr(keyPart, "🎮")) {
                for btnKey, labelMap in this.JoyToDispMap {
                    disp := labelMap.Has(joyType) ? labelMap[joyType] : labelMap["Xbox"]
                    if (disp == "")
                        continue
                    needle := "🎮" RegExReplace(disp, "([\\.^$|?*+()\[\]{}])", "\$1") "(?![A-Za-z0-9])"
                    if (RegExMatch(keyPart, needle)) {
                        keyPart := btnKey
                        break
                    }
                }
            }
            paramArr[2] := keyPart
        } else {
            return displayStr
        }
        result := ""
        for i, p in paramArr {
            if (i > 1)
                result .= "_"
            result .= p
        }
        return result
    }

    _ParseJoyShortToken(token) {
        global MainSoftData
        typeWords := Map(GetLang("按下"), true, GetLang("松开"), true, GetLang("点击"), true)
        if (typeWords.Has(token) || IsNumber(token))
            return token
        token := StrReplace(token, "🎮", "")
        if (RegExMatch(token, "^(.+):(-?[0-9]+)$", &am)) {
            name := am[1]
            if (RegExMatch(name, "^(LX|LY|RX|RY|LT|RT)$"))
                return name ":" am[2]
            for axis in ["LT", "RT"] {
                inn := JoyShortToInternal(axis)
                for jt in ["Xbox", "PS5"] {
                    if (this.GetJoyDisplayName(inn, jt) == name)
                        return axis ":" am[2]
                }
            }
        }
        static legacyPs5 := Map(
            "×", "A", "✕", "A", Chr(0xE711), "A", Chr(0xE8BB), "A",
            "○", "B", Chr(0xE91F), "B", Chr(0xECCA), "B", Chr(0x25CB), "B",
            "□", "X", Chr(0xE739), "X", Chr(0x25A1), "X",
            "△", "Y", "▲", "Y", Chr(0xE0E5), "Y", Chr(0xE814), "Y", Chr(0xF0E0), "Y", Chr(0xF365), "Y", Chr(0xF138), "Y", Chr(0xF13A), "Y", Chr(0xEA82), "Y", Chr(0x25B3), "Y", Chr(0xE768), "Y")
        parts := StrSplit(StrReplace(token, "+", "⎖"), "⎖")
        out := ""
        for i, part in parts {
            if (i > 1)
                out .= "+"
            mapped := ""
            if (legacyPs5.Has(part))
                mapped := legacyPs5[part]
            if (mapped == "") {
                for btnKey in this.JoyBtnKeys {
                    for jt in ["Xbox", "PS5"] {
                        disp := this.GetJoyDisplayName(btnKey, jt)
                        if (disp != "" && disp == part) {
                            mapped := JoyInternalToShort(btnKey)
                            break 2
                        }
                    }
                }
            }
            if (mapped == "") {
                inn := JoyShortToInternal(part)
                mapped := (inn != "") ? part : part
            }
            out .= mapped
        }
        return out
    }
}

class KeyboardData {
    __New() {
        this.NodeSerial := 0
        this.KeyName := ""
        this.StartTime := 0
        this.EndTime := 0
        this.StartPos := []
        this.EndPos := []
    }

    Span() {
        return this.EndTime - this.StartTime
    }
}

class RecordNodeData {
    __New() {
        this.StartTime := 0
        this.EndTime := 0
    }

    Span() {
        return this.EndTime - this.StartTime
    }
}

class MoveData {
    __New() {
        this.EndPosX := 0
        this.EndPosY := 0
        this.NodeSerial := 0
    }
}

; 设置-系统-图片识别模型：1 OpenCV  2 RMT搜图；搜图指令统一使用该值
SearchImageDefaultType() {
    v := 1
    try {
        if (IsSet(MainSoftData) && MainSoftData.HasProp("SearchImageType") && IsNumber(MainSoftData.SearchImageType))
            v := Integer(MainSoftData.SearchImageType)
    }
    return RuntimeChoice.Code("SearchImageType", v)
}

class SearchData {
    __New() {
        this.SerialStr := ""
        this.ConfigName := Format("{}*{}_{}", A_ScreenWidth, A_ScreenHeight, GetLang("全屏"))
        this.SearchType := "屏幕图片"        ;屏幕图片 屏幕颜色 屏幕文本 窗口图片 窗口颜色 窗口文本
        this.WinInfo := "{宏设置窗口绑定}"          ;窗口信息
        this.SearchColor := "FFFFFF"
        this.SearchText := GetLang("检索文本")
        this.SearchImagePath := ""
        this.Similar := 90 ; 图片搜索模糊匹配度100  - 50
        this.MultiPointData := []   ;多点找图：模板相对坐标与取样颜色
        this.MultiPointSeedData := []
        this.SuperMultiPointSeedData := []
        this.SuperMultiPointIgnoreData := ""
        this.MultiPointTolerance := 8
        this.SuperMultiPointTolerance := 8
        this.MultiPointMode := ""
        this.OCRType := 1   ;1中文  2英文
        this.OcrEngine := ""
        this.SearchImageType := SearchImageDefaultType() ; 1 OpenCV  2 RMT搜图
        this.ColorMatch := 0 ; OpenCV 图片匹配是否比较颜色，独立于相似度
        this.StartPosX := 0
        this.StartPosY := 0
        this.EndPosX := A_ScreenWidth
        this.EndPosY := A_ScreenHeight
        this.SearchCount := 1
        this.SearchInterval := 1000
        this.MouseActionType := "移动至目标"   ;无动作 移动至目标 移动至目标点击1次 移动至目标点击2次
        this.Speed := 90
        this.ClickCount := 1
        this.ConfigArr := []    ;配置数组，不同的分辨率
        this.TrueMacro := ""
        this.FalseMacro := ""
        this.ResultToggle := 0
        this.ResultSaveName := GetLang("搜索结果")
        this.TrueValue := 1
        this.FalseValue := 0
        this.CoordToogle := 0
        this.CoordXName := GetLang("坐标X")
        this.CoordYName := GetLang("坐标Y")
        ; §15.1 多目标：-1=所有目标都满足，>=1=自定义满足个数
        this.SatisfyCount := -1
        ; §15.1 多目标数组（每项 = 单目标配置对象，字段同上方单目标字段）
        this.SearchTargetArr := []
    }

}

class SearchComboData extends SearchData {
    __New() {
        super.__New()
        target := {}
        for name, value in SearchData().OwnProps()
            target.%name% := value
        this.SearchTargetArr := [target]
    }
}

class SearchAllData extends SearchData {
    __New() {
        super.__New()
        this.AllSaveName := "Coords"
        this.AllSort := "上下左右"
        this.MouseActionType := "无动作"
    }
}

class ScreenShotData {
    __New() {
        this.SerialStr := ""
        this.ScreenShotType := "屏幕抓图"        ;屏幕抓图 窗口抓图
        this.WinInfo := "{宏设置窗口绑定}"              ;窗口信息（窗口抓图时使用）
        this.StartPosX := 0
        this.StartPosY := 0
        this.EndPosX := A_ScreenWidth
        this.EndPosY := A_ScreenHeight
        this.NameType := "固定名称"      ;固定=Shot加指令序号，默认=序号自增
        this.ToClipboard := 0          ;同时将截图复制到剪切板
        this.ResultSaveName := "ImgPath"  ;结果变量名
    }

}

class CompareData {
    __New() {
        this.ConditionOperandsVersion := 1
        this.ToggleArr := [1]
        this.NameArr := ["{Value1}"]
        this.CompareTypeArr := ["大于"]  ;大于 大于等于 等于 小于等于 小于 字符包含 变量存在 正则匹配 不等于
        this.VariableArr := ["{Target1}"]
        this.TrueControlType := "无"   ;流程控制：无 循环-跳过本轮 循环-跳出 分支-跳出
        this.FalseControlType := "无"   ;流程控制：1无 2循环-跳过本轮 3循环-跳出 4分支-跳出
        this.TrueMacro := ""
        this.FalseMacro := ""
        this.SaveToggle := 0
        this.SaveName := GetLang("结果")
        this.TrueValue := 1
        this.FalseValue := 0
        this.LogicalType := "且"
    }
}

class CompareProData {
    __New() {
        this.ConditionOperandsVersion := 1
        this.VariNameArr := [["{Value1}"], ["{Value2}"]]
        this.CompareTypeArr := [["等于"], ["等于"]]  ;大于 大于等于 等于 小于等于 小于 字符包含 变量存在 正则匹配 不等于
        this.VariableArr := [["1"], ["2"]]
        this.LogicTypeArr := ["且", "或"]
        this.ControlTypeArr := ["无", "无"]
        this.MacroArr := ["按键_a_点击_100", "按键_b_点击_100"]
        this.DefaultControlType := "无"
        this.DefaultMacro := "按键_c_点击_100"
    }

    ;用于逻辑树展示
    static GetCondiStr(Data, itemIndex) {
        CommandStr := ""
        symbolStr := CmdEnumLogic(Data.LogicTypeArr[itemIndex]) == "且" ? GetLang("且") : GetLang("或")

        loop Data.VariNameArr[itemIndex].Length {
            VariName := GetLang(Data.VariNameArr[itemIndex][A_Index])
            TypeStr := GetCompareTypeName(Data.CompareTypeArr[itemIndex][A_Index])
            Variable := GetLang(Data.VariableArr[itemIndex][A_Index])

            if (!IsCompareExistVar(Data.CompareTypeArr[itemIndex][A_Index]))
                CommandStr .= VariName " " TypeStr " " Variable " " symbolStr " "
            else
                CommandStr .= VariName " " TypeStr " " symbolStr " "
        }
        CommandStr := Trim(CommandStr, " ")
        CommandStr := Trim(CommandStr, symbolStr)
        CommandStr := Trim(CommandStr, " ")
        return CommandStr
    }
}

class MMProData {
    __New() {
        this.SerialStr := ""
        this.PosVarX := 100
        this.PosVarY := 100
        this.EndPosVarX := 200       ;绝对拖拽终止坐标（PosVarX/Y 为起始坐标）
        this.EndPosVarY := 200
        this.MouseObject := ""     ; 空值按旧动作推断光标或左键
        this.ClickCount := ""      ; 空值沿用旧单击/双击次数
        this.ScrollCount := 1
        this.ActionType := "点击"          ;移动 点击 按下 松开 向上滚动 向下滚动 A到B拖拽 拖拽
        this.MouseMoveMode := "绝对移动"      ;绝对移动 相对移动（旧值 游戏视角 已拆为「增量移动」指令，仅旧配置兼容执行）
        this.RefMode := "屏幕"            ;屏幕 窗口（选窗口时配合 WinInfo）
        this.WinInfo := "{宏设置窗口绑定}"           ;§20 窗口信息（基准=窗口时的标题/类名等）
        this.Speed := 90           ;移动速度
    }
}

; §20 增量移动指令配置（原「移动Pro-游戏视角」拆分，mouse_event 相对位移）
class DeltaMoveData {
    __New() {
        this.SerialStr := ""
        this.DeltaX := 0            ;X 相对位移（支持 {变量}）
        this.DeltaY := 0            ;Y 相对位移（支持 {变量}）
        this.Count := 1             ;偏移次数（支持 {变量}）
        this.Interval := 0          ;每次间隔 ms（支持 {变量}）
        ; 错误处理（影刀模式，阶段5）
        this.ErrMode := "stop"
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

class RunData {
    __New() {
        this.SerialStr := ""
        this.Target := ""
        this.Mode := "不等待"
        this.Option := "默认"
    }
}

class OutputData {
    __New() {
        this.SerialStr := ""
        this.Text := GetLang("将要输出的文本")
        this.OutputType := "发送内容"   ;sendtest  粘贴   粘贴
        this.VariableName := "Data"         ;字符变量时的变量名（默认 Data）
        ; 悬浮显示：位置在指令中指定。HudX/HudY 在「自定义」下是屏幕坐标，
        ; 在锚点模式下是相对锚点的偏移（拖动只改偏移，跟随不中断）
        this.HudPos := "窗口右上"
        this.HudX := 0
        this.HudY := 0
        this.HudFontSize := 22
        this.HudAlpha := 240
        this.HudColor := "FFFFFF"
        this.HudBgColor := "202020"
    }
}

class FileIOData {
    __New() {
        this.SerialStr := ""
        this.OperType := "读取文件"     ;读取Excel 写入Excel 读取文件 写入文件（旧值：读取文本文件/写入文本文件）
        this.Encoding := "UTF-8"        ;文本文件编码格式
        this.FilePath := ""

        ;读取Excel      "单元格", "指定行", "指定列", "指定区域-行", "指定区域-列"
        ;写入Excel      单元格    行号自增  列号自增  指定区域-行    指定区域-列
        ;读取文件       读取全部内容, 逐行读取, 指定行
        ;写入文件       "覆盖写入", "追加写入", "追加写入-行", "指定行", "行号自增"
        this.OperMode := "单元格"
        this.NameOrSerial := 1
        this.RowVar := 1
        this.ColVar := 1
        this.RowEndVar := 1
        this.ColEndVar := 1

        this.TextRowVar := 1        ;文本文件指令行号

        this.Content := "写入的内容" ;单元格时的写入内容
        this.ArrName := "Arr"       ;写入区域时的数组

        this.SaveType := "变量"     ;保存类型  变量或数组
        this.SaveName := "Data"
    }
}

class SubMacroData {
    __New() {
        this.SerialStr := ""
        this.MacroType := "触发宏"
        this.CallType := "触发"
        this.InsertCount := 1
        this.Index := 1
        this.MacroSerial := "-1"
    }
}

class LoopData {
    __New() {
        this.ConditionOperandsVersion := 1
        this.SerialStr := ""
        this.LoopCount := 10    ;循环次数
        this.CondiType := "无"     ;无 继续条件 退出条件
        this.LogicType := "且"     ;且 或
        this.ToggleArr := [1, 0]
        this.NameArr := ["{Value1}", "{Value2}"]
        this.CompareTypeArr := ["大于", "大于"]  ;大于 大于等于 等于 小于等于 小于 字符包含 变量存在 正则匹配 不等于
        this.VariableArr := ["{Target1}", "{Target2}"]
        this.LoopBody := ""     ;循环体
    }

    ;用于逻辑树展示
    static GetCondiStr(Data) {
        CommandStr := ""
        symbolStr := CmdEnumLogic(Data.LogicType) == "且" ? GetLang("且") : GetLang("或")

        loop Data.ToggleArr.Length {
            if (!Data.ToggleArr[A_Index])
                continue

            VariName := GetLang(Data.NameArr[A_Index])
            TypeStr := GetCompareTypeName(Data.CompareTypeArr[A_Index])
            Variable := GetLang(Data.VariableArr[A_Index])
            if (!IsCompareExistVar(Data.CompareTypeArr[A_Index]))
                CommandStr .= VariName " " TypeStr " " Variable " " symbolStr " "
            else
                CommandStr .= VariName " " TypeStr " " symbolStr " "
        }

        CommandStr := Trim(CommandStr, " ")
        CommandStr := Trim(CommandStr, symbolStr)
        CommandStr := Trim(CommandStr, " ")
        return CommandStr
    }
}

class VariableData {
    __New() {
        this.SerialStr := ""
        this.IsIgnoreExist := 0
        this.ToggleArr := [1]
        this.OperaTypeArr := ["赋值"]   ;赋值 随机数值 系统 时间 删除
        this.VariableArr := ["Data1"]
        this.CopyVariableArr := ["0"]
        this.MinVariableArr := ["0"]
        this.MaxVariableArr := ["10"]
    }
}

class ExVariableData {
    __New() {
        this.SerialStr := ""
        this.IsIgnoreExist := 0
        this.ToggleArr := [1, 0, 0, 0, 0, 0]
        this.VariableArr := ["Text1", "Text2", "Text3", "Text4", "Text5", "Text6"]
        this.ExtractStr := ""
        this.ExtractType := "屏幕"
        this.WinInfo := "{宏设置窗口绑定}"
        this.OCRType := 1
        this.OcrEngine := ""
        this.StartPosX := 0
        this.StartPosY := 0
        this.EndPosX := A_ScreenWidth
        this.EndPosY := A_ScreenHeight
        this.SearchCount := 1
        this.SearchInterval := 1000
    }
}

class OperationData {
    __New() {
        this.SerialStr := ""
        this.ToggleArr := [1]
        this.UpdateNameArr := ["Result1"]
        this.ExpressionArr := [""]    ;完整表达式字符串（用于支持括号和整体编辑）
    }
}

class BGMouseData {
    __New() {
        this.SerialStr := ""
        this.TargetTitle := "{宏设置窗口绑定}"
        this.OperateType := "点击" ;点击 双击 按下 松开
        this.MouseType := "左键" ;左键 中键 右键 滚轮
        this.PosVarX := 100
        this.PosVarY := 100
        this.ScrollV := 1 ;水平滚动
        this.ScrollH := 0 ; 垂直滚动
        this.ClickTime := 50 ;点击时间跨度
    }
}

class BGKeyData {
    __New() {
        this.SerialStr := ""
        this.FrontStr := "{宏设置窗口绑定}"
        this.KeyArr := []
        this.Type := "按下"  ;按下 松开 点击
        this.ClickTime := 100
        this.ClickCount := 1
        this.ClickInterval := 100
    }
}

class TimingData {
    __New() {
        this.SerialStr := ""
        this.StartStamp := UnixNow()
        this.StampUnit := "ms"
        this.EndStamp := 0                                                 ; 0 = no end, omitted in JSON
        this.Type := "单次"  ;单次 软件启动时 周期触发（旧值「自定义」仍兼容）
        this.CustomInterval := "10"  ; 仅周期触发使用
        this.CustomUnit := "分钟"         ;秒 分钟 小时 天 周 月
        this.DurationMode := "无限制"     ;无限制 固定时长
        this.Duration := "10"
        this.DurationUnit := "分钟"
    }
}

; §16 等待指令：19 种「检测间隔+轮询」场景
class TimeData {
    __New() {
        this.SerialStr := ""
        ; SubMode：等待 / 区间判断
        this.SubMode := "等待"
        this.Param1 := ""  ; 等待:目标时间/时长; 区间判断:开始时间
        this.Param2 := ""  ; 等待:时刻/时长/时间戳; 区间判断:结束时间
        this.Param4 := ""  ; 区间判断:动作
        this.Param5 := ""  ; 区间判断:时刻/时间戳
        this.CheckInterval := 500 ; 轮询间隔(ms) — 等待使用
        this.Timeout := 0         ; 超时(ms, 0为无限) — 等待使用
        this.Hour := 0
        this.Min := 0
        this.Sec := 10
        this.Seconds := 10
        this.WaitEnd := "不等待"
        this.PosX := 200
        this.PosY := 200
        this.ErrMode := "stop"
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

class WaitData {
    __New() {
        this.ConditionOperandsVersion := 1
        this.SerialStr := ""
        ; 等待变量值 等待按键按下 等待按键松开 等待屏幕变化 等待鼠标移动 等待鼠标停止移动 等待剪切板变化
        ; 等待进程存在 等待进程关闭 等待窗口存在 等待窗口激活 等待窗口屏幕变化 等待窗口大小变化
        ; 等待窗口关闭 等待窗口最小化 等待文件存在 等待文件删除 等待文件变化 等待时间 等待时间区间
        this.WaitType := "等待时间"
        this.Conditions := []       ; {Variable, Operator, Value}
        this.ConditionLogic := "且"
        this.KeyDevice := "键盘"
        this.KeyOptions := {KeyArr: [], CheckType: "同时按下", StateType: "物理状态"}
        this.TimeConfig := {SubMode: "等待", Param1: "", Param2: "毫秒", Param4: "等待", Param5: "时刻", CheckInterval: 500, Timeout: 0}
        this.ConfirmConfig := WaitConfirmData.DefaultOptions()
        this.Interval := 500        ; 检测间隔（毫秒）
        this.TimeoutMs := TimeoutPolicy.DefaultMs
        this.TimeoutAction := TimeoutPolicy.DefaultAction
        this.TimeoutStatusVar := TimeoutPolicy.DefaultStatusVar
        this.ProcessTargetType := "进程名"
        this.Param1 := ""           ; 主参数：变量名/按键名/进程名/窗口信息/文件路径/日期值
        this.Param2 := ""           ; 次参数：期望值 / 日期单位（分钟|小时|天|具体时间|时间变量）
        this.Param3 := ""
        this.StartPosX := 0         ; 范围（屏幕/窗口变化类）
        this.StartPosY := 0
        this.EndPosX := A_ScreenWidth
        this.EndPosY := A_ScreenHeight
    }
}

class ArrayData {
    __New() {
        this.SerialStr := ""
        this.IsIgnoreExist := 0
        this.Type := "创建"
        this.Name := "Arr"
        this.InitArr := [1, 2, 3, 4, 5, 6, 7, 8, 9]
        this.MainIndex := 0
        this.ArgsIndex := 1
        this.ArgsType := "变量或值"
        this.ArgsName := "Item"
        this.SaveType := "变量"
        this.SaveName := "Data"
    }
}

class RMTCMDData {
    __New() {
        this.SerialStr := ""
        this.Category := "全部"   ; 指令类别（全部/键鼠/菜单等）
        this.CmdStr := "截图"     ; 具体指令（截图/自由贴/显示轮盘等）
        this.MenuIndex := 1       ; 显示轮盘时的菜单序号
        ; §2 禁用模块/取消禁用模块 参数：目标表符号 + 目标模块路径身份（FoldID，如 Normal.Module1）
        this.TableSymbol := ""    ; 目标表符号（Normal/String/Menu/UI/Voice/Timing/SubMacro/Replace）
        this.FoldID := ""         ; 目标模块路径身份
        ; 错误处理（影刀模式，阶段5）
        this.ErrMode := "stop"
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

; 间隔指令配置（阶段5：纯文本指令迁移到配置文件模式）
class IntervalData {
    __New() {
        this.SerialStr := ""
        this.Type := "固定"            ;固定 随机
        this.Time1 := "500"       ; 时间1（固定时为唯一时间）
        this.Time2 := "1000"      ; 时间2（随机范围上界）
        ; 错误处理（影刀模式，阶段5）
        this.ErrMode := "stop"    ; stop/ignore/retry
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

; 移动指令配置（仅兼容旧编号 移动1；新指令为内联 移动_X_Y_速度）
class MoveDataConfig {
    __New() {
        this.SerialStr := ""
        this.PosX := 0
        this.PosY := 0
        this.Speed := 90          ; 界面速度 0~100
        this.MoveMode := "绝对移动"
        ; 错误处理（影刀模式，阶段5）
        this.ErrMode := "stop"
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

; 按键指令配置（阶段5：纯文本指令迁移到配置文件模式）
class KeyDataConfig {
    __New() {
        this.SerialStr := ""
        this.KeyName := ""        ; 按键名（含 Joy*/Axis 等）
        this.KeyType := "点击"         ;按下 松开 点击
        this.HoldTime := 100      ; 点击时长(ms)
        this.Count := 1           ; 点击次数
        this.IntervalTime := 0    ; 每次间隔(ms)
        ; 轴指令（真实模拟量，替代方向二元按键）：
        ;   IsAxis=1 时 KeyName 形如 "JoyAxisLX"，AxisValue 为目标模拟量
        ;   摇杆 LX/LY/RX/RY 取 -100..100（0=中心）；扳机 LT/RT 取 0..100
        this.IsAxis := 0          ; 0普通按键 1轴模拟量指令
        this.AxisValue := 0       ; 轴目标值（指令层 ±100 / 0..100）
        ; 错误处理（影刀模式，阶段5）
        this.ErrMode := "stop"
        this.ErrRetryCount := 3
        this.ErrRetryInterval := 500
    }
}

class HttpRequestData {
    __New() {
        this.SerialStr := ""
        this.Method := "GET"
        this.Url := "http://127.0.0.1:8080/"
        this.Headers := ""
        this.BodyType := "JSON"
        this.Body := ""
        this.TimeoutMs := TimeoutPolicy.DefaultMs
        this.TimeoutAction := TimeoutPolicy.DefaultAction
        this.TimeoutStatusVar := TimeoutPolicy.DefaultStatusVar
        this.StatusVar := "HTTP状态码"
        this.ResponseVar := "HTTP响应体"
        this.ErrorVar := "HTTP错误信息"
    }
}

class BrowserData {
    __New() {
        this.SerialStr := ""
        this.ActionType := "打开网址"
        this.BrowserType := "默认浏览器" ; 默认浏览器/Chrome/Edge/Brave/Vivaldi/Opera/Chromium/自定义路径
        this.CurrentTabAction := "刷新"
        this.TabMatchMode := "标签页ID"
        this.TabCloseMode := "匹配标签页"
        this.Url := "https://www.google.com"
        this.TargetRef := "" ; 留空操作当前标签页，否则按索引、ID或关键词定位
        this.Selector := ""
        this.SelectorType := "CSS" ; CSS / XPath
        this.ClickType := "左键单击"
        this.ClickHoldMs := 500
        this.WriteKind := "text"
        this.LegacyWriteAction := ""
        this.ElementProfile := ""
        this.ElementExistsVar := "Res"
        this.ElementValueVar := "ElValue"
        this.ElementRefVar := "TargetEl"
        this.ElementTabIdVar := ""
        this.ElementStateVar := ""
        this.ElementHtmlVar := ""
        this.ElementXVar := "ElX"
        this.ElementYVar := "ElY"
        this.ElementPageXVar := "PageX"
        this.ElementPageYVar := "PageY"
        this.ElementScreenCoords := false ; 旧配置保留视口/页面坐标，新编辑器使用屏幕/窗口坐标。
        this.ElementWidthVar := "ElWidth"
        this.ElementHeightVar := "ElHeight"
        this.WaitType := "等待出现"
        this.WaitLogic := "且"
        this.WaitValueKind := "text"
        this.WaitConditions := [["等于", "", "{运行时元素值}"]]
        this.Condition := "出现" ; 出现(appear) / 消失(disappear) / 可见(visible)
        this.LoadState := "完全加载" ; 完全加载(load) / DOM加载(domcontentloaded) / 网络空闲(networkidle)
        this.Text := ""
        this.ClearBefore := 1
        this.Checked := 1
        this.FullPage := false
        this.JsCode := ""
        this.AttrName := "href"
        this.MouseBtn := "左键" ; 左键 / 右键 / 中键
        this.CoordX := 0
        this.CoordY := 0
        this.PointMode := "绝对移动"
        this.DragElementStart := false ; 旧拖拽仍可执行，编辑后固定元素起点。
        this.EndX := 0
        this.EndY := 0
        this.EndSelector := ""
        this.EndSelectorType := "CSS"
        this.WheelX := 0
        this.WheelY := 120
        this.WheelWindowCoords := false ; 旧配置继续使用网页视口坐标。
        this.KeyWindowCoords := false ; 旧按键配置保留视口坐标，新拾取使用窗口坐标。
        this.KeyHoldMs := 100
        this.InputMatch := false ; 旧移动、滚轮配置保留原有执行方式，编辑后启用匹配方式。
        this.PageToolMatch := false ; 旧页面工具保留目标引用，编辑后使用明确的匹配方式。
        this.Modifiers := 0 ; 1=Alt, 2=Ctrl, 8=Shift
        this.StorageType := "Local" ; Local / Session
        this.CookieDomain := ""
        this.CookiePath := "/"
        this.SaveVar := ""
        this.TimeoutMs := TimeoutPolicy.DefaultMs
        this.TimeoutAction := TimeoutPolicy.DefaultAction
        this.TimeoutStatusVar := TimeoutPolicy.DefaultStatusVar
        this.Headless := 0
        this.OpenMode := "默认" ; 默认/新窗口/无痕模式
        this.UseCDP := true
        this.PageSource := "当前标签页"
        this.PageIdVar := "PageId"
        this.PageUrlVar := ""
        this.PageTitleVar := ""
        this.PageStateVar := ""
        this.BrowserPort := 9222
        this.BrowserPath := ""
        this.UserDataDir := ""
    }
}

class TextOpsData {
    __New() {
        this.SerialStr := ""
        this.Type := "文本拼接"
        this.Name := ""
        this.ArgsType := "拼接文本"
        this.ArgsName := "{运行时年}{运行时月}{运行时日}"
        this.Search := "" ; 查找文本
        this.Replace := "" ; 替换文本
        this.MatchType := "普通文本"
        this.SaveType := "变量"     ;保存类型  变量或数组
        this.SaveName := "Data"     ;保存的变量名或数组名
    }
}

class MouseWinData {
    __New() {
        this.WinId := ""
        this.WinTitle := ""
        this.WinClass := ""
        this.WinProcess := ""
        this.HasError := false
    }

    UpdateInfo() {
        ; 更新期间目标可能消失，失败时不能保留上一窗口的匹配信息。
        this.HasError := true
        this.WinId := 0, this.WinTitle := "", this.WinClass := "", this.WinProcess := ""
        MouseGetPos &mouseX, &mouseY, &winId
        if (!winId)
            return
        target := "ahk_id " winId
        try {
            title := WinGetTitle(target), className := WinGetClass(target)
            process := ""
            try process := ProcessGetName(WinGetPID(target))
            if (!DllCall("user32\IsWindow", "Ptr", winId))
                return
            this.WinId := winId, this.WinTitle := title, this.WinClass := className, this.WinProcess := process
            this.HasError := false
        }
    }

    CheckIfMatch(FrontInfoStr, isUpdate := false) {
        if (isUpdate)
            this.UpdateInfo()

        if (FrontInfoStr == "" || this.HasError)
            return false

        if (IsMouseWindowBinding(FrontInfoStr)) {
            MouseGetPos , , &hwnd
            return hwnd != 0 && this.WinId == hwnd
        }

        if (IsHandleWindowBinding(FrontInfoStr)) {
            hwndList := GetHwndList(FrontInfoStr, false)
            for index, hwnd in hwndList {
                if (this.WinId == hwnd)
                    return true
            }
            return false
        }

        infoArr := StrSplit(FrontInfoStr, "⎖")
        if (infoArr.Length != 3)
            return false

        title := infoArr[1]
        className := infoArr[2]
        process := infoArr[3]

        if (title != "" && !InStr(this.WinTitle, title, "Off"))
            return false

        if (className != "" && className != this.WinClass)
            return false

        if (process != "" && process != this.WinProcess)
            return false

        return true
    }
}

class SerialData {
    __New(Str) {
        this.Str := Str
        this.NumMap := Map()
        this.CurNum := 1
    }

    Refresh() {
        if (this.NumMap.Has(this.CurNum)) {
            this.NumMap.Delete(this.CurNum)
            this.CurNum++
            this.Refresh()
        }
    }
}

class InputData {
    __New() {
        this.SerialStr := ""
        this.Type := "弹窗"                 ;弹窗 状态 选择 选择文件 多选（旧：继续 继续&取消 仍可执行）
        this.PauseType := "暂停当前宏"      ;交互时：暂停当前宏  暂停所有宏
        this.CancelType := "终止当前宏"     ;取消时  终止当前宏  终止所有宏（旧 继续&取消）
        this.SaveName := "Data"             ;保存的变量名
        this.Prompt := "提示文本"
        this.Options := "选项一，选项二，选项三"   ;选择/多选：中英文逗号或换行分隔
        this.DefaultValue := ""             ;选择文件时用于超时动作；状态默认 1
        this.TimeoutMs := 0                 ;0=不超时
        this.TimeoutAction := "无"          ;无 用默认值 保持原值 终止当前宏 终止所有宏
    }
}

class WaitConfirmData {
    __New() {
        this.SerialStr := ""
        this.TimeoutMs := 0
        for name, value in WaitConfirmData.DefaultOptions().OwnProps()
            this.%name% := value
    }

    static DefaultOptions() {
        return {Type: "继续", PauseType: "暂停当前宏", Prompt: "", TimeoutAction: "无",
            TerminateType: "终止当前宏", PauseBtnType: "暂停当前宏"}
    }
}

class WindowManageData {
    __New() {
        WindowEnsureResults(this)
        this.SerialStr := ""                 ;类型尽量使用中文 当做枚举使用  程序中有语义、也可以随时调整顺序
        this.ActionType := "激活窗口"        ; 操作类型，使用中文键
        this.SearchValue := "{宏设置窗口绑定}"              ;查找值（格式：标题⎖类名⎖进程名，空表示未选择）
        this.PosX := 0                      ;移动窗口X坐标（移动窗口时使用）
        this.PosY := 0                      ;移动窗口Y坐标（移动窗口时使用）
        this.Width := 0                     ;窗口宽度（调整宽高时使用）
        this.Height := 0                    ;窗口高度（调整宽高时使用）
        this.NewTitle := ""                 ;新标题（修改标题时使用）
        this.Transparency := "80%"           ;透明度值 0-100（修改透明度时使用，80表示80%不透明度）
    }
}

class KeyCheckData {
    __New() {
        this.SerialStr := ""
        this.KeyArr := []                   ;检测的按键数组（按键检测=键鼠；手柄检测=JoyA / JoyAxisLX:80 等）
        this.CheckType := "同时按下"                 ;按键：同时按下 有一个按下；摇杆：大于设定值 大于等于 等于设定值 小于等于 小于设定值
        this.StateType := "物理状态"                 ;物理状态 逻辑状态
        this.VarName := ""                  ;变量名
    }
}

class CommentData {
    __New() {
        this.SerialStr := ""
        this.Content := GetLang("请输入注释内容")
    }
}

class BlockCommentData {
    __New() {
        this.SerialStr := ""
        this.Title := GetLang("区块注释")
        this.Description := ""
        this.Color := "#3B82F6"
        this.BodyMacro := ""
    }
}

class CountDownData {
    __New() {
        this.SerialStr := ""
        this.Seconds := 10
        this.Hour := 0
        this.Min := 0
        this.Sec := 10
        this.Param1 := ""
        this.Param2 := ""                   ;时刻/时长/时间戳，空=时长
        this.WaitEnd := "不等待"            ;等待结束  不等待
        this.PosX := 200
        this.PosY := 200
    }
}

class MsgType {
    static TASK := 1    ;主线程 派发任务给 Worker
    static FINISH := 2  ;Worker 告知 主线程 任务结束
    static EVENT := 3   ;双向广播事件 例如Worker修改变量值后 告知主线程 主线程收到后 广播所有人
    static READY := 4   ;Worker 通过私有通道报告就绪及窗口句柄
}

class MacroGraphNode{
    __New() {
        this.SerialStr := ""
        this.CurCMD := "间隔_50"                   ;当前节点指令
        this.NextNodeArr := []                     ;下一个节点指令数组（后继节点的 SerialStr）
        this.X := 0                                ;图形编辑器中节点的逻辑坐标X
        this.Y := 0                                ;图形编辑器中节点的逻辑坐标Y
        this.Folded := 0                           ;搜索等含分支的节点：是否折叠隐藏分支节点（0展开 1折叠）
        ;搜索类节点展开态布局信息（""=未设置，使用默认计算值）：
        this.TrueBranchDX := ""                    ;真分支节点相对本节点的X偏移
        this.TrueBranchDY := ""                    ;真分支节点相对本节点的Y偏移
        this.FalseBranchDX := ""                   ;假分支节点相对本节点的X偏移
        this.FalseBranchDY := ""                   ;假分支节点相对本节点的Y偏移
        this.ExpandShift := ""                     ;展开时为腾出分支空间对后继子树施加的横向位移（用于收起时精确还原）
        this.SuccDX := ""                          ;展开时「最近后继(下一个)节点」相对本节点的X偏移（收起→展开时按此精确还原后继位置）
        this.SuccDY := ""                          ;展开时「最近后继(下一个)节点」相对本节点的Y偏移
        this.FoldSuccDX := ""                      ;收起时「最近后继」相对本节点的X偏移（展开→收起时按此还原）
        this.FoldSuccDY := ""                      ;收起时「最近后继」相对本节点的Y偏移
        this.ProBranchOff := ""                   ;如果Pro：各分支相对偏移 "dx,dy;dx,dy;..."（与分支索引一一对应）
    }
}

class MacroGraphStartNode{
    __New() {
        this.SerialStr := ""
        this.NodeArr := []                          ;下一个节点指令数组（后续MacroGraphNode节点的 SerialStr）
        this.EmptyNode := []                        ;图形编辑器中空节点数组（没有前置节点MacroGraphNode节点的 SerialStr）
        this.X := 0                                ;图形编辑器中节点的逻辑坐标X
        this.Y := 0                                ;图形编辑器中节点的逻辑坐标Y
    }
}

; 预声明全局变量，实际赋值在 Main/GlobalUtil.ahk 中
; (DataClass.ahk 在 include 链中最先加载，需在此声明以消除 #Warn)
global MainSoftData

; MyMainWin 预声明（实际赋值在 Main/MainWindowXaml.ahk:1084）
; 消除 MacroUtil/RMTUtil/BindUtil 等先于 MainWindowXaml 解析的函数内
; global MyMainWin 声明触发的编译期 #Warn UseUnsetGlobal 警告
global MyMainWin

class WindowInfoData extends WindowManageData {
    __New() {
        super.__New()
        this.ActionType := "位置与宽高"
    }
}
