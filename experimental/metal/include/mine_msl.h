/* SPDX-License-Identifier: MIT -- independently authored private compiler ABI. */
#ifndef MINE_MSL_H
#define MINE_MSL_H
#include <stddef.h>
#include <stdint.h>
#include "mine_shader_constants.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct mine_msl_module mine_msl_module;
typedef struct mine_msl_library mine_msl_library;
struct mine_air_resource;
enum {
    MINE_MSL_OK = 0,
    MINE_MSL_INVALID = 1,
    MINE_MSL_UNSUPPORTED = 2,
    MINE_MSL_SPIRV_INVALID = 3,
    MINE_MSL_INTERNAL = 4
};
enum { MINE_MSL_VERTEX = 0, MINE_MSL_FRAGMENT = 4, MINE_MSL_COMPUTE = 5 };
/* Structured AIR uniforms load 32-bit words and mask any trailing bytes. */
enum { MINE_MSL_BUFFER_WORD_RANGE = 1 };
/* Device storage uses one byte of push constants per Metal buffer slot.
 * The byte is the offset from the aligned Vulkan descriptor base.
 * The reserved bits describe alignment and writable storage. */
enum { MINE_MSL_DEVICE_OFFSET_WORDS = 8, MINE_MSL_DEVICE_WORD_ALIGNED = 1, MINE_MSL_DEVICE_WRITABLE = 2 };
/* MINE_MSL_POINT_SIZE reserved flag for a synthesized 1-pixel point. */
enum { MINE_MSL_POINT_SIZE_DEFAULT = 1 };
enum {
    MINE_MSL_INPUT = 1,
    MINE_MSL_OUTPUT = 2,
    MINE_MSL_BUFFER = 3,
    MINE_MSL_BUFFER_FIELD = 4,
    MINE_MSL_POSITION = 5,
    /* Read-only storage binding. byte_size is the reflected vertex stride. */
    MINE_MSL_VERTEX_STORAGE_BUFFER = 6,
    MINE_MSL_SAMPLED_IMAGE_2D = 7,
    MINE_MSL_SAMPLER = 8,
    /* Sampler options: member=mag, type=min, byte_offset=packed
       S/T/R address modes, byte_size=pixel-coordinate flag. */
    MINE_MSL_CONSTEXPR_SAMPLER = 9,
    /* Vertex-only float output feeding the rasterizer point size. */
    MINE_MSL_POINT_SIZE = 10,
    /* Dynamically indexed device buffer. byte_size is its minimum range. */
    MINE_MSL_DEVICE_STORAGE_BUFFER = 11,
    MINE_MSL_SAMPLED_IMAGE_2D_ARRAY = 12,
    MINE_MSL_WRITE_ONLY_IMAGE_2D = 13,
    MINE_MSL_FRAGMENT_DEPTH = 14,
    /* Binary reflection distinguishes writable Metal buffers. */
    MINE_MSL_WRITE_ONLY_BUFFER = 15, MINE_MSL_READ_WRITE_BUFFER = 16, MINE_MSL_THREADGROUP_MEMORY = 17,
    MINE_MSL_SAMPLED_IMAGE_CUBE = 18, MINE_MSL_SAMPLED_IMAGE_3D = 19
};
/* Metal shader stages have independent buffer, texture and sampler slots.
 * Set 0 also reserves 32..62 for vertex attribute fetch buffers. */
enum { MINE_MSL_FRAGMENT_TEXTURE_BASE = 32,MINE_MSL_FRAGMENT_SAMPLER_BASE = 160,
       MINE_MSL_FRAGMENT_CONSTEXPR_SAMPLER_BASE = 176,
       MINE_MSL_VERTEX_TEXTURE_BASE = 64,MINE_MSL_VERTEX_SAMPLER_BASE = 192,
       MINE_MSL_VERTEX_CONSTEXPR_SAMPLER_BASE = 208 };
enum {
    MINE_MSL_F32 = 1,
    MINE_MSL_F32X2 = 2,
    MINE_MSL_F32X3 = 3,
    MINE_MSL_F32X4 = 4,
    MINE_MSL_I32 = 9,
    MINE_MSL_F32X4X4 = 16
};
enum { MINE_MSL_LANGUAGE_1_2=0x10002, MINE_MSL_LANGUAGE_2_0=0x20000 };
typedef struct mine_msl_source_options {
    uint32_t struct_size,language_version,fast_math_enabled,reserved;
} mine_msl_source_options;
typedef struct mine_msl_options {
    uint32_t struct_size, stage, flags, reserved; /* flags/reserved must be zero */
} mine_msl_options;
typedef struct mine_msl_resource {
    uint32_t kind, slot, member, type, byte_offset, byte_size, descriptor_set, reserved;
} mine_msl_resource;
/* Source-declared stage inputs. data_type uses the public MTLDataType values. */
typedef struct mine_shader_input_attribute {
    uint32_t index, data_type, active;
    char name[256];
} mine_shader_input_attribute;
typedef struct mine_msl_varying {
    uint32_t location, type, spirv_id;
    char semantic[256];
} mine_msl_varying;
typedef struct mine_shader_argument {
    uint32_t kind, index, data_type, byte_size, alignment, active, member_count;
    char name[256];
} mine_shader_argument;
typedef struct mine_shader_member {
    uint32_t data_type, offset, array_length, array_stride;
    char name[256];
} mine_shader_member;
typedef struct mine_msl_metrics {
    uint64_t parse_ns, lower_emit_ns, validate_ns;
    uint32_t cache_hit, reserved;
} mine_msl_metrics;
/* No retained source pointers. All returned views belong to the immutable module.
 * buffer(n) maps to VS descriptor set 0 / FS set 1, binding n.
 * Fields use Metal natural layout; no Vulkan std140 reinterpretation is applied.
 * The emitted vertex POSITION negates Y, for a Vulkan positive-height viewport.
 * Both source and target use 0<=clip.z<=clip.w; no depth remapping is performed.
 * This is a source compiler slice, not a Metal library/runtime/CAMetalLayer ABI. */
/* Explicit language context: version predicates are interpreted before the
 * same typed parser/lowering. Unsupported features remain hard errors. */
int mine_msl_parse_library_options(const void *,size_t,const mine_msl_source_options *,
                                   mine_msl_library **,char *,size_t);
uint32_t mine_msl_library_language_version(const mine_msl_library *);
int mine_msl_parse_library(const void *source, size_t length, mine_msl_library **out,
                           char *diagnostic, size_t capacity);
size_t mine_msl_library_entry_count(const mine_msl_library *);
const char *mine_msl_library_entry_name(const mine_msl_library *, size_t index);
int mine_msl_library_entry_stage(const mine_msl_library *, size_t index);
int mine_msl_library_entry_has_function_constants(const mine_msl_library *, size_t index);
mine_msl_metrics mine_msl_library_metrics(const mine_msl_library *);
void mine_msl_library_destroy(mine_msl_library *);
int mine_msl_compile_stage(mine_msl_library *, const char *entry, const mine_msl_options *,
                           mine_msl_module **out, char *diagnostic, size_t capacity);
int mine_msl_compile_stage_with_constants(mine_msl_library *, const char *entry, const mine_msl_options *,
    const mine_shader_constant *values, size_t value_count, mine_msl_module **out,
    char *diagnostic, size_t capacity);
const uint32_t *mine_msl_module_words(const mine_msl_module *, size_t *word_count);
const mine_msl_resource *mine_msl_module_resources(const mine_msl_module *, size_t *count);
const struct mine_air_resource *mine_msl_module_compute_resources(const mine_msl_module *, size_t *count);
uint32_t mine_msl_module_compute_requirements(const mine_msl_module *);
const mine_shader_input_attribute *mine_msl_module_input_attributes(const mine_msl_module *, size_t *count);
const mine_msl_varying *mine_msl_module_varyings(const mine_msl_module *, size_t *count);
const mine_shader_argument *mine_msl_module_arguments(const mine_msl_module *, size_t *count);
const mine_shader_member *mine_msl_module_argument_members(const mine_msl_module *, size_t argument, size_t *count);
const char *mine_msl_module_entry(const mine_msl_module *);
mine_msl_metrics mine_msl_module_metrics(const mine_msl_module *);
void mine_msl_module_destroy(mine_msl_module *);
#ifdef __cplusplus
}
static_assert(sizeof(mine_msl_source_options) == 16);
static_assert(sizeof(mine_msl_options) == 16);
static_assert(sizeof(mine_msl_resource) == 32);
static_assert(sizeof(mine_msl_metrics) == 32);
static_assert(offsetof(mine_msl_options, stage) == 4);
static_assert(offsetof(mine_msl_resource, byte_offset) == 16);
static_assert(offsetof(mine_msl_resource, descriptor_set) == 24);
static_assert(offsetof(mine_msl_metrics, cache_hit) == 24);
#endif
#endif
