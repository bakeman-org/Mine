/* SPDX-License-Identifier: MIT */
#include <sys/kdebug.h>
#include <mach/mach_time.h>
#include <errno.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

bool kdebug_is_enabled(uint32_t debugid) {
    (void)debugid;
    /* Immutable process configuration. After the first lookup the disabled
     * path stays entirely in guest userspace, including under SUD. */
    static int mode;
    int cached = __atomic_load_n(&mode, __ATOMIC_RELAXED);
    if (!cached) {
        const char *value = getenv("MINE_TRACE_KDEBUG");
        cached = value && strcmp(value, "1") == 0 ? 1 : -1;
        __atomic_store_n(&mode, cached, __ATOMIC_RELAXED);
    }
    return cached > 0;
}

int kdebug_trace(uint32_t debugid, uint64_t arg1, uint64_t arg2, uint64_t arg3, uint64_t arg4) {
    if (!kdebug_is_enabled(debugid)) return 0;
    if ((debugid >> 24) == 7) { /* XNU reserves DBG_TRACE for the kernel. */
        errno = EPERM;
        return -1;
    }
    unsigned long long thread = 0;
    pthread_threadid_np(NULL, &thread);
    int result = fprintf(stderr,
        "{\"event\":\"kdebug\",\"time\":%llu,\"thread\":%llu,\"debugid\":%u,"
        "\"args\":[%llu,%llu,%llu,%llu]}\n",
        (unsigned long long)mach_absolute_time(), thread, debugid,
        (unsigned long long)arg1, (unsigned long long)arg2,
        (unsigned long long)arg3, (unsigned long long)arg4);
    return result < 0 ? -1 : 0;
}
int kdebug_signpost_end(uint32_t code, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3, uintptr_t arg4) {
    return kdebug_trace(code, arg1, arg2, arg3, arg4);
}
