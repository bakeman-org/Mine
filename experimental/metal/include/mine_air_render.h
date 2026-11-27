/* SPDX-License-Identifier: MIT -- AIR graphics stage-pair and ordinary gfx reflection. */
#pragma once
#include "mine_air.h"
#include "mine_msl.h"
#include "mine_shader_constants.h"
#ifdef __cplusplus
extern "C" {
#endif

typedef struct mine_air_render_pair mine_air_render_pair;
typedef struct mine_air_render_input {
    const void *bytes;
    size_t byte_count;
    const char *entry;
    const uint8_t *identity; /* optional 32-byte metallib HASH metadata */
} mine_air_render_input;
typedef struct mine_air_render_stage {
    const uint32_t *words;
    size_t word_count;
    const mine_msl_resource *resources;
    size_t resource_count;
    const char *entry;
} mine_air_render_stage;

/* The vertex metadata defines varying locations. An optional fragment must
 * match generated semantic names and float vector types. */
int mine_air_render_compile_pair(const mine_air_render_input *vertex,const mine_air_render_input *fragment,
                                 mine_air_render_pair **,char *,size_t);
int mine_air_render_input_attributes(const mine_air_render_input *,uint32_t stage,mine_shader_input_attribute *,size_t,
                                      size_t *,char *,size_t);
int mine_air_render_pair_stage(const mine_air_render_pair *,uint32_t stage,mine_air_render_stage *);
const mine_shader_argument *mine_air_render_pair_arguments(const mine_air_render_pair *,uint32_t stage,size_t *count);
const mine_shader_member *mine_air_render_pair_argument_members(const mine_air_render_pair *,uint32_t stage,size_t argument,size_t *count);
/* Public binding metadata for the selected binary kernel, retained independently of SPIR-V. */
typedef struct mine_air_kernel_reflection mine_air_kernel_reflection;
int mine_air_kernel_reflection_create(const mine_air_render_input *,mine_air_kernel_reflection **,char *,size_t);
int mine_air_kernel_reflection_get(const mine_air_kernel_reflection *,size_t,size_t *,
                                   mine_shader_argument *,mine_shader_member *,size_t);
void mine_air_kernel_reflection_destroy(mine_air_kernel_reflection *);

void mine_air_render_pair_destroy(mine_air_render_pair *);

typedef struct mine_air_render_specialization mine_air_render_specialization;
typedef struct mine_air_link_input {
    const void *bytes;
    size_t byte_count;
} mine_air_link_input;
/* Resolve external render or compute helpers from explicitly supplied AIR modules.
 * Earlier providers take precedence. The result owns the linked stage bytes. */
int mine_air_render_link(const mine_air_render_input *stage, const mine_air_link_input *providers,
                         size_t count, mine_air_render_specialization **out, char *diagnostic, size_t capacity);

/* Resolves typed values by index before name, ignores unrelated values, and
 * owns the resulting bitcode. Input/old pair ABIs remain unchanged. */
int mine_air_render_specialize(const mine_air_render_input *,const mine_shader_constant *,size_t,
                               mine_air_render_specialization **,char *,size_t);
int mine_air_render_specialization_input(const mine_air_render_specialization *,mine_air_render_input *);
void mine_air_render_specialization_destroy(mine_air_render_specialization *);
#ifdef __cplusplus
}
#endif
