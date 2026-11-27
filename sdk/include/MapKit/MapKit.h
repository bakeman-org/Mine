/* SPDX-License-Identifier: MIT -- MapKit public interface. */
#pragma once
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreLocation/CoreLocation.h>

FOUNDATION_EXPORT NSErrorDomain const MKErrorDomain;

typedef struct { CLLocationDegrees latitudeDelta; CLLocationDegrees longitudeDelta; } MKCoordinateSpan;
typedef struct { CLLocationCoordinate2D center; MKCoordinateSpan span; } MKCoordinateRegion;
typedef struct { double x; double y; } MKMapPoint;
typedef struct { double width; double height; } MKMapSize;
typedef struct { MKMapPoint origin; MKMapSize size; } MKMapRect;

static inline MKCoordinateSpan MKCoordinateSpanMake(CLLocationDegrees lat, CLLocationDegrees lon) { return (MKCoordinateSpan){lat, lon}; }
static inline MKCoordinateRegion MKCoordinateRegionMake(CLLocationCoordinate2D center, MKCoordinateSpan span) { return (MKCoordinateRegion){center, span}; }
MKCoordinateRegion MKCoordinateRegionMakeWithDistance(CLLocationCoordinate2D center, CLLocationDistance latMeters, CLLocationDistance lonMeters);
MKMapPoint MKMapPointForCoordinate(CLLocationCoordinate2D coordinate);
CLLocationCoordinate2D MKCoordinateForMapPoint(MKMapPoint mapPoint);
CLLocationDistance MKMetersBetweenMapPoints(MKMapPoint a, MKMapPoint b);

@protocol MKAnnotation <NSObject>
@property(nonatomic, readonly) CLLocationCoordinate2D coordinate;
@optional
@property(nonatomic, readonly, copy) NSString *title;
@property(nonatomic, readonly, copy) NSString *subtitle;
@end

@interface MKPointAnnotation : NSObject <MKAnnotation>
@property(nonatomic) CLLocationCoordinate2D coordinate;
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSString *subtitle;
@end

@interface MKPlacemark : CLPlacemark
@property(nonatomic, readonly) CLLocationCoordinate2D coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate;
@end

@interface MKMapItem : NSObject
@property(nonatomic, readonly) MKPlacemark *placemark;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *phoneNumber;
@property(nonatomic, strong) NSURL *url;
- (instancetype)initWithPlacemark:(MKPlacemark *)placemark;
+ (MKMapItem *)mapItemForCurrentLocation;
@end

typedef NS_ENUM(NSUInteger, MKMapType) { MKMapTypeStandard = 0, MKMapTypeSatellite = 1, MKMapTypeHybrid = 2 };

@interface MKMapView : NSView
@property(nonatomic) MKMapType mapType;
@property(nonatomic) MKCoordinateRegion region;
@property(nonatomic) CLLocationCoordinate2D centerCoordinate;
@property(nonatomic) BOOL showsUserLocation;
@property(nonatomic, readonly) NSArray<id<MKAnnotation>> *annotations;
- (void)setRegion:(MKCoordinateRegion)region animated:(BOOL)animated;
- (void)setCenterCoordinate:(CLLocationCoordinate2D)coordinate animated:(BOOL)animated;
- (void)addAnnotation:(id<MKAnnotation>)annotation;
- (void)removeAnnotation:(id<MKAnnotation>)annotation;
@end
