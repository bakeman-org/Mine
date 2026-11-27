/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "nsthread:%d: %s\n", __LINE__, #x);                                    \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static NSThread *mainIdentity;
static __weak NSThread *borrowedWorker;
static int entered, proceed, ran, freed;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static void *firstAccess(void *unused) {
    (void)unused;
    @autoreleasepool {
        mainIdentity = NSThread.mainThread;
        NSThread *me = NSThread.currentThread;
        borrowedWorker = me;
        CHECK(mainIdentity.isMainThread && !me.isMainThread && !NSThread.isMainThread);
        CHECK(me == NSThread.currentThread && me != mainIdentity);
    }
    return NULL;
}
@interface ThreadPayload : NSObject
@end
@implementation ThreadPayload
- (void)dealloc {
    pthread_mutex_lock(&mutex);
    ++freed;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
}
@end
@interface ThreadTarget : ThreadPayload
- (void)accept:(ThreadPayload *)object;
@end
@implementation ThreadTarget
- (void)accept:(ThreadPayload *)object {
    CHECK([object isMemberOfClass:[ThreadPayload class]] && !NSThread.currentThread.isMainThread);
    pthread_mutex_lock(&mutex);
    entered = 1;
    pthread_cond_broadcast(&changed);
    while (!proceed)
        pthread_cond_wait(&changed, &mutex);
    ++ran;
    pthread_cond_broadcast(&changed);
    pthread_mutex_unlock(&mutex);
}
@end
int main(void) {
    pthread_t first;
    CHECK(!pthread_create(&first, NULL, firstAccess, NULL) && !pthread_join(first, NULL));
    CHECK(!borrowedWorker && mainIdentity == NSThread.currentThread && NSThread.isMainThread);
    CHECK(NSThread.isMultiThreaded);
    @autoreleasepool {
        ThreadTarget *target = [ThreadTarget new];
        ThreadPayload *object = [ThreadPayload new];
        pthread_mutex_lock(&mutex);
        [NSThread detachNewThreadSelector:@selector(accept:) toTarget:target withObject:object];
        target = nil;
        object = nil;
        while (!entered)
            pthread_cond_wait(&changed, &mutex);
        CHECK(!freed);
        proceed = 1;
        pthread_cond_broadcast(&changed);
        while (freed < 2)
            pthread_cond_wait(&changed, &mutex);
        CHECK(ran == 1);
        pthread_mutex_unlock(&mutex);
        ThreadPayload *capture = [ThreadPayload new];
        [NSThread detachNewThreadWithBlock:^{
          CHECK(capture && NSThread.currentThread != mainIdentity);
          pthread_mutex_lock(&mutex);
          ++ran;
          pthread_cond_broadcast(&changed);
          pthread_mutex_unlock(&mutex);
        }];
        capture = nil;
    }
    pthread_mutex_lock(&mutex);
    while (freed < 3)
        pthread_cond_wait(&changed, &mutex);
    CHECK(ran == 2);
    pthread_mutex_unlock(&mutex);
    uint64_t start = mach_absolute_time();
    [NSThread sleepForTimeInterval:0.005];
    CHECK(mach_absolute_time() - start >= 4500000);
    puts("foundation-thread:worker-first main-identity tsd selector-target block-lifetime sleep");
    return 0;
}
