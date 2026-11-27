/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreLocation/CLPlacemark.h>
#ifdef __OBJC__
@class NSArray, NSDictionary, NSError, NSLocale;
typedef void (^CLGeocodeCompletionHandler)(NSArray<CLPlacemark *> *placemarks, NSError *error);

@interface CLGeocoder : NSObject
@property(readonly, nonatomic, getter=isGeocoding) BOOL geocoding;
- (void)reverseGeocodeLocation:(CLLocation *)location
            completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)reverseGeocodeLocation:(CLLocation *)location preferredLocale:(NSLocale *)locale
            completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)address
           completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region
           completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region
             preferredLocale:(NSLocale *)locale completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)geocodeAddressDictionary:(NSDictionary *)addressDictionary
               completionHandler:(CLGeocodeCompletionHandler)completionHandler;
- (void)cancelGeocode;
@end
#endif
