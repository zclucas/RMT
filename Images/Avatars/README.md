# 头像与项目 Logo

- `Contributors/`：随包内置的贡献者头像。
- `Projects/`：第三方开源项目官方标识。
- `sources.json`：每张图片的名称、来源及转换说明。

图片提前准备并纳入仓库；界面打开时不下载这些资源。`Main/MainWindow/ThanksPage.ahk` 使用独占一行、源路径为字面量的 `FileInstall`，编译进 EXE 后释放到 `Cache/Avatars/` 对应子目录。源码运行时可回退读取本目录，发行包不依赖外部 `Images` 或 `Docs`。

项目 Logo 按原比例显示，不裁剪成圆形；贡献者头像按圆形显示。未找到独立官方 Logo 的项目继续使用 Fluent 图标，避免把个人头像、默认 identicon 或界面截图当作项目 Logo。

RMT 自身品牌图 `../Soft/rmt.png` 同时用于多语言 README 和企业赞助默认占位。默认占位通过 `Main/RMTUtil.ahk` 的 `FileInstall` 释放至 `Images/Sponsor/rmt.png`；真实企业赞助 Logo 仍按服务器名单从 `Sponsor.zip` 下载至 `Images/Sponsor/`。

更新图片时同步核对 `sources.json`、`FileInstall` 清单、README 相对路径，并验证编译程序在没有外部图片目录时仍可显示。

当前 23 个开源项目中，12 项展示 Logo；以下 11 项缺少独立标识或长字标缩小后不清晰，使用 Fluent 图标：sherpa-onnx、ahk2_lib、RapidOCR、AHK-XAML、Tesseract OCR、PaddleOCR、Interception、AutoHotInterception、IbInputSimulator、Leptonica、Sdcb.SimdPaddleOCR。

Discourse 与 ONNX Runtime 仅在界面中裁取左侧图形，原始图片保留；RapidOCR、PaddleOCR 使用文字识别 Fluent 图标。

PNG 优先无损压缩；适合的项目标识使用 256 色索引压缩，保留尺寸、透明背景与界面裁切坐标。已较小的 JPEG 头像保留原编码，避免重复有损压缩。
