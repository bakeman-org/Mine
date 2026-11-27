/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
extern int visibility_dependency(void);
static int visible_in_constructor;
__attribute__((constructor)) static void initialize(void) {
    visible_in_constructor = dlsym(RTLD_DEFAULT, "visibility_local") != 0;
    dlerror();
}
int visibility_local(void) {
    return visibility_dependency() + 23;
}
int visibility_constructor(void) {
    return visible_in_constructor;
}
