/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <Foundation/NSArray.h>
@class NSScrollView, NSRulerMarker;
typedef NSUInteger NSRulerOrientation;
enum { NSHorizontalRuler=0, NSVerticalRuler=1 };
typedef NSString *NSRulerViewUnitName;
FOUNDATION_EXPORT NSRulerViewUnitName const NSRulerViewUnitInches, NSRulerViewUnitCentimeters,
    NSRulerViewUnitPoints, NSRulerViewUnitPicas;
@interface NSRulerView : NSView
+ (void)registerUnitWithName:(NSRulerViewUnitName)name abbreviation:(NSString *)abbreviation
 unitToPointsConversionFactor:(CGFloat)factor stepUpCycle:(NSArray<NSNumber *> *)stepUp
               stepDownCycle:(NSArray<NSNumber *> *)stepDown;
- (instancetype)initWithScrollView:(NSScrollView *)scrollView orientation:(NSRulerOrientation)orientation;
@property(nonatomic,weak) NSScrollView *scrollView;
@property(nonatomic) NSRulerOrientation orientation;
@property(readonly) CGFloat baselineLocation, requiredThickness;
@property(nonatomic) CGFloat ruleThickness, reservedThicknessForMarkers, reservedThicknessForAccessoryView;
@property(nonatomic,copy) NSRulerViewUnitName measurementUnits;
@property(nonatomic) CGFloat originOffset;
@property(nonatomic,weak) NSView *clientView;
@property(nonatomic,copy) NSArray<NSRulerMarker *> *markers;
@property(nonatomic,retain) NSView *accessoryView;
- (void)addMarker:(NSRulerMarker *)marker;
- (void)removeMarker:(NSRulerMarker *)marker;
- (BOOL)trackMarker:(NSRulerMarker *)marker withMouseEvent:(NSEvent *)event;
- (void)moveRulerlineFromLocation:(CGFloat)oldLocation toLocation:(CGFloat)newLocation;
- (void)invalidateHashMarks;
- (void)drawHashMarksAndLabelsInRect:(NSRect)rect;
- (void)drawMarkersInRect:(NSRect)rect;
@end
@interface NSView (NSRulerMarkerClientViewDelegation)
- (void)rulerView:(NSRulerView *)ruler handleMouseDown:(NSEvent *)event;
@end
