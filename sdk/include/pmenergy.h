/* SPDX-License-Identifier: MIT -- bounded, independently declared public ABI. */
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Actual ABI returns binary64 nanoseconds, not an unsigned integer. */
double pm_mach_time_to_ns(uint64_t ticks);
#ifdef __cplusplus
}
#endif
