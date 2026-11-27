/* SPDX-License-Identifier: MIT */
#pragma once
#include "clock_types.h"
typedef mach_port_t semaphore_t;
#define SYNC_POLICY_FIFO 0
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t semaphore_create(task_t, semaphore_t *, int policy, int value);
kern_return_t semaphore_destroy(task_t, semaphore_t);
kern_return_t semaphore_signal(semaphore_t);
kern_return_t semaphore_wait(semaphore_t);
kern_return_t semaphore_timedwait(semaphore_t, mach_timespec_t);
#ifdef __cplusplus
}
#endif
