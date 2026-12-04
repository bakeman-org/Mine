/* SPDX-License-Identifier: MIT -- opaque file ACL handles. */
#pragma once
typedef struct _acl *acl_t;
typedef struct _acl_entry *acl_entry_t;
typedef void *acl_permset_t;
typedef void *acl_flagset_t;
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
int acl_set_fd(int,acl_t);
int acl_add_flag_np(acl_flagset_t,unsigned int);
int acl_add_perm(acl_permset_t,unsigned int);
int acl_clear_flags_np(acl_flagset_t);
int acl_clear_perms(acl_permset_t);
int acl_create_entry(acl_t *,acl_entry_t *);
int acl_get_flag_np(acl_flagset_t,unsigned int);
int acl_get_flagset_np(void *,acl_flagset_t *);
int acl_get_perm_np(acl_permset_t,unsigned int);
int acl_get_permset(acl_entry_t,acl_permset_t *);
void *acl_get_qualifier(acl_entry_t);
int acl_get_tag_type(acl_entry_t,unsigned int *);
int acl_set_qualifier(acl_entry_t,const void *);
int acl_set_tag_type(acl_entry_t,unsigned int);
#ifdef __cplusplus
}
#endif
