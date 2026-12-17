# GitHub Actions 工作流

## 编译校验（pr-check.yml）

PR 创建或更新、Dev 分支推送时，先在 Ubuntu 检查源码编码和七种语言包，再分别在 Windows 编译 x64、x86 主程序、Worker 和更新程序。流程图共 5 个节点：「检查源码编码 → 检查语言词条 → 双架构编译 / 可选模型验证」。

## SignPath签名（signpath.yml）

在 GitHub Actions 选择「SignPath签名」并手动运行。使用 GitHub 托管的 Windows runner，按 `.github/signpath-artifact.xml` 准备 x64、x86 两个架构的 EXE/DLL，上传包含 `RMT/x64/…` 和 `RMT/x86/…` 的 ZIP，调用 `test-signing` 并保存签名结果。不创建 Release，也不调用正式签名策略。

签名节点按实际对象划分：「RMT 检查 x64/x86 签名清单 → 分别编译 x64、x86 待签名文件 → 合并双架构签名包 → SignPath 同步清单并签名 x64/x86 → 核验文件签名」。清单检查提前核对 75 个路径及其来源，避免编译后才发现文件缺失。各阶段通过本次运行的 artifact ID 传递文件，签名密钥只提供给签名阶段。只有整个工作流成功后，`RMT-test-signed` 才算校验通过。

- 必需仓库 Actions secret：`SIGNPATH_API_TOKEN`，使用有 `test-signing` 提交权限的 CI builds 用户 Token。
- 组织 ID：`ef274ca8-0e9b-4594-abdd-7f51300e0206`；项目 slug：`RMT`。
- 默认读取 SignPath 项目的默认 Artifact Configuration；需要指定其他配置时，设置仓库 Actions variable `SIGNPATH_ARTIFACT_CONFIGURATION_SLUG`。同步成功后将解析出的 slug 显式传给签名步骤。
- 签名前自动比较服务器 XML 与 `.github/signpath-artifact.xml`，有变化时调用 `EditXml` 更新并回读核对；内容一致时跳过写入。读取、更新或核对失败均停止签名，不自动创建配置或修改项目默认配置。
- 可配置独立 Actions secret `SIGNPATH_CONFIGURATION_API_TOKEN`，使用具有 RMT 项目 Configurator 权限的账号；未配置时沿用 `SIGNPATH_API_TOKEN`，需要更新时该账号也必须有配置权限。普通签名提交权限不足以修改 XML。不要在工作流中输出 Token。
- 所有分支的此工作流共用并发组，串行执行，避免覆盖服务器配置；运行摘要显示配置 slug 及是否更新。外部人工修改仍需避开同步和签名时段。
- SignPath 侧需将项目关联到可信构建系统 `GitHub.com`，并按要求授权 SignPath GitHub App 访问 RMT 仓库。
- 当前清单为 x64 42 个、x86 33 个文件。主程序、Worker、更新程序和 XAML 引擎从当前源码编译；其他文件从仓库按发行路径选取，Browser、ShmVar 按架构映射。缺少文件、重复路径、已签名文件仍列在清单中均报错，不静默缩减网站要求的文件集合。
- 成功后下载 `RMT-test-signed`，内部为 `RMT/x64/…` 与 `RMT/x86/…`。仅包含清单要求的二进制文件，不是完整可运行发行包；自签名测试证书通常不受 Windows 信任。
- 工作流逐项检查返回文件集合和签名、拒绝哈希损坏；`RMT-signing-report` 保存 XML 和每个文件的 SHA-256、签名状态、签名者，运行摘要记录 SignPath 请求链接。
- 清单包含第三方二进制，本流程仅用于自签名测试。正式证书使用范围需按基金会要求确认，不能因测试签名成功就认定第三方文件可以正式签名。
- 上传前后的文件都放在 `Test/output/signpath/`；失败的请求详情在 SignPath 查看。签名最多等待 20 分钟，若策略要求审批，应在等待期间审批。

### 本地维护与桌面导出

`.github/signpath-artifact.xml` 纳入 Git 保存，是唯一签名清单。当前与桌面 `RMT` 的 75 个路径一致。资源增删、改名或移动时，核对待签名范围，更新 XML 和脚本中的来源映射；已有上游签名的文件不加入待签名集合。

在项目根目录运行：

```powershell
pwsh -File .github/scripts/signpath-artifacts.ps1 -Mode Check
pwsh -File .github/scripts/signpath-artifacts.ps1 -Mode Export
```

`Export` 复用 CI 的双架构编译与文件集合校验，将当前源码编译的主程序、Worker、更新程序、XAML 引擎与其他待签名资源整合到桌面新建的 `RMT-signpath-时间戳/`，保留已有桌面 `RMT`。中间文件放在 `Test/output/signpath/`。需要本机安装双架构 AutoHotkey 和 Ahk2Exe；可通过 `A2X`、`AHK64`、`AHK32` 环境变量覆盖工具路径。

- `RMT/x64/`、`RMT/x86/`：双架构待签名文件。
- `RMT.zip`：内部路径从 `RMT/` 开始，与 XML 逐项核对。
- `signpath-artifact.xml`：复制到服务器 SignPath Artifact Configuration 的配置。
- `signpath-files.txt`：供人工核对的路径列表，由 XML 生成，不单独维护。

可用 `-ExportDirectory` 指定尚不存在的导出目录。清单变化后重新导出，用于本地核对或手动上传；服务器 XML 由签名 CI 自动同步，也可手动更新。桌面导出本身不会提交签名请求或修改服务器。

## Github资源管理（release.yml）

GitHub 的发行版、资源附件、清单和资源标签均由此入口管理，节点明确标出仓库、架构和 Release 类型：

- 构建：`RMT/Assets · 构建 x64/x86 资源` → `RMT/Assets · 核验版本及资源哈希`。
- RMT：创建草稿 Release → 分别上传 x64、x86 Release 附件。
- Assets：发布 Patch Release → 发布 Common Release → 发布版本 Release → 刷新 Patch/Common 清单。
- 收尾：公开完整 RMT Release → 清理旧测试 Release → GitCode同步。
- 维护节点统一显示「资源管理」；具体操作由手动参数选择，在步骤日志中查看。

版本资源包 `RMTAssets_<架构>/RMT.zip` 供文件校验使用，包含 `Plugins/RMTMcps/` 内置组件、`Docs/index.html`、`Docs/Knowledge/files.txt` 和清单中的 Markdown。完整包和修复包均校验这组文件，禁止携带 `Docs/MyKnowledge/`、对应的旧版中转目录或 `Cache/AI/`。知识库索引脚本由 `FileInstall` 嵌入主程序。签名导出的同名 ZIP 使用独立的签名清单。

x64、x86 共用一个版本 Release，各自上传一个附件；不会为同一版本创建两个重复 Release。新 Release 在两个架构附件、版本资源及共享清单均就绪前保持草稿。构建产物按架构保存，元数据单独保存，发布附件时仅下载对应架构。

打包完成后先保存产物，发布任务只消费本次构建的 artifact ID，并核对提交、标签、双架构包大小与 SHA-256。资源发布也复核同一份构建信息。正式证书尚未启用，发行包标记为 `unsigned`，独立测试签名产物不进入发行链路。

`consolidate-common` 将 VIIPER、Tesseract OCR 独立发行附件迁入 Common，保留旧版本依赖后退役独立 Release；定向同步旧依赖，再同步 Common 整个标签，校验完成后清理对应 GitCode Release。

同时核对 Tesseract、RapidOCR、Voice 双架构包，清理已入包且无历史清单引用的模型散文件；逐项比对大小与 SHA-256 后更新 Common 清单，再删除重复附件。Common 整标签同步在回读校验后清理 GitCode 多余散文件。新版本只收录策略中声明的共享资源。

OCR 与 YOLO 的可选模型清单固定在 `Scripts/OptionalModelResources.json`，记录来源、大小及 SHA-256。运行 `python Scripts/PrepareOptionalModels.py` 可在 `Test/output/optional-models` 重建十一份 OCR Common 附件和一份 YOLO 合包输入：八种 Tesseract 语言包、RapidOCR tiny/small/medium 统一模型及 Ultralytics 原生输出格式的 YOLO26n 检测模型。模型包随附许可证，不增加待签名 EXE/DLL。YOLO26n 独立模型 ZIP 仅作为合包输入；发行时由 `Scripts/PrepareYoloResources.py` 与各架构的四个 DLL 合并为 `Yolo.zip`，发布为 `Yolo_x64.zip`、`Yolo_x86.zip`，扩展面板只显示一个「YOLO」条目。

- 版本标签 `v*` 推送：校验版本号、语言包和更新日志，双架构打包，发布本仓库 Release 与附件，再发布 RMTAssets 分层资源。
- 手动运行：默认 `inspect` 只查看 GitHub 发行列表；可选择共享资源更新、清单补齐、发行说明与标签排序整理、历史资源迁移、恢复或废弃资源清理。
- `build-only`：按当前源码版本完整打包 x64/x86，校验包内容和哈希并保存产物；不会创建标签、发布发行包、同步资源或发布论坛帖子。
- `shared-url` 完成后仅同步指定标签下的对应附件，避免单文件维护触发全部历史发行包回读。
- GitHub 写操作使用 `RMT_RESOURCE_PROVIDER=github`，不直接修改 GitCode。
- 测试版两个架构的资源发布完整后，校验保留版本的资源依赖，再删除更早的测试版 Release 与资源；正式版和共享资源保持保留。
- 发布或维护成功后统一进入一个「GitCode同步」节点，内部步骤读取已完成的 GitHub 资源并同步到 GitCode，不展开子工作流节点。
- 已删除按历史 run 手动补传；版本发布仅消费本次打包产物，校验标签及提交一致性。

手动维护模式：`shared-url`、`complete-catalogs`、`presentation`、`normalize`、`catalog-names`、`retire-obsolete`、`prerelease-cleanup`、`restore-stable`、`migrate`、`sponsor-cleanup`。既有版本依赖与正式版附件保护规则保持有效。

已移除自动创建、更新、置顶及清理论坛版本帖的任务与专用脚本，资源发布不再依赖论坛密钥。

## GitCode同步（sync-gitcode.yml）

独立运行本工作流时，GitHub 令牌只读，按仓库和 Release 类型显示节点；Github资源管理中则合并为一个「GitCode同步」节点，调用相同同步脚本：

- RMT：同步代码、分支、标签 → 同步 RMT Release。
- Assets：先归档历史依赖，再同步 Patch Release → Common Release → 版本 Release。
- 定向维护：节点显示「资源管理」，具体目标和操作在步骤日志中查看。

历史依赖先同步，版本清单最后同步；只有全部阶段成功才清理过时镜像。每个节点调用对应范围的同步命令，不重复执行全量同步。

- 分支/标签推送、创建、删除及每日北京时间 12:17：镜像 GitHub 的分支和标签。
- 标签推送或 GitHub Release 发布、编辑：额外同步本仓库发行版及附件。
- Github资源管理成功后的「GitCode同步」节点：同步代码、本仓库发行附件以及 RMTAssets 资源附件与清单。
- 全量附件校验成功后，删除 GitHub 已退役的旧测试版镜像；保留正式版、共享资源及较新测试版。按标签或附件同步不执行此清理。
- 手动 `mirror`：同步两仓库；`sync`：仅同步资源，可按标签或附件过滤。
- 手动默认 `plan-presentation`：只预览 GitCode 发行顺序；`rebuild-presentation`：按校验备份重建 GitCode 发行顺序。

两个管理入口在整条发布/同步链路持有同一资源写入锁，避免多个版本交叉修改共享资源。发行流程在自身的「GitCode同步」节点内执行同步，复用同一把锁，不再调用并展开子工作流。只读查看及 build-only 使用独立构建并发组。
历史维护能力已经迁入相应平台入口，不再保留独立资源上传、资源维护工作流。

超过 200 MB 的新资源禁止上传至 Assets，直接使用上游下载地址。现有历史清单依赖保持可回溯；当前翻译模型入口直接使用 ModelScope/Hugging Face。RapidOCR small/medium 保持上游 opset 11 图和权重，仅将 IR 标记兼容为 9，并从识别模型元数据生成配套字典，兼容 x86 ORT 1.15。
