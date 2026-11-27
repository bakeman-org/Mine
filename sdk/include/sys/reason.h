/* SPDX-License-Identifier: MIT */
#ifndef MINE_SYS_REASON_H
#define MINE_SYS_REASON_H
#include <stdint.h>
#define OS_REASON_TEST 5
#define OS_REASON_DYLD 6
#define OS_REASON_OBJC 8
#define OS_REASON_LIBSYSTEM 18
#define OS_REASON_FLAG_NO_CRASH_REPORT 0x1
#define OS_REASON_FLAG_CONSISTENT_FAILURE 0x40
#define OS_REASON_FLAG_ONE_TIME_FAILURE 0x80
#define OS_REASON_FLAG_ABORT 0x200
#ifdef __cplusplus
extern "C" {
#endif
__attribute__((noreturn)) void abort_with_reason(uint32_t, uint64_t, const char *, uint64_t);
#ifdef __cplusplus
}
#endif
#endif
