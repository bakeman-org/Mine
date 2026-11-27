# Implementation status

Mine is a general macOS ABI/framework compatibility layer. VLC, Jianying and
Final Cut Pro are acceptance inputs; one passing application does not establish
platform completeness. Original application binaries remain unchanged.

## Commpage recovery, signal returns, display cadence and morphology on 2026-11-27

The launcher reserves the Darwin x86-64 commpage before it starts syscall
supervision or reports the guest PID. If Linux reports an occupied address,
the launcher re-executes its current executable once in the same process.
The new process image gets a fresh layout and retains the task report
descriptor. A second collision preserves the occupying mapping and reports
the original error. Deterministic tests pin a real mapping at the
commpage address before entry, covering SUD, ptrace, process replacement,
and a collision that persists across both layouts. A separate task-channel
test verifies that the supervisor still reports the live guest and its exit.

The native x86-64 signal bridge applies edits to x87 and XMM registers and
control words, and changes only the requested guest bits in the saved signal
mask. A host signal frame with AVX storage produces the 1,032-byte Darwin
AVX machine context, including the upper YMM halves. This holds even if the
interrupted code had no live upper halves. The bridge keeps the 712-byte
format when the host has no AVX signal-frame storage, and preserves other
Linux extended state and host-only signal bits. Integer divide-by-zero
probes change the return PC and RAX, x87 ST0 and control word, XMM7, YMM7,
MXCSR, and the signal mask. They check the resumed instruction's view under
SUD, ptrace, and SUD with the guest arena disabled. The same Mach-O probe
produces identical output on macOS 26.6.2 and Mine for initially empty and
active YMM upper halves.

Translated ARM64 signals delivered just before a bound host call now capture
the original guest branch and, for a linked branch, the incoming link
register. The handler can redirect control flow. A normal return replays the
original branch once. Interpreter and JIT tests cover both linked and tail
branches and a blocked signal. Direct host-initiated callbacks without a
guest branch still have no guest instruction address to report.

On Wayland, `CVDisplayLink` retains an explicitly confirmed fixed-rate phase
after its last frame. It invalidates the phase on an output-mode change and
excludes late feedback from a prior mode. The measured-refresh query still
expires, and variable-refresh feedback does not give a fixed period. In six
alternating comparisons on both architectures with a controlled 17 ms
display, the nearest phase error after 1.3 seconds of inactivity fell from
6,000,012 ns to zero. Real KWin at 60 Hz gave zero phase error in both builds,
with 78 idle callbacks per run. These measurements concern presentation
targets. First-use application latency and scanout timing remain separate.

Core Image implements circular morphology minimum, maximum and gradient,
and rectangular morphology minimum and maximum. The CPU and Metal paths
process premultiplied signed and HDR pixels. On each architecture, 114
CPU cases match the declared extents and every in-domain pixel on macOS
26.6.2. Intel and NVIDIA strict validation exercises both architectures,
BGRA IOSurfaces and decoded NV12, and the existing convolution variants.
Circle impulse masks match through radius 14. At larger radii Mine uses an
exact discrete Euclidean disk and macOS uses a different approximation.
Mine clips rectangle minimum to its declared extent. The reference CPU
renderer can write nonzero components beyond that extent during direct
rendering.

The final normal build passed all 115 registered cases through the default
regression and dedicated camera and speech fixtures. It also passed the
strict GPU matrix and the translated ARM64 presentation test. Original
ARM64 VLC at 1× with the software decoder presented the 48 changing H.264
frames in order with exact pixels and zero reported late decoder drops.
Original Jianying 11.8 started in a fresh profile on Intel at 2×, created
a draft, and displayed the expected selected panel in each of 16 Audio and
Media tab transitions. This replay establishes interaction correctness.

## Darwin signal frames, RGB convolution and memory mapping on 2026-11-27

ARM64e `signal` and `sigaction` validate signed one-argument handlers before
registering them and return signed prior handlers. Regular ARM64 `SA_SIGINFO`
delivers Darwin signal information and a writable machine context. The signal
return restores the selected PC, integer registers, NEON and floating-point
status, condition flags, and mask. `sigsuspend` wakes on a signal unblocked by
its temporary mask and captures the guest return boundary after the host wait.
Tests send a real POSIX queued signal from a separate process and compare its
sender and payload on native x86-64 and translated ARM64 with the JIT off and
on. The x86-64 test also triggers hardware integer division by zero and
resumes at an address supplied by the handler. ARM64e authenticated
`SA_SIGINFO`, alternate stacks, and translated hardware exceptions remain open.
Outside the `sigsuspend` return path, delivery at the entry to a translated
host call may expose the internal call token as the saved PC. Native x86-64
does not yet apply handler edits to floating-point state or the signal mask.

Core Image implements all five RGB convolution filters on the CPU and in
Metal. It keeps the center pixel alpha, honors shape-dependent extents, and
preserves signed and HDR values in floating-point targets. Dense CPU tests on
macOS 26.6.2 and both Mine guest architectures compare 2,520 pixel components
per architecture with a maximum absolute error of 2.0e-7. Finite extents
match. Both classify unbounded extents as infinite using different raw
sentinel values. In some sparse 5×5 and 7×7 cases macOS changes alpha or
leaves the bitmap unwritten. Mine keeps the documented center alpha rule in
these cases. Strict Intel and NVIDIA fixtures cover both guest architectures,
all ten RGB and RGBA variants, IOSurface BGRA, decoder-backed NV12, and a
half-float target.

AVX2 implements native ARM64 `SRSHL` and `URSHL` for the 16- and 32-bit
vector forms. The edge tests compare 81,920 native cases against an
independent oracle. At normal speed, original ARM64 VLC with software
libavcodec presented all 48 changing H.264 frames in order with exact pixels
and zero late decoder drops across five controlled pairs. Median paired
process CPU time fell 6.01 percent. These paced runs did not establish lower
wall time.

The VM bridge now updates affected mappings in place during ordinary `mmap`
and `munmap`, retaining offsets and shared references when splitting file
mappings. Across six alternating pairs with 1,280 resident mappings, median
thread CPU time per map, read, and unmap fell from 99.33 to 8.71 microseconds
on x86-64 and 95.57 to 8.69 microseconds on translated ARM64. File splits and
shared aliases passed in the normal layout and with the guest arena disabled.
An original Jianying 11.8 replay at 2× on Intel verified the Audio and Media
tabs by pixels. First audio-tab work remained dominated by Qt QML component
creation. The two diagnostic traces do not establish a latency improvement.

The normal build passed. All 115 registered cases passed across the default
regression, seven dedicated camera and speech cases, and an isolated startup
retry. The default run recorded one x86-64 `guest_target_profile` failure
because the Darwin commpage address was occupied. The test then passed 25
consecutive isolated runs. The mapping that occupied the address in the
original failure remains unknown.

## Signed C callbacks, scalar rounding and Core Image convolution on 2026-11-27

The ARM64e loader selects libSystem entry points for authenticated C callbacks
in pthread creation and initialization, pthread key destructors, process and
thread finalizers, image notifications, and sorting and searching. These
entries check the function pointer before handing a canonical address to
the unsigned runtime. Signed `dlsym` results distinguish instruction sections
from data, including constants in `__TEXT`. The mixed-architecture fixture
uses a regular ARM64 dylib inside an ARM64e guest and exercises a local
replacement for a system function. Signal and block callback ABIs remain open.

The launcher defers default runtime discovery when a task supplies an
explicit runtime. Existing `NSTask` and its child can re-execute the still
open launcher inode after the executable has been replaced. The old build
failed when canonicalizing `/proc/self/exe` from that child.

ARM64 `FRINTN`, `FRINTP`, `FRINTM` and `FRINTZ` now lower to SSE4.1 for both
single and double precision. A million-iteration loop containing `FRINTM`
took a median of 5.085 ms, down from 69.446 ms in thirteen alternating pairs
on one pinned CPU. Original ARM64 VLC startup timings varied between trials.
The combined runtime also rendered forty-eight distinct H.264 reference
frames through VLC's VideoToolbox decoder, with identical component bytes.
The forced libavcodec path exposed a missing signed variable rounding shift.
Mine now implements `SRSHL` and `URSHL` for the legal vector widths and
scalar D forms. The independent oracle covers 327,680 rounded and plain
shift cases. At quarter-speed, original ARM64 VLC rendered all forty-eight
changing H.264 frames in order through software libavcodec with identical
pixel bytes. A repeated tail kept the end-of-stream presentation boundary
outside the changing sequence. The normal-speed run still logged late
decoder frame drops.

Core Image implements the five RGBA convolution filters for square 3×3,
5×5 and 7×7 kernels and nine-tap horizontal and vertical kernels. The filters
support lazy CPU evaluation and direct Metal rendering. The independent
software oracle checks weights, bias, clipping, and render edges. The GPU
fixture compares BGRA IOSurfaces and decoder-backed NV12 input on both GPU
vendors and guest architectures. The RGB-only macOS filter variants remain
open.

Original Jianying 11.7 and 11.8 reached a newly created draft at 2× in all
eight fresh-home runs across Iris Xe and RTX 2050. These runs showed no
collection mutation exception. The 11.8 tab measurements validated each
visual selection against the first release-associated presentation. After
the first audio-tab transition, fifteen observations per GPU gave medians
of 41.73 ms on Iris Xe and 55.13 ms on RTX 2050. The first transition took
721.29 ms and 442.75 ms, respectively. A separate diagnostic replay saw a
366.03 ms CFRunLoop source and a 145.47 ms main dispatch drain before a
2.21 ms AppKit paint. The serial guest callback work remains open.

The combined build and all 114 registered tests passed. Seven tests ran in
dedicated camera and offline speech environments after the default suite.
The loader ABI test passed in 81.77 seconds. Strict convolution tests passed
on both GPU vendors with validation enabled.

## ARM64e authentication, native CNT and service monitoring on 2026-11-27

ARM64e executables select per-process software pointer authentication. Five
independent keys are seeded from the host kernel and used by the interpreter,
JIT and Mach-O loader. Formats 1, 9 and 12 apply authentication to local
rebases and external binds, including storage-address diversity, after
resolving the canonical target. Missing weak binds remain null. Native
authenticated calls and loads take the checked dispatcher path on failure
before changing link or address registers. Compiled ARM64e C guests exercise
all three formats with the interpreter and JIT, and corrupted signatures fail
for both branch and load. The on-disk chain tables are supplied by the test
fixture because the bundled Mach-O linker lacks ARM64e chain generation.
The implementation uses Mine's canonical 48-bit address model. Apple shared
caches and tagged addressing remain open.

ARM64 NEON byte population counts now lower to SSE2 with correct results for
both vector widths. The native test checks all 256 byte values, register
aliasing, upper-lane clearing and flag preservation across 1,024 states.
In eleven alternating pairs on the same pinned CPU, the median iteration of
the 16-byte add and population-count loop fell from 101.089 ns to 3.230 ns.
The 8-byte loop fell from 76.183 ns to 3.240 ns. An independent integer loop
and its 159 state comparisons were unchanged within measurement noise.

`NSNetService` TXT monitoring uses a separate Avahi record browser and
delivers changes on the delegate's scheduled run loop alongside service
resolution. Each architecture served as publisher and monitor in separate
processes, covering binary TXT values, duplicate suppression and restart.

Native AppKit on macOS 26.6.2 reports four move callbacks with continuous
window attachment during an implicit move between two parents in one window.
Mine follows that order and retains window backing metrics during the move.
The regression passed on both guest architectures with a 2× backing window.
An explicit detach still clears the window and returns unattached backing
coordinates.

Jianying's original editor explicitly detaches its Metal preview, caches
its frame in point units while detached, and reattaches. The first timeline
draw uses that cached size. The attached AppKit views return the 2× backing
dimensions and the layer uses a full-size drawable. Dragging the editor
divider triggers its own size recalculation and restores the full preview.
The initial quarter-size preview remains open.

The combined build passed all 112 registered tests. The default environment
passed 105, and dedicated camera and offline speech fixtures passed the other
seven. The standard loader ABI test passed in 87.23 seconds.

## Concurrent Metal binding and file-version notifications on 2026-11-27

Render descriptor groups borrow independent Vulkan pools. Binding reflection,
descriptor updates and pool reset run without the shared device mutex. A
bounded bitmap tracks duplicate bindings without an allocation per slot.
Creation of a missing tensor view still uses the device lock. In nine
interleaved trials with four pinned cores and 80,000 bindings per run, the
median decreased from 207.13 ms to 73.73 ms on Iris Xe and from 173.94 ms to
52.35 ms on RTX 2050. Both passed 4,096 concurrent descriptor creates and
2,048 independent color-component comparisons with Vulkan validation enabled.
These timings cover CPU binding throughput on the given workloads.

Foundation file presenters receive gain and loss notifications for committed
local file versions on the exact file and its parent directories. Version
notifications include the initiating presenter. A removal delivers metadata
even after snapshot storage is deleted. Real dual-architecture processes
verified live content, failed-write suppression and gain/loss ordering.

With an isolated profile and a 2× KWin output, the original x86_64 Jianying
11.8 imported an eight-second H.264/AAC fixture through its file picker,
played its timeline, split it at four seconds and deleted the second half on
Iris Xe and RTX 2050. Both local MP4 exports decoded to 120 1920×1080 H.264
frames and stereo AAC with the source's 440 Hz signal.

A same-device Vulkan NV12 view covers the coded allocation, including padding
outside the guest's visible size. Mine copies both visible planes in a single
GPU submission for padded frames, retains the decoder allocation through the
copy fence and caches the result on the frame. Tight allocations use direct
views. Vulkan validation and per-component pixel checks with a one-byte
tolerance passed on both guest architectures and GPUs at 640×360, 638×358
and 640×368.

The original app's NVIDIA export passed the same thresholds after this
change. Its minimum source-frame luma correlation rose from 0.95950 to
0.97843, and its mean absolute luma error fell from 15.023 to 14.155 on the
8-bit scale. The NVENC trace counted 120 GPU inputs and zero CPU inputs or
uploads. Its timeline preview remains quarter-sized at 2×. The captured
Metal pass and composited layer measure 1130×636 pixels, and the app submits
a 565×318 viewport on the timeline. The upstream size calculation remains open.

The final build passed all 111 registered tests across the default suite and
the dedicated camera and speech environments. The loader ABI test passed in
76.92 seconds under its standard 120-second timeout.

## Verified normal runtime on 2026-11-27

The x86_64 and ARM64 runtime trees each contain 110 public and four private
framework bundles with matching names. Each main binary was checked for its
Mach-O CPU type. The normal runtime uses SDK metadata 15.6 and retains the
legacy x86_64 deployment minimum. Framework inventory measures installed
images. API coverage varies by framework.

Native bootstrap now carries inline Mach port capabilities through Unix socket
descriptor passing. The Mach-O clients verify cross-architecture delivery and
forwarding, independent replies, and cleanup after dropped receives. AppKit
activation now controls default distributed-notification delivery on both
architectures. Security persists generic and internet passwords selected by
`kSecUseDataProtectionKeychain` in a separate executable-scoped store, including
an authenticated-encryption backend for a headless session.

The ARM64 JavaScriptCore bridge exercises the installed host engine through
objects, property access, JSON, function calls and exception values.
`SCScreenshotManager` captures an owned window to a CGImage or CMSampleBuffer.
The private Wayland fixture passed both outputs and callback lifetime checks
on both architectures through shared memory and Intel Iris Xe GPU UI at 2×.

The ARM64 translator patches in-range static x86 branches and restores the
cold path when targets are invalidated. In eleven interleaved pairs on one
logical CPU, a 10-million-iteration loop with 16 static blocks took 184.53 ms
with indirect static edges and 156.78 ms with direct edges. The checksum was
identical. Original ARM64 VLC module enumeration varied across cold runs.

The translator also emits native x86 carry arithmetic for both ARM64 operand
widths. Adjacent flag-setting ADC and SBC instructions reuse the host carry
state and materialize NZCV at observable boundaries. A differential oracle
passed 85,536 state checks. Eleven paired runs of a 512-bit integer counter
took a median 257.136 ms with the interpreted carry instructions and 6.959 ms
with native carry instructions. Both produced checksum 1,999,900. The timings
cover the small carry loop on one logical CPU. Original ARM64 VLC file output
still matched 48,000 PCM frames, six I420 patterns and 52 H.264 frames after
the translator change.

Mach out-of-line payloads and port arrays now use sealed, descriptor-passed
storage with cross-process acknowledgement, independent receiver mappings and
resource admission. A cross-architecture pressure probe accepted 128 MiB,
rejected an additional 64 MiB and preserved the rejected sender's mapping and
right. The public C `libxpc` runs process connections and restart via Mine's
Unix transport. MetalFX temporal scaling uses GPU history, motion vectors and
depth. Pixel probes passed on both guest architectures with Intel Iris Xe and
NVIDIA RTX 2050.

BackgroundAssets schedules real HTTPS downloads and persists each app's queue
and partial files. In three repeats, either guest architecture could restart
a download begun by the other at byte 65,536 and produce the exact expected
file. A changed server validator discarded stale bytes. An ARM64 transport
change releases the execution lock during native HTTP waits and preserves
response headers for guest callers. Redirect, cancellation and existing
Foundation network regressions passed on both architectures. System-managed
download processing and Apple-hosted asset packs remain open.

Core Image evaluates `CIColorCube` and `CIColorCubeWithColorSpace` using
Float32 lookup data and trilinear interpolation. Its software renderer covers
HDR extrapolation, color-space conversion and RGBA Float32 bitmaps. The
IOSurface GPU path reuses the same table across new filter outputs. BGRA and
hardware-decoded NV12 pixel checks passed on both guest architectures with
Intel Iris Xe and RTX 2050. Read-only macOS 26.6.2 snapshots established
both default 2×2×2 tables and the order of interpolation and alpha
multiplication. Across twelve Float32 pixel rows, running the same Mach-O
probe on Mine differed from the reference by at most 0.000915 per component.

The default build passed with the AVFoundation Swift overlay lock refreshed.
All 109 CTest cases passed across the default run and the focused
fixtures. Six capture tests used an idle V4L2 loopback and private audio. The
offline Speech test used a private PocketSphinx model and fixture. The
SystemConfiguration route test used two TAP links confined to its network
namespace on this kernel. Original x86_64 and ARM64 VLC matched all 48,000 PCM frames
and 49 H.264 frames in the earlier file-output run. The unattended ARM64 GUI
timeout reproduced at the original VLC first-run metadata consent dialog.
After an actual Wayland pointer response in a fresh profile, original VLC
decoded all 361 H.264 frames at 2× on both GPUs with zero CPU video uploads,
maps and downloads. Captured video pixels matched the reference decode.
The cold NVIDIA run reported six late-picture warnings.
At 2×, VLC seek, drag and pause each produced a correlated KWin surface in
three runs per GPU. Median event-to-first-presentation times were 24, 53 and
18 ms on Intel and 31, 66 and 19 ms on NVIDIA. Separately captured images
verified target frames and pause state. The private compositor supplies these
timestamps. Physical input-to-photon latency remains open.
Original x86_64 Jianying 11.7 and 11.8 both entered the editor with an empty
HOME at 2× on Intel Iris Xe and RTX 2050. The four runs recorded 225 GPU
swaps and 225 zero-copy UI imports. The reported collection-mutation exception
did not recur. They verified blank-draft metadata, with media editing, export,
and physical input-to-display timing outside the captured workflow.
Jianying 11.7 also switched between editor panels via actual Wayland input
at 2× on Intel. Captured panels confirmed a cold Media-to-Audio transition
at 470 ms and a warm Audio-to-Media transition at 114 ms. The cold sample
spent 413 ms before AppKit dispatch. The warm sample spent 72 ms from
submission to compositor presentation.

## Verified normal runtime on 2026-11-10

The normal Native, Guest and Swift build completed with Native `7b9f3bf9`.
It includes the same-device VideoToolbox Vulkan Video path, CVMetalTextureCache,
CoreData SQLite migration, LDAP and PencilKit. FFmpeg is built from its locked
LGPL source and Mine patch in a separate build directory. The installer checks
the Vulkan header against the patched source. The build and artifact hashes are
in `work/editor-gpu-cache-integration-20261110/normal-build.json`.

The normal runtime decoded 361 H.264 frames on the RTX 2050 and sampled retained
NV12 planes through VideoToolbox, CoreVideo, Metal and Vulkan. Cache flush and
sampling after session shutdown passed with zero CPU frame downloads and
DMA-BUF exports. Two independent Metal function and pipeline objects shared the
default and dispatched workgroup variants. The runtime created two Vulkan
pipelines and made two AIR compiler requests. Vulkan validation reported zero
errors. The same Native and the selected VLC Guest played the original clip
with NVIDIA hardware decode and PulseAudio. VLC's NVDEC output still uses a GPU
copy into exportable surfaces. See the `NVIDIA-normal-all-1` and
`NVIDIA-vlc-normal-native-1` results in the same checkpoint.

The AIR compiler keeps a validated SPIR-V template per kernel and guard mode.
Changing the workgroup size patches its LocalSize operands and reuses the
translation. On three original Jianying deflicker shaders, 720 comparisons
against full lowering were byte-identical across 48 distinct sizes. Median
compiler API time was 520 microseconds for full lowering and 5 microseconds
for specialization after parsing. See
`work/metal-translation-cache-20261110/original-benchmark.json`.

The earlier normal Native, Guest and Swift build uses Native
`0faa9bb7`. It includes Expat, the native OpenCL query bridge and full lowering
for the four original Final Cut Pro Caustics shader entries. The geometry and
indirect draw matched vertex, buffer boundary and pixel oracles on Iris Xe and
RTX 2050 after correcting the implicit depth test. The normal RTX 2050 run
passed the same geometry check and the 361-frame VideoToolbox through Vulkan
zero-copy check. The OpenCL bridge enumerated the physical RTX 2050 with the
default host ICD. See `work/editor-expat-opencl-caustics-sound-integration-20261110`
and `work/editor-glut-analytics-indirect-integration-20261110/opencl-native`.

NSSound copies share immutable decoded media and retain independent playback
state. In the fixed AAC probe, the median for 120 copies fell from 133
milliseconds to 0.10 milliseconds. The normal runtime passed the independent
seek and copy-state checks, native volume boundary checks and a real PulseAudio
completion callback on an owned sink. See
`work/nssound-copy-volume-source-private/run-1/result.json` and
`work/editor-expat-opencl-caustics-sound-integration-20261110/NSSound-normal-1/result.json`.

The normal build in `work/editor-wlan-audiokit-jianying-gpu-integration-20261110`
completed with Native `cb56cdb4`. It admits DiskArbitration, Accelerate,
CoreWLAN, CoreAudioKit, ImageCaptureCore, MediaToolbox, public CoreMediaIO,
Foundation object hash/map tables and the original Jianying Metal render
bindings. DiskArbitration obtains a typed volume UUID from real filesystem
metadata. CoreMediaIO enumerates actual device metadata. Its private graph
and capture streams remain pending.

On this normal build, the original Jianying matrix and texture shader pair
passed 14 offscreen pixel checks on each of RTX 2050 and Iris Xe. Original
VLC played the 361-frame user clip with this Native and the selected VLC
Guest, real NVIDIA hardware decode, verified audio and zero CPU frame
transfers. The observed guest had `TracerPid=0` and SUD metrics. The NVDEC
path still performs a GPU copy into exportable surfaces. See
`work/editor-normal-vlc-20261110/NVIDIA-stage7-native-2/result.json`.

The normal Native, Guest and Swift build in
`work/editor-webkit-swift-integration-20261110` completed. It includes libcurl,
resolver configuration, ImageIO, CoreImage, CFRunLoop timers, KWin workspace
notifications, Cinematic, Security RSA, Float32 MPSGraph, WebKit session
transport and configuration, Swift Darwin and DeveloperToolsSupport resource
types. Direct starts reach GSS after 40 images in Jianying and ColorSync after
44 images in Final Cut Pro. See `Jianying-frozen-original-14` and
`FCP-frozen-original-17`.

The completed normal16 Native, Guest and Swift stage is
`work/editor-text-fenv-swift-integration-20261110/normal-build.json`: 76 artifacts,
Native `5461708c`. It includes real SceneKit Constant/Lambert/direct GGX,
CoreText bitmap text drawing, CoreVideo metadata, Darwin's 16-byte floating
point environment, Swift System/AppleArchive/Accelerate/SceneKit and
OpenDirectory. The default-backend normal runtime passed the existing bitmap
1,416-check, metadata 80-check, fenv 48-check, Swift vector 13-check and vDSP
19-check clients. No native macOS pixel parity is claimed.

The same completed normal runtime passed offscreen physical RTX 2050 and
Iris Xe checks: 3,150 Lambert/direct GGX pixel positions across three frames,
plus 6,088 Constant checks across two frames per device. Vulkan validation
errors and external SIGSYS were zero. See
`work/editor-text-fenv-swift-integration-20261110/normal-gpu/result.json`.
Textured lighting, shadows, scene archives, animation and actual editor
rendering remain pending.

The unchanged original VLC then passed full-normal16 Guest/Native playback
of all 361 user-clip frames, pixel and audio comparison, actual NVIDIA UI and
365 direct GPU draws. CPU maps/downloads/uploads/fallbacks were zero; all frame
leases drained. The owned process was untraced with SUD metrics/external0.
Backend and VAAPI device variables were unset, while bridge-fast and native
trap diagnostics were explicitly enabled. The NVDEC export path still copies
between GPU surfaces. See
`work/editor-normal16-vlc-20261110/NVIDIA-normal16-full-3/result.json`.
Two earlier fixture failures are retained: resolving the Native symlink removed
its sibling PDF helper lookup, then a relative audio reference was absent.
The executable layout and unchanged reference directory were restored; no
acceptance thresholds, selected prefix or application binaries changed.

The completed normal17 stage is
`work/editor-foundation-codec-overlay-integration-20261110/normal-build.json`:
78 artifacts, Native `5461708c`. Its 27 source paths add real ordered
collections, CF class forwarding/string-copy dictionary callbacks, Swift errno
and CoreFoundation, CM parameter-set/sample access and VT public data. Eight
focused clients passed 326 checks with the backend and bridge-fast variables
unset. Plain original starts stop at libpmenergy after 53 images in Jianying
and Swift Dispatch after 62 images in FCP. See
`Jianying-frozen-original-37` and `FCP-frozen-original-34` in
`work/editor-expat-opencl-caustics-sound-integration-20261110`.

A separate diagnostic historical graph with explicit real source providers
lets unchanged Jianying enter main and map 176 images; libVECreator now requests
`NSWindowDidDeminiaturizeNotification` after passing the AVFoundation public
data and NSImageEXIFData imports. FCP maps
164 images and stops before main at CryptoKit after loading the real bounded
MobileGestalt provider. See `Jianying-frozen-original-39` and
`FCP-frozen-original-35`. The historical identity-only pmsample image in the
Jianying diagnostic graph is unadmitted. Its pmenergy image was replaced by
the real Mach-clock provider; energy sampling/model APIs remain unimplemented.
All those editor starts are CPU-only with no display/network. Neither editor
has a verified usable window, import, preview or export workflow.

The latest normal18 stage admits 11 source paths for real Mach-clock conversion,
bounded MobileGestalt CF answers, native-verified AVFoundation public data and
CFURL filesystem bytes. Its 80-artifact build completed in
`work/editor-device-avf-url-integration-20261110`; four default-backend clients
passed 196 assertions and 48 additional concurrent MG queries. Plain originals
still stop before main: `Jianying-frozen-original-40` at libpmsample after 54
images and `FCP-frozen-original-36` at Swift Dispatch after 62 images.

The separate VAAPI/NVENC compression successor passed six physical cases:
NV12 with and without reordering and BGRA without reordering on each GPU.
Each case encoded and independently decoded 12 frames, checked pixels and
timestamps, forced a keyframe and resumed after a mid-stream flush. The two
reordered streams each contained five actual B slices. These are finite
320x192 grayscale fixture results, not editor export or broad codec parity.
Inputs are CPU buffers: Intel reports 12 uploads per case and 12 conversions
for BGRA; NVENC performs its own input handling. No zero-copy claim applies.
See the six cases indexed by `latest_vt_compression_physical` in
`work/goal-followup-20261109/STATUS.json`. Earlier failures are retained:
NVENC rejected an undersized fixture, then both encoders exposed the Guest's
incorrect force-keyframe string comparison. The corrected source and private
candidate remain separate from the ordinary runtime.
AVFoundation player/writer services and remaining power/analytics APIs are
not claimed complete. Ordinary source-built Swift Dispatch is prioritized
before continuing the real file exporter.

The normal19 build completed after admission of 75 source paths:
VideoToolbox hardware compression and its public-key fix, AppKit image data
and real Wayland miniaturization notifications, the existing Foundation file
size key forwarded through CoreFoundation, bounded pmsample, real Swift
Dispatch, CryptoKit SHA256 and Network path monitoring. The merged SDK module
map required refreshing CryptoKit's reviewed bridge-input hash. The completed
normal build has 94 recorded artifacts. Actual NVENC and Intel VAAPI each
encoded 12 NV12 frames with three keyframes and passed independent H.264 pixel
decoding. CPU input remains explicit. See
`work/editor-compression-window-integration-20261110/normal-build.json` and
its `physical-nvenc/result.json` and `physical-vaapi/result.json`.

Original VLC on normal19 decoded the complete 361-frame test clip on NVIDIA,
produced 365 direct GPU draws and passed recorded video/audio comparison.
Observed CPU mapping/download/upload/fallback counters were zero. Actual
TracerPid was zero and owned SUD metrics reported zero external SIGSYS.
bridge-fast and profiling were explicitly enabled. Native still trapped
370168 calls. This playback path retains the driver-internal GPU copy.
See `work/editor-normal19-vlc-20261110/NVIDIA-normal19-full-1/result.json`.

Ordinary J43 stops before main at libsscronet's SystemConfiguration
kSCDynamicStoreDomainState. Ordinary FCP39 stops at MLCompute. Both used the
completed normal19 graph. A 24-path source integration now includes the
previously verified real SCDynamicStore implementation, MLCompute device/data
objects, mounted volume URLs and three real NSURL volume properties, and
the Swift AVFoundation asynchronous-duration provider. The complete normal20
build passed and records 98 artifacts. Mounted volumes, real metadata and
availability, caching and CF reexports pass 46 checks on each backend. Existing
capacity/identity checks pass and the ordinary Swift client loads the original
clip's real duration. Original J44 enters main and stops while loading Creator
at missing CoreTelephony. Original FCP41 stops at PDFKit before main. See
`work/editor-volume-sc-avf-integration-20261110/normal-build.json` and
`work/editor-volume-sc-avf-integration-20261110/probes/result.json`.
Original VLC also passed the full playback acceptance on the new ordinary
runtime. See `work/editor-normal20-vlc-20261110/NVIDIA-normal20-full-1/result.json`.

The requested REA analysis ran locally on the original Jianying 5.5.0 x86_64
code. REA reports 45 direct launcher loads and 116 direct Creator loads;
these are static declarations. Ghidra decompiled the actual launcher path
that loads libVECreator and then finds entryPoint, plus the separate tool
argument check. The J42 original trace with real bounded pmenergy/pmsample
providers reaches launcher main and returns 156 after libttvecodec fails
the CoreFoundation ordinal for NSURLVolumeIsEjectableKey. Creator entryPoint
and a usable window have not been reached. The same codec function statically
requests the volume name, ejectability and removability, enumerates mounted
volumes and creates a Disk Arbitration session. See
`work/jianying-rea-startup-20261110/startup-dependencies.json`.
REA additionally traced the shipped network library and Qt Cocoa plugin's
41 direct load commands. Its macOS-native inspect-macho operation was
unavailable on Linux. The successful portable dyld graph and the existing
independent Mach-O records supply the static evidence.

The FCP38 diagnostic with the real Swift Dispatch, CryptoKit and Network
providers stops at libswiftAVFoundation before main. FCP40 with the real
asynchronous-duration implementation maps 170 images and next requires
QuickLookThumbnailing before main. A Swift client loads the original clip's
15.05-second CMTime and preserves actual NSError failures. A separate
AVAssetExportSession source candidate passed independent AAC range and MOV/MP4
packet round-trip tests on both backends. Composition, audio mixes and real
editor export remain pending. See `work/avasset-export-source-private/delivery.json`.

The QuickLookThumbnailing implementation reuses the existing image/PDF
decoder and asynchronous dispatch. Its NSImage CGImage initializer reuses the
existing conversion and bitmap ownership. Bitmap and PDF tests each pass 18
checks per backend, including pixels, scale, real errors, asynchronous completion
and image lifetime. FCP42 in the diagnostic graph advances to the missing
Swift StringProcessing image before main. The five-path candidate is now
integrated into normal21 alongside PDFKit, explicit PDF box rendering, the
GLKMatrix4Identity data API and the CoreTelephony image identity. The latter
exports zero APIs for the audited load-only dependency. Ordinary PDF checks
pass 85 checks and 800 threaded queries per backend. GLKit data checks pass 27,
image identity checks pass four, and thumbnail/NSImage checks pass 18 per backend.
Old CT/GL/PDF probes were relinked from unchanged sources to the standard System
ABI, including the shared PDF box forwarder. Video thumbnails and full framework/native-archive
coverage remain pending. See `work/fcp-quicklook-thumbnail-source-private/delivery.json`.
The ordinary source admission and acceptance are recorded in
`work/editor-pdf-quicklook-glkit-integration-20261110/normal-build.json` and
`work/editor-pdf-quicklook-glkit-integration-20261110/normal-probes/result.json`.

Normal22 adds the unmodified official Swift 6.0.3 regex parser, engine and C
Unicode tables, locked to commit 9c50f6da9be4b4a828cec31adbef758a6c3673d6.
Its Apache-2.0 license with the Swift Runtime Library Exception matches the
existing preserved Swift license. The ordinary build preserves all 102 normal21
artifact hashes and adds five recorded products. All five actual PMLCloudContent
strong regex imports match. Actual regex matching, capture groups, Unicode,
graphemes and syntax failures pass 26 checks per backend. See
`work/swift-stringprocessing-source-private/normal-build.json` and
`work/swift-stringprocessing-source-private/normal-probes/result.json`.

Ordinary J45 reaches launcher main and maps 178 images before Creator loading
fails at Foundation's NSPointerArray class. Ordinary FCP45 maps 173 images and
stops before main at CMTimeAbsoluteValue. Its main executable also declares
CMTimeMultiplyByFloat64. The codec's pointer-array selectors include weak object
storage, addPointer and compact. These concrete gaps are recorded in
`work/editor-normal22-startup-gaps-20261110/direct-gap-groups.json`.
Original VLC on normal22 again passes the complete test clip with 361 NVIDIA
decoded frames, 365 direct GPU draws and zero observed CPU transfers. See
`work/editor-normal22-vlc-20261110/NVIDIA-normal22-full-1/result.json`.

Normal23 admits ten source paths for NSPointerArray strong/zeroing-weak object
storage and CMTimeAbsoluteValue/CMTimeMultiplyByFloat64. The array reuses Mine's
existing object ownership and weak-runtime helpers with stable slot addresses.
Holes, compaction, copying, enumeration, resizing and object lifetimes pass 21
checks per backend. Raw pointer policies, custom functions and pointer-array
coding remain unimplemented. Exact rational time vectors, including large
values, rounding, epochs and overflow, pass 87 checks per backend; native macOS
edge-case parity is not established. Native, Guest and all configured Swift
runtime targets complete, recording 109 artifact paths. The earlier all-target
attempt failed in the existing iokit-catalog test's unresolved SUD helpers;
that separate failure is preserved, not reported as a successful all-target
build. See `work/editor-pointer-time-integration-20261110/normal-build.json`
and its `normal-probes/result.json`.

Unmodified ordinary J46 passes the NSPointerArray binding and next fails at
kCGColorSpaceDisplayP3 in libttvecodec. FCP46 passes both new time operations'
bindings and next fails at CABasicAnimation. J remains in launcher/Creator
loading and FCP remains before main; neither has a verified editor UI. These
CPU-only runs are in `Jianying-frozen-original-46` and `FCP-frozen-original-46`
under the existing expat/opencl/caustics/sound checkpoint. REA's launcher
decompilation and the subsequent volume-call disassembly already informed the
normal20 volume implementation; the startup report now records the normal23
successor and its actual next gate.

Normal24 admits twelve source paths for calibrated Display P3/BT.2020 RGB and
gray ICC handling, real Little CMS conversions, bitmap image drawing and path
clipping, shared AppKit image conversion, and out-of-line rectangle exports.
It reuses the already locked MIT Little CMS source; generated profiles do not
contain macOS profile bytes. Required Native/Guest/configured Swift runtime
targets complete with 111 recorded artifacts. Ordinary SUD and ptrace runs
each pass 134 color checks against independent matrix/TRC expectations, 58
image/clip/alpha/rotation checks, and the existing 1,416 text bitmap checks.
The codec's 55 direct strong CoreGraphics imports are now all present. See
`work/editor-p3-animation-integration-20261110/normal-build.json` and its
`normal-probes/result.json`. Native macOS pixel/profile parity, exact custom
ICC gamut classification, GPU color conversion, native display profiles and
non-bitmap CGContext integration are not established by these checks.

Ordinary J47 passes the color-space and other CoreGraphics binding gates and
next fails at ImageIO's kCGImageDestinationLossyCompressionQuality. Its codec
has nine missing direct ImageIO imports: three destination wrappers and six
quality/GIF property keys. Existing ImageIO already has a real PNG destination
core to reuse; JPEG/GIF workflow coverage remains separate. FCP47 remains at
CABasicAnimation. Across 61 actually mapped original FCP bundle images, twelve
consumers declare 103 unique strong QuartzCore symbols; 88 are absent (20
classes, four metaclasses, eight functions and 56 data symbols/constants).
This audit covers static imports from those mapped images, not a complete UI
requirement or observed invocation list. See `quartzcore-loaded-consumers.json`
and `next-imageio-direct-gaps.json` in the normal24 checkpoint. Neither editor
has a verified usable UI. Two subagent assignments are queued in pending_init;
another reports a usage limit. Queued work is not active parallel execution.

The isolated WKWebView implementation passed navigation, progress observation,
JavaScript callbacks and AppKit snapshot drawing on KWin Wayland with both SUD
and ptrace. The isolated MPSGraph Float16 successor passed 24 bit-exact half and
mixed-precision checks and 16 Float32 regression checks per physical GPU. It
covers casts, convolution, ReLU, max pooling and sigmoid with device-resident
intermediates. See `work/webkit-wk-view-source-private/view-acceptance.json`
and `work/mpsgraph-float16-rte-private/physical-acceptance/result.json`.

Five reviewed obsolete build/dependency-cache directories were removed under
`work/cleanup-old-build-caches-20261110/cleanup.json`, freeing15.13GiB. Their
source trees and the current normal/selected runtime identities are preserved.
Low-space cleanup is authorized for obsolete caches, with active inputs and
current runtimes protected. Selected launchers are unchanged.

Earlier original-editor startup diagnosis (2026-11-10, unselected):
`work/editor-login-storekit-integration-20261110/STARTUP-BLOCKERS.md` and
`startup-trace-originals/results.json` supersede the older first-blocker reports
below. Normal Native `001dc476` includes default-off startup boundary tracing and
valid UTF-8 JSON paths. Unmodified Jianying maps72 images, reaches a QtQml
constructor, then faults in QtCore CPU detection at Darwin commpage address
`0x7fffffe00014`; main has not been entered. Unmodified FCP maps73 images and
fails during dependency loading at VAML's CoreML.framework; no initialization or
main transfer has occurred. Both original main hashes are unchanged.

The dispatch/mixed-Metal/Error/AIR-loop successor and the login-items/StoreKit
review-request subset passed a combined normal Guest/Swift/Native build. The
subsequent CFBoolean login-item input correction passed a normal component
compile/link and17 public checks; the whole Guest manifest has not yet been
regenerated for that correction. Actual owned Wayland hide/unhide restores
content and geometry on the renderer identified as Intel Iris Xe; the requested
NVIDIA UI renderer was not selected in that test. This is an AppKit probe, not
editor UI acceptance. Original editors, full SwiftUI ABI, CoreML inference and
full GPU preview/export remain incomplete. Selected launchers are unchanged.

Earlier normal source increment (2026-11-10, unselected):
`work/editor-shared-next-integration-20261110/CHECKPOINT.json` records73 unique
source/recipe/license paths, normal Guest/Swift/Native build0 and Native
`06cb45fc`. This adds real Foundation string/data-owner, UUID and Array bridges;
the C/Swift CoreMedia time/range closure; Linux-backed thermal state and change
notifications; a real Secret Service generic-password backend; public Metal AIR
compute; and default-off Native syscall number/site attribution. Current normal
clients pass Owners34/UUID24/Array16/CoreMedia52/Thermal37. Public SecItem calls
pass32 checks through the same-process normal Native bridge to an owned real
provider, including binary values and persistence across daemon restart; normal
collection creation requiring interaction remains distinct and unproved.

Original unchanged editors now stop at72 images/Jianying MACH_RECV source and71
images/FCP StoreKit; neither has reached initializers/main/UI. The actual FCP
StoreKit consumer inventory names SKStoreReviewController, rather than purchase
or receipt APIs. Dispatch MACH_RECV/PROC EXIT and mixed Metal command successors
are source-integrated with normal rebuild pending under
`work/editor-events-mixed-integration-20261110`; these are not yet part of this
73-path normal checkpoint.

A later bounded original Jianying composition uses the normal rebuilt Native
`b402731d` and the real source-built dispatch event component. It resolves both
new event types and next stops at `kLSSharedFileListItemLast`, still before
initialization. Error/CFError and generic AIR natural-loop sources are also
integrated into the successor with Guest/Swift/engine rebuild pending; its
`SOURCE-CHECKPOINT.json` preserves these proof levels. Private natural-loop
clients execute four additional original deflicker kernels on both GPUs, while
the compilation inventory advances from12 to20 compute records; half/sampling
and more control flow remain unsupported.

Private public Metal compute executes unchanged original deflicker kernels on
both Intel and NVIDIA; the mixed AIR/render/MPS candidate also passes actual
offscreen pixel/order/partial-submit checks on both vendors. Those candidate
graphs remain separately identified from the current normal installation and
from original-editor preview. The Native1e4 opt-in and a profiler-only successor
also pass original VLC361-frame A/V; remaining Native traps concentrate in libc
syscall sites, with counts not representing CPU-time or latency percentages.
Full VLC/NSSound/editor UI/GPU/export, native signal-safe passthrough, all shaders
and end-to-end zero-copy remain incomplete. Selected launchers are unchanged.

Earlier normal source increment (2026-11-10, unselected):
`work/editor-security-audio-integration-20261110/CHECKPOINT.json` records80
implementation/recipe/license paths: complete source-built Mbed TLS Security
certificate/policy/public values, real malloc/zone CF allocators and accepted
NoCopy paths, frozen Swift Data/ObjC/error/typed-SDK support, an independent
ObjectiveC overlay prerequisite, and real SoundAnalysis streaming inference with
locked open YAMNet resources. Normal Guest/Swift and Native builds pass. Current
optimized Data clients pass62 checks on both Foundation ordinals; Security59,
certificate58, allocator133 and default-resource classifier smoke pass on the
same current graph. The classifier uses an alternative open model with three
semantic aliases; Apple Version1 taxonomy/calibration parity remains open.

Native is now `1e4a8168`, byte-identical to the focused default-off SUD bridge
candidate. Its four-source change routes only Mine-owned identity/lock calls
through the existing immutable gate. The300000-query CPU micro-workload adds
zero Native SIGSYS in opt-in mode; residual traps and full application costs
remain. Original VLC --version passes both requested backends with opt-in;
current candidate A/V/GUI acceptance is pending and selected launchers are
unchanged. Actual original editor entries advance to72 images/Jianying thermal
notification and68 images/FCP libswiftCoreMedia; neither has entered init/main/UI.
The earlier System/URL/Combine source increment is also normally built, with
original Apple Combine ABI still unproved.

`work/air-intrinsics-integration-20261110/CHECKPOINT.json` records generic AIR
casts, shifts, signed division/comparisons, vector shuffle, undef and math
lowering. Same original50 metallibs now lower12 compute records/10 unique
kernels versus1 earlier, with no previously supported regression. Actual
unchanged kernel00/19/20 execute and match guarded pixel references on Intel Xe
and RTX2050. These use the standalone Vulkan executor and explicit staging;
public Metal compute, editor preview and zero-copy remain separate unfinished
work. No official extracted library code was incorporated.

Earlier shared source increment (2026-11-10, unselected):
`work/editor-normal-closure-integration-20261110/CHECKPOINT.json` records 72 changed
source/recipe/license paths and the actual normal Guest/Native/Core/ObjectiveC/
CoreGraphics/Foundation/NaturalLanguage build. Native is `a1672125`; source-built
SwiftCore remains `b4188e64`. This includes the official unmodified SQLite3.49.1
normal dependency, real CoreData SQLite relations/transactions, CF distributed
IPC/TIS/CFSet descriptor/CoreText data/shared CFNull, real AVFAudio PCM objects
and AVFoundation reexport, and the existing MIT CommonCrypto AES EVP adapter.
NSSound additionally fixes four reproduced PCM problems: fractional AIFF refusal,
CAF duration truncation, explicit AIFF Center being treated as MONO, and excess
SSND frames escaping the declared COMM frame count. Original timing is retained;
the old40-byte PCM ABI remains, with an additive24-byte timing query.

On that same normal graph,36 fresh CPU runs pass across requested ptrace/SUD;
SQLite independent writers/readers demonstrate actual lock contention, rollback
and WAL/integrity; CF callbacks cross real process IPC. Fresh NSSound value,
layout/sample/WAVE/copy/archive clients and owned six-channel fractional Pulse
playback/pause/seek/stop/completion/weak-release pass. The default Pulse sink and
source are unchanged and owned resources are removed. Four actual Intel/NVIDIA
RGBA8/BGRA8 Metal draws pass with validation0 and final live0; this is offscreen
basic drawing, not original editor shaders or Wayland UI acceptance. Unmodified
VLC3.0.24 --version returns0 in both requested backends. Current normal-composed
original Jianying maps71 images and stops before init/main/UI at
`___opendir2$INODE64`; FCP maps67 and stops before init/main/UI at SoundAnalysis.
Selected launchers and original binaries are unchanged. CoreData uses a Mine
schema, not Apple's existing private store format. Full NSSound/native timing,
VLC workflows, original editor UI/GPU/export, SwiftUI, remaining Swift bridges,
Native SIGSYS cost and complete zero-copy remain open. Combine and opendir/syscall
have separate real private source deliveries pending the next normal integration;
URL and genuine SoundAnalysis classification work are active.

The local video launchers select
`work/vlc-ui/installed-vlc-layer-menu-keyboard-coregraphics-swift-sud-gpu-20261110`,
Native `cc9c6eda`, with the existing local SUD default and ptrace override.
The generic CLI probes SUD before application code and falls back to ptrace
where that facility is unavailable. The selected record is
`work/status-layer-release-private/CHECKPOINT.json` (`d80df8df`). Its base is
`work/keyboard-swift-release-private/CHECKPOINT.json`, freeze `0e4e5cf9`:
1410 source inputs, 65 core leaves, 28942 installed files and 74 symlinks.
It includes compositor-backed TIS, nominal Swift CGFloat, the Foundation
CoreGraphics re-export and real font metadata. Normal build/install, both
36 CTest/421 loader runs, installed CPU/sound, both-GPU media/Metal/MPS and
22 GUI bounds passed before selection. Each original clip decoded/exported
361 frames, with cumulative CPU video transfers and final live resources zero.
The incremental selection changes only the status-menu helper binary (`1da15ea5`)
and its corresponding source/license records. Custom menus use optional system
LayerShellQt for logical panel coordinates, screen-edge placement, outside-click
dismissal and normal submenu tracking. Focused1x/2x fixtures pass; the final helper
also renders original VLC metadata/buttons/time and handles resume/pause/resume
and Quit0 through a visible nonactivating panel on actual Intel playback at2x.
Its menu maps to1189,64 for the panel anchor1264,64, within the1440-wide output.
Software llvmpipe video CGL initialization failed; dummy-video custom rows were
blank. These retained failures do not establish software-path parity. Full VLC,
physical latency, end-to-end zero-copy, SwiftUI and platform completeness remain open.

The requested editor-wide dependency audit is complete: 206 Jianying and147 FCP
x86_64 images, resources, independent process entries and dynamic-lookup hints.
The dependency audit is summarized here.
It separates selected, source-only and private semantic evidence; static imports
do not establish execution order or full API behavior. Existing real private
stages should be integrated from source into the current normal graph before
duplicating them. Shared Swift Foundation bridges, Jianying Qt/Cocoa interfaces,
FCP SwiftUI/Combine/CoreData and actual media/Metal workflows are separate work
streams. Neither original editor has reached main/UI in Mine. No application,
GPU or VM was executed for this audit; the selected runtime is unchanged.

Following that audit,19 shared source/lock paths for CFRuntime, Swift geometry
and NSDateComponents are integrated into the current normal source graph.
`mine_swift_foundation` builds successfully with the same SwiftCore `b4188e64`.
The current normal runtime passes CFRuntime36, components29 and CGPath36 checks
per backend, existing AppKit paths/font-data and both original Foundation Swift
ordinals. Ordinary Swift Foundation-only geometry and CGPath CF ownership/true
weak deallocation pass; original VLC `--version` passes both backends CPU-only.
The scalar ABI check additionally uses the explicit finite own EdgeInsets fixture;
normal SwiftUI is still absent. See
`work/editor-common-source-integration-20261110/integration.json`.
The shared CGPath implementation extends the existing font-outline object and
reuses AppKit curve mathematics; mutable/copy/transform/shape/arc/bounds/apply
and ARC-audited public factories now have finite CPU and Swift execution evidence.
CGPathApply also feeds real NSBezierPath CPU bitmap painting. This does not prove
full RenderBox/SwiftUI or GPU path rendering. The selected playback runtime and
default-off Native performance candidate remain unchanged.

The next source integration now includes genuine CoreData MOM metadata/templates,
main/private context queues, NSString/String/UTF-16 Range bridges and AppKit
accessibility, committed input and tracking. The full normal SwiftFoundation build
passes after adding AppKit's actual C dispatch dependency. Current-SDK clients run
20 times successfully across SUD/ptrace: four original MOMs984 checks, queues130,
weak registration164/72 deallocations, String/Range105, plus AX/locale/IOSurface/input.
Reused older input tests exposed real contract gaps; three normal AppKit units were
corrected/relinked, and134 input/index/legacy checks pass per backend. Pointer
dispatch indexes only registered views:1024 untracked leaves require zero subtree
getter calls. This is not a physical input-latency measurement. Evidence is
`work/editor-implementation-integration-20261110/delivery.json`.
Its fixed normal Native54/System183/Foundationf84/CF71/CGecde/CoreDatadf4 graph
is distinct from the selected playback runtime. Replacing only common leaves in
the existing genuine private editor graph preserves original Jianying's71-image
TIS-notification bind boundary on both backends; no editor main/UI is claimed.

A separate source candidate removes the unused second Vulkan device in Native
Metal and implements real private-storage RGBA8/BGRA8 render targets. Normal Native
build and targeted same-normal Metal compile/link pass. Intel and NVIDIA each run
both formats: one real draw/submission, correct interior/clear pixels, validation0
and final six resource counters0. Explicit readback is a validation operation;
this is not editor presentation or end-to-end zero-copy. Native `aa6ec2fc` and
Metal `c4a6b751` remain unselected. See `work/metal-single-device-private/delivery.json`.
Original VLC `--version` passes both backends with this candidate/current source.
Full VLC/media/input acceptance is still required before selecting it.

Further private deliveries are ready for the next source integration: real
ObjectiveC+NaturalLanguage normal targets, CoreData SQLite with original MOM
relationships and transactions, and the CF distributed-notification facade.
They are not silently part of the Root/selected runtime. A public-fact-derived
TIS data successor advances original Jianying to `kCFTypeSetCallBacks`; direct
current-macOS raw-data calibration and actual keyboard event production remain.
FCP's last original run is still65 images / SoundAnalysis, without main/UI.

The subsequent NDR/scandir/TIS-before-first-window source composition was
normally built and installed (1413 inputs), with both 36/421 runs passing;
it is not selected. The current source additionally implements real Darwin
record locks, BSD flock and fchown for disk databases. Its Native target and
strict private System build pass. Two backends pass actual cross-process lock
conflicts, blocking wakeup, owner PID, close-release and 64-bit ranges. An
internal flock/stdio bridge-name collision found during integration was fixed;
the original failure is retained and both stdio controls now pass. Further work
uses short relevant checks rather than repeating the complete corpus.

Final Cut Pro is actively being brought up in a private source-built composition.
Its unchanged original entry now loads 65 images and stops at
`/System/Library/Frameworks/SoundAnalysis.framework/Versions/A/SoundAnalysis`. This composition is not the selected VLC
runtime. Loaded-image counts measure loader progress, not application completeness.
After real SQLite disk/WAL support, three resolver APIs now marshal the host
configuration into the Darwin ABI without exposing Linux `res_state` storage.
The real licensed Swift5.0 ObjectiveC overlay was compiled with Swift6.0.3 and
passes22 checks on each backend, including actual autorelease lifetime witnesses.
The source-built Swift6.0.3 Concurrency/Synchronization runtime now runs ordinary
async/await, MainActor hops,20 actor tasks, timed continuations and cancellation
on both backends in the FCP composition. The clock resolution bridge queries
actual mapped host clocks. Vouchers and inherited Darwin thread QoS are not
implemented; the upstream fallback is explicit. Subsequent genuine source stages
add Swift os logging/signposts, finite CloudKit value/operation APIs, the licensed
swift-system overlay, AppleArchive file/temporary byte streams, and the complete
historical Swift5.0 CoreFoundation `_CFObject` protocol overlay. CloudKit reports
unavailable service errors; no cloud service success is simulated. Archive codecs
and the complete modern Swift CoreFoundation SDK remain unimplemented.
The latest overlay passes24 semantic checks on each backend, including actual
CFHash/CFEqual/default Swift protocol methods and object lifetime. At that stage,
both original FCP runs stopped at the next Dispatch load and retained the unchanged executable
SHA-256. Current evidence is
`work/final-cut-swift-corefoundation-private/delivery.json`; earlier stages retain
their raw observations. The subsequent genuine Darwin Swift Dispatch overlay
passes17 checks on each backend over the existing ObjC dispatch engine and
covers all10 strong SwiftDispatch import names in the supplied FCP package.
The latest loader evidence is `work/final-cut-swift-dispatch-private/delivery.json`.
Mach receive/send, memory-pressure, proc and vnode event sources remain missing;
several are real strong dependencies in later FCP components and remain required.
The subsequent genuine MLCompute device/dense-descriptor/tensor-data source stage
passes39 CPU checks per backend; its GPU factory delegates existing Metal but was
not executed. Graphs, operators, training and inference remain absent. Current
MLCompute evidence is `work/final-cut-mlcompute-private/delivery.json`.
The reused real CoreImage bitmap/crop/custom-filter stage and minimal current
CoreVideo BGRA fix now pass52 image+15 RGB-tag,1839 BGRA and2319 NV12 CPU checks
per backend. Latest loader evidence is `work/final-cut-coreimage-private/delivery.json`.
Only13 of46 whole-package strong CI imports are covered; RAW/built-in filters/GPU
contexts and complete color management remain incomplete.
The subsequent genuine ICU NLTokenizer stage passes35 checks per backend and
advances the original loader to SoundAnalysis. This is finite UTF-16 tokenization,
not a complete NaturalLanguage framework. The later real Swift tokenizer overlay
now compiles and runs24 checks per backend after the shared string/range bridge;
the private normal ObjectiveC/NL target also passes CNL35 checks per backend, but
is not yet integrated into Root's normal build. SoundAnalysis needs
actual audio classification/model semantics, not a fixed result or level meter.
Latest evidence is `work/final-cut-nltokenizer-private/delivery.json`.
FCP has not reached initializers, main, a UI, editing or GPU acceptance.

The genuine MIT Compute/OpenObservation backend and selected OpenSwiftUI
Graph/GraphValue/PropertyList sources compile and run dependency/caching/projection
clients. A subsequent private Environment/Preferences/Transaction data stage
passes41 checks per backend; its SwiftUI image overlaps20 of FCP's371 strong
import names, which is name evidence only. View/DynamicProperty/layout/hosting,
rendering and application validation remain. Combine is absent; existing CoreData
InMemory clients do not supply FCP's MOM/relationships/SQLite/migration needs.
This is not a full SwiftUI implementation or FCP launch result.
The common dyld SDK/module and minimum-OS query source is now integrated. It
reads the actual main Mach-O load commands rather than the selected OS profile;
the targeted current-source compile passes. Its private source-built semantic
control passes40 checks across both backends, with4 unsupported release-set
cases explicit. No selected runtime was changed by this source-only integration.

The current source also implements malloc_logger callbacks using existing Mine
allocators, including real malloc/calloc/realloc/free, zones, aligned and batch
allocations. Two backends pass100 checks with823 callbacks each, nested allocation
suppression, per-thread callbacks, pre-free ownership and preserved errno.
Disabled logging avoids the callback/TLS path. Existing allocation checks pass.
Task/thread exception APIs report the unavailable routing capability with
KERN_NOT_SUPPORTED; no handler installation or delivery is claimed. The x86_64
kernel VM page geometry fields are now exported. CoreFoundation re-exports the
existing Foundation NSDefaultRunLoopMode object, preserving its provider.
Subsequent private Jianying compositions implement finite certificate/CSSM APIs
using real DER parsing, then genuine ICU-backed NSRegularExpression matching,
UTF-16 capture ranges, enumeration and replacement. The regex stage passes45
checks per backend and preserves the true Swift Foundation object/CoreGraphics
re-export. Its six-path source patch is now integrated and both new units compile
against the current SDK; the selected Foundation binary is unchanged. Opaque
lookbehind combined with WithoutAnchoringBounds retains the documented ICU6067
limitation; no complete regex/native parity is claimed. The subsequent private
SystemConfiguration stage passes31 checks on each backend with actual namespace
queries and proxy-change CFRunLoop callbacks. Scheduled1Hz snapshots imply about
one second of notification latency; an event-driven successor remains needed.
Original Jianying passes that binding and the existing fchown implementation.
This loader result does not establish execution of the original watcher. Mine
reuses the real Native bridge, then adds the documented AppKit notification key
without fabricating a cold-launch payload, and re-exports the existing Gregorian
identifier from Foundation. The4-path common-source delta is integrated, and
private checks pass7/10 cases per backend respectively. A subsequent private
NSDateComponents/ICU calendar stage passes29 checks per backend; its source is
now integrated and verified in the current normal graph. At that private stage,
original Jianying stops at
`NSAccessibilitySelectedChildrenChangedNotification`. The AppKit candidate only
compiles/links and has no semantic acceptance yet.
No main/UI or original editor GPU result is claimed.
The normal Native build and targeted CFRunLoop/MachVM checks pass; a new Mach
header include-path build failure was corrected without adding SDK paths ahead
of Linux system headers. See `work/editor-runtime-followup-20261109/delivery.json`.
The selected launcher installation remains unchanged.

An opt-in fast syscall entry now serves Mine's own non-cancelling Linux futex
and gettid bridge calls, reusing the existing immutable arena and signal-frame
projection. It does not interpose libc/driver entry points. Current normal Native
build passes;24 checks per mode cover six arguments, errno, timeout, signal
interruption/restart and reentrant callbacks. A200000-call synthetic loop takes
Native SIGSYS from200000 to0. Six real dispatch/thread/RunLoop programs pass in
both modes, plus two ptrace controls. Those programs exercise few fast calls;
this is not VLC throughput, latency or broad Native syscall overhead removal.
The switch MINE_NATIVE_BRIDGE_FAST remains off and the selected runtime is
unchanged. See `work/native-bridge-syscall-private/delivery.json`.

Cross-computer portability remains unproven and is paused at the user's explicit
request “移机打包先不要管了”. The owned Ubuntu build/continuation processes are
stopped, restart disabled, logs/build trees preserved; the normal Mine baseline
build had not started. No portability completion is asserted. Current local
binaries still require GLIBC2.43/2.44 symbols and the private NVIDIA adapter is
external. Resume this work only when the user asks; local generic API/GPU work
continues.

NSSound reads native by-data/reference keyed archives and modern/legacy sound
pasteboards, preserving original container bytes. Installed AAC, playing seek,
state/callback/lifetime and UID/live-device tests pass; seek retains19200 frames
with zero sample error. Native object archives now also pass installed reading:
conditional nil delegate, live delegate graph, playback-device UID and copy.
The device gate acknowledges each sampled phase before advancing. In the next
strict run, both the old selected runtime and the MPS candidate returned from a
paused device change while still on the old sink. A standalone public Pulse
observer measured the move notification3482us after the old success return.
The current platform bridge dispatches that real destination notification before
returning, within its existing deadline/cancel protocol. Both strict backend
gates pass without observer sleeps, retries or threshold changes. Older
unsynchronized-observer and real product failures remain separate raw records.
Copies preserve delegate/device/volume/reference, with native reset state.
The writer uses NSSoundPlaybackDeviceUID and omits the global registry name;
legacy Mine keys remain readable. The shared Foundation decoder recognizes
nonzero object-table $null markers, while the writer preserves a literal $null
string through a typed NSString record. Independent archive/null probes pass.
No Apple implementation, sound assets or fonts were imported. Native active
playback/callback timing, fractional rates and arbitrary channel layouts remain
outside the established native oracle; the latest8GiB USB-audio VM probe still reports zero CoreAudio endpoints despite
QEMU device enumeration. Active sound was correctly skipped, both own WAVs have
zero frames, and no active-playback parity claim is made. The guest is shut down
cleanly; the endpoint cause remains undetermined. A new same8GiB read-only
attachment diagnosis subsequently met its RAM gate and booted, but the graphical
session turned into a console after payload launch. A graceful ACPI request did
not finish before the900s cap; actual exit124/PID0 is preserved, not a successful
reference. No new HAL endpoint result or activeSound parity is asserted. Base
and prepared source/payload are unchanged; output disks were not read on the
host. See `work/reference-vm/audio-endpoint-readonly-20261109/run-checkpoint.json`.

NSSliderCell restores inherited cell flags plus vertical/tick settings from nibs.
Its measured intrinsic thickness matches16 native cases. Original VLC Audio
Effects now has full-height vertical sliders at2x; real Enable/preamp/Disable
operations change two owned audio channels and restore their original levels.
The fixed VLC equalizer applies a .25 input factor at neutral settings. Switching
still exposes approximately one second of transient silence; this is a steady
filter-effect pass, not seamless audio or full EQ/compressor/spatializer coverage.
Raw cell/knob/bar/alignment metrics are not fully native-equivalent.

NSAlert retains its authored native-tested button/footer metrics. Fresh original
VLC metadata prompts are readable/clickable at1x/2x. Installed SNI custom-popup
tracking, close/removal races and original VLC2x Pause/Resume/Next/Previous/menu
Quit pass. All seven GUI stages exit0 without killing the application. Late owned
KWin config residuals are recorded and removed only after checking process
ownership. Plain-host opened/closed integration remains private and unmerged;
modern material/accent/font/chrome parity and physical input latency are unproven.

The selected normal runtime plays the user's original MP4 on Iris Xe and
RTX2050 with VT/CVPX hardware decode, GPU UI, direct CGL and owned Pulse output.
Both SUD actors exit0 and have actual TracerPid0/Native inode identity checks.
All361 frames are decoded/exported per vendor, imports726 and direct Draw365
on each; cumulative CPU map/download/upload/fallback counts are0 and final
live/pending/unsafe/binding counts are0. Ten sparse frame oracles have minimum
correlation .9847448 Intel/.9847451 NVIDIA; aligned audio is13.6693s/.9934973
and13.8133s/.9940640 respectively. Original3048 app entries remain unchanged.
Exact records are under `work/cf-titlebar-pulse-canonical-private/media`.
The pinned MIT private NVIDIA VA-API adapter remains external to system driver
packages. It still performs361 GPU export copies/zero host copies; Intel driver
internal copies are uninstrumented. CPU video transfer0 is not end-to-end
zero-copy, frame pacing, physical AV-sync or input-latency parity.

NVIDIA host Vulkan recovered after the user's reboot: Recovery Action=None,
Vulkan1.4.351/vendor0x10de. Its standalone Release Metal-subset suite passes12/12
without skips; native Wayland Vulkan presents120 frames and exits0. Iris graphics
regressions also pass. Generic UI sliced-image/gradient fixes now pass the normal
suite on unchanged pixel thresholds. External-FBO state checks preserve exact
captured bytes across legal vendor clear quantization. The final shader keeps
ordinary opaque linear gradients on a lightweight path: measured cold Iris UI
initialization is about141ms rather than the intermediate5.4s regression. Complex
strict-gradient first-use compilation remains expensive; no global latency claim.
Initial GSP timeout cause is still undetermined.

The selected normal installation now contains the measured RGBA/BGRA Metal and
MetalKit presentation slice. Each vendor passes89 Native interop checks and the
Guest presentation fixture: two GPU frames use zero CPU image transfers and no
producer wait; an actual CPU NSView oval mask triggers exactly one393216-byte
late readback, followed by successful GPU presentation. Independent98304-pixel
screenshots keep the original channel-error limit1. Validation errors and all
six live-object counts are0; actors exit normally. The explicit CPU fallback
and corrected external-fence failure states are included in canonical source.
Five own MIT DSOs are built/installed normally with relative RUNPATH. LLVM,
SPIRV and Vulkan headers have pinned origins/licenses and rebuild records.
This is not full Metal, original editor GPU, multiple independent GL-context
coverage or decoded-video zero-copy. See
`work/gpu-canonical-integration-private/CHECKPOINT.json`.

The measured NV12 leases, stable no-map metadata and finite GLSL110/120 scalar
rectangle-sampler lowering are now canonical and selected. Unsupported/shared
rectangle use retains a late CPU fallback. A real shared cross-context relink
negative exposed stale sampler metadata; the minimal correction refreshes shared
usage, and both GPUs pass15515 strict installed checks, including the independent
pixel oracle, writable access and teardown. Root verified frozen source paths
before applying only the18-path base plus two-path correction. See
`work/gpu-nv12-cgl-metadata-draw-private/delivery.json` and
`work/gpu-nv12-cgl-shared-relink-private/delivery.json`.

The first normal SUD loader gate caught an existing worker-abort/lazy-join test
race: the old selected Native also produced loader_busy. Priming the join bridge
in the authored fixture yields64/64 strict old/new SUD checks, then both complete
normal suites pass. Fatal diagnostics still avoid waiting on a busy loader, and
all annotation assertions remain strict. Original failures are retained.

Production SUD, static exec normalization, namespace mapping and owned-pipe stdio
remain in the selected runtime. The two original media runs have Native traps
378432 Intel/411296 NVIDIA, external SIGSYS0, and no original DSO text patches or
LD_PRELOAD. These counts do not establish CPU/FPS/latency improvement. The
faithful nonactivating layer-shell panel preserves keyboard focus; both actual
2x runs pass11 main bounds samples each, pause/resume and menu exit0. Root viewed
the full images. Generic inactive/background origin and popup global placement
remain incomplete; no global Wayland coordinates were invented. Earlier genuine
background-grow failures remain immutable.

A separate NVIDIA capability stage now verifies actual opaque NV12 direct output
into one externally allocated CUarray per slot: eight async decoded frames,
first two plane oracle comparisons exact0, MapVideoFrame0, explicit GPU copies0
and ten masters created/destroyed cleanly. Its two CPU downloads are explicitly
oracle-only. This private decode slice is not connected to EGL/display or the
selected product; interop/driver internal copying and end-to-end zero-copy
remain open. See `work/nvdec-opaque-decode-private`.

The permanent SUD BLOCK selector still routes ordinary Native syscalls through
SIGSYS/trusted thunks. Earlier same-Native evidence established that consuming
the NSRunLoop main-queue eventfd before callbacks preserves concurrent/nested
wakeups and reduces playback traps5,659,381→381,942; consuming it afterward loses
a wake. Those are call counts, not CPU/frame-rate/latency percentages. The
runloop fix is selected; remaining Native cost and broader performance are open.
See `work/sud-fs-gpu-canonical-private/CHECKPOINT.json`,
`docs/syscall-dispatch.md` and `work/runloop-dispatch-wake-media-private/delivery.json`.

The native original Jianying5.5.0 VM reference reaches home/editor, imports the
user's PV.MP4 and shows timeline thumbnails/waveforms. Metal enumeration is0 and
logs report NullRenderer; black preview and exit137 have unknown kill origin.
The original Mine editor remains at QtCore/CoreFoundation metadata, before
CoreImage/MPS mapping on the new baseline. A private current-backend MPS successor
supplies all18 statically required imports with real, bounded Float32 activation,
pooling, Pad, convolution, scalar-only transpose and bilinear/Lanczos math.
Each vendor passes66 new CNN checks and179 scale checks per private/external
mode; earlier seven-operation82/15 checks remain separate. Fixed numerical
thresholds and GPU resource/async/failure gates are retained. Multichannel
transpose, packed multiple public scale destinations per command, native pixel
parity and full MPS remain unsupported/unverified. See
`work/mps-cnn-convolution-private/delivery.json`. Root independently verified
all30247 frozen leaves and admitted30 code paths into canonical for normal
validation, preserving all selected NV12 deltas and excluding the stale
LICENSE/docs manifest entries. The initial normal MPS candidate d1b63790 passed both vendor GPU/media/GUI gates
but was withheld after the strict sound move failure. The current6bd1f08c normal
release includes the real Pulse completion fix and passes the unchanged gate
on both backends. MPS seven82, CNN66, private/external scale179 each and native
state15 gates pass on both GPUs in the selected installation. Full MPS and
original editor UI/GPU remain unverified.

An actual99-image strong-import audit distinguishes weak refs and finds462 CF
names, originally346 absent exports, including59 metadata/data/class entries.
These are closure gaps, not346 executed startup failures. A private real
NSDateFormatter/ICU CF metadata slice passes468 checks per backend; a shared UTI
registry passes47 checks and800 concurrent queries. The following titlebar
accessory implementation passes57 CPU checks per backend/scale combination and
advances the unchanged original editor to QtNetwork's SystemConfiguration
kSCPropNetProxiesExceptionsList. Root review found hidden side accessories still
occupy/draw their slots. The same24-check probe reproduces8 failures on the old
image and passes after the three hidden-layout checks are corrected, along with
the earlier57 checks in all backend/scale combinations. Root admitted these
41 CF/UTI/titlebar/Pulse paths plus the normal linker search-root fix; normal
installed acceptance now passes on the selected runtime. The original editor has not entered UI or called MPS. No old parallel
Base implementation or NULL/ignored-property shim is reused. Native CF date
symbol/key/type/value comparisons match42 key-locale entries, with two default
format differences retained explicitly. These private stages are not selected
product/editor acceptance.

The supplied FCP11.2 DMG contains unencrypted x86_64 code requiring macOS15.6.
A private selectable15.6 target preserves13/14 defaults. Actual native UTI,
Quartz and PDF reference programs now exit0; their synthetic inputs and system
metadata are frozen in work/reference-vm/public-oracles-cold-20261109. A strict
UTI probe aborts on nil identifier with NSInternalInconsistencyException; its
later cases were not exercised. No Apple implementation bytes were exported.
The new private PDF slice reuses the existing isolated Poppler helper, adds real
five-box thumbnails and matches the observed aspect-fit sizes and weak-load
lifetime behavior. Three targets each pass85PDF/47UTI checks and800 concurrent
queries, with FD6→6. The old crop raster stays byte-identical. UTI semantic JSON
matches with explicit fixture-URL and unmatched dynamic-wire-ID exclusions.
A partial Quartz umbrella reuses real QuartzCore/PDFKit, following the measured
reexport ownership; unsupported ImageKit/QC/QL/filter frameworks are not invented.
An earlier FCP stage passed the real libxml2.2.dylib and ColorSync loads, then
stopped at private ViewBridge.framework from ProExtensionSupport. The private guest library uses the MIT Apple OSS
libxml2-39.8/2.9.13 source,1681 real exports and only public System/iconv ABI;
no opaque host-XML layout substitution is used. Three target profiles each pass
81 checks,320 concurrent parses, allocator/lifetime and FD stability gates.
A real native ColorSync observer has now exited0 with three own ICC profiles
and12 transform queries; raw header/tag/LUT/constant results are frozen under
`work/reference-vm/colorsync-cold-20261109`. The VM shut down cleanly. A private profile/CMM
slice using MIT LittleCMS now passes312 strict checks and320 concurrent
transforms on each of three targets. Native LUT samples differ by at most one
UInt16; tag order and mutable serialization/MD5 differences remain explicit,
with own serialized-data ICC MD5 independently verified. No Apple profile bytes
or implementation were imported. FCP has not entered initializers
or main; SwiftUI/Combine/CoreData and a larger framework closure remain. The
supplied mirror's Apple trust chain is not certified by extraction.

Private NSXPC now has anonymous bidirectional calls, object proxy leases,
bundled Application-service activation and named internal interfaces. The latest
wire4 slot/owner-epoch/object-ID stage passes six backend/profile groups:81 client
and13 server checks, with the earlier strict103/6, proxy40/7 and service110 gates
also passing; all24 owned child services are reaped. Constructed stale send/reply
negatives verify generation isolation, and selector/slot class policy is checked
before decoding argument objects. The original exported interface is preserved.
Native ViewBridge metadata was measured on macOS26.6.2, followed by clean VM shutdown. The private CPU actor successor4e8f242f fixes actual reply-before-decode export lease and worker last-release races. Six backend/profile groups pass103 client/83 server checks plus five regression families (36 positive cases), with old deterministic negatives retained. That historical stage reached42 images and next required PlugInKit, without entering main/UI; the current45-image blocker is recorded above. Native metadata confirms PKPlugIn is a protocol and PKProtocolAttribute is NSExtensionPointName; discovery/extension hosting remains incomplete. Full minimal source admission is being prepared.

The private Swift6.0.3 source build now produces an actual Darwin Mach-O
libswiftCore with ObjC interop, full Unicode data, stable ABI and library evolution.
Own programs pass ptrace/SUD on13/14 with runtime input, collections/COW, Unicode,
generics/existentials, weak/deinit, closures, Mirror/KeyPath, throw/catch, SIMD and
Float80; an ObjC retain/message round trip also passes. The strict linked runtime
has15271 external definitions; FCP469/470 and Jianying1267/1267 import-name matches
are only symbol-name coverage, not full ABI or original-app validation. The one missing name swift_coroFrameAlloc is a weak import; all468 FCP
strong SwiftCore import names match. Swift overlays/Concurrency, SwiftUI and
CoreData remain required. Optional normal source-build integration is now complete (default OFF): Root builds and installs the real runtime, recompiles the eight installed-resource cases and passes them on both backends/profiles. Frozen checkpoint471b6bfd is under work/swift-canonical-integration-private; the previous60 core leaves remain byte-identical. NSString/CF bridging, NSLock and15.6/SDK-query successors are now normally selected in259b. The first private CoreData registry incorrectly held clean objects strongly. Its weak-registration successor is now in the normal canonical build and passes164 checks/72 deallocations per profile/backend; the prepared Native reference has not run. Complete CoreData, overlays/Concurrency and SwiftUI remain unimplemented.

The26.6.2 native titlebar oracle corrects prior assumptions: the ObjC array has no setter, duplicate add is idempotent, cross-window add transfers ownership, and Titled-only side accessories use28pt height while hidden geometry remains. Successora468dc7f matches104 measured relative fields; visibility/automatic sizing/style parity remains incomplete. The correction is normally selected in259b.

The Native syscall/ioctl fast prototype remains default OFF and unselected. NVIDIA CGL off/on passes15515 checks each, but VLC/on decodes361 and exports360, failing the existing per-frame gate. Hardware testing stopped, resources were reclaimed and no new Xid was observed. Reduced trap counts do not establish CPU, frame-rate or physical-input-latency improvement.


Full VLC acceptance remains false: the52-case matrix, capture/optical media,
HTTPS, conversion timestamps, remaining rendering transitions, frame pacing and
physical latency remain open. See
`work/vlc-ui/full-function-audit-private/current-coverage-20261108.json`.

The following private-candidate and previous-release evidence is historical;
current installed acceptance is recorded above.



- The previous installed version exercised real subtitle Add File, SRT/ASS and
  embedded English/Chinese tracks, Disable and visible size/color/outline/background
  controls (actors786692/794722 exit0). Two stereo audio tracks and real
  Stereo/Left/Right/Reverse/restoration actions produced seven owned-Pulse FFT
  captures matching397/683Hz and997/1499Hz with the expected routing. Leading
  silence and the paused current-cue reselect/seek boundary remain recorded;
  seamless switching and AV synchronization are not asserted. See
  `work/vlc-ui/subtitle-gui-controls-private/result.json`.
- Original playlist actions cover multi-selection/deletion, search, previous/next,
  Repeat and Random checks. The private table fix invokes VLC's own sorting delegate;
  actual row reversal and up/down indicators were verified separately. The Edit
  menu no longer aborts. GUI MediaLibrary import survived normal exit and reopen
  without file arguments on an owned profile (actors796166/797101 exit0).
  No undo model was invented; initial Save Playlist nil/-1 selection remains a
  native-behavior question. See `work/vlc-ui/playlist-core-private/summary.json`.
- Private Authors/License/Credits wrapping and real scrolling passed with normal
  exit0 (actor800348), plus44029checks. Its actual pictures precede the final
  bounds-only invalidation correction, so final installed About needs rechecking.
  See `work/vlc-ui/textview-wrap-private/{freeze.json,about-actual.json}`.
- Delayed VT output passed72bitexact frames in each of two Wait modes and the
  existing457-frame regression. Actual VT/English-subtitle Pause/CmdQ exited0
  without the earlier post-Wait InvalidSession callbacks (actor808940).
  This is not general codec or recursive-callback coverage. See
  `work/vlc-ui/vt-delayed-teardown-private/formal-gui-freeze.json`.
- An owned Lua script in original VLC performed real io.popen read/write/pclose
  and file readback, exit0;70formal checks passed. Full Lua/extensions remain open,
  including a system-symbol gap. See `work/vlc-ui/popen-pclose-private/freeze.json`.
- The private original-VLC Snapshot action wrote two640x360RGB PNGs identical to
  independent decoded pixels of one paused uniform fixture (actor836510 exit0).
  PixelTransfer supports same-size8-bit video-rangeNV12 planes, padding and metadata
  lifecycle only; resize, other formats and color conversion are unsupported.
  This is not arbitrary-video snapshot acceptance. See
  `work/vlc-ui/pixel-transfer-private/freeze.json`.

A fresh retained-DMG extraction and current original VLC.app each have3048entries
with zero content differences. This proves whole-bundle content identity, not a
new signature/provenance authentication. See
`work/vlc-ui/function-followup-release-private/original-bundle-audit/result.json`.

Preserved verification-fixture failures: the first follow-up full build exited1
because the authored table_header/sort_indicators formal probes lacked their
private include path; only includes were corrected. Snapshot formalv1 lacked
explicit CoreVideo/CoreFoundation/Foundation link dependencies;v2 corrected these
and passed the same2319assertions. Frozen production implementations were not
changed to accommodate either fixture. Records remain in
`work/vlc-ui/function-followup-release-private/formal-private-header-fix.json`
and `work/vlc-ui/pixel-transfer-private/validated-v2/freeze.json`.

## Previous released checkpoint and historical proof (preserved verbatim)

Updated 2026-11-08. This is measured status for the new project, not inherited
results from a previous Mine implementation.

**M0/M1 first-round exit criteria passed. M2 is partially implemented; the full
M0–M8 plan remains incomplete.**

The integrated source now passes its complete build (301.615s, exit 0), CTest
23/23 without skips and 381 loader checks, and a fresh versioned installation at
`work/vlc-ui/installed-vlc-integration-20261108`. The original 92-file composition
also includes the subsequent segmented-label geometry fix, appearance-aware
alternating table rows, and the HUD test's explicit 1x/2x fixture correction.
Source hashes stayed unchanged throughout build, tests and installation.
Evidence is in `work/vlc-ui/full-controls-integration-private/`: the three
`*-v3-result.json` records, `ctest-v3-lasttest.log`, `installed-identity-v3.json`
and `installed-layout-v3.json`.

The installed version passed the scoped 12-observation original-VLC menu/MediaInfo
smoke (actor782578 exit0), including complete segmented labels and legible dark
alternating rows. A separate actual File/Open XSPF reimport shows both original
tracks (actor784461 exit0). Hardware H.264/CVPX and physical AUHAL/Speaker playback
passed with ten presented-frame samples and audio correlation0.99407; default-font
SRT and styled ASS pixels/gaps also passed. Subtitle UI/multitrack and AVsync are
not covered. Evidence is in `work/vlc-ui/installed-menu-smoke/` and
`work/vlc-ui/installed-playback-acceptance-private/installed-playback-result.json`.
The launcher now targets the new installation with normal media-library, OSD and
video-title options; shell syntax and original VLC --version exit0. Its original
main executable and libvlccore hashes were rechecked unchanged.

The first playback helper's startup-black-frame failure is retained. An independent
run changed only screenshot readiness from decoder-first-picture to a completed
EGL swap, with no fixed delay or pixel-dependent selection; all original assertions
passed. This does not measure compositor scanout latency or all-frame timing.

Keep the failed first CTest run (22/23): the intended 1x HUD fixture inherited a
2x output, while its independent GPU test passed. Only the fixture was corrected.
The v2 build then exited 143 from SIGTERM with no compiler diagnostic; its sender
is unknown and it is not counted as a pass. These records remain in
`ctest-result.json`, `hud-probe-scale-fix.json` and `build-v2-interrupted.json`.

Earlier private original-VLC evidence includes default-font SRT/OSD, styled ASS,
visible menu actions, readable MediaInfo General fields and removal of transparent
HUD holes. The segmented labels and dark alternating rows are now source-tested
and accepted in the installed MediaInfo smoke. Authors
long-text clipping, subtitle UI/multitrack, full playlist GUI persistence and the
wider network/output matrix remain open. See `vlc-status.md` and the 52-case
matrix. Full VLC acceptance remains false; Jianying has not been executed.

The following older rendering measurements and installation checkpoints are
historical and do not override the current status above.

Newer source/staged changes add real H.264 VAAPI through Mine's VideoToolbox
adapter, NV12 IOSurface GL uploads, a Wayland EGL subsurface path (guest probe:
138 swaps, zero readbacks), and 2x CPU UI rendering with logical input coordinates.
The hardware decoder's guest probe matched 457 frames, including seek/recreation.
Readonly-label event forwarding and ancestor control vetoes for window dragging
now have 1x/2x/resized regressions. Actual VLC large-window UI painting still
takes about 480–550 ms and is being profiled; no low-latency UI claim is made.
Status-item actions wake the main run loop through an FD, and the original VLC
tray Quit action exits normally on Noctalia. Renderer completion responses
avoid races with application SIGCHLD child reapers. These changes await a new
full build/CTest/install checkpoint; the 301-check result below predates them.

The previous completed installation checkpoint plays the user's original 720×1280,
24 fps H.264 MP4 through unmodified VLC's bundled FFmpeg and original GUI/AUHAL
plug-ins, and exits 0 with the default physical Speaker output and
`--play-and-exit`. Default six-thread decoding produced 49 frames exactly equal
to independent FFmpeg reference frames 0–48. An aligned 2:1 bitmap fast path
improved measured Wayland submission from 10.07 to 25.71 fps; this does not
prove every source frame was presented without jitter. AV synchronization and
interactive seek/pause/stop remain unverified. The first normal build and CTest
3/3 passed, including 301 loader checks and Pulse AudioUnit output; installed
media checks also passed. An installed-SDK probe then exposed a post-stop
Wayland-read race, now guarded in nextEvent. The final full build and CTest 3/3
passed (301 loader checks); 30 probes rebuilt using only the installed SDK passed
32 executions. Final installed CLI, WAV/I420, H.264 and full-MP4 GUI/AUHAL checks
also passed. A concurrent final run measured 23.08 window commits/s, so deadline
jitter remains distinct from decode correctness. The previous 293-check/CTest 2-of-2
checkpoint remains historical evidence.

## Working implementation

- Host C++20 loader/launcher, first-party ABI SDK and source-built Mach-O libSystem.
- `mine inspect`, `mine run` (Mach-O or XML/binary-plist `.app`) and `mine doctor`.
- Real x86_64 instruction execution, protected ASLR mappings, dependency/rpath
  resolution, two-level imports, re-exports, weak imports, first-call Mach-O stub binding,
  dyld info, export tries, 64/64_OFFSET chained fixups.
- Dependency-ordered initializers, `atexit` and reverse-order terminators.
- Basic `dlopen`/`dlsym`/`dlclose`, including failed-load rollback and diagnostics.
- `RTLD_NOLOAD` image lookup/handle retention, including pinned images, without
  loading an absent image. Backward unsigned binding deltas emitted by LLD are
  supported; each pointer write remains checked against its segment bounds.
- Per-image/per-thread TLV storage with declared alignment; Darwin pointer-valued
  pthread objects, GS thread storage, create/join/detach, cleanup records and
  TSD destructors; C callbacks in both directions.
- Scalar read/write/allocation bridge with Darwin errno; parent supervision of
  direct Darwin syscalls including carry semantics and explicit ENOSYS fallback.
- Tracked heap ownership and Darwin malloc zones, including custom callbacks,
  size queries, aligned allocation, statistics, batch operations and destruction.
  Failed reallocation retains the original block; zone unregistration waits for
  active callbacks. Supported scope and allocator differences: `allocation.md`.
- Process-local Mach task/thread endpoints, task thread lists, send-reference
  counts and dead names, with real signal-context register sampling. Initial
  VM objects are shared by the loader and allocation service, with real shared
  aliases, independent snapshot remapping, protection/max-protection changes
  and partial release. Executable remaps use complete supervisor snapshots;
  see `mach-services.md` for tests and remaining address-space limits.
- Initial M2 synchronization: normal/error-checking/recursive mutexes, guest
  mutex attributes, condition wait/signal/broadcast, absolute realtime timeout,
  realtime/monotonic clocks, and reader/writer locks, with explicit native-object
  translation. Private mutex/condition/rwlock attributes are supported; shared
  process objects return ENOTSUP.
- Condition notifications survive internal cancellation-poll timeouts while
  reacquiring the guest mutex. A predicate/signal regression fails on the old
  implementation and passes on the fix; unmodified FFmpeg's six frame threads
  no longer stall. Process-local Mach semaphore create/destroy/signal/wait use
  counting tokens and FIFO grants in the existing Mach namespace. A guest probe
  covers stored tokens, cross-thread wakes, send rights, invalid objects and
  destruction waking blocked waiters; other semaphore operations are unsupported.
- Darwin unfair/recursive locks with contention sleep/wakeup, 4/8-byte layouts,
  odd owner port names and GS owner slot, inline-client interoperation, ownership
  assertions and recursive try-unlock semantics used by objc4. These use Linux
  futexes without claiming Darwin priority donation or workqueue integration.
- Stack/guard/detach attributes, thread identity and stack queries, `pthread_once`
  with retry after thread exit, and deferred cancellation at test/join/condition
  points. Main-thread `pthread_exit` permits workers to continue and join main.
- Unmodified LLVM 20.1.8 libunwind, built as a Darwin Mach-O dylib and reexported
  by libSystem. Cross-dylib and worker-thread cursor/backtrace probes cover both
  compact and actual DWARF frame encodings.
- Unmodified LLVM 20.1.8 libc++abi, built as a guest Mach-O dylib. Cross-dylib
  throw/catch/rethrow/destruction, RTTI, cross-thread primary exception lifetime,
  nested exceptions, static initialization/retry, new/delete, demangling and
  termination probes pass. Guest exceptions cover compact and DWARF frames;
  unwinding through host callbacks remains unsupported. See `cxx-runtime.md`.
- C support required by that runtime, including aligned allocation,
  memory search, numeric classification/division, nanosleep/yield, and stable
  process-local thread-port identities (not general Mach IPC support).
- `dladdr` and dyld unwind-section discovery; retained remove-image callbacks
  for lifecycle invalidation (ordinary `dlclose` still pins images).
- Segment/section/header/path and SDK queries, live read-protection checks,
  LOCAL/FIRST symbol visibility, and the loader side of ObjC bootstrap and
  mapped/init/unmap notifications. C fixtures verify recursive load ordering;
  they do not implement objc4. See `dyld-objc.md` for scope and private release-set
  limits. Source-built objc4 now initializes and registers real classes,
  categories and protocols. Message ABI, method exchange/resolution/forwarding,
  dynamic classes/plugins, ARC/weak/autorelease, threaded synchronization and
  compact/DWARF mixed ObjC++ exceptions pass authored probes. Its 31 upstream
  units plus Mine's NSBlock adapter, source hashes and limits are in `objc4-port.md`.
- Unmodified Swift Blocks core with stack/global/heap copying, nested/byref
  captures, C++ lifetimes/exceptions and concurrent RR2 callback ownership.
  Apple objc4's actual x86_64 trampoline assembly is source-built separately;
  real remapped-code probes cover independent data groups, normal/stret calls
  and integer/floating-point register/stack forwarding. Mine registers NSBlock
  classes in the original concrete storage and connects real ObjC RR2 ownership.
  MRC/ARC captures, copy properties, weak/byref/nested Blocks, concurrent final
  releases, dispatch callbacks and late libobjc loading pass probes. Actual
  Block-to-IMP checks cover 2,400 simultaneous normal/stret entries, page groups,
  owned removal and slot reuse. See `blocks-runtime.md` for boundaries.
- Unmodified stable LLVM libc++ (53 translation units) and six compiler-rt integer
  helpers. Containers, strings, charconv, format, regex, locale, streams, filesystem,
  thread/async/future and exception propagation are exercised in real Mach-O.
- Darwin-layout buffered FILE streams, positioning, recursive stream locks, wide
  orientation, exit flushing and GP/SSE/overflow/long-double varargs formatting.
- Global/per-thread locale selection and copies, C byte semantics, strict UTF-8
  incremental conversion, wide classification and numeric/calendar adapters.
- Darwin stat/dirent/DIR conversion, filesystem calls, links, timestamps, data-only
  fcopyfile, Darwin catalog parsing and locale-aware catalog lookup.
- Darwin socket/address/resolver and glob conversion for the exercised media
  paths. These retain guest structure/errno translation; they do not establish
  complete BSD networking or glob compatibility.
- Darwin error strings from a pinned Apple open-source table, secure random bytes,
  raw clocks and basic sysconf queries. General libc, complete stdio, native
  locale parity and suspend/resume calibration remain incomplete.
- Shared CRT argument/environment/program-name slots, environment mutation and
  locale/catalog visibility, actual process/credential identities, 64-bit
  position-preserving reads, CPU/nanosecond clocks and immediate `_Exit`.
  Thread names preserve Darwin's 63-byte storage and truncating reads; the
  ever-threaded flag persists after joins. `reallocf`, `strlcpy`, `bcopy` and
  `fls` are implemented with ownership/boundary probes. See `process-runtime.md`.
- Guest backtrace APIs use actual libunwind frames, with compact/DWARF,
  private-symbol, cross-dylib/thread and allocation/output checks. Image-local
  crash-annotation records are supplied by an installed static SDK archive;
  abort/reason diagnostics and LLVM's actual C++ termination path consume them.
  Linux syslog transport is tested with a real Unix-domain receiver. See
  `diagnostics.md` for message limits, fatal-signal and async-signal boundaries.
- Source-built Swift libdispatch, using upstream pthread queues, groups, Blocks,
  timers, epoll sources, data and asynchronous I/O through a typed Mine bridge.
  Darwin signal translation, private POSIX semaphores, pipe/pwrite and formatted
  FD output support this profile. Concurrency, cancellation, ownership, main
  queue, signal relay and sparse-file I/O probes pass; see `dispatch.md` for the
  real OS_dispatch classes, shared C/ObjC ownership, weak references, runtime
  work-item pools and callback exception handling. Foundation/NSData bridging,
  QoS/Mach sources and remaining signal behavior are still outside this profile.
- Source locks, official VLC download/checksum recipe, complete application
  Mach-O/hash/import inventory, isolated source-build verification tooling.
- Official Apple ICU 531.48: 366 source-built common/i18n units, Apple extensions
  and 3,185 embedded data entries rebuilt with native source tools. Unicode,
  conversion, normalization, collation, dictionary breaks, regex, localized
  numbers/dates, historical calendar rules and concurrent initialization probes
  run with an absent external data directory. OpenLibm's locked, unmodified
  v0.8.7 sources supply the selected binary64/binary32 math functions, including
  the additional functions needed by original FFmpeg, through libSystem; strict FP compilation retains
  IEEE exception flags. CRT-aware time-zone globals and bounded `strnlen` are
  implemented. See `icu-runtime.md`; complete CoreFoundation/Foundation coverage remains pending.
- Account queries convert real host NSS results to Darwin's passwd ABI, with
  caller-owned reentrant buffers and per-thread ordinary results. Hostname and
  file ownership use actual Linux services. Mach tick/wait APIs, section-record
  lookup, bounded string/search helpers and locale FILE output are implemented.
  LLVM's source-built C cleanup personality executes C cleanup attributes when
  C++ exceptions cross dylibs, with compact/DWARF C++ callers and DWARF C frames.
  See `corefoundation-prerequisites.md`; this is not yet a CF framework.

- Mine builds and installs guest Foundation and AppKit. Tests exercise the run
  loop, observation, text, files and URLs, preferences, keyed archives, nib
  connections, controller lifecycles, constraints, glyph drawing and Wayland
  input. Independent clients also exercise decimal arithmetic, locale formatting,
  predicates, editable fields, nested Mach-O tasks, transformed paths, loopback HTTP/TLS, Apple event replies, cross-process notifications, scrolling tables, tabs, split views, cell matrices, modal windows, sheets, alerts, and JSON input/output streams. The [framework coverage](cocoa-frameworks.md) identifies the actual
  behaviours and the [reference map](rosemary-feature-map.md) tracks the gaps.
- The exercised media support also includes CFArray callback/raw-pointer
  ownership, main CFBundle identifier/version queries, CGMainDisplayID from
  actual host outputs, NSFileTypeForHFSTypeCode, and selected IOKit power
  assertions backed by real ScreenSaver/login1 D-Bus inhibition. Unsupported
  requests return errors. These are limited Mine-authored interfaces; the macOS
  extraction is reference metadata only, with no extracted Apple libraries,
  drivers or resources in the build or runtime. Provenance is indexed in
  `work/vlc-ui/media-source-provenance.json` and `THIRD_PARTY_NOTICES.md`.

The previous completed normal-build checkpoint passed CTest 2/2 and 293 loader
checks. Nineteen probes rebuilt with only the installed SDK passed 21 executions
(including cross-process frame/outline persistence); installed offscreen CGL was
also checked on Mesa. These results predate this round's NSOpenGL window,
AUHAL, media ABI and event-pump changes. Current source/staged probes and VLC
measurements are recorded under `work/vlc-ui/`. This round's first normal build
and CTest 3/3 passed, including 301 loader checks and Pulse AudioUnit output.
Installed CLI, WAV, I420, H.264 49-frame and original full-MP4 GUI/Speaker checks
passed. A subsequent installed-SDK probe exposed a Wayland read after stop;
the nextEvent guard fix passed the final full build, CTest 3/3 (301 loader checks),
and 30 installed-SDK probes / 32 executions. Final installed media checks also
passed; evidence is in `work/vlc-ui/pv01-playback-summary.json`.

The older 216-check isolated Cocoa checkpoint, including 20 process/thread-exit
race repetitions, is retained in `artifacts/isolated-cocoa-dialogs-streams/`.
Its `evidence.json`, `test-results.json`, `build-manifest.json`,
`compile_commands.json` and `build.log` record the exact source/tool hashes,
commands and installed files for that earlier revision. The locked LLVM 20.1.8
Clang/LLD/llvm-ar and hashed re-export ordinal patch were used; network and
sibling project paths were absent. That historical source/provenance record
includes the LLVM/Blocks/dispatch/objc4/ICU/OpenLibm sources and licenses, builtin
headers, ICU tools/data, installed SDK files and actual host ELF dependencies.
It does not verify all current sources. Previous 32-check bootstrap,
54-check M0/M1, and 60-check thread lifecycle evidence remains separately in
`artifacts/isolated-bootstrap/`, `artifacts/isolated/` and
`artifacts/isolated-threads/`. The 64-check unwind/thread evidence is retained in
`artifacts/isolated-m2/`; the 73-check C++ ABI evidence remains in
`artifacts/isolated-cxx/`; 92-check standard-library evidence is retained in
`artifacts/isolated-libcxx/`; 99-check lock evidence is retained in
`artifacts/isolated-oslocks/`; 101-check allocation evidence is retained in
`artifacts/isolated-allocation/`; 104-check thread/anonymous-VM evidence is in
`artifacts/isolated-mach/`; 109-check remapping evidence is retained in
`artifacts/isolated-remap/`; 116-check loader/ObjC notification evidence remains
in `artifacts/isolated-dyld/`; 119-check Blocks/trampoline evidence remains in
`artifacts/isolated-blocks/`; 122-check CRT/process evidence remains in
`artifacts/isolated-process/`; 134-check diagnostics and 143-check dispatch
checkpoints remain in `artifacts/isolated-diagnostics/` and
`artifacts/isolated-dispatch/`. The initial 148-check objc4 checkpoint remains in
`artifacts/isolated-objc/`, and the 153-check NSBlock checkpoint remains in
`artifacts/isolated-objc-blocks/`. The 159-check ObjC dispatch checkpoint remains
in `artifacts/isolated-dispatch-objc/`. The 164-check ICU checkpoint remains in
`artifacts/isolated-icu/`; `artifacts/isolated-cf-support/` retains the later
CF-prerequisite source/tool identity checkpoint.

## Original VLC 3.0.24 baseline

- Official input: Intel64 DMG from VideoLAN, independently downloaded here.
- DMG SHA-256: `1ef6c903e2dc026d4e58ddf7b2a9ed0eb6f8caf80a9a9f46f96490340b962707`.
- Main executable SHA-256: `ed7311270e0060dee05346ebaa168995c6b107e22015fac9da2dd542a9987f91`.
- Main Mach-O: x86_64, deployment target **10.7.0**, SDK **11.1.0**.
- Bundle declares minimum system **10.7.5**; this is distinct from the load command.
- 352 Mach-O files inspected, zero inspection failures, 33 distinct system
  dependency paths, 2346 distinct imported symbols across the app/plugins.
- Complete hashes and file-specific evidence: `artifacts/vlc-3.0.24-inventory.json`,
  reproducible with `tools/analyze_app.py`.
- The original Intel VLC prints version/help, lists modules and handles its
  dummy-interface quit command. Earlier WAV output matched 48,000 stereo PCM
  frames byte-for-byte, and file video output reproduced six I420 patterns.
  `tests/integration/vlc_startup.py` repeats those authored file checks.
- Current staged playback of the user's original H.264 MP4 uses bundled
  `Lavc62.28.102`, default six frame threads and software decoding. All 49 raw
  frames match independent host FFmpeg references 0–48 byte-for-byte; see
  `work/vlc-ui/h264-default-fixed-frames.json`. No single-thread override is used.
- Mine-authored NSOpenGLPixelFormat/Context/View use host EGL/desktop OpenGL.
  Real shaders, textured window pixels, resize and cross-thread updates pass on
  NVIDIA and Mesa. Frames are read back and composited into Wayland `wl_shm`;
  this is not zero-copy GPU presentation or full GL/GLSL compatibility.
- The original GUI displays continuous video after nib split/font/scroll wiring
  and layout fixes. Per-wait autorelease pools and explicit nonblocking Wayland
  reads fix retained callback temporaries and starvation of buffer-release
  events. The no-window `appkit_event_pump` regression fails on the old runtime
  and passes 32 ready blocks, eight timer callbacks and returned-event lifetime.
  Ten GUI captures advance through reference frames 201–339 over about 5.76 s
  (23.97 source frames/s); this sparse sampling is not a screen-rate result.
  The later aligned 2:1 bitmap fast path improved actual Wayland commits from
  157 over 15.4956 s (10.07 fps) to 396 over 15.3607 s (25.71 fps), with median
  intervals 89.17→37.54 ms and P95 139.81→58.95 ms. Commit rates use adjacent
  intervals and include window redraws; they do not establish every source
  frame's presentation, absence of jitter or AV sync. Evidence is in
  `work/vlc-ui/pv01-event-fixed-frame-match.json` and
  `work/vlc-ui/pv01-presentation-{before,fast2}.json`.
- AudioUnit HALOutput now runs actual guest render callbacks and sends packed
  float32 PCM through the existing PulseAudio output. Original AUHAL opened the
  physical default Speaker; the GUI plus original full MP4 completed
  `--play-and-exit` with exit 0. Private capture of the approximately 15.018 s
  original audio track correlates about 0.999774 with an aligned reference in
  the measured 5–6 s interval; full-signal error/gain metrics are in
  `work/vlc-ui/vlc-auhal-correlation.json`. This is not a bit-exact audio or
  AV-synchronization result. AudioToolbox implements only the exercised linear
  PCM conversion/format subset, not compressed decoding or general AudioUnits.
- Remaining original VLC acceptance includes presentation performance, measured
  AV sync, interactive seek/pause/stop, normal menu quit and broader media/UI
  coverage. First-round normal CTest and installed media passed; the post-stop
  Wayland guard passed the final full build, CTest and installed-SDK regression.
  Native macOS VM UI comparison remains requested and is not yet verified. See
  `vlc-status.md`.
- The TextKit range queries used by VLC's `wrapString:toWidth:` now use
  HarfBuzz glyph clusters and ICU line breaks. Probes exercise word wrapping,
  UTF-16 range conversion, edits and multiple rectangular containers. The
  open/save panels run on the existing modal and sheet implementations. The
  outline view uses table selection and cell drawing with a hierarchical data source.
- NSPasteboard exchanges UTF-8 text and file URIs with other Wayland clients
  on compositors that expose ext-data-control-v1. Named boards are process-local.
  NSScreen reports logical output geometry and scale. Its visibleFrame currently
  covers the full output, including areas reserved by desktop panels. The running
  application queries cover Mine-supervised bundles. Secure text fields mask
  both their cell and active editor. Shadows use a CPU mask and separable blur.
  The NSSound class and metaclass accept VLC's own volume category, whose
  methods call the existing CoreAudio device properties. General NSSound
  playback is outside this subset.
- The interface plug-in now binds the animation context, cursor, recent-document
  controller, font manager and font panel, gradient, image and image view.
  The animation probe checks completion, cancellation and composited opacity.
  The Wayland test peer observes cursor hiding and restoration with the pointer
  enter serial. The document probe verifies persistence across processes. Font
  conversion and panel target/action use the host font inventory. Gradient probes
  exercise clipped linear and offset radial fills. A bundle resource probe checked
  all 478 PNGs against independently decoded and scaled pixels at their logical
  sizes, including 234 Retina assets. All 26 bundled PDFs produced nonempty
  rasters through the PDF helper. PDF edges can differ from Cairo's output.
- Mine's WebView probe renders HTML with a relative stylesheet using WebKitGTK.
  Separate probes exercise layer display transactions, nominal display refresh
  callbacks on Wayland, PulseAudio default-device volume properties, and
  round-trip bzip2, gzip and XAR extraction. These exercise individual paths
  used by the GUI and its dependencies.
- AVFoundation device discovery enumerates Linux video capture and
  ALSA recording endpoints. IOKit matches a limited real sysfs service catalog:
  block media/partitions, optical media and applesmc light sensors when present.
  Iterators and services share Mine's Mach send-right ownership; metadata queries
  expose actual names, sizes and device numbers. Unsupported filters and kernel
  user-client opens report unsupported. CoreMedia and AddressBook provide loadable
  images for two strong dependencies with zero ordinal imports in this plug-in.
- The loader defers writable linker stub pointers until first call, preserving
  integer, variadic and vector arguments. RTLD_NOW binds new images immediately.
  Breakpad uses the task bootstrap send right, the self process query, CF UUID
  and file-stream operations. Basic in-task Mach receive/send rights and queued
  inline messages support the handler thread. Exception forwarding, out-of-line
  messages and cross-task Mach services are outside this subset.
- CoreFoundation reads application preferences using Mine's existing persistent
  NSUserDefaults domains. UTF-8 direct and copy paths share NSString storage.
  Breakpad resolves its NSDictionary and NSUserDefaults class references through
  CoreFoundation to the existing Foundation classes. CoreFoundation's version
  follows the existing NSProcessInfo 10.13.0 profile (CoreFoundation build 1443.13
  in the [17A365 image listing](https://github.com/iina/iina/issues/1199)).
- libSystem provides a randomized stack protector, signal installation and
  waitpid with Darwin status translation. The loader binds absolute zero-valued
  exports, including objc4's empty vtable, and preserves dlerror for real misses.
- The MIT CoreServices umbrella re-exports Mine CFNetwork and CoreFoundation.
  Its HTTP proxy dictionary probe reproduces Tahoe 25G83's VLC-visible fields
  for an unconfigured, enabled and explicitly disabled HTTP proxy. The Linux
  configuration source and limits are in `cocoa-frameworks.md`; the previous
  iconv conversion checkpoint is in `icu-runtime.md`.
- The loader accepts empty export-trie edge labels, preserving the prefix while
  traversing to the child. A generated two-symbol Mach-O fixture resolves the
  shorter and longer exports independently. Cycles, out-of-range offsets,
  duplicate exports and empty symbol names are rejected. The 37 empty-edge
  exports in the original VLC package (libvlc, libvlccore and Growl) also
  match LLVM's static export listing. See `artifacts/export-prefix/verification.json`.
- Breakpad's utility strongly loads Carbon, with zero imports from its ordinal. On native
  Intel Tahoe 25G83 its non-lazy `+[__ARCLite__ load]` ran and queried collection classes
  and subscripting selectors. The utility issued no observed dlopen, dlsym or add-image
  registration in this initialization probe. Mine supplies only the Carbon install name;
  requests for unimplemented Carbon symbols still fail. Evidence and probe source are in
  `artifacts/breakpad-carbon/`. Earlier checkpoints are in `artifacts/vlc-startup.json`,
  `artifacts/cfrunloop-implemented/`, and `artifacts/cocoa-umbrella/`.

The inventory establishes subsequent priorities: 48 pthread imports, 22 dispatch
imports, 38 `objc_` imports, 13 `__cxa` imports, 89 `CF` imports, 15 CGL imports,
26 `gl` imports, and 32 `Audio` imports (prefix-based counts, not implementation
coverage). The app also imports Mach messaging, kqueue, Foundation, AppKit,
CoreVideo, OpenGL, QuartzCore and additional media frameworks. Implementing a
single missing symbol is not evidence that the corresponding framework works.

## Remaining milestones

M2 is in progress. Remaining: full scheduling attributes, asynchronous and
blocked-I/O cancellation, complete signal/event semantics, comprehensive
objc4/Blocks/native-Apple parity, dispatch Foundation bridging/QoS/Mach sources, general Mach IPC
and complete address-space/process services,
full C-library coverage and native-Apple libc++ ABI parity
(including export-strength validation). Guest C++ ABI exceptions
are implemented within the tested boundary above. Thread exit
uses explicit Darwin cleanup records and a C entry boundary; it is not native
C++ unwinding through ELF callbacks. Thread exit from loader callbacks and
unwind across the host boundary remain unsupported. This round has not added
a native macOS parity run for the new media and event-loop paths.

M3–M5: AppKit window/input/text and limited NSOpenGL shader/window paths are
exercised with private Wayland tests. Original VLC software H.264 and AUHAL
output now run in the staged GUI; presentation performance and AV/interaction
acceptance remain incomplete. CF bridging, archives, fuller AppKit coverage
and general media/GPU presentation remain in progress. See `cocoa-frameworks.md`.

M6: Metal API, target metallib/AIR translation and CAMetalLayer presentation.
The supplied graphics references have been assessed, not integrated. See
`graphics-references.md` for the source/license boundaries and proposed probe.

M7–M8: Darwin ABI Swift/SwiftUI, packaging, two-distribution verification and
additional unmodified apps. ARM64 execution and cross-ISA translation remain
separate unsupported work.

## Explicit loader limits

No ARM64/x86_64h execution, custom LC_UNIXTHREAD register/stack states, classic pre-dyld-info relocation
tables, threaded bind opcodes, authenticated ARM pointers, multi-start chained
pages, compressed chained symbol strings, stub/resolver exports, TLV
initializers/destructors, unloading of live images,
or full dlopen flag semantics (such as NODELETE), and no private dyld release-set
table. Those require new tests and implementation.
Ordinary dynamic images remain pinned until process exit. Basic scalar C ABI
success must not be extrapolated to Objective-C, Swift, varargs or opaque Darwin
object compatibility. Linux supervision overhead has not been optimized.

No old Mine, Darling, extracted macOS libraries or mac-on-wayland files were
read to implement the runtime. mac-on-wayland, including its closed-source
library extractions, is reference-only under the user's explicit instruction.

## 2026-11-15 second session: hot-path and AppKit updates

`docs/checkpoint-2026-11-15-b.md` records the measurements. Summary: the
mutex/condition/rwlock registries and the allocation registry are pointer
sharded (16 shards) with a per-thread metadata-node cache; uncontended ARM64
mutex operations may run under the shared execution lease; Darwin `clock 4`
uses a single `CLOCK_MONOTONIC_RAW` read with a cached suspend offset; and
AppKit gained `NSApplicationLoad`, which Breakpad's crash reporter imports.
VLC 3.0.24 starts and decodes on both architectures; ARM64 and x86_64 decoded
49 of 49 identical H.264 frames from the same clip. `ctest` is 43/44; the one
failure (`loader_abi`, `array_controller`) reproduces with the pre-change
binary, so it is not caused by these changes.

## 2026-11-15 third pass: AppKit contracts and the two app integrations

`docs/checkpoint-2026-11-15-b.md` carries the measurements. Additional results
after the first pass:

- Original Jianying (剪映专业版 5.5) runs the full editor under Mine on both the
  NVIDIA RTX 2050 and the Intel Iris Xe: the editor window, media panel, player,
  draft parameters and timeline render; imports, drag-to-timeline, split,
  titles, undo/redo, play/pause and export work; the exported H.264/AAC files
  decode with zero errors. GPU trace on NVIDIA: 96,202 Metal->Vulkan draws,
  2,263 dma-buf exports with matching consumer releases and **0 CPU readbacks**;
  1,978 UI image imports with `CPU-pixel-copy=0`. The app's own HTTPS requests
  return 200 through the system TLS path. Evidence:
  `work/jy-agent-20261115/REPORT.json`.
- SwiftUI and Core Data now build for both architectures and a compiled Swift
  guest (List/NavigationStack/TextField/Button/Toggle, @FetchRequest with
  predicate and sort, relationships, delete/rollback, background contexts,
  MainActor) runs against a real SQLite store; persistence survives two process
  runs on x86_64. The ARM64 Core Data store load still faults
  (`arm64_data_address`). Evidence: `work/swift-agent-20261115/REPORT.json`.
- The original ARM64 VLC renders at 2x in an isolated 2880x1800 compositor:
  `wl_output.scale(2)`, `set_buffer_scale(2)` and a crisp full main window with
  Chinese UI text. Evidence: `work/arm64-hidpi-20261115/RESULT.json`.
- Four `loader_abi` contract cases were fixed generically (nib outlet KVC
  fallback, run-loop block/dispatch fairness, Return ending field editing).
  `ctest` is 43/44; the remaining failure is the documented
  `objc_notify_late` loader-contract drift.

## 2026-11-15: ARM64 Core Data load and native store-format comparison

The ARM64 SwiftUI + Core Data sample now runs end to end. The store-load crash
was the ARM64 Swift stdlib retagging an imported `__cfstring` constant into the
`OBJC_TAG_Constant_CFString` (136) form, which Mine's arm64 objc runtime does not
register; `_dyld_is_objc_constant` now reports false until that dispatch exists,
and the Core Data overlay objects are linked into `libswiftCoreData.dylib`
instead of a framework image the arm64 runtime regenerates. x86_64 and arm64
produce identical sample output and both exit 0; `ctest` remains 43/44.

A public-API oracle run inside the reference macOS 26.6.2 VM produced identical
behaviour (3 notes, relationship predicate, delete, rollback). It also showed
that Mine's SQLite store uses its own `mine_*` schema while native macOS uses
`Z*` tables (`ZNOTE`, `ZTAG`, `Z_1TAGS`, `Z_PRIMARYKEY`, `Z_METADATA`,
`Z_MODELCACHE`). Mine refuses native stores explicitly and does not modify them,
so the remaining work is native-schema read/write support, not data safety.
Evidence: `work/reference-vm/coredata-oracle-20261115/COMPARISON.json`.

## 2026-11-16: Core Data stores in the native macOS Z* format

Core Data now creates, reads and writes the SQLite store shape macOS uses
(`ZNOTE`/`ZTAG`/`Z_1TAGS`/`Z_PRIMARYKEY`/`Z_METADATA`/`Z_MODELCACHE`), not only
Mine's older `mine_*` schema. The native oracle store collected from the
reference VM (macOS 26.6.2) opens read-only under Mine with matching rows,
counts, UUID and relationships and is left byte-identical. A copy opened
read-write accepts a new note and tag from Mine: `Z_PK` 4, `Z_PRIMARYKEY.Z_MAX`
advanced to 4, four join rows, and the original `Z_METADATA` plist (including
Apple's model-version hashes) preserved.

Both architectures create `Z*` stores and persist across runs (`final notes 5`
then `final notes 7` on x86_64 and arm64); x86_64 opens an arm64-written store.
Legacy `mine_*` stores remain readable and writable on x86_64 after fixing a
double-autorelease of the object-ID token that crashed background-context
merges. Build exit 0, `ctest` 43/44 (documented `loader_abi` case).

Native interoperability was verified in the reference VM: macOS 26.6.2 opens
Mine's `Z*` stores without `NSStoreModelVersionHashes`, reads and writes them,
and adds the correct entity hashes to the metadata on its first save (keeping
Mine's UUID). The private hash algorithm therefore does not need to be
reproduced. The arm64 build opens
native `Z*` stores but not the legacy `mine_*` schema.
Evidence: `work/coredata-native-20261116/RESULT.json`.

## 2026-11-16: OBJC_TAG_Constant_CFString implemented on ARM64

`objc_msgSend`/`objc_msgLookup` now unbox the
`OBJC_TAG_Constant_CFString` (136) encoding back to the `__cfstring` record
before the class lookup, and `_dyld_is_objc_constant` reports true again. A
manually retagged `0xc000...07` pointer resolves to `NSConstantString` with
correct length, UTF-8, equality, retain and copy. The four Swift store-type
modes that used to fault now pass, the ARM64 SwiftUI/Core Data sample exits 0
(5 then 7 notes across runs), x86_64 still passes, and both VLC architectures
decode the same 67,737,924 bytes bit-for-bit. `ctest` remains 43/44 (documented
`loader_abi`). Evidence: `work/arm64-tag136-20261116/RESULT.json`.

## 2026-11-16: ARM64 translator hot dispatch path optimized

The ARM64 translator's per-block C++ dispatch was the dominant cost on
call-heavy guest code. A native edge cache now jumps directly from one compiled
block to the next when the branch target is already compiled, with a 256-edge
budget for signal/mapping fairness, an LDXR-reservation gate and invalidation
on translation changes. On a 20M-call benchmark the native dispatcher entries
dropped from 60.1 M to 1.26 M and median wall time fell from 0.694 s to 0.256 s
(2.71x); a mixed integer/call/memory suite improved 1.15x. VLC's 49-frame ARM64
decode stays byte-identical to x86_64, atomic+signal tests match exactly, the
SwiftUI/Core Data sample still exits 0, and `ctest` remains 43/44. A new
`MINE_TRACE_STALL` dumper also identified a separate ARM64 VLC software-decode
startup deadlock (main idle in CFRunLoop, workers in pthread_cond), recorded as
an open issue. Evidence: `work/arm64-edge-dispatch-20261116/RESULT.json`.

## 2026-11-16: ARM64 mutex contention and VLC software-decode deadlock fixed

The shared-lease mutex retry overwrote `x0` (the host call's operation
argument) with its retry sentinel, so a contended `pthread_mutex_lock` returned
EINVAL without taking the lock. On ARM64 this silently broke mutual exclusion
and left VLC's software-decode startup waiting forever (main idle in CFRunLoop,
workers in pthread_cond). Restoring `x0` before the exclusive retry fixes it:
the ownership probe now blocks correctly, a 4-thread/20,000-round condvar and
timed-wait stress passes 3/3 (it previously hung), and ten consecutive
`--codec=avcodec` decodes exit 0 with identical pixels in every run (frame 0
byte-identical to x86_64, frames 0-20 within 4.07 mean absolute difference from
ffmpeg's cross-architecture SIMD rounding). Reaching the decoder also required
implementing `sli`/`sri`, the saturating narrow shifts
(`uqshrn`/`uqrshrn`/`sqshrn`/`sqrshrn`/`sqshrun`/`sqrshrun`), indexed-element
`mul`/`mla`/`mls`, and vector `bit`/`bif`/`bsl`. `ctest` remains 43/44.
Evidence: `work/arm64-avcodec-deadlock-20261116/RESULT.json`.

## 2026-11-16: Native macOS accepts Mine-created Core Data stores

A reference-VM test opened a Mine-created `Z*` store with the matching model:
read-only and read-write attach both succeeded, native Core Data fetched the
three notes, inserted one more (`save=1`), and after a WAL checkpoint the store
held four rows with `Z_PRIMARYKEY.Z_MAX=4`. macOS also wrote the correct
`NSStoreModelVersionHashes` (Note `6254449d…`, Tag `b740a6fb…`) and
digest/checksum into `Z_METADATA`, preserving Mine's UUID; Mine then read the
updated store with all four notes. A separate probe showed
`NSEntityDescription.versionHash` equals the store metadata hash, is
order-independent, and is sensitive to entity name, superentity and
`versionHashModifier`. The earlier "native may reject" caveat is resolved.
Evidence: `work/reference-vm/coredata-hash-20261116/RESULT.json`.

## 2026-11-16: ARM64 legacy Core Data stores

The legacy `mine_metadata/mine_objects/mine_relationships` schema now opens,
reads, writes and persists on ARM64 as well as x86_64. An x86-created store was
updated by the ARM64 sample (`final notes 7`), continued on x86 (`final notes
9`), and an ARM64-created legacy store reopened with `final notes 7`. The old
arm64 fault came from the object-ID token double-autorelease plus the shared
mutex retry clobbering `x0`. Evidence:
`work/arm64-legacy-store-20261116/RESULT.json`.

## 2026-11-16: test environment change

`ctest` currently reports 42/44: the documented `loader_abi` case plus
`scdynamic_store_snapshot`. The latter needs `ip link add ... type dummy`
inside an unprivileged user+net namespace, but the running kernel
(`7.2.2-273-tkg-bore`) has `CONFIG_DUMMY` and `CONFIG_VETH` disabled and no
modules for any virtual link type (`bridge`, `veth`, `dummy`, `ifb`, ... all
return "Unknown device type"). The test passed earlier when the netdev types
were available; this is a host-kernel limitation, not a Mine regression. It
will pass again on a kernel with CONFIG_DUMMY/CONFIG_VETH (or their modules).

## 2026-11-16: Jianying drag closed; ARM64 JIT instruction coverage

The Jianying timeline body drag is not an AppKit defect: the app uses plain
mouse events (0 NSDraggingSession starts). Pressing inside the clip body and
dragging down commits a move onto a new overlay video track on both NVIDIA and
Intel (`853464411825b541` -> `eba67880528510e8` / `5c730b8e5c52c3e1`), and
overlay horizontal moves commit too; the magnetic main track springs back by
design. The earlier flakiness was a press at x=600 (empty track, the clip ends
at x≈584) and one busy-startup gesture. Evidence:
`work/jy-agent-20261116-drag/RESULT.json`.

The indexed-element multiply and shift-insert NEON instructions now compile in
the ARM64 JIT (`pmullw`/`pmulld` with lane broadcast; masked `sli`/`sri`); NEON
intrinsic tests are byte-identical between JIT and interpreter. End-to-end
software-decode throughput is unchanged within noise (1.02x/1.00x) because
saturating narrow shifts and other work still dominate.

## 2026-11-16: Metal transaction/drawable semantics restored

`metal_transaction` is now clean (3/3 runs): 50 transaction checks and 52
retirement checks pass, with 8 submits, 0 fence waits, 0 CPU readbacks and no
live objects. The asynchronous retirement path no longer captures the drawable,
so weak references clear at commit; texture pooling is scoped to hosted layers
so offscreen IOSurfaces are released at commit; and background retirement polls
the reaper's command state instead of charging `vkWaitForFences` to the
foreground `fence_waits` statistic. `metal_command_lifecycle` remains clean (45-51 checks, zero failures).

Jianying on both GPUs still imports UI surfaces zero-copy (NVIDIA 910, Intel
345; 0 CPU copies) while reusing 330/144 pooled textures, and the timeline body
drag still lands on a second video track. Evidence:
`work/metal-transaction-20261116/RESULT.json`.

## 2026-11-16: ARM64 VLC hardware decode

ARM64 VLC uses the same VideoToolbox -> Vulkan Video path as x86_64 on the
NVIDIA RTX 2050 and produces byte-identical I420 output (2 s: 67,737,924 bytes,
SHA-256 prefix `1999274b2c92bf95`). Six-second throughput is 23.0 MB/s on ARM64
versus 28.7-28.9 MB/s on x86_64; with output to `/dev/null` the gap is about
1.12x. Evidence: `work/arm64-vulkan-video-20261116/RESULT.json`.
