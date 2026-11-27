/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSAutoreleasePool.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
extern id _objc_rootAutorelease(id);
extern void _objc_autoreleasePoolPrint(void);

struct MinePoolEntry {
    id object;
    struct MinePoolEntry *previous;
};
@interface NSAutoreleasePool () {
    void *_boundary;
    pthread_t _ownerThread;
    struct MinePoolEntry *_added;
}
- (void)mineBoundaryDidPop;
@end

/* The sentinel is the first object in this objc4 scope. It is released last
 * even when an outer @autoreleasepool or thread teardown pops this scope. */
@interface MineAutoreleaseBoundary : NSObject {
  @public
    NSAutoreleasePool *owner;
}
@end
@implementation MineAutoreleaseBoundary
- (void)dealloc {
    [owner mineBoundaryDidPop];
    [super dealloc];
}
@end

@implementation NSAutoreleasePool
- (instancetype)init {
    if ((self = [super init])) {
        _ownerThread = pthread_self();
        _boundary = objc_autoreleasePoolPush();
        MineAutoreleaseBoundary *sentinel = [MineAutoreleaseBoundary new];
        sentinel->owner = self;
        _objc_rootAutorelease(sentinel);
    }
    return self;
}
+ (void)addObject:(id)object {
    if (object)
        _objc_rootAutorelease(object);
}
- (void)addObject:(id)object {
    if (!object)
        return;
    if (!pthread_equal(_ownerThread, pthread_self()) || !_boundary)
        mineRaise(NSInvalidArgumentException, @"Pool does not belong to this active thread");
    struct MinePoolEntry *item = mineAlloc(1, sizeof(*item));
    *item = (struct MinePoolEntry){object, _added};
    _added = item;
}
- (void)mineBoundaryDidPop {
    _boundary = NULL;
    while (_added) {
        struct MinePoolEntry *item = _added;
        _added = item->previous;
        id object = item->object;
        free(item);
        [object release];
    }
    [super release];
}
- (void)drain {
    if (!_boundary) {
        [super release];
        return;
    }
    if (!pthread_equal(_ownerThread, pthread_self()))
        mineRaise(NSInvalidArgumentException, @"Pool must drain on its creating thread");
    objc_autoreleasePoolPop(_boundary);
    /* The sentinel released this object; do not touch self after the pop. */
}
- (oneway void)release {
    [self drain];
}
- (instancetype)retain {
    mineRaise(NSInvalidArgumentException, @"An autorelease pool cannot be retained");
}
- (instancetype)autorelease {
    mineRaise(NSInvalidArgumentException, @"An autorelease pool cannot be autoreleased");
}
+ (void)showPools {
    _objc_autoreleasePoolPrint();
}
@end
