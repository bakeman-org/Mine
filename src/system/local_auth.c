/* SPDX-License-Identifier: MIT */
#include <mine/local_auth.h>
extern uint32_t mine_host_auth_context(void);
extern void mine_host_auth_invalidate(uint32_t);
extern int mine_host_auth_check(uint32_t,int);
extern int mine_host_auth_evaluate(uint32_t,int,const char *);
uint32_t mine_auth_context(void) { return mine_host_auth_context(); }
void mine_auth_invalidate(uint32_t id) { mine_host_auth_invalidate(id); }
int mine_auth_check(uint32_t id,int policy) { return mine_host_auth_check(id,policy); }
int mine_auth_evaluate(uint32_t id,int policy,const char *reason) { return mine_host_auth_evaluate(id,policy,reason); }
