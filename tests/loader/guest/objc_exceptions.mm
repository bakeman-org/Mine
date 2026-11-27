/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <stdio.h>
#include <stdlib.h>
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-exceptions:%d: %s\n", __LINE__, #x);                             \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
extern "C" void objc_throw_from_fixture(id, int *);
extern "C" void objc_cpp_throw_from_fixture(int *);
static int destroyed;
static int initialize_attempts;
static NSObject *initialization_error;
struct Guard {
    int *value;
    ~Guard() {
        ++*value;
    }
};
@interface MineError : NSObject
@end
@implementation MineError
- (void)dealloc {
    ++destroyed;
    [super dealloc];
}
@end
@interface MineFailedInitialize : NSObject
+ (int)value;
@end
@implementation MineFailedInitialize
+ (void)initialize {
    ++initialize_attempts;
    @throw initialization_error;
}
+ (int)value {
    return 14;
}
@end
extern "C" int main(void) {
    int unwound = 0, handled = 0, final = 0;
    @autoreleasepool {
        MineError *error = [MineError new];
        @try {
            Guard guard{&unwound};
            objc_throw_from_fixture(error, &unwound);
            abort();
        } @catch (NSObject *caught) {
            REQUIRE(caught == error && unwound == 2);
            @try {
                @throw;
            } @catch (MineError *again) {
                REQUIRE(again == error);
                ++handled;
            }
        } @finally {
            ++final;
        }
        [error release];
    }
    REQUIRE(destroyed == 1 && handled == 1 && final == 1);
    try {
        @try {
            Guard guard{&unwound};
            objc_cpp_throw_from_fixture(&unwound);
            abort();
        } @finally {
            ++final;
        }
    } catch (long value) {
        REQUIRE(value == 42 && unwound == 4 && final == 2);
        ++handled;
    }
    REQUIRE(handled == 2);
    initialization_error = [NSObject new];
    @try {
        (void)[MineFailedInitialize value];
        abort();
    } @catch (NSObject *caught) {
        REQUIRE(caught == initialization_error);
    }
    REQUIRE([MineFailedInitialize value] == 14 && initialize_attempts == 1);
    [initialization_error release];
    puts("objc:exceptions cross-dylib typed-catch rethrow finally cpp-destructors mixed-unwind");
    return 0;
}
