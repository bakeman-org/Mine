/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDictionary.h>
@class NSString, NSOperationQueue;
typedef NSString *NSNotificationName;
@interface NSNotification : NSObject <NSCopying>
+ (instancetype)notificationWithName:(NSNotificationName)name object:(id)sender;
+ (instancetype)notificationWithName:(NSNotificationName)name
                              object:(id)sender
                            userInfo:(NSDictionary *)userInfo;
- (instancetype)initWithName:(NSNotificationName)name
                      object:(id)sender
                    userInfo:(NSDictionary *)userInfo;
@property(readonly, copy) NSNotificationName name;
@property(readonly, retain) id object;
@property(readonly, copy) NSDictionary *userInfo;
@end
@interface NSNotificationCenter : NSObject
+ (NSNotificationCenter *)defaultCenter;
- (void)addObserver:(id)observer
           selector:(SEL)selector
               name:(NSNotificationName)name
             object:(id)sender;
#if __has_feature(blocks)
- (id<NSObject>)addObserverForName:(NSNotificationName)name
                            object:(id)sender
                             queue:(NSOperationQueue *)queue
                        usingBlock:(void (^)(NSNotification *))block;
#endif
- (void)removeObserver:(id)observer;
- (void)removeObserver:(id)observer name:(NSNotificationName)name object:(id)sender;
- (void)postNotification:(NSNotification *)notification;
- (void)postNotificationName:(NSNotificationName)name object:(id)sender;
- (void)postNotificationName:(NSNotificationName)name
                      object:(id)sender
                    userInfo:(NSDictionary *)info;
@end
