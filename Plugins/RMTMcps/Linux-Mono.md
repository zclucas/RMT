# Linux / AstrBot：通过 Mono 启动 C# MCP

`RMTMcps.exe` 是 .NET Framework 4.8 的托管 stdio 入口。Linux 使用 Mono 启动它；它加载同目录的 `RMTMcps.Core.dll`，与 Windows RMT 使用相同的核心功能。服务器端不需要 RMT 主程序，也不需要为本 MCP 安装 Python、pip 或 `.venv`。AstrBot 自己的 Python/uv 环境继续使用。

## 准备 Mono

Debian / Ubuntu 可先使用发行版软件源安装：

```bash
sudo apt-get update
sudo apt-get install -y mono-complete ca-certificates
command -v mono
mono --version
```

建议使用 Mono 6.x（例如 6.8 / 6.12）。若软件源没有对应包，参考 [Mono Linux 安装说明](https://www.mono-project.com/docs/getting-started/install/linux/)，不要直接套用其他发行版的软件源。安装 `mono-complete` 可避免只安装最小运行时后出现 Framework 程序集缺失。

**Mono 必须安装在 AstrBot 的运行环境中。** 源码/uv 部署时安装到同一服务器环境；Docker 部署时需要安装在 AstrBot 容器内，并将文件挂载到容器中可访问的位置。只在 Docker 宿主机安装不够。见 [AstrBot MCP 官方说明](https://docs.astrbot.app/use/mcp.html)。

## 上传发行文件

在 Windows 构建机运行 `./build.ps1 -Test`，将生成的 `dist/RMTMcps-mono.zip` 上传到服务器，例如 `/tmp/RMTMcps-mono.zip`，然后解压：

```bash
mkdir -p /root/RMTMcps
unzip -o /tmp/RMTMcps-mono.zip -d /root/RMTMcps
mkdir -p /root/RMTMcps/workspaces /root/RMTMcps/output
```

示例假设 AstrBot 使用 root 运行；若使用其他账户，请改为该账户可访问的目录（如 `/opt/RMTMcps`），并允许它读程序文件、写工作区和输出目录。

运行所需文件必须同目录且来自同一次构建：

```text
/root/RMTMcps/
├── RMTMcps.exe
├── RMTMcps.exe.config
├── RMTMcps.Core.dll
├── Newtonsoft.Json.dll
├── Tomlyn.dll
├── astrbot-mcp.example.json
├── README.md
├── Linux-Mono.md
└── THIRD-PARTY-NOTICES.txt
```

`mono` 读取这个 EXE，不需要给 EXE 增加 Linux 执行权限。不要写成 `dotnet RMTMcps.Core.dll`，核心 DLL 是类库，没有可执行入口。

## AstrBot 配置

在 WebUI 的 `插件 → MCP` 新增服务器，名称例如 `rmt-mcp`，选择 stdio。在高级设置中导入 `astrbot-mcp.example.json`，或粘贴下面的单服务器 JSON：

```json
{
  "command": "/usr/bin/mono",
  "args": ["/root/RMTMcps/RMTMcps.exe"],
  "env": {
    "RMT_MCP_WORK_ROOT": "/root/RMTMcps/workspaces",
    "RMT_MCP_OUTPUT_ROOT": "/root/RMTMcps/output",
    "RMT_MCP_TTL_HOURS": "24"
  }
}
```

`command` 按 `command -v mono` 的实际结果填写。`args` 中只放 EXE 的路径。路径均从 AstrBot 所在环境看；Docker 部署要填写容器内路径。使用绝对路径后不依赖 AstrBot 的工作目录。

点击测试连接，预期发现 12 个工具，再保存并启用。不要另用 `nohup mono ...` 常驻启动它：stdio 子进程的启动和停止由 AstrBot 管理。

### 若提示 mono 不在允许的启动命令中

部分 AstrBot 版本使用 `ASTRBOT_MCP_STDIO_ALLOWED_COMMANDS` 限制 stdio 命令。这是 **AstrBot 主进程的环境变量**，要配置在启动 AstrBot 的终端、systemd 服务或容器环境中；写进上面 MCP 的 `env` 无法改变启动前的检查。源码依据：[AstrBot MCP 客户端](https://github.com/AstrBotDevs/AstrBot/blob/master/astrbot/core/agent/mcp_client.py)。

终端启动 AstrBot 时，可在原有允许列表后追加 `mono`，然后用原来的方式启动 AstrBot：

```bash
export ASTRBOT_MCP_STDIO_ALLOWED_COMMANDS="${ASTRBOT_MCP_STDIO_ALLOWED_COMMANDS:-python,python3,py,node,npx,npm,pnpm,yarn,bun,bunx,deno,uv,uvx},mono"
cd /root/AstrBot
uv run main.py
```

systemd 或 Docker 部署时，将同名变量写入服务配置或 Compose 的 `environment` 并重启 AstrBot。该变量在目前实现中会替换默认列表，因此保留你已有的命令，追加 `mono`；无需修改 AstrBot 源码或关闭检查。旧版未启用这个限制时可跳过。

## 直接验证启动与工具列表

在与 AstrBot 相同的账户和环境中运行：

```bash
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"mono-check","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}' \
  | /usr/bin/mono /root/RMTMcps/RMTMcps.exe
```

应看到 initialize 响应和包含 12 个工具的 tools/list 响应；stdin 关闭后程序自动退出。`rmt-mcp starting ...` 写在 stderr，是启动日志；stdout 只输出每行一条 JSON-RPC。直接交互运行时程序等待 stdin 是正常行为。

## 更新和排错

- 更新：在 AstrBot 中停止该 MCP，覆盖同一次构建的五个运行文件，再启用。保留 `workspaces/`、`output/` 和自定义配置；不需要更新 pip 包。
- `mono: not found`：检查 AstrBot 所在环境的 Mono 安装和 `command` 绝对路径。
- `Cannot open assembly`：检查 EXE 路径与 AstrBot 账户的读取权限。
- `Could not load file or assembly`：检查五个运行文件是否齐全，Mono 是否完整安装，以及 EXE/DLL 是否来自同一次构建。
- 无法写工作区：将两个目录改为 AstrBot 账户可写的路径。
- HTTPS 下载失败：检查 CA 证书、网络及 Mono 的证书存储。
- 不再为本 MCP 配置 `/root/RMTMcps/.venv/bin/python` 或 `server.py`。

## 验证范围

本机 Windows 测试验证 stdio 子进程的 initialize、工具发现、中文生成/解读、打包回读、错误恢复、EOF 退出和启动失败；C# 核心回归包含指令及配置生成对照。当前开发机没有 Linux/Mono 环境，尚未完成真实 Linux Mono 实测。

仓库提供 `.github/workflows/mono.yml`：Windows 编译同一份 net48 产物后，在 Ubuntu 上安装 Mono，运行相同回归及 stdio 子进程测试。也可将测试输出带到 Linux，在仓库根目录执行：

```bash
mono tests/RMTMcps.Tests/bin/Release/net48/RMTMcps.Tests.exe "$PWD" "$PWD/Release/RMTMcps.exe" /usr/bin/mono
```

此命令需要仓库测试夹具、`sample.rmt` 和编译后的测试 EXE/依赖，生产部署无需携带这些测试文件。只有在 Linux 上运行通过后，才算完成相应 Mono 环境验证。
