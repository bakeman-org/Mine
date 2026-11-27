/* SPDX-License-Identifier: MIT */
#include <dispatch/dispatch.h>
#include <exception>
#include <objc/NSObject.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "dispatch-exception:%d: %s\n", __LINE__, #x);                          \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int finally_count, destroyed;
@interface MineDispatchFailure : NSObject
@end
@implementation MineDispatchFailure
- (void)dealloc {
    ++destroyed;
    [super dealloc];
}
@end
static void terminated(void) {
    puts("dispatch-objc:uncaught terminates-before-host");
    fflush(stdout);
    _Exit(73);
}
static void fence(void *unused) {
    (void)unused;
}
extern "C" int main(int argc, char **argv) {
    CHECK(argc == 2);
    std::set_terminate(terminated);
    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
        NULL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
    dispatch_queue_t q = dispatch_queue_create("mine.dispatch.exceptions", attr);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    if (!strcmp(argv[1], "objc")) {
        dispatch_async(q, ^{
          @throw [[[MineDispatchFailure alloc] init] autorelease];
        });
    } else if (!strcmp(argv[1], "cpp")) {
        dispatch_async(q, ^{
          throw 71;
        });
    } else {
        CHECK(!strcmp(argv[1], "caught"));
        dispatch_async(q, ^{
          @try {
              @throw [[[MineDispatchFailure alloc] init] autorelease];
          } @catch (MineDispatchFailure *error) {
              CHECK(error);
          } @finally {
              ++finally_count;
          }
          try {
              throw 42;
          } catch (int value) {
              CHECK(value == 42);
          }
          dispatch_semaphore_signal(done);
        });
        CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
        dispatch_sync_f(q, NULL, fence);
        CHECK(finally_count == 1 && destroyed == 1);
        dispatch_release(q);
        dispatch_release(done);
        puts("dispatch-objc:client typed-catch finally cpp-catch pool-destruction");
        return 0;
    }
    // A callback escaping into the runtime must terminate the process, not
    // return to its Linux worker frame. A timeout is a failed expectation.
    CHECK(!dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 3000000000LL)));
    return 1;
}
