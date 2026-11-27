/* SPDX-License-Identifier: MIT
 * Private declarations for unused upstream branches. These are not installed SDK APIs. */
#ifndef MINE_STAGED_MACH_H
#define MINE_STAGED_MACH_H
#include_next <mach/mach.h>
#include <sys/cdefs.h>
#define SYNC_POLICY_FIFO 0
typedef mach_port_t semaphore_t;
__BEGIN_DECLS
kern_return_t semaphore_create(task_t, semaphore_t *, int, int);
kern_return_t semaphore_destroy(task_t, semaphore_t);
kern_return_t semaphore_wait(semaphore_t);
kern_return_t semaphore_signal(semaphore_t);
char *mach_error_string(kern_return_t);
__END_DECLS
#endif
