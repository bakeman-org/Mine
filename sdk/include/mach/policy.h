/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_POLICY_H
#define MINE_MACH_POLICY_H
#include "mach_types.h"
typedef int policy_t;
typedef integer_t *policy_base_t;
#define POLICY_NULL 0
#define POLICY_TIMESHARE 1
#define POLICY_RR 2
#define POLICY_FIFO 4
typedef struct policy_timeshare_base { integer_t base_priority; }
    policy_timeshare_base_data_t, *policy_timeshare_base_t;
typedef struct policy_rr_base { integer_t base_priority, quantum; }
    policy_rr_base_data_t, *policy_rr_base_t;
typedef struct policy_fifo_base { integer_t base_priority; }
    policy_fifo_base_data_t, *policy_fifo_base_t;
#define POLICY_TIMESHARE_BASE_COUNT 1
#define POLICY_RR_BASE_COUNT 2
#define POLICY_FIFO_BASE_COUNT 1
#endif
