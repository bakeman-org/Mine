/* SPDX-License-Identifier: MIT -- independently declared Darwin exception ABI. */
#ifndef MINE_MACH_EXCEPTION_TYPES_H
#define MINE_MACH_EXCEPTION_TYPES_H
#include "mach_types.h"
typedef int exception_type_t;
typedef integer_t *exception_data_t;
typedef int exception_behavior_t;
typedef unsigned int exception_mask_t;
typedef exception_mask_t *exception_mask_array_t;
typedef mach_port_t exception_handler_t;
typedef exception_handler_t *exception_handler_array_t;
typedef exception_behavior_t *exception_behavior_array_t;
/* A handler flavor is a thread-state flavor id; the array typedef above
 * already existed, but the scalar type Darwin exposes was missing. */
typedef thread_state_flavor_t exception_flavor_t;
typedef thread_state_flavor_t *exception_flavor_array_t;
#define EXC_BAD_ACCESS 1
#define EXC_BAD_INSTRUCTION 2
#define EXC_ARITHMETIC 3
#define EXC_EMULATION 4
#define EXC_SOFTWARE 5
#define EXC_BREAKPOINT 6
#define EXC_SYSCALL 7
#define EXC_MACH_SYSCALL 8
#define EXC_RPC_ALERT 9
#define EXC_CRASH 10
#define EXC_RESOURCE 11
#define EXC_GUARD 12
#define EXC_CORPSE_NOTIFY 13
#define EXC_MASK_BAD_ACCESS (1U << EXC_BAD_ACCESS)
#define EXC_MASK_BAD_INSTRUCTION (1U << EXC_BAD_INSTRUCTION)
#define EXC_MASK_ARITHMETIC (1U << EXC_ARITHMETIC)
#define EXC_MASK_EMULATION (1U << EXC_EMULATION)
#define EXC_MASK_SOFTWARE (1U << EXC_SOFTWARE)
#define EXC_MASK_BREAKPOINT (1U << EXC_BREAKPOINT)
#define EXC_MASK_SYSCALL (1U << EXC_SYSCALL)
#define EXC_MASK_MACH_SYSCALL (1U << EXC_MACH_SYSCALL)
#define EXC_MASK_RPC_ALERT (1U << EXC_RPC_ALERT)
#define EXC_MASK_CRASH (1U << EXC_CRASH)
#define EXC_MASK_RESOURCE (1U << EXC_RESOURCE)
#define EXC_MASK_GUARD (1U << EXC_GUARD)
#define EXC_MASK_CORPSE_NOTIFY (1U << EXC_CORPSE_NOTIFY)
#define EXCEPTION_DEFAULT 1
#define EXCEPTION_STATE 2
#define EXCEPTION_STATE_IDENTITY 3
#define MACH_EXCEPTION_CODES 0x80000000U
#endif
