/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
#include "machine.h"
#include "vm_statistics.h"
typedef integer_t *host_info_t, *host_info64_t, host_flavor_t;
enum { HOST_BASIC_INFO=1, HOST_PREFERRED_USER_ARCH=12 };
#pragma pack(push, 4)
typedef struct host_basic_info {
    integer_t max_cpus, avail_cpus;
    natural_t memory_size;
    cpu_type_t cpu_type;
    cpu_subtype_t cpu_subtype;
    cpu_threadtype_t cpu_threadtype;
    integer_t physical_cpu, physical_cpu_max, logical_cpu, logical_cpu_max;
    uint64_t max_mem;
} host_basic_info_data_t, *host_basic_info_t;
#pragma pack(pop)
typedef struct host_preferred_user_arch {
    cpu_type_t cpu_type;
    cpu_subtype_t cpu_subtype;
} host_preferred_user_arch_data_t, *host_preferred_user_arch_t;
#define HOST_BASIC_INFO_COUNT ((mach_msg_type_number_t)(sizeof(host_basic_info_data_t) / sizeof(integer_t)))
#define HOST_PREFERRED_USER_ARCH_COUNT ((mach_msg_type_number_t)(sizeof(host_preferred_user_arch_data_t) / sizeof(integer_t)))
enum { HOST_LOAD_INFO=1, HOST_VM_INFO=2, HOST_CPU_LOAD_INFO=3, HOST_VM_INFO64=4 };
#define HOST_VM_INFO64_COUNT ((mach_msg_type_number_t)(sizeof(vm_statistics64_data_t) / sizeof(integer_t)))
#define HOST_VM_INFO64_LATEST_COUNT HOST_VM_INFO64_COUNT
#define HOST_VM_INFO64_REV2_COUNT HOST_VM_INFO64_COUNT
#define HOST_VM_INFO64_REV1_COUNT ((mach_msg_type_number_t)(offsetof(vm_statistics64_data_t, swapped_count) / sizeof(integer_t)))
#define HOST_VM_INFO64_REV0_COUNT ((mach_msg_type_number_t)(offsetof(vm_statistics64_data_t, decompressions) / sizeof(integer_t)))
enum { CPU_STATE_USER=0, CPU_STATE_SYSTEM=1, CPU_STATE_IDLE=2, CPU_STATE_NICE=3, CPU_STATE_MAX=4 };
typedef struct host_cpu_load_info { natural_t cpu_ticks[CPU_STATE_MAX]; } host_cpu_load_info_data_t;
typedef struct host_load_info { integer_t avenrun[3], mach_factor[3]; } host_load_info_data_t;
#define HOST_VM_INFO_COUNT (sizeof(vm_statistics_data_t) / sizeof(integer_t))
#define HOST_VM_INFO_REV2_COUNT HOST_VM_INFO_COUNT
#define HOST_VM_INFO_REV1_COUNT (offsetof(vm_statistics_data_t, speculative_count) / sizeof(integer_t))
#define HOST_VM_INFO_REV0_COUNT (offsetof(vm_statistics_data_t, purgeable_count) / sizeof(integer_t))
#define HOST_CPU_LOAD_INFO_COUNT (sizeof(host_cpu_load_info_data_t) / sizeof(integer_t))
#define HOST_LOAD_INFO_COUNT (sizeof(host_load_info_data_t) / sizeof(integer_t))
enum { PROCESSOR_BASIC_INFO=1, PROCESSOR_CPU_LOAD_INFO=2 };
typedef integer_t *processor_info_t, *processor_info_array_t;
typedef struct processor_basic_info {
    integer_t running, num_processors;
} processor_basic_info_data_t, *processor_basic_info_t;
typedef struct processor_cpu_load_info {
    natural_t cpu_ticks[CPU_STATE_MAX];
} processor_cpu_load_info_data_t, *processor_cpu_load_info_t;
#define PROCESSOR_BASIC_INFO_COUNT ((mach_msg_type_number_t)(sizeof(processor_basic_info_data_t) / sizeof(integer_t)))
#define PROCESSOR_CPU_LOAD_INFO_COUNT ((mach_msg_type_number_t)(sizeof(processor_cpu_load_info_data_t) / sizeof(integer_t)))
