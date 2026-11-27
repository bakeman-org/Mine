/* SPDX-License-Identifier: MIT -- integer-condition ownership and actual interthread waits. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <unistd.h>
static NSConditionLock *condition;static int started,acquired,timedResult;static NSInteger payload;
static void *conditional(void *unused) {(void)unused;@autoreleasepool{__atomic_store_n(&started,1,__ATOMIC_SEQ_CST);[condition lockWhenCondition:2];__atomic_store_n(&acquired,1,__ATOMIC_SEQ_CST);payload=41;[condition unlockWithCondition:3];}return NULL;}
static void *timeout(void *unused) {(void)unused;@autoreleasepool{BOOL result=[condition lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:.03]];__atomic_store_n(&timedResult,result?1:-1,__ATOMIC_SEQ_CST);if(result)[condition unlock];}return NULL;}
static void *consumer(void *unused) {(void)unused;@autoreleasepool{for(NSInteger i=1;i<=200;++i){[condition lockWhenCondition:1];CHECK(payload==i);[condition unlockWithCondition:0];}}return NULL;}
int main(void) {@autoreleasepool{
    condition=[NSConditionLock new];CHECK(condition.condition==0&&[condition conformsToProtocol:@protocol(NSLocking)]);
    NSMutableString *name=[NSMutableString stringWithString:@"pipeline"];condition.name=name;[name appendString:@" mutated"];CHECK([condition.name isEqual:@"pipeline"]);
    CHECK(![condition tryLockWhenCondition:1]);CHECK([condition tryLock]);CHECK(![condition tryLock]);[condition unlock];CHECK(condition.condition==0);
    CHECK([condition lockBeforeDate:[NSDate distantPast]]);pthread_t worker;CHECK(!pthread_create(&worker,NULL,conditional,NULL));while(!__atomic_load_n(&started,__ATOMIC_SEQ_CST))usleep(100);usleep(10000);CHECK(!__atomic_load_n(&acquired,__ATOMIC_SEQ_CST));[condition unlockWithCondition:1];usleep(10000);CHECK(!__atomic_load_n(&acquired,__ATOMIC_SEQ_CST));CHECK([condition tryLockWhenCondition:1]);[condition unlockWithCondition:2];CHECK([condition lockWhenCondition:3 beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]]);CHECK(payload==41&&__atomic_load_n(&acquired,__ATOMIC_SEQ_CST));[condition unlock];CHECK(!pthread_join(worker,NULL));
    CHECK(![condition lockWhenCondition:7 beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]]);CHECK([condition tryLock]);CHECK(!pthread_create(&worker,NULL,timeout,NULL));CHECK(!pthread_join(worker,NULL));CHECK(__atomic_load_n(&timedResult,__ATOMIC_SEQ_CST)==-1);[condition unlockWithCondition:0];
    CHECK(!pthread_create(&worker,NULL,consumer,NULL));for(NSInteger i=1;i<=200;++i){[condition lockWhenCondition:0];payload=i;[condition unlockWithCondition:1];}CHECK(!pthread_join(worker,NULL));CHECK(condition.condition==0);
    [condition lock];[condition unlockWithCondition:(NSInteger)(1ULL<<63)];CHECK(condition.condition==(NSInteger)(1ULL<<63));CHECK([condition tryLockWhenCondition:(NSInteger)(1ULL<<63)]);[condition unlock];
    BOOL invalid=NO;@try{[condition unlock];}@catch(NSException *exception){invalid=[exception.name isEqual:NSInternalInconsistencyException];}CHECK(invalid);
    [condition release];puts("condition-lock: integer waits, try/timed ownership, condition broadcast and 200 producer-consumer transfers passed");
}return 0;}
