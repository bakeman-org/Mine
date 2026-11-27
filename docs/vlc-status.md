# 原版 macOS VLC 的运行状态

Mine是通用macOS ABI/框架兼容层，VLC、剪映、FCP是验收输入，单应用通过不代表平台完整。
原应用二进制未修改。

## 2026-11-27 ARM64 图形播放复验

空 HOME 启动时，VLC 3.0.24 会在初始化播放列表后打开专辑封面及元数据联网确认框。
2× KWin 截图显示了该对话框，主线程采样显示它等待事件。关闭 ARM64 直连和 AppKit
GPU UI 时仍有同样的等待。在两个独立的空 HOME 会话中，实际点击「No, Thanks」后，
原版 ARM64 VLC 均播完了 361 帧 H.264 短片并以 0 退出。测试关闭了音频。[VLC 首次运行逻辑](https://github.com/videolan/vlc/blob/3.0.24/modules/gui/macosx/VLCMainWindow.m#L232-L239)

Intel Iris Xe 通过 VAAPI 解码并呈现 362 次 CGL GPU 绘制。RTX 2050 使用 Vulkan
Video 解码，呈现 356 次 CGL GPU 绘制。2× Wayland 下两卡的 drawable 都为
1440×952。视频 CPU 映射、下载、上传、窗口回读及回退计数均为 0。截图中的视频和
播放时间持续前进，五张有效截图与 FFmpeg 参考帧的亮度相关系数均大于 0.996，且匹配到
递增的帧序号。NVIDIA 在出首帧前还捕获到一张黑色视频区域，并录到 6 条迟帧警告。

可用 `tests/integration/vlc_wayland.py` 对本地原包和 H.264 样本重跑。脚本创建
私有 KWin 和临时 HOME，在临时配置中设置 VLC 的首次运行标记并关闭联网元数据，
用 FFprobe 参考计数检验解码帧数，同时检查 2× 直接呈现和资源回收。证据位于
`work/vlc-gui-diagnosis/`。

## 2026-11-14 第四批整合

本批93份通用源码/SDK/定向检查已进入最终 Native、x86/ARM runtime、Swift、SwiftUI、
CoreData 统一构建，23:06:50 UTC exit0。证据索引为
`work/compat-progress-20261114-4/CHECKPOINT.json`，总目标仍在执行。

VLC 原包新增实际音量/播放列表/全屏操作，连同暂停、拖动、键盘、基本/扩展设置、
步进器0→1、Audio/Video、文件面板和正常退出均未出现NSException，最终exit0。
30次鼠标事件进程内排队中位数0.0935ms、最大0.127ms；不是物理输入到显示延迟。
NVIDIA解码878帧、GPU绘制526，媒体CPU映射/下载/上传0、视频回退0、退出live_frames0，
父子TracerPid均0。新补的NSWindow事件读取/发布/丢弃接口共享应用事件队列，
单参读取采用真实tracking runloop，并保持返回事件与临时对象的寿命。

旧保存配置把全屏控制浮层记为942×1145；兼容层遗漏WindowTemplate内容尺寸限制，
恢复窗口也未执行min/max或resize delegate。现按归档在恢复前设置尺寸界限，
先限幅再调用真实NSSize结构委托，固定窗口从字符串恢复时保留尺寸；同一旧配置下
HUD已为942×150，未删除或改写原seed。应用presentation/key-window假说已由对照
实验排除，没有合入那项猜测性NSApplication更改。此结果不代表所有Wayland绝对
窗口位置及所有全屏交互已与原生等价。

布局求解按真正独立的约束分量拆开，保留每档优先级的总误差界限。两份真实大模型
线程CPU中位数150.94→19.46ms、190.06→19.73ms；原包扩展设置布局404.786→55.294ms，
本轮较早私有对照的事件到提交476.36→137.98ms。后者是应用内部时序，不是端到端
显示测量。必需约束冲突恢复只检查必需行；基础生成行自身冲突时，也按完整方程恢复，
不会保留半条等式或丢掉所有可选优先级。原FCP的16/37点硬冲突有精确数学证书。
冷启动字体级联仍有耗时，字体/ARM范围缓存性能候选未合入。

最终ARM VLC经真实动态翻译在2×输出播放、暂停/恢复、正常退出：暂停两图0差异，
恢复改变2,319,604像素；NVIDIA解码218帧，媒体CPU传输0、退出live_frames0。
尾部仍记录2次快速路径回退；AUHAL已打开，本轮未独立验收PCM或音画同步。
ARM布局、事件追踪与窗口恢复分别在JIT/解释器验证，含NSSize16字节参数与返回；
新增ARM security工具沿真正的popen→host shell→normalizer→ARM utility路径工作。
未读取或复用Stela实现，也没有本批ARM整体或macOS原生等速结论。

安全框架新增真实SecureTransport TLS1.2、客户端证书/PKCS12、宿主系统CA根与限制、
独立临时加密keychain、SecretService标签/CLI路由。x86 SSLCipherSuite恢复真实32位，
ARM保持16位；独立ABI检查避免仅用共同错误头文件互相验证。原Qt securetransport插件
在严格系统CA和域名校验下实际HTTPS200；错误CA/域名仍失败。真实隔离SecretService
读写与标签/CLI通过，系统服务未提供时仍返回-25291，需要授权时仍返回-25308。
这些结果不包括TLS1.3/全部SSL选项、所有登录/云/AI业务或host shell字面绝对工具路径。

剪映两卡私有原包编辑完成中文、撤销/重做、字号/颜色、片段移动、预览及下载滤镜；
第二次统一构建的Intel短编辑也实际保存。各阶段产物身份单独记录，未把它们混称
为最终第四版全功能验收。最终第四版另作一场NVIDIA短编辑，字号26→28真实保存，
视频解码与图形均使用RTX2050；47条UI提交与94次核验GPU绘制，UI上传/回读0，
未见GPU错误/回退。此场未请求CPU基址，完成后由测试SIGTERM停止，不代表正常退出
及全部编辑流程通过。抽帧CPU读已定位为原app主动请求getVideoFrames字节输出，
同场Metal纹理请求成功；保留其真实内存合同，不能把全部编辑路径称作零回读。
前批452帧GPU输入导出成片及独立解码仍保留，本批没有为此重复整场导出。

Metal补齐实际调用的设备位置、传输/peer/族查询；Intel集成设备报告builtIn，未有
可信物理位置的NVIDIA报告unspecified，不把PCI总线号当物理插槽。最终x86与ARM JIT
各73项独立ABI/双卡枚举/对象身份检查通过。完整Metal family未承诺，带宽及可移除
元数据仍有限，不能据此宣称Metal到Vulkan全功能等价。

FCP最终原包首启7.756秒仍报不可变播放器信息字典的ZoomFactor异常；未改原包/Factory
或在两次启动间改profile。同一自然生成状态的重启出现真实What's New，实际Return
越过Continue和Metal location缺口，39.237秒后因PEApplication缺helpMenu退出。
编辑器尚未进入，欢迎页排版也有差距；Swift/SwiftUI/CoreData构建不代表完整ABI覆盖。
后续helpMenu工作与本次93源检查点分别保存，总目标未完成。

已按用户要求清理缓存并无损压缩269份历史日志，清理时释放6.38GiB，核对2866个
保护文件未变；此后源码改动均属本轮开发。保留原应用、安装包、素材和当前构建。

## 2026-11-14 第三批整合

最终 Native、x86/ARM runtime、Swift/SwiftUI/CoreData 全量构建成功。当前结果以
`work/compat-progress-20261114-3/` 的最终构建、原包记录与 CHECKPOINT 为准；目标仍在执行。

VLC 原包完成暂停、拖动、键盘、设置、步进器、文件面板及正常退出；无异常，父子
TracerPid 均0。18个输入事件的进程内排队中位数0.077ms、最大1.193ms，不能当作
端到端延迟。NVIDIA媒体解码696帧，CPU映射/下载/上传均0，最终视频回退0、live_frames0。
CGL恢复保留每帧fence和原GL blit，336次恢复只创建2组EGLImage/纹理/FBO、命中334次，
结束缓存live0。NVIDIA每次导出可能产生不同DMA-BUF inode，因此缓存使用内部确认且
强持有的target分配身份和完整布局；没有把未知外部buffer按指针猜作同一分配。

最终 ARM VLC 经真实ARM翻译路径在2×输出播放、暂停/恢复和Cmd-Q退出。暂停两张图
差异0像素，恢复改变2,287,982像素；320帧NVIDIA解码，媒体CPU传输0、最终live_frames0。
尾部仍有1次视频快速路径回退，不能称全程无回退。CGL恢复362次中命中360、创建2组。
音频输出已打开，本轮没有独立PCM或音画同步结论。

剪映在最终统一构建中实际导出中文目录MOV：452帧1080×1920 H.264与650帧44.1kHz
双声道AAC，独立完整解码通过并检查实际画面。NVENC GPU-input452、CPU-input0、
uploads0；编辑器、导出和目录粘贴流程未见异常。检查后由测试停止进程，不等于
所有退出、编辑、登录、云端及AI功能已验收。文件面板初次字形上传等路径仍须区分。

通用补齐包括真实NSOperation/Queue QoS与运行中提升/恢复、触控板滚动越界阻尼/回弹、
分隔栏位置的跨进程保存与拖动写盘合并；安全CALayer原生编码proxy、菜单与富文本修复；
KVC/KVO复用Invocation ABI支持结构参数和返回，保留标量快路及nonvoid setter返回。
同一匿名24字节结构在x86和ARM的调用、KVO和异常恢复均已验证，没有FCP类型/键名特判。
ARM显式pthread创建QoS/policy在用户入口前应用，错误线程被回收，默认创建避免额外
调度syscall；JIT/解释器共1174项定向检查及真实ARM子进程142项通过。

支持的图层子树使用真实GPU离屏缓存，内容失效复用同尺寸附件；最终Intel/NVIDIA
各165项像素/寿命检查通过。滤镜、mask、阴影、3D等仍有CPU回退，不能推导所有图形
均GPU栅格化。ARM内存缓存候选使旧热工作集回退，已全部撤回；原JIT/CPU内存路径
保持不变，没有本批ARM总体加速或macOS原生等速结论，也没有读取/复用Stela实现。

最终FCP原包运行9.853秒后仍因`NSUnknownKeyException: Unknown key ZoomFactor`退出。
真实调用向不可变播放器信息字典写入；现有字典KVC、可变工厂及深浅copy检查正确，
未放松不可变契约或添加应用分支。彩色11.2启动画面可读，编辑器仍不可用。Swift、
SwiftUI、CoreData构建成功不代表全部Apple ABI与功能完整。

## 2026-11-14 后续验证（系统 NVIDIA 620.70.06）

内核与用户态 NVIDIA 驱动现均为 620.70.06，原版程序已使用系统 EGL/Vulkan 库重新运行。
旧私有 615 库及安装包缓存已移除，另清理 13,981 个旧编译对象、约 1.01 GiB；原应用、
素材及当前构建保留。本批私有增量已进入完整统一构建，Native最后增量重编也成功；
NSSound/guest target三项CTest、九个公共/真实ARM子进程/两卡Metal检查及NVIDIA图层
像素检查通过。最终身份与验收以`work/compat-progress-20261114-2/CHECKPOINT.json`为准。

原 VLC 的扩展设置实际暴露并修复了三处通用接口缺口：`sendActionOn:`、`NSWindow.center`
及 `takeStringValueFrom:`。NSCell/NSControl 现在配置真实按下、松开、拖动及周期动作，
按钮每次手势只改变一次状态，程序主动调用 performClick 仍有效；六种值传递动作均走
实际 setter。暂停按钮、拖动、空格、基本/全部设置、步进器 0→1、Audio/Video 分类、
打开文件及 Cmd-Q 的原包检查 exit0、无 NSException。私有 control_input/window_state
在 SUD 与 ptrace 下均通过；实际 VLC 的父/子 TracerPid 均0、Native陷入和外部 SIGSYS 均0。
输入队列计时仅代表进程内排队，不是端到端输入显示延迟。证据：
`work/control-action-mask-20261114/REPORT.json`。

原 ARM VLC 在系统 620 驱动的 2× Wayland 输出完成播放、AUHAL输出打开、暂停/恢复及正常退出；
最终实际 RTX2050 Vulkan Video 解码188帧，CPU上传/映射/下载均0、退出后 live_frames0。
尾部记录有1次 fallback_draw，不能概括成所有绘制均无回退。CommonCrypto、多字节转换、
locale 与 posix_spawn 使用现有共享实现及 typed bridge；原 libarchive 插件在 JIT/解释器下
完整加载和卸载，原 VLC 模块列表显示两项 archive 功能。另新增同PID的 ARM Mach-O
子进程入口，验证了父子/孙进程、argv/env、文件动作、信号、状态及26.0配置；直接
fork/vfork/execve 入口不在此新增范围。没有读取或复用 Stela 实现。证据：
`work/arm64-multibyte-current/REPORT.json`、`work/arm64-cursor-current/REPORT.json`、
`work/arm64-child-spawn-current/REPORT.json` 及
`work/compat-progress-20261114-2/arm64-hidpi-final-integrated/`。

原剪映使用 canonical 与系统 NVIDIA620 完成设置/性能/编辑页、编辑器及实际导出。
新 MOV 含452帧H.264及650帧AAC，独立完整解码成功；NVENC GPU-input452、CPU-input0、
uploads0、显式IOSurface CPU读回0。本次路径没有重现旧记录的逐帧CPU读回，仍不能推导
所有项目/效果/格式均零拷贝。UI读回全0；两个原生文件面板各有3221字节累计上传，
不能把重复累计记录相加。通用文本复制/剪切/粘贴及自定义图像光标已实现，原剪映在
私有增量下把中文目录通过 Cmd-V 传入真实文件面板，并在该目录再次完成GPU输入导出。
同光标跨1×/2×、热点和隐藏/恢复有实际Wayland协议验证。登录、发布及全部云/AI功能
尚未认证。证据：`work/jianying-system620-20261114/REPORT.json`。

图层栅格化加入独立 rasterizationScale、shouldRasterize、静态位图及纹理复用，覆盖
子图层失效、绘制回调中失效、组合透明度、阴影、归档及最近邻图像采样的像素检查。
首次栅格生成仍使用CPU位图；GPU重复组合不再上传/读回，不是原生GPU栅格缓存。
动态过滤器/动画等会重新采样；全部图层组合尚未建立原生等价结论。已完成叶Metal命令
重复等待不再重复进入驱动，复合命令仍检查子命令，保留超时和错误语义。两卡实际
生命周期及像素对照通过。证据：`work/layer-rasterization-20261114/REPORT.json`、
`work/metal-completion-20261114/REPORT.json`。

ARM寄存器驻留算术的100M次固定循环，7组交替样本中位数由100.039ms降至79.143ms，
仅此循环耗时减少20.9%。Intel解码/VPP就绪复用把361解码帧和12转换帧的同步746次
降到373次，像素MD5保持。没有应用总体或原生macOS等速结论。FCP已越过原nib颜色、
真实Predicate格式、KVC数组代理与图层缩放接口，仍以最终原包报告的缺口为准，尚未
完成编辑工作流。新增的文件引用图片与文字图层首选尺寸已让原FCP越过旧timelineView
断言；最新仍为启动画面，缺口包括富文本属性修复、nib图层标志、secure coding及操作
队列QoS。Swift/SwiftUI/CoreData构建成功也不代表所有API或Apple ABI已完整。

## 2026-11-14 增量

本轮统一构建包含 Native、x86_64/ARM64 guest 与当前配置的 Swift、SwiftUI、CoreData
产物。REA 的 keyed-archive 图确认原 VLC 两个 slider cell 的 `NSCellFlags` 带有
action-on-drag 位；此前 NSNib 漏解该位，连续动作未恢复。现已修复通用 cell 解档，
原包实际拖动后画面与时间码从约 2 秒跳到 8 秒；暂停/恢复、偏好设置、打开文件和菜单
退出通过，无 NSException。实测 TracerPid=0、native_traps/external_sigsys=0，视频
CPU 上传/映射/下载与回退计数均0。10个鼠标按下/抬起事件的进程内排队中位数0.074ms、
最大0.088ms；这不是物理输入到显示的端到端延迟。NSSound当前运行时20项行为检查通过。

通用 GPU UI DMA-BUF 导入缓存保留逐帧 fence，以实际分配身份和完整布局匹配，有界
16项/64MiB。两卡各306帧、12672像素对照与资源回收通过，导入次数306降至40。
Intel桥调用小基准中位数耗时下降约30%；NVIDIA计时波动大，未建立降延迟结论。
CAMetalLayer的事务呈现接入真正的最外层提交、flush和隐式主runloop，保留drawable/
IOSurface/producer寿命；两卡各52项检查、8次GPU提交、0CPU回读/生产端等待/校验错误，
资源回收通过。原剪映本轮Intel实际进入编辑器和导出对话框，308个记录的UI帧无像素
上传/回读或GPU回退，缓存实际复用155次。设置页、实际导出及全部云/AI/素材功能未
认证；网络同时有成功响应、HTTP403及业务错误2007，不能称全部联网功能通过。

ARM热循环新增宿主寄存器驻留并在正常退出/内存回退时写回。固定整数循环5组交替
测量中位数130.751ms降至110.322ms（耗时减少15.6%），不能外推为应用总体提升。
官方ARM VLC已在2x Wayland输出显示视频/控制条，RTX2050 Vulkan Video解码、CGL
直接呈现且记录中的CPU像素传输/回读均0；起始迟帧仍存在。未读取或复用Stela实现。

FCP路径补齐view/layer转换、区域tooltip、字符串边界与真实异常栈；修复NSCell返回值
在“保存→清空→恢复”时提前释放，并补NSMenu状态列的实际布局、绘制、复制和编码。
完整编辑流程及全部SwiftUI/CoreData语义仍未完成。后续FCP启动记录以
`work/fcp-current-20261114/REPORT.txt`为准。本轮证据索引在
`work/current-compat-20261114/`、`work/arm64-next-20261114/`、
`work/jianying-gpu-current/`和`work/metal-transaction-current/`。

## 2026-11-13 验证

VLC 已用默认视频输出重新播放 `pv-01-7a346db0.mp4`。RTX 2050 硬解 361 帧，
CPU 像素映射、下载、上传和软件回退计数均为零。AppKit 与 CoreText 共用系统字体选择。
本机运行时使用从 macOS 26.6.2（25G83）镜像提取的 San Francisco、苹方和
Helvetica Neue 等原生字体。Mine 从选定运行时的 `System/Library/Fonts` 按需加载字体，
常规打包排除该本地目录。标题和菜单按字体测量值分配空间，窄文本按完整字符截断。
原版 VLC 播放时可见标题、菜单按钮和完整时间码。

原版剪映在 Iris Xe 和 RTX 2050 上通过时间线预览及硬件编码导出。两份 MOV 都有
452 帧 H.264（1080×1920、30 fps）及 44.1 kHz AAC 立体声。播放阶段的预览和 Qt
图形路径没有 CPU 像素拷贝。原版导出代码每帧显式读回一次 BGRA。vImage 的
NV12 转换现已生成素材箱和时间线缩略图。CoreText 保留调用方设置的文字原点和变换，
时间线文件名的下伸笔画及时间码已完整显示。两块 GPU 均已验证原版剪映的中英混排
文字图层。图层由 OpenGL 和 Metal 共享同一设备上的 IOSurface，实测 CPU 像素传输为零。
两次带字幕导出均通过完整解码，原生字体复验确认原应用映射了运行时的 SF、苹方和
Hiragino 文件。

Final Cut Pro 11.2 已通过 AudioAnalysis、VAML、MXFExportSDK 和 HeliumSenso 的
首批加载。Swift Foundation 的 `AttributedString` 用真实 rope、Codable 和
`NSAttributedString` 桥接。Vision 动物识别通过公开接口运行开放模型并返回分类和
位置。Core Image 的仿射渲染已接通 HEVC NV12→IOSurface 两块 GPU。原版 Final Cut Pro
仍处于装载阶段，窗口与编辑流程尚待验收。

## 早期记录

`pv-01-7a346db0.mp4` 的黑屏已在原版 VLC 验证修复。QuartzCore 的
`CAOpenGLLayer` 现在把应用的绘制回调接到 AppKit 提供的 Wayland drawable。
RTX 2050 的 `caopengllayer` 实测 361 帧 H.264 硬解、357 次 GPU 绘制，
CPU 像素映射、下载、上传和窗口回读均为零。播放、暂停、拖动和窗口缩放通过，
运行时 `TracerPid=0`。HEVC Main 8-bit 4:2:0 测试片实测 216 帧 RTX 硬解，
支持 Intel VAAPI 和 NVIDIA Vulkan Video 的 AVAssetReader→CVMetalTextureCache
路径，两条路径分别验证 72 帧及零 CPU 像素传输。

当前整合记录：`work/goal-gpu-audio-20261111/CURRENT.json`。Native、Guest和全部已配置
Swift目标正常构建退出0，最终产物与源码分别固定在`normal-runtime-manifest.json`和
`normal-source-manifest.json`；`normal-prefix`是完整冻结副本，桌面旧选用环境未改。
初次候选遗漏PDF helper导致nib图片失败，另一次检查脚本残留旧诊断开关断言，失败
均保留；补齐已构建的`mine-pdf-render`并修正工作目录脚本后，原版VLC完整测试片段
通过：361帧NVIDIA硬解、365次GPU直接绘制，真实画面与Pulse音频关联通过，观察到
CPU映射/下载/上传/回退均0，实际TracerPid0、external_sigsys0。使用默认GPU UI与默认
快速入口，未开启Native陷入归因器；原包哈希未变。证据：`VLC-NVIDIA-AV-3/result.json`。
NVIDIA旧CGL链路仍有驱动内部GPU复制，严格端到端零拷贝与全部VLC功能尚未完成。

本轮通用实现包括NSSound声道映射/静音/复制/暂停中重映射和NSBeep，真实Pulse路由
测试逐样本误差0；默认快速SUD边界、可选诊断计数与按主Mach-O最低版本选择ABI；
ImageIO GIF/PNG/JPEG读写；AVAssetExportSession真实remux、ImageGenerator抽帧，以及
单H264视频轨Writer/Input/Adaptor。Writer经公开Guest/VT分别完成Intel VAAPI、NVIDIA
NVENC的12帧MP4并独立解码。REA本地工具链重用于libvesdk窄函数，真实CMTime参数、
颜色附件和提交后立即释放像素帧的调用时序用于实现及生命周期验证。

Core Animation新增时间线/model-presentation/路径动画、3D变换、Gradient/Shape/Text/
Constraint/Scroll/Tiled及AppKit GPU接线；修复SwiftUI snapshot借用buffer的所有权。
Swift NSLog与StringProtocol.contains有真实格式/Unicode语义。Intel VAAPI dma-buf与
NVIDIA Vulkan Video均经公开VT/CVMetalTextureCache/Metal执行原剪映shader，CPU
映射/下载0；AIR/MSL库缓存与通用AIR转换/floor/clamp已整合。范围见
`docs/video-metal-sharing.md`。这仍不是原剪映/FCP工作流或完整SwiftUI/CoreData验收。
后继音频混合、Foundation C map/Undo/结构体调用和Metal2.0补丁仍在work私有阶段。

此前正常源码增量（2026-11-10，尚未选为用户启动环境）：
`work/editor-security-audio-integration-20261110/CHECKPOINT.json`记录80条实现/
配方/许可证路径，Guest/Swift与Native正常构建均0。复用真实MbedTLS源编Security，
补CF malloc/zone分配器、Swift Data/ObjC桥/错误/typed SDK，以及真实开放模型的
SoundAnalysis流式推理。当前图Data两ordinal各62、Security59/证书58/allocator133
及默认资源分类短客户端均0；替代模型尚不等同Apple Version1标签/校准/准确率。
此前System目录/syscall、URL与Combine已正常构建，Apple Combine ABI仍待原版验证。

当时Native `1e4a8168`与已有限验证的SUD候选逐字节一致，身份/锁快速入口默认关闭。
opt-in的30万次身份查询额外Native SIGSYS为0；残余陷入、整体性能及当前候选的
原版音视频/GUI验收仍未完成。原版VLC --version两请求后端均0，用户脚本/选用版本
未切换。原剪映已推进到72images的热状态通知，FCP到68images的Swift CoreMedia，
均未init/main/UI。后续Data-owner/UUID私有源码已交付，尚未计入本正常图。

AIR新增通用运算后，原50份metallib的compute编译记录由1增至12（10个不同kernel）。
原kernel00/19/20在Intel Xe与RTX2050实际执行并通过输出/边界对照；当前是独立
Vulkan执行器与显式staging，公开Metal计算链、编辑器预览和端到端零拷贝仍未打通。
详见`work/air-intrinsics-integration-20261110/CHECKPOINT.json`。

此前共享源码增量（2026-11-10，尚未选为用户启动环境）：
`work/editor-normal-closure-integration-20261110/CHECKPOINT.json`记录72条实际源码/
配方/许可证变更，正常Guest/Native/Swift各层构建通过，Native a1672125、Core b4188e64。
包含官方未修改SQLite3.49.1的正常下载/校验/构建，真实CoreData磁盘/关系/事务，
CF通知跨进程IPC、TIS/CFSet回调描述/CoreText数据/共享CFNull，AVFAudio真实PCM
对象与AVFoundation重导出，及复用现有MIT CommonCrypto/OpenSSL EVP实现。
NSSound四个实错已修：分数AIFF拒绝、CAF时长截断、AIFF显式Center当MONO、
COMM声明帧数外的SSND数据多发布；保持旧40-byte PCM ABI，另加24-byte timing查询。

本正常图36次有限CPU客户端（显式请求ptrace/SUD）、独立SQLite进程锁/事务/异常退出
与WAL完整性、真实CF双进程回调均通过。NSSound对象时长/拷贝/安全归档、AIFF样本/
布局/WAVE及真实六声道分数率Pulse播放/暂停/seek/stop/完成/weak析构均通过；默认
sink/source不变，专用测试资源已回收。两卡RGBA8/BGRA8四次真实基础Metal绘制验证0、
最终资源0；这是离屏基础绘制，未证明原编辑器shader/Wayland界面。原版VLC3.0.24
--version两后端0，二进制hash未改。当前正常公共图的原剪映71images停__opendir2$INODE64，
FCP67images停SoundAnalysis，两者尚未init/main/UI。用户脚本仍选原cc9/d80版本，未提升本候选。
CoreData自有SQLite schema尚不兼容Apple既有私有库与迁移；完整VLC功能/物理交互、
NSSound原生活跃时序、完整SwiftUI/Swift桥/编辑器GPU导出、Native SIGSYS成本和完整
零拷贝仍在目标内。System目录/syscall及Combine已有独立真实私有交付待下批接入。

本地两份播放脚本已选择
`work/vlc-ui/installed-vlc-layer-menu-keyboard-coregraphics-swift-sud-gpu-20261110`，
Native仍为 `cc9c6eda`，增量记录在 `work/status-layer-release-private/CHECKPOINT.json`
（`d80df8df`）。基础版本仍为 `work/keyboard-swift-release-private/CHECKPOINT.json`，
冻结 `0e4e5cf9`：1410源码、65核心叶、28942安装文件和74符号链接。
包含真实TIS键盘源、Swift CGFloat/Foundation重导出和字体元数据。
正常构建/安装、两后端各36 CTest/421 loader、安装后CPU/声音、两卡硬解/Metal/MPS/
原版VLC及22项GUI边界已通过；各原视频解码/导出361，CPU视频传输与最终资源均0。
通用CLI在应用运行前探测SUD能力，不支持时选择ptrace；显式覆盖保持可用。
这次唯一运行时二进制变化是菜单助手 `1da15ea5`，另附对应源码/许可证。通过可选系统
LayerShellQt实现逻辑坐标定位、边缘约束、外部点击关闭和正常子菜单跟踪。
1×/2×定向夹具通过；最终助手在Intel真实播放、2×可见非激活托盘面板上，图标/文件名/
按钮/时间正常，恢复→暂停→恢复及菜单退出0通过。面板锚点1264,64时菜单约束到1189,64，
保持在1440宽输出内。软件llvmpipe视频CGL初始化失败，dummy视频时自定义行空白，负证
保留，不能宣称软件路径一致。全部VLC功能、物理输入延迟与端到端零拷贝仍未完成。

按用户建议已完成编辑器整体依赖盘点：剪映206、FCP147个x86_64镜像，并覆盖资源、
独立进程入口和动态查找候选。依赖审计结果见本节。
已区分当前选用、源码已写、私有已构建/有限语义验证，优先从源码集成既有实现。
共享Swift Foundation桥接、剪映Qt/Cocoa接口、FCP SwiftUI/Combine/CoreData及媒体/Metal
实际工作流分别推进。静态导入不证明执行顺序；两款原版仍未在Mine进入main/UI。
本次盘点没有执行原应用/GPU/VM，没有改动原包或所选运行时。

盘点后已将CFRuntime、Swift几何和NSDateComponents的19个共享源码/锁文件接入正常
构建，`mine_swift_foundation`成功，SwiftCore仍为b4188e64。当前正常runtime两后端各
通过CFRuntime36、日期组件29、CGPath36检查，以及原有AppKit路径/字体和Foundation
Swift双ordinal回归；Foundation单import几何、Swift CGPath自动所有权/真实weak析构和
原版VLC `--version`亦通过。FCP标量ABI另用明确的自有EdgeInsets有限夹具，正常SwiftUI
仍缺。证据见 `work/editor-common-source-integration-20261110/integration.json`。
CGPath扩展已有字体轮廓对象，复用AppKit曲线数学，支持修改/复制/变换/形状/圆弧/边界/
apply，真实接NSBezierPath画出CPU像素；不代表完整RenderBox/SwiftUI或GPU路径已完成。
这次未切换播放脚本、未启用Native性能候选，也未运行GPU/VM。

后继已把CoreData原MOM/模板/主与私有队列、NSString/String/UTF16范围桥、AX/文本输入/
跟踪接入正常源码。完整正常SwiftFoundation构建通过（修复AppKit真实dispatch构建依赖）；
同图20次两后端客户端全0，含4原MOM984、queue130、weak164/72析构、StringRange105。
复用更早输入用例后修正活动/drag/移除/几何契约，正常对象定向重编/链接后134检查×2过。
window跟踪索引在1024无区域子view下读取subviews次数0；没有据此宣称物理点击无延迟。
见 `work/editor-implementation-integration-20261110/delivery.json`。

另一个源码候选去掉Metal中闲置的第二个Vulkan设备，补真实GPU私有存储RGBA8/BGRA8渲染
目标。Native正常构建、Metal同正常配方定向重编/链接0；Intel/NVIDIA各两格式实际draw/
submit、像素、validation0与最终资源0均通过，显式readback只用于验真。Native aa6ec2fc/
Metal c4a6b751未选用；原VLC `--version`两后端通过，完整播放/输入/功能仍需验收。
见 `work/metal-single-device-private/delivery.json`。两份用户播放脚本仍使用原选用版本。

真实ObjectiveC+NaturalLanguage正常target、CoreData SQLite原模型关系/事务、CF分布式
通知桥已各有私有交付，待下一批正常源码集成，不能算当前选用已具备。最新私有TIS规范
data后原剪映71镜像下一为kCFTypeSetCallBacks；当前macOS直接读值与键盘事件producer
仍待验证。FCP最新原版仍65镜像/SoundAnalysis，两者均未进入Mine主界面。

后续NDR/scandir/首窗口前TIS组合已正常构建安装，1413源码、两后端36/421通过，
尚未切换播放脚本。当前源码另已补真实记录锁、BSD flock与fchown；两后端实际跨进程
竞争/阻塞唤醒/拥有者PID/关闭释放/64位偏移均通过。新增内部桥名与stdio锁重名的问题
已修复，保留原失败且stdio定向复验通过。按用户要求减少重复全套测试，继续补实际代码。

Final Cut Pro 正在并行打通。私有源码组合中的原版入口现已加载65个镜像，当前阻塞为
`SoundAnalysis.framework`；这个数量表示加载进展，不代表功能完成比例，也尚未切换到VLC
播放脚本。真实SQLite磁盘/WAL后，已接三项DNS配置API、明确许可证的真实
Swift5.0 ObjectiveC overlay，以及Swift6.0.3 Concurrency/Synchronization源码运行时。
异步任务、MainActor切换、20个Actor任务、定时恢复和取消均在FCP组合两后端实际通过；
clock_getres读取真实宿主时钟分辨率。后续又补真实Swift os日志/signpost、有限CloudKit
值/操作API、开源swift-system、AppleArchive文件/临时字节流及Swift5.0 CoreFoundation
`_CFObject`协议overlay。CloudKit服务不可用时明确报错，尚无云服务、完整归档编码或现代
完整Swift CF SDK。最新CF协议/哈希/相等/生命周期两后端各24检查通过；原版FCP两后端
均停在同一Dispatch依赖，主程序哈希未变。Darwin voucher/QoS继承仍缺，FCP未进入
initializers/main/UI。真实Darwin Swift Dispatch overlay现已接既有ObjC队列引擎，
两后端各17检查通过，原包10个强SwiftDispatch导入名均覆盖；最新加载证据见
`work/final-cut-swift-dispatch-private/delivery.json`。Mach收发/内存压力/proc/vnode五类
事件源仍缺，其中多类是FCP后续组件真实强依赖，继续保留在实现范围。
后续真实MLCompute device/dense descriptor/tensor data阶段两后端各39项CPU检查通过；
GPU工厂仅转接既有真实Metal对象，未执行GPU方法，图/算子/训练推理尚缺。当前已验收
MLCompute证据见 `work/final-cut-mlcompute-private/delivery.json`。后继复用真实CoreImage
位图/裁切/自定义filter注册，并最小修复当前CV的BGRA，保留NV12/懒DMA-BUF路径；两后端
各52图像+15 RGB标签、1839 BGRA/2319 NV12 CPU检查通过。最新加载证据见
`work/final-cut-coreimage-private/delivery.json`；CI全包46强导入仅覆盖13，RAW/内置filter/
GPU context/完整色彩管理仍缺，未执行硬件验证。
后继真实ICU NLTokenizer两后端各35检查通过，原入口推进到SoundAnalysis，证据见
`work/final-cut-nltokenizer-private/delivery.json`。这不代表完整NaturalLanguage；真实Swift
tokenizer overlay后继已因真实Foundation字符串/范围桥修复而编译/运行通过24×2，另有
真实正常ObjectiveC/NL target+CNL35×2交付，尚未接入Root正常构建。SoundAnalysis需要实际
音频分类与模型语义，不能用音量检测或固定分类替代。
OpenSwiftUI真实Graph/GraphValue/PropertyList等源码已有运行结果，但仅覆盖FCP371个
强SwiftUI导入名称中的有限部分。后继私有Environment/Preferences/Transaction两后端各41
检查通过，名称重叠20/371仅是名字证据；View/DynamicProperty/布局/托管/绘制仍缺。
Combine尚缺，现有CoreData InMemory也不能替代FCP的MOM/关系/SQLite/迁移能力。
所需公用dyld SDK/module与最低系统版本查询已合入源码，读取真实主Mach-O载入命令，
不拿OS profile代替程序minOS；当前源码定向编译通过，私有语义组合两后端共40检查通过。
本次源码接入未切换播放脚本或替换已选运行时。

这一轮通用源码另已接真实malloc_logger回调，复用Mine现有分配器；两后端各100检查/
823回调及既有allocation检查通过，覆盖递归抑制、线程隔离、释放前事件和errno保留。
未启用时跳过回调/TLS路径。补上x86_64真实kernel页几何变量，并让CoreFoundation正确
重导出已有Foundation的NSDefaultRunLoopMode，没有重复常量实现。剪映原入口已越过
这些缺口。后续私有组合又补了真实DER/CSSM证书接口，以及复用已有ICU的正则表达式、
UTF16捕获范围、枚举/替换；正则两后端各45检查通过，六路径源码已合入，两新单元按
当前SDK编译通过，播放脚本所选Foundation二进制未变。WithoutAnchoringBounds与opaque
lookbehind组合仍有ICU6067边界限制，未宣称完整/原生一致。后续私有SC实现两后端各31
检查通过，含真实namespace查询及代理变化CFRunLoop回调；1Hz快照约1秒通知延迟，仍需
后续事件驱动优化。原剪映已越过该绑定和复用的真实fchown；再补公开通知key并正确
重导出既有Gregorian标识，源码四路径已合入，私有两后端分别7/10检查通过，没有伪造
冷启动通知payload。后继NSDateComponents/ICU日历两后端各29检查通过，现已合入正常
源码并完成上述定向验收；该私有阶段原入口下一为
NSAccessibilitySelectedChildrenChangedNotification。AppKit候选仅
编译/链接通过，尚无语义验收；剪映尚未进
主界面，加载进展不等于原watcher已执行或编辑器GPU已验证。Task/thread异常端口仍无
实际路由，只明确返回不支持，不能算崩溃处理功能完成。
此前正常Native构建、CFRunLoop和MachVM定向检查通过；菜单增量仍使用相同cc9 Native。

另已写入仅供Mine自有Linux futex/gettid桥的快速调用入口，复用已有不可变跳板和信号
上下文投影。正常Native编译0，开关各24项语义检查通过；小型20万调用探针中Native
SIGSYS从20万降到0。真实dispatch/线程/RunLoop六程序在两模式下通过，另两项ptrace
对照通过；这些真实程序仅少量命中新入口，不能据此宣称VLC帧率/输入延迟或整体开销改善。
`MINE_NATIVE_BRIDGE_FAST`默认关闭，所选运行时未切换，见
`work/native-bridge-syscall-private/delivery.json`。

移机打包已按用户要求排除出当前目标，相关Ubuntu进程已停止，目录和日志保留。

NSSound支持原生按值/引用归档、现代/旧声音剪贴板，保留原始容器字节。安装版AAC、
播放中seek、状态/回调/生命周期、UID/实时换设备四项通过，seek后19200帧误差0。
实际原生对象归档在安装版互读通过：conditional nil、活delegate图、设备UID与copy。
当前换设备门槛每次取样后握手再进入下一状态。后续严格检查在旧选用版和MPS候选
均复现暂停换设备过早返回：独立Pulse观察测得真实迁移通知晚于旧成功返回3482μs。
当前平台桥等到真实目标设备后才返回，复用既有deadline/取消协议，两后端原严格检查
通过，未增加observer睡眠/重试或放宽阈值。旧无握手取样失败和产品竞态均分别保留。
copy保留delegate/device/volume/reference、按原生重置播放状态；writer使用
NSSoundPlaybackDeviceUID、不写全局注册名，旧Mine keys仍可回读。Foundation通用
修复支持非零UID指向$null表项，同时用typed NSString保留真实字面$null字符串。
未导入Apple实现/声音资产/字体。原生主动播放/回调时序、小数采样率与任意声道布局
仍未建立充分对照；最新8GiB+USB音频VM仍报CoreAudio输出端点0，
正确跳过activeSound、两WAV均0帧；已干净关闭，端点缺失原因未定，主动语义未验证。
新同8GiB只读驱动附着诊断满足内存门槛后启动，但payload后图形会话转为console，单次
ACPI关机请求未在900秒内完成，实际exit124/PID0。该失败独立保留，不作为新HAL结果
或activeSound成功；base、准备源码和payload未改，host未读取输出盘内容。


NSSliderCell恢复nib继承cell flags和vertical/tick字段，16组intrinsic厚度匹配原生。
原VLC Audio Effects在2×显示完整竖滑杆；真实Enable/preamp/Disable改变双声道采样
振幅并恢复，VLC零dB均衡器自带.25输入系数。音效切换仍有约一秒短暂静音，不能称
无缝；全部频带/压缩器/空间音效未验收，cell/knob/bar/alignment原生度量仍有差异。

NSAlert保持已有原生对照的按钮/footer度量；原VLC fresh提示1×/2×可读可点。安装版
SNI custom popup tracking/关闭移除竞态，以及VLC2×暂停恢复/前后项/菜单退出通过；
七项GUI均正常退出0。KWin迟到残留在确认无owned进程后独立清理、原结果未改写。
plain宿主opened/closed整合仍为私有；现代材质/强调色/字体/装饰和物理输入延迟未证实。

所选正常安装在Iris Xe和RTX2050均播放完原MP4，两次SUD actor退出0，实际Guest
TracerPid0且Native inode匹配。各361帧硬解/导出、726次plane导入，direct Draw分别
365/365；各有效累积周期CPU映射/下载/上传/回退均0，最终帧/待完成读取/unsafe/绑定
归零。每卡十张稀疏画面最低相关.9847448/.9847451；对齐音频13.6693秒/.9934973、
13.8133秒/.9940640。原app3048项和安装/observer输入未变，见
`work/cf-titlebar-pulse-canonical-private/media`。固定MIT私有VAAPI适配库未替换系统
驱动；其内部仍有361次GPU导出复制、host复制0，Intel内部复制未插桩。CPU传输0还
不能称端到端零拷贝、逐帧节奏、物理音画同步或零点击延迟。

用户重启后NVIDIA宿主Vulkan恢复，RecoveryAction=None、Vulkan1.4.351/vendor10de。
独立Metal子集Release12/12无跳过，原生Wayland Vulkan呈现120帧后退出0，Iris图形
回归也通过。通用切片/渐变数值修复已进入正常31项套件，原像素阈值未放宽；外部FBO
改为精确保留原始字节，覆盖合法厂商量化差异。普通线性渐变保留轻量路径，Iris冷UI
初始化实测约141ms，修复中间版本5.4秒退化；复杂严格渐变首次编译仍慢。最初GSP
超时根因尚未查明，恢复不等于证明根因修复。

所选正常安装现已包含RGBA/BGRA Metal与MetalKit呈现片段。每卡原生interop89项和
Guest实际呈现通过：前两帧经DMA-BUF/EGLImage显示、CPU图像传输0、producer wait0；
真实NSView椭圆蒙版触发一次393216字节晚读回，之后GPU再次显示通过。独立98304像素
截图保持原通道容差1；validation0、live六项归零、actor正常退出。外部fence失败状态
修复和CPU回退已入主干；五个自有MIT DSO正常构建安装、RUNPATH相对，LLVM/SPIRV/
Vulkan头文件来源、许可证与重建锁已记录。不能据此声称完整Metal、原编辑器GPU、
多GL context消费者或视频零拷贝。见`work/gpu-canonical-integration-private/CHECKPOINT.json`。

NV12硬件lease、稳定的无映射metadata与有限GLSL110/120 rectangle sampler转换
现已合入正常构建并选用；不支持/共享context仍有明确延迟CPU回退。共享context跨线程
重链接暴露过usage缓存负控，修正后两卡各15515项安装版严格检查通过，像素误差上限
未放宽，最终资源归零。18路径基础与2路径最小修正先独立核SHA再合入。

首正常SUD loader门槛发现既有worker abort与lazy join测试竞态，旧稳定Native也复现
loader_busy；测试夹具提前解析join后，新旧64次严格注释检查全过，再跑两套完整回归
通过。产品仍在loader忙时避免阻塞fatal诊断，原失败记录和全部注释断言均保留。

当前两次原视频Native trap分别378432/411296，external SIGSYS0；不代表CPU/FPS/
延迟改善百分比。真实不抢焦点layer-shell托盘夹具下，两后端2×各11个主窗边界观察、
暂停恢复和菜单退出均0，Root已看完整截图；通用后台窗口定位、popup全局位置和全部
托盘/外观语义仍未补全。旧后台grow失败证据未改写。

独立NVIDIA opaque解码片已把8帧直接写入外配单NV12 CUarray，首两plane与独立软件
参考逐字节相同，MapVideoFrame0、显式GPU复制0、10master创建/销毁归零。两次CPU
下载仅用于oracle。该片尚未接入EGL/显示或产品，仍不能称端到端零拷贝。
见`work/nvdec-opaque-decode-private`。

永久BLOCK仍使普通Native syscall经SIGSYS/thunk，Native税未消除。先前同Native
证明主队列eventfd在回调前消费可保留并发/嵌套wake，原视频trap5659381→381942；
回调后消费会丢wake。这是调用次数，不是CPU/帧率/延迟改善百分比。RunLoop修复已
选用，其余Native成本与全面性能验收仍未完成。见
`work/sud-fs-gpu-canonical-private/CHECKPOINT.json`与`docs/syscall-dispatch.md`。

原剪映5.5.0在原生VM可进首页/编辑器、导入PV.MP4并显示时间线/波形，但Metal设备0、
NullRenderer导致预览黑屏；退出137原因未知。Mine所选产品版尚未打通编辑器；私有分支已越过CF日期、UTI、标题栏、真实环境代理快照和字体字重加载，后继真实RTF/HTML文档接口已冻结（154项×两后端）；在只补normal缺失真依赖的私有组合中，下一缺`NSColorSpace`，仍未进入UI或调用MPS。当前后端
MPS后继已用真实有限数学提供18个必需强imports：激活/池化/Pad、卷积、仅标量转置和
bilinear/Lanczos缩放。每卡新增CNN66项、private/external缩放各179项通过，固定
数值阈值、异步/失败/资源门槛保留；旧七ops82/15项为独立证据。多通道转置、packed
同command多public缩放目标、原生像素与完整MPS仍未完成。见
`work/mps-cnn-convolution-private/delivery.json`。Root独立校验30247冻结叶后，仅合入
30代码路径的正常构建、两后端CTEST36/loader421和安装已通过，两卡实际MPS/Metal/
原VLC视频及2x界面检查通过，初次d1b63790因音频设备迁移ACK在新旧版均失败而暂缓。
当前6bd1f08c正常选用版已包含真实流迁移完成修复，两后端原严格门槛通过；每卡
MPS七算子82/CNN66/两种scale各179/native-state15项亦通过。

99镜像strong-import审计区分弱引用，共462个CF名、缺346声明导出，其中59个metadata/
数据/类条目；这是闭包缺口，不是346个已执行的启动失败。私有真实NSDateFormatter/
ICU层每后端468项通过，复用共享UTI的47项/800并发查询通过；标题栏附件四种后端/
缩放组合各57项CPU检查通过。后继代理设置和字体字重已通过正常源码/安装验收并选用；不是完整系统网络配置或字体原生一致性。
Root审查发现左右标题栏附件hidden仍占位/绘制，同一24项探针旧版8项失败、修后四组
全过，原57项也全过；CF/UTI/titlebar/Pulse共41路径和正常链接搜索路径修复已合入，
当前所选安装验收已通过。
原生日期42个key/locale的值/类型相符，两处默认格式差异保留；完整原生几何和原编辑器
UI/shader/GPU仍未验收。旧NULL/忽略key的shim及平行Base均已剔除。

提供的FCP11.2镜像含未加密x86_64入口、要求macOS15.6；私有可选15.6目标保持13/14
默认。原生UTI/Quartz/PDF参考程序现均实际exit0，结果冻结于
`work/reference-vm/public-oracles-cold-20261109`；严格UTI因nil identifier抛
NSInternalInconsistencyException而Abort，后续case未覆盖，未导出Apple实现字节。
私有PDF复用现有Poppler隔离后端，已补真实五box缩略图/原生aspectfit尺寸/weak load
本pool与drain后生命周期。三目标各PDF85/UTI47checks、800并发查询、FD6→6通过，旧
crop raster字节未变；UTI JSON比较明确排除fixture URL和未匹配动态wire id。部分
Quartz复用真实QuartzCore/PDFKit，未造未支持的ImageKit/QC/QL/filter。此前FCP阶段通过真实libxml2.2.dylib和ColorSync，随后遇到ProExtensionSupport依赖的私有ViewBridge；当前45库阶段见上文。私有Guest
库使用MIT Apple OSS libxml2-39.8/2.9.13、1681真实导出，只依赖公开System/iconv ABI，
没有用host opaque XML布局冒充。三个目标各81项、320并发解析、allocator/FD稳定性
通过。原生ColorSync自写探针已exit0，使用三个自有ICC与12种transform查询，header/
tag/LUT/常量实际结果冻结于`work/reference-vm/colorsync-cold-20261109`，VM正常关闭。
MIT LittleCMS真实profile/CMM片段三个目标各312严格检查、320并发transform通过；
Native LUT抽样差异≤1 UInt16，tag顺序和mutable序列化/MD5差异明确保留、自有ICC MD5
独立校验正确。未导入Apple profile或实现。仍未进FCP
initializers/main，SwiftUI/Combine/CoreData等大量闭包待补。镜像站版本的Apple信任链
未通过提取审计认证。

私有NSXPC已支持匿名双向调用、对象proxy租约、随包Application服务激活和内部命名
接口。最新wire4按slot/owner epoch/object ID隔离，每后端×13/14/15.6六组各81/13项
通过，strict103/6、proxy40/7、service110回归均通过，24个自有子服务均已回收。
旧send/reply代次负控和解码前类策略验证保留原导出接口。自有Native探针在26.6.2取得
ViewBridge类/协议/ABI元数据，VM正常关闭；私有CPU ViewBridge已完成六组各92client/61server检查，覆盖多会话位图/事件/生命周期，
该历史阶段原FCP从41到42镜像，下一为PlugInKit，仍未进main/UI；当前阶段见上文。后继4e8f242f修复回复解码前对象租约释放、worker弱目标最后release两项真实竞态；六组各103client/83server及五类回归共36例通过，负控保留，正在准备完整最小源码接入。Native PK元数据已实测：PKPlugIn是协议，PKProtocolAttribute值为NSExtensionPointName；尚无完整插件发现/扩展宿主。

私有Swift6.0.3源码构建已产出真正Darwin Mach-O libswiftCore，保留ObjC interop、
Unicode、stable ABI和library evolution。运行时输入、集合/COW、Unicode、泛型/协议、
weak/deinit、闭包、Mirror/KeyPath、throw/catch、SIMD、Float80与ObjC往返已在
ptrace/SUD×13/14通过。15271个外部定义对FCP469/470、剪映1267/1267的名称覆盖
只说明名字，不证明完整ABI或原软件启动；FCP强Core名468/468齐全，缺的
`swift_coroFrameAlloc`是weak import。可选Swift源码构建已正常接入（默认OFF），Root实际构建、安装后重新编译八组程序全部通过，冻结`work/swift-canonical-integration-private/CHECKPOINT.json`（471b6bfd）；既有60个核心产物字节未变。Swift NSString/CF桥接、NSLock和15.6/SDK查询已随259b正常选用；CoreData旧强注册缺陷已由默认弱注册后继修复并进入当前正常源码，164检查/72真实dealloc逐配置通过；Native对照仍待内存条件。Swift overlays/Concurrency、SwiftUI及完整CoreData仍缺。

原生26.6.2标题栏对照纠正了旧探针假设：ObjC无数组setter、重复add去重、跨窗口add转移所有权，Titled-only侧附件高度28且hidden保持几何。后继a468dc7f的104个已测相对字段一致；完整可见性/自动尺寸/样式一致性仍未通过，不能把早期CPU正控当原生一致性。该校正已随259b正常选用。

Native标准syscall/ioctl快路原型默认关闭。新私有NVIDIA CGL off/on各15515项通过，但VLC/on解码361/导出360未达原有逐帧门槛；硬件测试已停且资源全回收、无新Xid。没有选入性能原型，也不以trap计数下降宣称CPU、帧率或物理延迟改善。


**完整VLC功能验收仍未通过。** 52项矩阵、采集/光盘、HTTPS、转换时间戳、其余渲染
切换、逐帧节奏与物理延迟仍待完成，见
`work/vlc-ui/full-function-audit-private/current-coverage-20261108.json`。

以下保留先前安装及私有候选的历史证据；当前发布身份以上方记录为准。



- 原发布安装版通过真实字幕菜单和文件面板添加 SRT/ASS，切换外部/内嵌英中文轨、
  Disable、字号、颜色、描边与背景透明度；进程 786692/794722 均退出 0。
  两个立体声音轨经原 Audio 菜单切换，并验证 Stereo/Left/Right/Reverse/恢复；
  7 份仅捕获自身 Pulse 流的 FFT 与预期 397/683Hz、997/1499Hz 和路由一致。
  部分切换有前导静音，未证明无缝或音画同步；暂停后重选当前 SRT cue 需要 seek 才重现，
  旧退出日志的两条 InvalidSession 也保留。见
  `work/vlc-ui/subtitle-gui-controls-private/result.json`。
- Playlist 实际多选删除、搜索、上一/下一、Repeat 互斥勾选与 Random 开关有记录。
  私有修复将表头点击交给原 VLC delegate，双向真实行序及 ▲/▼ 显示已验证；
  Random 使用真实 nrand48，Edit 已不崩溃。媒体库通过原文件面板导入两条目后退出，
  同一 owned profile 无文件参数重启仍显示两条目（796166/797101 均退出 0）。
  原 VLC 没有为该删除路径登记 Undo，未补造撤销；Save Playlist 初始空白归档为
  nil/-1，原生默认行为仍待核。见 `work/vlc-ui/playlist-core-private/summary.json`。
- 私有 About 的 Authors/License/Credits 已有真实折行、滚动和退出 0（800348），
  44029 项探针通过；该实际截图早于最终 bounds-only 失效修正，必须在最终安装版重验。
  见 `work/vlc-ui/textview-wrap-private/{freeze.json,about-actual.json}`。
- VT 延迟输出等待的两种模式各 72 帧与独立参考逐字节一致，原 457 帧回归保持通过；
  实际 VT+英文字幕播放、Pause、CmdQ 退出 0（808940），未再报退出后的 InvalidSession。
  这不等同于所有编解码器或回调重入行为已覆盖。见
  `work/vlc-ui/vt-delayed-teardown-private/formal-gui-freeze.json`。
- 原版 VLC 的自有 Lua 脚本已执行真实 io.popen 读/写、pclose 和文件回读并退出 0；
  70 项正式探针覆盖流、状态、环境和 locale。完整 Lua/扩展仍有 system 等接口缺口。
  见 `work/vlc-ui/popen-pclose-private/{freeze.json,original-vlc-owned-script-v3.json}`。
- 原版 Video→Snapshot 在私有候选实际生成 2 张 640×360 RGB PNG，均与独立解码的
  同一暂停纯色夹具逐字节相同（836510 退出 0）。实现只支持同尺寸 8 位 video-range
  NV12 平面拷贝、padding 与 metadata/lifecycle；不支持缩放、其他格式/颜色转换，
  不据此宣称任意视频截图已验收。见 `work/vlc-ui/pixel-transfer-private/freeze.json`。

完整应用包也已重新比较：当前 VLC.app 与保留原始 DMG 的新解包各 3048 项，内容差异为 0。
这是全包内容未修改的证据，不是重新认证签名/来源链；见
`work/vlc-ui/function-followup-release-private/original-bundle-audit/result.json`。

保留本轮验证夹具失败：首轮全构建退出 1，是 table_header/sort_indicators 正式探针
缺私有头路径，随后仅修 include；Snapshot formal v1 缺直接框架链接依赖，v2 显式补
CoreVideo/CoreFoundation/Foundation 后通过同一 2319 项断言。实现与原冻结产物未为此改写，
失败记录分别见 `formal-private-header-fix.json` 和
`work/vlc-ui/pixel-transfer-private/validated-v2/freeze.json`；不能用后续成功覆盖旧失败。

## 上一已发布检查点及历史证据（原文保留）

2026-11-08，验收对象是官方 Intel VLC 3.0.24 的未修改应用包。主程序 SHA-256 为
`ed7311270e0060dee05346ebaa168995c6b107e22015fac9da2dd542a9987f91`。

本轮源码已完成完整构建（301.615s，退出 0）、CTest 23/23（无跳过，381 项 loader
检查）及全新版本目录安装：`work/vlc-ui/installed-vlc-integration-20261108`。
原 92 份聚合之后，已合入分段控件自动宽度/文字裁切修复、暗色交替表格行语义颜色，
以及 HUD 探针显式 1×/2× 的测试修正。构建至安装期间记录的源码 SHA 未改变。
记录见 `work/vlc-ui/full-controls-integration-private/{build-v3,ctest-v3,install-v3}-result.json`、
`ctest-v3-lasttest.log`、`installed-identity-v3.json` 和 `installed-layout-v3.json`。

新安装版已完成实际媒体信息三页、标签完整性/点击与暗色 Codec 奇偶行对比、Video 比例、
Rate 键盘及 About 内容的 12 项限定烟测，进程 782578 正常退出 0；Authors 长行右裁仍保留。
独立实际 File/Open 面板回读中文名 XSPF 的进程 784461 也退出 0，显示两个原条目各 00:15。
用户 MP4 由 VideoToolbox/CVPX 硬解直接呈现、AUHAL 向物理 Speaker 输出，进程 784390
退出 0；10 张呈现后截图通过，13.995s 自身音轨中 13.787s 对齐相关度为 0.99407。
默认字体正常 OSD 的 SRT 和指定 Noto Sans 样式的 ASS 均有三段实际字幕及三处清除间隔，
进程 783386/783657 退出 0；字幕夹具使用 dummy 音频，未验收字幕 GUI 选择/多轨。
证据见 `work/vlc-ui/installed-menu-smoke/installed-integration-v3/result.json`、
`xspf-reimport-v3/result.json` 和 `work/vlc-ui/installed-playback-acceptance-private/installed-playback-result.json`。
用户播放脚本现已切到上述安装版，并恢复正常 `--media-library --osd --video-title-show`；
脚本语法及原版 `--version` 均退出 0。VLC 主程序与 libvlccore 的 SHA 再核对仍与原版一致。

首轮播放抽样保留一次 helper 失败：按 decoder 首图日志截图时第 0 帧仍黑，VLC 自身退出 0。
只将后续独立采样的起点改为已有日志中成功的首次 EGL swap（无固定延时、不按像素选帧），
所有原画面/音频断言不变且通过。该记录不能证明扫描输出延迟、逐帧无抖动或音画同步。

首次聚合 CTest 的 22/23 失败记录保留：`hud_window` 夹具预期 1× 却继承了宿主 2×，
独立 GPU HUD 当轮通过；修正仅固定测试两种缩放，保留原断言。后续 v2 构建因 SIGTERM
退出 143，发送者未确认，日志没有编译错误，不计为构建通过。上述记录分别保存在
`ctest-result.json`、`hud-probe-scale-fix.json` 和 `build-v2-interrupted.json`，未被 v3 成功覆盖。

**完整 VLC 功能验收尚未通过，剪映安装器尚未执行。** 原版主菜单有 10 个顶级菜单、
118 项，完整功能按 52 项矩阵验收，见
`work/vlc-ui/full-function-audit-private/coverage-matrix.json`。此前关闭 OSD/媒体库的演示范围
不覆盖完整功能；上述安装版的限定验收也不能代替其余矩阵。插件能加载或命令能退出，均不替代
相应真实界面、输入、持久化或输出功能。

以下保留此前私有候选的历史证据；本轮安装版的限定实际验收以上述记录为准：

- 原版 VLC 默认字体、英文/中文字幕和正常片名 OSD 已实际显示，进程 663399 退出 0，
  未指定字体。字体资源映射使用真实安装的开源字体，并由 CoreText 返回实际字体身份；
  未引入苹果字体或提取库。见 `work/vlc-ui/subtitle-playback-private/subtitle-default-resource-ctor-v6.json`。
- 原版 libass 的英文、绿色中文双行、黄色顶部对齐和三处字幕间隔清除均已实际截图验证，
  进程 693605 选择 VideoToolbox/libass 并退出 0。见
  `work/vlc-ui/ass-playback-private/visible-acceptance.json`。该样式夹具使用 dummy 音频并关闭 OSD，
  不能据此宣称音频、界面字幕选择、多轨或与原生逐像素一致。
- 可视 Wayland 主菜单已能调用原版 Video 比例 16:9 并恢复 Default；About 的 Authors、
  License、Credits 能显示对应内容并正常退出；媒体信息三页能切换，Codec 树和实时统计
  有真实数据；此前真实 HUD 候选截图中的 General 标题、URI 和编码字段已可读，透明孔洞
  已去除。分段标签自动宽度与暗色交替行白底问题现已修复并纳入上述安装版，最终安装版
  界面复核已通过。About Authors 长文裁切仍未解决，不能宣称菜单或面板完整。
  证据见 `work/vlc-ui/hud-style-private/validated-v1/actual-vlc.json`、
  `work/vlc-ui/segmented-layout-private/candidate.json` 和
  `work/vlc-ui/table-alternating-appearance-private/freeze.json`。
- 原版媒体库 CLI 已真实创建、读取、重新导出自有两条目 XSPF；GUI 另已成功导出中文名
  XSPF，保留两个条目的标题和 URI。真实 GUI 重导入曾因缺少 `sortUsingSelector:` 退出 134；
  该接口已构建并安装；进程 784461 的实际 GUI 回读已通过，原文件 SHA 未变。见
  `work/vlc-ui/media-library-default-private/roundtrip-result.json` 和
  `work/vlc-ui/functional-controls-private/playlist-export-check.json`。

原生 macOS 同一公开 AppKit 探针已取得滑块 320 条、焦点 24 条、标签动作 9 条、HUD 61 条
和 HTML 导入 19 个案例的数据，用于实现行为对照。补充滑块探针前 8 条有效，第 9 条
单刻度输入使原生自身抛异常，未将其余案例计为通过。原生虚拟机的原版 VLC 无法创建
OpenGL 视频上下文，因此同字幕的原生画面比较尚未取得。片名 OSD 与首次字幕重叠和
原版 VLC 的位置避让算法相符，仍未宣称同配置原生截图已验证。
工件见 `work/reference-vm/vlc-functional-reference-20261108/`。

最新性能修复开启锁定 HarfBuzz 的 Linux mmap 配置，并将同一路径的顶点一次上传，保持
原独立 fan 顺序。原版 VLC 一轮联合 A/B 的 7 对同状态截图逐像素一致；语言菜单首次
intrinsic 测量为 172.388→55.196ms，Open 暖态 raster 中位为 18.721→10.101ms，Hotkeys
为 49.561→51.520ms，后者尚未改善，不能宣称普遍加速。随后另加内部纯 native 区间的
上下文验证复用，每个区间仍先严格验证，所有 guest 返回前恢复原 GL/GLES；512 字形
暖态诊断中 getpid 为 522→10，额外 ptrace 恢复为 1054→30，绘制数/上传/读回不变。
完整检查包含路径 257 段边界、26k 次上下文边界检查与原字体/渐变/图像回归。证据为
`work/vlc-ui/path-upload-private/ab-freeze.json`、
`work/vlc-ui/ptrace-performance-private/candidate-final-freeze.json` 和
`work/vlc-ui/ui-performance-integration-{build,ctest,install}.json`。联合 A/B 使用私有仅计时
AppKit，绝对墙时受调度/缓存影响；ptrace 区间复用的最终安装版已完成下述有声播放，
尚未将独立微探针的降幅当作整个 VLC 的端到端响应保证。

原版 VLC 再次完整播放用户 MP4，VideoToolbox 硬解、glconv_cvpx 直接呈现、AUHAL 向默认
物理 Speaker 输出均成功，退出 0。自身音轨捕获 13.995s，对齐 13.760s 的相关度为 0.99403；
10 张视频截图均匹配参考帧，正常 UI/CGL 日志 readbacks=0，无异常或迟帧/
音频输出错误。这是抽样和音轨对照，逐帧稳定性与音画同步仍需验收。证据为
`work/vlc-ui/installed-ui-performance-audio-results.json`；此前带音频取消的安装检查点仍保留于
`work/vlc-ui/pulse-cancel-glyph-integration-{build,ctest,install}.json`。

Pulse 后端增加可取消等待，AudioUnit Stop 先唤醒阻塞的写入，再 join 并关闭流；不改变
应用自身的音频重建策略。新的正式回归使用自有服务、真实 PCM 和两次同线程 ppoll 采样，
同一夹具旧版 Stop 为 1797.377ms，新版为 0.959ms，之后 100ms 无新回调且 Dispose 成功；
该受控结果不是对应用回调或端到端响应时间的保证。原版 VLC 的另一实际测试中，同一进程
在自有 Pulse 服务重启后，通过已有 HAL 通知重建输出，恢复了用户视频音轨，1 秒内容
相关度为 0.98599；尚未证明无缝恢复。记录见
`work/vlc-ui/audio-cancel-regression-private/freeze.json` 和
`work/vlc-ui/pulse-stream-reconnect-private/final-recovery-freeze.json`。

GPU 字形按原顺序合并相邻同纹理的三角形，采用有界临时内存。正式回归覆盖跨 atlas
顺序、重叠透明度、分块和无效末项零提交。原版 VLC 一轮 A/B 的 7 对同状态截图逐像素
一致；Open 每帧 draw 中位 744→532，Hotkeys 为 1131→415，字形数不变。不过暖态 raster
墙时中位分别为 12.333→14.577ms 和 40.474→33.557ms，整体性能仍需继续定位，不能
将 draw 减少当作普遍或端到端加速。记录为 `work/vlc-ui/glyph-fusion-private/vlc-ab/result.json`。
首次偏好设置的私有计时还定位到 74 项语言弹出菜单的冷态字体测量开销（约 239ms），
该次布局求解约 13ms，没有触发约束恢复；生产布局算法未因该次诊断改动。

此前完整交互检查中，原版 VLC 已从真实
Open media → Browse 面板输入用户路径，打开视频并通过鼠标暂停、拖动进度、托盘原控制
视图继续播放、Escape 关闭控制浮窗及 Stop 返回播放列表；该交互运行正常退出 0。
主窗实际居中为 716×361，视频自动调整到 720×1080 后底部控制栏完整在屏幕内，无需
手工最大化。托盘原归档按钮使用自己的 PDF 图标与 action，已修复 128×128 图标被裁入
24×24 按钮产生黑块的问题。托盘视图目前以独立 Mine 浮窗打开，尚非原生统一菜单布局。

同一份常规运行时又在私有 Wayland 合成器中完整播放用户 MP4，选择 `videotoolbox`、
`glconv_cvpx` 与 `auhal`，向默认物理 Speaker 输出，退出 0，无 Mine 异常或迟帧/音频输出
错误日志。该进程独立音轨捕获 13.995s，对齐区间 13.803s 与参考 PCM 的相关度 0.99406；
10 张实际视频截图与参考帧的相关度均超过 0.98。正常 GPU UI 和 CGL 直接呈现的日志
readbacks=0。这些抽样和音轨对照不等同于逐帧无抖动或音画同步验收。
证据为 `work/vlc-ui/ready-ui-candidate/real-controls-results.json`、
`work/vlc-ui/controls-integrated-gpu-audio-results.json` 和
`work/vlc-ui/controls-integration-ctest.log`。

原更新许可 nib 所需的 NSArrayController、表格单向值绑定，以及 NSMatrix、菜单/弹出
按钮归档、NSBox 标题更新、禁用 cell 状态已补入；原版更新许可窗口实际显示并可选择
Don't Check。连续文件路径输入的逐字符重绘已合并为有界事件批次，NSRunLoop 对外部 FD
与排队工作交替服务。一次真实文件面板 Open 点击的事件排队读数为 0.061/0.049ms；
这是排队时间，绘制仍有独立开销，不能宣称端到端无延迟。通用探针保留 modal session
原先处理至无剩余事件的语义。

后续已按实际 macOS 26.6.2 探针修正 sheet 生命周期：附着时使用 DocModal 样式，完成回调
仍能看到可见窗口和父窗口；回调后隐藏并保留该样式，普通 orderFront 再恢复标题栏。
31 个原生阶段中 28 个字段完全一致，剩余 3 处为已有工具栏主题高度差异。新候选的原版
VLC Settings 实际为无独立标题栏的 560×533 窗口，RTP 选择、关闭重开、Browse 输入中文
路径并播放用户视频均已通过。证据为
`work/vlc-ui/sheet-native-candidate/ui-validation/actual-vlc.json`。

窗口内容的尺寸保持优先级改为原生的 500，并读取 nib 的水平/垂直 hugging 与抗压缩优先级。
14 个真实 Wayland 窗口阶段与同一公开 AppKit 探针的 macOS 结果逐字段一致；原版 VLC 的
MRL 展开/折叠在后续标准间距和控件尺寸修复后，已实际调整窗口为 418→457→418 高度。
普通顶部标签页的标准间距为 12 点，空标题常规 Disclosure 为 13×13；自绘箭头已可见并随
实际动作切换右/下方向。Open Source 仍比原生 602×415 高 3px，另有 6 条基线偏移对照
尚未一致，继续跟踪；没有为 VLC 强制写入窗口尺寸。
窗口优先级证据为 `work/vlc-ui/window-constraint-candidate/native-comparison-ordered.json`；
后续 418→457→418、箭头和 Settings 的实际记录为
`work/vlc-ui/installed-controls-open-settings-acceptance/actual-vlc.json`。

原 nib 的命名主菜单现在注册到 NSApplication，原版 Cmd+Shift+O、Cmd+O 可达各自打开
入口。Decimal、富文本、段落样式和 Locale 归档解码已复用 Mine 的精确数值、ICU 与文本
存储实现；新增 5 个正式探针使用自建归档。私有原版 Preferences 测试已越过这些解码缺口
及表格角落视图。角落视图、hidesOnDeactivate 与表格数据源连接顺序现已合入；原版偏好
设置的 6 页实际显示，Hotkeys 真实行不再为空，音量和字幕不透明度显示 100%。旧版
NSNumberFormatter 行为的 24 条同序公开构造和 36 条原归档数值记录与 macOS 一致。
实际 Change Hotkey 对话框打开及取消、Continue Playback 修改后 Cancel 丢弃均通过。
此前完整操作链 Save 后 CmdQ 的 SIGSEGV/139 已定位并修复：辅助 Hotkey 窗口的
NSWTFlags 关闭释放标志未读取，close 多消耗一次引用，退出时强 outlet 已悬空。
现仅补该标志的解码；48 项自建归档/生命周期检查通过，缺字段时保留默认行为。
最终安装版的完整 6 页、Hotkey Change/Cancel、Preferences Cancel/Save/CmdQ 操作链退出 0；
同私有配置重启实际显示已保存的 Always，再取消并退出也为 0，无 fault、缺失方法或 GPU 回退。
证据为 `work/vlc-ui/installed-pulse-preferences-final/result.json`。这仍不代表全部设置已逐项验收。
Bonjour、Lua 等可选插件仍有缺失符号，手工更新权限流程也未完成，不能宣称 VLC 全部功能兼容。
上一检查点构建/检查记录为 `work/vlc-ui/pulse-windowflags-integration-{build,ctest}.json`；
安装目录 `work/vlc-ui/installed-pulse-20261107` 保留，当前脚本目标见本页开头。
安装版再次完整播放用户 MP4，硬解、glconv_cvpx GPU 直呈、物理 Speaker AUHAL 均选中并正常退出 0，
无 Mine 异常或迟帧/音频输出错误日志。独立流捕获 13.995s，对齐 13.739s 的音频相关度为
0.99394；10 张实际视频截图与参考帧的相关度为 0.9954–0.9975。正常 UI/CGL 日志无读回。
这仍是抽样及音轨对照，不能替代逐帧稳定性与音画同步验收。证据为
`work/vlc-ui/installed-pulse-windowflags-audio-results.json`；播放脚本实际 `--version` 退出 0。
此前控件整合安装版的 Open/Settings/RTP 重开保留及 SNI Active、44×44 图标、Quit 退出 0 见
`work/vlc-ui/installed-controls-open-settings-acceptance/actual-vlc.json`。该独立窗口测试的
私有 XDG_RUNTIME_DIR 中未配置 Pulse 端点，启动时音频设备监听注册失败，退出时移除也报错；
向真实 Pulse 端点连接的上述有声播放未复现。服务离线时系统音频属性存在性与监听注册的
缺口现已合入并通过完整检查：系统属性是否存在/可设置与数据查询分开，离线读数据仍返回真实
NotRunning。新增探针在同一 guest 中完成离线注册、自有服务上线、下线、同地址重启及真实
设备回调/枚举，最后成功移除；测试没有改动用户音频服务或默认设备。连接复用现有 libpulse
后端，沿用默认服务选择及 PULSE_SERVER/PULSE_SINK。仍未实现/验收播放中 AudioUnit 流的
无缝续接。服务重启的详细记录见 `work/vlc-ui/pulse-reconnect-private/candidate-final-result.json`。

GPU 绘制批量提交已合入：只保存绘图参数的副本，资源操作作为同步屏障，每次调用都恢复
guest 自己的 GL 上下文。原生及真实 Mach-O 探针覆盖参数复制、释放、失败/异常取消、
嵌套窗口与 GL/GLES 状态；真实 VLC 的同一候选 binary/runtime 使用开关对照，主窗及三次
Settings 截图逐像素一致。一次顺序对照的九次 Settings 绘制阶段中位耗时为
32.460ms（关闭）与 20.868ms（开启），仅代表该次窗口内部测量，不是端到端交互保证。
证据为 `work/vlc-ui/draw-batch-candidate/combined/real-vlc-ab-results.json`。

安装版 `work/vlc-ui/installed-gpu-20261107` 已重新完整播放同一 MP4，硬解、直接 GPU
呈现及物理 Speaker 输出均通过，退出 0，无 Mine 异常或迟帧/音频输出错误日志。
独立流捕获 13.995s，对齐 13.819s 与参考 PCM 的相关度 0.99406；十张实际视频截图均匹配
参考帧。运行中的实际 SNI 注册、图标及可执行 helper 权限也已核实。
证据为 `work/vlc-ui/installed-gpu-batch-audio-results.json`、
`work/vlc-ui/gpu-installed-live-status-item.json` 和
`work/vlc-ui/gpu-batch-integration-ctest.log`。现有用户播放脚本已指向该安装版，默认开启
GPU UI、优先 VideoToolbox 并启用 AUHAL；可用 `MINE_GPU_UI=0` 选择 CPU 界面对照。
该安装目录保留为较早的已验收版本，当前脚本目标见本页上方。

`MINE_GPU_UI=1` 下，NSGradient 的线性/径向、多色标、
重复色标、透明度和路径裁剪通过独立 EGL/OpenGL 后端执行。普通渐变使用快速程序，重复或
单精度折叠色标需要的精确程序按需编译，避免拖慢普通界面首次绘制。原生 400 组及额外径向
硬边界回归、AppKit guest 264 组逐像素对照均通过，最大通道误差 1；这里的 400 组为宿主
C++ 与 Mine CPU 采样器对照，并非 macOS 原生图像对照。该早期常规构建和 CTest
13/13 通过，包含 322 项 loader 检查。实现为 Mine 自有 MIT 代码，未引入苹果提取库或
NullMoth 的非商业许可驱动代码。

原版 VLC 的 716×361 主窗已在独立 Wayland 合成器的真实 2× 输出中以 1432×722 GPU
画面显示，渲染器为 Intel Iris Xe，呈现统计 readbacks=0，没有渐变 CPU 回退。与同版 Mine
CPU 主窗的渐变区域对照最大通道差 1。禁用 Mesa 着色器缓存的一次实际窗口内部首绘为
408.6ms，下一次为 49.6ms；这不是进程启动到首次可见窗口的延迟，也不代表所有交互延迟。

合入后的常规构建再次通过 CTest 13/13。原版 VLC 使用 `videotoolbox` + `glconv_cvpx`
完整播放用户 MP4，并通过真实标题栏双击从 720×1080 放大到 1440×1080 逻辑窗口；
2× 输出中的实际窗口为 2880×2160，标题墨迹中心与窗口中心均为 x=1440，视频和窗口
按钮位置正确。此前最大化会整窗向左偏移，原因是 GL 子表面改尺寸时提前提交了旧的 UI
父缓冲区。现显式声明完整窗口几何，并让 GPU UI 父表面在自己的 EGL swap 时应用这些
子表面状态；CPU 父表面的原提交行为保留。呈现日志包含 360 次 swap 的采样、正常绘制
readbacks=0，整片退出 0；该采样不等同于完整帧数或无抖动证明。证据为
`work/vlc-ui/gpu-gradient-vlc-integrated-results.json` 和
`work/vlc-ui/gpu-gradient-vlc-integrated-title.json`。

上述早期渐变图形验收在私有配置中关闭自动更新、使用 dummy 音频；其后已补入更新许可
窗口所需的控制器/绑定，并完成本页开头记录的整合有声播放。

## 先前检查点

以下保留先前测量及当时边界；当前结果与未解决问题以本页开头为准。

最新窗口修复已在暂存运行时的原版 VLC 上实际观察：Mine 自绘通用 AppKit 标题栏，
不再假设 Wayland 合成器会提供 macOS 的窗口按钮。原生主窗 716×333 内容加 28pt 标题栏，
得到 716×361 frame；标题按文字宽度围绕窗口中心绘制，未依赖尚不完整的段落对齐绘制路径。
`work/vlc-ui/chrome-title-centered.png` 的物理宽为 1432，标题文字墨迹中心 x=715，窗口中心
x=716，差值来自字形侧边距。关闭、最小化、全屏/zoom 和拖动连接窗口事件与 xdg-shell 请求；
最小化是否执行仍由合成器决定。`window_chrome` 覆盖 1×/2×、内容命中、按钮动作、style/fullscreen
转换及 FullSizeContentView 中反复显示/隐藏工具栏不会累积 frame 高度。

原版 GUI 已通过 Open media → Browse 打开 Mine 的 Open File 面板，未再触发原来的归档类/
key-view 崩溃。复选框/单选框、按钮归档标志、NSBox 透明背景与 NSTabView 的实测原生边距也已
修复并有各自像素/行为探针。Open Source 的初次约束布局仍约 0.9–1.2s，另有控件高度/窗口高度
差异，尚不能宣称打开媒体窗口显示与功能完整。后续人工操作又触发缺少 legacy
`NSApplication beginSheet:modalForWindow:modalDelegate:didEndSelector:contextInfo:` 的异常，仍待补接
现有 sheets 调度。完整添加用户视频及新版 GPU 有声播放仍待验收。本轮标题栏/控件检查点的
常规构建、原版 `--version` exit 0 与 CTest 5/5 已通过，不能替代后续媒体流程验收。

后续已把 legacy sheet 入口接到原有 NSWindow 队列，增量常规 AppKit 和完整 loader 314 项
通过；覆盖 delegate/context/lifetime 的真实私有 Wayland 探针也通过。缩放后视频被裁切的
另一个根因已修复：LP 以前会在父视图正确 autoresize 子视图后，把旧的 translated frame
快照写回。现用与 NSView 一致的 spring/strut 线性约束，768 组独立几何对照通过。
在这一检查点，原版 VLC 使用 `videotoolbox` + `glconv_cvpx` + `auhal` 完整播放用户 MP4，
窗口浮动缩为 640×740 后仍是直接 GPU 呈现，统计记录到 360 swap、0 readback；12 张真实窗口
截图对应连续前进的参考帧，相关度 0.9965–0.9981。物理 Speaker 的该 VLC 独立音轨捕获 14.68s，
与解码参考对齐相关 0.9586，完整文件退出 0、无 Mine 异常。未单独完成音画同步或交互验收，
此后加入的 alignment/标准间距/控件元数据仍需整合后重新检查。证据为
`work/vlc-ui/hardware-resize-fixed-results.json`。本次 CPU 采样期间还有其他宿主工作，
不能把两个采样值的差异直接宣称为性能提升百分比。

此前常规构建及安装版已经让原版应用读取用户 MP4，通过原版随包
FFmpeg 默认六线程软件解码，在原版 GUI 显示连续变化的视频，并由原版 AUHAL 插件向宿主
默认 Speaker 设备输出声音；该完整文件运行以 `--play-and-exit` 正常退出 0。
2:1 位图快路径已将该样本实际 Wayland 提交率从 10.07 fps 提高到 25.71 fps，但不能据此
宣称每帧无抖动。音画同步及 seek/pause/stop 尚未独立验收。最终常规构建、CTest 3/3
（301 项 loader 与 Pulse 音频）通过，退出后读取 Wayland 的竞态也已修正。30 个只用安装
SDK 重编的探针共执行 32 次通过；最终安装版 CLI、精确 WAV/I420/H.264 与用户完整 MP4
有声 GUI 运行均通过。最新并行验收时窗口提交约 23.08 fps，仍有尾延迟，不能宣称无抖动。

后续源码/暂存运行时已加入 H.264 VideoToolbox→Linux VAAPI、CGL 的 NV12 IOSurface 平面上传、
Wayland EGL 子表面直呈、主界面高 DPI 和托盘事件唤醒。硬解 guest 探针在原用户文件的顺序播放、
seek 与重建会话中共 457 帧与软件参考逐帧相同；原版 VLC 已选择 `videotoolbox` 与
`glconv_cvpx` 并收到首帧。GPU guest 探针实测 138 次 swap、0 次 readback，含 resize/关闭；
这些结果不能替代新版原 VLC 完整文件有声 GUI 验收。上述 301 项检查是较早的安装版检查点，
不是这些后续修改的全量验收结果。

主界面原先在 2× 输出上放大 1× 位图，现改用物理像素画布、独立设备变换和 `buffer_scale`；
布局与输入继续使用逻辑坐标。`appkit_hidpi` 验证真实 2× 字形细节、裁剪、翻转、图片、组透明度
与逻辑命中。原版 VLC 的只读侧栏标签吞点击、行内空白误触发窗口拖动也已修正，
`control_input` 覆盖 1×/2× 与 resize。实际大窗重绘仍测得约 480–550 ms，正在分段定位，
不能宣称界面无延迟。字体经 Fontconfig 查找用户已安装字体，发布包未加入苹果字体。

托盘已通过私有 D-Bus watcher 的 Activate/ContextMenu/菜单动作/主线程唤醒/销毁检查，
控制回传约 11–59 ms；真实 Noctalia 中原版 VLC 的 Quit 动作正常退出 0、helper 随之消失。
PDF renderer 的明确完成回执解决了与 VLC 自定义 SIGCHLD 子进程回收的竞争；32 次真实像素
渲染及 234 次原 VLC PDF 加载通过。真实 macOS VM 已捕获原版空窗口与 Aqua 的 sRGB 语义颜色，
保留原连接/父表/子视图数组的真实 MainWindow 诊断副本还确认：容器 317 的实际子视图为
`[背景325, 容器10]`，355 为 `[背景381, 文本框375, 搜索框357]`，两者均与 keyed NSCustomView
归档数组相反，支持当前解档层的反序处理。所有控件样式、播放控制与音画同步仍需继续对比。

后续性能修复仅对线性求解器枢轴行的精确非零列做更新，未丢弃小系数或改变枢轴选择；
1507 组系统与独立 dense 对照的 16910 个解值完全相同。相同初始布局阶段由约 380 ms 降至
150 ms；稳定普通重绘实测约 30–40 ms，与初始布局是不同阶段，不能直接计算速度比。
常量背景图的快速绘制通过 1512 组小数坐标/变换/透明度/裁剪对照。真实鼠标在 720×360、
2× 窗口中命中 Open media 按钮正确，按下后的两次重绘约 19–20 ms。
命名位图资源另已支持应用自己的 `@2x` 版本并保持逻辑尺寸，1×/2× 真实像素与模板属性测试通过。

“打开媒体”仍在修复：已复用 ICU 补齐原 Open.nib 三个 NSNumberFormatter 的归档、范围及
小数验证，并用原归档对象独立校验；整窗随后卡在缺失 NSNibBindingConnector，正在接入已有
KVO 绑定。第一轮较新常规构建的 307 项 loader 检查已通过，音频、托盘与 native layout
对照也通过；这些结果不代表尚未完成的整个打开/添加/播放流程已经通过。

## 原版 ARM64 VLC 输入与虚拟屏幕呈现

原版 VLC 3.0.24 在隔离的 1440×1080、2× KWin 输出中实测了滑条点击定位、按住鼠标拖动和暂停。
真实 Wayland 指针事件由测试客户端注入。Mine 将座席事件、应用分发、提交和 KWin
`wp_presentation` 的时间戳转换到 `CLOCK_MONOTONIC_RAW`。截图逐帧匹配同一 H.264
文件的 FFmpeg 灰度参考序列。暂停验收要求控制图标发生变化，且相隔至少 350 ms 的两次截图匹配同一源帧。

| GPU 与解码 | 定位首个呈现 | 按住拖动首个呈现 | 暂停首个呈现 |
|---|---:|---:|---:|
| Intel Iris Xe / VAAPI，3 次 | 24.07 ms | 52.95 ms | 18.45 ms |
| NVIDIA RTX 2050 / Vulkan Video，3 次 | 30.89 ms | 66.47 ms | 19.35 ms |

表中为座席事件到首个相关表面得到呈现反馈的中位数。Intel 定位/拖动/暂停的范围分别为
23.51–30.65、27.71–53.82、17.73–28.04 ms，NVIDIA 为 19.48–37.72、43.69–103.71、
7.67–23.06 ms。Intel 使用默认 CPU 调度，NVIDIA 使用 CPU 0–7 且采集期间宿主负载有变化，
因此两组是各自的观测分布。音频关闭，应用二进制哈希一致，使用私有用户目录和 KWin 会话。

定位或拖动时，首个相关提交可以显示控件变化或旧视频帧。另用截图校验目标视频位置。
Intel 在注入请求后 682–725 ms 内捕获到定位目标、949–994 ms 内捕获到拖动目标，同一流程的
NVIDIA 分别为 704–827 ms 和 1035–1165 ms。截图上界包含采样间隔、捕获和运行助手的开销。
暂停图标与冻结图像在 399–441 ms 内完成截图校验。样本的 H.264 只有起点一个关键帧，原 VLC
为约 5.13 s 和 9.03 s 的定位请求实际执行了前滚解码。物理鼠标路径和屏幕扫描输出另需硬件测量。

另使用相同片源、分辨率、帧率和编码参数重编码两个临时样本，只调整关键帧间隔。
Intel 使用相同 Mine 二进制、CPU 0–7，按长、短、短、长的顺序测量。拖动目标的 VLC 前滚从
9025 ms 媒体时间降至 108 ms。源帧截图校验上界从 1014/1133 ms 降至 656/600 ms，首个相关
表面从 53.97/56.43 ms 变为 36.85/35.91 ms。点击定位的首个呈现变化方向不一致。
这个对照表明拖动等待随视频 GOP 结构变化。复测数据在 `work/input-present-latency/gop-pair/`。

复现入口为 `tests/integration/vlc_input_latency.py`。提供原版 ARM64 `VLC.app`、本地 H.264、
GPU、全新输出目录和 KDE 的 `fake-input.xml`。脚本会启动私有 KWin、重置测试配置、记录首次
表面反馈和验证参考帧。证据在 `work/input-present-latency/{intel-original,nvidia-original}/`。
[KDE 测试输入协议](https://github.com/KDE/plasma-wayland-protocols/blob/master/src/protocols/fake-input.xml)

## 已经验证的路径

| 验收 | 结果及边界 |
|---|---|
| `--version`、`--help`、`--list` | 原版程序返回成功。 |
| WAV 文件输出 | 原版解复用、解码和音频文件输出链完成，48,000 帧双声道 PCM 与输入逐字节相同；扬声器路径见本轮 AUHAL 验证。 |
| FLAC 文件输出 | 生成的 FLAC 经原版 VLC 输出 192,000 字节 PCM，与原始 PCM 相同。 |
| MP3 文件输出 | 已产出 48,000 帧；与 FFmpeg 参考解码对齐偏移为零，左右声道信噪比分别约 97.7/98.5 dB。这是单一样本结果。 |
| AAC、Opus | 已产出 PCM，但样本的长度、起始时间仍有差异，尚未通过完整验收。 |
| 原始 I420 视频文件输出 | 六种图案按预期顺序通过解复用、解码、时钟及文件视频输出链。 |
| 用户 H.264 / MP4 | 720×1280、24 fps，原版随包 `Lavc62.28.102` 默认六线程产出 49 帧，与独立宿主 FFmpeg 参考 0–48 帧逐字节相同。软件解码、无音频、YUV 文件输出、`--run-time=2`；不是硬件解码验收。 |
| NSOpenGL 屏幕输出 | 较早 CPU 位图回退验证了真实 shader、纹理四边形、窗口像素、resize 与跨线程更新；新 EGL 子表面在 Intel/Mesa guest 探针中验证 138 swap、0 readback，原版 VLC 新路径仍需完整重验。 |
| AUHAL 与完整文件 | 原版 AUHAL 使用真实 PulseAudio 浮点输出；原声轨私有捕获与参考对齐后的 5–6 秒区间相关约 0.999774。默认物理 Speaker 与 GUI 同时启用的原 MP4 完整运行退出 0，未独立核对音画同步。 |

常规合成媒体验收入口是 `tests/integration/vlc_startup.py`，该脚本输入由本地生成；本轮用户
MP4 的独立证据另列于下方。
结果不能推广为所有媒体格式已经兼容。VLC 进程退出码为零也不能替代对实际样本与帧的检查。

## 本轮媒体与事件循环实测

输入 `pv-01-7a346db0.mp4` 的 SHA-256 为
`8ef7a71132debde8d650a8f00c0f6433b37c9e56ede61087d3f3e1c312bdee50`。
默认六线程曾在 FFmpeg 帧线程的条件变量处卡住：Mine 为检查取消而隐藏 20 ms 原生超时，
waiter 撤销登记后等待重获 mutex 的窗口可丢失 signal。现在保留通知计数，返回持锁状态
让 guest 重检 predicate。`condition_notification` 对同一场景验证旧实现失败、新实现通过；
`h264-default-fixed-frames.json` 记录 49 帧全部连续匹配，运行没有单线程覆盖参数。

NSOpenGLPixelFormat、NSOpenGLContext、NSOpenGLView 复用已有 CGL、宿主 EGL/桌面 OpenGL
和 Mine 窗口。shader 由宿主驱动实际编译/执行。满足不透明、无遮挡等条件的视图改用
Wayland EGL 子表面直接 swap，父界面在相同逻辑矩形留透明区域；非适用场景保留读回和
`wl_shm` 合成回退。硬解 NV12 目前仍需 CPU 可访问平面与 GL 上传，不能称为 dmabuf 零拷贝。
也未实现完整 GL/GLSL API。较早 NVIDIA/Mesa 探针范围见 [图形状态记录](graphics-references.md)。

`nextEventMatchingMask:` 每次 run-loop 等待现在使用独立 autorelease pool，并以非阻塞方式读取
Wayland 释放事件。前者避免持续 render/timer callback 的临时对象一直滞留到收到输入，
后者避免连续 ready block 饿死显示 fd、两个 buffer 用完后停止提交。无窗口的
`appkit_event_pump` 验证 32 个连续 block 和 8 次 timer 的 40 个临时 token 在下一 callback
前析构，取出的事件保留到调用者 pool 退出；旧运行时会在第二轮失败。

修复后的十张 GUI 连续捕获匹配参考帧 `201,218,230,251,266,281,296,312,326,339`，
在约 5.76 秒内按源时间线推进约 23.97 fps。它只证明画面持续前进，不能证明每帧呈现；
该阶段实际 Wayland 提交仅约 10 fps，存在明显卡顿。随后已加入对齐的 2:1 位图缩放
快路径，降低 CPU 合成成本；同一原 MP4 有声 GUI 完整运行退出 0。Wayland 协议测量如下：

| 路径 | 提交数 / 测量跨度 | 提交率 | 间隔中位数 | 间隔 P95 |
|---|---|---|---|---|
| 通用双线性路径 | 157 / 15.4956 s | 10.07 fps | 89.17 ms | 139.81 ms |
| 对齐 2:1 快路径 | 396 / 15.3607 s | 25.71 fps | 37.54 ms | 58.95 ms |

提交率按相邻提交间隔计算；它包含应用窗口重绘，不能等同于每一源帧均准时呈现，也不证明
没有抖动或 AV 同步。协议证据为 `work/vlc-ui/pv01-presentation-before.json` 与
`work/vlc-ui/pv01-presentation-fast2.json`；十张捕获的索引和图像误差仍保留在
`work/vlc-ui/pv01-event-fixed-frame-match.json`。

AudioUnit 目前提供 HALOutput 组件、设备/格式属性和真实渲染回调，把打包 float32 PCM
送到已有 PulseAudio 输出；不覆盖录音、硬件直通或一般 AudioUnit 插件。AudioToolbox 仅实现
已校验的线性 PCM 格式和转换子集，不实现 H.264/AAC 压缩解码，实际解码仍由原版 FFmpeg 完成。
用户原声轨约 15.018 秒；私有 Pulse 捕获的对齐相关与增益/误差指标记录在
`work/vlc-ui/vlc-auhal-correlation.json`，相关值来自 5–6 秒区间，并非全文件逐样本相等。
默认物理输出实际选择 Speaker，日志及退出码在
`work/vlc-ui/pv01-audio-visible-current-gui.{err,exit}`。退出 0 不替代 AV 同步或交互验收。

为这条路径扩充的是已有、来源明确的 OpenLibm 锁定源码数学函数，以及 Mine 自有的
Darwin socket/地址/解析转换、glob、Mach semaphore、PCM AudioToolbox、CFArray、
CFBundle 主 bundle/标识/版本、CGMainDisplayID、NSFileTypeForHFSTypeCode 和电源断言接口。
Mach semaphore 仅包含 create/destroy/signal/wait，计数、FIFO、跨线程与销毁唤醒由
`mach_semaphores` 验证；不是完整 Mach 同步接口。电源断言使用实际宿主 D-Bus 抑制服务，
不支持或不可用的请求返回错误。没有导入提取物中的 Apple 库、驱动或资源；来源索引见
`work/vlc-ui/media-source-provenance.json` 与第三方声明。

## 界面实现与已越过的阻塞

已有 `NSToolbar`、`NSToolbarItem` 复用 NSView、NSWindow、绘制、命中测试和
NSApplication 动作分发。覆盖 VLC 简单偏好设置窗口实际使用的代理默认项、图标、标签、
选择、自动校验、窗口内容区、显隐和自定义视图。`toolbar` Mach-O 探针同时覆盖 NSStepper
的数值范围、步长、循环及复制。

后续已新增 NSAnimation/NSViewAnimation。旧动画对象和 NSAnimationContext 复用同一个
NSTimer 调度入口及 Mine 的 NSRunLoop/绘制；探针覆盖实际半透明像素、计时、尺寸变化、
进度标记、动画衔接、停止后的目标尺寸与保留进度、完成/停止代理和阻塞循环。当前曲线是
独立实现的近似曲线，尚未做原生逐帧比对；线程式非阻塞模式明确报未实现。

NSWorkspace 复用现有 NSRunningApplication、NSBundle、NSFileManager，接入宿主 GIO/GTK
的卷信息、图标、URI 处理器、FileManager1 定位和回收站。私有 D-Bus 测试发送 login1
协议的电源信号，验证它们到达 guest 主线程；也验证实际主题图标、文件定位、私有 URI
处理器启动和可恢复的回收站条目。进程发现和前台状态仅覆盖 Mine 管理的应用；图标使用
宿主 Adwaita/hicolor，未实现桌面主题同步。挂载与进程变化按 250 ms 轮询，电源信号
未参与 logind 睡眠抑制协议，不能保证睡眠前的通知时限。

NSCalendar 的 Gregorian/ISO8601 标识、基本分量和已实现的序号查询复用锁定的 ICU，
测试包含闰年和跨时区年界。完整 NSDateComponents、历法运算及其他历法尚未实现。
CF 默认/系统分配器使用 Mine 现有的实际 malloc/realloc/free，已有 CF 字符串、URL、
UUID 和 RunLoop 接口现在也接受系统分配器。CoreFoundation 按需转发已有 Foundation
类和常量，保留同一对象身份；没有导入原生 Apple CF。

另已补上 VLC 所需的 NSScanner 十六进制扫描、NSAssertionHandler 异常和
NSScriptCommand 字面量参数/嵌套命令上下文。NSAppleScript 保存源码，并在编译和执行
时明确返回 `unimpErr (-4)`；OSA 引擎尚未实现。原版当前唯一的 NSAppleScript 调用是
Apple Remote 的 `tell application "System Events" to sleep`，这个操作仍不可用。

随包 Sparkle 的强制符号绑定现已越过。新增 NSUserDefaultsController/NSController，复用
现有偏好存储、KVC/KVO、控件绑定及编辑提交/否决；探针覆盖 Sparkle 实际使用的
`values.SUEnableAutomaticChecks` 观察、即时/延迟保存、回退值和撤销。

NSURLDownload 复用现有 NSURLSession 的传输流程、锁定源码构建的 curl/Mbed TLS 及
NSRunLoop，提供创建线程上的代理回调、真实流式文件写入、重定向、Cookie、TLS、
目标重名处理、取消和失败清理。私有服务器收到第一次数据回调的确认后才发送剩余数据，
用以验证回调并非下载结束后的缓冲重放。断点续传、认证挑战和源数据解码尚未实现。

NSXMLDocument/NSXMLElement/NSXMLNode 的只读子集复用 XAR 已使用的宿主 libxml2。
支持 Sparkle 更新清单的 XPath 节点集、命名空间、属性、子节点、兄弟节点和内容读取；
可写 DOM、完整 DTD/验证、XSLT、XPath 标量结果和一般 NSXMLParser 仍未实现。
NSInvocation 复用 NSMethodSignature 和 objc4，执行 x86_64 整数、指针、浮点与栈参数调用，
覆盖 Sparkle 的延迟布尔调用、保留参数、复制 Block/C 字符串及异常回传；聚合类型、
long double 调用仍待实现。`forwardInvocation:` 现已复用 NSInvocation，支持固定的整数、
对象、指针和浮点参数及返回值，包含寄存器用尽后的栈参数、selector 改写和异常回传。
慢速转发不支持聚合类型、long double 或一般可变参数；原有快速转发的可变参数和 stret 路径保留。

补充了当前用户/任意主机的 CF 偏好写入与同步、bundle/UTI 常量以及准确的框架定向转发。
NSURLIsAliasFileKey 识别 Linux `user.com.apple.FinderInfo` 中的 alias 位；尚不解析或定位
Finder alias 的目标，也不读取 AppleDouble 附加文件。lchmod 复用已有 fchmodat 路径，
在 Linux 不支持符号链接权限修改时返回 ENOTSUP，不会误改链接指向的文件。

资源加载已继续推进。NSCustomResource 复用 NSImage，新增 ICNS 的嵌入式 PNG/JPEG
及经典 RGB RLE/透明度 mask 解码，复用锁定的 stb；JPEG2000 与旧索引图标尚不支持。
NSApplicationIcon 读取应用自己的图标，系统菜单/操作符号由 Mine 独立绘制。
NSButtonImageSource 使用已有复选框和单选框控件；没有导入 Apple 图标或系统实现。

IOKit 现在从 Linux sysfs 提供实际的块设备、光驱和分区目录；仅在 applesmc 驱动确有
光传感器时发布 AppleLMUController。匹配字典、迭代器、类型/属性查询和对象保留释放
复用现有 Mach send right 命名空间。未知服务返回空查询结果，未支持的匹配条件报错；
IOServiceOpen 的内核 user client 协议仍明确返回 unsupported。原版键盘背光查询已越过。

nib 解档新增约束、V2 属性、运行时 KVC 属性和 Dock 菜单 outlet，约束复用现有求解器。
NSWindowController 尊重重写的 windowNibName，并按所属 bundle 与主 bundle 查找资源；
NSWindowTemplate 使用声明的窗口子类。表格列、表头、数据 cell、行高、列宽、间距及
数据源连接也接入已有表格/树控件。树列可随可见缩进层级伸缩，并遵守关闭自动伸缩的设置。
Dock 菜单仅有对象、目标和动作，没有接入桌面任务栏。

NSMenu 委托支持延迟填充与窗口内 popup 的打开、关闭、高亮回调；NSColor 提供控制文字
颜色、RGB 混色，以及归档 RGB、灰度和命名颜色的后备值。命名颜色不跟踪系统外观，
尚无完整 ICC 色彩管理。NSSearchField 复用 NSTextField 和字段编辑器，支持即时、延迟
合并、整串提交及清空；历史菜单和私有归档搜索模式标志尚未实现。布局方向查询复用 ICU，
控件可显式设置方向，但不能视为所有内建控件已完成 RTL 布局。

无障碍支持当前为只读元数据及属性覆盖；覆盖值按原生接口语义与普通属性 getter 分开。
尚未接入 AT-SPI、客户端动作或通知传输。NSView 记录拖入类型，跨应用拖放传输仍未实现。
currentSystemPresentationOptions 读取 Mine 当前 key window 已被 Wayland 配置的全屏状态。
NSWindow 现可请求 xdg-shell 全屏/退出全屏，并按 configure 确认后的状态更新 styleMask 和通知；
对端验证了尺寸不变、0×0 configure 的退出通知。仍无全局 presentation 设置、其他应用状态查询
或完整的退出全屏几何恢复。
CoreServices 从已有 OpenLibm 定向转发 exp2，运行时探针核对了提供方及函数地址。

窗口生命周期复用已有 NSWindow、NSApplication、NSView 和默认设置存储。新增窗口菜单项生命周期、
帧名称占用及跨进程自动保存、鼠标移动投递策略、基于真实按下 serial 的 Wayland 窗口拖动、
contentMinSize 和不可调整尺寸窗口的 min/max 请求。`restorable` 保存恢复策略，VLC 的显式关闭
恢复已走通；自动重建上次窗口的恢复引擎尚未实现。window level 只影响 Mine 内部排序，
collectionBehavior 的桌面/空间策略和宿主全局置顶尚未映射。保存的窗口位置是 Mine 逻辑位置，
Wayland 尚不提供普通窗口的实际全局位置与任意移动。

侧栏复用既有 OutlineView 和 TableView。已修复原版 nib 中非零 UID 的 `$null` 数据源/代理连接，
保留普通文本的 `$null` 字面值。PXSourceList 的 selector 改写现在走真实 invocation 转发；
重复展开已展开节点不再触发 reload 递归。展开状态可通过数据源的持久标识在不同进程间恢复，
目前标识限于已有 defaults 属性列表类型。部分行列重载只清除指定单元视图，保留其他行列、行数和选择。

表格的归档复用模板现可从 `NSTableViewArchivedReusableViewsKey` 读取独立的嵌套 NSNib。
`makeViewWithIdentifier:owner:` 先查复用池，池为空时复用已有 NSNib 的解档、父 bundle
资源查找、outlet/action 连接和约束安装。也支持显式 registerNib、撤销和只读登记快照。
`table_templates` 探针验证实例独立性、父 bundle 图片、owner 动作、布局及复用时的唤醒；
原版侧栏的 HeaderCell/DataCell 已实际显示文字与图标。本轮还修复了 nib 的 split-view
方向/分隔样式、字体与 cell 支持对象、scroll-view 内容/滚动条接线，以及原版窗口触发的
约束布局问题。求解器优化保持已比较的目标与约束结果，尚不代表所有窗口布局已原生等价。

图像增加整图九宫格拉伸/平铺与遮罩边角，路径圆弧复用三次曲线和已有栅格器。NSCell 共用字体，
标题栏和控件字体复用宿主字体提供方；没有导入 Apple 字体。NSAppearance 提供已知名称、基本继承
和匹配；NSVisualEffectView 以实际透明像素和 mask 绘制 tint 后备效果，尚无跨窗口背景模糊、
完整 vibrancy、宿主主题同步。toolTip 仅保存可查询文本，尚无悬浮提示弹层。旧 NSAlert 工厂复用
已有模态循环，并保留旧接口的 1/0/-1 返回码；现代 NSAlert 仍使用 1000 起的返回码。

后续窗口曾触发 NSImage 解档缺失并退出。现已新增 NSImageRep/NSBitmapImageRep 的位图表示读取，
并把 NSImage 的 NSReps/逻辑尺寸接入已有图像实现。TIFF 读取为 Mine 独立实现的首帧、条带式、
未压缩 8 位灰度/RGB 子集，支持关联/非关联 alpha 和大小端；不支持压缩、平面式、分块、
其他方向/位深及 ICC 转换。探针核对像素、截断与压缩拒绝，另解码了 Open、AudioEffects、
SyncTracks nib 中的四份原始 TIFF。完整的这些窗口及后续媒体操作仍待验证。

上轮原版默认启动已越过 `setRestorable:` 阻塞，并显示专辑封面/元数据首次提示；私有 HOME
关闭提示后，原版 `VLCMainWindow` 可绘制播放控制条与侧栏容器，当时仍有空白和文字裁剪。
本轮已在该基础上完成上述布局修正与真实视频/音频路径，但所有窗口和交互仍未全面验收。
曾出现一次状态栏 `VLCNextTemplate` 图像加载失败，后续未复现；根因尚未定位，不能宣称已修复。
`MINE_TRACE_EXCEPTIONS=1` 记录被捕获的解档异常；`MINE_TRACE_FAULTS=1`、`MINE_TRACE_IMAGES=1`
可辅助定位实际崩溃。默认不输出这些诊断。本轮未重跑原生 macOS 对比，Mine 自测不代表原生等价。

上轮安装版实测显示主窗口及侧栏文字/图标；当轮完整构建和 CTest 2/2 通过，loader 验收共 293 项，
另有 19 个仅用安装后 SDK 重编的探针，共 21 次执行（含帧/展开状态跨进程写读）通过。
安装后的 OpenGL 探针也单独在 Mesa llvmpipe 上通过，覆盖 legacy、3.2 和 4.1 core 请求。
当轮原版 CLI、WAV 精确 PCM 和六种 I420 图案文件输出复测通过；这些历史结果不覆盖本轮
新增 NSOpenGL、AUHAL、媒体 ABI 和 event-pump 改动。本轮首轮常规构建、CTest 3/3
（含 301 项 loader 和 Pulse AudioUnit 输出）已通过；安装版 CLI、WAV、I420、H.264
49 帧以及用户 MP4 有声 GUI 完整文件运行也已通过。安装 SDK 探针另暴露退出后继续读取
Wayland 的竞态，`nextEvent` 已增加 stop guard。修复后的最终完整构建、CTest 3/3、
301 项 loader、30 个安装 SDK 探针的 32 次执行通过；最终安装媒体验收也通过。
此前暂存 GUI 的 SIGTERM 清理曾因 `NSRangeException: No matching observer registration`
异常退出。实际追踪显示 isVisible 观察者在 dealloc 中注销，而弱引用此时已为 nil。
现在以仅用于匹配的非保留地址确认登记，通知仍使用弱引用，自动清理和错误注销异常保留。
新增回归覆盖两种 dealloc 注销接口；同一路径的原版 VLC 已从退出码 134 改为 0。
这是 SIGTERM 清理的对比，正常菜单退出尚未验收。

剩余工作需按实际调用继续推进。

1. **继续验收呈现质量。** 2:1 位图快路径已改善实际提交率，仍需核对源帧是否按时呈现、
   排查残余抖动和其他缩放比率的成本，不以提交率或时间线推进率替代完整画质/节奏验收。
2. **验收音画与交互。** 默认 Speaker 与完整 GUI 文件播放已退出 0，仍需独立测量 AV 同步，
   验证 seek、pause、stop、正常菜单退出，以及其他窗口/格式。留意此前的间歇状态栏图像失败。
3. **补齐原生虚拟机界面对比。** 在同一版本 VLC、同一视频与可比窗口条件下检查布局、字体、
   控件、缩放和交互；本机验收不代表 macOS 外观或行为等价。Sparkle/Growl 绑定不代表其全部可选功能通过。

完整 GL/GLSL、一般 AudioUnit/AudioToolbox、硬件视频解码及所有 macOS 应用兼容性仍未实现。
本轮没有新的原生 macOS 行为对照；不能从一个样本推导所有媒体和播放器功能均已兼容。

## 已有实现与来源

Mine 已有的 CFRunLoop/NSRunLoop 共用调度、文本排版、文件面板、OutlineView、剪贴板、
屏幕查询、密码框、阴影、图像解码和 Wayland 绘制继续保留。这里没有把这些内容作为
待重写的空白。后续已实现通用 `NSSound` 播放、暂停/恢复、循环、设备/声道映射、静音、
复制和NSBeep，并有实际PCM与对象行为检查；当前验证范围以上方增量及对应证据为准。

新工具栏代码为 Mine 的 MIT 实现，接口行为依据
[Apple 的工具栏代理说明](https://developer.apple.com/documentation/appkit/nstoolbardelegate)
独立实现。桌面状态项通过 Mine MIT 助手动态链接宿主 KStatusNotifierItem 与 Qt 6，
来源和 LGPL 许可见 `THIRD_PARTY_NOTICES.md`。不包含提取镜像中的 Apple 系统库。

本轮其他框架和桥接代码也由 Mine 以 MIT 编写。桌面服务动态使用 Linux 发行版的
GIO/GTK/GdkPixbuf，图标仅在运行时读取宿主资源；来源与许可同样记录在第三方声明中。
XML 使用已有的宿主开源 libxml2，MIT 许可及来源已记录；没有从镜像复制 Apple 系统库。

本轮最终证据：`work/vlc-ui/final-ctest.log`、`installed-nsopengl-main-window-probes.json`、
`final-installed-vlc-integration.json`、`pv01-playback-summary.json`；视频输入和原版程序哈希均保留。
QtNetwork/CFNetwork 的代理导入、QtGui 的字体/文档类型、NSColorSpace、TIS、几何、CGColor、CoreText、Metal capture manager、DepthStencil、RenderPass、Sampler、Stencil、Texture、Vertex descriptor 和 CoreServices UTType 已越过，下一阻塞是 Parfait.framework 缺少的 `_NDR_record`（ordinal 10），退出 125；这不是编辑器 UI 已启动。下载器的真实 AVFoundation/AVKit
QtNetwork/CFNetwork 的代理导入、QtGui 的字体/文档类型、NSColorSpace、TIS、几何、CGColor、CoreText、Metal capture manager、DepthStencil、RenderPass、Sampler、Stencil、Texture、Vertex descriptor 和 CoreServices UTType 已越过，下一阻塞是 Parfait.framework 缺少的 `_alphasort$INODE64`（ordinal 10），退出 125；这不是编辑器 UI 已启动。下载器的真实 AVFoundation/AVKit
CoreServices 的 UTType 导入、AppKit `NSTitlebarAccessoryViewController`、QtNetwork/CFNetwork 代理、QtGui 字体/文档类型、NSColorSpace、TIS、几何、CGColor、CoreText、Metal descriptors、Parfait NDR 和 alphasort 已越过，下一阻塞是 Parfait.framework 缺少的 `_malloc_logger`（ordinal 10），退出 125；这不是编辑器 UI 已启动。下载器的真实 AVFoundation/AVKit
