/* SPDX-License-Identifier: MIT -- private Linux platform services used by guest Foundation. */
#pragma once
#include <stddef.h>
#include <stdint.h>
struct mine_task_process {
    int32_t process, waiter, report, signal_fd;
};
#ifdef __cplusplus
extern "C" {
#endif
int mine_task_launch(const char *path, const char *const argv[], const char *const env[],
                     const char *cwd, const int32_t descriptors[3],
                     struct mine_task_process *child);
/* Dedicated Application-service process: fresh canonical signal mask/defaults.
 * Public NSTask launch retains ordinary caller inheritance. */
int mine_task_launch_service(const char *path, const char *const argv[], const char *const env[],
                            const char *cwd, const int32_t descriptors[3],
                            struct mine_task_process *child);
int mine_task_wait(struct mine_task_process child, int32_t *status, int32_t *signaled);
int mine_task_signal(struct mine_task_process child, int32_t signal);
uint64_t mine_task_physical_memory(void);
size_t mine_task_environment(char *out, size_t capacity);
#ifdef __cplusplus
}
#endif
