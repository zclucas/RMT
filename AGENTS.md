# 临时文件与测试内容

- 测试脚本、测试夹具、参考网页、界面原型、验证截图及其他临时产物，统一放在项目根目录的 `Test/` 下。
- 按用途建立子目录，例如 `Test/scripts/`、`Test/reference/`、`Test/output/`；脚本生成的测试结果也写入该目录。
- `Test/` 已加入 `.gitignore`，不要强制将其中内容加入 Git，也不要把临时测试内容放入正式源码、文档或打包资源目录。

# XAML 输入框

- 后续新增的单行输入框使用 `Style="{StaticResource RmtSingleLineTextBox}"`，文字起点与普通下拉框对齐。
- 后续新增的多行输入框使用 `Style="{StaticResource RmtMultiLineTextBox}"`，文字顶部留白比原指令编辑器多行输入框少 6 个设备无关像素。
- 使用 AHK 构建控件时，通过 `.Style("{StaticResource RmtSingleLineTextBox}")` 或 `.Style("{StaticResource RmtMultiLineTextBox}")` 引用样式。保留已有输入框的布局。

# XAML 表单标签

- 新增或调整指令编辑器表单时，每列标签按 5 个中文字加 1 个全角冒号的宽度预留，随当前字号变化。输入控件紧接标签列，同列起点对齐。
- 标签简写到 5 个字以内。悬停提示只用于补充用法、取值或限制等信息。

# 指令编辑器基类

- 指令编辑器之间**不共用代码**：窗口生命周期（`ShowGui` / `Hwnd` / `_CloseWindow` / `OnWindowClosing` / `OnWindowLoad` / `OnClickSureBtn` / `_ComboPush` / `_flushBatch`）各写各的，不要为省几行而抽基类或互相继承。
- `CommentGui` 只是「注释」这一条指令的编辑器，是独立类，**不是基类**。它的 `SerialStr` / `Data` 是注释业务字段，其他编辑器继承它只会白拿两个用不上的字段。
- 新增指令编辑器直接写 `class XxxGui {`，不要 `extends CommentGui`。
- `Main/MacroGraph/MacroGraphGui.ahk` 里的 `this.CommentGui := CommentGui()` 是真正的注释指令实例，属于正常用法。

# 日志

- 所有运行时日志统一经日志中心写入（`Main/Util/LogUtil.ahk` 的 `RMTLog` 及各通道封装），不允许任何模块、插件或组件在软件目录另写独立日志文件。
- 新增日志按 `system` / `ui` / `macro` / `network` / `config` / `plugin` / `diag` 归通道，并给出正确级别；宏执行流水留在独立的 `macro` 通道。
- 编译日志、打包记录、引擎崩溃与状态转储、失败现场文件是构建/排查产物，放 `Cache/Build`，只把失败原因写进日志通道。

# 更新日志

- 更新日志写在 `Docs/Web/更新日志.md`，按版本倒序。当前版本以 `RMT.ahk` 里的 `RMT_VERSION` 为准，开发中的新增、优化、修复只写入对应的 `RMTv{版本}` 一节。现在是 `1.3F2`，条目写入 `RMTv1.3F2`。
- `1.3` 正式版发布前不单独维护 `RMTv1.3`。这一版的内容已归在 `RMTv1.3F1`；后续预览版各自只记自己的改动。
- 发布正式版 `1.3` 时，再把各 `1.3Fx` 的新增、优化、修复整合进 `RMTv1.3`，不再保留单独的 `1.3Fx` 章节。
- `RMTv1.3F1`、`RMTv1.3F2` 及后续版本的更新条目应简洁：带标题的条目，标题后的说明尽量不超过 30 个字符；无标题的条目，整条说明尽量不超过 30 个字符。保留核心变化，省略实现细节；不要修改 `1.3` 以前版本的描述。

# 新增功能

- 确认不会重复添加
- 清除过时、重复功能

# CI 临时分支

- 已有工作流支持的维护操作，优先通过 `workflow_dispatch` 在默认分支执行。
- 必须建立临时远端分支时，任务结束后确认运行已结束、没有开放 PR，且有效改动已进入目标分支，再清理远端分支及本地跟踪引用。
- 清理分支时校验远端提交，避免删除后来追加的改动；不得按名称批量删除未核实的分支。
- PR 分支使用仓库的合并后自动删除设置；GitCode 镜像保留分支增删事件与定时校准。
