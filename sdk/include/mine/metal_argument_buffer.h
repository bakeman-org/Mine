/* SPDX-License-Identifier: MIT -- argument-buffer layout shared by guest and host. */
#ifndef MINE_METAL_ARGUMENT_BUFFER_H
#define MINE_METAL_ARGUMENT_BUFFER_H
#include <stdint.h>
enum {
    MINE_AIR_ARGUMENT_BUFFER = 1,
    MINE_AIR_ARGUMENT_TEXTURE = 2,
    MINE_AIR_ARGUMENT_SAMPLER = 3,
    MINE_AIR_ARGUMENT_INLINE = 4
};
typedef struct mine_air_argument_buffer_info {
    uint32_t encoded_length, alignment;
} mine_air_argument_buffer_info;
typedef struct mine_air_argument_buffer_member {
    uint32_t index, kind, offset, array_length, stride, data_type, access, pointee_size;
} mine_air_argument_buffer_member;
typedef struct mine_metal_indirect_binding {
    uint32_t buffer_index, offset, kind, binding;
} mine_metal_indirect_binding;
#endif
