/* SPDX-License-Identifier: MIT -- Mine Metal guest/Native POD boundary. */
#pragma once
#include <stdint.h>
#include <stddef.h>
#include "metal_argument_buffer.h"
typedef uint64_t mine_metal_handle;
enum { MINE_METAL_OK=0, MINE_METAL_INVALID=1, MINE_METAL_UNSUPPORTED=2,
       MINE_METAL_COMPILE=3, MINE_METAL_BACKEND=4, MINE_METAL_INTERNAL=5,
       MINE_METAL_NOT_FOUND=6, MINE_METAL_TIMEOUT=7, MINE_METAL_ARCHIVE_MISS=8 };
enum { MINE_METAL_ARCHIVE_CAPTURE=1, MINE_METAL_ARCHIVE_STRICT=2 };
enum { MINE_METAL_ARCHIVE_MAX_SOURCES=256 };
typedef struct {
    const mine_metal_handle *archives;
    uint32_t count, flags;
} mine_metal_archive_request;
int mine_host_metal_archive_create(mine_metal_handle,const void *,size_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_archive_data(mine_metal_handle,void *,size_t,size_t *,char *,size_t);
/* Wire states returned as a decimal string by mine_metal_command_state.
 * These describe the actual Native fence, independently of UI publication. */
enum {
    MINE_METAL_COMMAND_ENCODING=0, MINE_METAL_COMMAND_SUBMITTED=1,
    MINE_METAL_COMMAND_COMPLETED=2, MINE_METAL_COMMAND_FAILED=3
};
typedef struct {
    uint32_t struct_size,vendor,device,api_version,driver_version,reserved;
    char name[256];
    uint32_t max_threadgroup_memory_length, max_threads_per_threadgroup[3];
    uint64_t recommended_max_working_set_size;
    uint64_t max_buffer_length;
    uint32_t capability_flags;
    uint32_t max_texture_dimension_2d;
} mine_metal_device_info;
#define MINE_METAL_DEVICE_INFO_V1_SIZE offsetof(mine_metal_device_info, max_threadgroup_memory_length)
#define MINE_METAL_DEVICE_INFO_V2_SIZE offsetof(mine_metal_device_info, recommended_max_working_set_size)
enum {
    MINE_METAL_CAP_UNIFIED_MEMORY = 1u << 0,
    MINE_METAL_CAP_BC_COMPRESSION = 1u << 1,
    MINE_METAL_CAP_FLOAT32_FILTERING = 1u << 2,
    MINE_METAL_CAP_FLOAT32_MSAA = 1u << 3,
    MINE_METAL_CAP_SHADER_DRAW_PARAMS = 1u << 4,
    MINE_METAL_CAP_READ_WRITE_TIER2 = 1u << 5,
    MINE_METAL_CAP_DEPTH_CLAMP = 1u << 6,
    MINE_METAL_CAP_ANISOTROPY = 1u << 7,
    MINE_METAL_CAP_QUERY_TEXTURE_LOD = 1u << 8,
};
static inline int mine_metal_device_info_size_valid(uint32_t size) {
    return size == MINE_METAL_DEVICE_INFO_V1_SIZE ||
           size == MINE_METAL_DEVICE_INFO_V2_SIZE ||
           size == sizeof(mine_metal_device_info);
}

/* Optional additive One/One blend in reserved[1]; zero is the original ABI. */
enum { MINE_METAL_RENDER_BLEND_ADDITIVE=1 };
typedef struct {
    uint32_t struct_size, vertex_stride, attribute_count, depth_test;
    uint32_t depth_write, reserved[3];
} mine_metal_render_options;
typedef struct { uint32_t location, components, offset, reserved; } mine_metal_vertex_attribute;
typedef struct { uint32_t struct_size, flags; float clear_color[4], clear_depth; uint32_t reserved; } mine_metal_pass_options;
typedef struct { uint32_t depth_load, depth_store, stencil_load, stencil_store, clear_stencil; } mine_metal_depth_pass;
typedef struct {
    uint32_t struct_size,function_type;
    uint64_t word_count;
    char name[256];
} mine_metal_function_info;
typedef struct {
    uint64_t parse_ns,lower_emit_ns,validate_ns;
    uint32_t cache_hit,reserved;
} mine_metal_compile_metrics;
#ifdef __cplusplus
extern "C" {
#endif
struct mine_gfx_adapter;
uint64_t mine_host_metal_preferred_registry_id(void);
int mine_host_metal_device_list(struct mine_gfx_adapter *,size_t,size_t *,char *,size_t);
int mine_host_metal_device_create_adapter(const uint8_t uuid[16],mine_metal_handle *,mine_metal_device_info *,char *,size_t);
int mine_host_metal_depth_format_supported(mine_metal_handle,uint32_t);
int mine_host_metal_sample_count_supported(mine_metal_handle,uint32_t);
int mine_host_metal_device_sample_timestamps(mine_metal_handle, uint64_t *cpu_ns, uint64_t *gpu_ns);
int mine_metal_device_create(uint32_t vendor,mine_metal_handle *,mine_metal_device_info *,char *,size_t);
int mine_metal_device_info_get(mine_metal_handle,mine_metal_device_info *,char *,size_t);
uint64_t mine_host_metal_device_allocated_size(mine_metal_handle);
/* Reports whether this texture really owns an exportable image. */
int mine_host_metal_texture_sharing(mine_metal_handle,uint32_t *,char *,size_t);
uint64_t mine_host_metal_surface_version(mine_metal_handle);
int mine_metal_queue_create(mine_metal_handle,mine_metal_handle *,char *,size_t);
typedef struct mine_metal_source_options {
    uint32_t struct_size,language_version,fast_math_enabled,reserved;
} mine_metal_source_options;
int mine_metal_library_create_options(mine_metal_handle,const void *,size_t,const mine_metal_source_options *,mine_metal_handle *,char *,size_t);
int mine_host_metal_library_create_options(mine_metal_handle,const void *,size_t,const mine_metal_source_options *,mine_metal_handle *,char *,size_t);
int mine_metal_library_create(mine_metal_handle,const void *,size_t,mine_metal_handle *,char *,size_t);
int mine_metal_library_count(mine_metal_handle,uint64_t *,char *,size_t);
int mine_metal_library_entry(mine_metal_handle,uint64_t,mine_metal_function_info *,char *,size_t);
int mine_metal_function_create(mine_metal_handle,const char *,mine_metal_handle *,mine_metal_function_info *,char *,size_t);
struct mine_shader_constant;
/* Additive eight-argument call; the original unspecialized entry keeps its ABI. */
int mine_metal_function_create_constants(mine_metal_handle,const char *,const struct mine_shader_constant *,size_t,
                                        mine_metal_handle *,mine_metal_function_info *,char *,size_t);
int mine_host_metal_function_create_constants(mine_metal_handle,const char *,const struct mine_shader_constant *,size_t,
                                             mine_metal_handle *,mine_metal_function_info *,char *,size_t);
struct mine_shader_input_attribute;
struct mine_color_program;
int mine_host_metal_function_color_program(mine_metal_handle,struct mine_color_program *,char *,size_t);
int mine_host_metal_function_input_attributes(mine_metal_handle,struct mine_shader_input_attribute *,size_t,size_t *,char *,size_t);
struct mine_shader_argument;
struct mine_shader_member;
int mine_host_metal_render_pipeline_reflection(mine_metal_handle,uint32_t,size_t,size_t *,
    struct mine_shader_argument *,struct mine_shader_member *,size_t,char *,size_t);
int mine_metal_function_words(mine_metal_handle,uint32_t *,uint64_t,uint64_t *,char *,size_t);
int mine_metal_function_metrics(mine_metal_handle,mine_metal_compile_metrics *,char *,size_t);
int mine_metal_render_pipeline_create(mine_metal_handle vertex_function,mine_metal_handle fragment_function,const mine_metal_render_options *,const mine_metal_vertex_attribute *,mine_metal_handle *,char *,size_t);
int mine_host_metal_render_pipeline_archive(mine_metal_handle,mine_metal_handle,const mine_metal_render_options *,
    const mine_metal_vertex_attribute *,mine_metal_handle *,char *,size_t,const mine_metal_archive_request *);
int mine_metal_buffer_create(mine_metal_handle device,uint64_t bytes,uint32_t usage,mine_metal_handle *,char *,size_t);
void *mine_metal_buffer_contents(mine_metal_handle,char *,size_t);
int mine_metal_command_create(mine_metal_handle device,uint32_t width,uint32_t height,const mine_metal_pass_options *,mine_metal_handle *,char *,size_t);
int mine_metal_encoder_draw(mine_metal_handle command,mine_metal_handle pipeline,mine_metal_handle vertex_buffer,uint64_t vertex_offset,const void *fragment_bytes,size_t fragment_length,uint32_t first_vertex,uint32_t vertex_count,char *,size_t);
int mine_host_metal_encoder_draw_indirect(mine_metal_handle command,mine_metal_handle pipeline,
    mine_metal_handle vertices,uint64_t vertex_offset,mine_metal_handle arguments,uint64_t arguments_offset,
    const void *fragment_bytes,size_t fragment_length,char *,size_t);
typedef struct mine_metal_render_sampler_options {
    uint32_t struct_size,min_filter,mag_filter,address_s,address_t,address_r;
    uint32_t mip_filter,max_anisotropy;
} mine_metal_render_sampler_options;
enum {
    MINE_METAL_RENDER_VERTEX_CONSTANT=1, MINE_METAL_RENDER_FRAGMENT_CONSTANT=2,
    MINE_METAL_RENDER_FRAGMENT_TEXTURE=3, MINE_METAL_RENDER_FRAGMENT_SAMPLER=4,
    MINE_METAL_RENDER_VERTEX_STREAM=5, MINE_METAL_RENDER_VERTEX_TEXTURE=6,
    MINE_METAL_RENDER_VERTEX_SAMPLER=7,
    MINE_METAL_RENDER_BINDING_LIMIT=31*3+2*(128+16)
};
/* Constants use a buffer handle with offset, or immutable inline bytes
 * with no handle. Images and samplers use handles and no byte range.
 * A vertex stream uses a buffer handle and offset. */
typedef struct mine_metal_render_binding {
    uint32_t kind,index;
    mine_metal_handle handle;
    uint64_t offset;
    const void *bytes;
    size_t length;
} mine_metal_render_binding;
typedef struct mine_metal_render_draw {
    uint32_t struct_size,first,count,instances,first_instance,index_type;
    int32_t base_vertex;
    uint32_t reserved;
    mine_metal_handle indices;
    uint64_t index_offset;
    float viewport[6];
    uint32_t scissor[4],has_scissor,cull_mode,clockwise,depth_compare,depth_write,triangle_strip;
    uint32_t depth_clip_mode,triangle_fill_mode;
    float depth_bias,depth_bias_slope,depth_bias_clamp,blend_color[4];
} mine_metal_render_draw;
int mine_host_metal_render_sampler_create(mine_metal_handle,const mine_metal_render_sampler_options *,
    mine_metal_handle *,char *,size_t);
int mine_host_metal_encoder_draw_resources(mine_metal_handle command,mine_metal_handle pipeline,
    mine_metal_handle vertices,uint64_t vertex_offset,uint32_t first,uint32_t count,
    const mine_metal_render_binding *,size_t,char *,size_t);
int mine_host_metal_encoder_draw_state(mine_metal_handle command,mine_metal_handle pipeline,
    mine_metal_handle vertices,uint64_t vertex_offset,const mine_metal_render_draw *,
    const mine_metal_render_binding *,size_t,char *,size_t);
int mine_metal_command_commit(mine_metal_handle,char *,size_t);
int mine_metal_command_finish(mine_metal_handle,uint64_t,char *,size_t);
int mine_metal_command_readback(mine_metal_handle,void *,size_t,uint64_t,char *,size_t);
int mine_metal_command_state(mine_metal_handle,char *,size_t);
int mine_host_metal_queue_marker(mine_metal_handle queue,mine_metal_handle *,char *,size_t);
int mine_host_metal_event_create(mine_metal_handle device,mine_metal_handle *,char *,size_t);
enum {
    MINE_METAL_FENCE_VERTEX=1, MINE_METAL_FENCE_FRAGMENT=2,
    MINE_METAL_FENCE_COMPUTE=4, MINE_METAL_FENCE_BLIT=8
};
int mine_host_metal_pass_fence_create(mine_metal_handle,mine_metal_handle *,char *,size_t);
int mine_host_metal_pass_fence_encode(mine_metal_handle command,mine_metal_handle fence,
                                      uint32_t stages,uint32_t update,char *,size_t);
typedef struct mine_metal_event_token { uint8_t bytes[40]; } mine_metal_event_token;
int mine_host_metal_shared_event_create(mine_metal_handle device,mine_metal_handle *,char *,size_t);
int mine_host_metal_event_handle_create(mine_metal_handle event,mine_metal_handle *,char *,size_t);
int mine_host_metal_event_handle_encode(mine_metal_handle handle,mine_metal_event_token *,char *,size_t);
int mine_host_metal_event_handle_decode(const mine_metal_event_token *,mine_metal_handle *,char *,size_t);
int mine_host_metal_event_handle_open(mine_metal_handle device,mine_metal_handle handle,
                                     mine_metal_handle *,char *,size_t);
int mine_host_metal_event_get_value(mine_metal_handle event,uint64_t *value,char *,size_t);
int mine_host_metal_event_set_value(mine_metal_handle event,uint64_t value,char *,size_t);
int mine_host_metal_event_wait_value(mine_metal_handle event,uint64_t value,uint64_t timeout,
                                     uint64_t *signaled,char *,size_t);
int mine_host_metal_event_encode(mine_metal_handle previous,mine_metal_handle event,
                                 uint64_t value,uint32_t signal,mine_metal_handle *,char *,size_t);
int mine_host_metal_event_encode_on_device(mine_metal_handle device, mine_metal_handle previous,
                                          mine_metal_handle event, uint64_t value, uint32_t signal,
                                          mine_metal_handle *, char *, size_t);
int mine_host_metal_command_commit_ordered(mine_metal_handle command,mine_metal_handle queue,
                                           uint32_t *scheduled,char *,size_t);
int mine_host_metal_command_wait_scheduled(mine_metal_handle command,uint64_t timeout,char *,size_t);
int mine_host_metal_surface_memory_create(size_t,mine_metal_handle *,void **,size_t *);
int mine_host_metal_surface_memory_wait(mine_metal_handle,uint64_t);
void mine_host_metal_surface_memory_release(mine_metal_handle);
int mine_host_metal_command_readback_surface(mine_metal_handle,mine_metal_handle,size_t,
                                            uint64_t,char *,size_t);

int mine_host_metal_live_objects(uint64_t *,size_t,char *,size_t);
int mine_host_metal_texture_from_video(mine_metal_handle,uintptr_t,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_texture_create(mine_metal_handle,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_multisample_texture_create(mine_metal_handle,uint32_t,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_sampled_texture_create(mine_metal_handle,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
enum { MINE_METAL_VIEW_2D=0, MINE_METAL_VIEW_2D_ARRAY=1, MINE_METAL_VIEW_CUBE=2 };
enum { MINE_METAL_TEXTURE_RENDER_TARGET=1, MINE_METAL_TEXTURE_SHADER_WRITE=2, MINE_METAL_TEXTURE_IOSURFACE=4 };
typedef struct {
    uint32_t width, height, format, levels, layers, array_texture, usage;
} mine_metal_mip_texture;
enum {
    MINE_METAL_HEAP_CREATE=1, MINE_METAL_HEAP_STATS,
    MINE_METAL_HEAP_BUFFER_SIZE, MINE_METAL_HEAP_TEXTURE_SIZE,
    MINE_METAL_HEAP_NEW_BUFFER, MINE_METAL_HEAP_NEW_TEXTURE,
    MINE_METAL_HEAP_BUFFER_ALIAS, MINE_METAL_HEAP_TEXTURE_ALIAS
};
enum { MINE_METAL_HEAP_PRIVATE=1, MINE_METAL_HEAP_WRITE_COMBINED=2, MINE_METAL_HEAP_PLACEMENT=4 };
typedef struct {
    uint32_t operation, flags;
    uint64_t length, offset;
    mine_metal_mip_texture texture;
    uint32_t samples;
} mine_metal_heap_request;
typedef struct {
    mine_metal_handle handle;
    uint64_t size, alignment, offset, used, allocated, available;
    uint32_t aliasable, reserved;
} mine_metal_heap_result;
int mine_host_metal_heap_operation(mine_metal_handle, const mine_metal_heap_request *,
                                   mine_metal_heap_result *, char *, size_t);
int mine_host_metal_mip_texture_create(mine_metal_handle,const mine_metal_mip_texture *,mine_metal_handle *,char *,size_t);
int mine_host_metal_texture_upload(mine_metal_handle texture,const void *bytes,size_t row,size_t length,char *,size_t);
int mine_host_metal_command_for_texture(mine_metal_handle,const mine_metal_pass_options *,mine_metal_handle *,char *,size_t);
int mine_host_metal_render_append(mine_metal_handle,mine_metal_handle,const mine_metal_pass_options *,mine_metal_handle *,char *,size_t);
int mine_host_metal_render_append_with_depth(mine_metal_handle,mine_metal_handle,mine_metal_handle,
    const mine_metal_pass_options *,const mine_metal_depth_pass *,mine_metal_handle *,char *,size_t);
int mine_host_metal_render_append_extent(mine_metal_handle device,mine_metal_handle previous,mine_metal_handle color,
    mine_metal_handle depth,uint32_t width,uint32_t height,const mine_metal_pass_options *,
    const mine_metal_depth_pass *,mine_metal_handle *,char *,size_t);
int mine_host_metal_render_append_resolve(mine_metal_handle device,mine_metal_handle previous,mine_metal_handle color,
    mine_metal_handle depth,mine_metal_handle resolve,uint32_t width,uint32_t height,const mine_metal_pass_options *,
    const mine_metal_depth_pass *,mine_metal_handle *,char *,size_t);
int mine_host_metal_command_output_clone(mine_metal_handle,mine_metal_handle,mine_metal_handle *,char *,size_t);
int mine_host_metal_command_output_clone_current(mine_metal_handle,mine_metal_handle,mine_metal_handle *,char *,size_t);
int mine_host_metal_handle_clone(mine_metal_handle,mine_metal_handle *,char *,size_t);
int mine_host_metal_stats_get(mine_metal_handle,void *,size_t,char *,size_t);
int mine_host_metal_interop_stats_get(mine_metal_handle,void *,size_t,char *,size_t);
struct mine_ui_gpu_state;
struct mine_ui_gpu_rect;
int mine_host_metal_draw_surface(mine_metal_handle,uint64_t,const struct mine_ui_gpu_state *,const struct mine_ui_gpu_rect *,const struct mine_ui_gpu_rect *,float,int,int,char *,size_t);
int mine_host_metal_draw_surface_colorspace(mine_metal_handle,uint64_t,const struct mine_ui_gpu_state *,
    const struct mine_ui_gpu_rect *,const struct mine_ui_gpu_rect *,float,int,int,uint32_t,char *,size_t);
/* Own private tensor array resources, deferred on the graphics VkDevice. */
typedef struct { float sigma; uint32_t clamp_edge; } mine_metal_gaussian;
typedef struct { uint32_t width, height; } mine_metal_spatial_extent;
int mine_host_metal_gaussian_encode(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,const mine_metal_gaussian *,mine_metal_handle *,char *,size_t);
int mine_host_metal_scale_encode(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_spatial_scale_encode(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,const mine_metal_spatial_extent *,mine_metal_handle *,char *,size_t);
typedef struct mine_metal_temporal_descriptor {
 uint32_t input_width,input_height,output_width,output_height;
 uint32_t color_format,depth_format,motion_format,output_format;
} mine_metal_temporal_descriptor;
typedef struct mine_metal_temporal_parameters {
 uint32_t content_width,content_height,reset,depth_reversed;
 float jitter_x,jitter_y,motion_x,motion_y,pre_exposure;
} mine_metal_temporal_parameters;
typedef struct mine_metal_temporal_frame {
 mine_metal_handle color,depth,motion,output,exposure;
 mine_metal_temporal_parameters parameters;
} mine_metal_temporal_frame;
int mine_host_metal_temporal_supported(mine_metal_handle);
int mine_host_metal_temporal_create(mine_metal_handle,const mine_metal_temporal_descriptor *,mine_metal_handle *,char *,size_t);
int mine_host_metal_temporal_encode(mine_metal_handle,mine_metal_handle,const mine_metal_temporal_frame *,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_create(mine_metal_handle,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_create_format(mine_metal_handle,uint32_t,uint32_t,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_half_create(mine_metal_handle,uint32_t,uint32_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_upload(mine_metal_handle,const void *,size_t,char *,size_t);
int mine_host_metal_tensor_encode(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,const void *,const void *,size_t,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_encode_binary(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,const void *,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_encode_rearrange(mine_metal_handle,mine_metal_handle,mine_metal_handle,mine_metal_handle,const void *,mine_metal_handle *,char *,size_t);
int mine_host_metal_tensor_readback(mine_metal_handle,void *,size_t,uint64_t,char *,size_t);
/* Same-device AIR compute/blit, additive private POD boundary. */
typedef struct {uint32_t struct_size,max_threads,execution_width,reserved;} mine_metal_compute_info;
enum { MINE_METAL_THREADGROUP_BINDING=3, MINE_METAL_COMPUTE_INLINE_BINDING=4,
       MINE_METAL_MAX_COMPUTE_BINDINGS=31+128+31 };
typedef struct {uint32_t index,kind;mine_metal_handle handle;uint64_t offset;uint32_t access,image_type;} mine_metal_compute_binding;
typedef struct {uint32_t struct_size,group_mode,grid[3],local[3];} mine_metal_compute_grid;
typedef struct {
    mine_metal_compute_grid grid;
    mine_metal_handle argument_buffer;
    uint64_t argument_offset;
} mine_metal_compute_indirect_grid;
typedef struct {
    mine_metal_compute_grid grid;
    uint64_t selection;
    uint32_t slot, reserved;
    uint64_t reserved2;
} mine_metal_compute_masked_grid;
typedef struct {uint64_t source_offset,destination_offset,size;} mine_metal_buffer_copy;
typedef struct {
    uint32_t struct_size,to_image,x,y,width,height;
    uint64_t offset,row,image_stride;
    uint32_t level,slice;
} mine_metal_image_copy;
typedef struct {uint32_t x,y,level,slice;} mine_metal_subresource;
typedef struct {
    uint32_t width,height;
    mine_metal_subresource source,destination;
} mine_metal_texture_copy;
int mine_host_metal_binary_library_create(mine_metal_handle,const void*,size_t,mine_metal_handle*,char*,size_t);
int mine_host_metal_binary_metadata(mine_metal_handle,uint32_t index,uint32_t *kind,uint32_t *dependency_count,
                                    char *name,size_t capacity);
int mine_host_metal_function_link(mine_metal_handle,const mine_metal_handle *libraries,size_t count,
                                  mine_metal_handle *out,char *diagnostic,size_t capacity);
int mine_host_metal_argument_buffer_layout(mine_metal_handle function,uint32_t buffer_index,
        mine_air_argument_buffer_info *info,mine_air_argument_buffer_member *members,size_t capacity,
        size_t *count,char *diagnostic,size_t diagnostic_capacity);
int mine_host_metal_compute_indirect_bindings(mine_metal_handle pipeline,mine_metal_indirect_binding *out,
        size_t capacity,size_t *count,char *diagnostic,size_t diagnostic_capacity);
int mine_host_metal_compute_pipeline_create(mine_metal_handle,mine_metal_handle,mine_metal_handle*,mine_metal_compute_info*,char*,size_t);
int mine_host_metal_compute_pipeline_archive(mine_metal_handle,mine_metal_handle,mine_metal_handle *,
    mine_metal_compute_info *,char *,size_t,const mine_metal_archive_request *);
int mine_host_metal_compute_command(mine_metal_handle,mine_metal_handle,mine_metal_handle*,char*,size_t);
/* Returns a byte slice token scoped to this command buffer. */
int mine_host_metal_compute_set_bytes(mine_metal_handle,const void *,size_t,uint64_t *,char *,size_t);
int mine_host_metal_compute_dispatch(mine_metal_handle,mine_metal_handle,const mine_metal_compute_grid*,const mine_metal_compute_binding*,size_t,char*,size_t);
int mine_host_metal_compute_barrier(mine_metal_handle,char*,size_t);
int mine_host_metal_compute_icb_range(mine_metal_handle command,mine_metal_handle range_buffer,
    uint64_t offset,uint32_t command_capacity,uint64_t *selection,char *,size_t);
int mine_host_metal_compute_copy_buffer(mine_metal_handle,mine_metal_handle,mine_metal_handle,
    const mine_metal_buffer_copy *,char *,size_t);
int mine_host_metal_compute_copy(mine_metal_handle,mine_metal_handle,mine_metal_handle,const mine_metal_image_copy*,char*,size_t);
int mine_host_metal_compute_copy_texture(mine_metal_handle,mine_metal_handle,mine_metal_handle,
    uint32_t,uint32_t,uint32_t,uint32_t,uint32_t,uint32_t,char*,size_t);
int mine_host_metal_compute_copy_texture_region(mine_metal_handle,mine_metal_handle,mine_metal_handle,
    const mine_metal_texture_copy *,char *,size_t);
int mine_host_metal_compute_mipmaps(mine_metal_handle,mine_metal_handle,char *,size_t);
int mine_metal_handle_release(mine_metal_handle,char *,size_t);
#ifdef __cplusplus
}
static_assert(sizeof(mine_metal_source_options)==16);
static_assert(sizeof(mine_metal_compute_info)==16);
static_assert(sizeof(mine_metal_compute_binding)==32);
static_assert(sizeof(mine_metal_compute_grid)==32);
static_assert(sizeof(mine_metal_compute_indirect_grid)==48);
static_assert(sizeof(mine_metal_compute_masked_grid)==56);
static_assert(sizeof(mine_metal_buffer_copy)==24);
static_assert(offsetof(mine_metal_image_copy,level)==48 && sizeof(mine_metal_image_copy)==56);
static_assert(sizeof(mine_metal_texture_copy)==40);
static_assert(sizeof(mine_metal_mip_texture)==28);
static_assert(sizeof(mine_metal_heap_request)==56 && sizeof(mine_metal_heap_result)==64);
static_assert(sizeof(mine_metal_compile_metrics)==32);
static_assert(sizeof(mine_metal_render_options)==32);
static_assert(sizeof(mine_metal_vertex_attribute)==16);
static_assert(sizeof(mine_metal_pass_options)==32);
static_assert(MINE_METAL_DEVICE_INFO_V1_SIZE==280);
static_assert(MINE_METAL_DEVICE_INFO_V2_SIZE==296);
static_assert(sizeof(mine_metal_device_info)==320);
static_assert(offsetof(mine_metal_device_info,name)==24);
static_assert(sizeof(mine_metal_function_info)==272);
static_assert(offsetof(mine_metal_function_info,name)==16);
#endif
