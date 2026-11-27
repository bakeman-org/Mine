/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSNotification.h>
typedef NSString *NSDistributedNotificationCenterType;
FOUNDATION_EXPORT NSDistributedNotificationCenterType const NSLocalNotificationCenterType;
typedef NSUInteger NSNotificationSuspensionBehavior, NSDistributedNotificationOptions;
enum {
    NSNotificationSuspensionBehaviorDrop = 1,
    NSNotificationSuspensionBehaviorCoalesce = 2,
    NSNotificationSuspensionBehaviorHold = 3,
    NSNotificationSuspensionBehaviorDeliverImmediately = 4
};
enum {
    NSDistributedNotificationDeliverImmediately = 1,
    NSDistributedNotificationPostToAllSessions = 2,
    NSNotificationDeliverImmediately = NSDistributedNotificationDeliverImmediately,
    NSNotificationPostToAllSessions = NSDistributedNotificationPostToAllSessions
};
@interface NSDistributedNotificationCenter : NSNotificationCenter
+ (NSDistributedNotificationCenter *)defaultCenter;
+ (NSDistributedNotificationCenter *)notificationCenterForType:
    (NSDistributedNotificationCenterType)type;
- (void)addObserver:(id)observer
              selector:(SEL)selector
                  name:(NSNotificationName)name
                object:(NSString *)sender
    suspensionBehavior:(NSNotificationSuspensionBehavior)behavior;
- (void)postNotificationName:(NSNotificationName)name
                      object:(NSString *)sender
                    userInfo:(NSDictionary *)info
          deliverImmediately:(BOOL)immediate;
- (void)postNotificationName:(NSNotificationName)name
                      object:(NSString *)sender
                    userInfo:(NSDictionary *)info
                     options:(NSDistributedNotificationOptions)options;
@property(getter=isSuspended) BOOL suspended;
- (BOOL)suspended;
@end
