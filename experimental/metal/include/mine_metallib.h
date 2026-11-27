/* SPDX-License-Identifier: MIT -- independently authored container interface. */
#ifndef MINE_OWN_METALLIB_H
#define MINE_OWN_METALLIB_H
#include "mine_air.h"
#include "mine_air_render.h"
#ifdef __cplusplus
extern "C" {
#endif
typedef struct mine_metallib_library mine_metallib_library;
enum { MINE_METALLIB_VERTEX = 0, MINE_METALLIB_FRAGMENT = 1, MINE_METALLIB_KERNEL = 2, MINE_METALLIB_EXTERN = 3,
       MINE_METALLIB_VISIBLE = 4 };
typedef struct mine_metallib_entry {
    const char *name; /* borrowed until container destruction */
    uint32_t function_type, wrapper_version;
    uint64_t air_offset, air_size;         /* original file span including wrapper/padding */
    uint64_t bitcode_offset, bitcode_size; /* original file span of raw BC payload */
    uint64_t public_metadata_offset, private_metadata_offset;
    uint32_t has_hash, reserved;
    uint8_t hash[32]; /* stored HASH tag, not an authenticated signature */
} mine_metallib_entry;
typedef struct mine_metallib_metrics {
    uint64_t container_parse_ns, air_parse_ns, air_parse_attempts;
    uint64_t prepared_libraries, prepare_cache_hits, compile_calls;
} mine_metallib_metrics;
/* Status values use MINE_AIR_*; failed calls never return success handles.
 * Input is copied. No filesystem access occurs inside this library. */
int mine_metallib_parse_library(const void *, size_t, mine_metallib_library **, char *diagnostic,
                                size_t capacity);
void mine_metallib_library_destroy(mine_metallib_library *);
size_t mine_metallib_entry_count(const mine_metallib_library *);
/* Borrowed names have the same lifetime as the parsed container. */
int mine_metallib_is_dynamic(const mine_metallib_library *);
const char *mine_metallib_install_name(const mine_metallib_library *);
size_t mine_metallib_dependency_count(const mine_metallib_library *);
const char *mine_metallib_dependency_name(const mine_metallib_library *, size_t index);
int mine_metallib_get_entry(const mine_metallib_library *, size_t, mine_metallib_entry *);
const void *mine_metallib_entry_air(const mine_metallib_library *, size_t, size_t *byte_count);
int mine_metallib_input_attributes(const mine_metallib_library *,size_t,mine_shader_input_attribute *,
                                    size_t,size_t *,char *,size_t);
/* Explicitly exposes AIR parse success/failure independently from container
 * extraction. Successful parsed libraries are cached by payload span.
 * Invalid libraries are not cached. The internal AIR handle is never exposed
 * for destruction. */
int mine_metallib_prepare_entry(mine_metallib_library *, size_t, char *, size_t);
int mine_metallib_compile_kernel(mine_metallib_library *, const char *entry,
                                 const mine_air_options *, mine_air_module **, char *diagnostic,
                                 size_t capacity);
int mine_metallib_compile_render_pair(const mine_metallib_library *,const char *vertex,
                                      const mine_metallib_library *,const char *fragment,
                                      mine_air_render_pair **,char *,size_t);
mine_metallib_metrics mine_metallib_library_metrics(mine_metallib_library *);
#ifdef __cplusplus
}
#endif
#endif
