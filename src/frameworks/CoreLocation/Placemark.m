/* SPDX-License-Identifier: MIT */
#import <CoreLocation/CLCircularRegion.h>
#import <CoreLocation/CLPlacemark.h>
#import <Foundation/Foundation.h>
#include <stdlib.h>

static NSString *stringValue(id value) {
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}

static double coordinateValue(id value, double fallback) {
    NSString *text = stringValue(value);
    if (!text) return fallback;
    const char *start = text.UTF8String;
    if (!start) return fallback;
    char *end;
    double result = strtod(start, &end);
    return start != end && !*end ? result : fallback;
}

@interface CLPlacemark ()
- (instancetype)mineInitWithLocation:(CLLocation *)location attributes:(NSDictionary *)attributes;
@end

@implementation CLPlacemark {
    NSDictionary *_attributes;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)mineInitWithLocation:(CLLocation *)location attributes:(NSDictionary *)attributes {
    if (![location isKindOfClass:CLLocation.class] ||
        !CLLocationCoordinate2DIsValid(location.coordinate) || ![attributes isKindOfClass:NSDictionary.class]) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _location = [location copy];
        _attributes = [attributes copy];
    }
    return self;
}
- (instancetype)initWithPlacemark:(CLPlacemark *)placemark {
    if (![placemark isKindOfClass:CLPlacemark.class]) {
        [self release];
        return nil;
    }
    return [self mineInitWithLocation:placemark.location attributes:placemark->_attributes];
}
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] initWithPlacemark:self];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_location forKey:@"location"];
    [coder encodeObject:_attributes forKey:@"attributes"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSSet *attributeClasses = [NSSet setWithObjects:NSDictionary.class, NSArray.class, NSString.class, nil];
    return [self mineInitWithLocation:[coder decodeObjectOfClass:CLLocation.class forKey:@"location"]
                         attributes:[coder decodeObjectOfClasses:attributeClasses forKey:@"attributes"]];
}
- (NSString *)name { return _attributes[@"Name"]; }
- (NSString *)thoroughfare { return _attributes[@"Thoroughfare"]; }
- (NSString *)subThoroughfare { return _attributes[@"SubThoroughfare"]; }
- (NSString *)locality { return _attributes[@"City"]; }
- (NSString *)subLocality { return _attributes[@"SubLocality"]; }
- (NSString *)administrativeArea { return _attributes[@"State"]; }
- (NSString *)subAdministrativeArea { return _attributes[@"SubAdministrativeArea"]; }
- (NSString *)postalCode { return _attributes[@"ZIP"]; }
- (NSString *)ISOcountryCode { return _attributes[@"CountryCode"]; }
- (NSString *)country { return _attributes[@"Country"]; }
- (NSString *)inlandWater { return _attributes[@"InlandWater"]; }
- (NSString *)ocean { return _attributes[@"Ocean"]; }
- (NSArray *)areasOfInterest { return _attributes[@"AreasOfInterest"]; }
- (CLRegion *)region { return nil; }
- (NSTimeZone *)timeZone {
    NSString *zone = _attributes[@"TimeZone"];
    return zone ? [NSTimeZone timeZoneWithName:zone] : nil;
}
- (NSDictionary *)addressDictionary { return _attributes; }
- (void)dealloc {
    [_location release];
    [_attributes release];
    [super dealloc];
}
@end

static void copyAddress(NSMutableDictionary *attributes, NSString *key,
                        NSDictionary *address, NSArray<NSString *> *candidates) {
    for (NSString *candidate in candidates) {
        NSString *value = stringValue(address[candidate]);
        if (value) {
            attributes[key] = value;
            return;
        }
    }
}

CLPlacemark *mineCLPlacemarkFromGeocoderResult(id value) {
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *entry = value;
    double latitude = coordinateValue(entry[@"lat"], 180), longitude = coordinateValue(entry[@"lon"], 360);
    CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(latitude, longitude);
    if (!CLLocationCoordinate2DIsValid(coordinate)) return nil;
    NSDictionary *address = entry[@"address"];
    if (![address isKindOfClass:NSDictionary.class]) address = @{};
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    NSString *name = stringValue(entry[@"name"]) ?: stringValue(entry[@"display_name"]);
    if (name) attributes[@"Name"] = name;
    NSString *displayName = stringValue(entry[@"display_name"]);
    if (displayName) attributes[@"FormattedAddressLines"] = @[displayName];
    copyAddress(attributes, @"Thoroughfare", address, @[@"road", @"pedestrian", @"street", @"footway"]);
    copyAddress(attributes, @"SubThoroughfare", address, @[@"house_number"]);
    copyAddress(attributes, @"City", address, @[@"city", @"town", @"village", @"municipality", @"hamlet"]);
    copyAddress(attributes, @"SubLocality", address, @[@"city_district", @"suburb", @"neighbourhood", @"quarter"]);
    copyAddress(attributes, @"State", address, @[@"state", @"province", @"region"]);
    copyAddress(attributes, @"SubAdministrativeArea", address, @[@"county", @"state_district"]);
    copyAddress(attributes, @"ZIP", address, @[@"postcode"]);
    copyAddress(attributes, @"Country", address, @[@"country"]);
    copyAddress(attributes, @"InlandWater", address, @[@"lake", @"river", @"reservoir"]);
    copyAddress(attributes, @"Ocean", address, @[@"ocean", @"sea"]);
    NSString *countryCode = stringValue(address[@"country_code"]);
    if (countryCode.length == 2) attributes[@"CountryCode"] = countryCode.uppercaseString;
    NSString *zone = stringValue(entry[@"timezone"]);
    if (zone) attributes[@"TimeZone"] = zone;
    NSString *category = stringValue(entry[@"category"]);
    if (name && ([category isEqual:@"tourism"] || [category isEqual:@"amenity"] || [category isEqual:@"historic"]))
        attributes[@"AreasOfInterest"] = @[name];
    CLLocation *location = [[CLLocation alloc] initWithCoordinate:coordinate altitude:0
                                             horizontalAccuracy:-1 verticalAccuracy:-1 timestamp:[NSDate date]];
    CLPlacemark *result = [[[CLPlacemark alloc] mineInitWithLocation:location attributes:attributes] autorelease];
    [location release];
    return result;
}
