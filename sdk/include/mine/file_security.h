/* SPDX-License-Identifier: MIT -- ownership, mode, and the kernel POSIX access ACL. */
#pragma once
#include <stddef.h>
#include <stdint.h>
enum { MINE_SEC_OWNER=1, MINE_SEC_GROUP=2, MINE_SEC_MODE=4, MINE_SEC_ACL=32,
       MINE_SEC_ACL_MAX=65536 };
struct mine_file_security { uint32_t fields,owner,group,mode,acl_size; };
#ifdef __cplusplus
extern "C" {
#endif
int mine_file_security_read(const char *,struct mine_file_security *,void *,size_t);
int mine_file_security_write(const char *,const struct mine_file_security *,const void *);
#ifdef __cplusplus
}
#endif
