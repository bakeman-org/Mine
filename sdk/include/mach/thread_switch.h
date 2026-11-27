/* SPDX-License-Identifier: MIT */
#pragma once
#include "kern_return.h"
#include "message.h"
#define SWITCH_OPTION_NONE 0
#define SWITCH_OPTION_DEPRESS 1
#define SWITCH_OPTION_WAIT 2
#ifdef __cplusplus
extern "C" {
#endif
kern_return_t thread_switch(mach_port_t thread_hint, int option, mach_msg_timeout_t milliseconds);
#ifdef __cplusplus
}
#endif
