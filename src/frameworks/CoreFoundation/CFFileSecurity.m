/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CFFileSecurity.h>
#import "../Foundation/FileSecurityPrivate.h"
#import "CFPrivate.h"
CFStringRef const kCFURLFileSecurityKey=(CFStringRef)@"NSURLFileSecurityKey";
static NSFileSecurity *security(CFFileSecurityRef ref) {
    return [(id)ref isKindOfClass:NSFileSecurity.class]?(id)ref:nil;
}
CFTypeID CFFileSecurityGetTypeID(void){return (CFTypeID)NSFileSecurity.class;}
CFFileSecurityRef CFFileSecurityCreate(CFAllocatorRef allocator){
    return mineCFSystemAllocator(allocator)?(CFFileSecurityRef)[NSFileSecurity new]:NULL;
}
CFFileSecurityRef CFFileSecurityCreateCopy(CFAllocatorRef allocator,CFFileSecurityRef ref){
    return mineCFSystemAllocator(allocator)?(CFFileSecurityRef)[security(ref) copy]:NULL;
}
Boolean CFFileSecurityGetOwner(CFFileSecurityRef ref,uid_t *out){return [security(ref)mineReadNumber:MINE_SEC_OWNER value:out];}
Boolean CFFileSecurityGetGroup(CFFileSecurityRef ref,gid_t *out){return [security(ref)mineReadNumber:MINE_SEC_GROUP value:out];}
Boolean CFFileSecurityGetMode(CFFileSecurityRef ref,mode_t *out){
    uint32_t value;if(!out || ![security(ref)mineReadNumber:MINE_SEC_MODE value:&value])return false;
    *out=(mode_t)value;return true;
}
Boolean CFFileSecuritySetOwner(CFFileSecurityRef ref,uid_t uid){return [security(ref)mineSetNumber:MINE_SEC_OWNER value:uid];}
Boolean CFFileSecuritySetGroup(CFFileSecurityRef ref,gid_t gid){return [security(ref)mineSetNumber:MINE_SEC_GROUP value:gid];}
Boolean CFFileSecuritySetMode(CFFileSecurityRef ref,mode_t mode){return [security(ref)mineSetNumber:MINE_SEC_MODE value:mode];}
static Boolean copyUUID(CFFileSecurityRef ref,CFUUIDRef *out,BOOL group){
    if(!out)return false;*out=(CFUUIDRef)[security(ref) mineCopyUUID:group];return *out!=NULL;
}
static Boolean setUUID(CFFileSecurityRef ref,CFUUIDRef uuid,BOOL group){
    NSFileSecurity *file=security(ref);if(!file || (uuid&&![(id)uuid isKindOfClass:NSUUID.class]))return false;
    [file mineSetUUID:(NSUUID *)uuid group:group];return true;
}
Boolean CFFileSecurityCopyOwnerUUID(CFFileSecurityRef ref,CFUUIDRef *out){return copyUUID(ref,out,NO);}
Boolean CFFileSecurityCopyGroupUUID(CFFileSecurityRef ref,CFUUIDRef *out){return copyUUID(ref,out,YES);}
Boolean CFFileSecuritySetOwnerUUID(CFFileSecurityRef ref,CFUUIDRef uuid){return setUUID(ref,uuid,NO);}
Boolean CFFileSecuritySetGroupUUID(CFFileSecurityRef ref,CFUUIDRef uuid){return setUUID(ref,uuid,YES);}
Boolean CFFileSecurityCopyAccessControlList(CFFileSecurityRef ref,acl_t *out){return [security(ref)mineCopyACL:out];}
Boolean CFFileSecuritySetAccessControlList(CFFileSecurityRef ref,acl_t acl){return [security(ref)mineSetACL:acl];}
Boolean CFFileSecurityClearProperties(CFFileSecurityRef ref,CFFileSecurityClearOptions fields){
    NSFileSecurity *file=security(ref);if(!file||(fields&~63UL))return false;
    [file mineClear:(unsigned)fields];return true;
}
