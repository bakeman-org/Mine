/* SPDX-License-Identifier: MIT -- real platform image info adapter for Darwin-style traces. */
#pragma once
#include <platform/image.h>
#include <stdlib.h>
#include <string.h>
#include <uuid/uuid.h>
typedef struct {uuid_t uuid;uint64_t offset;} image_offset;
static inline void backtrace_image_offsets(void *const addresses[],image_offset infos[],unsigned count) {
 platform_image_info_t *values=(platform_image_info_t*)calloc(count,sizeof(*values));
 if(!values){memset(infos,0,count*sizeof(*infos));return;}
 platform_image_infos_for_addresses(count,(const void**)addresses,values);
 for(unsigned n=0;n<count;n++){memcpy(infos[n].uuid,values[n].identifier,16);infos[n].offset=values[n].offset;}
 free(values);
}
