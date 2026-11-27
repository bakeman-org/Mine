/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/kern_return.h>
#include <mach/mach_time.h>
#include <time.h>

/* Mine's hardware-independent tick unit is one nanosecond. Both APIs use
 * the same raw clock services already used by clock_gettime_nsec_np. */
kern_return_t mach_timebase_info(mach_timebase_info_t info) {
    if (!info)
        return KERN_INVALID_ARGUMENT;
    info->numer = info->denom = 1;
    return KERN_SUCCESS;
}
uint64_t mach_absolute_time(void) {
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}
uint64_t mach_approximate_time(void) {
    return mach_absolute_time();
}
uint64_t mach_continuous_time(void) {
    return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
}
uint64_t mach_continuous_approximate_time(void) {
    return mach_continuous_time();
}
kern_return_t mach_wait_until(uint64_t deadline) {
    for (;;) {
        uint64_t now = mach_absolute_time();
        if (now >= deadline)
            return KERN_SUCCESS;
        uint64_t remaining = deadline - now;
        struct timespec delay = {(long)(remaining / 1000000000), (long)(remaining % 1000000000)};
        if (nanosleep(&delay, NULL))
            return errno == EINTR ? KERN_ABORTED : KERN_FAILURE;
    }
}
