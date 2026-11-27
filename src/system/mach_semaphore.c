/* SPDX-License-Identifier: MIT */
#include <mach/semaphore.h>
extern kern_return_t mine_host_semaphore_create(task_t,semaphore_t *,int,int);
extern kern_return_t mine_host_semaphore_destroy(task_t,semaphore_t);
extern kern_return_t mine_host_semaphore_signal(semaphore_t);
extern kern_return_t mine_host_semaphore_wait(semaphore_t);
extern kern_return_t mine_host_semaphore_timedwait(semaphore_t, mach_timespec_t);
kern_return_t semaphore_create(task_t task,semaphore_t *out,int policy,int value) { return mine_host_semaphore_create(task,out,policy,value); }
kern_return_t semaphore_destroy(task_t task,semaphore_t sem) { return mine_host_semaphore_destroy(task,sem); }
kern_return_t semaphore_signal(semaphore_t sem) { return mine_host_semaphore_signal(sem); }
kern_return_t semaphore_wait(semaphore_t sem) { return mine_host_semaphore_wait(sem); }
kern_return_t semaphore_timedwait(semaphore_t sem, mach_timespec_t timeout) {
    return mine_host_semaphore_timedwait(sem, timeout);
}
