/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#include <dlfcn.h>

int main(void) {
    /* NOLOAD makes the fixture depend on the framework's real load command. */
    void *carbon = dlopen("/System/Library/Frameworks/Carbon.framework/Versions/A/Carbon",
                          RTLD_NOW | RTLD_NOLOAD | RTLD_FIRST);
    CHECK(carbon);
    CHECK(!dlsym(carbon, "MineNonexistentCarbonFunction") && dlerror());
    CHECK(dlclose(carbon) == 0);
    puts("carbon:strong dependency loaded; unknown symbol rejected");
    return 0;
}
