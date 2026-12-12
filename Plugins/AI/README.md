# 本地 AI 助手

1. 在“扩展与下载 → 模型 → AI 助手”下载 Qwen3.5-4B、Qwen3.5-9B 或 Qwen4-35B-A3B。
2. 在“已下载”中点击“使用模型”，或在 AI 设置中选择“本地模型”与已下载的模型。
3. 直接发送消息。无需填写 API Key、API URL，也无需另行安装 Ollama。

首次使用自动从 llama.cpp 官方 GitHub 下载固定版本 b12977 的 Windows x64 Vulkan 运行包，校验 SHA-256 后解压。模型和运行组件准备好后，文字对话可离线使用。有图片输入时，首次自动下载对应的视觉投影模型。

本地模型文件存放于 `Plugins/AI/models/`，推理组件存放于 `Plugins/AI/runtime/b12977/`。4B 和 9B 的 Q4_K_M 文件分别约 2.55 GiB、5.29 GiB；可选视觉文件分别约 641 MiB、876 MiB。35B 的 UD-Q4_K_M 共约 32.77 GiB，由两个分片组成；界面合并显示总进度，两个分片齐全后才能使用。显存还需容纳上下文和计算缓冲，运行时会按可用资源安排 GPU/CPU。

本地服务仅监听 `127.0.0.1`，使用随机内部凭据；凭据不写入用户配置。RMT 复用当前模型进程，切换模型或退出时释放自己启动的进程。32 位 RMT 可以在 64 位 Windows 中调用独立的 64 位推理进程。

- 模型：[Qwen3.5](https://huggingface.co/Qwen)，Apache-2.0；量化文件来自 [Unsloth 4B](https://huggingface.co/unsloth/Qwen3.5-4B-GGUF) 、[Unsloth 9B](https://huggingface.co/unsloth/Qwen3.5-9B-GGUF) 与 [Unsloth 35B](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF)。许可见 `LICENSE-Qwen.txt`。
- 推理：[llama.cpp b12977](https://github.com/ggml-org/llama.cpp/releases/tag/b12977)，MIT；许可见 `LICENSE-llama.cpp.txt`，OpenMP 许可随运行包保留。
- 运行包 SHA-256：`7eb25d19b6279242eadcd6bca45a1ffb2660b7de7fe074014ae6e2dc739c511f`。

模型及官方运行包按需下载，不随 RMT 发行包捆绑；扩展导入、导出会保留已下载的模型、推理依赖和许可文件。

三款模型共用若小兔、AI 判断和翻译的 AI 通道配置。翻译及三款模型的聊天、工具对话默认直接输出；AI 判断仍启用有限思考预算，并通过选项 JSON 约束输出。35B 在仅有一块独显的混合显卡电脑上优先使用独显，专用显存不足时将专家权重留在 CPU，并使用 512 token 的预填充微批量；其他硬件沿用自动分配。设备识别失败时继续使用原有自动适配。4B 的聊天输出上限为 3072 token，9B 和 35B 为 4096 token；本地聊天会按消息长度移除完整的较早轮次，保留当前工具调用及结果。

生成独立配置文件时，本地模型只接收所需的三项 MCP 工具；已指定的配置名必须保留。4B 要求配置名必填，35B 使用 MCP 兼容的 `spec_json` 参数，减少漏参、嵌套字段错误与重试。修改当前宏、指定输出路径和复合任务保留完整工具范围。
