# RMT YOLO 推理内核

`RMT_YOLO.dll` 是「YOLO」指令的原生推理内核：把 Ultralytics 的 Rust 推理库
`ultralytics-inference` 包成一层 C ABI，由 `Main/Util/YoloUtil.ahk` 的 `Yolo` 类调用。
ABI 定义见 [`src/RMT_Yolo.h`](src/RMT_Yolo.h)，当前版本 2。

内核只负责推理。截图、区域裁剪、坐标偏移、类别过滤和鼠标动作都在 AHK 侧，
内核不碰窗口、不回调、也不知道结果会被怎么用。

## 文件构成

| 文件 | 作用 |
|---|---|
| `src/RMT_Yolo.h` | ABI 合同。只增不改，改签名必须升 `RMT_YOLO_API_VERSION` |
| `src/lib.rs` | 导出函数、句柄与缓冲管理，只做类型转换 |
| `src/engine.rs` | 唯一与 `ultralytics-inference` 耦合的地方 |
| `Cargo.toml` / `Cargo.lock` | 依赖与锁定版本 |
| `build.ps1` | 构建 x64 / x86，产物连同运行库一起拷到 `Plugins\YOLO\<架构>\` |

`Plugins\YOLO\<架构>\` 是运行期目录，四个文件必须成套：
`RMT_YOLO.dll`、`DirectML.dll`、`onnxruntime.dll`、`onnxruntime_providers_shared.dll`。
这份清单只写在 `Yolo.Files` 一处，编辑器查缺（`YoloGui._EnsurePluginFiles`）
与自检（`Main/SelfCheck.ahk` 的 `optionalFiles`）共用它。

## 任务与字段

任务由模型元数据决定，指令里不选任务；换模型就换输出。**任务不同，参数和输出也不同**，
下表是每个任务真正会用到的字段：

| 任务 | 模型 | 任务专属参数 | 任务专属结果 |
|---|---|---|---|
| detect | `yolo26n.onnx` | `conf` / `maxDet` | `items[].box / cx / cy / conf / anchor` |
| segment | `yolo26n-seg.onnx` | + `minMaskRatio` | `items[].maskRatio` |
| pose | `yolo26n-pose.onnx` | + `keypointConf` / `anchorKpt` | `items[].keypoints`、`anchor` 按关键点 |
| obb | `yolo26n-obb.onnx` | `conf` / `maxDet` | `items[].angle` + 外接 `box` |
| classify | `yolo26n-cls.onnx` | `conf` / `topK` | `top1` 与 `probs[]`（没有 items） |
| semantic | `yolo26n-sem.onnx` | `minMaskRatio` | `items[].ratio / area / box / cx / cy` |
| depth | `yolo26n-depth.onnx` | `sampleX` / `sampleY` | `depth.min / max / mean / point`（米） |

分类和深度没有目标坐标，所以没有 `count`、`items`、`anchor`。AHK 侧按任务决定
往哪些变量里写值，见 `YoloUtil.ahk` 的 `BuildOutcome`；编辑器按任务决定显示哪些参数，
见 `Gui/YoloGui.ahk` 的布局表。

## 构建

需要 Rust 1.92+ 与 MSVC 工具链（VS Build Tools 的 "Desktop development with C++"）。

```powershell
rustup target add i686-pc-windows-msvc   # x86 需要，x64 无需
pwsh -File .\build.ps1        # x64 → Plugins\YOLO\x64\
pwsh -File .\build.ps1 x86    # x86 → Plugins\YOLO\x86\
```

输出目录沿用 `Plugins\<插件>\<架构>\` 约定（与 OpenCV 插件一致），**不要**直接拷
`target\debug` 里的产物：那是未优化版本，推理会慢一个数量级。

## 运行库

构建脚本校验 NuGet 包的 SHA-256，提取 Microsoft.AI.DirectML 1.15.4 和
Microsoft.ML.OnnxRuntime.DirectML（x64 用 1.24.4，x86 用 1.22.1）的已签名运行库。
内核按自身目录加载 ONNX Runtime，避免误用语音插件的 CPU 版本。
请通过 build.ps1 构建。脚本在 Cache/Build 的依赖副本中关闭 DirectML 内存模式，
并为 GPU 使用两个版本均支持的 Extended 图优化级别。直接运行 cargo build 会跳过这一步。

RMT_Yolo_Devices 按 DXGI 序号探测硬件，排除软件适配器和无法注册 DirectML 的设备。
设备编号为 1000 加 DXGI 序号，旧的设备编号 2 仍表示 DirectML 适配器 0。
自动模式（-1）按专用显存从大到小尝试加载，均失败时使用 CPU（0）。
若自动模式在执行时失败，会用 CPU 重试同一帧并复用 CPU 会话。
RMT_Yolo_Info 的 provider 字段返回当前会话的执行后端。

## 模型

导出 ONNX（Ultralytics ≥ 8.4.142）：

```bash
yolo export model=yolo26n.pt format=onnx
# 走 NMS-free 端到端头，速度更快
yolo export model=yolo26n.pt format=onnx nms=False
```

RMT 已内置 YOLO26n。其他 ONNX 模型请在「设置 → 系统 → YOLO」中导入，避免覆盖内置文件。
登记信息在 `Setting/YoloModels.toml`，其中 `[Tasks]` 缓存每个模型的任务码，
未命中时才用临时句柄读一次元数据。模型体积大，不进发行包。

## 排查

- **提示插件文件缺失**：`Yolo.MissingFiles()` 会一次列全缺的文件。补齐后调 `Yolo.ResetDll()`
  再试，否则会话内一直返回旧的失败原因。
- **`RMT_YOLO.dll` 加载失败**：错误码来自 `A_LastError`，多半是运行库没和主库同目录，
  或文件被占用。目录里多一个来路不明的 `onnxruntime.dll` 也会走到这条。
- **内核版本不匹配**：DLL 与 `Yolo.ApiVersion` 对不上，重装插件，不要改常量。
- **没有显卡选项**：检查四个组件是否为对应架构的配套版本，以及显卡驱动能否使用 DirectML。更换运行库或驱动后重启程序。

## 许可证

RMT 整体按 **AGPL-3.0** 发布（根目录 `LICENSE`）。内核依赖的 `ultralytics-inference`
（0.0.60）同为 AGPL-3.0，与本项目的分发方式一致，不构成冲突。随包分发时满足三条即可：

- 发行包内附许可文本：`Scripts/PackRMT.ps1` 的 `Copy-LegalDocs` 把根目录 `LICENSE` 与
  `DISCLAIMER.md` 拷到发行版根。
- 源码可得：本目录的 `src/`、`Cargo.toml`、`Cargo.lock` 已入库；上游 crate 源码在
  crates.io 公开可得。本目录没有修改上游源码，只是依赖。
- 保留版权声明，不删除上游许可与 NOTICE。

只有闭源分发（收费闭源版、不接受 copyleft 的分发渠道）才需要 Ultralytics 商业授权，
或改走自研推理路径（直接用 `ort` 加自己写的前后处理）。

模型权重另行注意：Ultralytics 主张用其框架训练或导出的模型同样受 AGPL 约束。
RMT 不分发模型，模型由用户自备并登记，因此不涉及；若将来随包分发权重，按同一协议公开即可。

## 性能备忘

- 单帧输入是 BGRA（Windows 截图原生排列），内核只做一次 R→B 通道交换。
- `conf` 可以逐帧改（加载时按 0.01 兜底，过滤在每帧做）；`iou` 是 NMS 参数，改它必须
  重载模型，所以它是 `Yolo` 句柄缓存键（`路径|设备|iou`）的一部分。
- 模型加载是秒级操作，句柄必须缓存，缓存与复用见 `YoloUtil.ahk`。
- 类别过滤只影响结果、不影响耗时：内核仍推理全部类别。
