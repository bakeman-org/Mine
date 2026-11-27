/* SPDX-License-Identifier: MIT */
#import <CoreLocation/CLCircularRegion.h>
#import <Foundation/Foundation.h>
#include <math.h>

@interface CLRegion ()
- (instancetype)mineInitWithIdentifier:(NSString *)identifier;
@end

@implementation CLRegion
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)mineInitWithIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:NSString.class]) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _notifyOnEntry = _notifyOnExit = YES;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_identifier forKey:@"identifier"];
    [coder encodeBool:_notifyOnEntry forKey:@"notifyOnEntry"];
    [coder encodeBool:_notifyOnExit forKey:@"notifyOnExit"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [self mineInitWithIdentifier:[coder decodeObjectOfClass:NSString.class forKey:@"identifier"]])) {
        _notifyOnEntry = [coder decodeBoolForKey:@"notifyOnEntry"];
        _notifyOnExit = [coder decodeBoolForKey:@"notifyOnExit"];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    CLRegion *copy = [[[self class] allocWithZone:zone] mineInitWithIdentifier:_identifier];
    copy.notifyOnEntry = _notifyOnEntry;
    copy.notifyOnExit = _notifyOnExit;
    return copy;
}
- (void)dealloc {
    [_identifier release];
    [super dealloc];
}
@end

@implementation CLCircularRegion
- (instancetype)initWithCenter:(CLLocationCoordinate2D)center
                        radius:(CLLocationDistance)radius identifier:(NSString *)identifier {
    if (!CLLocationCoordinate2DIsValid(center) || !isfinite(radius) || radius < 0) {
        [self release];
        return nil;
    }
    if ((self = [super mineInitWithIdentifier:identifier])) {
        _center = center;
        _radius = radius;
    }
    return self;
}
- (BOOL)containsCoordinate:(CLLocationCoordinate2D)coordinate {
    if (!CLLocationCoordinate2DIsValid(coordinate)) return NO;
    CLLocation *center = [[CLLocation alloc] initWithLatitude:_center.latitude longitude:_center.longitude];
    CLLocation *point = [[CLLocation alloc] initWithLatitude:coordinate.latitude longitude:coordinate.longitude];
    double distance = [center distanceFromLocation:point];
    [point release];
    [center release];
    return distance >= 0 && distance <= _radius;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeDouble:_center.latitude forKey:@"latitude"];
    [coder encodeDouble:_center.longitude forKey:@"longitude"];
    [coder encodeDouble:_radius forKey:@"radius"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    CLLocationCoordinate2D center = CLLocationCoordinate2DMake([coder decodeDoubleForKey:@"latitude"],
                                                               [coder decodeDoubleForKey:@"longitude"]);
    double radius = [coder decodeDoubleForKey:@"radius"];
    if (!CLLocationCoordinate2DIsValid(center) || !isfinite(radius) || radius < 0) {
        [self release];
        return nil;
    }
    if ((self = [super initWithCoder:coder])) {
        _center = center;
        _radius = radius;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    CLCircularRegion *copy = [super copyWithZone:zone];
    copy->_center = _center;
    copy->_radius = _radius;
    return copy;
}
@end
