/* SPDX-License-Identifier: MIT -- independently implemented geographic values. */
#import <CoreLocation/CLLocation.h>
#include <math.h>

const CLLocationCoordinate2D kCLLocationCoordinate2DInvalid = {-180, -180};
const CLLocationAccuracy kCLLocationAccuracyBestForNavigation = -2;
const CLLocationAccuracy kCLLocationAccuracyBest = -1;
const CLLocationAccuracy kCLLocationAccuracyNearestTenMeters = 10;
const CLLocationAccuracy kCLLocationAccuracyHundredMeters = 100;
const CLLocationAccuracy kCLLocationAccuracyKilometer = 1000;
const CLLocationAccuracy kCLLocationAccuracyThreeKilometers = 3000;
const CLLocationDistance kCLDistanceFilterNone = -1;

CLLocationCoordinate2D CLLocationCoordinate2DMake(CLLocationDegrees latitude, CLLocationDegrees longitude) {
    return (CLLocationCoordinate2D){latitude, longitude};
}

BOOL CLLocationCoordinate2DIsValid(CLLocationCoordinate2D coordinate) {
    return coordinate.latitude >= -90 && coordinate.latitude <= 90 &&
        coordinate.longitude >= -180 && coordinate.longitude <= 180;
}

@implementation CLLocation

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)init {
    return [self initWithCoordinate:kCLLocationCoordinate2DInvalid altitude:0
        horizontalAccuracy:-1 verticalAccuracy:-1 timestamp:[NSDate date]];
}

- (instancetype)initWithLatitude:(CLLocationDegrees)latitude longitude:(CLLocationDegrees)longitude {
    return [self initWithCoordinate:CLLocationCoordinate2DMake(latitude, longitude) altitude:0
        horizontalAccuracy:0 verticalAccuracy:-1 timestamp:[NSDate date]];
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                        timestamp:(NSDate *)timestamp {
    return [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:horizontalAccuracy
        verticalAccuracy:verticalAccuracy course:-1 speed:-1 timestamp:timestamp];
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                           course:(CLLocationDirection)course speed:(CLLocationSpeed)speed timestamp:(NSDate *)timestamp {
    return [self initWithCoordinate:coordinate altitude:altitude horizontalAccuracy:horizontalAccuracy
        verticalAccuracy:verticalAccuracy course:course courseAccuracy:-1 speed:speed speedAccuracy:-1 timestamp:timestamp];
}

- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude
              horizontalAccuracy:(CLLocationAccuracy)horizontalAccuracy verticalAccuracy:(CLLocationAccuracy)verticalAccuracy
                           course:(CLLocationDirection)course courseAccuracy:(CLLocationDirectionAccuracy)courseAccuracy
                            speed:(CLLocationSpeed)speed speedAccuracy:(CLLocationSpeedAccuracy)speedAccuracy timestamp:(NSDate *)timestamp {
    if (![timestamp isKindOfClass:NSDate.class]) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _coordinate = coordinate;
        _altitude = altitude;
        _horizontalAccuracy = horizontalAccuracy;
        _verticalAccuracy = verticalAccuracy;
        _course = course;
        _courseAccuracy = courseAccuracy;
        _speed = speed;
        _speedAccuracy = speedAccuracy;
        _timestamp = [timestamp copy];
    }
    return self;
}

- (CLLocationDistance)distanceFromLocation:(const CLLocation *)location {
    CLLocationCoordinate2D a = self.coordinate, b = location.coordinate;
    if (!location || !CLLocationCoordinate2DIsValid(a) || !CLLocationCoordinate2DIsValid(b))
        return -1;
    const double radians = 0.017453292519943295769;
    const double meanEarthRadius = 6371008.8;
    double dLat = sin((b.latitude - a.latitude) * radians / 2);
    double dLon = sin((b.longitude - a.longitude) * radians / 2);
    double haversine = dLat*dLat + cos(a.latitude*radians)*cos(b.latitude*radians)*dLon*dLon;
    return 2 * meanEarthRadius * asin(sqrt(fmin(1, fmax(0, haversine))));
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [self retain];
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeDouble:_coordinate.latitude forKey:@"latitude"];
    [coder encodeDouble:_coordinate.longitude forKey:@"longitude"];
    [coder encodeDouble:_altitude forKey:@"altitude"];
    [coder encodeDouble:_horizontalAccuracy forKey:@"horizontalAccuracy"];
    [coder encodeDouble:_verticalAccuracy forKey:@"verticalAccuracy"];
    [coder encodeDouble:_course forKey:@"course"];
    [coder encodeDouble:_courseAccuracy forKey:@"courseAccuracy"];
    [coder encodeDouble:_speed forKey:@"speed"];
    [coder encodeDouble:_speedAccuracy forKey:@"speedAccuracy"];
    [coder encodeObject:_timestamp forKey:@"timestamp"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding || ![coder containsValueForKey:@"latitude"] ||
        ![coder containsValueForKey:@"longitude"]) {
        [self release];
        return nil;
    }
    CLLocationCoordinate2D coordinate = CLLocationCoordinate2DMake(
        [coder decodeDoubleForKey:@"latitude"], [coder decodeDoubleForKey:@"longitude"]);
    return [self initWithCoordinate:coordinate altitude:[coder decodeDoubleForKey:@"altitude"]
        horizontalAccuracy:[coder decodeDoubleForKey:@"horizontalAccuracy"]
        verticalAccuracy:[coder decodeDoubleForKey:@"verticalAccuracy"]
        course:[coder decodeDoubleForKey:@"course"] courseAccuracy:[coder decodeDoubleForKey:@"courseAccuracy"]
        speed:[coder decodeDoubleForKey:@"speed"] speedAccuracy:[coder decodeDoubleForKey:@"speedAccuracy"]
        timestamp:[coder decodeObjectOfClass:NSDate.class forKey:@"timestamp"]];
}

- (void)dealloc {
    [_timestamp release];
    [super dealloc];
}

@end
