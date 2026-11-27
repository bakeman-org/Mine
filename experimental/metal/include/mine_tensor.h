/* SPDX-License-Identifier: MIT -- independently authored internal MPS tensor ABI.
 * These are GPU-resident RGBA32Float or RGBA16Float array images on the existing gfx device.
 * They are never interchangeable with mine_vk resources or DMA-BUF targets. */
#pragma once
#include "mine_gfx.h"
enum { MINE_TENSOR_RELU=1,MINE_TENSOR_RELUN=2,MINE_TENSOR_SIGMOID=3,
       MINE_TENSOR_TANH=4,MINE_TENSOR_POOL_MAX=5,MINE_TENSOR_POOL_AVERAGE=6,
       MINE_TENSOR_PAD=7,MINE_TENSOR_CONVOLUTION=8,MINE_TENSOR_TRANSPOSE=9,MINE_TENSOR_CAST=10 };
enum { MINE_TENSOR_ADD=11,MINE_TENSOR_MULTIPLY=12,MINE_TENSOR_RESHAPE=13,MINE_TENSOR_SWAP_AXES=14,MINE_TENSOR_MATMUL=15 };
static inline int mine_tensor_half_operation(uint32_t operation) {
 return operation==MINE_TENSOR_RELU||operation==MINE_TENSOR_SIGMOID||operation==MINE_TENSOR_POOL_MAX||
        operation==MINE_TENSOR_CONVOLUTION||operation==MINE_TENSOR_CAST;
}
typedef struct mine_tensor_options {
 uint32_t struct_size,operation,input_channels,output_channels;
 uint32_t number_of_images,kernel_width,kernel_height,stride_x,stride_y;
 int32_t offset_x,offset_y;
 uint32_t edge_mode,padding_x,padding_y,padding_channels,reserved;
 float parameter_a,parameter_b;
 uint32_t reserved_tail[2];
 uint32_t groups,dilation_x,dilation_y;
 int32_t kernel_offset_x,kernel_offset_y;
 uint32_t bias_present,activation;
} mine_tensor_options;
typedef struct mine_tensor_binary_options {
 uint32_t struct_size,operation,primary_channels,primary_batch;
 uint32_t secondary_channels,secondary_batch,result_channels,result_batch;
} mine_tensor_binary_options;
typedef struct mine_tensor_rearrange_options {
 uint32_t struct_size,operation,source_channels,source_batch;
 uint32_t result_channels,result_batch,dimension_a,dimension_b;
} mine_tensor_rearrange_options;
#ifdef __cplusplus
extern "C" {
#endif
int mine_gfx_scale_command_create(mine_gfx_device*,mine_gfx_command**,char*,size_t);
int mine_gfx_scale_command_create_options(mine_gfx_device*,uint32_t flags,mine_gfx_command**,char*,size_t);
int mine_gfx_scale_command_append(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,uint32_t kind,char*,size_t);
int mine_gfx_spatial_scale_command_append(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,uint32_t width,uint32_t height,char*,size_t);
typedef struct mine_gfx_temporal_scaler mine_gfx_temporal_scaler;
typedef struct mine_gfx_temporal_descriptor {
 uint32_t input_width,input_height,output_width,output_height;
 uint32_t color_format,depth_format,motion_format,output_format;
} mine_gfx_temporal_descriptor;
typedef struct mine_gfx_temporal_frame {
 mine_gfx_target *color,*depth,*motion,*output,*exposure;
 uint32_t content_width,content_height,reset,depth_reversed;
 float jitter_x,jitter_y,motion_x,motion_y,pre_exposure;
} mine_gfx_temporal_frame;
int mine_gfx_temporal_supported(mine_gfx_device *);
int mine_gfx_temporal_create(mine_gfx_device *,const mine_gfx_temporal_descriptor *,mine_gfx_temporal_scaler **,char *,size_t);
void mine_gfx_temporal_destroy(mine_gfx_temporal_scaler *);
int mine_gfx_temporal_command(mine_gfx_temporal_scaler *,const mine_gfx_temporal_frame *,mine_gfx_command **,char *,size_t);
int mine_gfx_gaussian_command_append(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,float sigma,uint32_t clamp_edge,char*,size_t);
int mine_gfx_tensor_create(mine_gfx_device*,uint32_t width,uint32_t height,uint32_t array_length,
                          mine_gfx_target**,char*,size_t);
int mine_gfx_tensor_create_format(mine_gfx_device*,uint32_t width,uint32_t height,uint32_t array_length,
                                 uint32_t pixel_format,mine_gfx_target**,char*,size_t);
/* Explicit own-fixture/raw resource upload only. Copies bytes into owned
 * staging, without GPU submission or waits. The next command consumes it. */
int mine_gfx_tensor_upload(mine_gfx_target*,const void*,size_t,char*,size_t);
int mine_gfx_tensor_command_create(mine_gfx_device*,mine_gfx_command**,char*,size_t);
/* Coefficients use the source image's Float32 or binary16 element representation. */
int mine_gfx_tensor_command_append(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,
                                  const mine_tensor_options*,const void*values,size_t value_count,
                                  char*,size_t);
int mine_gfx_tensor_command_append_binary(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,mine_gfx_target*,
                                         const mine_tensor_binary_options*,char*,size_t);
int mine_gfx_tensor_command_append_rearrange(mine_gfx_command*,mine_gfx_target*,mine_gfx_target*,
                                            const mine_tensor_rearrange_options*,char*,size_t);
int mine_gfx_tensor_command_readback(mine_gfx_command*,void*,size_t,uint64_t,char*,size_t);
#ifdef __cplusplus
}
static_assert(sizeof(mine_tensor_options)==108);
static_assert(sizeof(mine_tensor_binary_options)==32);
static_assert(sizeof(mine_tensor_rearrange_options)==32);
#endif
