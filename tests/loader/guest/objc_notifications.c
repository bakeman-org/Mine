/* SPDX-License-Identifier: MIT */
#define MINE_OBJC_TEST_ID 1
#include "objc_notify_fixture.h"
#include <dlfcn.h>
#include <stdio.h>
extern int objc_dep_value(void), objc_plain_value(void);
__attribute__((constructor)) static void initialize(void) {
    objc_observer_constructed(1, &objc_test_tag);
}
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-notifications:%d\n", __LINE__);                                  \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
int main(void) {
    CHECK(objc_test_tag.phase == 3 && objc_dep_value() == 3 && objc_plain_value() == 3);
    CHECK(objc_observer_check(3)); /* Main, dependency, recursively opened image. */
    void *handle = dlopen("@rpath/libobjc_plugin.dylib", RTLD_NOW);
    CHECK(handle);
    int (*value)(void) = (void *)dlsym(handle, "objc_plugin_value");
    CHECK(value && value() == 3 && objc_observer_check(4));
    void *again = dlopen("@rpath/libobjc_plugin.dylib", RTLD_NOW | RTLD_FIRST);
    void *runtime = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_FIRST);
    CHECK(again && runtime && objc_observer_check(4));
    CHECK(!dlclose(handle) && !dlclose(again) && !dlclose(runtime));
    CHECK(objc_observer_check(4));
    puts("objc-loader:bootstrap mapped-batches recursive-load dependency-init constructors pinned");
    return 0;
}
