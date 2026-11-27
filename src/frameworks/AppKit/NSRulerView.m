/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#include <math.h>

NSRulerViewUnitName const NSRulerViewUnitInches = @"Inches";
NSRulerViewUnitName const NSRulerViewUnitCentimeters = @"Centimeters";
NSRulerViewUnitName const NSRulerViewUnitPoints = @"Points";
NSRulerViewUnitName const NSRulerViewUnitPicas = @"Picas";
static NSMutableDictionary *rulerUnits;
@protocol MineRulerMarkerDrawing <NSObject>
@property(readonly) CGFloat thicknessRequiredInRuler;
@property(readonly) NSRect imageRectInRuler;
- (void)drawRect:(NSRect)rect;
- (BOOL)trackMouse:(NSEvent *)event adding:(BOOL)adding;
@end

@implementation NSRulerView {
    NSMutableSet *_rulerLines;
}
+ (void)initialize {
    if (self != NSRulerView.class) return;
    rulerUnits = [NSMutableDictionary new];
    NSArray *up = @[@2,@2.5,@2], *down = @[@0.5,@0.5,@0.2];
    [self registerUnitWithName:NSRulerViewUnitInches abbreviation:@"in" unitToPointsConversionFactor:72 stepUpCycle:up stepDownCycle:down];
    [self registerUnitWithName:NSRulerViewUnitCentimeters abbreviation:@"cm" unitToPointsConversionFactor:72/2.54 stepUpCycle:up stepDownCycle:down];
    [self registerUnitWithName:NSRulerViewUnitPoints abbreviation:@"pt" unitToPointsConversionFactor:1 stepUpCycle:up stepDownCycle:down];
    [self registerUnitWithName:NSRulerViewUnitPicas abbreviation:@"pc" unitToPointsConversionFactor:12 stepUpCycle:up stepDownCycle:down];
}
+ (void)registerUnitWithName:(NSRulerViewUnitName)name abbreviation:(NSString *)abbreviation
 unitToPointsConversionFactor:(CGFloat)factor stepUpCycle:(NSArray *)stepUp stepDownCycle:(NSArray *)stepDown {
    if (!name.length || !abbreviation || !isfinite(factor) || factor <= 0 || !stepUp.count || !stepDown.count)
        mineRaise(NSInvalidArgumentException,@"Invalid ruler measurement unit");
    for (NSNumber *step in stepUp)
        if (!isfinite(step.doubleValue) || step.doubleValue <= 1)
            mineRaise(NSInvalidArgumentException,@"Ruler increments must exceed one");
    for (NSNumber *step in stepDown)
        if (!isfinite(step.doubleValue) || step.doubleValue <= 0 || step.doubleValue >= 1)
            mineRaise(NSInvalidArgumentException,@"Ruler subdivisions must lie between zero and one");
    @synchronized(NSRulerView.class) {
        rulerUnits[name] = @{@"points":@(factor), @"abbreviation":abbreviation,
                              @"up":[[stepUp copy] autorelease], @"down":[[stepDown copy] autorelease]};
    }
}
- (void)mineInitializeRuler {
    if (_measurementUnits) return;
    _ruleThickness = 16;
    _reservedThicknessForMarkers = 15;
    _measurementUnits = [NSRulerViewUnitPoints copy];
    _rulerLines = [NSMutableSet new];
}
- (instancetype)initWithFrame:(NSRect)frame {
    return [self initWithScrollView:nil orientation:NSHorizontalRuler];
}
- (instancetype)initWithScrollView:(NSScrollView *)scrollView orientation:(NSRulerOrientation)orientation {
    if (orientation != NSHorizontalRuler && orientation != NSVerticalRuler)
        mineRaise(NSInvalidArgumentException,@"Invalid ruler orientation");
    if ((self = [super initWithFrame:NSMakeRect(0,0,1,1)])) {
        [self mineInitializeRuler];
        _scrollView = scrollView;
        _orientation = orientation;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) [self mineInitializeRuler];
    return self;
}
- (BOOL)isFlipped { return _orientation == NSHorizontalRuler || _scrollView.documentView.flipped; }
- (CGFloat)baselineLocation { return self.ruleThickness + self.reservedThicknessForMarkers; }
- (CGFloat)requiredThickness {
    CGFloat accessory = _orientation == NSHorizontalRuler ? NSHeight(_accessoryView.frame) : NSWidth(_accessoryView.frame);
    return self.baselineLocation + fmax(_reservedThicknessForAccessoryView,accessory);
}
- (void)mineRulerGeometryChanged {
    [_scrollView tile];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
- (void)setOrientation:(NSRulerOrientation)value {
    if (value != NSHorizontalRuler && value != NSVerticalRuler)
        mineRaise(NSInvalidArgumentException,@"Invalid ruler orientation");
    _orientation = value;
    [self mineRulerGeometryChanged];
}
- (void)setRuleThickness:(CGFloat)value {
    if (!isfinite(value) || value < 0) mineRaise(NSInvalidArgumentException,@"Invalid ruler thickness");
    _ruleThickness = value;
    [self mineRulerGeometryChanged];
}
- (void)setReservedThicknessForMarkers:(CGFloat)value {
    if (!isfinite(value) || value < 0) mineRaise(NSInvalidArgumentException,@"Invalid marker thickness");
    _reservedThicknessForMarkers = value;
    [self mineRulerGeometryChanged];
}
- (void)setReservedThicknessForAccessoryView:(CGFloat)value {
    if (!isfinite(value) || value < 0) mineRaise(NSInvalidArgumentException,@"Invalid accessory thickness");
    _reservedThicknessForAccessoryView = value;
    [self mineRulerGeometryChanged];
}
- (void)setMeasurementUnits:(NSString *)value {
    @synchronized(NSRulerView.class) {
        if (!rulerUnits[value]) mineRaise(NSInvalidArgumentException,@"Unknown ruler measurement unit");
    }
    if ([_measurementUnits isEqual:value]) return;
    [_measurementUnits release];
    _measurementUnits = [value copy];
    [self invalidateHashMarks];
}
- (void)setOriginOffset:(CGFloat)value {
    if (!isfinite(value)) mineRaise(NSInvalidArgumentException,@"Invalid ruler origin");
    _originOffset = value;
    [self invalidateHashMarks];
}
- (void)setMarkers:(NSArray *)markers {
    if (_markers == markers) return;
    NSArray *copy = [markers copy];
    [_markers release];
    _markers = copy;
    for (id<MineRulerMarkerDrawing> marker in markers)
        _reservedThicknessForMarkers = fmax(_reservedThicknessForMarkers,marker.thicknessRequiredInRuler);
    [self mineRulerGeometryChanged];
}
- (void)addMarker:(NSRulerMarker *)marker {
    if (!marker || [_markers containsObject:marker]) return;
    NSMutableArray *markers = [NSMutableArray arrayWithArray:_markers ?: @[]];
    [markers addObject:marker];
    self.markers = markers;
}
- (void)removeMarker:(NSRulerMarker *)marker {
    if (![_markers containsObject:marker]) return;
    NSMutableArray *markers = [[_markers mutableCopy] autorelease];
    [markers removeObject:marker];
    self.markers = markers;
}
- (void)setAccessoryView:(NSView *)view {
    if (_accessoryView == view) return;
    [view retain];
    [_accessoryView removeFromSuperview];
    [_accessoryView release];
    _accessoryView = view;
    if (view) [self addSubview:view];
    [self mineRulerGeometryChanged];
}
- (void)layout {
    [super layout];
    if (!_accessoryView) return;
    NSRect bounds = self.bounds, frame = _accessoryView.frame;
    if (_orientation == NSHorizontalRuler) {
        frame.origin = NSMakePoint(NSMinX(bounds),self.baselineLocation + .5*(self.requiredThickness-self.baselineLocation-NSHeight(frame)));
        frame.size.width = NSWidth(bounds);
    } else {
        frame.origin = NSMakePoint(self.baselineLocation + .5*(self.requiredThickness-self.baselineLocation-NSWidth(frame)),NSMinY(bounds));
        frame.size.height = NSHeight(bounds);
    }
    _accessoryView.frame = frame;
}
- (void)invalidateHashMarks { self.needsDisplay = YES; }
- (void)drawHashMarksAndLabelsInRect:(NSRect)rect {
    NSView *document = _scrollView.documentView;
    if (!document) return;
    NSDictionary *unit;
    @synchronized(NSRulerView.class) { unit = [[rulerUnits[_measurementUnits] retain] autorelease]; }
    BOOL horizontal = _orientation == NSHorizontalRuler;
    NSPoint origin = document.bounds.origin;
    if (horizontal) origin.x += _originOffset; else origin.y += _originOffset;
    NSPoint end = origin;
    if (horizontal) end.x += 1; else end.y += 1;
    origin = [self convertPoint:origin fromView:document];
    end = [self convertPoint:end fromView:document];
    CGFloat zero = horizontal ? origin.x : origin.y;
    CGFloat scale = horizontal ? end.x-origin.x : end.y-origin.y;
    CGFloat points = [unit[@"points"] doubleValue], major = 1;
    CGFloat pixels = fabs(scale)*points;
    if (!isfinite(pixels) || pixels <= 0) return;
    NSArray *up = unit[@"up"], *down = unit[@"down"];
    for (NSUInteger i=0; pixels*major < 40 && i<64; ++i) major *= [up[i%up.count] doubleValue];
    for (NSUInteger i=0; pixels*major > 120 && i<64; ++i) major *= [down[i%down.count] doubleValue];
    CGFloat step = scale*points*major/10;
    if (!isfinite(step) || !step) return;
    CGFloat first = horizontal ? NSMinX(rect) : NSMinY(rect), last = horizontal ? NSMaxX(rect) : NSMaxY(rect);
    double low = fmin((first-zero)/step,(last-zero)/step), high = fmax((first-zero)/step,(last-zero)/step);
    double start = floor(low), stop = ceil(high);
    if (!isfinite(start) || !isfinite(stop) || stop-start > 4096 || start+1 == start) return;
    CGFloat baseline = self.baselineLocation;
    NSDictionary *attributes = @{NSFontAttributeName:[NSFont systemFontOfSize:9],NSForegroundColorAttributeName:NSColor.secondaryLabelColor};
    [NSColor.secondaryLabelColor setFill];
    for (double tick=start; tick<=stop; ++tick) {
        CGFloat position = zero+tick*step;
        BOOL majorTick = fmod(fabs(tick),10) == 0;
        CGFloat length = majorTick ? _ruleThickness : 4;
        NSRect mark = horizontal ? NSMakeRect(position,baseline-length,1,length) : NSMakeRect(baseline-length,position,length,1);
        NSRectFill(mark);
        if (majorTick) {
            NSString *label = [NSString stringWithFormat:@"%g",tick*major/10];
            NSPoint point = horizontal ? NSMakePoint(position+2,baseline-_ruleThickness) : NSMakePoint(0,position+2);
            [label drawAtPoint:point withAttributes:attributes];
        }
    }
}
- (void)drawMarkersInRect:(NSRect)rect {
    for (id<MineRulerMarkerDrawing> marker in _markers) [marker drawRect:rect];
}
- (void)drawRect:(NSRect)rect {
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(rect);
    [self drawHashMarksAndLabelsInRect:rect];
    [self drawMarkersInRect:rect];
    [NSColor.selectedControlColor setFill];
    for (NSNumber *line in _rulerLines) {
        CGFloat location = line.doubleValue;
        NSRectFill(_orientation == NSHorizontalRuler ? NSMakeRect(location,0,1,NSHeight(self.bounds)) :
                                                      NSMakeRect(0,location,NSWidth(self.bounds),1));
    }
}
- (BOOL)trackMarker:(NSRulerMarker *)marker withMouseEvent:(NSEvent *)event {
    return [(id<MineRulerMarkerDrawing>)marker trackMouse:event adding:![_markers containsObject:marker]];
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    for (id<MineRulerMarkerDrawing> marker in _markers.reverseObjectEnumerator)
        if (NSPointInRect(point,marker.imageRectInRuler)) { [self trackMarker:(id)marker withMouseEvent:event]; return; }
    if ([_clientView respondsToSelector:@selector(rulerView:handleMouseDown:)])
        [_clientView rulerView:self handleMouseDown:event];
}
- (void)moveRulerlineFromLocation:(CGFloat)oldLocation toLocation:(CGFloat)newLocation {
    if (isfinite(oldLocation) && oldLocation >= 0) [_rulerLines removeObject:@(oldLocation)];
    if (isfinite(newLocation) && newLocation >= 0) [_rulerLines addObject:@(newLocation)];
    self.needsDisplay = YES;
}
- (void)dealloc {
    [_measurementUnits release]; [_markers release]; [_accessoryView release]; [_rulerLines release];
    [super dealloc];
}
@end
