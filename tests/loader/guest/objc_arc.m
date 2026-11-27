/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
static int destroyed;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-arc:%d: %s\n", __LINE__, #x);                                    \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
@interface MineARC : NSObject
@property(strong) MineARC *child;
@end
@implementation MineARC
- (void)dealloc {
    destroyed++;
}
@end
int main(void) {
    __weak MineARC *weak = nil;
    @autoreleasepool {
        MineARC *object = [MineARC new];
        weak = object;
        CHECK(weak == object);
        object.child = [MineARC new];
        CHECK(object.child && destroyed == 0);
    }
    CHECK(weak == nil && destroyed == 2);
    @autoreleasepool {
        @try {
            @throw [MineARC new];
        } @catch (MineARC *caught) {
            CHECK(caught && destroyed == 2);
        } @finally {
            CHECK(destroyed == 2);
        }
    }
    CHECK(destroyed == 3);
    __weak MineARC *references[96] = {};
    @autoreleasepool {
        __attribute__((objc_precise_lifetime)) MineARC *object = [MineARC new];
        for (unsigned i = 0; i < 96; ++i)
            references[i] = object;
        for (unsigned i = 0; i < 96; ++i)
            CHECK(references[i] == object);
    }
    for (unsigned i = 0; i < 96; ++i)
        CHECK(references[i] == nil);
    CHECK(destroyed == 4);
    puts("objc:arc weak cxx-destruct exception finally weak-table-growth");
    return 0;
}
