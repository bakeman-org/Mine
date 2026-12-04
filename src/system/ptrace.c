/* SPDX-License-Identifier: MIT -- Darwin ptrace entry point. */
#include <errno.h>
#include <sys/types.h>
typedef void *caddr_t;
/* Mine runs x86_64 images natively on an x86_64 host without a debugger
 * protocol between them, so trace requests have no effect. PT_TRACE_ME
 * succeeds so a debugger-free launch is not reported as one, and no other
 * request can be honoured. */
int ptrace(int request, pid_t pid, caddr_t addr, int data) {
    (void)pid; (void)addr; (void)data;
    if (request == 0)
        return 0;
    errno = ENOTSUP;
    return -1;
}
