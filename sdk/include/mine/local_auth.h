/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
enum { MINE_AUTH_FAILED=-1, MINE_AUTH_USER_CANCEL=-2, MINE_AUTH_SYSTEM_CANCEL=-4,
       MINE_AUTH_NO_OWNER=-5, MINE_AUTH_NO_BIOMETRY=-6, MINE_AUTH_NOT_ENROLLED=-7,
       MINE_AUTH_APP_CANCEL=-9, MINE_AUTH_INVALID=-10, MINE_AUTH_NO_UI=-1004 };
uint32_t mine_auth_context(void);
void mine_auth_invalidate(uint32_t);
int mine_auth_check(uint32_t, int);
int mine_auth_evaluate(uint32_t, int, const char *);
#ifdef __cplusplus
}
#endif
