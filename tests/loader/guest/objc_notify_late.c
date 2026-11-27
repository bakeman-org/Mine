/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
__attribute__((section("__DATA,__objc_imageinfo"), used)) static const uint32_t image_info[2] = {0,
                                                                                                 0};
__attribute__((section("__DATA,__mine_phase"), used)) static unsigned phase;
static unsigned maps, inits, unmaps;
static void *nested;
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-late:%d\n", __LINE__);                                           \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
__attribute__((constructor)) static void initialize(void) {
    phase = 3;
}
static unsigned *image_phase(const struct mach_header *header) {
    unsigned long size = 0;
    unsigned *p = (void *)getsectiondata((const void *)header, "__DATA", "__mine_phase", &size);
    REQUIRE(p && size == sizeof(*p));
    return p;
}
static void mapped(unsigned count, const char *const paths[],
                   const struct mach_header *const headers[]) {
    for (unsigned i = 0; i < count; ++i) {
        unsigned *p = image_phase(headers[i]);
        REQUIRE(paths[i] && (*p == 0 || (p == &phase && *p == 3)));
        if (p != &phase)
            *p = 1;
        ++maps;
    }
    if (maps == 1) {
        nested = dlopen("@rpath/libobjc_late_image.dylib", RTLD_NOW);
        REQUIRE(nested);
    }
}
static void initializing(const char *path, const struct mach_header *header) {
    unsigned *p = image_phase(header);
    REQUIRE(path && (*p == 1 || (p == &phase && *p == 3)));
    if (p != &phase)
        *p = 2;
    ++inits;
}
static void unmapped(const char *path, const struct mach_header *header) {
    REQUIRE(path && header);
    ++unmaps;
}
int main(void) {
    REQUIRE(phase == 3);
    _dyld_objc_notify_register(mapped, initializing, unmapped);
    unsigned (*value)(void) = (void *)dlsym(nested, "objc_late_value");
    REQUIRE(value && value() == 3 && maps == 2 && inits == 2 && !unmaps);
    REQUIRE(!dlclose(nested) && !unmaps);
    puts("objc-loader:late-registration initialized-replay recursive-batch no-duplicates");
    return 0;
}
