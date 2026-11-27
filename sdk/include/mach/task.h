/* SPDX-License-Identifier: MIT -- independently declared Darwin task exception ABI. */
#ifndef MINE_MACH_TASK_H
#define MINE_MACH_TASK_H
#include "exception_types.h"
#include "task_info.h"
#include "kern_return.h"
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t task_get_exception_ports(task_t, exception_mask_t, exception_mask_array_t,
    mach_msg_type_number_t *, exception_handler_array_t, exception_behavior_array_t, exception_flavor_array_t);
kern_return_t task_set_exception_ports(task_t, exception_mask_t, mach_port_t,
    exception_behavior_t, thread_state_flavor_t);
kern_return_t task_swap_exception_ports(task_t, exception_mask_t, mach_port_t,
    exception_behavior_t, thread_state_flavor_t, exception_mask_array_t, mach_msg_type_number_t *,
    exception_handler_array_t, exception_behavior_array_t, exception_flavor_array_t);
kern_return_t task_suspend(task_t);
kern_return_t task_resume(task_t);
kern_return_t pid_for_task(mach_port_name_t, int *);
#ifdef __cplusplus
}
#endif
#endif
