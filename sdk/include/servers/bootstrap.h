/* SPDX-License-Identifier: MIT -- Darwin bootstrap service lookup ABI. */
#pragma once
#include "../mach/mach.h"
#define BOOTSTRAP_SUCCESS 0
#define BOOTSTRAP_NOT_PRIVILEGED 1100
#define BOOTSTRAP_MAX_NAME_LEN 128
#define BOOTSTRAP_NAME_IN_USE 1101
#define BOOTSTRAP_SERVICE_ACTIVE 1103
#define BOOTSTRAP_NO_MEMORY 1105
#define BOOTSTRAP_UNKNOWN_SERVICE 1102
#define BOOTSTRAP_INVALID_ARGUMENT 1104
#ifdef __cplusplus
extern "C" {
#endif
const char *bootstrap_strerror(kern_return_t);
kern_return_t bootstrap_check_in(mach_port_t, const char *, mach_port_t *);
kern_return_t bootstrap_look_up(mach_port_t, const char *, mach_port_t *);
kern_return_t bootstrap_register(mach_port_t, const char *, mach_port_t);
#ifdef __cplusplus
}
#endif
