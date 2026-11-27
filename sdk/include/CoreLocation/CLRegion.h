/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreLocation/CLLocation.h>
#ifdef __OBJC__
@interface CLRegion : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *identifier;
@property(nonatomic) BOOL notifyOnEntry, notifyOnExit;
@end
#endif
