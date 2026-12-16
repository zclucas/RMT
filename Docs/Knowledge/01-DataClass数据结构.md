# DataClass 数据结构（当前对象与配置对照）

按 RMT_VERSION=1.3F7 当前实现核对（2026-12-16）。当前宏、模块与页签已对象化，复杂指令按自身数据类保存。全量指令字段、构造初值和功能见 `13-指令参数与功能全表.md`；TOML、旧 INI 与迁移入口见 `07-配置文件格式.md`。

源码入口为 `Main/DataClass.Ahk`、`Main/Shared/RuntimeStartup.ahk`、`MacroTableStorage.ahk`、`CommandData.ahk`、`CommandDataDefaults.ahk`；部分指令类位于 `Main/Util/`，不能只扫描 DataClass 一个文件就判定字段不存在。

## 1. TableItem：页签对象

当前「宏」页签使用 `Normal` 表。模块种类由 `MacroFold.Kind` 决定，触发来源由条目或模块的 `TriggerSource` 决定。旧路径中的 Menu、UI、Timing 等前缀可作为兼容身份保留。解析归属时先找当前模块，再读它的 Kind。

| 字段/关系 | 当前含义 |
|-----------|----------|
| `ID` / `Symbol` / `Name` / `Order` | 稳定表身份、语义符号、显示名、顺序；显示名称和顺序不等于ID |
| `Items` | MacroItem 条目数组，显示序号从1开始 |
| `Folds` | MacroFold 模块对象集合 |
| `Items[i].FoldID` | 条目所属模块ID，替代旧 IndexSpanArr 范围 |
| `LegacyTableIDs` / `PathCounters` | 兼容表身份与路径计数，不能用来当宏序号 |

当前落盘 `MacroFile.toml`：`[[table]]` 保存页签集合，表段 `ModuleOrder` 保存模块顺序，模块段 `MacroOrder` 引用宏ID。跨模块移动可保留原宏路径身份，因此按引用解析归属，不按字符串前缀推测。

旧 `TKArr` / `ModeArr` / `ForbidArr` / `MacroArr` / `FoldInfo` 等是旧 INI 或兼容访问名称；不能要求当前 TOML 写回这些数组。`MacroItem.ID` 是目标引用，`SerialStr` 是指令资源序列号，两者不同。

## 2. MacroItem：一条宏

| 字段 | 功能与分析方法 |
|------|----------------|
| `ID` / `FoldID` | 稳定宏ID与所属模块ID；宏操作与跨组引用按ID定位 |
| `TriggerSource` / `TriggerBindings` | 触发来源与各来源配置；不要只看所在页签名称 |
| `TK` / `TriggerType` / `HoldTime` | 触发串、按下/松开/松止/开关/长按/双击类型及时间参数 |
| `UnorderedTrigger` | 顺序触发标记；真只按书写顺序，假支持反序 |
| `Forbid` / `Remark` | 条目禁用与备注 |
| `LoopCount` | 宏外层循环次数，与内部循环指令的次数不同 |
| `Mode` | 1 AHK Send、4 AHI、5 VIIPER；旧2/3迁移至AHI |
| `Macro` | 主指令串；也可能引用图形开始节点 |
| `PreMacro` / `PostMacro` / `StopMacro` | 执行前、正常结束后、终止时的宏串，分析时都要查看 |
| `TimingSerial` / `VoiceKeywords` | 定时资源引用与语音关键词 |
| `BindWindow` | 宏窗口绑定；新宏默认 `{模块窗口绑定}`，指令可用 `{宏设置窗口绑定}` 继承 |
| `TipSoundRules` | 按执行时机保存的音效规则；空串兼容旧提示音字段 |
| `StartTipSound` / `EndTipSound` / `StopTipSound` | 兼容提示音选项 |
| `IcoPath` / `Breakpoints` | 菜单图标与断点集合；不是执行指令 |

运行态字段包括 `ColorState`、`IsWorkIndex`、`GraphBranchCount`、`Killed`、`Pause`、`StopHookFired`、`PostHookFired`、`ActionCount`、`HoldKey`、`ToggleState`、`ToggleAction`、`VariableMap`。这些状态不按普通配置字段手工写入；用户变量和数组是全局共享，`VariableMap` 主要保存每条宏的循环与流程标记。

## 3. MacroFold：模块对象

| 字段 | 功能 |
|------|------|
| `ID` / `Kind` | 模块身份与种类 Trigger/Wheel/Panel/Replace；种类决定触发、渲染和浮窗行为，不仅靠表 Symbol |
| `GroupID` | 管理分组，只影响列表筛选，不参与宏启用与触发判断 |
| `Remark` / `FrontInfo` | 模块备注与前台窗口限制 |
| `ForbidState` / `ForbidHotkey` | 模块禁用与独立启禁用快捷键 |
| `FoldState` | 列表折叠状态，折叠不等于禁用 |
| `TriggerSource` / `TriggerBindings` | 模块触发来源配置 |
| `TK` / `TKType` / `HoldTime` / `UnorderedTrigger` | 模块触发键、类型、时间和顺序规则 |
| `GestureTK` / `StringTK` / `VoiceKeywords` | 模块手势、字串、语音触发配置 |
| `PosMode` / `Anchor` / `OffsetX/Y` / `PosX/Y` | Panel浮窗的相对/绝对位置、锚点与偏移 |

Wheel 和 Panel 的触发通常在模块上，条目是扇区或按钮；普通模块条目使用自身触发。先检查宏 `Forbid` 和模块 `ForbidState`，再看触发与前台，不拿 `FoldState` 或 `GroupID` 判断是否运行。

## 4. MainConfig 与 SoftData

`MainSoftData` 为软件全局设置，落盘 `Setting/MainSettings.toml` 的 `[UserSettings]`；选项、实际读盘默认和驱动依赖见 `04`、`10`。构造初值与升级配置读盘默认可能不同，不能只读类声明推测用户现值。

`MySoftData` 保存共享运行信息：`TableInfo` 为全部页签，`DataFileMap` / `DataClassMap` 将指令名映射到文件与类，`DataCacheMap` 缓存读入指令。变量、数组和触发键注册表属于运行态，不是每条指令独有字段。

## 5. 指令文件与数据类完整映射

以下按当前 RuntimeStartup 的映射分组列出，包含旧名兼容入口；在映射中存在不代表新增菜单仍展示该旧名。手柄是按键的业务入口，文件管理和 Excel 共用数据类。文件管理的内部指令名仍为文件读写。

| 指令入口 | 数据类 | 文件 |
|----------|--------|------|
| 搜索 / 旧搜索Pro | `SearchData` | `SearchFile.toml` / `SearchProFile.toml` |
| 搜索的全部匹配（旧搜索All） | `SearchAllData` | `SearchAllFile.toml` |
| 搜索Combo | `SearchComboData` | `SearchComboFile.toml` |
| 鼠标 / 移动Pro / 鼠标移动Pro | `MMProData` | `MMProFile.toml` |
| 输出 | `OutputData` | `OutputFile.toml` |
| 提示 | `PromptData` | `PromptFile.toml` |
| 运行 / 运行Pro | `RunData` | `RunFile.toml` |
| 循环 | `LoopData` | `LoopFile.toml` |
| 宏操作 | `SubMacroData` | `SubMacroFile.toml` |
| 变量 | `VariableData` | `VariableFile.toml` |
| 变量提取 | `ExVariableData` | `ExVariableFile.toml` |
| 如果 | `CompareData` | `CompareFile.toml` |
| 如果Pro | `CompareProData` | `CompareProFile.toml` |
| 运算 | `OperationData` | `OperationFile.toml` |
| 旧后台按键（现用按键的目标窗口模式） | `BGKeyData` | `BGKeyFile.toml` |
| 旧后台鼠标 | `BGMouseData` | `BGMouseFile.toml` |
| 文本处理 | `TextOpsData` | `TextOpsFile.toml` |
| 定时触发配置（Timing） | `TimingData` | `TimingFile.toml` |
| 数组 | `ArrayData` | `ArrayFile.toml` |
| 输入 | `InputData` | `InputFile.toml` |
| 网络请求 | `HttpRequestData` | `HttpRequestFile.toml` |
| 浏览器 | `BrowserData` | `BrowserFile.toml` |
| 控件信息 | `ControlInfoData` | `WindowControlFile.toml` |
| 控件操作 | `WindowControlData` | `WindowControlFile.toml` |
| AI判断 | `AiDecisionData` | `AiDecisionFile.toml` |
| YOLO检测 | `YoloData` | `YoloFile.toml` |
| 翻译 | `TranslateData` | `TranslateFile.toml` |
| 进程管理 | `ProcessManageData` | `ProcessManageFile.toml` |
| 文件管理（文件读写） / Excel | `FileIOData` | `FileIOFile.toml` |
| 窗口信息 | `WindowInfoData` | `WindowManageFile.toml` |
| 窗口操作 / 窗口管理 | `WindowManageData` | `WindowManageFile.toml` |
| 按键检测 / 手柄检测 | `KeyCheckData` | `KeyCheckFile.toml` / `JoyCheckFile.toml` |
| 注释 | `CommentData` | `CommentFile.toml` |
| 区块 | `BlockCommentData` | `CommentFile.toml` |
| 抓图 | `ScreenShotData` | `ScreenShotFile.toml` |
| 图形节点 | `MacroGraphNode` | `GraphNodeFile.toml` |
| 图形开始节点 | `MacroGraphStartNode` | `GraphStartNodeFile.toml` |
| 间隔 | `IntervalData` | `IntervalFile.toml` |
| 按键（屏幕 / 目标窗口） | `KeyDataConfig` | `KeyDataFile.toml` |
| 移动 / 鼠标移动 | `MoveDataConfig` | `MoveDataFile.toml` |
| RMT指令 | `RMTCMDData` | `RMTCMDFile.toml` |
| 等待 | `WaitData` | `WaitFile.toml` |
| 旧等待确定（现用等待 → 确定） | `WaitConfirmData` | `WaitConfirmFile.toml` |
| 旧时间（现用等待 → 时间） | `TimeData` | `TimeDataFile.toml` |
| 旧倒计时（现用提示） | `CountDownData` | `CountDownFile.toml` |
| 旧增量移动 | `DeltaMoveData` | `DeltaMoveFile.toml` |

## 6. JSON、默认值与兼容字段

指令资源在对应 TOML 的 `[UserSettings]` 中以序列号为键，值为包含 JSON 的字符串。先解 TOML 再解 JSON。读取过程经过旧语义还原、默认补齐与枚举归一化，保存可省略无关或默认字段。

- 当前枚举通常是中文语义键。仅部分旧指令按旧数字顺序迁移，新增指令不能套旧数字表。
- `ConditionOperandsVersion` 是如果、如果Pro、循环、等待条件操作数的迁移标记；当前完整 `{变量}` 才取变量，裸文字是字面值。
- 不要给所有指令统一补 `ErrMode`、`TimeoutMs`、`SaveName` 或分支字段。字段必须属于实际类或明确的运行补齐规则。
- 窗口类由 `WindowEnsureResults` 补 `CloseProcess` 与 `ResultVar1..7`；等待确定由 `DefaultOptions()` 补交互字段；运行按模式兼容补 `StdIn` / `SaveNameArr`。
- 旧后台鼠标带 `UnifiedMouse` 时使用统一鼠标字段；搜索用 SearchMode 判断模式。相同旧序列号名称不保证仍按旧结构解释。
- 普通行内间隔、按键、移动、RMT指令仍兼容；编号指令须读取对应对象，不按下划线位置猜参数。

## 7. 图形宏与消息

图形开始节点用 `NodeArr` 指向后继，图形节点用 `CurCMD` 与 `NextNodeArr` 描述指令和连线。`X/Y`、分支位移与折叠字段只决定布局。图形宏可有并行分支，`GraphBranchCount` 汇总完成状态，不能把首个分支完成当全部完成。

MsgType 当前包括 TASK=1、FINISH=2、EVENT=3、READY=4。进程消息不是用户宏参数。

## 8. 回答字段问题的顺序

先确认当前格式、宏ID、实际指令名与数据类，再查 `13` 的功能与字段。涉及生成或执行时读取实时 schema，不根据旧示例猜测字段。说明输入、输出、单位、坐标系与依赖；未知时明确缺哪段配置或工具结果，不把缺字段、工具已提交或正常退出一律解释为成功。
