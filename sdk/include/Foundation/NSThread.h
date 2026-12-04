/* SPDX-License-Identifier: MIT */
#pragma once
#import <objc/NSObject.h>
@class NSMutableDictionary, NSArray;

@interface NSThread : NSObject
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument;
- (void)start;
+ (NSThread *)currentThread;
+ (NSThread *)mainThread;
@property(readonly, retain) NSMutableDictionary *threadDictionary;
@property double threadPriority;
+ (double)threadPriority;
+ (BOOL)setThreadPriority:(double)priority;
+ (BOOL)isMainThread;
- (BOOL)isMainThread;
+ (BOOL)isMultiThreaded;
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)argument;
#if __has_feature(blocks)
+ (void)detachNewThreadWithBlock:(void (^)(void))block;
#endif
+ (void)sleepForTimeInterval:(double)seconds;
+ (NSArray *)callStackSymbols;
@end
