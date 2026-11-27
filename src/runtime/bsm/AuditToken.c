/* SPDX-License-Identifier: MIT -- independently authored token field extraction. */
#include <bsm/libbsm.h>
pid_t audit_token_to_pid(audit_token_t token) { return (pid_t)token.val[5]; }
