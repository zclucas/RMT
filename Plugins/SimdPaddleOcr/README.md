# SimdPaddleOcr 插件（备用，未集成）

纯 C# PP-OCRv6 tiny OCR 桥接，基于 [sdcb/SimdPaddleOCR](https://github.com/sdcb/SimdPaddleOCR) v2.2.0。当前未接入 RMT 主程序，仅供以后切换。
环境要求：.NET 10（net10.0）。无原生 DLL、无 OpenCV / ONNX Runtime 依赖。

## 结构

- `SimdPaddleOcr.csproj` — 类库工程，target net10.0
- `OcrBridge.cs` — 封装 API：`OcrBridge.Recognize(pixels, w, h, stride, format)`，输出 `OcrOutput`（Text + Lines + Box）
- `runtime/` — publish 产物，含模型程序集与全部依赖；发布时整目录带上即可
- `bin/`、`obj/` — 构建中间产物

## 接入方式（以后）

1. 项目引用 `SimdPaddleOcr.csproj`，运行时确保 `runtime/` 内 DLL 在探测路径。
2. 构造 `new OcrBridge(detThreads, lineWorkers)`，识别后 `Dispose`。
3. 像素走 `ReadOnlySpan<byte>`，默认 Bgr24，支持 Rgb24 / Bgra32 / Rgba32。

## 实测参考（本机 CPU，1280×720 中文图，tiny，4 线程，中位）

- net10.0：22.27 ms
- net48 / netstandard2.0：99.46 ms
- 当前 RapidOcrOnnx：76.49 ms

net48 下无性能优势；本插件按 net10.0 构建以保留完整 SIMD。GPU（Vulkan / Metal）与 3.0 文档能力未在桥接类中暴露。
