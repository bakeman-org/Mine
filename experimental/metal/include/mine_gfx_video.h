/* SPDX-License-Identifier: MIT -- device lease for in-process Vulkan Video clients. */
#pragma once
#include <mine_gfx.h>
#include <vulkan/vulkan.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct mine_gfx_video_device mine_gfx_video_device;
typedef struct mine_gfx_video_context {
    VkInstance instance;
    VkPhysicalDevice physical;
    VkDevice device;
    VkQueue graphics_queue, decode_queue;
    uint32_t graphics_family, decode_family;
    VkQueueFlags graphics_flags, decode_flags;
    VkVideoCodecOperationFlagsKHR decode_operations;
    VkPhysicalDeviceFeatures2 enabled_features;
    const char *const *instance_extensions, *const *device_extensions;
    uint32_t instance_extension_count, device_extension_count;
    PFN_vkGetInstanceProcAddr get_instance_proc_addr;
} mine_gfx_video_context;

/* The lease retains the exact gfx device. Returned context fields and pointers
 * are borrowed until release. Use the queue lock for external submissions. */
int mine_gfx_video_device_acquire(mine_gfx_device *,mine_gfx_video_device **,char *,size_t);
const mine_gfx_video_context *mine_gfx_video_device_context(const mine_gfx_video_device *);
void mine_gfx_video_device_release(mine_gfx_video_device *);
void mine_gfx_video_queue_lock(mine_gfx_video_device *,uint32_t family);
void mine_gfx_video_queue_unlock(mine_gfx_video_device *,uint32_t family);
/* Serialize decoding with graphics acquisition of multiple frame locks. */
void mine_gfx_video_frames_lock(mine_gfx_video_device *);
void mine_gfx_video_frames_unlock(mine_gfx_video_device *);

typedef struct mine_gfx_video_frame {
    VkDevice device;
    VkImage image;
    uint32_t layer, width, height;
    const void *identity;
    void *opaque;
    void *(*retain)(void *);
    void (*release)(void *);
    void (*lock)(void *,VkImageLayout *,VkSemaphore *,uint64_t *);
    void (*unlock)(void *,uint64_t);
    VkDeviceMemory memory;
    VkImageTiling tiling;
    uint64_t memory_size;
} mine_gfx_video_frame;

/* Synchronously read the retained picture's exact array layer only on CPU access. */
int mine_gfx_video_readback_nv12(mine_gfx_video_device *,const mine_gfx_video_frame *,
                                 uint8_t *luma,size_t lumaStride,uint8_t *chroma,size_t chromaStride,
                                 char *diagnostic,size_t capacity);

/* Reads into coherent CPU-cached storage that remains mapped until the caller
 * releases the returned buffer. Returns UNSUPPORTED if the device has no such memory. */
int mine_gfx_video_readback_nv12_mapped(mine_gfx_video_device *,const mine_gfx_video_frame *,
        size_t lumaStride,size_t chromaStride,size_t chromaOffset,size_t allocation,
        mine_gfx_buffer **out,char *diagnostic,size_t capacity);
/* P010 counterparts preserve the two packed 16-bit planes and exact array layer. */
int mine_gfx_video_readback_p010(mine_gfx_video_device *,const mine_gfx_video_frame *,
        uint8_t *luma,size_t lumaStride,uint8_t *chroma,size_t chromaStride,
        char *diagnostic,size_t capacity);
int mine_gfx_video_readback_p010_mapped(mine_gfx_video_device *,const mine_gfx_video_frame *,
        size_t lumaStride,size_t chromaStride,size_t chromaOffset,size_t allocation,
        mine_gfx_buffer **out,char *diagnostic,size_t capacity);

/* Pitched semiplanar backing for a same-UUID CUDA/NVENC consumer. Successful create
 * transfers all three fds to the caller. Neither API maps picture pixels on CPU. */
typedef struct mine_gfx_video_export_buffer mine_gfx_video_export_buffer;
typedef struct mine_gfx_video_buffer_export {
    int memory_fd,ready_fd,consumed_fd;
    uint32_t pitch;
    uint64_t allocation_bytes,buffer_bytes;
} mine_gfx_video_buffer_export;
int mine_gfx_video_buffer_uuid(mine_gfx_video_device *,uint8_t uuid[16]);
int mine_gfx_video_buffer_create(mine_gfx_video_device *,uint32_t,uint32_t,mine_gfx_video_export_buffer **,mine_gfx_video_buffer_export *);
int mine_gfx_video_buffer_create_p010(mine_gfx_video_device *,uint32_t,uint32_t,mine_gfx_video_export_buffer **,mine_gfx_video_buffer_export *);
int mine_gfx_video_buffer_write(mine_gfx_video_export_buffer *,const mine_gfx_video_frame *,
                                uint32_t sx,uint32_t sy,uint32_t dx,uint32_t dy,uint32_t width,uint32_t height,uint8_t black_y);
/* Convert the current packed BGRA producer into device-local pitched NV12 for
 * CUDA/NVENC. No pixel memory is mapped. The transfer uses the given luma
 * coefficients and writes either full- or video-range samples. */
int mine_gfx_video_packed_identity(mine_gfx_command *,VkDevice *,uint8_t uuid[16]);
int mine_gfx_video_packed_create(mine_gfx_command *,uint32_t,uint32_t,mine_gfx_video_export_buffer **,mine_gfx_video_buffer_export *);
int mine_gfx_video_packed_convert(mine_gfx_video_export_buffer *,mine_gfx_command *,
                                 float kr,float kb,int full_range,char *,size_t);
/* The asynchronous form retains the source until conversion finishes. Consumers
 * must wait on the exported ready semaphore and signal consumed after their read. */
int mine_gfx_video_packed_submit(mine_gfx_video_export_buffer *,mine_gfx_command *,
                                float kr,float kb,int full_range,char *,size_t);
/* The CPU source is a borrowed page-aligned allocation. The synchronous
 * conversion completes all reads of it before returning. */
int mine_gfx_video_host_supported(mine_gfx_device *);
int mine_gfx_video_host_create(mine_gfx_device *,uint32_t,uint32_t,mine_gfx_video_export_buffer **,mine_gfx_video_buffer_export *);
int mine_gfx_video_host_convert(mine_gfx_video_export_buffer *,const void *,size_t,uint32_t,
                                float kr,float kb,int full_range,char *,size_t);
void mine_gfx_video_buffer_release(mine_gfx_video_export_buffer *);

/* Read-only R8/RG8 views. Retains the original frame only on success. */
int mine_gfx_video_plane_import(mine_gfx_device *,const mine_gfx_video_frame *,uint32_t plane,
                                mine_gfx_target **,char *,size_t);
/* Copy the visible extents of both planes with one same-device GPU submission. */
int mine_gfx_video_copy_visible_planes(mine_gfx_device *,const mine_gfx_video_frame *,
                                      mine_gfx_target **planes,char *,size_t);
int mine_gfx_video_retain_plane(const mine_gfx_target *,mine_gfx_target **,char *,size_t);
/* Explicit GPU copy of an imported NV12 plane into a second exportable image.
 * This is not zero-copy. Call it only after mine_gfx_video_export_image returns
 * MINE_GFX_UNSUPPORTED. No CPU map of decoded pixels. Caller owns the fd. */
int mine_gfx_video_plane_export_copy(mine_gfx_target *plane,mine_gfx_dmabuf *out,char *,size_t);

/* A read-only plane exported by a completed decoder or a fenced producer. All memory
 * planes must refer to the same dma-buf object; modifier auxiliary planes are
 * described by their own offsets/pitches. FDs are borrowed, never consumed.
 * The source render-node identity must match the Vulkan physical GPU unless the
 * caller permits PRIME import of a buffer exported from another render node.
 * retain/release pin the original video frame until the final GPU command retires.
 * No pixels are mapped, downloaded, uploaded or copied by this import. */
typedef struct mine_gfx_video_dma_buf {
    uint32_t width, height, format; /* Metal R8=10, RG8=30, RGBA8=70, BGRA8=80 */
    uint32_t render_major, render_minor, memory_plane_count;
    int fd;
    uint64_t modifier, object_size;
    uint32_t offsets[4], strides[4];
    void *opaque;
    void *(*retain)(void *);
    void (*release)(void *);
    uint32_t flags; /* MINE_GFX_VIDEO_DMA_* */
    int acquire_sync_fd; /* borrowed; import duplicates it, never CPU waits */
} mine_gfx_video_dma_buf;
enum {
    MINE_GFX_VIDEO_DMA_ACQUIRE_FENCE = 1u,
    MINE_GFX_VIDEO_DMA_ALLOW_PRIME = 2u
};
int mine_gfx_video_dma_buf_import(mine_gfx_device *,const mine_gfx_video_dma_buf *,
                                  mine_gfx_target **,char *,size_t);

/* bit0: coincide/same-image OPTIMAL sampling. bit1: DISTINCT LINEAR dma-buf output.
 * DPB is never created with DRM-modifier tiling. */
enum {
    MINE_GFX_VIDEO_OUTPUT_COINCIDE = 1u,
    MINE_GFX_VIDEO_OUTPUT_DISTINCT_EXPORT = 2u
};
typedef struct mine_gfx_video_output_caps {
    uint32_t flags, output_tiling, render_major, render_minor;
    uint64_t output_modifier;
} mine_gfx_video_output_caps;
int mine_gfx_video_query_output(mine_gfx_video_device *,uint8_t profile,uint32_t width,uint32_t height,
                                mine_gfx_video_output_caps *,char *,size_t);
/* Set both dimensions to zero to query a profile at its minimum coded extent. */
int mine_gfx_video_query_codec_output(mine_gfx_video_device *,VkVideoCodecOperationFlagBitsKHR,
                                      uint8_t profile,uint32_t width,uint32_t height,
                                      mine_gfx_video_output_caps *,char *,size_t);
int mine_gfx_video_query_codec_output_depth(mine_gfx_video_device *,VkVideoCodecOperationFlagBitsKHR,
                                            uint8_t profile,uint8_t bit_depth,uint32_t width,uint32_t height,
                                            mine_gfx_video_output_caps *,char *,size_t);
/* One dma-buf fd, two NV12 plane layouts. planes[0].fd is newly owned; planes[1].fd aliases it. */
int mine_gfx_video_output_export(mine_gfx_device *,const mine_gfx_video_frame *,
                                 mine_gfx_video_dma_buf planes[2],char *,size_t);

/* Publication of the decode image itself. No vkCmdCopyImage, no CPU map,
 * download or upload. Succeeds only when that image's existing memory can be
 * exported by this physical device. Returns MINE_GFX_UNSUPPORTED otherwise;
 * a copy is never substituted. The caller must keep the frame alive until the
 * consumer's retain is installed. The frame's retain/release callbacks are
 * required; the producer is pinned until the exported fence forwarding has
 * finished on the GPU. This call does not wait on the producer. */
enum {
    MINE_GFX_VIDEO_EXPORT_DMA_BUF = 1u,
    MINE_GFX_VIDEO_EXPORT_OPAQUE_FD = 2u
};
enum {
    MINE_GFX_VIDEO_EXPORT_FENCE = 1u,  /* acquire_sync_fd signals producer completion */
    MINE_GFX_VIDEO_EXPORT_LAYOUT = 2u  /* modifier/offsets/strides are importer-visible */
};
typedef struct mine_gfx_video_image_export {
    uint32_t handle_type, render_major, render_minor, flags;
    uint32_t tiling, width, height, layer;
    int fd, acquire_sync_fd; /* both newly owned; -1 if absent */
    uint64_t memory_size, modifier;
    uint32_t offsets[2], strides[2];
} mine_gfx_video_image_export;
int mine_gfx_video_render_node(const mine_gfx_device *,uint32_t *major,uint32_t *minor);
int mine_gfx_video_same_device(const mine_gfx_device *,VkDevice);
int mine_gfx_video_export_image(mine_gfx_device *,const mine_gfx_video_frame *,
                                mine_gfx_video_image_export *,char *,size_t);
/* Export the decode image viewed by an imported plane. Not a copy. */
int mine_gfx_video_plane_export(mine_gfx_target *,mine_gfx_video_image_export *,char *,size_t);
/* Same physical GPU only. A different render node returns MINE_GFX_UNSUPPORTED
 * and does not copy. acquire_sync_fd is duplicated and waited on the GPU. */
int mine_gfx_video_image_import(mine_gfx_device *,const mine_gfx_video_image_export *,
                                uint32_t plane,void *opaque,void *(*retain)(void *),void (*release)(void *),
                                mine_gfx_target **,char *,size_t);
#ifdef __cplusplus
}
#endif
