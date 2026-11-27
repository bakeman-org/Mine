/* SPDX-License-Identifier: MIT -- Core Location state for a host with services unavailable. */
#import <CoreLocation/CLLocationManager.h>
#import <Foundation/NSRunLoop.h>
#import <Foundation/NSDictionary.h>

NSString *const kCLErrorDomain = @"kCLErrorDomain";

@implementation CLLocationManager {
    __weak id<CLLocationManagerDelegate> _delegate;
    NSRunLoop *_callbackLoop;
    BOOL _authorizationQueued, _authorizationDelivered, _updating;
}

- (instancetype)init {
    if ((self = [super init])) {
        _callbackLoop = [NSRunLoop.currentRunLoop retain];
        _desiredAccuracy = kCLLocationAccuracyBest;
        _distanceFilter = kCLDistanceFilterNone;
    }
    return self;
}

+ (BOOL)locationServicesEnabled { return NO; }
+ (CLAuthorizationStatus)authorizationStatus { return kCLAuthorizationStatusDenied; }
- (CLAuthorizationStatus)authorizationStatus { return [self.class authorizationStatus]; }
- (CLLocation *)location { return nil; }

- (id<CLLocationManagerDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<CLLocationManagerDelegate>)delegate {
    @synchronized (self) {
        _delegate = delegate;
    }
    [self queueInitialAuthorization];
}

- (void)queueInitialAuthorization {
    @synchronized (self) {
        if (!_delegate || _authorizationQueued || _authorizationDelivered)
            return;
        _authorizationQueued = YES;
    }
    __weak CLLocationManager *weakManager = self;
    [_callbackLoop performInModes:@[NSRunLoopCommonModes] block:^{
        CLLocationManager *manager = weakManager;
        if (!manager)
            return;
        id<CLLocationManagerDelegate> delegate;
        @synchronized (manager) {
            manager->_authorizationQueued = NO;
            delegate = manager->_delegate;
            manager->_authorizationDelivered = delegate != nil;
        }
        if ([delegate respondsToSelector:@selector(locationManagerDidChangeAuthorization:)])
            [delegate locationManagerDidChangeAuthorization:manager];
        else if ([delegate respondsToSelector:@selector(locationManager:didChangeAuthorizationStatus:)])
            [delegate locationManager:manager didChangeAuthorizationStatus:manager.authorizationStatus];
    }];
}

- (void)requestWhenInUseAuthorization { [self queueInitialAuthorization]; }
- (void)requestAlwaysAuthorization { [self queueInitialAuthorization]; }

- (void)queueUnavailable:(BOOL)continuous {
    __weak CLLocationManager *weakManager = self;
    [_callbackLoop performInModes:@[NSRunLoopCommonModes] block:^{
        CLLocationManager *manager = weakManager;
        if (!manager)
            return;
        if (continuous) {
            @synchronized (manager) {
                if (!manager->_updating)
                    return;
                manager->_updating = NO;
            }
        }
        id<CLLocationManagerDelegate> delegate = manager.delegate;
        if ([delegate respondsToSelector:@selector(locationManager:didFailWithError:)])
            [delegate locationManager:manager didFailWithError:
                [NSError errorWithDomain:kCLErrorDomain code:kCLErrorDenied
                    userInfo:@{NSLocalizedDescriptionKey: @"Location services are unavailable."}]];
    }];
}

- (void)requestLocation { [self queueUnavailable:NO]; }
- (void)startUpdatingLocation {
    @synchronized (self) {
        if (_updating)
            return;
        _updating = YES;
    }
    [self queueUnavailable:YES];
}
- (void)stopUpdatingLocation {
    @synchronized (self) {
        _updating = NO;
    }
}

- (void)dealloc {
    [_callbackLoop release];
    [super dealloc];
}
@end
