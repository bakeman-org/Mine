# Decoded video and Metal sharing

The November 11 source candidate adds read-only VAAPI dma-buf plane import to
Mine's existing Vulkan/Metal device. It supports an Intel integrated GPU as
well as the existing NVIDIA Vulkan Video path. These are shared framework
interfaces; no application name, binary patch, shader-name match or substituted
application shader is involved.

`CVMetalTextureCacheCreateTextureFromImage` and
`newTextureWithDescriptor:iosurface:plane:` can now expose decoded NV12 as R8
and RG8 views. The native VAAPI path exports a completed surface, checks its
DRM render-node identity against the actual Vulkan physical device, validates
modifier/format/extent/FD memory properties, and imports a duplicate of the
original dma-buf. Auxiliary memory planes must use the same object. The frame
is retained through texture and submitted-command lifetimes. Foreign queue
ownership is acquired for sampling and released afterward. CPU mapping or a
writable CPU view does not silently masquerade as a new GPU view.

NVIDIA Metal-compatible sessions now try Vulkan Video by default when the
selected device supports it. `MINE_VT_VULKAN_VIDEO=0` disables this attempt;
an explicitly selected `MINE_VAAPI_DEVICE` also takes precedence. This change
only affects sessions requesting Metal-compatible output. The original VLC
OpenGL output still uses its VAAPI path.

Both the imported Intel planes and NVIDIA's same-image Vulkan Video planes
can be sampled by compute and fragment shaders. The latter preserve the
FFmpeg frame's timeline semaphore and original DPB layout. Both paths retain
resources through GPU completion. Packed RGBA/BGRA render targets are also
sampleable; MPS resampling no longer first copies every ordinary source into a
second GPU image. Unsupported modifier filtering retains the required explicit
fallback copy.

## Focused evidence

`work/gpu-nv12-shared-20261111/` holds private native objects and reproducible
probe sources/scripts. `intel-native.json` and `nvidia-native.json` record
361 actual hardware-decoded frames from the unchanged user clip. After the
decoder session is destroyed, retained plane views are sampled three times by
an independently authored AIR kernel and by an original, unmodified Jianying
vertex/fragment library pair. Each fragment plane produces 64 exact expected
pixels. Validation errors are zero. The native harness waits for asynchronous
retirement before process exit and verifies resource/device counts return to
zero.

`intel-public.json` and `nvidia-public.json` exercise the public guest
VideoToolbox → CVPixelBuffer → CVMetalTextureCache → Metal compute chain on SUD:
361 frames, cache reuse/flush, retained first-frame sampling before and after
session destruction, and an independent YUV pixel oracle. CPU maps and downloads
are zero. Intel exports the retained VAAPI frame once; NVIDIA's Vulkan image
needs no dma-buf export. These probes do not establish an original editor UI,
timeline, export workflow, or complete codec support.

## Repeated library compilation

The native Metal device caches up to eight source/binary library payloads,
with at most 4 MiB of input keys. Keys compare the complete bytes and library
kind. A hit reuses validated IR, immutable entry modules, and existing
per-entry workgroup/pipeline variants. Labels and public object handles remain
independent. Invalid libraries are not cached. Eviction cannot invalidate a
retained function or submitted GPU program, and payloads do not retain the
bridge device in a cycle.

`library-cache-benchmark.json` compares the same 32 requests before and after
this change on one Intel device and frozen guest runtime. Excluding the first
request, the median new-library plus new-function API call changes from
148.962 μs to 0.471 μs for MSL and 245.598 μs to 0.587 μs for AIR. All 31 repeated
SPIR-V outputs match byte for byte. AIR cross-library compile hits change from
zero to 31. Retained-function use after eviction and invalid-source rejection
also pass. These are local API timings, not GPU execution, frame rate, cold
process performance, or original-application speedup measurements.

## Zero-copy export and the explicit copy fallback

`mine_gfx_video_export_image` publishes the decode image's existing memory as a
dma-buf or opaque Vulkan external-memory fd. It does not call `vkCmdCopyImage`
and does not map, download or upload pixels. The producer timeline is forwarded
to a sync_file; the export call does not wait on that fence. If the physical
device cannot export that memory, the call returns `MINE_GFX_UNSUPPORTED`. It
does not substitute a copy.

Intel VAAPI already exports the decode surface as a dma-buf.
`CVMetalTextureCache` / `newTextureWithDescriptor:iosurface:plane:` sample that
import, or a same-device view of a Vulkan decode image, on the consumer's
physical GPU. A different render node fails with "producer and consumer
physical GPUs differ; refusing cross-GPU copy". There is no hidden cross-GPU
copy.

Video images still cannot use DRM-modifier tiling
([VUID-VkImageCreateInfo-pNext-06811](https://docs.vulkan.org/spec/latest/chapters/resources.html#VUID-VkImageCreateInfo-pNext-06811)).
On drivers whose H.264 DST list only admits `VK_IMAGE_TILING_OPTIMAL` and whose
decode allocation was not created exportable, EGL/CGL cannot sample the decode
image itself. That path calls `mine_gfx_video_plane_export_copy` explicitly.
That function is a GPU copy into a second image, not zero-copy. Direct
`vkRenderer` and same-device Metal sampling remain views of the decode image.
