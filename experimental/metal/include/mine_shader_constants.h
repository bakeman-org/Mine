/* SPDX-License-Identifier: MIT -- versioned scalar/vector Metal constant values. */
#pragma once
#include <stddef.h>
#include <stdint.h>
enum { MINE_SHADER_CONSTANT_ABI=1, MINE_SHADER_CONSTANT_NAMED=1 };
typedef struct mine_shader_constant {
    uint32_t struct_size,abi_version,data_type,index;
    uint32_t flags,byte_count,reserved[2];
    char name[256];
    uint8_t value[64];
} mine_shader_constant;
/* Data-type numbers are Metal's public scalar/vector MTLDataType values.
 * Three-component values have the same host storage extent as four components. */
static inline size_t mine_shader_constant_type_size(uint32_t type) {
    static const uint32_t types[][2]={{3,4},{16,2},{29,4},{33,4},{37,2},{41,2},{45,1},{49,1},{53,1}};
    for (size_t index=0;index<sizeof(types)/sizeof(types[0]);++index)
        if (type>=types[index][0] && type<types[index][0]+4) {
            uint32_t lanes=type-types[index][0]+1;
            return types[index][1]*(lanes==3?4:lanes);
        }
    return 0;
}
#ifdef __cplusplus
static_assert(sizeof(mine_shader_constant)==352);
#endif
