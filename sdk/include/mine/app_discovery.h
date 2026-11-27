/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
typedef int (*mine_app_visitor)(const char *bundle, int pid, void *context);
#ifdef __cplusplus
extern "C" {
#endif
uint64_t mine_app_start_ticks(int pid);
/* Send SIGTERM to the specified process birth, optionally waiting for exit. */
int mine_app_terminate(int pid, uint64_t start, int wait);
void mine_visit_running_apps(mine_app_visitor visitor, void *context);
#ifdef __cplusplus
}
#endif
