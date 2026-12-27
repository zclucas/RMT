# MCP 更新清单

日常改指令时标记对应行。下次更新 MCP 从待办和 Git 差异开始，只复核受影响的指令、旧名、工具和配置路径。版本发布仍执行[版本内容校验第 3 项](版本内容校验.md#3-更新-mcp)。

## 本轮基线

- RMT 源码基线 `d90a3bcc7c460d568149706ceca53723523f54d5`
- MCP 源码基线 `ad3cd6fdf442a9ef03232332f2bfff080a56344f`
- 全量基线对应 MCP 2.2.0（随包提交 `ce91305d`）。本次分批适配后还有新登记的浏览器、配置清理等变更，暂不前移全局基线。以下各行按最后一次验收提交追踪后续差异。

## 最近一次验收 · MCP 2.2.1

2026-12-27 随包组件按 RMT `a5e1a4648ebcd2d037688b396d32baf814fe39a6` 验证，使用 MCP `974d90fc8a960e1c9fdbc264d0b1899dcdaec73a` 构建。运行及四个搜索入口均已完成。各组统计包含预期拒绝用例，旧名仅用于兼容。

- **运行**（5686770b、5ee0bd58）和旧名运行Pro 各 85 例通过。支持四种模式的 WorkingDir，验证变量、空白省略、编辑清空和非法输入。新建时将旧前缀转换为运行，保留序号并省略 StdInFile。
- **搜索**（ca9b2b61、2459126c、a5e1a464）55 例通过。单目标统一生成搜索，验证模式、窗口、重试、OCR 和结果变量。
- **搜索Pro**（2459126c）56 例通过。新包使用 SearchFile，旧序列号、原文件和数据可回读。
- **搜索All**（2459126c、a5e1a464）55 例通过。新包显式保存模式 1 和结果数组，旧包缺少模式时不靠名称推断。另用模拟坐标验证 RMT 分派、清空、重试和排序，57 项通过。
- **搜索Combo**（ca9b2b61）68 例通过。验证多目标、满足数量、逐目标 OCR、取样与遮罩，未指定数组时不写入默认数组。

定向测试共 404 个指令用例，14 个工具调用 366 次，842 项检查通过。覆盖配置生成、旧包编辑、再次打包和导入。RMT.dll 加载随包组件后，五项生成与解析共 17 次请求通过。未执行实际宏或屏幕识别。全量回归 56 组共 1,933 个用例，2,741 项检查通过。

## 每次改动

1. 修改指令的参数、枚举、语义、存储、旧名，或调整配置和工具接口时，随本次改动更新下表。只改字体或间距可以记为「仅界面」，写明不影响 MCP 的依据。
2. 「—」表示本轮未标记。「待新增」「待更新」「待移除」是明确的适配任务。「待核对」需先判断差异。「仅界面」和「已验证」在末列用 `RMT@提交号` 标明核对到的源码版本。已验证还须用 `MCP@提交号` 记录对应版本，写明用例和结果。分批验收按各仓库最后一个标记检查后续改动。删除或改名时保留原名，说明旧包怎样读取。
3. 修改鼠标指令后，例如增加滚动选项，在 RMT 根目录运行下列命令。也可以直接编辑表格。重复标记保留原说明。

```powershell
python -B Scripts/CheckMcpChanges.py --mark 鼠标 --note "新增滚动选项，核对动作枚举和旧配置回读"
python -B Scripts/CheckMcpChanges.py
```

## 更新 MCP 时

- 默认扫描从基线到当前工作区的差异，包含已提交、暂存和未暂存的修改。用 `--committed` 只看已提交内容。扫描结果仅用于定位，未匹配的公共逻辑仍需按实际语义补标。配套仓库对比工具定义、指令指南、原生目录及源码文件。工具实现、公共字段和未归类代码需要人工核对影响范围。未连接配套仓库时只检查 RMT 并提示。
- 用 `--check` 找漏标，用 `--record` 把未标记候选写回「待核对」。新增名称会追加到表尾，补齐关联文件和用例后再测。未登记的新工具要在回归组填「工具」。共享数据类、默认值、枚举和执行器改动按代码位置归类，公共存储变化单独列出，不要把所有指令逐个打勾。
- 用 `--test` 在同级 `RMTMcps-Dev` 跑待办涉及的回归组。可用 `--mcp-root 路径` 指定仓库。工具或公共流程有变化时加跑 14 个工具的往返链路。无任务时不运行测试。定向测试只验证已有断言，新增字段仍要补正例、反例及实际回读断言。新指令至少 20 个不同输入，复杂分支增加用例。
- 每行处理后记录变更来源、MCP 提交及测试结果。出现新变更时重新标记。所有待办处理完并核对未归类差异后，才将两个基线改成实际覆盖的提交，更新随包版本，把已完成行复位为「—」。部分更新不前移全局基线，未完成行留到下一次。
- 共享协议或打包格式变化时加跑兼容回归。发布前执行完整 `build.ps1 -Test` 和宿主集成校验。定向报告位于 MCP 仓库 `Test/output/instruction-matrix-focused.json`，不覆盖全量指令报告。

## 指令

每行第一列为指令名，第三列列出一起验证的组，包含兼容入口。第四列使用源码文件名或通配符。通用步骤为查询 schema、生成、打包、解析和比对关键字段，并检查无效输入的拒绝原因。

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
| 间隔 | — | 间隔 | IntervalGui.ahk | 固定、随机上下限及变量 |
| 按键 | — | 按键,后台按键 | KeyGui.ahk,PresssKeyUtil.ahk | 组合键、长按、目标窗口 |
| 手柄 | — | 手柄,按键 | JoyGui.ahk,JoyNameUtil.ahk | 按钮与模拟轴 |
| 搜索 | 已验证 | 搜索,搜索Pro,搜索All,搜索Combo | SearchProGui.ahk,SearchUtil.ahk,SearchAssets.ahk,SearchImageAssetUtil.ahk | RMT@a5e1a464 MCP@974d90f 显式模式、窗口、OCR、重试和结果变量 55 例通过 |
| 搜索Pro | 已验证 | 搜索Pro,搜索 | SearchProGui.ahk,SearchUtil.ahk | RMT@a5e1a464 MCP@974d90f 统一新包名称，旧序列号和原文件回读 56 例通过 |
| 搜索All | 已验证 | 搜索All,搜索 | SearchAllUtil.ahk,SearchUtil.ahk | RMT@a5e1a464 MCP@974d90f 模式 1、结果数组、排序和旧包缺省模式 55 例通过 |
| 搜索Combo | 已验证 | 搜索Combo,搜索 | SearchComboGui.ahk,SearchUtil.ahk | RMT@a5e1a464 MCP@974d90f 非空目标、满足数、各目标 OCR 和取样 68 例通过 |
| 移动 | — | 移动,鼠标移动 | MouseMoveGui.ahk,MouseMoveUtil.ahk | 绝对与相对坐标 |
| 鼠标 | — | 鼠标,后台鼠标,移动Pro,鼠标移动Pro | MMProGui.ahk,HumanMouse.ahk,MouseMoveUtil.ahk | 动作、对象、窗口基准、拖拽和滚轮 |
| 增量移动 | — | 增量移动,移动 | DeltaMoveGui.ahk | 总偏移、分步次数和间隔 |
| 后台鼠标 | — | 后台鼠标,鼠标 | MMProGui.ahk | 窗口绑定和滚轮方向 |
| 输入 | — | 输入 | InputGui.ahk,InputUtil.ahk | 输入种类、选项、取消与保存 |
| 输出 | — | 输出 | OutputGui.ahk,CursorOutputTip.ahk | 剪切板、悬浮显示、变量和转义 |
| 提示 | — | 提示,倒计时 | PromptGui.ahk,PromptUtil.ahk,CountDownUtil.ahk | 提示类型、时长、倒计时结束分支 |
| 循环 | — | 循环,流程控制 | LoopGui.ahk,CompareUtil.ahk | 循环体、次数、退出条件 |
| 宏操作 | 仅界面 | 宏操作 | SubMacroGui.ahk,TableLocator.ahk | RMT@5686770b 调整菜单分组和提示，未改写 Serial、FoldID 和调用类型 |
| 变量 | — | 变量 | VariableGui.ahk,VariableAssignment.ahk | 赋值、随机数、作用域和多行数组 |
| 变量提取 | — | 变量提取 | ExVariable*Gui.ahk | 来源、占位符和输出变量 |
| 如果 | — | 如果,流程控制 | CompareGui.ahk,CompareUtil.ahk | 操作数版本、真假分支 |
| 如果Pro | — | 如果Pro,流程控制 | ComparePro*Gui.ahk,CompareUtil.ahk | 分支顺序、默认分支和比较符 |
| 流程控制 | — | 流程控制,循环,如果,区块注释 | FlowControlGui.ahk,FlowControl.cs | 内联动作、层数、带下划线变量 |
| 运算 | — | 运算 | Operation*Gui.ahk,ExpressUtil.ahk,Expression.cs | 表达式和结果数组 |
| 运行 | 已验证 | 运行,运行Pro | RunGui.ahk,RunOptions.cs | RMT@a5e1a464 MCP@974d90f 四种模式及旧名 170 例通过，覆盖 WorkingDir、输入和环境变量 |
| 文件读写 | — | 文件读写,Excel | FileIOGui.ahk,FileIOUtil.ahk | 文件管理、编码、覆盖策略和目标路径 |
| Excel | — | Excel,文件读写 | FileIOGui.ahk,FileIOUtil.ahk,*ExcelUtil.ahk | 工作表、行列范围和条件标记 |
| 网络请求 | — | 网络请求 | HttpRequestGui.ahk,HttpRequestUtil.ahk | URL、Header、Body、超时与响应 |
| 浏览器 | 待更新 | 浏览器 | Browser*.ahk | 动作、选择器、标签页与结果变量；71440d2a 增加 PersistProfile，核对目录与登录状态是否保留 |
| 文本处理 | — | 文本处理 | TextOps*.ahk | 类型、参数模式、时间戳和数组输出 |
| 数组 | — | 数组 | ArrayGui.ahk,ArrayUtil.ahk | 初始化、索引和嵌套值 |
| RMT指令 | — | RMT指令 | RMTCMDGui.ahk,RmtCmdUtil.ahk | 指令类别、动作与模块定位 |
| 窗口信息 | — | 窗口信息,窗口操作 | WindowManageGui.ahk,WindowBinding.ahk | 匹配方式和结果变量顺序 |
| 窗口操作 | — | 窗口操作,窗口管理 | WindowManageGui.ahk,WindowBinding.ahk | 位置、尺寸和透明度 |
| 按键检测 | — | 按键检测,手柄检测 | KeyCheckGui.ahk | 键名、状态和组合条件 |
| 手柄检测 | — | 手柄检测,按键检测 | JoyCheckGui.ahk,JoyNameUtil.ahk | 按钮、轴值及阈值 |
| 等待 | — | 等待,等待确定,时间 | WaitGui.ahk,WaitUtil.ahk,TimeGui.ahk,TimeUtil.ahk | 时间、按键、条件和超时 |
| 注释 | — | 注释 | CommentGui.ahk | 多行内容、摘要和分隔符 |
| 区块注释 | — | 区块注释,流程控制 | BlockCommentGui.ahk | 区块标题、颜色和可执行主体 |
| 抓图 | — | 抓图 | ScreenShotGui.ahk | 截图来源、区域和输出位置 |
| 控件信息 | 待核对 | 控件信息,控件操作 | ClassifierCommandGui.ahk,WindowControlUtil.ahk | 控件选择器和坐标结果；5ee0bd58 核对压缩保存中非活动字段的省略 |
| 控件操作 | 待核对 | 控件操作,控件信息 | ClassifierCommandGui.ahk,WindowControlUtil.ahk | 点击、写入、等待和错误结果；5ee0bd58 核对压缩保存中非活动字段的省略 |
| AI判断 | — | AI判断 | ClassifierCommandGui.ahk,AiDecisionUtil.ahk | 来源、问题、选项与结果 |
| YOLO | 待核对 | YOLO | YoloGui.ahk,YoloUtil.ahk | 模型、目标、置信度、坐标和分支；5ee0bd58 核对压缩保存中非活动字段的省略 |
| 翻译 | 待核对 | 翻译 | TranslateGui.ahk,TranslateCommand.ahk,TranslateUtil.ahk | 来源、引擎、语言和术语表；5ee0bd58 核对压缩保存中非活动字段的省略 |
| 进程管理 | — | 进程管理 | ProcessManageGui.ahk,ProcessManageUtil.ahk | 匹配方式、进程信息和列表结果 |
| 定时配置 | — | Timing | TimingGui.ahk | 周期、时间戳和起止时间 |
| 图形节点 | 待核对 | 图形节点,图形开始节点,工具 | MacroGraph*.ahk,GraphMacroUtil.ahk,GraphEditing.cs | RMT@2459126c 仅移除搜索模式文字，未改节点 ID、边或嵌套命令；5ee0bd58 移除旧运行节点入口，核对既有节点与输入输出绑定 |

## MCP 工具与配置流程

工具行按接口名称登记。「工具」表示执行工具链测试。主机的知识检索、真实指令执行等接口不属于这 14 个 MCP 工具。

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
| rmt_instruction_schema | — | 工具 | AiInstructionBuilder.ahk | 指令发现、默认值、枚举与示例 |
| generate_rmt_instruction | — | 工具 | AiInstructionBuilder.ahk | 单条生成、结构参数冲突和失败清理 |
| generate_rmt_config | 已验证 | 工具 | MacroTableStorage.ahk,CommandData.ahk,Configuration.cs | RMT@a5e1a464 MCP@974d90f 完整配置生成、旧名与工作目录回读通过，工具链共 366 次调用 |
| parse_rmt | 待核对 | 工具 | FolderPackager.ahk,IniImportUtil.ahk | 导入、解包、旧配置和损坏包；5ee0bd58 核对清理后的包能否导入 |
| list_rmt_files | 待核对 | 工具 | FolderPackager.ahk | 解包目录、文件数量和相对路径；5ee0bd58 核对清理后文件清单 |
| read_rmt_file | — | 工具 | Toml*.ahk | TOML、INI、编码和截断 |
| write_rmt_file | — | 工具 | Toml*.ahk | 写入、覆盖、编码与路径边界 |
| explain_rmt | — | 工具 | MacroTableStorage.ahk,MacroTableRuntime.ahk | 解读、嵌套命令、缺失引用 |
| validate_rmt | — | 工具 | AiMacroValidation.ahk,CommandData.ahk | 静态校验、序列号和图形边 |
| edit_rmt_macro | — | 工具 | AiMacroEdit.ahk,MacroTables.cs,MacroTableStorage.ahk,MacroClipboardUtil.ahk | 增删改、排序、跨组移动与 ID 保持 |
| pack_rmt | 待核对 | 工具 | FolderPackager.ahk,ShareExportUtil.ahk | 校验后打包、资源及再次导入；5ee0bd58 核对打包时对未引用配置的处理 |
| list_rmt_outputs | — | 工具 | — | 输出目录、文件名和大小 |
| export_rmt_file | 待核对 | 工具 | FolderPackager.ahk,ShareExportUtil.ahk | 导出与 Base64 字节一致性；5ee0bd58 核对导出包中的配置引用 |
| cleanup_rmt_workspace | — | 工具 | — | 指定工作区、过期及全部清理 |
| 导入导出与迁移 | 待核对 | 工具 | SettingMgrGui.ahk,ConfigMergeGui.ahk,FixCompatUtil.ahk,Storage.cs,Compat*.ahk,MergeUtil.ahk,ConfigUtil.ahk | 导入旧包、升级、合并、导出及回读；5ee0bd58 导出前清理未引用配置，核对引用收集和旧包兼容 |
| 共享协议 | 待核对 | 工具 | AiMcp.ahk,AiMcpTransport.cs,McpServer.cs,CommandBuilder.cs,CommandShapes.cs,CurrentCommands.cs,command-catalog.json,SerialUtil.ahk,CommandStorage.ahk,CommandPaths.ahk | MCP@974d90f 运行、搜索和旧名往返已通过。另核对 5ee0bd58 在 CompactCommandData 中对未声明默认值的处理 |
| 通用超时 | — | 网络请求,浏览器,控件信息,控件操作,AI判断,翻译,等待 | TimeoutPolicy.ahk,CommandTimeoutFields.ahk | 单位、重试、默认动作与状态变量 |

## 新增与待归类

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
