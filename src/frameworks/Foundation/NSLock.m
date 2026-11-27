/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSLock.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSString.h>
#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <time.h>

/* The user mutex is a real pthread mutex. A separate gate closes the gap
 * between a timed waiter's failed trylock and its atomic condition wait.
 * Every unlock signals under that gate, so a release cannot be lost there. */
typedef struct {
    pthread_mutex_t mutex, gate;
    pthread_cond_t changed;
    NSString *name;
} MineFoundationMutex;

static MineFoundationMutex *createMutex(BOOL recursive) {
    MineFoundationMutex *state=calloc(1,sizeof(*state));
    if(!state)return NULL;
    pthread_mutexattr_t attr;
    int error=pthread_mutexattr_init(&attr);
    if(error){free(state);return NULL;}
    error=pthread_mutexattr_settype(&attr,recursive?PTHREAD_MUTEX_RECURSIVE:PTHREAD_MUTEX_NORMAL);
    if(!error)error=pthread_mutex_init(&state->mutex,&attr);
    pthread_mutexattr_destroy(&attr);
    if(error){free(state);return NULL;}
    error=pthread_mutex_init(&state->gate,NULL);
    if(error){pthread_mutex_destroy(&state->mutex);free(state);return NULL;}
    error=pthread_cond_init(&state->changed,NULL);
    if(error){pthread_mutex_destroy(&state->gate);pthread_mutex_destroy(&state->mutex);free(state);return NULL;}
    return state;
}
static void requireSuccess(int error, NSString *operation) {
    if(error)mineRaise(NSInternalInconsistencyException,operation);
}
static void destroyMutex(MineFoundationMutex *state) {
    if(!state)return;
    /* As with pthread and Cocoa locks, callers must retain a lock throughout
     * use and release it only after its owner/waiters have completed. */
    requireSuccess(pthread_mutex_destroy(&state->mutex),@"Destroying an active Foundation lock");
    requireSuccess(pthread_cond_destroy(&state->changed),@"Destroying an active Foundation lock wait");
    requireSuccess(pthread_mutex_destroy(&state->gate),@"Destroying an active Foundation lock gate");
    [state->name release];
    free(state);
}
static BOOL tryMutex(MineFoundationMutex *state) {
    int error=pthread_mutex_trylock(&state->mutex);
    if(error==EBUSY)return NO;
    requireSuccess(error,@"Foundation tryLock failed");
    return YES;
}
static void unlockMutex(MineFoundationMutex *state) {
    requireSuccess(pthread_mutex_lock(&state->gate),@"Foundation unlock gate failed");
    int error=pthread_mutex_unlock(&state->mutex);
    if(!error)error=pthread_cond_broadcast(&state->changed);
    int gateError=pthread_mutex_unlock(&state->gate);
    requireSuccess(error?error:gateError,@"Foundation unlock failed");
}
static void releaseWaitGate(void *pointer) {
    pthread_mutex_unlock((pthread_mutex_t *)pointer);
}
static BOOL mutexBeforeDate(MineFoundationMutex *state, NSDate *date) {
    /* An immediately available lock, including recursive ownership, succeeds
     * without waiting, even when the supplied date is already in the past. */
    if(tryMutex(state))return YES;
    double seconds=[date timeIntervalSince1970];
    if(!__builtin_isfinite(seconds) || seconds<0)return NO;
    struct timespec deadline;
    if(seconds>=(double)LONG_MAX){deadline.tv_sec=LONG_MAX;deadline.tv_nsec=999999999;}
    else {
        deadline.tv_sec=(long)seconds;
        deadline.tv_nsec=(long)((seconds-(double)deadline.tv_sec)*1.0e9);
    }
    requireSuccess(pthread_mutex_lock(&state->gate),@"Foundation timed lock gate failed");
    BOOL acquired=NO;
    int error=0;
    pthread_cleanup_push(releaseWaitGate,&state->gate);
    while(!(acquired=tryMutex(state))) {
        error=pthread_cond_timedwait(&state->changed,&state->gate,&deadline);
        if(error)break;
    }
    pthread_cleanup_pop(0);
    int gateError=pthread_mutex_unlock(&state->gate);
    requireSuccess(gateError,@"Foundation timed lock gate release failed");
    if(error!=ETIMEDOUT)requireSuccess(error,@"Foundation timed lock wait failed");
    return acquired;
}
static NSString *mutexName(MineFoundationMutex *state) {
    requireSuccess(pthread_mutex_lock(&state->gate),@"Foundation lock name access failed");
    NSString *name=[state->name retain];
    requireSuccess(pthread_mutex_unlock(&state->gate),@"Foundation lock name access failed");
    return [name autorelease];
}
static void setMutexName(MineFoundationMutex *state, NSString *name) {
    NSString *copy=[name copy];
    requireSuccess(pthread_mutex_lock(&state->gate),@"Foundation lock name update failed");
    NSString *old=state->name;state->name=copy;
    requireSuccess(pthread_mutex_unlock(&state->gate),@"Foundation lock name update failed");
    [old release];
}

#define MINE_FOUNDATION_LOCK_METHODS(recursive) \
- (instancetype)init { \
    if((self=[super init])) { \
        _mutex=createMutex(recursive); \
        if(!_mutex){[self release];return nil;} \
    } \
    return self; \
} \
- (void)dealloc {destroyMutex(_mutex);[super dealloc];} \
- (void)lock {requireSuccess(pthread_mutex_lock(&_mutex->mutex),@"Foundation lock failed");} \
- (void)unlock {unlockMutex(_mutex);} \
- (BOOL)tryLock {return tryMutex(_mutex);} \
- (BOOL)lockBeforeDate:(NSDate *)date {return mutexBeforeDate(_mutex,date);} \
- (NSString *)name {return mutexName(_mutex);} \
- (void)setName:(NSString *)name {setMutexName(_mutex,name);}

@implementation NSLock {MineFoundationMutex *_mutex;}
MINE_FOUNDATION_LOCK_METHODS(NO)
@end
@implementation NSRecursiveLock {MineFoundationMutex *_mutex;}
MINE_FOUNDATION_LOCK_METHODS(YES)
@end
