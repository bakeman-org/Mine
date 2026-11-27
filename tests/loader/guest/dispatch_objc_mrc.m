/* SPDX-License-Identifier: MIT */
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "dispatch-mrc:%d: %s\n", __LINE__, #x);                                \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int destroyed;
@interface MineDispatchPayload : NSObject
@end
@implementation MineDispatchPayload
- (void)dealloc {
    __atomic_add_fetch(&destroyed, 1, __ATOMIC_RELEASE);
    [super dealloc];
}
@end
static void finalized(void *context) {
    dispatch_semaphore_signal((dispatch_semaphore_t)context);
}
int main(void) {
    __weak id weakq = nil, weakdata = nil, weakpayload = nil;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    @autoreleasepool {
        dispatch_queue_t q = dispatch_queue_create("mine.dispatch.mrc", NULL);
        dispatch_data_t data = dispatch_data_create("mrc", 3, q, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        MineDispatchPayload *payload = [MineDispatchPayload new];
        CHECK(q && data && payload && [q retainCount] == 1 && [data retainCount] == 1);
        weakq = q;
        weakdata = data;
        weakpayload = payload;
        objc_setAssociatedObject(q, &destroyed, payload, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(data, &destroyed, payload, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [payload release];
        dispatch_retain(data);
        CHECK([data retain] == data && [data retainCount] == 3);
        [data release];
        dispatch_release(data);
        CHECK([data retainCount] == 1);
        const void *bytes = NULL;
        size_t size = 0;
        dispatch_data_t mapped = dispatch_data_create_map(data, &bytes, &size);
        CHECK(mapped && size == 3 && !memcmp(bytes, "mrc", 3));
        dispatch_release(mapped);
        dispatch_release(data);
        CHECK(!weakdata && weakpayload && !destroyed);
        dispatch_set_context(q, done);
        dispatch_set_finalizer_f(q, finalized);
        dispatch_retain(q);
        CHECK([q retain] == q && [q retainCount] == 3);
        dispatch_release(q);
        [q release];
        CHECK([q retainCount] == 1);
        CHECK([q autorelease] == q);
        dispatch_queue_t global = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
        CHECK([global retain] == global && [global autorelease] == global);
        [global release];
    }
    CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    CHECK(!weakq && !weakpayload && __atomic_load_n(&destroyed, __ATOMIC_ACQUIRE) == 1);
    dispatch_release(done);
    puts("dispatch-objc:mrc shared-c-objc-count data-map associations weak autorelease globals");
    return 0;
}
