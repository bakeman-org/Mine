/* SPDX-License-Identifier: MIT
 * Darwin unfair locks are 32-bit ownership words. An odd thread port is the
 * owner; clearing bit zero tells an inlined unlock that waiters need waking.
 * Linux objects never occupy the guest lock and no address registry is needed.
 */
#include <os/lock_private.h>
#include <pthread.h>

#if defined(__arm64__)
#define mine_host_lock_wait mine_host_arm64_lock_wait
#define mine_host_lock_wake mine_host_arm64_lock_wake
#endif
extern int mine_host_lock_wait(uint32_t *, uint32_t);
extern int mine_host_lock_wake(uint32_t *);

static uint32_t self_port(void) {
    uint32_t value = pthread_mach_thread_np(pthread_self());
    if (value <= 1 || !(value & 1) || value == UINT32_MAX)
        __builtin_trap();
    return value;
}
static bool owned(const os_unfair_lock *lock, uint32_t owner) {
    uint32_t value = __atomic_load_n(&lock->_os_unfair_lock_opaque, __ATOMIC_RELAXED);
    return value && (value | 1u) == owner;
}
static void options_valid(os_unfair_lock_options_t options) {
    if (options & ~(OS_UNFAIR_LOCK_DATA_SYNCHRONIZATION | OS_UNFAIR_LOCK_ADAPTIVE_SPIN))
        __builtin_trap();
}
void os_unfair_lock_lock_no_tsd(os_unfair_lock_t lock, os_unfair_lock_options_t options,
                                uint32_t owner) {
    options_valid(options);
    if (owner <= 1 || !(owner & 1) || owner == UINT32_MAX)
        __builtin_trap();
    bool waited = false;
    unsigned spins = options & OS_UNFAIR_LOCK_ADAPTIVE_SPIN ? 64 : 0;
    for (;;) {
        uint32_t expected = 0;
        /* A woken waiter keeps the contention bit, passing wakeups on to the
         * rest of the queue even if it races with another fast acquisition. */
        if (__atomic_compare_exchange_n(&lock->_os_unfair_lock_opaque, &expected,
                                        waited ? owner & ~1u : owner, false, __ATOMIC_ACQUIRE,
                                        __ATOMIC_RELAXED))
            return;
        if ((expected | 1u) == owner)
            __builtin_trap();
        if (spins) {
            --spins;
#if defined(__arm64__)
            __asm__ volatile("yield");
#else
            __asm__ volatile("pause");
#endif
            continue;
        }
        uint32_t contended = expected & ~1u;
        if (!__atomic_compare_exchange_n(&lock->_os_unfair_lock_opaque, &expected, contended, false,
                                         __ATOMIC_RELAXED, __ATOMIC_RELAXED))
            continue;
        waited = true;
        if (mine_host_lock_wait(&lock->_os_unfair_lock_opaque, contended))
            __builtin_trap();
    }
}
void os_unfair_lock_lock_with_options(os_unfair_lock_t lock, os_unfair_lock_options_t options) {
    os_unfair_lock_lock_no_tsd(lock, options, self_port());
}
void os_unfair_lock_lock(os_unfair_lock_t lock) {
    os_unfair_lock_lock_with_options(lock, OS_UNFAIR_LOCK_NONE);
}
bool os_unfair_lock_trylock(os_unfair_lock_t lock) {
    uint32_t expected = 0;
    return __atomic_compare_exchange_n(&lock->_os_unfair_lock_opaque, &expected, self_port(), false,
                                       __ATOMIC_ACQUIRE, __ATOMIC_RELAXED);
}
void os_unfair_lock_unlock_no_tsd(os_unfair_lock_t lock, uint32_t owner) {
    if (owner <= 1 || !(owner & 1) || owner == UINT32_MAX)
        __builtin_trap();
    uint32_t previous = __atomic_exchange_n(&lock->_os_unfair_lock_opaque, 0, __ATOMIC_RELEASE);
    if (!previous || (previous | 1u) != owner)
        __builtin_trap();
    if (!(previous & 1) && mine_host_lock_wake(&lock->_os_unfair_lock_opaque))
        __builtin_trap();
}
void os_unfair_lock_unlock(os_unfair_lock_t lock) {
    os_unfair_lock_unlock_no_tsd(lock, self_port());
}
void os_unfair_lock_assert_owner(const os_unfair_lock *lock) {
    if (!owned(lock, self_port()))
        __builtin_trap();
}
void os_unfair_lock_assert_not_owner(const os_unfair_lock *lock) {
    if (owned(lock, self_port()))
        __builtin_trap();
}
void os_unfair_recursive_lock_lock_with_options(os_unfair_recursive_lock_t lock,
                                                os_unfair_lock_options_t options) {
    options_valid(options);
    uint32_t self = self_port();
    if (owned(&lock->ourl_lock, self)) {
        if (lock->ourl_count == UINT32_MAX)
            __builtin_trap();
        ++lock->ourl_count;
    } else {
        os_unfair_lock_lock_no_tsd(&lock->ourl_lock, options, self);
    }
}
bool os_unfair_recursive_lock_trylock(os_unfair_recursive_lock_t lock) {
    if (owned(&lock->ourl_lock, self_port())) {
        if (lock->ourl_count == UINT32_MAX)
            __builtin_trap();
        ++lock->ourl_count;
        return true;
    }
    return os_unfair_lock_trylock(&lock->ourl_lock);
}
void os_unfair_recursive_lock_unlock(os_unfair_recursive_lock_t lock) {
    uint32_t self = self_port();
    if (!owned(&lock->ourl_lock, self))
        __builtin_trap();
    if (lock->ourl_count)
        --lock->ourl_count;
    else
        os_unfair_lock_unlock_no_tsd(&lock->ourl_lock, self);
}
bool os_unfair_recursive_lock_tryunlock4objc(os_unfair_recursive_lock_t lock) {
    if (!owned(&lock->ourl_lock, self_port()))
        return false;
    os_unfair_recursive_lock_unlock(lock);
    return true;
}
bool os_unfair_recursive_lock_owned(os_unfair_recursive_lock_t lock) {
    return owned(&lock->ourl_lock, self_port());
}
