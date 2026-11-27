/* SPDX-License-Identifier: MIT */
#pragma once
#include <objc/objc.h>

typedef double CLLocationDegrees;
typedef double CLLocationDistance;
typedef double CLLocationAccuracy;
typedef double CLLocationSpeed;
typedef double CLLocationDirection;
typedef double CLLocationSpeedAccuracy;
typedef double CLLocationDirectionAccuracy;
typedef struct CLLocationCoordinate2D {
    CLLocationDegrees latitude, longitude;
} CLLocationCoordinate2D;

#ifdef __cplusplus
extern "C" {
#endif
extern const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid;
extern const CLLocationAccuracy kCLLocationAccuracyBestForNavigation, kCLLocationAccuracyBest;
extern const CLLocationAccuracy kCLLocationAccuracyNearestTenMeters, kCLLocationAccuracyHundredMeters;
extern const CLLocationAccuracy kCLLocationAccuracyKilometer, kCLLocationAccuracyThreeKilometers;
extern const CLLocationDistance kCLDistanceFilterNone;
CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude, CLLocationDegrees longitude);
BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D coordinate);
#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
#import <Foundation/NSDate.h>
#import <Foundation/NSCoder.h>

@interface CLLocation : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                        timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                           course:(CLLocationDirection)course speed:(CLLocationSpeed)speed timestamp:(NSDate *)timestamp;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                           course:(CLLocationDirection)course courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                            speed:(CLLocationSpeed)speed speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy timestamp:(NSDate *)timestamp;
@property(readonly) CLLocationCoordinate2D coordinate;
@property(readonly) CLLocationDistance altitude;
@property(readonly) CLLocationAccuracy horizontalAccuracy, verticalAccuracy;
@property(readonly) CLLocationDirection course;
@property(readonly) CLLocationSpeed speed;
@property(readonly) CLLocationDirectionAccuracy courseAccuracy;
@property(readonly) CLLocationSpeedAccuracy speedAccuracy;
@property(readonly, copy) NSDate *timestamp;
- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location;
@end
#endif
