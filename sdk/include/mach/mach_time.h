/* SPDX-License-Identifier: MIT */
#ifndef MINE_MACH_TIME_H
#define MINE_MACH_TIME_H
#include <mach/mach_types.h>
#include <sys/cdefs.h>
typedef struct mach_timebase_info {
    uint32_t numer, denom;
} mach_timebase_info_data_t;
typedef mach_timebase_info_data_t *mach_timebase_info_t;
__BEGIN_DECLS
kern_return_t mach_timebase_info(mach_timebase_info_t);
kern_return_t mach_wait_until(uint64_t);
uint64_t mach_absolute_time(void);
uint64_t mach_approximate_time(void);
uint64_t mach_continuous_time(void);
uint64_t mach_continuous_approximate_time(void);
__END_DECLS
#endif
