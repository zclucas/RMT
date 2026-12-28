# MCP 更新清单

日常改指令时标记对应行。下次更新 MCP 从待办和 Git 差异开始，只复核受影响的指令、旧名、工具和配置路径。版本发布仍执行[版本内容校验第 3 项](版本内容校验.md#3-更新-mcp)。

## 本轮基线

- RMT 源码基线 `2e73eb186e4c6237f70296896a61ba70b5a7ccfe`
- MCP 源码基线 `7a1e365157cade2d8fc9829b13ca474e4466b691`
- 随包版本为 MCP 1.3F8.2。下一轮从上述两个提交检查增量，表内保留各项回归重点。

## 版本号规则

MCP 版本为 `RMT_VERSION.修订号`。例如 RMT 1.3F8 的第一个修订为 `1.3F8.1`，下一个为 `1.3F8.2`。同版修改 `src/Directory.Build.props` 的 `McpRevision`。切换软件版本后用 `scripts/Sync-RmtCatalog.ps1` 更新目录，修订号自动回到 1。同步两仓库的说明，核对 DLL 和 EXE 产品版本、握手及指令查询。配置包仍写软件版本。

## 最近一次验收 · MCP 1.3F8.2

2026-12-27，RMT@2e73eb18 与 MCP@7a1e365。核对 3cd3c4e0、2e73eb18 的两项宿主变更，14 个 MCP 工具和翻译配置字段保持不变。

- **共享协议**核对 4B、9B、35B 和网络模型的工具选择、参数还原及配置生成。`draw_image` 由宿主绘制。本地和网络请求只附带当轮选中的图片，顺序保持一致。单独打开附件不发送图片数据。用 30 组离线流验证工具参数分片、本地 `[DONE]`、远端结束原因及断流拒绝。
- **翻译**核对本地短文本繁转简的 Windows 字形映射、候选字去重和输出长度。覆盖 1、80、81 字，反向转换、扩展汉字、混合文本、术语表和网络请求。解码约束不写入配置。

定向回归通过 91 例翻译、14 个工具共 514 次调用，合计 814 项检查。宿主离线验证 1,404 项（含多图 140 项），另通过 DLL 集成、两种参数形式的 4 个配置包共 32 条翻译指令回读和 850 项增量扫描检查。未调用真实模型、上传图片或执行宏。

### 上次随包更新

2026-12-27，RMT@046a1d4b 与 MCP@7a1e365。5 项已核对，配置包版本仍为 1.3F8。

- **AI 判断**通过 66 例。核对问题和选项的文本类型、来源、否定条件、星期和其他选项，复查编号越界和结果回读。
- **翻译**通过 91 例。同步 10 个目标选项，覆盖自定义语言、简繁文本的 1、80、81 字边界、混合输入、远程超时及全局设置。编辑失败保留原值，非法配置禁止打包。
- **YOLO** 通过 43 例。RMT@61399c6f 仅替换监视器图标，更新目录来源记录，识别参数和分支沿用原规则。
- **`generate_rmt_config`** 核对两种参数形式的互斥、重复字段、触发键和宏回读。保留合法配置名，文件名转换时用 `requested_setting_name` 返回原名。
- **共享协议**在 4B、35B 和 9B 的工具定义间切换，核对原始定义保持不变。RMT.dll 加载随包组件，验证 42 个编辑器入口、2 个搜索别名及配置导入导出。

定向回归 200 例。全量回归 56 组共 2,101 例，14 个工具调用 514 次，3,254 项检查通过。版本校验 36 项通过。连续会话 61 轮共 615 次请求通过。宿主基线离线验证 41 项，未执行实际宏或调用模型。

## 上一轮验收 · MCP 1.3F8.1

2026-12-27，RMT@fc987526 与 MCP@6abf48e。宿主按模型调整工具参数，随包 MCP 版本不变。

- **AI 判断**通过 46 例。核对本地与远程提示、否定条件、星期编号、“其他”选项、整数编号范围和返回值。
- **翻译**通过 45 例。核对本地简繁转换的 1、80、81 字边界、混合文本、术语表、远程请求及超时字段回读。
- **YOLO** 仅界面变更（RMT@61399c6f），监视器改用 PNG 图标。43 例通过，识别参数与分支未变。
- **共享协议与 `generate_rmt_config`** 在 35B、4B、9B 间切换，核对原始工具定义不变、`spec` 和 `spec_json` 互斥、错误 JSON 拒绝及宏内容回读。宿主保留原配置名。中文名按现有规则生成文件名，核对 `name_adjusted` 与包内中文标题。

定向回归 134 例，14 个工具调用 398 次，660 项检查通过。暂存源码与随包组件在隔离目录完成 226 项断言，含 29 次宿主请求。未执行宏或调用实际模型。

### 版本与配置校验

2026-12-27，RMT@61399c6f 与 MCP@6abf48e。配置包沿用软件版本 1.3F8。

- **版本与构建**通过 36 个版本用例。另验证同版同步保留修订号、切换软件版本重置为 1、目标版本不符时阻止部署。
- **共享协议与 `rmt_instruction_schema`** 核对握手、目录、单条查询及 DLL 和 EXE 的版本。RMT.dll 宿主验证 42 个编辑器入口和 2 个兼容搜索名，连续测试 61 轮共 615 次请求。
- **AI 判断与 `validate_rmt`** 核对标签去除首尾空白后的重复项、大小写、空值与返回值。验证错误编辑不改写原配置，引用无效选项的宏无法打包。
- **`generate_rmt_config`** 验证 spec 与 spec_json 互斥、错误 JSON 拒绝、配置名和宏内容回读。

RMT 基线中 YOLO 仅变更监视器图标。复测 AI 判断与 YOLO 共 89 例通过。全量回归 56 组共 2,035 例，14 个工具调用 398 次，2,989 项检查通过。未执行实际宏或调用模型。

## 历史验收 · MCP 2.2.2

2026-12-27，RMT@f19818db 与 MCP@a83a3f4。完成原有 12 项及联动的生成、校验两个工具。此前已验收的运行与四个搜索入口参加全量回归。宏操作菜单调整（5686770b）仅涉及界面。

- **浏览器**（71440d2a）110 例通过。覆盖 PersistProfile 默认关闭、CDP、无痕模式、自定义目录、局部编辑和无效输入。仅验证配置和回读，未启动浏览器或验证真实登录状态。
- **共享协议**（5ee0bd58）覆盖控件信息 30 例、控件操作 43 例、YOLO 43 例、翻译 45 例。核对非活动字段的默认值省略、自定义值保留、停用字段移除及全局设置边界。
- **图形节点**（5ee0bd58）35 例、图形开始节点 28 例通过。新节点使用运行并保留输入和工作目录，旧运行Pro 配置可回读。覆盖游离节点、错误连线和环路。
- **导入导出与迁移**（5ee0bd58）通过 `generate_rmt_config`、`pack_rmt` 追踪 5 个入口及 15 个依赖字段。混合样例导出移除 6 条未引用配置，重打包移除 0 条。逐文件比对工作区，保留旧 INI 和扩展数据。
- **解析与校验**通过 `parse_rmt`、`list_rmt_files`、`export_rmt_file` 核对包内文件、引用和 Base64 字节。`validate_rmt` 仍检查整个工作区，打包会拒绝仍被引用的错误配置。

定向回归 7 组共 334 例，14 个工具调用 394 次，840 项检查通过。全量回归 56 组共 2,027 例，2,902 项检查通过。RMT.dll 加载随包组件完成 31 次请求。用例含预期拒绝，未执行实际宏。

## 历史验收 · MCP 2.2.1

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

- 宿主模型适配按新旧函数定位到判断、翻译、配置生成和共享协议。字形映射归入翻译，任务选工具、当轮附件组装和 `Plugins/RMT/AiAssist.cs` 流式回执归入共享协议。增删或重命名相关方法时同步核对脚本中的 `AI_METHODS`。
- 默认扫描从基线到当前工作区的差异，包含已提交、暂存和未暂存的修改。用 `--committed` 只看已提交内容。扫描结果仅用于定位，未匹配的公共逻辑仍需按实际语义补标。配套仓库对比工具定义、指令指南、原生目录及源码文件。工具实现、公共字段和未归类代码需要人工核对影响范围。未连接配套仓库时只检查 RMT 并提示。
- 用 `--check` 找漏标，用 `--record` 把未标记候选写回「待核对」。新增名称会追加到表尾，补齐关联文件和用例后再测。未登记的新工具要在回归组填「工具」。共享数据类、默认值、枚举和执行器改动按代码位置归类，公共存储变化单独列出，不要把所有指令逐个打勾。
- 用 `--test` 在同级 `RMTMcps-Dev` 跑待办涉及的回归组。可用 `--mcp-root 路径` 指定仓库。工具或公共流程有变化时加跑 14 个工具的往返链路。无任务时不运行测试。定向测试只验证已有断言，新增字段仍要补正例、反例及实际回读断言。新指令至少 20 个不同输入，复杂分支增加用例。
- 每行处理后记录变更来源、MCP 提交及测试结果。出现新变更时重新标记。所有待办处理完并核对未归类差异后，才将两个基线改成实际覆盖的提交，更新随包版本，把已完成行复位为「—」。部分更新不前移全局基线，未完成行留到下一次。
- 共享协议或打包格式变化时加跑兼容回归。发布前执行完整 `build.ps1 -Test` 和宿主集成校验。定向报告位于 MCP 仓库 `Test/output/instruction-matrix-focused.json`，不覆盖全量指令报告。

## 指令

每行第一列为指令名，第三列列出一起验证的组，包含兼容入口。第四列使用源码文件名或通配符。通用步骤为查询 schema、生成、打包、解析和比对关键字段，并检查无效输入的拒绝原因。

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
| 间隔 | 待核对 | 间隔 | IntervalGui.ahk | 固定、随机上下限及变量；仅改为异步开窗，核对初始化与参数回读，执行格式不变 |
| 按键 | 待更新 | 按键,后台按键 | KeyGui.ahk,PresssKeyUtil.ahk | 组合键、长按、目标窗口及异步开窗回读；核对若小兔拒绝无效动作、旧数字和合法中文动作通过 |
| 手柄 | 待核对 | 手柄,按键 | JoyGui.ahk,JoyNameUtil.ahk | 按钮与模拟轴；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 搜索 | 待更新 | 搜索,搜索Pro,搜索All,搜索Combo | SearchProGui.ahk,SearchUtil.ahk,SearchAssets.ahk,SearchImageAssetUtil.ahk | 显式模式、窗口、OCR、重试和结果变量；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数 |
| 搜索Pro | 待更新 | 搜索Pro,搜索 | SearchProGui.ahk,SearchUtil.ahk | 新包使用搜索，旧序列号和原文件回读；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数 |
| 搜索All | — | 搜索All,搜索 | SearchAllUtil.ahk,SearchUtil.ahk | 模式 1、结果数组、排序和旧包缺省模式 |
| 搜索Combo | 待更新 | 搜索Combo,搜索 | SearchComboGui.ahk,SearchUtil.ahk | 非空目标、满足数、各目标 OCR 和取样；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 移动 | 待核对 | 移动,鼠标移动 | MouseMoveGui.ahk,MouseMoveUtil.ahk | 绝对与相对坐标；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 鼠标 | 待更新 | 鼠标,后台鼠标,移动Pro,鼠标移动Pro | MMProGui.ahk,HumanMouse.ahk,MouseMoveUtil.ahk | 动作、对象、窗口基准、拖拽和滚轮；仅编辑界面，F1 后台取点自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留，执行语义不变；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 增量移动 | 待核对 | 增量移动,移动 | DeltaMoveGui.ahk | 总偏移、分步次数和间隔；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 后台鼠标 | 待更新 | 后台鼠标,鼠标 | MMProGui.ahk | 窗口绑定和滚轮方向。本次仅调整虚拟光标透明绘制和图标偏移，指令参数与实际点击坐标不变；仅编辑界面，F1 后台取点自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留，执行语义不变；仅调整开窗与热键启用时机，参数和执行逻辑不变 |
| 输入 | 待核对 | 输入 | InputGui.ahk,InputUtil.ahk | 输入种类、选项、取消与保存；异步开窗，不改变指令格式 |
| 输出 | 待核对 | 输出 | OutputGui.ahk,CursorOutputTip.ahk | 剪切板、悬浮显示、变量和转义；异步开窗，不改变指令格式 |
| 提示 | 待核对 | 提示,倒计时 | PromptGui.ahk,PromptUtil.ahk,CountDownUtil.ahk | 提示类型、时长、倒计时结束分支；异步开窗，指令参数和执行逻辑不变 |
| 循环 | 待更新 | 循环,流程控制 | LoopGui.ahk,CompareUtil.ahk | 循环体、次数、退出条件；逻辑树共享粘贴拒绝直接及间接自引用；异步开窗，不改变指令格式 |
| 宏操作 | 待核对 | 宏操作 | SubMacroGui.ahk,TableLocator.ahk | 目标 Serial、FoldID 和调用类型；异步开窗，不改变指令格式 |
| 变量 | 待核对 | 变量 | VariableGui.ahk,VariableAssignment.ahk | 赋值、随机数、作用域和多行数组；异步开窗，不改变指令格式 |
| 变量提取 | 待更新 | 变量提取 | ExVariable*Gui.ahk | 来源、占位符和输出变量；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数；异步开窗，指令参数和执行逻辑不变 |
| 如果 | 待核对 | 如果,流程控制 | CompareGui.ahk,CompareUtil.ahk | 操作数版本、真假分支；异步开窗，指令参数和执行逻辑不变 |
| 如果Pro | 待更新 | 如果Pro,流程控制 | ComparePro*Gui.ahk,CompareUtil.ahk | 分支顺序、默认分支和比较符；删除条件同步移除 ControlTypeArr 对应项；异步开窗，不改变指令格式 |
| 流程控制 | 待核对 | 流程控制,循环,如果,区块注释 | FlowControlGui.ahk,FlowControl.cs | 内联动作、层数、带下划线变量；异步开窗，不改变指令格式 |
| 运算 | 待核对 | 运算 | Operation*Gui.ahk,ExpressUtil.ahk,Expression.cs | 表达式和结果数组；异步开窗，不改变指令格式 |
| 运行 | 待核对 | 运行,运行Pro | RunGui.ahk,RunOptions.cs | 四种模式、旧名、工作目录、输入输出和环境变量；异步开窗，不改变指令格式 |
| 文件读写 | 待核对 | 文件读写,Excel | FileIOGui.ahk,FileIOUtil.ahk | 文件管理、编码、覆盖策略和目标路径；异步开窗，不改变指令格式 |
| Excel | 待核对 | Excel,文件读写 | FileIOGui.ahk,FileIOUtil.ahk,*ExcelUtil.ahk | 工作表、行列范围和条件标记；异步开窗，不改变指令格式 |
| 网络请求 | 待核对 | 网络请求 | HttpRequestGui.ahk,HttpRequestUtil.ahk | URL、Header、Body、超时与响应；异步开窗，不改变指令格式 |
| 浏览器 | 待更新 | 浏览器 | Browser*.ahk,CommandStorage.cs | 动作、选择器、标签页、结果变量、持久化目录、CDP 和无痕模式；核对 Firefox 路径识别、WebDriver BiDi 连接及标签页切换；异步开窗，指令参数和执行逻辑不变 |
| 文本处理 | 待核对 | 文本处理 | TextOps*.ahk | 类型、参数模式、时间戳和数组输出；异步开窗，不改变指令格式 |
| 数组 | 待核对 | 数组 | ArrayGui.ahk,ArrayUtil.ahk | 初始化、索引和嵌套值；异步开窗，不改变指令格式 |
| RMT指令 | 待核对 | RMT指令 | RMTCMDGui.ahk,RmtCmdUtil.ahk | 指令类别、动作与模块定位；异步开窗，不改变指令格式 |
| 窗口信息 | 待核对 | 窗口信息,窗口操作 | WindowManageGui.ahk,WindowBinding.ahk | 匹配方式和结果变量顺序；仅释放编辑窗口构建树，指令参数和执行逻辑不变 |
| 窗口操作 | 待核对 | 窗口操作,窗口管理 | WindowManageGui.ahk,WindowBinding.ahk | 位置、尺寸和透明度；仅释放编辑窗口构建树，指令参数和执行逻辑不变 |
| 按键检测 | 待核对 | 按键检测,手柄检测 | KeyCheckGui.ahk | 键名、状态和组合条件；异步开窗，不改变指令格式 |
| 手柄检测 | 待核对 | 手柄检测,按键检测 | JoyCheckGui.ahk,JoyNameUtil.ahk | 按钮、轴值及阈值；仅释放编辑窗口构建树，指令参数和执行逻辑不变 |
| 等待 | 待核对 | 等待,等待确定,时间 | WaitGui.ahk,WaitUtil.ahk,TimeGui.ahk,TimeUtil.ahk | 时间、按键、条件和超时；异步开窗，不改变指令格式 |
| 注释 | 待核对 | 注释 | CommentGui.ahk | 多行内容、摘要和分隔符；仅改为异步开窗，核对初始化与参数回读，执行格式不变 |
| 区块注释 | 待核对 | 区块注释,流程控制 | BlockCommentGui.ahk | 区块标题、颜色和可执行主体；异步开窗，不改变指令格式 |
| 抓图 | 待更新 | 抓图 | ScreenShotGui.ahk | 截图来源、区域和输出位置；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数；异步开窗，指令参数和执行逻辑不变 |
| 控件信息 | 待核对 | 控件信息,控件操作 | ClassifierCommandGui.ahk,WindowControlUtil.ahk,CommandStorage.cs | 选择器、坐标结果及非活动默认值省略；同文件仅调整 AI 判断的 F1 框选，核对控件拾取仍走独立选择器；异步开窗，不改变指令格式 |
| 控件操作 | 待核对 | 控件操作,控件信息 | ClassifierCommandGui.ahk,WindowControlUtil.ahk,CommandStorage.cs | 点击、写入、等待、错误结果及非活动默认值省略；同文件仅调整 AI 判断的 F1 框选，核对控件拾取仍走独立选择器；异步开窗，不改变指令格式 |
| AI判断 | 待更新 | AI判断 | ClassifierCommandGui.ahk,AiDecisionUtil.ahk | 来源、问题和选项类型、否定条件、编号范围与结果回读；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数；异步开窗，不改变指令格式 |
| YOLO | 待更新 | YOLO | YoloGui.ahk,YoloUtil.ahk,CommandStorage.cs | 模型、目标、置信度、坐标、分支与非活动默认值省略；F1 窗口框选自动填写默认目标，核对窗口信息、客户区坐标和已有绑定保留；核对统一判断提示、选项编号与接口参数；图形节点复制时真、假分支指令独立；编辑器建窗后初始化目标列表，核对回读 |
| 翻译 | 待更新 | 翻译 | TranslateGui.ahk,TranslateCommand.ahk,TranslateUtil.ahk,CommandStorage.cs | 聊天不改写原文，独立翻译指令核对来源、目标和自定义语言、本地繁转简字形映射与 80 字边界、混合文本、远程超时、全局引擎及术语表的保存边界；图形节点新增与复制使用独立序列号；异步开窗，不改变指令格式 |
| 进程管理 | 待核对 | 进程管理 | ProcessManageGui.ahk,ProcessManageUtil.ahk | 匹配方式、进程信息和列表结果；异步开窗，不改变指令格式 |
| 定时配置 | — | Timing | TimingGui.ahk | 周期、时间戳和起止时间 |
| 图形节点 | 待更新 | 图形节点,图形开始节点,工具 | MacroGraph*.ahk,GraphMacroUtil.ahk,GraphEditing.cs,CommandStorage.cs | 节点 ID、连线、游离节点、布局偏移、嵌套指令和旧运行节点输入输出；复制保留间隔和按键内联参数，翻译与 YOLO 分支应独立存储 |

## MCP 工具与配置流程

工具行按接口名称登记。「工具」表示执行工具链测试。主机的知识检索、真实指令执行等接口不属于这 14 个 MCP 工具。

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
| 版本与构建 | — | 工具 | Directory.Build.props,RMTMcps.*.csproj,build.ps1,Sync-RmtCatalog.ps1 | 软件版本与修订号、握手、产品版本和部署目标 |
| rmt_instruction_schema | 待核对 | 工具 | AiInstructionBuilder.ahk | 按需加载后核对 kind 原样传递、指令发现、默认值、枚举、示例及目录和单条查询的 mcp_version 与 rmt_version |
| generate_rmt_instruction | 待核对 | 工具 | AiInstructionBuilder.ahk | 回执改用 search_tools 引导查找直接操作，核对单条生成、结构参数冲突和失败清理 |
| generate_rmt_config | 待核对 | 工具 | MacroTableStorage.ahk,CommandData.ahk,Configuration.cs,ProfileExport.cs | 验证 MCP 已拒绝的参数不得回退保存；检索加载配置工具后验证 spec 与 spec_json 互斥、配置原名与映射、触发键与宏回读、旧名、工作目录与包内未引用配置清理 |
| parse_rmt | — | 工具 | FolderPackager.ahk,IniImportUtil.ahk | 导入、解包、旧配置、清理后回读和损坏包 |
| list_rmt_files | — | 工具 | FolderPackager.ahk | 解包目录、清理后文件清单、数量和相对路径 |
| read_rmt_file | — | 工具 | Toml*.ahk | TOML、INI、编码和截断 |
| write_rmt_file | — | 工具 | Toml*.ahk | 写入、覆盖、编码与路径边界 |
| explain_rmt | — | 工具 | MacroTableStorage.ahk,MacroTableRuntime.ahk | 解读、嵌套命令、缺失引用 |
| validate_rmt | 待更新 | 工具 | AiMacroValidation.ahk,CommandData.ahk,Configuration.cs | 主机内联按键动作与 MCP 校验一致性、工作区全量校验、序列号、分支引用、图形边和 AI 判断重复选项 |
| edit_rmt_macro | 待更新 | 工具 | AiMacroEdit.ahk,MacroTables.cs,MacroTableStorage.ahk,MacroClipboardUtil.ahk | 内联指令无独立配置时预览需明确报错，核对启用与跳过、增删改、排序、跨组移动与 ID 保持 |
| pack_rmt | — | 工具 | FolderPackager.ahk,ShareExportUtil.ahk,ProfileExport.cs | 导出副本清理、校验、资源保留、重复打包与再导入 |
| list_rmt_outputs | — | 工具 | — | 输出目录、文件名和大小 |
| export_rmt_file | — | 工具 | FolderPackager.ahk,ShareExportUtil.ahk | Base64 字节一致性及导出包引用完整性 |
| cleanup_rmt_workspace | — | 工具 | — | 指定工作区、过期及全部清理 |
| 导入导出与迁移 | 待更新 | 工具 | SettingMgrGui.ahk,ConfigMergeGui.ahk,FixCompatUtil.ahk,Storage.cs,Compat*.ahk,MergeUtil.ahk,ConfigUtil.ahk,ProfileExport.cs | 导入旧包、升级、合并、引用追踪与导出清理，原工作区保持不变；TOML 解析失败拒绝覆盖，修复文件后可重试 |
| 共享协议 | 待更新 | 工具 | AiAgentTools.ahk,AiMcp.ahk,AiMcpTransport.cs,McpServer.cs,CommandBuilder.cs,CommandShapes.cs,CurrentCommands.cs,command-catalog.json,SerialUtil.ahk,CommandStorage.ahk,CommandPaths.ahk,CommandStorage.cs | 原文与 auto、模型检索工具和技能、知识摘录 limit 与 max_chars（默认 4 段，每段 1200 字，验证显式覆盖）、工作区相对目录和读文件 offset、二进制拒读、宏列表禁用状态和触发类型、更新宏必填序号、直接指令字段与可执行枚举、本地推理异常单次重试、长回执预算及重复结果停止、JSON 控制字符和非 BMP 文本往返、MCP 动态 schema、权限撤回、宏目标复核、宿主绘图、模型切换、仅发送当轮附件栏图片及多图顺序、流式结束与断流拒绝、原始工具定义与参数还原、旧名、命令构建、字段压缩及未声明默认值的处理 |
| 通用超时 | — | 网络请求,浏览器,控件信息,控件操作,AI判断,翻译,等待 | TimeoutPolicy.ahk,CommandTimeoutFields.ahk | 单位、重试、默认动作与状态变量 |

## 新增与待归类

- 桌宠2新增 ShowPet2、Pet2Hotkey、Pet2Scale、Pet2Theme、Pet2HideFullscreen、Pet2ShowButtons 和 Pet2SayKind。角色在 18 帧待机循环间穿插 30 帧「没钱了」动作，仅影响显示，保留语音和主题交互按钮。核对双宠独立启停和设置重置。
- 界面设置中增加外设卡片。PeripheralDisplayType（1 不显示、2 键鼠、3 键鼠游戏、4 手柄、5 仅键盘，键盘选项排在键鼠前），PeripheralScale（40～150）。核对默认关闭、旧配置迁移、滑块联动、切换与重置。固定跟随主题、全屏不隐藏，手柄跟随 TriggerJoyType。未更改宏指令和 MCP 工具参数。

- 翻译模型（仅界面）在下载页提示推荐内存、CPU 支持和 GPU 加速显存，未改变设备选择、指令参数或推理逻辑。

- 若小兔（仅界面）调整下载页三款模型的内存和显存建议，模型加载策略、MCP 参数和执行语义不变。

- 若小兔对话窗口调整历史显示、长文排版和附件预览，历史文件写入失败时保留当前对话，不改变模型上下文、MCP 工具参数和执行语义。

目标窗口编辑器（仅界面）更换图标并自适应高度，F1 取窗切换来源、同步填写句柄，关闭后保留鼠标、按键等编辑器的 F1。绑定格式、坐标换算和指令执行语义不变。

软件状态图标（仅界面）调整标题栏、监视器和托盘的图标资源与缩放，未改动状态判断、指令参数或执行语义。

| 名称 | 状态 | 回归组 | 关联文件 | 变化与验收重点 |
|---|---|---|---|---|
