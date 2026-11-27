/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
typedef NSUInteger NSHapticFeedbackPattern;
enum { NSHapticFeedbackPatternGeneric=0,NSHapticFeedbackPatternAlignment=1,NSHapticFeedbackPatternLevelChange=2 };
typedef NSUInteger NSHapticFeedbackPerformanceTime;
enum { NSHapticFeedbackPerformanceTimeDefault=0,NSHapticFeedbackPerformanceTimeNow=1,NSHapticFeedbackPerformanceTimeDrawCompleted=2 };
@protocol NSHapticFeedbackPerformer <NSObject>
- (void)performFeedbackPattern:(NSHapticFeedbackPattern)pattern performanceTime:(NSHapticFeedbackPerformanceTime)time;
@end
@interface NSHapticFeedbackManager : NSObject
+ (id<NSHapticFeedbackPerformer>)defaultPerformer;
@end

typedef NSInteger NSPressureBehavior;
enum { NSPressureBehaviorUnknown=-1,NSPressureBehaviorPrimaryDefault=0,NSPressureBehaviorPrimaryClick=1,
       NSPressureBehaviorPrimaryGeneric=2,NSPressureBehaviorPrimaryAccelerator=3,
       NSPressureBehaviorPrimaryDeepClick=5,NSPressureBehaviorPrimaryDeepDrag=6 };
@interface NSPressureConfiguration : NSObject <NSCopying>
- (instancetype)initWithPressureBehavior:(NSPressureBehavior)behavior;
@property(readonly) NSPressureBehavior pressureBehavior;
- (void)set;
@end
