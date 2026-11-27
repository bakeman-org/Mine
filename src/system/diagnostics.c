/* SPDX-License-Identifier: MIT */
#include <_simple.h>
#include <stdlib.h>
#include <sys/reason.h>
#if defined(__arm64__)
#define mine_host_simple_log mine_host_arm64_simple_log
#define mine_host_abort_reason mine_host_arm64_abort_reason
#endif
extern void mine_host_simple_log(int, const char *, const char *, const char *);
extern void mine_host_abort_reason(uint32_t, uint64_t, const char *, uint64_t)
    __attribute__((noreturn));
void _simple_asl_log(int level, const char *facility, const char *message) {
    mine_host_simple_log(level, facility, message, getprogname());
}
void abort_with_reason(uint32_t space, uint64_t code, const char *message, uint64_t flags) {
    mine_host_abort_reason(space, code, message, flags);
}
