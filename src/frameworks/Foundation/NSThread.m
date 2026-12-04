/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSThread.h>
#include <errno.h>
#import <objc/message.h>
#include <pthread.h>
#include <stdlib.h>
#include <time.h>

NSString *const NSThreadWillExitNotification = @"NSThreadWillExitNotification";
NSString *const NSThreadDidBecomeMultiThreadedNotification = @"NSThreadDidBecomeMultiThreadedNotification";
NSString *const NSDidBecomeSingleThreadedNotification = @"NSDidBecomeSingleThreadedNotification";

@interface NSThread ()
- (instancetype)mineInitWithPthread:(pthread_t)thread;
- (void)mineClearPthread;
@end

static pthread_once_t threadOnce = PTHREAD_ONCE_INIT;
static pthread_key_t threadKey;
static NSThread *mainThreadObject;
static void releaseThread(void *object) {
    NSThread *thread = object;
    [thread mineClearPthread];
    [thread release];
}
static void initializeThreads(void) {
    if (pthread_key_create(&threadKey, releaseThread))
        abort();
    mainThreadObject = [[NSThread alloc] mineInitWithPthread:pthread_main_thread_np()];
}

static double threadPriority(pthread_t thread) {
    struct sched_param param;
    int policy;
    if (!thread || pthread_getschedparam(thread, &policy, &param))
        return 0.5;
    int minimum = sched_get_priority_min(policy);
    int maximum = sched_get_priority_max(policy);
    if (maximum <= minimum)
        return 0.5;
    double priority = (double)(param.sched_priority - minimum) / (maximum - minimum);
    return priority < 0 ? 0 : priority > 1 ? 1 : priority;
}

static BOOL setThreadPriority(pthread_t thread, double priority) {
    struct sched_param param;
    int policy;
    if (!thread || !(priority >= 0 && priority <= 1) ||
        pthread_getschedparam(thread, &policy, &param))
        return NO;
    int minimum = sched_get_priority_min(policy);
    int maximum = sched_get_priority_max(policy);
    if (maximum <= minimum)
        return NO;
    param.sched_priority = minimum + (int)(priority * (maximum - minimum) + 0.5);
    return pthread_setschedparam(thread, policy, &param) == 0;
}

/* Keep target/argument or the copied block alive until the new guest pthread
 * completes. Cleanup is installed for normal return and pthread_exit. */
struct MineThreadCall {
    SEL selector;
    id target, argument;
    void (^block)(void);
};
static void releaseCall(void *pointer) {
    struct MineThreadCall *call = pointer;
    [call->argument release];
    [call->target release];
    if (call->block)
        Block_release(call->block);
    free(call);
}
static void *invokeThread(void *pointer) {
    struct MineThreadCall *call = pointer;
    pthread_cleanup_push(releaseCall, pointer);
    @autoreleasepool {
        if (call->block)
            call->block();
        else
            ((void (*)(id, SEL, id))objc_msgSend)(call->target, call->selector, call->argument);
    }
    pthread_cleanup_pop(1);
    return NULL;
}
static void launchCall(struct MineThreadCall *call) {
    pthread_attr_t attr;
    pthread_t worker;
    int error = pthread_attr_init(&attr);
    if (!error) {
        error = pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
        if (!error)
            error = pthread_create(&worker, &attr, invokeThread, call);
        pthread_attr_destroy(&attr);
    }
    if (error) {
        releaseCall(call);
        mineRaise(NSInternalInconsistencyException, @"Could not create detached thread");
    }
}
@implementation NSThread {
    NSMutableDictionary *_dictionary;
    pthread_t _pthread;
    id _target;
    SEL _selector;
    id _argument;
    BOOL _started;
}
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(id)argument {
    if (!(self = [super init]))
        return nil;
    if (!target || !selector) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Thread requires a target and selector");
    }
    _target = [target retain];
    _argument = [argument retain];
    _selector = selector;
    return self;
}
- (void)start {
    @synchronized(self) {
        if (_started) return;
        _started = YES;
    }
    struct MineThreadCall *call = calloc(1, sizeof(*call));
    if (!call) abort();
    call->target = [_target retain];
    call->argument = [_argument retain];
    call->selector = _selector;
    launchCall(call);
}
- (instancetype)mineInitWithPthread:(pthread_t)thread {
    if ((self = [super init]))
        _pthread = thread;
    return self;
}
- (void)mineClearPthread {
    @synchronized(self) {
        _pthread = NULL;
    }
}
- (NSMutableDictionary *)threadDictionary {
    @synchronized(self) {
        if (!_dictionary)
            _dictionary = [NSMutableDictionary new];
        return _dictionary;
    }
}
- (void)dealloc {
    [_dictionary release];
    [_target release];
    [_argument release];
    [super dealloc];
}
+ (NSThread *)mainThread {
    pthread_once(&threadOnce, initializeThreads);
    return mainThreadObject;
}
+ (NSThread *)currentThread {
    pthread_once(&threadOnce, initializeThreads);
    if (pthread_main_np())
        return mainThreadObject;
    NSThread *thread = pthread_getspecific(threadKey);
    if (!thread) {
        thread = [[NSThread alloc] mineInitWithPthread:pthread_self()];
        if (pthread_setspecific(threadKey, thread)) {
            [thread release];
            abort();
        }
    }
    return thread;
}
+ (double)threadPriority {
    return threadPriority(pthread_self());
}
+ (BOOL)setThreadPriority:(double)priority {
    return setThreadPriority(pthread_self(), priority);
}
- (double)threadPriority {
    @synchronized(self) {
        return threadPriority(_pthread);
    }
}
- (void)setThreadPriority:(double)priority {
    @synchronized(self) {
        setThreadPriority(_pthread, priority);
    }
}
+ (BOOL)isMainThread {
    return pthread_main_np() ? YES : NO;
}
- (BOOL)isMainThread {
    return self == [NSThread mainThread];
}
+ (BOOL)isMultiThreaded {
    return pthread_is_threaded_np() ? YES : NO;
}
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(id)argument {
    if (!target || !selector)
        mineRaise(NSInvalidArgumentException, @"Thread requires a target and selector");
    struct MineThreadCall *call = calloc(1, sizeof(*call));
    if (!call)
        abort();
    call->target = [target retain];
    call->argument = [argument retain];
    call->selector = selector;
    launchCall(call);
}
+ (void)detachNewThreadWithBlock:(void (^)(void))block {
    if (!block)
        mineRaise(NSInvalidArgumentException, @"Thread requires a block");
    struct MineThreadCall *call = calloc(1, sizeof(*call));
    if (!call)
        abort();
    call->block = Block_copy(block);
    launchCall(call);
}
+ (NSArray *)callStackSymbols { return @[]; }
+ (void)sleepForTimeInterval:(double)seconds {
    while (seconds > 0) {
        double portion = seconds < 86400.0 ? seconds : 86400.0;
        long whole = (long)portion;
        struct timespec delay = {whole, (long)((portion - (double)whole) * 1.0e9)};
        while (nanosleep(&delay, &delay))
            if (errno != EINTR)
                return;
        seconds -= portion;
    }
}
@end
