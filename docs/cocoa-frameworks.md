# Mine 的 Objective-C、Foundation 和 AppKit 实现

这批代码直接在 `src/frameworks/Foundation/` 和 `src/frameworks/AppKit/`，公开头文件在 `sdk/include/`。构建入口是 `tools/build_guest.py` 调用的 `tools/build_frameworks.py`，没有单独的演示运行时。加载器按 Darwin install name 提供两个 Mach-O 框架：`/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation` 和相同布局的 `AppKit.framework`。AppKit 使用 Mine 的 Foundation；两者使用原有 libSystem 和源码构建的 objc4，字符串转换使用已经锁定的 Apple ICU。

2026-11-07 本轮已验证原版 VLC 默认六线程软件解码用户 H.264，在原 GUI 显示连续视频，
经 AUHAL 向默认物理 Speaker 输出，并以 `--play-and-exit` 正常退出 0。2:1 位图快路径
将该样本的 Wayland 提交率从 10.07 fps 提升到 25.71 fps；不能据此宣称无抖动或音画同步。
seek/pause/stop 尚未独立验收。首轮常规构建、CTest 3/3（含 301 项 loader 和 Pulse 音频）
及安装版媒体运行通过；随后安装 SDK 探针暴露了退出后继续读取 Wayland 的竞态，现已增加
stop 检查；修复后最终常规构建、CTest 3/3（301 loader）及 30 个安装 SDK 探针共 32 次
执行通过。最终安装版完整 MP4 有声运行退出 0，并保留独立帧/样本比较。上轮 293 项
loader 与 19 个安装 SDK 探针的 21 次执行仍保留为历史记录，不替代本轮最终结果。

Mine 的 `Cocoa.framework/Versions/A/Cocoa` 由 MIT 源码构建，直接再导出本项目的 AppKit 和 Foundation。Tahoe 的依赖清单显示，原生 Cocoa 再导出 AppKit 和 CoreData，Foundation 也可经 AppKit 访问。Mine 仅提供现有的 AppKit 与 Foundation 接口，CoreData 仍待实现。CocoaVersionNumber 和 CocoaVersionString 标识 Mine 的框架版本。客户端可导入 `<Cocoa/Cocoa.h>`，在现有 Mach-O 链接参数中使用 `-syslibroot "$PWD/build/runtime" -F "$PWD/build/runtime/System/Library/Frameworks" -framework Cocoa`。安装后应把 syslibroot 指向安装前缀下的 `lib/mine/runtime`。

CoreServices.framework/Versions/A 再导出 Mine 的 CFNetwork 和 CoreFoundation。CFNetworkCopySystemProxySettings 返回调用者持有的不可变快照。Linux 侧读取 guest 的小写 `http_proxy`：未设置时省略 HTTP 字段，空字符串表示显式禁用，此时只返回 HTTPEnable=0；普通 HTTP 代理提供 HTTPEnable=1、主机字符串和端口数字。省略端口时使用 80，用户名和密码不进入字典。支持带括号的 IPv6；不支持的协议和无效端口省略 HTTP 字段。此实现覆盖手动 HTTP 代理查询；桌面系统配置数据库、HTTPS、PAC、绕过规则与实际请求的代理路由仍待接入。配套 CF 读取复用 NSDictionary、NSNumber 与 NSString；数字读取当前支持 SInt32/int，字符串复制支持 UTF-8。原生对照和 Mine 结果在 `artifacts/http-proxy/comparison.json`。

| 行为 | 独立实现与验收 |
|---|---|
| ObjC 转发、签名、异常 | Foundation 为 objc4 安装普通和 stret 转发入口。快速替代接收者路径保留寄存器、栈、可变参数及聚合返回。慢速 forwardInvocation: 复用 NSMethodSignature/NSInvocation，支持固定的整数、对象、指针和浮点参数/返回、溢出栈参数、selector 改写和异常回传。慢速路径仍不支持聚合、long double 或一般可变参数。见 `objc_cocoa_forward.m`、`invocation.m`。 |
| 字符串、常量、异常对象 | NSString/NSMutableString 提供 UTF-16 索引、取子串、拼接、比较及替换、不可变/可变拷贝；测试跨镜像的编译器字面量、代理对、内嵌 NUL、无效 UTF-8、只实现 primitive 的子类与越界异常。NSException 保存名称、原因和 userInfo，使用真实 objc4 异常展开。见 `foundation_strings.m`、`foundation_collections.m`。另有 ICU 搜索、规范化、大小写和可变参数格式化。文本探针覆盖组合字符、正则、土耳其语和位置参数。 |
| 集合 | NSArray/NSMutableArray 与 NSDictionary/NSMutableDictionary 支持 Clang 字面量、索引/键下标、不可变快照、快速枚举和枚举中突变异常；集合持有元素，字典复制新键。字典目前线性查找。实例包括线程私有字典和异常的 userInfo。见 `foundation_collections.m`。NSSet、NSIndexSet、反向枚举、回调、排序、NSData 和 NSError 的范围见下表。当前 CFArray 子集另验证类型回调与 NULL 回调的原始指针所有权，不代表完整 CF 集合桥接。 |
| 池与线程 | NSAutoreleasePool 关联 objc4 的池边界；覆盖嵌套、显式加到外层、重复加入、线程退出时清理。NSThread 用 guest pthread 识别主线程、按线程存对象/字典、持有分离线程的 target/argument 或复制 block。见 `foundation_pool.m`、`foundation_thread.m` 和集合探针。未覆盖 NSThread 实例的完整启动/取消状态机。 |
| 几何与装箱 | Darwin x86_64 的 NSPoint/NSSize/NSRect 和 NSRange；矩形交并、点命中与翻转边界；NSValue 复制带类型的字节。NSGetSizeAndAlignment 处理标量、指针、数组、结构体与联合体的对齐；不宣称支持位域或向量编码。见 `foundation_values.m`。 |
| 响应者与事件 | NSResponder 的非持有 nextResponder、动态动作查找、命令及鼠标/键盘转发；NSEvent 的自定义、鼠标、键盘和跟踪事件构造，保存坐标、时间、修饰键、事件编号及相应载荷。错误种类访问抛异常。测试含方法替换、事件穿过真实响应者链及输入字符串所有权。见 `appkit_responder.m` 和 `appkit_events.m`。Wayland 输入也进入同一队列，下表记录了从协议到视图的验证。 |

| 新接入的行为 | Mine 的接口和实际验证 |
|---|---|
| 数字、代理和文本 | NSNumber 保留 64 位有符号与无符号精度。NSConstantIntegerNumber、NSConstantFloatNumber、NSConstantDoubleNumber 使用常量对象布局。NSNull、真正的根类 NSProxy、NSUUID、NSLocale、ICU 搜索/规范化以及带位置参数、对象与 UTF-16 字符的 NSString 格式化都有 Mach-O 客户端。 |
| 集合、数据和文件 | NSSet、NSMutableSet、索引集的区间合并/分割/移动、NSEnumerator、数组和字典的遍历/排序。NSData 支持重叠范围替换、不可变拷贝、Base64、读文件、原子写及禁止覆盖。失败会返回含 POSIX 原因的 NSError。 |
| 通知、操作和运行循环 | 每线程的 NSRunLoop 按模式调度 NSTimer、延迟 selector 和 block。Linux 等待描述符可同时接收跨线程唤醒、主 dispatch 队列和显示输入。NSOperationQueue 有并发上限、依赖、暂停、取消、完成等待和主线程队列。NSNotificationCenter 支持弱观察者、同步投递、过滤与回调期间的移除。 |
| KVC、KVO 和绑定 | 对象、数值、常用结构体和直接 ivar 的 KVC。KVO 在 objc4 上安装通知子类，支持 initial/prior/new/old、上下文、依赖键、替换嵌套键路径的中间对象和按索引变更。观察者可在 dealloc 中显式注销；不保留对象，并保留自动清理和错误注销异常。AppKit 将模型和控件同步，可以使用 NSValueTransformer。 |
| 结构化文件 | NSJSONSerialization 读写 JSON，支持片段、可变容器、Unicode、循环与非法输入检查。NSPropertyListSerialization 读写 XML 和二进制 plist，读取 OpenStep 字典、数组和本地化字符串表。与 Python plistlib 双向互读日期、二进制数据、非 ASCII 字符和大整数。 |
| 应用、菜单、控件和视图 | NSApplication 管理启动通知、主循环、按掩码等待/查看/取出事件、动作查找和停止。nextEvent 等待每轮释放 callback 临时对象，并以非阻塞方式服务 Wayland buffer-release；`appkit_event_pump` 无窗口验证连续 block/timer 的释放与返回事件生命周期。NSWindow 和 NSView 管理第一响应者、坐标/翻转变换、命中测试、拖动捕获和 autoresizing。普通 titled 窗口由 Mine 绘制 28pt 标题栏、居中标题和三个窗口按钮，内容坐标保持独立；`window_chrome` 覆盖 1×/2×、动作、全屏和工具栏几何。NSMenu/NSMenuItem、NSCell/NSActionCell、NSControl、NSButton 支持数据、按键和动作。 |
| 约束布局 | NSLayoutAnchor、NSLayoutConstraint 和常用 Visual Format 生成线性约束。自有两阶段线性求解器按优先级求解等式、不等式、固有尺寸与 fittingSize，改变常量或父视图尺寸会重新计算实际子视图 frame。移出父视图会移除跨层级的约束。 |
| 桌面绘制与输入 | Linux 端用 xdg-shell、EGL、wl_shm、wl_seat 和 XKB。窗口背板跟随 Wayland 整数缩放，AppKit 通知视图与图层重新绘制，布局和输入使用逻辑坐标。`appkit_hidpi` 和 `control_input` 覆盖 1×/2×。原版剪映在 Intel 和 NVIDIA 上均提交 2880×2160 的 Qt 编辑器纹理，对应 1440×1080 逻辑窗口。透明窗口按 `backgroundColor` 与 `isOpaque` 的实际返回值绘制，导出格式菜单定位在触发控件下方。字体使用 HarfBuzz 排字和 FreeType 栅格化。 |
| OpenGL 与窗口 | CGL/GL 接到宿主 EGL 和桌面 OpenGL。适用视图使用 Wayland EGL 子表面直接 swap，guest 探针测得 138 次 swap、0 readback，覆盖 resize/关闭；其他场景保留 CPU 位图回退。新增 IOSurface NV12 两平面上传与状态恢复探针。原 VLC 新路径完整验收仍待完成；无完整 GL/GLSL 或 dmabuf 零拷贝，见 `vlc-status.md`。 |
| H.264 硬解子集 | Mine 自有 CoreMedia/CoreVideo/IOSurface/VideoToolbox 适配器使用单独锁定、动态链接的 LGPL FFmpeg n8.0.1 与宿主 VAAPI；guest 457 帧含 seek/重建逐帧匹配软件参考。原 VLC 已选择 videotoolbox/glconv_cvpx 并收到首帧；其他编码、一般异步解码与零拷贝仍待完成。 |
| 音频输出子集 | CoreAudio 实际设备与音量服务、AudioUnit HALOutput 的 guest render callback 和打包 float32 PCM 接到已有 PulseAudio 输出。原版 VLC AUHAL 已向默认物理 Speaker 输出；私有录音有参考对齐比较。AudioToolbox 仅实现已校验的线性 PCM 格式/转换子集，压缩解码由原版随包 FFmpeg 完成。一般 AudioUnit 插件、录音、直通和完整 AudioToolbox 未实现。 |
| URL 与文件 | 字符集按 Unicode 码点判定，URL 解析保留相对引用、空查询项、重复键和百分号转义。NSFileManager 和 NSFileHandle 走 Mine 的 Darwin 文件接口，验证了目录复制、拒绝覆盖、符号链接、属性、递归删除、句柄和管道。见 `foundation_urls`、`foundation_files`。 |
| Bundle 与偏好 | NSBundle 读取 Contents、Info.plist 和本地化资源，能把 Mach-O 插件交给原加载器。NSUserDefaults 在 XDG 数据目录按域保存，多个进程对同一域写不同键时保留双方的变化。测试用 Python plistlib 独立核对最终文件。见 `foundation_bundle`。 |
| 键控解档和 nib | NSKeyedUnarchiver 接受 XML/二进制键控 plist，保留同一对象身份和循环引用，安全解档在创建类实例前检查允许的类。AppKit 能从键控 nib 和 NIBArchive v1 建立窗口、视图、按钮、菜单、outlet 与 target/action，并在接线后调用 awakeFromNib。见 `foundation_archive`、`appkit_nib` 及 Python 独立生成的两种二进制样本。原生 ibtool 生成的各版本资源、旧式 typedstream 及其余控件仍待验收。 |
| 控制器与富文本 | NSWindowController 按需加载窗口，NSViewController 接入响应链、窗口显隐与布局回调。属性字符串按 UTF-16 范围保存属性，支持可变文本视图、区间合并与枚举。排序描述符支持 KVC 键路径及多键排序。`foundation_attributes`、`appkit_controllers`、`appkit_wayland` 覆盖这些入口，协议对端还检查同一行两种颜色的实际字形像素。 |
| 筛选、十进制与格式化 | NSPredicate 以 KVC、变量和类型化参数做筛选，支持 AND/OR/NOT、量词、字符串与范围比较。NSDecimal 的 20 字节 Darwin 表示、十进制算术和舍入基于已锁定的 Apple ICU 十进制引擎。NSDateFormatter、NSNumberFormatter 与 NSTimeZone 也使用同一份 ICU 数据。Python Decimal 独立核对精确 JSON 数值。`foundation_predicate`、`foundation_formatters` 验证这些路径。 |
| 栈、滑块和分段控件 | NSStackView 将排列、间距与尺寸关系交给已有布局求解器。NSSlider/NSSliderCell 与 NSSegmentedControl/NSSegmentedCell 处理数值、区段、跟踪和动作。NSBox 布置内容区，NSProgressIndicator 按数值或运行循环计时器绘制。见 `appkit_widgets`。 |
| 文字编辑 | NSTextField 通过窗口共享的 NSTextView 编辑，支持可取消的格式校验、选区、组合文本、编辑通知和提交 action。组合字符的选区与退格遵循 Unicode 16 的扩展字素边界。验证包括独立的 1,093 条官方向量、代理对和 emoji ZWJ。见 `appkit_editing`、`foundation_graphemes`。宿主输入法协议、完整文本系统、双向段落和跨字体回退仍待验收。 |
| 进程与任务 | NSProcessInfo 读取 guest 参数和环境、进程标识、主机内存、CPU 数量和启动时间。NSTask 启动 Mach-O 子程序时走原有监督器，提供真实子进程 PID、退出码或终止信号，支持独立环境、工作目录和标准流。`foundation_task` 验证嵌套 Mach-O、Linux 助手、管道 EOF、失败重试和终止回调。报告的兼容系统版本跟随主镜像/Bundle 的 minOS（下限 10.13，默认 15.6），不是把整个 Mine 固定为 10.13。 |
| 路径和弹出按钮 | NSAffineTransform 和 NSBezierPath 支持仿射变换、三次曲线、轮廓范围、填充、描边、虚线和裁剪。路径蒙版同时作用于矩形、路径和字形。Wayland 对端读取实际像素，验证裁剪孔洞、旋转和虚线。`appkit_popup` 在窗口内打开选项、跳过禁用项、提交选择及取消；跨窗口的原生菜单弹层仍待接入。 |
| 请求、Cookie 和 HTTP | NSURLRequest 支持不可变快照和字段校验。NSHTTPCookieStorage 处理域、公共后缀、路径、安全 Cookie 和过期。NSURLSession 和 NSURLConnection 通过锁定源码构建的 curl、Mbed TLS 执行 HTTP/HTTPS。NSURLDownload 复用同一传输流程，流式写入目标文件并在创建线程回调；测试包括重定向、TLS、重名、取消、失败保留/清理，服务器通过数据回调确认才发送后续数据。缓存、完整认证挑战、代理、后台会话、NSURLSession 按块代理和 NSURLDownload 续传/源解码仍待接入。 |
| XML 更新清单 | NSXMLDocument/NSXMLElement/NSXMLNode 复用宿主 libxml2（>= 2.13），提供只读 DOM、命名空间、属性、子节点和 XPath 节点集。节点保留底层文档并复用包装对象身份。输入错误提供行列与 NSError；Sparkle 使用的禁止外部实体选项已验证。一般可写 DOM、完整 DTD、XSLT、XPath 标量结果和 NSXMLParser 尚未实现。见 `xml_document.m`。 |
| 偏好控制器 | NSUserDefaultsController 复用 NSUserDefaults 和既有 KVC/KVO，提供稳定的 values 代理、即时/延迟应用、初始值、保存/撤销。NSController 维护弱编辑器登记和提交否决。探针包含 Sparkle 的无 old/new 选项观察与真实控件绑定。CF 偏好写入/同步当前仅支持当前用户、任意主机范围。见 `defaults_controller.m`、`sparkle_support.m`。 |
| 滚动与表格 | NSClipView 约束文档范围，NSScrollView 同步滚动条和列标题。NSTableView 支持数据源、view/cell 两种绘制、选择及视图复用；归档和显式登记的 NSNib 模板复用已有资源、outlet/action、约束与唤醒流程。按指定行列重载保留其他单元、行数和选择。5,000 行探针核对可见区最多创建 5 个单元视图。Wayland 对端直接读取滚动后两行的颜色及视口边缘。 |
| 标签页、分割视图和矩阵 | NSTabView 处理 delegate 否决、切换时转移焦点、替换内容和鼠标命中。NSSplitView 的可拖动分隔条对相邻子视图重排，接受 delegate 范围约束。NSMatrix 管理二维 cell、添加/删除行列、单选/多选和目标动作。独立客户端从窗口发送鼠标事件。 |
| Apple Event | NSAppleEventDescriptor 支持有类型的标量、Unicode、列表、记录、带参数和属性的事件。NSAppleEventManager 在当前进程内执行注册处理器，支持嵌套发送、排队回复、挂起恢复和超时。跨进程 Apple Event、Carbon 的 AEDesc 和容器的原始二进制编解码待实现。接口依据 [Apple 的描述符文档](https://developer.apple.com/documentation/foundation/nsappleeventdescriptor)。 |
| 分布式通知 | NSDistributedNotificationCenter 通过同一用户的 Unix 数据报和二进制 plist 收发。接收入口在主队列，block 观察者可指定操作队列。NSApplication 在进入非活跃状态时暂停普通通知，恢复时刷新待交付通知。Foundation 的独立进程测试检查会话过滤和暂停策略，AppKit 的双架构测试检查应用状态与交付行为。每份消息上限 64 KiB，接收方队列满时允许丢包。[Apple 分布式通知文档](https://developer.apple.com/documentation/foundation/distributednotificationcenter) |
| 模态窗口、sheet 和警告框 | NSApplication 的嵌套模态循环在主线程处理输入。NSWindow 对文档级 sheet 排队，并允许紧急 sheet 暂停前一层；结束、关闭及回调内再入都有客户端测试。NSAlert 的按钮、键盘返回码、附件视图和抑制选项进入同一条呈现路径。独立 Wayland 对端核对每个 xdg 父窗口；KWin 虚拟输出进一步验证实际连接。NSOpenPanel/NSSavePanel 已接入 Mine 文件列表、目录导航、类型过滤、多选、扩展名和模态/sheet 返回值。 |
| 流与内容读取 | NSInputStream 和 NSOutputStream 支持内存、固定缓冲区与本地文件。JSON 处理短写、提前耗尽、流错误和逐块读取。NSArray/NSDictionary 的带错误 URL 入口可以经 HTTP 获取 plist，分别报告 HTTP 失败、解析失败和根类型不匹配。另已验证 C 字符串编码、UTF-16 终止符、转交缓冲区所有权、路径批量拼接及远程 file URL 的拒绝。套接字流和通用异步 stream delegate 仍待实现。 |

`nib_resources` 另验证独立编写的 ICNS 容器/RGB RLE/mask 解码、标准符号实际像素、
应用 bundle 作用域、复选框/单选框图片源和状态绘制掩码。嵌入式位图继续使用锁定 stb。
`nib_layout` 验证归档约束的 V2 属性、延后安装、KVC 运行时属性、窗口子类及其 outlet、
表格列/cell/数据源和归档 RGB/灰度/命名颜色后备值。NSWindowController 的资源查找尊重
子类 windowNibName，并在所属 bundle 与主 bundle 中查找；这些入口复用现有对象和布局器。
本轮原版 VLC 路径进一步修复 NSSplitView 的归档方向/分隔样式、NSFont 与 cell 的字体支持
对象、NSScrollView 的内容/滚动条接线及相关布局。`nib_layout` 增加实际 frame、字体和滚动
行为断言；约束求解器优化保持已比较的目标和约束结果，不等同于所有 nib 或原生布局等价。

`search_field` 使用已有 NSTextField 编辑器与 NSRunLoop，实现即时搜索、延迟合并、回车
整串提交和清空按钮。搜索历史/菜单、私有归档搜索模式标志仍待实现。菜单委托的直接/逐项
填充及 popup 打开/关闭/高亮回调由 `appkit_widgets` 验证。布局方向查询使用既有 ICU；
显式方向的存储不表示所有内建控件均已完成 RTL 布局。NSView 的拖入类型仅保存注册元数据，
尚无跨应用拖放协议。无障碍实现仅有只读元数据与独立属性覆盖，尚无 AT-SPI 传输或客户端动作。

`iokit_registry` 与 native `iokit_catalog` 验证来自 sysfs 的真实服务、匹配字典消费语义及
共享 Mach send right 的对象生命周期。仅发布块介质/分区、光驱，以及实际存在的 applesmc
光传感器；不是完整的 I/O Registry 树。IOServiceOpen 的 user client 协议仍报 unsupported。
`appkit_wayland` 另验证真实按下 serial 的 xdg 窗口拖动、最小尺寸请求，以及全屏退出时
0×0 configure 的状态/通知交付；`appkit_dialogs` 核对不可调整尺寸窗口的 min=max 约束。
尚无全局 presentation 设置、宿主全局窗口 level 映射或完整的退出全屏几何恢复。

`window_state` 验证实际窗口菜单项、鼠标移动投递、悬停边框、帧名称冲突、帧和树展开状态的
跨进程保存恢复。`restorable` 只保存恢复策略；自动重建窗口的引擎未实现。树节点可通过数据源
映射持久标识，当前保存到已有 defaults 属性列表。`nib_layout` 同时覆盖非零 UID 的 `$null`
表格连接，并保留普通文本中的同名字面值；重复展开已展开节点不会递归 reload。

`nib_resources` 的整图九宫格拉伸/平铺测试核对实际角、边与中心像素。`appkit_paths` 验证
由三次曲线构造的顺/逆时针圆弧、路径衔接和范围。`appkit_appearance` 验证已知外观名称、
基本继承、匹配及 visual-effect tint 的透明遮罩像素；背景模糊、完整 vibrancy、主题同步
尚未实现。toolTip 目前仅为文本元数据。旧 NSAlert 工厂与现代警告框共用模态循环，
分别保持 1/0/-1 和 1000 起的返回码。字体继续使用现有宿主提供方。

NSImage 的位图解档复用 NSBitmapImageRep 和现有解码链。新增 TIFF 子集仅支持首帧、
条带式未压缩 8 位灰度/RGB、大小端及两种 alpha；压缩、平面/分块、其他方向/位深及
ICC 转换尚未实现。`nib_resources` 用独立构造的数据核对实际像素与拒绝路径；也验证了
原版 VLC 后续窗口 nib 中的四份内嵌 TIFF。

桌面测试使用私有 Unix 套接字，另有真实 Niri 的 EGL 直呈、缩放与激活测试。普通界面默认使用
`wl_shm` 物理像素位图，`MINE_GPU_UI=1` 可启用独立 EGL/OpenGL 的通用 AppKit GPU 后端；
矩形、路径、裁剪、图片、字形、组透明度和线性/径向渐变已接入。渐变在 GPU 上采样并混色，
支持多色标、重复色标、透明度、变换与路径裁剪；普通渐变使用快速程序，精确硬边界程序按需
编译。当前渐变要求 `GL_ARB_gpu_shader_fp64` 和 `GL_ARB_gpu_shader5`，缺少扩展或遇到尚未
支持的 GPU 阴影等效果时整帧重画到 CPU，避免遗漏内容。适用的 OpenGL 视图使用独立 GPU
子表面。Metal/Vulkan API、完整排版、
后台网络会话与按需剪贴板内容提供仍待实现。系统剪贴板已验证 ext-data-control-v1 文本与文件 URL 互通。

原版 VLC 随包 FFmpeg `Lavc62.28.102` 默认六线程对用户 720×1280、24 fps H.264 的
49 帧原始 I420 与独立 FFmpeg 参考 0–48 帧逐字节相同，见
`work/vlc-ui/h264-default-fixed-frames.json`。六线程原先会因 Mine 条件变量的隐藏取消轮询
超时丢通知而卡住；通知计数修复及 `condition_notification` 确定性回归处理了该窗口。
屏幕的十张连续捕获匹配 201→339 帧、源时间线约 23.97 fps；这与原始帧逐字节比较及实际
显示提交率是不同证据。对齐的 2:1 位图快路径随后将协议提交从 157 次/15.4956 秒提高到
396 次/15.3607 秒，相邻间隔计算的提交率为 10.07→25.71 fps，中位间隔 89.17→37.54 ms、
P95 139.81→58.95 ms；包含窗口重绘，不能视为每个源帧都无抖动呈现。证据在
`work/vlc-ui/pv01-event-fixed-frame-match.json` 和 `pv01-presentation-{before,fast2}.json`。

`nextEventMatchingMask:` 在没有 NSEvent 而持续执行 callback 时也逐轮释放临时对象，
并显式处理 Wayland buffer-release，避免仅两帧提交后停住。`appkit_event_pump` 的旧运行时
负例在第二次 callback 失败，当前实现通过 40 个 token 的逐轮析构与两次返回事件生命周期
检查。安装 SDK 回归随后发现退出后的显示读取竞态，新增 stop guard 正在最终构建验证。

AUHAL 的原声轨约 15.018 秒，私有 Pulse 捕获与对齐参考在 5–6 秒测量区间的相关为
0.999774，完整录音的增益与误差另记于 `work/vlc-ui/vlc-auhal-correlation.json`，不宣称
音频逐样本相等。原版 GUI 加默认物理 Speaker 的完整 MP4 已正常退出 0，AV 同步和
seek/pause/stop 仍须独立验收。一般 NSSound 播放、通用 AudioUnit 插件和压缩 AudioToolbox
解码并未因这条路径而实现。

这些入口复用既有 Foundation、objc4、OpenLibm 和 Linux 音频/显示服务；另补的 CFBundle
主 bundle/标识/版本、CFArray 回调、CGMainDisplayID、NSFileTypeForHFSTypeCode、IOKit 电源
断言及 Mach semaphore 均为明确的按需子集。OpenLibm 只扩充同一锁定版本的原开源源码编译
单元，Darwin sockets/glob 继续由 Mine 转换 ABI。电源断言接到真实 ScreenSaver/login1
D-Bus 服务，unsupported 请求报错。没有把提取物中的 Apple 库、驱动或资源写入 Mine；
来源审计在 `work/vlc-ui/media-source-provenance.json`，许可见 `THIRD_PARTY_NOTICES.md`。

Foundation 将 `___CFConstantStringClassReference` 与 NSConstantString 类导出为同一个地址；CoreFoundation 的 Mach-O 导出表从 Foundation 单独再导出这个符号。仅链接 CoreFoundation 框架的 Clang 客户端可使用 `<CoreFoundation/CFString.h>` 的 CFSTR，交替调用 CF 和 NSString 接口。测试覆盖 ASCII、UTF-16 代理对、嵌入 NUL 和引用计数。CoreFoundation.framework/Versions/A 现提供独立编写的 MIT RunLoop 子集。CFRunLoopGetCurrent 与 NSRunLoop 的 getCFRunLoop 返回同一线程的同一循环。版本 0 手动事件源、观察者、按 mode 等待、跨线程唤醒与嵌套停止共用 Foundation 的调度器。CFRunLoopSourceSignal 仅标记待处理事件；CFRunLoopWakeUp 唤醒已有的 eventfd。注册、注销、回调和 context 释放在调度锁外通知客户端。CF 入口仅提供默认分配器、UTF-8 模式名及所需的对象引用计数。Mach 端口源、CF 定时器 API、通用 CF 类型系统及完整的 CF/ObjC 桥接仍待实现。新框架的源码、SDK 声明和测试由 Mine 独立编写，构建不读取暂存的 Apple CF 源码或镜像提取物。

按 README 准备锁定工具链和源码，使用 `cmake --build build -j 3` 与 `ctest --test-dir build --output-on-failure` 运行回归。`python3 tools/verify_isolated.py --output artifacts/isolated-cocoa-dialogs-streams` 在独立的无网络环境重建、安装并用安装后的 SDK 重编框架客户端。`test-results.json` 记录各用例的输出和退出状态，`evidence.json` 记录命令与输入哈希。

[Rosemary 逐项盘点](rosemary-feature-map.md)给出参考版本和主要余项。


VLC 所需接口的当前范围与实际阻塞见 [VLC 状态记录](vlc-status.md)。新增的 `text_layout`、
`outline`、`pasteboard`、`desktop_services`、`secure_shadow`、`status_item` 和 `toolbar`
Mach-O 客户端分别覆盖排版、树形列表、剪贴板、进程身份、密码编辑/阴影、桌面状态项和工具栏。
状态项的私有 D-Bus 验证入口为 `tests/integration/status_item.py`，会检查真实图标与菜单导出，
并通过 DBusMenu 点击把动作送回 guest 主线程。工具栏测试检查窗口内容尺寸、显隐、
代理项、选择、禁用校验和鼠标动作；自定义调色板、工具栏溢出菜单和配置持久化仍待实现。

`view_animation` 进一步覆盖 NSAnimation/NSViewAnimation 与旧动画对象的尺寸、淡入淡出、
进度和完成/停止回调。它与 NSAnimationContext 共用定时调度入口，复用 NSRunLoop 与现有绘制。
线程式非阻塞动画仍不支持，曲线尚未做原生逐帧验收。`calendar_allocator` 验证 ICU 日历
的闰年/跨时区序号、CoreFoundation 定向转发和实际系统分配器；自定义 CF 分配器未实现。
`foundation_services` 覆盖十六进制扫描、真实断言异常、字面量脚本命令上下文和 OSA 未实现错误。

NSWorkspace 的 `workspace` 和 `tests/integration/workspace.py` 覆盖文件系统元数据、已有
应用发现、宿主图标与私有 D-Bus 桌面服务。应用和前台状态限 Mine 管理的进程；挂载和
进程变更为轮询通知，图标主题同步、睡眠抑制及一般 LaunchServices 注册仍待实现。
