/* SPDX-License-Identifier: MIT */
#ifndef MINE_ALLOCATION_LOG_H
#define MINE_ALLOCATION_LOG_H
#include <malloc/stack_logging.h>
#include <malloc/malloc.h>
__attribute__((visibility("hidden")))
void mine_allocation_log_call(malloc_logger_t *, unsigned, malloc_zone_t *, uintptr_t, uintptr_t, uintptr_t);
static inline void mine_allocation_log(unsigned type, malloc_zone_t *zone,
                                        uintptr_t arg2, uintptr_t arg3, uintptr_t result) {
    malloc_logger_t *logger = __atomic_load_n(&malloc_logger, __ATOMIC_RELAXED);
    if (__builtin_expect(logger != 0, 0))
        mine_allocation_log_call(logger, type, zone, arg2, arg3, result);
}
#endif
