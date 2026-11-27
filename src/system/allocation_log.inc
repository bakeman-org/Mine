/* SPDX-License-Identifier: MIT */
#include "allocation_log.h"

malloc_logger_t *malloc_logger;
static _Thread_local int inside_logger;

void mine_allocation_log_call(malloc_logger_t *logger, unsigned type, malloc_zone_t *zone,
                              uintptr_t arg2, uintptr_t arg3, uintptr_t result) {
    if (inside_logger)
        return;
    int saved = errno;
    inside_logger = 1;
    if (!zone)
        zone = malloc_default_zone();
    logger(type | stack_logging_flag_zone, (uintptr_t)zone, arg2, arg3, result, 0);
    inside_logger = 0;
    errno = saved;
}
