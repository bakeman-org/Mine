/* SPDX-License-Identifier: MIT -- identical public-API source for Mine/Native. */
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"foundation-locks:%d: %s\n",__LINE__,#x);abort();}}while(0)
static double clockSeconds(clockid_t clock) {
    struct timespec now;CHECK(!clock_gettime(clock,&now));
    return (double)now.tv_sec+(double)now.tv_nsec*1.e-9;
}
static atomic_uint freed;
@interface CountedLock : NSLock @end
@implementation CountedLock
- (void)dealloc {atomic_fetch_add(&freed,1);[super dealloc];}
@end
@interface CountedRecursiveLock : NSRecursiveLock @end
@implementation CountedRecursiveLock
- (void)dealloc {atomic_fetch_add(&freed,1);[super dealloc];}
@end

typedef struct {
    id lock;
    unsigned count;
    atomic_uint active, overlap;
} Counter;
static void *increment(void *raw) {
    Counter *state=raw;
    @autoreleasepool {
        for(unsigned i=0;i<400;++i) {
            if((i%4)==0)CHECK([state->lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:2.0]]);
            else [state->lock lock];
            if(atomic_fetch_add(&state->active,1))atomic_fetch_add(&state->overlap,1);
            unsigned value=state->count;
            if((i%64)==0)[NSThread sleepForTimeInterval:0.0001];
            state->count=value+1;
            CHECK(atomic_fetch_sub(&state->active,1)==1);
            [state->lock unlock];
        }
    }
    return NULL;
}
typedef struct {
    id lock;
    pthread_mutex_t gate;
    pthread_cond_t changed;
    BOOL ready, acquired, tryResult;
    double interval, wall, cpu;
} Attempt;
static void *attempt(void *raw) {
    Attempt *state=raw;
    @autoreleasepool {
        state->tryResult=[state->lock tryLock];
        if(state->tryResult)[state->lock unlock];
        CHECK(!pthread_mutex_lock(&state->gate));
        state->ready=YES;
        CHECK(!pthread_cond_broadcast(&state->changed));
        CHECK(!pthread_mutex_unlock(&state->gate));
        double wall=clockSeconds(CLOCK_MONOTONIC),cpu=clockSeconds(CLOCK_THREAD_CPUTIME_ID);
        state->acquired=[state->lock lockBeforeDate:[NSDate dateWithTimeIntervalSinceNow:state->interval]];
        state->wall=clockSeconds(CLOCK_MONOTONIC)-wall;
        state->cpu=clockSeconds(CLOCK_THREAD_CPUTIME_ID)-cpu;
        if(state->acquired)[state->lock unlock];
    }
    return NULL;
}
static pthread_t startAttempt(Attempt *state,id lock,double interval) {
    *state=(Attempt){.lock=lock,.interval=interval};
    CHECK(!pthread_mutex_init(&state->gate,NULL));CHECK(!pthread_cond_init(&state->changed,NULL));
    pthread_t worker;CHECK(!pthread_create(&worker,NULL,attempt,state));
    CHECK(!pthread_mutex_lock(&state->gate));
    while(!state->ready)CHECK(!pthread_cond_wait(&state->changed,&state->gate));
    CHECK(!pthread_mutex_unlock(&state->gate));
    return worker;
}
static void joinAttempt(Attempt *state,pthread_t worker) {
    CHECK(!pthread_join(worker,NULL));
    CHECK(!pthread_cond_destroy(&state->changed));CHECK(!pthread_mutex_destroy(&state->gate));
}
static void recurse(id<NSLocking> lock,unsigned depth) {
    [lock lock];
    if(depth)recurse(lock,depth-1);
    [lock unlock];
}
typedef struct {id lock;unsigned loops;} NameState;
static void *names(void *raw) {
    NameState *state=raw;
    @autoreleasepool {
        for(unsigned i=0;i<state->loops;++i) {
            [state->lock setName:(i&1)?@"writer one":@"writer two"];
            NSString *name=[state->lock name];
            CHECK([name isEqualToString:@"writer one"] || [name isEqualToString:@"writer two"]);
        }
    }
    return NULL;
}
static void testClass(Class cls,BOOL recursive) {
    id lock=[[cls alloc] init];CHECK(lock);
    CHECK([lock conformsToProtocol:@protocol(NSLocking)]);
    CHECK([lock name]==nil);
    NSMutableString *name=[NSMutableString stringWithString:@"copied lock name"];
    [lock setName:name];[name appendString:@" changed"];
    CHECK([[lock name] isEqualToString:@"copied lock name"]);
    [lock lock];[lock setName:nil];CHECK([lock name]==nil);[lock unlock];
    CHECK([lock tryLock]);
    CHECK([lock tryLock]==recursive);
    if(recursive)[lock unlock];
    [lock unlock];
    CHECK([lock lockBeforeDate:[NSDate distantPast]]);[lock unlock];
    [lock lock];
    if(recursive){CHECK([lock lockBeforeDate:[NSDate distantPast]]);[lock unlock];}
    else CHECK(![lock lockBeforeDate:[NSDate distantPast]]);
    Attempt timeout;pthread_t worker=startAttempt(&timeout,lock,0.12);joinAttempt(&timeout,worker);
    CHECK(!timeout.tryResult && !timeout.acquired);
    CHECK(timeout.wall>=0.08 && timeout.wall<3.0 && timeout.cpu<0.08);
    printf("lock-timing %s wall=%.6f cpu=%.6f\n",recursive?"NSRecursiveLock":"NSLock",timeout.wall,timeout.cpu);
    [lock unlock];
    [lock lock];Attempt signaled;worker=startAttempt(&signaled,lock,2.0);
    [NSThread sleepForTimeInterval:0.02];[lock unlock];joinAttempt(&signaled,worker);
    CHECK(!signaled.tryResult && signaled.acquired && signaled.wall<1.5);
    if(recursive) {
        recurse(lock,32);
        [lock lock];[lock lock];[lock unlock];
        Attempt partial;worker=startAttempt(&partial,lock,0.06);joinAttempt(&partial,worker);
        CHECK(!partial.tryResult && !partial.acquired);[lock unlock];
    }
    Counter counter={.lock=lock};pthread_t workers[4];
    for(unsigned i=0;i<4;++i)CHECK(!pthread_create(&workers[i],NULL,increment,&counter));
    for(unsigned i=0;i<4;++i)CHECK(!pthread_join(workers[i],NULL));
    CHECK(counter.count==1600 && !atomic_load(&counter.overlap) && !atomic_load(&counter.active));
    NameState naming={lock,200};
    for(unsigned i=0;i<4;++i)CHECK(!pthread_create(&workers[i],NULL,names,&naming));
    for(unsigned i=0;i<4;++i)CHECK(!pthread_join(workers[i],NULL));
    [lock setName:nil];[lock release];
}
static void releaseCycles(Class cls) {
    unsigned before=atomic_load(&freed);
    for(unsigned i=0;i<256;++i) {
        @autoreleasepool {
            id lock=[[cls alloc] init];CHECK(lock);
            [lock setName:@"lifecycle"];
            CHECK([lock tryLock]);[lock unlock];
            [lock release];
        }
    }
    CHECK(atomic_load(&freed)==before+256);
    id lock=[[cls alloc] init];CHECK(lock);[lock lock];[lock retain];
    Attempt handoff;pthread_t worker=startAttempt(&handoff,lock,2.0);
    [lock unlock];[lock release];
    joinAttempt(&handoff,worker);CHECK(handoff.acquired);
    CHECK(atomic_load(&freed)==before+256);
    [lock release];CHECK(atomic_load(&freed)==before+257);
}
int main(void) {
    @autoreleasepool {
        @try {
            testClass(NSLock.class,NO);testClass(NSRecursiveLock.class,YES);
            releaseCycles(CountedLock.class);releaseCycles(CountedRecursiveLock.class);
        } @catch(NSException *exception) {
            fprintf(stderr,"foundation-locks exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);
            return 90;
        }
    }
    puts("foundation-locks:protocol name-copy try recursion exclusion deadline-wake timeout-blocking lifecycle passed");
    return 0;
}
