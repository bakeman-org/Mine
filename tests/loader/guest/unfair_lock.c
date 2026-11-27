/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <os/lock_private.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>

_Static_assert(sizeof(os_unfair_lock) == 4, "Darwin unfair lock size");
_Static_assert(_Alignof(os_unfair_lock) == 4, "Darwin unfair lock alignment");
_Static_assert(sizeof(os_unfair_recursive_lock) == 8, "Darwin recursive lock size");
_Static_assert(offsetof(os_unfair_recursive_lock, ourl_count) == 4, "Darwin recursive count");

static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static os_unfair_recursive_lock recursive = OS_UNFAIR_RECURSIVE_LOCK_INIT;
static unsigned ready;
static int sum, recursive_sum;

/* Independently emulate an already compiled Darwin inline fast path. This
 * checks interoperation with its GS owner and contention-bit representation. */
static uint32_t direct_owner(void) {
    uint32_t owner;
    __asm__("movl %%gs:24, %0" : "=r"(owner));
    return owner;
}
static void inline_lock(void) {
    uint32_t empty = 0, owner = direct_owner();
    if (!__atomic_compare_exchange_n(&lock._os_unfair_lock_opaque, &empty, owner, 0,
                                     __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
        os_unfair_lock_lock_no_tsd(&lock, OS_UNFAIR_LOCK_NONE, owner);
}
static void inline_unlock(void) {
    uint32_t owner = direct_owner(), expected = owner;
    if (!__atomic_compare_exchange_n(&lock._os_unfair_lock_opaque, &expected, 0, 0,
                                     __ATOMIC_RELEASE, __ATOMIC_RELAXED))
        os_unfair_lock_unlock_no_tsd(&lock, owner);
}
static void *worker(void *unused) {
    (void)unused;
    errno = 73;
    os_unfair_lock_assert_not_owner(&lock);
    if (os_unfair_lock_trylock(&lock))
        return (void *)1;
    if (direct_owner() != pthread_mach_thread_np(pthread_self()))
        return (void *)2;
    if (os_unfair_recursive_lock_trylock(&recursive) ||
        os_unfair_recursive_lock_owned(&recursive) ||
        os_unfair_recursive_lock_tryunlock4objc(&recursive))
        return (void *)6;
    __atomic_fetch_add(&ready, 1, __ATOMIC_RELEASE);
    for (int i = 0; i < 200; ++i) {
        if (i & 1)
            inline_lock();
        else
            os_unfair_lock_lock_with_options(&lock, OS_UNFAIR_LOCK_DATA_SYNCHRONIZATION |
                                                        OS_UNFAIR_LOCK_ADAPTIVE_SPIN);
        os_unfair_lock_assert_owner(&lock);
        ++sum;
        if (i & 1)
            os_unfair_lock_unlock(&lock);
        else
            inline_unlock();
        os_unfair_recursive_lock_lock(&recursive);
        if (!os_unfair_recursive_lock_trylock(&recursive) || recursive.ourl_count != 1)
            return (void *)3;
        recursive_sum += 3;
        os_unfair_recursive_lock_unlock(&recursive);
        if (!os_unfair_recursive_lock_tryunlock4objc(&recursive))
            return (void *)4;
    }
    return errno == 73 ? NULL : (void *)5;
}
static void *foreign_unlock(void *unused) {
    (void)unused;
    os_unfair_lock_unlock(&lock);
    return NULL;
}
int main(int argc, char **argv) {
    if (argc == 2) {
        if (!strcmp(argv[1], "unowned"))
            os_unfair_lock_unlock(&lock);
        if (!strcmp(argv[1], "assert-owner"))
            os_unfair_lock_assert_owner(&lock);
        if (!strcmp(argv[1], "options"))
            os_unfair_lock_lock_with_options(&lock, 1);
        os_unfair_lock_lock(&lock);
        if (!strcmp(argv[1], "recursive"))
            os_unfair_lock_lock(&lock);
        if (!strcmp(argv[1], "assert-not-owner"))
            os_unfair_lock_assert_not_owner(&lock);
        if (!strcmp(argv[1], "foreign")) {
            pthread_t thread;
            if (pthread_create(&thread, NULL, foreign_unlock, NULL))
                return 20;
            pthread_join(thread, NULL);
        }
        return 21;
    }
    if (direct_owner() != pthread_mach_thread_np(pthread_self()) || direct_owner() <= 1 ||
        !(direct_owner() & 1))
        return 1;
    os_unfair_lock_assert_not_owner(&lock);
    inline_lock();
    if (os_unfair_lock_trylock(&lock))
        return 2;
    os_unfair_recursive_lock_lock(&recursive);
    pthread_t threads[4];
    for (int i = 0; i < 4; ++i)
        if (pthread_create(&threads[i], NULL, worker, NULL))
            return 3;
    while (__atomic_load_n(&ready, __ATOMIC_ACQUIRE) != 4 ||
           (__atomic_load_n(&lock._os_unfair_lock_opaque, __ATOMIC_RELAXED) & 1))
        sched_yield();
    os_unfair_recursive_lock_unlock(&recursive);
    inline_unlock();
    for (int i = 0; i < 4; ++i) {
        void *result;
        if (pthread_join(threads[i], &result) || result)
            return 4;
    }
    if (sum != 800 || recursive_sum != 2400 || recursive.ourl_count ||
        os_unfair_recursive_lock_owned(&recursive) ||
        os_unfair_recursive_lock_tryunlock4objc(&recursive))
        return 5;
    os_unfair_recursive_lock_lock(&recursive);
    os_unfair_recursive_lock_lock(&recursive);
    os_unfair_recursive_lock_assert_owner(&recursive);
    if (!os_unfair_recursive_lock_owned(&recursive) || recursive.ourl_count != 1 ||
        !os_unfair_recursive_lock_tryunlock4objc(&recursive) || recursive.ourl_count ||
        !os_unfair_recursive_lock_owned(&recursive) ||
        !os_unfair_recursive_lock_tryunlock4objc(&recursive) ||
        os_unfair_recursive_lock_owned(&recursive))
        return 6;
    os_unfair_recursive_lock_assert_not_owner(&recursive);
    /* An unlocked lock can be reset/reused without an external address registry. */
    lock = (os_unfair_lock)OS_UNFAIR_LOCK_INIT;
    if (!os_unfair_lock_trylock(&lock) || lock._os_unfair_lock_opaque != direct_owner())
        return 7;
    os_unfair_lock_unlock(&lock);
    puts("unfair:contention inline-owner recursive try-unlock errno");
    return 0;
}
