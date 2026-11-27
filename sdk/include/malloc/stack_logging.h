/* SPDX-License-Identifier: MIT -- independent declarations of the Darwin logging ABI. */
#ifndef MINE_MALLOC_STACK_LOGGING_H
#define MINE_MALLOC_STACK_LOGGING_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define stack_logging_type_alloc 2
#define stack_logging_type_dealloc 4
#define stack_logging_flag_zone 8
#define stack_logging_flag_cleared 64
typedef void malloc_logger_t(uint32_t, uintptr_t, uintptr_t, uintptr_t, uintptr_t, uint32_t);
extern malloc_logger_t *malloc_logger;
#ifdef __cplusplus
}
#endif
#endif
