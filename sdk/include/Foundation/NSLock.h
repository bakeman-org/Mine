/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@class NSDate, NSString;
@protocol NSLocking
- (void)lock;
- (void)unlock;
@end
@interface NSLock : NSObject <NSLocking>
- (instancetype _Nonnull)init;
- (void)lock;
- (void)unlock;
- (BOOL)tryLock;
- (BOOL)lockBeforeDate:(NSDate *)limit;
@property(copy) NSString *name;
@end
@interface NSRecursiveLock : NSObject <NSLocking>
- (instancetype _Nonnull)init;
- (void)lock;
- (void)unlock;
- (BOOL)tryLock;
- (BOOL)lockBeforeDate:(NSDate *)limit;
@property(copy) NSString *name;
@end

@interface NSCondition : NSObject <NSLocking>
- (void)lock;
- (void)unlock;
- (void)wait;
- (BOOL)waitUntilDate:(NSDate *)limit;
- (void)signal;
- (void)broadcast;
@property(copy) NSString *name;
@end

@interface NSConditionLock : NSObject <NSLocking>
- (instancetype)initWithCondition:(NSInteger)condition;
@property(readonly) NSInteger condition;
@property(copy) NSString *name;
- (void)lock;
- (void)lockWhenCondition:(NSInteger)condition;
- (BOOL)tryLock;
- (BOOL)tryLockWhenCondition:(NSInteger)condition;
- (BOOL)lockBeforeDate:(NSDate *)date;
- (BOOL)lockWhenCondition:(NSInteger)condition beforeDate:(NSDate *)date;
- (void)unlock;
- (void)unlockWithCondition:(NSInteger)condition;
@end
