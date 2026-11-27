/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_VM_STATISTICS_H
#define MINE_MACH_VM_STATISTICS_H
#include "mach_types.h"
typedef struct vm_statistics {
    natural_t free_count, active_count, inactive_count, wire_count, zero_fill_count,
        reactivations, pageins, pageouts, faults, cow_faults, lookups, hits, purgeable_count, purges, speculative_count;
} vm_statistics_data_t, *vm_statistics_t;
typedef struct vm_statistics64 {
    natural_t free_count, active_count, inactive_count, wire_count;
    uint64_t zero_fill_count, reactivations, pageins, pageouts, faults, cow_faults,
             lookups, hits, purges;
    natural_t purgeable_count, speculative_count;
    uint64_t decompressions, compressions, swapins, swapouts;
    natural_t compressor_page_count, throttled_count, external_page_count, internal_page_count;
    uint64_t total_uncompressed_pages_in_compressor, swapped_count;
} __attribute__((aligned(8))) vm_statistics64_data_t, *vm_statistics64_t;
#define VM_FLAGS_FIXED 0
#define VM_FLAGS_ANYWHERE 1
#define VM_FLAGS_PURGABLE 2
#define VM_FLAGS_OVERWRITE 0x4000
#define VM_FLAGS_RETURN_DATA_ADDR 0x100000
#define VM_MEMORY_OBJC_DISPATCHERS 34
#define VM_MEMORY_FOUNDATION 41
#define VM_MAKE_TAG(tag) ((int)((unsigned)(tag) << 24))
#endif
