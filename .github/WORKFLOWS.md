# GitHub Actions 工作流

## 编译校验（pr-check.yml）

PR 创建或更新、Dev 分支推送时执行编译与源码编码检查。不打包发行、不发布附件。

## SignPath签名（signpath.yml）

在 GitHub Actions 选择「SignPath签名」并手动运行。使用 GitHub 托管的 Windows runner，按 `.github/signpath-artifact.xml` 准备 x64、x86 两个架构的 EXE/DLL，上传包含 `RMT/x64/…` 和 `RMT/x86/…` 的 ZIP，调用 `test-signing` 并保存签名结果。不创建 Release，也不调用正式签名策略。

- 必需仓库 Actions secret：`SIGNPATH_API_TOKEN`，使用有 `test-signing` 提交权限的 CI builds 用户 Token。
- 组织 ID：`ef274ca8-0e9b-4594-abdd-7f51300e0206`；项目 slug：`RMT`。
- 默认使用 SignPath 项目的默认 Artifact Configuration，网站配置必须与 `.github/signpath-artifact.xml` 同步。需要指定非默认配置时，设置仓库 Actions variable `SIGNPATH_ARTIFACT_CONFIGURATION_SLUG`。
- SignPath 侧需将项目关联到可信构建系统 `GitHub.com`，并按要求授权 SignPath GitHub App 访问 RMT 仓库。
- 当前清单为 x64 42 个、x86 33 个文件。主程序、Worker、更新程序和 XAML 引擎从当前源码编译；其他文件从仓库按发行路径选取，Browser、ShmVar 按架构映射。缺少文件、重复路径、已签名文件仍列在清单中均报错，不静默缩减网站要求的文件集合。
- 成功后下载 `RMT-test-signed`，内部为 `RMT/x64/…` 与 `RMT/x86/…`。仅包含清单要求的二进制文件，不是完整可运行发行包；自签名测试证书通常不受 Windows 信任。
- 工作流逐项检查返回文件集合和签名、拒绝哈希损坏；`RMT-signing-report` 保存 XML 和每个文件的 SHA-256、签名状态、签名者，运行摘要记录 SignPath 请求链接。
- 清单包含第三方二进制，本流程仅用于自签名测试。正式证书使用范围需按基金会要求确认，不能因测试签名成功就认定第三方文件可以正式签名。
- 上传前后的文件都放在 `Test/output/signpath/`；失败的请求详情在 SignPath 查看。签名最多等待 20 分钟，若策略要求审批，应在等待期间审批。

## Github资源管理（release.yml）

GitHub 的发行版、资源附件、清单和资源标签均由此入口管理。

`consolidate-common` 将 VIIPER、Tesseract OCR 独立发行附件迁入 Common，保留旧版本依赖后退役独立 Release；定向同步旧依赖，再同步 Common 整个标签，校验完成后清理对应 GitCode Release。

同时核对 Tesseract、RapidOCR、Voice 双架构包，清理已入包且无历史清单引用的模型散文件；逐项比对大小与 SHA-256 后更新 Common 清单，再删除重复附件。Common 整标签同步在回读校验后清理 GitCode 多余散文件。新版本只收录策略中声明的共享资源。

- 版本标签 `v*` 推送：校验版本号、语言包和更新日志，双架构打包，发布本仓库 Release 与附件，再发布 RMTAssets 分层资源。
- 手动运行：默认 `inspect` 只查看 GitHub 发行列表；可选择共享资源更新、清单补齐、发行说明与标签排序整理、历史资源迁移、恢复或废弃资源清理。
- GitHub 写操作使用 `RMT_RESOURCE_PROVIDER=github`，不直接修改 GitCode。
- 测试版两个架构的资源发布完整后，校验保留版本的资源依赖，再删除更早的测试版 Release 与资源；正式版和共享资源保持保留。
- 发布或维护成功后调用 `GitCode同步`，读取已完成的 GitHub 资源并同步到 GitCode。
- 版本发布的 GitCode 同步成功后，自动调用 `publish_forum_release.py`：按同一模板生成正文和折叠更新日志、创建或更新该版本话题、在所属分类置顶，验证成功后删除旧测试版发布帖。测试版仅保留最新一版；正式版发布后清理更早的测试帖。失败时保留旧帖，重跑复用已有版本帖。
- 论坛连接只需配置一次仓库 secret `FORUM_API_KEY`，使用现有官方发布账号的 API 密钥；可选变量 `FORUM_API_USERNAME` 默认 `Bot`。不按版本配置密钥、帖子编号、模板或清理名单。此步骤仅管理测试内容/版本发布分类中由 Bot 或 ruomengtu 发布且标题符合发布格式的话题，不处理用户反馈或分类说明帖。
- 已删除按历史 run 手动补传；版本发布仅消费本次打包产物，校验标签及提交一致性。

手动维护模式：`shared-url`、`complete-catalogs`、`presentation`、`normalize`、`catalog-names`、`retire-obsolete`、`prerelease-cleanup`、`restore-stable`、`migrate`、`sponsor-cleanup`。既有版本依赖与正式版附件保护规则保持有效。

论坛发布可单独重跑：`python .github/scripts/publish_forum_release.py --tag v1.3F4` 只生成计划和 HTML；增加 `--apply` 执行完整流程。密钥仅从环境变量读取。运行结果与旧帖备份写入 runner 临时目录，本地默认写入 `Test/output/`。网页卡片按发布分类、标题版本及架构统一识别，无需为新版本登记帖子 ID。

测试帖（分类 97）公开展示介绍、更新日志和反馈；测试包链接只写入「测试版下载」（分类 99，注册用户可读）的配套下载帖。发布脚本先验证下载分类的服务端权限，再生成或复用下载帖并更新公开入口。旧测试版的公开帖和配套下载帖一起清理。正式版及历史正式版下载保持公开，不套用登录限制。

下载按钮由论坛「帖子详情排版」组件的共用 CSS 统一渲染：GitCode / GitHub 渠道图标各自搭配下载图标，两个按钮等宽，统一高度 44px。图标复用 `Main/Util/DownloadSourceImages.ahk`（Simple Icons CC0 + Fluent MIT），无需逐版本设置。两个渠道仍按 GitCode、GitHub 的顺序生成，保留可访问的渠道和架构文字。

## GitCode同步（sync-gitcode.yml）

全部 GitCode 写操作集中到此工作流，GitHub 令牌只读。

- 分支/标签推送、创建、删除及每日北京时间 12:17：镜像 GitHub 的分支和标签。
- 标签推送或 GitHub Release 发布、编辑：额外同步本仓库发行版及附件。
- Github资源管理成功后的内部调用 `mirror-all`：同步代码、本仓库发行附件以及 RMTAssets 资源附件与清单。
- 全量附件校验成功后，删除 GitHub 已退役的旧测试版镜像；保留正式版、共享资源及较新测试版。按标签或附件同步不执行此清理。
- 手动 `mirror`：同步两仓库；`sync`：仅同步资源，可按标签或附件过滤。
- 手动默认 `plan-presentation`：只预览 GitCode 发行顺序；`rebuild-presentation`：按校验备份重建 GitCode 发行顺序。

两个管理入口共用资源写入并发组，顺序执行，避免一边发布一边读取未完成资源。
历史维护能力已经迁入相应平台入口，不再保留独立资源上传、资源维护工作流。
