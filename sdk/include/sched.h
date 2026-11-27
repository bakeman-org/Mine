/* SPDX-License-Identifier: MIT */
#ifndef MINE_SCHED_H
#define MINE_SCHED_H
#ifdef __cplusplus
extern "C" {
#endif
#define SCHED_OTHER 1
#define SCHED_RR 2
#define SCHED_FIFO 4
struct sched_param {
    int sched_priority;
    char __opaque[4];
};
int sched_get_priority_min(int);
int sched_get_priority_max(int);
int sched_yield(void);
#ifdef __cplusplus
}
#endif
#endif
