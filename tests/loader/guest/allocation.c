/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <malloc/malloc.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

_Static_assert(sizeof(malloc_zone_t) == 152, "Darwin zone ABI");
_Static_assert(offsetof(malloc_zone_t, version) == 104, "Darwin zone version");
_Static_assert(offsetof(malloc_zone_t, memalign) == 112, "Darwin aligned callback");
_Static_assert(sizeof(malloc_statistics_t) == 32, "Darwin allocation statistics");
#define REQUIRE(condition)                                                                         \
    do {                                                                                           \
        if (!(condition)) {                                                                        \
            fprintf(stderr, "allocation:%d: %s\n", __LINE__, #condition);                          \
            exit(1);                                                                               \
        }                                                                                          \
    } while (0)

static malloc_zone_t *thread_zone;
static void *allocate_worker(void *argument) {
    unsigned char value = (uintptr_t)argument;
    for (unsigned i = 0; i != 200; ++i) {
        unsigned char *p = malloc_zone_malloc(thread_zone, 17 + i);
        REQUIRE(p && malloc_zone_from_ptr(p) == thread_zone);
        memset(p, value, 17 + i);
        p = realloc(p, 500 + i);
        REQUIRE(p && malloc_size(p) >= 500 + i && malloc_zone_from_ptr(p) == thread_zone);
        for (unsigned n = 0; n != 17 + i; ++n)
            REQUIRE(p[n] == value);
        free(p);
    }
    return NULL;
}

static _Alignas(16) unsigned char pool[4][256];
static unsigned used[4], custom_frees, custom_reallocs, custom_destroyed, custom_free_errno;
static size_t custom_size(malloc_zone_t *zone, const void *pointer) {
    (void)zone;
    for (unsigned i = 0; i != 4; ++i)
        if (pointer == pool[i] && used[i])
            return sizeof(pool[i]);
    return 0;
}
static void *custom_malloc(malloc_zone_t *zone, size_t size) {
    (void)zone;
    if (size <= sizeof(pool[0])) {
        for (unsigned i = 0; i != 4; ++i)
            if (!used[i]) {
                used[i] = 1;
                return pool[i];
            }
    }
    errno = ENOMEM;
    return NULL;
}
static void custom_free(malloc_zone_t *zone, void *pointer) {
    if (!pointer)
        return;
    REQUIRE(custom_size(zone, pointer));
    for (unsigned i = 0; i != 4; ++i)
        if (pointer == pool[i])
            used[i] = 0;
    ++custom_frees;
    if (custom_free_errno)
        errno = (int)custom_free_errno;
}
static void *custom_realloc(malloc_zone_t *zone, void *pointer, size_t size) {
    if (!pointer)
        return custom_malloc(zone, size);
    REQUIRE(custom_size(zone, pointer));
    ++custom_reallocs;
    if (size <= sizeof(pool[0]))
        return pointer;
    errno = ENOMEM;
    return NULL;
}
static void custom_stats(malloc_zone_t *zone, malloc_statistics_t *out) {
    (void)zone;
    unsigned blocks = used[0] + used[1] + used[2] + used[3];
    *out = (malloc_statistics_t){blocks, blocks * sizeof(pool[0]), sizeof(pool), sizeof(pool)};
}
static void custom_destroy(malloc_zone_t *zone) {
    (void)zone;
    REQUIRE(!malloc_zone_from_ptr(pool[0]));
    memset(used, 0, sizeof(used));
    custom_destroyed = 1;
}
static malloc_introspection_t custom_introspection = {.statistics = custom_stats};
static malloc_zone_t custom = {.size = custom_size,
                               .malloc = custom_malloc,
                               .free = custom_free,
                               .realloc = custom_realloc,
                               .destroy = custom_destroy,
                               .introspect = &custom_introspection,
                               .version = 6};

/* Hold one size callback open while another thread removes that zone. A second
 * pointer lets the test observe registry removal without blocking in that callback. */
static pthread_mutex_t callback_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t callback_cond = PTHREAD_COND_INITIALIZER;
static int callback_entered, callback_release, lifetime_destroyed;
static char lifetime_pointer, lifetime_sentinel;
static size_t lifetime_size(malloc_zone_t *zone, const void *pointer) {
    (void)zone;
    if (pointer == &lifetime_sentinel)
        return 1;
    if (pointer != &lifetime_pointer)
        return 0;
    pthread_mutex_lock(&callback_lock);
    callback_entered = 1;
    pthread_cond_broadcast(&callback_cond);
    while (!callback_release)
        pthread_cond_wait(&callback_cond, &callback_lock);
    REQUIRE(!__atomic_load_n(&lifetime_destroyed, __ATOMIC_ACQUIRE));
    pthread_mutex_unlock(&callback_lock);
    return 1;
}
static void lifetime_destroy(malloc_zone_t *zone) {
    (void)zone;
    __atomic_store_n(&lifetime_destroyed, 1, __ATOMIC_RELEASE);
}
static malloc_zone_t lifetime_zone = {.size = lifetime_size,
                                      .malloc = custom_malloc,
                                      .free = custom_free,
                                      .destroy = lifetime_destroy};
static void *lookup_worker(void *argument) {
    REQUIRE(malloc_zone_from_ptr(argument) == &lifetime_zone);
    return NULL;
}
static void *destroy_worker(void *argument) {
    malloc_destroy_zone(argument);
    return NULL;
}
static void check_custom_lifetime(void) {
    malloc_zone_register(&lifetime_zone);
    pthread_t lookup, destroy;
    REQUIRE(!pthread_create(&lookup, NULL, lookup_worker, &lifetime_pointer));
    pthread_mutex_lock(&callback_lock);
    while (!callback_entered)
        pthread_cond_wait(&callback_cond, &callback_lock);
    pthread_mutex_unlock(&callback_lock);
    REQUIRE(!pthread_create(&destroy, NULL, destroy_worker, &lifetime_zone));
    while (malloc_zone_from_ptr(&lifetime_sentinel))
        sched_yield();
    REQUIRE(!__atomic_load_n(&lifetime_destroyed, __ATOMIC_ACQUIRE));
    pthread_mutex_lock(&callback_lock);
    callback_release = 1;
    pthread_cond_broadcast(&callback_cond);
    pthread_mutex_unlock(&callback_lock);
    REQUIRE(!pthread_join(lookup, NULL) && !pthread_join(destroy, NULL));
    REQUIRE(__atomic_load_n(&lifetime_destroyed, __ATOMIC_ACQUIRE));
}

int main(int argc, char **argv) {
    malloc_zone_t *default_zone = malloc_default_zone();
    malloc_zone_t *zone = malloc_create_zone(4096, 0);
    REQUIRE(zone && zone != default_zone && default_zone->version == 6);
    if (argc > 1 && !strcmp(argv[1], "cross-zone")) {
        malloc_zone_free(zone, malloc(64));
        return 99;
    }
    int stack_value;
    REQUIRE(!malloc_size(NULL) && !malloc_size(&stack_value) && !malloc_size("static"));
    REQUIRE(!malloc_zone_from_ptr(&stack_value));
    errno = 73;
    unsigned char *p = malloc(17);
    REQUIRE(p && !((uintptr_t)p % 16) && malloc_size(p) == 32);
    REQUIRE(malloc_zone_from_ptr(p) == default_zone && !malloc_size(p + 1) && errno == 73);
    REQUIRE(!malloc_size(p + 16) && !malloc_zone_from_ptr(p + 16));
    malloc_zone_t *purgeable = malloc_default_purgeable_zone();
    REQUIRE(purgeable && !purgeable->size(purgeable, p));
    memset(p, 0x6b, 17);
    REQUIRE(!realloc(p, SIZE_MAX) && p[0] == 0x6b && malloc_size(p) == 32);
    p = realloc(p, 32768);
    REQUIRE(p && malloc_size(p) >= 32768);
    for (unsigned i = 0; i != 17; ++i)
        REQUIRE(p[i] == 0x6b);
    REQUIRE(!realloc(p, SIZE_MAX) && errno == ENOMEM && p[0] == 0x6b && malloc_size(p) >= 32768);
    p = realloc(p, 0);
    REQUIRE(p && malloc_size(p));
    free(p);
    REQUIRE(!calloc(SIZE_MAX, 2) && errno == ENOMEM);
    // objc4 validates the exact 32-byte capacity of class_rw_t allocations.
    p = calloc(1, 32);
    REQUIRE(p && malloc_size(p) == 32 && malloc_good_size(32) == 32);
    for (unsigned i = 0; i < 32; ++i)
        REQUIRE(!p[i]);
    memset(p, 0x53, 32);
    p = realloc(p, 33);
    REQUIRE(p && malloc_size(p) == 48);
    for (unsigned i = 0; i < 32; ++i)
        REQUIRE(p[i] == 0x53);
    memset(p + 32, 0x71, 16); // Advertised padding is real writable storage.
    free(p);
    for (size_t size = 0; size <= 65536; size = size ? size * 2 : 1) {
        size_t good = malloc_good_size(size);
        p = malloc(good);
        REQUIRE(good >= size && p && malloc_size(p) >= good);
        free(p);
    }
    void *aligned = (void *)0x1234;
    errno = 73;
    REQUIRE(posix_memalign(&aligned, 0, 1) == EINVAL && aligned == (void *)0x1234 && errno == 73);
    REQUIRE(posix_memalign(&aligned, 4, 1) == EINVAL && aligned == (void *)0x1234 && errno == 73);
    REQUIRE(posix_memalign(&aligned, 24, 1) == EINVAL && aligned == (void *)0x1234 && errno == 73);
    REQUIRE(!posix_memalign(&aligned, 256, 513) && !((uintptr_t)aligned % 256) && errno == 73);
    REQUIRE(malloc_zone_from_ptr(aligned) == default_zone && malloc_size(aligned) >= 513);
    free(aligned);
    char *formatted;
    REQUIRE(asprintf(&formatted, "%s:%d", "heap", 7) == 6);
    char *cwd = getcwd(NULL, 0), *resolved = realpath(".", NULL);
    REQUIRE(cwd && resolved && !strcmp(cwd, resolved));
    REQUIRE(malloc_zone_from_ptr(formatted) == default_zone && malloc_size(formatted) >= 7);
    REQUIRE(!strcmp(formatted, "heap:7") && !(malloc_size(formatted) % 16));
    REQUIRE(malloc_zone_from_ptr(cwd) == default_zone && malloc_size(cwd) > strlen(cwd));
    REQUIRE(malloc_zone_from_ptr(resolved) == default_zone &&
            malloc_size(resolved) > strlen(resolved));
    free(formatted);
    free(cwd);
    free(resolved);

    char name[] = "object arena";
    malloc_set_zone_name(zone, name);
    name[0] = '!';
    REQUIRE(!strcmp(malloc_get_zone_name(zone), "object arena"));
    malloc_set_zone_name(zone, "renamed arena");
    REQUIRE(!strcmp(malloc_get_zone_name(zone), "renamed arena"));
    REQUIRE(malloc_zone_from_ptr(malloc_get_zone_name(zone)) == zone);
    malloc_set_zone_name(zone, NULL);
    malloc_statistics_t stats, total, default_stats;
    malloc_zone_statistics(zone, &stats);
    REQUIRE(!stats.blocks_in_use && !stats.size_in_use);
    p = malloc_zone_calloc(zone, 31, 3);
    REQUIRE(p && malloc_zone_from_ptr(p) == zone && zone->size(zone, p) >= 93);
    for (unsigned i = 0; i != 93; ++i)
        REQUIRE(!p[i]);
    unsigned char *page = malloc_zone_valloc(zone, 4097);
    REQUIRE(page && !((uintptr_t)page % 4096));
    for (unsigned i = 0; i != 4097; ++i)
        REQUIRE(!page[i]);
    aligned = zone->memalign(zone, 128, 333);
    REQUIRE(aligned && !((uintptr_t)aligned % 128));
    malloc_zone_statistics(zone, &stats);
    REQUIRE(stats.blocks_in_use == 3 &&
            stats.size_in_use == malloc_size(p) + malloc_size(page) + malloc_size(aligned));
    REQUIRE(stats.max_size_in_use >= stats.size_in_use &&
            stats.size_allocated >= stats.size_in_use);
    p = realloc(p, 900);
    REQUIRE(p && malloc_zone_from_ptr(p) == zone);
    free(p);
    zone->free_definite_size(zone, aligned, malloc_size(aligned));
    malloc_zone_free(zone, page);
    malloc_zone_statistics(zone, &stats);
    REQUIRE(!stats.blocks_in_use && !stats.size_in_use && stats.max_size_in_use >= 900);
    thread_zone = zone;
    pthread_t workers[4];
    for (uintptr_t i = 0; i != 4; ++i)
        REQUIRE(!pthread_create(&workers[i], NULL, allocate_worker, (void *)(i + 1)));
    for (unsigned i = 0; i != 4; ++i)
        REQUIRE(!pthread_join(workers[i], NULL));
    malloc_zone_statistics(zone, &stats);
    REQUIRE(!stats.blocks_in_use && !stats.size_in_use);
    p = malloc_zone_malloc(zone, 87);
    malloc_set_zone_name(zone, "unregistered arena");
    malloc_zone_unregister(zone);
    REQUIRE(!malloc_zone_from_ptr(p));
    REQUIRE(!strcmp(malloc_get_zone_name(zone), "unregistered arena"));
    malloc_zone_register(zone);
    REQUIRE(malloc_zone_from_ptr(p) == zone);
    malloc_destroy_zone(zone);
    REQUIRE(!malloc_zone_from_ptr(p));

    malloc_zone_register(&custom);
    void *batch[4];
    REQUIRE(malloc_zone_batch_malloc(&custom, 64, batch, 4) == 4);
    REQUIRE(malloc_zone_from_ptr(batch[0]) == &custom && malloc_size(batch[0]) == 256);
    REQUIRE(!malloc_zone_malloc(&custom, 1) && errno == ENOMEM);
    REQUIRE(!malloc_zone_memalign(&custom, 64, 64) && errno == ENOTSUP);
    memset(batch[0], 0x41, 64);
    REQUIRE(realloc(batch[0], 100) == batch[0] && custom_reallocs == 1 &&
            ((char *)batch[0])[63] == 0x41);
    malloc_zone_statistics(&custom, &stats);
    malloc_zone_statistics(default_zone, &default_stats);
    malloc_zone_statistics(NULL, &total);
    REQUIRE(total.blocks_in_use == default_stats.blocks_in_use + stats.blocks_in_use);
    REQUIRE(total.size_in_use == default_stats.size_in_use + stats.size_in_use);
    REQUIRE(stats.blocks_in_use == 4 && stats.size_in_use == 1024);
    custom_free_errno = EAGAIN;
    REQUIRE(!reallocf(batch[0], 1000) && errno == ENOMEM && custom_frees == 1 &&
            custom_reallocs == 2 && !used[0]);
    custom_free_errno = 0;
    malloc_zone_batch_free(&custom, batch + 1, 3);
    REQUIRE(custom_frees == 4);
    REQUIRE(malloc_zone_malloc(&custom, 1) == pool[0]);
    malloc_destroy_zone(&custom);
    REQUIRE(custom_destroyed);
    check_custom_lifetime();
    puts("allocation:ownership alignment zones statistics custom-callbacks concurrent-lifetime");
    return 0;
}
