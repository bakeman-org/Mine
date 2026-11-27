/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
__attribute__((weak)) int visibility_coalesced = 11;
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "visibility:%d %s\n", __LINE__, dlerror());                            \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
typedef int (*Function)(void);
int main(void) {
    void *local = dlopen("@rpath/libvisibility_local.dylib", RTLD_NOW | RTLD_LOCAL);
    CHECK(local);
    Function function = (Function)dlsym(local, "visibility_local");
    CHECK(function && function() == 40);
    Function constructed = (Function)dlsym(local, "visibility_constructor");
    CHECK(constructed && !constructed());
    CHECK(!dlsym(RTLD_DEFAULT, "visibility_local") && dlerror());
    CHECK(dlsym(RTLD_DEFAULT, "visibility_dependency")); /* Darwin hides only the top image. */
    CHECK(dlsym(local, "visibility_dependency"));
    void *first = dlopen("@rpath/libvisibility_local.dylib", RTLD_NOLOAD | RTLD_LOCAL | RTLD_FIRST);
    CHECK(first && first != local);
    void *leaf = dlopen("libvisibility_local.dylib", RTLD_LOCAL | RTLD_NOW);
    CHECK(leaf == local && !dlclose(leaf));
    CHECK(dlsym(first, "visibility_local") == (void *)function);
    CHECK(!dlsym(first, "visibility_dependency") && dlerror());
    unsigned count = _dyld_image_count();
    CHECK(!dlopen("@rpath/libvisibility_flat.dylib", RTLD_NOW) && dlerror());
    CHECK(count == _dyld_image_count());
    CHECK(dlclose(first) == 0);
    CHECK(!dlsym(first, "visibility_local") && dlerror());
    CHECK(dlsym(local, "visibility_local") == (void *)function);
    void *global = dlopen("@rpath/libvisibility_local.dylib", RTLD_NOLOAD | RTLD_GLOBAL);
    CHECK(global == local && dlsym(RTLD_DEFAULT, "visibility_local") == (void *)function);
    first = dlopen("@rpath/libvisibility_local.dylib", RTLD_LOCAL | RTLD_FIRST);
    CHECK(first && dlsym(RTLD_DEFAULT, "visibility_local"));
    void *flat = dlopen("@rpath/libvisibility_flat.dylib", RTLD_NOW);
    Function call = (Function)dlsym(flat, "visibility_flat");
    CHECK(call && call() == 40);
    void *reexport = dlopen("@rpath/libvisibility_reexport.dylib", RTLD_FIRST | RTLD_NOW);
    CHECK(reexport && dlsym(reexport, "visibility_dependency"));
    void *all = dlopen(0, RTLD_NOW), *main_only = dlopen(0, RTLD_NOW | RTLD_FIRST);
    CHECK(all && main_only && dlsym(all, "visibility_dependency"));
    CHECK(!dlsym(main_only, "visibility_dependency") && dlerror());
    CHECK(dlsym(main_only, "visibility_coalesced") == &visibility_coalesced);
    void *a = dlopen("@rpath/libvisibility_weak_local.dylib", RTLD_LOCAL | RTLD_FIRST);
    void *b = dlopen("@rpath/libvisibility_weak_global.dylib", RTLD_FIRST);
    Function av = (Function)dlsym(a, "visibility_weak"), bv = (Function)dlsym(b, "visibility_weak");
    CHECK(av && bv && av() == 1122 && bv() == 1133);
    CHECK(!dlclose(a) && !dlclose(b) && !dlclose(all) && !dlclose(main_only));
    CHECK(function() == 40);
    CHECK(!dlclose(local) && !dlclose(global) && !dlclose(first) && !dlclose(flat) &&
          !dlclose(reexport));
    CHECK(!dlsym(RTLD_DEFAULT, "visibility_local") && dlerror());
    puts("dyld:local visibility promotion first-handles reexports weak-coalescing");
    return 0;
}
