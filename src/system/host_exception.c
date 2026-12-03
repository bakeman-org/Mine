/* SPDX-License-Identifier: MIT -- explicit unavailable host exception capability. */
#include <mach/host_priv.h>
#include <mach/task.h>
#include <mach/thread_act.h>

/* Mine's process-local Mach IPC does not implement a privileged host object or
 * host-wide exception delivery. These entry points report that absence. They
 * do not publish an empty successful snapshot, acquire/consume rights, change
 * handler state, or access output storage on failure. */
kern_return_t host_get_exception_ports(host_priv_t host,exception_mask_t mask,
    exception_mask_array_t masks,mach_msg_type_number_t *count,exception_handler_array_t handlers,
    exception_behavior_array_t behaviors,exception_flavor_array_t flavors) {
    (void)host;(void)mask;(void)masks;(void)count;(void)handlers;(void)behaviors;(void)flavors;
    return KERN_NOT_SUPPORTED;
}
kern_return_t host_set_exception_ports(host_priv_t host,exception_mask_t mask,mach_port_t port,
    exception_behavior_t behavior,thread_state_flavor_t flavor) {
    (void)host;(void)mask;(void)port;(void)behavior;(void)flavor;
    return KERN_NOT_SUPPORTED;
}
kern_return_t host_swap_exception_ports(host_priv_t host,exception_mask_t mask,mach_port_t port,
    exception_behavior_t behavior,thread_state_flavor_t flavor,exception_mask_array_t masks,
    mach_msg_type_number_t *count,exception_handler_array_t handlers,
    exception_behavior_array_t behaviors,exception_flavor_array_t flavors) {
    (void)host;(void)mask;(void)port;(void)behavior;(void)flavor;
    (void)masks;(void)count;(void)handlers;(void)behaviors;(void)flavors;
    return KERN_NOT_SUPPORTED;
}

/* Task/thread Mach fault delivery is also unavailable. In particular a
 * successful registration must not be advertised without routing faults to
 * the registered port and waiting for the handler's reply. Callers such as
 * crash reporters can handle the explicit capability failure. */
#define UNAVAILABLE_EXCEPTION_PORTS(scope, target_type) \
kern_return_t scope##_get_exception_ports(target_type target, exception_mask_t mask, \
    exception_mask_array_t masks, mach_msg_type_number_t *count, exception_handler_array_t handlers, \
    exception_behavior_array_t behaviors, exception_flavor_array_t flavors) { \
    (void)target; (void)mask; (void)masks; (void)count; (void)handlers; (void)behaviors; (void)flavors; \
    return KERN_NOT_SUPPORTED; \
} \
kern_return_t scope##_set_exception_ports(target_type target, exception_mask_t mask, mach_port_t port, \
    exception_behavior_t behavior, thread_state_flavor_t flavor) { \
    (void)target; (void)mask; (void)port; (void)behavior; (void)flavor; \
    return KERN_NOT_SUPPORTED; \
}
#define UNAVAILABLE_SWAP_EXCEPTION_PORTS(scope, target_type) \
kern_return_t scope##_swap_exception_ports(target_type target, exception_mask_t mask, mach_port_t port, \
    exception_behavior_t behavior, thread_state_flavor_t flavor, exception_mask_array_t masks, \
    mach_msg_type_number_t *count, exception_handler_array_t handlers, \
    exception_behavior_array_t behaviors, exception_flavor_array_t flavors) { \
    (void)target; (void)mask; (void)port; (void)behavior; (void)flavor; (void)masks; (void)count; \
    (void)handlers; (void)behaviors; (void)flavors; \
    return KERN_NOT_SUPPORTED; \
}
#ifndef __arm64__
extern kern_return_t mine_host_task_exception_ports(int, task_t, exception_mask_t, mach_port_t,
    exception_behavior_t, thread_state_flavor_t, exception_mask_array_t, mach_msg_type_number_t *,
    exception_handler_array_t, exception_behavior_array_t, exception_flavor_array_t);
kern_return_t task_get_exception_ports(task_t task, exception_mask_t mask,
    exception_mask_array_t masks, mach_msg_type_number_t *count, exception_handler_array_t handlers,
    exception_behavior_array_t behaviors, exception_flavor_array_t flavors) {
    return mine_host_task_exception_ports(0, task, mask, 0, 0, 0,
                                          masks, count, handlers, behaviors, flavors);
}
kern_return_t task_set_exception_ports(task_t task, exception_mask_t mask, mach_port_t port,
    exception_behavior_t behavior, thread_state_flavor_t flavor) {
    return mine_host_task_exception_ports(1, task, mask, port, behavior, flavor,
                                          0, 0, 0, 0, 0);
}
kern_return_t task_swap_exception_ports(task_t task, exception_mask_t mask, mach_port_t port,
    exception_behavior_t behavior, thread_state_flavor_t flavor, exception_mask_array_t masks,
    mach_msg_type_number_t *count, exception_handler_array_t handlers,
    exception_behavior_array_t behaviors, exception_flavor_array_t flavors) {
    return mine_host_task_exception_ports(1, task, mask, port, behavior, flavor,
                                          masks, count, handlers, behaviors, flavors);
}
#endif
UNAVAILABLE_EXCEPTION_PORTS(thread, thread_act_t)
UNAVAILABLE_SWAP_EXCEPTION_PORTS(thread, thread_act_t)
#undef UNAVAILABLE_SWAP_EXCEPTION_PORTS
#undef UNAVAILABLE_EXCEPTION_PORTS
