/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
int main(void) {
    unsigned original = _dyld_image_count();
    if (dlopen("@rpath/libplugin.dylib", RTLD_NOLOAD) || !dlerror() ||
        original != _dyld_image_count())
        return 1;
    void *opened = dlopen("@rpath/libplugin.dylib", RTLD_NOW);
    void *retained = dlopen("@rpath/libplugin.dylib", RTLD_NOLOAD);
    if (!opened || opened != retained || _dyld_image_count() != original + 1)
        return 2;
    if (dlclose(opened))
        return 3;
    int (*value)(void) = (int (*)(void))dlsym(retained, "plugin_value");
    if (!value || value() != 73 || dlclose(retained))
        return 4;
    if (dlopen("@rpath/libplugin.dylib", RTLD_NOLOAD | RTLD_NOW) || !dlerror() ||
        _dyld_image_count() != original)
        return 5;
    void *system = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOLOAD);
    if (!system || dlsym(system, "puts") != (void *)&puts || dlclose(system))
        return 6;
    if (dlopen("/usr/lib/libnotloaded.dylib", RTLD_NOLOAD) || !dlerror())
        return 7;
    puts("noload:lookup retain unload");
    return 0;
}
