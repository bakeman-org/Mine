/* SPDX-License-Identifier: MIT -- keyed archives use bplist UID references. */
#pragma once
#import <Foundation/NSNumber.h>
@interface MinePlistUID : NSObject
+ (instancetype)uid:(uint64_t)value;
@property(readonly) uint64_t value;
@end
