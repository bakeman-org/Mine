/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import <dispatch/dispatch.h>
#import <objc/runtime.h>

@interface MineHapticFeedbackPerformer : NSObject <NSHapticFeedbackPerformer>
@end
@implementation MineHapticFeedbackPerformer
- (void)performFeedbackPattern:(NSHapticFeedbackPattern)pattern performanceTime:(NSHapticFeedbackPerformanceTime)time {
    if (pattern>NSHapticFeedbackPatternLevelChange || time>NSHapticFeedbackPerformanceTimeDrawCompleted) return;
    if (time==NSHapticFeedbackPerformanceTimeNow) { mine_window_haptic_feedback((uint32_t)pattern);return; }
    [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
        mine_window_haptic_feedback((uint32_t)pattern);
    }];
}
@end
@implementation NSHapticFeedbackManager
+ (id<NSHapticFeedbackPerformer>)defaultPerformer {
    static MineHapticFeedbackPerformer *performer;
    static dispatch_once_t once;
    dispatch_once(&once,^{ performer=[MineHapticFeedbackPerformer new]; });
    return performer;
}
@end

static char viewPressureKey;
static NSPressureConfiguration *currentPressureConfiguration;
@implementation NSPressureConfiguration
- (instancetype)init { return [self initWithPressureBehavior:NSPressureBehaviorPrimaryDefault]; }
- (instancetype)initWithPressureBehavior:(NSPressureBehavior)behavior {
    if (behavior<NSPressureBehaviorUnknown || behavior>NSPressureBehaviorPrimaryDeepDrag || behavior==4) {
        [self release];return nil;
    }
    if ((self=[super init])) _pressureBehavior=behavior;
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)set {
    NSEvent *event=NSApp.currentEvent;
    if (NSThread.isMainThread && (event.type==NSEventTypeLeftMouseDown ||
        event.type==NSEventTypeLeftMouseDragged || event.type==NSEventTypePressure)) {
        [self retain];[currentPressureConfiguration release];currentPressureConfiguration=self;
    }
}
@end
void mineResetPressureConfiguration(void) {
    [currentPressureConfiguration release];currentPressureConfiguration=nil;
}
@implementation NSView (MinePressureConfiguration)
- (NSPressureConfiguration *)pressureConfiguration { return objc_getAssociatedObject(self,&viewPressureKey); }
- (void)setPressureConfiguration:(NSPressureConfiguration *)configuration {
    objc_setAssociatedObject(self,&viewPressureKey,configuration,OBJC_ASSOCIATION_COPY_NONATOMIC);
}
@end

@interface NSEvent (MinePressureEvent)
- (NSInteger)stage;
- (CGFloat)stageTransition;
@end
@implementation NSImmediateActionGestureRecognizer
- (void)pressureChangeWithEvent:(NSEvent *)event {
    if (event.type!=NSEventTypePressure || ![event respondsToSelector:@selector(stage)]) return;
    NSPressureConfiguration *configuration=currentPressureConfiguration ?: self.pressureConfiguration ?: self.view.pressureConfiguration;
    NSPressureBehavior behavior=configuration ? configuration.pressureBehavior : NSPressureBehaviorPrimaryDefault;
    if (behavior==NSPressureBehaviorUnknown || behavior==NSPressureBehaviorPrimaryClick ||
        behavior==NSPressureBehaviorPrimaryGeneric || behavior==NSPressureBehaviorPrimaryAccelerator) return;
    NSInteger stage=event.stage;
    if (stage>=2) {
        _animationProgress=1;
        self.state=self.state==NSGestureRecognizerStatePossible ? NSGestureRecognizerStateBegan : NSGestureRecognizerStateChanged;
    } else if (self.state==NSGestureRecognizerStateBegan || self.state==NSGestureRecognizerStateChanged) {
        self.state=NSGestureRecognizerStateEnded;
    } else if (stage==0) {
        self.state=NSGestureRecognizerStateFailed;
    } else if ([event respondsToSelector:@selector(stageTransition)]) {
        _animationProgress=fmax(0,fmin(1,event.stageTransition));
    }
}
- (void)cancel {
    self.state=self.state==NSGestureRecognizerStatePossible ? NSGestureRecognizerStateFailed : NSGestureRecognizerStateCancelled;
}
- (void)reset { _animationProgress=0; }
- (void)mouseUp:(NSEvent *)event {
    if (self.state==NSGestureRecognizerStateBegan || self.state==NSGestureRecognizerStateChanged) self.state=NSGestureRecognizerStateEnded;
    else if (self.state==NSGestureRecognizerStatePossible) self.state=NSGestureRecognizerStateFailed;
}
@end
