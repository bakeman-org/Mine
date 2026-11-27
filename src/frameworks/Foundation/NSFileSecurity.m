/* SPDX-License-Identifier: MIT -- toll-free Foundation storage for CFFileSecurity. */
#import <Foundation/Foundation.h>
#import "FileSecurityPrivate.h"
#include <errno.h>
#include <stdlib.h>
#include <string.h>
enum { OwnerUUID=8, GroupUUID=16 };
static const uint8_t ownerPrefix[]={0xff,0xff,0xee,0xee,0xdd,0xdd,0xcc,0xcc,0xbb,0xbb,0xaa,0xaa};
static const uint8_t groupPrefix[]={0xaa,0xaa,0xbb,0xbb,0xcc,0xcc,0xdd,0xdd,0xee,0xee,0xff,0xff};
static NSUUID *accountUUID(uint32_t number,BOOL group) {
    uint8_t bytes[16];memcpy(bytes,group?groupPrefix:ownerPrefix,12);
    for(unsigned n=0;n<4;n++)bytes[15-n]=(uint8_t)(number>>(8*n));
    return [[[NSUUID alloc]initWithUUIDBytes:bytes]autorelease];
}
static BOOL accountNumber(NSUUID *uuid,BOOL group,uint32_t *number) {
    uint8_t bytes[16];[uuid getUUIDBytes:bytes];
    if(memcmp(bytes,group?groupPrefix:ownerPrefix,12))return NO;
    *number=(uint32_t)bytes[12]<<24|(uint32_t)bytes[13]<<16|(uint32_t)bytes[14]<<8|bytes[15];
    return *number!=UINT32_MAX;
}
@implementation NSFileSecurity {
    struct mine_file_security _security;
    NSUUID *_ownerUUID,*_groupUUID;
    NSData *_acl;
}
+ (BOOL)supportsSecureCoding {return YES;}
+ (instancetype)mineSecurityAtPath:(const char *)path {
    struct mine_file_security info={0};
    if(mine_file_security_read(path,&info,NULL,0)<0)return nil;
    NSMutableData *bytes=nil;
    // The second read obtains all properties again; a concurrently growing ACL is retried.
    while(info.acl_size){
        bytes=[NSMutableData dataWithLength:info.acl_size];
        if(mine_file_security_read(path,&info,bytes.mutableBytes,bytes.length)==0)break;
        if(errno!=ERANGE || mine_file_security_read(path,&info,NULL,0)<0)return nil;
    }
    NSFileSecurity *value=[[[self alloc]init]autorelease];
    value->_security=info;
    value->_ownerUUID=[accountUUID(info.owner,NO) retain];
    value->_groupUUID=[accountUUID(info.group,YES) retain];
    if(info.acl_size)value->_acl=[[NSData alloc]initWithBytes:bytes.bytes length:info.acl_size];
    return value;
}
- (BOOL)mineApplyAtPath:(const char *)path {
    struct mine_file_security write=_security;
    NSUUID *ids[]={_ownerUUID,_groupUUID};
    for(unsigned i=0;i<2;i++)if(ids[i]){
        uint32_t idNumber=0,bit=i?MINE_SEC_GROUP:MINE_SEC_OWNER;
        uint32_t *number=i?&write.group:&write.owner;
        if(!accountNumber(ids[i],i!=0,&idNumber)){errno=ENOTSUP;return NO;}
        if((write.fields&bit)&&*number!=idNumber){errno=EINVAL;return NO;}
        write.fields|=bit;*number=idNumber;
    }
    return mine_file_security_write(path,&write,_acl.bytes)==0;
}
- (BOOL)mineReadNumber:(unsigned)field value:(uint32_t *)value {
    if(!(_security.fields&field)||!value)return NO;
    *value=field==MINE_SEC_OWNER?_security.owner:field==MINE_SEC_GROUP?_security.group:_security.mode;
    return YES;
}
- (BOOL)mineSetNumber:(unsigned)field value:(uint32_t)value {
    if(field==MINE_SEC_MODE){if(value>07777)return NO;_security.mode=value;}
    else{
        if(value==UINT32_MAX)return NO;
        BOOL group=field==MINE_SEC_GROUP;
        uint32_t *number=group?&_security.group:&_security.owner;NSUUID **slot=group?&_groupUUID:&_ownerUUID;
        uint32_t current;
        if(*slot && accountNumber(*slot,group,&current) && current==*number){
            [*slot release];*slot=[accountUUID(value,group)retain];
        }
        *number=value;
    }
    _security.fields|=field;return YES;
}
- (NSUUID *)mineCopyUUID:(BOOL)group {return [(group?_groupUUID:_ownerUUID) retain];}
- (void)mineSetUUID:(NSUUID *)uuid group:(BOOL)group {
    NSUUID **slot=group?&_groupUUID:&_ownerUUID;
    [uuid retain];[*slot release];*slot=uuid;
}
- (BOOL)mineCopyACL:(acl_t *)out {
    if(!out || !(_security.fields&MINE_SEC_ACL))return NO;
    *out=_acl?mine_acl_from_bytes(_acl.bytes,_acl.length):(acl_t)1;
    return *out!=NULL;
}
- (BOOL)mineSetACL:(acl_t)value {
    NSData *replacement=nil;
    if((uintptr_t)value>1){
        const void *bytes;size_t size;
        if(mine_acl_bytes(value,&bytes,&size)<0)return NO;
        replacement=[[NSData alloc]initWithBytes:bytes length:size];
        if(!replacement)return NO;
    }
    [_acl release];_acl=replacement;
    _security.acl_size=(uint32_t)_acl.length;
    if(value)_security.fields|=MINE_SEC_ACL;else _security.fields&=~MINE_SEC_ACL;
    return YES;
}
- (void)mineClear:(unsigned)fields {
    _security.fields&=~fields;
    if(fields&OwnerUUID)[self mineSetUUID:nil group:NO];
    if(fields&GroupUUID)[self mineSetUUID:nil group:YES];
    if(fields&MINE_SEC_ACL)[self mineSetACL:NULL];
}
- (id)copyWithZone:(NSZone *)zone {
    NSFileSecurity *copy=[[[self class]allocWithZone:zone]init];
    copy->_security=_security;copy->_ownerUUID=[_ownerUUID retain];copy->_groupUUID=[_groupUUID retain];
    copy->_acl=[_acl copy];return copy;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInt32:_security.fields forKey:@"fields"];
    [coder encodeInt64:_security.owner forKey:@"uid"];[coder encodeInt64:_security.group forKey:@"gid"];
    [coder encodeInt32:_security.mode forKey:@"mode"];
    if(_ownerUUID)[coder encodeObject:_ownerUUID.UUIDString forKey:@"ownerUUID"];
    if(_groupUUID)[coder encodeObject:_groupUUID.UUIDString forKey:@"groupUUID"];
    if(_acl)[coder encodeObject:_acl forKey:@"acl"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!(self=[super init]))return nil;
    _security.fields=[coder decodeInt32ForKey:@"fields"];
    int64_t owner=[coder decodeInt64ForKey:@"uid"],group=[coder decodeInt64ForKey:@"gid"];
    _security.mode=[coder decodeInt32ForKey:@"mode"];
    NSString *ownerUUID=[coder decodeObjectOfClass:NSString.class forKey:@"ownerUUID"];
    NSString *groupUUID=[coder decodeObjectOfClass:NSString.class forKey:@"groupUUID"];
    NSData *acl=[coder decodeObjectOfClass:NSData.class forKey:@"acl"];
    if((_security.fields&~(MINE_SEC_OWNER|MINE_SEC_GROUP|MINE_SEC_MODE|MINE_SEC_ACL)) ||
       owner<0 || group<0 || owner>=UINT32_MAX || group>=UINT32_MAX || _security.mode>07777 ||
       acl.length>MINE_SEC_ACL_MAX || (acl&&!(_security.fields&MINE_SEC_ACL))){[self release];return nil;}
    _security.owner=(uint32_t)owner;_security.group=(uint32_t)group;
    if(ownerUUID)_ownerUUID=[[NSUUID alloc]initWithUUIDString:ownerUUID];
    if(groupUUID)_groupUUID=[[NSUUID alloc]initWithUUIDString:groupUUID];
    if((ownerUUID&&!_ownerUUID)||(groupUUID&&!_groupUUID)){[self release];return nil;}
    _acl=[acl copy];_security.acl_size=(uint32_t)_acl.length;
    return self;
}
- (void)dealloc {[_acl release];[_ownerUUID release];[_groupUUID release];[super dealloc];}
@end
