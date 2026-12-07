###  编译OpenCV插件

当前插件接口版本为 API 13。`FindScreenImageEx`、`FindWinImageEx` 通过独立的 `colorMatch`、`adaptive` 参数控制颜色匹配与自适应缩放。默认灰度匹配，相似度达到 95% 不再自动改为彩色。旧导出接口保留调用格式，固定灰度匹配。

单结果搜图优先匹配原始尺寸，命中后立即返回；原始尺寸未命中时，自适应缩放才比较各缩放尺寸的合格位置。位置按从上到下、同一行从左到右选择。搜索 All 仍收集各尺寸的结果并去重。

原始尺寸未命中、且自适应开着时，单次搜图先用 `models/feat_s8.onnx` 做一次特征相关；特征也没有，再比较 125%、80%、150%、67%、175%、57%、200%、50% 八个缩放档。模型是 MobileNetV2 前部特征，步长 8，由 OpenCV DNN 读取。精简版 `opencv_world481.dll` 必须带 dnn 模块，由 `world/buildDll.ps1` 编进 `BUILD_LIST`。模板短边小于 48、模型缺失或推理失败时继续按缩放尺寸找。颜色匹配仍然生效。返回坐标仍按原图尺寸计算中心。搜索 All 和多点找图不走这条路。

修改识别逻辑后需要同时重新编译并分发 `x64/RMT_OpenCV.dll` 和 `x86/RMT_OpenCV.dll`；已运行的软件需重启以加载新 DLL。

开启颜色匹配后，相关性命中还需通过各颜色通道的均方根色差校验；容差随相似度降低而增大，90% 时为 25.5，100% 时要求颜色一致。透明像素不参与色差统计，自适应缩放使用相同校验。

搜索 Pro、搜索 Combo 的单目标匹配与搜索 All 的多结果匹配共用此校验。搜索 Combo 按各目标自己的颜色匹配开关执行；搜索 All 只将通过色差校验的匹配写入坐标数组。

窗口抓图优先使用 Windows Graphics Capture（Windows 10 1903 起），读取 GPU 合成画面，覆盖模拟器内部的子窗口渲染。返回图像统一按真实客户区原点裁剪，不将标题栏、菜单栏或窗口阴影计入搜索坐标，也不拉伸画面。系统可能显示窗口捕获边框。不支持该接口、捕获失败或窗口最小化时，继续使用原有 DWM 缩略图路径；模拟器最小化后是否继续提供画面取决于其渲染行为。越界范围返回失败，避免整窗图被误当成局部图。编译需要包含 C++/WinRT 的 Windows SDK。

1. 安装OpenCV Windows版本（推荐4.8.0）

2. 设置环境变量 OpenCV_DIR 指向OpenCV的build目录（例如：C:\opencv\build）

3. 将OpenCV的二进制目录（例如：C:\opencv\build\x64\vc16\bin）添加到系统PATH环境变量

### 编译项目环境设置

1. 创建新项目 搜索dll 选择动态链接库（dll） C++

2. 删除所有的头文件和源文件

3. 源文件 添加 现有项 RMT_OpenCv.cpp | 添加头文件 RMT_OpenCv.h

4. 项目 Debug 改成 Release  | x86 改成 x64
（如果忘记这一步，后续修改这个，下面的配置都需要重新配置）

5. （解决方案 和 RMT_OpenCv.cpp） 属性 C/C++ 预编译头 不使用预编译头

6. 属性 C/C++ 常规 附加包含目录 添加 D:\opencv\build\include（opencv的include目录）

7. 属性 链接器 常规 附加库目录 添加 D:\opencv\build\x64\vc16\lib（opencv的lib目录）

8. 属性 链接器 输入 附加依赖项 添加 opencv_world481.lib

9. 属性 C/C++ 预处理器 预处理器定义 添加 IMAGEFINDER_EXPORTS

10. 编译

### 不用visual studio（IDE）

1. 安装 Build Tools + C++ 桌面开发 (https://visualstudio.microsoft.com/zh-hans/visual-cpp-build-tools/)

2. 安装 「使用 C++ 的桌面开发」和 当前电脑对应的SDK

3. 执行buildDll.bat，完成后在 Plugins\OpenCV\build\Release 目录下会生成 RMT_OpenCv.dll
