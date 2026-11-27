/* SPDX-License-Identifier: MIT
 * Notification observer used only inside a temporary test runtime. Never
 * installed as libobjc or used as a substitute for the upstream runtime. */
#include <dlfcn.h>
#include <mach-o/dyld_priv.h>
#include <mach-o/getsect.h>
#include <stdio.h>
#include <stdlib.h>
struct ObjcTestTag {
    unsigned id, phase;
};
static struct ObjcTestTag *tags[6];
static unsigned bootstraps, constructors, mappings, initializations, unmappings;
static int nested;
#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-observer:%d\n", __LINE__);                                       \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static struct ObjcTestTag *tag(const struct mach_header *header) {
    unsigned long size = 0;
    struct ObjcTestTag *p =
        (void *)getsectiondata((const void *)header, "__DATA", "__mine_tag", &size);
    REQUIRE(p && size == sizeof(*p) && p->id > 0 && p->id < 5);
    return p;
}
static void mapped(unsigned count, const char *const paths[],
                   const struct mach_header *const headers[]) {
    for (unsigned i = 0; i < count; ++i) {
        struct ObjcTestTag *p = tag(headers[i]);
        REQUIRE(paths[i] && !tags[p->id] && p->phase == 0);
        REQUIRE(dyld_image_header_containing_address(p) == headers[i]);
        tags[p->id] = p;
        p->phase = 1;
        ++mappings;
    }
    if (!nested) {
        nested = 1;
        void *handle = dlopen("@rpath/libobjc_nested.dylib", RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
        REQUIRE(handle);
        int (*value)(void) = (void *)dlsym(handle, "objc_nested_value");
        REQUIRE(value && value() == 3 && !dlclose(handle));
    }
}
static void initializing(const char *path, const struct mach_header *header) {
    struct ObjcTestTag *p = tag(header);
    REQUIRE(path && tags[p->id] == p && p->phase == 1);
    if (p->id == 1 || p->id == 3)
        REQUIRE(tags[2] && tags[2]->phase == 3);
    p->phase = 2;
    ++initializations;
}
static void unmapped(const char *path, const struct mach_header *header) {
    REQUIRE(path && tag(header));
    ++unmappings;
}
void _objc_init(void) {
    REQUIRE(++bootstraps == 1 && stdin && stdout && stderr);
    _dyld_objc_notify_register(mapped, initializing, unmapped);
}
__attribute__((constructor)) static void initialize_observer(void) {
    REQUIRE(bootstraps == 1 && ++constructors == 1);
}
void objc_observer_constructed(unsigned id, struct ObjcTestTag *p) {
    REQUIRE(id > 0 && id < 5 && constructors == 1 && tags[id] == p && p->phase == 2);
    p->phase = 3;
}
int objc_observer_check(unsigned count) {
    return bootstraps == 1 && constructors == 1 && mappings == count && initializations == count &&
           !unmappings;
}
