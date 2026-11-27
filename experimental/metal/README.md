# Mine 自研 Metal 翻译实验模块

正常构建整合候选已通过36/36 CTest与421个loader用例，并保留现有MSL向量分量/swizzle支持。
正常安装prefix上的Intel/NVIDIA真实MTKView直呈现、CPU椭圆mask完整像素合成、再GPU呈现
均通过；正常GPU路径前两帧CPU传输为0，CPU fallback只显式晚读回一次393216字节，
同步状态检查/输入身份/validation与六类资源退役均通过。依赖的来源、完整commit、许可证、
相对安装RPATH与重建命令见third_party/dependencies.lock.json、third_party/REBUILD.md。
这是打包与packed GPU图像路径的验收；不代表NV12视频零拷贝、完整Metal或原编辑器已运行。
新记录见[正常构建GPU记录](validation/2026-11-09-normal-gpu-interop.json)，后文保留既有实验历史。


NVIDIA RTX 2050 已在重启恢复驱动后通过 **12/12 Release CTest，无跳过**，包括
AIR、metallib、MSL 图形、纹理及分支回归。两项 MSL 图形测试改为使用已有的厂商选择
设置，继续拒绝 CPU 设备；原先写死 Intel 的失败保留，像素预期和容差未改。
同一候选的两项 Iris 图形回归也通过。原生 Wayland Vulkan 呈现120帧后正常退出；
私有 MTKView 探针确认 Metal 和 UI 均在 NVIDIA 绘制，两帧窗口各98,304像素完全匹配。
详细范围及原始证据见 [NVIDIA记录](validation/2026-11-09-nvidia.json)。
当前 MTK 呈现仍含 CPU 读回/上传；零拷贝是待完成要求，正在私有节点实现，不包含在
上述通过结论中。原版 VLC 已另在 RTX2050 上通过用户视频的361帧 NVDEC 硬解、
GPU 呈现及声音比对，正常退出，应用字节未改；使用私有 MIT VA-API 适配库和独立
配置，默认启动脚本尚未切换。解码后仍有 CPU 传输，逐帧节奏/音画同步未证明。
原版剪映/FCP GPU 及完整 Metal 尚未验收。

最新统一 Release 验证：**11/11 CTest，无跳过**；独立安装及纯 C 消费程序通过。
AS2/CFG、MSL 两个离屏图形夹具与原有 GPU 回归在同一构建通过。结果、依赖边界和
完整后测样本见 [最新统一记录](validation/2026-11-08-unified.json)，下方旧记录保留为历史。
后测只比较同一自写 VS+FS pair：32 对请求的 fresh-library API 中位 161.8575 微秒，
缓存请求中位 0.1915 微秒，后者不再 parse/lower/validate；这不是应用/GPU 执行速度或
与其它译器的比较，也不是整个系统完全隔离的计时。

本目录保留独立 Linux C ABI 构建，并已在本次候选中接入 Mine 正常 CMake 构建/安装。
目前实际路径是 `.metallib`/LLVM/AIR → Mine 自有 SSA lowering → 二进制 SPIR-V → Vulkan
compute；新增独立 `mine_msl` 将已明确的自写 MSL vertex/fragment 子集直接编译为
二进制 SPIR-V，并以离屏 Vulkan 图形测试验证。它尚不提供 macOS Metal.framework、
完整 MSL 或 CAMetalLayer/Wayland 呈现，不能据此宣称剪映已经可运行。

代码和自写测试采用 MIT。LLVM 负责通用 IR/bitcode 解析、分析和函数/CFG 操作工具；SPIRV-Tools
负责校验。没有使用参考 Metal 项目的实现、着色器或测试夹具。依赖及完整许可证
见 [third_party/NOTICES.md](third_party/NOTICES.md)。

## MetalFX 时序重建

`MTLFXTemporalScaler` 在 Vulkan 上读取本帧颜色、深度和向后运动矢量，按抖动偏移重建当前像素。
同一绘制通道在 GPU 上重投影上一帧，用深度差拒绝遮挡变化，并把颜色和深度写入交替复用的历史纹理。
每个 scaler 复用两组历史纹理，同一设备上的相同输出格式共用流水线。正式路径无需 CPU 像素拷贝或读回。
`reset` 随提交生效，丢弃未提交的命令缓冲区时会保留已提交的历史。

本实现接受线性 RGBA8/BGRA8 或 RGBA16Float 颜色，Depth32Float/R32Float 深度，
RG16Float/RG32Float 运动矢量。支持动态有效输入区域、反向深度、手动预曝光和可选的单像素曝光纹理。
单轴放大倍率最高为三倍。自动曝光、reactive mask 和 `MTLFence` 尚未接入，Apple 的重建画质也仍需对比。
公开行为参考 [MTLFXTemporalScaler](https://developer.apple.com/documentation/metalfx/mtlfxtemporalscaler)
与 [motionVectorScaleX](https://developer.apple.com/documentation/metalfx/mtlfxtemporalscalerbase/motionvectorscalex)。

## 已实现的效率措施

- `mine_air_library` 保存不可变的已解析 IR/参数信息，编译不同入口时复用。
- 自有 bounded `.metallib` 读取器按 section/tag 范围选择入口，AIR 解析按 payload
  span 复用，别名指向同一模块时只解析一次。没有扫描 magic 猜 shader 边界。
- 直接生成二进制 SPIR-V，返回内存中的 words 和字节数。无 GLSL 中转、shader
  编译子进程或中间文件；测试可另写文件交给独立验证工具。
- 同一库的入口和 local-size 缓存已校验的不可变代码。模块独立拥有引用，库销毁
  后仍可使用；不对未通过校验的模块返回成功。
- Vulkan 设备、队列、命令池、fence、共享缓冲区和 descriptor group 持续复用。
  流水线键包含完整代码字节、入口、绑定信息和 local-size，设备内精确比较；
  驱动生成的 `VkPipelineCache` 按显卡、驱动和缓存 UUID 保存到 XDG 缓存目录，后续进程可复用。
  图形缓存由现有后台线程批量落盘，`MINE_VULKAN_PIPELINE_CACHE=0` 可关闭磁盘缓存。
- 冷转换的 SPIR-V 校验按内容精确记忆：同样字节的模块（不同源码文本、注释或格式
  变化常产生相同代码）不再重复 validate；命中前逐字节比较，哈希碰撞不会放行未验证
  模块。`mine_msl_metrics.reserved` 报告本次是否复用校验结果。
- `mine_msl_compile_stage` 只在缓存表操作期间持有库锁；codegen 与 validate 在锁外
  进行，同一库不同 entry 的翻译可并行。校验器上下文用池化而非全进程互斥。
- 一批 dispatch 只提交并等待一次。用 AIR read/write 元数据检查缓冲区和图像间的
  RAW/WAR/WAW 依赖，插入必要的 compute barrier；独立缓冲区任务不强加该 barrier。
  当前按整个资源判断，尚不细分互不重叠的绑定范围。
- 共享缓冲区只映射一次，计算前后不做整块 staging 拷贝。当前只支持
  host-visible coherent memory，尚不支持 private/device-local buffer 模式。
  新增图像采用 optimal tiling，上传/读回经过显式 staging 拷贝，不能把这项
  buffer 优化描述成图像 zero-copy。

## 独立 MSL 源编译子集

`mine_msl` 是自有 MIT lexer、parser、不可变 typed AST 和直接二进制 SPIR-V emitter，
带宏和头文件的源码使用 Clang 23 在内存中预处理，展开的 token 直接进入 Mine 的类型检查器。SPIRV-Tools 验证生成的模块。
一份源码解析一次，公开 entry/stage 查询；每入口新模块校验后以不可变共享 payload 缓存，
并发 cache hit 可复用，module 可超过 library 寿命。接口在 `include/mine_msl.h`，
仅 12 个 `mine_msl_*` C 导出，resource 32 字节、metrics 32 字节。

当前子集还包含 int/uint 标量与向量、位运算、if/for/while/do-while/switch/break/
continue/早返回、三元、discard_fragment、texture2d/2d_array/3d/cube 采样、更多
GLSL.std.450 内建与导数、向量动态下标、多渲染目标。这些都由真实 GPU 像素 oracle
回归覆盖（`mine_msl_features_test`）。VS buffer set0 / FS buffer set1 各自独立；
这与 compute texture set1 属于不同 pipeline 的 ABI。自然 Metal 成员 offset/stride 显式
反映到 SPIR-V；坐标采用一次 vertex Y 翻转和 Vulkan 正高 viewport，不做错误的 depth
范围重映射。textures、samplers、控制流、helper、half/int 等仍未支持，详见
[MSL-SUBSET.md](MSL-SUBSET.md)。不通过名字/hash 选择 shader 或返回空成功模块。

公开 CMake 注册 CPU 47 检查和两个独立 64×64 Iris 离屏图形 oracle；夹具均由项目自行
编写，原应用 shader 不进入源码、夹具或安装资产。现有 `MINE_METAL_GPU_TESTS` 选项
控制硬件测试；本轮显式选择 Intel Iris Xe。应用原始输入的历史只读编译记录不是完整
应用运行证明。

新增 `mine_msl_phase_benchmark` 仅测同一个自写 VS+FS pair：进程内首请求、暖态
fresh-library 编译与已缓存 library 请求；分别记录 parse/lower+emit/validate 与 API wall，
每种模式逐字节检查相同输出，不用不同工作量拼接速度比，也不把缓存模块的原始
`parse_ns` 重复收费。GPU 执行不在这些时钟内；历史 benchmark 未重跑。

## 嵌套共享合流

本阶段在 AS2/保守浮点冻结节点上增加通用、无环的嵌套 selection 结构化。
多个条件头共享同一后支配块时，为内层建立独立 merge，重映射边并保留 PHI 值；
不是把原 SPIR-V 校验错误改成更早拒绝。仅编译缓存未命中时临时克隆目标函数
及其外部声明，原 library 不变；命中仍复用不可变的已校验代码，不重新解析整库。

算法从最深的 dominance-closed 内层开始，用 LLVM 的通用
[SplitBlockPredecessors](https://github.com/llvm/llvm-project/blob/llvmorg-23.1.4/llvm/include/llvm/Transforms/Utils/BasicBlockUtils.h)
分离内层前驱并维护 PHI。每轮重新计算 dominance/postdominance，要求新 merge
确为内层的立即后支配块，且共享 merge 数量严格下降；最后重新验证 LLVM 和 SPIR-V。
无环但交叉入口/不能如此分离的图仍非支持范围，循环、switch、helper 函数和全局资源
也未因此得到支持。没有启用一般优化管线或放宽 SPIR-V validator。

自写 3 路、4 路多层、4 路兄弟分支夹具分别合流整数和浮点 PHI；真实 Iris Xe
在 local-size 8/16 的六次 dispatch 上逐位匹配独立 CPU 结果，所有分支、guard、
只读输入不变、缓存、原库其它入口和 module 跨库销毁寿命检查共 **2,387** 项通过，
synchronization validation 0。原 AS2/fast 节点同三份 LLVM 的真实校验失败作为负控保留。
该阶段私有 Release 的 8 项 CTest 无跳过全部通过；没有重跑历史性能 benchmark。

对同 50 个真实原库的只读重审仍为 prepare **30 条/22 个独立 AIR**，lower 从 0
推进到 **1 条/1 个独立 AIR**：`deflicker/kernel00`（输出 1,084 字节、原 validator
通过）。没有保存原 shader body/bitcode/SPIR-V，也没有执行该原 kernel；不能据此
宣称剪映可运行或画面正确。其它阻塞按真实 opcode/intrinsic 记录。

## AS2 与保守浮点

前一 AS2/fast 私有冻结阶段的 Release 构建与 7 项 CTest 已通过；本轮已整合该源码。新增仅限 `air.buffer`
的 AS2 只读 i32/f32 标量访问：必须声明 `air.read`，实际使用只能是可解释的 stride4
GEP/普通 load；写入、指针逃逸、其它地址空间、struct、未使用且不能推断的 buffer
仍拒绝。映射使用原 StorageBuffer ABI 和 NonWritable，不改成猜测的 uniform layout，
也不改变资源所有权、绑定表或 host API。

在既有算术/数据访问子集内，LLVM fast-math flags 采用保守严格执行：保持原操作序、
NoContraction，不做 reassociation、近似函数或 reciprocal 替换。未知 intrinsic 仍拒。
自写真实 Iris Xe 检查覆盖 9 个 flags 模式、有限输入、guard、只读参数不变和专门
区分 FMA 的取消案例，共 687 项；所有模式得到相同严格 SPIR-V，sync validation 0。
编译器原 fast 负控更新成严格字节相等正控，纹理原 fast-read 负控同样更新；原像素、
guard 和其它拒绝断言均保留，65/56/7233/三轮6256回归全部通过。

该阶段真实原始库只读重审的 prepare 从 0 推进至 30 条记录（22 独立 AIR），当时 lower 为 0。
下一阻塞包括 shl、未知 intrinsic、loops、undef、switch、shufflevector，以及一条合法
LLVM CFG 的共享 merge 结构化缺口；该条保留真实 SPIR-V 校验失败，不通过更早拒绝
或放宽验证冒充支持。没有原始 shader body 作为产品/测试输入，也未执行原始 shader。

## 二维纹理新增范围

新增 `texture2d<float, read/write>` 的整数坐标 float4 读写、uint2 grid、固定向量
构造/算术，以及独立的 40 字节 resource 查询接口。原 24 字节 buffer getter 和
buffer group 入口保持；buffer 使用 descriptor set 0，texture 使用 set 1，两个
命名空间的 index 0 可以同时出现。首个图像格式明确限定为 RGBA32Float、单 mip、
单层、单 sample，不接受其它像素格式或静默转换。

Vulkan 图像创建前检查实际 format features、format/extent/descriptor limits；
图像布局转换、CPU staging 传输和 RAW/WAR/WAW 依赖均显式处理。group 保留图像、
buffer 和流水线，资源保留其设备。sampler、过滤、half/int texture、array/MS 和
非零控制模式仍不支持。两个 intrinsic 尾部只接受观察到的 read `(0,1)` 和 write
`(0,2)`；这只是已观察的控制/访问标记，不能据此宣称完整 AIR intrinsic 规范。

私有固定源的真实 Iris Xe 验证已通过 7,233 项检查：23×13 图像、19×11 活动范围、
90 个 guard pixels，逐浮点位比对、多 dispatch 图像依赖及客户端句柄释放后的
资源寿命均通过，同步验证错误 0。旧 AIR 65 项和 buffer runtime 6,256 项回归通过。
本轮干净 Release 构建、CTest **6/6 无跳过**和独立安装均已通过；安装版纹理同样
通过 7,233 项检查。C 消费程序验证了 24/40 字节布局，三个库已定义导出均为
`mine_*`。记录见 [validation/2026-11-08-texture.json](validation/2026-11-08-texture.json)
及项目 `work/metal-texture-release-private/`。此次未重跑独立性能 benchmark，
下方历史计时未替换为新的速度承诺。

同步遵循 [Vulkan 规范](https://docs.vulkan.org/spec/latest/chapters/synchronization.html)；
实际测试开启 Khronos synchronization validation。

## 已验证的范围

私有源验证节点包含 65 项编译器检查，以及 Iris Xe 三轮各 513 项真实 GPU/CPU
逐位比对。新增持久后端检查连续 16 次有数据依赖的 ping-pong 计算、u32 回绕、
f32 运算、输出 guard、只读输入、pipeline 复用、独立任务、无效尾命令不提交前缀，
以及资源在客户端句柄释放后的寿命。

上一轮此目录独立 CMake 构建、CTest **5/5 无跳过**、安装通过：65 项 AIR 和 56 项容器
检查，以及原 AIR、自写容器两个不同入口的真实持久 Vulkan 执行，每轮 6256 项
检查、同步验证错误 0。只读交叉审查未发现确定的资源寿命、缓存键或 RAW/WAR/WAW
依赖错误。原测试编码器曾错误地把 raw bitcode 对齐填充计入 payload 长度；
独立构建暴露后已修正编码器，产品读取器未放宽，失败记录保留。

独立 Release 构建的 24 对交替顺序测量中，相同 397-word 自写 shader 的 16 次
分别提交中位耗时为 **0.897ms**，一次批量提交为 **0.088ms**，该局部比值为10.15。
测试固定相同设备/代码/数据/流水线，测量 CPU API 调用至 fence 完成；性能测量
不启用验证层，正确性另行开启同步验证。它衡量小任务提交开销，不是 GPU
 timestamp、shader 本体加速或应用整体提速，也未与参考实现比较。

同一构建另做同进程 100 轮编译测量：每次新建库并解析/编译中位 **207.323µs**，
复用 IR 但禁用代码缓存为 **135.874µs**，缓存调用为 **0.470µs**；300 次代码字节
比对和100次缓存存储身份检查通过。文件 IO、动态库加载不在计时内；“新建库”
不是冷进程。完整原始记录见项目 `work/metal-independent-release-private/`，
这里的 [validation/2026-11-08.json](validation/2026-11-08.json) 保存可携带的摘要。
此前私有原型的不同编译/测量记录保留在 `work/metal-own-runtime-private/`；
这些有限样本不作为固定性能保证。

编译器当前支持明确标记的 compute AIR、scalar i32/u32/f32/bool、stride4 的 device/只读 constant
buffer、grid ID、上述有限向量/纹理操作、部分算术/比较/转换、无环结构分支及 phi。
浮点运算禁止收缩；尚未覆盖所有 IEEE 边界或驱动 denormal 模式。graphics stage、
循环、其它调用、atomics、threadgroup memory 和更多类型仍明确拒绝。

剪映 50 个真实 `.metallib` 的只读调查找到 122 条 compute 入口记录、79 个唯一
compute 入口，另有42条 fragment和2条 vertex记录。旧纹理候选的0 prepare/0 lower
结果已被后继审计取代：同一AIR源码身份的历史CPU检查中，30条记录可prepare（22个
唯一AIR），1条可lower，graphics lower仍为0。证据见项目
`work/jianying-shader-gap-private/gap-audit.json`，这不是原kernel的GPU执行结果。
该审计使用的MSL库版本也不等于后来所有源码修改均已重编验证。当前正常Metal对象层的
`newLibraryWithData:error:`仍明确不支持metallib；独立AIR编译器还未接完整的MTLLibrary、
compute pipeline/encoder、资源与呈现链。动态Renderkit/Skia MSL的实际请求仍需原版
启动后捕获，不能由随包QSB或静态metallib推定。没有把原始shader body复制成产品代码，
也没有把自写纹理测试通过当作剪映shader已运行。
容器读取器支持观察到的 major2 格式及 AIR 文本/raw/wrapper bitcode；
更多格式版本、反射、function constants、linked libraries 尚不支持。
此前 NVIDIA RTX 2050 的 Vulkan 初始化返回 -3，驱动同时报告 GSP 超时和需要重置。
用户重启后同一驱动已恢复并执行上述 NVIDIA shader/呈现测试；初始超时根因仍未确定。
接口没有 NVIDIA 专属算法，厂商筛选明确验证0x10de，未回退到 Intel/CPU。

## 构建和测试

需要 LLVM 23、同版本 Clang C++ 库和 SPIRV-Tools 的头文件与动态库、SPIR-V 枚举头、Vulkan headers/loader。
测试另需 Python3、同版本 llvm-as 和 spirv-val；GPU 测试需可用硬件和 Khronos
验证层。CMake 不下载依赖或修改系统驱动。例：

```sh
cmake -S experimental/metal -B work/metal-independent-build \
  -DCMAKE_BUILD_TYPE=Release -DMINE_METAL_GPU_TESTS=ON \
  -DMINE_VULKAN_HEADERS=/path/to/Vulkan-Headers/include \
  -DMINE_METAL_TEST_ICD=/usr/share/vulkan/icd.d/intel_icd.json \
  -DMINE_METAL_TEST_VENDOR=0x8086
cmake --build work/metal-independent-build -j2
ctest --test-dir work/metal-independent-build --output-on-failure
```

默认只执行 CPU 端编译器语义测试。GPU 测试必须显式启用，并真实失败而非用软件
设备代替成功。`mine_metal_runtime_test …/fixtures/compute.ll --benchmark` 和
`mine_metal_compiler_benchmark …/fixtures/compute.ll` 输出原始计时 JSON；性能测试
与正确性测试分开，不加入 CTest 的性能阈值。

`cmake --install` 安装三个 host `.so`、C 头和许可证，不替换 Mine launcher。
C ABI 的所有权和同步约定写在头文件中；不允许在 API 使用句柄时并发销毁该句柄。
