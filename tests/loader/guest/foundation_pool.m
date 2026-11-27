/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "pool:%d: %s\n", __LINE__, #x);                                        \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int deaths;
@interface PoolWitness : NSObject
@end
@implementation PoolWitness
- (void)dealloc {
    __atomic_add_fetch(&deaths, 1, __ATOMIC_SEQ_CST);
    [super dealloc];
}
@end
static void *threadPool(void *unused) {
    (void)unused;
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    [pool addObject:[PoolWitness new]];
    [[PoolWitness new] autorelease];
    /* objc4 thread teardown also destroys explicit Foundation pool scopes. */
    return NULL;
}
int main(void) {
    NSAutoreleasePool *outer = [NSAutoreleasePool new];
    __weak id observedOuter = outer;
    [NSAutoreleasePool addObject:[PoolWitness new]];
    NSAutoreleasePool *inner = [NSAutoreleasePool new];
    PoolWitness *twice = [PoolWitness new];
    [twice retain];
    [outer addObject:twice];
    [outer addObject:twice];
    [[PoolWitness new] autorelease];
    [inner addObject:[PoolWitness new]];
    CHECK(!deaths);
    [inner release];
    CHECK(deaths == 2);
    inner = [NSAutoreleasePool new];
    __weak id observedInner = inner;
    [[PoolWitness new] autorelease];
    [outer drain];
    CHECK(!observedInner && !observedOuter && deaths == 5);
    @autoreleasepool {
        NSAutoreleasePool *nested = [NSAutoreleasePool new];
        [nested addObject:[PoolWitness new]];
        /* Popping the enclosing language pool pops a forgotten inner pool. */
    }
    CHECK(deaths == 6);
    pthread_t worker;
    CHECK(!pthread_create(&worker, NULL, threadPool, NULL) && !pthread_join(worker, NULL));
    CHECK(deaths == 8);
    puts("foundation-pool:objc4 nested-scopes explicit-receiver repeated-release weak thread-exit");
    return 0;
}
