/* SPDX-License-Identifier: MIT
 * Darwin user page geometry and the cross-architecture page bounds. */
#ifndef MINE_MACH_VM_PARAM_H
#define MINE_MACH_VM_PARAM_H
#if defined(__arm64__)
#define PAGE_SHIFT 14
#else
#define PAGE_SHIFT 12
#endif
#define PAGE_SIZE (1 << PAGE_SHIFT)
#define PAGE_MASK (PAGE_SIZE - 1)
#define PAGE_MIN_SHIFT 12
#define PAGE_MIN_SIZE 4096
#define PAGE_MIN_MASK 4095
#define PAGE_MAX_SHIFT 14
#define PAGE_MAX_SIZE 16384
#define PAGE_MAX_MASK 16383
#ifndef __ASSEMBLER__
#include <stdint.h>
#define MACH_VM_MIN_ADDRESS UINT64_C(0)
#define MACH_VM_MAX_ADDRESS UINT64_C(0x7fffffe00000)
#define round_page(value) (((value) + PAGE_MASK) & ~(uintptr_t)PAGE_MASK)
#define trunc_page(value) ((value) & ~(uintptr_t)PAGE_MASK)
#endif
#endif
