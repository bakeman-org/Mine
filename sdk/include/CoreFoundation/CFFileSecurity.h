/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFUUID.h>
#include <sys/types.h>
#include <sys/acl.h>
typedef struct __CFFileSecurity *CFFileSecurityRef;
typedef CFOptionFlags CFFileSecurityClearOptions;
enum { kCFFileSecurityClearOwner=1, kCFFileSecurityClearGroup=2, kCFFileSecurityClearMode=4,
       kCFFileSecurityClearOwnerUUID=8, kCFFileSecurityClearGroupUUID=16, kCFFileSecurityClearAccessControlList=32 };
#define kCFFileSecurityRemoveACL ((acl_t)1)
#ifdef __cplusplus
extern "C" {
#endif
CFTypeID CFFileSecurityGetTypeID(void);
CFFileSecurityRef CFFileSecurityCreate(CFAllocatorRef);
CFFileSecurityRef CFFileSecurityCreateCopy(CFAllocatorRef,CFFileSecurityRef);
Boolean CFFileSecurityGetOwner(CFFileSecurityRef,uid_t *);
Boolean CFFileSecurityGetGroup(CFFileSecurityRef,gid_t *);
Boolean CFFileSecurityGetMode(CFFileSecurityRef,mode_t *);
Boolean CFFileSecuritySetOwner(CFFileSecurityRef,uid_t);
Boolean CFFileSecuritySetGroup(CFFileSecurityRef,gid_t);
Boolean CFFileSecuritySetMode(CFFileSecurityRef,mode_t);
Boolean CFFileSecurityCopyOwnerUUID(CFFileSecurityRef,CFUUIDRef *);
Boolean CFFileSecurityCopyGroupUUID(CFFileSecurityRef,CFUUIDRef *);
Boolean CFFileSecuritySetOwnerUUID(CFFileSecurityRef,CFUUIDRef);
Boolean CFFileSecuritySetGroupUUID(CFFileSecurityRef,CFUUIDRef);
Boolean CFFileSecurityCopyAccessControlList(CFFileSecurityRef,acl_t *);
Boolean CFFileSecuritySetAccessControlList(CFFileSecurityRef,acl_t);
Boolean CFFileSecurityClearProperties(CFFileSecurityRef,CFFileSecurityClearOptions);
#ifdef __cplusplus
}
#endif
