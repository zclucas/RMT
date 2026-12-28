# VIIPER 输入后端

宏配置 → 按键类型 → **VIIPER**（Mode=5）。原来的四种类型编号不变。

## 使用前准备

1. 在 RMT 的“扩展”页下载 VIIPER。下载后可立即安装，也可暂不安装，稍后到“驱动”页继续。
2. 确认后，RMT 使用官方 `install --quiet --no-update --update-notify none` 按默认选项安装，无需在终端协议页操作；默认安装 USBIP、启用开机启动并启动服务。USBIP 驱动仍可能要求管理员权限和重启，按系统提示完成。
3. 确认 VIIPER 服务运行，本机 API 使用 `127.0.0.1:3242`。手动启动可运行 `viiper server --api.addr 127.0.0.1:3242 --usb.addr 127.0.0.1:3241`。保留本机自动挂载和本机免认证设置。
4. 在 RMT 的宏配置中选择 VIIPER。启动或应用配置时，若有已启用的宏选用 VIIPER，主进程默认预先挂载一套虚拟键鼠。安装了 Interception 时，键盘和鼠标分别在首次输出时挂载，首次操作需等待设备就绪。仅启动 RMT 或应用配置不会消耗设备编号。

RMT 提供 GitCode 镜像与 GitHub 官方下载入口，下载 v0.9.0 独立服务端并校验 SHA-256，只有确认后才启动官方安装器，不自动修改服务认证配置。通过 RMT 安装或修复完成后，仅关闭官方安装器默认开启的 Windows 登录自启动；日常启动、运行和退出不修改此选项。下载安装完成且 USBIP 已生效、服务已启动后，才可使用 VIIPER 输入。32 位 Windows 无官方服务端发行文件，不提供此入口。

“驱动”页的卸载按钮会完整移除 VIIPER 与 USBIP：停止后台进程，移除虚拟控制器及驱动包，并清理安装登记、自启动、快捷方式、配置和 RMT 下载缓存。此操作需要管理员权限，也会移除其他软件共用的 USBIP。锁定文件或驱动需重启时明确提示，失败或残留不会显示清理成功。手动部署请参考 [官方安装说明](https://alia5.github.io/VIIPER/stable/getting-started/installation/)、[VIIPER 发行页](https://github.com/Alia5/VIIPER/releases)及 [usbip-win2 发行页](https://github.com/vadimgrn/usbip-win2/releases)。

RMT 启动时，仅在未禁用的宏及其模块使用 VIIPER 输入方式，或含手柄输出且宏手柄类型选用 VIIPER 时启动已安装的服务。自动启动的实例不显示独立托盘；退出时先释放虚拟设备，再关闭本次启动的服务。启动前已运行的 VIIPER 保持运行。此逻辑不修改 VIIPER 的系统自启动设置。

## 支持范围

- 设置 → 手柄 → 宏手柄类型：按已安装驱动显示选项，VIIPER 排在 ViGEm 前面；两者均未安装时列表为空。
- VIIPER 手柄支持 Xbox 360、DS4 和 PS5，涵盖按钮、方向键、摇杆及扳机；无需安装 ViGEm。首次输出创建设备，切换类型或退出时松开并移除专用总线，不影响键鼠。
- 手柄映射仍单独决定界面按键名称；旧 Xbox / DS4 配置兼容 ViGEm，旧 PS5 输出配置按原行为映射为 ViGEm-DS4。

- 键盘按下、松开、点击及组合键，区分左右修饰键、主键盘和小键盘。
- 鼠标五键、纵向及横向滚轮、相对移动、移动后的点击及拖拽。
- 绝对坐标移动由 Windows 按预先计算的屏幕坐标执行。单独定位无需启动 VIIPER，点击和拖拽按键仍由虚拟鼠标发送。
- “游戏视角”沿用 RMT 原有的 `mouse_event` 行为；拟人轨迹不用于 VIIPER。
- 多媒体、浏览器及其他无法映射到键盘 HID 用法的键使用普通 AHK 发送，不属于驱动输入。

所有 Worker 通过现有进程通信通道共用主进程的键鼠总线。多个宏按住同一按键时，最后一个持有者松开后才发送松开报告。终止宏或回收 Worker 不卸载设备。临时禁用宏仍保留设备，RMT 退出时统一松开并移除键鼠总线。

## 排查

- 热键按 VIIPER 的按键状态过滤键盘、鼠标五键和四向滚轮。按键松开或滚轮发送后保留约 35 毫秒的过滤时间。此时其他设备按下相同单键，仍能停止已运行的开关宏。组合键和字串触发不享受这项补偿。
- 键盘槽位和录制按本次挂载的设备句柄过滤 VIIPER 输入，并跳过带有 RMT 发送标记的 AHI 输入。AHI 在发送前检查当前编号的硬件 ID，重新选择设备时排除 VIIPER 键鼠。
- 若设备管理器显示键盘但系统收不到输入，检查是否同时安装了 Interception。反复挂载可能耗尽其键盘编号，当前会话将停止重试未就绪的键盘，鼠标仍可独立使用。请保存工作后重启系统。参见 [AutoHotInterception 已知问题](https://github.com/evilC/AutoHotInterception#known-issues)。

安装检测覆盖 HKCU/HKLM 的 32/64 位卸载信息、默认用户/系统目录、PATH 与运行中的 `viiper.exe`。仅下载的安装包不算已安装；官方默认按用户运行后台进程，不依赖 Windows 服务登记。安装识别与 USBIP 就绪、API 在线状态分别检测。

- 连接失败：确认 VIIPER 正在运行，API 地址为 `127.0.0.1:3242`，未强制要求本机认证。
- 能连接但无输入：查看 VIIPER 控制台中的自动挂载错误，确认 usbip-win2 驱动已安装、`usbip.exe` 可执行；服务的 API 成功应答不代表驱动挂载成功。
- 首次点击无效：Windows 首次枚举可能超过一秒，待设备完成挂载后重新运行宏。
- 服务中途停止：当前宏会报告发送错误。恢复服务后重新运行宏。
- 驱动输入可能触发 RMT 的热键，避免宏输出再次触发自身。

协议实现参考 [官方 TCP API](https://github.com/Alia5/VIIPER/blob/main/docs/api/overview.md)、[键盘](https://github.com/Alia5/VIIPER/blob/main/docs/devices/keyboard.md)和[鼠标](https://github.com/Alia5/VIIPER/blob/main/docs/devices/mouse.md)文档。当前仅接入本机默认端口的无认证 TCP API。
