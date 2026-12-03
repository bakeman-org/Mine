/* SPDX-License-Identifier: MIT -- x86_64 Darwin register-state layout. */
#ifndef MINE_MACH_I386_THREAD_STATUS_H
#define MINE_MACH_I386_THREAD_STATUS_H
#include "../mach_types.h"
typedef struct {
    uint64_t __rax, __rbx, __rcx, __rdx, __rdi, __rsi, __rbp, __rsp;
    uint64_t __r8, __r9, __r10, __r11, __r12, __r13, __r14, __r15;
    uint64_t __rip, __rflags, __cs, __fs, __gs;
} x86_thread_state64_t;
#define x86_THREAD_STATE64 4
#define x86_THREAD_STATE64_COUNT 42
typedef struct {
    uint32_t __trapno, __cpu, __err, __pad;
    uint64_t __faultvaddr;
} x86_exception_state64_t;
#define x86_EXCEPTION_STATE64 7
#define x86_EXCEPTION_STATE64_COUNT 4
#endif
