/* SPDX-License-Identifier: MIT -- integer condition ownership over the shared real NSCondition. */
#import <Foundation/Foundation.h>
#import <Foundation/NSLock.h>
#import "FoundationPrivate.h"
#include <pthread.h>
@implementation NSConditionLock {
    NSCondition *_state;
    NSInteger _condition;
    BOOL _held;
    pthread_t _owner;
}
- (instancetype)init {return [self initWithCondition:0];}
- (instancetype)initWithCondition:(NSInteger)condition {
    if((self=[super init])){_state=[NSCondition new];if(!_state){[self release];return nil;}_condition=condition;}return self;
}
- (NSInteger)condition {[_state lock];NSInteger result=_condition;[_state unlock];return result;}
- (BOOL)mineAcquireWhen:(NSInteger)condition conditional:(BOOL)conditional beforeDate:(NSDate *)date timed:(BOOL)timed tryOnly:(BOOL)tryOnly {
    [_state lock];
    @try {
        while(_held||(conditional&&_condition!=condition)) {
            if(tryOnly)return NO;
            if(timed){if(![_state waitUntilDate:date]&&(_held||(conditional&&_condition!=condition)))return NO;}
            else [_state wait];
        }
        _held=YES;_owner=pthread_self();return YES;
    } @finally {[_state unlock];}
}
- (void)lock {(void)[self mineAcquireWhen:0 conditional:NO beforeDate:nil timed:NO tryOnly:NO];}
- (void)lockWhenCondition:(NSInteger)condition {(void)[self mineAcquireWhen:condition conditional:YES beforeDate:nil timed:NO tryOnly:NO];}
- (BOOL)tryLock {return [self mineAcquireWhen:0 conditional:NO beforeDate:nil timed:NO tryOnly:YES];}
- (BOOL)tryLockWhenCondition:(NSInteger)condition {return [self mineAcquireWhen:condition conditional:YES beforeDate:nil timed:NO tryOnly:YES];}
- (BOOL)lockBeforeDate:(NSDate *)date {return [self mineAcquireWhen:0 conditional:NO beforeDate:date timed:YES tryOnly:NO];}
- (BOOL)lockWhenCondition:(NSInteger)condition beforeDate:(NSDate *)date {return [self mineAcquireWhen:condition conditional:YES beforeDate:date timed:YES tryOnly:NO];}
- (void)mineUnlockWithCondition:(NSInteger)condition change:(BOOL)change {
    [_state lock];
    @try {
        if(!_held||!pthread_equal(_owner,pthread_self()))mineRaise(NSInternalInconsistencyException,@"A condition lock must be unlocked by its owning thread");
        if(change)_condition=condition;
        _held=NO;[_state broadcast];
    } @finally {[_state unlock];}
}
- (void)unlock {[self mineUnlockWithCondition:0 change:NO];}
- (void)unlockWithCondition:(NSInteger)condition {[self mineUnlockWithCondition:condition change:YES];}
- (NSString *)name {return _state.name;}
- (void)setName:(NSString *)name {_state.name=name;}
- (void)dealloc {[_state release];[super dealloc];}
@end
