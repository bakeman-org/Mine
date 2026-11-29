/* SPDX-License-Identifier: MIT -- public port ABI subset. */
#pragma once
#import <Foundation/NSObjCRuntime.h>

@interface NSPort : NSObject
+ (instancetype)port;
@end

@interface NSMachPort : NSPort
@end
