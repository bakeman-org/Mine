/* SPDX-License-Identifier: MIT */
#ifndef MINE_OS_LOCK_H
#define MINE_OS_LOCK_H
#include <stdbool.h>
#include <stdint.h>
typedef struct os_unfair_lock_s {
    uint32_t _os_unfair_lock_opaque;
} os_unfair_lock, *os_unfair_lock_t;
#define OS_UNFAIR_LOCK_INIT {0}
#define OS_UNFAIR_LOCK_AVAILABILITY __attribute__((availability(macos,introduced=10.12)))
#ifdef __cplusplus
extern "C" {
#endif
void os_unfair_lock_lock(os_unfair_lock_t);
bool os_unfair_lock_trylock(os_unfair_lock_t);
void os_unfair_lock_unlock(os_unfair_lock_t);
void os_unfair_lock_assert_owner(const os_unfair_lock *);
void os_unfair_lock_assert_not_owner(const os_unfair_lock *);
#ifdef __cplusplus
}
#endif
#endif
