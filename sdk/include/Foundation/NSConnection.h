/* SPDX-License-Identifier: MIT -- independently implemented distributed objects. */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSNotification.h>
@class NSArray, NSDictionary, NSDistantObject;
FOUNDATION_EXPORT NSNotificationName const NSConnectionDidInitializeNotification;
FOUNDATION_EXPORT NSNotificationName const NSConnectionDidDieNotification;
FOUNDATION_EXPORT NSString *const NSPortTimeoutException, *const NSInvalidSendPortException, *const NSInvalidReceivePortException;
@interface NSConnection : NSObject
+ (NSConnection *)defaultConnection;
+ (NSArray *)allConnections;
+ (NSConnection *)connectionWithRegisteredName:(NSString *)name host:(NSString *)host;
+ (NSDistantObject *)rootProxyForConnectionWithRegisteredName:(NSString *)name host:(NSString *)host;
+ (NSConnection *)serviceConnectionWithName:(NSString *)name rootObject:(id)object;
+ (id)currentConversation;
- (BOOL)registerName:(NSString *)name;
- (void)invalidate;
@property(readonly,getter=isValid) BOOL valid;
@property(retain) id rootObject;
@property(assign) id delegate;
@property(readonly,retain) NSDistantObject *rootProxy;
@property NSTimeInterval requestTimeout, replyTimeout;
@property(readonly,copy) NSArray *localObjects, *remoteObjects;
@property(readonly,copy) NSDictionary *statistics;
@end
