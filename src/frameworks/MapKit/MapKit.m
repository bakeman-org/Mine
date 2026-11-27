/* SPDX-License-Identifier: MIT -- MapKit Mercator math & CoreGraphics map/annotation rendering. */
#import <MapKit/MapKit.h>
#include <math.h>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

NSErrorDomain const MKErrorDomain = @"MKErrorDomain";
static const double kMapWorldSize = 268435456.0;

MKCoordinateRegion MKCoordinateRegionMakeWithDistance(CLLocationCoordinate2D center, CLLocationDistance latMeters, CLLocationDistance lonMeters) {
    double latDelta = latMeters / 111320.0;
    double cosLat = cos(center.latitude * M_PI / 180.0);
    double lonDelta = fabs(cosLat) > 1e-6 ? lonMeters / (111320.0 * cosLat) : 360.0;
    return MKCoordinateRegionMake(center, MKCoordinateSpanMake(latDelta, lonDelta));
}

MKMapPoint MKMapPointForCoordinate(CLLocationCoordinate2D coord) {
    double x = (coord.longitude + 180.0) / 360.0 * kMapWorldSize;
    double lat = coord.latitude;
    if (lat > 85.05112878) lat = 85.05112878;
    if (lat < -85.05112878) lat = -85.05112878;
    double sinLat = sin(lat * M_PI / 180.0);
    double y = (0.5 - log((1.0 + sinLat) / (1.0 - sinLat)) / (4.0 * M_PI)) * kMapWorldSize;
    return (MKMapPoint){x, y};
}

CLLocationCoordinate2D MKCoordinateForMapPoint(MKMapPoint pt) {
    double lon = (pt.x / kMapWorldSize) * 360.0 - 180.0;
    double n = M_PI - 2.0 * M_PI * (pt.y / kMapWorldSize);
    double lat = 180.0 / M_PI * atan(0.5 * (exp(n) - exp(-n)));
    return CLLocationCoordinate2DMake(lat, lon);
}

CLLocationDistance MKMetersBetweenMapPoints(MKMapPoint a, MKMapPoint b) {
    CLLocationCoordinate2D ca = MKCoordinateForMapPoint(a);
    CLLocationCoordinate2D cb = MKCoordinateForMapPoint(b);
    double dLat = (cb.latitude - ca.latitude) * M_PI / 180.0;
    double dLon = (cb.longitude - ca.longitude) * M_PI / 180.0;
    double s1 = sin(dLat * 0.5), s2 = sin(dLon * 0.5);
    double h = s1 * s1 + cos(ca.latitude * M_PI / 180.0) * cos(cb.latitude * M_PI / 180.0) * s2 * s2;
    return 2.0 * 6371008.8 * asin(sqrt(h < 1.0 ? h : 1.0));
}

@implementation MKPointAnnotation { CLLocationCoordinate2D _coordinate; NSString *_title, *_subtitle; }
@synthesize coordinate = _coordinate, title = _title, subtitle = _subtitle;
- (void)dealloc { [_title release]; [_subtitle release]; [super dealloc]; }
@end

@implementation MKPlacemark { CLLocationCoordinate2D _coordinate; }
@synthesize coordinate = _coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate {
    if ((self = [super init])) _coordinate = coordinate;
    return self;
}
@end

@implementation MKMapItem { MKPlacemark *_placemark; NSString *_name, *_phoneNumber; NSURL *_url; }
@synthesize placemark = _placemark, name = _name, phoneNumber = _phoneNumber, url = _url;
- (instancetype)initWithPlacemark:(MKPlacemark *)placemark {
    if ((self = [super init])) _placemark = [placemark retain];
    return self;
}
+ (MKMapItem *)mapItemForCurrentLocation {
    MKPlacemark *pm = [[[MKPlacemark alloc] initWithCoordinate:CLLocationCoordinate2DMake(0, 0)] autorelease];
    return [[[self alloc] initWithPlacemark:pm] autorelease];
}
- (void)dealloc { [_placemark release]; [_name release]; [_phoneNumber release]; [_url release]; [super dealloc]; }
@end

@implementation MKMapView {
    MKMapType _mapType;
    MKCoordinateRegion _region;
    BOOL _showsUserLocation;
    NSMutableArray<id<MKAnnotation>> *_annotations;
}
@synthesize mapType = _mapType, region = _region, showsUserLocation = _showsUserLocation;
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        _annotations = [NSMutableArray new];
        _region = MKCoordinateRegionMake(CLLocationCoordinate2DMake(0, 0), MKCoordinateSpanMake(10, 10));
    }
    return self;
}
- (CLLocationCoordinate2D)centerCoordinate { return _region.center; }
- (void)setCenterCoordinate:(CLLocationCoordinate2D)coordinate { _region.center = coordinate; [self setNeedsDisplay:YES]; }
- (void)setRegion:(MKCoordinateRegion)region animated:(BOOL)animated { (void)animated; _region = region; [self setNeedsDisplay:YES]; }
- (void)setCenterCoordinate:(CLLocationCoordinate2D)coordinate animated:(BOOL)animated { (void)animated; _region.center = coordinate; [self setNeedsDisplay:YES]; }
- (NSArray<id<MKAnnotation>> *)annotations { return [[_annotations copy] autorelease]; }
- (void)addAnnotation:(id<MKAnnotation>)annotation {
    if (annotation && ![_annotations containsObject:annotation]) { [_annotations addObject:annotation]; [self setNeedsDisplay:YES]; }
}
- (void)removeAnnotation:(id<MKAnnotation>)annotation {
    if (annotation) { [_annotations removeObject:annotation]; [self setNeedsDisplay:YES]; }
}
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    [[NSColor colorWithCalibratedRed:0.88 green:0.93 blue:0.96 alpha:1.0] setFill];
    NSRectFill(bounds);
    [[NSColor colorWithCalibratedRed:0.72 green:0.80 blue:0.86 alpha:1.0] setStroke];
    NSBezierPath *grid = [NSBezierPath bezierPath];
    [grid setLineWidth:1.0];
    for (int i = 1; i < 4; ++i) {
        CGFloat x = bounds.origin.x + bounds.size.width * i / 4.0;
        CGFloat y = bounds.origin.y + bounds.size.height * i / 4.0;
        [grid moveToPoint:NSMakePoint(x, bounds.origin.y)];
        [grid lineToPoint:NSMakePoint(x, bounds.origin.y + bounds.size.height)];
        [grid moveToPoint:NSMakePoint(bounds.origin.x, y)];
        [grid lineToPoint:NSMakePoint(bounds.origin.x + bounds.size.width, y)];
    }
    [grid stroke];
    double lonSpan = _region.span.longitudeDelta > 1e-6 ? _region.span.longitudeDelta : 1.0;
    double latSpan = _region.span.latitudeDelta > 1e-6 ? _region.span.latitudeDelta : 1.0;
    [[NSColor colorWithCalibratedRed:0.88 green:0.22 blue:0.18 alpha:1.0] setFill];
    for (id<MKAnnotation> ann in _annotations) {
        CLLocationCoordinate2D c = ann.coordinate;
        CGFloat nx = (CGFloat)((c.longitude - (_region.center.longitude - lonSpan * 0.5)) / lonSpan);
        CGFloat ny = (CGFloat)((c.latitude - (_region.center.latitude - latSpan * 0.5)) / latSpan);
        CGFloat px = bounds.origin.x + nx * bounds.size.width;
        CGFloat py = bounds.origin.y + ny * bounds.size.height;
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(px - 5.0, py - 5.0, 10.0, 10.0)] fill];
    }
}
- (void)dealloc { [_annotations release]; [super dealloc]; }
@end
