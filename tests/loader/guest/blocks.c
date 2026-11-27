/* SPDX-License-Identifier: MIT */
#include <Block.h>
#include <Block_private.h>
#include <mach-o/dyld_priv.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "blocks:%d\n", __LINE__);                                              \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
typedef int (^IntBlock)(void);
typedef void (^Setter)(int);
struct Pair {
    IntBlock get;
    Setter set;
};
static struct Pair shared_pair(int initial) {
    __block int value = initial;
    struct Pair pair = {Block_copy(^{
                          return value;
                        }),
                        Block_copy(^(int n) {
                          value = n;
                        })};
    return pair;
}
static IntBlock nested(int value) {
    IntBlock inner = ^{
      return value + 1;
    };
    return Block_copy(^{
      return inner() + 2;
    });
}
struct Large {
    long values[4];
};
int main(void) {
    CHECK(!Block_copy((IntBlock)0));
    Block_release(0);
    CHECK(dyld_image_header_containing_address((void *)_Block_copy));
    IntBlock global = ^{
      return 31;
    };
    CHECK(Block_copy(global) == global && global() == 31);
    CHECK(((struct Block_layout *)(void *)global)->isa == _NSConcreteGlobalBlock);
    CHECK(_Block_tryRetain((void *)global) && !_Block_isDeallocating((void *)global));
    Block_release(global);
    Block_release(global);
    int initial = 17;
    IntBlock stack = ^{
      return initial;
    };
    CHECK(((struct Block_layout *)(void *)stack)->isa == _NSConcreteStackBlock);
    CHECK(_Block_has_signature((void *)stack) && !_Block_use_stret((void *)stack));
    CHECK(_Block_signature((void *)stack)[0] == 'i');
    CHECK(strstr(_Block_signature((void *)stack), "@?"));
    CHECK(Block_size((void *)stack) >= sizeof(struct Block_layout) + sizeof(initial));
    IntBlock heap = Block_copy(stack);
    CHECK(heap && heap != stack && heap() == 17);
    CHECK(((struct Block_layout *)(void *)heap)->isa == _NSConcreteMallocBlock);
    initial = 99;
    Block_release(stack); /* Releasing a stack block has no ownership effect. */
    CHECK(stack() == 17 && heap() == 17);
    CHECK(Block_copy(heap) == heap);
    CHECK(_Block_tryRetain((void *)heap));
    Block_release(heap);
    Block_release(heap);
    CHECK(heap() == 17);
    Block_release(heap);
    struct Pair pair = shared_pair(42);
    CHECK(pair.get && pair.set && pair.get() == 42);
    pair.set(73);
    CHECK(pair.get() == 73);
    IntBlock retained = Block_copy(pair.get);
    Block_release(pair.get);
    pair.set(91);
    Block_release(pair.set);
    CHECK(retained() == 91); /* Heap forwarding cell survives both original blocks. */
    Block_release(retained);
    IntBlock outer = nested(10);
    CHECK(outer && outer() == 13);
    Block_release(outer);
    long seed = 44;
    struct Large (^large)(void) = ^{
      return (struct Large){{seed, seed + 1, seed + 2, seed + 3}};
    };
    CHECK(_Block_has_signature((void *)large) && _Block_use_stret((void *)large));
    CHECK(_Block_signature((void *)large)[0] == '{');
    struct Large (^large_copy)(void) = Block_copy(large);
    CHECK(large_copy && large_copy().values[3] == 47);
    Block_release(large_copy);
    /* Allocation failure must not invoke a copy helper or modify the source. */
    struct Block_descriptor_1 descriptor = {0, SIZE_MAX};
    struct Block_layout impossible = {.isa = _NSConcreteStackBlock, .descriptor = &descriptor};
    CHECK(!_Block_copy(&impossible) && impossible.flags == 0);
    puts(
        "blocks:stack global heap-copy nested byref-forwarding signature stret allocation-failure");
    return 0;
}
