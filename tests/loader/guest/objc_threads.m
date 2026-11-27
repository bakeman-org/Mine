/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-threads:%d: %s\n", __LINE__, #x);                                \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int initialized, destroyed, count;
static NSObject *lock;
@interface MineThreadObject : NSObject
- (int)ready;
@end
@implementation MineThreadObject
+ (void)initialize {
    __atomic_add_fetch(&initialized, 1, __ATOMIC_SEQ_CST);
}
- (int)ready {
    return __atomic_load_n(&initialized, __ATOMIC_SEQ_CST);
}
- (void)dealloc {
    __atomic_add_fetch(&destroyed, 1, __ATOMIC_SEQ_CST);
    [super dealloc];
}
@end
static void *worker(void *argument) {
    (void)argument;
    for (unsigned i = 0; i < 80; ++i) {
        @autoreleasepool {
            MineThreadObject *object = [[[MineThreadObject alloc] init] autorelease];
            REQUIRE([object ready] == 1);
            @try {
                @synchronized(lock) {
                    @synchronized(lock) {
                        ++count;
                    }
                    if (i % 2 == 0)
                        @throw object;
                }
            } @catch (MineThreadObject *caught) {
                REQUIRE(caught == object);
            }
        }
    }
    return NULL;
}
int main(void) {
    lock = [NSObject new];
    pthread_t workers[4];
    for (unsigned i = 0; i < 4; ++i)
        REQUIRE(!pthread_create(&workers[i], NULL, worker, NULL));
    for (unsigned i = 0; i < 4; ++i)
        REQUIRE(!pthread_join(workers[i], NULL));
    REQUIRE(initialized == 1 && count == 320 && destroyed == 320);
    @synchronized(lock) {
        ++count;
    }
    REQUIRE(count == 321);
    [lock release];
    puts("objc:threads initialize-once recursive-synchronized exception-unlock autorelease-tsd");
    return 0;
}
