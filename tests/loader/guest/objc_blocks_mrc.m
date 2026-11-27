/* SPDX-License-Identifier: MIT */
#include <Block.h>
#include <Block_private.h>
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef long (^Value)(void);
static int destroyed, early;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-manual:%d: %s\n", __LINE__, #x);                                \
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
    destroyed++;
    [super dealloc];
}
@end
@interface MineEarly : NSObject
@end
@implementation MineEarly
+ (void)load {
    MinePayload *p = [MinePayload new];
    Value b = [^{
      return [p value];
    } copy];
    [p release];
    CHECK(b() == 42 && destroyed == 0);
    [(id)b release];
    CHECK(destroyed == 1);
    early = 1;
}
@end
int main(void) {
    CHECK(early && destroyed == 1);
    Class root = objc_getClass("NSBlock");
    CHECK(root && class_getSuperclass(root) == [NSObject class]);
    CHECK(objc_getClass("__NSStackBlock__") == (Class)_NSConcreteStackBlock);
    CHECK(objc_getClass("__NSMallocBlock__") == (Class)_NSConcreteMallocBlock);
    CHECK(objc_getClass("__NSGlobalBlock__") == (Class)_NSConcreteGlobalBlock);
    CHECK(class_getSuperclass((Class)_NSConcreteMallocBlock) == root);
    CHECK(class_getInstanceSize(root) == sizeof(struct Block_layout));
    Value global = ^{
      return 3L;
    };
    CHECK([(id)global retain] == (id)global && [(id)global copy] == (id)global);
    [(id)global release];
    CHECK([(id)global autorelease] == (id)global && global() == 3);
    @autoreleasepool {
        MinePayload *p = [MinePayload new];
        Value stack = ^{
          return [p value];
        };
        CHECK([(id)stack retain] == (id)stack);
        CHECK([(id)stack autorelease] == (id)stack);
        [(id)stack release];
        CHECK([p retainCount] == 1);
        Value heap = [(id)stack copy];
        CHECK(heap != stack && [p retainCount] == 2);
        [p release];
        CHECK(heap() == 42 && destroyed == 1);
        CHECK([(id)heap retain] == (id)heap);
        CHECK([(id)heap copy] == (id)heap);
        CHECK([(id)heap retainCount] == 3);
        static int key;
        MinePayload *associated = [MinePayload new];
        objc_setAssociatedObject((id)heap, &key, associated, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [associated release];
        [(id)heap release];
        [(id)heap release];
        CHECK(destroyed == 1 && [(id)heap retainCount] == 1);
        [(id)heap autorelease];
    }
    CHECK(destroyed == 3);
    puts("objc-block:manual early-load concrete-storage stack-global heap-copy association "
         "autorelease");
    return 0;
}
