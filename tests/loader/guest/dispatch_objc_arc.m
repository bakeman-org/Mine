/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-dispatch:%d: %s\n", __LINE__, #x);                               \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
extern void mine_dispatch_autoreleased(void);
extern unsigned mine_dispatch_destroyed(void);
static void fence(void *unused) {
    (void)unused;
}
static void finalizer(void *context) {
    dispatch_semaphore_signal((__bridge dispatch_semaphore_t)context);
}
static int boot_phase;
@interface MineDispatchEarly : NSObject
@end
@implementation MineDispatchEarly
+ (void)load {
    CHECK(*_NSGetEnviron() && *_NSGetArgv() && *_NSGetArgc() > 0);
    dispatch_queue_t q = dispatch_queue_create("mine.dispatch.early-load", DISPATCH_QUEUE_SERIAL);
    CHECK(q && objc_getClass("NSBlock"));
    dispatch_sync(q, ^{
      boot_phase = 1;
    });
}
@end
__attribute__((constructor)) static void probe_constructor(void) {
    CHECK(boot_phase == 1);
    boot_phase = 2;
}
int main(void) {
    CHECK(boot_phase == 2);
    __weak id weakq, weakg, weakd, weaks;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    @autoreleasepool {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        dispatch_queue_t q = dispatch_queue_create("mine.objc-dispatch", attr);
        dispatch_group_t g = dispatch_group_create();
        dispatch_semaphore_t s = dispatch_semaphore_create(0);
        dispatch_data_t d = dispatch_data_create("abc", 3, q, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
        CHECK(q && g && s && d);
        weakq = q;
        weakg = g;
        weakd = d;
        weaks = s;
        CHECK(!strcmp(object_getClassName(q), "OS_dispatch_queue_serial"));
        CHECK(!strcmp(object_getClassName(g), "OS_dispatch_group"));
        CHECK(!strcmp(object_getClassName(d), "OS_dispatch_data"));
        CHECK([q isKindOfClass:objc_getClass("OS_object")]);
        dispatch_set_context(q, (__bridge void *)done);
        dispatch_set_finalizer_f(q, finalizer);
        CHECK(dispatch_get_context(q) == (__bridge void *)done);
        for (unsigned i = 0; i < 8; i++)
            dispatch_group_async(g, q, ^{
              CHECK(dispatch_data_get_size(d) == 3);
              mine_dispatch_autoreleased();
              dispatch_semaphore_signal(s);
            });
        for (unsigned i = 0; i < 8; i++)
            CHECK(!dispatch_semaphore_wait(s, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
        CHECK(!dispatch_group_wait(g, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
        dispatch_sync_f(q, NULL, fence);
        CHECK(mine_dispatch_destroyed() == 8);
        const void *bytes;
        size_t size;
        __attribute__((objc_precise_lifetime)) dispatch_data_t mapped =
            dispatch_data_create_map(d, &bytes, &size);
        CHECK(mapped && size == 3 && !memcmp(bytes, "abc", 3));
    }
    CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    CHECK(!weakq && !weakg && !weakd && !weaks);
    puts("dispatch-objc:early-load arc queue-group-semaphore-data weak lifetime work-item-pools");
    return 0;
}
