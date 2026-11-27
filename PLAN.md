# Mine-macos 实施计划

日期：2026-11-05。状态：M0/M1 第一轮已通过官方源码工具链和干净隔离验收；M2 已增加线程/TSD/清理、部分取消、读写锁、源码构建 libunwind/libc++abi/libc++，以及标准库所需的文件、locale、UTF-8、stdio 和错误消息支持。上一阶段的 168 项检查已通过，已补充 objc4 所需 unfair/recursive lock、malloc zone、Mach 线程引用与真实寄存器采样，以及加载器共用的 VM 对象、可执行/共享重映射与保护权限；已增加加载器镜像元数据、LOCAL/FIRST 符号可见性与 ObjC 初始化/镜像通知探针；已接入源码构建的 Swift Blocks 核心与 Apple x86_64 trampoline 汇编，并验证 C/C++ 捕获生命周期、并发回调所有权及真实重映射代码的普通/stret 调用；已用自有 NSBlock 实现在原有存储原地注册真实类，并接通 ObjC 捕获/weak 清理；新增 MRC/ARC、并发所有权、dispatch 回调、延迟加载和 2400 个 Block-to-IMP 生命周期探针。已增加 CRT/环境变量一致性、线程名与曾创建线程标志、进程身份、64 位 pread、纳秒/CPU 时钟及 reallocf 等接口；已增加真实 backtrace/私有符号解析、镜像内崩溃注释归档、abort reason 与 Linux syslog 适配，并修复锁定的 LLD re-export 依赖序号；已接入源码构建的 libdispatch，验证队列/group/barrier/once、Block 取消、定时器/管道/信号源、数据与 64 位异步 I/O，并实现所需信号/信号量和时钟转换。objc4 的 31 个编译单元已接入正式源码构建，完成初始化段后处理，实际通过类/category/protocol、消息 ABI、ARC/weak、多线程同步和混合异常探针；修正了分配容量及新版 Clang 对空指针检查的优化。dispatch 的 25 个源码单元现已启用真实 OS_dispatch 类和共享 C/ObjC 引用计数，验证 weak、关联对象、事件源取消、自动释放池及回调异常边界。libSystem 提供明确的早期初始化入口，保持正常 +load 顺序。已接入 Apple ICU 的 366 个源码单元及从锁定资源重建的 3185 项嵌入数据；OpenLibm 的 22 个源码单元提供 17 个 binary64 数学函数，并补充时区全局状态和有界字符串接口。已补充账户查询、Mach 时钟、节描述符、locale 输出及源码构建 C 异常清理 personality。CF 前置支持的隔离证据保留在 `artifacts/isolated-cf-support/`。M2 整体及 M3–M8 尚未完成。实际范围与限制见 `docs/status.md`，不能把下列规划能力视为已实现。

当前优先独立重写 Rosemary 在 Cocoa 三层的已有行为。固定提交的 160 个参考源文件见 [逐项对照](docs/rosemary-feature-map.md)。Mine 已接入运行循环、KVC/KVO、plist、文件与 URL、Bundle 和偏好、键控解档、两种 nib、视图和窗口控制器、属性字符串、谓词、十进制、日期/数字格式化、文本编辑、布局、Mach-O 子进程、贝塞尔路径、HTTP/HTTPS 与 Cookie、进程内 Apple Event、跨进程通知、滚动表格、标签页、分割视图、矩阵控件、模态窗口与 sheet、警告框、JSON 流及 Wayland 绘制与输入。开发树及隔离重建各通过 216 项检查，安装后的 SDK 独立编译并运行了 40 个 Cocoa 客户端。网络测试仅使用私有回环接口。虚拟 KWin 收到两次窗口缓冲区提交。构建证据在 `artifacts/isolated-cocoa-dialogs-streams/`。覆盖范围和剩余工作见 [框架进度](docs/cocoa-frameworks.md)，VLC 按用户安排留待后续。

本文件中的路径以检出的源码根目录为基准。

## 1. 产品目标与约束

Mine-macos 是运行于 Linux 的通用 macOS 二进制兼容层。加载未经修改的 Mach-O 程序及其随附动态库，提供兼容的系统接口、Objective-C/Swift 运行时和框架，使原版应用无需重新编译。

必须遵守：

1. **不使用 Darling 代码。** 不引入其加载器、服务进程、框架分支、平台移植补丁、工具链分支或二进制封装，也不以间接依赖重新引入。Apple 原始开源组件从官方上游重新获取并自行移植。
2. **运行时全部源码构建。** Mine 发布产物中的框架、运行时及随包第三方库必须对应完整源码、固定版本和构建配方。不能通过软件包镜像提取动态库，再替换少数函数作为正式运行时。
3. **图形主线为 Metal → Vulkan → Wayland。** 同时提供原版应用需要的其他图形入口；VLC 的 OpenGL 路径不代替 Metal 验收。
4. **可以独立开源发布。** 自有实现、上游源码、补丁和许可证分别记录；macOS 闭源系统框架及镜像提取物不进入构建输入或运行时发布包。
5. **完全独立于旧 Mine。** 构建、测试、启动、源码下载及资源定位不得读取旧项目。旧目录删除后，本计划仍可以从零执行。
6. **面向通用兼容。** VLC 是首个集成验收应用。新增功能按照接口及其行为实现，不以应用名称分支、修改应用文件或绕过调用来制造成功。
7. **首阶段为 x86_64 Linux 运行 x86_64 Mac 应用。** 首个真实应用采用官方 Intel64 VLC 3.0.24。ARM64 原生支持及跨指令集翻译分开规划，不能把加载器识别 ARM64 当成可执行 ARM64。
8. **参考 Rosemary 已有功能，在 Mine 内独立重写。** 当前优先分析 `microlift/rosemary` 的 Objective-C、Foundation、AppKit 实现，按 Mine 原有语言和架构在本项目内实现并验证相应行为，不引入其源码、补丁、生成代码、测试代码或二进制。这一阶段不用 VLC 决定开发顺序或验收。具体功能与限制见 [盘点](docs/rosemary-feature-map.md) 和 [Mine 框架进度](docs/cocoa-frameworks.md)。

这里的源码构建范围包括所有随 Mine 分发的运行时组件。Linux 内核、宿主 Wayland 合成器、音频服务和显卡驱动属于明确声明的宿主平台要求；若发行包捆绑相关用户态库，它们同样需要源码构建。容器可作为构建和 CI 工具，普通用户运行应用不依赖容器镜像。

## 2. 总体架构

```text
原版 .app / Mach-O 可执行文件 / 应用自带 dylib
                         │
              Mine Launcher + Mach-O Loader
                         │
        Mine 提供的 Darwin ABI 与运行时命名空间
        ┌────────────────┼─────────────────┐
        │                │                 │
   libSystem        Objective-C         Swift runtime
        │                │                 │
        └────── CoreFoundation / Foundation ┘
                         │
       AppKit / SwiftUI / CoreGraphics / CoreText / QuartzCore
                         │
           Mine 的平台桥接及图形、音频后端
              │                │               │
          Vulkan/Wayland   Linux 文件与线程   PipeWire 等
```

采用两侧明确分离的实现：

- **应用侧：Mach-O 兼容库。** 按 macOS ABI 提供导出符号、Objective-C 类、结构布局及 Swift 元数据；由 Mine 加载，使用 Mine 自建的头文件与链接接口构建。
- **宿主侧：Linux ELF 实现。** 管理映射、Linux 线程与 I/O、Wayland、Vulkan 和音频连接。
- **两侧通过明确的桥接接口交互。** 每个接口处理参数布局、返回值、错误码、回调、线程上下文与对象生命周期。不能把 Darwin 的 `pthread`、`FILE`、`stat` 等对象直接交给同名 Linux 函数。
- **跨进程服务按实际语义提供。** 必要时实现 Mine 自己的端口、bootstrap 和进程资源服务；它与桌面合成器无关，也不要求重做一套 Linux 桌面。

应用引用的 `/System/Library/Frameworks/...` 和 `/usr/lib/...` 由加载器映射到 Mine 安装目录中的替代实现。应用自己的库按 Mach-O 搜索规则解析。安装目录中的兼容库树全部由源码产物生成，不是 macOS 系统镜像。

## 3. 语言与工具链

| 范围 | 默认技术选择 | 原因与边界 |
| --- | --- | --- |
| 加载器、资源管理、平台后端 | C++20；对外桥接使用 C ABI | 便于管理复杂状态，并对接 LLVM、Vulkan、Wayland |
| 系统调用包装、基础 ABI | C，必要的汇编 | 精确表达数据布局、入口和调用约定 |
| Foundation、AppKit、框架类 | Objective-C / Objective-C++ | 对接原版程序的类、selector、继承、动态消息与内存管理 |
| Objective-C 运行时 | Apple objc4 上游 + Mine 平台移植 | 保持 Apple ABI；不采用 Darling 移植分支 |
| Swift 运行时和后续 SwiftUI | Swift 上游源码、C++ 桥接、Swift | 单独解决 Darwin ABI、ObjC 互操作及框架二进制接口 |
| 构建与分析工具 | CMake、Ninja、Python 3 | Python 用于下载、生成、分析和测试，不承担运行时消息分发 |
| 编译与链接 | LLVM Clang、LLD Mach-O | 直接使用 LLVM 上游；不使用 Darling 提供的 ld64 或 sysroot |

LLVM 提供 Mach-O 链接器 `ld64.lld`，可作为工具链组成部分；是否能构建本项目的各个上游组件仍需逐项验证。[LLVM 官方文档](https://lld.llvm.org/MachO/index.html)

建立独立的 Mine SDK：包含必要的 ABI 头文件、导出定义、框架声明和链接桩。Linux 构建不依赖安装 Xcode SDK，也不从旧项目、macOS 镜像或缓存动态库自动补全链接依赖。Mac 上的参考探针可使用当地开发环境，但其工具和系统库不参与 Mine 发布构建。

## 4. 开源复用与自研边界

| 组件 | 来源与策略 | Mine 必须完成的工作 |
| --- | --- | --- |
| Objective-C runtime | [Apple objc4](https://github.com/apple-oss-distributions/objc4) | 加载器通知、同步、TLS、异常、内存管理及 Linux 平台适配 |
| CoreFoundation | [Apple CF](https://github.com/apple-oss-distributions/CF) 等官方发布版本中选择并锁定 | 评估版本覆盖、RunLoop、文件及 ObjC 对象桥接；源码可用不代表直接兼容 |
| Dispatch 与 Blocks | [Swift libdispatch](https://github.com/swiftlang/swift-corelibs-libdispatch) 和适用的上游 Blocks runtime | 验证 Darwin 导出、Block 布局、调度与取消语义；同一对象不得落入两个互不兼容的运行时 |
| Swift runtime / 标准库 | [Swift 官方源码](https://github.com/swiftlang/swift) | 保留目标 Darwin ABI，接入 Mine loader、ObjC、并发和系统接口 |
| libc++、libc++abi、libunwind、compiler-rt | [LLVM 官方源码](https://github.com/llvm/llvm-project) | 构建应用侧所需库；验证 Mach-O 异常展开与宿主边界 |
| 图形、文本、图片和 PDF | Mesa、FreeType、HarfBuzz、Fontconfig、适用的图片/PDF 开源组件 | 版本在引入时锁定；Mine 自己提供 macOS API、布局与渲染语义 |
| libSystem、加载器、系统服务 | Mine 自研，可复用适用的 Apple 官方开源算法或组件 | Darwin 到 Linux 的完整接口适配及错误语义 |
| Foundation、AppKit、SwiftUI、Metal、CGL | Mine 自研兼容接口 | 对象模型、行为及后端实现；不导入 Darling/Cocotron 分支 |

`swift-corelibs-foundation` 的官方说明明确区分了非 Darwin 实现与系统 Foundation。因此可评估其适用源码，但不能把 Linux 版 Foundation 直接替换进 Mac 应用。[官方说明](https://github.com/swiftlang/swift-corelibs-foundation)

Swift 的 ABI 保证具有平台边界。方案必须验证 Darwin 二进制所需的调用约定、类型元数据和 ObjC 互操作；安装一个 Linux Swift 工具链不能视为完成这一步。[Swift ABI 说明](https://www.swift.org/blog/abi-stability-and-more/)

每个引入组件记录：上游地址、不可变版本、源码哈希、补丁列表、许可证、构建配方、输出文件及依赖。正式锁文件不得保留占位版本或伪造哈希。Mine 原创代码的许可证在基础工程阶段明确，上游文件保留其各自许可与来源。

## 5. 运行时必须解决的接口

### 5.1 加载器

处理 Mach-O/Fat 文件选择、段映射、保护属性、ASLR、入口和启动参数；实现依赖图、`@rpath`、`@loader_path`、`@executable_path`、弱符号、re-export、符号绑定与重定位。

按测试程序及真实应用实际使用情况支持 dyld info、export trie 和 chained fixups，并记录尚未支持的格式。实现初始化/析构顺序、动态加载、镜像枚举、线程局部变量、ObjC 镜像注册及异常展开信息注册。

首个验收必须实际执行 Mach-O 指令并解析依赖；仅输出文件信息的分析器不算加载器完成。

### 5.2 libSystem 与 Darwin 服务

优先实现：内存与分配、文件/路径、时间、环境变量、线程、互斥锁、条件变量、线程局部存储、取消、信号、socket、kqueue、必要的 Mach 端口/消息和 bootstrap 行为。

大部分应用调用通过 Mine 的库入口转换。对直接发起 Darwin 系统调用的程序，设置独立捕获与分派路径：开发初期可由 Mine 启动器监督自己的子进程，以 `ptrace` 验证语义，并明确区分 Mach-O 调用点与宿主 ELF 调用点。后续优化捕获方式必须保持同一组语义测试；不能将未知 Darwin 调用直接送入 Linux 系统调用表。该路径的性能和目标应用兼容性单独记录。

文件系统策略从第一阶段定义：应用包只读加载，用户文档映射到明确的宿主路径，偏好设置和缓存进入 Mine 的用户数据目录。`NSBundle` 路径、应用资源与当前工作目录分别处理。

### 5.3 Objective-C、Foundation 和 AppKit

Objective-C 验证类/元类、category、protocol、selector、消息发送与转发、实例变量、ARC、weak、autorelease、异常及 Blocks。不能把 GNU Objective-C ABI 的源码演示成功当成 Apple ABI 兼容成功。

Foundation 首批实现字符串、集合、数据、数字、日期、URL、文件、Bundle、属性列表、归档/解档、通知、RunLoop、计时器及必要的 KVC/KVO。CoreFoundation 与 Objective-C 的桥接对象需要共享一致的所有权和类型语义。

AppKit 首批实现应用生命周期、事件循环、窗口、视图、菜单、动作响应链、常用控件、文本/图片、nib/xib 资源解码、布局、剪贴板、文件面板和文档打开。Auto Layout 的约束解码与布局求解分别验收；仅保存约束对象不算布局完成。

## 6. 图形、窗口与媒体

```text
Metal 应用 ── Mine Metal ───────────────────────┐
                                               │
OpenGL 应用 ── Mine CGL/NSOpenGL ── Mesa Zink ────┼── Vulkan ── Wayland
                                               │
AppKit/QuartzCore ── Mine 绘制与合成后端 ────────┘
```

Wayland 负责窗口、输入与呈现协议；Vulkan 负责 GPU 工作。实现标准 Wayland 客户端后端，覆盖 xdg-shell、键盘/指针、缩放、剪贴板及窗口生命周期，适配现有合成器，不依赖 Cutefish 专用协议。

Metal 分成两个独立部分：

- **API 与执行模型：** device、queue、command buffer/encoder、buffer、texture、pipeline、同步与 CAMetalLayer drawable。
- **着色器：** 识别应用实际携带的 metallib/AIR 版本，逐步实现到 SPIR-V 的转换和语义验证；运行时编译 MSL 的需求另列能力。只让自带 SPIR-V 示例运行，不能证明原版 Metal 应用兼容。

VLC 3.0.24 先按其真实导入和运行路径确定 CGL/OpenGL、CoreAudio/AudioUnit 及其他接口优先级。CGL 的上下文、drawable、线程绑定、交换和导出桥接由 Mine 实现；不取用 Darling 的 GL/EGL 包装。Mesa Zink 提供 OpenGL 到 Vulkan 的实现，支持范围同时取决于 Zink 和宿主 Vulkan 能力。[Mesa 官方文档](https://docs.mesa3d.org/drivers/zink.html)

早期允许 CPU 绘制或回读作为定位与正确性基线，并在结果中标明。正式 GPU 路径增加共享图像、同步与必要的 dma-buf 互操作，不能把逐帧 CPU 回读描述为零拷贝。

音频先实现目标程序所需的 CoreAudio/AudioUnit 接口并对接 PipeWire，校验格式、回调、缓冲和时钟。首个 VLC 播放允许应用自身的软件解码；VideoToolbox 与硬件视频解码后续独立实现和验收。渲染加速不等于硬件解码。

## 7. 新项目目录规划

以下为目标结构；M0/M1 对应工程、SDK、加载器、桥接、工具和测试目录已建立，后续运行时及框架目录随实现增加。

```text
Mine-macos/
  PLAN.md
  README.md
  CMakeLists.txt
  LICENSE
  THIRD_PARTY_NOTICES.md
  cmake/                 # Host/Guest 工具链与构建目标
  sdk/                   # 自有/公开来源的 ABI 头文件、导出定义和链接桩
  src/
    launcher/            # mine 命令、应用包启动
    loader/              # Mach-O、dyld 接口、镜像注册
    bridge/              # Mach-O 与 Linux 的参数和回调边界
    system/              # libSystem 及 Darwin 服务语义
    runtime/             # objc4、Blocks、Swift 的 Mine 平台适配
    frameworks/          # Foundation、AppKit、SwiftUI 等
    graphics/            # Metal、CGL、Vulkan、绘制合成
    platform/            # Wayland、音频、宿主服务
  third_party/
    sources.lock.json    # 官方来源、版本、哈希及依赖
    recipes/             # 构建配方
    patches/             # Mine 自己维护的上游移植补丁
    licenses/
  tools/                 # 下载、ABI 分析、资源准备、构建和证据收集
  tests/
    abi/                 # 调用、布局、异常、线程与对象探针
    loader/
    frameworks/
    graphics/
    integration/         # VLC 与其他原版应用
    oracle/              # macOS 参考运行及结果比较
  fixtures/              # 小型、自有或可分发测试数据
  docs/                  # 架构决策与实际支持范围
  build/                 # 忽略：构建结果
  .cache/                # 忽略：下载的源码和测试应用
  artifacts/             # 忽略：日志、图像及测试结果
```

发布安装树区分宿主二进制、应用侧 Mach-O 兼容库、资源和用户配置。所有项目内部路径从项目根或安装前缀解析，不写死个人目录，不使用指向旧项目或工作区产物的符号链接。

## 8. 阶段、依赖和退出条件

各阶段从可验证结果推进，不承诺未经测量的工期。旧实现的测试结论不计入新项目进度。

| 阶段 | 依赖 | 主要交付 | 必须达到的退出条件 |
| --- | --- | --- | --- |
| M0 独立构建基础 | 无 | 工程、Host/Guest 工具链、源码清单、最小 SDK、VLC 分析工具与测试应用清单 | 干净目录构建出最小 Mach-O；查明 VLC 架构、依赖和最低版本；任何步骤都不读取旧 Mine 或 Darling |
| M1 独立加载执行 | M0 | loader、启动器、最小 libSystem、动态加载与错误诊断 | 实际运行 Mach-O Hello World、跨 dylib 调用、初始化/析构、弱符号及 TLS 探针；正常退出 |
| M2 系统与运行时基础 | M1 | Darwin 线程/事件/系统服务、objc4 移植、Blocks、基础 dispatch、C++ 异常支持 | 多线程/超时/取消、消息发送、ARC/weak、Block 和异常探针通过；错误路径不会伪装成功 |
| M3 Foundation 与资源 | M2 | CF、Foundation 子集、Bundle、归档、RunLoop、资源解析 | 相同 Mach-O 探针在 Mac/Mine 上的关键结果一致；重新验证原版 VLC 的命令行启动和退出 |
| M4 图形窗口闭环 | M3 | AppKit 子集、文本/图片、布局、Wayland 输入与窗口、基础绘制 | 二进制测试窗口可见且能交互、调整大小和关闭；继续跑出原版 VLC 可交互主窗口 |
| M5 VLC 视频与音频 | M4 | 自研 CGL 桥、源码构建 Mesa/Zink、所需音频接口、插件加载补齐 | 原版 VLC 播放本地视频并输出音频，支持暂停/继续/拖动/缩放/退出，通过下述完整验收 |
| M6 Metal 独立闭环 | M2、M4 的呈现接口 | Metal API、目标 metallib/AIR 转换、CAMetalLayer 与同步 | 原版 Mach-O Metal 探针完成计算读回、纹理绘制与连续窗口呈现；增加真实 Metal 应用验证 |
| M7 Swift / SwiftUI | M2、M3、M4 | 源码构建的 Darwin ABI Swift runtime、ObjC 互操作、SwiftUI 二进制子集 | 未重编译的 Swift 程序与混合 ObjC 程序运行；SwiftUI 原版二进制能布局、响应状态变化和输入 |
| M8 通用分发与扩展 | 至少 M5；其他能力按实际结果列出 | 原生安装包、可重建源码包、兼容矩阵、更多应用与平台测试 | 两种 Linux 发行版干净构建和运行；不需 Darling/旧 Mine/运行容器；至少增加一个非 VLC 应用验证通用性 |

M6、M7 的小型可行性探针应在 M2 后尽早开始，识别着色器和 Swift ABI 的阻塞；完整实现不阻塞第一个 VLC 里程碑。M8 可先发布明确标注范围的实验版本，不能把尚未通过的 Metal 或 SwiftUI 能力列为支持。

ARM64 原生支持在 x86_64 基线稳定后增加，复用平台无关的系统和框架代码，单独处理指令集入口、调用约定、结构返回、原子与必要的指针认证差异。跨架构执行需要另设 CPU 翻译方案。

## 9. VLC 的明确验收标准

验收输入为官方 Intel64 VLC 3.0.24 应用包，记录下载来源、压缩包哈希、主程序和随附库的哈希及启动参数。重新获取到新项目缓存，不能依赖旧目录中的 DMG 或解包结果；原版应用本身无需源码重编译。

使用自有生成、带运动画面和时间标记的 H.264/AAC 测试视频。生成脚本、参数、文件哈希与时长可复现。验收时同时记录：

- [ ] 应用及插件的文件哈希保持不变，实际加载的是原版 Mac 程序。
- [ ] 有可见的 VLC 主窗口；能够打开文件、响应输入、调整窗口尺寸。
- [ ] 窗口内出现连续变化的视频画面，并核对时间点或帧内容；后台解码 EOF 不算窗口播放成功。
- [ ] 有实际音频输出；检查回环采集与实际听感，音画同步采用声明的测量方法和阈值。
- [ ] 暂停、继续、拖动和播放到末尾行为正确；界面状态跟随播放变化。
- [ ] 连续播放至少 10 分钟，无崩溃、卡死或持续增长的资源泄漏；记录 CPU/GPU、内存和丢帧，不把性能数字当作未经比较的结论。
- [ ] 关闭应用后正常退出，相关线程、音频流、窗口和 Mine 辅助服务资源得到释放；超时杀进程不能算正常退出。
- [ ] 至少重复启动与关闭 5 次，保存结构化结果、退出码、必要截图/视频及运行时构建清单。

不使用 Linux VLC 替代原版 Mac VLC，不修改 VLC 二进制规避接口，不以空函数返回成功覆盖会影响上述行为的功能。

## 10. REA 与 macOS 虚拟机的开发闭环

对每个真实失败使用同一流程：

1. 在 Mine 记录缺失符号、selector、异常或行为差异，保留最小触发条件。
2. 使用 REA 分析目标应用及参考框架的接口、调用关系与资源格式，结合公开文档判断需要实现的语义。
3. 在独立的 macOS 参考环境运行探针，记录参数、返回值、错误、事件顺序或必要的图像结果。
4. 在 Mine 写可独立解释的实现；不得把提取的闭源库、反编译函数体或原机缓存作为运行时实现交付。
5. 将关键行为加入通用探针，再运行原版应用确认该问题已解决且未破坏已有能力。

ABI 提取清单可作为待核查的接口目录，不等于实现完成。来自 mac-on-wayland 的工具或资料仅为可选输入，逐项核实来源和依赖；新项目不自动导入其全部源码、sysroot 或原生框架。

虚拟机只是参考环境，普通构建和运行不启动它。参考环境地址、镜像和凭据通过本地配置提供，缺失时离线回归仍可使用已保存的自有测试结果；新问题的原生对照标明待验证。

## 11. 删除旧 Mine 后的独立性

本计划不要求先恢复或复制旧目录。默认重新实现生产代码，并从官方上游获取第三方组件；旧项目中的独立自有算法或测试若仍可取得，只能作为可选候选逐文件评估，不作为阶段前置条件。

落实以下规则：

- `Mine-macos` 中不出现用于运行或构建的 `../Mine` 引用、旧构建绝对路径、旧镜像 ID 或指向旧项目的软链接。
- VLC 安装包、源码下载、测试媒体及构建缓存有新项目自己的获取配方；缓存可以全部删除后重建。
- macOS 参考环境与 REA 不进入生产依赖链；已有接口资料丢失时可重新生成。
- 首轮 CI 和发布验证使用只包含新项目源码及声明依赖的干净环境，旧 Mine 与 Darling 均不可见。
- 应用代码、头文件、生成器、链接桩和第三方传递依赖一起检查来源；仅搜索文件名中的 Darling 字样不足以证明独立。

## 12. 第一轮实施任务

本节是实施入口。先完成 M0/M1 的可执行结果，再逐层扩展；勾选表示该项已有实现或实测证据，不表示后续图形/框架里程碑完成。

- [x] 建立根构建、README、许可证、忽略规则与 Host/Guest 两套目标；不从旧项目复制整个目录。
- [x] 定义来源锁文件及配方格式，锁定 LLVM 工具版本和首批实际使用的源码依赖。
- [x] 用 Clang/LLD 和最小 Mine SDK 生成没有 macOS 私有 sysroot 依赖的 Mach-O 探针。
- [x] 实现独立 `mine inspect`：输出架构、加载命令、依赖、入口、导入和部署目标。
- [x] 在新缓存获取并分析官方 Intel64 VLC 3.0.24；据实际接口形成首批兼容清单，不猜测版本或哈希。
- [x] 实现映射、入口执行、基本符号解析和最小系统桥接，运行 Mach-O Hello World。
- [x] 加入动态库、初始化、TLS 和回调的跨边界测试，确定后续 ObjC 接入方式。
- [x] 建立 `mine doctor` 与结构化错误输出，明确区分未实现接口、程序错误和宿主能力不足。
- [x] 在不提供旧 Mine、Darling 和 macOS 系统库的环境重复构建和运行上述探针，作为 M0/M1 的证据。正式结果见 `artifacts/isolated/`：Clang/LLD 20.1.8，54 项检查通过，含安装后执行。

已提供 `mine run <应用路径>` 启动入口和上述 M1 探针；原版 VLC 当前明确报缺少 CoreFoundation，尚不能视为启动成功。全部实现和运行不依赖 `mac-on-wayland`，其中提取的闭源 macOS 库仅允许作接口/行为参考，不进入编译、链接、运行或发布输入。

M2 VM 扩展的历史验收在 `artifacts/isolated-remap/`：锁定的 LLVM 20.1.8 工具链、libunwind/libc++abi/libc++/compiler-rt 源码和 Apple 开源错误表，109 项检查、安装及安装后 SDK 编译运行通过。此前 64 项展开、73 项 C++ ABI、92 项标准库、99 项锁、101 项分配器和 104 项 Mach 线程/匿名 VM 检查保留作历史证据。已实现真实线程寄存器采样、端口引用/dead name、VM 分配/保护/部分释放、共享别名、独立快照重映射、重叠与原地址重映射，以及复制后的 Mach-O 文本执行；执行地址快照支持并发更新和系统调用监督。VM 服务管理加载器镜像与自身分配/重映射的区域，不持有应用可见文件描述符；完整地址空间、fork 继承、objc4、Blocks/dispatch、完整 Mach IPC、信号与事件服务仍需继续实现。没有原生 Mac 对照结果，不能宣称完整 ABI 兼容。

Blocks 与加载器扩展的历史验收在 `artifacts/isolated-blocks/`：119 项检查、干净隔离构建、安装以及安装后 C++/Blocks SDK 编译运行通过。新增运行时均来自固定版本的官方开源源码，真实 trampoline 汇编未修改；ObjC 类、ARC/weak、Block-to-IMP 生命周期和剩余 22 项 objc4 链接依赖尚需实现。详见 `docs/blocks-runtime.md` 与 `docs/status.md`。

CRT 与进程接口的历史验收在 `artifacts/isolated-process/`：122 项检查及安装后 SDK 编译运行通过。31 个 objc4 单元重新编译通过；实际链接剩余 8 个诊断、backtrace 与 dispatch 符号，未用空实现绕过。完整 M2 与 M3–M8 仍待完成，详见 `docs/process-runtime.md`。

诊断与展开接口的历史验收在 `artifacts/isolated-diagnostics/`：134 项检查、离线隔离构建、安装以及安装后 C++/Blocks/崩溃注释与 backtrace SDK 编译运行通过。真实跨库/跨线程 compact 与 DWARF 栈、镜像内独立注释、日志接收和终止错误路径均有探针；工具链补丁、llvm-ar 与静态注释归档的来源和哈希已记录。31 个 objc4 单元重新编译通过，链接剩余一个 dispatch_queue_get_label；并非 ObjC 运行时验收。完整 M2 和后续阶段继续实施，详见 `docs/diagnostics.md`。


objc4 运行时已纳入正式构建及安装：31 个上游编译单元、六文件移植补丁、dyld 构建头、公共 SDK 头和许可证均有固定配方与哈希。最初五项探针使该检查点的回归总数达到 148，覆盖真实类/category/protocol、整数/浮点/结构消息返回、方法替换与转发、动态类与插件、ARC/weak、线程同步，以及真实 compact/DWARF 混合异常展开。隔离验证入口 `tools/verify_isolated.py --output artifacts/isolated-objc` 另检查安装后 ARC SDK 编译/链接/执行。该 148 项检查点证据保留，详见 `docs/objc4-port.md`。

NSBlock 集成检查点增加五项探针，当时总数为 153。自有 MIT 适配器与 31 个上游 objc4 单元一起编译，在 Swift Blocks 原有具体类存储中原地注册类，接通真实 retain/release/destruct 回调；Swift Blocks 核心与 Apple trampoline 汇编保持原样。已验证 MRC/ARC 对象捕获、copy 属性、weak/byref/nested Blocks、并发最终释放、dispatch 回调中的对象和显式自动释放池、libobjc 延迟加载，以及 2400 个普通/stret IMP 的多页分配和释放后复用。新隔离入口 `tools/verify_isolated.py --output artifacts/isolated-objc-blocks` 还编译运行安装后 ARC Block 和 Block-to-IMP 探针。该检查点之后继续接入 OS_dispatch 类；剩余 M2 系统接口、Foundation、原生 Mac 对照和 M3–M8 尚待完成，VLC 仍缺少 CoreFoundation。详见 `docs/blocks-runtime.md`。


dispatch Objective-C 集成新增六项检查，总数为 159：ARC/MRC 队列、group、信号量和数据对象共享 C/ObjC 引用计数，weak、关联对象、取消/最终清理、运行时工作项自动释放池，以及 ObjC/C++ 回调异常的捕获和终止边界均有实际探针。源码构建顺序通过独立 C dispatch 测试库解除链接环，再生成并安装真正的 ObjC dispatch；该测试库不进入安装。NSData 桥接尚未实现，数据对象使用一致的 dispatch 所有权。新的隔离入口为 `tools/verify_isolated.py --output artifacts/isolated-dispatch-objc`，额外编译运行安装后 ARC/MRC dispatch SDK 探针。完整 M2 与 M3–M8 继续推进。详见 `docs/dispatch.md`。

ICU 依赖检查点增加五项检查，总数为 164。官方 ICU-531.48（ICU 53.1）编译为真正的 Mach-O `libicucore.A.dylib`；本机源码工具将上游文本资源及提供的非可执行 Unicode 表重新打包，3185 项、24440240 字节的数据嵌入库中，本机 ICU 动态库不进入安装。Unicode、规范化、编码、排序、泰语分词、正则、数字/货币、日期/时区、并发初始化及清理后重建均有探针。OpenLibm v0.8.7 的 22 个未修改单元提供所需 binary64 子集；严格浮点选项保留真实异常标志。时区状态尊重 CRT 环境替换，`strnlen` 验证了不可访问页边界。隔离入口为 `tools/verify_isolated.py --output artifacts/isolated-icu`，并用安装后 SDK 编译运行全部五个新探针。CF-1153.18 仍处于源码评估阶段；公开版本关闭了 ObjC 桥接，需自研接通，原版 VLC 仍缺少 CoreFoundation。完整 M2、M3–M8 与原生 Mac 对照继续推进。详见 `docs/icu-runtime.md`。
