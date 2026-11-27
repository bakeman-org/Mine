/* SPDX-License-Identifier: MIT -- independently authored compute backend. */
#ifndef MINE_OWN_VK_H
#define MINE_OWN_VK_H
#include <stddef.h>
#include <stdint.h>
#include "mine_air.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct mine_vk_device mine_vk_device;
typedef struct mine_vk_buffer mine_vk_buffer;
typedef struct mine_vk_pipeline mine_vk_pipeline;
typedef struct mine_vk_group mine_vk_group;
typedef struct mine_vk_image mine_vk_image;
enum { MINE_VK_OK=0, MINE_VK_INVALID=1, MINE_VK_UNSUPPORTED=2, MINE_VK_FAILED=3 };
enum { MINE_VK_VALIDATION=1 };
typedef struct mine_vk_device_info {
    char name[256];
    uint32_t vendor, device, api_version, driver_version;
} mine_vk_device_info;
typedef struct mine_vk_stats {
    uint64_t pipeline_creates, pipeline_hits, buffer_creates, group_creates;
    uint64_t queue_submits, dispatches, fence_waits, dependency_barriers;
    uint32_t validation_errors, reserved;
} mine_vk_stats;
typedef struct mine_vk_buffer_binding {
    uint32_t binding;
    mine_vk_buffer *buffer;
    uint64_t offset, size;
} mine_vk_buffer_binding;
typedef struct mine_vk_dispatch {
    mine_vk_group *group;
    uint32_t groups[3];
} mine_vk_dispatch;
typedef struct mine_vk_image_binding {
    uint32_t binding;
    mine_vk_image *image;
} mine_vk_image_binding;
typedef struct mine_vk_timing {
    uint64_t encode_ns, submit_wait_ns;
} mine_vk_timing;
/* vendor=0 selects a hardware GPU; a nonzero vendor is mandatory, never a
 * fallback preference. Vulkan CPU devices are never selected by this API. */
int mine_vk_device_create(uint32_t vendor, uint32_t flags, mine_vk_device **,
                          char *diagnostic, size_t capacity);
void mine_vk_device_destroy(mine_vk_device *);
mine_vk_device_info mine_vk_device_get_info(const mine_vk_device *);
mine_vk_stats mine_vk_device_get_stats(mine_vk_device *);
/* Shared, host-visible coherent storage only. The pointer is mapped once and
 * valid until buffer destruction; the caller must not access it while executing.
 * Resources retain their device, and groups retain their buffers and pipeline. */
int mine_vk_buffer_create(mine_vk_device *, uint64_t size, mine_vk_buffer **,
                          char *, size_t);
void *mine_vk_buffer_contents(mine_vk_buffer *);
void mine_vk_buffer_destroy(mine_vk_buffer *);
/* Nonarray 2D optimal-tiled RGBA32Float only. Explicit packed CPU copies via
 * owned coherent staging; no zero-copy or automatic format conversion.
 * Each operation is synchronous on the image's retained device. */
int mine_vk_image_create(mine_vk_device*,uint32_t width,uint32_t height,
                         uint32_t image_format,mine_vk_image**,char*,size_t);
int mine_vk_image_write(mine_vk_image*,const void *packed,size_t bytes,char*,size_t);
int mine_vk_image_read(mine_vk_image*,void *packed,size_t bytes,char*,size_t);
void mine_vk_image_destroy(mine_vk_image*);
/* Copies module metadata. The AIR module may be destroyed after this returns.
 * Identical words/entry/bindings/local-size reuse one live VkPipeline per device. */
int mine_vk_pipeline_create(mine_vk_device *, const mine_air_module *,
                            mine_vk_pipeline **, char *, size_t);
void mine_vk_pipeline_destroy(mine_vk_pipeline *);
int mine_vk_group_create(mine_vk_pipeline *, const mine_vk_buffer_binding *, size_t,
                         mine_vk_group **, char *, size_t);
int mine_vk_group_create_resources(mine_vk_pipeline*,const mine_vk_buffer_binding*,size_t,
                                   const mine_vk_image_binding*,size_t,mine_vk_group**,
                                   char*,size_t);
void mine_vk_group_destroy(mine_vk_group *);
/* Synchronous batch: validate every command, encode once, submit once, wait
 * once. Persistent command pool/fence and binding groups are reused. All calls
 * using one device are serialized internally. Handle destruction must not race
 * with an API call on that handle. No guest callback or application pointer is
 * retained after this returns. */
int mine_vk_execute(mine_vk_device *, const mine_vk_dispatch *, size_t,
                    mine_vk_timing *, char *, size_t);
#ifdef __cplusplus
}
#endif
#endif
