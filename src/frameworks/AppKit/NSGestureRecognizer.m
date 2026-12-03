/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineGestures.h"
#import <objc/runtime.h>
#include <math.h>

static BOOL mouseDown(NSEvent *event) {
    return event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown || event.type == NSEventTypeOtherMouseDown;
}
static BOOL mouseUp(NSEvent *event) {
    return event.type == NSEventTypeLeftMouseUp || event.type == NSEventTypeRightMouseUp || event.type == NSEventTypeOtherMouseUp;
}
static NSUInteger button(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseDragged: case NSEventTypeLeftMouseUp: return 0;
        case NSEventTypeRightMouseDown: case NSEventTypeRightMouseDragged: case NSEventTypeRightMouseUp: return 1;
        default: return event.buttonNumber >= 2 && event.buttonNumber < 64 ? event.buttonNumber : 2;
    }
}
static BOOL buttonMatches(NSUInteger mask,NSEvent *event) { return (mask & (1UL << button(event))) != 0; }
static BOOL recognized(NSGestureRecognizer *recognizer) {
    return recognizer.state >= NSGestureRecognizerStateBegan && recognizer.state <= NSGestureRecognizerStateEnded;
}
static BOOL finished(NSGestureRecognizer *recognizer) { return recognizer.state >= NSGestureRecognizerStateEnded; }

@interface NSGestureRecognizer ()
- (void)mineSetView:(NSView *)view;
- (void)mineBeginSequence;
- (BOOL)mineHandlesEvent:(NSEvent *)event;
- (BOOL)mineDelaysButton:(NSUInteger)button;
- (void)mineObservePointer:(NSEvent *)event;
- (void)mineDeliver:(NSEvent *)event;
- (void)mineTrackSequence:(MineGestureSequence *)sequence;
- (BOOL)mineRequiresFailureOf:(NSGestureRecognizer *)other;
- (void)mineResolvePending;
- (void)mineMarkFailed;
@end
@interface MineGestureSequence (MineState)
- (NSGestureRecognizerState)mineDecisionFor:(NSGestureRecognizer *)recognizer
                                     state:(NSGestureRecognizerState)state wait:(BOOL *)wait;
@end

@implementation NSGestureRecognizer {
    __weak NSView *_view;
    __weak MineGestureSequence *_sequence;
    NSPoint _windowPoint;
    NSGestureRecognizerState _pending;
    NSHashTable *_dependencies;
}
@synthesize enabled = _enabled, state = _state;
- (instancetype)init { return [self initWithTarget:nil action:NULL]; }
- (instancetype)initWithTarget:(id)target action:(SEL)action {
    if ((self = [super init])) { _enabled = YES; _target = target; _action = action; }
    return self;
}
- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    if (!enabled && (_state == NSGestureRecognizerStateBegan || _state == NSGestureRecognizerStateChanged))
        self.state = NSGestureRecognizerStateCancelled;
    _enabled = enabled;
    [self mineBeginSequence];
}
- (NSView *)view { return _view; }
- (void)mineSetView:(NSView *)view {
    if (_view == view) return;
    if (recognized(self) && !finished(self)) self.state = NSGestureRecognizerStateCancelled;
    [self mineBeginSequence]; _view = view;
}
- (void)mineTrackSequence:(MineGestureSequence *)sequence { _sequence = sequence; }
- (void)mineBeginSequence {
    _state = _pending = NSGestureRecognizerStatePossible;
    [self reset];
}
- (BOOL)mineHandlesEvent:(NSEvent *)event { return YES; }
- (BOOL)mineDelaysButton:(NSUInteger)number {
    return number == 0 ? self.delaysPrimaryMouseButtonEvents : number == 1 ? self.delaysSecondaryMouseButtonEvents : self.delaysOtherMouseButtonEvents;
}
- (void)mineObservePointer:(NSEvent *)event { _windowPoint = event.locationInWindow; }
- (NSPoint)locationInView:(NSView *)view { return view ? [view convertPoint:_windowPoint fromView:nil] : _windowPoint; }
- (void)requireGestureRecognizerToFail:(NSGestureRecognizer *)other {
    if (!other || other == self) return;
    if (!_dependencies) _dependencies = [[NSHashTable weakObjectsHashTable] retain];
    [_dependencies addObject:other];
}
- (BOOL)mineRequiresFailureOf:(NSGestureRecognizer *)other {
    return [_dependencies containsObject:other] ||
        ([_delegate respondsToSelector:@selector(gestureRecognizer:shouldRequireFailureOfGestureRecognizer:)] &&
         [_delegate gestureRecognizer:self shouldRequireFailureOfGestureRecognizer:other]) ||
        ([other.delegate respondsToSelector:@selector(gestureRecognizer:shouldBeRequiredToFailByGestureRecognizer:)] &&
         [other.delegate gestureRecognizer:other shouldBeRequiredToFailByGestureRecognizer:self]);
}
- (void)setState:(NSGestureRecognizerState)state {
    if (!_enabled || finished(self) || state < NSGestureRecognizerStatePossible || state > NSGestureRecognizerStateFailed) return;
    if (state == NSGestureRecognizerStatePossible) { [self mineBeginSequence]; return; }
    if (_state == NSGestureRecognizerStatePossible && (state == NSGestureRecognizerStateBegan || state == NSGestureRecognizerStateEnded)) {
        BOOL wait = NO;
        MineGestureSequence *sequence = _sequence;
        if (sequence) state = [sequence mineDecisionFor:self state:state wait:&wait];
        if (wait) { _pending = state; return; }
        if (state != NSGestureRecognizerStateFailed && [_delegate respondsToSelector:@selector(gestureRecognizerShouldBegin:)] &&
            ![_delegate gestureRecognizerShouldBegin:self]) state = NSGestureRecognizerStateFailed;
    }
    _state = state;
    _pending = NSGestureRecognizerStatePossible;
    if (state != NSGestureRecognizerStateFailed && _action) {
        id target = _target;
        if (target && [target respondsToSelector:_action]) {
            void (*invoke)(id,SEL,id) = (void (*)(id,SEL,id))[target methodForSelector:_action];
            invoke(target,_action,self);
        } else if (!target) [NSApp sendAction:_action to:nil from:self];
    }
}
- (void)mineResolvePending {
    NSGestureRecognizerState pending = _pending;
    if (pending != NSGestureRecognizerStatePossible && _state == NSGestureRecognizerStatePossible) self.state = pending;
}
- (void)mineMarkFailed { _state = NSGestureRecognizerStateFailed; _pending = NSGestureRecognizerStatePossible; }
- (void)mineDeliver:(NSEvent *)event {
    [self mineObservePointer:event];
    switch (event.type) {
        case NSEventTypePressure: [self pressureChangeWithEvent:event]; break;
        case NSEventTypeLeftMouseDown: [self mouseDown:event]; break;
        case NSEventTypeLeftMouseDragged: [self mouseDragged:event]; break;
        case NSEventTypeLeftMouseUp: [self mouseUp:event]; break;
        case NSEventTypeRightMouseDown: [self rightMouseDown:event]; break;
        case NSEventTypeRightMouseDragged: [self rightMouseDragged:event]; break;
        case NSEventTypeRightMouseUp: [self rightMouseUp:event]; break;
        case NSEventTypeOtherMouseDown: [self otherMouseDown:event]; break;
        case NSEventTypeOtherMouseDragged: [self otherMouseDragged:event]; break;
        case NSEventTypeOtherMouseUp: [self otherMouseUp:event]; break;
    }
}
- (void)reset {}
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {}
- (void)mouseDragged:(NSEvent *)event {}
- (void)rightMouseDown:(NSEvent *)event { [self mouseDown:event]; }
- (void)rightMouseUp:(NSEvent *)event { [self mouseUp:event]; }
- (void)rightMouseDragged:(NSEvent *)event { [self mouseDragged:event]; }
- (void)otherMouseDown:(NSEvent *)event { [self mouseDown:event]; }
- (void)otherMouseUp:(NSEvent *)event { [self mouseUp:event]; }
- (void)otherMouseDragged:(NSEvent *)event { [self mouseDragged:event]; }
- (void)keyDown:(NSEvent *)event {}
- (void)keyUp:(NSEvent *)event {}
- (void)pressureChangeWithEvent:(NSEvent *)event {}
- (instancetype)initWithCoder:(NSCoder *)coder {
    id target = [coder decodeObjectForKey:@"NSTarget"];
    NSString *action = [coder decodeObjectForKey:@"NSAction"];
    if ((self = [self initWithTarget:target action:action.length ? NSSelectorFromString(action) : NULL])) {
        self.delegate = [coder decodeObjectForKey:@"NSDelegate"];
        self.name = [coder decodeObjectForKey:@"NSName"];
        if ([coder containsValueForKey:@"NSEnabled"]) self.enabled = [coder decodeBoolForKey:@"NSEnabled"];
        if ([coder containsValueForKey:@"NSDelaysPrimaryMouseButtonEvents"]) self.delaysPrimaryMouseButtonEvents = [coder decodeBoolForKey:@"NSDelaysPrimaryMouseButtonEvents"];
        if ([coder containsValueForKey:@"NSDelaysSecondaryMouseButtonEvents"]) self.delaysSecondaryMouseButtonEvents = [coder decodeBoolForKey:@"NSDelaysSecondaryMouseButtonEvents"];
        if ([coder containsValueForKey:@"NSDelaysOtherMouseButtonEvents"]) self.delaysOtherMouseButtonEvents = [coder decodeBoolForKey:@"NSDelaysOtherMouseButtonEvents"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeConditionalObject:_target forKey:@"NSTarget"];
    [coder encodeConditionalObject:_delegate forKey:@"NSDelegate"];
    if (_action) [coder encodeObject:NSStringFromSelector(_action) forKey:@"NSAction"];
    [coder encodeObject:_name forKey:@"NSName"];
    [coder encodeBool:_enabled forKey:@"NSEnabled"];
    [coder encodeBool:self.delaysPrimaryMouseButtonEvents forKey:@"NSDelaysPrimaryMouseButtonEvents"];
    [coder encodeBool:self.delaysSecondaryMouseButtonEvents forKey:@"NSDelaysSecondaryMouseButtonEvents"];
    [coder encodeBool:self.delaysOtherMouseButtonEvents forKey:@"NSDelaysOtherMouseButtonEvents"];
}
- (void)dealloc { [_dependencies release]; [_name release]; [_pressureConfiguration release]; [super dealloc]; }
@end

static void delayButtons(NSGestureRecognizer *recognizer, NSUInteger mask) {
    recognizer.delaysPrimaryMouseButtonEvents = (mask & 1) != 0;
    recognizer.delaysSecondaryMouseButtonEvents = (mask & 2) != 0;
    recognizer.delaysOtherMouseButtonEvents = (mask & ~3UL) != 0;
}

@implementation NSClickGestureRecognizer {
    NSPoint _down;
    BOOL _tracking;
}
- (instancetype)initWithTarget:(id)target action:(SEL)action {
    if ((self = [super initWithTarget:target action:action])) {
        _numberOfClicksRequired = _numberOfTouchesRequired = 1;
        self.buttonMask = 1;
    }
    return self;
}
- (void)setButtonMask:(NSUInteger)mask { _buttonMask = mask; delayButtons(self,mask); }
- (BOOL)mineHandlesEvent:(NSEvent *)event {
    return _numberOfTouchesRequired == 1 && buttonMatches(_buttonMask,event) && event.clickCount >= _numberOfClicksRequired;
}
- (void)reset { _tracking = NO; }
- (void)mouseDown:(NSEvent *)event { _down = event.locationInWindow; _tracking = YES; }
- (void)mouseDragged:(NSEvent *)event {
    NSPoint point = event.locationInWindow;
    if (hypot(point.x-_down.x,point.y-_down.y)>4) self.state = NSGestureRecognizerStateFailed;
}
- (void)mouseUp:(NSEvent *)event {
    if (!_tracking) return;
    [self mouseDragged:event];
    if (!finished(self)) self.state = NSGestureRecognizerStateEnded;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSButtonMask"]) self.buttonMask = [coder decodeIntegerForKey:@"NSButtonMask"];
        if ([coder containsValueForKey:@"NSNumberOfClicksRequired"]) self.numberOfClicksRequired = [coder decodeIntegerForKey:@"NSNumberOfClicksRequired"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeInteger:_buttonMask forKey:@"NSButtonMask"];
    [coder encodeInteger:_numberOfClicksRequired forKey:@"NSNumberOfClicksRequired"];
}
@end

@implementation NSPanGestureRecognizer {
    NSPoint _start, _latest, _velocity;
    NSTimeInterval _timestamp;
    BOOL _tracking;
}
- (instancetype)initWithTarget:(id)target action:(SEL)action {
    if ((self = [super initWithTarget:target action:action])) { _numberOfTouchesRequired = 1; self.buttonMask = 1; }
    return self;
}
- (void)setButtonMask:(NSUInteger)mask { _buttonMask = mask; delayButtons(self,mask); }
- (BOOL)mineHandlesEvent:(NSEvent *)event { return _numberOfTouchesRequired == 1 && buttonMatches(_buttonMask,event); }
- (void)reset { _tracking = NO; _velocity = NSZeroPoint; }
- (void)mouseDown:(NSEvent *)event {
    _tracking = YES; _start = _latest = event.locationInWindow; _timestamp = event.timestamp;
}
- (void)mouseDragged:(NSEvent *)event {
    if (!_tracking) return;
    NSPoint point = event.locationInWindow;
    double seconds = event.timestamp-_timestamp;
    if (seconds > 0) _velocity = NSMakePoint((point.x-_latest.x)/seconds,(point.y-_latest.y)/seconds);
    _latest = point; _timestamp = event.timestamp;
    if (self.state == NSGestureRecognizerStatePossible) {
        if (hypot(point.x-_start.x,point.y-_start.y) >= 3) self.state = NSGestureRecognizerStateBegan;
    } else if (!finished(self)) self.state = NSGestureRecognizerStateChanged;
}
- (void)mouseUp:(NSEvent *)event {
    _latest = event.locationInWindow; _tracking = NO;
    self.state = recognized(self) ? NSGestureRecognizerStateEnded : NSGestureRecognizerStateFailed;
}
- (NSPoint)translationInView:(NSView *)view {
    NSPoint start = view ? [view convertPoint:_start fromView:nil] : _start;
    NSPoint end = view ? [view convertPoint:_latest fromView:nil] : _latest;
    return NSMakePoint(end.x-start.x,end.y-start.y);
}
- (void)setTranslation:(NSPoint)translation inView:(NSView *)view {
    NSPoint end = view ? [view convertPoint:_latest fromView:nil] : _latest;
    NSPoint start = NSMakePoint(end.x-translation.x,end.y-translation.y);
    _start = view ? [view convertPoint:start toView:nil] : start;
    _velocity = NSZeroPoint;
}
- (NSPoint)velocityInView:(NSView *)view {
    if (!view) return _velocity;
    NSPoint start = [view convertPoint:NSZeroPoint fromView:nil], end = [view convertPoint:_velocity fromView:nil];
    return NSMakePoint(end.x-start.x,end.y-start.y);
}
@end

@implementation NSPressGestureRecognizer {
    NSPoint _down;
    NSTimer *_timer;
}
- (instancetype)initWithTarget:(id)target action:(SEL)action {
    if ((self = [super initWithTarget:target action:action])) {
        _numberOfTouchesRequired = 1; _minimumPressDuration = .5; _allowableMovement = 10; self.buttonMask = 1;
    }
    return self;
}
- (void)setButtonMask:(NSUInteger)mask { _buttonMask = mask; delayButtons(self,mask); }
- (BOOL)mineHandlesEvent:(NSEvent *)event { return _numberOfTouchesRequired == 1 && buttonMatches(_buttonMask,event); }
- (void)reset { [_timer invalidate]; [_timer release]; _timer = nil; }
- (void)mineRecognizePress:(NSTimer *)timer {
    if (_timer != timer) return;
    [self reset];
    if (self.state == NSGestureRecognizerStatePossible && self.view.window) self.state = NSGestureRecognizerStateBegan;
}
- (void)mouseDown:(NSEvent *)event {
    _down = event.locationInWindow;
    if (_minimumPressDuration <= 0) { self.state = NSGestureRecognizerStateBegan; return; }
    _timer = [[NSTimer timerWithTimeInterval:_minimumPressDuration target:self selector:@selector(mineRecognizePress:)
                                   userInfo:nil repeats:NO] retain];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint p = event.locationInWindow;
    if (self.state == NSGestureRecognizerStatePossible && hypot(p.x-_down.x,p.y-_down.y)>_allowableMovement) {
        [self reset]; self.state = NSGestureRecognizerStateFailed;
    } else if (recognized(self)) self.state = NSGestureRecognizerStateChanged;
}
- (void)mouseUp:(NSEvent *)event {
    [self reset];
    self.state = recognized(self) ? NSGestureRecognizerStateEnded : NSGestureRecognizerStateFailed;
}
- (void)dealloc { [self reset]; [super dealloc]; }
@end

@implementation MineGestureSequence {
    NSArray *_recognizers;
    NSMutableArray *_delayed;
    NSUInteger _button;
    BOOL _consumed;
}
- (instancetype)initWithView:(NSView *)view initialEvent:(NSEvent *)event {
    if (!view || !mouseDown(event)) { [self release]; return nil; }
    if ((self = [super init])) {
        _button = button(event);
        NSMutableArray *recognizers = [NSMutableArray array];
        for (NSView *ancestor = view; ancestor; ancestor = ancestor.superview) {
            for (NSGestureRecognizer *recognizer in ancestor.gestureRecognizers) {
                if (!recognizer.enabled || ![recognizer mineHandlesEvent:event]) continue;
                id<NSGestureRecognizerDelegate> delegate = recognizer.delegate;
                if ([delegate respondsToSelector:@selector(gestureRecognizer:shouldAttemptToRecognizeWithEvent:)] &&
                    ![delegate gestureRecognizer:recognizer shouldAttemptToRecognizeWithEvent:event]) continue;
                [recognizer mineBeginSequence]; [recognizer mineTrackSequence:self];
                [recognizers addObject:recognizer];
            }
        }
        if (!recognizers.count) { [self release]; return nil; }
        _recognizers = [recognizers copy]; _delayed = [NSMutableArray new];
    }
    return self;
}
- (NSGestureRecognizerState)mineDecisionFor:(NSGestureRecognizer *)recognizer
                                     state:(NSGestureRecognizerState)state wait:(BOOL *)wait {
    for (NSGestureRecognizer *other in _recognizers) {
        if (other == recognizer || !other.enabled || !other.view) continue;
        if ([recognizer mineRequiresFailureOf:other]) {
            if (recognized(other)) return NSGestureRecognizerStateFailed;
            if (!finished(other)) { *wait = YES; return state; }
            continue;
        }
        if (!recognized(other)) continue;
        id<NSGestureRecognizerDelegate> first = recognizer.delegate, second = other.delegate;
        SEL simultaneous = @selector(gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:);
        if (([first respondsToSelector:simultaneous] && [first gestureRecognizer:recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:other]) ||
            ([second respondsToSelector:simultaneous] && [second gestureRecognizer:other shouldRecognizeSimultaneouslyWithGestureRecognizer:recognizer])) continue;
        return NSGestureRecognizerStateFailed;
    }
    return state;
}
- (BOOL)handleEvent:(NSEvent *)event replay:(void (^)(NSEvent *))replay {
    for (NSGestureRecognizer *recognizer in _recognizers)
        if (!finished(recognizer) && recognizer.enabled && recognizer.view) [recognizer mineDeliver:event];
    for (NSGestureRecognizer *recognizer in _recognizers) [recognizer mineResolvePending];
    if (mouseUp(event)) {
        // A custom recognizer which ignored mouse-up cannot keep the ordinary
        // responder events indefinitely. Resolve dependencies once more.
        for (NSGestureRecognizer *recognizer in _recognizers)
            if (!finished(recognizer) && !recognized(recognizer)) [recognizer mineMarkFailed];
    }
    BOOL waiting = NO;
    for (NSGestureRecognizer *recognizer in _recognizers) {
        if (!recognizer.enabled || !recognizer.view || ![recognizer mineDelaysButton:_button]) continue;
        if (recognized(recognizer)) _consumed = YES;
        else if (!finished(recognizer)) waiting = YES;
    }
    if (_consumed) { [_delayed removeAllObjects]; return YES; }
    if (waiting) { [_delayed addObject:event]; return YES; }
    NSArray *stored = [[_delayed copy] autorelease];
    [_delayed removeAllObjects];
    for (NSEvent *earlier in stored) replay(earlier);
    return NO;
}
- (void)cancel {
    for (NSGestureRecognizer *recognizer in _recognizers) {
        if (recognized(recognizer) && !finished(recognizer)) recognizer.state = NSGestureRecognizerStateCancelled;
        [recognizer mineTrackSequence:nil]; [recognizer mineBeginSequence];
    }
    [_delayed removeAllObjects];
}
- (void)dealloc {
    for (NSGestureRecognizer *recognizer in _recognizers) [recognizer mineTrackSequence:nil];
    [_recognizers release]; [_delayed release]; [super dealloc];
}
@end

@implementation NSView (MineGestureStorage)
static char gesturesKey;
- (NSArray *)gestureRecognizers { return objc_getAssociatedObject(self,&gesturesKey) ?: @[]; }
- (void)setGestureRecognizers:(NSArray *)recognizers {
    for (id recognizer in recognizers)
        if (![recognizer isKindOfClass:NSGestureRecognizer.class]) mineRaise(NSInvalidArgumentException,@"Invalid gesture recognizer");
    NSArray *prior = self.gestureRecognizers;
    for (NSGestureRecognizer *recognizer in prior) if (![recognizers containsObject:recognizer]) [recognizer mineSetView:nil];
    NSMutableArray *unique = [NSMutableArray arrayWithCapacity:recognizers.count];
    for (NSGestureRecognizer *recognizer in recognizers) {
        if ([unique containsObject:recognizer]) continue;
        if (recognizer.view != self) [recognizer.view removeGestureRecognizer:recognizer];
        [recognizer mineSetView:self]; [unique addObject:recognizer];
    }
    objc_setAssociatedObject(self,&gesturesKey,unique.count ? [[unique copy] autorelease] : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)addGestureRecognizer:(NSGestureRecognizer *)recognizer {
    if (!recognizer) mineRaise(NSInvalidArgumentException,@"Missing gesture recognizer");
    self.gestureRecognizers = [self.gestureRecognizers arrayByAddingObject:recognizer];
}
- (void)removeGestureRecognizer:(NSGestureRecognizer *)recognizer {
    NSMutableArray *remaining = [[self.gestureRecognizers mutableCopy] autorelease];
    [remaining removeObjectIdenticalTo:recognizer]; self.gestureRecognizers = remaining;
}
@end

@implementation NSMagnificationGestureRecognizer
@end
