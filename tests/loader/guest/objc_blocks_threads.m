/* SPDX-License-Identifier: MIT */
#define OS_OBJECT_USE_OBJC 0
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
typedef long (^Value)(void);
static int destroyed, started, go, tasks;
static __weak id weak_block;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-threads:%d: %s\n", __LINE__, #x);                               \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
@interface MinePayload : NSObject
- (long)value;
@end
@implementation MinePayload
- (long)value {
    return 42;
}
- (void)dealloc {
    __atomic_add_fetch(&destroyed, 1, __ATOMIC_SEQ_CST);
}
@end
static Value make_block(MinePayload *__weak *weak) {
    MinePayload *p = [MinePayload new];
    *weak = p;
    return ^{
      return [p value];
    };
}
static void *worker(void *argument) {
    (void)argument;
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) id held = weak_block;
        CHECK(held && ((Value)held)() == 42);
        __atomic_add_fetch(&started, 1, __ATOMIC_RELEASE);
        while (!__atomic_load_n(&go, __ATOMIC_ACQUIRE))
            sched_yield();
    }
    for (unsigned i = 0; i < 500; i++) {
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) id held = weak_block;
            if (held)
                CHECK(((Value)held)() == 42 && !__atomic_load_n(&destroyed, __ATOMIC_SEQ_CST));
        }
    }
    return NULL;
}
static void fence(void *context) {
    (void)context;
}
int main(void) {
    __weak MinePayload *weak = nil;
    @autoreleasepool {
        Value block = make_block(&weak);
        weak_block = block;
        pthread_t workers[4];
        for (unsigned i = 0; i < 4; i++)
            CHECK(!pthread_create(&workers[i], NULL, worker, NULL));
        while (__atomic_load_n(&started, __ATOMIC_ACQUIRE) != 4)
            sched_yield();
        block = nil;
        __atomic_store_n(&go, 1, __ATOMIC_RELEASE);
        for (unsigned i = 0; i < 4; i++)
            CHECK(!pthread_join(workers[i], NULL));
    }
    CHECK(!weak_block && !weak && destroyed == 1);
    weak_block = nil;
    dispatch_queue_t queue = dispatch_queue_create("mine.objc-blocks", DISPATCH_QUEUE_SERIAL);
    dispatch_group_t group = dispatch_group_create();
    dispatch_semaphore_t gate = dispatch_semaphore_create(0);
    CHECK(queue && group && gate);
    @autoreleasepool {
        MinePayload *p = [MinePayload new];
        weak = p;
        for (unsigned i = 0; i < 4; i++)
            dispatch_group_async(group, queue, ^{
              @autoreleasepool {
                  CHECK(!dispatch_semaphore_wait(gate, DISPATCH_TIME_FOREVER));
                  CHECK([p value] == 42);
                  __atomic_add_fetch(&tasks, 1, __ATOMIC_RELAXED);
              }
            });
    }
    @autoreleasepool {
        CHECK(weak && destroyed == 1);
    }
    for (unsigned i = 0; i < 4; i++)
        dispatch_semaphore_signal(gate);
    CHECK(!dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    dispatch_sync_f(queue, NULL, fence);
    CHECK(!weak && destroyed == 2 && tasks == 4);
    dispatch_release(gate);
    dispatch_release(group);
    dispatch_release(queue);
    puts("objc-block:concurrent-weak last-owner dispatch-captures worker-autorelease");
    return 0;
}
