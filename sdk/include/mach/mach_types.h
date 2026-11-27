/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_TYPES_H
#define MINE_MACH_TYPES_H
#include <stdint.h>
typedef unsigned int boolean_t;
typedef unsigned int natural_t;
typedef int integer_t;
typedef int kern_return_t;
typedef int vm_prot_t;
typedef int vm_inherit_t;
typedef unsigned int mach_port_t;
typedef mach_port_t mach_port_name_t;
typedef mach_port_t task_t;
typedef mach_port_t vm_map_t;
typedef mach_port_t host_t;
typedef mach_port_t host_priv_t;
typedef mach_port_t thread_t;
typedef mach_port_t thread_act_t;
typedef natural_t mach_port_right_t;
typedef natural_t mach_port_type_t;
typedef natural_t mach_port_urefs_t;
typedef integer_t mach_port_delta_t;
typedef natural_t mach_msg_type_number_t;
typedef thread_t *thread_act_array_t;
typedef thread_t *thread_act_port_array_t;
typedef int thread_state_flavor_t;
typedef natural_t *thread_state_t;
typedef unsigned long vm_address_t;
typedef unsigned long vm_size_t;
typedef unsigned long vm_offset_t;
typedef uint64_t mach_vm_address_t;
typedef uint64_t mach_vm_size_t;
typedef uint64_t mach_vm_offset_t;
#endif
