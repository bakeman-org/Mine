/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreLocation/CLLocation.h>
#include <stdint.h>

typedef int32_t CLAuthorizationStatus;
enum {
    kCLAuthorizationStatusNotDetermined = 0,
    kCLAuthorizationStatusRestricted = 1,
    kCLAuthorizationStatusDenied = 2,
    kCLAuthorizationStatusAuthorizedAlways = 3,
    kCLAuthorizationStatusAuthorized = kCLAuthorizationStatusAuthorizedAlways,
    kCLAuthorizationStatusAuthorizedWhenInUse = 4,
};
typedef long CLError;
enum {
    kCLErrorLocationUnknown = 0, kCLErrorDenied = 1, kCLErrorNetwork = 2,
    kCLErrorGeocodeFoundNoResult = 8, kCLErrorGeocodeFoundPartialResult = 9,
    kCLErrorGeocodeCanceled = 10
};

#ifdef __OBJC__
#import <Foundation/NSArray.h>
#import <Foundation/NSError.h>

FOUNDATION_EXPORT NSString *const kCLErrorDomain;
@class CLLocationManager;

@protocol CLLocationManagerDelegate <NSObject>
@optional
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager;
- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status;
- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error;
- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations;
@end

@interface CLLocationManager : NSObject
@property(nonatomic, weak) id<CLLocationManagerDelegate> delegate;
@property(nonatomic) CLLocationAccuracy desiredAccuracy;
@property(nonatomic) CLLocationDistance distanceFilter;
@property(readonly) CLAuthorizationStatus authorizationStatus;
@property(readonly) CLLocation *location;
+ (BOOL)locationServicesEnabled;
+ (CLAuthorizationStatus)authorizationStatus;
- (void)requestWhenInUseAuthorization;
- (void)requestAlwaysAuthorization;
- (void)requestLocation;
- (void)startUpdatingLocation;
- (void)stopUpdatingLocation;
@end
#endif
