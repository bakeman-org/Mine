/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

#define ARM_THREAD_STATE64 6
typedef struct arm_thread_state64 {
    uint64_t __x[29];
    uint64_t __fp, __lr, __sp, __pc;
    uint32_t __cpsr, __pad;
} arm_thread_state64_t;
#define ARM_THREAD_STATE64_COUNT (sizeof(arm_thread_state64_t) / sizeof(uint32_t))
#define arm_thread_state64_get_pc(state) ((state).__pc)
