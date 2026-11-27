/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <mach/thread_switch.h>
#include <sched.h>
#include <time.h>

kern_return_t thread_switch(mach_port_t thread_hint, int option, mach_msg_timeout_t milliseconds) {
    /* A specified destination is a scheduler hint. Linux chooses the eligible
       successor itself. Yielding keeps the caller runnable in the two
       nonblocking modes, including when the hint has already exited. */
    (void)thread_hint;
    if (option == SWITCH_OPTION_NONE || option == SWITCH_OPTION_DEPRESS)
        return sched_yield() == 0 ? KERN_SUCCESS : KERN_FAILURE;
    if (option != SWITCH_OPTION_WAIT) return KERN_INVALID_ARGUMENT;
    struct timespec interval = { milliseconds / 1000, (long)(milliseconds % 1000) * 1000000 };
    if (nanosleep(&interval, NULL) == 0) return KERN_SUCCESS;
    return errno == EINTR ? KERN_ABORTED : KERN_FAILURE;
}
