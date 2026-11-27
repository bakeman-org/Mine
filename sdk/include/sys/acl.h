/* SPDX-License-Identifier: MIT -- opaque file ACL handles. */
#pragma once
typedef struct _acl *acl_t;
typedef enum { ACL_TYPE_ACCESS=0, ACL_TYPE_EXTENDED=0x100 } acl_type_t;
#ifdef __cplusplus
extern "C" {
#endif
acl_t acl_init(int);
acl_t acl_dup(acl_t);
int acl_free(void *);
acl_t acl_get_file(const char *,acl_type_t);
acl_t acl_get_link_np(const char *,acl_type_t);
int acl_set_file(const char *,acl_type_t,acl_t);
int acl_set_link_np(const char *,acl_type_t,acl_t);
#ifdef __cplusplus
}
#endif
