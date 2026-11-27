/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSAnimation;
typedef float NSAnimationProgress;
typedef NSUInteger NSAnimationCurve;
enum { NSAnimationEaseInOut=0, NSAnimationEaseIn=1, NSAnimationEaseOut=2, NSAnimationLinear=3 };
typedef NSUInteger NSAnimationBlockingMode;
enum { NSAnimationBlocking=0, NSAnimationNonblocking=1, NSAnimationNonblockingThreaded=2 };
typedef NSUInteger NSAnimationEffect;
enum { NSAnimationEffectDisappearingItemDefault = 0, NSAnimationEffectPoof = 10 };
FOUNDATION_EXPORT void NSShowAnimationEffect(NSAnimationEffect effect, NSPoint centerLocation,
    NSSize size, id delegate, SEL didEndSelector, void *contextInfo);
FOUNDATION_EXPORT NSNotificationName const NSAnimationProgressMarkNotification;
FOUNDATION_EXPORT NSString *const NSAnimationProgressMark;
@protocol NSAnimationDelegate <NSObject>
@optional
- (BOOL)animationShouldStart:(NSAnimation *)animation;
- (void)animationDidEnd:(NSAnimation *)animation;
- (void)animationDidStop:(NSAnimation *)animation;
- (float)animation:(NSAnimation *)animation valueForProgress:(NSAnimationProgress)progress;
- (void)animation:(NSAnimation *)animation didReachProgressMark:(NSAnimationProgress)progress;
@end
@interface NSAnimation : NSObject <NSCopying>
- (instancetype)initWithDuration:(NSTimeInterval)duration animationCurve:(NSAnimationCurve)curve;
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic) NSAnimationCurve animationCurve;
@property(nonatomic) NSAnimationBlockingMode animationBlockingMode;
@property(nonatomic) float frameRate;
@property(nonatomic,assign) id<NSAnimationDelegate> delegate;
@property(readonly,getter=isAnimating) BOOL animating;
@property(nonatomic) NSAnimationProgress currentProgress;
@property(readonly) float currentValue;
@property(nonatomic,copy) NSArray<NSNumber *> *progressMarks;
@property(readonly,copy) NSArray<NSRunLoopMode> *runLoopModesForAnimating;
- (void)addProgressMark:(NSAnimationProgress)mark;
- (void)removeProgressMark:(NSAnimationProgress)mark;
- (void)startAnimation;
- (void)stopAnimation;
- (void)startWhenAnimation:(NSAnimation *)animation reachesProgress:(NSAnimationProgress)progress;
- (void)stopWhenAnimation:(NSAnimation *)animation reachesProgress:(NSAnimationProgress)progress;
- (void)clearStartAnimation;
- (void)clearStopAnimation;
@end
