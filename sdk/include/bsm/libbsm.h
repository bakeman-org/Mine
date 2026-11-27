/* SPDX-License-Identifier: MIT -- independently authored public token extraction ABI. */
#ifndef MINE_BSM_LIBBSM_H
#define MINE_BSM_LIBBSM_H
#include <mach/message.h>
#include <sys/types.h>
#ifdef __cplusplus
extern "C" {
#endif
pid_t audit_token_to_pid(audit_token_t);
#ifdef __cplusplus
}
#endif
#endif
