/* SPDX-License-Identifier: MIT */
#pragma once
#include "mach_types.h"
#include <stddef.h>
typedef integer_t vm_region_flavor_t;
typedef integer_t *vm_region_info_t;
typedef integer_t *vm_region_recurse_info_t;
enum { VM_REGION_BASIC_INFO_64 = 9, VM_REGION_BASIC_INFO = 10, VM_REGION_EXTENDED_INFO = 13 };
enum { SM_COW=1, SM_PRIVATE=2, SM_EMPTY=3, SM_SHARED=4, SM_TRUESHARED=5, SM_PRIVATE_ALIASED=6, SM_SHARED_ALIASED=7 };
#pragma pack(push,4)
typedef struct vm_region_basic_info_64 {
    vm_prot_t protection, max_protection;
    vm_inherit_t inheritance;
    boolean_t shared, reserved;
    uint64_t offset;
    integer_t behavior;
    unsigned short user_wired_count;
} vm_region_basic_info_data_64_t, *vm_region_basic_info_64_t;
typedef struct vm_region_extended_info {
    vm_prot_t protection;
    unsigned user_tag, pages_resident, pages_shared_now_private, pages_swapped_out, pages_dirtied, ref_count;
    unsigned short shadow_depth;
    unsigned char external_pager, share_mode;
    unsigned pages_reusable;
} vm_region_extended_info_data_t, *vm_region_extended_info_t;
typedef struct vm_region_submap_info_64 {
    vm_prot_t protection, max_protection;
    vm_inherit_t inheritance;
    uint64_t offset;
    unsigned user_tag, pages_resident, pages_shared_now_private, pages_swapped_out, pages_dirtied, ref_count;
    unsigned short shadow_depth;
    unsigned char external_pager, share_mode;
    boolean_t is_submap;
    integer_t behavior;
    uint32_t object_id;
    unsigned short user_wired_count, flags;
    unsigned pages_reusable;
    uint64_t object_id_full;
} vm_region_submap_info_data_64_t, *vm_region_submap_info_64_t;
typedef struct vm_region_submap_short_info_64 {
    vm_prot_t protection, max_protection;
    vm_inherit_t inheritance;
    uint64_t offset;
    unsigned user_tag, ref_count;
    unsigned short shadow_depth;
    unsigned char external_pager, share_mode;
    boolean_t is_submap;
    integer_t behavior;
    uint32_t object_id;
    unsigned short user_wired_count, flags;
} vm_region_submap_short_info_data_64_t;
#pragma pack(pop)
#define VM_REGION_BASIC_INFO_COUNT_64 (sizeof(vm_region_basic_info_data_64_t)/sizeof(natural_t))
#define VM_REGION_EXTENDED_INFO_COUNT (sizeof(vm_region_extended_info_data_t)/sizeof(natural_t))
#define VM_REGION_SUBMAP_SHORT_INFO_COUNT_64 (sizeof(vm_region_submap_short_info_data_64_t)/sizeof(natural_t))
#define VM_REGION_SUBMAP_INFO_V0_COUNT_64 (offsetof(vm_region_submap_info_data_64_t,pages_reusable)/sizeof(natural_t))
#define VM_REGION_SUBMAP_INFO_V1_COUNT_64 (offsetof(vm_region_submap_info_data_64_t,object_id_full)/sizeof(natural_t))
#define VM_REGION_SUBMAP_INFO_COUNT_64 (sizeof(vm_region_submap_info_data_64_t)/sizeof(natural_t))
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t vm_region_64(task_t, vm_address_t *, vm_size_t *, vm_region_flavor_t,
                          vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
kern_return_t mach_vm_region(task_t, mach_vm_address_t *, mach_vm_size_t *, vm_region_flavor_t,
                            vm_region_info_t, mach_msg_type_number_t *, mach_port_t *);
kern_return_t vm_region_recurse_64(task_t, vm_address_t *, vm_size_t *, natural_t *, vm_region_recurse_info_t, mach_msg_type_number_t *);
kern_return_t mach_vm_region_recurse(task_t, mach_vm_address_t *, mach_vm_size_t *, natural_t *, vm_region_recurse_info_t, mach_msg_type_number_t *);
#ifdef __cplusplus
}
#endif
