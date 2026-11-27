/* SPDX-License-Identifier: MIT */
#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>
#include <Block.h>
#include <math.h>
#include <stdlib.h>

extern CLPlacemark *mineCLPlacemarkFromGeocoderResult(id result);

static NSError *geocodeError(CLError code, NSString *description) {
    return [NSError errorWithDomain:kCLErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: description}];
}

static void deliver(CLGeocodeCompletionHandler handler, NSArray *placemarks, NSError *error) {
    [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{ handler(placemarks, error); }];
}

static NSURL *geocodingURL(NSString *action, NSArray<NSURLQueryItem *> *arguments, NSLocale *locale) {
    const char *configured = getenv("MINE_GEOCODER_URL");
    if (!configured || !*configured) return nil;
    NSURLComponents *endpoint = [NSURLComponents componentsWithString:[NSString stringWithUTF8String:configured]];
    NSString *host = endpoint.host.lowercaseString;
    BOOL secure = [endpoint.scheme.lowercaseString isEqual:@"https"];
    BOOL loopback = [host isEqual:@"127.0.0.1"] || [host isEqual:@"::1"] || [host isEqual:@"[::1]"];
    if (!host.length || endpoint.user || endpoint.password || endpoint.query || endpoint.fragment ||
        (!secure && !(loopback && [endpoint.scheme.lowercaseString isEqual:@"http"]))) return nil;
    NSString *prefix = endpoint.path ?: @"";
    endpoint.path = [NSString stringWithFormat:@"%@%@%@", prefix, [prefix hasSuffix:@"/"] ? @"" : @"/", action];
    NSMutableArray *items = [arguments mutableCopy];
    [items addObject:[NSURLQueryItem queryItemWithName:@"format" value:@"jsonv2"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"addressdetails" value:@"1"]];
    NSString *language = [(locale ?: NSLocale.currentLocale).localeIdentifier
                           stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    if (language.length)
        [items addObject:[NSURLQueryItem queryItemWithName:@"accept-language" value:language]];
    endpoint.queryItems = items;
    [items release];
    return endpoint.URL;
}

static NSString *searchBox(CLRegion *region) {
    if (![region isKindOfClass:CLCircularRegion.class]) return nil;
    CLCircularRegion *circle = (CLCircularRegion *)region;
    CLLocationCoordinate2D center = circle.center;
    const double radians = 0.017453292519943295769;
    const double earthRadius = 6371008.8;
    double angularRadius = circle.radius / earthRadius;
    double latitudeDelta = angularRadius / radians;
    if (!(latitudeDelta > 0 && latitudeDelta < 90 - fabs(center.latitude))) return nil;
    double longitudeDelta = asin(sin(angularRadius) / cos(center.latitude * radians)) / radians;
    if (!(longitudeDelta < 180 - fabs(center.longitude))) return nil;
    return [NSString stringWithFormat:@"%.8f,%.8f,%.8f,%.8f",
                                      center.longitude - longitudeDelta, center.latitude + latitudeDelta,
                                      center.longitude + longitudeDelta, center.latitude - latitudeDelta];
}

static NSArray *parseGeocodingResults(NSData *data, NSURLResponse *response, NSError **error) {
    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
    if (status == 404) {
        *error = geocodeError(kCLErrorGeocodeFoundNoResult, @"No matching place was found.");
        return nil;
    }
    if (status < 200 || status >= 300 || !data.length) {
        *error = geocodeError(kCLErrorNetwork, @"The geocoding provider did not return a successful response.");
        return nil;
    }
    id decoded = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![decoded isKindOfClass:NSArray.class] && ![decoded isKindOfClass:NSDictionary.class]) {
        *error = geocodeError(kCLErrorNetwork, @"The geocoding provider returned invalid data.");
        return nil;
    }
    NSArray *results = [decoded isKindOfClass:NSArray.class] ? decoded : @[decoded];
    NSMutableArray *placemarks = [NSMutableArray arrayWithCapacity:results.count];
    for (id result in results) {
        CLPlacemark *placemark = mineCLPlacemarkFromGeocoderResult(result);
        if (placemark) [placemarks addObject:placemark];
    }
    if (!placemarks.count) {
        *error = geocodeError(kCLErrorGeocodeFoundNoResult, @"No matching place was found.");
        return nil;
    }
    return [[placemarks copy] autorelease];
}

@implementation CLGeocoder {
    CLGeocodeCompletionHandler _completion;
    NSURLSessionDataTask *_task;
    NSUInteger _generation;
}
- (BOOL)isGeocoding {
    @synchronized (self) { return _completion != nil; }
}
- (void)mineFinish:(NSUInteger)generation placemarks:(NSArray *)placemarks error:(NSError *)error {
    CLGeocodeCompletionHandler handler;
    @synchronized (self) {
        if (!_completion || generation != _generation) return;
        handler = _completion;
        _completion = nil;
        [_task release];
        _task = nil;
    }
    deliver(handler, placemarks, error);
    Block_release(handler);
}
- (void)mineRequest:(NSURL *)url validationError:(NSError *)validation completion:(CLGeocodeCompletionHandler)handler {
    if (!handler) return;
    NSUInteger generation;
    @synchronized (self) {
        if (_completion) {
            deliver(handler, nil, geocodeError(kCLErrorNetwork, @"A geocoding request is already in progress."));
            return;
        }
        generation = ++_generation;
        _completion = Block_copy(handler);
    }
    if (validation || !url) {
        NSError *error = validation ?: geocodeError(kCLErrorNetwork, @"No geocoding provider is configured.");
        [self mineFinish:generation placemarks:nil error:error];
        return;
    }
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.HTTPShouldSetCookies = NO;
    config.timeoutIntervalForRequest = config.timeoutIntervalForResource = 15;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSURLSessionDataTask *task = [session dataTaskWithURL:url
                                       completionHandler:^(NSData *data, NSURLResponse *response, NSError *failure) {
        NSError *error = failure ? geocodeError(kCLErrorNetwork, failure.localizedDescription ?: @"Geocoding failed.") : nil;
        NSArray *placemarks = error ? nil : parseGeocodingResults(data, response, &error);
        [self mineFinish:generation placemarks:placemarks error:error];
    }];
    @synchronized (self) {
        if (_completion && generation == _generation) {
            _task = [task retain];
            [task resume];
            if (task) return;
        }
    }
    [task cancel];
    [self mineFinish:generation placemarks:nil error:geocodeError(kCLErrorNetwork, @"Could not create a geocoding request.")];
}
- (void)reverseGeocodeLocation:(CLLocation *)location completionHandler:(CLGeocodeCompletionHandler)handler {
    [self reverseGeocodeLocation:location preferredLocale:nil completionHandler:handler];
}
- (void)reverseGeocodeLocation:(CLLocation *)location preferredLocale:(NSLocale *)locale
            completionHandler:(CLGeocodeCompletionHandler)handler {
    if (![location isKindOfClass:CLLocation.class] || !CLLocationCoordinate2DIsValid(location.coordinate)) {
        [self mineRequest:nil validationError:geocodeError(kCLErrorLocationUnknown, @"A valid coordinate is required.")
              completion:handler];
        return;
    }
    CLLocationCoordinate2D coordinate = location.coordinate;
    NSArray *query = @[[NSURLQueryItem queryItemWithName:@"lat"
                                                  value:[NSString stringWithFormat:@"%.8f", coordinate.latitude]],
                       [NSURLQueryItem queryItemWithName:@"lon"
                                                  value:[NSString stringWithFormat:@"%.8f", coordinate.longitude]]];
    [self mineRequest:geocodingURL(@"reverse", query, locale) validationError:nil completion:handler];
}
- (void)geocodeAddressString:(NSString *)address completionHandler:(CLGeocodeCompletionHandler)handler {
    [self geocodeAddressString:address inRegion:nil preferredLocale:nil completionHandler:handler];
}
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region
           completionHandler:(CLGeocodeCompletionHandler)handler {
    [self geocodeAddressString:address inRegion:region preferredLocale:nil completionHandler:handler];
}
- (void)geocodeAddressString:(NSString *)address inRegion:(CLRegion *)region preferredLocale:(NSLocale *)locale
           completionHandler:(CLGeocodeCompletionHandler)handler {
    if (![address isKindOfClass:NSString.class] || !address.length) {
        [self mineRequest:nil validationError:geocodeError(kCLErrorGeocodeFoundNoResult, @"An address is required.")
              completion:handler];
        return;
    }
    NSMutableArray *query = [NSMutableArray arrayWithObject:[NSURLQueryItem queryItemWithName:@"q" value:address]];
    NSString *box = searchBox(region);
    if (box) [query addObject:[NSURLQueryItem queryItemWithName:@"viewbox" value:box]];
    [self mineRequest:geocodingURL(@"search", query, locale) validationError:nil completion:handler];
}
- (void)geocodeAddressDictionary:(NSDictionary *)addressDictionary
               completionHandler:(CLGeocodeCompletionHandler)handler {
    NSMutableArray *parts = [NSMutableArray array];
    if ([addressDictionary isKindOfClass:NSDictionary.class]) {
        for (NSString *key in @[@"Street", @"City", @"State", @"ZIP", @"Country"]) {
            id part = addressDictionary[key];
            if ([part isKindOfClass:NSString.class] && [part length]) [parts addObject:part];
        }
    }
    [self geocodeAddressString:[parts componentsJoinedByString:@", "] completionHandler:handler];
}
- (void)cancelGeocode {
    NSUInteger generation;
    NSURLSessionDataTask *task;
    @synchronized (self) {
        if (!_completion) return;
        generation = _generation;
        task = [_task retain];
    }
    [self mineFinish:generation placemarks:nil error:geocodeError(kCLErrorGeocodeCanceled, @"Geocoding was canceled.")];
    [task cancel];
    [task release];
}
- (void)dealloc {
    if (_completion) Block_release(_completion);
    [_task release];
    [super dealloc];
}
@end
