/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSNotification.h>
#import <Foundation/NSArray.h>
typedef NSUInteger NSPostingStyle;
enum {NSPostWhenIdle=1,NSPostASAP=2,NSPostNow=3};
typedef NSUInteger NSNotificationCoalescing;
enum {NSNotificationNoCoalescing=0,NSNotificationCoalescingOnName=1,NSNotificationCoalescingOnSender=2};
@interface NSNotificationQueue : NSObject
+ (NSNotificationQueue *)defaultQueue;
- (instancetype)initWithNotificationCenter:(NSNotificationCenter *)center;
- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)style;
- (void)enqueueNotification:(NSNotification *)notification postingStyle:(NSPostingStyle)style coalesceMask:(NSNotificationCoalescing)mask forModes:(NSArray<NSString *> *)modes;
- (void)dequeueNotificationsMatching:(NSNotification *)notification coalesceMask:(NSUInteger)mask;
@end
