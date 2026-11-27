/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/NSObject.h>

OBJC_ARC_UNAVAILABLE
@interface NSAutoreleasePool : NSObject
+ (void)addObject:(id)object;
- (void)addObject:(id)object;
- (void)drain;
+ (void)showPools;
@end
