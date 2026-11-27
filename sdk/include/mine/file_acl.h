/* SPDX-License-Identifier: MIT -- guest-owned, opaque access ACL snapshot. */
#pragma once
#include <mine/file_security.h>
#include <sys/acl.h>
#ifdef __cplusplus
extern "C" {
#endif
acl_t mine_acl_from_bytes(const void *,size_t);
int mine_acl_bytes(acl_t,const void **,size_t *);
#ifdef __cplusplus
}
#endif
