/* SPDX-License-Identifier: MIT -- independent timing adapter; no Apple code/model. */
#include <pmenergy.h>
#include <mach/mach_time.h>
#include <mach/kern_return.h>
#include <pthread.h>
#include <errno.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static double tick_nanoseconds;
static int timebase_error;

static void initialize_timebase(void) {
    mach_timebase_info_data_t info;
    kern_return_t result = mach_timebase_info(&info);
    if (result != KERN_SUCCESS || info.denom == 0) {
        timebase_error = EIO;
        return;
    }
    tick_nanoseconds = (double)info.numer / (double)info.denom;
}

double pm_mach_time_to_ns(uint64_t ticks) {
    int result = pthread_once(&once, initialize_timebase);
    if (result || timebase_error) {
        errno = result ? result : timebase_error;
        return __builtin_nan("");
    }
    return (double)ticks * tick_nanoseconds;
}
