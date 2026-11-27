/* SPDX-License-Identifier: MIT -- independently authored private compiler ABI. */
#ifndef MINE_OWN_AIR_H
#define MINE_OWN_AIR_H
#include <stddef.h>
#include <stdint.h>
#include "metal_argument_buffer.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct mine_air_library mine_air_library;
typedef struct mine_air_module mine_air_module;
/* Query one kernel argument buffer by its Metal binding index. A null member
 * array with zero capacity returns the required count and buffer layout.
 * Member indices are Metal IDs, offsets/strides are bytes, data_type uses
 * MTLDataType, and access is a mask of MINE_AIR_READ/WRITE. */
int mine_air_argument_buffer_layout(const void *bytes,size_t length,const char *kernel,uint32_t buffer_index,
    mine_air_argument_buffer_info *info,mine_air_argument_buffer_member *members,size_t capacity,
    size_t *count,char *diagnostic,size_t diagnostic_capacity);

struct mine_color_program;
int mine_air_color_function(const void *bitcode,size_t size,const char *entry,struct mine_color_program *,char *,size_t);
enum {
    MINE_AIR_OK = 0,
    MINE_AIR_INVALID = 1,
    MINE_AIR_UNSUPPORTED = 2,
    MINE_AIR_NOT_FOUND = 3,
    MINE_AIR_SPIRV_INVALID = 4,
    MINE_AIR_INTERNAL = 5
};
enum { MINE_AIR_AUTO = 0, MINE_AIR_LLVM_IR = 1, MINE_AIR_LLVM_BITCODE = 2 };
enum { MINE_AIR_READ = 1, MINE_AIR_WRITE = 2, MINE_AIR_U32 = 1, MINE_AIR_F32 = 2, MINE_AIR_F16 = 3, MINE_AIR_RECORD = 4, MINE_AIR_U8 = 5 };
enum {
    MINE_AIR_DISABLE_CACHE = 1,
    MINE_AIR_DISPATCH_GUARD = 2,
    /* Metal chooses pixel formats at binding time. Use texel fetch for
     * read-only images and formatless storage for write-only images. */
    MINE_AIR_BIND_TEXTURE_FORMATS = 4,
    /* Guarded kernels with workgroup barriers accept exact physical regions. */
    MINE_AIR_DISPATCH_REGIONS = 8
};
typedef struct mine_air_options {
    uint32_t struct_size, flags, local_size[3];
} mine_air_options;
typedef struct mine_air_binding {
    uint32_t argument_index, descriptor_set, binding, access, scalar_kind, stride;
} mine_air_binding;
enum { MINE_AIR_RESOURCE_BUFFER=1, MINE_AIR_RESOURCE_IMAGE_2D=2, MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D=3 };
enum { MINE_AIR_IMAGE_NONE=0, MINE_AIR_IMAGE_RGBA32_FLOAT=1, MINE_AIR_IMAGE_RGBA16_FLOAT=2 };
/* 40-byte additive ABI. Buffer getter above remains the original 24-byte ABI.
 * Images use descriptor set 1 and their Metal texture index; buffers keep set 0.
 * Storage images require the reflected RGBA32Float/RGBA16Float format, or
 * a compatible device storage format for formatless image writes (NONE).
 * Sampled images reflect their f32/half shader result type; the actual floating
 * texture/UNORM video format is validated at binding. One mip/layer/sample.
 * F16 describes true half SSA/images; half storage buffers are not yet admitted.
 * stride is the source buffer element/record size or zero for an image.
 * MINE_AIR_RECORD denotes typed mixed or vector fields, with no single scalar kind.
 * Homogeneous i32 records retain MINE_AIR_U32. Reserved is zero. */
typedef struct mine_air_resource {
    uint32_t argument_index, descriptor_set, binding, kind, access;
    uint32_t scalar_kind, components, stride, image_format, reserved;
} mine_air_resource;
/* Additive constexpr sampler reflection; existing 24/40-byte getters are unchanged.
 * Filters 0 nearest/1 linear, address 0 zero-border/1 edge/2 repeat/3 mirror.
 * One mip only: image sample level/bias zero, mip filtering and compare disabled. */
typedef struct mine_air_sampler {
    uint32_t descriptor_set,binding,mag_filter,min_filter,address_s,address_t,address_r,pixel_coordinates;
    uint32_t lod_min_half_bits,lod_max_half_bits;
} mine_air_sampler;
typedef struct mine_air_metrics {
    uint64_t parse_ns, lower_ns, emit_ns, validate_ns, peak_rss_kib;
    uint32_t cache_hit, reserved;
} mine_air_metrics;
/* Input is copied; the parsed LLVM module/metadata is reused by every compile.
 * A module owns shared immutable SPIR-V storage and survives library destruction.
 * Diagnostic text is NUL-terminated when capacity>0; no retained guest callbacks. */
int mine_air_parse_library(const void *, size_t, uint32_t encoding, mine_air_library **out,
                           char *diagnostic, size_t capacity);
void mine_air_library_destroy(mine_air_library *);
size_t mine_air_library_kernel_count(const mine_air_library *);
const char *mine_air_library_kernel_name(const mine_air_library *, size_t index);
mine_air_metrics mine_air_library_metrics(const mine_air_library *);
int mine_air_compile_kernel(mine_air_library *, const char *entry, const mine_air_options *,
                            mine_air_module **out, char *diagnostic, size_t capacity);
void mine_air_module_destroy(mine_air_module *);
const uint32_t *mine_air_module_words(const mine_air_module *, size_t *byte_count);
const mine_air_binding *mine_air_module_bindings(const mine_air_module *, size_t *count);
const mine_air_resource *mine_air_module_resources(const mine_air_module *, size_t *count);
const mine_metal_indirect_binding *mine_air_module_indirect_bindings(const mine_air_module *,size_t *count);
const mine_air_sampler *mine_air_module_samplers(const mine_air_module *, size_t *count);
const uint32_t *mine_air_module_local_size(const mine_air_module *);
const char *mine_air_module_entry(const mine_air_module *);
/* Guarded modules take a uint3 grid extent. A DISPATCH_REGIONS module that
 * requires FULL_WORKGROUPS takes five uint3s at 16-byte offsets: grid extent,
 * thread origin, group origin, logical group count and requested local size. */
uint32_t mine_air_module_flags(const mine_air_module *);
enum { MINE_AIR_REQUIRE_FLOAT16_IEEE=1, MINE_AIR_REQUIRE_FLOAT32_DENORM=2,
       MINE_AIR_REQUIRE_FLOAT32_SOFTWARE_FTZ=4, MINE_AIR_REQUIRE_FULL_WORKGROUPS=8,
       MINE_AIR_REQUIRE_STORAGE8=16 };
/* True 16-bit SSA with RTE and denorm/signed-zero/Inf/NaN preserve. The
 * compiler's canonical module also preserves f32 denorms. A half module with
 * observable f32 operations has FLOAT32_DENORM and must retain that mode;
 * otherwise the gfx device may use a proven independent 16-bit profile.
 * FLOAT32_SOFTWARE_FTZ is mutually exclusive with FLOAT32_DENORM. An explicit
 * AIR denorms_disable source contract is implemented with integer selection at
 * f32 arithmetic boundaries; no unsupported hardware denormal mode is requested.
 * Strict IEEE16 and float-to-half subnormal preservation remain unchanged. */
uint32_t mine_air_module_requirements(const mine_air_module *);
/* Static per-workgroup storage and barrier participation constrain dispatch. */
/* A template keeps separate patchable allocation lengths for its active Metal
 * threadgroup slots. Specialization takes independent byte lengths per dispatch. */
int mine_air_module_has_sized_threadgroup(const mine_air_module *);
uint32_t mine_air_module_dynamic_threadgroup_mask(const mine_air_module *);
int mine_air_module_size_threadgroup(const mine_air_module *,const uint32_t lengths[31],
    mine_air_module **out,char *diagnostic,size_t capacity);
uint32_t mine_air_module_workgroup_bytes(const mine_air_module *);
mine_air_metrics mine_air_module_metrics(const mine_air_module *);
/* Process-global validated SPIR-V keyed by a 32-byte metallib HASH.
 * Lookup never parses LLVM or revalidates. A miss also reads
 * $XDG_CACHE_HOME/mine/air-spirv (or ~/.cache/mine/air-spirv) so the next
 * process skips lowering. MINE_AIR_DISK_CACHE=0 disables that file cache.
 * Local-size variants patch execution mode and any observed workgroup size. Store
 * admits a successful module and writes the same file. */
int mine_air_cache_lookup(const uint8_t identity[32], const char *entry, const mine_air_options *,
                          mine_air_module **out);
int mine_air_cache_store(const uint8_t identity[32], const mine_air_module *);
#ifdef __cplusplus
}
#endif
#endif
