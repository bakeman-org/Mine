/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/vm_param.h>
#include <malloc/malloc.h>
#include <stdlib.h>

static size_t zone_size(malloc_zone_t *zone, const void *pointer) {
    (void)zone;
    return malloc_size(pointer);
}
static void *zone_malloc(malloc_zone_t *zone, size_t size) {
    (void)zone;
    return malloc(size);
}
static void *zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    (void)zone;
    return calloc(count, size);
}
static void *zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    (void)zone;
    void *result = NULL;
    int error = posix_memalign(&result, alignment, size);
    if (error) errno = error;
    return result;
}
static void *zone_valloc(malloc_zone_t *zone, size_t size) {
    return zone_memalign(zone, PAGE_SIZE, size);
}
static void *zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    (void)zone;
    return realloc(pointer, size);
}
static void zone_free(malloc_zone_t *zone, void *pointer) {
    (void)zone;
    free(pointer);
}
static void zone_free_definite(malloc_zone_t *zone, void *pointer, size_t size) {
    if (pointer && size != malloc_size(pointer)) abort();
    zone_free(zone, pointer);
}
static void zone_destroy(malloc_zone_t *zone) { (void)zone; abort(); }

static malloc_zone_t default_zone = {
    .size = zone_size, .malloc = zone_malloc, .calloc = zone_calloc, .valloc = zone_valloc,
    .free = zone_free, .realloc = zone_realloc, .destroy = zone_destroy,
    .zone_name = "Mine default zone", .version = 6, .memalign = zone_memalign,
    .free_definite_size = zone_free_definite,
};
malloc_zone_t *malloc_default_zone(void) { return &default_zone; }
malloc_zone_t *malloc_zone_from_ptr(const void *pointer) {
    return malloc_size(pointer) ? &default_zone : NULL;
}
void *malloc_zone_malloc(malloc_zone_t *zone, size_t size) { return zone->malloc(zone, size); }
void *malloc_zone_calloc(malloc_zone_t *zone, size_t count, size_t size) {
    return zone->calloc(zone, count, size);
}
void *malloc_zone_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    return zone->realloc(zone, pointer, size);
}
void *malloc_zone_valloc(malloc_zone_t *zone, size_t size) { return zone->valloc(zone, size); }
void *malloc_zone_memalign(malloc_zone_t *zone, size_t alignment, size_t size) {
    if (zone->version < 5 || !zone->memalign) {
        errno = ENOTSUP;
        return NULL;
    }
    return zone->memalign(zone, alignment, size);
}
void malloc_zone_free(malloc_zone_t *zone, void *pointer) { zone->free(zone, pointer); }
unsigned malloc_zone_batch_malloc(malloc_zone_t *zone, size_t size, void **out, unsigned count) {
    if (zone->batch_malloc) return zone->batch_malloc(zone, size, out, count);
    unsigned done = 0;
    while (done < count && (out[done] = zone->malloc(zone, size))) ++done;
    return done;
}
/* A created zone is a named view over the same ARM allocator: blocks are not
 * segregated, so a zone pointer never owns a distinct arena. Reporting that
 * honestly matters because malloc_zone_from_ptr() must keep answering with the
 * default zone for every live block. */
malloc_zone_t *malloc_create_zone(vm_size_t initial, unsigned flags) {
    (void)initial; /* Arenas grow on demand. */
    if (flags) {
        errno = ENOTSUP;
        return NULL;
    }
    malloc_zone_t *zone = malloc(sizeof(*zone));
    if (!zone) return NULL;
    *zone = default_zone;
    zone->zone_name = "Mine allocation zone";
    return zone;
}
void malloc_destroy_zone(malloc_zone_t *zone) {
    // Only zones returned by malloc_create_zone() are owned here; the default
    // zone is static storage and is never freed.
    if (!zone || zone == &default_zone) return;
    free(zone);
}
void malloc_set_zone_name(malloc_zone_t *zone, const char *name) {
    if (!zone) return;
    if (!name) {
        if (zone != &default_zone) zone->zone_name = NULL;
        return;
    }
    // zone_name is caller-visible; keep the copy inside the zone's own arena so
    // it is released with the zone rather than pointing at guest stack memory.
    size_t length = strlen(name) + 1;
    char *copy = zone->malloc(zone, length);
    if (!copy) return;
    memcpy(copy, name, length);
    zone->zone_name = copy;
}
const char *malloc_get_zone_name(malloc_zone_t *zone) {
    return zone ? zone->zone_name : NULL;
}
void malloc_zone_batch_free(malloc_zone_t *zone, void **pointers, unsigned count) {
    if (zone->batch_free) {
        zone->batch_free(zone, pointers, count);
        return;
    }
    for (unsigned i = 0; i < count; ++i) zone->free(zone, pointers[i]);
}
