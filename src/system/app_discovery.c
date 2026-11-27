/* SPDX-License-Identifier: MIT */
#include <mine/app_discovery.h>
extern void mine_host_visit_running_apps(mine_app_visitor, void *);
void mine_visit_running_apps(mine_app_visitor visit, void *context) {
    mine_host_visit_running_apps(visit, context);
}

extern uint64_t mine_host_app_start_ticks(int pid);
uint64_t mine_app_start_ticks(int pid) { return mine_host_app_start_ticks(pid); }

extern int mine_host_app_terminate(int pid, uint64_t start, int wait);
int mine_app_terminate(int pid, uint64_t start, int wait) { return mine_host_app_terminate(pid, start, wait); }
