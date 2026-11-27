/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
@interface NSUUID : NSObject <NSCopying>
+ (instancetype)UUID;
- (instancetype)initWithUUIDString:(NSString *)string;
- (instancetype)initWithUUIDBytes:(const unsigned char *)bytes;
- (void)getUUIDBytes:(unsigned char *)bytes;
@property(readonly, copy) NSString *UUIDString;
- (NSComparisonResult)compare:(NSUUID *)other;
@end
