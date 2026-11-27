/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreLocation/CLRegion.h>
#ifdef __OBJC__
@interface CLCircularRegion : CLRegion
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center
                        radius:(CLLocationDistance)radius identifier:(NSString *)identifier;
- (BOOL)containsCoordinate:(CLLocationCoordinate2D)coordinate;
@property(readonly) CLLocationCoordinate2D center;
@property(readonly) CLLocationDistance radius;
@end
#endif
