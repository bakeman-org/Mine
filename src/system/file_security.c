/* SPDX-License-Identifier: MIT */
#include <mine/file_acl.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
extern int mine_host_file_security_read(const char *,struct mine_file_security *,void *,size_t,unsigned);
extern int mine_host_file_security_write(const char *,const struct mine_file_security *,const void *,unsigned);
int mine_file_security_read(const char *path,struct mine_file_security *s,void *acl,size_t cap) {
    return mine_host_file_security_read(path,s,acl,cap,1);
}
int mine_file_security_write(const char *path,const struct mine_file_security *s,const void *acl) {
    return mine_host_file_security_write(path,s,acl,1);
}
struct _acl { uint32_t magic,size; unsigned char bytes[]; };
enum { ACL_MAGIC=0x4d41434c };
acl_t mine_acl_from_bytes(const void *bytes,size_t size) {
    if(size>MINE_SEC_ACL_MAX || (size&&!bytes)){errno=EINVAL;return NULL;}
    acl_t value=malloc(sizeof(*value)+size);
    if(value){value->magic=ACL_MAGIC;value->size=(uint32_t)size;if(size)memcpy(value->bytes,bytes,size);}
    return value;
}
int mine_acl_bytes(acl_t acl,const void **bytes,size_t *size) {
    if((uintptr_t)acl<=1 || acl->magic!=ACL_MAGIC || acl->size>MINE_SEC_ACL_MAX || !bytes || !size){errno=EINVAL;return -1;}
    *bytes=acl->bytes;*size=acl->size;return 0;
}
acl_t acl_init(int count) {
    if(count<0){errno=EINVAL;return NULL;}
    return mine_acl_from_bytes(NULL,0);
}
acl_t acl_dup(acl_t acl) {
    const void *bytes;size_t size;
    return mine_acl_bytes(acl,&bytes,&size)==0?mine_acl_from_bytes(bytes,size):NULL;
}
int acl_free(void *acl) {if((uintptr_t)acl>1)free(acl);return 0;}
static acl_t readACL(const char *path,acl_type_t type,unsigned nofollow) {
    if(type!=ACL_TYPE_EXTENDED && type!=ACL_TYPE_ACCESS){errno=EINVAL;return NULL;}
    struct mine_file_security info;
    unsigned char *buffer=malloc(MINE_SEC_ACL_MAX);
    if(!buffer)return NULL;
    acl_t result=NULL;
    if(!mine_host_file_security_read(path,&info,buffer,MINE_SEC_ACL_MAX,nofollow)){
        if(info.fields&MINE_SEC_ACL)result=mine_acl_from_bytes(buffer,info.acl_size);
        else errno=ENOTSUP;
    }
    free(buffer);return result;
}
static int writeACL(const char *path,acl_type_t type,acl_t acl,unsigned nofollow) {
    if(type!=ACL_TYPE_EXTENDED && type!=ACL_TYPE_ACCESS){errno=EINVAL;return -1;}
    const void *bytes;size_t size;
    if(mine_acl_bytes(acl,&bytes,&size))return -1;
    struct mine_file_security info={.fields=MINE_SEC_ACL,.acl_size=(uint32_t)size};
    return mine_host_file_security_write(path,&info,bytes,nofollow);
}
acl_t acl_get_file(const char *path,acl_type_t type){return readACL(path,type,0);}
acl_t acl_get_link_np(const char *path,acl_type_t type){return readACL(path,type,1);}
int acl_set_file(const char *path,acl_type_t type,acl_t acl){return writeACL(path,type,acl,0);}
int acl_set_link_np(const char *path,acl_type_t type,acl_t acl){return writeACL(path,type,acl,1);}
/* Entry-level editing needs a parsed ACL model we do not expose; report
 * unsupported instead of pretending the mutation succeeded. */
int acl_set_fd(int fd,acl_t acl){(void)fd;(void)acl;errno=ENOTSUP;return -1;}
int acl_add_flag_np(acl_flagset_t set,unsigned int flag){(void)set;(void)flag;errno=ENOTSUP;return -1;}
int acl_add_perm(acl_permset_t set,unsigned int perm){(void)set;(void)perm;errno=ENOTSUP;return -1;}
int acl_clear_flags_np(acl_flagset_t set){(void)set;errno=ENOTSUP;return -1;}
int acl_clear_perms(acl_permset_t set){(void)set;errno=ENOTSUP;return -1;}
int acl_create_entry(acl_t *acl,acl_entry_t *entry){(void)acl;(void)entry;errno=ENOTSUP;return -1;}
int acl_get_flag_np(acl_flagset_t set,unsigned int flag){(void)set;(void)flag;return 0;}
int acl_get_flagset_np(void *object,acl_flagset_t *set){(void)object;(void)set;errno=ENOTSUP;return -1;}
int acl_get_perm_np(acl_permset_t set,unsigned int perm){(void)set;(void)perm;return 0;}
int acl_get_permset(acl_entry_t entry,acl_permset_t *set){(void)entry;(void)set;errno=ENOTSUP;return -1;}
void *acl_get_qualifier(acl_entry_t entry){(void)entry;errno=ENOTSUP;return NULL;}
int acl_get_tag_type(acl_entry_t entry,unsigned int *tag){(void)entry;(void)tag;errno=ENOTSUP;return -1;}
int acl_set_qualifier(acl_entry_t entry,const void *qualifier){(void)entry;(void)qualifier;errno=ENOTSUP;return -1;}
int acl_set_tag_type(acl_entry_t entry,unsigned int tag){(void)entry;(void)tag;errno=ENOTSUP;return -1;}
/* Darwin membership API: only used to render owner names/ACLs. */
int mbr_uid_to_uuid(unsigned int id,unsigned char *uuid){(void)id;(void)uuid;errno=ENOENT;return -1;}
int mbr_gid_to_uuid(unsigned int id,unsigned char *uuid){(void)id;(void)uuid;errno=ENOENT;return -1;}
int mbr_uuid_to_id(const unsigned char *uuid,unsigned int *id,int *id_type){
    (void)uuid;(void)id;(void)id_type;errno=ENOENT;return -1;
}
