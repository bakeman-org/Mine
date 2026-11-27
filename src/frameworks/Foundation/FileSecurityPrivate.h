/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileSecurity.h>
#import <Foundation/NSUUID.h>
#include <mine/file_acl.h>
@interface NSFileSecurity (MineFileSecurity)
+ (instancetype)mineSecurityAtPath:(const char *)path;
- (BOOL)mineApplyAtPath:(const char *)path;
- (BOOL)mineReadNumber:(unsigned)field value:(uint32_t *)value;
- (BOOL)mineSetNumber:(unsigned)field value:(uint32_t)value;
- (NSUUID *)mineCopyUUID:(BOOL)group;
- (void)mineSetUUID:(NSUUID *)uuid group:(BOOL)group;
- (BOOL)mineCopyACL:(acl_t *)acl;
- (BOOL)mineSetACL:(acl_t)acl;
- (void)mineClear:(unsigned)fields;
@end
