/* SPDX-License-Identifier: MIT */
#ifndef MINE_OS_LOCK_PRIVATE_H
#define MINE_OS_LOCK_PRIVATE_H
#include <os/lock.h>
typedef uint32_t os_unfair_lock_options_t;
#define OS_UNFAIR_LOCK_NONE 0u
#define OS_UNFAIR_LOCK_DATA_SYNCHRONIZATION 0x00010000u
#define OS_UNFAIR_LOCK_ADAPTIVE_SPIN 0x00040000u
typedef struct os_unfair_recursive_lock_s {
    os_unfair_lock ourl_lock;
    uint32_t ourl_count;
} os_unfair_recursive_lock, *os_unfair_recursive_lock_t;
#define OS_UNFAIR_RECURSIVE_LOCK_INIT {OS_UNFAIR_LOCK_INIT, 0}
#ifdef __cplusplus
extern "C" {
#endif
void os_unfair_lock_lock_with_options(os_unfair_lock_t, os_unfair_lock_options_t);
void os_unfair_lock_lock_no_tsd(os_unfair_lock_t, os_unfair_lock_options_t, uint32_t);
void os_unfair_lock_unlock_no_tsd(os_unfair_lock_t, uint32_t);
void os_unfair_recursive_lock_lock_with_options(os_unfair_recursive_lock_t,
                                                os_unfair_lock_options_t);
bool os_unfair_recursive_lock_trylock(os_unfair_recursive_lock_t);
void os_unfair_recursive_lock_unlock(os_unfair_recursive_lock_t);
bool os_unfair_recursive_lock_tryunlock4objc(os_unfair_recursive_lock_t);
bool os_unfair_recursive_lock_owned(os_unfair_recursive_lock_t);
static inline void os_unfair_recursive_lock_lock(os_unfair_recursive_lock_t lock) {
    os_unfair_recursive_lock_lock_with_options(lock, OS_UNFAIR_LOCK_NONE);
}
static inline void os_unfair_recursive_lock_assert_owner(const os_unfair_recursive_lock *lock) {
    os_unfair_lock_assert_owner(&lock->ourl_lock);
}
static inline void os_unfair_recursive_lock_assert_not_owner(const os_unfair_recursive_lock *lock) {
    os_unfair_lock_assert_not_owner(&lock->ourl_lock);
}
/* Source callers use the same entry points as independently compiled clients. */
static inline void os_unfair_lock_lock_with_options_inline(os_unfair_lock_t lock,
                                                           os_unfair_lock_options_t options) {
    os_unfair_lock_lock_with_options(lock, options);
}
static inline void os_unfair_lock_lock_inline(os_unfair_lock_t lock) {
    os_unfair_lock_lock(lock);
}
static inline void os_unfair_lock_unlock_inline(os_unfair_lock_t lock) {
    os_unfair_lock_unlock(lock);
}
#ifdef __cplusplus
}
#endif
#endif
