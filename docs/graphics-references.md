# Graphics references and self-authored translation — 2026-11-08

The user selected an independently authored Metal→Vulkan implementation.
NullMoth, Iris Xe Tahoe and metal2vulkan are reference/comparison sources only;
none supplies Mine product implementation, shader fixtures or runtime libraries.
Generic open-source LLVM parsing, SPIRV-Tools validation and Vulkan are allowed
and separately attributed. Extracted Apple libraries/drivers remain read-only
references, never build inputs or runtime fallbacks.

| Reference | Revision inspected | Role |
| --- | --- | --- |
| [NullMoth NVIDIA driver](https://github.com/nullmoth/nvidia-macos-driver) | `41a6494a75c0fbbfd51553805c48519bd98b73c0` | Architecture/behavior reference only |
| [Iris Xe Tahoe](https://github.com/JulioNectar/Hackintosh-XPS13Plus-IrisXe-Tahoe) | `24450b476d7ca025b83c85d7b8362caf3234d2f2` | Hardware/behavior reference only |
| [metal2vulkan](https://github.com/steelbrain/metal2vulkan) | `219f01365dc4c8eb346816c405b5b17403793764` | Isolated feasibility comparison only |

NullMoth's root/plugin PolyForm Noncommercial terms differ from its LGPL3+
translator subtree. The Iris project likewise separates its noncommercial main
work, MIT components and patched Apple binaries. None of these is copied into
Mine; see the pinned [NullMoth NOTICE](https://github.com/nullmoth/nvidia-macos-driver/blob/41a6494a75c0fbbfd51553805c48519bd98b73c0/NOTICE)
and [Iris NOTICE](https://github.com/JulioNectar/Hackintosh-XPS13Plus-IrisXe-Tahoe/blob/24450b476d7ca025b83c85d7b8362caf3234d2f2/NOTICE.md).
The earlier `work/metal-host-probe-20261108` source build/dispatch remains an
isolated reference result; its libraries are not linked into Mine or the new module.

## Own implementation and measured boundaries

`experimental/metal/` is a standalone MIT module: immutable AIR parsing/metadata,
own SSA lowering and direct binary SPIR-V emission, explicit diagnostics and
ownership, validated-code caching, and a persistent Vulkan compute backend.
Vulkan pipelines use exact words/entry/bindings/local-size keys within one device;
driver cache, buffers, binding groups, command pool and fence persist. Batches
submit/wait once, with read/write dependencies preserved. This reduces redundant
work without disabling correctness checks on newly emitted code.

Authored compute and container fixtures execute on real Iris Xe. Detailed
supported/refused semantics, raw measurement scope, licenses and reproduction
are in `experimental/metal/README.md`. The unified public AIR/MSL slice passes its
clean Release11/11 CTest and installed C consumer. Typed RGBA32Float compute
image reads/writes, buffer/image dependencies, batch resource lifetime and the
two MSL graphics oracles are real GPU operations.
The default Mine runtime is not linked to this module yet. A private graphics
scheduler separately renders two real Iris Xe commands to one RGBA8/D32 target;
it retains resources until explicit readback and passes synchronization validation.
It remains separate from the public `mine_vk` compute handles until a shared-device
design is audited.

The next private bridge now drives this scheduler through guest Metal objects:
an offscreen probe completed device/queue, MSL source library, vertex/fragment
functions, render pipeline, shared vertex buffer, encoder, commit, explicit
finish, RGBA8 readback and teardown. It passed 13 checks and changed 1,352
pixels on Iris Xe. This remains a 64×64 offscreen slice without CAMetalLayer,
textures, Metal binary-data loading or Qt startup integration; evidence is
`work/metal-framework-graphics-private/graphics-freeze.json`.

Read-only analysis of original Jianying's50 metallibs found166 entries, including
122 compute;119 require texture arguments. The frozen AS2/CFG extension
prepares30records/22unique payloads and validates one original compute entry
(`deflicker/kernel00`,1084-byte SPIR-V). It was not executed. Its authored Iris
GPU oracle passes2387checks; the extension is now included in the public unified
checkpoint. The source tests include only our own
generated containers and AIR, no proprietary shader bytes.

An independently authored MSL1.2 source frontend parses an immutable
typed AST once and caches validated vertex/fragment SPIR-V. Its first slice
supports float vectors, constant-buffer structs and mat4 operations; VS/FS
buffer namespaces are separate. It passes47compiler checks,6external SPIR-V
validations and two64x64Iris images (8192pixels) exactly against independent CPU
oracles. This is not support for all71original Qt MSL variants, Metal ObjC,
graphics scheduling or CAMetalLayer. Frozen records are in
`work/metal-own-{cfg,msl}-private/`; unified build and install evidence is in
`work/metal-unified-release-private/`. The private graphics record is
`work/metal-graphics-runtime-private/freeze.json`: 36 checks, two submits/two
draws, 552 non-clear pixels per pass, all 4096 output pixels differing between
passes, two explicit waits and zero validation errors. It has no presentation
surface or Metal object bridge yet.

The same authored vertex+fragment request pair was measured in32alternating
fresh/cached pairs after known build/test jobs finished. Median compiler API wall
was161.8575µs for fresh libraries and0.1915µs for validated-cache requests, with
128exact code comparisons and64shared-storage checks. Cache hits did not repeat
parse/lower/validation. These are warmed-process compiler API times for this
fixture, not GPU/app latency or superiority over another translator. The earlier
overlapping-load run remains separately retained.

Both host GPUs are present: Iris Xe and NVIDIA RTX2050. A vendor-required NVIDIA
attempt reaches vkCreateInstance then fails vkEnumeratePhysicalDevices with
VK_ERROR_INITIALIZATION_FAILED. No NVIDIA shader run is claimed, and no Intel/CPU
fallback is counted as NVIDIA support. Subsequent read-only diagnosis found
GSP Xid119 followed by Xid154; the driver explicitly reports Reset recovery and
NV_ERR_RESET_REQUIRED. Logs associate the initial timeout with Mine and a decoder
thread but do not identify the cause. No reset/driver/desktop change was made.
See `work/metal-own-air-nvidia-private/result.json` and
`work/metal-nvidia-diagnostic-private/result.json`.

## Earlier CGL evidence — 2026-11-07

The following records describe earlier staged checkpoints. The later direct EGL
subsurface/GPU UI updates near the end and `vlc-status.md` supersede the initial
readback presentation description. They are a separate path from Metal.

For VLC, use a separate, shorter path: macOS OpenGL/CGL → host EGL/desktop
OpenGL → the existing Mine window backend. This leaves Metal→Vulkan as the
future Metal design. It does not require translating VLC's OpenGL shaders to
Metal or importing an Apple OpenGL driver.

The implementation is Mine-authored MIT code in `src/platform/opengl.cpp`,
`src/system/opengl.c`, the Mach-O `OpenGL.framework`, and
`src/frameworks/AppKit/NSOpenGL.m`. CGL supports RGB24, alpha/depth/stencil
selection, legacy and 3.2/4.1 core profiles, shared objects, per-thread current
contexts, recursive locks and flushing.
NSOpenGLView and CAOpenGLLayer can present into a resizable EGL subsurface for
an opaque, fully visible drawable. CAOpenGLLayer uses its subclass's actual
CGL context, updates the viewport in backing pixels, and hands the EGL binding
between the render and UI threads under the CGL lock. Layer drawables that
require AppKit compositing use an EGL pbuffer. Readback preserves the guest's
read framebuffer, pixel pack buffer and pack state.

The explicit GL/GLSL entry list in `sdk/include/mine/gl_functions.def` dispatches
to the host OpenGL driver. Shader compilation and linking occur in that driver;
Mine does not translate GLSL to AIR/SPIR-V. Unsupported CGL operations fail and
unlisted GL entry points remain unavailable. Driver version/renderer/extension
strings describe the host driver, not completeness of Mine's ABI.

## Verified staged checkpoints

`opengl_context` is a real Mach-O probe. It checks every RGBA byte of an authored
two-color FBO, shared-texture updates from a guest pthread, thread isolation and
cleanup, locking, errors and core-profile requests. Recorded runs include NVIDIA
GeForce RTX 2050 (`4.6.0 NVIDIA 615.78.08`) and Mesa llvmpipe
(`4.6 Compatibility Profile Mesa 26.2.6-arch1.1`). Evidence is in
`work/vlc-ui/cgl-probe.{out,err}` and
`work/vlc-ui/cgl-final-installed-mesa.{out,err}`. The earlier standalone EGL
probe also records its vendor/renderer in `work/vlc-ui/egl-feasibility.out`.

The authored Mach-O `opengl_view` probe compiles and links real vertex/fragment
shaders, draws a textured quad, checks displayed window pixels before/after
resize, and updates it from a guest worker thread while preserving GL pack and
FBO state. It passes on the default EGL route and an explicit Mesa software
run, recorded in `work/vlc-ui/nsopengl-view.out` and
`work/vlc-ui/nsopengl-view-mesa.out`. `work/vlc-ui/quad-pixels.json` records the
separate patterned-window capture check. These authored probes establish shader
execution and window presentation; they do not establish completeness for all
macOS OpenGL applications. No new native macOS parity run has been performed.

The original unmodified VLC 3.0.24 application now loads its bundled FFmpeg
`Lavc62.28.102` H.264 software decoder. With the user's
`pv-01-7a346db0.mp4` (SHA-256
`8ef7a71132debde8d650a8f00c0f6433b37c9e56ede61087d3f3e1c312bdee50`),
the default six decoder threads produce 49 consecutive 720×1280 I420 frames.
All raw frames match independent host FFmpeg software-decoder reference frames
0–48 byte-for-byte. The run disables audio and hardware decoding and uses VLC's
YUV file output with `--run-time=2`. It is decoding evidence, not a claim of
hardware video decoding. See `work/vlc-ui/h264-default-fixed-frames.json` and
`work/vlc-ui/h264-default-fixed.err`; the earlier single-thread comparison is
`work/vlc-ui/pv01-decoded-frames.json`.

The latest staged GUI run also advances through the original video with default
six-thread decoding and `--no-audio`. Ten window captures across 5.76 seconds
match reference frame indices `201, 218, 230, 251, 266, 281, 296, 312, 326, 339`,
a source-timeline progression of about 24 frames/second. The pixel comparison
allows the window's scaling and color differences; it is distinct from the
bit-exact raw I420 comparison. Captures and per-sample metrics are indexed in
`work/vlc-ui/pv01-event-fixed-frame-match.json`. Earlier runs remained at the
same first frame, as recorded in `work/vlc-ui/pv01-notify-fixed-frame-match.json`.
The later event-loop fix adds a per-wait autorelease pool and nonblocking Wayland
buffer-release processing. This removes that observed freeze; the sparse
capture series does not prove that every decoded frame was presented.

The previous completed normal source build and CTest 3/3 passed, including 301 loader checks
and real Pulse AudioUnit output. Thirty probes rebuilt with only the installed
SDK passed 32 executions, including the NSOpenGL window probe and its shutdown.
The installed original VLC passed CLI, exact WAV/I420 output and 49 H.264 frames,
and played the full user MP4 through its GUI and AUHAL with exit 0. Private audio
capture and an earlier physical default Speaker run also passed. Evidence is in
`work/vlc-ui/final-ctest.log`, `installed-nsopengl-main-window-probes.json`,
`final-installed-vlc-integration.json` and `pv01-playback-summary.json`.

Aligned 2:1 bitmap composition raised measured window submissions from 10.07 to
25.71/s (median 89.17 to 37.54 ms, P95 139.81 to 58.95 ms). A final concurrent
installed run measured 23.08/s and P95 77.48 ms. These counts include redraws;
they do not prove every source frame met its deadline or establish AV sync.
Audio/video synchronization, seek/pause/stop and native macOS VM UI parity
remain separate acceptance work. No Apple graphics or audio library is bundled.

The newer staged backend adds a real Wayland EGL subsurface path: the guest
NSOpenGL probe recorded 138 swaps with zero readbacks, changing pixels, resize
and close. It preserves CPU compositing where direct presentation is unsuitable.
H.264 VideoToolbox uses Mine-authored adapters and a pinned LGPL-only FFmpeg
n8.0.1 build with the host VAAPI driver. Its guest probe matched 457 frames,
including seeks and session recreation. Original VLC selected videotoolbox and
glconv_cvpx and received a picture. NV12 surface upload still uses CPU-accessible
planes, so this is not a dmabuf zero-copy claim. Main UI rasterization now uses
physical 2x buffers while layout/input remain logical. Native macOS empty UI
and Aqua sRGB colors were captured, but full UI parity, latency and the newer
full-file installed playback path still require acceptance. See `vlc-status.md`
for the current boundaries, rather than treating the older 301 checks as proof
of these newer changes.

## Experimental AppKit GPU drawing

Mine attempts its own MIT-licensed EGL/OpenGL UI renderer by default;
`MINE_GPU_UI=0` selects CPU drawing. The GPU renderer is
separate from the guest CGL context used by VLC's video output. The AppKit
frontend submits geometry, source images, glyph masks and gradient parameters.
GPU presentation never uploads a CPU-rendered full-window image or performs
a framebuffer readback. Existing resource rasterization and font coverage are
still CPU work; this is not a claim that all application work runs on the GPU.

`NSGradient` now submits linear or radial parameters and an ordered stop buffer
to `mine_ui_gpu_gradient`. The shader preserves duplicate-stop ordering,
premultiplied alpha, affine mapping and immutable GPU clipping. Continuous
gradients use the small base program; repeated or float-collapsed stop locations
select a separately compiled, lazy precision program. Tests retain the Iris Xe
multiply/add/divide rounding regressions at hard edges. The finite normal-value
corrections are Mine-authored and do not constitute a general IEEE754 library.
The gradient API currently requires `GL_ARB_gpu_shader_fp64` and
`GL_ARB_gpu_shader5`; unsupported effects cause a complete CPU repaint.

The guest bridge owns a per-renderer batch of copied draw parameters. Rectangle,
path, image, gradient and glyph-quad calls can queue until a resource, clipping,
group, font, diagnostic or presentation barrier. Replay binds the UI context
once for the pending draws, then restores the caller's current EGL context,
surfaces and API before returning. No UI context remains current across guest
callbacks. Replay errors cancel pending work and use the existing complete-frame
CPU fallback; `NSWindow` also cancels on a drawing exception. Set
`MINE_GPU_DRAW_BATCH=0` to compare the original immediate path. The native
`ui_gpu_batch` and guest `gpu_draw_batch` probes check copied parameters, ordered
barriers, cancellation, failure handling and guest OpenGL/GLES state; real
Wayland nested-window and VLC comparisons are recorded separately under
`work/vlc-ui/draw-batch-candidate/`.

The native oracle covers 400 cases plus the AppKit radial boundary regression,
and a mixed program-switching sequence. The AppKit guest oracle covers 264
full-image comparisons, including 1x/2x, flips, alpha, duplicate stops and path
clipping. Provenance and scoped results are recorded in
`work/vlc-ui/gpu-gradient-native-results.json`; cold shader construction is
measured separately in `work/vlc-ui/ui-gpu-cold-results.json`. Actual VLC
acceptance is tracked in `vlc-status.md` and must not be inferred from these
offscreen tests alone.

## Interface-reference provenance

Nib field names/flag values were checked against original MIT Cocotron at
`9cda7d719428a8ff940b134e391e511104ee0b5d`; the complete notice is
`third_party/licenses/Cocotron-reference.txt` and the file URL/hash index is
`work/vlc-ui/nib-open-source-references.json`. Its implementation is not copied.
The user's macOS extraction supplies only BridgeSupport public API metadata for
this work. Inspected records and metadata digests are in
`work/vlc-ui/extracted-interface-metadata.json`; extracted libraries, drivers,
shaders, headers and resources are not build inputs or runtime fallbacks.

The audio-interface references are generated Rust files from the
`objc2-audio-toolbox`, `objc2-core-audio` and `objc2-core-audio-types` 0.3.2
releases, verified against immutable static.crates.io archives. Their declared
license is `Zlib OR Apache-2.0 OR MIT` (MIT selected), and their shared source
revision is `7b1abfd750a2cacaea71d6a56ecfb83cb7de560b`. The complete upstream
notice, including its Apple-SDK derivation discussion, is preserved alongside
the full MIT terms in `work/vlc-ui/reference-licenses/`. No generated bindings
or implementation bodies are incorporated in Mine. The checked archive/member
hashes are in `work/vlc-ui/interface-open-source-references.json`;
`work/vlc-ui/media-source-provenance.json` also records the unchanged locked
OpenLibm v0.8.7 math sources and Rust libc 0.2.191 ABI references. These audit
artifacts do not introduce new runtime dependencies.
