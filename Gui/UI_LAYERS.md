# UI 表面层规范

面向桌面生产力工具（Fluent 2 克制、高密度）。色值仍由主题槽与派生资源提供；本文只规定**哪一层用什么面**，不改品牌色相。

配套：`THEME_COLORS.md`（可配槽）、`AppThemeUtil.ApplyWinThemeToXaml`（运行时资源）。

---

## 1. 五层模型

| 层 | 名称 | 动态资源 | 主题槽 / 来源 | 作用 |
|---|---|---|---|---|
| L0 | 窗底 | `BgColor` | Color06 窗口背景 | 整窗衬底；未盖住的区域可见 |
| L1 | 铬层 | `TitleBarColor` | Color04 标题背景 | 标题栏、底栏等窗口铬 |
| L2 | 内容面 | `ControlBg` / `InputBg` | Color06 卡片背景 / Color07 输入背景 | 列表区、表单区、卡片内芯、可编辑面 |
| L3 | 侧栏面 | `SidebarColor` | Color21 侧栏背景 | 导航/操作侧栏、大纲、工具条衬底 |
| L4 | 浮层 | `DropdownBg` / `SurfaceElevated` | Color19 浮层背景 | 下拉、Tooltip、Popup、菜单、临时面板 |

派生（不占槽，仍属 UI 层语义）：

| 资源 | 用途 |
|---|---|
| `ModalScrim` | 模态遮罩 |
| `DisabledSurface` | 禁用控件衬底 |
| `ListAltBg` / `ListRowAltBg` / `FoldHeaderBg` 等 | 列表与折叠头纹理，叠在 L0/L2 上 |
| `ControlBorder` | 主壳、卡片、侧栏分区的轻描边（Fluent 默认） |
| `InputStroke` | 输入控件默认描边；悬停/焦点改用 `Accent` |
| `OutlineStroke` | 较强调轮廓，仅特殊分区需要时用；新 UI 优先 `ControlBorder` |

状态色（警告/错误/通知/成功）是**语义点缀**，不是表面层；徽章底由状态色半透明派生。
动效默认克制：下拉用 `Fade`，不做布局闪动或重阴影过渡。

---

## 2. 主窗口用法（目标态）

```
┌─ L1 TitleBar ──────────────────────────────────────┐
│ icon  title  badge                    chrome btns  │
├─ L0 左操作栏 ┬─ L0/L2 工作区 ──────────┬─ 右栏卡片 ─┤
│ 搜索 / 卡片  │  页签条（贴 L0）         │ L2 内嵌块  │
│ （L2 分区卡）│  宏列表 / 设置页 → L2    │（若小兔/树）│
│ 低频入口     │                          │            │
├──────────────┴─────────────────────────────────────┤
│ L1 底栏（状态、资源）                               │
└────────────────────────────────────────────────────┘
         L4：下拉、全局搜索结果、Tooltip、菜单
```

约定：

1. **左操作栏**底衬与工作区同用 `BgColor`（L0）；分区靠 L2 卡片，不画列间分割线。设置页导航仍用 `SidebarColor`（L3）。
2. **宏列表/设置正文**落在 L0 上，行、输入、卡片内芯用 L2；斑马纹只做弱纹理，不另起一层。
3. **右 AI / 逻辑树**做成画布上的 L2 内嵌卡片（`ControlBg` + `CardRadius` + 外边距），与工作区同底；设置页左侧导航仍用 `SidebarColor`（L3）。
4. **全局搜索结果、ComboBox、右键菜单**一律 L4，禁止再用 L2 冒充浮层（暗色下会发闷、亮色下会融进内容）。
5. **模态对话框**上方加 `ModalScrim`；对话框本体用 L2 或 L4（独立窗可用 L2 + 外框）。

---

## 3. 编辑器 / 弹窗用法

| 区域 | 层 |
|---|---|
| 窗口客户区背景 | L0 |
| 标题栏 | L1 |
| 分组框内、表单网格 | L0 上直接排控件；输入控件面 = L2 |
| 工具条、大纲栏 | L3 |
| 下拉与拾色/图标选择浮层 | L4 |
| 危险/成功反馈条 | 状态色 + 派生徽章底，不换表面层 |

表单密度：标签 + Fluent 图标 + 输入同行对齐；分组用细分割或轻 `CardRadius`，避免厚阴影卡片墙。

---

## 4. 现代化判据（是否「像现代桌面壳」）

已具备：

- 明暗主题 + 语义状态色 + 可配抬升面/侧栏/成功色
- 卡片沿用窗口底色（`ControlBg` ← Color06），输入框使用独立输入底色（`InputBg` ← Color07）
- 焦点环、主色悬停、危险态有独立派生

仍易显得「不够现代」的点（改层时优先）：

1. **侧栏与工作区同色** → 层级塌成一块平板  
2. **浮层与内容同色且无描边** → 弹出物看不出抬升  
3. **状态点/实心底写死 hex**（如唤醒黄、继续绿）→ 换主题后违和  
4. **多处自造灰底** → 绕过主题槽，暗色主题必穿帮  
5. **重阴影 / 玻璃模糊堆叠** → 与当前 Flat + 克制 Fluent 方向冲突，默认不用
6. **设置/工具卡片头用 L1 `TitleBarColor`** → 铬色渗进内容区；应改用 L2 弱底（如 `FoldHeaderBg`）+ `TextMain`/`TextLink`

---

## 5. 硬规则

1. 新 UI 只引用动态资源名，禁止业务 XAML/AHK 写死表面色（图标字形色除外，且应尽量走 `TextMain` / `Accent` / 状态色）。
2. 同一语义只用一层：侧栏不要混用 `BgColor` 与 `SidebarColor` 各写一半。
3. L4 必须有可见边界：`ControlBorder` 或等价描边；亮色可白底，靠边框分层。
4. 蒙层、禁用面、徽章底继续派生；不要再开主题槽。
5. 改层先改**主窗壳**，再扫编辑器与插件宿主默认资源；一次只动一类面，便于回看。

---

## 6. 落地顺序（已完成）

1. ✅ 主窗左栏、右 AI·逻辑树、设置页内导航均为画布上的 L2 卡片，底衬 `BgColor`。  
2. ✅ 唤醒/继续按钮与状态点 → `Warn*` / `Success*` 主题资源；通知红点 → `ErrorColor`。  
3. ✅ L4：全局搜索建议、Combo 下拉、底栏明细/通知面板、设置与感谢页 ToolTip → `DropdownBg`/`SurfaceElevated`；状态面板遮罩 → `ModalScrim`。  
4. ✅ 富文本编辑器工具条/大纲/查找面板：暗色模式改为动态资源，与 Theme 模式同样走 L3/L4。  
5. ✅ 复核：主窗壳/设置导航/AI、L4 菜单与浮层、主题槽与宿主默认刷、编辑器暗色动态资源均已对齐；Toast 成功/警告/错误跟主题语义色。
6. ✅ 设置/工具卡片头：`FoldHeaderBg` + `TextMain`/`TextLink`，轻 `ControlBorder`；间距按 4 的倍数统一；`CardRadius` 提到 8。
7. ✅ 帮助/赞助/感谢共用 `_HelpCard`：同样走 `FoldHeaderBg` + `CardRadius`/`CardHeaderRadius`。
8. ✅ 全局输入与下拉：悬停/焦点用 `Accent` 描边（`FocusVisualStyle` 置空），Combo 弹出 `Fade`。
9. ✅ 主窗壳：页签条/默认按钮 `BorderThickness=1` + `ControlBorder`；页签内容壳同为轻描边 `CardRadius`；页签分割线 1 DIP。
10. ✅ 宏列表模块卡：圆角 8、`ControlBorder`、边距按 4 的倍数。
11. ✅ 左操作栏：一整块 L2 卡片包裹搜索/配置/全局操作/底栏；分区用弱标题条，保存 Accent 描边。

---

## 7. 子窗 Fluent 2 对齐（已完成）

范围：非指令编辑器、非主界面；**含** `MacroEditGui`；**不含** `MacroGraphGui`、轮盘（`MenuWheel*` / `MenuMacroSettingGui`）、界面宏（`UIMacro*`）。

对齐项：

1. 表单标签：`CmdEditorForm.Label` / `RmtFormLabel`（Fluent 图标 + 五字宽）
2. 控件按钮态：`XamlFluentButtonStyle` / `XamlFluentPrimaryButtonStyle`（`MainButton*` / `MainAction*` + Accent）
3. 表面分层：客户区 L0、标题 L1、卡片/输入 L2；卡片头 `FoldHeaderBg`（禁止 `TitleBarColor` 渗入内容区）
4. 标题栏与边距：`AddTitleBar` 壳；边距按 4 的倍数

共用样式入口：`Main/Util/XamlWin.ahk` 的 `XamlFluentButtonStyle` / `XamlFluentPrimaryButtonStyle`；`FrontInfoGui._ToolBtnHoverStyle` / `_OkBtnHoverStyle` 已包装上述样式，`AddCmdOkBtn` 一并受益。

特殊保留：`FreePasteGui` 图片白底、`PromptOverlay` 指令载荷色、`InputFileDialog` 系统框。
