/* SPDX-License-Identifier: MIT -- public host exception ABI; routing unavailable. */
#ifndef MINE_MACH_HOST_PRIV_H
#define MINE_MACH_HOST_PRIV_H
#include "kern_return.h"
#include "exception_types.h"
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t host_get_exception_ports(host_priv_t,exception_mask_t,exception_mask_array_t,
    mach_msg_type_number_t *,exception_handler_array_t,exception_behavior_array_t,exception_flavor_array_t);
kern_return_t host_set_exception_ports(host_priv_t,exception_mask_t,mach_port_t,
    exception_behavior_t,thread_state_flavor_t);
kern_return_t host_swap_exception_ports(host_priv_t,exception_mask_t,mach_port_t,
    exception_behavior_t,thread_state_flavor_t,exception_mask_array_t,mach_msg_type_number_t *,
    exception_handler_array_t,exception_behavior_array_t,exception_flavor_array_t);
#ifdef __cplusplus
}
#endif
#endif
