#include <mine/system.h>
int main(void) {
    void *h = dlopen("@rpath/libplugin.dylib", RTLD_NOW);
    if (!h)
        return 15;
    int (*value)(void) = (int (*)(void))dlsym(h, "plugin_value");
    if (!value || value() != 73)
        return 16;
    if (dlsym(h, "puts") != (void *)&puts)
        return 33;
    if (dlsym(h, "missing") || !dlerror() || dlerror())
        return 17;
    if (dlclose(h) || dlclose(h) != -1 || !dlerror())
        return 18;
    if (dlopen("@rpath/libplugin.dylib", 0x4000) || !dlerror())
        return 34;
    puts("dynamic:73");
    return 0;
}
