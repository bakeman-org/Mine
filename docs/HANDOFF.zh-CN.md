# Mine v0.1.0-alpha.1 源码预览交接

Mine 是面向 **GNU/Linux x86_64** 宿主的 macOS 二进制兼容层。它加载 x86_64 Mach-O，并在同一宿主上解释或动态翻译 ARM64 Mach-O。自有 Darwin ABI 适配和从源码构建的访客库，将应用对文件、线程、窗口、图形、音视频等服务的调用接到 Linux。发布内容是源码、SDK、构建配方和测试。

## 已验证的范围

以下结果来自 2026-11-27 的集成构建。原版行为对照使用 macOS 26.6.2（25G83）。应用结果限定于所列版本、素材和操作。[实现状态](status.md)

| 验收项 | 结果 |
| --- | --- |
| CTest | 注册 115 项。默认回归通过 108 项，另有 7 项因环境缺少设备或模型而跳过。提供 V4L2 测试设备和 PocketSphinx 模型后，6 项摄像头测试与 1 项语音测试均通过。两类运行合计 115 个用例通过。 |
| 运行时 | x86_64 的 commpage 地址冲突恢复经过 SUD 和 ptrace 双路径测试。x86_64 信号处理器改写 x87、XMM、YMM 和信号屏蔽字后，原版对照探针的恢复结果一致。ARM64 解释器与 JIT 验证了访客分支进入宿主调用时的信号恢复。 |
| Core Image | Intel Iris Xe 与 NVIDIA RTX 2050 均通过严格 GPU 验证。两种访客架构覆盖 BGRA IOSurface 和实际解码的 NV12 路径，含颜色立方体、十个卷积滤镜和五个形态学滤镜。形态学在两种访客架构上各比较 114 个原版 CPU 用例，声明范围内的像素及输出范围一致。 |
| 播放与编辑 | 原版 ARM64 VLC 的软件解码用例按顺序呈现 48 帧不同的 H.264 图像，像素与参考一致，记录中迟帧丢弃为 0。原版剪映 11.8 在 Intel 2× 会话中用新配置创建草稿，完成 16 次音频和媒体面板切换。 |
| 显示节奏 | 在 17 ms 固定刷新测试合成器上，空闲 1.3 秒后的目标相位偏差从约 6 ms 降至 0。真实 KWin 60 Hz 回归中，两版的相位偏差均为 0。 |

框架手册列出了 Foundation、AppKit、Core Image 等接口的当前实现范围，应用验收记录包含更详细的条件和可复现入口。[框架覆盖](cocoa-frameworks.md) · [VLC 验收](vlc-status.md) · [体系结构](architecture.md)

发布源码从该集成检查点恢复。恢复后的 Wayland 宿主对象已重新编译，并通过 x86_64 与 ARM64 的帧节奏探针和信号专项回归。本次发布准备使用了现有构建缓存；干净机器上的完整独立重建仍待复验。

## 实机演示

剪映 11.8 图库展示编辑器、时间线分割和 MP4 导出参数。VLC 图库取自实机录屏的三个时刻，展示原版 ARM64 VLC 3.0.24 通过 Mine 播放测试片，使用 Intel VAAPI 硬件解码。录屏为 8 秒，未录制音轨。[截图图库](../README.md#demonstrations) · [VLC 播放录屏](media/vlc-arm64-playback.mp4)

## 从源码构建

使用 x86_64 Linux、4 KiB 页、Linux 内核 5.3 或更新版本、C++20 工具链、CMake 3.24 或更新版本、Ninja、GNU Make、Python 3.12 或更新版本、供 SoundAnalysis 推理依赖使用的 CPython 3.11，以及 `patch`。宿主需要允许调试自己的子进程。桌面和 GPU 构建还依赖 Wayland 协议及开发包、EGL、Vulkan、libdrm、SPIRV-Tools，以及 LLVM 23 和对应的 Clang C++ 库。完整宿主依赖见构建说明。[构建说明](../README.md#build)

在检出的源码根目录运行以下命令。首次准备会联网获取锁定的上游源码，并构建访客 Clang、LLD 和 llvm-ar。获取和构建前可用 `df -h .` 确认可用容量。

```sh
python3 tools/fetch_sources.py llvm --jobs 4
for component in apple-libc blocks dispatch objc-trampolines objc4 \
    xar zlib lzfse apfs-fuse bzip2 cups quirc expat libxml2 sqlite \
    openlibm icu text network lcms2 graphics ffmpeg-video soundanalysis; do
  python3 tools/fetch_sources.py "$component" || exit 1
done

cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DMINE_GUEST_CLANG="$PWD/.cache/llvm-build/bin/clang" \
  -DMINE_GUEST_LD="$PWD/.cache/llvm-build/bin/ld64.lld" \
  -DMINE_GUEST_AR="$PWD/.cache/llvm-build/bin/llvm-ar"
cmake --build build -j 4
build/bin/mine doctor
build/bin/mine run build/probes/hello argument
ctest --test-dir build --output-on-failure
```

构建记录 `build/build-manifest.json` 保存命令、工具版本和输出哈希。需要验证安装布局时，可将安装目标设为源码树内的目录。

```sh
cmake --install build --prefix "$PWD/build/install"
```

摄像头回归需要可用的 V4L2 测试设备。语音离线文件测试需要 PocketSphinx 5 和其美国英语模型，非默认模型路径可通过 `MINE_SPEECH_MODEL_DIR` 设置。CTest 会报告缺少条件的用例为跳过。[测试环境说明](../README.md#build)

使用本地 H.264 样本可复测 Core Image 的 NV12 路径。以下选择 Intel GPU，NVIDIA 的厂商 ID 为 `0x10de`。

```sh
MINE_REQUIRE_COREIMAGE_GPU=1 \
MINE_METAL_VALIDATION=1 \
MINE_METAL_DEVICE_VENDOR=0x8086 \
MINE_COREIMAGE_VIDEO_FIXTURE="$PWD/build/fixture-h264.mp4" \
ctest --test-dir build --output-on-failure \
  -R '^coreimage_(color_cube|convolution)$'
```

## 兼容性边界

- ARM64 访客由 x86_64 宿主执行。ARM64e、Swift 和 SwiftUI 有部分 ABI 及框架实现，完整运行时和应用闭包仍待验证。
- GPU 路径取决于宿主驱动、编解码器和具体 API。Core Image 的形态学圆形邻域与原版匹配至半径 14，更大半径采用离散欧氏圆。驱动与工作负载的验收以各项测试配置为准。
- 屏幕捕获依赖 Wayland、PipeWire 和桌面门户的授权流程。后台下载和钥匙串使用 Mine 的 Linux 后端。Apple 管理的后台扩展生命周期、完整安全策略和系统服务、原版 Final Cut Pro 的完整编辑流程仍待覆盖。

## 源码和许可

Mine 自有代码采用 MIT 许可。FFmpeg、Apple 开源 objc4/Libc/dyld 构建依赖、Swift、LLVM 等上游组件依各自许可分发。版本、源码哈希、补丁和构建条件见锁文件与依赖声明。安装将对应源码材料和许可写入 `share/mine/upstream` 与 `share/licenses/mine`。[MIT 许可](../LICENSE) · [第三方声明](../THIRD_PARTY_NOTICES.md) · [源码锁定](../third_party/sources.lock.json)

Mine 由独立项目维护。macOS 和 Final Cut Pro 是 Apple Inc. 在美国及其他国家和地区注册的商标。[Apple 商标说明](https://www.apple.com/legal/intellectual-property/trademark/appletmlist.html)

## 致谢

感谢 Apple 的工程师和 Apple Open Source 社区公开 Darwin、XNU、dyld、objc4 等源码和技术文档，为 Mine 的兼容性开发提供了依据。也感谢 Swift、LLVM、FFmpeg、KDE、Wayland 和 VideoLAN 的维护者与贡献者。
