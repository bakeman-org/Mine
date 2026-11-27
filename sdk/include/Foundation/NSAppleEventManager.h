/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSAppleEventDescriptor.h>
typedef const struct __NSAppleEventManagerSuspension *NSAppleEventManagerSuspensionID;
@interface NSAppleEventManager : NSObject
+ (NSAppleEventManager *)sharedAppleEventManager;
- (void)setEventHandler:(id)handler
            andSelector:(SEL)selector
          forEventClass:(AEEventClass)eventClass
             andEventID:(AEEventID)eventID;
- (void)removeEventHandlerForEventClass:(AEEventClass)eventClass andEventID:(AEEventID)eventID;
@property(readonly) NSAppleEventDescriptor *currentAppleEvent, *currentReplyAppleEvent;
- (NSAppleEventManagerSuspensionID)suspendCurrentAppleEvent;
- (NSAppleEventDescriptor *)appleEventForSuspensionID:(NSAppleEventManagerSuspensionID)identifier;
- (NSAppleEventDescriptor *)replyAppleEventForSuspensionID:
    (NSAppleEventManagerSuspensionID)identifier;
- (void)setCurrentAppleEventAndReplyEventWithSuspensionID:
    (NSAppleEventManagerSuspensionID)identifier;
- (void)resumeWithSuspensionID:(NSAppleEventManagerSuspensionID)identifier;
@end
