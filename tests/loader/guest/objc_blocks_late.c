/* SPDX-License-Identifier: MIT */
#include <Block.h>
#include <Block_private.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "block-late:%d: %s\n", __LINE__, #x);                                  \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
typedef long (^Value)(void);
int main(void) {
    long value = 41;
    Value stack = ^{
      return value + 1;
    };
    Value heap = Block_copy(stack);
    Value global = ^{
      return 3L;
    };
    CHECK(heap && heap() != 0 && !_NSConcreteMallocBlock[0]);
    void *original_class = ((struct Block_layout *)(void *)heap)->isa;
    void *runtime = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW);
    CHECK(runtime);
    const char *(*get_name)(void *) = dlsym(runtime, "object_getClassName");
    void *(*get_class)(const char *) = dlsym(runtime, "objc_getClass");
    void *(*selector)(const char *) = dlsym(runtime, "sel_registerName");
    void *send = dlsym(runtime, "objc_msgSend");
    CHECK(get_name && get_class && selector && send);
    CHECK(original_class == get_class("__NSMallocBlock__") &&
          ((struct Block_layout *)(void *)heap)->isa == original_class);
    CHECK(!strcmp(get_name(heap), "__NSMallocBlock__") &&
          !strcmp(get_name(global), "__NSGlobalBlock__"));
    CHECK(((void *(*)(void *, void *))send)(heap, selector("retain")) == (void *)heap);
    CHECK(!dlclose(runtime));
    CHECK(heap() == 42 && global() == 3);
    ((void (*)(void *, void *))send)(heap, selector("release"));
    Block_release(heap);
    puts(
        "objc-block:late-runtime in-place-class existing-c-blocks shared-storage pinned-lifecycle");
    return 0;
}
