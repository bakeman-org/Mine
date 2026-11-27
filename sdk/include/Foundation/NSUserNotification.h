/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, NSUserNotificationActivationType) {
    NSUserNotificationActivationTypeNone = 0,
    NSUserNotificationActivationTypeContentsClicked = 1,
    NSUserNotificationActivationTypeActionButtonClicked = 2,
    NSUserNotificationActivationTypeReplied = 3,
    NSUserNotificationActivationTypeAdditionalActionClicked = 4,
};
FOUNDATION_EXPORT NSString *const NSUserNotificationDefaultSoundName;

@interface NSUserNotification : NSObject <NSCopying>
@property (atomic, copy) NSString *title;
@property (atomic, copy) NSString *subtitle;
@property (atomic, copy) NSString *informativeText;
@property (atomic, copy) NSString *identifier;
@property (atomic, copy) NSString *soundName;
@property (atomic, copy) NSDictionary *userInfo;
@property (atomic, copy) NSDate *deliveryDate;
@property (atomic, copy) NSDateComponents *deliveryRepeatInterval;
@property (atomic, copy) NSTimeZone *deliveryTimeZone;
@property (atomic) BOOL hasActionButton;
@property (atomic, copy) NSString *actionButtonTitle;
@property (atomic, copy, readonly) NSDate *actualDeliveryDate;
@property (atomic, readonly, getter=isPresented) BOOL presented;
@property (atomic, readonly, getter=isRemote) BOOL remote;
@property (atomic, readonly) NSUserNotificationActivationType activationType;
@end

@class NSUserNotificationCenter;
@protocol NSUserNotificationCenterDelegate <NSObject>
@optional
- (void)userNotificationCenter:(NSUserNotificationCenter *)center
       didDeliverNotification:(NSUserNotification *)notification;
- (void)userNotificationCenter:(NSUserNotificationCenter *)center
      didActivateNotification:(NSUserNotification *)notification;
- (BOOL)userNotificationCenter:(NSUserNotificationCenter *)center
    shouldPresentNotification:(NSUserNotification *)notification;
@end

@interface NSUserNotificationCenter : NSObject
+ (NSUserNotificationCenter *)defaultUserNotificationCenter;
@property (atomic, assign) id<NSUserNotificationCenterDelegate> delegate;
- (void)deliverNotification:(NSUserNotification *)notification;
- (void)scheduleNotification:(NSUserNotification *)notification;
- (void)removeScheduledNotification:(NSUserNotification *)notification;
- (void)removeDeliveredNotification:(NSUserNotification *)notification;
- (void)removeAllDeliveredNotifications;
@property (atomic, copy) NSArray<NSUserNotification *> *scheduledNotifications;
@property (atomic, copy, readonly) NSArray<NSUserNotification *> *deliveredNotifications;
@end
