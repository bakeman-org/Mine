#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mine/system.h>
#ifndef RTLD_NOLOAD
#define RTLD_NOLOAD 0x10
#endif

#define FAIL(msg) do { fprintf(stderr, "PROBE_FAIL %s\n", msg); return 1; } while (0)

int main(int argc, char **argv) {
    if (argc < 2) FAIL("usage: main <plug-dir>");
    char plug_path[512], user_path[512];
    snprintf(plug_path, sizeof(plug_path), "%s/libplug.dylib", argv[1]);
    snprintf(user_path, sizeof(user_path), "%s/libuser.dylib", argv[1]);

    /* Stage A: basic unload with finalizers running at close. */
    write(2, "SA\n", 3);
    void *h = dlopen(plug_path, RTLD_NOW);
    if (!h) FAIL("stage A dlopen");
    int (*ps)(void) = (int (*)(void))dlsym(h, "plugin_state");
    if (!ps || ps() != 7) FAIL("stage A plugin_state");
    if (dlclose(h) != 0) FAIL("stage A dlclose");
    if (dlsym(h, "plugin_state") || !dlerror()) FAIL("closed handle still resolves");
    if (dlopen(plug_path, RTLD_NOW | RTLD_NOLOAD) || !dlerror()) FAIL("NOLOAD sees an unloaded image");

    /* Stage B: reload re-initializes from scratch. */
    write(2, "SB\n", 3);
    h = dlopen(plug_path, RTLD_NOW);
    if (!h) FAIL("stage B dlopen");
    ps = (int (*)(void))dlsym(h, "plugin_state");
    if (!ps || ps() != 7) FAIL("stage B plugin_state");
    if (dlclose(h) != 0) FAIL("stage B dlclose");

    /* Stage D: dependent pinning + cascade orphan unload. */
    write(2, "SD\n", 3);
    void *hu = dlopen(user_path, RTLD_NOW);
    if (!hu) FAIL("stage D dlopen user");
    int (*uc)(void) = (int (*)(void))dlsym(hu, "user_call");
    if (!uc || uc() != 7) FAIL("stage D user_call");
    h = dlopen(plug_path, RTLD_NOW);           /* explicit handle over the dependency */
    if (!h) FAIL("stage D dlopen plug");
    if (dlclose(h) != 0) FAIL("stage D dlclose plug handle");
    if (uc() != 7) FAIL("unloaded a dependency still in use");
    if (dlclose(hu) != 0) FAIL("stage D dlclose user");
    if (dlopen(user_path, RTLD_NOW | RTLD_NOLOAD) || !dlerror()) FAIL("user still loaded");

    /* Stage E: RTLD_NODELETE pins the image across close. */
    write(2, "SE\n", 3);
    h = dlopen(plug_path, RTLD_NOW | RTLD_NODELETE);
    if (!h) FAIL("stage E dlopen");
    if (dlclose(h) != 0) FAIL("stage E dlclose");
    h = dlopen(plug_path, RTLD_NOW);
    if (!h) FAIL("stage E re-dlopen");
    ps = (int (*)(void))dlsym(h, "plugin_state");
    if (!ps || ps() != 7) FAIL("stage E plugin_state after pin");
    if (dlclose(h) != 0) FAIL("stage E final close");

    write(2, "DONE\n", 5);
    printf("DLCLOSE_ALL_OK\n");
    return 0;
}
