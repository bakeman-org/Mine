/* SPDX-License-Identifier: MIT */
#pragma once
#include "mach_types.h"

typedef int clock_res_t;
typedef struct mach_timespec {
    unsigned int tv_sec;
    clock_res_t tv_nsec;
} mach_timespec_t;
