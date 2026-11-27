/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
typedef NSInteger NSTickMarkPosition;
enum {
    NSTickMarkPositionBelow = 0,
    NSTickMarkPositionAbove = 1,
    NSTickMarkPositionLeading = 0,
    NSTickMarkPositionTrailing = 1
};
@interface NSSliderCell : NSActionCell
@property(nonatomic) double minValue, maxValue, altIncrementValue;
@property(nonatomic) NSInteger numberOfTickMarks;
@property NSTickMarkPosition tickMarkPosition;
@property(nonatomic) BOOL allowsTickMarkValuesOnly;
@property(getter=isVertical) BOOL vertical;
@property(readonly) CGFloat knobThickness;
@property(readonly) NSRect trackRect;
- (NSRect)barRectFlipped:(BOOL)flipped;
- (NSRect)knobRectFlipped:(BOOL)flipped;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (double)tickMarkValueAtIndex:(NSInteger)index;
- (double)closestTickMarkValueToValue:(double)value;
- (void)drawBarInside:(NSRect)rect flipped:(BOOL)flipped;
- (void)drawKnob:(NSRect)rect;
- (void)drawKnob;
- (BOOL)startTrackingAt:(NSPoint)start inView:(NSView *)view;
- (void)stopTracking:(NSPoint)last at:(NSPoint)stop inView:(NSView *)view mouseIsUp:(BOOL)up;
@end
@interface NSSlider : NSControl
@property(nonatomic) double minValue, maxValue, altIncrementValue;
@property(nonatomic) NSInteger numberOfTickMarks;
@property NSTickMarkPosition tickMarkPosition;
@property(nonatomic) BOOL allowsTickMarkValuesOnly;
@property(getter=isVertical) BOOL vertical;
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index;
- (double)tickMarkValueAtIndex:(NSInteger)index;
- (double)closestTickMarkValueToValue:(double)value;
@end
