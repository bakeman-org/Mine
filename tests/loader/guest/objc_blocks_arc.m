/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef long (^Value)(void);
static int destroyed;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-block:%d: %s\n", __LINE__, #x);                                  \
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
}
@end
@interface MineHolder : NSObject
@property(copy) Value handler;
@end
@implementation MineHolder
@end
static Value make_block(MinePayload *__weak *weak) {
    @autoreleasepool {
        MinePayload *payload = [MinePayload new];
        *weak = payload;
        return ^{
          return [payload value];
        };
    }
}
static Value make_byref(MinePayload *__weak *weak) {
    __block MinePayload *payload = [MinePayload new];
    *weak = payload;
    return ^{
      return [payload value];
    };
}
static Value make_weak(MinePayload *payload) {
    __weak MinePayload *weak = payload;
    return ^{
      return [weak value];
    };
}
static Value make_weak_byref(MinePayload *payload) {
    __block __weak MinePayload *weak = payload;
    return ^{
      return [weak value];
    };
}
static Value make_nested(MinePayload *__weak *weak) {
    Value inner = make_block(weak);
    return ^{
      return inner() + 1;
    };
}
static Value capture_weak_block(Value inner) {
    __weak Value weak = inner;
    return ^{
      Value held = weak;
      return held ? held() : -1L;
    };
}
int main(void) {
    __weak MinePayload *weak = nil;
    __weak id weakBlock = nil;
    @autoreleasepool {
        Value block = make_block(&weak);
        weakBlock = block;
        CHECK(weak && weakBlock && block() == 42 && destroyed == 0);
        CHECK(!strcmp(object_getClassName((id)block), "__NSMallocBlock__"));
        @autoreleasepool {
            __attribute__((objc_precise_lifetime)) MineHolder *holder = [MineHolder new];
            holder.handler = block;
            CHECK(holder.handler == block && holder.handler() == 42);
            block = nil;
            CHECK(weakBlock && weak && destroyed == 0);
        }
    }
    CHECK(!weakBlock && !weak && destroyed == 1);
    @autoreleasepool {
        Value block = make_byref(&weak);
        CHECK(weak && block() == 42 && destroyed == 1);
    }
    CHECK(!weak && destroyed == 2);
    @autoreleasepool {
        Value plain, byref;
        @autoreleasepool {
            MinePayload *p = [MinePayload new];
            weak = p;
            plain = make_weak(p);
            byref = make_weak_byref(p);
            CHECK(plain() == 42 && byref() == 42);
        }
        CHECK(!weak && destroyed == 3 && plain() == 0 && byref() == 0);
    }
    @autoreleasepool {
        Value outer = make_nested(&weak);
        CHECK(weak && outer() == 43 && destroyed == 3);
    }
    CHECK(!weak && destroyed == 4);
    @autoreleasepool {
        Value inner = make_block(&weak);
        Value outer = capture_weak_block(inner);
        CHECK(outer() == 42 && weak && destroyed == 4);
        inner = nil;
        CHECK(outer() == -1 && !weak && destroyed == 5);
    }
    puts("objc-block:arc captures copy-property weak-block byref strong-weak nested destruction");
    return 0;
}
