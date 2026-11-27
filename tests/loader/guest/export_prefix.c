/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 2)
        return 1;
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_FIRST);
    if (!library) {
        fprintf(stderr, "%s\n", dlerror());
        return 2;
    }
    /* The fixture declares absolute (non-pointer, non-slid) Mach-O exports. */
    if ((uintptr_t)dlsym(library, "a") != 17 || (uintptr_t)dlsym(library, "ab") != 34)
        return 3;
    puts("exports:prefix and extension");
    return dlclose(library) != 0;
}
