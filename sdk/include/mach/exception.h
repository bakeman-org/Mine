/* SPDX-License-Identifier: MIT -- Darwin exception delivery ABI. */
#pragma once
#include <mach/exception_types.h>
#include <mach/mach.h>
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t exception_raise(mach_port_t, mach_port_t, mach_port_t, exception_type_t,
                              exception_data_t, mach_msg_type_number_t);
boolean_t exc_server(mach_msg_header_t *, mach_msg_header_t *);
#ifdef __cplusplus
}
#endif
