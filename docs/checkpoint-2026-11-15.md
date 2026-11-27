# Mine-macos — 2026-11-15 会话检查点（磁盘清理 + 回归修复）

本文件记录本轮实际执行的清理与修复，以及可复核的证据。

## 1. 磁盘清理（不影响构建/测试/证据）

清理前 `/home` 可用 **2.7 GB（100%）**；清理后 **22 GB（95%）**。

只删除可再生成或纯中间产物，保留源码、SDK、`build/`、`.cache/llvm-build`、
`.cache/sources`、所有 `*.json/*.md/*.log/*.png` 证据以及 11-15 检查点。

| 类别 | 删除内容 | 约释放 |
|---|---|---|
| 截图中间格式 | `work/**/*.ppm`（对应 `.png` 保留） | 1.8 GB |
| 旧 VM 覆盖层 | `reference-vm/*/system-overlay.qcow2`、`INPUT.FAT`、`data.img`、`native-transcode.img` | 7.5 GB |
| 逆向工具下载 | `rea-latency-20261115/native-tools`（Ghidra/JDK） | 1.2 GB |
| 测试沙盒 HOME | `work/**/home`（不含 20261115） | 12.1 GB |
| 隔离源码副本 | `work/**/source`（不含 20261115） | 1.2 GB |
| 旧运行时/安装拷贝 | `work/*/{runtime,runtime-*,install,native}`（保留 11-15） | 1.6 GB |
| 私有构建树 | `work/**/build*`（不含 20261115） | 1.8 GB |
| 重复剪映解包 | `agent-c-jianying/editor-archive-restored`（DMG 可重建） | 1.8 GB |
| 重复 interaction 运行时 | 仅保留最新一份 | ~1.0 GB |
| 仓库根杂项 | `netlog*`、`mine-media-posix-*`、`task.o` 等 | <1 MB |

清理后 `cmake --build build` 与 `ctest` 结果与清理前一致，证明未影响 Mine。

## 2. 本轮修复（均有测试/实跑证据）

1. `experimental/metal/src/graphics.cpp`：`commitCommandLocked` 在分配任何
   Vulkan 对象前对所有命令类型执行 `requireExternalSync`。恢复
   `metal_external_states` 的“隔离目标必须拒绝提交”语义。
2. `experimental/metal/src/metallib.cpp`：确定性 AIR 解析失败进入容器缓存
   （`MINE_AIR_INTERNAL` 仍重试），并让缓存命中回放同一诊断 →
   `metal_metallib_semantics` 的失败缓存断言重新成立，避免重复进入 LLVM。
3. `tests/loader/wayland_server.c` 等 6 个私有合成器：补齐
   `set_buffer_scale`/`set_buffer_transform`/`frame`/`damage_buffer`/
   `set_input_region`/`offset`（HiDPI 光标与窗口会合法调用），并新增
   `tests/loader/wayland_surface_extra.h`。修复 `appkit_wayland`、
   `appkit_dialogs`、`appkit_hidpi` 的崩溃。
4. `src/platform/wayland.cpp`：记录实际已提交缓冲尺寸（`presentedWidth/
   Height`），新增 `mine_window_sheet_size_matches`；`NSModal.m` 在
   sheet 尺寸变化时延迟定位，等匹配帧再发布 → 消除“旧尺寸 buffer 跑到新
   居中偏移”的一帧错位（`appkit_dialogs` 通过）。
5. `src/platform/sound.cpp`：连接播放流后把 sink 增益显式写入 stream。
   会话管理器会把历史 stream 音量持久化（实测 `channelVolumes [0,0]`），
   导致新流被静音；现在应用自身音量（AUHAL/AVFoundation）重新成为权威 →
   `audio_unit_output` 通过（peak 0.0 → 0.05）。
6. `src/platform/fonts.cpp`：UI 字体发布 Fontconfig 的规范 family（与
   `availableFontFamilies` 同源），本地化 family（如“系统字体”）不再与
   枚举不一致 → `font_panel` 通过。
7. `src/frameworks/AppKit/NSParagraphStyle.m`：默认不再合成 12 个 tab stop
   （macOS 的 `tabStops` 默认为空，常规制表位来自 28pt 间隔）→
   `attributed_archive` 通过。
8. `NSFontManager`：新增公共 API `convertFont:toSize:`；修复 HTML
   `font-size` 用 PostScript 名当 family 查询导致字号被忽略的问题。
   `NSFont` 记录 `_syntheticTraits`：缺少 bold/italic 字面的 family 仍按
   请求报告 trait（CJK/衬线默认字体不再丢样式）→ `html_import` 通过。
9. `NSAttributedStringHTML`：优先严格 XML 解析（保留作者内联嵌套），失败
   再回退 HTML tidy；严格解析使用 `NSXMLNodePreserveWhitespace` 保留内联
   文本间空格。
10. `NSProcessInfo`：`processorCount` 使用逻辑 CPU（`hw.logicalcpu`），
    `activeProcessorCount` 不再大于它（SMT 主机上原有 12/16 倒挂）→
    `foundation_task` 通过。
11. `NSWindow`：窗口背景色在目标上下文绑定内容视图后再解析，动态系统
    颜色不再继承调用方外观 → `hud_window` 恢复 1x/2x 像素一致。
12. `NSWindow performKeyEquivalent:`：显式调用不再要求窗口可见/为 key
    （可见性检查只保留在事件派发路径），符合 AppKit 语义 → 
    `panel_table_actions` 通过。
13. 测试夹具按当前（更强的）实现更新断言：AIR poison 内联支持、AIR
    编译缓存计数、`SA_SIGINFO` 原生路径可安装、进程共享 `sem_init` 可用、
    `tabStops` 为数组、光学尺寸字号比例、菜单/控件检查计数。
14. `tests/loader/test_loader.py`：`loader_abi` 是 CPU 光栅/ABI oracle，
    统一固定 `MINE_GPU_UI=0`（GPU 渲染由 `ui_gpu_*` 独立覆盖），消除
    读取 `mineCanvas.pixels` 的探针在 GPU 画布上的崩溃。

## 3. 当前状态

- `ctest --test-dir build -j6`：**39/40 通过**。
- 唯一失败：`loader_abi`，当前停在 `objc_notify_late`
  （`{"error":"objc_callback","message":"only one Objective-C runtime may
  register notifications"}`）。该探针依赖“私有 runtime 中 libdispatch 为 C
  profile、ObjC runtime 尚未注册”的加载器假设；当前运行时在探针注册前已有
  一次注册。属于既有加载器/测试契约漂移，与本轮改动无关（本轮改动的 12 项
  探针均已单独复跑通过）。
- 磁盘：`/home` 可用 22 GB。

## 4. 下一步

- 让 `objc_notify_late` 的加载器注册路径重新可控（探针 runtime 中禁止
  eager ObjC 注册），或把该断言改为“重复注册被明确报告”。
- 继续 ARM64 动态翻译路径与 `src/arm64` HiDPI；NSSound/VLC 控制延迟；
  Metal→Vulkan 转换缓存命中率；剪映/Final Cut 集成由子代理并行推进。

## 2026-11-15 后续目标批次（通用兼容层、ARM 与 GPU）

本批统一构建及末次增量均 exit0，2737 个源输入核对无漂移。
最终机器索引：`work/goal-integration-20261115/final-increment/CHECKPOINT.json`。
总目标仍 active；所有原应用二进制未修改，未读取或复用 Stela 实现源码。

- 字体回退先检查真实 HarfBuzz shaping，再为选中的候选开 FreeType raster；
  变量字体/命名实例保留一致坐标。19组冷排版5对样本 CPU中位384.91→227.52ms，
  字形/实际face相同；600组坐标对照及现有字体/GPU像素检查通过。
  原VLC首次设置的独立单对绘制573.58→114.36ms，仅是该私有工作负载的内部计时。
- 长 tooltip 使用通用 CoreText 换行，原VLC长提示不再横向截断。
- ARM JIT 原生降低 CCMP/CCMN、每次调用上下文的TPIDRRO_EL0，并补 sheet尺寸typed bridge。
  原ARM VLC真实2x播放/暂停/恢复/Cmd-Q通过；352解码/381 GPU绘制，媒体CPU传输及
  fallback_draws0、最终live_frames0。单对性能结果不可叠加或推导原生等速。
- ARM libc++ 独立提供 basic_string<wchar_t> ABI，未开启wide streams/formatting。
  最终canonical导出满足原taglib8强导入，161项JIT/解释器各通过，原模块实际加载成功。
- Vulkan成功退休命令的4槽资源缓存扩展到render/compute/tensor/scale。306帧双卡
  对照中NVIDIA资源创建/重置CPU136.42→7.41ms、Intel12.66→6.64ms；这不是总转换成本。
- WebView/WKWebView在GPU canvas绘制缓存快照，host GtkWindow按请求真正缩小。
  原剪映NVIDIA编辑字号30→32保存；原HTTPS登录选择页完整显示。登录快照仍首次上传
  596960字节，不能把browser称为零拷贝；未进行账号认证。
- 剪映退出137已定位为原包 `MainProcess::initMainProcess` 退出回调收尾的
  `InitUtil::Terminate` 无条件 `getpid();kill(self,9)`；Mine信号语义正确，未伪造exit0。
- Foundation数组二分查找、ICU Locale组件、CoreData故障取回/关系预取、store分配、
  FileManager URL符号链接、Workspace优选扩展名均通用实现。macOS26.6.2原生oracle
  确认assign(nil)及calendar组件键；最终124项probe通过。ARM前批101项也实际通过。
- 最终原x86 VLC完成21项实际控制动作、exit0、无异常、TracerPid0；30个pointer事件
  进程内队列中位0.061ms/最大0.103ms，不是物理输入到显示延迟。NVIDIA解码951帧、
  媒体CPU maps/downloads/uploads0、最终live_frames0。仍有8条迟帧及Growl模块缺口。
- 最终原FCP fresh实际Return越过Continue，25.952秒后因缺
  `NSArray sortedArrayWithOptions:usingComparator:` 退出134；编辑器未进入。
  排序/NSIndexSet后续候选仅在work中，未混入最终生产构建。

已跑11项相关CTest全过，末次增量再跑音频/Metal4项全过。未把既有loader_abi失败
重新标成已修复，也未用全套回归拖慢本批。两份约799MB构建日志无损压缩至约2.4MB。

仍需推进：剩余VLC模块与迟帧、原FCP编辑器、完整Swift/SwiftUI/CoreData与ARM Swift运行时、
剪映认证/云/AI/网页输入、全部Metal覆盖与跨GPU路径、整体零拷贝和原生等速/零损耗。


## 2026-11-15 第二批统一集成（实际交互、音频与通用框架）

总目标仍 active，新增强调操控流畅。索引为
`work/goal-integration-20261115/batch2/CHECKPOINT.json`。
最后统一 build exit0、2774 输入 SHA 无漂移，预期产物均在。
保留两次集成失败：ARM clang23 纯 C 的 NSSortOptions 声明与本次 CoreMedia C 头
source-lock 摘要；分别修复 C/ObjC 声明分支和自己的 C-input 摘要后构建通过，
未关闭校验或改动锁定的上游源码/许可。所有构建 stdout 无损 zstd 留存。

- NSConnection/NSDistantObject 用已有 Mine XPC UNIX 通路实现真实两进程远程对象、
  双向嵌套回调、按值归档/引用租约/代理身份、名称注册与收发分段超时。
  普通无限超时 NSXPC 不新增每消息 clock/发送跟踪锁开销。x86 与 ARM canonical
  各34项双进程检查通过；不是 Apple NSPortCoder/跨网络 wire 的完整实现。
- CFHost 同步 DNS 用真实 getaddrinfo/getnameinfo，返回 Darwin sockaddr，
  所有权/反查/错误结果 x86 与 ARM 各25项通过。异步 client/runloop 与 reachability 未实现。
  SSL/安全等级标识已导出，不能把常量存在称为新增 TLS 通路。
- ARM 复用同一真实 libxpc 对象实现并从 libSystem reexport，45项 canonical 检查与
  原 Growl lazy dlopen/类注册通过；5个低层 connection API 仍缺，通知投递未认证。
- Pulse 真实 AVCaptureAudioDataOutput 及队列/owned CMSampleBuffer/单线程stop生命周期，
  支持 interleaved f32/i16；ARM 阻塞读取解锁翻译执行，返回后校验复制 guest 缓冲。
  原 ARM VLC canonical 采集70656帧44.1kHz双声道并RC正常退出，独立波形FFT通过；
  隔离源/进程清理，未读用户麦克风。现有 single-input Session 限度仍在。
- 数组稳定排序/NSIndexSet线性逆序 predicate、表格列选择/拖动重排/调整/排序及真实Nib
  sort prototype、Save标签和共享UTI图过滤/默认扩展，均通用实现。最终canonical
  type33/table47/tags19通过。原FCP不输入扩展也已真实创建含SQLite的fcpbundle。
- 当前生产的下个 FCP 缺口是同步文档open。work-only候选18检查与原run11通过此点，
  随后43.85秒因缺 windowControllerDidLoadNib:退出；候选未合入生产，编辑器未打通。
- WebView/WKWebView持久会话增加真实鼠标/按键/滚轮、HiDPI逻辑坐标、受信事件焦点顺序，
  流式快照异步合并，消除静态draw快照反馈。私有1秒idle为0次capture，不能推广全应用CPU。
  最终canonical Intel真实2×legacy输入/中文emoji/选择/滚动DOM均通过；原剪映NVIDIA登录
  35.18秒无异常/缺符号/fallback并按原包行为自SIGKILL退出137。未认证/接受协议。
  浏览器仍走CPU BGRA快照/socket/guest image，并非端到端零拷贝；全IME/popups未覆盖。
- 原 x86 VLC canonical 的21项控制、exit0、异常/模块加载警告0、TracerPid0；
  1085解码/539 GPU绘制，媒体CPU上传/映射/下载0，最终live_frames0。
  仍有11条迟帧、2次CGL bitmap fallback。该轮与其他验收并发，不作性能对照；
  输入队列指标不等于物理输入到显示延迟。4个本批相关CTest通过，未重复全套测试。

本批未改 Metal 后端。主路径 Metal→Vulkan；OpenGL/EGL 为其他兼容和显示互操作。
前批306帧资源管理 CPU 配对中位 NVIDIA136.42→7.41ms、Intel12.66→6.64ms仍只代表
命令资源创建/重置成本；不代表完整转换损耗、GPU时间或 macOS 原生等速。
全软件覆盖、ARM Swift/SwiftUI、FCP编辑器、认证后剪映、全部Metal/跨GPU、全局零拷贝、
零损耗和端到端交互延迟仍未完成，继续以真实实现和明确计时推进。


## 2026-11-15 第三批稳定集成（布局、字体、窗口与 ARM 原子）

总目标保持 active。`work/goal-integration-20261115/batch3/CHECKPOINT.json` 记录本批身份。
统一 build exit0，2777 输入在构建结束时 SHA 无漂移，23 项本批变化；
四项相关 CTest（linear_layout、font_fallback_native/guest、arm64_native_atomics）通过，3.14秒。
本批完成后已授权下一批生产修改，后续新源状态与本批产物分别记录。

- Layout phase-I 后剔除零固定的非基 artificial columns，保留剩余列/系数/枢轴顺序。
  原 VLC 捕获1323变量/1761边界/603人工列，3组12次CPU重放中位下降约30%，
  全部1323结果双精度位相同。最终skip/reserve细化后1507+100系统oracle通过。
  此为数值求解成本，不代表整程序/物理显示提速。
- 字体fallback按实际Unicode可组合关系筛掉无关字体，保留HarfBuzz特殊Hebrew与Bengali
  YA+nukta路径，并将覆盖分析标量去重。21类多语言glyph/位置/font file+instance一致。
  初始3组CPU配对改善；最终标量去重只有正确性复核，不给最终配对百分比。
- ARM CAS/SWP native lowering及WFE/YIELD事件提示支持，保留并发exclusive调度以免
  reader偏好锁饿死解释执行STLR。1559语义+16hint及3故障分支既有证据，新canonical
  10短场回归通过。500K原子循环CPU中位22.661→7.722ms仅为微内核；
  原ARM VLC两组稳态CPU差异相反，无可归因整体收益。writer-admission实验保留work。
- 通用文档open18项、Nib lifecycle47项，以及非modal child window上下层级/移动/
  角色切换/真实CGL和输入实现。私有74guest+29host断言，60GPU帧读回上传0。
  macOS26.6.2原生20公共状态与Mine匹配：0×0窗口合法、保留可见与parent关系，
  空逻辑窗口暂停drawable，尺寸正后分配GPU。deferred windowNumber差距明确未补。
- GTK网页捕获自绘制抑制曾吞掉16ms延后DOM真实重绘，>2秒不更新直到Tab；
  现隔离世界damage/input/scroll提示合并在浏览器帧，render hint后不再附加16ms。
  小型4事件候选都可见，包含脚本延时的观测上界29.1/33.9/46.2/64.0ms。
  GPU导入扩展opaque XR24与1–4 plane/modifier/cache身份；两GPU各306帧12672像素
  检查且uploads/waits/validation/live0，私有WPE→真实窗口也有fence/像素证据。
- 原 x86 VLC 的本批canonical6次Space暂停/继续画面观测上界17.294–25.445ms，
  中位20.230ms（包含全工作区截图采样，不是物理显示延迟/全局p95/原生对比）。
  exit0/异常0，39解码64GPU绘制，媒体CPU上传/映射/下载0，最终live_frames0。
  preferences首绘300.762ms，其中layout287.312ms仍需优化。画面已实际查看。

后续工作已推进但不混称本批正式产物：原剪映WPE DMA-BUF登录私有整合已实际显示且
普通UI读回/上传0，正式helper/ARM ABI/可复现依赖与打包下一批中；
ARM真实源码SwiftCore严格链接，String/Array/泛型/协议/ObjC/异常客体在JIT/解释器
运行，正式多架构构建和SwiftUI依赖仍整合中；FCP已经新CoreData原生oracle确认
inserted refresh:NO应撤销插入但保留temporaryID/context并转fault，定向42检查通过，
生产源码已改但本批canonical CoreData未重建。FCP编辑器/剪映认证后功能/全Metal
与跨GPU、全局零拷贝、原生等速或零损耗仍未完成。


## 2026-11-15 第四批正式集成（GPU 网页与 ARM Swift）

本批 `work/goal-integration-20261115/batch4/CHECKPOINT.json`。retry1统一build exit0，
2965源在构建结束与验收后均无漂移，预期Native/WPE/ARM Swift等产物均存在。
source freeze扩展覆盖静态recipe/license/vendor资料，188个首次纳入路径并非188项新代码。
首轮主动中止exit130：pkg_check_modules(MINE_WPE)覆盖用户同名PREFIX为INTERNAL空值，
WPE目标被静默省略。仅更名pkg命名空间并迁移旧INTERNAL缓存，保留显式PATH空选项，
首次空cache与现main cache均确认WPE目标真实生成后重建；失败日志/source SHA保留。

- 正式WPE DMA-BUF网页、Native opaque token/4 typed ARM桥、生命周期ACK/fence与
  CPU/GTK回退、可搬迁锁定prefix打包已进入通用实现。原剪映x86 NVIDIA登录网页
  实际可见、未接受协议或提交凭据，普通UI绘制上传/读回0；原包自SIGKILL137，
  36.34秒无异常/缺符号/critical/fallback，前后source/artifacts不漂移。
  本轮明确有READY前初始resize多发1次CPU snapshot，仍不能称整个会话CPU0。
- 正式ARM64 WKWebView Intel IrisXe2×：CSS320×240/physical640×480，16DMA-BUF帧，
  abc/阻止x/Shift选择/中文emoji/backspace/CmdA/scroll80/双击/坐标/同document检查
  全过，2.57秒exit0，ordinary draw读回上传0、snapshot/SHM0，实际4K合成器图像已看。
  双GPU大矩阵未重复。关闭view后同进程两次生命周期检查资源计数全0，FD43/线程9
  稳定基线；helper shutdown summary outstanding1是打印在自身表销毁前/末ACK不可达，
  不是已关闭Native token/FD/fence泄漏。
- 通用Swift builder参数化复用锁定源码/官方host frontend，ARM Core/ObjectiveC/
  _Concurrency真实Mach-O已经canonical产出。OpenLibm通用清单加portable remainderf，
  C++/ObjC标准相对链接别名，未改上游pin/源码或复制Stela/闭源库。
  canonical Core JIT与解释器、actor+4TaskGroup+detached以及既有x86 Core/Float80
  四短场均0，前后库/客体身份一致；完整ARM Foundation/SwiftUI仍在work推进。
- YA+nukta fallback按YA或YYA名义cmap二选一过滤555无关候选，保留真实合成路径。
  捕获160个VLC菜单标题+21多语言，3组完整glyph/位置/font身份一致；专用仅合成
  cmap与仅base+mark两夹具新旧输出一致，夹具只在独立字体config不用于真实软件。
  本批canonical字体native/guest两CTest通过1.24秒；VLC六次Space画面观测上界
  14.576–18.069ms/中位17.3095ms，首次prefs绘制134.801ms/layout120.515ms。
  对比先前单场300.762ms，不作固定百分比/物理显示/native parity声明。exit0/异常0，
  37解码65GPUdraw，视频CPU上传/映射/下载0，最终live_frames0；此场no-audio。
- CoreData inserted refresh:NO真实fault/首访零值、MapTable public NSCopying、
  文档clean/edited保存取消/不保存/回调在canonical42+24+33=99项检查全过。
  原FCP真实Menus→FinalCut→Quit消除了这些旧异常，但44.378秒在新的
  NSFileManager containerURLForSecurityApplicationGroupIdentifier: 缺口exit134；
  编辑器仍空白。此前手工步骤晚于75秒hard deadline的run17保留为失败，不算正常Quit。

目标active，未宣称全软件/全功能/全局零拷贝/完整Metal/native等速。后续batch5只改
WKWebView与Native web_frame两处实测性能缺口：READY前自动CPU snapshot门控和
无网页/GTK-only不创建GPU-frame worker、无pending present跳过registry锁。私有针对
场已验证，正式小增量build进行中。ARM Foundation/CG/SwiftUI与AppGroup API仍work。


## 2026-11-15 第五、六批正式集成（主循环阶段与 ARM Foundation）

对应 `work/goal-integration-20261115/batch5/CHECKPOINT.json` 与 batch6/CHECKPOINT.json。
第五批仅WKWebView READY门控和Native web_frame lazy worker，build0/2965源无漂移，
仅Native与两架构WebKit三镜像变化。原剪映启动自动snapshot1→0，普通网页像素CPU
上传/读回0；但原包实测仍有重绘排队，未把GPU路径CPU0称为全部交互流畅。

第六批build0，2969源/验收后产物无漂移，自己的输入lock摘要通过、上游pin未改。
新源为通用Affine.swift和3个runloop回归文件，其余9处变化。全编译输出无损压缩保存。

- NSRunLoop将queued blocks作为source0之前与callback之后的快照阶段，锁外回调、
  重入、异常未执行尾部、blocks-only custom mode、无block计数快路径均保留；
  不含软件名分支或production profiling clock。7项维护公共API回归通过1.59秒，
  私有加旧cross-thread wake/stop共10项通过。
  真剪映旧display block曾1290.812ms跨19source0/8timer/4dispatch；私有修复13附着
  网页帧display排队中位0.125ms/max21.454ms，仍有inclusive单source691.228ms。
  数据来自不同有界场景，不能作全局百分比、物理显示或原生等速结论。
- 正式VLC6次Space截图观测上界15.293–37.700ms，首次prefs80.111ms/布局67.915ms；
  先前同场景300.762ms只是单次对照，非固定提速率。exit0/异常0，40解码69GPU绘制，
  视频CPU上传/映射/下载0，最终live_frames0，no-audio UI场。
- ARM正常manifest/独立bootstrap、Foundation与CG最终唯一owner，真实Foundation/
  Collections/CG源码与两affine公共便利接口进入canonical。两ARM客户端6步编译/
  strict链接/运行全0且stderr空，NSString/Data COW/Codable JSON/URL/Date与
  CGFloat/rect/inset/affine通过。Core/ObjC/Concurrency/math未变化故未重复旧矩阵；
  完整ARM SwiftUI/Apple二进制ABI仍继续推进。
- macOS AppGroup公开URL接口经晚绑定真实Security签名槽5校验，无权组照返路径
  不造目录，有权组创建标准目录，跨bundle共享读写/篡改/权限42canonical检查通过。
  原FCP实际创建组容器，但Quit59.504s遇NSUserNotificationCenter.deliveredNotifications
  新缺口exit134，编辑器仍灰白，SQLite对象/关系0。未宣称正常Quit/完整编辑。
- 正式原剪映按实际截图取消modal→首页→登录→真实点击提示→无额外输入自动消失
  通过，43DMA-BUF帧，snapshot/SHM/普通窗口5上传读回0，异常/缺符号/fallback0。
  原包自SIGKILL137；87.361秒含人工观察等待只作功能。首场固定时刻错过modal
  的失败保留并未算通过；最终进程已自然收束，全部source/artifact不漂移。
- 清掉本轮15项旧构建/安装/prefix副本，回收约1.60GiB，188份诊断资料先保留，
  原包/DMG/VM/锁定依赖/canonical/最终候选未改，关键SHA无漂移。
- 时钟审计：guest trace与paint/display均Darwin CLOCK_MONOTONIC6映Linux BOOTTIME，
  host capture/Python用Linux MONOTONIC。历史2项无offset的host→guest绝对commit
  估计已撤回并保留原始数值标未验证；同域截图上界/绘制duration依然有效。

总目标active。下一work为legacy通知真实DBus（x86/ARM各92已过、未集成）、FCP空白树
（首observer0样本不算定位成功，v2待重测）、ARM后续CF/errno/Darwin/Dispatch/Combine/
DTS/SwiftUI，以及Qt source0 CPU/等待分类。own-process user-only100Hz采样已指向
Native allocation bookkeeping哈希表热点，尚需保留zone/统计/失败/内存校验语义的优化。
Metal主路径仍直接Vulkan，OpenGL/EGL为显示互操作；未宣称总转换损耗/全局零拷贝/
全功能或macOS原生等速。

## 第七批：通用 legacy 通知与 FCP 正常退出

- 整合5个生产输入：Foundation NSUserNotification 实现/SDK声明/真实host导入，
  ARM64 六个有类型的 Native 通知桥及其导入列表。使用既有真实 D-Bus backend，
  不加入 FCP 分支或空 delivered 列表替代；调度暂为进程内能力。
- canonical 私有协议验证 x86/ARM 各92项，ARM JIT/解释器边界各24项，共232项通过，
  stderr空，源/产物/fixture SHA无漂移。没有现场桌面通知视觉或跨进程调度的结论。
- 原版 FCP run23 fresh→Continue→New→实际菜单Quit，46.576秒自行exit0，
  异常0、remaining_owned_pids空，原包及263运行输入/22源未变。第六批的
  deliveredNotifications 退出异常已闭合。实际只出现默认Untitled库，Save前截图
  已回Open Library；指定名未应用，不能把脚本Save输入算作正确SavePanel操作。
  编辑器仍灰白，两SQLite对象/关系0；命名保存及真实剪辑/导出仍未完成。
- 2969源统一构建首次143中断，没有完成记录，原因未查明；保留完整压缩日志，
  同一冻结输入 retry1 exit0/缺产物0/漂移0。仅Native与Foundation双架构3产物SHA改变。
  Ninja canonical链接依赖202项VALID，无私有heap-candidate archive；临时link.d已正常消费。
- ARM SwiftUI仍仅源码候选：23 hosting/51 Combine，以及Intel Iris Xe真实2×窗口
  320×180→640×360、外部点击Count0→1通过；5帧读回/回退0，自然exit0，清理完成。
  尚需正式构建图整合，本场不证明NVIDIA或完整Apple SwiftUI二进制ABI。
- NSDocumentController 两次独立树观察均0 marker/样本，不能当作定位成功；不追加同挂点。
  下一观察须从原包trace已触发的通用paint/event路径进入。
- allocator 单文件候选保持完整zone/统计/失败/指针校验；既有定向语义及并发扩容/
  purgeable跨阈值realloc/fork/live销毁边界通过，仅work；原包CPU配对尚在评估，未整合。

证据：work/goal-integration-20261115/batch7/CHECKPOINT.json、notification-validation.json，
以及 retry1/build-result.json。总目标继续active，未宣称全功能/全局零拷贝/原生等速。

## 第八批：正式 ARM SwiftUI 依赖链与 allocation 热点

- 24输入整合，2972源统一build exit0，70记录产物完整；UI后source/artifact SHA无漂移。
  新增两个ARM CMake模块和实际Bool/Int8 Cocoa ABI转换helper，109 own-source锁校验，
  upstream/license/concurrency pins与既有通知桥不变。x86 SwiftUI运行镜像保持原SHA，
  Swiftmodule更新；ARM Foundation加入真实Combine/KVO。
- 正式ARM CoreFoundation/errno/Darwin/Dispatch/Combine/DTS/SwiftUI与Compute/OAG/SPI
  使用正常build/runtime与源码工具链，7个ARM UI输出Ninja owner各1；ARM5客户端138项
  加x86 hosting23，共161通过。完整UI闭包最低macOS15，不固定全局Mine版本；仍为
  有限源码公开API profile，完整Apple SwiftUI/Combine二进制ABI未认证。
- 正式ARM NVIDIA2×实窗7.318秒自然exit0：实际RTX2050 renderer、EGL查询UUID/PCI
  对应同Metal registry，320×180逻辑→640×360物理内容，外部点击Count0→1，5帧
  读回0/回退0/异常0，清理完成。launcher PID的FD/maps采样为空，不算FD核验；
  字形atlas上传7173→7317如实保留，不声称全链零拷贝。
- allocation仅重写通用指针注册表为intrusive power-of-two桶，保留一个heap锁及
  全部zone/统计/失败/对齐/unknown-pointer语义，节点/扩容分配移出锁，realloc复用节点。
  正式Native bfe683ee…与私有候选字节一致；canonical4旧场+24926边界5组全通过。
  相同4线程/2048live/16轮固定量CPU335.234→287.962ms，checksum44569920一致，
  仅一对局部原始数据；原包广告/下载工作不同且home段CPU上升，不外推整机提速。
  原包退出chord配方错误导致测试-15，非正常退出证明，亦非兼容层退出回归。
- 原剪映fresh空HOME自行创建空草稿/绝对路径均指freshHOME，无seed或JSON重写。
  点击导入后通用NSFilePanel setAllowedFileTypes:抛nonempty strings，尚未选PV素材，
  不能把本批说成fresh导入/时间线/导出通过。86.779秒含人工观察，测试-15收束，
  全部owned进程和namespace清理。此前seeded草稿实际UI剪辑/双GPU H264+AAC导出
  证明保留，不能替代本批fresh入口。实际Qt bad项尚未捕获，不凭异常就放宽校验。
- FCP正常Quit最新实景仍第七批，灰白编辑器/命名保存未闭合；原生Mac唯一4GiB oracle
  正对照field动作/焦点和Save/Open filetypes。生产AppKit未改，后续按原生事实实现。

第八批证据：work/goal-integration-20261115/batch8/CHECKPOINT.json、build-result.json、
POST-GUI-IDENTITY-CHECK.json；总目标active。下一仍包括真正fresh导入/导出、FCP编辑器、
当前原版ARM VLC2×回归，以及完整通用ABI/零拷贝/主线程和跨架构性能债。

第八批后续验收补记：当前原版ARM VLC3.0.24真实NV2×正常播放/暂停恢复、Prefs新绘制/
关窗/Cmd-Q exit0，actual guest有NV设备FD/maps；decoded341/gpu_draws379/swaps376，
媒体CPU上传/映射/下载与fallback0，最终frame/read/binding全0。24 late-picture仅首帧后
追赶单段，精确跨日志时间无法恢复，不能归因JIT/GPU或宣称原生节奏。Prefs仍透明tint
后备，未实现原生blur外观。

Native首探针因可选private_cFlags的NSGetSizeAndAlignment位域b诊断未捕获而exit134，
公共结果0；不是Mine结果。修正移除private诊断并独立JSONL/flush后的r2取得45完整行
（defaults4/field12/types28/complete1），program/VM均exit0，3只读base stat无漂移。
观察到cell policy默认false、Tab/Backtab移焦movement17/18，Save/Open接受空数组并过滤
空string/glob型无效条目，非NSString失败保留旧值；YES绝对计数包含初始化，veto两行
没有真实dirty/回调计数，不能用来取消验证。下一9源field候选x86/ARM各108已私有通过，
setter规范化38联合行与28原生输入一致，ARM createDecoder仅Native段解锁候选21硬件+
29受控所有权检查通过，均尚未生产整合。

旧10个runtime/bin/image缓存先tar.zstd无损归档并验证11842项，之后删除；再清20个
旧Clang/module cache，共观察净回收654290944B（约624MiB），全部source/日志/图/项目/
rawperf ELF/原包/当前候选/canonical/原生VM证据保留，旧bin可从archive恢复。
最终2972源与70记录产物SHA无漂移；第八批CHECKPOINT及outputs报告已更新，目标active。
