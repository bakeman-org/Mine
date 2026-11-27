/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_MIG_H
#define MINE_MACH_MIG_H

#include <mach/port.h>

#ifdef __cplusplus
extern "C" {
#endif
mach_port_t mig_get_reply_port(void);
void mig_dealloc_reply_port(mach_port_t);
void mig_put_reply_port(mach_port_t);
#ifdef __cplusplus
}
#endif

#endif
