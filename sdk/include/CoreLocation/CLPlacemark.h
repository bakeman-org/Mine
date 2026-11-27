/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreLocation/CLRegion.h>
#ifdef __OBJC__
@class NSArray, NSDictionary, NSTimeZone;
@interface CLPlacemark : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithPlacemark:(CLPlacemark *)placemark;
@property(readonly, copy) CLLocation *location;
@property(readonly, copy) CLRegion *region;
@property(readonly, copy) NSTimeZone *timeZone;
@property(readonly, copy) NSDictionary *addressDictionary;
@property(readonly, copy) NSString *name, *thoroughfare, *subThoroughfare;
@property(readonly, copy) NSString *locality, *subLocality, *administrativeArea, *subAdministrativeArea;
@property(readonly, copy) NSString *postalCode, *ISOcountryCode, *country, *inlandWater, *ocean;
@property(readonly, copy) NSArray<NSString *> *areasOfInterest;
@end
#endif
