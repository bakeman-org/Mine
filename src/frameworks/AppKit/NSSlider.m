/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <objc/runtime.h>
#include <math.h>
#include <stdio.h>
static double clamp(double v, double lo, double hi) {
    return isnan(v) || v < lo ? lo : v > hi ? hi : v;
}
@implementation NSSliderCell {
  @protected
    NSRect _trackRect;
  @private
    BOOL _hasTrackRect;
}
- (NSEventMask)mineContinuousActionMask { return NSEventMaskFromType(NSEventTypeLeftMouseDragged); }
@synthesize vertical = _vertical;
- (instancetype)init {
    if ((self = [super init])) {
        _maxValue = 1;
        self.doubleValue = 0;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) {
        if ([c containsValueForKey:@"NSMinValue"])
            self.minValue = [c decodeDoubleForKey:@"NSMinValue"];
        if ([c containsValueForKey:@"NSMaxValue"])
            self.maxValue = [c decodeDoubleForKey:@"NSMaxValue"];
        if ([c containsValueForKey:@"NSAltIncValue"])
            self.altIncrementValue = [c decodeDoubleForKey:@"NSAltIncValue"];
        self.numberOfTickMarks = [c decodeIntegerForKey:@"NSNumberOfTickMarks"];
        self.vertical = [c decodeBoolForKey:@"NSVertical"];
        self.tickMarkPosition = [c decodeIntegerForKey:@"NSTickMarkPosition"];
        self.allowsTickMarkValuesOnly = [c decodeBoolForKey:@"NSAllowsTickMarkValuesOnly"];
        self.doubleValue = [c decodeDoubleForKey:@"NSValue"];
    }
    return self;
}
- (void)setMinValue:(double)n {
    if (isnan(n))
        return;
    _minValue = n;
    if (_maxValue < n)
        _maxValue = n;
    self.doubleValue = self.doubleValue;
}
- (void)setMaxValue:(double)n {
    if (isnan(n))
        return;
    _maxValue = n;
    if (_minValue > n)
        _minValue = n;
    self.doubleValue = self.doubleValue;
}
- (void)setNumberOfTickMarks:(NSInteger)n {
    NSInteger previous = _numberOfTickMarks;
    _numberOfTickMarks = n < 0 ? 0 : n;
    self.doubleValue = self.doubleValue;
    if (previous != _numberOfTickMarks) {
        [self.controlView invalidateIntrinsicContentSize];
        [self.controlView setNeedsDisplay:YES];
    }
}
- (void)setVertical:(BOOL)value {
    if (__atomic_exchange_n(&_vertical, value, __ATOMIC_SEQ_CST) == value) return;
    [self.controlView invalidateIntrinsicContentSize];
    [self.controlView setNeedsDisplay:YES];
}
- (BOOL)isVertical { return __atomic_load_n(&_vertical, __ATOMIC_SEQ_CST); }
- (void)setAllowsTickMarkValuesOnly:(BOOL)b {
    _allowsTickMarkValuesOnly = b;
    self.doubleValue = self.doubleValue;
}
- (BOOL)mineObjectValueAffectsIntrinsicContentSizeFrom:(id)previousValue {
    // The stock slider's thickness is independent of the current position.
    // A custom intrinsic-size implementation can still depend on the value.
    NSView *view = self.controlView;
    if (!view)
        return NO;
    SEL getter = @selector(intrinsicContentSize);
    return class_getMethodImplementation(object_getClass(view), getter) !=
           class_getMethodImplementation(NSSlider.class, getter);
}
- (void)setObjectValue:(id)o {
    double v = clamp([o doubleValue], _minValue, _maxValue);
    if (_allowsTickMarkValuesOnly && _numberOfTickMarks)
        v = [self closestTickMarkValueToValue:v];
    [super setObjectValue:@(v)];
}
- (double)tickMarkValueAtIndex:(NSInteger)i {
    if (i < 0 || i >= _numberOfTickMarks)
        mineRaise(NSRangeException, @"Tick index out of range");
    return _numberOfTickMarks == 1
               ? (_minValue + _maxValue) / 2
               : _minValue + (_maxValue - _minValue) * ((double)i / (_numberOfTickMarks - 1));
}
- (double)closestTickMarkValueToValue:(double)v {
    if (!_numberOfTickMarks)
        return v;
    if (_numberOfTickMarks == 1 || _maxValue == _minValue)
        return [self tickMarkValueAtIndex:0];
    return [self tickMarkValueAtIndex:(NSInteger)floor(
                                          .5 + (_numberOfTickMarks - 1) *
                                                   (clamp(v, _minValue, _maxValue) - _minValue) /
                                                   (_maxValue - _minValue))];
}
- (CGFloat)knobThickness {
    return 12;
}
- (NSRect)trackRect {
    // Mine's flat slider has no separate bezel. Tracking includes the knob's
    // entire travel, whereas barRectFlipped: excludes each half-knob end cap.
    return _hasTrackRect ? _trackRect : self.controlView.bounds;
}
- (NSRect)barRectFlipped:(BOOL)flipped {
    NSRect b = self.controlView.bounds;
    double r = self.knobThickness / 2;
    return _vertical ? NSMakeRect(NSMidX(b) - 2, b.origin.y + r, 4,
                                  b.size.height > 2 * r ? b.size.height - 2 * r : 0)
                     : NSMakeRect(b.origin.x + r, NSMidY(b) - 2,
                                  b.size.width > 2 * r ? b.size.width - 2 * r : 0, 4);
}
- (NSPoint)minePoint:(double)value flipped:(BOOL)flip {
    NSRect r = [self barRectFlipped:flip];
    double t = _maxValue == _minValue ? 0 : (value - _minValue) / (_maxValue - _minValue);
    if (_vertical)
        return NSMakePoint(NSMidX(r), r.origin.y + (flip ? 1 - t : t) * r.size.height);
    return NSMakePoint(r.origin.x + t * r.size.width, NSMidY(r));
}
- (NSRect)knobRectFlipped:(BOOL)flip {
    NSPoint p = [self minePoint:self.doubleValue flipped:flip];
    CGFloat n = self.knobThickness;
    return NSMakeRect(p.x - n / 2, p.y - n / 2, n, n);
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)i {
    BOOL flip = self.controlView.isFlipped;
    NSPoint p = [self minePoint:[self tickMarkValueAtIndex:i] flipped:flip];
    if (_vertical)
        return NSMakeRect(p.x + (_tickMarkPosition ? 6 : -10), p.y, 4, 1);
    return NSMakeRect(p.x, p.y + ((!!_tickMarkPosition != !!flip) ? 6 : -10), 1, 4);
}
- (void)drawBarInside:(NSRect)r flipped:(BOOL)flip {
    [NSColor.grayColor setFill];
    NSRectFill(r);
}
- (void)drawKnob:(NSRect)r {
    [(self.enabled ? NSColor.whiteColor : NSColor.lightGrayColor) setFill];
    NSRectFill(r);
    [NSColor.darkGrayColor setStroke];
    NSFrameRect(r);
}
- (void)drawKnob {
    [self drawKnob:[self knobRectFlipped:self.controlView.isFlipped]];
}
- (void)drawWithFrame:(NSRect)r inView:(NSView *)v {
    _trackRect = r; _hasTrackRect = YES;
    [self drawBarInside:[self barRectFlipped:v.isFlipped] flipped:v.isFlipped];
    [NSColor.grayColor setFill];
    for (NSInteger i = 0; i < _numberOfTickMarks; i++)
        NSRectFill([self rectOfTickMarkAtIndex:i]);
    [self drawKnob];
}
- (void)mineTrack:(NSPoint)p view:(NSView *)view {
    NSRect r = [self barRectFlipped:view.isFlipped];
    double size = _vertical ? r.size.height : r.size.width;
    if (size <= 0)
        return;
    double t = _vertical ? (p.y - r.origin.y) / size : (p.x - r.origin.x) / size;
    if (_vertical && view.isFlipped)
        t = 1 - t;
    double value = _minValue + clamp(t, 0, 1) * (_maxValue - _minValue);
    if ([view isKindOfClass:NSSlider.class])
        [(NSSlider *)view setDoubleValue:value];
    else
        self.doubleValue = value;
}
- (BOOL)startTrackingAt:(NSPoint)p inView:(NSView *)v {
    if (!self.enabled)
        return NO;
    _trackRect = v.bounds; _hasTrackRect = YES;
    [self mineTrack:p view:v];
    return YES;
}
- (BOOL)continueTracking:(NSPoint)last at:(NSPoint)current inView:(NSView *)view {
    if (!self.enabled) return NO;
    [self mineTrack:current view:view];
    return YES;
}
- (void)stopTracking:(NSPoint)last at:(NSPoint)p inView:(NSView *)view mouseIsUp:(BOOL)up {
    if (self.enabled)
        [self mineTrack:p view:view];
}
- (id)copyWithZone:(NSZone *)zone {
    NSSliderCell *c = [super copyWithZone:zone];
    c.minValue = _minValue;
    c.maxValue = _maxValue;
    c.numberOfTickMarks = _numberOfTickMarks;
    c.allowsTickMarkValuesOnly = _allowsTickMarkValuesOnly;
    c.altIncrementValue = _altIncrementValue;
    c.vertical = _vertical;
    c.tickMarkPosition = _tickMarkPosition;
    c.doubleValue = self.doubleValue;
    return c;
}
@end
@implementation NSSlider {
    BOOL _tracking;
    NSPoint _last;
}
- (BOOL)isFlipped { return YES; }
+ (void)initialize {
    if (self == NSSlider.class)
        [self setCellClass:NSSliderCell.class];
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        self.vertical = f.size.height > f.size.width;
        self.continuous = YES;
    }
    return self;
}
- (NSSliderCell *)mineSlider {
    return (NSSliderCell *)self.cell;
}
#define SLIDER_PROP(T, get, Name, prop)                                                            \
    -(T)get {                                                                                      \
        return self.mineSlider.prop;                                                               \
    }                                                                                              \
    -(void)set##Name : (T)v {                                                                      \
        self.mineSlider.prop = v;                                                                  \
        [self setNeedsDisplay:YES];                                                                \
    }
SLIDER_PROP(double, minValue, MinValue, minValue)
    SLIDER_PROP(double, maxValue, MaxValue, maxValue)
        SLIDER_PROP(double, altIncrementValue, AltIncrementValue, altIncrementValue)
            SLIDER_PROP(NSInteger, numberOfTickMarks, NumberOfTickMarks, numberOfTickMarks)
                SLIDER_PROP(NSTickMarkPosition, tickMarkPosition, TickMarkPosition,
                            tickMarkPosition)
                    SLIDER_PROP(BOOL, allowsTickMarkValuesOnly, AllowsTickMarkValuesOnly,
                                allowsTickMarkValuesOnly)
                        SLIDER_PROP(BOOL, isVertical, Vertical, vertical)
#undef SLIDER_PROP
    - (double)closestTickMarkValueToValue : (double)v {
    return [self.mineSlider closestTickMarkValueToValue:v];
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)i {
    return [self.mineSlider rectOfTickMarkAtIndex:i];
}
- (double)tickMarkValueAtIndex:(NSInteger)i {
    return [self.mineSlider tickMarkValueAtIndex:i];
}
- (void)keyDown:(NSEvent *)event {
    if (!self.enabled) return;
    NSInteger direction;
    BOOL endpoint = NO;
    switch (event.keyCode) {
    case 124: case 126: direction = 1; break;
    case 123: case 125: direction = -1; break;
    case 116: direction = 1; endpoint = YES; break;
    case 121: direction = -1; endpoint = YES; break;
    default: [super keyDown:event]; return;
    }
    // Native public oracle: 5% by default, or the positive alternate increment.
    // The same rule applies to horizontal/vertical and modifier combinations.
    double increment = self.altIncrementValue > 0 ? self.altIncrementValue
        : (self.maxValue - self.minValue) / 20;
    if (self.allowsTickMarkValuesOnly && self.numberOfTickMarks > 1)
        increment = (self.maxValue - self.minValue) / (self.numberOfTickMarks - 1);
    double previous = self.doubleValue;
    self.doubleValue = endpoint ? (direction > 0 ? self.maxValue : self.minValue)
                               : self.doubleValue + direction * increment;
    if (getenv("MINE_TRACE_SLIDER_KEYS"))
        fprintf(stderr,"mine: slider key=%u before=%.17g after=%.17g action=%s target=%s\n",
            event.keyCode,previous,self.doubleValue,NSStringFromSelector(self.action).UTF8String ?: "nil",
            NSStringFromClass([self.target class]).UTF8String ?: "nil");
    [self sendAction:self.action to:self.target];
}
- (void)mouseDown:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    _last = [self convertPoint:e.locationInWindow fromView:nil];
    _tracking = [self.mineSlider startTrackingAt:_last inView:self];
    if (_tracking) [self mineBeginTrackingActions];
    if (_tracking && ([self.cell mineHasExplicitActionMask]
        ? [self.cell mineSendsActionOnType:NSEventTypeLeftMouseDown] : self.continuous))
        [self sendAction:self.action to:self.target];
}
- (void)mouseDragged:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_tracking)
        return;
    NSPoint current = [self convertPoint:e.locationInWindow fromView:nil];
    double old = self.doubleValue;
    _tracking = [self.mineSlider continueTracking:_last at:current inView:self];
    _last = current;
    if (!_tracking) [self mineEndTrackingActions];
    if (([self.cell mineHasExplicitActionMask] ? [self.cell mineSendsActionOnType:NSEventTypeLeftMouseDragged]
                                             : self.continuous) && old != self.doubleValue)
        [self sendAction:self.action to:self.target];
}
- (void)mouseUp:(NSEvent *)e {
    if([self mineHandleIgnoredMultiClick:e])return;
    if (!_tracking)
        return;
    _tracking = NO;
    [self mineEndTrackingActions];
    double old = self.doubleValue;
    [self.mineSlider stopTracking:_last
                               at:[self convertPoint:e.locationInWindow fromView:nil]
                           inView:self
                        mouseIsUp:YES];
    if ([self.cell mineHasExplicitActionMask] ? [self.cell mineSendsActionOnType:NSEventTypeLeftMouseUp]
                                            : (!self.continuous || self.doubleValue != old))
        [self sendAction:self.action to:self.target];
}
- (void)mineTrackingPeriodicAction { if (_tracking) [super mineTrackingPeriodicAction]; }
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if (!window) _tracking=NO;
    [super viewWillMoveToWindow:window];
}
- (NSSize)intrinsicContentSize {
    // Public macOS slider measurements: natural thickness depends on theme
    // size and tick marks, while the travel axis has no intrinsic metric.
    NSUInteger size = self.controlSize;
    if (size != NSControlSizeSmall && size != NSControlSizeMini) size = NSControlSizeRegular;
    const CGFloat plain[] = {15, 13, 12}, horizontalTicks[] = {21, 18, 15}, verticalTicks[] = {22, 18, 15};
    CGFloat thickness = self.numberOfTickMarks > 0
        ? (self.vertical ? verticalTicks[size] : horizontalTicks[size]) : plain[size];
    return self.vertical ? NSMakeSize(thickness, NSViewNoIntrinsicMetric)
                         : NSMakeSize(NSViewNoIntrinsicMetric, thickness);
}
@end
