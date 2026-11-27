/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
typedef struct {
    long a, b, c;
} Triple;
static int destroyed;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-imp:%d: %s\n", __LINE__, #x);                                   \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
@interface MinePayload : NSObject
- (long)value;
@end
@implementation MinePayload
- (long)value {
    return 40;
}
- (void)dealloc {
    destroyed++;
    [super dealloc];
}
@end
static IMP make_imp(void) {
    MinePayload *p = [MinePayload new];
    IMP imp = imp_implementationWithBlock(^long(id receiver, long value) {
      CHECK(receiver);
      return [p value] + value;
    });
    [p release];
    return imp;
}
static long replacement(id receiver, SEL command, long value) {
    (void)receiver;
    (void)command;
    return value;
}
int main(void) {
    IMP imp = make_imp();
    CHECK(imp && destroyed == 0);
    Class cls = objc_allocateClassPair([NSObject class], "MineBlockMethods", 0);
    SEL command = sel_registerName("value:");
    CHECK(cls && class_addMethod(cls, command, imp, "q@:q"));
    objc_registerClassPair(cls);
    id object = [cls new];
    CHECK(((long (*)(id, SEL, long))objc_msgSend)(object, command, 2) == 42);
    long (^block)(id, long) = imp_getBlock(imp);
    CHECK(block && block(object, 3) == 43);
    class_replaceMethod(cls, command, (IMP)replacement, "q@:q");
    CHECK(imp_removeBlock(imp) && destroyed == 1);
    CHECK(!imp_getBlock(imp));
    CHECK(!imp_getBlock((IMP)replacement) && !imp_removeBlock((IMP)replacement));
    long n = 23;
    IMP stret = imp_implementationWithBlock(^Triple(id self, long value) {
      CHECK(self == object);
      return (Triple){n, value, n + value};
    });
    CHECK(stret);
    Triple result;
    ((void (*)(Triple *, id, SEL, long))stret)(&result, object, command, 19);
    CHECK(result.a == 23 && result.b == 19 && result.c == 42);
    CHECK(imp_removeBlock(stret));

    IMP wide = imp_implementationWithBlock(
        ^long(id self, long a, long b, long c, long d, long e, long f, long g) {
          CHECK(self == object);
          return a + b + c + d + e + f + g;
        });
    CHECK(((long (*)(id, SEL, long, long, long, long, long, long, long))wide)(object, command, 1, 2,
                                                                              3, 4, 5, 6, 7) == 28);
    CHECK(imp_removeBlock(wide));
    double bias = 7.5;
    IMP floating =
        imp_implementationWithBlock(^double(id self, double a, double b, double c, double d,
                                            double e, double f, double g, double h, double i) {
          CHECK(self == object);
          return bias + a + b + c + d + e + f + g + h + i;
        });
    CHECK(((double (*)(id, SEL, double, double, double, double, double, double, double, double,
                       double))floating)(object, command, 1, 2, 3, 4, 5, 6, 7, 8, 9) == 52.5);
    CHECK(imp_removeBlock(floating));
    enum { COUNT = 2400 };
    IMP many[COUNT];
    int kinds[COUNT];
    long expected[COUNT];
    MinePayload *payload = [MinePayload new];
    for (long i = 0; i < COUNT; i++) {
        expected[i] = 40 + i;
        kinds[i] = (int)(i % 2);
        if (kinds[i])
            many[i] = imp_implementationWithBlock(^Triple(id self, long x) {
              CHECK(self == object);
              return (Triple){[payload value] + i, x, i + x};
            });
        else
            many[i] = imp_implementationWithBlock(^long(id self, long x) {
              CHECK(self == object);
              return [payload value] + i + x;
            });
        CHECK(many[i]);
    }
    [payload release];
    CHECK(destroyed == 1);
    for (long i = 0; i < COUNT; i++) {
        if (kinds[i]) {
            ((void (*)(Triple *, id, SEL, long))many[i])(&result, object, command, 2);
            CHECK(result.a == expected[i] && result.b == 2 && result.c == i + 2);
        } else
            CHECK(((long (*)(id, SEL, long))many[i])(object, command, 2) == expected[i] + 2);
    }
    IMP removed[COUNT / 3];
    for (int i = 0; i < COUNT; i += 3) {
        removed[i / 3] = many[i];
        CHECK(imp_removeBlock(many[i]) && !imp_getBlock(many[i]));
    }
    unsigned reused = 0;
    for (long i = 0; i < COUNT; i += 3) {
        long replacement_value = 5000 + i;
        expected[i] = replacement_value;
        kinds[i] = 0;
        many[i] = imp_implementationWithBlock(^long(id self, long x) {
          CHECK(self == object);
          return replacement_value + x;
        });
        CHECK(many[i]);
        for (unsigned j = 0; j < COUNT / 3; j++)
            if (many[i] == removed[j]) {
                ++reused;
                break;
            }
    }
    CHECK(reused > 0 && destroyed == 1);
    for (long i = 0; i < COUNT; i++) {
        CHECK(imp_getBlock(many[i]));
        if (kinds[i]) {
            ((void (*)(Triple *, id, SEL, long))many[i])(&result, object, command, 2);
            CHECK(result.a == expected[i] && result.b == 2 && result.c == i + 2);
        } else
            CHECK(((long (*)(id, SEL, long))many[i])(object, command, 2) == expected[i] + 2);
        CHECK(imp_removeBlock(many[i]));
    }
    CHECK(destroyed == 2);
    [object release];
    objc_disposeClassPair(cls);
    puts("objc-block:imp captured-object method-message lookup removal multipage-reuse "
         "register-stack stret");
    return 0;
}
