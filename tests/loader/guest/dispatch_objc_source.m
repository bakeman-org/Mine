/* SPDX-License-Identifier: MIT */
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "dispatch-source-objc:%d: %s\n", __LINE__, #x);                        \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int destroyed, events, canceled;
@interface MineSourcePayload : NSObject
- (int)value;
@end
@implementation MineSourcePayload
- (int)value {
    return 73;
}
- (void)dealloc {
    __atomic_add_fetch(&destroyed, 1, __ATOMIC_RELEASE);
}
@end
static void fence(void *unused) {
    (void)unused;
}
static void finalized(void *context) {
    dispatch_semaphore_signal((__bridge dispatch_semaphore_t)context);
}
int main(void) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0),
                         released = dispatch_semaphore_create(0);
    dispatch_queue_t q = dispatch_queue_create("mine.source.objc", NULL);
    __weak dispatch_source_t weaksource = nil;
    __weak MineSourcePayload *weakpayload = nil;
    @autoreleasepool {
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_ADD, 0, 0, q);
        MineSourcePayload *payload = [MineSourcePayload new];
        CHECK(source && [source isKindOfClass:objc_getClass("OS_dispatch_source")]);
        weaksource = source;
        weakpayload = payload;
        objc_setAssociatedObject(source, &destroyed, payload, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        dispatch_set_context(source, (__bridge void *)released);
        dispatch_set_finalizer_f(source, finalized);
        dispatch_source_set_event_handler(source, ^{
          dispatch_source_t held = weaksource;
          CHECK(held && [payload value] == 73 && dispatch_source_get_data(held) == 7);
          __atomic_add_fetch(&events, 1, __ATOMIC_RELAXED);
          dispatch_source_cancel(held);
        });
        dispatch_source_set_cancel_handler(source, ^{
          CHECK([payload value] == 73);
          __atomic_add_fetch(&canceled, 1, __ATOMIC_RELAXED);
          dispatch_semaphore_signal(done);
        });
        dispatch_resume(source);
        dispatch_source_merge_data(source, 7);
        CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
        dispatch_sync_f(q, NULL, fence);
        CHECK(dispatch_source_testcancel(source) && events == 1 && canceled == 1 && weakpayload);
    }
    CHECK(!dispatch_semaphore_wait(released, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    CHECK(!weaksource && !weakpayload && __atomic_load_n(&destroyed, __ATOMIC_ACQUIRE) == 1);
    puts("dispatch-objc:source weak-handler object-captures cancel association finalizer");
    return 0;
}
