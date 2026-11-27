/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <unistd.h>

_Static_assert(sizeof(uintptr_t) == sizeof(void *), "Darwin guest pointer width");

#ifdef MINE_UNSIGNED_CALLBACK_DYLIB
const int boundary_data __attribute__((section("__TEXT,__const"))) = 37;
static pthread_once_t plain_once = PTHREAD_ONCE_INIT;
static int plain_calls;
static void plain_initialize(void) { ++plain_calls; }
int boundary_unsigned(int value) {
    typedef int (*Entry)(int);
    Entry plain = (Entry)dlsym(RTLD_DEFAULT, "boundary_unsigned_target");
    if (!plain || pthread_once(&plain_once, plain_initialize) || plain_calls != 1) return -1;
    return plain(value) + boundary_data;
}
int boundary_unsigned_target(int value) { return value + 2; }
void *bsearch(const void *key, const void *base, size_t count, size_t size,
              int (*compare)(const void *, const void *)) {
    (void)key;
    (void)count;
    (void)size;
    (void)compare;
    return (void *)base;
}
#else

#define CHECK(condition) do { if (!(condition)) return __LINE__; } while (0)
extern int __cxa_atexit(void (*function)(void *), void *argument, void *dso);
extern void __cxa_finalize(void *dso);
extern void _tlv_atexit(void (*function)(void *), void *object);

static pthread_key_t key;
static pthread_once_t once = PTHREAD_ONCE_INIT;
static unsigned once_calls, key_result, tlv_result, finalize_result;
static unsigned thread_value = 17, tlv_value = 51, finalize_value = 19;
static unsigned images_added, images_removed;
static const void *last_added;
static volatile sig_atomic_t delivered;
static void (*volatile installable_handler)(int);

static void initialize(void) { ++once_calls; }
static void signal_handler(int number) { delivered += number; }
static void destroy_key(void *value) { key_result = *(unsigned *)value; }
static void destroy_tlv(void *value) { tlv_result = *(unsigned *)value; }
static void finalize(void *value) { finalize_result = *(unsigned *)value; }
static void image_added(const void *header, long slide) {
    (void)slide;
    last_added = header;
    if (header) ++images_added;
}
static void image_removed(const struct mach_header *header, long slide) {
    (void)slide;
    if (header && header == last_added) ++images_removed;
}
static void exit_callback(void) {
    static const char message[] = "arm64e atexit callback\n";
    (void)write(STDOUT_FILENO, message, sizeof(message) - 1);
}
static void *worker(void *value) {
    _tlv_atexit(destroy_tlv, &tlv_value);
    if (pthread_once(&once, initialize) || pthread_setspecific(key, value)) return NULL;
    return value;
}
static int compare(const void *left, const void *right) {
    const int a = *(const int *)left, b = *(const int *)right;
    return (a > b) - (a < b);
}

int main(int argc, char **argv) {
    typedef void *(*Start)(void *);
    typedef int (*Create)(pthread_t *, const pthread_attr_t *, Start, void *);
    typedef int (*Entry)(int);
    pthread_t thread;
    installable_handler = signal_handler;
    if (argc > 1) {
        if (argv[1][0] == 'g') {
            struct sigaction invalid = {.sa_handler = installable_handler};
            uintptr_t bits;
            __builtin_memcpy(&bits, &invalid.sa_handler, sizeof(bits));
            bits ^= UINT64_C(1) << 48;
            __builtin_memcpy(&invalid.sa_handler, &bits, sizeof(bits));
            return sigaction(SIGUSR1, &invalid, NULL);
        }
        Start original = worker;
        uintptr_t bits;
        __builtin_memcpy(&bits, &original, sizeof(bits));
        bits ^= UINT64_C(1) << 48;
        Start changed;
        __builtin_memcpy(&changed, &bits, sizeof(bits));
        if (argv[1][0] == 's') {
            int values[] = {2, 1};
            int (*original_compare)(const void *, const void *) = compare;
            __builtin_memcpy(&bits, &original_compare, sizeof(bits));
            bits ^= UINT64_C(1) << 48;
            int (*changed_compare)(const void *, const void *);
            __builtin_memcpy(&changed_compare, &bits, sizeof(bits));
            qsort(values, 2, sizeof(values[0]), changed_compare);
            return 0;
        }
        return pthread_create(&thread, NULL, changed, &thread_value);
    }

    pthread_key_t optional;
    CHECK(!pthread_key_create(&optional, NULL) && !pthread_key_delete(optional));
    CHECK(!pthread_key_create(&key, destroy_key));
    CHECK(!pthread_create(&thread, NULL, worker, &thread_value));
    void *value = NULL;
    CHECK(!pthread_join(thread, &value) && value == &thread_value);
    CHECK(key_result == 17 && tlv_result == 51 && once_calls == 1);

    Create create = (Create)dlsym(RTLD_DEFAULT, "pthread_create");
    CHECK(create && !dlerror());
    key_result = tlv_result = 0;
    CHECK(!create(&thread, NULL, worker, &thread_value));
    CHECK(!pthread_join(thread, &value) && value == &thread_value);
    CHECK(key_result == 17 && tlv_result == 51 && once_calls == 1);
    CHECK(!pthread_key_delete(key));

    int values[] = {41, 1, 27, 8};
    qsort(values, 4, sizeof(values[0]), compare);
    CHECK(values[0] == 1 && values[1] == 8 && values[2] == 27 && values[3] == 41);
    int needle = 27;
    CHECK(bsearch(&needle, values, 4, sizeof(values[0]), compare) == &values[2]);

    _dyld_register_func_for_add_image(image_added);
    _dyld_register_func_for_remove_image(image_removed);
    CHECK(images_added > 1 && images_removed == 0);
    unsigned before_open = images_added;
    void *module = dlopen("@loader_path/libplain.dylib", RTLD_NOW | RTLD_FIRST | RTLD_GLOBAL);
    CHECK(module && !dlerror() && images_added == before_open + 1);
    Entry call = (Entry)dlsym(module, "boundary_unsigned");
    const int *data = dlsym(module, "boundary_data");
    CHECK(call && data && *data == 37 && call(3) == 42);
    typedef void *(*Search)(const void *, const void *, size_t, size_t, int (*)(const void *, const void *));
    Search custom_search = (Search)dlsym(module, "bsearch");
    CHECK(custom_search && custom_search(&needle, values, 4, sizeof(values[0]), NULL) == &values[0]);
    CHECK(!dlsym(module, "missing_boundary_export") && dlerror());
    CHECK(!dlclose(module) && images_removed == 1);

    CHECK(!__cxa_atexit(finalize, &finalize_value, &finalize_value));
    __cxa_finalize(&finalize_value);
    CHECK(finalize_result == 19);
    CHECK(!atexit(exit_callback));

    struct sigaction disposition = {.sa_handler = installable_handler, .sa_flags = SA_RESTART};
    struct sigaction previous, queried;
    CHECK(!sigaddset(&disposition.sa_mask, SIGUSR2));
    CHECK(!sigaction(SIGUSR1, &disposition, &previous) && previous.sa_handler == SIG_DFL);
    CHECK(!raise(SIGUSR1) && delivered == SIGUSR1);
    typedef int (*Sigaction)(int, const struct sigaction *, struct sigaction *);
    Sigaction sigaction_symbol = (Sigaction)dlsym(RTLD_DEFAULT, "sigaction");
    CHECK(sigaction_symbol && !sigaction_symbol(SIGUSR1, NULL, &queried));
    CHECK(queried.sa_flags == SA_RESTART && sigismember(&queried.sa_mask, SIGUSR2) == 1);
    queried.sa_handler(SIGUSR2);
    CHECK(delivered == SIGUSR1 + SIGUSR2);
    void (*prior)(int) = signal(SIGUSR1, SIG_IGN);
    CHECK(prior == signal_handler && !raise(SIGUSR1) && delivered == SIGUSR1 + SIGUSR2);
    prior(SIGUSR2);
    CHECK(delivered == SIGUSR1 + SIGUSR2 * 2);
    CHECK(signal(SIGUSR1, SIG_DFL) == SIG_IGN);
    CHECK(signal(0, SIG_DFL) == SIG_ERR);
    return 0;
}
#endif
