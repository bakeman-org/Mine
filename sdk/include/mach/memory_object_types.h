/* SPDX-License-Identifier: MIT */
#pragma once
#include "mach_types.h"
typedef uint64_t memory_object_size_t, memory_object_offset_t;
typedef mach_port_t mem_entry_name_port_t;
#define MAP_MEM_NAMED_CREATE 0x020000
#define MAP_MEM_VM_COPY      0x200000
